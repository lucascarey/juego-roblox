--!strict
-- Salto con agarre (Grieta, clic derecho; pedido de Lucas 2026-12-02):
--   - Mantener clic derecho carga una barra (atributo Cargando: la cola se mece tomando impulso).
--   - Al soltar salta hacia adelante con las patas adelante; la distancia depende de la carga. El salto lo
--     hace el cliente (es dueño de la física de su personaje) y avisa con "Abalanzarse".
--   - Durante el vuelo, el primer enemigo que se cruza recibe el golpe y Grieta queda clavada encima con
--     las dos patas (WeldConstraint a su cuerpo). Desde ahí muerde con clic izquierdo.
--   - Clic derecho de nuevo: se suelta. La víctima se la saca de encima corriendo, girando o atacando:
--     con todo a la vez dura ~1 s, solo corriendo ~2.5 s (Lucas: no más de 2-3 s).

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local SpeciesStats = require(ReplicatedStorage.Shared.Creatures.SpeciesStats)
local CreatureCombat = require(script.Parent.CreatureCombat)

local Pounce = {}

local FLIGHT = 1.25 -- segundos en que el salto puede agarrar a alguien (incluye un poco después de caer)

type Latch = {
	attacker: Model,
	victim: Model,
	weld: WeldConstraint,
	struggle: number,
	prevPos: Vector3,
	prevYaw: number,
	since: number,
}
local latches: { [Model]: Latch } = {}
local flights: { [Model]: { until_: number, k: number, name: string, hit: boolean } } = {}

local function bodyOf(m: Model): BasePart?
	return (m:FindFirstChild("Rear") or m.PrimaryPart) :: BasePart?
end

local function lengthOf(m: Model): number
	local rear = m:FindFirstChild("Rear") :: BasePart?
	local chest = m:FindFirstChild("Chest") :: BasePart?
	return (if rear then rear.Size.Z else 2) + (if chest then chest.Size.Z else 2)
end

local function yawOf(cf: CFrame): number
	local look = cf.LookVector
	return math.atan2(-look.X, -look.Z)
end

function Pounce.isLatched(m: Model): boolean
	return latches[m] ~= nil
end

function Pounce.victimOf(m: Model): Model?
	local l = latches[m]
	return l and l.victim
end

-- Suelta el agarre. push: empujón del cliente al caer (lo aplica él, que es dueño de la física).
function Pounce.release(attacker: Model)
	local l = latches[attacker]
	if not l then
		return
	end
	latches[attacker] = nil
	l.weld:Destroy()
	local root = attacker.PrimaryPart
	if root then
		root.Massless = false
	end
	attacker:SetAttribute("Agarrado", nil)
	l.victim:SetAttribute("AgarradoPor", nil)
	local presa = attacker:FindFirstChild("Presa")
	if presa then
		presa:Destroy()
	end
end

-- Agarra a la víctima: Grieta queda al costado de su lomo, mirando hacia su cuerpo, con las patas clavadas.
local function latch(attacker: Model, victim: Model, attackerName: string, k: number)
	local root = attacker.PrimaryPart :: BasePart
	local body = bodyOf(victim)
	if not body then
		return
	end
	local stats = SpeciesStats.get(attacker:GetAttribute("Species") :: string? or "")
	local scale = SpeciesStats.ageScale(attacker:GetAttribute("Age") :: number? or 1)
	-- Golpe del impacto (más fuerte cuanto más cargado) y aviso a la IA.
	local dmg = (if stats and stats.damage and stats.damage.Abalanzarse then stats.damage.Abalanzarse else 12)
		* scale
		* (0.5 + 0.5 * k)
	local tStats = SpeciesStats.get(victim:GetAttribute("Species") :: string? or "")
	dmg *= if tStats and tStats.armor then tStats.armor else 1
	CreatureCombat.damage(victim, dmg)
	victim:SetAttribute("AtacadoPor", attackerName)
	victim:SetAttribute("AtacadoEn", os.clock())
	victim:SetAttribute("Golpe", os.clock()) -- sangre en el cliente
	if stats and stats.diet == "Carne" then
		CreatureCombat.feed(attacker, 0.1)
	end

	-- Al costado del lomo, del lado por donde llegó, mirando hacia el centro del cuerpo.
	local bp = body.Position
	local from = (root.Position - bp) * Vector3.new(1, 0, 1)
	local dir = if from.Magnitude > 0.05 then from.Unit else -body.CFrame.LookVector
	local half = math.max(body.Size.X, body.Size.Z) * 0.45
	local pos = bp + dir * (half + root.Size.Z * 0.35) + Vector3.new(0, body.Size.Y * 0.35, 0)
	root.CFrame = CFrame.lookAt(pos, pos - dir)
	root.AssemblyLinearVelocity = Vector3.zero
	root.Massless = true -- no arrastra a la víctima con su peso
	local weld = Instance.new("WeldConstraint")
	weld.Name = "Agarre"
	weld.Part0 = body
	weld.Part1 = root
	weld.Parent = root
	attacker:SetAttribute("Agarrado", victim.Name)
	-- El combate muerde a la presa directamente (sin mirar distancias) mientras está agarrada.
	local presa = Instance.new("ObjectValue")
	presa.Name = "Presa"
	presa.Value = victim
	presa.Parent = attacker
	victim:SetAttribute("AgarradoPor", attacker.Name)
	local vroot = victim.PrimaryPart :: BasePart
	latches[attacker] = {
		attacker = attacker,
		victim = victim,
		weld = weld,
		struggle = 0,
		prevPos = vroot.Position,
		prevYaw = yawOf(vroot.CFrame),
		since = os.clock(),
	}
end

-- El cliente ya saltó: durante el vuelo se busca a quién agarrar.
function Pounce.start(attacker: Model, attackerName: string, k: number)
	if latches[attacker] then
		return
	end
	k = math.clamp(k, 0, 1)
	attacker:SetAttribute("Cargando", nil)
	attacker:SetAttribute("Accion", "Abalanzarse")
	local id = (attacker:GetAttribute("AccionId") :: number? or 0) + 1
	attacker:SetAttribute("AccionId", id)
	flights[attacker] = { until_ = os.clock() + FLIGHT, k = k, name = attackerName, hit = false }
	task.delay(FLIGHT + 0.2, function()
		if attacker:GetAttribute("AccionId") == id and attacker:GetAttribute("Accion") == "Abalanzarse" then
			attacker:SetAttribute("Accion", nil)
		end
	end)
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

-- Candidatos: criaturas (IA y jugadores) que no son de su grupo.
-- Antes medía desde el centro del lomo (Rear) de la víctima con un radio chico: contra cuerpos largos
-- (Musgo, Vigía) o altos casi nunca enganchaba aunque Grieta cayera encima del cuello o del pecho
-- (Lucas 2026-12-03). Ahora mide desde el hocico y el pecho de Grieta hasta la caja entera de la víctima.
local function findTarget(attacker: Model): Model?
	local root = attacker.PrimaryPart :: BasePart
	local len = lengthOf(attacker)
	local look = root.CFrame.LookVector
	local probes = { root.Position + look * len * 0.45, root.Position, root.Position + Vector3.new(0, -len * 0.25, 0) }
	local reach = 1.2 + len * 0.2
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
		if d < reach and d < bestD then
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

RunService.Heartbeat:Connect(function(dt)
	local now = os.clock()
	for attacker, f in flights do
		if now > f.until_ or not attacker.Parent then
			flights[attacker] = nil
		elseif not f.hit then
			local target = findTarget(attacker)
			if target then
				f.hit = true
				flights[attacker] = nil
				latch(attacker, target, f.name, f.k)
			end
		end
	end
	for attacker, l in latches do
		local victim = l.victim
		local vroot = victim.PrimaryPart
		local vhum = victim:FindFirstChildOfClass("Humanoid")
		local ahum = attacker:FindFirstChildOfClass("Humanoid")
		if
			not attacker.Parent
			or not victim.Parent
			or not vroot
			or (vhum and vhum.Health <= 0)
			or not CreatureCombat.alive(victim)
			or (ahum and ahum.Health <= 0)
			or not l.weld.Parent
		then
			Pounce.release(attacker)
			continue
		end
		-- Forcejeo: correr, girar y atacar suman. Con todo junto se suelta en ~1 s; solo corriendo ~2.5 s.
		local pos = vroot.Position
		local speed = ((pos - l.prevPos) * Vector3.new(1, 0, 1)).Magnitude / math.max(dt, 1e-3)
		local yaw = yawOf(vroot.CFrame)
		local dyaw = math.abs((yaw - l.prevYaw + math.pi) % (2 * math.pi) - math.pi) / math.max(dt, 1e-3)
		l.prevPos, l.prevYaw = pos, yaw
		local vstats = SpeciesStats.get(victim:GetAttribute("Species") :: string? or "")
		local sprint = if vstats then vstats.sprint * 0.6 else 16
		local attacking = CreatureCombat.TIMING[victim:GetAttribute("Accion") :: string? or ""] ~= nil
		local rate = math.clamp(speed / sprint, 0, 1) * 0.4
			+ math.clamp(dyaw / 2.5, 0, 1) * 0.3
			+ (if attacking then 0.35 else 0)
		l.struggle += rate * dt
		if l.struggle >= 1 then
			Pounce.release(attacker)
		end
	end
end)

return Pounce
