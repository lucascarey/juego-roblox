"""Render de vista previa con Cycles (CPU): cielo, sol y suelo de pasto simple."""

import math

import bpy
from mathutils import Vector


def render(path, target=Vector((0, 0, 0)), dist=40, height=10, angle=-0.6, res=(1200, 1200), samples=48):
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.cycles.samples = samples
    sc.render.resolution_x, sc.render.resolution_y = res
    sc.view_settings.view_transform = "AgX"
    w = bpy.data.worlds.new("cielo")
    w.use_nodes = True
    bg = w.node_tree.nodes["Background"]
    sky = w.node_tree.nodes.new("ShaderNodeTexSky")
    w.node_tree.links.new(sky.outputs["Color"], bg.inputs["Color"])
    bg.inputs["Strength"].default_value = 0.35
    sc.world = w
    # suelo
    bpy.ops.mesh.primitive_plane_add(size=400)
    g = bpy.context.active_object
    m = bpy.data.materials.new("suelo")
    m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (0.12, 0.2, 0.06, 1)
    b.inputs["Roughness"].default_value = 1
    g.data.materials.append(m)
    sun = bpy.data.objects.new("sol", bpy.data.lights.new("sol", "SUN"))
    sun.data.energy = 3.5
    sun.data.angle = 0.05
    sun.rotation_euler = (math.radians(40), math.radians(10), math.radians(35))
    sc.collection.objects.link(sun)
    cam = bpy.data.objects.new("cam", bpy.data.cameras.new("cam"))
    cam.data.lens = 50
    sc.collection.objects.link(cam)
    sc.camera = cam
    cam.location = target + Vector((math.sin(angle) * dist, -math.cos(angle) * dist, height - target.z))
    cam.rotation_euler = (target - cam.location).to_track_quat("-Z", "Y").to_euler()
    sc.render.filepath = path
    bpy.ops.render.render(write_still=True)


def add_musgo(at):
    """Caja rosa del tamaño de un Musgo adulto (23 x 4 x 11 studs) para comparar escala."""
    bpy.ops.mesh.primitive_cube_add(size=1, location=(at[0], at[1], 5.5))
    m = bpy.context.active_object
    m.scale = (23, 4, 11)
    mm = bpy.data.materials.new("musgo")
    mm.use_nodes = True
    mm.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (0.9, 0.35, 0.45, 1)
    m.data.materials.append(mm)
