"""Exact stage 7 socket and turret frames before and after the weapon pass."""
import argparse
from collections import defaultdict
import json
from pathlib import Path
import sys

from prism_hardpoints_selftest import check as check_prism, node_frames, read_glb


I16_HYBRID_NODES = frozenset((
    'I16_11', 'turret_0', 'hp_bay_0', 'hp_bay_1', 'hp_board_0', 'hp_board_1',
    'hp_breach_0', 'hp_breach_1', 'hp_breach_2', 'hp_breach_3', 'hp_breach_4',
    'hp_core', 'hp_eng_0', 'hp_rcs_0', 'hp_rcs_1', 'hp_rcs_2', 'hp_rcs_3',
    'hp_w0_pulsar_F_0', 'hp_w1_turret_T_0',
))
I16_PINNED_FRAMES = (
    'hp_bay_0', 'hp_bay_1', 'hp_core', 'hp_eng_0',
    'hp_w0_pulsar_F_0', 'turret_0', 'hp_w1_turret_T_0',
)


def _check_i16_hybrid(doc, want):
    import numpy as np

    got = node_frames(doc)
    if set(got) != I16_HYBRID_NODES:
        raise ValueError(f'I16_11 node set mismatch: {sorted(set(got) ^ I16_HYBRID_NODES)}')
    for name in I16_PINNED_FRAMES:
        g, w = got[name], want[name]
        if g.get('parent') != w.get('parent'):
            raise ValueError(f'I16_11 {name}: parent {g.get("parent")!r} != {w.get("parent")!r}')
        for key in ('translation', 'rotation', 'scale'):
            if (key in g) != (key in w):
                raise ValueError(f'I16_11 {name}: key {key} presence changed')
            if key in w and not np.allclose(g[key], w[key], atol=1e-5):
                raise ValueError(f'I16_11 {name}: {key} moved from {w[key]} to {g[key]}')
    by_name = {n['name']: n for n in doc['nodes']}
    for i in range(5):
        clear = float(by_name[f'hp_breach_{i}'].get('extras', {}).get('clear', 0.0))
        if clear < 0.030:
            raise ValueError(f'I16_11 hp_breach_{i}: clearance {clear:.4f} < 0.030')
    print(f'PASS I16_11: {sum(n.startswith("hp_") for n in got)} fitted points (7 pinned frames + 4 RCS + 5 clear breaches)')


def check(folder):
    path, = folder.glob('*.glb')
    if path.stem == 'I15_11':
        check_prism(folder)
        return
    fixture = Path(__file__).with_name('weapon_hardpoints_2964.json')
    baseline = json.loads(fixture.read_text(encoding='utf-8'))
    want = baseline['node_frames'][path.stem]
    doc, _ = read_glb(str(path))
    if path.stem == 'I16_11':
        _check_i16_hybrid(doc, want)
        return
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

    if path.stem == 'I16_11':
        launch = picks(doc, 'iris_exit')
        prior = picks(old, 'iris_exit')
        if launch.keys() != prior.keys() or set(launch) != {'L1'}:
            raise ValueError(f'I16_11: fixed Iris sockets changed: {sorted(launch)}')
        if 'ithar_GA1_needle' not in names:
            raise ValueError('I16_11 L1: missing authored needle geometry')
        origin, p = launch['L1'], prior['L1']
        if origin[0] <= p[0] or origin[1:] != p[1:]:
            raise ValueError('I16_11 L1: Iris must advance along the same firing line')
        turrets = {n.get('extras', {}).get('socket') for n in doc['nodes'] if n.get('extras', {}).get('kind') == 'turret'}
        if turrets != {'O1'}:
            raise ValueError(f'I16_11: expected O1 turret node, got {sorted(turrets)}')
        print('PASS I16_11: O1 rigid turret and L1 authored needle Iris firing line')
        return

    knots = picks(doc, 'weapon_skin')
    if knots != dict.fromkeys(picks(old, 'weapon_skin'), 'ribbon_knot'):
        raise ValueError(f'{path.stem}: not every tracking socket has a ribbon knot')
    for socket in knots:
        if f'{socket}_tied_ribbon_knot' not in names:
            raise ValueError(f'{path.stem} {socket}: missing tied band geometry')
    if path.stem == 'I15_11' and any(n.startswith('ithar_GP1_bridge_') and '_silver_' in n for n in names):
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


def iris_solids(closed, ix, label):
    """Recover each leaf across glTF's UV/normal splits and check its wound shell."""
    import numpy as np

    _, weld = np.unique(np.round(closed, 7), axis=0, return_inverse=True)
    edges, links = defaultdict(list), defaultdict(set)
    for a, b, c in weld[ix].tolist():
        for u, v in ((a, b), (b, c), (c, a)):
            edges[min(u, v), max(u, v)].append(u < v)
            links[u].add(v)
            links[v].add(u)
    if any(k[0] == k[1] or len(uses) != 2 or uses[0] == uses[1] for k, uses in edges.items()):
        raise ValueError(f'{label}: leaf is not a solid, consistently wound shell')
    todo = set(links)
    components = 0
    while todo:
        stack = [todo.pop()]
        components += 1
        while stack:
            new = links[stack.pop()] & todo
            todo -= new
            stack.extend(new)
    if components < 5:
        raise ValueError(f'{label}: only {components} solid leaves')
    return components


def aperture(pose, ix):
    """Exact clearance to the closest projected triangle edge, not just a sample vertex."""
    import numpy as np

    tri = pose[ix][:, :, 1:]
    side = np.roll(tri, -1, axis=1) - tri
    cross = side[:, :, 1] * tri[:, :, 0] - side[:, :, 0] * tri[:, :, 1]
    if np.any((cross > 1e-14).all(axis=1) | (cross < -1e-14).all(axis=1)):
        return 0.
    length_sq = (side ** 2).sum(axis=2)
    t = -(tri * side).sum(axis=2) / np.maximum(length_sq, 1e-20)
    return 2. * np.linalg.norm(tri + side * np.clip(t, 0., 1.)[:, :, None], axis=2).min()


def check_iris_geometry(folder):
    """Check the exported solid leaves and their clear apertures at both ends of the actual morph."""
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
        if path.stem == 'I16_11':
            barrel_id = ids['ithar_GA1_needle']
            land = [(p['material'], accessor(doc, blob, p['attributes']['POSITION'])[mask])
                    for p in main if np.any(mask := accessor(doc, blob, p['attributes']['_CONTACT_PART']).ravel() == barrel_id)]
            if not land:
                raise ValueError(f'{label}: missing ithar_GA1_needle contact geometry')
            blades = doc['meshes'][nodes[ex['iris']]['mesh']]['primitives']
            for p in blades:
                closed = accessor(doc, blob, p['attributes']['POSITION']) - exit_
                opened = closed + accessor(doc, blob, p['targets'][0]['POSITION'])
                ix = accessor(doc, blob, p['indices']).reshape(-1, 3)
                leaves = iris_solids(closed, ix, label)
                leaf_radius = np.linalg.norm(closed[:, 1:], axis=1).max()
                if leaf_radius <= 0:
                    raise ValueError(f'{label}: degenerate iris leaf radius')
                if np.linalg.norm(closed, axis=1).min() >= 0.010:
                    raise ValueError(f'{label}: iris blades detached from iris_exit')
                shut, opening = (aperture(pose, ix) / (2.0 * leaf_radius) for pose in (closed, opened))
                if opening <= shut or opening < 0.50:
                    raise ValueError(f'{label}: aperture diameters {shut:.1%} closed, {opening:.1%} open')
            print(f'PASS {label}: {leaves} solid needle iris leaves, aperture {shut:.1%} shut and {opening:.1%} open')
            continue
        barrel_id = ids[f'{socket}_rolled_flute_barrel']
        land = [(p['material'], accessor(doc, blob, p['attributes']['POSITION'])[mask])
                for p in main if np.any(mask := accessor(doc, blob, p['attributes']['_CONTACT_PART']).ravel() == barrel_id)]
        barrel = np.concatenate([points for _, points in land]) - exit_
        blades = doc['meshes'][nodes[ex['iris']]['mesh']]['primitives']
        for p in blades:
            if p['material'] not in {m for m, _ in land}:
                raise ValueError(f'{label}: leaves do not share the fluted pearl finish')
            closed = accessor(doc, blob, p['attributes']['POSITION']) - exit_
            opened = closed + accessor(doc, blob, p['targets'][0]['POSITION'])
            ix = accessor(doc, blob, p['indices']).reshape(-1, 3)
            leaves = iris_solids(closed, ix, label)
            rake = 0.
            for name, pose in (('closed', closed), ('open', opened)):
                tri = pose[ix]
                normal = np.cross(tri[:, 1] - tri[:, 0], tri[:, 2] - tri[:, 0])
                front = normal[normal[:, 0] > .24 * np.linalg.norm(normal, axis=1)].sum(axis=0)
                if front[0] <= 0 or front[1] < 1.20 * front[0]:
                    raise ValueError(f'{label}: {name} Iris face is too flat to read from above')
                if name == 'closed':
                    rake = front[1] / front[0]
            # Measure across the shank within one leaf radius of the lip
            # in the cut's own plane. A fore-axis slice through the bevel
            # can accidentally include the Ark's wider bow graft.
            leaf_radius = np.linalg.norm(closed[:, 1:], axis=1).max()
            cut = barrel[:, 0] + rake * barrel[:, 1]
            lip = barrel[cut > -leaf_radius]
            width = np.ptp(lip[:, 2]) if len(lip) else 0.
            if width <= 0 or np.ptp(cut) / width < 2.8:
                raise ValueError(f'{label}: barrel does not have an exposed-length shank')
            seat = closed[:, 0] + rake * closed[:, 1]
            if seat.min() < -.16 * leaf_radius or seat.max() > .05 * leaf_radius:
                raise ValueError(f'{label}: closed leaves do not sit flush in the barrel lip')
            shut, opening = (aperture(pose, ix) / width for pose in (closed, opened))
            if shut > .04 or opening < 1. / 3.:
                raise ValueError(f'{label}: aperture diameters {shut:.1%} closed, {opening:.1%} open')
        print(f'PASS {label}: {leaves} solid pearl leaves, aperture {shut:.1%} shut and {opening:.1%} open')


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
