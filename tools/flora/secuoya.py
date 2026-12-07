"""Secuoya en bloques: el árbol más alto del mapa. Tronco recto, muy grueso y rojizo, acampanado en
la base; copa columnar de racimos densos que empieza a un tercio de la altura y termina redondeada.
Ramas cortas casi horizontales asoman bajo los racimos. Estilo de las criaturas (cajas, 4 px/stud).

  FLORA_ESCALA=3.0 FLORA_SEMILLA=61 python3 tools/flora/secuoya.py <salida.fbx> [preview.png]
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
OUT = args[0] if args else "Secuoya.fbx"
PREVIEW = args[1] if len(args) > 1 else None
TEX = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "assets", "textures", "flora")

HOJAS_PX = (64, 64)
FOLLAJE = [(0, 0, 32, 32), (32, 0, 32, 32), (0, 32, 32, 32), (32, 32, 32, 32)]  # medio, claro, oscuro, muy claro
CORTEZA_PX = (64, 64)

S = float(os.environ.get("FLORA_ESCALA", "3.0"))  # 3.0 = ~140 studs (diseño de 47)
r = random.Random(int(os.environ.get("FLORA_SEMILLA", "61")))
F.reset()

H = 46.0 * S
CROWN_Z0 = 14.0 * S  # empieza la copa
CROWN_R = 7.5 * S

bark = bmesh.new()
bark_base = bmesh.new()

# --- tronco recto, se angosta hacia arriba ---------------------------------------------------
n = 12
for i in range(n):
    z0 = H * 0.92 * i / n
    z1 = H * 0.92 * (i + 1) / n
    w = (4.6 - 3.6 * (i / n) ** 0.8) * S
    F.box(bark_base if i < 3 else bark, Vector((0, 0, (z0 + z1) / 2)), Vector((0, 0, 1)), z1 - z0 + 0.5, w, w, None, i * 0.25, r, atlas=CORTEZA_PX)
# base acampanada con contrafuertes
for k in range(6):
    a = k / 6 * math.tau + 0.2
    d = Vector((math.cos(a), math.sin(a), 0))
    F.box(bark_base, d * 3.0 * S + Vector((0, 0, 0.9 * S)), d + Vector((0, 0, 0.45)), 4.0 * S, 2.4 * S, 2.2 * S, None, 0, r, atlas=CORTEZA_PX)


def crown_r(z):
    """Radio de la copa a la altura z: columna que se angosta y termina redondeada."""
    t = (z - CROWN_Z0) / (H - CROWN_Z0)
    if t < 0 or t > 1:
        return 0.0
    base = 0.75 + 0.25 * math.sin(min(t * 4, 1) * math.pi / 2)  # se ensancha rápido al principio
    tip = math.sqrt(max(0.0, 1 - t**3))  # remate redondeado
    return CROWN_R * base * tip * (1 - 0.35 * t)


# ramas cortas casi horizontales que cargan los racimos
branch_tips = []
z = CROWN_Z0 - 1.0 * S
while z < H * 0.9:
    yaw = r.uniform(0, math.tau)
    out = Vector((math.cos(yaw), math.sin(yaw), 0))
    rad = crown_r(z + 1.5 * S) or CROWN_R * 0.7
    a = Vector((0, 0, z))
    b = a + out * rad * r.uniform(0.6, 0.85) + Vector((0, 0, r.uniform(-0.5, 1.5) * S))
    w = (0.55 - 0.25 * z / H) * S
    F.box(bark, (a + b) / 2, b - a, (b - a).length, w, w, None, 0, r, atlas=CORTEZA_PX)
    branch_tips.append(b)
    z += r.uniform(1.0, 1.6) * S

trunk = F.make_object("Secuoya_Tronco", bark, F.pixel_mat("SecuoyaCorteza", os.path.join(TEX, "secuoya_corteza.png")), smooth=False)
trunk_base = F.make_object("Secuoya_TroncoBase", bark_base, F.pixel_mat("SecuoyaCortezaBase", os.path.join(TEX, "secuoya_corteza_base.png")), smooth=False)

# --- copa: racimos en la superficie de la columna --------------------------------------------
bm = bmesh.new()
weights = []
bones = [("Raiz", (0, 0, 0), (0, 0, 3), None)]
LEVELS = 6
for i in range(LEVELS):
    zc = CROWN_Z0 + (H - CROWN_Z0) * (i + 0.5) / LEVELS
    bones.append((f"Hojas_{i + 1}", (0, 0, zc), (0, 0, zc + 6), "Raiz"))


def bone_for(p):
    i = int((p.z - CROWN_Z0) / (H - CROWN_Z0) * LEVELS)
    return f"Hojas_{min(max(i, 0), LEVELS - 1) + 1}"


def leafbox(p, ax, ln, w, dp, tile, roll=0.0):
    F.box(bm, p, ax, ln, w, dp, tile, roll, r, weights, bone_for(p), atlas=HOJAS_PX)


# racimos: grupos de cubos en cada punta de rama, con huecos entre ellos (se ve el tronco rojo)
for b in branch_tips:
    t = (b.z - CROWN_Z0) / (H - CROWN_Z0)
    cr = (3.2 + 1.2 * (1 - t)) * S
    for _ in range(int(26 + 12 * (1 - t))):
        off = Vector((r.gauss(0, 0.38), r.gauss(0, 0.38), r.gauss(0, 0.18))) * cr
        p = b + off + Vector((0, 0, 0.6 * S))
        size = r.uniform(4.0, 6.5)
        if off.z < -0.1 * cr:
            tile = FOLLAJE[2]
        elif off.z > 0.15 * cr or t > 0.75:
            tile = FOLLAJE[3] if r.random() < 0.4 else FOLLAJE[1]
        else:
            tile = FOLLAJE[0]
        yaw = math.atan2(b.y, b.x) + r.uniform(-0.4, 0.4)
        leafbox(p, Vector((math.cos(yaw), math.sin(yaw), 0)), size, size * r.uniform(0.8, 1.0), size * r.uniform(0.5, 0.75), tile)
    leafbox(b + Vector((0, 0, 0.2 * S)), Vector((b.x, b.y, 0)).normalized(), 8.0, 7.0, 4.0, FOLLAJE[2])
# núcleo: cubos sueltos (no anillos) pegados al tronco para que la columna se lea llena de lejos
for _ in range(60):
    z = r.uniform(CROWN_Z0 + 2 * S, H - 3 * S)
    rad = crown_r(z) * r.uniform(0.3, 0.62)
    a = r.uniform(0, math.tau)
    tile = FOLLAJE[2] if r.random() < 0.7 else FOLLAJE[0]
    yaw = a + r.uniform(-0.5, 0.5)
    leafbox(Vector((math.cos(a) * rad, math.sin(a) * rad, z)), Vector((math.cos(yaw), math.sin(yaw), 0)), 7.0, 6.5, r.uniform(4.0, 6.0), tile)
# remate de la punta
for _ in range(40):
    p = Vector((r.gauss(0, 1.6 * S), r.gauss(0, 1.6 * S), H - abs(r.gauss(0, 2.5 * S))))
    leafbox(p, Vector((1, 0, 0)), 5.0, 4.5, 3.5, FOLLAJE[1] if r.random() < 0.6 else FOLLAJE[3])

bm.verts.index_update()
w_idx = [(v.index, b) for v, b in weights]
leaves = F.make_object("Secuoya_Hojas", bm, F.pixel_mat("SecuoyaHojas", os.path.join(TEX, "secuoya_hojas.png")), smooth=False)
arm = F.make_armature("Secuoya", bones)
F.skin(leaves, arm, w_idx)
trunk.parent = arm
trunk_base.parent = arm
print("ALTO", round(max(v.co.z for v in leaves.data.vertices), 1), "ANCHO", round(2 * max(math.hypot(v.co.x, v.co.y) for v in leaves.data.vertices), 1))
print("TRIS tronco", F.tri_count(trunk) + F.tri_count(trunk_base), "hojas", F.tri_count(leaves), "huesos", len(bones))
F.export_fbx(OUT)

if PREVIEW:
    import preview

    preview.add_musgo((14 * S, -8 * S, 0))
    preview.render(PREVIEW, target=Vector((0, 0, 66)), dist=290, height=50, angle=-0.25)
