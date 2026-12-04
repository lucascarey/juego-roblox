"""Texturas pixeladas de flora (mismo lenguaje que las criaturas: 4 píxeles por stud, agrandadas 8x).

  python3 tools/flora/gen_tex.py
Escribe assets/textures/flora/pino_atlas.png: atlas de 128x64 px (guardado a 1024x512).
  Columnas 0-1 (64x64): 4 tonos de follaje en 2x2, cada uno de 32x32 px = 8x8 studs, tileable.
  Columnas 2-3: corteza clara (arriba) y oscura (abajo, base del tronco), 64x32 px cada una.
"""

import os
import random

from PIL import Image

PPS = 4
UPSCALE = 8
OUT = os.path.join(os.path.dirname(__file__), "..", "..", "assets", "textures", "flora")


def clamp(c):
    return tuple(max(0, min(255, int(v))) for v in c)


def follaje(img, ox, oy, base, r):
    dark = [v * 0.62 for v in base]
    light = [v * 1.28 for v in base]
    for y in range(32):
        for x in range(32):
            v = r.random()
            c = base
            if v < 0.16:
                c = dark
            elif v > 0.86:
                c = light
            jitter = r.uniform(-9, 9)
            img.putpixel((ox + x, oy + y), clamp([c[0] + jitter, c[1] + jitter, c[2] + jitter * 0.5]))
    # manchas de hojas: grupos de 2x2 más claros y huecos oscuros (lee como follaje, no como pasto)
    for _ in range(26):
        x, y = r.randrange(32), r.randrange(32)
        c = light if r.random() < 0.6 else dark
        for dx in (0, 1):
            for dy in (0, 1):
                img.putpixel((ox + (x + dx) % 32, oy + (y + dy) % 32), clamp(c))


def corteza(img, ox, oy, base, crack, r):
    # placas verticales separadas por grietas (pino piñonero)
    for y in range(32):
        for x in range(64):
            img.putpixel((ox + x, oy + y), clamp([v + r.uniform(-10, 10) for v in base]))
    col = 0
    while col < 64:
        w = r.randint(4, 7)
        for y in range(32):
            img.putpixel((ox + col % 64, oy + y), clamp(crack))
        # cortes horizontales dentro de la placa
        for _ in range(2):
            y = r.randrange(32)
            for x in range(col, min(col + w, 64)):
                img.putpixel((ox + x % 64, oy + y), clamp(crack))
        # brillo en el borde de la placa
        for y in range(32):
            if r.random() < 0.5:
                img.putpixel((ox + (col + 1) % 64, oy + y), clamp([v * 1.18 for v in base]))
        col += w


def main():
    r = random.Random(5)
    img = Image.new("RGB", (128, 64))
    tonos = [(58, 104, 44), (74, 124, 52), (40, 80, 36), (92, 140, 60)]
    for i, t in enumerate(tonos):
        follaje(img, (i % 2) * 32, (i // 2) * 32, t, r)
    corteza(img, 64, 0, (150, 84, 52), (62, 40, 30), r)
    corteza(img, 64, 32, (88, 56, 40), (40, 28, 22), r)
    os.makedirs(OUT, exist_ok=True)
    img.resize((128 * UPSCALE, 64 * UPSCALE), Image.NEAREST).save(os.path.join(OUT, "pino_atlas.png"))
    print("ok")


if __name__ == "__main__":
    main()
