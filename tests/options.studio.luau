-- Studio command bar / plugin context, with ServerStorage.SSI_Module (bench/pack_module.lune.luau).
-- Checks how options and call forms are read: case-insensitive names, (target, options) forms, USSI names.
-- Every call uses TestExports, so nothing is saved.
local src = game.ServerStorage.SSI_Module.Source
local function run(...)
	local f = assert(loadstring(src, "=SSI"))
	return f(...)
end
local A, B = Instance.new("Folder"), Instance.new("Model")
local out, fails, n = {}, 0, 0
local function check(name, cond)
	n += 1
	if not cond then
		fails += 1
		table.insert(out, "FAIL " .. name)
	end
end
local cb = function() end
local t
t = run({ TestExports = true, decompile = false, FORMAT = "xml" })
check("case-insensitive", t.Options.Decompile == false and t.Options.Format == "xml" and #t.unknownOptions == 0 and #t.ussiNotes == 0)
t = run(game, { TestExports = true })
check("game form", t.Options.Mode == "place")
t = run(A, { TestExports = true })
check("instance form", t.Options.Mode == "objects" and t.Options.Objects[1] == A and #t.Options.Objects == 1)
t = run({ A, B }, { TestExports = true })
check("list form", t.Options.Mode == "objects" and t.Options.Objects[2] == B)
t = run({ TestExports = true, noscripts = true, timeout = -1, FilePath = "x", mode = "scripts", IgnoreNotArchivable = true,
	Callback = cb, RemovePlayerCharacters = false, IgnoreSpecialProperties = true, SaveCacheInterval = 10 })
local O = t.Options
check("ussi noscripts", O.Decompile == false)
check("ussi timeout -1", O.DecompileTimeout == math.huge)
check("ussi FilePath", O.FileName == "x")
check("ussi scripts mode", O.ScriptsOnly == true and O.Mode == "place")
check("ussi IgnoreNotArchivable", O.IgnoreNotArchivable == false)
check("ussi Callback", type(O.DataCallback) == "function" and O.Callback == nil)
check("ussi RemovePlayerCharacters", O.SavePlayerCharacters == true)
check("ussi IgnoreSpecialProperties", O.UseGetHiddenProperty == false)
check("ussi notes", #t.ussiNotes == 2 and #t.unknownOptions == 0)
t = run({ TestExports = true, mode = "invalidmode", ExtraInstances = { A } })
check("invalidmode", t.Options.Mode == "objects" and t.Options.Objects[1] == A and #t.Options.ExtraInstances == 0)
t = run({ TestExports = true, Decompil = true, Fromat = "xml" })
check("unknown names", #t.unknownOptions == 2 and t.unknownOptions[1] == "Decompil")
t = run({ TestExports = true, IgnoreNotArchivable = true, Callback = cb })
check("SSI meaning without USSI names", t.Options.IgnoreNotArchivable == true and t.Options.Callback == cb and t.Options.DataCallback == nil)
t = run({ TestExports = true, Object = A, mode = "full" })
check("Object + full", t.Options.Mode == "objects" and t.Options.Objects[1] == A)
t = run(game, { TestExports = true, mode = "scripts" })
check("game + scripts", t.Options.Mode == "place" and t.Options.ScriptsOnly)
t = run(A, { TestExports = true, Mode = "scripts" })
check("instance + scripts", t.Options.Mode == "objects" and t.Options.ScriptsOnly and t.Options.Objects[1] == A)
t = run({ TestExports = true, Object = game })
check("Object = game", t.Options.Mode == "place")
t = run({ TestExports = true, Binary = false, IgnoreDefaultProps = true, IgnoreArchivable = false })
check("Synapse names", t.Options.Format == "xml" and t.Options.IgnoreDefaultProperties == true and t.Options.IgnoreNotArchivable == true)
t = run({ TestExports = true, Mode = "objects", Objects = { A }, Callback = cb, IgnoreNotArchivable = true })
check("SSI Mode is not USSI-style", t.Options.Callback == cb and t.Options.DataCallback == nil and t.Options.IgnoreNotArchivable == true)
t = run({ TestExports = true, mode = "full", Callback = cb })
check("USSI mode value is USSI-style", type(t.Options.DataCallback) == "function" and t.Options.Callback == nil)
local C = Instance.new("Part")
t = run({ A, B }, { TestExports = true, mode = "invalidmode", ExtraInstances = { C } })
check("invalidmode keeps a list target", #t.Options.Objects == 3 and t.Options.Objects[3] == C)
-- what saveinstance.luau passes
local function entry(a, b)
	local function ussi(x)
		local c = table.clone(x or {})
		c.__USSI = true
		return c
	end
	if typeof(a) == "Instance" or (type(a) == "table" and typeof(a[1]) == "Instance") then
		return run(a, ussi(b))
	end
	return run(ussi(a))
end
t = entry({ TestExports = true, IgnoreNotArchivable = true })
check("entry file: USSI meaning", t.Options.IgnoreNotArchivable == false and #t.unknownOptions == 0)
t = entry(A, { TestExports = true })
check("entry file: instance", t.Options.Mode == "objects" and t.Options.Objects[1] == A)
return ("%d / %d passed\n"):format(n - fails, n) .. table.concat(out, "\n")
