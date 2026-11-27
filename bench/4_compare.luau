-- Compares each saved copy against the original, property by property, as the engine itself serializes them.
-- Per instance: a childless engine Clone() of the original and of the copy go through
-- SerializationService:SerializeInstancesAsync, and every property column is compared byte for byte.
-- That covers hidden data too (MeshData, PhysicalConfigData, ChildData, Tags, AttributesSerialize, ...).
local H = require(game.ServerStorage.SSI_Harness)
local SS = game:GetService("SerializationService")
local HttpService = game:GetService("HttpService")

local function flat(roots)
	local list = {}
	for _, r in roots do
		table.insert(list, r)
		for _, d in r:GetDescendants() do table.insert(list, d) end
	end
	return list
end

local function lone(inst)
	local ok, c = pcall(inst.Clone, inst)
	if not ok or typeof(c) ~= "Instance" then
		local okA, was = pcall(function() return inst.Archivable end)
		if not okA then return nil end
		pcall(function() inst.Archivable = true end)
		ok, c = pcall(inst.Clone, inst)
		pcall(function() inst.Archivable = was end)
	end
	if not ok or typeof(c) ~= "Instance" then return nil end
	c:ClearAllChildren()
	return c
end

local function perInstance(origRoots, copyRoots)
	local A, B = flat(origRoots), flat(copyRoots)
	local total, same, kinds, badPairs = 0, 0, {}, 0
	for i, o in A do
		local c = B[i]
		if not c or c.ClassName ~= o.ClassName or c.Name ~= o.Name then
			badPairs += 1
		else
			local oc, cc = lone(o), lone(c)
			if oc and cc then
				local ca = H.columns(SS:SerializeInstancesAsync({ oc }))
				local cb = H.columns(SS:SerializeInstancesAsync({ cc }))
				for k, va in ca do
					if not H.IGNORE[k:match("%.(.+)$")] then
						total += 1
						local vb = cb[k]
						if vb and vb.ty == va.ty and vb.raw == va.raw then
							same += 1
						else
							kinds[k] = (kinds[k] or 0) + 1
						end
					end
				end
				oc:Destroy()
				cc:Destroy()
			end
		end
		if i % 40 == 0 then task.wait() end
	end
	local kl = {}
	for k, n in kinds do table.insert(kl, k .. " x" .. n) end
	table.sort(kl)
	return { values = total, same = same, pct = math.floor(same / total * 10000) / 100, misplaced = badPairs, diffs = kl }
end

local objs = { workspace.SSI_BinTest, _G.SSI_MAP }
local out = {}
for name, folder in { fork = game.ServerStorage:FindFirstChild("SSI_ImpFork"), ours_xml = game.ServerStorage:FindFirstChild("SSI_ImpOurs") } do
	if folder then
		out[name] = perInstance(objs, { folder.SSI_BinTest, folder[_G.SSI_MAP.Name] })
	end
end
local okD, copies = pcall(SS.DeserializeInstancesAsync, SS, buffer.fromstring(_G.SSI_BENCH_OUT.oursBin))
if okD then
	out.ours_binary = perInstance(objs, copies)
end
return HttpService:JSONEncode(out)
