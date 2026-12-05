--!strict
-- Viento y empuje de la flora, sólo en este cliente (no cuesta red ni servidor).
--
-- Árboles (tag "Flora"): el tronco y las ramas son de madera y NO se mueven. Sólo se mecen los
-- huesos cuyo nombre empieza con "Hojas" (la copa), con un viento suave y ráfagas.
-- Plantas (tag "Planta"): además del viento, los huesos "Tallo*" se doblan hacia afuera cuando una
-- criatura o jugador pasa por encima o al lado, y vuelven con un resorte.
--
-- Rendimiento: sólo se anima lo que está cerca de la cámara; lo lejano se actualiza cada varios
-- cuadros y lo muy lejano queda quieto.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local NEAR = 90 -- studs: se anima todos los cuadros
local FAR = 260 -- studs: hasta acá se anima cada 4 cuadros; más lejos queda quieto
local PUSH_RADIUS = 6 -- studs alrededor de la planta en los que una criatura la empuja

-- viento global (dirección en XZ) y fuerza
local WIND_DIR = Vector3.new(1, 0, 0.35).Unit
local LEAF_SWAY = math.rad(2.2) -- balanceo de la copa
local LEAF_GUST = math.rad(2.5) -- extra en ráfagas
local STEM_SWAY = math.rad(5) -- las plantas chicas se mueven más
local PUSH_BEND = math.rad(38) -- cuánto se dobla una planta al pisarla

type Swayer = {
	bone: Bone,
	-- orientación del hueso en reposo (mundo): el viento y el empuje se calculan en el mundo y se
	-- pasan al espacio del hueso, porque cada hoja apunta para otro lado
	rest: CFrame,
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
	swayers: { Swayer },
}

local items: { [Model]: Item } = {}
local list: { Item } = {}

local function rebuildList()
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
		it = { model = model, pos = model:GetPivot().Position, swayers = {} }
		items[model] = it
		rebuildList()
	end
	local wp = bone.WorldPosition
	local parent = bone.Parent
	local parentCf = if parent and parent:IsA("Bone")
		then parent.WorldCFrame
		elseif parent and parent:IsA("BasePart") then parent.CFrame
		else CFrame.identity
	table.insert(it.swayers, {
		bone = bone,
		rest = (parentCf * bone.CFrame).Rotation,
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

for _, tag in { "Flora", "Planta" } do
	local isPlant = tag == "Planta"
	CollectionService:GetInstanceAddedSignal(tag):Connect(function(i)
		task.defer(track, i, isPlant)
	end)
	CollectionService:GetInstanceRemovedSignal(tag):Connect(untrack)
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

local frame = 0
RunService.RenderStepped:Connect(function(dt: number)
	frame += 1
	local cam = workspace.CurrentCamera
	if not cam then
		return
	end
	local camPos = cam.CFrame.Position
	local t = os.clock()
	-- ráfaga: ruido lento compartido, siempre >= 0
	local gust = math.max(0, math.noise(t * 0.18, 0.5) * 1.6)
	local windAxis = Vector3.yAxis:Cross(WIND_DIR) -- girar alrededor de este eje inclina a favor del viento
	local havePushers = false

	for _, it in list do
		local dist = (it.pos - camPos).Magnitude
		if dist > FAR then
			continue
		end
		if dist > NEAR and (frame + (it.swayers[1].phase * 10 // 1)) % 4 ~= 0 then
			continue
		end
		local step = if dist > NEAR then dt * 4 else dt
		for _, s in it.swayers do
			local w = math.sin(t * 1.3 + s.phase) * 0.7 + math.sin(t * 2.9 + s.phase * 1.7) * 0.3
			local lean = s.amp * (w + gust * 0.8) + (if s.stem then 0 else LEAF_GUST * gust * 0.5)
			-- giro en el mundo: inclinación a favor del viento + un poco de torsión vertical
			local world = CFrame.fromAxisAngle(windAxis, lean)
				* CFrame.fromAxisAngle(Vector3.yAxis, math.sin(t * 0.9 + s.phase) * s.amp * 0.4)

			if s.stem and dist <= NEAR then
				if not havePushers then
					collectPushers()
					havePushers = true
				end
				-- empuje: se dobla en dirección contraria a la criatura más cercana
				local target = Vector3.zero
				local bp = s.bone.WorldPosition
				for _, p in pushers do
					local off = Vector3.new(bp.X - p.X, 0, bp.Z - p.Z)
					local d = off.Magnitude
					if d < PUSH_RADIUS and d > 1e-3 and math.abs(bp.Y - p.Y) < 8 then
						local k = 1 - d / PUSH_RADIUS
						target += Vector3.yAxis:Cross(off.Unit) * (PUSH_BEND * k)
					end
				end
				if target.Magnitude > PUSH_BEND then
					target = target.Unit * PUSH_BEND
				end
				-- resorte amortiguado: rápido al doblarse, vuelve con un pequeño rebote
				local accel = (target - s.bend) * 90 - s.vel * 11
				s.vel += accel * step
				s.bend += s.vel * step
				if s.bend.Magnitude > 1e-4 then
					world = CFrame.fromAxisAngle(s.bend.Unit, s.bend.Magnitude) * world
				end
			end
			-- Transform se aplica en el espacio del hueso: rest⁻¹ · giro_mundo · rest
			s.bone.Transform = s.rest:Inverse() * world * s.rest
		end
	end
end)
