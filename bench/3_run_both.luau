-- Studio command bar / plugin context. Needs ServerStorage.SSI_Module (pack_module), SSI_TestDump (pack_dump),
-- USSI_Fork (pack_fork), SSI_Harness (2_create_harness) and the test set from 1_build_testset.
-- Runs the fork and SSI on the same objects and leaves both outputs in _G for 4_compare.luau.
local HttpService = game:GetService("HttpService")
local SS = game:GetService("SerializationService")
local H = require(game.ServerStorage.SSI_Harness)
local dump = require(game.ServerStorage.SSI_TestDump)
_G.SSI_OPTIONS = { TestExports = true, ShowStatus = false, AntiIdle = false, Env = {} }
local T = require(game.ServerStorage.SSI_Module:Clone())
_G.SSI_OPTIONS = nil

-- The fork, with only its dead downloads stubbed (luau/SomeHub is gone, so it can't start as shipped).
-- Everything else runs unmodified; decompile returns the original Source for both tools.
local function runFork(objects)
	local classes = HttpService:JSONEncode(HttpService:JSONDecode(dump).Classes)
	_G.__USSI_BENCH = {
		finder = function() end,
		container = {
			base64encode = T.base64,
			hash = function(d) return T.md5(d) end,
			getscriptbytecode = function(s) return "bc:" .. s.Source end,
		},
	}
	local env = setmetatable({}, { __index = getfenv(0) })
	env.getgenv = function() return env end
	env.__HTTPGET = function(url)
		if string.find(url, "UniversalMethodFinder", 1, true) then
			return "return _G.__USSI_BENCH.finder, _G.__USSI_BENCH.container"
		end
		error("benchmark: no network (" .. url .. ")")
	end
	env.__HTTPGET_M = function() error("benchmark: no network") end
	local files = {}
	env.writefile = function(p, d) files[p] = d end
	env.appendfile = function(p, d) files[p] = (files[p] or "") .. d end
	env.readfile = function(p) if tonumber(p) then return classes end return files[p] or error("no file " .. p) end
	env.isfile = function(p) return files[p] ~= nil end
	env.makefolder = function() end
	env.isfolder = function() return true end
	env.decompile = function(s) return s.Source end
	local f = assert(loadstring(require(game.ServerStorage.USSI_Fork), "USSI_Fork"))
	setfenv(f, env)
	local ssi = f()
	local cap
	local t0 = os.clock()
	-- mode = "invalidmode" is what the fork's own single-argument model form sets
	ssi(objects, { mode = "invalidmode", Callback = function(s) cap = s end, ShowStatus = false, AntiIdle = false, ReadMe = false })
	while not cap and os.clock() - t0 < 120 do task.wait(0.1) end
	return cap, os.clock() - t0
end

local objs = { workspace.SSI_BinTest, _G.SSI_MAP }
local forkXml, forkSecs = runFork(objs)
local oursXml, _, oursXmlSecs = H.run({ Objects = objs, Format = "xml" })
local oursBin, _, oursBinSecs = H.run({ Objects = objs, Format = "binary" })
_G.SSI_BENCH_OUT = { forkXml = forkXml, oursXml = oursXml, oursBin = oursBin }

-- Binary loads straight back through the engine; XML has to go out to disk and be imported
-- (stash in ModuleScripts -> export -> unstash.lune.luau -> import the .rbxmx under ServerStorage.SSI_ImpFork / SSI_ImpOurs).
local function stash(data, name)
	local f = Instance.new("Folder") f.Name = name
	local i = 0
	for p = 1, #data, 190000 do
		i += 1
		local m = Instance.new("ModuleScript") m.Name = tostring(i) m.Source = data:sub(p, p + 189999) m.Parent = f
	end
	f.Parent = game.ServerStorage
end
stash(forkXml, "SSI_StashFork")
stash(oursXml, "SSI_StashOursXml")
return ("fork: %d bytes %.2fs | ours xml: %d bytes %.2fs | ours binary: %d bytes %.2fs"):format(
	#forkXml, forkSecs, #oursXml, oursXmlSecs, #oursBin, oursBinSecs)
