"""Pino piñonero (Pinus pinea) en bloques: misma silueta que el dibujo de Lucas, construido con
cajas rígidas y textura pixelada (4 px/stud) como las criaturas.

  python3 tools/flora/pino_pinonero.py <salida.fbx> [preview.png]

Salida: PinoPinonero_Tronco (estático, sin huesos) + PinoPinonero_Hojas (cubos de follaje pesados
a huesos Hojas_N para el viento). El tronco y las ramas NO se mueven: son de madera.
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
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..")
ATLAS = os.path.join(ROOT, "assets", "textures", "flora", "pino_atlas.png")

# baldosas del atlas en píxeles (x, y, w, h)
FOLLAJE = [(0, 0, 32, 32), (32, 0, 32, 32), (0, 32, 32, 32), (32, 32, 32, 32)]  # medio, claro, oscuro, muy claro
CORTEZA = (64, 0, 64, 32)
CORTEZA_OSCURA = (64, 32, 64, 32)

r = random.Random(3)
F.reset()

H_SPLIT = 27.0
CANOPY_Z = 38.0
CANOPY_R = 27.0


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


bm = bmesh.new()


def chain(pts, widths, tile_fn, roll=0.0):
    """Cadena de cajas rígidas siguiendo los puntos (como los segmentos de cola de las criaturas).
    Cada caja se alarga un poco para que las uniones no dejen huecos."""
    for i in range(len(pts) - 1):
        a, b = pts[i], pts[i + 1]
        w = widths[i]
        seg = b - a
        F.box(bm, (a + b) / 2, seg, seg.length + w * 0.5, w, w * 0.92, tile_fn(i, a), roll + i * 0.12, r)


# --- tronco: cajas apiladas, más oscuro abajo como en el dibujo ---------------------------
trunk_top = Vector((1.6, 0.6, H_SPLIT))
tp = curve((0, 0, 0), trunk_top, 0.9, 9)
tw = [3.6, 3.1, 2.9, 2.75, 2.6, 2.5, 2.4, 2.3, 2.2]
chain(tp, tw, lambda i, p: CORTEZA_OSCURA if p.z < 10 else CORTEZA)
# raíces/base: cajas bajas alrededor del pie
for k in range(4):
    a = k * math.pi / 2 + 0.4
    d = Vector((math.cos(a), math.sin(a), 0))
    F.box(bm, d * 2.0 + Vector((0, 0, 0.7)), d + Vector((0, 0, 0.35)), 3.2, 1.6, 1.4, CORTEZA_OSCURA, 0, r)

# --- ramas: se abren en abanico y se bifurcan hasta el borde de la copa ---------------------
leaf_anchors = []  # puntos donde la rama toca la copa (para repartir huesos de hojas)
N_LIMBS = 9
for li in range(N_LIMBS):
    a = li / N_LIMBS * math.tau + r.uniform(-0.25, 0.25)
    reach = r.uniform(0.3, 0.5) * CANOPY_R
    start = trunk_top - Vector((0, 0, 3.0 - (li % 3) * 1.4))
    end = trunk_top + Vector((math.cos(a) * reach, math.sin(a) * reach, r.uniform(5, 9)))
    pts = curve(start, end, r.uniform(-1.5, 1.5), 4)
    chain(pts, [1.5, 1.3, 1.1, 0.95], lambda i, p: CORTEZA)
    for si in range(2):
        a2 = a + r.uniform(-0.7, 0.7)
        reach2 = r.uniform(0.6, 0.92) * CANOPY_R
        e2 = Vector((math.cos(a2) * reach2, math.sin(a2) * reach2, CANOPY_Z + r.uniform(-0.5, 1.0)))
        s2 = pts[r.randint(2, 3)]
        p2 = curve(s2, e2, r.uniform(-1, 1), 3, droop=-1.5)
        chain(p2, [0.8, 0.65, 0.5], lambda i, p: CORTEZA)
        leaf_anchors.append(e2)
    leaf_anchors.append(end)

bm.verts.index_update()
mat = F.image_mat("PinoAtlas", ATLAS)
mat.node_tree.nodes["Image Texture"].interpolation = "Closest"
trunk = F.make_object("PinoPinonero_Tronco", bm, mat, smooth=False)

# --- copa: cubos de follaje superpuestos (silueta de nube achatada) -----------------------
bm = bmesh.new()
weights = []


def lump(p):
    a = math.atan2(p.y, p.x)
    return 1 + 0.08 * math.sin(a * 5 + 1.3) + 0.06 * math.sin(a * 9 + 0.4) + 0.05 * math.sin(a * 13)


# huesos de hojas: uno por sector de la copa, todos colgando de la raíz (el tronco no se mueve)
N_SECT = 8
bones = [("Raiz", (0, 0, 0), (0, 0, 3), None)]
for s in range(N_SECT):
    a = (s + 0.5) / N_SECT * math.tau
    head = Vector((math.cos(a) * CANOPY_R * 0.45, math.sin(a) * CANOPY_R * 0.45, CANOPY_Z))
    bones.append((f"Hojas_{s + 1}", tuple(head), tuple(head + Vector((0, 0, 4))), "Raiz"))
bones.append(("Hojas_Centro", (0, 0, CANOPY_Z), (0, 0, CANOPY_Z + 4), "Raiz"))


def bone_for(p):
    if math.hypot(p.x, p.y) < CANOPY_R * 0.22:
        return "Hojas_Centro"
    a = math.atan2(p.y, p.x) % math.tau
    return f"Hojas_{int(a / math.tau * N_SECT) % N_SECT + 1}"


placed = 0
tries = 0
while placed < 380 and tries < 30000:
    tries += 1
    d = math.sqrt(r.random())  # reparto uniforme en el disco
    a = r.uniform(0, math.tau)
    p = Vector((math.cos(a) * d * CANOPY_R, math.sin(a) * d * CANOPY_R, 0))
    dd = d / lump(p)
    if dd > 1:
        continue
    top = CANOPY_Z + 2 + 6.5 * math.sqrt(max(0, 1 - dd * dd))
    bot = CANOPY_Z - 1.0 + 2.0 * dd * dd
    # sólo la cáscara: techo, borde y panza (adentro no se ve)
    layer = r.random()
    if layer < 0.55:
        p.z = top - r.uniform(1.0, 2.5)
    elif layer < 0.8:
        p.z = bot + r.uniform(0.5, 1.5)
    else:
        if dd < 0.8:
            continue
        p.z = r.uniform(bot, top)
    size = r.uniform(3.0, 5.5) * (0.8 if dd > 0.9 else 1.0)
    # tono: oscuro en la panza y el interior, claro arriba al sol
    if p.z < CANOPY_Z + 0.5:
        tile = FOLLAJE[2]
    elif p.z > CANOPY_Z + 5.5:
        tile = FOLLAJE[3] if r.random() < 0.5 else FOLLAJE[1]
    else:
        tile = FOLLAJE[0] if r.random() < 0.6 else FOLLAJE[1]
    yaw = r.choice((0.0, math.pi / 2)) + r.uniform(-0.35, 0.35)
    ax = Vector((math.cos(yaw), math.sin(yaw), r.uniform(-0.15, 0.15)))
    F.box(bm, p, ax, size, size * r.uniform(0.8, 1.1), size * r.uniform(0.55, 0.8), tile, r.uniform(-0.15, 0.15), r, weights, bone_for(p))
    placed += 1

# racimos colgando en las puntas de las ramas (unen ramas y copa)
for e in leaf_anchors:
    F.box(bm, e + Vector((0, 0, 0.4)), Vector((1, 0, 0)), 4.2, 4.0, 2.6, FOLLAJE[2], r.uniform(-0.3, 0.3), r, weights, bone_for(e))

# núcleo: losas oscuras que tapan los huecos de la copa vista desde abajo o de costado
for ring, n in ((0.0, 1), (0.45, 6), (0.75, 10)):
    for k in range(n):
        a = k / n * math.tau + ring
        c = Vector((math.cos(a) * ring * CANOPY_R, math.sin(a) * ring * CANOPY_R, CANOPY_Z + 2.2 - ring * 1.5))
        sz = CANOPY_R * (0.55 if ring == 0 else 0.32)
        F.box(bm, c, Vector((math.cos(a), math.sin(a), 0)), sz, sz, 4.0 - ring * 2, FOLLAJE[2], 0, r, weights, bone_for(c))

bm.verts.index_update()
w_idx = [(v.index, b) for v, b in weights]
leaves = F.make_object("PinoPinonero_Hojas", bm, mat, smooth=False)

arm = F.make_armature("PinoPinonero", bones)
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

    preview.render(PREVIEW, target=Vector((0, 0, 24)), dist=120, height=22, angle=-0.25)
