--!strict
-- Chispas doradas de los montículos excavables (Lucas 2026-12-10): partículas muy chicas que suben despacio
-- desde el montón y se desvanecen. Se ponen desde el cliente en cada zona (tag ZonaExcavacion), así no hace
-- falta rearmar el zoo. Lejos (> FAR studs) se apagan para no gastar.

local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")

local FAR = 120
local emitters: { [BasePart]: ParticleEmitter } = {}

local function add(zone: Instance)
	if not zone:IsA("BasePart") or emitters[zone] then
		return
	end
	local r = zone:GetAttribute("Radio") :: number? or 4
	-- Una pieza invisible del tamaño del montón (la zona es más ancha que los cubitos) de donde salen.
	local src = Instance.new("Part")
	src.Name = "Chispas"
	src.Anchored = true
	src.CanCollide = false
	src.CanQuery = false
	src.CanTouch = false
	src.Transparency = 1
	src.Size = Vector3.new(r * 1.2, 1.2, r * 1.2)
	src.CFrame = zone.CFrame + Vector3.new(0, 1, 0)
	local e = Instance.new("ParticleEmitter")
	e.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	e.Color = ColorSequence.new(Color3.fromRGB(255, 214, 110), Color3.fromRGB(255, 186, 60))
	e.LightEmission = 0.4
	e.LightInfluence = 0.3
	e.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.06),
		NumberSequenceKeypoint.new(0.5, 0.11),
		NumberSequenceKeypoint.new(1, 0.03),
	})
	-- Aparece suave, se ve y se desvanece.
	e.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.2, 0.15),
		NumberSequenceKeypoint.new(0.7, 0.35),
		NumberSequenceKeypoint.new(1, 1),
	})
	e.Lifetime = NumberRange.new(2.5, 4)
	e.Rate = 5
	e.Speed = NumberRange.new(0.5, 1.1)
	e.SpreadAngle = Vector2.new(15, 15)
	e.EmissionDirection = Enum.NormalId.Top
	e.Acceleration = Vector3.new(0, 0.15, 0)
	e.Drag = 0.4
	e.RotSpeed = NumberRange.new(-40, 40)
	e.Rotation = NumberRange.new(0, 360)
	e.LockedToPart = false
	e.Parent = src
	src.Parent = zone
	emitters[zone] = e
end

for _, z in CollectionService:GetTagged("ZonaExcavacion") do
	add(z)
end
CollectionService:GetInstanceAddedSignal("ZonaExcavacion"):Connect(add)
CollectionService:GetInstanceRemovedSignal("ZonaExcavacion"):Connect(function(z)
	local e = emitters[z :: BasePart]
	if e and e.Parent then
		(e.Parent :: Instance):Destroy()
	end
	emitters[z :: BasePart] = nil
end)

-- Apagar las lejanas (2 veces por segundo).
local acc = 0
RunService.Heartbeat:Connect(function(dt)
	acc += dt
	if acc < 0.5 then
		return
	end
	acc = 0
	local cam = workspace.CurrentCamera
	if not cam then
		return
	end
	local p = cam.CFrame.Position
	for z, e in emitters do
		e.Enabled = (z.Position - p).Magnitude < FAR
	end
end)
