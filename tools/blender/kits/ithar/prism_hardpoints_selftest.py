"""Check the fitted I15_11 points against the #2894 export.

Run with Python: prism_hardpoints_selftest.py EXPORT_DIR
EXPORT_DIR is a stage 7 I15_11 export (a private preview or unbaked export also works).
The fixture records the unrounded GLB node frames from an unbaked stage 7
export at 80c15921. These frames fix position, forward and up without a tolerance.
"""

import json
from pathlib import Path
import sys


HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[2] / 'recipe'))
from glb_io import read_glb


def node_frames(doc):
    """Keep exact glTF transforms, including the turret frame above its muzzle."""
    nodes = doc['nodes']
    parents = {i: p for p, n in enumerate(nodes) for i in n.get('children', ())}
    frames = {}
    for i, n in enumerate(nodes):
        if not n.get('name', '').startswith('hp_'):
            continue
        while True:
            n = nodes[i]
            name = n['name']
            if name in frames:
                if frames[name][0] != i:
                    raise ValueError(f'duplicate fitted node name {name}')
                break
            parent = parents.get(i)
            frame = {k: n[k] for k in ('translation', 'rotation', 'scale', 'matrix') if k in n}
            if parent is not None:
                frame['parent'] = nodes[parent]['name']
            frames[name] = (i, frame)
            if parent is None:
                break
            i = parent
    return {name: frame for name, (_, frame) in frames.items()}


def check(folder):
    baseline = json.loads((HERE / 'prism_hardpoints_2894.json').read_text(encoding='utf-8'))
    doc, _ = read_glb(str(folder / 'I15_11.glb'))
    got = node_frames(doc)
    want = baseline['node_frames']
    changed = [name for name in sorted(got.keys() | want.keys()) if got.get(name) != want.get(name)]
    if changed:
        raise ValueError('fitted frames differ from #2894: ' + ', '.join(changed))
    count = sum(name.startswith('hp_') for name in want)
    print(f'PASS I15_11 hard points: {count} exact fitted frames match {baseline["recipe_commit"][:8]}')


if __name__ == '__main__':
    if len(sys.argv) != 2:
        sys.exit('usage: prism_hardpoints_selftest.py EXPORT_DIR')
    try:
        check(Path(sys.argv[1]))
    except (OSError, ValueError, KeyError) as exc:
        sys.exit(f'FAIL I15_11 hard points: {exc}')
