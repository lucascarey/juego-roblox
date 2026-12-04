--!strict
-- Crecimiento de la criatura del jugador (Lucas 2026-12-02): crece siempre, pero con hambre y sed muy
-- lento; cuanto más llena de comida y de agua, más rápido. Lo usan el servidor (crece) y el HUD.

local Growth = {}

Growth.ADULT_MINUTES = 45 -- de cría a adulta a velocidad 1 (comida cerca del 60%)
Growth.STEP = 0.02 -- cada cuánto de edad se rearma el cuerpo (más chico = más continuo, más trabajo)
Growth.HUNGER_MINUTES = 10 -- de lleno a vacío caminando (corriendo, el doble de rápido)
Growth.THIRST_MINUTES = 8
-- Comer y beber (Lucas 2026-12-04: subían demasiado rápido). Se mantiene E y el cartel se llena en BITE_SECONDS;
-- lleno, hay que soltar y volver a mantener. Cada cartel lleno suma esto a la barra (0..1):
Growth.BITE_SECONDS = 3
Growth.MEAT_PER_BITE = 0.1 -- carne de un cadáver: ~10 carteles de vacía a llena
Growth.GRAZE_PER_BITE = 0.07 -- herbívoras pastando
Growth.DRINK_PER_SIP = 0.08 -- agua
-- Descansando o durmiendo, la comida y el agua bajan más lento (Lucas 2026-12-04).
Growth.SPEND_REST = 0.5
Growth.SPEND_SLEEP = 0.3

-- Multiplicador de velocidad de crecimiento según la comida (0..1). Lucas 2026-12-04: solo la comida hace
-- crecer; el agua es para sobrevivir (vacía quita vida, Growth.server).
-- Muerta de hambre: 0.15 (casi nada). Al 60%: ~1. Llena del todo: 2.
function Growth.rate(food: number): number
	return 0.15 + 1.85 * math.clamp(food, 0, 1) ^ 1.5
end

-- Edad que gana por segundo.
function Growth.perSecond(food: number): number
	return Growth.rate(food) / (Growth.ADULT_MINUTES * 60)
end

-- Cuánto gasta de comida y agua según la postura (1 = despierta y de pie).
function Growth.spendFactor(posture: string?): number
	if posture == "Durmiendo" then
		return Growth.SPEND_SLEEP
	elseif posture == "Acostado" or posture == "Enterrado" then
		return Growth.SPEND_REST
	end
	return 1
end

return Growth
