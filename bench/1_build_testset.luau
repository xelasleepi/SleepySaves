-- Build test objects covering every value type
local old = workspace:FindFirstChild("SSI_BinTest") if old then old:Destroy() end
local F = Instance.new("Folder") F.Name = "SSI_BinTest" F.Parent = workspace
local rig = Instance.new("Model") rig.Name = "Rig" rig.Parent = F
local torso = Instance.new("Part") torso.Name = "Torso" torso.Size = Vector3.new(2, 2, 1) torso.CFrame = CFrame.new(0, 300, 0) * CFrame.Angles(0.3, 0.7, -0.2) torso.Parent = rig
local head = Instance.new("Part") head.Name = "Head" head.Shape = Enum.PartType.Ball head.Size = Vector3.new(1.5, 1.5, 1.5) head.CFrame = CFrame.new(0, 302, 0) * CFrame.Angles(0, math.rad(90), 0) head.Parent = rig
rig.PrimaryPart = torso
rig.WorldPivot = CFrame.new(5, 6, 7) * CFrame.Angles(0, 1, 0)
local m6 = Instance.new("Motor6D") m6.Name = "Neck" m6.Part0 = torso m6.Part1 = head m6.C0 = CFrame.new(0, 1, 0) * CFrame.Angles(0.1, 0.2, 0.3) m6.Parent = torso
local wc = Instance.new("WeldConstraint") wc.Part0 = torso wc.Part1 = head wc.Parent = torso
local a = Instance.new("Part") a.Name = "A" a.Anchored = true a.Material = Enum.Material.Neon a.Color = Color3.fromRGB(12, 200, 99)
a.CustomPhysicalProperties = PhysicalProperties.new(0.5, 0.3, 0.2, 1.5, 2.5, 0.7)
a.CFrame = CFrame.new(10, 300, 10) * CFrame.Angles(0, math.rad(180), math.rad(90))
a:SetAttribute("Speed", 12.5) a:SetAttribute("Name", "hi \0 there") a:SetAttribute("On", true) a:SetAttribute("Tint", Color3.new(1, 0.5, 0))
a:SetAttribute("Spot", Vector3.new(1, 2, 3)) a:SetAttribute("Where", CFrame.new(1, 2, 3) * CFrame.Angles(0.5, 0, 0)) a:SetAttribute("Seq", NumberSequence.new(0, 1))
a:AddTag("Alpha") a:AddTag("Beta")
a.Parent = F
local b = Instance.new("Part") b.Name = "B" b.CustomPhysicalProperties = PhysicalProperties.new(0.9, 0.1, 0.4, 1, 1) b.Parent = F
local p1 = Instance.new("Part") p1.Size = Vector3.new(4, 4, 4) p1.Position = Vector3.new(0, 320, 0) p1.Parent = workspace
local p2 = Instance.new("Part") p2.Size = Vector3.new(2, 6, 2) p2.Position = Vector3.new(1, 320, 0) p2.Parent = workspace
local u = p1:UnionAsync({ p2 }) u.Name = "TestUnion" u.Parent = F p1:Destroy() p2:Destroy()
local mp = Instance.new("MeshPart") mp.Name = "MP" mp.Parent = F
local att0 = Instance.new("Attachment") att0.Name = "Att0" att0.Position = Vector3.new(0, 1, 0) att0.Parent = a
local att1 = Instance.new("Attachment") att1.Name = "Att1" att1.Parent = b
local beam = Instance.new("Beam") beam.Attachment0 = att0 beam.Attachment1 = att1 beam.Color = ColorSequence.new(Color3.new(1, 0, 0), Color3.new(0, 0, 1)) beam.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.2, 0.1), NumberSequenceKeypoint.new(1, 0.9) }) beam.Parent = a
local pe = Instance.new("ParticleEmitter") pe.Lifetime = NumberRange.new(1.5, 3.25) pe.Rate = 33 pe.Texture = "rbxassetid://123456" pe.Size = NumberSequence.new(2, 5) pe.Parent = a
local fire = Instance.new("Fire") fire.Heat = 17 fire.Size = 8 fire.Parent = b
local smoke = Instance.new("Smoke") smoke.Opacity = 0.4 smoke.RiseVelocity = 3 smoke.Parent = b
local iv = Instance.new("IntValue") iv.Name = "Big" iv.Value = 2 ^ 40 + 5 iv.Parent = F
local iv2 = Instance.new("IntValue") iv2.Name = "Neg" iv2.Value = -123456789012 iv2.Parent = F
local nv = Instance.new("NumberValue") nv.Value = 1 / 3 nv.Parent = F
local bcv = Instance.new("BrickColorValue") bcv.Value = BrickColor.new("Really red") bcv.Parent = F
local cfv = Instance.new("CFrameValue") cfv.Value = CFrame.new(1, 2, 3) * CFrame.Angles(1, 2, 3) cfv.Parent = F
local c3v = Instance.new("Color3Value") c3v.Value = Color3.new(0.1, 0.2, 0.3) c3v.Parent = F
local v3v = Instance.new("Vector3Value") v3v.Value = Vector3.new(-1.5, 1e6, 0.001) v3v.Parent = F
local rv = Instance.new("RayValue") rv.Value = Ray.new(Vector3.new(1, 2, 3), Vector3.new(4, 5, 6)) rv.Parent = F
local ov = Instance.new("ObjectValue") ov.Name = "Value" ov.Value = head ov.Parent = F
local ov2 = Instance.new("ObjectValue") ov2.Name = "Outside" ov2.Value = workspace.Terrain ov2.Parent = F
local sv = Instance.new("StringValue") sv.Value = "line1\nline2 <xml> & ]]> \"q\"" sv.Parent = F
local sg = Instance.new("ScreenGui") sg.Parent = F
local fr = Instance.new("Frame") fr.Size = UDim2.new(0.5, 10, 0.25, -20) fr.Position = UDim2.fromOffset(-5, 7) fr.Parent = sg
local uc = Instance.new("UICorner") uc.CornerRadius = UDim.new(0.2, 8) uc.Parent = fr
local il = Instance.new("ImageLabel") il.Image = "rbxassetid://777" il.SliceCenter = Rect.new(1, 2, 30, 40) il.ScaleType = Enum.ScaleType.Slice il.Parent = fr
local tl = Instance.new("TextLabel") tl.Text = "Hello ]]> world" tl.FontFace = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Bold, Enum.FontStyle.Italic) tl.Parent = fr
local gr = Instance.new("UIGradient") gr.Offset = Vector2.new(0.25, -0.5) gr.Color = ColorSequence.new(Color3.new(1, 1, 0), Color3.new(0, 1, 1)) gr.Rotation = 45 gr.Parent = fr
local h = Instance.new("Handles") h.Faces = Faces.new(Enum.NormalId.Top, Enum.NormalId.Left) h.Parent = F
local ah = Instance.new("ArcHandles") ah.Axes = Axes.new(Enum.Axis.X, Enum.Axis.Z) ah.Parent = F
local d = Instance.new("Decal") d.Texture = "rbxassetid://4242" d.Face = Enum.NormalId.Back d.Parent = a
local snd = Instance.new("Sound") snd.SoundId = "rbxassetid://999" snd.Volume = 0.7 snd.Parent = a
local spawn = Instance.new("SpawnLocation") spawn.TeamColor = BrickColor.new("Bright blue") spawn.Anchored = true spawn.Position = Vector3.new(0, 400, 0) spawn.Parent = F
local hum = Instance.new("Humanoid") hum.MaxHealth = 250 hum.Health = 120 hum.Parent = rig
local ls = Instance.new("LocalScript") ls.Source = "print('local script')\n-- ]]> edge" ls.Parent = F
local ms = Instance.new("ModuleScript") ms.Source = "return { x = 1 }" ms.Parent = F
local scr = Instance.new("Script") scr.RunContext = Enum.RunContext.Client scr.Source = "print('client script')" scr.Parent = F
-- pick a real map chunk with meshes/unions
local best, bestN
for _, c in workspace:GetChildren() do
	if c:IsA("Model") or c:IsA("Folder") then
		local n = #c:GetDescendants()
		if n >= 150 and n <= 2500 and (c:FindFirstChildWhichIsA("MeshPart", true) or c:FindFirstChildWhichIsA("UnionOperation", true)) then
			if not bestN or math.abs(n - 800) < math.abs(bestN - 800) then best, bestN = c, n end
		end
	end
end
_G.SSI_MAP = best
return ("test folder: %d descendants; map chunk: %s (%s descendants)"):format(#F:GetDescendants(), best and best:GetFullName() or "none", tostring(bestN))