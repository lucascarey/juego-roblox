--!strict
-- HUD de supervivencia (Lucas 2026-12-04), abajo a la izquierda:
--   - Un corazón: el relleno rojo es la vida (vacío = muerta).
--   - Encima, 3 círculos chicos con su símbolo: gota (sed, contorno azul), carne con hueso (hambre, contorno
--     rojo) y rayo (estamina, contorno amarillo). El contorno de color da la vuelta entera con la stat al
--     máximo y no se ve en 0.
-- Todo es nativo (Frames + UICorner + UIStroke), sin imágenes subidas ni emojis: anillos de progreso con la
-- técnica de dos mitades recortadas y un UIGradient de borde duro en el UIStroke (skill roblox-ui-maker); el
-- corazón son franjas horizontales y el relleno es un Frame que las recorta desde arriba.

local SurvivalHUD = {}
SurvivalHUD.__index = SurvivalHUD

local HEART = 92 -- px
local RING = 44
local THICK = 4
local GAP = 8

local C = {
	dark = Color3.fromRGB(22, 24, 28),
	track = Color3.fromRGB(70, 74, 84),
	heartEmpty = Color3.fromRGB(62, 34, 40),
	heart = Color3.fromRGB(222, 44, 62),
	heartShine = Color3.fromRGB(255, 160, 170),
	water = Color3.fromRGB(64, 156, 245),
	waterIcon = Color3.fromRGB(120, 196, 255),
	food = Color3.fromRGB(232, 72, 56),
	meat = Color3.fromRGB(196, 78, 60),
	meatDark = Color3.fromRGB(150, 50, 40),
	bone = Color3.fromRGB(246, 240, 226),
	stamina = Color3.fromRGB(250, 206, 52),
	staminaIcon = Color3.fromRGB(255, 220, 90),
}

local function frame(parent: Instance, props: { [string]: any }): Frame
	local f = Instance.new("Frame")
	f.BorderSizePixel = 0
	f.BackgroundTransparency = 1
	for k, v in props do
		(f :: any)[k] = v
	end
	f.Parent = parent
	return f
end

local function round(parent: Instance, scale: number?, offset: number?)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(scale or 0.5, offset or 0)
	c.Parent = parent
end

-- Un círculo/óvalo de color centrado en (x, y) (fracciones del padre), de w × h (fracciones del ancho del padre).
local function blob(parent: Instance, color: Color3, x: number, y: number, w: number, h: number, rot: number?): Frame
	local f = frame(parent, {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(x, y),
		Size = UDim2.fromScale(w, h),
		BackgroundColor3 = color,
		BackgroundTransparency = 0,
		Rotation = rot or 0,
	})
	round(f)
	return f
end

-- Cuadrado girado 45° (para el corazón y la punta de la gota).
local function diamond(parent: Instance, color: Color3, x: number, y: number, side: number, ratio: number): Frame
	local f = frame(parent, {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(x, y),
		Size = UDim2.fromScale(side, side * ratio),
		BackgroundColor3 = color,
		BackgroundTransparency = 0,
		Rotation = 45,
	})
	round(f, 0, 3)
	return f
end

-- Corazón dentro de un cuadro de size × size px, armado con franjas horizontales (sin piezas giradas, así un
-- Frame con ClipsDescendants lo puede recortar: el CanvasGroup no recorta lo que se sale). Forma: la curva
-- (x² + y² - 1)³ - x² y³ <= 0, de a franjas de ROW px.
local ROW = 2
local function heartShape(parent: Instance, color: Color3, size: number, pos: UDim2, anchor: Vector2): Frame
	local box = frame(parent, { Size = UDim2.fromOffset(size, size), Position = pos, AnchorPoint = anchor })
	local rows = math.max(1, math.floor(size / ROW))
	local steps = 120
	for r = 0, rows - 1 do
		-- y de la curva: 1.25 arriba a -1.1 abajo (la curva ocupa x de -1.14 a 1.14).
		local y = 1.25 - (r + 0.5) / rows * 2.35
		local runStart: number? = nil
		for i = 0, steps do
			local x = -1.2 + i / steps * 2.4
			local inside = i < steps and (x * x + y * y - 1) ^ 3 - x * x * y ^ 3 <= 0
			if inside and not runStart then
				runStart = x
			elseif not inside and runStart then
				local x0, x1 = (runStart + 1.2) / 2.4, (x + 1.2) / 2.4
				frame(box, {
					Position = UDim2.new(x0, 0, 0, r * size / rows),
					Size = UDim2.new(x1 - x0, 0, 0, math.ceil(size / rows) + 0.5),
					BackgroundColor3 = color,
					BackgroundTransparency = 0,
				})
				runStart = nil
			end
		end
	end
	return box
end

-- Íconos dentro de un cuadro cuadrado (fracciones).
local function dropIcon(box: Frame)
	local r = 0.3
	local cy = 0.6
	blob(box, C.waterIcon, 0.5, cy, 2 * r, 2 * r)
	-- La punta: cuadrado de lado r girado, con su vértice de abajo en el centro del círculo.
	diamond(box, C.waterIcon, 0.5, cy - 0.707 * r, r, 1)
	blob(box, Color3.new(1, 1, 1), 0.4, cy + 0.02, 0.12, 0.12).BackgroundTransparency = 0.25
end

local function meatIcon(box: Frame)
	-- Hueso: palito blanco hacia arriba a la derecha con dos nudos en la punta.
	frame(box, {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.66, 0.34),
		Size = UDim2.fromScale(0.14, 0.42),
		Rotation = 45,
		BackgroundColor3 = C.bone,
		BackgroundTransparency = 0,
	})
	blob(box, C.bone, 0.74, 0.16, 0.17, 0.17)
	blob(box, C.bone, 0.84, 0.26, 0.17, 0.17)
	-- La carne: óvalo grande abajo a la izquierda, con una zona más oscura y un brillo.
	blob(box, C.meat, 0.42, 0.58, 0.66, 0.52, -40)
	blob(box, C.meatDark, 0.36, 0.64, 0.34, 0.24, -40)
	blob(box, Color3.new(1, 1, 1), 0.48, 0.46, 0.16, 0.08, -40).BackgroundTransparency = 0.45
end

-- Polígono relleno de a franjas horizontales (puntos en fracciones del cuadro).
local function polygonRows(box: Frame, color: Color3, pts: { Vector2 }, rows: number)
	for r = 0, rows - 1 do
		local y = (r + 0.5) / rows
		local xs = {}
		for i = 1, #pts do
			local a, b = pts[i], pts[i % #pts + 1]
			if (a.Y <= y and b.Y > y) or (b.Y <= y and a.Y > y) then
				table.insert(xs, a.X + (y - a.Y) / (b.Y - a.Y) * (b.X - a.X))
			end
		end
		table.sort(xs)
		for i = 1, #xs - 1, 2 do
			frame(box, {
				Position = UDim2.fromScale(xs[i], r / rows),
				Size = UDim2.new(xs[i + 1] - xs[i], 0, 1 / rows, 1),
				BackgroundColor3 = color,
				BackgroundTransparency = 0,
			})
		end
	end
end

local function boltIcon(box: Frame)
	polygonRows(box, C.staminaIcon, {
		Vector2.new(0.62, 0.02),
		Vector2.new(0.2, 0.56),
		Vector2.new(0.46, 0.56),
		Vector2.new(0.36, 0.98),
		Vector2.new(0.8, 0.42),
		Vector2.new(0.54, 0.42),
		Vector2.new(0.66, 0.02),
	}, 24)
end

type Ring = { root: Frame, right: UIGradient, left: UIGradient, icon: Frame, value: number, shown: number }

local function hardGradient(stroke: UIStroke): UIGradient
	local g = Instance.new("UIGradient")
	g.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(0.5, 0),
		NumberSequenceKeypoint.new(0.501, 1),
		NumberSequenceKeypoint.new(1, 1),
	})
	g.Parent = stroke
	return g
end

local function ring(parent: Instance, name: string, color: Color3, x: number, drawIcon: (Frame) -> ()): Ring
	local root = frame(parent, {
		Name = name,
		Size = UDim2.fromOffset(RING, RING),
		Position = UDim2.fromOffset(x, 0),
	})
	-- Disco oscuro y la pista gris del anillo.
	local inner = RING - 2 * THICK
	local disc = frame(root, {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(inner, inner),
		BackgroundColor3 = C.dark,
		BackgroundTransparency = 0.2,
	})
	round(disc)
	local track = Instance.new("UIStroke")
	track.Thickness = THICK
	track.Color = C.track
	track.Transparency = 0.35
	track.Parent = disc
	-- El anillo de color: dos mitades recortadas, cada una con el círculo entero y un degradado de borde duro
	-- que se gira para mostrar de 0 a 180° de esa mitad.
	local grads = {}
	for i, side in { "Der", "Izq" } do
		local half = frame(root, {
			Name = side,
			Size = UDim2.fromScale(0.5, 1),
			Position = UDim2.fromScale(if i == 1 then 0.5 else 0, 0),
			ClipsDescendants = true,
		})
		local circle = frame(half, {
			Size = UDim2.fromOffset(inner, inner),
			Position = UDim2.fromOffset(if i == 1 then THICK - RING / 2 else THICK, THICK),
		})
		round(circle)
		local stroke = Instance.new("UIStroke")
		stroke.Thickness = THICK
		stroke.Color = color
		stroke.Parent = circle
		grads[i] = hardGradient(stroke)
	end
	local icon = frame(root, {
		Name = "Icono",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(inner * 0.66, inner * 0.66),
	})
	drawIcon(icon)
	return { root = root, right = grads[1], left = grads[2], icon = icon, value = 1, shown = -1 }
end

local function setRing(r: Ring, p: number)
	p = math.clamp(p, 0, 1)
	if math.abs(p - r.shown) < 0.002 then
		return
	end
	r.shown = p
	-- Derecha: 0..50% (de las 12 a las 6, en sentido horario); izquierda: 50..100%.
	r.right.Rotation = math.clamp(p * 360, 0, 180)
	r.left.Rotation = 180 + math.clamp((p - 0.5) * 360, 0, 180)
end

export type HUD = typeof(setmetatable(
	{} :: {
		gui: ScreenGui,
		scale: UIScale,
		heartFill: Frame,
		heartBox: Frame,
		rings: { water: Ring, food: Ring, stamina: Ring },
		hp: number,
		t: number,
	},
	SurvivalHUD
))

function SurvivalHUD.new(gui: ScreenGui): HUD
	local width = math.max(HEART, 3 * RING + 2 * GAP)
	local holder = frame(gui, {
		Name = "Supervivencia",
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 20, 1, -20),
		Size = UDim2.fromOffset(width, HEART + GAP + RING),
	})
	local scale = Instance.new("UIScale")
	scale.Parent = holder
	-- Círculos arriba, centrados sobre el corazón.
	local row = frame(holder, { Name = "Circulos", Size = UDim2.fromOffset(width, RING) })
	local x0 = (width - (3 * RING + 2 * GAP)) / 2
	local rings = {
		water = ring(row, "Agua", C.water, x0, dropIcon),
		food = ring(row, "Comida", C.food, x0 + RING + GAP, meatIcon),
		stamina = ring(row, "Estamina", C.stamina, x0 + 2 * (RING + GAP), boltIcon),
	}
	-- Corazón: borde oscuro, corazón vacío, relleno rojo recortado desde abajo y un brillo.
	local heartBox = frame(holder, {
		Name = "Corazon",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, 0),
		Size = UDim2.fromOffset(HEART, HEART),
	})
	local pad = 4
	heartShape(heartBox, C.dark, HEART + 2 * pad, UDim2.fromScale(0.5, 0.5), Vector2.new(0.5, 0.5))
	local inner = HEART - 2
	heartShape(heartBox, C.heartEmpty, inner, UDim2.fromScale(0.5, 0.5), Vector2.new(0.5, 0.5))
	local fill = Instance.new("Frame")
	fill.Name = "Relleno"
	fill.BackgroundTransparency = 1
	fill.BorderSizePixel = 0
	fill.ClipsDescendants = true
	fill.AnchorPoint = Vector2.new(0.5, 1)
	fill.Position = UDim2.new(0.5, 0, 0.5, inner / 2)
	fill.Size = UDim2.fromOffset(inner, inner)
	fill.Parent = heartBox
	heartShape(fill, C.heart, inner, UDim2.fromScale(0, 1), Vector2.new(0, 1))
	-- Brillo arriba a la izquierda (encima del relleno, sólo se ve con vida alta).
	local shine = blob(fill, C.heartShine, 0.3, 0.3, 0.16, 0.1)
	shine.BackgroundTransparency = 0.35
	shine.Position = UDim2.new(0, inner * 0.3, 1, -inner * 0.7)
	shine.Size = UDim2.fromOffset(inner * 0.16, inner * 0.1)

	local self = setmetatable({
		gui = gui,
		scale = scale,
		heartFill = fill,
		heartBox = heartBox,
		rings = rings,
		hp = 1,
		t = 0,
	}, SurvivalHUD)
	for _, r in rings do
		setRing(r, 1)
	end
	return self
end

-- Valores 0..1. Llamar cada cuadro (anima suave y late con poca vida).
function SurvivalHUD.update(self: HUD, dt: number, health: number, water: number, food: number, stamina: number)
	self.t += dt
	-- Tamaño según la pantalla (en un celular se achica; en 1080p es 1).
	local cam = workspace.CurrentCamera
	if cam then
		self.scale.Scale = math.clamp(cam.ViewportSize.Y / 1080, 0.7, 1.15)
	end
	self.hp += (math.clamp(health, 0, 1) - self.hp) * (1 - math.exp(-dt * 10))
	-- El corazón dibujado ocupa del 0% al ~95% del cuadro desde abajo: el relleno se mide sobre esa altura.
	local h = if self.hp <= 0.001 then 0 else 0.03 + 0.92 * self.hp
	local fullInner = HEART - 2
	self.heartFill.Size = UDim2.fromOffset(fullInner, math.round(fullInner * h))
	-- El corazón de adentro queda fijo abajo (AnchorPoint 0,1) y la caja lo recorta desde arriba.
	-- Late con poca vida.
	local beat = if self.hp < 0.3 and self.hp > 0 then 1 + 0.06 * math.max(0, math.sin(self.t * 7)) else 1
	self.heartBox.Size = UDim2.fromOffset(HEART * beat, HEART * beat)
	for name, v in { water = water, food = food, stamina = stamina } do
		local r = self.rings[name]
		r.value += (math.clamp(v, 0, 1) - r.value) * (1 - math.exp(-dt * 12))
		setRing(r, r.value)
		-- Casi vacía: el ícono parpadea.
		local low = r.value < 0.15
		r.icon.Size = UDim2.fromOffset(
			(RING - 2 * THICK) * 0.66 * (if low then 1 + 0.1 * math.sin(self.t * 8) else 1),
			(RING - 2 * THICK) * 0.66 * (if low then 1 + 0.1 * math.sin(self.t * 8) else 1)
		)
	end
end

return SurvivalHUD
