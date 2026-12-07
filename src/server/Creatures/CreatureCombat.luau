--!strict
-- Golpes de criaturas (jugadores o IA): coletazo y cabezazo. Calcula a quién alcanza en el momento
-- del impacto de la animación y aplica daño a personajes con Humanoid; a las criaturas IA les avisa
-- con atributos (AtacadoPor / AtacadoEn) para que reaccionen.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local SpeciesStats = require(ReplicatedStorage.Shared.Creatures.SpeciesStats)

local CreatureCombat = {}

-- Momento del impacto dentro de cada animación (segundos) y duración total.
CreatureCombat.TIMING = {
	Coletazo = { hit = 0.55, total = 1.5 },
	Cabezazo = { hit = 0.4, total = 1 },
	Mordisco = { hit = 0.45, total = 1.1 },
	Pinzazo = { hit = 0.42, total = 1.0 },
	Empujon = { hit = 0.4, total = 1.1 },
	Mazazo = { hit = 0.58, total = 1.4 },
	Pisoton = { hit = 0.7, total = 1.4 },
	Coz = { hit = 0.38, total = 0.9 },
	Picazo = { hit = 0.42, total = 1.1 },
}

-- Ataques de frente que van hacia donde mira la cabeza (la cámara del jugador), no hacia donde
-- apunta el cuerpo (pedido de Lucas, 2026-12-02).
local AIMED = { Mordisco = true, Mazazo = true, Cabezazo = true, Picazo = true }

local function sizeOf(model: Model): (number, number)
	local rear = model:FindFirstChild("Rear") :: BasePart?
	local chest = model:FindFirstChild("Chest") :: BasePart?
	local len = (if rear then rear.Size.Z else 3) + (if chest then chest.Size.Z else 3)
	local tail = 0
	for i = 1, 8 do
		local seg = model:FindFirstChild("Tail" .. i) :: BasePart?
		if seg then
			tail += seg.Size.Z
		end
	end
	return len, tail
end

-- Caja de cada modelo (cacheada un instante: GetBoundingBox recorre todas las piezas).
local boxCache: { [Model]: { cf: CFrame, half: Vector3, at: number } } = setmetatable({}, { __mode = "k" }) :: any
local function boxOf(m: Model): (CFrame, Vector3)
	local now = os.clock()
	local c = boxCache[m]
	if not c or now - c.at > 0.15 then
		local cf, size = m:GetBoundingBox()
		c = { cf = cf, half = size / 2, at = now }
		boxCache[m] = c
	end
	local cc = c :: { cf: CFrame, half: Vector3, at: number }
	return cc.cf, cc.half
end

-- Punto de la caja de un modelo más cercano a p (p mismo si está adentro).
function CreatureCombat.closestPoint(m: Model, p: Vector3): Vector3
	local cf, half = boxOf(m)
	local rel = cf:PointToObjectSpace(p)
	return cf:PointToWorldSpace(
		Vector3.new(
			math.clamp(rel.X, -half.X, half.X),
			math.clamp(rel.Y, -half.Y, half.Y),
			math.clamp(rel.Z, -half.Z, half.Z)
		)
	)
end

-- ¿El golpe kind, tirado desde cf (atacante con ese largo de cuerpo y de cola), alcanza al modelo t?
-- Se mide contra la parte del cuerpo de t más cercana (su caja), no contra su centro: contra criaturas
-- grandes (Musgo, Vigía) los golpes de frente nunca llegaban al centro y la IA "no acertaba"
-- (Lucas 2026-12-03). Las áreas son además un poco más generosas que antes.
function CreatureCombat.reaches(cf: CFrame, bodyLen: number, tailLen: number, kind: string, t: Model): boolean
	local back = kind == "Coletazo" or kind == "Coz"
	-- Origen: la punta de donde sale el golpe (hocico adelante, ancas atrás).
	local origin = cf.Position + cf.LookVector * (if back then -bodyLen * 0.5 else bodyLen * 0.5)
	local q = CreatureCombat.closestPoint(t, origin)
	local rel = cf:PointToObjectSpace(q)
	local dist = Vector3.new(rel.X, 0, rel.Z).Magnitude
	if math.abs(rel.Y) > bodyLen * 1.2 + 2 then
		return false -- muy arriba o muy abajo
	end
	if kind == "Coletazo" then
		-- Semicírculo detrás del animal (+Z es atrás), de radio medio cuerpo + cola.
		return rel.Z >= -bodyLen * 0.1 and dist < bodyLen * 0.55 + tailLen + 0.5
	elseif kind == "Coz" then
		-- Patada de caballo: atrás, cerca (las patas traseras), un poco más ancho que el cuerpo.
		return rel.Z > 0 and dist < bodyLen * 1.25 + 0.5 and math.abs(rel.X) < bodyLen * 0.7
	elseif kind == "Picazo" then
		-- Estira el cuello: muerde más lejos que un mordisco, en un cono más angosto.
		return rel.Z < bodyLen * 0.1 and dist < bodyLen * 1.4 + 0.8 and math.abs(rel.X) < bodyLen * 0.55 + 0.4
	elseif kind == "Mazazo" then
		-- Cuello largo: la cabeza cae lejos adelante.
		return rel.Z < bodyLen * 0.1 and dist < bodyLen * 1.65 + 0.5 and math.abs(rel.X) < bodyLen * 0.75
	end
	-- Cabezazo, mordisco, pinzazo, empujón, pisotón: adelante, cerca, con un cono ancho.
	return rel.Z < bodyLen * 0.1 and dist < bodyLen * 1.05 + 0.8 and math.abs(rel.X) < bodyLen * 0.65 + 0.4
end

-- Largo de cuerpo y de cola del atacante (para la IA, que decide si ya está a tiro).
CreatureCombat.sizeOf = function(m: Model): (number, number)
	return sizeOf(m)
end

-- Candidatos: personajes de jugadores y criaturas (menos el atacante y los huevos).
local function targets(attacker: Model): { Model }
	local out = {}
	for _, p in game:GetService("Players"):GetPlayers() do
		local ch = p.Character
		if ch and ch ~= attacker and ch.PrimaryPart then
			table.insert(out, ch)
		end
	end
	for _, m in CollectionService:GetTagged("Creature") do
		if m ~= attacker and m:IsA("Model") and m.PrimaryPart and m:FindFirstChild("Rear") then
			if not table.find(out, m) then
				table.insert(out, m)
			end
		end
	end
	return out
end

-- Aplica el golpe al instante (llamar en el momento del impacto). Devuelve los modelos alcanzados.
-- early: presas (atributo Presa) que estaban a tiro al empezar el golpe. Son chicas y arrancan a escapar en
-- cuanto ven venir el golpe: sin esto, en la carga del golpe (~0.45 s) ya se habían ido y nunca se les pegaba
-- (Lucas 2026-12-04). Les pega si siguen cerca (un cuerpo más de margen).
function CreatureCombat.resolve(
	attacker: Model,
	kind: string,
	attackerName: string,
	runK: number?,
	early: { [Model]: Vector3 }?
): { Model }
	local root = attacker.PrimaryPart
	if not root or not attacker.Parent then
		return {}
	end
	local species = attacker:GetAttribute("Species") :: string? or ""
	local stats = SpeciesStats.get(species)
	local age = attacker:GetAttribute("Age") :: number? or 1
	local scale = SpeciesStats.ageScale(age)
	local bodyLen, tailLen = sizeOf(attacker)
	local cf = root.CFrame
	local look = attacker:GetAttribute("Mirar")
	if AIMED[kind] and typeof(look) == "Vector2" then
		cf *= CFrame.Angles(0, look.X, 0) -- la cabeza gira hasta ±1.3 rad con la cámara
	end
	local hits = {}
	local group = attacker:GetAttribute("Grupo")
	for _, t in targets(attacker) do
		if group and t:GetAttribute("Grupo") == group then
			continue -- no pegarle a la propia familia/manada
		end
		if t:GetAttribute("Muerta") then
			continue -- cadáveres: se comen, no se pelean
		end
		local hit = CreatureCombat.reaches(cf, bodyLen, tailLen, kind, t)
		local seen = early and early[t]
		if not hit and seen and t.PrimaryPart then
			local gap = ((CreatureCombat.closestPoint(t, cf.Position) - cf.Position) * Vector3.new(1, 0, 1)).Magnitude
			-- Lo que corrió la presa durante la carga del golpe también cuenta (huye a ~20 studs/s: en 0.45 s
			-- se alejaba 9 studs y el golpe nunca llegaba, Lucas 2026-12-05).
			local fled = math.min(((t.PrimaryPart.Position - seen) * Vector3.new(1, 0, 1)).Magnitude, 18)
			hit = gap < bodyLen * 2 + tailLen * (if kind == "Coletazo" then 1 else 0) + 5 + fled
		end
		-- Enterrado (Hermitaño): intocable.
		if hit and t:GetAttribute("Postura") == "Enterrado" then
			hit = false
		end
		if hit then
			table.insert(hits, t)
			local dmg = if stats then SpeciesStats.attackDamage(stats, kind) * scale else 10
			-- Corriendo pega más fuerte (cabezazo de la Vigía).
			local bonus = stats and stats.runBonus and stats.runBonus[kind]
			if bonus and runK then
				dmg *= 1 + bonus * runK
			end
			-- Caparazón: el que recibe el golpe puede tener armadura.
			local tStats = SpeciesStats.get(t:GetAttribute("Species") :: string? or "")
			dmg *= if tStats and tStats.armor then tStats.armor else 1
			CreatureCombat.damage(t, dmg)
			t:SetAttribute("AtacadoPor", attackerName)
			t:SetAttribute("AtacadoEn", os.clock())
			t:SetAttribute("Golpe", os.clock()) -- el cliente salpica sangre
		end
	end
	return hits
end

-- Daño: a los personajes con Humanoid (jugadores) por el Humanoid; a las criaturas IA por su atributo Vida
-- (CreatureAI las mata cuando llega a 0).
function CreatureCombat.damage(t: Model, dmg: number)
	local hum = t:FindFirstChildOfClass("Humanoid")
	if hum then
		hum:TakeDamage(dmg)
		return
	end
	local vida = t:GetAttribute("Vida") :: number?
	if vida then
		t:SetAttribute("Vida", math.max(0, vida - dmg))
	end
end

-- ¿Está viva? (jugador con vida o criatura IA con Vida > 0; los cadáveres no).
function CreatureCombat.alive(t: Model): boolean
	if t:GetAttribute("Muerta") then
		return false
	end
	local hum = t:FindFirstChildOfClass("Humanoid")
	if hum then
		return hum.Health > 0
	end
	local vida = t:GetAttribute("Vida") :: number?
	return vida == nil or vida > 0
end

-- Cadáver con carne más cercano a una posición (dentro de range).
function CreatureCombat.nearestCorpse(pos: Vector3, range: number): Model?
	local best, bestD = nil, range
	for _, m in CollectionService:GetTagged("Cadaver") do
		if m:IsA("Model") and m.PrimaryPart and (m:GetAttribute("Carne") :: number? or 0) > 0 then
			local d = ((m.PrimaryPart.Position - pos) * Vector3.new(1, 0, 1)).Magnitude
			if d < bestD then
				best, bestD = m, d
			end
		end
	end
	return best
end

-- El cadáver se hunde despacio en el suelo y desaparece (Lucas 2026-12-04: al terminarse o al pasar su tiempo).
-- Deja de ser cadáver enseguida (nadie más lo come ni lo huele).
local SINK_SECONDS = 6
function CreatureCombat.sinkCorpse(corpse: Model)
	if corpse:GetAttribute("Hundiendo") or not corpse.Parent then
		return
	end
	corpse:SetAttribute("Hundiendo", true)
	corpse:SetAttribute("Carne", 0)
	CollectionService:RemoveTag(corpse, "Cadaver")
	local _, size = corpse:GetBoundingBox()
	local depth = size.Y + 1
	local parts: { [BasePart]: CFrame } = {}
	for _, d in corpse:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			d.CanQuery = false
			parts[d] = d.CFrame
		end
	end
	task.spawn(function()
		local t0 = os.clock()
		while corpse.Parent do
			local k = math.min(1, (os.clock() - t0) / SINK_SECONDS)
			local down = Vector3.new(0, -depth * k * k * (3 - 2 * k), 0)
			for p, cf in parts do
				p.CFrame = cf + down
			end
			if k >= 1 then
				break
			end
			task.wait(1 / 15)
		end
		corpse:Destroy()
	end)
end

-- Come de un cadáver: le saca carne. Es uno solo para todos (Lucas 2026-12-04): lo que comen los NPC se le
-- termina también al jugador. Cuando se termina, se hunde. Devuelve cuánto comió.
function CreatureCombat.eatCorpse(corpse: Model, amount: number): number
	local meat = corpse:GetAttribute("Carne") :: number? or 0
	local took = math.min(meat, amount)
	meat -= took
	corpse:SetAttribute("Carne", meat)
	if meat <= 1e-4 then
		CreatureCombat.sinkCorpse(corpse)
	end
	return took
end

function CreatureCombat.feed(model: Model, amount: number)
	local food = model:GetAttribute("Hambre") :: number?
	if food then
		model:SetAttribute("Hambre", math.min(1, food + amount))
	end
end

-- Pone la animación (atributos) y programa el impacto. Devuelve la duración o nil si no aplica.
function CreatureCombat.attack(attacker: Model, kind: string, attackerName: string): number?
	local timing = CreatureCombat.TIMING[kind]
	if not timing then
		return nil
	end
	local hitAt, total = timing.hit, timing.total
	attacker:SetAttribute("Accion", kind)
	attacker:SetAttribute("AccionId", (attacker:GetAttribute("AccionId") :: number? or 0) + 1)
	local id = attacker:GetAttribute("AccionId")
	-- Velocidad durante la carga del golpe (sirve para jugadores con física y para la IA anclada).
	local root = attacker.PrimaryPart
	local p0 = root and root.Position
	-- Presas a tiro ahora (ver resolve).
	local early: { [Model]: Vector3 } = {}
	if root then
		local bodyLen, tailLen = sizeOf(attacker)
		local cf0 = root.CFrame
		local look = attacker:GetAttribute("Mirar")
		if AIMED[kind] and typeof(look) == "Vector2" then
			cf0 *= CFrame.Angles(0, look.X, 0)
		end
		local back = kind == "Coletazo" or kind == "Coz"
		-- Auto-apuntado (Lucas 2026-12-04: "no les puedo pegar a las ratitas"): la presa más cercana dentro de
		-- un cono ancho adelante (o atrás en coletazo/coz) queda fijada aunque el golpe no la toque de lleno.
		local lock: Model? = nil
		local lockD = bodyLen * 2.5 + 6 + (if back then tailLen else 0)
		for _, m in CollectionService:GetTagged("Creature") do
			if m:GetAttribute("Presa") and m.PrimaryPart and not m:GetAttribute("Muerta") then
				if CreatureCombat.reaches(cf0, bodyLen * 1.3, tailLen, kind, m) then
					early[m] = m.PrimaryPart.Position
				end
				local rel = cf0:PointToObjectSpace(CreatureCombat.closestPoint(m, cf0.Position))
				local fwd = if back then rel.Z else -rel.Z -- +Z es atrás
				local d = Vector3.new(rel.X, 0, rel.Z).Magnitude
				-- Cono de ~60° a cada lado, medido desde un poco detrás del hocico.
				if fwd > -bodyLen * 0.3 and math.abs(rel.X) < (fwd + bodyLen * 0.5) * 1.75 and d < lockD then
					lock, lockD = m, d
				end
			end
		end
		if lock then
			early[lock] = (lock.PrimaryPart :: BasePart).Position
		end
	end
	task.delay(hitAt, function()
		if attacker:GetAttribute("AccionId") == id then
			local runK = 0
			local stats = SpeciesStats.get(attacker:GetAttribute("Species") :: string? or "")
			local r = attacker.PrimaryPart
			if stats and r and p0 then
				local v = ((r.Position - p0) * Vector3.new(1, 0, 1)).Magnitude / hitAt
				local k = SpeciesStats.speedScale(
					attacker:GetAttribute("Age") :: number? or 1,
					attacker:GetAttribute("Size") :: number?,
					attacker:GetAttribute("Species") :: string?
				)
				local walk, sprint = stats.walk * k, stats.sprint * k
				runK = math.clamp((v - walk) / math.max(sprint - walk, 0.1), 0, 1)
			end
			CreatureCombat.resolve(attacker, kind, attackerName, runK, early)
		end
	end)
	task.delay(total, function()
		if attacker:GetAttribute("AccionId") == id and attacker:GetAttribute("Accion") == kind then
			attacker:SetAttribute("Accion", nil)
		end
	end)
	return total
end

return CreatureCombat
