--!strict
-- Olfato (Q): el mundo se pone casi negro y en blanco y negro, y las criaturas y cadáveres cercanos se ven como siluetas blancas, incluso detrás
-- de paredes. La silueta se apaga con la distancia y con lo que la tape (pasto, plantas, árboles,
-- paredes, terreno): así una criatura puede camuflarse (pedido de Lucas 2026-12-02). Agazapada se
-- huele menos todavía. Todo es local de este cliente. Viñeta: tools/gen_olfato.py.
-- Cadáver = Humanoid con vida 0 o modelo con la etiqueta "Cadaver".

local CollectionService = game:GetService("CollectionService")
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local TEX_VINETA = "rbxassetid://135662882268216"
local RANGE = 150 -- studs: más lejos no se huele
local MAX_MARKS = 30 -- Roblox dibuja como mucho 31 Highlights a la vez
local FADE = 0.45 -- segundos para entrar / salir
-- Oscuridad: con la exposición (no con el brillo de la corrección de color) el mundo se oscurece pero
-- los Highlight, que no reciben luz, siguen blancos. El ciclo día/noche no toca la exposición.
local EXPOSURE = -1.8 -- Lucas 2026-12-02: con -2.6 quedaba demasiado oscuro
-- Cuánto deja pasar cada cosa que tapa: el terreno casi nada, una pieza opaca (tronco, pared, mata)
-- poco, y una pieza medio transparente (pasto, hojas) más.
local THROUGH_TERRAIN = 0.12
local THROUGH_PART = 0.25
local MAX_LAYERS = 4

local player = Players.LocalPlayer

local gui = Instance.new("ScreenGui")
gui.Name = "Olfato"
gui.IgnoreGuiInset = true
gui.ResetOnSpawn = false
gui.DisplayOrder = -1 -- el HUD queda arriba
gui.Enabled = false
gui.Parent = player:WaitForChild("PlayerGui")

local function fullImage(image: string, z: number): ImageLabel
	local i = Instance.new("ImageLabel")
	i.BackgroundTransparency = 1
	i.Image = image
	i.AnchorPoint = Vector2.new(0.5, 0.5)
	i.Position = UDim2.fromScale(0.5, 0.5)
	i.Size = UDim2.fromScale(1, 1)
	i.ZIndex = z
	i.Parent = gui
	return i
end

-- Sin líneas ni manchas de luz en pantalla (Lucas 2026-12-02: ruido que no representaba nada): solo
-- oscuridad y las siluetas.
local vineta = fullImage(TEX_VINETA, 2)
vineta.ImageColor3 = Color3.new(0, 0, 0)
vineta.Size = UDim2.fromScale(1, 1)

local cc = Instance.new("ColorCorrectionEffect")
cc.Name = "Olfato"
cc.Enabled = false
cc.Parent = Lighting

-- Marcas: una por modelo olido (Highlight para la silueta, que se ve a través de paredes).
type Mark = {
	highlight: Highlight,
	phase: number,
	vis: number, -- 0..1 cuánto se ve (tapado), suavizado
	visTarget: number,
}
local marks: { [Model]: Mark } = {}

local function newMark(model: Model): Mark?
	local root = model.PrimaryPart or model:FindFirstChildWhichIsA("BasePart")
	if not root then
		return nil
	end
	local h = Instance.new("Highlight")
	h.FillColor = Color3.new(1, 1, 1)
	h.OutlineTransparency = 1 -- sin contorno: sólo la figura blanca
	h.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
	h.Adornee = model
	h.Parent = gui
	return { highlight = h, phase = math.random() * 6, vis = 1, visTarget = 1 }
end

local function dropMark(model: Model)
	local m = marks[model]
	if m then
		m.highlight:Destroy()
		marks[model] = nil
	end
end

local function isCorpse(model: Model): boolean
	local hum = model:FindFirstChildOfClass("Humanoid")
	return CollectionService:HasTag(model, "Cadaver") or (hum ~= nil and hum.Health <= 0)
end

-- Las más cercanas primero, hasta MAX_MARKS.
local function scan(origin: Vector3)
	local found: { { model: Model, dist: number } } = {}
	local seen: { [Model]: boolean } = {}
	local function consider(inst: Instance?)
		if not inst or not inst:IsA("Model") or seen[inst] or inst == player.Character then
			return
		end
		seen[inst] = true
		if not inst:IsDescendantOf(workspace) then
			return
		end
		local d = (inst:GetPivot().Position - origin).Magnitude
		if d < RANGE then
			table.insert(found, { model = inst, dist = d })
		end
	end
	for _, inst in CollectionService:GetTagged("Creature") do
		consider(inst)
	end
	for _, inst in CollectionService:GetTagged("Cadaver") do
		consider(inst)
	end
	for _, p in Players:GetPlayers() do
		consider(p.Character)
	end
	table.sort(found, function(a, b)
		return a.dist < b.dist
	end)
	local keep: { [Model]: number } = {}
	for i = 1, math.min(#found, MAX_MARKS) do
		keep[found[i].model] = found[i].dist
	end
	for model in marks do
		if not keep[model] then
			dropMark(model)
		end
	end
	for model in keep do
		if not marks[model] then
			marks[model] = newMark(model)
		end
	end
	return keep
end

-- Cuánto llega a verse un punto desde la cámara: se multiplica lo que deja pasar cada cosa que lo tapa.
-- Otras criaturas y el agua no tapan.
local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.IgnoreWater = true

local function creatureOf(inst: Instance): Model?
	local m = inst:FindFirstAncestorOfClass("Model")
	while m do
		if CollectionService:HasTag(m, "Creature") or Players:GetPlayerFromCharacter(m) then
			return m
		end
		m = m:FindFirstAncestorOfClass("Model")
	end
	return nil
end

local function seeThrough(from: Vector3, to: Vector3, ignore: { Instance }): number
	rayParams.FilterDescendantsInstances = ignore
	local vis = 1
	local origin = from
	for _ = 1, MAX_LAYERS + 3 do
		local dir = to - origin
		if dir.Magnitude < 0.1 then
			break
		end
		local hit = workspace:Raycast(origin, dir, rayParams)
		if not hit then
			break
		end
		local inst = hit.Instance
		if inst:IsA("Terrain") then
			vis *= THROUGH_TERRAIN
		elseif creatureOf(inst) then
			vis *= 1 -- otra criatura en el medio: no tapa el olor
		else
			local part = inst :: BasePart
			vis *= THROUGH_PART + (1 - THROUGH_PART) * math.clamp(part.Transparency, 0, 1)
		end
		if vis < 0.02 then
			return 0
		end
		-- Sigue un poco más allá de lo que tocó (terreno: salta un bloque para no chocar siempre lo mismo).
		local step = if inst:IsA("Terrain") then 2 else 0.05
		origin = hit.Position + dir.Unit * step
		local ig = table.clone(ignore)
		if not inst:IsA("Terrain") then
			table.insert(ig, inst)
		end
		rayParams.FilterDescendantsInstances = ig
		ignore = ig
	end
	return vis
end

-- Visibilidad de una criatura: promedio de tres rayos (centro, lomo y un costado).
local function visibilityOf(model: Model, eye: Vector3): number
	local cf, size = model:GetBoundingBox()
	local ignore: { Instance } = { model }
	local me = player.Character
	if me then
		table.insert(ignore, me)
	end
	local side = cf.RightVector * size.X * 0.3
	local top = Vector3.new(0, size.Y * 0.35, 0)
	local v = seeThrough(eye, cf.Position, ignore)
		+ seeThrough(eye, cf.Position + top, ignore)
		+ seeThrough(eye, cf.Position - side, ignore)
	v /= 3
	-- Agazapada (Grieta al acecho): el olor casi no se despega del suelo.
	if model:GetAttribute("Agazapado") then
		v *= 0.45
	end
	return v
end

local active = false
local k = 0 -- 0 apagado, 1 encendido (se interpola con FADE)
local dists: { [Model]: number } = {}
local nextScan = 0

local baseExposure = Lighting.ExposureCompensation

local function setActive(on: boolean)
	if on and not active and not gui.Enabled then
		baseExposure = Lighting.ExposureCompensation
	end
	active = on
	if on then
		gui.Enabled = true
		cc.Enabled = true
		nextScan = 0
	end
end

RunService.RenderStepped:Connect(function(dt)
	if not gui.Enabled then
		return
	end
	k = math.clamp(k + (if active then dt else -dt) / FADE, 0, 1)
	local e = k * k * (3 - 2 * k)
	local now = os.clock()
	local cam = workspace.CurrentCamera
	if active and now >= nextScan and cam then
		nextScan = now + 0.2
		local ch = player.Character
		dists = scan(if ch then ch:GetPivot().Position else cam.CFrame.Position)
		local eye = cam.CFrame.Position
		for model, m in marks do
			m.visTarget = visibilityOf(model, eye)
		end
	end

	-- El mundo (terreno, plantas, piedras) queda como un blanco muy leve y lavado (Lucas 2026-12-02): sin color,
	-- con poco contraste y un poco de brillo encima de la oscuridad; las criaturas, blancas y fuertes.
	cc.Saturation = -e
	cc.Brightness = 0.1 * e
	cc.Contrast = -0.35 * e
	cc.TintColor = Color3.new(1, 1, 1):Lerp(Color3.fromRGB(225, 228, 236), e)
	Lighting.ExposureCompensation = baseExposure + EXPOSURE * e
	vineta.ImageTransparency = 1 - 0.75 * e
	for model, m in marks do
		local d = dists[model] or RANGE
		-- Se apaga de a poco con la distancia (a un cuarto del alcance ya empieza a bajar).
		local near = 1 - math.clamp((d - RANGE * 0.25) / (RANGE * 0.75), 0, 1)
		near *= near
		m.vis += (m.visTarget - m.vis) * (1 - math.exp(-dt * 6))
		local w = (if isCorpse(model) then 0.55 else 1) * near * m.vis * e
		local pulse = 0.85 + 0.15 * math.sin(now * 2.2 + m.phase)
		-- Figuras blancas lisas, sin contorno (Lucas 2026-12-02): más tenues lejos o tapadas.
		m.highlight.FillTransparency = 1 - 0.9 * w * pulse
		m.highlight.OutlineTransparency = 1
		m.highlight:SetAttribute("Visible", math.floor(m.vis * 100) / 100) -- para pruebas
	end

	if not active and k == 0 then
		gui.Enabled = false
		cc.Enabled = false
		Lighting.ExposureCompensation = baseExposure
		for model in marks do
			dropMark(model)
		end
	end
end)

UserInputService.InputBegan:Connect(function(io, processed)
	if processed or io.KeyCode ~= Enum.KeyCode.Q then
		return
	end
	-- Solo de criatura (los humanos no huelen así).
	local ch = player.Character
	if ch and ch:GetAttribute("Jugador") then
		setActive(not active)
	end
end)

player.CharacterAdded:Connect(function()
	setActive(false)
end)
