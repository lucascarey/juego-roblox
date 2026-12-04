--!strict
-- Nado (Lucas 2026-12-03): en el agua honda las criaturas dejan de caminar por el fondo y nadan en la
-- superficie. Este módulo lo usan los tres que lo necesitan, con la misma regla:
--   - el cliente del jugador (CreatureControls): sube el cuerpo a la superficie con HipHeight y cambia la velocidad;
--   - la IA (CreatureAI): pone la Root a la altura de flote;
--   - el animador (CreatureAnimator): pose de nado.
-- Cada máquina decide sola con el terreno (que es igual para todos): no hace falta replicar nada.
--
-- Especies (SpeciesStats.swim):
--   style "Cocodrilo" (Picón): empieza a nadar antes (agua a la altura del cuerpo), patas pegadas al cuerpo,
--     serpentea rápido con la espalda y media cabeza afuera.
--   style "Remo" (el resto): con el agua por arriba del lomo patalea despacio, medio cuerpo hundido y la
--     cabeza afuera.
--   sin swim (Hermitaño): camina por el fondo.

local SpeciesStats = require(script.Parent.SpeciesStats)

local Swim = {}

local waterParams = RaycastParams.new()
waterParams.IgnoreWater = false
waterParams.FilterType = Enum.RaycastFilterType.Include
waterParams.FilterDescendantsInstances = { workspace.Terrain }
local groundParams = RaycastParams.new()
groundParams.IgnoreWater = true
groundParams.FilterType = Enum.RaycastFilterType.Include
groundParams.FilterDescendantsInstances = { workspace.Terrain }

-- Superficie del agua y fondo en (x, z). surface = nil si ahí no hay agua.
function Swim.probe(pos: Vector3): (number?, number?)
	local from = Vector3.new(pos.X, pos.Y + 30, pos.Z)
	local hit = workspace:Raycast(from, Vector3.new(0, -90, 0), waterParams)
	if not hit or hit.Material ~= Enum.Material.Water then
		return nil, if hit then hit.Position.Y else nil
	end
	local floor = workspace:Raycast(hit.Position, Vector3.new(0, -80, 0), groundParams)
	return hit.Position.Y, if floor then floor.Position.Y else hit.Position.Y - 80
end

export type Profile = {
	style: string, -- "Cocodrilo" o "Remo"
	on: number, -- profundidad (studs) a la que empieza a nadar
	off: number, -- y a la que vuelve a caminar (casi la misma: sin titilar en el límite)
	float: number, -- centro del cuerpo respecto de la superficie (negativo = hundido)
	bodyY: number, -- centro del cuerpo sobre el piso, parada
	bodyH: number, -- alto del cuerpo
}

-- Perfil de nado de una criatura (nil si no nada: camina por el fondo).
function Swim.profile(model: Model): Profile?
	local stats = SpeciesStats.get(model:GetAttribute("Species") :: string? or "")
	local sw = stats and stats.swim
	local bodyY = model:GetAttribute("AlturaCuerpo") :: number?
	local bodyH = model:GetAttribute("AltoCuerpo") :: number?
	if not sw or not bodyY or not bodyH then
		return nil
	end
	local croc = sw.style == "Cocodrilo"
	-- Picón nada apenas el agua le llega al cuerpo; las demás cuando les tapa el lomo.
	local on = if croc then bodyY * 0.95 else bodyY + bodyH * 0.35
	return {
		style = sw.style,
		on = on,
		-- Sale a la misma profundidad a la que entra (Lucas 2026-12-03); apenas un margen para no titilar.
		off = on - 0.03 * bodyY,
		-- Picón: la espalda (las placas) afuera; las demás: medio cuerpo hundido.
		float = if croc then -0.28 * bodyH else -0.05 * bodyH,
		bodyY = bodyY,
		bodyH = bodyH,
	}
end

-- Estado de nado de cada criatura en esta máquina (con histéresis).
local swimming: { [Model]: boolean } = setmetatable({}, { __mode = "k" }) :: any

-- ¿Nada en pos? Devuelve además la superficie y el fondo medidos.
function Swim.update(model: Model, pos: Vector3, prof: Profile?): (boolean, number?, number?)
	if not prof then
		return false, nil, nil
	end
	local surface, floor = Swim.probe(pos)
	local was = swimming[model] == true
	local now = false
	if surface and floor then
		local depth = surface - floor
		now = if was then depth > prof.off else depth > prof.on
	end
	swimming[model] = now
	return now, surface, floor
end

function Swim.isSwimming(model: Model): boolean
	return swimming[model] == true
end

return Swim
