"""Pino piñonero (Pinus pinea) en bloques: tronco alto que se abre en ramas en abanico y copa en
sombrilla achatada. Mismo estilo que las criaturas (cajas rígidas, 4 px/stud, sin suavizar).
Aprobado por Lucas el 2026-12-04 (versión chica); ahora a tamaño de mapa: ~8 Musgos (~90 studs).

  FLORA_ESCALA=1.95 FLORA_SEMILLA=3 python3 tools/flora/pino_pinonero.py <salida.fbx> [preview.png]

Salida: PinoPinonero_Tronco + PinoPinonero_TroncoBase (estáticos) y PinoPinonero_Hojas
(cubos pesados a huesos Hojas_N para el viento). Tronco y ramas nunca se mueven.
"""

import math
import os
import random
import sys

import bpy  # noqa: I001  (bpy antes que bmesh)
import bmesh
from mathutils import Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import flora_lib as F  # noqa: E402

args = sys.argv[sys.argv.index("--") + 1 :] if "--" in sys.argv else sys.argv[1:]
OUT = args[0] if args else "PinoPinonero.fbx"
PREVIEW = args[1] if len(args) > 1 else None
TEX = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "assets", "textures", "flora")

HOJAS_PX = (64, 64)
FOLLAJE = [(0, 0, 32, 32), (32, 0, 32, 32), (0, 32, 32, 32), (32, 32, 32, 32)]  # medio, claro, oscuro, muy claro
CORTEZA_PX = (64, 64)

S = float(os.environ.get("FLORA_ESCALA", "1.95"))  # 1.95 = ~90 studs (diseño original de 46)
r = random.Random(int(os.environ.get("FLORA_SEMILLA", "3")))
F.reset()

H_SPLIT = 27.0 * S
CANOPY_Z = 38.0 * S
CANOPY_R = 27.0 * S

bark = bmesh.new()
bark_base = bmesh.new()


def curve(p0, p1, bulge, steps, droop=0.0):
    p0, p1 = Vector(p0), Vector(p1)
    side = (p1 - p0).cross(Vector((0, 0, 1)))
    if side.length < 1e-3:
        side = Vector((1, 0, 0))
    side.normalize()
    return [
        p0.lerp(p1, i / steps) + side * math.sin(i / steps * math.pi) * bulge
        - Vector((0, 0, droop * math.sin(i / steps * math.pi)))
        for i in range(steps + 1)
    ]


def chain(pts, widths, base_below=0.0, roll=0.0):
    for i in range(len(pts) - 1):
        a, b = pts[i], pts[i + 1]
        w = widths[i]
        seg = b - a
        target = bark_base if a.z < base_below else bark
        F.box(target, (a + b) / 2, seg, seg.length + w * 0.5, w, w * 0.92, None, roll + i * 0.12, r, atlas=CORTEZA_PX)


# --- tronco (más oscuro abajo, como el dibujo) ------------------------------------------------
trunk_top = Vector((1.6 * S, 0.6 * S, H_SPLIT))
tp = curve((0, 0, 0), trunk_top, 0.9 * S, 9)
chain(tp, [w * S for w in (3.6, 3.1, 2.9, 2.75, 2.6, 2.5, 2.4, 2.3, 2.2)], base_below=10 * S)
for k in range(4):
    a = k * math.pi / 2 + 0.4
    d = Vector((math.cos(a), math.sin(a), 0))
    F.box(bark_base, d * 2.0 * S + Vector((0, 0, 0.7 * S)), d + Vector((0, 0, 0.35)), 3.2 * S, 1.6 * S, 1.4 * S, None, 0, r, atlas=CORTEZA_PX)

# --- ramas en abanico que se bifurcan hasta el borde de la copa --------------------------------
leaf_anchors = []
N_LIMBS = 9
for li in range(N_LIMBS):
    a = li / N_LIMBS * math.tau + r.uniform(-0.25, 0.25)
    reach = r.uniform(0.3, 0.5) * CANOPY_R
    start = trunk_top - Vector((0, 0, (3.0 - (li % 3) * 1.4) * S))
    end = trunk_top + Vector((math.cos(a) * reach, math.sin(a) * reach, r.uniform(5, 9) * S))
    pts = curve(start, end, r.uniform(-1.5, 1.5) * S, 4)
    chain(pts, [w * S for w in (1.5, 1.3, 1.1, 0.95)])
    for si in range(2):
        a2 = a + r.uniform(-0.7, 0.7)
        reach2 = r.uniform(0.6, 0.92) * CANOPY_R
        e2 = Vector((math.cos(a2) * reach2, math.sin(a2) * reach2, CANOPY_Z + r.uniform(-0.5, 1.0) * S))
        s2 = pts[r.randint(2, 3)]
        p2 = curve(s2, e2, r.uniform(-1, 1) * S, 3, droop=-1.5 * S)
        chain(p2, [w * S for w in (0.8, 0.65, 0.5)])
        leaf_anchors.append(e2)
    leaf_anchors.append(end)

trunk = F.make_object("PinoPinonero_Tronco", bark, F.pixel_mat("PinoCorteza", os.path.join(TEX, "pino_corteza.png")), smooth=False)
trunk_base = F.make_object("PinoPinonero_TroncoBase", bark_base, F.pixel_mat("PinoCortezaBase", os.path.join(TEX, "pino_corteza_base.png")), smooth=False)

# --- copa en sombrilla ------------------------------------------------------------------------
bm = bmesh.new()
weights = []
N_SECT = 10
bones = [("Raiz", (0, 0, 0), (0, 0, 3), None)]
for s in range(N_SECT):
    a = (s + 0.5) / N_SECT * math.tau
    head = Vector((math.cos(a) * CANOPY_R * 0.5, math.sin(a) * CANOPY_R * 0.5, CANOPY_Z))
    bones.append((f"Hojas_{s + 1}", tuple(head), tuple(head + Vector((0, 0, 6))), "Raiz"))
bones.append(("Hojas_Centro", (0, 0, CANOPY_Z), (0, 0, CANOPY_Z + 6), "Raiz"))


def bone_for(p):
    if math.hypot(p.x, p.y) < CANOPY_R * 0.22:
        return "Hojas_Centro"
    a = math.atan2(p.y, p.x) % math.tau
    return f"Hojas_{int(a / math.tau * N_SECT) % N_SECT + 1}"


def lump(p):
    a = math.atan2(p.y, p.x)
    return 1 + 0.08 * math.sin(a * 5 + 1.3) + 0.06 * math.sin(a * 9 + 0.4) + 0.05 * math.sin(a * 13)


def leafbox(p, ax, ln, w, dp, tile, roll=0.0):
    F.box(bm, p, ax, ln, w, dp, tile, roll, r, weights, bone_for(p), atlas=HOJAS_PX)


placed = 0
tries = 0
while placed < 1100 and tries < 80000:
    tries += 1
    d = math.sqrt(r.random())
    a = r.uniform(0, math.tau)
    p = Vector((math.cos(a) * d * CANOPY_R, math.sin(a) * d * CANOPY_R, 0))
    dd = d / lump(p)
    if dd > 1:
        continue
    top = CANOPY_Z + (2 + 6.5 * math.sqrt(max(0, 1 - dd * dd))) * S
    bot = CANOPY_Z + (-1.0 + 2.0 * dd * dd) * S
    layer = r.random()
    if layer < 0.55:
        p.z = top - r.uniform(1.5, 3.5)
    elif layer < 0.8:
        p.z = bot + r.uniform(0.7, 2.0)
    else:
        if dd < 0.8:
            continue
        p.z = r.uniform(bot, top)
    size = r.uniform(4.5, 7.5) * (0.85 if dd > 0.9 else 1.0)
    if p.z < CANOPY_Z + 0.5 * S:
        tile = FOLLAJE[2]
    elif p.z > CANOPY_Z + 5.5 * S:
        tile = FOLLAJE[3] if r.random() < 0.5 else FOLLAJE[1]
    else:
        tile = FOLLAJE[0] if r.random() < 0.6 else FOLLAJE[1]
    yaw = r.choice((0.0, math.pi / 2)) + r.uniform(-0.35, 0.35)
    ax = Vector((math.cos(yaw), math.sin(yaw), r.uniform(-0.15, 0.15)))
    leafbox(p, ax, size, size * r.uniform(0.8, 1.05), size * r.uniform(0.55, 0.8), tile, r.uniform(-0.15, 0.15))
    placed += 1

for e in leaf_anchors:
    leafbox(e + Vector((0, 0, 1.6 * S)), Vector((1, 0, 0)), 7.5, 7.0, 4.5, FOLLAJE[2], r.uniform(-0.3, 0.3))

# núcleo oscuro con losas de hasta 8 studs (no estirar píxeles)
for ring, cnt in ((0.0, 6), (0.3, 12), (0.55, 18), (0.78, 26)):
    for k in range(cnt):
        a = k / cnt * math.tau + ring * 3
        c = Vector((math.cos(a) * ring * CANOPY_R, math.sin(a) * ring * CANOPY_R, CANOPY_Z + (2.2 - ring * 1.5) * S))
        leafbox(c, Vector((math.cos(a), math.sin(a), 0)), 8.0, 8.0, 7.0 - ring * 3.5, FOLLAJE[2])

bm.verts.index_update()
w_idx = [(v.index, b) for v, b in weights]
leaves = F.make_object("PinoPinonero_Hojas", bm, F.pixel_mat("PinoHojas", os.path.join(TEX, "pino_hojas.png")), smooth=False)

arm = F.make_armature("PinoPinonero", bones)
F.skin(leaves, arm, w_idx)
trunk.parent = arm
trunk_base.parent = arm
print("ALTO", round(max(v.co.z for v in leaves.data.vertices), 1))
print("TRIS tronco", F.tri_count(trunk) + F.tri_count(trunk_base), "hojas", F.tri_count(leaves), "huesos", len(bones))
F.export_fbx(OUT)

if PREVIEW:
    import preview

    preview.add_musgo((CANOPY_R * 0.9, -CANOPY_R * 0.3, 0))
    preview.render(PREVIEW, target=Vector((0, 0, 44)), dist=250, height=36, angle=-0.25)
