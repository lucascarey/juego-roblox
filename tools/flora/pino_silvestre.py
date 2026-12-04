"""Pino silvestre en bloques: tronco alto, recto y fino, marrón oscuro abajo y naranja arriba, con
muñones de ramas secas en la parte baja. Desde algo más de un tercio de la altura salen ramas finas
que suben un poco y terminan en nubes de follaje planas e irregulares, más anchas a media altura y
más chicas hacia la punta. Estilo de las criaturas (cajas, 4 px/stud).

  FLORA_ESCALA=2.3 FLORA_SEMILLA=72 python3 tools/flora/pino_silvestre.py <salida.fbx> [preview.png]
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
OUT = args[0] if args else "PinoSilvestre.fbx"
PREVIEW = args[1] if len(args) > 1 else None
TEX = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "assets", "textures", "flora")

HOJAS_PX = (64, 64)
FOLLAJE = [(0, 0, 32, 32), (32, 0, 32, 32), (0, 32, 32, 32), (32, 32, 32, 32)]  # medio, claro, oscuro, muy claro
CORTEZA_PX = (64, 64)

S = float(os.environ.get("FLORA_ESCALA", "2.3"))  # diseño de 40 studs
r = random.Random(int(os.environ.get("FLORA_SEMILLA", "72")))
F.reset()

TRUNK_H = 38.0
DARK_TO = 0.30  # hasta acá la corteza es oscura

bark = bmesh.new()
bark_base = bmesh.new()


def seg(a, b, w, base=False):
    d = b - a
    F.box(bark_base if base else bark, (a + b) / 2, d, d.length + w * 0.45, w, w * 0.92, None, r.uniform(-0.1, 0.1), r, atlas=CORTEZA_PX)


# --- tronco: recto con un leve zigzag, fino ---------------------------------------------------
n = 12
tp = [Vector((0, 0, 0))]
drift = Vector((0, 0, 0))
for i in range(1, n + 1):
    drift += Vector((r.uniform(-0.25, 0.25), r.uniform(-0.25, 0.25), 0)) * S
    tp.append(Vector((drift.x, drift.y, TRUNK_H * S * i / n)))
for i in range(n):
    t = i / n
    w = (2.5 - 1.8 * t**0.9) * S
    seg(tp[i], tp[i + 1], w, base=t < DARK_TO)
# pie apenas ensanchado
for k in range(4):
    a = k / 4 * math.tau + r.uniform(0, 0.6)
    d = Vector((math.cos(a), math.sin(a), 0))
    F.box(bark_base, d * 1.5 * S + Vector((0, 0, 0.5 * S)), d + Vector((0, 0, 0.6)), 2.4 * S, 1.2 * S, 1.1 * S, None, 0, r, atlas=CORTEZA_PX)


def trunk_at(z):
    t = min(max(z / (TRUNK_H * S), 0), 1) * n
    i = min(int(t), n - 1)
    return tp[i].lerp(tp[i + 1], t - i)


# muñones de ramas secas abajo (como en el dibujo)
for _ in range(4):
    z = r.uniform(0.2, 0.4) * TRUNK_H * S
    a = r.uniform(0, math.tau)
    b = trunk_at(z)
    seg(b, b + Vector((math.cos(a) * 2.2 * S, math.sin(a) * 2.2 * S, 1.0 * S)), 0.45 * S, base=z < DARK_TO * TRUNK_H * S)

# --- ramas con nubes de follaje -----------------------------------------------------------------
clouds = []  # (centro, radio x, radio y, grosor)
z0 = 0.33 * TRUNK_H
k = 0
yaw = r.uniform(0, math.tau)
z = z0
while z < TRUNK_H - 2:
    t = (z - z0) / (TRUNK_H - z0)  # 0 abajo de la copa, 1 arriba
    # alcance: crece hasta 1/3 de la copa y después se achica hacia la punta
    reach = (2.5 + 7.5 * (1 - t) ** 0.9) * r.uniform(0.75, 1.15)
    yaw += r.uniform(2.0, 2.6)  # ~137°: las ramas se reparten alrededor
    base = trunk_at(z * S)
    out = Vector((math.cos(yaw), math.sin(yaw), 0))
    rise = r.uniform(0.5, 2.5) - 1.5 * (1 - t)  # las de abajo caen un poco
    end = base + out * reach * S + Vector((0, 0, rise * S))
    mid = base.lerp(end, 0.45) + Vector((0, 0, rise * 0.45 * S))
    w = (0.75 - 0.35 * t) * S
    seg(base, mid, w)
    seg(mid, end, w * 0.7)
    rad = (3.0 + 2.2 * (1 - t)) * r.uniform(0.85, 1.15)
    clouds.append((end - out * rad * 0.35 * S + Vector((0, 0, 0.6 * S)), rad * 1.3 * S, rad * 0.6 * S, 1.6 * S, yaw))
    # nube secundaria más chica a mitad de rama, en las ramas largas
    if reach > 6.5:
        q = base.lerp(end, 0.55)
        clouds.append((q + Vector((0, 0, 1.0 * S)), rad * 0.7 * S, rad * 0.4 * S, 1.4 * S, yaw))
    k += 1
    z += r.uniform(1.1, 1.8)
# punta
top = tp[-1]
clouds.append((top + Vector((0, 0, 0.3 * S)), 3.4 * S, 2.8 * S, 2.0 * S, 0.0))
clouds.append((top + Vector((0, 0, 2.4 * S)), 2.0 * S, 1.7 * S, 1.6 * S, 0.7))

trunk = F.make_object("PinoSilvestre_Tronco", bark, F.pixel_mat("SilvestreCorteza", os.path.join(TEX, "silvestre_corteza.png")), smooth=False)
trunk_base = F.make_object("PinoSilvestre_TroncoBase", bark_base, F.pixel_mat("SilvestreCortezaBase", os.path.join(TEX, "silvestre_corteza_base.png")), smooth=False)

# --- nubes: elipses achatadas de cubos, claras arriba y oscuras abajo --------------------------
bm = bmesh.new()
weights = []
bones = [("Raiz", (0, 0, 0), (0, 0, 3), None)]
for i, (c, *_rest) in enumerate(clouds):
    bones.append((f"Hojas_{i + 1}", tuple(c), tuple(c + Vector((0, 0, 4))), "Raiz"))

for i, (c, rx, ry, th, yw) in enumerate(clouds):
    bone = f"Hojas_{i + 1}"
    ax = Vector((math.cos(yw), math.sin(yw), 0))
    ay = Vector((-ax.y, ax.x, 0))
    cnt = int(rx * ry / 3.6) + 3
    for _ in range(cnt):
        a = r.uniform(0, math.tau)
        d = math.sqrt(r.random())
        edge = 1 + 0.18 * math.sin(a * 4 + i) + 0.1 * math.sin(a * 7 + i * 3)
        p = c + ax * math.cos(a) * d * rx * edge + ay * math.sin(a) * d * ry * edge
        p.z += th * (1 - d * d) * r.uniform(0.2, 0.9)
        size = r.uniform(3.0, 5.0)
        tile = FOLLAJE[r.choice((1, 3))] if r.random() < 0.4 else FOLLAJE[0]
        byaw = yw + r.choice((0.0, math.pi / 2)) + r.uniform(-0.3, 0.3)
        F.box(bm, p, Vector((math.cos(byaw), math.sin(byaw), 0)), size, size * r.uniform(0.8, 1.0), th * r.uniform(0.55, 0.9), tile, 0, r, weights, bone, atlas=HOJAS_PX)
    # panza oscura
    for _ in range(max(2, int(rx * ry / 16))):
        a = r.uniform(0, math.tau)
        d = math.sqrt(r.random()) * 0.7
        p = c + ax * math.cos(a) * d * rx + ay * math.sin(a) * d * ry + Vector((0, 0, -th * 0.35))
        F.box(bm, p, ax, min(8.0, rx * 1.2), min(7.0, ry * 1.2), th * 0.7, FOLLAJE[2], r.uniform(-0.4, 0.4), r, weights, bone, atlas=HOJAS_PX)

bm.verts.index_update()
w_idx = [(v.index, b) for v, b in weights]
leaves = F.make_object("PinoSilvestre_Hojas", bm, F.pixel_mat("SilvestreHojas", os.path.join(TEX, "silvestre_hojas.png")), smooth=False)

arm = F.make_armature("PinoSilvestre", bones)
F.skin(leaves, arm, w_idx)
trunk.parent = arm
trunk_base.parent = arm
print("ALTO", round(max(v.co.z for v in leaves.data.vertices), 1), "ANCHO", round(2 * max(math.hypot(v.co.x, v.co.y) for v in leaves.data.vertices), 1))
print("TRIS tronco", F.tri_count(trunk) + F.tri_count(trunk_base), "hojas", F.tri_count(leaves), "huesos", len(bones))
F.export_fbx(OUT)

if PREVIEW:
    import preview

    preview.add_musgo((16 * S, -10 * S, 0))
    preview.render(PREVIEW, target=Vector((0, 0, 21 * S)), dist=110 * S, height=16 * S, angle=-0.25)
