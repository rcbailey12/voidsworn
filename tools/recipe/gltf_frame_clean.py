"""Stage 7 glTF frame hygiene (issue 4918, pure Python + NumPy, no Blender)."""
from collections import Counter
import json, os, struct
from pathlib import Path
import numpy as np
import destruct_v2 as D2

FACE_AREA_MIN, FRAME_SIN_MIN, FRAME_LEN_MIN, UNIT_TOL = 1e-12, 1e-3, 0.5, 1e-5  # matches check_export.py

def collapsed(p, idx):
    """True for each triangle with no area. The station reports use this too, so they count what the export keeps."""
    p = np.asarray(p, np.float64)
    with np.errstate(all='ignore'):
        a2 = np.linalg.norm(np.cross(p[idx[:, 1]] - p[idx[:, 0]], p[idx[:, 2]] - p[idx[:, 0]]), axis=1)
        return ~((a2 > FACE_AREA_MIN) & np.isfinite(a2))

def _view(g, buf, acc_i):
    a = g['accessors'][acc_i]; bv = g['bufferViews'][a['bufferView']]
    dt = np.dtype(D2.CT[a['componentType']]).newbyteorder('<'); nc = D2.NC[a['type']]; n = int(a['count'])
    return np.empty((0, nc), dtype=dt) if n == 0 else np.ndarray((n, nc), dt, buf, bv.get('byteOffset', 0) + a.get('byteOffset', 0), (bv.get('byteStride') or (dt.itemsize * nc), dt.itemsize))

def _set_minmax(acc, arr):
    if not len(arr) or (acc['componentType'] == 5126 and not np.isfinite(arr).all()): acc.pop('min', None); acc.pop('max', None); return
    cast = float if acc['componentType'] == 5126 else int; flat = arr.reshape(len(arr), -1)
    acc['min'], acc['max'] = [cast(v) for v in flat.min(0)], [cast(v) for v in flat.max(0)]

def _append(W, arr, tpl_acc, tpl_bv, force_minmax=False):
    idx = W.add(arr, tpl_acc['componentType'], tpl_acc['type'], target=tpl_bv.get('target'), minmax=False); acc = W.g['accessors'][idx]
    if tpl_acc.get('normalized'): acc['normalized'] = True
    if force_minmax or 'min' in tpl_acc or 'max' in tpl_acc: _set_minmax(acc, arr)
    return idx

def weld_exact_vertices(g, blob, code):
    """Final Stage 7 pass. Keep every triangle corner byte-identical, including v2 labels."""
    # A16 is the pinned export fixture. compact() expects a single dense glTF buffer.
    if code == 'C19_51' or len(g['buffers']) != 1 or any('sparse' in a for a in g['accessors']):
        return blob, 0
    W = D2.Writer(g, blob)
    removed = 0
    for mesh in g['meshes']:
        for pr in mesh['primitives']:
            if pr.get('mode', 4) != 4 or 'indices' not in pr or 'extensions' in pr:
                continue
            if g['accessors'][pr['attributes']['POSITION']]['count'] < 2:
                continue
            # Work within one material. Include every custom stream and morph delta.
            fields = [(attrs, key, i) for attrs in (pr['attributes'], *pr.get('targets', ()))
                      for key, i in attrs.items()]
            rows = np.hstack([np.ascontiguousarray(_view(g, blob, i)).view('u1').reshape(g['accessors'][i]['count'], -1)
                              for _, _, i in fields])
            keys = rows.view(np.dtype((np.void, rows.shape[1]))).ravel()
            _, first, inverse = np.unique(keys, return_index=True, return_inverse=True)
            if len(first) == len(rows):
                continue
            # Restore source vertex order. Never reorder the triangles in a destruct range.
            order = first.argsort()
            keep = first[order]
            remap = order.argsort()[inverse]
            removed += len(rows) - len(keep)
            for attrs, key, i in fields:
                a = g['accessors'][i]
                attrs[key] = _append(W, _view(g, blob, i)[keep], a, g['bufferViews'][a['bufferView']])
            i = pr['indices']
            a = g['accessors'][i]
            pr['indices'] = _append(W, remap[_view(g, blob, i).ravel()], a, g['bufferViews'][a['bufferView']])
    return (D2.compact(g, bytes(W.blob)) if removed else blob), removed

def _write_attr(g, W, pr, key, rows, vals, full, acc_refs, slice_refs):
    acc_i = pr['attributes'][key]; acc = g['accessors'][acc_i]; skey = (acc['bufferView'], acc.get('byteOffset', 0))
    if acc_refs[acc_i] > 1 or slice_refs[skey] > 1:
        pr['attributes'][key] = _append(W, full, acc, g['bufferViews'][acc['bufferView']], force_minmax=(key == 'POSITION')); acc_refs[acc_i] -= 1; slice_refs[skey] -= 1; return True
    v = _view(g, W.blob, acc_i); v[rows] = vals
    if 'min' in acc or 'max' in acc: _set_minmax(acc, v)
    return False

def _sync_v2(g, buf, node):
    v2 = ((node.get('extras') or {}).get('voidsworn_destruct') or {}).get('v2'); segs = (v2 or {}).get('segments') or []
    if not segs or 'mesh' not in node: return
    lattr = (v2.get('label') or {}).get('attribute', D2.LABEL_ATTR); mats = g.get('materials') or []; counts = [0] * len(segs); ranges = []
    for pr in g['meshes'][node['mesh']].get('primitives', []):
        if lattr not in pr.get('attributes', {}): continue
        lab = _view(g, buf, pr['attributes'][lattr]).copy()[:, 0]
        idx = _view(g, buf, pr['indices']).copy().reshape(-1, 3).astype(np.int64) if 'indices' in pr else np.arange((len(lab) // 3) * 3, dtype=np.int64).reshape(-1, 3)
        ts = np.round(lab[idx[:, 0]]).astype(np.int64); rr = []; t0 = 0
        for s in range(len(segs)):
            c = int((ts == s).sum())
            if c: rr.append([s, t0, c]); t0 += c; counts[s] += c
        ranges.append(dict(surface=mats[pr['material']].get('name', '') if 'material' in pr else '', ranges=rr))
    v2['ranges'] = ranges
    for s, row in enumerate(segs): row['triangles'] = counts[s]

def clean_gltf_frames(g, blob, *, drop_faces=True, repair_tangents=True, repair_interior_tangents=False):
    """Drop zero-area triangles and orthonormalize bad tangents on drawn exterior primitives."""
    nodes = g.get('nodes') or []; meshes = g.get('meshes') or []; mats = g.get('materials') or []
    interiors = {m for n in nodes for m in ((n.get('extras') or {}).get('voidsworn_destruct') or {}).get('interior_materials') or ()}
    prim_nodes = {}
    for ni, n in enumerate(nodes):
        if 'mesh' not in n or (n.get('extras') or {}).get('kind') == 'joint_face': continue
        has_v2 = bool(((n.get('extras') or {}).get('voidsworn_destruct') or {}).get('v2'))
        for pi, pr in enumerate(meshes[n['mesh']].get('primitives', [])):
            if pr.get('mode', 4) != 4 or 'POSITION' not in pr.get('attributes', {}): continue
            is_int = (mats[pr['material']].get('name', '') if 'material' in pr else '') in interiors
            if not is_int or (repair_interior_tangents and has_v2): prim_nodes.setdefault((n['mesh'], pi), []).append((ni, is_int))
    acc_refs = Counter(a for m in meshes for pr in m.get('primitives', [])
                       for a in (*pr.get('attributes', {}).values(), *(a for t in pr.get('targets', ()) for a in t.values()), *((pr['indices'],) if 'indices' in pr else ())))
    slice_refs = Counter()
    for i, a in enumerate(g.get('accessors') or []):
        if i in acc_refs and 'bufferView' in a: slice_refs[(a['bufferView'], a.get('byteOffset', 0))] += acc_refs[i]
    WM = D2._world(g) if nodes else {}; W = D2.Writer(g, blob); dropped = repaired = touched_prims = 0; needs_compact = False; empty_prims = []; v2_nodes = set()
    for (mi, pi), n_list in prim_nodes.items():
        pr = meshes[mi]['primitives'][pi]; at = pr['attributes']; touched = False
        pos_l = _view(g, W.blob, at['POSITION']).copy().astype(np.float64); indexed = 'indices' in pr
        idx = _view(g, W.blob, pr['indices']).copy().reshape(-1, 3).astype(np.int64) if indexed else np.arange((len(pos_l) // 3) * 3, dtype=np.int64).reshape(-1, 3)
        if drop_faces and len(idx) and not any(is_int for _, is_int in n_list):
            bad = np.zeros(len(idx), bool)
            with np.errstate(all='ignore'):
                for ni, _ in n_list:
                    M = WM[ni]; bad |= collapsed(pos_l @ M[:3, :3].T + M[:3, 3], idx)
            if bad.any():
                keep = ~bad; dropped += int(bad.sum()); touched = needs_compact = True
                v2_nodes.update(ni for ni, _ in n_list if ((nodes[ni].get('extras') or {}).get('voidsworn_destruct') or {}).get('v2'))
                if indexed:
                    oa = g['accessors'][pr['indices']]; idx = idx[keep]
                    if len(idx): pr['indices'] = _append(W, idx.reshape(-1), oa, g['bufferViews'][oa['bufferView']])
                    else: empty_prims.append((mi, pi))
                else:
                    kv = np.flatnonzero(np.repeat(keep, 3))
                    if len(kv):
                        for d in [pr['attributes'], *pr.get('targets', ())]:
                            for k, oi in list(d.items()):
                                oa = g['accessors'][oi]; d[k] = _append(W, _view(g, W.blob, oi).copy()[kv], oa, g['bufferViews'][oa['bufferView']], force_minmax=(k == 'POSITION'))
                        pos_l = pos_l[kv]; idx = np.arange(len(kv), dtype=np.int64).reshape(-1, 3)
                    else: idx = np.zeros((0, 3), np.int64); empty_prims.append((mi, pi))
        tan_i = at.get('TANGENT')
        if repair_tangents and tan_i is not None and len(idx) and g['accessors'][tan_i]['componentType'] == 5126 and g['accessors'][tan_i]['type'] == 'VEC4':
            nrm = None; nrm_i = at.get('NORMAL')
            if nrm_i is not None and g['accessors'][nrm_i]['componentType'] == 5126 and g['accessors'][nrm_i]['type'] == 'VEC3':
                nrm = _view(g, W.blob, nrm_i).copy(); nu = nrm.astype(np.float64)
                with np.errstate(all='ignore'):
                    nl = np.linalg.norm(nu, axis=1); gn = np.isfinite(nu).all(axis=1) & np.isfinite(nl) & (nl >= FRAME_LEN_MIN)
                    if not gn.all():
                        bn = np.flatnonzero(~gn); an = np.zeros_like(pos_l); fn = np.cross(pos_l[idx[:, 1]] - pos_l[idx[:, 0]], pos_l[idx[:, 2]] - pos_l[idx[:, 0]])
                        for k in range(3): np.add.at(an, idx[:, k], fn)
                        r, av = nu[bn], an[bn]; rf, af = np.isfinite(r).all(axis=1), np.isfinite(av).all(axis=1)
                        rl, al = np.where(rf, np.linalg.norm(np.where(rf[:, None], r, 0.0), axis=1), 0.0), np.where(af, np.linalg.norm(np.where(af[:, None], av, 0.0), axis=1), 0.0)
                        fix_n = np.where((rl > 1e-6)[:, None], r / np.where(rl > 1e-6, rl, 1.0)[:, None], np.where((al > 1e-12)[:, None], av / np.where(al > 1e-12, al, 1.0)[:, None], [0.0, 1.0, 0.0])).astype(np.float32)
                        nrm[bn] = fix_n; touched = True; needs_compact |= _write_attr(g, W, pr, 'NORMAL', bn, fix_n, nrm, acc_refs, slice_refs)
            tan = _view(g, W.blob, tan_i).copy(); tu = tan.astype(np.float64); n_unit = None
            with np.errstate(all='ignore'):
                tl = np.linalg.norm(tu[:, :3], axis=1)
                gt = np.isfinite(tu).all(axis=1) & np.isfinite(tl) & (tl >= FRAME_LEN_MIN) & (np.abs(tl - 1.0) <= UNIT_TOL) & ((tu[:, 3] == 1.0) | (tu[:, 3] == -1.0))
                if nrm is not None:
                    nu = nrm.astype(np.float64); n_unit = nu / np.linalg.norm(nu, axis=1, keepdims=True)
                    sine = np.linalg.norm(np.cross(n_unit, tu[:, :3]), axis=1) / tl; gt &= np.isfinite(sine) & (sine >= FRAME_SIN_MIN)
                if not gt.all():
                    bv = np.flatnonzero(~gt); bt = tu[bv]; bx = bt[:, :3]; fin = np.isfinite(bx).all(axis=1); sx = np.where(fin[:, None], bx, 0.0); bl = np.where(fin, np.linalg.norm(sx, axis=1), 0.0)
                    if n_unit is not None:
                        bn = n_unit[bv]; proj = sx - bn * np.einsum('ij,ij->i', sx, bn)[:, None]; pl = np.linalg.norm(proj, axis=1); use_gs = fin & (bl > 1e-6) & (pl >= FRAME_SIN_MIN * bl) & (pl > 1e-6)
                        fb = np.cross(np.where((np.abs(bn[:, 1]) < 0.9)[:, None], [0.0, 1.0, 0.0], [1.0, 0.0, 0.0]), bn)
                        fxyz = np.where(use_gs[:, None], proj / np.where(use_gs, pl, 1.0)[:, None], fb / np.linalg.norm(fb, axis=1, keepdims=True))
                    else: ok = fin & (bl > 1e-6); fxyz = np.where(ok[:, None], sx, [1.0, 0.0, 0.0]) / np.where(ok, bl, 1.0)[:, None]
                    fixed = np.column_stack((fxyz, np.where(np.isfinite(bt[:, 3]), np.copysign(1.0, bt[:, 3]), 1.0))).astype(np.float32)
                    tan[bv] = fixed; repaired += len(bv); touched = True; needs_compact |= _write_attr(g, W, pr, 'TANGENT', bv, fixed, tan, acc_refs, slice_refs)
        if touched: touched_prims += 1
    for mi, pi in sorted(empty_prims, reverse=True):
        del meshes[mi]['primitives'][pi]
        if not meshes[mi]['primitives']: raise ValueError(f'mesh {mi} ({", ".join(n.get("name", "") for n in nodes if n.get("mesh") == mi) or meshes[mi].get("name", "")}) has no non-degenerate triangles left')
    for ni in v2_nodes: _sync_v2(g, W.blob, nodes[ni])
    return (D2.compact(g, bytes(W.blob)) if needs_compact else (bytes(W.blob) if touched_prims else bytes(blob))), dict(collapsed_dropped=dropped, tangents_repaired=repaired, primitives_touched=touched_prims)

def _tris(g):
    """Triangles by node name."""
    out = Counter()
    for n in g.get('nodes', ()):
        for pr in g['meshes'][n['mesh']]['primitives'] if 'mesh' in n else ():
            out[n.get('name', '')] += g['accessors'][pr.get('indices', pr['attributes']['POSITION'])]['count'] // 3
    return out

def clean_glb(path):
    """Clean one exported station, bay, map prop or wreck GLB in place (issue 4964). Returns the triangles dropped by node name.
    Hardpoints, UVs and materials are all optional here. A GLB with nothing to fix keeps its exact bytes."""
    path = Path(path); data = path.read_bytes()
    if len(data) < 28 or data[:4] != b'glTF' or data[16:20] != b'JSON': raise ValueError(f'{path.name} is not a GLB')
    end = 20 + struct.unpack_from('<I', data, 12)[0]; g = json.loads(data[20:end])
    if data[end + 4:end + 8] != b'BIN\0' or len(g.get('buffers', ())) != 1: raise ValueError(f'{path.name} needs one embedded buffer')
    before = _tris(g); blob, st = clean_gltf_frames(g, data[end + 8:end + 8 + struct.unpack_from('<I', data, end)[0]])
    if st['primitives_touched']:
        blob += b'\0' * (-len(blob) % 4); js = json.dumps(g, separators=(',', ':')).encode('utf-8'); js += b' ' * (-len(js) % 4)
        part = path.with_name(path.name + '.part')
        part.write_bytes(struct.pack('<4sII', b'glTF', 2, 28 + len(js) + len(blob)) + struct.pack('<I4s', len(js), b'JSON') + js
                         + struct.pack('<I4s', len(blob), b'BIN\0') + blob)
        os.replace(part, path)
    print(f"[frame clean] {path.name}: dropped {st['collapsed_dropped']} faces, repaired {st['tangents_repaired']} tangents", flush=True)
    return before - _tris(g)
