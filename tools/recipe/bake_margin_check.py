# Issue 2964 run 9: the baked-map margin check (Neon's look on pc-out-2964r8). A ribbon edge that stays black under an
# unshadowed light is in the texture, not the shadow: the islands sat about one texel apart, so filtering and mipmaps pulled
# the black fill and the neighbouring pane's dark leading onto the pearl, and texels whose rays started inside a crossing
# baked AO 0. This reads a stage 5 bake and its saved atlases and counts, per atlas (hull, parts):
#   - pure black texels (every channel at most 1/255) in the albedo, on the islands and in the RING texels around them
#     (the band a filtered or mipmapped sample still reads);
#   - texels with baked AO 0 (ORM red at most 1/255) on the islands;
#   - the islands' share of the atlas and their narrowest padding (texels from an island to the nearest other island,
#     measured up to PAD_LIMIT).
# PASS needs no black albedo and no AO 0 on the islands or their ring. A stack with UV_PAD_PX also needs that padding.
# usage: blender -b CELL.blend --python-exit-code 1 -P bake_margin_check.py -- OUT_DIR CELL [--json PATH] [--pad N]
#        (OUT_DIR holds CELL_hull_albedo.png, CELL_hull_orm.png and the parts pair, as stage 5 saves them)
import json
import os
import sys

try:
    import bpy
except ImportError:
    bpy = None
import numpy as np
from PIL import Image, ImageDraw

RING = 2
PAD_LIMIT = 12
BLACK = 1


def args():
    a = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else []
    out, cell = a[0], a[1]
    report = a[a.index('--json') + 1] if '--json' in a else None
    pad = int(a[a.index('--pad') + 1]) if '--pad' in a else 0
    return out, cell, report, pad


def triangles(objects):
    """every UV triangle of these objects with its UV island number (one number per connected UV island)"""
    from bpy_extras import mesh_utils
    base = 0
    for ob in objects:
        me = ob.data
        if not me.uv_layers:
            continue
        island_of = np.zeros(len(me.polygons), dtype=np.int64)
        islands = mesh_utils.mesh_linked_uv_islands(me)
        for k, faces in enumerate(islands):
            island_of[faces] = base + k + 1
        base += len(islands)
        me.calc_loop_triangles()
        uv = np.zeros(len(me.loops) * 2)
        me.uv_layers.active.data.foreach_get('uv', uv)
        loops = np.zeros(len(me.loop_triangles) * 3, dtype=np.int64)
        me.loop_triangles.foreach_get('loops', loops)
        poly = np.zeros(len(me.loop_triangles), dtype=np.int64)
        me.loop_triangles.foreach_get('polygon_index', poly)
        yield uv.reshape(-1, 2)[loops].reshape(-1, 3, 2), island_of[poly]


def coverage(tris, size):
    """the island number of every texel a UV triangle covers (0 = empty)"""
    image = Image.new('I', (size, size), 0)
    draw = ImageDraw.Draw(image)
    count = 0
    for block, ids in tris:
        a = block[:, 1] - block[:, 0]
        b = block[:, 2] - block[:, 0]
        c = block[:, 2] - block[:, 1]
        area = np.abs(a[:, 0] * b[:, 1] - a[:, 1] * b[:, 0]) * .5 * size * size
        longest = np.max([np.hypot(*e.T) for e in (a, b, c)], axis=0) * size
        # A sliver under half a texel thick bakes no texel of its own (Cycles samples texel centres; a collapsed cap or a
        # degenerate seam triangle), but the rasteriser would draw it as a line of texels, so it is left out.
        keep = 2 * area / np.maximum(longest, 1e-9) >= .5
        for t, k in zip(block[keep], ids[keep]):
            draw.polygon([(u * size, (1.0 - v) * size) for u, v in t], fill=int(k))
        count = max(count, int(ids.max(initial=0)))
    labels = np.asarray(image, dtype=np.int32)
    return labels > 0, labels, count


def dilate(mask, steps):
    out = mask.copy()
    for _ in range(steps):
        grown = out.copy()
        grown[1:, :] |= out[:-1, :]
        grown[:-1, :] |= out[1:, :]
        grown[:, 1:] |= out[:, :-1]
        grown[:, :-1] |= out[:, 1:]
        out = grown
    return out


def narrowest_pad(labels):
    """the smallest number of texels between two different islands, up to PAD_LIMIT (grow every island one texel at a
    time; the first step at which two labels meet is the gap, so half of it is the padding each island owns)"""
    owner = labels.copy()
    for step in range(1, PAD_LIMIT + 1):
        grown = owner.copy()
        for axis, shift in ((0, 1), (0, -1), (1, 1), (1, -1)):
            moved = np.roll(owner, shift, axis=axis)
            if shift > 0:
                (moved[:shift, :] if axis == 0 else moved[:, :shift])[...] = 0
            else:
                (moved[shift:, :] if axis == 0 else moved[:, shift:])[...] = 0
            meet = (moved > 0) & (grown > 0) & (moved != grown)
            if meet.any():
                return step - 1
            take = (grown == 0) & (moved > 0)
            grown[take] = moved[take]
        owner = grown
    return PAD_LIMIT


def measure_maps(albedo, orm, cov, labels, count):
    """Count unbaked empty texels (albedo <= BLACK and ORM AO/rough <= BLACK) and AO 0 on islands and their ring."""
    ring = dilate(cov, RING) & ~cov
    ao_zero = orm[..., 0] <= BLACK
    rough_zero = orm[..., 1] <= BLACK
    # Dark baked surfaces (e.g. Eclipse obsidian at RGB [0,0,1]) carry valid ORM coverage;
    # only texels with both albedo <= BLACK and unbaked ORM (ao <= 1 and rough <= 1) are empty voids.
    unbaked = (albedo.max(axis=2) <= BLACK) & ao_zero & rough_zero
    row = dict(size=int(albedo.shape[0]), islands=int(count), share=round(float(cov.mean()), 4),
               black_on_islands=int((unbaked & cov).sum()), black_in_ring=int((unbaked & ring).sum()),
               ring_texels=int(ring.sum()), narrowest_pad=narrowest_pad(labels))
    row.update(ao_zero_on_islands=int((ao_zero & cov).sum()), ao_zero_in_ring=int((ao_zero & ring).sum()),
               ao_min_on_islands=int(orm[..., 0][cov].min()),
               ao_p01_on_islands=float(np.percentile(orm[..., 0][cov], 1)))
    lum = albedo.mean(axis=2)
    row['albedo_ring_p01'] = float(np.percentile(lum[ring], 1)) if ring.any() else None
    row['albedo_island_p01'] = float(np.percentile(lum[cov], 1)) if cov.any() else None
    return row


def evaluate(rows, cell, pad=0):
    bad = []
    if not rows:
        bad.append(f'no {cell}_hull_mat or {cell}_parts_mat objects in this blend, nothing checked')
    for k, r in rows.items():
        if 'missing' in r:
            bad.append(f'{k}: missing {", ".join(r["missing"])}')
            continue
        if r['black_on_islands'] or r['black_in_ring']:
            bad.append(f'{k}: {r["black_on_islands"]} black albedo texels on the islands, {r["black_in_ring"]} in their ring')
        if r.get('ao_zero_on_islands') or r.get('ao_zero_in_ring'):
            bad.append(f'{k}: {r["ao_zero_on_islands"]} AO 0 texels on the islands, {r["ao_zero_in_ring"]} in their ring')
        # The rasteriser draws an island's edge texels inclusively, so a measured pad one short of the wanted one passes.
        if pad and r['narrowest_pad'] + 1 < pad:
            bad.append(f'{k}: islands only {r["narrowest_pad"]} texels from a neighbour (wanted {pad})')
    return bad


def atlas(out, cell, name, objects):
    albedo_path = os.path.join(out, f'{cell}_{name}_albedo.png')
    orm_path = os.path.join(out, f'{cell}_{name}_orm.png')
    if not objects:
        return None  # this cell has no objects on the atlas: deliberately absent, not a missing bake
    missing = [os.path.basename(p) for p in (albedo_path, orm_path) if not os.path.exists(p)]
    if missing:
        return dict(missing=missing)
    albedo = np.asarray(Image.open(albedo_path).convert('RGB'))
    orm = np.asarray(Image.open(orm_path).convert('RGB'))
    size = albedo.shape[0]
    cov, labels, count = coverage(triangles(objects), size)
    if not cov.any():
        return dict(missing=['UV coverage (no island texels)'])
    return measure_maps(albedo, orm, cov, labels, count)


def main():
    out, cell, report, pad = args()
    meshes = [o for o in bpy.context.scene.objects if o.type == 'MESH' and o.get('role') != 'interior']
    by_atlas = {'hull': [], 'parts': []}
    for o in meshes:
        names = {m.name for m in o.data.materials if m}
        if f'{cell}_hull_mat' in names:
            by_atlas['hull'].append(o)
        elif f'{cell}_parts_mat' in names:
            by_atlas['parts'].append(o)
    rows = {k: atlas(out, cell, k, v) for k, v in by_atlas.items()}
    rows = {k: v for k, v in rows.items() if v is not None}
    bad = evaluate(rows, cell, pad)
    verdict = 'FAIL bake margin: ' + '; '.join(bad) if bad else 'PASS bake margin check'
    result = dict(cell=cell, ring=RING, pad_wanted=pad, atlases=rows, verdict=verdict)
    if report:
        json.dump(result, open(report, 'w'), indent=1)
    print(json.dumps(result, indent=1))
    print(verdict, flush=True)
    if bad:
        sys.exit(1)


if __name__ == '__main__':
    main()
