--!nocheck
--[[
	Sleepy Saves - a standalone saveinstance for Roblox executors (it was called SSI before 1.4.0).
	https://github.com/xelasleepi/SleepySaves  (MIT). Written by an AI: Claude, by Anthropic, in Claude Code.

	Writes the client's view of the current place to a binary .rbxl (or .rbxlx with Format = "xml") in the
	executor's workspace folder, under SleepySaves/. Nothing is fetched at runtime except the Roblox API dump (cached
	after the first run).

	Usage:
		loadstring(game:HttpGet("https://raw.githubusercontent.com/xelasleepi/SleepySaves/main/sleepysaves.luau"))()
		loadstring(game:HttpGet("https://raw.githubusercontent.com/xelasleepi/SleepySaves/main/sleepysaves.luau"))({ Format = "xml" })
	or set getgenv().SLEEPYSAVES_OPTIONS = { ... } before running, or run a local copy with loadstring(readfile("sleepysaves.luau"))().
	What to save can go first: (game, options), (workspace.Map, options), ({ a, b }, options).
	Every option is in DEFAULTS below and in docs/OPTIONS.md. Names are case-insensitive, and USSI's names work
	too; saveinstance.luau in the repo takes the usual UniversalSynSaveInstance snippet unchanged.

	What it does beyond a plain dump:
	  - Binary output by default (LZ4-compressed chunks, roughly 9x smaller than XML); checked by reading the
	    file back, with an automatic XML fallback if the executor's writefile can't store binary data.
	  - Streaming: requests the map around a grid of points, keeps parts that stream back out ("ghosts").
	  - Hidden properties: gethiddenproperty / getproperties when the executor has them, then the engine's own
	    serializer (SerializationService) for unions, meshes, terrain, curves and similar, then scriptable fallbacks.
	  - Refs (Part0/Part1, PrimaryPart, ObjectValue.Value ...) are always written.
	  - Scripts: decompiled with a timeout, deduplicated by bytecode hash, bytecode kept when decompiling fails,
	    remembered on disk per place so the next save of the same game skips them. Optional web fallback
	    (WebDecompile = true, luacid.dev) for scripts the executor can't decompile.
	  - Extras under ServerStorage.SleepySaves: LocalPlayer's PlayerGui/PlayerScripts/Backpack, nil-parented
	    instances (plus scripts the game hid after loading them), recovered KeyframeSequences, a terrain
	    rebuild module when SmoothGrid can't be read, README.
	  - Optional second copy through the executor's native saveplace (Volt).

	Server-only content (ServerScriptService, ServerStorage, server Script source) never reaches the client
	and cannot be saved by anything that runs on the client.
]]

local NAME, VERSION = "Sleepy Saves", "1.4.0"

local DEFAULTS = {
	-- What to save
	Mode = "place", -- "place" saves the whole game; "objects" saves only Options.Objects as a model (.rbxm / .rbxmx);
	-- "scripts" is "place" with ScriptsOnly. USSI's "full", "optimized" and "invalidmode" work too.
	Objects = nil, -- { Instance } for Mode = "objects"
	ScriptsOnly = false, -- keep only scripts and the instances on the way to them
	SavePlayerCharacters = false, -- other players' characters in Workspace
	SaveLocalCharacter = false, -- keep your own character in Workspace
	SaveLocalPlayer = true, -- PlayerGui, PlayerScripts, Backpack, StarterGear into SleepySaves
	LocalPlayerToStarter = true, -- what your PlayerGui / PlayerScripts have and StarterGui / StarterPlayerScripts
	-- don't (UI and scripts the game hands out at runtime) goes into those in the file, so Studio shows the game's UI
	SaveOtherPlayers = true, -- what other players carry that reaches your client (Backpack tools, leaderstats, ...),
	-- under SleepySaves.OtherPlayers
	SkipRobloxDefaults = true, -- leave out Roblox's own PlayerModule/chat scripts/GUIs unless the game ships its own
	NilInstances = true,
	MaxNilInstances = 50000,
	SaveUnknownServices = true, -- children of services that aren't normal place services go into SleepySaves
	IgnoreNotArchivable = false, -- true skips Archivable = false instances (what Studio's own save does)
	IgnoreDefaultProperties = false, -- true omits values equal to a fresh Instance.new (smaller file)
	IgnoreList = {}, -- Instances or ClassNames to skip with their descendants
	IgnoreProperties = {}, -- property names ("Transparency") or "Class.Property" ("Part.Color") never written
	MaxDepth = 1000, -- deeper instances move up under their ancestor at this depth (Studio can't open ~1750 levels)
	ExtraInstances = {}, -- more instances to save (e.g. from CoreGui or nil), under ServerStorage.SleepySaves.Extra
	Anonymous = false, -- replace your Name/DisplayName/UserId in saved strings and scripts; or { Name = "x", UserId = 1 }

	-- Scripts
	Decompile = true,
	DecompileTimeout = 30,
	SaveBytecode = true, -- embed base64 bytecode in scripts that fail to decompile
	DecompileIgnore = {}, -- Instances or ClassNames whose scripts are not decompiled
	DecompileCache = true, -- remember decompiled scripts on disk (per place), so a second save skips them
	DecompileThreads = 1, -- how many executor decompile calls may run at once (only helps when decompile yields)
	CrashGuard = true, -- note each script before decompiling it; one that crashed the game is skipped next time
	RecoverScriptsFromAssets = true, -- original source of scripts from published assets (server Scripts too); "prefer"
	-- uses it even when decompiling works
	MaxAssetLoads = 100, -- assets loaded for that, at most
	AssetBudgetSeconds = 60,
	SourceCache = nil, -- { [script] = source } used as-is instead of decompiling
	BytecodeTimeout = 3, -- seconds a getscriptbytecode call may take
	RetryCrashedScripts = false, -- true decompiles scripts that crashed an earlier save again
	-- Web decompiler: sends the game's client bytecode to a third-party service (nothing else: no place id, no account)
	WebDecompile = false, -- true / "fallback": only scripts the executor can't decompile; "prefer": web first, executor as backup
	WebDecompiler = "luacid", -- preset name, a table ({ Url, Key, Query, PerMinute, InFlight, ... }) or function(bytecode, script)
	WebDecompilerKey = nil, -- API key for higher limits (luacid.dev keys)

	-- Hidden data
	UseGetProperties = true, -- Volt-style getproperties(instance) bulk reads
	UseGetHiddenProperty = true, -- false never calls gethiddenproperty (for executors where it crashes)
	UseEncodingService = true, -- native zstd, base64 and md5 through EncodingService
	UseUGCValidation = "auto", -- UGCValidationService:GetPropertyValue as a hidden-property source: "auto" only when
	-- the executor has no working gethiddenproperty, true always (after the others), false never
	UseSerializationService = true, -- engine serializer as a hidden-property source
	OracleClasses = {
		"PartOperation", "MeshPart", "Terrain", "BaseWrap", "FloatCurve", "RotationCurve", "MarkerCurve",
		"ValueCurve", "AnimationClip", "StyleRule", "StyleQuery", "Path2D", "AnimationRigData", "FaceControls",
		"HiddenSurfaceRemovalAsset", "MaterialVariant", "TerrainDetail", "WeldConstraint", "SurfaceAppearance",
		"Humanoid", "Decal", "WrapTarget",
	},
	OracleBatch = 64,
	UnreadableUnions = "keep", -- unions whose geometry can't be read load invisible: "part" saves them as Parts
	TreatUnionsAsParts = false, -- every union and intersection becomes a Part (USSI's option)
	TerrainVoxelFallback = true, -- when SmoothGrid can't be read, dump voxels + a Studio rebuild module
	TerrainBounds = nil, -- { Min = Vector3, Max = Vector3 } in studs; default: loaded parts' bounds + padding
	TerrainScanPadding = 512,
	TerrainBudgetSeconds = 180,

	-- Streaming (only matters with Workspace.StreamingEnabled)
	ForceStreaming = true,
	StreamBounds = nil, -- { Min = Vector3, Max = Vector3 }
	StreamStep = 300,
	StreamY = nil,
	StreamYLayers = nil,
	StreamTimeout = 5,
	MaxStreamPasses = 6,
	MaxStreamRequests = 400,
	StreamBudgetSeconds = 240,
	StreamSettleSeconds = 3,
	KeepStreamedOut = true, -- keep parts that stream back out during the pass and save them where they were
	TryRaiseStreamRadius = true,
	StreamRadiusTarget = 4096,
	MoveCharacterFallback = false, -- teleports your character to each grid point (visible to the game)
	MoveDwell = 1.5,

	-- Animations
	RecoverAnimations = true,
	MaxAnimations = 400,
	AnimBudgetSeconds = 120,

	-- Output
	Format = "binary", -- "binary" (.rbxl/.rbxm, several times smaller) or "xml" (.rbxlx/.rbxmx)
	Compress = true, -- true: zstd through EncodingService (native), else LZ4; or "zstd", "lz4", false
	CompressionLevel = 6, -- zstd level, 1 (fastest) to 22 (smallest)
	VerifyWrite = true, -- read the file back; if the executor mangled it, write XML instead
	Folder = "SleepySaves", -- before 1.4.0: "SSI"
	FileName = nil, -- default: "<place name> [<placeId>] <date>"
	FlushBytes = 4 * 1024 * 1024,
	WriteReport = true,
	WriteAssetManifest = true,
	NativeCopy = true, -- also run the executor's own saveplace (Volt) into "<name> native.rbxl"
	ShowStatus = true,
	AntiIdle = true,
	SafeMode = false, -- kick yourself after streaming so the server and anti-cheat can't change or stop the save
	KillAllScripts = false, -- stop the game's LocalScripts and client Scripts before saving (SafeMode turns this on)
	BoostFPS = false, -- turn 3D rendering off while saving, for speed (SafeMode turns this on)
	Callback = nil, -- function(result) called when the save finishes
	DataCallback = nil, -- function(data, format): gets the file contents, and no place file is written
	CopyToClipboard = false, -- also put the result on the clipboard (setrbxclipboard), to paste into Studio
	OnProgress = nil, -- function(stage, done, total)
	ReadMe = true, -- put a README module with notes and run info in SleepySaves
	ShutdownWhenDone = false, -- close the game after a successful save
	ApiDumpURLs = {
		"https://raw.githubusercontent.com/MaximumADHD/Roblox-Client-Tracker/roblox/Full-API-Dump.json",
		"https://raw.githubusercontent.com/MaximumADHD/Roblox-Client-Tracker/roblox/API-Dump.json",
	},

	-- Testing: functions here override executor globals (writefile, decompile, HttpGet, ...)
	Env = nil,
}

----------------------------------------------------------------------
-- Options
----------------------------------------------------------------------
-- Call forms: (options), (game, options), (instance, options), ({ instances }, options), (instance), ({ instances }).
-- Option names are case-insensitive, and UniversalSynSaveInstance's names and aliases are understood too.
local OPTIONAL_KEYS = {
	"Objects", "TerrainBounds", "StreamBounds", "StreamY", "StreamYLayers", "FileName", "Callback", "DataCallback",
	"SourceCache",
	"WebDecompilerKey", "Env", "TestExports", "SkipLoadWait",
}
local passed, passed2 = ...
local target
if typeof(passed) == "Instance" or (type(passed) == "table" and typeof(passed[1]) == "Instance") then
	target, passed = passed, passed2
end
if type(passed) ~= "table" then
	-- options set beforehand: SLEEPYSAVES_OPTIONS, or SSI_OPTIONS from before 1.4.0
	-- selene: allow(global_usage)
	local G = type(getgenv) == "function" and getgenv() or _G
	-- selene: allow(global_usage)
	passed = G.SLEEPYSAVES_OPTIONS or G.SSI_OPTIONS or _G.SLEEPYSAVES_OPTIONS or _G.SSI_OPTIONS or shared.SSI_OPTIONS
end
local Options = table.clone(DEFAULTS)
local unknownOptions, ussiNotes = {}, {}
local explicitOptions = {} -- options the user set, so automatic changes never override them
do
	local canonical = {}
	for k in DEFAULTS do
		canonical[string.lower(k)] = k
	end
	for _, k in OPTIONAL_KEYS do
		canonical[string.lower(k)] = k
	end
	local given = {}
	if type(passed) == "table" then
		for k, v in passed do
			if type(k) == "string" then
				given[string.lower(k)] = { key = k, value = v }
			end
		end
	end
	-- UniversalSynSaveInstance option names. Two names exist in both with different meanings (IgnoreNotArchivable,
	-- Callback); they follow USSI when the options are USSI-style (any USSI-only name, or __USSI = true).
	local USSI_ONLY = {
		noscripts = true, timeout = true, filepath = true, object = true, ismodel = true,
		decompilejobless = true, scriptcache = true, removeplayercharacters = true, isolatelocalplayer = true,
		isolatelocalplayercharacter = true, isolateplayers = true, isolatestarterplayer = true, saveplayers = true,
		ignorespecialproperties = true, ignoredefaultplayerscripts = true, ignoredefaultprops = true,
		ignorearchivable = true, savenotcreatable = true, savenoncreatable = true, notcreatablefixes = true,
		nilinstancesfixes = true, savecacheinterval = true, alternativewritefile = true, ignoresharedstrings = true,
		sharedstringoverwrite = true, ignorepropertiesofnotscriptsonscriptsmode = true,
		__debug_mode = true, removeplayers = true, decomptype = true, binary = true, __ussi = true,
		compressionmode = true, disablecompression = true,
	}
	local ussiStyle = false
	for lk, e in given do
		if USSI_ONLY[lk] then
			ussiStyle = true
		elseif lk == "mode" then -- Sleepy Saves' Mode too (names are case-insensitive): only USSI's own values count
			local m = string.lower(tostring(e.value))
			if m ~= "place" and m ~= "objects" and m ~= "scripts" then
				ussiStyle = true
			end
		end
	end
	local function take(lk)
		local e = given[lk]
		given[lk] = nil
		if e then
			return true, e.value
		end
		return false, nil
	end
	-- USSI names that Sleepy Saves accepts but doesn't need (it does these things on its own, or they don't apply)
	local NO_EFFECT = {
		scriptcache = "scripts are always deduplicated", isolateplayers = "Player objects can't be loaded by Studio",
		saveplayers = "Player objects can't be loaded by Studio", isolatestarterplayer = "StarterPlayer is saved as is",
		savenotcreatable = "classes Studio can't create always become Folders",
		savenoncreatable = "classes Studio can't create always become Folders",
		notcreatablefixes = "classes Studio can't create always become Folders",
		nilinstancesfixes = "nil instances get wrappers automatically",
		savecacheinterval = "see FlushBytes", alternativewritefile = "appendfile is used automatically",
		ignoresharedstrings = "SharedStrings are always written", sharedstringoverwrite = "not needed",
		ignorepropertiesofnotscriptsonscriptsmode = "ScriptsOnly keeps the properties of the instances on the way",
		__debug_mode = "see report.json", removeplayers = "Player objects are never saved", decomptype = "deprecated",
		ismodel = "objects are always saved as a model", __ussi = "",
	}
	for lk, why in NO_EFFECT do
		local had = take(lk)
		if had and why ~= "" then
			table.insert(ussiNotes, lk .. " (" .. why .. ")")
		end
	end
	-- USSI's own aliases and inverted names
	local function set(key, v)
		given[string.lower(key)] = { key = key, value = v }
	end
	local had, v
	if ussiStyle then
		had, v = take("ignorenotarchivable") -- USSI's meaning is the opposite of ours
		if had then
			set("IgnoreNotArchivable", not v)
		end
		had, v = take("callback") -- USSI hands the file contents to Callback instead of writing a file
		if had and type(v) == "function" then
			local userCallback = v
			set("DataCallback", function(data)
				userCallback(data)
			end)
		end
	end
	had, v = take("filepath")
	if had and type(v) == "string" then
		set("FileName", v)
	end
	had, v = take("noscripts")
	if had then
		set("Decompile", not v)
	end
	had, v = take("decompilejobless") -- only already-decompiled (cached) sources
	if had and v then
		set("Decompile", false)
	end
	had, v = take("timeout")
	if had and tonumber(v) then
		set("DecompileTimeout", if tonumber(v) < 0 then math.huge else tonumber(v))
	end
	had, v = take("removeplayercharacters")
	if had then
		set("SavePlayerCharacters", not v)
	end
	had, v = take("isolatelocalplayer")
	if had and v then
		set("SaveLocalPlayer", true)
	end
	had, v = take("isolatelocalplayercharacter")
	if had then
		set("SaveLocalCharacter", v and true or false)
	end
	had, v = take("ignorespecialproperties")
	if had then
		set("UseGetHiddenProperty", not v)
	end
	had, v = take("ignoredefaultplayerscripts")
	if had then
		set("SkipRobloxDefaults", v and true or false)
	end
	had, v = take("ignoredefaultprops")
	if had then
		set("IgnoreDefaultProperties", v)
	end
	had, v = take("ignorearchivable") -- USSI: true = save Archivable = false instances too
	if had then
		set("IgnoreNotArchivable", not v)
	end
	had, v = take("binary")
	if had then
		set("Format", v and "binary" or "xml")
	end
	-- the many other names USSI accepts for the same options
	local SAME = {
		blacklist = "IgnoreList", classignorelist = "IgnoreList", ignoreclasses = "IgnoreList", ignoreinstances = "IgnoreList",
		instanceignorelist = "IgnoreList", instancesblacklist = "IgnoreList", decompilescripts = "Decompile",
		decompiler = "Decompile", scriptdecompile = "Decompile", usedecompiler = "Decompile", savescripts = "Decompile",
		decompilertimeout = "DecompileTimeout", embedbytecode = "SaveBytecode", ignoreproperty = "IgnoreProperties",
		savenil = "NilInstances", savenilinstances = "NilInstances", showprogress = "ShowStatus", progress = "ShowStatus",
		status = "ShowStatus", statustext = "ShowStatus", savecharacters = "SavePlayerCharacters",
		clipboard = "CopyToClipboard", anonymousmode = "Anonymous",
	}
	for alias, key in SAME do
		had, v = take(alias)
		if had then
			set(key, v)
		end
	end
	for _, alias in { "nodecompile", "skipscripts", "nullifyscripts" } do
		had, v = take(alias)
		if had then
			set("Decompile", not v)
		end
	end
	had, v = take("path")
	if had and type(v) == "string" then
		set("FileName", v)
	end
	had, v = take("xml")
	if had then
		set("Format", v and "xml" or "binary")
	end
	for _, alias in { "noxml", "saveasbinary" } do
		had, v = take(alias)
		if had then
			set("Format", v and "binary" or "xml")
		end
	end
	had, v = take("riskyservicesdisabled")
	if had and type(v) == "table" then
		if v.Encoding then
			set("UseEncodingService", false)
		end
		if v.UGC == true then
			set("UseUGCValidation", false)
		elseif v.UGC == false then
			set("UseUGCValidation", true)
		end
	end
	for _, alias in { "model", "savemodel", "root" } do
		had, v = take(alias)
		if had and typeof(v) == "Instance" then
			given.object = given.object or { key = "Object", value = v }
		end
	end
	local NOTES = {
		debug = "see report.json", verbose = "see report.json",
		overwrite = "file names include the date and time", avoidfileoverwrite = "file names include the date and time",
	}
	for alias, why in NOTES do
		if take(alias) then
			table.insert(ussiNotes, alias .. " (" .. why .. ")")
		end
	end
	for _, alias in { "compressionmode", "compression" } do
		had, v = take(alias)
		if had then
			set("Compress", v)
		end
	end
	had, v = take("disablecompression")
	if had and v then
		set("Compress", false)
	end
	local hadObject, object = take("object")
	local hadMode, mode = take("mode")
	for lk, e in given do
		local key = canonical[lk]
		if key then
			Options[key] = e.value
			explicitOptions[key] = true
		else
			table.insert(unknownOptions, e.key)
		end
	end
	table.sort(unknownOptions)
	for _, key in { "IgnoreList", "DecompileIgnore", "IgnoreProperties", "ExtraInstances" } do
		local t = Options[key]
		if type(t) ~= "table" then
			Options[key] = {}
		elseif #t == 0 and next(t) ~= nil then
			local list = {}
			for k, val in t do
				if val then
					table.insert(list, k)
				end
			end
			Options[key] = list
		end
	end
	-- What to save: an explicit target first, then USSI's Object, then the mode
	if hadObject and typeof(object) == "Instance" and not target then
		target = object
	end
	if not hadMode and type(Options.Mode) == "string" and string.lower(Options.Mode) == "scripts" then
		hadMode, mode = true, "scripts"
	end
	if hadMode and type(mode) == "string" then
		local m = string.lower(mode)
		if m == "scripts" then
			Options.ScriptsOnly = true
			if not target then
				Options.Mode = "place"
			end
		elseif m == "full" or m == "optimized" or m == "place" then
			Options.Mode = "place"
		elseif m == "objects" then
			Options.Mode = "objects"
		else -- USSI's "invalidmode": only ExtraInstances (and Object), as a model
			local list = {}
			if typeof(target) == "Instance" and target ~= game then
				table.insert(list, target)
			elseif type(target) == "table" then
				for _, inst in target do
					table.insert(list, inst)
				end
			end
			for _, inst in (type(Options.ExtraInstances) == "table" and Options.ExtraInstances or {}) do
				table.insert(list, inst)
			end
			Options.Mode, Options.Objects, Options.ExtraInstances, target = "objects", list, {}, nil
		end
	end
	if target == game then
		Options.Mode = "place"
	elseif typeof(target) == "Instance" then
		Options.Mode, Options.Objects = "objects", { target }
	elseif type(target) == "table" then
		Options.Mode, Options.Objects = "objects", target
	end
	Options.Mode = if string.lower(tostring(Options.Mode)) == "objects" then "objects" else "place"
	if ussiStyle then
		table.insert(ussiNotes, 1, "USSI-style options: IgnoreNotArchivable and Callback use USSI's meaning")
	end
end
local ENV = Options.Env or {}

local Players = game:GetService("Players")
local HttpService = game:GetService("HttpService")

----------------------------------------------------------------------
-- Executor function lookup
----------------------------------------------------------------------
local GENV = (type(getgenv) == "function" and getgenv()) or {}
local FENV = getfenv(0)

local function lookup(path)
	if ENV[path] ~= nil then
		return ENV[path]
	end
	local function walk(root)
		local cur = root
		for part in string.gmatch(path, "[^%.]+") do
			if type(cur) ~= "table" and type(cur) ~= "userdata" then
				return nil
			end
			local ok, v = pcall(function()
				return cur[part]
			end)
			if not ok then
				return nil
			end
			cur = v
		end
		return cur
	end
	local v = walk(GENV)
	if v ~= nil then
		return v
	end
	return walk(FENV)
end

local function fn(...)
	for _, name in { ... } do
		local f = lookup(name)
		if type(f) == "function" then
			return f
		end
	end
	return nil
end

local X = {
	writefile = fn("writefile"),
	appendfile = fn("appendfile"),
	readfile = fn("readfile"),
	isfile = fn("isfile"),
	isfolder = fn("isfolder"),
	delfile = fn("delfile"),
	makefolder = fn("makefolder"),
	gethiddenproperty = fn("gethiddenproperty"),
	sethiddenproperty = fn("sethiddenproperty"),
	getproperties = fn("getproperties"),
	gethiddenproperties = fn("gethiddenproperties"),
	decompile = fn("decompile"),
	getscriptbytecode = fn("getscriptbytecode", "dumpstring"),
	getscripthash = fn("getscripthash"),
	getnilinstances = fn("getnilinstances", "get_nil_instances"),
	gethui = fn("gethui", "get_hidden_gui"),
	identifyexecutor = fn("identifyexecutor", "getexecutorname"),
	setidentity = fn("setthreadidentity", "setidentity", "set_thread_identity", "setthreadcontext"),
	getidentity = fn("getthreadidentity", "getidentity", "get_thread_identity", "getthreadcontext"),
	b64 = fn("crypt.base64encode", "base64encode", "base64_encode", "crypt.base64.encode", "base64.encode"),
	hash = fn("crypt.hash"),
	lz4decompress = fn("lz4decompress", "crypt.lz4decompress"),
	lz4compress = fn("lz4compress", "crypt.lz4compress"),
	getinstances = fn("getinstances"),
	getloadedmodules = fn("getloadedmodules", "get_loaded_modules"),
	getrunningscripts = fn("getrunningscripts", "get_running_scripts"),
	setrbxclipboard = fn("setrbxclipboard"),
	getscripts = fn("getscripts", "get_scripts"),
	getmodules = fn("getmodules", "get_modules"),
	getallthreads = fn("getallthreads"),
	getscriptfromthread = fn("getscriptfromthread"),
	isexecutorthread = fn("isexecutorthread"),
	request = fn("request", "http_request", "http.request"),
	httpget = fn("httpget"),
	saveplace = fn("saveplace"),
	SaveInstanceOptions = lookup("SaveInstanceOptions"),
	HttpGet = ENV.HttpGet,
}

local EXECUTOR = "unknown"
if X.identifyexecutor then
	local ok, name, ver = pcall(X.identifyexecutor)
	if ok and name then
		EXECUTOR = tostring(name) .. (ver and (" " .. tostring(ver)) or "")
	end
end

local trace = ENV.trace or function() end

local function log(...)
	print("[Sleepy Saves]", ...)
	trace(table.concat({ ... }, " "))
end
local function warnf(...)
	warn("[Sleepy Saves]", ...)
	trace("warning: " .. table.concat({ ... }, " "))
end

----------------------------------------------------------------------
-- Small helpers
----------------------------------------------------------------------
local function index(obj, key)
	return obj[key]
end

-- Seconds spent per phase, reported in the result and report.json (proof of where the time goes)
local Timings = {}
local function addTime(name, since)
	local now = os.clock()
	Timings[name] = (Timings[name] or 0) + (now - since)
	return now
end

local lastYield = os.clock()
local function maybeYield()
	if os.clock() - lastYield > 0.025 then
		local t = os.clock()
		task.wait()
		lastYield = addTime("yielding", t)
	end
end

local function isA(inst, className)
	local ok, r = pcall(inst.IsA, inst, className)
	return ok and r
end

local function classOf(inst)
	local ok, cn = pcall(index, inst, "ClassName")
	return ok and cn or nil
end

local function nameOf(inst)
	local ok, n = pcall(index, inst, "Name")
	return ok and n or "?"
end

----------------------------------------------------------------------
-- Encoding: base64, md5, lz4
----------------------------------------------------------------------
local B64CHARS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local B64LUT = buffer.fromstring(B64CHARS)

local function base64Luau(s)
	local n = #s
	if n == 0 then
		return ""
	end
	local src = buffer.fromstring(s)
	local out = buffer.create(((n + 2) // 3) * 4)
	local rd, wr, lut = buffer.readu8, buffer.writeu8, B64LUT
	local i, o = 0, 0
	while i + 2 < n do
		local v = rd(src, i) * 65536 + rd(src, i + 1) * 256 + rd(src, i + 2)
		wr(out, o, rd(lut, v // 262144))
		wr(out, o + 1, rd(lut, (v // 4096) % 64))
		wr(out, o + 2, rd(lut, (v // 64) % 64))
		wr(out, o + 3, rd(lut, v % 64))
		i += 3
		o += 4
	end
	local rem = n - i
	if rem == 1 then
		local v = rd(src, i) * 65536
		wr(out, o, rd(lut, v // 262144))
		wr(out, o + 1, rd(lut, (v // 4096) % 64))
		wr(out, o + 2, 61)
		wr(out, o + 3, 61)
	elseif rem == 2 then
		local v = rd(src, i) * 65536 + rd(src, i + 1) * 256
		wr(out, o, rd(lut, v // 262144))
		wr(out, o + 1, rd(lut, (v // 4096) % 64))
		wr(out, o + 2, rd(lut, (v // 64) % 64))
		wr(out, o + 3, 61)
	end
	return buffer.tostring(out)
end

-- EncodingService is an engine service, so every client has it: native zstd, base64 and md5. Each one is used
-- only after a known-answer test, and the executor's own functions still come first where they exist.
local Encoding = {}
do
	local okS, es = pcall(game.GetService, game, "EncodingService")
	if okS and es and not ENV.noEncodingService and Options.UseEncodingService ~= false then
		local okA, zstdAlgo = pcall(function()
			return Enum.CompressionAlgorithm.Zstd
		end)
		if okA and zstdAlgo then
			local probe = string.rep("SSI zstd probe 0123456789 ", 40) .. "\0\1\2\255tail"
			local okC, c = pcall(function()
				return es:CompressBuffer(buffer.fromstring(probe), zstdAlgo, 3)
			end)
			if okC and typeof(c) == "buffer" and buffer.len(c) < #probe and buffer.readu32(c, 0) == 0xFD2FB528 then
				local okD, d = pcall(function()
					return es:DecompressBuffer(c, zstdAlgo)
				end)
				if okD and typeof(d) == "buffer" and buffer.tostring(d) == probe then
					Encoding.zstd = function(str, level)
						local ok, out = pcall(function()
							return es:CompressBuffer(buffer.fromstring(str), zstdAlgo, level)
						end)
						return ok and typeof(out) == "buffer" and buffer.tostring(out) or nil
					end
					Encoding.unzstd = function(buf, off, len)
						local part = buffer.create(len)
						buffer.copy(part, 0, buf, off, len)
						local ok, out = pcall(function()
							return es:DecompressBuffer(part, zstdAlgo)
						end)
						return ok and typeof(out) == "buffer" and out or nil
					end
				end
			end
		end
		local long = {}
		for i = 1, 300 do
			long[i] = string.char((i * 7) % 256)
		end
		long = table.concat(long)
		local okB, b = pcall(function()
			return buffer.tostring(es:Base64Encode(buffer.fromstring("\0\1\255hello")))
		end)
		local okL, l = pcall(function()
			return buffer.tostring(es:Base64Encode(buffer.fromstring(long)))
		end)
		if okB and b == "AAH/aGVsbG8=" and okL and l == base64Luau(long) then
			Encoding.base64 = function(str)
				local ok, out = pcall(function()
					return es:Base64Encode(buffer.fromstring(str))
				end)
				return ok and typeof(out) == "buffer" and buffer.tostring(out) or nil
			end
		end
		local okH, hashAlgo = pcall(function()
			return Enum.HashAlgorithm.Md5
		end)
		if okH and hashAlgo then
			local function viaEs(str)
				local ok, h = pcall(function()
					return es:ComputeBufferHash(buffer.fromstring(str), hashAlgo)
				end)
				if ok and typeof(h) == "buffer" and buffer.len(h) == 16 then
					return buffer.tostring(h)
				elseif ok and type(h) == "string" and #h == 32 and h:match("^%x+$") then
					return (h:gsub("%x%x", function(x)
						return string.char(tonumber(x, 16))
					end))
				end
				return nil
			end
			Encoding.md5Probe = viaEs
		end
	end
end

local base64 = base64Luau
if Encoding.base64 then
	base64 = function(str)
		if str == "" then
			return ""
		end
		return Encoding.base64(str) or base64Luau(str)
	end
end
if X.b64 then
	local ok, a = pcall(X.b64, "hello")
	local ok2, b = pcall(X.b64, "\0\1\255")
	if ok and ok2 and a == "aGVsbG8=" and b == "AAH/" then
		base64 = function(s)
			if s == "" then
				return ""
			end
			local okc, r = pcall(X.b64, s)
			if okc and type(r) == "string" then
				return r
			end
			return base64Luau(s)
		end
	end
end

local md5Luau
do
	local band, bor, bxor, bnot, lrot = bit32.band, bit32.bor, bit32.bxor, bit32.bnot, bit32.lrotate
	local K = table.create(64)
	for i = 0, 63 do
		K[i] = math.floor(math.abs(math.sin(i + 1)) * 2 ^ 32) % 2 ^ 32
	end
	local S = {
		7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
		5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20,
		4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
		6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21,
	}
	function md5Luau(msg)
		local len = #msg
		local padLen = ((55 - len) % 64) + 1
		local total = len + padLen + 8
		local b = buffer.create(total)
		buffer.writestring(b, 0, msg)
		buffer.writeu8(b, len, 0x80)
		local bits = len * 8
		buffer.writeu32(b, total - 8, bits % 2 ^ 32)
		buffer.writeu32(b, total - 4, bits // 2 ^ 32)
		local a0, b0, c0, d0 = 0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476
		local M = table.create(16)
		for off = 0, total - 1, 64 do
			for j = 0, 15 do
				M[j] = buffer.readu32(b, off + j * 4)
			end
			local A, B, C, D = a0, b0, c0, d0
			for i = 0, 63 do
				local F, g
				if i < 16 then
					F = bor(band(B, C), band(bnot(B), D))
					g = i
				elseif i < 32 then
					F = bor(band(D, B), band(bnot(D), C))
					g = (5 * i + 1) % 16
				elseif i < 48 then
					F = bxor(B, C, D)
					g = (3 * i + 5) % 16
				else
					F = bxor(C, bor(B, bnot(D)))
					g = (7 * i) % 16
				end
				F = (F + A + K[i] + M[g]) % 2 ^ 32
				A = D
				D = C
				C = B
				B = (B + lrot(F, S[i + 1])) % 2 ^ 32
			end
			a0 = (a0 + A) % 2 ^ 32
			b0 = (b0 + B) % 2 ^ 32
			c0 = (c0 + C) % 2 ^ 32
			d0 = (d0 + D) % 2 ^ 32
		end
		return string.pack("<I4I4I4I4", a0, b0, c0, d0)
	end
end

local md5 = md5Luau
if X.hash then
	local function viaNative(s)
		local ok, hex = pcall(X.hash, s, "md5")
		if not ok or type(hex) ~= "string" or #hex ~= 32 then
			ok, hex = pcall(X.hash, s, "MD5")
		end
		if ok and type(hex) == "string" and #hex == 32 and hex:match("^%x+$") then
			return (hex:gsub("%x%x", function(h)
				return string.char(tonumber(h, 16))
			end))
		end
		return nil
	end
	if viaNative("") == md5Luau("") and viaNative("abc") == md5Luau("abc") then
		md5 = function(s)
			return viaNative(s) or md5Luau(s)
		end
	end
end
if md5 == md5Luau and Encoding.md5Probe then
	local viaEs = Encoding.md5Probe
	if viaEs("") == md5Luau("") and viaEs("abc") == md5Luau("abc") then
		md5 = function(s)
			return viaEs(s) or md5Luau(s)
		end
	end
end

local function lz4Luau(src, srcOff, srcLen, outLen)
	local dst = buffer.create(outLen)
	local rd, wr = buffer.readu8, buffer.writeu8
	local ip, ie, op = srcOff, srcOff + srcLen, 0
	while ip < ie do
		local token = rd(src, ip)
		ip += 1
		local lit = token // 16
		if lit == 15 then
			repeat
				local x = rd(src, ip)
				ip += 1
				lit += x
			until x ~= 255
		end
		if lit > 0 then
			buffer.copy(dst, op, src, ip, lit)
			op += lit
			ip += lit
		end
		if ip >= ie then
			break
		end
		local offset = buffer.readu16(src, ip)
		ip += 2
		local ml = token % 16
		if ml == 15 then
			repeat
				local x = rd(src, ip)
				ip += 1
				ml += x
			until x ~= 255
		end
		ml += 4
		local mp = op - offset
		if offset >= ml then
			buffer.copy(dst, op, dst, mp, ml)
			op += ml
		else
			for k = 0, ml - 1 do
				wr(dst, op + k, rd(dst, mp + k))
			end
			op += ml
		end
	end
	return dst
end

local function lz4(src, srcOff, srcLen, outLen)
	if X.lz4decompress then
		local ok, out = pcall(X.lz4decompress, buffer.readstring(src, srcOff, srcLen), outLen)
		if ok and type(out) == "string" and #out == outLen then
			return buffer.fromstring(out)
		end
	end
	return lz4Luau(src, srcOff, srcLen, outLen)
end

-- LZ4 block compressor (greedy, 64K hash table). Returns the output buffer and its used length.
local function lz4CompressLuau(src, n)
	local dst = buffer.create(n + n // 255 + 16)
	local rd8, rd32, wr8 = buffer.readu8, buffer.readu32, buffer.writeu8
	local op, anchor = 0, 0
	if n >= 13 then
		local ht = buffer.create(262144) -- position + 1 per hash slot, 0 = empty
		local ip = 0
		local mflimit, matchlimit = n - 12, n - 5
		local skip = 64
		while ip < mflimit do
			local seq = rd32(src, ip)
			local hp = ((seq * 2654435761) // 65536 % 65536) * 4
			local ref = buffer.readu32(ht, hp) - 1
			buffer.writeu32(ht, hp, ip + 1)
			if ref >= 0 and ip - ref < 65536 and rd32(src, ref) == seq then
				local p, q = ip + 4, ref + 4
				while p + 4 <= matchlimit and rd32(src, p) == rd32(src, q) do
					p += 4
					q += 4
				end
				while p < matchlimit and rd8(src, p) == rd8(src, q) do
					p += 1
					q += 1
				end
				local lit, ml = ip - anchor, p - ip - 4
				local tokPos = op
				op += 1
				local tok
				if lit >= 15 then
					tok = 240
					local l = lit - 15
					while l >= 255 do
						wr8(dst, op, 255)
						op += 1
						l -= 255
					end
					wr8(dst, op, l)
					op += 1
				else
					tok = lit * 16
				end
				if lit > 0 then
					buffer.copy(dst, op, src, anchor, lit)
					op += lit
				end
				buffer.writeu16(dst, op, ip - ref)
				op += 2
				if ml >= 15 then
					tok += 15
					local l = ml - 15
					while l >= 255 do
						wr8(dst, op, 255)
						op += 1
						l -= 255
					end
					wr8(dst, op, l)
					op += 1
				else
					tok += ml
				end
				wr8(dst, tokPos, tok)
				ip, anchor, skip = p, p, 64
			else
				ip += skip // 64 -- step grows on incompressible data
				skip += 1
			end
		end
	end
	local lit = n - anchor
	if lit >= 15 then
		wr8(dst, op, 240)
		op += 1
		local l = lit - 15
		while l >= 255 do
			wr8(dst, op, 255)
			op += 1
			l -= 255
		end
		wr8(dst, op, l)
		op += 1
	else
		wr8(dst, op, lit * 16)
		op += 1
	end
	if lit > 0 then
		buffer.copy(dst, op, src, anchor, lit)
		op += lit
	end
	return dst, op
end

-- The executor's lz4compress is used only if its output round-trips through the decompressor above
local lz4NativeCompress
if X.lz4compress then
	local probe = string.rep("SSI lz4 probe 0123456789 ", 40) .. "tail"
	local ok, c = pcall(X.lz4compress, probe)
	if ok and type(c) == "string" and #c < #probe then
		local okD, d = pcall(lz4Luau, buffer.fromstring(c), 0, #c, #probe)
		if okD and buffer.tostring(d) == probe then
			lz4NativeCompress = X.lz4compress
		end
	end
end

local function lz4Compress(s)
	if lz4NativeCompress then
		local ok, c = pcall(lz4NativeCompress, s)
		if ok and type(c) == "string" and #c > 0 then
			return c
		end
	end
	local b, len = lz4CompressLuau(buffer.fromstring(s), #s)
	return buffer.readstring(b, 0, len)
end

-- Chunk compression for the binary writer. Roblox reads LZ4 and zstd chunks (zstd is told apart by its magic
-- number). zstd goes through EncodingService, so it's native on every client and makes smaller files.
local Compression = { name = "none" }
do
	local want = Options.Compress
	if type(want) == "string" then
		want = string.lower(want)
	end
	local level = math.clamp(math.floor(tonumber(Options.CompressionLevel) or 6), 1, 22)
	if want == true or want == "zstd" then
		if Encoding.zstd then
			Compression.name = "zstd"
			Compression.compress = function(str)
				return Encoding.zstd(str, level) or lz4Compress(str)
			end
		else
			want = "lz4"
		end
	end
	if want == "lz4" then
		Compression.name = lz4NativeCompress and "lz4 (native)" or "lz4 (luau)"
		Compression.compress = lz4Compress
	end
end

----------------------------------------------------------------------
-- XML text helpers
----------------------------------------------------------------------
local anonymize = function(s)
	return s
end
if Options.Anonymous and Players.LocalPlayer then
	local lp = Players.LocalPlayer
	local repl = {}
	local function add(from, to)
		if type(from) == "string" and #from >= 3 then
			table.insert(repl, { from, to })
		end
	end
	local a = type(Options.Anonymous) == "table" and Options.Anonymous or {}
	local name, id = tostring(a.Name or "Player"), tostring(a.UserId or "1")
	add(lp.Name, name)
	add(lp.DisplayName, name)
	add(tostring(lp.UserId), id)
	anonymize = function(s)
		for _, r in repl do
			if string.find(s, r[1], 1, true) then
				local parts = string.split(s, r[1])
				s = table.concat(parts, r[2])
			end
		end
		return s
	end
end

local XML_ESC = { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;", ['"'] = "&quot;" }
for c = 0, 31 do
	if c ~= 9 and c ~= 10 then
		XML_ESC[string.char(c)] = "&#" .. c .. ";"
	end
end
XML_ESC["\127"] = "&#127;"
local XML_ESC_PATTERN = '[&<>"%c\127]'

local function esc(s)
	return (string.gsub(s, XML_ESC_PATTERN, XML_ESC))
end

-- Roblox's XML reader keeps only the first CDATA section, so text containing "]]>" is escaped instead
local function cdata(s)
	if string.find(s, "]]>", 1, true) then
		return esc(s)
	end
	return "<![CDATA[" .. s .. "]]>"
end

local function fnum(x) -- float
	if x ~= x then
		return "NAN"
	elseif x == math.huge then
		return "INF"
	elseif x == -math.huge then
		return "-INF"
	elseif x == 0 then
		return if 1 / x < 0 then "-0" else "0"
	end
	if x == math.floor(x) and math.abs(x) < 1e15 then
		return string.format("%d", x)
	end
	return string.format("%.9g", x)
end

local function fdouble(x)
	if x ~= x then
		return "NAN"
	elseif x == math.huge then
		return "INF"
	elseif x == -math.huge then
		return "-INF"
	elseif x == 0 then
		return if 1 / x < 0 then "-0" else "0"
	end
	if x == math.floor(x) and math.abs(x) < 1e15 then
		return string.format("%d", x)
	end
	return string.format("%.17g", x)
end

local function fint(x)
	x = tonumber(x) or 0
	if x ~= x then
		return "0"
	end
	return string.format("%d", x)
end

----------------------------------------------------------------------
-- Attribute / tag / misc binary encoders (fallbacks when hidden reads fail)
----------------------------------------------------------------------
local pack = string.pack

local function packString(s)
	return pack("<I4", #s) .. s
end

local ATTR_ENCODERS
ATTR_ENCODERS = {
	string = function(v)
		return 0x02, packString(v)
	end,
	boolean = function(v)
		return 0x03, pack("<B", v and 1 or 0)
	end,
	number = function(v)
		return 0x06, pack("<d", v)
	end,
	UDim = function(v)
		return 0x09, pack("<fi4", v.Scale, v.Offset)
	end,
	UDim2 = function(v)
		return 0x0A, pack("<fi4fi4", v.X.Scale, v.X.Offset, v.Y.Scale, v.Y.Offset)
	end,
	BrickColor = function(v)
		return 0x0E, pack("<I4", v.Number)
	end,
	Color3 = function(v)
		return 0x0F, pack("<fff", v.R, v.G, v.B)
	end,
	Vector2 = function(v)
		return 0x10, pack("<ff", v.X, v.Y)
	end,
	Vector3 = function(v)
		return 0x11, pack("<fff", v.X, v.Y, v.Z)
	end,
	CFrame = function(v)
		local x, y, z, r00, r01, r02, r10, r11, r12, r20, r21, r22 = v:GetComponents()
		-- Axis-aligned rotations use a one-byte id: 6 * (RightVector normal) + (UpVector normal) + 1
		local function axis(a, b, c)
			if a == 1 and b == 0 and c == 0 then return 0 end
			if a == 0 and b == 1 and c == 0 then return 1 end
			if a == 0 and b == 0 and c == 1 then return 2 end
			if a == -1 and b == 0 and c == 0 then return 3 end
			if a == 0 and b == -1 and c == 0 then return 4 end
			if a == 0 and b == 0 and c == -1 then return 5 end
			return nil
		end
		local nx, ny = axis(r00, r10, r20), axis(r01, r11, r21)
		if nx and ny and nx % 3 ~= ny % 3 then
			return 0x14, pack("<fffB", x, y, z, 6 * nx + ny + 1)
		end
		return 0x14, pack("<fffBfffffffff", x, y, z, 0, r00, r01, r02, r10, r11, r12, r20, r21, r22)
	end,
	EnumItem = function(v)
		return 0x15, packString(tostring(v.EnumType)) .. pack("<I4", v.Value)
	end,
	NumberSequence = function(v)
		local parts = { pack("<I4", #v.Keypoints) }
		for _, k in v.Keypoints do
			table.insert(parts, pack("<fff", k.Envelope, k.Time, k.Value))
		end
		return 0x17, table.concat(parts)
	end,
	ColorSequence = function(v)
		local parts = { pack("<I4", #v.Keypoints) }
		for _, k in v.Keypoints do
			table.insert(parts, pack("<fffff", 0, k.Time, k.Value.R, k.Value.G, k.Value.B))
		end
		return 0x19, table.concat(parts)
	end,
	NumberRange = function(v)
		return 0x1B, pack("<ff", v.Min, v.Max)
	end,
	Rect = function(v)
		return 0x1C, pack("<ffff", v.Min.X, v.Min.Y, v.Max.X, v.Max.Y)
	end,
	Font = function(v)
		local okw, w = pcall(index, v, "Weight")
		local oks, st = pcall(index, v, "Style")
		return 0x21, pack("<I2B", okw and w.Value or 400, oks and st.Value or 0) .. packString(v.Family) .. packString("")
	end,
}

local function encodeAttributes(inst)
	local ok, attrs = pcall(inst.GetAttributes, inst)
	if not ok or type(attrs) ~= "table" or next(attrs) == nil then
		return ""
	end
	local names = {}
	for name in attrs do
		table.insert(names, name)
	end
	table.sort(names)
	local parts, count = {}, 0
	for _, name in names do
		local v = attrs[name]
		local enc = ATTR_ENCODERS[typeof(v)]
		if enc then
			local okE, id, data = pcall(enc, v)
			if okE then
				count += 1
				table.insert(parts, packString(name) .. pack("<B", id) .. data)
			end
		end
	end
	return pack("<I4", count) .. table.concat(parts)
end

local function encodeTags(inst)
	local ok, tags = pcall(inst.GetTags, inst)
	if not ok or type(tags) ~= "table" or #tags == 0 then
		return ""
	end
	return table.concat(tags, "\0")
end

local TERRAIN_COLOR_ORDER = {
	"Grass", "Slate", "Concrete", "Brick", "Sand", "WoodPlanks", "Rock", "Glacier", "Snow", "Sandstone", "Mud",
	"Basalt", "Ground", "CrackedLava", "Asphalt", "Cobblestone", "Ice", "LeafyGrass", "Salt", "Limestone", "Pavement",
}

local function encodeMaterialColors(terrain)
	local parts = { string.rep("\0", 6) }
	for _, name in TERRAIN_COLOR_ORDER do
		local ok, c = pcall(terrain.GetMaterialColor, terrain, Enum.Material[name])
		if not ok then
			c = Color3.new()
		end
		table.insert(parts, pack("<BBB", math.floor(c.R * 255 + 0.5), math.floor(c.G * 255 + 0.5), math.floor(c.B * 255 + 0.5)))
	end
	return table.concat(parts)
end

local function encodeCollisionGroups()
	local ok, groups = pcall(function()
		return game:GetService("PhysicsService"):GetRegisteredCollisionGroups()
	end)
	if not ok or type(groups) ~= "table" or #groups == 0 then
		return nil
	end
	local parts = { pack("<BB", 1, #groups) }
	for i, g in groups do
		local mask = g.mask
		if mask >= 2 ^ 31 then
			mask -= 2 ^ 32
		end
		table.insert(parts, pack("<BBi4B", i - 1, 4, mask, #g.name) .. g.name)
	end
	return table.concat(parts)
end

----------------------------------------------------------------------
-- Binary (rbxm) reader, used to read hidden properties through SerializationService
----------------------------------------------------------------------
local Oracle = { available = false, values = setmetatable({}, { __mode = "k" }), stats = { batches = 0, instances = 0, failed = 0 } }

do
	local rd8, rd32 = buffer.readu8, buffer.readu32
	local tmp = buffer.create(4)

	local function readStr(b, pos)
		local len = rd32(b, pos)
		return buffer.readstring(b, pos + 4, len), pos + 4 + len
	end

	local function interleavedU32(b, pos, n)
		local t = table.create(n)
		for i = 0, n - 1 do
			t[i + 1] = rd8(b, pos + i) * 16777216 + rd8(b, pos + n + i) * 65536 + rd8(b, pos + 2 * n + i) * 256
				+ rd8(b, pos + 3 * n + i)
		end
		return t, pos + 4 * n
	end

	local function unzig(u)
		if u % 2 == 0 then
			return u / 2
		end
		return -(u + 1) / 2
	end

	local function interleavedI32(b, pos, n)
		local t, p = interleavedU32(b, pos, n)
		for i = 1, n do
			t[i] = unzig(t[i])
		end
		return t, p
	end

	local function referents(b, pos, n)
		local t, p = interleavedI32(b, pos, n)
		local acc = 0
		for i = 1, n do
			acc += t[i]
			t[i] = acc
		end
		return t, p
	end

	-- Rotation-id normals, in id order: +X, +Y, +Z, -X, -Y, -Z
	local NORMALS = {
		Enum.NormalId.Right, Enum.NormalId.Top, Enum.NormalId.Back,
		Enum.NormalId.Left, Enum.NormalId.Bottom, Enum.NormalId.Front,
	}

	local function rotFloat(u)
		local bits = u // 2 + (u % 2) * 2147483648
		buffer.writeu32(tmp, 0, bits)
		return buffer.readf32(tmp, 0)
	end

	local function floats(b, pos, n)
		local t, p = interleavedU32(b, pos, n)
		for i = 1, n do
			t[i] = rotFloat(t[i])
		end
		return t, p
	end

	-- Returns an array of n values, or nil for unsupported types
	local function decodeValues(typeId, b, pos, n, sstr)
		if typeId == 0x01 then
			local t = table.create(n)
			for i = 1, n do
				t[i], pos = readStr(b, pos)
			end
			return t
		elseif typeId == 0x02 then
			local t = table.create(n)
			for i = 1, n do
				t[i] = rd8(b, pos + i - 1) ~= 0
			end
			return t
		elseif typeId == 0x03 then
			return (interleavedI32(b, pos, n))
		elseif typeId == 0x04 then
			return (floats(b, pos, n))
		elseif typeId == 0x05 then
			local t = table.create(n)
			for i = 1, n do
				t[i] = buffer.readf64(b, pos + (i - 1) * 8)
			end
			return t
		elseif typeId == 0x0C then
			local r, p = floats(b, pos, n)
			local g, p2 = floats(b, p, n)
			local bl = floats(b, p2, n)
			local t = table.create(n)
			for i = 1, n do
				t[i] = Color3.new(r[i], g[i], bl[i])
			end
			return t
		elseif typeId == 0x0D then
			local x, p = floats(b, pos, n)
			local y = floats(b, p, n)
			local t = table.create(n)
			for i = 1, n do
				t[i] = Vector2.new(x[i], y[i])
			end
			return t
		elseif typeId == 0x0E then
			local x, p = floats(b, pos, n)
			local y, p2 = floats(b, p, n)
			local z = floats(b, p2, n)
			local t = table.create(n)
			for i = 1, n do
				t[i] = Vector3.new(x[i], y[i], z[i])
			end
			return t
		elseif typeId == 0x10 or typeId == 0x1E then
			-- CFrame: per value a rotation id (or 0 + nine floats), then x/y/z float planes.
			-- OptionalCoordinateFrame: 0x10 + CFrames, then 0x02 + one presence byte each (absent = false).
			local p = pos
			if typeId == 0x1E then
				p += 1
			end
			local rots = table.create(n)
			for i = 1, n do
				local id = rd8(b, p)
				p += 1
				if id == 0 then
					local m = table.create(9)
					for k = 1, 9 do
						m[k] = buffer.readf32(b, p)
						p += 4
					end
					rots[i] = m
				else
					rots[i] = id
				end
			end
			local xs, p2 = floats(b, p, n)
			local ys, p3 = floats(b, p2, n)
			local zs, p4 = floats(b, p3, n)
			local t = table.create(n)
			for i = 1, n do
				local r = rots[i]
				if type(r) == "table" then
					t[i] = CFrame.new(xs[i], ys[i], zs[i], r[1], r[2], r[3], r[4], r[5], r[6], r[7], r[8], r[9])
				else
					local nx, ny = (r - 1) // 6, (r - 1) % 6
					t[i] = CFrame.fromMatrix(Vector3.new(xs[i], ys[i], zs[i]), Vector3.FromNormalId(NORMALS[nx + 1]), Vector3.FromNormalId(NORMALS[ny + 1]))
				end
			end
			if typeId == 0x1E then
				p = p4 + 1
				for i = 1, n do
					if rd8(b, p + i - 1) == 0 then
						t[i] = false
					end
				end
			end
			return t
		elseif typeId == 0x12 then
			return (interleavedU32(b, pos, n))
		elseif typeId == 0x1A then
			local t = table.create(n)
			for i = 1, n do
				t[i] = Color3.fromRGB(rd8(b, pos + i - 1), rd8(b, pos + n + i - 1), rd8(b, pos + 2 * n + i - 1))
			end
			return t
		elseif typeId == 0x1B then
			local t = table.create(n)
			for i = 0, n - 1 do
				local hi = 0
				local lo = 0
				for k = 0, 3 do
					hi = hi * 256 + rd8(b, pos + k * n + i)
				end
				for k = 4, 7 do
					lo = lo * 256 + rd8(b, pos + k * n + i)
				end
				t[i + 1] = unzig(hi * 4294967296 + lo)
			end
			return t
		elseif typeId == 0x1C then
			local idx = interleavedU32(b, pos, n)
			local t = table.create(n)
			for i = 1, n do
				t[i] = sstr[idx[i] + 1] or ""
			end
			return t
		elseif typeId == 0x22 then
			-- Content: source types (0 none, 1 uri, 2 object), then the uri strings in order
			local kinds, p = interleavedI32(b, pos, n)
			local count = rd32(b, p)
			p += 4
			local uris = table.create(count)
			for i = 1, count do
				uris[i], p = readStr(b, p)
			end
			local t, u = table.create(n), 0
			for i = 1, n do
				if kinds[i] == 1 then
					u += 1
					t[i] = uris[u] or ""
				else
					t[i] = ""
				end
			end
			return t
		end
		return nil
	end

	-- Parses an rbxm buffer. Returns roots (array of {class, props}) in PRNT order.
	function Oracle.parse(buf)
		if buffer.readstring(buf, 0, 8) ~= "<roblox!" then
			error("not a binary roblox file")
		end
		local total = buffer.len(buf)
		local pos = 32
		local classes = {} -- id -> { name, refs }
		local refInfo = {} -- referent -> { classId, index }
		local propsByRef = {}
		local sstr = {}
		local rootOrder = {}
		while pos + 16 <= total do
			local name = buffer.readstring(buf, pos, 4)
			local clen = rd32(buf, pos + 4)
			local ulen = rd32(buf, pos + 8)
			pos += 16
			local data
			if clen == 0 then
				data = buffer.create(ulen)
				buffer.copy(data, 0, buf, pos, ulen)
				pos += ulen
			else
				if rd32(buf, pos) == 0xFD2FB528 then
					data = Encoding.unzstd and Encoding.unzstd(buf, pos, clen)
					if not data or buffer.len(data) ~= ulen then
						error("zstd-compressed chunk that EncodingService couldn't decompress")
					end
				else
					data = lz4(buf, pos, clen, ulen)
				end
				pos += clen
			end
			if name == "SSTR" then
				local count = rd32(data, 4)
				local p = 8
				for i = 1, count do
					p += 16
					sstr[i], p = readStr(data, p)
				end
			elseif name == "INST" then
				local id = rd32(data, 0)
				local cname, p = readStr(data, 4)
				local count = rd32(data, p + 1)
				local refs = referents(data, p + 5, count)
				classes[id] = { name = cname, refs = refs }
				for i, r in refs do
					refInfo[r] = { id, i }
					propsByRef[r] = {}
				end
			elseif name == "PROP" then
				local id = rd32(data, 0)
				local pname, p = readStr(data, 4)
				local typeId = rd8(data, p)
				local cls = classes[id]
				if cls then
					local okD, values = pcall(decodeValues, typeId, data, p + 1, #cls.refs, sstr)
					if okD and values then
						for i, r in cls.refs do
							propsByRef[r][pname] = values[i]
						end
					end
				end
			elseif name == "PRNT" then
				local count = rd32(data, 1)
				local children, p = referents(data, 5, count)
				local parents = referents(data, p, count)
				for i = 1, count do
					if parents[i] == -1 then
						table.insert(rootOrder, children[i])
					end
				end
			elseif name == "END\0" then
				break
			end
		end
		local roots = {}
		for _, r in rootOrder do
			local info = refInfo[r]
			table.insert(roots, { class = info and classes[info[1]].name, props = propsByRef[r] or {} })
		end
		return roots
	end

	local SerializationService
	local function serialize(list)
		local ok, res = pcall(function()
			return SerializationService:SerializeInstancesAsync(list)
		end)
		if ok then
			return res
		end
		if X.setidentity then
			local prev = X.getidentity and select(2, pcall(X.getidentity))
			pcall(X.setidentity, 8)
			ok, res = pcall(function()
				return SerializationService:SerializeInstancesAsync(list)
			end)
			if type(prev) == "number" then
				pcall(X.setidentity, prev)
			end
			if ok then
				return res
			end
		end
		return nil, res
	end

	function Oracle.init()
		if not Options.UseSerializationService then
			return false
		end
		local ok, svc = pcall(game.GetService, game, "SerializationService")
		if not ok or not svc then
			return false
		end
		SerializationService = svc
		local probe = Instance.new("Part")
		probe.Name = "SleepySaves_Probe"
		local buf, err = serialize({ probe })
		probe:Destroy()
		if typeof(buf) ~= "buffer" then
			log("SerializationService unavailable: " .. tostring(err))
			return false
		end
		local okP, roots = pcall(Oracle.parse, buf)
		if not okP or not roots[1] or roots[1].props.Name ~= "SleepySaves_Probe" then
			log("SerializationService output could not be parsed: " .. tostring(okP and "unexpected layout" or roots))
			return false
		end
		Oracle.available = true
		return true
	end

	local function fetchBatch(list)
		if ENV.trace then
			trace("oracle batch of " .. #list .. " starting with " .. nameOf(list[1]))
		end
		local buf = serialize(list)
		if typeof(buf) == "buffer" then
			local okP, roots = pcall(Oracle.parse, buf)
			if okP and #roots == #list then
				local matched = true
				for i, inst in list do
					if roots[i].props.Name ~= nameOf(inst) then
						matched = false
						break
					end
				end
				if matched then
					for i, inst in list do
						Oracle.values[inst] = roots[i].props
					end
					Oracle.stats.instances += #list
					return
				end
			end
		end
		if #list == 1 then
			Oracle.stats.failed += 1
			return
		end
		local mid = #list // 2
		fetchBatch({ table.unpack(list, 1, mid) })
		fetchBatch({ table.unpack(list, mid + 1) })
	end

	local function parentOf(inst)
		local ok, p = pcall(index, inst, "Parent")
		return ok and p or nil
	end

	-- A batch never holds an instance together with one of its ancestors: the serializer writes descendants
	-- inside their ancestor, the root count no longer matches, and the batch would be split again and again
	-- (each SerializeInstancesAsync call can cost a frame).
	function Oracle.fetch(instances)
		if not Oracle.available then
			return
		end
		local pending = instances
		while #pending > 0 do
			local deferred = {}
			local batch, members, ancestors = {}, {}, {}
			local function flushBatch()
				if #batch > 0 then
					Oracle.stats.batches += 1
					fetchBatch(batch)
					maybeYield()
				end
				batch, members, ancestors = {}, {}, {}
			end
			for _, inst in pending do
				local clash = ancestors[inst] == true
				local p = parentOf(inst)
				local chain = {}
				while p and not clash do
					if members[p] then
						clash = true
					end
					table.insert(chain, p)
					p = parentOf(p)
				end
				if clash then
					table.insert(deferred, inst)
				else
					table.insert(batch, inst)
					members[inst] = true
					for _, a in chain do
						ancestors[a] = true
					end
					if #batch >= Options.OracleBatch then
						flushBatch()
					end
				end
			end
			flushBatch()
			pending = deferred
		end
	end
end

----------------------------------------------------------------------
-- API: which properties each class serializes
----------------------------------------------------------------------
local API = { classes = nil, source = "none", propCache = {} }

local SKIP_PROPS = {
	Parent = true, UniqueId = true, HistoryId = true, ScriptGuid = true, Capabilities = true,
	DefinesCapabilities = true, Archivable = true,
}

local SERIALIZABLE_TYPES = {
	bool = true, int = true, int64 = true, float = true, double = true, string = true, ProtectedString = true,
	BinaryString = true, SharedString = true, Content = true, ContentId = true, Vector2 = true, Vector3 = true,
	Vector2int16 = true, Vector3int16 = true, CFrame = true, OptionalCoordinateFrame = true, Color3 = true,
	Color3uint8 = true, BrickColor = true, UDim = true, UDim2 = true, Rect = true, NumberSequence = true,
	ColorSequence = true, NumberRange = true, Faces = true, Axes = true, PhysicalProperties = true, Ray = true,
	Font = true, NetAssetRef = true,
}

local REFLECTION_TYPE_MAP = {
	CoordinateFrame = "CFrame", Rect2D = "Rect", Vector3Int16 = "Vector3int16", Vector2Int16 = "Vector2int16",
}

local function httpGet(url)
	if X.HttpGet then
		local ok, r = pcall(X.HttpGet, url)
		return ok and type(r) == "string" and r or nil
	end
	local ok, r = pcall(function()
		-- selene: allow(incorrect_standard_library_use)
		return game:HttpGet(url, true) -- executors add HttpGet to game
	end)
	if ok and type(r) == "string" and #r > 0 then
		return r
	end
	if X.httpget then
		ok, r = pcall(X.httpget, game, url, true)
		if ok and type(r) == "string" and #r > 0 then
			return r
		end
	end
	if X.request then
		ok, r = pcall(X.request, { Url = url, Method = "GET" })
		if ok and type(r) == "table" and type(r.Body) == "string" and (r.StatusCode == nil or r.StatusCode < 300) then
			return r.Body
		end
	end
	return nil
end

local function safeReadFile(path)
	if not (X.readfile and X.isfile) then
		return nil
	end
	local okI, exists = pcall(X.isfile, path)
	if not okI or not exists then
		return nil
	end
	local ok, data = pcall(X.readfile, path)
	return ok and type(data) == "string" and data or nil
end

local function ensureFolder(path)
	if not X.makefolder then
		return
	end
	local sofar = ""
	for part in string.gmatch(path, "[^/\\]+") do -- each level, for executors whose makefolder makes only one
		sofar = if sofar == "" then part else sofar .. "/" .. part
		local exists = X.isfolder and select(2, pcall(X.isfolder, sofar))
		if exists ~= true then
			pcall(X.makefolder, sofar)
		end
	end
end

-- Where Sleepy Saves' files go, inside the executor's workspace folder (writefile paths are relative to it on every
-- executor): Options.Folder when this executor can make it and write into it, else the workspace folder itself.
-- Without that, an executor with no makefolder, or a writefile that can't create folders, would lose the save.
-- Decided once, on first use, by writing a small test file.
local folderChoice
local function outFolder()
	if folderChoice ~= nil then
		return folderChoice
	end
	local folder = string.gsub(tostring(Options.Folder or ""), "[/\\]+$", "")
	folderChoice = folder
	if folder == "" or not X.writefile or ENV.capture then
		return folder
	end
	ensureFolder(folder)
	local probe = folder .. "/sleepysaves-write-test.txt"
	local wrote = pcall(X.writefile, probe, "ok")
	if wrote and (not X.readfile or safeReadFile(probe) == "ok") then
		if X.delfile then
			pcall(X.delfile, probe)
		end
	else
		folderChoice = ""
		warnf(("can't write into the %q folder on this executor, so files go straight into its workspace folder")
			:format(folder))
	end
	return folderChoice
end
local function inFolder(name)
	local folder = outFolder()
	return if folder == "" then name else folder .. "/" .. name
end

local function decodeDump(text)
	local ok, dump = pcall(HttpService.JSONDecode, HttpService, text)
	if ok and type(dump) == "table" then
		local classes = dump.Classes or dump
		if type(classes) == "table" and #classes > 100 then
			return classes
		end
	end
	return nil
end

local function cdnDumpURLs()
	-- Dumps that match this client's version, from Roblox's own deploy history
	local okV, v = pcall(version)
	local minor = okV and type(v) == "string" and v:match("^%d+%.(%d+)")
	if not minor then
		return {}
	end
	local history = httpGet("https://setup.rbxcdn.com/DeployHistory.txt")
	if not history then
		return {}
	end
	local urls = {}
	local lines = string.split(history, "\n")
	for i = #lines, math.max(1, #lines - 400), -1 do
		local line = lines[i]
		local hash = line:match("(version%-%x+)")
		local fv = line:match("file version: 0, (%d+),")
		if hash and fv == minor and line:find("Studio") then
			table.insert(urls, "https://setup.rbxcdn.com/" .. hash .. "-Full-API-Dump.json")
			if #urls >= 2 then
				break
			end
		end
	end
	return urls
end

function API.load()
	local okV, ver = pcall(version)
	local cacheName = inFolder("api-dump-" .. (okV and tostring(ver) or "unknown") .. ".json")
	local cached = safeReadFile(cacheName)
	local classes = cached and decodeDump(cached)
	if classes then
		API.source = "cache"
	else
		local urls = cdnDumpURLs()
		for _, u in Options.ApiDumpURLs do
			table.insert(urls, u)
		end
		for _, url in urls do
			local text = httpGet(url)
			classes = text and decodeDump(text)
			if classes then
				API.source = url
				if X.writefile then
					ensureFolder(outFolder())
					pcall(X.writefile, cacheName, text)
				end
				break
			end
		end
	end
	if classes then
		local map = {}
		for _, c in classes do
			map[c.Name] = c
		end
		API.classes = map
	end
	local okR, rs = pcall(game.GetService, game, "ReflectionService")
	if okR and rs then
		local okT = pcall(function()
			return rs:GetPropertiesOfClass("Part")
		end)
		if okT then
			API.reflection = rs
		end
	end
	if not API.classes and not API.reflection then
		error("no API dump and no ReflectionService: cannot tell which properties to save")
	end
	if not API.classes then
		API.source = "ReflectionService"
	end
end

local function hasTag(member, tag)
	if member.Tags then
		for _, t in member.Tags do
			if t == tag then
				return true
			end
		end
	end
	return false
end

-- Deprecated duplicates of current properties (BackParamA, Velocity, CollisionGroupId, ...) are left out
local KEEP_DEPRECATED = { HasJointOffset = true, JointOffset = true }
local function isLegacy(member)
	if not hasTag(member, "Deprecated") or KEEP_DEPRECATED[member.Name] then
		return false
	end
	if hasTag(member, "Hidden") then
		return true
	end
	for _, t in member.Tags do
		if type(t) == "table" and t.PreferredDescriptorName then
			return true
		end
	end
	return false
end

function API.classTags(className)
	local c = API.classes and API.classes[className]
	local set = {}
	if c and c.Tags then
		for _, t in c.Tags do
			if type(t) == "string" then
				set[t] = true
			end
		end
	end
	return set
end

-- Fallback readers for properties that scripts can't read directly. Keys are "Owner.Property".
local FALLBACK = {
	["BasePart.Color3uint8"] = function(i) return i.Color end,
	["BasePart.size"] = function(i) return i.Size end,
	["BasePart.MaterialVariantSerialized"] = function(i) return i.MaterialVariant end,
	["Part.shape"] = function(i) return i.Shape end,
	["FormFactorPart.formFactorRaw"] = function(i) return i.FormFactor end,
	["TrussPart.style"] = function(i) return i.Style end,
	["Fire.heat_xml"] = function(i) return i.Heat end,
	["Fire.size_xml"] = function(i) return i.Size end,
	["Smoke.size_xml"] = function(i) return i.Size end,
	["Smoke.opacity_xml"] = function(i) return i.Opacity end,
	["Smoke.riseVelocity_xml"] = function(i) return i.RiseVelocity end,
	["Humanoid.Health_XML"] = function(i) return i.Health end,
	["DoubleConstrainedValue.value"] = function(i) return i.Value end,
	["IntConstrainedValue.value"] = function(i) return i.Value end,
	["Model.WorldPivotData"] = function(i) return i.WorldPivot end,
	["Model.ScaleFactor"] = function(i) return i:GetScale() end,
	["WeldConstraint.Part0Internal"] = function(i) return i.Part0 end,
	["WeldConstraint.Part1Internal"] = function(i) return i.Part1 end,
	["WeldConstraint.CFrame0"] = function(i) -- offset of Part1 from Part0 (checked against the engine's value)
		local p0, p1 = i.Part0, i.Part1
		return p0 and p1 and p0.CFrame:ToObjectSpace(p1.CFrame) or nil
	end,
	["BallSocketConstraint.MaxFrictionTorqueXml"] = function(i) return i.MaxFrictionTorque end,
	["MeshPart.InitialSize"] = function(i) return i.MeshSize end,
	["PartOperation.InitialSize"] = function(i) return i.MeshSize end,
	["TriangleMeshPart.FluidFidelityInternal"] = function(i) return i.FluidFidelity end,
	["MaterialService.Use2022MaterialsXml"] = function(i) return i.Use2022Materials end,
	["Players.MaxPlayersInternal"] = function(i) return i.MaxPlayers end,
	["Players.PreferredPlayersInternal"] = function(i) return i.PreferredPlayers end,
	["PackageLink.PackageIdSerialize"] = function(i) return i.PackageId end,
	["PackageLink.VersionIdSerialize"] = function(i) return i.VersionNumber end,
	["ViewportFrame.CameraCFrame"] = function(i) return i.CurrentCamera and i.CurrentCamera.CFrame end,
	["ViewportFrame.CameraFieldOfView"] = function(i) return i.CurrentCamera and i.CurrentCamera.FieldOfView end,
	["Terrain.MaterialColors"] = encodeMaterialColors,
	["WorldRoot.CollisionGroupData"] = function(i)
		if i == workspace then
			return encodeCollisionGroups()
		end
		return nil
	end,
	["LocalizationTable.Contents"] = function(i)
		local ok, c = pcall(i.GetContents, i)
		if ok and type(c) == "string" then
			return c
		end
		return HttpService:JSONEncode(i:GetEntries())
	end,
	["HumanoidDescription.EmotesDataInternal"] = function(i)
		local out = {}
		for name, ids in i:GetEmotes() do
			table.insert(out, name .. "^" .. table.concat(ids, "^") .. "^\\")
		end
		return table.concat(out)
	end,
	["HumanoidDescription.EquippedEmotesDataInternal"] = function(i)
		local out = {}
		for _, e in i:GetEquippedEmotes() do
			table.insert(out, e.Slot .. "^" .. e.Name .. "\\")
		end
		return table.concat(out)
	end,
	["Instance.AttributesSerialize"] = encodeAttributes,
	["Instance.Tags"] = encodeTags,
}

local function fallbackFor(owner, name)
	local f = FALLBACK[owner .. "." .. name]
	if f then
		return f
	end
	if owner == "MaterialService" then
		local mat = name:match("^(.+)Name$")
		if mat then
			return function(i)
				return i:GetBaseMaterialOverride(Enum.Material[mat])
			end
		end
	end
	return nil
end

-- Hidden properties that matter, added when neither source lists them (ReflectionService hides
-- RobloxSecurity properties from lower identities). Values come from gethiddenproperty, the
-- serializer, or FALLBACK.
local EXTRA_PROPS = {
	Instance = { { "AttributesSerialize", "BinaryString" }, { "Tags", "BinaryString" } },
	BasePart = { { "size", "Vector3" }, { "Color3uint8", "Color3uint8" }, { "MaterialVariantSerialized", "string" } },
	Part = { { "shape", "PartType", "Enum" } },
	FormFactorPart = { { "formFactorRaw", "FormFactor", "Enum" } },
	Model = { { "WorldPivotData", "OptionalCoordinateFrame" }, { "ScaleFactor", "float" } },
	WeldConstraint = { { "Part0Internal", "BasePart", "Class" }, { "Part1Internal", "BasePart", "Class" }, { "CFrame0", "CFrame" } },
	TriangleMeshPart = {
		{ "CollisionFidelity", "CollisionFidelity", "Enum", true }, { "PhysicalConfigData", "SharedString" }, { "UnscaledVolume", "float" }, { "UnscaledCofm", "Vector3" },
		{ "UnscaledVolInertiaDiags", "Vector3" }, { "UnscaledVolInertiaOffDiags", "Vector3" },
	},
	MeshPart = { { "InitialSize", "Vector3" }, { "PhysicsData", "BinaryString" } },
	PartOperation = {
		{ "AssetId", "ContentId" }, { "ChildData", "BinaryString" }, { "MeshData", "BinaryString" },
		{ "PhysicsData", "BinaryString" }, { "InitialSize", "Vector3" }, { "ChildData2", "SharedString" },
		{ "MeshData2", "SharedString" }, { "FormFactor", "FormFactor", "Enum" }, { "SolidMeshHolder", "NetAssetRef" },
		{ "OffCentered", "bool" },
	},
	Terrain = { { "SmoothGrid", "BinaryString" }, { "MaterialColors", "BinaryString" } },
	WorldRoot = { { "CollisionGroupData", "BinaryString" } },
	Fire = { { "heat_xml", "float" }, { "size_xml", "float" } },
	Smoke = { { "size_xml", "float" }, { "opacity_xml", "float" }, { "riseVelocity_xml", "float" } },
	Humanoid = { { "Health_XML", "float" } },
	Script = { { "Source", "ProtectedString" } },
	ModuleScript = { { "Source", "ProtectedString" } },
}

local function ancestry(className)
	local chain = {}
	local cur = className
	while cur and #chain < 32 do
		table.insert(chain, cur)
		local nextName
		local c = API.classes and API.classes[cur]
		if c then
			nextName = c.Superclass
		elseif API.reflection then
			local ok, info = pcall(function()
				return API.reflection:GetClass(cur)
			end)
			nextName = ok and info and info.Superclass or nil
		end
		if nextName == "<<<ROOT>>>" or nextName == "Object" then
			nextName = nil
		end
		cur = nextName
	end
	return chain
end

-- Flattened list of saved properties for a class (own + inherited)
function API.props(className)
	local cached = API.propCache[className]
	if cached then
		return cached
	end
	local list, seen, rejected = {}, {}, {}
	if not API.ignored then
		API.ignored = {}
		for _, v in Options.IgnoreProperties or {} do
			API.ignored[tostring(v)] = true -- "Name" or "Class.Name"
		end
	end
	local function add(p)
		if seen[p.name] or SKIP_PROPS[p.name] or API.ignored[p.name] or API.ignored[className .. "." .. p.name] then
			return
		end
		if p.cat ~= "Enum" and p.cat ~= "Class" and not SERIALIZABLE_TYPES[p.type] then
			return
		end
		seen[p.name] = true
		p.fallback = fallbackFor(p.owner, p.name)
		p.stats = { fails = 0, ok = 0 }
		table.insert(list, p)
	end
	if API.classes then
		local cur = API.classes[className]
		while cur do
			for _, m in cur.Members do
				if m.MemberType == "Property" then
					local s = m.Serialization
					if isLegacy(m) or (s and not (s.CanSave and s.CanLoad)) then
						rejected[m.Name] = true
					elseif s then
						add({
							name = m.Name,
							type = m.ValueType.Name,
							cat = m.ValueType.Category,
							owner = cur.Name,
							notScriptable = hasTag(m, "NotScriptable"),
						})
					end
				end
			end
			cur = cur.Superclass and API.classes[cur.Superclass]
		end
	end
	if API.reflection then
		local ok, rprops = pcall(function()
			return API.reflection:GetPropertiesOfClass(className)
		end)
		if ok and type(rprops) == "table" then
			for _, rp in rprops do
				if rp.Serialized and not seen[rp.Name] and not rejected[rp.Name] then
					local et = rp.Type and rp.Type.EngineType
					local cat, ty = "DataType", REFLECTION_TYPE_MAP[et] or et
					if et == "RefType" then
						cat, ty = "Class", "Instance"
					elseif et == "Enum" then
						cat, ty = "Enum", rp.Type.EnumType
					elseif et == "bool" or et == "int" or et == "int64" or et == "float" or et == "double" or et == "string" then
						cat = "Primitive"
					end
					if ty then
						add({
							name = rp.Name,
							type = ty,
							cat = cat,
							owner = rp.Owner or className,
							notScriptable = rp.Type.ScriptType == nil,
						})
					end
				end
			end
		end
	end
	for _, owner in ancestry(className) do
		local extras = EXTRA_PROPS[owner]
		if extras then
			for _, e in extras do
				add({ name = e[1], type = e[2], cat = e[3] or "DataType", owner = owner, notScriptable = not e[4] })
			end
		end
	end
	if not seen.Name then
		add({ name = "Name", type = "string", cat = "Primitive", owner = "Instance", notScriptable = false })
	end
	API.propCache[className] = list
	return list
end

----------------------------------------------------------------------
-- Status UI and anti-idle
----------------------------------------------------------------------
local OWN = setmetatable({}, { __mode = "k" }) -- instances created by Sleepy Saves, never saved
local Status = { label = nil }

function Status.set(text)
	trace(text)
	if Status.label then
		pcall(function()
			Status.label.Text = "Sleepy Saves: " .. text
		end)
	end
end

function Status.init()
	if not Options.ShowStatus then
		return
	end
	pcall(function()
		local gui = Instance.new("ScreenGui")
		gui.Name = "SleepySaves_Status"
		gui.DisplayOrder = 1e6
		gui.IgnoreGuiInset = true
		gui.ResetOnSpawn = false
		local label = Instance.new("TextLabel")
		label.Size = UDim2.new(1, 0, 0, 28)
		label.BackgroundColor3 = Color3.fromRGB(20, 20, 24)
		label.BackgroundTransparency = 0.2
		label.TextColor3 = Color3.new(1, 1, 1)
		label.Font = Enum.Font.Code
		label.TextSize = 16
		label.Text = "Sleepy Saves: starting"
		label.Parent = gui
		OWN[gui] = true
		OWN[label] = true
		local parent = (X.gethui and select(2, pcall(X.gethui))) or game:GetService("CoreGui")
		gui.Parent = parent
		Status.label = label
		Status.gui = gui
	end)
end

-- Progress with a percentage and a time estimate, plus Options.OnProgress(stage, done, total)
local stageStart = {}
local function progress(stage, done, total)
	local now = os.clock()
	local started = stageStart[stage]
	if not started or done <= 1 then
		started = now
		stageStart[stage] = now
	end
	local text
	if total and total > 0 then
		local pct = math.clamp(math.floor(done / total * 100), 0, 100)
		local eta = ""
		local spent = now - started
		if done > 0 and spent > 2 and done < total then
			eta = (", about %ds left"):format(math.ceil(spent / done * (total - done)))
		end
		text = ("%s %d / %d (%d%%%s)"):format(stage, done, total, pct, eta)
	else
		text = ("%s %d"):format(stage, done)
	end
	Status.set(text)
	if type(Options.OnProgress) == "function" then
		pcall(Options.OnProgress, stage, done, total)
	end
end

function Status.done()
	if Status.gui then
		task.delay(8, function()
			pcall(function()
				Status.gui:Destroy()
			end)
		end)
	end
end

local antiIdleConn
if Options.AntiIdle and Players.LocalPlayer then
	pcall(function()
		local vu = game:GetService("VirtualUser")
		antiIdleConn = Players.LocalPlayer.Idled:Connect(function()
			vu:CaptureController()
			vu:ClickButton2(Vector2.new())
		end)
	end)
end

----------------------------------------------------------------------
-- Streaming
----------------------------------------------------------------------
-- Strong table on purpose: a streamed-out instance is referenced only from here, and must survive until the save
local Ghosts = { parentOf = {}, conn = nil, count = 0 }

local function loadedPartBounds()
	local minX, minY, minZ = math.huge, math.huge, math.huge
	local maxX, maxY, maxZ = -math.huge, -math.huge, -math.huge
	local count = 0
	for _, inst in workspace:GetDescendants() do
		maybeYield()
		if inst:IsA("BasePart") and not inst:IsA("Terrain") then
			local p = inst.Position
			if math.abs(p.X) < 1e6 and math.abs(p.Y) < 1e6 and math.abs(p.Z) < 1e6 then
				count += 1
				minX, minY, minZ = math.min(minX, p.X), math.min(minY, p.Y), math.min(minZ, p.Z)
				maxX, maxY, maxZ = math.max(maxX, p.X), math.max(maxY, p.Y), math.max(maxZ, p.Z)
			end
		end
	end
	if count == 0 then
		return nil, nil, 0
	end
	return Vector3.new(minX, minY, minZ), Vector3.new(maxX, maxY, maxZ), count
end

local function tryRaiseStreamRadius()
	for _, prop in { "StreamingTargetRadius", "StreamingMinRadius" } do
		local okRead, before = pcall(index, workspace, prop)
		if okRead and type(before) == "number" then
			local target = math.max(before, Options.StreamRadiusTarget)
			if not pcall(function()
				workspace[prop] = target
			end) and X.sethiddenproperty then
				pcall(X.sethiddenproperty, workspace, prop, target)
			end
			local _, after = pcall(index, workspace, prop)
			log(("%s: %s -> %s (the server still decides what it sends)"):format(prop, tostring(before), tostring(after)))
		end
	end
end

local function startGhostCapture()
	if not Options.KeepStreamedOut or Ghosts.conn then
		return
	end
	Ghosts.conn = workspace.DescendantRemoving:Connect(function(d)
		if not OWN[d] then
			Ghosts.parentOf[d] = d.Parent
		end
	end)
end

local function stopGhostCapture()
	if Ghosts.conn then
		Ghosts.conn:Disconnect()
		Ghosts.conn = nil
	end
end

local function streamWholeMap()
	local summary = { ran = false, requests = 0, ok = 0, failed = 0, partsBefore = 0, partsAfter = 0, peakParts = 0 }
	local lp = Players.LocalPlayer
	if not workspace.StreamingEnabled then
		log("StreamingEnabled is off, no streaming pass needed")
		return summary
	end
	if not lp then
		log("No LocalPlayer, skipping streaming")
		return summary
	end
	summary.ran = true
	if Options.TryRaiseStreamRadius then
		pcall(tryRaiseStreamRadius)
	end
	startGhostCapture()

	local mover
	if Options.MoveCharacterFallback then
		local char = lp.Character
		local hrp = char and char:FindFirstChild("HumanoidRootPart")
		if hrp and hrp:IsA("BasePart") then
			mover = { hrp = hrp, cf = hrp.CFrame, anchored = hrp.Anchored }
		end
	end
	local function requestAt(pos)
		if mover then
			mover.hrp.Anchored = true
			mover.hrp.CFrame = CFrame.new(pos)
			pcall(lp.RequestStreamAroundAsync, lp, pos, Options.StreamTimeout)
			task.wait(Options.MoveDwell)
		else
			lp:RequestStreamAroundAsync(pos, Options.StreamTimeout)
		end
	end

	local ok, err = pcall(function()
		local camera = workspace.CurrentCamera
		local origin = camera and camera.CFrame.Position or Vector3.zero
		local visited = {}
		local started = os.clock()
		local step = Options.StreamStep
		local lastCount = -1
		for pass = 1, Options.MaxStreamPasses do
			local aMin, aMax, count = loadedPartBounds()
			if pass == 1 then
				summary.partsBefore = count
			end
			summary.peakParts = math.max(summary.peakParts, count)
			local minV = Options.StreamBounds and Options.StreamBounds.Min or aMin or origin
			local maxV = Options.StreamBounds and Options.StreamBounds.Max or aMax or origin
			Status.set(("streaming pass %d, %d parts loaded"):format(pass, count))
			if pass > 1 and count <= lastCount then
				break
			end
			lastCount = count
			local layers = Options.StreamYLayers or math.clamp(math.ceil((maxV.Y - minV.Y) / step) + 1, 1, 4)
			if pass == 1 then
				local cap = Options.MaxStreamRequests * 4
				while ((math.ceil((maxV.X + step) / step) - math.floor((minV.X - step) / step) + 1)
					* (math.ceil((maxV.Z + step) / step) - math.floor((minV.Z - step) / step) + 1) * layers) > cap do
					step *= 1.5
				end
			end
			local points = {}
			for gx = math.floor((minV.X - step) / step), math.ceil((maxV.X + step) / step) do
				for gz = math.floor((minV.Z - step) / step), math.ceil((maxV.Z + step) / step) do
					for layer = 1, layers do
						local y = Options.StreamY
							or (layers == 1 and (minV.Y + maxV.Y) / 2)
							or (minV.Y + (maxV.Y - minV.Y) * (layer - 1) / (layers - 1))
						local key = gx .. ":" .. math.floor(y / step) .. ":" .. gz
						if not visited[key] then
							visited[key] = true
							table.insert(points, Vector3.new(gx * step, y, gz * step))
						end
					end
				end
			end
			if #points == 0 then
				break
			end
			table.sort(points, function(a, b)
				return (a - origin).Magnitude < (b - origin).Magnitude
			end)
			local stop = false
			for _, p in points do
				if summary.requests >= Options.MaxStreamRequests or os.clock() - started > Options.StreamBudgetSeconds then
					warnf("streaming budget reached, coverage may be incomplete")
					stop = true
					break
				end
				summary.requests += 1
				local okR, errR = pcall(requestAt, p)
				if okR then
					summary.ok += 1
				else
					summary.failed += 1
					if summary.failed == 1 then
						warnf("streaming request error: " .. tostring(errR))
					end
					if summary.ok == 0 and summary.failed >= 3 then
						stop = true
						break
					end
				end
				if summary.requests % 10 == 0 then
					progress("streaming requests", summary.requests, Options.MaxStreamRequests)
				end
			end
			if stop then
				break
			end
		end
	end)
	if mover then
		pcall(function()
			mover.hrp.CFrame = mover.cf
			mover.hrp.Anchored = mover.anchored
		end)
	end
	if not ok then
		warnf("streaming loop errored: " .. tostring(err))
	end
	task.wait(Options.StreamSettleSeconds)
	local _, _, finalCount = loadedPartBounds()
	summary.partsAfter = finalCount
	summary.peakParts = math.max(summary.peakParts, finalCount)
	log(("Streaming: %d requests (%d ok, %d failed), parts %d -> %d (peak %d)"):format(
		summary.requests, summary.ok, summary.failed, summary.partsBefore, summary.partsAfter, summary.peakParts))
	return summary
end

----------------------------------------------------------------------
-- Web decompiler (opt-in): POSTs bytecode, gets source back
----------------------------------------------------------------------
local WEB_PRESETS = {
	-- https://luacid.dev/docs: 200 = source as text/plain, errors = {"error":{"code","message"}}, 429 has Retry-After.
	-- Keyless tier: 512 KB per file, 60 requests a minute, 2 in flight (X-Luacid-Max-In-Flight).
	luacid = {
		Name = "luacid.dev",
		Url = "https://api.luacid.dev/decompile",
		Base64 = true, -- base64 body survives executors whose request() cuts binary bodies at the first NUL
		ContentType = "application/base64",
		Query = { type_annotations = "functions", generated_names = "readable", indent = "tab", conditional_bindings = "auto" },
		PerMinute = 58,
		InFlight = 2,
		MaxBytes = 512 * 1024,
		KeyHeader = "Authorization",
		KeyPrefix = "Bearer ",
		Timeout = 60,
		Retries = 4,
	},
}

local Web = {
	mode = nil, -- "fallback" | "prefer" | nil (off)
	cfg = nil,
	fn = nil, -- user-supplied function(bytecode, script)
	url = nil,
	name = "web",
	times = {}, -- send times inside the last minute
	inflight = 0,
	pauseUntil = 0,
	disabled = nil, -- reason, once the service refused us for good
	down = 0, -- failures in a row (timeouts, 5xx)
	stats = { sent = 0, ok = 0, failed = 0, retried = 0, rateLimited = 0, tooBig = 0 },
}

local function urlEncode(s)
	return (string.gsub(tostring(s), "[^%w%-%._~]", function(c)
		return string.format("%%%02X", string.byte(c))
	end))
end

function Web.init()
	local mode = Options.WebDecompile
	if mode == true then
		mode = "fallback"
	end
	if mode ~= "fallback" and mode ~= "prefer" then
		return
	end
	local spec = Options.WebDecompiler
	if type(spec) == "function" then
		Web.mode, Web.fn, Web.name = mode, spec, "custom web decompiler"
		Web.cfg = { InFlight = 2, PerMinute = math.huge, Timeout = 120 }
		return
	end
	if not X.request then
		warnf("WebDecompile is on, but this executor has no request function")
		return
	end
	local cfg
	if type(spec) == "table" and spec.Url and not spec.Preset then
		-- a custom service: defaults that are polite to an unknown server
		cfg = { Name = spec.Url, Base64 = false, PerMinute = 30, InFlight = 1, MaxBytes = math.huge, Timeout = 60, Retries = 3,
			KeyHeader = "Authorization", KeyPrefix = "Bearer " }
	else
		local presetName = (type(spec) == "table" and spec.Preset) or (type(spec) == "string" and spec) or "luacid"
		local preset = WEB_PRESETS[string.lower(tostring(presetName))]
		if not preset then
			warnf("unknown WebDecompiler preset '" .. tostring(presetName) .. "', using luacid")
			preset = WEB_PRESETS.luacid
		end
		cfg = table.clone(preset)
		cfg.Query = table.clone(preset.Query or {})
	end
	if type(spec) == "table" then
		for k, v in spec do
			if k == "Query" and type(v) == "table" then
				for qk, qv in v do
					cfg.Query[qk] = qv
				end
			elseif k ~= "Preset" then
				cfg[k] = v
			end
		end
	end
	cfg.Key = cfg.Key or Options.WebDecompilerKey
	cfg.ContentType = cfg.ContentType or (cfg.Base64 and "text/plain" or "application/octet-stream")
	local url = cfg.Url
	if type(cfg.Query) == "table" and next(cfg.Query) then
		local keys = {}
		for k in cfg.Query do
			table.insert(keys, k)
		end
		table.sort(keys)
		local q = {}
		for _, k in keys do
			table.insert(q, urlEncode(k) .. "=" .. urlEncode(cfg.Query[k]))
		end
		url ..= (string.find(url, "?", 1, true) and "&" or "?") .. table.concat(q, "&")
	end
	Web.mode, Web.cfg, Web.url, Web.name = mode, cfg, url, cfg.Name or cfg.Url
end

local function headerOf(res, name)
	local h = type(res) == "table" and res.Headers
	if type(h) ~= "table" then
		return nil
	end
	name = string.lower(name)
	for k, v in h do
		if type(k) == "string" and string.lower(k) == name then
			return v
		end
	end
	return nil
end

-- Waits for a free slot: at most InFlight requests at once and PerMinute in any rolling minute
local function webAcquire()
	local cfg = Web.cfg
	while true do
		local now = os.clock()
		local t = Web.times
		while t[1] and now - t[1] > 61 do
			table.remove(t, 1)
		end
		if Web.inflight < cfg.InFlight and #t < cfg.PerMinute and now >= Web.pauseUntil then
			Web.inflight += 1
			table.insert(t, now)
			return
		end
		task.wait(0.1)
	end
end

-- Runs f(...) in its own thread (it releases the slot when it returns); gives up waiting after timeout
local function webCall(timeout, f, ...)
	local args = table.pack(...)
	local state = { done = false, released = false }
	local ok, a, b = false, nil, nil
	local function release()
		if not state.released then
			state.released = true
			Web.inflight -= 1
		end
	end
	task.spawn(function()
		ok, a, b = pcall(f, table.unpack(args, 1, args.n))
		state.done = true
		release()
	end)
	local t0 = os.clock()
	while not state.done do
		if os.clock() - t0 > timeout then
			release() -- a request that never returns must not hold its slot forever
			return false, "no answer after " .. timeout .. "s"
		end
		task.wait(0.05)
	end
	return ok, a, b
end

local function looksLikeHtml(s)
	return string.find(string.sub(s, 1, 200):lower(), "<!doctype html", 1, true) ~= nil
		or string.find(string.sub(s, 1, 200):lower(), "<html", 1, true) ~= nil
end

-- source, or nil + reason
function Web.decompile(bytecode, scr)
	if Web.disabled then
		return nil, Web.disabled
	end
	if type(bytecode) ~= "string" or bytecode == "" then
		return nil, "no bytecode to send"
	end
	local cfg = Web.cfg
	if Web.fn then
		webAcquire()
		Web.stats.sent += 1
		local ok, src, err = webCall(cfg.Timeout, Web.fn, bytecode, scr)
		if ok and type(src) == "string" and src ~= "" then
			Web.stats.ok += 1
			return src
		end
		Web.stats.failed += 1
		return nil, tostring(ok and (err or "returned nothing") or src)
	end
	if #bytecode > cfg.MaxBytes then
		Web.stats.tooBig += 1
		local function size(n)
			return n >= 1024 and (n // 1024 .. " KB") or (n .. " bytes")
		end
		return nil, ("%s of bytecode, over %s's %s limit"):format(size(#bytecode), Web.name, size(cfg.MaxBytes))
	end
	local body = cfg.Base64 and base64(bytecode) or bytecode
	local headers = { ["Content-Type"] = cfg.ContentType }
	if cfg.Key then
		headers[cfg.KeyHeader] = (cfg.KeyPrefix or "") .. cfg.Key
	end
	local lastErr = "no attempt"
	for attempt = 1, (cfg.Retries or 3) + 1 do
		if Web.disabled then
			break
		end
		webAcquire()
		Web.stats.sent += 1
		local ok, res = webCall(cfg.Timeout, X.request, { Url = Web.url, Method = "POST", Headers = headers, Body = body })
		local retry = false
		local code = ok and type(res) == "table" and (tonumber(res.StatusCode) or (res.Success == true and 200) or 0) or -1
		-- circuit breaker: a service that keeps timing out or failing on its side gets switched off for this run
		if code == -1 or code == 0 or code >= 500 then
			Web.down += 1
			if Web.down >= 8 then
				Web.disabled = Web.name .. " stopped answering (" .. Web.down .. " failures in a row)"
				warnf(Web.disabled .. "; no more scripts will be sent")
			end
		else
			Web.down = 0
		end
		if code == -1 then
			lastErr = tostring(res)
			retry = true
			Web.pauseUntil = math.max(Web.pauseUntil, os.clock() + 2 * attempt)
		else
			local text = type(res.Body) == "string" and res.Body or ""
			if code >= 200 and code < 300 and text ~= "" and not looksLikeHtml(text) then
				Web.stats.ok += 1
				return text
			end
			local okJ, j = pcall(HttpService.JSONDecode, HttpService, text)
			local ecode = okJ and type(j) == "table" and type(j.error) == "table" and j.error.code or nil
			local emsg = okJ and type(j) == "table" and type(j.error) == "table" and j.error.message or nil
			lastErr = ("HTTP %d%s"):format(code, ecode and (" " .. tostring(ecode)) or "")
			if emsg then
				lastErr ..= " (" .. tostring(emsg) .. ")"
			elseif looksLikeHtml(text) then
				lastErr ..= ": got a web page instead of source (blocked, captcha or a proxy?)"
			elseif text ~= "" and not ecode then
				lastErr ..= " " .. string.sub(string.gsub(text, "%s+", " "), 1, 120)
			end
			if code == 429 or code >= 500 or code == 0 then
				retry = true
				if code == 429 then
					Web.stats.rateLimited += 1
				end
				local wait = tonumber(headerOf(res, "Retry-After")) or math.min(2 ^ attempt, 30)
				-- everyone waits, not just this thread
				Web.pauseUntil = math.max(Web.pauseUntil, os.clock() + wait)
			elseif code == 401 or code == 403 then
				Web.disabled = Web.name .. " refused the request: " .. lastErr
				warnf(Web.disabled .. "; no more scripts will be sent")
			end
		end
		if not retry or attempt > (cfg.Retries or 3) then
			break
		end
		Web.stats.retried += 1
	end
	Web.stats.failed += 1
	return nil, lastErr
end

----------------------------------------------------------------------
-- Scripts
----------------------------------------------------------------------
local Scripts = {
	cache = {}, -- key (script hash or bytecode) -> source, this run
	byInst = setmetatable({}, { __mode = "k" }), -- script -> source, so a second write pass doesn't redo work
	inflight = {}, -- key -> true while some thread decompiles it
	disk = nil, -- stable key -> source, loaded from the per-place cache file
	diskNew = 0,
	stats = {
		decompiled = 0, web = 0, failed = 0, cached = 0, fromDisk = 0, server = 0, ignored = 0, empty = 0,
		crashSkipped = 0, versionProblems = 0, fromAssets = 0,
		partial = 0, -- decompiled, but with functions the decompiler replaced by an error stub
		webCompleted = 0, -- of those, completed by the web decompiler
	},
	failures = {}, -- { path, reason } for report.json
}
local SCRIPT_CLASSES = { Script = true, LocalScript = true, ModuleScript = true }

local function matchesList(inst, list)
	for _, entry in list do
		if typeof(entry) == "Instance" then
			if inst == entry or inst:IsDescendantOf(entry) then
				return true
			end
		elseif type(entry) == "string" then
			if inst.ClassName == entry or inst:FindFirstAncestorOfClass(entry) then
				return true
			end
		end
	end
	return false
end

local function decompileTimed(scr)
	local done, ok, res = false, false, nil
	local thread = task.spawn(function()
		ok, res = pcall(X.decompile, scr)
		done = true
	end)
	local t0 = os.clock()
	while not done do
		if os.clock() - t0 > Options.DecompileTimeout then
			pcall(task.cancel, thread)
			return nil, "timed out after " .. Options.DecompileTimeout .. "s"
		end
		task.wait()
	end
	if ok and type(res) == "string" then
		return res
	end
	return nil, tostring(res)
end

-- Some executors return "-- failed to decompile" style text instead of erroring. Comment-only output that
-- mentions a failure counts as a failure, so the web fallback and the bytecode comment still kick in.
local FAIL_WORDS = { "fail", "error", "unable", "timed out", "timeout", "unsupported", "not supported", "could not",
	"couldn't", "cannot", "can't", "invalid", "unhandled", "irreducible", "not implemented" }
-- Decompilers older than the game's bytecode say so in a few ways ("Bytecode version (12) unhandled", ...)
local function isVersionProblem(text)
	text = string.lower(tostring(text))
	return string.find(text, "bytecode version", 1, true) ~= nil or string.find(text, "unsupported version", 1, true) ~= nil
		or string.find(text, "version mismatch", 1, true) ~= nil or (string.find(text, "version", 1, true) ~= nil
		and (string.find(text, "unhandled", 1, true) ~= nil or string.find(text, "unsupported", 1, true) ~= nil))
end
local function looksLikeFailure(src, bytecodeLen)
	if string.match(src, "^%s*$") then
		-- an empty script compiles to a few dozen bytes; empty output for anything bigger lost the code
		return bytecodeLen == nil or bytecodeLen > 96
	end
	if #src > 2000 then
		return false
	end
	local code = string.gsub(src, "%-%-%[(=*)%[.-%]%1%]", "")
	code = string.gsub(code, "%-%-[^\n]*", "")
	if not string.match(code, "^%s*$") then
		return false -- there is real code
	end
	local low = string.lower(src)
	for _, w in FAIL_WORDS do
		if string.find(low, w, 1, true) then
			return true
		end
	end
	return false
end

-- Decompilers that can't do one function put a stub there and decompile the rest ("irreducible bytecode cannot be
-- decompiled safely"). Counts those stubs.
local PARTIAL_MARKS = { "irreducible bytecode", "failed to decompile", "decompilation failed", "could not decompile" }
local function partialCount(src)
	local low = string.lower(src)
	local n = 0
	for _, m in PARTIAL_MARKS do
		n += select(2, string.gsub(low, m, ""))
	end
	return n
end

local nativeBusy = 0
-- Crash guard. Some decompilers crash the whole game on some scripts, and then every save of that game crashes
-- at the same place. Before each executor decompile, the script's key goes into a small file; it's cleared when
-- the save gets through the scripts. A key still in the file at the next start crashed the game: it's skipped
-- from then on (and remembered in the decompile cache), or sent to the web decompiler when that's on.
local Guard = { active = {}, crashed = {}, newlyCrashed = {}, enabled = false }
local function guardPath()
	return inFolder("decompile-cache/" .. tostring(game.PlaceId) .. ".inflight.json")
end
function Guard.load()
	Guard.enabled = Options.CrashGuard and X.writefile ~= nil and X.readfile ~= nil and not ENV.capture
	if not Guard.enabled then
		return
	end
	ensureFolder(outFolder())
	ensureFolder(inFolder("decompile-cache"))
	local text = safeReadFile(guardPath())
	if text and #text > 2 then
		local ok, t = pcall(HttpService.JSONDecode, HttpService, text)
		if ok and type(t) == "table" then
			for k, path in t do
				Guard.crashed[k] = tostring(path)
				table.insert(Guard.newlyCrashed, tostring(path))
			end
		end
	end
end
function Guard.write()
	local ok, text = pcall(HttpService.JSONEncode, HttpService, Guard.active)
	if ok then
		pcall(X.writefile, guardPath(), text)
	end
end
function Guard.mark(key, path)
	Guard.active[key] = path
	Guard.write()
end
function Guard.unmark(key)
	Guard.active[key] = nil -- not written: the next mark, or Guard.finish, overwrites the file anyway
end
function Guard.finish()
	if Guard.enabled then
		table.clear(Guard.active)
		Guard.write()
	end
end

local function fullName(inst)
	local ok, n = pcall(inst.GetFullName, inst)
	return ok and n or nameOf(inst)
end

local function nativeDecompile(scr, bytecode)
	local limit = math.clamp(math.floor(tonumber(Options.DecompileThreads) or 1), 1, 32)
	while nativeBusy >= limit do
		task.wait()
	end
	nativeBusy += 1
	local ok, src, err = pcall(decompileTimed, scr)
	nativeBusy -= 1
	if not ok then
		return nil, tostring(src)
	end
	if src and looksLikeFailure(src, type(bytecode) == "string" and #bytecode or nil) then
		local first = string.match(src, "[^\n]*[%w][^\n]*") or "empty output"
		return nil, "decompiler said: " .. string.sub((string.gsub(first, "^%s*%-*%s*", "")), 1, 160)
	end
	return src, err
end

local function bytecodeComment(bc)
	if not Options.SaveBytecode or type(bc) ~= "string" or bc == "" then
		return ""
	end
	return "\n-- Bytecode (base64, " .. #bc .. " bytes), decompile it later with any Luau decompiler:\n--[==[\n"
		.. base64(bc) .. "\n]==]\n"
end

local function hex(s)
	return (string.gsub(s, ".", function(c)
		return string.format("%02x", string.byte(c))
	end))
end

-- Original source from published assets. A model inserted from the Creator Store, or a package, keeps the
-- asset id in SourceAssetId. Loading that asset gives its scripts as published: comments, names, and server
-- Scripts too. Instances are matched by ClassName and Name from the asset's root down to the script.
local AssetSources = { trees = {}, ids = setmetatable({}, { __mode = "k" }), loads = 0, started = nil }
local function assetKey(inst)
	return tostring(classOf(inst)) .. "\0" .. nameOf(inst)
end
local function assetTree(live, depth)
	local node = { children = {} }
	if SCRIPT_CLASSES[classOf(live) or ""] then
		local ok, src = pcall(index, live, "Source")
		if ok and type(src) == "string" then
			node.source = src
		end
	end
	local okK, kids = pcall(live.GetChildren, live)
	if depth < 256 and okK then
		for _, c in kids do
			local k = assetKey(c)
			if node.children[k] ~= nil then
				node.children[k] = false -- two siblings with the same class and name can't be told apart
			else
				node.children[k] = assetTree(c, depth + 1)
			end
		end
	end
	return node
end
local function loadAssetTree(id)
	local t = AssetSources.trees[id]
	if t ~= nil then
		return t
	end
	t = false
	if AssetSources.loads < Options.MaxAssetLoads and os.clock() - AssetSources.started < Options.AssetBudgetSeconds then
		AssetSources.loads += 1
		local roots
		local ok, loaded = pcall(function()
			return game:GetService("InsertService"):LoadLocalAsset("rbxassetid://" .. id)
		end)
		if ok and typeof(loaded) == "Instance" then
			roots = { loaded }
		else
			local okG, list = pcall(function()
				return game:GetObjects("rbxassetid://" .. id)
			end)
			if okG and type(list) == "table" then
				roots = list
			end
		end
		if roots then
			t = { children = {} }
			for _, r in roots do
				if typeof(r) == "Instance" then
					local k = assetKey(r)
					t.children[k] = if t.children[k] ~= nil then false else assetTree(r, 1)
					pcall(r.Destroy, r)
				end
			end
		end
	end
	AssetSources.trees[id] = t
	return t
end
local function sourceAssetIdOf(inst)
	local v = AssetSources.ids[inst]
	if v == nil then
		local ok, id = pcall(index, inst, "SourceAssetId")
		v = ok and type(id) == "number" and id > 0 and id or false
		AssetSources.ids[inst] = v
	end
	return v or nil
end
function AssetSources.find(scr)
	if not Options.RecoverScriptsFromAssets then
		return nil
	end
	AssetSources.started = AssetSources.started or os.clock()
	local chain, walk = { scr }, scr
	for _ = 1, 256 do
		local id = sourceAssetIdOf(walk)
		if id then
			local node = loadAssetTree(id)
			for i = #chain, 1, -1 do -- chain[#chain] is the asset's root, chain[1] the script
				if not node then
					break
				end
				node = node.children[assetKey(chain[i])]
			end
			if node and node.source then
				return node.source, id
			end
		end
		local ok, parent = pcall(index, walk, "Parent")
		if not ok or parent == nil or parent == game then
			break
		end
		walk = parent
		table.insert(chain, walk)
	end
	return nil
end
local function fromAsset(src, id)
	Scripts.stats.fromAssets += 1
	return ("-- Sleepy Saves: original source from asset %d, as it was published (changes made in the game after that aren't "
		.. "included)\n"):format(id) .. src
end

local function bytecodeOf(scr)
	if not X.getscriptbytecode then
		return nil
	end
	local done, okR, res = false, false, nil
	task.spawn(function()
		okR, res = pcall(X.getscriptbytecode, scr)
		done = true
	end)
	if not done then
		local t0, limit = os.clock(), tonumber(Options.BytecodeTimeout) or 3
		while not done and os.clock() - t0 < limit do
			task.wait()
		end
	end
	return if done and okR and type(res) == "string" then res else nil
end

local function computeSource(scr)
	if not Options.Decompile and not Scripts.disk then
		Scripts.stats.ignored += 1
		return "-- Sleepy Saves: decompiling was turned off"
	end
	if #Options.DecompileIgnore > 0 and matchesList(scr, Options.DecompileIgnore) then
		Scripts.stats.ignored += 1
		return "-- Sleepy Saves: in DecompileIgnore"
	end
	local given = type(Options.SourceCache) == "table" and Options.SourceCache[scr]
	if type(given) == "string" then
		Scripts.stats.cached += 1
		return given
	end
	if Options.RecoverScriptsFromAssets == "prefer" then
		local src, id = AssetSources.find(scr)
		if src then
			return fromAsset(src, id)
		end
	end
	local bytecode = bytecodeOf(scr)
	local cn = scr.ClassName
	local isServer = false
	if cn == "Script" then
		local ok, rc = pcall(index, scr, "RunContext")
		isServer = not (ok and rc == Enum.RunContext.Client)
	end
	if (bytecode == nil or bytecode == "") and isServer then
		local src, id = AssetSources.find(scr)
		if src then
			return fromAsset(src, id)
		end
		Scripts.stats.server += 1
		return "-- Sleepy Saves: server Script. Its source never reaches the client, so it can't be saved."
	end
	if X.getscriptbytecode and bytecode == "" then
		Scripts.stats.empty += 1
		return "-- Sleepy Saves: no bytecode on the client for this script (empty, or not loaded)"
	end
	local canWeb = Web.mode ~= nil and type(bytecode) == "string" and bytecode ~= ""
	local key
	if X.getscripthash then
		local ok, h = pcall(X.getscripthash, scr)
		if ok and type(h) == "string" and h ~= "" then
			key = h
		end
	end
	-- Disk key: the executor's script hash, else md5 of the bytecode. Hashing is skipped while the cache is
	-- empty (first save of a game) and done only when a result is stored.
	local hashKey = key
	local diskKey
	local function getDiskKey()
		if diskKey == nil and Scripts.disk then
			diskKey = hashKey or (bytecode and bytecode ~= "" and hex(md5(bytecode))) or false
		end
		return diskKey or nil
	end
	if Scripts.disk and (hashKey or next(Scripts.disk) ~= nil) then
		getDiskKey()
	end
	local guardKey
	local function getGuardKey() -- same value as the disk key, but needed even without a disk cache
		if guardKey == nil then
			guardKey = hashKey or (bytecode and bytecode ~= "" and hex(md5(bytecode))) or false
		end
		return guardKey or nil
	end
	key = key or bytecode
	if key then
		-- another thread is already decompiling the same script
		local waited = os.clock()
		while Scripts.inflight[key] and os.clock() - waited < Options.DecompileTimeout + 5 do
			task.wait()
		end
		if Scripts.cache[key] then
			Scripts.stats.cached += 1
			return Scripts.cache[key]
		end
	end
	-- the disk cache answers even with decompiling off or no decompiler (e.g. a save made on another executor)
	if diskKey and type(Scripts.disk[diskKey]) == "string" then
		Scripts.stats.fromDisk += 1
		if key then
			Scripts.cache[key] = Scripts.disk[diskKey]
		end
		return Scripts.disk[diskKey]
	end
	if not Options.Decompile then
		Scripts.stats.ignored += 1
		return "-- Sleepy Saves: decompiling was turned off (and this script isn't in the decompile cache)"
	end
	if not X.decompile and not canWeb then
		Scripts.stats.failed += 1
		return "-- Sleepy Saves: this executor has no decompile function"
			.. (X.getscriptbytecode and X.request and " (WebDecompile = true would send it to luacid.dev)" or "")
			.. bytecodeComment(bytecode)
	end
	if key then
		Scripts.inflight[key] = true
	end
	-- the executor's decompile, behind the crash guard
	local skipNative = false
	local function native()
		local gk = Guard.enabled and getGuardKey()
		if gk and Guard.crashed[gk] and not Options.RetryCrashedScripts then
			skipNative = true
			return nil, "decompiling this script crashed the game during an earlier save, so it was skipped "
				.. "(RetryCrashedScripts = true tries again)"
		end
		if gk then
			Guard.mark(gk, fullName(scr))
		end
		local s1, e1 = nativeDecompile(scr, bytecode)
		if gk then
			Guard.unmark(gk)
		end
		return s1, e1
	end
	local src, err
	if canWeb and (Web.mode == "prefer" or not X.decompile) then
		src, err = Web.decompile(bytecode, scr)
		if src then
			Scripts.stats.web += 1
		elseif X.decompile then
			local s2, e2 = native()
			src, err = s2, s2 == nil and (Web.name .. ": " .. tostring(err) .. "; executor: " .. tostring(e2)) or nil
		end
	else
		src, err = native()
		if not src and canWeb then
			local s2, e2 = Web.decompile(bytecode, scr)
			if s2 then
				Scripts.stats.web += 1
				src = s2
			else
				err = "executor: " .. tostring(err) .. "; " .. Web.name .. ": " .. tostring(e2)
			end
		elseif src and canWeb then
			-- functions the executor's decompiler stubbed out: the web decompiler may do them. The version with
			-- fewer stubs is kept, so this never makes a script worse.
			local stubs = partialCount(src)
			if stubs > 0 then
				local s2 = Web.decompile(bytecode, scr)
				if s2 and partialCount(s2) < stubs then
					Scripts.stats.web += 1
					Scripts.stats.webCompleted += 1
					src = s2
				end
			end
		end
	end
	local stubsLeft = src and partialCount(src) or 0
	if stubsLeft > 0 then
		Scripts.stats.partial += 1
		table.insert(Scripts.failures, { path = fullName(scr), reason = ("%d function(s) couldn't be decompiled"):format(stubsLeft) })
	end
	local result
	if src then
		Scripts.stats.decompiled += 1
		result = src
		local dk = Scripts.disk and X.writefile and not ENV.capture and getDiskKey() -- no hashing for a cache that won't be written
		if dk then
			Scripts.disk[dk] = src
			Scripts.diskNew += 1
			Scripts.saveDiskSoon()
		end
	else
		Scripts.stats.failed += 1
		if skipNative then
			Scripts.stats.crashSkipped += 1
		end
		local reason = tostring(err):gsub("\n", " ")
		if isVersionProblem(reason) then
			Scripts.stats.versionProblems += 1
		end
		local assetSrc, assetId = AssetSources.find(scr)
		if assetSrc then
			Scripts.stats.failed -= 1
			if skipNative then
				Scripts.stats.crashSkipped += 1
			end
			result = fromAsset(assetSrc, assetId)
			if key then
				Scripts.cache[key] = result
				Scripts.inflight[key] = nil
			end
			return result
		end
		table.insert(Scripts.failures, { path = fullName(scr), reason = string.sub(reason, 1, 300) })
		result = "-- Sleepy Saves: decompile failed: " .. reason .. bytecodeComment(bytecode)
	end
	if key then
		Scripts.cache[key] = result
		Scripts.inflight[key] = nil
	end
	return result
end

function Scripts.source(scr)
	local memo = Scripts.byInst[scr]
	if memo then
		return memo
	end
	local result = computeSource(scr)
	Scripts.byInst[scr] = result
	return result
end

local function diskCachePath()
	return inFolder("decompile-cache/" .. tostring(game.PlaceId) .. ".json")
end

function Scripts.loadDisk()
	-- loaded whenever there's a cache to read: with decompiling off or no decompiler it still supplies old results
	if not (Options.DecompileCache and X.readfile and X.isfile) then
		return
	end
	Scripts.disk = {}
	-- before 1.4.0 the folder was "SSI": its cache is read once, then saved in the new folder
	local text = safeReadFile(diskCachePath())
		or (outFolder() ~= "SSI" and safeReadFile("SSI/decompile-cache/" .. tostring(game.PlaceId) .. ".json"))
		or nil
	if text then
		local ok, t = pcall(HttpService.JSONDecode, HttpService, text)
		if ok and type(t) == "table" and t.version == 1 and type(t.scripts) == "table" then
			Scripts.disk = t.scripts
			if type(t.crashed) == "table" then
				for k, path in t.crashed do
					Guard.crashed[k] = Guard.crashed[k] or tostring(path)
				end
			end
		end
	end
	if not Options.Decompile and next(Scripts.disk) == nil then
		Scripts.disk = nil -- nothing to reuse, so don't hash every script for nothing
	end
end

function Scripts.saveDisk()
	if not Scripts.disk or (Scripts.diskNew == 0 and #Guard.newlyCrashed == 0) or ENV.capture then
		return
	end
	Scripts.lastDiskSave = os.clock()
	local ok, text = pcall(HttpService.JSONEncode, HttpService, {
		version = 1, placeId = game.PlaceId, scripts = Scripts.disk, crashed = Guard.crashed,
	})
	if ok then
		ensureFolder(outFolder())
		ensureFolder(inFolder("decompile-cache"))
		pcall(X.writefile, diskCachePath(), text)
	else
		warnf("decompile cache not saved: " .. tostring(text))
	end
end

-- Save the cache while decompiling too (at most every 10 s), so a crash keeps the scripts already done
function Scripts.saveDiskSoon()
	if os.clock() - (Scripts.lastDiskSave or 0) > 10 then
		Scripts.saveDisk()
	end
end

-- Decompiles every script before writing, with a progress counter and optional parallel threads
function Scripts.prefetch(nodes)
	if not Options.Decompile then
		return
	end
	local list = {}
	for _, node in nodes do
		if type(node) ~= "table" and SCRIPT_CLASSES[classOf(node)] then
			table.insert(list, node)
		end
	end
	if #list == 0 then
		return
	end
	local nextIndex, finished = 1, 0
	-- executor decompile calls are limited to DecompileThreads at once inside nativeDecompile, web requests to the
	-- service's InFlight, so extra workers only ever wait on the web
	local threads = math.clamp(math.floor(tonumber(Options.DecompileThreads) or 1), 1, 32)
	if Web.mode then
		threads = math.max(threads, math.min(Web.cfg.InFlight or 1, 8))
	end
	local started = os.clock()
	local function worker()
		while nextIndex <= #list do
			local scr = list[nextIndex]
			nextIndex += 1
			pcall(Scripts.source, scr)
			finished += 1
		end
	end
	if threads == 1 then
		-- same loop, inline, so the status line updates between scripts
		for i, scr in list do
			pcall(Scripts.source, scr)
			finished = i
			if i % 5 == 0 then
				progress("decompiling scripts", i, #list)
			end
			maybeYield()
		end
	else
		for _ = 1, math.min(threads, #list) do
			task.spawn(worker)
		end
		local budget = #list * (Options.DecompileTimeout + 5) / threads + 60
		if Web.mode then
			budget += #list * 60 / math.max(1, math.min(Web.cfg.PerMinute or 60, 6000)) * 2
		end
		while finished < #list and os.clock() - started < budget do
			progress("decompiling scripts", finished, #list)
			task.wait(0.2)
		end
	end
	log(("Scripts: %d handled in %.1fs"):format(#list, os.clock() - started))
end

----------------------------------------------------------------------
-- Terrain voxel fallback (when SmoothGrid can't be read)
----------------------------------------------------------------------
local TERRAIN_LOADER = [==[
-- Sleepy Saves terrain rebuild. SmoothGrid could not be read on the client, so the voxels were dumped instead.
-- Run once in the Studio command bar (with this folder still in ServerStorage):
--   require(game.ServerStorage.SleepySaves.TerrainVoxels.Rebuild)()
local MATERIALS = __MATERIALS__
local COLORS = __COLORS__
local PARTS = __PARTS__
local A = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local LUT = {}
for i = 1, 64 do
	LUT[string.byte(A, i)] = i - 1
end
local function decode(s)
	local n = #s
	local out = buffer.create(n // 4 * 3)
	local o = 0
	for i = 1, n, 4 do
		local a, b, c, d = string.byte(s, i, i + 3)
		local v = LUT[a] * 262144 + LUT[b] * 4096 + (LUT[c] or 0) * 64 + (LUT[d] or 0)
		buffer.writeu8(out, o, v // 65536)
		o += 1
		if c ~= 61 then
			buffer.writeu8(out, o, (v // 256) % 256)
			o += 1
		end
		if d ~= 61 then
			buffer.writeu8(out, o, v % 256)
			o += 1
		end
	end
	return out
end
return function()
	local terrain = workspace.Terrain
	local chunks = {}
	for i = 1, PARTS do
		chunks[i] = require(script.Parent["Data" .. i])
	end
	local buf = decode(table.concat(chunks))
	local pos = 0
	local function u16() local v = buffer.readu16(buf, pos) pos += 2 return v end
	local function u32() local v = buffer.readu32(buf, pos) pos += 4 return v end
	local function i32() local v = buffer.readi32(buf, pos) pos += 4 return v end
	local mats = {}
	for i, name in MATERIALS do
		mats[i] = Enum.Material[name]
	end
	local count = u32()
	for c = 1, count do
		local cx, cy, cz = i32(), i32(), i32()
		local sx, sy, sz = u16(), u16(), u16()
		local runs = u32()
		local M, O = table.create(sx), table.create(sx)
		for x = 1, sx do
			local mx, ox = table.create(sy), table.create(sy)
			for y = 1, sy do
				mx[y] = table.create(sz, Enum.Material.Air)
				ox[y] = table.create(sz, 0)
			end
			M[x], O[x] = mx, ox
		end
		local x, y, z = 1, 1, 1
		for _ = 1, runs do
			local key, len = u16(), u16()
			local mat = key == 0 and Enum.Material.Air or mats[key // 256]
			local occ = key == 0 and 0 or (key % 256) / 255
			for _ = 1, len do
				M[x][y][z] = mat
				O[x][y][z] = occ
				z += 1
				if z > sz then
					z = 1
					y += 1
					if y > sy then
						y = 1
						x += 1
					end
				end
			end
		end
		local min = Vector3.new(cx, cy, cz) * 4
		terrain:WriteVoxels(Region3.new(min, min + Vector3.new(sx, sy, sz) * 4), 4, M, O)
		if c % 8 == 0 then
			task.wait()
		end
	end
	for name, rgb in COLORS do
		pcall(function()
			terrain:SetMaterialColor(Enum.Material[name], Color3.fromRGB(rgb[1], rgb[2], rgb[3]))
		end)
	end
	print("[Sleepy Saves] Terrain rebuilt from " .. count .. " chunks")
end
]==]

local function luaList(t)
	local parts = {}
	for _, v in t do
		table.insert(parts, string.format("%q", v))
	end
	return "{" .. table.concat(parts, ", ") .. "}"
end

local function terrainVoxelDump(terrain, minV, maxV)
	local CH = 64
	local okE, ext = pcall(index, terrain, "MaxExtents")
	local vmin = Vector3.new(math.floor(minV.X / 4), math.floor(minV.Y / 4), math.floor(minV.Z / 4))
	local vmax = Vector3.new(math.ceil(maxV.X / 4), math.ceil(maxV.Y / 4), math.ceil(maxV.Z / 4))
	if okE and ext then
		vmin = Vector3.new(math.max(vmin.X, ext.Min.X), math.max(vmin.Y, ext.Min.Y), math.max(vmin.Z, ext.Min.Z))
		vmax = Vector3.new(math.min(vmax.X, ext.Max.X), math.min(vmax.Y, ext.Max.Y), math.min(vmax.Z, ext.Max.Z))
	end
	local matIndex, matNames = {}, {}
	local AIR = Enum.Material.Air
	local records = {}
	local started = os.clock()
	local scanned, total = 0, math.ceil((vmax.X - vmin.X) / CH) * math.ceil((vmax.Y - vmin.Y) / CH) * math.ceil((vmax.Z - vmin.Z) / CH)
	for cx = vmin.X, vmax.X - 1, CH do
		for cy = vmin.Y, vmax.Y - 1, CH do
			for cz = vmin.Z, vmax.Z - 1, CH do
				if os.clock() - started > Options.TerrainBudgetSeconds then
					warnf("terrain voxel dump hit its time budget, terrain will be incomplete")
					return records, matNames, false
				end
				scanned += 1
				local hi = Vector3.new(math.min(cx + CH, vmax.X), math.min(cy + CH, vmax.Y), math.min(cz + CH, vmax.Z))
				local okR, m, o = pcall(terrain.ReadVoxels, terrain, Region3.new(Vector3.new(cx, cy, cz) * 4, hi * 4), 4)
				if okR and m then
					local size = m.Size
					local sx, sy, sz = size.X, size.Y, size.Z
					local runs, nonAir = {}, false
					local prev, run = nil, 0
					for x = 1, sx do
						local mx, ox = m[x], o[x]
						for y = 1, sy do
							local my, oy = mx[y], ox[y]
							for z = 1, sz do
								local mat = my[z]
								local key = 0
								if mat ~= AIR then
									nonAir = true
									local idx = matIndex[mat]
									if not idx then
										table.insert(matNames, mat.Name)
										idx = #matNames
										matIndex[mat] = idx
									end
									key = idx * 256 + math.clamp(math.floor(oy[z] * 255 + 0.5), 1, 255)
								end
								if key == prev and run < 65535 then
									run += 1
								else
									if prev then
										table.insert(runs, pack("<I2I2", prev, run))
									end
									prev, run = key, 1
								end
							end
						end
					end
					if prev then
						table.insert(runs, pack("<I2I2", prev, run))
					end
					if nonAir then
						table.insert(records, pack("<i4i4i4I2I2I2I4", cx, cy, cz, sx, sy, sz, #runs) .. table.concat(runs))
					end
				end
				if scanned % 4 == 0 then
					progress("terrain voxel chunks", scanned, total)
					task.wait()
				end
			end
		end
	end
	return records, matNames, true
end

----------------------------------------------------------------------
-- Tree collection
----------------------------------------------------------------------
local PLACE_SERVICES = {
	"Workspace", "Players", "Lighting", "MaterialService", "ReplicatedFirst", "ReplicatedStorage",
	"ServerScriptService", "ServerStorage", "StarterGui", "StarterPack", "StarterPlayer", "Teams", "SoundService",
	"Chat", "TextChatService", "LocalizationService", "TestService", "VoiceChatService", "ProximityPromptService",
	"JointsService", "AvatarSettings",
}
local PLACE_SERVICE_SET = {}
for _, s in PLACE_SERVICES do
	PLACE_SERVICE_SET[s] = true
end
local SERVICE_SKIP = {
	CoreGui = true, CorePackages = true, RobloxReplicatedStorage = true, RobloxPluginGuiService = true,
	PluginGuiService = true, PluginDebugService = true, StudioData = true, Selection = true,
	NonReplicatedCSGDictionaryService = true, CSGDictionaryService = true, LogService = true,
	-- runtime services: performance counters, core script entries, connections. Nothing of the game's lives there.
	Stats = true, ScriptContext = true, MemStorageService = true, NetworkClient = true, ControllerService = true,
	FaceAnimatorService = true, InsertService = true, GuiService = true,
}
local SKIP_CLASSES = { TouchTransmitter = true }
local AS_FOLDER = {
	Player = true, PlayerGui = true, PlayerScripts = true, PlayerMouse = true, AnimationTrack = true,
	StudioData = true, TextSource = true, ScreenshotHud = true,
}
-- Things Roblox inserts into every player; kept only when the game ships its own copy in StarterPlayerScripts/StarterGui
local ROBLOX_DEFAULTS = {
	PlayerScripts = { PlayerModule = true, RbxCharacterSounds = true, PlayerScriptsLoader = true, ChatScript = true, BubbleChat = true },
	PlayerGui = { Chat = true, BubbleChat = true, Freecam = true, TouchGui = true, ProximityPrompts = true },
}
local NIL_WRAPPERS = {
	{ "Attachment", "Part" }, -- also Bone
	{ "Animator", "AnimationController" },
	{ "BaseWrap", "MeshPart" },
	{ "AdPortal", "Part" },
}

local Tree = {
	children = {},
	ref = {},
	count = 0,
	extra = setmetatable({}, { __mode = "k" }), -- node -> extra children appended after its own
	classCounts = {},
	assets = {},
	animIds = {},
	animOrder = {},
	flattened = 0, -- instances moved up by MaxDepth
	classOverride = setmetatable({}, { __mode = "k" }), -- instance -> class to write it as (unions as parts)
	override = setmetatable({}, { __mode = "k" }), -- instance -> { property = value } written instead of the live value
}

local function virtual(className, name, children, props, source)
	return { __virtual = true, ClassName = className, Name = name, Children = children or {}, Props = props, Source = source }
end

local function isCharacter(inst)
	local ok, plr = pcall(Players.GetPlayerFromCharacter, Players, inst)
	return ok and plr ~= nil
end

local function skipInstance(inst)
	if OWN[inst] then
		return true
	end
	local cn = classOf(inst)
	if not cn or SKIP_CLASSES[cn] then
		return true
	end
	if cn == "Player" and inst.Parent == Players then
		return true
	end
	if cn == "Model" and not Options.SavePlayerCharacters and isCharacter(inst) then
		local lp = Players.LocalPlayer
		if not (Options.SaveLocalCharacter and lp and inst == lp.Character) then
			return true
		end
	end
	if Options.IgnoreNotArchivable then
		local ok, a = pcall(index, inst, "Archivable")
		if ok and a == false then
			return true
		end
	end
	if #Options.IgnoreList > 0 then
		for _, entry in Options.IgnoreList do
			if entry == inst or entry == cn then
				return true
			end
		end
	end
	return false
end

local ASSET_PROPS = {
	MeshPart = { "MeshId", "TextureID" }, SpecialMesh = { "MeshId", "TextureId" }, Decal = { "Texture" },
	Texture = { "Texture" }, Sound = { "SoundId" }, Animation = { "AnimationId" }, ImageLabel = { "Image" },
	ImageButton = { "Image", "HoverImage", "PressedImage" }, Shirt = { "ShirtTemplate" }, Pants = { "PantsTemplate" },
	ShirtGraphic = { "Graphic" }, ParticleEmitter = { "Texture" }, Beam = { "Texture" }, Trail = { "Texture" },
	Sky = { "SkyboxBk", "SkyboxDn", "SkyboxFt", "SkyboxLf", "SkyboxRt", "SkyboxUp", "SunTextureId", "MoonTextureId" },
	SurfaceAppearance = { "ColorMap", "MetalnessMap", "NormalMap", "RoughnessMap" },
}

local function addAnimId(id)
	if type(id) == "string" and id ~= "" and not Tree.animIds[id] then
		Tree.animIds[id] = true
		table.insert(Tree.animOrder, id)
	end
end

local function visitForReport(inst, cn)
	Tree.classCounts[cn] = (Tree.classCounts[cn] or 0) + 1
	local props = ASSET_PROPS[cn]
	if props then
		for _, prop in props do
			local ok, v = pcall(index, inst, prop)
			if ok and type(v) == "string" and v ~= "" then
				local e = Tree.assets[v]
				if not e then
					e = { value = v, uses = 0, kinds = {} }
					Tree.assets[v] = e
				end
				e.uses += 1
				e.kinds[cn .. "." .. prop] = true
			end
		end
	end
	if cn == "Animation" then
		local ok, id = pcall(index, inst, "AnimationId")
		if ok then
			addAnimId(id)
		end
	elseif cn == "Animator" then
		local ok, tracks = pcall(inst.GetPlayingAnimationTracks, inst)
		if ok then
			for _, t in tracks do
				pcall(function()
					addAnimId(t.Animation.AnimationId)
				end)
			end
		end
	end
end

local function liveChildren(inst)
	local ok, kids = pcall(inst.GetChildren, inst)
	return ok and kids or {}
end

-- Breadth of the walk: assigns referents and records each node's children
local function collect(roots, baseDepth)
	local queued = {}
	local stack = {}
	local maxDepth = math.max(2, math.floor(tonumber(Options.MaxDepth) or math.huge))
	local depthOf, ownerOf = {}, {} -- depth in the saved tree; below MaxDepth, the ancestor that takes the children
	for i = #roots, 1, -1 do
		if not queued[roots[i]] then
			queued[roots[i]] = true
			depthOf[roots[i]] = baseDepth or 1
			table.insert(stack, roots[i])
		end
	end
	while #stack > 0 do
		local node = table.remove(stack)
		local depth = depthOf[node] or 1
		depthOf[node] = nil
		Tree.count += 1
		Tree.ref[node] = "RBX" .. string.format("%X", Tree.count)
		local kids = {}
		local source
		if type(node) == "table" then
			source = node.Children
		else
			local cn = classOf(node) or "?"
			visitForReport(node, cn)
			source = liveChildren(node)
		end
		for _, k in source do
			if not queued[k] and (type(k) == "table" or not skipInstance(k)) then
				queued[k] = true
				table.insert(kids, k)
			end
		end
		local extra = Tree.extra[node]
		if extra then
			for _, k in extra do
				if not queued[k] then
					queued[k] = true
					table.insert(kids, k)
				end
			end
		end
		if #kids > 0 then
			if depth >= maxDepth then
				-- too deep for Studio: the children go to the ancestor at MaxDepth, in order, nothing dropped
				local owner = ownerOf[node] or node
				ownerOf[node] = nil
				if owner ~= node then
					Tree.flattened += #kids
				end
				local list = Tree.children[owner] or {}
				Tree.children[owner] = list
				for _, k in kids do
					table.insert(list, k)
					ownerOf[k] = owner
				end
			else
				Tree.children[node] = kids
			end
			for i = #kids, 1, -1 do
				depthOf[kids[i]] = depth + 1
				table.insert(stack, kids[i])
			end
		end
		if Tree.count % 2000 == 0 then
			progress("collecting", Tree.count)
		end
		maybeYield()
	end
end

-- ScriptsOnly: drop every branch without a script. Roots (services, or the saved objects) stay.
local function pruneToScripts(roots, alsoKeep)
	local order, stack = {}, {}
	for _, r in roots do
		table.insert(stack, r)
	end
	while #stack > 0 do
		local node = table.remove(stack)
		table.insert(order, node)
		local kids = Tree.children[node]
		if kids then
			for _, k in kids do
				table.insert(stack, k)
			end
		end
	end
	local keep = {}
	for _, r in roots do
		keep[r] = true
	end
	for _, r in alsoKeep do
		keep[r] = true
	end
	for i = #order, 1, -1 do -- children come after their parent in `order`, so walk it backwards
		local node = order[i]
		local isScript
		if type(node) == "table" then
			isScript = node.Source ~= nil
		else
			isScript = SCRIPT_CLASSES[classOf(node) or ""] == true
		end
		local kids = Tree.children[node]
		if kids then
			local kept = {}
			for _, k in kids do
				if keep[k] then
					table.insert(kept, k)
				end
			end
			Tree.children[node] = if #kept > 0 then kept else nil
			if #kept > 0 then
				isScript = true
			end
		end
		if isScript then
			keep[node] = true
		end
	end
	local total, kept = Tree.count, 0
	table.clear(Tree.classCounts)
	for node in Tree.ref do
		if keep[node] then
			kept += 1
			if type(node) ~= "table" then
				local cn = classOf(node) or "?"
				Tree.classCounts[cn] = (Tree.classCounts[cn] or 0) + 1
			end
		else
			Tree.ref[node] = nil
		end
	end
	Tree.count = kept
	return kept, total
end

local function ghostSignature(inst)
	local cn, name = classOf(inst) or "?", nameOf(inst)
	local ok, pos = pcall(function()
		if inst:IsA("BasePart") then
			return inst.Position
		elseif inst:IsA("Model") then
			return inst:GetPivot().Position
		end
		return nil
	end)
	if ok and pos then
		return cn .. "|" .. name .. "|" .. math.floor(pos.X + 0.5) .. "," .. math.floor(pos.Y + 0.5) .. "," .. math.floor(pos.Z + 0.5)
	end
	return cn .. "|" .. name
end

-- Streamed-out instances go back under the parent they had, unless an equal instance streamed back in
local function placeGhosts(orphans)
	local sigCache = setmetatable({}, { __mode = "k" })
	local function liveSigs(parent)
		local s = sigCache[parent]
		if not s then
			s = {}
			for _, c in liveChildren(parent) do
				s[ghostSignature(c)] = true
			end
			sigCache[parent] = s
		end
		return s
	end
	local placed = 0
	for inst, parent in Ghosts.parentOf do
		local okP, cur = pcall(index, inst, "Parent")
		if okP and cur ~= parent and not inst:IsDescendantOf(game) then
			local sigs = liveSigs(parent)
			local sig = ghostSignature(inst)
			if not sigs[sig] then
				sigs[sig] = true
				if parent:IsDescendantOf(game) or Ghosts.parentOf[parent] then
					Tree.extra[parent] = Tree.extra[parent] or {}
					table.insert(Tree.extra[parent], inst)
				else
					table.insert(orphans, inst)
				end
				placed += 1
			end
		end
	end
	Ghosts.count = placed
	return placed
end

----------------------------------------------------------------------
-- XML writer
----------------------------------------------------------------------
local Out = { parts = {}, n = 0, bytes = 0, total = 0, started = false, path = nil, memory = nil }

local function flush()
	if Out.n == 0 then
		return
	end
	local chunk = table.concat(Out.parts, "", 1, Out.n)
	table.clear(Out.parts)
	Out.n = 0
	Out.bytes = 0
	Out.total += #chunk
	if Out.memory then
		table.insert(Out.memory, chunk)
		return
	end
	if not Out.started then
		X.writefile(Out.path, chunk)
		Out.started = true
	else
		X.appendfile(Out.path, chunk)
	end
end

local function emit(s)
	Out.n += 1
	Out.parts[Out.n] = s
	Out.bytes += #s
	if Out.bytes >= Options.FlushBytes then
		flush()
	end
end

local SharedStrings = { order = {}, map = {} }
local function sharedKey(data)
	local key = base64(md5(data))
	if not SharedStrings.map[key] then
		SharedStrings.map[key] = data
		table.insert(SharedStrings.order, key)
	end
	return key
end

local function vec3(v)
	return "<X>" .. fnum(v.X) .. "</X><Y>" .. fnum(v.Y) .. "</Y><Z>" .. fnum(v.Z) .. "</Z>"
end
local function vec2(v)
	return "<X>" .. fnum(v.X) .. "</X><Y>" .. fnum(v.Y) .. "</Y>"
end
local CF_TAGS = { "X", "Y", "Z", "R00", "R01", "R02", "R10", "R11", "R12", "R20", "R21", "R22" }
local function cframe(v)
	local c = { v:GetComponents() }
	local parts = table.create(12)
	for i = 1, 12 do
		parts[i] = "<" .. CF_TAGS[i] .. ">" .. fnum(c[i]) .. "</" .. CF_TAGS[i] .. ">"
	end
	return table.concat(parts)
end

local function toBinary(v)
	if type(v) == "string" then
		return v
	elseif typeof(v) == "buffer" then
		return buffer.tostring(v)
	end
	return nil
end

local function contentUri(v)
	if v == nil then
		return nil
	end
	if type(v) == "string" then
		return v
	end
	if typeof(v) == "Content" then
		local ok, uri = pcall(index, v, "Uri")
		if ok and type(uri) == "string" then
			return uri
		end
	end
	return nil
end

-- Each returns tag, inner text; nil to skip the property
local SER = {
	bool = function(v)
		return "bool", v and "true" or "false"
	end,
	int = function(v)
		return "int", fint(v)
	end,
	int64 = function(v)
		return "int64", fint(v)
	end,
	float = function(v)
		return "float", fnum(v)
	end,
	double = function(v)
		return "double", fdouble(v)
	end,
	string = function(v)
		if type(v) ~= "string" then
			v = tostring(v)
		end
		return "string", esc(anonymize(v))
	end,
	ProtectedString = function(v)
		return "ProtectedString", cdata(anonymize(tostring(v)))
	end,
	BinaryString = function(v)
		local s = toBinary(v)
		if not s then
			return nil
		end
		return "BinaryString", base64(s)
	end,
	SharedString = function(v)
		local s = toBinary(v)
		if not s then
			return nil
		end
		return "SharedString", sharedKey(s)
	end,
	NetAssetRef = function(v)
		local s = toBinary(v)
		if not s or s == "" then
			return nil
		end
		return "NetAssetRef", sharedKey(s)
	end,
	ContentId = function(v)
		local uri = contentUri(v)
		if not uri or uri == "" then
			return "Content", "<null></null>"
		end
		return "Content", "<url>" .. esc(uri) .. "</url>"
	end,
	Content = function(v)
		local uri = contentUri(v)
		if not uri or uri == "" then
			return "Content", "<null></null>"
		end
		return "Content", "<uri>" .. esc(uri) .. "</uri>"
	end,
	Vector2 = function(v)
		return "Vector2", vec2(v)
	end,
	Vector3 = function(v)
		return "Vector3", vec3(v)
	end,
	Vector2int16 = function(v)
		return "Vector2int16", vec2(v)
	end,
	Vector3int16 = function(v)
		return "Vector3int16", vec3(v)
	end,
	CFrame = function(v)
		return "CoordinateFrame", cframe(v)
	end,
	OptionalCoordinateFrame = function(v)
		if typeof(v) ~= "CFrame" then
			return "OptionalCoordinateFrame", ""
		end
		return "OptionalCoordinateFrame", "<CFrame>" .. cframe(v) .. "</CFrame>"
	end,
	Color3 = function(v)
		return "Color3", "<R>" .. fnum(v.R) .. "</R><G>" .. fnum(v.G) .. "</G><B>" .. fnum(v.B) .. "</B>"
	end,
	Color3uint8 = function(v)
		if type(v) == "number" then
			return "Color3uint8", fint(v)
		end
		local r = math.clamp(math.floor(v.R * 255 + 0.5), 0, 255)
		local g = math.clamp(math.floor(v.G * 255 + 0.5), 0, 255)
		local b = math.clamp(math.floor(v.B * 255 + 0.5), 0, 255)
		return "Color3uint8", fint(0xFF000000 + r * 65536 + g * 256 + b)
	end,
	BrickColor = function(v)
		if type(v) == "number" then
			return "int", fint(v)
		end
		return "int", fint(v.Number)
	end,
	UDim = function(v)
		return "UDim", "<S>" .. fnum(v.Scale) .. "</S><O>" .. fint(v.Offset) .. "</O>"
	end,
	UDim2 = function(v)
		return "UDim2", "<XS>" .. fnum(v.X.Scale) .. "</XS><XO>" .. fint(v.X.Offset) .. "</XO><YS>" .. fnum(v.Y.Scale)
			.. "</YS><YO>" .. fint(v.Y.Offset) .. "</YO>"
	end,
	Rect = function(v)
		return "Rect2D", "<min>" .. vec2(v.Min) .. "</min><max>" .. vec2(v.Max) .. "</max>"
	end,
	NumberSequence = function(v)
		local parts = {}
		for _, k in v.Keypoints do
			table.insert(parts, fnum(k.Time) .. " " .. fnum(k.Value) .. " " .. fnum(k.Envelope) .. " ")
		end
		return "NumberSequence", table.concat(parts)
	end,
	ColorSequence = function(v)
		local parts = {}
		for _, k in v.Keypoints do
			table.insert(parts, fnum(k.Time) .. " " .. fnum(k.Value.R) .. " " .. fnum(k.Value.G) .. " " .. fnum(k.Value.B) .. " 0 ")
		end
		return "ColorSequence", table.concat(parts)
	end,
	NumberRange = function(v)
		return "NumberRange", fnum(v.Min) .. " " .. fnum(v.Max) .. " "
	end,
	Faces = function(v)
		local n = (v.Right and 1 or 0) + (v.Top and 2 or 0) + (v.Back and 4 or 0) + (v.Left and 8 or 0)
			+ (v.Bottom and 16 or 0) + (v.Front and 32 or 0)
		return "Faces", "<faces>" .. n .. "</faces>"
	end,
	Axes = function(v)
		local n = (v.X and 1 or 0) + (v.Y and 2 or 0) + (v.Z and 4 or 0)
		return "Axes", "<axes>" .. n .. "</axes>"
	end,
	PhysicalProperties = function(v)
		if typeof(v) ~= "PhysicalProperties" then
			return "PhysicalProperties", "<CustomPhysics>false</CustomPhysics>"
		end
		local s = "<CustomPhysics>true</CustomPhysics><Density>" .. fnum(v.Density) .. "</Density><Friction>"
			.. fnum(v.Friction) .. "</Friction><Elasticity>" .. fnum(v.Elasticity) .. "</Elasticity><FrictionWeight>"
			.. fnum(v.FrictionWeight) .. "</FrictionWeight><ElasticityWeight>" .. fnum(v.ElasticityWeight) .. "</ElasticityWeight>"
		local ok, aa = pcall(index, v, "AcousticAbsorption")
		if ok and type(aa) == "number" then
			s ..= "<AcousticAbsorption>" .. fnum(aa) .. "</AcousticAbsorption>"
		end
		return "PhysicalProperties", s
	end,
	Ray = function(v)
		return "Ray", "<origin>" .. vec3(v.Origin) .. "</origin><direction>" .. vec3(v.Direction) .. "</direction>"
	end,
	Font = function(v)
		local okw, w = pcall(index, v, "Weight")
		local oks, st = pcall(index, v, "Style")
		return "Font", "<Family><url>" .. esc(v.Family) .. "</url></Family><Weight>" .. (okw and w and w.Value or 400)
			.. "</Weight><Style>" .. (oks and st and st.Name or "Normal") .. "</Style>"
	end,
}

-- Types where a nil value still means something
local NIL_OK = { OptionalCoordinateFrame = true, PhysicalProperties = true, Content = true, ContentId = true }

local function serializeProp(P, v, typeOverride)
	local tag, inner
	if P.cat == "Enum" then
		if typeof(v) == "EnumItem" then
			tag, inner = "token", tostring(v.Value)
		elseif type(v) == "number" then
			tag, inner = "token", fint(v)
		else
			return nil
		end
	elseif P.cat == "Class" then
		local r = v ~= nil and Tree.ref[v]
		tag, inner = "Ref", r or "null"
	else
		if v == nil and not NIL_OK[typeOverride or P.type] then
			return nil
		end
		local f = SER[typeOverride or P.type]
		if not f then
			return nil
		end
		local ok, t, i = pcall(f, v)
		if not ok or not t then
			return nil
		end
		tag, inner = t, i
	end
	return "<" .. tag .. ' name="' .. P.name .. '">' .. inner .. "</" .. tag .. ">"
end

-- Reads one property. Returns ok, value.
local hiddenBroken = false
-- UGCValidationService:GetPropertyValue, when UseUGCValidation turns it on (see the start-up checks)
local UGC = { read = nil, calls = 0, hits = 0 }
local function readProp(inst, P, bulk, oracle, hiddenBulk)
	if bulk then
		local v = bulk[P.name]
		if v ~= nil then
			return true, v
		end
	end
	if oracle and P.notScriptable then
		local v = oracle[P.name]
		if v ~= nil then
			return true, v
		end
	end
	if not P.notScriptable and not P.noIndex then
		local ok, v = pcall(index, inst, P.name)
		if ok then
			P.stats.ok += 1
			return true, v
		end
		P.stats.fails += 1
		if P.stats.fails >= 64 and P.stats.ok == 0 then
			P.noIndex = true
		end
	end
	if hiddenBulk and P.notScriptable then -- gethiddenproperties: every hidden value in one call
		local v = hiddenBulk[P.name]
		if v ~= nil then
			return true, v
		end
	end
	if X.gethiddenproperty and not hiddenBroken and not P.noHidden then
		local ok, v = pcall(X.gethiddenproperty, inst, P.name)
		if ok and (v ~= nil or P.cat == "Class") then
			return true, v
		end
	end
	-- Always nil for Class (Ref) properties, so those are left to the other sources
	if UGC.read and P.notScriptable and P.cat ~= "Class" then
		UGC.calls += 1
		local ok, v = pcall(UGC.read, inst, P.name)
		if ok and v ~= nil then
			UGC.hits += 1
			return true, v
		end
	end
	if oracle then
		local v = oracle[P.name]
		if v ~= nil then
			return true, v
		end
	end
	if P.fallback then
		local ok, v = pcall(P.fallback, inst)
		if ok and v ~= nil then
			return true, v
		end
	end
	P.stats.missing = (P.stats.missing or 0) + 1 -- no source had a value: listed in report.json
	return false
end

local Defaults = {}
local function defaultValue(cn, P)
	local d = Defaults[cn]
	if d == nil then
		local ok, inst = pcall(Instance.new, cn)
		d = { inst = ok and inst or false, values = {} }
		Defaults[cn] = d
	end
	if not d.inst then
		return false
	end
	local cached = d.values[P.name]
	if cached == nil then
		local ok, v = pcall(index, d.inst, P.name)
		cached = ok and { v } or false
		d.values[P.name] = cached
	end
	return cached
end

local NEVER_DEFAULT_SKIP = { Name = true, Source = true, AttributesSerialize = true, Tags = true }

local Terrain = { plan = "none", smoothGrid = nil }
local WriteStats = { instances = 0, props = 0 }

-- Marks a property that was read fine and is nil (a Ref to nothing, an unset OptionalCoordinateFrame, ...)
local NILV = setmetatable({}, {
	__tostring = function()
		return "nil"
	end,
})
local EMPTY_ATTRIBUTES = string.rep(string.char(0), 4)

-- Reads every saved property of a real instance: name -> value (NILV for nil). Shared by both writers.
local hasHidden = {} -- [className] = whether any saved property of it is NotScriptable
local function instanceValues(inst, cn)
	local vals = {}
	local bulk
	if X.getproperties and Options.UseGetProperties then
		local ok, t = pcall(X.getproperties, inst)
		if ok and type(t) == "table" then
			bulk = t
		end
	end
	local hiddenBulk
	if X.gethiddenproperties then
		local any = hasHidden[cn]
		if any == nil then
			any = false
			for _, P in API.props(cn) do
				if P.notScriptable then
					any = true
					break
				end
			end
			hasHidden[cn] = any
		end
		if any then
			local ok, t = pcall(X.gethiddenproperties, inst)
			if ok and type(t) == "table" then
				hiddenBulk = t
			end
		end
	end
	local oracle = Oracle.values[inst]
	local isScript = SCRIPT_CLASSES[cn]
	if isScript then
		local okS, src = pcall(Scripts.source, inst)
		vals.Source = okS and src or ("-- Sleepy Saves: " .. tostring(src))
	end
	local isTerrain = cn == "Terrain"
	for _, P in API.props(cn) do
		local name = P.name
		if isTerrain and name == "SmoothGrid" then
			vals.SmoothGrid = Terrain.smoothGrid
		elseif not (isScript and name == "Source") then -- Source was read above
			local ok, v = readProp(inst, P, bulk, oracle, hiddenBulk)
			if name == "AttributesSerialize" or name == "Tags" then
				if not ok or type(v) ~= "string" or v == "" or (name == "AttributesSerialize" and v == EMPTY_ATTRIBUTES) then
					local okF, fv = pcall(P.fallback or function() end, inst)
					v = okF and fv or nil
				end
				ok = v ~= nil and v ~= ""
			end
			if ok and Options.IgnoreDefaultProperties and not NEVER_DEFAULT_SKIP[name] and P.cat ~= "Class" then
				local d = defaultValue(cn, P)
				if d and d[1] == v then
					ok = false
				end
			end
			if ok then
				vals[name] = if v == nil then NILV else v
			end
		end
	end
	local ov = Tree.override[inst]
	if ov then
		for name, v in ov do
			vals[name] = v
		end
	end
	return vals
end

local function writeInstance(inst)
	local cn = Tree.classOverride[inst] or classOf(inst)
	if ENV.trace then
		trace("write " .. tostring(cn) .. " " .. nameOf(inst))
	end
	local ref = Tree.ref[inst]
	if AS_FOLDER[cn] then
		emit('<Item class="Folder" referent="' .. ref .. '"><Properties><string name="Name">' .. esc(anonymize(nameOf(inst)))
			.. "</string></Properties>")
		return
	end
	emit('<Item class="' .. cn .. '" referent="' .. ref .. '"><Properties>')
	local tRead = os.clock()
	local vals = instanceValues(inst, cn)
	addTime("readProperties", tRead)
	local isScript = SCRIPT_CLASSES[cn]
	if isScript then
		emit('<ProtectedString name="Source">' .. cdata(anonymize(vals.Source)) .. "</ProtectedString>")
	end
	for _, P in API.props(cn) do
		local name = P.name
		local v = vals[name]
		if v ~= nil and not (isScript and name == "Source") then
			local xml = serializeProp(P, if v == NILV then nil else v, if name == "Tags" then "BinaryString" else nil)
			if xml then
				emit(xml)
				WriteStats.props += 1
			end
		end
	end
	emit("</Properties>")
end

local function writeNodeOpen(node)
	WriteStats.instances += 1
	if type(node) == "table" then
		emit('<Item class="' .. node.ClassName .. '" referent="' .. Tree.ref[node] .. '"><Properties><string name="Name">'
			.. esc(node.Name) .. "</string>")
		if node.Source then
			emit('<ProtectedString name="Source">' .. cdata(node.Source) .. "</ProtectedString>")
		end
		if node.Props then
			for _, p in node.Props do
				local xml = serializeProp({ name = p[2], type = p[1], cat = "DataType" }, p[3])
				if xml then
					emit(xml)
				end
			end
		end
		emit("</Properties>")
	else
		writeInstance(node)
	end
	if WriteStats.instances % 500 == 0 then
		progress("writing", WriteStats.instances, Tree.count)
	end
	maybeYield()
end

-- Depth-first without recursion, so a very deep tree can't overflow the Luau stack
local CLOSE_ITEM = {}
local function writeTree(root)
	local stack = { root }
	while #stack > 0 do
		local node = table.remove(stack)
		if node == CLOSE_ITEM then
			emit("</Item>")
		else
			writeNodeOpen(node)
			table.insert(stack, CLOSE_ITEM)
			local kids = Tree.children[node]
			if kids then
				for i = #kids, 1, -1 do
					table.insert(stack, kids[i])
				end
			end
		end
	end
end

local function writeXml(roots, isModel)
	emit('<roblox xmlns:xmime="http://www.w3.org/2005/05/xmlmime" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" '
		.. 'xsi:noNamespaceSchemaLocation="http://www.roblox.com/roblox.xsd" version="4">')
	if not isModel then
		emit('<Meta name="ExplicitAutoJoints">true</Meta>')
	end
	emit("<External>null</External><External>nil</External>")
	for _, r in roots do
		writeTree(r)
	end
	if #SharedStrings.order > 0 then
		emit("<SharedStrings>")
		for _, key in SharedStrings.order do
			emit('<SharedString md5="' .. key .. '">' .. base64(SharedStrings.map[key]) .. "</SharedString>")
		end
		emit("</SharedStrings>")
	end
	emit("</roblox>")
end

----------------------------------------------------------------------
-- Binary writer (.rbxl / .rbxm): the format Studio saves, several times smaller than XML
----------------------------------------------------------------------
local Binary = {}
do
	local TMPB = buffer.create(8)
	local function f32bits(x)
		buffer.writef32(TMPB, 0, x)
		local u = buffer.readu32(TMPB, 0)
		return (u % 2147483648) * 2 + u // 2147483648 -- sign bit moved to the bottom
	end
	local function zig32(v)
		v = tonumber(v) or 0
		if v ~= v then
			v = 0
		end
		v = math.clamp(math.floor(v), -2147483648, 2147483647)
		return if v >= 0 then v * 2 else -v * 2 - 1
	end

	-- Growable little-endian byte writer
	local W = {}
	W.__index = W
	local function newWriter(cap)
		return setmetatable({ b = buffer.create(math.max(cap or 64, 16)), n = 0 }, W)
	end
	function W:grow(k)
		local need = self.n + k
		local len = buffer.len(self.b)
		if need > len then
			local nb = buffer.create(math.max(len * 2, need))
			buffer.copy(nb, 0, self.b, 0, self.n)
			self.b = nb
		end
	end
	function W:u8(v)
		self:grow(1)
		buffer.writeu8(self.b, self.n, v)
		self.n += 1
	end
	function W:u16(v)
		self:grow(2)
		buffer.writeu16(self.b, self.n, v)
		self.n += 2
	end
	function W:i16(v)
		self:grow(2)
		buffer.writei16(self.b, self.n, math.clamp(math.floor(v), -32768, 32767))
		self.n += 2
	end
	function W:u32(v)
		self:grow(4)
		buffer.writeu32(self.b, self.n, v)
		self.n += 4
	end
	function W:f32(v)
		self:grow(4)
		buffer.writef32(self.b, self.n, v)
		self.n += 4
	end
	function W:f64(v)
		self:grow(8)
		buffer.writef64(self.b, self.n, v)
		self.n += 8
	end
	function W:bytes(s)
		local l = #s
		if l > 0 then
			self:grow(l)
			buffer.writestring(self.b, self.n, s)
			self.n += l
		end
	end
	function W:str(s)
		self:u32(#s)
		self:bytes(s)
	end
	-- n big-endian u32 values split into byte planes: every first byte, then every second byte, ...
	function W:planes(arr, n)
		self:grow(4 * n)
		local b, o, wr = self.b, self.n, buffer.writeu8
		for i = 1, n do
			local v = arr[i]
			wr(b, o + i - 1, v // 16777216)
			wr(b, o + n + i - 1, (v // 65536) % 256)
			wr(b, o + 2 * n + i - 1, (v // 256) % 256)
			wr(b, o + 3 * n + i - 1, v % 256)
		end
		self.n += 4 * n
	end
	function W:floats(arr, n)
		local t = table.create(n)
		for i = 1, n do
			t[i] = f32bits(arr[i])
		end
		self:planes(t, n)
	end
	function W:ints(arr, n)
		local t = table.create(n)
		for i = 1, n do
			t[i] = zig32(arr[i])
		end
		self:planes(t, n)
	end
	function W:refs(arr, n) -- referents are stored as zigzag deltas
		local t, prev = table.create(n), 0
		for i = 1, n do
			local r = arr[i]
			t[i] = zig32(r - prev)
			prev = r
		end
		self:planes(t, n)
	end
	function W:tostring()
		return buffer.readstring(self.b, 0, self.n)
	end

	local function toStr(v)
		if type(v) == "string" then
			return v
		end
		local tv = typeof(v)
		if tv == "buffer" then
			return buffer.tostring(v)
		elseif tv == "Content" then
			return contentUri(v)
		elseif tv == "number" or tv == "boolean" then
			return tostring(v)
		end
		return nil
	end
	local function num(v)
		if type(v) == "number" then
			return v
		elseif typeof(v) == "EnumItem" then
			return v.Value
		elseif type(v) == "boolean" then
			return v and 1 or 0
		end
		return nil
	end
	local function typed(name)
		return function(v)
			if typeof(v) == name then
				return v
			end
			return nil
		end
	end
	local function strings(w, vals, n)
		for i = 1, n do
			w:str(vals[i])
		end
	end
	local function bytesOf(w, vals, n)
		for i = 1, n do
			w:u8(vals[i])
		end
	end
	local function components(fields)
		return function(w, vals, n)
			for _, f in fields do
				local t = table.create(n)
				for i = 1, n do
					t[i] = vals[i][f]
				end
				w:floats(t, n)
			end
		end
	end
	local function axisNormal(a, b, c)
		if a == 1 and b == 0 and c == 0 then return 0 end
		if a == 0 and b == 1 and c == 0 then return 1 end
		if a == 0 and b == 0 and c == 1 then return 2 end
		if a == -1 and b == 0 and c == 0 then return 3 end
		if a == 0 and b == -1 and c == 0 then return 4 end
		if a == 0 and b == 0 and c == -1 then return 5 end
		return nil
	end
	-- Rotation ids for axis-aligned matrices (6 * RightVector normal + UpVector normal + 1), else a full matrix,
	-- then the positions as three float planes
	local function writeCFrames(w, vals, n)
		local xs, ys, zs = table.create(n), table.create(n), table.create(n)
		for i = 1, n do
			local x, y, z, r00, r01, r02, r10, r11, r12, r20, r21, r22 = vals[i]:GetComponents()
			xs[i], ys[i], zs[i] = x, y, z
			local nx, ny = axisNormal(r00, r10, r20), axisNormal(r01, r11, r21)
			if nx and ny and nx % 3 ~= ny % 3 then
				w:u8(6 * nx + ny + 1)
			else
				w:u8(0)
				w:f32(r00)
				w:f32(r01)
				w:f32(r02)
				w:f32(r10)
				w:f32(r11)
				w:f32(r12)
				w:f32(r20)
				w:f32(r21)
				w:f32(r22)
			end
		end
		w:floats(xs, n)
		w:floats(ys, n)
		w:floats(zs, n)
	end
	local function byte8(v)
		return math.clamp(math.floor(v * 255 + 0.5), 0, 255)
	end

	-- Per value type: binary type id, filler for missing values, normalizer, column writer.
	-- nilv: what a property that reads as nil becomes (types where nil is a real value).
	local STRING = {
		id = 0x01, zero = "", write = strings,
		norm = function(v)
			local s = toStr(v)
			return s and anonymize(s)
		end,
	}
	local BINARY_STRING = { id = 0x01, zero = "", write = strings, norm = toStr }
	local SHARED = {
		id = 0x1C, zero = "", norm = toStr,
		write = function(w, vals, n, ctx)
			local t = table.create(n)
			for i = 1, n do
				t[i] = ctx.sstr(vals[i])
			end
			w:planes(t, n)
		end,
	}
	local BT = {
		string = STRING,
		ProtectedString = STRING,
		BinaryString = BINARY_STRING,
		SharedString = SHARED,
		NetAssetRef = SHARED,
		ContentId = { id = 0x01, zero = "", nilv = "", write = strings, norm = contentUri },
		bool = {
			id = 0x02, zero = false,
			norm = function(v)
				if type(v) == "boolean" then
					return v
				elseif type(v) == "number" then
					return v ~= 0
				end
				return nil
			end,
			write = function(w, vals, n)
				for i = 1, n do
					w:u8(vals[i] and 1 or 0)
				end
			end,
		},
		int = {
			id = 0x03, zero = 0, norm = num,
			write = function(w, vals, n)
				w:ints(vals, n)
			end,
		},
		int64 = {
			id = 0x1B, zero = 0, norm = num,
			write = function(w, vals, n)
				local hi, lo = table.create(n), table.create(n)
				for i = 1, n do
					local v = math.floor(vals[i])
					if v ~= v then
						v = 0
					end
					local u = if v >= 0 then v * 2 else -v * 2 - 1
					hi[i] = math.clamp(u // 4294967296, 0, 4294967295)
					lo[i] = u % 4294967296
				end
				w:planes(hi, n) -- bytes 0-3 of each value, then bytes 4-7
				w:planes(lo, n)
			end,
		},
		float = {
			id = 0x04, zero = 0, norm = num,
			write = function(w, vals, n)
				w:floats(vals, n)
			end,
		},
		double = {
			id = 0x05, zero = 0, norm = num,
			write = function(w, vals, n)
				for i = 1, n do
					w:f64(vals[i])
				end
			end,
		},
		UDim = {
			id = 0x06, zero = UDim.new(), norm = typed("UDim"),
			write = function(w, vals, n)
				local s, o = table.create(n), table.create(n)
				for i = 1, n do
					s[i], o[i] = vals[i].Scale, vals[i].Offset
				end
				w:floats(s, n)
				w:ints(o, n)
			end,
		},
		UDim2 = {
			id = 0x07, zero = UDim2.new(), norm = typed("UDim2"),
			write = function(w, vals, n)
				local xs, ys, xo, yo = table.create(n), table.create(n), table.create(n), table.create(n)
				for i = 1, n do
					local v = vals[i]
					xs[i], ys[i], xo[i], yo[i] = v.X.Scale, v.Y.Scale, v.X.Offset, v.Y.Offset
				end
				w:floats(xs, n)
				w:floats(ys, n)
				w:ints(xo, n)
				w:ints(yo, n)
			end,
		},
		Ray = {
			id = 0x08, zero = Ray.new(Vector3.zero, Vector3.zero), norm = typed("Ray"),
			write = function(w, vals, n)
				for i = 1, n do
					local o, d = vals[i].Origin, vals[i].Direction
					w:f32(o.X)
					w:f32(o.Y)
					w:f32(o.Z)
					w:f32(d.X)
					w:f32(d.Y)
					w:f32(d.Z)
				end
			end,
		},
		Faces = {
			id = 0x09, zero = 0, write = bytesOf,
			norm = function(v)
				if typeof(v) == "Faces" then
					return (v.Right and 1 or 0) + (v.Top and 2 or 0) + (v.Back and 4 or 0) + (v.Left and 8 or 0)
						+ (v.Bottom and 16 or 0) + (v.Front and 32 or 0)
				end
				return nil
			end,
		},
		Axes = {
			id = 0x0A, zero = 0, write = bytesOf,
			norm = function(v)
				if typeof(v) == "Axes" then
					return (v.X and 1 or 0) + (v.Y and 2 or 0) + (v.Z and 4 or 0)
				end
				return nil
			end,
		},
		BrickColor = {
			id = 0x0B, zero = 194,
			norm = function(v)
				if typeof(v) == "BrickColor" then
					return v.Number
				elseif type(v) == "number" and v >= 0 then
					return math.floor(v)
				end
				return nil
			end,
			write = function(w, vals, n)
				w:planes(vals, n)
			end,
		},
		Color3 = { id = 0x0C, zero = Color3.new(), norm = typed("Color3"), write = components({ "R", "G", "B" }) },
		Vector2 = { id = 0x0D, zero = Vector2.zero, norm = typed("Vector2"), write = components({ "X", "Y" }) },
		Vector3 = { id = 0x0E, zero = Vector3.zero, norm = typed("Vector3"), write = components({ "X", "Y", "Z" }) },
		CFrame = { id = 0x10, zero = CFrame.identity, norm = typed("CFrame"), write = writeCFrames },
		Vector3int16 = {
			id = 0x14, zero = Vector3int16.new(), norm = typed("Vector3int16"),
			write = function(w, vals, n)
				for i = 1, n do
					w:i16(vals[i].X)
					w:i16(vals[i].Y)
					w:i16(vals[i].Z)
				end
			end,
		},
		NumberSequence = {
			id = 0x15, zero = NumberSequence.new(0), norm = typed("NumberSequence"),
			write = function(w, vals, n)
				for i = 1, n do
					local kps = vals[i].Keypoints
					w:u32(#kps)
					for _, k in kps do
						w:f32(k.Time)
						w:f32(k.Value)
						w:f32(k.Envelope)
					end
				end
			end,
		},
		ColorSequence = {
			id = 0x16, zero = ColorSequence.new(Color3.new()), norm = typed("ColorSequence"),
			write = function(w, vals, n)
				for i = 1, n do
					local kps = vals[i].Keypoints
					w:u32(#kps)
					for _, k in kps do
						w:f32(k.Time)
						w:f32(k.Value.R)
						w:f32(k.Value.G)
						w:f32(k.Value.B)
						w:f32(0)
					end
				end
			end,
		},
		NumberRange = {
			id = 0x17, zero = NumberRange.new(0), norm = typed("NumberRange"),
			write = function(w, vals, n)
				for i = 1, n do
					w:f32(vals[i].Min)
					w:f32(vals[i].Max)
				end
			end,
		},
		Rect = {
			id = 0x18, zero = Rect.new(0, 0, 0, 0), norm = typed("Rect"),
			write = function(w, vals, n)
				local a, b, c, d = table.create(n), table.create(n), table.create(n), table.create(n)
				for i = 1, n do
					local v = vals[i]
					a[i], b[i], c[i], d[i] = v.Min.X, v.Min.Y, v.Max.X, v.Max.Y
				end
				w:floats(a, n)
				w:floats(b, n)
				w:floats(c, n)
				w:floats(d, n)
			end,
		},
		PhysicalProperties = {
			id = 0x19, zero = false, nilv = false, norm = typed("PhysicalProperties"),
			write = function(w, vals, n)
				for i = 1, n do
					local v = vals[i]
					if v then
						w:u8(3) -- custom, with AcousticAbsorption
						w:f32(v.Density)
						w:f32(v.Friction)
						w:f32(v.Elasticity)
						w:f32(v.FrictionWeight)
						w:f32(v.ElasticityWeight)
						local ok, aa = pcall(index, v, "AcousticAbsorption")
						w:f32(ok and type(aa) == "number" and aa or 1)
					else
						w:u8(0)
					end
				end
			end,
		},
		Color3uint8 = {
			id = 0x1A, zero = 0,
			norm = function(v)
				if typeof(v) == "Color3" then
					return byte8(v.R) * 65536 + byte8(v.G) * 256 + byte8(v.B)
				elseif type(v) == "number" then
					return math.floor(v) % 16777216
				end
				return nil
			end,
			write = function(w, vals, n)
				w:grow(3 * n)
				local b, o, wr = w.b, w.n, buffer.writeu8
				for i = 1, n do
					local v = vals[i]
					wr(b, o + i - 1, v // 65536)
					wr(b, o + n + i - 1, (v // 256) % 256)
					wr(b, o + 2 * n + i - 1, v % 256)
				end
				w.n += 3 * n
			end,
		},
		OptionalCoordinateFrame = {
			id = 0x1E, zero = false, nilv = false, norm = typed("CFrame"),
			write = function(w, vals, n)
				local cfs = table.create(n)
				for i = 1, n do
					cfs[i] = vals[i] or CFrame.identity
				end
				w:u8(0x10)
				writeCFrames(w, cfs, n)
				w:u8(0x02)
				for i = 1, n do
					w:u8(vals[i] and 1 or 0)
				end
			end,
		},
		Font = {
			id = 0x20, zero = Font.new("rbxasset://fonts/families/SourceSansPro.json"), norm = typed("Font"),
			write = function(w, vals, n)
				for i = 1, n do
					local v = vals[i]
					local okw, wt = pcall(index, v, "Weight")
					local oks, st = pcall(index, v, "Style")
					w:str(v.Family)
					w:u16(okw and wt and wt.Value or 400)
					w:u8(oks and st and st.Value or 0)
					w:str("") -- cached face id
				end
			end,
		},
		Content = {
			id = 0x22, zero = false, nilv = false,
			norm = function(v)
				local uri = contentUri(v)
				if uri == nil then
					return nil
				end
				return uri ~= "" and uri or false
			end,
			write = function(w, vals, n)
				local kinds, uris = table.create(n), {}
				for i = 1, n do
					if vals[i] then
						kinds[i] = 1 -- uri
						table.insert(uris, vals[i])
					else
						kinds[i] = 0 -- none
					end
				end
				w:ints(kinds, n)
				w:u32(#uris)
				for _, u in uris do
					w:str(u)
				end
				w:u32(0) -- objects
				w:u32(0) -- external objects
			end,
		},
	}
	local ENUM = {
		id = 0x12, zero = 0,
		norm = function(v)
			if typeof(v) == "EnumItem" then
				return v.Value
			elseif type(v) == "number" and v >= 0 then
				return math.floor(v)
			end
			return nil
		end,
		write = function(w, vals, n)
			w:planes(vals, n)
		end,
	}
	local REF = {
		id = 0x13, zero = -1, nilv = -1,
		norm = function(v, ctx)
			return ctx.refOf[v] or -1
		end,
		write = function(w, vals, n)
			w:refs(vals, n)
		end,
	}
	Binary.types = BT

	local function typeFor(P)
		if P.cat == "Enum" then
			return ENUM
		elseif P.cat == "Class" then
			return REF
		elseif P.name == "Tags" then
			return BINARY_STRING
		end
		return BT[P.type]
	end

	-- One PROP chunk body. Every instance of the class needs a value, so missing ones get the class default.
	-- Returns nil when no instance had a value (same as XML leaving the property out).
	local function encodeProp(id, P, col, n, cn, ctx)
		local T = typeFor(P)
		if not T then
			return nil
		end
		local vals = table.create(n)
		local present, filler = 0, nil
		local norm = T.norm
		for k = 1, n do
			local v = col[k]
			local nv
			if v == NILV then
				nv = T.nilv
			elseif v ~= nil then
				nv = norm(v, ctx)
			end
			if nv == nil then
				if filler == nil then
					local d = P.cat ~= "Class" and defaultValue(cn, P)
					if d and d[1] ~= nil then
						filler = norm(d[1], ctx)
					end
					if filler == nil then
						filler = T.zero
					end
				end
				nv = filler
			else
				present += 1
			end
			vals[k] = nv
		end
		if present == 0 then
			return nil
		end
		local w = newWriter(16 + #P.name + n * 4)
		w:u32(id)
		w:str(P.name)
		w:u8(T.id)
		T.write(w, vals, n, ctx)
		return w:tostring(), present
	end
	Binary.encodeProp = encodeProp

	local function chunk(name, data)
		local ulen = #data
		if Compression.compress and ulen > 64 then
			local t = os.clock()
			local c = Compression.compress(data)
			addTime("compress", t)
			if #c < ulen then
				return name .. pack("<I4I4I4", #c, ulen, 0) .. c
			end
		end
		return name .. pack("<I4I4I4", 0, ulen, 0) .. data
	end

	local function nodeClass(node)
		if type(node) == "table" then
			return node.ClassName
		end
		if Tree.classOverride[node] then
			return Tree.classOverride[node]
		end
		local cn = classOf(node)
		if cn and AS_FOLDER[cn] then
			return "Folder"
		end
		return cn or "Folder"
	end

	local function nodeValues(node, cn)
		if type(node) == "table" then
			local vals = { Name = node.Name }
			if node.Source then
				vals.Source = node.Source
			end
			if node.Props then
				for _, p in node.Props do
					vals[p[2]] = p[3]
				end
			end
			return vals
		end
		if classOf(node) ~= cn and not Tree.classOverride[node] then -- saved as a Folder (Player, PlayerGui, ...)
			return { Name = nameOf(node) }
		end
		return instanceValues(node, cn)
	end

	function Binary.write(roots, isModel, out)
		-- Depth-first order: each node's referent, and parents listed so sibling order survives
		local order, parents, refOf = {}, {}, {}
		local stackNodes, stackParents = {}, {}
		for i = #roots, 1, -1 do
			table.insert(stackNodes, roots[i])
			table.insert(stackParents, -1)
		end
		while #stackNodes > 0 do
			local node, p = table.remove(stackNodes), table.remove(stackParents)
			if refOf[node] == nil then
				local idx = #order
				order[idx + 1] = node
				parents[idx + 1] = p
				refOf[node] = idx
				local kids = Tree.children[node]
				if kids then
					for i = #kids, 1, -1 do
						table.insert(stackNodes, kids[i])
						table.insert(stackParents, idx)
					end
				end
			end
		end
		local count = #order

		local byName, classes = {}, {}
		for i, node in order do
			local cn = nodeClass(node)
			local c = byName[cn]
			if not c then
				c = { name = cn, nodes = {}, service = false }
				byName[cn] = c
				table.insert(classes, c)
			end
			table.insert(c.nodes, node)
			if not isModel and parents[i] == -1 then
				c.service = true
			end
		end
		table.sort(classes, function(a, b)
			return a.name < b.name
		end)

		local sstrList, sstrIndex = {}, {}
		local ctx = {
			refOf = refOf,
			sstr = function(s)
				local i = sstrIndex[s]
				if i == nil then
					i = #sstrList
					sstrList[i + 1] = s
					sstrIndex[s] = i
				end
				return i
			end,
		}

		local instChunks, propChunks = {}, {}
		local done, failedReads = 0, 0
		for ci, c in classes do
			local id, n = ci - 1, #c.nodes
			local w = newWriter(32 + #c.name + 5 * n)
			w:u32(id)
			w:str(c.name)
			w:u8(c.service and 1 or 0)
			w:u32(n)
			local refs = table.create(n)
			for k, node in c.nodes do
				refs[k] = refOf[node]
			end
			w:refs(refs, n)
			if c.service then
				for _, node in c.nodes do
					w:u8(parents[refOf[node] + 1] == -1 and 1 or 0)
				end
			end
			table.insert(instChunks, chunk("INST", w:tostring()))

			local props = API.props(c.name)
			local cols = table.create(#props)
			for j = 1, #props do
				cols[j] = table.create(n)
			end
			for k, node in c.nodes do
				local tRead = os.clock()
				local ok, vals = pcall(nodeValues, node, c.name)
				addTime("readProperties", tRead)
				if ok then
					for j, P in props do
						cols[j][k] = vals[P.name]
					end
				else
					failedReads += 1
					if failedReads <= 5 then
						warnf("could not read " .. c.name .. " " .. nameOf(node) .. ": " .. tostring(vals))
					end
				end
				done += 1
				WriteStats.instances += 1
				if done % 500 == 0 then
					progress("writing", done, count)
				end
				maybeYield()
			end
			for j, P in props do
				local tEnc = os.clock()
				local ok, data, present = pcall(encodeProp, id, P, cols[j], n, c.name, ctx)
				addTime("encode", tEnc)
				if ok and data then
					table.insert(propChunks, chunk("PROP", data))
					WriteStats.props += present
				elseif not ok then
					warnf(("%s.%s left out: %s"):format(c.name, P.name, tostring(data)))
				end
				cols[j] = nil
				maybeYield()
			end
		end

		Status.set("writing binary chunks")
		out("<roblox!\137\255\13\10\26\10" .. pack("<I2i4i4i4i4", 0, #classes, count, 0, 0))
		local meta = newWriter(64)
		meta:u32(1)
		meta:str("ExplicitAutoJoints")
		meta:str("true")
		out(chunk("META", meta:tostring()))
		if #sstrList > 0 then
			local w = newWriter(64)
			w:u32(0)
			w:u32(#sstrList)
			local noHash = string.rep(string.char(0), 16) -- Roblox writes zero hashes too
			for _, s in sstrList do
				w:bytes(noHash)
				w:str(s)
			end
			out(chunk("SSTR", w:tostring()))
		end
		for _, ch in instChunks do
			out(ch)
		end
		for _, ch in propChunks do
			out(ch)
		end
		local w = newWriter(16 + 8 * count)
		w:u8(0)
		w:u32(count)
		local kids = table.create(count)
		for i = 1, count do
			kids[i] = i - 1
		end
		w:refs(kids, count)
		w:refs(parents, count)
		out(chunk("PRNT", w:tostring()))
		out("END" .. string.char(0) .. pack("<I4I4I4", 0, 9, 0) .. "</roblox>")
		return count, #classes
	end
end

----------------------------------------------------------------------
-- Animation recovery
----------------------------------------------------------------------
local function recoverAnimations()
	local stats = { candidates = #Tree.animOrder, recovered = 0, failed = 0, skipped = 0 }
	local recovered = {}
	if not Options.RecoverAnimations or Options.ScriptsOnly or #Tree.animOrder == 0 then
		return stats, recovered
	end
	local ok, provider = pcall(game.GetService, game, "KeyframeSequenceProvider")
	if not ok or not provider then
		return stats, recovered
	end
	local started = os.clock()
	local limit = math.min(#Tree.animOrder, Options.MaxAnimations)
	stats.skipped = #Tree.animOrder - limit
	for i = 1, limit do
		if os.clock() - started > Options.AnimBudgetSeconds then
			stats.skipped += limit - i + 1
			break
		end
		local id = Tree.animOrder[i]
		local okK, seq = pcall(provider.GetKeyframeSequenceAsync, provider, id)
		if okK and typeof(seq) == "Instance" then
			seq.Name = "KFS_" .. (id:match("%d+") or tostring(i))
			OWN[seq] = nil
			table.insert(recovered, seq)
			stats.recovered += 1
		else
			stats.failed += 1
		end
		if i % 10 == 0 then
			progress("animations", i, limit)
		end
	end
	return stats, recovered
end

----------------------------------------------------------------------
-- Main
----------------------------------------------------------------------
local function sanitize(s)
	s = tostring(s):gsub("[^%w%-_ %(%)%[%]]", ""):gsub("%s+", " ")
	s = s:sub(1, 80)
	return s ~= "" and s or "place"
end

local function placeName()
	local ok, info = pcall(function()
		return game:GetService("MarketplaceService"):GetProductInfo(game.PlaceId)
	end)
	if ok and type(info) == "table" and info.Name then
		return info.Name
	end
	return "place"
end

local README = [[
--[==[
SleepySaves - things Sleepy Saves found that don't belong anywhere in a normal place:

  PlayerGui / PlayerScripts / Backpack / StarterGear   your client's copies at save time
  NilInstances                                        instances parented to nil (removed or not yet parented), including
                                                      scripts the game required or ran and then hid or destroyed
  StreamedOut                                         instances that streamed out and had no saved parent
  Extra                                               whatever was passed in Options.ExtraInstances
  Animations                                          KeyframeSequences recovered from AnimationIds
  TerrainVoxels                                       terrain data + Rebuild module (only when SmoothGrid was unreadable)
  Services                                            children of services that aren't normal place services

Limits that no client-side tool can get around:
  - ServerScriptService, ServerStorage and server Script source never reach the client.
  - Private meshes, images, sounds and animations load only for accounts that can access them.

Tips for opening the save in Studio:
  - If you saved as XML (.rbxlx), File > Save As... a .rbxl: binary loads faster.
  - Characters don't spawn: move StarterPlayer scripts somewhere else and set Players.CharacterAutoLoads = true.
  - Chat errors: clear TextChatService/Chat children.
  - Mesh/union collisions off: set CollisionFidelity = Default on TriangleMeshParts (command bar loop).
  - Camera stuck: workspace.CurrentCamera:Destroy().

Run info:
__INFO__
]==]
]]

-- Unions keep their shape in hidden properties (or an asset). When none of them could be read, the union loads
-- invisible in Studio; UnreadableUnions = "part" saves it as a Part of the same size and colour instead.
local UNION_GEOMETRY = { "AssetId", "ChildData", "ChildData2", "MeshData", "MeshData2", "SolidMeshHolder" }
local function unionReadable(inst)
	local oracle = Oracle.values[inst]
	for _, name in UNION_GEOMETRY do
		local v = oracle and oracle[name]
		if v == nil and X.gethiddenproperty and not hiddenBroken then
			local ok, hv = pcall(X.gethiddenproperty, inst, name)
			v = ok and hv or nil
		end
		if v == nil then
			local ok, nv = pcall(index, inst, name)
			v = ok and nv or nil
		end
		if type(v) == "string" and #v > 0 and v ~= "rbxassetid://0" then
			return true
		end
	end
	return false
end
local function checkUnions()
	local unreadable, examples = 0, {}
	for node in Tree.ref do
		if type(node) ~= "table" and (isA(node, "UnionOperation") or isA(node, "IntersectOperation")) then
			if Options.TreatUnionsAsParts then
				Tree.classOverride[node] = "Part"
			elseif not unionReadable(node) then
				unreadable += 1
				if #examples < 10 then
					table.insert(examples, fullName(node))
				end
				if Options.UnreadableUnions == "part" then
					Tree.classOverride[node] = "Part"
				end
			end
		end
		maybeYield()
	end
	return unreadable, examples
end

-- KillAllScripts: disabling a running LocalScript (or client Script) stops it, its threads and its connections,
-- including code it required. The file still gets each script's own Disabled value.
local function stopGameScripts()
	local list, seen = {}, {}
	local hui = X.gethui and select(2, pcall(X.gethui)) or nil
	local own = FENV.script
	local function add(s)
		if typeof(s) == "Instance" and not seen[s] and not OWN[s] and s ~= own then
			if typeof(hui) == "Instance" then
				local okD, inHui = pcall(s.IsDescendantOf, s, hui)
				if okD and inHui then
					return
				end
			end
			seen[s] = true
			table.insert(list, s)
		end
	end
	if X.getrunningscripts then
		local ok, t = pcall(X.getrunningscripts)
		if ok and type(t) == "table" then
			for _, s in t do
				add(s)
			end
		end
	end
	for _, svc in game:GetChildren() do
		local cn = classOf(svc)
		if cn ~= "CoreGui" and cn ~= "CorePackages" then
			local ok, all = pcall(svc.GetDescendants, svc)
			if ok then
				for _, d in all do
					if isA(d, "LocalScript") then
						add(d)
					elseif classOf(d) == "Script" then
						local okR, rc = pcall(index, d, "RunContext")
						if okR and rc == Enum.RunContext.Client then
							add(d)
						end
					end
				end
			end
		end
	end
	local stopped = 0
	for _, s in list do
		local cn = classOf(s)
		if cn == "LocalScript" or cn == "Script" then
			local okD, disabled = pcall(index, s, "Disabled")
			if okD and disabled == false then
				Tree.override[s] = { Disabled = false }
				if pcall(function()
					s.Disabled = true
				end) then
					stopped += 1
				end
			end
		end
	end
	-- Threads can outlive that: a module's loop, or a thread whose script the game destroyed. With getallthreads and
	-- getscriptfromthread, every suspended thread of a game script is closed too. Executor threads (isexecutorthread,
	-- or no script) and Roblox's own (CoreGui, CorePackages) are left alone, and so is this one.
	local closed = 0
	if X.getallthreads and X.getscriptfromthread then
		local ok, threads = pcall(X.getallthreads)
		if ok and type(threads) == "table" then
			local current = coroutine.running()
			local core = {}
			for _, name in { "CoreGui", "CorePackages" } do
				local okC, svc = pcall(game.FindService, game, name)
				if not (okC and svc) then
					okC, svc = pcall(game.FindFirstChildOfClass, game, name)
				end
				if okC and svc then
					table.insert(core, svc)
				end
			end
			local function gameScript(sc)
				if typeof(sc) ~= "Instance" or OWN[sc] or sc == own or not isA(sc, "LuaSourceContainer") then
					return false
				end
				local cn = classOf(sc)
				if cn == "CoreScript" then
					return false
				end
				for _, c in core do
					local okD, inside = pcall(sc.IsDescendantOf, sc, c)
					if okD and inside then
						return false
					end
				end
				if typeof(hui) == "Instance" then
					local okD, inside = pcall(sc.IsDescendantOf, sc, hui)
					if okD and inside then
						return false
					end
				end
				return true
			end
			for _, th in threads do
				if type(th) == "thread" and th ~= current and coroutine.status(th) == "suspended" then
					local isExec = X.isexecutorthread and select(2, pcall(X.isexecutorthread, th))
					if isExec ~= true then
						local okS, sc = pcall(X.getscriptfromthread, th)
						if okS and gameScript(sc) and pcall(coroutine.close, th) then
							closed += 1
						end
					end
				end
			end
		end
	end
	return stopped, closed
end

-- What the previous save of this place was doing when it stopped. If it never finished, the game probably
-- crashed: the next save says where, and leaves out the executor function that most likely did it (unless the
-- option was set by hand).
local LastRun = { enabled = false, record = nil }
local function lastRunPath()
	return inFolder("last-run.json")
end
function LastRun.write()
	if LastRun.enabled then
		local ok, text = pcall(HttpService.JSONEncode, HttpService, LastRun.record)
		if ok then
			pcall(X.writefile, lastRunPath(), text)
		end
	end
end
function LastRun.start()
	LastRun.enabled = X.writefile ~= nil and X.readfile ~= nil and not ENV.capture
	if not LastRun.enabled then
		return nil
	end
	ensureFolder(outFolder())
	local prev
	local text = safeReadFile(lastRunPath())
	if text then
		local ok, t = pcall(HttpService.JSONDecode, HttpService, text)
		if ok and type(t) == "table" and t.placeId == game.PlaceId and t.finished == false then
			prev = t
		end
	end
	local adapted = {}
	if prev then
		local crashes = (tonumber(prev.crashes) or 0) + 1
		warnf(("the last save of this place stopped during %s (%s)%s"):format(tostring(prev.phase),
			tostring(prev.detail or "no detail"), crashes > 1 and (", " .. crashes .. " times in a row") or ""))
		local phaseName = prev.phase
		if (phaseName == "write" or phaseName == "terrain") and not explicitOptions.UseGetHiddenProperty
			and X.gethiddenproperty then
			Options.UseGetHiddenProperty = false
			table.insert(adapted, "UseGetHiddenProperty = false")
		end
		if phaseName == "write" and crashes > 1 and not explicitOptions.UseGetProperties and X.getproperties then
			Options.UseGetProperties = false
			table.insert(adapted, "UseGetProperties = false")
		end
		if phaseName == "hiddenProperties" and not explicitOptions.UseSerializationService then
			Options.UseSerializationService = false
			table.insert(adapted, "UseSerializationService = false")
		end
		if phaseName == "streaming" and not explicitOptions.ForceStreaming then
			Options.ForceStreaming = false
			table.insert(adapted, "ForceStreaming = false")
		end
		if #adapted > 0 then
			warnf("so this save runs with " .. table.concat(adapted, ", ") .. " (set the option yourself to override)")
		elseif phaseName == "scripts" then
			warnf("the script that was being decompiled is skipped this time (crash guard)")
		end
		LastRun.record = { placeId = game.PlaceId, phase = "startup", finished = false, crashes = crashes, adapted = adapted }
	else
		LastRun.record = { placeId = game.PlaceId, phase = "startup", finished = false, crashes = 0, adapted = adapted }
	end
	LastRun.write()
	return prev
end
function LastRun.enter(phaseName, detail)
	if LastRun.record then
		LastRun.record.phase = phaseName
		LastRun.record.detail = detail
		LastRun.write()
	end
end
function LastRun.finish()
	if LastRun.record then
		LastRun.record.finished = true
		LastRun.record.crashes = 0
		LastRun.write()
	end
end

local function run()
	local t0 = os.clock()
	table.clear(Timings)
	local phaseStart = t0
	local function phase(name) -- time since the last phase() goes to `name`
		phaseStart = addTime(name, phaseStart)
	end
	local waitStart = os.clock()
	while not game:IsLoaded() and not Options.SkipLoadWait and os.clock() - waitStart < 30 do
		task.wait(0.1)
	end
	phase("waitForGame")
	Status.init()
	log((NAME .. " %s | executor: %s | decompile=%s bytecode=%s hidden=%s getproperties=%s nil=%s appendfile=%s compression=%s format=%s"):format(
		VERSION, EXECUTOR, tostring(X.decompile ~= nil), tostring(X.getscriptbytecode ~= nil),
		tostring(X.gethiddenproperty ~= nil), tostring(X.getproperties ~= nil),
		tostring(X.getnilinstances ~= nil or X.getinstances ~= nil), tostring(X.appendfile ~= nil),
		Compression.name, tostring(Options.Format)))

	assert(X.writefile or ENV.capture or Options.DataCallback, "this executor has no writefile")
	local previousRun = LastRun.start()
	if Options.SafeMode then
		Options.KillAllScripts = if explicitOptions.KillAllScripts then Options.KillAllScripts else true
		Options.BoostFPS = if explicitOptions.BoostFPS then Options.BoostFPS else true
	end
	if Options.BoostFPS then
		local okR, rs = pcall(game.GetService, game, "RunService")
		-- indexed inside the pcall: a missing member errors on index, which would stop the whole save
		if okR and pcall(function()
			rs:Set3dRenderingEnabled(false)
		end) then
			Status.renderingOff = rs
		end
	end
	if #unknownOptions > 0 then
		warnf("unknown option(s), ignored: " .. table.concat(unknownOptions, ", ") .. " (the list is in docs/OPTIONS.md)")
	end
	if #ussiNotes > 0 then
		log("UniversalSynSaveInstance options: " .. table.concat(ussiNotes, "; "))
	end

	Web.init()
	if Web.mode then
		log(("Web decompiler: %s (%s)%s"):format(Web.name, Web.mode,
			X.getscriptbytecode and "" or ", but there is no getscriptbytecode, so nothing can be sent"))
	end

	-- gethiddenproperty sanity check: some executors crash or return junk
	if X.gethiddenproperty and not Options.UseGetHiddenProperty then
		hiddenBroken = true
		log("gethiddenproperty turned off (UseGetHiddenProperty = false)")
	elseif X.gethiddenproperty then
		local ok, v = pcall(X.gethiddenproperty, workspace, "StreamingEnabled")
		if not ok or type(v) ~= "boolean" then
			hiddenBroken = true
			warnf("gethiddenproperty looks broken here, using fallbacks instead")
		end
	end
	-- getproperties check: other executors have a function with this name that returns another shape (a list of
	-- names, or every value as a string). Only a name-to-value table with real values is used.
	if X.getproperties and Options.UseGetProperties then
		local good = false
		local okP, probe = pcall(Instance.new, "Part")
		if okP then
			probe.Name = "SleepySaves_probe"
			probe.Anchored = true
			probe.Size = Vector3.new(3, 5, 7)
			local ok, t = pcall(X.getproperties, probe)
			good = ok and type(t) == "table" and t[1] == nil and (t.Name == nil or t.Name == "SleepySaves_probe")
				and (t.Anchored == nil or t.Anchored == true) and (t.Size == nil or t.Size == probe.Size)
			probe:Destroy()
		end
		if not good then
			X.getproperties = nil
			warnf("getproperties returns something Sleepy Saves doesn't understand on this executor, so it isn't used")
		end
	end
	-- gethiddenproperties (Volt and others): every hidden property of an instance in one call. Same kind of check,
	-- and each value it gives must have the type gethiddenproperty gives for that property.
	if X.gethiddenproperties and not Options.UseGetHiddenProperty then
		X.gethiddenproperties = nil
	elseif X.gethiddenproperties then
		local good = false
		local okP, probe = pcall(Instance.new, "Part")
		if okP then
			local ok, t = pcall(X.gethiddenproperties, probe)
			good = ok and type(t) == "table" and t[1] == nil
			if good and X.gethiddenproperty and not hiddenBroken then
				local checked = 0
				for k, v in t do
					if type(k) ~= "string" then
						good = false
						break
					end
					local okH, hv = pcall(X.gethiddenproperty, probe, k)
					if okH and hv ~= nil and v ~= nil and typeof(hv) ~= typeof(v) then
						good = false
						break
					end
					checked += 1
					if checked >= 12 then
						break
					end
				end
			end
			probe:Destroy()
		end
		if not good then
			X.gethiddenproperties = nil
			warnf("gethiddenproperties returns something Sleepy Saves doesn't understand on this executor, so it isn't used")
		end
	end
	-- UGCValidationService:GetPropertyValue reads hidden properties without any executor function. USSI uses it on
	-- executors whose gethiddenproperty is missing. "auto" does the same; true uses it after the other sources.
	do
		local mode = Options.UseUGCValidation
		local noHidden = not X.gethiddenproperty or hiddenBroken
		if mode == true or (mode == "auto" and noHidden) then
			local okS, svc = pcall(game.GetService, game, "UGCValidationService")
			local okP, probe = pcall(Instance.new, "Part")
			if okS and svc and okP then
				probe.Name = "SleepySaves_probe"
				local ok, v = pcall(function()
					return svc:GetPropertyValue(probe, "Name")
				end)
				probe:Destroy()
				if ok and (v == nil or v == "SleepySaves_probe") then
					UGC.read = function(inst, name)
						return svc:GetPropertyValue(inst, name)
					end
					log("Hidden properties: UGCValidationService is used as a source" .. (noHidden and " (no working gethiddenproperty)" or ""))
				end
			end
		end
	end

	Status.set("loading API dump")
	phase("startup")
	API.load()
	log("API source: " .. API.source)
	phase("apiDump")

	Oracle.init()
	log("SerializationService hidden-property reader: " .. (Oracle.available and "available" or "unavailable"))
	phase("startup")

	local isModel = Options.Mode == "objects"
	local streamSummary
	if not isModel and Options.ForceStreaming then
		LastRun.enter("streaming")
		local ok, res = pcall(streamWholeMap)
		streamSummary = ok and res or nil
		if not ok then
			warnf("streaming errored: " .. tostring(res))
		end
	end
	stopGhostCapture()
	phase("streaming")
	if Options.KillAllScripts then
		local stopped, closed = stopGameScripts()
		log(("KillAllScripts: stopped %d game scripts and closed %d of their threads (the file keeps their own Disabled values)")
			:format(stopped, closed))
	end

	-- Build roots
	local roots = {}
	local saved = {} -- SleepySaves children
	local lp = Players.LocalPlayer
	if Options.SafeMode and not isModel and lp then
		-- Disconnecting freezes the world as it is: nothing streams out, and server-side checks can't react
		log("SafeMode: leaving the server; everything already loaded stays in memory")
		pcall(lp.Kick, lp, "Sleepy Saves SafeMode: saving the game. Keep this window open until the save says done.")
		task.wait(1)
	end
	if isModel then
		for _, o in Options.Objects or {} do
			table.insert(roots, o)
		end
	else
		local present = {}
		local function ignoredService(svc, cn)
			for _, e in Options.IgnoreList do
				if e == svc or e == cn then
					return true
				end
			end
			return false
		end
		for _, svc in game:GetChildren() do
			local cn = classOf(svc)
			if cn and not SERVICE_SKIP[cn] and not OWN[svc] and not (not PLACE_SERVICE_SET[cn] and ignoredService(svc, cn)) then
				if PLACE_SERVICE_SET[cn] then
					present[cn] = svc
				elseif Options.SaveUnknownServices then
					local kids = {}
					for _, k in liveChildren(svc) do
						if not skipInstance(k) then
							table.insert(kids, k)
						end
					end
					if #kids > 0 then
						table.insert(saved, virtual("Folder", "Service_" .. cn, kids))
					end
				end
			end
		end
		for _, cn in PLACE_SERVICES do
			-- a service in IgnoreList is left out whole (SleepySaves still gets a ServerStorage of its own)
			if present[cn] and not ignoredService(present[cn], cn) then
				table.insert(roots, present[cn])
			end
		end

		if lp and Options.SaveLocalPlayer then
			local starterPlayer = present.StarterPlayer
			local starterOf = {
				PlayerScripts = starterPlayer and starterPlayer:FindFirstChildOfClass("StarterPlayerScripts"),
				PlayerGui = present.StarterGui,
			}
			-- Only into containers that are in the file (a service in IgnoreList isn't)
			local inFile = {}
			for _, r in roots do
				inFile[r] = true
			end
			local skipped, moved = 0, 0
			for _, name in { "PlayerGui", "PlayerScripts", "Backpack", "StarterGear" } do
				local c = lp:FindFirstChildOfClass(name) or lp:FindFirstChild(name)
				if c then
					local defaults = Options.SkipRobloxDefaults and ROBLOX_DEFAULTS[name]
					local starter = starterOf[name]
					local toStarter = Options.LocalPlayerToStarter and starter
						and (inFile[starter] or (starterPlayer and inFile[starterPlayer]))
					local have = {}
					if toStarter then
						for _, k in liveChildren(starter) do
							have[tostring(classOf(k)) .. ":" .. nameOf(k)] = true -- class names have no colon
						end
					end
					local kids = {}
					for _, k in liveChildren(c) do
						local kn = nameOf(k)
						if defaults and defaults[kn] and not (starter and starter:FindFirstChild(kn)) then
							skipped += 1
						elseif not skipInstance(k) then
							if toStarter and not have[tostring(classOf(k)) .. ":" .. kn] then
								-- the game made this at runtime: the starter container is where Studio shows it
								Tree.extra[starter] = Tree.extra[starter] or {}
								table.insert(Tree.extra[starter], k)
								moved += 1
							else
								table.insert(kids, k) -- a live copy of something the starter container has
							end
						end
					end
					table.insert(saved, virtual("Folder", name, kids))
				end
			end
			if skipped > 0 then
				log(("Left out %d Roblox default player scripts/GUIs (SkipRobloxDefaults)"):format(skipped))
			end
			if moved > 0 then
				log(("Put %d things from your PlayerGui and PlayerScripts into StarterGui and StarterPlayerScripts, where Studio shows them (LocalPlayerToStarter)")
					:format(moved))
			end
		end

		-- Other players' tools are often the only copy of the game's weapons on the client
		if Options.SaveOtherPlayers then
			local CONTAINERS = { Backpack = true, StarterGear = true, PlayerGui = true, PlayerScripts = true }
			local folders = {}
			local okP, plrs = pcall(Players.GetPlayers, Players)
			for _, plr in okP and plrs or {} do
				if plr ~= lp then
					local kids = {}
					for _, k in liveChildren(plr) do
						if CONTAINERS[classOf(k)] then
							local inner = {}
							for _, i in liveChildren(k) do
								if not skipInstance(i) then
									table.insert(inner, i)
								end
							end
							if #inner > 0 then
								table.insert(kids, virtual("Folder", nameOf(k), inner))
							end
						elseif not skipInstance(k) then
							table.insert(kids, k)
						end
					end
					if #kids > 0 then
						table.insert(folders, virtual("Folder", nameOf(plr), kids))
					end
				end
			end
			if #folders > 0 then
				table.insert(saved, virtual("Folder", "OtherPlayers", folders))
				log(("Saved what %d other players carry (Backpack tools, leaderstats, ...) under SleepySaves.OtherPlayers"):format(#folders))
			end
		end

		-- Ghosts (streamed out)
		local orphans = {}
		local placed = placeGhosts(orphans)
		if placed > 0 then
			log(("Kept %d streamed-out instances"):format(placed))
		end
		if #orphans > 0 then
			table.insert(saved, virtual("Folder", "StreamedOut", orphans))
		end

		-- Nil instances
		local getNil = X.getnilinstances
		if not getNil and X.getinstances then
			getNil = function()
				local t = {}
				for _, i in X.getinstances() do
					if typeof(i) == "Instance" then
						local okP, p = pcall(index, i, "Parent")
						if okP and p == nil then
							table.insert(t, i)
						end
					end
				end
				return t
			end
		end
		local scriptLists = {}
		for _, f in { X.getloadedmodules, X.getrunningscripts, X.getscripts, X.getmodules } do
			if f then
				table.insert(scriptLists, f)
			end
		end
		if Options.NilInstances and (getNil or #scriptLists > 0) then
			local list, inList = {}, {}
			-- the executor's own UI container is often parented to nil: never save it as game content
			local hui = X.gethui and select(2, pcall(X.gethui)) or nil
			if typeof(hui) == "Instance" then
				inList[hui] = true
			end
			local function addNil(inst)
				if #list >= Options.MaxNilInstances or inList[inst] then
					return false
				end
				if typeof(inst) == "Instance" and inst ~= game and not OWN[inst] and not Ghosts.parentOf[inst] then
					local cn = classOf(inst)
					local tags = cn and API.classTags(cn) or {}
					if cn and not tags.Service and cn ~= "DataModel" and not skipInstance(inst) then
						inList[inst] = true
						local node = inst
						for _, w in NIL_WRAPPERS do
							if isA(inst, w[1]) then
								node = virtual(w[2], "SleepySaves_Wrap_" .. nameOf(inst), { inst })
								break
							end
						end
						table.insert(list, node)
						return true
					end
				end
				return false
			end
			if getNil then
				local ok, nils = pcall(getNil)
				if ok and type(nils) == "table" then
					for _, inst in nils do
						addNil(inst)
					end
				end
			end
			-- Scripts the game hid from the tree: required or started, then parented to nil or destroyed. Some
			-- executors' getnilinstances misses these; the loaded-module/running-script lists still hold them.
			local hidden = 0
			for _, f in scriptLists do
				local okS, scripts = false, nil
				if f then
					okS, scripts = pcall(f)
				end
				if okS and type(scripts) == "table" then
					for _, s in scripts do
						if typeof(s) == "Instance" then
							local root, depth = s, 0
							while depth < 256 do
								local okP, p = pcall(index, root, "Parent")
								if not okP or p == nil then
									break
								end
								root, depth = p, depth + 1
							end
							if root ~= game and addNil(root) then
								hidden += 1
							end
						end
					end
				end
			end
			if #list > 0 then
				table.insert(saved, virtual("Folder", "NilInstances", list))
			end
			log(("Nil instances: %d (%d found only through loaded/running script lists)"):format(#list, hidden))
		end

		if type(Options.ExtraInstances) == "table" then
			local extra = {}
			for _, inst in Options.ExtraInstances do
				if typeof(inst) == "Instance" and inst ~= game then
					table.insert(extra, inst)
				end
			end
			if #extra > 0 then
				table.insert(saved, virtual("Folder", "Extra", extra))
			end
		end
	end

	-- First walk (needs to happen before animation recovery so AnimationIds are known)
	Status.set("collecting instances")
	local savedFolder
	if not isModel then
		savedFolder = virtual("Folder", "SleepySaves", saved)
		local ss = nil
		for _, r in roots do
			if classOf(r) == "ServerStorage" then
				ss = r
			end
		end
		if ss then
			Tree.extra[ss] = { savedFolder }
		else
			table.insert(roots, virtual("ServerStorage", "ServerStorage", { savedFolder }))
		end
	end
	collect(roots)
	if Options.ScriptsOnly then
		local kept, total = pruneToScripts(roots, { savedFolder })
		log(("ScriptsOnly: kept %d of %d instances (scripts and the instances on the way to them)"):format(kept, total))
	end
	phase("collect")

	-- Animations (added to SleepySaves, then walked)
	local animStats, recovered = recoverAnimations()
	if #recovered > 0 and savedFolder then
		local folder = virtual("Folder", "Animations", recovered)
		table.insert(saved, folder)
		Tree.children[savedFolder] = Tree.children[savedFolder] or {}
		table.insert(Tree.children[savedFolder], folder)
		collect({ folder })
	end
	log(("Animations: %d candidates, %d recovered, %d failed"):format(animStats.candidates, animStats.recovered, animStats.failed))
	phase("animations")

	-- Hidden properties through the engine serializer
	if Oracle.available then
		Status.set("reading hidden properties (SerializationService)")
		LastRun.enter("hiddenProperties")
		local targets = {}
		local wanted = {} -- ClassName -> is it one of OracleClasses (or a subclass)
		for node in Tree.ref do
			if type(node) ~= "table" then
				local cn = classOf(node)
				local w = cn and wanted[cn]
				if cn and w == nil then
					w = false
					for _, oc in Options.OracleClasses do
						if isA(node, oc) then
							w = true
							break
						end
					end
					wanted[cn] = w
				end
				if w then
					table.insert(targets, node)
				end
			end
		end
		Oracle.fetch(targets)
		log(("SerializationService: %d instances read, %d failed"):format(Oracle.stats.instances, Oracle.stats.failed))
	end
	local unreadableUnions, unionExamples = checkUnions()
	Tree.unreadableUnions = unreadableUnions
	if unreadableUnions > 0 then
		warnf(("%d unions had no readable geometry and will be invisible in Studio%s: %s%s"):format(unreadableUnions,
			Options.UnreadableUnions == "part" and " (saved as Parts instead)" or " (UnreadableUnions = \"part\" saves them as Parts)",
			table.concat(unionExamples, ", "), unreadableUnions > #unionExamples and ", ..." or ""))
	end
	phase("hiddenProperties")

	-- Terrain
	LastRun.enter("terrain")
	local terrain = workspace:FindFirstChildOfClass("Terrain")
	if terrain and Tree.ref[terrain] then
		local cells = 0
		pcall(function()
			cells = terrain:CountCells()
		end)
		local sg
		local P = { name = "SmoothGrid", type = "BinaryString", cat = "DataType", notScriptable = true, stats = { ok = 0, fails = 0 } }
		local ok, v = readProp(terrain, P, nil, Oracle.values[terrain])
		if ok and type(v) == "string" and #v > 2 then
			sg = v
		end
		if sg then
			Terrain.plan = "smoothgrid"
			Terrain.smoothGrid = sg
		elseif cells > 0 and Options.TerrainVoxelFallback and savedFolder then
			Status.set("dumping terrain voxels")
			local minV, maxV
			if Options.TerrainBounds then
				minV, maxV = Options.TerrainBounds.Min, Options.TerrainBounds.Max
			else
				local a, b = loadedPartBounds()
				local pad = Vector3.one * Options.TerrainScanPadding
				minV = (a or Vector3.new(-1024, -256, -1024)) - pad
				maxV = (b or Vector3.new(1024, 256, 1024)) + pad
			end
			local records, matNames, complete = terrainVoxelDump(terrain, minV, maxV)
			if #records > 0 then
				local data = base64(pack("<I4", #records) .. table.concat(records))
				local colors = {}
				for _, item in Enum.Material:GetEnumItems() do
					local okC, c = pcall(terrain.GetMaterialColor, terrain, item)
					if okC then
						table.insert(colors, string.format("[%q] = {%d, %d, %d}", item.Name, math.floor(c.R * 255 + 0.5), math.floor(c.G * 255 + 0.5), math.floor(c.B * 255 + 0.5)))
					end
				end
				local modules = {}
				local CHUNK = 900000
				local nParts = 0
				for i = 1, #data, CHUNK do
					nParts += 1
					table.insert(modules, virtual("ModuleScript", "Data" .. nParts, nil, nil, 'return "' .. data:sub(i, i + CHUNK - 1) .. '"'))
				end
				local loader = TERRAIN_LOADER:gsub("__MATERIALS__", function()
					return luaList(matNames)
				end):gsub("__COLORS__", function()
					return "{" .. table.concat(colors, ", ") .. "}"
				end):gsub("__PARTS__", tostring(nParts))
				table.insert(modules, 1, virtual("ModuleScript", "Rebuild", nil, nil, loader))
				local folder = virtual("Folder", "TerrainVoxels", modules)
				Tree.children[savedFolder] = Tree.children[savedFolder] or {}
				table.insert(Tree.children[savedFolder], folder)
				collect({ folder })
				Terrain.plan = complete and "voxels" or "voxels (partial)"
			end
		end
		log(("Terrain: %d cells, saved as %s"):format(cells, Terrain.plan))
	end
	phase("terrain")

	-- README
	local info = {
		tool = NAME, version = VERSION, executor = EXECUTOR, placeId = game.PlaceId, placeVersion = game.PlaceVersion,
		apiSource = API.source, serializationService = Oracle.available, terrain = Terrain.plan,
		streaming = streamSummary, streamedOutKept = Ghosts.count,
		unreadableUnions = Tree.unreadableUnions, movedUpByMaxDepth = Tree.flattened,
		previousCrash = previousRun and { phase = previousRun.phase, detail = previousRun.detail,
			adapted = LastRun.record and LastRun.record.adapted } or nil,
	}
	if savedFolder and Options.ReadMe then
		local readme = virtual("ModuleScript", "README", nil, nil, (README:gsub("__INFO__", function()
			return HttpService:JSONEncode(info)
		end)))
		Tree.children[savedFolder] = Tree.children[savedFolder] or {}
		table.insert(Tree.children[savedFolder], 1, readme)
		collect({ readme })
	end

	-- Scripts: decompile everything up front (progress on screen, cache on disk)
	LastRun.enter("scripts")
	Guard.load()
	if #Guard.newlyCrashed > 0 then
		warnf(("the last save crashed while decompiling %s; skipping %s from now on (RetryCrashedScripts = true retries)")
			:format(table.concat(Guard.newlyCrashed, ", "), #Guard.newlyCrashed == 1 and "it" or "them"))
	end
	Scripts.loadDisk()
	do
		local nodes = {}
		for node in Tree.ref do
			table.insert(nodes, node)
		end
		Scripts.prefetch(nodes)
	end
	Scripts.saveDisk()
	Guard.finish()
	if Scripts.stats.fromAssets > 0 then
		log(("Scripts: %d got their original source from %d published assets"):format(Scripts.stats.fromAssets,
			AssetSources.loads))
	end
	if Scripts.stats.versionProblems >= 3 then
		warnf(("%d scripts failed because the executor's decompiler doesn't support this game's bytecode version.%s")
			:format(Scripts.stats.versionProblems, Web.mode and "" or " WebDecompile = true sends those to luacid.dev"))
	end
	phase("scripts")

	-- Output file
	local stamp = os.date("%Y-%m-%d %H-%M-%S")
	local base = Options.FileName or (sanitize(placeName()) .. " [" .. game.PlaceId .. "] " .. stamp)
	ensureFolder(outFolder())
	local EXT = { binary = { ".rbxl", ".rbxm" }, xml = { ".rbxlx", ".rbxmx" } }
	local format = if string.lower(tostring(Options.Format)) == "xml" then "xml" else "binary"
	local captured
	-- How the file reaches the disk. "stream": appendfile while writing (the default when it exists);
	-- "single": built in memory, one writefile; "pieces": built in memory, then 1 MB appendfile pieces.
	local function writeOut(fmt, how, piece)
		how = how or (if X.appendfile then "stream" else "single")
		LastRun.enter("write", fmt)
		local PIECE = piece or 1048576
		table.clear(Out.parts)
		Out.n, Out.bytes, Out.total, Out.started = 0, 0, 0, false
		Out.memory = if ENV.capture or Options.DataCallback or how ~= "stream" or (Options.CopyToClipboard and X.setrbxclipboard)
			then {}
			else nil
		Out.path = inFolder(base .. EXT[fmt][isModel and 2 or 1])
		Out.how = if Out.memory then how else "stream"
		WriteStats.instances, WriteStats.props = 0, 0
		Status.set("writing " .. fmt)
		if fmt == "binary" then
			Binary.write(roots, isModel, emit)
		else
			table.clear(SharedStrings.order)
			table.clear(SharedStrings.map)
			writeXml(roots, isModel)
		end
		flush()
		captured = nil
		if Out.memory then
			captured = table.concat(Out.memory)
			Out.memory = nil
			if ENV.capture then
				ENV.capture(captured, fmt)
			elseif Options.DataCallback then
				local okC, errC = pcall(Options.DataCallback, captured, fmt)
				if not okC then
					warnf("DataCallback errored: " .. tostring(errC))
				end
			elseif how == "pieces" and X.appendfile then
				X.writefile(Out.path, string.sub(captured, 1, PIECE))
				for i = PIECE + 1, #captured, PIECE do
					X.appendfile(Out.path, string.sub(captured, i, i + PIECE - 1))
					maybeYield()
				end
			else
				X.writefile(Out.path, captured)
			end
			if Options.CopyToClipboard and X.setrbxclipboard then
				local okC = pcall(X.setrbxclipboard, captured)
				log(okC and "Copied to the clipboard: paste it into Studio" or "setrbxclipboard failed")
			end
		end
	end
	-- Reads the file back: right length, right start and end. "Saved" with a 1 KB or 32-byte file was the most
	-- reported saveinstance bug; this catches it. Returns true when the file is good (or can't be checked).
	local function verify(fmt)
		if not (Options.VerifyWrite and X.readfile) or ENV.capture or Options.DataCallback then
			return true, nil
		end
		local back = safeReadFile(Out.path)
		local size = back and #back or 0
		local good = back ~= nil and size == Out.total and string.sub(back, -9) == "</roblox>"
			and string.sub(back, 1, if fmt == "binary" then 8 else 7) == (if fmt == "binary" then "<roblox!" else "<roblox")
		back = nil
		return good, size
	end
	local writeProblem
	local function fallBackToXml(why)
		warnf(why .. ", writing XML instead")
		if X.delfile and not ENV.capture and not Options.DataCallback then
			pcall(X.delfile, Out.path)
		end
		format = "xml"
		writeOut(format)
	end
	local okW, errW = pcall(writeOut, format)
	if not okW then
		if format ~= "binary" then
			error(errW, 0)
		end
		fallBackToXml("binary writer failed (" .. tostring(errW) .. ")")
	end
	local good, onDisk = verify(format)
	if not good then
		-- Some executors cut off one big writefile, others mangle appendfile: try the other ways, in smaller and
		-- smaller pieces, then XML (no NUL bytes) the same way
		warnf(("the file on disk is %d bytes but %d were written; writing it again"):format(onDisk, Out.total))
		local tries = {}
		if Out.how == "stream" or not X.appendfile then
			table.insert(tries, { "single" })
		end
		if X.appendfile then
			for _, size in { 1048576, 65536, 8192 } do
				table.insert(tries, { "pieces", size })
			end
		end
		local function attempt(fmt)
			for _, t in tries do
				local okR = pcall(writeOut, fmt, t[1], t[2])
				if okR then
					good, onDisk = verify(fmt)
					if good then
						log(("Written with %s%s"):format(t[1], t[2] and (" of " .. t[2] .. " bytes") or ""))
						return true
					end
				end
			end
			return false
		end
		if not attempt(format) and format == "binary" then
			fallBackToXml(("writefile changed the binary file (%d bytes on disk, %d written)"):format(onDisk, Out.total))
			good, onDisk = verify(format)
			if not good then
				attempt(format)
			end
		end
		if not good then
			writeProblem = ("the file on disk is incomplete: %d of %d bytes. Your executor's writefile cut it off; "
				.. "DataCallback can take the data instead"):format(onDisk, Out.total)
			warnf(writeProblem)
		end
	end

	phase("write")
	local elapsed = os.clock() - t0
	log(("Saved %d instances (%d properties) to %s, %.1f MB in %.1fs"):format(
		WriteStats.instances, WriteStats.props, Out.path, Out.total / 1048576, elapsed))
	log(("Scripts: %d decompiled (%d by %s), %d reused, %d from cache, %d failed, %d server-only, %d empty"):format(
		Scripts.stats.decompiled, Scripts.stats.web, Web.mode and Web.name or "web", Scripts.stats.cached,
		Scripts.stats.fromDisk, Scripts.stats.failed, Scripts.stats.server, Scripts.stats.empty))
	do -- where the time went, biggest first (readProperties / encode / compress / yielding are parts of the phases)
		local parts = {}
		for name, secs in Timings do
			if secs >= 0.05 then
				table.insert(parts, { name, secs })
			end
		end
		table.sort(parts, function(a, b)
			return a[2] > b[2]
		end)
		for i, p in parts do
			parts[i] = ("%s %.1fs"):format(p[1], p[2])
		end
		if #parts > 0 then
			log("Time: " .. table.concat(parts, ", "))
		end
	end

	-- Reports
	if X.writefile and not ENV.capture then
		if Options.WriteReport then
			local report = {
				info = info, file = Out.path, format = format, bytes = Out.total, seconds = elapsed,
				instances = WriteStats.instances,
				properties = WriteStats.props, classCounts = Tree.classCounts, scripts = Scripts.stats,
				animations = animStats, oracle = Oracle.stats, apiSource = API.source, timings = Timings,
				web = Web.mode and { service = Web.name, mode = Web.mode, requests = Web.stats, stoppedBecause = Web.disabled } or nil,
				problems = (function()
					-- what couldn't be saved: scripts that failed (and why), properties no source could read
					local props = {}
					for className, list in API.propCache do
						for _, P in list do
							if (P.stats.missing or 0) > 0 then
								table.insert(props, { property = className .. "." .. P.name, instances = P.stats.missing })
							end
						end
					end
					table.sort(props, function(a, b)
						return a.instances > b.instances
					end)
					local scripts = table.move(Scripts.failures, 1, math.min(#Scripts.failures, 500), 1, {})
					return {
						scriptsFailed = scripts, scriptsFailedTotal = #Scripts.failures,
						propertiesUnread = table.move(props, 1, math.min(#props, 300), 1, {}),
						crashedScriptsSkipped = Scripts.stats.crashSkipped, writeProblem = writeProblem,
						previousCrash = info.previousCrash,
					}
				end)(),
				note ="Server-only content (ServerScriptService, ServerStorage, server scripts) is never replicated to clients.",
			}
			local ok, enc = pcall(HttpService.JSONEncode, HttpService, report)
			if ok then
				pcall(X.writefile, inFolder(base .. " report.json"), enc)
			end
		end
		if Options.WriteAssetManifest then
			local list = {}
			for _, e in Tree.assets do
				local kinds = {}
				for k in e.kinds do
					table.insert(kinds, k)
				end
				table.sort(kinds)
				table.insert(list, { value = e.value, id = e.value:match("%d+"), uses = e.uses, kinds = kinds })
			end
			table.sort(list, function(a, b)
				return a.uses > b.uses
			end)
			local ok, enc = pcall(HttpService.JSONEncode, HttpService, { placeId = game.PlaceId, assets = list })
			if ok then
				pcall(X.writefile, inFolder(base .. " assets.json"), enc)
			end
		end
	end

	-- Native copy (Volt-style saveplace + SaveInstanceOptions)
	if Options.NativeCopy and not isModel and X.saveplace and X.SaveInstanceOptions then
		Status.set("writing native copy")
		local ok, err = pcall(function()
			local o = X.SaveInstanceOptions.new()
			local function set(k, v)
				pcall(function()
					o[k] = v
				end)
			end
			set("FilePath", inFolder(base .. " native.rbxl"))
			set("SaveNilInstances", Options.NilInstances)
			set("SaveNonCreatable", true)
			set("IgnoreArchivable", not Options.IgnoreNotArchivable)
			set("SavePlayerCharacters", Options.SavePlayerCharacters)
			set("SavePlayers", Options.SaveLocalPlayer)
			set("DecompileScripts", Options.Decompile)
			X.saveplace(o)
		end)
		log(ok and "Native copy written" or ("Native copy failed: " .. tostring(err)))
	end

	LastRun.finish()
	if writeProblem then
		Status.set("saved, but " .. writeProblem)
	else
		Status.set(("done: %s (%.1f MB)"):format(Out.path, Out.total / 1048576))
	end
	Status.done()
	local result = {
		path = if Options.DataCallback then nil else Out.path,
		format = format,
		bytes = Out.total,
		data = captured,
		instances = WriteStats.instances,
		properties = WriteStats.props,
		scripts = Scripts.stats,
		oracle = Oracle.stats,
		terrain = Terrain.plan,
		seconds = elapsed,
		timings = table.clone(Timings),
		incomplete = writeProblem, -- set when the file on disk didn't match what was written
	}
	if type(Options.Callback) == "function" then
		task.spawn(Options.Callback, result)
	end
	if Options.ShutdownWhenDone then
		task.delay(1, function()
			pcall(game.Shutdown, game)
		end)
	end
	return result
end

if Options.TestExports then
	return {
		md5 = md5, md5Luau = md5Luau, base64 = base64, base64Luau = base64Luau, lz4 = lz4Luau,
		lz4CompressLuau = lz4CompressLuau, lz4Compress = lz4Compress, Binary = Binary,
		Web = Web, Scripts = Scripts, looksLikeFailure = looksLikeFailure,
		encodeAttributes = encodeAttributes, encodeMaterialColors = encodeMaterialColors,
		encodeCollisionGroups = encodeCollisionGroups, Oracle = Oracle, API = API, SER = SER,
		Options = Options, unknownOptions = unknownOptions, ussiNotes = ussiNotes,
	}
end

if GENV.__SLEEPYSAVES_RUNNING then
	warnf("a save is already running")
	return nil
end
GENV.__SLEEPYSAVES_RUNNING = true
local ok, result = pcall(run)
GENV.__SLEEPYSAVES_RUNNING = nil
stopGhostCapture()
if antiIdleConn then
	antiIdleConn:Disconnect()
end
if Status.renderingOff then -- BoostFPS
	pcall(Status.renderingOff.Set3dRenderingEnabled, Status.renderingOff, true)
end
if not ok then
	warnf("save failed: " .. tostring(result))
	Status.set("failed: " .. tostring(result))
	Status.done()
	error(result, 0)
end
return result
