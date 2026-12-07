--!strict
-- Planta los árboles y plantas por el zoo según la zona (shared/World/Biomas): bosques con el piso tapado de
-- plantas, claros, manchones de plantas sueltas, llanuras con un gran árbol en el centro y pradera.
-- Lo llama ZooBuilder.build() al final (modo edición). Los modelos salen de ServerStorage.FloraModelos
-- (los 33 importados: <Especie>_A/B/C, con sus tags "Flora" o "Planta" y colisiones ya puestas).
-- Siempre da el mismo resultado (semilla fija). El viento lo hace el cliente (FloraViento).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local Biomas = require(ReplicatedStorage.Shared.World.Biomas)
local ZooBounds = require(ReplicatedStorage.Shared.World.ZooBounds)

local FloraBuilder = {}

local V = Vector3.new
local SEMILLA = 2026
local BORDE = 24 -- sin flora pegada a las paredes del zoo

-- Composición de cada tipo de bosque: especie -> peso
local SELVA = { Higuera = 3, Palmera = 3, Drago = 2, Cedro = 1 }
local CONIFERAS = { PinoSilvestre = 4, Secuoya = 3, Cedro = 2, PinoPinonero = 1 }
local MEZCLA = { PinoPinonero = 2, Cedro = 2, Higuera = 1, Drago = 1, PinoSilvestre = 1, Palmera = 1, Secuoya = 1 }
-- Plantas del piso de cada zona
local PISO_BOSQUE = { Helecho = 5, OrejaElefante = 3, Platanera = 2 }
local PISO_SELVA = { Platanera = 4, OrejaElefante = 4, Helecho = 2 }
local MANCHONES = { "Helecho", "Platanera", "Aloe", "OrejaElefante", "Helecho", "Aloe" }

-- Densidad: paso de la grilla de candidatos (studs) y probabilidad de plantar en cada uno.
type Densidad = { paso: number, prob: number }
local ARBOLES: { [string]: Densidad } = {
	Bosque = { paso = 14, prob = 0.9 },
	Pradera = { paso = 16, prob = 0.012 },
}
local PLANTAS: { [string]: Densidad } = {
	Bosque = { paso = 8, prob = 0.5 },
	Plantas = { paso = 7, prob = 0.8 }, -- además, manchones con ruido
	Claro = { paso = 10, prob = 0.1 },
	Llanura = { paso = 12, prob = 0.05 },
	Pradera = { paso = 12, prob = 0.05 },
	Casas = { paso = 14, prob = 0.04 },
}
local SEP_ARBOLES = 0.6 -- distancia mínima entre árboles = (radio copa A + radio copa B) * SEP_ARBOLES
local SEP_PLANTAS = 3.2
local SEP_PLANTA_TRONCO = 7

export type Evitar = { centro: Vector3, radio: number }

type Plantilla = { modelo: Model, radio: number, abajo: number, base: number }

local rayParams = RaycastParams.new()
rayParams.IgnoreWater = false
rayParams.FilterType = Enum.RaycastFilterType.Include
rayParams.FilterDescendantsInstances = { workspace.Terrain }

local function suelo(x: number, z: number): RaycastResult?
	return workspace:Raycast(V(x, 300, z), V(0, -600, 0), rayParams)
end

-- Medio alto (Y) y medio ancho horizontal de una pieza en el mundo.
local function extents(p: BasePart): (number, number, number)
	local r = p.CFrame
	local s = p.Size / 2
	local function ax(v: Vector3): number
		return math.abs(v.X) * s.X + math.abs(v.Y) * s.Y + math.abs(v.Z) * s.Z
	end
	return ax(V(r.XVector.X, r.YVector.X, r.ZVector.X)),
		ax(V(r.XVector.Y, r.YVector.Y, r.ZVector.Y)),
		ax(V(r.XVector.Z, r.YVector.Z, r.ZVector.Z))
end

-- Radio de la copa (horizontal, desde el pivot) y cuánto queda el punto más bajo por debajo del pivot.
-- Radio de la copa (horizontal, desde el pivot), cuánto queda el nivel del suelo por debajo del pivot y
-- radio de la base del tronco. El nivel del suelo es el hueso Raiz (el origen del modelo en Blender): las
-- raíces de los árboles siguen más abajo, enterradas, así que no sirve tomar el punto más bajo.
local function medir(m: Model): (number, number, number)
	local pv = m:GetPivot().Position
	local radio, abajo, base = 0, -math.huge, 0
	for _, d in m:GetDescendants() do
		if d:IsA("BasePart") then
			local ex, ey, ez = extents(d)
			local p = d.Position
			radio = math.max(radio, math.abs(p.X - pv.X) + ex, math.abs(p.Z - pv.Z) + ez)
			abajo = math.max(abajo, pv.Y - (p.Y - ey))
			if string.find(d.Name, "TroncoBase") then
				base = math.max(base, ex, ez)
			end
		end
	end
	local raiz = m:FindFirstChild("Raiz", true)
	if raiz and raiz:IsA("Bone") then
		abajo = pv.Y - raiz.WorldPosition.Y
	end
	return radio, abajo, base
end

local function elegir(rng: Random, pesos: { [string]: number }): string
	local total = 0
	for _, w in pesos do
		total += w
	end
	local x = rng:NextNumber() * total
	for k, w in pesos do
		x -= w
		if x <= 0 then
			return k
		end
	end
	return next(pesos) :: string
end

-- Grilla espacial simple para las distancias mínimas.
local CELDA = 24
type Punto = { pos: Vector3, radio: number }
local function clave(x: number, z: number): number
	return (x // CELDA) * 100000 + (z // CELDA)
end
local function cerca(grilla: { [number]: { Punto } }, p: Vector3, dist: number, f: (Punto) -> boolean): boolean
	local n = math.ceil(dist / CELDA)
	local cx, cz = p.X // CELDA, p.Z // CELDA
	for i = -n, n do
		for j = -n, n do
			local lista = grilla[(cx + i) * 100000 + (cz + j)]
			if lista then
				for _, q in lista do
					if f(q) then
						return true
					end
				end
			end
		end
	end
	return false
end
local function meter(grilla: { [number]: { Punto } }, q: Punto)
	local k = clave(q.pos.X, q.pos.Z)
	local lista = grilla[k]
	if not lista then
		lista = {}
		grilla[k] = lista
	end
	table.insert(lista, q)
end

function FloraBuilder.build(evitar: { Evitar }): (number, number)
	local fuente = ServerStorage:FindFirstChild("FloraModelos")
	if not fuente then
		warn("FloraBuilder: falta ServerStorage.FloraModelos con los modelos de flora; no se planta nada")
		return 0, 0
	end
	local old = workspace:FindFirstChild("Flora")
	if old then
		old:Destroy()
	end
	local raiz = Instance.new("Folder")
	raiz.Name = "Flora"
	local carpetaArboles = Instance.new("Folder")
	carpetaArboles.Name = "Arboles"
	carpetaArboles.Parent = raiz
	local carpetaPlantas = Instance.new("Folder")
	carpetaPlantas.Name = "Plantas"
	carpetaPlantas.Parent = raiz

	-- plantillas por especie: { [especie] = { Plantilla } }
	local especies: { [string]: { Plantilla } } = {}
	local porNombre: { [string]: Plantilla } = {}
	for _, m in fuente:GetChildren() do
		if m:IsA("Model") then
			local especie = string.match(m.Name, "^(.-)_%a$") or m.Name
			local radio, abajo, base = medir(m)
			local t = { modelo = m, radio = radio, abajo = abajo, base = base }
			especies[especie] = especies[especie] or {}
			table.insert(especies[especie], t)
			porNombre[m.Name] = t
		end
	end

	local rng = Random.new(SEMILLA)
	local arboles: { [number]: { Punto } } = {}
	local plantas: { [number]: { Punto } } = {}
	local nArboles, nPlantas = 0, 0

	local function prohibido(x: number, z: number, margen: number): boolean
		for _, e in evitar do
			local dx, dz = x - e.centro.X, z - e.centro.Z
			if dx * dx + dz * dz < (e.radio + margen) ^ 2 then
				return true
			end
		end
		return false
	end

	local function colocar(t: Plantilla, x: number, z: number, escala: number, carpeta: Folder, hundir: number): boolean
		local hit = suelo(x, z)
		if not hit or hit.Material == Enum.Material.Water then
			return false
		end
		-- En pendiente se apoya en el punto más bajo alrededor de la base: del lado bajo las raíces llegan
		-- al suelo y del lado alto quedan enterradas (nunca colgando en el aire).
		local y = hit.Position.Y
		local r = t.base * escala * 0.85
		if r > 0.5 then
			for k = 0, 7 do
				local a = k / 8 * 2 * math.pi
				local h = suelo(x + math.cos(a) * r, z + math.sin(a) * r)
				if h and h.Material ~= Enum.Material.Water then
					y = math.min(y, h.Position.Y)
				end
			end
		end
		local c = t.modelo:Clone()
		c:ScaleTo(c:GetScale() * escala)
		local yaw = CFrame.Angles(0, rng:NextNumber(0, 2 * math.pi), 0)
		c:PivotTo(CFrame.new(x, y + t.abajo * escala - hundir, z) * yaw * t.modelo:GetPivot().Rotation)
		c.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
		-- Rendimiento: el importador de FBX deja una carpeta InitialPoses (3 CFrameValue por hueso) y un
		-- AnimationController que no usamos; con miles de plantas eran ~140.000 instancias de más.
		for _, d in c:GetChildren() do
			if d.Name == "InitialPoses" or d:IsA("AnimationController") then
				d:Destroy()
			end
		end
		for _, d in c:GetDescendants() do
			-- hojas y plantas: no son piso para las patas ni para la IA
			if d:IsA("BasePart") and (not d.CanCollide or string.find(d.Name, "Hojas")) then
				d.CanCollide = false
				d.CanQuery = false
				d.CanTouch = false
			end
		end
		c.Parent = carpeta
		return true
	end

	local function arbol(especie: string, x: number, z: number): boolean
		local lista = especies[especie]
		if not lista then
			return false
		end
		local t = lista[rng:NextInteger(1, #lista)]
		local escala = rng:NextNumber(0.92, 1.08) -- variación extra dentro de cada tamaño
		local r = t.radio * escala
		local p = V(x, 0, z)
		if
			cerca(arboles, p, (r + 60) * SEP_ARBOLES, function(q)
				return (q.pos - p).Magnitude < (r + q.radio) * SEP_ARBOLES
			end)
		then
			return false
		end
		local hit = suelo(x, z)
		if not hit or hit.Normal.Y < 0.85 then -- ni en pendientes fuertes
			return false
		end
		if not colocar(t, x, z, escala, carpetaArboles, 0.5) then
			return false
		end
		meter(arboles, { pos = p, radio = r })
		nArboles += 1
		return true
	end

	local function planta(especie: string, x: number, z: number): boolean
		local lista = especies[especie]
		if not lista then
			return false
		end
		local p = V(x, 0, z)
		if
			cerca(plantas, p, SEP_PLANTAS, function(q)
				return (q.pos - p).Magnitude < SEP_PLANTAS
			end)
			or cerca(arboles, p, SEP_PLANTA_TRONCO, function(q)
				return (q.pos - p).Magnitude < SEP_PLANTA_TRONCO
			end)
		then
			return false
		end
		local t = lista[rng:NextInteger(1, #lista)]
		if not colocar(t, x, z, rng:NextNumber(0.85, 1.15), carpetaPlantas, 0.3) then
			return false
		end
		meter(plantas, { pos = p, radio = 0 })
		nPlantas += 1
		return true
	end

	local c, h = ZooBounds.CENTER, ZooBounds.HALF
	local x0, x1 = c.X - h.X + BORDE, c.X + h.X - BORDE
	local z0, z1 = c.Z - h.Z + BORDE, c.Z + h.Z - BORDE

	-- 1) el gran árbol de cada llanura
	for _, l in Biomas.LLANURAS do
		local t = porNombre[l.arbol]
		if t and colocar(t, l.centro.X, l.centro.Z, 1.1, carpetaArboles, 0.5) then
			meter(arboles, { pos = V(l.centro.X, 0, l.centro.Z), radio = t.radio * 1.1 })
			nArboles += 1
		end
	end

	-- 2) árboles: bosques densos y alguno suelto en la pradera salvaje
	for _, zona in { "Bosque", "Pradera" } do
		local d = ARBOLES[zona]
		for x = x0, x1, d.paso do
			for z = z0, z1, d.paso do
				local px, pz = x + rng:NextNumber(-0.45, 0.45) * d.paso, z + rng:NextNumber(-0.45, 0.45) * d.paso
				if Biomas.en(px, pz) ~= zona or Biomas.salvaje(px, pz) < 0.5 or rng:NextNumber() > d.prob then
					continue
				end
				if prohibido(px, pz, 20) then
					continue
				end
				local tipo = Biomas.tipoBosque(px, pz)
				local pesos = if tipo < -0.15 then SELVA elseif tipo > 0.15 then CONIFERAS else MEZCLA
				arbol(elegir(rng, pesos), px, pz)
			end
		end
	end

	-- 3) plantas: el piso del bosque, los manchones, y pocas sueltas en el resto
	for zona, d in PLANTAS do
		for x = x0, x1, d.paso do
			for z = z0, z1, d.paso do
				local px, pz = x + rng:NextNumber(-0.5, 0.5) * d.paso, z + rng:NextNumber(-0.5, 0.5) * d.paso
				local casas = Biomas.salvaje(px, pz) < 0.5
				local aca = if casas then "Casas" else Biomas.en(px, pz)
				if aca ~= zona or prohibido(px, pz, 4) then
					continue
				end
				local prob = d.prob
				local especie: string
				if zona == "Bosque" then
					especie = elegir(rng, if Biomas.tipoBosque(px, pz) < -0.15 then PISO_SELVA else PISO_BOSQUE)
				elseif zona == "Plantas" then
					-- manchones: cada mancha es casi toda de una sola especie
					local n = math.noise(px / 22, pz / 22, 7.3)
					prob *= math.clamp((n + 0.15) / 0.45, 0.1, 1)
					local k = math.floor((math.noise(px / 45, pz / 45, 31.1) + 1) * 3) % #MANCHONES + 1
					especie = if rng:NextNumber() < 0.8 then MANCHONES[k] else MANCHONES[rng:NextInteger(1, #MANCHONES)]
				elseif zona == "Llanura" then
					especie = "Aloe"
				else
					especie = if rng:NextNumber() < 0.6 then "Aloe" else "Helecho"
				end
				if rng:NextNumber() < prob then
					planta(especie, px, pz)
				end
			end
		end
	end

	raiz.Parent = workspace
	print(string.format("FloraBuilder: %d árboles, %d plantas", nArboles, nPlantas))
	return nArboles, nPlantas
end

return FloraBuilder
