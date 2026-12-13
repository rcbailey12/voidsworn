"""Prove planned cut profiles survived the actual stage 7 geometry export."""
from collections import Counter
from pathlib import Path
import runpy
import sys

import numpy as np
from mathutils import Vector
from mathutils.bvhtree import BVHTree

RECIPE = Path(__file__).resolve().parents[3] / 'recipe'
sys.path.insert(0, str(RECIPE))
from check_export import accessor, node_matrix, read_glb


def export_skin(ship_json, out):
    """Use the game exporter, without texture maps or installing the asset."""
    saved = sys.argv
    sys.argv = [str(RECIPE / 'export7.py'), '--', str(ship_json), str(out), 'unbaked=1']
    try:
        runpy.run_path(sys.argv[0], run_name='__main__')
    finally:
        sys.argv = saved


def skin_tree(path, code):
    gltf, blob = read_glb(path)
    points, triangles = [], []

    def visit(i, parent):
        node = gltf['nodes'][i]
        matrix = parent @ node_matrix(node)
        if 'mesh' in node:
            for p in gltf['meshes'][node['mesh']]['primitives']:
                mat = gltf['materials'][p['material']]['name']
                if mat not in (f'{code}_hull', f'{code}_parts'):
                    continue
                xyz = accessor(gltf, blob, p['attributes']['POSITION'])
                faces = accessor(gltf, blob, p['indices']).reshape(-1, 3) if 'indices' in p else np.arange(len(xyz)).reshape(-1, 3)
                triangles.extend((faces + len(points)).tolist())
                points.extend((xyz @ matrix[:3, :3].T + matrix[:3, 3]).tolist())
        for child in node.get('children', ()):
            visit(child, matrix)

    for i in gltf['scenes'][gltf.get('scene', 0)]['nodes']:
        visit(i, np.eye(4))
    assert triangles, f'{path}: no exterior geometry'
    return BVHTree.FromPolygons(points, triangles, all_triangles=True)


def game_vector(p):
    return Vector((p.x, p.z, -p.y))


def verify(path, code, planned, scale):
    """Each cut needs both its depressed floor and the original-height lip.

    Query by exact position in the exported triangles. A nearby fitting or
    the glazing above a cut may occlude it but cannot stand in for its floor.
    """
    tree = skin_tree(path, code)
    hits = Counter()
    failures = []
    for label, kind, mouth, floor, n, depth in planned:
        n = game_vector(n)
        tolerance = min(depth * scale * .05, 3e-6)
        for name, samples in (('lip', mouth), ('floor', floor)):
            for p in samples:
                q = game_vector(p) * scale
                if name == 'floor':
                    # Closest-point rounding along a thin triangle can push
                    # a floor sample out of range. Probe along its normal
                    # within the same tolerance before using the range test.
                    hit, normal, _, _ = tree.ray_cast(q + n * tolerance, -n, 2 * tolerance)
                    if hit is not None and normal.dot(n) >= .5:
                        continue
                neighbours = tree.find_nearest_range(q, tolerance)
                if not neighbours or (name == 'floor' and not any(normal.dot(n) >= .5 for _, normal, _, _ in neighbours)):
                    failures.append(f'{label}: missing {kind} {name} at {tuple(round(v, 6) for v in q)}')
                    break
        hits[kind] += 1
    assert planned, 'no structural cuts were registered for the export'
    assert not failures, f'{path}: {len(failures)} missing cut samples\n' + '\n'.join(failures[:15])
    print(f'PASS R549: {code} stage 7 GLB has a recessed floor and lip for all {sum(hits.values())} cuts {dict(hits)}')
