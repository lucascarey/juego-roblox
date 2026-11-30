"""Texturas del olfato (pantalla tipo infrarrojo). Suaves a propósito: no son pixel art.

Uso: uv run --with pillow --with numpy tools/gen_olfato.py
Genera en assets/textures/:
  - olfato_vineta.png: negro, transparente en el centro y opaco en los bordes (oscurece radial)
  - olfato_mancha.png: mancha blanca difusa de borde irregular (criaturas y cadáveres)
  - olfato_lineas.png: contornos blancos irregulares que se repiten sin cortes (rastros de olor)
"""

from pathlib import Path

import numpy as np
from PIL import Image

OUT = Path(__file__).resolve().parent.parent / "assets" / "textures"
rng = np.random.default_rng(7)


def save(rgba, name):
    OUT.mkdir(parents=True, exist_ok=True)
    Image.fromarray((np.clip(rgba, 0, 1) * 255).astype(np.uint8), "RGBA").save(OUT / name)
    print("ok", name)


def grid(n):
    v = (np.arange(n) + 0.5) / n
    return np.meshgrid(v, v)


def periodic_noise(n, octaves):
    # Suma de senos con frecuencias enteras: se repite sin cortes en los bordes.
    x, y = grid(n)
    out = np.zeros((n, n))
    for f in octaves:
        for _ in range(4):
            a, b = rng.integers(-f, f + 1, 2)
            if a == 0 and b == 0:
                continue
            out += np.sin(2 * np.pi * (a * x + b * y) + rng.uniform(0, 2 * np.pi)) / f
    return out / np.abs(out).max()


def vineta(n=512):
    x, y = grid(n)
    r = np.hypot(x - 0.5, y - 0.5) / 0.5
    t = np.clip((r - 0.2) / 0.85, 0, 1)
    a = t * t * (3 - 2 * t)
    rgba = np.zeros((n, n, 4))
    rgba[..., 3] = a
    return rgba


def mancha(n=256):
    x, y = grid(n)
    ang = np.arctan2(y - 0.5, x - 0.5)
    wobble = 1 + 0.07 * np.sin(3 * ang + 1.3) + 0.04 * np.sin(5 * ang + 0.4)
    r = np.hypot(x - 0.5, y - 0.5) / (0.42 * wobble)
    a = np.exp(-3.2 * r * r) * np.clip(1.15 - r, 0, 1)
    rgba = np.ones((n, n, 4))
    rgba[..., 3] = a / a.max()
    return rgba


def lineas(n=1024):
    # Curvas de nivel de un ruido suave: líneas irregulares tipo infrarrojo.
    noise = periodic_noise(n, [1, 2, 3, 5]) * 3.5
    frac = np.abs(noise - np.round(noise))  # 0 sobre cada curva de nivel
    grad = np.hypot(*np.gradient(noise)) + 1e-6
    dist_px = frac / grad
    line = np.clip(1.6 - dist_px, 0, 1)  # ~2 px de ancho, con antialias
    # Que se corten y aparezcan de a tramos, no anillos perfectos.
    gaps = np.clip(periodic_noise(n, [2, 4]) * 2 + 0.6, 0, 1)
    rgba = np.ones((n, n, 4))
    rgba[..., 3] = line * gaps
    return rgba


if __name__ == "__main__":
    save(vineta(), "olfato_vineta.png")
    save(mancha(), "olfato_mancha.png")
    save(lineas(), "olfato_lineas.png")
