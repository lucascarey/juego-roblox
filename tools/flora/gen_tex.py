"""Texturas pixeladas de flora (mismo lenguaje que las criaturas: 4 píxeles por stud, agrandadas 8x).

  python3 tools/flora/gen_tex.py
Por árbol escribe en assets/textures/flora/:
  <arbol>_hojas.png         64x64 px: 4 tonos de follaje en 2x2, cada uno de 32x32 px = 8x8 studs
  <arbol>_corteza.png       64x64 px, se repite (16x16 studs)
  <arbol>_corteza_base.png  64x64 px, más oscura, para la base del tronco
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


def corteza_lisa(img, ox, oy, base, r):
    """Corteza lisa (drago): bandas horizontales suaves y anillos, sin placas."""
    for y in range(32):
        band = 6 * (1 if (y // 3) % 2 else -1)
        for x in range(64):
            img.putpixel((ox + x, oy + y), clamp([v + band + r.uniform(-7, 7) for v in base]))
    for _ in range(4):
        y = r.randrange(32)
        for x in range(64):
            if r.random() < 0.8:
                img.putpixel((ox + x, oy + y), clamp([v * 0.72 for v in base]))
    for _ in range(18):
        x, y = r.randrange(64), r.randrange(32)
        img.putpixel((ox + x, oy + y), clamp([v * 1.2 for v in base]))


def corteza_fibrosa(img, ox, oy, base, r):
    """Corteza de higuera: fibras verticales finas (raíces aéreas soldadas al tronco)."""
    for x in range(64):
        col = r.uniform(-14, 14)
        for y in range(32):
            img.putpixel((ox + x, oy + y), clamp([v + col + r.uniform(-5, 5) for v in base]))
    for _ in range(14):
        x = r.randrange(64)
        for y in range(32):
            img.putpixel((ox + x, oy + y), clamp([v * 0.7 for v in base]))
    for _ in range(10):
        x, y = r.randrange(64), r.randrange(32)
        for dx in range(r.randint(2, 4)):
            img.putpixel((ox + (x + dx) % 64, oy + y), clamp([v * 0.75 for v in base]))


def corteza_anillos(img, ox, oy, base, r):
    """Tronco de palmera: anillos horizontales marcados (cicatrices de hojas viejas)."""
    for y in range(32):
        ring = (y % 4) == 0
        k = 0.62 if ring else (1.12 if (y % 4) == 1 else 1.0)
        for x in range(64):
            img.putpixel((ox + x, oy + y), clamp([v * k + r.uniform(-8, 8) for v in base]))
    for _ in range(30):
        x, y = r.randrange(64), r.randrange(32)
        img.putpixel((ox + x, oy + y), clamp([v * 0.8 for v in base]))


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


def texturas(nombre, tonos, cortezas, seed):
    """<arbol>_hojas.png: 4 tonos de follaje en 2x2 (64x64 px). tonos = medio, claro, oscuro, muy claro.
    <arbol>_corteza.png y <arbol>_corteza_base.png: 64x64 px, se repiten sobre el tronco."""
    r = random.Random(seed)
    os.makedirs(OUT, exist_ok=True)
    hojas = Image.new("RGB", (64, 64))
    for i, t in enumerate(tonos):
        follaje(hojas, (i % 2) * 32, (i // 2) * 32, t, r)
    hojas.resize((64 * UPSCALE, 64 * UPSCALE), Image.NEAREST).save(os.path.join(OUT, f"{nombre}_hojas.png"))
    for suf, fn in zip(("corteza", "corteza_base"), cortezas):
        img = Image.new("RGB", (64, 64))
        fn(img, 0, 0, r)
        fn(img, 0, 32, r)
        img.resize((64 * UPSCALE, 64 * UPSCALE), Image.NEAREST).save(os.path.join(OUT, f"{nombre}_{suf}.png"))


def main():
    texturas(
        "pino",
        [(58, 104, 44), (74, 124, 52), (40, 80, 36), (92, 140, 60)],
        [
            lambda img, x, y, r: corteza(img, x, y, (150, 84, 52), (62, 40, 30), r),
            lambda img, x, y, r: corteza(img, x, y, (88, 56, 40), (40, 28, 22), r),
        ],
        5,
    )
    # drago: verde oliva oscuro y corteza lisa marrón rojiza (como el dibujo)
    texturas(
        "drago",
        [(58, 96, 44), (74, 116, 52), (38, 68, 34), (92, 134, 62)],
        [
            lambda img, x, y, r: corteza_lisa(img, x, y, (146, 72, 44), r),
            lambda img, x, y, r: corteza_lisa(img, x, y, (96, 50, 32), r),
        ],
        9,
    )
    # higuera: verde más vivo y corteza gris-marrón fibrosa
    texturas(
        "higuera",
        [(62, 112, 40), (82, 134, 50), (40, 82, 30), (104, 150, 60)],
        [
            lambda img, x, y, r: corteza_fibrosa(img, x, y, (128, 104, 84), r),
            lambda img, x, y, r: corteza_fibrosa(img, x, y, (92, 74, 60), r),
        ],
        13,
    )
    # cedro: verde oscuro azulado y corteza marrón rojiza en placas
    texturas(
        "cedro",
        [(50, 96, 52), (66, 116, 62), (34, 70, 40), (84, 134, 74)],
        [
            lambda img, x, y, r: corteza(img, x, y, (132, 74, 48), (58, 36, 26), r),
            lambda img, x, y, r: corteza(img, x, y, (84, 48, 34), (38, 24, 18), r),
        ],
        17,
    )
    # palmera: verde amarillento y tronco marrón anillado (como el dibujo)
    texturas(
        "palmera",
        [(84, 130, 46), (106, 152, 56), (58, 100, 36), (128, 170, 70)],
        [
            lambda img, x, y, r: corteza_anillos(img, x, y, (128, 86, 54), r),
            lambda img, x, y, r: corteza_anillos(img, x, y, (88, 58, 38), r),
        ],
        23,
    )
    # secuoya: verde oscuro y corteza rojiza fibrosa
    texturas(
        "secuoya",
        [(48, 92, 40), (64, 112, 48), (32, 66, 30), (80, 128, 58)],
        [
            lambda img, x, y, r: corteza_fibrosa(img, x, y, (150, 74, 46), r),
            lambda img, x, y, r: corteza_fibrosa(img, x, y, (108, 52, 34), r),
        ],
        29,
    )
    # pino silvestre: verde azulado, corteza de arriba naranja y de abajo marrón oscuro en placas
    texturas(
        "silvestre",
        [(50, 98, 62), (66, 118, 72), (34, 72, 44), (86, 136, 84)],
        [
            lambda img, x, y, r: corteza(img, x, y, (198, 120, 62), (132, 72, 38), r),
            lambda img, x, y, r: corteza(img, x, y, (86, 54, 38), (40, 28, 22), r),
        ],
        37,
    )
    # plantas: sólo hojas (los tallos usan el tono oscuro del mismo atlas)
    texturas("platanera", [(70, 128, 48), (96, 152, 58), (44, 90, 34), (126, 176, 74)], [], 41)
    texturas("helecho", [(92, 140, 50), (118, 162, 60), (62, 108, 40), (146, 184, 80)], [], 43)
    texturas("aloe", [(98, 146, 96), (124, 168, 112), (66, 108, 70), (150, 186, 130)], [], 47)
    texturas("oreja", [(46, 100, 46), (64, 124, 56), (30, 70, 34), (88, 146, 72)], [], 53)
    print("ok")


if __name__ == "__main__":
    main()
