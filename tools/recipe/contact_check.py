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


def components(name, meta, xyz, faces):
    """Recover connected islands lost to UV/material splits, never weld across source objects."""
    _, first, inverse = np.unique(np.rint(xyz / WELD).astype(np.int64), axis=0,
                                  return_index=True, return_inverse=True)
    xyz, faces = xyz[first], inverse[faces]
    parent = list(range(len(xyz)))

    def root(i):
        while parent[i] != i:
            parent[i] = parent[parent[i]]
            i = parent[i]
        return i

    for a, b, c in faces.tolist():
        parent[root(b)] = parent[root(c)] = root(a)
    by_root = {}
    for face in faces.tolist():
        by_root.setdefault(root(face[0]), []).append(face)
    for i, rows in enumerate(by_root.values(), 1):
        ids, local = np.unique(rows, return_inverse=True)
        p = Part(name if len(by_root) == 1 else f'{name}#{i}', meta, xyz[ids], local.reshape(-1, 3))
        if len(p.faces):
            yield p


def read_parts(path):
    parts, length, _ = read_parts_fit(path)
    return parts, length


def read_parts_fit(path):
    """Also return board units per GLB unit, for mapping proof points back to the mesh."""
    doc, blob = read_glb(path)
    meta = doc['asset'].get('extras', {}).get('contact_parts', {})
    rows = meta.get('parts', [])
    if meta.get('version') != 1 or not rows:
        raise ValueError('missing contact part map (re-export with contact=1)')
    if len({row['name'] for row in rows}) != len(rows):
        raise ValueError('duplicate source part names')
    world, _ = world_matrices(doc)
    lengths = [n.get('extras', {}).get('length_world') for n in doc['nodes']
               if n.get('extras', {}).get('length_world')]
    if len(lengths) != 1 or not np.isfinite(lengths[0]) or lengths[0] <= 0:
        raise ValueError('invalid export length_world')
    length = board_length(lengths[0])
    xmin, xmax = float('inf'), -float('inf')
    chunks = [[] for _ in rows]
    for idx, node in enumerate(doc['nodes']):
        if 'mesh' not in node or node.get('extras', {}).get('kind') == 'joint_face':
            continue
        mat = world[idx]
        for p in doc['meshes'][node['mesh']]['primitives']:
            if p.get('mode', 4) != 4 or '_CONTACT_PART' not in p['attributes']:
                raise ValueError(f'{node["name"]}: mesh has no tagged triangles')
            def attr(k):
                return accessor(doc, blob, p['attributes'][k])
            verts = attr('POSITION') @ mat[:3, :3].T + mat[:3, 3]
            ids = attr('_CONTACT_PART').ravel()
            faces = accessor(doc, blob, p['indices']).reshape(-1, 3)
            tags = ids[faces]
            if (not np.isfinite(verts).all() or not np.equal(tags, tags[:, :1]).all()
                    or not np.equal(tags, np.rint(tags)).all() or tags.min() < 1 or tags.max() > len(rows)):
                raise ValueError(f'{node["name"]}: invalid contact geometry or mixed part IDs')
            for id_ in np.unique(tags[:, 0]).astype(int):
                selected = faces[tags[:, 0] == id_]
                used, local = np.unique(selected, return_inverse=True)
                chunks[id_ - 1].append((verts[used], local.reshape(-1, 3)))
                xmin, xmax = min(xmin, verts[used, 0].min()), max(xmax, verts[used, 0].max())
    if not np.isfinite(xmax - xmin) or xmax <= xmin:
        raise ValueError('no measurable mesh length')
    scale = length / (xmax - xmin)   # ShipView._fit, not just length_world times raw vertices
    parts = []
    for row, blocks in zip(rows, chunks):
        if not blocks:
            raise ValueError(f'{row["name"]}: part vanished from export')
        if row['role'] == 'interior':
            continue
        offsets = np.cumsum([0] + [len(verts) for verts, _ in blocks[:-1]])
        xyz = np.vstack([verts for verts, _ in blocks]) * scale
        tris = np.vstack([tris + shift for shift, (_, tris) in zip(offsets, blocks)])
        islands = list(components(row['name'], row, xyz, tris))
        if not islands:
            raise ValueError(f'{row["name"]}: only degenerate triangles')
        parts.extend(islands)
    return parts, length, scale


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
    # Measure the smaller face set once. A near-parallel plane must cover the
    # triangle centre AND an interior inset on either side of it. This filters
    # edge touches and ordinary intersections at a non-grazing angle.
    if len(a.faces) > len(b.faces):
        a, b = b, a
    lo, hi = b.lo - PLANE, b.hi + PLANE
    ids = np.flatnonzero(np.all((a.centres >= lo) & (a.centres <= hi), axis=1))
    area = 0.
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
            area += a.area[i]
    return area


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


def audit(parts):
    if not parts or not any(p.meta['role'] == 'hull' for p in parts):
        raise ValueError('no exterior hull')
    source = {}
    for i, p in enumerate(parts):
        source.setdefault(p.meta['name'], []).append(i)
    primary = max((i for i, p in enumerate(parts) if p.meta['role'] == 'hull'),
                  key=lambda i: parts[i].area.sum())
    lo, hi = np.stack([p.lo for p in parts]), np.stack([p.hi for p in parts])
    pending = set(range(len(parts))) - {primary}
    joined = {primary}
    checks = []

    def row(i, j, gap, misses, area):
        return dict(part=parts[i].name, host=parts[j].name, gap=gap,
                    missing_stations=misses, fringe_area=area,
                    at=((parts[i].lo + parts[i].hi) * .5).tolist(),
                    failed=bool(misses or area > GAP ** 2))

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
                    checks.append(row(i, j, gap, misses, fringe(a, b)))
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
            checks.append(row(i, j, nearest(a, b) if gap is None else gap, misses, fringe(a, b)))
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
    args = parser.parse_args(sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else None)
    results = []
    for path in args.glb:
        try:
            parts, length = read_parts(path)
            primary, rows = audit(parts)
            bad = sorted((r for r in rows if r['failed']), key=lambda r: (
                len(r['missing_stations']), r['gap'], r['fringe_area']), reverse=True)
            results.append(dict(file=str(path), length=length, primary=primary, parts=len(parts),
                                failed=len(bad), joins=rows))
            print(f'{"FAIL" if bad else "PASS"} contact check: {path.stem}: {len(parts)} exterior pieces, '
                  f'{len(rows)} joins, {len(bad)} failed at {length:g} board units', flush=True)
            for r in bad[:10]:
                if r.get('kind') == 'closed_skin':
                    print(f'  {r["part"]}: {r["bad_edges"]} open or badly wound edges, '
                          f'{r["edge_length"]:.5f} board units, inside out: {r["inside_out"]}', flush=True)
                else:
                    print(f'  {r["part"]} -> {r["host"]}: gap {r["gap"]:.5f}, '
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
