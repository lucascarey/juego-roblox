--!strict
-- IA de criaturas NPC (servidor). Cada criatura con el atributo IA = true tiene un "cerebro":
--   - Necesidades: hambre y energía (bajan con el tiempo y más rápido corriendo).
--   - Decide por utilidad: puntúa cada conducta según necesidades, grupo y amenazas, y se queda
--     con la mejor (con un poco de inercia para no cambiar de idea a cada rato).
--   - Grupos (atributo Grupo): familia o manada con un líder (Rol Madre/Lider). Las crías siguen de
--     cerca a la madre, los demás a distancia; si el líder descansa o duerme, el grupo lo imita.
--   - Amenazas: jugadores cerca, o quien la atacó. Crías y jóvenes huyen hacia la madre; la madre
--     defiende a sus crías con coletazo o cabezazo; un adulto solo y herido huye.
--   - Por especie (SpeciesStats.ai): Musgo en familia por el pasto abierto; Grieta en manada nómada que
--     caza al acecho (agazapada, salta sobre lo que pasa); Hermitaño sedentario en colonia que se entierra;
--     Vigía solitaria o con su cría. Sed: van al laguito a tomar agua. Las crías piensan más lento, ven
--     menos y se olvidan antes de quién las atacó; si atacan a uno del grupo, el grupo entero reacciona.
--   - Movimiento: giro limitado, frena en curvas, se separa de los compañeros, esquiva el cerco y
--     sigue el terreno. Solo mueve la Root (anclada); las patas las anima cada cliente.
-- Rendimiento: decide unas pocas veces por segundo (cada vez menos si no hay jugadores cerca)
-- y el movimiento es una suma de vectores por criatura: cientos de criaturas no pesan.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local SpeciesStats = require(ReplicatedStorage.Shared.Creatures.SpeciesStats)
local CreatureCombat = require(script.Parent.CreatureCombat)

local THINK_NEAR = 0.4 -- segundos entre decisiones con jugadores cerca
local THINK_FAR = 2
local NEAR_DIST = 200
local SLEEP_DIST = 400 -- más lejos: ni se mueve (nadie la ve)

type Group = { id: string, members: { Brain }, leader: Brain? }
export type Brain = {
	model: Model,
	root: BasePart,
	stats: SpeciesStats.Stats,
	age: number,
	scale: number,
	bodyLen: number,
	role: string,
	group: Group?,
	home: Vector3,
	hover: number,
	rng: Random,
	ai: SpeciesStats.Behavior,
	spawnHome: Vector3, -- la casa nómada no se aleja más de roam * 1.5 de acá (queda en su corral)
	hunger: number, -- 1 = lleno
	thirst: number, -- 1 = sin sed
	prey: Model?,
	energy: number, -- 1 = descansado
	behavior: string,
	since: number, -- cuándo empezó la conducta actual
	until_: number, -- conductas con duración (comer, excavar)
	target: Vector3?,
	speed: number, -- velocidad deseada
	cur: number, -- velocidad actual
	nextThink: number,
	threat: Model?,
	nextAttack: number,
	lockedUntil: number, -- levantándose
	lastPlayerDist: number,
}

local brains: { [Model]: Brain } = {}
-- Quién mordió a cada criatura la última vez (las NPC atacan con el nombre "IA", que no es un jugador).
local lastHitBy: { [Model]: Model } = setmetatable({}, { __mode = "k" }) :: any
local groups: { [string]: Group } = {}

local groundParams = RaycastParams.new()
groundParams.IgnoreWater = true -- el agua no es piso: las patas pisan el fondo
groundParams.FilterType = Enum.RaycastFilterType.Include
groundParams.FilterDescendantsInstances = { workspace.Terrain }
local obstacleParams = RaycastParams.new()
obstacleParams.IgnoreWater = true -- el agua no es piso: las patas pisan el fondo
obstacleParams.FilterType = Enum.RaycastFilterType.Exclude

local DEFAULT_AI: SpeciesStats.Behavior = { social = "Familia", roam = 24, flee = 0.5 }

local openParams = OverlapParams.new()
openParams.FilterType = Enum.RaycastFilterType.Exclude

local function groundAt(p: Vector3): number?
	local hit = workspace:Raycast(p + Vector3.new(0, 60, 0), Vector3.new(0, -200, 0), groundParams)
	return if hit then hit.Position.Y else nil
end

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

-- ------------------------------------------------------------------------------------------
-- Alta y baja

local function refreshObstacleFilter()
	local list = {}
	for m in brains do
		table.insert(list, m)
	end
	for _, p in Players:GetPlayers() do
		if p.Character then
			table.insert(list, p.Character)
		end
	end
	obstacleParams.FilterDescendantsInstances = list
	openParams.FilterDescendantsInstances = list
end

local function track(inst: Instance)
	if not inst:IsA("Model") or not inst:GetAttribute("IA") or brains[inst] then
		return
	end
	local model = inst :: Model
	local root = model.PrimaryPart
	local stats = SpeciesStats.get(model:GetAttribute("Species") :: string? or "")
	if not root or not stats then
		return
	end
	local age = model:GetAttribute("Age") :: number? or 1
	local rear = model:FindFirstChild("Rear") :: BasePart?
	local chest = model:FindFirstChild("Chest") :: BasePart?
	local rng = Random.new()
	local b: Brain = {
		model = model,
		root = root,
		stats = stats,
		age = age,
		scale = SpeciesStats.ageScale(age),
		bodyLen = (if rear then rear.Size.Z else 2) + (if chest then chest.Size.Z else 2),
		role = model:GetAttribute("Rol") :: string? or "Solo",
		group = nil,
		home = root.Position,
		-- Nunca bajo el suelo: si el zoo la dejó enterrada (rayo antes de que exista el terreno nuevo), la
		-- Root quedaba 5 studs adentro de la loma para siempre.
		hover = math.max(0, root.Position.Y - (groundAt(root.Position) or root.Position.Y)),
		rng = rng,
		ai = stats.ai or DEFAULT_AI,
		spawnHome = root.Position,
		hunger = rng:NextNumber(0.5, 1),
		thirst = rng:NextNumber(0.4, 1),
		prey = nil,
		energy = rng:NextNumber(0.5, 1),
		behavior = "Explorar",
		since = os.clock(),
		until_ = 0,
		target = nil,
		speed = 0,
		cur = 0,
		nextThink = os.clock() + rng:NextNumber(0, THINK_NEAR), -- repartidas en el tiempo
		threat = nil,
		nextAttack = 0,
		lockedUntil = 0,
		lastPlayerDist = math.huge,
	}
	local gid = model:GetAttribute("Grupo") :: string?
	if gid then
		local g = groups[gid] or { id = gid, members = {}, leader = nil }
		groups[gid] = g
		table.insert(g.members, b)
		if b.role == "Madre" or b.role == "Lider" then
			g.leader = b
		end
		b.group = g
	end
	brains[model] = b
	refreshObstacleFilter()
end

local function untrack(inst: Instance)
	local b = brains[inst :: Model]
	if not b then
		return
	end
	brains[inst :: Model] = nil
	local g = b.group
	if g then
		local i = table.find(g.members, b)
		if i then
			table.remove(g.members, i)
		end
		if g.leader == b then
			g.leader = nil
		end
	end
	refreshObstacleFilter()
end

CollectionService:GetInstanceAddedSignal("Creature"):Connect(track)
CollectionService:GetInstanceRemovedSignal("Creature"):Connect(untrack)
for _, m in CollectionService:GetTagged("Creature") do
	track(m)
end
Players.PlayerAdded:Connect(function(p)
	p.CharacterAdded:Connect(refreshObstacleFilter)
end)

-- ------------------------------------------------------------------------------------------
-- Percepción

-- Jugador (humano o criatura) más cercano y si alguien la atacó hace poco.
local function perceive(b: Brain): (Model?, number)
	local pos = b.root.Position
	local best, bestD = nil, math.huge
	for _, p in Players:GetPlayers() do
		local ch = p.Character
		local r = ch and ch.PrimaryPart
		local hum = ch and ch:FindFirstChildOfClass("Humanoid")
		if ch and r and hum and hum.Health > 0 then
			local d = (r.Position - pos).Magnitude
			if d < bestD then
				best, bestD = ch, d
			end
		end
	end
	b.lastPlayerDist = bestD
	-- Memoria: las crías se olvidan antes de quién las atacó.
	local memory = 5 + 9 * b.age
	local function attackerOf(m: Model): Model?
		local by = m:GetAttribute("AtacadoPor") :: string?
		local at = m:GetAttribute("AtacadoEn") :: number?
		if by and at and os.clock() - at < memory then
			local attacker = Players:FindFirstChild(by) :: Player?
			if attacker and attacker.Character then
				return attacker.Character
			end
			local npc = lastHitBy[m]
			if by == "IA" and npc and npc.Parent and npc.PrimaryPart then
				return npc
			end
		end
		return nil
	end
	local mine = attackerOf(b.model)
	if mine then
		return mine, -1 -- -1 = me atacó (amenaza máxima)
	end
	-- Alarma del grupo: si atacaron a uno, todos lo tratan como si los hubieran atacado.
	if b.group and b.ai.social ~= "Solitaria" then
		for _, m in b.group.members do
			if m ~= b then
				local a = attackerOf(m.model)
				if a then
					return a, -1
				end
			end
		end
	end
	return best, bestD
end

-- ------------------------------------------------------------------------------------------
-- Decisión (utilidad)

local function setPosture(b: Brain, posture: string?)
	local current = b.model:GetAttribute("Postura")
	if current == posture then
		return
	end
	if current and not posture then
		b.lockedUntil = os.clock() + (if current == "Durmiendo" then b.stats.standUpSleep else b.stats.standUpRest)
	end
	b.model:SetAttribute("Postura", posture)
end

local function startBehavior(b: Brain, name: string)
	if b.behavior == name then
		return
	end
	b.behavior = name
	b.since = os.clock()
	b.target = nil
	b.model:SetAttribute("IA_Estado", name) -- para ver en Studio qué está haciendo
	if name ~= "Acechar" and name ~= "Cazar" then
		b.model:SetAttribute("Agazapado", nil)
	end
	if name ~= "Cazar" then
		b.prey = nil
	end
	if
		name ~= "Comer"
		and name ~= "Excavar"
		and not CreatureCombat.TIMING[b.model:GetAttribute("Accion") :: string? or ""]
	then
		b.model:SetAttribute("Accion", nil)
	end
	if name ~= "Descansar" and name ~= "Dormir" and not (name == "Huir" and b.stats.burrow) then
		setPosture(b, nil)
	end
end

local function isYoung(b: Brain): boolean
	return b.age < 0.75
end

local function sizeOf(m: Model): number
	local size = m:GetExtentsSize()
	return math.max(size.X, size.Z)
end

-- Presa para una cazadora: la criatura (de jugador o NPC de otro grupo) o el humano más cercano que sea
-- más chico que ella y esté a la vista.
local function findPrey(b: Brain, range: number): (Model?, number)
	local pos = b.root.Position
	local mySize = sizeOf(b.model)
	local best, bestD = nil, range
	local function consider(m: Model?)
		if not m or m == b.model or not m.PrimaryPart or m:GetAttribute("Postura") == "Enterrado" then
			return
		end
		if b.group and m:GetAttribute("Grupo") == b.group.id then
			return
		end
		if m:FindFirstChild("Capa1") then
			return -- huevos no
		end
		local hum = m:FindFirstChildOfClass("Humanoid")
		if hum and hum.Health <= 0 then
			return
		end
		local d = flat(m.PrimaryPart.Position - pos).Magnitude
		if d < bestD and sizeOf(m) < mySize * 0.9 then
			best, bestD = m, d
		end
	end
	for _, p in Players:GetPlayers() do
		-- Solo jugadores convertidos en criatura: a los humanos que visitan el zoo no los caza.
		if p.Character and p.Character:GetAttribute("Species") then
			consider(p.Character)
		end
	end
	for other in brains do
		consider(other)
	end
	return best, bestD
end

-- El lugar más abierto entre varios candidatos (lejos de árboles, paredes y cercos).
local function openSpot(b: Brain, center: Vector3, radius: number): Vector3
	local best, bestN = center, math.huge
	for _ = 1, if b.ai.openGround then 4 else 1 do
		local a = b.rng:NextNumber(0, 2 * math.pi)
		local r = b.rng:NextNumber(4, math.max(5, radius))
		local p = center + Vector3.new(math.cos(a) * r, 0, math.sin(a) * r)
		local n = 0
		if b.ai.openGround then
			local gy = groundAt(p) or p.Y
			n = #workspace:GetPartBoundsInRadius(Vector3.new(p.X, gy + 3, p.Z), 9, openParams)
		end
		if n < bestN then
			best, bestN = p, n
		end
	end
	return best
end

-- Orilla del bebedero más cercano, del lado de la criatura.
local function waterSpot(b: Brain): (Vector3?, Vector3?)
	local pos = b.root.Position
	local best, bestD = nil, math.huge
	for _, w in CollectionService:GetTagged("Bebedero") do
		if w:IsA("BasePart") then
			local d = flat(w.Position - pos).Magnitude
			if d < bestD then
				best, bestD = w, d
			end
		end
	end
	if not best or bestD > 160 then
		return nil, nil
	end
	local c = best.Position
	local dir = flat(pos - c)
	dir = if dir.Magnitude > 0.1 then dir.Unit else Vector3.xAxis
	local r = (best:GetAttribute("Radio") :: number? or 10) + 1 + b.bodyLen * 0.35
	return Vector3.new(c.X, pos.Y, c.Z) + dir * r, c
end

local function think(b: Brain)
	local now = os.clock()
	local threat, td = perceive(b)
	local attacked = td == -1
	-- Las crías ven menos (y piensan más lento, ver el bucle).
	local perception = 30 * (0.6 + 0.4 * b.scale) * (0.7 + 0.3 * b.age)
	local ai = b.ai
	local adult = not isYoung(b)
	local threatNear = attacked or (threat ~= nil and td < perception)
	local g = b.group
	local leader = g and g.leader
	local isLeader = leader == b or leader == nil

	-- Puntajes. La conducta actual suma un poco para no cambiar de idea por cualquier cosa.
	local score: { [string]: number } = {}
	score.Explorar = 0.25
	score.Comer = if b.hunger < 0.6 then (1 - b.hunger) * 0.9 else 0
	score.Excavar = if b.hunger < 0.85 then 0.12 else 0
	score.Descansar = if b.energy < 0.35 then (1 - b.energy) * 0.85 else 0
	score.Dormir = if b.energy < 0.15 then 1 else 0
	score.Beber = if b.thirst < 0.5 then (1 - b.thirst) * 0.95 else 0
	-- Sedentaria: le gusta quedarse echada aunque no esté cansada.
	if ai.restBias and b.energy < 0.95 then
		score.Descansar += ai.restBias * (if b.behavior == "Descansar" then 1.6 else 1)
	end
	-- Cazadora: acecho agazapada y caza de lo que pase cerca.
	local prey, preyD = nil, math.huge
	if ai.hunter and adult then
		local ambushing = b.behavior == "Acechar"
		prey, preyD = findPrey(b, perception * (if ambushing then 1.3 else 1))
		-- Con hambre caza lo que pase; sin hambre, solo lo muy chico que se le acerca (oportunista).
		local easy = prey ~= nil and sizeOf(prey) < sizeOf(b.model) * 0.6 and preyD < perception * 0.6
		if prey and (b.hunger < 0.75 or easy) then
			score.Cazar = if ambushing then 1.25 else 0.95
		elseif ai.ambush and b.hunger < 0.85 then
			score.Acechar = 0.3
		end
		if b.behavior == "Cazar" and b.prey and b.prey.Parent and now - b.since < 15 then
			prey = b.prey
			preyD = flat((b.prey.PrimaryPart :: BasePart).Position - b.root.Position).Magnitude
			if preyD < perception * 1.6 then
				score.Cazar = math.max(score.Cazar or 0, 1)
			end
		end
	end
	if not isLeader and leader then
		local d = flat(leader.root.Position - b.root.Position).Magnitude
		local keep = (if isYoung(b) then 6 else 12) * (0.5 + 0.5 * leader.scale)
		score.Seguir = math.clamp((d - keep) / keep, 0, 1) * 0.9
		-- Imitar al líder: si descansa o duerme, el grupo también.
		local lp = leader.model:GetAttribute("Postura")
		if lp == "Durmiendo" then
			score.Dormir = math.max(score.Dormir, 0.7)
		elseif lp == "Acostado" then
			score.Descansar = math.max(score.Descansar, 0.6)
		end
	end
	if threatNear and threat then
		local hum = b.model:FindFirstChildOfClass("Humanoid")
		local hurt = hum and hum.Health < hum.MaxHealth * 0.35
		local defendsYoung = false
		if adult and g then
			for _, m in g.members do
				if m ~= b and isYoung(m) then
					local tp = (threat.PrimaryPart :: BasePart).Position
					if (m.root.Position - tp).Magnitude < 16 then
						defendsYoung = true
					end
				end
			end
		end
		local flee = ai.flee or 0.5
		if isYoung(b) then
			score.Huir = 1.2
		elseif defendsYoung and not hurt then
			score.Defender = 1.3
		elseif attacked and not hurt then
			-- Atacada: las miedosas (Hermitaño) escapan, las bravas se defienden.
			if flee >= 0.6 then
				score.Huir = 1.2
			else
				score.Defender = 1.3
			end
		elseif attacked or hurt then
			score.Huir = 1.1
		elseif not ai.hunter and td < perception * flee * 0.6 then
			-- Alguien se le vino muy encima: las miedosas se alejan aunque no la ataquen.
			score.Huir = 0.9
		end
		-- Con una amenaza cerca nadie se queda dormido.
		score.Dormir, score.Descansar = 0, 0
	end
	b.threat = threat
	-- Para ver en Studio cómo está (Propiedades > Atributos).
	b.model:SetAttribute("IA_Hambre", math.floor(b.hunger * 100) / 100)
	b.model:SetAttribute("IA_Sed", math.floor(b.thirst * 100) / 100)
	b.model:SetAttribute("IA_Energia", math.floor(b.energy * 100) / 100)

	-- Conductas con duración: no se interrumpen salvo por algo urgente.
	local current = b.behavior
	if
		(current == "Comer" or current == "Excavar" or current == "Beber" or current == "Acechar")
		and now < b.until_
		and not threatNear
		and not (current == "Acechar" and score.Cazar)
	then
		return
	end
	score[current] = (score[current] or 0) + 0.15

	local best, bestScore = "Explorar", -1
	for name, s in score do
		if s > bestScore then
			best, bestScore = name, s
		end
	end
	-- Dormir pasa por acostarse primero.
	if best == "Dormir" and b.model:GetAttribute("Postura") == nil then
		best = "Descansar"
	end
	startBehavior(b, best)

	-- Preparar la conducta elegida.
	local pos = b.root.Position
	local sp = SpeciesStats.speedScale(
		b.model:GetAttribute("Age") :: number? or 1,
		b.model:GetAttribute("Size") :: number?,
		b.model:GetAttribute("Species") :: string?
	)
	local walk, trot, sprint = b.stats.walk * sp, b.stats.walk * 1.4 * sp, b.stats.sprint * sp
	if best == "Explorar" then
		if not b.target or flat(b.target - pos).Magnitude < 2 then
			-- Nómada: al llegar, la casa del grupo se corre hacia donde fue (sin salir de su zona).
			if ai.nomad and isLeader and b.target then
				local h = b.home:Lerp(b.target, 0.6)
				local off = flat(h - b.spawnHome)
				local maxOff = ai.roam * 1.5
				b.home = if off.Magnitude > maxOff then b.spawnHome + off.Unit * maxOff else h
			end
			-- El líder/solitario explora alrededor de su casa; los demás alrededor del líder.
			local center = if not isLeader and leader then leader.root.Position else b.home
			local roam = ai.roam * (0.5 + 0.5 * b.scale)
			b.target = openSpot(b, center, if isLeader then roam else math.min(8, roam))
			b.speed = if b.rng:NextNumber() < 0.15 then trot else walk
		end
	elseif best == "Seguir" and leader then
		-- Detrás y al costado del líder, cada uno en su lugar.
		local lcf = leader.root.CFrame
		local i = if g then table.find(g.members, b) or 1 else 1
		local side = if i % 2 == 0 then 1 else -1
		b.target = lcf.Position + lcf.RightVector * side * 3 * leader.scale + lcf.LookVector * -4 * leader.scale
		local d = flat(b.target - pos).Magnitude
		b.speed = if d > 20 then sprint elseif d > 8 then trot else walk
	elseif best == "Comer" then
		if b.model:GetAttribute("Accion") ~= "Comer" then
			b.model:SetAttribute("Accion", "Comer")
			b.until_ = now + b.rng:NextNumber(5, 9)
		end
		b.speed = 0
	elseif best == "Excavar" then
		if b.model:GetAttribute("Accion") ~= "Excavar" then
			b.model:SetAttribute("Accion", "Excavar")
			b.until_ = now + 2.5
		end
		b.speed = 0
	elseif best == "Descansar" then
		setPosture(b, if b.stats.burrow then "Enterrado" else "Acostado")
		b.speed = 0
	elseif best == "Dormir" then
		setPosture(b, if b.stats.burrow then "Enterrado" else "Durmiendo")
		b.speed = 0
	elseif best == "Beber" then
		local spot, center = waterSpot(b)
		if not spot or not center then
			b.thirst = 1 -- sin agua a la vista: que no se quede trabada queriendo tomar
		elseif flat(spot - pos).Magnitude > 2.5 then
			b.target = spot
			b.speed = if b.thirst < 0.2 then trot else walk
			b.model:SetAttribute("Accion", nil)
		else
			-- En la orilla: mirar al agua y tomar un rato.
			b.target = nil
			b.speed = 0
			local look = flat(center - pos)
			if look.Magnitude > 0.1 then
				b.root.CFrame = CFrame.lookAt(pos, pos + look)
			end
			if b.model:GetAttribute("Accion") ~= "Beber" then
				b.model:SetAttribute("Accion", "Beber")
				b.model:SetAttribute("AccionId", (b.model:GetAttribute("AccionId") :: number? or 0) + 1)
				b.until_ = now + b.rng:NextNumber(5, 8)
			end
		end
	elseif best == "Acechar" then
		-- Quieta y agazapada; se queda un rato esperando que pase algo.
		if b.model:GetAttribute("Agazapado") ~= true then
			b.model:SetAttribute("Agazapado", true)
			b.until_ = now + b.rng:NextNumber(12, 22)
		end
		b.target = nil
		b.speed = 0
	elseif best == "Cazar" and prey and prey.PrimaryPart then
		b.prey = prey
		local tp = prey.PrimaryPart.Position
		local rel = b.root.CFrame:PointToObjectSpace(tp)
		local dist = flat(rel).Magnitude
		-- Arranca del acecho: los primeros segundos sigue agazapada (se acerca sigilosa).
		local stalking = now - b.since < 1.5 and dist > b.bodyLen * 2
		b.model:SetAttribute("Agazapado", if stalking then true else nil)
		b.target = tp
		b.speed = if stalking then (b.stats.crouch or walk) * sp else sprint
		if now >= b.nextAttack and rel.Z < 0 and dist < b.bodyLen * 0.9 + sizeOf(prey) * 0.4 then
			b.nextAttack = now + (CreatureCombat.attack(b.model, b.stats.frontAttack, "IA") or 1) + 0.4
			lastHitBy[prey] = b.model
			b.hunger = math.min(1, b.hunger + 0.12) -- cada mordisco la alimenta un poco
		end
	elseif best == "Huir" and threat and b.stats.burrow then
		-- Lenta para escapar: se entierra y queda intocable hasta que pase el peligro.
		setPosture(b, "Enterrado")
		b.target = nil
		b.speed = 0
	elseif best == "Huir" and threat then
		local tp = (threat.PrimaryPart :: BasePart).Position
		local away = flat(pos - tp).Unit
		-- Las crías corren hacia la madre si la madre no está del lado de la amenaza.
		local dest = pos + away * 20
		if isYoung(b) and leader and leader ~= b then
			local lp = leader.root.Position
			if (lp - tp).Magnitude > (pos - tp).Magnitude * 0.6 then
				dest = lp + flat(lp - tp).Unit * 4
			end
		end
		b.target = dest
		b.speed = sprint
	elseif best == "Defender" and threat then
		local tp = (threat.PrimaryPart :: BasePart).Position
		local rel = b.root.CFrame:PointToObjectSpace(tp)
		local dist = flat(rel).Magnitude
		local tailReach = b.bodyLen * 0.5 + b.bodyLen * 1.3
		if now >= b.nextAttack and b.model:GetAttribute("Postura") == nil then
			if rel.Z < 0 and dist < b.bodyLen * 0.9 and math.abs(rel.X) < b.bodyLen * 0.5 then
				b.nextAttack = now + (CreatureCombat.attack(b.model, b.stats.frontAttack, "IA") or 1) + 0.6
			elseif rel.Z > -b.bodyLen * 0.2 and dist < tailReach and not b.stats.burrow then
				-- Atrás: coletazo si tiene cola de golpe; la Vigía patea (coz).
				local back = if b.stats.damageTail > 0
					then "Coletazo"
					elseif b.stats.secondary == "Coz" then "Coz"
					else nil
				if back then
					b.nextAttack = now + (CreatureCombat.attack(b.model, back, "IA") or 1.5) + 0.8
				end
			end
		end
		-- Se acerca de frente; si quedó cerca de costado, se queda (el coletazo la alcanza).
		b.target = if dist > b.bodyLen * 0.8 then tp else nil
		b.speed = trot
	end
end

-- ------------------------------------------------------------------------------------------
-- Necesidades

local function updateNeeds(b: Brain, dt: number)
	local posture = b.model:GetAttribute("Postura")
	local running = b.cur
		> b.stats.walk
			* 1.5
			* SpeciesStats.speedScale(
				b.model:GetAttribute("Age") :: number? or 1,
				b.model:GetAttribute("Size") :: number?,
				b.model:GetAttribute("Species") :: string?
			)
	b.hunger = math.max(0, b.hunger - dt / (if running then 120 else 240))
	if b.behavior == "Comer" then
		b.hunger = math.min(1, b.hunger + dt / 8)
	elseif b.behavior == "Excavar" then
		b.hunger = math.min(1, b.hunger + dt / 20)
	end
	b.thirst = math.max(0, b.thirst - dt / (if running then 110 else 200))
	if b.behavior == "Beber" and b.model:GetAttribute("Accion") == "Beber" then
		b.thirst = math.min(1, b.thirst + dt / 5)
	end
	if posture == "Durmiendo" then
		b.energy = math.min(1, b.energy + dt / 25)
	elseif posture == "Acostado" or posture == "Enterrado" then
		b.energy = math.min(1, b.energy + dt / 45)
	else
		b.energy = math.max(0, b.energy - dt / (if running then 90 else 300))
	end
	-- Ya descansada: se levanta sola (si no la retiene el grupo).
	if (b.behavior == "Descansar" or b.behavior == "Dormir") and b.energy > 0.95 then
		local leader = b.group and b.group.leader
		local leaderRests = leader and leader ~= b and leader.model:GetAttribute("Postura") ~= nil
		if not leaderRests then
			startBehavior(b, "Explorar")
		end
	end
end

-- ------------------------------------------------------------------------------------------
-- Movimiento

local TURN_RATE = 1.8 -- rad/s caminando; corriendo gira más abierto

-- Radio de las criaturas sin IA (huevos y las de los jugadores), medido una vez.
local radiusOf: { [Model]: number } = setmetatable({}, { __mode = "k" }) :: any

-- Separación por posición: si otra criatura, un huevo o la criatura de un jugador se metió en su lugar,
-- se corre de a poco hacia afuera. Sin física (las criaturas son ancladas): barato y sin temblores.
local function separate(b: Brain, pos: Vector3, dt: number): Vector3
	local push = Vector3.zero
	local r = b.bodyLen * 0.45
	for _, other in CollectionService:GetTagged("Creature") do
		if other == b.model or not other:IsA("Model") or not other.PrimaryPart then
			continue
		end
		local ob = brains[other]
		local ro = if ob then ob.bodyLen * 0.45 else radiusOf[other]
		if not ro then
			local size = other:GetExtentsSize()
			ro = math.max(size.X, size.Z) * (if other:GetAttribute("Jugador") then 0.3 else 0.5)
			radiusOf[other] = ro
		end
		local off = flat(pos - other.PrimaryPart.Position)
		local d = off.Magnitude
		local minD = r + ro
		if d > 0.01 and d < minD then
			push += off.Unit * (minD - d)
		end
	end
	return push * math.min(1, 6 * dt)
end

local function move(b: Brain, dt: number)
	local cf = b.root.CFrame
	local pos = cf.Position
	local target = b.target
	local locked = b.model:GetAttribute("Postura") ~= nil or os.clock() < b.lockedUntil
	local want = 0
	local dir = cf.LookVector
	if target and not locked then
		local to = flat(target - pos)
		local dist = to.Magnitude
		if dist > 1 then
			local steer = to.Unit
			-- Separación de compañeros y otras criaturas cercanas.
			for other, ob in brains do
				if other ~= b.model then
					local off = flat(pos - ob.root.Position)
					local minD = (b.bodyLen + ob.bodyLen) * 0.45
					local d = off.Magnitude
					if d > 0.01 and d < minD then
						steer += off.Unit * (minD - d) / minD * 1.5
					end
				end
			end
			-- Cerco u obstáculo adelante: girar hacia el lado libre.
			local ahead = cf.LookVector * (b.bodyLen + b.cur * 0.6)
			-- A la altura del travesaño de abajo del cerco (a 1 stud pasaba entre los postes y la criatura
			-- atravesaba el cerco).
			local hit = workspace:Raycast(pos + Vector3.new(0, 2.25 + b.hover, 0), ahead, obstacleParams)
			if hit and hit.Instance ~= workspace.Terrain then
				local n = flat(hit.Normal)
				if n.Magnitude > 0.1 then
					steer += n.Unit * 2
				end
			end
			if steer.Magnitude > 0.01 then
				dir = steer.Unit
			end
			want = b.speed * math.clamp(dist / 3, 0.3, 1)
		end
	end
	-- Girar hacia la dirección deseada con velocidad de giro limitada; frena en curvas cerradas.
	local look = cf.LookVector
	local have = math.atan2(-look.X, -look.Z)
	local wantYaw = math.atan2(-dir.X, -dir.Z)
	local diff = (wantYaw - have + math.pi) % (2 * math.pi) - math.pi
	local rate = TURN_RATE / (1 + b.cur / 12)
	local yaw = math.clamp(diff, -rate * dt, rate * dt)
	want *= math.clamp(1 - math.abs(diff) / 1.6, 0.15, 1)
	b.cur += math.clamp(want - b.cur, -8 * dt, 5 * dt)
	cf = cf * CFrame.Angles(0, yaw, 0)
	cf += cf.LookVector * b.cur * dt
	if b.model:GetAttribute("Postura") == nil then -- acostada o dormida no se desliza
		cf += separate(b, cf.Position, dt)
	end
	local gy = groundAt(cf.Position)
	if gy then
		local y = cf.Y + (gy + b.hover - cf.Y) * math.min(1, 10 * dt)
		cf = CFrame.new(cf.X, y, cf.Z) * cf.Rotation
	end
	b.root.CFrame = cf
end

-- ------------------------------------------------------------------------------------------
-- Bucle

RunService.Heartbeat:Connect(function(dt)
	local now = os.clock()
	for model, b in brains do
		if not model.Parent or not b.root.Parent then
			untrack(model)
			continue
		end
		local far = b.lastPlayerDist > NEAR_DIST
		if now >= b.nextThink then
			think(b)
			-- Las crías reaccionan más lento.
			local slow = 1.6 - 0.6 * b.age
			b.nextThink = now + (if far then THINK_FAR else THINK_NEAR * slow) * b.rng:NextNumber(0.8, 1.2)
		end
		updateNeeds(b, dt)
		if b.lastPlayerDist < SLEEP_DIST then
			move(b, dt)
		end
	end
end)
