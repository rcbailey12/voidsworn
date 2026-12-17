"""Decimate an over-dense hull surface in a stage 7 ship glb, keeping every other byte (issue 4043 pass 3B).

  Decimate (Blender 4.5, headless):
    blender -b --factory-startup --python-exit-code 1 -P tools/recipe/decimate_hull_glb.py -- SRC/CODE.glb --out OUT_DIR
        --hull-cap N [--inside-ratio 0] [--report OUT_DIR/decimate_report.json]
  Plan or check (plain Python with numpy, no Blender):
    python tools/recipe/decimate_hull_glb.py SRC/CODE.glb --dry-run --hull-cap N
    python tools/recipe/decimate_hull_glb.py --verify-only SRC/CODE.glb OUT_DIR/CODE.glb

Policy. RULEBOOK 3.9 (R553): no ship has a triangle budget or target, so --hull-cap has no default. N is the number an
issue brief names for one ship and one measured reason (issue 4043: I15_11's blown-glass net, ithar_GP1.py NET 0.022,
leaves 2.43M triangles on I15_11_hull, a fifth of the fleet's triangles in one 116 MB file). The output is a staging
folder for Ryan's side-by-side look sign-off. The tool only reads the source; it never writes into the source folder, a
folder inside it, a folder that is not new or empty, or anywhere inside a Godot project.

What it does, and only this:
  * picks each hull surface (material <CODE>_hull or extras.hull_surface, never an interior) over --hull-cap, plus each
    interior primitive at --inside-ratio when that is above 0;
  * refuses the whole file when it carries voidsworn_destruct v2 (its per-surface triangle ranges and TEXCOORD_2 segment
    labels would go stale), a geometry-compression extension, more than one buffer, an embedded image or an image URI
    that is not a plain sibling name or a canonical ../shared_inside/ name; skips, and reports, a picked primitive that is
    skinned, morphed, interleaved, sparse, shares storage, or carries anything but float POSITION, NORMAL and TEXCOORD_n
    plus COLOR_n;
  * welds it by position (signed zeros equal), collapse-decimates it in Blender with every TEXCOORD and a normal key as
    UV layers (the collapse will not merge across their seams) and its rim and non-manifold vertices weighted to collapse
    last, interpolates NORMAL, TEXCOORD and COLOR per corner, and writes the result back into the same accessor slots;
  * rebuilds the binary chunk with every other buffer view copied byte for byte.
verify() then proves the glTF JSON outside accessors, bufferViews and buffers is identical (nodes hp_*, turret_*, iris_*,
extras with voidsworn_destruct and interior_map_means, materials, image URIs, skins), every other buffer view is identical
byte for byte, every accessor obeys glTF 2.0 alignment and bounds without reading padding, and each rewritten primitive is
healthy: finite, matching vertex attribute counts, indices in range, no degenerate triangles, unit normals, true min and max,
no unused vertex, UVs inside their old bounds without collapsing non-degenerate spans, every rim and junction point kept bit
for bit, the exact face-incidence count of every open and non-manifold edge, inside 0.5 percent of the ship's box; under
Blender also mesh.validate() and two-way vertex-plus-face surface deviation. Every write destination (the output glb,
--report, sibling copies and ../shared_inside/ copies) is validated before writing so nothing collides with source inputs,
overwrites a different file or enters a Godot project. Writes are atomic.

Self-test: python tools/recipe/decimate_hull_glb_selftest.py (pure checks), or run it under Blender for the full
end-to-end decimation as well.
"""
import argparse
from collections import Counter
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import struct
import sys
import tempfile
import time

import numpy as np

try:
    import bpy
    from mathutils.bvhtree import BVHTree
except ImportError:  # the plan, rebuild and verify parts still run without Blender
    bpy = None

CTYPE = {5120: 'i1', 5121: 'u1', 5122: '<i2', 5123: '<u2', 5125: '<u4', 5126: '<f4'}
NCOMP = {'SCALAR': 1, 'VEC2': 2, 'VEC3': 3, 'VEC4': 4, 'MAT2': 4, 'MAT3': 9, 'MAT4': 16}
INSIDE_TAG = '_inside_'
MIN_HULL_CAP = 5         # int(5 * CAP_FILL) == 4, the smallest closed 3D surface; rejects tiny caps that round to 0
INSIDE_MIN_TRIS = 2000   # --inside-ratio leaves smaller interior primitives alone
CAP_FILL = 0.96          # aim under the cap so one pass lands inside it
BBOX_TOL = 0.005         # 0.5 percent of the ship's longest side
DEV_TOL = 0.005          # p99 surface deviation, both ways, as a share of the ship's longest side (Blender only)
UV_SPAN_MIN_FRAC = 0.01  # keep at least 1 percent of a non-degenerate UV axis span (catches collapse to all-zero)
FROZEN_KEYS = ('accessors', 'bufferViews', 'buffers')
PIN_FACTOR = 1000.0      # Blender's vertex group factor: an edge touching a pinned vertex costs this times its length
DESTRUCT_LABEL = 'TEXCOORD_2'
GEOMETRY_EXTENSIONS = {
    'KHR_draco_mesh_compression', 'EXT_meshopt_compression', 'KHR_meshopt_compression', 'KHR_mesh_quantization',
}
SHARED_URI = re.compile(r'\.\./shared_inside/(shared_inside_[a-z0-9_]+_[0-9a-fA-F]{8}_[a-z]+\.(?:jpg|png))')
LOCAL_URI = re.compile(r'[A-Za-z0-9_.-]+')


class CheckFailed(Exception):
    pass


# ------------------------------------------------------------------------------------------------ glb reading and writing

def read_glb(path):
    """(json, binary chunk) of a glTF 2 glb, refusing anything this tool could not rewrite exactly."""
    b = Path(path).read_bytes()
    if len(b) < 20:
        raise CheckFailed(f'not a glb (too short): {path}')
    magic, ver, total = struct.unpack_from('<4sII', b, 0)
    if magic != b'glTF' or ver != 2:
        raise CheckFailed(f'not a glTF 2 glb: {path}')
    if total != len(b) or total % 4:
        raise CheckFailed(f'glb length {total} does not match the file ({len(b)} bytes) or is not 4-byte aligned: {path}')
    off, js, blob, kinds = 12, None, b'', []
    while off < total:
        if off + 8 > total:
            raise CheckFailed(f'truncated chunk header at byte {off}: {path}')
        n, kind = struct.unpack_from('<I4s', b, off)
        if n % 4 or off + 8 + n > total:
            raise CheckFailed(f'chunk {kind!r} of {n} bytes is misaligned or runs past the file: {path}')
        data = b[off + 8:off + 8 + n]
        off += 8 + n
        if kind == b'JSON' and not kinds:
            js = json.loads(data.decode('utf-8'))
        elif kind == b'BIN\0' and kinds == [b'JSON']:
            blob = data
        else:
            raise CheckFailed(f'unexpected chunk {kind!r} after {kinds} (a glb is one JSON chunk, then at most one BIN): {path}')
        kinds.append(kind)
    if js is None:
        raise CheckFailed(f'no JSON chunk: {path}')
    bufs = js.get('buffers', [])
    if bufs:
        bl = bufs[0].get('byteLength') if isinstance(bufs[0], dict) else None
        if (len(bufs) != 1 or 'uri' in bufs[0] or not isinstance(bl, int) or isinstance(bl, bool)
                or bl < 0 or not 0 <= len(blob) - bl < 4):
            raise CheckFailed(f'expected one embedded buffer that fills the BIN chunk: {path}')
    return js, blob


def glb_bytes(js, blob):
    j = json.dumps(js, ensure_ascii=False, separators=(',', ':'), allow_nan=False).encode('utf-8')
    j += b' ' * (-len(j) % 4)
    blob = bytes(blob) + b'\0' * (-len(blob) % 4)
    total = 12 + 8 + len(j) + (8 + len(blob) if blob else 0)
    out = struct.pack('<4sII', b'glTF', 2, total) + struct.pack('<I4s', len(j), b'JSON') + j
    if blob:
        out += struct.pack('<I4s', len(blob), b'BIN\0') + blob
    return out


def write_atomic(path, data):
    """Write bytes beside their final name, then rename over it: a crash never leaves a half file under that name."""
    path = Path(path)
    tmp = tempfile.NamedTemporaryFile(dir=path.parent, prefix='.' + path.name + '.', suffix='.tmp', delete=False)
    try:
        with tmp:
            tmp.write(data)
            tmp.flush()
            os.fsync(tmp.fileno())
        os.replace(tmp.name, path)
    finally:
        Path(tmp.name).unlink(missing_ok=True)


def sha(path):
    h = hashlib.sha256()
    with open(path, 'rb') as f:
        for chunk in iter(lambda: f.read(1 << 20), b''):
            h.update(chunk)
    return h.hexdigest()


def _is_int(v):
    return isinstance(v, int) and not isinstance(v, bool)


def view_bytes(js, blob, vi):
    bufs = js.get('buffers', [])
    if len(bufs) != 1:
        raise CheckFailed('expected one embedded buffer')
    buf_len = bufs[0].get('byteLength') if isinstance(bufs[0], dict) else None
    if not _is_int(buf_len) or buf_len < 0 or buf_len > len(blob):
        raise CheckFailed('buffer byteLength is outside the binary chunk')
    views = js.get('bufferViews', [])
    if not _is_int(vi) or not 0 <= vi < len(views):
        raise CheckFailed(f'buffer view {vi} does not exist')
    v = views[vi]
    s = v.get('byteOffset', 0)
    bl = v.get('byteLength')
    if v.get('buffer', 0) != 0 or not _is_int(s) or s < 0 or not _is_int(bl) or bl < 0 or s + bl > buf_len:
        raise CheckFailed(f'buffer view {vi} is not inside the buffer')
    return blob[s:s + bl]


def read_accessor(js, blob, i):
    """The accessor as a numpy array of its stored type, shape (count, ncomp), enforcing glTF 2.0 alignment and bounds."""
    accs = js.get('accessors', [])
    if not _is_int(i) or not 0 <= i < len(accs):
        raise CheckFailed(f'accessor {i} does not exist')
    a = accs[i]
    if 'sparse' in a or 'bufferView' not in a:
        raise CheckFailed(f'accessor {i} is sparse or has no buffer view')
    if a.get('type') not in NCOMP or a.get('componentType') not in CTYPE:
        raise CheckFailed(f'accessor {i} has unsupported type or componentType')
    n, dt = NCOMP[a['type']], np.dtype(CTYPE[a['componentType']])
    comp_size, size = dt.itemsize, n * dt.itemsize
    vi = a['bufferView']
    raw = view_bytes(js, blob, vi)
    bv = js['bufferViews'][vi]
    bv_off = bv.get('byteOffset', 0)
    off = a.get('byteOffset', 0)
    count = a.get('count')
    if not _is_int(off) or off < 0:
        raise CheckFailed(f'accessor {i} has invalid byteOffset {off!r}')
    if not _is_int(count) or count < 0:
        raise CheckFailed(f'accessor {i} has invalid count {count!r}')
    if off % comp_size != 0:
        raise CheckFailed(f'accessor {i} byteOffset {off} is misaligned for component size {comp_size}')
    if (bv_off + off) % comp_size != 0:
        raise CheckFailed(f'accessor {i} effective byteOffset {bv_off + off} is misaligned for component size {comp_size}')
    if 'byteStride' in bv:
        stride = bv['byteStride']
        if not _is_int(stride) or stride < size or stride < 4 or stride > 252 or stride % 4 != 0 or stride % comp_size != 0:
            raise CheckFailed(f'accessor {i} bufferView byteStride {stride!r} is invalid for element size {size}')
    else:
        stride = size
    if count == 0:
        if off > len(raw):
            raise CheckFailed(f'accessor {i} byteOffset {off} runs past its buffer view ({len(raw)})')
        return np.zeros((0, n), dt)
    end = off + (count - 1) * stride + size
    if end > len(raw):
        raise CheckFailed(f'accessor {i} runs past its buffer view ({end} > {len(raw)})')
    if stride == size:
        return np.frombuffer(raw, dt, count * n, off).reshape(count, n)
    rows = np.lib.stride_tricks.as_strided(np.frombuffer(raw, np.uint8, len(raw) - off, off), (count, size), (stride, 1))
    return np.ascontiguousarray(rows).view(dt).reshape(count, n)


def to_float(js, i, arr):
    if not js['accessors'][i].get('normalized'):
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
    if 'indices' in prim:
        return js['accessors'][prim['indices']]['count'] // 3
    pos = prim.get('attributes', {}).get('POSITION')
    return js['accessors'][pos]['count'] // 3 if pos is not None else 0


def material_name(js, prim):
    m = prim.get('material')
    return js['materials'][m].get('name', f'material_{m}') if m is not None else '(none)'


# ------------------------------------------------------------------------------------------------ welding and edges

def weld(P):
    """(unique positions as float32, inverse map), comparing exact bits with -0.0 and +0.0 as one point."""
    c = np.ascontiguousarray(P, np.float32) + np.float32(0)
    _, first, inv = np.unique(c.view('V12').ravel(), return_index=True, return_inverse=True)
    return c[first], inv.ravel()


def distinct(T):
    """Mask of triangles whose three corners are different vertices."""
    return (T[:, 0] != T[:, 1]) & (T[:, 1] != T[:, 2]) & (T[:, 0] != T[:, 2])


def welded_tris(P, I):
    """(welded positions, welded triangles, mask of the welded triangles without a repeated corner)."""
    up, inv = weld(P)
    T = inv[np.asarray(I, np.int64).reshape(-1, 3)]
    return up, T, distinct(T)


def edge_facts(up, T):
    """Welded vertex ids on open (one face) or non-manifold (three or more faces) edges, those edges mapped to their
    exact face incidence count ({position_pair_bytes: count} for all c != 2), and the open and non-manifold edge counts.
    Pairs are ordered by welded id, which np.unique sorts by the position bytes, so two meshes give the same key for the
    same edge."""
    if not len(T):
        return np.zeros(0, np.int64), {}, 0, 0
    e = np.sort(np.r_[T[:, [0, 1]], T[:, [1, 2]], T[:, [2, 0]]], axis=1).astype(np.int64)
    ue, c = np.unique(e[:, 0] * len(up) + e[:, 1], return_counts=True)
    mask = c != 2
    bad = np.stack([ue[mask] // len(up), ue[mask] % len(up)], axis=1)
    bad_c = c[mask]
    raw_keys = np.ascontiguousarray(np.c_[up[bad[:, 0]], up[bad[:, 1]]]).view('V24').ravel().tolist()
    edge_counts = dict(zip(raw_keys, bad_c.tolist()))
    return np.unique(bad.ravel()), edge_counts, int((c == 1).sum()), int((c > 2).sum())


# ------------------------------------------------------------------------------------------------ the plan

def destruct_blocks(js):
    for n in js.get('nodes', []):
        vd = (n.get('extras') or {}).get('voidsworn_destruct')
        if isinstance(vd, dict):
            yield vd


def image_uris(js):
    """[(uri, 'local' or 'shared')]; raises for an embedded image or any other URI form (never joins a stray path)."""
    out = []
    for i, im in enumerate(js.get('images', [])):
        uri = im.get('uri', '')
        if 'bufferView' in im or not uri or uri.startswith('data:'):
            raise CheckFailed(f'image {i} is embedded or has no URI')
        if SHARED_URI.fullmatch(uri):
            out.append((uri, 'shared'))
        elif LOCAL_URI.fullmatch(uri) and uri not in ('.', '..') and not uri.lower().endswith('.glb'):
            out.append((uri, 'local'))
        else:
            raise CheckFailed(f'image URI {uri!r} is neither a sibling file name nor ../shared_inside/<canonical name>')
    return out


def refuse_file(js):
    """Why this tool refuses the whole glb, or ''."""
    if any('v2' in vd for vd in destruct_blocks(js)):
        return 'carries voidsworn_destruct v2 (its per-surface triangle ranges and TEXCOORD_2 labels would go stale)'
    geo = GEOMETRY_EXTENSIONS & set(js.get('extensionsUsed', []) + js.get('extensionsRequired', []))
    if geo:
        return f'uses the geometry extension {sorted(geo)}'
    if len(js.get('buffers', [])) != 1:
        return 'does not have exactly one buffer'
    try:
        image_uris(js)
    except CheckFailed as e:
        return f'has an unusable image ({e})'
    return ''


def role(js, prim, inside):
    m = prim.get('material')
    mat = js['materials'][m] if m is not None else {}
    name = str(mat.get('name', ''))
    ex = mat.get('extras') if isinstance(mat.get('extras'), dict) else {}
    if name in inside or INSIDE_TAG in name or ex.get('ps_inside'):
        return 'interior'
    if name.endswith('_hull') or ex.get('hull_surface'):
        return 'hull'
    return 'other'


def storage_refs(js):
    """(uses of each accessor by primitives, morph targets, skins and animations; accessors and images on each view)."""
    acc, view = Counter(), Counter()
    for m in js.get('meshes', []):
        for p in m['primitives']:
            acc.update(p.get('attributes', {}).values())
            if 'indices' in p:
                acc[p['indices']] += 1
            for t in p.get('targets', []):
                acc.update(t.values())
    for s in js.get('skins', []):
        if 'inverseBindMatrices' in s:
            acc[s['inverseBindMatrices']] += 1
    for an in js.get('animations', []):
        for s in an.get('samplers', []):
            acc.update(s[k] for k in ('input', 'output') if k in s)
    for a in js.get('accessors', []):
        if 'bufferView' in a:
            view[a['bufferView']] += 1
        for part in ('indices', 'values'):
            bv = ((a.get('sparse') or {}).get(part) or {}).get('bufferView')
            if bv is not None:
                view[bv] += 1
    view.update(im['bufferView'] for im in js.get('images', []) if 'bufferView' in im)
    return acc, view


def refuse_reason(js, mi, prim, skinned, refs):
    """Why this primitive cannot be rewritten in place, or ''."""
    attrs = prim.get('attributes', {})
    if prim.get('mode', 4) != 4:
        return 'is not a triangle list'
    if 'indices' not in prim or 'POSITION' not in attrs or 'NORMAL' not in attrs:
        return 'has no indices, POSITION or NORMAL'
    if prim.get('targets'):
        return 'has morph targets'
    if mi in skinned or any(k.startswith(('JOINTS_', 'WEIGHTS_')) for k in attrs):
        return 'is skinned'
    if DESTRUCT_LABEL in attrs:
        return 'carries TEXCOORD_2, the destruct v2 segment label'
    if prim.get('extensions'):
        return 'has primitive extensions'
    for k, v in attrs.items():
        a = js['accessors'][v]
        ct, kind, norm = a['componentType'], a['type'], bool(a.get('normalized'))
        if k in ('POSITION', 'NORMAL') or k.startswith('TEXCOORD_'):
            want = 'VEC2' if k.startswith('TEXCOORD_') else 'VEC3'
            if ct != 5126 or kind != want or norm:
                return f'{k} is not float {want}'
        elif k.startswith('COLOR_'):
            if kind not in ('VEC3', 'VEC4') or not ((ct == 5126 and not norm) or (ct in (5121, 5123) and norm)):
                return f'{k} is not float or normalized unsigned'
        else:
            return f'carries attribute {k} (not interpolated by this tool)'
    ia = js['accessors'][prim['indices']]
    if ia['componentType'] not in (5121, 5123, 5125) or ia['type'] != 'SCALAR':
        return 'its indices are not unsigned scalars'
    acc, view = refs
    for v in list(attrs.values()) + [prim['indices']]:
        a = js['accessors'][v]
        if 'sparse' in a or 'bufferView' not in a:
            return 'has a sparse or view-less accessor'
        if acc[v] != 1:
            return 'shares an accessor with another primitive, skin or animation'
        if view[a['bufferView']] != 1:
            return 'shares a buffer view'
        if 'byteStride' in js['bufferViews'][a['bufferView']]:
            return 'has an interleaved buffer view'
    return ''


def plan(js, hull_cap, inside_ratio=0.0):
    """One row per primitive: what this run does to it. Raises CheckFailed for a glb this tool refuses."""
    if not _is_int(hull_cap) or hull_cap < MIN_HULL_CAP:
        raise CheckFailed(f'--hull-cap must be an integer of at least {MIN_HULL_CAP} (got {hull_cap!r})')
    if not (isinstance(inside_ratio, (int, float)) and not isinstance(inside_ratio, bool) and 0 <= inside_ratio < 1):
        raise CheckFailed(f'--inside-ratio must be at least 0 and below 1 (got {inside_ratio!r})')
    bad = refuse_file(js)
    if bad:
        raise CheckFailed('refused: the glb ' + bad)
    inside = {str(m) for vd in destruct_blocks(js) for m in vd.get('interior_materials', [])}
    skinned = {n['mesh'] for n in js.get('nodes', []) if 'skin' in n and 'mesh' in n}
    refs = storage_refs(js)
    rows = []
    for mi, mesh in enumerate(js.get('meshes', [])):
        for pi, p in enumerate(mesh['primitives']):
            r, tris = role(js, p, inside), tri_count(js, p)
            pos = p.get('attributes', {}).get('POSITION')
            row = {'mesh': mi, 'mesh_name': mesh.get('name'), 'prim': pi, 'material': material_name(js, p), 'role': r,
                   'tris': tris, 'verts': js['accessors'][pos]['count'] if pos is not None else 0,
                   'target_tris': None, 'why': '', 'skip': ''}
            target = None
            if r == 'hull' and tris > hull_cap:
                target, why = int(hull_cap * CAP_FILL), f'hull over the {hull_cap} cap'
                if target < 1:
                    raise CheckFailed(f'--hull-cap {hull_cap} rounds target triangles to 0')
            elif r == 'interior' and inside_ratio > 0 and tris > INSIDE_MIN_TRIS:
                target, why = max(1000, int(tris * inside_ratio)), f'interior at ratio {inside_ratio}'
            elif r == 'other' and tris > hull_cap:
                row['why'] = 'over the cap but not a hull surface: kept'
            if target is not None:
                row['skip'] = refuse_reason(js, mi, p, skinned, refs)
                if not row['skip']:
                    row['target_tris'], row['why'] = target, why
            rows.append(row)
    return rows


# ------------------------------------------------------------------------------------------------ decimation (Blender)

def blender_collapse(up, tris, corner_uv, corner_float, target, pinned):
    """Collapse-decimate one welded triangle mesh in Blender.

    up (n,3) welded positions, tris (t,3) ids into up, corner_uv {name: (t*3,2)} seam-guarded UV layers, corner_float
    {name: (t*3,k)} interpolated, not guarded, pinned welded ids to collapse last. Returns positions (m,3), corner vertex
    ids (c,), corner layers by name (c,k), the triangle count and the ratio used. Corners come in triangle order.
    """
    me = bpy.data.meshes.new('dec_src')
    ob = None
    try:
        me.vertices.add(len(up))
        me.vertices.foreach_set('co', up.astype(np.float32).ravel())
        me.loops.add(tris.size)
        me.loops.foreach_set('vertex_index', tris.ravel().astype(np.int32))
        me.polygons.add(len(tris))
        me.polygons.foreach_set('loop_start', np.arange(0, tris.size, 3, dtype=np.int32))
        me.update(calc_edges=True)
        for name, arr in corner_uv.items():
            me.uv_layers.new(name=name).data.foreach_set('uv', arr.astype(np.float32).ravel())
        for name, arr in corner_float.items():
            kind, field = ('FLOAT_VECTOR', 'vector') if arr.shape[1] == 3 else ('FLOAT_COLOR', 'color')
            a = arr if kind == 'FLOAT_VECTOR' or arr.shape[1] == 4 else np.c_[arr, np.ones((len(arr), 4 - arr.shape[1]))]
            me.attributes.new(name, kind, 'CORNER').data.foreach_set(field, a.astype(np.float32).ravel())
        ob = bpy.data.objects.new('dec_src', me)
        bpy.context.scene.collection.objects.link(ob)
        mod = ob.modifiers.new('dec', 'DECIMATE')
        mod.decimate_type = 'COLLAPSE'
        mod.use_collapse_triangulate = True
        if len(pinned):
            # Rims and non-manifold junctions meet other primitives (I15_11_inside_0 and _inside_skin share all 456 rim
            # points). A vertex off them weighs 1 and adds no cost; an edge touching a weight-0 vertex costs PIN_FACTOR
            # times its length more, so it collapses last. verify() then demands every pinned point back, bit for bit.
            vg = ob.vertex_groups.new(name='free')
            free = np.ones(len(up), bool)
            free[pinned] = False
            vg.add(np.flatnonzero(free).tolist(), 1.0, 'REPLACE')
            mod.vertex_group = 'free'
            mod.vertex_group_factor = PIN_FACTOR
        ratio = min(1.0, target / len(tris))
        if target < 1 or ratio <= 0.0:
            raise CheckFailed(f'invalid decimation target {target} for {len(tris)} triangles')
        for attempt in range(3):
            mod.ratio = ratio
            ev = ob.evaluated_get(bpy.context.evaluated_depsgraph_get())
            m2 = ev.to_mesh()
            nt = len(m2.polygons)
            if nt == 0:
                ev.to_mesh_clear()
                raise CheckFailed(f'decimation collapsed the primitive to 0 triangles (target {target})')
            if nt <= target * 1.02 or attempt == 2:
                break
            ev.to_mesh_clear()
            ratio *= target / nt
        try:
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
        finally:
            ev.to_mesh_clear()
        return co.reshape(-1, 3).astype(np.float64), lv[order], out, nt, ratio
    finally:
        if ob is not None:
            bpy.data.objects.remove(ob)
        bpy.data.meshes.remove(me)


def weld_corners(vid, layers, keys):
    """Merge corners into glTF vertices. Corners of one decimated vertex become one glTF vertex when every key layer is
    bit-identical (the UV layers the collapse keeps contiguous); the other layers are averaged over the merged corners."""
    cols = [vid.astype(np.int64)[:, None]]
    for k in keys:
        vals = np.ascontiguousarray(layers[k], np.float32) + np.float32(0)
        cols.append(vals.view(np.int32).astype(np.int64))
    uniq, first, inv = np.unique(np.concatenate(cols, axis=1), axis=0, return_index=True, return_inverse=True)
    inv = inv.ravel()
    cnt = np.bincount(inv, minlength=len(uniq)).astype(np.float64)[:, None]
    merged = {}
    for name, arr in layers.items():
        if name in keys:
            merged[name] = arr[first].astype(np.float64)
        else:
            acc = np.zeros((len(uniq), arr.shape[1]))
            np.add.at(acc, inv, arr.astype(np.float64))
            merged[name] = acc / cnt
    return vid[first], inv, merged


def decimate_prim(js, blob, p, target, decimator):
    """{accessor index: new array} for one primitive, plus its run facts."""
    attrs = p['attributes']
    P = read_accessor(js, blob, attrs['POSITION'])
    for k, v in attrs.items():
        if k != 'POSITION':
            arr = read_accessor(js, blob, v)
            if len(arr) != len(P):
                raise CheckFailed(f'source attribute {k} count {len(arr)} does not match POSITION count {len(P)}')
    I = read_accessor(js, blob, p['indices']).ravel().astype(np.int64)
    if len(I) % 3 or (len(I) and (I.min() < 0 or I.max() >= len(P))):
        raise CheckFailed('source indices are not whole triangles inside the vertex range')
    up, W, ok = welded_tris(P, I)        # a source triangle with a repeated welded corner is not a face: leave it out
    tris, corners = W[ok], I.reshape(-1, 3)[ok].ravel()
    Nn = read_accessor(js, blob, attrs['NORMAL']).astype(np.float64)
    uv = {k: read_accessor(js, blob, v).astype(np.float64)[corners] for k, v in attrs.items() if k.startswith('TEXCOORD_')}
    n_c = Nn[corners]
    uv['_nkey0'] = n_c[:, :2]            # crease guard: preserve all 3 normal components (nx, ny) and (nz, 0)
    uv['_nkey1'] = np.column_stack((n_c[:, 2], np.zeros(len(n_c), np.float64)))
    floats = {'NORMAL': n_c}
    for k, v in attrs.items():
        if k.startswith('COLOR_'):
            floats[k] = to_float(js, v, read_accessor(js, blob, v))[corners]
    pinned = edge_facts(up, tris)[0]
    co, vid, layers, nt, ratio = decimator(up.astype(np.float64), tris, uv, floats, target, pinned)
    gv, inv, merged = weld_corners(vid, layers, sorted(uv))
    T = inv.reshape(-1, 3)
    Pn = co[gv]
    area = np.linalg.norm(np.cross(Pn[T[:, 1]] - Pn[T[:, 0]], Pn[T[:, 2]] - Pn[T[:, 0]]), axis=1) / 2
    keep = distinct(T) & (area >= 1e-14)
    if not keep.any():
        raise CheckFailed('decimation left no non-degenerate triangles')
    used, T = np.unique(T[keep].ravel(), return_inverse=True)   # drop collapsed triangles and vertices only they used
    T = T.reshape(-1, 3)
    Pn, merged = Pn[used], {k: v[used] for k, v in merged.items()}
    nrm = merged['NORMAL']
    nl = np.linalg.norm(nrm, axis=1, keepdims=True)
    nrm = np.where(nl > 1e-12, nrm / np.maximum(nl, 1e-12), 0)
    if (nl <= 1e-12).any():   # a corner whose interpolated normal vanished takes its welded neighbours' face normal
        fn = np.cross(Pn[T[:, 1]] - Pn[T[:, 0]], Pn[T[:, 2]] - Pn[T[:, 0]])
        acc = np.zeros_like(Pn)
        for c in range(3):
            np.add.at(acc, T[:, c], fn)
        nrm = np.where(nl > 1e-12, nrm, acc / np.maximum(np.linalg.norm(acc, axis=1, keepdims=True), 1e-12))
    idx_dt = np.dtype(CTYPE[js['accessors'][p['indices']]['componentType']])
    if len(Pn) > np.iinfo(idx_dt).max:
        raise CheckFailed(f'{len(Pn)} vertices overflow the {idx_dt} index type')
    new = {attrs['POSITION']: Pn.astype(np.float32), attrs['NORMAL']: nrm.astype(np.float32),
           p['indices']: T.reshape(-1, 1).astype(idx_dt)}
    for k, v in attrs.items():
        if k.startswith('TEXCOORD_'):
            new[v] = merged[k].astype(np.float32)
        elif k.startswith('COLOR_'):
            new[v] = from_float(js, v, merged[k])
    return new, {'welded_in': len(up), 'source_degenerate_dropped': int((~ok).sum()), 'decimator_tris': nt,
                 'ratio': ratio, 'dropped_degenerate': int((~keep).sum()), 'pinned_points': len(pinned)}


# ------------------------------------------------------------------------------------------------ rebuild

def rebuild(js, blob, new_data):
    """new_data {accessor index: array of the stored dtype, shape (count, ncomp)}. Returns a new (js, blob): only the
    replaced accessors' count, min and max, the buffer views' offsets and lengths and the buffer length change."""
    out = json.loads(json.dumps(js))
    view_of = {}
    for ai, arr in new_data.items():
        a = out['accessors'][ai]
        if np.dtype(CTYPE[a['componentType']]) != arr.dtype or arr.ndim != 2 or NCOMP[a['type']] != arr.shape[1]:
            raise CheckFailed(f'accessor {ai} replacement changes its type')
        a['count'] = int(arr.shape[0])
        a.pop('byteOffset', None)
        if 'min' in a or 'max' in a:
            if len(arr) == 0:
                raise CheckFailed(f'accessor {ai} replacement is empty')
            lo, hi = arr.min(axis=0).tolist(), arr.max(axis=0).tolist()
            a['min'], a['max'] = lo, hi
        view_of[a['bufferView']] = np.ascontiguousarray(arr).tobytes()
    parts, off = [], 0
    for vi, bv in enumerate(out['bufferViews']):
        data = view_of[vi] if vi in view_of else view_bytes(js, blob, vi)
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


def _without(d, keys):
    return {k: v for k, v in d.items() if k not in keys}


def ship_extent(js):
    lo, hi = np.full(3, np.inf), np.full(3, -np.inf)
    for m in js['meshes']:
        for p in m['primitives']:
            a = js['accessors'][p['attributes']['POSITION']]
            lo, hi = np.minimum(lo, a['min']), np.maximum(hi, a['max'])
    return lo, hi


def prim_health(js, blob, prim):
    """(report-ready health of one primitive, its open and non-manifold facts for verify)."""
    attrs = prim['attributes']
    P = read_accessor(js, blob, attrs['POSITION']).astype(np.float64)
    attr_arrays = {'POSITION': P}
    for k, v in attrs.items():
        if k == 'POSITION':
            continue
        arr = read_accessor(js, blob, v).astype(np.float64)
        if len(arr) != len(P):
            raise CheckFailed(f'attribute {k} count {len(arr)} does not match POSITION count {len(P)}')
        attr_arrays[k] = arr
    I = read_accessor(js, blob, prim['indices']).ravel().astype(np.int64)
    h = {'tris': len(I) // 3, 'verts': len(P)}
    h['nonfinite'] = int(sum((~np.isfinite(arr)).sum() for arr in attr_arrays.values()))
    h['index_out_of_range'] = int(((I < 0) | (I >= len(P))).sum()) + (len(I) % 3)
    T = np.clip(I[:len(I) // 3 * 3], 0, max(len(P) - 1, 0)).reshape(-1, 3) if len(P) else np.zeros((0, 3), np.int64)
    h['repeated_index_tris'] = int((~distinct(T)).sum())
    h['unused_verts'] = int(len(P) - len(np.unique(T))) if len(P) else 0
    area = np.linalg.norm(np.cross(P[T[:, 1]] - P[T[:, 0]], P[T[:, 2]] - P[T[:, 0]]), axis=1) / 2 if len(T) else np.zeros(0)
    h['zero_area_tris'] = int((~(area >= 1e-14)).sum())
    h['area'] = float(np.nansum(area))
    nl = np.linalg.norm(attr_arrays['NORMAL'], axis=1) if len(P) else np.zeros(0)
    h['bad_normals'] = int((~(np.abs(nl - 1) <= 1e-3)).sum())
    a = js['accessors'][attrs['POSITION']]
    if 'min' not in a or 'max' not in a or len(a['min']) != 3 or len(a['max']) != 3:
        raise CheckFailed('POSITION accessor is missing 3-component min/max')
    h['bbox'] = [a['min'], a['max']]
    h['minmax_wrong'] = int(len(P) > 0 and not (np.array_equal(np.float32(a['min']), P.min(axis=0).astype(np.float32)) and
                                               np.array_equal(np.float32(a['max']), P.max(axis=0).astype(np.float32))))
    h['uv_bounds'] = {}
    for k in sorted(attrs):
        if k.startswith('TEXCOORD_') and len(P):
            uv = attr_arrays[k]
            h['uv_bounds'][k] = [uv.min(axis=0).tolist(), uv.max(axis=0).tolist()]
    up, WT, ok = welded_tris(P, T) if len(T) else (np.zeros((0, 3), np.float32), np.zeros((0, 3), np.int64), np.zeros(0, bool))
    pinned, keys, h['open_edges'], h['nonmanifold_edges'] = edge_facts(up, WT[ok])
    h['welded_verts'] = len(up)
    h['pinned_points'] = len(pinned)
    return h, (set(up[pinned].view('V12').ravel().tolist()), keys)


def _bvh(P, T):
    """A Blender BVH tree over one triangle mesh, built from a temporary mesh (fast foreach_set, no Python lists)."""
    me = bpy.data.meshes.new('dev_tmp')
    ob = bpy.data.objects.new('dev_tmp', me)
    try:
        me.vertices.add(len(P))
        me.vertices.foreach_set('co', np.asarray(P, np.float32).ravel())
        me.loops.add(T.size)
        me.loops.foreach_set('vertex_index', T.ravel().astype(np.int32))
        me.polygons.add(len(T))
        me.polygons.foreach_set('loop_start', np.arange(0, T.size, 3, dtype=np.int32))
        me.update(calc_edges=True)
        bpy.context.scene.collection.objects.link(ob)
        return BVHTree.FromObject(ob, bpy.context.evaluated_depsgraph_get())
    finally:
        bpy.data.objects.remove(ob)
        bpy.data.meshes.remove(me)


def surface_samples(P, T, samples=40000):
    """Deterministic sample points on (P, T): vertices, face centroids, and area-weighted triangle interior points."""
    P32 = np.asarray(P, np.float32)
    T = np.asarray(T, np.int64).reshape(-1, 3)
    if not len(P32):
        return np.zeros((0, 3), np.float64)
    rng = np.random.default_rng(4043)
    if not len(T):
        pick = rng.choice(len(P32), min(samples, len(P32)), replace=False, shuffle=False)
        return P32[pick].astype(np.float64)
    n_v = min(len(P32), max(1, samples // 4))
    n_c = min(len(T), max(1, samples // 4))
    n_a = min(max(0, samples - n_v - n_c), max(n_v + n_c, 1024))
    v_pts = P32 if n_v == len(P32) else P32[rng.choice(len(P32), n_v, replace=False, shuffle=False)]
    ct = T if n_c == len(T) else T[rng.choice(len(T), n_c, replace=False, shuffle=False)]
    c_pts = (P32[ct[:, 0]].astype(np.float64) + P32[ct[:, 1]] + P32[ct[:, 2]]) / 3.0
    parts = [v_pts.astype(np.float64), c_pts]
    if n_a > 0:
        areas = 0.5 * np.linalg.norm(np.cross(P32[T[:, 1]] - P32[T[:, 0]], P32[T[:, 2]] - P32[T[:, 0]]), axis=1)
        cdf = np.cumsum(areas, dtype=np.float64)
        total = float(cdf[-1])
        if total > 0.0:
            u = rng.uniform(0.0, total, size=n_a)
            tri_idx = np.minimum(np.searchsorted(cdf, u, side='right'), len(T) - 1)
            r1 = np.sqrt(rng.random(n_a))
            r2 = rng.random(n_a)
            t_pick = T[tri_idx]
            area_pts = ((1.0 - r1)[:, None] * P32[t_pick[:, 0]]
                        + (r1 * (1.0 - r2))[:, None] * P32[t_pick[:, 1]]
                        + (r1 * r2)[:, None] * P32[t_pick[:, 2]])
            parts.append(area_pts)
    return np.vstack(parts)


def _point_to_tris_dist(pts, P_to, T_to):
    """Exact Euclidean distance from each point in pts (M,3) to triangle mesh (P_to, T_to), pure numpy."""
    if not len(pts):
        return np.zeros(0, np.float64)
    if not len(T_to):
        return np.full(len(pts), np.inf, np.float64)
    A, B, C = P_to[T_to[:, 0]], P_to[T_to[:, 1]], P_to[T_to[:, 2]]
    best = np.full(len(pts), np.inf, np.float64)
    for j in range(len(T_to)):
        a, b, c = A[j], B[j], C[j]
        ab, ac = b - a, c - a
        ap = pts - a
        d1, d2 = ap @ ab, ap @ ac
        bp = pts - b
        d3, d4 = bp @ ab, bp @ ac
        cp = pts - c
        d5, d6 = cp @ ab, cp @ ac
        vc = d1 * d4 - d3 * d2
        vb = d5 * d2 - d1 * d6
        va = d3 * d6 - d5 * d4
        denom = va + vb + vc
        safe_d = np.where(np.abs(denom) > 1e-30, denom, 1.0)
        closest = a + (vb / safe_d)[:, None] * ab + (vc / safe_d)[:, None] * ac
        m_bc = (va <= 0) & ((d4 - d3) >= 0) & ((d5 - d6) >= 0)
        if m_bc.any():
            den = (d4 - d3) + (d5 - d6)
            w = np.where(den > 1e-30, (d4 - d3) / np.where(den > 1e-30, den, 1.0), 0.0)
            closest[m_bc] = b + w[m_bc, None] * (c - b)
        m_ac = (vb <= 0) & (d2 >= 0) & (d6 <= 0)
        if m_ac.any():
            den = d2 - d6
            w = np.where(den > 1e-30, d2 / np.where(den > 1e-30, den, 1.0), 0.0)
            closest[m_ac] = a + w[m_ac, None] * ac
        m_ab = (vc <= 0) & (d1 >= 0) & (d3 <= 0)
        if m_ab.any():
            den = d1 - d3
            v = np.where(den > 1e-30, d1 / np.where(den > 1e-30, den, 1.0), 0.0)
            closest[m_ab] = a + v[m_ab, None] * ab
        m_c = (d6 >= 0) & (d5 <= d6)
        if m_c.any():
            closest[m_c] = c
        m_b = (d3 >= 0) & (d4 <= d3)
        if m_b.any():
            closest[m_b] = b
        m_a = (d1 <= 0) & (d2 <= 0)
        if m_a.any():
            closest[m_a] = a
        best = np.minimum(best, np.sum((pts - closest) ** 2, axis=1))
    return np.sqrt(best)


def deviation(P_from, T_from, P_to, T_to, samples=40000):
    """Distances from vertex, centroid and area-weighted samples of (P_from, T_from) to surface (P_to, T_to)."""
    pts = surface_samples(P_from, T_from, samples=samples)
    if not len(pts):
        return np.zeros(0, np.float64)
    if bpy is not None:
        tree = _bvh(P_to, T_to)
        find = tree.find_nearest
        return np.fromiter((h[3] if h[0] is not None else np.inf for h in map(find, pts.tolist())),
                           dtype=np.float64, count=len(pts))
    return _point_to_tris_dist(pts, np.asarray(P_to, np.float64), np.asarray(T_to, np.int64).reshape(-1, 3))


def blender_validate(P, T):
    """True when Blender has nothing to repair in this triangle mesh (mesh.validate fixes and reports in one call)."""
    me = bpy.data.meshes.new('validate_tmp')
    try:
        me.vertices.add(len(P))
        me.vertices.foreach_set('co', np.asarray(P, np.float32).ravel())
        me.loops.add(T.size)
        me.loops.foreach_set('vertex_index', T.ravel().astype(np.int32))
        me.polygons.add(len(T))
        me.polygons.foreach_set('loop_start', np.arange(0, T.size, 3, dtype=np.int32))
        me.update(calc_edges=True)
        return not me.validate(verbose=False)
    finally:
        bpy.data.meshes.remove(me)


def verify(src_js, src_blob, out_js, out_blob, blender=None):
    """Raise CheckFailed unless the output keeps every frozen part of the source and each rewritten primitive is healthy.
    The rewritten primitives are found from the data, so --verify-only needs no record of the run. Returns the report."""
    blender = bpy is not None if blender is None else blender
    bad = refuse_file(src_js)
    if bad:
        raise CheckFailed('the source glb ' + bad)
    d = _diff(_strip(src_js), _strip(out_js))
    if d:
        raise CheckFailed('glTF JSON changed outside accessors and buffers: ' + d)
    if len(src_js['accessors']) != len(out_js['accessors']) or len(src_js['bufferViews']) != len(out_js['bufferViews']):
        raise CheckFailed('accessor or buffer view count changed')
    if len(out_js['buffers']) != 1 or not 0 <= len(out_blob) - out_js['buffers'][0]['byteLength'] < 4:
        raise CheckFailed('the buffer does not fill the binary chunk')
    inside = {str(m) for vd in destruct_blocks(src_js) for m in vd.get('interior_materials', [])}
    skinned = {n['mesh'] for n in src_js.get('nodes', []) if 'skin' in n and 'mesh' in n}
    refs = storage_refs(src_js)
    def same(i):
        a, b = src_js['accessors'][i], out_js['accessors'][i]
        return a == b and ('bufferView' not in a or
                           view_bytes(src_js, src_blob, a['bufferView']) == view_bytes(out_js, out_blob, b['bufferView']))

    rewritten, slots = [], set()
    for mi, mesh in enumerate(src_js['meshes']):
        for pi, p in enumerate(mesh['primitives']):
            own = list(p.get('attributes', {}).values()) + ([p['indices']] if 'indices' in p else [])
            if all(same(i) for i in own):
                continue
            why = refuse_reason(src_js, mi, p, skinned, refs) or \
                ('' if role(src_js, p, inside) in ('hull', 'interior') else 'is not a hull or interior surface')
            if why:
                raise CheckFailed(f'mesh {mi} prim {pi} ({material_name(src_js, p)}) changed but {why}')
            rewritten.append((mi, pi))
            slots.update(own)
    views = {src_js['accessors'][i]['bufferView'] for i in slots}
    for i, (a, b) in enumerate(zip(src_js['accessors'], out_js['accessors'])):
        keys = ('count', 'min', 'max', 'byteOffset') if i in slots else ()
        if _without(a, keys) != _without(b, keys):
            raise CheckFailed(f'accessor {i} changed: {_diff(_without(a, keys), _without(b, keys))}')
    for i, (a, b) in enumerate(zip(src_js['bufferViews'], out_js['bufferViews'])):
        keys = ('byteOffset', 'byteLength') if i in views else ('byteOffset',)
        if _without(a, keys) != _without(b, keys):
            raise CheckFailed(f'buffer view {i} changed: {_diff(_without(a, keys), _without(b, keys))}')
        if i not in views and view_bytes(src_js, src_blob, i) != view_bytes(out_js, out_blob, i):
            raise CheckFailed(f'buffer view {i} data changed (accessor data changed outside the rewritten primitives)')
    for i, a in enumerate(out_js['accessors']):
        if 'sparse' not in a and 'bufferView' in a:
            read_accessor(out_js, out_blob, i)
    for mi, mesh in enumerate(out_js['meshes']):
        for pi, p in enumerate(mesh['primitives']):
            attrs = p.get('attributes', {})
            if 'POSITION' in attrs:
                pc = out_js['accessors'][attrs['POSITION']]['count']
                for k, v in attrs.items():
                    if out_js['accessors'][v]['count'] != pc:
                        raise CheckFailed(
                            f'mesh {mi} prim {pi}: attribute {k} count {out_js["accessors"][v]["count"]} '
                            f'does not match POSITION count {pc}'
                        )
    lo0, hi0 = ship_extent(src_js)
    span = float((hi0 - lo0).max())
    before, after = {}, {}
    for mi, pi in rewritten:
        p_src, p = src_js['meshes'][mi]['primitives'][pi], out_js['meshes'][mi]['primitives'][pi]
        h0, (need, keys0) = prim_health(src_js, src_blob, p_src)
        h, (have, keys1) = prim_health(out_js, out_blob, p)
        where = f'mesh {mi} prim {pi} ({material_name(src_js, p_src)})'
        if h['verts'] == 0 or h['tris'] == 0:
            raise CheckFailed(f'{where}: rewritten primitive has no triangles or vertices')
        for k in ('nonfinite', 'index_out_of_range', 'repeated_index_tris', 'zero_area_tris', 'bad_normals', 'minmax_wrong',
                  'unused_verts'):
            if h[k]:
                raise CheckFailed(f'{where}: {h[k]} {k}')
        dlt = max(np.abs(np.subtract(h['bbox'][0], h0['bbox'][0])).max(), np.abs(np.subtract(h['bbox'][1], h0['bbox'][1])).max())
        h['bbox_delta_frac'] = float(dlt / span)
        if h['bbox_delta_frac'] >= BBOX_TOL:
            raise CheckFailed(f'{where}: bounding box moved {h["bbox_delta_frac"]:.4%} of the ship')
        for k, (ulo, uhi) in h0['uv_bounds'].items():
            tol = 1e-4 * max(1.0, float(np.max(np.subtract(uhi, ulo))))
            nlo, nhi = h['uv_bounds'][k]
            if np.any(np.subtract(ulo, nlo) > tol) or np.any(np.subtract(nhi, uhi) > tol):
                raise CheckFailed(f'{where}: {k} left its old bounds {ulo}..{uhi}, now {nlo}..{nhi}')
            span0 = np.subtract(uhi, ulo)
            span1 = np.subtract(nhi, nlo)
            for ax in range(len(span0)):
                if span0[ax] > 1e-6 and span1[ax] < span0[ax] * UV_SPAN_MIN_FRAC:
                    raise CheckFailed(f'{where}: {k} UV span collapsed from {span0.tolist()} to {span1.tolist()}')
        h['pinned_lost'] = len(need - have) if need else 0
        h['pinned_points'] = len(need)
        if h['pinned_lost']:
            raise CheckFailed(f'{where}: {h["pinned_lost"]} of {len(need)} rim or junction points moved or left the rim')
        if keys0 != keys1:
            lost = len(keys0.keys() - keys1.keys())
            added = len(keys1.keys() - keys0.keys())
            changed = sum(1 for k in (keys0.keys() & keys1.keys()) if keys0[k] != keys1[k])
            raise CheckFailed(
                f'{where}: open or non-manifold edges changed ({lost} lost, {added} new, {changed} incidence changed)'
            )
        if blender:
            P0 = read_accessor(src_js, src_blob, p_src['attributes']['POSITION']).astype(np.float64)
            T0 = read_accessor(src_js, src_blob, p_src['indices']).reshape(-1, 3)
            T0 = T0[distinct(T0)]
            P1 = read_accessor(out_js, out_blob, p['attributes']['POSITION']).astype(np.float64)
            T1 = read_accessor(out_js, out_blob, p['indices']).reshape(-1, 3)
            if not blender_validate(P1, T1):
                raise CheckFailed(f'{where}: Blender had to repair the rewritten triangles (mesh.validate)')
            for way, dist in (('source_to_out', deviation(P0, T0, P1, T1)), ('out_to_source', deviation(P1, T1, P0, T0))):
                h[way] = {'mean': float(dist.mean()), 'p99': float(np.percentile(dist, 99)), 'max': float(dist.max()),
                          'p99_frac': float(np.percentile(dist, 99) / span)}
                if not h[way]['p99_frac'] <= DEV_TOL:
                    raise CheckFailed(f'{where}: surface deviation {way} p99 is {h[way]["p99_frac"]:.4%} of the ship')
        before[f'{mi}:{pi}'], after[f'{mi}:{pi}'] = h0, h
    lo1, hi1 = ship_extent(out_js)
    ship_delta = float(max(np.abs(lo1 - lo0).max(), np.abs(hi1 - hi0).max()) / span)
    if ship_delta >= BBOX_TOL:
        raise CheckFailed(f'ship bounding box moved {ship_delta:.4%}')
    return {'rewritten': rewritten, 'ship_bbox_delta_frac': ship_delta, 'frozen_json_identical': True,
            'blender_checks': 'run' if blender else 'skipped (plain Python: mesh.validate and surface deviation need Blender)',
            'health_before': before, 'health_after': after}


# ------------------------------------------------------------------------------------------------ files

def _is_link(path):
    return path.is_symlink() or (hasattr(path, 'is_junction') and path.is_junction())


def godot_project_root(path):
    """Return the enclosing folder containing project.godot on either the lexical or resolved path, or None."""
    seen = set()
    for base in (Path(os.path.abspath(path)), Path(path).resolve(strict=False)):
        for p in (base, *base.parents):
            if p in seen:
                continue
            seen.add(p)
            if (p / 'project.godot').is_file():
                return p
    return None


def _is_same_or_inside(path, folder):
    return path == folder or folder in path.parents


def _check_parent_dirs(path, label):
    for p in Path(path).resolve(strict=False).parents:
        if p.exists() and not p.is_dir():
            raise CheckFailed(f'{label} has non-directory ancestor {p}')


def check_paths(src, out_dir, report=None):
    src_raw, out_raw = Path(src), Path(out_dir)
    if _is_link(src_raw) or not src_raw.is_file() or src_raw.suffix.lower() != '.glb':
        raise CheckFailed(f'the source must be a real .glb file: {src_raw}')
    if _is_link(out_raw):
        raise CheckFailed(f'--out is a link: {out_raw}')
    _check_parent_dirs(out_raw, '--out')
    src_res, out_res = src_raw.resolve(), out_raw.resolve(strict=False)
    if _is_same_or_inside(out_res, src_res.parent) or _is_same_or_inside(src_res, out_res):
        raise CheckFailed('--out is the source folder or inside it: this tool never writes in place')
    gp = godot_project_root(out_raw)
    if gp is not None:
        raise CheckFailed(f'--out is inside the Godot project at {gp}: stage the result outside the game tree')
    if out_res.exists() and (not out_res.is_dir() or any(out_res.iterdir())):
        raise CheckFailed(f'--out must be a new or empty folder: {out_res}')
    rep_raw = Path(report) if report else out_res / 'decimate_report.json'
    if _is_link(rep_raw):
        raise CheckFailed(f'--report is a link: {rep_raw}')
    _check_parent_dirs(rep_raw, '--report')
    rep_res = rep_raw.resolve(strict=False)
    if _is_same_or_inside(rep_res, src_res.parent) or rep_res == src_res:
        raise CheckFailed(f'--report collides with the source folder or file ({rep_res}): this tool never writes in place')
    gp = godot_project_root(rep_raw)
    if gp is not None:
        raise CheckFailed(f'--report is inside the Godot project at {gp}: stage the result outside the game tree')
    if rep_raw.exists() or rep_res.exists():
        raise CheckFailed(f'--report already exists ({rep_res}): refusing to overwrite it')
    out_glb = (out_res / src_res.name).resolve(strict=False)
    if rep_res == out_glb or rep_res == out_res or _is_same_or_inside(out_res, rep_res):
        raise CheckFailed(f'--report collides with --out or the output glb ({rep_res})')
    return src_res, out_res, rep_res


def sibling_pairs(src, out_dir, js):
    """[(source file, destination)]: every regular file beside the glb, then each ../shared_inside/ map it names."""
    src, out_dir = Path(src).resolve(), Path(out_dir).resolve(strict=False)
    pairs, seen = [], set()
    for f in sorted(src.parent.iterdir()):
        if f.name == src.name or f.is_dir():
            continue
        if f.is_symlink() or not f.is_file():
            raise CheckFailed(f'{f.name} beside the source is a link or not a regular file')
        pair = (f.resolve(), out_dir / f.name)
        pairs.append(pair)
        seen.add(pair)
    for uri, kind in image_uris(js):
        if kind == 'local':
            s = src.parent / uri
            if s.is_symlink() or not s.is_file():
                raise CheckFailed(f'image {uri} is missing or linked beside the source')
        else:
            fname = SHARED_URI.fullmatch(uri).group(1)
            s = src.parent.parent / 'shared_inside' / fname
            if s.is_symlink() or not s.is_file():
                raise CheckFailed(f'image {uri} is missing or linked beside the source')
            dst = out_dir.parent / 'shared_inside' / fname
            pair = (s.resolve(), dst)
            if pair not in seen:
                pairs.append(pair)
                seen.add(pair)
    return pairs


def validate_destinations(src, out_dir, js, report_path):
    """Validate every write destination (output glb, report, siblings, ../shared_inside/) before writing anything."""
    src_res = Path(src).resolve()
    out_res = Path(out_dir).resolve(strict=False)
    rep_res = Path(report_path).resolve(strict=False)
    out_glb = (out_res / src_res.name).resolve(strict=False)
    pairs = sibling_pairs(src_res, out_res, js)
    input_files = {src_res} | {s for s, _ in pairs}

    if rep_res in input_files or _is_same_or_inside(rep_res, src_res.parent):
        raise CheckFailed(f'--report collides with a source input ({rep_res}): this tool never writes in place')
    gp = godot_project_root(rep_res)
    if gp is not None:
        raise CheckFailed(f'--report is inside the Godot project at {gp}: stage the result outside the game tree')
    if rep_res.exists() or rep_res.is_symlink():
        raise CheckFailed(f'--report already exists ({rep_res}): refusing to overwrite it')

    if out_glb in input_files or _is_same_or_inside(out_glb, src_res.parent):
        raise CheckFailed(f'output glb collides with a source input ({out_glb}): this tool never writes in place')
    gp = godot_project_root(out_glb)
    if gp is not None:
        raise CheckFailed(f'output glb is inside the Godot project at {gp}: stage the result outside the game tree')
    if out_glb.exists() or out_glb.is_symlink():
        raise CheckFailed(f'output glb already exists ({out_glb}): refusing to overwrite it')

    shared_dir = out_res.parent / 'shared_inside'
    has_shared = any(dst.parent == shared_dir for _, dst in pairs)
    if has_shared:
        if _is_link(shared_dir):
            raise CheckFailed(f'{shared_dir} is a link: refusing to write shared_inside through a link')
        if shared_dir.exists() and not shared_dir.is_dir():
            raise CheckFailed(f'{shared_dir} exists and is not a folder')
        gp = godot_project_root(shared_dir)
        if gp is not None:
            raise CheckFailed(f'shared_inside destination {shared_dir} is inside the Godot project at {gp}: '
                              'stage the result outside the game tree')

    dst_owners = {out_glb: src_res, rep_res: None}
    for s_res, dst_raw in pairs:
        if _is_link(dst_raw):
            raise CheckFailed(f'{dst_raw} is a link: refusing to overwrite it')
        _check_parent_dirs(dst_raw, str(dst_raw))
        dst_res = dst_raw.resolve(strict=False)
        gp = godot_project_root(dst_raw)
        if gp is not None:
            raise CheckFailed(f'destination {dst_res} is inside the Godot project at {gp}: '
                              'stage the result outside the game tree')
        if _is_same_or_inside(dst_res, src_res.parent) or dst_res in input_files:
            raise CheckFailed(f'destination {dst_res} collides with source input {s_res}: this tool never writes in place')
        if _is_same_or_inside(dst_res, rep_res) or _is_same_or_inside(rep_res, dst_res):
            raise CheckFailed(f'--report ({rep_res}) collides with sibling destination {dst_res}')
        if dst_res in dst_owners and dst_owners[dst_res] != s_res:
            raise CheckFailed(f'destination {dst_res} collides with another write target')
        dst_owners[dst_res] = s_res
        if dst_raw.exists():
            if not dst_raw.is_file() or sha(s_res) != sha(dst_res):
                raise CheckFailed(f'{dst_res} already exists and differs from {s_res}: refusing to overwrite it')
    return pairs


def copy_siblings(src, out_dir, js):
    """Copy, then hash-check, every sibling. A destination that exists must already be identical: nothing is overwritten."""
    copied = {}
    for s, dst in sibling_pairs(src, out_dir, js):
        if dst.exists() or dst.is_symlink():
            if dst.is_symlink() or not dst.is_file() or sha(s) != sha(dst):
                raise CheckFailed(f'{dst} already exists and differs from {s}: refusing to overwrite it')
        else:
            dst.parent.mkdir(parents=True, exist_ok=True)
            tmp = tempfile.NamedTemporaryFile(dir=dst.parent, prefix='.' + dst.name + '.', suffix='.tmp', delete=False)
            try:
                with tmp, open(s, 'rb') as f:
                    shutil.copyfileobj(f, tmp)
                    tmp.flush()
                    os.fsync(tmp.fileno())
                os.replace(tmp.name, dst)
            finally:
                Path(tmp.name).unlink(missing_ok=True)
        copied[dst.resolve(strict=False).relative_to(out_dir.parent).as_posix()] = s.stat().st_size
    check_siblings(src, out_dir, js)
    return copied


def check_siblings(src, out_dir, js):
    """Raise unless every sibling of the source sits beside the output, byte for byte."""
    pairs = sibling_pairs(src, out_dir, js)
    for s, dst in pairs:
        if dst.is_symlink() or not dst.is_file() or sha(s) != sha(dst):
            raise CheckFailed(f'{dst.name} beside the output is missing or differs from the source copy')
    return len(pairs)


# ------------------------------------------------------------------------------------------------ the run

def decimate_file(src, out_dir, hull_cap, inside_ratio=0.0, report=None, log=print, decimator=None):
    """Decimate, verify and stage one ship. decimator defaults to Blender's collapse; the self-test passes a stand-in."""
    src, out_dir, report_path = check_paths(src, out_dir, report)
    t_start = time.time()
    js, blob = read_glb(src)
    rows = plan(js, hull_cap, inside_ratio)
    validate_destinations(src, out_dir, js, report_path)
    for r in rows:
        if r['skip']:
            log(f'[decimate] skip mesh {r["mesh"]} prim {r["prim"]} ({r["material"]}): {r["skip"]}')
    picks = [r for r in rows if r['target_tris']]
    if not picks:
        raise CheckFailed(f'nothing to decimate: no hull surface over {hull_cap} triangles (and no interior at --inside-ratio)')
    if decimator is None:
        if bpy is None:
            raise CheckFailed('decimation needs Blender: blender -b --factory-startup --python-exit-code 1 -P '
                              'decimate_hull_glb.py -- SRC.glb --out OUT_DIR --hull-cap N')
        decimator = blender_collapse
    new_data, done, runs = {}, [], []
    for r in picks:
        t0 = time.time()
        new, facts = decimate_prim(js, blob, js['meshes'][r['mesh']]['primitives'][r['prim']], r['target_tris'], decimator)
        new_data.update(new)
        done.append((r['mesh'], r['prim']))
        runs.append({**{k: r[k] for k in ('mesh', 'prim', 'material', 'why', 'target_tris')}, **facts,
                     'seconds': round(time.time() - t0, 1)})
        log(f'[decimate] mesh {r["mesh"]} prim {r["prim"]} {r["material"]}: {r["tris"]} tris, collapse to '
            f'{facts["decimator_tris"]} in {runs[-1]["seconds"]} s')
    out_js, out_blob = rebuild(js, blob, new_data)
    result = verify(js, blob, out_js, out_blob, blender=decimator is blender_collapse)
    if sorted(result['rewritten']) != sorted(done):
        raise CheckFailed(f'verify found {result["rewritten"]} rewritten, this run rewrote {done}')
    data = glb_bytes(out_js, out_blob)
    validate_destinations(src, out_dir, js, report_path)
    out_dir.mkdir(parents=True, exist_ok=True)
    copied = copy_siblings(src, out_dir, js)
    write_atomic(out_dir / src.name, data)
    if (out_dir / src.name).read_bytes() != data:
        raise CheckFailed('the written glb differs from the verified bytes')
    prims = []
    for mi, mesh in enumerate(js['meshes']):
        for pi, p in enumerate(mesh['primitives']):
            q = out_js['meshes'][mi]['primitives'][pi]
            prims.append({'mesh': mi, 'mesh_name': mesh.get('name'), 'prim': pi, 'material': material_name(js, p),
                          'tris_before': tri_count(js, p), 'tris_after': tri_count(out_js, q),
                          'verts_before': js['accessors'][p['attributes']['POSITION']]['count'],
                          'verts_after': out_js['accessors'][q['attributes']['POSITION']]['count']})
    rep = {'source': str(src), 'out': str(out_dir / src.name), 'hull_cap': hull_cap, 'inside_ratio': inside_ratio,
           'bytes_before': src.stat().st_size, 'bytes_after': len(data),
           'tris_before': sum(r['tris_before'] for r in prims), 'tris_after': sum(r['tris_after'] for r in prims),
           'decimated': runs, 'skipped': [r for r in rows if r['skip']], 'primitives': prims,
           'copied_unchanged': copied, 'seconds': round(time.time() - t_start, 1), **result}
    report_path.parent.mkdir(parents=True, exist_ok=True)
    write_atomic(report_path, json.dumps(rep, indent=1).encode('utf-8'))
    log(f'[decimate] {src.name}: {rep["tris_before"]} -> {rep["tris_after"]} tris, {rep["bytes_before"] / 1e6:.1f} -> '
        f'{rep["bytes_after"] / 1e6:.1f} MB, frozen JSON identical, {len(copied)} siblings hash-checked, verify PASS')
    return rep


def verify_files(orig, out):
    """--verify-only: the same verify() a run does, plus the sibling copies, from the two files alone."""
    orig, out = Path(orig).resolve(), Path(out).resolve()
    if orig == out:
        raise CheckFailed('ORIG and OUT are the same file')
    src_js, src_blob = read_glb(orig)
    out_js, out_blob = read_glb(out)
    res = verify(src_js, src_blob, out_js, out_blob)
    if not res['rewritten']:
        raise CheckFailed('OUT rewrites no primitive of ORIG')
    res['siblings_checked'] = check_siblings(orig, out.parent, src_js) if out.parent != orig.parent else 0
    return res


def main(argv):
    ap = argparse.ArgumentParser(prog='decimate_hull_glb.py', description=__doc__.split('\n\n')[0])
    ap.add_argument('src', nargs='?', help='the source CODE.glb (read only)')
    ap.add_argument('--out', help='a new or empty staging folder for CODE.glb and its copied siblings')
    ap.add_argument('--hull-cap', type=int, help='required: the triangle count the issue brief names (no default, RULEBOOK 3.9)')
    ap.add_argument('--inside-ratio', type=float, default=0.0, help='0 keeps interiors untouched (default)')
    ap.add_argument('--report', default='', help='default OUT_DIR/decimate_report.json')
    ap.add_argument('--dry-run', action='store_true', help='print the plan, write nothing (no Blender needed)')
    ap.add_argument('--verify-only', nargs=2, metavar=('ORIG', 'OUT'), help='verify an output against its source (no Blender needed)')
    a = ap.parse_args(argv)
    try:
        if a.verify_only:
            res = verify_files(*a.verify_only)
            print(json.dumps(res, indent=1))
            print(f'[decimate] verify PASS: {len(res["rewritten"])} primitive(s) rewritten, everything else identical')
            return 0
        if not a.src:
            ap.error('the source glb is required unless --verify-only is given')
        if a.hull_cap is None:
            ap.error('--hull-cap N is required: no ship has a triangle budget (RULEBOOK 3.9), so N comes from the issue brief')
        if a.hull_cap < MIN_HULL_CAP:
            ap.error(f'--hull-cap must be at least {MIN_HULL_CAP} (got {a.hull_cap})')
        if not 0 <= a.inside_ratio < 1:
            ap.error('--inside-ratio must be at least 0 and below 1')
        if a.dry_run:
            rows = plan(read_glb(a.src)[0], a.hull_cap, a.inside_ratio)
            print(json.dumps({'mode': 'dry-run', 'source': str(Path(a.src).resolve()), 'hull_cap': a.hull_cap,
                              'inside_ratio': a.inside_ratio, 'tris': sum(r['tris'] for r in rows),
                              'decimate': sum(1 for r in rows if r['target_tris']), 'primitives': rows}, indent=1))
            return 0
        if not a.out:
            ap.error('--out is required to decimate')
        decimate_file(a.src, a.out, a.hull_cap, a.inside_ratio, a.report or None)
        return 0
    except CheckFailed as e:
        print(f'[decimate] FAIL: {e}')
        return 1


if __name__ == '__main__':
    sys.exit(main(sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else sys.argv[1:]))
