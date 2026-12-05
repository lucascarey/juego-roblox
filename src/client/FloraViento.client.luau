--!strict
--!native
-- Viento y empuje de la flora, sólo en este cliente (no cuesta red ni servidor).
--
-- Árboles (tag "Flora"): el tronco y las ramas son de madera y NO se mueven. Sólo se mecen los
-- huesos cuyo nombre empieza con "Hojas" (la copa), con un viento suave y ráfagas.
-- Plantas (tag "Planta"): además del viento, los huesos "Tallo*" se doblan hacia afuera cuando una
-- criatura o jugador pasa por encima o al lado, y vuelven con un resorte.
--
-- Rendimiento (Lucas 2026-12-05, el viento costaba ~20 FPS): la lista se clasifica de a poco (no
-- todos los cuadros), lo que está detrás de la cámara no se anima, lo cercano se anima todos los
-- cuadros y lo lejano por turnos con un tope de tiempo por cuadro. Lo muy lejano queda quieto.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local NEAR = 70 -- studs: se anima todos los cuadros (y las plantas se doblan al pisarlas)
local FAR_TREE = 320 -- studs: copas de árboles hasta acá se mecen por turnos; más lejos quedan quietas
local FAR_PLANT = 140 -- studs: plantas chicas; más lejos el balanceo no se nota
local SCAN_PER_FRAME = 300 -- piezas que se reclasifican por cuadro (~0,2 s para recorrer todo)
local MID_BUDGET = 0.0012 -- segundos por cuadro para animar lo lejano (el resto espera su turno)
-- Plantas chicas más lejos que esto se sacan del dibujo en este cliente (a esa distancia miden
-- pocos píxeles y las tapan otras plantas); medido 2026-12-05: en el bosque pasar de ~1.700 plantas
-- dibujadas a ~200 sube de ~30 a ~42 FPS. HIDE_MARGIN evita que parpadeen en el borde.
local PLANT_VIEW = 220
local HIDE_MARGIN = 12
local PUSH_RADIUS = 6 -- studs alrededor de la planta en los que una criatura la empuja

-- viento global (dirección en XZ) y fuerza
local UP = Vector3.new(0, 1, 0)
local WIND_DIR = Vector3.new(1, 0, 0.35).Unit
local LEAF_SWAY = math.rad(2.2) -- balanceo de la copa
local LEAF_GUST = math.rad(2.5) -- extra en ráfagas
local STEM_SWAY = math.rad(5) -- las plantas chicas se mueven más
local PUSH_BEND = math.rad(38) -- cuánto se dobla una planta al pisarla
local WIND_AXIS = UP:Cross(WIND_DIR) -- girar alrededor de este eje inclina a favor del viento

type Swayer = {
	bone: Bone,
	-- El viento y el empuje se calculan como giros en el mundo y se pasan al espacio del hueso (cada
	-- hoja apunta para otro lado). Como los giros son chicos, rest⁻¹·giro(eje, a)·rest = giro(rest⁻¹·eje, a):
	-- alcanza con guardar los ejes ya pasados al espacio del hueso y armar un solo CFrame por cuadro.
	rest: CFrame,
	windLocal: Vector3, -- eje del viento en el espacio del hueso
	upLocal: Vector3, -- eje vertical en el espacio del hueso
	pos: Vector3, -- posición en reposo (la flora no se mueve): evita leer WorldPosition cada cuadro
	phase: number,
	amp: number,
	stem: boolean,
	-- resorte del empuje (sólo plantas)
	bend: Vector3, -- eje de giro actual (magnitud = ángulo)
	vel: Vector3,
}

type Item = {
	model: Model,
	pos: Vector3,
	radius: number,
	plant: boolean,
	swayers: { Swayer },
	home: Instance?, -- carpeta original mientras la planta está oculta por lejana (nil = visible)
}

local items: { [Model]: Item } = {}
local list: { Item } = {}

-- se rehace como mucho una vez por cuadro (al cargar llegan miles de modelos seguidos)
local listDirty = false
local function rebuildList()
	listDirty = true
end
local function doRebuildList()
	listDirty = false
	table.clear(list)
	for _, it in items do
		table.insert(list, it)
	end
end

local watchers: { [Model]: RBXScriptConnection } = {}

local function addBone(model: Model, d: Instance, isPlant: boolean)
	if not d:IsA("Bone") then
		return
	end
	local bone = d :: Bone
	local leaf = string.sub(bone.Name, 1, 5) == "Hojas"
	local stem = isPlant and string.sub(bone.Name, 1, 5) == "Tallo"
	if not (leaf or stem) then
		return
	end
	local it = items[model]
	if it then
		for _, s in it.swayers do
			if s.bone == bone then
				return
			end
		end
	else
		local _, size = model:GetBoundingBox()
		it = {
			model = model,
			pos = model:GetPivot().Position,
			radius = math.max(size.X, size.Z) * 0.5,
			plant = isPlant,
			swayers = {},
		}
		items[model] = it
		rebuildList()
	end
	local wp = bone.WorldPosition
	local parent = bone.Parent
	local parentCf = if parent and parent:IsA("Bone")
		then parent.WorldCFrame
		elseif parent and parent:IsA("BasePart") then parent.CFrame
		else CFrame.identity
	local rest = (parentCf * bone.CFrame).Rotation
	table.insert(it.swayers, {
		bone = bone,
		rest = rest,
		windLocal = rest:VectorToObjectSpace(WIND_AXIS),
		upLocal = rest:VectorToObjectSpace(Vector3.yAxis),
		pos = wp,
		-- la fase depende de la posición: la onda de viento recorre el bosque
		phase = wp.X * 0.05 + wp.Z * 0.04 + math.random() * 0.6,
		amp = if stem then STEM_SWAY else LEAF_SWAY,
		stem = stem,
		bend = Vector3.zero,
		vel = Vector3.zero,
	})
end

local function track(inst: Instance, isPlant: boolean)
	if not inst:IsA("Model") or watchers[inst :: Model] then
		return
	end
	local model = inst :: Model
	for _, d in model:GetDescendants() do
		addBone(model, d, isPlant)
	end
	-- con StreamingEnabled los huesos pueden llegar después que el modelo: se suman al llegar
	watchers[model] = model.DescendantAdded:Connect(function(d)
		if d:IsA("Bone") then
			task.defer(addBone, model, d, isPlant)
		end
	end)
end

local function untrack(inst: Instance)
	if not inst:IsA("Model") then
		return
	end
	local model = inst :: Model
	local c = watchers[model]
	if c then
		c:Disconnect()
		watchers[model] = nil
	end
	if items[model] then
		items[model] = nil
		rebuildList()
	end
end

-- Al sacar una planta del workspace se le va el tag del árbol de instancias visible: se ignora ese
-- aviso mientras la ocultamos nosotros (sigue en la lista para volver a mostrarla).
local function onTagRemoved(inst: Instance)
	local it = if inst:IsA("Model") then items[inst :: Model] else nil
	if it and it.home and inst.Parent == nil then
		return
	end
	untrack(inst)
end

for _, tag in { "Flora", "Planta" } do
	local isPlant = tag == "Planta"
	CollectionService:GetInstanceAddedSignal(tag):Connect(function(i)
		task.defer(track, i, isPlant)
	end)
	CollectionService:GetInstanceRemovedSignal(tag):Connect(onTagRemoved)
	for _, i in CollectionService:GetTagged(tag) do
		track(i, isPlant)
	end
end

-- posiciones de todo lo que puede empujar plantas (criaturas y personajes)
local pushers: { Vector3 } = {}
local function collectPushers()
	table.clear(pushers)
	for _, m in CollectionService:GetTagged("Creature") do
		if m:IsA("Model") then
			table.insert(pushers, (m :: Model):GetPivot().Position)
		end
	end
	for _, p in Players:GetPlayers() do
		local c = p.Character
		local root = c and c:FindFirstChild("HumanoidRootPart")
		if root and root:IsA("BasePart") then
			table.insert(pushers, root.Position)
		end
	end
end

-- Clasificación (cada ~0,3 s, repartida en varios cuadros): distancia a la cámara y si está a la vista.
-- Así el bucle de cada cuadro no recorre las ~3.500 piezas de flora, sólo las que se ven cerca.
local near: { Item } = {} -- se animan todos los cuadros
local mid: { Item } = {} -- se animan por turnos, con un tope de tiempo por cuadro
local nextNear: { Item } = {}
local nextMid: { Item } = {}
local scanIdx = 1
local midIdx = 1

-- Oculta o vuelve a mostrar una planta lejana. Sacarla del workspace (sólo en este cliente) es lo que
-- de verdad ahorra: con transparencia el motor igual la procesa.
local function setPlantVisible(it: Item, visible: boolean)
	if visible and it.home then
		local home = it.home
		it.home = nil
		pcall(function()
			it.model.Parent = home
		end)
	elseif not visible and not it.home then
		local home = it.model.Parent
		if home then
			it.home = home
			it.model.Parent = nil
		end
	end
end

local function classify(it: Item, camPos: Vector3, look: Vector3)
	local off = it.pos - camPos
	local dist = off.Magnitude
	if it.plant then
		if dist > PLANT_VIEW + HIDE_MARGIN then
			setPlantVisible(it, false)
			return
		elseif dist < PLANT_VIEW then
			setPlantVisible(it, true)
		end
		if it.home then
			return
		end
	end
	local far = if it.plant then FAR_PLANT else FAR_TREE
	if dist > far + it.radius then
		return
	end
	-- fuera de cámara (detrás o muy al costado) no se anima: nadie lo ve moverse
	if dist > it.radius + 12 and off:Dot(look) < -it.radius then
		return
	end
	if dist <= NEAR + it.radius then
		table.insert(nextNear, it)
	else
		table.insert(nextMid, it)
	end
end

-- ¿Hay alguna criatura lo bastante cerca como para doblar esta planta?
local function pushedNear(it: Item): boolean
	local r = it.radius + PUSH_RADIUS
	for _, p in pushers do
		local dx, dz = p.X - it.pos.X, p.Z - it.pos.Z
		if dx * dx + dz * dz < r * r then
			return true
		end
	end
	return false
end

local function animate(it: Item, t: number, step: number, gust: number, pushOn: boolean)
	local push = pushOn and pushedNear(it)
	for _, s in it.swayers do
		local w = math.sin(t * 1.3 + s.phase) * 0.7 + math.sin(t * 2.9 + s.phase * 1.7) * 0.3
		local lean = s.amp * (w + gust * 0.8) + (if s.stem then 0 else LEAF_GUST * gust * 0.5)
		-- inclinación a favor del viento + un poco de torsión vertical, como un solo giro
		local rot = s.windLocal * lean + s.upLocal * (math.sin(t * 0.9 + s.phase) * s.amp * 0.4)

		if s.stem then
			local moving = s.bend.Magnitude > 1e-4 or s.vel.Magnitude > 1e-4
			if push or (pushOn and moving) then
				-- empuje: se dobla en dirección contraria a la criatura más cercana
				local target = Vector3.zero
				if push then
					local bp = s.pos
					for _, p in pushers do
						local off = Vector3.new(bp.X - p.X, 0, bp.Z - p.Z)
						local d = off.Magnitude
						if d < PUSH_RADIUS and d > 1e-3 and math.abs(bp.Y - p.Y) < 8 then
							local k = 1 - d / PUSH_RADIUS
							target += UP:Cross(off.Unit) * (PUSH_BEND * k)
						end
					end
					if target.Magnitude > PUSH_BEND then
						target = target.Unit * PUSH_BEND
					end
				end
				-- resorte amortiguado: rápido al doblarse, vuelve con un pequeño rebote
				local accel = (target - s.bend) * 90 - s.vel * 11
				s.vel += accel * step
				s.bend += s.vel * step
			elseif moving then
				-- se alejó la cámara con la planta doblada: que vuelva sola, sin resorte
				s.bend *= 0.85
				s.vel = Vector3.zero
			end
			if s.bend.Magnitude > 1e-4 then
				rot += s.rest:VectorToObjectSpace(s.bend)
			end
		end
		local ang = rot.Magnitude
		s.bone.Transform = if ang > 1e-6 then CFrame.fromAxisAngle(rot / ang, ang) else CFrame.identity
	end
end

RunService.RenderStepped:Connect(function(dt: number)
	local cam = workspace.CurrentCamera
	if not cam then
		return
	end
	local camPos = cam.CFrame.Position
	local look = cam.CFrame.LookVector
	local t = os.clock()

	if listDirty then
		doRebuildList()
	end

	-- 1) clasificar un tramo de la lista por cuadro; al terminar la vuelta, cambiar a las listas nuevas
	local n = #list
	if n > 0 then
		local stop = math.min(n, scanIdx + SCAN_PER_FRAME - 1)
		for i = scanIdx, stop do
			classify(list[i], camPos, look)
		end
		scanIdx = stop + 1
		if scanIdx > n then
			scanIdx = 1
			near, nextNear = nextNear, near
			mid, nextMid = nextMid, mid
			table.clear(nextNear)
			table.clear(nextMid)
			midIdx = 1
		end
	end

	-- ráfaga: ruido lento compartido, siempre >= 0
	local gust = math.max(0, math.noise(t * 0.18, 0.5) * 1.6)

	-- 2) lo cercano: todos los cuadros, con empuje de criaturas
	if #near > 0 then
		collectPushers()
	end
	for _, it in near do
		if it.model.Parent then
			animate(it, t, dt, gust, it.plant)
		end
	end

	-- 3) lo lejano: por turnos hasta gastar el presupuesto del cuadro (el paso de tiempo del resorte
	-- no importa acá porque lejos no hay empuje)
	local m = #mid
	if m > 0 then
		local deadline = os.clock() + MID_BUDGET
		local done = 0
		while done < m and os.clock() < deadline do
			if midIdx > m then
				midIdx = 1
			end
			local it = mid[midIdx]
			if it.model.Parent then
				animate(it, t, 0, gust, false)
			end
			midIdx += 1
			done += 1
		end
	end
end)
