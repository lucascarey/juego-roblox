"""Higuera de raíces colgantes (tipo banyan / ombú gigante) en bloques: tronco grueso de varios
fustes soldados, ramas maestras casi horizontales muy largas, copa ancha de varias lomas y muchas
raíces aéreas que cuelgan de las ramas hasta el suelo. Estilo de las criaturas (cajas rígidas,
4 px/stud, sin suavizar). Las raíces son de madera: no se mueven.

  FLORA_ESCALA=2.35 FLORA_SEMILLA=31 python3 tools/flora/higuera.py <salida.fbx> [preview.png]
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
OUT = args[0] if args else "Higuera.fbx"
PREVIEW = args[1] if len(args) > 1 else None
TEX = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "assets", "textures", "flora")

HOJAS_PX = (64, 64)
FOLLAJE = [(0, 0, 32, 32), (32, 0, 32, 32), (0, 32, 32, 32), (32, 32, 32, 32)]  # medio, claro, oscuro, muy claro
CORTEZA_PX = (64, 64)

S = float(os.environ.get("FLORA_ESCALA", "2.35"))  # 2.35 = ~80 studs de alto (diseño de 34)
r = random.Random(int(os.environ.get("FLORA_SEMILLA", "31")))
F.reset()

TRUNK_H = 15.0 * S
CANOPY_Z = 17.0 * S
CANOPY_TOP = 34.0 * S
CANOPY_R = 30.0 * S

bark = bmesh.new()
bark_base = bmesh.new()


def seg(a, b, w, base=False, depth=None):
    d = b - a
    F.box(bark_base if base else bark, (a + b) / 2, d, d.length + w * 0.4, w, (depth or w) * 0.95, None, r.uniform(-0.08, 0.08), r, atlas=CORTEZA_PX)


# --- tronco: 4 fustes gruesos soldados que suben juntos -----------------------------------------
for k in range(4):
    a = k / 4 * math.tau + 0.3
    off = Vector((math.cos(a), math.sin(a), 0)) * 1.6 * S
    lean = Vector((math.cos(a), math.sin(a), 0)) * 0.6 * S
    seg(off + Vector((0, 0, -0.5 * S)), off + lean + Vector((0, 0, 6 * S)), 5.2 * S, base=True)
    seg(off + lean + Vector((0, 0, 5.5 * S)), off + lean * 1.6 + Vector((0, 0, TRUNK_H)), 4.4 * S)
# contrafuertes en la base
for k in range(6):
    a = k / 6 * math.tau
    d = Vector((math.cos(a), math.sin(a), 0))
    F.box(bark_base, d * 4.6 * S + Vector((0, 0, 0.8 * S)), d + Vector((0, 0, 0.4)), 4.5 * S, 2.2 * S, 1.8 * S, None, 0, r, atlas=CORTEZA_PX)

# --- ramas maestras casi horizontales -------------------------------------------------------------
lobes = []  # centros de las lomas de la copa
root_spots = []  # puntos de donde cuelgan raíces aéreas
N = 7
for k in range(N):
    yaw = k / N * math.tau + r.uniform(-0.2, 0.2)
    out = Vector((math.cos(yaw), math.sin(yaw), 0))
    p0 = Vector((0, 0, TRUNK_H - 1.5 * S)) + out * 1.5 * S
    reach = r.uniform(0.62, 0.8) * CANOPY_R
    p1 = p0 + out * reach * 0.45 + Vector((0, 0, 3.0 * S))
    p2 = p0 + out * reach + Vector((0, 0, r.uniform(2.5, 4.5) * S))
    seg(p0, p1, 2.6 * S)
    seg(p1, p2, 1.8 * S)
    # ramitas secundarias que suben hacia la copa
    for j in range(2):
        q = p1.lerp(p2, r.uniform(0.3, 0.9))
        side = Vector((-out.y, out.x, 0)) * (1 if j else -1)
        e = q + side * r.uniform(4, 8) * S + Vector((0, 0, r.uniform(4, 7) * S))
        seg(q, e, 1.0 * S)
    lobes.append((p2 + Vector((0, 0, 7 * S)), r.uniform(0.34, 0.44) * CANOPY_R))
    for t in (0.35, 0.55, 0.75, 0.95):
        root_spots.append(p1.lerp(p2, t) if t > 0.45 else p0.lerp(p1, t * 2))
lobes.append((Vector((0, 0, CANOPY_Z + 10 * S)), 0.42 * CANOPY_R))

# --- raíces aéreas: cuelgan rectas hasta el suelo (las gruesas ya se hicieron pilares) ------------
for p in root_spots:
    for _ in range(1 if r.random() < 0.7 else 2):
        top = p + Vector((r.uniform(-2, 2) * S, r.uniform(-2, 2) * S, 0))
        thick = r.random() < 0.12
        w = (r.uniform(0.9, 1.2) if thick else r.uniform(0.3, 0.45)) * S
        # algunas finas no llegan al suelo: cuelgan a medio camino
        bottom_z = 0.0 if (thick or r.random() < 0.65) else top.z * r.uniform(0.3, 0.6)
        seg(Vector((top.x, top.y, bottom_z)), top, w, base=bottom_z < 1)

trunk = F.make_object("Higuera_Tronco", bark, F.pixel_mat("HigueraCorteza", os.path.join(TEX, "higuera_corteza.png")), smooth=False)
trunk_base = F.make_object("Higuera_TroncoBase", bark_base, F.pixel_mat("HigueraCortezaBase", os.path.join(TEX, "higuera_corteza_base.png")), smooth=False)

# --- copa: varias lomas (una por rama maestra) --------------------------------------------------
bm = bmesh.new()
weights = []
bones = [("Raiz", (0, 0, 0), (0, 0, 3), None)]
for i, (c, rad) in enumerate(lobes):
    bones.append((f"Hojas_{i + 1}", tuple(c), tuple(c + Vector((0, 0, 6))), "Raiz"))


def bone_for(p):
    best = min(range(len(lobes)), key=lambda i: (lobes[i][0] - p).length / lobes[i][1])
    return f"Hojas_{best + 1}"


def leafbox(p, ax, ln, w, dp, tile, roll=0.0):
    F.box(bm, p, ax, ln, w, dp, tile, roll, r, weights, bone_for(p), atlas=HOJAS_PX)


def surface_point():
    """Punto en la cáscara de la unión de lomas (elipsoides achatados)."""
    c, rad = r.choice(lobes)
    while True:
        v = Vector((r.gauss(0, 1), r.gauss(0, 1), r.gauss(0, 1)))
        if v.length > 1e-3:
            break
    v.normalize()
    if v.z < -0.35:  # panza casi plana
        v.z = -0.35
        v.normalize()
    p = c + Vector((v.x * rad, v.y * rad, v.z * rad * 0.62))
    # descartar puntos que quedan adentro de otra loma (no se ven)
    for c2, r2 in lobes:
        if (c2, r2) is (c, rad):
            continue
        q = p - c2
        if (q.x**2 + q.y**2) / (r2 * 0.92) ** 2 + q.z**2 / (r2 * 0.62 * 0.92) ** 2 < 1:
            return None
    return p, v


placed = 0
tries = 0
while placed < 1050 and tries < 80000:
    tries += 1
    sp = surface_point()
    if not sp:
        continue
    p, n = sp
    p -= n * r.uniform(0.8, 2.0)
    size = r.uniform(5.0, 8.0)
    if n.z < -0.2:
        tile = FOLLAJE[2]
    elif n.z > 0.6:
        tile = FOLLAJE[3] if r.random() < 0.45 else FOLLAJE[1]
    else:
        tile = FOLLAJE[0] if r.random() < 0.65 else FOLLAJE[1]
    yaw = r.choice((0.0, math.pi / 2)) + r.uniform(-0.35, 0.35)
    ax = Vector((math.cos(yaw), math.sin(yaw), r.uniform(-0.15, 0.15)))
    leafbox(p, ax, size, size * r.uniform(0.8, 1.05), size * r.uniform(0.55, 0.8), tile)
    placed += 1

# sub-capa oscura bajo la cáscara: tapa los huecos por los que se vería el cielo
filled = 0
while filled < 330:
    sp = surface_point()
    if not sp:
        continue
    p, n = sp
    leafbox(p - n * 4.5, Vector((1, 0, 0)), 8.0, 8.0, 6.0, FOLLAJE[2], r.uniform(0, 1.5))
    filled += 1

bm.verts.index_update()
w_idx = [(v.index, b) for v, b in weights]
leaves = F.make_object("Higuera_Hojas", bm, F.pixel_mat("HigueraHojas", os.path.join(TEX, "higuera_hojas.png")), smooth=False)

arm = F.make_armature("Higuera", bones)
F.skin(leaves, arm, w_idx)
trunk.parent = arm
trunk_base.parent = arm
print("ALTO", round(max(v.co.z for v in leaves.data.vertices), 1), "ANCHO", round(2 * max(math.hypot(v.co.x, v.co.y) for v in leaves.data.vertices), 1))
print("TRIS tronco", F.tri_count(trunk) + F.tri_count(trunk_base), "hojas", F.tri_count(leaves), "huesos", len(bones))
F.export_fbx(OUT)

if PREVIEW:
    import preview

    preview.add_musgo((CANOPY_R * 0.75, -CANOPY_R * 0.75, 0))
    preview.render(PREVIEW, target=Vector((0, 0, 32)), dist=300, height=40, angle=-0.25)
