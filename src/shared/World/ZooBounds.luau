--!strict
-- Límites del zoo (Lucas 2026-12-04: "límites imaginarios en los bordes así nada se escapa del pasto").
-- La celda de pasto de ZooBuilder: centro (0, 0, 80), 1040 x 960 studs (Lucas 2026-12-05: zoo más grande con
-- bosques alrededor de las casas, que siguen en el medio en 480 x 400). Los jugadores chocan con paredes
-- invisibles (ZooLimits.server) y las criaturas IA, que se mueven por CFrame, se frenan con clamp().

local ZooBounds = {}

ZooBounds.CENTER = Vector3.new(0, 0, 80)
ZooBounds.HALF = Vector3.new(520, 0, 480)

-- La posición, metida adentro del zoo con un margen (studs) desde el borde.
function ZooBounds.clamp(p: Vector3, margin: number): Vector3
	local c, h = ZooBounds.CENTER, ZooBounds.HALF
	local x = math.clamp(p.X, c.X - h.X + margin, c.X + h.X - margin)
	local z = math.clamp(p.Z, c.Z - h.Z + margin, c.Z + h.Z - margin)
	if x == p.X and z == p.Z then
		return p
	end
	return Vector3.new(x, p.Y, z)
end

return ZooBounds
