--!strict
-- Jugar como criatura (zona de pruebas): los carteles del corral convierten al jugador en la etapa
-- elegida. El personaje pasa a ser el modelo de la criatura con un Humanoid (física y controles de
-- Roblox) y la Root como HumanoidRootPart. También recibe las acciones/posturas del cliente y
-- regenera vida solo descansando.

local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local CreatureBuilder = require(ReplicatedStorage.Shared.Creatures.CreatureBuilder)
local Species = require(ReplicatedStorage.Shared.Creatures.Species)
local Interact = require(ReplicatedStorage.Shared.Creatures.Interact)
local SpeciesStats = require(ReplicatedStorage.Shared.Creatures.SpeciesStats)
local CreatureCombat = require(script.Parent.CreatureCombat)
local Pounce = require(script.Parent.Pounce)
local Ragdoll = require(script.Parent.Ragdoll)
local Excavation = require(script.Parent.Parent.World.Excavation)

local remotes = ReplicatedStorage:FindFirstChild("Remotes") or Instance.new("Folder")
remotes.Name = "Remotes"
remotes.Parent = ReplicatedStorage
local input = Instance.new("RemoteEvent")
input.Name = "CriaturaInput"
input.Parent = remotes

local ACTIONS = { Saltar = 0.35 } -- las de ataque las maneja CreatureCombat
local busyUntil: { [Player]: number } = {}

local function becomeCreature(player: Player, speciesName: string, age: number, spawnAt: CFrame)
	local def = (Species :: any)[speciesName]
	local stats = SpeciesStats.get(speciesName)
	if not def or not stats then
		return
	end
	-- Apoyar en el suelo real: si aparece adentro del terreno, se cae a través de él.
	local hit = workspace:Raycast(spawnAt.Position + Vector3.new(0, 30, 0), Vector3.new(0, -80, 0))
	if hit then
		spawnAt = spawnAt.Rotation + Vector3.new(spawnAt.X, hit.Position.Y + 0.1, spawnAt.Z)
	end
	local model = CreatureBuilder.build(def, spawnAt, { age = age, size = SpeciesStats.randomSize(speciesName) })
	model.Name = player.Name
	local root = model.PrimaryPart :: BasePart
	local rear = model:FindFirstChild("Rear") :: BasePart
	local chest = model:FindFirstChild("Chest") :: BasePart
	-- La Root pasa a ser la caja de colisión del cuerpo (como en los personajes de Roblox: las patas
	-- son solo visuales y HipHeight es su largo). Se sube la Root a la altura del cuerpo y se
	-- compensan las articulaciones que cuelgan de ella para que nada se mueva.
	local bodyY = rear.Position.Y - spawnAt.Position.Y
	local dh = rear.Position.Y - root.Position.Y
	for _, m in root:GetChildren() do
		if m:IsA("Motor6D") then
			m.C0 = CFrame.new(0, -dh, 0) * m.C0
		end
	end
	root.CFrame += Vector3.new(0, dh, 0)
	local boxY = rear.Size.Y * 0.6
	root.Name = "HumanoidRootPart"
	root.Size = Vector3.new(rear.Size.X * 0.85, boxY, (rear.Size.Z + chest.Size.Z) * 0.85)
	root.Anchored = false
	root.CanCollide = true
	root.Massless = false

	local hum = Instance.new("Humanoid")
	hum.RequiresNeck = false
	hum.BreakJointsOnDeath = false
	hum.HipHeight = bodyY - boxY / 2
	hum:SetAttribute("HipBase", hum.HipHeight) -- en el agua el cliente la sube (Swim)
	local scale = SpeciesStats.ageScale(age)
	hum.WalkSpeed = stats.walk * scale
	hum.UseJumpPower = true
	hum.JumpPower = stats.jumpPower * math.sqrt(scale)
	hum.MaxHealth = stats.maxHealth * scale
	hum.Health = hum.MaxHealth
	hum.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	hum.Parent = model
	-- Al morir cae floja (ragdoll) hasta que reaparece.
	hum.Died:Connect(function()
		Pounce.cancel(model)
		Ragdoll.apply(model)
	end)
	model:SetAttribute("Jugador", player.UserId)
	-- Nace con la panza y el agua a medias: tiene que comer y tomar para crecer rápido (Growth.server).
	model:SetAttribute("Hambre", 0.6)
	model:SetAttribute("Sed", 0.6)
	model:SetAttribute("EdadCuerpo", age)

	local old = player.Character
	player.Character = model
	model.Parent = workspace
	if old then
		old:Destroy()
	end
end

ProximityPromptService.PromptTriggered:Connect(function(prompt: ProximityPrompt, player: Player)
	local pad = prompt.Parent
	if not pad or not pad:IsA("BasePart") then
		return
	end
	if pad:GetAttribute("Humano") then
		player:LoadCharacter()
		return
	end
	local speciesName = pad:GetAttribute("Especie") :: string?
	local age = pad:GetAttribute("Edad") :: number?
	local spawnAt = pad:GetAttribute("Aparece") :: CFrame?
	if speciesName and age and spawnAt then
		becomeCreature(player, speciesName, age, spawnAt)
	end
end)

local function myCreature(player: Player): Model?
	local ch = player.Character
	if ch and ch:GetAttribute("Species") and ch:GetAttribute("Jugador") == player.UserId then
		return ch
	end
	return nil
end

input.OnServerEvent:Connect(function(player: Player, kind: unknown, value: unknown)
	local model = myCreature(player)
	if not model then
		if kind == "Humano" then
			player:LoadCharacter()
		end
		return
	end
	if kind == "Humano" then
		player:LoadCharacter()
	elseif kind == "Mirar" and typeof(value) == "Vector2" then
		-- Hacia dónde mira la cabeza (para que los demás jugadores lo vean), dentro de lo posible.
		model:SetAttribute("Mirar", Vector2.new(math.clamp(value.X, -1.3, 1.3), math.clamp(value.Y, -0.6, 0.5)))
	elseif kind == "Carga" and typeof(value) == "boolean" then
		-- Cargando el salto de ataque: la cola se mece (los demás lo ven).
		local stats = SpeciesStats.get(model:GetAttribute("Species") :: string? or "")
		model:SetAttribute("Cargando", if value and stats and stats.pounce then true else nil)
	elseif kind == "Abalanzarse" and typeof(value) == "number" then
		local stats = SpeciesStats.get(model:GetAttribute("Species") :: string? or "")
		if stats and stats.pounce and not model:GetAttribute("Postura") and os.clock() >= (busyUntil[player] or 0) then
			Pounce.start(model, player.Name, value)
			busyUntil[player] = os.clock() + 1
		end
	elseif (kind == "Beber" or kind == "Comer") and typeof(value) == "boolean" then
		-- Mantener E come o bebe de a un cartel (Growth.server suma y corta cuando se llena). Lleno, hay que
		-- soltar E (EsperaSoltar) antes de volver a empezar (Lucas 2026-12-04).
		--   Beber: con las patas casi en el agua (Interact.water).
		--   Comer: herbívoras pastan en cualquier lado; carnívoras y omnívoras solo de un cadáver al alcance.
		if not value then
			model:SetAttribute("EsperaSoltar", nil)
			if model:GetAttribute("Accion") == kind then
				model:SetAttribute("Accion", nil)
			end
			return
		end
		local stats = SpeciesStats.get(model:GetAttribute("Species") :: string? or "")
		local can = stats ~= nil
			and (
				if kind == "Beber"
					then Interact.water(model, 1.6) ~= nil
					else not SpeciesStats.eatsMeat(stats) or Interact.corpse(model, 1.6) ~= nil
			)
		if
			can
			and not model:GetAttribute("EsperaSoltar")
			and not model:GetAttribute("Postura")
			and os.clock() >= (busyUntil[player] or 0)
		then
			model:SetAttribute("Accion", kind)
			model:SetAttribute("AccionId", (model:GetAttribute("AccionId") :: number? or 0) + 1)
		end
	elseif kind == "Excavar" and typeof(value) == "boolean" then
		-- Mantener E frente a un montículo excava; al llenarse el cartel sale un fósil (Excavation). Soltar corta.
		if not value then
			if model:GetAttribute("Accion") == "Excavar" then
				model:SetAttribute("AccionId", (model:GetAttribute("AccionId") :: number? or 0) + 1)
				model:SetAttribute("Accion", nil)
				busyUntil[player] = 0
			end
			return
		end
		if model:GetAttribute("Postura") or os.clock() < (busyUntil[player] or 0) then
			return
		end
		local zone = Interact.digZone(model, 1.5)
		if not zone then
			return
		end
		model:SetAttribute("Accion", "Excavar")
		model:SetAttribute("AccionId", (model:GetAttribute("AccionId") :: number? or 0) + 1)
		if not Excavation.start(player, model, zone) then
			model:SetAttribute("Accion", nil)
			return
		end
		busyUntil[player] = os.clock() + Interact.DIG_SECONDS
	elseif kind == "Agazapado" and typeof(value) == "boolean" then
		-- Solo las especies que pueden (stats.crouch); queda como atributo para la animación y para la
		-- visión nocturna futura.
		local stats = SpeciesStats.get(model:GetAttribute("Species") :: string? or "")
		model:SetAttribute("Agazapado", if value and stats and stats.crouch then true else nil)
	elseif kind == "Postura" then
		-- Solo valores conocidos; dormir solo desde acostada.
		local current = model:GetAttribute("Postura")
		if value == nil then
			model:SetAttribute("Postura", nil)
		elseif value == "Acostado" and current == nil then
			model:SetAttribute("Postura", "Acostado")
			model:SetAttribute("Accion", nil)
		elseif value == "Durmiendo" and current == "Acostado" then
			model:SetAttribute("Postura", "Durmiendo")
		elseif value == "Enterrado" and current == nil then
			-- Solo las especies que se entierran (su único descanso).
			local stats = SpeciesStats.get(model:GetAttribute("Species") :: string? or "")
			if stats and stats.burrow then
				model:SetAttribute("Postura", "Enterrado")
				model:SetAttribute("Accion", nil)
			end
		end
	elseif kind == "Accion" and type(value) == "string" then
		if model:GetAttribute("Postura") or os.clock() < (busyUntil[player] or 0) then
			return
		end
		-- Excavar va aparte (kind "Excavar": mantener E frente a un montículo).
		if value == "Excavar" then
			return
		end
		local dur = CreatureCombat.attack(model, value, player.Name) or ACTIONS[value]
		if not dur then
			return
		end
		if ACTIONS[value] then
			model:SetAttribute("Accion", value)
			model:SetAttribute("AccionId", (model:GetAttribute("AccionId") :: number? or 0) + 1)
			local id = model:GetAttribute("AccionId")
			task.delay(dur, function()
				if model:GetAttribute("AccionId") == id then
					model:SetAttribute("Accion", nil)
				end
			end)
		end
		busyUntil[player] = os.clock() + dur
	end
end)

Players.PlayerRemoving:Connect(function(p)
	busyUntil[p] = nil
end)

-- La vida solo se recupera descansando (más rápido durmiendo).
RunService.Heartbeat:Connect(function(dt)
	for _, p in Players:GetPlayers() do
		local model = myCreature(p)
		local hum = model and model:FindFirstChildOfClass("Humanoid")
		if model and hum and hum.Health > 0 then
			local stats = SpeciesStats.get(model:GetAttribute("Species") :: string)
			local posture = model:GetAttribute("Postura")
			-- Con hambre o sed total no se recupera (si no, echarse tapaba el daño de no comer).
			local starving = (model:GetAttribute("Hambre") :: number? or 1) <= 0
				or (model:GetAttribute("Sed") :: number? or 1) <= 0
			if stats and posture and not starving then
				local rate = if posture == "Durmiendo" then stats.regenSleep else stats.regenRest
				hum.Health = math.min(hum.MaxHealth, hum.Health + rate * dt)
			end
		end
	end
end)
