--!strict
-- Hambre, sed y crecimiento de la criatura de cada jugador (Lucas 2026-12-02).
--   - Hambre y sed (atributos Hambre y Sed, 0..1) bajan con el tiempo, más rápido corriendo.
--     Comer (E sobre el pasto, herbívoras; mordiscos que pegan, carnívoras) y beber las suben.
--   - La edad (atributo Age) sube siempre; la velocidad sale de Growth.rate(hambre, sed): con hambre y
--     sed casi no crece, bien comida y tomada crece cada vez más rápido.
--   - Cada Growth.STEP de edad el cuerpo se rearma en el lugar: se construye la criatura a la edad nueva
--     (sin ponerla en el mundo) y se copian los tamaños, texturas y articulaciones al personaje vivo.
--     El personaje no se reemplaza: no se pierde la cámara, la vida ni la posición.
--   - Workspace.CrecimientoX (atributo opcional) acelera el crecimiento para probar (no el hambre ni la sed).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local CreatureBuilder = require(ReplicatedStorage.Shared.Creatures.CreatureBuilder)
local Growth = require(ReplicatedStorage.Shared.Creatures.Growth)
local Species = require(ReplicatedStorage.Shared.Creatures.Species)
local SpeciesStats = require(ReplicatedStorage.Shared.Creatures.SpeciesStats)

local function myCreature(player: Player): Model?
	local ch = player.Character
	if ch and ch:GetAttribute("Species") and ch:GetAttribute("Jugador") == player.UserId then
		return ch
	end
	return nil
end

-- Copia tamaños, texturas y articulaciones de la criatura construida a la edad nueva.
local function regrow(model: Model, age: number)
	local speciesName = model:GetAttribute("Species") :: string
	local def = (Species :: any)[speciesName]
	local stats = SpeciesStats.get(speciesName)
	local root = model.PrimaryPart
	local hum = model:FindFirstChildOfClass("Humanoid")
	if not def or not stats or not root or not hum then
		return
	end
	local size = model:GetAttribute("Size") :: number? or 1
	local fresh = CreatureBuilder.build(def, CFrame.identity, { age = age, size = size })
	local froot = fresh.PrimaryPart :: BasePart
	local frear = fresh:FindFirstChild("Rear") :: BasePart
	local fchest = fresh:FindFirstChild("Chest") :: BasePart
	-- Igual que al convertirse (PlayAsCreature): la Root sube a la altura del cuerpo.
	local bodyY = frear.Position.Y -- el suelo de la construida está en y = 0
	local dh = frear.Position.Y - froot.Position.Y
	for _, fp in fresh:GetChildren() do
		if fp:IsA("BasePart") and fp ~= froot then
			local part = model:FindFirstChild(fp.Name) :: BasePart?
			if part then
				part.Size = fp.Size
				for _, t in part:GetChildren() do
					if t:IsA("Texture") then
						t:Destroy()
					end
				end
				for _, t in fp:GetChildren() do
					if t:IsA("Texture") then
						t:Clone().Parent = part
					end
				end
			end
		end
	end
	for _, fm in fresh:GetDescendants() do
		if fm:IsA("Motor6D") then
			local parent = fm.Parent :: Instance
			local liveParent = if parent == froot then root else model:FindFirstChild(parent.Name)
			local motor = liveParent and liveParent:FindFirstChild(fm.Name) :: Motor6D?
			if motor and motor:IsA("Motor6D") then
				motor.C0 = if parent == froot then CFrame.new(0, -dh, 0) * fm.C0 else fm.C0
				motor.C1 = fm.C1
			end
		end
	end
	local boxY = frear.Size.Y * 0.6
	root.Size = Vector3.new(frear.Size.X * 0.85, boxY, (frear.Size.Z + fchest.Size.Z) * 0.85)
	hum.HipHeight = bodyY - boxY / 2
	fresh:Destroy()

	-- Vida máxima por edad, manteniendo el porcentaje.
	local frac = hum.Health / math.max(hum.MaxHealth, 1)
	hum.MaxHealth = stats.maxHealth * SpeciesStats.ageScale(age)
	hum.Health = hum.MaxHealth * frac
	-- Avisa a los clientes: rearman el animador con las medidas nuevas.
	model:SetAttribute("Crecio", (model:GetAttribute("Crecio") :: number? or 0) + 1)
end

local lastPos: { [Model]: Vector3 } = setmetatable({}, { __mode = "k" }) :: any

RunService.Heartbeat:Connect(function(dt)
	local x = workspace:GetAttribute("CrecimientoX") :: number? or 1
	for _, p in Players:GetPlayers() do
		local model = myCreature(p)
		local hum = model and model:FindFirstChildOfClass("Humanoid")
		local root = model and model.PrimaryPart
		if not model or not hum or not root or hum.Health <= 0 then
			continue
		end
		local stats = SpeciesStats.get(model:GetAttribute("Species") :: string)
		if not stats then
			continue
		end
		local food = model:GetAttribute("Hambre") :: number? or 0.8
		local water = model:GetAttribute("Sed") :: number? or 0.8
		-- Corriendo gasta el doble.
		local prev = lastPos[model]
		lastPos[model] = root.Position
		local moved = if prev then ((root.Position - prev) * Vector3.new(1, 0, 1)).Magnitude else 0
		local speed = moved / math.max(dt, 1e-3)
		local k = SpeciesStats.speedScale(
			model:GetAttribute("Age") :: number? or 1,
			model:GetAttribute("Size") :: number?,
			model:GetAttribute("Species") :: string?
		)
		local spend = if speed > stats.walk * k * 1.3 then 2 else 1
		food -= dt * spend / (Growth.HUNGER_MINUTES * 60)
		water -= dt * spend / (Growth.THIRST_MINUTES * 60)
		local action = model:GetAttribute("Accion")
		if action == "Comer" then
			food += dt / Growth.EAT_SECONDS
		elseif action == "Beber" then
			water += dt / Growth.DRINK_SECONDS
		end
		food, water = math.clamp(food, 0, 1), math.clamp(water, 0, 1)
		model:SetAttribute("Hambre", food)
		model:SetAttribute("Sed", water)
		model:SetAttribute("Crecimiento", Growth.rate(food, water)) -- para el HUD

		local age = model:GetAttribute("Age") :: number? or 1
		if age < 1 then
			local nextAge = math.min(1, age + Growth.perSecond(food, water) * dt * x)
			model:SetAttribute("Age", nextAge)
			-- El cuerpo se rearma cada STEP de edad (y al llegar a adulta).
			local built = model:GetAttribute("EdadCuerpo") :: number?
			if not built then
				built = age
				model:SetAttribute("EdadCuerpo", age)
			end
			if nextAge - built >= Growth.STEP or (nextAge >= 1 and built < 1) then
				model:SetAttribute("EdadCuerpo", nextAge)
				regrow(model, nextAge)
			end
		end
	end
end)
