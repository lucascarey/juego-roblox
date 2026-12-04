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

TRUNK_H = 15.0
CANOPY_Z = 21.0  # base de la copa
CANOPY_R = 24.0

bm = bmesh.new()


def seg(a, b, w, tile, depth=None):
    d = b - a
    F.box(bm, (a + b) / 2, d, d.length + w * 0.45, w, (depth or w) * 0.95, tile, r.uniform(-0.1, 0.1), r)


# --- tronco macizo: muy ancho y acampanado en la base (como el dibujo) -----------------------
# capas apiladas que se angostan, cada una girada un poco para que no se vea como una columna
layers = [(0.0, 13.5), (2.0, 11.5), (4.5, 10.0), (7.5, 9.2), (10.5, 8.8), (13.0, 8.6)]
for i in range(len(layers) - 1):
    z0, w0 = layers[i]
    z1, w1 = layers[i + 1]
    tile = CORTEZA_OSCURA if z0 < 5 else CORTEZA
    a = Vector((0, 0, z0))
    b = Vector((0.15 * i, 0.1 * i, z1))
    F.box(bm, (a + b) / 2, b - a, z1 - z0 + 0.6, (w0 + w1) / 2, (w0 + w1) / 2 * 0.9, tile, i * 0.2, r)
# raíces que se abren sobre el suelo
for k in range(7):
    a = k / 7 * math.tau + 0.2
    d = Vector((math.cos(a), math.sin(a), 0))
    F.box(bm, d * 6.4 + Vector((0, 0, 0.9)), d + Vector((0, 0, 0.45)), 5.0, 3.0, 2.2, CORTEZA_OSCURA, 0, r)

# --- ramas gruesas que salen en abanico de la copa del tronco y se bifurcan una vez -------
top = Vector((0.75, 0.5, TRUNK_H))
tips = []
N = 13
for k in range(N):
    yaw = k / N * math.tau + r.uniform(-0.15, 0.15)
    out = Vector((math.cos(yaw), math.sin(yaw), 0))
    start = top + out * 2.5 - Vector((0, 0, 2.0))
    mid = top + out * r.uniform(8, 11) + Vector((0, 0, r.uniform(3.5, 5)))
    seg(start, mid, 3.0, CORTEZA)
    for j in range(2):
        y2 = yaw + (j - 0.5) * r.uniform(0.35, 0.6)
        o2 = Vector((math.cos(y2), math.sin(y2), 0))
        e = mid + o2 * r.uniform(5, 9) + Vector((0, 0, r.uniform(2.5, 4)))
        seg(mid, e, 1.9, CORTEZA)
        tips.append(e)
# rama central que sube recta
seg(top, top + Vector((0, 0, 7)), 4.5, CORTEZA)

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
    topz = CANOPY_Z + 3 + 9.0 * math.sqrt(max(0.0, 1 - d**2.5))
    botz = CANOPY_Z - 0.5 + 1.5 * d * d
    return topz, botz


placed = 0
tries = 0
while placed < 460 and tries < 30000:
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

    preview.render(PREVIEW, target=Vector((0, 0, 16)), dist=95, height=14, angle=-0.25)
