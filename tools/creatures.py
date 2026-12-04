"""Define las especies y pinta su atlas de texturas pixeladas.

Por cada especie genera:
  - assets/textures/<Especie>_atlas.png   (una sola imagen con todas las caras, agrandada sin suavizado)
  - src/shared/Creatures/Data/<Especie>.json (piezas, articulaciones y el recorte del atlas de cada cara)

Uso: uv run --with pillow tools/creatures.py
Reglas de estilo: 4 px por stud en todas las caras; medidas en múltiplos de 0.25 stud;
luz arriba, sombra abajo, borde inferior oscuro, manchas de alto contraste.
"""

import json
import math
import random
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
PPS = 4  # píxeles por stud
UPSCALE = 8
ATLAS_W = 128

FACES = ["Front", "Back", "Left", "Right", "Top", "Bottom"]


def face_dims(size):
    sx, sy, sz = size
    return {
        "Front": (sx, sy),
        "Back": (sx, sy),
        "Left": (sz, sy),
        "Right": (sz, sy),
        "Top": (sx, sz),
        "Bottom": (sx, sz),
    }


def part(name, parent, size, joint, pivot=None, rot=None, ramp="body", neon=False, flat=False, pattern="mottled", baby=1.0, skin=None, tilt=None):
    return {
        "name": name,
        "parent": parent,
        "size": list(size),
        "joint": list(joint),
        "pivot": list(pivot) if pivot else None,
        "rot": list(rot) if rot else None,
        "tilt": list(tilt) if tilt else None,  # segunda rotación, sobre los ejes ya girados por rot
        "ramp": ramp,
        "neon": neon,
        "flat": flat,
        "pattern": pattern,
        "babyScale": list(baby) if isinstance(baby, tuple) else baby,  # tamaño relativo en la cría (número o x,y,z)
        "skin": skin,
    }


def mirrored(p, out):
    for suffix, s in (("L", -1), ("R", 1)):
        q = dict(p)
        q["name"] = p["name"] + suffix
        q["joint"] = [p["joint"][0] * s, p["joint"][1], p["joint"][2]]
        if p["rot"]:
            q["rot"] = [p["rot"][0], p["rot"][1] * s, p["rot"][2] * s]
        if p["parent"].endswith("*"):
            q["parent"] = p["parent"][:-1] + suffix
        out.append(q)


# ------------------------------------------------------------------------------------------------
# Pintura de caras


def paint_face(rng, w, h, face, ramp_len, pattern):
    """Devuelve una grilla h x w de índices de tono (0 = más oscuro)."""
    base = ramp_len // 2
    g = [[base] * w for _ in range(h)]
    if pattern == "solid":
        pass
    else:
        # Manchas grandes claras y medias, con bordes irregulares.
        area = w * h
        for tone, count, rmax in ((base + 1, max(1, area // 26), 3 if area > 80 else 2), (base - 1, max(1, area // 40), 2)):
            for _ in range(count):
                cx, cy = rng.randrange(w), rng.randrange(h)
                r = rng.randint(1, rmax)
                for y in range(cy - r, cy + r + 1):
                    for x in range(cx - r, cx + r + 1):
                        if 0 <= x < w and 0 <= y < h and (x - cx) ** 2 + (y - cy) ** 2 <= r * r + rng.randint(-1, 1):
                            g[y][x] = tone
        for _ in range(max(1, area // 55)):
            g[rng.randrange(h)][rng.randrange(w)] = max(0, base - 2 + rng.randint(0, 1))
        for _ in range(max(1, area // 70)):
            g[rng.randrange(h)][rng.randrange(w)] = min(ramp_len - 1, base + 2)

    # Luz: arriba más claro, abajo más oscuro.
    if face == "Top":
        shift = lambda y: 1
    elif face == "Bottom":
        shift = lambda y: -2
    else:
        shift = lambda y: 1 if y < h * 0.25 else (-1 if y >= h * 0.7 else 0)
    for y in range(h):
        s = shift(y)
        for x in range(w):
            if s and rng.random() < 0.65:
                g[y][x] = max(0, min(ramp_len - 1, g[y][x] + s))
    if face not in ("Top", "Bottom") and h >= 3:
        for x in range(w):
            g[h - 1][x] = max(0, min(g[h - 1][x], base - 1) - (1 if rng.random() < 0.5 else 0))
    return g


def material_map(rng, w, h, face, skin):
    """Igual que _materials, más grietas (material 3 = rampa "dark") si skin tiene cracks."""
    m = _materials(rng, w, h, face, skin)
    cracks = skin.get("cracks", 0)
    if cracks <= 0 or face == "Bottom":
        return m  # sin grietas no se usa el rng: los atlas viejos quedan idénticos
    # Grietas: líneas finas que avanzan casi rectas y a veces se quiebran.
    for _ in range(max(1, int(w * h * cracks / 30))):
        x, y = rng.randrange(w), rng.randrange(h)
        dx, dy = rng.choice(((1, 0), (0, 1), (1, 1), (1, -1)))
        for _ in range(rng.randint(3, 7)):
            if 0 <= x < w and 0 <= y < h:
                m[y][x] = 3
            if rng.random() < 0.35:
                dx, dy = rng.choice(((1, 0), (0, 1), (1, 1), (1, -1), (-1, 1)))
            x, y = x + dx, y + dy
    return m


def _materials(rng, w, h, face, skin):
    """Material de cada píxel: 0 = base, 1 = vientre claro, 2 = musgo.
    skin: belly = fracción inferior clara en las caras laterales, moss = densidad de musgo (0..1),
    mossTop = tapa superior casi toda de musgo."""
    m = [[0] * w for _ in range(h)]
    belly, moss = skin.get("belly", 0), skin.get("moss", 0)
    if face == "Bottom":
        return [[1 if belly else 0] * w for _ in range(h)]
    if face != "Top" and belly:
        # Límite rosa/blanco irregular, con gotas rosas que bajan.
        edge = h * (1 - belly)
        for x in range(w):
            b = int(edge + rng.choice((-1, 0, 0, 1)))
            if rng.random() < 0.25:
                b += rng.randint(1, 2)
            for y in range(max(0, b), h):
                m[y][x] = 1
    if face == "Top" and skin.get("mossTop"):
        for y in range(h):
            for x in range(w):
                if min(x, y, w - 1 - x, h - 1 - y) >= 1 or rng.random() < 0.5:
                    m[y][x] = 2
        return m
    if moss <= 0:
        return m
    # Manchas de musgo (más arriba que abajo) que chorrean hacia abajo.
    for _ in range(max(1, int(w * h * moss / 16))):
        cx = rng.randrange(w)
        cy = int(rng.random() ** (1.8 if face != "Top" else 1) * h)
        r = rng.choice((1, 2, 2, 3))
        for y in range(cy - r, cy + r + 1):
            for x in range(cx - r - 1, cx + r + 2):
                if 0 <= x < w and 0 <= y < h and abs(x - cx) + abs(y - cy) <= r + rng.randint(0, 1):
                    m[y][x] = 2
        if face != "Top":
            x, y = cx + rng.randint(-1, 1), cy + r
            for _ in range(rng.randint(1, 4)):
                if 0 <= x < w and 0 <= y < h:
                    m[y][x] = 2
                y += 1
    return m


def build_atlas(species, out_name=None):
    """out_name: otro nombre de archivo (skins: mismo empaquetado y pintura, otras rampas de color)."""
    pps = species.get("pps", PPS)  # las presas, chiquitas, usan más píxeles por stud (si no, caras de 1-2 px)
    atlas_w = species.get("atlasW", ATLAS_W)
    upscale = species.get("upscale", UPSCALE)  # Roblox acepta hasta 1024 px por lado
    rng = random.Random(species["seed"])
    rects = []  # (part, face, w_px, h_px)
    for p in species["parts"]:
        if p["neon"] or p["flat"]:
            continue
        for face, (du, dv) in face_dims(p["size"]).items():
            w, h = max(1, round(du * pps)), max(1, round(dv * pps))
            rects.append((p, face, w, h))

    # Empaquetado en estantes, con 1 px de margen.
    rects.sort(key=lambda r: -r[3])
    x = y = shelf_h = 0
    placed = []
    for p, face, w, h in rects:
        if x + w + 1 > atlas_w:
            x, y, shelf_h = 0, y + shelf_h + 1, 0
        placed.append((p, face, w, h, x, y))
        x += w + 1
        shelf_h = max(shelf_h, h)
    atlas_h = y + shelf_h
    atlas_h = 1 << math.ceil(math.log2(max(atlas_h, 1)))

    img = Image.new("RGB", (atlas_w, atlas_h), tuple(species["ramps"]["dark"][1]))  # el borde que se cuele queda como contorno oscuro
    for p, face, w, h, ox, oy in placed:
        ramp = species["ramps"][p["ramp"]]
        grid = paint_face(rng, w, h, face, len(ramp), p.get("pattern", "mottled"))
        skin = p.get("skin")
        mats = material_map(rng, w, h, face, skin) if skin else None
        if skin and skin.get("bevel") and w >= 3 and h >= 3:
            # Bloque de piedra tallado: borde de arriba e izquierdo con luz, de abajo y derecho en sombra
            # (sin usar el rng: no cambia el resto del atlas).
            top = len(ramp) - 1
            for x in range(w):
                grid[0][x] = min(top, grid[0][x] + 1)
                grid[h - 1][x] = max(0, grid[h - 1][x] - 1)
            for y in range(h):
                grid[y][0] = min(top, grid[y][0] + 1)
                grid[y][w - 1] = max(0, grid[y][w - 1] - 1)
        ramps = [
            ramp,
            species["ramps"].get("belly", ramp),
            species["ramps"].get("moss", ramp),
            species["ramps"].get("crack", ramp),
        ]
        for gy in range(h):
            for gx in range(w):
                r = ramps[mats[gy][gx]] if mats else ramp
                img.putpixel((ox + gx, oy + gy), tuple(r[grid[gy][gx]]))
        p.setdefault("faces", {})[face] = [ox / pps, oy / pps, w / pps, h / pps]

    out = ROOT / "assets" / "textures" / f"{out_name or species['name']}_atlas.png"
    out.parent.mkdir(parents=True, exist_ok=True)
    img.resize((atlas_w * upscale, atlas_h * upscale), Image.NEAREST).save(out)
    return out, (atlas_w / pps, atlas_h / pps)


def apply_scale(species):
    """Escala toda la especie (medidas, articulaciones, pivotes). Va antes de pintar el atlas, así la
    densidad de píxeles sigue siendo la misma que en las demás especies."""
    s = species.get("scale", 1)
    if s == 1:
        return
    for p in species["parts"]:
        p["size"] = [v * s for v in p["size"]]
        p["joint"] = [v * s for v in p["joint"]]
        if p["pivot"]:
            p["pivot"] = [v * s for v in p["pivot"]]


def apply_blockbench(species):
    """Retoques hechos en Blockbench (tools/blockbench.py import): geometría por nombre de pieza.
    Ojo: mientras exista el override, cambiar la geometría acá no tiene efecto en esas piezas."""
    ov = ROOT / "assets" / "blockbench" / f"{species['name']}.override.json"
    if not ov.exists():
        return
    over = json.loads(ov.read_text(encoding="utf-8"))
    for p in species["parts"]:
        o = over.get(p["name"])
        if o:
            p.update(size=o["size"], joint=o["joint"], rot=o["rot"], pivot=o["pivot"], tilt=None)
    print("  override de Blockbench:", ov.name)


def apply_painted(species, atlas_path):
    """Textura pintada en Blockbench: reemplaza a la generada si el atlas tiene el mismo tamaño
    (si cambió el tamaño de alguna pieza, el empaquetado cambia y la pintura ya no coincide)."""
    painted = ROOT / "assets" / "blockbench" / f"{species['name']}_pintado.png"
    if not painted.exists():
        return
    gen = Image.open(atlas_path)
    img = Image.open(painted).convert("RGB")
    if (img.width * UPSCALE, img.height * UPSCALE) != gen.size:
        print("  AVISO: la textura pintada no coincide con el atlas nuevo; se usa la generada")
        return
    img.resize(gen.size, Image.NEAREST).save(atlas_path)
    print("  textura pintada en Blockbench:", painted.name)


def export(species):
    apply_scale(species)
    apply_blockbench(species)
    atlas_path, atlas_studs = build_atlas(species)
    apply_painted(species, atlas_path)
    data = {
        "name": species["name"],
        "atlasStuds": list(atlas_studs),
        "babySize": species.get("babySize", 0.4),
        **({"pps": species["pps"]} if "pps" in species else {}),
        "palette": {k: v[len(v) // 2] for k, v in species["ramps"].items()} | species.get("solids", {}),
        "parts": species["parts"],
    }
    out = ROOT / "src" / "shared" / "Creatures" / "Data" / f"{species['name']}.json"
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(data, indent=1), encoding="utf-8")
    print("ok", atlas_path.name, out.name)


# ------------------------------------------------------------------------------------------------
# Especies


def cuadrupedo():
    """Cuerpo en tres bloques (anca, vientre, pecho con joroba), cuello y cabeza bajos,
    mandíbula aparte, patas de tres segmentos, cola de tres y mechones en el lomo."""
    P = []
    # Cuerpo: el vientre es la raíz; el pecho adelante es el bloque más grande.
    P.append(part("Mid", "Root", (3.5, 3, 2.25), (0, 3.9, 0.5)))
    P.append(part("Rear", "Mid", (3.25, 2.75, 2.5), (0, -0.1, 1.125), pivot=(0, 0, -1.25), rot=(4, 0, 0)))
    P.append(part("Chest", "Mid", (3.75, 3.25, 2.5), (0, 0.15, -1.125), pivot=(0, 0, 1.25)))
    P.append(part("Hump", "Chest", (2.75, 0.75, 2), (0, 1.75, 0.25), ramp="light", baby=0.5))
    for name, parent, y in (("TuftA", "Mid", 1.6), ("TuftB", "Rear", 1.45), ("TuftC", "Chest", 2.2)):
        P.append(part(name, parent, (0.75, 0.5, 1), (0, y, 0), ramp="dark", baby=0.5))
    # Cabeza
    P.append(part("Neck", "Chest", (2.25, 2, 1.5), (0, 0.25, -1.25), pivot=(0, 0.25, 0.6), rot=(-14, 0, 0), baby=0.8))
    P.append(part("Head", "Neck", (3, 2.25, 2.5), (0, -0.1, -0.75), pivot=(0, 0.1, 1.1), rot=(8, 0, 0), baby=1.45))
    P.append(part("Snout", "Head", (2, 1.25, 1.25), (0, -0.35, -1.25), pivot=(0, 0, 0.6), ramp="light", baby=1.15))
    P.append(part("Jaw", "Head", (2.5, 0.75, 2), (0, -1.125, -0.4), pivot=(0, 0.375, 0.1), ramp="light", baby=1.3))
    mirrored(part("Nostril", "Snout", (0.25, 0.25, 0.1), (0.5, 0.2, -0.68), ramp="dark", flat=True, baby=1.3), P)
    mirrored(part("Socket", "Head", (0.75, 0.5, 0.1), (0.95, 0.55, -1.3), ramp="dark", flat=True, baby=1.6), P)
    mirrored(part("Eye", "Head", (0.25, 0.25, 0.1), (0.95, 0.55, -1.36), ramp="eye", neon=True, baby=1.7), P)
    mirrored(part("Ear", "Head", (0.5, 0.75, 0.5), (1.1, 1.4, 0.7), ramp="dark", baby=1.4), P)
    # Patas: muslo, caña y pata; las de adelante un poco más gruesas.
    mirrored(part("LegFU", "Chest", (1.5, 1.5, 1.5), (1.25, -1.3, -0.25), pivot=(0, 0.5, 0), rot=(-4, 0, 0), ramp="leg", baby=0.75), P)
    mirrored(part("LegFL", "LegFU*", (1.25, 1.25, 1.25), (0, -0.75, 0), pivot=(0, 0.5, 0), rot=(4, 0, 0), ramp="leg", baby=0.75), P)
    mirrored(part("PawF", "LegFL*", (1.5, 0.5, 1.75), (0, -0.625, -0.1), pivot=(0, 0.125, 0), ramp="dark", baby=0.9), P)
    mirrored(part("LegBU", "Rear", (1.5, 1.5, 1.5), (1.05, -1.2, 0.3), pivot=(0, 0.35, 0), rot=(6, 0, 0), ramp="leg", baby=0.75), P)
    mirrored(part("LegBL", "LegBU*", (1.25, 1.25, 1.25), (0, -0.75, 0), pivot=(0, 0.5, 0), rot=(-6, 0, 0), ramp="leg", baby=0.75), P)
    mirrored(part("PawB", "LegBL*", (1.5, 0.5, 1.75), (0, -0.625, -0.1), pivot=(0, 0.125, 0), ramp="dark", baby=0.9), P)
    # Cola en tres segmentos que se achican y se curvan hacia arriba.
    P.append(part("Tail1", "Rear", (1.25, 1.25, 1.25), (0, 0.6, 1.25), pivot=(0, 0, -0.5), rot=(-20, 0, 0), baby=0.8))
    P.append(part("Tail2", "Tail1", (1, 1, 1.25), (0, 0, 0.6), pivot=(0, 0, -0.5), rot=(-15, 0, 0), baby=0.75))
    P.append(part("Tail3", "Tail2", (0.75, 0.75, 1), (0, 0, 0.6), pivot=(0, 0, -0.4), rot=(-10, 0, 0), ramp="dark", baby=0.7))
    return {
        "name": "Cuadrupedo",
        "seed": 3,
        "ramps": {
            "body": [(36, 38, 96), (58, 74, 150), (86, 116, 196), (124, 170, 230), (168, 212, 246)],
            "light": [(58, 74, 150), (86, 116, 196), (124, 170, 230), (158, 200, 242), (196, 230, 250)],
            "leg": [(30, 32, 80), (48, 60, 128), (72, 98, 176), (106, 148, 214), (146, 190, 238)],
            "dark": [(24, 26, 60), (34, 38, 84), (44, 50, 112), (56, 66, 136), (70, 92, 168)],
        },
        "solids": {"eye": (120, 240, 255)},
        "parts": P,
    }


MUSGO_RAMPS = {
    "body": [(196, 88, 116), (228, 118, 146), (244, 146, 170), (250, 172, 192), (254, 198, 212)],
    "belly": [(186, 160, 164), (214, 192, 196), (234, 216, 218), (244, 232, 233), (252, 246, 246)],
    "moss": [(62, 96, 22), (88, 124, 30), (112, 150, 40), (138, 174, 56), (164, 196, 78)],
    "horn": [(160, 70, 98), (190, 94, 122), (214, 118, 146), (230, 142, 166), (242, 166, 186)],
    "dark": [(120, 60, 90), (150, 80, 114), (176, 102, 138), (200, 126, 160), (220, 150, 180)],
}


def musgo():
    """Especie 1 (referencia de Lucas, 2026-11-25): cuerpo en dos bloques con lomos de musgo,
    cuello en dos segmentos, cabeza sin ojos con dos antenas, barba de musgo, patas con rodilla
    y cola larga en cuatro bloques. Rasgo de cría: cabeza y antenas grandes."""
    body = dict(belly=0.35, moss=0.4)
    P = []
    # El anca es la raíz (caderas); el pecho cuelga de ella para poder flexionar la columna.
    P.append(part("Rear", "Root", (4, 3.75, 3.5), (0, 3.9, 1.75), skin=body, baby=(1, 1, 0.8)))
    P.append(part("Chest", "Rear", (4, 3.75, 3.5), (0, 0, -1.75), pivot=(0, 0, 1.75), skin=body, baby=(1, 1, 0.8)))
    for name, parent in (("HumpB", "Rear"), ("HumpF", "Chest")):
        P.append(part(name, parent, (2.75, 0.75, 2.5), (0, 2.25, 0), skin=dict(moss=0.9, mossTop=True), baby=0.6))
    # Cuello en dos segmentos inclinados hacia adelante y arriba.
    P.append(part("Neck1", "Chest", (1.5, 1.5, 1.75), (0, 1.25, -1.5), pivot=(0, 0, 0.75), rot=(38, 0, 0), skin=dict(belly=0.3, moss=0.3), baby=0.85))
    P.append(part("Neck2", "Neck1", (1.25, 1.25, 1.75), (0, 0, -0.75), pivot=(0, 0, 0.75), rot=(8, 0, 0), skin=dict(belly=0.3, moss=0.25), baby=0.85))
    P.append(part("Head", "Neck2", (2.25, 1.75, 2.25), (0, 0, -0.75), pivot=(0, -0.2, 0.6), rot=(-46, 0, 0), skin=dict(belly=0.45, moss=0.15), baby=1.9))
    # Antenas: dos segmentos cada una, hacia atrás y un poco abiertas.
    mirrored(part("Ant1", "Head", (0.45, 1.1, 0.45), (0.55, 0.875, 0.35), pivot=(0, -0.5, 0), rot=(30, 0, -14), ramp="horn", baby=1.7), P)
    mirrored(part("Ant2", "Ant1*", (0.4, 1, 0.4), (0, 0.5, 0), pivot=(0, -0.45, 0), rot=(8, 0, 0), ramp="horn", baby=1.7), P)
    # Barba de musgo colgando del cuello.
    P.append(part("Beard1", "Neck1", (1.25, 1.5, 0.5), (0, -0.6, -0.4), pivot=(0, 0.7, 0), rot=(-38, 0, 0), ramp="moss", baby=0.7))
    P.append(part("Beard2", "Beard1", (1, 1.25, 0.4), (0, -0.7, 0), pivot=(0, 0.6, 0), ramp="moss", baby=0.7))
    # Patas: muslo y caña con rodilla.
    leg = dict(moss=0.35)
    low = dict(belly=0.55, moss=0.2)
    mirrored(part("LegFU", "Chest", (1.5, 1.75, 1.5), (1.25, -1.6, -0.5), pivot=(0, 0.75, 0), skin=leg, baby=0.8), P)
    mirrored(part("LegFL", "LegFU*", (1.5, 1.75, 1.5), (0, -0.875, 0), pivot=(0, 0.875, 0), skin=low, baby=0.8), P)
    mirrored(part("LegBU", "Rear", (1.5, 1.75, 1.5), (1.25, -1.6, 0.6), pivot=(0, 0.75, 0), skin=leg, baby=0.8), P)
    mirrored(part("LegBL", "LegBU*", (1.5, 1.75, 1.5), (0, -0.875, 0), pivot=(0, 0.875, 0), skin=low, baby=0.8), P)
    # Cola larga: cuatro bloques que se afinan. Desde cría ya es una cola de verdad (Lucas 2026-12-02: con la
    # cola cortita el coletazo de la cría no tenía sentido): mismo grosor relativo que el cuerpo, un poco más corta.
    prev, plen = "Rear", 3.5
    for i, (w, h, l) in enumerate(((2, 1.75, 3.5), (1.5, 1.4, 3.25), (1.25, 1.1, 3), (1, 0.9, 2.75)), 1):
        P.append(part(f"Tail{i}", prev, (w, h, l), (0, 0.85 if i == 1 else 0, plen / 2), pivot=(0, 0, -l / 2),
                      rot=(-4 if i == 1 else 2, 0, 0), skin=dict(moss=0.4), baby=(1, 1, 0.8)))
        prev, plen = f"Tail{i}", l
    # Dos púas en la punta de la cola, una para cada lado, curvadas un poco hacia arriba y hacia atrás (como las
    # del estegosaurio). Dos tramos: la base sale hacia afuera y la punta dobla hacia arriba.
    mirrored(part("TailSpike", "Tail4", (0.4, 1.3, 0.4), (0.35, 0.15, 0.75), pivot=(0, -0.6, 0), rot=(-40, 0, -55),
                  ramp="horn", baby=0.8), P)
    mirrored(part("TailSpikeTip", "TailSpike*", (0.3, 0.9, 0.3), (0, 0.6, 0), pivot=(0, -0.4, 0), rot=(-8, 0, 30),
                  ramp="horn", baby=0.8), P)
    return {"name": "Musgo", "seed": 11, "babySize": 0.38, "ramps": MUSGO_RAMPS, "parts": P}


def huevo_musgo():
    """Huevo escalonado: capas en cruz (dos cajas cruzadas por capa) y tapa de musgo."""
    P = []
    prev, prev_h = "Root", 0
    layers = ((2.5, 0.75, 0, 1), (3.25, 1.5, 0.15, 0.6), (3, 1.25, 0.45, 0), (2.5, 0.75, 0.6, 0), (1.75, 0.5, 1, 0))
    for i, (w, h, moss, belly) in enumerate(layers, 1):
        skin = dict(belly=belly, moss=moss, mossTop=i >= 3)
        joint = (0, h / 2, 0) if prev == "Root" else (0, (prev_h + h) / 2, 0)
        P.append(part(f"Capa{i}", prev, (w, h, w - 0.75), joint, skin=skin))
        P.append(part(f"Cruz{i}", f"Capa{i}", (w - 0.75, h, w), (0, 0, 0), skin=skin))
        prev, prev_h = f"Capa{i}", h
    return {"name": "HuevoMusgo", "seed": 5, "ramps": MUSGO_RAMPS, "parts": P}


GRIETA_RAMPS = {
    "body": [(90, 30, 30), (116, 42, 40), (138, 56, 52), (158, 72, 66), (176, 90, 82)],
    "belly": [(124, 62, 58), (146, 80, 74), (166, 98, 90), (182, 116, 106), (196, 134, 122)],
    "crack": [(64, 22, 24), (78, 28, 30), (92, 34, 36), (104, 42, 42), (116, 50, 48)],
    "dark": [(70, 26, 28), (88, 34, 36), (104, 42, 44), (120, 52, 52), (136, 62, 60)],
    "moss": [(112, 40, 40), (142, 56, 54), (168, 74, 68), (190, 94, 86), (208, 116, 106)],
}


def grieta():
    """Especie 2 (referencia de Lucas, 2026-11-26): carnívora BÍPEDA de piel de roca roja agrietada.
    Según la planilla (frente y atrás muestran solo dos patas): cuerpo horizontal sobre dos patas en
    las caderas (muslo grueso, caña y pie con dedos hacia adelante), pecho grande adelante con hombros
    marcados, cuello corto, cabeza formada por los pétalos de la estrella, púas en el lomo y cola larga
    de contrapeso que baja hacia el suelo y se enrosca al final. Nada brilla.
    Rasgo de cría: la cabeza/boca grande."""
    rock = dict(belly=0.3, cracks=0.5)
    P = []
    # Cuerpo: caderas (raíz, sobre las patas) y pecho grande adelante, un poco más alto.
    P.append(part("Rear", "Root", (3, 3.4, 3), (0, 5.3, 0), skin=rock, baby=(1, 1, 0.85)))
    # Columna arqueada hacia abajo: el lomo más alto está en las caderas y el pecho baja hacia adelante.
    # Arco en bloques escalonados: caderas (lo más alto) -> lomo -10° -> pecho otros -10°, y la cola
    # baja del otro lado. Cada bloque gira respecto del anterior, así el arco se lee de perfil.
    P.append(part("Spine", "Rear", (3.3, 3.8, 2.2), (0, 0.1, -1.5), pivot=(0, 0, 1.1), rot=(-10, 0, 0), skin=rock, baby=(1, 1, 0.85)))
    P.append(part("Chest", "Spine", (3.6, 4, 2.8), (0, 0, -1.1), pivot=(0, 0, 1.4), rot=(-10, 0, 0), skin=rock, baby=(1, 1, 0.85)))
    # Cuello y cabeza: la cabeza ES la estrella. Un núcleo chico (oculto entre los pétalos) y cinco
    # pétalos grandes de dos segmentos que, cerrados, forman el capullo en gota; al abrir muestran la
    # boca. Sin bloque cuadrado a la vista.
    P.append(part("Neck1", "Chest", (1.8, 1.8, 1.2), (0, 0.3, -1.4), pivot=(0, 0, 0.6), rot=(6, 0, 0), skin=rock, baby=0.9))
    P.append(part("Neck2", "Neck1", (1.5, 1.5, 1), (0, 0, -0.6), pivot=(0, 0, 0.5), rot=(6, 0, 0), skin=rock, baby=0.9))
    P.append(part("HeadBack", "Neck2", (1.6, 1.6, 0.8), (0, 0, -0.5), pivot=(0, 0, 0.4), rot=(6, 0, 0), skin=dict(cracks=0.4), baby=1.2))
    P.append(part("Head", "HeadBack", (1.5, 1.5, 0.6), (0, 0, -0.4), pivot=(0, 0, 0.3), skin=dict(cracks=0.3), baby=1.25))
    # Fondo de la boca (oscuro, sin brillo) y anillo de dientes, en el frente del núcleo.
    P.append(part("Maw", "Head", (1.1, 1.1, 0.15), (0, 0, -0.33), ramp="maw", flat=True, baby=1.25))
    for i in range(12):
        a = math.radians(i * 30)
        P.append(part(f"Tooth{i + 1}", "Head", (0.15, 0.22, 0.1), (math.sin(a) * 0.55, math.cos(a) * 0.55, -0.38),
                      rot=(0, 0, -i * 30), ramp="tooth", flat=True, baby=1.25))
    # Cinco pétalos de dos segmentos que forman la cabeza, con dientes chicos en la cara de adentro.
    for i in range(5):
        a = i * 72
        r = math.radians(a)
        base, tip = f"Petal{i + 1}", f"PetalTip{i + 1}"
        P.append(part(base, "Head", (1.45, 1.7, 0.35), (math.sin(r) * 0.4, math.cos(r) * 0.4, -0.3),
                      pivot=(0, -0.85, 0), rot=(0, 0, -a), tilt=(-43, 0, 0), skin=dict(cracks=0.3), baby=1.25))
        P.append(part(tip, base, (1.15, 1.4, 0.3), (0, 0.85, 0), pivot=(0, -0.7, 0), tilt=(-30, 0, 0),
                      skin=dict(cracks=0.3), baby=1.25))
        # Remate en semipunta: dos escalones que se afinan al final del flagelo.
        P.append(part(f"PetalPoint{i + 1}", tip, (0.75, 0.5, 0.26), (0, 0.7, 0), pivot=(0, -0.25, 0), skin=dict(cracks=0.2), baby=1.25))
        P.append(part(f"PetalPointTip{i + 1}", f"PetalPoint{i + 1}", (0.38, 0.35, 0.22), (0, 0.25, 0), pivot=(0, -0.17, 0),
                      skin=dict(cracks=0.1), baby=1.25))
        # Tres filas de dientes por segmento (centro y dos a los costados, pedido de Lucas).
        k = 0
        for x in (-0.45, 0, 0.45):
            for y in (-0.45, 0, 0.45):
                k += 1
                P.append(part(f"PetalTooth{i + 1}{k}", base, (0.16, 0.18, 0.12), (x, y, -0.22),
                              ramp="tooth", flat=True, baby=1.25))
        k = 0
        for x in (-0.35, 0, 0.35):
            for y in (-0.35, 0, 0.35):
                k += 1
                P.append(part(f"PetalTipTooth{i + 1}{k}", tip, (0.14, 0.16, 0.1), (x, y, -0.19),
                              ramp="tooth", flat=True, baby=1.25))
    # Dos patas de raptor (pedido de Lucas, 2026-11-26: "como las de un velociraptor"), digitígradas:
    # muslo grande y ancho hacia adelante (rodilla adelante), caña larga hacia atrás, metatarso hacia
    # adelante (el talón levantado es la articulación que se ve "al revés") y solo los dedos en el piso.
    # El metatarso va paralelo al muslo (el animador lo mantiene así: pantógrafo) y la base del
    # metatarso queda justo debajo de la cadera:
    #   muslo 3.0 a 35° adelante (1.72) + metatarso 1.8 a 35° (1.03) = caña 3.6 a 49.8° atrás (2.75)
    # La cría ya tiene patas largas (babyScale > 1).
    mirrored(part("LegBU", "Rear", (1.7, 3.8, 2.6), (1.85, -0.6, -1.5), pivot=(0, 1.3, 0), rot=(35, 0, 0),
                  skin=rock, baby=1.1), P)
    mirrored(part("LegBL", "LegBU*", (1.25, 3.9, 1.35), (0, -1.7, 0), pivot=(0, 1.75, 0), rot=(-84.8, 0, 0),
                  skin=rock, baby=1.15), P)
    mirrored(part("LegBM", "LegBL*", (0.95, 1.95, 1.0), (0, -1.85, 0), pivot=(0, 0.825, 0), rot=(84.8, 0, 0),
                  skin=rock, baby=1.15), P)
    # Pie: base chica de los dedos (lo único que apoya) y tres dedos que se abren poco, como un raptor.
    mirrored(part("Foot", "LegBM*", (1.4, 0.55, 1.3), (0, -0.975, 0), pivot=(0, 0.275, 0.2), rot=(-35, 0, 0),
                  skin=dict(cracks=0.3), baby=1.0), P)
    # Pies grandes respecto de la pata (pedido de Lucas): dedos y garras 1.5 veces más grandes.
    for j, (yaw, ln) in enumerate(((18, 1.5), (0, 1.95), (-18, 1.5)), 1):
        mirrored(part(f"Toe{j}", "Foot*", (0.45, 0.5, ln), (0, -0.04, -0.4), pivot=(0, 0, ln / 2), rot=(0, yaw, 0),
                      skin=dict(cracks=0.2), baby=1.0), P)
        # Punta de cada dedo: una garra que se afina en dos bloques y apunta hacia abajo y adelante.
        mirrored(part(f"Claw{j}", f"Toe{j}*", (0.36, 0.36, 0.65), (0, 0, -ln / 2), pivot=(0, 0, 0.3), rot=(-8, 0, 0),
                      ramp="dark", baby=1.0), P)
        mirrored(part(f"ClawTip{j}", f"Claw{j}*", (0.2, 0.2, 0.5), (0, -0.03, -0.32), pivot=(0, 0, 0.22), rot=(-8, 0, 0),
                      ramp="dark", baby=1.0), P)
    # Cola de contrapeso (~1.4 veces el cuerpo, como en la planilla): seis bloques que se afinan, bajan
    # hacia el suelo y se enroscan al final, sin quedar más abajo que los pies.
    prev, plen = "Rear", 3
    # La cola es la continuación del cuerpo: el primer bloque casi del grosor de la cadera y centrado con
    # ella, y se afina hacia la punta. Todas crecen igual que el cuerpo (en las crías solo es más corta),
    # así el paso de torso a cola es el mismo en todas las edades (pedido de Lucas).
    sizes = ((2.7, 3.0), (2.15, 2.25), (1.65, 1.65), (1.25, 1.2), (0.95, 0.85), (0.7, 0.65))
    for i, (w, h) in enumerate(sizes, 1):
        P.append(part(f"Tail{i}", prev, (w, h, 1.9), (0, 0, plen / 2), pivot=(0, 0, -0.95),
                      rot=(18 if i == 1 else 6.5, 16 if i >= 5 else 0, 0), skin=dict(belly=0.25, cracks=0.4),
                      baby=(1, 1, 0.7)))
        prev, plen = f"Tail{i}", 1.9
    # Púas en el lomo, del pecho a la cola, inclinadas hacia atrás.
    spikes = (("Chest", -0.8, 2), ("Chest", 0.6, 2), ("Spine", 0, 1.9), ("Rear", -0.6, 1.7), ("Rear", 0.7, 1.7),
              ("Tail1", 0, 1.5), ("Tail2", 0, 1.1), ("Tail3", 0, 0.8))
    # Articuladas en dos tramos (el animador las hace tambalear) y apenas más largas: 0.7 + 0.55.
    for i, (parent, z, top) in enumerate(spikes, 1):
        P.append(part(f"Spike{i}", parent, (0.3, 0.7, 0.3), (0, top, z), pivot=(0, -0.35, 0), rot=(30, 0, 0),
                      ramp="dark", baby=0.5))
        P.append(part(f"SpikeTip{i}", f"Spike{i}", (0.2, 0.55, 0.2), (0, 0.35, 0), pivot=(0, -0.275, 0),
                      rot=(8, 0, 0), ramp="dark", baby=0.5))
    return {
        "name": "Grieta",
        "seed": 21,
        "scale": 0.6,  # adulta a la mitad del tamaño de Musgo (pedido de Lucas)
        "babySize": 0.65,  # cría al 65% de la adulta: menos diferencia entre etapas
        "ramps": GRIETA_RAMPS,
        "solids": {"maw": (24, 20, 30), "tooth": (232, 226, 212)},
        "parts": P,
    }


def huevo_grieta():
    """Huevo de roca roja agrietada (sin planilla de Lucas: armado a ojo con la misma forma)."""
    P = []
    prev, prev_h = "Root", 0
    layers = ((2.5, 0.75), (3.25, 1.5), (3, 1.25), (2.5, 0.75), (1.75, 0.5))
    for i, (w, h) in enumerate(layers, 1):
        skin = dict(belly=0.5 if i == 1 else 0, cracks=0.7)
        joint = (0, h / 2, 0) if prev == "Root" else (0, (prev_h + h) / 2, 0)
        P.append(part(f"Capa{i}", prev, (w, h, w - 0.75), joint, skin=skin))
        P.append(part(f"Cruz{i}", f"Capa{i}", (w - 0.75, h, w), (0, 0, 0), skin=skin))
        prev, prev_h = f"Capa{i}", h
    return {"name": "HuevoGrieta", "seed": 22, "scale": 0.7, "ramps": GRIETA_RAMPS, "parts": P}


HERMITANO_RAMPS = {
    # Piedra (pedido de Lucas, 2026-11-28): caparazón de roca gris irregular; patas y piel de piedra con
    # musgo. Grises casi neutros (tirarlos a marrón los dejaba rosados con la luz de Roblox) y musgo
    # oscuro: con la luz el verde se aclara mucho.
    "stone": [(54, 50, 44), (66, 62, 55), (80, 75, 67), (94, 89, 81), (108, 103, 94)],
    "crack": [(31, 28, 24), (37, 34, 30), (43, 40, 35), (51, 48, 43), (59, 56, 50)],
    "belly": [(43, 40, 35), (51, 48, 43), (61, 58, 52), (71, 67, 61), (81, 77, 70)],
    "moss": [(34, 44, 18), (42, 54, 22), (52, 64, 28), (62, 76, 34), (74, 88, 40)],
    "dark": [(22, 21, 20), (28, 27, 26), (34, 33, 31), (42, 41, 39), (50, 49, 47)],
}


def _mat_y(a):
    c, s = math.cos(a), math.sin(a)
    return [[c, 0, s], [0, 1, 0], [-s, 0, c]]


def _mat_z(a):
    c, s = math.cos(a), math.sin(a)
    return [[c, -s, 0], [s, c, 0], [0, 0, 1]]


def _mul(a, b):
    return [[sum(a[i][k] * b[k][j] for k in range(3)) for j in range(3)] for i in range(3)]


def _T(a):
    return [[a[j][i] for j in range(3)] for i in range(3)]


def _rot_to(d):
    """Giro que lleva el eje -Y de una pieza a la dirección d (primero abre en Z, después gira en Y)."""
    x, y, z = d
    n = math.sqrt(x * x + y * y + z * z)
    x, y, z = x / n, y / n, z / n
    th = math.acos(max(-1, min(1, -y)))
    ph = math.atan2(-z, x) if abs(x) + abs(z) > 1e-6 else 0
    return _mul(_mat_y(ph), _mat_z(th))


def _euler(m):
    """Ángulos (grados) tales que CFrame.Angles(x, y, z) = Rx*Ry*Rz = m."""
    ry = math.asin(max(-1, min(1, m[0][2])))
    rx = math.atan2(-m[1][2], m[2][2])
    rz = math.atan2(-m[0][1], m[0][0])
    return (round(math.degrees(rx), 2), round(math.degrees(ry), 2), round(math.degrees(rz), 2))


def limb(P, parent, joint, segs, **kw):
    """Cadena de piezas del lado derecho (+X) que cuelgan de su articulación (pivote arriba, eje -Y);
    mirrored() arma el lado izquierdo. segs: (nombre, (ancho, largo, prof), dirección, extra).
    La dirección es en el espacio del cuerpo; cada pieza gira respecto de la anterior."""
    R = [[1, 0, 0], [0, 1, 0], [0, 0, 1]]
    par, j = parent, joint
    for name, (w, ln, dp), d, extra in segs:
        Rw = _rot_to(d)
        opts = dict(kw)
        opts.update(extra or {})
        mirrored(part(name, par, (w, ln, dp), j, pivot=(0, ln / 2, 0), rot=_euler(_mul(_T(R), Rw)), **opts), P)
        R, par, j = Rw, name + "*", (0, -ln / 2, 0)
    return R


def hermitano():
    """Especie 3 (planilla de Lucas, 2026-11-27): omnívoro acorazado, cruza de cangrejo ermitaño y mulita.
    Lectura de la planilla (frente, perfil, arriba y 3/4): caparazón grande como una losa redonda de
    musgo, con laterales verticales hondos que chorrean y el techo en domo bajo; piedras grises,
    florcitas blancas y mechones de pasto arriba. Debajo, un cuerpo oscuro con 2 barras de la boca y
    2 flagelos. 6 patas cortas y gruesas de cangrejo (3 por lado, en abanico: adelante, al costado y
    atrás), cada una con 3 falanges: la primera sale de abajo del caparazón hacia afuera hasta la
    rodilla, la segunda baja casi vertical y la tercera termina en punta. 2 pinzas adelante con 3
    falanges (brazo con piedras, muñeca y mano grande) más el dedo móvil. Sin cola ni ojos. Nada brilla.
    Entre cría y adulto solo cambia el tamaño (babyScale 1 en todo)."""
    P = []
    # Cuerpo bajo el caparazón (Rear, de 1.6 a 3.6 del piso) y frente con la boca (Chest).
    BODY_Y, BODY_H = 2.6, 2.0
    skinM = dict(moss=0.5, cracks=0.2, belly=0.3)  # piel: piedra con musgo
    P.append(part("Rear", "Root", (5.0, BODY_H, 5.25), (0, BODY_Y, 0.35), ramp="stone", skin=skinM))
    P.append(part("Chest", "Rear", (3.75, 1.75, 1.25), (0, -0.1, -2.6), pivot=(0, 0, 0.625), ramp="stone", skin=skinM))
    # Boca (frente de la planilla: cuatro barras): las dos del centro fijas y las dos de afuera son los
    # flagelos, de tres tramos, que se mueven siempre.
    mirrored(part("Mouth", "Chest", (0.5, 1.0, 0.35), (0.35, -0.6, -0.55), pivot=(0, 0.5, 0), rot=(8, 0, 0), ramp="dark"), P)
    mirrored(part("Flag1", "Chest", (0.45, 0.6, 0.4), (1.0, -0.6, -0.55), pivot=(0, 0.3, 0), rot=(10, 0, 4), ramp="moss"), P)
    mirrored(part("Flag2", "Flag1*", (0.4, 0.5, 0.35), (0, -0.3, 0), pivot=(0, 0.25, 0), rot=(6, 0, 0), ramp="moss"), P)
    mirrored(part("Flag3", "Flag2*", (0.3, 0.45, 0.3), (0, -0.25, 0), pivot=(0, 0.225, 0), rot=(6, 0, 0), ramp="dark"), P)

    # Caparazón de piedra (pedido de Lucas, 2026-11-28): falda de laterales verticales y domo, en capas de
    # cuatro cajas en cruz; cada caja corrida y de ancho distinto al azar para que el contorno sea
    # irregular como una roca, con grietas. Inclinado 6° (adelante más alto), como el perfil.
    W, SKIRT_BOT, SKIRT_TOP, DOME = 9.5, 3.1, 4.5, 2.9
    rock = dict(cracks=0.45, moss=0.08, bevel=True)
    sk_h = SKIRT_TOP - SKIRT_BOT
    layers = [(W, sk_h, (SKIRT_BOT + sk_h / 2) - BODY_Y - (BODY_H / 2 + sk_h / 2))]
    for t in (0.25, 0.75, 1.25, 1.75, 2.25, 2.65):
        w = round(W * max(0.0, 1 - (t / DOME) ** 2) ** 0.5 * 4) / 4
        layers.append((w, 0.5, 0))
    rr = random.Random(77)

    def q(v):
        return round(v * 4) / 4

    prev, prev_top = "Rear", BODY_H / 2
    for i, (w, h, dy) in enumerate(layers, 1):
        name = f"Shell{i}"
        boxes = ((0.9, 0.72), (0.72, 0.9), (1.0, 0.42), (0.42, 1.0))
        for k, (fx, fz) in enumerate(boxes):
            jx, jz = rr.choice((-0.5, -0.25, 0, 0.25, 0.5)), rr.choice((-0.5, -0.25, 0, 0.25, 0.5))
            sw = rr.choice((-0.5, -0.25, 0, 0.25))
            size = (max(1, q(w * fx) + sw), h, max(1, q(w * fz) + sw))
            if k == 0:
                P.append(part(name, prev, size, (0, prev_top + h / 2 + dy, 0), rot=(6, 0, 0) if i == 1 else None,
                              ramp="stone", skin=rock))
            else:
                P.append(part("Shell" + "XYZ"[k - 1] + str(i), name, size, (jx, 0, jz), ramp="stone", skin=rock))
        prev, prev_top = name, h / 2
    # Lóbulo de atrás que baja (el abdomen del ermitaño, como en el perfil).
    P.append(part("ShellBack", "Shell1", (6.5, 1.75, 2.75), (0, -sk_h / 2 - 0.4, 2.6), ramp="stone", skin=rock))

    # Lo que va arriba del domo se ubica por (x, z) sobre la capa más alta que lo cubre.
    def on_dome(x, z, lift):
        z -= 0.35  # el caparazón está centrado en el cuerpo, que está corrido 0.35 atrás
        for i in range(len(layers), 0, -1):
            w, h = layers[i - 1][0], layers[i - 1][1]
            if math.hypot(x, z) <= w * 0.46:
                return f"Shell{i}", (x, h / 2 + lift, z)
        return "Shell1", (x, layers[0][1] / 2 + lift, z)

    # Bultos de roca que rompen el contorno: alrededor de la falda y algunos sobre el domo.
    lumps = []
    for k in range(10):
        ang = k / 10 * 2 * math.pi + rr.uniform(-0.2, 0.2)
        lumps.append(("Shell1", (math.sin(ang) * W * 0.47, rr.uniform(-0.3, 0.4), math.cos(ang) * W * 0.47 - 0.35),
                      rr.choice((1.25, 1.5, 1.75)), rr.uniform(-40, 40)))
    for x, z, sz in ((-1.6, -1.2, 1.25), (1.4, -0.8, 1.5), (2.4, 1.2, 1.25), (-0.8, 1.6, 1.5), (-2.8, 0.6, 1.25), (0.6, 0.0, 1.0)):
        par, pos = on_dome(x, z, sz * 0.15)
        lumps.append((par, pos, sz, rr.uniform(-40, 40)))
    for i, (par, pos, sz, yaw) in enumerate(lumps, 1):
        P.append(part(f"Stone{i}", par, (sz, q(sz * 0.75), sz), pos, rot=(rr.uniform(-8, 8), yaw, rr.uniform(-8, 8)),
                      ramp="stone", skin=dict(cracks=0.5, bevel=True)))
    # Florcitas blancas con centro amarillo, apoyadas sobre el musgo.
    flowers = ((-1.8, 0.2), (2.0, -0.6), (3.1, 2.2), (0.6, -1.8))
    for i, (x, z) in enumerate(flowers, 1):
        par, pos = on_dome(x, z, 0.03)
        # Cruz de pétalos blancos (como en la planilla) con el centro amarillo.
        P.append(part(f"Flower{i}", par, (0.6, 0.06, 0.2), pos, rot=(0, 45 * (i % 2), 0), ramp="flower", flat=True))
        P.append(part(f"FlowerX{i}", f"Flower{i}", (0.2, 0.06, 0.6), (0, 0, 0), ramp="flower", flat=True))
        P.append(part(f"FlowerC{i}", f"Flower{i}", (0.2, 0.08, 0.2), (0, 0.01, 0), ramp="pollen", flat=True))
    # Mechones de pasto: dos o tres tramos finos que se mecen (el animador los mueve como antenas).
    tufts = ((-0.9, -0.6, 3), (-0.3, -0.9, 3), (-2.2, -0.9, 2), (1.9, -1.2, 2), (-2.9, -1.6, 2), (0.9, 0.5, 2), (-1.4, -2.4, 2))
    for i, (x, z, n) in enumerate(tufts, 1):
        prev, plen = None, None
        for k in range(1, n + 1):
            ln = 0.6 if k == 1 else 0.5
            if k == 1:
                prev, j = on_dome(x, z, -0.1)
            else:
                j = (0, plen / 2, 0)
            lean = (i * 37 % 30) - 15
            P.append(part(f"Grass{i}_{k}", prev, (0.25, ln, 0.25), j, pivot=(0, -ln / 2, 0),
                          rot=(lean if k == 1 else 12, 0, (i * 23 % 24) - 12), ramp="moss"))
            prev, plen = f"Grass{i}_{k}", ln

    # Patas: 3 por lado, en abanico (adelante 28°, costado, atrás 28°). Salen de abajo de la falda:
    # falange 1 hacia afuera y un poco arriba hasta la rodilla (justo afuera del caparazón), falange 2
    # baja casi vertical, falange 3 en punta.
    hip_y = -0.2  # en el espacio del cuerpo (2.4 del piso)
    # Rodilla alta y pie más adentro: en reposo la pata queda doblada (65% de su largo), así le sobra
    # alcance para caminar y girar (casi estirada, el pie no llegaba y las patas se veían raras).
    knee = (5.4, 3.7)  # (distancia al centro, alto): asoma por fuera de la falda
    ankle = (6.0, 1.0)
    hip_r = 2.3
    for n, (z, yaw) in enumerate(((-1.6, 28), (0.1, 0), (1.7, -28)), 1):
        a = math.radians(yaw)

        def out(h, v, a=a):
            return (h * math.cos(a), v, -h * math.sin(a))

        hy = BODY_Y + hip_y
        f_len = math.hypot(knee[0] - hip_r, knee[1] - hy)
        t_len = math.hypot(ankle[0] - knee[0], ankle[1] - knee[1])
        limb(P, "Rear", (hip_r, hip_y, z), (
            (f"Leg{n}A", (1.6, round(f_len * 4) / 4, 1.6), out(knee[0] - hip_r, knee[1] - hy), dict(ramp="stone", skin=dict(moss=0.6, mossTop=True, cracks=0.15))),
            (f"Leg{n}B", (1.5, round(t_len * 4) / 4, 1.5), out(ankle[0] - knee[0], ankle[1] - knee[1]), dict(ramp="stone", skin=skinM)),
            (f"Leg{n}C", (1.0, 1.25, 1.0), out(0.1, -1.1), dict(ramp="stone", skin=dict(belly=0.5, cracks=0.2, moss=0.2))),
        ))
    # Pinzas (más cortas, pedido de Lucas): brazo hacia adelante, afuera y arriba, muñeca que baja y una
    # mano corta; la última falange está partida al medio a lo largo: la mitad de afuera (ClawJaw) fija y
    # la de adentro (ClawFinger) se abre y se cierra.
    # Pinzas (dibujo de Lucas, 2026-11-30): desde el hombro, debajo del frente, la primera falange baja un poco
    # hacia afuera; después la pinza, que es lo más grande del brazo, vuelve hacia adentro y abajo y se parte
    # en dos en la punta. Todo hacia abajo (nada hacia adelante) y sin tocar el piso.
    # Ronda 2 (Lucas, 2026-11-30): hombros más separados y todo el brazo girado 20° hacia adelante alrededor
    # del hombro (el hombro queda fijo).
    def fwd20(d):
        c, sn = math.cos(math.radians(20)), math.sin(math.radians(20))
        return (d[0], d[1] * c - d[2] * sn, d[1] * sn + d[2] * c)  # abajo -> abajo y adelante (-Z)

    limb(P, "Chest", (2.9, -0.2, -0.3), (
        ("ClawA", (0.9, 0.9, 0.9), fwd20((0.35, -1, -0.1)), dict(ramp="stone", skin=dict(moss=0.6, mossTop=True, cracks=0.15))),
        ("ClawB", (0.8, 0.45, 0.8), fwd20((0.1, -1, 0)), dict(ramp="stone", skin=skinM)),
        ("ClawHand", (1.3, 1.2, 1.2), fwd20((-1, -0.2, -0.1)), dict(ramp="stone", skin=skinM)),
    ))
    for nm, x in (("ClawJaw", 0.32), ("ClawFinger", -0.32)):
        mirrored(part(nm, "ClawHand*", (0.6, 0.7, 1.0), (x, -0.5, 0), pivot=(0, 0.35, 0), ramp="stone",
                      skin=dict(belly=0.4, cracks=0.2)), P)
        mirrored(part(f"{nm}Tip", f"{nm}*", (0.45, 0.3, 0.8), (0, -0.35, 0), pivot=(0, 0.15, 0), ramp="dark"), P)
    return {
        "name": "Hermitano",
        "seed": 31,
        "babySize": 0.3,  # solo cambia el tamaño: la cría es un adulto chico
        "ramps": HERMITANO_RAMPS,
        "solids": {"flower": (238, 236, 222), "pollen": (230, 178, 64)},
        "parts": P,
    }


def huevo_hermitano():
    """Huevo de piedra con musgo arriba y alguna piedrita (sin planilla de Lucas: armado a ojo)."""
    P = []
    prev, prev_h = "Root", 0
    layers = ((2.5, 0.75, 0, 0.6), (3.25, 1.5, 0.2, 0.3), (3, 1.25, 0.5, 0), (2.5, 0.75, 0.7, 0), (1.75, 0.5, 1, 0))
    for i, (w, h, moss, belly) in enumerate(layers, 1):
        skin = dict(belly=belly, moss=moss, mossTop=i >= 3)
        joint = (0, h / 2, 0) if prev == "Root" else (0, (prev_h + h) / 2, 0)
        P.append(part(f"Capa{i}", prev, (w, h, w - 0.75), joint, ramp="stone", skin=skin))
        P.append(part(f"Cruz{i}", f"Capa{i}", (w - 0.75, h, w), (0, 0, 0), ramp="stone", skin=skin))
        prev, prev_h = f"Capa{i}", h
    P.append(part("Piedra1", "Capa3", (0.6, 0.45, 0.6), (0.9, 0.6, 0.3), rot=(0, 30, 0), ramp="dark"))
    P.append(part("Piedra2", "Capa4", (0.45, 0.35, 0.45), (-0.6, 0.35, -0.5), rot=(0, -20, 0), ramp="dark"))
    ramps = dict(HERMITANO_RAMPS, belly=HERMITANO_RAMPS["dark"])
    return {"name": "HuevoHermitano", "seed": 32, "scale": 0.8, "ramps": ramps, "parts": P}

VIGIA_RAMPS = {
    "body": [(78, 30, 92), (100, 40, 116), (122, 52, 138), (142, 66, 156), (160, 84, 172)],
    "belly": [(176, 104, 170), (196, 124, 188), (212, 144, 202), (224, 162, 212), (234, 182, 222)],
    "moss": [(28, 34, 96), (36, 44, 118), (46, 56, 140), (58, 70, 160), (72, 86, 176)],
    "dark": [(40, 18, 56), (52, 24, 72), (64, 30, 88), (78, 38, 104), (92, 48, 120)],
}


def vigia():
    """Especie 4 (planilla de Lucas, 2026-11-29, docs/referencias/especie4_planilla.png): herbívora
    CUADRÚPEDA muy alta, como una jirafa grande. Frente 4 patas, costado 4, arriba 4. Cuello largo casi
    vertical, cabeza chica con dos lóbulos planos a los costados (T), dos antenas con bolita azul,
    cresta de púas cortas en el lomo, cola corta en abanico. Violeta, panza rosa, lomo y cabeza azules.
    Ataques: mazazo con la cabeza desde arriba (clic izq.) y pisotón (clic der.).
    Rasgo de cría: cabeza grande, cuello y lóbulos cortos, patas largas desde chica."""
    body = dict(belly=0.3, moss=0.12, mossTop=True)  # pocas manchas grandes (con más parecía camuflaje)
    P = []
    # Cuerpo: anca (raíz) y pecho, apenas más alto adelante. Vientre a 7.65 studs del piso: patas largas
    # como en la planilla (comparada lado a lado: con 5.8 el cuerpo se veía grande y pesado).
    P.append(part("Rear", "Root", (3.5, 3.6, 3.5), (0, 9.45, 1.75), skin=body, baby=(1, 1, 0.8)))
    P.append(part("Chest", "Rear", (3.75, 3.9, 3.5), (0, 0.15, -1.75), pivot=(0, 0, 1.75), skin=body, baby=(1, 1, 0.8)))
    # Cuello en cuatro tramos que se afinan: nace inclinado hacia adelante y termina vertical
    # (70° + 6 + 6 + 4 = 86°). Adelante rosa (cara de abajo del tramo), atrás azul (cara de arriba).
    neck = dict(belly=0.35, moss=0.1, mossTop=True)
    prev, plen, j = "Chest", 0, (0, 1.1, -1.1)
    for i, (w, ln, r) in enumerate(((1.4, 2.1, 70), (1.25, 2.0, 6), (1.1, 2.0, 6), (1.0, 1.9, 4)), 1):
        P.append(part(f"Neck{i}", prev, (w, w, ln), j if i == 1 else (0, 0, -plen / 2), pivot=(0, 0, ln / 2),
                      rot=(r, 0, 0), skin=neck, baby=(1, 1, 0.55)))
        prev, plen = f"Neck{i}", ln
    # Cabeza horizontal, la nariz apenas hacia abajo; el cuello entra por atrás y abajo.
    # Sin cabeza, ojos ni boca (pedido de Lucas, 2026-11-29): la "cabeza" es un solo cuerno que cruza de lado a
    # lado, recto visto de frente y curvado hacia atrás visto desde arriba, como un paréntesis. La pieza del
    # centro se sigue llamando Head (la animación la busca por ese nombre).
    # El cuerno es lo primero que le crece: en la cría y la joven es más grande respecto del cuerpo.
    P.append(part("Head", "Neck4", (1.6, 0.9, 1.3), (0, 0, -0.95), pivot=(0, -0.45, 0), rot=(-92, 0, 0),
                  ramp="moss", baby=2.0))
    limb(P, "Head", (0.8, 0, 0), (
        ("LobeA", (0.8, 1.9, 1.0), (1, 0, 0.12), None),
        ("LobeB", (0.65, 1.7, 0.85), (1, 0, 0.5), None),
        ("LobeC", (0.5, 1.3, 0.65), (0.55, 0, 1), None),
    ), ramp="moss", baby=2.0)
    # Antenas: dos tramos finos casi verticales, apenas abiertos, con la bolita azul en la punta.
    mirrored(part("Ant1", "Head", (0.3, 1.6, 0.3), (0.45, 0.45, 0.1), pivot=(0, -0.8, 0), rot=(-5, 0, -8), ramp="body", baby=0.8), P)
    mirrored(part("Ant2", "Ant1*", (0.25, 1.5, 0.25), (0, 0.8, 0), pivot=(0, -0.75, 0), rot=(0, 0, -6), ramp="body", baby=0.8), P)
    mirrored(part("AntBall", "Ant2*", (0.6, 0.6, 0.6), (0, 0.85, 0), ramp="moss", baby=1.0), P)
    # Patas largas y finas. Delanteras rectas (6.4 studs) bajo el pecho.
    leg = dict(belly=0.25)
    mirrored(part("LegFU", "Chest", (1.0, 4.125, 1.0), (1.05, -1.35, -0.6), pivot=(0, 2.0625, 0), skin=leg, baby=1.1), P)
    mirrored(part("LegFL", "LegFU*", (0.7, 4.125, 0.75), (0, -2.0625, 0), pivot=(0, 2.0625, 0), skin=leg, baby=1.1), P)
    # Traseras de ciervo (talón atrás, suave como en la planilla), en pantógrafo como Grieta: muslo y
    # metatarso paralelos a 10° hacia adelante y la caña hacia atrás, con el tobillo justo debajo de la
    # cadera (cadera a 8.45):
    #   muslo 3.1·sen10 (0.54) + metatarso 3.33·sen10 (0.58) = caña 2.4·sen27.8 (1.12)
    #   3.1·cos10 (3.05) + 3.33·cos10 (3.28) + 2.4·cos27.8 (2.12) = 8.45
    mirrored(part("LegBU", "Rear", (1.2, 3.1, 1.4), (1.3, -1.0, 0.6), pivot=(0, 1.55, 0), rot=(10, 0, 0), skin=leg, baby=1.1), P)
    mirrored(part("LegBL", "LegBU*", (0.8, 2.394, 0.85), (0, -1.55, 0), pivot=(0, 1.197, 0), rot=(-37.8, 0, 0), skin=leg, baby=1.1), P)
    mirrored(part("LegBM", "LegBL*", (0.65, 3.33, 0.7), (0, -1.197, 0), pivot=(0, 1.665, 0), rot=(37.8, 0, 0), skin=leg, baby=1.1), P)
    # Cresta de púas cortas de la cruz a la cadera, inclinadas hacia atrás.
    spikes = (("Chest", -1.0, 1.95), ("Chest", 0.2, 1.95), ("Chest", 1.3, 1.95), ("Rear", -0.6, 1.8), ("Rear", 0.6, 1.8))
    for i, (parent, z, top) in enumerate(spikes, 1):
        P.append(part(f"Spike{i}", parent, (0.4, 0.45, 0.45), (0, top, z), pivot=(0, -0.2, 0), rot=(28, 0, 0),
                      ramp="moss", baby=0.5))
        P.append(part(f"SpikeTip{i}", f"Spike{i}", (0.25, 0.35, 0.25), (0, 0.22, 0), pivot=(0, -0.17, 0),
                      rot=(8, 0, 0), ramp="moss", baby=0.5))
    # Cuatro colas de crin (pedido de Lucas, 2026-11-30): hilos apenas más finos que las antenas que salen
    # juntos de arriba de la cadera, suben y caen como la cola de un caballo árabe, con un bulbito azul en la
    # punta. Cada una un poco abierta y de largo distinto; la animación las mece (Cola<k>_<i>).
    for k, (x, yaw, ln) in enumerate(((-0.3, 22, 1.15), (-0.1, 8, 1.3), (0.1, -8, 1.25), (0.3, -22, 1.1)), 1):
        prev = "Rear"
        for i, rx in enumerate((-60, 30, 40, 35, 25), 1):
            joint = (x, 1.75, 1.4) if i == 1 else (0, 0, ln / 2)
            P.append(part(f"Cola{k}_{i}", prev, (0.2, 0.2, ln), joint, pivot=(0, 0, -ln / 2),
                          rot=(rx, yaw if i == 1 else 0, 0), ramp="body", baby=(1, 1, 0.6)))
            prev = f"Cola{k}_{i}"
        P.append(part(f"Cola{k}Bulbo", prev, (0.4, 0.4, 0.4), (0, 0, ln / 2 + 0.1), ramp="moss"))
    return {"name": "Vigia", "seed": 41, "babySize": 0.3, "ramps": VIGIA_RAMPS,
            "solids": {"eye": (24, 18, 32)}, "parts": P}


def huevo_vigia():
    """Huevo violeta con la tapa azul y manchas azules (sin planilla de Lucas: armado a ojo)."""
    P = []
    prev, prev_h = "Root", 0
    layers = ((2.5, 0.75, 0.2, 1), (3.25, 1.5, 0.3, 0.5), (3, 1.25, 0.4, 0), (2.5, 0.75, 0.6, 0), (1.75, 0.5, 1, 0))
    for i, (w, h, moss, belly) in enumerate(layers, 1):
        skin = dict(belly=belly, moss=moss, mossTop=i >= 3)
        joint = (0, h / 2, 0) if prev == "Root" else (0, (prev_h + h) / 2, 0)
        P.append(part(f"Capa{i}", prev, (w, h, w - 0.75), joint, skin=skin))
        P.append(part(f"Cruz{i}", f"Capa{i}", (w - 0.75, h, w), (0, 0, 0), skin=skin))
        prev, prev_h = f"Capa{i}", h
    return {"name": "HuevoVigia", "seed": 43, "ramps": VIGIA_RAMPS, "parts": P}



PICON_RAMPS = {
    # Azul con manchas claras, panza celeste casi blanca, máscara azul marino en la cara, cresta amarilla a
    # naranja y placas naranjas (las de la cola rojizas). Azules un poco oscuros: con la luz de Roblox se aclaran.
    "body": [(26, 58, 118), (34, 74, 142), (44, 92, 166), (58, 112, 188), (76, 134, 206)],
    "belly": [(112, 152, 184), (130, 170, 200), (148, 186, 214), (166, 200, 226), (184, 214, 236)],
    "leg": [(46, 58, 92), (56, 70, 108), (68, 84, 124), (82, 98, 140), (96, 112, 156)],
    "mask": [(22, 26, 60), (28, 34, 74), (36, 44, 90), (46, 56, 106), (58, 68, 122)],
    "snout": [(44, 60, 104), (54, 72, 120), (66, 86, 138), (80, 100, 154), (94, 114, 168)],
    "crest": [(214, 134, 18), (228, 156, 24), (238, 178, 32), (244, 196, 42), (248, 212, 58)],
    "plate": [(194, 88, 18), (212, 108, 22), (226, 128, 28), (236, 150, 34), (242, 172, 44)],
    "plateRed": [(140, 50, 28), (160, 62, 32), (178, 76, 38), (194, 90, 44), (208, 106, 50)],
    "moss": [(34, 66, 26), (42, 80, 30), (52, 94, 36), (62, 108, 42), (74, 122, 48)],
    "flower": [(128, 24, 104), (148, 34, 124), (168, 46, 144), (186, 60, 162), (202, 76, 178)],
    "dark": [(20, 22, 34), (26, 28, 42), (32, 34, 50), (40, 42, 60), (48, 50, 70)],
}


def picon():
    """Especie 5 (planilla de Lucas, 2026-12-03, docs/referencias/picon_planilla.png): omnívora de 4 patas.
    Frente 2 patas en el piso + 2 brazos, perfil 2 + 2, arriba 2 + 2: cuadrúpeda con traseras largas y
    delanteras cortas (quieta se para en las traseras; camina y corre en 4). Cuello largo grueso con garganta
    clara, cabeza con máscara azul marino, mandíbula aparte y ojo amarillo chico (sin brillo). Cresta enorme
    amarilla a naranja hacia arriba y atrás con una ventana cerca de la punta. Placas naranjas en dos filas en
    el lomo y una fila chica en la cola, con musgo verde y flores magenta en la base. Cola larga de 5 tramos.
    Medidas tomadas de la planilla a 26 px por stud y después escaladas (scale).
    Cría y joven iguales, con la cresta y las placas más chicas (Lucas 2026-12-03)."""
    body = dict(belly=0.32)
    P = []
    # Cuerpo: anca (raíz) sobre las patas largas y pecho inclinado hacia adelante y abajo (las delanteras son
    # más cortas, como en la planilla).
    # Torso un poco más largo (Lucas 2026-12-03).
    P.append(part("Rear", "Root", (4.8, 5.6, 5.3), (0, 10.0, 0.6), skin=body, baby=(1, 1, 0.85)))
    P.append(part("Chest", "Rear", (4.6, 5.6, 5.3), (0, -0.1, -2.65), pivot=(0, 0, 2.65), rot=(-16, 0, 0),
                  skin=body, baby=(1, 1, 0.85)))
    # Cuello grueso en dos tramos (S) con garganta clara, y la cabeza horizontal.
    P.append(part("Neck1", "Chest", (2.9, 2.9, 3.2), (0, 1.0, -2.35), pivot=(0, 0, 1.5), rot=(54, 0, 0),
                  skin=dict(belly=0.45), baby=0.9))
    P.append(part("Neck2", "Neck1", (2.6, 2.6, 3.0), (0, 0, -1.6), pivot=(0, 0, 1.4), rot=(22, 0, 0),
                  skin=dict(belly=0.45), baby=0.9))
    P.append(part("Head", "Neck2", (3.0, 3.0, 3.0), (0, 0.1, -1.5), pivot=(0, -0.5, 1.2), rot=(-60, 0, 0),
                  ramp="dark", skin=dict(belly=0.2), baby=1.05))
    # Pico (Lucas 2026-12-03: "que sea un pico claro, puntiagudo"): cuatro bloques que se afinan y la punta
    # curvada hacia abajo; la mandíbula de abajo, más corta y también en punta, abre en el Picazo. Oscuro, no del
    # color de la piel (Lucas 2026-12-03).
    P.append(part("Snout", "Head", (2.4, 1.6, 1.5), (0, 0.2, -1.5), pivot=(0, 0, 0.75), ramp="dark", baby=1.05))
    P.append(part("Beak2", "Snout", (1.8, 1.25, 1.3), (0, -0.1, -0.75), pivot=(0, 0, 0.65), rot=(-6, 0, 0),
                  ramp="dark", baby=1.05))
    P.append(part("Beak3", "Beak2", (1.2, 0.95, 1.1), (0, -0.08, -0.65), pivot=(0, 0, 0.55), rot=(-10, 0, 0),
                  ramp="dark", baby=1.05))
    P.append(part("BeakTip", "Beak3", (0.6, 0.65, 0.9), (0, -0.05, -0.55), pivot=(0, 0.1, 0.45), rot=(-26, 0, 0),
                  ramp="dark", baby=1.05))
    P.append(part("Jaw", "Head", (2.0, 0.7, 2.9), (0, -1.15, -0.3), pivot=(0, 0.15, 1.45), ramp="dark", baby=1.05))
    P.append(part("JawTip", "Jaw", (1.1, 0.5, 1.3), (0, -0.05, -1.45), pivot=(0, 0, 0.65), rot=(-4, 0, 0),
                  ramp="dark", baby=1.05))
    # Ojo amarillo chico (sólido, sin brillo) y párpado oscuro que la animación muestra al dormir.
    mirrored(part("Eye", "Head", (0.08, 0.4, 0.4), (1.51, 0.5, -0.8), ramp="eye", flat=True, baby=1.05), P)
    mirrored(part("Lid", "Head", (0.1, 0.12, 0.5), (1.52, 0.5, -0.8), ramp="dark", flat=True, baby=1.05), P)
    # Cresta: una hoja fina que sube hacia atrás desde la nuca (~29° sobre la cabeza), se ensancha y termina
    # en una punta cuadrada con una ventana rectangular (marco de cuatro bloques).
    P.append(part("Crest1", "Head", (0.75, 3.0, 4.4), (0, 1.5, -1.0), pivot=(0, -1.5, -2.2), ramp="crest", baby=0.35))
    P.append(part("Crest2", "Crest1", (0.75, 4.8, 3.2), (0, 0.9, 1.0), pivot=(0, 0, -1.6), rot=(-26, 0, 0),
                  ramp="crest", baby=1.0))
    P.append(part("CrestTop", "Crest2", (0.75, 1.6, 3.0), (0, 1.6, 1.6), pivot=(0, 0, -1.5), ramp="plate", baby=1.0))
    P.append(part("CrestBot", "Crest2", (0.75, 1.6, 3.0), (0, -1.6, 1.6), pivot=(0, 0, -1.5), ramp="plate", baby=1.0))
    P.append(part("CrestEnd", "CrestTop", (0.75, 4.8, 1.0), (0, 0.8, 1.5), pivot=(0, 2.4, -0.5), ramp="plate", baby=1.0))
    # Traseras: muslo grande, caña y pie largo con tres dedos de garra oscura.
    mirrored(part("LegBU", "Rear", (2.2, 4.4, 3.4), (2.05, -1.6, 0.6), pivot=(0, 1.3, 0), skin=dict(belly=0.15), baby=0.9), P)
    mirrored(part("LegBL", "LegBU*", (1.7, 3.6, 1.9), (0, -2.2, 0.2), pivot=(0, 1.8, 0), ramp="leg", baby=0.9), P)
    mirrored(part("Foot", "LegBL*", (2.1, 1.1, 3.0), (0, -1.8, 0), pivot=(0, 0.55, 0.65), ramp="leg", baby=0.9), P)
    for j, x in enumerate((-0.65, 0, 0.65), 1):
        mirrored(part(f"Toe{j}", "Foot*", (0.55, 0.7, 1.1), (x, -0.2, -1.4), pivot=(0, 0, 0.5), ramp="leg",
                      pattern="solid", baby=0.9), P)
        mirrored(part(f"Claw{j}", f"Toe{j}*", (0.45, 0.45, 0.6), (0, -0.1, -0.55), pivot=(0, 0, 0.25), rot=(-10, 0, 0),
                      ramp="dark", pattern="solid", baby=0.9), P)
    # Brazos de espinosaurio (Lucas 2026-12-04): finos, un poco más largos que los de un T-rex para poder
    # caminar y correr en 4; el codo dobla hacia atrás (como un brazo, no como una pata) y la mano tiene tres
    # dedos largos con garra oscura. Girados para quedar verticales con el pecho inclinado.
    mirrored(part("LegFU", "Chest", (1.05, 3.2, 1.2), (2.0, -1.5, -1.1), pivot=(0, 1.2, 0), rot=(16, 0, 0),
                  skin=dict(belly=0.2), baby=0.9), P)
    mirrored(part("LegFL", "LegFU*", (0.85, 3.6, 0.95), (0, -1.6, 0), pivot=(0, 1.8, 0), ramp="leg", baby=0.9), P)
    mirrored(part("Paw", "LegFL*", (1.1, 0.45, 1.0), (0, -1.8, 0), pivot=(0, 0.22, 0.2), ramp="leg", baby=0.9), P)
    # Los dos dedos de los costados abiertos hacia afuera desde su base (Lucas 2026-12-04).
    for j, (x, yaw) in enumerate(((-0.36, 20), (0, 0), (0.36, -20)), 1):
        mirrored(part(f"PawFinger{j}", "Paw*", (0.26, 0.26, 1.3), (x, -0.08, -1.05), pivot=(0, 0, 0.6),
                      rot=(-8, yaw, 0), ramp="leg", pattern="solid", baby=0.9), P)
        mirrored(part(f"PawClaw{j}", f"PawFinger{j}*", (0.22, 0.24, 0.5), (0, -0.04, -0.85), pivot=(0, 0, 0.22),
                      rot=(-25, 0, 0), ramp="dark", pattern="solid", baby=0.9), P)
    # Cola larga de 5 tramos que se afinan; baja un poco y la punta vuelve a subir.
    prev, plen = "Rear", 5.3
    sizes = ((3.8, 3.6, 2.8), (3.1, 2.9, 2.8), (2.5, 2.2, 2.7), (2.0, 1.6, 2.6), (1.6, 1.1, 2.6))
    for i, (w, h, ln) in enumerate(sizes, 1):
        P.append(part(f"Tail{i}", prev, (w, h, ln), (0, 0.4 if i == 1 else 0, plen / 2), pivot=(0, 0, -ln / 2),
                      rot=((14, 3, 3, -6, -8)[i - 1], 0, 0), skin=dict(belly=0.3), baby=(1, 1, 0.75)))
        prev, plen = f"Tail{i}", ln
    # Placas del lomo: dos filas (las de adentro grandes sobre el pecho y el lomo, las de afuera medianas en la
    # cadera), abiertas hacia afuera e inclinadas hacia atrás; cada una con un escalón en la punta. Lo primero
    # que crece: en la cría son chiquitas.
    plates = (
        ("Chest", 0.75, 0.9, 2.45, 4.2, 2.8, "plate", 10),
        ("Rear", 0.75, -1.4, 2.6, 3.6, 2.6, "plate", 10),
        ("Rear", 1.65, 1.4, 2.5, 2.1, 1.9, "plate", 16),
    )
    for i, (parent, x, z, top, h, ln, ramp, roll) in enumerate(plates, 1):
        mirrored(part(f"Plate{i}", parent, (0.55, h, ln), (x, top, z), pivot=(0, -h / 2 + 0.3, 0), rot=(24, 0, -roll),
                      ramp=ramp, baby=0.3), P)
        mirrored(part(f"PlateTip{i}", f"Plate{i}*", (0.5, h * 0.4, ln * 0.55), (0, h / 2, ln * 0.18),
                      pivot=(0, -h * 0.2 + 0.1, 0), ramp="crest", baby=1.0), P)
    for i, (h, ln) in enumerate(((1.9, 1.7), (1.4, 1.3), (1.0, 1.0)), 1):
        tail = f"Tail{i + 1}"
        top = (2.9, 2.2, 1.6)[i - 1] / 2
        P.append(part(f"TailPlate{i}", tail, (0.45, h, ln), (0, top, 0), pivot=(0, -h / 2 + 0.25, 0), rot=(22, 0, 0),
                      ramp="plateRed", baby=0.3))
    # Musgo verde y flores magenta en la base de las placas y unas manchas en los costados.
    tufts = (
        ("Chest", (1.2, 2.6, 0.2), 1.0, "moss"), ("Chest", (-1.1, 2.6, 1.4), 0.9, "moss"),
        ("Rear", (1.3, 2.7, -0.4), 1.1, "moss"), ("Rear", (-1.4, 2.7, 0.3), 1.0, "moss"),
        ("Rear", (2.2, 1.7, 0.6), 0.9, "moss"), ("Tail2", (0.6, 1.4, 0.3), 0.8, "moss"),
        ("Chest", (1.5, 2.7, 0.9), 0.75, "flower"), ("Chest", (1.0, 2.75, 1.5), 0.6, "flower"),
        ("Rear", (1.6, 2.75, -0.9), 0.75, "flower"), ("Rear", (-1.6, 2.75, -0.1), 0.65, "flower"),
        ("Rear", (2.35, 1.1, 0.0), 0.7, "flower"), ("Rear", (2.35, 0.5, 0.7), 0.55, "flower"),
        ("Chest", (2.25, 0.6, -0.4), 0.6, "flower"), ("Tail2", (0.2, 1.5, -0.2), 0.6, "flower"),
        ("Tail2", (-0.5, 1.45, 0.4), 0.5, "flower"),
    )
    for i, (parent, pos, s, ramp) in enumerate(tufts, 1):
        P.append(part(f"Tuft{i}", parent, (s, s * 0.7, s), pos, ramp=ramp, pattern="solid" if ramp == "flower" else "mottled",
                      baby=0.3))
    return {
        "name": "Picon",
        "seed": 51,
        "scale": 0.75,  # más grande que Grieta (0.6 de la escala de la planilla de Musgo) y un poco más que Musgo
        "babySize": 0.4,
        "ramps": PICON_RAMPS,
        "solids": {"eye": (232, 196, 46)},
        "parts": P,
    }


def huevo_picon():
    """Huevo azul con la tapa naranja y manchas naranjas (sin planilla de Lucas: armado a ojo)."""
    ramps = dict(PICON_RAMPS, moss=PICON_RAMPS["plate"])
    P = []
    prev, prev_h = "Root", 0
    layers = ((2.5, 0.75, 0.1, 1), (3.25, 1.5, 0.25, 0.5), (3, 1.25, 0.35, 0), (2.5, 0.75, 0.5, 0), (1.75, 0.5, 1, 0))
    for i, (w, h, moss, belly) in enumerate(layers, 1):
        skin = dict(belly=belly, moss=moss, mossTop=i >= 4)
        joint = (0, h / 2, 0) if prev == "Root" else (0, (prev_h + h) / 2, 0)
        P.append(part(f"Capa{i}", prev, (w, h, w - 0.75), joint, skin=skin))
        P.append(part(f"Cruz{i}", f"Capa{i}", (w - 0.75, h, w), (0, 0, 0), skin=skin))
        prev, prev_h = f"Capa{i}", h
    return {"name": "HuevoPicon", "seed": 53, "scale": 0.9, "ramps": ramps, "parts": P}



# ------------------------------------------------------------------------------------------------
# Presas (Lucas 2026-12-04): fauna chica no jugable, cobarde. Sin huevo ni cría: aparecen adultas. Cada una con
# 5 skins de color (mismo atlas empaquetado, otras rampas). Diseñadas en "unidades de planilla" y escaladas
# (scale) a un poco menos que una cría de Musgo. Más píxeles por stud (pps) para que las caras chicas tengan
# detalle como las demás especies.


def ramp(c, step=(16, 16, 16)):
    """Rampa de 5 tonos alrededor de un color medio (de oscuro a claro)."""
    return [tuple(max(0, min(255, c[i] + (k - 2) * step[i])) for i in range(3)) for k in range(5)]


def salton_skin(body, belly, spine, leg, red, ear):
    return {"body": ramp(body), "belly": ramp(belly, (12, 12, 10)), "spine": ramp(spine, (12, 14, 10)),
            "leg": ramp(leg, (10, 12, 10)), "red": ramp(red), "ear": ramp(ear, (10, 10, 10)),
            "dark": [(14, 14, 22), (20, 20, 30), (26, 26, 38), (34, 34, 46), (42, 42, 54)]}


# Rampas un poco más oscuras y cálidas que la referencia: con la luz de Roblox los colores se aclaran.
SALTON_SKINS = [
    # 1. Naranja como la referencia: panza amarilla, púas verde musgo, patas verde oscuro, rojizo abajo.
    salton_skin((222, 118, 30), (236, 196, 60), (82, 112, 44), (62, 84, 60), (196, 72, 34), (236, 170, 150)),
    # 2. Arena: beige con panza crema, púas oliva.
    salton_skin((196, 156, 98), (232, 214, 170), (112, 116, 56), (98, 84, 64), (170, 120, 76), (230, 190, 170)),
    # 3. Gris azulado con panza blanca y púas pizarra.
    salton_skin((112, 124, 144), (210, 214, 218), (64, 78, 96), (58, 64, 78), (90, 98, 120), (214, 176, 180)),
    # 4. Óxido: rojizo con panza naranja clara y púas marrones.
    salton_skin((170, 72, 44), (230, 164, 100), (100, 64, 36), (72, 52, 40), (138, 48, 34), (226, 150, 140)),
    # 5. Chocolate con panza canela y púas verde oscuro.
    salton_skin((102, 66, 44), (196, 150, 100), (56, 84, 46), (54, 44, 36), (84, 50, 34), (210, 160, 150)),
]


def salton():
    """Presa bípeda (referencia de Lucas, 2026-12-04): salta con las dos patas juntas como un canguro. Torso
    inclinado hacia arriba (~30° de la vertical), cabeza horizontal con hocico corto y ojos negros grandes, dos
    orejas largas y rectas con el interior claro (rígidas: con el resorte de antena se caían hacia atrás), bracitos recogidos contra
    el pecho, panza amarilla, patas traseras grandes (muslo adelante, caña atrás, pie largo plano con tres
    dedos), cola gruesa de contrapeso que baja hacia el suelo y púas verdes de la nuca a la punta de la cola."""
    P = []
    P.append(part("Rear", "Root", (2.4, 2.4, 2.4), (0, 4.0, 0.2), ramp="body", skin=dict(belly=0.25)))
    # Pecho: sube desde la cadera inclinado hacia adelante (rot X negativo = la punta de arriba va adelante).
    P.append(part("Chest", "Rear", (2.1, 3.0, 2.0), (0, 0.7, -0.5), pivot=(0, -1.4, 0.1), rot=(-30, 0, 0)))
    P.append(part("Belly", "Chest", (1.5, 2.4, 0.12), (0, -0.15, -1.03), ramp="belly"))
    P.append(part("BellyLow", "Rear", (1.7, 1.4, 0.12), (0, -0.2, -1.23), ramp="belly"))
    P.append(part("Neck1", "Chest", (1.3, 1.2, 1.2), (0, 1.45, -0.15), pivot=(0, -0.5, 0), rot=(-12, 0, 0)))
    P.append(part("Head", "Neck1", (1.7, 1.5, 1.8), (0, 0.55, -0.15), pivot=(0, -0.55, 0.3), rot=(42, 0, 0)))
    P.append(part("Snout", "Head", (1.2, 0.95, 1.0), (0, -0.25, -0.9), pivot=(0, 0, 0.5)))
    P.append(part("Nose", "Snout", (0.7, 0.3, 0.1), (0, 0.15, -0.52), ramp="red", flat=True))
    P.append(part("Mouth", "Snout", (0.8, 0.1, 0.1), (0, -0.22, -0.52), ramp="dark", flat=True))
    # Ojos negros grandes con un brillo blanco chico (pintado, no luz).
    mirrored(part("Eye", "Head", (0.1, 0.7, 0.7), (0.86, 0.15, -0.25), ramp="dark", flat=True), P)
    mirrored(part("EyeHi", "Eye*", (0.04, 0.2, 0.2), (0.04, 0.15, -0.12), ramp="white", flat=True), P)
    # Orejas: dos tramos (base y punta), hacia arriba y un poco atrás y abiertas; interior claro adelante.
    mirrored(part("Ear1", "Head", (0.45, 1.4, 0.32), (0.5, 0.7, 0.45), pivot=(0, -0.65, 0), rot=(10, 0, -8)), P)
    mirrored(part("Ear2", "Ear1*", (0.4, 1.4, 0.3), (0, 0.7, 0), pivot=(0, -0.65, 0), rot=(4, 0, 0)), P)
    mirrored(part("EarIn1", "Ear1*", (0.26, 1.1, 0.04), (0, 0.05, -0.17), ramp="ear", flat=True), P)
    mirrored(part("EarIn2", "Ear2*", (0.22, 1.1, 0.04), (0, -0.05, -0.16), ramp="ear", flat=True), P)
    # Bracitos recogidos contra el pecho (no caminan): brazo, antebrazo hacia adelante y mano oscura.
    mirrored(part("ArmU", "Chest", (0.45, 1.0, 0.5), (0.9, 0.0, -1.0), pivot=(0, 0.4, 0), rot=(35, 0, 0)), P)
    mirrored(part("ArmL", "ArmU*", (0.4, 0.8, 0.42), (0, -0.45, 0), pivot=(0, 0.35, 0), rot=(-20, 0, 0), ramp="leg"), P)
    mirrored(part("Hand", "ArmL*", (0.5, 0.3, 0.45), (0, -0.4, -0.05), pivot=(0, 0.1, 0), ramp="leg", pattern="solid"), P)
    # Patas traseras de saltador: muslo grande hacia adelante, caña hacia atrás, pie largo plano y tres dedos.
    mirrored(part("LegBU", "Rear", (1.0, 2.2, 1.7), (0.95, -0.6, -0.2), pivot=(0, 0.8, 0), rot=(32, 0, 0)), P)
    mirrored(part("LegBL", "LegBU*", (0.6, 2.2, 0.65), (0, -1.0, 0.15), pivot=(0, 1.0, 0), rot=(-68, 0, 0), ramp="leg"), P)
    mirrored(part("Foot", "LegBL*", (0.85, 0.4, 1.9), (0, -1.05, 0), pivot=(0, 0.1, 0.65), rot=(36, 0, 0), ramp="leg"), P)
    for j, x in enumerate((-0.27, 0, 0.27), 1):
        mirrored(part(f"Toe{j}", "Foot*", (0.24, 0.26, 0.55), (x, -0.07, -1.05), pivot=(0, 0, 0.25), ramp="leg",
                      pattern="solid"), P)
    # Cola gruesa de contrapeso: baja hacia el suelo y la punta sube apenas.
    prev, plen = "Rear", 2.4
    sizes = ((1.7, 1.6, 1.6), (1.4, 1.3, 1.6), (1.1, 1.0, 1.5), (0.85, 0.75, 1.4), (0.6, 0.5, 1.3))
    for i, (w, h, ln) in enumerate(sizes, 1):
        P.append(part(f"Tail{i}", prev, (w, h, ln), (0, -0.3 if i == 1 else 0, plen / 2), pivot=(0, 0, -ln / 2),
                      rot=((30, 10, 6, 0, -8)[i - 1], 0, 0), skin=dict(belly=0.3), ramp="body"))
        prev, plen = f"Tail{i}", ln
    # Rojizo en el anca y la punta de la cola (como la referencia): bloques planos pintados encima.
    # Rojizo abajo del muslo (como la referencia): una franja plana pintada encima.
    mirrored(part("Patch", "LegBU*", (0.06, 0.7, 1.5), (0.52, -0.7, 0.05), ramp="red"), P)
    # Púas verdes: nuca, espalda del pecho (que mira atrás), cadera y cola.
    spikes = (("Head", (0, 0.8, 0.35), 0.4, 15), ("Neck1", (0, 0.4, 0.62), 0.42, 50),
              ("Chest", (0, 0.9, 1.02), 0.5, 60), ("Chest", (0, 0.1, 1.02), 0.52, 60), ("Chest", (0, -0.7, 1.02), 0.52, 60),
              ("Rear", (0, 1.2, 0.6), 0.5, 20), ("Tail1", (0, 0.8, 0), 0.45, 10), ("Tail2", (0, 0.65, 0), 0.4, 10),
              ("Tail3", (0, 0.5, 0), 0.34, 10), ("Tail4", (0, 0.38, 0), 0.28, 10), ("Tail5", (0, 0.25, 0.1), 0.22, 10))
    for i, (parent, pos, sz, tilt) in enumerate(spikes, 1):
        P.append(part(f"Spike{i}", parent, (0.32, sz, sz * 1.1), pos, pivot=(0, -sz / 2, 0), rot=(tilt, 0, 0),
                      ramp="spine"))
    return {
        "name": "Salton",
        "seed": 61,
        "scale": 0.3,
        "pps": 12,
        "atlasW": 256,
        "upscale": 4,
        "babySize": 1,
        "ramps": SALTON_SKINS[0],
        "solids": {"white": (236, 236, 236)},
        "parts": P,
    }


def hociquin_skin(body, plate, moss, grass, nose, leg):
    return {"body": ramp(body, (12, 14, 14)), "plate": ramp(plate, (12, 14, 14)), "moss": ramp(moss, (12, 14, 8)),
            "grass": ramp(grass, (10, 12, 6)), "nose": ramp(nose, (10, 10, 12)), "leg": ramp(leg, (12, 14, 14)),
            "dark": [(14, 16, 24), (20, 22, 32), (26, 28, 40), (34, 36, 48), (42, 44, 56)]}


HOCIQUIN_SKINS = [
    # 1. Verde azulado como la referencia, musgo amarillo verdoso, hocico azul oscuro.
    hociquin_skin((92, 160, 150), (110, 176, 166), (126, 136, 52), (110, 120, 40), (60, 76, 110), (84, 150, 140)),
    # 2. Caqui con musgo verde oscuro.
    hociquin_skin((150, 140, 96), (168, 158, 112), (82, 112, 44), (70, 92, 34), (84, 70, 56), (138, 128, 88)),
    # 3. Gris pizarra con musgo verde claro.
    hociquin_skin((108, 116, 124), (126, 134, 142), (120, 160, 70), (90, 120, 50), (52, 56, 70), (98, 106, 114)),
    # 4. Terracota con musgo oliva.
    hociquin_skin((168, 96, 70), (186, 114, 84), (124, 132, 50), (96, 104, 40), (90, 52, 44), (154, 88, 64)),
    # 5. Verde bosque oscuro con musgo dorado.
    hociquin_skin((60, 104, 74), (74, 122, 88), (150, 134, 56), (120, 110, 40), (40, 54, 60), (54, 96, 68)),
]


def hociquin():
    """Presa cuadrúpeda (referencia de Lucas, 2026-12-04): baja y horizontal, cabeza baja con un hocico largo
    y fino que termina en punta oscura, ojos negros. Lomo cubierto de placas superpuestas (tejas que suben hacia
    atrás y bajan por los costados) con musgo y brotes de pasto, patas cortas con dedos, cola larga segmentada
    que baja y se curva hacia arriba y a un costado al final."""
    plate_skin = dict(moss=0.5, mossTop=False, bevel=True)
    P = []
    P.append(part("Rear", "Root", (2.6, 2.0, 2.4), (0, 2.6, 1.0), skin=dict(belly=0.3)))
    P.append(part("Chest", "Rear", (2.5, 2.0, 2.4), (0, -0.05, -1.2), pivot=(0, 0, 1.2), skin=dict(belly=0.3)))
    P.append(part("Neck1", "Chest", (1.6, 1.4, 1.1), (0, 0.0, -1.2), pivot=(0, 0, 0.55), rot=(-14, 0, 0), skin=dict(belly=0.35)))
    P.append(part("Head", "Neck1", (1.7, 1.5, 1.5), (0, -0.05, -0.55), pivot=(0, 0, 0.75), rot=(-8, 0, 0), skin=dict(belly=0.3)))
    # Hocico largo que se afina en tres tramos y la punta oscura.
    P.append(part("Snout", "Head", (1.1, 0.9, 1.3), (0, -0.25, -0.75), pivot=(0, 0, 0.65), rot=(-6, 0, 0), skin=dict(belly=0.35)))
    P.append(part("Snout2", "Snout", (0.8, 0.65, 1.2), (0, -0.08, -0.65), pivot=(0, 0, 0.6), rot=(-6, 0, 0), skin=dict(belly=0.35)))
    P.append(part("SnoutTip", "Snout2", (0.5, 0.45, 0.8), (0, -0.06, -0.6), pivot=(0, 0, 0.4), rot=(-8, 0, 0), ramp="nose"))
    mirrored(part("Eye", "Head", (0.1, 0.55, 0.55), (0.86, 0.2, -0.2), ramp="dark", flat=True), P)
    mirrored(part("EyeHi", "Eye*", (0.04, 0.16, 0.16), (0.04, 0.12, -0.1), ramp="white", flat=True), P)
    # Patas cortas: muslo y caña, pie con tres dedos.
    for f, parent, x, z, (uw, uh, ud) in (("F", "Chest", 0.95, -0.3, (0.8, 1.1, 0.8)), ("B", "Rear", 1.0, 0.3, (0.9, 1.2, 1.0))):
        mirrored(part(f"Leg{f}U", parent, (uw, uh, ud), (x, -0.8, z), pivot=(0, 0.45, 0), ramp="leg"), P)
        mirrored(part(f"Leg{f}L", f"Leg{f}U*", (0.62, 1.0, 0.65), (0, -0.55, 0), pivot=(0, 0.45, 0), ramp="leg"), P)
        mirrored(part(f"Foot{f}", f"Leg{f}L*", (0.85, 0.3, 0.95), (0, -0.5, -0.1), pivot=(0, 0.1, 0), ramp="leg"), P)
        for j, tx in enumerate((-0.25, 0, 0.25), 1):
            mirrored(part(f"Toe{f}{j}", f"Foot{f}*", (0.2, 0.22, 0.32), (tx, -0.04, -0.58), pivot=(0, 0, 0.12),
                          ramp="leg", pattern="solid"), P)
    # Cola larga segmentada (placas en anillos): baja, sigue derecha y al final sube y gira a un costado.
    prev, plen = "Rear", 2.4
    sizes = ((1.2, 1.1, 1.1), (1.0, 0.9, 1.05), (0.85, 0.78, 1.0), (0.7, 0.65, 0.95), (0.56, 0.52, 0.9), (0.44, 0.4, 0.85))
    for i, (w, h, ln) in enumerate(sizes, 1):
        P.append(part(f"Tail{i}", prev, (w, h, ln), (0, -0.2 if i == 1 else 0, plen / 2), pivot=(0, 0, -ln / 2),
                      rot=((28, 12, 0, -12, -22, -28)[i - 1], (0, 0, 8, 14, 18, 20)[i - 1], 0),
                      skin=dict(bevel=True, belly=0.25)))
        prev, plen = f"Tail{i}", ln
    # Placas del lomo: tejas anchas que suben hacia atrás (cada una tapa la base de la siguiente) y bajan por los
    # costados con dos aletas. La más alta en la cadera, como la referencia.
    plates = (("Chest", -0.9, 1.05, 1.5, 2.9), ("Chest", 0.35, 1.25, 1.7, 3.0), ("Rear", -0.75, 1.35, 1.8, 3.1),
              ("Rear", 0.45, 1.3, 1.7, 3.0), ("Rear", 1.35, 0.95, 1.4, 2.7), ("Neck1", -0.1, 0.8, 1.1, 2.0))
    for i, (parent, z, y, ln, w) in enumerate(plates, 1):
        P.append(part(f"Plate{i}", parent, (w, 0.35, ln), (0, y, z), rot=(-26, 0, 0), ramp="plate", skin=plate_skin))
        mirrored(part(f"PlateSide{i}", f"Plate{i}", (0.3, 1.3 if i < 6 else 0.9, ln * 0.95), (w / 2 - 0.05, -0.05, 0),
                      pivot=(0, 0.6 if i < 6 else 0.4, 0), rot=(0, 0, 28), ramp="plate", skin=plate_skin), P)
    # Brotes de pasto sobre las placas: tallos finos de dos tramos que el animador no conoce (quedan fijos).
    sprouts = (("Plate1", (0.6, 0.15, 0.1), -10), ("Plate2", (-0.7, 0.15, -0.2), 12), ("Plate2", (0.4, 0.15, 0.4), -6),
               ("Plate3", (0.1, 0.15, 0.0), 8), ("Plate4", (-0.5, 0.15, 0.3), -12), ("Plate4", (0.8, 0.15, -0.3), 10),
               ("Plate6", (0.3, 0.15, 0.0), -8))
    for i, (parent, pos, roll) in enumerate(sprouts, 1):
        P.append(part(f"Sprout{i}", parent, (0.1, 0.55, 0.1), pos, pivot=(0, -0.27, 0), rot=(-20, 0, roll), ramp="grass",
                      pattern="solid"))
        P.append(part(f"SproutTip{i}", f"Sprout{i}", (0.08, 0.4, 0.08), (0, 0.27, 0), pivot=(0, -0.2, 0),
                      rot=(-25, 0, roll), ramp="grass", pattern="solid"))
    return {
        "name": "Hociquin",
        "seed": 71,
        "scale": 0.32,
        "pps": 12,
        "atlasW": 256,
        "upscale": 4,
        "babySize": 1,
        "ramps": HOCIQUIN_SKINS[0],
        "solids": {"white": (236, 236, 236)},
        "parts": P,
    }


def export_skins(species, skins):
    """Exporta la especie con la primera skin y después un atlas más por cada skin (mismo empaquetado)."""
    species["ramps"] = skins[0]
    export(species)
    for i, ramps in enumerate(skins, 1):
        species["ramps"] = ramps
        out, _ = build_atlas(species, f"{species['name']}_skin{i}")
        print("  skin", i, out.name)



if __name__ == "__main__":
    export(cuadrupedo())
    export(musgo())
    export(huevo_musgo())
    export(grieta())
    export(huevo_grieta())
    export(hermitano())
    export(huevo_hermitano())
    export(vigia())
    export(huevo_vigia())
    export(picon())
    export(huevo_picon())
    export_skins(salton(), SALTON_SKINS)
    export_skins(hociquin(), HOCIQUIN_SKINS)
