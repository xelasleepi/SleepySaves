--[[
	Sleepy Saves test suite. Runs without Roblox: sleepysaves.luau is loaded in Lune (https://github.com/lune-org/lune) against
	rbx-dom instances, and every file it writes is read back by rbx-dom, an independent implementation of
	Roblox's binary and XML formats.

		lune run tests/run.lune.luau [path/to/Full-API-Dump.json]

	Without a path, a pinned version of the API dump is downloaded once into tests/.cache/.
]]
local fs = require("@lune/fs")
local net = require("@lune/net")
local process = require("@lune/process")
local roblox = require("@lune/roblox")
local Env = require("./env")

local Instance, Vector3, CFrame, Color3 = roblox.Instance, roblox.Vector3, roblox.CFrame, roblox.Color3
local UDim, UDim2, Vector2, Enum = roblox.UDim, roblox.UDim2, roblox.Vector2, roblox.Enum

-- A fixed version of the API dump, so a Roblox update can't change the result. The rbx-dom inside Lune has
-- its own property database; a much newer dump would list properties it doesn't know yet.
local DUMP_COMMIT = "edfe9f220d0f0d629a193185119a11b10f4e3915" -- 2026-11-17
local DUMP_URL = "https://raw.githubusercontent.com/MaximumADHD/Roblox-Client-Tracker/" .. DUMP_COMMIT .. "/Full-API-Dump.json"
local dumpPath = process.args[1]
if not dumpPath then
	dumpPath = "tests/.cache/Full-API-Dump-" .. string.sub(DUMP_COMMIT, 1, 10) .. ".json"
	if not fs.isFile(dumpPath) then
		print("downloading the API dump")
		local res = net.request(DUMP_URL)
		assert(res.ok, "API dump download failed: " .. tostring(res.statusCode))
		if not fs.isDir("tests/.cache") then
			fs.writeDir("tests/.cache")
		end
		fs.writeFile(dumpPath, res.body)
	end
end
local SOURCE = fs.readFile("sleepysaves.luau")
local DUMP = fs.readFile(dumpPath)

----------------------------------------------------------------------
-- Tiny test runner
----------------------------------------------------------------------
local passed, failed = 0, 0
local failures = {}
local current
local function check(cond, msg)
	if not cond then
		error(msg or "check failed", 2)
	end
end
local function test(name, f)
	current = name
	local ok, err = pcall(f)
	if ok then
		passed += 1
		print("  ok    " .. name)
	else
		failed += 1
		table.insert(failures, name .. ": " .. tostring(err))
		print("  FAIL  " .. name .. "\n        " .. tostring(err))
	end
end
local function hex(s)
	return (string.gsub(s, ".", function(c)
		return string.format("%02x", string.byte(c))
	end))
end

-- A fresh SSI environment per test, so nothing leaks between them
local function newEnv()
	return Env.new(SOURCE, DUMP)
end
local function exports(E, extra)
	local o = { TestExports = true, Env = { readfile = function()
		return DUMP
	end, isfile = function()
		return true
	end } }
	for k, v in extra or {} do
		o[k] = v
	end
	return E.load()(o)
end

----------------------------------------------------------------------
-- Test objects: every value type SSI writes, with non-default values
----------------------------------------------------------------------
local function build(parent)
	local LINKED = { Texture = "TextureContent", MeshId = "MeshContent", SoundId = "AudioContent", Image = "ImageContent" }
	local function new(cls, props, p)
		local i = Instance.new(cls)
		for k, v in props or {} do
			i[k] = v
			-- Roblox keeps a legacy asset property and its Content twin in sync; rbx-dom doesn't, so do it here
			if LINKED[k] then
				pcall(function()
					i[LINKED[k]] = roblox.Content.fromUri(v)
				end)
			end
		end
		i.Parent = p or parent
		return i
	end
	local root = new("Model", { Name = "SSI_Test <&>\"' ünïcödé" })
	local base = new("Part", {
		Name = "Base", Size = Vector3.new(10, 1.5, 7.25), Anchored = true, CanCollide = false, Transparency = 0.25,
		Reflectance = 0.125, Material = Enum.Material.Neon, Color = Color3.fromRGB(12, 200, 99), CastShadow = false,
		CFrame = CFrame.new(1.5, -2, 3e6) * CFrame.Angles(0.3, -1.2, 2.9), -- arbitrary rotation
		CustomPhysicalProperties = roblox.PhysicalProperties.new(0.7, 0.3, 0.5, 1, 2),
		TopSurface = Enum.SurfaceType.Studs, Locked = true, Massless = true, CollisionGroup = "Props",
	}, root)
	local turned = new("Part", {
		Name = "Turned", Shape = Enum.PartType.Ball, CFrame = CFrame.new(0, 5, 0) * CFrame.Angles(0, math.pi / 2, 0), -- axis-aligned
		BrickColor = roblox.BrickColor.new("Really red"),
	}, root)
	root.PrimaryPart = base
	new("WeldConstraint", { Part0 = base, Part1 = turned }, base)
	new("Weld", { Part0 = base, Part1 = turned, C0 = CFrame.new(1, 2, 3), C1 = CFrame.Angles(1, 2, 3) }, base)
	local a0 = new("Attachment", { Name = "A0", CFrame = CFrame.new(0, 1, 0) }, base)
	local a1 = new("Attachment", { Name = "A1", Position = Vector3.new(-1, 0, 0.5) }, turned)
	new("Beam", { Attachment0 = a0, Attachment1 = a1, Width0 = 2.5, CurveSize0 = -1,
		Color = roblox.ColorSequence.new({ roblox.ColorSequenceKeypoint.new(0, Color3.new(1, 0, 0)),
			roblox.ColorSequenceKeypoint.new(0.4, Color3.new(0, 1, 0)), roblox.ColorSequenceKeypoint.new(1, Color3.new(0, 0, 1)) }),
		Transparency = roblox.NumberSequence.new({ roblox.NumberSequenceKeypoint.new(0, 0.1, 0.05),
			roblox.NumberSequenceKeypoint.new(1, 0.9) }),
	}, base)
	new("ParticleEmitter", { Rate = 37.5, Lifetime = roblox.NumberRange.new(0.5, 2.25), Texture = "rbxassetid://123456",
		Size = roblox.NumberSequence.new(2) }, base)
	new("Decal", { Texture = "rbxassetid://987654321", Face = Enum.NormalId.Left, Color3 = Color3.new(0.2, 0.4, 0.6) }, base)
	new("SpecialMesh", { MeshType = Enum.MeshType.FileMesh, MeshId = "rbxassetid://42", Scale = Vector3.new(2, 2, 2),
		Offset = Vector3.new(0, -0.5, 0) }, turned)
	new("Sound", { SoundId = "rbxassetid://5", Volume = 0.3, Looped = true, PlaybackSpeed = 1.25 }, turned)

	local values = new("Folder", { Name = "Values" }, root)
	new("IntValue", { Name = "Int64", Value = 2 ^ 40 + 3 }, values)
	new("IntValue", { Name = "Negative", Value = -123456789 }, values)
	new("NumberValue", { Name = "Double", Value = 0.1 }, values)
	new("NumberValue", { Name = "NegZero", Value = -0 }, values)
	new("NumberValue", { Name = "Big", Value = 1.7976931348623157e308 }, values)
	new("NumberValue", { Name = "Tiny", Value = 5e-324 }, values)
	new("StringValue", { Name = "Tricky", Value = "a]]>b <tag> & \"q\" 'a'\ttab\nline ünï 🙂" }, values)
	new("StringValue", { Name = "Empty", Value = "" }, values)
	new("BoolValue", { Name = "Bool", Value = true }, values)
	new("Vector3Value", { Value = Vector3.new(-1.5, 2.25, 1e-3) }, values)
	new("CFrameValue", { Value = CFrame.new(5, 6, 7) * CFrame.Angles(-0.1, 0.2, -0.3) }, values)
	new("Color3Value", { Value = Color3.new(0.1, 0.2, 0.3) }, values)
	new("BrickColorValue", { Value = roblox.BrickColor.new("Bright blue") }, values)
	new("ObjectValue", { Name = "Ref", Value = turned }, values)
	new("ObjectValue", { Name = "NilRef" }, values)
	new("RayValue", { Value = roblox.Ray.new(Vector3.new(1, 2, 3), Vector3.new(0, -1, 0)) }, values)

	local gui = new("ScreenGui", { Name = "Gui", ResetOnSpawn = false, DisplayOrder = 7, IgnoreGuiInset = true }, root)
	local frame = new("Frame", { Size = UDim2.new(0.5, 10, 0.25, -4), Position = UDim2.fromScale(0.1, 0.9),
		AnchorPoint = Vector2.new(0.5, 1), BackgroundColor3 = Color3.fromRGB(30, 30, 30), BorderSizePixel = 3,
		ZIndex = 4, Visible = false, Rotation = 12.5 }, gui)
	new("UICorner", { CornerRadius = UDim.new(0.2, 6) }, frame)
	new("UIStroke", { Thickness = 2.5, Color = Color3.new(1, 1, 0) }, frame)
	new("UIGradient", { Rotation = 45, Offset = Vector2.new(0.1, -0.2),
		Color = roblox.ColorSequence.new(Color3.new(1, 1, 1), Color3.new(0, 0, 0)) }, frame)
	new("TextLabel", { Text = "Hello <b>world</b>", RichText = true, TextSize = 21, TextScaled = true,
		FontFace = roblox.Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Bold, Enum.FontStyle.Italic),
		TextXAlignment = Enum.TextXAlignment.Left, TextColor3 = Color3.new(0.9, 0.1, 0.1) }, frame)
	new("ImageLabel", { Image = "rbxassetid://77", ImageRectOffset = Vector2.new(4, 8), ImageRectSize = Vector2.new(16, 16),
		ScaleType = Enum.ScaleType.Slice, SliceCenter = roblox.Rect.new(2, 3, 14, 13) }, frame)
	local bb = new("BillboardGui", { Size = UDim2.fromOffset(200, 50), StudsOffset = Vector3.new(0, 3, 0), AlwaysOnTop = true }, turned)
	new("TextButton", { Text = "Click", AutoButtonColor = false }, bb)
	new("Handles", { Faces = roblox.Faces.new(Enum.NormalId.Top, Enum.NormalId.Front), Adornee = base }, root)
	new("ArcHandles", { Axes = roblox.Axes.new(Enum.Axis.X, Enum.Axis.Z) }, root)

	new("Script", { Name = "Server", Source = "print('server') -- ]]> inside", RunContext = Enum.RunContext.Client }, root)
	new("LocalScript", { Name = "Client", Source = "local x = [[\n]]\nreturn x", Disabled = true }, root)
	local mod = new("ModuleScript", { Name = "Module", Source = "return { answer = 42 }" }, root)
	new("StringValue", { Name = "UnderModule", Value = "kept" }, mod)

	-- enough instances of one class that its chunks are big enough to compress
	local bulk = new("Folder", { Name = "Bulk" }, root)
	for i = 1, 40 do
		new("Part", { Name = "Brick" .. i, Size = Vector3.new(i, 1, 2), CFrame = CFrame.new(i * 3, 0, -i),
			Color = Color3.fromRGB(i * 6, 255 - i * 6, 128), Anchored = i % 2 == 0 }, bulk)
	end

	-- attributes and tags
	base:SetAttribute("Str", "text <&>")
	base:SetAttribute("Num", 3.25)
	base:SetAttribute("Bool", false)
	base:SetAttribute("Vec", Vector3.new(1, 2, 3))
	base:SetAttribute("Col", Color3.new(0.5, 0.25, 1))
	base:SetAttribute("UDim2", UDim2.new(1, 2, 3, 4))
	base:SetAttribute("Range", roblox.NumberRange.new(1, 5))
	base:AddTag("Interactable")
	base:AddTag("Tag with spaces")
	turned:AddTag("Interactable")
	return root
end

----------------------------------------------------------------------
-- Comparison: every saved property of every instance, read back through rbx-dom
----------------------------------------------------------------------
local function same(a, b)
	if a == b then
		return true
	end
	if type(a) == "number" and type(b) == "number" then
		return a ~= a and b ~= b -- NaN
	end
	if typeof(a) ~= typeof(b) then
		return false
	end
	return tostring(a) == tostring(b)
end

-- rbx-dom moves some legacy asset properties to Content properties when it reads a file
-- (Decal.Texture -> TextureContent, ...). The asset id is the same, only the property name changed.
local MIGRATED = { TextureContent = "Texture", MeshContent = "MeshId", AudioContent = "SoundId", ImageContent = "Image" }
local function contentUri(c)
	return string.match(tostring(c), "Uri=(.-)%)$") or ""
end
local function migratedEqual(a, b, name, va)
	for content, legacy in MIGRATED do
		if name == legacy then -- legacy string on the original, Content on the copy
			local ok, c = pcall(function()
				return b[content]
			end)
			if ok and contentUri(c) == va then
				return true
			end
		elseif name == content then -- Content(None) on the original (never set), the legacy value on the copy
			local ok, legacyValue = pcall(function()
				return a[legacy]
			end)
			if ok then
				local _, vb = pcall(function()
					return b[content]
				end)
				return contentUri(vb) == (legacyValue or "")
			end
		end
	end
	return false
end

-- Properties Roblox computes itself and scripts can't read. rbx-dom has no engine, so the expected value is
-- worked out the way Roblox does it.
local EXPECTED = {
	["WeldConstraint.CFrame0"] = function(a)
		return a.Part0.CFrame:ToObjectSpace(a.Part1.CFrame)
	end,
}

local function attrsEqual(a, b)
	local A, B = a:GetAttributes(), b:GetAttributes()
	for k, v in A do
		if not same(v, B[k]) then
			return false, "attribute " .. k
		end
	end
	for k in B do
		if A[k] == nil then
			return false, "extra attribute " .. k
		end
	end
	local ta, tb = a:GetTags(), b:GetTags()
	table.sort(ta)
	table.sort(tb)
	if table.concat(ta, "\0") ~= table.concat(tb, "\0") then
		return false, "tags " .. table.concat(ta, ",") .. " vs " .. table.concat(tb, ",")
	end
	return true
end

-- Pairs the two trees by child order, then compares properties. Returns compared, differences, instances.
local function compareTrees(T, origRoots, copyRoots)
	local pairsList, map = {}, {}
	local function pair(a, b, path)
		check(b ~= nil, "missing instance " .. path)
		check(a.ClassName == b.ClassName, ("class differs at %s: %s vs %s"):format(path, a.ClassName, b.ClassName))
		check(a.Name == b.Name, ("name differs at %s: %q vs %q"):format(path, a.Name, b.Name))
		map[a] = b
		table.insert(pairsList, { a, b, path })
		local ka, kb = a:GetChildren(), b:GetChildren()
		check(#ka == #kb, ("child count differs at %s: %d vs %d"):format(path, #ka, #kb))
		for i, k in ka do
			pair(k, kb[i], path .. "/" .. k.Name)
		end
	end
	check(#origRoots == #copyRoots, ("root count %d vs %d"):format(#origRoots, #copyRoots))
	for i, r in origRoots do
		pair(r, copyRoots[i], r.Name)
	end
	local compared, diffs = 0, {}
	for _, pr in pairsList do
		local a, b, path = pr[1], pr[2], pr[3]
		for _, P in T.API.props(a.ClassName) do
			local expected = EXPECTED[a.ClassName .. "." .. P.name]
			local okA, va = pcall(function()
				return if expected then expected(a) else a[P.name]
			end)
			if okA then -- rbx-dom has no default for a few properties; those can't be compared here
				local okB, vb = pcall(function()
					return b[P.name]
				end)
				compared += 1
				if typeof(va) == "Instance" then
					va = map[va] or va
				end
				if migratedEqual(a, b, P.name, va) then -- luacheck: ignore
					-- same asset id under rbx-dom's new property name
				elseif not okB then
					table.insert(diffs, path .. "." .. P.name .. ": unreadable in copy")
				elseif not same(va, vb) then
					table.insert(diffs, ("%s.%s: %s vs %s"):format(path, P.name, tostring(va), tostring(vb)))
				end
			end
		end
		local okT, why = attrsEqual(a, b)
		compared += 1
		if not okT then
			table.insert(diffs, path .. ": " .. why)
		end
	end
	return compared, diffs, #pairsList
end

----------------------------------------------------------------------
-- Tests
----------------------------------------------------------------------
print("Sleepy Saves tests")

test("md5 known answers", function()
	local T = exports(newEnv())
	check(hex(T.md5Luau("")) == "d41d8cd98f00b204e9800998ecf8427e", "md5('')")
	check(hex(T.md5Luau("abc")) == "900150983cd24fb0d6963f7d28e17f72", "md5('abc')")
	check(hex(T.md5Luau("The quick brown fox jumps over the lazy dog")) == "9e107d9d372bb6826bd81d3542a419d6", "md5(fox)")
	check(hex(T.md5Luau(string.rep("a", 1000))) == "cabe45dcc9ae5b66ba86600cca6b8ba8", "md5(a x 1000)")
end)

test("base64 known answers", function()
	local T = exports(newEnv())
	local cases = { [""] = "", f = "Zg==", fo = "Zm8=", foo = "Zm9v", foob = "Zm9vYg==", fooba = "Zm9vYmE=", foobar = "Zm9vYmFy" }
	for input, want in cases do
		check(T.base64Luau(input) == want, "base64(" .. input .. ")")
	end
	check(T.base64Luau("\0\255\128") == "AP+A", "binary input")
end)

test("lz4 round trip", function()
	local T = exports(newEnv())
	math.randomseed(7)
	local function randomBytes(n)
		local t = table.create(n)
		for i = 1, n do
			t[i] = string.char(math.random(0, 255))
		end
		return table.concat(t)
	end
	local text = string.rep("local part = Instance.new(\"Part\") part.Anchored = true\n", 2000)
	local cases = {
		"", "a", "abcdefghijkl", string.rep("\0", 1048576), randomBytes(70000), text,
		randomBytes(100) .. string.rep("x", 70000) .. randomBytes(100), string.rep("ab", 40000),
	}
	for i, s in cases do
		local c = T.lz4Compress(s)
		local back = buffer.tostring(T.lz4(buffer.fromstring(c), 0, #c, #s))
		check(back == s, "case " .. i .. " does not round-trip")
	end
	local z = T.lz4Compress(string.rep("\0", 1048576))
	check(#z < 5000, "a megabyte of zeros should compress to a few KB, got " .. #z)
end)

test("decompiler failure text detection", function()
	local T = exports(newEnv())
	check(T.looksLikeFailure("-- Decompiler failed: unsupported opcode", 500) == true, "failure comment")
	check(T.looksLikeFailure("", 500) == true, "empty output for real bytecode")
	check(T.looksLikeFailure("", 20) == false, "empty output for an empty script")
	check(T.looksLikeFailure("-- failed to load\nprint('real code')", 500) == false, "real code after a comment")
	check(T.looksLikeFailure("local x = 1\nreturn x", 500) == false, "plain code")
end)

test("options: call forms and USSI names", function()
	local E = newEnv()
	local function run(...)
		return E.load()(...)
	end
	local A, B = Instance.new("Folder"), Instance.new("Model")
	local cb = function() end
	local t = run({ TestExports = true, decompile = false, FORMAT = "xml" })
	check(t.Options.Decompile == false and t.Options.Format == "xml" and #t.unknownOptions == 0, "case-insensitive names")
	t = run(E.game, { TestExports = true })
	check(t.Options.Mode == "place", "(game, options)")
	t = run(A, { TestExports = true })
	check(t.Options.Mode == "objects" and t.Options.Objects[1] == A, "(instance, options)")
	t = run({ A, B }, { TestExports = true })
	check(t.Options.Mode == "objects" and t.Options.Objects[2] == B, "({ instances }, options)")
	t = run({ TestExports = true, noscripts = true, timeout = -1, FilePath = "x", mode = "scripts",
		IgnoreNotArchivable = true, Callback = cb, RemovePlayerCharacters = false, IgnoreSpecialProperties = true })
	local O = t.Options
	check(O.Decompile == false and O.DecompileTimeout == math.huge and O.FileName == "x", "noscripts / timeout / FilePath")
	check(O.ScriptsOnly and O.Mode == "place", "mode = scripts")
	check(O.IgnoreNotArchivable == false, "USSI IgnoreNotArchivable is SSI's opposite")
	check(type(O.DataCallback) == "function" and O.Callback == nil, "USSI Callback gets the data")
	check(O.SavePlayerCharacters == true and O.UseGetHiddenProperty == false, "RemovePlayerCharacters / IgnoreSpecialProperties")
	t = run({ TestExports = true, mode = "invalidmode", ExtraInstances = { A } })
	check(t.Options.Mode == "objects" and t.Options.Objects[1] == A, "invalidmode saves ExtraInstances")
	t = run({ TestExports = true, Decompil = true })
	check(t.unknownOptions[1] == "Decompil", "unknown names are reported")
	t = run({ TestExports = true, IgnoreNotArchivable = true, Callback = cb })
	check(t.Options.IgnoreNotArchivable == true and t.Options.Callback == cb, "SSI meaning without USSI names")
	t = run({ TestExports = true, Binary = false, IgnoreDefaultProps = true, IgnoreArchivable = false })
	check(t.Options.Format == "xml" and t.Options.IgnoreDefaultProperties and t.Options.IgnoreNotArchivable, "Synapse names")
	-- SSI's own Mode values must not switch Callback / IgnoreNotArchivable to USSI's meaning
	t = run({ TestExports = true, Mode = "objects", Objects = { A }, Callback = cb, IgnoreNotArchivable = true })
	check(t.Options.Callback == cb and t.Options.DataCallback == nil and t.Options.IgnoreNotArchivable == true, "SSI Mode is not USSI-style")
	check(t.Options.Mode == "objects" and t.Options.Objects[1] == A, "SSI Mode = objects")
	t = run({ TestExports = true, mode = "full", Callback = cb })
	check(type(t.Options.DataCallback) == "function" and t.Options.Callback == nil, "USSI mode value is USSI-style")
	local C = Instance.new("Part")
	t = run({ A, B }, { TestExports = true, mode = "invalidmode", ExtraInstances = { C } })
	check(#t.Options.Objects == 3 and t.Options.Objects[1] == A and t.Options.Objects[3] == C, "invalidmode keeps a list target")
end)

-- binary with zstd chunks, binary with LZ4 chunks, and XML
local ZSTD_MAGIC = string.char(0x28, 0xB5, 0x2F, 0xFD)
local VARIANTS = {
	{ label = "binary, zstd", Format = "binary", Compress = "zstd", magic = ZSTD_MAGIC },
	{ label = "binary, lz4", Format = "binary", Compress = "lz4" },
	{ label = "xml", Format = "xml" },
}
for _, V in VARIANTS do
	local fmt = V.Format
	test("model round trip through rbx-dom (" .. V.label .. ")", function()
		local E = newEnv()
		local root = build(E.workspace)
		local data, result = E.save(root, { Format = fmt, Compress = V.Compress })
		check(data and #data > 0, "nothing captured")
		check(result.format == fmt, "format " .. tostring(result.format))
		if V.magic then
			check(string.find(data, V.magic, 1, true), "no zstd chunk in the file")
		elseif V.Compress == "lz4" then
			check(not string.find(data, ZSTD_MAGIC, 1, true), "zstd chunk in an LZ4 file")
		end
		if fmt == "binary" then
			check(string.sub(data, 1, 8) == "<roblox!", "binary header")
		else
			check(string.sub(data, 1, 7) == "<roblox", "xml header")
		end
		local copies = roblox.deserializeModel(data)
		local T = exports(E)
		T.API.load()
		local compared, diffs, n = compareTrees(T, { root }, copies)
		check(#diffs == 0, #diffs .. " of " .. compared .. " values differ:\n        " .. table.concat(diffs, "\n        ", 1, math.min(#diffs, 15)))
		check(n == #root:GetDescendants() + 1, "instance count")
		print(("        %d instances, %d values identical, %d bytes"):format(n, compared, #data))
	end)
end

for _, V in VARIANTS do
	local fmt = V.Format
	test("place round trip through rbx-dom (" .. V.label .. ")", function()
		local E = newEnv()
		local root = build(E.workspace)
		local lighting = E.game:GetService("Lighting")
		lighting.TimeOfDay = "06:30:00"
		lighting.Ambient = Color3.new(0.1, 0.2, 0.3)
		lighting.Brightness = 2.5
		Instance.new("Sky").Parent = lighting
		local rs = E.game:GetService("ReplicatedStorage")
		local remote = Instance.new("RemoteEvent")
		remote.Name = "Ping"
		remote.Parent = rs
		local data, result = E.save(nil, { Format = fmt, Mode = "place", Compress = V.Compress })
		check(data and #data > 0, "nothing captured")
		local place = roblox.deserializePlace(data)
		local ws = place:GetService("Workspace")
		local copy = ws:FindFirstChild(root.Name)
		check(copy, "model missing from Workspace")
		local T = exports(E)
		T.API.load()
		local compared, diffs = compareTrees(T, { root, lighting, rs }, {
			copy, place:GetService("Lighting"), place:GetService("ReplicatedStorage"),
		})
		check(#diffs == 0, #diffs .. " values differ:\n        " .. table.concat(diffs, "\n        ", 1, math.min(#diffs, 15)))
		check(place:GetService("Lighting").TimeOfDay == "06:30:00", "Lighting.TimeOfDay")
		local ss = place:GetService("ServerStorage")
		check(ss:FindFirstChild("SleepySaves") and ss.SleepySaves:FindFirstChild("README"), "SleepySaves.README")
		print(("        %d values identical, %d instances in the file, %d bytes"):format(compared, result.instances, #data))
	end)
end

test("ScriptsOnly keeps only scripts and the instances on the way", function()
	local E = newEnv()
	local root = build(E.workspace)
	local data = E.save(root, { ScriptsOnly = true })
	local copy = roblox.deserializeModel(data)[1]
	local names = {}
	for _, d in copy:GetDescendants() do
		table.insert(names, d.ClassName .. ":" .. d.Name)
	end
	table.sort(names)
	check(table.concat(names, " ") == "LocalScript:Client ModuleScript:Module Script:Server", "kept: " .. table.concat(names, " "))
	check(copy.Server.Source == "print('server') -- ]]> inside", "source")
end)

test("IgnoreList, IgnoreProperties, IgnoreDefaultProperties", function()
	local E = newEnv()
	local root = build(E.workspace)
	local data = E.save(root, { IgnoreList = { "Beam", root.Values }, IgnoreProperties = { "Transparency", "Part.Reflectance" } })
	local copy = roblox.deserializeModel(data)[1]
	check(not copy:FindFirstChild("Values"), "IgnoreList instance")
	check(not copy.Base:FindFirstChildOfClass("Beam"), "IgnoreList class")
	check(copy.Base.Transparency == 0 and copy.Base.Reflectance == 0, "ignored properties come back as defaults")
	check(copy.Base.Size == root.Base.Size, "other properties kept")
	local full = E.save(root, {})
	local small = E.save(root, { IgnoreDefaultProperties = true, Format = "xml" })
	local fullXml = E.save(root, { Format = "xml" })
	check(#small < #fullXml, "IgnoreDefaultProperties should make XML smaller")
	local back = roblox.deserializeModel(small)[1]
	check(back.Base.Size == root.Base.Size and back.Turned.Shape == Enum.PartType.Ball, "values survive IgnoreDefaultProperties")
	check(#full > 0, "full save")
end)

test("DataCallback gets the file and nothing is written", function()
	local E = newEnv()
	local root = build(E.workspace)
	local got, gotFmt
	local writes = 0
	local _, result = E.save(root, { DataCallback = function(d, f)
		got, gotFmt = d, f
	end, Env = { capture = false, writefile = function(path)
		if string.find(path, "%.rbx[lm]x?$") then
			writes += 1
		end
	end } })
	check(type(got) == "string" and #got > 0 and gotFmt == "binary", "callback data")
	check(result.path == nil, "no path in the result")
	check(writes == 0, "the place file was written " .. writes .. " times")
	check(#roblox.deserializeModel(got) == 1, "the data is a valid model")
end)

-- A fake executor file system. `cut` decides how much of each writefile actually lands on "disk".
local function fakeFiles(cut, appendWorks)
	local files = {}
	local fsEnv = {
		capture = false,
		writefile = function(path, data)
			files[path] = if cut then cut(data) else data
		end,
		appendfile = if appendWorks ~= false then function(path, data)
			files[path] = (files[path] or "") .. data
		end else false,
		readfile = function(path)
			if string.find(path, "api%-dump") then
				return DUMP
			end
			return files[path] or error("no file " .. path)
		end,
		isfile = function(path)
			return files[path] ~= nil or string.find(path, "api%-dump") ~= nil
		end,
		delfile = function(path)
			files[path] = nil
		end,
	}
	return fsEnv, files
end
local function placeFile(files)
	for path, data in files do
		if string.find(path, "%.rbx[lm]x?$") then
			return path, data
		end
	end
	return nil
end

local function findLog(logs, text)
	for _, l in logs do
		if string.find(l, text, 1, true) then
			return l
		end
	end
	return nil
end

test("a writefile that cuts large files off is caught and worked around", function()
	local E = newEnv()
	local root = build(E.workspace)
	-- writes over 10 KB in one call keep only their first 1000 bytes; appendfile works
	local fsEnv, files = fakeFiles(function(data)
		return if #data > 10000 then string.sub(data, 1, 1000) else data
	end)
	local realAppend = fsEnv.appendfile
	fsEnv.appendfile = function(path, data) -- appendfile has the same limit per call
		realAppend(path, if #data > 10000 then string.sub(data, 1, 1000) else data)
	end
	local _, result, logs = E.save(root, { Env = fsEnv, FlushBytes = 1073741824 })
	local path, data = placeFile(files)
	check(path and result.incomplete == nil, "the save gave up: " .. tostring(result.incomplete))
	check(#data == result.bytes, ("%d bytes on disk, %d written"):format(#data, result.bytes))
	check(#roblox.deserializeModel(data) == 1, "the file on disk doesn't load")
	local retried = false
	for _, l in logs do
		if string.find(l, "writing it again", 1, true) then
			retried = true
		end
	end
	check(retried, "no retry was logged")
end)

test("a writefile that stops at the first NUL byte falls back to XML", function()
	local E = newEnv()
	local root = build(E.workspace)
	local fsEnv, files = fakeFiles(function(data)
		local nul = string.find(data, "\0", 1, true)
		return if nul then string.sub(data, 1, nul - 1) else data
	end, false)
	local _, result = E.save(root, { Env = fsEnv })
	local path, data = placeFile(files)
	check(result.format == "xml" and string.find(path, "%.rbxmx$"), "format " .. tostring(result.format))
	check(result.incomplete == nil and #data == result.bytes, "the XML file is incomplete")
	check(roblox.deserializeModel(data)[1].Name == root.Name, "the XML file doesn't load")
end)

test("an executor that can't write into folders saves into its workspace folder itself", function()
	local E = newEnv()
	local root = build(E.workspace)
	local fsEnv, files = fakeFiles()
	for _, name in { "writefile", "appendfile" } do
		local real = fsEnv[name]
		fsEnv[name] = function(path, data)
			assert(not string.find(path, "[/\\]"), "no such folder")
			real(path, data)
		end
	end
	local _, result, logs = E.save(root, { Env = fsEnv })
	local path, data = placeFile(files)
	check(path and not string.find(path, "/"), "saved to " .. tostring(path))
	check(result.incomplete == nil and #data == result.bytes, "the file is incomplete")
	check(roblox.deserializeModel(data)[1].Name == root.Name, "the file doesn't load")
	check(findLog(logs, "straight into its workspace folder"), "the fallback wasn't logged")
	check(files["sleepysaves-write-test.txt"] == nil and files["SleepySaves/sleepysaves-write-test.txt"] == nil, "the test file was left behind")
end)

test("a getproperties that returns another shape isn't used", function()
	local shapes = {
		names = function(inst)
			return { "Name", "Size" }
		end,
		strings = function(inst)
			local ok, size = pcall(function()
				return inst.Size
			end)
			return { Name = inst.Name, Anchored = "true", Size = ok and tostring(size) or nil }
		end,
		good = function(inst)
			local ok, size = pcall(function()
				return inst.Size
			end)
			return { Name = inst.Name, Size = ok and size or nil }
		end,
	}
	for shape, getproperties in shapes do
		local E = newEnv()
		local root = build(E.workspace)
		local part = root:FindFirstChildWhichIsA("BasePart", true)
		local data, _, logs = E.save(root, { Env = { getproperties = getproperties } })
		local copy = roblox.deserializeModel(data)[1]
		local saved
		for _, d in copy:GetDescendants() do
			if d.Name == part.Name and d.ClassName == part.ClassName then
				saved = d
				break
			end
		end
		check(saved and saved.Size == part.Size, shape .. ": the part's Size wasn't saved right")
		local rejected = findLog(logs, "getproperties returns something") ~= nil
		check(rejected == (shape ~= "good"), shape .. (if rejected then ": rejected" else ": used"))
	end
end)

test("a file that can't be written completely is reported, not called done", function()
	local E = newEnv()
	local root = build(E.workspace)
	local fsEnv = fakeFiles(function(data)
		return string.sub(data, 1, 32)
	end)
	fsEnv.appendfile = function() end -- appendfile silently does nothing
	local _, result = E.save(root, { Env = fsEnv })
	check(type(result.incomplete) == "string" and string.find(result.incomplete, "incomplete", 1, true), "not reported")
end)

local function copyFiles(files)
	local c = {}
	for k, v in files do
		c[k] = v
	end
	return c
end
test("a script that crashed the decompiler is skipped on the next save", function()
	local E = newEnv()
	local root = build(E.workspace)
	local fsEnv, files = fakeFiles()
	-- Save 1: the game "crashes" while Module is being decompiled. The disk as it was at that moment is what
	-- the next save finds.
	local atCrash
	fsEnv.decompile = function(scr)
		if scr.Name == "Module" then
			atCrash = copyFiles(files)
		end
		return scr.Source
	end
	E.save(root, { Env = fsEnv })
	check(atCrash, "Module was never decompiled")
	-- Save 2 starts from the disk at crash time
	local fsEnv2, files2 = fakeFiles()
	for k, v in atCrash do
		files2[k] = v
	end
	local calls = {}
	fsEnv2.decompile = function(scr)
		calls[scr.Name] = true
		return scr.Source
	end
	local _, _, logs = E.save(root, { Env = fsEnv2 })
	check(findLog(logs, "crashed while decompiling"), "no warning about the crash")
	check(not calls.Module, "Module was decompiled again")
	local _, data = placeFile(files2)
	local copy = roblox.deserializeModel(data)[1]
	check(string.find(copy.Module.Source, "crashed the game", 1, true), "Module's source doesn't say why")
	-- the others come from the cache saved during save 1 (done before the crash), or are decompiled again
	check(copy.Server.Source == root.Server.Source and copy.Client.Source == root.Client.Source, "a normal script lost its source")
	-- Save 3: still skipped (remembered in the decompile cache), until RetryCrashedScripts
	calls = {}
	E.save(root, { Env = fsEnv2 })
	check(not calls.Module, "Module was decompiled again on the third save")
	E.save(root, { Env = fsEnv2, RetryCrashedScripts = true })
	check(calls.Module, "RetryCrashedScripts didn't retry")
end)

test("after a crash while reading properties, the next save leaves out gethiddenproperty", function()
	local E = newEnv()
	local root = build(E.workspace)
	local fsEnv, files = fakeFiles()
	local atCrash
	fsEnv.gethiddenproperty = function(inst, name)
		if inst == E.workspace and name == "StreamingEnabled" then
			return false -- SSI's start-up check
		end
		atCrash = atCrash or copyFiles(files) -- "crash" on the first real read, during the write
		return nil
	end
	E.save(root, { Env = fsEnv })
	check(atCrash, "gethiddenproperty was never called while writing")
	local fsEnv2, files2 = fakeFiles()
	for k, v in atCrash do
		files2[k] = v
	end
	local hiddenCalls = 0
	fsEnv2.gethiddenproperty = function()
		hiddenCalls += 1
		return nil
	end
	local _, result, logs = E.save(root, { Env = fsEnv2 })
	check(findLog(logs, "stopped during write"), "no warning about the last save")
	check(findLog(logs, "UseGetHiddenProperty = false"), "gethiddenproperty wasn't turned off")
	check(hiddenCalls == 0, "gethiddenproperty was still called " .. hiddenCalls .. " times")
	check(result.incomplete == nil, "the save didn't finish")
	-- the save after a good one is normal again
	local _, _, logs3 = E.save(root, { Env = fsEnv2 })
	check(not findLog(logs3, "stopped during"), "a finished save was reported as stopped")
	-- an option set by hand is never overridden
	for k, v in atCrash do
		files2[k] = v
	end
	hiddenCalls = 0
	E.save(root, { Env = fsEnv2, UseGetHiddenProperty = true })
	check(hiddenCalls > 0, "UseGetHiddenProperty = true was overridden")
end)

test("MaxDepth moves too-deep instances up, and nothing is lost", function()
	local E = newEnv()
	local top = Instance.new("Folder")
	top.Name = "Deep"
	local at = top
	for i = 1, 40 do
		local f = Instance.new("Folder")
		f.Name = "L" .. i
		f.Parent = at
		at = f
	end
	top.Parent = E.workspace
	local data, result, logs = E.save(top, { MaxDepth = 10 })
	local copy = roblox.deserializeModel(data)[1]
	local deepest, names = 0, {}
	local function walk(inst, d)
		deepest = math.max(deepest, d)
		names[inst.Name] = true
		for _, c in inst:GetChildren() do
			walk(c, d + 1)
		end
	end
	walk(copy, 1)
	check(deepest <= 11, "still " .. deepest .. " levels deep")
	for i = 1, 40 do
		check(names["L" .. i], "L" .. i .. " was lost")
	end
	check(result.instances == 41, "instance count " .. tostring(result.instances))
	check(#logs > 0, "no log")
end)

test("very deep trees don't overflow the XML writer", function()
	local E = newEnv()
	local top = Instance.new("Folder")
	top.Name = "Deep"
	local at = top
	for i = 1, 6000 do
		local f = Instance.new("Folder")
		f.Name = "L" .. i
		f.Parent = at
		at = f
	end
	top.Parent = E.workspace
	local data, result = E.save(top, { Format = "xml", MaxDepth = math.huge })
	check(result.instances == 6001, "instance count " .. tostring(result.instances))
	local _, items = string.gsub(data, "<Item ", "")
	local _, closes = string.gsub(data, "</Item>", "")
	check(items == 6001 and closes == 6001, ("%d items, %d closing tags"):format(items, closes))
end)

test("unions without readable geometry are reported, and can be saved as parts", function()
	local E = newEnv()
	local m = Instance.new("Model")
	m.Name = "Unions"
	local u = Instance.new("UnionOperation")
	u.Name = "U"
	u.Size = Vector3.new(3, 4, 5)
	u.Color = Color3.new(1, 0, 0)
	u.CFrame = CFrame.new(1, 2, 3)
	u.Parent = m
	m.Parent = E.workspace
	local data, _, logs = E.save(m, {})
	check(findLog(logs, "no readable geometry"), "no warning")
	check(roblox.deserializeModel(data)[1].U.ClassName == "UnionOperation", "kept as a union by default")
	data = E.save(m, { UnreadableUnions = "part" })
	local p = roblox.deserializeModel(data)[1].U
	check(p.ClassName == "Part", "saved as " .. p.ClassName)
	check(p.Size == u.Size and p.Color == u.Color and p.CFrame == u.CFrame, "the part doesn't match the union")
	data = E.save(m, { TreatUnionsAsParts = true })
	check(roblox.deserializeModel(data)[1].U.ClassName == "Part", "TreatUnionsAsParts")
end)

test("KillAllScripts stops game scripts but the file keeps their own values", function()
	local E = newEnv()
	local root = build(E.workspace)
	local client = root.Client -- Disabled = true in the test set
	local live = Instance.new("LocalScript")
	live.Name = "Running"
	live.Source = "while true do task.wait() end"
	live.Parent = root
	local progressCalls = 0
	local data, _, logs = E.save(root, { KillAllScripts = true, OnProgress = function(stage, done, total)
		if stage == "writing" and done and total then
			progressCalls += 1
		end
	end })
	check(live.Disabled == true, "the running script wasn't stopped")
	check(client.Disabled == true, "an already disabled script changed")
	check(findLog(logs, "KillAllScripts: stopped"), "nothing logged")
	local copy = roblox.deserializeModel(data)[1]
	check(copy.Running.Disabled == false, "the file has the stopped value, not the script's own")
	check(copy.Client.Disabled == true, "the file lost an already disabled script's value")
	check(progressCalls >= 0, "")
end)

test("SafeMode's BoostFPS can't stop a save when rendering can't be turned off", function()
	-- Lune's RunService has no Set3dRenderingEnabled, so indexing it errors, as it would on a stripped client
	local E = newEnv()
	local root = build(E.workspace)
	local data, _, logs = E.save(root, { SafeMode = true })
	check(data ~= nil, "nothing was saved: " .. tostring(findLog(logs, "failed")))
	check(#roblox.deserializeModel(data)[1]:GetDescendants() > 0, "the saved model is empty")
end)

local function findNamed(root, name)
	for _, d in root:GetDescendants() do
		if d.Name == name then
			return d
		end
	end
	return nil
end

local function withLocalPlayer(E)
	local players = E.game:GetService("Players")
	local lp = Instance.new("Player")
	lp.Name = "Tester"
	lp.Parent = players
	players.LocalPlayer = lp
	local pg = Instance.new("PlayerGui")
	pg.Parent = lp
	local ps = Instance.new("PlayerScripts")
	ps.Parent = lp
	return lp, pg, ps
end

test("UI and scripts the game hands out at runtime go into StarterGui and StarterPlayerScripts", function()
	for _, on in { true, false } do
		local E = newEnv()
		local _, pg, ps = withLocalPlayer(E)
		local sg = E.game:GetService("StarterGui")
		local main = Instance.new("ScreenGui")
		main.Name = "Main"
		main.Parent = sg
		local liveMain = Instance.new("ScreenGui") -- the live copy of StarterGui.Main
		liveMain.Name = "Main"
		liveMain.Parent = pg
		local runtime = Instance.new("ScreenGui") -- made by a script at runtime: StarterGui doesn't have it
		runtime.Name = "ShopUI"
		runtime.Parent = pg
		local label = Instance.new("TextLabel")
		label.Name = "Price"
		label.Parent = runtime
		local sps = Instance.new("StarterPlayerScripts")
		sps.Parent = E.game:GetService("StarterPlayer")
		local given = Instance.new("LocalScript")
		given.Name = "Given"
		given.Source = "print(1)"
		given.Parent = ps
		local data, _, logs = E.save(nil, { LocalPlayerToStarter = on })
		local place = roblox.deserializePlace(data)
		local saved = place:GetService("ServerStorage"):FindFirstChild("SleepySaves")
		local fileSG = place:GetService("StarterGui")
		local fileSPS = place:GetService("StarterPlayer"):FindFirstChildOfClass("StarterPlayerScripts")
		if on then
			check(fileSG:FindFirstChild("ShopUI") and fileSG.ShopUI:FindFirstChild("Price"), "the runtime UI isn't in StarterGui")
			check(#fileSG:GetChildren() == 2, "StarterGui has " .. #fileSG:GetChildren() .. " children, not 2")
			check(fileSPS and fileSPS:FindFirstChild("Given"), "the runtime script isn't in StarterPlayerScripts")
			check(saved.PlayerGui:FindFirstChild("Main") and not saved.PlayerGui:FindFirstChild("ShopUI"),
				"SleepySaves.PlayerGui should keep only the live copy of Main")
			check(findLog(logs, "LocalPlayerToStarter"), "the move wasn't logged")
		else
			check(not fileSG:FindFirstChild("ShopUI") and saved.PlayerGui:FindFirstChild("ShopUI"),
				"LocalPlayerToStarter = false still moved the UI")
		end
	end
end)

test("gethiddenproperties gives hidden values in one call, and a wrong shape isn't used", function()
	local red = Color3.new(1, 0, 0)
	for _, shape in { "map", "list" } do
		local E = newEnv()
		local root = build(E.workspace)
		local part = root:FindFirstChildWhichIsA("BasePart", true)
		local calls = 0
		local data, _, logs = E.save(root, { Env = { gethiddenproperties = function()
			calls += 1
			if shape == "list" then
				return { "Color3uint8" }
			end
			return { Color3uint8 = red }
		end } })
		local saved = findNamed(roblox.deserializeModel(data)[1], part.Name)
		if shape == "map" then
			check(saved and saved.Color == red, "the bulk hidden value wasn't used")
			check(calls > 2, "called " .. calls .. " times")
		else
			check(saved and saved.Color == part.Color, "a wrong-shape result changed the file")
			check(findLog(logs, "gethiddenproperties returns something"), "the wrong shape wasn't rejected")
		end
	end
end)

test("getmodules finds ModuleScripts the game hid from the tree", function()
	local E = newEnv()
	local hidden = Instance.new("ModuleScript")
	hidden.Name = "HiddenConfig"
	hidden.Source = "return 42"
	local data = E.save(nil, { Env = { getmodules = function()
		return { hidden }
	end } })
	local found = findNamed(roblox.deserializePlace(data), "HiddenConfig")
	check(found and found:IsA("ModuleScript"), "the hidden module isn't in the file")
	check(string.find(found.Source, "return 42", 1, true), "its source wasn't saved")
end)

test("KillAllScripts closes game script threads, and leaves executor and Roblox threads alone", function()
	local E = newEnv()
	local root = build(E.workspace)
	local antiSave = Instance.new("LocalScript")
	antiSave.Name = "AntiSave"
	antiSave.Parent = root
	local loop = Instance.new("ModuleScript")
	loop.Name = "Loop"
	loop.Parent = root
	local coreScript = Instance.new("LocalScript")
	coreScript.Parent = E.game:GetService("CoreGui")
	local function parked()
		return coroutine.create(function()
			coroutine.yield()
		end)
	end
	local tGame, tModule, tExec, tCore, tNone = parked(), parked(), parked(), parked(), parked()
	local owner = { [tGame] = antiSave, [tModule] = loop, [tExec] = antiSave, [tCore] = coreScript }
	local _, _, logs = E.save(root, { KillAllScripts = true, Env = {
		getallthreads = function()
			return { tGame, tModule, tExec, tCore, tNone }
		end,
		getscriptfromthread = function(th)
			return owner[th]
		end,
		isexecutorthread = function(th)
			return th == tExec
		end,
	} })
	check(coroutine.status(tGame) == "dead" and coroutine.status(tModule) == "dead", "game threads weren't closed")
	check(coroutine.status(tExec) == "suspended", "an executor thread was closed")
	check(coroutine.status(tCore) == "suspended", "a CoreGui thread was closed")
	check(coroutine.status(tNone) == "suspended", "a thread with no script was closed")
	check(findLog(logs, "closed 2 of their threads"), "the count wasn't logged")
end)

test("scripts with functions the decompiler stubbed out go to the web decompiler, and the better version is kept", function()
	local E = newEnv()
	local root = build(E.workspace)
	local stubbed = Instance.new("ModuleScript")
	stubbed.Name = "Stubbed"
	stubbed.Source = "return 'complete'"
	stubbed.Parent = root
	local worse = Instance.new("ModuleScript") -- the web result is no better here, so the executor's stays
	worse.Name = "Worse"
	worse.Source = "return 'executor'"
	worse.Parent = root
	local STUB = 'error("irreducible bytecode cannot be decompiled safely")'
	local webCalls = 0
	local data, result = E.save(root, {
		WebDecompile = true,
		WebDecompiler = function(_, scr)
			webCalls += 1
			if scr.Name == "Stubbed" then
				return scr.Source
			end
			return STUB .. "\n" .. STUB
		end,
		Env = { decompile = function(scr)
			if scr.Name == "Stubbed" or scr.Name == "Worse" then
				return "local x = 1\n" .. STUB
			end
			return scr.Source
		end },
	})
	local copy = roblox.deserializeModel(data)[1]
	check(copy.Stubbed.Source == "return 'complete'", "the web decompiler's complete version wasn't used")
	check(string.find(copy.Worse.Source, "local x = 1", 1, true), "a worse web result replaced the executor's")
	check(webCalls == 2, "web decompiler calls: " .. webCalls)
	check(result.scripts.webCompleted == 1 and result.scripts.partial == 1, "stats: completed "
		.. tostring(result.scripts.webCompleted) .. ", still partial " .. tostring(result.scripts.partial))
end)

test("Roblox's runtime services are left out, other players' tools and leaderstats are kept", function()
	local E = newEnv()
	local stats = E.game:GetService("Stats")
	local junk = Instance.new("Folder")
	junk.Name = "PerformanceJunk"
	junk.Parent = stats
	local players = E.game:GetService("Players")
	local other = Instance.new("Player")
	other.Name = "Other"
	other.Parent = players
	local backpack = Instance.new("Backpack")
	backpack.Parent = other
	local sword = Instance.new("Tool")
	sword.Name = "Sword"
	sword.Parent = backpack
	local handle = Instance.new("Part")
	handle.Name = "Handle"
	handle.Parent = sword
	local ls = Instance.new("Folder")
	ls.Name = "leaderstats"
	ls.Parent = other
	local cash = Instance.new("IntValue")
	cash.Name = "Cash"
	cash.Parent = ls
	local data = E.save(nil, {})
	local place = roblox.deserializePlace(data)
	local saved = place:GetService("ServerStorage"):FindFirstChild("SleepySaves")
	check(not findNamed(place, "PerformanceJunk"), "the Stats service was saved")
	local op = saved:FindFirstChild("OtherPlayers")
	check(op and op:FindFirstChild("Other"), "other players weren't saved")
	check(op.Other:FindFirstChild("Backpack") and op.Other.Backpack:FindFirstChild("Sword")
		and op.Other.Backpack.Sword:FindFirstChild("Handle"), "the other player's tool is missing")
	check(op.Other:FindFirstChild("leaderstats") and op.Other.leaderstats:FindFirstChild("Cash"), "leaderstats missing")
	-- SaveOtherPlayers = false
	local E2 = newEnv()
	local o2 = Instance.new("Player")
	o2.Name = "Other"
	o2.Parent = E2.game:GetService("Players")
	local f = Instance.new("Folder")
	f.Name = "leaderstats"
	f.Parent = o2
	local place2 = roblox.deserializePlace((E2.save(nil, { SaveOtherPlayers = false })))
	check(not place2:GetService("ServerStorage").SleepySaves:FindFirstChild("OtherPlayers"), "SaveOtherPlayers = false still saved them")
end)

test("without a working gethiddenproperty, UGCValidationService reads hidden properties", function()
	local green = Color3.new(0, 1, 0)
	local on, calls = true, 0
	roblox.implementMethod("UGCValidationService", "GetPropertyValue", function(_, _inst, name)
		calls += 1
		return if on and name == "Color3uint8" then green else nil
	end)
	-- the test executor has no gethiddenproperty: "auto" uses it
	local E = newEnv()
	local root = build(E.workspace)
	local part = root:FindFirstChildWhichIsA("BasePart", true)
	local data, _, logs = E.save(root, {})
	local saved = findNamed(roblox.deserializeModel(data)[1], part.Name)
	check(saved and saved.Color == green, "the UGCValidationService value wasn't used")
	check(findLog(logs, "UGCValidationService is used"), "not logged")
	-- a working gethiddenproperty: "auto" leaves it out
	calls = 0
	local E2 = newEnv()
	E2.save(build(E2.workspace), { Env = { gethiddenproperty = function(_, name)
		return if name == "StreamingEnabled" then false else nil
	end } })
	check(calls == 0, "used although gethiddenproperty works")
	-- UseUGCValidation = false
	local E3 = newEnv()
	E3.save(build(E3.workspace), { UseUGCValidation = false })
	check(calls == 0, "used although UseUGCValidation = false")
	on = false -- later tests get nil from it
end)

test("scripts from published assets get their original source, server Scripts too", function()
	local E = newEnv()
	local function car(sources)
		local m = Instance.new("Model")
		m.Name = "Car"
		local body = Instance.new("Part")
		body.Name = "Body"
		body.Parent = m
		for _, spec in { { "Script", "Engine", body }, { "LocalScript", "Ui", m }, { "LocalScript", "Hud", m } } do
			local sc = Instance.new(spec[1])
			sc.Name = spec[2]
			sc.Source = sources[spec[2]]
			sc.Parent = spec[3]
		end
		return m
	end
	-- the asset as published, with comments the decompiler can't bring back
	Env.assets[123456] = function()
		return car({ Engine = "-- original engine\nprint('vroom')", Ui = "-- original ui", Hud = "-- original hud" })
	end
	-- the game's copy: a server Script (no bytecode on the client), a script the decompiler fails on, and one it can do
	local live = car({ Engine = "", Ui = "local ui = 1", Hud = "local hud = 2" })
	live.SourceAssetId = 123456
	live.Parent = E.workspace
	local env = {
		getscriptbytecode = function(scr)
			return if scr.ClassName == "Script" then "" else "bytecode:" .. scr.Source
		end,
		decompile = function(scr)
			if scr.Name == "Ui" then
				error("Bytecode version (12) unhandled")
			end
			return scr.Source
		end,
	}
	local data, result = E.save(live, { Env = env })
	local copy = roblox.deserializeModel(data)[1]
	check(string.find(copy.Body.Engine.Source, "-- original engine", 1, true), "the server Script wasn't recovered")
	check(string.find(copy.Body.Engine.Source, "asset 123456", 1, true), "no note about where it came from")
	check(string.find(copy.Ui.Source, "-- original ui", 1, true), "the failed script wasn't recovered")
	check(copy.Hud.Source == "local hud = 2", "a script that decompiled fine was replaced")
	check(result.scripts.fromAssets == 2, "fromAssets = " .. tostring(result.scripts.fromAssets))
	data = E.save(live, { Env = env, RecoverScriptsFromAssets = "prefer" })
	copy = roblox.deserializeModel(data)[1]
	check(string.find(copy.Hud.Source, "-- original hud", 1, true), "\"prefer\" didn't use the asset")
	data = E.save(live, { Env = env, RecoverScriptsFromAssets = false })
	copy = roblox.deserializeModel(data)[1]
	check(not string.find(copy.Body.Engine.Source, "original", 1, true), "RecoverScriptsFromAssets = false still recovered")
end)

test("SourceCache, USSI's other option names, dictionary lists, CopyToClipboard", function()
	local E = newEnv()
	local root = build(E.workspace)
	local clip
	local data = E.save(root, {
		SourceCache = { [root.Module] = "return 'from SourceCache'" },
		Blacklist = { Beam = true }, -- USSI's name for IgnoreList, as a dictionary
		EmbedBytecode = false,
		CopyToClipboard = true,
		Env = { setrbxclipboard = function(d)
			clip = d
		end },
	})
	local copy = roblox.deserializeModel(data)[1]
	check(copy.Module.Source == "return 'from SourceCache'", "SourceCache wasn't used")
	check(not copy.Base:FindFirstChildOfClass("Beam"), "Blacklist = { Beam = true } didn't ignore Beams")
	check(clip == data, "the clipboard didn't get the file")
end)

test("report.json lists what couldn't be saved", function()
	local E = newEnv()
	local root = build(E.workspace)
	local fsEnv, files = fakeFiles()
	fsEnv.decompile = function(scr)
		if scr.Name == "Client" then
			error("Bytecode version (12) unhandled")
		end
		return scr.Source
	end
	E.save(root, { Env = fsEnv, WriteReport = true, RecoverScriptsFromAssets = false })
	local reportText
	for path, text in files do
		if string.find(path, "report%.json$") then
			reportText = text
		end
	end
	check(reportText, "no report.json")
	local report = require("@lune/serde").decode("json", reportText)
	local p = report.problems
	check(p and p.scriptsFailedTotal == 1, "scriptsFailedTotal " .. tostring(p and p.scriptsFailedTotal))
	check(string.find(p.scriptsFailed[1].path, "Client", 1, true), "the failed script isn't named")
	check(string.find(p.scriptsFailed[1].reason, "unhandled", 1, true), "the reason is missing")
	check(type(p.propertiesUnread) == "table", "no property list")
	check(type(report.timings) == "table" and report.timings.write, "no timings")
end)

test("saveinstance.luau runs the usual USSI snippet", function()
	local E = newEnv()
	local root = build(E.workspace)
	Env.http["https://raw.githubusercontent.com/xelasleepi/SleepySaves/main/saveinstance.luau"] = fs.readFile("saveinstance.luau")
	Env.http["https://raw.githubusercontent.com/xelasleepi/SleepySaves/main/sleepysaves.luau"] = SOURCE
	local got
	-- USSI's Callback receives the file contents; the test hooks go in Env as usual
	local opts = E.options({ Callback = function(data)
		got = data
	end, timeout = 15, SaveBytecode = true, Env = { capture = false } })
	-- the snippet from USSI's README, with only the repo URL changed
	local Params = { RepoURL = "https://raw.githubusercontent.com/xelasleepi/SleepySaves/main/", SSI = "saveinstance" }
	local synsaveinstance = E.env.loadstring(E.game:HttpGet(Params.RepoURL .. Params.SSI .. ".luau", true), Params.SSI)()
	synsaveinstance(root, opts)
	check(type(got) == "string", "Callback got no data")
	local copy = roblox.deserializeModel(got)[1]
	check(copy.Name == root.Name and #copy:GetDescendants() == #root:GetDescendants(), "the model came through")
end)

test("the old ssi.luau link still runs Sleepy Saves", function()
	local E = newEnv()
	local root = build(E.workspace)
	Env.http["https://raw.githubusercontent.com/xelasleepi/SleepySaves/main/sleepysaves.luau"] = SOURCE
	local opts, state = E.options({})
	-- what an old snippet does: loadstring(game:HttpGet(".../ssi.luau"))(target, options)
	local result = E.env.loadstring(fs.readFile("ssi.luau"), "ssi")(root, opts)
	check(type(state.captured) == "string" and result and result.format, "nothing was saved")
	check(#roblox.deserializeModel(state.captured)[1]:GetDescendants() == #root:GetDescendants(), "the model came through")
	check(findLog(state.logs, "Sleepy Saves 1."), "it didn't run Sleepy Saves")
end)

test("unknown option names are warned about", function()
	local E = newEnv()
	local root = build(E.workspace)
	local _, _, logs = E.save(root, { Formatt = "xml", decompiletimeout = 5 })
	local warning
	for _, l in logs do
		if string.find(l, "unknown option", 1, true) then
			warning = l
		end
	end
	check(warning and string.find(warning, "Formatt", 1, true), "no warning for Formatt")
	check(not string.find(warning, "decompiletimeout", 1, true), "a known name in other case was reported")
end)

print(("\n%d passed, %d failed"):format(passed, failed))
if failed > 0 then
	process.exit(1)
end
