"""Blender 4.5, headless. Simplify a stage 7 hull without round-tripping its scene.

blender -b -t 4 --factory-startup --python-exit-code 1 -P decimate_hull_glb.py -- CODE.glb --out scratch/CODE [--hull-cap 250000]

Only for static, indexed, tightly packed stage 7 geometry. The target is
soft: keep the geometry if a safe collapse isn't available. This is lossy
geometry, with unchanged paint files and original samples at every survivor.
"""
import argparse
import copy
import json
from pathlib import Path
import shutil
import struct
import sys

import bpy
import numpy as np


def check(ok, message):
    if not ok:
        raise ValueError(message)


def dot(x, y):
    return np.einsum('ij,ij->i', x, y)


def area(values, faces):
    a, b, c = (values[i].astype(np.float64) for i in faces.T)
    return np.cross(b - a, c - a)


def edges(f):
    return f.ravel(), f[:, [1, 2, 0]].ravel()


def edge_keys(a, b):
    return (a.astype(np.int64) << 32) | b


def weld_map(x):
    # Compare exact positions, including treating signed zeros as equal.
    keys = (x + np.float32(0)).view('V12').ravel()
    _, first, inv, count = np.unique(keys, return_index=True, return_inverse=True,
                                     return_counts=True)
    return first[inv].astype('i4'), count[inv]


def irregular(a, b):
    # A closed oriented surface has exactly one edge in each direction.
    key = edge_keys(np.minimum(a, b), np.maximum(a, b))
    order = key.argsort(kind='stable')
    key = key[order]
    start = np.flatnonzero(np.r_[True, key[1:] != key[:-1]])
    pair = np.diff(np.r_[start, len(key)]) == 2
    i = start[pair]
    pair[pair] = a[order[i]] != a[order[i + 1]]
    return order[start[~pair]]


def protect(x, f, weld, copies):
    # Only regular two-sided seams may shorten. Freeze chart junctions, true
    # boundaries, non-manifold edges and the six extrema of the hull.
    fixed = copies > 2
    a, b = edges(f)
    u, v = weld[a], weld[b]
    bad = irregular(u, v)
    fixed[u[bad]] = fixed[v[bad]] = True
    fixed[weld[x.argmin(0)]] = fixed[weld[x.argmax(0)]] = True

    # Each side of a simple seam is a linked list in face winding order.
    # A collapse must advance one side and retreat on the other.
    border = irregular(a, b)
    i, j = a[border], b[border]
    fixed[weld[(np.bincount(i, minlength=len(x)) != 1) & (copies == 2)]] = True
    fixed[weld[(np.bincount(j, minlength=len(x)) != 1) & (copies == 2)]] = True
    fixed[weld[i[copies[i] == 1]]] = True
    fixed[weld[j[copies[j] == 1]]] = True
    ids = np.arange(len(x), dtype='i4')
    twin = ids.copy()
    twin[weld] = ids
    other = ids != weld
    twin[other] = weld[other]
    forward, back = ids.copy(), ids.copy()
    forward[i], back[j] = j, i
    return fixed[weld], twin, forward, back


def candidates(f, x, normal, weld, copies, fixed, twin, forward, back, retry, avoid):
    # Collapse to an existing endpoint. Bias against long edges, sharp
    # differences in shading, and motion out of the local tangent plane.
    a, b = edges(f)
    keep = (~fixed[a]) & (~fixed[b]) & (copies[a] == 1) & (retry[a] <= 0) & (avoid[a] != b)
    a, b = a[keep], b[keep]
    seam = np.flatnonzero((copies == 2) & ~fixed & (weld < twin) & (retry <= 0)).astype('i4')
    end = forward[seam]
    ok = (~fixed[end]) & (copies[end] == 2) & (back[twin[seam]] == twin[end])
    a, b = np.r_[a, seam[ok]], np.r_[b, end[ok]]
    dx = x[a] - x[b]
    dn = normal[a] - normal[b]
    cost = dot(dx, dx) * (1 + 64 * dot(dn, dn)) + 128 * dot(dx, normal[a]) ** 2
    score = np.full(len(x), np.inf, dtype='f4')
    np.minimum.at(score, a, cost)
    dest = np.arange(len(x), dtype='i4')
    best = cost == score[a]
    dest[a[best]] = b[best]

    # Independent sources: at most one corner changes on any triangle.
    # Break ties deterministically even on a perfectly regular grid.
    # A monotone tie-break can reduce an entire planar grid to one candidate.
    tie = (np.arange(len(x), dtype='i8') * 2654435761) & 0xffffffff
    rank = (score.view('u4').astype('i8') << 32) | tie
    g = weld[f]
    low = rank[g].min(axis=1)
    eligible = np.isfinite(score)
    for col in g.T:
        eligible[col[rank[col] != low]] = False
    source = np.flatnonzero(eligible)
    # Avoid folding several neighborhoods onto one vertex in the same pass.
    _, first = np.unique(weld[dest[source]], return_index=True)
    return source[first], dest, score


def valid_moves(f, x, uv, source, dest, weld, twin):
    # Test each affected triangle against its original orientation in both
    # spaces. A surviving triangle may neither flatten nor flip.
    active = np.zeros(len(x), bool)
    active[source] = True
    change = active[weld[f]]
    rows, corners = np.nonzero(change)
    old = f[rows]
    new = old.copy()
    src = old[np.arange(len(rows)), corners]
    paired = source[twin[source] != source]
    dest[twin[paired]] = twin[dest[paired]]
    new[np.arange(len(rows)), corners] = dest[src]
    a, b, c = new.T
    gone = (a == b) | (b == c) | (a == c)
    count = np.bincount(weld[src[gone]], minlength=len(x))
    active &= count == 2
    old, new, src = old[~gone], new[~gone], src[~gone]
    n, m = area(x, old), area(x, new)
    t, u = area(uv, old), area(uv, new)
    good = dot(n, m) > 0.6 * np.sqrt(dot(n, n) * dot(m, m))
    good &= t * u > 0
    # Bound changes in texel density to avoid stretching a baked feature.
    ratio = np.abs(u) * np.sqrt(dot(n, n))
    base = np.abs(t) * np.sqrt(dot(m, m))
    good &= (ratio > 0.5 * base) & (ratio < 2 * base)
    active[weld[src[~good]]] = False
    return source[active[source]]


def apply_moves(f, source, dest, weld, twin):
    # Reject collisions in the welded one-ring, including simultaneous
    # collapses that would introduce a new non-manifold edge.
    while len(source):
        move = np.arange(len(weld), dtype='i4')
        move[source], move[twin[source]] = dest[source], dest[twin[source]]
        a, b, c = move[f].T
        new = move[f[(a != b) & (b != c) & (a != c)]]
        target = weld[dest[source]]
        changed = np.zeros(len(weld), bool)
        changed[target] = True
        i, j = edges(weld[new])
        incident = changed[i] | changed[j]
        i, j = i[incident], j[incident]
        bad = irregular(i, j)
        if not len(bad):
            return new, move
        changed[i[bad]] = changed[j[bad]] = False
        source = source[changed[target]]
    return f, None


def collapse(attrs, f, cap):
    # Blender's modifier delimiters do not pin UVs in COLLAPSE mode. Use
    # Blender's bundled NumPy for synchronized indexed edge collapses instead.
    x, uv, normal = (attrs[k] for k in ('POSITION', 'TEXCOORD_0', 'NORMAL'))
    weld, copies = weld_map(x)
    fixed, twin, forward, back = protect(x, f, weld, copies)
    retry = np.zeros(len(x), 'i4')
    avoid = np.full(len(x), -1, 'i4')
    stalled = 0
    while len(f) > cap and stalled < 5:
        choices, dest, score = candidates(f, x, normal, weld, copies, fixed, twin, forward, back, retry, avoid)
        source = valid_moves(f, x, uv, choices, dest, weld, twin)
        # Skip rejected minima for a few rounds so their neighbors can move.
        retry -= 1
        retry[choices] = 4
        avoid[choices] = dest[choices]
        source = source[score[source].argsort()[:(len(f) - cap + 1) // 2]]
        f, move = apply_moves(f, source, dest, weld, twin)
        if move is None:
            stalled += 1
            continue
        stalled = 0
        forward, back = move[forward], move[back]
        fixed[move != np.arange(len(move))] = True
        print('hull triangles:', len(f), flush=True)
    used, indices = np.unique(f, return_inverse=True)
    return {k: v[used] for k, v in attrs.items()}, indices.reshape(-1, 3).astype('i4')


DTYPES = {5121: 'u1', 5123: '<u2', 5125: '<u4', 5126: '<f4'}
WIDTH = {'SCALAR': 1, 'VEC2': 2, 'VEC3': 3, 'VEC4': 4, 'MAT4': 16}


def unpack(raw):
    magic, version, size, n, tag = struct.unpack_from('<4sIII4s', raw)
    check((magic, version, size, tag) == (b'glTF', 2, len(raw), b'JSON'), 'expected GLB 2')
    doc = json.loads(raw[20:20+n])
    size, tag = struct.unpack_from('<I4s', raw, 20+n)
    data = memoryview(raw)[28+n:]
    check(tag == b'BIN\0' and len(data) == size and len(doc['buffers']) == 1
          and 'uri' not in doc['buffers'][0] and 0 <= size - doc['buffers'][0]['byteLength'] < 4,
          'expected one embedded geometry buffer')
    check(set(doc.get('extensionsUsed', [])) <= {'KHR_materials_emissive_strength',
          'KHR_materials_unlit'}, 'unsupported extension')
    return doc, data


def view_bytes(data, v):
    start = v.get('byteOffset', 0)
    end = start + v['byteLength']
    check(v['buffer'] == 0 and 0 <= start < end <= len(data) and 'byteStride' not in v,
          'invalid or interleaved bufferView')
    return data[start:end]


def read(doc, data, index):
    a = doc['accessors'][index]
    v = doc['bufferViews'][a['bufferView']]
    check('sparse' not in a and a.get('byteOffset', 0) == 0, 'expected dense accessor')
    arr = np.frombuffer(view_bytes(data, v), DTYPES[a['componentType']])
    return arr.reshape(a['count'], WIDTH[a['type']])


def primitives(doc):
    for mesh in doc['meshes']:
        yield from mesh['primitives']


def geometry(doc, data, p):
    check(p.get('mode', 4) == 4, 'expected triangles')
    attrs = {k: read(doc, data, i) for k, i in p['attributes'].items()}
    idx = read(doc, data, p['indices'])
    check(idx.dtype.kind == 'u' and idx.shape[1] == 1 and idx.max() < len(attrs['POSITION']),
          'invalid indices')
    for a in attrs.values():
        check(len(a) == len(attrs['POSITION']) and np.isfinite(a).all(), 'bad vertex data')
    return attrs, idx.reshape(-1, 3).astype('i4')


def pack(original, data, edits):
    doc = copy.deepcopy(original)
    updated = {}
    for i, arr in edits.items():
        a = doc['accessors'][i]
        arr = arr.astype(DTYPES[a['componentType']], copy=False).reshape(-1, WIDTH[a['type']])
        a['count'] = len(arr)
        for bound in ('min', 'max'):
            if bound in a:
                a[bound] = getattr(arr, bound)(axis=0).tolist()
        updated[a['bufferView']] = arr.tobytes()
    buf = bytearray()
    for i, v in enumerate(doc['bufferViews']):
        chunk = updated.get(i, view_bytes(data, v))
        v.update(byteOffset=len(buf), byteLength=len(chunk))
        buf.extend(chunk)
        buf.extend(b'\0' * (-len(buf) % 4))
    doc['buffers'][0]['byteLength'] = len(buf)
    meta = json.dumps(doc, separators=(',', ':'), allow_nan=False).encode()
    meta += b' ' * (-len(meta) % 4)
    return (struct.pack('<4sIII4s', b'glTF', 2, 28 + len(meta) + len(buf), len(meta), b'JSON')
            + meta + struct.pack('<I4s', len(buf), b'BIN\0') + buf)


def verify_mesh(x, f):
    # Validate the actual compacted indices in Blender, in memory only.
    mesh = bpy.data.meshes.new('hull check')
    try:
        mesh.vertices.add(len(x))
        mesh.vertices.foreach_set('co', x.ravel())
        mesh.loops.add(f.size)
        mesh.loops.foreach_set('vertex_index', f.ravel())
        mesh.polygons.add(len(f))
        mesh.polygons.foreach_set('loop_start', np.arange(0, f.size, 3, dtype='i4'))
        mesh.update(calc_edges=True)
        check(not mesh.validate(verbose=True), 'Blender had to repair hull topology')
    finally:
        bpy.data.meshes.remove(mesh)


def health(attrs, f):
    x = attrs['POSITION']
    weld, _ = weld_map(x)
    a, b = edges(f)
    u, v = weld[a], weld[b]
    bad = irregular(u, v)
    uv = area(attrs['TEXCOORD_0'], f)
    print('split edges:', len(irregular(a, b)), 'irregular welded edges:', len(bad),
          'UV zero / positive / negative:', (uv == 0).sum(), (uv > 0).sum(), (uv < 0).sum())
    # Compare by endpoint positions since vertex IDs change after compaction.
    return {tuple(sorted((tuple(x[u[i]]), tuple(x[v[i]])))) for i in bad}


def verify(original, data, raw, edits):
    out, binary = unpack(raw)
    # Allow only packing offsets, edited accessor bounds and lengths to
    # change. Compare the entire remaining JSON tree, including nested extras.
    expected = copy.deepcopy(original)
    expected['buffers'][0]['byteLength'] = len(binary)
    changed = set()
    for i, arr in edits.items():
        a = expected['accessors'][i]
        changed.add(a['bufferView'])
        actual = read(out, binary, i)
        check(np.array_equal(actual.ravel(), arr.ravel()), 'geometry round trip failed')
        a['count'] = len(actual)
        for bound in ('min', 'max'):
            if bound in a:
                a[bound] = getattr(actual, bound)(axis=0).tolist()
    for i, v in enumerate(expected['bufferViews']):
        after = out['bufferViews'][i]
        if i in changed:
            v['byteLength'] = after['byteLength']
        else:
            check(view_bytes(data, v) == view_bytes(binary, after), 'non-hull bytes changed')
        if 'byteOffset' in after:
            v['byteOffset'] = after['byteOffset']
    check(expected == out, 'unexpected GLB metadata changes')
    for i, accessor in enumerate(out['accessors']):
        if accessor['componentType'] == 5126:
            check(np.isfinite(read(out, binary, i)).all(), 'nonfinite accessor')
    total = 0
    for p in primitives(out):
        attrs, faces = geometry(out, binary, p)
        x = attrs['POSITION']
        for start in range(0, len(faces), 200000):
            normals = area(x, faces[start:start+200000])
            check((dot(normals, normals) > 0).all(), 'degenerate triangle')
        count = original['accessors'][p['indices']]['count'] // 3
        print(out['materials'][p['material']]['name'], count, '->', len(faces))
        total += len(faces)
        if p['indices'] in edits:
            old, f = geometry(original, data, p)
            before = old['POSITION']
            delta = np.maximum(abs(x.min(0) - before.min(0)), abs(x.max(0) - before.max(0)))
            check((delta <= 0.00499 * np.ptp(before, axis=0)).all(), 'hull bounds changed')
            print('hull AABB max absolute delta per axis:', delta)
            check(health(old, f) == health(attrs, faces), 'changed welded boundary')
            verify_mesh(x, faces)
    print('verified triangles:', total)


def simplify(raw, code, cap):
    doc, data = unpack(raw)
    check(cap > 0, 'hull cap must be positive')
    edits = {}
    for mesh in doc['meshes']:
        for p in mesh['primitives']:
            if mesh.get('name') != code or doc['materials'][p['material']].get('name') != code + '_hull':
                continue
            if doc['accessors'][p['indices']]['count'] <= 3 * cap:
                continue
            attrs, f = geometry(doc, data, p)
            check({'POSITION', 'NORMAL', 'TEXCOORD_0'} <= attrs.keys()
                  <= {'POSITION', 'NORMAL', 'TEXCOORD_0', 'COLOR_0', 'COLOR_1'}
                  and not p.get('targets') and not p.get('extensions'), 'unsupported hull attributes')
            for k, w in [('POSITION', 3), ('NORMAL', 3), ('TEXCOORD_0', 2)]:
                check(attrs[k].shape[1] == w and attrs[k].dtype == np.float32, 'bad ' + k)
            slots = [p['indices'], *p['attributes'].values()]
            refs = [i for part in primitives(doc) for i in [part['indices'], *part['attributes'].values()]]
            refs.extend(i for part in primitives(doc) for target in part.get('targets', [])
                        for i in target.values())
            views = [a['bufferView'] for a in doc['accessors']]
            check(all(refs.count(i) == views.count(views[i]) == 1 for i in slots)
                  and not doc.get('animations')
                  and not any(s.get('inverseBindMatrices') in slots for s in doc.get('skins', [])),
                  'shared or animated hull storage')
            reduced, indices = collapse(attrs, f, cap)
            edits[p['indices']] = indices
            for k, values in reduced.items():
                edits[p['attributes'][k]] = values
    result = pack(doc, data, edits) if edits else raw
    verify(doc, data, result, edits)
    return result


def run(src, out, cap):
    src, out = Path(src).resolve(strict=True), Path(out).resolve()
    check(src.suffix.lower() == '.glb' and out != src.parent and src.parent not in out.parents,
          'use a separate output directory outside the source folder')
    check(not out.exists() or not any(out.iterdir()), 'need a new or empty output directory')
    raw = src.read_bytes()
    doc, _ = unpack(raw)
    maps = set()
    for image in doc.get('images', []):
        name = image.get('uri', '')
        check(name and Path(name).name == name and not any(c in name for c in '/\\:%')
              and Path(name).suffix.lower() in ('.jpg', '.jpeg', '.png')
              and 'bufferView' not in image, 'expected sibling external images')
        path = src.parent / name
        check(path.is_file() and not path.is_symlink(), 'missing or linked image: ' + name)
        maps.add(path)
    result = simplify(raw, src.stem, cap)
    out.mkdir(parents=True, exist_ok=True)
    for path in sorted(maps):
        with path.open('rb') as original, (out / path.name).open('xb') as target:
            shutil.copyfileobj(original, target)
    with (out / src.name).open('xb') as target:
        target.write(result)
    print('GLB bytes:', len(raw), '->', len(result), 'unchanged maps:', len(maps))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path)
    parser.add_argument('--out', type=Path, required=True)
    parser.add_argument('--hull-cap', type=int, default=250000)
    args = parser.parse_args(sys.argv[sys.argv.index('--') + 1:])
    run(args.source, args.out, args.hull_cap)
