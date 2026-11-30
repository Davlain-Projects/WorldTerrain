"""Render the views of one exported city with Blender 4.5.

Usage: blender -b --factory-startup -P render_city_views.py -- SCENE [--only N] [--samples N]
"""
import argparse
import glob
import json
import math
import os
import sys
import time

import bpy
from bpy_extras.object_utils import world_to_camera_view
from mathutils import Matrix, Vector
from mathutils.bvhtree import BVHTree
import numpy as np

# The addon draws flat ground at about 93% brightness. Emission is linear.
WATER_BRIGHTNESS = 0.93 ** 2.2
# Same value as in scene_source.py.
ONE_SIDED = 4
# A ceiling faces down at least this much.
CEILING_SLOPE = 0.1


def make_material(name, path, mode, extension="REPEAT"):
    material = bpy.data.materials.new(name)
    material.use_nodes = True
    nodes, links = material.node_tree.nodes, material.node_tree.links
    shader = nodes["Principled BSDF"]
    shader.inputs["Roughness"].default_value = 1
    shader.inputs["Specular IOR Level"].default_value = 0
    texture = nodes.new("ShaderNodeTexImage")
    texture.image = bpy.data.images.load(path)
    texture.extension = extension
    # Building alpha holds shine rather than opacity. Do not let it hide color.
    texture.image.alpha_mode = "CHANNEL_PACKED"
    links.new(texture.outputs["Color"], shader.inputs["Base Color"])
    blend = mode & 3
    if blend == 1:
        cutout = nodes.new("ShaderNodeMath")
        cutout.operation = "GREATER_THAN"
        cutout.inputs[1].default_value = 0.5
        links.new(texture.outputs["Alpha"], cutout.inputs[0])
        links.new(cutout.outputs[0], shader.inputs["Alpha"])
    elif blend == 2:
        links.new(texture.outputs["Alpha"], shader.inputs["Alpha"])
    if mode & ONE_SIDED:
        # Match WoW, which does not draw the back of these faces.
        output = next(node for node in nodes if node.type == "OUTPUT_MATERIAL")
        geometry = nodes.new("ShaderNodeNewGeometry")
        clear, mix = nodes.new("ShaderNodeBsdfTransparent"), nodes.new("ShaderNodeMixShader")
        links.new(geometry.outputs["Backfacing"], mix.inputs["Fac"])
        links.new(shader.outputs[0], mix.inputs[1])
        links.new(clear.outputs[0], mix.inputs[2])
        links.new(mix.outputs[0], output.inputs["Surface"])
    return material


def make_mesh(scene, name, vertices, triangles, uvs):
    mesh = bpy.data.meshes.new(name)
    mesh.vertices.add(len(vertices))
    mesh.vertices.foreach_set("co", np.asarray(vertices, np.float32).ravel())
    mesh.loops.add(3 * len(triangles))
    mesh.loops.foreach_set("vertex_index", np.asarray(triangles, np.int32).ravel())
    mesh.polygons.add(len(triangles))
    mesh.polygons.foreach_set("loop_start", np.arange(0, 3 * len(triangles), 3, dtype=np.int32))
    flipped = np.asarray(uvs, np.float32).reshape(-1, 2).copy()
    flipped[:, 1] = 1 - flipped[:, 1]
    mesh.uv_layers.new(name="UV").data.foreach_set("uv", flipped.ravel())
    mesh.update(calc_edges=True)
    item = bpy.data.objects.new(name, mesh)
    scene.collection.objects.link(item)
    return item


def make_water(path):
    """Water surface with the overhead map: clearer near the shore."""
    material = bpy.data.materials.new("water")
    material.use_nodes = True
    nodes, links = material.node_tree.nodes, material.node_tree.links
    nodes.clear()
    depth, clear = nodes.new("ShaderNodeVertexColor"), nodes.new("ShaderNodeBsdfTransparent")
    surface, mix = nodes.new("ShaderNodeEmission"), nodes.new("ShaderNodeMixShader")
    output = nodes.new("ShaderNodeOutputMaterial")
    depth.layer_name = "depth"
    texture = nodes.new("ShaderNodeTexImage")
    texture.image = bpy.data.images.load(path)
    texture.extension = "EXTEND"
    links.new(texture.outputs["Color"], surface.inputs["Color"])
    surface.inputs["Strength"].default_value = WATER_BRIGHTNESS
    links.new(depth.outputs["Color"], mix.inputs["Fac"])
    links.new(clear.outputs[0], mix.inputs[1])
    links.new(surface.outputs[0], mix.inputs[2])
    links.new(mix.outputs[0], output.inputs["Surface"])
    return material


def exposed_ceilings(vertices, triangles, modes):
    """Select one-sided ceilings with nothing above them.

    Some buildings have no roof, because players only see them from inside.
    Their ceiling closes them when it also shows from above.
    """
    corners = vertices[triangles].astype(np.float64)
    normals = np.cross(corners[:, 1] - corners[:, 0], corners[:, 2] - corners[:, 0])
    length = np.maximum(np.linalg.norm(normals, axis=1), 1e-9)
    found = np.zeros(len(triangles), dtype=bool)
    ceilings = np.flatnonzero((modes & ONE_SIDED > 0) & (normals[:, 2] < -CEILING_SLOPE * length))
    tree = BVHTree.FromPolygons(vertices.tolist(), triangles.tolist())
    weights = np.array(((1, 1, 1), (8, 1, 1), (1, 8, 1), (1, 1, 8)), dtype=float)
    weights /= weights.sum(axis=1, keepdims=True)
    for face in ceilings:
        found[face] = any(tree.ray_cast(Vector(point) + Vector((0, 0, 0.02)), Vector((0, 0, 1)))[0] is None
                          for point in weights @ corners[face])
    return found


def build(scene, folder, closed_ceilings=False):
    data = np.load(os.path.join(folder, "objects.npz"))
    modes = data["blend_modes"].copy()
    if closed_ceilings:
        exposed = exposed_ceilings(data["vertices"], data["triangles"], modes)
        modes[exposed] &= ~np.uint8(ONE_SIDED)
        print(f"RESULT {exposed.sum()} exposed ceiling faces", flush=True)
    pairs, index = np.unique(np.column_stack((data["texture_ids"], modes)), axis=0, return_inverse=True)
    materials = [make_material(f"{texture}_{mode}", os.path.join(folder, f"{texture}.png"), int(mode))
                 for texture, mode in pairs]
    vertices, triangles, uvs, hidden = (data[key] for key in ("vertices", "triangles", "uvs", "hidden_from"))
    uvs = uvs.reshape(len(triangles), 3, 2)
    for bits in np.unique(hidden):
        # Trees with the same hidden directions share one object.
        chosen = hidden == bits
        used, corners = np.unique(triangles[chosen], return_inverse=True)
        objects = make_mesh(scene, "objects", vertices[used], corners.reshape(-1, 3), uvs[chosen])
        objects["hidden_from"] = int(bits)
        for material in materials:
            objects.data.materials.append(material)
        objects.data.polygons.foreach_set("material_index", index.ravel()[chosen].astype(np.int32))
        objects.data.update()
    for path in sorted(glob.glob(os.path.join(folder, "ground_*.npz"))):
        tile = np.load(path)
        heights, size = tile["heights"], float(tile["size"])
        count = heights.shape[0]
        across, down = np.meshgrid(*(2 * [np.arange(count) / (count - 1)]))
        vertices = np.column_stack((float(tile["east"]) + across.ravel() * size,
                                    float(tile["north"]) - down.ravel() * size, heights.ravel()))
        corner = np.arange((count - 1) * count).reshape(count - 1, count)[:, :-1].ravel()
        triangles = np.concatenate((np.column_stack((corner, corner + count, corner + 1)),
                                    np.column_stack((corner + 1, corner + count, corner + count + 1))))
        ground = make_mesh(scene, os.path.basename(path), vertices, triangles,
                           np.column_stack((across.ravel(), down.ravel()))[triangles])
        ground.data.materials.append(make_material(os.path.basename(path), path[:-3] + "png", 0, "EXTEND"))
        ground.data.polygons.foreach_set("use_smooth", [True] * len(triangles))
        water = tile["water"]
        if len(water):
            corners = water.reshape(-1, 3)
            surface = np.column_stack((float(tile["east"]) + corners[:, 0] * size,
                                       float(tile["north"]) - corners[:, 1] * size, corners[:, 2]))
            first = 4 * np.arange(len(water))
            quads = np.concatenate((np.column_stack((first, first + 1, first + 2)),
                                    np.column_stack((first, first + 2, first + 3))))
            sea = make_mesh(scene, "water", surface, quads, corners[:, :2][quads])
            column = np.rint(corners[:, 0] * (count - 1)).astype(int).clip(0, count - 1)
            row = np.rint(corners[:, 1] * (count - 1)).astype(int).clip(0, count - 1)
            opacity = np.clip(0.55 + (corners[:, 2] - heights[row, column]) / 14, 0.55, 1)
            layer = sea.data.color_attributes.new("depth", "FLOAT_COLOR", "POINT")
            layer.data.foreach_set("color", np.repeat(opacity, 4).astype(np.float32))
            sea.data.materials.append(make_water(path.replace("ground_", "water_")[:-3] + "png"))
    return len(data["triangles"])


def add_light(scene):
    sun = bpy.data.lights.new("sun", "SUN")
    sun.energy, sun.angle, sun.color = 2.9, math.radians(1.5), (1, 0.96, 0.88)
    lamp = bpy.data.objects.new("sun", sun)
    # The sun stays fixed in the world, so shadows agree in every direction.
    lamp.rotation_euler = Vector((0.62, -0.42, -0.66)).to_track_quat("-Z", "Y").to_euler()
    scene.collection.objects.link(lamp)
    world = bpy.data.worlds.new("sky")
    world.use_nodes = True
    world.node_tree.nodes["Background"].inputs[0].default_value = (0.84, 0.92, 1, 1)
    world.node_tree.nodes["Background"].inputs[1].default_value = 0.42
    scene.world = world


def use_gpu(scene):
    preferences = bpy.context.preferences.addons["cycles"].preferences
    for kind in ("OPTIX", "CUDA"):
        try:
            preferences.compute_device_type = kind
        except TypeError:
            continue
        preferences.get_devices()
        if any(device.type == kind for device in preferences.devices):
            for device in preferences.devices:
                device.use = device.type == kind
            scene.cycles.device = "GPU"
            return kind
    return "CPU"


def aim(camera, city, yaw):
    pitch = math.radians(city["pitch"])
    forward = Vector((math.sin(yaw), math.cos(yaw), 0))
    right = Vector((math.cos(yaw), -math.sin(yaw), 0))
    up = forward * math.sin(pitch) + Vector((0, 0, math.cos(pitch)))
    view = forward * math.cos(pitch) - Vector((0, 0, math.sin(pitch)))
    place = Vector((0, 0, city["base"])) - view * 1500
    camera.matrix_world = Matrix((
        (right.x, up.x, -view.x, place.x), (right.y, up.y, -view.y, place.y),
        (right.z, up.z, -view.z, place.z), (0, 0, 0, 1)))


def alignment_error(scene, camera, city, yaw):
    """Compare Blender's projection with the addon's formula, in pixels of the final image."""
    pitch, worst = math.radians(city["pitch"]), 0
    for east, north, rise in ((0, 0, 0), (200, 0, 10), (-150, 120, 60), (60, -210, 95), (-240, -90, -20)):
        height = city["base"] + rise
        seen = world_to_camera_view(scene, camera, Vector((east, north, height)))
        across = east * math.cos(yaw) - north * math.sin(yaw)
        depth = east * math.sin(yaw) + north * math.cos(yaw)
        above = depth * math.sin(pitch) + (height - city["base"]) * math.cos(pitch)
        scale = scene.render.resolution_x / city["width"]
        worst = max(worst, abs((seen.x - 0.5) * city["width"] - across) * scale,
                    abs((seen.y - 0.5) * city["height"] - above) * scale)
    return worst


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("scene")
    parser.add_argument("--only", type=int)
    parser.add_argument("--samples", type=int, default=64)
    args = parser.parse_args(sys.argv[sys.argv.index("--") + 1:])
    with open(os.path.join(args.scene, "city.json")) as source:
        city = json.load(source)
    started = time.time()
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    triangles = build(scene, args.scene, city.get("closed_ceilings", False))
    add_light(scene)
    lens = bpy.data.cameras.new("camera")
    lens.type, lens.ortho_scale, lens.clip_start, lens.clip_end = "ORTHO", city["width"], 1, 4000
    camera = bpy.data.objects.new("camera", lens)
    scene.collection.objects.link(camera)
    scene.camera = camera
    scene.render.engine = "CYCLES"
    device = use_gpu(scene)
    scene.cycles.samples, scene.cycles.use_denoising = args.samples, True
    scene.cycles.max_bounces, scene.cycles.transparent_max_bounces = 3, 64
    scene.render.resolution_x = city["tile"][0] * city["columns"]
    scene.render.resolution_y = round(scene.render.resolution_x * city["height"] / city["width"])
    scene.view_settings.view_transform = "Standard"
    scene.render.image_settings.file_format = "PNG"
    # Keep the sky transparent. It only lights the scene.
    scene.render.film_transparent, scene.render.image_settings.color_mode = True, "RGBA"
    print(f"RESULT {triangles} triangles, {device}, {scene.render.resolution_x}x{scene.render.resolution_y}", flush=True)
    worst = 0
    for index in range(city["directions"]):
        if args.only is not None and index != args.only:
            continue
        yaw = 2 * math.pi * index / city["directions"]
        aim(camera, city, yaw)
        for item in scene.objects:
            item.hide_render = bool(item.get("hidden_from", 0) >> index & 1)
        bpy.context.view_layer.update()
        worst = max(worst, alignment_error(scene, camera, city, yaw))
        scene.render.filepath = os.path.join(args.scene, f"view_{index:02d}.png")
        bpy.ops.render.render(write_still=True)
        print(f"RESULT view {index} done at {time.time() - started:.0f}s", flush=True)
    print(f"RESULT largest alignment error {worst:.4f} px", flush=True)
    if worst > 0.5:
        raise SystemExit("The render does not match the addon's camera")


main()
