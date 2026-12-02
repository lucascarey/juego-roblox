--!strict
-- Botón de día / noche (arriba al centro) y tecla N. El servidor cambia la luz para todos.

local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local toggle = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("DiaNoche") :: RemoteEvent

local gui = Instance.new("ScreenGui")
gui.Name = "DiaNoche"
gui.ResetOnSpawn = false
gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")

local btn = Instance.new("TextButton")
btn.AnchorPoint = Vector2.new(0.5, 0)
btn.Position = UDim2.new(0.5, 0, 0, 12)
btn.Size = UDim2.fromOffset(150, 30)
btn.BackgroundColor3 = Color3.fromRGB(24, 26, 30)
btn.BackgroundTransparency = 0.2
btn.Font = Enum.Font.GothamMedium
btn.TextSize = 13
btn.TextColor3 = Color3.fromRGB(236, 236, 240)
btn.Parent = gui
local corner = Instance.new("UICorner")
corner.CornerRadius = UDim.new(0, 8)
corner.Parent = btn

local function refresh()
	btn.Text = if Lighting:GetAttribute("Noche") then "Hacer de día (N)" else "Hacer de noche (N)"
end
refresh()
Lighting:GetAttributeChangedSignal("Noche"):Connect(refresh)

btn.Activated:Connect(function()
	toggle:FireServer()
end)
UserInputService.InputBegan:Connect(function(io, processed)
	if not processed and io.KeyCode == Enum.KeyCode.N then
		toggle:FireServer()
	end
end)
