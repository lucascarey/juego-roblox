--!strict
-- Qué tiene la criatura al alcance de la boca (Lucas 2026-12-04): un cadáver para comer, agua para tomar o un
-- montículo para excavar. Lo usan el cliente (carteles) y el servidor (valida). Todo se mide desde la cabeza,
-- un poco adelante del hocico, y no desde donde pisa: el montículo se excava estando delante de él.
-- tol (>= 1) agranda los radios: el servidor es más tolerante que el cartel (latencia).

local CollectionService = game:GetService("CollectionService")

local Interact = {}

Interact.DIG_SECONDS = 3 -- manteniendo E hasta que se llena el cartel de excavar
Interact.DIG_COOLDOWN = 45 -- cada montículo da un fósil por jugador cada tanto

local FLAT = Vector3.new(1, 0, 1)

local function flatLook(model: Model): Vector3?
	local root = model.PrimaryPart
	if not root then
		return nil
	end
	local f = root.CFrame.LookVector * FLAT
	return if f.Magnitude > 0.01 then f.Unit else nil
end

-- Punto un poco adelante del hocico, en el mundo.
function Interact.probe(model: Model): Vector3?
	local head = model:FindFirstChild("Head") :: BasePart?
	local f = flatLook(model)
	if not head or not f then
		return nil
	end
	return head.Position + f * (head.Size.Z * 0.5 + 0.6)
end

-- Montículo de tierra (ZonaExcavacion) delante de la cabeza, o nil.
function Interact.digZone(model: Model, tol: number?): BasePart?
	local p = Interact.probe(model)
	if not p then
		return nil
	end
	local k = tol or 1
	local best, bestD = nil, math.huge
	for _, z in CollectionService:GetTagged("ZonaExcavacion") do
		if z:IsA("BasePart") then
			local r = (z:GetAttribute("Radio") :: number? or 6) * 0.75 * k
			local d = ((p - z.Position) * FLAT).Magnitude
			if d < r and d < bestD and math.abs(p.Y - z.Position.Y) < 12 then
				best, bestD = z, d
			end
		end
	end
	return best
end

-- Cadáver con carne al alcance del hocico (el más cercano), o nil.
function Interact.corpse(model: Model, tol: number?): Model?
	local p = Interact.probe(model)
	local head = model:FindFirstChild("Head") :: BasePart?
	if not p or not head then
		return nil
	end
	local reach = (1.2 + head.Size.Z * 0.6) * (tol or 1)
	local best, bestD = nil, reach
	for _, c in CollectionService:GetTagged("Cadaver") do
		if c:IsA("Model") and c.PrimaryPart and (c:GetAttribute("Carne") :: number? or 0) > 0 then
			-- Distancia del hocico a la caja del cadáver (tirado, el cuerpo queda en cualquier pose).
			local cf, size = c:GetBoundingBox()
			local lp = cf:PointToObjectSpace(p)
			local h = size / 2
			local q = Vector3.new(math.clamp(lp.X, -h.X, h.X), math.clamp(lp.Y, -h.Y, h.Y), math.clamp(lp.Z, -h.Z, h.Z))
			-- La cabeza baja a comer: lo vertical cuenta poco (hasta 4 studs de alto no importa).
			local w = cf:VectorToWorldSpace(lp - q)
			local d = Vector3.new(w.X, 0, w.Z).Magnitude + math.max(0, math.abs(w.Y) - 4)
			if d < bestD then
				best, bestD = c, d
			end
		end
	end
	return best
end

local waterParams = RaycastParams.new()
waterParams.FilterType = Enum.RaycastFilterType.Include
waterParams.IgnoreWater = false

-- Agua al alcance: las patas de adelante casi adentro del agua (Lucas 2026-12-04: antes tomaba desde lejos).
-- Se mira justo delante de las patas de adelante; tiene que haber agua y la superficie cerca de los pies.
-- Devuelve el punto de la superficie del agua donde bebe, o nil.
function Interact.water(model: Model, tol: number?): Vector3?
	local chest = (model:FindFirstChild("Chest") or model.PrimaryPart) :: BasePart?
	local root = model.PrimaryPart
	local f = flatLook(model)
	if not chest or not root or not f then
		return nil
	end
	waterParams.FilterDescendantsInstances = { workspace.Terrain }
	local k = tol or 1
	-- Altura de los pies: la Root del jugador flota HipHeight sobre el suelo.
	local hum = model:FindFirstChildOfClass("Humanoid")
	local feetY = if hum then root.Position.Y - root.Size.Y / 2 - hum.HipHeight else root.Position.Y - root.Size.Y
	-- Desde el pie de más adelante (las piezas "Foot..."); sin pies, desde el frente del pecho.
	local from, bestD = chest.Position + f * chest.Size.Z * 0.5, -math.huge
	for _, part in model:GetChildren() do
		if part:IsA("BasePart") and string.sub(part.Name, 1, 4) == "Foot" then
			local d = (part.Position - root.Position):Dot(f)
			if d > bestD then
				from, bestD = part.Position + f * part.Size.Z * 0.5, d
			end
		end
	end
	for _, ahead in { 0, 0.5 * k, 1 * k } do
		local at = from + f * ahead
		local top = math.max(chest.Position.Y, feetY) + 8
		local hit = workspace:Raycast(Vector3.new(at.X, top, at.Z), Vector3.new(0, feetY - 4 - top, 0), waterParams)
		-- Metida en el agua también vale; parada en la orilla alta, no.
		if hit and hit.Material == Enum.Material.Water and hit.Position.Y > feetY - 1.6 * k then
			return hit.Position
		end
	end
	return nil
end

return Interact
