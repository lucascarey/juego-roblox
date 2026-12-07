"""Plantas del suelo en bloques (siluetas tomadas del pack de referencia, modeladas desde cero).
Cada hoja o fronda tiene su propio hueso "Tallo_N" con la cabeza en la base: el script del cliente
FloraViento las mece con el viento y las dobla hacia afuera cuando pasa una criatura (tag "Planta").

Tipos (FLORA_TIPO):
  platanera  hojas anchas y largas tipo banano que salen de un pie corto
  helecho    frondas arqueadas con folíolos a los dos lados
  aloe       mata baja de hojas gruesas y puntiagudas
  oreja      oreja de elefante: tallos largos y finos con hojas grandes en forma de corazón

  FLORA_TIPO=helecho FLORA_ESCALA=1 FLORA_SEMILLA=1 python3 tools/flora/plantas.py <salida.fbx> [preview.png]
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
OUT = args[0] if args else "Planta.fbx"
PREVIEW = args[1] if len(args) > 1 else None
TEX = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "assets", "textures", "flora")

PX = (64, 64)
MEDIO, CLARO, OSCURO, MUY_CLARO = (0, 0, 32, 32), (32, 0, 32, 32), (0, 32, 32, 32), (32, 32, 32, 32)

TIPO = os.environ.get("FLORA_TIPO", "platanera")
S = float(os.environ.get("FLORA_ESCALA", "1"))
r = random.Random(int(os.environ.get("FLORA_SEMILLA", "1")))
F.reset()

bm = bmesh.new()
weights = []
bones = [("Raiz", (0, 0, 0), (0, 0, 1), None)]


def new_bone(base, tip_dir):
    name = f"Tallo_{len(bones)}"
    bones.append((name, tuple(base), tuple(base + tip_dir.normalized() * 1.5 * S), "Raiz"))
    return name


def spine(base, yaw, pitch0, droop, length, steps):
    """Curva que sale con 'pitch0' (rad sobre la horizontal) y va cayendo 'droop' rad en total."""
    pts = [Vector(base)]
    for i in range(steps):
        t = (i + 0.5) / steps
        p = pitch0 - droop * t
        d = Vector((math.cos(yaw) * math.cos(p), math.sin(yaw) * math.cos(p), math.sin(p)))
        pts.append(pts[-1] + d * length / steps)
    return pts


def blade(pts, width_fn, thick, tile, bone, rib=None, roll=0.0):
    """Lámina plana hecha de cajas a lo largo de la curva; width_fn(t) da el ancho."""
    n = len(pts) - 1
    for i in range(n):
        a, b = pts[i], pts[i + 1]
        t = (i + 0.5) / n
        w = width_fn(t)
        if w <= 0.05:
            continue
        F.box(bm, (a + b) / 2, b - a, (b - a).length + 0.25 * S, w, thick, tile, roll, r, weights, bone, atlas=PX)
        if rib:  # nervio central más claro, apenas por encima
            up = (b - a).cross(Vector((0, 0, 1))).cross(b - a).normalized()
            F.box(bm, (a + b) / 2 + up * thick * 0.6, b - a, (b - a).length + 0.2 * S, 0.3 * S, thick * 0.6, rib, roll, r, weights, bone, atlas=PX)


def stem(pts, w, bone, tile=OSCURO):
    for i in range(len(pts) - 1):
        a, b = pts[i], pts[i + 1]
        F.box(bm, (a + b) / 2, b - a, (b - a).length + w * 0.5, w, w, tile, 0, r, weights, bone, atlas=PX)


if TIPO == "platanera":
    # pie corto y grueso, 6-8 hojas grandes que suben y se abren
    F.box(bm, Vector((0, 0, 1.2 * S)), Vector((0, 0, 1)), 2.4 * S, 1.6 * S, 1.6 * S, OSCURO, 0.3, r, weights, "Raiz", atlas=PX)
    n = r.randint(6, 8)
    for k in range(n):
        yaw = k / n * math.tau + r.uniform(-0.3, 0.3)
        base = Vector((math.cos(yaw) * 0.3 * S, math.sin(yaw) * 0.3 * S, r.uniform(0.6, 1.6) * S))
        young = k % 4 == 0
        pitch = r.uniform(1.15, 1.35) if young else r.uniform(0.75, 1.05)
        ln = r.uniform(10, 13) * S * (0.85 if young else 1)
        pts = spine(base, yaw, pitch, 0.2 if young else r.uniform(0.6, 1.0), ln, 9)
        bone = new_bone(base, pts[3] - base)
        # peciolo: el primer tramo es tallo, después la lámina
        stem(pts[:3], 0.45 * S, bone)
        maxw = r.uniform(3.6, 4.6) * S * (0.6 if young else 1)
        blade(pts[2:], lambda t, m=maxw: m * math.sin(math.pi * min(t * 1.08, 1)) ** 0.7, 0.22 * S, CLARO if k % 2 else MEDIO, bone, rib=MUY_CLARO)

elif TIPO == "helecho":
    # 10-14 frondas que salen del centro, arqueadas, con folíolos a los dos lados
    F.box(bm, Vector((0, 0, 0.4 * S)), Vector((0, 0, 1)), 0.8 * S, 1.6 * S, 1.6 * S, OSCURO, 0.4, r, weights, "Raiz", atlas=PX)
    n = r.randint(10, 14)
    for k in range(n):
        yaw = k / n * math.tau + r.uniform(-0.25, 0.25)
        base = Vector((0, 0, 0.6 * S))
        inner = k % 3 == 0
        pitch = r.uniform(1.2, 1.4) if inner else r.uniform(0.7, 1.05)
        ln = r.uniform(6.5, 8.5) * S * (1.1 if inner else 1)
        steps = 10
        pts = spine(base, yaw, pitch, r.uniform(0.9, 1.5), ln, steps)
        bone = new_bone(base, pts[3] - base)
        stem(pts[::2], 0.3 * S, bone, MEDIO)  # raquis en 5 tramos (los folíolos lo tapan casi todo)
        for _ in range(12 * (steps - len(pts[::2]) + 1)):  # mismo azar que con 10 tramos: misma forma
            r.uniform(0, 1)
        side = Vector((-math.sin(yaw), math.cos(yaw), 0))
        for i in range(1, steps):
            a, b = pts[i], pts[i + 1]
            t = i / steps
            fl = (0.7 + 2.0 * math.sin(min(t * 1.15, 1) * math.pi)) * S
            for sgn in (-1, 1):
                d = (side * sgn + (b - a).normalized() * 0.7 + Vector((0, 0, -0.25))).normalized()
                # folíolo: lámina de 0,15 studs; los cantos y tapas casi no se ven -> solo las dos caras anchas
                # (rendimiento 2026-12-07: el helecho pasó de ~4.400 a ~1.500 triángulos)
                F.box(bm, a.lerp(b, 0.5) + d * fl * 0.5, d, fl, 0.85 * S, 0.15 * S, CLARO if (i + k) % 3 else MUY_CLARO, 0, r, weights, bone, atlas=PX, faces=F.FACES_FLAT)

elif TIPO == "aloe":
    # mata baja: hojas gruesas, rectas y en punta, algunas abiertas hacia afuera
    n = r.randint(9, 13)
    for k in range(n):
        yaw = k / n * math.tau * 2.4 + r.uniform(-0.3, 0.3)  # espiral
        rad = (k / n) * 0.9 * S
        base = Vector((math.cos(yaw) * rad, math.sin(yaw) * rad, 0.2 * S))
        pitch = math.radians(82) - (k / n) * math.radians(r.uniform(30, 45))
        ln = r.uniform(3.4, 4.6) * S * (1.1 - 0.3 * k / n)
        pts = spine(base, yaw, pitch, r.uniform(0.0, 0.35), ln, 5)
        bone = new_bone(base, pts[2] - base)
        w0 = r.uniform(1.0, 1.3) * S
        blade(pts, lambda t, w=w0: w * (1 - t) ** 0.8 + 0.12 * S, 0.45 * S, MEDIO if k % 3 else CLARO, bone)
    # dos o tres brotes chicos alrededor
    for _ in range(r.randint(2, 3)):
        a = r.uniform(0, math.tau)
        c = Vector((math.cos(a) * 1.8 * S, math.sin(a) * 1.8 * S, 0.1 * S))
        for j in range(3):
            yaw = j / 3 * math.tau + a
            pts = spine(c, yaw, math.radians(70), 0.2, 1.3 * S, 3)
            bone = new_bone(c, pts[1] - c)
            blade(pts, lambda t: 0.5 * S * (1 - t) + 0.1 * S, 0.35 * S, CLARO, bone)

elif TIPO == "oreja":
    # oreja de elefante: 4-6 tallos largos y finos, cada uno con una hoja grande que cuelga
    n = r.randint(4, 6)
    for k in range(n):
        yaw = k / n * math.tau + r.uniform(-0.4, 0.4)
        base = Vector((math.cos(yaw) * 0.3 * S, math.sin(yaw) * 0.3 * S, 0))
        ln = r.uniform(6.0, 9.0) * S
        pts = spine(base, yaw, math.radians(r.uniform(68, 80)), 0.35, ln, 6)
        bone = new_bone(base, pts[3] - base)
        stem(pts, 0.35 * S, bone, MEDIO)
        tip = pts[-1]
        # hoja de corazón: cuelga desde la punta del tallo, hacia afuera y abajo
        hl = r.uniform(4.8, 6.0) * S
        hp = spine(tip - Vector((math.cos(yaw), math.sin(yaw), 0)) * hl * 0.15, yaw, math.radians(r.uniform(-30, -15)), math.radians(35), hl, 7)

        def heart(t, h=hl):
            # ancho máximo cerca de la base (lóbulos), punta aguda
            return h * 0.85 * (math.sin(math.pi * min(0.25 + t * 0.85, 1)) ** 0.6) * (1 - t) ** 0.35

        blade(hp, heart, 0.22 * S, MEDIO if k % 2 else OSCURO, bone, rib=CLARO)
    # brotes chicos al pie
    for _ in range(r.randint(1, 3)):
        a = r.uniform(0, math.tau)
        c = Vector((math.cos(a) * 1.4 * S, math.sin(a) * 1.4 * S, 0))
        pts = spine(c, a, math.radians(60), 0.6, 2.4 * S, 4)
        bone = new_bone(c, pts[1] - c)
        blade(pts, lambda t: 1.4 * S * math.sin(math.pi * min(t * 1.1, 1)) ** 0.6, 0.18 * S, MEDIO, bone)
else:
    raise SystemExit(f"tipo desconocido: {TIPO}")

NOMBRES = {"platanera": "Platanera", "helecho": "Helecho", "aloe": "Aloe", "oreja": "OrejaElefante"}
name = NOMBRES[TIPO]
print("CARAS_OCULTAS", F.cull_hidden(bm, weights))
bm.verts.index_update()
w_idx = [(v.index, b) for v, b in weights]
leaves = F.make_object(f"{name}_Hojas", bm, F.pixel_mat(f"{name}Hojas", os.path.join(TEX, f"{TIPO}_hojas.png")), smooth=False)
arm = F.make_armature(name, bones)
F.skin(leaves, arm, w_idx)
print("ALTO", round(max(v.co.z for v in leaves.data.vertices), 1), "ANCHO", round(2 * max(math.hypot(v.co.x, v.co.y) for v in leaves.data.vertices), 1))
print("TRIS", F.tri_count(leaves), "huesos", len(bones))
F.export_fbx(OUT)

if PREVIEW:
    import preview

    preview.add_musgo((19, 6, 0))
    preview.render(PREVIEW, target=Vector((7, 2, 4)), dist=40, height=11, angle=-0.3)
