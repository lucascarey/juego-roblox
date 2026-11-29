"""Puente con Blockbench (modelos de cajas con textura pixelada).

  export <Especie>   -> assets/blockbench/<Especie>.bbmodel   (abrir y editar en Blockbench)
  import <Especie>   -> assets/blockbench/<Especie>.override.json + <Especie>_pintado.png

tools/creatures.py sigue siendo la fuente: al exportar una especie, si existe su override lo aplica
encima (tamaño, posición, giro y pivote de cada pieza, por nombre) y, si existe la textura pintada,
la usa en lugar de la generada. Así se puede retocar a mano en Blockbench sin perder las
articulaciones ni la animación (los nombres y la jerarquía no cambian).

Unidades: 1 stud = 4 px de Blockbench (la misma densidad que el atlas). Cada pieza es un grupo con el
origen en su articulación y un cubo con el giro "horneado" (mundo, orden ZYX de Blockbench).
Uso: uv run --with pillow --with numpy tools/blockbench.py export Hermitano
"""

import base64
import io
import json
import math
import sys
import uuid
from pathlib import Path

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "assets" / "blockbench"
U = 4  # px de Blockbench por stud
UPSCALE = 8

# Cara de Roblox -> cara de Blockbench (north = -Z, south = +Z, east = +X, west = -X).
FACE_MAP = {"Front": "north", "Back": "south", "Right": "east", "Left": "west", "Top": "up", "Bottom": "down"}


def rx(a):
    c, s = math.cos(a), math.sin(a)
    return np.array([[1, 0, 0], [0, c, -s], [0, s, c]])


def ry(a):
    c, s = math.cos(a), math.sin(a)
    return np.array([[c, 0, s], [0, 1, 0], [-s, 0, c]])


def rz(a):
    c, s = math.cos(a), math.sin(a)
    return np.array([[c, -s, 0], [s, c, 0], [0, 0, 1]])


def angles_xyz(deg):
    """CFrame.Angles(x, y, z) = Rx * Ry * Rz."""
    x, y, z = (math.radians(v) for v in deg)
    return rx(x) @ ry(y) @ rz(z)


def euler_xyz(m):
    y = math.asin(max(-1, min(1, m[0][2])))
    x = math.atan2(-m[1][2], m[2][2])
    z = math.atan2(-m[0][1], m[0][0])
    return [round(math.degrees(v), 3) for v in (x, y, z)]


def euler_zyx(m):
    """Blockbench (three.js, orden ZYX): R = Rz * Ry * Rx."""
    y = math.asin(max(-1, min(1, -m[2][0])))
    x = math.atan2(m[2][1], m[2][2])
    z = math.atan2(m[1][0], m[0][0])
    return [round(math.degrees(v), 3) for v in (x, y, z)]


def from_zyx(deg):
    x, y, z = (math.radians(v) for v in deg)
    return rz(z) @ ry(y) @ rx(x)


def solve(parts):
    """(R, posición del centro, posición de la articulación) de cada pieza en reposo, espacio de la Root."""
    world = {"Root": (np.eye(3), np.zeros(3), np.zeros(3))}
    for p in parts:
        R0, c0, _ = world[p["parent"]]
        R = R0 @ (angles_xyz(p["rot"]) if p.get("rot") else np.eye(3)) @ (angles_xyz(p["tilt"]) if p.get("tilt") else np.eye(3))
        joint = c0 + R0 @ np.array(p["joint"], float)
        pivot = np.array(p["pivot"], float) if p.get("pivot") else np.zeros(3)
        world[p["name"]] = (R, joint - R @ pivot, joint)
    return world


def export(name):
    data = json.loads((ROOT / "src" / "shared" / "Creatures" / "Data" / f"{name}.json").read_text(encoding="utf-8"))
    atlas = Image.open(ROOT / "assets" / "textures" / f"{name}_atlas.png").convert("RGBA")
    native = atlas.resize((atlas.width // UPSCALE, atlas.height // UPSCALE), Image.NEAREST)
    buf = io.BytesIO()
    native.save(buf, "PNG")
    tex_uuid = str(uuid.uuid4())
    world = solve(data["parts"])
    elements, groups = [], {}
    outliner = []
    for p in data["parts"]:
        R, center, joint = world[p["name"]]
        half = np.array(p["size"], float) / 2
        faces = {}
        for rface, bface in FACE_MAP.items():
            r = (p.get("faces") or {}).get(rface)
            if r and not p.get("flat"):
                u, v, w, h = (x * U for x in r)
                faces[bface] = {"uv": [u, v, u + w, v + h], "texture": 0}
            else:
                faces[bface] = {"uv": [0, 0, 0, 0], "texture": None}
        el_uuid = str(uuid.uuid4())
        elements.append({
            "name": p["name"],
            "uuid": el_uuid,
            "type": "cube",
            "box_uv": False,
            "from": [round(float(v) * U, 4) for v in (center - half)],
            "to": [round(float(v) * U, 4) for v in (center + half)],
            "origin": [round(float(v) * U, 4) for v in center],
            "rotation": euler_zyx(R),
            "color": 0,
            "faces": faces,
        })
        g = {"name": p["name"], "uuid": str(uuid.uuid4()), "origin": [round(float(v) * U, 4) for v in joint],
             "rotation": [0, 0, 0], "children": [el_uuid]}
        groups[p["name"]] = g
        if p["parent"] == "Root":
            outliner.append(g)
        else:
            groups[p["parent"]]["children"].append(g)
    bb = {
        "meta": {"format_version": "4.10", "model_format": "free", "box_uv": False},
        "name": name,
        "visible_box": [1, 1, 0],
        "resolution": {"width": native.width, "height": native.height},
        "elements": elements,
        "outliner": outliner,
        "textures": [{
            "name": f"{name}_atlas.png", "uuid": tex_uuid, "id": "0", "particle": True,
            "width": native.width, "height": native.height, "uv_width": native.width, "uv_height": native.height,
            "source": "data:image/png;base64," + base64.b64encode(buf.getvalue()).decode(),
        }],
    }
    OUT.mkdir(parents=True, exist_ok=True)
    path = OUT / f"{name}.bbmodel"
    path.write_text(json.dumps(bb), encoding="utf-8")
    print("ok", path)


def import_(name):
    """Lee el .bbmodel editado y guarda, por pieza, tamaño/articulación/giro/pivote relativos al padre."""
    bb = json.loads((OUT / f"{name}.bbmodel").read_text(encoding="utf-8"))
    els = {e["uuid"]: e for e in bb["elements"]}
    over = {}

    def walk(g, parent, Rp, cp):
        cube = next((els[c] for c in g["children"] if isinstance(c, str) and c in els), None)
        if cube is None:
            return
        frm, to = np.array(cube["from"], float) / U, np.array(cube["to"], float) / U
        origin = np.array(cube.get("origin", [0, 0, 0]), float) / U
        R = from_zyx(cube.get("rotation", [0, 0, 0]))
        center = origin + R @ ((frm + to) / 2 - origin)
        joint = np.array(g["origin"], float) / U
        over[g["name"]] = {
            "parent": parent,
            "size": [round(float(v), 4) for v in (to - frm)],
            "joint": [round(float(v), 4) for v in Rp.T @ (joint - cp)],
            "rot": euler_xyz(Rp.T @ R),
            "pivot": [round(float(v), 4) for v in R.T @ (joint - center)],
        }
        for c in g["children"]:
            if isinstance(c, dict):
                walk(c, g["name"], R, center)

    for g in bb["outliner"]:
        walk(g, "Root", np.eye(3), np.zeros(3))
    (OUT / f"{name}.override.json").write_text(json.dumps(over, indent=1), encoding="utf-8")
    # Textura pintada en Blockbench (embebida) -> atlas que usa creatures.py.
    src = bb["textures"][0].get("source", "")
    if src.startswith("data:image/png;base64,"):
        img = Image.open(io.BytesIO(base64.b64decode(src.split(",", 1)[1]))).convert("RGB")
        img.save(OUT / f"{name}_pintado.png")
    print("ok", len(over), "piezas")


if __name__ == "__main__":
    cmd, name = sys.argv[1], sys.argv[2]
    export(name) if cmd == "export" else import_(name)
