"""Stage 3 Phase 0 pure-NumPy Layer 0 PBR-Geometry Coupling builders (zero bpy)."""

try:
    import numpy as np
except Exception:
    np = None

CROWN_HOLD_DEG = 22.0
CROWN_FREE_DEG = 72.0
CROWN_KEEP = 0.15

GLASSWRIGHT_TONES = {
    "amber": ((0.46, 0.12, 0.0), (1.0, 0.58, 0.10)),
    "violet": ((0.18, 0.01, 0.45), (0.66, 0.14, 1.0)),
    "green": ((0.01, 0.24, 0.04), (0.24, 0.82, 0.06)),
    "blue": ((0.01, 0.05, 0.38), (0.12, 0.48, 1.0)),
}

GLASSWRIGHT_ZONE_IDS = {
    "gw_pearl": 0, "gw_silver": 1, "gw_mosaic": 2, "gw_smoke": 3, "gw_lance": 4,
    "gw_crystal": 5, "gw_white_core": 6, "gw_reflector": 7, "gw_prism_lens": 8,
    "gw_beam": 9, "gw_light": 10,
}

GLASSWRIGHT_GLASS_ZONE_IDS = frozenset({
    GLASSWRIGHT_ZONE_IDS["gw_mosaic"],
    GLASSWRIGHT_ZONE_IDS["gw_smoke"],
    GLASSWRIGHT_ZONE_IDS["gw_crystal"],
    GLASSWRIGHT_ZONE_IDS["gw_prism_lens"],
})

# stack.py reads keep = 1.0 - gw_smooth on gw_pearl/gw_lance; never lock 1.0 across pearl ribbons.
GLASSWRIGHT_SMOOTH_BY_ZONE = {
    "gw_pearl": 0.0, "gw_crystal": 0.20, "gw_prism_lens": 0.25, "gw_mosaic": 0.35,
    "gw_smoke": 0.45, "gw_reflector": 0.65, "gw_silver": 0.85, "gw_lance": 1.0,
    "gw_white_core": 0.0, "gw_beam": 0.0, "gw_light": 0.0,
}

GRADED_GLASS_ALONG_CELL = 0.5
GRADED_GLASS_AROUND_CELL = 0.0

CHORUS_MASK_KEYS = (
    "scute_progress", "scute_ridge", "scute_tone", "scute_plate",
    "scute_seam", "scute_damp", "scute_pore",
    "scute_bio", "scute_sac_skin", "scute_sac_mouth",
)
CHORUS_WET_DAMP_THRESHOLD = 0.52
CHORUS_WET_SEAM_THRESHOLD = 0.32
CHORUS_WET_THRESHOLD = CHORUS_WET_DAMP_THRESHOLD


def _need_np():
    if np is None:
        raise RuntimeError("numpy is required for pbr_layer0 operations")
    return np


def _smoothstep(edge0, edge1, x):
    t = np.clip((x - edge0) / max(edge1 - edge0, 1e-12), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def _abs_corr(a, b):
    a, b = np.asarray(a, dtype=np.float64).ravel(), np.asarray(b, dtype=np.float64).ravel()
    if len(a) < 4 or len(a) != len(b):
        return 0.0
    da, db = a - a.mean(), b - b.mean()
    denom = float(np.linalg.norm(da) * np.linalg.norm(db))
    return abs(float(np.dot(da, db)) / denom) if denom > 1e-12 else 0.0


def crown_normals(
    V,
    N,
    *,
    pearl_mask,
    up=(0.0, 0.0, 1.0),
    object_matrix=None,
    hold_deg=CROWN_HOLD_DEG,
    free_deg=CROWN_FREE_DEG,
    keep=CROWN_KEEP,
):
    """Bank upward shading normals in object space toward ship +Z ONLY on explicitly tagged pearl loops."""
    _need_np()
    if pearl_mask is None:
        raise ValueError("crown_normals requires explicit pearl_mask (tagged pearl loops only)")
    nrm = np.asarray(N, dtype=np.float64).reshape(-1, 3)
    if V is not None and len(np.asarray(V).reshape(-1, 3)) != len(nrm):
        raise ValueError("V and N length mismatch")
    pmask = np.asarray(pearl_mask, dtype=np.bool_).ravel()
    if len(pmask) != len(nrm):
        raise ValueError(f"pearl_mask length {len(pmask)} != N length {len(nrm)}")
    if not np.all(np.isfinite(nrm)):
        raise ValueError("crown_normals received non-finite normals")
    nl = np.linalg.norm(nrm, axis=1, keepdims=True)
    if len(nrm) and np.any(nl <= 1e-12):
        raise ValueError("crown_normals received zero-length normal")
    nrm_unit = nrm / nl

    u = np.asarray(up, dtype=np.float64).reshape(3)
    if object_matrix is not None:
        mat = np.asarray(object_matrix, dtype=np.float64)
        if mat.shape not in ((3, 3), (4, 4)) or not np.all(np.isfinite(mat)):
            raise ValueError(f"object_matrix must be finite (3, 3) or (4, 4), got {mat.shape}")
        m3 = mat[:3, :3]
        if abs(float(np.linalg.det(m3))) <= 1e-12:
            raise ValueError("object_matrix 3x3 linear part is singular")
        # Ship up expressed in object space (matching tools/blender/kits/ithar/hull.py:251-254).
        u = np.linalg.solve(m3, u)
    u_len = float(np.linalg.norm(u))
    if u_len <= 1e-12:
        raise ValueError("up vector must be non-zero")
    u = u / u_len

    out = nrm_unit.copy()
    if np.any(pmask):
        sub = nrm_unit[pmask]
        cz = np.clip(sub @ u, -1.0, 1.0)
        tilt = np.degrees(np.arccos(cz))
        t = np.clip((tilt - hold_deg) / max(free_deg - hold_deg, 1e-9), 0.0, 1.0)
        k = keep + (1.0 - keep) * t * t * (3.0 - 2.0 * t)
        side = sub - cz[:, None] * u
        sl = np.linalg.norm(side, axis=1, keepdims=True)
        side = np.where(sl > 1e-9, side / np.maximum(sl, 1e-12), 0.0)
        ang = np.radians(tilt * k)[:, None]
        banked = np.where((tilt < free_deg)[:, None], np.cos(ang) * u + np.sin(ang) * side, sub)
        banked = banked / np.maximum(np.linalg.norm(banked, axis=1, keepdims=True), 1e-12)
        out[pmask] = banked
    return out.astype(np.float32)


def build_glasswright_fields(
    V,
    N=None,
    *,
    ribbon_u,
    ribbon_v,
    zones,
    leaf_palette=None,
    leaf_glow=None,
    leaf_alpha=None,
    tint_rgba=None,
    graded_glass_mask=None,
    gallery_mask=None,
    along_cell=None,
    around_cell=None,
    blown=None,
    knot=None,
    bank_crowns=False,
    pearl_loop_mask=None,
    object_matrix=None,
    compact=False,
):
    """Build Glasswrights Layer 0 PBR fields matching tools/blender/kits/ithar/stack.py and GA1 glazing."""
    _need_np()
    verts = np.asarray(V, dtype=np.float32).reshape(-1, 3)
    m = len(verts)
    u = np.clip(np.asarray(ribbon_u, dtype=np.float32).ravel(), 0.0, 1.0)
    v = np.clip(np.asarray(ribbon_v, dtype=np.float32).ravel(), -1.0, 1.0)
    if len(u) != m or len(v) != m or len(zones) != m:
        raise ValueError("ribbon_u, ribbon_v, and zones must match vertex count")
    lut = np.empty(len(GLASSWRIGHT_ZONE_IDS), dtype=np.float32)
    for zname, zid in GLASSWRIGHT_ZONE_IDS.items():
        lut[zid] = GLASSWRIGHT_SMOOTH_BY_ZONE[zname]
    z_arr = np.asarray(zones)
    if np.issubdtype(z_arr.dtype, np.integer):
        if len(z_arr) and (int(z_arr.min()) < 0 or int(z_arr.max()) >= len(lut)):
            raise ValueError("Unknown Glasswrights integer zone id")
        zone_ids = z_arr.astype(np.uint8)
    else:
        zone_ids = np.array([GLASSWRIGHT_ZONE_IDS[str(z)] for z in zones], dtype=np.uint8)
    smooth = lut[zone_ids]

    lattice = np.zeros(m, dtype=np.float32)
    gal = np.zeros(m, dtype=np.bool_) if gallery_mask is None else np.asarray(gallery_mask, dtype=np.bool_).ravel()
    if len(gal) != m:
        raise ValueError("gallery_mask length mismatch")
    grd = np.zeros(m, dtype=np.bool_) if graded_glass_mask is None else np.asarray(graded_glass_mask, dtype=np.bool_).ravel()
    if len(grd) != m:
        raise ValueError("graded_glass_mask length mismatch")
    if np.any(grd & gal):
        raise ValueError("graded_glass_mask overlaps gallery_mask (galleries require gw_lattice == 0)")
    lattice[grd] = 1.0

    fdtype = np.float16 if compact else np.float32
    out = {
        "gw_along": u.astype(fdtype),
        "gw_across": v.astype(fdtype),
        "gw_smooth": smooth.astype(fdtype),
        "gw_lattice": lattice.astype(fdtype),
        "gw_zone": zone_ids,
    }

    if along_cell is not None or around_cell is not None or np.any(grd):
        ac = np.full(m, GRADED_GLASS_ALONG_CELL, dtype=np.float32) if along_cell is None else np.asarray(along_cell, dtype=np.float32).ravel()
        rc = np.full(m, GRADED_GLASS_AROUND_CELL, dtype=np.float32) if around_cell is None else np.asarray(around_cell, dtype=np.float32).ravel()
        if len(ac) != m or len(rc) != m:
            raise ValueError("along_cell and around_cell must match vertex count")
        if np.any(grd):
            ac = np.where(grd, GRADED_GLASS_ALONG_CELL, ac)
            rc = np.where(grd, GRADED_GLASS_AROUND_CELL, rc)
        out["gw_along_cell"] = ac.astype(np.float32)
        out["gw_around_cell"] = rc.astype(np.float32)

    if blown is not None:
        b_arr = np.broadcast_to(np.asarray(blown, dtype=np.float32), (m,)).copy()
        out["gw_blown"] = np.clip(b_arr, 0.0, 1.0).astype(fdtype)

    if knot is not None:
        k_arr = np.broadcast_to(np.asarray(knot, dtype=np.float32), (m,)).copy()
        out["gw_knot"] = np.clip(k_arr, 0.0, 1.0).astype(fdtype)

    if N is not None:
        if bank_crowns:
            if pearl_loop_mask is None:
                raise ValueError("bank_crowns=True requires explicit pearl_loop_mask (tagged pearl loops only)")
            out["gw_normals"] = crown_normals(verts, N, pearl_mask=pearl_loop_mask, object_matrix=object_matrix)
        else:
            out["gw_normals"] = np.asarray(N, dtype=np.float32).reshape(-1, 3)

    if tint_rgba is not None:
        rgba = np.asarray(tint_rgba, dtype=np.float32)
        if rgba.ndim != 2 or rgba.shape != (m, 4):
            raise ValueError(f"gw_tint must be linear RGBA shape ({m}, 4), got {rgba.shape}")
        out["gw_tint"] = rgba
        if leaf_glow is not None:
            glow = np.clip(np.asarray(leaf_glow, dtype=np.float32).ravel(), 0.0, 1.0)
            if len(glow) != m:
                raise ValueError("leaf_glow must match vertex count")
            out["gw_glow"] = glow.astype(fdtype)
    elif leaf_palette is not None and leaf_glow is not None:
        glow = np.clip(np.asarray(leaf_glow, dtype=np.float32).ravel(), 0.0, 1.0)
        if len(leaf_palette) != m or len(glow) != m:
            raise ValueError("leaf_palette and leaf_glow must match vertex count")
        alpha = np.ones(m, dtype=np.float32) if leaf_alpha is None else np.clip(np.asarray(leaf_alpha, dtype=np.float32).ravel(), 0.0, 1.0)
        if len(alpha) != m:
            raise ValueError("leaf_alpha must match vertex count")
        tint = np.empty((m, 4), dtype=np.float32)
        for i, pal in enumerate(leaf_palette):
            deep, hot = GLASSWRIGHT_TONES[str(pal)]
            g = float(glow[i]) ** 1.5
            tint[i] = (
                deep[0] + (hot[0] - deep[0]) * g,
                deep[1] + (hot[1] - deep[1]) * g,
                deep[2] + (hot[2] - deep[2]) * g,
                float(alpha[i]),
            )
        # Keep gw_tint strictly linear RGBA float32 (4-channel, never RGB or float16).
        out["gw_tint"] = tint
        out["gw_glow"] = glow.astype(fdtype)
    return out


pack_glasswright_fields = build_glasswright_fields


def validate_glasswright_fields(fields, V=None, *, gallery_mask=None, graded_glass_mask=None):
    """Validate Glasswrights Layer 0 fields against ithar/stack.py and GA1 glazing rules."""
    _need_np()
    errors = [f"missing required field {k}" for k in ("gw_along", "gw_across", "gw_smooth", "gw_lattice", "gw_zone") if k not in fields]
    if errors:
        return {"ok": False, "metric": len(errors), "limit": 0, "details": {"errors": errors}}
    along = np.asarray(fields["gw_along"], dtype=np.float64).ravel()
    across = np.asarray(fields["gw_across"], dtype=np.float64).ravel()
    smooth = np.asarray(fields["gw_smooth"], dtype=np.float64).ravel()
    lattice = np.asarray(fields["gw_lattice"], dtype=np.float64).ravel()
    zone = np.asarray(fields["gw_zone"], dtype=np.int64).ravel()
    n = len(zone)
    if not (len(along) == len(across) == len(smooth) == len(lattice) == n):
        errors.append("mismatched field lengths across core Glasswrights attributes")
    if not all(np.all(np.isfinite(a)) for a in (along, across, smooth, lattice)):
        errors.append("non-finite attribute values")
    if len(along) and (along.min() < -1e-4 or along.max() > 1.0 + 1e-4):
        errors.append("gw_along outside [0.0, 1.0]")
    if len(across) and (across.min() < -1.0 - 1e-4 or across.max() > 1.0 + 1e-4):
        errors.append("gw_across outside [-1.0, 1.0]")
    if len(smooth) and (smooth.min() < -1e-4 or smooth.max() > 1.0 + 1e-4):
        errors.append("gw_smooth outside [0.0, 1.0]")
    if len(lattice) and (lattice.min() < -1e-4 or lattice.max() > 1.0 + 1e-4):
        errors.append("gw_lattice outside [0.0, 1.0]")

    valid_ids = set(GLASSWRIGHT_ZONE_IDS.values())
    if any(int(z) not in valid_ids for z in np.unique(zone)):
        errors.append("unknown gw_zone index")

    # Apply smooth and width-span checks strictly to pearl-ribbon vertices so lance-only meshes pass cleanly.
    pearl_mask = zone == GLASSWRIGHT_ZONE_IDS["gw_pearl"]
    n_pearl = int(np.sum(pearl_mask))
    if n_pearl > 0:
        p_across = across[pearl_mask]
        p_smooth = smooth[pearl_mask]
        if n_pearl >= 4 and (p_across.min() > -0.25 or p_across.max() < 0.25):
            errors.append("gw_across on pearl ribbons does not span signed [-1, +1] ribbon width")
        if V is not None and n_pearl >= 4:
            pts = np.asarray(V, dtype=np.float64).reshape(-1, 3)
            if len(pts) != n:
                errors.append("V length mismatch with Glasswrights fields")
            else:
                p_pts = pts[pearl_mask]
                polar_abs = np.arctan2(p_pts[:, 2], np.abs(p_pts[:, 1]) + 1e-12) / np.pi
                polar_raw = np.arctan2(p_pts[:, 2], p_pts[:, 1]) / np.pi
                if max(_abs_corr(p_across, polar_abs), _abs_corr(p_across, polar_raw)) > 0.96:
                    errors.append("gw_across on pearl ribbons matches fake global polar angle instead of per-ribbon coordinate")
        if float(p_smooth.max()) > 0.05:
            errors.append("gw_pearl vertices have gw_smooth > 0.05 (kills silver lines and streaks)")
        if len(np.unique(zone)) > 1 and float(np.ptp(smooth)) < 0.05:
            errors.append("gw_smooth fails to vary across distinct material zones")

    # Gallery keep-out: gw_lattice must always be 0.0 in galleries.
    gal = None
    if gallery_mask is not None:
        gal = np.asarray(gallery_mask, dtype=np.bool_).ravel()
        if len(gal) != n:
            errors.append("gallery_mask length mismatch")
        elif np.any(gal) and float(np.max(np.abs(lattice[gal]))) > 1e-5:
            errors.append("gw_lattice must be 0.0 in launch galleries")

    # Graded glass (I16 prism grading): ithar_GA1.py sets gw_lattice = np.ones(n) across the entire
    # mixed-weave object (not just gw_mosaic vertices, so shared pearl/mosaic boundaries do not interpolate
    # down to 0 and dim the prism grade), paired with constant (0.5, 0.0) cell coordinates so ithar/stack.py
    # never prints a second silver grid. Galleries (gallery_mask) stay strictly 0, and objects with no glass
    # zones may not carry gw_lattice > 0.
    nonzero_lat = lattice > 1e-5
    if np.any(nonzero_lat):
        if graded_glass_mask is not None:
            grd = np.asarray(graded_glass_mask, dtype=np.bool_).ravel()
            if len(grd) != n:
                errors.append("graded_glass_mask length mismatch")
            elif np.any(nonzero_lat & ~grd):
                errors.append("gw_lattice > 0 outside declared graded_glass_mask")
        glass_ok = np.isin(zone, list(GLASSWRIGHT_GLASS_ZONE_IDS))
        if not np.any(glass_ok):
            errors.append("gw_lattice > 0 on object with no glass zones (only objects carrying graded glass may set gw_lattice > 0)")
        if "gw_along_cell" not in fields or "gw_around_cell" not in fields:
            errors.append("gw_lattice > 0 on graded glass requires constant gw_along_cell=0.5 and gw_around_cell=0.0")
        else:
            ac = np.asarray(fields["gw_along_cell"], dtype=np.float64).ravel()
            rc = np.asarray(fields["gw_around_cell"], dtype=np.float64).ravel()
            if len(ac) != n or len(rc) != n or not (np.all(np.isfinite(ac)) and np.all(np.isfinite(rc))):
                errors.append("gw_along_cell / gw_around_cell length or finiteness error")
            else:
                if float(np.max(np.abs(ac[nonzero_lat] - GRADED_GLASS_ALONG_CELL))) > 1e-5:
                    errors.append("gw_along_cell must stay constant 0.5 on graded glass where gw_lattice > 0")
                if float(np.max(np.abs(rc[nonzero_lat] - GRADED_GLASS_AROUND_CELL))) > 1e-5:
                    errors.append("gw_around_cell must stay constant 0.0 on graded glass where gw_lattice > 0")

    for opt in ("gw_blown", "gw_knot", "gw_glow"):
        if opt in fields:
            arr = np.asarray(fields[opt], dtype=np.float64).ravel()
            if len(arr) != n or not np.all(np.isfinite(arr)):
                errors.append(f"{opt} length mismatch or non-finite values")
            elif len(arr) and (float(arr.min()) < -1e-4 or float(arr.max()) > 1.0 + 1e-4):
                errors.append(f"{opt} outside [0.0, 1.0]")

    if "gw_tint" in fields:
        tint = np.asarray(fields["gw_tint"])
        if tint.ndim != 2 or tint.shape != (n, 4):
            errors.append(f"gw_tint must be linear RGBA shape ({n}, 4), got {tint.shape}")
        elif not np.all(np.isfinite(tint)):
            errors.append("gw_tint contains non-finite values")
        elif tint.dtype != np.float32:
            errors.append(f"gw_tint must be float32 linear RGBA, got {tint.dtype}")
        elif len(tint) and (float(tint.min()) < -1e-4 or float(tint[:, 3].max()) > 1.0 + 1e-4):
            errors.append("gw_tint RGBA channels out of valid range")

    return {"ok": len(errors) == 0, "metric": len(errors), "limit": 0, "details": {"errors": errors}}


def _osteoderm_tone(ids):
    arr = np.asarray(ids, dtype=np.int64).ravel()
    h = (arr.astype(np.uint32) ^ np.uint32(0x9E3779B9)) * np.uint32(0x85EBCA6B)
    h = (h ^ (h >> np.uint32(13))) * np.uint32(0xC2B2AE35)
    h = h ^ (h >> np.uint32(16))
    frac = (h & np.uint32(0xFFFF)).astype(np.float64) / 65535.0
    return np.where(arr >= 0, 0.18 + 0.70 * frac, 0.50).astype(np.float32)


def build_chorus_masks(
    local_u,
    local_v,
    osteoderm_ids,
    *,
    plate_mask=None,
    pore_mask=None,
    bio_mask=None,
    sac_skin_mask=None,
    sac_mouth_mask=None,
    seam_width=0.22,
    pack_u8=True,
):
    """Build all 10 per-osteoderm Chorus Layer 0 PBR masks matching tools/blender/kits/chorus/stack.py."""
    _need_np()
    # Validate all inputs for finiteness BEFORE clipping or uint8 casting so NaN/Inf is never hidden.
    seam_width_f = float(seam_width)
    if not np.isfinite(seam_width_f) or seam_width_f <= 0.0:
        raise ValueError(f"build_chorus_masks: seam_width must be finite and > 0, got {seam_width!r}")
    raw_u = np.asarray(local_u, dtype=np.float64).ravel()
    raw_v = np.asarray(local_v, dtype=np.float64).ravel()
    if not np.all(np.isfinite(raw_u)):
        raise ValueError("build_chorus_masks: local_u contains non-finite (NaN/Inf) values")
    if not np.all(np.isfinite(raw_v)):
        raise ValueError("build_chorus_masks: local_v contains non-finite (NaN/Inf) values")
    raw_ids = np.asarray(osteoderm_ids).ravel()
    if np.issubdtype(raw_ids.dtype, np.bool_) or (raw_ids.size > 0 and not np.issubdtype(raw_ids.dtype, np.integer)):
        raise ValueError(f"build_chorus_masks: osteoderm_ids must be integers, got dtype {raw_ids.dtype}")
    ids = raw_ids.astype(np.int32, copy=False)
    m = len(raw_u)
    if len(raw_v) != m or len(ids) != m:
        raise ValueError("local_u, local_v, and osteoderm_ids must have equal length")

    # Compute intermediate masks in float64 for NumPy 1.26 / 2.x (NEP 50) cross-version bit parity.
    u = np.clip(raw_u, 0.0, 1.0)
    v = np.clip(raw_v, -1.0, 1.0)

    def _opt_mask(val, default, label):
        if val is None:
            return default
        arr = np.broadcast_to(np.asarray(val, dtype=np.float64), (m,)).copy()
        if not np.all(np.isfinite(arr)):
            raise ValueError(f"build_chorus_masks: {label} contains non-finite (NaN/Inf) values")
        return np.clip(arr, 0.0, 1.0)

    plate = (ids >= 0).astype(np.float64) if plate_mask is None else _opt_mask(plate_mask, None, "plate_mask")
    pore = _opt_mask(pore_mask, np.zeros(m, dtype=np.float64), "pore_mask")
    keel = np.exp(-((v / 0.35) ** 2)) * np.clip(u / 0.30, 0.0, 1.0)
    ridge = np.clip(np.maximum(keel, 0.85 * _smoothstep(0.84, 0.99, u)) * plate, 0.0, 1.0)
    root_trough = 1.0 - _smoothstep(0.0, seam_width_f, u)
    edge_trough = _smoothstep(1.0 - seam_width_f, 1.0, np.abs(v))
    seam = np.clip(np.maximum(root_trough, 0.70 * edge_trough) * plate + (1.0 - plate) * 0.15, 0.0, 1.0)
    damp = np.clip(0.12 + 0.78 * np.maximum(seam, pore), 0.0, 1.0)
    bio = _opt_mask(bio_mask, np.zeros(m, dtype=np.float64), "bio_mask")
    sac_skin = _opt_mask(sac_skin_mask, np.zeros(m, dtype=np.float64), "sac_skin_mask")
    sac_mouth = _opt_mask(sac_mouth_mask, np.zeros(m, dtype=np.float64), "sac_mouth_mask")

    raw = {
        "scute_progress": u.astype(np.float32),
        "scute_ridge": ridge.astype(np.float32),
        "scute_tone": _osteoderm_tone(ids),
        "scute_plate": plate.astype(np.float32),
        "scute_seam": seam.astype(np.float32),
        "scute_damp": damp.astype(np.float32),
        "scute_pore": pore.astype(np.float32),
        "scute_bio": bio.astype(np.float32),
        "scute_sac_skin": sac_skin.astype(np.float32),
        "scute_sac_mouth": sac_mouth.astype(np.float32),
    }
    for k, arr in raw.items():
        if not np.all(np.isfinite(arr)):
            raise ValueError(f"build_chorus_masks: computed mask {k!r} contains non-finite values")
    if not pack_u8:
        return raw
    return {k: np.round(np.clip(arr.astype(np.float64), 0.0, 1.0) * 255.0).astype(np.uint8) for k, arr in raw.items()}


pack_chorus_masks = build_chorus_masks


def unpack_chorus_masks(packed):
    """Unpack uint8 (0..255) Chorus PBR masks into float32 [0.0, 1.0]."""
    _need_np()
    out = {}
    for k, a in packed.items():
        arr = np.asarray(a)
        out[k] = (arr.astype(np.float32) / 255.0) if arr.dtype == np.uint8 else arr.astype(np.float32)
    return out


def check_chorus_translation_invariance(V, plate_builder, *, deltas=(0.37, -0.73), tol=1e-4, keys=CHORUS_MASK_KEYS):
    """Slide a Chorus plate along X by delta, rebuild via plate_builder, and verify local fields do not change."""
    _need_np()
    tol_f = float(tol)
    if not np.isfinite(tol_f) or tol_f < 0.0:
        raise ValueError(f"check_chorus_translation_invariance: tol must be finite and >= 0, got {tol!r}")
    pts = np.asarray(V, dtype=np.float64).reshape(-1, 3)
    if not np.all(np.isfinite(pts)):
        raise ValueError("check_chorus_translation_invariance: V contains non-finite (NaN/Inf) coordinates")
    if len(pts) == 0:
        raise ValueError("check_chorus_translation_invariance: V is empty (refusing vacuous pass)")
    delta_list = [float(dx) for dx in deltas]
    if len(delta_list) == 0:
        raise ValueError("check_chorus_translation_invariance: deltas cannot be empty (refusing vacuous pass)")
    if not all(np.isfinite(dx) for dx in delta_list):
        raise ValueError("check_chorus_translation_invariance: deltas must be finite numbers")
    if not any(abs(dx) > 0.0 for dx in delta_list):
        raise ValueError("check_chorus_translation_invariance: deltas must include a non-zero shift")
    key_list = list(keys)
    if len(key_list) == 0:
        raise ValueError("check_chorus_translation_invariance: keys cannot be empty (refusing vacuous pass)")
    base = unpack_chorus_masks(plate_builder(pts.copy()))
    missing = [k for k in key_list if k not in base]
    if missing:
        return {
            "ok": False, "metric": float("inf"), "limit": tol_f,
            "details": {"errors": [f"plate_builder missing required mask {k}" for k in missing]},
        }
    non_finite_base = [
        k for k in key_list if not np.all(np.isfinite(np.asarray(base[k], dtype=np.float64)))
    ]
    if non_finite_base:
        return {
            "ok": False, "metric": float("inf"), "limit": tol_f,
            "details": {
                "deltas": list(delta_list),
                "shifted_keys": sorted(non_finite_base),
                "non_finite_keys": sorted(non_finite_base),
                "errors": [f"baseline mask {k} contains non-finite values" for k in sorted(non_finite_base)],
            },
        }
    max_diff = 0.0
    shifted = {}
    non_finite = set()
    for dx in delta_list:
        moved_pts = pts.copy()
        moved_pts[:, 0] += dx
        moved = unpack_chorus_masks(plate_builder(moved_pts))
        for k in key_list:
            if k not in moved:
                shifted[k] = float("inf")
                max_diff = float("inf")
                continue
            a_base = np.asarray(base[k], dtype=np.float64)
            a_moved = np.asarray(moved[k], dtype=np.float64)
            if a_moved.shape != a_base.shape:
                shifted[k] = float("inf")
                max_diff = float("inf")
                continue
            if not np.all(np.isfinite(a_moved)):
                non_finite.add(k)
                shifted[k] = float("inf")
                max_diff = float("inf")
                continue
            d = float(np.max(np.abs(a_moved - a_base)))
            if not np.isfinite(d):
                non_finite.add(k)
                shifted[k] = float("inf")
                max_diff = float("inf")
                continue
            if d > max_diff:
                max_diff = d
            if d > tol_f:
                shifted[k] = max(shifted.get(k, 0.0), d)
    details = {"deltas": list(delta_list), "shifted_keys": sorted(shifted.keys()), "key_max_diffs": shifted}
    if non_finite:
        details["non_finite_keys"] = sorted(non_finite)
        details["errors"] = [f"moved mask {k} contains non-finite values" for k in sorted(non_finite)]
    return {
        "ok": len(shifted) == 0 and len(non_finite) == 0 and np.isfinite(max_diff) and max_diff <= tol_f,
        "metric": float(max_diff),
        "limit": tol_f,
        "details": details,
    }


def validate_chorus_masks(
    masks,
    V=None,
    *,
    osteoderm_ids=None,
    plate_builder=None,
    wet_damp_threshold=CHORUS_WET_DAMP_THRESHOLD,
    wet_seam_threshold=CHORUS_WET_SEAM_THRESHOLD,
    wet_threshold=None,
    move_deltas=(0.37, -0.73),
    move_tol=1e-4,
):
    """Validate all 10 Chorus Layer 0 PBR masks, seam-or-damp wetness, plate-level tone, and X translation invariance."""
    _need_np()
    if wet_threshold is not None:
        wet_damp_threshold = float(wet_threshold)
    errors = [f"missing required mask {k}" for k in CHORUS_MASK_KEYS if k not in masks]
    if errors:
        return {"ok": False, "metric": len(errors), "limit": 0, "details": {"errors": errors}}

    u = unpack_chorus_masks({k: masks[k] for k in CHORUS_MASK_KEYS})
    lengths = {len(arr.ravel()) for arr in u.values()}
    if len(lengths) > 1:
        errors.append("mismatched lengths across the 10 Chorus mask fields")
    n = len(u["scute_progress"].ravel())

    for k, arr in u.items():
        flat = arr.ravel()
        if not np.all(np.isfinite(flat)):
            errors.append(f"{k} contains non-finite values")
        elif len(flat) and (float(flat.min()) < -1e-4 or float(flat.max()) > 1.0 + 1e-4):
            errors.append(f"{k} outside [0.0, 1.0]")

    damp = u["scute_damp"].ravel()
    seam = u["scute_seam"].ravel()
    seam_max = float(seam.max()) if n > 0 else 0.0
    seam_ptp = float(np.ptp(seam)) if n > 0 else 0.0
    damp_max = float(damp.max()) if n > 0 else 0.0
    damp_ptp = float(np.ptp(damp)) if n > 0 else 0.0
    seam_wet = bool(n > 0 and seam_max > wet_seam_threshold)
    damp_wet = bool(n > 0 and damp_max > wet_damp_threshold)
    if n > 0 and not (seam_wet or damp_wet):
        errors.append(
            f"no active wetness: need scute_seam > {wet_seam_threshold:.2f} "
            f"(max={seam_max:.3f}) OR scute_damp > {wet_damp_threshold:.2f} (max={damp_max:.3f})"
        )

    # Allow constant tone or an X ramp on a single plate; judge variation across multiple plates only.
    if osteoderm_ids is not None:
        ids = np.asarray(osteoderm_ids, dtype=np.int64).ravel()
        if len(ids) != n:
            errors.append("osteoderm_ids length mismatch with Chorus masks")
        else:
            unique_plates = [int(pid) for pid in np.unique(ids) if int(pid) >= 0]
            if len(unique_plates) >= 2:
                tone = u["scute_tone"].ravel()
                means = np.array([float(tone[ids == pid].mean()) for pid in unique_plates], dtype=np.float64)
                if float(np.ptp(means)) < 0.05:
                    errors.append("scute_tone has no tonal variation across distinct plates")

    move_report = None
    if plate_builder is not None:
        if V is None:
            errors.append("V is required when plate_builder translation-invariance check is requested")
        else:
            move_report = check_chorus_translation_invariance(V, plate_builder, deltas=move_deltas, tol=move_tol)
            if not move_report["ok"]:
                shifted = move_report["details"].get("shifted_keys", [])
                errors.append(
                    f"Chorus fields are not X-translation invariant (world-X wave/ramp leak in {shifted}, "
                    f"max_diff={move_report['metric']:.4f})"
                )

    details = {
        "errors": errors,
        "seam_max": seam_max,
        "seam_ptp": seam_ptp,
        "damp_max": damp_max,
        "damp_ptp": damp_ptp,
        "seam_wet": seam_wet,
        "damp_wet": damp_wet,
    }
    if move_report is not None:
        details["move_test"] = move_report
    return {"ok": len(errors) == 0, "metric": len(errors), "limit": 0, "details": details}
