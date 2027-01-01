"""CPU-only unit tests, planted-fault controls, real GA1/C13 samples, and cross-Python bundle check (Refs #5325)."""

import argparse
from enum import Enum
import importlib
import importlib.util
import json
import math
from pathlib import Path
import sys
import tempfile
import types
import unittest
from unittest.mock import patch
import warnings
import zipfile

import numpy as np

SHARED = Path(__file__).resolve().parent
KITS = SHARED.parent
ROOT = SHARED.parents[3]
for p in (SHARED, KITS):
    if str(p) not in sys.path:
        sys.path.insert(0, str(p))

import geometry_guards as guards
import pbr_layer0 as pbr
import shard_pack as sp


def _load_without_numpy(mod_name):
    spec = importlib.util.spec_from_file_location(f"_nonp_{mod_name}", SHARED / f"{mod_name}.py")
    mod = importlib.util.module_from_spec(spec)
    with patch.dict(sys.modules, {"numpy": None}):
        spec.loader.exec_module(mod)
    return mod


def _unit_box():
    """Closed outward-wound unit cube [0, 1]^3 (8 verts, 12 tris, signed volume = +1.0)."""
    V = np.array([
        [0, 0, 0], [1, 0, 0], [1, 1, 0], [0, 1, 0],
        [0, 0, 1], [1, 0, 1], [1, 1, 1], [0, 1, 1],
    ], dtype=np.float32)
    F = np.array([
        [0, 2, 1], [0, 3, 2],  # -Z
        [4, 5, 6], [4, 6, 7],  # +Z
        [0, 1, 5], [0, 5, 4],  # -Y
        [2, 3, 7], [2, 7, 6],  # +Y
        [0, 4, 7], [0, 7, 3],  # -X
        [1, 2, 6], [1, 6, 5],  # +X
    ], dtype=np.int32)
    return V, F


def _closed_grid_sphere(nu, nv, *, seed=19, jitter=0.04):
    """Build a closed, manifold, outward-wound triangulated sphere with incompressible high-entropy surface noise."""
    rng = np.random.default_rng(seed)
    verts = [[0.0, 0.0, 1.0]]  # north pole = 0
    for j in range(1, nv):
        phi = math.pi * j / nv
        sp_j, cp_j = math.sin(phi), math.cos(phi)
        for i in range(nu):
            th = 2.0 * math.pi * i / nu
            r = 1.0 + float(rng.uniform(-jitter, jitter))
            verts.append([r * sp_j * math.cos(th), r * sp_j * math.sin(th), r * cp_j])
    south = len(verts)
    verts.append([0.0, 0.0, -1.0])
    V = np.asarray(verts, dtype=np.float32)

    def _vid(j, i):
        return 1 + (j - 1) * nu + (i % nu)

    faces = []
    for i in range(nu):
        faces.append([0, _vid(1, i), _vid(1, i + 1)])
    for j in range(1, nv - 1):
        for i in range(nu):
            a, b = _vid(j, i), _vid(j, i + 1)
            c, d = _vid(j + 1, i), _vid(j + 1, i + 1)
            faces.append([a, c, d])
            faces.append([a, d, b])
    for i in range(nu):
        faces.append([south, _vid(nv - 1, i + 1), _vid(nv - 1, i)])
    F = np.asarray(faces, dtype=np.int32)
    return V, F


class _MockAttrData:
    def __init__(self):
        self.values = None

    def foreach_set(self, _key, flat):
        self.values = np.asarray(flat, dtype=np.float32).copy()


class _MockAttr:
    def __init__(self, kind):
        self.kind = kind
        self.data = _MockAttrData()


class _MockAttributes:
    def __init__(self):
        self.items = {}

    def new(self, name, kind, _domain):
        attr = _MockAttr(kind)
        self.items[name] = attr
        return attr


class _MockMesh:
    def __init__(self):
        self.attributes = _MockAttributes()

    def extract(self, n):
        out = {}
        for name, attr in self.attributes.items.items():
            arr = attr.data.values
            if attr.kind == "FLOAT_COLOR":
                out[name] = arr.reshape(n, 4)
            elif attr.kind == "FLOAT_VECTOR":
                out[name] = arr.reshape(n, 3)
            else:
                out[name] = arr.reshape(n)
        return out


_CACHE_GA1_MOD = None
_CACHE_CHORUS_MODS = None


def _load_ithar_ga1_module():
    """Import real in-repo tools/blender/build_sheets/ships/ithar_GA1.py (zero bpy)."""
    global _CACHE_GA1_MOD
    if _CACHE_GA1_MOD is None:
        ga1_path = ROOT / "tools" / "blender" / "build_sheets" / "ships" / "ithar_GA1.py"
        spec = importlib.util.spec_from_file_location("_live_ithar_GA1", ga1_path)
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        _CACHE_GA1_MOD = mod
    return _CACHE_GA1_MOD


def _load_chorus_production_modules():
    """Import live in-repo chorus_C13.py, chorus.body, chorus.plates, chorus.armour_variants (zero bpy)."""
    global _CACHE_CHORUS_MODS
    if _CACHE_CHORUS_MODS is not None:
        return _CACHE_CHORUS_MODS
    c13_path = ROOT / "tools" / "blender" / "build_sheets" / "ships" / "chorus_C13.py"
    spec = importlib.util.spec_from_file_location("_live_chorus_C13", c13_path)
    c13_mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(c13_mod)

    need_stub = "mathutils" not in sys.modules
    if need_stub:
        mu = types.ModuleType("mathutils")

        class _Vec(tuple):
            def __new__(cls, coords=(0.0, 0.0, 0.0)):
                return super().__new__(cls, (float(coords[0]), float(coords[1]), float(coords[2])))

        mu.Vector = _Vec
        sys.modules["mathutils"] = mu
    try:
        c_body = importlib.import_module("chorus.body")
        c_plates = importlib.import_module("chorus.plates")
        c_av = importlib.import_module("chorus.armour_variants")
    finally:
        if need_stub:
            sys.modules.pop("mathutils", None)
    _CACHE_CHORUS_MODS = (c13_mod, c_body, c_plates, c_av)
    return _CACHE_CHORUS_MODS


def _sec_at(sections, x):
    """Exact loft section interpolation matching tools/blender/build_sheets/kit.py:sec_at."""
    if x >= sections[0][0]:
        return sections[0]
    if x <= sections[-1][0]:
        return sections[-1]
    for a, b in zip(sections, sections[1:]):
        if a[0] >= x >= b[0]:
            t = (a[0] - x) / (a[0] - b[0])
            return [a[i] + (b[i] - a[i]) * t for i in range(len(a))]
    return sections[-1]


def _run_live_ga1_paint(verts, zone_names, *, keep_out):
    """Execute live ithar_GA1.paint() directly on a lightweight mock mesh and return its emitted point fields."""
    ga1_mod = _load_ithar_ga1_module()
    me = _MockMesh()
    ga1_mod.paint(me, np.asarray(verts, dtype=np.float64), set(zone_names), keep_out=bool(keep_out))
    return me.extract(len(verts))


def _load_real_ga1_sample(max_faces=400):
    """Load real I16 GA1 weave, gallery, and needle geometry directly via live ithar_GA1.payload()."""
    ga1_mod = _load_ithar_ga1_module()
    ga1_zones = ga1_mod.ZONES
    hull_obs = {ob["name"]: ob for ob in ga1_mod.payload(ga1_mod.HYBRID_FILES[0])}
    fit_obs = {ob["name"]: ob for ob in ga1_mod.payload(ga1_mod.HYBRID_FILES[1])}

    def _extract_obj(ob, n_cap):
        v_all = ob["v"].astype(np.float32)
        f_all = ob["f"].astype(np.int64)
        z_all = ob["z"].astype(np.int64)
        # Pick a deterministic slice containing both gw_pearl (0) and gw_mosaic (2) when present.
        sel_faces = []
        for zid in (0, 2, 1, 4):
            hits = np.flatnonzero(z_all == zid)
            if len(hits):
                sel_faces.append(hits[: max(1, n_cap // 2)])
        if sel_faces:
            f_idx = np.unique(np.concatenate(sel_faces))[:n_cap]
        else:
            f_idx = np.arange(min(len(f_all), n_cap), dtype=np.int64)
        f_sub = f_all[f_idx]
        z_sub = z_all[f_idx]
        used_v = np.unique(f_sub)
        v_sub = v_all[used_v]
        f_local = np.searchsorted(used_v, f_sub).astype(np.int32)
        v_zone = np.empty(len(v_sub), dtype=np.uint8)
        v_zone[f_local.ravel()] = np.repeat(z_sub, 3)
        z_names = [ga1_zones[int(k)] if int(k) < len(ga1_zones) else "gw_pearl" for k in v_zone]
        return v_sub, f_local, z_sub, z_names

    weave = _extract_obj(hull_obs["weave"], max_faces)
    gallery = _extract_obj(fit_obs["gallery"], min(max_faces, 240))
    needle = _extract_obj(fit_obs["needle"], min(max_faces, 200))
    return {"weave": weave, "gallery": gallery, "needle": needle}


def _build_real_b20_c13_scute_sample():
    """Build real B20 chorus_C13 carapace geometry and 10 scute fields directly from live chorus_C13 + chorus kit code."""
    c13_mod, c_body, c_plates, c_av = _load_chorus_production_modules()
    hull_secs = sorted(c13_mod.HULL, key=lambda r: -r[0])
    p_top, p_bot = c13_mod.PEXP
    aft = min(row[0] for row in hull_secs)
    bow = max(row[0] for row in hull_secs)
    s_scale = (bow - aft) / c_av.C11_BODY

    # Live chorus_C13.py:290-294 swell field over real C13 SACS & plates.WRAP.
    calm = [
        (1.6, 1.45, 0.55), (-0.15, 1.8, 0.6), (-1.55, 1.75, 0.5),
        (3.55, -0.15, 0.5), (3.55, math.pi + 0.15, 0.5),
        (-2.45, 0.35, 0.45), (-2.45, math.pi - 0.35, 0.45),
    ]
    calm += [
        (x, th if sd > 0 else math.pi - th, rr * 1.6)
        for sd in (1, -1)
        for (x, th, rr) in c13_mod.SACS[sd]
    ]
    wob_fn = c_body.field(
        1291, 4.3, -2.8, swell=26, folds=30, wrinkles=150, sweeps=44,
        depth=0.19, keep=calm, shell=(3.75, -2.35, c_plates.WRAP),
    )

    # Sample deterministic real C13 stations spanning [bow, aft] and circumferential angles.
    station_idx = list(range(0, len(hull_secs), 4))
    if station_idx[-1] != len(hull_secs) - 1:
        station_idx.append(len(hull_secs) - 1)
    n_ang = 20
    angles = [math.tau * j / n_ang for j in range(n_ang)]

    raw_pts = []
    for si in station_idx:
        sec = hull_secs[si]
        x = float(sec[0])
        mid_z = 0.5 * (sec[3] + sec[4])
        hz = max(1e-6, 0.5 * (sec[4] - sec[3]))
        for th in angles:
            ca, sa = math.cos(th), math.sin(th)
            hw = max(1e-6, sec[1] if ca >= 0.0 else sec[2])
            pe = p_top if sa >= 0.0 else p_bot
            # Super-ellipse section matching tools/blender/build_sheets/kit.py loft() + chorus.body.field().
            scale = 1.0 + 0.12 * wob_fn(x, th)
            ry = math.copysign(abs(ca) ** (2.0 / pe), ca) * hw * scale
            rz = math.copysign(abs(sa) ** (2.0 / pe), sa) * hz * scale
            raw_pts.append((x, ry, mid_z + rz))

    n_st = len(station_idx)
    faces = []
    for i in range(n_st - 1):
        for j in range(n_ang):
            jn = (j + 1) % n_ang
            a = i * n_ang + j
            b = i * n_ang + jn
            c = (i + 1) * n_ang + jn
            d = (i + 1) * n_ang + j
            faces.append([a, b, c])
            faces.append([a, c, d])
    V_base = np.asarray(raw_pts, dtype=np.float64)
    F = np.asarray(faces, dtype=np.int32)

    # Real production C1+A3b evaluator calling armour_variants.fleet_scutes + bio_surface_features directly.
    def eval_c13_production(pts, *, return_displaced=False, pack_u8=False):
        arr = np.asarray(pts, dtype=np.float64).reshape(-1, 3)
        aft_p = float(arr[:, 0].min())
        bow_p = float(arr[:, 0].max())
        span_p = max(1e-6, bow_p - aft_p)
        m = len(arr)
        out_v = arr.copy() if return_displaced else None
        progress = np.empty(m, dtype=np.float32)
        ridge_a = np.empty(m, dtype=np.float32)
        tone_a = np.empty(m, dtype=np.float32)
        plate_a = np.empty(m, dtype=np.float32)
        seam_a = np.empty(m, dtype=np.float32)
        damp_a = np.empty(m, dtype=np.float32)
        pore_a = np.empty(m, dtype=np.float32)
        bio_a = np.empty(m, dtype=np.float32)
        sac_skin_a = np.zeros(m, dtype=np.float32)
        sac_mouth_a = np.zeros(m, dtype=np.float32)

        for idx_v, (x, y, z) in enumerate(arr):
            # Map x relative to the mesh's own [aft_p, bow_p] span into C13's real HULL sections.
            x_sec = aft + (x - aft_p) / span_p * (bow - aft)
            sec = _sec_at(hull_secs, x_sec)
            mid = 0.5 * (sec[3] + sec[4])
            hw = max(1e-6, sec[1] if y >= 0.0 else sec[2])
            hz = max(1e-6, 0.5 * (sec[4] - sec[3]))
            th = math.atan2((z - mid) / hz, y / hw)
            u_norm = -5.45 + 13.35 * (x - aft_p) / span_p
            local_r = 0.5 * (hw + hz)
            depth, ridge, damp, f_tuck = c_av.fleet_scutes(x, th, aft_p, bow_p, local_r)
            extra_d, plate, seam, pore, bio, plate_tone, extra_ridge = c_av.bio_surface_features(
                u_norm, th, local_r, ridge, damp, craft=False,
            )
            ridge = max(ridge, extra_ridge)
            if return_displaced:
                total_d = depth + extra_d
                out_v[idx_v, 0] += f_tuck * s_scale
                out_v[idx_v, 1] += -total_d * 0.64 * math.cos(th)
                out_v[idx_v, 2] += -total_d * math.sin(th)
            progress[idx_v] = 0.76
            ridge_a[idx_v] = min(1.0, max(0.0, ridge))
            tone_a[idx_v] = min(1.0, max(0.0, plate_tone))
            plate_a[idx_v] = min(1.0, max(0.0, plate))
            seam_a[idx_v] = min(1.0, max(0.0, seam))
            damp_a[idx_v] = min(1.0, max(0.0, damp))
            pore_a[idx_v] = min(1.0, max(0.0, pore))
            bio_a[idx_v] = min(1.0, max(0.0, bio))

        masks = {
            "scute_progress": progress,
            "scute_ridge": ridge_a,
            "scute_tone": tone_a,
            "scute_plate": plate_a,
            "scute_seam": seam_a,
            "scute_damp": damp_a,
            "scute_pore": pore_a,
            "scute_bio": bio_a,
            "scute_sac_skin": sac_skin_a,
            "scute_sac_mouth": sac_mouth_a,
        }
        if pack_u8:
            masks = {
                k: np.round(np.clip(a.astype(np.float64), 0.0, 1.0) * 255.0).astype(np.uint8)
                for k, a in masks.items()
            }
        return (out_v.astype(np.float32), masks) if return_displaced else masks

    V_sculpted, masks_f32 = eval_c13_production(V_base, return_displaced=True, pack_u8=False)

    # Assign osteoderm plate IDs from live chorus.plates.carapace_plate_intervals(aft, bow, mode="fleet").
    intervals = c_plates.carapace_plate_intervals(aft, bow, mode="fleet")
    ids = np.full(len(V_base), -1, dtype=np.int32)
    for pid, (x0, x1) in enumerate(intervals):
        in_iv = (V_base[:, 0] >= x0) & (V_base[:, 0] <= x1)
        ids[in_iv] = pid
    return V_base.astype(np.float32), V_sculpted, F, ids, masks_f32, eval_c13_production, intervals


def _build_real_c13_armour_scutes():
    """Generate real curved individual osteoderm scutes via live chorus.plates._armour_scute on chorus_C13.HULL."""
    c13_mod, _, c_plates, _ = _load_chorus_production_modules()
    hull_secs = sorted(c13_mod.HULL, key=lambda r: -r[0])
    p_top, p_bot = c13_mod.PEXP

    def c13_section(x, angle, out=0.0):
        sec = _sec_at(hull_secs, x)
        mid = 0.5 * (sec[3] + sec[4])
        ca, sa = math.cos(angle), math.sin(angle)
        hw = max(1e-6, sec[1] if ca >= 0.0 else sec[2])
        hz = max(1e-6, 0.5 * (sec[4] - sec[3]))
        pe = p_top if sa >= 0.0 else p_bot
        ry = math.copysign(abs(ca) ** (2.0 / pe), ca) * (hw + out)
        rz = math.copysign(abs(sa) ** (2.0 / pe), sa) * (hz + out)
        return (x, ry, mid + rz), (0.0, ca, sa)

    verts_all, u_all, v_all, ids_all = [], [], [], []
    for pid, root_x in enumerate((2.6, 1.4, 0.2, -1.0)):
        vv, _ff, growth, _ridge = c_plates._armour_scute(
            c13_section, root_x, 0.95, (0.25, 1.15), 0.075, 1, nu=6, nv=8,
        )
        n_v = len(vv)
        verts_all.append(np.asarray(vv, dtype=np.float32))
        u_all.append(np.asarray(growth, dtype=np.float32))
        # Across-scute coordinate spans [-1, +1] across each nv+1 row of _armour_scute.
        row_v = np.tile(np.linspace(-1.0, 1.0, 9, dtype=np.float32), n_v // 9)
        v_all.append(row_v)
        ids_all.append(np.full(n_v, pid, dtype=np.int32))
    return (
        np.vstack(verts_all),
        np.concatenate(u_all),
        np.concatenate(v_all),
        np.concatenate(ids_all),
    )


def _legacy_b20_c13_masks(V, mat="carapace", name="chorus_C13_hull"):
    """Planted Wave 4B B20 candidate chorus_C13.py:47 fault formula (cos(x*4.08), damp=0.36, seam<=0.28)."""
    x, y, z = V.T.astype(np.float64)
    band = 0.5 + 0.5 * np.cos(x * 4.08 + 0.66 * z + 0.59 * np.abs(y))
    plate = np.full(len(V), float(mat in ("carapace", "bone")), dtype=np.float32)
    seam = ((1.0 - 0.72 * plate) * (band ** 4)).astype(np.float32)
    pore = (np.clip((band - 0.78) / 0.22, 0.0, 1.0) ** 3 * (1.0 - plate)).astype(np.float32)
    return {
        "scute_tone": (0.27 + 0.38 * plate + 0.09 * band).astype(np.float32),
        "scute_progress": np.clip((x + 4.688) / 9.5, 0.0, 1.0).astype(np.float32),
        "scute_ridge": (plate * band).astype(np.float32),
        "scute_damp": (0.36 + 0.15 * (1.0 - plate)).astype(np.float32),
        "scute_sac_skin": np.full(len(V), float("bile_valve" in name), dtype=np.float32),
        "scute_sac_mouth": np.zeros(len(V), dtype=np.float32),
        "scute_plate": plate,
        "scute_seam": seam,
        "scute_pore": pore,
        "scute_bio": (0.40 * (pore ** 3)).astype(np.float32),
    }


def _make_cross_python_bundle_meshes():
    """Create a real GA1 + live B20 C13 + mirrored mixed-slot seam bundle for Python 3.12 <-> Blender 3.11 parity."""
    ga1 = _load_real_ga1_sample(max_faces=180)
    wv, wf, wz_f, wz_names = ga1["weave"]
    live_ga1 = _run_live_ga1_paint(wv, wz_names, keep_out=False)
    ribbon_u = np.clip(live_ga1["gw_along"], 0.0, 1.0).astype(np.float32)
    ribbon_v = np.linspace(-1.0, 1.0, len(wv), dtype=np.float32)
    # Actual ithar_GA1.py:217 mixed-weave mask: gw_lattice == 1 across the entire non-gallery weave object.
    graded_all = np.ones(len(wv), dtype=np.bool_)
    gw_fields = pbr.build_glasswright_fields(
        wv, ribbon_u=ribbon_u, ribbon_v=ribbon_v, zones=wz_names,
        tint_rgba=live_ga1["gw_tint"], leaf_glow=live_ga1["gw_glow"],
        graded_glass_mask=graded_all, blown=1.0, knot=0.0,
    )
    gw_attrs = {k: sp.field_spec(v, "POINT", v.dtype) for k, v in gw_fields.items()}
    used_z, mat_idx = np.unique(wz_f, return_inverse=True)
    ga1_slots = [f"slot_{int(k)}" for k in used_z]
    ga1_mesh = {
        "name": "i16_ga1_weave",
        "shard": "z_ga1_glazing",
        "part_id": "i16_weave_root",
        "parent_id": None,
        "transform": np.eye(4, dtype=np.float32),
        "material_slots": ga1_slots,
        "material_index": mat_idx.astype(np.int32),
        "smooth": np.ones(len(wf), dtype=np.bool_),
        "sharp_edges": np.array([[0, 1], [1, 2]], dtype=np.int32),
        "V": wv,
        "F": wf,
        "UV": sp.field_spec(np.column_stack([ribbon_u, 0.5 * (ribbon_v + 1.0)]).astype(np.float32), "POINT", "float32"),
        "attrs": gw_attrs,
    }

    _cv_base, cv_sculpted, cf, _cids, _c_f32, eval_c13, _ivs = _build_real_b20_c13_scute_sample()
    c_masks = eval_c13(_cv_base, pack_u8=True)
    c_attrs = {k: sp.field_spec(v, "POINT", "uint8") for k, v in c_masks.items()}
    c13_mesh = {
        "name": "b20_c13_scutes",
        "shard": "a_c13_carapace",
        "part_id": "b20_scute_shell",
        "parent_id": "i16_weave_root",
        "transform": np.eye(4, dtype=np.float32),
        "material_slots": ["carapace", "seam"],
        "material_index": (np.arange(len(cf), dtype=np.int32) % 2),
        "smooth": np.ones(len(cf), dtype=np.bool_),
        "V": cv_sculpted,
        "F": cf,
        "attrs": c_attrs,
    }

    # Mirrored mixed-slot seam with CORNER UV, CORNER split normals, and CORNER micro_id.
    mv = np.array([[0.0, 0.5, 0.0], [1.0, 0.5, 0.0], [0.5, 1.5, 0.8], [0.5, 1.2, -0.6]], dtype=np.float32)
    mf = np.array([[0, 1, 2], [1, 0, 3]], dtype=np.int32)
    muv = np.array([[0.0, 0.0], [0.5, 0.0], [0.25, 0.5], [0.5, 0.5], [1.0, 0.5], [0.75, 1.0]], dtype=np.float32)
    mn = np.array([
        [0.0, -0.6, 0.8], [0.1, -0.6, 0.7937], [0.0, -0.6, 0.8],
        [0.0, -0.5, -0.866], [-0.1, -0.5, -0.8602], [0.0, -0.5, -0.866],
    ], dtype=np.float32)
    mn /= np.linalg.norm(mn, axis=1, keepdims=True)
    port_seam = {
        "name": "seam_port",
        "shard": "m_seam",
        "part_id": "seam_port_id",
        "parent_id": None,
        "transform": np.eye(4, dtype=np.float32),
        "material_slots": ["gw_pearl", "gw_mosaic"],
        "material_index": np.array([0, 1], dtype=np.int32),
        "smooth": np.array([True, False], dtype=np.bool_),
        "sharp_edges": np.array([[0, 1]], dtype=np.int32),
        "V": mv,
        "F": mf,
        "UV": sp.field_spec(muv, "CORNER", "float32"),
        "N": sp.field_spec(mn, "CORNER", "float32"),
        "attrs": {"micro_id": sp.field_spec(np.array([10, 20, 30, 40, 50, 60], dtype=np.uint8), "CORNER", "uint8")},
    }
    stbd_seam = sp.mirror_mesh(port_seam, axis=1, new_name="seam_stbd", new_part_id="seam_stbd_id")
    return [ga1_mesh, c13_mesh, port_seam, stbd_seam]


class TestNumpyOptionalImports(unittest.TestCase):
    def test_clean_import_when_numpy_blocked(self):
        for name in ("shard_pack", "geometry_guards", "pbr_layer0"):
            mod = _load_without_numpy(name)
            self.assertIsNone(mod.np, f"{name} must bind np=None when numpy is blocked")
            with self.assertRaises(RuntimeError):
                mod._need_np()


class TestShardPack(unittest.TestCase):
    def _sample_meshes(self):
        v0 = np.array([[0, 0, 0], [1, 0, 0], [0, 1, 0], [0, 0, 1]], dtype=np.float32)
        f0 = np.array([[0, 1, 2], [0, 1, 3]], dtype=np.int32)
        uv0 = sp.field_spec(np.array([[0, 0], [1, 0], [0, 1], [1, 1]], dtype=np.float32), "POINT", "float32")
        n0 = sp.field_spec(np.array([[0, 0, 1], [0, 1, 0], [1, 0, 0], [0, 0, -1]], dtype=np.float32), "POINT", "float32")
        attrs0 = {
            "scute_damp": sp.field_spec(np.array([30, 120, 210, 240], dtype=np.uint8), "POINT", "uint8"),
            "gw_across": sp.field_spec(np.array([-1.0, -0.33, 0.33, 1.0], dtype=np.float16), "POINT", "float16"),
            "face_tag": sp.field_spec(np.array([1, 2], dtype=np.int32), "FACE", "int32"),
            "micro_id": sp.field_spec(np.array([1, 2, 3, 4, 5, 6], dtype=np.uint8), "CORNER", "uint8"),
        }
        tf = np.eye(4, dtype=np.float32)
        tf[0, 3] = 2.5
        return [
            {
                "name": "z_bow_shell", "shard": "z_hull_fore",
                "part_id": "part_bow", "parent_id": None, "transform": tf,
                "material_slots": ["carapace", "seam"], "material_index": np.array([0, 1], dtype=np.int32),
                "sharp_edges": np.array([[0, 1], [2, 0]], dtype=np.int32),
                "smooth": np.array([True, False], dtype=np.bool_),
                "V": v0, "F": f0, "UV": uv0, "N": n0, "attrs": attrs0, "meta": {"zone": "carapace"},
            },
            {
                "name": "a_turret", "shard": "a_weapons",
                "part_id": "part_turret", "parent_id": "part_bow",
                "material_slots": ["metal"], "material_index": np.array([0, 0], dtype=np.int32),
                "V": v0 + 2.0, "F": f0, "N": n0,
            },
        ]

    def test_deterministic_roundtrip_input_order_and_metadata(self):
        meshes = self._sample_meshes()
        with tempfile.TemporaryDirectory() as d1, tempfile.TemporaryDirectory() as d2:
            c1, c2 = sp.write_shards(d1, meshes), sp.write_shards(d2, meshes)
            self.assertEqual(c1, c2)
            self.assertEqual(c1["mesh_order"], ["z_bow_shell", "a_turret"])
            self.assertEqual([s["group"] for s in c1["shards"]], ["z_hull_fore", "a_weapons"])
            self.assertEqual(c1["changed_bytes"], c1["total_bytes"])
            # Rewrite identical payload into d1: changed_bytes must drop to 0.
            c1_again = sp.write_shards(d1, meshes)
            self.assertEqual(c1_again["changed_bytes"], 0)
            self.assertTrue(sp.verify_contract(d1, c1)["ok"])

            loaded = sp.load_shards(d1, c1)
            # Exact input order restored (never sorted alphabetically).
            self.assertEqual([m["name"] for m in loaded], ["z_bow_shell", "a_turret"])
            m0 = loaded[0]
            self.assertEqual(m0["part_id"], "part_bow")
            self.assertIsNone(m0["parent_id"])
            self.assertEqual(loaded[1]["parent_id"], "part_bow")
            self.assertEqual(m0["material_slots"], ["carapace", "seam"])
            np.testing.assert_array_equal(m0["material_index"], np.array([0, 1], dtype=np.int32))
            np.testing.assert_array_equal(m0["smooth"], np.array([True, False], dtype=np.bool_))
            np.testing.assert_array_equal(m0["sharp_edges"], np.array([[0, 1], [0, 2]], dtype=np.int32))
            np.testing.assert_allclose(m0["transform"], meshes[0]["transform"], atol=1e-6)
            self.assertEqual(m0["F"].dtype, np.uint16)
            np.testing.assert_allclose(m0["V"], meshes[0]["V"], atol=1e-6)
            np.testing.assert_allclose(m0["UV"]["data"], meshes[0]["UV"]["data"], atol=1e-6)
            self.assertEqual((m0["UV"]["domain"], m0["UV"]["dtype"]), ("POINT", "float32"))
            np.testing.assert_allclose(m0["N"]["data"], meshes[0]["N"]["data"], atol=1e-3)
            self.assertEqual(m0["N"]["domain"], "POINT")
            np.testing.assert_array_equal(m0["attrs"]["micro_id"]["data"], meshes[0]["attrs"]["micro_id"]["data"])
            self.assertEqual(m0["attrs"]["micro_id"]["domain"], "CORNER")

    def test_reject_nan_inf_non_integer_faces_and_bad_field_declarations(self):
        v = np.array([[0, 0, 0], [1, 0, 0], [0, 1, 0]], dtype=np.float32)
        f = np.array([[0, 1, 2]], dtype=np.int32)
        base = {"name": "ok", "shard": "hull", "V": v, "F": f}
        with tempfile.TemporaryDirectory() as d:
            # NaN / Inf in V, UV, N, transform, and attrs
            for bad_val in (np.nan, np.inf, -np.inf):
                v_bad = v.copy()
                v_bad[1, 0] = bad_val
                with self.assertRaises(ValueError):
                    sp.write_shards(d, [dict(base, V=v_bad)])
                uv_bad = np.array([[0, 0], [bad_val, 0], [0, 1]], dtype=np.float32)
                with self.assertRaises(ValueError):
                    sp.write_shards(d, [dict(base, UV=sp.field_spec(uv_bad, "POINT", "float32"))])
                n_bad = np.array([[0, 0, 1], [0, bad_val, 0], [0, 0, 1]], dtype=np.float32)
                with self.assertRaises(ValueError):
                    sp.write_shards(d, [dict(base, N=sp.field_spec(n_bad, "POINT", "float32"))])
                a_bad = np.array([0.0, bad_val, 1.0], dtype=np.float32)
                with self.assertRaises(ValueError):
                    sp.write_shards(d, [dict(base, attrs={"x": sp.field_spec(a_bad, "POINT", "float32")})])

            # Float64 -> float32 overflow (1e39) in transform, V, and mirror_mesh MUST raise ValueError with ZERO RuntimeWarning.
            with warnings.catch_warnings():
                warnings.simplefilter("error", RuntimeWarning)
                tf_over = np.eye(4, dtype=np.float64)
                tf_over[0, 3] = 1e39
                with self.assertRaises(ValueError):
                    sp.write_shards(d, [dict(base, transform=tf_over)])
                v_over = v.astype(np.float64)
                v_over[1, 0] = 1e39
                with self.assertRaises(ValueError):
                    sp.write_shards(d, [dict(base, V=v_over)])
                m_over = np.eye(4, dtype=np.float64)
                m_over[0, 0] = 1e39
                with self.assertRaises(ValueError):
                    sp.mirror_mesh(base, matrix=m_over)

            # Non-integer face indices before casting (0.9, 1.9, 2.2 must fail) + negative + out-of-range + bool
            for bad_f in (
                np.array([[0.9, 1.9, 2.2]], dtype=np.float64),
                np.array([[0.5, 1.0, 2.0]], dtype=np.float32),
                np.array([[-1, 0, 1]], dtype=np.int32),
                np.array([[0, 1, 3]], dtype=np.int32),
                np.array([[True, False, True]], dtype=np.bool_),
            ):
                with self.assertRaises(ValueError):
                    sp.write_shards(d, [dict(base, F=bad_f)])

            # Undeclared bare arrays and count mismatches (7 normals on 3 verts, 99 values on 3 verts)
            with self.assertRaises(ValueError):
                sp.write_shards(d, [dict(base, UV=np.zeros((3, 2), dtype=np.float32))])
            with self.assertRaises(ValueError):
                sp.write_shards(d, [dict(base, N=np.ones((7, 3), dtype=np.float32))])
            with self.assertRaises(ValueError):
                sp.write_shards(d, [dict(base, N=sp.field_spec(np.ones((7, 3), dtype=np.float32), "POINT", "float32"))])
            with self.assertRaises(ValueError):
                sp.write_shards(d, [dict(base, attrs={"bad": sp.field_spec(np.zeros(99, dtype=np.float32), "POINT", "float32")})])
            with self.assertRaises(ValueError):
                sp.write_shards(d, [dict(base, attrs={"bad": np.zeros(3, dtype=np.float32)})])

            # Zero-length normal must NEVER silently turn into +Z
            n_zero = np.array([[0, 0, 1], [0, 0, 0], [0, 1, 0]], dtype=np.float32)
            with self.assertRaises(ValueError):
                sp.quantize_normals(n_zero)
            with self.assertRaises(ValueError):
                sp.write_shards(d, [dict(base, N=sp.field_spec(n_zero, "POINT", "float32"))])
            with self.assertRaises(ValueError):
                sp.dequantize_normals(np.array([[0, 0, 0]], dtype=np.int16))

            # Duplicate mesh names and duplicate part_ids rejected
            with self.assertRaises(ValueError):
                sp.write_shards(d, [base, dict(base, shard="other")])
            with self.assertRaises(ValueError):
                sp.write_shards(d, [dict(base, name="m1", part_id="dup"), dict(base, name="m2", part_id="dup")])

            # Refuse float16 for UV and any bake coordinate (including UVmap, UVlayer, UVchannel, UVcoord, UVW, st,
            # bake_coordinates, bakeCoordinates, Blender default UVMap, uvs, lightmap_uvs, bake_u/v)
            with self.assertRaises(ValueError):
                sp.write_shards(d, [dict(base, UV=sp.field_spec(np.zeros((3, 2), dtype=np.float16), "POINT", "float16"))])
            for uv_attr in (
                "UVMap", "UVMap.001", "UVmap", "uvmap", "UVlayer", "UVchannel",
                "UVcoord", "UVcoords", "UVW", "st", "ST0", "uv", "uvs", "UVs",
                "UV0", "UV1", "uv_0", "uvset", "mainUVmap",
                "lightmap_uvs", "lightmap", "bake_u", "bake_v", "bake_uv",
                "bake_coord", "bake_coordinates", "bakeCoordinates",
                "texcoord0", "tex_coord", "TEXCOORD_0", "atlas_uv", "mainUV",
            ):
                with self.assertRaises(ValueError, msg=f"float16 UV/bake attr {uv_attr!r} must be rejected"):
                    sp.write_shards(d, [dict(base, attrs={uv_attr: sp.field_spec(np.zeros((3, 2), dtype=np.float16), "POINT", "float16")})])
            # Bake position/xyz/vector names, joined unsplit bake*/uv* names, and generic multi-component bake_* attributes
            # MUST refuse float16 on BOTH write AND load (including CORNER domain).
            for bake3_attr in (
                "bake_xyz", "bakePosition", "bake_positions", "bake_pos",
                "bake_point", "bake_points", "bake_origin", "bake_data",
                "bakepos", "bakexyz", "bakeatlas", "bakedata",
            ):
                with self.assertRaises(ValueError, msg=f"float16 multi-component bake attr {bake3_attr!r} must be rejected"):
                    sp.write_shards(d, [dict(base, attrs={bake3_attr: sp.field_spec(np.zeros((3, 3), dtype=np.float16), "POINT", "float16")})])
            for joined_uv_attr in (
                "bakeuvmap", "bakeduvmap", "bakeuv", "bakepos", "bakexyz", "bakeatlas",
                "bakeduv", "bakedpos", "bakedxyz", "bakedatlas", "hulluvmap", "hulltexcoord",
            ):
                with self.assertRaises(ValueError, msg=f"float16 joined attr {joined_uv_attr!r} (CORNER 2D) must be rejected"):
                    sp.write_shards(d, [dict(base, attrs={joined_uv_attr: sp.field_spec(np.ones((3, 2), dtype=np.float16), "CORNER", "float16")})])
                with self.assertRaises(ValueError, msg=f"float16 joined attr {joined_uv_attr!r} (POINT 1D) must be rejected"):
                    sp.write_shards(d, [dict(base, attrs={joined_uv_attr: sp.field_spec(np.ones(3, dtype=np.float16), "POINT", "float16")})])
                # Planted fault on load: tamper a valid float32 shard to store float16 for joined bake/uv attr -> load_shard MUST reject.
                with tempfile.TemporaryDirectory() as d_tamp:
                    c_ok = sp.write_shards(
                        d_tamp,
                        [dict(base, attrs={joined_uv_attr: sp.field_spec(np.ones((3, 2), dtype=np.float32), "CORNER", "float32")})],
                    )
                    npz_p = Path(d_tamp) / c_ok["shards"][0]["file"]
                    tamp_buf = sp.io.BytesIO()
                    with zipfile.ZipFile(npz_p, "r") as zin, zipfile.ZipFile(tamp_buf, "w", compression=zipfile.ZIP_DEFLATED) as zout:
                        for info in zin.infolist():
                            raw = zin.read(info.filename)
                            if info.filename == f"m0000__attr__{joined_uv_attr}.npy":
                                arr_b = sp.io.BytesIO()
                                np.lib.format.write_array(arr_b, np.ones((3, 2), dtype=np.float16), allow_pickle=False)
                                raw = arr_b.getvalue()
                            zout.writestr(info, raw)
                    npz_p.write_bytes(tamp_buf.getvalue())
                    with self.assertRaises(ValueError, msg=f"load_shard must reject float16 {joined_uv_attr!r}"):
                        sp.load_shard(npz_p)
            # Same names declared as float32 MUST succeed.
            f32_uv_attrs = {
                k: sp.field_spec(np.zeros((3, 2), dtype=np.float32), "POINT", "float32")
                for k in (
                    "UVMap", "UVmap", "UVlayer", "UVchannel", "UVcoord", "UVW", "st",
                    "bake_coordinates", "bakeCoordinates", "uvs", "lightmap_uvs", "bake_u", "uv", "UV0",
                    "bakeuvmap", "bakeduvmap", "bakeuv", "bakepos", "bakexyz", "bakeatlas",
                )
            }
            f32_uv_attrs.update({
                k: sp.field_spec(np.zeros((3, 3), dtype=np.float32), "POINT", "float32")
                for k in ("bake_xyz", "bakePosition", "bake_positions")
            })
            with tempfile.TemporaryDirectory() as d_f32:
                c_uv32 = sp.write_shards(d_f32, [dict(base, attrs=f32_uv_attrs)])
                self.assertTrue(sp.verify_contract(d_f32, c_uv32)["ok"])
            # Non-UV attributes (including words containing 'uv' substring like maneuver_weight/louvre_mask and 1D bake_ao/bakeao/mask/weight/roughness)
            # and an explicitly opted-out non-coord multi-component bake attr (bake_coord=False) MUST still be allowed as float16.
            non_uv_f16 = {
                k: sp.field_spec(np.zeros(3, dtype=np.float16), "POINT", "float16")
                for k in (
                    "gw_across", "maneuver_weight", "louvre_mask",
                    "bake_ao", "bakeao", "bake_mask", "bake_weight", "bake_roughness",
                    "roughness", "ao", "cavity",
                )
            }
            non_uv_f16["bake_tint_rgb"] = sp.field_spec(
                np.zeros((3, 3), dtype=np.float16), "POINT", "float16", bake_coord=False,
            )
            with tempfile.TemporaryDirectory() as d_nonuv:
                c_nonuv = sp.write_shards(d_nonuv, [dict(base, attrs=non_uv_f16)])
                self.assertTrue(sp.verify_contract(d_nonuv, c_nonuv)["ok"])
                loaded_nonuv = sp.load_shards(d_nonuv, c_nonuv)[0]
                self.assertIs(loaded_nonuv["attrs"]["bake_tint_rgb"].get("bake_coord"), False)
                mir_nonuv = sp.mirror_mesh(loaded_nonuv, axis=1, new_name="ok_nonuv_mir")
                self.assertIs(mir_nonuv["attrs"]["bake_tint_rgb"].get("bake_coord"), False)
            with self.assertRaises(ValueError):
                sp.write_shards(d, [dict(base, attrs={"custom_c": sp.field_spec(np.zeros((3, 2), dtype=np.float16), "POINT", "float16", bake_coord=True)})])

            # Explicit bake_coord=True and is_uv=True flags MUST survive BOTH mirror_mesh AND write_shards -> load_shards / load_shard,
            # rejecting subsequent float16 compaction in every path.
            custom_vals = np.array([[0.5002, 0.25], [0.75, 0.5002], [0.125, 0.875]], dtype=np.float32)
            for flag_kw in ({"bake_coord": True}, {"is_uv": True}):
                m_flagged = dict(
                    base,
                    attrs={"custom_c": sp.field_spec(custom_vals, "CORNER", "float32", **flag_kw)},
                )
                # (a) mirror_mesh preserves flag -> compacting to float16 is rejected by write_shards.
                mir_f = sp.mirror_mesh(m_flagged, axis=1, new_name="ok_mir")
                flag_key = next(iter(flag_kw.keys()))
                self.assertTrue(mir_f["attrs"]["custom_c"].get(flag_key))
                mir_compact = dict(mir_f, attrs={
                    "custom_c": dict(
                        mir_f["attrs"]["custom_c"],
                        data=mir_f["attrs"]["custom_c"]["data"].astype(np.float16),
                        dtype="float16",
                    )
                })
                with self.assertRaises(ValueError):
                    sp.write_shards(d, [mir_compact])

                # (b) write_shards -> load_shards & load_shard preserve flag -> compacting to float16 is rejected.
                with tempfile.TemporaryDirectory() as d_rt, tempfile.TemporaryDirectory() as d_rt2:
                    c_rt = sp.write_shards(d_rt, [m_flagged])
                    self.assertTrue(sp.verify_contract(d_rt, c_rt)["ok"])
                    loaded_rt = sp.load_shards(d_rt, c_rt)
                    self.assertTrue(loaded_rt[0]["attrs"]["custom_c"].get(flag_key))
                    loaded_single = sp.load_shard(Path(d_rt) / c_rt["shards"][0]["file"])
                    self.assertTrue(loaded_single[0]["attrs"]["custom_c"].get(flag_key))
                    rt_compact = dict(loaded_rt[0], attrs={
                        "custom_c": dict(
                            loaded_rt[0]["attrs"]["custom_c"],
                            data=loaded_rt[0]["attrs"]["custom_c"]["data"].astype(np.float16),
                            dtype="float16",
                        )
                    })
                    with self.assertRaises(ValueError):
                        sp.write_shards(d_rt2, [rt_compact])

            # Out-of-range material_index and missing material_index with multiple slots
            with self.assertRaises(ValueError):
                sp.write_shards(d, [dict(base, material_slots=["a", "b"])])
            with self.assertRaises(ValueError):
                sp.write_shards(d, [dict(base, material_slots=["a", "b"], material_index=np.array([2], dtype=np.int32))])

    def test_filename_collision_guard_hull_vs_hull_00(self):
        rng = np.random.default_rng(11)
        m_hull_a = {"name": "hull_a", "shard": "hull", "V": rng.random((450, 3), dtype=np.float32), "F": np.array([[0, 1, 2]], dtype=np.int32)}
        m_hull_b = {"name": "hull_b", "shard": "hull", "V": rng.random((450, 3), dtype=np.float32), "F": np.array([[0, 1, 2]], dtype=np.int32)}
        m_hull_00 = {"name": "hull_00_part", "shard": "hull_00", "V": rng.random((200, 3), dtype=np.float32), "F": np.array([[0, 1, 2]], dtype=np.int32)}
        with tempfile.TemporaryDirectory() as d:
            c = sp.write_shards(d, [m_hull_a, m_hull_b, m_hull_00], target_bytes=7000, max_bytes=20000)
            fnames = [s["file"] for s in c["shards"]]
            self.assertEqual(len(fnames), len(set(fnames)))
            self.assertGreaterEqual(len([s for s in c["shards"] if s["group"] == "hull"]), 2)
            self.assertTrue(sp.verify_contract(d, c)["ok"])
            loaded = sp.load_shards(d, c)
            self.assertEqual([m["name"] for m in loaded], ["hull_a", "hull_b", "hull_00_part"])
            np.testing.assert_array_equal(loaded[0]["V"], m_hull_a["V"])
            np.testing.assert_array_equal(loaded[2]["V"], m_hull_00["V"])

    def test_vertex_index_65535_65536_65537_boundary(self):
        self.assertEqual(sp.UINT16_MAX_VERTS, 65_536)
        with tempfile.TemporaryDirectory() as d:
            for n_verts, expected_dtype in ((65535, np.uint16), (65536, np.uint16), (65537, np.int32)):
                v = np.zeros((n_verts, 3), dtype=np.float32)
                v[-1] = [1.0, 2.0, 3.0]
                f = np.array([[0, 1, n_verts - 1]], dtype=np.int32)
                rec = sp.write_shard(Path(d) / f"v_{n_verts}.npz", [{"name": f"m{n_verts}", "shard": "hull", "V": v, "F": f}])
                self.assertLessEqual(rec["bytes"], sp.MAX_BYTES)
                loaded = sp.load_shard(Path(d) / f"v_{n_verts}.npz")
                self.assertEqual(loaded[0]["F"].dtype, expected_dtype, f"Wrong index dtype for {n_verts} verts")
                self.assertEqual(int(loaded[0]["F"][0, 2]), n_verts - 1)
                np.testing.assert_array_equal(loaded[0]["V"][-1], np.array([1.0, 2.0, 3.0], dtype=np.float32))
            # Also verify exact 65,536-vertex mesh (max index 65,535) round-trips cleanly as uint16 through write_shards.
            v65536 = np.zeros((65536, 3), dtype=np.float32)
            v65536[-1] = [4.0, 5.0, 6.0]
            f65536 = np.array([[0, 1, 65535]], dtype=np.int32)
            with tempfile.TemporaryDirectory() as d2:
                c65536 = sp.write_shards(d2, [{"name": "exact_u16", "shard": "hull", "V": v65536, "F": f65536}])
                self.assertTrue(sp.verify_contract(d2, c65536)["ok"])
                loaded_u16 = sp.load_shards(d2, c65536)[0]
                self.assertEqual(loaded_u16["F"].dtype, np.uint16)
                self.assertEqual(int(loaded_u16["F"][0, 2]), 65535)
                np.testing.assert_array_equal(loaded_u16["V"][-1], np.array([4.0, 5.0, 6.0], dtype=np.float32))

    def test_oversized_incompressible_solid_split_and_reassembly_before_topology_check(self):
        # Closed manifold sphere with high-entropy float32 noise + POINT/FACE/CORNER attrs + sharp edges.
        V, F = _closed_grid_sphere(48, 36, seed=77, jitter=0.04)
        self.assertTrue(guards.check_closed_solid(V, F)["ok"])
        rng = np.random.default_rng(77)
        uv_corner = rng.random((3 * len(F), 2), dtype=np.float32)
        n_point = V / np.maximum(np.linalg.norm(V, axis=1, keepdims=True), 1e-6)
        face_tags = (np.arange(len(F), dtype=np.int32) % 3)
        smooth = (np.arange(len(F)) % 2 == 0).astype(np.bool_)
        sharp = np.array([[0, 1], [1, 2], [2, 3], [10, 11]], dtype=np.int32)
        solid = {
            "name": "incompressible_hull",
            "shard": "hull_main",
            "part_id": "incomp_0",
            "material_slots": ["plate_a", "plate_b", "plate_c"],
            "material_index": face_tags,
            "smooth": smooth,
            "sharp_edges": sharp,
            "V": V,
            "F": F,
            "UV": sp.field_spec(uv_corner, "CORNER", "float32"),
            "N": sp.field_spec(n_point.astype(np.float32), "POINT", "float32"),
            "attrs": {
                "p_noise": sp.field_spec(rng.random(len(V), dtype=np.float32), "POINT", "float32"),
                "c_id": sp.field_spec(rng.integers(0, 255, size=3 * len(F), dtype=np.uint8), "CORNER", "uint8"),
            },
        }
        with tempfile.TemporaryDirectory() as d:
            # Force splitting this single solid across >= 3 shards under tight target/max caps.
            c = sp.write_shards(d, [solid], target_bytes=45_000, max_bytes=65_000)
            self.assertGreaterEqual(len(c["shards"]), 3)
            for s in c["shards"]:
                self.assertLessEqual(s["bytes"], 65_000)
            self.assertTrue(sp.verify_contract(d, c, max_bytes=65_000)["ok"])
            loaded = sp.load_shards(d, c, max_bytes=65_000)
            self.assertEqual(len(loaded), 1)
            out = loaded[0]
            self.assertEqual(out["name"], "incompressible_hull")
            np.testing.assert_array_equal(out["V"], V)
            np.testing.assert_array_equal(out["F"].astype(np.int32), F)
            np.testing.assert_array_equal(out["UV"]["data"], uv_corner)
            np.testing.assert_array_equal(out["material_index"], face_tags)
            np.testing.assert_array_equal(out["smooth"], smooth)
            np.testing.assert_array_equal(out["sharp_edges"], sharp)
            np.testing.assert_array_equal(out["attrs"]["p_noise"]["data"], solid["attrs"]["p_noise"]["data"])
            np.testing.assert_array_equal(out["attrs"]["c_id"]["data"], solid["attrs"]["c_id"]["data"])
            # Reassembled solid MUST pass closed-solid check cleanly.
            closed = guards.check_closed_solid(out["V"], out["F"])
            self.assertTrue(closed["ok"], closed)

        # Local sharp_edges invariant on individually loaded split pieces:
        # (1) Large 3,000+ sharp-edge mesh, AND (2) small explicit [[0,1],[2,3],[4,5]] + cross-piece edge case.
        all_mesh_edges = np.unique(
            np.sort(np.vstack([F[:, [0, 1]], F[:, [1, 2]], F[:, [2, 0]]]), axis=1), axis=0,
        ).astype(np.int32)
        self.assertGreaterEqual(len(all_mesh_edges), 3200)
        large_sharp = all_mesh_edges[:3200].copy()
        small_sharp = np.array([[0, 1], [2, 3], [4, 5], [0, len(V) - 1]], dtype=np.int32)

        def _edge_coord_key(v_arr, u_idx, v_idx):
            p0 = tuple(float(x) for x in v_arr[u_idx])
            p1 = tuple(float(x) for x in v_arr[v_idx])
            return (p0, p1) if p0 <= p1 else (p1, p0)

        for label, sharp_in in (("large_3200_edges", large_sharp), ("small_explicit_edges", small_sharp)):
            solid_se = dict(solid, name=f"split_{label}", sharp_edges=sharp_in)
            src_coord_set = {_edge_coord_key(V, int(u), int(w)) for u, w in sharp_in}
            with tempfile.TemporaryDirectory() as d_se:
                c_se = sp.write_shards(d_se, [solid_se], target_bytes=45_000, max_bytes=65_000)
                self.assertGreaterEqual(len(c_se["shards"]), 3, f"{label} should split into >=3 shards")
                piece_coord_union = set()
                for s_rec in c_se["shards"]:
                    piece = sp.load_shard(Path(d_se) / s_rec["file"])[0]
                    p_se = piece["sharp_edges"]
                    n_pv = len(piece["V"])
                    if len(p_se):
                        self.assertGreaterEqual(int(p_se.min()), 0, f"{label}: negative local sharp_edge index")
                        self.assertLess(int(p_se.max()), n_pv, f"{label}: local sharp_edge index >= len(piece['V'])")
                        self.assertTrue(np.all(p_se[:, 0] < p_se[:, 1]), f"{label}: non-canonical local sharp_edge")
                        for u_l, v_l in p_se:
                            key = _edge_coord_key(piece["V"], int(u_l), int(v_l))
                            self.assertIn(key, src_coord_set, f"{label}: piece sharp_edge 3D coords not in source")
                            piece_coord_union.add(key)
                    # mirror_mesh MUST succeed cleanly on every individually loaded split piece!
                    mir_p = sp.mirror_mesh(piece, axis=1, new_name=f"{piece['name']}_mir")
                    np.testing.assert_array_equal(mir_p["sharp_edges"], p_se)
                self.assertEqual(piece_coord_union, src_coord_set, f"{label}: split pieces missed source sharp_edges")
                # load_shards MUST reassemble the exact full set of canonical global sharp_edges!
                reassembled = sp.load_shards(d_se, c_se, max_bytes=65_000)[0]
                expected_canon = np.unique(np.sort(sharp_in, axis=1), axis=0)
                np.testing.assert_array_equal(reassembled["sharp_edges"], expected_canon)

        # Planted fault: tampering a split shard with out-of-range global sharp_edges MUST be rejected by load_shard.
        with tempfile.TemporaryDirectory() as d_bad_se:
            solid_small = dict(solid, name="split_tamper_se", sharp_edges=small_sharp)
            c_bad = sp.write_shards(d_bad_se, [solid_small], target_bytes=45_000, max_bytes=65_000)
            target_npz = Path(d_bad_se) / c_bad["shards"][0]["file"]
            tampered_buf = sp.io.BytesIO()
            with zipfile.ZipFile(target_npz, "r") as zin, zipfile.ZipFile(tampered_buf, "w", compression=zipfile.ZIP_DEFLATED) as zout:
                for info in zin.infolist():
                    raw = zin.read(info.filename)
                    if info.filename == "m0000__sharp_edges.npy":
                        arr_buf = sp.io.BytesIO()
                        np.lib.format.write_array(
                            arr_buf, np.array([[0, len(V) + 5]], dtype=np.int32), allow_pickle=False,
                        )
                        raw = arr_buf.getvalue()
                    zout.writestr(info, raw)
            target_npz.write_bytes(tampered_buf.getvalue())
            with self.assertRaises(ValueError):
                sp.load_shard(target_npz)

        # Also verify splitting a 65,537-vertex mesh into local uint16 pieces and reassembling to int32.
        n_v = 65537
        v_big = np.zeros((n_v, 3), dtype=np.float32)
        v_big[:, 0] = np.arange(n_v, dtype=np.float32) * 1e-4
        f_big = np.array([[0, 1, 2], [32768, 32769, 32770], [65534, 65535, 65536]], dtype=np.int32)
        with tempfile.TemporaryDirectory() as d:
            c_big = sp.write_shards(d, [{"name": "wide_idx", "shard": "hull", "V": v_big, "F": f_big}], target_bytes=120_000, max_bytes=200_000)
            self.assertGreaterEqual(len(c_big["shards"]), 2)
            # Each individual shard piece references <= 65536 local vertices (uint16), while reassembled solid uses int32!
            for rec in c_big["shards"]:
                raw_piece = sp.load_shard(Path(d) / rec["file"])[0]
                self.assertEqual(raw_piece["F"].dtype, np.uint16)
            re_big = sp.load_shards(d, c_big, max_bytes=200_000)[0]
            self.assertEqual(re_big["F"].dtype, np.int32)
            self.assertEqual(int(re_big["F"][2, 2]), 65536)
            np.testing.assert_array_equal(re_big["V"], v_big)

    def test_stale_missing_tampered_reordered_and_zlib_independent_arrays_hash(self):
        rng = np.random.default_rng(13)
        meshes_3 = [
            {"name": f"m{i}", "shard": "hull", "V": rng.random((420, 3), dtype=np.float32), "F": np.array([[0, 1, 2]], dtype=np.int32)}
            for i in range(3)
        ]
        with tempfile.TemporaryDirectory() as d:
            c3 = sp.write_shards(d, meshes_3, target_bytes=6500, max_bytes=20000)
            self.assertGreaterEqual(len(c3["shards"]), 3)

            # Reordering contract["shards"] must fail verify_contract.
            c_reordered = json.loads(json.dumps(c3))
            c_reordered["shards"] = list(reversed(c_reordered["shards"]))
            with self.assertRaises(ValueError):
                sp.verify_contract(d, c_reordered)

            # Shorter run with stale_policy="error" fails on leftover shards.
            with self.assertRaises(ValueError):
                sp.write_shards(d, meshes_3[:1], target_bytes=6500, max_bytes=20000, stale_policy="error")

            # Shorter run with stale_policy="clean" removes leftover shards.
            c1 = sp.write_shards(d, meshes_3[:1], target_bytes=6500, max_bytes=20000, stale_policy="clean")
            self.assertEqual(len(list(Path(d).glob("*.npz"))), 1)
            self.assertTrue(sp.verify_contract(d, c1)["ok"])

            # Dropping a stray stale shard file into out_dir causes verify_contract to reject it.
            stray = Path(d) / "g099_p000_stale.npz"
            stray.write_bytes((Path(d) / c1["shards"][0]["file"]).read_bytes())
            with self.assertRaises(ValueError):
                sp.verify_contract(d, c1, reject_stale=True)
            stray.unlink()

            # Re-packing the shard with ZIP_STORED (simulating zlib stream differences) changes file SHA-256
            # while keeping canonical decoded arrays_sha256 bit-for-bit identical.
            fpath = Path(d) / c1["shards"][0]["file"]
            orig_bytes = fpath.read_bytes()
            rezip_buf = sp.io.BytesIO()
            with zipfile.ZipFile(sp.io.BytesIO(orig_bytes), "r") as zin, zipfile.ZipFile(rezip_buf, "w", compression=zipfile.ZIP_STORED) as zout:
                for info in zin.infolist():
                    new_info = zipfile.ZipInfo(filename=info.filename, date_time=info.date_time)
                    new_info.compress_type = zipfile.ZIP_STORED
                    zout.writestr(new_info, zin.read(info.filename))
            fpath.write_bytes(rezip_buf.getvalue())
            self.assertNotEqual(sp.sha256_bytes(fpath.read_bytes()), c1["shards"][0]["sha256"])
            with self.assertRaises(ValueError):
                sp.verify_contract(d, c1, check_file_hash=True)
            res_semantic = sp.verify_contract(d, c1, check_file_hash=False)
            self.assertTrue(res_semantic["ok"])
            self.assertEqual(res_semantic["arrays_sha256"], c1["arrays_sha256"])

            # Missing shard fails with FileNotFoundError.
            fpath.unlink()
            with self.assertRaises(FileNotFoundError):
                sp.verify_contract(d, c1)

    def test_shared_directory_preserves_unrelated_npz_and_other_hulls_while_cleaning_owned_stale(self):
        rng = np.random.default_rng(42)
        tri_mesh = {
            "name": "single_tri", "shard": "hull",
            "V": np.array([[0, 0, 0], [1, 0, 0], [0, 1, 0]], dtype=np.float32),
            "F": np.array([[0, 1, 2]], dtype=np.int32),
        }
        other_mesh = {
            "name": "other_ship_hull", "shard": "hull",
            "V": rng.random((120, 3), dtype=np.float32),
            "F": np.array([[0, 1, 2]], dtype=np.int32),
        }
        meshes_3 = [
            {"name": f"m{i}", "shard": "hull", "V": rng.random((420, 3), dtype=np.float32), "F": np.array([[0, 1, 2]], dtype=np.int32)}
            for i in range(3)
        ]
        with tempfile.TemporaryDirectory() as d:
            root = Path(d)
            # Pre-populate shared directory with unrelated reference_arrays.npz, unrelated manifest.json, and a second hull.
            ref_path = root / "reference_arrays.npz"
            np.savez(ref_path, ref=np.arange(16, dtype=np.float32))
            ref_bytes = ref_path.read_bytes()

            unrelated_manifest = root / "manifest.json"
            unrelated_manifest.write_text('{"unrelated": true}\n', encoding="utf-8")
            unrelated_manifest_bytes = unrelated_manifest.read_bytes()

            c_other = sp.write_shards(d, [other_mesh], prefix="other_hull_")
            other_files = {
                s["file"]: (root / s["file"]).read_bytes() for s in c_other["shards"]
            }
            other_files[c_other["manifest_file"]] = (root / c_other["manifest_file"]).read_bytes()

            # 1) Writing one triangle with DEFAULT settings (prefix="", stale_policy="clean") MUST NOT delete
            #    reference_arrays.npz, manifest.json, or other_hull_* shards!
            c_tri = sp.write_shards(d, [tri_mesh])
            self.assertEqual(ref_path.read_bytes(), ref_bytes)
            self.assertEqual(unrelated_manifest.read_bytes(), unrelated_manifest_bytes)
            for fname, orig in other_files.items():
                self.assertEqual((root / fname).read_bytes(), orig)
            self.assertTrue(sp.verify_contract(d, c_tri, reject_stale=True)["ok"])
            self.assertTrue(sp.verify_contract(d, c_other, reject_stale=True)["ok"])

            # 2) Write a 3-shard run for default hull (prefix=""), then shrink to 1 shard:
            #    stale_policy="error" rejects ONLY this hull's 2 owned stale shards;
            #    stale_policy="clean" deletes ONLY those 2 owned stale shards, preserving everything else.
            c3 = sp.write_shards(d, meshes_3, target_bytes=6500, max_bytes=20000)
            self.assertGreaterEqual(len(c3["shards"]), 3)
            self.assertEqual(ref_path.read_bytes(), ref_bytes)
            self.assertEqual(unrelated_manifest.read_bytes(), unrelated_manifest_bytes)

            with self.assertRaises(ValueError) as ctx:
                sp.write_shards(d, meshes_3[:1], target_bytes=6500, max_bytes=20000, stale_policy="error")
            self.assertNotIn("reference_arrays.npz", str(ctx.exception))
            self.assertNotIn("other_hull_", str(ctx.exception))
            for s in c3["shards"]:
                self.assertTrue((root / s["file"]).is_file())

            c1 = sp.write_shards(d, meshes_3[:1], target_bytes=6500, max_bytes=20000, stale_policy="clean")
            self.assertEqual(len(c1["shards"]), 1)
            for old_s in c3["shards"][1:]:
                self.assertFalse((root / old_s["file"]).exists(), f"Owned stale shard {old_s['file']} was not cleaned")
            # Unrelated files and second hull MUST survive 100% byte-identical.
            self.assertEqual(ref_path.read_bytes(), ref_bytes)
            self.assertEqual(unrelated_manifest.read_bytes(), unrelated_manifest_bytes)
            for fname, orig in other_files.items():
                self.assertEqual((root / fname).read_bytes(), orig)
            self.assertTrue(sp.verify_contract(d, c1, reject_stale=True)["ok"])
            self.assertTrue(sp.verify_contract(d, c_other, reject_stale=True)["ok"])

    def test_case_only_shard_rename_windows_safe_and_stale_policies(self):
        v = np.array([[0.0, 0.0, 0.0], [1.0, 0.0, 0.0], [0.0, 1.0, 0.0]], dtype=np.float32)
        f = np.array([[0, 1, 2]], dtype=np.int32)
        tri_lower = {"name": "tri_hull", "shard": "hull", "V": v, "F": f}
        tri_upper = {"name": "tri_hull", "shard": "Hull", "V": v, "F": f}
        with tempfile.TemporaryDirectory() as d:
            root = Path(d)
            c_lower = sp.write_shards(d, [tri_lower])
            self.assertEqual(c_lower["shards"][0]["file"], "g000_p000_hull.npz")
            self.assertIn("g000_p000_hull.npz", {p.name for p in root.iterdir()})
            self.assertTrue(sp.verify_contract(d, c_lower, reject_stale=True)["ok"])

            # stale_policy="error" rejects a case-only rename before touching disk, keeping c_lower intact.
            with self.assertRaises(ValueError):
                sp.write_shards(d, [tri_upper], stale_policy="error")
            self.assertIn("g000_p000_hull.npz", {p.name for p in root.iterdir()})
            self.assertTrue(sp.verify_contract(d, c_lower, reject_stale=True)["ok"])

            # Default stale_policy="clean" rewrites shard="hull" -> shard="Hull" safely on Windows and POSIX:
            # exact new casing exists on disk, verify_contract(reject_stale=True) passes, and geometry is bit-exact.
            c_upper = sp.write_shards(d, [tri_upper])
            self.assertEqual(c_upper["shards"][0]["file"], "g000_p000_Hull.npz")
            disk_names = {p.name for p in root.iterdir()}
            self.assertIn("g000_p000_Hull.npz", disk_names)
            self.assertNotIn("g000_p000_hull.npz", disk_names)
            self.assertTrue((root / "g000_p000_Hull.npz").is_file())
            self.assertTrue(sp.verify_contract(d, c_upper, reject_stale=True)["ok"])
            loaded = sp.load_shards(d, c_upper)
            self.assertEqual(len(loaded), 1)
            self.assertEqual(loaded[0]["shard"], "Hull")
            np.testing.assert_array_equal(loaded[0]["V"], v)
            np.testing.assert_array_equal(loaded[0]["F"].astype(np.int32), f)

            # Rewriting identical casing passes even under stale_policy="error" with 0 changed bytes.
            c_repeat = sp.write_shards(d, [tri_upper], stale_policy="error")
            self.assertEqual(c_repeat["changed_bytes"], 0)
            self.assertTrue(sp.verify_contract(d, c_repeat, reject_stale=True)["ok"])

            # Case-only duplicate shard filenames inside a tampered contract must fail verification.
            c_dup = json.loads(json.dumps(c_upper))
            dup_rec = dict(c_dup["shards"][0], file="g000_p000_hull.npz")
            c_dup["shards"].append(dup_rec)
            c_dup["shard_order"].append(dup_rec["file"])
            with self.assertRaises(ValueError):
                sp.verify_contract(d, c_dup)

        # Combined case-only rename vs truly removed shard under stale_policy="error" and "clean".
        rng = np.random.default_rng(91)
        m0 = {"name": "part0", "shard": "hull", "V": rng.random((420, 3), dtype=np.float32), "F": f}
        m1 = {"name": "part1", "shard": "hull", "V": rng.random((420, 3), dtype=np.float32), "F": f}
        m0_upper = dict(m0, shard="Hull")
        with tempfile.TemporaryDirectory() as d:
            root = Path(d)
            c_two = sp.write_shards(d, [m0, m1], target_bytes=6500, max_bytes=20000)
            self.assertEqual(len(c_two["shards"]), 2)
            # Truly removed shard under stale_policy="error" fails without deleting anything.
            with self.assertRaises(ValueError):
                sp.write_shards(d, [m0], target_bytes=6500, max_bytes=20000, stale_policy="error")
            self.assertTrue(sp.verify_contract(d, c_two, reject_stale=True)["ok"])
            # Case-only rename + truly removed shard under stale_policy="error" fails without touching disk.
            with self.assertRaises(ValueError):
                sp.write_shards(d, [m0_upper], target_bytes=6500, max_bytes=20000, stale_policy="error")
            self.assertTrue(sp.verify_contract(d, c_two, reject_stale=True)["ok"])
            # Under stale_policy="clean", p000 is renamed to Hull and p001 is removed cleanly.
            c_one_upper = sp.write_shards(d, [m0_upper], target_bytes=6500, max_bytes=20000, stale_policy="clean")
            self.assertEqual([s["file"] for s in c_one_upper["shards"]], ["g000_p000_Hull.npz"])
            disk_npz = sorted(p.name for p in root.glob("*.npz"))
            self.assertEqual(disk_npz, ["g000_p000_Hull.npz"])
            self.assertTrue(sp.verify_contract(d, c_one_upper, reject_stale=True)["ok"])
            reloaded = sp.load_shards(d, c_one_upper)
            self.assertEqual(len(reloaded), 1)
            np.testing.assert_array_equal(reloaded[0]["V"], m0["V"])

    def test_mirror_mesh_mixed_slot_seam_corner_permutation_and_inverse_transpose_normals(self):
        # Asymmetric 2-face mixed-slot seam with non-uniform reflection matrix.
        V = np.array([[0.0, 0.5, 0.0], [1.0, 0.5, 0.0], [0.5, 1.5, 0.8], [0.5, 1.2, -0.6]], dtype=np.float32)
        F = np.array([[0, 1, 2], [1, 0, 3]], dtype=np.int32)
        # True outward face normals duplicated to CORNER domain so we can compare against geometric normal after mirror.
        f_nrms = []
        for tri in F:
            n = np.cross(V[tri[1]] - V[tri[0]], V[tri[2]] - V[tri[0]]).astype(np.float64)
            n /= np.linalg.norm(n)
            f_nrms.extend([n, n, n])
        N_corner = np.asarray(f_nrms, dtype=np.float32)
        UV_corner = np.array([[0.0, 0.0], [1.0, 0.0], [0.5, 1.0], [0.2, 0.1], [0.8, 0.1], [0.5, 0.9]], dtype=np.float32)
        micro_corner = np.array([11, 22, 33, 44, 55, 66], dtype=np.uint8)
        mesh = {
            "name": "seam_p", "shard": "seams",
            "material_slots": ["gw_pearl", "gw_mosaic"],
            "material_index": np.array([0, 1], dtype=np.int32),
            "smooth": np.array([True, False], dtype=np.bool_),
            "sharp_edges": np.array([[0, 1]], dtype=np.int32),
            "V": V, "F": F,
            "UV": sp.field_spec(UV_corner, "CORNER", "float32"),
            "N": sp.field_spec(N_corner, "CORNER", "float32"),
            "attrs": {"micro_id": sp.field_spec(micro_corner, "CORNER", "uint8")},
        }
        M = np.diag([1.5, -1.0, 0.75, 1.0])
        M[:3, 3] = [0.25, 0.0, -0.1]
        mir = sp.mirror_mesh(mesh, matrix=M, new_name="seam_s")
        # Winding flipped: (0, 2, 1) on every triangle.
        np.testing.assert_array_equal(mir["F"], F[:, [0, 2, 1]])
        # Identical (c0, c2, c1) corner permutation on UV and micro_id.
        np.testing.assert_array_equal(mir["UV"]["data"], UV_corner[[0, 2, 1, 3, 5, 4]])
        np.testing.assert_array_equal(mir["attrs"]["micro_id"]["data"], micro_corner[[0, 2, 1, 3, 5, 4]])
        # Inverse-transpose normals match transformed geometric outward face normals (dot > 0.9999).
        for fi, tri in enumerate(mir["F"]):
            gn = np.cross(mir["V"][tri[1]] - mir["V"][tri[0]], mir["V"][tri[2]] - mir["V"][tri[0]]).astype(np.float64)
            gn /= np.linalg.norm(gn)
            for c in range(3):
                got_n = mir["N"]["data"][3 * fi + c].astype(np.float64)
                self.assertAlmostEqual(float(np.linalg.norm(got_n)), 1.0, places=5)
                self.assertGreater(float(np.dot(got_n, gn)), 0.9999)
        self.assertEqual(mir["material_slots"], ["gw_pearl", "gw_mosaic"])
        np.testing.assert_array_equal(mir["material_index"], np.array([0, 1], dtype=np.int32))
        with tempfile.TemporaryDirectory() as d:
            c = sp.write_shards(d, [mesh, mir])
            loaded = sp.load_shards(d, c)
            self.assertEqual([m["name"] for m in loaded], ["seam_p", "seam_s"])
            np.testing.assert_array_equal(loaded[1]["UV"]["data"], mir["UV"]["data"])
            np.testing.assert_array_equal(loaded[1]["attrs"]["micro_id"]["data"], mir["attrs"]["micro_id"]["data"])

    def test_hull_budget_enforcement_and_override(self):
        rng = np.random.default_rng(5)
        m = {"name": "heavy_part", "shard": "hull", "V": rng.random((800, 3), dtype=np.float32), "F": np.array([[0, 1, 2]], dtype=np.int32)}
        self.assertEqual(sp.HULL_BUDGET_STANDARD, 8_000_000)
        self.assertEqual(sp.HULL_BUDGET_BOSS, 12_000_000)
        with tempfile.TemporaryDirectory() as d:
            # Report-only hull budget: exceeding hull_budget_bytes NEVER raises, records telemetry cleanly.
            c_over = sp.write_shards(d, [m], hull_budget_bytes=5000)
            self.assertGreater(c_over["total_bytes"], 5000)
            self.assertTrue(c_over["budget_exceeded"])
            self.assertIsInstance(c_over["budget_warning"], str)
            self.assertIn("5000", c_over["budget_warning"])
            self.assertNotIn("budget_override_reason", c_over)
            self.assertTrue(sp.verify_contract(d, c_over)["ok"])
            manifest_on_disk = json.loads((Path(d) / c_over["manifest_file"]).read_text(encoding="utf-8"))
            self.assertTrue(manifest_on_disk["budget_exceeded"])
            self.assertEqual(manifest_on_disk["budget_warning"], c_over["budget_warning"])

            # Blank override reason also succeeds without storing an empty string.
            c_blank = sp.write_shards(d, [m], hull_budget_bytes=5000, budget_override_reason="   ")
            self.assertTrue(c_blank["budget_exceeded"])
            self.assertNotIn("budget_override_reason", c_blank)
            self.assertEqual(c_blank["changed_bytes"], 0)

            # Non-empty override reason is preserved in both returned contract and on-disk manifest.
            c = sp.write_shards(d, [m], hull_budget_bytes=5000, budget_override_reason="Cam 26/60/170 verified proof")
            self.assertEqual(c["budget_override_reason"], "Cam 26/60/170 verified proof")
            self.assertTrue(c["budget_exceeded"])
            self.assertIsInstance(c["budget_warning"], str)
            self.assertGreater(c["total_bytes"], 5000)
            manifest_reason = json.loads((Path(d) / c["manifest_file"]).read_text(encoding="utf-8"))
            self.assertEqual(manifest_reason["budget_override_reason"], "Cam 26/60/170 verified proof")

            # Under budget: budget_exceeded is False and budget_warning is None.
            c_ok = sp.write_shards(d, [m], hull_budget_bytes=10_000_000)
            self.assertFalse(c_ok["budget_exceeded"])
            self.assertIsNone(c_ok["budget_warning"])

    def test_meta_canonical_validation_and_roundtrip(self):
        v = np.array([[0.0, 0.0, 0.0], [1.0, 0.0, 0.0], [0.0, 1.0, 0.0]], dtype=np.float32)
        f = np.array([[0, 1, 2]], dtype=np.int32)

        def _mesh(meta):
            return {"name": "meta_tri", "shard": "hull", "V": v, "F": f, "meta": meta}

        # Non-string dict keys at top level and nested depths MUST be rejected (prevents int vs str sort mismatch).
        bad_key_metas = [
            {"slot_map": {2: "hull", 10: "glass"}},
            {1: "x"},
            {True: "flag"},
            {1.5: "flt"},
            {(1, 2): "tup"},
            {None: "none_key"},
            {"nested": [{"deep": {2: "a", "2": "b"}}]},
        ]
        for bad_meta in bad_key_metas:
            with tempfile.TemporaryDirectory() as d:
                with self.assertRaises(ValueError, msg=f"Should reject non-str key meta={bad_meta!r}"):
                    sp.write_shards(d, [_mesh(bad_meta)])
                with self.assertRaises(ValueError, msg=f"write_shard should reject meta={bad_meta!r}"):
                    sp.write_shard(Path(d) / "bad.npz", [_mesh(bad_meta)])
                with self.assertRaises(ValueError, msg=f"canonical_arrays_sha256 should reject meta={bad_meta!r}"):
                    sp.canonical_arrays_sha256([_mesh(bad_meta)])

        # NaN and +/-Inf at top level and nested inside dicts/lists/tuples MUST be rejected (Python & NumPy floats).
        for bad_num in (float("nan"), float("inf"), float("-inf"), np.float32(np.nan), np.float32(np.inf), np.float64(-np.inf)):
            for bad_meta in (
                {"val": bad_num},
                {"nested": {"inner": [1, bad_num, 3]}},
                {"tuple_val": (0.5, bad_num)},
            ):
                with tempfile.TemporaryDirectory() as d:
                    with self.assertRaises(ValueError, msg=f"Should reject non-finite meta={bad_meta!r}"):
                        sp.write_shards(d, [_mesh(bad_meta)])

        # Non-dict meta, unserializable objects, and circular references MUST be rejected.
        class _CustomObj:
            pass

        cyclic_dict = {}
        cyclic_dict["self"] = cyclic_dict
        cyclic_list = []
        cyclic_list.append(cyclic_list)
        for bad_meta in (
            ["not", "a", "dict"],
            123,
            {"obj": _CustomObj()},
            {"raw": b"bytes"},
            {"s": {1, 2, 3}},
            {"c": 1 + 2j},
            cyclic_dict,
            {"loop": cyclic_list},
        ):
            with tempfile.TemporaryDirectory() as d:
                with self.assertRaises(ValueError, msg=f"Should reject invalid meta={bad_meta!r}"):
                    sp.write_shards(d, [_mesh(bad_meta)])

        # Tampered __meta__.npy containing NaN or non-dict meta MUST be rejected on load and verify_contract.
        with tempfile.TemporaryDirectory() as d_tamper:
            c_ok = sp.write_shards(d_tamper, [_mesh({"ok": 1.0})])
            shard_path = Path(d_tamper) / c_ok["shards"][0]["file"]
            for bad_json_text in ('[{"meta":{"ok":NaN}}]', '[{"meta":["not_a_dict"]}]'):
                tampered_buf = sp.io.BytesIO()
                with zipfile.ZipFile(shard_path, "r") as zin, zipfile.ZipFile(tampered_buf, "w", compression=zipfile.ZIP_DEFLATED) as zout:
                    for info in zin.infolist():
                        raw = zin.read(info.filename)
                        if info.filename == "__meta__.npy":
                            orig_meta = json.loads(bytes(np.lib.format.read_array(sp.io.BytesIO(raw), allow_pickle=False).tobytes()).decode("utf-8"))
                            if "NaN" in bad_json_text:
                                patched_str = json.dumps(orig_meta, sort_keys=True, separators=(",", ":")).replace('"ok":1.0', '"ok":NaN')
                            else:
                                orig_meta[0]["meta"] = ["not_a_dict"]
                                patched_str = json.dumps(orig_meta, sort_keys=True, separators=(",", ":"))
                            arr_buf = sp.io.BytesIO()
                            np.lib.format.write_array(arr_buf, np.frombuffer(patched_str.encode("utf-8"), dtype=np.uint8).copy(), allow_pickle=False)
                            raw = arr_buf.getvalue()
                        zout.writestr(info, raw)
                bad_path = Path(d_tamper) / "tampered_meta.npz"
                bad_path.write_bytes(tampered_buf.getvalue())
                with self.assertRaises(ValueError):
                    sp.load_shard(bad_path)

        # Valid rich nested meta (dict, list, tuple, str, int, float, bool, None, NumPy scalars) MUST round-trip
        # with exact arrays_sha256 match across write_shards -> verify_contract -> load_shards.
        rich_meta = {
            "slot_map": {"2": "hull", "10": "glass"},
            "flags": [True, False, None, np.bool_(True)],
            "coords": (1, 2.5, np.int32(7), np.uint8(3), np.float32(0.25), np.float64(-1.5)),
            "nested": {"a": {"b": ("x", 0, -0.0, 42)}},
            "empty_list": [],
            "empty_dict": {},
        }
        expected_meta = {
            "slot_map": {"2": "hull", "10": "glass"},
            "flags": [True, False, None, True],
            "coords": [1, 2.5, 7, 3, 0.25, -1.5],
            "nested": {"a": {"b": ["x", 0, -0.0, 42]}},
            "empty_list": [],
            "empty_dict": {},
        }
        with tempfile.TemporaryDirectory() as d:
            c = sp.write_shards(d, [_mesh(rich_meta)])
            ver = sp.verify_contract(d, c)
            self.assertTrue(ver["ok"])
            self.assertEqual(ver["arrays_sha256"], c["arrays_sha256"])
            loaded = sp.load_shards(d, c)
            self.assertEqual(loaded[0]["meta"], expected_meta)
            self.assertEqual(sp.canonical_arrays_sha256(loaded), c["arrays_sha256"])
            self.assertEqual(sp.canonical_arrays_sha256([_mesh(rich_meta)]), c["arrays_sha256"])

        # str-mixin Enum keys and values MUST serialize to their exact string value (matching json.dumps), not "E.A".
        class _MetaStrEnum(str, Enum):
            KEY = "zone_tag"
            VAL = "carapace_fore"

        enum_meta = {_MetaStrEnum.KEY: _MetaStrEnum.VAL, "list_val": [_MetaStrEnum.VAL]}
        with tempfile.TemporaryDirectory() as d_enum:
            c_enum = sp.write_shards(d_enum, [_mesh(enum_meta)])
            loaded_enum = sp.load_shards(d_enum, c_enum)
            self.assertEqual(loaded_enum[0]["meta"], {"zone_tag": "carapace_fore", "list_val": ["carapace_fore"]})
            self.assertEqual(sp.canonical_arrays_sha256(loaded_enum), c_enum["arrays_sha256"])
            self.assertEqual(sp.canonical_arrays_sha256([_mesh(enum_meta)]), c_enum["arrays_sha256"])

    def test_write_load_write_idempotence_with_normals_and_attrs(self):
        # 1) 20,000 deterministic random non-axis unit normals + boundary/diagonal vectors MUST be exact fixed points.
        rng = np.random.default_rng(5325)
        rand_raw = rng.normal(size=(20_000, 3)).astype(np.float32)
        rand_raw[np.linalg.norm(rand_raw, axis=1) < 1e-3] = [0.3, -0.5, 0.8]
        boundary = np.array([
            [1.0, 0.0, 0.0], [-1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, -1.0],
            [1.0, 1.0, 0.0], [1.0, 1.0, 1.0], [-1.0, 1.0, -1.0],
            [23170.49, 23170.49, 0.5], [18918.5, 18918.5, 18918.5],
        ], dtype=np.float32)
        all_n = np.vstack([rand_raw, boundary])
        all_n = (all_n.astype(np.float64) / np.linalg.norm(all_n.astype(np.float64), axis=1, keepdims=True)).astype(np.float32)
        q1 = sp.quantize_normals(all_n)
        d1 = sp.dequantize_normals(q1)
        q2 = sp.quantize_normals(d1)
        np.testing.assert_array_equal(q2, q1)
        n64 = all_n.astype(np.float64)
        d64 = d1.astype(np.float64)
        angles = np.arctan2(np.linalg.norm(np.cross(n64, d64), axis=1), np.sum(n64 * d64, axis=1))
        max_angle_rad = float(np.max(angles))
        self.assertLessEqual(max_angle_rad, 1e-4)

        # 2) Multi-mesh hull with POINT/CORNER/FACE non-axis normals, UV float32, float16/uint8/int16/float32 attrs,
        #    str-mixin Enum meta, and an oversized split solid MUST be bit-exact idempotent across
        #    write_shards -> load_shards(dequantize=True) -> canonical_arrays_sha256 & write_shards (changed_bytes == 0).
        class _PartTag(str, Enum):
            ROLE = "role"
            HULL = "split_hull"

        v_split, f_split = _closed_grid_sphere(42, 30, seed=5325, jitter=0.04)
        n_split_pt = rng.normal(size=(len(v_split), 3)).astype(np.float32)
        n_split_pt /= np.maximum(np.linalg.norm(n_split_pt, axis=1, keepdims=True), 1e-6)
        uv_split_corner = rng.random((3 * len(f_split), 2), dtype=np.float32)
        split_mesh = {
            "name": "oversized_hull_n",
            "shard": "z_hull_split",
            "part_id": "part_split",
            "material_slots": ["carapace", "seam"],
            "material_index": (np.arange(len(f_split), dtype=np.int32) % 2),
            "smooth": (np.arange(len(f_split)) % 2 == 0).astype(np.bool_),
            "sharp_edges": np.array([[0, 1], [1, 2], [2, 3]], dtype=np.int32),
            "V": v_split,
            "F": f_split,
            "UV": sp.field_spec(uv_split_corner, "CORNER", "float32"),
            "N": sp.field_spec(n_split_pt, "POINT", "float32"),
            "attrs": {
                "ao_f16": sp.field_spec(rng.random(len(v_split)).astype(np.float16), "POINT", "float16"),
                "scute_damp": sp.field_spec(rng.integers(0, 256, size=len(v_split), dtype=np.uint8), "POINT", "uint8"),
                "edge_i16": sp.field_spec(rng.integers(-32000, 32000, size=len(f_split), dtype=np.int16), "FACE", "int16"),
                "p_weight": sp.field_spec(rng.random(len(v_split), dtype=np.float32), "POINT", "float32"),
            },
            "meta": {_PartTag.ROLE: _PartTag.HULL, "layer": 0},
        }

        v_c, f_c = _unit_box()
        n_corner = rng.normal(size=(3 * len(f_c), 3)).astype(np.float32)
        n_corner /= np.maximum(np.linalg.norm(n_corner, axis=1, keepdims=True), 1e-6)
        corner_mesh = {
            "name": "turret_corner_n",
            "shard": "a_turrets",
            "part_id": "part_turret_c",
            "parent_id": "part_split",
            "V": v_c,
            "F": f_c,
            "UV": sp.field_spec(rng.random((len(v_c), 2), dtype=np.float32), "POINT", "float32"),
            "N": sp.field_spec(n_corner, "CORNER", "float32"),
            "attrs": {
                "gw_across": sp.field_spec(rng.uniform(-1.0, 1.0, size=len(v_c)).astype(np.float16), "POINT", "float16"),
                "micro_id": sp.field_spec(rng.integers(0, 256, size=3 * len(f_c), dtype=np.uint8), "CORNER", "uint8"),
                "panel_f32": sp.field_spec(rng.random(len(f_c), dtype=np.float32), "FACE", "float32"),
            },
            "meta": {"kind": "turret"},
        }

        n_face = rng.normal(size=(len(f_c), 3)).astype(np.float32)
        n_face /= np.maximum(np.linalg.norm(n_face, axis=1, keepdims=True), 1e-6)
        face_mesh = {
            "name": "fin_face_n",
            "shard": "a_turrets",
            "part_id": "part_fin_f",
            "V": v_c + 3.0,
            "F": f_c,
            "N": sp.field_spec(n_face, "FACE", "float32"),
        }

        meshes = [split_mesh, corner_mesh, face_mesh]
        with tempfile.TemporaryDirectory() as d:
            c1 = sp.write_shards(d, meshes, target_bytes=45_000, max_bytes=65_000)
            self.assertGreaterEqual(len(c1["shards"]), 3)
            self.assertTrue(sp.verify_contract(d, c1, max_bytes=65_000)["ok"])

            loaded = sp.load_shards(d, c1, max_bytes=65_000)  # default dequantize=True
            self.assertEqual(loaded[0]["N"]["dtype"], "float32")
            self.assertEqual(loaded[1]["N"]["dtype"], "float32")
            self.assertEqual(loaded[2]["N"]["dtype"], "float32")
            self.assertEqual(loaded[0]["meta"], {"role": "split_hull", "layer": 0})
            self.assertEqual(sp.canonical_arrays_sha256(loaded), c1["arrays_sha256"])

            c2 = sp.write_shards(d, loaded, target_bytes=45_000, max_bytes=65_000)
            self.assertEqual(c2["arrays_sha256"], c1["arrays_sha256"])
            self.assertEqual(c2["changed_bytes"], 0)
            self.assertEqual(c2["shards"], c1["shards"])
            self.assertTrue(sp.verify_contract(d, c2, max_bytes=65_000)["ok"])

    def test_prequantized_int16_normals_roundtrip_all_domains(self):
        v_tri = np.array([[0.0, 0.0, 0.0], [1.0, 0.0, 0.0], [0.0, 1.0, 0.0]], dtype=np.float32)
        f_tri = np.array([[0, 1, 2]], dtype=np.int32)

        def _assert_roundtrip(meshes, *, target_bytes=sp.TARGET_BYTES, max_bytes=sp.MAX_BYTES, min_shards=1):
            with tempfile.TemporaryDirectory() as d:
                c1 = sp.write_shards(d, meshes, target_bytes=target_bytes, max_bytes=max_bytes)
                self.assertGreaterEqual(len(c1["shards"]), min_shards)
                self.assertTrue(sp.verify_contract(d, c1, max_bytes=max_bytes)["ok"])

                loaded_f = sp.load_shards(d, c1, max_bytes=max_bytes, dequantize=True)
                self.assertEqual(sp.canonical_arrays_sha256(loaded_f), c1["arrays_sha256"])
                c2 = sp.write_shards(d, loaded_f, target_bytes=target_bytes, max_bytes=max_bytes)
                self.assertEqual(c2["arrays_sha256"], c1["arrays_sha256"])
                self.assertEqual(c2["changed_bytes"], 0)

                loaded_r = sp.load_shards(d, c1, max_bytes=max_bytes, dequantize=False)
                self.assertEqual(sp.canonical_arrays_sha256(loaded_r), c1["arrays_sha256"])
                c3 = sp.write_shards(d, loaded_r, target_bytes=target_bytes, max_bytes=max_bytes)
                self.assertEqual(c3["arrays_sha256"], c1["arrays_sha256"])
                self.assertEqual(c3["changed_bytes"], 0)
                return c1, loaded_f, loaded_r

        # 1) Codex R9 exact repro: FACE non-canonical int16 normal [[2048, 32194, -5744]].
        face_repro = {
            "name": "codex_r9_face",
            "shard": "repro_face",
            "V": v_tri,
            "F": f_tri,
            "N": sp.field_spec(np.array([[2048, 32194, -5744]], dtype=np.int16), "FACE", "int16"),
        }
        _assert_roundtrip([face_repro])

        # 2) Claude R7 exact repros: POINT [0, 0, 100] and [0, 0, -32768] (must not overflow int16 or emit warnings).
        with warnings.catch_warnings():
            warnings.simplefilter("error", RuntimeWarning)
            point_repro = {
                "name": "claude_r7_point",
                "shard": "repro_point",
                "V": v_tri,
                "F": f_tri,
                "N": sp.field_spec(
                    np.array([[0, 0, 100], [0, 0, -32768], [2048, 32194, -5744]], dtype=np.int16),
                    "POINT",
                    "int16",
                ),
            }
            _, _, loaded_pt_r = _assert_roundtrip([point_repro])
            np.testing.assert_array_equal(
                loaded_pt_r[0]["N"]["data"][:2],
                np.array([[0, 0, 32767], [0, 0, -32767]], dtype=np.int16),
            )

        # 3) CORNER non-canonical int16 normals (mixing all 3 edge cases on one triangle).
        corner_repro = {
            "name": "corner_repro",
            "shard": "repro_corner",
            "V": v_tri,
            "F": f_tri,
            "N": sp.field_spec(
                np.array([[0, 0, 100], [0, 0, -32768], [2048, 32194, -5744]], dtype=np.int16),
                "CORNER",
                "int16",
            ),
        }
        _assert_roundtrip([corner_repro])

        # 4) Multi-shard split mesh with truncated-unit random int16 normals across POINT, FACE, and CORNER + UV + attrs.
        rng = np.random.default_rng(9007)
        v_split, f_split = _closed_grid_sphere(42, 30, seed=9007, jitter=0.04)

        def _trunc_i16_normals(count):
            raw = rng.normal(size=(count, 3))
            raw[np.linalg.norm(raw, axis=1) < 1e-3] = [0.3, -0.5, 0.8]
            unit = raw / np.linalg.norm(raw, axis=1, keepdims=True)
            q = np.trunc(unit * 32767.0).astype(np.int16)
            q[np.all(q == 0, axis=1)] = [0, 0, 100]
            return q

        for dom, n_count in (("POINT", len(v_split)), ("FACE", len(f_split)), ("CORNER", 3 * len(f_split))):
            split_i16 = {
                "name": f"split_i16_{dom.lower()}",
                "shard": f"hull_{dom.lower()}",
                "part_id": f"part_{dom.lower()}",
                "material_slots": ["carapace", "seam"],
                "material_index": (np.arange(len(f_split), dtype=np.int32) % 2),
                "smooth": (np.arange(len(f_split)) % 2 == 0).astype(np.bool_),
                "sharp_edges": np.array([[0, 1], [1, 2], [2, 3]], dtype=np.int32),
                "V": v_split,
                "F": f_split,
                "UV": sp.field_spec(rng.random((3 * len(f_split), 2), dtype=np.float32), "CORNER", "float32"),
                "N": sp.field_spec(_trunc_i16_normals(n_count), dom, "int16"),
                "attrs": {
                    "ao_f16": sp.field_spec(rng.random(len(v_split)).astype(np.float16), "POINT", "float16"),
                    "scute_damp": sp.field_spec(rng.integers(0, 256, size=len(v_split), dtype=np.uint8), "POINT", "uint8"),
                    "micro_id": sp.field_spec(rng.integers(0, 256, size=3 * len(f_split), dtype=np.uint8), "CORNER", "uint8"),
                },
            }
            _assert_roundtrip([split_i16], target_bytes=45_000, max_bytes=65_000, min_shards=3)

        # 5) All-zero int16 normal [0, 0, 0] is still rejected with ValueError in every domain.
        for dom, n_rows in (("POINT", 3), ("FACE", 1), ("CORNER", 3)):
            bad_n = np.tile(np.array([[0, 0, 32767]], dtype=np.int16), (n_rows, 1))
            bad_n[0] = [0, 0, 0]
            bad_mesh = {
                "name": f"zero_i16_{dom.lower()}",
                "shard": "hull",
                "V": v_tri,
                "F": f_tri,
                "N": sp.field_spec(bad_n, dom, "int16"),
            }
            with tempfile.TemporaryDirectory() as d_bad:
                with self.assertRaises(ValueError):
                    sp.write_shards(d_bad, [bad_mesh])

        # 6) (str, Enum) subclasses passed for name / shard / part_id / parent_id / material_slots / attrs key
        #    MUST canonicalize to plain string values (not "EnumClass.MEMBER").
        class _FieldStrEnum(str, Enum):
            ROOT_NAME = "enum_root"
            CHILD_NAME = "enum_child"
            SHARD = "enum_hull"
            ROOT_PART = "part_enum_root"
            CHILD_PART = "part_enum_child"
            SLOT_A = "carapace"
            SLOT_B = "seam"
            ATTR_K = "ao_mask"
            MIR_NAME = "enum_child_mir"

        root_enum = {
            "name": _FieldStrEnum.ROOT_NAME,
            "shard": _FieldStrEnum.SHARD,
            "part_id": _FieldStrEnum.ROOT_PART,
            "material_slots": [_FieldStrEnum.SLOT_A],
            "V": v_tri,
            "F": f_tri,
        }
        child_enum = {
            "name": _FieldStrEnum.CHILD_NAME,
            "shard": _FieldStrEnum.SHARD,
            "part_id": _FieldStrEnum.CHILD_PART,
            "parent_id": _FieldStrEnum.ROOT_PART,
            "material_slots": [_FieldStrEnum.SLOT_A, _FieldStrEnum.SLOT_B],
            "material_index": np.array([1], dtype=np.int32),
            "V": v_tri + 1.0,
            "F": f_tri,
            "attrs": {_FieldStrEnum.ATTR_K: sp.field_spec(np.array([1, 2, 3], dtype=np.uint8), "POINT", "uint8")},
        }
        with tempfile.TemporaryDirectory() as d_enum:
            c_e = sp.write_shards(d_enum, [root_enum, child_enum])
            self.assertEqual(c_e["mesh_order"], ["enum_root", "enum_child"])
            self.assertEqual(c_e["shards"][0]["group"], "enum_hull")
            loaded_e = sp.load_shards(d_enum, c_e)
            self.assertEqual(loaded_e[0]["name"], "enum_root")
            self.assertEqual(loaded_e[0]["shard"], "enum_hull")
            self.assertEqual(loaded_e[0]["part_id"], "part_enum_root")
            self.assertEqual(loaded_e[1]["name"], "enum_child")
            self.assertEqual(loaded_e[1]["part_id"], "part_enum_child")
            self.assertEqual(loaded_e[1]["parent_id"], "part_enum_root")
            self.assertEqual(loaded_e[1]["material_slots"], ["carapace", "seam"])
            self.assertIn("ao_mask", loaded_e[1]["attrs"])
            self.assertEqual(sp.canonical_arrays_sha256(loaded_e), c_e["arrays_sha256"])
            mir_e = sp.mirror_mesh(child_enum, axis=1, new_name=_FieldStrEnum.MIR_NAME)
            self.assertEqual(mir_e["name"], "enum_child_mir")
            self.assertEqual(mir_e["part_id"], "enum_child_mir")
            self.assertEqual(mir_e["shard"], "enum_hull")
            self.assertEqual(mir_e["material_slots"], ["carapace", "seam"])


class TestGeometryGuards(unittest.TestCase):
    def _assert_receipt(self, res):
        for k in ("ok", "metric", "limit", "details"):
            self.assertIn(k, res)
        json.dumps(res)

    def test_aspect_ratios_and_quad_fold(self):
        r_ok = guards.check_aspect_ratios(np.array([[0, 0, 0], [1, 0, 0], [0.5, math.sqrt(3) / 2, 0]]), [[0, 1, 2]])
        self._assert_receipt(r_ok)
        self.assertTrue(r_ok["ok"])
        self.assertEqual(r_ok["limit"], 30.0)
        self.assertEqual(r_ok["warn_ar"], 15.0)
        self.assertEqual(r_ok["warn_count"], 0)
        self.assertEqual(r_ok["warnings"], [])
        self.assertEqual(r_ok["bad_count"], 0)
        self.assertEqual(r_ok["bad_indices"], [])

        # Exact lower warning boundary AR == 15.0: passes with warning telemetry under [15, 30).
        v_ar15 = np.array([[0, 0, 0], [15.0, 0, 0], [7.5, 1.0, 0]], dtype=np.float64)
        r_warn15 = guards.check_aspect_ratios(v_ar15, [[0, 1, 2]])
        self._assert_receipt(r_warn15)
        self.assertTrue(r_warn15["ok"])
        self.assertEqual(r_warn15["worst_ar"], 15.0)
        self.assertEqual(r_warn15["warn_count"], 1)
        self.assertEqual(r_warn15["warn_indices"], [0])
        self.assertEqual(r_warn15["bad_count"], 0)
        self.assertEqual(len(r_warn15["warnings"]), 1)
        self.assertIn("[15, 30)", r_warn15["warnings"][0])

        # AR = 22.0 sits in [15, 30): passes with warning telemetry under default warn_ar=15 / max_ar=30.
        v_ar22 = np.array([[0, 0, 0], [22.0, 0, 0], [11.0, 1.0, 0]], dtype=np.float64)
        r_warn = guards.check_aspect_ratios(v_ar22, [[0, 1, 2]])
        self._assert_receipt(r_warn)
        self.assertTrue(r_warn["ok"])
        self.assertAlmostEqual(r_warn["metric"], 22.0, places=3)
        self.assertAlmostEqual(r_warn["worst_ar"], 22.0, places=3)
        self.assertEqual(r_warn["warn_count"], 1)
        self.assertEqual(r_warn["warn_indices"], [0])
        self.assertEqual(len(r_warn["warnings"]), 1)
        self.assertEqual(r_warn["bad_count"], 0)
        self.assertEqual(r_warn["details"]["warn_count"], 1)
        self.assertEqual(r_warn["details"]["fail_count"], 0)

        # Explicit max_ar=15.0 backward-compatibility: AR == 15.0 and AR = 22.0 fail, AR < 15.0 passes.
        r_compat15 = guards.check_aspect_ratios(v_ar15, [[0, 1, 2]], max_ar=15.0)
        self._assert_receipt(r_compat15)
        self.assertFalse(r_compat15["ok"])
        self.assertEqual(r_compat15["worst_ar"], 15.0)
        self.assertEqual(r_compat15["details"]["fail_count"], 1)
        self.assertEqual(r_compat15["warn_count"], 0)

        v_ar14 = np.array([[0, 0, 0], [14.0, 0, 0], [7.0, 1.0, 0]], dtype=np.float64)
        r_compat14 = guards.check_aspect_ratios(v_ar14, [[0, 1, 2]], max_ar=15.0)
        self._assert_receipt(r_compat14)
        self.assertTrue(r_compat14["ok"])
        self.assertEqual(r_compat14["bad_count"], 0)
        self.assertEqual(r_compat14["warn_count"], 0)

        r_compat = guards.check_aspect_ratios(v_ar22, [[0, 1, 2]], max_ar=15.0)
        self._assert_receipt(r_compat)
        self.assertFalse(r_compat["ok"])
        self.assertEqual(r_compat["limit"], 15.0)
        self.assertEqual(r_compat["warn_ar"], 15.0)
        self.assertEqual(r_compat["warn_count"], 0)
        self.assertEqual(r_compat["bad_count"], 1)
        self.assertEqual(r_compat["bad_indices"], [0])

        # Explicit max_ar=10.0 caps effective warn_ar to 10.0.
        r_cap = guards.check_aspect_ratios(np.array([[0, 0, 0], [12.0, 0, 0], [6.0, 1.0, 0]], float), [[0, 1, 2]], max_ar=10.0)
        self.assertFalse(r_cap["ok"])
        self.assertEqual(r_cap["warn_ar"], 10.0)

        # Exact upper fail boundary AR == 30.0 (30+) hard-fails under defaults.
        v_ar30 = np.array([[0, 0, 0], [30.0, 0, 0], [15.0, 1.0, 0]], dtype=np.float64)
        r_fail30 = guards.check_aspect_ratios(v_ar30, [[0, 1, 2]])
        self._assert_receipt(r_fail30)
        self.assertFalse(r_fail30["ok"])
        self.assertEqual(r_fail30["worst_ar"], 30.0)
        self.assertEqual(r_fail30["details"]["fail_count"], 1)
        self.assertEqual(r_fail30["bad_count"], 1)
        self.assertEqual(r_fail30["bad_indices"], [0])
        self.assertEqual(r_fail30["warn_count"], 0)

        # Extreme sliver AR = 35.0 (>= 30.0) and zero-area degenerate triangle hard-fail under defaults.
        r_fail = guards.check_aspect_ratios(np.array([[0, 0, 0], [35.0, 0, 0], [17.5, 1.0, 0]], float), [[0, 1, 2]])
        self._assert_receipt(r_fail)
        self.assertFalse(r_fail["ok"])
        self.assertAlmostEqual(r_fail["metric"], 35.0, places=3)
        self.assertEqual(r_fail["bad_count"], 1)
        self.assertEqual(r_fail["warn_count"], 0)

        r_degen = guards.check_aspect_ratios(np.array([[0, 0, 0], [1.0, 0, 0], [2.0, 0, 0]], float), [[0, 1, 2]])
        self.assertFalse(r_degen["ok"])
        self.assertEqual(r_degen["details"]["degenerate_count"], 1)
        self.assertEqual(r_degen["bad_count"], 1)

        rad, h = math.radians(4.5), math.sqrt(0.5)
        u = np.array([1.0, 1.0, 0.0]) / math.sqrt(2.0)
        v2 = np.array([0.5, 0.5, 0.0]) + (h * math.cos(rad)) * u + np.array([0.0, 0.0, h * math.sin(rad)])
        self.assertFalse(guards.check_quad_fold(np.array([[0, 0, 0], [1, 0, 0], v2, [0, 1, 0]], float), [[0, 1, 2, 3]], max_deg=1.0)["ok"])

    def test_surface_separation_drawn_scale(self):
        v_in = np.array([[0.0, 0.0, 0.0], [1.0, 0.0, 0.0], [0.0, 1.0, 0.0]], dtype=np.float64)
        f_one = np.array([[0, 1, 2]], dtype=np.int64)
        # Model gap 0.005 < 0.015 fails at drawn_scale=1.0, passes at drawn_scale=4.0 (0.020 >= 0.015).
        v_out_pass = v_in + np.array([0.0, 0.0, 0.005], dtype=np.float64)
        self.assertFalse(guards.check_surface_separation(v_out_pass, f_one, v_in, f_one, min_dt=0.015, tag="s")["ok"])
        r_ex = guards.check_surface_separation(v_out_pass, f_one, v_in, f_one, min_dt=0.015, drawn_scale=4.0, tag="s")
        r_ht = guards.check_surface_separation_sampled_hint(v_out_pass, f_one, v_in, f_one, min_dt=0.015, drawn_scale=4.0, tag="s")
        self._assert_receipt(r_ex)
        self._assert_receipt(r_ht)
        self.assertTrue(r_ex["ok"], r_ex)
        self.assertTrue(r_ht["ok"], r_ht)
        self.assertAlmostEqual(r_ex["metric"], 0.020, places=6)
        self.assertAlmostEqual(r_ht["metric"], 0.020, places=6)
        self.assertEqual(r_ex["details"]["drawn_scale"], 4.0)
        self.assertEqual(r_ht["details"]["drawn_scale"], 4.0)

        # Model gap 0.003 at drawn_scale=4.0 -> 0.012 < 0.015 fails on both exact and sampled hint.
        v_out_fail = v_in + np.array([0.0, 0.0, 0.003], dtype=np.float64)
        r_ex_f = guards.check_surface_separation(v_out_fail, f_one, v_in, f_one, min_dt=0.015, drawn_scale=4.0, tag="s")
        r_ht_f = guards.check_surface_separation_sampled_hint(v_out_fail, f_one, v_in, f_one, min_dt=0.015, drawn_scale=4.0, tag="s")
        self.assertFalse(r_ex_f["ok"])
        self.assertFalse(r_ht_f["ok"])
        self.assertAlmostEqual(r_ex_f["metric"], 0.012, places=6)

        # Float32 round-trip boundary with drawn_scale=4.0: 0.015 / 4.0 passes, 0.0149 / 4.0 fails.
        with tempfile.TemporaryDirectory() as d_sc:
            c_ok = sp.write_shards(
                d_sc,
                [
                    {"name": "outer", "shard": "sep", "V": v_in + np.array([0.0, 0.0, 0.015 / 4.0]), "F": f_one},
                    {"name": "inner", "shard": "sep", "V": v_in, "F": f_one},
                ],
            )
            l_ok = sp.load_shards(d_sc, c_ok)
            self.assertTrue(guards.check_surface_separation(l_ok[0]["V"], l_ok[0]["F"], l_ok[1]["V"], l_ok[1]["F"], min_dt=0.015, drawn_scale=4.0, tag="s")["ok"])
            self.assertTrue(guards.check_surface_separation_sampled_hint(l_ok[0]["V"], l_ok[0]["F"], l_ok[1]["V"], l_ok[1]["F"], min_dt=0.015, drawn_scale=4.0, tag="s")["ok"])

        for bad_scale in (0.0, -2.0, float("nan"), float("inf")):
            with self.assertRaises(ValueError):
                guards.check_surface_separation(v_out_pass, f_one, v_in, f_one, min_dt=0.015, drawn_scale=bad_scale, tag="s")
            with self.assertRaises(ValueError):
                guards.check_surface_separation_sampled_hint(v_out_pass, f_one, v_in, f_one, min_dt=0.015, drawn_scale=bad_scale, tag="s")

    def test_closed_solid_happy_and_planted_faults(self):
        V, F = _unit_box()
        r_ok = guards.check_closed_solid(V, F)
        self._assert_receipt(r_ok)
        self.assertTrue(r_ok["ok"])
        self.assertAlmostEqual(r_ok["details"]["signed_volume"], 1.0, places=6)
        self.assertEqual(r_ok["details"]["boundary_edge_count"], 0)
        self.assertEqual(r_ok["details"]["non_manifold_edge_count"], 0)
        self.assertEqual(r_ok["details"]["inconsistent_winding_edge_count"], 0)

        # Open shell (1 missing triangle -> 3 boundary edges)
        r_open = guards.check_closed_solid(V, F[:-1])
        self.assertFalse(r_open["ok"])
        self.assertEqual(r_open["details"]["boundary_edge_count"], 3)

        # Non-manifold extra fin sharing edge (0, 1)
        V_fin = np.vstack([V, np.array([[0.5, -1.0, 0.5]], dtype=np.float32)])
        F_fin = np.vstack([F, np.array([[0, 1, 8]], dtype=np.int32)])
        r_nm = guards.check_closed_solid(V_fin, F_fin)
        self.assertFalse(r_nm["ok"])
        self.assertGreaterEqual(r_nm["details"]["non_manifold_edge_count"], 1)

        # Single flipped triangle -> inconsistent directed-edge winding
        F_flip1 = F.copy()
        F_flip1[0] = F_flip1[0, [0, 2, 1]]
        r_w = guards.check_closed_solid(V, F_flip1)
        self.assertFalse(r_w["ok"])
        self.assertEqual(r_w["details"]["inconsistent_winding_edge_count"], 3)

        # Inside-out closed box -> negative signed volume
        r_neg = guards.check_closed_solid(V, F[:, [0, 2, 1]])
        self.assertFalse(r_neg["ok"])
        self.assertAlmostEqual(r_neg["details"]["signed_volume"], -1.0, places=6)

        # Non-integer face indices rejected
        with self.assertRaises(ValueError):
            guards.check_closed_solid(V, F.astype(np.float32))

    def test_explicit_mask_or_tag_required_no_whole_ship_default(self):
        V_hinge = np.array([[0, 0, 0], [1, 0, 0], [0.5, 1, 0], [0.5, -math.cos(math.radians(64)), math.sin(math.radians(64))], [0.5, -1, 0]], float)
        F_hinge = np.array([[0, 1, 2], [1, 0, 3], [1, 0, 4]], int)
        with self.assertRaises(ValueError):
            guards.check_rolled_rim_dihedrals(V_hinge, F_hinge, max_deg=58.0)
        # Mask selecting only the flat 0-deg pair [0, 2] passes; selecting [0, 1] (64 deg) fails.
        self.assertTrue(guards.check_rolled_rim_dihedrals(V_hinge, F_hinge, max_deg=58.0, face_mask=[True, False, True])["ok"])
        r_bad = guards.check_rolled_rim_dihedrals(V_hinge, F_hinge, max_deg=58.0, tag="rolled_rim", face_tags=["rolled_rim", "rolled_rim", "other"])
        self._assert_receipt(r_bad)
        self.assertFalse(r_bad["ok"])
        self.assertAlmostEqual(r_bad["metric"], 64.0, places=3)

        vp = np.array([[1.0, 0.5, 0.2], [2.0, 1.25, -0.4], [-0.5, 0.1, 0.8]])
        vs = vp.copy()
        vs[:, 1] *= -1.0
        with self.assertRaises(ValueError):
            guards.check_mirror_symmetry(vp, vs)
        self.assertTrue(guards.check_mirror_symmetry(vp, vs[::-1], tag="bow_flanks")["ok"])
        vs_bad = vs.copy()
        vs_bad[1, 1] += 2e-4
        self.assertFalse(guards.check_mirror_symmetry(vp, vs_bad, tol=1e-5, tag="bow_flanks")["ok"])
        # Masking out the asymmetric element (index 1) passes symmetry on the scoped subset.
        self.assertTrue(guards.check_mirror_symmetry(vp, vs_bad, tol=1e-5, mask_port=[True, False, True], mask_stbd=[True, False, True])["ok"])

        v_in = np.array([[0, 0, 0], [2, 0, 0], [2, 2, 0], [0, 2, 0]], float)
        f = np.array([[0, 1, 2], [0, 2, 3]])
        with self.assertRaises(ValueError):
            guards.check_surface_separation(v_in + [0, 0, 0.025], f, v_in, f)

    def test_surface_separation_catches_crossing_edges_and_bounded_memory(self):
        v_in = np.array([[0, 0, 0], [2, 0, 0], [2, 2, 0], [0, 2, 0]], float)
        f = np.array([[0, 1, 2], [0, 2, 3]])
        r_ok = guards.check_surface_separation(v_in + [0, 0, 0.025], f, v_in, f, min_dt=0.015, tag="hull_layers")
        self._assert_receipt(r_ok)
        self.assertTrue(r_ok["ok"])
        self.assertAlmostEqual(r_ok["metric"], 0.025, places=6)

        # Planted X-crossing triangles where ALL 6 vertices and BOTH centroids are > 0.35 away from opposite triangle!
        # T1 lies in z=0 plane spanning x in [-1, 1], y in [-0.2, 0.2]; T2 pierces vertically along x=0, y=0!
        v_cross_o = np.array([[-1.0, -0.2, 0.0], [1.0, 0.0, 0.0], [-1.0, 0.2, 0.0]], float)
        v_cross_i = np.array([[0.0, 0.0, -1.0], [0.0, 0.0, 1.0], [0.0, 1.5, 0.0]], float)
        f_one = np.array([[0, 1, 2]], int)
        # Hint misses it (proving why sampled hint is not exact); exact check MUST fail with metric == 0.0!
        hint = guards.check_surface_separation_sampled_hint(v_cross_o, f_one, v_cross_i, f_one, min_dt=0.015, tag="cross")
        self.assertTrue(hint["ok"] and hint["details"]["hint_only"])
        exact = guards.check_surface_separation(v_cross_o, f_one, v_cross_i, f_one, min_dt=0.015, tag="cross")
        self._assert_receipt(exact)
        self.assertFalse(exact["ok"])
        self.assertAlmostEqual(exact["metric"], 0.0, places=9)
        self.assertEqual(exact["details"]["intersection_count"], 1)

        # Stress test: 200 random crossing triangle pairs MUST ALL fail exact separation (0 false passes).
        rng = np.random.default_rng(2026)
        for _ in range(200):
            # Construct two triangles guaranteed to intersect through a shared interior segment around origin.
            e1 = rng.normal(size=3)
            e1 /= max(np.linalg.norm(e1), 1e-6)
            e2 = rng.normal(size=3)
            e2 /= max(np.linalg.norm(e2), 1e-6)
            e3 = np.cross(e1, e2)
            if np.linalg.norm(e3) < 1e-3:
                continue
            e3 /= np.linalg.norm(e3)
            vo = np.array([-e1 - 0.4 * e2, 1.2 * e1, -e1 + 0.4 * e2], float)
            vi = np.array([-e3 + 0.1 * e1, e3 + 0.1 * e1, 1.4 * e2], float)
            res = guards.check_surface_separation(vo, f_one, vi, f_one, min_dt=0.015, tag="rand_cross")
            self.assertFalse(res["ok"])
            self.assertLessEqual(res["metric"], 1e-8)

        # Near-edge clearance (0.005) between skew edges whose vertices are all > 0.5 apart.
        v_skew_o = np.array([[-1.0, 0.0, 0.005], [1.0, 0.0, 0.005], [0.0, 1.0, 0.5]], float)
        v_skew_i = np.array([[0.0, -1.0, 0.0], [0.0, 1.0, 0.0], [1.0, 0.0, -0.5]], float)
        r_skew = guards.check_surface_separation(v_skew_o, f_one, v_skew_i, f_one, min_dt=0.015, tag="skew_edge")
        self.assertFalse(r_skew["ok"])
        self.assertAlmostEqual(r_skew["metric"], 0.005, places=6)

        # Bounded-memory large strip test (2,000 vs 2,000 tris with small pair_chunk=512).
        n_strip = 1000
        xs = np.linspace(0.0, 100.0, n_strip + 1)
        vo_s = np.vstack([np.column_stack([xs, np.zeros_like(xs), np.full_like(xs, 0.03)]),
                          np.column_stack([xs, np.ones_like(xs), np.full_like(xs, 0.03)])])
        vi_s = vo_s.copy()
        vi_s[:, 2] = 0.0
        idx = np.arange(n_strip)
        fs = np.vstack([
            np.column_stack([idx, idx + 1, idx + n_strip + 1]),
            np.column_stack([idx + 1, idx + n_strip + 2, idx + n_strip + 1]),
        ])
        r_big = guards.check_surface_separation(vo_s, fs, vi_s, fs, min_dt=0.015, tag="strip", pair_chunk=512)
        self.assertTrue(r_big["ok"])
        self.assertAlmostEqual(r_big["metric"], 0.03, places=6)

        # Astra clearance counterexample: overlapping-AABB coplanar triangle at distance 0.565685 plus
        # parallel copy of Mesh A at z = 0.02 (> min_dt = 0.015). MUST PASS and report exact 0.02, NOT 0.565685!
        va_cnt = np.array([[0.0, 0.0, 0.0], [1.0, 0.0, 0.0], [0.0, 1.0, 0.0]], dtype=np.float64)
        fa_cnt = np.array([[0, 1, 2]], dtype=np.int64)
        vb_cnt = np.array([
            [0.9, 0.9, 0.0], [1.0, 0.9, 0.0], [0.9, 1.0, 0.0],
            [0.0, 0.0, 0.02], [1.0, 0.0, 0.02], [0.0, 1.0, 0.02],
        ], dtype=np.float64)
        fb_cnt = np.array([[0, 1, 2], [3, 4, 5]], dtype=np.int64)
        r_cnt = guards.check_surface_separation(va_cnt, fa_cnt, vb_cnt, fb_cnt, min_dt=0.015, tag="astra_clearance")
        self._assert_receipt(r_cnt)
        self.assertTrue(r_cnt["ok"], r_cnt)
        self.assertAlmostEqual(r_cnt["metric"], 0.02, places=6)

        # Adversarial unsampled close triangle: 200 inner triangles where index 0 overlaps AABB at 0.565685,
        # most triangles sit far away at x=50..250, and a single hidden triangle at index 137 sits at z=0.022.
        vb_many = [np.array([[0.9, 0.9, 0.0], [1.0, 0.9, 0.0], [0.9, 1.0, 0.0]], dtype=np.float64)]
        for k in range(1, 200):
            if k == 137:
                vb_many.append(np.array([[0.0, 0.0, 0.022], [1.0, 0.0, 0.022], [0.0, 1.0, 0.022]], dtype=np.float64))
            else:
                off = 50.0 + float(k)
                vb_many.append(np.array([[off, 0.0, 5.0], [off + 1.0, 0.0, 5.0], [off, 1.0, 5.0]], dtype=np.float64))
        vb_all = np.vstack(vb_many)
        fb_all = np.arange(len(vb_all), dtype=np.int64).reshape(-1, 3)
        r_hidden = guards.check_surface_separation(va_cnt, fa_cnt, vb_all, fb_all, min_dt=0.015, tag="hidden_close")
        self.assertTrue(r_hidden["ok"], r_hidden)
        self.assertAlmostEqual(r_hidden["metric"], 0.022, places=6)

        # Exact-boundary parallel triangles [(0,0,0),(7,0,0),(0,7,0)] separated by exact 0.015 MUST pass
        # despite IEEE-754 scale-normalization rounding (0.014999999999999998) AND float32 write_shards/load_shards
        # round-trip (0.014999999664723871), while 0.0149 and 0.014999 fail on BOTH exact and sampled hint.
        v_bnd = np.array([[0.0, 0.0, 0.0], [7.0, 0.0, 0.0], [0.0, 7.0, 0.0]], dtype=np.float64)
        r_exact_bnd = guards.check_surface_separation(
            v_bnd + np.array([0.0, 0.0, 0.015]), f_one, v_bnd, f_one, min_dt=0.015, tag="exact_boundary",
        )
        self._assert_receipt(r_exact_bnd)
        self.assertTrue(r_exact_bnd["ok"], r_exact_bnd)
        self.assertAlmostEqual(r_exact_bnd["metric"], 0.015, places=12)

        with tempfile.TemporaryDirectory() as d_f32_sep:
            c_sep = sp.write_shards(
                d_f32_sep,
                [
                    {"name": "outer_015", "shard": "sep", "V": v_bnd + np.array([0.0, 0.0, 0.015]), "F": f_one},
                    {"name": "inner_000", "shard": "sep", "V": v_bnd, "F": f_one},
                ],
            )
            loaded_sep = sp.load_shards(d_f32_sep, c_sep)
            vo_f32, fo_f32 = loaded_sep[0]["V"], loaded_sep[0]["F"]
            vi_f32, fi_f32 = loaded_sep[1]["V"], loaded_sep[1]["F"]
            self.assertLess(float(vo_f32[0, 2]), 0.015)
            r_f32_exact = guards.check_surface_separation(vo_f32, fo_f32, vi_f32, fi_f32, min_dt=0.015, tag="f32_boundary")
            r_f32_hint = guards.check_surface_separation_sampled_hint(vo_f32, fo_f32, vi_f32, fi_f32, min_dt=0.015, tag="f32_boundary")
            self.assertTrue(r_f32_exact["ok"], r_f32_exact)
            self.assertTrue(r_f32_hint["ok"], r_f32_hint)

        for bad_sep in (0.0149, 0.014999):
            r_below_bnd = guards.check_surface_separation(
                v_bnd + np.array([0.0, 0.0, bad_sep]), f_one, v_bnd, f_one, min_dt=0.015, tag="below_boundary",
            )
            r_below_hint = guards.check_surface_separation_sampled_hint(
                v_bnd + np.array([0.0, 0.0, bad_sep]), f_one, v_bnd, f_one, min_dt=0.015, tag="below_boundary",
            )
            self.assertFalse(r_below_bnd["ok"], f"Separation {bad_sep} below 0.015 must fail exact: {r_below_bnd}")
            self.assertFalse(r_below_hint["ok"], f"Separation {bad_sep} below 0.015 must fail hint: {r_below_hint}")
            with tempfile.TemporaryDirectory() as d_f32_bad:
                c_bad_sep = sp.write_shards(
                    d_f32_bad,
                    [
                        {"name": "outer_bad", "shard": "sep", "V": v_bnd + np.array([0.0, 0.0, bad_sep]), "F": f_one},
                        {"name": "inner_000", "shard": "sep", "V": v_bnd, "F": f_one},
                    ],
                )
                l_bad = sp.load_shards(d_f32_bad, c_bad_sep)
                self.assertFalse(
                    guards.check_surface_separation(l_bad[0]["V"], l_bad[0]["F"], l_bad[1]["V"], l_bad[1]["F"], min_dt=0.015, tag="f32_below")["ok"]
                )
                self.assertFalse(
                    guards.check_surface_separation_sampled_hint(l_bad[0]["V"], l_bad[0]["F"], l_bad[1]["V"], l_bad[1]["F"], min_dt=0.015, tag="f32_below")["ok"]
                )

        # Translated float32 round-trip separation (directional per-axis ULP bound):
        # 1) Unit triangles at z=1.0 vs z=1.015 (decoded gap 0.014999985694885254) MUST PASS exact and sampled hint,
        #    while z=1.0 vs 1.014999 and 1.0149 MUST FAIL both.
        # 2) Translated to x=10.0, z=1.0 vs z=1.015 MUST PASS, while z=1.014999 MUST STILL FAIL (proving large x
        #    coordinate ULP does NOT leak into z separation tolerance!).
        # 3) Translated to z=10.0 vs z=10.015 MUST PASS, while z=10.0149 MUST FAIL.
        v_unit = np.array([[0.0, 0.0, 0.0], [1.0, 0.0, 0.0], [0.0, 1.0, 0.0]], dtype=np.float64)
        for label, base_off, fail_gaps in (
            ("z1", np.array([0.0, 0.0, 1.0]), (0.014999, 0.0149)),
            ("x10_z1", np.array([10.0, 0.0, 1.0]), (0.014999, 0.0149)),
            ("z10", np.array([0.0, 0.0, 10.0]), (0.0149,)),
        ):
            v_in_t = v_unit + base_off
            v_out_t = v_in_t + np.array([0.0, 0.0, 0.015])
            with tempfile.TemporaryDirectory() as d_tr:
                c_tr = sp.write_shards(
                    d_tr,
                    [
                        {"name": "outer", "shard": "sep", "V": v_out_t, "F": f_one},
                        {"name": "inner", "shard": "sep", "V": v_in_t, "F": f_one},
                    ],
                )
                l_tr = sp.load_shards(d_tr, c_tr)
                vo_tr, fo_tr = l_tr[0]["V"], l_tr[0]["F"]
                vi_tr, fi_tr = l_tr[1]["V"], l_tr[1]["F"]
                r_tr_exact = guards.check_surface_separation(vo_tr, fo_tr, vi_tr, fi_tr, min_dt=0.015, tag=f"tr_{label}")
                r_tr_hint = guards.check_surface_separation_sampled_hint(vo_tr, fo_tr, vi_tr, fi_tr, min_dt=0.015, tag=f"tr_{label}")
                self.assertTrue(r_tr_exact["ok"], f"{label} nominal 0.015 must pass exact: {r_tr_exact}")
                self.assertTrue(r_tr_hint["ok"], f"{label} nominal 0.015 must pass hint: {r_tr_hint}")
                # Upcasting shard float32 vertices to float64 preserves the float32-exact tolerance too.
                self.assertTrue(
                    guards.check_surface_separation(vo_tr.astype(np.float64), fo_tr, vi_tr.astype(np.float64), fi_tr, min_dt=0.015, tag=f"tr64_{label}")["ok"]
                )
            for bad_gap in fail_gaps:
                with tempfile.TemporaryDirectory() as d_tr_bad:
                    c_tr_bad = sp.write_shards(
                        d_tr_bad,
                        [
                            {"name": "outer", "shard": "sep", "V": v_in_t + np.array([0.0, 0.0, bad_gap]), "F": f_one},
                            {"name": "inner", "shard": "sep", "V": v_in_t, "F": f_one},
                        ],
                    )
                    l_tr_bad = sp.load_shards(d_tr_bad, c_tr_bad)
                    r_bad_ex = guards.check_surface_separation(
                        l_tr_bad[0]["V"], l_tr_bad[0]["F"], l_tr_bad[1]["V"], l_tr_bad[1]["F"],
                        min_dt=0.015, tag=f"tr_bad_{label}",
                    )
                    r_bad_ht = guards.check_surface_separation_sampled_hint(
                        l_tr_bad[0]["V"], l_tr_bad[0]["F"], l_tr_bad[1]["V"], l_tr_bad[1]["F"],
                        min_dt=0.015, tag=f"tr_bad_{label}",
                    )
                    self.assertFalse(r_bad_ex["ok"], f"{label} gap {bad_gap} must fail exact: {r_bad_ex}")
                    self.assertFalse(r_bad_ht["ok"], f"{label} gap {bad_gap} must fail hint: {r_bad_ht}")

        # Exact Codex R7 rotated repro: A=[(6,6,0),(6.875,5.625,0),(6,6,1)], B=A + gap*(3,7,0)/sqrt(58).
        # After write_shards/load_shards float32 round-trip, BOTH check_surface_separation and
        # check_surface_separation_sampled_hint MUST accept 0.015 and strictly reject 0.014999 and 0.0149!
        a_r7 = np.array([[6.0, 6.0, 0.0], [6.875, 5.625, 0.0], [6.0, 6.0, 1.0]], dtype=np.float64)
        d_r7 = np.array([3.0, 7.0, 0.0], dtype=np.float64) / math.sqrt(58.0)

        def _roundtrip_sep_check(v_a, v_b, tag_name):
            with tempfile.TemporaryDirectory() as d_rt:
                c_rt = sp.write_shards(
                    d_rt,
                    [
                        {"name": "outer", "shard": "shell", "V": v_b, "F": f_one},
                        {"name": "inner", "shard": "shell", "V": v_a, "F": f_one},
                    ],
                )
                l_rt = sp.load_shards(d_rt, c_rt)
                vo_rt, fo_rt = l_rt[0]["V"], l_rt[0]["F"]
                vi_rt, fi_rt = l_rt[1]["V"], l_rt[1]["F"]
                r_ex = guards.check_surface_separation(vo_rt, fo_rt, vi_rt, fi_rt, min_dt=0.015, tag=tag_name)
                r_ht = guards.check_surface_separation_sampled_hint(vo_rt, fo_rt, vi_rt, fi_rt, min_dt=0.015, tag=tag_name)
                return r_ex, r_ht

        r7_ex_ok, r7_ht_ok = _roundtrip_sep_check(a_r7, a_r7 + 0.015 * d_r7, "shell")
        self.assertTrue(r7_ex_ok["ok"], f"Codex R7 exact 0.015 must pass: {r7_ex_ok}")
        self.assertTrue(r7_ht_ok["ok"], f"Codex R7 sampled hint 0.015 must pass: {r7_ht_ok}")
        for bad_gap in (0.014999, 0.0149):
            r7_ex_bad, r7_ht_bad = _roundtrip_sep_check(a_r7, a_r7 + bad_gap * d_r7, "shell")
            self.assertFalse(r7_ex_bad["ok"], f"Codex R7 exact {bad_gap} must fail: {r7_ex_bad}")
            self.assertFalse(r7_ht_bad["ok"], f"Codex R7 sampled hint {bad_gap} must fail: {r7_ht_bad}")

        # Rotated AND translated float32 round-trip checks across offsets 0, 1, 6, 10, 100, 1000:
        # 1) Orthogonal translation along Z for Codex R7 rotated XY separation: 0.015 passes, 0.014999 & 0.0149 fail at ALL offsets.
        # 2) Orthogonal translation along X for Z separation: 0.015 passes, 0.014999 & 0.0149 fail at ALL offsets.
        # 3) Parallel translation along Z for Z separation: 0.015 passes and 0.0149 fails at ALL offsets (and 0.014999 fails for 0, 1, 6).
        for off in (0.0, 1.0, 6.0, 10.0, 100.0, 1000.0):
            # Rotated XY separation with orthogonal Z offset
            a_rot = a_r7 + np.array([0.0, 0.0, off], dtype=np.float64)
            ex_ok, ht_ok = _roundtrip_sep_check(a_rot, a_rot + 0.015 * d_r7, "shell")
            self.assertTrue(ex_ok["ok"], f"Rotated z_off={off} 0.015 must pass exact: {ex_ok}")
            self.assertTrue(ht_ok["ok"], f"Rotated z_off={off} 0.015 must pass hint: {ht_ok}")
            for bad_gap in (0.014999, 0.0149):
                ex_bad, ht_bad = _roundtrip_sep_check(a_rot, a_rot + bad_gap * d_r7, "shell")
                self.assertFalse(ex_bad["ok"], f"Rotated z_off={off} {bad_gap} must fail exact: {ex_bad}")
                self.assertFalse(ht_bad["ok"], f"Rotated z_off={off} {bad_gap} must fail hint: {ht_bad}")

            # Translated orthogonal X offset with Z separation
            a_x = v_unit + np.array([off, 0.0, 0.0], dtype=np.float64)
            ex_x_ok, ht_x_ok = _roundtrip_sep_check(a_x, a_x + np.array([0.0, 0.0, 0.015]), "shell")
            self.assertTrue(ex_x_ok["ok"], f"Orthogonal x_off={off} 0.015 must pass exact: {ex_x_ok}")
            self.assertTrue(ht_x_ok["ok"], f"Orthogonal x_off={off} 0.015 must pass hint: {ht_x_ok}")
            for bad_gap in (0.014999, 0.0149):
                ex_x_bad, ht_x_bad = _roundtrip_sep_check(a_x, a_x + np.array([0.0, 0.0, bad_gap]), "shell")
                self.assertFalse(ex_x_bad["ok"], f"Orthogonal x_off={off} {bad_gap} must fail exact: {ex_x_bad}")
                self.assertFalse(ht_x_bad["ok"], f"Orthogonal x_off={off} {bad_gap} must fail hint: {ht_x_bad}")

            # Translated parallel Z offset with Z separation
            a_z = v_unit + np.array([0.0, 0.0, off], dtype=np.float64)
            ex_z_ok, ht_z_ok = _roundtrip_sep_check(a_z, a_z + np.array([0.0, 0.0, 0.015]), "shell")
            self.assertTrue(ex_z_ok["ok"], f"Parallel z_off={off} 0.015 must pass exact: {ex_z_ok}")
            self.assertTrue(ht_z_ok["ok"], f"Parallel z_off={off} 0.015 must pass hint: {ht_z_ok}")
            par_bad_gaps = (0.014999, 0.0149) if off <= 6.0 else (0.0149,)
            for bad_gap in par_bad_gaps:
                ex_z_bad, ht_z_bad = _roundtrip_sep_check(a_z, a_z + np.array([0.0, 0.0, bad_gap]), "shell")
                self.assertFalse(ex_z_bad["ok"], f"Parallel z_off={off} {bad_gap} must fail exact: {ex_z_bad}")
                self.assertFalse(ht_z_bad["ok"], f"Parallel z_off={off} {bad_gap} must fail hint: {ht_z_bad}")

    def test_surface_separation_and_geometry_guards_scale_invariance(self):
        # Exact crossing triangles from test_surface_separation_catches_crossing_edges_and_bounded_memory.
        v_cross_o = np.array([[-1.0, -0.2, 0.0], [1.0, 0.0, 0.0], [-1.0, 0.2, 0.0]], dtype=np.float64)
        v_cross_i = np.array([[0.0, 0.0, -1.0], [0.0, 0.0, 1.0], [0.0, 1.5, 0.0]], dtype=np.float64)
        f_one = np.array([[0, 1, 2]], dtype=np.int64)

        # Astra R2 repro (5e-5, min_dt=7.5e-7), tiny scale (1e-6), large scale (1e4), and far-from-origin offset.
        cases = [
            (5e-5, 7.5e-7, np.zeros(3, dtype=np.float64)),
            (1e-6, 1.5e-8, np.zeros(3, dtype=np.float64)),
            (1e4, 150.0, np.zeros(3, dtype=np.float64)),
            (5e-5, 7.5e-7, np.array([100.0, -50.0, 25.0], dtype=np.float64)),
        ]
        for scale, min_dt, offset in cases:
            res = guards.check_surface_separation(
                v_cross_o * scale + offset, f_one, v_cross_i * scale + offset, f_one,
                min_dt=min_dt, tag=f"scaled_cross_{scale}",
            )
            self._assert_receipt(res)
            self.assertFalse(res["ok"], f"Failed to detect crossing at scale={scale}: {res}")
            self.assertEqual(res["metric"], 0.0)
            self.assertGreaterEqual(res["details"]["intersection_count"], 1)

        # Mixed-scale crossing: a 1e-5 triangle pierced by a unit-scale triangle.
        r_mixed = guards.check_surface_separation(
            v_cross_o * 1e-5, f_one, v_cross_i, f_one, min_dt=1e-7, tag="mixed_scale_cross",
        )
        self.assertFalse(r_mixed["ok"], r_mixed)
        self.assertEqual(r_mixed["metric"], 0.0)
        self.assertGreaterEqual(r_mixed["details"]["intersection_count"], 1)

        # Coplanar overlapping triangles (nested AND crossing edges) across tiny and large scales.
        v_cop_big = np.array([[0.0, 0.0, 0.0], [2.0, 0.0, 0.0], [0.0, 2.0, 0.0]], dtype=np.float64)
        v_cop_in = np.array([[0.2, 0.2, 0.0], [0.8, 0.2, 0.0], [0.2, 0.8, 0.0]], dtype=np.float64)
        v_cop_star = np.array([[0.5, -0.5, 0.0], [0.5, 1.5, 0.0], [-0.5, 0.5, 0.0]], dtype=np.float64)
        for scale, min_dt in ((5e-5, 7.5e-7), (1e-6, 1.5e-8), (1e4, 150.0)):
            for vo_c, vi_c in ((v_cop_big, v_cop_in), (v_cop_big, v_cop_star)):
                r_cop = guards.check_surface_separation(
                    vo_c * scale, f_one, vi_c * scale, f_one, min_dt=min_dt, tag=f"coplanar_{scale}",
                )
                self.assertFalse(r_cop["ok"], f"Missed coplanar overlap at scale={scale}: {r_cop}")
                self.assertEqual(r_cop["metric"], 0.0)
                self.assertGreaterEqual(r_cop["details"]["intersection_count"], 1)

        # Non-crossing small-scale clearance at 5e-5 scale (parallel passing, skew failing, and AABB-refined passing).
        s_small = 5e-5
        min_dt_small = 7.5e-7
        v_in = np.array([[0, 0, 0], [2, 0, 0], [2, 2, 0], [0, 2, 0]], dtype=np.float64) * s_small
        f_quad = np.array([[0, 1, 2], [0, 2, 3]], dtype=np.int64)
        r_clear = guards.check_surface_separation(
            v_in + np.array([0.0, 0.0, 0.025 * s_small]), f_quad, v_in, f_quad,
            min_dt=min_dt_small, tag="small_clear",
        )
        self.assertTrue(r_clear["ok"], r_clear)
        self.assertEqual(r_clear["details"]["intersection_count"], 0)
        self.assertAlmostEqual(r_clear["metric"], 0.025 * s_small, delta=1e-12)

        v_skew_o = np.array([[-1.0, 0.0, 0.005], [1.0, 0.0, 0.005], [0.0, 1.0, 0.5]], dtype=np.float64) * s_small
        v_skew_i = np.array([[0.0, -1.0, 0.0], [0.0, 1.0, 0.0], [1.0, 0.0, -0.5]], dtype=np.float64) * s_small
        r_skew = guards.check_surface_separation(
            v_skew_o, f_one, v_skew_i, f_one, min_dt=min_dt_small, tag="small_skew",
        )
        self.assertFalse(r_skew["ok"], r_skew)
        self.assertEqual(r_skew["details"]["intersection_count"], 0)
        self.assertAlmostEqual(r_skew["metric"], 0.005 * s_small, delta=1e-12)

        va_cnt = np.array([[0.0, 0.0, 0.0], [1.0, 0.0, 0.0], [0.0, 1.0, 0.0]], dtype=np.float64) * s_small
        vb_cnt = np.array([
            [0.9, 0.9, 0.0], [1.0, 0.9, 0.0], [0.9, 1.0, 0.0],
            [0.0, 0.0, 0.02], [1.0, 0.0, 0.02], [0.0, 1.0, 0.02],
        ], dtype=np.float64) * s_small
        fb_cnt = np.array([[0, 1, 2], [3, 4, 5]], dtype=np.int64)
        r_ref = guards.check_surface_separation(
            va_cnt, f_one, vb_cnt, fb_cnt, min_dt=min_dt_small, tag="small_refined",
        )
        self.assertTrue(r_ref["ok"], r_ref)
        self.assertEqual(r_ref["details"]["intersection_count"], 0)
        self.assertAlmostEqual(r_ref["metric"], 0.02 * s_small, delta=1e-12)

        # Sibling geometry guards stay scale-invariant at 5e-5 and 1e-6 scales.
        V_box, F_box = _unit_box()
        for scale in (5e-5, 1e-6, 1e4):
            vb = V_box.astype(np.float64) * scale
            r_solid = guards.check_closed_solid(vb, F_box)
            self.assertTrue(r_solid["ok"], f"Closed solid failed at scale={scale}: {r_solid}")
            self.assertAlmostEqual(r_solid["details"]["signed_volume"], scale ** 3, delta=1e-9 * (scale ** 3))
            r_ar = guards.check_aspect_ratios(
                np.array([[0, 0, 0], [1, 0, 0], [0.5, math.sqrt(3) / 2, 0]], dtype=np.float64) * scale,
                [[0, 1, 2]],
            )
            self.assertTrue(r_ar["ok"], f"Aspect ratio failed at scale={scale}: {r_ar}")
            rad, h = math.radians(4.5), math.sqrt(0.5)
            u = np.array([1.0, 1.0, 0.0]) / math.sqrt(2.0)
            v2 = np.array([0.5, 0.5, 0.0]) + (h * math.cos(rad)) * u + np.array([0.0, 0.0, h * math.sin(rad)])
            r_fold = guards.check_quad_fold(
                np.array([[0, 0, 0], [1, 0, 0], v2, [0, 1, 0]], dtype=np.float64) * scale,
                [[0, 1, 2, 3]], max_deg=1.0,
            )
            self.assertFalse(r_fold["ok"], f"Quad fold missed at scale={scale}: {r_fold}")
            self.assertAlmostEqual(r_fold["metric"], 4.5, places=2)
            v_hinge = np.array(
                [[0, 0, 0], [1, 0, 0], [0.5, 1, 0], [0.5, -math.cos(math.radians(64)), math.sin(math.radians(64))]],
                dtype=np.float64,
            ) * scale
            r_rim = guards.check_rolled_rim_dihedrals(v_hinge, [[0, 1, 2], [1, 0, 3]], max_deg=58.0, tag="rim")
            self.assertFalse(r_rim["ok"], f"Rolled rim missed at scale={scale}: {r_rim}")
            self.assertAlmostEqual(r_rim["metric"], 64.0, places=2)

    def test_calm_fraction_report_only_and_blown_pixels_clay_only(self):
        areas = np.ones(5)
        for mask, want_band in (
            ([True, False, False, False, False], False),
            ([True, True, False, False, False], True),
            ([True, True, True, True, False], False),
        ):
            r = guards.check_calm_fraction(areas, mask, 0.35, 0.50)
            self._assert_receipt(r)
            # Report-only: NEVER hard-fails even outside the art guidance band!
            self.assertTrue(r["ok"])
            self.assertTrue(r["details"]["report_only"])
            self.assertEqual(r["details"]["in_guidance_band"], want_band)

        img = np.full((8, 8, 3), 235, dtype=np.uint8)
        r_clay = guards.check_no_blown_pixels(img, max_val=235)
        self._assert_receipt(r_clay)
        self.assertTrue(r_clay["ok"])
        self.assertEqual(r_clay["details"]["scope"], "clay_captures_only")
        img[3, 4, 1] = 238
        self.assertFalse(guards.check_no_blown_pixels(img, max_val=235)["ok"])
        with self.assertRaises(ValueError):
            guards.check_no_blown_pixels(img, max_val=235, capture_kind="painted")

    def test_geometry_guards_reject_non_finite_bad_indices_and_empty_scopes(self):
        v_tri = np.array([[0.0, 0.0, 0.0], [1.0, 0.0, 0.0], [0.0, 1.0, 0.0]], dtype=np.float64)
        v_inner_close = v_tri + np.array([0.0, 0.0, 0.001], dtype=np.float64)
        f_tri = np.array([[0, 1, 2]], dtype=np.int64)
        # Baseline close pair fails separation cleanly.
        self.assertFalse(guards.check_surface_separation(v_tri, f_tri, v_inner_close, f_tri, min_dt=0.015, tag="sep")["ok"])

        # 1) NaN and Inf vertices MUST be rejected in check_surface_separation and sampled_hint (single + all-NaN).
        for bad_val in (np.nan, np.inf, -np.inf):
            v_one_bad = v_inner_close.copy()
            v_one_bad[1, 2] = bad_val
            v_all_bad = np.full_like(v_inner_close, bad_val)
            for vo_t, vi_t in ((v_tri, v_one_bad), (v_tri, v_all_bad), (v_one_bad, v_inner_close)):
                with self.assertRaises(ValueError):
                    guards.check_surface_separation(vo_t, f_tri, vi_t, f_tri, min_dt=0.015, tag="sep")
                with self.assertRaises(ValueError):
                    guards.check_surface_separation_sampled_hint(vo_t, f_tri, vi_t, f_tri, min_dt=0.015, tag="sep")

            # 2) NaN and Inf vertices MUST be rejected in check_aspect_ratios, check_quad_fold,
            #    check_rolled_rim_dihedrals, and check_mirror_symmetry (never ok=True with metric=nan!).
            v_ar_bad = v_tri.copy()
            v_ar_bad[0, 1] = bad_val
            with self.assertRaises(ValueError):
                guards.check_aspect_ratios(v_ar_bad, f_tri)
            v_q_bad = np.array([[0, 0, 0], [1, 0, 0], [1, 1, 0], [0, 1, bad_val]], dtype=np.float64)
            with self.assertRaises(ValueError):
                guards.check_quad_fold(v_q_bad, [[0, 1, 2, 3]], max_deg=1.0)
            v_rim_bad = np.array([[0, 0, 0], [1, 0, 0], [0.5, 1, 0], [0.5, -1, bad_val]], dtype=np.float64)
            with self.assertRaises(ValueError):
                guards.check_rolled_rim_dihedrals(v_rim_bad, [[0, 1, 2], [1, 0, 3]], max_deg=58.0, tag="rim")
            with self.assertRaises(ValueError):
                guards.check_mirror_symmetry(v_ar_bad, v_tri, tag="flanks")
            with self.assertRaises(ValueError):
                guards.check_mirror_symmetry(v_tri, v_ar_bad, tag="flanks")

        # 3) Float faces, bool faces, negative indices, and out-of-range indices MUST be rejected across all guards.
        bad_tri_faces = (
            np.array([[0.9, 1.9, 2.2]], dtype=np.float64),
            np.array([[0.0, 1.0, 2.0]], dtype=np.float32),
            np.array([[-3, -2, -1]], dtype=np.int64),
            np.array([[0, 1, 3]], dtype=np.int64),
            np.array([[True, False, True]], dtype=np.bool_),
        )
        v_outer = v_tri + np.array([0.0, 0.0, 0.05], dtype=np.float64)
        for bad_f in bad_tri_faces:
            with self.assertRaises(ValueError):
                guards.check_surface_separation(v_outer, bad_f, v_tri, f_tri, min_dt=0.015, tag="sep")
            with self.assertRaises(ValueError):
                guards.check_surface_separation(v_outer, f_tri, v_tri, bad_f, min_dt=0.015, tag="sep")
            with self.assertRaises(ValueError):
                guards.check_surface_separation_sampled_hint(v_outer, bad_f, v_tri, f_tri, min_dt=0.015, tag="sep")
            with self.assertRaises(ValueError):
                guards.check_surface_separation_sampled_hint(v_outer, f_tri, v_tri, bad_f, min_dt=0.015, tag="sep")
            with self.assertRaises(ValueError):
                guards.check_aspect_ratios(v_tri, bad_f)
            with self.assertRaises(ValueError):
                guards.check_rolled_rim_dihedrals(v_tri, bad_f, max_deg=58.0, tag="rim")

        v_quad = np.array([[0, 0, 0], [1, 0, 0], [1, 1, 0], [0, 1, 0]], dtype=np.float64)
        for bad_q in (
            np.array([[0.9, 1.9, 2.2, 3.1]], dtype=np.float64),
            np.array([[-4, -3, -2, -1]], dtype=np.int64),
            np.array([[0, 1, 2, 4]], dtype=np.int64),
            np.array([[True, False, True, False]], dtype=np.bool_),
        ):
            with self.assertRaises(ValueError):
                guards.check_quad_fold(v_quad, bad_q, max_deg=1.0)

        # 4) Vacuous empty inputs and empty scopes MUST raise ValueError (never return ok=True!).
        empty_v = np.empty((0, 3), dtype=np.float64)
        empty_f = np.empty((0, 3), dtype=np.int64)
        empty_q = np.empty((0, 4), dtype=np.int64)
        with self.assertRaises(ValueError):
            guards.check_aspect_ratios(v_tri, empty_f)
        with self.assertRaises(ValueError):
            guards.check_aspect_ratios(empty_v, empty_f)
        with self.assertRaises(ValueError):
            guards.check_quad_fold(v_quad, empty_q, max_deg=1.0)
        with self.assertRaises(ValueError):
            guards.check_no_blown_pixels(np.empty((0, 0, 3), dtype=np.uint8), max_val=235)
        with self.assertRaises(ValueError):
            guards.check_no_blown_pixels(np.empty((0,), dtype=np.uint8), max_val=235)
        with self.assertRaises(ValueError):
            guards.check_calm_fraction([], [], 0.35, 0.50)
        with self.assertRaises(ValueError):
            guards.check_mirror_symmetry(empty_v, empty_v, tag="flanks")
        with self.assertRaises(ValueError):
            guards.check_rolled_rim_dihedrals(v_tri, empty_f, max_deg=58.0, tag="rim")
        with self.assertRaises(ValueError):
            guards.check_surface_separation(v_outer, empty_f, v_tri, f_tri, min_dt=0.015, tag="sep")
        with self.assertRaises(ValueError):
            guards.check_surface_separation_sampled_hint(v_outer, f_tri, v_tri, empty_f, min_dt=0.015, tag="sep")
        self.assertFalse(guards.check_closed_solid(empty_v, empty_f)["ok"])

        v_hinge = np.array([[0, 0, 0], [1, 0, 0], [0.5, 1, 0], [0.5, -1, 0]], dtype=np.float64)
        f_hinge = np.array([[0, 1, 2], [1, 0, 3]], dtype=np.int64)
        with self.assertRaises(ValueError):
            guards.check_rolled_rim_dihedrals(v_hinge, f_hinge, max_deg=58.0, tag="typo_rim", face_tags=["rim", "rim"])
        with self.assertRaises(ValueError):
            guards.check_rolled_rim_dihedrals(v_hinge, f_hinge, max_deg=58.0, face_mask=[False, False])
        # Zero shared interior edges (single face or disjoint triangles) MUST raise ValueError (never vacuous ok=True).
        with self.assertRaises(ValueError):
            guards.check_rolled_rim_dihedrals(v_hinge, f_hinge, max_deg=58.0, face_mask=[True, False])
        v_disjoint = np.array(
            [[0, 0, 0], [1, 0, 0], [0, 1, 0], [5, 0, 0], [6, 0, 0], [5, 1, 0]], dtype=np.float64,
        )
        f_disjoint = np.array([[0, 1, 2], [3, 4, 5]], dtype=np.int64)
        with self.assertRaises(ValueError):
            guards.check_rolled_rim_dihedrals(v_disjoint, f_disjoint, max_deg=58.0, tag="disjoint_rim")
        # Three faces sharing one non-manifold edge (0 manifold interior edges, 1 non-manifold edge) MUST fail ok=False.
        v_nm = np.array([[0, 0, 0], [1, 0, 0], [0.5, 1, 0], [0.5, -1, 0], [0.5, 0, 1]], dtype=np.float64)
        f_nm = np.array([[0, 1, 2], [1, 0, 3], [0, 1, 4]], dtype=np.int64)
        r_nm = guards.check_rolled_rim_dihedrals(v_nm, f_nm, max_deg=58.0, tag="nm_rim")
        self.assertFalse(r_nm["ok"])
        self.assertEqual(r_nm["details"]["non_manifold_edge_count"], 1)
        with self.assertRaises(ValueError):
            guards.check_surface_separation(
                v_outer, f_tri, v_tri, f_tri, min_dt=0.015,
                tag="typo_layer", outer_tags=["hull"], inner_tags=["hull"],
            )


class TestPbrLayer0AndRealSamples(unittest.TestCase):
    def test_crown_normals_object_space_and_tagged_pearl_loops_only(self):
        V = np.zeros((4, 3), dtype=np.float32)
        n_15 = [0.0, math.sin(math.radians(15)), math.cos(math.radians(15))]
        n_80 = [0.0, math.sin(math.radians(80)), math.cos(math.radians(80))]
        N = np.array([n_15, n_15, n_80, [0.0, 0.0, -1.0]], dtype=np.float32)
        # Missing pearl_mask MUST fail (never bank whole ship silently).
        with self.assertRaises(ValueError):
            pbr.crown_normals(V, N, pearl_mask=None)
        # Bank ONLY index 0 and 2; indices 1 and 3 must stay bit-exact unchanged.
        mask = np.array([True, False, True, False], dtype=np.bool_)
        banked = pbr.crown_normals(V, N, pearl_mask=mask)
        self.assertAlmostEqual(math.degrees(math.acos(float(np.clip(banked[0, 2], -1.0, 1.0)))), 15.0 * pbr.CROWN_KEEP, places=2)
        np.testing.assert_allclose(banked[1], N[1], atol=1e-6)
        self.assertAlmostEqual(math.degrees(math.acos(float(np.clip(banked[2, 2], -1.0, 1.0)))), 80.0, places=2)
        np.testing.assert_allclose(banked[3], N[3], atol=1e-6)

        # Object-space banking: rotate object +90 deg around X so world +Z maps to object +Y (m3 @ [0,1,0] = [0,0,1]).
        rot_x90 = np.array([[1, 0, 0], [0, 0, -1], [0, 1, 0]], dtype=np.float64)
        # A normal 15 deg off object +Y should bank toward object +Y!
        n_obj = np.array([[0.0, math.cos(math.radians(15)), math.sin(math.radians(15))]], dtype=np.float32)
        b_obj = pbr.crown_normals(np.zeros((1, 3), np.float32), n_obj, pearl_mask=[True], object_matrix=rot_x90)
        self.assertAlmostEqual(math.degrees(math.acos(float(np.clip(b_obj[0, 1], -1.0, 1.0)))), 15.0 * pbr.CROWN_KEEP, places=2)

    def test_real_i16_ga1_glazing_gallery_lance_and_faults(self):
        ga1 = _load_real_ga1_sample(max_faces=360)
        wv, wf, wz_f, wz_names = ga1["weave"]
        n = len(wv)
        self.assertTrue(any(z == "gw_mosaic" for z in wz_names), "Real I16 weave sample must contain gw_mosaic glass")
        self.assertTrue(any(z == "gw_pearl" for z in wz_names), "Real I16 weave sample must contain gw_pearl ribbons")
        z_ids = np.array([pbr.GLASSWRIGHT_ZONE_IDS[z] for z in wz_names], dtype=np.uint8)

        # 1) Execute live ithar_GA1.paint() directly on the mixed-weave mesh (keep_out=False):
        #    ithar_GA1.py:217 emits gw_lattice == np.ones(n) across the entire mixed object with (.5, 0) cells,
        #    plus polar gw_across and gw_smooth == 1.0 everywhere, which MUST fail validation.
        live_weave = _run_live_ga1_paint(wv, wz_names, keep_out=False)
        self.assertTrue(np.all(live_weave["gw_lattice"] == 1.0))
        self.assertTrue(np.allclose(live_weave["gw_along_cell"], 0.5))
        self.assertTrue(np.allclose(live_weave["gw_around_cell"], 0.0))
        self.assertEqual(live_weave["gw_tint"].shape, (n, 4))
        live_legacy = dict(live_weave, gw_zone=z_ids)
        r_legacy = pbr.validate_glasswright_fields(live_legacy, V=wv)
        self.assertFalse(r_legacy["ok"])

        # 2) Keep the ACTUAL ithar_GA1.py:217 gw_lattice == np.ones(n) mixed-object mask untouched, repairing ONLY
        #    the broken ribbon fields (gw_along clipped to [0, 1], gw_across, gw_smooth) -> MUST PASS!
        ribbon_u = np.clip(live_weave["gw_along"], 0.0, 1.0).astype(np.float32)
        ribbon_v = np.linspace(-1.0, 1.0, n, dtype=np.float32)
        smooth_lut = np.array([pbr.GLASSWRIGHT_SMOOTH_BY_ZONE[z] for z in wz_names], dtype=np.float32)
        live_repaired = dict(
            live_weave,
            gw_along=ribbon_u,
            gw_across=ribbon_v,
            gw_smooth=smooth_lut,
            gw_zone=z_ids,
            gw_knot=np.where(np.array([z == "gw_mosaic" for z in wz_names]), 0.0, 0.25).astype(np.float32),
        )
        self.assertTrue(np.all(live_repaired["gw_lattice"] == 1.0))
        r_live_ok = pbr.validate_glasswright_fields(live_repaired, V=wv)
        self.assertTrue(r_live_ok["ok"], r_live_ok)

        # Also verify build_glasswright_fields with the actual GA1 mixed-object mask (np.ones(n)) passes cleanly.
        graded_all = np.ones(n, dtype=np.bool_)
        repaired = pbr.build_glasswright_fields(
            wv, ribbon_u=ribbon_u, ribbon_v=ribbon_v, zones=wz_names,
            tint_rgba=live_weave["gw_tint"], leaf_glow=live_weave["gw_glow"],
            graded_glass_mask=graded_all, blown=1.0, knot=live_repaired["gw_knot"],
        )
        self.assertEqual(repaired["gw_tint"].shape, (n, 4))
        self.assertEqual(repaired["gw_tint"].dtype, np.float32)
        self.assertTrue(np.all(repaired["gw_lattice"] == 1.0))
        for req_k in ("gw_along_cell", "gw_around_cell", "gw_blown", "gw_knot"):
            self.assertIn(req_k, repaired)
        r_ok = pbr.validate_glasswright_fields(repaired, V=wv, graded_glass_mask=graded_all)
        self.assertTrue(r_ok["ok"], r_ok)

        # 3) Planted faults on graded glass:
        #    (a) 3-channel RGB gw_tint rejected
        self.assertFalse(pbr.validate_glasswright_fields(dict(repaired, gw_tint=live_weave["gw_tint"][:, :3]), V=wv)["ok"])
        #    (b) Non-(0.5, 0.0) or varying cell coords on gw_lattice == 1 rejected
        self.assertFalse(pbr.validate_glasswright_fields(dict(repaired, gw_along_cell=np.full(n, 0.25, np.float32)), V=wv)["ok"])
        self.assertFalse(pbr.validate_glasswright_fields(dict(repaired, gw_along_cell=np.linspace(0.0, 1.0, n, dtype=np.float32)), V=wv)["ok"])
        self.assertFalse(pbr.validate_glasswright_fields(dict(repaired, gw_around_cell=np.full(n, 0.15, np.float32)), V=wv)["ok"])
        self.assertFalse(pbr.validate_glasswright_fields(dict(repaired, gw_around_cell=np.linspace(-0.2, 0.2, n, dtype=np.float32)), V=wv)["ok"])
        #    (c) Pure non-glass object (no glass zones at all) carrying gw_lattice == 1 rejected even with (.5, 0) cells
        pearl_only = dict(
            repaired,
            gw_zone=np.full(n, pbr.GLASSWRIGHT_ZONE_IDS["gw_pearl"], dtype=np.uint8),
            gw_smooth=np.zeros(n, dtype=np.float32),
        )
        self.assertFalse(pbr.validate_glasswright_fields(pearl_only, V=wv)["ok"])

        # 4) Real GA1 gallery keep-out via live ithar_GA1.paint(..., keep_out=True): gw_lattice MUST be 0 in galleries.
        gv, gf, _, gz_names = ga1["gallery"]
        live_gal = _run_live_ga1_paint(gv, gz_names, keep_out=True)
        if "gw_lattice" in live_gal:
            self.assertTrue(np.all(live_gal["gw_lattice"] == 0.0))
        gal_mask = np.ones(len(gv), dtype=np.bool_)
        gal_across = np.sin(np.arange(len(gv), dtype=np.float32) * 0.7).astype(np.float32)
        gal_fields = pbr.build_glasswright_fields(
            gv, ribbon_u=np.linspace(0.0, 1.0, len(gv), dtype=np.float32),
            ribbon_v=gal_across,
            zones=gz_names,
            tint_rgba=live_gal.get("gw_tint"),
            leaf_glow=live_gal.get("gw_glow"),
            gallery_mask=gal_mask, blown=1.0,
        )
        self.assertTrue(pbr.validate_glasswright_fields(gal_fields, V=gv, gallery_mask=gal_mask)["ok"])
        bad_gal = dict(
            gal_fields,
            gw_lattice=np.ones(len(gv), np.float32),
            gw_along_cell=np.full(len(gv), 0.5, np.float32),
            gw_around_cell=np.zeros(len(gv), np.float32),
        )
        self.assertFalse(pbr.validate_glasswright_fields(bad_gal, V=gv, gallery_mask=gal_mask)["ok"])

        # 5) Real GA1 lance-only mesh (needle, zone=gw_lance, gw_smooth=1 everywhere, constant across=0) MUST pass!
        nv, _, _, _ = ga1["needle"]
        lance_fields = pbr.build_glasswright_fields(
            nv, ribbon_u=np.linspace(0.0, 1.0, len(nv), dtype=np.float32),
            ribbon_v=np.zeros(len(nv), dtype=np.float32),
            zones=["gw_lance"] * len(nv), blown=1.0,
        )
        self.assertTrue(np.all(lance_fields["gw_smooth"] == 1.0))
        r_lance = pbr.validate_glasswright_fields(lance_fields, V=nv)
        self.assertTrue(r_lance["ok"], r_lance)
        # Pure lance object carrying gw_lattice == 1 MUST fail (no glass zones).
        bad_lance = dict(
            lance_fields,
            gw_lattice=np.ones(len(nv), np.float32),
            gw_along_cell=np.full(len(nv), 0.5, np.float32),
            gw_around_cell=np.zeros(len(nv), np.float32),
        )
        self.assertFalse(pbr.validate_glasswright_fields(bad_lance, V=nv)["ok"])

    def test_real_b20_c13_scutes_10_fields_wetness_tone_and_move_invariance(self):
        # Verify pbr_layer0 constants match live tools/blender/kits/chorus/stack.py shader contract.
        stack_src = (ROOT / "tools" / "blender" / "kits" / "chorus" / "stack.py").read_text(encoding="utf-8")
        self.assertEqual(len(pbr.CHORUS_MASK_KEYS), 10)
        for k in pbr.CHORUS_MASK_KEYS:
            self.assertIn(f"attribute_name='{k}'", stack_src, f"chorus/stack.py missing {k}")
        self.assertRegex(stack_src, r"ramp\(nt,\s*recess,\s*\.52\b")
        self.assertRegex(stack_src, r"ramp\(nt,\s*seam_raw,\s*\.32\b")

        # 1) Execute live production chorus_C13.py + chorus.body + chorus.plates + chorus.armour_variants.
        V_base, V_sculpted, F, ids, live_masks_f32, eval_c13, intervals = _build_real_b20_c13_scute_sample()
        self.assertGreaterEqual(len(intervals), 8, "Real C13 fleet carapace must contain multiple plate intervals")
        r_live = pbr.validate_chorus_masks(live_masks_f32, V=V_base, osteoderm_ids=ids, plate_builder=eval_c13)
        self.assertTrue(r_live["ok"], r_live)
        self.assertTrue(r_live["details"]["seam_wet"])
        self.assertTrue(r_live["details"]["damp_wet"])
        self.assertGreater(r_live["details"]["seam_ptp"], 0.1)
        self.assertGreater(r_live["details"]["damp_ptp"], 0.1)

        # Also validate live uint8-packed C13 production fields through build_chorus_masks on real C13 _armour_scute plates.
        sc_v, sc_u, sc_v_loc, sc_ids = _build_real_c13_armour_scutes()
        sc_packed = pbr.build_chorus_masks(sc_u, sc_v_loc, sc_ids, bio_mask=0.1 * sc_u, pack_u8=True)
        for k in pbr.CHORUS_MASK_KEYS:
            self.assertIn(k, sc_packed)
            self.assertEqual(sc_packed[k].dtype, np.uint8)
        self.assertTrue(pbr.validate_chorus_masks(sc_packed, V=sc_v, osteoderm_ids=sc_ids)["ok"])

        # 2) Planted Wave 4B B20 C13 legacy masks() fault (cos(x*4.08), plate=1, damp=0.36, seam<=0.28)
        #    run on real C13 geometry MUST fail BOTH wetness and X-translation invariance!
        legacy_b20 = _legacy_b20_c13_masks(V_base, mat="carapace")
        r_b20_legacy = pbr.validate_chorus_masks(
            legacy_b20, V=V_base, osteoderm_ids=ids,
            plate_builder=lambda pts: _legacy_b20_c13_masks(pts, mat="carapace"),
        )
        self.assertFalse(r_b20_legacy["ok"])
        err_text = " ".join(r_b20_legacy["details"]["errors"])
        self.assertIn("wetness", err_text)
        self.assertIn("translation invariant", err_text)

        # 3) Even if wetness is artificially patched onto x*4.08 or x*15 world-X waves, move test STILL catches both!
        def _fake_wave_builder(freq):
            def _b(pts):
                m = _legacy_b20_c13_masks(pts, mat="carapace")
                x = pts[:, 0].astype(np.float64)
                m["scute_ridge"] = (0.5 + 0.5 * np.cos(x * freq)).astype(np.float32)
                m["scute_damp"] = np.linspace(0.15, 0.85, len(pts), dtype=np.float32)
                return m
            return _b

        for freq in (4.08, 15.0):
            mv = pbr.check_chorus_translation_invariance(V_base, _fake_wave_builder(freq))
            self.assertFalse(mv["ok"], f"Move test must catch world-X wave freq={freq}")
            self.assertIn("scute_ridge", mv["details"]["shifted_keys"])

        # Missing any of the 10 Chorus fields must fail.
        packed_c13 = eval_c13(V_base, pack_u8=True)
        for drop_k in ("scute_bio", "scute_sac_skin", "scute_sac_mouth"):
            partial = {k: v for k, v in packed_c13.items() if k != drop_k}
            self.assertFalse(pbr.validate_chorus_masks(partial, V=V_base, osteoderm_ids=ids)["ok"])

        # 4) Independent wetness paths without hidden ptp >= 0.15 gate (contrast reported as telemetry):
        #    (a) seam 0.30..0.40 with damp 0.0 -> PASSES
        #    (b) damp 0.50..0.60 with seam 0.0 -> PASSES
        #    (c) seam <= 0.32 AND damp <= 0.52 -> FAILS
        n_v = len(V_base)
        seam_only_030_040 = dict(
            live_masks_f32,
            scute_seam=np.linspace(0.30, 0.40, n_v, dtype=np.float32),
            scute_damp=np.zeros(n_v, dtype=np.float32),
        )
        r_seam_only = pbr.validate_chorus_masks(seam_only_030_040, V=V_base, osteoderm_ids=ids)
        self.assertTrue(r_seam_only["ok"], r_seam_only)
        self.assertTrue(r_seam_only["details"]["seam_wet"])
        self.assertFalse(r_seam_only["details"]["damp_wet"])
        self.assertAlmostEqual(r_seam_only["details"]["seam_ptp"], 0.10, places=5)
        self.assertAlmostEqual(r_seam_only["details"]["damp_ptp"], 0.0, places=5)

        damp_only_050_060 = dict(
            live_masks_f32,
            scute_seam=np.zeros(n_v, dtype=np.float32),
            scute_damp=np.linspace(0.50, 0.60, n_v, dtype=np.float32),
        )
        r_damp_only = pbr.validate_chorus_masks(damp_only_050_060, V=V_base, osteoderm_ids=ids)
        self.assertTrue(r_damp_only["ok"], r_damp_only)
        self.assertFalse(r_damp_only["details"]["seam_wet"])
        self.assertTrue(r_damp_only["details"]["damp_wet"])
        self.assertAlmostEqual(r_damp_only["details"]["damp_ptp"], 0.10, places=5)
        self.assertAlmostEqual(r_damp_only["details"]["seam_ptp"], 0.0, places=5)

        at_threshold_dry = dict(
            live_masks_f32,
            scute_seam=np.linspace(0.0, 0.32, n_v, dtype=np.float32),
            scute_damp=np.linspace(0.0, 0.52, n_v, dtype=np.float32),
        )
        r_dry = pbr.validate_chorus_masks(at_threshold_dry, V=V_base, osteoderm_ids=ids)
        self.assertFalse(r_dry["ok"], r_dry)

        # 5) Single plate: constant tone AND smooth X ramp BOTH allowed; multi-plate flat tone REJECTED!
        p0_mask = ids == 0
        self.assertTrue(np.any(p0_mask))
        V0, ids0 = V_base[p0_mask], ids[p0_mask]
        single_base = {k: v[p0_mask] for k, v in live_masks_f32.items()}
        single_base["scute_seam"] = np.linspace(0.30, 0.40, len(V0), dtype=np.float32)
        single_const = dict(single_base, scute_tone=np.full(len(V0), 0.45, dtype=np.float32))
        self.assertTrue(pbr.validate_chorus_masks(single_const, V=V0, osteoderm_ids=ids0)["ok"])
        x_ramp = ((V0[:, 0] - V0[:, 0].min()) / max(float(V0[:, 0].max() - V0[:, 0].min()), 1e-6)).astype(np.float32)
        single_ramp = dict(single_base, scute_tone=(0.30 + 0.40 * x_ramp).astype(np.float32))
        self.assertTrue(pbr.validate_chorus_masks(single_ramp, V=V0, osteoderm_ids=ids0)["ok"])
        multi_flat_tone = dict(live_masks_f32, scute_tone=np.full(n_v, 0.45, dtype=np.float32))
        self.assertFalse(pbr.validate_chorus_masks(multi_flat_tone, V=V_base, osteoderm_ids=ids)["ok"])

        # 6) Round-trip live 10-field B20 C13 scutes through shard_pack.
        with tempfile.TemporaryDirectory() as d:
            mesh = {
                "name": "b20_c13_plates", "shard": "carapace",
                "V": V_sculpted, "F": F,
                "attrs": {k: sp.field_spec(v, "POINT", "uint8") for k, v in packed_c13.items()},
            }
            c = sp.write_shards(d, [mesh])
            loaded_attrs = {k: v["data"] for k, v in sp.load_shards(d, c)[0]["attrs"].items()}
            self.assertTrue(pbr.validate_chorus_masks(loaded_attrs, V=V_base, osteoderm_ids=ids)["ok"])

    def test_chorus_masks_and_move_check_reject_non_finite_values(self):
        u = np.array([0.0, 0.25, 0.5, 0.75, 1.0], dtype=np.float64)
        v = np.array([-1.0, -0.5, 0.0, 0.5, 1.0], dtype=np.float64)
        ids = np.array([0, 0, 1, 1, 2], dtype=np.int32)
        # 1) NaN and Inf inputs to build_chorus_masks(pack_u8=True and pack_u8=False) MUST raise ValueError
        #    before uint8 casting (never silently turn NaN into 0 with RuntimeWarning).
        for bad_val in (np.nan, np.inf, -np.inf):
            u_bad = u.copy()
            u_bad[2] = bad_val
            v_bad = v.copy()
            v_bad[1] = bad_val
            opt_bad = np.array([0.0, bad_val, 0.5, 0.5, 1.0], dtype=np.float64)
            for pack_u8 in (True, False):
                with self.assertRaises(ValueError):
                    pbr.build_chorus_masks(u_bad, v, ids, pack_u8=pack_u8)
                with self.assertRaises(ValueError):
                    pbr.build_chorus_masks(u, v_bad, ids, pack_u8=pack_u8)
                for kw in ("plate_mask", "pore_mask", "bio_mask", "sac_skin_mask", "sac_mouth_mask"):
                    with self.assertRaises(ValueError):
                        pbr.build_chorus_masks(u, v, ids, pack_u8=pack_u8, **{kw: opt_bad})
            with self.assertRaises(ValueError):
                pbr.build_chorus_masks(u, v, ids, seam_width=bad_val, pack_u8=True)

        # 2) All-NaN or partial-NaN/Inf rebuild in check_chorus_translation_invariance MUST fail (never ok=True, metric=0.0).
        pts = np.column_stack([u, v, np.zeros_like(u)])
        good_masks = pbr.build_chorus_masks(u, v, ids, pack_u8=False)

        def _nan_after_move_builder(p):
            out = {k: arr.copy() for k, arr in good_masks.items()}
            if abs(float(p[0, 0]) - float(pts[0, 0])) > 1e-9:
                out["scute_ridge"] = np.full(len(p), np.nan, dtype=np.float32)
            return out

        mv_nan = pbr.check_chorus_translation_invariance(pts, _nan_after_move_builder)
        self.assertFalse(mv_nan["ok"], mv_nan)
        self.assertFalse(math.isfinite(mv_nan["metric"]))
        self.assertIn("scute_ridge", mv_nan["details"]["shifted_keys"])
        self.assertIn("scute_ridge", mv_nan["details"]["non_finite_keys"])
        val_nan = pbr.validate_chorus_masks(good_masks, V=pts, osteoderm_ids=ids, plate_builder=_nan_after_move_builder)
        self.assertFalse(val_nan["ok"], val_nan)

        def _inf_after_move_builder(p):
            out = {k: arr.copy() for k, arr in good_masks.items()}
            if abs(float(p[0, 0]) - float(pts[0, 0])) > 1e-9:
                out["scute_damp"][0] = np.inf
            return out

        mv_inf = pbr.check_chorus_translation_invariance(pts, _inf_after_move_builder)
        self.assertFalse(mv_inf["ok"], mv_inf)
        self.assertIn("scute_damp", mv_inf["details"]["shifted_keys"])

        def _nan_baseline_builder(p):
            out = {k: arr.copy() for k, arr in good_masks.items()}
            out["scute_ridge"] = np.full(len(p), np.nan, dtype=np.float32)
            return out

        mv_base_nan = pbr.check_chorus_translation_invariance(pts, _nan_baseline_builder)
        self.assertFalse(mv_base_nan["ok"], mv_base_nan)
        self.assertIn("scute_ridge", mv_base_nan["details"]["non_finite_keys"])

        # 3) Empty V or empty/zero deltas in check_chorus_translation_invariance MUST raise ValueError (never pass vacuously).
        with self.assertRaises(ValueError):
            pbr.check_chorus_translation_invariance(np.empty((0, 3), dtype=np.float64), lambda _p: good_masks)
        with self.assertRaises(ValueError):
            pbr.check_chorus_translation_invariance(pts, lambda _p: good_masks, deltas=())
        with self.assertRaises(ValueError):
            pbr.check_chorus_translation_invariance(pts, lambda _p: good_masks, deltas=(0.0,))


def _write_cross_python_bundle(bundle_dir):
    out_dir = Path(bundle_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    meshes = _make_cross_python_bundle_meshes()
    contract = sp.write_shards(out_dir / "shards", meshes, target_bytes=25_000, max_bytes=60_000)
    (out_dir / "contract.json").write_text(json.dumps(contract, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    loaded = sp.load_shards(out_dir / "shards", contract, dequantize=False)
    ref_arrays = {}
    for i, m in enumerate(loaded):
        ref_arrays[f"m{i}_V"] = m["V"]
        ref_arrays[f"m{i}_F"] = m["F"]
        ref_arrays[f"m{i}_material_index"] = m["material_index"]
        ref_arrays[f"m{i}_smooth"] = m["smooth"]
        ref_arrays[f"m{i}_sharp_edges"] = m["sharp_edges"]
        if "UV" in m:
            ref_arrays[f"m{i}_UV"] = m["UV"]["data"]
        if "N" in m:
            ref_arrays[f"m{i}_N"] = m["N"]["data"]
        for k, v in sorted(m["attrs"].items()):
            ref_arrays[f"m{i}_attr_{k}"] = v["data"]
    np.savez(out_dir / "reference_arrays.npz", **ref_arrays)
    print(f"WROTE bundle python={sys.version.split()[0]} numpy={np.__version__} arrays_sha256={contract['arrays_sha256']} shards={len(contract['shards'])}")


def _verify_cross_python_bundle(bundle_dir):
    out_dir = Path(bundle_dir)
    contract = json.loads((out_dir / "contract.json").read_text(encoding="utf-8"))
    ver = sp.verify_contract(out_dir / "shards", contract, max_bytes=60_000, check_file_hash=False)
    assert ver["ok"] and ver["arrays_sha256"] == contract["arrays_sha256"], ver
    loaded_q = sp.load_shards(out_dir / "shards", contract, max_bytes=60_000, dequantize=False, check_file_hash=False)
    loaded_f = sp.load_shards(out_dir / "shards", contract, max_bytes=60_000, dequantize=True, check_file_hash=False)
    with np.load(out_dir / "reference_arrays.npz", allow_pickle=False) as ref:
        for i, m in enumerate(loaded_q):
            np.testing.assert_array_equal(m["V"], ref[f"m{i}_V"])
            np.testing.assert_array_equal(m["F"], ref[f"m{i}_F"])
            np.testing.assert_array_equal(m["material_index"], ref[f"m{i}_material_index"])
            np.testing.assert_array_equal(m["smooth"], ref[f"m{i}_smooth"])
            np.testing.assert_array_equal(m["sharp_edges"], ref[f"m{i}_sharp_edges"])
            if "UV" in m:
                np.testing.assert_array_equal(m["UV"]["data"], ref[f"m{i}_UV"])
            if "N" in m:
                np.testing.assert_array_equal(m["N"]["data"], ref[f"m{i}_N"])
            for k, v in sorted(m["attrs"].items()):
                np.testing.assert_array_equal(v["data"], ref[f"m{i}_attr_{k}"])
    # Re-pack the decoded meshes (both dequantize=False and dequantize=True) under this runtime and verify bit-exact arrays_sha256!
    assert sp.canonical_arrays_sha256(loaded_f) == contract["arrays_sha256"], (
        f"Cross-Python dequantize=True canonical_arrays_sha256 mismatch"
    )
    with tempfile.TemporaryDirectory() as tmp, tempfile.TemporaryDirectory() as tmp_f:
        c_repack = sp.write_shards(tmp, loaded_q, target_bytes=25_000, max_bytes=60_000)
        assert c_repack["arrays_sha256"] == contract["arrays_sha256"], (
            f"Cross-Python repack (dequantize=False) arrays_sha256 mismatch: {c_repack['arrays_sha256']} != {contract['arrays_sha256']}"
        )
        c_repack_f = sp.write_shards(tmp_f, loaded_f, target_bytes=25_000, max_bytes=60_000)
        assert c_repack_f["arrays_sha256"] == contract["arrays_sha256"], (
            f"Cross-Python repack (dequantize=True) arrays_sha256 mismatch: {c_repack_f['arrays_sha256']} != {contract['arrays_sha256']}"
        )
    # Also rebuild C13 scutes + mirrored seam from scratch under this runtime and verify exact bit-for-bit parity.
    rebuilt = _make_cross_python_bundle_meshes()
    with tempfile.TemporaryDirectory() as tmp_a, tempfile.TemporaryDirectory() as tmp_b:
        c_orig_non_noise = sp.write_shards(tmp_a, loaded_q[1:], target_bytes=25_000, max_bytes=60_000)
        c_rebuilt_non_noise = sp.write_shards(tmp_b, rebuilt[1:], target_bytes=25_000, max_bytes=60_000)
        assert c_rebuilt_non_noise["arrays_sha256"] == c_orig_non_noise["arrays_sha256"], (
            "Cross-Python rebuild mismatch on C13 scutes + mirrored seam"
        )
    # Verify GA1 marble noise recomputation stays within floating-point libm tolerance across NumPy 1.26 / 2.5.
    np.testing.assert_allclose(rebuilt[0]["attrs"]["gw_tint"]["data"], loaded_q[0]["attrs"]["gw_tint"]["data"], atol=1e-5)
    np.testing.assert_allclose(rebuilt[0]["attrs"]["gw_glow"]["data"], loaded_q[0]["attrs"]["gw_glow"]["data"], atol=1e-5)
    # Check dequantized normals are unit finite vectors.
    for m in loaded_f:
        if "N" in m:
            lens = np.linalg.norm(m["N"]["data"].astype(np.float64), axis=1)
            np.testing.assert_allclose(lens, 1.0, atol=1e-5)
    print(f"PASS cross-python verify python={sys.version.split()[0]} numpy={np.__version__} arrays_sha256={ver['arrays_sha256']} meshes={len(loaded_q)}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(add_help=False)
    parser.add_argument("--write-bundle")
    parser.add_argument("--verify-bundle")
    known, rest = parser.parse_known_args()
    if known.write_bundle:
        _write_cross_python_bundle(known.write_bundle)
    elif known.verify_bundle:
        _verify_cross_python_bundle(known.verify_bundle)
    else:
        unittest.main(argv=[sys.argv[0]] + rest)
