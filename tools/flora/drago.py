"""Drago (Dracaena draco) en bloques: tronco grueso y corto que se bifurca una y otra vez en
ramas que suben y se abren, y una copa densa en forma de hongo/sombrilla con penachos de hojas
puntiagudas en el borde. Mismo estilo que las criaturas (cajas rígidas + atlas pixelado).

  python3 tools/flora/drago.py <salida.fbx> [preview.png]

Salida: Drago_Tronco (estático) + Drago_Hojas (cubos y hojas pesados a huesos Hojas_N).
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
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..")
ATLAS = os.path.join(ROOT, "assets", "textures", "flora", "drago_atlas.png")

FOLLAJE = [(0, 0, 32, 32), (32, 0, 32, 32), (0, 32, 32, 32), (32, 32, 32, 32)]
CORTEZA = (64, 0, 64, 32)
CORTEZA_OSCURA = (64, 32, 64, 32)

r = random.Random(21)
F.reset()

TRUNK_H = 11.0
CANOPY_Z = 24.0  # base de la copa
CANOPY_R = 20.0

bm = bmesh.new()


def seg(a, b, w, tile):
    d = b - a
    F.box(bm, (a + b) / 2, d, d.length + w * 0.45, w, w * 0.95, tile, r.uniform(-0.1, 0.1), r)


# --- tronco grueso y corto, con base ensanchada --------------------------------------------
base = Vector((0, 0, 0))
top = Vector((0.4, 0.2, TRUNK_H))
n = 4
prev = base
for i in range(1, n + 1):
    p = base.lerp(top, i / n)
    seg(prev, p, 5.2 - i * 0.35, CORTEZA_OSCURA if i <= 2 else CORTEZA)
    prev = p
for k in range(5):
    a = k / 5 * math.tau + 0.3
    d = Vector((math.cos(a), math.sin(a), 0))
    F.box(bm, d * 2.9 + Vector((0, 0, 0.8)), d + Vector((0, 0, 0.5)), 3.6, 2.0, 1.8, CORTEZA_OSCURA, 0, r)

# --- bifurcación dicotómica: cada rama se parte en 2 (a veces 3) que suben y se abran ------
tips = []


def fork(start, direction, length, width, depth):
    end = start + direction.normalized() * length
    # no pasar el techo de la copa
    if end.z > CANOPY_Z + 2:
        end.z = CANOPY_Z + 2
    seg(start, end, width, CORTEZA)
    if depth == 0:
        tips.append(end)
        return
    kids = 3 if (depth == 3 and r.random() < 0.5) else 2
    yaw0 = r.uniform(0, math.tau)
    for k in range(kids):
        yaw = yaw0 + k / kids * math.tau + r.uniform(-0.3, 0.3)
        # se abren hacia afuera pero siguen subiendo (forma de copa de hongo)
        spread = 0.95 + 0.2 * (4 - depth)
        nd = Vector((math.cos(yaw) * spread, math.sin(yaw) * spread, 1.0))
        nd = (nd + direction.normalized() * 0.35).normalized()
        fork(end, nd, length * r.uniform(0.95, 1.1), width * 0.74, depth - 1)


fork(top - Vector((0, 0, 1.0)), Vector((0, 0, 1)), 4.2, 3.4, 4)

bm.verts.index_update()
mat = F.image_mat("DragoAtlas", ATLAS)
mat.node_tree.nodes["Image Texture"].interpolation = "Closest"
trunk = F.make_object("Drago_Tronco", bm, mat, smooth=False)
print("PUNTAS", len(tips))

# --- copa: hongo achatado de cubos + penachos de hojas puntiagudas -------------------------
bm = bmesh.new()
weights = []
N_SECT = 8
bones = [("Raiz", (0, 0, 0), (0, 0, 3), None)]
for s in range(N_SECT):
    a = (s + 0.5) / N_SECT * math.tau
    h = Vector((math.cos(a) * CANOPY_R * 0.5, math.sin(a) * CANOPY_R * 0.5, CANOPY_Z + 2))
    bones.append((f"Hojas_{s + 1}", tuple(h), tuple(h + Vector((0, 0, 4))), "Raiz"))
bones.append(("Hojas_Centro", (0, 0, CANOPY_Z + 4), (0, 0, CANOPY_Z + 8), "Raiz"))


def bone_for(p):
    if math.hypot(p.x, p.y) < CANOPY_R * 0.25:
        return "Hojas_Centro"
    a = math.atan2(p.y, p.x) % math.tau
    return f"Hojas_{int(a / math.tau * N_SECT) % N_SECT + 1}"


def shell(d):
    """Altura del techo y la panza de la copa a la distancia relativa d (0 centro, 1 borde)."""
    topz = CANOPY_Z + 2 + 9.5 * math.sqrt(max(0.0, 1 - d**2.2))
    botz = CANOPY_Z - 0.5 + 1.5 * d * d
    return topz, botz


placed = 0
tries = 0
while placed < 380 and tries < 30000:
    tries += 1
    d = math.sqrt(r.random())
    a = r.uniform(0, math.tau)
    topz, botz = shell(d)
    layer = r.random()
    if layer < 0.6:
        z = topz - r.uniform(0.8, 2.2)
    elif layer < 0.82:
        z = botz + r.uniform(0.3, 1.2)
    else:
        if d < 0.82:
            continue
        z = r.uniform(botz, topz)
    p = Vector((math.cos(a) * d * CANOPY_R, math.sin(a) * d * CANOPY_R, z))
    size = r.uniform(3.0, 5.0)
    if z < CANOPY_Z + 1:
        tile = FOLLAJE[2]
    elif z > CANOPY_Z + 8:
        tile = FOLLAJE[3] if r.random() < 0.5 else FOLLAJE[1]
    else:
        tile = FOLLAJE[0] if r.random() < 0.65 else FOLLAJE[1]
    yaw = r.choice((0.0, math.pi / 2)) + r.uniform(-0.35, 0.35)
    ax = Vector((math.cos(yaw), math.sin(yaw), r.uniform(-0.12, 0.12)))
    F.box(bm, p, ax, size, size * r.uniform(0.8, 1.1), size * r.uniform(0.55, 0.8), tile, 0, r, weights, bone_for(p))
    placed += 1

# núcleo oscuro para que no se vea a través
for ring, cnt in ((0.0, 1), (0.45, 6), (0.75, 10)):
    for k in range(cnt):
        a = k / max(cnt, 1) * math.tau + ring
        c = Vector((math.cos(a) * ring * CANOPY_R, math.sin(a) * ring * CANOPY_R, CANOPY_Z + 2.5 + (1 - ring) * 2))
        sz = CANOPY_R * (0.6 if ring == 0 else 0.32)
        F.box(bm, c, Vector((math.cos(a), math.sin(a), 0)), sz, sz, 5.0 - ring * 2.5, FOLLAJE[2], 0, r, weights, bone_for(c))

# penachos: hojas largas y finas (cajas planas) que salen en abanico en el borde y el techo,
# el rasgo que hace reconocible al drago
for k in range(60):
    a = r.uniform(0, math.tau)
    d = r.uniform(0.85, 1.0)
    topz, botz = shell(d)
    root = Vector((math.cos(a) * d * CANOPY_R, math.sin(a) * d * CANOPY_R, r.uniform(botz + 0.5, topz - 0.5)))
    out = Vector((math.cos(a), math.sin(a), r.uniform(0.1, 0.9))).normalized()
    ln = r.uniform(2.2, 3.2)
    tile = FOLLAJE[r.choice((0, 1, 2))]
    F.box(bm, root + out * (ln * 0.4), out, ln, 0.9, 0.3, tile, r.uniform(-0.8, 0.8), r, weights, bone_for(root))

bm.verts.index_update()
w_idx = [(v.index, b) for v, b in weights]
leaves = F.make_object("Drago_Hojas", bm, mat, smooth=False)

arm = F.make_armature("Drago", bones)
F.skin(leaves, arm, w_idx)
trunk.parent = arm
print("TRIS tronco", F.tri_count(trunk), "hojas", F.tri_count(leaves), "huesos", len(bones))

os.makedirs(os.path.dirname(os.path.abspath(OUT)), exist_ok=True)
bpy.ops.object.select_all(action="SELECT")
bpy.ops.export_scene.fbx(
    filepath=OUT,
    use_selection=True,
    add_leaf_bones=False,
    axis_forward="-Z",
    axis_up="Y",
    apply_unit_scale=True,
    path_mode="COPY",
    embed_textures=False,
)

if PREVIEW:
    import preview

    preview.render(PREVIEW, target=Vector((0, 0, 16)), dist=85, height=16, angle=-0.25)
