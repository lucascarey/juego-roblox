--!strict
-- Rearma el cuerpo de una criatura viva a otra edad (crecimiento): construye la criatura a la edad nueva
-- (sin ponerla en el mundo) y copia tamaños, texturas y articulaciones al modelo vivo. El modelo no se
-- reemplaza (no se pierde la cámara, la vida ni la posición). Lo usan el crecimiento del jugador
-- (Growth.server) y el de las criaturas IA (CreatureAI).
--   - Jugador (con Humanoid): la Root está subida a la altura del cuerpo (como en PlayAsCreature), así que
--     las articulaciones que salen de la Root se corren y se ajustan la caja y la HipHeight.
--   - IA (Root anclada en el suelo): se copian tal cual, la Root también.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local CreatureBuilder = require(ReplicatedStorage.Shared.Creatures.CreatureBuilder)
local Species = require(ReplicatedStorage.Shared.Creatures.Species)

local CreatureBody = {}

function CreatureBody.regrow(model: Model, age: number): boolean
	local speciesName = model:GetAttribute("Species") :: string
	local def = (Species :: any)[speciesName]
	local root = model.PrimaryPart
	if not def or not root then
		return false
	end
	local hum = model:FindFirstChildOfClass("Humanoid")
	local size = model:GetAttribute("Size") :: number? or 1
	local fresh = CreatureBuilder.build(
		def,
		CFrame.identity,
		{ age = age, size = size, skin = model:GetAttribute("Skin") :: number? }
	)
	local froot = fresh.PrimaryPart :: BasePart
	local frear = fresh:FindFirstChild("Rear") :: BasePart?
	local fchest = fresh:FindFirstChild("Chest") :: BasePart?
	if not frear or not fchest then
		fresh:Destroy()
		return false
	end
	-- Jugador: la Root sube a la altura del cuerpo (el suelo de la construida está en y = 0).
	local dh = if hum then frear.Position.Y - froot.Position.Y else 0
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
	if hum then
		local boxY = frear.Size.Y * 0.6
		root.Size = Vector3.new(frear.Size.X * 0.85, boxY, (frear.Size.Z + fchest.Size.Z) * 0.85)
		hum.HipHeight = frear.Position.Y - boxY / 2
		hum:SetAttribute("HipBase", hum.HipHeight) -- en el agua el cliente la sube (Swim)
	else
		root.Size = froot.Size
	end
	model:SetAttribute("AlturaCuerpo", fresh:GetAttribute("AlturaCuerpo"))
	model:SetAttribute("AltoCuerpo", fresh:GetAttribute("AltoCuerpo"))
	fresh:Destroy()
	model:SetAttribute("Age", age)
	-- Avisa a los clientes: rearman el animador con las medidas nuevas.
	model:SetAttribute("Crecio", (model:GetAttribute("Crecio") :: number? or 0) + 1)
	return true
end

return CreatureBody
