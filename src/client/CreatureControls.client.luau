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

local Growth = require(ReplicatedStorage.Shared.Creatures.Growth)
local Interact = require(ReplicatedStorage.Shared.Creatures.Interact)
local SpeciesStats = require(ReplicatedStorage.Shared.Creatures.SpeciesStats)
local SurvivalHUD = require(script.Parent:WaitForChild("SurvivalHUD"))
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

-- Vida, agua, comida y estamina: corazón y 3 círculos abajo a la izquierda (SurvivalHUD, Lucas 2026-12-04).
local hud = SurvivalHUD.new(gui)

-- Stats de developer (vida, velocidad y daño de cada ataque): escondidas (Lucas 2026-12-04). F2 las muestra.
local statsPanel = Instance.new("Frame")
statsPanel.Name = "Stats"
statsPanel.AnchorPoint = Vector2.new(0, 1)
statsPanel.Position = UDim2.new(0, 190, 1, -20)
statsPanel.Size = UDim2.fromOffset(240, 104)
statsPanel.BackgroundColor3 = COLORS.panel
statsPanel.BackgroundTransparency = 0.25
statsPanel.Visible = false
statsPanel.Parent = gui
corner(statsPanel, 10)
local statsText = label(statsPanel, "", 13, COLORS.text)
statsText.Position = UDim2.fromOffset(12, 8)
statsText.Size = UDim2.new(1, -24, 1, -16)
statsText.TextYAlignment = Enum.TextYAlignment.Top
statsText.RichText = true
local statsBase = ""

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

-- Guía de controles a la derecha, plegable con el botón o con H.
local GUIDE = {
	{ "WASD", "Moverse" },
	{ "Shift", "Sprint (gasta stamina)" },
	{ "Espacio", "Saltar / levantarse" },
	{ "Clic izq", "Coletazo" },
	{ "Clic der", "Cabezazo (clic corto)" },
	{ "E", "Mantener: comer / beber / excavar" },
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
	rightDown: number?, -- clic derecho: cuándo se apretó (si se arrastra, es girar la cámara)
	charge0: number?, -- salto de ataque (Grieta): cuándo empezó a cargar
	leapPush: number?, -- empuje hacia adelante del salto en curso (si no, el de la especie)
	hold: any?, -- Hold: E mantenida comiendo, bebiendo o excavando
	target: any?, -- Target: lo que tiene al alcance de la boca (cartel)
	airVel: Vector3?, -- velocidad horizontal en el aire (la del despegue más un poco de control)
	airBase: Vector3?, -- la del despegue (el control no se aleja mucho de esta)
	launchUntil: number?, -- recién despegó: sostener la velocidad del salto aunque el Humanoid siga "en el suelo"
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
		statsBase = string.format(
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
	-- Velocidad horizontal en el aire (ver "En el aire" en RenderStepped).
	local lv = Instance.new("LinearVelocity")
	lv.Name = "ControlAire"
	lv.Attachment0 = att
	lv.RelativeTo = Enum.ActuatorRelativeTo.World
	lv.VelocityConstraintMode = Enum.VelocityConstraintMode.Plane
	lv.PrimaryTangentAxis = Vector3.xAxis
	lv.SecondaryTangentAxis = Vector3.zAxis
	lv.Enabled = false
	lv.Parent = root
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

local waterParams = RaycastParams.new()
waterParams.FilterType = Enum.RaycastFilterType.Include
waterParams.FilterDescendantsInstances = { workspace.Terrain }
waterParams.IgnoreWater = false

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

-- ------------------------------------------------------------------------------------------
-- Carteles de E (Lucas 2026-12-04 y 2026-12-10): comer de un cadáver, tomar agua y excavar un montículo.
--   - El cartel aparece una vez al entrar en la zona (cuando la cabeza llega, Interact) y va sobre la cabeza de
--     la criatura: se mueve con ella y no salta de un lado a otro siguiendo el agua.
--   - Si no se aprieta E en 10 s se transparenta un poco; vuelve a verse normal al apretar E o al salir de la
--     zona y volver a entrar.
--   - Comer y beber: mientras se mantiene E sigue comiendo/tomando y la tecla E se contornea del color.
--   - Excavar: mantener E llena la barra; llena, sale el fósil.
-- Prioridad: cadáver > agua > montículo.

type Target = { kind: string, label: string, color: Color3, at: Vector3, zone: BasePart?, key: Instance? }

local KIND = {
	Comer = { label = "Comer", color = Color3.fromRGB(232, 72, 56) },
	Beber = { label = "Beber", color = Color3.fromRGB(64, 156, 245) },
	Excavar = { label = "Excavar", color = Color3.fromRGB(196, 150, 96) },
}
local IDLE_FADE = 10 -- segundos sin apretar E hasta que se transparenta
local FADED = 0.6 -- cuánto se transparenta (0 = nada, 1 = invisible)
local LEAVE_GRACE = 0.5 -- segundos fuera de la zona antes de esconderlo (no parpadea en el borde)

local prompt = Instance.new("BillboardGui")
prompt.Name = "CartelAccion"
prompt.Size = UDim2.fromOffset(136, 44)
prompt.StudsOffsetWorldSpace = Vector3.new(0, 3, 0)
prompt.AlwaysOnTop = true
prompt.LightInfluence = 0
prompt.ResetOnSpawn = false
prompt.Enabled = false
local promptStroke: UIStroke
local promptText: TextLabel
local promptBar: Frame
local promptFill: Frame
local keyStroke: UIStroke
local fadeParts: { { inst: GuiObject | UIStroke, prop: string, base: number } } = {}
do
	local pill = Instance.new("Frame")
	pill.Size = UDim2.fromScale(1, 1)
	pill.BackgroundColor3 = Color3.fromRGB(24, 26, 30)
	pill.BackgroundTransparency = 0.15
	pill.BorderSizePixel = 0
	pill.Parent = prompt
	corner(pill, 12)
	promptStroke = Instance.new("UIStroke")
	promptStroke.Thickness = 1.5
	promptStroke.Parent = pill
	local key = Instance.new("TextLabel")
	key.Size = UDim2.fromOffset(26, 26)
	key.Position = UDim2.fromOffset(9, 9)
	key.BackgroundColor3 = Color3.fromRGB(236, 236, 240)
	key.Text = "E"
	key.TextColor3 = Color3.fromRGB(24, 26, 30)
	key.TextSize = 17
	key.Font = Enum.Font.GothamBlack
	key.Parent = pill
	corner(key, 6)
	-- Contorno de la tecla mientras come o toma.
	keyStroke = Instance.new("UIStroke")
	keyStroke.Thickness = 3
	keyStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	keyStroke.Enabled = false
	keyStroke.Parent = key
	promptText = Instance.new("TextLabel")
	promptText.Size = UDim2.new(1, -48, 0, 26)
	promptText.Position = UDim2.fromOffset(44, 9)
	promptText.BackgroundTransparency = 1
	promptText.TextColor3 = Color3.fromRGB(236, 236, 240)
	promptText.TextSize = 16
	promptText.Font = Enum.Font.GothamBold
	promptText.TextXAlignment = Enum.TextXAlignment.Left
	promptText.Parent = pill
	-- Barra de excavar (se llena manteniendo E).
	promptBar = Instance.new("Frame")
	promptBar.AnchorPoint = Vector2.new(0.5, 1)
	promptBar.Position = UDim2.new(0.5, 0, 1, -4)
	promptBar.Size = UDim2.new(1, -16, 0, 4)
	promptBar.BackgroundColor3 = Color3.fromRGB(58, 62, 72)
	promptBar.BorderSizePixel = 0
	promptBar.Parent = pill
	corner(promptBar, 2)
	promptFill = Instance.new("Frame")
	promptFill.Size = UDim2.fromScale(0, 1)
	promptFill.BorderSizePixel = 0
	promptFill.Parent = promptBar
	corner(promptFill, 2)
	-- Transparencias de base de todo, para transparentar el cartel entero.
	for _, d in { pill, key, promptText, promptBar, promptFill } do
		table.insert(fadeParts, { inst = d, prop = "BackgroundTransparency", base = d.BackgroundTransparency })
		if d:IsA("TextLabel") then
			table.insert(fadeParts, { inst = d, prop = "TextTransparency", base = d.TextTransparency })
		end
	end
	for _, st in { promptStroke, keyStroke } do
		table.insert(fadeParts, { inst = st, prop = "Transparency", base = st.Transparency })
	end
end
prompt.Parent = player:WaitForChild("PlayerGui")

local promptFade = 0
local function setPromptFade(f: number)
	if math.abs(f - promptFade) < 0.005 then
		return
	end
	promptFade = f
	for _, e in fadeParts do
		(e.inst :: any)[e.prop] = e.base + (1 - e.base) * f
	end
end

local dugAt: { [BasePart]: number } = {} -- montículos ya excavados (en espera, Interact.DIG_COOLDOWN)
local targetCheckAt = 0

-- Lo que tiene al alcance de la boca. tol > 1 para seguir mostrando el cartel ya abierto (histéresis).
local function findTarget(s: State, tol: number?): Target?
	local m = s.model
	if SpeciesStats.eatsMeat(s.stats) then
		local c = Interact.corpse(m, tol)
		if c and c.PrimaryPart then
			local k = KIND.Comer
			local cf = c:GetBoundingBox()
			return { kind = "Comer", label = k.label, color = k.color, at = cf.Position, key = c }
		end
	end
	local w = Interact.water(m, tol)
	if w then
		local k = KIND.Beber
		return { kind = "Beber", label = k.label, color = k.color, at = w, key = workspace.Terrain }
	end
	local z = Interact.digZone(m, tol)
	if z and os.clock() - (dugAt[z] or -math.huge) >= Interact.DIG_COOLDOWN then
		local k = KIND.Excavar
		return { kind = "Excavar", label = k.label, color = k.color, at = z.Position, zone = z, key = z }
	end
	return nil
end

ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Fosil").OnClientEvent:Connect(function(_, zone: BasePart?)
	if zone then
		dugAt[zone] = os.clock()
	end
end)

-- Mientras se mantiene E.
type Hold = { kind: string, t0: number, target: Target?, done: boolean, confirmed: boolean }
-- Cartel abierto: a qué zona corresponde, desde cuándo (para transparentarlo) y cuándo se salió.
type Shown = { target: Target, since: number, outAt: number? }
local shown: Shown? = nil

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
	elseif io.KeyCode == Enum.KeyCode.F2 and not processed then
		statsPanel.Visible = not statsPanel.Visible -- stats de developer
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
	elseif io.KeyCode == Enum.KeyCode.E then
		-- Mantener E: come del cadáver, toma agua o excava el montículo que tenga delante (findTarget). Las
		-- herbívoras sin nada delante pastan donde estén. Carnívoras sin cadáver: E no hace nada.
		local t = if shown then shown.target else findTarget(s)
		local kind = if t then t.kind elseif not SpeciesStats.eatsMeat(s.stats) then "Comer" else nil
		if shown then
			shown.since = os.clock() -- apretar E lo vuelve a mostrar normal
		end
		if kind then
			s.hold = { kind = kind, t0 = os.clock(), target = t, done = false, confirmed = false }
			input:FireServer(kind, true)
		end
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
-- Control en el aire (Lucas 2026-12-04: limitado): cuánto se puede desviar de la velocidad del despegue.
local AIR_CONTROL = 0.25 -- fracción de la velocidad del despegue
local AIR_CONTROL_MIN = 3 -- studs/s (saltando quieta igual puede acomodarse un poco)
local AIR_ACCEL = 10 -- studs/s² con la tecla apretada

-- Velocidad horizontal del vuelo: hacia adelante al menos `push` (si ya venía más rápido, la que traía).
local function launch(s: State, root: BasePart, push: number)
	local dir = Vector3.new(root.CFrame.LookVector.X, 0, root.CFrame.LookVector.Z).Unit
	local v = root.AssemblyLinearVelocity * Vector3.new(1, 0, 1)
	local along = v:Dot(dir)
	local side = v - dir * along
	s.airVel = side * 0.5 + dir * math.max(along, push)
	s.airBase = s.airVel
	-- El estado del Humanoid pasa a Jumping recién en el próximo paso de física: hasta que despegue, la velocidad
	-- del salto se sostiene igual (Lucas 2026-12-10: sin esto saltaba en el lugar).
	s.launchUntil = os.clock() + 0.25
end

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
	s.leapPush = (14 + 26 * k) * s.scale
	launch(s, root, s.leapPush :: number)
	task.delay(0.1, function()
		s.hum.JumpPower = 0
	end)
	input:FireServer("Abalanzarse", k)
end

UserInputService.InputEnded:Connect(function(io)
	local s = state
	if s and s.hold and io.KeyCode == Enum.KeyCode.E then
		input:FireServer(s.hold.kind, false)
		s.hold = nil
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
		prompt.Enabled = false
		shown = nil
		return
	end
	local hum, stats = s.hum, s.stats
	local posture = s.model:GetAttribute("Postura")
	local moving = hum.MoveDirection.Magnitude > 0.1
	-- Cartel de lo que tiene delante (5 veces por segundo alcanza) y E mantenida.
	local nowc = os.clock()
	local hold = s.hold
	if nowc >= targetCheckAt then
		targetCheckAt = nowc + 0.2
		local cur = shown
		-- Ya abierto: se sigue mostrando con un margen (tol 1.3) para no parpadear en el borde.
		local t = findTarget(s, if cur then 1.3 else 1)
		if cur and t and t.kind == cur.target.kind and t.key == cur.target.key then
			cur.target.at = t.at
			cur.outAt = nil
		elseif cur and not t and not cur.outAt then
			cur.outAt = nowc
		elseif t and (not cur or cur.outAt or t.kind ~= cur.target.kind or t.key ~= cur.target.key) then
			-- Zona nueva (o volvió a entrar): cartel nuevo, normal.
			shown = { target = t, since = nowc }
		end
		if shown and shown.outAt and nowc - shown.outAt > LEAVE_GRACE then
			shown = nil
		end
		-- Se terminó el cadáver o se fue del agua mientras comía/tomaba: corta.
		if hold and hold.target and not hold.done and not (shown and shown.target.kind == hold.kind) then
			input:FireServer(hold.kind, false)
			s.hold, hold = nil, nil
		end
	end
	local action = s.model:GetAttribute("Accion")
	if hold then
		if action == hold.kind then
			hold.confirmed = true
		elseif not hold.done and (hold.confirmed or nowc - hold.t0 > 1) then
			-- El servidor la terminó (fósil, cadáver acabado) o no la aceptó.
			hold.done = true
		end
		if hold.kind == "Excavar" and nowc - hold.t0 >= Interact.DIG_SECONDS and not hold.done then
			hold.done = true
			if hold.target and hold.target.zone then
				dugAt[hold.target.zone] = nowc
				shown = nil -- ya salió el fósil
			end
		end
	end
	local view: Target? = if shown then shown.target else nil
	if hold and not hold.target and hold.kind == "Comer" and not hold.done then
		-- Herbívora pastando donde está: cartel mientras come.
		local k = KIND.Comer
		view = { kind = "Comer", label = k.label, color = k.color, at = s.model:GetPivot().Position }
	end
	local head = s.model:FindFirstChild("Head") :: BasePart?
	prompt.Enabled = view ~= nil and head ~= nil and not s.model:GetAttribute("Muerta") and posture == nil
	if view and head then
		prompt.Adornee = head
		promptStroke.Color = view.color
		local active = hold ~= nil and not hold.done and hold.kind == view.kind
		local digging = view.kind == "Excavar"
		promptBar.Visible = digging
		if digging then
			promptFill.BackgroundColor3 = view.color
			promptFill.Size = UDim2.fromScale(
				if active and hold then math.clamp((nowc - hold.t0) / Interact.DIG_SECONDS, 0, 1) else 0,
				1
			)
		end
		-- Comiendo o tomando: la tecla E se contornea y late suave.
		keyStroke.Enabled = active and not digging
		keyStroke.Color = view.color
		keyStroke.Thickness = 2.5 + 0.8 * math.sin(nowc * 6)
		promptText.Text = if active and view.kind == "Comer"
			then "Comiendo"
			elseif active and view.kind == "Beber" then "Tomando"
			elseif active then "Excavando"
			else view.label
		local idle = if shown and not active then nowc - shown.since else 0
		setPromptFade(if idle > IDLE_FADE then math.min(FADED, (idle - IDLE_FADE) * 1.5) else 0)
		if active and shown then
			shown.since = nowc
		end
	end
	-- Mientras come, toma o excava, la criatura (y su cabeza) giran hacia lo que tiene delante.
	local aimAt: Vector3? = if hold and not hold.done and hold.target then hold.target.at else nil
	local aroot = s.model.PrimaryPart
	if aimAt and aroot then
		local d = (aimAt - aroot.Position) * Vector3.new(1, 0, 1)
		if d.Magnitude > 0.3 then
			local want = CFrame.lookAt(aroot.Position, aroot.Position + d)
			aroot.CFrame = aroot.CFrame:Lerp(want, 1 - math.exp(-dt * 8))
		end
	end
	-- Moverse estando acostada = levantarse.
	if posture and moving then
		standUp(s)
	end
	local locked = posture ~= nil or os.clock() < s.lockedUntil or (s.hold ~= nil and not s.hold.done)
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
		local root = s.model.PrimaryPart :: BasePart
		launch(s, root, stats.jumpForward * s.scale)
		task.delay(0.1, function()
			hum.JumpPower = 0
		end)
	end
	-- En el aire (Lucas 2026-12-04: "se mueve para cualquier lado"): la velocidad horizontal es la del
	-- despegue y las teclas solo la corrigen un poco (AIR_CONTROL). La impone un LinearVelocity en el plano
	-- horizontal: el Humanoid ya no la puede torcer en el paso de física. El cuerpo no gira en el aire.
	-- El salto de ataque de Grieta no se maneja nada (Lucas 2026-12-02).
	local leapRoot = s.model.PrimaryPart
	local airLV = leapRoot and leapRoot:FindFirstChild("ControlAire") :: LinearVelocity?
	if leapRoot and airLV then
		local st = hum:GetState()
		local launching = s.launchUntil ~= nil and os.clock() < s.launchUntil and s.airVel ~= nil
		local flying = st == Enum.HumanoidStateType.Jumping or st == Enum.HumanoidStateType.Freefall or launching
		if flying and not launching then
			s.launchUntil = nil
		end
		if flying and not Swim.isSwimming(s.model) then
			local v = leapRoot.AssemblyLinearVelocity
			if not s.airVel then
				-- Cayó de un borde (sin saltar): sigue con la velocidad que traía.
				s.airVel = Vector3.new(v.X, 0, v.Z)
				s.airBase = s.airVel
			end
			local base = s.airBase :: Vector3
			local maxDev = if s.leapPush then 0 else math.max(AIR_CONTROL_MIN, base.Magnitude * AIR_CONTROL)
			if maxDev > 0 then
				local nv = (s.airVel :: Vector3) + hum.MoveDirection * AIR_ACCEL * s.scale * dt
				local dev = nv - base
				if dev.Magnitude > maxDev then
					nv = base + dev.Unit * maxDev
				end
				s.airVel = nv
			end
			local h = s.airVel :: Vector3
			airLV.PlaneVelocity = Vector2.new(h.X, h.Z)
			airLV.MaxForce = leapRoot.AssemblyMass * 600
			airLV.Enabled = true
			leapRoot.AssemblyAngularVelocity = Vector3.zero
		else
			airLV.Enabled = false
			s.airVel, s.airBase, s.leapPush, s.launchUntil = nil, nil, nil, nil
		end
		hum.AutoRotate = not flying and not aimAt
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

	hud:update(
		dt,
		hum.Health / math.max(hum.MaxHealth, 1),
		s.model:GetAttribute("Sed") :: number? or 1,
		s.model:GetAttribute("Hambre") :: number? or 1,
		s.stamina / stats.stamina
	)
	if statsPanel.Visible then
		local age = s.model:GetAttribute("Age") :: number? or 1
		statsText.Text = statsBase
			.. string.format(
				"\nEdad %d%%  ·  creciendo x%.1f",
				math.floor(age * 100),
				s.model:GetAttribute("Crecimiento") :: number? or 1
			)
	end
end)
