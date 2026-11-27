-- Rebuilds a file from chunk ModuleScripts exported from Studio. args: <in.rbxm> <out> [b64]
local fs = require("@lune/fs")
local roblox = require("@lune/roblox")
local process = require("@lune/process")
local folder = roblox.deserializeModel(fs.readFile(process.args[1]))[1]
local kids = folder:GetChildren()
table.sort(kids, function(a, b)
	return tonumber(a.Name) < tonumber(b.Name)
end)
local parts = {}
for i, k in kids do
	parts[i] = k.Source
end
local text = table.concat(parts)
if process.args[3] == "b64" then
	local A = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
	local lut = {}
	for i = 1, 64 do
		lut[string.byte(A, i)] = i - 1
	end
	local n = #text
	local src = buffer.fromstring(text)
	local pad = (string.sub(text, -2) == "==" and 2) or (string.sub(text, -1) == "=" and 1) or 0
	local out = buffer.create(n // 4 * 3 - pad)
	local o = 0
	for i = 0, n - 1, 4 do
		local a, b = lut[buffer.readu8(src, i)], lut[buffer.readu8(src, i + 1)]
		local c, d = lut[buffer.readu8(src, i + 2)] or 0, lut[buffer.readu8(src, i + 3)] or 0
		local v = a * 262144 + b * 4096 + c * 64 + d
		buffer.writeu8(out, o, v // 65536)
		if o + 1 < buffer.len(out) then
			buffer.writeu8(out, o + 1, (v // 256) % 256)
		end
		if o + 2 < buffer.len(out) then
			buffer.writeu8(out, o + 2, v % 256)
		end
		o += 3
	end
	fs.writeFile(process.args[2], buffer.tostring(out))
	print("wrote", buffer.len(out), "bytes")
else
	fs.writeFile(process.args[2], text)
	print("wrote", #text, "bytes")
end
