--!strict
-- Números de juego por especie (adulto). Las crías se escalan con ageScale.

export type Stats = {
	walk: number, -- studs/s
	sprint: number,
	crouch: number?, -- velocidad agazapada (tecla C); solo las especies sigilosas. El atributo
	-- "Agazapado" queda en el modelo: la visión nocturna (futura) las marca mucho menos así.
	jumpPower: number, -- más bajo = salta menos (pesada)
	jumpGravity: number, -- fracción de la gravedad en el aire: < 1 = arco más lento y pesado
	jumpForward: number, -- empuje hacia adelante al saltar (studs/s, adulta)
	maxHealth: number,
	stamina: number,
	sprintCost: number, -- por segundo
	jumpCost: number,
	staminaRegen: number, -- por segundo, de pie sin correr
	regenRest: number, -- vida por segundo acostada
	regenSleep: number, -- vida por segundo durmiendo
	standUpRest: number, -- segundos para levantarse estando acostada
	standUpSleep: number, -- ...estando dormida (más lento)
	damageTail: number,
	damageHead: number,
	damageBite: number?,
	primary: string, -- ataque del clic izquierdo
	secondary: string, -- ataque del clic derecho (clic corto)
	frontAttack: string, -- el que usa la IA cuando el enemigo está adelante
	damage: { [string]: number }?, -- daño de ataques propios de la especie (Pinzazo, Empujon)
	burrow: boolean?, -- Z entierra en vez de acostarse/dormir; enterrada no recibe daño
	armor: number?, -- fracción del daño que recibe (caparazón: < 1)
	sizeRange: { number }?, -- tamaño individual al azar (cada adulto distinto)
	youngSpeed: number?, -- velocidad de la cría respecto de la adulta (default 0.55)
	restPose: string?, -- "Sentada": descansa y duerme sentada sobre las ancas (Vigía) en vez de acostarse
	canJump: boolean?, -- false = no salta (pesado: Hermitaño)
	pounce: boolean?, -- clic izquierdo mantenido: salto cargado que muerde al caer; sin control en el aire (Grieta)
	runStride: number?, -- multiplica la zancada al trotar/correr (Grieta: zancada de raptor un poco más larga)
	lieTuck: boolean?, -- acostada con las delanteras recogidas bajo el pecho (Vigía) en vez de estiradas
	runBonus: { [string]: number }?, -- daño extra de un ataque si viene corriendo (0.8 = +80% a toda velocidad)
	ai: Behavior?, -- cómo vive como NPC (CreatureAI)
	-- "Plantas" (default), "Carne" o "Omnivoro". Lucas 2026-12-03: carnívoras y omnívoras se alimentan SOLO
	-- de cadáveres; herbívoras SOLO de vegetación comestible (la comida en detalle se modela más adelante).
	diet: string?,
	-- Nado en el agua honda (Swim.luau). Sin esto camina por el fondo (Hermitaño).
	--   style "Cocodrilo": patas pegadas, serpentea rápido con la espalda afuera (Picón).
	--   style "Remo": patalea despacio con medio cuerpo hundido y la cabeza afuera.
	swim: { style: string, speed: number, sprint: number }?,
	armElbow: boolean?, -- las delanteras son brazos: el codo dobla hacia atrás (Picón, como un espinosaurio)
	idleUpright: boolean?, -- quieta se para en las patas traseras (Picón); camina y corre en cuatro
	-- Presas (Lucas 2026-12-04): fauna chica no jugable. meat = carne fija del cadáver (cada unidad llena el doble
	-- de la barra de comida: 0.125 = 25%). hop = bípeda que avanza a saltos con las dos patas juntas (Saltón).
	meat: number?,
	hop: boolean?,
	prey: boolean?, -- no jugable (sin estación en el zoo, sin huevo ni crías)
}

-- Conducta de la especie como NPC (pedido de Lucas 2026-12-02).
export type Behavior = {
	social: string, -- "Familia" (madre con sus crías), "Manada", "Colonia" (grupo grande), "Solitaria"
	roam: number, -- radio que recorre alrededor de su casa (studs, adulta)
	nomad: boolean?, -- la casa se va corriendo: el grupo viaja
	openGround: boolean?, -- prefiere el pasto abierto, lejos de árboles y paredes
	ambush: boolean?, -- caza al acecho: se agazapa quieta y salta sobre lo que pasa cerca
	hunter: boolean?, -- con hambre ataca a otras criaturas y jugadores más chicos que ella
	flee: number?, -- 0..1: qué tan rápido huye un adulto (más alto = más miedosa)
	-- Temperamento (CreatureAI, Lucas 2026-12-03): cómo reacciona ante una amenaza.
	--   "Territorial": defiende su zona, sus crías y su grupo; avisa y después carga (Musgo).
	--   "Jauria": caza en manada desde el sigilo, ataca en ráfaga, se repliega y rodea (Grieta).
	--   "Enterrador": ante el peligro se entierra y espera a que pase (Hermitaño).
	--   "Manso": tranquila; si la atacan devuelve un golpe y la manada escapa junta (Vigía).
	--   "Solitario": tranquila y sola; pelea si la atacan y, muerta de hambre sin carroña cerca, ataca a una
	--     criatura más chica (Picón, omnívora).
	style: string?,
	territory: number?, -- radio de su territorio alrededor de la casa (Territorial)
	water: boolean?, -- le gusta el agua: explora y descansa en el lago (Picón)
	graze: boolean?, -- omnívora que también pasta (Picón); las demás carnívoras/omnívoras no
	nocturnal: boolean?, -- activa de noche: no duerme de noche (Grieta caza)
}

local SpeciesStats: { [string]: Stats } = {
	Musgo = {
		walk = 8,
		sprint = 20,
		jumpPower = 24, -- con jumpGravity 0.55 sube ~2.6 studs (un humano ~7)
		jumpGravity = 0.55,
		jumpForward = 6,
		maxHealth = 120,
		stamina = 100,
		sprintCost = 16,
		jumpCost = 25,
		staminaRegen = 14,
		regenRest = 3,
		regenSleep = 7,
		standUpRest = 2,
		standUpSleep = 4,
		damageTail = 18,
		damageHead = 10,
		primary = "Coletazo",
		secondary = "Cabezazo",
		frontAttack = "Cabezazo",
		-- En familia (madre, joven y cría), pastando en el pasto abierto.
		ai = { social = "Familia", roam = 24, openGround = true, flee = 0.5, style = "Territorial", territory = 30 },
		swim = { style = "Remo", speed = 3.5, sprint = 5.5 },
	},
	-- Especie 2: cazadora liviana y atlética; su arma es la boca en estrella.
	Grieta = {
		walk = 8,
		sprint = 30, -- la carroñera rápida de este mundo
		crouch = 4.5,
		jumpPower = 34, -- más liviana que Musgo: salta más alto y más lejos hacia adelante
		jumpGravity = 0.6,
		jumpForward = 16,
		maxHealth = 110,
		stamina = 100,
		sprintCost = 14,
		jumpCost = 22,
		staminaRegen = 12,
		regenRest = 3,
		regenSleep = 7,
		standUpRest = 2.3,
		standUpSleep = 4.5,
		damageTail = 0, -- sin coletazo (Lucas 2026-12-02: no tenía sentido en Grieta)
		damageHead = 10,
		damageBite = 22,
		damage = { Abalanzarse = 16 }, -- golpe al caer encima de la presa (con carga completa)
		pounce = true,
		diet = "Carne",
		runStride = 1.15, -- zancada de velocirraptor un poco más larga al correr (Lucas 2026-12-02)
		primary = "Mordisco",
		secondary = "Abalanzarse",
		frontAttack = "Mordisco",
		-- Carroñera/cazadora nómada en manada; caza al acecho agazapada en el pasto.
		ai = {
			social = "Manada",
			roam = 40,
			nomad = true,
			ambush = true,
			hunter = true,
			flee = 0.4,
			style = "Jauria",
			nocturnal = true,
		},
		swim = { style = "Remo", speed = 4, sprint = 6.5 },
	},
	-- Especie 3: acorazada, lenta y resistente; se entierra y queda intocable.
	Hermitano = {
		walk = 3.4, -- lento y pesado (Lucas 2026-12-02: con 2.5/5 el juego se hacía tedioso)
		sprint = 7,
		jumpPower = 14,
		jumpGravity = 0.8,
		jumpForward = 3,
		maxHealth = 200,
		stamina = 80,
		sprintCost = 18,
		jumpCost = 30,
		staminaRegen = 10,
		regenRest = 5, -- enterrado
		regenSleep = 5,
		standUpRest = 3.4, -- desenterrarse: saca las patas una por una
		standUpSleep = 3.4,
		damageTail = 0,
		damageHead = 12,
		damage = { Pinzazo = 20, Empujon = 14 },
		primary = "Pinzazo",
		secondary = "Empujon",
		frontAttack = "Pinzazo",
		-- Sedentario en grupos grandes; descansa mucho y se entierra ante el peligro.
		ai = { social = "Colonia", roam = 9, flee = 0.8, style = "Enterrador" },
		diet = "Omnivoro", -- come de cadáveres (como carroñero), no pasta
		burrow = true,
		armor = 0.6, -- el caparazón aguanta rasguños y golpes
		sizeRange = { 0.5, 1.8 }, -- adultos de ~7 a ~25 studs (2 a 7 m)
		youngSpeed = 0.75, -- la cría (Lucas 2026-12-02: más rápida; con 0.5 iba a 1.8 studs/s)
		canJump = false, -- pesado: no salta
	},
	-- Especie 4: herbívora altísima de cuello largo; pega desde arriba con la cabeza y pisotea.
	Vigia = {
		walk = 7, -- patas largas: pasos largos y pausados
		sprint = 24,
		jumpPower = 31, -- patas largas: salta alto (Lucas 2026-12-02: con 16 casi no despegaba; 26 aún poco)
		jumpGravity = 0.7,
		jumpForward = 8,
		maxHealth = 170,
		stamina = 100,
		sprintCost = 15,
		jumpCost = 28,
		staminaRegen = 12,
		regenRest = 3,
		regenSleep = 7,
		standUpRest = 2.6,
		standUpSleep = 4.8,
		damageTail = 0,
		damageHead = 14,
		damage = { Mazazo = 26, Coz = 24 },
		runBonus = { Mazazo = 0.8 }, -- cabezazo corriendo: hasta +80%
		primary = "Mazazo",
		secondary = "Coz", -- patada de caballo hacia atrás (reemplaza al pisotón)
		frontAttack = "Mazazo",
		-- Descansa echada como Musgo pero con las delanteras recogidas bajo el pecho y las traseras muy
		-- flexionadas hasta apoyar el torso (Lucas 2026-12-02; reemplaza la pose sentada de caballo).
		lieTuck = true,
		-- Tranquila, en manada (Lucas 2026-12-03: si la atacan devuelve una patada o un cabezazo y la manada
		-- escapa junta, como ciervos).
		ai = { social = "Manada", roam = 30, flee = 0.2, style = "Manso" },
		swim = { style = "Remo", speed = 3.5, sprint = 5 },
	},
	-- Especie 5: omnívora grande y solitaria que vive en el agua. Quieta se para en dos patas, camina y corre en
	-- cuatro, y nada como un cocodrilo (mucho más rápido que las demás).
	Picon = {
		walk = 8,
		sprint = 22,
		jumpPower = 22, -- pesada: salta poco
		jumpGravity = 0.6,
		jumpForward = 6,
		maxHealth = 160,
		stamina = 110,
		sprintCost = 15,
		jumpCost = 28,
		staminaRegen = 12,
		regenRest = 3,
		regenSleep = 7,
		standUpRest = 2.4,
		standUpSleep = 4.5,
		damageTail = 0,
		damageHead = 12,
		damage = { Picazo = 26, Pisoton = 22 },
		primary = "Picazo", -- estira el cuello y muerde con la cabeza de costado (como un T-rex)
		secondary = "Pisoton", -- se para en dos patas y baja las delanteras de golpe
		frontAttack = "Picazo",
		diet = "Omnivoro",
		idleUpright = true,
		armElbow = true, -- brazos finos de espinosaurio con 3 dedos largos (Lucas 2026-12-04)
		lieTuck = true, -- echada con las delanteras recogidas bajo el pecho, como la Vigía (Lucas 2026-12-03)
		swim = { style = "Cocodrilo", speed = 14, sprint = 26 },
		-- Solitaria y tranquila, le gusta el agua; pelea si la atacan y, muerta de hambre sin carroña cerca,
		-- puede atacar a una más chica (CreatureAI: "Solitario").
		ai = { social = "Solitaria", roam = 40, flee = 0.3, style = "Solitario", water = true, graze = true },
	},
}

-- Presas (Lucas 2026-12-04): chicas, cobardes (PreyAI) y una sola llena el 25% de la barra de comida. Nunca
-- atacan (daño 0). Aparecen ya adultas, un poco más chicas que una cría de Musgo, y varían de tamaño.
local function prey(walk: number, sprint: number, hp: number, extra: { [string]: any }): Stats
	local st: any = {
		walk = walk,
		sprint = sprint,
		jumpPower = 30,
		jumpGravity = 0.7,
		jumpForward = 10,
		maxHealth = hp,
		stamina = 100,
		sprintCost = 10,
		jumpCost = 15,
		staminaRegen = 15,
		regenRest = 2,
		regenSleep = 4,
		standUpRest = 0.8, -- se levantan enseguida (asustadizas)
		standUpSleep = 1.6,
		damageTail = 0,
		damageHead = 0,
		primary = "Cabezazo",
		secondary = "Cabezazo",
		frontAttack = "Cabezazo",
		sizeRange = { 0.85, 1.1 },
		youngSpeed = 1,
		meat = 0.125,
		prey = true,
		ai = { social = "Solitaria", roam = 40, openGround = true, flee = 1, style = "Cobarde" },
	}
	for k, v in extra do
		st[k] = v
	end
	return st
end
-- Más lentas que una cazadora corriendo (Lucas 2026-12-06: "todavía es muy difícil darles mordiscos").
SpeciesStats.Salton = prey(4, 17, 24, { hop = true })
SpeciesStats.Hociquin = prey(4.5, 15, 30, { armor = 0.85 })

-- Las crías son más lentas y más débiles.
local function ageScale(age: number): number
	return 0.4 + 0.6 * age
end

-- Velocidad por edad: la cría al 55% de la adulta (pedido de Lucas). Aparte de ageScale para no
-- cambiar vida ni daño de las crías.
-- size: tamaño individual (atributo Size). Los más grandes van algo más rápido (raíz cuadrada): con la
-- velocidad igual para todos, los chicos movían las patas frenéticamente y no llegaban.
-- species: con youngSpeed propio (Hermitaño) las crías van más lento, para que den pasos tranquilos.
local function speedScale(age: number, size: number?, species: string?): number
	local st = species and SpeciesStats[species]
	local young = st and st.youngSpeed or 0.55
	return (young + (1 - young) * age) * math.sqrt(size or 1)
end

-- Tamaño individual: al azar dentro del rango de la especie (1 si no tiene).
local function randomSize(species: string, rng: Random?): number
	local s = SpeciesStats[species]
	local r = s and s.sizeRange
	if not r then
		return 1
	end
	return (rng or Random.new()):NextNumber(r[1], r[2])
end

-- Daño base (adulta) de un ataque de la especie; el combate y el HUD usan el mismo número.
local function attackDamage(st: Stats, kind: string): number
	if kind == "Coletazo" then
		return st.damageTail
	elseif kind == "Mordisco" then
		return st.damageBite or st.damageHead
	elseif st.damage and st.damage[kind] then
		return st.damage[kind]
	end
	return st.damageHead
end

-- Come carne (carnívora u omnívora): solo se alimenta de cadáveres.
local function eatsMeat(st: Stats?): boolean
	return st ~= nil and (st.diet == "Carne" or st.diet == "Omnivoro")
end

return {
	eatsMeat = eatsMeat,
	attackDamage = attackDamage,
	randomSize = randomSize,
	get = function(species: string): Stats?
		return SpeciesStats[species]
	end,
	ageScale = ageScale,
	speedScale = speedScale,
}
