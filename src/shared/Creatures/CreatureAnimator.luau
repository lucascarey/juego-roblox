--!strict
-- Animación procedural de criaturas de cajas (corre en el cliente: Motor6D.Transform no se replica).
-- Lee el movimiento de la Root (que mueve el servidor) y de ahí saca todo:
--   - Paso: caminata en secuencia lateral que pasa a trote (pares diagonales) con la velocidad.
--     La zancada se calcula con el largo real de la pata, así las patas de apoyo no patinan.
--   - Cuerpo: baja cuando las patas de apoyo se inclinan, rola y flexiona la columna al girar.
--   - Cuello y cabeza: compensan el cabeceo del cuerpo, adelantan los giros y miran alrededor en reposo.
--   - Cola, antenas y barba: resortes con inercia (se quedan atrás y rebotan cuando el cuerpo acelera).
--   - Terreno: rayos bajo cada cadera; el cuerpo se inclina con la pendiente y cada pata dobla la
--     rodilla (IK de dos huesos) para apoyar en el suelo real, manteniéndose vertical.
--   - Reposo: respiración y cambio de peso.
--   - Acciones (atributos "Accion"/"AccionId" que pone el servidor): "Comer", "Excavar",
--     "Coletazo" y "Cabezazo".
--   - Postura (atributo "Postura"): "Acostado" y "Durmiendo" (cabeza al suelo). Se acuesta de adelante
--     hacia atrás y se levanta al revés, sin saltos; dormido tarda más en levantarse.
--   - En el aire (salto o caída) recoge las patas y al caer amortigua.
--   - Eventos para sonido y partículas (onEvent): Pisada, Caida, Salto, Rascada, Latigazo, ColaGolpe,
--     Embestida, CabezaGolpe, Frenada, Resoplido, RespiraDormida.
-- Funciona con cualquier especie que use los nombres de piezas de tools/creatures.py.

local Players = game:GetService("Players")
local SpeciesStats = require(script.Parent.SpeciesStats)
local Swim = require(script.Parent.Swim)
local RunService = game:GetService("RunService")

local CreatureAnimator = {}
CreatureAnimator.__index = CreatureAnimator

-- En el cliente: el jugador local mueve la cabeza de su criatura con la cámara.
local LOCAL_ID = if RunService:IsClient() and Players.LocalPlayer then Players.LocalPlayer.UserId else nil

local TAU = 2 * math.pi
-- Pose de reposo de los pétalos en el modelo (tools/creatures.py, tilt): el animador la descuenta.
local PETAL_REST = math.rad(43)
local TIP_REST = math.rad(30)

type Spring = { x: number, v: number }
type Chain = {
	motors: { Motor6D },
	kind: string, -- "up" (antenas), "down" (barba), "back" (cola)
	crin: boolean?, -- colas de crin (Vigía): corriendo se tiran hacia atrás
	base: BasePart,
	a: { Spring }, -- eje X (cabeceo)
	b: { Spring }, -- eje Z (up/down) o Y (back)
	r: { number }, -- distancia de cada pieza a la base, para convertir desplazamiento en ángulo
	freq: { number },
	damp: number,
	prev: CFrame,
	fr: Vector3?, -- entrada filtrada (giro)
	fd: Vector3?, -- entrada filtrada (desplazamiento)
	fix: { number }?, -- cola acostada: corrección por bloque hasta tocar el suelo
	phase: number?, -- púas: desfase del tambaleo propio de cada una
	rest0: { number }, -- caída de reposo de cada articulación (del modelo), para enderezar la cola al correr
	restYaw0: { number }, -- giro de costado de reposo (la punta enroscada de Grieta), ídem
}
type Leg = {
	upper: Motor6D,
	lower: Motor6D?,
	front: boolean,
	left: boolean,
	hip: Vector3, -- cadera en el espacio de la Root, en reposo
	a: number, -- cadera a rodilla
	b: number, -- rodilla al tobillo
	D0: number, -- cadera al tobillo en reposo (= a + b si la pata está recta; menos si está doblada)
	shorten: Spring, -- cuánto tiene que acortarse para apoyar en el suelo real
	swing: number, -- ángulo de paso del último cuadro (para buscar el suelo donde está el pie)
	plant: Vector3?, -- quieta: dónde quedó apoyado el pie (en el mundo)
	wasStance: boolean,
	lastStep: number,
	foot: Motor6D?, -- pie aparte (se mantiene plano)
	-- Pata de raptor (digitígrada): muslo, caña y metatarso (el "talón" levantado es la articulación
	-- que se ve doblada hacia atrás). El metatarso se mantiene paralelo al muslo (pantógrafo), así la
	-- pata se resuelve como una de dos tramos: a = muslo + metatarso, b = caña.
	meta: Motor6D?,
	metaPart: BasePart?,
	aFem: number, -- largo del muslo solo
	lieHip: number, -- acostada: giros desde el reposo para muslo a 45° adelante, caña acostada
	lieKnee: number, -- hacia atrás y metatarso plano en el piso hacia adelante
	lieMeta: number,
	plantW: Spring,
	footLift: number, -- en reposo, altura del extremo de la pata sobre el piso (un pie aparte queda abajo)
	restDir: Vector3, -- en reposo, dirección cadera -> tobillo en el marco de la articulación (C0)
	settleFrom: Vector3?, -- quieta: paso corto para acomodar un pie que quedó lejos de la cadera
	settleTo: Vector3?,
	settleT0: number?,
	stPlant: Vector3?, -- caminando: dónde apoyó el pie en este paso (queda fijo en el mundo hasta que despega)
	lieTuckHip: number?, -- acostada con las delanteras recogidas bajo el pecho (Vigía): giros desde el reposo
	lieTuckKnee: number?,
	elbow: boolean?, -- brazo: el codo dobla hacia atrás (la IK resuelve el triángulo para el otro lado)
	sitFrom: Vector3?, -- sentándose: dónde estaba el pie al empezar
	stW: Spring?,
}

-- Los rayos al suelo ignoran a todas las criaturas.
local groundParams = RaycastParams.new()
groundParams.IgnoreWater = true -- el agua no es piso: las patas pisan el fondo
groundParams.FilterType = Enum.RaycastFilterType.Exclude
local ignored: { Instance } = {}
-- Superficie del agua (para que la cabeza llegue justo al agua al beber).
local waterParams = RaycastParams.new()
waterParams.IgnoreWater = false
waterParams.FilterType = Enum.RaycastFilterType.Include
waterParams.FilterDescendantsInstances = { workspace.Terrain }

local function newSpring(): Spring
	return { x = 0, v = 0 }
end

-- Resorte amortiguado (Euler semi-implícito), definido por frecuencia (Hz) y amortiguación (1 = crítico).
local function step(s: Spring, target: number, freq: number, damp: number, dt: number)
	local w = TAU * freq
	-- Subpasos para que sea estable aunque el cuadro sea lento (Euler diverge con w*dt > ~2).
	local n = math.ceil(w * dt / 0.5)
	local h = dt / n
	for _ = 1, n do
		s.v += (w * w * (target - s.x) - 2 * damp * w * s.v) * h
		s.x += s.v * h
	end
end

-- Picón parada (brazos, Lucas 2026-12-10): cuánto se abre el codo y cuánto vuelve el antebrazo (x ARM_ROLL).
local ARM_ROLL = 0.6
local FOREARM_BACK = 1.15

local function smooth(k: number): number
	return k * k * (3 - 2 * k)
end

local function lerp(a: number, b: number, t: number): number
	return a + (b - a) * t
end

local function motorsByName(model: Model): { [string]: Motor6D }
	local out = {}
	for _, d in model:GetDescendants() do
		if d:IsA("Motor6D") then
			out[d.Name] = d
		end
	end
	return out
end

local function newChain(motors: { Motor6D }, kind: string, freqs: { number }, damp: number): Chain?
	if #motors == 0 then
		return nil
	end
	local base = motors[1].Part0 :: BasePart
	local r, dist = {}, 0
	for i, m in motors do
		local len = (m.Part1 :: BasePart).Size.Magnitude * 0.5
		r[i] = dist + len * 0.5
		dist += len
	end
	local a, b, freq, rest0, restYaw0 = {}, {}, {}, {}, {}
	for i, m in motors do
		a[i], b[i] = newSpring(), newSpring()
		freq[i] = freqs[math.min(i, #freqs)]
		local rx, ry = m.C0:ToEulerAnglesXYZ()
		rest0[i], restYaw0[i] = rx, ry
	end
	return {
		motors = motors,
		kind = kind,
		base = base,
		a = a,
		b = b,
		r = r,
		freq = freq,
		damp = damp,
		prev = base.CFrame,
		rest0 = rest0,
		restYaw0 = restYaw0,
	}
end

function CreatureAnimator.new(model: Model)
	local root = model.PrimaryPart :: BasePart
	local m = motorsByName(model)
	local self = setmetatable({}, CreatureAnimator)
	self.model = model
	self.root = root
	self.m = m
	self.isEgg = m.Capa1 ~= nil

	-- Pieza raíz del cuerpo (la que cuelga de la Root) y columna.
	for _, motor in m do
		if motor.Part0 == root then
			self.body = motor
		end
	end
	self.spine = if m.Chest and m.Chest ~= self.body then m.Chest else nil
	-- Inclinación de fábrica del pecho respecto del anca (Picón: -16°): nadando se endereza.
	self.chestRestX = 0
	if self.spine then
		local rx = (self.spine.C0 * self.spine.C1:Inverse()):ToEulerAnglesXYZ()
		self.chestRestX = -rx
	end
	-- Bípeda: tiene patas traseras pero no delanteras (camina, corre y excava distinto).
	self.biped = m.LegBUL ~= nil and m.LegFUL == nil
	-- Brazos (Picón, como un espinosaurio): las delanteras doblan el codo hacia atrás, al revés que una pata.
	local armStats = SpeciesStats.get(model:GetAttribute("Species") :: string? or "")
	local armElbow = armStats ~= nil and armStats.armElbow == true

	-- Pose de reposo armada desde las articulaciones (las posiciones vivas pueden no estar resueltas
	-- todavía cuando la criatura recién llega por streaming).
	local rest: { [BasePart]: CFrame } = { [root] = CFrame.identity }
	local pending = {}
	for _, motor in m do
		table.insert(pending, motor)
	end
	while #pending > 0 do
		local progressed = false
		for i = #pending, 1, -1 do
			local motor = pending[i]
			local p0 = rest[motor.Part0 :: BasePart]
			if p0 then
				rest[motor.Part1 :: BasePart] = p0 * motor.C0 * motor.C1:Inverse()
				table.remove(pending, i)
				progressed = true
			end
		end
		if not progressed then
			break
		end
	end
	-- Piso en reposo: el punto más bajo de las patas (pies, dedos) si las tiene; si no, de toda la criatura.
	-- (Una boca o cabeza grande de cría puede quedar más abajo que los pies y no es el apoyo.)
	local hasLegs = m.LegBUL ~= nil or m.LegFUL ~= nil
	local function isLeg(name: string): boolean
		return name:match("^Leg") ~= nil
			or name:match("^Foot") ~= nil
			or name:match("^Toe") ~= nil
			or name:match("^Claw") ~= nil
			or name:match("^Paw") ~= nil
	end
	local lowest = math.huge
	for part, cf in rest do
		if part ~= root and (not hasLegs or isLeg(part.Name)) then
			local half = part.Size / 2
			for _, sx in { -1, 1 } do
				for _, sy in { -1, 1 } do
					for _, sz in { -1, 1 } do
						lowest = math.min(lowest, cf:PointToWorldSpace(half * Vector3.new(sx, sy, sz)).Y)
					end
				end
			end
		end
	end
	local legs: { Leg } = {}
	local hipY = -math.huge
	for _, fb in { "F", "B" } do
		for _, side in { "L", "R" } do
			local upper = m["Leg" .. fb .. "U" .. side]
			if upper then
				local lower = m["Leg" .. fb .. "L" .. side]
				local p0 = rest[upper.Part0 :: BasePart] or CFrame.identity
				local hip = (p0 * upper.C0).Position
				local knee = if lower then (rest[upper.Part1 :: BasePart] * lower.C0).Position else hip
				-- Tobillo: la base de la caña en reposo (o del metatarso en la de raptor). Las patas pueden
				-- estar dobladas en reposo siempre que ese punto quede debajo de la cadera.
				local lowerPart = lower and lower.Part1 :: BasePart
				local meta = m["Leg" .. fb .. "M" .. side]
				local metaPart = meta and meta.Part1 :: BasePart
				local heel = if meta and lowerPart then (rest[lowerPart] * meta.C0).Position else nil
				local endPart = metaPart or lowerPart
				local ankle = if endPart and rest[endPart]
					then (rest[endPart] * CFrame.new(0, -endPart.Size.Y / 2, 0)).Position
					else Vector3.new(hip.X, lowest, hip.Z)
				-- Ángulo de cada tramo en reposo (positivo = el extremo de abajo hacia adelante, -Z).
				local function ang(top: Vector3, bottom: Vector3): number
					return math.atan2(top.Z - bottom.Z, top.Y - bottom.Y)
				end
				local aFem = (hip - knee).Magnitude
				local upA = ang(hip, knee)
				local lowA = if heel then ang(knee, heel) else 0
				local metaA = if heel then ang(heel, ankle) else 0
				-- Acostada, muslo a 45° adelante. Cuadrúpeda de patas largas (Vigía): el muslo va casi
				-- horizontal, si no la rodilla y la caña quedaban bajo tierra (la cadera queda a ~1 stud del piso).
				local p0Part = upper.Part0 :: BasePart
				local hipLie = if rest[p0Part] then hip.Y - (rest[p0Part].Position.Y - p0Part.Size.Y / 2) + 0.2 else 1
				local lieThigh = if self.biped
					then math.rad(45)
					else math.max(math.rad(45), math.acos(math.clamp((hipLie - 0.4) / aFem, -1, 1)))
				-- Delanteras recogidas bajo el pecho (como una vaca o un ciervo echado): el antebrazo baja
				-- adelante hasta que la rodilla toca el piso y la caña se dobla hacia atrás, plana debajo del
				-- pecho. El ángulo sale de la altura del hombro acostada: igual en la cría y en la adulta.
				local lowerLen = if lowerPart then lowerPart.Size.Y else aFem
				local tuckThigh = math.max(math.rad(35), math.acos(math.clamp((hipLie - 0.3) / aFem, -1, 1)))
				local tuckKnee = -(math.pi - math.rad(12)) + (if lowerLen > aFem then 0.15 else 0)
				table.insert(legs, {
					upper = upper,
					lower = lower,
					front = fb == "F",
					left = side == "L",
					hip = hip,
					a = aFem + (if heel then (heel - ankle).Magnitude else 0),
					b = (knee - (heel or ankle)).Magnitude,
					D0 = (hip - ankle).Magnitude,
					shorten = newSpring(),
					swing = 0,
					plantW = newSpring(),
					wasStance = true,
					lastStep = 0,
					-- El pie aparte es de la pata cuya caña lo sostiene (con 4 patas, la delantera no tiene "Foot").
					-- Brazo (Picón): la mano con los dedos largos también se mantiene plana al caminar.
					foot = if m["Foot" .. side]
							and lowerPart
							and m["Foot" .. side].Part0 == lowerPart
						then m["Foot" .. side]
						elseif
							fb == "F"
							and armElbow
							and m["Paw" .. side]
							and m["Paw" .. side].Part0 == lowerPart
						then m["Paw" .. side]
						else nil,
					meta = meta,
					metaPart = metaPart,
					aFem = aFem,
					lieHip = lieThigh - upA,
					lieKnee = math.rad(-84) - lieThigh - (lowA - upA),
					lieMeta = math.rad(90 + 84) - (metaA - lowA),
					footLift = ankle.Y - lowest,
					-- Con el muslo girado en el C0 (pantógrafo: Grieta, Vigía) el tobillo no está sobre el -Y de la
					-- articulación: apuntar ese eje al pie dejaba el pie 20-35° atrás (2.9 studs en la Vigía).
					restDir = (p0 * upper.C0):VectorToObjectSpace(ankle - hip).Unit,
					-- Brazo: echada, el brazo va hacia atrás y el antebrazo apoyado adelante (como una esfinge).
					lieTuckHip = if fb == "F" then (if armElbow then -tuckThigh else tuckThigh) - upA else nil,
					lieTuckKnee = if fb == "F" then (if armElbow then -tuckKnee else tuckKnee) - (lowA - upA) else nil,
					elbow = fb == "F" and armElbow,
				})
				hipY = math.max(hipY, hip.Y)
			end
		end
	end
	self.legs = legs
	-- Inclinación de la cabeza en reposo (de pie): nadando se mantiene así (Vigía y Musgo nadaban mirando
	-- hacia abajo, Lucas 2026-12-04).
	local headRest = m.Head and rest[m.Head.Part1 :: BasePart]
	self.restHeadPitch = if headRest then math.asin(math.clamp(headRest.LookVector.Y, -1, 1)) else 0
	self.legLen = math.max(0.5, hipY - lowest)
	-- Altura del vientre (base de la pieza donde nacen las patas): si la cadera está metida arriba en el
	-- torso, al acostarse baja el vientre hasta las patas plegadas, no la cadera.
	local body = if #legs > 0 then legs[1].upper.Part0 :: BasePart else nil
	self.bellyY = if body and rest[body] then rest[body].Position.Y - body.Size.Y / 2 - lowest else nil
	self.groundOffset = -lowest -- altura de la Root sobre el piso en reposo
	local hipCenter = Vector3.zero
	for _, leg in legs do
		hipCenter += leg.hip / #legs
	end
	self.hipCenter = Vector3.new(hipCenter.X, lowest, hipCenter.Z) -- punto de giro al inclinarse
	-- Caderas traseras: al pararse en dos patas (Picón) o encabritarse para el pisotón el cuerpo gira alrededor
	-- de ellas, así los pies de atrás quedan fijos en el piso (girando sobre el centro, las caderas se iban
	-- atrás y los pies "caminaban" en el lugar).
	local backHip, nb = Vector3.zero, 0
	for _, leg in legs do
		if not leg.front then
			backHip += leg.hip
			nb += 1
		end
	end
	self.backHip = if nb > 0 then backHip / nb else self.hipCenter
	self.ground = { dy = newSpring(), pitch = newSpring(), roll = newSpring() }
	table.insert(ignored, model)
	groundParams.FilterDescendantsInstances = ignored
	self.bodyLen = if self.spine then (self.spine.Part1 :: BasePart).Size.Z else 3

	-- Cuello y cabeza, de la base a la punta.
	local neck = {}
	for _, n in { "Neck1", "Neck", "Neck2", "Neck3", "Neck4", "Head" } do
		if m[n] then
			table.insert(neck, m[n])
		end
	end
	self.neck = neck
	-- Lo que cuelga de la cabeza (hocico, lóbulos, antenas y sus bolitas): el cuello lo levanta si toca el piso.
	local headParts = {}
	local headPart = m.Head and m.Head.Part1
	if headPart then
		local seen = { [headPart] = true }
		for _ = 1, 3 do
			for _, mt in m do
				local p1 = mt.Part1 :: BasePart
				if seen[mt.Part0 :: BasePart] and not seen[p1] then
					seen[p1] = true
					table.insert(headParts, p1)
				end
			end
		end
	end
	self.headParts = headParts

	-- Boca en estrella (Grieta): pétalos que respiran, mastican, se cierran al dormir y muerden.
	local petals = {}
	for i = 1, 8 do
		if m["Petal" .. i] then
			table.insert(petals, m["Petal" .. i])
		end
	end
	self.petals = petals
	-- Segunda articulación de cada pétalo (la punta), si la especie la tiene.
	local tips = {}
	for i = 1, 8 do
		if m["PetalTip" .. i] then
			table.insert(tips, m["PetalTip" .. i])
		end
	end
	self.petalTips = tips

	-- Apéndices con inercia.
	local tail = {}
	for i = 1, 8 do
		if m["Tail" .. i] then
			table.insert(tail, m["Tail" .. i])
		end
	end
	self.chains = {}
	for _, c in
		{
			newChain(tail, "back", { 1.6, 1.4, 1.2, 1.05 }, 0.42),
			newChain({ m.Ant1L, m.Ant2L } :: any, "up", { 3.2, 3.8 }, 0.28),
			newChain({ m.Ant1R, m.Ant2R } :: any, "up", { 3.0, 3.6 }, 0.28),
			newChain({ m.Beard1, m.Beard2 } :: any, "down", { 1.8, 2.2 }, 0.35),
		}
	do
		if c then
			table.insert(self.chains, c)
		end
	end
	-- Colas de crin (Vigía): varias colas finas que salen juntas de arriba de la cadera, suben y caen como
	-- la cola de un caballo árabe; se mecen como la barba (cadena colgante), cada una con su fase.
	for k = 1, 6 do
		local chain = {}
		for i = 1, 6 do
			local mt = m["Cola" .. k .. "_" .. i]
			if mt then
				table.insert(chain, mt)
			end
		end
		local c = newChain(chain, "down", { 2.0, 2.4, 2.8, 3.2 }, 0.3)
		if c then
			c.phase = k * 1.3
			c.crin = true
			table.insert(self.chains, c)
		end
	end
	-- Púas articuladas del lomo: tambalean como las antenas pero más duras (más frecuencia y freno).
	for i = 1, 12 do
		local c = m["Spike" .. i] and newChain({ m["Spike" .. i], m["SpikeTip" .. i] } :: any, "spike", { 6, 7 }, 0.5)
		if c then
			c.phase = i * 1.7
			table.insert(self.chains, c)
		end
	end
	-- Estela del coletazo: una cinta blanca transparente entre la mitad y la punta de la cola.
	if #tail >= 3 then
		local mid, last = tail[math.ceil(#tail / 2)].Part1 :: BasePart, tail[#tail].Part1 :: BasePart
		local a0, a1 = Instance.new("Attachment"), Instance.new("Attachment")
		a0.Parent = mid
		a1.Position = Vector3.new(0, 0, last.Size.Z / 2)
		a1.Parent = last
		local trail = Instance.new("Trail")
		trail.Attachment0, trail.Attachment1 = a0, a1
		trail.Color = ColorSequence.new(Color3.new(1, 1, 1))
		trail.Transparency = NumberSequence.new(0.45, 1)
		trail.LightEmission = 0.3
		trail.Lifetime = 0.22
		trail.MinLength = 0.05
		trail.Enabled = false
		trail.Parent = last
		self.whipTrail = trail
	end

	-- Estado del movimiento. vis1/vis2: posición suavizada de la Root (el servidor la manda a saltos).
	self.prevCF = root.CFrame
	self.vis1 = root.CFrame
	self.vis2 = root.CFrame
	self.speed = newSpring()
	self.yawRate = newSpring()
	self.move = newSpring() -- 0 = quieto, 1 = andando
	self.phase = 0
	self.drop = { front = newSpring(), back = newSpring() }
	self.look = { yaw = newSpring(), pitch = newSpring(), tyaw = 0, tpitch = 0, next = 0 }
	self.rng = Random.new(model:GetAttribute("Seed") :: number? or math.random(1, 1e6))
	self.t = self.rng:NextNumber(0, 100) -- desfase para que no respiren todas a la vez
	self.egg = { next = 2, start = -10 }
	self.action = { name = nil :: string?, id = nil :: number?, t = 0, eat = newSpring() }
	self.gallop = 0
	self.tailYaw, self.tailPitch, self.whip = 0, 0, 0
	self.pose = {
		rest = newSpring(),
		sleep = newSpring(),
		dig = newSpring(),
		crouch = newSpring(), -- agazapada (tecla C): cuerpo bajo, patas dobladas, pasos cortos
		air = newSpring(),
		sit = newSpring(), -- sentada (Vigía): descansa y duerme sentada sobre las ancas
		front = 0,
		back = 0,
		wasAir = false,
	}
	self.breathPhase = 0
	self.jumpCrouch = 0
	self.jumpPush = 0
	self.onEvent = nil :: ((string, any) -> ())?
	self.nextSnort = self.rng:NextNumber(5, 12)
	self.prevSpeed = 0
	self.skidAt = 0
	self.vy = 0
	self.airPitch = newSpring()
	-- Acostado: el cuerpo baja hasta que las patas plegadas quedan apoyadas.
	local thick = if #legs > 0 then (legs[1].upper.Part1 :: BasePart).Size.Z else 1
	self.lieDrop = math.max(0, math.min(self.legLen, self.bellyY or math.huge) - thick * 0.5)
	local l1 = legs[1]
	if l1 and l1.meta and l1.lower then
		-- Raptor acostado: muslo a 45° con la rodilla en el piso, caña y metatarso acostados.
		local shin = l1.lower.Part1 :: BasePart
		self.lieDrop = math.max(0, self.legLen - (l1.aFem * math.cos(math.rad(45)) + shin.Size.Z * 0.5))
	end
	-- Sentada como un caballo (foto de Lucas): delanteras estiradas e inclinadas hacia adelante, ancas abajo
	-- sobre las traseras plegadas, cuerpo levantado adelante. Se calcula una vez desde el reposo.
	local stats = SpeciesStats.get(model:GetAttribute("Species") :: string? or "")
	self.lieTuck = stats ~= nil and stats.lieTuck == true
	-- Picón: quieta se para en las traseras (con el cuerpo levantado y los brazos doblados); camina en cuatro.
	self.uprightSp = stats ~= nil and stats.idleUpright == true
	-- Saltón (presa, Lucas 2026-12-04): avanza a saltos con las dos patas juntas, como un canguro.
	self.hop = stats ~= nil and stats.hop == true
	self.upright = newSpring()
	-- Nado (Swim.luau): perfil de la especie y estado.
	self.swimProf = Swim.profile(model)
	self.croc = self.swimProf ~= nil and self.swimProf.style == "Cocodrilo"
	self.swimW = newSpring()
	self.swimPhase = 0
	self.swimNeck = 0
	self.surfaceY = nil :: number?
	-- Ojos y párpados (Picón): dormida cierra los ojos (también flotando).
	self.eyes, self.lids = {}, {}
	for _, side in { "L", "R" } do
		local e, l = model:FindFirstChild("Eye" .. side), model:FindFirstChild("Lid" .. side)
		if e and e:IsA("BasePart") then
			table.insert(self.eyes, e)
		end
		if l and l:IsA("BasePart") then
			l.Transparency = 1
			table.insert(self.lids, l)
		end
	end
	self.eyesClosed = false
	if stats and stats.restPose == "Sentada" and self.body then
		local bodyPart = self.body.Part1 :: BasePart
		local origin = rest[bodyPart].Position
		local front: Leg? = nil
		for _, leg in legs do
			if leg.front then
				front = leg
			end
		end
		if front then
			local phi = 0.8 -- delanteras inclinadas ~46° hacia adelante
			local frontH = front.D0 * math.cos(phi)
			local rearSitH = bodyPart.Size.Y * 0.5 + 1.6 -- el anca queda sobre las traseras plegadas
			local drop = origin.Y - lowest - rearSitH
			local dz = math.max(0.5, origin.Z - front.hip.Z)
			local sinT = (drop - ((front.hip.Y - lowest) - frontH)) / dz
			self.sit = {
				phi = phi,
				drop = drop,
				pitch = math.asin(math.clamp(sinT, 0, 0.95)),
			}
		end
	end
	return self
end

-- Triángulo cadera-rodilla-tobillo con lados a (muslo), b (caña) y d (cadera-tobillo):
-- ángulo en la rodilla y ángulo en la cadera entre el muslo y la línea al tobillo.
local function kneeAngle(a: number, b: number, d: number): number
	return math.acos(math.clamp((a * a + b * b - d * d) / (2 * a * b), -1, 1))
end
local function hipAngle(a: number, b: number, d: number): number
	return math.acos(math.clamp((a * a + d * d - b * b) / (2 * a * d), -1, 1))
end

-- Cuánto girar cadera y rodilla (respecto del reposo) para que la pata mida d.
local function legIK(leg: Leg, d: number): (number, number)
	local a, b = leg.a, leg.b
	d = math.clamp(d, math.abs(a - b) + 0.05, a + b)
	local h, k = hipAngle(a, b, d) - hipAngle(a, b, leg.D0), kneeAngle(a, b, d) - kneeAngle(a, b, leg.D0)
	if leg.elbow then
		return -h, -k -- brazo: el codo queda atrás
	end
	return h, k
end

-- Avisa un momento de la animación (sonidos y partículas los pone el cliente).
function CreatureAnimator:_emit(name: string, pos: Vector3, extra: { [string]: any }?)
	local cb = self.onEvent
	if cb then
		local ev = { pos = pos, size = self.legLen }
		if extra then
			for k, v in extra do
				ev[k] = v
			end
		end
		cb(name, ev)
	end
end

local function footOf(leg: Leg): Vector3?
	local p = leg.metaPart or leg.lower and leg.lower.Part1 :: BasePart
	return if p then (p.CFrame * CFrame.new(0, -p.Size.Y / 2, 0)).Position else nil
end

-- Pose de una pata para su fase u (0..1): apoyo (barre hacia atrás) y vuelo (sube la caña y vuelve).
local function legPose(u: number, duty: number, amp: number): (number, number)
	if u < duty then
		local k = u / duty
		return amp * (1 - 2 * k), 0
	end
	local k = (u - duty) / (1 - duty)
	return -amp + 2 * amp * smooth(k), -math.sin(math.pi * k) * (0.5 + amp)
end

function CreatureAnimator:_locomotion(dt: number)
	local cf = self.vis2 :: CFrame
	local delta = (self.prevCF :: CFrame):ToObjectSpace(cf)
	-- Las piezas todavía están donde las dejó el cuadro anterior (el cuerpo se mueve después): para apuntar a
	-- un pie fijo en el mundo hay que adelantar la cadera lo que se movió la criatura.
	local advance = cf * (self.prevCF :: CFrame):Inverse()
	self.prevCF = cf
	local fwd = -delta.Position.Z / dt -- la criatura mira a -Z
	local _, dyaw = delta:ToEulerAnglesYXZ()
	step(self.speed, fwd, 3, 1, dt)
	step(self.yawRate, dyaw / dt, 2.5, 1, dt)

	local L = self.legLen
	local s = math.abs(self.speed.x)
	local turn = math.abs(self.yawRate.x) * L * 0.6 -- girar en el lugar también mueve las patas
	local gaitSpeed = s + turn
	step(self.move, if gaitSpeed > 0.15 * L then 1 else 0, 1.6, 1, dt)

	-- Paso -> trote -> galope (sprint) según la velocidad de caminar y de correr de su especie y etapa:
	-- con el largo de pata solo, la cría (lenta y de patas largas) nunca llegaba a correr.
	local model = self.model :: Model
	local stats = SpeciesStats.get(model:GetAttribute("Species") :: string? or "")
	local trot, gallop
	if stats then
		local k = SpeciesStats.speedScale(model:GetAttribute("Age") :: number? or 1)
		local walkS, sprintS = stats.walk * k, stats.sprint * k
		trot = math.clamp((s - 1.1 * walkS) / (0.4 * walkS), 0, 1)
		gallop = math.clamp((s - lerp(walkS, sprintS, 0.55)) / (0.25 * (sprintS - walkS)), 0, 1)
	else
		trot = math.clamp((s / L - 1.1) / 0.9, 0, 1)
		gallop = math.clamp((s / L - 3.6) / 0.9, 0, 1)
	end
	-- Suave al pasar de caminar a trotar y a galopar: el cambio de un cuadro al otro desfasaba las patas de
	-- golpe y las delanteras se clipeaban al empezar o dejar de correr.
	self.trotW = self.trotW or newSpring()
	self.gallopW = self.gallopW or newSpring()
	step(self.trotW, trot, 3, 1, dt)
	step(self.gallopW, gallop, 3, 1, dt)
	trot, gallop = math.clamp(self.trotW.x, 0, 1), math.clamp(self.gallopW.x, 0, 1)
	self.gallop = gallop
	-- Zancada: trotando y corriendo las patas barren más (más ángulo = pasos más largos y menos
	-- frecuentes, sin patinar porque el avance por ciclo sale de la misma amplitud).
	local amp = lerp(lerp(0.28, 0.58, math.max(trot, math.clamp(gaitSpeed / (3 * L), 0, 1))), 0.72, gallop)
	self.trot = trot
	-- Cría: pasos cortos y rápidos (es lenta y de patas largas: con la zancada de la adulta movía las
	-- patas muy despacio). Crece hacia la zancada adulta.
	local ageK = math.clamp(model:GetAttribute("Age") :: number? or 1, 0, 1)
	amp *= lerp(lerp(0.9, 1, ageK), lerp(0.6, 1, ageK), gallop) -- caminando casi la zancada adulta
	local duty = lerp(lerp(0.66, 0.5, trot), 0.36, gallop)
	-- Zancada propia de la especie al correr (la cadencia baja sola: el avance por ciclo sale de amp).
	if stats and stats.runStride then
		amp *= lerp(1, stats.runStride, math.max(trot, gallop))
	end
	-- Cuadrúpedas: menos vaivén adelante-atrás y más flexión de las articulaciones (pedido de Lucas: las
	-- traseras se iban muy atrás). La cadencia sale de la zancada, así que no patina.
	if not self.biped then
		amp *= 0.78
	end
	-- Saltando: las dos patas juntas, menos tiempo apoyadas (más vuelo) y pasos más largos.
	if self.hop then
		duty = lerp(0.5, 0.36, math.max(trot, gallop))
		amp *= 1.15
	end
	local stride = 2 * L * math.sin(amp) / duty -- avance del cuerpo por ciclo sin patinar
	local dir = if self.speed.x < -0.05 then -1 else 1
	self.phase = (self.phase + dir * gaitSpeed / stride * dt) % 1

	local move = self.move.x
	-- Salto: en el vuelo el cuerpo sube en arco (más alto corriendo); la nariz baja al caer.
	if self.hop then
		local k = if self.phase >= duty then (self.phase - duty) / (1 - duty) else -1
		local fly = if k >= 0 then math.sin(math.pi * k) else 0
		self.hopLift = fly * (0.16 + 0.3 * math.max(trot, gallop)) * L * move
		self.hopPitch = (if k >= 0 then math.cos(math.pi * k) else 0) * 0.12 * move
	end
	local drops = { front = 1, back = 1 }
	for _, leg in self.legs :: { Leg } do
		-- Caminata: trasera izq, delantera izq, trasera der, delantera der. Trote: diagonales juntas.
		local walkOff = (if leg.front then 0.25 else 0) + (if leg.left then 0 else 0.5)
		local trotOff = if leg.front == leg.left then 0.5 else 0
		-- Galope: las traseras casi juntas y después las delanteras casi juntas.
		local galOff = if self.biped
			then (if leg.left then 0 else 0.5)
			else (if leg.front then 0.5 else 0) + (if leg.left then 0 else 0.12)
		local u = if self.hop then self.phase else (self.phase + lerp(lerp(walkOff, trotOff, trot), galOff, gallop)) % 1
		local hip, knee = legPose(u, duty, amp)
		leg.swing = hip * self.move.x
		hip *= move
		knee *= move
		local swingK = -knee -- > 0 mientras la pata va por el aire
		-- IK: acortar la pata doblando la rodilla y girar la cadera para que el pie quede bajo ella;
		-- además se descuenta la inclinación del cuerpo para que la pata quede vertical.
		local ikHip, ikKnee = 0, 0
		local e = leg.shorten.x + 0.28 * L * self.pose.crouch.x -- agazapada: patas dobladas
		if leg.lower and e > 0.01 then
			ikHip, ikKnee = legIK(leg, leg.D0 - e)
		end
		local tilt = self.ground.pitch.x + (if leg.front then self.lastChestPitch or 0 else self.rearPitch or 0)
		-- La rodilla dobla hacia atrás en el vuelo; un poco más en las traseras.
		local hipA = hip + ikHip
		-- Bípeda: la pata se recoge bien en el vuelo (rodilla más doblada).
		local kneeA = knee * (if leg.front then 1 else lerp(1.2, 1.5, math.max(trot, gallop))) + ikKnee
		if not self.biped and leg.lower and swingK > 0.001 then
			-- Cuadrúpeda: en el vuelo la pata se acorta con IK (el pie sube derecho debajo de la cadera)
			-- en vez de doblar solo la rodilla, que pateaba el pie hacia atrás (pedido de Lucas).
			local sh, sk = legIK(leg, leg.D0 - e - swingK * 0.25 * L)
			hipA = hip + sh
			kneeA = sk
		end
		local pose = self.pose
		-- Acostado: delanteras estiradas hacia adelante, traseras plegadas debajo.
		local lie = if leg.front then pose.front else pose.back
		local tuck = leg.front and self.lieTuck and leg.lieTuckHip
		if lie > 0 then
			-- Primera mitad: el cuerpo baja con los pies apoyados (la IK de pie fijo dobla las patas, sin patinar);
			-- recién después pliega la pata a su pose de acostada.
			-- Las que se echan con las delanteras recogidas (Vigía, Picón) las flexionan con el pie apoyado
			-- mientras baja el pecho (ver tuckFrom) y recién al final se acomodan a la pose exacta.
			local fold = if tuck
				then smooth(math.clamp((lie - 0.85) / 0.15, 0, 1))
				else smooth(math.clamp((lie - 0.35) / 0.65, 0, 1))
			local hL = if tuck
				then leg.lieTuckHip :: number
				elseif leg.front then 1.45
				elseif leg.meta then leg.lieHip
				else 1.3
			local kL = if tuck
				then leg.lieTuckKnee :: number
				elseif leg.front then 0
				elseif leg.meta then leg.lieKnee
				else -2.6
			hipA = lerp(hipA, hL, fold)
			kneeA = lerp(kneeA, kL, fold)
		end
		-- Excavar: la delantera derecha rasca el suelo hacia atrás; la otra delantera y las traseras
		-- se afirman flexionadas.
		local dig = pose.dig.x
		if dig > 0.01 then
			local dg = self.t * 7
			if leg.front and not leg.left then
				hipA = lerp(hipA, 0.55 + 0.5 * math.sin(dg), dig)
				kneeA = lerp(kneeA, -0.7 - 0.6 * math.max(0, math.sin(dg + 1.2)), dig)
			elseif leg.front then
				hipA += 0.1 * dig
				kneeA -= 0.25 * dig
			else
				-- Traseras: se doblan solo lo que baja el cuerpo (backDrop), así los pies siguen en el piso
				-- (doblarlas un ángulo fijo las acortaba más y los pies quedaban en el aire).
				local dh, dk = legIK(leg, leg.D0 - 0.06 * L * dig)
				hipA += dh
				kneeA += dk
			end
		end
		-- Salto, carga: las traseras se flexionan para empujar.
		local jc = self.jumpCrouch
		if jc > 0.01 then
			if leg.front then
				kneeA -= 0.3 * jc
			else
				hipA += 0.55 * jc
				kneeA -= 1.1 * jc
			end
		end
		-- En el aire: subiendo, delanteras recogidas y traseras estiradas atrás (recién empujaron);
		-- arriba, todas recogidas bajo el cuerpo; bajando, estiradas hacia adelante para recibir el suelo.
		local air = pose.air.x
		if air > 0.01 then
			local up = math.clamp(0.5 + self.vy * 0.05, 0, 1) -- 1 subiendo, 0 bajando, suave en la cima
			local top = 1 - math.abs(up - 0.5) * 2 -- 1 en la cima
			local h = if leg.front then lerp(0.3, 0.6, up) else lerp(0.35, -0.45, up)
			local k = if leg.front then lerp(-0.35, -1.2, up) else lerp(-0.55, -0.35, up)
			if not leg.front then
				k -= 0.6 * top -- en la cima recoge las traseras
			end
			hipA = lerp(hipA, h, air)
			kneeA = lerp(kneeA, k, air)
		end
		-- Empuje del despegue: traseras estiradas atrás y casi derechas; delanteras recogidas al pecho.
		local push = self.jumpPush or 0
		if push > 0.01 then
			hipA = lerp(hipA, if leg.front then 0.55 else -0.4, push)
			kneeA = lerp(kneeA, if leg.front then -1.1 else -0.05, push)
		end
		local hipX, hipZ = hipA - tilt, -self.ground.roll.x
		-- Pies fijos: quieta (atacando, excavando, respirando), cada pie apoyado se queda en su lugar
		-- del mundo y la pata se acomoda con IK aunque el cuerpo se mueva. Así no patinan.
		local digger = dig > 0.01 and leg.front and not leg.left
		-- Pisotón: se para en las traseras con las delanteras recogidas y después las baja de golpe.
		local rear = if leg.front then self.rear or 0 else 0
		local armRoll = 0 -- Picón parada: codo apenas hacia afuera (el antebrazo vuelve hacia adentro)
		if rear > 0.01 then
			-- Parada en dos patas (Picón): brazo colgando apenas adelante y antebrazo doblado hacia adelante, como
			-- en la planilla. Las demás (pisotón de la Vigía): delanteras recogidas hacia arriba.
			local rk = math.min(rear, 1)
			-- Picón parada: brazos de espinosaurio/T-rex (Lucas 2026-12-04), el brazo cuelga apenas hacia atrás
			-- desde el hombro, el codo queda atrás y el antebrazo va hacia adelante y abajo con la mano colgando.
			-- Postura natural, no dura (Lucas 2026-12-04): codos apenas afuera, antebrazos hacia adentro, manos y
			-- dedos caídos hacia adelante, y un vaivén lento con la respiración.
			local sway = if self.uprightSp then math.sin(self.t * 1.3 + (if leg.left then 0 else 0.7)) * 0.04 else 0
			hipA = lerp(hipA, if self.uprightSp then -0.95 + sway else 0.9, rk)
			-- Lucas 2026-12-10 (dibujo en verde): los antebrazos ya no cruzan por delante de la panza; cuelgan a los
			-- costados con las manos al lado de la cadera, por fuera del cuerpo.
			kneeA = lerp(kneeA, if self.uprightSp then 0.55 + sway else -1.6, rk)
			if self.uprightSp then
				-- Codos abiertos hacia afuera (ARM_ROLL) y el antebrazo vuelve apenas: queda casi vertical.
				armRoll = ARM_ROLL * rk * (if leg.left then 1 else -1)
			end
		end
		-- Coz (patada de caballo): las traseras se recogen y patean hacia atrás. Corriendo, las delanteras siguen
		-- con el galope y solo las traseras patean.
		local kick = if leg.front then 0 else self.kick or 0
		if kick > 0.01 then
			hipA = lerp(hipA, self.kickHip or 0, kick)
			kneeA = lerp(kneeA, self.kickKnee or 0, kick)
		end
		-- Salto con agarre (Grieta): en el vuelo las patas van adelante con las garras abiertas; agarrada, las
		-- dos patas quedan clavadas adelante en la presa.
		local pz = self.pounceW and self.pounceW.x or 0
		if pz > 0.01 then
			hipA = lerp(hipA, self.pounceHip.x, pz)
			kneeA = lerp(kneeA, self.pounceKnee.x, pz)
			kick = math.max(kick, pz) -- sin pies fijos al piso
		end
		-- Nadando (Swim): "Remo" patalea suave con las cuatro (pares diagonales, como un perro); "Cocodrilo"
		-- (Picón) pega las patas al cuerpo, dobladas hacia atrás. No hay piso: nada de pies fijos.
		local sw = self.swimW.x
		if sw > 0.01 then
			local sh, sk
			if self.croc then
				sh = (if leg.front then -1.25 else -1.4)
					+ math.sin(self.swimPhase * TAU + (if leg.left then 0 else math.pi)) * 0.06
				sk = if leg.front then -0.35 else -0.15
			else
				local ph = (self.swimPhase + (if leg.front == leg.left then 0.5 else 0)) * TAU
				local amp = lerp(0.45, 0.18, self.swimIdle or 0) * (if self.eyesClosed then 0.25 else 1) -- quieta flotando patalea poco; dormida casi nada
				sh = 0.25 + math.sin(ph) * amp
				sk = -0.55 - math.max(0, math.sin(ph + 1.2)) * 0.6 * amp / 0.45
			end
			hipA = lerp(hipA, sh, sw)
			kneeA = lerp(kneeA, sk, sw)
			kick = math.max(kick, sw)
		end
		-- El pisotón, la coz, el salto con agarre y el nado cambian la cadera después de calcularla: recalcular.
		hipX = hipA - tilt
		-- Acostándose: los pies siguen fijos mientras el cuerpo baja (antes se soltaban y patinaban).
		local lieFold = if tuck
			then smooth(math.clamp((lie - 0.85) / 0.15, 0, 1))
			else smooth(math.clamp((lie - 0.35) / 0.65, 0, 1))
		local planted = move < 0.15
			and air < 0.05
			and lieFold < 0.98
			and jc < 0.05
			and not digger
			and rear < 0.05
			and kick < 0.05
		step(leg.plantW, if planted then 1 else 0, 6, 1, dt)
		if planted and not leg.plant and leg.lower then
			-- Apoya en el suelo real: si se detuvo con el cuerpo todavía acomodándose a una pendiente, el pie
			-- quedaba clavado en el aire o bajo tierra (patas largas: hasta 1.8 studs).
			local fp = footOf(leg)
			local hit = fp
				and workspace:Raycast(fp + Vector3.new(0, 0.6 * L, 0), Vector3.new(0, -1.4 * L, 0), groundParams)
			leg.plant = if hit then hit.Position + Vector3.new(0, leg.footLift, 0) else fp
		elseif not planted then
			leg.plant = nil
			leg.settleTo = nil
			if self.settling == leg then
				self.settling = nil
			end
		end
		local pw = leg.plantW.x * (1 - lieFold) * (1 - kick)
		local hipT = CFrame.Angles(hipX, 0, hipZ + armRoll)
		local sitK = if self.sit then smooth(math.clamp(pose.sit.x, 0, 1)) else 0
		if sitK > 0.01 and leg.plant and leg.lower then
			-- Sentándose: el pie va de donde estaba a su lugar de sentada (delanteras adelante y estiradas,
			-- traseras plegadas con el pie un poco adelante de la cadera).
			local hipW = ((leg.upper.Part0 :: BasePart).CFrame * leg.upper.C0).Position
			local fwdW = (cf.LookVector * Vector3.new(1, 0, 1)).Unit
			local reach = if leg.front
				then leg.D0 * math.sin(self.sit.phi)
				else math.sqrt(math.max((math.abs(leg.a - leg.b) + 0.5) ^ 2 - (0.3 * leg.D0) ^ 2, 0))
			local guess = hipW + fwdW * reach
			local hit = workspace:Raycast(guess + Vector3.new(0, L, 0), Vector3.new(0, -3 * L, 0), groundParams)
			local lift = leg.footLift + (if leg.front then 0 else 0.3) -- trasera inclinada: la esquina bajaba
			local target = if hit then hit.Position + Vector3.new(0, lift, 0) else guess - Vector3.new(0, leg.D0, 0)
			leg.sitFrom = leg.sitFrom or leg.plant
			leg.plant = (leg.sitFrom :: Vector3):Lerp(target, sitK)
		elseif sitK <= 0.01 then
			leg.sitFrom = nil
		end
		-- Echándose con las delanteras recogidas: el pie sigue en el piso y se corre hacia atrás bajo el
		-- hombro a medida que baja el pecho (la pata se flexiona sin levantar la punta del suelo).
		if tuck and lie > 0.01 and leg.plant and leg.lower then
			leg.tuckFrom = leg.tuckFrom or leg.plant
			local from = leg.tuckFrom :: Vector3
			local hipW = ((leg.upper.Part0 :: BasePart).CFrame * leg.upper.C0).Position
			local fwdW = (cf.LookVector * Vector3.new(1, 0, 1)).Unit
			local lowerLen = (leg.lower.Part1 :: BasePart).Size.Y
			local target = hipW - fwdW * (lowerLen * 0.6)
			leg.plant = from:Lerp(Vector3.new(target.X, from.Y, target.Z), smooth(math.clamp(lie / 0.85, 0, 1)))
		elseif lie <= 0.01 then
			leg.tuckFrom = nil
		end
		if pw > 0.01 and leg.plant and leg.lower then
			local hipCF = (leg.upper.Part0 :: BasePart).CFrame * leg.upper.C0
			local p = hipCF:PointToObjectSpace(leg.plant :: Vector3)
			-- Si el cuerpo giró tanto que el pie quedaría muy estirado, lo vuelve a apoyar bajo la cadera.
			local D0 = leg.D0
			-- Se mide contra el lugar del pie en reposo y en el mundo: con el muslo girado en el C0 (pantógrafo de
			-- Grieta y la Vigía) el pie en reposo ya está lejos del eje -Y de la articulación, y medirlo en ese
			-- marco lo "re-apoyaba" en cada cuadro: el pie seguía a la cadera, la pata no doblaba y al agacharse,
			-- excavar o morder los pies se hundían o patinaban.
			-- Parada en dos patas: el lugar de reposo del pie se mide sin el giro del cuerpo sobre las caderas
			-- (girado, el "reposo" quedaba adelante y arriba y el pie se re-apoyaba en el aire a cada rato).
			local hipLevel = if leg.front then hipCF else hipCF * CFrame.Angles(-(self.rearPitch or 0), 0, 0)
			local restFoot = hipLevel:PointToWorldSpace(leg.restDir * D0)
			local drift = ((leg.plant :: Vector3) - restFoot) * Vector3.new(1, 0, 1)
			local height = hipCF.Position.Y - (leg.plant :: Vector3).Y
			if sitK < 0.01 and lie < 0.02 and (drift.Magnitude > 0.45 * D0 or height < 0.3 * D0) then
				leg.plant = restFoot
				p = hipCF:PointToObjectSpace(restFoot)
			end
			-- Se frenó a mitad de paso: al rato acomoda de a un pie los que quedaron lejos de la cadera, con un
			-- paso corto (con patas largas se veía congelada con las patas abiertas).
			local SETTLE = 0.4
			if leg.settleTo and leg.settleT0 and leg.settleFrom then
				local k = (self.t - leg.settleT0) / SETTLE
				if k >= 1 then
					leg.plant, leg.settleTo, self.settling = leg.settleTo, nil, nil
					self:_emit("Pisada", leg.plant :: Vector3, { speed = 0 })
				else
					leg.plant = (leg.settleFrom :: Vector3):Lerp(leg.settleTo :: Vector3, smooth(k))
						+ Vector3.new(0, math.sin(math.pi * k) * 0.1 * D0, 0)
				end
				p = hipCF:PointToObjectSpace(leg.plant :: Vector3)
			elseif
				not self.settling
				and sitK < 0.01
				and lie < 0.02
				and pw > 0.95
				and not self.action.name
				and (((leg.plant :: Vector3) - hipCF.Position) * Vector3.new(1, 0, 1)).Magnitude > 0.15 * D0
			then
				-- Debajo de la cadera en vertical (no perpendicular al cuerpo: en las lomas las patas se abrían).
				local under = hipCF.Position - Vector3.new(0, D0, 0)
				local hit =
					workspace:Raycast(under + Vector3.new(0, 0.6 * L, 0), Vector3.new(0, -1.4 * L, 0), groundParams)
				leg.settleFrom, leg.settleT0 = leg.plant, self.t
				leg.settleTo = if hit then hit.Position + Vector3.new(0, leg.footLift, 0) else under
				self.settling = leg
			end
			-- Apuntar la pata al pie con una rotación real (pitch y roll por separado fallan con
			-- ángulos grandes) y doblar la rodilla para que el largo coincida.
			local toFoot = p.Unit
			local axis = leg.restDir:Cross(toFoot)
			local aim = if axis.Magnitude > 1e-4
				then CFrame.fromAxisAngle(axis.Unit, math.acos(math.clamp(leg.restDir:Dot(toFoot), -1, 1)))
				else CFrame.identity
			local plantHip, plantKnee = legIK(leg, p.Magnitude)
			local plantedCF = aim * CFrame.Angles(plantHip, 0, 0)
			hipT = hipT:Lerp(plantedCF, pw)
			kneeA = lerp(kneeA, plantKnee, pw)
		end
		-- Girando, el pie apoyado queda fijo en el mundo hasta que despega (con la pose del paso sola, al
		-- cambiar de dirección los pies patinaban: Grieta, Musgo y la Vigía). En línea recta la pose del paso ya
		-- no patina (la cadencia sale de la zancada) y fijarlo daba más tirones: solo pesa al girar.
		local walkPin = move >= 0.15
			and u < duty
			and air < 0.05
			and lie < 0.05
			and jc < 0.05
			and dig < 0.01
			and rear < 0.05
			and kick < 0.05
			and leg.lower ~= nil
		if walkPin and not leg.stPlant then
			local fp = footOf(leg)
			local hit = fp
				and workspace:Raycast(fp + Vector3.new(0, 0.6 * L, 0), Vector3.new(0, -1.4 * L, 0), groundParams)
			leg.stPlant = if hit then hit.Position + Vector3.new(0, leg.footLift, 0) else fp
		elseif not walkPin then
			leg.stPlant = nil
		end
		local stW = leg.stW or newSpring()
		leg.stW = stW
		local turnK = math.clamp((math.abs(self.yawRate.x) - 0.4) / 0.6, 0, 1)
		step(stW, if leg.stPlant then turnK else 0, 12, 1, dt)
		if leg.stPlant and stW.x > 0.01 then
			local hipCF = advance * (leg.upper.Part0 :: BasePart).CFrame * leg.upper.C0
			local p = hipCF:PointToObjectSpace(leg.stPlant :: Vector3)
			local restFoot = hipCF:PointToWorldSpace(leg.restDir * leg.D0)
			local drift = ((leg.stPlant :: Vector3) - restFoot) * Vector3.new(1, 0, 1)
			if drift.Magnitude > 0.8 * leg.D0 or p.Magnitude > leg.a + leg.b then
				leg.stPlant = nil -- quedó demasiado lejos (un tirón de la IA): suelta y sigue con la pose del paso
			else
				local toFoot = p.Unit
				local axis = leg.restDir:Cross(toFoot)
				local aimW = if axis.Magnitude > 1e-4
					then CFrame.fromAxisAngle(axis.Unit, math.acos(math.clamp(leg.restDir:Dot(toFoot), -1, 1)))
					else CFrame.identity
				local wh, wk = legIK(leg, p.Magnitude)
				hipT = hipT:Lerp(aimW * CFrame.Angles(wh, 0, 0), stW.x)
				kneeA = lerp(kneeA, wk, stW.x)
			end
		end
		leg.upper.Transform = hipT
		if leg.lower then
			leg.lower.Transform = CFrame.Angles(kneeA, 0, -FOREARM_BACK * armRoll)
			-- Metatarso paralelo al muslo (deshace el giro de la rodilla). En el vuelo el tobillo se cierra
			-- (el talón sube y el pie se recoge) y los dedos cuelgan: así se ven las tres articulaciones.
			local metaA = 0
			if leg.meta then
				metaA = lerp(-kneeA - (if self.biped then 1.0 else 0.4) * swingK, leg.lieMeta, lie)
				leg.meta.Transform = CFrame.Angles(metaA, 0, 0)
			end
			-- Pie aparte (bípeda): se mantiene plano contra el suelo aunque el resto de la pata gire.
			if leg.foot then
				local hx = hipT:ToEulerAnglesXYZ()
				local curl = if leg.meta then -1.3 * swingK * (1 - lie) else 0
				if not leg.meta and move > 0.05 then
					-- Pie que rueda (Lucas 2026-12-03, como Grieta): al final del apoyo levanta el talón y despega con
					-- la punta, en el vuelo la punta cuelga y antes de apoyar sube un poco (entra de talón).
					local roll
					if u < duty then
						roll = -0.6 * smooth(math.clamp((u / duty - 0.7) / 0.3, 0, 1))
					else
						local k = (u - duty) / (1 - duty)
						roll = -0.75 * (1 - smooth(math.clamp(k / 0.6, 0, 1)))
							+ 0.3 * math.sin(math.pi * math.clamp((k - 0.55) / 0.45, 0, 1))
					end
					curl = roll * move * (1 - leg.plantW.x)
				end
				-- Nadando el pie sigue a la pata (no hay piso donde apoyarlo plano); el cocodrilo lo estira con la
				-- punta hacia atrás, pegado.
				-- Parada en dos patas el cuerpo se inclina (rearPitch): el pie lo descuenta para quedar plano en el
				-- piso (Lucas 2026-12-04: quedaba con la punta clavada en el pasto).
				local level = -(if leg.front then self.lastChestPitch or 0 else self.rearPitch or 0)
				-- Mano: parada en dos patas cuelga del antebrazo (brazos de T-rex), no se aplana.
				local flat = if leg.front then 1 - math.min(rear, 1) else 1
				local droop = if leg.elbow then -0.75 * math.min(rear, 1) else 0 -- mano caída hacia adelante
				if leg.elbow then
					local side = if leg.left then "L" else "R"
					for j = 1, 3 do
						local f = self.m["PawFinger" .. j .. side]
						if f then
							f.Transform = CFrame.Angles(-0.4 * math.min(rear, 1), 0, 0) -- dedos relajados, caídos
						end
					end
				end
				leg.foot.Transform = CFrame.Angles(
					(-(hx + kneeA + metaA) * (1 - 0.6 * self.pose.air.x) + curl + level) * (1 - sw) * flat
						+ droop
						+ (if self.croc then -1.5 * sw else 0),
					0,
					0
				)
			end
		end
		-- Mano (Picón): nadando como cocodrilo también va con la punta hacia atrás.
		if leg.front and self.croc and not leg.foot then
			local paw = self.m["Paw" .. (if leg.left then "L" else "R")]
			if paw then
				paw.Transform = CFrame.Angles(-1.5 * sw, 0, 0)
			end
		end
		local stance = u < duty
		-- Pisada: solo avanzando de verdad y con un mínimo entre pisadas de la misma pata (sin esto, el
		-- límite apoyo/vuelo titilaba y sonaban decenas de pasos por segundo).
		local stepping = s > 0.3 * L and self.t - leg.lastStep > 0.22
		if stance and not leg.wasStance and stepping and move > 0.4 and self.pose.air.x < 0.3 then
			leg.lastStep = self.t
			local fp = footOf(leg)
			if fp then
				self:_emit("Pisada", fp, { speed = s })
			end
		end
		leg.wasStance = stance
		if u < duty then
			-- La pata de apoyo más vertical sostiene el cuerpo.
			local key = if leg.front then "front" else "back"
			drops[key] = math.min(drops[key], 1 - math.cos(hip))
		end
	end
	-- Sin ninguna pata apoyada (vuelo del galope) se mantiene el último valor: volver a 0 de golpe
	-- hacía saltar el cuerpo arriba y abajo en cada zancada (el temblor al correr). Corriendo además
	-- baja menos: con zancadas largas el coseno de la pata exageraba el sube y baja.
	self.dropKeep = self.dropKeep or { front = 0, back = 0 }
	local function dropOf(key: string, v: number): number
		if v ~= 1 then
			self.dropKeep[key] = v * L * (1 - 0.8 * gallop)
		elseif move < 0.05 then
			self.dropKeep[key] = 0
		end
		return self.dropKeep[key]
	end
	step(self.drop.front, dropOf("front", drops.front), 6, 0.8, dt)
	step(self.drop.back, dropOf("back", drops.back), 6, 0.8, dt)
	-- Frenada fuerte después de correr: polvo hacia adelante.
	local decel = (self.prevSpeed - s) / dt
	self.prevSpeed = s
	if self.gallop > 0.5 and self.prevSpeed > 2.5 * L and decel > 8 * L and self.t - self.skidAt > 1.5 then
		self.skidAt = self.t
		local ahead = (self.vis2 :: CFrame).LookVector
		self:_emit("Frenada", (self.vis2 :: CFrame).Position + ahead * L * 0.8, { dir = ahead })
	end
	return move, trot
end

-- Postura pedida por atributo. rest: 0 = de pie, 1 = acostado. front/back: cuánto bajó cada mitad.
function CreatureAnimator:_posture(dt: number)
	local p = self.pose
	local model = self.model :: Model
	local posture = model:GetAttribute("Postura")
	local sleeping = posture == "Durmiendo"
	local lying = sleeping or posture == "Acostado"
	self.eyesClosed = sleeping or model:GetAttribute("Muerta") == true
	-- En el agua no se acuesta: flota quieta con la cabeza al ras del agua; dormida además cierra los ojos y
	-- casi no se mueve (Lucas 2026-12-04). floatRest: 0 = nada, 0.5 = echada, 1 = dormida.
	local floatT = 0
	if self.swimW.x > 0.5 then
		floatT = if sleeping then 1 elseif lying then 0.5 else 0
		sleeping, lying = false, false
	end
	self.floatRest = (self.floatRest or 0) + (floatT - (self.floatRest or 0)) * math.min(1, 1.5 * dt)
	-- Dormido: primero se despierta (lento) y recién después se levanta.
	step(p.sleep, if sleeping then 1 else 0, if sleeping then 0.22 else 0.3, 1, dt)
	step(p.rest, if lying or p.sleep.x > 0.35 then 1 else 0, 0.38, 1, dt)
	local r = math.clamp(p.rest.x, 0, 1)
	-- Se acuesta primero adelante y se levanta primero atrás (como una vaca).
	p.front = smooth(math.clamp(r / 0.6, 0, 1))
	p.back = smooth(math.clamp((r - 0.4) / 0.6, 0, 1))
	if self.sit then
		-- Se sienta despacio (sin saltos) en vez de acostarse.
		step(p.sit, if lying or p.sleep.x > 0.35 then 1 else 0, 0.3, 1, dt)
		p.front, p.back = 0, 0
	end
	step(p.dig, if model:GetAttribute("Accion") == "Excavar" then 1 else 0, 2, 1, dt)
	step(p.crouch, if model:GetAttribute("Agazapado") and not model:GetAttribute("Postura") then 1 else 0, 1.6, 1, dt)
end

-- Ajuste al terreno: altura del suelo bajo cada cadera, plano del cuerpo y cuánto acortar cada pata.
function CreatureAnimator:_ground(dt: number)
	local legs = self.legs :: { Leg }
	if #legs < 2 then
		return
	end
	if self.swimW.x > 0.5 then
		-- Nadando: sin piso. El cuerpo flota derecho (la altura la pone la física o la IA).
		local p = self.pose
		step(p.air, 0, 4, 1, dt)
		p.wasAir = false
		step(self.ground.dy, 0, 4, 1, dt)
		step(self.ground.pitch, 0, 4, 1, dt)
		step(self.ground.roll, 0, 4, 1, dt)
		for _, leg in legs do
			step(leg.shorten, 0, 4, 1, dt)
		end
		return
	end
	local cf = self.vis2 :: CFrame
	local L = self.legLen
	local nominal = cf.Y - self.groundOffset
	local g = {}
	for i, leg in legs do
		-- El suelo se busca donde está el pie (adelante o atrás de la cadera según el paso).
		local wp = cf:PointToWorldSpace(leg.hip + Vector3.new(0, 0, -L * math.sin(leg.swing)))
		local hit = workspace:Raycast(wp + Vector3.new(0, L, 0), Vector3.new(0, -3 * L, 0), groundParams)
		g[i] = if hit then hit.Position.Y else nominal
	end
	-- Promedios adelante/atrás e izquierda/derecha -> inclinación del cuerpo.
	local F, B, Lf, R, nF, nB, nL, nR = 0, 0, 0, 0, 0, 0, 0, 0
	local zF, zB, xL, xR = 0, 0, 0, 0
	for i, leg in legs do
		if leg.front then
			F, nF, zF = F + g[i], nF + 1, zF + leg.hip.Z
		else
			B, nB, zB = B + g[i], nB + 1, zB + leg.hip.Z
		end
		if leg.left then
			Lf, nL, xL = Lf + g[i], nL + 1, xL + leg.hip.X
		else
			R, nR, xR = R + g[i], nR + 1, xR + leg.hip.X
		end
	end
	-- En el aire: el suelo quedó lejos de todas las patas.
	local p = self.pose
	local highest = -math.huge
	for _, y in g do
		highest = math.max(highest, y)
	end
	-- Lucas 2026-12-04 (el salto "se despegaba de golpe"): subiendo rápido ya cuenta como aire aunque el suelo
	-- todavía esté cerca, y la pose de vuelo entra más rápido; al caer vuelve rápido a la de suelo.
	local wantAir = nominal - highest > 0.25 * L or (self.vy > 6 and nominal - highest > 0.05 * L)
	step(p.air, if wantAir then 1 else 0, if wantAir then 6 else 8, 1, dt)
	local air = math.clamp(p.air.x, 0, 1)
	if wantAir then
		self.fallVy = math.min(self.fallVy or 0, self.vy)
	end
	if p.wasAir and air < 0.5 then
		-- Aterrizaje: el cuerpo amortigua, más cuanto más fuerte cae (landT/landK, ver la acción).
		local k = math.clamp(-(self.fallVy or 0) / 35, 0.35, 1)
		self.drop.back.v += 0.5 * L * k
		self.drop.front.v += 0.6 * L * k
		self.landT, self.landK = self.t, k
		self.fallVy = 0
		self:_emit("Caida", Vector3.new(cf.X, highest, cf.Z))
	end
	p.wasAir = air > 0.5
	local onGround = (1 - air) * (1 - math.max(p.front, p.back))
	-- Bípeda (sin patas delanteras): la pendiente adelante-atrás se mide con un rayo extra adelante.
	local biped = nF == 0
	if biped then
		local span = math.max(1.5, self.bodyLen * 0.6)
		local hz = zB / nB
		local probe = cf:PointToWorldSpace(Vector3.new(self.hipCenter.X, 0, hz - span))
		local hit = workspace:Raycast(probe + Vector3.new(0, L, 0), Vector3.new(0, -3 * L, 0), groundParams)
		F, nF, zF = if hit then hit.Position.Y else nominal, 1, hz - span
	end
	F, B, Lf, R = F / nF, B / nB, Lf / nL, R / nR
	zF, zB, xL, xR = zF / nF, zB / nB, xL / nL, xR / nR
	local slopeF = (F - B) / math.max(0.5, zB - zF) -- sube hacia adelante (-Z)
	-- Bípeda: el cuerpo se apoya donde están las patas (atrás del rayo de adelante).
	local gc = if biped then B else (F + B) / 2
	local zc, xc = if biped then zB else (zF + zB) / 2, (xL + xR) / 2
	-- Inclinación de costado con dos rayos a la misma altura del cuerpo (izq/der). Medirla en los pies
	-- mezclaba la pendiente de adelante-atrás (un pie adelante y otro atrás) y en las subidas el
	-- cuerpo se mecía de lado a lado en cada paso.
	local function groundAt(x: number): number
		local hit =
			workspace:Raycast(cf:PointToWorldSpace(Vector3.new(x, L, zc)), Vector3.new(0, -3 * L, 0), groundParams)
		return if hit then hit.Position.Y else nominal
	end
	local slopeL = (groundAt(xL) - groundAt(xR)) / math.max(0.5, xR - xL) -- sube hacia la izquierda (-X)
	-- Lo que el plano no explica lo absorben las patas: el cuerpo baja hasta que la pata con el
	-- suelo más bajo llegue estirada, y las demás doblan la rodilla.
	local lower = 0
	local resid = {}
	for i, leg in legs do
		resid[i] = g[i] - (gc + slopeF * (zc - leg.hip.Z) + slopeL * (xc - leg.hip.X))
		lower = math.max(lower, -resid[i])
	end
	for i, leg in legs do
		step(leg.shorten, math.min(resid[i] + lower, 0.6 * leg.D0) * onGround, 8, 1, dt)
	end
	step(self.ground.dy, (gc - nominal - lower) * (1 - air), 8, 1, dt)
	step(self.ground.pitch, math.clamp(math.atan(slopeF), -0.5, 0.5) * (1 - air), 6, 1, dt)
	step(self.ground.roll, math.clamp(-math.atan(slopeL), -0.35, 0.35) * (1 - air), 6, 1, dt)
end

function CreatureAnimator:_lookAround(dt: number, move: number)
	local look = self.look
	local rng = self.rng :: Random
	local owner = (self.model :: Model):GetAttribute("Jugador")
	if owner then
		-- Criatura de un jugador: la cabeza mira hacia donde mira su cámara (el local la lee directo,
		-- los demás reciben el atributo Mirar). Si la cámara mira para atrás, gira hasta donde puede.
		local yawT, pitchT = 0, 0
		local cam = workspace.CurrentCamera
		if owner == LOCAL_ID and cam then
			local dir = (self.vis2 :: CFrame):VectorToObjectSpace(cam.CFrame.LookVector)
			yawT = math.atan2(-dir.X, -dir.Z)
			-- Cámara casi atrás: el ángulo salta de +180° a -180°. Se queda del lado que venía (Lucas
			-- 2026-12-04: la cabeza miraba de un lado al otro súper rápido).
			if math.abs(yawT) > 2.3 and look.tyaw ~= 0 then
				yawT = math.abs(yawT) * math.sign(look.tyaw)
			end
			pitchT = math.asin(math.clamp(dir.Y, -1, 1)) + 0.25 -- la cámara mira un poco hacia abajo
		else
			local m = (self.model :: Model):GetAttribute("Mirar")
			if typeof(m) == "Vector2" then
				yawT, pitchT = m.X, m.Y
			end
		end
		-- Excavando, acostada o atacando no sigue la cámara: la cabeza va derecha al frente del cuerpo
		-- (si no, excavaba mirando hacia cualquier lado).
		-- Los ataques de frente (mordisco, cabezazo, mazazo) sí siguen a la cámara: pegan hacia donde mira
		-- la cabeza (pedido de Lucas 2026-12-02). El combate usa el mismo giro (atributo Mirar).
		local act = self.action.name
		local aimed = act == "Mordisco" or act == "Cabezazo" or act == "Mazazo" or act == "Picazo"
		local busy = self.pose.dig.x > 0.01
			or self.pose.rest.x > 0.05
			or (self.floatRest or 0) > 0.3
			or (act ~= nil and not aimed)
		look.tyaw = if busy then 0 else math.clamp(yawT, -1.3, 1.3)
		-- Picón es alta: el Picazo baja la cabeza bastante más si la cámara mira hacia abajo.
		look.tpitch = if busy then 0 else math.clamp(pitchT, if act == "Picazo" then -1.2 else -0.6, 0.5)
		local f = if act == "Picazo" then 4 else 2
		step(look.yaw, look.tyaw, f, 1, dt)
		step(look.pitch, look.tpitch, f, 1, dt)
		return
	end
	look.next -= dt
	if look.next <= 0 then
		if move > 0.5 then
			look.tyaw, look.tpitch = rng:NextNumber(-0.15, 0.15), rng:NextNumber(-0.1, 0.05)
			look.next = rng:NextNumber(1.5, 3)
		else
			look.tyaw, look.tpitch = rng:NextNumber(-0.7, 0.7), rng:NextNumber(-0.3, 0.2)
			look.next = rng:NextNumber(1.8, 4.5)
		end
	end
	step(look.yaw, look.tyaw, 0.9, 0.95, dt)
	step(look.pitch, look.tpitch, 0.9, 0.95, dt)
end

function CreatureAnimator:_chains(dt: number)
	for _, c in self.chains :: { Chain } do
		local cur = c.base.CFrame
		local rel = c.prev:ToObjectSpace(cur)
		c.prev = cur
		-- La entrada se filtra: los micro-saltos del paso hacían vibrar antenas y barba.
		local rx0, ry0, rz0 = rel:ToEulerAnglesXYZ()
		local alpha = 1 - math.exp(-dt * 12)
		c.fr = (c.fr or Vector3.zero):Lerp(Vector3.new(rx0, ry0, rz0), alpha)
		c.fd = (c.fd or Vector3.zero):Lerp(rel.Position, alpha)
		local rx, ry, rz = c.fr.X, c.fr.Y, c.fr.Z
		local d = c.fd :: Vector3
		local move = self.move.x
		local damp = lerp(c.damp, if c.kind == "back" then 0.55 else 0.75, move)
		local rest = self.pose.rest.x
		-- Corriendo (cola de "back"): cuánto se pone dura. Se calcula una vez por cadena.
		local runK = if c.kind == "back"
			then math.max(self.gallop or 0, 0.6 * (self.trot or 0)) * (1 - rest) * (1 - self.whip)
			else 0
		local prevA, prevB = 0, 0
		for i, motor in c.motors do
			local a, b, r = c.a[i], c.b[i], c.r[i]
			-- Inercia: la pieza se queda donde estaba en el mundo mientras la base se mueve.
			if c.kind == "up" then
				a.x += -d.Z / r - rx
				b.x += d.X / r - rz
			elseif c.kind == "spike" then
				-- Púas cortas y duras: la misma inercia que las antenas pero mucho menos (con el r chico,
				-- caminando se inclinaban 25-45°).
				a.x += (-d.Z / r - rx) * 0.15
				b.x += (d.X / r - rz) * 0.15
			elseif c.kind == "down" then
				-- Colas de crin: sin la inercia de la barba (se acumulaba tramo a tramo y la cola se enroscaba por
				-- arriba hacia adelante al correr). Se mecen con su propia onda.
				local ik = if c.crin then 0 else 1
				a.x += (d.Z / r - rx) * ik
				b.x += (-d.X / r - rz) * ik
			else
				-- Durante el coletazo casi sin inercia: así barre siempre la misma zona, quieta o moviéndose.
				local k = 1 - 0.8 * self.whip
				a.x += (d.Y / r - rx) * k
				-- Corriendo y girando, la inercia de costado se sumaba tramo a tramo y la cola quedaba estirada
				-- hacia un lado y doblada (Lucas 2026-12-03, Grieta). Corriendo es una viga dura: casi sin
				-- inercia de costado; el arco del giro lo pone la onda de abajo, repartido parejo.
				b.x += (-d.X / r - ry) * k * (1 - 0.85 * runK)
			end
			-- Cada pieza tiende a alinearse con la anterior; la cola además ondula suave.
			local pose = self.pose
			local wave = if c.kind == "back" then math.sin(self.t * 1.3 - i * 0.7) * 0.05 * i * (1 - 0.8 * rest) else 0
			local sag = if c.kind == "back" then 0.015 * i else 0
			local groundCap: number? = nil -- cola acostándose: el bloque no puede bajar más que el suelo
			if c.kind == "back" then
				-- Acostada, cada bloque de la cola se apoya en el suelo que tiene abajo (sigue el terreno);
				-- dormida además se enrosca hacia un costado.
				if rest > 0.01 then
					local jointW = ((motor.Part0 :: BasePart).CFrame * motor.C0).Position
					local hit = workspace:Raycast(jointW + Vector3.new(0, 2, 0), Vector3.new(0, -30, 0), groundParams)
					if hit then
						local seg = motor.Part1 :: BasePart
						local h = jointW.Y - hit.Position.Y - seg.Size.Y * 0.5
						local lieOnGround = math.asin(math.clamp(h / seg.Size.Z, -0.6, 1))
						-- Corrección medida: si la punta del bloque igual queda en el aire (cola enroscada y
						-- cuerpo de costado), se va bajando hasta tocar.
						-- Las dos esquinas de abajo de la punta (con la cola enroscada una queda más baja).
						local gap: number? = nil
						for _, sx in { -0.5, 0.5 } do
							local corner = (seg.CFrame * CFrame.new(sx * seg.Size.X, -seg.Size.Y / 2, seg.Size.Z / 2)).Position
							local under =
								workspace:Raycast(corner + Vector3.new(0, 2, 0), Vector3.new(0, -30, 0), groundParams)
							if under then
								gap = math.min(gap or math.huge, corner.Y - under.Position.Y)
							end
						end
						c.fix = c.fix or {}
						local fix = c.fix[i] or 0
						if gap then
							if gap < 0 then
								-- Bajo el piso: se levanta ya (corregir despacio dejaba la cola adentro
								-- durante la transición).
								fix = math.max(-0.6, fix + (gap - 0.05) / seg.Size.Z)
							else
								fix = math.clamp(fix + math.clamp(gap - 0.25, -1, 1) * dt * 1.2, -0.6, 0.8)
							end
						end
						c.fix[i] = fix
						sag = lerp(sag, lieOnGround - prevA + fix, rest)
						-- Tope duro: mientras el cuerpo baja, el resorte de la cola llegaba tarde y la cola
						-- atravesaba el piso en la transición.
						groundCap = lieOnGround + fix + 0.03
					end
				elseif c.fix then
					c.fix[i] = 0 -- de pie: sin corrección
				end
				-- Se enrosca al costado del cuerpo, hasta la cabeza (Vigía no: dormida sólo baja la cabeza).
				wave += if self.lieTuck then 0 else 0.75 * pose.sleep.x
			elseif c.crin then
				-- Corriendo, las colas de crin se estiran rectas hacia atrás (deshacen su curva de reposo), como la
				-- cola de Grieta; con la inercia se iban hacia adelante (medido: 2.7 studs delante del anca).
				local run = math.max(self.gallop or 0, 0.6 * (self.trot or 0), 0.35 * move) * (1 - rest)
				sag -= c.rest0[i] * 0.8 * run
				-- Se tambalean al caminar, correr y girar (cada cola con su fase; girando se abren hacia afuera).
				local ph = (c.phase or 0) + i * 0.6
				local sway = (0.25 + 0.75 * math.max(move, run)) * (1 - 0.7 * pose.sleep.x)
				sag += math.sin(self.t * 2.4 + ph) * 0.07 * sway
				wave += math.sin(self.t * 1.8 + ph * 1.3) * 0.1 * sway + math.clamp(self.yawRate.x, -2, 2) * 0.12 * (1 - rest)
				-- Sentada o en una loma la punta tocaba el piso y lo atravesaba (bulbo 1.6 studs abajo): cada tramo
				-- se levanta lo que haga falta para quedar arriba del suelo y vuelve despacio.
				local seg = motor.Part1 :: BasePart
				local tipW = (seg.CFrame * CFrame.new(0, 0, seg.Size.Z / 2)).Position
				local hit = workspace:Raycast(tipW + Vector3.new(0, 3, 0), Vector3.new(0, -10, 0), groundParams)
				c.fix = c.fix or {}
				local fix = c.fix[i] or 0
				if hit then
					local gap = tipW.Y - hit.Position.Y - 0.35
					if gap < 0 then
						fix = math.max(-1.2, fix + gap / seg.Size.Z)
					else
						fix = math.min(0, fix + dt * 0.6)
					end
				end
				c.fix[i] = fix
				sag += fix
				if i == 1 and self.sit then
					-- Sentada el anca queda inclinada ~60°: la cola compensa y sigue saliendo hacia atrás.
					sag -= math.clamp(self.pose.sit.x, 0, 1) * self.sit.pitch
				end
			elseif c.kind == "up" then
				sag += 0.5 * pose.sleep.x -- antenas caídas al dormir
			elseif c.kind == "spike" then
				-- Tambaleo propio, chico y lento; dormida casi quietas.
				local ph = (c.phase or 0) + i * 0.6
				local amp = 1 - 0.7 * pose.sleep.x
				sag += math.sin(self.t * 1.9 + ph) * 0.07 * amp
				wave += math.sin(self.t * 2.3 + ph * 1.3) * 0.06 * amp
			end
			local freq = c.freq[i]
			local limit = if c.kind == "spike" then 0.3 elseif c.crin then 1.6 else 0.8 -- púas: duras, se inclinan poco
			if c.kind == "back" then
				-- Corriendo la cola se estira recta hacia atrás y se pone más dura (inercia), pero sigue
				-- llegando con retraso: el peso se sigue notando.
				-- Durante el coletazo no: la rigidez de correr le comía el giro y se veía chico en movimiento.
				-- Nadando no: ya queda horizontal por el nado y sumar las dos cosas levantaba la cola del agua
				-- al nadar rápido (Lucas 2026-12-04).
				local run = runK * (1 - self.swimW.x)
				sag -= (c.rest0[i] + 0.015 * i) * run
				wave *= 1 - 0.6 * run
				-- La punta enroscada de costado (Grieta: 16° en los dos últimos tramos) también se endereza;
				-- si no, corriendo quedaba la cola recta pero con la punta doblada hacia un lado.
				wave -= c.restYaw0[i] * 0.9 * run
				-- Girando corriendo sigue la curva del camino: un arco chico y parejo hacia adentro del giro.
				wave -= math.clamp(self.yawRate.x, -2.5, 2.5) * 0.045 * run
				freq *= 1 + 0.6 * run
				limit = lerp(limit, 0.22, run) -- cada tramo se dobla poco respecto del anterior
				-- Coletazo: se mueve la base y el resto sigue con retraso (efecto látigo), con la cola
				-- derecha y horizontal (paralela al suelo): ahí es donde pega.
				freq *= 1 + 2.2 * self.whip
				sag -= (c.rest0[i] + 0.015 * i) * self.whip
				if i == 1 then
					wave += self.tailYaw
					sag += self.tailPitch
					limit = 1.4
					-- Parada en dos patas el anca se inclina: la cola compensa y sale casi horizontal (planilla).
					sag -= 0.6 * (self.rearAll or 0) * (if self.uprightSp then 1 else 0)
				end
				-- Nadando: la cola queda horizontal; Picón la ondula fuerte (serpentea como un cocodrilo), las
				-- demás la aletean un poco.
				local sw = self.swimW.x
				if sw > 0.01 then
					sag -= (c.rest0[i] + 0.015 * i) * sw
					local amp = (if self.croc then 0.1 + 0.25 * (self.swimSpd or 0) else 0.1)
						* (1 - 0.8 * math.clamp((self.floatRest or 0) * 2 - 1, 0, 1))
					wave += math.sin(self.swimPhase * TAU - i * 0.9) * amp * sw
				end
			end
			step(a, prevA + sag, freq, damp, dt)
			step(b, prevB + wave, freq, damp, dt)
			a.x = math.clamp(a.x, prevA - limit, prevA + limit)
			b.x = math.clamp(b.x, prevB - limit, prevB + limit)
			if groundCap then
				a.x = math.min(a.x, groundCap)
			end
			local la, lb = a.x - prevA, b.x - prevB
			-- Cola: primero gira hacia el costado y después inclina sobre su propio eje (con la cola enroscada,
			-- inclinar sobre el eje del bloque anterior no la bajaba al suelo).
			motor.Transform = if c.kind == "back"
				then CFrame.fromEulerAnglesYXZ(la, lb, 0)
				else CFrame.Angles(la, 0, lb)
			prevA, prevB = a.x, b.x
		end
	end
end

-- Acciones que pide el servidor. Devuelve el peso de "comer" y los ángulos del coletazo.
type ActionOut = {
	bodyYaw: number,
	neckYaw: number,
	neckPitch: number,
	lunge: number,
	petal: number?,
	rear: number,
	kick: number, -- coz: peso de la pose de patada en las traseras
	kickHip: number,
	kickKnee: number,
	kickPitch: number, -- coz: baja la nariz y levanta el anca
	neckStretch: number, -- Picazo: el cuello se estira hacia adelante (tramos rectos, cabeza nivelada)
	headRoll: number, -- Picazo: la cabeza se pone de costado
	jaw: number, -- mandíbula: negativo = abierta
}

function CreatureAnimator:_action(dt: number): (number, ActionOut)
	local a = self.action
	local model = self.model :: Model
	local name = model:GetAttribute("Accion") :: string?
	local id = model:GetAttribute("AccionId") :: number?
	if name ~= a.name or id ~= a.id then
		a.name, a.id, a.t = name, id, 0
	end
	local before = a.t
	a.t += dt
	local function crossed(at: number): boolean
		return before < at and a.t >= at
	end
	local m = self.m
	if name == "Coletazo" then
		local tipMotor = m.Tail4 or m.Tail3 or m.Tail2 or m.Tail1
		local tip = tipMotor and (tipMotor.Part1 :: BasePart).Position
		if tip and crossed(0.45) then
			self:_emit("Latigazo", tip)
		elseif tip and crossed(0.6) then
			local fwd = (self.vis2 :: CFrame).LookVector
			self:_emit("ColaGolpe", tip, { dir = -fwd })
		end
	elseif name == "Mazazo" and m.Head then
		local head = (m.Head.Part1 :: BasePart).Position
		if crossed(0.45) then
			self:_emit("Embestida", head)
		elseif crossed(0.58) then
			self:_emit("CabezaGolpe", head)
		end
	elseif name == "Coz" and crossed(0.36) then
		for _, leg in self.legs :: { Leg } do
			local fp = not leg.front and leg.left and footOf(leg)
			if fp then
				self:_emit("CabezaGolpe", fp, { dir = -(self.vis2 :: CFrame).LookVector })
			end
		end
	elseif name == "Pisoton" and crossed(0.7) then
		local sum, n = Vector3.zero, 0
		for _, leg in self.legs :: { Leg } do
			local fp = leg.front and footOf(leg)
			if fp then
				sum, n = sum + fp, n + 1
			end
		end
		if n > 0 then
			self:_emit("Caida", sum / n)
		end
	elseif (name == "Cabezazo" or name == "Mordisco" or name == "Picazo") and m.Head then
		local head = (m.Head.Part1 :: BasePart).Position
		if crossed(0.3) then
			self:_emit("Embestida", head)
		elseif crossed(if name == "Mordisco" then 0.45 else 0.42) then
			self:_emit("CabezaGolpe", head)
		end
	end
	-- Beber: la misma pose que comer (cabeza a la altura del agua, sin mover las patas) pero lamiendo suave.
	self.drinking = name == "Beber"
	step(a.eat, if name == "Comer" or name == "Beber" then 1 else 0, 0.9, 1, dt)
	-- Carga del salto: el jugador local usa su propio reloj (SaltoEn) para no esperar al servidor.
	local jumpT: number? = nil
	local localJump = model:GetAttribute("SaltoEn") :: number?
	if localJump and os.clock() - localJump < 1 then
		jumpT = os.clock() - localJump
	elseif name == "Saltar" then
		jumpT = a.t
	end
	if jumpT and jumpT >= 0.3 and jumpT - dt < 0.3 then
		self:_emit("Salto", (self.vis2 :: CFrame).Position)
	end
	self.jumpCrouch = if not jumpT
		then 0
		elseif jumpT < 0.3 then smooth(jumpT / 0.3)
		elseif jumpT < 0.42 then 1 - smooth((jumpT - 0.3) / 0.12)
		else 0
	-- Despegue (Lucas 2026-12-04: "salta de una"): al soltar la carga las traseras se estiran del todo
	-- empujando el suelo mientras el cuerpo sube, y recién después entra la pose de vuelo.
	self.jumpPush = if not jumpT or jumpT < 0.3
		then 0
		elseif jumpT < 0.38 then smooth((jumpT - 0.3) / 0.08)
		elseif jumpT < 0.62 then 1 - smooth((jumpT - 0.38) / 0.24)
		else 0
	-- Aterrizaje: se agacha enseguida absorbiendo el golpe y se levanta despacio.
	local landK = if self.landT then self.t - self.landT else math.huge
	if landK < 0.6 then
		local env = if landK < 0.07 then smooth(landK / 0.07) else 1 - smooth((landK - 0.07) / 0.53)
		self.jumpCrouch = math.max(self.jumpCrouch, env * (self.landK or 0.5))
	end

	local out: ActionOut = {
		bodyYaw = 0,
		neckYaw = 0,
		neckPitch = 0,
		lunge = 0,
		rear = 0,
		kick = 0,
		kickHip = 0,
		kickKnee = 0,
		kickPitch = 0,
		headRoll = 0,
		neckStretch = 0,
		jaw = 0,
	}
	self.tailYaw, self.tailPitch, self.whip = 0, 0, 0
	-- Cargando el salto: la cola se mece de lado a lado tomando impulso (lo demás sigue igual).
	self.chargeW = self.chargeW or newSpring()
	step(self.chargeW, if model:GetAttribute("Cargando") then 1 else 0, 3, 1, dt)
	if self.chargeW.x > 0.01 then
		self.tailYaw += math.sin(self.t * 7) * 0.6 * self.chargeW.x
		-- Y se agacha sobre las patas, lista para despegar.
		self.jumpCrouch = math.max(self.jumpCrouch, 0.8 * self.chargeW.x)
	end
	-- Salto con agarre (Lucas 2026-12-02): una pose por fase.
	--   despegue: las patas se estiran atrás de golpe (empujan) y la nariz sube;
	--   en el aire: subiendo, patas recogidas contra el pecho; bajando, estiradas adelante con las garras;
	--   cae al suelo sin presa: se agacha amortiguando y se levanta; cae sobre una presa: queda agarrada.
	self.latched = model:GetAttribute("Agarrado") ~= nil
	self.pounceW = self.pounceW or newSpring()
	self.pounceHip = self.pounceHip or newSpring()
	self.pounceKnee = self.pounceKnee or newSpring()
	local air = self.pose.air.x
	local pouncing = name == "Abalanzarse" and self.pounceLanded ~= id
	if pouncing and air > 0.5 then
		self.pounceFlew = id
	elseif pouncing and self.pounceFlew == id and air < 0.5 and not self.latched then
		self.pounceLanded, self.pounceLandT = id, self.t
		pouncing = false
	end
	local landK = if self.pounceLandT then self.t - self.pounceLandT else math.huge
	local landing = not pouncing and not self.latched and landK < 0.55
	local hipT, kneeT, pitchT, neckT = 0, 0, 0, 0
	if self.latched then
		hipT, kneeT, pitchT, neckT = 1.3, -1.0, 0.35, -0.45
	elseif pouncing and a.t < 0.35 and self.pounceFlew ~= id then
		hipT, kneeT, pitchT, neckT = -0.6, -0.1, 0.3, 0.35 -- despegue
	elseif pouncing then
		local up = math.clamp(0.5 + self.vy * 0.06, 0, 1) -- 1 subiendo, 0 bajando
		hipT, kneeT = lerp(1.05, 1.45, up), lerp(-0.45, -2.0, up)
		pitchT, neckT = lerp(-0.05, 0.15, up), lerp(-0.25, 0.2, up)
	elseif landing then
		-- Golpe del piso enseguida y se levanta despacio.
		local env = if landK < 0.12 then 1 else 1 - smooth((landK - 0.12) / 0.43)
		hipT, kneeT, pitchT, neckT = 0.8, -1.8, -0.2 * env, -0.3 * env
		self.jumpCrouch = math.max(self.jumpCrouch, env)
	end
	step(self.pounceW, if self.latched or pouncing or landing then 1 else 0, if landing then 3 else 5, 1, dt)
	step(self.pounceHip, hipT, 9, 0.8, dt)
	step(self.pounceKnee, kneeT, 9, 0.8, dt)
	self.pounceOut = { pitch = pitchT, neck = neckT }
	if self.whipTrail and name ~= "Coletazo" then
		self.whipTrail.Enabled = false
	end
	if name == "Coletazo" then
		-- Carga hacia un lado, látigo hacia el otro y vuelta. El lado alterna en cada golpe.
		local side = if (id or 0) % 2 == 0 then 1 else -1
		local k = a.t
		local tail, body, neck, lift
		if k < 0.45 then
			local s = smooth(k / 0.45)
			tail, body, neck, lift = 0.9 * s, -0.12 * s, 0.35 * s, -0.25 * s
		elseif k < 0.7 then
			local s = smooth((k - 0.45) / 0.25)
			tail, body, neck, lift = lerp(0.9, -1.25, s), lerp(-0.12, 0.2, s), lerp(0.35, -0.1, s), lerp(-0.25, 0.05, s)
		elseif k < 1.5 then
			local s = smooth((k - 0.7) / 0.8)
			tail, body, neck, lift = lerp(-1.25, 0, s), lerp(0.2, 0, s), lerp(-0.1, 0, s), lerp(0.05, 0, s)
		else
			tail, body, neck, lift = 0, 0, 0, 0
		end
		-- Horizontal: la cola no sube ni baja en el golpe (lift solo en la vuelta, casi nada).
		self.tailYaw, self.tailPitch = tail * side, lift * 0.2
		self.whip = if k < 1.5 then 1 else 0
		if self.whipTrail then
			self.whipTrail.Enabled = k > 0.4 and k < 0.85 -- solo el latigazo
		end
		out.bodyYaw, out.neckYaw = body * side, neck * side
	elseif name == "Cabezazo" then
		-- Echa la cabeza atrás, embiste hacia adelante y abajo, y vuelve.
		local k = a.t
		local neckP, lunge
		if k < 0.3 then
			local s = smooth(k / 0.3)
			neckP, lunge = 0.45 * s, -0.25 * s
		elseif k < 0.45 then
			local s = smooth((k - 0.3) / 0.15)
			neckP, lunge = lerp(0.45, -0.7, s), lerp(-0.25, 1, s)
		elseif k < 1 then
			local s = smooth((k - 0.45) / 0.55)
			neckP, lunge = lerp(-0.7, 0, s), lerp(1, 0, s)
		else
			neckP, lunge = 0, 0
		end
		out.neckPitch, out.lunge = neckP, lunge * self.legLen * 0.25
	elseif name == "Mazazo" then
		-- Cuello largo (Vigía): levanta la cabeza bien atrás, se para apenas en las traseras y la descarga
		-- de arriba hacia adelante y abajo como una maza; después vuelve despacio.
		local k = a.t
		local neckP, lunge, rear
		if k < 0.45 then
			local s = smooth(k / 0.45)
			neckP, lunge, rear = 0.6 * s, -0.2 * s, 0.25 * s
		elseif k < 0.6 then
			local s = smooth((k - 0.45) / 0.15)
			neckP, lunge, rear = lerp(0.6, -2.5, s), lerp(-0.2, 0.6, s), lerp(0.25, 0, s)
		elseif k < 1.4 then
			local s = smooth((k - 0.6) / 0.8)
			neckP, lunge, rear = lerp(-2.5, 0, s), lerp(0.6, 0, s), 0
		else
			neckP, lunge, rear = 0, 0, 0
		end
		out.neckPitch, out.lunge, out.rear = neckP, lunge * self.legLen * 0.25, rear
	elseif name == "Coz" then
		-- Patada de caballo: recoge las traseras debajo del cuerpo, las dispara hacia atrás estiradas
		-- (bajando la nariz y levantando el anca) y vuelve. Las delanteras quedan apoyadas.
		local k = a.t
		local w, h, kn, pitch
		if k < 0.2 then
			local s = smooth(k / 0.2)
			w, h, kn, pitch = s, 0.4, -1.4, 0.04 * s
		elseif k < 0.36 then
			local s = smooth((k - 0.2) / 0.16)
			w, h, kn, pitch = 1, lerp(0.4, -1.15, s), lerp(-1.4, -0.1, s), lerp(0.04, -0.2, s)
		elseif k < 0.5 then
			w, h, kn, pitch = 1, -1.15, -0.1, -0.2
		elseif k < 0.9 then
			local s = smooth((k - 0.5) / 0.4)
			w, h, kn, pitch = 1 - s, lerp(-1.15, 0, s), lerp(-0.1, 0, s), lerp(-0.2, 0, s)
		else
			w, h, kn, pitch = 0, 0, 0, 0
		end
		out.kick, out.kickHip, out.kickKnee, out.kickPitch = w, h, kn, pitch
	elseif name == "Pisoton" then
		-- Se para en las patas traseras y baja las delanteras de golpe. Picón (ya parada en dos) se levanta
		-- todavía más antes de bajar.
		local k = a.t
		local rear
		local top = if self.uprightSp then 1.4 else 1
		if k < 0.55 then
			rear = top * smooth(k / 0.55)
		elseif k < 0.7 then
			rear = top * (1 - smooth((k - 0.55) / 0.15))
		else
			rear = 0
		end
		out.rear = rear
	elseif name == "Picazo" then
		-- Picón (Lucas 2026-12-03): abre la boca y pone la cabeza de costado (horizontal), estira el cuello y
		-- muerde como un T-rex; cierra de golpe en el impacto y vuelve. Alterna: cabeza a un lado, al otro, o
		-- derecha (picotazo recto estirando el cuello) (Lucas 2026-12-04).
		-- Estira el cuello entero hacia donde muerde (sigue a la cámara, también hacia abajo).
		local side = ({ 1, -1, 0 })[(id or 0) % 3 + 1]
		local k = a.t
		local neckP, lunge, roll, jaw, stretch
		if k < 0.3 then
			local s = smooth(k / 0.3)
			neckP, lunge, roll, jaw, stretch = 0.25 * s, -0.25 * s, 1.45 * s, -0.8 * s, -0.25 * s
		elseif k < 0.45 then
			local s = smooth((k - 0.3) / 0.15)
			neckP, lunge, roll, jaw, stretch =
				lerp(0.25, -0.2, s), lerp(-0.25, 1.4, s), 1.45, lerp(-0.8, 0.02, s), lerp(-0.25, 1, s)
		elseif k < 1.1 then
			local s = smooth((k - 0.45) / 0.65)
			neckP, lunge, roll, jaw, stretch = lerp(-0.2, 0, s), lerp(1.4, 0, s), lerp(1.45, 0, s), 0, lerp(1, 0, s)
		else
			neckP, lunge, roll, jaw, stretch = 0, 0, 0, 0, 0
		end
		out.neckPitch, out.lunge = neckP, lunge * self.legLen * 0.35
		out.headRoll, out.jaw, out.neckStretch = roll * side, jaw, stretch
	elseif name == "Mordisco" then
		-- Abre la boca del todo (pétalos hacia atrás), se lanza y la cierra de golpe; después vuelve.
		local k = a.t
		local neckP, lunge, petal
		if k < 0.3 then
			local s = smooth(k / 0.3)
			neckP, lunge, petal = 0.2 * s, -0.2 * s, lerp(-0.75, 0.45, s)
		elseif k < 0.45 then
			local s = smooth((k - 0.3) / 0.15)
			neckP, lunge, petal = lerp(0.2, -0.35, s), lerp(-0.2, 1.1, s), lerp(0.45, -1.35, s)
		elseif k < 1.1 then
			local s = smooth((k - 0.45) / 0.65)
			neckP, lunge, petal = lerp(-0.35, 0, s), lerp(1.1, 0, s), lerp(-1.4, -0.75, s)
		else
			neckP, lunge, petal = 0, 0, nil
		end
		out.neckPitch, out.lunge, out.petal = neckP, lunge * self.legLen * 0.25, petal
	end
	local pz = self.pounceW.x
	if pz > 0.01 then
		-- Boca abierta en el vuelo; agarrada, la cabeza baja hacia la presa (el mordisco suma encima).
		if not out.petal then
			out.petal = lerp(-0.75, 0.45, pz * (if self.latched then 0.5 else 1))
		end
		local po = self.pounceOut or { pitch = 0, neck = 0 }
		out.neckPitch += po.neck * pz
		out.kickPitch += po.pitch * pz
	end
	return a.eat.x, out
end

function CreatureAnimator:_egg(dt: number)
	local e = self.egg
	local rng = self.rng :: Random
	e.next -= dt
	if e.next <= 0 then
		e.start = self.t
		e.next = rng:NextNumber(2.5, 6)
		e.dir = rng:NextNumber(0, TAU)
	end
	local k = self.t - e.start
	local env = if k < 1.2 then math.sin(math.pi * k / 1.2) else 0
	local wob = math.sin(k * 16) * 0.07 * env
	local dir = e.dir or 0
	local breathe = 1 + math.sin(self.t * 2) * 0.004
	self.m.Capa1.Transform = CFrame.Angles(wob * math.cos(dir), 0, wob * math.sin(dir))
		* CFrame.new(0, (breathe - 1) * 4, 0)
end

function CreatureAnimator:update(dt: number)
	-- Hasta 0.2 s: lejos se anima cada varios cuadros con el tiempo acumulado (CreatureAnimation).
	dt = math.clamp(dt, 1 / 240, 0.2)
	self.t += dt
	-- La Root llega del servidor a saltos (~15 por segundo): dos filtros en cascada la suavizan
	-- (unos 0.25 s de retraso) y el cuerpo se dibuja en la posición suavizada.
	local root = self.root :: BasePart
	local k = 1 - math.exp(-dt * 8)
	-- Umbral alto: corriendo rápido (30 studs/s) el suavizado va ~7 studs atrás y con 2 largos de pata
	-- saltaba sin inercia a cada rato (temblor de las IA al esprintar).
	if (root.Position - (self.vis2 :: CFrame).Position).Magnitude > math.max(self.legLen * 2, 20) then
		-- Teletransporte o streaming: saltar sin inercia.
		self.vis1, self.vis2, self.prevCF = root.CFrame, root.CFrame, root.CFrame
		for _, c in self.chains :: { Chain } do
			c.prev = c.base.CFrame
		end
	end
	if root.Anchored then
		self.vis1 = (self.vis1 :: CFrame):Lerp(root.CFrame, k)
		self.vis2 = (self.vis2 :: CFrame):Lerp(self.vis1, k)
	else
		-- Personaje con física (jugador): la posición ya llega suave; el giro no. El Humanoid se da vuelta de
		-- golpe: el cuerpo lo sigue con un poco de retraso y el tren delantero y la cabeza van primero.
		local kr = 1 - math.exp(-dt * 7)
		local rot = (self.vis2 :: CFrame).Rotation:Lerp(root.CFrame.Rotation, kr)
		self.vis1 = CFrame.new(root.Position) * rot
		self.vis2 = self.vis1
	end
	local _, lag = (self.vis2 :: CFrame):ToObjectSpace(root.CFrame):ToEulerAnglesYXZ()
	self.turnLag = math.clamp(lag, -0.9, 0.9) -- lo que el cuerpo dibujado todavía no giró
	if self.isEgg then
		self:_egg(dt)
		return
	end
	-- Nado (Swim.luau): cada máquina lo decide con el terreno, igual que el control y la IA.
	if self.swimProf then
		local swimming, surface = Swim.update(self.model :: Model, root.Position, self.swimProf)
		if surface then
			self.surfaceY = surface
		end
		step(self.swimW, if swimming then 1 else 0, 1.5, 1, dt)
		local spd = math.abs(self.speed.x)
		self.swimSpd = math.clamp(spd / (1.5 * self.legLen), 0, 1.5)
		self.swimIdle = 1 - math.clamp(spd / (0.4 * self.legLen), 0, 1)
		-- Cocodrilo: serpentea más rápido cuanto más rápido nada; Remo: pataleo lento.
		local rate = if self.croc then lerp(0.3, 1.5, math.min(self.swimSpd, 1)) else lerp(0.35, 0.9, 1 - self.swimIdle)
		self.swimPhase = (self.swimPhase + rate * dt) % 1
	end
	local sw = math.clamp(self.swimW.x, 0, 1)
	self:_posture(dt)
	self:_ground(dt)
	local move, trot = self:_locomotion(dt)
	self:_lookAround(dt, move)
	local eat, act = self:_action(dt)
	-- Picón quieta se para en las traseras (pose de "rear" sostenida); camina, nada, come o descansa en cuatro.
	if self.uprightSp then
		local p = self.pose
		local stand = move < 0.3
			and sw < 0.3
			and p.rest.x < 0.05
			and p.sleep.x < 0.05
			and p.dig.x < 0.05
			and p.air.x < 0.1
			and p.sit.x < 0.05
			and not self.action.name
			and eat < 0.05
			and (self.model :: Model):GetAttribute("Muerta") ~= true
		step(self.upright, if stand then 1 else 0, 1.1, 1, dt)
	end
	local upright = if self.uprightSp then math.clamp(self.upright.x, 0, 1) else 0
	self.rear = math.max(act.rear, upright) -- las patas delanteras lo leen en el próximo cuadro
	self.rearAll = self.rear
	self.kick, self.kickHip, self.kickKnee = act.kick, act.kickHip, act.kickKnee
	local gallop = self.gallop
	local L = self.legLen
	local t = self.t
	local yawRate = math.clamp(self.yawRate.x, -2.5, 2.5)

	-- Cuerpo: baja con las patas, rola con el paso, respira y cambia el peso en reposo.
	local still = 1 - move
	local pose = self.pose
	local rest, sleep = pose.rest.x, pose.sleep.x
	-- Respiración: más lenta y profunda acostada y dormida (fase acumulada: sin saltos al cambiar).
	local prevBreath = self.breathPhase
	-- Muerta (cadáver): no respira.
	local dead = (self.model :: Model):GetAttribute("Muerta") == true
	self.breathPhase += if dead then 0 else dt * TAU * lerp(0.28, 0.17, sleep)
	local headPos = if self.m.Head then (self.m.Head.Part1 :: BasePart).Position else root.Position
	if sleep > 0.7 and math.floor(prevBreath / TAU) ~= math.floor(self.breathPhase / TAU) then
		self:_emit("RespiraDormida", headPos)
	end
	-- Quieta y despierta, cada tanto resopla.
	self.nextSnort -= dt
	if self.nextSnort <= 0 then
		self.nextSnort = self.rng:NextNumber(8, 18)
		if still > 0.8 and sleep < 0.1 then
			self:_emit("Resoplido", headPos)
		end
	end
	local breath = math.sin(self.breathPhase)
	local dig = pose.dig.x
	local dg = t * 7
	local jc = self.jumpCrouch
	self.vy = if root.Anchored then 0 else root.AssemblyLinearVelocity.Y
	local air = pose.air.x
	local crouchDrop = 0.28 * L * pose.crouch.x
	local backDrop = self.drop.back.x + pose.back * self.lieDrop + 0.25 * L * jc + 0.06 * L * dig + crouchDrop
	local frontDrop = self.drop.front.x
		+ pose.front * self.lieDrop
		+ 0.06 * L * jc
		+ (if self.biped then 0.45 else 0.12) * L * dig -- bípeda: baja el pecho para llegar al suelo con el hocico
		+ crouchDrop
		+ (self.eatDip or 0) * eat * 0.3 * L -- comiendo/bebiendo: si el cuello no alcanza, baja el pecho
	local stepRoll = math.sin(self.phase * TAU) * 0.035 * move * (1 - trot)
	local shift = math.sin(t * 0.37) * 0.025 * still
	local gp = math.sin(self.phase * TAU) -- ciclo del galope
	local bodyY = -backDrop
		+ breath * (0.012 + 0.01 * rest) * L * still
		+ gp * 0.025 * L * gallop
		-- Dormida baja y se recuesta de costado. Patas largas (Vigía, L > 5): el cuerpo es alto y ancho y la
		-- esquina de la panza quedaba 0.85 bajo el piso; se queda más arriba.
		-- shortcut: corrección fija por largo de pata, medir la esquina real si aparece otra especie así.
		-- Vigía (lieTuck): dormida queda igual que echada; sólo baja la cabeza (Lucas 2026-12-02).
		- (if self.biped or self.sit or self.lieTuck then 0 elseif L > 5 then -0.5 else 0.1 * L) * sleep
	-- Se inclina un poco hacia adelante al trotar; al galopar se mece adelante-atrás.
	-- Parada en dos patas (Picón quieta) levanta más el cuerpo que el encabritado del pisotón de las demás.
	local bodyPitch = -0.04 * trot * move + gp * 0.06 * gallop + act.kickPitch
	if self.hop then
		bodyY += self.hopLift or 0
		bodyPitch += self.hopPitch or 0
	end
	-- Parada en dos patas o encabritada: gira sobre las caderas traseras (ver backHip).
	local rearPitch = (if self.uprightSp then 0.8 else 0.42) * self.rear
	-- Sentada: el anca baja y el cuerpo se levanta adelante (gira alrededor del anca).
	local sitK = if self.sit then smooth(math.clamp(pose.sit.x, 0, 1)) else 0
	if sitK > 0 then
		bodyY -= sitK * self.sit.drop
		bodyPitch += sitK * self.sit.pitch
	end
	-- Sentada no se recuesta de costado ni gira la cabeza hacia la cola al dormir.
	local sleepSide = if self.sit or self.lieTuck then 0 else sleep
	-- En el aire la nariz sigue la trayectoria: arriba al subir, abajo al caer.
	step(self.airPitch, math.clamp(self.vy * 0.025, -0.3, 0.35) * air, 3, 1, dt)
	bodyPitch += self.airPitch.x + 0.12 * (self.jumpPush or 0) -- empujando, el pecho sube primero
	-- Nadando el cuerpo flota horizontal (la Root ya está a la altura de flote) y se mece con el agua;
	-- Picón serpentea: el cuerpo gira a un lado y el pecho y el cuello al otro.
	local swimYaw = 0
	if sw > 0.001 then
		bodyPitch *= 1 - sw
		rearPitch *= 1 - sw
		local still = 1 - 0.75 * math.clamp((self.floatRest or 0) * 2 - 1, 0, 1) -- dormida casi no se mece
		-- La fase se acumula: con sin(t * frecuencia variable) la fase saltaba al cambiar la frecuencia (con
		-- t grande) y la criatura temblaba al echarse, dormirse o levantarse en el agua (Lucas 2026-12-04).
		self.bobPh = ((self.bobPh or 0) + dt * (1.7 - 0.7 * (self.floatRest or 0))) % TAU
		bodyY = lerp(bodyY, math.sin(self.bobPh) * 0.04 * L * still, sw)
		if self.croc then
			swimYaw = math.sin(self.swimPhase * TAU) * 0.13 * math.min(self.swimSpd or 0, 1) * sw
		end
	end
	if self.body then
		local c0 = self.body.C0
		local visual = c0:Inverse() * root.CFrame:ToObjectSpace(self.vis2 :: CFrame) * c0
		-- Inclinación del terreno, girando alrededor del centro de las caderas a nivel del piso.
		local pivot = c0:PointToObjectSpace(self.hipCenter)
		-- Dormida se recuesta de costado (la panza hacia el lado donde enrosca la cola).
		local slope = CFrame.new(pivot)
			* CFrame.Angles(self.ground.pitch.x, 0, self.ground.roll.x + 0.25 * sleepSide)
			* CFrame.new(-pivot)
		-- Excavando, el cuerpo acompaña cada rascada (atrás-adelante y de costado).
		local digRock = math.sin(dg) * dig
		-- Cada rascada (la pata va hacia atrás) tira tierra.
		local digSin = math.sin(dg)
		if dig > 0.6 and (self.lastDigSin or 0) > 0 and digSin <= 0 and self.biped and self.m.Head then
			local head = (self.m.Head.Part1 :: BasePart).Position
			self:_emit("Rascada", head - Vector3.new(0, 1, 0), { dir = -(self.vis2 :: CFrame).LookVector })
		elseif dig > 0.6 and (self.lastDigSin or 0) > 0 and digSin <= 0 then
			for _, leg in self.legs :: { Leg } do
				if leg.front and not leg.left then
					local fp = footOf(leg)
					if fp then
						self:_emit("Rascada", fp, { dir = -(self.vis2 :: CFrame).LookVector })
					end
				end
			end
		end
		self.lastDigSin = digSin
		local hp = c0:PointToObjectSpace(self.backHip :: Vector3)
		local rearRot = CFrame.new(hp) * CFrame.Angles(rearPitch, 0, 0) * CFrame.new(-hp)
		self.body.Transform = visual
			* CFrame.new(0, bodyY + self.ground.dy.x, -act.lunge + 0.06 * L * digRock)
			* slope
			* rearRot
			* CFrame.Angles(bodyPitch, act.bodyYaw + swimYaw, stepRoll + shift - yawRate * 0.04 + 0.04 * digRock)
	end
	local chestPitch = 0
	if self.spine then
		local rel = frontDrop - backDrop
		chestPitch = -math.asin(math.clamp(rel / self.bodyLen, -0.5, 0.5)) + breath * 0.01 * still
		-- Galope: la columna se flexiona y se estira; comiendo baja el pecho.
		chestPitch += math.sin(self.phase * TAU + 1.6) * 0.1 * gallop - 0.07 * eat
		-- Giro brusco: el pecho apunta antes hacia donde va (lo que falta girar entre la Root y el cuerpo dibujado).
		local spineYaw = yawRate * 0.12
			+ math.sin(self.phase * TAU) * 0.03 * move * (1 - trot) * (1 - sw)
			+ 0.45 * self.turnLag
			- 1.6 * swimYaw
		-- Nadando el pecho queda alineado con el anca (Picón tiene el pecho inclinado de fábrica).
		chestPitch = lerp(chestPitch, self.chestRestX or 0, sw)
		self.spine.Transform = CFrame.Angles(chestPitch, spineYaw, 0)
	end
	self.lastChestPitch = chestPitch
	self.rearPitch = rearPitch -- las traseras lo descuentan para quedar verticales (próximo cuadro)

	-- Cuello y cabeza: compensan el cuerpo para que la cabeza quede estable, adelantan el giro,
	-- cabecean con el paso y miran alrededor.
	local n = #self.neck
	if n > 0 then
		local nod = math.sin(self.phase * TAU * 2) * 0.05 * move * (1 - trot * 0.5)
		local calm = (1 - 0.7 * eat) * (1 - sleep)
		-- Dormida gira la cabeza hacia la cola enroscada; excavando mira la pata que rasca.
		local yaw = self.look.yaw.x * calm
			+ yawRate * 0.22
			+ act.neckYaw
			- 1.6 * sleepSide
			- 0.15 * dig
			+ 0.5 * self.turnLag
			- 1.2 * swimYaw
		local pitch = self.look.pitch.x * calm + nod - (bodyPitch + rearPitch + chestPitch) - self.ground.pitch.x * 0.5
		-- Acostada baja un poco la cabeza; dormida la apoya en el suelo. Excavando mira el pozo.
		pitch += breath * 0.02 * sleep + act.neckPitch + (self.headLift or 0)
		pitch -= 0.22 * pose.crouch.x -- agazapada: cabeza baja y adelante, al ras del cuerpo
		if self.biped then
			-- Bípeda: excava con el hocico, hunde la cabeza y la mueve hozando adelante-atrás.
			pitch += dig * (-1.75 + 0.22 * math.sin(dg + 0.6))
		else
			pitch += dig * (-0.9 + 0.1 * math.sin(dg + 0.6)) -- cabeza abajo, acompaña la rascada
		end
		-- Comer: cabeza al pasto, mastica y cada tanto tira para arrancar.
		local tug = math.max(0, math.sin(t * TAU / 1.7)) ^ 6
		-- Cuello largo (4 tramos o más): el cuello hace casi todo el giro y la cabeza poco; para llegar al
		-- pasto lo dobla mucho más y la cabeza compensa para no quedar mirando hacia atrás.
		local long = n >= 5
		if long then
			-- Galope de caballo: el cuello largo bombea con cada tranco (baja cuando apoyan las delanteras).
			pitch += math.sin(self.phase * TAU + 1) * 0.15 * gallop
		end
		local chew = if self.drinking
			then math.sin(t * 5) * 0.05 + math.sin(t * 1.3) * 0.03
			else math.sin(t * 9) * 0.05
				+ tug * (if long then 0.1 else 0.3) -- cuello largo: el tirón se nota mucho más
		-- Cuello largo: baja el cuello casi recto girando desde la base (repartido en todos los tramos se
		-- enroscaba hacia adelante y la cabeza quedaba a 4 studs del pasto).
		-- El mazazo también gira desde la base: el cuello va recto como un mango y la cabeza es la maza.
		-- eatDip: lo que falta bajar para que la cabeza toque el pasto o el agua (se mide abajo, cada cuadro).
		local dip = (self.eatDip or 0) * eat
		local eatNeck = if long then eat * (-3.05 + chew) + act.neckPitch - 0.6 * dip else 0
		if long then
			pitch -= act.neckPitch
		end
		if not long then
			pitch += eat * (-1.25 + chew) - dip
		end
		local weights = if long
			then table.create(n - 1, 0.8 / (n - 1))
			elseif n >= 3 then { 0.35, 0.25, 0.4 }
			elseif n == 2 then { 0.5, 0.5 }
			else { 1 }
		if long then
			weights[n] = 0.2
		end
		-- Acostada baja un poco la cabeza; dormida dobla el cuello hacia abajo y deja la cabeza
		-- horizontal, apoyada en el suelo.
		local fold = if long
			then table.create(
				n - 1,
				-(0.1 * rest + (if self.sit then 0.5 elseif self.lieTuck then 0.95 else 1.4) * sleep) / (n - 1)
			)
			elseif n >= 3 then {
				-(0.2 * rest + 1.0 * sleep),
				-(0.1 * rest + 0.5 * sleep),
				0.05 * rest + 0.8 * sleep,
			}
			else { -(0.3 * rest + 0.75 * sleep) / n, -(0.3 * rest + 0.75 * sleep) / n }
		if long then
			-- La cabeza no queda mirando hacia atrás al comer; en el mazazo pega con la frente (sin esto las
			-- antenas apuntaban al piso y lo atravesaban).
			-- Sentada durmiendo: el cuello baja un poco y la cabeza (el cuerno) queda colgando.
			-- Vigía echada durmiendo: el cuello se dobla adelante y la cabeza cae (no se apoya en el suelo).
			fold[n] = 0.05 * rest
				+ (if self.sit then -0.9 elseif self.lieTuck then -0.35 else 1.2) * sleep
				+ 1.43 * eat
				- 0.55 * act.neckPitch
		end
		for i, motor in self.neck do
			local w = weights[i] or 0
			local eatW = if i == 1 then 0.8 elseif i < n then 0.2 / (n - 2) else 0
			local px = pitch * w + (fold[i] or 0) + eatNeck * eatW
			-- Picazo: el primer tramo baja, el resto se endereza y la cabeza sube (el cuello se estira recto).
			local st = act.neckStretch
			if st ~= 0 then
				px += st * (if i == 1 then -0.55 elseif i == n then 0.75 else -0.15)
			end
			-- Nadando como cocodrilo: el cuello sube un poco más (la cabeza se nivela abajo).
			if self.croc and i == 1 then
				px += 0.35 * sw
			end
			-- Nadando: el cuello (no la cabeza, que se nivela aparte) lleva la cabeza a la altura justa del
			-- agua (se mide abajo). Repartido con la cabeza no alcanzaba: Picón quedaba con la cabeza 3 studs
			-- arriba del agua (cuello de T-rex casi vertical).
			if i < n or n == 1 then
				px += self.swimNeck * sw / math.max(1, n - 1)
			end
			-- Gira a los costados alrededor de la vertical del mundo vista desde esta articulación (ya con el
			-- cuerpo inclinado y los tramos anteriores puestos): con el eje propio del tramo la cabeza se ladeaba.
			local up = ((motor.Part0 :: BasePart).CFrame * motor.C0):VectorToObjectSpace(Vector3.yAxis)
			motor.Transform = CFrame.fromAxisAngle(up, yaw * w) * CFrame.Angles(px, 0, 0)
		end
		-- Acostándose o durmiendo, la cabeza bajaba antes que el cuerpo y atravesaba el piso en la
		-- transición: si la cabeza (o los pétalos) quedan bajo el suelo, el cuello la levanta lo justo.
		local headM = self.m.Head
		local lift = self.headLift or 0
		if headM and (rest > 0.01 or eat > 0.01 or math.abs(act.neckPitch) > 0.01 or lift > 0) and dig < 0.01 then -- sigue hasta soltar del todo al levantarse
			local head = headM.Part1 :: BasePart
			local lowest = math.huge
			local parts = { head }
			for _, nm in self.neck do
				table.insert(parts, nm.Part1 :: BasePart) -- cuello y nuca también (la nuca quedaba abajo)
			end
			for _, p in self.headParts do
				table.insert(parts, p)
			end
			for i, tipM in self.petalTips or {} do
				table.insert(parts, tipM.Part1 :: BasePart)
				local point = self.m["PetalPointTip" .. i] -- la semipunta, lo más lejos de la cabeza
				if point then
					table.insert(parts, point.Part1 :: BasePart)
				end
			end
			for _, p in parts do
				local cf, half = p.CFrame, p.Size / 2
				for _, sx in { -1, 1 } do
					for _, sy in { -1, 1 } do
						for _, sz in { -1, 1 } do
							lowest = math.min(lowest, cf:PointToWorldSpace(half * Vector3.new(sx, sy, sz)).Y)
						end
					end
				end
			end
			local hit = workspace:Raycast(head.Position + Vector3.new(0, 3, 0), Vector3.new(0, -20, 0), groundParams)
			if hit then
				local base = ((self.neck[1].Part0 :: BasePart).CFrame * self.neck[1].C0).Position
				local reach = math.max(0.5, (head.Position - base).Magnitude)
				local pen = hit.Position.Y + 0.05 - lowest
				if pen > 0 then
					lift += pen / reach
				elseif pen < -0.2 then
					lift -= 0.4 * dt -- vuelve a bajar despacio cuando el cuerpo ya se acomodó
				end
				-- Comer y beber: la cabeza tiene que llegar al suelo (o al agua). Con un ángulo fijo Musgo
				-- quedaba con el hocico en el aire (Lucas 2026-12-03); ahora se mide cuánto falta y el
				-- cuello (y el pecho, si no alcanza) bajan hasta tocar.
				if eat > 0.3 then
					local targetY = hit.Position.Y + 0.15 -- apenas arriba: el que levanta la cabeza (pen) no pelea
					if self.drinking then
						local w =
							workspace:Raycast(head.Position + Vector3.new(0, 3, 0), Vector3.new(0, -20, 0), waterParams)
						if w and w.Material == Enum.Material.Water then
							targetY = w.Position.Y - 0.15
						end
					end
					local gap = lowest - targetY
					self.eatDip =
						math.clamp((self.eatDip or 0) + math.clamp(gap / reach, -0.3, 0.3) * 4 * dt * eat, 0, 1.1)
				else
					self.eatDip = math.max(0, (self.eatDip or 0) - 2 * dt)
				end
			end
		else
			lift -= dt
			self.eatDip = math.max(0, (self.eatDip or 0) - 2 * dt)
		end
		self.headLift = math.clamp(lift, 0, 1.2)
		-- Nadando, el cuello lleva la cabeza a la altura justa: Picón con media cabeza afuera (como un
		-- cocodrilo), las demás con la cabeza entera afuera.
		if headM and self.surfaceY and sw > 0.05 then
			local head = headM.Part1 :: BasePart
			-- Echada flotando baja la cabeza hasta el nivel del agua: parece que la cabeza flota sola, con el ojo
			-- todavía afuera (Lucas 2026-12-04: no hundirlo; dormida sólo lo cierra).
			local fr = math.min(1, 2 * (self.floatRest or 0))
			local want = self.surfaceY
				+ head.Size.Y * lerp(if self.croc then 0.05 else 0.55, if self.croc then -0.03 else 0.35, fr)
			local base = ((self.neck[1].Part0 :: BasePart).CFrame * self.neck[1].C0).Position
			local reach = math.max(0.5, (head.Position - base).Magnitude)
			self.swimNeck =
				math.clamp(self.swimNeck + math.clamp((want - head.Position.Y) / reach, -0.3, 0.3) * 3 * dt, -2.6, 1.2)
		else
			self.swimNeck = math.max(0, math.abs(self.swimNeck) - dt) * math.sign(self.swimNeck)
		end
		-- Nadando: la cabeza queda horizontal sobre el agua (se mide el pico respecto de la cabeza).
		-- Sin pico (Vigía, Musgo): la cabeza vuelve a la inclinación que tiene de pie.
		local snout = self.m.Snout
		if headM and sw > 0.05 then
			local hpart = headM.Part1 :: BasePart
			local now, want
			if snout then
				local dir = ((snout.Part1 :: BasePart).Position - hpart.Position).Unit
				now, want = math.asin(math.clamp(dir.Y, -1, 1)), 0.05
			else
				local vis = (self.vis2 :: CFrame):VectorToObjectSpace(hpart.CFrame.LookVector)
				now, want = math.asin(math.clamp(vis.Y, -1, 1)), self.restHeadPitch or 0
			end
			self.swimHeadP = math.clamp((self.swimHeadP or 0) + (want - now) * 3 * dt, -1.2, 1.2)
		else
			self.swimHeadP = (self.swimHeadP or 0) * math.max(0, 1 - 3 * dt)
		end
		if headM and math.abs(self.swimHeadP or 0) > 0.001 then
			headM.Transform *= CFrame.Angles((self.swimHeadP or 0) * sw, 0, 0)
		end
		-- Picazo: la cabeza se pone de costado (como un T-rex) y la mandíbula se abre y cierra.
		if headM and act.headRoll ~= 0 then
			headM.Transform *= CFrame.Angles(0, 0, act.headRoll)
		end
	end
	local jawM = self.m.Jaw
	if jawM then
		jawM.Transform = CFrame.Angles(act.jaw + eat * math.max(0, math.sin(t * 9)) * -0.25, 0, 0)
	end
	-- Ojos: dormida (también flotando) o muerta los cierra. Despierta pestañea cada 3-6 s: el ojo se tapa con
	-- el párpado (color pico) un instante (Lucas 2026-12-04).
	if #self.lids > 0 then
		local blink = false
		if not self.eyesClosed then
			local at = self.blinkAt or (t + (self.rng :: Random):NextNumber(1, 5))
			if t >= at + 0.15 then
				at = t + (self.rng :: Random):NextNumber(3, 6)
			end
			self.blinkAt = at
			blink = t >= at
		end
		local shut = self.eyesClosed or blink
		if self.eyesShut ~= shut then
			self.eyesShut = shut
			for _, e in self.eyes do
				e.Transparency = if shut then 1 else 0
			end
			for _, l in self.lids do
				l.Transparency = if shut then 0 else 1
			end
		end
	end

	-- Pétalos: entreabiertos respirando, mastican al comer, cerrados al dormir; el mordisco manda.
	local petals = self.petals :: { Motor6D }
	if #petals > 0 then
		-- De pie: semiabierta. Acostada y dormida: cerrada; acostada (despierta) se abre cada tanto.
		local closed = math.max(rest, sleep)
		local peekW = self.petalPeek or newSpring()
		self.petalPeek = peekW
		self.nextPeek = (self.nextPeek or 6) - dt
		if self.nextPeek <= 0 then
			self.nextPeek = (self.rng :: Random):NextNumber(6, 12)
			self.peekUntil = t + 1.8
		end
		step(peekW, if t < (self.peekUntil or 0) then 1 else 0, 1.2, 1, dt)
		local peek = peekW.x * math.clamp(rest - sleep, 0, 1)
		local base = lerp(lerp(-0.75, -1.4, closed), -0.8, peek)
			+ breath * 0.05 * (1 - closed)
			+ eat * 0.3 * math.sin(t * 9)
		local target = act.petal or base
		local tips = self.petalTips :: { Motor6D }
		for i, motor in petals do
			-- Tambaleo: cada pétalo se mueve solo, lento e irregular (dos ondas); dormida casi nada.
			local sway = math.sin(t * 1.3 + i * 1.3) * 0.1 + math.sin(t * 2.9 + i * 2.1) * 0.05
			-- Siempre tambalea, abierta o cerrada (dormida, un poco menos).
			local wobble = if act.petal then 0 else sway * (1 - 0.45 * sleep)
			-- Los pétalos ya vienen semicerrados en el modelo (-43°, la punta -30°): se anima respecto de eso.
			motor.Transform = CFrame.Angles(target + wobble + PETAL_REST, 0, 0)
			-- La punta acompaña con un poco de retraso visual: se curva más al cerrar y se estira al abrir.
			local tip = tips[i]
			if tip then
				local tipWobble = (math.sin(t * 1.3 + i * 1.3 - 0.8) * 0.14 + math.sin(t * 3.1 + i) * 0.05)
					* (1 - 0.45 * sleep)
				tip.Transform = CFrame.Angles(target * 0.7 + (if act.petal then 0 else tipWobble) + TIP_REST, 0, 0)
			end
		end
	end

	self:_chains(dt)
end

return CreatureAnimator
