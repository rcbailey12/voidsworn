# Stage 5: the surface-detail check (issue 1291; Ryan, Nov 19 2026 on C13 in game: "the flesh just looks like red clay" with no
# detail; issue 1517, Nov 21 2026: Navy O2 and O3 went to Ryan for a publish OK at normal relief 1.54 and 1.45 against the 3.5
# floor, because only Chorus ships were gated: "Just make sure the level of detail is on both so they don't look like clay").
# A flat clay finish passed every stage 5 check, because nothing measured the surface itself. This reads the baked atlases
# inside the painted blend (images CELL_hull_* and CELL_parts_* for normal, albedo and orm: the very bake stage 7 exports,
# never a file on disk; outside Blender, the self-test's fixture files) and measures, over the texels of the visible outside
# skin (every outside object on the hull and parts atlases, read from the blend's UVs; a surface covered by another within
# 3 percent of the ship's length, such as the bare shell under authored panels, is left out, and so are glow and insides):
#   normal   the relief in the detail normal map: the mean angle (degrees) between each texel's normal and the local average
#            over a few texels round it (rivets, seams, wrinkles, pores and cracks; a smooth bump is not detail)
#   albedo   the colour's local contrast: the mean absolute difference of luminance from its local average, over the mean
#            luminance (a painted mottle with no fine detail stays low)
#   rough    the roughness map's spread (standard deviation): never one even sheen
#   grain    native roughness neighbour differences before the box resize (issue 4373).
# All factions have lower and upper bands. See docs/ship_pipeline/detail_floors.md.
# A ship json may raise a floor with "surface_detail": {"normal": 4.0}. Lowering a floor, or skipping the check, needs a dated
# opt-out with Ryan's own words in the same dict: "surface_detail": {"opt_out": {"date": "2026-11-21", "ryan": "<his words>"}}.
# A bare "surface_detail": false is refused (it was the old opt-out).
# Prints exactly one verdict line: "PASS detail check: ...", "detail check FAIL: ..." or "OPT-OUT detail check: ...", and writes
# JOB/detail_check.json. tools/recipe/offer_sheet.py and tools/recipe/publish_ship.py read that line (detail_verdict below).
# usage: blender -b JOB/CELL.blend -P detail_check.py -- JOB CELL SHIP_JSON      (numpy and Pillow, as blink.py)
import json
import os
import re
import sys

# Asset recipes may use either the historical stem or the game id.
FACTIONS = {'voidsworn': 'sunward', 'hegemony': 'meridian', 'corsair': 'hullbreakers',
            'deathless': 'eclipse', 'ithar': 'glasswrights'}
# normal, albedo, roughness spread (min/max), native RMS grain (max).
BANDS = {
    'meridian':     ((.20, 3), (.075, .40), (.015, .24), .030),
    'sunward':      ((.30, 4), (.060, .45), (.025, .25), .035),
    'hullbreakers': ((.30, 8), (.050, .50), (.020, .28), .040),
    'eclipse':      ((.15, 3), (.025, .55), (.010, .24), .020),
    'glasswrights': ((.12, 3), (.010, .35), (.005, .18), .020),
    'chorus':       ((.50, 10), (.020, .40), (.020, .28), .030),
}
# At 1024 the accepted cloud controls pack entire seams into adjacent pixels.
# Keep the larger native bake and export limits independent of this calibration.
SMALL_GRAIN = dict(meridian=.035, sunward=.065, chorus=.080)
SMALL_GRAIN_SIZE = 1024
KEYS = ('normal', 'albedo', 'rough')
FLOORS = {fac: {k: pair[0] for k, pair in zip(KEYS, bands)} for fac, bands in BANDS.items()}
FLOORS.update({stem: FLOORS[fac] for stem, fac in FACTIONS.items()})
DEFAULT = dict(FLOORS['meridian'], albedo=.035)
# Reference resolution for direct callers that request a fixed grid (never downsample 4K maps to 1024).
# Stage 5 measure() evaluates each atlas at its native resolution so 4K warship maps keep their fine detail
# and small maps stay untouched.
REF = 2048
FLOOR_MISS = 'MEASURED FLOOR MISS:'   # its own line, only for a measured ship under a floor (5_paint_bake.bat RECIPE_DETAIL_PILOT)
VERDICT = re.compile(r'^(PASS detail check|detail check FAIL|OPT-OUT detail check)\b', re.M)


def _to_ref(im, target=None):
    from PIL import Image
    import numpy as np
    im = im.convert('RGB')
    if target is not None:
        size = (int(target), int(target)) if isinstance(target, int) else (int(target[0]), int(target[1]))
        if im.size != size:
            im = im.resize(size, Image.BOX)
    return np.asarray(im).astype(np.float32) / 255.0


def _load(path, native=None, target=None):
    from PIL import Image
    with Image.open(path) as im:
        if native is not None:
            native.append(_native_roughness(im))
        return _to_ref(im, target=target)


def _blend_atlas(name, native=None, target=REF):
    """the baked atlas the open blend's materials sample (image `name`), at `target` size (default REF for direct
    callers, or None for native resolution), or None when the blend has no such image or it holds no pixels. Issue 1517
    (Artoo on PR 1521): stage 5 measures the bake it just made, inside the blend stage 7 exports, never a file looked up
    on disk (the PC's Glasswright and KF1 runs had no atlas files in the job root, and an older export's atlas must never
    stand in)."""
    import numpy as np
    import bpy
    from PIL import Image
    im = bpy.data.images.get(name)
    if im is None:
        return None
    w, h = im.size
    if w < 1 or h < 1:
        return None
    px = np.empty(w * h * im.channels, dtype=np.float32)
    im.pixels.foreach_get(px)
    a = px.reshape(h, w, im.channels)[::-1, :, :4 if native is not None else 3]
    image = Image.fromarray(np.clip(np.round(a * 255.0), 0, 255).astype(np.uint8))
    if native is not None:
        native.append(_native_roughness(image))
    return _to_ref(image, target=target)


def raster(delta, uv):
    """Add half-open scanline spans at pixel centres, including repeating station tiles.

    Difference rows avoid allocating one record per covered texel. Integrate
    once after all triangles, so a shared diagonal never counts as overlap.
    """
    import numpy as np
    h, w = delta.shape
    # Small chunks bound temporary arrays even for long, thin islands.
    for start in range(0, len(uv), 4096):
        t = uv[start:start + 4096]
        t = np.take_along_axis(t, t[:, :, 1].argsort()[:, :, None], axis=1)
        first, last = np.ceil(t[:, (0, 2), 1] - .5).astype(np.int64).T
        count = last - first
        if not count.any():
            continue
        idx = np.repeat(np.arange(len(t)), count)
        rows = np.arange(len(idx)) + (first + count - count.cumsum())[idx]
        y = rows + .5
        side = (y >= t[idx, 1, 1]).astype(int)

        def crossing(i, j):
            x0, y0 = t[idx, i].T
            x1, y1 = t[idx, j].T
            return np.ceil(x0 + (y - y0) * (x1 - x0) / (y1 - y0) - .5).astype(np.int64)

        a, b = crossing(0, 2), crossing(side, side + 1)
        left, right = np.minimum(a, b), np.maximum(a, b)
        rows %= h
        np.add.at(delta, (rows, left % w), 1)
        np.add.at(delta, (rows, right % w), -1)
        np.add.at(delta[:, 0], rows, right // w - left // w)


def roughness_rms(rough, mask):
    """Native 8-bit ORM green. Both endpoints must be inside the eroded mask."""
    import numpy as np
    inner = np.zeros_like(mask)
    inner[1:-1, 1:-1] = (mask[1:-1, 1:-1] & mask[:-2, 1:-1] & mask[2:, 1:-1]
                          & mask[1:-1, :-2] & mask[1:-1, 2:])
    total = samples = 0
    for r, m in ((rough, inner), (rough.T, inner.T)):
        diff = np.subtract(r[1:], r[:-1], dtype=np.int16)[m[1:] & m[:-1]].astype(np.float32)
        total += float(np.square(diff).sum(dtype=np.float64))
        samples += len(diff)
    return ((total / samples) ** .5 / 255 if samples else None), samples


def _native_roughness(image):
    from PIL import Image
    green = image.convert('RGB').getchannel('G')
    if 'A' in image.getbands():
        return Image.merge('LA', (green, image.getchannel('A')))
    return green


def _grain(image, weights, triangles=None):
    """Use the visible UV triangles at bake resolution when available in Stage 5."""
    import numpy as np
    from PIL import Image
    if triangles is None:
        mask = np.asarray(Image.fromarray(weights > 0).resize(image.size, Image.NEAREST))
    else:
        width, height = image.size
        delta = np.zeros((height, width), np.int32)
        for uv in triangles:
            raster(delta, uv * [width, -height] + [0, height])
        mask = delta.cumsum(axis=1, dtype=np.int32) > 0
    if image.mode == 'LA':
        mask = mask & (np.asarray(image.getchannel('A')) > 0)
        image = image.getchannel('L')
    rms, _ = roughness_rms(np.asarray(image), mask)
    if rms is None:
        raise MissingMap('no interior roughness pairs on the visible skin')
    return rms


def _box(a, r):
    """the local average over a (2r+1) square, by an integral image (edges clamped)"""
    import numpy as np
    p = np.pad(a, ((r + 1, r), (r + 1, r)) + ((0, 0),) * (a.ndim - 2), mode='edge')
    c = p.cumsum(0).cumsum(1)
    k = 2 * r + 1
    return (c[k:, k:] - c[:-k, k:] - c[k:, :-k] + c[:-k, :-k]) / (k * k)


def _atlas(o, cell):
    """'hull' or 'parts' for the baked atlas this object's material samples, None when it samples neither (glow, insides)"""
    found = None
    for sl in o.material_slots:
        m = sl.material
        if m and m.use_nodes:
            for n in m.node_tree.nodes:
                if n.type != 'TEX_IMAGE' or not n.image:
                    continue
                name = n.image.name
                if name.startswith(cell + '_hull_'):
                    return 'hull'
                if name.startswith(cell + '_parts_'):
                    found = 'parts'
    return found


COVER = 0.03
SAMPLES = 4_000_000             # area samples over the whole visible skin, about four per texel of two 1024 atlases   # a skin point with any surface within this share of the ship's length straight out from it is covered


def skin_texels(cell, res, info=None, visible_uvs=None):
    """{atlas: REF x REF float array}: how much visible outside surface (world area) each texel carries, over every outside
    object on the hull atlas and the parts atlas (Board on PR 1521: the cargo containers and other parts are what Ryan sees
    too). Each triangle gets random points in proportion to its world area (at least one), and each point carries an equal
    share of that area, so the numbers follow what Ryan sees: a finely divided smooth part (O3's lens rings, 1216
    triangles) weighs by its size, not its triangle count (Board ruling, Nov 21), and a part used twice counts twice. A triangle whose centre has another surface straight out from it within COVER of the ship's length (the
    bare hull shell under authored panels, Board on PR 1521: 28 percent of O2's old sample) is hidden in game and left out.
    info, a dict, gets the counts."""
    import numpy as np
    import bpy
    from mathutils import Vector
    from mathutils.bvhtree import BVHTree
    outside = [o for o in bpy.data.objects if o.type == 'MESH' and o.get('role') != 'interior' and len(o.data.polygons)]
    verts, polys = [], []
    for o in outside:
        mw = o.matrix_world
        base = len(verts)
        verts.extend(mw @ v.co for v in o.data.vertices)
        polys.extend([base + i for i in p.vertices] for p in o.data.polygons)
    if not verts:
        return {}
    tree = BVHTree.FromPolygons(verts, polys)
    va = np.array([tuple(v) for v in verts], dtype=np.float64)
    reach = COVER * float((va.max(0) - va.min(0)).max())
    tris = []                   # (atlas, uv triangles (k,3,2), world areas (k,))
    seen = hidden = 0
    for o in outside:
        if not o.data.uv_layers or o.get('emissive_zone'):
            continue
        atlas = _atlas(o, cell)
        if atlas is None:
            continue
        me = o.data
        me.calc_loop_triangles()
        nt = len(me.loop_triangles)
        if not nt:
            continue
        li = np.zeros(nt * 3, dtype=np.int32)
        me.loop_triangles.foreach_get('loops', li)
        vi = np.zeros(nt * 3, dtype=np.int32)
        me.loop_triangles.foreach_get('vertices', vi)
        co = np.zeros(len(me.vertices) * 3, dtype=np.float64)
        me.vertices.foreach_get('co', co)
        mw = np.array(o.matrix_world)
        w = co.reshape(-1, 3) @ mw[:3, :3].T + mw[:3, 3]
        tri = w[vi].reshape(nt, 3, 3)
        cen = tri.mean(1)
        nrm = np.cross(tri[:, 1] - tri[:, 0], tri[:, 2] - tri[:, 0])
        ln = np.linalg.norm(nrm, axis=1)
        keep = np.zeros(nt, bool)
        for i in np.nonzero(ln > 1e-12)[0]:
            n = Vector(nrm[i] / ln[i])
            hit = tree.ray_cast(Vector(cen[i]) + n * (reach * 0.02), n, reach)
            keep[i] = hit[0] is None
        seen += nt
        hidden += int((~keep).sum())
        if not keep.any():
            continue
        uv = np.zeros(len(me.loops) * 2, dtype=np.float32)
        me.uv_layers.active.data.foreach_get('uv', uv)
        tris.append((atlas, uv.reshape(-1, 2)[li].reshape(nt, 3, 2)[keep].astype(np.float64), ln[keep] / 2.0))
    if info is not None:
        info.update(triangles=seen, covered=hidden)
    total = sum(float(a.sum()) for _, _, a in tris)
    out = {}
    if total <= 0:
        return out
    rng = np.random.default_rng(1517)
    per = SAMPLES / total
    for atlas, t, area in tris:
        if visible_uvs is not None:
            visible_uvs.setdefault(atlas, []).append(t)
        if isinstance(res, dict):
            w_res, h_res = res.get(atlas, (REF, REF))
        elif isinstance(res, (tuple, list)):
            w_res, h_res = int(res[0]), int(res[1])
        else:
            w_res = h_res = int(res)
        n = np.maximum(1, np.round(area * per)).astype(np.int64)
        which = np.repeat(np.arange(len(t)), n)
        r1, r2 = rng.random(len(which)), rng.random(len(which))
        flip = r1 + r2 > 1
        r1[flip], r2[flip] = 1 - r1[flip], 1 - r2[flip]
        tt = t[which]
        p = tt[:, 0] + (tt[:, 1] - tt[:, 0]) * r1[:, None] + (tt[:, 2] - tt[:, 0]) * r2[:, None]
        col = np.clip((p[:, 0] * w_res).astype(np.int64), 0, w_res - 1)
        row = np.clip(((1.0 - p[:, 1]) * h_res).astype(np.int64), 0, h_res - 1)
        w = np.bincount(row * w_res + col, weights=(area / n)[which], minlength=w_res * h_res).reshape(h_res, w_res)
        out[atlas] = out.get(atlas, 0) + w
    return out


class MissingMap(Exception):
    """a map of an atlas with visible skin on it is missing: the check fails rather than measure the rest alone"""


def measure(job, cell, r=3, masks=None):
    """the three numbers over the skin, each texel weighted by the visible area it carries. masks: {atlas: weight array
    REF x REF} instead of the open blend's UVs (the
    self-test's fixtures); without either, outside Blender, every texel of the atlas counts. An atlas with visible skin
    must have all three maps, or MissingMap is raised naming them (Artoo on PR 1521: a detailed hull must not pass alone
    when the parts atlas lost its ORM); an atlas with no visible skin is skipped"""
    import numpy as np
    visible_uvs = {}
    if masks is None:
        try:
            import bpy
            inside = True
        except ImportError:
            inside = False
        cover = {}
        atlas_res = {}
        if inside:
            for atlas in ('hull', 'parts'):
                im = bpy.data.images.get('%s_%s_normal' % (cell, atlas)) or bpy.data.images.get('%s_%s_albedo' % (cell, atlas))
                if im is not None and im.size[0] >= 1 and im.size[1] >= 1:
                    atlas_res[atlas] = (int(im.size[0]), int(im.size[1]))
        texel_idx = skin_texels(cell, atlas_res or REF, cover, visible_uvs) if inside else None
    else:
        inside, texel_idx, cover, atlas_res = 'mask', None, {}, {}
    sums = dict(normal=[], albedo=[], lum=[], rough=[], w=[])
    texels = 0
    grain_by_atlas = {}
    measured_sizes = {}
    names = ('normal', 'albedo', 'orm')
    for atlas in ('hull', 'parts'):
        if masks is not None:   # the visible skin first: an atlas none of it lands on is skipped, maps or not
            if atlas not in masks or not masks[atlas].any():
                continue
        elif texel_idx is not None and atlas not in texel_idx:
            continue
        native = []
        if inside is True:      # inside Blender: the open blend's own baked images, at native resolution
            target = atlas_res.get(atlas)
            maps = [_blend_atlas('%s_%s_%s' % (cell, atlas, k), native if k == 'orm' else None, target=target) for k in names]
            missing = ['%s_%s_%s' % (cell, atlas, k) for k, m in zip(names, maps) if m is None]
            if missing:
                raise MissingMap('the visible %s skin has no baked %s in the blend' % (atlas, ', '.join(missing)))
            nrm, alb, orm = maps
        else:                   # the self-test's fixtures, or a folder of atlas files outside Blender
            base = os.path.join(job, '%s_%s_' % (cell, atlas))
            missing = [os.path.basename(base + k + '.png') for k in names if not os.path.exists(base + k + '.png')]
            if masks is None and len(missing) == 3:
                continue        # no mask and no files: this cell has no such atlas
            if missing:
                raise MissingMap('the visible %s skin has no %s' % (atlas, ', '.join(missing)))
            mask_target = (int(masks[atlas].shape[1]), int(masks[atlas].shape[0])) if masks is not None else None
            nrm = _load(base + 'normal.png', target=mask_target)
            map_target = mask_target if mask_target is not None else (int(nrm.shape[1]), int(nrm.shape[0]))
            alb = _load(base + 'albedo.png', target=map_target)
            orm = _load(base + 'orm.png', native, target=map_target)
        measured_sizes[atlas] = [int(nrm.shape[1]), int(nrm.shape[0])]
        if masks is not None:
            wt = np.asarray(masks[atlas], dtype=np.float64)
        elif texel_idx is not None:
            wt = texel_idx[atlas]
        else:
            wt = np.ones(nrm.shape[:2])
        grain_by_atlas[atlas] = dict(rms=_grain(native[0], wt, visible_uvs.get(atlas)),
                                     size=max(native[0].size))
        sel = np.nonzero(wt > 0)
        # Scale box radius proportionally to atlas resolution (1024 baseline) so the physical UV window
        # stays invariant at 2K/4K without downsampling the maps (r=3 at 1024, 6 at 2048, 12 at 4096).
        r_atlas = max(r, int(round(r * min(nrm.shape[0], nrm.shape[1]) / float(SMALL_GRAIN_SIZE))))
        n = nrm * 2.0 - 1.0
        nl = n / np.maximum(np.linalg.norm(n, axis=2, keepdims=True), 1e-6)
        avg = _box(nl, r_atlas)
        avg /= np.maximum(np.linalg.norm(avg, axis=2, keepdims=True), 1e-6)
        ang = np.degrees(np.arccos(np.clip((nl * avg).sum(2), -1, 1)))
        lum = alb[..., 0] * 0.2126 + alb[..., 1] * 0.7152 + alb[..., 2] * 0.0722
        la = _box(lum, r_atlas)
        sums['normal'].append(ang[sel]); sums['albedo'].append(np.abs(lum - la)[sel]); sums['lum'].append(lum[sel])
        sums['rough'].append(orm[..., 1][sel]); sums['w'].append(wt[sel])
        texels += len(sel[0])
    if texels < 1000:
        return None
    cat = {k: np.concatenate(v).astype(np.float64) for k, v in sums.items()}
    w = cat['w'] / cat['w'].sum()    # each texel weighs by the visible area it carries (Board ruling, Nov 21)
    mean = lambda x: float((w * x).sum())  # noqa: E731
    rough_mean = mean(cat['rough'])
    return dict(grain_by_atlas=grain_by_atlas, grain=max(a["rms"] for a in grain_by_atlas.values()),
                measured_sizes=measured_sizes,
                normal=mean(cat['normal']), albedo=mean(cat['albedo']) / max(1e-4, mean(cat['lum'])),
                rough=float(np.sqrt(max(0.0, mean((cat['rough'] - rough_mean) ** 2)))), texels=int(texels), from_uvs=inside,
                covered_share=round(cover['covered'] / max(1, cover['triangles']), 3) if cover else None)


def floors_for(ship):
    """Return the ship's floors and dated opt-out. An optional channels list scopes that opt-out to named floors."""
    fac = ship.get('faction') or ''
    floors = dict(FLOORS.get(fac, DEFAULT))
    base = dict(floors)
    want = ship.get('surface_detail', True)
    if want is True:
        return floors, None, None
    if not isinstance(want, dict):
        return floors, None, ('"surface_detail": %s is not an opt-out any more (issue 1517): it needs {"opt_out": {"date": '
                              '"YYYY-MM-DD", "ryan": "<his words>"}}' % json.dumps(want))
    opt = want.get('opt_out')
    channels = []
    if opt is not None:
        ok = (isinstance(opt, dict) and re.match(r'^\d{4}-\d\d-\d\d$', str(opt.get('date', '')))
              and len(str(opt.get('ryan', '')).strip()) >= 3)
        if not ok:
            return floors, None, 'the surface_detail opt_out needs a "date" (YYYY-MM-DD) and "ryan" (his own words)'
        channels = opt.get('channels', list(KEYS))
        if not isinstance(channels, list) or not channels or any(k not in KEYS for k in channels):
            return floors, None, 'surface_detail opt_out channels must name one or more of normal, albedo, rough'
    for k in KEYS:
        if k in want:
            floors[k] = float(want[k])
    lowered = [k for k in KEYS if floors[k] < base[k] and (opt is None or k not in channels)]
    if lowered:
        return base, None, 'surface_detail lowers the %s floor (%s) without a dated opt_out from Ryan' % (
            fac or 'default', ', '.join(lowered))
    return floors, opt, None


def detail_verdict(text):
    """'PASS', 'FAIL', 'OPT-OUT' or None (no verdict line) from a log_detail.txt's text"""
    m = VERDICT.search(text or '')
    if not m:
        return None
    return {'PASS detail check': 'PASS', 'detail check FAIL': 'FAIL', 'OPT-OUT detail check': 'OPT-OUT'}[m.group(1)]


def detail_line(text):
    """the verdict line itself, for a sheet's caption"""
    for line in (text or '').splitlines():
        if VERDICT.match(line):
            return line.strip()
    return None


def main(job, cell, ship_json, masks=None):
    try:
        with open(ship_json, encoding='utf-8') as f:
            ship = json.load(f)
    except (OSError, ValueError) as e:
        print('detail check FAIL: the ship json %s could not be read (%s)' % (ship_json, e))
        return 1
    floors, opt, problem = floors_for(ship)
    try:
        m = measure(job, cell, masks=masks)
    except MissingMap as e:     # never excused by an opt-out: the check could not see the whole skin
        m, problem = None, 'a map is missing (%s)' % e
    fac = ship.get('faction')
    faction = FACTIONS.get(fac, fac)
    bands = BANDS.get(faction, BANDS['meridian'])
    ceilings = {k: pair[1] for k, pair in zip(KEYS, bands)}
    ceilings['grain'] = bands[-1]
    if m:
        # Compare each atlas at its own resolution. Report the worst ratio.
        for a in m['grain_by_atlas'].values():
            a['limit'] = SMALL_GRAIN.get(faction, bands[-1]) if a['size'] <= SMALL_GRAIN_SIZE else bands[-1]
        worst = max(m['grain_by_atlas'].values(), key=lambda a: a['rms'] / a['limit'])
        m['grain'], ceilings['grain'] = worst['rms'], worst['limit']
        if faction == 'meridian':
            # Broad changes of sheen need readable colour breaks, independent of bump depth.
            floors['albedo'] = max(floors['albedo'], min(.10, .60 * m['rough']))
    rec = dict(faction=fac, floors=floors, ceilings=ceilings, opt_out=opt, problem=problem, measured=m)
    high = []
    warnings = []
    if problem and m is None:
        line, low = 'not measured', list(KEYS)
    elif m is None:
        line = 'no outside skin to measure: the blend has no baked %s_hull_normal, _albedo and _orm images over hull UVs' % cell
        low = list(KEYS)
    else:
        low = [k for k in KEYS if m[k] < floors[k]]
        high = [k for k in ceilings if m[k] > ceilings[k]]
        for k in high:
            warnings.append('WARNING: detail check ceiling (%s %.4f above %.3f guide, R555 warning only)' % (k, m[k], ceilings[k]))
        line = ', '.join('%s %.4f [%.3f to %.3f]' % (label, m[k], floors.get(k, 0), ceilings[k])
                         for k, label in zip(ceilings, ('normal relief deg', 'albedo contrast', 'roughness spread',
                                                       'roughness grain'))) + ', %d texels' % m['texels']
    # R555: upper ceilings are warnings only and never fail stage 5; only lower floors (or missing maps/skin/setup) fail.
    if problem:
        verdict, msg = 'FAIL', 'detail check FAIL: %s; %s' % (problem, line)
    elif m is None:
        verdict, msg = 'FAIL', 'detail check FAIL: %s' % line
    elif low and opt and all(k in opt.get('channels', KEYS) for k in low):
        verdict, msg = 'OPT-OUT', 'OPT-OUT detail check: %s outside band, Ryan %s: "%s"; %s' % (
            ', '.join(low), opt['date'], opt['ryan'], line)
    elif low:
        # The pilot batch file requires this prefix as well as the marker below.
        verdict, msg = 'FAIL', 'detail check FAIL: a flat clay surface (%s under the %s floor): %s' % (
            ', '.join(low), fac or 'default', line)
    else:
        verdict, msg = 'PASS', 'PASS detail check: ' + line
    # Issue 3124 run 2 (Artoo on PR 3143): a pilot may go on past a true floor miss only, never past a check that could not
    # measure (unreadable json, a missing map, no skin, a bad opt-out), which uses the same FAIL prefix. So a measured miss
    # also prints its own marker line, which is not a verdict line (VERDICT does not match it).
    floor_miss = verdict == 'FAIL' and not problem and m is not None and bool(low)
    rec.update(low=low, high=high, warnings=warnings, verdict=verdict, line=msg, floor_miss=floor_miss)
    with open(os.path.join(job, 'detail_check.json'), 'w', encoding='utf-8') as f:
        json.dump(rec, f, indent=1)
    if floor_miss:
        print(FLOOR_MISS + ' ' + ', '.join(low))
    for w in warnings:
        print(w)
    print(msg)
    return 1 if verdict == 'FAIL' else 0


if __name__ == '__main__':
    args = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else sys.argv[1:]
    sys.exit(main(*args[:3]))
