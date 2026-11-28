-- Runs sleepysaves.luau under Lune against rbx-dom instances (Lune's roblox library), so Sleepy Saves can be tested without
-- Roblox. Only the engine methods Sleepy Saves calls are filled in here; everything else is Lune's own implementation.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")
local serde = require("@lune/serde")
local task = require("@lune/task")

local Env = {}
Env.http = {} -- url -> body, for game:HttpGet
Env.assets = {} -- asset id -> function returning the asset's root instance

local implemented = false
local function implementEngine()
	if implemented then
		return
	end
	implemented = true
	roblox.implementMethod("HttpService", "JSONEncode", function(_, v)
		return serde.encode("json", v)
	end)
	roblox.implementMethod("HttpService", "JSONDecode", function(_, s)
		return serde.decode("json", s)
	end)
	roblox.implementMethod("DataModel", "HttpGet", function(_, url)
		return Env.http[url] or error("HttpGet: no response for " .. tostring(url))
	end)
	roblox.implementMethod("DataModel", "IsLoaded", function()
		return true
	end)
	roblox.implementMethod("Players", "GetPlayerFromCharacter", function()
		return nil
	end)
	roblox.implementMethod("Players", "GetPlayers", function(players)
		local list = {}
		for _, c in players:GetChildren() do
			if c.ClassName == "Player" then
				table.insert(list, c)
			end
		end
		return list
	end)
	roblox.implementMethod("CollectionService", "GetTags", function(_, inst)
		return inst:GetTags()
	end)
	roblox.implementMethod("Terrain", "GetMaterialColor", function()
		return roblox.Color3.new(0.5, 0.5, 0.5)
	end)
	roblox.implementMethod("Terrain", "CountCells", function()
		return 0
	end)
	roblox.implementMethod("PhysicsService", "GetRegisteredCollisionGroups", function()
		return {}
	end)
	-- published assets, for RecoverScriptsFromAssets: Env.assets[id] = function() return instance end
	roblox.implementMethod("InsertService", "LoadLocalAsset", function(_, url)
		local id = tonumber(string.match(tostring(url), "%d+"))
		local make = id and Env.assets[id]
		return if make then make() else error("asset " .. tostring(url) .. " not available")
	end)
	-- EncodingService through Lune's own zstd and md5, so the zstd chunk path is tested against rbx-dom
	roblox.implementMethod("EncodingService", "CompressBuffer", function(_, buf, _algo, level)
		return buffer.fromstring(serde.compress("zstd", buffer.tostring(buf), level))
	end)
	roblox.implementMethod("EncodingService", "DecompressBuffer", function(_, buf)
		return buffer.fromstring(serde.decompress("zstd", buffer.tostring(buf)))
	end)
	roblox.implementMethod("EncodingService", "ComputeBufferHash", function(_, buf)
		local hex = serde.hash("md5", buffer.tostring(buf))
		return buffer.fromstring((string.gsub(hex, "%x%x", function(h)
			return string.char(tonumber(h, 16))
		end)))
	end)
end

-- dump: the Roblox API dump as text (Full-API-Dump.json)
function Env.new(source, dump)
	implementEngine()
	local game = roblox.Instance.new("DataModel")
	for _, name in { "PlaceId", "PlaceVersion", "GameId", "CreatorId" } do
		game[name] = 0 -- read-only in Roblox, but rbx-dom has no default for them
	end
	local workspace = game:GetService("Workspace")
	local env = {
		game = game,
		workspace = workspace,
		task = task,
		Instance = roblox.Instance,
		Enum = roblox.Enum,
		print = function() end, -- Sleepy Saves' log lines are collected through Options.Env.trace instead
		warn = function() end,
	}
	for name, v in roblox do
		if type(name) == "string" and string.match(name, "^%u") and env[name] == nil then
			env[name] = v -- Vector3, CFrame, Color3, ... and Instance
		end
	end
	env.loadstring = function(src, name)
		return luau.load(src, { debugName = name or "loadstring", environment = env, injectGlobals = true })
	end
	local self = { game = game, workspace = workspace, env = env, source = source, dump = dump }
	function self.load()
		return luau.load(source, { debugName = "sleepysaves.luau", environment = env, injectGlobals = true })
	end
	-- The options every test save uses (no GUI, no streaming, the API dump from memory, a decompiler that
	-- returns the real source). Returns the options and a table that collects the output and the log.
	function self.options(options)
		options = table.clone(options or {})
		local state = { logs = {} }
		local TEST_DEFAULTS = {
			SkipLoadWait = true, ShowStatus = false, AntiIdle = false, NativeCopy = false, WriteReport = false,
			WriteAssetManifest = false, ForceStreaming = false, RecoverAnimations = false,
		}
		for k, v in TEST_DEFAULTS do
			if options[k] == nil then
				options[k] = v
			end
		end
		local userEnv = options.Env or {}
		options.Env = {
			capture = function(data, f)
				state.captured, state.format = data, f
			end,
			readfile = function(path)
				if string.find(path, "api%-dump") then
					return dump
				end
				error("no file " .. path)
			end,
			isfile = function(path)
				return string.find(path, "api%-dump") ~= nil
			end,
			trace = function(line)
				table.insert(state.logs, line)
			end,
			decompile = function(scr)
				return scr.Source
			end,
			getscriptbytecode = function(scr)
				return "bytecode:" .. scr.Source
			end,
		}
		for k, v in userEnv do
			options.Env[k] = v
		end
		return options, state
	end
	-- Runs a save and returns the captured file, the result table and the log lines
	function self.save(target, options)
		local opts, state = self.options(options)
		local chunk = self.load()
		local result
		if target ~= nil then
			result = chunk(target, opts)
		else
			result = chunk(opts)
		end
		return state.captured, result, state.logs, state.format
	end
	return self
end

function Env.readDump(path)
	return fs.readFile(path)
end

return Env
