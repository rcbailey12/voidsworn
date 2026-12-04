# Where a ship's triangles go (issue 2411, Wave 2 of contrib/opus/plans/ship_exteriors_plan.md, issue 1684). The escort glbs
# and the Glasswright cruiser are heavy (I15_11 36.7 MB, I16_11 20.4 MB) and nobody could say which parts carry the weight or
# whether the camera ever sees it. This reads a built blend (stage 4 or later) and sorts every triangle of every mesh by part
# kind and by what the battle camera can see:
#   insides     objects tagged inside (the Interior Kit V2 rooms RULEBOOK 5.4 requires); counted, never called waste
#   visible     hit by a ray from at least one battle view (below)
#   buried      outside skin no battle view reaches that has another surface within BURY of the ship's length straight in
#               front of it: a plate's underside on the hull, a part's glued-in base, a weld bead's end cap inside the next one.
#               The only label read as waste: nothing ever shows it, intact or broken.
#   wall        outside skin no view reaches that faces into the ship (the inner face of a thick hull or pane, which shows on a
#               broken piece: RULEBOOK 5.4 real thickness and liner); kept
#   belly       outside skin no view reaches that faces open space (the underside: the camera never looks from below, but a
#               worked belly is the rule, 4.1, and wrecks turn over); kept
#   tiny        outside skin no ray hit that is smaller than one ray cell: too small to judge by ray, read as over-divided
# plus two waste signs among the outside skin: duplicate faces (two objects with a face in the same place, facing the same way)
# and slivers (visible faces smaller than a quarter of a camera 26 pixel: bevels and revolves cut finer than the close-up shows).
# A separate perspective sample at camera 170 uses a 45 degree vertical lens at 1080p and the built hull's game length.
# Both surveys sample 12, 34, 60 and 87 degrees above the board all the way round the ship. The finer orthographic survey
# stays at CELL_PER_LEN cells along the ship for the waste hints and the shared diet guard. Neither survey proves invisibility.
# Read the numbers as "where the weight goes and how much of it the player can ever see", never as a cut list on their own:
# a buried face next to a break line can still show at a tear, so cuts are judged by a person against the camera 170 and 26
# pictures.
# usage: blender -b JOB/CELL.blend -P tools/recipe/tri_report.py -- OUT_DIR [quick=1] [cam170_only=1] [length=GAME_LENGTH]
#   writes OUT_DIR/tri_report.json and OUT_DIR/tri_report.md and prints one line "TRI_REPORT <cell> total=.. visible=..".
#   quick=1 casts a quarter of the rays (for a fast look; the unseen counts then over-read).
# The pure parts (kind_of, classify, duplicates, slivers, summarise) run without Blender: tools/recipe/test/tri_report_selftest.py.
import json
import math
import os
import re
import sys

import numpy as np

ELEVATIONS = (12.0, 34.0, 60.0, 87.0)       # degrees above the board, the camera rig's tilt range (b 1.36 to 0.05 rad)
AZIMUTHS = {12.0: 12, 34.0: 12, 60.0: 8, 87.0: 1}  # views round the ship at each tilt
BURY = 0.01                                 # buried: another surface within this share of the ship's length in front of the face
CELL_PER_LEN = 1000                         # ray cells along the ship's length (camera 26 shows a Destroyer about 500 px long)
PX170_PER_LEN = 180                         # camera 170 pixels along a Destroyer's length at 1080p
SLIVER_FRAC = 0.25                          # a visible face under this share of one camera 26 pixel is a sliver
DUP_Q = 0.0005                              # duplicate faces: centroids within this share of the length...
DUP_DOT = 0.98                              # ...facing the same way (or exactly opposite)...
DUP_AREA = 0.2                              # ...with areas within 20 percent of each other
SIDE_WORDS = {'port', 'stbd', 'starboard', 'left', 'right', 'l', 'r', 'p', 's', 'hull', 'mesh', 'obj'}
MATERIAL_WORDS = {'iron', 'steel', 'soot', 'soot2', 'rust', 'pale', 'dark', 'brass', 'glass', 'dish', 'frame', 'crew', 'machinery',
                  'core', 'hold', 'magazine', 'warhead', 'red', 'yellow', 'bone', 'flesh', 'glow', 'emit', 'pearl', 'violet',
                  'amber', 'green', 'white', 'black', 'grey', 'gray', 'gold', 'copper', 'tissue', 'chitin', 'sinew', 'liner'}


def kind_of(name, props, cell=''):
    """the part kind of one object: the kit's own part_kind tag when it has one (guns, engines, dishes, launchers), the room
    an inside object dresses (Interior Kit V2 'dress_of'), else the hull piece word left in its name once the ship and cell
    prefix, sides, materials and numbers are taken out ('A19_lowband_plates_iron' -> 'hull:plates')."""
    pk = props.get('part_kind')
    if pk:
        return f'part:{pk}'
    inside = str(props.get('inside', '')).lower() in ('1', 'true') or props.get('role') == 'interior'
    if inside:
        d = str(props.get('dress_of') or '')
        if d:
            return 'inside:' + re.sub(r'^in_', '', d)
        toks = [t for t in re.split(r'[_\W]+', name.lower()) if t and not t.isdigit()]
        toks = [t for t in toks if t not in ('in', 'v2') and t not in MATERIAL_WORDS and t != cell.lower()]
        return 'inside:' + (toks[0] if toks else 'other')
    role = str(props.get('role') or '')
    toks = [t for t in re.split(r'[_\W]+', name.lower()) if t]
    drop = {cell.lower()} | SIDE_WORDS | MATERIAL_WORDS
    toks = [t for t in toks if t not in drop and not re.fullmatch(r'\d+|[a-z]\d+[a-z]?\d*|[a-z]+\d+[a-z]+\d*', t)]
    toks = [t for t in toks if t not in ('corsair', 'ithar', 'chorus', 'hegemony', 'voidsworn', 'deathless', 'eclipse')]
    word = toks[-1] if toks else (role or 'other')
    return ('hull:' if role in ('hull', '') else f'{role}:') + word


LABELS = ('visible', 'buried', 'wall', 'belly', 'tiny', 'inside')


def classify(inside, hits, area_px, front=None, length=1.0):
    """one label per triangle: inside (bool), hits (ray hits from every view), area_px (its largest projected area over the
    views, in ray cells), front (distance to the first surface straight out along its normal, inf when it reaches open space;
    None: every unseen face is read as buried) and the ship's length. Returns an array of LABELS."""
    inside = np.asarray(inside, bool); hits = np.asarray(hits); area_px = np.asarray(area_px, float)
    front = np.zeros(inside.shape) if front is None else np.asarray(front, float)
    lab = np.full(inside.shape, 'buried', dtype=object)
    lab[front > BURY * length] = 'wall'
    lab[~np.isfinite(front)] = 'belly'
    lab[(hits == 0) & (area_px < 1.0)] = 'tiny'
    lab[hits > 0] = 'visible'
    lab[inside] = 'inside'
    return lab


def duplicates(cent, nrm, area, obj, length):
    """mask of faces that sit on another object's face: same place (centroids in one DUP_Q * length cell), facing the same way
    or exactly opposite, area within DUP_AREA. The first face of each pair is kept; only the later ones are marked."""
    cent = np.asarray(cent, float); nrm = np.asarray(nrm, float); area = np.asarray(area, float); obj = np.asarray(obj)
    n = len(cent); out = np.zeros(n, bool)
    if n < 2:
        return out
    q = np.floor(cent / max(1e-9, DUP_Q * length)).astype(np.int64)
    order = np.lexsort((q[:, 2], q[:, 1], q[:, 0]))
    qs = q[order]
    same = np.all(qs[1:] == qs[:-1], axis=1)
    for k in np.nonzero(same)[0]:
        a, b = order[k], order[k + 1]
        if obj[a] == obj[b]:
            continue
        if abs(float(np.dot(nrm[a], nrm[b]))) < DUP_DOT:
            continue
        if abs(area[a] - area[b]) > DUP_AREA * max(area[a], area[b], 1e-12):
            continue
        out[max(a, b)] = True
    return out


def slivers(labels, area_world, length):
    """visible faces smaller than SLIVER_FRAC of one camera 26 pixel (the ray cell)."""
    cell = length / CELL_PER_LEN
    return (np.asarray(labels) == 'visible') & (np.asarray(area_world, float) < SLIVER_FRAC * cell * cell)


def summarise(cell, kinds, labels, dup, sliv, objects, hit_cells):
    """per kind counts, sorted by triangle count; hit_cells is each triangle's ray hit count (for the pixels per kind)."""
    kinds = np.asarray(kinds, dtype=object); labels = np.asarray(labels, dtype=object); dup = np.asarray(dup, bool)
    sliv = np.asarray(sliv, bool); hit_cells = np.asarray(hit_cells)
    rows = {}
    for k in sorted(set(kinds.tolist())):
        m = kinds == k
        r = dict(tris=int(m.sum()))
        for lab in LABELS:
            r[lab] = int((m & (labels == lab)).sum())
        r['duplicate'] = int((m & dup).sum()); r['sliver'] = int((m & sliv).sum())
        # one camera 170 pixel is (CELL_PER_LEN / PX170_PER_LEN) ** 2 ray cells; hits are summed over every view, so divide by views
        r['px170'] = round(float(hit_cells[m].sum()) / VIEWS / (CELL_PER_LEN / PX170_PER_LEN) ** 2, 1)
        r['tris_per_px170'] = round(r['visible'] / r['px170'], 1) if r['px170'] > 0 else None
        r['waste'] = r['buried'] + r['duplicate'] + r['sliver']
        rows[k] = r
    total = dict(tris=int(len(kinds)))
    for lab in LABELS:
        total[lab] = int((labels == lab).sum())
    total['duplicate'] = int(dup.sum()); total['sliver'] = int(sliv.sum())
    top = sorted(objects, key=lambda o: -o['tris'])[:25]
    return dict(cell=cell, total=total, kinds=dict(sorted(rows.items(), key=lambda kv: -kv[1]['tris'])), top_objects=top)


VIEWS = sum(AZIMUTHS.values())


def markdown(rep):
    t = rep['total']
    lines = [f"## {rep['cell']}: {t['tris']:,} triangles", '',
             f"fine survey visible {t['visible']:,}; never hit: buried {t['buried']:,} (cut candidate), wall {t['wall']:,} and belly {t['belly']:,} (kept), "
             f"tiny {t['tiny']:,}; insides {t['inside']:,} (RULEBOOK 5.4, kept); duplicate faces {t['duplicate']:,}, slivers {t['sliver']:,}.", '',
             '| part kind | tris | visible | buried | wall | belly | tiny | insides | duplicate | sliver | est. camera 170 px | est. tris per px |',
             '|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|']
    for k, r in rep['kinds'].items():
        lines.append(f"| {k} | {r['tris']:,} | {r['visible']:,} | {r['buried']:,} | {r['wall']:,} | {r['belly']:,} | {r['tiny']:,} | {r['inside']:,} | {r['duplicate']:,} | "
                     f"{r['sliver']:,} | {r['px170']:,} | {r['tris_per_px170'] if r['tris_per_px170'] is not None else '-'} |")
    lines += ['', 'Heaviest objects:', '', '| object | kind | tris | buried | sliver |', '|---|---|---:|---:|---:|']
    for o in rep['top_objects'][:15]:
        lines.append(f"| {o['name']} | {o['kind']} | {o['tris']:,} | {o['buried']:,} | {o['sliver']:,} |")
    return '\n'.join(lines) + '\n'


def _view_basis(el, az):
    el, az = math.radians(el), math.radians(az)
    d = np.array([math.cos(el) * math.cos(az), math.cos(el) * math.sin(az), math.sin(el)])     # toward the camera
    f = -d; r = np.cross(f, (0, 0, 1.0)); r /= np.linalg.norm(r); u = np.cross(r, f)
    return f, r, u


def views():
    for el in ELEVATIONS:
        n = AZIMUTHS[el]
        for k in range(n):
            yield el, 360.0 * k / n


def cast_camera170(V, T, length_world, cast):
    """Count first hits at pixel centres in a 1080p camera 170 orbit centred on the hull."""
    lo, hi = V.min(0), V.max(0)
    centre = (lo + hi) / 2
    distance = 170.0 * (hi - lo)[0] / length_world
    pixel = 2 * math.tan(math.radians(45 / 2)) / 1080
    P = V - centre
    hits = np.zeros(len(T), np.int64)
    for el, az in views():
        f, r, u = _view_basis(el, az)
        eye = centre - f * distance
        z = distance + P @ f
        if z.min() <= 0:
            raise ValueError('camera 170 is inside the model bounds')
        x, y = (P @ r) / (z * pixel), (P @ u) / (z * pixel)
        ids = []
        for j in range(math.floor(y.min()), math.ceil(y.max())):
            for k in range(math.floor(x.min()), math.ceil(x.max())):
                direction = f + pixel * ((k + .5) * r + (j + .5) * u)
                i = cast(eye, direction)
                if i is not None:
                    ids.append(i)
        if ids:
            hits += np.bincount(ids, minlength=len(T))
    return hits


def camera170_report(kinds, inside, hits):
    kinds, inside, seen = np.asarray(kinds), np.asarray(inside, bool), np.asarray(hits) > 0

    def count(mask):
        visible = int((mask & seen).sum())
        total = int(mask.sum())
        return dict(tris=total, visible=visible, unseen=total - visible, inside=int((mask & inside).sum()))

    rows = {kind: count(kinds == kind) for kind in sorted(set(kinds))}
    return dict(total=count(np.ones(len(kinds), bool)),
                kinds=dict(sorted(rows.items(), key=lambda kv: -kv[1]['tris'])))


def camera170_markdown(cell, rep):
    lines = [f'## {cell} at camera 170', '',
             '1080p, 45 degree lens, 33 sampled orbit poses. Unseen means no pixel centre hit, not safe to remove.', '',
             '| part kind | triangles | visible | unseen | protected interior triangles |',
             '|---|---:|---:|---:|---:|']
    for k, r in [('Total', rep['total']), *rep['kinds'].items()]:
        lines.append(f"| {k} | {r['tris']:,} | {r['visible']:,} | {r['unseen']:,} | {r['inside']:,} |")
    return '\n'.join(lines) + '\n'


def cast_all(V, T, length, cast, quick=False):
    """ray hits per triangle over every battle view, plus each triangle's largest projected area in ray cells. V (n,3) world
    vertices, T (m,3) triangle vertex indices, cast(origin, direction) -> triangle index or None."""
    cell = length / CELL_PER_LEN * (2.0 if quick else 1.0)
    hits = np.zeros(len(T), np.int64); best = np.zeros(len(T))
    A = V[T[:, 0]]; B = V[T[:, 1]]; C = V[T[:, 2]]; N = np.cross(B - A, C - A)
    lo = V.min(0); hi = V.max(0); ctr = (lo + hi) / 2; rad = float(np.linalg.norm(hi - lo)) / 2 + cell
    for el, az in views():
        f, r, u = _view_basis(el, az)
        best = np.maximum(best, np.abs(N @ f) / 2 / (cell * cell))
        P = V - ctr; pr = P @ r; pu = P @ u
        # a third of a cell off the grid, so no ray runs exactly down an edge shared by two faces (a tie hits the far one)
        xs = np.arange(pr.min() - cell * .63, pr.max() + cell, cell); ys = np.arange(pu.min() - cell * .71, pu.max() + cell, cell)
        start = ctr - f * rad * 2
        idx = []
        for y in ys:
            for x in xs:
                o = start + r * x + u * y
                i = cast(o, f)
                if i is not None:
                    idx.append(i)
        if idx:
            hits += np.bincount(np.asarray(idx), minlength=len(T))
    return hits, best


def _blender_main(argv, *, cell=None):
    import bpy
    from mathutils import Vector
    from mathutils.bvhtree import BVHTree
    out = argv[0]; quick = 'quick=1' in argv[1:]
    cam_only = 'cam170_only=1' in argv[1:]
    length_arg = next((a.split('=', 1)[1] for a in argv[1:] if a.startswith('length=')), None)
    os.makedirs(out, exist_ok=True)
    cell = cell or os.path.splitext(os.path.basename(bpy.data.filepath))[0]
    dg = bpy.context.evaluated_depsgraph_get()
    Vs, Ts, owner, kinds, inside, objects = [], [], [], [], [], []
    base = 0
    for o in bpy.context.scene.objects:
        if o.type != 'MESH' or o.hide_render:
            continue
        e = o.evaluated_get(dg); m = e.to_mesh(); m.calc_loop_triangles()
        if not m.loop_triangles:
            e.to_mesh_clear(); continue
        M = o.matrix_world
        v = np.array([tuple(M @ x.co) for x in m.vertices], float)
        t = np.array([tuple(lt.vertices) for lt in m.loop_triangles], np.int64)
        e.to_mesh_clear()
        props = {k: o[k] for k in o.keys() if isinstance(o[k], (str, int, float, bool))}
        if any(c.name.endswith('_inside') for c in o.users_collection):
            props['inside'] = True
        k = kind_of(o.name, props, cell)
        ins = str(props.get('inside', '')).lower() in ('1', 'true') or props.get('role') == 'interior'
        Vs.append(v); Ts.append(t + base); base += len(v)
        owner += [len(objects)] * len(t); kinds += [k] * len(t); inside += [ins] * len(t)
        objects.append(dict(name=o.name, kind=k, tris=len(t)))
    if not Ts:
        raise ValueError('no triangles in the scene')
    V = np.concatenate(Vs); T = np.concatenate(Ts); owner = np.asarray(owner); inside = np.asarray(inside)
    length = float((V.max(0) - V.min(0))[0])
    tree = BVHTree.FromPolygons([Vector(p) for p in V], T.tolist(), all_triangles=True)

    def cast(o, d):
        loc, nor, i, dist = tree.ray_cast(Vector(o), Vector(d))
        return i

    length_world = float(length_arg if length_arg is not None else bpy.context.scene.get('r209_length_world', 0))
    if not math.isfinite(length_world) or length_world <= 0:
        raise ValueError('camera 170 needs a positive game length (sheet metadata or length=GAME_LENGTH)')
    rep170 = camera170_report(kinds, inside, cast_camera170(V, T, length_world, cast))
    print(f"TRI_REPORT {cell} camera170 {rep170['total']}", flush=True)
    md170 = camera170_markdown(cell, rep170)
    meta = dict(cell=cell, length_world=length_world, views=VIEWS, camera170=rep170,
                blend=os.path.basename(bpy.data.filepath))
    if cam_only:
        _write_report(out, meta, md170)
        return

    hits, best = cast_all(V, T, length, cast, quick)
    A = V[T[:, 0]]; B = V[T[:, 1]]; C = V[T[:, 2]]; N = np.cross(B - A, C - A); area = np.linalg.norm(N, axis=1) / 2
    nrm = N / np.maximum(1e-12, np.linalg.norm(N, axis=1))[:, None]; cent = (A + B + C) / 3
    front = np.zeros(len(T))
    eps = length * 1e-5
    for i in np.nonzero((hits == 0) & ~inside)[0]:
        loc, nor, j, dist = tree.ray_cast(Vector(cent[i] + nrm[i] * eps), Vector(nrm[i]))
        front[i] = np.inf if j is None else dist
    labels = classify(inside, hits, best, front, length)
    outside = ~inside
    dup = np.zeros(len(T), bool); dup[outside] = duplicates(cent[outside], nrm[outside], area[outside], owner[outside], length)
    sliv = slivers(labels, area, length)
    for j, ob in enumerate(objects):
        m = owner == j
        ob['buried'] = int((m & (labels == 'buried')).sum()); ob['sliver'] = int((m & sliv).sum())
    rep = summarise(cell, kinds, labels, dup, sliv, objects, hits)
    rep.update(meta, length_model=round(length, 3), cell_per_len=CELL_PER_LEN / (2 if quick else 1), quick=quick)
    _write_report(out, rep, md170 + '\n' + markdown(rep))
    t = rep['total']
    print(f"TRI_REPORT {cell} total={t['tris']} visible={t['visible']} buried={t['buried']} wall={t['wall']} belly={t['belly']} tiny={t['tiny']} inside={t['inside']} "
          f"duplicate={t['duplicate']} sliver={t['sliver']}", flush=True)


def _write_report(out, rep, md):
    with open(os.path.join(out, 'tri_report.json'), 'w', encoding='utf-8') as f:
        json.dump(rep, f, indent=1)
    with open(os.path.join(out, 'tri_report.md'), 'w', encoding='utf-8') as f:
        f.write(md)


if __name__ == '__main__':
    if '--' in sys.argv:
        _blender_main(sys.argv[sys.argv.index('--') + 1:])
