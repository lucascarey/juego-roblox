"""Palmera en bloques: tronco alto y fino, apenas curvado, con anillos; penacho de hojas largas
(frondas) que salen de la punta, se arquean y cuelgan. Cada fronda es una cadena de cajas finas con
folíolos planos a los dos lados, y tiene su propio hueso para mecerse con el viento.

  FLORA_ESCALA=2.3 FLORA_SEMILLA=51 python3 tools/flora/palmera.py <salida.fbx> [preview.png]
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
OUT = args[0] if args else "Palmera.fbx"
PREVIEW = args[1] if len(args) > 1 else None
TEX = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "assets", "textures", "flora")

HOJAS_PX = (64, 64)
FOLLAJE = [(0, 0, 32, 32), (32, 0, 32, 32), (0, 32, 32, 32), (32, 32, 32, 32)]  # medio, claro, oscuro, muy claro
CORTEZA_PX = (64, 64)

S = float(os.environ.get("FLORA_ESCALA", "2.3"))  # 2.3 = ~80 studs (diseño de 35)
r = random.Random(int(os.environ.get("FLORA_SEMILLA", "51")))
F.reset()

bark = bmesh.new()
bark_base = bmesh.new()
H = 31.0 * S

# --- tronco fino con una curva suave --------------------------------------------------------
bend = Vector((r.uniform(-1, 1), r.uniform(-1, 1), 0)).normalized() * r.uniform(1.0, 2.5) * S
pts = [Vector((0, 0, 0)) + bend * (i / 10) ** 2 + Vector((0, 0, H * i / 10)) for i in range(11)]
for i in range(10):
    a, b = pts[i], pts[i + 1]
    w = (1.6 - 0.04 * i) * S if i else 2.0 * S
    F.box(bark_base if i < 2 else bark, (a + b) / 2, b - a, (b - a).length + w * 0.3, w, w, None, r.uniform(-0.05, 0.05), r, atlas=CORTEZA_PX)
# base ensanchada (bulbo de raíces)
F.box(bark_base, Vector((0, 0, 1.0 * S)), Vector((0, 0, 1)), 2.0 * S, 3.2 * S, 3.2 * S, None, 0.4, r, atlas=CORTEZA_PX)
top = pts[-1]
# corona: nudo donde nacen las hojas
F.box(bark, top + Vector((0, 0, 0.8 * S)), Vector((0, 0, 1)), 2.2 * S, 2.4 * S, 2.4 * S, None, 0.3, r, atlas=CORTEZA_PX)

trunk = F.make_object("Palmera_Tronco", bark, F.pixel_mat("PalmeraCorteza", os.path.join(TEX, "palmera_corteza.png")), smooth=False)
trunk_base = F.make_object("Palmera_TroncoBase", bark_base, F.pixel_mat("PalmeraCortezaBase", os.path.join(TEX, "palmera_corteza_base.png")), smooth=False)

# --- frondas --------------------------------------------------------------------------------
bm = bmesh.new()
weights = []
bones = [("Raiz", (0, 0, 0), (0, 0, 3), None)]
N = 14
crown = top + Vector((0, 0, 1.4 * S))
for k in range(N):
    bone = f"Hojas_{k + 1}"
    yaw = k / N * math.tau + r.uniform(-0.15, 0.15)
    out = Vector((math.cos(yaw), math.sin(yaw), 0))
    side = Vector((-out.y, out.x, 0))
    length = r.uniform(15, 19) * S
    # unas pocas apuntan hacia arriba (hojas nuevas), la mayoría se arquea y cae
    up0 = 0.9 if k % 5 == 0 else r.uniform(0.25, 0.55)
    steps = 10
    prev = crown
    pts_f = [crown]
    for i in range(1, steps + 1):
        t = i / steps
        # parábola: sube al principio y cae hacia la punta
        dz = (up0 - 1.9 * t * t - 0.3 * t) * length / steps
        p = prev + out * (length / steps) * (1 - 0.3 * t) + Vector((0, 0, dz))
        pts_f.append(p)
        prev = p
    bones.append((bone, tuple(crown), tuple(pts_f[3]), "Raiz"))
    for i in range(steps):
        a, b = pts_f[i], pts_f[i + 1]
        t = i / steps
        F.box(bm, (a + b) / 2, b - a, (b - a).length + 0.3, 0.6 * S * (1 - 0.6 * t), 0.35 * S, FOLLAJE[2], 0, r, weights, bone, atlas=HOJAS_PX)
        # folíolos a los dos lados: largos en el medio, cortos en la base y la punta
        if i == 0:
            continue
        leaf_len = (2.0 + 3.0 * math.sin(t * math.pi)) * S * 0.8
        for sub in (0.3, 0.8):  # dos folíolos por lado en cada tramo: más finos y más hojas
            q = a.lerp(b, sub)
            for sgn in (-1, 1):
                d = (side * sgn * 1.0 + Vector((0, 0, -0.9 - 0.4 * t)) + (b - a).normalized() * 0.45).normalized()
                c = q + d * leaf_len * 0.5
                tile = FOLLAJE[1] if (k + i) % 3 else FOLLAJE[0]
                F.box(bm, c, d, leaf_len, 0.55 * S, 0.18 * S, tile, 0, r, weights, bone, atlas=HOJAS_PX)
# dátiles / cocos: racimo bajo la corona (detalle)
for k in range(5):
    a = k / 5 * math.tau
    c = top + Vector((math.cos(a) * 1.4 * S, math.sin(a) * 1.4 * S, -0.6 * S))
    F.box(bm, c, Vector((1, 0, 0)), 1.1 * S, 1.1 * S, 1.1 * S, FOLLAJE[2], a, r, weights, "Raiz", atlas=HOJAS_PX)

print("CARAS_OCULTAS", F.cull_hidden(bm, weights))
bm.verts.index_update()
w_idx = [(v.index, b) for v, b in weights]
leaves = F.make_object("Palmera_Hojas", bm, F.pixel_mat("PalmeraHojas", os.path.join(TEX, "palmera_hojas.png")), smooth=False)
arm = F.make_armature("Palmera", bones)
F.skin(leaves, arm, w_idx)
trunk.parent = arm
trunk_base.parent = arm
print("ALTO", round(max(v.co.z for v in leaves.data.vertices), 1), "ANCHO", round(2 * max(math.hypot(v.co.x, v.co.y) for v in leaves.data.vertices), 1))
print("TRIS tronco", F.tri_count(trunk) + F.tri_count(trunk_base), "hojas", F.tri_count(leaves), "huesos", len(bones))
F.export_fbx(OUT)

if PREVIEW:
    import preview

    preview.add_musgo((18 * S, -10 * S, 0))
    preview.render(PREVIEW, target=Vector((0, 0, 40)), dist=200, height=34, angle=-0.25)
