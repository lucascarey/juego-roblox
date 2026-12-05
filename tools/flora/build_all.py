"""Exporta todas las variantes de flora (forma y tamaño distintos por especie).

  python3 tools/flora/build_all.py [carpeta_previews]

Cada especie tiene varias versiones (semilla = forma, escala = altura). En el mapa además se
les puede dar un ±8% de escala al colocarlas, sin que se note el cambio de tamaño del píxel.
Musgo adulto ~11 studs de alto.
"""

import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..", "..")

VARIANTES = {
    # especie: [(sufijo, escala, semilla)]  -> altura aproximada
    "pino_pinonero.py": ("PinoPinonero", [("A", 1.7, 3), ("B", 1.95, 4), ("C", 2.25, 5)]),  # ~80 / 90 / 105
    "drago.py": ("Drago", [("A", 1.85, 21), ("B", 2.2, 22), ("C", 2.55, 23)]),  # ~62 / 72 / 85
    "cedro.py": ("Cedro", [("A", 1.95, 41), ("B", 2.25, 42), ("C", 2.55, 43)]),  # ~80 / 92 / 105
    "palmera.py": ("Palmera", [("A", 2.0, 51), ("B", 2.3, 52), ("C", 2.6, 53)]),  # ~77 / 88 / 100
    "secuoya.py": ("Secuoya", [("A", 2.6, 61), ("B", 3.0, 62), ("C", 3.4, 63)]),  # ~120 / 140 / 158
    "pino_silvestre.py": ("PinoSilvestre", [("A", 2.0, 71), ("B", 2.3, 72), ("C", 2.65, 73)]),  # ~84 / 96 / 110
    "higuera.py": ("Higuera", [("A", 2.05, 31), ("B", 2.35, 32), ("C", 2.65, 33)]),  # ~70 / 80 / 90
}

# plantas: un solo script con FLORA_TIPO
PLANTAS = {
    "platanera": ("Platanera", [("A", 0.85, 101), ("B", 1.0, 102), ("C", 1.15, 103)]),
    "helecho": ("Helecho", [("A", 0.85, 111), ("B", 1.0, 112), ("C", 1.2, 113)]),
    "aloe": ("Aloe", [("A", 0.8, 121), ("B", 1.0, 122), ("C", 1.25, 123)]),
    "oreja": ("OrejaElefante", [("A", 0.85, 131), ("B", 1.0, 132), ("C", 1.15, 133)]),
}

prev_dir = sys.argv[1] if len(sys.argv) > 1 else None
for script, (name, vs) in VARIANTES.items():
    for suf, esc, seed in vs:
        out = os.path.join(ROOT, "assets", "flora", f"{name}_{suf}.fbx")
        cmd = [sys.executable, os.path.join(HERE, script), out]
        if prev_dir:
            cmd.append(os.path.join(prev_dir, f"{name}_{suf}.png"))
        env = dict(os.environ, FLORA_ESCALA=str(esc), FLORA_SEMILLA=str(seed))
        res = subprocess.run(cmd, env=env, capture_output=True, text=True)
        alto = [ln for ln in res.stdout.splitlines() if ln.startswith(("ALTO", "TRIS"))]
        print(name, suf, " | ".join(alto) if res.returncode == 0 else res.stderr[-800:])

for tipo, (name, vs) in PLANTAS.items():
    for suf, esc, seed in vs:
        out = os.path.join(ROOT, "assets", "flora", f"{name}_{suf}.fbx")
        cmd = [sys.executable, os.path.join(HERE, "plantas.py"), out]
        env = dict(os.environ, FLORA_TIPO=tipo, FLORA_ESCALA=str(esc), FLORA_SEMILLA=str(seed))
        res = subprocess.run(cmd, env=env, capture_output=True, text=True)
        alto = [ln for ln in res.stdout.splitlines() if ln.startswith(("ALTO", "TRIS"))]
        print(name, suf, " | ".join(alto) if res.returncode == 0 else res.stderr[-800:])
