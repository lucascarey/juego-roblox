--!strict
-- Zonas naturales del zoo (Lucas 2026-12-05: "zonas de bosque con el piso tapado de plantas varias, zonas de
-- solo plantas, claros, llanuras con un gran árbol en el centro... algo natural").
-- Lo usan ZooBuilder (material del suelo) y FloraBuilder (qué se planta y qué tan denso). Todo sale de ruido
-- fijo, así que el mismo punto siempre da la misma zona.
--
-- Zonas:
--   Bosque   árboles juntos, el piso tapado de helechos, plataneras y orejas de elefante
--   Claro    hueco sin árboles adentro de un bosque, pasto con pocas plantas
--   Plantas  manchones de plantas sin árboles
--   Llanura  pasto abierto con un gran árbol solo en el centro
--   Pradera  pasto con alguna planta o árbol suelto (lo que queda)
-- El centro del zoo (las casas de cada especie y el lago) queda como Pradera para no tapar a las criaturas.

export type Bioma = "Bosque" | "Claro" | "Plantas" | "Llanura" | "Pradera"
export type Llanura = { centro: Vector3, radio: number, arbol: string }

local Biomas = {}

-- Rectángulo de las casas de las especies (las cuatro zonas originales de 480 x 400) y el lago del medio.
Biomas.CASAS_CENTRO = Vector3.new(0, 0, 80)
Biomas.CASAS_MEDIO = Vector3.new(240, 0, 200)

-- Llanuras: pasto abierto alrededor de un árbol grande. Elegidas a mano en el anillo salvaje.
Biomas.LLANURAS = {
	{ centro = Vector3.new(-400, 0, -250), radio = 85, arbol = "Higuera_C" },
	{ centro = Vector3.new(390, 0, 420), radio = 80, arbol = "PinoPinonero_C" },
	{ centro = Vector3.new(420, 0, -260), radio = 75, arbol = "Drago_C" },
	{ centro = Vector3.new(-380, 0, 450), radio = 70, arbol = "Cedro_C" },
} :: { Llanura }

local function smooth(t: number): number
	t = math.clamp(t, 0, 1)
	return t * t * (3 - 2 * t)
end

-- 0 adentro del rectángulo de las casas, 1 a 60 studs o más afuera.
function Biomas.salvaje(x: number, z: number): number
	local dx = math.abs(x - Biomas.CASAS_CENTRO.X) - Biomas.CASAS_MEDIO.X
	local dz = math.abs(z - Biomas.CASAS_CENTRO.Z) - Biomas.CASAS_MEDIO.Z
	return smooth(math.max(dx, dz) / 60)
end

-- Qué tan "de bosque" es el punto (> 0 es bosque). Manchas grandes de ~250 studs.
function Biomas.bosque(x: number, z: number): number
	return math.noise(x / 210, z / 210, 3.3) + 0.35 * math.noise(x / 70, z / 70, 5.9) + 0.08
end

-- Tipo de bosque: < -0.15 selva (higuera, palmera, drago), > 0.15 coníferas (pinos, secuoya, cedro), mezcla en el medio.
function Biomas.tipoBosque(x: number, z: number): number
	return math.noise(x / 380, z / 380, 21.7)
end

function Biomas.en(x: number, z: number): Bioma
	if Biomas.salvaje(x, z) < 0.5 then
		return "Pradera"
	end
	for _, l in Biomas.LLANURAS do
		local dx, dz = x - l.centro.X, z - l.centro.Z
		if dx * dx + dz * dz < l.radio * l.radio then
			return "Llanura"
		end
	end
	local b = Biomas.bosque(x, z)
	if b > 0 then
		-- claros: huecos redondeados adentro del bosque
		if math.noise(x / 55, z / 55, 9.1) > 0.38 then
			return "Claro"
		end
		return "Bosque"
	end
	-- borde del bosque y manchones aparte: plantas sin árboles
	if b > -0.22 or math.noise(x / 60, z / 60, 13.4) > 0.3 then
		return "Plantas"
	end
	return "Pradera"
end

return Biomas
