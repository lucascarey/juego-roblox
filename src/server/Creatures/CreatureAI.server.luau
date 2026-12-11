--!strict
-- IA de criaturas NPC (servidor). Cada criatura con el atributo IA = true tiene un "cerebro":
--   - Necesidades: hambre, sed y energía (bajan con el tiempo y más rápido corriendo).
--   - Decide por utilidad: puntúa cada conducta según necesidades, grupo y amenazas, y se queda con la
--     mejor (con un poco de inercia para no cambiar de idea a cada rato).
--   - Grupos (atributo Grupo): familia o manada con un líder (Rol Madre/Lider). Las crías siguen de cerca a
--     la madre; si el líder descansa o duerme, el grupo lo imita (cada uno a su ritmo, no sincronizados).
--   - Temperamento por especie (SpeciesStats.ai.style, Lucas 2026-12-03):
--       Musgo "Territorial": pacífico (Lucas: los herbívoros no atacan si no los atacan). Si lo atacan a él,
--         a sus crías o a su familia, carga: cabezazo de frente y después gira para dar el coletazo. No
--         persigue más allá de su territorio.
--       Grieta "Jauria": caza en manada como velocirraptores. Se acerca agazapada (sigilo), ataca todas
--         juntas en ráfaga (pirañas), se repliegan, rodean a la presa en círculo midiéndola (de a una tantea
--         con un amague) y vuelven a atacar juntas. Si la atacan, la manada entera se le tira encima.
--       Hermitaño "Enterrador": tranquilo; ante una amenaza cerca se entierra y se queda enterrado hasta que
--         pasa un rato sin peligro (antes entraba y salía todo el tiempo: descansar era enterrarse).
--       Vigía "Manso": tranquila; si la atacan devuelve una patada (atrás) o un cabezazo (adelante) y la
--         manada escapa junta como ciervos, alineada con la líder.
--   - Combate: los ataques miden contra el cuerpo del rival (no su centro), se deciden ~8 veces por segundo
--     mientras pelea y el descanso entre golpes es corto: atacan rápido y aciertan.
--   - Vida real: vida (Vida/VidaMax), crecimiento, huevos, muerte con ragdoll y cadáver con carne.
--   - Sentido común entre animales (Lucas 2026-12-11):
--       Misma especie = parientes: un jugador de su especie no es un extraño (no lo vigilan, no se entierran, no
--         avisan al grupo). Si uno de su especie le pega, devuelve solo la que recibió el golpe y por poco rato
--         (riña): no se tira toda la manada encima ni lo persigue. Excepción: si atacan a una cría, el grupo la
--         defiende como siempre.
--       Muerta de hambre (y sin carroña cerca) una cazadora se anima con lo que no es presa: una criatura sola
--         (sin grupo) chica, joven o herida, aunque sea de su especie. Si no, entre especies solo si atacan primero.
--       Llena no caza (ni presa fácil) y después de llenarse pasa un rato (SIESTA) sin buscar presas.
--       Una cazadora llena y tranquila asusta menos: las presas la miran desde más cerca antes de alarmarse.
--       Carroña: si una más grande de otro grupo está comiendo, la más chica espera su turno.
-- Rendimiento (técnicas investigadas: LOD de simulación, ticks escalonados, réplica mínima):
--   - Piensa poco: 0.35 s con jugadores cerca, 1.5 s lejos, 3 s muy lejos; peleando 0.12 s. Los turnos están
--     repartidos al azar para no pensar todas en el mismo cuadro.
--   - Se mueve cada cuadro solo cerca de jugadores; más lejos a 15 Hz o 5 Hz (con el tiempo acumulado), y
--     muy lejos no se mueve. Quieta no escribe su CFrame (nada que replicar). Todas las Root se mueven con
--     un solo workspace:BulkMoveTo por cuadro.
--   - Rayos al suelo solo si se movió; el rayo de obstáculos cada 3 movimientos.
--   - Listas cacheadas (nada de GetTagged por criatura y por cuadro) y atributos de depuración (IA_Hambre,
--     etc.) solo con workspace.IADebug = true: cada atributo que cambia viaja por la red a todos.

local CollectionService = game:GetService("CollectionService")
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local CreatureBuilder = require(ReplicatedStorage.Shared.Creatures.CreatureBuilder)
local Growth = require(ReplicatedStorage.Shared.Creatures.Growth)
local Species = require(ReplicatedStorage.Shared.Creatures.Species)
local SpeciesStats = require(ReplicatedStorage.Shared.Creatures.SpeciesStats)
local Swim = require(ReplicatedStorage.Shared.Creatures.Swim)
local CreatureBody = require(script.Parent.CreatureBody)
local CreatureCombat = require(script.Parent.CreatureCombat)
local PreyAI = require(script.Parent.PreyAI)
local ZooBounds = require(ReplicatedStorage.Shared.World.ZooBounds)
local Ragdoll = require(script.Parent.Ragdoll)

local THINK_COMBAT = 0.12 -- segundos entre decisiones peleando o cazando
local THINK_NEAR = 0.35
local THINK_FAR = 1.5
local THINK_ASLEEP = 3
local NEAR_DIST = 140 -- con un jugador más cerca: se mueve cada cuadro
local MID_DIST = 260 -- hasta acá a 15 Hz; más lejos a 5 Hz
local SLEEP_DIST = 420 -- más lejos: no se mueve (nadie la ve)

local COMBAT = { Cazar = true, Defender = true, Represalia = true, Amenazar = true }

type Hunt = {
	prey: Model,
	phase: string, -- "Acecho", "Ataque", "Repliegue", "Rodeo"
	until_: number,
	started: number,
	angle: number, -- ángulo base del círculo de rodeo
	spin: number, -- sentido del rodeo (1 o -1)
	feinter: any?, -- la que amaga en el rodeo (battle circle: de a una)
	feintUntil: number,
}
type Group = {
	id: string,
	members: { Brain },
	leader: Brain?,
	alarmUntil: number,
	alarm: Model?,
	hunt: Hunt?,
	stampede: { from: Vector3, until_: number }?,
}

-- Vida real: población y huevos.
local MAX_PER_SPECIES = 8 -- criaturas IA vivas + huevos por especie (para que no se llene)
local EGG_MINUTES = { 4, 7 } -- cada cuánto pone un huevo una adulta que está bien (a velocidad 1)
local HATCH_SECONDS = 90
local CORPSE_SECONDS = 240 -- un cadáver sin comer desaparece después de esto
local KIN_MEMORY = 4 -- riña con una de su especie: cuántos segundos después del último golpe sigue enojada
local STARVING = 0.12 -- hambre por debajo de esto: caza lo que no es presa (sola y débil, ver findPrey)
local SATED = 0.9 -- hambre por encima de esto: no caza nada
local SIESTA = 60 -- segundos sin cazar después de llenarse
local function speedX(): number
	return workspace:GetAttribute("CrecimientoX") :: number? or 1
end
local function debugOn(): boolean
	return workspace:GetAttribute("IADebug") == true
end

export type Brain = {
	model: Model,
	root: BasePart,
	species: string,
	stats: SpeciesStats.Stats,
	style: string,
	age: number,
	scale: number,
	bodyLen: number,
	tailLen: number,
	role: string,
	group: Group?,
	home: Vector3,
	hover: number,
	rng: Random,
	ai: SpeciesStats.Behavior,
	spawnHome: Vector3, -- la casa nómada no se aleja más de roam * 1.5 de acá (queda en su corral)
	hunger: number, -- 1 = lleno
	thirst: number, -- 1 = sin sed
	energy: number, -- 1 = descansada
	behavior: string,
	since: number, -- cuándo empezó la conducta actual
	until_: number, -- conductas con duración (comer, excavar, descansar)
	target: Vector3?,
	face: Vector3?, -- hacia dónde mirar parada (pelea, rodeo)
	speed: number, -- velocidad deseada
	cur: number, -- velocidad actual
	nextThink: number,
	threat: Model?,
	kinFight: boolean, -- la atacó una de su especie (riña, no guerra)
	enemy: Model?, -- con quién pelea
	nextAttack: number,
	spinUntil: number, -- Musgo: se da vuelta para dar el coletazo
	warnSince: number, -- Musgo: desde cuándo el intruso no se va
	safeSince: number?, -- Hermitaño enterrado: desde cuándo no hay peligro
	buriedAt: number,
	retaliated: number, -- Vigía: cuándo devolvió el golpe
	solo: Hunt?, -- caza de una cazadora sin manada
	lockedUntil: number, -- levantándose
	lastPlayerDist: number,
	nextEgg: number,
	corpse: Model?,
	fullAt: number,
	-- Movimiento (rendimiento)
	moveAcc: number,
	moveCount: number,
	groundY: number?,
	groundPos: Vector3?,
	obstacle: Vector3,
	lastDebug: number,
	-- Nado (Swim.luau): se mide junto con el suelo.
	swimming: boolean,
	surfaceY: number?,
}

local brains: { [Model]: Brain } = {}
-- Quién está comiendo cada cadáver (para respetar el turno de la más grande).
local eaters: { [Model]: Brain } = setmetatable({}, { __mode = "kv" }) :: any
-- Quién mordió a cada criatura la última vez (las NPC atacan con el nombre "IA", que no es un jugador).
local lastHitBy: { [Model]: Model } = setmetatable({}, { __mode = "k" }) :: any
local groups: { [string]: Group } = {}
-- Todas las criaturas (con y sin IA), cacheadas: la separación las recorre cada cuadro.
local allCreatures: { Model } = {}

local groundParams = RaycastParams.new()
groundParams.IgnoreWater = true -- el agua no es piso: las patas pisan el fondo
groundParams.FilterType = Enum.RaycastFilterType.Include
groundParams.FilterDescendantsInstances = { workspace.Terrain }
local obstacleParams = RaycastParams.new()
obstacleParams.IgnoreWater = true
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

local function posOf(m: Model): Vector3?
	local p = m.PrimaryPart
	return p and p.Position
end

-- ------------------------------------------------------------------------------------------
-- Alta y baja

local function refreshObstacleFilter()
	local list = {}
	for _, m in allCreatures do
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
	local species = model:GetAttribute("Species") :: string? or ""
	local stats = SpeciesStats.get(species)
	if not root or not stats then
		return
	end
	local age = model:GetAttribute("Age") :: number? or 1
	local bodyLen, tailLen = CreatureCombat.sizeOf(model)
	local rng = Random.new()
	local ai = stats.ai or DEFAULT_AI
	local now = os.clock()
	local b: Brain = {
		model = model,
		root = root,
		species = species,
		stats = stats,
		style = ai.style or "Manso",
		age = age,
		scale = SpeciesStats.ageScale(age),
		bodyLen = bodyLen,
		tailLen = tailLen,
		role = model:GetAttribute("Rol") :: string? or "Solo",
		group = nil,
		home = root.Position,
		-- Nunca bajo el suelo: si el zoo la dejó enterrada (rayo antes de que exista el terreno nuevo), la
		-- Root quedaba 5 studs adentro de la loma para siempre.
		hover = math.max(0, root.Position.Y - (groundAt(root.Position) or root.Position.Y)),
		rng = rng,
		ai = ai,
		spawnHome = root.Position,
		hunger = rng:NextNumber(0.5, 1),
		thirst = rng:NextNumber(0.4, 1),
		energy = rng:NextNumber(0.5, 1),
		behavior = "Explorar",
		since = now,
		until_ = 0,
		target = nil,
		face = nil,
		speed = 0,
		cur = 0,
		nextThink = now + rng:NextNumber(0, THINK_NEAR), -- repartidas en el tiempo
		threat = nil,
		kinFight = false,
		enemy = nil,
		nextAttack = 0,
		spinUntil = 0,
		warnSince = 0,
		safeSince = nil,
		buriedAt = 0,
		retaliated = 0,
		solo = nil,
		lockedUntil = 0,
		lastPlayerDist = math.huge,
		nextEgg = now + rng:NextNumber(EGG_MINUTES[1], EGG_MINUTES[2]) * 60 / speedX(),
		corpse = nil,
		fullAt = 0,
		moveAcc = 0,
		moveCount = rng:NextInteger(0, 2),
		groundY = nil,
		groundPos = nil,
		obstacle = Vector3.zero,
		lastDebug = 0,
		swimming = false,
		surfaceY = nil,
	}
	-- Vida: la que traiga (al eclosionar, al rearmar el zoo) o la máxima para su edad y tamaño.
	local maxHp = stats.maxHealth * SpeciesStats.ageScale(age)
	model:SetAttribute("VidaMax", maxHp)
	if model:GetAttribute("Vida") == nil then
		model:SetAttribute("Vida", maxHp)
	end
	if model:GetAttribute("EdadCuerpo") == nil then
		model:SetAttribute("EdadCuerpo", age)
	end
	-- Una postura que quedó guardada (zoo rearmado con el modelo enterrado) no la deja trabada.
	model:SetAttribute("Postura", nil)
	local gid = model:GetAttribute("Grupo") :: string?
	if gid then
		local g = groups[gid]
			or { id = gid, members = {}, leader = nil, alarmUntil = 0, alarm = nil, hunt = nil, stampede = nil }
		groups[gid] = g
		table.insert(g.members, b)
		if b.role == "Madre" or b.role == "Lider" then
			g.leader = b
		end
		b.group = g
	end
	brains[model] = b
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
			-- La más vieja del grupo toma el lugar (si no queda adulta, el grupo queda sin líder).
			g.leader = nil
			local oldest = 0.75
			for _, m in g.members do
				if m.age >= oldest then
					g.leader, oldest = m, m.age
				end
			end
			if g.leader then
				g.leader.role = if g.leader.ai.social == "Manada" or g.leader.ai.social == "Colonia"
					then "Lider"
					else "Madre"
				g.leader.model:SetAttribute("Rol", g.leader.role)
			end
		end
	end
end

local function onCreatureAdded(inst: Instance)
	if inst:IsA("Model") and not table.find(allCreatures, inst) then
		table.insert(allCreatures, inst)
		refreshObstacleFilter()
	end
	track(inst)
end
local function onCreatureRemoved(inst: Instance)
	local i = table.find(allCreatures, inst :: Model)
	if i then
		table.remove(allCreatures, i)
		refreshObstacleFilter()
	end
	untrack(inst)
end
CollectionService:GetInstanceAddedSignal("Creature"):Connect(onCreatureAdded)
CollectionService:GetInstanceRemovedSignal("Creature"):Connect(onCreatureRemoved)
for _, m in CollectionService:GetTagged("Creature") do
	onCreatureAdded(m)
end
Players.PlayerAdded:Connect(function(p)
	p.CharacterAdded:Connect(refreshObstacleFilter)
end)

-- ------------------------------------------------------------------------------------------
-- Percepción

local function isSameGroup(a: Brain, b: Brain): boolean
	return a.group ~= nil and a.group == b.group
end

local function isYoung(b: Brain): boolean
	return b.age < 0.75
end

-- De su especie (NPC o jugador convertido en esa criatura).
local function isKin(b: Brain, m: Model?): boolean
	return m ~= nil and m:GetAttribute("Species") == b.species
end

local function sizeOf(m: Model): number
	local size = m:GetExtentsSize()
	return math.max(size.X, size.Z)
end

local function hurt(b: Brain, k: number): boolean
	local hp = b.model:GetAttribute("Vida") :: number? or 1
	local maxHp = b.model:GetAttribute("VidaMax") :: number? or 1
	return hp < maxHp * k
end

-- Quién atacó a este modelo hace poco (jugador o NPC). Las crías se olvidan antes.
local function attackerOf(m: Model, memory: number): Model?
	local by = m:GetAttribute("AtacadoPor") :: string?
	local at = m:GetAttribute("AtacadoEn") :: number?
	if by and at and os.clock() - at < memory then
		local attacker = Players:FindFirstChild(by) :: Player?
		if attacker and attacker.Character and attacker.Character.PrimaryPart then
			return attacker.Character
		end
		local npc = lastHitBy[m]
		if by == "IA" and npc and npc.Parent and npc.PrimaryPart and CreatureCombat.alive(npc) then
			return npc
		end
	end
	return nil
end

-- Jugador (humano o criatura) o cazadora más cercana, y si alguien la atacó hace poco (td = -1).
-- Una criatura agazapada se nota a la mitad de distancia; una que corre, desde más lejos (la oyen).
local function perceive(b: Brain): (Model?, number)
	local pos = b.root.Position
	local best, bestD = nil, math.huge
	local nearest = math.huge
	for _, p in Players:GetPlayers() do
		local ch = p.Character
		local r = ch and ch.PrimaryPart
		local hum = ch and ch:FindFirstChildOfClass("Humanoid")
		-- Un jugador de su especie no es un extraño: cuenta para la distancia (LOD) pero no como amenaza.
		if ch and r and hum and hum.Health > 0 then
			local d = (r.Position - pos).Magnitude
			nearest = math.min(nearest, d)
			local k = if ch:GetAttribute("Species") == b.species
				then math.huge
				elseif ch:GetAttribute("Agazapado") then 2
				elseif r.AssemblyLinearVelocity.Magnitude > 16 then 0.75
				else 1
			if d * k < bestD then
				best, bestD = ch, d * k
			end
		end
	end
	b.lastPlayerDist = nearest
	local memory = 5 + 9 * b.age
	local mine = attackerOf(b.model, memory)
	b.kinFight = false
	if mine and isKin(b, mine) then
		-- Riña con una de su especie: se le pasa enseguida.
		local at = b.model:GetAttribute("AtacadoEn") :: number? or 0
		if os.clock() - at > KIN_MEMORY then
			mine = nil
		else
			b.kinFight = true
		end
	end
	if mine then
		return mine, -1
	end
	-- Presas: las cazadoras IA de otro grupo también son amenaza (más si están cazando; agazapadas menos).
	if not b.ai.hunter then
		for other, ob in brains do
			if other ~= b.model and ob.ai.hunter and not isSameGroup(b, ob) and ob.age > 0.4 then
				local d = (ob.root.Position - pos).Magnitude
				local k = if ob.behavior == "Cazar" and other:GetAttribute("Agazapado") ~= true
					then 0.6
					elseif other:GetAttribute("Agazapado") then 1.8
					elseif ob.hunger > SATED and ob.behavior ~= "Acechar" then 1.6 -- llena y tranquila
					else 1
				if d * k < bestD then
					best, bestD = other, d * k
				end
			end
		end
	end
	local g = b.group
	-- Alarma del grupo: la vigía vio algo y avisó.
	if g and g.alarm and os.clock() < g.alarmUntil and g.alarm.Parent and g.alarm.PrimaryPart then
		local d = (g.alarm.PrimaryPart.Position - pos).Magnitude
		if d < bestD then
			best, bestD = g.alarm, math.min(d, 12)
		end
	end
	-- Si atacaron a uno del grupo, todos lo tratan como si los hubieran atacado a ellos. Una riña entre
	-- parientes es cosa de las dos (salvo que le peguen a una cría: esa la defienden todos).
	if g and b.ai.social ~= "Solitaria" then
		for _, m in g.members do
			if m ~= b then
				local a = attackerOf(m.model, memory)
				if a and (isYoung(m) or not isKin(b, a)) then
					return a, -1
				end
			end
		end
	end
	return best, bestD
end

-- ------------------------------------------------------------------------------------------
-- Conductas: utilidades

local function setPosture(b: Brain, posture: string?)
	local current = b.model:GetAttribute("Postura")
	if current == posture then
		return
	end
	if current and not posture then
		b.lockedUntil = os.clock() + (if current == "Durmiendo" then b.stats.standUpSleep else b.stats.standUpRest)
	end
	if posture == "Enterrado" then
		b.buriedAt = os.clock()
		b.safeSince = nil
	end
	b.model:SetAttribute("Postura", posture)
end

local KEEP_POSTURE = { Descansar = true, Dormir = true, Enterrarse = true }

local function startBehavior(b: Brain, name: string)
	if b.behavior == name then
		return
	end
	b.behavior = name
	b.since = os.clock()
	b.target = nil
	b.face = nil
	b.model:SetAttribute("IA_Estado", name) -- para ver en Studio qué está haciendo
	if name ~= "Acechar" and name ~= "Cazar" then
		b.model:SetAttribute("Agazapado", nil)
	end
	if not COMBAT[name] then
		b.enemy = nil
	end
	if
		name ~= "Comer"
		and name ~= "Excavar"
		and not CreatureCombat.TIMING[b.model:GetAttribute("Accion") :: string? or ""]
	then
		b.model:SetAttribute("Accion", nil)
	end
	if not KEEP_POSTURE[name] then
		setPosture(b, nil)
	end
end

local function speeds(b: Brain): (number, number, number)
	local sp = SpeciesStats.speedScale(
		b.model:GetAttribute("Age") :: number? or 1,
		b.model:GetAttribute("Size") :: number?,
		b.model:GetAttribute("Species") :: string?
	)
	return b.stats.walk * sp, b.stats.walk * 1.4 * sp, b.stats.sprint * sp
end

-- Que no salga de su zona (corral): lo que queda afuera se acerca al borde.
local function clampHome(b: Brain, p: Vector3): Vector3
	local maxR = b.ai.roam * 1.6 + 10
	local off = flat(p - b.spawnHome)
	if off.Magnitude > maxR then
		return b.spawnHome + off.Unit * maxR
	end
	return p
end

-- Presa para una cazadora: solo la fauna presa (Saltón, Hociquín: atributo Presa) a la vista. Entre especies
-- no se atacan a menos que las ataquen primero (Lucas 2026-12-06): eso lo manejan los temperamentos con
-- `attacked`. Sola caza lo más chico que ella; en manada se anima con presas de hasta el doble de su tamaño.
-- Muerta de hambre (desperate): también lo que no es presa, si está sola (sin grupo) y es chica, joven o está
-- herida; incluso de su especie (Lucas 2026-12-11: "a menos que tengan mucha hambre").
local function findPrey(b: Brain, range: number, pack: boolean, desperate: boolean?): (Model?, number)
	local pos = b.root.Position
	local mySize = sizeOf(b.model)
	local maxSize = mySize * (if pack then 2.2 else 0.9)
	local mySpecies = b.species
	local best, bestD = nil, range
	local function consider(m: Model?)
		if not m or m == b.model or not m.PrimaryPart or m:GetAttribute("Postura") == "Enterrado" then
			return
		end
		if not CreatureCombat.alive(m) or m:FindFirstChild("Capa1") then
			return -- muertas y huevos no
		end
		if b.group and m:GetAttribute("Grupo") == b.group.id then
			return
		end
		if not m:GetAttribute("Presa") then
			-- Otras especies, su especie y jugadores: solo si atacan primero, o muerta de hambre y el otro débil.
			if not desperate or m:GetAttribute("Grupo") ~= nil then
				return
			end
			local hp = m:GetAttribute("Vida") :: number?
			local maxHp = m:GetAttribute("VidaMax") :: number?
			local hum = m:FindFirstChildOfClass("Humanoid")
			if hum then
				hp, maxHp = hum.Health, hum.MaxHealth
			end
			local weak = (m:GetAttribute("Age") :: number? or 1) < 0.75
				or (hp ~= nil and maxHp ~= nil and hp < maxHp * 0.5)
				or sizeOf(m) < mySize * 0.7
			if not weak then
				return
			end
		end
		if m:GetAttribute("Species") == mySpecies and not desperate then
			return -- no se cazan entre ellas
		end
		local d = flat(m.PrimaryPart.Position - pos).Magnitude
		if d < bestD and sizeOf(m) < maxSize then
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

-- El lago más cercano (Bebedero con atributo Lago), si está a mano.
local function nearestLake(pos: Vector3, range: number): BasePart?
	local best, bestD = nil, range
	for _, w in CollectionService:GetTagged("Bebedero") do
		if w:IsA("BasePart") and w:GetAttribute("Lago") then
			local d = flat(w.Position - pos).Magnitude
			if d < bestD then
				best, bestD = w, d
			end
		end
	end
	return best
end

-- El lugar más abierto entre varios candidatos (lejos de árboles, paredes y cercos). Las que no son de agua
-- no eligen ir a nadar al lago hondo (sin cercos ya no hay nada que las frene); las que aman el agua (Picón)
-- muchas veces van a pasear al lago.
local function openSpot(b: Brain, center: Vector3, radius: number): Vector3
	if b.ai.water and b.rng:NextNumber() < 0.55 then
		local lake = nearestLake(b.root.Position, 260)
		if lake then
			local lr = (lake:GetAttribute("Radio") :: number? or 30) * 0.8
			local a = b.rng:NextNumber(0, 2 * math.pi)
			local r = lr * math.sqrt(b.rng:NextNumber())
			return lake.Position + Vector3.new(math.cos(a) * r, 0, math.sin(a) * r)
		end
	end
	local prof = if b.ai.water then nil else Swim.profile(b.model)
	local best, bestN = center, math.huge
	for _ = 1, if b.ai.openGround then 3 else 2 do
		local a = b.rng:NextNumber(0, 2 * math.pi)
		local r = b.rng:NextNumber(4, math.max(5, radius))
		local p = center + Vector3.new(math.cos(a) * r, 0, math.sin(a) * r)
		local n = 0
		if prof or not b.stats.swim then
			local surface, floor = Swim.probe(p)
			if surface and floor and surface - floor > (if prof then prof.off else 3) then
				n += 100 -- agua honda: sólo si no hay otra
			end
		end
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
			-- Distancia a la orilla (el lago del centro es grande y es la única agua del zoo).
			local d = flat(w.Position - pos).Magnitude - (w:GetAttribute("Radio") :: number? or 10)
			if d < bestD then
				best, bestD = w, d
			end
		end
	end
	if not best or bestD > 260 then
		return nil, nil
	end
	local c = best.Position
	local dir = flat(pos - c)
	dir = if dir.Magnitude > 0.1 then dir.Unit else Vector3.xAxis
	local r = (best:GetAttribute("Radio") :: number? or 10) + 1 + b.bodyLen * 0.35
	return Vector3.new(c.X, pos.Y, c.Z) + dir * r, c
end

-- ------------------------------------------------------------------------------------------
-- Combate

-- Ataca si el golpe alcanza (medido como lo mide el combate, con un poco de margen porque se sigue
-- acercando durante la carga). Devuelve el golpe que tiró.
local function tryAttack(b: Brain, enemy: Model, allowBack: boolean): string?
	local now = os.clock()
	if now < b.nextAttack or b.model:GetAttribute("Postura") or now < b.lockedUntil then
		return nil
	end
	local cf = b.root.CFrame
	local kinds = { b.stats.frontAttack }
	-- Picón: a veces se para y pisa en vez de morder.
	if b.stats.secondary == "Pisoton" and b.rng:NextNumber() < 0.35 then
		table.insert(kinds, 1, "Pisoton")
	end
	if allowBack then
		if b.stats.damageTail > 0 then
			table.insert(kinds, "Coletazo")
		elseif b.stats.secondary == "Coz" then
			table.insert(kinds, "Coz")
		end
	end
	for _, kind in kinds do
		if CreatureCombat.reaches(cf, b.bodyLen * 1.1, b.tailLen, kind, enemy) then
			local dur = CreatureCombat.attack(b.model, kind, "IA") or 1
			-- Descanso corto y variable entre golpes (antes ~0.5 s fijos: se sentían lentas).
			b.nextAttack = now + dur + b.rng:NextNumber(0.05, 0.3)
			lastHitBy[enemy] = b.model
			return kind
		end
	end
	return nil
end

-- Distancia desde el centro de la criatura al cuerpo del rival (su caja), en el plano.
local function gapTo(b: Brain, enemy: Model): (number, Vector3)
	local q = CreatureCombat.closestPoint(enemy, b.root.Position)
	return flat(q - b.root.Position).Magnitude, q
end

-- Pelea cuerpo a cuerpo: se acerca al cuerpo del rival, lo encara y le pega. Las de cola (Musgo) después de
-- un cabezazo se dan vuelta para dar el coletazo.
local function brawl(b: Brain, enemy: Model)
	local now = os.clock()
	local ep = posOf(enemy)
	if not ep then
		return
	end
	local pos = b.root.Position
	local _, trot, sprint = speeds(b)
	local gap, q = gapTo(b, enemy)
	local reach = b.bodyLen * 0.75
	local toEnemy = flat(ep - pos)
	if now < b.spinUntil then
		-- Girando para el coletazo: de espaldas al rival.
		b.target = nil
		b.speed = 0
		b.face = -toEnemy
	elseif gap > reach then
		b.target = q
		b.speed = if gap > b.bodyLen * 3 then sprint else trot
		b.face = toEnemy
	else
		b.target = nil
		b.speed = 0
		b.face = toEnemy
	end
	local kind = tryAttack(b, enemy, true)
	if kind == b.stats.frontAttack and b.stats.damageTail > 0 and b.rng:NextNumber() < 0.6 then
		b.spinUntil = now + 1.3
	elseif kind == "Coletazo" then
		b.spinUntil = 0
	end
end

-- ------------------------------------------------------------------------------------------
-- Caza en manada (Grieta): acecho, ráfaga, repliegue, rodeo.

local function huntOf(b: Brain): Hunt?
	return if b.group then b.group.hunt else b.solo
end

local function startHunt(b: Brain, prey: Model, phase: string)
	local now = os.clock()
	local h: Hunt = {
		prey = prey,
		phase = phase,
		until_ = now + (if phase == "Acecho" then 14 else b.rng:NextNumber(3.5, 5.5)),
		started = now,
		angle = b.rng:NextNumber(0, 2 * math.pi),
		spin = if b.rng:NextNumber() < 0.5 then 1 else -1,
		feinter = nil,
		feintUntil = 0,
	}
	if b.group then
		b.group.hunt = h
	else
		b.solo = h
	end
end

local function endHunt(b: Brain)
	if b.group then
		b.group.hunt = nil
	else
		b.solo = nil
	end
end

-- Las que cazan (adultas y jóvenes del grupo).
local function hunters(b: Brain): { Brain }
	if not b.group then
		return { b }
	end
	local out = {}
	for _, m in b.group.members do
		if m.age >= 0.5 and m.behavior ~= "Huir" then
			table.insert(out, m)
		end
	end
	return out
end

-- Avanza la fase de la caza (lo puede llamar cualquiera de la manada: depende solo del tiempo y de dónde están).
local function updateHunt(b: Brain, h: Hunt)
	local now = os.clock()
	local pp = posOf(h.prey)
	if
		not pp
		or not h.prey.Parent
		or not CreatureCombat.alive(h.prey)
		or h.prey:GetAttribute("Postura") == "Enterrado"
	then
		endHunt(b)
		return
	end
	local closest = math.huge
	for _, m in hunters(b) do
		closest = math.min(closest, flat(m.root.Position - pp).Magnitude)
	end
	if closest > 90 or now - h.started > 90 then
		endHunt(b) -- se escapó o se cansaron
		return
	end
	if h.phase == "Acecho" then
		-- Sigilo hasta estar cerca, o hasta que la presa se da cuenta (huye o ataca).
		local preyBrain = brains[h.prey]
		local noticed = preyBrain ~= nil and (preyBrain.behavior == "Huir" or preyBrain.behavior == "Estampida")
		local attacked = h.prey:GetAttribute("AtacadoEn") ~= nil
			and os.clock() - (h.prey:GetAttribute("AtacadoEn") :: number) < 1
		if closest < 12 + b.bodyLen or noticed or attacked or now > h.until_ then
			h.phase, h.until_ = "Ataque", now + b.rng:NextNumber(3.5, 5.5)
		end
	elseif now > h.until_ then
		if h.phase == "Ataque" then
			h.phase, h.until_ = "Repliegue", now + b.rng:NextNumber(1.4, 2.2)
		elseif h.phase == "Repliegue" then
			h.phase, h.until_ = "Rodeo", now + b.rng:NextNumber(4, 7)
			h.spin = -h.spin
			h.feinter, h.feintUntil = nil, 0
		else
			h.phase, h.until_ = "Ataque", now + b.rng:NextNumber(3, 5)
		end
	end
end

-- Lo que hace una cazadora en cada fase.
local function huntStep(b: Brain, h: Hunt)
	local now = os.clock()
	local pp = posOf(h.prey) :: Vector3
	local pos = b.root.Position
	local walk, trot, sprint = speeds(b)
	local crouch = (b.stats.crouch or walk) * (trot / (b.stats.walk * 1.4))
	local mates = hunters(b)
	local n = math.max(#mates, 1)
	local i = table.find(mates, b) or 1
	local preySize = sizeOf(h.prey)
	local R = math.max(preySize * 0.6, 6) + 9 * b.scale + 3 -- radio del círculo de rodeo
	local toPrey = flat(pp - pos)
	local myAngle = h.angle + (i - 1) * (2 * math.pi / n)
	b.enemy = h.prey
	if h.phase == "Acecho" then
		-- Agazapadas, cada una se abre hacia su lado para llegar de varios ángulos.
		b.model:SetAttribute("Agazapado", true)
		local a = myAngle + h.spin * 0.6
		b.target = pp + Vector3.new(math.cos(a), 0, math.sin(a)) * (R * 0.7)
		b.speed = crouch
		b.face = toPrey
	elseif h.phase == "Ataque" then
		-- Ráfaga: todas a la vez, directo al cuerpo, mordiendo sin parar.
		b.model:SetAttribute("Agazapado", nil)
		local gap, q = gapTo(b, h.prey)
		b.target = if gap > b.bodyLen * 0.6 then q else nil
		b.speed = sprint
		b.face = toPrey
		tryAttack(b, h.prey, false) -- morder no alimenta: come del cadáver (Lucas 2026-12-03)
	elseif h.phase == "Repliegue" then
		-- Se abren hacia afuera, cada una a su lugar del círculo.
		b.model:SetAttribute("Agazapado", nil)
		b.target = clampHome(b, pp + Vector3.new(math.cos(myAngle), 0, math.sin(myAngle)) * R)
		b.speed = sprint
		b.face = nil
	else
		-- Rodeo: giran alrededor midiéndola, acercándose y alejándose; de a una amaga (entra y sale).
		if not h.feinter or now > h.feintUntil + 1.5 then
			if b.rng:NextNumber() < 0.15 then
				h.feinter, h.feintUntil = b, now + 0.9
			end
		end
		local a = myAngle + h.spin * (now - (h.until_ - 6)) * 0.45
		local r = R + math.sin(now * 1.3 + i * 2) * 2.5
		if h.feinter == b and now < h.feintUntil then
			r = math.max(preySize * 0.5, 2) + b.bodyLen * 0.6
			tryAttack(b, h.prey, false)
		end
		b.target = clampHome(b, pp + Vector3.new(math.cos(a), 0, math.sin(a)) * r)
		b.speed = if h.feinter == b and now < h.feintUntil then sprint else trot
		b.face = toPrey
	end
end

-- ------------------------------------------------------------------------------------------
-- Decisión

local function think(b: Brain)
	local now = os.clock()
	local threat, td = perceive(b)
	local attacked = td == -1
	-- Las crías ven menos (y piensan más lento, ver el bucle).
	local perception = 30 * (0.6 + 0.4 * b.scale) * (0.7 + 0.3 * b.age)
	if b.behavior == "Vigilar" then
		perception *= 1.6 -- la que vigila ve más lejos
	end
	local night = Lighting:GetAttribute("Noche") == true
	local ai = b.ai
	local adult = not isYoung(b)
	local threatNear = attacked or (threat ~= nil and td < perception)
	local g = b.group
	local leader = g and g.leader
	local isLeader = leader == b or leader == nil
	local pos = b.root.Position
	local walk, trot, sprint = speeds(b)
	local posture = b.model:GetAttribute("Postura")

	b.threat = threat
	if debugOn() and now - b.lastDebug > 1 then
		b.lastDebug = now
		b.model:SetAttribute("IA_Hambre", math.floor(b.hunger * 100) / 100)
		b.model:SetAttribute("IA_Sed", math.floor(b.thirst * 100) / 100)
		b.model:SetAttribute("IA_Energia", math.floor(b.energy * 100) / 100)
		b.model:SetAttribute("IA_Edad", math.floor(b.age * 100) / 100)
	end

	-- Presas cobardes (Saltón, Hociquín; PreyAI): huyen de todo lo más grande que ellas y nunca pelean.
	if b.style == PreyAI.STYLE then
		local dg = PreyAI.danger(b.model, perception * 1.3, allCreatures, if attacked then threat else nil)
		if dg and (dg.urgent or (b.behavior == "Huir" and dg.dist < perception)) then
			startBehavior(b, "Huir")
			local dest = PreyAI.fleeTarget(pos, dg.away, 18, PreyAI.zig(now, b.spawnHome.X))
			b.target = clampHome(b, dest)
			b.speed = sprint
			return
		elseif dg then
			-- A media distancia y sin acercarse: quieta, alerta, mirándolo (lista para salir corriendo).
			startBehavior(b, "Alerta")
			b.target, b.speed = nil, 0
			b.face = flat((posOf(dg.nearest) :: Vector3) - pos)
			return
		end
	end

	-- Riña con una de su especie: devuelve los golpes un rato y se calma; no avisa al grupo ni lo persigue lejos.
	-- Las crías y las heridas se apartan. Las que se entierran (Hermitaño) se entierran como siempre.
	if attacked and b.kinFight and threat and not b.stats.burrow then
		if adult and not hurt(b, 0.3) then
			if b.behavior ~= "Defender" or b.enemy ~= threat then
				startBehavior(b, "Defender")
			end
			b.enemy = threat
			brawl(b, threat)
		else
			startBehavior(b, "Huir")
			local away = flat(pos - (posOf(threat) :: Vector3))
			b.target = clampHome(b, pos + (if away.Magnitude > 0.1 then away.Unit else Vector3.xAxis) * 15)
			b.speed = sprint
		end
		return
	end

	-- La que vigila (o una adulta que vio a una cazadora) avisa al grupo.
	if g and threat and threatNear and adult and (b.behavior == "Vigilar" or brains[threat] ~= nil or attacked) then
		g.alarm, g.alarmUntil = threat, now + 8
	end

	-- ---- Reacciones por temperamento (mandan sobre todo lo demás) ----

	-- Crías y jóvenes: ante una amenaza corren hacia la madre (o lejos). Las de jauría jóvenes ya cazan.
	local youngFlee = isYoung(b) and threatNear and threat ~= nil and not (b.style == "Jauria" and b.age >= 0.5)

	if b.style == "Enterrador" then
		-- Hermitaño: se entierra si algo se le viene encima o lo atacan; sale cuando pasa un rato tranquilo.
		local danger = threat ~= nil
			and (attacked or td < 9 + b.bodyLen * 1.5 or (g ~= nil and now < g.alarmUntil and td < perception))
		if posture == "Enterrado" then
			local stillDanger = threat ~= nil and (attacked or td < (9 + b.bodyLen * 1.5) * 1.6)
			if stillDanger then
				b.safeSince = nil
			elseif not b.safeSince then
				b.safeSince = now
			end
			local sleeping = b.behavior == "Dormir" and (night or b.energy < 0.95)
			local calmFor = if b.safeSince then now - b.safeSince else 0
			if sleeping or stillDanger or calmFor < 7 or now - b.buriedAt < 8 then
				return -- sigue enterrado
			end
			startBehavior(b, "Explorar")
			return
		elseif danger then
			startBehavior(b, "Enterrarse")
			setPosture(b, "Enterrado")
			b.target, b.speed = nil, 0
			return
		end
	elseif youngFlee and threat then
		startBehavior(b, "Huir")
		local tp = posOf(threat) :: Vector3
		local away = flat(pos - tp)
		away = if away.Magnitude > 0.1 then away.Unit else -b.root.CFrame.LookVector
		local dest = pos + away * 20
		if leader and leader ~= b then
			local lp = leader.root.Position
			if (lp - tp).Magnitude > (pos - tp).Magnitude * 0.6 then
				dest = lp + flat(lp - tp).Unit * 4 -- se esconde detrás de la madre
			end
		end
		b.target = clampHome(b, dest)
		b.speed = sprint
		return
	elseif b.style == "Jauria" and b.age >= 0.5 then
		-- Grieta: si la atacan (a ella o a la manada), el atacante pasa a ser la presa y van todas juntas.
		local h = huntOf(b)
		if attacked and threat and (not h or h.prey ~= threat) then
			startHunt(b, threat, "Ataque")
			h = huntOf(b)
		end
		if hurt(b, 0.25) and threat then
			-- Muy herida: se va (la manada sigue sin ella).
			startBehavior(b, "Huir")
			local away = flat(pos - (posOf(threat) :: Vector3))
			b.target = clampHome(b, pos + (if away.Magnitude > 0.1 then away.Unit else Vector3.xAxis) * 25)
			b.speed = sprint
			return
		end
		if h then
			updateHunt(b, h)
			h = huntOf(b)
			if h then
				startBehavior(b, "Cazar")
				huntStep(b, h)
				return
			end
		end
	elseif b.style == "Territorial" and adult then
		-- Musgo: defiende a sus crías, su familia y su zona.
		local enemy: Model? = if attacked then threat else nil
		local terr = (ai.territory or 30) * (0.6 + 0.4 * b.scale)
		if enemy and flat((posOf(enemy) :: Vector3) - b.home).Magnitude > terr * 1.8 then
			enemy = nil -- se fue lejos de su zona: no lo persigue más
		end
		if enemy and not hurt(b, 0.2) then
			startBehavior(b, "Defender")
			b.enemy = enemy
			brawl(b, enemy)
			return
		end
	elseif b.style == "Solitario" and adult then
		-- Picón: tranquila y sola. Si la atacan pelea hasta que el otro se aleja; muerta de hambre y sin
		-- carroña cerca, caza una presa chica (Saltón, Hociquín; después come el cadáver: Carroña).
		local enemy: Model? = if attacked then threat else nil
		if not enemy and b.behavior == "Defender" and b.enemy and now - b.since < 10 and not isKin(b, b.enemy) then
			local ep = posOf(b.enemy)
			if ep and CreatureCombat.alive(b.enemy) and flat(ep - pos).Magnitude < perception * 1.5 then
				enemy = b.enemy
			end
		end
		if not enemy and b.hunger < 0.2 and not CreatureCombat.nearestCorpse(pos, perception * 2.5) then
			local prey = findPrey(b, perception * 1.2, false)
			if prey then
				enemy = prey
			end
		end
		if enemy and not hurt(b, 0.25) then
			if b.behavior ~= "Defender" or b.enemy ~= enemy then
				startBehavior(b, "Defender")
			end
			b.enemy = enemy
			brawl(b, enemy)
			return
		end
	elseif b.style == "Manso" and adult then
		-- Vigía: tranquila. Si la atacan devuelve un golpe y después la manada escapa junta.
		if attacked and threat and now - b.retaliated > 6 and not hurt(b, 0.3) then
			b.retaliated = now
			startBehavior(b, "Represalia")
			b.enemy = threat
		end
		if b.behavior == "Represalia" and b.enemy and now - b.since < 2.2 then
			local enemy = b.enemy :: Model
			local ep = posOf(enemy)
			if ep then
				-- Patada si lo tiene atrás, cabezazo si lo tiene adelante; no lo persigue.
				b.target, b.speed = nil, 0
				local rel = b.root.CFrame:PointToObjectSpace(ep)
				b.face = if rel.Z > 0 and math.abs(rel.X) < b.bodyLen then nil else flat(ep - pos)
				if tryAttack(b, enemy, true) then
					b.since -= 1.2 -- después del golpe, a correr enseguida
				end
				return
			end
		end
		if b.behavior == "Represalia" and g then
			g.stampede = { from = posOf(b.enemy or b.model) or pos, until_ = now + b.rng:NextNumber(6, 9) }
		end
	end

	-- Estampida (manada mansa): todas corren juntas lejos del peligro, alineadas con la líder.
	if
		b.style == "Manso"
		and g
		and threat
		and threatNear
		and (attacked or (brains[threat] and brains[threat].behavior == "Cazar"))
	then
		if not g.stampede or now > g.stampede.until_ - 2 then
			g.stampede = { from = posOf(threat) :: Vector3, until_ = now + b.rng:NextNumber(6, 9) }
		end
	end
	local st = g and g.stampede
	if st and now < st.until_ and b.style == "Manso" then
		startBehavior(b, "Estampida")
		local away = flat(pos - st.from)
		away = if away.Magnitude > 0.1 then away.Unit else -b.root.CFrame.LookVector
		if leader and leader ~= b then
			-- Alineadas con la líder (como un rebaño): su dirección pesa más que la propia.
			local lv = flat(leader.root.CFrame.LookVector)
			away = (away * 0.4 + lv * 0.6).Unit
			local toLeader = flat(leader.root.Position - pos)
			if toLeader.Magnitude > 14 then
				away = (away + toLeader.Unit * 0.7).Unit
			end
		end
		b.target = clampHome(b, pos + away * 25)
		b.speed = sprint
		return
	end

	-- Cualquier otra (sin temperamento especial o joven sin amenaza): huye si la atacan o está herida.
	if threatNear and threat and (attacked or hurt(b, 0.35)) and b.style ~= "Jauria" then
		startBehavior(b, "Huir")
		local away = flat(pos - (posOf(threat) :: Vector3))
		b.target = clampHome(b, pos + (if away.Magnitude > 0.1 then away.Unit else Vector3.xAxis) * 20)
		b.speed = sprint
		return
	end

	-- ---- Vida tranquila: utilidad ----
	local score: { [string]: number } = {}
	score.Explorar = 0.25
	score.Comer = if b.hunger < 0.6 then (1 - b.hunger) * 0.9 else 0
	score.Excavar = if b.hunger < 0.85 then 0.12 else 0
	-- Descansar (sentarse/acostarse) solo para recuperar vida o si está agotada (Lucas 2026-12-04: antes se
	-- sentaban y paraban todo el rato: la energía cruzaba 0.35 para arriba y para abajo cada pocos segundos).
	-- Con histéresis: empieza con poca vida (<60%) o muy cansada, y sigue hasta casi llena. Solo si comió y
	-- tomó (sin eso la vida no vuelve y se quedaría echada para siempre).
	local fed = b.hunger > 0.4 and b.thirst > 0.4
	local needRest = (fed and hurt(b, 0.6)) or b.energy < 0.15
	local keepRest = b.behavior == "Descansar" and ((fed and hurt(b, 0.95)) or b.energy < 0.9)
	score.Descansar = if needRest then 0.7 elseif keepRest then 0.6 else 0
	score.Dormir = if b.energy < 0.05 then 1 else 0
	score.Beber = if b.thirst < 0.5 then (1 - b.thirst) * 0.95 else 0
	local meat = SpeciesStats.eatsMeat(b.stats)
	if meat and not ai.graze then
		score.Comer = 0 -- carnívoras y omnívoras no pastan ni sacan comida de la tierra (Picón sí pasta)
		score.Excavar = if b.hunger < 0.85 and b.style == "Enterrador" then 0.08 else 0
	end
	-- De noche las diurnas duermen toda la noche; las nocturnas (Grieta) no: cazan.
	if night and not ai.nocturnal then
		score.Dormir = math.max(score.Dormir, 0.75)
	end
	-- Carnívoras: comen carroña; después de una comida grande reposan.
	local corpse: Model? = nil
	if meat and b.hunger < 0.75 then
		corpse = if b.behavior == "Carrona"
				and b.corpse
				and b.corpse.Parent
			then b.corpse
			else CreatureCombat.nearestCorpse(pos, perception * 2.5)
		-- Turno en la carroña: si una más grande de otro grupo está comiendo ahí, espera (no se mete).
		local eater = corpse and eaters[corpse]
		if
			eater
			and eater ~= b
			and brains[eater.model] == eater
			and eater.corpse == corpse
			and not isSameGroup(b, eater)
			and eater.bodyLen > b.bodyLen * 1.2
		then
			corpse = nil
		end
		if corpse then
			score.Carrona = 0.35 + (1 - b.hunger) -- carne gratis: más tentadora que cazar
		end
	end
	-- Grupo: una adulta vigila mientras las demás comen o descansan.
	if adult and g and #g.members >= 2 and ai.social ~= "Solitaria" then
		local someoneWatches, someoneBusy = false, false
		for _, m in g.members do
			if m ~= b and m.behavior == "Vigilar" then
				someoneWatches = true
			elseif m.behavior == "Comer" or m.behavior == "Descansar" or m.behavior == "Dormir" then
				someoneBusy = true
			end
		end
		if someoneBusy and not someoneWatches and b.energy > 0.3 then
			score.Vigilar = 0.45
		end
	end
	-- Con alguien raro cerca (sin amenazar): la mansa se queda mirándolo, alerta.
	if threat and td < perception * 0.6 and b.style ~= "Jauria" and adult then
		score.Vigilar = math.max(score.Vigilar or 0, 0.5)
	end
	-- Crías: juegan cerca de la madre cuando están bien.
	if not adult and b.energy > 0.5 and b.hunger > 0.5 and b.thirst > 0.5 and not night then
		score.Jugar = 0.2 + 0.25 * b.rng:NextNumber()
	end
	-- Cazadora: acecho agazapada y, si pasa algo, arranca la caza de la manada.
	if ai.hunter and adult then
		local pack = 0
		for _, m in hunters(b) do
			if m.age >= 0.75 then
				pack += 1
			end
		end
		local ambushing = b.behavior == "Acechar"
		local range = perception * (if ambushing then 1.4 else 1.1)
		local prey, preyD = nil, math.huge
		-- Llena o de siesta después de comer no busca nada (ni presa fácil).
		local siesta = now - b.fullAt < SIESTA and b.fullAt > 0
		if b.hunger < SATED and not siesta then
			prey, preyD = findPrey(b, range, pack >= 2)
			if not prey and b.hunger < STARVING and not CreatureCombat.nearestCorpse(pos, perception * 2.5) then
				prey, preyD = findPrey(b, range, pack >= 2, true)
			end
		end
		local easy = prey ~= nil and sizeOf(prey) < sizeOf(b.model) * 0.6 and preyD < perception * 0.6
		if prey and (b.hunger < 0.75 or easy or night) then
			startHunt(b, prey, if preyD < 14 then "Ataque" else "Acecho")
			startBehavior(b, "Cazar")
			huntStep(b, huntOf(b) :: Hunt)
			return
		elseif ai.ambush and b.hunger < 0.85 then
			score.Acechar = 0.3
		end
		if night and ai.ambush and b.hunger < 0.95 then
			score.Acechar = math.max(score.Acechar or 0, 0.45)
		end
	end
	if not isLeader and leader then
		local d = flat(leader.root.Position - pos).Magnitude
		local keep = (if isYoung(b) then 6 else 12) * (0.5 + 0.5 * leader.scale)
		score.Seguir = math.clamp((d - keep) / keep, 0, 1) * 0.9
		-- Imitar al líder: si duerme, el grupo también (sentarse a descansar es de cada una, según su vida).
		if leader.behavior == "Dormir" then
			score.Dormir = math.max(score.Dormir, 0.7)
		end
	end
	if threatNear then
		score.Dormir, score.Descansar = 0, 0 -- con una amenaza cerca nadie se queda dormido
	end
	-- Nadando: sólo las de agua (Picón) se quedan flotando a descansar o dormir; nadando no se come ni se cava.
	if b.swimming then
		if not ai.water then
			score.Dormir, score.Descansar = 0, 0
		end
		score.Comer, score.Excavar = 0, 0
	end

	-- Conductas con duración: no se interrumpen salvo por algo urgente.
	local current = b.behavior
	if
		(
			current == "Comer"
			or current == "Excavar"
			or current == "Beber"
			or current == "Acechar"
			or current == "Vigilar"
			or current == "Jugar"
			or current == "Descansar"
		)
		and now < b.until_
		and not threatNear
	then
		if current == "Vigilar" and threat then
			b.face = flat((posOf(threat) :: Vector3) - pos) -- la que vigila mira al que se acerca
		end
		return
	end
	score[current] = (score[current] or 0) + 0.15

	local best, bestScore = "Explorar", -1
	for name, s in score do
		if s > bestScore then
			best, bestScore = name, s
		end
	end
	-- Dormir pasa por acostarse primero (menos las que se entierran para dormir).
	if best == "Dormir" and posture == nil and not b.stats.burrow then
		best = "Descansar"
	end
	startBehavior(b, best)

	-- Preparar la conducta elegida.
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
		b.target = lcf.Position
			+ lcf.RightVector * side * (leader.bodyLen * 0.5 + 3.5 * leader.scale)
			- lcf.LookVector * (leader.bodyLen * 0.6 + math.floor((i - 1) / 2) * (b.bodyLen + 3) + 3)
		local d = flat(b.target - pos).Magnitude
		b.speed = if d > 20 then sprint elseif d > 8 then trot else walk
	elseif best == "Comer" then
		if b.model:GetAttribute("Accion") ~= "Comer" then
			b.model:SetAttribute("Accion", "Comer")
			b.until_ = now + b.rng:NextNumber(9, 15)
		end
		b.speed = 0
	elseif best == "Excavar" then
		if b.model:GetAttribute("Accion") ~= "Excavar" then
			b.model:SetAttribute("Accion", "Excavar")
			b.until_ = now + 2.5
		end
		b.speed = 0
	elseif best == "Descansar" then
		-- Un rato largo seguido (no se para y se vuelve a echar a los pocos segundos).
		if now - b.since < 0.1 then
			b.until_ = now + b.rng:NextNumber(20, 40)
		end
		-- Las que se entierran descansan quietas en el lugar (antes se enterraban y desenterraban a cada rato).
		if not b.stats.burrow then
			setPosture(b, "Acostado")
		end
		b.target, b.speed = nil, 0
	elseif best == "Dormir" then
		setPosture(b, if b.stats.burrow then "Enterrado" else "Durmiendo")
		b.target, b.speed = nil, 0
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
			b.face = flat(center - pos)
			if b.model:GetAttribute("Accion") ~= "Beber" then
				b.model:SetAttribute("Accion", "Beber")
				b.model:SetAttribute("AccionId", (b.model:GetAttribute("AccionId") :: number? or 0) + 1)
				b.until_ = now + b.rng:NextNumber(9, 14)
			end
		end
	elseif best == "Carrona" and corpse and corpse.PrimaryPart then
		b.corpse = corpse
		local gap, q = gapTo(b, corpse)
		if gap > b.bodyLen * 0.6 then
			b.target = q
			b.speed = if b.hunger < 0.3 then trot else walk
			if b.model:GetAttribute("Accion") == "Comer" then
				b.model:SetAttribute("Accion", nil)
			end
		else
			b.target = nil
			b.speed = 0
			b.face = flat(q - pos)
			eaters[corpse] = b
			if b.model:GetAttribute("Accion") ~= "Comer" then
				b.model:SetAttribute("Accion", "Comer")
				b.model:SetAttribute("AccionId", (b.model:GetAttribute("AccionId") :: number? or 0) + 1)
			end
		end
	elseif best == "Vigilar" then
		-- Parada, cabeza alta, mirando alrededor (el animador mira solo); un rato largo.
		if now - b.since < 0.1 then
			b.until_ = now + b.rng:NextNumber(10, 18)
		end
		b.target = nil
		b.speed = 0
		if threat then
			b.face = flat((posOf(threat) :: Vector3) - pos)
		end
	elseif best == "Jugar" then
		-- Trotecitos cortos alrededor de la madre (o de su casa).
		if now - b.since < 0.1 then
			b.until_ = now + b.rng:NextNumber(4, 7)
		end
		if not b.target or flat(b.target - pos).Magnitude < 1.5 then
			local center = if leader and leader ~= b then leader.root.Position else b.home
			local a = b.rng:NextNumber(0, 2 * math.pi)
			b.target = center + Vector3.new(math.cos(a), 0, math.sin(a)) * b.rng:NextNumber(3, 7)
		end
		b.speed = trot
	elseif best == "Acechar" then
		-- Quieta y agazapada; se queda un rato esperando que pase algo.
		if b.model:GetAttribute("Agazapado") ~= true then
			b.model:SetAttribute("Agazapado", true)
			b.until_ = now + b.rng:NextNumber(12, 22)
		end
		b.target = nil
		b.speed = 0
	end
end

-- ------------------------------------------------------------------------------------------
-- Necesidades

local function updateNeeds(b: Brain, dt: number)
	local posture = b.model:GetAttribute("Postura")
	local walk = speeds(b)
	local running = b.cur > walk * 1.5
	-- Descansando o durmiendo gasta menos (Lucas 2026-12-04, igual que el jugador).
	local spend = Growth.spendFactor(posture)
	b.hunger = math.max(0, b.hunger - dt * spend / (if running then 120 else 240))
	if b.behavior == "Carrona" and b.model:GetAttribute("Accion") == "Comer" and b.corpse then
		if b.corpse.Parent then
			-- Más lento que antes (Lucas 2026-12-04: la comida subía muy rápido): ~25 s de vacía a llena.
			local took = CreatureCombat.eatCorpse(b.corpse, dt * 0.02)
			b.hunger = math.min(1, b.hunger + took * 2)
		end
		if not b.corpse.Parent or b.corpse:GetAttribute("Hundiendo") or b.hunger > 0.97 then
			if b.hunger > 0.9 then
				b.fullAt = os.clock()
			end
			b.corpse = nil
			startBehavior(b, "Explorar")
		end
	elseif b.behavior == "Comer" then
		b.hunger = math.min(1, b.hunger + dt / 25)
	elseif b.behavior == "Excavar" and not SpeciesStats.eatsMeat(b.stats) then
		b.hunger = math.min(1, b.hunger + dt / 20)
	end
	b.thirst = math.max(0, b.thirst - dt * spend / (if running then 110 else 200))
	if b.behavior == "Beber" and b.model:GetAttribute("Accion") == "Beber" then
		b.thirst = math.min(1, b.thirst + dt / 15)
	end
	if posture == "Durmiendo" then
		b.energy = math.min(1, b.energy + dt / 25)
	elseif posture == "Acostado" or posture == "Enterrado" or (b.behavior == "Descansar" and b.cur < 0.5) then
		b.energy = math.min(1, b.energy + dt / 45)
	else
		b.energy = math.max(0, b.energy - dt / (if running then 150 else 600))
	end
	-- Ya descansada: se levanta sola. Dormida de noche (diurna) sigue durmiendo hasta que amanece; descansando,
	-- hasta tener la vida casi llena (si comió y tomó) y pasado su rato.
	local night = Lighting:GetAttribute("Noche") == true
	if b.behavior == "Dormir" and b.energy > 0.95 then
		local leader = b.group and b.group.leader
		local leaderSleeps = leader and leader ~= b and leader.behavior == "Dormir"
		if not leaderSleeps and not (night and not b.ai.nocturnal) then
			startBehavior(b, "Explorar")
		end
	elseif b.behavior == "Descansar" and b.energy > 0.9 and os.clock() >= b.until_ then
		local fed = b.hunger > 0.4 and b.thirst > 0.4
		if not (fed and hurt(b, 0.95)) then
			startBehavior(b, "Explorar")
		end
	end
end

-- ------------------------------------------------------------------------------------------
-- Vida: salud, crecimiento, muerte y huevos

local function speciesCount(name: string): number
	local n = 0
	for _, b in brains do
		if b.model:GetAttribute("Species") == name then
			n += 1
		end
	end
	for _, egg in CollectionService:GetTagged("HuevoIA") do
		if egg:GetAttribute("HuevoDe") == name then
			n += 1
		end
	end
	return n
end

-- Muere: cae floja (ragdoll) y queda el cadáver (sin IA) con carne para las carnívoras; después desaparece.
local function die(b: Brain)
	local m = b.model
	-- Empujón desde el último que la golpeó.
	local push: Vector3? = nil
	local killer = lastHitBy[m]
	local kp = killer and posOf(killer)
	if kp then
		local away = flat(b.root.Position - kp)
		if away.Magnitude > 0.1 then
			push = away.Unit * 8
		end
	end
	untrack(m)
	m:SetAttribute("IA", nil)
	m:SetAttribute("Muerta", true)
	m:SetAttribute("IA_Estado", "Muerta")
	m:SetAttribute("Agazapado", nil)
	m:SetAttribute("Grupo", nil)
	-- Carne: proporcional al tamaño; las presas traen una porción fija (meat: 25% de la barra de comida).
	m:SetAttribute("Carne", b.stats.meat or b.stats.maxHealth * b.scale / 100)
	CollectionService:AddTag(m, "Cadaver")
	Ragdoll.apply(m, push)
	task.delay(CORPSE_SECONDS, function()
		if m.Parent then
			CreatureCombat.sinkCorpse(m)
		end
	end)
end

-- Pone un huevo atrás suyo; eclosiona en una cría de su grupo.
local function layEgg(b: Brain)
	local name = b.model:GetAttribute("Species") :: string
	local def = (Species :: any)["Huevo" .. name]
	if not def then
		return
	end
	local cf = b.root.CFrame
	local p = cf.Position - cf.LookVector * b.bodyLen * 0.7
	local gy = groundAt(p) or p.Y
	local egg = CreatureBuilder.build(def, CFrame.new(p.X, gy, p.Z) * cf.Rotation, { age = 1 })
	egg:SetAttribute("HuevoDe", name)
	egg:SetAttribute("Grupo", if b.group then b.group.id else nil)
	egg:SetAttribute("Eclosion", os.clock() + HATCH_SECONDS / speedX())
	CollectionService:AddTag(egg, "HuevoIA")
	egg.Parent = b.model.Parent
end

local function hatch(egg: Model)
	local name = egg:GetAttribute("HuevoDe") :: string
	local def = (Species :: any)[name]
	local at = egg:GetPivot()
	local parent = egg.Parent
	local gid = egg:GetAttribute("Grupo")
	egg:Destroy()
	if not def or not parent then
		return
	end
	local p = at.Position
	local gy = groundAt(p) or p.Y
	local cria = CreatureBuilder.build(
		def,
		CFrame.new(p.X, gy, p.Z) * at.Rotation,
		{ age = 0, size = SpeciesStats.randomSize(name) }
	)
	cria:SetAttribute("IA", true)
	cria:SetAttribute("Rol", "Cria")
	if gid then
		cria:SetAttribute("Grupo", gid)
	end
	cria.Parent = parent
end

-- Cada medio segundo: vida según hambre, sed y descanso; edad y cuerpo; huevos.
local function life(b: Brain, dt: number)
	local m = b.model
	local maxHp = m:GetAttribute("VidaMax") :: number? or b.stats.maxHealth
	local hp = m:GetAttribute("Vida") :: number? or maxHp
	if hp <= 0 then
		die(b)
		return
	end
	local delta = 0
	-- Las omnívoras que no cazan (Hermitaño) dependen de la carroña que haya: por ahora no mueren de hambre
	-- (provisorio hasta modelar la comida).
	if b.hunger <= 0 and not (b.stats.diet == "Omnivoro" and not b.ai.hunter) then
		delta -= maxHp / 300 -- sin comida la vida baja despacio: ~5 min (sin agua igual; las dos, ~2.5)
	end
	if b.thirst <= 0 then
		delta -= maxHp / 300
	end
	if b.hunger > 0.4 and b.thirst > 0.4 then
		local posture = m:GetAttribute("Postura")
		local k = if posture == "Durmiendo" then 3 elseif posture then 2 else 1
		delta += maxHp / 180 * k
	end
	local newHp = math.clamp(hp + delta * dt, 0, maxHp)
	-- Solo si cambió algo que se note (cada atributo que cambia viaja a todos los clientes).
	if math.abs(newHp - hp) > maxHp * 0.002 or (newHp ~= hp and (newHp == maxHp or newHp == 0)) then
		m:SetAttribute("Vida", newHp)
	end
	if newHp <= 0 then
		die(b)
		return
	end
	-- Crece como el jugador: siempre, más rápido bien comida y tomada.
	if b.age < 1 then
		b.age = math.min(1, b.age + Growth.perSecond(b.hunger) * dt * speedX())
		local built = m:GetAttribute("EdadCuerpo") :: number? or b.age
		if b.age - built >= Growth.STEP or (b.age >= 1 and built < 1) then
			m:SetAttribute("Age", b.age)
			m:SetAttribute("EdadCuerpo", b.age)
			if CreatureBody.regrow(m, b.age) then
				b.scale = SpeciesStats.ageScale(b.age)
				b.bodyLen, b.tailLen = CreatureCombat.sizeOf(m)
				b.groundPos = nil
				local newMax = b.stats.maxHealth * b.scale
				m:SetAttribute("VidaMax", newMax)
				m:SetAttribute("Vida", newHp / maxHp * newMax)
			end
		end
		if b.age >= 0.5 and b.role == "Cria" then
			b.role = "Joven"
			m:SetAttribute("Rol", "Joven")
		end
	end
	-- Huevos: la adulta que manda en su grupo (o la solitaria), bien comida, tomada y sana.
	local now = os.clock()
	local breeder = b.role == "Madre" or b.role == "Lider" or (b.ai.social == "Solitaria" and b.group == nil)
	if b.age >= 1 and breeder and now >= b.nextEgg then
		b.nextEgg = now + b.rng:NextNumber(EGG_MINUTES[1], EGG_MINUTES[2]) * 60 / speedX()
		local name = m:GetAttribute("Species") :: string
		if
			b.hunger > 0.6
			and b.thirst > 0.6
			and newHp > maxHp * 0.7
			and not COMBAT[b.behavior]
			and b.behavior ~= "Huir"
			and speciesCount(name) < MAX_PER_SPECIES
		then
			layEgg(b)
		end
	end
end

-- ------------------------------------------------------------------------------------------
-- Movimiento

local TURN_RATE = 1.8 -- rad/s caminando; corriendo gira más abierto; peleando gira rápido

-- Radio de las criaturas sin IA (huevos y las de los jugadores), medido una vez.
local radiusOf: { [Model]: number } = setmetatable({}, { __mode = "k" }) :: any

-- Separación por posición: si otra criatura, un huevo o la criatura de un jugador se metió en su lugar,
-- se corre de a poco hacia afuera. Sin física (las criaturas son ancladas): barato y sin temblores.
-- Espacio personal entre NPC (Lucas: "como un metro", ~3 studs). Menor entre crías; ninguno con el
-- enemigo con el que pelea (si no, nunca llegaría a morder).
local PERSONAL_GAP = 3
local function gapBetween(b: Brain, ob: Brain): number
	if b.enemy == ob.model or ob.enemy == b.model then
		return 0
	end
	return PERSONAL_GAP * math.min(b.scale, ob.scale)
end

local function separate(b: Brain, pos: Vector3, dt: number): Vector3
	local push = Vector3.zero
	local r = b.bodyLen * 0.45
	for _, other in allCreatures do
		if other == b.model then
			continue
		end
		local op = other.PrimaryPart
		if not op or other:GetAttribute("Ragdoll") then
			continue
		end
		local off = flat(pos - op.Position)
		local d = off.Magnitude
		if d > 30 then
			continue -- lejos: ni calcular el radio
		end
		local ob = brains[other]
		local ro = if ob then ob.bodyLen * 0.45 else radiusOf[other]
		if not ro then
			local size = other:GetExtentsSize()
			ro = math.max(size.X, size.Z) * (if other:GetAttribute("Jugador") then 0.3 else 0.5)
			radiusOf[other] = ro
		end
		local minD = r + (ro :: number) + (if ob then gapBetween(b, ob) else 0)
		if d > 0.01 and d < minD then
			push += off.Unit * (minD - d)
		end
	end
	return push * math.min(1, 6 * dt)
end

-- Calcula la nueva CFrame de la Root (o nil si no se movió: no se escribe ni se replica).
local function move(b: Brain, dt: number): CFrame?
	local cf = b.root.CFrame
	local pos = cf.Position
	local target = b.target
	local posture = b.model:GetAttribute("Postura")
	local locked = posture ~= nil or os.clock() < b.lockedUntil
	local want = 0
	local dir: Vector3? = nil
	b.moveCount += 1
	if target and not locked then
		local to = flat(target - pos)
		local dist = to.Magnitude
		if dist > 1 then
			local steer = to.Unit
			-- Separación de compañeros y otras criaturas cercanas.
			for other, ob in brains do
				if other ~= b.model then
					local off = flat(pos - ob.root.Position)
					local minD = (b.bodyLen + ob.bodyLen) * 0.45 + gapBetween(b, ob) * 1.3
					local d = off.Magnitude
					if d > 0.01 and d < minD then
						steer += off.Unit * (minD - d) / minD * 1.5
					end
				end
			end
			-- Cerco u obstáculo adelante: girar hacia el lado libre (el rayo, cada 3 movimientos).
			if b.moveCount % 3 == 0 then
				local ahead = cf.LookVector * (b.bodyLen + b.cur * 0.6)
				-- A la altura del travesaño de abajo del cerco (a 1 stud pasaba entre los postes).
				local hit = workspace:Raycast(pos + Vector3.new(0, 2.25 + b.hover, 0), ahead, obstacleParams)
				b.obstacle = Vector3.zero
				if hit and hit.Instance ~= workspace.Terrain then
					local n = flat(hit.Normal)
					if n.Magnitude > 0.1 then
						b.obstacle = n.Unit * 2
					end
				end
			end
			steer += b.obstacle
			if steer.Magnitude > 0.01 then
				dir = steer.Unit
			end
			want = b.speed * math.clamp(dist / 3, 0.3, 1)
		end
	end
	if not dir and b.face and not locked and b.face.Magnitude > 0.1 then
		dir = b.face.Unit -- parada mirando a algo (rival, agua, el que se acerca)
	end
	local yaw = 0
	if dir then
		-- Girar hacia la dirección deseada con velocidad de giro limitada; frena en curvas cerradas.
		local look = cf.LookVector
		local have = math.atan2(-look.X, -look.Z)
		local wantYaw = math.atan2(-dir.X, -dir.Z)
		local diff = (wantYaw - have + math.pi) % (2 * math.pi) - math.pi
		local rate = TURN_RATE / (1 + b.cur / 12) * (if COMBAT[b.behavior] then 2.5 else 1)
		yaw = math.clamp(diff, -rate * dt, rate * dt)
		if math.abs(yaw) < 0.002 then
			yaw = 0
		end
		want *= math.clamp(1 - math.abs(diff) / 1.6, 0.15, 1)
	end
	-- Nadando va a la velocidad de nado de su especie (Picón rápido, las demás lento).
	local sw = b.stats.swim
	if b.swimming and sw and want > 0 then
		local walk = speeds(b)
		local k = walk / b.stats.walk
		want = (if b.speed > walk * 1.2 then sw.sprint else sw.speed) * k * math.min(1, want / math.max(0.1, b.speed))
	end
	-- Las presas arrancan de golpe al asustarse (antes tardaban ~1 s en tomar velocidad).
	local accel = if b.style == PreyAI.STYLE then 14 else 5
	b.cur += math.clamp(want - b.cur, -8 * dt, accel * dt)
	if b.cur < 0.05 and want == 0 then
		b.cur = 0
	end
	local moved = false
	if yaw ~= 0 then
		cf = cf * CFrame.Angles(0, yaw, 0)
		moved = true
	end
	if b.cur > 0 then
		cf += cf.LookVector * b.cur * dt
		moved = true
	end
	if posture == nil then -- acostada o dormida no se desliza
		local push = separate(b, cf.Position, dt)
		if push.Magnitude > 0.001 then
			cf += push
			moved = true
		end
	end
	-- Nadie sale del zoo (Lucas 2026-12-04): se frena contra el borde.
	if moved then
		local inside = ZooBounds.clamp(cf.Position, 3)
		if inside ~= cf.Position then
			cf = CFrame.new(inside) * cf.Rotation
		end
	end
	-- Suelo: solo se vuelve a medir si se movió (quieta, el suelo no cambia).
	local prof = Swim.profile(b.model)
	if not b.groundPos or flat(cf.Position - b.groundPos).Magnitude > 0.3 then
		b.groundY = groundAt(cf.Position)
		b.groundPos = cf.Position
		local swimming, surface = Swim.update(b.model, cf.Position, prof)
		b.swimming, b.surfaceY = swimming, surface
	end
	local gy = b.groundY
	if gy then
		local wantY = gy + b.hover
		if b.swimming and prof and b.surfaceY then
			-- Flota: el centro del cuerpo a la altura de flote de su especie (y la Root, que va más abajo, igual).
			local bodyY = b.model:GetAttribute("AlturaCuerpo") :: number? or prof.bodyY
			wantY = math.max(wantY, b.surfaceY + prof.float - bodyY + b.hover)
		end
		if math.abs(cf.Y - wantY) > 0.01 then
			local y = cf.Y + (wantY - cf.Y) * math.min(1, 10 * dt)
			cf = CFrame.new(cf.X, y, cf.Z) * cf.Rotation
			moved = true
		end
	end
	return if moved then cf else nil
end

-- ------------------------------------------------------------------------------------------
-- Bucle

local lifeT: { [Brain]: number } = setmetatable({}, { __mode = "k" }) :: any
local nextHatchCheck = 0
local moveParts: { BasePart } = {}
local moveCFs: { CFrame } = {}

RunService.Heartbeat:Connect(function(dt)
	local now = os.clock()
	table.clear(moveParts)
	table.clear(moveCFs)
	for model, b in brains do
		if not model.Parent or not b.root.Parent then
			untrack(model)
			continue
		end
		local dist = b.lastPlayerDist
		if now >= b.nextThink then
			think(b)
			if not brains[model] then
				continue
			end
			-- Las crías reaccionan más lento.
			local slow = 1.6 - 0.6 * b.age
			local every = if COMBAT[b.behavior]
					or b.behavior == "Huir"
					or b.behavior == "Estampida"
				then THINK_COMBAT
				elseif dist > SLEEP_DIST then THINK_ASLEEP
				elseif dist > NEAR_DIST then THINK_FAR
				else THINK_NEAR * slow
			b.nextThink = now + every * b.rng:NextNumber(0.8, 1.2)
		end
		updateNeeds(b, dt)
		lifeT[b] = (lifeT[b] or 0) + dt
		if lifeT[b] >= 0.5 then
			local t = lifeT[b]
			lifeT[b] = 0
			life(b, t)
			if not brains[model] then
				continue -- murió
			end
		end
		-- Movimiento con LOD: cerca de un jugador cada cuadro, más lejos menos seguido, muy lejos nada.
		if dist < SLEEP_DIST then
			b.moveAcc += dt
			local step = if dist < NEAR_DIST then 0 elseif dist < MID_DIST then 1 / 15 else 1 / 5
			if b.moveAcc >= step then
				local cf = move(b, math.min(b.moveAcc, 0.25))
				b.moveAcc = 0
				if cf then
					table.insert(moveParts, b.root)
					table.insert(moveCFs, cf)
				end
			end
		end
	end
	if #moveParts > 0 then
		workspace:BulkMoveTo(moveParts, moveCFs, Enum.BulkMoveMode.FireCFrameChanged)
	end
	-- Huevos puestos por la IA: eclosionan a su hora.
	if now >= nextHatchCheck then
		nextHatchCheck = now + 1
		for _, egg in CollectionService:GetTagged("HuevoIA") do
			local at = egg:GetAttribute("Eclosion") :: number?
			if egg:IsA("Model") and at and now >= at then
				hatch(egg)
			end
		end
	end
end)
