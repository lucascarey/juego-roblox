--!strict
-- Botón de día / noche (zona de pruebas, pedido de Lucas 2026-12-02): cualquier jugador cambia la hora
-- para todos. La luz pasa suave en ~3 s. El ciclo real de 20 minutos de la biblia viene después.

local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local remotes = ReplicatedStorage:FindFirstChild("Remotes") or Instance.new("Folder")
remotes.Name = "Remotes"
remotes.Parent = ReplicatedStorage
local toggle = Instance.new("RemoteEvent")
toggle.Name = "DiaNoche"
toggle.Parent = remotes

-- Lo de día es lo que trae default.project.json; de noche baja el ambiente pero se sigue viendo el
-- terreno (luz de luna fría, sin nada que brille).
local DAY = {
	ClockTime = Lighting.ClockTime,
	Brightness = Lighting.Brightness,
	Ambient = Lighting.Ambient,
	OutdoorAmbient = Lighting.OutdoorAmbient,
}
local NIGHT = {
	ClockTime = 0.5,
	Brightness = 1.2,
	Ambient = Color3.new(0.1, 0.12, 0.18),
	OutdoorAmbient = Color3.new(0.2, 0.24, 0.34),
}

local night = false
local lastToggle = 0
toggle.OnServerEvent:Connect(function()
	if os.clock() - lastToggle < 1 then
		return -- sin spam
	end
	lastToggle = os.clock()
	night = not night
	local goal = if night then NIGHT else DAY
	TweenService:Create(Lighting, TweenInfo.new(3, Enum.EasingStyle.Sine), goal :: any):Play()
	Lighting:SetAttribute("Noche", night)
end)
