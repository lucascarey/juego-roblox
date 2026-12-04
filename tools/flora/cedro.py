"""Cedro (tipo cedro del Líbano) en bloques: tronco grueso algo inclinado con un muñón de rama rota,
ramas que suben en ángulo y terminan en "bandejas" de follaje planas y horizontales a distintas
alturas, y una rama baja larga hacia un costado. Estilo de las criaturas (cajas, 4 px/stud).

  FLORA_ESCALA=2.25 FLORA_SEMILLA=41 python3 tools/flora/cedro.py <salida.fbx> [preview.png]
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
OUT = args[0] if args else "Cedro.fbx"
PREVIEW = args[1] if len(args) > 1 else None
TEX = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "assets", "textures", "flora")

HOJAS_PX = (64, 64)
FOLLAJE = [(0, 0, 32, 32), (32, 0, 32, 32), (0, 32, 32, 32), (32, 32, 32, 32)]  # medio, claro, oscuro, muy claro
CORTEZA_PX = (64, 64)

S = float(os.environ.get("FLORA_ESCALA", "2.25"))  # 2.25 = ~90 studs (diseño de 40)
r = random.Random(int(os.environ.get("FLORA_SEMILLA", "41")))
F.reset()

bark = bmesh.new()
bark_base = bmesh.new()


def seg(a, b, w, base=False):
    d = b - a
    F.box(bark_base if base else bark, (a + b) / 2, d, d.length + w * 0.45, w, w * 0.92, None, r.uniform(-0.1, 0.1), r, atlas=CORTEZA_PX)


def curve(p0, p1, bulge, steps):
    p0, p1 = Vector(p0), Vector(p1)
    side = (p1 - p0).cross(Vector((0, 0, 1)))
    if side.length < 1e-3:
        side = Vector((1, 0, 0))
    side.normalize()
    return [p0.lerp(p1, i / steps) + side * math.sin(i / steps * math.pi) * bulge for i in range(steps + 1)]


# --- tronco: grueso, se angosta, leve inclinación ---------------------------------------------
lean = Vector((r.uniform(-1, 1), r.uniform(-1, 1), 0)).normalized() * 1.6 * S
tp = curve((0, 0, 0), lean + Vector((0, 0, 34 * S)), 1.2 * S, 8)
tw = [4.2, 3.6, 3.2, 2.9, 2.6, 2.2, 1.8, 1.4]
for i in range(len(tp) - 1):
    seg(tp[i], tp[i + 1], tw[i] * S, base=tp[i].z < 8 * S)
for k in range(5):
    a = k / 5 * math.tau + 0.5
    d = Vector((math.cos(a), math.sin(a), 0))
    F.box(bark_base, d * 2.6 * S + Vector((0, 0, 0.8 * S)), d + Vector((0, 0, 0.45)), 3.4 * S, 1.8 * S, 1.6 * S, None, 0, r, atlas=CORTEZA_PX)


def trunk_at(z):
    t = min(max(z / (34 * S), 0), 1) * 8
    i = min(int(t), 7)
    return tp[i].lerp(tp[i + 1], t - i)


# muñón de rama rota (abajo, como en el dibujo)
yaw0 = r.uniform(0, math.tau)
st = trunk_at(9 * S)
seg(st, st + Vector((math.cos(yaw0) * 3 * S, math.sin(yaw0) * 3 * S, 6 * S)), 2.0 * S)

# --- ramas con bandejas de follaje -------------------------------------------------------------
pads = []  # (centro, radio, grosor)
#           alto en el tronco, largo, subida, radio de bandeja
plan = [
    (14, 16, 2, 7.0),  # rama baja larga hacia un costado
    (19, 10, 4, 6.0),
    (22, 12, 5, 6.5),
    (25, 9, 5, 6.0),
    (28, 10, 6, 6.5),
    (31, 7, 5, 6.0),
    (33, 4, 5, 7.5),  # copa
    (21, 13, 3, 6.0),
    (27, 13, 4, 7.0),
    (30, 11, 5, 6.5),
    (32, 9, 6, 6.5),
]
yaw = yaw0 + math.pi * 0.8
for i, (z, ln, rise, pad_r) in enumerate(plan):
    yaw += r.uniform(1.6, 2.6)  # cada rama mira a otro lado
    base = trunk_at(z * S)
    out = Vector((math.cos(yaw), math.sin(yaw), 0))
    end = base + out * ln * S + Vector((0, 0, rise * S))
    mid = base.lerp(end, 0.5) + Vector((0, 0, rise * 0.25 * S))
    w = max(0.7, 1.7 - i * 0.12) * S
    seg(base, mid, w)
    seg(mid, end, w * 0.75)
    pads.append((end + Vector((0, 0, 1.2 * S)), pad_r * S * r.uniform(0.9, 1.1), 2.2 * S))
    # bandeja secundaria más chica a mitad de rama
    if ln > 8:
        q = base.lerp(end, 0.6)
        pads.append((q + Vector((0, 0, 1.6 * S)), pad_r * 0.6 * S, 1.8 * S))
# remate arriba
top = tp[-1]
pads.append((top + Vector((0, 0, 2.0 * S)), 8.0 * S, 2.8 * S))

trunk = F.make_object("Cedro_Tronco", bark, F.pixel_mat("CedroCorteza", os.path.join(TEX, "cedro_corteza.png")), smooth=False)
trunk_base = F.make_object("Cedro_TroncoBase", bark_base, F.pixel_mat("CedroCortezaBase", os.path.join(TEX, "cedro_corteza_base.png")), smooth=False)

# --- bandejas: discos achatados de cubos (claros arriba, oscuros abajo) -----------------------
bm = bmesh.new()
weights = []
bones = [("Raiz", (0, 0, 0), (0, 0, 3), None)]
for i, (c, rad, th) in enumerate(pads):
    bones.append((f"Hojas_{i + 1}", tuple(c), tuple(c + Vector((0, 0, 5))), "Raiz"))

for i, (c, rad, th) in enumerate(pads):
    bone = f"Hojas_{i + 1}"
    n = int(rad * rad / 4.5)
    for _ in range(n):
        a = r.uniform(0, math.tau)
        d = math.sqrt(r.random())
        # borde irregular
        edge = 1 + 0.15 * math.sin(a * 5 + i) + 0.1 * math.sin(a * 3 + i * 2)
        p = c + Vector((math.cos(a) * d * rad * edge, math.sin(a) * d * rad * edge * 0.8, 0))
        # cúpula muy baja: más alta en el centro
        p.z += th * (1 - d * d) * r.uniform(0.3, 0.9)
        size = r.uniform(3.5, 6.0)
        tile = FOLLAJE[r.choice((1, 3))] if r.random() < 0.45 else FOLLAJE[0]
        yaw = r.choice((0.0, math.pi / 2)) + r.uniform(-0.3, 0.3)
        F.box(bm, p, Vector((math.cos(yaw), math.sin(yaw), 0)), size, size * r.uniform(0.8, 1.0), th * r.uniform(0.6, 0.9), tile, 0, r, weights, bone, atlas=HOJAS_PX)
    # base oscura de la bandeja (losas de hasta 8 studs)
    for _ in range(max(3, int(rad * rad / 18))):
        a = r.uniform(0, math.tau)
        d = math.sqrt(r.random()) * rad * 0.75
        p = c + Vector((math.cos(a) * d, math.sin(a) * d * 0.8, -th * 0.35))
        F.box(bm, p, Vector((1, 0, 0)), 8.0, 7.0, th * 0.7, FOLLAJE[2], r.uniform(0, 1.5), r, weights, bone, atlas=HOJAS_PX)

bm.verts.index_update()
w_idx = [(v.index, b) for v, b in weights]
leaves = F.make_object("Cedro_Hojas", bm, F.pixel_mat("CedroHojas", os.path.join(TEX, "cedro_hojas.png")), smooth=False)

arm = F.make_armature("Cedro", bones)
F.skin(leaves, arm, w_idx)
trunk.parent = arm
trunk_base.parent = arm
print("ALTO", round(max(v.co.z for v in leaves.data.vertices), 1), "ANCHO", round(2 * max(math.hypot(v.co.x, v.co.y) for v in leaves.data.vertices), 1))
print("TRIS tronco", F.tri_count(trunk) + F.tri_count(trunk_base), "hojas", F.tri_count(leaves), "huesos", len(bones))
F.export_fbx(OUT)

if PREVIEW:
    import preview

    preview.add_musgo((22 * S, -12 * S, 0))
    preview.render(PREVIEW, target=Vector((0, 0, 42)), dist=230, height=36, angle=-0.25)
