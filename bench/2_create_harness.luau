local old = game.ServerStorage:FindFirstChild("SSI_Harness") if old then old:Destroy() end
local h = Instance.new("ModuleScript")
h.Name = "SSI_Harness"
h.Source = [==[
local SS = game:GetService("SerializationService")
local H = {}
local dump = require(game.ServerStorage.SSI_TestDump)
function H.run(opts)
	local cap
	local o = {
		Mode = "objects", Format = "binary", SkipLoadWait = true, ShowStatus = false, AntiIdle = false,
		RecoverAnimations = false, NativeCopy = false, WriteReport = false, WriteAssetManifest = false,
		Env = {
			capture = function(s) cap = s end,
			readfile = function() return dump end, isfile = function() return true end,
			decompile = function(s) return s.Source end, getscriptbytecode = function(s) return "bc:" .. s.Source end,
		},
	}
	for k, v in opts do o[k] = v end
	_G.SSI_OPTIONS = o
	local t0 = os.clock()
	local ok, r = pcall(require, game.ServerStorage.SSI_Module:Clone())
	_G.SSI_OPTIONS = nil
	if not ok then error(r, 0) end
	return cap, r, os.clock() - t0
end
local function lz4(src, srcOff, srcLen, outLen)
	local dst = buffer.create(outLen)
	local rd, wr = buffer.readu8, buffer.writeu8
	local ip, ie, op = srcOff, srcOff + srcLen, 0
	while ip < ie do
		local token = rd(src, ip) ip += 1
		local lit = token // 16
		if lit == 15 then repeat local x = rd(src, ip) ip += 1 lit += x until x ~= 255 end
		if lit > 0 then buffer.copy(dst, op, src, ip, lit) op += lit ip += lit end
		if ip >= ie then break end
		local offset = buffer.readu16(src, ip) ip += 2
		local ml = token % 16
		if ml == 15 then repeat local x = rd(src, ip) ip += 1 ml += x until x ~= 255 end
		ml += 4
		local mp = op - offset
		for k = 0, ml - 1 do wr(dst, op + k, rd(dst, mp + k)) end
		op += ml
	end
	return dst
end
function H.columns(buf)
	local cols, classes, pos, sstr = {}, {}, 32, {}
	while pos + 16 <= buffer.len(buf) do
		local name = buffer.readstring(buf, pos, 4)
		local clen, ulen = buffer.readu32(buf, pos + 4), buffer.readu32(buf, pos + 8)
		pos += 16
		local data
		if clen == 0 then data = buffer.create(ulen) buffer.copy(data, 0, buf, pos, ulen) pos += ulen
		else data = lz4(buf, pos, clen, ulen) pos += clen end
		if name == "SSTR" then
			local p = 8
			for i = 1, buffer.readu32(data, 4) do p += 16 local l = buffer.readu32(data, p) sstr[i - 1] = buffer.readstring(data, p + 4, l) p += 4 + l end
		elseif name == "INST" then
			local l = buffer.readu32(data, 4)
			classes[buffer.readu32(data, 0)] = { name = buffer.readstring(data, 8, l), n = buffer.readu32(data, 9 + l) }
		elseif name == "PROP" then
			local l = buffer.readu32(data, 4)
			local c = classes[buffer.readu32(data, 0)]
			local pname = buffer.readstring(data, 8, l)
			local ty = buffer.readu8(data, 8 + l)
			local base = 9 + l
			local raw = buffer.readstring(data, base, ulen - base)
			if ty == 0x1C then
				local parts = {}
				for i = 0, c.n - 1 do
					local idx = buffer.readu8(data, base + i) * 16777216 + buffer.readu8(data, base + c.n + i) * 65536 + buffer.readu8(data, base + 2 * c.n + i) * 256 + buffer.readu8(data, base + 3 * c.n + i)
					parts[i + 1] = sstr[idx] or "?"
				end
				raw = table.concat(parts, "|")
			end
			cols[c.name .. "." .. pname] = { ty = ty, raw = raw, n = c.n }
		end
		if name == "END\0" then break end
	end
	return cols
end
H.IGNORE = { UniqueId = true, HistoryId = true, ScriptGuid = true }
function H.compare(origRoots, copyRoots)
	local A = H.columns(SS:SerializeInstancesAsync(origRoots))
	local B = H.columns(SS:SerializeInstancesAsync(copyRoots))
	local diffs, same, total = {}, 0, 0
	for k, va in A do
		local pn = k:match("%.(.+)$")
		if not H.IGNORE[pn] then
			total += 1
			local vb = B[k]
			if not vb then table.insert(diffs, "missing in copy: " .. k)
			elseif vb.ty ~= va.ty then table.insert(diffs, ("type %s: %02x vs %02x"):format(k, va.ty, vb.ty))
			elseif vb.raw ~= va.raw then table.insert(diffs, ("value differs: %s (%d vs %d bytes, %d instances)"):format(k, #va.raw, #vb.raw, va.n))
			else same += 1 end
		end
	end
	for k in B do if not A[k] then table.insert(diffs, "extra in copy: " .. k) end end
	table.sort(diffs)
	return same, total, diffs, A, B
end
function H.roundtrip(objects, opts)
	opts = opts or {}
	opts.Objects = objects
	local bin, r, secs = H.run(opts)
	local okD, copies = pcall(SS.DeserializeInstancesAsync, SS, buffer.fromstring(bin))
	if not okD then return "DESERIALIZE FAILED: " .. tostring(copies) .. " | bytes " .. #bin end
	_G.SSI_COPIES = copies
	local same, total, diffs = H.compare(objects, copies)
	local engineBytes = buffer.len(SS:SerializeInstancesAsync(objects))
	return ("%s %d bytes (engine: %d) in %.2fs; %d instances, %d props; columns identical %d / %d\n%s"):format(
		r.format, #bin, engineBytes, secs, r.instances, r.properties, same, total, table.concat(diffs, "\n"))
end
return H
]==]
h.Parent = game.ServerStorage
return "ok"