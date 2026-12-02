--!strict
-- Anima en este cliente todas las criaturas con el tag "Creature".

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

local MAX_DIST = 300 -- más lejos no se nota y ahorra CPU

local animators: { [Model]: any } = {}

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
	watchHits(inst)
	-- Creció (Growth.server cambió medidas y articulaciones): animador nuevo con las medidas nuevas.
	inst:GetAttributeChangedSignal("Crecio"):Connect(function()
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
end)
for _, inst in CollectionService:GetTagged("Creature") do
	add(inst)
end

-- PreSimulation: antes de resolver las articulaciones, así el cuadro dibujado ya usa la pose nueva.
RunService.PreSimulation:Connect(function(dt)
	local cam = workspace.CurrentCamera
	local camPos = if cam then cam.CFrame.Position else Vector3.zero
	for model, anim in animators do
		if not model.Parent then
			animators[model] = nil
		elseif (model:GetPivot().Position - camPos).Magnitude < MAX_DIST then
			anim:update(dt)
		end
	end
end)
