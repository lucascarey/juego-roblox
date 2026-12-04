--!strict
-- Hambre, sed y crecimiento de la criatura de cada jugador (Lucas 2026-12-02).
--   - Hambre y sed (atributos Hambre y Sed, 0..1) bajan con el tiempo, más rápido corriendo.
--     Comer (E sobre el pasto, herbívoras; mordiscos que pegan, carnívoras) y beber las suben.
--   - La edad (atributo Age) sube siempre; la velocidad sale de Growth.rate(comida): con hambre casi no
--     crece, bien comida crece cada vez más rápido. El agua no hace crecer, solo hace falta para vivir.
--   - Cada Growth.STEP de edad el cuerpo se rearma en el lugar: se construye la criatura a la edad nueva
--     (sin ponerla en el mundo) y se copian los tamaños, texturas y articulaciones al personaje vivo.
--     El personaje no se reemplaza: no se pierde la cámara, la vida ni la posición.
--   - Workspace.CrecimientoX (atributo opcional) acelera el crecimiento para probar (no el hambre ni la sed).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local CreatureBody = require(script.Parent.CreatureBody)
local CreatureCombat = require(script.Parent.CreatureCombat)
local Growth = require(ReplicatedStorage.Shared.Creatures.Growth)
local Interact = require(ReplicatedStorage.Shared.Creatures.Interact)
local SpeciesStats = require(ReplicatedStorage.Shared.Creatures.SpeciesStats)

local function myCreature(player: Player): Model?
	local ch = player.Character
	if ch and ch:GetAttribute("Species") and ch:GetAttribute("Jugador") == player.UserId then
		return ch
	end
	return nil
end

-- Rearma el cuerpo a la edad nueva (CreatureBody) y ajusta la vida máxima manteniendo el porcentaje.
local function regrow(model: Model, age: number)
	local stats = SpeciesStats.get(model:GetAttribute("Species") :: string)
	local hum = model:FindFirstChildOfClass("Humanoid")
	if not stats or not hum or not CreatureBody.regrow(model, age) then
		return
	end
	local frac = hum.Health / math.max(hum.MaxHealth, 1)
	hum.MaxHealth = stats.maxHealth * SpeciesStats.ageScale(age)
	hum.Health = hum.MaxHealth * frac
end

local lastPos: { [Model]: Vector3 } = setmetatable({}, { __mode = "k" }) :: any
local biteTime: { [Model]: number } = setmetatable({}, { __mode = "k" }) :: any -- segundos del cartel actual
local biteId: { [Model]: number } = setmetatable({}, { __mode = "k" }) :: any

-- Rendimiento: 4 veces por segundo y no cada cuadro. Cada atributo que cambia (Hambre, Sed, Crecimiento,
-- Age) viaja a todos los clientes: a 60 por segundo eran cientos de mensajes por jugador.
local TICK = 0.25
local acc = 0

RunService.Heartbeat:Connect(function(frameDt)
	acc += frameDt
	if acc < TICK then
		return
	end
	local dt = acc
	acc = 0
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
		-- Descansando o durmiendo gasta menos (Lucas 2026-12-04).
		local spend = (if speed > stats.walk * k * 1.3 then 2 else 1)
			* Growth.spendFactor(model:GetAttribute("Postura") :: string?)
		food -= dt * spend / (Growth.HUNGER_MINUTES * 60)
		water -= dt * spend / (Growth.THIRST_MINUTES * 60)
		-- Comer y beber van de a un cartel por vez (Lucas 2026-12-04): se mantiene E, el cartel se llena en
		-- BITE_SECONDS y ahí para; hay que soltar E (EsperaSoltar) y volver a mantenerla.
		local action = model:GetAttribute("Accion")
		if action == "Comer" or action == "Beber" then
			-- Cada vez que vuelve a apretar E es un cartel nuevo (AccionId cambia).
			local id = model:GetAttribute("AccionId") :: number? or 0
			if biteId[model] ~= id then
				biteId[model], biteTime[model] = id, 0
			end
			local t0 = biteTime[model] or 0
			local t1 = math.min(Growth.BITE_SECONDS, t0 + dt)
			local share = (t1 - t0) / Growth.BITE_SECONDS
			biteTime[model] = t1
			local ok = true
			if action == "Comer" and SpeciesStats.eatsMeat(stats) then
				-- Carnívoras y omnívoras comen de un cadáver: le sacan carne (cada unidad llena el doble de la barra).
				local corpse = Interact.corpse(model, 1.6)
				if corpse then
					food += CreatureCombat.eatCorpse(corpse, share * Growth.MEAT_PER_BITE / 2) * 2
				else
					ok = false
				end
			elseif action == "Comer" then
				food += share * Growth.GRAZE_PER_BITE
			elseif Interact.water(model, 1.6) then
				water += share * Growth.DRINK_PER_SIP
			else
				ok = false
			end
			if not ok or t1 >= Growth.BITE_SECONDS then
				model:SetAttribute("Accion", nil)
				model:SetAttribute("EsperaSoltar", true)
			end
		else
			biteTime[model] = nil
		end
		food, water = math.clamp(food, 0, 1), math.clamp(water, 0, 1)
		-- Sin comida o sin agua la vida baja despacio (Lucas 2026-12-04): ~5 min por cada barra vacía, las dos
		-- juntas ~2.5 min. Igual que los NPC (CreatureAI).
		local empty = (if food <= 0 then 1 else 0) + (if water <= 0 then 1 else 0)
		if empty > 0 then
			hum.Health = math.max(0, hum.Health - hum.MaxHealth / 300 * empty * dt)
		end
		model:SetAttribute("Hambre", food)
		model:SetAttribute("Sed", water)
		model:SetAttribute("Crecimiento", Growth.rate(food)) -- para el HUD

		local age = model:GetAttribute("Age") :: number? or 1
		if age < 1 then
			local nextAge = math.min(1, age + Growth.perSecond(food) * dt * x)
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
