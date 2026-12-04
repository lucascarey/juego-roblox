--!strict
-- Anima en este cliente todas las criaturas con el tag "Creature".
-- Rendimiento (Lucas 2026-12-03: pocos FPS). Técnicas de LOD de animación de juegos grandes:
--   - Frecuencia por distancia: cerca cada cuadro; lejos cada 2, 4 u 8 cuadros (con el tiempo acumulado,
--     así se mueven a la misma velocidad). Fuera de la pantalla, muy de vez en cuando.
--   - Repartidas: cada criatura tiene su turno, no se actualizan todas en el mismo cuadro.
--   - Texturas: lejos se sacan las texturas de las piezas (quedan con el color de la pieza, que es el
--     tono del atlas); cada cara texturada es un dibujo más para la placa de video.
--   - Ragdoll: muerta deja de animarse (la física manda).

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local CreatureAnimator = require(ReplicatedStorage.Shared.Creatures.CreatureAnimator)
local CrabAnimator = require(ReplicatedStorage.Shared.Creatures.CrabAnimator)
-- Si el módulo de efectos falla, las criaturas se animan igual (sin sonido ni partículas).
local fxOk, CreatureFX = pcall(require, script.Parent:WaitForChild("CreatureFX"))
if not fxOk then
	warn("CreatureFX no cargó:", CreatureFX)
end

-- Lucas 2026-12-04: "subir un poco la distancia de renderizado de otras criaturas" (antes 300 / 130 / 110).
local MAX_DIST = 360 -- más lejos no se nota y ahorra CPU
local TEX_FAR = 160 -- más lejos se sacan las texturas
local TEX_NEAR = 140 -- más cerca se vuelven a poner (histéresis: no parpadea en el borde)

local animators: { [Model]: any } = {}
-- Por criatura: tiempo acumulado sin actualizar, turno, texturas guardadas.
type Lod = { acc: number, slot: number, textures: { [Texture]: Instance }?, far: boolean }
local lods: { [Model]: Lod } = {}
local nextSlot = 0

-- Saca o vuelve a poner las texturas de una criatura.
local function setTextures(model: Model, lod: Lod, far: boolean)
	if lod.far == far then
		return
	end
	lod.far = far
	if far then
		local saved = {}
		for _, d in model:GetDescendants() do
			if d:IsA("Texture") then
				saved[d] = d.Parent :: Instance
				d.Parent = nil
			end
		end
		lod.textures = saved
	elseif lod.textures then
		for t, parent in lod.textures do
			if parent.Parent then
				t.Parent = parent
			end
		end
		lod.textures = nil
	end
end

-- Muerta (ragdoll): las articulaciones que siguen soldadas vuelven a su pose de armado; la física mueve
-- el resto. Sin esto el cliente dibujaba las piezas corridas respecto de lo que simula el servidor.
local function onRagdoll(model: Model)
	for _, d in model:GetDescendants() do
		if d:IsA("Motor6D") then
			d.Transform = CFrame.identity
		end
	end
end

-- Sangre cuando le pegan (el servidor marca el atributo Golpe en la víctima).
local function watchHits(model: Model)
	if not fxOk then
		return
	end
	model:GetAttributeChangedSignal("Golpe"):Connect(function()
		local body = (model:FindFirstChild("Chest") or model:FindFirstChild("Rear") or model.PrimaryPart) :: BasePart?
		if body then
			local anim = animators[model]
			local size = if anim and anim.legLen then anim.legLen else 3.4
			local top = body.Position + Vector3.new(0, body.Size.Y * 0.4, 0)
			local fx = CreatureFX :: any
			fx.blood(top, size)
		end
	end)
end

local function add(inst: Instance)
	if not inst:IsA("Model") or animators[inst] then
		return
	end
	-- Con streaming el modelo llega antes que sus piezas (son Atomic: llegan todas juntas).
	if not inst.PrimaryPart then
		local conn
		conn = inst:GetPropertyChangedSignal("PrimaryPart"):Connect(function()
			conn:Disconnect()
			task.defer(add, inst)
		end)
		return
	end
	-- Patas de cangrejo (Hermitaño) usan su propio animador.
	local anim = if CrabAnimator.is(inst) then CrabAnimator.new(inst) else CreatureAnimator.new(inst)
	if fxOk then
		anim.onEvent = (CreatureFX :: any).play -- sonidos y partículas
	end
	animators[inst] = anim
	nextSlot += 1
	lods[inst] = lods[inst] or { acc = 0, slot = nextSlot, textures = nil, far = false }
	watchHits(inst)
	if inst:GetAttribute("Ragdoll") then
		onRagdoll(inst)
	end
	inst:GetAttributeChangedSignal("Ragdoll"):Connect(function()
		if inst:GetAttribute("Ragdoll") then
			onRagdoll(inst)
		end
	end)
	-- Creció (Growth.server cambió medidas y articulaciones): animador nuevo con las medidas nuevas.
	inst:GetAttributeChangedSignal("Crecio"):Connect(function()
		local lod = lods[inst]
		if lod and lod.far then
			-- Las texturas guardadas son las viejas (el servidor puso nuevas): se vuelve a medir.
			lod.textures, lod.far = nil, false
		end
		if animators[inst] then
			local fresh = if CrabAnimator.is(inst) then CrabAnimator.new(inst) else CreatureAnimator.new(inst)
			if fxOk then
				fresh.onEvent = (CreatureFX :: any).play
			end
			animators[inst] = fresh
		end
	end)
end

CollectionService:GetInstanceAddedSignal("Creature"):Connect(function(inst)
	-- Con streaming las piezas pueden llegar después del modelo.
	task.defer(add, inst)
end)
CollectionService:GetInstanceRemovedSignal("Creature"):Connect(function(inst)
	animators[inst :: Model] = nil
	lods[inst :: Model] = nil
end)
for _, inst in CollectionService:GetTagged("Creature") do
	add(inst)
end

-- PreSimulation: antes de resolver las articulaciones, así el cuadro dibujado ya usa la pose nueva.
local frame = 0
RunService.PreSimulation:Connect(function(dt)
	frame += 1
	local cam = workspace.CurrentCamera
	local camCF = if cam then cam.CFrame else CFrame.identity
	local camPos = camCF.Position
	local camLook = camCF.LookVector
	for model, anim in animators do
		if not model.Parent then
			animators[model] = nil
			lods[model] = nil
			continue
		end
		local lod = lods[model]
		if not lod then
			continue
		end
		local pos = model:GetPivot().Position
		local off = pos - camPos
		local d = off.Magnitude
		setTextures(model, lod, if lod.far then d > TEX_NEAR else d > TEX_FAR)
		if d >= MAX_DIST or model:GetAttribute("Ragdoll") then
			lod.acc = 0
			continue
		end
		-- Fuera de la pantalla (detrás de la cámara, con margen por el tamaño): casi no se anima.
		local onScreen = d < 25 or off:Dot(camLook) > -0.2 * d
		local every = if not onScreen then 12 elseif d < 50 then 1 elseif d < 110 then 2 elseif d < 200 then 4 else 8
		lod.acc += dt
		if every == 1 or (frame + lod.slot) % every == 0 then
			anim:update(lod.acc)
			lod.acc = 0
		end
	end
end)
