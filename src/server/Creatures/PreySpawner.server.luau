--!strict
-- Presas (Lucas 2026-12-04): Saltón y Hociquín corretean sueltos por el zoo como fauna no jugable. Este script
-- las hace aparecer y mantiene la población: cuando una muere (o la comen), otra aparece al rato en un lugar
-- lejos de los jugadores (nadie la ve aparecer de la nada). Aparecen adultas, con tamaño y color al azar.
-- La IA es la general (CreatureAI) con el temperamento "Cobarde" (PreyAI).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local CreatureBuilder = require(ReplicatedStorage.Shared.Creatures.CreatureBuilder)
local Species = require(ReplicatedStorage.Shared.Creatures.Species)
local SpeciesStats = require(ReplicatedStorage.Shared.Creatures.SpeciesStats)

local POPULATION = { Salton = 6, Hociquin = 6 } -- vivas al mismo tiempo, por especie
local RESPAWN = { 25, 50 } -- segundos hasta reponer una que murió
local MIN_PLAYER_DIST = 70 -- no aparecen a la vista de un jugador cercano
-- Zona: la celda del zoo (ZooBuilder: centro 0,0,80 de 480 x 400) sin el lago del medio (radio ~105 + playa).
local CENTER = Vector3.new(0, 0, 80)
local HALF = Vector3.new(225, 0, 185) -- un poco adentro de ZooBounds (paredes invisibles)
local LAKE_CLEAR = 120

local rng = Random.new()

local groundParams = RaycastParams.new()
groundParams.FilterType = Enum.RaycastFilterType.Include
groundParams.FilterDescendantsInstances = { workspace.Terrain }
groundParams.IgnoreWater = false

local function parentFolder(): Instance
	local zoo = workspace:FindFirstChild("Zoo")
	local crit = zoo and zoo:FindFirstChild("Criaturas")
	if crit then
		return crit
	end
	local f = workspace:FindFirstChild("Presas")
	if not f then
		f = Instance.new("Folder")
		f.Name = "Presas"
		f.Parent = workspace
	end
	return f :: Instance
end

local function farFromPlayers(p: Vector3): boolean
	for _, pl in Players:GetPlayers() do
		local r = pl.Character and pl.Character.PrimaryPart
		if r and ((r.Position - p) * Vector3.new(1, 0, 1)).Magnitude < MIN_PLAYER_DIST then
			return false
		end
	end
	return true
end

-- Un punto de pasto seco al azar en la zona (o nil si no encontró en varios intentos).
local function randomSpot(initial: boolean): Vector3?
	for _ = 1, 30 do
		local x = CENTER.X + rng:NextNumber(-HALF.X, HALF.X)
		local z = CENTER.Z + rng:NextNumber(-HALF.Z, HALF.Z)
		if Vector3.new(x - CENTER.X, 0, z - CENTER.Z).Magnitude > LAKE_CLEAR then
			local hit = workspace:Raycast(Vector3.new(x, 120, z), Vector3.new(0, -260, 0), groundParams)
			if hit and hit.Material ~= Enum.Material.Water then
				local p = hit.Position
				if initial or farFromPlayers(p) then
					return p
				end
			end
		end
	end
	return nil
end

local function alive(m: Instance): boolean
	return m:IsA("Model") and m.Parent ~= nil and not m:GetAttribute("Muerta")
end

local living: { [string]: { Model } } = {}

local function spawnOne(name: string, initial: boolean): boolean
	local def = (Species :: any)[name]
	if not def then
		return false
	end
	local p = randomSpot(initial)
	if not p then
		return false
	end
	local cf = CFrame.new(p) * CFrame.Angles(0, rng:NextNumber(0, 2 * math.pi), 0)
	local model = CreatureBuilder.build(def, cf, { age = 1, size = SpeciesStats.randomSize(name, rng) })
	model:SetAttribute("IA", true)
	model:SetAttribute("Rol", "Solo")
	model:SetAttribute("Presa", true)
	model.Parent = parentFolder()
	table.insert(living[name], model)
	return true
end

local function count(name: string): number
	local list = living[name]
	for i = #list, 1, -1 do
		if not alive(list[i]) then
			table.remove(list, i)
		end
	end
	return #list
end

-- Esperar a que el terreno del zoo exista (los rayos no lo ven en el primer cuadro).
task.wait(3)
for name, n in POPULATION do
	living[name] = {}
	for _ = 1, n do
		spawnOne(name, true)
	end
end

-- Reposición: cada vez que falta una, programa otra para dentro de un rato.
local pending: { [string]: number } = {}
while true do
	task.wait(5)
	for name, n in POPULATION do
		local missing = n - count(name) - (pending[name] or 0)
		for _ = 1, missing do
			pending[name] = (pending[name] or 0) + 1
			task.delay(rng:NextNumber(RESPAWN[1], RESPAWN[2]), function()
				pending[name] -= 1
				if count(name) < n then
					spawnOne(name, false)
				end
			end)
		end
	end
end
