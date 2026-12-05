"""Compare stage 7 surface maps on visible skin, with finished ships as inputs.

blender -b --python-exit-code 1 -P surface_metrics.py -- installed.glb pilot.glb

The exported maps include export resizing and compression. Keep this comparison
separate from the stage 5 gate, which uses the maps packed in the painted blend.
"""
import json
from pathlib import Path
import sys

import bpy
import numpy as np

RECIPE = Path(__file__).resolve().parents[3] / 'recipe'
sys.path.insert(0, str(RECIPE))
from check_export import accessor, read_glb, world_matrices
from detail_check import REF, _blend_atlas, measure, skin_texels


def hull_value(rgb, weight):
    """Visible armour value and spread in sRGB luma, excluding separate light surfaces."""
    use = weight > 0
    luma = rgb[use] @ (.2126, .7152, .0722)
    w = weight[use]
    mean = np.average(luma, weights=w)
    return {'mean': float(mean), 'stdev': float(np.sqrt(np.average((luma - mean) ** 2, weights=w)))}


def hue_spread(rgb, weight):
    """Area-weighted central 90% HSV hue interval, centred on Eclipse violet."""
    peak = rgb.max(axis=-1)
    span = peak - rgb.min(axis=-1)
    # Nearly black and neutral pixels have no useful hue. Report their share.
    use = (weight > 0) & (peak >= .04) & (span >= np.maximum(.008, .08 * peak))
    w = weight[use]
    assert w.size, 'no chromatic visible skin texels'
    r, g, b = rgb[use].T
    m, d = peak[use], span[use]
    h = 60 * np.where(m == r, (g - b) / d, np.where(m == g, 2 + (b - r) / d, 4 + (r - g) / d))
    h = (h - 250 + 180) % 360 - 180 + 250
    order = np.argsort(h)
    q05, q95 = np.interp([.05, .95], np.cumsum(w[order]) / w.sum(), h[order])
    return {'p05_deg': float(q05 % 360), 'p95_deg': float(q95 % 360), 'spread_deg': float(q95 - q05),
            'chromatic_area_share': float(w.sum() / weight.sum())}


def _bind_maps(glb, doc, src, tag):
    outer = src['pbrMetallicRoughness']
    sources = {'albedo': outer['baseColorTexture'], 'orm': outer['metallicRoughnessTexture'],
               'normal': src['normalTexture']}
    material = bpy.data.materials.new(tag)
    material.use_nodes = True
    for key, tex in sources.items():
        image = doc['images'][doc['textures'][tex['index']]['source']]
        loaded = bpy.data.images.load(str(glb.parent / image['uri']), check_existing=False)
        loaded.name = f'{tag}_{key}'
        if key != 'albedo':
            loaded.colorspace_settings.name = 'Non-Color'
        material.node_tree.nodes.new('ShaderNodeTexImage').image = loaded
    return material


def mesh_detail(meshes, scale):
    """Hull sharp edges per square game unit, excluding UV splits and flat tessellation."""
    area = count = total = 0
    for coords, indices in meshes:
        # Weld coincident positions before deciding whether an edge is open.
        # The exported vertex stream splits at UV and hard-normal seams.
        weld, remap = np.unique(np.round(coords, 6), axis=0, return_inverse=True)
        tri = remap[indices]
        a, b, c = weld[tri].transpose((1, 0, 2))
        raw = np.cross(b - a, c - a)
        sizes = np.linalg.norm(raw, axis=1)
        valid = sizes > 1e-12
        area += sizes[valid].sum() * .5 * scale ** 2
        tri, normals = tri[valid], raw[valid] / sizes[valid, None]
        edges = np.sort(np.stack((tri, np.roll(tri, -1, axis=1)), axis=2).reshape(-1, 2), axis=1)
        order = np.lexsort((edges[:, 1], edges[:, 0]))
        edges, normals = edges[order], np.repeat(normals, 3, axis=0)[order]
        starts = np.r_[0, np.flatnonzero(np.any(edges[1:] != edges[:-1], axis=1)) + 1]
        group = np.diff(np.r_[starts, len(edges)])
        paired = starts[group == 2]
        turns = (normals[paired] * normals[paired + 1]).sum(axis=1) < np.cos(np.deg2rad(30))
        # Do not count unpaired edges. Clipped cap triangulation can contain
        # T-junctions that are not real creases on the surface.
        sharp = edges[paired[turns]]
        count += len(sharp)
        total += np.linalg.norm(weld[sharp[:, 0]] - weld[sharp[:, 1]], axis=1).sum() * scale
    return {'area': float(area), 'sharp_edges_per_unit2': count / area, 'sharp_length_per_unit2': total / area}


def exported_metrics(glb):
    """Rebuild only exterior triangles and UVs to use the stage 5 area sampler."""
    bpy.ops.wm.read_factory_settings(use_empty=True)
    doc, blob = read_glb(glb)
    cell = glb.stem
    transforms, _ = world_matrices(doc)
    materials = {}
    tri_counts = dict(hull=0, parts=0)
    hull_meshes = []
    ship_coords = []
    for i, node in enumerate(doc['nodes']):
        if 'mesh' not in node:
            continue
        matrix = transforms[i]
        for p in doc['meshes'][node['mesh']]['primitives']:
            idx = p['material']
            m = doc['materials'][idx]
            atlas = m['name'].removeprefix(cell + '_')
            if atlas not in ('hull', 'parts', 'glow'):
                continue
            coords = accessor(doc, blob, p['attributes']['POSITION']) @ matrix[:3, :3].T + matrix[:3, 3]
            indices = accessor(doc, blob, p['indices']).reshape(-1, 3) if 'indices' in p else np.arange(len(coords)).reshape(-1, 3)
            mesh = bpy.data.meshes.new(atlas)
            mesh.from_pydata(coords.tolist(), [], indices.tolist())
            obj = bpy.data.objects.new(atlas, mesh)
            bpy.context.scene.collection.objects.link(obj)
            if atlas == 'glow':
                obj['emissive_zone'] = 'glow'
                continue
            ship_coords.append(coords)
            if atlas == 'hull':
                hull_meshes.append((coords, indices))
            tri_counts[atlas] += len(indices)
            if idx not in materials:
                materials[idx] = _bind_maps(glb, doc, m, f'{cell}_{atlas}')
            mesh.materials.append(materials[idx])
            uv = accessor(doc, blob, p['attributes']['TEXCOORD_0']).copy()
            uv[:, 1] = 1 - uv[:, 1]
            mesh.uv_layers.new().data.foreach_set('uv', uv[indices].ravel())
    assert all(tri_counts.values()), f'{glb}: both exterior atlases are required'
    result = {'file': str(glb), 'triangles': tri_counts, 'finish': measure(glb.parent, cell)}
    length_world = next((n.get('extras', {}).get('length_world') for n in doc['nodes'] if n.get('name') == cell), None)
    if cell in ('V16_37', 'V17_37') and length_world:
        extent = np.ptp(np.concatenate(ship_coords), axis=0).max()
        result['hull_detail'] = mesh_detail(hull_meshes, length_world / extent)
    # Compare the armour separately from machinery and emissive geometry.
    if cell == 'D21_23':
        weights = skin_texels(cell, REF)['hull']
        rgb = _blend_atlas(f'{cell}_hull_albedo')
        result['hull_hue'] = hue_spread(rgb, weights)
        result['hull_value'] = hull_value(rgb, weights)
    return result


if __name__ == '__main__':
    for path in sys.argv[sys.argv.index('--') + 1:]:
        print('SURFACE_METRICS ' + json.dumps(exported_metrics(Path(path).resolve())), flush=True)
