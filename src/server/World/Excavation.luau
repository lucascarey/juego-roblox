--!strict
-- Zonas de excavación (montículos de cubitos de tierra, ZooBuilder.digZone): con la cabeza frente al
-- montículo, mantener E excava y llena el cartel (Interact.DIG_SECONDS); lleno, sale un fósil. Soltar antes
-- corta (no sale nada). El cliente muestra el banner grande.
-- Cada zona le da un fósil a cada jugador cada DIG_COOLDOWN segundos (si no, se farmea apretando E).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Fossils = require(ReplicatedStorage.Shared.World.Fossils)
local Interact = require(ReplicatedStorage.Shared.Creatures.Interact)

local Excavation = {}

local COOLDOWN = Interact.DIG_COOLDOWN
local DIG_TIME = Interact.DIG_SECONDS

local remotes = ReplicatedStorage:FindFirstChild("Remotes") or Instance.new("Folder")
remotes.Name = "Remotes"
remotes.Parent = ReplicatedStorage
local found = Instance.new("RemoteEvent")
found.Name = "Fosil"
found.Parent = remotes

local rng = Random.new()
local lastDig: { [Player]: { [BasePart]: number } } = {}

-- ¿Puede excavar esta zona ahora (no la excavó hace poco)?
function Excavation.ready(player: Player, zone: BasePart): boolean
	local mine = lastDig[player]
	return not mine or os.clock() - (mine[zone] or -math.huge) >= COOLDOWN
end

-- Empieza a excavar la zona (ya validada). Si sigue excavando DIG_TIME segundos (AccionId igual), sale un
-- fósil y termina la acción. Devuelve false si la zona está en espera.
function Excavation.start(player: Player, model: Model, zone: BasePart): boolean
	if not Excavation.ready(player, zone) then
		return false
	end
	local id = model:GetAttribute("AccionId")
	task.delay(DIG_TIME, function()
		-- Si soltó E o hizo otra cosa a mitad de camino, no sale nada (y puede volver a intentar).
		if model:GetAttribute("AccionId") ~= id or not model.Parent then
			return
		end
		model:SetAttribute("Accion", nil)
		local mine = lastDig[player] or {}
		lastDig[player] = mine
		mine[zone] = os.clock()
		local fossil = Fossils.pick(rng)
		found:FireClient(player, fossil.id, zone)
	end)
	return true
end

game:GetService("Players").PlayerRemoving:Connect(function(p)
	lastDig[p] = nil
end)

return Excavation
