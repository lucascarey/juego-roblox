--!strict
-- Zona de pruebas tipo zoo: baseplate plano con un corral por especie (pasto con desniveles para
-- probar cómo las patas se adaptan al terreno) con huevo, cría, joven y adulta adentro.
-- Especie nueva = una entrada más en PENS.
-- Se corre en modo edición (desde Studio / MCP): ZooBuilder.build().

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local CreatureBuilder = require(ReplicatedStorage.Shared.Creatures.CreatureBuilder)
local Species = require(ReplicatedStorage.Shared.Creatures.Species)
local SpeciesStats = require(ReplicatedStorage.Shared.Creatures.SpeciesStats)
local Biomas = require(ReplicatedStorage.Shared.World.Biomas)
local FloraBuilder = require(script.Parent.FloraBuilder)
local ZooBounds = require(ReplicatedStorage.Shared.World.ZooBounds)

local ZooBuilder = {}

local V = Vector3.new
local VOXEL = 4

-- Un solo corral grande (Lucas 2026-12-02: "unificar todo el zoo en una gran celda") dividido en cuatro
-- zonas, una por especie (su casa: huevo, grupo y montículo; el agua es el lago del centro). El piso de afuera está a y = 0.
-- Lucas 2026-12-03 (Picón): más grande, sin cercos y con un lago en el centro, de costa suave como una
-- playa y cada vez más hondo hacia el medio. Picón vive en la orilla sur del lago.
local PEN_SIZE = V(240, 0, 200) -- cada zona
local CELL_CENTER = V(0, 0, 80)
-- Lucas 2026-12-05: zoo más grande, con zonas naturales (bosques, claros, plantas, llanuras) en un anillo
-- salvaje alrededor de las casas. La celda entera la da ZooBounds; las casas siguen en el medio.
local CELL_SIZE = ZooBounds.HALF * 2
type Pen = {
	species: string,
	egg: string,
	center: Vector3,
	group: string,
	padColors: { Color3 }, -- cría, joven, adulta
	seed: number, -- semilla del montículo de excavación de la zona
	lake: boolean?, -- vive en la orilla del lago: sin zona propia (ni lomas ni montículo)
}
local PENS: { Pen } = {
	{
		species = "Musgo",
		egg = "HuevoMusgo",
		center = V(-120, 0, -20),
		group = "Familia1",
		padColors = { Color3.fromRGB(250, 196, 214), Color3.fromRGB(240, 150, 180), Color3.fromRGB(214, 112, 150) },
		seed = 0.3,
	},
	{
		species = "Grieta",
		egg = "HuevoGrieta",
		center = V(120, 0, -20),
		group = "Familia2",
		padColors = { Color3.fromRGB(226, 150, 140), Color3.fromRGB(196, 100, 92), Color3.fromRGB(156, 62, 58) },
		seed = 4.7,
	},
	{
		species = "Hermitano",
		egg = "HuevoHermitano",
		center = V(-120, 0, 180),
		group = "Familia3",
		padColors = { Color3.fromRGB(170, 200, 120), Color3.fromRGB(120, 160, 70), Color3.fromRGB(76, 112, 40) },
		seed = 8.1,
	},
	{
		species = "Vigia",
		egg = "HuevoVigia",
		center = V(120, 0, 180),
		group = "Familia4",
		padColors = { Color3.fromRGB(214, 170, 226), Color3.fromRGB(160, 110, 200), Color3.fromRGB(96, 70, 170) },
		seed = 12.4,
	},
	{
		species = "Picon",
		egg = "HuevoPicon",
		center = V(0, 0, -45), -- orilla sur del lago
		group = "Familia5",
		padColors = { Color3.fromRGB(250, 226, 130), Color3.fromRGB(226, 186, 60), Color3.fromRGB(70, 120, 150) },
		seed = 16.2,
		lake = true,
	},
}
-- Lago del centro: playa suave (profundidad -LAKE_D * (1 - r/R)^LAKE_EXP, casi plana en la orilla) y el
-- agua hasta LAKE_LEVEL. Es la única agua del zoo (Lucas 2026-12-04: sin laguitos por zona, el lago más
-- grande y con más parte honda para probar a Picón). La IA lo encuentra por el Bebedero con atributo Lago.
local LAKE_R = 105
local LAKE_D = 26
local LAKE_EXP = 1.2
local LAKE_LEVEL = -1
local LAKE_SHORE = 34 -- franja alrededor donde las lomas bajan a 0 (la playa)
local EDGE = 12 -- franja junto al borde de la celda que queda plana (empalma con la losa a y = 0)
-- Zona de excavación de cada corral (posición relativa al centro, lejos de las lomas).
-- El agua va como líquido aparte del sólido (canal LiquidOccupancy) para que llene el lago sin escalones.
local DIG = V(22, 0, -38)
local FLOOR_DEPTH = 32 -- el lago baja hasta -LAKE_D

local function folder(name: string): Folder
	local old = workspace:FindFirstChild(name)
	if old then
		old:Destroy()
	end
	local f = Instance.new("Folder")
	f.Name = name
	f.Parent = workspace
	return f
end

-- Altura del pasto: lomas suaves en toda la celda, y en cada zona un par de montículos y un escalón;
-- todo bajando a 0 cerca del borde y en la playa del lago.
local function height(x: number, z: number): number
	local cx, cz = x - CELL_CENTER.X, z - CELL_CENTER.Z
	local edgeDist = math.min(CELL_SIZE.X / 2 - math.abs(cx), CELL_SIZE.Z / 2 - math.abs(cz))
	local fade = math.clamp((edgeDist - EDGE) / 18, 0, 1)
	fade = fade * fade * (3 - 2 * fade)
	local h = 4.5 * math.noise(cx / 46, cz / 46, 0.3) + 2 * math.noise(cx / 17, cz / 17, 7.1)
	for _, pen in PENS do
		if pen.lake then
			continue
		end
		local lx, lz = x - pen.center.X, z - pen.center.Z
		h += 7 * math.exp(-((lx + 38) ^ 2 + (lz - 18) ^ 2) / 300) -- loma
		h += 4 * math.exp(-((lx - 42) ^ 2 + (lz + 22) ^ 2) / 180) -- montículo
		-- Escalón (desnivel marcado) en una franja de la zona, con borde en rampa empinada (4 studs)
		-- para que las crías también puedan subirlo.
		local inX = math.clamp(math.min(lx - 10, 60 - lx) / 4, 0, 1)
		local inZ = math.clamp(math.min(lz - 8, 52 - lz) / 4, 0, 1)
		h += 2.5 * inX * inZ
	end
	-- Anillo salvaje: lomas más grandes y suaves.
	local w = Biomas.salvaje(x, z)
	if w > 0 then
		h += w * (5 + 7 * math.noise(cx / 140, cz / 140, 40.2) + 2.5 * math.noise(cx / 45, cz / 45, 41.7))
	end
	-- Sin pozos bajo el nivel del borde salvo el agua.
	h = math.max(0, h) * fade
	-- Lago: las lomas bajan a 0 en la playa y desde la orilla el fondo baja de a poco hasta el centro.
	local ld = math.sqrt(cx * cx + cz * cz)
	local shore = math.clamp((ld - LAKE_R) / LAKE_SHORE, 0, 1)
	h *= shore * shore * (3 - 2 * shore)
	if ld < LAKE_R then
		h -= LAKE_D * (1 - ld / LAKE_R) ^ LAKE_EXP
	end
	return h
end

local function terrain()
	local t = workspace.Terrain
	local hx, hz = CELL_SIZE.X / 2, CELL_SIZE.Z / 2
	local minC = V(CELL_CENTER.X - hx, -FLOOR_DEPTH, CELL_CENTER.Z - hz)
	local nx, nz = CELL_SIZE.X / VOXEL, CELL_SIZE.Z / VOXEL
	local ny = (FLOOR_DEPTH + 32) / VOXEL
	local mats, occ, liquid = {}, {}, {}
	for ix = 1, nx do
		mats[ix], occ[ix], liquid[ix] = {}, {}, {}
		for iy = 1, ny do
			mats[ix][iy], occ[ix][iy], liquid[ix][iy] = {}, {}, {}
		end
		for iz = 1, nz do
			local x = minC.X + (ix - 0.5) * VOXEL
			local z = minC.Z + (iz - 0.5) * VOXEL
			local h = height(x, z)
			local inLake = math.sqrt((x - CELL_CENTER.X) ^ 2 + (z - CELL_CENTER.Z) ^ 2) < LAKE_R + 4
			-- piso de hojas en el bosque, pasto en el resto
			local surface = if Biomas.en(x, z) == "Bosque" then Enum.Material.LeafyGrass else Enum.Material.Grass
			for iy = 1, ny do
				local bottom = minC.Y + (iy - 1) * VOXEL
				local o = math.clamp((h - bottom) / VOXEL, 0, 1)
				mats[ix][iy][iz] = if o > 0 then surface else Enum.Material.Air
				occ[ix][iy][iz] = o
				-- El agua llena hasta LAKE_LEVEL lo que el pasto deja libre en el lago.
				liquid[ix][iy][iz] = if inLake and h < LAKE_LEVEL
					then math.clamp((LAKE_LEVEL - bottom) / VOXEL, 0, 1)
					else 0
			end
		end
	end
	local region = Region3.new(minC, minC + V(nx, ny, nz) * VOXEL)
	t:WriteVoxelChannels(region, VOXEL, { SolidMaterial = mats, SolidOccupancy = occ, LiquidOccupancy = liquid })
end

local function block(parent: Instance, name: string, size: Vector3, cf: CFrame, color: Color3, mat: Enum.Material)
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = mat
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

-- Baseplate: una losa grande con un hueco en cada corral (ahí el piso es todo terreno, y el lago
-- baja más que y = 0). Se arma en rectángulos: grilla con los bordes de la losa y de los corrales, sin las
-- celdas de adentro de un corral, juntando las celdas seguidas de cada columna.
local function baseplate(parent: Instance)
	local cx, cz = CELL_CENTER.X, CELL_CENTER.Z
	local half = math.max(CELL_SIZE.X, CELL_SIZE.Z) / 2 + 100
	local xs, zs =
		{ cx - half, cx + half, cx - CELL_SIZE.X / 2, cx + CELL_SIZE.X / 2 }, {
			cz - half,
			cz + half,
			cz - CELL_SIZE.Z / 2,
			cz + CELL_SIZE.Z / 2,
		}
	for _, pen in PENS do
		if pen.lake then
			continue
		end
		table.insert(xs, pen.center.X - PEN_SIZE.X / 2)
		table.insert(xs, pen.center.X + PEN_SIZE.X / 2)
		table.insert(zs, pen.center.Z - PEN_SIZE.Z / 2)
		table.insert(zs, pen.center.Z + PEN_SIZE.Z / 2)
	end
	table.sort(xs)
	table.sort(zs)
	local function inPen(x: number, z: number): boolean
		-- toda la celda es terreno (casas y anillo salvaje)
		if math.abs(x - cx) < CELL_SIZE.X / 2 and math.abs(z - cz) < CELL_SIZE.Z / 2 then
			return true
		end
		for _, pen in PENS do
			if
				not pen.lake
				and math.abs(x - pen.center.X) < PEN_SIZE.X / 2
				and math.abs(z - pen.center.Z) < PEN_SIZE.Z / 2
			then
				return true
			end
		end
		return false
	end
	for i = 1, #xs - 1 do
		local x0, x1 = xs[i], xs[i + 1]
		local z0: number? = nil
		for j = 1, #zs do
			local solid = j < #zs
				and x1 - x0 > 0.01
				and zs[j + 1] - zs[j] > 0.01
				and not inPen((x0 + x1) / 2, (zs[j] + zs[j + 1]) / 2)
			if solid and not z0 then
				z0 = zs[j]
			elseif not solid and z0 then
				local zEnd = zs[j]
				block(
					parent,
					"Baseplate",
					V(x1 - x0, 16, zEnd - z0),
					CFrame.new((x0 + x1) / 2, -8, (z0 + zEnd) / 2),
					Color3.fromRGB(99, 95, 98),
					Enum.Material.SmoothPlastic
				)
				z0 = nil
			end
		end
	end
end

local rayParams = RaycastParams.new()
rayParams.IgnoreWater = true -- el agua no es piso: las patas pisan el fondo
rayParams.FilterType = Enum.RaycastFilterType.Include
rayParams.FilterDescendantsInstances = { workspace.Terrain }

local function groundAt(x: number, z: number): number
	local hit = workspace:Raycast(V(x, 200, z), V(0, -400, 0), rayParams)
	return if hit then hit.Position.Y else 0
end

-- Zona de excavación: un montoncito de cubitos de tierra apilados unos sobre otros (Lucas 2026-12-02: más
-- chico y aglomerado). Parado encima, E excava y sale un fósil (server/World/Excavation). La pieza
-- "ZonaExcavacion" es invisible y marca el centro y el radio. Los cubos no chocan ni los ven los rayos de
-- pisada: se camina a través del montón como tierra suelta.
local function digZone(parent: Instance, pen: Pen)
	local c = pen.center + DIG
	local zone = Instance.new("Model")
	zone.Name = "ZonaExcavacion"
	local rng = Random.new(math.floor(pen.seed * 1000))
	local dirt = {
		Color3.fromRGB(112, 82, 54),
		Color3.fromRGB(96, 68, 44),
		Color3.fromRGB(128, 96, 64),
		Color3.fromRGB(84, 60, 40),
	}
	-- Lucas 2026-12-10: un poco más ancho (antes R 2.6 y 40 cubitos), igual de alto.
	local R = 3.6
	local ground = groundAt(c.X, c.Z)
	for i = 1, 64 do
		-- Capas: cada capa más chica y más arriba, como un montón de tierra volcada.
		local layer = (i - 1) // 20
		local rr = R * (1 - 0.3 * layer)
		local a = rng:NextNumber(0, 2 * math.pi)
		local r = rr * math.sqrt(rng:NextNumber())
		local x, z = c.X + math.cos(a) * r, c.Z + math.sin(a) * r
		local size = rng:NextNumber(0.45, 1.0)
		local y = ground + size * 0.4 + layer * 0.45 + (1 - r / R) * 0.35
		local cube = block(
			zone,
			"Tierra" .. i,
			V(size, size, size),
			CFrame.new(x, y, z)
				* CFrame.Angles(rng:NextNumber(-0.3, 0.3), rng:NextNumber(0, math.pi), rng:NextNumber(-0.3, 0.3)),
			dirt[rng:NextInteger(1, #dirt)],
			Enum.Material.Ground
		)
		cube.CanCollide = false
		cube.CanQuery = false
		cube.CanTouch = false
	end
	local R_ZONE = R + 1.5
	local marker =
		block(zone, "Centro", V(2 * R_ZONE, 1, 2 * R_ZONE), CFrame.new(c.X, ground, c.Z), dirt[1], Enum.Material.Ground)
	marker.Transparency = 1
	marker.CanCollide = false
	marker.CanQuery = false
	marker:SetAttribute("Radio", R_ZONE)
	CollectionService:AddTag(marker, "ZonaExcavacion")
	zone.Parent = parent
end

-- Bebedero: marca invisible en el centro del lago; la IA va a su orilla a tomar agua.
local function waterMark(parent: Instance, c: Vector3, level: number, radius: number, lake: boolean)
	local mark = block(
		parent,
		if lake then "Lago" else "Bebedero",
		V(1, 1, 1),
		CFrame.new(c.X, level, c.Z),
		Color3.new(0, 0, 1),
		Enum.Material.SmoothPlastic
	)
	mark.Transparency = 1
	mark.CanCollide = false
	mark.CanQuery = false
	mark:SetAttribute("Radio", radius)
	if lake then
		mark:SetAttribute("Lago", true) -- Picón (ai.water) va a pasear y a descansar al lago
	end
	CollectionService:AddTag(mark, "Bebedero")
end

-- Las etapas de la especie junto al huevo, agrupadas como vive la especie (SpeciesStats.ai.social):
-- Familia = madre con su joven y su cría; Manada = dos adultas (una líder) con joven y cría; Colonia =
-- tres adultos con joven y cría; Solitaria = la madre con su cría y la joven por su cuenta.
-- La IA (server/Creatures/CreatureAI) maneja a las que tienen IA = true.
local function creatures(parent: Instance, pen: Pen)
	local c = pen.center
	local sp = (Species :: any)[pen.species]
	local stats = SpeciesStats.get(pen.species)
	local social = if stats and stats.ai then stats.ai.social else "Familia"
	local list = {
		{ (Species :: any)[pen.egg], V(-12, 0, -8), 30, 1, nil },
		{ sp, V(-4, 0, -12), 200, 0, "Cria" },
		{ sp, V(10, 0, 0), 160, 0.5, "Joven" },
		{ sp, V(-20, 0, 14), 120, 1, if social == "Familia" or social == "Solitaria" then "Madre" else "Lider" },
	}
	if social == "Manada" or social == "Colonia" then
		table.insert(list, { sp, V(-28, 0, 2), 100, 1, "Adulto" })
	end
	if social == "Colonia" then
		table.insert(list, { sp, V(-8, 0, 24), 140, 1, "Adulto" })
	end
	for _, s in list do
		local def, off, yaw, age, role = s[1], s[2], s[3], s[4], s[5]
		local x, z = c.X + off.X, c.Z + off.Z
		local cf = CFrame.new(x, groundAt(x, z), z) * CFrame.Angles(0, math.rad(yaw), 0)
		-- Cada individuo con su tamaño (las especies con sizeRange varían mucho de adultas).
		local model = CreatureBuilder.build(
			def,
			cf,
			{ age = age, size = if role then SpeciesStats.randomSize(pen.species) else 1 }
		)
		if role then
			model:SetAttribute("IA", true)
			-- Solitaria: la joven ya vive sola (sin grupo).
			if not (social == "Solitaria" and role == "Joven") then
				model:SetAttribute("Grupo", pen.group)
			end
			model:SetAttribute("Rol", role)
		else
			-- Huevo: un bloque invisible y fijo que choca, así el jugador no lo atraviesa (no cuesta
			-- rendimiento: es estático). Las criaturas IA lo esquivan por separación (CreatureAI).
			local bcf, size = model:GetBoundingBox()
			local col = Instance.new("Part")
			col.Name = "Colision"
			col.Anchored = true
			col.Transparency = 1
			col.CanQuery = false -- que no lo tomen los rayos de suelo de la animación
			col.CFrame, col.Size = bcf, size * Vector3.new(0.85, 1, 0.85)
			col.Parent = model
		end
		model.Parent = parent
	end
end

-- Spawn afuera del corral, del lado sur (sin cerco: se entra caminando).
local function spawnPos(): Vector3
	return V(CELL_CENTER.X, 0.5, CELL_CENTER.Z - CELL_SIZE.Z / 2 - 16)
end

-- Carteles agrupados junto al spawn (una fila por especie, una columna por etapa): cada uno convierte
-- al jugador en una etapa y lo deja adentro de su corral. Los maneja server/Creatures/PlayAsCreature.
local function stagePads(parent: Instance, pen: Pen, row: number)
	local c = pen.center
	local sp = spawnPos()
	local padZ = sp.Z - 10 - (row - 1) * 8
	local stages = {
		{ "Cría", 0, pen.padColors[1] },
		{ "Joven", 0.5, pen.padColors[2] },
		{ "Adulta", 1, pen.padColors[3] },
	}
	for i, s in stages do
		local name, age, color = s[1], s[2], s[3]
		local x = c.X + (i - 2) * 8
		local pad = block(
			parent,
			"Etapa" .. pen.species .. name,
			V(5, 1, 5),
			CFrame.new(sp.X + (i - 2) * 8, 0.5, padZ),
			color,
			Enum.Material.SmoothPlastic
		)
		pad:SetAttribute("Especie", pen.species)
		pad:SetAttribute("Edad", age)
		-- Aparece en la zona de su especie, cerca de su grupo, mirando hacia +Z.
		pad:SetAttribute("Aparece", CFrame.new(x, 0, c.Z - 36) * CFrame.Angles(0, math.pi, 0))
		local prompt = Instance.new("ProximityPrompt")
		prompt.ActionText = "Jugar como " .. string.lower(name)
		prompt.ObjectText = pen.species
		prompt.KeyboardKeyCode = Enum.KeyCode.F
		prompt.MaxActivationDistance = 8
		prompt.RequiresLineOfSight = false
		prompt.Parent = pad
		local bb = Instance.new("BillboardGui")
		bb.Size = UDim2.fromScale(7.5, 1.4) -- en studs: con todos los carteles juntos no se pisan de lejos
		bb.StudsOffset = Vector3.new(0, 2.2, 0)
		bb.AlwaysOnTop = true
		bb.MaxDistance = 60
		bb.Parent = pad
		local text = Instance.new("TextLabel")
		text.Size = UDim2.fromScale(1, 1)
		text.BackgroundTransparency = 1
		text.Font = Enum.Font.GothamBold
		text.TextScaled = true
		text.TextColor3 = Color3.new(1, 1, 1)
		text.TextStrokeTransparency = 0.4
		text.Text = pen.species .. ": " .. name
		text.Parent = bb
	end
end

function ZooBuilder.build()
	-- Fuera lo anterior (entorno y criaturas de prueba viejas).
	for _, name in { "Arena", "Baseplate", "Zoo", "_Growth", "_Preview" } do
		local old = workspace:FindFirstChild(name)
		if old then
			old:Destroy()
		end
	end
	local root = folder("Zoo")
	workspace.Terrain:Clear()
	-- Pasto (Lucas 2026-12-02): el pasto animado del terreno, corto para que se vean las patas.
	workspace.Terrain.Decoration = true
	pcall(function()
		(workspace.Terrain :: any).GrassLength = 0.45
	end)
	local t = workspace.Terrain
	t.WaterTransparency = 0.75 -- se ve el fondo y las patas adentro
	t.WaterWaveSize = 0.1
	t.WaterWaveSpeed = 8
	t.WaterReflectance = 0.6
	t.WaterColor = Color3.fromRGB(52, 120, 130)
	terrain()
	for _ = 1, 5 do
		task.wait() -- los rayos no ven el terreno nuevo enseguida (con uno solo a veces daba 0)
	end
	baseplate(root)
	local crit = Instance.new("Folder")
	crit.Name = "Criaturas"
	crit.Parent = root
	-- Orilla del agua del lago: donde el fondo pasa LAKE_LEVEL.
	waterMark(root, CELL_CENTER, LAKE_LEVEL, LAKE_R * (1 - (-LAKE_LEVEL / LAKE_D) ^ (1 / LAKE_EXP)), true)
	for row, pen in PENS do
		if not pen.lake then
			digZone(root, pen)
		end
		stagePads(root, pen, row)
		creatures(crit, pen)
	end

	local spawn = workspace:FindFirstChildOfClass("SpawnLocation")
	if spawn then
		spawn.CFrame = CFrame.new(spawnPos())
	end

	-- Flora (Lucas 2026-12-05): sin tapar las casas de cada especie, su excavación ni el lago.
	local evitar: { FloraBuilder.Evitar } = {
		{ centro = CELL_CENTER, radio = LAKE_R + 18 },
		{ centro = spawnPos(), radio = 40 },
	}
	for _, pen in PENS do
		if pen.lake then
			table.insert(evitar, { centro = pen.center, radio = 40 })
		else
			table.insert(evitar, { centro = pen.center + V(0, 0, -20), radio = 60 })
			table.insert(evitar, { centro = pen.center + DIG, radio = 10 })
		end
	end
	FloraBuilder.build(evitar)
end

return ZooBuilder
