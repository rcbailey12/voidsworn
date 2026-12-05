"""Exact stage 7 socket and turret frames before and after the weapon pass."""
import argparse
import json
from pathlib import Path
import sys

from prism_hardpoints_selftest import check as check_prism, node_frames, read_glb


def check(folder):
    path, = folder.glob('*.glb')
    if path.stem == 'I15_11':
        check_prism(folder)
        return
    fixture = Path(__file__).with_name('weapon_hardpoints_2964.json')
    baseline = json.loads(fixture.read_text(encoding='utf-8'))
    want = baseline['node_frames'][path.stem]
    doc, _ = read_glb(str(path))
    got = node_frames(doc)
    changed = [n for n in sorted(want.keys() | got.keys()) if want.get(n) != got.get(n)]
    if changed:
        raise ValueError(f'{path.stem} moved fitted frames: {", ".join(changed)}')
    print(f'PASS {path.stem}: {sum(n.startswith("hp_") for n in want)} exact fitted points')


def check_ribbon_weapons(folder, before):
    path, = folder.glob('*.glb')
    doc, _ = read_glb(str(path))
    old, _ = read_glb(str(before / path.stem / path.name))
    parts = doc['asset']['extras']['contact_parts']['parts']
    names = {p['name'] for p in parts}

    def picks(g, field):
        extras = [n.get('extras', {}) for n in g['nodes']]
        return {e['socket']: e[field] for e in extras if field in e}

    knots = picks(doc, 'weapon_skin')
    if knots != dict.fromkeys(picks(old, 'weapon_skin'), 'ribbon_knot'):
        raise ValueError(f'{path.stem}: not every tracking socket has a ribbon knot')
    for socket in knots:
        if f'{socket}_tied_ribbon_knot' not in names:
            raise ValueError(f'{path.stem} {socket}: missing tied band geometry')
    if path.stem == 'I15_11' and any(n.startswith('ithar_GP1_bridge_fwd_silver_') for n in names):
        raise ValueError('I15_11: old crown brackets still exported')

    launch = picks(doc, 'iris_exit')
    prior = picks(old, 'iris_exit')
    if launch.keys() != prior.keys():
        raise ValueError(f'{path.stem}: fixed Iris sockets changed')
    for socket, origin in launch.items():
        if f'{socket}_rolled_flute_barrel' not in names:
            raise ValueError(f'{path.stem} {socket}: missing rolled barrel geometry')
        p = prior[socket]
        # The geometry moves the visual exit to the lip on the old fore line.
        # It must not redirect fire or move the fitted marker tested above.
        if origin[0] <= p[0] or origin[1:] != p[1:]:
            raise ValueError(f'{path.stem} {socket}: Iris must advance along the same firing line')
    print(f'PASS {path.stem}: {len(knots)} knot sockets and {len(launch)} fixed fluted Iris firing lines')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('export_dirs', nargs='+', type=Path)
    parser.add_argument('--run4-before', type=Path, help='compare run 4 contact exports against the run 2 pilot root')
    args = parser.parse_args()
    try:
        for folder in args.export_dirs:
            check(folder)
            if args.run4_before:
                check_ribbon_weapons(folder, args.run4_before)
    except (OSError, ValueError, KeyError) as exc:
        sys.exit(f'FAIL {exc}')
