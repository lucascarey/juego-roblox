"""Texturas de flora generadas a mano con numpy/PIL (sin servicios pagos).

  python3 tools/flora/gen_tex.py
Escribe en assets/textures/flora/:
  corteza_pino.png  (512x512, tileable): placas rojizas con grietas grises (pino piñonero)
  agujas_pino.png   (1024x1024 RGBA, atlas 2x2): racimos de agujas en 4 tonos de verde
"""

import math
import os
import random

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

OUT = os.path.join(os.path.dirname(__file__), "..", "..", "assets", "textures", "flora")
os.makedirs(OUT, exist_ok=True)
rng = np.random.default_rng(11)


def voronoi(n, w, h, pts_n, stretch=(1.0, 1.0)):
    pts = rng.random((pts_n, 2)) * [w, h]
    # copias para que sea tileable
    tiles = np.concatenate([pts + [dx * w, dy * h] for dx in (-1, 0, 1) for dy in (-1, 0, 1)])
    yy, xx = np.mgrid[0:h, 0:w]
    d1 = np.full((h, w), 1e9)
    d2 = np.full((h, w), 1e9)
    idx = np.zeros((h, w), int)
    for i, (px, py) in enumerate(tiles):
        d = np.hypot((xx - px) * stretch[0], (yy - py) * stretch[1])
        closer = d < d1
        d2 = np.where(closer, d1, np.minimum(d2, d))
        idx = np.where(closer, i % pts_n, idx)
        d1 = np.minimum(d1, d)
    return d1, d2, idx


def fbm(w, h, octaves=5, base=8):
    out = np.zeros((h, w))
    amp = 1.0
    for o in range(octaves):
        c = base * 2**o
        g = rng.random((c, c))
        img = Image.fromarray((g * 255).astype(np.uint8)).resize((w, h), Image.BICUBIC)
        # tileable aproximado: mezclar con la versión desplazada
        a = np.asarray(img, float) / 255
        out += amp * a
        amp *= 0.5
    out -= out.min()
    return out / out.max()


def corteza():
    w = h = 512
    # placas alargadas en vertical (la corteza del piñonero se agrieta en placas)
    d1, d2, idx = voronoi(0, w, h, 150, stretch=(1.0, 0.5))
    edge = np.clip((d2 - d1 - 2.0 - 4.0 * fbm(w, h, 3, 16)) / 7.0, 0, 1)  # 0 en la grieta
    cell = rng.random(150)[idx]
    n = fbm(w, h)
    base_plate = np.array([128, 74, 50]) / 255  # rojizo
    alt_plate = np.array([150, 100, 72]) / 255
    crack = np.array([40, 34, 32]) / 255  # gris oscuro
    plate = base_plate + (alt_plate - base_plate) * cell[..., None]
    plate = plate * (0.75 + 0.45 * n[..., None])
    # escamas finas dentro de cada placa
    stripes = 0.88 + 0.12 * np.sin(np.mgrid[0:h, 0:w][0] / 3.0 + n * 9)[..., None]
    plate = plate * stripes
    e = edge[..., None] ** 0.6
    col = crack * (1 - e) + plate * e
    img = Image.fromarray((np.clip(col, 0, 1) * 255).astype(np.uint8))
    img.save(os.path.join(OUT, "corteza_pino.png"))


def racimo(draw, cx, cy, size, tone, r):
    """Ramita con agujas largas en abanico (pino piñonero: agujas de a pares, largas)."""
    ang0 = r.uniform(0, math.tau)
    # ramita
    tx, ty = cx + math.cos(ang0) * size * 0.25, cy + math.sin(ang0) * size * 0.25
    draw.line([(cx, cy), (tx, ty)], fill=(70, 55, 35, 255), width=3)
    for k in range(r.randint(55, 80)):
        t = r.random()
        sx, sy = cx + (tx - cx) * t, cy + (ty - cy) * t
        a = ang0 + r.gauss(0, 1.1)
        ln = size * r.uniform(0.25, 0.5)
        ex, ey = sx + math.cos(a) * ln, sy + math.sin(a) * ln
        mx, my = (sx + ex) / 2 + r.gauss(0, 2), (sy + ey) / 2 + r.gauss(0, 2)
        v = r.uniform(-28, 28)
        c = tuple(int(max(0, min(255, tone[i] + v * (1 if i != 2 else 0.5)))) for i in range(3)) + (255,)
        draw.line([(sx, sy), (mx, my), (ex, ey)], fill=c, width=2)


def agujas():
    S = 1024
    atlas = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    tonos = [(44, 84, 30), (60, 104, 38), (30, 62, 26), (78, 120, 46)]
    for q, tone in enumerate(tonos):
        tile = Image.new("RGBA", (512, 512), (0, 0, 0, 0))
        d = ImageDraw.Draw(tile)
        r = random.Random(100 + q)
        for _ in range(9):
            racimo(d, r.uniform(150, 362), r.uniform(150, 362), r.uniform(300, 380), tone, r)
        # sangrado de color bajo el alfa para que no salgan bordes negros con mipmaps
        rgb = tile.convert("RGB").filter(ImageFilter.MaxFilter(5))
        a = tile.getchannel("A")
        tile = Image.merge("RGBA", (*rgb.split(), a))
        atlas.paste(tile, ((q % 2) * 512, (q // 2) * 512))
    atlas.save(os.path.join(OUT, "agujas_pino.png"))


if __name__ == "__main__":
    corteza()
    agujas()
    print("ok")
