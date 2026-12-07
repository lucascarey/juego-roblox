--!strict
-- Salto de ataque (Grieta). Lucas 2026-12-03: sin enganche, así se simplifica:
--   - Mantener el clic carga una barra (atributo Cargando: la cola se mece tomando impulso).
--   - Al soltar salta hacia adelante; la distancia depende de la carga. El salto lo hace el cliente (es
--     dueño de la física de su personaje) y avisa con "Abalanzarse".
--   - Cae, y al tocar el suelo muerde lo que tenga al alcance del hocico donde cayó (un solo golpe, más
--     fuerte cuanto más cargado). Después el jugador sigue libre: puede irse corriendo.
--   - Antes quedaba soldada encima de la víctima (WeldConstraint) y a veces quedaba metida adentro de
--     Musgo; ya no hay agarre.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local SpeciesStats = require(ReplicatedStorage.Shared.Creatures.SpeciesStats)
local CreatureCombat = require(script.Parent.CreatureCombat)

local Pounce = {}

local MIN_AIR = 0.18 -- antes de esto no cuenta como "cayó" (todavía está despegando)
local MAX_FLIGHT = 1.6 -- si no tocó el suelo en este tiempo, muerde igual donde esté

type Flight = { started: number, k: number, name: string, id: number }
local flights: { [Model]: Flight } = {}

local function bodyOf(m: Model): BasePart?
	return (m:FindFirstChild("Rear") or m.PrimaryPart) :: BasePart?
end

local function lengthOf(m: Model): number
	local rear = m:FindFirstChild("Rear") :: BasePart?
	local chest = m:FindFirstChild("Chest") :: BasePart?
	return (if rear then rear.Size.Z else 2) + (if chest then chest.Size.Z else 2)
end

-- Distancia de un punto a la caja (orientada) de un modelo: 0 si está adentro.
local boxCache: { [Model]: { cf: CFrame, size: Vector3, at: number } } = setmetatable({}, { __mode = "k" }) :: any
local function distToBox(m: Model, p: Vector3): number
	local now = os.clock()
	local c = boxCache[m]
	if not c or now - c.at > 0.1 then
		local cf, size = m:GetBoundingBox()
		c = { cf = cf, size = size, at = now }
		boxCache[m] = c
	end
	local cc = c :: { cf: CFrame, size: Vector3, at: number }
	local rel = cc.cf:PointToObjectSpace(p)
	local half = cc.size / 2
	local d = Vector3.new(
		math.max(math.abs(rel.X) - half.X, 0),
		math.max(math.abs(rel.Y) - half.Y, 0),
		math.max(math.abs(rel.Z) - half.Z, 0)
	)
	return d.Magnitude
end

-- A quién muerde al caer: la criatura (IA o jugador, de otro grupo) más cerca del hocico o del pecho,
-- medida contra su caja entera (cuerpos largos o altos como Musgo y Vigía también cuentan).
local function findTarget(attacker: Model): Model?
	local root = attacker.PrimaryPart :: BasePart
	local len = lengthOf(attacker)
	local look = root.CFrame.LookVector
	local probes = { root.Position + look * len * 0.5, root.Position, root.Position + Vector3.new(0, -len * 0.25, 0) }
	local reach = 2 + len * 0.3 -- generoso: es un solo golpe al caer
	local group = attacker:GetAttribute("Grupo")
	local best, bestD = nil, math.huge
	local function consider(m: Model)
		if m == attacker or not m.Parent or m:GetAttribute("Postura") == "Enterrado" or m:GetAttribute("Muerta") then
			return
		end
		if group and m:GetAttribute("Grupo") == group then
			return
		end
		local body = bodyOf(m)
		if not body or m:FindFirstChild("Capa1") then
			return -- huevos no
		end
		if (body.Position - root.Position).Magnitude > 60 then
			return -- lejos: ni medir
		end
		local d = math.huge
		for _, p in probes do
			d = math.min(d, distToBox(m, p))
		end
		-- Presas chicas: más margen (son diminutas y escapan mientras la Grieta está en el aire).
		local r = if m:GetAttribute("Presa") then reach + 2 + len * 0.5 else reach
		if d < r and d < bestD then
			best, bestD = m, d
		end
	end
	for _, m in CollectionService:GetTagged("Creature") do
		if m:IsA("Model") then
			consider(m)
		end
	end
	for _, p in Players:GetPlayers() do
		local ch = p.Character
		if ch and not CollectionService:HasTag(ch, "Creature") then
			consider(ch)
		end
	end
	return best
end

-- Cayó: muerde lo que tenga adelante (o nada) y queda libre.
local function land(attacker: Model, f: Flight)
	flights[attacker] = nil
	if attacker:GetAttribute("AccionId") ~= f.id or not CreatureCombat.alive(attacker) then
		return
	end
	-- La mordida se ve (animación de Mordisco) aunque no pegue.
	attacker:SetAttribute("Accion", "Mordisco")
	attacker:SetAttribute("AccionId", f.id + 1)
	task.delay(0.45, function()
		if attacker:GetAttribute("AccionId") == f.id + 1 and attacker:GetAttribute("Accion") == "Mordisco" then
			attacker:SetAttribute("Accion", nil)
		end
	end)
	local victim = findTarget(attacker)
	if not victim then
		return
	end
	local stats = SpeciesStats.get(attacker:GetAttribute("Species") :: string? or "")
	local scale = SpeciesStats.ageScale(attacker:GetAttribute("Age") :: number? or 1)
	local dmg = (if stats and stats.damage and stats.damage.Abalanzarse then stats.damage.Abalanzarse else 12)
		* scale
		* (0.5 + 0.5 * f.k)
	local tStats = SpeciesStats.get(victim:GetAttribute("Species") :: string? or "")
	dmg *= if tStats and tStats.armor then tStats.armor else 1
	CreatureCombat.damage(victim, dmg)
	victim:SetAttribute("AtacadoPor", f.name)
	victim:SetAttribute("AtacadoEn", os.clock())
	victim:SetAttribute("Golpe", os.clock()) -- sangre en el cliente
end

-- El cliente ya saltó: al caer, muerde.
function Pounce.start(attacker: Model, attackerName: string, k: number)
	k = math.clamp(k, 0, 1)
	attacker:SetAttribute("Cargando", nil)
	attacker:SetAttribute("Accion", "Abalanzarse")
	local id = (attacker:GetAttribute("AccionId") :: number? or 0) + 1
	attacker:SetAttribute("AccionId", id)
	flights[attacker] = { started = os.clock(), k = k, name = attackerName, id = id }
end

-- Murió o se fue a mitad del salto: se olvida el vuelo.
function Pounce.cancel(attacker: Model)
	flights[attacker] = nil
end

-- ¿Tocó el suelo? FloorMaterial del Humanoid y, por las dudas, un rayo corto hacia abajo (las piezas de
-- las criaturas no se ven con rayos: si cae sobre el lomo de otra, lo resuelve FloorMaterial o el tope).
local groundParams = RaycastParams.new()
groundParams.FilterType = Enum.RaycastFilterType.Exclude
local function landed(attacker: Model, hum: Humanoid): boolean
	if hum.FloorMaterial ~= Enum.Material.Air then
		return true
	end
	local root = attacker.PrimaryPart
	if not root or root.AssemblyLinearVelocity.Y > 1 then
		return false
	end
	groundParams.FilterDescendantsInstances = { attacker }
	local down = root.Size.Y * 0.5 + hum.HipHeight + 1
	return workspace:Raycast(root.Position, Vector3.new(0, -down, 0), groundParams) ~= nil
end

RunService.Heartbeat:Connect(function()
	local now = os.clock()
	for attacker, f in flights do
		local hum = attacker:FindFirstChildOfClass("Humanoid")
		if not attacker.Parent or not hum or hum.Health <= 0 then
			flights[attacker] = nil
			continue
		end
		local air = now - f.started
		if air >= MAX_FLIGHT or (air >= MIN_AIR and landed(attacker, hum)) then
			land(attacker, f)
		end
	end
end)

return Pounce
