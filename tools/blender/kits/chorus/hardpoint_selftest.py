"""Check B21_11's finished stage 7 folders, after preview anchor fitting.

  blender -b --python-exit-code 1 -P hardpoint_selftest.py -- C0_DIR C1+A3b_DIR
"""

import json
import math
from pathlib import Path
import sys

from mathutils import Vector
import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[3] / 'recipe'))
from check_export import world_matrices
from contact_check import read_parts_fit, skin_edges
from glb_io import read_glb


CODE = 'B21_11'


def load(folder):
    path = folder / f'{CODE}.glb'
    report = json.loads((folder / f'{CODE}_export.json').read_text(encoding='utf-8'))
    if report['code'] != CODE or not report['hard_points'] or not report['weapons']:
        raise ValueError(f'{folder}: missing B21_11 hard points or weapon arcs')
    doc, _ = read_glb(str(path))
    world, _ = world_matrices(doc)
    points = [(n['name'], (world[i], n.get('extras', {}))) for i, n in enumerate(doc['nodes'])
              if n.get('name', '').startswith('hp_')]
    nodes = dict(points)
    names = [row['name'] for row in report['hard_points']]
    if len(names) != len(nodes) or len(points) != len(nodes) or set(names) != nodes.keys():
        raise ValueError(f'{folder}: GLB hard point roster differs from its export report')
    return report, nodes, path


def is_thorn(row):
    return row.get('kind') == 'gun' and row.get('weapon') == 'tendril' and row.get('arc') == 'T'


def compare(control, variant):
    base, base_nodes, _ = control
    grown, grown_nodes, _ = variant
    if [(r['slot'], r['weapon'], r['arc']) for r in grown['weapons']] != [
            (r['slot'], r['weapon'], r['arc']) for r in base['weapons']]:
        raise ValueError(f'{CODE}: weapon slots or arcs differ from C0')
    want = {row['name']: row for row in base['hard_points'] if not is_thorn(row)}
    have = {row['name']: row for row in grown['hard_points'] if not is_thorn(row)}
    if want.keys() != have.keys():
        raise ValueError(f'{CODE}: fitted hard point roster differs from C0')
    for name in want:
        if have[name] != want[name]:
            changed = [k for k in want[name].keys() | have[name].keys() if want[name].get(k) != have[name].get(k)]
            raise ValueError(f'{CODE}: {name} differs from C0 in {", ".join(sorted(changed))}')
        m0, ex0 = base_nodes[name]
        m1, ex1 = grown_nodes[name]
        if not np.array_equal(m0, m1) or ex0 != ex1:
            raise ValueError(f'{CODE}: {name} GLB transform or extras differ from C0')


def check_firing_lanes(variant):
    report, nodes, path = variant
    parts, length, scale = read_parts_fit(str(path))
    skin = max((p for p in parts if p.meta.get('closed') and skin_edges(p)[2] > 0),
               key=lambda p: p.area.sum())
    muzzles = [row for row in report['hard_points'] if row['kind'] == 'gun']
    if sorted(row['weapon'] for row in muzzles if row['arc'] == 'F') != ['bioplasma', 'tendril']:
        raise ValueError(f'{CODE}: expected one bow muzzle each for bile spray and caustic filaments')
    mouths = [row for row in muzzles if is_thorn(row)]
    if {row.get('socket') for row in mouths} != {f'flank_sac_seat_{i}' for i in range(1, 7)} or len(mouths) != 6:
        raise ValueError(f'{CODE}: expected exactly six flank mouths and no old deck muzzles')
    # Test each firing axis and two rings across each bow bore, from the actual
    # GLB muzzle plane to open space. The recessed glands are not part of the skin.
    angles = [i * math.tau / 24 for i in range(24)]
    rings = [(r * math.cos(a), r * math.sin(a)) for r in (.5, 1.) for a in angles]
    scale = float(scale)
    for row in muzzles:
        name = row['name']
        m, ex = nodes[name]
        centre = Vector(m[:3, 3]) * scale
        aim = -Vector(m[:3, 2]).normalized()
        right, up = Vector(m[:3, 0]).normalized(), Vector(m[:3, 1]).normalized()
        bore = ex['radius'] * scale
        offsets = [(0., 0.)] + (rings if row['arc'] == 'F' else [])
        for u, v in offsets:
            start = centre + bore * (u * right + v * up)
            if skin.tree.ray_cast(start, aim, length)[0] is not None:
                raise ValueError(f'{CODE}: grown skin crosses the fitted firing lane of {name}')


if __name__ == '__main__':
    c0, grown = map(load, map(Path, sys.argv[sys.argv.index('--') + 1:]))
    compare(c0, grown)
    check_firing_lanes(grown)
    print(f'PASS {CODE}: six flank mouths, other GLB hard points exact, unchanged weapon arcs, clear firing lanes', flush=True)
