--!strict
-- Texturas pixeladas en escala de grises (se tiñen con Texture.Color3). Generadas con tools/gen_textures.py.

return {
	Piel = "rbxassetid://79634112914167",
	Piedra = "rbxassetid://81596402758680",
	-- Atlas de cada especie (tools/creatures.py).
	Atlas = {
		Cuadrupedo = "rbxassetid://100673216757102",
		Musgo = "rbxassetid://115470799610198",
		HuevoMusgo = "rbxassetid://86779088667442",
		Grieta = "rbxassetid://108632216192330",
		HuevoGrieta = "rbxassetid://105701807455976",
		Hermitano = "rbxassetid://100545432482418",
		HuevoHermitano = "rbxassetid://106685732893710",
		Vigia = "rbxassetid://105752486948592",
		HuevoVigia = "rbxassetid://138031209966499",
		Picon = "rbxassetid://120433246924014", -- atlas con pico oscuro y torso largo
		HuevoPicon = "rbxassetid://80878897623521",
	},
	-- Presas: 5 atlas por especie (skins de color; tools/creatures.py SALTON_SKINS / HOCIQUIN_SKINS), en orden.
	Skins = {
		Salton = {
			"rbxassetid://87569943447594", -- naranja (referencia)
			"rbxassetid://139361691405611", -- arena
			"rbxassetid://77025813109681", -- gris azulado
			"rbxassetid://112085691960916", -- óxido
			"rbxassetid://98777641322315", -- chocolate
		} :: { string },
		Hociquin = {
			"rbxassetid://102308736241708", -- verde azulado (referencia)
			"rbxassetid://83959768299741", -- caqui
			"rbxassetid://88066042698199", -- pizarra
			"rbxassetid://70437105618191", -- terracota
			"rbxassetid://111916004771258", -- verde bosque
		} :: { string },
	},
	-- 16 px por tile; 4 studs por tile = 4 px por stud, la misma escala en todas las piezas.
	STUDS_PER_TILE = 4,
}
