"""Utilidades compartidas para modelar flora en Blender (bpy) sin ventana.

Unidades: 1 unidad de Blender = 1 stud de Roblox. Z arriba en Blender; al exportar FBX
se convierte a Y arriba. Cada pieza sale como:
  - <Nombre>_Tronco: malla opaca (corteza)
  - <Nombre>_Hojas: planos de hojas cruzados con textura transparente (doble cara en Roblox)
  - Armature con huesos para el tambaleo (Roblox importa los huesos como Bone)
"""

import math
import random

import bpy  # noqa: I001  (bpy antes que bmesh)
import bmesh
from mathutils import Matrix, Vector


def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    _BOXES.clear()


def image_mat(name, path, alpha=False):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    bsdf = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")
    tex = nt.nodes.new("ShaderNodeTexImage")
    tex.image = bpy.data.images.load(path)
    nt.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])
    bsdf.inputs["Roughness"].default_value = 0.85
    if alpha:
        nt.links.new(tex.outputs["Alpha"], bsdf.inputs["Alpha"])
        m.blend_method = "HASHED" if hasattr(m, "blend_method") else None
        # subsurface falso: hojas iluminadas por detrás
        bsdf.inputs["Transmission Weight"].default_value = 0.15
    return m


def _frame(t, prev_n):
    """Marco paralelo (sin giros bruscos) para anillos del tubo."""
    n = prev_n - t * prev_n.dot(t)
    if n.length < 1e-4:
        n = t.orthogonal()
    n.normalize()
    return n, t.cross(n).normalized()


class Branch:
    def __init__(self, pts, radii, bone, sides):
        self.pts = [Vector(p) for p in pts]
        self.radii = radii
        self.bone = bone
        self.sides = sides


def build_tubes(bm, branches, uv_scale=0.12, weights=None, deform=None):
    """Construye tubos con tapa en la punta. weights: lista paralela de (vert, bone) para skin."""
    uv = bm.loops.layers.uv.verify()
    for br in branches:
        n = br.sides
        rings = []
        prev_n = Vector((1, 0, 0))
        acc = 0.0
        vs_acc = []
        for i, p in enumerate(br.pts):
            if i < len(br.pts) - 1:
                t = (br.pts[i + 1] - p).normalized()
            else:
                t = (p - br.pts[i - 1]).normalized()
            if 0 < i < len(br.pts) - 1:
                t = ((br.pts[i + 1] - p).normalized() + (p - br.pts[i - 1]).normalized()).normalized()
            nn, bb = _frame(t, prev_n)
            prev_n = nn
            if i > 0:
                acc += (p - br.pts[i - 1]).length
            ring = []
            for k in range(n):
                a = k / n * math.tau
                r = br.radii[i]
                # irregularidad del tronco (lobulado), no círculo perfecto
                if deform:
                    r *= deform(a, acc)
                v = bm.verts.new(p + (nn * math.cos(a) + bb * math.sin(a)) * r)
                ring.append(v)
                if weights is not None:
                    weights.append((v, br.bone[i] if isinstance(br.bone, list) else br.bone))
            rings.append(ring)
            vs_acc.append(acc)
        for i in range(len(rings) - 1):
            for k in range(n):
                a, b = rings[i][k], rings[i][(k + 1) % n]
                c, d = rings[i + 1][(k + 1) % n], rings[i + 1][k]
                f = bm.faces.new((a, b, c, d))
                circ = max(br.radii[0], 0.3) * math.tau
                u0, u1 = k / n, (k + 1) / n
                f.loops[0][uv].uv = (u0 * circ * uv_scale, vs_acc[i] * uv_scale)
                f.loops[1][uv].uv = (u1 * circ * uv_scale, vs_acc[i] * uv_scale)
                f.loops[2][uv].uv = (u1 * circ * uv_scale, vs_acc[i + 1] * uv_scale)
                f.loops[3][uv].uv = (u0 * circ * uv_scale, vs_acc[i + 1] * uv_scale)
        # tapa de la base
        base = bm.verts.new(br.pts[0] - (br.pts[1] - br.pts[0]).normalized() * br.radii[0] * 0.5)
        if weights is not None:
            weights.append((base, br.bone[0] if isinstance(br.bone, list) else br.bone))
        for k in range(n):
            f = bm.faces.new((rings[0][(k + 1) % n], rings[0][k], base))
            for lp in f.loops:
                lp[uv].uv = (0.5, 0.0)
        # tapa
        tip = bm.verts.new(br.pts[-1] + (br.pts[-1] - br.pts[-2]).normalized() * br.radii[-1] * 0.6)
        if weights is not None:
            weights.append((tip, br.bone[-1] if isinstance(br.bone, list) else br.bone))
        for k in range(n):
            f = bm.faces.new((rings[-1][k], rings[-1][(k + 1) % n], tip))
            for lp in f.loops:
                lp[uv].uv = (0.5, vs_acc[-1] * uv_scale)


def card(bm, center, normal, up, size, tile, weights=None, bone=None, tiles=2, bend=0.0):
    """Plano de hojas (2 triángulos x 2 filas para poder curvarlo) con UV en un cuadrante del atlas."""
    uv = bm.loops.layers.uv.verify()
    normal = normal.normalized()
    right = up.cross(normal).normalized()
    up = normal.cross(right).normalized()
    h = size / 2
    tu, tv = (tile % tiles) / tiles, (tile // tiles) / tiles
    s = 1 / tiles
    grid = []
    for j in range(3):
        row = []
        for i in range(3):
            x, y = (i - 1) * h, (j - 1) * h
            # curvatura: los bordes caen un poco (racimo con volumen)
            z = -bend * ((x / h) ** 2 + (y / h) ** 2) * h * 0.25
            v = bm.verts.new(center + right * x + up * y + normal * z)
            row.append((v, (tu + i / 2 * s, tv + j / 2 * s)))
            if weights is not None:
                weights.append((v, bone))
        grid.append(row)
    for j in range(2):
        for i in range(2):
            q = [grid[j][i], grid[j][i + 1], grid[j + 1][i + 1], grid[j + 1][i]]
            f = bm.faces.new([q[0][0], q[1][0], q[2][0], q[3][0]])
            for lp, (_, c) in zip(f.loops, q):
                lp[uv].uv = c


def make_object(name, bm, material, smooth=True):
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    for p in me.polygons:
        p.use_smooth = smooth
    me.materials.append(material)
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    return ob


def make_armature(name, bones):
    """bones: lista de (nombre, head, tail, parent_name|None)."""
    arm = bpy.data.armatures.new(name)
    ob = bpy.data.objects.new(name, arm)
    bpy.context.scene.collection.objects.link(ob)
    bpy.context.view_layer.objects.active = ob
    bpy.ops.object.mode_set(mode="EDIT")
    for nm, h, t, par in bones:
        eb = arm.edit_bones.new(nm)
        eb.head, eb.tail = Vector(h), Vector(t)
        if par:
            eb.parent = arm.edit_bones[par]
    bpy.ops.object.mode_set(mode="OBJECT")
    return ob


def skin(ob, arm, weights_by_index):
    """weights_by_index: lista (índice de vértice, nombre de hueso)."""
    groups = {}
    for vi, bn in weights_by_index:
        if bn not in groups:
            groups[bn] = ob.vertex_groups.new(name=bn)
        groups[bn].add([vi], 1.0, "REPLACE")
    mod = ob.modifiers.new("Armature", "ARMATURE")
    mod.object = arm
    ob.parent = arm


def tri_count(ob):
    return sum(len(p.vertices) - 2 for p in ob.data.polygons)


# --- estilo bloques (igual que las criaturas) ------------------------------------------
ATLAS_PX = (128, 64)  # tamaño lógico del atlas en píxeles (antes de agrandar)
PPS = 4  # píxeles por stud


# Cajas armadas por malla, para sacar después las caras que quedan enterradas dentro de otra caja.
_BOXES = {}
FACES_ALL = (0, 1, 2, 3, 4, 5)
FACES_FLAT = (0, 1)  # solo las dos caras anchas: una hoja fina vista como plano de doble cara
FACES_NO_CAPS = (0, 1, 2, 3)  # sin las tapas de las puntas (tramos que siguen en otra caja)


def box(bm, center, axis, length, width, depth, tile, roll=0.0, rng=None, weights=None, bone=None, atlas=None, faces=FACES_ALL):
    """Caja orientada: 'axis' es la dirección del largo.

    faces: qué caras armar (índices: 0-1 anchas width x length, 2-3 de canto depth x length,
    4-5 tapas width x depth). Rendimiento (2026-12-07): las hojas finas solo necesitan las anchas.

    tile = (x, y, w, h) en píxeles de un atlas de tamaño 'atlas' (por defecto ATLAS_PX): la cara toma
    un recorte de ese tamaño real (4 px/stud) con desplazamiento aleatorio.
    tile = None: textura que se repite (corteza). La UV sale de las medidas reales de la cara,
    así que el píxel mide lo mismo que en las criaturas aunque la caja sea enorme.
    """
    uv = bm.loops.layers.uv.verify()
    ax = Vector(axis).normalized()
    side = ax.cross(Vector((0, 0, 1)))
    if side.length < 1e-3:
        side = Vector((1, 0, 0))
    side.normalize()
    side = Matrix.Rotation(roll, 3, ax) @ side
    up = side.cross(ax).normalized()
    hl, hw, hd = length / 2, width / 2, depth / 2
    c = Vector(center)
    corners = {}
    for sx in (-1, 1):
        for sy in (-1, 1):
            for sz in (-1, 1):
                v = bm.verts.new(c + ax * (sz * hl) + side * (sx * hw) + up * (sy * hd))
                corners[(sx, sy, sz)] = v
                if weights is not None and bone:
                    weights.append((v, bone))
    face_defs = [
        ([(-1, -1, -1), (1, -1, -1), (1, -1, 1), (-1, -1, 1)], width, length),
        ([(1, 1, -1), (-1, 1, -1), (-1, 1, 1), (1, 1, 1)], width, length),
        ([(1, -1, -1), (1, 1, -1), (1, 1, 1), (1, -1, 1)], depth, length),
        ([(-1, 1, -1), (-1, -1, -1), (-1, -1, 1), (-1, 1, 1)], depth, length),
        ([(-1, -1, 1), (1, -1, 1), (1, 1, 1), (-1, 1, 1)], width, depth),
        ([(-1, 1, -1), (1, 1, -1), (1, -1, -1), (-1, -1, -1)], width, depth),
    ]
    _BOXES.setdefault(id(bm), []).append((c, ax, side, up, hl, hw, hd))
    W, H = atlas or ATLAS_PX
    for fi, (keys, fw, fh) in enumerate(face_defs):
        # el azar se consume igual aunque la cara no se arme: así la forma de la planta no cambia
        if tile is None:
            # repetición: textura de W x H px; desplazamiento al azar para que las cajas no coincidan
            ox = rng.uniform(0, W) if rng else 0
            oy = rng.uniform(0, H) if rng else 0
            pw, ph = fw * PPS, fh * PPS
        else:
            tx, ty, tw, th = tile
            pw, ph = min(fw * PPS, tw), min(fh * PPS, th)
            ox = tx + ((rng.uniform(0, tw - pw)) if rng else 0)
            oy = ty + ((rng.uniform(0, th - ph)) if rng else 0)
        if fi not in faces:
            continue
        f = bm.faces.new([corners[k] for k in keys])
        quad = [(ox, oy + ph), (ox + pw, oy + ph), (ox + pw, oy), (ox, oy)]
        for lp, (px, py) in zip(f.loops, quad):
            lp[uv].uv = (px / W, 1 - py / H)
        # el orden de arriba deja la normal hacia ADENTRO de la caja: en Blender no se nota (dibuja las dos
        # caras), pero Roblox oculta la cara de atrás y se veía el interior de cada caja ("volúmenes raros",
        # el pasto a través del tronco). normal_flip invierte el giro y cada vértice conserva su UV.
        f.normal_flip()


def raiz(bm, d, r_in, length, width, height, rng, atlas):
    """Raíz de la base: tabla que sale del tronco y baja hacia afuera hasta meterse en el suelo.
    Así en terreno con pendiente nunca queda colgando: del lado alto se entierra, del bajo sigue el suelo."""
    d = Vector((d.x, d.y, 0)).normalized()
    # tramo de adentro: grueso, apenas baja; tramo de afuera: más fino y baja más hasta enterrarse
    l1, l2 = length * 0.6, length * 0.55
    p0 = d * r_in + Vector((0, 0, height * 0.55))
    p1 = p0 + d * l1 + Vector((0, 0, -height * 0.35))
    p2 = p1 + d * l2 + Vector((0, 0, -height * 0.9))
    box(bm, (p0 + p1) / 2, p1 - p0, l1 + height * 0.3, width, height, None, rng.uniform(-0.05, 0.05), rng, atlas=atlas)
    box(bm, (p1 + p2) / 2, p2 - p1, l2, width * 0.7, height * 0.65, None, rng.uniform(-0.05, 0.05), rng, atlas=atlas)


def _inside(p, b, eps):
    c, ax, side, up, hl, hw, hd = b
    d = p - c
    return abs(d.dot(ax)) < hl - eps and abs(d.dot(side)) < hw - eps and abs(d.dot(up)) < hd - eps


def cull_hidden(bm, weights=None, eps=0.004):
    """Saca las caras que quedan enteras dentro de otra caja de la misma malla (no se ven nunca).

    Una cara se borra solo si una grilla de 5x5 puntos sobre ella (hasta el 99,5% del borde) queda toda
    dentro de otras cajas (puede ser la unión de varias), o si su centro y sus esquinas (un poco hacia
    adentro) están dentro de una misma caja (las tapas de los tramos que siguen en otra caja). Después borra los vértices sueltos y los saca de 'weights'.
    Devuelve cuántas caras borró.
    """
    boxes = _BOXES.get(id(bm), [])
    if not boxes:
        return 0
    cell = 4.0
    grid = {}
    for i, b in enumerate(boxes):
        c, _, _, _, hl, hw, hd = b
        r = (hl * hl + hw * hw + hd * hd) ** 0.5
        for x in range(int((c.x - r) // cell), int((c.x + r) // cell) + 1):
            for y in range(int((c.y - r) // cell), int((c.y + r) // cell) + 1):
                for z in range(int((c.z - r) // cell), int((c.z + r) // cell) + 1):
                    grid.setdefault((x, y, z), []).append(i)
    def covered(p):
        for i in grid.get((int(p.x // cell), int(p.y // cell), int(p.z // cell)), ()):
            if _inside(p, boxes[i], eps):
                return True
        return False

    dead = []
    n = 7  # muestras por lado de cada cara (cubren hasta el 99,5% del borde)
    for f in bm.faces:
        if len(f.verts) != 4:
            continue
        a, b, c, d = (v.co for v in f.verts)
        cen = (a + b + c + d) / 4
        ok = True
        for i in range(n):
            u = 0.005 + 0.99 * i / (n - 1)
            for j in range(n):
                w = 0.005 + 0.99 * j / (n - 1)
                p = (a.lerp(b, u)).lerp(d.lerp(c, u), w)
                if not covered(p):
                    ok = False
                    break
            if not ok:
                break
        if ok and covered(cen):
            dead.append(f)
            continue
        # o entera dentro de una sola caja (centro y esquinas un poco hacia adentro): tapas de tramos
        # esquinas casi en el borde: con 85% se borraban caras de losas que asoman un poco (se veía a través)
        pts = [cen] + [cen.lerp(v.co, 0.995) for v in f.verts]
        for i in grid.get((int(cen.x // cell), int(cen.y // cell), int(cen.z // cell)), ()):
            if all(_inside(p, boxes[i], eps) for p in pts):
                dead.append(f)
                break
    if dead:
        bmesh.ops.delete(bm, geom=dead, context="FACES_ONLY")
    loose = [v for v in bm.verts if not v.link_faces]
    if loose:
        bmesh.ops.delete(bm, geom=loose, context="VERTS")
    if weights is not None:
        weights[:] = [(v, b) for v, b in weights if v.is_valid]
    return len(dead)


def pixel_mat(name, path):
    """Material con textura pixelada (filtro 'Closest', como en Roblox con píxeles grandes)."""
    m = image_mat(name, path)
    m.node_tree.nodes["Image Texture"].interpolation = "Closest"
    return m


def export_fbx(out):
    import os

    os.makedirs(os.path.dirname(os.path.abspath(out)), exist_ok=True)
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.export_scene.fbx(
        filepath=out,
        use_selection=True,
        add_leaf_bones=False,
        axis_forward="-Z",
        axis_up="Y",
        apply_unit_scale=True,
        global_scale=0.01,  # Roblox lee las unidades del FBX como studs (ignora cm): 0.01 -> 1 unidad Blender = 1 stud
        path_mode="COPY",
        embed_textures=True,  # la subida por Open Cloud solo trae texturas embebidas
    )
