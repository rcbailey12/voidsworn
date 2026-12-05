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


def check_iris_geometry(folder):
    """Check the exported triangles at both ends of the actual morph."""
    import numpy as np
    from check_export import accessor

    path, = folder.glob('*.glb')
    doc, blob = read_glb(str(path))
    nodes = {n['name']: n for n in doc['nodes']}
    rows = doc['asset']['extras']['contact_parts']['parts']
    ids = {p['name']: i for i, p in enumerate(rows, 1)}
    main = doc['meshes'][nodes[path.stem]['mesh']]['primitives']
    for node in nodes.values():
        ex = node.get('extras', {})
        if 'iris_exit' not in ex:
            continue
        socket = ex['socket']
        label = f'{path.stem} {socket}'
        exit_ = np.asarray(ex['iris_exit'])
        barrel_id = ids[f'{socket}_rolled_flute_barrel']
        barrel = np.concatenate([
            accessor(doc, blob, p['attributes']['POSITION'])[
                accessor(doc, blob, p['attributes']['_CONTACT_PART']).ravel() == barrel_id]
            for p in main
        ]) - exit_
        # Ignore the broad root weld. Measure the fluted shank by the mouth.
        lip = barrel[barrel[:, 0] > -.28 * np.ptp(barrel[:, 0])]
        width = np.ptp(lip[:, 2])
        if width <= 0 or np.ptp(barrel[:, 0]) / width < 2.8:
            raise ValueError(f'{label}: barrel does not have an exposed-length shank')
        blades = doc['meshes'][nodes[ex['iris']]['mesh']]['primitives']
        for p in blades:
            closed = accessor(doc, blob, p['attributes']['POSITION']) - exit_
            opened = closed + accessor(doc, blob, p['targets'][0]['POSITION'])
            ix = accessor(doc, blob, p['indices']).reshape(-1, 3)
            for name, pose in (('closed', closed), ('open', opened)):
                tri = pose[ix]
                normal = np.cross(tri[:, 1] - tri[:, 0], tri[:, 2] - tri[:, 0])
                if np.any(normal[:, 0] <= 0):
                    raise ValueError(f'{label}: {name} leaves face into the barrel or fold over')
            # An axial face can pass the morph test yet be edge-on at the
            # battle camera. The lip and the leaves must face up together.
            normal = np.cross(closed[ix[:, 1]] - closed[ix[:, 0]], closed[ix[:, 2]] - closed[ix[:, 0]]).sum(axis=0)
            if normal[1] / normal[0] < .60:
                raise ValueError(f'{label}: Iris face is too flat to read from above')
            shut = 2 * np.linalg.norm(closed[:, 1:], axis=1).min() / width
            # Bound sample error by subtracting the longest edge of the
            # innermost ring's angular steps before scoring the opening.
            radial = np.linalg.norm(opened[:, 1:], axis=1)
            a, b = np.roll(ix, 1, axis=1), ix
            inner_edge = (radial[a] <= radial.min() * 1.001) & (radial[b] <= radial.min() * 1.001)
            error = np.linalg.norm(opened[a][inner_edge] - opened[b][inner_edge], axis=1).max()
            opening = (2 * radial.min() - error) / width
            if shut > .04 or opening < 1. / 3.:
                raise ValueError(f'{label}: aperture diameters {shut:.1%} closed, {opening:.1%} open')
        print(f'PASS {label}: forward-facing leaves, aperture {shut:.1%} shut and at least {opening:.1%} open')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('export_dirs', nargs='+', type=Path)
    parser.add_argument('--run4-before', type=Path, help='compare the current contact exports against the previous pilot root')
    parser.add_argument('--iris-geometry', action='store_true', help='check the fluted barrel and both Iris poses')
    args = parser.parse_args()
    try:
        for folder in args.export_dirs:
            check(folder)
            if args.run4_before:
                check_ribbon_weapons(folder, args.run4_before)
            if args.iris_geometry:
                check_iris_geometry(folder)
    except (OSError, ValueError, KeyError) as exc:
        sys.exit(f'FAIL {exc}')
