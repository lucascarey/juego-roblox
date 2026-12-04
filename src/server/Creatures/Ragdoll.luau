--!strict
-- Ragdoll al morir (Lucas 2026-12-03: todas las especies, las de ahora y las que vengan).
-- Las articulaciones grandes (patas, cuello, cabeza, cola, columna, brazos de pinza) pasan de Motor6D a
-- rótula con límites; las piezas chicas (dientes, pétalos, púas, antenas, flores) siguen soldadas a su
-- pieza, así el cuerpo cae flojo con pocas uniones físicas. Funciona por nombres de pieza
-- (tools/creatures.py), igual que el animador: una especie nueva que respete los nombres ya lo tiene.
-- Rendimiento: la física corre unos segundos y después el cadáver se congela (todo anclado).

local PhysicsService = game:GetService("PhysicsService")

local Ragdoll = {}

local GROUP = "Ragdoll"
local SETTLE_SECONDS = 4.5

pcall(function()
	PhysicsService:RegisterCollisionGroup(GROUP)
end)
-- Las piezas de un mismo cadáver no chocan entre sí (temblaban trabadas); con el mundo sí.
PhysicsService:CollisionGroupSetCollidable(GROUP, GROUP, false)

-- Qué articulaciones se aflojan y cuánto pueden girar (grados).
local LOOSE: { { pattern: string, angle: number, twist: number } } = {
	{ pattern = "^Leg", angle = 75, twist = 20 },
	{ pattern = "^Foot", angle = 50, twist = 10 },
	{ pattern = "^Neck%d+$", angle = 40, twist = 15 },
	{ pattern = "^Head$", angle = 40, twist = 15 },
	{ pattern = "^HeadBack$", angle = 30, twist = 10 },
	{ pattern = "^Tail%d+$", angle = 35, twist = 10 },
	{ pattern = "^Chest$", angle = 20, twist = 10 },
	{ pattern = "^Spine$", angle = 20, twist = 10 },
	{ pattern = "^Claw[AB][LR]$", angle = 60, twist = 20 }, -- brazos de las pinzas (Hermitaño)
}

local function looseOf(name: string): { pattern: string, angle: number, twist: number }?
	for _, l in LOOSE do
		if name:match(l.pattern) then
			return l
		end
	end
	return nil
end

-- Afloja el cuerpo y lo deja caer. push: empujón opcional (dirección del último golpe).
function Ragdoll.apply(model: Model, push: Vector3?)
	if model:GetAttribute("Ragdoll") then
		return
	end
	local root = model.PrimaryPart
	if not root then
		return
	end
	model:SetAttribute("Ragdoll", true) -- el animador del cliente deja de mover las articulaciones
	model:SetAttribute("Accion", nil)
	model:SetAttribute("Postura", nil)
	local physical: { BasePart } = {}
	for _, d in model:GetDescendants() do
		if d:IsA("Motor6D") and d.Part0 and d.Part1 then
			local l = looseOf((d.Part1 :: BasePart).Name)
			if l then
				local a0 = Instance.new("Attachment")
				a0.Name = "RagA0"
				a0.CFrame = d.C0
				a0.Parent = d.Part0
				local a1 = Instance.new("Attachment")
				a1.Name = "RagA1"
				a1.CFrame = d.C1
				a1.Parent = d.Part1
				local ball = Instance.new("BallSocketConstraint")
				ball.Name = "Rotula"
				ball.Attachment0 = a0
				ball.Attachment1 = a1
				ball.LimitsEnabled = true
				ball.UpperAngle = l.angle
				ball.TwistLimitsEnabled = true
				ball.TwistLowerAngle = -l.twist
				ball.TwistUpperAngle = l.twist
				ball.Parent = d.Part1
				d.Enabled = false
				table.insert(physical, d.Part1 :: BasePart)
			end
		end
	end
	local rear = model:FindFirstChild("Rear") :: BasePart?
	if rear then
		table.insert(physical, rear)
	end
	-- Las piezas que se mueven solas chocan con el piso y tienen peso; el resto va soldado a ellas.
	for _, p in physical do
		p.CanCollide = true
		p.Massless = false
		p.CollisionGroup = GROUP
	end
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			if not table.find(physical, d) then
				d.CanCollide = false
				d.Massless = true
			end
			d.Anchored = false
		end
	end
	-- La Root (de colisión en los jugadores) no choca ni pesa: va soldada al lomo.
	root.CanCollide = false
	root.Massless = true
	local hum = model:FindFirstChildOfClass("Humanoid")
	if hum then
		hum.PlatformStand = true
		hum.AutoRotate = false
	end
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			pcall(function()
				d:SetNetworkOwner(nil) -- el servidor simula: todos lo ven caer igual
			end)
		end
	end
	-- Que no quede parado sobre las patas: un empujón de costado y un giro.
	if rear then
		local side = rear.CFrame.RightVector * (if math.random() < 0.5 then -1 else 1)
		local v = (push or Vector3.zero) + side * 6 + Vector3.new(0, 4, 0)
		rear.AssemblyLinearVelocity = v
		rear.AssemblyAngularVelocity = rear.CFrame.LookVector
			* (if side:Dot(rear.CFrame.RightVector) > 0 then -3 else 3)
	end
	-- Al rato se congela: sin física, el cadáver no cuesta nada.
	task.delay(SETTLE_SECONDS, function()
		if not model.Parent then
			return
		end
		for _, d in model:GetDescendants() do
			if d:IsA("BasePart") then
				d.AssemblyLinearVelocity = Vector3.zero
				d.Anchored = true
			end
		end
		model:SetAttribute("RagdollQuieto", true)
	end)
end

return Ragdoll
