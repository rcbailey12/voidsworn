"""Check exterior kit joins on stage 7 GLBs, in drawn board units (Refs #2894).

  blender -b --python-exit-code 1 -P tools/recipe/contact_check.py -- ship.glb [ship2.glb ...]

Export with contact=1 (automatic for private previews). A joined mesh without the
part map is not auditable. Untagged structural parts must connect to the primary
hull, possibly through other parts. Builders can additionally name exact hosts
and require contact in successive longitudinal stations for long seams.
Continuous skins marked closed also require two oppositely wound triangles
at each welded edge and an outward-facing exterior, including every rolled
end and folded pocket.
"""

import argparse
from dataclasses import dataclass
import json
from pathlib import Path
import re
import sys

from mathutils.bvhtree import BVHTree
from mathutils.kdtree import KDTree
import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_export import accessor, world_matrices
from glb_io import read_glb


GAP = 0.015            # drawn board units, about 0.09% of a cruiser length
WELD = 0.00002         # only undo the exporter splits at UV and material seams
PLANE = 0.00025        # near-coincident skins, not an ordinary buried lap


def board_length(length):
    table = Path(__file__).resolve().parents[2] / 'godot/render/hull_table.gd'
    curve = json.loads(re.search(r'const SIZE_CURVE := (\[.*\])', table.read_text(encoding='utf8'))[1])
    for (a, u), (b, v) in zip(curve, curve[1:]):
        if length <= b or b == curve[-1][0]:
            return u + (length - a) * (v - u) / (b - a)
    raise ValueError('empty SIZE_CURVE')


@dataclass
class Part:
    name: str
    meta: dict
    xyz: np.ndarray
    faces: np.ndarray

    def __post_init__(self):
        tri = self.xyz[self.faces]
        normals = np.cross(tri[:, 1] - tri[:, 0], tri[:, 2] - tri[:, 0])
        length = np.linalg.norm(normals, axis=1)
        good = length > 1e-12
        self.faces = self.faces[good]
        self.area = length[good] * .5
        self.normals = normals[good] / length[good, None]
        self.centres = tri[good].mean(axis=1)
        self.lo, self.hi = self.xyz.min(axis=0), self.xyz.max(axis=0)
        self.tree = BVHTree.FromPolygons(self.xyz.tolist(), self.faces.tolist(), all_triangles=True)


def components(name, meta, xyz, faces, liner=None):
    """Recover connected islands lost to UV/material splits, never weld across source objects.

    When per-face liner flags are passed on a closed shell, welding runs across all faces first
    so closing rims assigned the *_inside_skin material stay in the exterior topology audit,
    while completely detached *_inside_skin liner islands are emitted as contact-only liners.
    """
    _, first, inverse = np.unique(np.rint(xyz / WELD).astype(np.int64), axis=0,
                                  return_index=True, return_inverse=True)
    xyz, faces = xyz[first], inverse[faces]
    # Discard degenerate welded faces (collapsed vertices or zero-area slivers) before grouping
    # so they cannot bridge a detached *_inside_skin liner island back into the exterior audit.
    tri = xyz[faces]
    normals = np.cross(tri[:, 1] - tri[:, 0], tri[:, 2] - tri[:, 0])
    good = (
        (faces[:, 0] != faces[:, 1])
        & (faces[:, 1] != faces[:, 2])
        & (faces[:, 2] != faces[:, 0])
        & (np.linalg.norm(normals, axis=1) > 1e-12)
    )
    faces = faces[good]
    if liner is not None:
        liner = np.asarray(liner, dtype=bool)[good]
    parent = list(range(len(xyz)))

    def root(i):
        while parent[i] != i:
            parent[i] = parent[parent[i]]
            i = parent[i]
        return i

    for a, b, c in faces.tolist():
        parent[root(b)] = parent[root(c)] = root(a)
    by_root = {}
    for fi, face in enumerate(faces.tolist()):
        by_root.setdefault(root(face[0]), []).append((face, bool(liner[fi]) if liner is not None else False))
    exterior_groups = []
    liner_groups = []
    for rows in by_root.values():
        group_faces = [face for face, _ in rows]
        if liner is not None and meta.get('closed') and all(is_lin for _, is_lin in rows):
            liner_groups.append(group_faces)
        else:
            exterior_groups.append(group_faces)
    for suffix, group_meta, groups in (
        ('', meta, exterior_groups),
        ('_liner', {**meta, 'closed': False, 'liner': True, 'hosts': []}, liner_groups),
    ):
        for i, rows in enumerate(groups, 1):
            ids, local = np.unique(rows, return_inverse=True)
            p = Part(name + suffix if len(groups) == 1 else f'{name}{suffix}#{i}',
                     group_meta, xyz[ids], local.reshape(-1, 3))
            if len(p.faces):
                yield p


def read_parts(path):
    parts, length, _ = read_parts_fit(path)
    return parts, length


def skin_pose(doc, blob, idx, attr, world, parent, yaw):
    """Evaluate the exported skin, not a copy of the Blender rig recipe."""
    nodes = doc['nodes']
    skin = doc['skins'][nodes[idx]['skin']]
    joints = skin['joints']
    joint_ids = attr('JOINTS_0')
    weights = attr('WEIGHTS_0')
    if not np.allclose(weights.sum(axis=1), 1.) or weights.min() < 0.:
        raise ValueError('unnormalized flank skin weights')
    bind = accessor(doc, blob, skin['inverseBindMatrices']).reshape(-1, 4, 4).transpose(0, 2, 1)
    pivot = parent[joints[0]]
    while pivot in parent and 'skin_bone' not in nodes[pivot].get('extras', {}):
        pivot = parent[pivot]
    ex = nodes[pivot].get('extras', {})
    aim = next((k for k, j in enumerate(joints) if nodes[j]['name'] == ex.get('skin_bone')), -1)
    if aim < 0 or len(joints) != 2:
        raise ValueError('flank skin needs exactly one static joint and one aim joint')
    a = np.deg2rad(yaw * ex['skin_yaw'])
    c, s = np.cos(a), np.sin(a)
    turn = world[pivot] @ np.array([[c, 0, s, 0], [0, 1, 0, 0], [-s, 0, c, 0], [0, 0, 0, 1]]) @ np.linalg.inv(world[pivot])
    verts = attr('POSITION')
    matrices = np.stack([(turn @ world[j] if k == aim else world[j]) @ bind[k] for k, j in enumerate(joints)])
    posed = verts @ matrices[:, :3, :3].transpose(0, 2, 1) + matrices[:, None, :3, 3]
    return np.sum(posed[joint_ids, np.arange(len(verts))[:, None]] * weights[:, :, None], axis=1)


def read_parts_fit(path, yaw=0.):
    """Also return board units per GLB unit, for mapping proof points back to the mesh."""
    doc, blob = read_glb(path)
    meta = doc['asset'].get('extras', {}).get('contact_parts', {})
    rows = meta.get('parts', [])
    if meta.get('version') != 1 or not rows:
        raise ValueError('missing contact part map (re-export with contact=1)')
    if len({row['name'] for row in rows}) != len(rows):
        raise ValueError('duplicate source part names')
    world, parent = world_matrices(doc)
    lengths = [n.get('extras', {}).get('length_world') for n in doc['nodes']
               if n.get('extras', {}).get('length_world')]
    if len(lengths) != 1 or not np.isfinite(lengths[0]) or lengths[0] <= 0:
        raise ValueError('invalid export length_world')
    length = board_length(lengths[0])
    mats = [m.get('name', '') for m in doc.get('materials', [])]
    xmin, xmax = float('inf'), -float('inf')
    chunks = [[] for _ in rows]
    for idx, node in enumerate(doc['nodes']):
        if 'mesh' not in node or node.get('extras', {}).get('kind') == 'joint_face':
            continue
        mat = world[idx]
        for p in doc['meshes'][node['mesh']]['primitives']:
            if p.get('mode', 4) != 4 or '_CONTACT_PART' not in p['attributes']:
                raise ValueError(f'{node["name"]}: mesh has no tagged triangles')
            mi = p.get('material')
            is_liner = (mi is not None and 0 <= mi < len(mats) and mats[mi].endswith('_inside_skin'))
            def attr(k):
                return accessor(doc, blob, p['attributes'][k])
            verts = (skin_pose(doc, blob, idx, attr, world, parent, yaw) if 'skin' in node
                     else attr('POSITION') @ mat[:3, :3].T + mat[:3, 3])
            ids = attr('_CONTACT_PART').ravel()
            faces = accessor(doc, blob, p['indices']).reshape(-1, 3)
            tags = ids[faces]
            if (not np.isfinite(verts).all() or not np.equal(tags, tags[:, :1]).all()
                    or not np.equal(tags, np.rint(tags)).all() or tags.min() < 1 or tags.max() > len(rows)):
                raise ValueError(f'{node["name"]}: invalid contact geometry or mixed part IDs')
            for id_ in np.unique(tags[:, 0]).astype(int):
                selected = faces[tags[:, 0] == id_]
                used, local = np.unique(selected, return_inverse=True)
                chunks[id_ - 1].append((verts[used], local.reshape(-1, 3), is_liner))
                xmin, xmax = min(xmin, verts[used, 0].min()), max(xmax, verts[used, 0].max())
    if not np.isfinite(xmax - xmin) or xmax <= xmin:
        raise ValueError('no measurable mesh length')
    fit = next((n['extras']['weapon_fit_bounds'] for n in doc['nodes']
                if 'weapon_fit_bounds' in n.get('extras', {})), ())
    drawn_span = fit[3] - fit[0] if len(fit) == 6 else xmax - xmin
    scale = length / drawn_span   # ShipView._fit, not just length_world times raw vertices
    parts = []
    for row, blocks in zip(rows, chunks):
        if not blocks:
            raise ValueError(f'{row["name"]}: part vanished from export')
        if row['role'] == 'interior':
            continue
        # Weld all faces of a source part first so closing rims assigned *_inside_skin stay in
        # the closed exterior topology audit, while completely detached *_inside_skin liner islands
        # (such as clipped B21_11 inner skins, PR #3360) remain contact-only for shank checks.
        offsets = np.cumsum([0] + [len(verts) for verts, _, _ in blocks[:-1]])
        xyz = np.vstack([verts for verts, _, _ in blocks]) * scale
        tris = np.vstack([tris + shift for shift, (_, tris, _) in zip(offsets, blocks)])
        liner_flags = np.concatenate([np.full(len(t), is_lin, dtype=bool) for _, t, is_lin in blocks])
        if row.get('closed') and liner_flags.all():
            raise ValueError(f'{row["name"]}: closed skin has no exterior surface')
        islands = list(components(row['name'], row, xyz, tris, liner=liner_flags if row.get('closed') else None))
        if not any(not p.meta.get('liner') for p in islands):
            raise ValueError(f'{row["name"]}: only degenerate triangles')
        parts.extend(islands)
    return parts, length, scale


def weapon_sweep(path, rest):
    """Prove each fitted flexing weapon stays on the same static land."""
    doc, blob = read_glb(path)
    world, parent = world_matrices(doc)
    skin_groups = set()
    for idx, node in enumerate(doc['nodes']):
        if 'skin' not in node:
            continue
        pv = parent[idx]
        while pv in parent and 'skin_role' not in doc['nodes'][pv].get('extras', {}):
            pv = parent[pv]
        ex = doc['nodes'][pv].get('extras', {})
        if ex.get('skin_role') != 'weapon':
            continue
        skin_groups.add(ex['socket'])
        fixed = moving = False
        for prim in doc['meshes'][node['mesh']]['primitives']:
            def attr(k):
                return accessor(doc, blob, prim['attributes'][k])
            skin = doc['skins'][node['skin']]
            joint = next((i for i, n in enumerate(skin['joints']) if doc['nodes'][n]['name'] == ex['skin_bone']), -1)
            if joint < 0:
                raise ValueError(f'{ex["socket"]}: no aim joint')
            w = np.sum(np.where(attr('JOINTS_0') == joint, attr('WEIGHTS_0'), 0.), axis=1)
            fixed |= bool(np.any(w == 0.))
            moving |= bool(np.any(w == 1.))
            base = skin_pose(doc, blob, idx, attr, world, parent, 0.)
            for yaw in (-1., -.5, .5, 1.):
                posed = skin_pose(doc, blob, idx, attr, world, parent, yaw)
                if not np.allclose(posed[w == 0.], base[w == 0.], atol=WELD, rtol=0.):
                    raise ValueError(f'{ex["socket"]}: outer root moved at yaw {yaw:g}')
                if np.any(w == 1.) and np.linalg.norm(posed[w == 1.] - base[w == 1.], axis=1).max() <= WELD:
                    raise ValueError(f'{ex["socket"]}: crown stayed fixed at yaw {yaw:g}')
        if not fixed or not moving:
            raise ValueError(f'{ex["socket"]}: skin needs both a stationary root and a fully weighted crown')
    static = [p for p in rest if p.meta['group'] not in skin_groups]
    mounts = [p for p in rest if p.meta['group'] in skin_groups]
    hosts = {m.name: [h for h in static if bounds_gap(m, h) <= GAP and not contact(m, h)[1]] for m in mounts}
    if not skin_groups or set(m.meta['group'] for m in mounts) != skin_groups:
        raise ValueError('no fitted weapon skins in the contact map')
    rows = []
    for yaw in (-1., -.5, 0., .5, 1.):
        parts, _, _ = read_parts_fit(path, yaw) if yaw else (rest, None, None)
        active = {p.name: p for p in parts if p.meta['group'] in skin_groups}
        static_at = {p.name: p for p in parts if p.meta['group'] not in skin_groups}
        for m in mounts:
            matches = [(host.name, contact(active[m.name], static_at[host.name])) for host in hosts[m.name]
                       if m.name in active]
            good = [(n, g) for n, (g, misses) in matches if not misses]
            name, gap = min(good, key=lambda hit: hit[1]) if good else ('fixed hull', float('inf'))
            rows.append(dict(part=m.name, host=name, gap=gap, pose=yaw, kind='weapon_root',
                             missing_stations=[] if good else [0], fringe_area=0., failed=not good))
    return rows


def unchanged_joins(rows, parts, scale, baseline):
    """Only identical stock geometry or already fringed faces can be inherited."""
    original, _, old_scale = read_parts_fit(baseline)
    old = {p.name: p for p in original}
    new = {p.name: p for p in parts}
    same = {}

    def triangles(p, factor, ids=slice(None)):
        pts = np.rint(p.xyz[p.faces[ids]] / (factor * 1e-7)).astype(np.int64)
        return [tuple(sorted(map(tuple, tri))) for tri in pts]

    def stock(name):
        if name not in same:
            a, b = old.get(name), new.get(name)
            if a is None or b is None:
                same[name] = False
            else:
                same[name] = sorted(triangles(a, old_scale)) == sorted(triangles(b, scale))
        return same[name]

    def local_faces(part, factor, lo, hi):
        vertices = part.xyz[part.faces] / factor
        ids = np.flatnonzero(np.all((vertices.max(axis=1) >= lo) & (vertices.min(axis=1) <= hi), axis=1))
        return sorted(triangles(part, factor, ids))

    for row in rows:
        if not row['failed'] or row.get('kind') == 'weapon_root':
            continue
        a, b = row['part'], row['host']
        if stock(a) and stock(b):
            row['unchanged_stock'] = True
        elif a in old and b in old and not row.get('kind') and row['missing_stations'] and stock(a):
            # The host may span the entire ship. A change at the bow cannot
            # affect a gap aft when even its closest land has not changed.
            distance = row['gap'] / scale
            margin = distance + GAP / scale
            lo, hi = new[a].lo / scale - margin, new[a].hi / scale + margin
            if (abs(nearest(old[a], old[b]) / old_scale - distance) <= WELD / scale and
                    local_faces(old[b], old_scale, lo, hi) == local_faces(new[b], scale, lo, hi)):
                row['unchanged_stock'] = True
        elif a in old and b in old and not row.get('kind') and not row['missing_stations'] and row['fringe_area'] > GAP ** 2:
            old_part, old_ids = fringe_faces(old[a], old[b])
            new_part, new_ids = fringe_faces(new[a], new[b])
            prior = set(triangles(old_part, old_scale, old_ids))
            now = set(triangles(new_part, scale, new_ids))
            if now and now <= prior and old_part.name == new_part.name:
                row['unchanged_stock'] = True


def bounds_gap(a, b):
    return np.linalg.norm(np.maximum(0, np.maximum(a.lo - b.hi, b.lo - a.hi)))


def local_samples(a, b, limit):
    # Use corners and face centres. The BVH intersection below handles a
    # crossing that falls between these samples, e.g. a thin tube on a big quad.
    lo, hi = b.lo - limit, b.hi + limit
    for points in (a.xyz, a.centres):
        yield from points[np.all((points >= lo) & (points <= hi), axis=1)]


def contact(a, b, limit=GAP, stations=1):
    """Measured gap, and any unseated longitudinal stations (indexed from aft)."""
    if bounds_gap(a, b) > limit:
        return None, list(range(stations))
    cuts = np.linspace(a.lo[0], a.hi[0], stations + 1)[1:-1]
    best = np.full(stations, np.inf)
    for ai, bi in a.tree.overlap(b.tree):
        # A triangle can cover multiple bins. Only the intersection's common X
        # range counts, not the full extent of one triangle on its own.
        x0, x1 = a.xyz[a.faces[ai], 0], b.xyz[b.faces[bi], 0]
        low, high = max(x0.min(), x1.min()), min(x0.max(), x1.max())
        if low <= high:
            i, j = np.searchsorted(cuts, (low, high))
            best[i:j + 1] = 0
        if not best.any():
            return 0., []
    for source, host in ((a, b), (b, a)):
        for p in local_samples(source, host, limit):
            q, _, _, d = host.tree.find_nearest(p, limit)
            if q is not None:
                i = np.searchsorted(cuts, p[0] if source is a else q[0])
                best[i] = min(best[i], d)
                if stations == 1 and d <= GAP:
                    return float(d), []
    return (float(best.min()) if np.isfinite(best.min()) else None,
            np.flatnonzero(best > GAP).tolist())


def fringe(a, b):
    """Area of nearly coincident exterior faces. Steep crossings and buried roots are not fringe."""
    part, faces = fringe_faces(a, b)
    return float(part.area[faces].sum())


def fringe_faces(a, b):
    # Measure the smaller face set once. A near-parallel plane must cover the
    # triangle centre AND an interior inset on either side of it. This filters
    # edge touches and ordinary intersections at a non-grazing angle.
    if len(a.faces) > len(b.faces):
        a, b = b, a
    lo, hi = b.lo - PLANE, b.hi + PLANE
    ids = np.flatnonzero(np.all((a.centres >= lo) & (a.centres <= hi), axis=1))
    touching = []
    for i in ids:
        p, n = a.centres[i], a.normals[i]
        q, _, j, _ = b.tree.find_nearest(p, PLANE)
        if q is None or abs(n @ b.normals[j]) < .9995:
            continue
        start = p + n * (GAP * .5)
        hit, _, _, _ = a.tree.ray_cast(start, -n, GAP * .5 - PLANE)
        other, _, _, _ = b.tree.ray_cast(start, -n, GAP * .5 - PLANE)
        if hit is not None or other is not None:   # another surface covers this face
            continue
        samples = p + .4 * (a.xyz[a.faces[i]] - p)
        if all(b.tree.find_nearest(s, PLANE)[0] is not None for s in samples):
            touching.append(i)
    return a, touching


def nearest(a, b):
    """Finite diagnostic for a missed join, not used to turn misses into passes."""
    d = float('inf')
    for source, host in ((a, b), (b, a)):
        for p in local_samples(source, host, d):
            _, _, _, value = host.tree.find_nearest(p)
            d = min(d, value)
    return d


def skin_edges(part):
    directed = part.faces[:, [0, 1, 1, 2, 2, 0]].reshape(-1, 2)
    edges, inverse, count = np.unique(np.sort(directed, axis=1), axis=0, return_inverse=True, return_counts=True)
    winding = np.bincount(inverse, weights=np.where(directed[:, 0] < directed[:, 1], 1, -1))
    bad = edges[(count != 2) | (winding != 0)]
    length = np.linalg.norm(part.xyz[bad[:, 0]] - part.xyz[bad[:, 1]], axis=1).sum()
    # A completely inside-out hull has no flipped edge relative to its
    # neighbours. Signed volume catches that case on the outer island.
    a, b, c = (part.xyz[part.faces] - (part.lo + part.hi) / 2).transpose(1, 0, 2)
    volume = np.einsum('ij,ij->', a, np.cross(b, c)) / 6
    return len(bad), float(length), float(volume)


def fixed_rim(a, b):
    """Every cut edge has an exact mate on the rigid wall, and no faces cross it."""
    def edges(part):
        es = part.faces[:, [0, 1, 1, 2, 2, 0]].reshape(-1, 2)
        keys, idx, counts = np.unique(np.sort(es, axis=1), axis=0, return_inverse=True, return_counts=True)
        winding = np.bincount(idx, weights=np.where(es[:, 0] < es[:, 1], 1, -1))
        return keys, counts, winding

    es, count, winding = edges(a)
    rim = es[count == 1]
    verts, degree = np.unique(rim, return_counts=True)
    if len(rim) == 0 or np.any(degree != 2) or np.any(count > 2) or np.any(winding[count == 2]):
        return float('inf'), len(rim) + 1, 0
    tree = KDTree(len(b.xyz))
    for i, p in enumerate(b.xyz):
        tree.insert(p, i)
    tree.balance()
    match, gap = {}, 0.
    for i in verts:
        _, j, d = tree.find(a.xyz[i])
        gap = max(gap, d)
        match[i] = j
    es, _, _ = edges(b)
    hull_edges = set(map(tuple, es.tolist()))
    missing = sum(tuple(sorted((match[u], match[v]))) not in hull_edges for u, v in rim)
    # Valid shared edges necessarily overlap in the BVH. Exclude only pairs
    # incident to the same matched seam vertex, not a whole band by distance.
    crosses = sum(not any(match.get(u, -1) in b.faces[j] for u in a.faces[i])
                  for i, j in a.tree.overlap(b.tree))
    folds = sum(i < j and not set(a.faces[i]).intersection(a.faces[j]) for i, j in a.tree.overlap(a.tree))
    return gap, missing, crosses + folds


def audit(parts):
    hulls = [i for i, p in enumerate(parts) if p.meta['role'] == 'hull' and not p.meta.get('liner')]
    if not parts or not hulls:
        raise ValueError('no exterior hull')
    source = {}
    for i, p in enumerate(parts):
        if not p.meta.get('liner'):
            source.setdefault(p.meta['name'], []).append(i)
    primary = max(hulls, key=lambda i: parts[i].area.sum())
    # A recessed solidify wall can have more area on the inner liner than
    # the exterior. Pick the outward-wound island when it shares the source.
    if parts[primary].meta.get('closed'):
        outer = [i for i in source[parts[primary].meta['name']] if skin_edges(parts[i])[2] > 0.]
        if outer:
            primary = max(outer, key=lambda i: parts[i].area.sum())
    lo, hi = np.stack([p.lo for p in parts]), np.stack([p.hi for p in parts])
    pending = set(range(len(parts))) - {primary}
    joined = {primary}
    checks = []

    def row(i, j, gap, misses, area):
        return dict(part=parts[i].name, host=parts[j].name, gap=gap,
                    missing_stations=misses, fringe_area=area,
                    at=((parts[i].lo + parts[i].hi) * .5).tolist(),
                    failed=bool(misses or area > GAP ** 2))

    def join_row(i, j, gap, misses):
        a, b = parts[i], parts[j]
        if a.meta.get('fixed_rim') and b.meta['name'] in a.meta['hosts']:
            d, absent, crosses = fixed_rim(a, b)
            result = row(i, j, d, misses, 0.)
            return dict(result, kind='fixed_rim', missing_edges=absent, crossings=crosses,
                        failed=bool(misses or d > WELD or absent or crosses))
        return row(i, j, gap, misses, fringe(a, b))

    # Infer supports from intersecting/nearby geometry, not from effect anchors.
    # This is a rooted graph: two floating pieces in contact cannot pass.
    while pending:
        added = []
        for i in sorted(pending):
            a = parts[i]
            candidates = np.flatnonzero(np.all((lo <= a.hi + GAP) & (hi >= a.lo - GAP), axis=1))
            candidates = sorted(joined.intersection(candidates), key=lambda j: (
                parts[j].meta['group'] != a.meta['group'], -parts[j].area.sum(), j))
            for j in candidates:
                b = parts[j]
                gap, misses = contact(a, b)
                if not misses:
                    checks.append(join_row(i, j, gap, misses))
                    joined.add(i)
                    added.append(i)
                    break
        if not added:
            break
        pending.difference_update(added)
    for i in sorted(pending):
        a = parts[i]
        # Rank by AABB lower bound and stop once no remaining host can beat the
        # actual measured distance. Keep a named candidate for the repair list.
        best, host = float('inf'), primary
        for lower, j in sorted((bounds_gap(a, parts[j]), j) for j in joined):
            if lower >= best:
                break
            gap = nearest(a, parts[j])
            if gap < best:
                best, host = gap, j
        checks.append(row(i, host, best, [0], 0.))

    # Explicit fits cannot be satisfied by some other nearby geometry. A
    # bridge can require both pods, and a ribbon can specify its full run.
    for i, a in enumerate(parts):
        for name in a.meta['hosts']:
            hosts = source.get(name, [])
            # A closed shell can export a separate internal liner island.
            # Named fittings still have to touch the actual outer skin.
            if primary in hosts and parts[primary].meta.get('closed'):
                hosts = [primary]
            if len(hosts) != 1 or hosts[0] == i:
                raise ValueError(f'{a.name}: contact host {name!r} must name one other solid')
            j = hosts[0]
            b = parts[j]
            if not 1 <= a.meta['stations'] <= 128:
                raise ValueError(f'{a.name}: invalid contact station count')
            gap, misses = contact(a, b, stations=a.meta['stations'])
            checks.append(join_row(i, j, nearest(a, b) if gap is None else gap, misses))
    for i, a in enumerate(parts):
        if a.meta.get('closed'):
            count, length, volume = skin_edges(a)
            inside_out = i == primary and volume <= 0.
            check = row(i, i, 0., [], 0.)
            checks.append(dict(check, kind='closed_skin', bad_edges=count, edge_length=length, inside_out=inside_out,
                               failed=bool(count or inside_out)))
    return parts[primary].name, checks


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('glb', type=Path, nargs='+')
    parser.add_argument('--json', type=Path, help='write every measured join to this report')
    parser.add_argument('--flank-sweep', action='store_true', help='check all six flanks at rest, mid-travel and both limits')
    parser.add_argument('--weapon-sweep', action='store_true', help='check fitted flexing weapons against their fixed root lands')
    parser.add_argument('--baseline', type=Path, help='report unchanged failing joins separately against the stock GLB')
    args = parser.parse_args(sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else None)
    if args.baseline and len(args.glb) != 1:
        parser.error('--baseline compares one export with one stock GLB')
    results = []
    for path in args.glb:
        try:
            parts, length, scale = read_parts_fit(path)
            primary, rows = audit(parts)
            if args.weapon_sweep:
                rows.extend(weapon_sweep(path, parts))
            if args.flank_sweep:
                rest = {p.name: p for p in parts if p.meta.get('fixed_rim')}
                if len(rest) != 6:
                    raise ValueError('expected six flexing sacs')
                host = next(p for p in parts if p.name == primary)
                for yaw in (-1., -.5, .5, 1.):
                    posed, _, _ = read_parts_fit(path, yaw)
                    for p in (p for p in posed if p.name in rest):
                        d, missing, crosses = fixed_rim(p, host)
                        movement = max(rest[p.name].tree.find_nearest(v)[3] for v in p.xyz)
                        rows.append(dict(part=p.name, host=host.name, kind='fixed_rim', pose=yaw, gap=d,
                                         missing_stations=[], fringe_area=0., missing_edges=missing, crossings=crosses,
                                         movement=movement, failed=bool(d > WELD or missing or crosses or movement < GAP)))
            if args.baseline:
                unchanged_joins(rows, parts, scale, args.baseline)
            inherited = sum(bool(r.get('unchanged_stock')) for r in rows)
            bad = sorted((r for r in rows if r['failed'] and not r.get('unchanged_stock')), key=lambda r: (
                len(r['missing_stations']), r['gap'], r['fringe_area']), reverse=True)
            results.append(dict(file=str(path), length=length, primary=primary, parts=len(parts),
                                failed=len(bad), unchanged_stock=inherited, joins=rows))
            print(f'{"FAIL" if bad else "PASS"} contact check: {path.stem}: {len(parts)} exterior pieces, '
                  f'{len(rows)} joins, {len(bad)} failed at {length:g} board units', flush=True)
            if inherited:
                print(f'  {inherited} failing joins have the same local contact as stock', flush=True)
            for r in bad[:10]:
                if r.get('kind') == 'fixed_rim':
                    print(f'  {r["part"]} pose {r.get("pose", 0.):g}: rim gap {r["gap"]:.6f}, '
                          f'{r["missing_edges"]} missing edges, {r["crossings"]} crossings', flush=True)
                    continue
                if r.get('kind') == 'closed_skin':
                    print(f'  {r["part"]}: {r["bad_edges"]} open or badly wound edges, '
                          f'{r["edge_length"]:.5f} board units, inside out: {r["inside_out"]}', flush=True)
                else:
                    print(f'  {r["part"]} -> {r["host"]} pose {r.get("pose", 0.):g}: gap {r["gap"]:.5f}, '
                          f'missed stations {r["missing_stations"]}, fringe area {r["fringe_area"]:.6f}', flush=True)
        except (OSError, TypeError, KeyError, ValueError) as exc:
            print(f'FAIL contact check: {path}: {exc}', flush=True)
            results.append(dict(file=str(path), failed=1, error=str(exc)))
    if args.json:
        args.json.write_text(json.dumps(dict(gap_tolerance=GAP, plane_tolerance=PLANE, ships=results),
                                       indent=2) + '\n', encoding='utf8')
    return int(any(row['failed'] for row in results))


if __name__ == '__main__':
    sys.exit(main())
