"""Decimate an over-dense hull surface in a stage 7 ship glb, keeping every other byte (issue 4043 pass 3B).

  Decimate (Blender 4.5, headless):
    blender -b --factory-startup --python-exit-code 1 -P tools/recipe/decimate_hull_glb.py -- SRC/CODE.glb --out OUT_DIR
        --hull-cap N [--inside-ratio 0] [--report OUT_DIR/decimate_report.json]
  Plan or check (plain Python with numpy, no Blender):
    python tools/recipe/decimate_hull_glb.py SRC/CODE.glb --dry-run --hull-cap N
    python tools/recipe/decimate_hull_glb.py --verify-only SRC/CODE.glb OUT_DIR/CODE.glb
  Check a large ship (plain NumPy has a size budget for the surface deviation and fails closed past it; I15_11 is past it):
    blender -b --factory-startup --python-exit-code 1 -P tools/recipe/decimate_hull_glb.py -- --verify-only SRC/CODE.glb
        OUT_DIR/CODE.glb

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
byte for byte, every accessor in the source and the output obeys glTF 2.0 section 3.6.2.4 and its bounds without reading
padding (every count at least 1, matrix columns padded to 4 bytes, vertex attributes and morph targets 4-byte aligned with
a legal stride and a byteStride on any view two or more of them share, no byteStride on index data, sparse parts inside
their views with indices in range and strictly increasing, morph target counts equal to POSITION's), and each rewritten
primitive is healthy: finite, matching vertex attribute counts, indices in range, no degenerate triangles, unit normals,
true min and max, no unused vertex, UVs inside their old bounds without collapsing non-degenerate spans, every rim and
junction point kept bit for bit, the exact face-incidence count of every open and non-manifold edge, inside 0.5 percent
of the ship's box, and a two-way surface deviation over every welded vertex, the face centroids and area-weighted samples
whose p99 stays within 0.5 percent and whose max stays within 2 percent of the ship (a lone spike or dent fails). The
deviation uses Blender's BVH under Blender and a NumPy grid in plain Python, which refuses a mesh past its budget rather
than pass it; Blender also runs mesh.validate(). Every write destination (the output glb, --report, sibling copies and
../shared_inside/ copies) is validated before writing: no part Windows could read as another file (a trailing dot or
space, a reserved character or device name, an 8.3 ~N alias in the path as typed or as resolved), no link, junction or
reparse point on it or any existing ancestor, no collision with a source input or another destination, nothing inside a
Godot project and no project.godot copied. New files are published exclusively (a hard link from a flushed temp file, or
an O_EXCL create), so an existing file is never replaced.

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
import stat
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
MAT_ROWS = {'MAT2': 2, 'MAT3': 3, 'MAT4': 4}
INSIDE_TAG = '_inside_'
MIN_HULL_CAP = 5         # int(5 * CAP_FILL) == 4, the smallest closed 3D surface; rejects tiny caps that round to 0
INSIDE_MIN_TRIS = 2000   # --inside-ratio leaves smaller interior primitives alone
CAP_FILL = 0.96          # aim under the cap so one pass lands inside it
BBOX_TOL = 0.005         # 0.5 percent of the ship's longest side
DEV_TOL = 0.005          # p99 surface deviation, both ways, as a share of the ship's longest side
DEV_MAX_TOL = 0.02       # max surface deviation, both ways: a lone spike or dent (I15_11 at a 260000 cap: 0.089 percent)
AREA_SAMPLES = 20000     # area-weighted interior points per side, on top of every welded vertex and the face centroids
CENTROID_CAP = 250000    # face centroids per side; a fixed-seed pick past it (every vertex is always sampled)
GRID_CELL_BUDGET = 6_000_000    # plain NumPy deviation: grid entries per pass (a few hundred MB of work arrays) ...
GRID_PAIR_BUDGET = 40_000_000   # ... and point-triangle tests per pass; past either it fails closed and asks for Blender
GRID_CHUNK = 1 << 19            # point-triangle tests per NumPy batch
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


def publish_new(path, data=None, src=None):
    """Create path holding data (or a copy of the file src) and never replace a file. The bytes reach the disk in a temp
    file beside it first, then a hard link gives them the final name. The link fails when any file already answers to
    that name, however it is spelled (another case, a trailing dot or space, an 8.3 alias), so nothing is clobbered and a
    crash never leaves a half file under the final name. Where hard links are unsupported an O_EXCL create does the same
    existence check."""
    path = Path(path)
    fd, tmp = tempfile.mkstemp(dir=path.parent, prefix='.' + path.name + '.', suffix='.tmp')
    try:
        with os.fdopen(fd, 'wb') as f:
            if src is None:
                f.write(data)
            else:
                with open(src, 'rb') as s:
                    shutil.copyfileobj(s, f)
            f.flush()
            os.fsync(f.fileno())
        try:
            os.link(tmp, path)
        except FileExistsError:
            raise CheckFailed(f'{path} already exists (or another name for it does): refusing to overwrite it') from None
        except OSError:
            _publish_exclusive(tmp, path)
    finally:
        try:
            os.unlink(tmp)
        except FileNotFoundError:
            pass


def _publish_exclusive(tmp, path):
    """publish_new where hard links are unsupported (FAT, some shares): O_EXCL still never opens an existing file."""
    try:
        fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL | getattr(os, 'O_BINARY', 0), 0o666)
    except FileExistsError:
        raise CheckFailed(f'{path} already exists (or another name for it does): refusing to overwrite it') from None
    try:
        with os.fdopen(fd, 'wb') as f, open(tmp, 'rb') as t:
            shutil.copyfileobj(t, f)
            f.flush()
            os.fsync(f.fileno())
    except BaseException:
        os.unlink(path)
        raise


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


def _elem_layout(kind, ctype):
    """(ncomp, dtype, component size, element size in bytes, matrix column size in bytes or 0). glTF 2.0 3.6.2.4 starts
    every matrix column on a 4-byte boundary, so a MAT2 or MAT3 of bytes and a MAT3 of shorts carry padding: MAT2 u8 is
    8 bytes, MAT3 u8 12, MAT3 u16 24; float matrices and MAT4 have none."""
    n, dt = NCOMP[kind], np.dtype(CTYPE[ctype])
    rows = MAT_ROWS.get(kind)
    if rows is None:
        return n, dt, dt.itemsize, n * dt.itemsize, 0
    col = (rows * dt.itemsize + 3) & ~3
    return n, dt, dt.itemsize, rows * col, col


def _elem_fit(kind, ctype):
    """(start alignment, bytes the final element needs). glTF 2.0 3.6.2.4 starts every matrix column on a 4-byte boundary
    but the last column of the last element needs no trailing padding: a lone MAT2 u8 is 6 bytes, MAT3 u8 11, MAT3 u16 22."""
    _, _, comp, size, col = _elem_layout(kind, ctype)
    if not col:
        return comp, size
    return max(comp, 4), size - col + MAT_ROWS[kind] * comp


def _decode(raw, off, count, stride, kind, ctype):
    """count elements of kind/ctype from raw at off, stride apart, as a (count, ncomp) array; matrix columns are read at
    their 4-byte padded starts and only their real bytes, so a final element without trailing padding stays in bounds."""
    n, dt, comp, size, col = _elem_layout(kind, ctype)
    if stride == size and not (col and col != MAT_ROWS[kind] * comp):
        return np.frombuffer(raw, dt, count * n, off).reshape(count, n)
    base = np.frombuffer(raw, np.uint8, len(raw) - off, off)
    if col:
        r = MAT_ROWS[kind]
        cells = np.lib.stride_tricks.as_strided(base, (count, r, r * comp), (stride, col, 1))
    else:
        cells = np.lib.stride_tricks.as_strided(base, (count, size), (stride, 1))
    return np.ascontiguousarray(cells).reshape(count, -1).view(dt).reshape(count, n)


def _accessor_span(js, blob, i):
    """Check one accessor's base storage: a count of at least 1, a byteOffset in its view and in the buffer aligned to
    the component size, or to 4 bytes for any matrix (glTF 2.0 3.6.2.4), a legal byteStride, every element (matrix columns
    padded to 4 bytes, the final element's last column unpadded) inside the view and the view inside buffers[0].byteLength. Returns (view bytes, byteOffset, count, ncomp, dtype, stride, element size)."""
    accs = js.get('accessors', [])
    if not _is_int(i) or not 0 <= i < len(accs):
        raise CheckFailed(f'accessor {i} does not exist')
    a = accs[i]
    if 'bufferView' not in a:
        raise CheckFailed(f'accessor {i} has no buffer view')
    if a.get('type') not in NCOMP or a.get('componentType') not in CTYPE:
        raise CheckFailed(f'accessor {i} has unsupported type or componentType')
    n, dt, comp_size, size, _ = _elem_layout(a['type'], a['componentType'])
    align, last = _elem_fit(a['type'], a['componentType'])
    vi = a['bufferView']
    raw = view_bytes(js, blob, vi)
    bv = js['bufferViews'][vi]
    bv_off = bv.get('byteOffset', 0)
    off = a.get('byteOffset', 0)
    count = a.get('count')
    if not _is_int(off) or off < 0:
        raise CheckFailed(f'accessor {i} has invalid byteOffset {off!r}')
    if not _is_int(count) or count < 1:
        raise CheckFailed(f'accessor {i} has invalid count {count!r} (glTF 2.0 needs at least 1)')
    if off % align != 0:
        raise CheckFailed(f'accessor {i} byteOffset {off} is misaligned for {align}-byte alignment')
    if (bv_off + off) % align != 0:
        raise CheckFailed(f'accessor {i} effective byteOffset {bv_off + off} is misaligned for {align}-byte alignment')
    if 'byteStride' in bv:
        stride = bv['byteStride']
        if not _is_int(stride) or stride < size or stride < 4 or stride > 252 or stride % 4 != 0 or stride % comp_size != 0:
            raise CheckFailed(f'accessor {i} bufferView byteStride {stride!r} is invalid for element size {size}')
    else:
        stride = size
    end = off + (count - 1) * stride + last
    if end > len(raw):
        raise CheckFailed(f'accessor {i} runs past its buffer view ({end} > {len(raw)})')
    return raw, off, count, n, dt, stride, size


def read_accessor(js, blob, i):
    """The accessor as a numpy array of its stored type, shape (count, ncomp), enforcing glTF 2.0 alignment and bounds."""
    accs = js.get('accessors', [])
    if not _is_int(i) or not 0 <= i < len(accs):
        raise CheckFailed(f'accessor {i} does not exist')
    if 'sparse' in accs[i] or 'bufferView' not in accs[i]:
        raise CheckFailed(f'accessor {i} is sparse or has no buffer view')
    raw, off, count, _, _, stride, _ = _accessor_span(js, blob, i)
    return _decode(raw, off, count, stride, accs[i]['type'], accs[i]['componentType'])


def accessor_usage(js):
    """{accessor index: {'vertex', 'index'}} from every primitive's attributes, morph targets and indices."""
    use = {}
    for m in js.get('meshes', []):
        for p in m.get('primitives', []):
            refs = [(v, 'vertex') for v in (p.get('attributes') or {}).values()]
            refs += [(v, 'vertex') for t in (p.get('targets') or []) for v in t.values()]
            if 'indices' in p:
                refs.append((p['indices'], 'index'))
            for v, kind in refs:
                use.setdefault(v, set()).add(kind)
    return use


def _check_sparse(js, blob, i, label):
    """Bounds and alignment of a sparse accessor's indices and values (no byteStride on either view), and the stored
    indices themselves: each below the accessor's count and strictly increasing (glTF 2.0 3.6.2.3), so none repeats."""
    a = js['accessors'][i]
    sp = a['sparse']
    if a.get('type') not in NCOMP or a.get('componentType') not in CTYPE:
        raise CheckFailed(f'{label}: accessor {i} has unsupported type or componentType')
    total = a.get('count')
    if not _is_int(total) or total < 1:
        raise CheckFailed(f'{label}: sparse accessor {i} has invalid count {total!r} (glTF 2.0 needs at least 1)')
    cnt = sp.get('count') if isinstance(sp, dict) else None
    if not _is_int(cnt) or not 1 <= cnt <= total:
        raise CheckFailed(f'{label}: sparse accessor {i} has an invalid sparse count {cnt!r} (1 to {total})')
    for part in ('indices', 'values'):
        info = sp.get(part)
        if not isinstance(info, dict):
            raise CheckFailed(f'{label}: sparse accessor {i} has no {part}')
        if part == 'indices':
            if info.get('componentType') not in (5121, 5123, 5125):
                raise CheckFailed(f'{label}: sparse accessor {i} indices are not unsigned')
            comp = size = last = np.dtype(CTYPE[info['componentType']]).itemsize
        else:
            size = _elem_layout(a['type'], a['componentType'])[3]
            comp, last = _elem_fit(a['type'], a['componentType'])   # comp: 4 for any matrix (3.6.2.4)
        vi = info.get('bufferView')
        raw = view_bytes(js, blob, vi)
        bv = js['bufferViews'][vi]
        off = info.get('byteOffset', 0)
        if 'byteStride' in bv:
            raise CheckFailed(f'{label}: sparse accessor {i} {part} sit in a buffer view with byteStride')
        if not _is_int(off) or off < 0 or off % comp or (bv.get('byteOffset', 0) + off) % comp:
            raise CheckFailed(f'{label}: sparse accessor {i} {part} byteOffset {off!r} is misaligned')
        if off + (cnt - 1) * size + last > len(raw):
            raise CheckFailed(f'{label}: sparse accessor {i} {part} run past their buffer view')
        if part == 'indices':
            idx = np.frombuffer(raw, CTYPE[info['componentType']], cnt, off).astype(np.int64)
            if int(idx.max()) >= total:
                raise CheckFailed(f'{label}: sparse accessor {i} index {int(idx.max())} is out of range '
                                  f'(the accessor has {total} elements)')
            if not bool(np.all(idx[1:] > idx[:-1])):
                k = int(np.flatnonzero(idx[1:] <= idx[:-1])[0])
                raise CheckFailed(f'{label}: sparse accessor {i} indices are not strictly increasing ({int(idx[k])} '
                                  f'then {int(idx[k + 1])}), glTF 2.0 3.6.2.3')


def check_layout(js, blob, label):
    """Raise unless every accessor obeys glTF 2.0 section 3.6.2.4 and stays inside its storage: base and sparse bounds
    against the buffer view and buffers[0].byteLength, component alignment, vertex attributes and morph targets aligned to
    4 bytes in their view and in the buffer (byteStride, when present, a multiple of 4 from 4 to 252; tightly packed
    elements a multiple of 4 long; a byteStride required on any view two or more vertex or morph target accessors share),
    a count of at least 1 on every accessor, no byteStride on an index buffer view, and every attribute and morph target
    count equal to POSITION's."""
    accs, views = js.get('accessors', []), js.get('bufferViews', [])
    use = accessor_usage(js)
    for v in use:
        if not _is_int(v) or not 0 <= v < len(accs):
            raise CheckFailed(f'{label}: a primitive names accessor {v!r}, which does not exist')
    # buffer view -> how many distinct vertex attribute and morph target accessors read it
    vertex_views = Counter(a['bufferView'] for i, a in enumerate(accs)
                           if 'vertex' in use.get(i, ()) and _is_int(a.get('bufferView')))
    for i, a in enumerate(accs):
        kinds = use.get(i, set())
        if len(kinds) > 1:
            raise CheckFailed(f'{label}: accessor {i} is used both as a vertex attribute and as indices')
        if not _is_int(a.get('count')) or a['count'] < 1:
            raise CheckFailed(f'{label}: accessor {i} has invalid count {a.get("count")!r} (glTF 2.0 needs at least 1)')
        if 'bufferView' in a:
            _, off, count, _, _, _, size = _accessor_span(js, blob, i)
            bv = views[a['bufferView']]
            at = bv.get('byteOffset', 0) + off
            if 'vertex' in kinds:
                if off % 4 or at % 4:
                    raise CheckFailed(f'{label}: accessor {i} (a vertex attribute) starts at byte {off} of its view and '
                                      f'{at} of the buffer, which is not 4-byte aligned (glTF 2.0 3.6.2.4)')
                stride = bv.get('byteStride')
                if stride is None and vertex_views[a['bufferView']] > 1:
                    raise CheckFailed(f'{label}: accessor {i} (a vertex attribute) shares buffer view {a["bufferView"]} '
                                      f'with {vertex_views[a["bufferView"]] - 1} other vertex or morph target '
                                      'accessor(s), and that view has no byteStride (glTF 2.0 requires one)')
                if stride is not None and (not _is_int(stride) or stride % 4 or not 4 <= stride <= 252 or stride < size):
                    raise CheckFailed(f'{label}: accessor {i} (a vertex attribute) has byteStride {stride!r}, not a '
                                      f'multiple of 4 from 4 to 252 at least its {size}-byte element (glTF 2.0 3.6.2.4)')
                if stride is None and size % 4 and count > 1:
                    raise CheckFailed(f'{label}: accessor {i} (a vertex attribute) packs {size}-byte elements without a '
                                      'byteStride, so they are not 4-byte aligned (glTF 2.0 3.6.2.4)')
                if bv.get('target', 34962) != 34962:
                    raise CheckFailed(f'{label}: accessor {i} (a vertex attribute) sits in a buffer view whose target '
                                      'is not ARRAY_BUFFER')
            if 'index' in kinds:
                if 'byteStride' in bv:
                    raise CheckFailed(f'{label}: accessor {i} (indices) sits in buffer view {a["bufferView"]}, which '
                                      'defines byteStride (glTF 2.0 forbids byteStride on index data)')
                if a['componentType'] not in (5121, 5123, 5125) or a['type'] != 'SCALAR':
                    raise CheckFailed(f'{label}: accessor {i} (indices) is not an unsigned scalar')
                if bv.get('target', 34963) != 34963:
                    raise CheckFailed(f'{label}: accessor {i} (indices) sits in a buffer view whose target is not '
                                      'ELEMENT_ARRAY_BUFFER')
        if 'sparse' in a:
            _check_sparse(js, blob, i, label)
    for mi, m in enumerate(js.get('meshes', [])):
        for pi, p in enumerate(m.get('primitives', [])):
            attrs = p.get('attributes') or {}
            ref = 'POSITION' if 'POSITION' in attrs else next(iter(attrs), None)
            if ref is None:
                continue
            pc = accs[attrs[ref]].get('count')
            for k, v in attrs.items():
                if accs[v].get('count') != pc:
                    raise CheckFailed(f'{label} mesh {mi} prim {pi}: attribute {k} count {accs[v].get("count")} '
                                      f'does not match {ref} count {pc}')
            for ti, t in enumerate(p.get('targets') or []):
                for k, v in t.items():
                    if accs[v].get('count') != pc:
                        raise CheckFailed(f'{label} mesh {mi} prim {pi}: morph target {ti} {k} count '
                                          f'{accs[v].get("count")} does not match {ref} count {pc}')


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
    if not len(tris) or not _is_int(target) or target < 1:
        raise CheckFailed(f'invalid decimation target {target!r} for {len(tris)} triangles')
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
    if not ok.any():
        raise CheckFailed(f'every one of the {len(W)} source triangles repeats a welded corner: no face to decimate')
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


def surface_samples(P, T, area_samples=AREA_SAMPLES, centroid_cap=CENTROID_CAP):
    """Deterministic sample points on (P, T): every welded vertex the triangles use (a lone spiked vertex is never sampled
    away), every face centroid up to centroid_cap (a fixed-seed pick past it), and area_samples area-weighted interior
    points (a folded quad keeps its corners but moves its face)."""
    P32 = np.asarray(P, np.float32).reshape(-1, 3)
    T = np.asarray(T, np.int64).reshape(-1, 3)
    if not len(P32):
        return np.zeros((0, 3), np.float64)
    rng = np.random.default_rng(4043)
    parts = [weld(P32[np.unique(T)] if len(T) else P32)[0].astype(np.float64)]
    if len(T):
        ct = T if len(T) <= centroid_cap else T[np.sort(rng.choice(len(T), centroid_cap, replace=False))]
        parts.append((P32[ct[:, 0]].astype(np.float64) + P32[ct[:, 1]] + P32[ct[:, 2]]) / 3.0)
        areas = 0.5 * np.linalg.norm(np.cross(P32[T[:, 1]] - P32[T[:, 0]], P32[T[:, 2]] - P32[T[:, 0]]), axis=1)
        cdf = np.cumsum(areas, dtype=np.float64)
        total = float(cdf[-1])
        if area_samples > 0 and total > 0.0:
            u = rng.uniform(0.0, total, size=area_samples)
            tri_idx = np.minimum(np.searchsorted(cdf, u, side='right'), len(T) - 1)
            r1 = np.sqrt(rng.random(area_samples))
            r2 = rng.random(area_samples)
            t_pick = T[tri_idx]
            parts.append((1.0 - r1)[:, None] * P32[t_pick[:, 0]]
                         + (r1 * (1.0 - r2))[:, None] * P32[t_pick[:, 1]]
                         + (r1 * r2)[:, None] * P32[t_pick[:, 2]])
    return np.vstack(parts)


def _dot(u, v):
    return np.einsum('ij,ij->i', u, v)


def _tri_frames(A, B, C):
    """Per-triangle (A, AB, AC, N = AB x AC, |AB|^2, |AC|^2, AB.AC, |N|^2): everything _frame_dist2 needs that does not
    depend on the point."""
    AB, AC = B - A, C - A
    N = np.cross(AB, AC)
    return A, AB, AC, N, _dot(AB, AB), _dot(AC, AC), _dot(AB, AC), _dot(N, N)


def _frame_dist2(p, A, AB, AC, N, ab2, ac2, abac, nn):
    """Squared distance from point p to triangle (A, A + AB, A + AC), row by row, exactly, from four dot products per
    row. A proper triangle gives its plane distance (from the normal, so a point on the face is at 0 without
    cancellation) when the point projects inside it, else the nearest of its three edges. A degenerate one (a repeated
    or collinear corner: A == B != C, A == C != B, B == C != A or A == B == C) is only its edges, so the answer is the
    exact point-to-segment or point-to-point distance (a point on segment AB is at 0) and nothing divides by zero."""
    ap = p - A
    ap2, d1, d2, h = _dot(ap, ap), _dot(ap, AB), _dot(ap, AC), _dot(ap, N)

    def seg(base2, lin, len2):           # |q - t e|^2 at the nearest t in [0, 1], from |q|^2, q.e and |e|^2
        t = np.clip(lin / np.where(len2 > 0, len2, 1.0), 0.0, 1.0)
        return base2 - 2.0 * t * lin + t * t * len2

    bc2 = ab2 + ac2 - 2.0 * abac                                   # BC = AC - AB, and BP = AP - AB
    best = np.minimum(np.minimum(seg(ap2, d1, ab2), seg(ap2, d2, ac2)),
                      seg(ap2 - 2.0 * d1 + ab2, d2 - d1 - abac + ab2, bc2))
    proper = nn > 1e-12 * ab2 * ac2                                # a sliver thinner than 1e-6 rad counts as its edges
    ds = np.where(proper, nn, 1.0)
    v = (ac2 * d1 - abac * d2) / ds                                # barycentric coordinates of the projection
    w = (ab2 * d2 - abac * d1) / ds
    inside = proper & (v >= 0) & (w >= 0) & (v + w <= 1)
    return np.maximum(np.where(inside, np.minimum(h * h / ds, best), best), 0.0)


def _point_to_tris_dist(pts, P_to, T_to):
    """Exact Euclidean distance from each point in pts (M,3) to triangle mesh (P_to, T_to), every pair, in plain numpy.
    Meant for small meshes and for checking the grid and the BVH; deviation() uses those for real ships."""
    pts = np.asarray(pts, np.float64).reshape(-1, 3)
    P_to = np.asarray(P_to, np.float64).reshape(-1, 3)
    T_to = np.asarray(T_to, np.int64).reshape(-1, 3)
    if not len(pts):
        return np.zeros(0, np.float64)
    if not len(T_to):
        return np.full(len(pts), np.inf, np.float64)
    fr = _tri_frames(P_to[T_to[:, 0]], P_to[T_to[:, 1]], P_to[T_to[:, 2]])
    best = np.full(len(pts), np.inf, np.float64)
    tstep = min(len(T_to), GRID_CHUNK)
    pstep = max(1, GRID_CHUNK // tstep)
    for i in range(0, len(pts), pstep):
        p = pts[i:i + pstep]
        for j in range(0, len(T_to), tstep):
            k = min(tstep, len(T_to) - j)
            rows = np.tile(np.arange(j, j + k), len(p))
            d2 = _frame_dist2(np.repeat(p, k, axis=0), *(f[rows] for f in fr))
            best[i:i + pstep] = np.minimum(best[i:i + pstep], d2.reshape(len(p), k).min(axis=1))
    return np.sqrt(best)


def _grid_budget(what, n, budget, tris):
    return CheckFailed(f'surface deviation in plain NumPy needs {n} {what} for {tris} triangles ({budget} allowed): '
                       'too large for plain Python, so it is not passed; run it under Blender: blender -b '
                       '--factory-startup --python-exit-code 1 -P tools/recipe/decimate_hull_glb.py -- --verify-only '
                       'ORIG OUT')


def _grid_dist(pts, P, T, radius):
    """Distance from each point to the triangle mesh (P, T): exact where it is at most radius, inf where it is farther.
    A uniform grid in plain NumPy: every triangle is listed in each cell its box, grown by radius, touches, so a point's
    own cell lists every triangle within radius of it and one lookup settles it. Raises CheckFailed past the grid budget
    instead of returning a guess."""
    n = len(pts)
    best = np.full(n, np.inf)
    if not n or not len(T):
        return best
    A, B, C = P[T[:, 0]], P[T[:, 1]], P[T[:, 2]]
    tlo, thi = np.minimum(np.minimum(A, B), C), np.maximum(np.maximum(A, B), C)
    fr = _tri_frames(A, B, C)
    del B, C
    cell = max(2.0 * radius, 0.5 * float(np.median((thi - tlo).max(axis=1))))   # half a triangle: fewest tests
    if not (np.isfinite(cell) and cell > 0 and np.isfinite(pts).all() and np.isfinite(tlo).all() and np.isfinite(thi).all()):
        raise CheckFailed('surface deviation: the mesh or its samples are not finite')
    origin = np.minimum(tlo.min(axis=0) - radius, pts.min(axis=0))
    ilo = np.floor((tlo - radius - origin) / cell).astype(np.int64)
    ihi = np.floor((thi + radius - origin) / cell).astype(np.int64)
    q = np.floor((pts - origin) / cell).astype(np.int64)
    dims = np.maximum(ihi.max(axis=0), q.max(axis=0)) + 1
    if int(dims[0]) * int(dims[1]) * int(dims[2]) >= 1 << 62:
        raise _grid_budget('grid cells', int(dims[0]) * int(dims[1]) * int(dims[2]), 1 << 62, len(T))
    ext = ihi - ilo + 1
    per = ext[:, 0] * ext[:, 1] * ext[:, 2]
    total = int(per.sum())
    if total > GRID_CELL_BUDGET:
        raise _grid_budget('grid entries', total, GRID_CELL_BUDGET, len(T))
    tid = np.repeat(np.arange(len(T), dtype=np.int64), per)
    local = np.arange(total, dtype=np.int64) - np.repeat(np.cumsum(per) - per, per)
    yz = (ext[:, 1] * ext[:, 2])[tid]
    z = ext[tid, 2]
    key = ((ilo[tid, 0] + local // yz) * dims[1] + ilo[tid, 1] + (local % yz) // z) * dims[2] + ilo[tid, 2] + local % z
    del local, yz, z
    order = np.argsort(key, kind='stable')
    key, tid = key[order], tid[order]
    del order
    ustart = np.flatnonzero(np.r_[True, key[1:] != key[:-1]])
    ukey = key[ustart]
    ucount = np.diff(np.r_[ustart, len(key)])
    qkey = (q[:, 0] * dims[1] + q[:, 1]) * dims[2] + q[:, 2]
    pos = np.minimum(np.searchsorted(ukey, qkey), len(ukey) - 1)
    cnt = np.where(ukey[pos] == qkey, ucount[pos], 0)
    pairs = int(cnt.sum())
    if pairs > GRID_PAIR_BUDGET:
        raise _grid_budget('point-triangle tests', pairs, GRID_PAIR_BUDGET, len(T))
    ends = np.cumsum(cnt)
    i = 0
    while i < n:
        base = int(ends[i - 1]) if i else 0
        j = max(i + 1, int(np.searchsorted(ends, base + GRID_CHUNK, side='right')))
        c = cnt[i:j]
        tot = int(c.sum())
        if tot:
            first = np.cumsum(c) - c
            pid = np.repeat(np.arange(i, j), c)
            tri = tid[np.repeat(ustart[pos[i:j]], c) + np.arange(tot) - np.repeat(first, c)]
            d2 = _frame_dist2(pts[pid], *(f[tri] for f in fr))
            nz = c > 0
            best[i:j][nz] = np.minimum.reduceat(d2, first[nz])
        i = j
    d = np.sqrt(best)
    d[d > radius] = np.inf
    return d


def deviation(P_from, T_from, P_to, T_to, span=None, engine=None, area_samples=AREA_SAMPLES):
    """Distances from surface_samples of (P_from, T_from) to the surface (P_to, T_to). engine 'bvh', the default under
    Blender, gives every distance exactly. 'grid', the default in plain Python, is exact up to DEV_MAX_TOL of span and inf
    beyond it, which fails the max check just the same, and raises CheckFailed for a mesh past its budget rather than
    pass it. 'brute' tries every pair (small meshes only). span defaults to the longest side of both meshes' box."""
    pts = surface_samples(P_from, T_from, area_samples)
    if not len(pts):
        return np.zeros(0, np.float64)
    P_to = np.asarray(P_to, np.float64).reshape(-1, 3)
    T_to = np.asarray(T_to, np.int64).reshape(-1, 3)
    engine = engine or ('bvh' if bpy is not None else 'grid')
    if engine == 'bvh':
        tree = _bvh(P_to, T_to)
        find = tree.find_nearest
        return np.fromiter((h[3] if h[0] is not None else np.inf for h in map(find, pts.tolist())),
                           dtype=np.float64, count=len(pts))
    if engine == 'brute':
        return _point_to_tris_dist(pts, P_to, T_to)
    if engine != 'grid':
        raise ValueError(f'unknown deviation engine {engine!r}')
    if span is None:
        both = np.vstack([np.asarray(P_from, np.float64).reshape(-1, 3), P_to])
        span = float((both.max(axis=0) - both.min(axis=0)).max())
    if not span > 0:
        span = 1.0
    d = np.full(len(pts), np.inf)
    todo = np.arange(len(pts))
    for frac in (DEV_TOL / 4, DEV_TOL, DEV_MAX_TOL):   # most points settle in the cheap first pass
        d[todo] = _grid_dist(pts[todo], P_to, T_to, frac * span)
        todo = todo[~np.isfinite(d[todo])]
        if not len(todo):
            break
    return d


def _dev_stats(dist, span, engine):
    """Report numbers for one direction; with an inf (a point farther than the grid looks) p99 takes a real sample."""
    finite = bool(np.isfinite(dist).all())
    p99 = float(np.percentile(dist, 99)) if finite else float(np.percentile(dist, 99, method='higher'))
    top = float(dist.max())
    return {'engine': engine, 'samples': int(len(dist)), 'mean': float(dist.mean()) if finite else float('inf'),
            'p99': p99, 'max': top, 'p99_frac': p99 / span, 'max_frac': top / span}


def _pct(frac):
    return f'{frac:.4%}' if np.isfinite(frac) else f'more than {DEV_MAX_TOL:.0%}'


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
    check_layout(src_js, src_blob, 'the source glb')
    d = _diff(_strip(src_js), _strip(out_js))
    if d:
        raise CheckFailed('glTF JSON changed outside accessors and buffers: ' + d)
    if len(src_js['accessors']) != len(out_js.get('accessors', [])) or \
            len(src_js['bufferViews']) != len(out_js.get('bufferViews', [])):
        raise CheckFailed('accessor or buffer view count changed')
    out_bufs = out_js.get('buffers', [])
    if len(out_bufs) != 1 or not _is_int(out_bufs[0].get('byteLength')) or \
            not 0 <= len(out_blob) - out_bufs[0]['byteLength'] < 4:
        raise CheckFailed('the buffer does not fill the binary chunk')
    check_layout(out_js, out_blob, 'the output glb')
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
    lo0, hi0 = ship_extent(src_js)
    span = float((hi0 - lo0).max())
    if not (np.isfinite(span) and span > 0):
        raise CheckFailed(f'the source ship has no extent to measure deviation against ({span})')
    engine = 'bvh' if bpy is not None else 'grid'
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
        P0 = read_accessor(src_js, src_blob, p_src['attributes']['POSITION']).astype(np.float64)
        T0 = read_accessor(src_js, src_blob, p_src['indices']).reshape(-1, 3)
        T0 = T0[distinct(T0)]
        P1 = read_accessor(out_js, out_blob, p['attributes']['POSITION']).astype(np.float64)
        T1 = read_accessor(out_js, out_blob, p['indices']).reshape(-1, 3)
        if blender and not blender_validate(P1, T1):
            raise CheckFailed(f'{where}: Blender had to repair the rewritten triangles (mesh.validate)')
        # Both ways, always (plain Python included): the vertices alone pass a folded quad, p99 alone passes a lone spike.
        for way, (Pa, Ta, Pb, Tb) in (('source_to_out', (P0, T0, P1, T1)), ('out_to_source', (P1, T1, P0, T0))):
            h[way] = _dev_stats(deviation(Pa, Ta, Pb, Tb, span=span, engine=engine), span, engine)
            if not h[way]['p99_frac'] <= DEV_TOL:
                raise CheckFailed(f'{where}: surface deviation {way} p99 is {_pct(h[way]["p99_frac"])} of the ship '
                                  f'(limit {DEV_TOL:.1%})')
            if not h[way]['max_frac'] <= DEV_MAX_TOL:
                raise CheckFailed(f'{where}: surface deviation {way} max is {_pct(h[way]["max_frac"])} of the ship '
                                  f'(limit {DEV_MAX_TOL:.0%}): a lone spike or dent')
        before[f'{mi}:{pi}'], after[f'{mi}:{pi}'] = h0, h
    lo1, hi1 = ship_extent(out_js)
    ship_delta = float(max(np.abs(lo1 - lo0).max(), np.abs(hi1 - hi0).max()) / span)
    if ship_delta >= BBOX_TOL:
        raise CheckFailed(f'ship bounding box moved {ship_delta:.4%}')
    how = 'Blender BVH' if engine == 'bvh' else 'a NumPy grid'
    checks = 'run' if blender else f'skipped (mesh.validate needs Blender; the surface deviation ran with {how})'
    return {'rewritten': rewritten, 'ship_bbox_delta_frac': ship_delta, 'frozen_json_identical': True,
            'blender_checks': checks, 'deviation_engine': engine, 'health_before': before, 'health_after': after}


# ------------------------------------------------------------------------------------------------ files

FILE_ATTRIBUTE_REPARSE_POINT = 0x0400
WIN_DEVICES = frozenset({'CON', 'PRN', 'AUX', 'NUL', 'CONIN$', 'CONOUT$'}
                        | {f'{p}{d}' for p in ('COM', 'LPT') for d in '123456789¹²³'})
WIN_RESERVED_CHARS = re.compile(r'[<>:"/\\|?*\x00-\x1f]')
SHORT_NAME_ALIAS = re.compile(r'~[0-9]')


def _name_problem(name):
    """Why Windows could read one path part as some other file, or ''. These rules hold on every system, so a staging
    folder stays portable. The 8.3 rule runs on every part as typed and again after resolve(): resolve() spells out an
    existing alias (LONGDI~1 becomes longdirectory), so only the typed check sees one, and a ~N still in the resolved
    path is a part that does not exist yet, where creating it could open whichever file owns that short name."""
    if name in ('.', '..'):
        return ''
    if not name:
        return 'is empty'
    if name[-1] in '. ':
        return 'ends in a dot or a space, which Windows drops, so it names another file'
    if WIN_RESERVED_CHARS.search(name):
        return 'holds a character Windows reserves (a colon names an NTFS stream of another file)'
    if name.split('.')[0].rstrip(' ').upper() in WIN_DEVICES:
        return 'is a Windows device name'
    if SHORT_NAME_ALIAS.search(name):
        return 'looks like an 8.3 short name (~N), which can be another name for an existing file'
    return ''


def _parts(path):
    p = Path(path)
    return p.parts[1:] if p.anchor else p.parts


def _is_link(path):
    """True for a symbolic link, an NTFS junction or any other Windows reparse point. Path.is_junction() needs Python
    3.12 and Blender 4.5 bundles 3.11.15, so this reads the reparse-point bit (0x400) from os.lstat, which never follows
    the link, with GetFileAttributesW when the stat result lacks it. A path that cannot be read counts as a link, so
    nothing is written through it."""
    p = os.fspath(path)
    try:
        st = os.lstat(p)
    except (FileNotFoundError, NotADirectoryError):
        return False
    except OSError:
        return True
    if stat.S_ISLNK(st.st_mode):
        return True
    if os.name != 'nt':
        return False
    attrs = getattr(st, 'st_file_attributes', None)
    if attrs is None:
        attrs = _win_file_attributes(p)
    return bool(attrs & FILE_ATTRIBUTE_REPARSE_POINT)


def _win_file_attributes(p):
    import ctypes
    from ctypes import wintypes
    get = ctypes.WinDLL('kernel32', use_last_error=True).GetFileAttributesW
    get.argtypes, get.restype = [wintypes.LPCWSTR], wintypes.DWORD
    attrs = get(p)
    return FILE_ATTRIBUTE_REPARSE_POINT if attrs == 0xFFFFFFFF else attrs


def _chain(path):
    """The path and each of its ancestors, both as typed (from the working folder) and as os.path.abspath spells them, so
    a link the typed path walks through before a '..' is seen too."""
    raw = Path(path)
    if not raw.is_absolute():
        raw = Path.cwd() / raw
    cur = Path(raw.anchor)
    out = [cur]
    for part in raw.parts[1:]:
        cur = cur / part
        out.append(cur)
    lex = Path(os.path.abspath(path))
    out += [lex, *lex.parents]
    return list(dict.fromkeys(out))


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


def _check_dest(path, label):
    """Validate one write destination before anything is written. Refuses a part Windows could read as another file, a
    link, junction or reparse point on the path or any existing ancestor, an ancestor that is a file, and anything inside
    a Godot project. Every part is checked as typed (relative parts and, for an absolute path, every folder from the
    drive down) before resolution and again resolved. Returns the resolved path the collision checks compare (Windows
    paths compare without case)."""
    for name in _parts(path):
        why = _name_problem(name)
        if why:
            raise CheckFailed(f'{label} {path}: the part {name!r} {why}')
    for p in _chain(path):
        if _is_link(p):
            raise CheckFailed(f'{label} {path} runs through a link or junction at {p}: refusing to write through it')
    res = Path(path).resolve(strict=False)
    for name in _parts(res):
        why = _name_problem(name)
        if why:
            raise CheckFailed(f'{label} {res}: the part {name!r} {why}')
    for p in res.parents:
        if p.exists() and not p.is_dir():
            raise CheckFailed(f'{label} has non-directory ancestor {p}')
    gp = godot_project_root(path)
    if gp is not None:
        raise CheckFailed(f'{label} is inside the Godot project at {gp}: stage the result outside the game tree')
    return res


def check_paths(src, out_dir, report=None):
    src_raw = Path(src)
    if _is_link(src_raw) or not src_raw.is_file() or src_raw.suffix.lower() != '.glb':
        raise CheckFailed(f'the source must be a real .glb file: {src_raw}')
    src_res = src_raw.resolve()
    out_res = _check_dest(out_dir, '--out')
    if _is_same_or_inside(out_res, src_res.parent) or _is_same_or_inside(src_res, out_res):
        raise CheckFailed('--out is the source folder or inside it: this tool never writes in place')
    if out_res.exists() and (not out_res.is_dir() or any(out_res.iterdir())):
        raise CheckFailed(f'--out must be a new or empty folder: {out_res}')
    out_glb = _check_dest(out_res / src_res.name, 'the output glb')
    rep_raw = Path(report) if report else out_res / 'decimate_report.json'
    rep_res = _check_dest(rep_raw, '--report')
    if _is_same_or_inside(rep_res, src_res.parent) or rep_res == src_res:
        raise CheckFailed(f'--report collides with the source folder or file ({rep_res}): this tool never writes in place')
    if os.path.lexists(rep_raw) or os.path.lexists(rep_res):
        raise CheckFailed(f'--report already exists ({rep_res}): refusing to overwrite it')
    if rep_res == out_glb or rep_res == out_res or _is_same_or_inside(out_res, rep_res):
        raise CheckFailed(f'--report collides with --out or the output glb ({rep_res})')
    return src_res, out_res, rep_res


def sibling_pairs(src, out_dir, js):
    """[(source file, destination)]: every regular file beside the glb, then each ../shared_inside/ map it names."""
    src, out_dir = Path(src).resolve(), Path(out_dir).resolve(strict=False)
    pairs, seen = [], set()
    for f in sorted(src.parent.iterdir()):
        if f.name == src.name:
            continue
        if f.name.lower() == 'project.godot':
            raise CheckFailed(f'{f.name} (a project.godot) sits beside the source: copying it would make the staging '
                              'folder a Godot project, so this tool refuses the folder')
        if f.is_dir() and not _is_link(f):
            continue
        if _is_link(f) or not f.is_file():
            raise CheckFailed(f'{f.name} beside the source is a link, a junction or not a regular file')
        pair = (f.resolve(), out_dir / f.name)
        pairs.append(pair)
        seen.add(pair)
    for uri, kind in image_uris(js):
        if kind == 'local':
            s = src.parent / uri
            if _is_link(s) or not s.is_file():
                raise CheckFailed(f'image {uri} is missing or linked beside the source')
        else:
            fname = SHARED_URI.fullmatch(uri).group(1)
            s = src.parent.parent / 'shared_inside' / fname
            if _is_link(s) or not s.is_file():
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
    out_res = _check_dest(out_dir, '--out')
    rep_res = _check_dest(report_path, '--report')
    out_glb = _check_dest(out_res / src_res.name, 'the output glb')
    pairs = sibling_pairs(src_res, out_res, js)
    input_files = {src_res} | {s for s, _ in pairs}

    if rep_res in input_files or _is_same_or_inside(rep_res, src_res.parent):
        raise CheckFailed(f'--report collides with a source input ({rep_res}): this tool never writes in place')
    if os.path.lexists(rep_res):
        raise CheckFailed(f'--report already exists ({rep_res}): refusing to overwrite it')
    if out_glb in input_files or _is_same_or_inside(out_glb, src_res.parent):
        raise CheckFailed(f'output glb collides with a source input ({out_glb}): this tool never writes in place')
    if os.path.lexists(out_glb):
        raise CheckFailed(f'output glb already exists ({out_glb}): refusing to overwrite it')

    shared_dir = out_res.parent / 'shared_inside'
    if any(dst.parent == shared_dir for _, dst in pairs):
        _check_dest(shared_dir, 'the ../shared_inside/ destination')
        if shared_dir.exists() and not shared_dir.is_dir():
            raise CheckFailed(f'{shared_dir} exists and is not a folder')

    dst_owners = {out_glb: src_res, rep_res: None}
    for s_res, dst_raw in pairs:
        dst_res = _check_dest(dst_raw, 'destination')
        if _is_same_or_inside(dst_res, src_res.parent) or dst_res in input_files:
            raise CheckFailed(f'destination {dst_res} collides with source input {s_res}: this tool never writes in place')
        if _is_same_or_inside(dst_res, rep_res) or _is_same_or_inside(rep_res, dst_res):
            raise CheckFailed(f'--report ({rep_res}) collides with sibling destination {dst_res}')
        if dst_res in dst_owners and dst_owners[dst_res] != s_res:
            raise CheckFailed(f'destination {dst_res} collides with another write target')
        dst_owners[dst_res] = s_res
        if os.path.lexists(dst_raw):
            if not dst_raw.is_file() or sha(s_res) != sha(dst_res):
                raise CheckFailed(f'{dst_res} already exists and differs from {s_res}: refusing to overwrite it')
    return pairs


def copy_siblings(src, out_dir, js):
    """Copy, then hash-check, every sibling. A destination that exists must already be identical, and a new one is
    published exclusively (publish_new), so nothing is overwritten."""
    copied = {}
    for s, dst in sibling_pairs(src, out_dir, js):
        if os.path.lexists(dst):
            if _is_link(dst) or not dst.is_file() or sha(s) != sha(dst):
                raise CheckFailed(f'{dst} already exists and differs from {s}: refusing to overwrite it')
        else:
            dst.parent.mkdir(parents=True, exist_ok=True)
            publish_new(dst, src=s)
        copied[dst.resolve(strict=False).relative_to(out_dir.parent).as_posix()] = s.stat().st_size
    check_siblings(src, out_dir, js)
    return copied


def check_siblings(src, out_dir, js):
    """Raise unless every sibling of the source sits beside the output, byte for byte."""
    pairs = sibling_pairs(src, out_dir, js)
    for s, dst in pairs:
        if _is_link(dst) or not dst.is_file() or sha(s) != sha(dst):
            raise CheckFailed(f'{dst.name} beside the output is missing or differs from the source copy')
    return len(pairs)


# ------------------------------------------------------------------------------------------------ the run

def decimate_file(src, out_dir, hull_cap, inside_ratio=0.0, report=None, log=print, decimator=None):
    """Decimate, verify and stage one ship. decimator defaults to Blender's collapse; the self-test passes a stand-in."""
    src, out_dir, report_path = check_paths(src, out_dir, report)
    t_start = time.time()
    js, blob = read_glb(src)
    check_layout(js, blob, 'the source glb')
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
    publish_new(out_dir / src.name, data)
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
    publish_new(report_path, json.dumps(rep, indent=1).encode('utf-8'))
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
    ap.add_argument('--verify-only', nargs=2, metavar=('ORIG', 'OUT'),
                    help='verify an output against its source (plain Python up to the NumPy deviation budget, '
                         'Blender for larger ships; never a PASS without the surface deviation)')
    a = ap.parse_args(argv)
    try:
        if a.verify_only:
            res = verify_files(*a.verify_only)
            print(json.dumps(res, indent=1))
            print(f'[decimate] verify PASS: {len(res["rewritten"])} primitive(s) rewritten, everything else identical, '
                  f'surface deviation by {res["deviation_engine"]}')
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
