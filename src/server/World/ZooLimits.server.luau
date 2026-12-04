--!strict
-- Paredes invisibles en el borde del zoo (Lucas 2026-12-04): el jugador no puede salir del pasto. Se crean al
-- arrancar (no hace falta rearmar el zoo guardado). No las ven los rayos (CanQuery false): ni el suelo de la
-- animación ni la IA las toman como piso. El punto de aparición pasa adentro, en el borde sur.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ZooBounds = require(ReplicatedStorage.Shared.World.ZooBounds)

local HEIGHT = 200
local THICK = 4

local folder = Instance.new("Folder")
folder.Name = "LimitesZoo"

local c, h = ZooBounds.CENTER, ZooBounds.HALF
local walls = {
	{ Vector3.new(c.X, 0, c.Z - h.Z - THICK / 2), Vector3.new(h.X * 2 + THICK * 2, HEIGHT, THICK) },
	{ Vector3.new(c.X, 0, c.Z + h.Z + THICK / 2), Vector3.new(h.X * 2 + THICK * 2, HEIGHT, THICK) },
	{ Vector3.new(c.X - h.X - THICK / 2, 0, c.Z), Vector3.new(THICK, HEIGHT, h.Z * 2) },
	{ Vector3.new(c.X + h.X + THICK / 2, 0, c.Z), Vector3.new(THICK, HEIGHT, h.Z * 2) },
}
for i, w in walls do
	local p = Instance.new("Part")
	p.Name = "Limite" .. i
	p.Anchored = true
	p.CanCollide = true
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Transparency = 1
	p.Size = w[2]
	p.CFrame = CFrame.new(w[1] + Vector3.new(0, HEIGHT / 2 - 40, 0))
	p.Parent = folder
end
folder.Parent = workspace

-- Aparición adentro del zoo (antes estaba afuera, del lado sur, y ahora quedaría del otro lado de la pared).
local spawn = workspace:FindFirstChildOfClass("SpawnLocation")
if spawn then
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { workspace.Terrain }
	local x, z = c.X, c.Z - h.Z + 12
	local hit = workspace:Raycast(Vector3.new(x, 150, z), Vector3.new(0, -300, 0), params)
	spawn.CFrame = CFrame.new(x, (if hit then hit.Position.Y else 0) + 0.5, z)
end
