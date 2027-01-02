"""CPU audit of exported ship materials. JSON on stdout, table and failures on stderr.

python tools/recipe/surface_gate.py V18_51 I8_37 H4_11
python tools/recipe/surface_gate.py --strict path/to/CODE.glb
python tools/recipe/surface_gate.py --fleet --root path/to/ships > fleet.json
See docs/ship_pipeline/detail_floors.md for units and overlap ownership.
"""
import argparse
import hashlib
import io
import json
import math
import numbers
import operator
from pathlib import Path
import re
import struct
import sys
from urllib.parse import unquote

import numpy as np
from PIL import Image

import gamedata
from check_export import accessor, world_matrices
from glb_io import read_glb
from detail_check import raster, roughness_rms

GODOT = Path(__file__).resolve().parents[2] / 'godot'
INSTALLED = Path.home() / 'Downloads/voidsworn_test/build/godot/assets/ships'
C26 = 66.9
NOISE = dict(polished=.020, painted=.030, forged=.035, salvage=.040)
MATERIAL = dict(ithar='polished', deathless='polished', hegemony='painted',
                voidsworn='forged', corsair='salvage', chorus='painted')
KNOWN_FACTIONS = frozenset(MATERIAL)
WAIVERS_PATH = Path(__file__).resolve().with_name('material_waivers.json')
BCF_TOL_DEFAULT = 0.005
# Ashfall (corsair hull atlas only) occupied-texel red-paint gate (Issue #5393).
# Fail B is a calibration band fitted against live C14s_23 R3 vs C16/C13/C15/C19 P3 controls.
ASHFALL_RED_SHARE_MIN_PCT = 10.0
ASHFALL_RED_METAL_MAX = 0.15
ASHFALL_RED_CAL_R_MAX = 110.0
ASHFALL_RED_CAL_SAT_MIN = 0.65
DECK_LIMIT_DEFAULT = 4.0
DECK_LIMIT = dict(voidsworn=4.0, hegemony=4.0, deathless=4.0,
                  corsair=6.0, ithar=6.0, chorus=8.0)
DARK_FACTIONS = frozenset({'deathless', 'corsair', 'hegemony'})
LUMA = np.array([.2126, .7152, .0722], np.float32)
_SRGB_U8 = np.arange(256, dtype=np.float32) / 255.0
SRGB_TO_LIN = np.where(_SRGB_U8 <= .04045, _SRGB_U8 / 12.92, ((_SRGB_U8 + .055) / 1.055) ** 2.4).astype(np.float32)
# Calibration limits, percentages except where named. Counts describe the
# atlas, but area decides whether small islands starve a visible surface.
COMPARISONS = {'>=': operator.ge, '<=': operator.le, '==': operator.eq}
LIMITS = {
    'occupancy_pct': ('>=', 50), 'c26_median': ('>=', C26),
    'sliver_area_pct': ('<=', 5), 'collapsed_area_pct': ('<=', .1),
    'unapproved_overlap_pct': ('<=', .25), 'empty_texel_pct': ('<=', 0),
    'near_black_pct': ('<=', 5),
    'deck_p95_deg': ('<=', DECK_LIMIT_DEFAULT), 'deck_rms_deg': ('<=', DECK_LIMIT_DEFAULT),
    'raw_split_pct': ('<=', 5), 'base_format': ('==', 'PNG'),
}
STRIP_SLOT, STRIP_CELL = 4, 48  # kits/shared/atlas_v2.py: the fasteners' COLOR_0 slot and cell, px
for band in ('1_2', '3_16'):
    for channel in ('albedo', 'rough', 'ao'):
        LIMITS[f'gutter_{band}_{channel}_pct'] = ('<=', 0)


def drawn_length(code, entry, curve=None):
    """ShipView fits the transformed X extent to HullTable.drawn_length."""
    if 'drawn_length' in entry:
        return float(entry['drawn_length'])
    table = (GODOT / 'render/hull_table.gd').read_text(encoding='utf-8')
    rules = (GODOT / 'rules/rules.gd').read_text(encoding='utf-8')

    def constant(text, name):
        return json.loads(re.search(r'const ' + name + r' := (\{[^}]*\}|\[.*\]|[\d.]+)', text)[1])

    if code == 'O1_37':
        props = (GODOT / 'assets/ships/a4_props.gd').read_text(encoding='utf-8')
        return constant(props, 'LARGE_STATION_SIZE')
    cls = entry.get('cls')
    if code in constant(table, 'CRAFT_CODES'):
        cls = 'Squadron'
    elif code == 'O2_37':
        cls = 'Transport'
    factor = constant(table, 'SQUADRON_K') if cls == 'Squadron' else 1.
    if cls in constant(rules, 'TWO_HEX_CLS'):
        return 2 * constant(table, 'HEX_ACROSS')
    length = constant(table, 'HULL_LEN').get(code, constant(table, 'CLS_LEN').get(cls, entry.get('length_world')))
    if code == 'O3_11':
        length = constant(table, 'BEACON_SRC_LEN')
    if length is None:
        return None  # standalone GLBs use their own units
    points = curve or constant(table, 'SIZE_CURVE')
    for (x, y), (xx, yy) in zip(points, points[1:]):
        if length <= xx or xx == points[-1][0]:
            return factor * (y + (length - x) * (yy - y) / (xx - x))
    raise ValueError('size curve needs at least two points')


def weighted(values, weights, fractions):
    order = np.argsort(values)
    sums = weights[order].cumsum()
    return values[order[np.searchsorted(sums, sums[-1] * np.asarray(fractions))]]


def edge_pairs(vertices):
    """Weld split glTF vertices by value. Return manifold edge pairs and boundary edges."""
    v = np.ascontiguousarray(vertices + 0.)  # canonicalize signed zero
    keys = v.view(np.dtype((np.void, v.itemsize * v.shape[-1]))).ravel()
    ids = np.unique(keys, return_inverse=True)[1].reshape(-1, 3)
    a, b = ids.ravel(), np.roll(ids, -1, axis=1).ravel()
    key = np.minimum(a, b) * np.int64(len(a)) + np.maximum(a, b)
    order = key.argsort()
    same = np.diff(key[order]) == 0
    paired = same & ~np.r_[False, same[:-1]] & ~np.r_[same[1:], False]
    boundary = ~(np.r_[False, same] | np.r_[same, False])
    return order[:-1][paired], order[1:][paired], order[boundary], a > b


def strip_faces(g, blob, attr, f):
    """Faces whose corners all carry the fastener slot in COLOR_0 (kits/shared/atlas_v2.py write_micro_id)."""
    if 'COLOR_0' not in attr:
        return np.zeros(len(f), bool)
    colour = accessor(g, blob, attr['COLOR_0'])
    if colour.shape[1] < 4:
        return np.zeros(len(f), bool)
    top = np.iinfo(colour.dtype).max if colour.dtype.kind == 'u' else 1
    slot = np.rint(colour[:, 3] / top * 255).astype(int) // 32
    return (slot[f] == STRIP_SLOT).all(axis=1)


def unique_cells(centre, order):
    """For each strip island, whether it is the first in order to lie on its cell. The rest share that island's texels."""
    first, cells = np.zeros(len(centre), bool), []
    for k in order:
        if not any(abs(centre[k] - c).max() < STRIP_CELL / 2 for c in cells):
            cells.append(centre[k])
            first[k] = True
    return first


def islands(pos, uv, area, strip=None):
    # A shared point is not a seam join. Both 3D endpoints and UVs must match.
    a, b, boundary, _ = edge_pairs(np.concatenate((pos, uv), axis=2))
    parent = np.arange(len(area))
    i, j = a // 3, b // 3
    while len(i):
        np.minimum.at(parent, np.maximum(i, j), np.minimum(i, j))
        while np.any(parent != parent[parent]):
            parent = parent[parent]
        i, j = parent[i], parent[j]
        different = i != j
        i, j = i[different], j[different]
    lengths = np.linalg.norm(uv - np.roll(uv, -1, axis=1), axis=2).ravel()
    perim = np.bincount(parent[boundary // 3], lengths[boundary], minlength=len(area))
    sizes = np.bincount(parent, area, minlength=len(area))
    copies, total = {}, area.sum()
    if strip is not None and strip.any():
        # Hundreds of studs share one cell. Counted each time, their area would swamp the real
        # slivers' share, so every cell counts once, as its largest stud, and by the same rules.
        shared = np.unique(parent[strip])
        shared = shared[(sizes[shared] > 0) & (np.bincount(parent, ~strip, minlength=len(area))[shared] == 0)]
        low, high = np.full((len(area), 2), np.inf), np.full((len(area), 2), -np.inf)
        np.minimum.at(low, parent, uv.min(axis=1))
        np.maximum.at(high, parent, uv.max(axis=1))
        first = unique_cells((low[shared] + high[shared]) / 2, np.argsort(-sizes[shared], kind='stable'))
        sizes[shared[~first]] = 0
        copies, total = dict(strip_copies=int((~first).sum())), sizes.sum()
    thin = (sizes > 0) & (2 * sizes < 4 * perim)
    return dict(islands=int((sizes > 0).sum()), slivers=int(thin.sum()),
                sliver_area_pct=100 * float(sizes[thin].sum()) / max(float(total), 1e-20),
                tiny_islands=int(((sizes > 0) & (sizes < 16)).sum()), **copies)


def edge_stats(pos, normal, face):
    a, b, _, reverse = edge_pairs(pos)
    flat = normal.reshape(-1, 3)
    other = np.roll(normal, -1, axis=1).reshape(-1, 3)

    def ends(k):
        return np.where(reverse[k, None], flat[k], other[k])

    def dot(x, y):
        return np.einsum('ij,ij->i', x, y)

    # Compare both ends in consistent order, including seams with duplicated indices.
    end1 = ends(a) - ends(b)
    end2 = flat[a] + other[a] - flat[b] - other[b] - end1
    split = np.maximum(dot(end1, end1), dot(end2, end2)) > 1e-6
    cosine = dot(face[a // 3], face[b // 3])
    raw = int((split & (cosine < .5)).sum())
    facets = int((split & (cosine >= .5) & (cosine < np.cos(np.radians(5)))).sum())
    return dict(shared_edges=len(a), raw_split_edges=raw, raw_split_pct=100 * raw / max(1, len(a)),
                faceted_edges=facets, faceted_pct=100 * facets / max(1, len(a)))


def coverage(uv, up, owners, groups, shape, strip):
    """Count only shared pixels owned exclusively by one declared group of distinct nodes."""
    delta = np.zeros(shape, np.int32)
    raster(delta, uv[up & ~strip])
    deck = delta.cumsum(axis=1, dtype=np.int32) > 0
    raster(delta, uv[~up & ~strip])
    counts = delta.cumsum(axis=1, dtype=np.int32)
    if strip.any():  # studs share their cell on purpose; anything else on a cell is still an overlap
        delta.fill(0)
        raster(delta, uv[strip])
        counts += delta.cumsum(axis=1, dtype=np.int32) > 0
    occupied, overlap = counts > 0, counts > 1
    bad = overlap.copy()
    seen = set()
    for group in groups:
        if (not isinstance(group, list) or len(group) < 2 or len(set(group)) != len(group)
                or seen.intersection(group)
                or not set(group).issubset(owners)):
            raise ValueError(f'invalid overlap owners {group}, available {list(owners)}')
        seen.update(group)
        hits = np.zeros(shape, np.int32)
        for name in group:
            delta.fill(0)
            raster(delta, uv[owners[name] & ~strip])
            hits += delta.cumsum(axis=1, dtype=np.int32) > 0
        bad &= counts != hits
    den = max(1, int(occupied.sum()))
    return occupied, deck, dict(occupancy_pct=100 * float(occupied.mean()),
                                overlap_pct=100 * int(overlap.sum()) / den,
                                unapproved_overlap_pct=100 * int(bad.sum()) / den)


def _linear_to_srgb_255(c):
    c = np.clip(c, 0.0, 1.0)
    return np.where(c <= .0031308, c * 12.92, 1.055 * (c ** (1.0 / 2.4)) - .055) * 255.0


def _finite_real(val):
    if isinstance(val, bool) or not isinstance(val, numbers.Real):
        return False
    try:
        return math.isfinite(float(val))
    except (OverflowError, TypeError, ValueError):
        return False


def _vec4_close(actual, target, tol):
    return (len(actual) == 4 and len(target) == 4
            and all(abs(float(a) - float(b)) <= tol for a, b in zip(actual, target)))


def _glb_sha256(path):
    digest = hashlib.sha256()
    with Path(path).open('rb') as src:
        for chunk in iter(lambda: src.read(1 << 20), b''):
            digest.update(chunk)
    return digest.hexdigest()


def load_material_waivers(path=None):
    src = Path(path) if path is not None else WAIVERS_PATH
    data = json.loads(src.read_text(encoding='utf-8-sig'))
    if not isinstance(data, dict):
        raise ValueError(f'material waivers must be a JSON object: {src}')
    tol = data.get('bcf_tol', BCF_TOL_DEFAULT)
    if not _finite_real(tol) or float(tol) < 0:
        raise ValueError(f'invalid bcf_tol in {src}: {tol!r}')
    sha_waivers = data.get('sha_waivers', {})
    fac_allow = data.get('faction_code_allowlist', {})
    if not isinstance(sha_waivers, dict) or not isinstance(fac_allow, dict):
        raise ValueError(f'invalid waiver registry sections in {src}')
    return dict(bcf_tol=float(tol), sha_waivers=sha_waivers, faction_code_allowlist=fac_allow)


def ashfall_red_stats(base_occ, metal_occ):
    """Occupied-texel red-paint statistics for Ashfall (corsair) hull atlases."""
    occ_n = len(base_occ)
    if not occ_n:
        return dict(ashfall_red_share_pct=0.0, ashfall_red_texels=0,
                    ashfall_red_r_median=None, ashfall_red_sat_median=None,
                    ashfall_red_metal_median=None)
    rgb = base_occ[:, :3].astype(np.float32)
    r, g, b = rgb[:, 0], rgb[:, 1], rgb[:, 2]
    mx = rgb.max(axis=1)
    mn = rgb.min(axis=1)
    span = mx - mn
    sat = np.divide(span, mx, out=np.zeros_like(mx), where=mx > 0)
    hue_gb = np.divide(g - b, span, out=np.zeros_like(span), where=span > 0)
    is_red = (r == mx) & (sat > 0.35) & (r > 40.0) & (hue_gb < 0.4)
    red_n = int(is_red.sum())
    share_pct = 100.0 * red_n / occ_n
    if not red_n:
        return dict(ashfall_red_share_pct=share_pct, ashfall_red_texels=0,
                    ashfall_red_r_median=None, ashfall_red_sat_median=None,
                    ashfall_red_metal_median=None)
    return dict(ashfall_red_share_pct=share_pct, ashfall_red_texels=red_n,
                ashfall_red_r_median=float(np.median(r[is_red])),
                ashfall_red_sat_median=float(np.median(sat[is_red])),
                ashfall_red_metal_median=float(np.median(metal_occ[is_red])))


def _check_material_factors(code, faction, atlas, mat_name, pbr, glb_sha, waivers):
    """Validate unity baseColorFactor (RGBA) and scalar metallic/roughness factors on exact <CODE>_hull/_parts."""
    if faction not in KNOWN_FACTIONS or mat_name not in (code + '_hull', code + '_parts'):
        return [], None
    tol = waivers['bcf_tol']
    failures, waiver_used = [], None
    raw_bcf = pbr.get('baseColorFactor')
    if raw_bcf is not None:
        if isinstance(raw_bcf, (list, tuple)) and len(raw_bcf) == 4 and all(_finite_real(x) for x in raw_bcf):
            bcf_rgba = [float(x) for x in raw_bcf]
            if not _vec4_close(bcf_rgba, (1.0, 1.0, 1.0, 1.0), tol):
                sha_entry = waivers['sha_waivers'].get(code, {}).get(glb_sha)
                sha_expected = sha_entry.get('base_color_factor', {}).get(atlas) if isinstance(sha_entry, dict) else None
                fac_entry = waivers['faction_code_allowlist'].get(faction)
                fac_expected = (fac_entry.get('base_color_factor', {}).get(atlas)
                                if isinstance(fac_entry, dict) and code in fac_entry.get('codes', ()) else None)
                if (isinstance(sha_expected, (list, tuple)) and len(sha_expected) == 4
                        and all(_finite_real(x) for x in sha_expected)
                        and _vec4_close(bcf_rgba, sha_expected, tol)):
                    waiver_used = f'sha:{glb_sha[:12]}'
                elif (isinstance(fac_expected, (list, tuple)) and len(fac_expected) == 4
                        and all(_finite_real(x) for x in fac_expected)
                        and _vec4_close(bcf_rgba, fac_expected, tol)):
                    waiver_used = f'allowlist:{faction}:{code}'
                else:
                    failures.append(f'{atlas}.base_color_factor {bcf_rgba} requires == [1.0, 1.0, 1.0, 1.0] (tol {tol})')
        else:
            failures.append(f'{atlas}.base_color_factor {raw_bcf!r} requires == [1.0, 1.0, 1.0, 1.0] (tol {tol})')
    for gltf_key, metric_key in (('metallicFactor', 'metallic_factor'), ('roughnessFactor', 'roughness_factor')):
        if gltf_key not in pbr:
            continue
        raw_val = pbr[gltf_key]
        if not _finite_real(raw_val) or abs(float(raw_val) - 1.0) > tol:
            failures.append(f'{atlas}.{metric_key} {raw_val!r} requires == 1.0 (tol {tol})')
    return failures, waiver_used


def paint(mask, deck, base, orm, normal, normal_scale, pbr=None, *, ashfall_red=False):
    data = {}
    pbr = pbr or {}
    bcf = pbr.get('baseColorFactor', (1.0, 1.0, 1.0, 1.0))
    bcf_ok = isinstance(bcf, (list, tuple)) and len(bcf) >= 3 and all(_finite_real(x) for x in bcf[:4])
    factor = np.array([float(x) for x in bcf[:3]], np.float32) if bcf_ok else np.ones(3, np.float32)
    bcf_rgba = ([float(x) for x in bcf[:4]] if bcf_ok and len(bcf) == 4
                else ([float(x) for x in factor] + [1.0] if bcf_ok else None))
    raw_rf = pbr.get('roughnessFactor', 1.0)
    raw_mf = pbr.get('metallicFactor', 1.0)
    rough_factor = float(raw_rf) if _finite_real(raw_rf) else 1.0
    metal_factor = float(raw_mf) if _finite_real(raw_mf) else 1.0
    peak = base.max(axis=2)
    ao = orm[:, :, 0]
    rough = orm[:, :, 1]
    # Dark baked surfaces (e.g. Eclipse obsidian at RGB [0,0,1]) carry valid ORM coverage;
    # only texels with both albedo <= 1 and unbaked ORM (ao <= 1 and rough <= 1) are empty voids.
    unbaked = (peak <= 1) & (ao <= 1) & (rough <= 1)
    occ_n = int(mask.sum())
    data['base_color_factor'] = [float(x) for x in factor]
    data['base_color_factor_rgba'] = bcf_rgba
    data['metallic_factor'] = float(raw_mf) if _finite_real(raw_mf) else None
    data['roughness_factor'] = float(raw_rf) if _finite_real(raw_rf) else None
    data['empty_texel_pct'] = 100 * int((unbaked & mask).sum()) / max(1, occ_n)
    if occ_n:
        occ = base[mask]
        raw_lum = occ.astype(np.float32) @ LUMA
        eff_lin = SRGB_TO_LIN[occ] * factor
        eff_srgb = occ.astype(np.float32) if np.allclose(factor, 1.0) else _linear_to_srgb_255(eff_lin)
        eff_lum = eff_srgb @ LUMA
        r_occ = np.clip((orm[mask, 1].astype(np.float32) / 255.0) * rough_factor, 0.0, 1.0)
        m_occ = np.clip((orm[mask, 2].astype(np.float32) / 255.0) * metal_factor, 0.0, 1.0)
        r05, r50, r95 = np.percentile(r_occ, [5, 50, 95])
        m05, m50, m95 = np.percentile(m_occ, [5, 50, 95])
        data.update(near_black_pct=100 * int((raw_lum < 39).sum()) / occ_n,
                    raw_luma_median=float(np.median(raw_lum)),
                    effective_near_black_pct=100 * int((eff_lum < 39).sum()) / occ_n,
                    effective_luma_median=float(np.median(eff_lum)),
                    effective_linear_luma_median=float(np.median(eff_lin @ LUMA)),
                    rough_p05=float(r05), rough_median=float(r50), rough_p95=float(r95),
                    metal_p05=float(m05), metal_median=float(m50), metal_p95=float(m95),
                    bright_metal_pct=100.0 * int(((r_occ < .50) & (m_occ > .60)).sum()) / occ_n)
        if ashfall_red:
            data.update(ashfall_red_stats(occ, m_occ))
    else:
        data.update(near_black_pct=0.0, raw_luma_median=None, effective_near_black_pct=0.0,
                    effective_luma_median=None, effective_linear_luma_median=None,
                    rough_p05=None, rough_median=None, rough_p95=None,
                    metal_p05=None, metal_median=None, metal_p95=None, bright_metal_pct=0.0)
        if ashfall_red:
            data.update(ashfall_red_stats(np.empty((0, 3), np.uint8), np.empty((0,), np.float32)))
    data['rough_rms'], data['rough_pairs'] = roughness_rms(rough, mask)
    if deck.any():
        v = normal[deck].astype(np.float32) * (2 / 255) - 1
        tilt = np.degrees(np.arctan2(np.hypot(v[:, 0], v[:, 1]) * normal_scale, v[:, 2]))
        data.update(deck_p95_deg=float(np.percentile(tilt, 95)),
                    deck_rms_deg=float(np.sqrt(np.mean(tilt ** 2))))
    data['deck_texels'] = int(deck.sum())
    prev = grown = mask
    for step in range(1, 17):
        # Same four-neighbour dilation as bake_margin_check, no edge wrap.
        new = grown.copy()
        new[:-1] |= grown[1:]
        new[1:] |= grown[:-1]
        new[:, :-1] |= grown[:, 1:]
        new[:, 1:] |= grown[:, :-1]
        grown = new
        if step in (2, 16):
            ring = grown & ~prev
            prev = grown
            key = 'gutter_1_2' if step == 2 else 'gutter_3_16'
            n = int(ring.sum())
            data[key + '_texels'] = n
            data[f'{key}_albedo_pct'] = 100 * int((unbaked & ring).sum()) / max(1, n)
            for k, a in [('rough', rough), ('ao', ao)]:
                data[f'{key}_{k}_pct'] = 100 * int(((a <= 1) & ring).sum()) / max(1, n)
    return data


def maps(path, g, blob, mat):
    def image(slot):
        if slot.get('texCoord', 0):
            raise ValueError('expected baked TEXCOORD_0')
        source = g['images'][g['textures'][slot['index']]['source']]
        if 'bufferView' in source:
            view = g['bufferViews'][source['bufferView']]
            offset = view.get('byteOffset', 0)
            src = io.BytesIO(blob[offset:offset + view['byteLength']])
        else:
            src = path.parent / unquote(source['uri'])
        with Image.open(src) as im:
            return np.asarray(im.convert('RGB')), im.format

    pbr = mat['pbrMetallicRoughness']
    base, fmt = image(pbr['baseColorTexture'])
    orm, _ = image(pbr['metallicRoughnessTexture'])
    normal, _ = image(mat['normalTexture'])
    if base.shape != orm.shape or base.shape != normal.shape:
        raise ValueError(f"{mat['name']} base, ORM and normal dimensions differ")
    return base, orm, normal, fmt


def geometry(g, blob, code):
    """Collect exterior primitives and all mesh bounds in the fitted scene frame."""
    matrices, _ = world_matrices(g)
    parts = {}
    lo, hi, fit = np.inf, -np.inf, None
    names = {code + '_hull': 'hull', code + '_parts': 'parts', 'hull': 'hull', 'parts': 'parts'}
    standard = any(m.get('name') in names for m in g['materials'])
    for i, node in enumerate(g['nodes']):
        matrix = matrices[i]
        bounds = node.get('extras', {}).get('weapon_fit_bounds')
        if bounds:
            fit = np.dot(abs(matrix[0, :3]), np.subtract(bounds[3:], bounds[:3]))
        if 'mesh' not in node:
            continue
        mesh = g['meshes'][node['mesh']]
        owner = node.get('name', f'node_{i}')
        for p in mesh['primitives']:
            attr = p['attributes']
            v = accessor(g, blob, attr['POSITION'])
            xyz = v @ matrix[:3, :3].T + matrix[:3, 3]
            lo, hi = min(lo, xyz[:, 0].min()), max(hi, xyz[:, 0].max())
            if 'material' not in p:
                continue
            m = g['materials'][p['material']]
            name = m.get('name', str(p['material']))
            if standard and name not in names:
                continue
            if not standard and 'baseColorTexture' not in m.get('pbrMetallicRoughness', {}):
                continue
            atlas = names.get(name, name)
            if p.get('mode', 4) != 4:
                raise ValueError(f'{atlas} requires triangles')
            f = accessor(g, blob, p['indices']).ravel() if 'indices' in p else np.arange(len(v))
            f = f.reshape(-1, 3)
            if np.linalg.det(matrix[:3, :3]) < 0:
                f = f[:, ::-1]  # mirrored node, preserve outward winding
            uv = accessor(g, blob, attr['TEXCOORD_0']).astype(np.float64)
            n = accessor(g, blob, attr['NORMAL']) @ np.linalg.inv(matrix[:3, :3])
            n /= np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-12)
            parts.setdefault(atlas, (m, []))[1].append((owner, xyz[f], uv[f], n[f], strip_faces(g, blob, attr, f)))
    if not parts or (standard and 'hull' not in parts):
        raise ValueError('no textured hull')
    return parts, float(fit or hi - lo)


def score(atlas, pieces, images, scale, groups, normal_scale, pbr=None, *, ashfall_red=False):
    base, orm, normal, fmt = images
    h, w = base.shape[:2]
    owner, pos, uv, normals, strip = zip(*pieces)
    ids = np.repeat(np.arange(len(owner)), [len(t) for t in pos])
    pos, uv, normals, strip = map(np.concatenate, (pos, uv, normals, strip))
    cross = np.cross(pos[:, 1] - pos[:, 0], pos[:, 2] - pos[:, 0])
    length = np.linalg.norm(cross, axis=1)
    live = length > 0
    if not live.any() or not all(np.isfinite(v).all() for v in (pos, uv, normals)):
        raise ValueError(f'{atlas} has invalid UVs or no surface area')
    face = cross[live] / length[live, None]
    area = length[live] * .5 * scale ** 2
    pos, uv, normals, ids = pos[live], uv[live], normals[live], ids[live]
    a, b = uv[:, 1] - uv[:, 0], uv[:, 2] - uv[:, 0]
    uv_area = abs(a[:, 0] * b[:, 1] - a[:, 1] * b[:, 0]) * .5
    collapsed = uv_area <= 1e-12
    pixels = uv_area * w * h
    pixels[collapsed] = 0
    density = np.sqrt(pixels / area)
    p10, median, p90 = weighted(density, area, [.1, .5, .9])
    row = dict(atlas=atlas, width=w, height=h, base_format=fmt, owners=list(dict.fromkeys(owner)),
               drawn_area=float(area.sum()), collapsed_area_pct=100 * float(area[collapsed].sum() / area.sum()),
               c26_p10=float(p10), c26_median=float(median), c26_p90=float(p90),
               texels_per_screen_pixel=float(median / C26))
    row.update(edge_stats(pos, normals, face))
    keep = ~collapsed
    tex = uv[keep] * [w, h]
    strip = strip[live][keep]
    row.update(islands(pos[keep], tex, pixels[keep], strip) if keep.any() else
               dict(islands=0, slivers=0, tiny_islands=0, sliver_area_pct=0))
    up = (face[keep, 1] >= .70710678) & (atlas != 'parts')
    owners = {name: np.isin(ids[keep], [i for i, n in enumerate(owner) if n == name])
              for name in row['owners']} if groups else {}
    mask, deck, stats = coverage(tex, up, owners, groups, (h, w), strip)
    row.update(stats)
    row.update(paint(mask, deck, base, orm, normal, normal_scale, pbr, ashfall_red=ashfall_red))
    return row


def audit(path, entry, material, allow, curve, waivers=None):
    code = path.stem
    glb_sha = _glb_sha256(path)
    waivers = load_material_waivers() if waivers is None else waivers
    g, blob = read_glb(path)
    if not isinstance(g, dict):
        raise ValueError('missing GLB JSON chunk')
    parts, extent = geometry(g, blob, code)
    length = drawn_length(code, entry, curve)
    scale = length / extent if length is not None else 1.
    if not np.isfinite(scale) or scale <= 0:
        raise ValueError('invalid drawn length or mesh extent')
    raw_fac = entry.get('faction')
    faction = gamedata.faction_stem(raw_fac.strip().lower() if isinstance(raw_fac, str) else raw_fac)
    dark_faction = faction in DARK_FACTIONS
    kind = material or MATERIAL.get(faction, 'painted')
    deck_limit = DECK_LIMIT.get(faction, DECK_LIMIT_DEFAULT)
    rows, failures = [], []
    if set(allow) - set(parts):
        raise ValueError(f'unknown overlap atlas for {code}')
    for atlas, (mat, pieces) in parts.items():
        ashfall_hull = faction == 'corsair' and atlas == 'hull'
        pbr = mat.get('pbrMetallicRoughness', {})
        row = score(atlas, pieces, maps(path, g, blob, mat), scale, allow.get(atlas, []),
                    mat['normalTexture'].get('scale', 1.), pbr, ashfall_red=ashfall_hull)
        row['deck_limit_deg'] = deck_limit
        mat_failures, waiver_used = _check_material_factors(
            code, faction, atlas, mat.get('name', ''), pbr, glb_sha, waivers
        )
        if waiver_used is not None:
            row['base_color_factor_waiver'] = waiver_used
        rows.append(row)
        limits = dict(LIMITS, rough_rms=('<=', NOISE[kind]),
                      deck_p95_deg=('<=', deck_limit), deck_rms_deg=('<=', deck_limit))
        if dark_faction:
            limits.pop('near_black_pct', None)
        if atlas == 'hull':
            limits['deck_texels'] = ('>=', 1)
        for key, (op, limit) in limits.items():
            if key not in row:
                continue
            val = row[key]
            compare = COMPARISONS[op]
            if val is None or not compare(val, limit):
                failures.append(f'{atlas}.{key} {val} requires {op} {limit}')
        failures.extend(mat_failures)
        if ashfall_hull:
            red_share = row['ashfall_red_share_pct']
            red_metal = row['ashfall_red_metal_median']
            red_r = row['ashfall_red_r_median']
            red_sat = row['ashfall_red_sat_median']
            if red_share < ASHFALL_RED_SHARE_MIN_PCT:
                failures.append(f'{atlas}.ashfall_red_share_pct {red_share:.2f} requires >= {ASHFALL_RED_SHARE_MIN_PCT}')
            if red_metal is not None and red_metal > ASHFALL_RED_METAL_MAX:
                failures.append(f'{atlas}.ashfall_red_metal_median {red_metal:.4f} requires <= {ASHFALL_RED_METAL_MAX}')
            if (red_r is not None and red_sat is not None
                    and red_r > ASHFALL_RED_CAL_R_MAX and red_sat < ASHFALL_RED_CAL_SAT_MIN):
                failures.append(
                    f'{atlas}.ashfall_red_calibration R={red_r:.1f},sat={red_sat:.3f} '
                    f'requires not (R > {ASHFALL_RED_CAL_R_MAX} and sat < {ASHFALL_RED_CAL_SAT_MIN})'
                )
    area = sum(r['drawn_area'] for r in rows)
    return dict(code=code, glb_sha256=glb_sha, material=kind, deck_limit_deg=deck_limit,
                near_black_report_only=dark_faction, drawn_length=length, scale=float(scale),
                collapsed_area_pct=sum(r['collapsed_area_pct'] * r['drawn_area'] for r in rows) / area,
                atlases=rows, failures=failures)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('ships', nargs='*', help='ship codes, export folders or .glb paths')
    parser.add_argument('--root', type=Path, default=INSTALLED)
    parser.add_argument('--fleet', action='store_true', help='all CODE/CODE.glb under root')
    parser.add_argument('--manifest', type=Path, help='manifest.json or one manifest_entry.json')
    parser.add_argument('--size-curve', type=Path, help='JSON array of [world, drawn] lengths')
    parser.add_argument('--allow-overlap', type=Path, help='JSON code -> atlas -> groups of node names')
    parser.add_argument('--waivers', type=Path, help='JSON material_waivers.json override')
    parser.add_argument('--material', choices=NOISE)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument('--report-only', action='store_true', help='report threshold misses without failing (default)')
    mode.add_argument('--strict', action='store_true')
    args = parser.parse_args(argv)
    if bool(args.ships) == args.fleet:
        parser.error('give ships or --fleet')
    paths = []
    if args.fleet:
        paths = sorted(p for p in args.root.glob('*/*.glb') if p.stem == p.parent.name)
    for name in args.ships:
        p = Path(name)
        if p.is_dir():
            p = p / (p.name + '.glb')
        elif p.suffix.lower() != '.glb':
            p = args.root / name / (name + '.glb')
        paths.append(p)

    def read(path):
        return json.loads(path.read_text(encoding='utf-8-sig'))

    local_manifest = args.root / 'manifest.json'
    fallback = GODOT / 'assets/ships/manifest.json'
    try:
        manifest = read(args.manifest or (local_manifest if local_manifest.exists() else fallback))
        allow = read(args.allow_overlap) if args.allow_overlap else {}
        curve = read(args.size_curve) if args.size_curve else None
        waivers = load_material_waivers(args.waivers)
    except (OSError, ValueError) as exc:
        parser.error(f'input error: {exc}')
    reports, rc = [], 0
    result = dict(c26_px_per_unit=C26, ships=reports)
    if args.fleet:
        # A custom subset directory may borrow sizing data from the repo.
        # Only its own manifest (or one explicitly given) defines its roster.
        roster = args.manifest or local_manifest.exists() or args.root == INSTALLED
        present = {p.stem for p in paths}
        expected = manifest.get('ships', {}) if roster and isinstance(manifest, dict) else {}
        if not isinstance(expected, dict):
            parser.error('input error: manifest ships must be an object')
        missing = sorted(set(expected) - present)
        result['fleet'] = dict(expected=len(expected), present=len(present), missing=missing)
        if missing:
            print('Missing fleet GLBs: ' + ', '.join(missing), file=sys.stderr)
            rc = int(args.strict)
        if not paths and not expected:
            parser.error(f'no ships under {args.root}')
    print('Ship             Atlas                  UV%   c26 p10/median/p90   Lost%    Noise  Base', file=sys.stderr)
    for path in paths:
        code = path.stem
        try:
            entry = manifest['ships'].get(code, {}) if 'ships' in manifest else manifest
            local = path.parent / 'manifest_entry.json'
            if not args.manifest and local.exists():
                entry = read(local)
            report = audit(path, entry, args.material, allow.get(code, {}), curve, waivers)
        except (OSError, ValueError, KeyError, IndexError, TypeError, AttributeError,
                ZeroDivisionError, struct.error, np.linalg.LinAlgError) as exc:
            report = dict(code=code, atlases=[], failures=[f'input error: {exc}'])
            rc = 2
        reports.append(report)
        for r in report['atlases']:
            noise = '-' if r['rough_rms'] is None else f"{r['rough_rms']:.4f}"
            print(f"{code:16} {r['atlas']:20} {r['occupancy_pct']:6.2f}  {r['c26_p10']:6.1f} "
                  f"{r['c26_median']:6.1f} {r['c26_p90']:6.1f}  {r['collapsed_area_pct']:6.2f} "
                  f"{noise:>8}  {r['base_format']}", file=sys.stderr)
            if r.get('rough_median') is not None:
                print(f"  pbr {r['atlas']:16} R={r['rough_p05']:.3f}/{r['rough_median']:.3f}/{r['rough_p95']:.3f}"
                      f"  M={r['metal_p05']:.3f}/{r['metal_median']:.3f}/{r['metal_p95']:.3f}"
                      f"  bright_metal={r['bright_metal_pct']:.1f}%"
                      f"  luma={r['raw_luma_median']:.1f}->{r['effective_luma_median']:.1f}"
                      f" (eff<39={r['effective_near_black_pct']:.1f}%)", file=sys.stderr)
            if 'ashfall_red_share_pct' in r:
                if r['ashfall_red_metal_median'] is not None:
                    print(f"  ashfall_red {r['atlas']:8} share={r['ashfall_red_share_pct']:.1f}%"
                          f"  R={r['ashfall_red_r_median']:.1f}  sat={r['ashfall_red_sat_median']:.3f}"
                          f"  metal={r['ashfall_red_metal_median']:.3f}", file=sys.stderr)
                else:
                    print(f"  ashfall_red {r['atlas']:8} share={r['ashfall_red_share_pct']:.1f}% (no red texels)",
                          file=sys.stderr)
        for reason in report['failures']:
            print(f'  {code} {reason}', file=sys.stderr)
            if args.strict:
                rc = max(rc, 1)
    print(json.dumps(result, indent=2, allow_nan=False))
    return rc


if __name__ == '__main__':
    sys.exit(main())
