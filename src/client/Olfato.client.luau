--!strict
-- Olfato (Q): el mundo se pone casi negro y en blanco y negro, aparecen contornos blancos irregulares
-- (rastros de olor) y las criaturas y cadáveres cercanos se ven como siluetas blancas, incluso detrás
-- de paredes. La silueta se apaga con la distancia y con lo que la tape (pasto, plantas, árboles,
-- paredes, terreno): así una criatura puede camuflarse (pedido de Lucas 2026-12-02). Agazapada se
-- huele menos todavía. Todo es local de este cliente. Texturas: tools/gen_olfato.py.
-- Cadáver = Humanoid con vida 0 o modelo con la etiqueta "Cadaver".

local CollectionService = game:GetService("CollectionService")
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local TEX_VINETA = "rbxassetid://135662882268216"
local TEX_MANCHA = "rbxassetid://104568057208744"
local TEX_LINEAS = "rbxassetid://134395659122122"
local RANGE = 150 -- studs: más lejos no se huele
local MAX_MARKS = 30 -- Roblox dibuja como mucho 31 Highlights a la vez
local FADE = 0.45 -- segundos para entrar / salir
-- Oscuridad: con la exposición (no con el brillo de la corrección de color) el mundo se oscurece pero
-- los Highlight, que no reciben luz, siguen blancos. El ciclo día/noche no toca la exposición.
local EXPOSURE = -2.6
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

-- Dos capas de líneas que se deslizan en sentidos distintos: así no se ve el patrón repetido.
local lines = {
	{ img = fullImage(TEX_LINEAS, 1), base = 0.35, speed = Vector2.new(9, 4), tile = 620 },
	{ img = fullImage(TEX_LINEAS, 1), base = 0.6, speed = Vector2.new(-6, 7), tile = 900 },
}
for _, l in lines do
	l.img.ScaleType = Enum.ScaleType.Tile
	l.img.TileSize = UDim2.fromOffset(l.tile, l.tile)
	l.img.Size = UDim2.new(1, l.tile * 2, 1, l.tile * 2)
end
local vineta = fullImage(TEX_VINETA, 2)
vineta.ImageColor3 = Color3.new(0, 0, 0)
vineta.Size = UDim2.fromScale(1, 1)

local cc = Instance.new("ColorCorrectionEffect")
cc.Name = "Olfato"
cc.Enabled = false
cc.Parent = Lighting

-- Marcas: una por modelo olido (Highlight para la silueta, que se ve a través de paredes,
-- + partículas de mancha difusa que laten encima del cuerpo).
type Mark = {
	highlight: Highlight,
	att: Attachment,
	blob: ParticleEmitter,
	size: number,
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
	h.OutlineColor = Color3.new(1, 1, 1)
	h.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
	h.Adornee = model
	h.Parent = gui
	local _, size = model:GetBoundingBox()
	local s = math.max(size.X, size.Y, size.Z) * 1.3
	local att = Instance.new("Attachment")
	att.Name = "OlfatoMancha"
	att.WorldPosition = model:GetBoundingBox().Position
	att.Parent = root
	local p = Instance.new("ParticleEmitter")
	p.Texture = TEX_MANCHA
	p.LightEmission = 1
	p.LightInfluence = 0
	p.Brightness = 3
	p.ZOffset = s * 0.5 -- por delante del cuerpo
	p.Rate = 8
	p.Lifetime = NumberRange.new(1.2, 1.8)
	p.Speed = NumberRange.new(0.2, 0.6)
	p.SpreadAngle = Vector2.new(180, 180)
	p.Rotation = NumberRange.new(0, 360)
	p.RotSpeed = NumberRange.new(-15, 15)
	p.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, s * 1.0),
		NumberSequenceKeypoint.new(1, s * 1.6),
	})
	p.LockedToPart = true
	p.Parent = att
	return { highlight = h, att = att, blob = p, size = s, phase = math.random() * 6, vis = 1, visTarget = 1 }
end

local function dropMark(model: Model)
	local m = marks[model]
	if m then
		m.highlight:Destroy()
		m.att:Destroy()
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

	cc.Saturation = -e
	cc.Brightness = 0
	cc.Contrast = 0.2 * e
	cc.TintColor = Color3.new(1, 1, 1):Lerp(Color3.fromRGB(205, 210, 225), e)
	Lighting.ExposureCompensation = baseExposure + EXPOSURE * e
	vineta.ImageTransparency = 1 - e
	for _, l in lines do
		local off = (l.speed * now) // 1
		l.img.Position = UDim2.new(0.5, -(off.X % l.tile), 0.5, -(off.Y % l.tile))
		-- Titilan un poco, como olor que va y viene.
		l.img.ImageTransparency = 1 - (1 - l.base) * e * (0.8 + 0.2 * math.sin(now * 1.7 + l.tile))
	end
	for model, m in marks do
		local d = dists[model] or RANGE
		-- Se apaga de a poco con la distancia (a un cuarto del alcance ya empieza a bajar).
		local near = 1 - math.clamp((d - RANGE * 0.25) / (RANGE * 0.75), 0, 1)
		near *= near
		m.vis += (m.visTarget - m.vis) * (1 - math.exp(-dt * 6))
		local w = (if isCorpse(model) then 0.55 else 1) * near * m.vis * e
		local pulse = 0.85 + 0.15 * math.sin(now * 2.2 + m.phase)
		m.highlight.FillTransparency = 1 - 0.8 * w * pulse
		m.highlight.OutlineTransparency = 1 - w
		m.highlight:SetAttribute("Visible", math.floor(m.vis * 100) / 100) -- para pruebas
		m.blob.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.35, 1 - 0.8 * w),
			NumberSequenceKeypoint.new(1, 1),
		})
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
