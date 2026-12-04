--!strict
-- Paredes invisibles en el borde del zoo (Lucas 2026-12-04): ninguna criatura sale del pasto. Se crean al
-- arrancar (no hace falta rearmar el zoo guardado). No las ven los rayos (CanQuery false): ni el suelo de la
-- animación ni la IA las toman como piso.
-- Solo frenan a los jugadores convertidos en criatura (grupo de colisión "CriaturaJugador"). El humano las
-- atraviesa: aparece afuera, en las estaciones de transformación, y entra caminando (Lucas 2026-12-04: con
-- la pared para todos no se podía llegar a transformarse). Las criaturas IA se frenan con ZooBounds.clamp.

local PhysicsService = game:GetService("PhysicsService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ZooBounds = require(ReplicatedStorage.Shared.World.ZooBounds)

local WALL_GROUP = "LimiteZoo"
local CREATURE_GROUP = "CriaturaJugador"
PhysicsService:RegisterCollisionGroup(WALL_GROUP)
PhysicsService:RegisterCollisionGroup(CREATURE_GROUP)
PhysicsService:CollisionGroupSetCollidable(WALL_GROUP, "Default", false)
PhysicsService:CollisionGroupSetCollidable(WALL_GROUP, CREATURE_GROUP, true)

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
	p.CollisionGroup = WALL_GROUP
	p.Size = w[2]
	p.CFrame = CFrame.new(w[1] + Vector3.new(0, HEIGHT / 2 - 40, 0))
	p.Parent = folder
end
folder.Parent = workspace

-- Personaje criatura (PlayAsCreature le pone el atributo Species): todas sus piezas al grupo que choca.
local function onCharacter(ch: Model)
	if not ch:GetAttribute("Species") then
		return
	end
	for _, d in ch:GetDescendants() do
		if d:IsA("BasePart") then
			d.CollisionGroup = CREATURE_GROUP
		end
	end
	ch.DescendantAdded:Connect(function(d)
		if d:IsA("BasePart") then
			d.CollisionGroup = CREATURE_GROUP
		end
	end)
end

local function onPlayer(p: Player)
	p.CharacterAdded:Connect(function(ch)
		-- El atributo se pone al armar el modelo; esperar un cuadro por si llega después.
		task.defer(onCharacter, ch)
	end)
	if p.Character then
		onCharacter(p.Character)
	end
end
Players.PlayerAdded:Connect(onPlayer)
for _, p in Players:GetPlayers() do
	onPlayer(p)
end
