--!strict
-- Zonas de excavación (montículos de cubitos de tierra, ZooBuilder.digZone): parado encima, E excava
-- (la misma animación de siempre) y al terminar sale un fósil. El cliente muestra el banner grande.
-- Cada zona le da un fósil a cada jugador cada COOLDOWN segundos (si no, se farmea apretando E).

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Fossils = require(ReplicatedStorage.Shared.World.Fossils)

local Excavation = {}

local COOLDOWN = 45
local DIG_TIME = 2.5 -- igual que la acción Excavar

local remotes = ReplicatedStorage:FindFirstChild("Remotes") or Instance.new("Folder")
remotes.Name = "Remotes"
remotes.Parent = ReplicatedStorage
local found = Instance.new("RemoteEvent")
found.Name = "Fosil"
found.Parent = remotes

local rng = Random.new()
local lastDig: { [Player]: { [BasePart]: number } } = {}

-- La zona donde está parado (o nil).
function Excavation.zoneAt(pos: Vector3): BasePart?
	for _, z in CollectionService:GetTagged("ZonaExcavacion") do
		if z:IsA("BasePart") then
			local r = z:GetAttribute("Radio") :: number? or 6
			local d = (pos - z.Position) * Vector3.new(1, 0, 1)
			if d.Magnitude < r and math.abs(pos.Y - z.Position.Y) < 12 then
				return z
			end
		end
	end
	return nil
end

-- Llamar cuando un jugador empieza a excavar. Si está en una zona, al terminar le da un fósil.
function Excavation.onDig(player: Player, model: Model)
	local root = model.PrimaryPart
	if not root then
		return
	end
	local zone = Excavation.zoneAt(root.Position)
	if not zone then
		return
	end
	local mine = lastDig[player] or {}
	lastDig[player] = mine
	if os.clock() - (mine[zone] or -math.huge) < COOLDOWN then
		return
	end
	mine[zone] = os.clock()
	local id = model:GetAttribute("AccionId")
	task.delay(DIG_TIME, function()
		-- Si se movió o hizo otra cosa a mitad de camino, no sale nada (y puede volver a intentar).
		if model:GetAttribute("AccionId") ~= id or not model.Parent then
			mine[zone] = nil
			return
		end
		local fossil = Fossils.pick(rng)
		found:FireClient(player, fossil.id)
	end)
end

game:GetService("Players").PlayerRemoving:Connect(function(p)
	lastDig[p] = nil
end)

return Excavation
