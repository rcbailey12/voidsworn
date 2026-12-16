"""Non-destructive, lossless-metadata GLB hull decimation tool for Blender 4.5+.

Reads an exported <CODE>.glb (plus sibling external textures read-only),
decimates ONLY eligible oversized exterior hull primitives (and optionally
oversized interior primitives when --inside-cap is explicitly given) using
Blender's UV/sharp/seam-delimited COLLAPSE decimation, and writes a new
<CODE>.glb into a separate --out directory while preserving 100% of external
image URIs, materials, node hierarchy, transforms, skins, morph targets, and
all custom extras (including voidsworn_destruct and interior_map_means).

Usage (Blender 4.5.14):
  blender --background --factory-startup --python-exit-code 1 -P tools/recipe/decimate_hull_glb.py -- ^
      INPUT.glb --out OUT_DIR [--hull-cap 250000] [--inside-cap 0]

Usage (plain Python, no Blender required):
  python tools/recipe/decimate_hull_glb.py --dry-run INPUT.glb [--hull-cap 250000]
  python tools/recipe/decimate_hull_glb.py --verify-only ORIG.glb OUT.glb
"""
import argparse
from contextlib import contextmanager
import copy
import hashlib
import json
import math
import os
from pathlib import Path
import shutil
import struct
import subprocess
import sys
import tempfile

import numpy as np

CT_TO_DTYPE = {
    5120: np.int8,
    5121: np.uint8,
    5122: np.int16,
    5123: np.uint16,
    5125: np.uint32,
    5126: np.float32,
}
DTYPE_TO_CT = {
    np.dtype(np.int8): 5120,
    np.dtype(np.uint8): 5121,
    np.dtype(np.int16): 5122,
    np.dtype(np.uint16): 5123,
    np.dtype(np.uint32): 5125,
    np.dtype(np.float32): 5126,
}
TYPE_TO_NC = {
    'SCALAR': 1,
    'VEC2': 2,
    'VEC3': 3,
    'VEC4': 4,
    'MAT2': 4,
    'MAT3': 9,
    'MAT4': 16,
}
VALID_DELIMIT = {'NORMAL', 'MATERIAL', 'SEAM', 'SHARP', 'UV'}
ARRAY_BUFFER = 34962
ELEMENT_ARRAY_BUFFER = 34963
SUPPORTED_ATTR_PREFIXES = ('POSITION', 'NORMAL', 'TEXCOORD_', 'COLOR_')


@contextmanager
def atomic_output(path):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = tempfile.NamedTemporaryFile(dir=path.parent, delete=False)
    try:
        with tmp:
            yield tmp
        os.replace(tmp.name, path)
    finally:
        Path(tmp.name).unlink(missing_ok=True)


def sha256_file(path):
    digest = hashlib.sha256()
    with Path(path).open('rb') as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b''):
            digest.update(chunk)
    return digest.hexdigest()


def read_glb_strict(path):
    """Read a GLB v2 file and validate its header and 4-byte chunk alignment."""
    path = Path(path)
    raw = path.read_bytes()
    if len(raw) < 20:
        raise ValueError(f'GLB too small: {path}')
    magic, version, total = struct.unpack_from('<4sII', raw, 0)
    if magic != b'glTF' or version != 2:
        raise ValueError(f'not a glTF 2.0 GLB: {path}')
    if total != len(raw) or total % 4 != 0:
        raise ValueError(f'invalid GLB total length {total} vs file {len(raw)} in {path}')
    off = 12
    doc = None
    blob = b''
    while off < total:
        if off + 8 > total:
            raise ValueError(f'truncated GLB chunk header in {path}')
        length, kind = struct.unpack_from('<I4s', raw, off)
        if length % 4 != 0 or off + 8 + length > total:
            raise ValueError(f'invalid GLB chunk length {length} for {kind!r} in {path}')
        data = raw[off + 8:off + 8 + length]
        off += 8 + length
        if kind == b'JSON':
            if doc is not None:
                raise ValueError(f'duplicate JSON chunk in {path}')
            doc = json.loads(data.decode('utf-8'))
        elif kind == b'BIN\0':
            if blob:
                raise ValueError(f'duplicate BIN chunk in {path}')
            blob = data
    if doc is None:
        raise ValueError(f'missing JSON chunk in {path}')
    return doc, blob


def write_glb_strict(path, doc, blob):
    """Write a 4-byte aligned glTF 2.0 GLB atomically."""
    js = json.dumps(doc, separators=(',', ':')).encode('utf-8')
    js_pad = js + b' ' * (-len(js) % 4)
    bin_pad = blob + b'\x00' * (-len(blob) % 4)
    total = 12 + 8 + len(js_pad) + (8 + len(bin_pad) if bin_pad else 0)
    with atomic_output(path) as out:
        out.write(struct.pack('<4sII', b'glTF', 2, total))
        out.write(struct.pack('<I4s', len(js_pad), b'JSON'))
        out.write(js_pad)
        if bin_pad:
            out.write(struct.pack('<I4s', len(bin_pad), b'BIN\0'))
            out.write(bin_pad)


def read_accessor(doc, blob, acc_idx):
    """Decode a glTF accessor into a contiguous NumPy array of shape (count, nc) or (count,)."""
    acc = doc['accessors'][acc_idx]
    if 'sparse' in acc:
        raise ValueError(f'sparse accessor {acc_idx} is not supported for decimation')
    bv = doc['bufferViews'][acc['bufferView']]
    dt = np.dtype(CT_TO_DTYPE[acc['componentType']])
    nc = TYPE_TO_NC[acc['type']]
    count = int(acc['count'])
    offset = int(bv.get('byteOffset', 0)) + int(acc.get('byteOffset', 0))
    elem_bytes = dt.itemsize * nc
    stride = int(bv.get('byteStride', 0)) or elem_bytes
    if stride == elem_bytes:
        arr = np.frombuffer(blob, dtype=dt, count=count * nc, offset=offset)
        arr = arr.reshape((count, nc)) if nc > 1 else arr.reshape((count,))
        return np.array(arr, copy=True)
    raw = np.frombuffer(blob, dtype=np.uint8, count=count * stride, offset=offset).reshape(count, stride)
    packed = np.ascontiguousarray(raw[:, :elem_bytes]).view(dt)
    return packed.reshape((count, nc)) if nc > 1 else packed.reshape((count,))


def primitive_triangle_count(doc, prim):
    if prim.get('mode', 4) != 4:
        return 0
    if 'indices' in prim:
        return int(doc['accessors'][prim['indices']]['count']) // 3
    if 'POSITION' in prim.get('attributes', {}):
        return int(doc['accessors'][prim['attributes']['POSITION']]['count']) // 3
    return 0


def primitive_vertex_count(doc, prim):
    pos_idx = prim.get('attributes', {}).get('POSITION')
    if pos_idx is None:
        return 0
    return int(doc['accessors'][pos_idx]['count'])


def collect_destruct_info(doc):
    """Collect voidsworn_destruct metadata across nodes."""
    interior_mats = set()
    has_v2 = False
    for node in doc.get('nodes', []):
        extras = node.get('extras')
        if not isinstance(extras, dict):
            continue
        vd = extras.get('voidsworn_destruct')
        if not isinstance(vd, dict):
            continue
        for name in vd.get('interior_materials', []):
            interior_mats.add(str(name))
        if vd.get('v2'):
            has_v2 = True
    return interior_mats, has_v2


def skinned_mesh_indices(doc):
    """Return mesh indices attached to nodes that carry a glTF skin."""
    skinned = set()
    for node in doc.get('nodes', []):
        if 'skin' in node and 'mesh' in node:
            skinned.add(int(node['mesh']))
    return skinned


def classify_primitive(doc, mesh_idx, prim_idx, prim, interior_mats, skinned_meshes):
    """Classify a glTF primitive into role and safety eligibility."""
    attrs = prim.get('attributes', {})
    mat_idx = prim.get('material')
    mat = doc.get('materials', [])[mat_idx] if mat_idx is not None else {}
    mat_name = str(mat.get('name', ''))
    mat_extras = mat.get('extras') if isinstance(mat.get('extras'), dict) else {}

    tris = primitive_triangle_count(doc, prim)
    verts = primitive_vertex_count(doc, prim)

    skip_reason = None
    if prim.get('mode', 4) != 4:
        skip_reason = f'non_triangle_mode_{prim.get("mode")}'
    elif 'POSITION' not in attrs:
        skip_reason = 'missing_position'
    elif prim.get('targets'):
        skip_reason = 'morph_targets'
    elif mesh_idx in skinned_meshes or any(k.startswith(('JOINTS_', 'WEIGHTS_')) for k in attrs):
        skip_reason = 'skinned'
    elif 'TEXCOORD_2' in attrs:
        skip_reason = 'destruct_v2_segments'
    else:
        unsupported = [k for k in attrs if not k.startswith(SUPPORTED_ATTR_PREFIXES)]
        if unsupported:
            skip_reason = f'unsupported_attrs:{",".join(sorted(unsupported))}'

    is_interior = (
        mat_name in interior_mats
        or bool(mat_extras.get('ps_inside'))
        or '_inside_' in mat_name
    )
    is_hull = (not is_interior) and (
        mat_name.endswith('_hull') or bool(mat_extras.get('hull_surface'))
    )
    if is_interior:
        role = 'interior'
    elif is_hull:
        role = 'hull'
    else:
        role = 'other'

    return dict(
        mesh_idx=mesh_idx,
        mesh_name=str(doc['meshes'][mesh_idx].get('name', f'mesh_{mesh_idx}')),
        prim_idx=prim_idx,
        mat_idx=mat_idx,
        mat_name=mat_name,
        role=role,
        tris=tris,
        verts=verts,
        attrs=sorted(attrs.keys()),
        skip_reason=skip_reason,
    )


def plan_decimation(doc, hull_cap=250000, inside_cap=0, inside_min_tris=5000):
    """Determine target triangle count for each primitive without mutating doc."""
    interior_mats, has_v2 = collect_destruct_info(doc)
    if has_v2:
        raise ValueError(
            'GLB carries voidsworn_destruct.v2 segment index ranges; '
            'refusing to decimate without rebuilding v2 metadata'
        )
    skinned = skinned_mesh_indices(doc)
    entries = []
    for mi, mesh in enumerate(doc.get('meshes', [])):
        for pi, prim in enumerate(mesh.get('primitives', [])):
            entries.append(classify_primitive(doc, mi, pi, prim, interior_mats, skinned))

    targets = {}
    # 1. Exterior hull primitives over hull_cap.
    if hull_cap > 0:
        for e in entries:
            if e['role'] == 'hull' and e['skip_reason'] is None and e['tris'] > hull_cap:
                targets[(e['mesh_idx'], e['prim_idx'])] = int(hull_cap)

    # 2. Optional total interior cap (disabled by default: inside_cap == 0).
    if inside_cap > 0:
        inside_entries = [e for e in entries if e['role'] == 'interior']
        total_inside = sum(e['tris'] for e in inside_entries)
        if total_inside > inside_cap:
            eligible = [
                e for e in inside_entries
                if e['skip_reason'] is None and e['tris'] >= inside_min_tris
            ]
            fixed_tris = total_inside - sum(e['tris'] for e in eligible)
            budget_for_eligible = max(0, inside_cap - fixed_tris)
            eligible_total = sum(e['tris'] for e in eligible)
            if eligible and eligible_total > budget_for_eligible > 0:
                scale = budget_for_eligible / float(eligible_total)
                for e in eligible:
                    tgt = max(int(inside_min_tris // 2), int(round(e['tris'] * scale)))
                    if tgt < e['tris']:
                        targets[(e['mesh_idx'], e['prim_idx'])] = tgt

    for e in entries:
        key = (e['mesh_idx'], e['prim_idx'])
        e['target_tris'] = targets.get(key)
        e['will_decimate'] = key in targets
    return entries, targets


def _color_to_float_rgba(arr, acc):
    """Convert glTF COLOR_n array (VEC3 or VEC4, uint8/uint16/float32) to float32 RGBA in [0, 1]."""
    norm = bool(acc.get('normalized', False))
    ct = int(acc['componentType'])
    out = arr.astype(np.float32)
    if norm:
        if ct == 5121:
            out /= 255.0
        elif ct == 5123:
            out /= 65535.0
        elif ct == 5120:
            out = np.maximum(out / 127.0, -1.0)
        elif ct == 5122:
            out = np.maximum(out / 32767.0, -1.0)
    if out.shape[1] == 3:
        out = np.concatenate([out, np.ones((len(out), 1), dtype=np.float32)], axis=1)
    return out


def _float_rgba_to_color(rgba, acc):
    """Convert float32 RGBA back into the original glTF COLOR_n dtype and width."""
    ct = int(acc['componentType'])
    nc = TYPE_TO_NC[acc['type']]
    norm = bool(acc.get('normalized', False))
    vals = rgba[:, :nc]
    if norm:
        vals = np.clip(vals, 0.0, 1.0)
        if ct == 5121:
            return np.rint(vals * 255.0).astype(np.uint8)
        if ct == 5123:
            return np.rint(vals * 65535.0).astype(np.uint16)
        if ct == 5120:
            return np.rint(vals * 127.0).astype(np.int8)
        if ct == 5122:
            return np.rint(vals * 32767.0).astype(np.int16)
    return vals.astype(CT_TO_DTYPE[ct])


def _uv_to_float2(arr, acc):
    norm = bool(acc.get('normalized', False))
    ct = int(acc['componentType'])
    out = arr.astype(np.float32)
    if norm:
        if ct == 5121:
            out /= 255.0
        elif ct == 5123:
            out /= 65535.0
    return out


def _float2_to_uv(uv, acc):
    norm = bool(acc.get('normalized', False))
    ct = int(acc['componentType'])
    if norm:
        uv = np.clip(uv, 0.0, 1.0)
        if ct == 5121:
            return np.rint(uv * 255.0).astype(np.uint8)
        if ct == 5123:
            return np.rint(uv * 65535.0).astype(np.uint16)
    return uv.astype(CT_TO_DTYPE[ct])


def _extract_primitive_arrays(doc, blob, prim):
    """Read all attributes and triangle indices of a glTF primitive."""
    attrs = {}
    metas = {}
    for name, acc_idx in prim['attributes'].items():
        acc = doc['accessors'][acc_idx]
        attrs[name] = read_accessor(doc, blob, acc_idx)
        metas[name] = dict(
            componentType=int(acc['componentType']),
            type=str(acc['type']),
            normalized=bool(acc.get('normalized', False)),
        )
    if 'indices' in prim:
        idx = read_accessor(doc, blob, prim['indices']).astype(np.int64).reshape(-1, 3)
    else:
        n = len(attrs['POSITION'])
        idx = np.arange(n, dtype=np.int64).reshape(-1, 3)
    return attrs, metas, idx


def _detect_sharp_and_seam_edge_keys(tri_w, tri_orig, nrm, uv, n_uniq, sharp_cos):
    """Find welded edge keys where adjacent triangles disagree in normal or UV."""
    e_v0 = tri_w[:, [0, 1, 2]].ravel()
    e_v1 = tri_w[:, [1, 2, 0]].ravel()
    e_o0 = tri_orig[:, [0, 1, 2]].ravel()
    e_o1 = tri_orig[:, [1, 2, 0]].ravel()
    swap = e_v0 > e_v1
    lo = np.where(swap, e_v1, e_v0)
    hi = np.where(swap, e_v0, e_v1)
    o_lo = np.where(swap, e_o1, e_o0)
    o_hi = np.where(swap, e_o0, e_o1)

    stride = np.int64(n_uniq + 1)
    keys = lo.astype(np.int64) * stride + hi.astype(np.int64)
    order = np.argsort(keys, kind='mergesort')
    ks = keys[order]
    o_lo_s = o_lo[order]
    o_hi_s = o_hi[order]

    same = ks[1:] == ks[:-1]
    ia = np.nonzero(same)[0]
    ib = ia + 1

    sharp_keys = np.empty(0, dtype=np.int64)
    if nrm is not None and len(ia):
        dot_lo = np.einsum('ij,ij->i', nrm[o_lo_s[ia]], nrm[o_lo_s[ib]])
        dot_hi = np.einsum('ij,ij->i', nrm[o_hi_s[ia]], nrm[o_hi_s[ib]])
        is_sharp = (dot_lo < sharp_cos) | (dot_hi < sharp_cos)
        if np.any(is_sharp):
            sharp_keys = np.unique(ks[ia[is_sharp]])

    seam_keys = np.empty(0, dtype=np.int64)
    if uv is not None and len(ia):
        duv_lo = np.max(np.abs(uv[o_lo_s[ia]] - uv[o_lo_s[ib]]), axis=1)
        duv_hi = np.max(np.abs(uv[o_hi_s[ia]] - uv[o_hi_s[ib]]), axis=1)
        is_seam = (duv_lo > 1e-5) | (duv_hi > 1e-5)
        if np.any(is_seam):
            seam_keys = np.unique(ks[ia[is_seam]])

    return sharp_keys, seam_keys


def _membership_sorted(sorted_keys, query_keys):
    if len(sorted_keys) == 0 or len(query_keys) == 0:
        return np.zeros(len(query_keys), dtype=bool)
    pos = np.searchsorted(sorted_keys, query_keys)
    clipped = np.minimum(pos, len(sorted_keys) - 1)
    return (pos < len(sorted_keys)) & (sorted_keys[clipped] == query_keys)


def _pack_corners_to_primitive(vert_idx, pos_table, corner_nrm, uv_arrays, color_arrays, attr_metas):
    """Deduplicate per-corner attributes into compact glTF vertex arrays + triangle indices.

    vert_idx: (M, 3) welded vertex indices for M valid triangles.
    pos_table: (V, 3) float32 positions indexed by vert_idx.
    corner_nrm: (3*M, 3) float32 unit normals (or None).
    uv_arrays: dict[attr_name, (3*M, 2) target-dtype array].
    color_arrays: dict[attr_name, (3*M, nc) target-dtype array].
    """
    flat_v = vert_idx.ravel().astype(np.int32)
    n_corners = len(flat_v)

    key_parts = [flat_v.reshape(n_corners, 1).view(np.uint8)]
    if corner_nrm is not None:
        nq = np.rint(corner_nrm * 10000.0).astype(np.int32)
        key_parts.append(np.ascontiguousarray(nq).reshape(n_corners, -1).view(np.uint8))
    for name in sorted(uv_arrays):
        arr = np.ascontiguousarray(uv_arrays[name])
        key_parts.append(arr.reshape(n_corners, -1).view(np.uint8))
    for name in sorted(color_arrays):
        arr = np.ascontiguousarray(color_arrays[name])
        key_parts.append(arr.reshape(n_corners, -1).view(np.uint8))

    key_bytes = np.ascontiguousarray(np.concatenate(key_parts, axis=1))
    key_view = key_bytes.view(np.dtype((np.void, key_bytes.shape[1]))).ravel()
    _, first_idx, inv_idx = np.unique(key_view, return_index=True, return_inverse=True)

    out_attrs = {}
    out_attrs['POSITION'] = np.ascontiguousarray(pos_table[flat_v[first_idx]], dtype=np.float32)
    if corner_nrm is not None:
        out_attrs['NORMAL'] = np.ascontiguousarray(corner_nrm[first_idx], dtype=np.float32)
    for name, arr in uv_arrays.items():
        out_attrs[name] = np.ascontiguousarray(arr[first_idx])
    for name, arr in color_arrays.items():
        out_attrs[name] = np.ascontiguousarray(arr[first_idx])

    num_verts = len(first_idx)
    idx_dtype = np.uint16 if num_verts < 65535 else np.uint32
    out_indices = np.ascontiguousarray(inv_idx.astype(idx_dtype))
    return out_attrs, attr_metas, out_indices


def decimate_primitive_blender(doc, blob, prim, target_tris, delimit=('UV', 'SHARP', 'SEAM'), sharp_angle_deg=5.0):
    """Decimate a single glTF triangle primitive inside Blender 4.5+ and return packed arrays."""
    import bpy

    attrs, metas, idx = _extract_primitive_arrays(doc, blob, prim)
    pos = np.ascontiguousarray(attrs['POSITION'], dtype=np.float32)
    nrm = np.ascontiguousarray(attrs['NORMAL'], dtype=np.float32) if 'NORMAL' in attrs else None
    uv_names = sorted(k for k in attrs if k.startswith('TEXCOORD_'))
    color_names = sorted(k for k in attrs if k.startswith('COLOR_'))
    uv0 = _uv_to_float2(attrs['TEXCOORD_0'], metas['TEXCOORD_0']) if 'TEXCOORD_0' in attrs else None

    # Weld bit-identical positions so UV seams and sharp edges form shared topology.
    pos_view = pos.view(np.dtype((np.void, pos.dtype.itemsize * 3))).ravel()
    _, first_idx, inv_idx = np.unique(pos_view, return_index=True, return_inverse=True)
    uniq_pos = np.ascontiguousarray(pos[first_idx], dtype=np.float32)
    tri_w = inv_idx[idx]

    # Filter any pre-existing degenerate triangles before building Blender mesh.
    v0, v1, v2 = uniq_pos[tri_w[:, 0]], uniq_pos[tri_w[:, 1]], uniq_pos[tri_w[:, 2]]
    area2 = np.linalg.norm(np.cross(v1 - v0, v2 - v0), axis=1)
    valid = (
        (tri_w[:, 0] != tri_w[:, 1])
        & (tri_w[:, 1] != tri_w[:, 2])
        & (tri_w[:, 2] != tri_w[:, 0])
        & (area2 > 1e-16)
    )
    tri_w = tri_w[valid]
    tri_orig = idx[valid]
    n_tris = len(tri_w)
    if n_tris == 0:
        raise ValueError('primitive has zero non-degenerate triangles')

    me = bpy.data.meshes.new('_decimate_tmp')
    obj = None
    try:
        me.vertices.add(len(uniq_pos))
        me.vertices.foreach_set('co', uniq_pos.ravel())
        me.loops.add(n_tris * 3)
        me.loops.foreach_set('vertex_index', tri_w.ravel().astype(np.int32))
        me.polygons.add(n_tris)
        me.polygons.foreach_set('loop_start', np.arange(0, n_tris * 3, 3, dtype=np.int32))
        me.polygons.foreach_set('loop_total', np.full(n_tris, 3, dtype=np.int32))
        me.polygons.foreach_set('use_smooth', np.ones(n_tris, dtype=bool))
        me.update(calc_edges=True)

        flat_orig = tri_orig.ravel()
        for uv_name in uv_names:
            uv_f = _uv_to_float2(attrs[uv_name], metas[uv_name])
            uvl = me.uv_layers.new(name=uv_name)
            uvl.uv.foreach_set('vector', np.ascontiguousarray(uv_f[flat_orig], dtype=np.float32).ravel())

        for col_name in color_names:
            col_f = _color_to_float_rgba(attrs[col_name], metas[col_name])
            cattr = me.color_attributes.new(name=col_name, type='FLOAT_COLOR', domain='CORNER')
            cattr.data.foreach_set('color', np.ascontiguousarray(col_f[flat_orig], dtype=np.float32).ravel())

        # Reconstruct sharp_edge and uv_seam attributes from split glTF attributes.
        sharp_cos = math.cos(math.radians(float(sharp_angle_deg)))
        sharp_keys, seam_keys = _detect_sharp_and_seam_edge_keys(
            tri_w, tri_orig, nrm, uv0, len(uniq_pos), sharp_cos
        )
        n_edges = len(me.edges)
        ev = np.empty(n_edges * 2, dtype=np.int32)
        me.edges.foreach_get('vertices', ev)
        ev = ev.reshape(-1, 2)
        stride = np.int64(len(uniq_pos) + 1)
        ekeys = np.minimum(ev[:, 0], ev[:, 1]).astype(np.int64) * stride + np.maximum(ev[:, 0], ev[:, 1]).astype(np.int64)

        sharp_arr = _membership_sorted(sharp_keys, ekeys)
        seam_arr = _membership_sorted(seam_keys, ekeys)
        if np.any(sharp_arr):
            me.attributes.new('sharp_edge', 'BOOLEAN', 'EDGE').data.foreach_set('value', sharp_arr)
        if np.any(seam_arr):
            me.attributes.new('uv_seam', 'BOOLEAN', 'EDGE').data.foreach_set('value', seam_arr)

        obj = bpy.data.objects.new('_decimate_tmp', me)
        bpy.context.collection.objects.link(obj)
        mod = obj.modifiers.new('Decimate', 'DECIMATE')
        mod.decimate_type = 'COLLAPSE'
        mod.ratio = min(1.0, max(1e-4, float(target_tris) / float(n_tris)))
        mod.delimit = set(delimit)
        mod.use_collapse_triangulate = True

        dg = bpy.context.evaluated_depsgraph_get()
        oe = obj.evaluated_get(dg)
        em = oe.to_mesh()
        try:
            em.calc_loop_triangles()
            out_n_tris = len(em.loop_triangles)
            out_n_verts = len(em.vertices)
            out_n_loops = len(em.loops)

            out_pos = np.empty(out_n_verts * 3, dtype=np.float32)
            em.vertices.foreach_get('co', out_pos)
            out_pos = out_pos.reshape(-1, 3)

            lt_loops = np.empty(out_n_tris * 3, dtype=np.int32)
            em.loop_triangles.foreach_get('loops', lt_loops)
            lt_loops = lt_loops.reshape(-1, 3)

            lt_verts = np.empty(out_n_tris * 3, dtype=np.int32)
            em.loop_triangles.foreach_get('vertices', lt_verts)
            lt_verts = lt_verts.reshape(-1, 3)

            # Filter any degenerate triangles produced by decimation.
            p0, p1, p2 = out_pos[lt_verts[:, 0]], out_pos[lt_verts[:, 1]], out_pos[lt_verts[:, 2]]
            fn = np.cross(p1 - p0, p2 - p0)
            fn_len = np.linalg.norm(fn, axis=1)
            ok = (
                (lt_verts[:, 0] != lt_verts[:, 1])
                & (lt_verts[:, 1] != lt_verts[:, 2])
                & (lt_verts[:, 2] != lt_verts[:, 0])
                & (fn_len > 1e-16)
                & np.isfinite(fn_len)
            )
            lt_loops = lt_loops[ok]
            lt_verts = lt_verts[ok]
            fn = fn[ok]
            fn_len = fn_len[ok]
            if len(lt_verts) == 0:
                raise ValueError('decimation produced zero valid triangles')

            flat_loops = lt_loops.ravel()

            corner_nrm = None
            if nrm is not None:
                all_cn = np.empty(out_n_loops * 3, dtype=np.float32)
                em.corner_normals.foreach_get('vector', all_cn)
                all_cn = all_cn.reshape(-1, 3)
                corner_nrm = all_cn[flat_loops].copy()
                cn_len = np.linalg.norm(corner_nrm, axis=1, keepdims=True)
                face_u = (fn / fn_len[:, None]).astype(np.float32)
                face_rep = np.repeat(face_u, 3, axis=0)
                bad_n = (~np.isfinite(cn_len[:, 0])) | (cn_len[:, 0] < 1e-8)
                if np.any(bad_n):
                    corner_nrm[bad_n] = face_rep[bad_n]
                    cn_len = np.linalg.norm(corner_nrm, axis=1, keepdims=True)
                corner_nrm /= np.maximum(cn_len, 1e-12)

            uv_arrays = {}
            for uv_name in uv_names:
                all_uv = np.empty(out_n_loops * 2, dtype=np.float32)
                em.uv_layers[uv_name].uv.foreach_get('vector', all_uv)
                all_uv = all_uv.reshape(-1, 2)
                uv_arrays[uv_name] = _float2_to_uv(all_uv[flat_loops], metas[uv_name])

            color_arrays = {}
            for col_name in color_names:
                all_col = np.empty(out_n_loops * 4, dtype=np.float32)
                em.color_attributes[col_name].data.foreach_get('color', all_col)
                all_col = all_col.reshape(-1, 4)
                color_arrays[col_name] = _float_rgba_to_color(all_col[flat_loops], metas[col_name])
        finally:
            oe.to_mesh_clear()

        out_attrs, out_metas, out_indices = _pack_corners_to_primitive(
            lt_verts, out_pos, corner_nrm, uv_arrays, color_arrays, metas
        )
        stats = dict(
            orig_sharp_edges=int(sharp_arr.sum()),
            orig_seam_edges=int(seam_arr.sum()),
            dropped_degen_tris=int((~ok).sum()),
        )
        return out_attrs, out_metas, out_indices, stats
    finally:
        if obj is not None:
            bpy.data.objects.remove(obj, do_unlink=True)
        if me.name in bpy.data.meshes:
            bpy.data.meshes.remove(me, do_unlink=True)


def repack_glb_with_primitives(orig_doc, orig_blob, replacements):
    """Surgically replace selected primitives' buffers while keeping everything else identical.

    replacements: dict[(mesh_idx, prim_idx)] -> (attrs_dict, metas_dict, indices_array)
    Returns (new_doc, new_blob).
    """
    doc = copy.deepcopy(orig_doc)
    old_accessors = doc.get('accessors', [])
    old_bvs = doc.get('bufferViews', [])

    # Keep all untouched accessors and bufferViews; append new ones for replaced primitives,
    # then compact away only unreferenced accessors/bufferViews while rebuilding BIN.
    bin_chunks = []
    bin_len = 0

    def append_bytes(data_bytes, target=None, byte_stride=None):
        nonlocal bin_len
        pad = (-bin_len) % 4
        if pad:
            bin_chunks.append(b'\x00' * pad)
            bin_len += pad
        off = bin_len
        bin_chunks.append(data_bytes)
        bin_len += len(data_bytes)
        bv = dict(buffer=0, byteOffset=off, byteLength=len(data_bytes))
        if target is not None:
            bv['target'] = target
        if byte_stride is not None:
            bv['byteStride'] = byte_stride
        return bv

    # Build a new bufferViews/accessors table by tracing every live reference.
    new_bvs = []
    new_accs = []
    bv_map = {}
    acc_map = {}

    def copy_bv(old_bvi):
        if old_bvi in bv_map:
            return bv_map[old_bvi]
        obv = old_bvs[old_bvi]
        off = int(obv.get('byteOffset', 0))
        length = int(obv['byteLength'])
        raw = orig_blob[off:off + length]
        nbv = append_bytes(raw, target=obv.get('target'), byte_stride=obv.get('byteStride'))
        if 'name' in obv:
            nbv['name'] = obv['name']
        if 'extras' in obv:
            nbv['extras'] = copy.deepcopy(obv['extras'])
        if 'extensions' in obv:
            nbv['extensions'] = copy.deepcopy(obv['extensions'])
        idx = len(new_bvs)
        new_bvs.append(nbv)
        bv_map[old_bvi] = idx
        return idx

    def copy_acc(old_ai):
        if old_ai in acc_map:
            return acc_map[old_ai]
        oacc = copy.deepcopy(old_accessors[old_ai])
        if 'bufferView' in oacc:
            oacc['bufferView'] = copy_bv(int(oacc['bufferView']))
        if 'sparse' in oacc:
            sp = oacc['sparse']
            if 'indices' in sp and 'bufferView' in sp['indices']:
                sp['indices']['bufferView'] = copy_bv(int(sp['indices']['bufferView']))
            if 'values' in sp and 'bufferView' in sp['values']:
                sp['values']['bufferView'] = copy_bv(int(sp['values']['bufferView']))
        idx = len(new_accs)
        new_accs.append(oacc)
        acc_map[old_ai] = idx
        return idx

    def add_new_acc(arr, meta, target, include_minmax=False):
        arr = np.ascontiguousarray(arr)
        bv = append_bytes(arr.tobytes(), target=target)
        bvi = len(new_bvs)
        new_bvs.append(bv)
        acc = dict(
            bufferView=bvi,
            componentType=int(meta['componentType']),
            count=int(len(arr)),
            type=str(meta['type']),
        )
        if meta.get('normalized'):
            acc['normalized'] = True
        if include_minmax:
            acc['min'] = [float(v) for v in arr.min(axis=0)]
            acc['max'] = [float(v) for v in arr.max(axis=0)]
        ai = len(new_accs)
        new_accs.append(acc)
        return ai

    # 1. Meshes (replace selected primitives, preserve everything else verbatim).
    for mi, mesh in enumerate(doc.get('meshes', [])):
        for pi, prim in enumerate(mesh.get('primitives', [])):
            key = (mi, pi)
            if key in replacements:
                rep_attrs, rep_metas, rep_indices = replacements[key]
                new_prim_attrs = {}
                for attr_name in prim['attributes']:
                    arr = rep_attrs[attr_name]
                    meta = rep_metas[attr_name]
                    new_prim_attrs[attr_name] = add_new_acc(
                        arr, meta, ARRAY_BUFFER, include_minmax=(attr_name == 'POSITION')
                    )
                prim['attributes'] = new_prim_attrs
                idx_ct = DTYPE_TO_CT[np.dtype(rep_indices.dtype)]
                prim['indices'] = add_new_acc(
                    rep_indices,
                    dict(componentType=idx_ct, type='SCALAR', normalized=False),
                    ELEMENT_ARRAY_BUFFER,
                    include_minmax=False,
                )
            else:
                for attr_name, ai in list(prim.get('attributes', {}).items()):
                    prim['attributes'][attr_name] = copy_acc(int(ai))
                if 'indices' in prim:
                    prim['indices'] = copy_acc(int(prim['indices']))
                for tgt in prim.get('targets', []):
                    for attr_name, ai in list(tgt.items()):
                        tgt[attr_name] = copy_acc(int(ai))

    # 2. Skins.
    for skin in doc.get('skins', []):
        if 'inverseBindMatrices' in skin:
            skin['inverseBindMatrices'] = copy_acc(int(skin['inverseBindMatrices']))

    # 3. Animations (if any).
    for anim in doc.get('animations', []):
        for samp in anim.get('samplers', []):
            if 'input' in samp:
                samp['input'] = copy_acc(int(samp['input']))
            if 'output' in samp:
                samp['output'] = copy_acc(int(samp['output']))

    # 4. Images with bufferView (should be none for external URI ships, handled safely).
    for im in doc.get('images', []):
        if 'bufferView' in im:
            im['bufferView'] = copy_bv(int(im['bufferView']))

    pad_end = (-bin_len) % 4
    if pad_end:
        bin_chunks.append(b'\x00' * pad_end)
        bin_len += pad_end
    new_blob = b''.join(bin_chunks)

    doc['bufferViews'] = new_bvs
    doc['accessors'] = new_accs
    doc['buffers'] = [dict(byteLength=len(new_blob))]
    return doc, new_blob


def _primitive_bytes(doc, prim):
    bvs = set()
    for ai in prim.get('attributes', {}).values():
        bvs.add(int(doc['accessors'][ai]['bufferView']))
    if 'indices' in prim:
        bvs.add(int(doc['accessors'][prim['indices']]['bufferView']))
    for tgt in prim.get('targets', []):
        for ai in tgt.values():
            bvs.add(int(doc['accessors'][ai]['bufferView']))
    return sum(int(doc['bufferViews'][bvi]['byteLength']) for bvi in bvs)


def _mesh_aabb(doc, blob):
    lo = np.array([np.inf, np.inf, np.inf], dtype=np.float64)
    hi = np.array([-np.inf, -np.inf, -np.inf], dtype=np.float64)
    for mesh in doc.get('meshes', []):
        for prim in mesh.get('primitives', []):
            pos_ai = prim.get('attributes', {}).get('POSITION')
            if pos_ai is None:
                continue
            pos = read_accessor(doc, blob, pos_ai)
            if len(pos):
                lo = np.minimum(lo, pos.min(axis=0))
                hi = np.maximum(hi, pos.max(axis=0))
    return lo, hi


def _uv_health(orig_uv, orig_idx, new_uv, new_idx):
    """Measure UV bounds preservation and max UV edge span health."""
    o_min, o_max = orig_uv.min(axis=0), orig_uv.max(axis=0)
    n_min, n_max = new_uv.min(axis=0), new_uv.max(axis=0)
    orig_span = float(np.max(o_max - o_min))
    bounds_overshoot = float(max(np.max(o_min - n_min), np.max(n_max - o_max), 0.0))
    bounds_overshoot_pct = (bounds_overshoot / max(orig_span, 1e-6)) * 100.0

    def edge_lens(uv, idx):
        a, b, c = uv[idx[:, 0]], uv[idx[:, 1]], uv[idx[:, 2]]
        e0 = np.linalg.norm(b - a, axis=1)
        e1 = np.linalg.norm(c - b, axis=1)
        e2 = np.linalg.norm(a - c, axis=1)
        return np.concatenate([e0, e1, e2])

    oe = edge_lens(orig_uv, orig_idx)
    ne = edge_lens(new_uv, new_idx)
    orig_max_edge = float(oe.max()) if len(oe) else 0.0
    new_max_edge = float(ne.max()) if len(ne) else 0.0
    orig_p99 = float(np.percentile(oe, 99.9)) if len(oe) else 0.0
    new_p99 = float(np.percentile(ne, 99.9)) if len(ne) else 0.0
    # Count triangles whose UV edge exceeds 2x original max UV edge (potential seam jump).
    seam_jump_edges = int((ne > max(orig_max_edge * 1.5, 0.25)).sum()) if len(ne) else 0
    return dict(
        orig_uv_min=[round(float(x), 6) for x in o_min],
        orig_uv_max=[round(float(x), 6) for x in o_max],
        new_uv_min=[round(float(x), 6) for x in n_min],
        new_uv_max=[round(float(x), 6) for x in n_max],
        orig_uv_span=round(orig_span, 6),
        bounds_overshoot=round(bounds_overshoot, 6),
        bounds_overshoot_pct=round(bounds_overshoot_pct, 5),
        orig_max_uv_edge=round(orig_max_edge, 6),
        new_max_uv_edge=round(new_max_edge, 6),
        orig_p999_uv_edge=round(orig_p99, 6),
        new_p999_uv_edge=round(new_p99, 6),
        seam_jump_edges=seam_jump_edges,
    )


def verify_decimated_glb(orig_path, out_path, max_aabb_delta_pct=0.5, check_textures=True):
    """Programmatically verify 100% metadata/hierarchy invariance and geometry health."""
    orig_path = Path(orig_path)
    out_path = Path(out_path)
    orig_doc, orig_blob = read_glb_strict(orig_path)
    out_doc, out_blob = read_glb_strict(out_path)
    errors = []

    # 1. Exact top-level metadata & hierarchy invariance.
    for key in (
        'asset', 'extensionsUsed', 'extensionsRequired', 'scene', 'scenes',
        'nodes', 'materials', 'textures', 'samplers', 'images', 'cameras', 'animations',
    ):
        if orig_doc.get(key) != out_doc.get(key):
            errors.append(f'top-level key "{key}" differs between original and output GLB')

    # Verify zero embedded images in output.
    for ii, im in enumerate(out_doc.get('images', [])):
        uri = str(im.get('uri', ''))
        if 'bufferView' in im or uri.startswith('data:') or not uri:
            errors.append(f'image[{ii}] is embedded or missing external URI: {im}')

    # Verify skins structure and exact inverseBindMatrices bytes.
    orig_skins = orig_doc.get('skins', [])
    out_skins = out_doc.get('skins', [])
    if len(orig_skins) != len(out_skins):
        errors.append(f'skin count changed: {len(orig_skins)} vs {len(out_skins)}')
    else:
        for si, (oskin, nskin) in enumerate(zip(orig_skins, out_skins)):
            oc = {k: v for k, v in oskin.items() if k != 'inverseBindMatrices'}
            nc = {k: v for k, v in nskin.items() if k != 'inverseBindMatrices'}
            if oc != nc:
                errors.append(f'skin[{si}] metadata differs')
            if ('inverseBindMatrices' in oskin) != ('inverseBindMatrices' in nskin):
                errors.append(f'skin[{si}] inverseBindMatrices presence differs')
            elif 'inverseBindMatrices' in oskin:
                om = read_accessor(orig_doc, orig_blob, oskin['inverseBindMatrices'])
                nm = read_accessor(out_doc, out_blob, nskin['inverseBindMatrices'])
                if not np.array_equal(om, nm):
                    errors.append(f'skin[{si}] inverseBindMatrices data differs')

    # 2. Mesh & primitive verification.
    orig_meshes = orig_doc.get('meshes', [])
    out_meshes = out_doc.get('meshes', [])
    if len(orig_meshes) != len(out_meshes):
        errors.append(f'mesh count changed: {len(orig_meshes)} vs {len(out_meshes)}')

    ship_lo_o, ship_hi_o = _mesh_aabb(orig_doc, orig_blob)
    ship_lo_n, ship_hi_n = _mesh_aabb(out_doc, out_blob)
    ship_extent = float(np.max(ship_hi_o - ship_lo_o))
    ship_aabb_delta = float(max(np.max(np.abs(ship_lo_n - ship_lo_o)), np.max(np.abs(ship_hi_n - ship_hi_o))))
    ship_aabb_delta_pct = (ship_aabb_delta / max(ship_extent, 1e-9)) * 100.0
    if ship_aabb_delta_pct > max_aabb_delta_pct:
        errors.append(
            f'ship AABB delta {ship_aabb_delta_pct:.4f}% exceeds {max_aabb_delta_pct:.4f}% '
            f'(abs={ship_aabb_delta:.6f}, extent={ship_extent:.6f})'
        )

    prim_reports = []
    mats = out_doc.get('materials', [])
    for mi in range(min(len(orig_meshes), len(out_meshes))):
        om = orig_meshes[mi]
        nm = out_meshes[mi]
        if om.get('name') != nm.get('name') or om.get('extras') != nm.get('extras'):
            errors.append(f'mesh[{mi}] name or extras changed')
        if len(om.get('primitives', [])) != len(nm.get('primitives', [])):
            errors.append(f'mesh[{mi}] primitive count changed')
            continue
        for pi, (op, np_) in enumerate(zip(om['primitives'], nm['primitives'])):
            if op.get('material') != np_.get('material') or op.get('mode', 4) != np_.get('mode', 4):
                errors.append(f'mesh[{mi}].prim[{pi}] material or mode changed')
            if sorted(op.get('attributes', {}).keys()) != sorted(np_.get('attributes', {}).keys()):
                errors.append(f'mesh[{mi}].prim[{pi}] attribute keys changed')
            if len(op.get('targets', [])) != len(np_.get('targets', [])):
                errors.append(f'mesh[{mi}].prim[{pi}] morph target count changed')

            o_tris = primitive_triangle_count(orig_doc, op)
            n_tris = primitive_triangle_count(out_doc, np_)
            o_verts = primitive_vertex_count(orig_doc, op)
            n_verts = primitive_vertex_count(out_doc, np_)
            o_bytes = _primitive_bytes(orig_doc, op)
            n_bytes = _primitive_bytes(out_doc, np_)
            mat_name = mats[np_['material']].get('name', '') if np_.get('material') is not None else ''
            decimated = (o_tris != n_tris) or (o_verts != n_verts)

            # Validate output geometry integrity on EVERY primitive.
            pos_ai = np_['attributes']['POSITION']
            pos_acc = out_doc['accessors'][pos_ai]
            n_pos = read_accessor(out_doc, out_blob, pos_ai)
            if not np.all(np.isfinite(n_pos)):
                errors.append(f'mesh[{mi}].prim[{pi}] ({mat_name}) has non-finite POSITION')
            if 'min' not in pos_acc or 'max' not in pos_acc:
                errors.append(f'mesh[{mi}].prim[{pi}] ({mat_name}) missing POSITION min/max')
            else:
                if (np.max(np.abs(np.array(pos_acc['min']) - n_pos.min(axis=0))) > 1e-5
                        or np.max(np.abs(np.array(pos_acc['max']) - n_pos.max(axis=0))) > 1e-5):
                    errors.append(f'mesh[{mi}].prim[{pi}] ({mat_name}) POSITION accessor min/max mismatch')

            if 'indices' in np_:
                n_idx = read_accessor(out_doc, out_blob, np_['indices']).astype(np.int64)
                if len(n_idx) % 3 != 0:
                    errors.append(f'mesh[{mi}].prim[{pi}] ({mat_name}) index count not multiple of 3')
                if len(n_idx) and (int(n_idx.min()) < 0 or int(n_idx.max()) >= len(n_pos)):
                    errors.append(f'mesh[{mi}].prim[{pi}] ({mat_name}) index out of range')
                tri_i = n_idx.reshape(-1, 3)
            else:
                tri_i = np.arange(len(n_pos), dtype=np.int64).reshape(-1, 3)

            degen = 0
            if len(tri_i):
                p0, p1, p2 = n_pos[tri_i[:, 0]], n_pos[tri_i[:, 1]], n_pos[tri_i[:, 2]]
                area2 = np.linalg.norm(np.cross(p1 - p0, p2 - p0), axis=1)
                degen = int(
                    ((tri_i[:, 0] == tri_i[:, 1])
                     | (tri_i[:, 1] == tri_i[:, 2])
                     | (tri_i[:, 2] == tri_i[:, 0])
                     | (area2 <= 1e-16)).sum()
                )
            if decimated and degen > 0:
                errors.append(f'mesh[{mi}].prim[{pi}] ({mat_name}) has {degen} degenerate triangles')

            bad_normals = 0
            if 'NORMAL' in np_['attributes']:
                n_nrm = read_accessor(out_doc, out_blob, np_['attributes']['NORMAL'])
                if not np.all(np.isfinite(n_nrm)):
                    errors.append(f'mesh[{mi}].prim[{pi}] ({mat_name}) has non-finite NORMAL')
                nlen = np.linalg.norm(n_nrm, axis=1)
                bad_normals = int((np.abs(nlen - 1.0) > 1e-3).sum())
                if decimated and bad_normals > 0:
                    errors.append(f'mesh[{mi}].prim[{pi}] ({mat_name}) has {bad_normals} non-unit normals')

            for aname, aai in np_['attributes'].items():
                if aname in ('POSITION', 'NORMAL'):
                    continue
                arr = read_accessor(out_doc, out_blob, aai)
                if np.issubdtype(arr.dtype, np.floating) and not np.all(np.isfinite(arr)):
                    errors.append(f'mesh[{mi}].prim[{pi}] ({mat_name}) has non-finite {aname}')
                o_acc = orig_doc['accessors'][op['attributes'][aname]]
                n_acc = out_doc['accessors'][aai]
                if (o_acc['componentType'], o_acc['type'], bool(o_acc.get('normalized', False))) != (
                    n_acc['componentType'], n_acc['type'], bool(n_acc.get('normalized', False))
                ):
                    errors.append(f'mesh[{mi}].prim[{pi}] ({mat_name}) {aname} format changed')

            o_pos = read_accessor(orig_doc, orig_blob, op['attributes']['POSITION'])
            p_delta = float(max(
                np.max(np.abs(n_pos.min(axis=0) - o_pos.min(axis=0))),
                np.max(np.abs(n_pos.max(axis=0) - o_pos.max(axis=0))),
            ))
            p_delta_pct = (p_delta / max(ship_extent, 1e-9)) * 100.0
            if decimated and p_delta_pct > max_aabb_delta_pct:
                errors.append(
                    f'mesh[{mi}].prim[{pi}] ({mat_name}) AABB delta {p_delta_pct:.4f}% > {max_aabb_delta_pct:.4f}%'
                )

            # Untouched primitives must match original data identically.
            if not decimated:
                for aname in op['attributes']:
                    oa = read_accessor(orig_doc, orig_blob, op['attributes'][aname])
                    na = read_accessor(out_doc, out_blob, np_['attributes'][aname])
                    if not np.array_equal(oa, na):
                        errors.append(f'untouched mesh[{mi}].prim[{pi}] ({mat_name}) {aname} data changed')
                if 'indices' in op:
                    oi = read_accessor(orig_doc, orig_blob, op['indices'])
                    ni = read_accessor(out_doc, out_blob, np_['indices'])
                    if not np.array_equal(oi, ni):
                        errors.append(f'untouched mesh[{mi}].prim[{pi}] ({mat_name}) indices changed')
                for ti, (ot, nt_) in enumerate(zip(op.get('targets', []), np_.get('targets', []))):
                    for aname in ot:
                        oa = read_accessor(orig_doc, orig_blob, ot[aname])
                        na = read_accessor(out_doc, out_blob, nt_[aname])
                        if not np.array_equal(oa, na):
                            errors.append(f'untouched mesh[{mi}].prim[{pi}] morph target {ti} {aname} changed')

            uv_info = None
            if decimated and 'TEXCOORD_0' in np_['attributes']:
                o_uv = _uv_to_float2(
                    read_accessor(orig_doc, orig_blob, op['attributes']['TEXCOORD_0']),
                    orig_doc['accessors'][op['attributes']['TEXCOORD_0']],
                )
                n_uv = _uv_to_float2(
                    read_accessor(out_doc, out_blob, np_['attributes']['TEXCOORD_0']),
                    out_doc['accessors'][np_['attributes']['TEXCOORD_0']],
                )
                if 'indices' in op:
                    o_idx = read_accessor(orig_doc, orig_blob, op['indices']).astype(np.int64).reshape(-1, 3)
                else:
                    o_idx = np.arange(len(o_uv), dtype=np.int64).reshape(-1, 3)
                uv_info = _uv_health(o_uv, o_idx, n_uv, tri_i)
                uv_tol = 1e-4 if uv_info['orig_uv_span'] <= 1.01 else max(1e-4, 0.001 * uv_info['orig_uv_span'])
                if uv_info['bounds_overshoot'] > uv_tol:
                    errors.append(
                        f'mesh[{mi}].prim[{pi}] ({mat_name}) UV bounds overshoot '
                        f'{uv_info["bounds_overshoot"]} > {uv_tol:.6f}'
                    )

            prim_reports.append(dict(
                mesh_idx=mi,
                mesh_name=nm.get('name', ''),
                prim_idx=pi,
                mat_name=mat_name,
                decimated=decimated,
                orig_tris=o_tris,
                new_tris=n_tris,
                orig_verts=o_verts,
                new_verts=n_verts,
                orig_bytes=o_bytes,
                new_bytes=n_bytes,
                aabb_delta_abs=round(p_delta, 6),
                aabb_delta_pct=round(p_delta_pct, 5),
                degen_tris=degen,
                bad_normals=bad_normals,
                uv_health=uv_info,
            ))

    # 3. External texture files on disk (optional, enabled when sibling maps were copied).
    textures_verified = 0
    if check_textures:
        orig_dir = orig_path.parent
        out_dir = out_path.parent
        seen = set()
        for im in out_doc.get('images', []):
            uri = str(im.get('uri', ''))
            if not uri or uri in seen:
                continue
            seen.add(uri)
            src_img = (orig_dir / uri).resolve()
            dst_img = (out_dir / uri).resolve()
            if src_img.is_file():
                if not dst_img.is_file():
                    errors.append(f'missing external texture in output dir: {uri}')
                elif sha256_file(src_img) != sha256_file(dst_img):
                    errors.append(f'external texture SHA-256 mismatch: {uri}')
                else:
                    textures_verified += 1

    orig_total_tris = sum(r['orig_tris'] for r in prim_reports)
    new_total_tris = sum(r['new_tris'] for r in prim_reports)
    return dict(
        ok=(len(errors) == 0),
        errors=errors,
        orig_glb=str(orig_path),
        out_glb=str(out_path),
        orig_glb_bytes=orig_path.stat().st_size,
        out_glb_bytes=out_path.stat().st_size,
        orig_total_tris=orig_total_tris,
        new_total_tris=new_total_tris,
        ship_aabb_delta_abs=round(ship_aabb_delta, 6),
        ship_aabb_delta_pct=round(ship_aabb_delta_pct, 5),
        textures_verified=textures_verified,
        primitives=prim_reports,
    )


def copy_external_textures(doc, src_dir, out_dir):
    """Copy every external image URI referenced by doc byte-for-byte with SHA-256 check."""
    src_dir = Path(src_dir).resolve()
    out_dir = Path(out_dir).resolve()
    copied = []
    seen = set()
    for im in doc.get('images', []):
        uri = str(im.get('uri', ''))
        if not uri or uri.startswith('data:') or uri in seen:
            continue
        seen.add(uri)
        # Only allow sibling filenames or ../shared_inside/<file> canonical shared paths.
        parts = Path(uri).parts
        if Path(uri).is_absolute():
            raise ValueError(f'refusing absolute image URI: {uri}')
        if '..' in parts:
            if not (len(parts) == 3 and parts[0] == '..' and parts[1] == 'shared_inside'):
                raise ValueError(f'refusing unsafe relative image URI: {uri}')
        src_file = (src_dir / uri).resolve()
        dst_file = (out_dir / uri).resolve()
        if not src_file.is_file() or src_file.is_symlink():
            raise ValueError(f'missing or linked external texture: {src_file}')
        if dst_file == src_file:
            raise ValueError(f'refusing in-place texture copy: {dst_file}')
        if dst_file.is_symlink():
            raise ValueError(f'refusing symlink destination texture: {dst_file}')
        src_hash = sha256_file(src_file)
        if dst_file.exists() and sha256_file(dst_file) == src_hash:
            copied.append(dict(uri=uri, bytes=dst_file.stat().st_size, sha256=src_hash, reused=True))
            continue
        dst_file.parent.mkdir(parents=True, exist_ok=True)
        with atomic_output(dst_file) as out_f, src_file.open('rb') as in_f:
            shutil.copyfileobj(in_f, out_f)
        if sha256_file(dst_file) != src_hash:
            raise ValueError(f'SHA-256 mismatch after copying texture: {uri}')
        copied.append(dict(uri=uri, bytes=dst_file.stat().st_size, sha256=src_hash, reused=False))
    return copied


def _validate_out_dir(input_glb, out_dir):
    in_p = Path(input_glb).resolve()
    out_d = Path(out_dir).resolve()
    if out_d == in_p.parent:
        raise ValueError(
            f'refusing in-place write: --out ({out_d}) must differ from input folder ({in_p.parent})'
        )
    out_glb = out_d / in_p.name
    if out_glb == in_p:
        raise ValueError(f'refusing in-place overwrite of {in_p}')
    if out_d.exists() and (out_d.is_symlink() or not out_d.is_dir()):
        raise ValueError(f'invalid --out directory: {out_d}')
    if out_glb.exists() and out_glb.is_symlink():
        raise ValueError(f'refusing symlink output GLB: {out_glb}')
    return in_p, out_d, out_glb


def decimate_glb(
    input_glb,
    out_dir,
    hull_cap=250000,
    inside_cap=0,
    inside_min_tris=5000,
    delimit=('UV', 'SHARP', 'SEAM'),
    sharp_angle_deg=5.0,
    max_aabb_delta_pct=0.5,
    copy_textures=True,
    report_path=None,
):
    """Run full non-destructive GLB hull decimation + verification inside Blender."""
    in_p, out_d, out_glb = _validate_out_dir(input_glb, out_dir)
    doc, blob = read_glb_strict(in_p)
    entries, targets = plan_decimation(
        doc, hull_cap=hull_cap, inside_cap=inside_cap, inside_min_tris=inside_min_tris
    )

    replacements = {}
    decimate_stats = {}
    if targets:
        try:
            import bpy  # noqa: F401
        except ImportError as exc:
            raise RuntimeError(
                'Blender (bpy) is required to decimate geometry. '
                'Run via blender --background --factory-startup -P decimate_hull_glb.py -- ... '
                'or pass --blender PATH.'
            ) from exc
        for (mi, pi), tgt_tris in sorted(targets.items()):
            prim = doc['meshes'][mi]['primitives'][pi]
            out_attrs, out_metas, out_indices, st = decimate_primitive_blender(
                doc, blob, prim, tgt_tris, delimit=delimit, sharp_angle_deg=sharp_angle_deg
            )
            replacements[(mi, pi)] = (out_attrs, out_metas, out_indices)
            decimate_stats[f'{mi}:{pi}'] = st

    new_doc, new_blob = repack_glb_with_primitives(doc, blob, replacements)
    out_d.mkdir(parents=True, exist_ok=True)
    write_glb_strict(out_glb, new_doc, new_blob)

    copied = []
    if copy_textures:
        copied = copy_external_textures(new_doc, in_p.parent, out_d)

    verdict = verify_decimated_glb(
        in_p, out_glb, max_aabb_delta_pct=max_aabb_delta_pct, check_textures=copy_textures
    )
    verdict['hull_cap'] = int(hull_cap)
    verdict['inside_cap'] = int(inside_cap)
    verdict['delimit'] = sorted(delimit)
    verdict['sharp_angle_deg'] = float(sharp_angle_deg)
    verdict['textures_copied'] = len(copied)
    verdict['decimate_stats'] = decimate_stats
    if report_path:
        with atomic_output(report_path) as out_f:
            out_f.write(json.dumps(verdict, indent=2).encode('utf-8'))
    if not verdict['ok']:
        raise RuntimeError('verification failed: ' + '; '.join(verdict['errors']))
    return verdict


def _parse_delimit(raw):
    items = tuple(s.strip().upper() for s in raw.split(',') if s.strip())
    bad = [x for x in items if x not in VALID_DELIMIT]
    if bad:
        raise ValueError(f'invalid delimit items: {bad} (valid: {sorted(VALID_DELIMIT)})')
    if 'UV' not in items:
        raise ValueError('UV must remain in --delimit to protect baked texture seams')
    return items


def _cli_args(argv):
    if '--' in argv:
        return argv[argv.index('--') + 1:]
    return argv[1:]


def main(argv=None):
    argv = sys.argv if argv is None else argv
    parser = argparse.ArgumentParser(description='Non-destructive GLB hull decimation tool')
    parser.add_argument('input_glb', nargs='?', help='Input <CODE>.glb (read-only)')
    parser.add_argument('--out', help='Output directory (must differ from input directory)')
    parser.add_argument('--hull-cap', type=int, default=250000, help='Exterior hull triangle cap (default: 250000)')
    parser.add_argument('--inside-cap', type=int, default=0, help='Optional total interior triangle cap (0 = intact)')
    parser.add_argument('--inside-min-tris', type=int, default=5000, help='Minimum interior primitive tris to trim')
    parser.add_argument('--delimit', default='UV,SHARP,SEAM', help='Comma-separated Blender DECIMATE delimit flags')
    parser.add_argument('--sharp-angle-deg', type=float, default=5.0, help='Normal split angle threshold in degrees')
    parser.add_argument('--max-aabb-delta', type=float, default=0.5, help='Max allowed AABB delta percent (default: 0.5)')
    parser.add_argument('--no-copy-textures', action='store_true', help='Do not copy sibling textures to --out')
    parser.add_argument('--report', help='Optional path to write JSON report')
    parser.add_argument('--dry-run', action='store_true', help='Inspect and print decimation plan without modifying anything')
    parser.add_argument('--verify-only', nargs=2, metavar=('ORIG_GLB', 'OUT_GLB'), help='Verify an output GLB against original')
    parser.add_argument('--blender', help='Path to blender.exe when invoking from plain Python')
    args = parser.parse_args(_cli_args(argv))

    if args.verify_only:
        res = verify_decimated_glb(
            args.verify_only[0],
            args.verify_only[1],
            max_aabb_delta_pct=args.max_aabb_delta,
            check_textures=not args.no_copy_textures,
        )
        print(json.dumps(res, indent=2))
        return 0 if res['ok'] else 1

    if not args.input_glb:
        parser.error('input_glb is required unless --verify-only is given')

    delimit = _parse_delimit(args.delimit)

    if args.dry_run:
        doc, _ = read_glb_strict(args.input_glb)
        entries, _ = plan_decimation(
            doc, hull_cap=args.hull_cap, inside_cap=args.inside_cap, inside_min_tris=args.inside_min_tris
        )
        print(json.dumps(dict(
            mode='dry-run',
            input_glb=str(Path(args.input_glb).resolve()),
            hull_cap=args.hull_cap,
            inside_cap=args.inside_cap,
            total_tris=sum(e['tris'] for e in entries),
            primitives=entries,
        ), indent=2))
        return 0

    if not args.out:
        parser.error('--out is required for decimation')

    if args.blender:
        # Delegate execution to Blender subprocess cleanly.
        forward = [
            args.input_glb,
            '--out', args.out,
            '--hull-cap', str(args.hull_cap),
            '--inside-cap', str(args.inside_cap),
            '--inside-min-tris', str(args.inside_min_tris),
            '--delimit', ','.join(delimit),
            '--sharp-angle-deg', str(args.sharp_angle_deg),
            '--max-aabb-delta', str(args.max_aabb_delta),
        ]
        if args.no_copy_textures:
            forward.append('--no-copy-textures')
        if args.report:
            forward.extend(['--report', args.report])
        cmd = [
            args.blender, '--background', '--factory-startup', '--python-exit-code', '1',
            '-P', str(Path(__file__).resolve()), '--', *forward,
        ]
        proc = subprocess.run(cmd)
        return proc.returncode

    res = decimate_glb(
        args.input_glb,
        args.out,
        hull_cap=args.hull_cap,
        inside_cap=args.inside_cap,
        inside_min_tris=args.inside_min_tris,
        delimit=delimit,
        sharp_angle_deg=args.sharp_angle_deg,
        max_aabb_delta_pct=args.max_aabb_delta,
        copy_textures=not args.no_copy_textures,
        report_path=args.report,
    )
    print(json.dumps(res, indent=2))
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
