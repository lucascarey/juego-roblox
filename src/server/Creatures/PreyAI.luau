--!strict
-- Presas cobardes (Saltón y Hociquín, Lucas 2026-12-04): fauna chica que no ataca nunca. Escapa de cualquier
-- criatura más grande que ella (de otra especie) y de los jugadores, también humanos. Es un módulo aparte para no
-- tocar los temperamentos de CreatureAI: la IA general solo le pregunta acá si tiene que huir y hacia dónde.
--
-- Cómo huye (conducta de presa real):
--   - Suma los peligros cercanos pesados por cercanía y corre en contra de todos a la vez (no hacia otro).
--   - Si el peligro está a media distancia y quieto, se queda alerta mirándolo ("Alerta"); si se acerca o corre,
--     escapa. Muy cerca escapa siempre.
--   - Zigzaguea: cada tanto cambia un poco el rumbo (difícil de atrapar para una cazadora).
--   - Esquiva el agua: si el rumbo la mete en el lago, gira hacia un costado.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ZooBounds = require(ReplicatedStorage.Shared.World.ZooBounds)

local PreyAI = {}

PreyAI.STYLE = "Cobarde"

local BIGGER = 1.15 -- "más grande": su caja mide al menos esto más que la de la presa
local ALERT_K = 1.0 -- hasta perception: alerta
local FLEE_K = 0.6 -- más cerca que perception * FLEE_K: huye aunque el otro esté quieto

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function sizeOf(m: Model): number
	local size = m:GetExtentsSize()
	return math.max(size.X, size.Z)
end

-- Tamaño cacheado por modelo (GetExtentsSize recorre todas las piezas): las criaturas crecen despacio.
local sizeCache: { [Model]: { s: number, at: number } } = setmetatable({}, { __mode = "k" }) :: any
local function cachedSize(m: Model): number
	local now = os.clock()
	local c = sizeCache[m]
	if not c or now - c.at > 5 then
		c = { s = sizeOf(m), at = now }
		sizeCache[m] = c
	end
	return (c :: { s: number, at: number }).s
end

export type Danger = {
	away: Vector3, -- hacia dónde escapar (unitario, plano)
	nearest: Model, -- el peligro más cercano
	dist: number,
	urgent: boolean, -- se acerca, corre, está muy cerca o la atacó
}

local function alive(m: Model): boolean
	if m:GetAttribute("Muerta") then
		return false
	end
	local hum = m:FindFirstChildOfClass("Humanoid")
	if hum then
		return hum.Health > 0
	end
	local vida = m:GetAttribute("Vida") :: number?
	return vida == nil or vida > 0
end

-- Peligros alrededor de la presa. creatures: todas las criaturas (lista cacheada de CreatureAI).
-- attacker: quien la atacó hace poco (huye de él aunque sea más chico).
function PreyAI.danger(model: Model, range: number, creatures: { Model }, attacker: Model?): Danger?
	local root = model.PrimaryPart
	if not root then
		return nil
	end
	local pos = root.Position
	local mySize = cachedSize(model)
	local mySpecies = model:GetAttribute("Species")
	local sum = Vector3.zero
	local nearest: Model? = nil
	local nearestD = math.huge
	local urgent = false
	local function consider(m: Model, d: number, r: BasePart, forced: boolean)
		if d > range and not forced then
			return
		end
		local w = 1 / math.max(d, 1)
		local off = flat(pos - r.Position)
		if off.Magnitude > 0.05 then
			sum += off.Unit * w
		end
		if d < nearestD then
			nearest, nearestD = m, d
		end
		-- Se le viene encima: velocidad hacia la presa.
		local v = flat(r.AssemblyLinearVelocity)
		local closing = if off.Magnitude > 0.05 then v:Dot(off.Unit) else 0
		if forced or d < range * FLEE_K or closing > 3 or v.Magnitude > 14 then
			urgent = true
		end
	end
	-- Jugadores: humanos y criaturas (todos más grandes que una presa chica).
	for _, p in Players:GetPlayers() do
		local ch = p.Character
		local r = ch and ch.PrimaryPart
		if ch and r and alive(ch) then
			local d = flat(r.Position - pos).Magnitude
			-- Agazapada (Grieta acechando) se nota a menos distancia.
			local k = if ch:GetAttribute("Agazapado") then 1.8 else 1
			consider(ch, d * k, r, ch == attacker)
		end
	end
	-- NPC: las de otra especie más grandes que ella.
	for _, m in creatures do
		if m ~= model and m.Parent and m:GetAttribute("Species") ~= mySpecies and not m:FindFirstChild("Capa1") then
			local r = m.PrimaryPart
			if r and alive(m) and m:GetAttribute("Postura") ~= "Enterrado" then
				local d = flat(r.Position - pos).Magnitude
				if (d < range or m == attacker) and (m == attacker or cachedSize(m) > mySize * BIGGER) then
					local k = if m:GetAttribute("Agazapado") then 1.8 else 1
					consider(m, d * k, r, m == attacker)
				end
			end
		end
	end
	if not nearest then
		return nil
	end
	local away = if sum.Magnitude > 1e-4 then sum.Unit else -flat(root.CFrame.LookVector).Unit
	return { away = away, nearest = nearest :: Model, dist = nearestD, urgent = urgent }
end

-- ¿Hay agua en ese punto? (rayo al terreno: el lago es agua sobre el fondo)
local waterParams = RaycastParams.new()
waterParams.FilterType = Enum.RaycastFilterType.Include
waterParams.IgnoreWater = false
waterParams.FilterDescendantsInstances = { workspace.Terrain }
local function isWater(p: Vector3): boolean
	local hit = workspace:Raycast(p + Vector3.new(0, 40, 0), Vector3.new(0, -120, 0), waterParams)
	return hit ~= nil and hit.Material == Enum.Material.Water
end

-- Punto de escape: en contra del peligro, con zigzag, sin meterse al agua. dist: cuánto adelante apunta.
function PreyAI.fleeTarget(pos: Vector3, away: Vector3, dist: number, zig: number): Vector3
	-- Zigzag: el signo cambia cada medio segundo (zig lo da el reloj de la presa) y el ángulo es chico.
	local base = math.atan2(away.X, away.Z) + zig
	local best = pos + away * dist
	for _, extra in { 0, 0.6, -0.6, 1.2, -1.2, 1.9, -1.9 } do
		local a = base + extra
		local dir = Vector3.new(math.sin(a), 0, math.cos(a))
		local p = pos + dir * dist
		-- Ni al agua ni contra el borde del zoo (quedaría acorralada mirando la pared).
		if ZooBounds.clamp(p, 8) == p and not isWater(p) and not isWater(pos + dir * dist * 0.5) then
			return p
		end
		best = p
	end
	return best
end

-- Ángulo de zigzag para este momento: alterna lados cada 0.6-0.9 s.
function PreyAI.zig(now: number, seed: number): number
	local slot = math.floor((now + seed) / 0.75)
	local side = if slot % 2 == 0 then 1 else -1
	return side * 0.35
end

return PreyAI
