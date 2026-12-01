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

try:
    import bpy
    from bpy_extras.object_utils import world_to_camera_view
    from mathutils import Matrix, Vector
    from mathutils.bvhtree import BVHTree
except ImportError:
    bpy = None
import numpy as np

# The addon draws flat ground at about 93% brightness. Emission is linear.
WATER_BRIGHTNESS = 0.93 ** 2.2
# Same value as in scene_source.py.
ONE_SIDED = 4
# A ceiling faces down at least this much.
CEILING_SLOPE = 0.1
# Orthographic camera offset and far clip: far enough to clear tall foreground
# ridges (such as Dun Morogh south of Menethil) and reach deep sea floors.
CAMERA_DISTANCE = 2500.0
CLIP_END = 8000.0
# Samples along the front semicircle of the outer circle for the terrain lip.
LIP_BINS = 257


def surface_height_grid(heights, water):
    """Combine terrain heights with water surface corners for lip sampling."""
    surface = np.asarray(heights, dtype=np.float32).copy()
    if len(water):
        count = surface.shape[0]
        corners = np.asarray(water, dtype=np.float64).reshape(-1, 3)
        column = np.rint(corners[:, 0] * (count - 1)).astype(int).clip(0, count - 1)
        row = np.rint(corners[:, 1] * (count - 1)).astype(int).clip(0, count - 1)
        np.maximum.at(surface, (row, column), corners[:, 2].astype(np.float32))
    return surface


def sample_terrain_heights(grids, x, y):
    """Sample terrain heights with bilinear interpolation across exported ground tiles."""
    out = np.full(np.shape(x), -1e9, dtype=np.float64)
    for east, north, size, heights in grids:
        count = heights.shape[0]
        u = (x - east) / size * (count - 1)
        v = (north - y) / size * (count - 1)
        mask = (u >= 0) & (u <= count - 1) & (v >= 0) & (v <= count - 1)
        if mask.any():
            ui = np.floor(u[mask]).astype(int).clip(0, count - 2)
            vi = np.floor(v[mask]).astype(int).clip(0, count - 2)
            fu = u[mask] - ui
            fv = v[mask] - vi
            h00 = heights[vi, ui]
            h10 = heights[vi, ui + 1]
            h01 = heights[vi + 1, ui]
            h11 = heights[vi + 1, ui + 1]
            sampled = (1 - fv) * ((1 - fu) * h00 + fu * h10) + fv * ((1 - fu) * h01 + fu * h11)
            out[mask] = np.maximum(out[mask], sampled)
    return out


def front_lip_profile(grids, city, yaw, margin=0.0, bins=LIP_BINS):
    """Return screen-above heights along the camera-facing semicircle of radius outer + margin."""
    radius = float(city["outer"]) + float(margin)
    pitch = math.radians(city["pitch"])
    sin_p, cos_p = math.sin(pitch), math.cos(pitch)
    sin_y, cos_y = math.sin(yaw), math.cos(yaw)
    across = np.linspace(-radius, radius, bins)
    front = np.sqrt(np.maximum(0.0, radius * radius - across * across))
    lx = across * cos_y - front * sin_y
    ly = -across * sin_y - front * cos_y
    lz = sample_terrain_heights(grids, lx, ly)
    lz = np.where(lz > -1e8, lz, city["base"])
    lip_above = -front * sin_p + (lz - city["base"]) * cos_p
    return radius, across, lip_above


def frontal_ground_clip(vertices, grids, city, yaw, margin=0.0):
    """Signed clip value (> 0 hides for camera rays) for foreground mountains outside outer.

    A vertex outside the front semicircle of radius outer + margin that rises
    above the front lip sightline blocks the city behind it and is clipped only
    for camera rays, keeping shadows consistent and avoiding sky gaps.
    """
    radius, across_bins, lip_above = front_lip_profile(grids, city, yaw, margin=margin)
    pitch = math.radians(city["pitch"])
    sin_p, cos_p = math.sin(pitch), math.cos(pitch)
    sin_y, cos_y = math.sin(yaw), math.cos(yaw)
    pts = np.asarray(vertices, dtype=np.float64)
    x, y, z = pts[:, 0], pts[:, 1], pts[:, 2]
    across = x * cos_y - y * sin_y
    front = -(x * sin_y + y * cos_y)
    radial = np.hypot(x, y)
    above = -front * sin_p + (z - city["base"]) * cos_p
    limit = np.interp(across, across_bins, lip_above)
    return np.minimum(np.minimum(radial - radius, front), above - limit).astype(np.float32)


def frontal_object_clip(vertices, grids, city, yaw, margin=0.0):
    """Hide exterior objects standing on already-clipped foreground mountains."""
    radius, across_bins, lip_above = front_lip_profile(grids, city, yaw, margin=margin)
    pitch = math.radians(city["pitch"])
    sin_p, cos_p = math.sin(pitch), math.cos(pitch)
    sin_y, cos_y = math.sin(yaw), math.cos(yaw)
    pts = np.asarray(vertices, dtype=np.float64)
    x, y = pts[:, 0], pts[:, 1]
    gz = sample_terrain_heights(grids, x, y)
    across = x * cos_y - y * sin_y
    front = -(x * sin_y + y * cos_y)
    radial = np.hypot(x, y)
    above = -front * sin_p + (gz - city["base"]) * cos_p
    limit = np.interp(across, across_bins, lip_above)
    clipped = np.minimum(np.minimum(radial - radius, front), above - limit)
    return np.where(gz > -1e8, clipped, -1000.0).astype(np.float32)


def add_camera_clip(material, clip_backface=False):
    """Make clipped foreground faces (and optionally ground undersides) transparent to camera rays only."""
    nodes, links = material.node_tree.nodes, material.node_tree.links
    output = next(node for node in nodes if node.type == "OUTPUT_MATERIAL")
    if not output.inputs["Surface"].links:
        return
    prev_socket = output.inputs["Surface"].links[0].from_socket
    links.remove(output.inputs["Surface"].links[0])

    attribute = nodes.new("ShaderNodeAttribute")
    attribute.attribute_name = "front_clip"
    above = nodes.new("ShaderNodeMath")
    above.operation = "GREATER_THAN"
    above.inputs[1].default_value = 0.0
    light_path = nodes.new("ShaderNodeLightPath")
    only_camera = nodes.new("ShaderNodeMath")
    only_camera.operation = "MULTIPLY"
    clear, mix = nodes.new("ShaderNodeBsdfTransparent"), nodes.new("ShaderNodeMixShader")

    links.new(attribute.outputs["Fac"], above.inputs[0])
    clip_socket = above.outputs[0]
    if clip_backface:
        geometry = nodes.new("ShaderNodeNewGeometry")
        combine = nodes.new("ShaderNodeMath")
        combine.operation = "MAXIMUM"
        links.new(clip_socket, combine.inputs[0])
        links.new(geometry.outputs["Backfacing"], combine.inputs[1])
        clip_socket = combine.outputs[0]
    links.new(clip_socket, only_camera.inputs[0])
    links.new(light_path.outputs["Is Camera Ray"], only_camera.inputs[1])
    links.new(only_camera.outputs[0], mix.inputs["Fac"])
    links.new(prev_socket, mix.inputs[1])
    links.new(clear.outputs[0], mix.inputs[2])
    links.new(mix.outputs[0], output.inputs["Surface"])


def make_material(name, path, mode, extension="REPEAT", clip=False, clip_backface=False):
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
    if clip:
        add_camera_clip(material, clip_backface=clip_backface)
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
    mesh.attributes.new("front_clip", "FLOAT", "POINT")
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


def double_sided_walls(vertices, triangles, modes):
    """Clear ONE_SIDED on non-ceiling faces (vertical walls and upward roofs/floors).

    Downward-facing ceilings (nz < -CEILING_SLOPE) keep ONE_SIDED so indoor
    rock overhangs do not appear as loose shells (e.g. Orgrimmar).
    """
    corners = np.asarray(vertices, dtype=np.float64)[triangles]
    normals = np.cross(corners[:, 1] - corners[:, 0], corners[:, 2] - corners[:, 0])
    length = np.maximum(np.linalg.norm(normals, axis=1), 1e-9)
    non_ceiling = (modes & ONE_SIDED > 0) & (normals[:, 2] >= -CEILING_SLOPE * length)
    updated = np.asarray(modes, dtype=np.uint8).copy()
    updated[non_ceiling] &= ~np.uint8(ONE_SIDED)
    return updated, int(non_ceiling.sum())


def foundation_skirts(vertices, triangles, texture_ids, modes, hidden_from, grids, water_world, city):
    """Extrude vertical stone foundation quads down to dry ground under wide elevated bases.

    Protects water/harbors/docks (12-yard buffer), narrow bridges/arches (12x12-yard
    footprint erosion), overhanging roof eaves and bridges over canals (5x5 local
    bottom-height check), and sky-islands over deep voids (150-yard cap).
    """
    verts = np.asarray(vertices, dtype=np.float64)
    tris = np.asarray(triangles, dtype=np.int32)
    texs = np.asarray(texture_ids)
    mds = np.asarray(modes, dtype=np.uint8)
    hid = np.asarray(hidden_from, dtype=np.uint16)
    empty = (np.zeros((0, 3), np.float32), np.zeros((0, 3), np.int32),
             np.zeros((0, 3, 2), np.float32), np.zeros(0, texs.dtype))
    if len(tris) == 0 or not grids:
        return empty

    radius = float(city["outer"])
    step = 4.0
    n_grid = int(2 * radius / step) + 1

    corners = verts[tris]
    centers = corners.mean(axis=1)
    cross = np.cross(corners[:, 1] - corners[:, 0], corners[:, 2] - corners[:, 0])
    twice_area = np.linalg.norm(cross, axis=1)
    nz = cross[:, 2] / np.maximum(twice_area, 1e-9)

    solid_mask = (
        ((mds & 3) == 0)
        & (hid == 0)
        & (twice_area > 0.2)
        & (nz >= -CEILING_SLOPE)
        & (np.hypot(centers[:, 0], centers[:, 1]) < radius)
    )
    solid_idx = np.flatnonzero(solid_mask)
    if len(solid_idx) == 0:
        return empty

    # 1. Exclude cells within 12 yards of MH2O water (harbors, docks, rivers, lakes).
    water_mask = np.zeros((n_grid, n_grid), dtype=bool)
    if len(water_world):
        water_xy = np.asarray(water_world, dtype=np.float64)
        wxg = np.floor((water_xy[:, 0] + radius) / step).astype(int)
        wyg = np.floor((water_xy[:, 1] + radius) / step).astype(int)
        wm = (wxg >= 0) & (wxg < n_grid) & (wyg >= 0) & (wyg < n_grid)
        water_mask[wyg[wm], wxg[wm]] = True
        pad = np.pad(water_mask, 3, constant_values=False)
        for dy in range(-3, 4):
            for dx in range(-3, 4):
                water_mask |= pad[3 + dy:3 + dy + n_grid, 3 + dx:3 + dx + n_grid]

    # 2. Compute per-cell minimum solid height across all solid vertices, centroids, and large-triangle interiors.
    cell_min_z = np.full((n_grid, n_grid), 1e9, dtype=np.float64)
    sc = corners[solid_idx]
    sample_pts = np.concatenate((sc.reshape(-1, 3), centers[solid_idx]), axis=0)
    gx = np.floor((sample_pts[:, 0] + radius) / step).astype(int)
    gy = np.floor((sample_pts[:, 1] + radius) / step).astype(int)
    vm = (gx >= 0) & (gx < n_grid) & (gy >= 0) & (gy < n_grid)
    np.minimum.at(cell_min_z, (gy[vm], gx[vm]), sample_pts[vm, 2])
    # Rasterize large triangles (bounding box > step) so big floor slabs populate every cell they cover.
    bb_min = sc[:, :, :2].min(axis=1)
    bb_max = sc[:, :, :2].max(axis=1)
    large = np.flatnonzero((bb_max[:, 0] - bb_min[:, 0] > step) | (bb_max[:, 1] - bb_min[:, 1] > step))
    for li in large:
        tri_pts = sc[li]
        x0 = max(0, int(math.floor((bb_min[li, 0] + radius) / step)))
        x1 = min(n_grid - 1, int(math.floor((bb_max[li, 0] + radius) / step)))
        y0 = max(0, int(math.floor((bb_min[li, 1] + radius) / step)))
        y1 = min(n_grid - 1, int(math.floor((bb_max[li, 1] + radius) / step)))
        if x1 < x0 or y1 < y0:
            continue
        cy_i, cx_i = np.mgrid[y0:y1 + 1, x0:x1 + 1]
        px = (cx_i + 0.5) * step - radius
        py = (cy_i + 0.5) * step - radius
        v0, v1, v2 = tri_pts[0], tri_pts[1], tri_pts[2]
        denom = (v1[1] - v2[1]) * (v0[0] - v2[0]) + (v2[0] - v1[0]) * (v0[1] - v2[1])
        if abs(denom) < 1e-6:
            continue
        w0 = ((v1[1] - v2[1]) * (px - v2[0]) + (v2[0] - v1[0]) * (py - v2[1])) / denom
        w1 = ((v2[1] - v0[1]) * (px - v2[0]) + (v0[0] - v2[0]) * (py - v2[1])) / denom
        w2 = 1.0 - w0 - w1
        inside = (w0 >= -0.05) & (w1 >= -0.05) & (w2 >= -0.05)
        if inside.any():
            tz = w0[inside] * v0[2] + w1[inside] * v1[2] + w2[inside] * v2[2]
            np.minimum.at(cell_min_z, (cy_i[inside], cx_i[inside]), tz)

    # 3. Identify wide dry-floating platforms (erode 3x3 = 12x12 yd to skip narrow bridges/arches).
    ys, xs = np.mgrid[0:n_grid, 0:n_grid]
    wx = (xs + 0.5) * step - radius
    wy = (ys + 0.5) * step - radius
    gz_grid = sample_terrain_heights(grids, wx.ravel(), wy.ravel()).reshape(n_grid, n_grid)
    has_geom = cell_min_z < 1e8
    gap_grid = np.where(has_geom, cell_min_z - gz_grid, 0.0)
    dry_float = (~water_mask) & (gz_grid > -1e8) & has_geom & (gap_grid > 3.0) & (gap_grid < 150.0)

    p1 = np.pad(dry_float, 1, constant_values=False)
    core = np.ones_like(dry_float)
    for dy in (-1, 0, 1):
        for dx in (-1, 0, 1):
            core &= p1[1 + dy:1 + dy + n_grid, 1 + dx:1 + dx + n_grid]
    if not core.any():
        return empty

    p2 = np.pad(core, 2, constant_values=False)
    allow_zone = np.zeros_like(core)
    for dy in range(-2, 3):
        for dx in range(-2, 3):
            allow_zone |= p2[2 + dy:2 + dy + n_grid, 2 + dx:2 + dx + n_grid]
    allow_zone &= ~water_mask

    # 4. Find bottom-most exposed edges of solid faces using 0.05-yard quantized endpoints.
    # An edge qualifies when NO solid triangle sharing it descends below the edge itself
    # (catches both open bottom edges and closed floor-to-wall perimeter corners).
    quant = np.rint(verts * 20.0).astype(np.int64)
    t_solid = tris[solid_idx]
    e_a = t_solid[:, [0, 1, 2]].ravel()
    e_b = t_solid[:, [1, 2, 0]].ravel()
    tri_owner = np.repeat(solid_idx, 3)
    tri_min_z = np.repeat(sc[:, :, 2].min(axis=1), 3)

    qa, qb = quant[e_a], quant[e_b]
    swap = (qa[:, 0] > qb[:, 0]) | (
        (qa[:, 0] == qb[:, 0]) & ((qa[:, 1] > qb[:, 1]) | ((qa[:, 1] == qb[:, 1]) & (qa[:, 2] > qb[:, 2])))
    )
    lo = np.where(swap[:, None], qb, qa)
    hi = np.where(swap[:, None], qa, qb)
    keys = np.ascontiguousarray(np.concatenate((lo, hi), axis=1))
    key_view = keys.view(np.dtype((np.void, keys.dtype.itemsize * 6))).ravel()
    unique_keys, first_idx, inv = np.unique(key_view, return_index=True, return_inverse=True)
    edge_min_z = np.full(len(unique_keys), 1e9, dtype=np.float64)
    np.minimum.at(edge_min_z, inv, tri_min_z)
    edge_low_z = np.minimum(verts[e_a[first_idx], 2], verts[e_b[first_idx], 2])
    bnd = first_idx[edge_min_z >= edge_low_z - 0.5]

    pa = verts[e_a[bnd]]
    pb = verts[e_b[bnd]]
    owner = tri_owner[bnd]
    horiz = np.hypot(pb[:, 0] - pa[:, 0], pb[:, 1] - pa[:, 1])
    keep = (horiz >= 0.4) & (np.abs(pb[:, 2] - pa[:, 2]) <= 0.75 * horiz)
    pa, pb, owner, horiz = pa[keep], pb[keep], owner[keep], horiz[keep]
    if len(pa) == 0:
        return empty

    mid = 0.5 * (pa + pb)
    mx = np.floor((mid[:, 0] + radius) / step).astype(int).clip(0, n_grid - 1)
    my = np.floor((mid[:, 1] + radius) / step).astype(int).clip(0, n_grid - 1)

    # 5x5 (±8 yd) neighborhood min_z rejects overhanging roof eaves and canal bridges.
    pmin = np.pad(cell_min_z, 2, constant_values=1e9)
    local_min_z = cell_min_z.copy()
    for dy in range(-2, 3):
        for dx in range(-2, 3):
            local_min_z = np.minimum(local_min_z, pmin[2 + dy:2 + dy + n_grid, 2 + dx:2 + dx + n_grid])

    gza = sample_terrain_heights(grids, pa[:, 0], pa[:, 1])
    gzb = sample_terrain_heights(grids, pb[:, 0], pb[:, 1])
    is_bottom = (
        allow_zone[my, mx]
        & (gza > -1e8) & (gzb > -1e8)
        & ((pa[:, 2] - gza) > 2.5) & ((pb[:, 2] - gzb) > 2.5)
        & ((pa[:, 2] - gza) < 150.0) & ((pb[:, 2] - gzb) < 150.0)
        & (mid[:, 2] <= local_min_z[my, mx] + 3.0)
    )
    pa, pb, owner, horiz, gza, gzb = pa[is_bottom], pb[is_bottom], owner[is_bottom], horiz[is_bottom], gza[is_bottom], gzb[is_bottom]
    if len(pa) == 0:
        return empty

    # Use the city's dominant opaque vertical wall texture for uniform stone masonry foundations.
    wall_mask = solid_mask & (np.abs(nz) < 0.3)
    if wall_mask.any():
        utex, inv = np.unique(texs[wall_mask], return_inverse=True)
        foundation_tex = utex[int(np.argmax(np.bincount(inv, weights=twice_area[wall_mask])))]
    else:
        foundation_tex = texs[owner[0]]

    n_edges = len(pa)
    ba, bb = pa.copy(), pb.copy()
    ba[:, 2] = gza - 2.0
    bb[:, 2] = gzb - 2.0

    skirt_verts = np.empty((n_edges * 4, 3), dtype=np.float32)
    skirt_verts[0::4] = pa
    skirt_verts[1::4] = pb
    skirt_verts[2::4] = bb
    skirt_verts[3::4] = ba

    base_i = 4 * np.arange(n_edges, dtype=np.int32)
    skirt_tris = np.concatenate((np.column_stack((base_i, base_i + 1, base_i + 2)),
                                 np.column_stack((base_i, base_i + 2, base_i + 3))), axis=0)

    tile_scale = 12.0
    u_len = (horiz / tile_scale).astype(np.float32)
    va_h = ((pa[:, 2] - ba[:, 2]) / tile_scale).astype(np.float32)
    vb_h = ((pb[:, 2] - bb[:, 2]) / tile_scale).astype(np.float32)
    uv1 = np.zeros((n_edges, 3, 2), dtype=np.float32)
    uv1[:, 1, 0], uv1[:, 2, 0], uv1[:, 2, 1] = u_len, u_len, vb_h
    uv2 = np.zeros((n_edges, 3, 2), dtype=np.float32)
    uv2[:, 1, 0], uv2[:, 1, 1], uv2[:, 2, 1] = u_len, vb_h, va_h
    skirt_uvs = np.concatenate((uv1, uv2), axis=0)
    skirt_tex = np.full(2 * n_edges, foundation_tex, dtype=texs.dtype)
    return skirt_verts, skirt_tris, skirt_uvs, skirt_tex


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


def build(scene, folder, city):
    data = np.load(os.path.join(folder, "objects.npz"))
    modes, wall_count = double_sided_walls(data["vertices"], data["triangles"], data["blend_modes"])
    print(f"RESULT {wall_count} double-sided wall/roof faces", flush=True)
    if city.get("closed_ceilings", False):
        exposed = exposed_ceilings(data["vertices"], data["triangles"], modes)
        modes[exposed] &= ~np.uint8(ONE_SIDED)
        print(f"RESULT {exposed.sum()} exposed ceiling faces", flush=True)

    grids = []
    water_pts = []
    clip_targets = []
    for path in sorted(glob.glob(os.path.join(folder, "ground_*.npz"))):
        tile = np.load(path)
        heights, size = tile["heights"], float(tile["size"])
        east, north = float(tile["east"]), float(tile["north"])
        water = tile["water"]
        grids.append((east, north, size, surface_height_grid(heights, water)))
        count = heights.shape[0]
        across, down = np.meshgrid(*(2 * [np.arange(count) / (count - 1)]))
        ground_vertices = np.column_stack((east + across.ravel() * size,
                                           north - down.ravel() * size, heights.ravel()))
        corner = np.arange((count - 1) * count).reshape(count - 1, count)[:, :-1].ravel()
        gtriangles = np.concatenate((np.column_stack((corner, corner + count, corner + 1)),
                                     np.column_stack((corner + 1, corner + count, corner + count + 1))))
        ground = make_mesh(scene, os.path.basename(path), ground_vertices, gtriangles,
                           np.column_stack((across.ravel(), down.ravel()))[gtriangles])
        ground.data.materials.append(make_material(os.path.basename(path), path[:-3] + "png", 0, "EXTEND",
                                                   clip=True, clip_backface=True))
        ground.data.polygons.foreach_set("use_smooth", [True] * len(gtriangles))
        clip_targets.append(("ground", ground, ground_vertices))
        if len(water):
            corners = water.reshape(-1, 3)
            surface = np.column_stack((east + corners[:, 0] * size,
                                       north - corners[:, 1] * size, corners[:, 2]))
            water_pts.append(surface[:, :2])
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

    water_world = np.concatenate(water_pts, axis=0) if water_pts else np.zeros((0, 2), np.float64)
    skirt_verts, skirt_tris, skirt_uvs, skirt_tex = foundation_skirts(
        data["vertices"], data["triangles"], data["texture_ids"], modes, data["hidden_from"],
        grids, water_world, city,
    )
    print(f"RESULT {len(skirt_tris)} foundation skirt triangles", flush=True)

    all_tex = np.concatenate((data["texture_ids"], skirt_tex)) if len(skirt_tris) else data["texture_ids"]
    all_modes = np.concatenate((modes, np.zeros(len(skirt_tris), dtype=np.uint8))) if len(skirt_tris) else modes
    pairs, index = np.unique(np.column_stack((all_tex, all_modes)), axis=0, return_inverse=True)
    materials = [make_material(f"{texture}_{mode}", os.path.join(folder, f"{texture}.png"), int(mode), clip=True)
                 for texture, mode in pairs]

    n_orig = len(data["triangles"])
    orig_index = index.ravel()[:n_orig]
    vertices, triangles, uvs, hidden = (data[key] for key in ("vertices", "triangles", "uvs", "hidden_from"))
    uvs = uvs.reshape(n_orig, 3, 2)
    for bits in np.unique(hidden):
        # Trees and exterior towers with the same hidden directions share one object.
        chosen = hidden == bits
        used, corners = np.unique(triangles[chosen], return_inverse=True)
        part_vertices = vertices[used]
        objects = make_mesh(scene, "objects", part_vertices, corners.reshape(-1, 3), uvs[chosen])
        objects["hidden_from"] = int(bits)
        for material in materials:
            objects.data.materials.append(material)
        objects.data.polygons.foreach_set("material_index", orig_index[chosen].astype(np.int32))
        objects.data.update()
        clip_targets.append(("object", objects, part_vertices))

    if len(skirt_tris):
        foundations = make_mesh(scene, "foundations", skirt_verts, skirt_tris, skirt_uvs)
        foundations["hidden_from"] = 0
        for material in materials:
            foundations.data.materials.append(material)
        foundations.data.polygons.foreach_set("material_index", index.ravel()[n_orig:].astype(np.int32))
        foundations.data.update()
        clip_targets.append(("object", foundations, skirt_verts))

    return n_orig + len(skirt_tris), grids, clip_targets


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
    place = Vector((0, 0, city["base"])) - view * CAMERA_DISTANCE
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
    triangles, grids, clip_targets = build(scene, args.scene, city)
    add_light(scene)
    lens = bpy.data.cameras.new("camera")
    lens.type, lens.ortho_scale, lens.clip_start, lens.clip_end = "ORTHO", city["width"], 1, CLIP_END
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
        for kind, obj, part_vertices in clip_targets:
            values = (frontal_ground_clip(part_vertices, grids, city, yaw) if kind == "ground"
                      else frontal_object_clip(part_vertices, grids, city, yaw))
            obj.data.attributes["front_clip"].data.foreach_set("value", values)
            obj.data.update()
        bpy.context.view_layer.update()
        worst = max(worst, alignment_error(scene, camera, city, yaw))
        scene.render.filepath = os.path.join(args.scene, f"view_{index:02d}.png")
        bpy.ops.render.render(write_still=True)
        print(f"RESULT view {index} done at {time.time() - started:.0f}s", flush=True)
    print(f"RESULT largest alignment error {worst:.4f} px", flush=True)
    if worst > 0.5:
        raise SystemExit("The render does not match the addon's camera")


if __name__ == "__main__":
    main()
