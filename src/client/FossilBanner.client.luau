--!strict
-- Cartel arriba cuando se desentierra un fósil: una tira fina y alargada pegada al borde de arriba, con la
-- imagen del ítem chica a la izquierda, el nombre y el tipo en una línea y la descripción corta abajo
-- (Lucas 2026-12-03: más chico y alargado, pegado arriba; antes era un recuadro grande de 560x140).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Fossils = require(ReplicatedStorage.Shared.World.Fossils)
local found = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Fosil") :: RemoteEvent

local PANEL = Color3.fromRGB(24, 26, 30)
local TEXT = Color3.fromRGB(236, 236, 240)
local DIM = Color3.fromRGB(180, 184, 192)
local KIND_COLORS = {
	Mejora = Color3.fromRGB(236, 196, 72),
	Color = Color3.fromRGB(120, 190, 110),
	Skin = Color3.fromRGB(170, 140, 220),
}

local gui = Instance.new("ScreenGui")
gui.Name = "BannerFosil"
gui.ResetOnSpawn = false
gui.DisplayOrder = 10
gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")

local banner = Instance.new("Frame")
banner.AnchorPoint = Vector2.new(0.5, 0)
banner.Position = UDim2.new(0.5, 0, 0, -80)
banner.Size = UDim2.fromOffset(620, 52)
banner.BackgroundColor3 = PANEL
banner.BackgroundTransparency = 0.1
banner.Visible = false
banner.Parent = gui
local c = Instance.new("UICorner")
c.CornerRadius = UDim.new(0, 8)
c.Parent = banner
local stroke = Instance.new("UIStroke")
stroke.Thickness = 1.5
stroke.Parent = banner

local frame = Instance.new("Frame")
frame.Position = UDim2.fromOffset(6, 6)
frame.Size = UDim2.fromOffset(40, 40)
frame.BackgroundColor3 = Color3.fromRGB(46, 40, 34)
frame.Parent = banner
local fc = Instance.new("UICorner")
fc.CornerRadius = UDim.new(0, 6)
fc.Parent = frame
local image = Instance.new("ImageLabel")
image.BackgroundTransparency = 1
image.Size = UDim2.fromScale(1, 1)
image.ScaleType = Enum.ScaleType.Fit
image.ResampleMode = Enum.ResamplerMode.Pixelated
image.Parent = frame

-- Sin ícono subido: un hueso de bloques (dos "nudos" y la caña).
local bone = Instance.new("Frame")
bone.BackgroundTransparency = 1
bone.Size = UDim2.fromScale(1, 1)
bone.Rotation = -35
bone.Parent = frame
local BONE = Color3.fromRGB(226, 214, 186)
for _, r in
	{
		{ 0.2, 0.42, 0.6, 0.16 },
		{ 0.1, 0.3, 0.18, 0.18 },
		{ 0.1, 0.52, 0.18, 0.18 },
		{ 0.72, 0.3, 0.18, 0.18 },
		{ 0.72, 0.52, 0.18, 0.18 },
	}
do
	local b = Instance.new("Frame")
	b.Position = UDim2.fromScale(r[1], r[2])
	b.Size = UDim2.fromScale(r[3], r[4])
	b.BackgroundColor3 = BONE
	b.BorderSizePixel = 0
	b.Parent = bone
end

local function text(size: number, font: Enum.Font, color: Color3, x: number, y: number, w: number, h: number): TextLabel
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.Position = UDim2.fromOffset(x, y)
	l.Size = if w > 0 then UDim2.fromOffset(w, h) else UDim2.new(1, -x - 10, 0, h)
	l.Font = font
	l.TextSize = size
	l.TextColor3 = color
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.TextYAlignment = Enum.TextYAlignment.Top
	l.TextTruncate = Enum.TextTruncate.AtEnd
	l.Parent = banner
	return l
end
-- Línea 1: nombre y, a la derecha, el tipo; línea 2: descripción.
local nameLabel = text(18, Enum.Font.GothamBold, TEXT, 56, 7, 0, 20)
local kindLabel = text(11, Enum.Font.GothamBold, KIND_COLORS.Mejora, 56, 10, 0, 14)
kindLabel.TextXAlignment = Enum.TextXAlignment.Right
local descLabel = text(13, Enum.Font.GothamMedium, DIM, 56, 29, 0, 16)

local showing = 0
found.OnClientEvent:Connect(function(id: string)
	local f = Fossils.get(id)
	if not f then
		return
	end
	showing += 1
	local mine = showing
	local color = KIND_COLORS[f.kind] or TEXT
	kindLabel.Text = "FÓSIL  ·  " .. string.upper(f.kind)
	kindLabel.TextColor3 = color
	stroke.Color = color
	nameLabel.Text = f.name
	descLabel.Text = f.description
	image.Image = f.image or ""
	bone.Visible = f.image == nil
	banner.Visible = true
	banner.Position = UDim2.new(0.5, 0, 0, -80)
	TweenService:Create(banner, TweenInfo.new(0.4, Enum.EasingStyle.Back), { Position = UDim2.new(0.5, 0, 0, 4) })
		:Play()
	task.delay(4.5, function()
		if showing ~= mine then
			return
		end
		local out = TweenService:Create(
			banner,
			TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
			{ Position = UDim2.new(0.5, 0, 0, -80) }
		)
		out:Play()
		out.Completed:Wait()
		if showing == mine then
			banner.Visible = false
		end
	end)
end)
