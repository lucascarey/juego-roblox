--!strict
-- Fósiles que salen de las zonas de excavación. Cada uno desbloquea algo (mejora, color o skin) para la
-- próxima generación de su especie (biblia: los fósiles reemplazan al ámbar). Por ahora es la lista y el
-- banner; guardar lo desbloqueado (ProfileStore) viene con el sistema de linaje.
-- image: id del ícono pixelado (tools/gen_fossils.py); sin id, el banner dibuja un hueso de bloques.

export type Fossil = {
	id: string,
	name: string,
	description: string,
	kind: string, -- "Mejora", "Color" o "Skin"
	rarity: number, -- peso al sortear (más alto = más común)
	image: string?,
}

local Fossils: { Fossil } = {
	{
		id = "VertebraVieja",
		name = "Vértebra vieja",
		description = "Mejora: +5% de stamina para la próxima generación.",
		kind = "Mejora",
		rarity = 10,
	},
	{
		id = "CraneoMusgoso",
		name = "Cráneo musgoso",
		description = "Color: manchas de musgo oscuro para tu linaje.",
		kind = "Color",
		rarity = 6,
	},
	{
		id = "GarraPartida",
		name = "Garra partida",
		description = "Mejora: +5% de daño en el ataque principal.",
		kind = "Mejora",
		rarity = 5,
	},
	{
		id = "PlacaPetrea",
		name = "Placa pétrea",
		description = "Skin: piel de piedra gris para tu especie.",
		kind = "Skin",
		rarity = 2,
	},
}

local function pick(rng: Random): Fossil
	local total = 0
	for _, f in Fossils do
		total += f.rarity
	end
	local r = rng:NextNumber(0, total)
	for _, f in Fossils do
		r -= f.rarity
		if r <= 0 then
			return f
		end
	end
	return Fossils[1]
end

local function get(id: string): Fossil?
	for _, f in Fossils do
		if f.id == id then
			return f
		end
	end
	return nil
end

return {
	list = Fossils,
	pick = pick,
	get = get,
}
