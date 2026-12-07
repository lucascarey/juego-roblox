"""Drago (Dracaena draco) en bloques: tronco macizo acampanado, ramas gruesas en abanico y copa
ancha de hongo con penachos de hojas en el borde. Mismo estilo que las criaturas (cajas rígidas,
4 px/stud, filtro sin suavizar).

Tamaño (Lucas 2026-12-04): 6-7 Musgos adultos de alto. Musgo adulto ~11 studs -> ~72 studs.

  python3 tools/flora/drago.py <salida.fbx> [preview.png]

Salida: Drago_Tronco + Drago_TroncoBase (estáticos, corteza que se repite) y Drago_Hojas
(cubos y hojas pesados a huesos Hojas_N para el viento).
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
OUT = args[0] if args else "Drago.fbx"
PREVIEW = args[1] if len(args) > 1 else None
TEX = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "assets", "textures", "flora")

HOJAS_PX = (64, 64)
FOLLAJE = [(0, 0, 32, 32), (32, 0, 32, 32), (0, 32, 32, 32), (32, 32, 32, 32)]  # medio, claro, oscuro, muy claro
CORTEZA_PX = (64, 64)

# variantes: cada árbol del mapa usa una de varias versiones con distinta forma (semilla) y altura
S = float(os.environ.get("FLORA_ESCALA", "2.2"))  # 2.2 = ~72 studs (diseño original de 33)
r = random.Random(int(os.environ.get("FLORA_SEMILLA", "21")))
F.reset()

TRUNK_H = 15.0 * S
CANOPY_Z = 21.0 * S
CANOPY_R = 24.0 * S

bark = bmesh.new()
bark_base = bmesh.new()


def seg(a, b, w, base=False):
    d = b - a
    F.box(bark_base if base else bark, (a + b) / 2, d, d.length + w * 0.45, w, w * 0.95, None, r.uniform(-0.1, 0.1), r, atlas=CORTEZA_PX)


# --- tronco macizo, acampanado en la base -----------------------------------------------------
layers = [(0.0, 13.5), (2.0, 11.5), (4.5, 10.0), (7.5, 9.2), (10.5, 8.8), (13.0, 8.6)]
for i in range(len(layers) - 1):
    z0, w0 = layers[i]
    z1, w1 = layers[i + 1]
    a = Vector((0, 0, z0 * S))
    b = Vector((0.15 * i * S, 0.1 * i * S, z1 * S))
    w = (w0 + w1) / 2 * S
    F.box(bark_base if z0 < 5 else bark, (a + b) / 2, b - a, (z1 - z0 + 0.6) * S, w, w * 0.9, None, r.uniform(-0.05, 0.05), r, atlas=CORTEZA_PX)
for k in range(7):
    a = k / 7 * math.tau + 0.2
    d = Vector((math.cos(a), math.sin(a), 0))
    F.raiz(bark_base, d, 3.9 * S, 6.25 * S, 3.0 * S, 1.87 * S, r, CORTEZA_PX)

# --- ramas gruesas en abanico, cada una se bifurca una vez --------------------------------------
top = Vector((0.75 * S, 0.5 * S, TRUNK_H))
N = 13
for k in range(N):
    yaw = k / N * math.tau + r.uniform(-0.15, 0.15)
    out = Vector((math.cos(yaw), math.sin(yaw), 0))
    start = top + out * 2.5 * S - Vector((0, 0, 2.0 * S))
    mid = top + out * r.uniform(8, 11) * S + Vector((0, 0, r.uniform(3.5, 5) * S))
    seg(start, mid, 3.0 * S)
    for j in range(2):
        y2 = yaw + (j - 0.5) * r.uniform(0.35, 0.6)
        o2 = Vector((math.cos(y2), math.sin(y2), 0))
        e = mid + o2 * r.uniform(5, 9) * S + Vector((0, 0, r.uniform(2.5, 4) * S))
        seg(mid, e, 1.9 * S)
seg(top, top + Vector((0, 0, 7 * S)), 4.5 * S)

trunk = F.make_object("Drago_Tronco", bark, F.pixel_mat("DragoCorteza", os.path.join(TEX, "drago_corteza.png")), smooth=False)
trunk_base = F.make_object("Drago_TroncoBase", bark_base, F.pixel_mat("DragoCortezaBase", os.path.join(TEX, "drago_corteza_base.png")), smooth=False)

# --- copa -------------------------------------------------------------------------------------
bm = bmesh.new()
weights = []
N_SECT = 10
bones = [("Raiz", (0, 0, 0), (0, 0, 3), None)]
for s in range(N_SECT):
    a = (s + 0.5) / N_SECT * math.tau
    h = Vector((math.cos(a) * CANOPY_R * 0.55, math.sin(a) * CANOPY_R * 0.55, CANOPY_Z + 2 * S))
    bones.append((f"Hojas_{s + 1}", tuple(h), tuple(h + Vector((0, 0, 6))), "Raiz"))
bones.append(("Hojas_Centro", (0, 0, CANOPY_Z + 4 * S), (0, 0, CANOPY_Z + 4 * S + 6), "Raiz"))


def bone_for(p):
    if math.hypot(p.x, p.y) < CANOPY_R * 0.25:
        return "Hojas_Centro"
    a = math.atan2(p.y, p.x) % math.tau
    return f"Hojas_{int(a / math.tau * N_SECT) % N_SECT + 1}"


def shell(d):
    topz = CANOPY_Z + (3 + 9.0 * math.sqrt(max(0.0, 1 - d**2.5))) * S
    botz = CANOPY_Z + (-0.5 + 1.5 * d * d) * S
    return topz, botz


def leafbox(p, ax, ln, w, dp, tile, roll=0.0):
    F.box(bm, p, ax, ln, w, dp, tile, roll, r, weights, bone_for(p), atlas=HOJAS_PX)


placed = 0
tries = 0
while placed < 1000 and tries < 60000:
    tries += 1
    d = math.sqrt(r.random())
    a = r.uniform(0, math.tau)
    topz, botz = shell(d)
    layer = r.random()
    if layer < 0.6:
        z = topz - r.uniform(1.2, 3.5)
    elif layer < 0.82:
        z = botz + r.uniform(0.5, 2.0)
    else:
        if d < 0.82:
            continue
        z = r.uniform(botz, topz)
    p = Vector((math.cos(a) * d * CANOPY_R, math.sin(a) * d * CANOPY_R, z))
    size = r.uniform(4.5, 7.5)
    if z < CANOPY_Z + 1 * S:
        tile = FOLLAJE[2]
    elif z > CANOPY_Z + 8 * S:
        tile = FOLLAJE[3] if r.random() < 0.5 else FOLLAJE[1]
    else:
        tile = FOLLAJE[0] if r.random() < 0.65 else FOLLAJE[1]
    yaw = r.choice((0.0, math.pi / 2)) + r.uniform(-0.35, 0.35)
    ax = Vector((math.cos(yaw), math.sin(yaw), r.uniform(-0.12, 0.12)))
    leafbox(p, ax, size, size * r.uniform(0.8, 1.05), size * r.uniform(0.55, 0.8), tile)
    placed += 1

# núcleo oscuro (tapa huecos): losas de 8 studs como máximo para no estirar los píxeles
for ring, cnt in ((0.0, 6), (0.3, 10), (0.55, 16), (0.78, 22)):
    for k in range(cnt):
        a = k / cnt * math.tau + ring * 3
        c = Vector((math.cos(a) * ring * CANOPY_R, math.sin(a) * ring * CANOPY_R, CANOPY_Z + (2.5 + (1 - ring) * 2) * S))
        leafbox(c, Vector((math.cos(a), math.sin(a), 0)), 8.0, 8.0, 7.0 - ring * 4, FOLLAJE[2])

# penachos de hojas finas en el borde (rasgo del drago)
for k in range(130):
    a = r.uniform(0, math.tau)
    d = r.uniform(0.85, 1.0)
    topz, botz = shell(d)
    root = Vector((math.cos(a) * d * CANOPY_R, math.sin(a) * d * CANOPY_R, r.uniform(botz + 1, topz - 1)))
    out = Vector((math.cos(a), math.sin(a), r.uniform(0.1, 0.9))).normalized()
    ln = r.uniform(3.5, 5.0)
    leafbox(root + out * (ln * 0.4), out, ln, 1.3, 0.45, FOLLAJE[r.choice((0, 1, 2))], r.uniform(-0.8, 0.8))

print("CARAS_OCULTAS", F.cull_hidden(bm, weights))
bm.verts.index_update()
w_idx = [(v.index, b) for v, b in weights]
leaves = F.make_object("Drago_Hojas", bm, F.pixel_mat("DragoHojas", os.path.join(TEX, "drago_hojas.png")), smooth=False)

arm = F.make_armature("Drago", bones)
F.skin(leaves, arm, w_idx)
trunk.parent = arm
trunk_base.parent = arm
print("ALTO", round(max((arm.matrix_world @ v.co).z for v in leaves.data.vertices), 1))
print("TRIS tronco", F.tri_count(trunk) + F.tri_count(trunk_base), "hojas", F.tri_count(leaves), "huesos", len(bones))
F.export_fbx(OUT)

if PREVIEW:
    import preview

    preview.add_musgo((CANOPY_R * 0.9, -CANOPY_R * 0.3, 0))
    preview.render(PREVIEW, target=Vector((0, 0, 34)), dist=210, height=30, angle=-0.25)
