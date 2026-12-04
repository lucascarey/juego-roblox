--!strict
-- Crecimiento de la criatura del jugador (Lucas 2026-12-02): crece siempre, pero con hambre y sed muy
-- lento; cuanto más llena de comida y de agua, más rápido. Lo usan el servidor (crece) y el HUD.

local Growth = {}

Growth.ADULT_MINUTES = 45 -- de cría a adulta a velocidad 1 (comida y agua cerca del 78%)
Growth.STEP = 0.02 -- cada cuánto de edad se rearma el cuerpo (más chico = más continuo, más trabajo)
Growth.HUNGER_MINUTES = 10 -- de lleno a vacío caminando (corriendo, el doble de rápido)
Growth.THIRST_MINUTES = 8
Growth.EAT_SECONDS = 10 -- de vacío a lleno comiendo sin parar
Growth.DRINK_SECONDS = 6
Growth.BITE_FOOD = 0.12 -- carnívoras: cuánto llena cada mordisco que pega

-- Multiplicador de velocidad de crecimiento según comida y agua (0..1 cada una).
-- Muerta de hambre o de sed: 0.15 (casi nada). Las dos al 70%: ~0.78. Llena del todo: 2.
function Growth.rate(food: number, water: number): number
	local k = math.clamp(food, 0, 1) * math.clamp(water, 0, 1)
	return 0.15 + 1.85 * k ^ 1.5
end

-- Edad que gana por segundo.
function Growth.perSecond(food: number, water: number): number
	return Growth.rate(food, water) / (Growth.ADULT_MINUTES * 60)
end

return Growth
