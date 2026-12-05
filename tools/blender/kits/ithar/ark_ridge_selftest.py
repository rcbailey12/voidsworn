"""Check the Ark's exported dorsal pearl faces using the stage 7 contact tags.

Run under Blender, with a private contact-tagged GLB after --.
The side tails and intentional mount welds below the ridge are not tested here.
"""
from itertools import combinations
from math import hypot
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[3] / 'recipe'))
from contact_check import PLANE, bounds_gap, fringe_faces, read_parts_fit


def check(path):
    parts, length, _ = read_parts_fit(path)
    ridge = length * .05
    ribbons = [p for p in parts if p.hi[1] > ridge and p.name.startswith(('long_ribbon_', 'leaf_ribbon_'))
               and '_silver_' not in p.name]
    if len(ribbons) < 5:
        raise ValueError(f'only {len(ribbons)} tagged dorsal ribbons')
    # Check both the crown and its visible shoulders. The lower side tails
    # and their fitted breach frames remain outside this band.
    def dorsal(p):
        return p[1] > ridge and p[1] > .66 * hypot(p[1], p[2])

    bad = []
    side_crossings = 0
    for a, b in combinations(ribbons, 2):
        if bounds_gap(a, b) > PLANE:
            continue
        pairs = [(a.centres[i], b.centres[j]) for i, j in a.tree.overlap(b.tree)
                 if min(a.centres[i, 1], b.centres[j, 1]) > ridge]
        intersections = sum(dorsal((pa + pb) * .5) for pa, pb in pairs)
        side_crossings += len(pairs) - intersections
        part, faces = fringe_faces(a, b)
        shared_area = sum(part.area[i] for i in faces if part.centres[i, 1] > ridge)
        if intersections or shared_area > 0.:
            bad.append((a.name, b.name, intersections, shared_area))
    for a, b, crossings, shared_area in bad:
        print(f'  {a} / {b}: {crossings} crossing pairs, {shared_area:.6f} near-coplanar area')
    if bad:
        raise ValueError(f'{len(bad)} pairs of ribbons with dorsal crossings or near-coplanar laps')
    if side_crossings:
        raise ValueError(f'{side_crossings} crossing triangle pairs on the visible side shoulders')
    print(f'PASS {path.stem}: {len(ribbons)} ribbons, zero dorsal crossings or near-coplanar laps, '
          f'{side_crossings} non-coplanar triangle crossings on the side shoulders')


if __name__ == '__main__':
    try:
        check(Path(sys.argv[sys.argv.index('--') + 1]))
    except (OSError, ValueError, IndexError) as exc:
        sys.exit(f'FAIL {exc}')
