--!strict
-- Controles cuando el jugador es una criatura: sprint con stamina, salto que gasta stamina,
-- excavar, acostarse/dormir, ataques; más el HUD (vida, stamina, estado) y la guía de controles
-- plegable. La física y el movimiento son los del Humanoid de Roblox.
-- shortcut: la stamina y la velocidad viven en el cliente (zona de pruebas); pasarlas al servidor
-- antes de abrir el juego a otros jugadores.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local SpeciesStats = require(ReplicatedStorage.Shared.Creatures.SpeciesStats)
local Swim = require(ReplicatedStorage.Shared.Creatures.Swim)
local input = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("CriaturaInput") :: RemoteEvent

local player = Players.LocalPlayer

-- ------------------------------------------------------------------------------------------
-- HUD

local COLORS = {
	panel = Color3.fromRGB(24, 26, 30),
	text = Color3.fromRGB(236, 236, 240),
	dim = Color3.fromRGB(160, 164, 172),
	key = Color3.fromRGB(58, 62, 72),
	health = Color3.fromRGB(226, 84, 104),
	stamina = Color3.fromRGB(236, 196, 72),
	food = Color3.fromRGB(150, 196, 96),
	water = Color3.fromRGB(86, 160, 226),
}

local gui = Instance.new("ScreenGui")
gui.Name = "CriaturaHUD"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = false
gui.Enabled = false
gui.Parent = player:WaitForChild("PlayerGui")

local function corner(parent: Instance, r: number)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, r)
	c.Parent = parent
end

local function label(parent: Instance, text: string, size: number, color: Color3): TextLabel
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.Font = Enum.Font.GothamMedium
	l.TextSize = size
	l.TextColor3 = color
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.Text = text
	l.Parent = parent
	return l
end

-- Barras abajo a la izquierda.
local bars = Instance.new("Frame")
bars.Name = "Barras"
bars.AnchorPoint = Vector2.new(0, 1)
bars.Position = UDim2.new(0, 16, 1, -16)
bars.Size = UDim2.fromOffset(240, 134)
bars.BackgroundColor3 = COLORS.panel
bars.BackgroundTransparency = 0.25
bars.Parent = gui
corner(bars, 10)

local function bar(y: number, name: string, color: Color3): (Frame, TextLabel)
	local l = label(bars, name, 13, COLORS.dim)
	l.Position = UDim2.fromOffset(12, y)
	l.Size = UDim2.fromOffset(70, 16)
	local back = Instance.new("Frame")
	back.Position = UDim2.fromOffset(76, y + 3)
	back.Size = UDim2.fromOffset(150, 10)
	back.BackgroundColor3 = COLORS.key
	back.Parent = bars
	corner(back, 5)
	local fill = Instance.new("Frame")
	fill.Size = UDim2.fromScale(1, 1)
	fill.BackgroundColor3 = color
	fill.Parent = back
	corner(fill, 5)
	return fill, l
end
local healthFill = bar(10, "Vida", COLORS.health)
local staminaFill = bar(30, "Stamina", COLORS.stamina)
local foodFill = bar(50, "Comida", COLORS.food)
local waterFill = bar(70, "Agua", COLORS.water)
-- Edad y velocidad de crecimiento (crece más rápido cuanto más comida y agua; Growth).
local growLabel = label(bars, "", 13, COLORS.dim)
growLabel.Position = UDim2.fromOffset(12, 90)
growLabel.Size = UDim2.fromOffset(216, 16)
local stateLabel = label(bars, "", 13, COLORS.text)

-- Stats de la criatura (arriba de las barras): vida, velocidad y daño de cada ataque, según especie y edad.
local statsPanel = Instance.new("Frame")
statsPanel.Name = "Stats"
statsPanel.AnchorPoint = Vector2.new(0, 1)
statsPanel.Position = UDim2.new(0, 16, 1, -158)
statsPanel.Size = UDim2.fromOffset(240, 88)
statsPanel.BackgroundColor3 = COLORS.panel
statsPanel.BackgroundTransparency = 0.25
statsPanel.Parent = gui
corner(statsPanel, 10)
local statsText = label(statsPanel, "", 13, COLORS.text)
statsText.Position = UDim2.fromOffset(12, 8)
statsText.Size = UDim2.new(1, -24, 1, -16)
statsText.TextYAlignment = Enum.TextYAlignment.Top
statsText.RichText = true

-- Barra de carga del salto de ataque (abajo al centro, solo mientras se carga).
local chargeBar = Instance.new("Frame")
chargeBar.Name = "CargaSalto"
chargeBar.AnchorPoint = Vector2.new(0.5, 1)
chargeBar.Position = UDim2.new(0.5, 0, 1, -90)
chargeBar.Size = UDim2.fromOffset(220, 12)
chargeBar.BackgroundColor3 = COLORS.key
chargeBar.Visible = false
chargeBar.Parent = gui
corner(chargeBar, 6)
local chargeFill = Instance.new("Frame")
chargeFill.Size = UDim2.fromScale(0, 1)
chargeFill.BackgroundColor3 = COLORS.stamina
chargeFill.Parent = chargeBar
corner(chargeFill, 6)
stateLabel.Position = UDim2.fromOffset(12, 110)
stateLabel.Size = UDim2.fromOffset(216, 16)

-- Guía de controles a la derecha, plegable con el botón o con H.
local GUIDE = {
	{ "WASD", "Moverse" },
	{ "Shift", "Sprint (gasta stamina)" },
	{ "Espacio", "Saltar / levantarse" },
	{ "Clic izq", "Coletazo" },
	{ "Clic der", "Cabezazo (clic corto)" },
	{ "E", "Comer / beber (agua) / excavar (tierra)" },
	{ "C", "Agazaparse (sigiloso, lento)" },
	{ "Z", "Acostarse (regenera vida)" },
	{ "Z otra vez", "Dormir (regenera más)" },
	{ "Moverse", "Levantarse" },
	{ "Q", "Olfato" },
	{ "H", "Mostrar / ocultar esta guía" },
}

local guide = Instance.new("Frame")
guide.Name = "Guia"
guide.AnchorPoint = Vector2.new(1, 0.5)
guide.Position = UDim2.new(1, -16, 0.5, 0)
guide.Size = UDim2.fromOffset(300, 44 + #GUIDE * 24 + 40)
guide.BackgroundColor3 = COLORS.panel
guide.BackgroundTransparency = 0.2
guide.Parent = gui
corner(guide, 10)
local title = label(guide, "Controles", 16, COLORS.text)
title.Font = Enum.Font.GothamBold
title.Position = UDim2.fromOffset(14, 10)
title.Size = UDim2.fromOffset(200, 22)
local guideDesc: { TextLabel } = {}
for i, row in GUIDE do
	local y = 40 + (i - 1) * 24
	local key = Instance.new("TextLabel")
	key.Position = UDim2.fromOffset(14, y)
	key.Size = UDim2.fromOffset(78, 20)
	key.BackgroundColor3 = COLORS.key
	key.Font = Enum.Font.GothamBold
	key.TextSize = 12
	key.TextColor3 = COLORS.text
	key.Text = row[1]
	key.Parent = guide
	corner(key, 4)
	local desc = label(guide, row[2], 13, COLORS.dim)
	guideDesc[i] = desc
	desc.Position = UDim2.fromOffset(100, y)
	desc.Size = UDim2.fromOffset(190, 20)
	desc.TextWrapped = true
end
local humanBtn = Instance.new("TextButton")
humanBtn.AnchorPoint = Vector2.new(0, 1)
humanBtn.Position = UDim2.new(0, 14, 1, -10)
humanBtn.Size = UDim2.new(1, -28, 0, 26)
humanBtn.BackgroundColor3 = COLORS.key
humanBtn.Font = Enum.Font.GothamMedium
humanBtn.TextSize = 13
humanBtn.TextColor3 = COLORS.text
humanBtn.Text = "Volver a humano"
humanBtn.Parent = guide
corner(humanBtn, 6)

local toggle = Instance.new("TextButton")
toggle.Name = "MostrarGuia"
toggle.AnchorPoint = Vector2.new(1, 0)
toggle.Position = UDim2.new(1, -16, 0, 16)
toggle.Size = UDim2.fromOffset(120, 30)
toggle.BackgroundColor3 = COLORS.panel
toggle.BackgroundTransparency = 0.2
toggle.Font = Enum.Font.GothamMedium
toggle.TextSize = 13
toggle.TextColor3 = COLORS.text
toggle.Text = "Controles (H)"
toggle.Parent = gui
corner(toggle, 8)

local function setGuide(open: boolean)
	guide.Visible = open
	toggle.Text = if open then "Ocultar (H)" else "Controles (H)"
end
setGuide(true)
toggle.Activated:Connect(function()
	setGuide(not guide.Visible)
end)
humanBtn.Activated:Connect(function()
	input:FireServer("Humano")
end)

-- ------------------------------------------------------------------------------------------
-- Estado del personaje criatura

type State = {
	model: Model,
	hum: Humanoid,
	stats: SpeciesStats.Stats,
	scale: number,
	stamina: number,
	lockedUntil: number, -- levantándose: no se puede mover
	jumpAt: number?, -- salto cargando: despega en este momento
	leapUntil: number?, -- salto en curso: mantener el empuje hacia adelante hasta este momento
	leapDir: Vector3?,
	rightDown: number?, -- clic derecho: cuándo se apretó (si se arrastra, es girar la cámara)
	charge0: number?, -- salto de ataque (Grieta): cuándo empezó a cargar
	leapPush: number?, -- empuje hacia adelante del salto en curso (si no, el de la especie)
	airVel: Vector3?, -- sin control en el aire (Grieta): velocidad horizontal con la que despegó
	drinking: boolean?, -- E apretada sobre el agua
	eating: boolean?, -- E apretada sobre el pasto (herbívoras)
	rightPos: Vector2?,
	lookSent: Vector2,
	lookAt: number,
	crouch: boolean,
}
local state: State? = nil

local function onCharacter(ch: Model)
	state = nil
	local species = ch:GetAttribute("Species") :: string?
	local stats = species and SpeciesStats.get(species)
	local hum = ch:WaitForChild("Humanoid", 5) :: Humanoid?
	if not stats or not hum then
		gui.Enabled = false
		return
	end
	local scale = SpeciesStats.ageScale(ch:GetAttribute("Age") :: number? or 1)
	state = {
		model = ch,
		hum = hum,
		stats = stats,
		scale = scale,
		stamina = stats.stamina,
		lockedUntil = 0,
		lookSent = Vector2.zero,
		lookAt = 0,
		crouch = false,
	}
	gui.Enabled = true
	-- Cada especie tiene sus ataques: la guía muestra los de esta. Al crecer se recalcula.
	local function refreshStats()
		local st = state
		if not st or st.model ~= ch then
			return
		end
		local age = ch:GetAttribute("Age") :: number? or 1
		local sc = SpeciesStats.ageScale(age)
		st.scale = sc
		local spd = SpeciesStats.speedScale(age, ch:GetAttribute("Size") :: number?, species)
		local function dmg(kind: string): string
			local v = SpeciesStats.attackDamage(stats, kind) * sc
			local bonus = stats.runBonus and stats.runBonus[kind]
			return string.format("%d", math.round(v))
				.. (if bonus then string.format(" (corriendo hasta %d)", math.round(v * (1 + bonus))) else "")
		end
		statsText.Text = string.format(
			"<b>%s</b>\nVida %d  ·  Velocidad %.1f / %.1f\n%s: %s\n%s: %s",
			species :: string,
			math.round(stats.maxHealth * sc),
			stats.walk * spd,
			stats.sprint * spd,
			stats.primary,
			dmg(stats.primary),
			if stats.pounce then "Salto y mordida" else stats.secondary,
			dmg(stats.secondary)
		)
	end
	refreshStats()
	ch:GetAttributeChangedSignal("Crecio"):Connect(refreshStats)
	guideDesc[3].Text = if stats.canJump == false then "Levantarse (no salta: es pesado)" else "Saltar / levantarse"
	-- Grieta: clic izquierdo carga el salto y el derecho muerde (Lucas 2026-12-02: con el derecho, al
	-- girar la cámara se cargaba el salto solo).
	guideDesc[4].Text = if stats.pounce then "Salto y mordida (mantener: carga)" else stats.primary
	guideDesc[5].Text = if stats.pounce then stats.primary .. " (clic corto)" else stats.secondary .. " (clic corto)"
	guideDesc[7].Text = if stats.crouch then "Agazaparse (sigiloso, lento)" else "—"
	-- Las que se entierran: Z es su único descanso.
	guideDesc[8].Text = if stats.burrow then "Enterrarse (intocable, regenera)" else "Acostarse (regenera vida)"
	guideDesc[9].Text = if stats.burrow then "—" else "Dormir (regenera más)"
	-- El salto de Roblox es instantáneo: se apaga y se hace a mano (carga con las traseras, despegue).
	hum.JumpPower = 0
	-- El agua se camina por adentro, por el fondo (Lucas 2026-12-02: nadando quedaba arriba como un piso).
	hum:SetStateEnabled(Enum.HumanoidStateType.Swimming, false)
	-- En el aire, menos gravedad: el arco dura más y se siente pesado (la gravedad de Roblox es ~5 veces
	-- la real y hace todo muy rápido).
	local root = ch.PrimaryPart :: BasePart
	local att = Instance.new("Attachment")
	att.Parent = root
	local lift = Instance.new("VectorForce")
	lift.Name = "GravedadSalto"
	lift.Attachment0 = att
	lift.RelativeTo = Enum.ActuatorRelativeTo.World
	lift.ApplyAtCenterOfMass = true
	lift.Enabled = false
	lift.Parent = root
end
player.CharacterAdded:Connect(onCharacter)
if player.Character then
	task.spawn(onCharacter, player.Character)
end

-- Hacia dónde mira la cabeza (= la cámara), en el espacio del cuerpo. Los demás lo ven por el servidor y
-- el combate lo usa para apuntar el mordisco, el cabezazo y el mazazo.
local function lookOf(s: State): Vector2?
	local cam = workspace.CurrentCamera
	local root = s.model.PrimaryPart
	if not cam or not root then
		return nil
	end
	local dir = root.CFrame:VectorToObjectSpace(cam.CFrame.LookVector)
	local yaw = math.atan2(-dir.X, -dir.Z)
	-- Cámara casi atrás: el ángulo salta de +180° a -180°; se mantiene el lado anterior (si no, la cabeza
	-- giraba de un lado al otro sin parar).
	if math.abs(yaw) > 2.3 and s.lookSent.X ~= 0 then
		yaw = math.abs(yaw) * math.sign(s.lookSent.X)
	end
	return Vector2.new(yaw, math.asin(math.clamp(dir.Y, -1, 1)) + 0.25)
end

local function sendLook(s: State, force: boolean?)
	local look = lookOf(s)
	if look and (force or (look - s.lookSent).Magnitude > 0.05) then
		s.lookSent, s.lookAt = look, os.clock()
		input:FireServer("Mirar", look)
	end
end

-- ¿Hay agua debajo de la cabeza (o del pecho)? Los rayos normales sí ven el agua del terreno.
local waterParams = RaycastParams.new()
waterParams.FilterType = Enum.RaycastFilterType.Include
waterParams.FilterDescendantsInstances = { workspace.Terrain }
waterParams.IgnoreWater = false
local function overWater(s: State): boolean
	for _, name in { "Head", "Chest", "Rear" } do
		local p = s.model:FindFirstChild(name) :: BasePart?
		if p then
			local hit = workspace:Raycast(p.Position + Vector3.new(0, 1, 0), Vector3.new(0, -20, 0), waterParams)
			if hit and hit.Material == Enum.Material.Water then
				return true
			end
		end
	end
	return false
end

-- Profundidad del agua donde está parada (0 = seco): superficie del agua menos el fondo.
local dryParams = RaycastParams.new()
dryParams.FilterType = Enum.RaycastFilterType.Include
dryParams.FilterDescendantsInstances = { workspace.Terrain }
dryParams.IgnoreWater = true
local function waterDepth(root: BasePart): number
	local from, dir = root.Position + Vector3.new(0, 8, 0), Vector3.new(0, -40, 0)
	local wet = workspace:Raycast(from, dir, waterParams)
	if not wet or wet.Material ~= Enum.Material.Water then
		return 0
	end
	local dry = workspace:Raycast(from, dir, dryParams)
	return if dry then math.max(0, wet.Position.Y - dry.Position.Y) else 0
end

-- ¿Hay un cadáver con carne al alcance de la boca?
local function nearCorpse(s: State): boolean
	local root = s.model.PrimaryPart
	if not root then
		return false
	end
	for _, c in CollectionService:GetTagged("Cadaver") do
		if c:IsA("Model") and c.PrimaryPart and (c:GetAttribute("Carne") :: number? or 0) > 0 then
			local size = c:GetExtentsSize()
			local reach = root.Size.Z * 0.8 + math.max(size.X, size.Z) * 0.5 + 2
			if ((c.PrimaryPart.Position - root.Position) * Vector3.new(1, 0, 1)).Magnitude < reach then
				return true
			end
		end
	end
	return false
end

-- El montículo de tierra (zona de excavación) donde está parada, o nil. Solo ahí se puede excavar
-- (Lucas 2026-12-03: antes E excavaba en cualquier lado).
local function digZoneOf(s: State): BasePart?
	local root = s.model.PrimaryPart
	if not root then
		return nil
	end
	for _, z in CollectionService:GetTagged("ZonaExcavacion") do
		if z:IsA("BasePart") then
			local r = z:GetAttribute("Radio") :: number? or 6
			local d = z.Position - root.Position
			if (d * Vector3.new(1, 0, 1)).Magnitude < r and math.abs(d.Y) < 12 then
				return z
			end
		end
	end
	return nil
end

-- Cartelito "E Excavar" sobre el montículo mientras está parada encima.
local digPrompt = Instance.new("BillboardGui")
digPrompt.Name = "CartelExcavar"
digPrompt.Size = UDim2.fromOffset(118, 34)
digPrompt.StudsOffsetWorldSpace = Vector3.new(0, 5, 0)
digPrompt.AlwaysOnTop = true
digPrompt.LightInfluence = 0
digPrompt.ResetOnSpawn = false
digPrompt.Enabled = false
do
	local pill = Instance.new("Frame")
	pill.Size = UDim2.fromScale(1, 1)
	pill.BackgroundColor3 = Color3.fromRGB(24, 26, 30)
	pill.BackgroundTransparency = 0.15
	pill.BorderSizePixel = 0
	pill.Parent = digPrompt
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0.5, 0)
	corner.Parent = pill
	local stroke = Instance.new("UIStroke")
	stroke.Color = Color3.fromRGB(196, 150, 96)
	stroke.Thickness = 1.5
	stroke.Parent = pill
	local key = Instance.new("TextLabel")
	key.Size = UDim2.fromOffset(24, 24)
	key.Position = UDim2.fromOffset(5, 5)
	key.BackgroundColor3 = Color3.fromRGB(236, 236, 240)
	key.Text = "E"
	key.TextColor3 = Color3.fromRGB(24, 26, 30)
	key.TextSize = 16
	key.Font = Enum.Font.GothamBlack
	key.Parent = pill
	local kc = Instance.new("UICorner")
	kc.CornerRadius = UDim.new(0, 6)
	kc.Parent = key
	local label = Instance.new("TextLabel")
	label.Size = UDim2.new(1, -38, 1, 0)
	label.Position = UDim2.fromOffset(35, 0)
	label.BackgroundTransparency = 1
	label.Text = "Excavar"
	label.TextColor3 = Color3.fromRGB(236, 236, 240)
	label.TextSize = 16
	label.Font = Enum.Font.GothamBold
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.Parent = pill
end
digPrompt.Parent = player:WaitForChild("PlayerGui")
local digCheckAt = 0

local function standUp(s: State)
	local posture = s.model:GetAttribute("Postura")
	if not posture or os.clock() < s.lockedUntil then
		return -- ya se está levantando (el servidor todavía no confirmó)
	end
	input:FireServer("Postura", nil)
	s.lockedUntil = os.clock() + (if posture == "Durmiendo" then s.stats.standUpSleep else s.stats.standUpRest)
end

UserInputService.InputBegan:Connect(function(io, processed)
	if io.KeyCode == Enum.KeyCode.H and not processed then
		setGuide(not guide.Visible)
		return
	end
	local s = state
	if not s or processed then
		return
	end
	local posture = s.model:GetAttribute("Postura")
	local busy = posture ~= nil or os.clock() < s.lockedUntil
	if io.KeyCode == Enum.KeyCode.Z then
		if posture == nil and os.clock() >= s.lockedUntil then
			input:FireServer("Postura", if s.stats.burrow then "Enterrado" else "Acostado")
		elseif posture == "Acostado" then
			input:FireServer("Postura", "Durmiendo")
		end
	elseif io.KeyCode == Enum.KeyCode.Space and posture then
		standUp(s)
	elseif busy then
		return
	elseif io.KeyCode == Enum.KeyCode.C and s.stats.crouch then
		s.crouch = not s.crouch
		input:FireServer("Agazapado", s.crouch)
	elseif io.KeyCode == Enum.KeyCode.Space and s.stats.canJump ~= false then
		-- Salto pesado: primero carga sobre las patas de atrás y recién después despega.
		-- Por estado del Humanoid: FloorMaterial sigue viendo el piso en saltos bajos (patas largas).
		local st = s.hum:GetState()
		local onGround = st ~= Enum.HumanoidStateType.Jumping and st ~= Enum.HumanoidStateType.Freefall
		-- Nadando no salta.
		if onGround and not s.jumpAt and s.stamina >= s.stats.jumpCost and not Swim.isSwimming(s.model) then
			s.stamina -= s.stats.jumpCost
			s.jumpAt = os.clock() + 0.3
			s.model:SetAttribute("SaltoEn", os.clock()) -- la animación local arranca ya
			input:FireServer("Accion", "Saltar") -- para que los demás vean la carga
		end
	elseif io.KeyCode == Enum.KeyCode.E and overWater(s) then
		-- Sobre el agua, E bebe mientras se mantenga apretada.
		s.drinking = true
		input:FireServer("Beber", true)
	elseif io.KeyCode == Enum.KeyCode.E and digZoneOf(s) then
		-- Sobre un montículo, E excava. En cualquier otro lado no (Lucas 2026-12-03).
		input:FireServer("Accion", "Excavar")
		s.lockedUntil = os.clock() + 2.5 -- quieta mientras excava
	elseif io.KeyCode == Enum.KeyCode.E and (if SpeciesStats.eatsMeat(s.stats) then nearCorpse(s) else true) then
		-- E mantenida come: las herbívoras vegetación, las carnívoras y omnívoras solo carne de un cadáver
		-- que tengan al lado (Lucas 2026-12-03). Lejos de un cadáver, E no hace nada.
		s.eating = true
		input:FireServer("Comer", true)
	elseif io.UserInputType == Enum.UserInputType.MouseButton1 and s.stats.pounce then
		-- Salto de ataque: mantener carga la barra; al soltar salta y muerde donde cae (sin agarre).
		s.charge0 = os.clock()
		input:FireServer("Carga", true)
	elseif io.UserInputType == Enum.UserInputType.MouseButton1 then
		sendLook(s, true)
		input:FireServer("Accion", s.stats.primary)
	elseif io.UserInputType == Enum.UserInputType.MouseButton2 then
		-- Se decide al soltar: clic corto = ataque (cabezazo; Grieta, mordisco), arrastrar = girar la cámara.
		s.rightDown = os.clock()
		s.rightPos = UserInputService:GetMouseLocation()
	end
end)

local CHARGE_TIME = 1.2 -- segundos para llenar la barra del salto

-- Salto de ataque: hacia donde mira la cámara, más alto y más lejos cuanto más cargado.
local function pounce(s: State, k: number)
	local root = s.model.PrimaryPart
	local cam = workspace.CurrentCamera
	if not root or not cam then
		return
	end
	local st = s.hum:GetState()
	local onGround = st ~= Enum.HumanoidStateType.Jumping and st ~= Enum.HumanoidStateType.Freefall
	local cost = s.stats.jumpCost * (0.5 + 0.5 * k)
	if not onGround or s.stamina < cost or s.model:GetAttribute("Postura") or Swim.isSwimming(s.model) then
		input:FireServer("Carga", false)
		return
	end
	s.stamina -= cost
	local flat = cam.CFrame.LookVector * Vector3.new(1, 0, 1)
	if flat.Magnitude > 0.1 then
		root.CFrame = CFrame.lookAt(root.Position, root.Position + flat.Unit)
	end
	s.hum.JumpPower = s.stats.jumpPower * math.sqrt(s.scale) * (0.55 + 0.5 * k)
	s.hum:ChangeState(Enum.HumanoidStateType.Jumping)
	s.leapDir = Vector3.new(root.CFrame.LookVector.X, 0, root.CFrame.LookVector.Z).Unit
	s.leapUntil = os.clock() + 0.75
	s.leapPush = (14 + 26 * k) * s.scale
	task.delay(0.1, function()
		s.hum.JumpPower = 0
	end)
	input:FireServer("Abalanzarse", k)
end

UserInputService.InputEnded:Connect(function(io)
	local s = state
	if s and s.drinking and io.KeyCode == Enum.KeyCode.E then
		s.drinking = false
		input:FireServer("Beber", false)
		return
	end
	if s and s.eating and io.KeyCode == Enum.KeyCode.E then
		s.eating = false
		input:FireServer("Comer", false)
		return
	end
	if s and s.charge0 and io.UserInputType == Enum.UserInputType.MouseButton1 then
		local k = math.clamp((os.clock() - s.charge0) / CHARGE_TIME, 0.1, 1)
		s.charge0 = nil
		if os.clock() < s.lockedUntil then
			input:FireServer("Carga", false)
		else
			pounce(s, k)
		end
		return
	end
	if not s or io.UserInputType ~= Enum.UserInputType.MouseButton2 or not s.rightDown then
		return
	end
	local held = os.clock() - s.rightDown
	local moved = (UserInputService:GetMouseLocation() - (s.rightPos :: Vector2)).Magnitude
	s.rightDown = nil
	local busy = s.model:GetAttribute("Postura") ~= nil or os.clock() < s.lockedUntil
	if held < 0.25 and moved < 8 and not busy then
		sendLook(s, true)
		input:FireServer("Accion", if s.stats.pounce then s.stats.primary else s.stats.secondary)
	end
end)

RunService.RenderStepped:Connect(function(dt)
	local s = state
	if not s or not s.model.Parent then
		digPrompt.Enabled = false
		return
	end
	local hum, stats = s.hum, s.stats
	local posture = s.model:GetAttribute("Postura")
	local moving = hum.MoveDirection.Magnitude > 0.1
	-- Cartel de excavar (5 veces por segundo alcanza).
	local nowc = os.clock()
	if nowc >= digCheckAt then
		digCheckAt = nowc + 0.2
		local zone = digZoneOf(s)
		digPrompt.Adornee = zone
		digPrompt.Enabled = zone ~= nil and not s.model:GetAttribute("Muerta")
	end
	-- Moverse estando acostada = levantarse.
	if posture and moving then
		standUp(s)
	end
	local locked = posture ~= nil or os.clock() < s.lockedUntil or s.drinking == true or s.eating == true
	local sprinting = not locked and moving and s.stamina > 0 and UserInputService:IsKeyDown(Enum.KeyCode.LeftShift)
	-- Correr o acostarse saca de agazapada.
	if s.crouch and (sprinting or posture) then
		s.crouch = false
		input:FireServer("Agazapado", false)
	end
	if sprinting then
		s.stamina = math.max(0, s.stamina - stats.sprintCost * dt)
	else
		local regen = stats.staminaRegen * (if posture then 2 else 1)
		s.stamina = math.min(stats.stamina, s.stamina + regen * dt)
	end
	hum.WalkSpeed = if locked
		then 0
		else (if sprinting then stats.sprint elseif s.crouch then stats.crouch or stats.walk else stats.walk)
			* SpeciesStats.speedScale(
				s.model:GetAttribute("Age") :: number? or 1,
				s.model:GetAttribute("Size") :: number?,
				s.model:GetAttribute("Species") :: string?
			)
	-- Agua: en lo hondo nada (Swim): el cuerpo sube a la superficie subiendo la HipHeight (el Humanoid sigue
	-- "parado" sobre el fondo, así no hay estados raros) y va a la velocidad de nado de la especie. En lo bajo
	-- camina por el fondo, más lento cuanto más hondo.
	local wroot = s.model.PrimaryPart
	if wroot then
		local prof = Swim.profile(s.model)
		local swimming, surface, floor = Swim.update(s.model, wroot.Position, prof)
		local base = hum:GetAttribute("HipBase") :: number? or hum.HipHeight
		local wantHip = base
		if swimming and prof and surface and floor then
			wantHip = math.max(base, surface + prof.float - wroot.Size.Y / 2 - floor)
		end
		if math.abs(wantHip - hum.HipHeight) > 0.01 then
			hum.HipHeight += (wantHip - hum.HipHeight) * (1 - math.exp(-dt * 4))
		end
		local sw = stats.swim
		if swimming and sw then
			hum.WalkSpeed = if locked
				then 0
				else (if sprinting then sw.sprint else sw.speed) * SpeciesStats.speedScale(
					s.model:GetAttribute("Age") :: number? or 1,
					s.model:GetAttribute("Size") :: number?,
					s.model:GetAttribute("Species") :: string?
				)
		elseif hum.WalkSpeed > 0 then
			local depth = waterDepth(wroot)
			if depth > 0.2 then
				hum.WalkSpeed *= math.clamp(1 - 0.6 * depth / math.max(base, 1), 0.4, 1)
			end
		end
	end
	-- Despegue del salto: arriba y hacia adelante (empuje de las traseras).
	if s.jumpAt and os.clock() >= s.jumpAt then
		s.jumpAt = nil
		hum.JumpPower = stats.jumpPower * math.sqrt(s.scale)
		-- ChangeState y no Jump = true: el script de controles de Roblox pisa Jump en cada cuadro.
		hum:ChangeState(Enum.HumanoidStateType.Jumping)
		-- Empuje hacia adelante: se mantiene durante el vuelo, porque el Humanoid frena lo horizontal
		-- (en el suelo y también en el aire si no hay tecla apretada).
		local root = s.model.PrimaryPart :: BasePart
		s.leapDir = Vector3.new(root.CFrame.LookVector.X, 0, root.CFrame.LookVector.Z).Unit
		s.leapUntil = os.clock() + 0.6
		task.delay(0.1, function()
			hum.JumpPower = 0
		end)
	end
	local leapRoot = s.model.PrimaryPart
	if s.leapUntil and leapRoot then
		local st = hum:GetState()
		local flying = st == Enum.HumanoidStateType.Jumping or st == Enum.HumanoidStateType.Freefall
		if os.clock() < s.leapUntil and (flying or os.clock() < s.leapUntil - 0.45) then
			local v = leapRoot.AssemblyLinearVelocity
			local push = s.leapPush or stats.jumpForward * s.scale
			local along = Vector3.new(v.X, 0, v.Z):Dot(s.leapDir :: Vector3)
			if along < push then
				leapRoot.AssemblyLinearVelocity = v + (s.leapDir :: Vector3) * (push - along)
			end
		else
			s.leapUntil = nil
			s.leapPush = nil
		end
	end
	-- Grieta no se maneja en el aire (Lucas 2026-12-02): el vuelo sigue la dirección del despegue y
	-- el cuerpo no gira. Durante el empuje del salto, sólo cuenta lo que va hacia adelante.
	if stats.pounce and leapRoot then
		local st = hum:GetState()
		local flying = st == Enum.HumanoidStateType.Jumping or st == Enum.HumanoidStateType.Freefall
		hum.AutoRotate = not flying
		if flying then
			local v = leapRoot.AssemblyLinearVelocity
			if s.leapUntil and s.leapDir then
				local d = s.leapDir :: Vector3
				s.airVel = d * math.max(0, Vector3.new(v.X, 0, v.Z):Dot(d))
			else
				s.airVel = s.airVel or Vector3.new(v.X, 0, v.Z)
			end
			local h = s.airVel :: Vector3
			leapRoot.AssemblyLinearVelocity = Vector3.new(h.X, v.Y, h.Z)
		else
			s.airVel = nil
		end
	end
	local lift = s.model.PrimaryPart and s.model.PrimaryPart:FindFirstChild("GravedadSalto") :: VectorForce?
	if lift then
		local st = hum:GetState()
		lift.Enabled = st == Enum.HumanoidStateType.Jumping or st == Enum.HumanoidStateType.Freefall
		lift.Force =
			Vector3.new(0, (lift.Parent :: BasePart).AssemblyMass * workspace.Gravity * (1 - stats.jumpGravity), 0)
	end
	-- La cabeza mira hacia donde mira la cámara: los demás jugadores lo ven por el servidor.
	local cam = workspace.CurrentCamera
	local root = s.model.PrimaryPart
	if cam and root and os.clock() - s.lookAt > 0.15 then
		sendLook(s)
	end

	chargeBar.Visible = s.charge0 ~= nil
	if s.charge0 then
		chargeFill.Size = UDim2.fromScale(math.clamp((os.clock() - s.charge0) / CHARGE_TIME, 0, 1), 1)
	end

	healthFill.Size = UDim2.fromScale(math.clamp(hum.Health / hum.MaxHealth, 0, 1), 1)
	staminaFill.Size = UDim2.fromScale(s.stamina / stats.stamina, 1)
	local food = s.model:GetAttribute("Hambre") :: number? or 1
	local water = s.model:GetAttribute("Sed") :: number? or 1
	foodFill.Size = UDim2.fromScale(food, 1)
	waterFill.Size = UDim2.fromScale(water, 1)
	local age = s.model:GetAttribute("Age") :: number? or 1
	growLabel.Text = if age >= 1
		then "Adulta"
		else string.format(
			"Edad %d%%  ·  creciendo x%.1f",
			math.floor(age * 100),
			s.model:GetAttribute("Crecimiento") :: number? or 1
		)
	stateLabel.Text = if posture == "Durmiendo"
		then "Durmiendo: regenera vida rápido"
		elseif posture == "Acostado" then "Descansando: regenera vida"
		elseif os.clock() < s.lockedUntil then "..."
		else ""
end)
