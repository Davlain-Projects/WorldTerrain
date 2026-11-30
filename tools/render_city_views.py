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
import numpy as np

WIDTH = 2048
# The addon draws flat ground at about 93% brightness. Emission is linear.
SEA_BRIGHTNESS = 0.93 ** 2.2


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
    if mode == 1:
        cutout = nodes.new("ShaderNodeMath")
        cutout.operation = "GREATER_THAN"
        cutout.inputs[1].default_value = 0.5
        links.new(texture.outputs["Alpha"], cutout.inputs[0])
        links.new(cutout.outputs[0], shader.inputs["Alpha"])
    elif mode == 2:
        links.new(texture.outputs["Alpha"], shader.inputs["Alpha"])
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
    """Sea surface at height zero with the overhead map: clearer at the shore."""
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
    surface.inputs["Strength"].default_value = SEA_BRIGHTNESS
    links.new(depth.outputs["Color"], mix.inputs["Fac"])
    links.new(clear.outputs[0], mix.inputs[1])
    links.new(surface.outputs[0], mix.inputs[2])
    links.new(mix.outputs[0], output.inputs["Surface"])
    return material


def build(scene, folder):
    data = np.load(os.path.join(folder, "objects.npz"))
    objects = make_mesh(scene, "objects", data["vertices"], data["triangles"], data["uvs"])
    pairs, index = np.unique(np.column_stack((data["texture_ids"], data["blend_modes"])), axis=0, return_inverse=True)
    for texture, mode in pairs:
        objects.data.materials.append(make_material(f"{texture}_{mode}", os.path.join(folder, f"{texture}.png"), int(mode)))
    objects.data.polygons.foreach_set("material_index", index.ravel().astype(np.int32))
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
        if heights.min() < 0:
            surface = vertices.copy()
            surface[:, 2] = 0
            sea = make_mesh(scene, "water", surface, triangles,
                            np.column_stack((across.ravel(), down.ravel()))[triangles])
            opacity = np.clip(0.55 - heights.ravel() / 14, 0.55, 1)
            layer = sea.data.color_attributes.new("depth", "FLOAT_COLOR", "POINT")
            layer.data.foreach_set("color", np.repeat(opacity, 4).astype(np.float32))
            sea.data.materials.append(make_water(path.replace("ground_", "sea_")[:-3] + "png"))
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
    for east, north, height in ((0, 0, 0), (200, 0, 10), (-150, 120, 60), (60, -210, 95), (-240, -90, -20)):
        seen = world_to_camera_view(scene, camera, Vector((east, north, height)))
        across = east * math.cos(yaw) - north * math.sin(yaw)
        depth = east * math.sin(yaw) + north * math.cos(yaw)
        above = depth * math.sin(pitch) + (height - city["base"]) * math.cos(pitch)
        scale = WIDTH / city["width"]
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
    triangles = build(scene, args.scene)
    add_light(scene)
    lens = bpy.data.cameras.new("camera")
    lens.type, lens.ortho_scale, lens.clip_start, lens.clip_end = "ORTHO", city["width"], 1, 4000
    camera = bpy.data.objects.new("camera", lens)
    scene.collection.objects.link(camera)
    scene.camera = camera
    scene.render.engine = "CYCLES"
    device = use_gpu(scene)
    scene.cycles.samples, scene.cycles.use_denoising = args.samples, True
    scene.cycles.max_bounces, scene.cycles.transparent_max_bounces = 3, 32
    scene.render.resolution_x = WIDTH
    scene.render.resolution_y = round(WIDTH * city["height"] / city["width"])
    scene.view_settings.view_transform = "Standard"
    scene.render.image_settings.file_format = "PNG"
    print(f"RESULT {triangles} triangles, {device}, {scene.render.resolution_x}x{scene.render.resolution_y}", flush=True)
    worst = 0
    for index in range(city["directions"]):
        if args.only is not None and index != args.only:
            continue
        yaw = 2 * math.pi * index / city["directions"]
        aim(camera, city, yaw)
        bpy.context.view_layer.update()
        worst = max(worst, alignment_error(scene, camera, city, yaw))
        scene.render.filepath = os.path.join(args.scene, f"view_{index:02d}.png")
        bpy.ops.render.render(write_still=True)
        print(f"RESULT view {index} done at {time.time() - started:.0f}s", flush=True)
    print(f"RESULT largest alignment error {worst:.4f} px", flush=True)
    if worst > 0.5:
        raise SystemExit("The render does not match the addon's camera")


main()
