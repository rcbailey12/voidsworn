"""Measure the fixed preview and pick a camera site for each #2894 join."""

import hashlib
import json
from pathlib import Path
import re
import sys

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[4] / 'tools' / 'recipe'))
from contact_check import GAP, PLANE, audit, read_parts_fit


def seam_point(part, host, kind):
    """Use the actual seam, not the centre of a part (inside the ship for long ribs)."""
    pairs = part.tree.overlap(host.tree)
    if pairs:
        ids = np.unique(np.asarray(pairs)[:, 0])
        points = part.centres[ids]
    else:
        points = []
        for p in part.xyz:
            q, _, _, _ = host.tree.find_nearest(p, GAP)
            if q is not None:
                points.append(p)
        if not points:
            raise ValueError(f'{part.name} has no seam with {host.name}')
        points = np.asarray(points)
    mid = (part.lo + part.hi) * .5
    if kind == 'sac':
        # The reported dark pocket is at the upper lip of each socket.
        score = points[:, 1] - .5 * abs(points[:, 0] - mid[0])
    elif kind == 'crossbar':
        # Face into the cleft so the exposed end isn't hidden by its own pod.
        score = points[:, 1] - .5 * abs(points[:, 2] - mid[2])
    else:
        score = -abs(points[:, 0] - mid[0]) + .15 * points[:, 1]
    q, normal, _, _ = host.tree.find_nearest(points[int(score.argmax())])
    return np.array(q[:]), np.array(normal[:])


def grown_sacs(parts, skin):
    """Issue 3018: since PR 2901 the sacs are grown into the skin and export
    as six moving flank skins, with no mount_flesh parts. Name them like the
    old sockets: S1 is the foremost sac, p and s by side of the centreline."""
    sacs = [p for p in parts if re.fullmatch(r'flank_sac_skin_\d+', p.meta['name'])]
    if not sacs:
        return {}
    if len(sacs) != 6:
        raise ValueError(f'expected six grown flank sacs, found {len(sacs)}')
    middle = (skin.lo[2] + skin.hi[2]) * .5
    named = {}
    # glTF z is minus Blender y, and the kit puts port at +y.
    for suffix, sign in (('p', -1.), ('s', 1.)):
        side = [p for p in sacs if sign * ((p.lo[2] + p.hi[2]) * .5 - middle) > 0]
        if len(side) != 3:
            raise ValueError(f'expected three grown sacs on side {suffix}, found {len(side)}')
        for i, part in enumerate(sorted(side, key=lambda p: -(p.lo[0] + p.hi[0])), 1):
            named[f'S{i}{suffix}'] = part
    return named


def targets(code, parts, primary, joins, scale):
    by_name = {part.name: part for part in parts}
    # Explicit hosts are listed last. For ribs and crossbars use those rows,
    # not any incidental contact found while rooting the connectivity graph.
    by_pair = {(row['part'], row['host']): row for row in joins}
    by_part = {}
    for row in joins:
        by_part.setdefault(row['part'], row)
    result = []

    def add(key, title, point, direction, row):
        direction = direction / np.linalg.norm(direction)
        if not np.isfinite(point).all() or not np.isfinite(direction).all():
            raise ValueError(f'{key}: invalid camera site')
        result.append(dict(id=key, label=title, at=(point / scale).tolist(), eye=direction.tolist(),
                           measured_join=row))

    if code == 'B21_11':
        skin = by_name[primary]
        grown = grown_sacs(parts, skin)
        for suffix, side in (('p', 'port'), ('s', 'starboard')):
            for i in range(1, 4):
                key = f'S{i}{suffix}'
                part = max((p for p in parts if p.meta['name'] == f'{key}_mount_flesh'),
                           key=lambda p: p.area.sum(), default=None)
                if part is None and grown:
                    part = grown[key]
                if part is None:
                    raise ValueError(f'{key}: socket missing from contact report')
                point, _ = seam_point(part, skin, 'sac')
                side_z = np.sign(point[2] - (skin.lo[2] + skin.hi[2]) * .5)
                add(key, f'{side} flank sac {i} / upper socket', point, np.array([.11, .50, side_z]), by_part[part.name])
                if i == 2:
                    # Same flank and longitudinal station, on the shell just
                    # above the socket. The ribs are carved in the body mesh.
                    aim = point + np.array([0, .85, -.3 * side_z])
                    q, _, _, _ = skin.tree.find_nearest(aim)
                    add(f'shell_{side}', f'{side} shell ribs / shadow bands', np.array(q[:]),
                        np.array([.20, .78, side_z]), by_part[part.name])
    elif code == 'I15_11':
        for side in ('port', 'stbd'):
            host = next(p for p in parts if p.name == f'ithar_GP1_{side}_pane_hull')
            for rib in range(12):
                part = by_name[f'{side}_ribbon_{rib}']
                point, normal = seam_point(part, host, 'rib')
                # Ribs spiral underneath too. Approach from the local outer
                # face, with a little longitudinal slant to show the root.
                normal[0] += .18
                add(part.name, f'{side} pearl rib {rib} / glass root', point, normal, by_pair[part.name, host.name])
            for end in ('aft', 'fwd'):
                part = by_name[f'ithar_GP1_bridge_{end}']
                point, _ = seam_point(part, host, 'crossbar')
                inside = np.sign((part.lo[2] + part.hi[2]) - (host.lo[2] + host.hi[2]))
                add(f'bridge_{end}_{side}', f'{end} crossbar / {side} end', point, np.array([.24, 1, .55 * inside]),
                    by_pair[part.name, host.name])
    else:
        raise ValueError(f'no join roster for {code}')
    return result


def chorus_pair(reference, parts, primary, joins, scale):
    """Use the same run 4 cameras now that the sacs belong to the skin."""
    before, _, before_scale = read_parts_fit(reference)
    before_primary, before_joins = audit(before)
    if any(row['failed'] for row in before_joins):
        raise ValueError('run 4 contact reference failed')
    sites = targets('B21_11', before, before_primary, before_joins, before_scale)
    sealed, = [row for row in joins if row['part'] == primary and row.get('kind') == 'closed_skin']
    for site in sites:
        site['before_join'] = site['measured_join']
        site['measured_join'] = sealed
    skin = next(part for part in parts if part.name == primary)
    for key, title, x, eye in (
            ('bow', 'bow and recessed weapon glands', skin.hi[0], [1., .26, -.27]),
            ('stern', 'closed stern and vent roots', skin.lo[0], [-1., .34, .35]),
            ('mane', 'mane and dorsal blade roots', skin.lo[0] + .29 * (skin.hi[0] - skin.lo[0]), [-.19, 1., .72])):
        point = (skin.lo + skin.hi) * .5
        point[0] = x
        if key == 'mane':
            point[1] = skin.hi[1] * .7
        direction = np.asarray(eye)
        sites.append(dict(id=key, label=title, at=(point / scale).tolist(),
                          eye=(direction / np.linalg.norm(direction)).tolist(), measured_join=sealed))
    return sites


def main(glb, dest, reference=None):
    parts, length, scale = read_parts_fit(str(glb))
    primary, joins = audit(parts)
    failed = sum(row['failed'] for row in joins)
    with glb.open('rb') as file:
        source_hash = hashlib.file_digest(file, 'sha256').hexdigest()
    report = dict(file=str(glb), sha256=source_hash, length=length, primary=primary, parts=len(parts),
                  gap_tolerance=GAP, plane_tolerance=PLANE, failed=failed, joins=joins)
    if not failed:
        report['targets'] = (targets(glb.stem, parts, primary, joins, scale) if reference is None
                             else chorus_pair(reference, parts, primary, joins, scale))
    dest.write_text(json.dumps(report, indent=2) + '\n', encoding='utf-8')
    print(f'{"FAIL" if failed else "PASS"} contact check: {glb.stem}, {len(joins)} joins, {failed} failed', flush=True)
    return failed


if __name__ == '__main__':
    start = sys.argv.index('--') + 1
    if main(*map(Path, sys.argv[start:])):
        raise ValueError('fixed preview contact check failed')
