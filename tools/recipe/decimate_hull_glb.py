"""Decimate an over-dense exterior hull primitive in an installed ship glb, keeping everything else byte for byte (issue 4043 pass 3B).

  blender -b --factory-startup --python-exit-code 1 -P tools/recipe/decimate_hull_glb.py -- SRC/CODE.glb --out OUT_DIR
      [--hull-cap 250000] [--inside-ratio 0] [--report OUT_DIR/decimate_report.json]

Why: I15_11's blown-glass surface net (ithar_GP1.py NET 0.022) leaves 2.43M triangles on the I15_11_hull primitive alone, a
fifth of the fleet's triangles in one 116 MB file, while every other primitive is normal.

What it does, and only this:
  * picks every primitive whose material is not an interior (`_inside_`) and whose triangle count is over --hull-cap, plus,
    only when --inside-ratio is above 0, every `_inside_` primitive (kept at that ratio of its triangles);
  * welds that primitive by position, decimates it with Blender's quadric COLLAPSE (UV islands, normal creases and open
    borders are guarded: every TEXCOORD and a normal key ride as UV layers, which the collapse will not merge across),
    interpolates NORMAL, TEXCOORD and COLOR per corner, and writes the result back into the same accessor slots;
  * rebuilds the binary chunk with every other buffer view copied byte for byte.
It never touches the glTF JSON outside `accessors`, `bufferViews` and `buffers[0].byteLength`: nodes (hp_*, turret_*, iris_*,
skin_*), extras (voidsworn_destruct, interior_map_means, seams), materials, image URIs, skins and scene extras stay
identical, and verify() proves it before the file is written. Sibling files (the baked maps, .import files, _damage and
_wreck glbs) are copied unchanged into OUT_DIR and hash-checked. The source folder is only read; OUT_DIR may not be it.

The pure parts (read, rebuild, verify) need only numpy; decimate_prim() needs Blender. Self-test:
  blender -b --factory-startup --python-exit-code 1 -P tools/recipe/decimate_hull_glb_selftest.py
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import struct
import sys
import time

import numpy as np

try:
    import bpy
    from mathutils.bvhtree import BVHTree
except ImportError:  # the pure parts still import without Blender
    bpy = None

CTYPE = {5120: np.int8, 5121: np.uint8, 5122: np.int16, 5123: np.uint16, 5125: np.uint32, 5126: np.float32}
NCOMP = {'SCALAR': 1, 'VEC2': 2, 'VEC3': 3, 'VEC4': 4, 'MAT4': 16}
INSIDE_TAG = '_inside_'
CAP_FILL = 0.96          # aim under the cap so one pass lands inside it
BBOX_TOL = 0.005         # 0.5 percent of the ship's longest side
FROZEN_KEYS = ('accessors', 'bufferViews', 'buffers')
PIN_FACTOR = 1000.0      # Blender's top vertex group factor for the collapse


def pinned_verts(tris):
    """Welded vertex ids on an open (one-face) or non-manifold (three or more faces) edge."""
    e = np.sort(np.r_[tris[:, [0, 1]], tris[:, [1, 2]], tris[:, [2, 0]]], axis=1)
    ue, c = np.unique(e, axis=0, return_counts=True)
    return np.unique(ue[c != 2].ravel())


def pinned_points(P, I):
    up, inv = np.unique(P, axis=0, return_inverse=True)
    return up[pinned_verts(inv.ravel()[I].reshape(-1, 3))]


class CheckFailed(Exception):
    pass


# ------------------------------------------------------------------------------------------------ glb reading and writing

def read_glb(path):
    b = Path(path).read_bytes()
    magic, ver, total = struct.unpack_from('<4sII', b, 0)
    if magic != b'glTF' or ver != 2:
        raise ValueError(f'not a glTF 2 glb: {path}')
    off, js, blob = 12, None, b''
    while off < total:
        n, kind = struct.unpack_from('<I4s', b, off)
        data = b[off + 8:off + 8 + n]
        off += 8 + n
        if kind == b'JSON':
            js = json.loads(data)
        elif kind == b'BIN\0':
            blob = data
    return js, blob


def glb_bytes(js, blob):
    j = json.dumps(js, ensure_ascii=False, separators=(',', ':')).encode('utf-8')
    j += b' ' * (-len(j) % 4)
    blob = bytes(blob) + b'\0' * (-len(blob) % 4)
    total = 12 + 8 + len(j) + (8 + len(blob) if blob else 0)
    out = struct.pack('<4sII', b'glTF', 2, total) + struct.pack('<I4s', len(j), b'JSON') + j
    if blob:
        out += struct.pack('<I4s', len(blob), b'BIN\0') + blob
    return out


def read_accessor(js, blob, i):
    """The accessor as a numpy array of its stored type, shape (count, ncomp)."""
    a = js['accessors'][i]
    if 'sparse' in a:
        raise CheckFailed(f'accessor {i} is sparse')
    n, dt = NCOMP[a['type']], np.dtype(CTYPE[a['componentType']])
    bv = js['bufferViews'][a['bufferView']]
    off = bv.get('byteOffset', 0) + a.get('byteOffset', 0)
    stride = bv.get('byteStride', n * dt.itemsize)
    if stride == n * dt.itemsize:
        return np.frombuffer(blob, dt, a['count'] * n, off).reshape(a['count'], n)
    raw = np.frombuffer(blob, np.uint8, (a['count'] - 1) * stride + n * dt.itemsize, off)
    return np.stack([raw[k * stride:k * stride + n * dt.itemsize].view(dt) for k in range(a['count'])])


def to_float(js, i, arr):
    a = js['accessors'][i]
    if not a.get('normalized'):
        return arr.astype(np.float64)
    return arr.astype(np.float64) / float(np.iinfo(arr.dtype).max)


def from_float(js, i, f):
    a = js['accessors'][i]
    dt = np.dtype(CTYPE[a['componentType']])
    if a.get('normalized'):
        top = np.iinfo(dt).max
        return np.clip(np.rint(f * top), 0, top).astype(dt)
    return f.astype(dt)


def tri_count(js, prim):
    if prim.get('mode', 4) != 4:
        return 0
    return js['accessors'][prim['indices']]['count'] // 3 if 'indices' in prim else \
        js['accessors'][prim['attributes']['POSITION']]['count'] // 3


def material_name(js, prim):
    m = prim.get('material')
    return js['materials'][m].get('name', f'material_{m}') if m is not None else '(none)'


# ------------------------------------------------------------------------------------------------ selection

def select_prims(js, hull_cap, inside_ratio):
    """[(mesh, prim, ratio_or_target_tris, why)] for the primitives this run will decimate."""
    picks = []
    for mi, mesh in enumerate(js['meshes']):
        for pi, p in enumerate(mesh['primitives']):
            name, tris = material_name(js, p), tri_count(js, p)
            if tris == 0:
                continue
            inside = INSIDE_TAG in name
            if inside and inside_ratio > 0 and tris > 2000:
                picks.append((mi, pi, max(1000, int(tris * inside_ratio)), f'interior at ratio {inside_ratio}'))
            elif not inside and tris > hull_cap:
                picks.append((mi, pi, int(hull_cap * CAP_FILL), f'exterior over the {hull_cap} cap'))
    return picks


def refuse_reason(js, prim):
    attrs = prim['attributes']
    if prim.get('targets'):
        return 'has morph targets'
    for k in attrs:
        if k.startswith(('JOINTS_', 'WEIGHTS_')):
            return 'is skinned'
        if k == 'TANGENT':
            return 'carries tangents (not interpolated by this tool)'
        if not (k in ('POSITION', 'NORMAL') or k.startswith(('TEXCOORD_', 'COLOR_'))):
            return f'carries attribute {k}'
    if 'NORMAL' not in attrs or 'indices' not in prim:
        return 'has no NORMAL or no indices'
    if prim.get('extensions'):
        return 'has primitive extensions'
    used = [js['accessors'][v]['bufferView'] for v in list(attrs.values()) + [prim['indices']]]
    if len(set(used)) != len(used):
        return 'shares buffer views between its accessors'
    return ''


def shared_views(js):
    seen = {}
    for a in js['accessors']:
        if 'bufferView' in a:
            seen[a['bufferView']] = seen.get(a['bufferView'], 0) + 1
    return {k for k, v in seen.items() if v > 1}


# ------------------------------------------------------------------------------------------------ decimation (Blender)

def decimate_prim(P, I, corner_uv, corner_float, target):
    """Collapse-decimate one welded triangle soup.

    P (n,3) float, I (t*3,) indices into P, corner_uv {name: (n,2)} per vertex (seam-guarded UV layers),
    corner_float {name: (n,k)} per vertex (interpolated, not guarded). Returns positions (m,3), corner vertex ids (c,),
    corner layers by name (c,k) and the triangles count. Corners come in triangle order.
    """
    up, inv = np.unique(P, axis=0, return_inverse=True)
    inv = inv.ravel()
    tris = inv[I].reshape(-1, 3)
    me = bpy.data.meshes.new('dec_src')
    me.vertices.add(len(up))
    me.vertices.foreach_set('co', up.astype(np.float32).ravel())
    nl = tris.size
    me.loops.add(nl)
    me.loops.foreach_set('vertex_index', tris.ravel().astype(np.int32))
    me.polygons.add(len(tris))
    me.polygons.foreach_set('loop_start', np.arange(0, nl, 3, dtype=np.int32))
    me.update(calc_edges=True)
    for name, arr in corner_uv.items():
        me.uv_layers.new(name=name).data.foreach_set('uv', arr[I].astype(np.float32).ravel())
    for name, arr in corner_float.items():
        kind, field = ('FLOAT_VECTOR', 'vector') if arr.shape[1] == 3 else ('FLOAT_COLOR', 'color')
        a = arr[I]
        if kind == 'FLOAT_COLOR' and a.shape[1] < 4:
            a = np.c_[a, np.ones((len(a), 4 - a.shape[1]))]
        me.attributes.new(name, kind, 'CORNER').data.foreach_set(field, a.astype(np.float32).ravel())
    ob = bpy.data.objects.new('dec_src', me)
    bpy.context.scene.collection.objects.link(ob)
    mod = ob.modifiers.new('dec', 'DECIMATE')
    mod.decimate_type = 'COLLAPSE'
    mod.use_collapse_triangulate = True
    pinned = pinned_verts(tris)
    if len(pinned):
        # Rims and non-manifold junctions meet other primitives (I15_11_inside_0 and _inside_skin share all 456 rim
        # points): every vertex off them weighs 1, so an edge touching one costs PIN_FACTOR times its length and collapses
        # last. verify() then demands every pinned point back, bit for bit.
        vg = ob.vertex_groups.new(name='free')
        free = np.ones(len(up), bool)
        free[pinned] = False
        vg.add(np.flatnonzero(free).tolist(), 1.0, 'REPLACE')
        mod.vertex_group = 'free'
        mod.vertex_group_factor = PIN_FACTOR
    ratio = min(1.0, target / len(tris))
    for attempt in range(3):
        mod.ratio = ratio
        dg = bpy.context.evaluated_depsgraph_get()
        ev = ob.evaluated_get(dg)
        m2 = ev.to_mesh()
        nt = len(m2.polygons)
        if nt <= target * 1.02 or attempt == 2:
            break
        ev.to_mesh_clear()
        ratio *= target / nt
    totals = np.empty(nt, np.int32)
    m2.polygons.foreach_get('loop_total', totals)
    if (totals != 3).any():
        raise CheckFailed('decimated mesh is not all triangles')
    co = np.empty(len(m2.vertices) * 3, np.float32)
    m2.vertices.foreach_get('co', co)
    lv = np.empty(len(m2.loops), np.int32)
    m2.loops.foreach_get('vertex_index', lv)
    starts = np.empty(nt, np.int32)
    m2.polygons.foreach_get('loop_start', starts)
    order = (starts[:, None] + np.arange(3)).ravel()
    out = {}
    for name in corner_uv:
        d = np.empty(len(m2.loops) * 2, np.float32)
        m2.uv_layers[name].data.foreach_get('uv', d)
        out[name] = d.reshape(-1, 2)[order]
    for name, arr in corner_float.items():
        at = m2.attributes.get(name)
        if at is None:
            raise CheckFailed(f'Blender dropped corner attribute {name}')
        k, field = (3, 'vector') if arr.shape[1] == 3 else (4, 'color')
        d = np.empty(len(m2.loops) * k, np.float32)
        at.data.foreach_get(field, d)
        out[name] = d.reshape(-1, k)[order][:, :arr.shape[1]]
    ev.to_mesh_clear()
    bpy.data.objects.remove(ob)
    bpy.data.meshes.remove(me)
    return co.reshape(-1, 3).astype(np.float64), lv[order], out, nt, len(up), ratio


def weld_corners(vid, layers, keys):
    """Merge corners into glTF vertices. Corners of one Blender vertex become one glTF vertex when every key layer is
    bit-identical (the UV layers the collapse keeps contiguous); the other layers are averaged over the merged corners."""
    cols = [vid.astype(np.int64)[:, None]]
    for k in keys:
        cols.append(np.ascontiguousarray(layers[k], np.float32).view(np.int32).astype(np.int64))
    key = np.concatenate(cols, axis=1)
    uniq, first, inv = np.unique(key, axis=0, return_index=True, return_inverse=True)
    inv = inv.ravel()
    merged = {}
    cnt = np.bincount(inv, minlength=len(uniq)).astype(np.float64)[:, None]
    for name, arr in layers.items():
        if name in keys:
            merged[name] = arr[first].astype(np.float64)
        else:
            acc = np.zeros((len(uniq), arr.shape[1]))
            np.add.at(acc, inv, arr.astype(np.float64))
            merged[name] = acc / cnt
    return vid[first], inv, merged


# ------------------------------------------------------------------------------------------------ rebuild

def accessor_minmax(arr):
    return arr.min(axis=0).tolist(), arr.max(axis=0).tolist()


def rebuild(js, blob, new_data):
    """new_data {accessor index: (array of the stored dtype, shape (count, ncomp))}. Returns a new (js, blob): only the
    replaced accessors' count/min/max, the buffer views' offsets and lengths and the buffer length change."""
    out = json.loads(json.dumps(js))
    view_of = {}
    for ai, arr in new_data.items():
        a = out['accessors'][ai]
        if np.dtype(CTYPE[a['componentType']]) != arr.dtype or NCOMP[a['type']] != (arr.shape[1] if arr.ndim > 1 else 1):
            raise CheckFailed(f'accessor {ai} replacement changes its type')
        a['count'] = int(arr.shape[0])
        a.pop('byteOffset', None)
        if 'min' in a or 'max' in a:
            lo, hi = accessor_minmax(arr.reshape(arr.shape[0], -1))
            if np.issubdtype(arr.dtype, np.integer):
                lo, hi = [int(v) for v in lo], [int(v) for v in hi]
            a['min'], a['max'] = lo, hi
        view_of[a['bufferView']] = np.ascontiguousarray(arr).tobytes()
    parts, off = [], 0
    for vi, bv in enumerate(out['bufferViews']):
        if bv.get('buffer', 0) != 0:
            raise CheckFailed('only single-buffer glbs are supported')
        if vi in view_of:
            data = view_of[vi]
            bv.pop('byteStride', None)
        else:
            s = bv.get('byteOffset', 0)
            data = blob[s:s + bv['byteLength']]
        pad = -off % 4
        parts.append(b'\0' * pad)
        off += pad
        bv['byteOffset'] = off
        bv['byteLength'] = len(data)
        parts.append(data)
        off += len(data)
    out['buffers'][0]['byteLength'] = off
    return out, b''.join(parts)


# ------------------------------------------------------------------------------------------------ verification

def _strip(js):
    return {k: v for k, v in js.items() if k not in FROZEN_KEYS}


def _diff(a, b, path='$'):
    if type(a) is not type(b):
        return f'{path}: type {type(a).__name__} became {type(b).__name__}'
    if isinstance(a, dict):
        if list(a) != list(b):
            return f'{path}: keys {sorted(set(a) ^ set(b)) or "reordered"}'
        for k in a:
            d = _diff(a[k], b[k], f'{path}.{k}')
            if d:
                return d
        return ''
    if isinstance(a, list):
        if len(a) != len(b):
            return f'{path}: length {len(a)} became {len(b)}'
        for i, (x, y) in enumerate(zip(a, b)):
            d = _diff(x, y, f'{path}[{i}]')
            if d:
                return d
        return ''
    return '' if a == b else f'{path}: {a!r} became {b!r}'


def ship_extent(js, blob):
    lo, hi = np.full(3, np.inf), np.full(3, -np.inf)
    for m in js['meshes']:
        for p in m['primitives']:
            a = js['accessors'][p['attributes']['POSITION']]
            lo, hi = np.minimum(lo, a['min']), np.maximum(hi, a['max'])
    return lo, hi


def prim_health(js, blob, prim):
    P = read_accessor(js, blob, prim['attributes']['POSITION']).astype(np.float64)
    I = read_accessor(js, blob, prim['indices']).ravel().astype(np.int64)
    Nn = read_accessor(js, blob, prim['attributes']['NORMAL']).astype(np.float64)
    T = I.reshape(-1, 3)
    h = {'tris': len(T), 'verts': len(P)}
    h['nan'] = int(sum(int(np.isnan(read_accessor(js, blob, v).astype(np.float64)).sum())
                       for v in prim['attributes'].values()))
    h['index_out_of_range'] = int((I >= len(P)).sum())
    T = np.clip(T, 0, len(P) - 1)
    h['repeated_index_tris'] = int(((T[:, 0] == T[:, 1]) | (T[:, 1] == T[:, 2]) | (T[:, 0] == T[:, 2])).sum())
    area = np.linalg.norm(np.cross(P[T[:, 1]] - P[T[:, 0]], P[T[:, 2]] - P[T[:, 0]]), axis=1) / 2
    h['zero_area_tris'] = int((area < 1e-14).sum())
    h['area'] = float(area.sum())
    nl = np.linalg.norm(Nn, axis=1)
    h['bad_normals'] = int((np.abs(nl - 1) > 1e-3).sum())
    if 'TEXCOORD_0' in prim['attributes']:
        uv = read_accessor(js, blob, prim['attributes']['TEXCOORD_0']).astype(np.float64)
        d1, d2 = uv[T[:, 1]] - uv[T[:, 0]], uv[T[:, 2]] - uv[T[:, 0]]
        h['zero_uv_area_tris'] = int((np.abs(d1[:, 0] * d2[:, 1] - d1[:, 1] * d2[:, 0]) < 1e-14).sum())
        h['uv_min'], h['uv_max'] = uv.min(axis=0).tolist(), uv.max(axis=0).tolist()
    ip, inv = np.unique(P, axis=0, return_inverse=True)
    W = inv.ravel()[T]
    e = np.sort(np.r_[W[:, [0, 1]], W[:, [1, 2]], W[:, [2, 0]]], axis=1)
    _, ec = np.unique(e, axis=0, return_counts=True)
    h['welded_verts'] = len(ip)
    h['open_edges'] = int((ec == 1).sum())
    h['nonmanifold_edges'] = int((ec > 2).sum())
    if 'TEXCOORD_0' in prim['attributes']:
        k = np.unique(np.c_[inv.ravel(), np.ascontiguousarray(uv, np.float32).view(np.int32)], axis=0)
        h['uv_seam_verts'] = int((np.bincount(k[:, 0]) > 1).sum())
    a = js['accessors'][prim['attributes']['POSITION']]
    h['bbox'] = [a['min'], a['max']]
    return h


def verify(src_js, src_blob, out_js, out_blob, replaced, prims, before=None):
    """Raise CheckFailed unless the output keeps every frozen part of the source. replaced: accessor indices rewritten;
    prims: [(mesh, prim)] rewritten. Returns per-primitive health of the output."""
    d = _diff(_strip(src_js), _strip(out_js))
    if d:
        raise CheckFailed('glTF JSON changed outside accessors and buffers: ' + d)
    if len(src_js['accessors']) != len(out_js['accessors']) or len(src_js['bufferViews']) != len(out_js['bufferViews']):
        raise CheckFailed('accessor or buffer view count changed')
    for i, (a, b) in enumerate(zip(src_js['accessors'], out_js['accessors'])):
        if i in replaced:
            keep = {k: v for k, v in a.items() if k not in ('count', 'min', 'max', 'byteOffset')}
            got = {k: v for k, v in b.items() if k not in ('count', 'min', 'max', 'byteOffset')}
            if keep != got:
                raise CheckFailed(f'replaced accessor {i} changed more than its data: {_diff(keep, got)}')
            continue
        if a != b:
            raise CheckFailed(f'accessor {i} changed: {_diff(a, b)}')
        if 'bufferView' in a and not np.array_equal(read_accessor(src_js, src_blob, i), read_accessor(out_js, out_blob, i)):
            raise CheckFailed(f'accessor {i} data changed')
    for i, (a, b) in enumerate(zip(src_js['bufferViews'], out_js['bufferViews'])):
        if {k: v for k, v in a.items() if k not in ('byteOffset', 'byteLength', 'byteStride')} != \
                {k: v for k, v in b.items() if k not in ('byteOffset', 'byteLength', 'byteStride')}:
            raise CheckFailed(f'buffer view {i} changed its buffer or target')
    if out_js['buffers'][0]['byteLength'] > len(out_blob):
        raise CheckFailed('buffer longer than the binary chunk')
    for im in out_js.get('images', []):
        if 'bufferView' in im:
            raise CheckFailed('an image is embedded')
    lo0, hi0 = ship_extent(src_js, src_blob)
    lo1, hi1 = ship_extent(out_js, out_blob)
    span = float((hi0 - lo0).max())
    health = {}
    for mi, pi in prims:
        p_src = src_js['meshes'][mi]['primitives'][pi]
        p = out_js['meshes'][mi]['primitives'][pi]
        h = prim_health(out_js, out_blob, p)
        a0 = src_js['accessors'][p_src['attributes']['POSITION']]
        dlt = max(np.abs(np.subtract(h['bbox'][0], a0['min'])).max(), np.abs(np.subtract(h['bbox'][1], a0['max'])).max())
        h['bbox_delta_frac'] = float(dlt / span)
        for k in ('nan', 'index_out_of_range', 'repeated_index_tris', 'zero_area_tris', 'bad_normals'):
            if h[k]:
                raise CheckFailed(f'mesh {mi} prim {pi}: {h[k]} {k}')
        if h['bbox_delta_frac'] >= BBOX_TOL:
            raise CheckFailed(f'mesh {mi} prim {pi}: bounding box moved {h["bbox_delta_frac"]:.4%} of the ship')
        if before is not None and h['open_edges'] > before[(mi, pi)]['open_edges']:
            raise CheckFailed(f'mesh {mi} prim {pi}: open edges grew {before[(mi, pi)]["open_edges"]} -> {h["open_edges"]}')
        need = pinned_points(read_accessor(src_js, src_blob, p_src['attributes']['POSITION']),
                             read_accessor(src_js, src_blob, p_src['indices']).ravel().astype(np.int64))
        have = {r.tobytes() for r in np.ascontiguousarray(read_accessor(out_js, out_blob, p['attributes']['POSITION']), np.float32)}
        h['pinned_points'] = len(need)
        h['pinned_lost'] = int(sum(r.tobytes() not in have for r in np.ascontiguousarray(need, np.float32)))
        if h['pinned_lost']:
            raise CheckFailed(f'mesh {mi} prim {pi}: {h["pinned_lost"]} of {len(need)} rim or junction points moved')
        health[(mi, pi)] = h
    ship_delta = float(max(np.abs(lo1 - lo0).max(), np.abs(hi1 - hi0).max()) / span)
    if ship_delta >= BBOX_TOL:
        raise CheckFailed(f'ship bounding box moved {ship_delta:.4%}')
    return health, ship_delta


# ------------------------------------------------------------------------------------------------ the run

def sha(path):
    h = hashlib.sha256()
    with open(path, 'rb') as f:
        for chunk in iter(lambda: f.read(1 << 20), b''):
            h.update(chunk)
    return h.hexdigest()


def deviation(src_P, src_I, out_P, out_I, samples=200000):
    """Distance from up to `samples` source vertices to the decimated surface (glTF units)."""
    tree = BVHTree.FromPolygons(out_P.tolist(), out_I.reshape(-1, 3).tolist(), all_triangles=True)
    rng = np.random.default_rng(4043)
    pick = rng.choice(len(src_P), min(samples, len(src_P)), replace=False)
    dist = np.empty(len(pick))
    for k, i in enumerate(pick):
        hit = tree.find_nearest(src_P[i])
        dist[k] = hit[3] if hit[0] is not None else np.inf
    return dist


def decimate_file(src, out_dir, hull_cap=250000, inside_ratio=0.0, report=None, log=print):
    src, out_dir = Path(src).resolve(), Path(out_dir).resolve()
    if out_dir == src.parent:
        raise CheckFailed('--out is the source folder: this tool never writes in place')
    js, blob = read_glb(src)
    picks = select_prims(js, hull_cap, inside_ratio)
    shared = shared_views(js)
    new_data, replaced, done, rows, before = {}, set(), [], [], {}
    for mi, pi, target, why in picks:
        p = js['meshes'][mi]['primitives'][pi]
        bad = refuse_reason(js, p)
        if bad or shared & {js['accessors'][v]['bufferView'] for v in list(p['attributes'].values()) + [p['indices']]}:
            log(f'[decimate] skip mesh {mi} prim {pi} ({material_name(js, p)}): {bad or "shares buffer views"}')
            continue
        t0 = time.time()
        before[(mi, pi)] = prim_health(js, blob, p)
        attrs = p['attributes']
        P = read_accessor(js, blob, attrs['POSITION']).astype(np.float64)
        I = read_accessor(js, blob, p['indices']).ravel().astype(np.int64)
        Nn = read_accessor(js, blob, attrs['NORMAL']).astype(np.float64)
        uv_layers = {k: read_accessor(js, blob, v).astype(np.float64) for k, v in attrs.items() if k.startswith('TEXCOORD_')}
        uv_layers['_nkey'] = Nn[:, :2]           # a crease guard: corners with different normals stay apart
        floats = {'NORMAL': Nn}
        for k, v in attrs.items():
            if k.startswith('COLOR_'):
                floats[k] = to_float(js, v, read_accessor(js, blob, v))
        co, vid, layers, nt, nweld, ratio = decimate_prim(P, I, uv_layers, floats, target)
        keys = sorted(uv_layers)
        gv, inv, merged = weld_corners(vid, layers, keys)
        tris = inv.reshape(-1, 3)
        keep = (tris[:, 0] != tris[:, 1]) & (tris[:, 1] != tris[:, 2]) & (tris[:, 0] != tris[:, 2])
        Pn = co[gv]
        area = np.linalg.norm(np.cross(Pn[tris[:, 1]] - Pn[tris[:, 0]], Pn[tris[:, 2]] - Pn[tris[:, 0]]), axis=1) / 2
        keep &= area >= 1e-14
        dropped = int((~keep).sum())
        tris = tris[keep]
        nrm = merged['NORMAL']
        nl = np.linalg.norm(nrm, axis=1, keepdims=True)
        nrm = np.where(nl > 1e-12, nrm / np.maximum(nl, 1e-12), 0)
        # a corner whose interpolated normal vanished takes its welded neighbours' face normal
        if (nl <= 1e-12).any():
            fn = np.cross(Pn[tris[:, 1]] - Pn[tris[:, 0]], Pn[tris[:, 2]] - Pn[tris[:, 0]])
            acc = np.zeros_like(Pn)
            for c in range(3):
                np.add.at(acc, tris[:, c], fn)
            acc /= np.maximum(np.linalg.norm(acc, axis=1, keepdims=True), 1e-12)
            nrm = np.where(nl > 1e-12, nrm, acc)
        idx_dt = np.dtype(CTYPE[js['accessors'][p['indices']]['componentType']])
        if len(Pn) > np.iinfo(idx_dt).max:
            raise CheckFailed(f'mesh {mi} prim {pi}: {len(Pn)} vertices overflow the index type')
        new_data[attrs['POSITION']] = Pn.astype(np.float32)
        new_data[attrs['NORMAL']] = nrm.astype(np.float32)
        for k, v in attrs.items():
            if k.startswith('TEXCOORD_'):
                new_data[v] = merged[k].astype(np.float32)
            elif k.startswith('COLOR_'):
                new_data[v] = from_float(js, v, np.clip(merged[k], 0, None) if js['accessors'][v].get('normalized') else merged[k])
        new_data[p['indices']] = tris.reshape(-1, 1).astype(idx_dt)
        replaced |= set(attrs.values()) | {p['indices']}
        dist = deviation(P, I, Pn, tris.ravel())
        rows.append({'mesh': mi, 'prim': pi, 'material': material_name(js, p), 'why': why, 'target_tris': target,
                     'ratio': ratio, 'welded_in': nweld, 'blender_tris': nt, 'dropped_degenerate': dropped,
                     'dist_mean': float(dist.mean()), 'dist_p99': float(np.percentile(dist, 99)), 'dist_max': float(dist.max()),
                     'seconds': round(time.time() - t0, 1)})
        done.append((mi, pi))
        log(f'[decimate] mesh {mi} prim {pi} {material_name(js, p)}: {before[(mi, pi)]["tris"]} -> {len(tris)} tris '
            f'in {rows[-1]["seconds"]} s')
    out_js, out_blob = rebuild(js, blob, new_data)
    health, ship_delta = verify(js, blob, out_js, out_blob, replaced, done, before)
    out_dir.mkdir(parents=True, exist_ok=True)
    copied = {}
    for f in sorted(src.parent.iterdir()):
        if f.is_file() and f.name != src.name:
            dst = out_dir / f.name
            shutil.copy2(f, dst)
            if sha(f) != sha(dst):
                raise CheckFailed(f'copy of {f.name} differs')
            copied[f.name] = f.stat().st_size
    for im in out_js.get('images', []):
        uri = im.get('uri', '')
        if uri and not uri.startswith('data:') and not (out_dir / uri).is_file() and not (src.parent / uri).is_file():
            raise CheckFailed(f'image {uri} is missing beside the source')
    data = glb_bytes(out_js, out_blob)
    tmp = out_dir / (src.name + '.tmp')
    tmp.write_bytes(data)
    os.replace(tmp, out_dir / src.name)
    chk_js, chk_blob = read_glb(out_dir / src.name)
    verify(js, blob, chk_js, chk_blob, replaced, done, before)
    prim_rows = []
    for mi, mesh in enumerate(js['meshes']):
        for pi, p in enumerate(mesh['primitives']):
            prim_rows.append({'mesh': mi, 'mesh_name': mesh.get('name'), 'prim': pi, 'material': material_name(js, p),
                              'tris_before': tri_count(js, p), 'tris_after': tri_count(out_js, out_js['meshes'][mi]['primitives'][pi]),
                              'verts_before': js['accessors'][p['attributes']['POSITION']]['count'],
                              'verts_after': out_js['accessors'][p['attributes']['POSITION']]['count']})
    rep = {'source': str(src), 'out': str(out_dir / src.name), 'hull_cap': hull_cap, 'inside_ratio': inside_ratio,
           'bytes_before': src.stat().st_size, 'bytes_after': len(data),
           'tris_before': sum(r['tris_before'] for r in prim_rows), 'tris_after': sum(r['tris_after'] for r in prim_rows),
           'ship_bbox_delta_frac': ship_delta, 'decimated': rows, 'primitives': prim_rows,
           'health_before': {f'{k[0]}:{k[1]}': v for k, v in before.items()},
           'health_after': {f'{k[0]}:{k[1]}': v for k, v in health.items()},
           'copied_unchanged': copied, 'frozen_json_identical': True}
    if report:
        Path(report).write_text(json.dumps(rep, indent=1), encoding='utf-8')
    log(f'[decimate] {src.name}: {rep["tris_before"]} -> {rep["tris_after"]} tris, '
        f'{rep["bytes_before"] / 1e6:.1f} -> {rep["bytes_after"] / 1e6:.1f} MB, frozen JSON identical, verify PASS')
    return rep


def main(argv):
    ap = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    ap.add_argument('src', help='the source CODE.glb (read only)')
    ap.add_argument('--out', required=True, help='a new folder for CODE.glb and its copied siblings')
    ap.add_argument('--hull-cap', type=int, default=250000)
    ap.add_argument('--inside-ratio', type=float, default=0.0, help='0 keeps interiors untouched (default)')
    ap.add_argument('--report', default='')
    a = ap.parse_args(argv)
    if bpy is None:
        sys.exit('decimate_hull_glb.py needs Blender: blender -b --factory-startup -P decimate_hull_glb.py -- ...')
    try:
        decimate_file(a.src, a.out, a.hull_cap, a.inside_ratio, a.report or str(Path(a.out) / 'decimate_report.json'))
    except CheckFailed as e:
        print(f'[decimate] FAIL: {e}')
        sys.exit(1)


if __name__ == '__main__':
    main(sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else sys.argv[1:])
