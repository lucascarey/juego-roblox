"""Pino piñonero (Pinus pinea): tronco alto que se abre en varias ramas y copa en sombrilla.

  python3 tools/flora/pino_pinonero.py <salida.fbx> [preview.png]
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
TEX = os.path.join(ROOT, "assets", "textures", "flora")

r = random.Random(3)
F.reset()

H_SPLIT = 27.0  # altura donde el tronco se abre
CANOPY_Z = 38.0  # base de la copa
CANOPY_R = 27.0  # radio de la copa

# --- estructura de ramas -------------------------------------------------------------
def curve(p0, p1, bulge, steps, droop=0.0):
    p0, p1 = Vector(p0), Vector(p1)
    side = (p1 - p0).cross(Vector((0, 0, 1)))
    if side.length < 1e-3:
        side = Vector((1, 0, 0))
    side.normalize()
    out = []
    for i in range(steps + 1):
        t = i / steps
        p = p0.lerp(p1, t) + side * math.sin(t * math.pi) * bulge - Vector((0, 0, droop * math.sin(t * math.pi)))
        out.append(p)
    return out


branches = []
bones = [("Raiz", (0, 0, 0), (0, 0, 2), None)]

# tronco con leve inclinación y curva
trunk_top = Vector((1.6, 0.6, H_SPLIT))
tp = curve((0, 0, -0.5), trunk_top, 0.9, 10)
rad = [1.7 - 0.6 * (i / 10) ** 0.8 for i in range(11)]
rad[0] = 2.4  # base ensanchada
rad[1] = 1.95
tb = ["Tronco1" if i < 6 else "Tronco2" for i in range(11)]
branches.append(F.Branch(tp, rad, tb, 12))
bones += [
    ("Tronco1", (0, 0, 0.5), tuple(tp[5]), "Raiz"),
    ("Tronco2", tuple(tp[5]), tuple(trunk_top), "Tronco1"),
]

tips = []  # puntas finales donde nacen los racimos (pos, hueso)
N_LIMBS = 9
for li in range(N_LIMBS):
    a = li / N_LIMBS * math.tau + r.uniform(-0.3, 0.3)
    reach = r.uniform(0.3, 0.5) * CANOPY_R
    end = trunk_top + Vector((math.cos(a) * reach, math.sin(a) * reach, r.uniform(5, 10)))
    # nace dentro del tronco (sin "manga" visible) y se abre en curva
    start = trunk_top - Vector((0, 0, 3.5 - (li % 3) * 1.6)) + Vector((math.cos(a), math.sin(a), 0)) * 0.3
    pts = curve(start, end, r.uniform(-1.5, 1.5), 8)
    rr = [0.75 - 0.45 * (i / 8) for i in range(9)]
    bn = f"Rama{li + 1}"
    branches.append(F.Branch(pts, rr, bn, 8))
    bones.append((bn, tuple(pts[0]), tuple(end), "Tronco2"))
    # ramas secundarias hacia el borde de la copa
    for si in range(3):
        a2 = a + r.uniform(-0.8, 0.8)
        reach2 = r.uniform(0.6, 0.95) * CANOPY_R
        e2 = Vector((math.cos(a2) * reach2, math.sin(a2) * reach2, CANOPY_Z + r.uniform(-0.5, 1.5)))
        start = pts[r.randint(5, 7)]
        p2 = curve(start, e2, r.uniform(-1, 1), 5, droop=-2.0)
        r2 = [0.32 - 0.2 * (i / 5) for i in range(6)]
        bn2 = f"{bn}_{si + 1}"
        branches.append(F.Branch(p2, r2, bn2, 6))
        bones.append((bn2, tuple(start), tuple(e2), bn))
        tips.append((e2, bn2))
        # ramitas cortas
        for k in range(2):
            s3 = p2[r.randint(2, 4)]
            e3 = s3 + Vector((r.uniform(-4, 4), r.uniform(-4, 4), r.uniform(2, 4)))
            branches.append(F.Branch(curve(s3, e3, 0.4, 3), [0.25, 0.2, 0.15, 0.1], bn2, 5))
            tips.append((e3, bn2))
    tips.append((end, bn))


def lobes(a, z):
    # tronco lobulado con raíces marcadas en la base
    base = 1.0 + 0.07 * math.sin(a * 3 + z * 0.15) + 0.04 * math.sin(a * 7)
    if z < 3:
        base += 0.25 * (1 - z / 3) * max(0, math.sin(a * 4)) ** 2
    return base


# --- malla del tronco -------------------------------------------------------------
bm = bmesh.new()
w_bark = []
F.build_tubes(bm, branches, uv_scale=0.16, weights=w_bark, deform=lobes)
bm.verts.index_update()
w_bark_idx = [(v.index, b) for v, b in w_bark]
bark = F.make_object("PinoPinonero_Tronco", bm, F.image_mat("Corteza", os.path.join(TEX, "corteza_pino.png")))

# --- copa: planos de agujas --------------------------------------------------------
bm = bmesh.new()
w_leaf = []


def nearest_bone(p):
    return min(tips, key=lambda t: (t[0] - p).length)[1]


def lump(p):
    a = math.atan2(p.y, p.x)
    return 1 + 0.08 * math.sin(a * 5 + 1.3) + 0.06 * math.sin(a * 9 + 0.4) + 0.05 * math.sin(a * 13)


def in_canopy(p):
    # sombrilla: base casi plana, techo de domo achatado, borde con bultos tipo nube
    d = math.hypot(p.x, p.y) / (CANOPY_R * lump(p))
    if d > 1:
        return False
    top = CANOPY_Z + 2 + 7.5 * math.sqrt(max(0, 1 - d * d)) + 1.2 * math.sin(p.x * 0.35) * math.sin(p.y * 0.3)
    bot = CANOPY_Z - 1.5 + 2.5 * d * d
    return bot <= p.z <= top


count = 0
attempts = 0
while count < 650 and attempts < 20000:
    attempts += 1
    p = Vector((r.uniform(-CANOPY_R, CANOPY_R), r.uniform(-CANOPY_R, CANOPY_R), r.uniform(CANOPY_Z - 2, CANOPY_Z + 10)))
    if not in_canopy(p):
        continue
    # más densidad en la cáscara exterior (adentro no se ve)
    d = math.hypot(p.x, p.y) / CANOPY_R
    top = CANOPY_Z + 2 + 7.5 * math.sqrt(max(0, 1 - d * d))
    shell = min(top - p.z, abs(p.z - (CANOPY_Z - 1.5 + 2.5 * d * d)), (1 - d) * CANOPY_R)
    if shell > 2.5 and r.random() < 0.8:
        continue
    bone = nearest_bone(p)
    out = (p - Vector((0, 0, CANOPY_Z - 6))).normalized()
    n = (out * 0.6 + Vector((0, 0, 1)) * 0.7 + Vector((r.gauss(0, 0.3), r.gauss(0, 0.3), 0))).normalized()
    up = Vector((r.uniform(-1, 1), r.uniform(-1, 1), 0)).normalized() if r.random() < 0.9 else Vector((1, 0, 0))
    size = r.uniform(6.5, 9.5)
    # tono: oscuro abajo/adentro, claro arriba/afuera
    shade = (p.z - CANOPY_Z) / 10 + d * 0.4
    tile = 2 if shade < 0.35 else (0 if shade < 0.65 else (1 if r.random() < 0.6 else 3))
    F.card(bm, p, n, up, size, tile, w_leaf, bone, bend=0.5)
    # plano cruzado para dar volumen desde el costado
    n2 = up.cross(n).normalized()
    F.card(bm, p, n2, n, size * 0.85, tile, w_leaf, bone, bend=0.3)
    count += 1

bm.verts.index_update()
w_leaf_idx = [(v.index, b) for v, b in w_leaf]
leaves = F.make_object("PinoPinonero_Hojas", bm, F.image_mat("Agujas", os.path.join(TEX, "agujas_pino.png"), alpha=True))
# normales hacia afuera de la copa: iluminación suave tipo "volumen" en vez de plano por plano
for poly in leaves.data.polygons:
    poly.use_smooth = True
leaves.data.shade_smooth()

arm = F.make_armature("PinoPinonero", bones)
F.skin(bark, arm, w_bark_idx)
F.skin(leaves, arm, w_leaf_idx)
print("TRIS tronco", F.tri_count(bark), "hojas", F.tri_count(leaves), "huesos", len(bones))

# --- exportar -------------------------------------------------------------------------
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
