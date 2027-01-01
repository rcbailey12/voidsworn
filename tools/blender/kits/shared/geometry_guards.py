"""Stage 3 Phase 0 pure-NumPy mathematical craft guards (zero bpy, numpy-optional import)."""

try:
    import numpy as np
except Exception:
    np = None

_PAIR_CHUNK = 8192


def _need_np():
    if np is None:
        raise RuntimeError("numpy is required for geometry_guards checks")
    return np


def _result(ok, metric, limit, **details):
    return {"ok": bool(ok), "metric": metric, "limit": limit, "details": details}


def _validate_finite_scalar(val, label, *, min_val=None, strict_min=False):
    try:
        num = float(val)
    except (TypeError, ValueError) as exc:
        raise ValueError(f"{label} must be a finite number, got {val!r}") from exc
    if not np.isfinite(num):
        raise ValueError(f"{label} must be finite, got {val!r}")
    if min_val is not None:
        if strict_min and num <= min_val:
            raise ValueError(f"{label} must be > {min_val}, got {num}")
        if not strict_min and num < min_val:
            raise ValueError(f"{label} must be >= {min_val}, got {num}")
    return num


def _validate_vertices(V, label="V"):
    raw = np.asarray(V)
    if np.issubdtype(raw.dtype, np.bool_):
        raise ValueError(f"Expected numeric {label}, got bool")
    if raw.size == 0:
        if (raw.ndim == 2 and raw.shape[1] == 3) or raw.ndim == 1:
            return np.empty((0, 3), dtype=np.float64)
        raise ValueError(f"Expected finite {label} shape (N, 3), got {raw.shape}")
    if not (np.issubdtype(raw.dtype, np.floating) or np.issubdtype(raw.dtype, np.integer)):
        raise ValueError(f"Expected numeric {label}, got dtype {raw.dtype}")
    arr = raw.astype(np.float64, copy=False)
    if arr.ndim != 2 or arr.shape[1] != 3:
        raise ValueError(f"Expected finite {label} shape (N, 3), got {arr.shape}")
    if not np.all(np.isfinite(arr)):
        raise ValueError(f"{label} contains non-finite (NaN or Inf) coordinates")
    return arr


def _validate_index_array(F, n_verts, *, cols=3, label="F"):
    raw = np.asarray(F)
    if np.issubdtype(raw.dtype, np.bool_):
        raise ValueError(f"Expected integer {label} indices, got bool")
    if raw.size == 0:
        if (raw.ndim == 2 and raw.shape[1] == cols) or raw.ndim == 1:
            return np.empty((0, cols), dtype=np.int64)
        raise ValueError(f"Expected {label} shape (M, {cols}), got {raw.shape}")
    if not np.issubdtype(raw.dtype, np.integer):
        raise ValueError(f"Expected integer {label} indices, got dtype {raw.dtype}")
    arr = raw.astype(np.int64, copy=False)
    if arr.ndim != 2 or arr.shape[1] != cols:
        raise ValueError(f"Expected {label} shape (M, {cols}), got {arr.shape}")
    if int(arr.min()) < 0 or int(arr.max()) >= int(n_verts):
        raise ValueError(f"{label} indices out of range [0, {n_verts})")
    return arr


def _tri_normals(V, F):
    v0, v1, v2 = V[F[:, 0]], V[F[:, 1]], V[F[:, 2]]
    e1 = v1 - v0
    e2 = v2 - v0
    lmax = np.maximum(
        np.maximum(np.linalg.norm(e1, axis=1), np.linalg.norm(e2, axis=1)),
        np.linalg.norm(v2 - v1, axis=1),
    )
    safe_l = np.where(lmax > 0.0, lmax, 1.0)
    cross_n = np.cross(e1 / safe_l[:, None], e2 / safe_l[:, None])
    lens_n = np.linalg.norm(cross_n, axis=1)
    valid = (lmax > 0.0) & (lens_n > 1e-12)
    safe_n = np.where(valid, lens_n, 1.0)
    normals = np.where(valid[:, None], cross_n / safe_n[:, None], 0.0)
    return normals, 0.5 * lens_n, valid


def _require_face_scope(n_faces, *, face_mask=None, tag=None, face_tags=None, caller="check", item_name="faces"):
    if face_mask is not None:
        mask = np.asarray(face_mask)
        if mask.dtype == np.bool_:
            if mask.ndim != 1 or len(mask) != n_faces:
                raise ValueError(f"{caller}: boolean face_mask length {mask.shape} != {item_name} count {n_faces}")
            idx = np.flatnonzero(mask)
        elif np.issubdtype(mask.dtype, np.integer):
            idx = mask.ravel().astype(np.int64)
            if len(idx) and (int(idx.min()) < 0 or int(idx.max()) >= n_faces):
                raise ValueError(f"{caller}: face_mask index out of range for {n_faces} {item_name}")
        else:
            raise ValueError(f"{caller}: face_mask must be boolean or integer indices")
        if len(idx) == 0:
            raise ValueError(f"{caller}: face_mask selected 0 {item_name} (refusing vacuous pass)")
        return idx, {"scope": "face_mask", "tag": tag}
    if tag is not None:
        if isinstance(tag, str) and not tag.strip():
            raise ValueError(f"{caller}: tag must be non-empty")
        if face_tags is not None:
            tags = np.asarray(face_tags)
            if tags.ndim != 1 or len(tags) != n_faces:
                raise ValueError(f"{caller}: face_tags length {tags.shape} != {item_name} count {n_faces}")
            idx = np.flatnonzero(tags == tag)
            if len(idx) == 0:
                raise ValueError(f"{caller}: tag {tag!r} matched 0 {item_name} in face_tags (refusing vacuous pass)")
            return idx, {"scope": "face_tags", "tag": str(tag)}
        if n_faces == 0:
            raise ValueError(f"{caller}: tag {tag!r} has 0 {item_name} to check (refusing vacuous pass)")
        return np.arange(n_faces, dtype=np.int64), {"scope": "tagged_surface", "tag": str(tag)}
    raise ValueError(f"{caller}: explicit face_mask or tag is required (no silent whole-ship default)")


def check_aspect_ratios(V, F, max_ar=30.0, warn_ar=15.0):
    """Check triangle aspect ratios (longest_edge / shortest_altitude); warn >= warn_ar, reject >= max_ar."""
    _need_np()
    max_ar = _validate_finite_scalar(max_ar, "max_ar", min_val=0.0, strict_min=True)
    warn_ar = _validate_finite_scalar(warn_ar, "warn_ar", min_val=0.0, strict_min=True)
    effective_warn_ar = min(warn_ar, max_ar)
    V = _validate_vertices(V, "V")
    F = _validate_index_array(F, len(V), cols=3, label="F")
    if len(F) == 0:
        raise ValueError("check_aspect_ratios: F has 0 faces (refusing vacuous pass)")
    p0, p1, p2 = V[F[:, 0]], V[F[:, 1]], V[F[:, 2]]
    e1, e2, e3 = p1 - p0, p2 - p0, p2 - p1
    lmax = np.maximum(np.maximum(np.linalg.norm(e1, axis=1), np.linalg.norm(e3, axis=1)), np.linalg.norm(e2, axis=1))
    safe_l = np.where(lmax > 0.0, lmax, 1.0)
    rel_area = 0.5 * np.linalg.norm(np.cross(e1 / safe_l[:, None], e2 / safe_l[:, None]), axis=1)
    degen = (lmax <= 0.0) | (rel_area <= 1e-12) | (~np.isfinite(lmax)) | (~np.isfinite(rel_area))
    ar = np.where(degen, np.inf, 1.0 / np.where(degen, 1.0, 2.0 * rel_area))
    fail_mask = degen | (ar >= max_ar)
    warn_mask = (~fail_mask) & (ar >= effective_warn_ar)
    bad_indices = np.flatnonzero(fail_mask).astype(int).tolist()
    warn_indices = np.flatnonzero(warn_mask).astype(int).tolist()
    fail_n = len(bad_indices)
    warn_n = len(warn_indices)
    worst_ar = float(np.max(ar))
    warnings_list = []
    if warn_n > 0:
        warnings_list.append(
            f"aspect_ratio: {warn_n} triangle(s) in [{effective_warn_ar:g}, {max_ar:g}) (worst {worst_ar:.2f})"
        )
    res = _result(
        fail_n == 0 and not np.any(degen), worst_ar, max_ar,
        max_ar=max_ar,
        worst_ar=worst_ar,
        warn_ar=effective_warn_ar,
        warn_count=warn_n,
        warn_indices=warn_indices,
        warnings=warnings_list,
        fail_count=fail_n,
        bad_count=fail_n,
        bad_indices=bad_indices,
        degenerate_count=int(np.sum(degen)),
        tri_count=int(len(F)),
    )
    res["max_ar"] = max_ar
    res["worst_ar"] = worst_ar
    res["bad_count"] = fail_n
    res["bad_indices"] = bad_indices
    res["warn_ar"] = effective_warn_ar
    res["warn_count"] = warn_n
    res["warn_indices"] = warn_indices
    res["warnings"] = warnings_list
    return res


def check_closed_solid(V, F):
    """Strict closed-solid topology check: 0 boundary edges, 0 non-manifold edges, consistent winding, positive signed volume."""
    _need_np()
    V = _validate_vertices(V, "V")
    F = _validate_index_array(F, len(V), cols=3, label="F")
    if len(F) < 4:
        return _result(
            False, 0.0, ">0",
            boundary_edge_count=int(3 * len(F)), non_manifold_edge_count=0,
            inconsistent_winding_edge_count=0, degenerate_face_count=0,
            signed_volume=0.0, tri_count=int(len(F)),
        )

    v0, v1, v2 = V[F[:, 0]], V[F[:, 1]], V[F[:, 2]]
    c = V.mean(axis=0)
    span = float(np.max(np.abs(V - c)))
    repeated = (F[:, 0] == F[:, 1]) | (F[:, 1] == F[:, 2]) | (F[:, 2] == F[:, 0])
    if span > 0.0:
        p0, p1, p2 = (v0 - c) / span, (v1 - c) / span, (v2 - c) / span
        norm_areas = 0.5 * np.linalg.norm(np.cross(p1 - p0, p2 - p0), axis=1)
        degen_n = int(np.sum((norm_areas <= 1e-12) | repeated))
        norm_vol = float(np.sum(np.einsum("ij,ij->i", p0, np.cross(p1, p2))) / 6.0)
        signed_vol = norm_vol * (span ** 3)
    else:
        degen_n = int(len(F))
        norm_vol = 0.0
        signed_vol = 0.0

    # Build all 3M directed half-edges (a -> b).
    a = np.concatenate([F[:, 0], F[:, 1], F[:, 2]])
    b = np.concatenate([F[:, 1], F[:, 2], F[:, 0]])
    u = np.minimum(a, b)
    w = np.maximum(a, b)
    direction = np.where(a < b, 1, -1).astype(np.int8)
    stride = max(int(len(V)), 1)
    keys = u * stride + w
    order = np.argsort(keys, kind="mergesort")
    sk = keys[order]
    sd = direction[order]
    _, idx, counts = np.unique(sk, return_index=True, return_counts=True)

    boundary_n = int(np.sum(counts == 1))
    non_man_n = int(np.sum(counts > 2))
    shared_mask = counts == 2
    shared_idx = idx[shared_mask]
    # Across a consistently oriented shared edge, the two half-edges run in opposite directions (sum == 0).
    inconsistent_n = int(np.sum((sd[shared_idx] + sd[shared_idx + 1]) != 0)) if len(shared_idx) else 0

    ok = (boundary_n == 0) and (non_man_n == 0) and (inconsistent_n == 0) and (degen_n == 0) and (norm_vol > 1e-12)
    return _result(
        ok, signed_vol, ">0",
        boundary_edge_count=boundary_n, non_manifold_edge_count=non_man_n,
        inconsistent_winding_edge_count=inconsistent_n, degenerate_face_count=degen_n,
        signed_volume=signed_vol, tri_count=int(len(F)),
    )


def check_quad_fold(V, quads, max_deg=1.0):
    """Auto-Fail #6 bend-miter planar quad fold guard; reject fold dihedral > max_deg."""
    _need_np()
    max_deg = _validate_finite_scalar(max_deg, "max_deg", min_val=0.0)
    V = _validate_vertices(V, "V")
    Q = _validate_index_array(quads, len(V), cols=4, label="quads")
    if len(Q) == 0:
        raise ValueError("check_quad_fold: quads has 0 quads (refusing vacuous pass)")

    def _diag_deg(t0, t1):
        n0, _, ok0 = _tri_normals(V, t0)
        n1, _, ok1 = _tri_normals(V, t1)
        bad = (~ok0) | (~ok1)
        dots = np.clip(np.sum(n0 * n1, axis=1), -1.0, 1.0)
        return np.where(bad, 180.0, np.degrees(np.arccos(dots))), bad

    d02, b02 = _diag_deg(Q[:, [0, 1, 2]], Q[:, [0, 2, 3]])
    d13, b13 = _diag_deg(Q[:, [0, 1, 3]], Q[:, [1, 2, 3]])
    fold = np.maximum(d02, d13)
    degen = b02 | b13
    fail_n = int(np.sum(fold > max_deg))
    return _result(
        fail_n == 0 and not np.any(degen), float(np.max(fold)), max_deg,
        fail_count=fail_n, quad_count=int(len(Q)), degenerate_count=int(np.sum(degen)),
    )


def check_rolled_rim_dihedrals(V, F, max_deg=58.0, *, face_mask=None, tag=None, face_tags=None):
    """Scoped sharp-edge / rolled-rim exterior dihedral guard across shared edges of tagged/masked faces only."""
    _need_np()
    max_deg = _validate_finite_scalar(max_deg, "max_deg", min_val=0.0)
    V = _validate_vertices(V, "V")
    F = _validate_index_array(F, len(V), cols=3, label="F")
    sel, scope_info = _require_face_scope(
        len(F), face_mask=face_mask, tag=tag, face_tags=face_tags, caller="check_rolled_rim_dihedrals",
    )
    F_sel = F[sel]
    if len(F_sel) == 0:
        raise ValueError("check_rolled_rim_dihedrals: selected 0 faces (refusing vacuous pass)")
    normals, _, valid_tris = _tri_normals(V, F_sel)
    edges = np.vstack([np.sort(F_sel[:, [0, 1]], axis=1), np.sort(F_sel[:, [1, 2]], axis=1), np.sort(F_sel[:, [2, 0]], axis=1)])
    fids = np.tile(np.arange(len(F_sel), dtype=np.int64), 3)
    keys = edges[:, 0] * max(int(F_sel.max()) + 1, 1) + edges[:, 1]
    order = np.argsort(keys, kind="mergesort")
    _, idx, counts = np.unique(keys[order], return_index=True, return_counts=True)
    sf = fids[order]
    interior = counts == 2
    boundary_n = int(np.sum(counts == 1))
    non_man_n = int(np.sum(counts > 2))
    if not np.any(interior):
        if non_man_n > 0:
            return _result(
                False, 180.0, float(max_deg), fail_edge_count=0, interior_edge_count=0,
                boundary_edge_count=boundary_n, non_manifold_edge_count=non_man_n,
                selected_face_count=int(len(F_sel)), **scope_info,
            )
        raise ValueError(
            "check_rolled_rim_dihedrals: selected faces share 0 interior edges (refusing vacuous pass)"
        )
    i0 = idx[interior]
    fa, fb = sf[i0], sf[i0 + 1]
    degen = (~valid_tris[fa]) | (~valid_tris[fb])
    degs = np.where(degen, 180.0, np.degrees(np.arccos(np.clip(np.sum(normals[fa] * normals[fb], axis=1), -1.0, 1.0))))
    fail_n = int(np.sum(degs > max_deg))
    return _result(
        fail_n == 0 and non_man_n == 0, float(np.max(degs)), float(max_deg),
        fail_edge_count=fail_n, interior_edge_count=int(np.sum(interior)),
        boundary_edge_count=boundary_n, non_manifold_edge_count=non_man_n,
        selected_face_count=int(len(F_sel)), **scope_info,
    )


def _directed_nn_max(A, B, tol):
    Bs = B[np.argsort(B[:, 0])]
    bx = Bs[:, 0]
    worst, n_b = 0.0, len(Bs)
    span_x = float(bx[-1] - bx[0]) if n_b > 1 else 0.0
    r0 = max(tol * 2.0, span_x * 1e-4, 1e-12)
    for p in A:
        r = r0
        while True:
            lo = int(np.searchsorted(bx, p[0] - r, side="left"))
            hi = int(np.searchsorted(bx, p[0] + r, side="right"))
            if lo < hi:
                d = float(np.sqrt(np.min(np.sum((Bs[lo:hi] - p) ** 2, axis=1))))
                if d <= r or (lo == 0 and hi == n_b):
                    worst = max(worst, d)
                    break
            elif lo == 0 and hi == n_b:
                break
            r *= 4.0
    return worst


def check_mirror_symmetry(
    V_port,
    V_stbd,
    tol=1e-5,
    ordered=False,
    *,
    mask_port=None,
    mask_stbd=None,
    face_mask=None,
    tag=None,
    tags_port=None,
    tags_stbd=None,
):
    """Scoped Y-mirror symmetry guard requiring an explicit mask or tag (no silent whole-ship default)."""
    _need_np()
    tol = _validate_finite_scalar(tol, "tol", min_val=0.0)
    vp = _validate_vertices(V_port, "V_port")
    vs = _validate_vertices(V_stbd, "V_stbd")
    scope_info = {}
    if mask_port is not None or mask_stbd is not None:
        if mask_port is None or mask_stbd is None:
            raise ValueError("check_mirror_symmetry: provide both mask_port and mask_stbd")
        sel_p, _ = _require_face_scope(len(vp), face_mask=mask_port, tag=tag, caller="check_mirror_symmetry(port)", item_name="vertices")
        sel_s, _ = _require_face_scope(len(vs), face_mask=mask_stbd, tag=tag, caller="check_mirror_symmetry(stbd)", item_name="vertices")
        vp, vs = vp[sel_p], vs[sel_s]
        scope_info = {"scope": "mask_pair", "tag": tag}
    elif tags_port is not None or tags_stbd is not None:
        if tag is None or tags_port is None or tags_stbd is None:
            raise ValueError("check_mirror_symmetry: provide tag, tags_port, and tags_stbd together")
        sel_p, _ = _require_face_scope(len(vp), tag=tag, face_tags=tags_port, caller="check_mirror_symmetry(port)", item_name="vertices")
        sel_s, _ = _require_face_scope(len(vs), tag=tag, face_tags=tags_stbd, caller="check_mirror_symmetry(stbd)", item_name="vertices")
        vp, vs = vp[sel_p], vs[sel_s]
        scope_info = {"scope": "tags", "tag": str(tag)}
    elif face_mask is not None:
        sel_p, _ = _require_face_scope(len(vp), face_mask=face_mask, tag=tag, caller="check_mirror_symmetry(port)", item_name="vertices")
        sel_s, _ = _require_face_scope(len(vs), face_mask=face_mask, tag=tag, caller="check_mirror_symmetry(stbd)", item_name="vertices")
        vp, vs = vp[sel_p], vs[sel_s]
        scope_info = {"scope": "face_mask", "tag": tag}
    elif tag is not None:
        if isinstance(tag, str) and not tag.strip():
            raise ValueError("check_mirror_symmetry: tag must be non-empty")
        if len(vp) == 0 and len(vs) == 0:
            raise ValueError(f"check_mirror_symmetry: tag {tag!r} has 0 vertices to check (refusing vacuous pass)")
        scope_info = {"scope": "tagged_surface", "tag": str(tag)}
    else:
        raise ValueError("check_mirror_symmetry: explicit mask_port/mask_stbd, face_mask, or tag is required (no silent whole-ship default)")

    if len(vp) != len(vs):
        return _result(False, float("inf"), tol, port_count=int(len(vp)), stbd_count=int(len(vs)), mode="count_mismatch", **scope_info)
    if len(vp) == 0:
        raise ValueError("check_mirror_symmetry: 0 vertices selected (refusing vacuous pass)")
    vm = vs.copy()
    vm[:, 1] *= -1.0
    direct = float(np.max(np.linalg.norm(vp - vm, axis=1)))
    if ordered or direct <= tol:
        return _result(direct <= tol, direct, float(tol), port_count=int(len(vp)), stbd_count=int(len(vs)), mode="matched", **scope_info)
    if len(vp) <= 512:
        d2 = np.sum((vp[:, None, :] - vm[None, :, :]) ** 2, axis=2)
        haus = float(np.sqrt(max(np.max(np.min(d2, axis=1)), np.max(np.min(d2, axis=0)))))
    else:
        haus = max(_directed_nn_max(vp, vm, tol), _directed_nn_max(vm, vp, tol))
    return _result(haus <= tol, haus, float(tol), port_count=int(len(vp)), stbd_count=int(len(vs)), mode="order_independent", **scope_info)


def _point_to_seg_dist2(P, A, B, *, return_t=False):
    """Scale-invariant squared distance from point P[k] to segment (A[k], B[k])."""
    ab = B - A
    ab_len = np.linalg.norm(ab, axis=1)
    safe_l = np.where(ab_len > 0.0, ab_len, 1.0)
    u = ab / safe_l[:, None]
    proj = np.einsum("ij,ij->i", P - A, u)
    t = np.where(ab_len > 0.0, np.clip(proj / safe_l, 0.0, 1.0), 0.0)
    diff = (P - A) - ab * t[:, None]
    d2 = np.einsum("ij,ij->i", diff, diff)
    if return_t:
        return d2, t
    return d2


def _point_to_tri_pair_dist2(P, A, B, C, *, return_weights=False):
    """Scale-invariant exact 3D squared distance from point P[k] to triangle (A[k], B[k], C[k]) (Ericson RTCD)."""
    ab = B - A
    ac = C - A
    bc = C - B
    tri_scale = np.maximum.reduce([
        np.linalg.norm(ab, axis=1),
        np.linalg.norm(ac, axis=1),
        np.linalg.norm(bc, axis=1),
    ])
    valid_tri = tri_scale > 0.0
    inv_t = np.where(valid_tri, 1.0 / np.where(valid_tri, tri_scale, 1.0), 0.0)[:, None]
    ab_n = ab * inv_t
    ac_n = ac * inv_t
    bc_n = bc * inv_t
    ap_n = (P - A) * inv_t
    bp_n = (P - B) * inv_t
    cp_n = (P - C) * inv_t

    d1 = np.einsum("ij,ij->i", ab_n, ap_n)
    d2 = np.einsum("ij,ij->i", ac_n, ap_n)
    d3 = np.einsum("ij,ij->i", ab_n, bp_n)
    d4 = np.einsum("ij,ij->i", ac_n, bp_n)
    d5 = np.einsum("ij,ij->i", ab_n, cp_n)
    d6 = np.einsum("ij,ij->i", ac_n, cp_n)

    ab2 = np.einsum("ij,ij->i", ab_n, ab_n)
    ac2 = np.einsum("ij,ij->i", ac_n, ac_n)
    bc2 = np.einsum("ij,ij->i", bc_n, bc_n)
    ab_ac = np.einsum("ij,ij->i", ab_n, ac_n)
    cross_n = np.cross(ab_n, ac_n)
    det_tri = np.einsum("ij,ij->i", cross_n, cross_n)

    # Linear-in-P barycentric numerators avoid O(|P|^2) cancellation when P is far from a small triangle.
    vc = ab2 * d2 - ab_ac * d1
    vb = ac2 * d1 - ab_ac * d2
    va = det_tri - vb - vc

    non_degen = valid_tri & (det_tri > 1e-24)
    den = np.where(non_degen, det_tri, 1.0)
    w_b = vb / den
    w_c = vc / den
    q_rel = ab_n * w_b[:, None] + ac_n * w_c[:, None]

    bc_bp = np.einsum("ij,ij->i", bc_n, bp_n)
    neg_bc_cp = -np.einsum("ij,ij->i", bc_n, cp_n)
    w_bc = np.clip(bc_bp / np.where(bc2 > 1e-24, bc2, 1.0), 0.0, 1.0)
    m_bc = (va <= 0.0) & (bc_bp >= 0.0) & (neg_bc_cp >= 0.0)
    q_rel = np.where(m_bc[:, None], ab_n + bc_n * w_bc[:, None], q_rel)
    w_ac = np.clip(d2 / np.where(ac2 > 1e-24, ac2, 1.0), 0.0, 1.0)
    m_ac = (vb <= 0.0) & (d2 >= 0.0) & (d6 <= 0.0)
    q_rel = np.where(m_ac[:, None], ac_n * w_ac[:, None], q_rel)
    v_ab = np.clip(d1 / np.where(ab2 > 1e-24, ab2, 1.0), 0.0, 1.0)
    m_ab = (vc <= 0.0) & (d1 >= 0.0) & (d3 <= 0.0)
    q_rel = np.where(m_ab[:, None], ab_n * v_ab[:, None], q_rel)
    m_c = (d6 >= 0.0) & (d5 <= d6)
    q_rel = np.where(m_c[:, None], ac_n, q_rel)
    m_b = (d3 >= 0.0) & (d4 <= d3)
    q_rel = np.where(m_b[:, None], ab_n, q_rel)
    m_a = (d1 <= 0.0) & (d2 <= 0.0)
    q_rel = np.where(m_a[:, None], 0.0, q_rel)

    diff = (P - A) - q_rel * tri_scale[:, None]
    d2_out = np.einsum("ij,ij->i", diff, diff)

    weights = None
    if return_weights:
        w1 = np.where(non_degen, w_b, 0.0)
        w2 = np.where(non_degen, w_c, 0.0)
        w1 = np.where(m_bc, 1.0 - w_bc, w1)
        w2 = np.where(m_bc, w_bc, w2)
        w1 = np.where(m_ac, 0.0, w1)
        w2 = np.where(m_ac, w_ac, w2)
        w1 = np.where(m_ab, v_ab, w1)
        w2 = np.where(m_ab, 0.0, w2)
        w1 = np.where(m_c, 0.0, w1)
        w2 = np.where(m_c, 1.0, w2)
        w1 = np.where(m_b, 1.0, w1)
        w2 = np.where(m_b, 0.0, w2)
        w1 = np.where(m_a, 0.0, w1)
        w2 = np.where(m_a, 0.0, w2)
        w0 = np.clip(1.0 - w1 - w2, 0.0, 1.0)
        w1 = np.clip(w1, 0.0, 1.0)
        w2 = np.clip(w2, 0.0, 1.0)
        w_sum = w0 + w1 + w2
        w_sum = np.where(w_sum > 0.0, w_sum, 1.0)
        weights = np.column_stack([w0 / w_sum, w1 / w_sum, w2 / w_sum])

    degen = ~non_degen
    if np.any(degen):
        pd, ad, bd, cd = P[degen], A[degen], B[degen], C[degen]
        if return_weights:
            d2_ab, t_ab = _point_to_seg_dist2(pd, ad, bd, return_t=True)
            d2_bc, t_bc = _point_to_seg_dist2(pd, bd, cd, return_t=True)
            d2_ca, t_ca = _point_to_seg_dist2(pd, cd, ad, return_t=True)
            d2_deg = d2_ab.copy()
            w_deg = np.column_stack([1.0 - t_ab, t_ab, np.zeros_like(t_ab)])
            m_deg_bc = d2_bc < d2_deg
            if np.any(m_deg_bc):
                d2_deg = np.where(m_deg_bc, d2_bc, d2_deg)
                w_deg = np.where(
                    m_deg_bc[:, None],
                    np.column_stack([np.zeros_like(t_bc), 1.0 - t_bc, t_bc]),
                    w_deg,
                )
            m_deg_ca = d2_ca < d2_deg
            if np.any(m_deg_ca):
                d2_deg = np.where(m_deg_ca, d2_ca, d2_deg)
                w_deg = np.where(
                    m_deg_ca[:, None],
                    np.column_stack([t_ca, np.zeros_like(t_ca), 1.0 - t_ca]),
                    w_deg,
                )
            weights[degen] = w_deg
        else:
            d2_deg = np.minimum(
                np.minimum(_point_to_seg_dist2(pd, ad, bd), _point_to_seg_dist2(pd, bd, cd)),
                _point_to_seg_dist2(pd, cd, ad),
            )
        d2_out = d2_out.copy()
        d2_out[degen] = d2_deg
    if return_weights:
        return d2_out, weights
    return d2_out


def _segment_segment_dist2(P1, Q1, P2, Q2, *, return_st=False):
    """Scale-invariant exact 3D squared distance between paired segments (P1[k], Q1[k]) and (P2[k], Q2[k])."""
    d1 = Q1 - P1
    d2 = Q2 - P2
    r = P1 - P2
    len1 = np.linalg.norm(d1, axis=1)
    len2 = np.linalg.norm(d2, axis=1)
    r_len = np.linalg.norm(r, axis=1)
    seg_scale = np.maximum(np.maximum(len1, len2), r_len)
    is_pt1 = (len1 <= 0.0) | (len1 <= 1e-15 * seg_scale)
    is_pt2 = (len2 <= 0.0) | (len2 <= 1e-15 * seg_scale)
    both_pt = is_pt1 & is_pt2
    first_pt = is_pt1 & (~is_pt2)
    second_pt = (~is_pt1) & is_pt2

    safe_l1 = np.where(~is_pt1, len1, 1.0)
    safe_l2 = np.where(~is_pt2, len2, 1.0)
    u1 = np.where((~is_pt1)[:, None], d1 / safe_l1[:, None], 0.0)
    u2 = np.where((~is_pt2)[:, None], d2 / safe_l2[:, None], 0.0)

    cos_th = np.einsum("ij,ij->i", u1, u2)
    cross_u = np.cross(u1, u2)
    sin2_th = np.einsum("ij,ij->i", cross_u, cross_u)
    c_u = np.einsum("ij,ij->i", u1, r)
    f_u = np.einsum("ij,ij->i", u2, r)

    non_parallel = sin2_th > 1e-24
    s = np.where(
        non_parallel,
        np.clip((cos_th * f_u - c_u) / (safe_l1 * np.where(non_parallel, sin2_th, 1.0)), 0.0, 1.0),
        0.0,
    )
    t = (cos_th * (s * len1) + f_u) / safe_l2
    t_lo = t < 0.0
    t_hi = t > 1.0
    s = np.where(t_lo, np.clip(-c_u / safe_l1, 0.0, 1.0), s)
    t = np.where(t_lo, 0.0, t)
    s = np.where(t_hi, np.clip((cos_th * len2 - c_u) / safe_l1, 0.0, 1.0), s)
    t = np.where(t_hi, 1.0, t)

    s = np.where(both_pt, 0.0, s)
    t = np.where(both_pt, 0.0, t)
    s = np.where(first_pt, 0.0, s)
    t = np.where(first_pt, np.clip(f_u / safe_l2, 0.0, 1.0), t)
    s = np.where(second_pt, np.clip(-c_u / safe_l1, 0.0, 1.0), s)
    t = np.where(second_pt, 0.0, t)

    c1 = P1 + d1 * s[:, None]
    c2 = P2 + d2 * t[:, None]
    diff = c1 - c2
    d2_out = np.einsum("ij,ij->i", diff, diff)
    if return_st:
        return d2_out, s, t
    return d2_out


def _segment_tri_intersect(P0, P1, A, B, C):
    """Scale-invariant vectorized Moller-Trumbore test: True where segment (P0[k], P1[k]) pierces (A[k], B[k], C[k])."""
    d = P1 - P0
    e1 = B - A
    e2 = C - A
    d_len = np.linalg.norm(d, axis=1)
    e1_len = np.linalg.norm(e1, axis=1)
    e2_len = np.linalg.norm(e2, axis=1)
    pos_lens = (d_len > 0.0) & (e1_len > 0.0) & (e2_len > 0.0)
    safe_d = np.where(d_len > 0.0, d_len, 1.0)
    safe_e1 = np.where(e1_len > 0.0, e1_len, 1.0)
    safe_e2 = np.where(e2_len > 0.0, e2_len, 1.0)
    dn = d / safe_d[:, None]
    e1n = e1 / safe_e1[:, None]
    e2n = e2 / safe_e2[:, None]

    hn = np.cross(dn, e2n)
    det_n = np.einsum("ij,ij->i", e1n, hn)
    valid = pos_lens & (np.abs(det_n) > 1e-12)
    inv_det_n = np.where(valid, 1.0 / np.where(valid, det_n, 1.0), 0.0)
    s = P0 - A
    u = (inv_det_n * np.einsum("ij,ij->i", s, hn)) / safe_e1
    qn = np.cross(s, e1n)
    v = (inv_det_n * np.einsum("ij,ij->i", dn, qn)) / safe_e2
    t = (inv_det_n * np.einsum("ij,ij->i", e2n, qn)) / safe_d
    eps = 1e-10
    return valid & (u >= -eps) & (v >= -eps) & (u + v <= 1.0 + eps) & (t >= -eps) & (t <= 1.0 + eps)


def _tri_pair_exact_dist(A0, B0, C0, A1, B1, C1):
    """Scale-invariant exact 3D distance between paired triangles; returns 0.0 on any intersection."""
    n = len(A0)
    if n == 0:
        return np.empty(0, dtype=np.float64), np.empty(0, dtype=np.bool_)

    # Center and normalize each pair to [-1, 1]^3 to keep all tolerances invariant across scales.
    origin = (A0 + B0 + C0 + A1 + B1 + C1) / 6.0
    a0_c, b0_c, c0_c = A0 - origin, B0 - origin, C0 - origin
    a1_c, b1_c, c1_c = A1 - origin, B1 - origin, C1 - origin
    scale = np.maximum.reduce([
        np.max(np.abs(a0_c), axis=1),
        np.max(np.abs(b0_c), axis=1),
        np.max(np.abs(c0_c), axis=1),
        np.max(np.abs(a1_c), axis=1),
        np.max(np.abs(b1_c), axis=1),
        np.max(np.abs(c1_c), axis=1),
    ])
    collapsed = scale <= 0.0
    inv_s = np.where(collapsed, 0.0, 1.0 / np.where(collapsed, 1.0, scale))[:, None]
    na0, nb0, nc0 = a0_c * inv_s, b0_c * inv_s, c0_c * inv_s
    na1, nb1, nc1 = a1_c * inv_s, b1_c * inv_s, c1_c * inv_s

    hit = collapsed | (
        _segment_tri_intersect(na0, nb0, na1, nb1, nc1)
        | _segment_tri_intersect(nb0, nc0, na1, nb1, nc1)
        | _segment_tri_intersect(nc0, na0, na1, nb1, nc1)
        | _segment_tri_intersect(na1, nb1, na0, nb0, nc0)
        | _segment_tri_intersect(nb1, nc1, na0, nb0, nc0)
        | _segment_tri_intersect(nc1, na1, na0, nb0, nc0)
    )
    d2_norm = np.full(n, np.inf, dtype=np.float64)
    d2_norm = np.where(hit, 0.0, d2_norm)
    rem = ~hit
    if not np.any(rem):
        return np.zeros(n, dtype=np.float64), hit

    a0, b0, c0 = na0[rem], nb0[rem], nc0[rem]
    a1, b1, c1 = na1[rem], nb1[rem], nc1[rem]
    best = _point_to_tri_pair_dist2(a0, a1, b1, c1)
    best = np.minimum(best, _point_to_tri_pair_dist2(b0, a1, b1, c1))
    best = np.minimum(best, _point_to_tri_pair_dist2(c0, a1, b1, c1))
    best = np.minimum(best, _point_to_tri_pair_dist2(a1, a0, b0, c0))
    best = np.minimum(best, _point_to_tri_pair_dist2(b1, a0, b0, c0))
    best = np.minimum(best, _point_to_tri_pair_dist2(c1, a0, b0, c0))

    edges0 = ((a0, b0), (b0, c0), (c0, a0))
    edges1 = ((a1, b1), (b1, c1), (c1, a1))
    for p0, q0 in edges0:
        for p1, q1 in edges1:
            best = np.minimum(best, _segment_segment_dist2(p0, q0, p1, q1))

    d2_norm[rem] = np.maximum(best, 0.0)
    hit_all = hit | (d2_norm <= 1e-22)
    dists = np.where(hit_all, 0.0, np.sqrt(d2_norm) * scale)
    return dists, hit_all


def _tri_pair_closest_weights(A0, B0, C0, A1, B1, C1):
    """Affine-invariant barycentric weights (w0, w1) of the closest point pair on non-intersecting triangles."""
    n = len(A0)
    if n == 0:
        return np.empty((0, 3), dtype=np.float64), np.empty((0, 3), dtype=np.float64)

    origin = (A0 + B0 + C0 + A1 + B1 + C1) / 6.0
    a0_c, b0_c, c0_c = A0 - origin, B0 - origin, C0 - origin
    a1_c, b1_c, c1_c = A1 - origin, B1 - origin, C1 - origin
    scale = np.maximum.reduce([
        np.max(np.abs(a0_c), axis=1),
        np.max(np.abs(b0_c), axis=1),
        np.max(np.abs(c0_c), axis=1),
        np.max(np.abs(a1_c), axis=1),
        np.max(np.abs(b1_c), axis=1),
        np.max(np.abs(c1_c), axis=1),
    ])
    inv_s = np.where(scale > 0.0, 1.0 / np.where(scale > 0.0, scale, 1.0), 0.0)[:, None]
    na0, nb0, nc0 = a0_c * inv_s, b0_c * inv_s, c0_c * inv_s
    na1, nb1, nc1 = a1_c * inv_s, b1_c * inv_s, c1_c * inv_s

    best_d2 = np.full(n, np.inf, dtype=np.float64)
    wo = np.zeros((n, 3), dtype=np.float64)
    wi = np.zeros((n, 3), dtype=np.float64)
    wo[:, 0] = 1.0
    wi[:, 0] = 1.0

    def _update(cand_d2, cand_wo, cand_wi):
        nonlocal best_d2, wo, wi
        better = cand_d2 < best_d2
        if np.any(better):
            best_d2 = np.where(better, cand_d2, best_d2)
            wo = np.where(better[:, None], cand_wo, wo)
            wi = np.where(better[:, None], cand_wi, wi)

    eye3 = np.eye(3, dtype=np.float64)
    for k, pt in enumerate((na0, nb0, nc0)):
        d2, w_t = _point_to_tri_pair_dist2(pt, na1, nb1, nc1, return_weights=True)
        _update(d2, np.broadcast_to(eye3[k], (n, 3)), w_t)
    for k, pt in enumerate((na1, nb1, nc1)):
        d2, w_t = _point_to_tri_pair_dist2(pt, na0, nb0, nc0, return_weights=True)
        _update(d2, w_t, np.broadcast_to(eye3[k], (n, 3)))

    edges0 = (((0, 1), na0, nb0), ((1, 2), nb0, nc0), ((2, 0), nc0, na0))
    edges1 = (((0, 1), na1, nb1), ((1, 2), nb1, nc1), ((2, 0), nc1, na1))
    for (i0, j0), p0, q0 in edges0:
        for (i1, j1), p1, q1 in edges1:
            d2, s, t = _segment_segment_dist2(p0, q0, p1, q1, return_st=True)
            better = d2 < best_d2
            if np.any(better):
                c_wo = np.zeros((n, 3), dtype=np.float64)
                c_wi = np.zeros((n, 3), dtype=np.float64)
                c_wo[:, i0] = 1.0 - s
                c_wo[:, j0] = s
                c_wi[:, i1] = 1.0 - t
                c_wi[:, j1] = t
                best_d2 = np.where(better, d2, best_d2)
                wo = np.where(better[:, None], c_wo, wo)
                wi = np.where(better[:, None], c_wi, wi)
    return wo, wi


def _aabb_sweep_candidates(
    lo_o,
    hi_o,
    lo_i,
    hi_i,
    pad,
    *,
    max_chunk=_PAIR_CHUNK,
    dynamic_bound=None,
    exact_aabb_sphere=False,
):
    """Yield bounded (oi, ii) candidate triangle index arrays whose AABBs are within `pad` (or shrinking `dynamic_bound[0]`)."""
    # Sort inner triangles by lower bound along the axis with widest spread.
    all_lo = np.minimum(lo_o.min(axis=0), lo_i.min(axis=0))
    all_hi = np.maximum(hi_o.max(axis=0), hi_i.max(axis=0))
    scene_scale = max(
        float(np.max(np.abs(all_lo))),
        float(np.max(np.abs(all_hi))),
        float(np.max(all_hi - all_lo)),
        0.0,
    )
    axis = int(np.argmax(all_hi - all_lo))
    other = [k for k in (0, 1, 2) if k != axis]

    order_i = np.argsort(lo_i[:, axis], kind="mergesort")
    lo_is = lo_i[order_i]
    hi_is = hi_i[order_i]
    # Prefix maximum of hi_is[:, axis] enables exact lower-bound skipping on the sweep axis.
    pmax_hi = np.maximum.accumulate(hi_is[:, axis])
    lo_is_ax = lo_is[:, axis]
    ax1, ax2 = other[0], other[1]

    buf_o, buf_i = [], []
    buf_len = 0
    for oi in range(len(lo_o)):
        if dynamic_bound is not None:
            base_pad = float(dynamic_bound[0])
            cur_pad = base_pad + max(1e-12 * scene_scale, 1e-12 * abs(base_pad)) if np.isfinite(base_pad) else base_pad
        else:
            cur_pad = float(pad)
        if not np.isfinite(cur_pad):
            lo_pos, hi_pos = 0, len(lo_is)
        else:
            o_lo0, o_hi0 = lo_o[oi, axis] - cur_pad, hi_o[oi, axis] + cur_pad
            hi_pos = int(np.searchsorted(lo_is_ax, o_hi0, side="right"))
            if hi_pos == 0:
                continue
            lo_pos = int(np.searchsorted(pmax_hi[:hi_pos], o_lo0, side="left"))
            if lo_pos >= hi_pos:
                continue
        sub_lo = lo_is[lo_pos:hi_pos]
        sub_hi = hi_is[lo_pos:hi_pos]
        if not np.isfinite(cur_pad):
            ok = np.ones(len(sub_lo), dtype=np.bool_)
        elif exact_aabb_sphere:
            gx = np.maximum(0.0, np.maximum(lo_o[oi, 0] - sub_hi[:, 0], sub_lo[:, 0] - hi_o[oi, 0]))
            gy = np.maximum(0.0, np.maximum(lo_o[oi, 1] - sub_hi[:, 1], sub_lo[:, 1] - hi_o[oi, 1]))
            gz = np.maximum(0.0, np.maximum(lo_o[oi, 2] - sub_hi[:, 2], sub_lo[:, 2] - hi_o[oi, 2]))
            if cur_pad <= 0.0:
                ok = (gx == 0.0) & (gy == 0.0) & (gz == 0.0)
            else:
                inv_p = 1.0 / cur_pad
                ok = ((gx * inv_p) ** 2 + (gy * inv_p) ** 2 + (gz * inv_p) ** 2) <= (1.0 + 1e-12)
        else:
            ok = (
                (sub_hi[:, axis] >= o_lo0)
                & (sub_lo[:, ax1] <= hi_o[oi, ax1] + cur_pad)
                & (sub_hi[:, ax1] >= lo_o[oi, ax1] - cur_pad)
                & (sub_lo[:, ax2] <= hi_o[oi, ax2] + cur_pad)
                & (sub_hi[:, ax2] >= lo_o[oi, ax2] - cur_pad)
            )
        if not np.any(ok):
            continue
        hits = order_i[lo_pos:hi_pos][ok]
        # Split large hit rows so even a single outer triangle never exceeds max_chunk.
        for s in range(0, len(hits), max_chunk):
            sl = hits[s:s + max_chunk]
            buf_o.append(np.full(len(sl), oi, dtype=np.int64))
            buf_i.append(sl)
            buf_len += len(sl)
            if buf_len >= max_chunk:
                yield np.concatenate(buf_o), np.concatenate(buf_i)
                buf_o, buf_i, buf_len = [], [], 0
    if buf_len:
        yield np.concatenate(buf_o), np.concatenate(buf_i)


def _eval_pair_chunk(Vo, Fo, Vi, Fi, oi, ii):
    t0 = Vo[Fo[oi]]
    t1 = Vi[Fi[ii]]
    return _tri_pair_exact_dist(t0[:, 0], t0[:, 1], t0[:, 2], t1[:, 0], t1[:, 1], t1[:, 2])


def check_surface_separation(
    V_outer,
    F_outer,
    V_inner,
    F_inner,
    min_dt=0.015,
    *,
    drawn_scale=1.0,
    outer_mask=None,
    inner_mask=None,
    face_mask=None,
    tag=None,
    outer_tags=None,
    inner_tags=None,
    pair_chunk=_PAIR_CHUNK,
):
    """Exact AABB-culled triangle-triangle intersection and edge/triangle clearance guard with bounded memory."""
    _need_np()
    min_dt = _validate_finite_scalar(min_dt, "min_dt", min_val=0.0)
    drawn_scale = _validate_finite_scalar(drawn_scale, "drawn_scale", min_val=0.0, strict_min=True)
    min_dt_model = float(min_dt) if drawn_scale == 1.0 else float(min_dt) / drawn_scale
    raw_o = np.asarray(V_outer)
    raw_i = np.asarray(V_inner)
    Vo = _validate_vertices(raw_o, "V_outer")
    Fo = _validate_index_array(F_outer, len(Vo), cols=3, label="F_outer")
    Vi = _validate_vertices(raw_i, "V_inner")
    Fi = _validate_index_array(F_inner, len(Vi), cols=3, label="F_inner")
    use_f32_o, use_f32_i = _resolve_f32_flags(raw_o, Vo, raw_i, Vi)
    v_ulp_o = _coord_ulp(Vo, use_f32_o)
    v_ulp_i = _coord_ulp(Vi, use_f32_i)

    if outer_mask is not None or inner_mask is not None:
        if outer_mask is None or inner_mask is None:
            raise ValueError("check_surface_separation: provide both outer_mask and inner_mask")
        sel_o, _ = _require_face_scope(len(Fo), face_mask=outer_mask, tag=tag, caller="check_surface_separation(outer)")
        sel_i, _ = _require_face_scope(len(Fi), face_mask=inner_mask, tag=tag, caller="check_surface_separation(inner)")
        scope_info = {"scope": "mask_pair", "tag": tag}
    elif outer_tags is not None or inner_tags is not None:
        if tag is None or outer_tags is None or inner_tags is None:
            raise ValueError("check_surface_separation: provide tag, outer_tags, and inner_tags together")
        sel_o, _ = _require_face_scope(len(Fo), tag=tag, face_tags=outer_tags, caller="check_surface_separation(outer)")
        sel_i, _ = _require_face_scope(len(Fi), tag=tag, face_tags=inner_tags, caller="check_surface_separation(inner)")
        scope_info = {"scope": "face_tags", "tag": str(tag)}
    elif face_mask is not None:
        sel_o, _ = _require_face_scope(len(Fo), face_mask=face_mask, tag=tag, caller="check_surface_separation")
        if len(Fi) == 0:
            raise ValueError("check_surface_separation: F_inner has 0 faces (refusing vacuous pass)")
        sel_i = np.arange(len(Fi), dtype=np.int64)
        scope_info = {"scope": "face_mask", "tag": tag}
    elif tag is not None:
        if isinstance(tag, str) and not tag.strip():
            raise ValueError("check_surface_separation: tag must be non-empty")
        if len(Fo) == 0 or len(Fi) == 0:
            raise ValueError(f"check_surface_separation: tag {tag!r} has 0 faces to check (refusing vacuous pass)")
        sel_o = np.arange(len(Fo), dtype=np.int64)
        sel_i = np.arange(len(Fi), dtype=np.int64)
        scope_info = {"scope": "tagged_surface", "tag": str(tag)}
    else:
        raise ValueError("check_surface_separation: explicit outer_mask/inner_mask, face_mask, or tag is required (no silent whole-ship default)")

    Fo_s = Fo[sel_o]
    Fi_s = Fi[sel_i]

    to = Vo[Fo_s]
    ti = Vi[Fi_s]
    lo_o, hi_o = to.min(axis=1), to.max(axis=1)
    lo_i, hi_i = ti.min(axis=1), ti.max(axis=1)

    all_lo = np.minimum(lo_o.min(axis=0), lo_i.min(axis=0))
    all_hi = np.maximum(hi_o.max(axis=0), hi_i.max(axis=0))
    scene_scale = max(
        float(np.max(np.abs(all_lo))),
        float(np.max(np.abs(all_hi))),
        float(np.max(all_hi - all_lo)),
        0.0,
    )
    pass1_pad = float(min_dt_model) + max(1e-12 * scene_scale, 1e-12 * abs(float(min_dt_model)))
    base_eps = _surface_sep_eps(min_dt_model, scene_scale)

    min_d = float("inf")
    viol_n = 0
    inter_n = 0
    cand_n = 0
    chunk = max(int(pair_chunk), 1)
    for oi, ii in _aabb_sweep_candidates(lo_o, hi_o, lo_i, hi_i, pass1_pad, max_chunk=chunk):
        dists, hits = _eval_pair_chunk(Vo, Fo_s, Vi, Fi_s, oi, ii)
        if not np.all(np.isfinite(dists)):
            raise ValueError("check_surface_separation produced non-finite triangle distance")
        cand_n += len(oi)
        n_hits = int(np.sum(hits))
        inter_n += n_hits
        near = (~hits) & (dists < float(min_dt_model))
        if np.any(near):
            f0_n = Fo_s[oi[near]]
            f1_n = Fi_s[ii[near]]
            t0_n = Vo[f0_n]
            t1_n = Vi[f1_n]
            wo, wi = _tri_pair_closest_weights(
                t0_n[:, 0], t0_n[:, 1], t0_n[:, 2],
                t1_n[:, 0], t1_n[:, 1], t1_n[:, 2],
            )
            p_o = np.einsum("ij,ijk->ik", wo, t0_n)
            p_i = np.einsum("ij,ijk->ik", wi, t1_n)
            u_o = np.einsum("ij,ijk->ik", wo, v_ulp_o[f0_n])
            u_i = np.einsum("ij,ijk->ik", wi, v_ulp_i[f1_n])
            pair_eps = _directional_sep_eps(p_o, u_o, p_i, u_i, base_eps)
            pair_thresh = np.maximum(0.0, float(min_dt_model) - pair_eps)
            near_viol = int(np.sum(dists[near] < pair_thresh))
        else:
            near_viol = 0
        viol_n += n_hits + near_viol
        cmin = float(np.min(dists))
        if cmin < min_d:
            min_d = cmin

    # When Pass 1 passes (viol_n == 0), Pass 1 only evaluated pairs with AABB gap <= min_dt_model.
    # A farther pair whose AABBs overlap can produce a finite min_d > min_dt_model while a closer pair
    # outside min_dt_model was culled. Always refine to the exact global minimum whenever min_d > min_dt_model.
    if viol_n == 0 and min_d > min_dt_model:
        co = to.mean(axis=1)
        ci = ti.mean(axis=1)
        # Tight bounded-memory upper bound from coarse 64x64 centroids plus sweep-axis nearest centroids.
        sample_o = np.linspace(0, len(co) - 1, min(len(co), 64), dtype=np.int64)
        sample_i = np.linspace(0, len(ci) - 1, min(len(ci), 64), dtype=np.int64)
        d_est = np.sqrt(np.sum((co[sample_o, None, :] - ci[None, sample_i, :]) ** 2, axis=2))
        bi, bj = np.unravel_index(int(np.argmin(d_est)), d_est.shape)
        ub_o_list = [int(sample_o[bi])]
        ub_i_list = [int(sample_i[bj])]

        sweep_ax = int(np.argmax(all_hi - all_lo))
        ci_ord = np.argsort(ci[:, sweep_ax], kind="mergesort")
        ci_ax = ci[ci_ord, sweep_ax]
        pos = np.searchsorted(ci_ax, co[sample_o, sweep_ax])
        for k_s, oi_s in enumerate(sample_o):
            p = int(pos[k_s])
            for cand_p in (p - 1, p):
                if 0 <= cand_p < len(ci_ord):
                    ub_o_list.append(int(oi_s))
                    ub_i_list.append(int(ci_ord[cand_p]))

        ub_d, _ = _eval_pair_chunk(
            Vo, Fo_s, Vi, Fi_s,
            np.asarray(ub_o_list, dtype=np.int64),
            np.asarray(ub_i_list, dtype=np.int64),
        )
        best_box = [min(min_d, float(np.min(ub_d)))]
        for oi, ii in _aabb_sweep_candidates(
            lo_o, hi_o, lo_i, hi_i, best_box[0],
            max_chunk=chunk, dynamic_bound=best_box, exact_aabb_sphere=True,
        ):
            dists, _ = _eval_pair_chunk(Vo, Fo_s, Vi, Fi_s, oi, ii)
            if not np.all(np.isfinite(dists)):
                raise ValueError("check_surface_separation produced non-finite triangle distance")
            cand_n += len(oi)
            cmin = float(np.min(dists))
            if cmin < best_box[0]:
                best_box[0] = cmin
        min_d = best_box[0]

    if not np.isfinite(min_d):
        raise ValueError("check_surface_separation produced non-finite minimum distance")
    metric_d = float(min_d) if drawn_scale == 1.0 else float(min_d * drawn_scale)
    return _result(
        viol_n == 0 and inter_n == 0, metric_d, min_dt,
        violation_count=viol_n, intersection_count=inter_n, candidate_pairs=cand_n,
        outer_tris=int(len(Fo_s)), inner_tris=int(len(Fi_s)),
        pair_chunk=chunk, drawn_scale=drawn_scale, **scope_info,
    )


def _surface_sep_eps(min_dt, scene_scale=0.0):
    md = abs(float(min_dt))
    if md <= 0.0:
        return 0.0
    f32_info = np.finfo(np.float32)
    f32_ulp = float(np.spacing(np.float32(md))) if float(f32_info.tiny) <= md <= float(f32_info.max) else 0.0
    base = max(1e-12 * md, 1e-14 * float(scene_scale), 4.0 * f32_ulp)
    return min(1e-6 * md, base)


def _is_f32_dtype(raw):
    return bool(np.issubdtype(raw.dtype, np.floating) and np.finfo(raw.dtype).bits <= 32)


def _is_f32_exact_values(arr64):
    if arr64.size == 0:
        return False
    f32_max = float(np.finfo(np.float32).max)
    if float(np.max(np.abs(arr64))) > f32_max:
        return False
    with np.errstate(over="ignore", under="ignore"):
        return bool(np.array_equal(arr64, arr64.astype(np.float32).astype(np.float64)))


def _resolve_f32_flags(raw_o, Vo, raw_i, Vi):
    o_f32 = _is_f32_dtype(raw_o)
    i_f32 = _is_f32_dtype(raw_i)
    if not o_f32 and not i_f32 and _is_f32_exact_values(Vo) and _is_f32_exact_values(Vi):
        return True, True
    return o_f32, i_f32


def _coord_ulp(pts, use_f32):
    abs_p = np.abs(pts)
    if use_f32:
        f32_max = float(np.finfo(np.float32).max)
        safe = np.minimum(abs_p, f32_max).astype(np.float32)
        return np.spacing(safe).astype(np.float64)
    return np.spacing(abs_p)


def _directional_sep_eps(p_a, ulp_a, p_b, ulp_b, base_eps):
    diff = p_b - p_a
    dist = np.linalg.norm(diff, axis=1)
    pos = dist > 0.0
    safe_d = np.where(pos, dist, 1.0)
    u = np.where(pos[:, None], diff / safe_d[:, None], 0.0)
    coord_eps = np.sum(np.abs(u) * (0.5 * (ulp_a + ulp_b)), axis=1)
    return np.maximum(float(base_eps), coord_eps)


def _point_to_tris_min_dist_bounded(pts, V, F, *, tri_chunk=512, pt_chunk=64, return_tri_idx=False):
    """Bounded-memory point-to-triangle minimum distance helper (never allocates N x M x 3 float64)."""
    mins = np.full(len(pts), np.inf, dtype=np.float64)
    best_tri = np.full(len(pts), -1, dtype=np.int64) if return_tri_idx else None
    for ts in range(0, len(F), tri_chunk):
        f_blk = F[ts:ts + tri_chunk]
        A, B, C = V[f_blk[:, 0]], V[f_blk[:, 1]], V[f_blk[:, 2]]
        m_blk = len(f_blk)
        for ps in range(0, len(pts), pt_chunk):
            p_blk = pts[ps:ps + pt_chunk]
            n_blk = len(p_blk)
            P = np.repeat(p_blk, m_blk, axis=0)
            d2 = _point_to_tri_pair_dist2(P, np.tile(A, (n_blk, 1)), np.tile(B, (n_blk, 1)), np.tile(C, (n_blk, 1)))
            d2_mat = d2.reshape(n_blk, m_blk)
            if return_tri_idx:
                arg = np.argmin(d2_mat, axis=1)
                blk_min = np.sqrt(np.maximum(d2_mat[np.arange(n_blk), arg], 0.0))
                cur = mins[ps:ps + pt_chunk]
                better = blk_min < cur
                if np.any(better):
                    cur[better] = blk_min[better]
                    best_tri[ps:ps + pt_chunk][better] = ts + arg[better]
            else:
                blk_min = np.sqrt(np.maximum(d2_mat.min(axis=1), 0.0))
                mins[ps:ps + pt_chunk] = np.minimum(mins[ps:ps + pt_chunk], blk_min)
    if return_tri_idx:
        return mins, best_tri
    return mins


def _count_sampled_sep_violations(dists, tri_idx, pts, pt_ulps, V_tgt, F_tgt, v_ulp_tgt, min_dt, base_eps):
    near = dists < float(min_dt)
    if not np.any(near):
        return 0
    f_n = F_tgt[tri_idx[near]]
    t_n = V_tgt[f_n]
    _, w = _point_to_tri_pair_dist2(pts[near], t_n[:, 0], t_n[:, 1], t_n[:, 2], return_weights=True)
    q_n = np.einsum("ij,ijk->ik", w, t_n)
    q_ulp = np.einsum("ij,ijk->ik", w, v_ulp_tgt[f_n])
    s_eps = _directional_sep_eps(pts[near], pt_ulps[near], q_n, q_ulp, base_eps)
    s_thresh = np.maximum(0.0, float(min_dt) - s_eps)
    return int(np.sum(dists[near] < s_thresh))


def check_surface_separation_sampled_hint(
    V_outer,
    F_outer,
    V_inner,
    F_inner,
    min_dt=0.015,
    *,
    drawn_scale=1.0,
    tag=None,
    face_mask=None,
    outer_mask=None,
    inner_mask=None,
):
    """Fast approximate vertex+centroid sampled hint only (NOT exact; crossing edges can pass; use check_surface_separation for gates)."""
    _need_np()
    min_dt = _validate_finite_scalar(min_dt, "min_dt", min_val=0.0)
    drawn_scale = _validate_finite_scalar(drawn_scale, "drawn_scale", min_val=0.0, strict_min=True)
    min_dt_model = float(min_dt) if drawn_scale == 1.0 else float(min_dt) / drawn_scale
    raw_o = np.asarray(V_outer)
    raw_i = np.asarray(V_inner)
    Vo = _validate_vertices(raw_o, "V_outer")
    Fo = _validate_index_array(F_outer, len(Vo), cols=3, label="F_outer")
    Vi = _validate_vertices(raw_i, "V_inner")
    Fi = _validate_index_array(F_inner, len(Vi), cols=3, label="F_inner")
    use_f32_o, use_f32_i = _resolve_f32_flags(raw_o, Vo, raw_i, Vi)
    v_ulp_o = _coord_ulp(Vo, use_f32_o)
    v_ulp_i = _coord_ulp(Vi, use_f32_i)
    if outer_mask is not None or inner_mask is not None:
        if outer_mask is None or inner_mask is None:
            raise ValueError("check_surface_separation_sampled_hint: provide both outer_mask and inner_mask")
        sel_o, _ = _require_face_scope(len(Fo), face_mask=outer_mask, tag=tag, caller="sampled_hint(outer)")
        sel_i, _ = _require_face_scope(len(Fi), face_mask=inner_mask, tag=tag, caller="sampled_hint(inner)")
        Fo, Fi = Fo[sel_o], Fi[sel_i]
    elif face_mask is not None:
        sel_o, _ = _require_face_scope(len(Fo), face_mask=face_mask, tag=tag, caller="sampled_hint")
        if len(Fi) == 0:
            raise ValueError("check_surface_separation_sampled_hint: F_inner has 0 faces (refusing vacuous pass)")
        Fo = Fo[sel_o]
    elif tag is None or (isinstance(tag, str) and not tag.strip()):
        raise ValueError("check_surface_separation_sampled_hint: explicit mask or tag is required")
    elif len(Fo) == 0 or len(Fi) == 0:
        raise ValueError(f"check_surface_separation_sampled_hint: tag {tag!r} has 0 faces to check (refusing vacuous pass)")
    uo_idx = np.unique(Fo)
    ui_idx = np.unique(Fi)
    vo_pts = np.vstack([Vo[uo_idx], Vo[Fo].mean(axis=1)])
    vo_ulps = np.vstack([v_ulp_o[uo_idx], v_ulp_o[Fo].mean(axis=1)])
    vi_pts = np.vstack([Vi[ui_idx], Vi[Fi].mean(axis=1)])
    vi_ulps = np.vstack([v_ulp_i[ui_idx], v_ulp_i[Fi].mean(axis=1)])
    d_o, idx_o = _point_to_tris_min_dist_bounded(vo_pts, Vi, Fi, return_tri_idx=True)
    d_i, idx_i = _point_to_tris_min_dist_bounded(vi_pts, Vo, Fo, return_tri_idx=True)
    all_d = np.concatenate([d_o, d_i])
    if not np.all(np.isfinite(all_d)):
        raise ValueError("check_surface_separation_sampled_hint produced non-finite distance")
    base_eps = _surface_sep_eps(min_dt_model)
    viol = (
        _count_sampled_sep_violations(d_o, idx_o, vo_pts, vo_ulps, Vi, Fi, v_ulp_i, min_dt_model, base_eps)
        + _count_sampled_sep_violations(d_i, idx_i, vi_pts, vi_ulps, Vo, Fo, v_ulp_o, min_dt_model, base_eps)
    )
    min_d = float(np.min(all_d))
    metric_d = min_d if drawn_scale == 1.0 else float(min_d * drawn_scale)
    return _result(
        viol == 0, metric_d, min_dt,
        violation_count=viol, sample_count=int(len(all_d)), drawn_scale=drawn_scale, hint_only=True,
    )


def check_calm_fraction(areas, calm_mask, min_frac=0.0, max_frac=1.0):
    """Report-only calm resting surface telemetry (art guidance only; never hard-fails)."""
    _need_np()
    min_frac = _validate_finite_scalar(min_frac, "min_frac", min_val=0.0)
    max_frac = _validate_finite_scalar(max_frac, "max_frac", min_val=0.0)
    a, m = np.asarray(areas, dtype=np.float64).ravel(), np.asarray(calm_mask).ravel()
    if len(a) != len(m):
        raise ValueError(f"areas ({len(a)}) and calm_mask ({len(m)}) length mismatch")
    if len(a) == 0:
        raise ValueError("check_calm_fraction: areas and calm_mask cannot be empty (refusing vacuous pass)")
    if not (0.0 <= min_frac <= max_frac <= 1.0):
        raise ValueError("Require 0.0 <= min_frac <= max_frac <= 1.0")
    if np.any(a < 0.0) or not np.all(np.isfinite(a)):
        raise ValueError("areas must be finite and non-negative")
    if m.dtype != np.bool_:
        m_f = m.astype(np.float64)
        if not np.all(np.isfinite(m_f)):
            raise ValueError("calm_mask must contain finite values")
    else:
        m_f = None
    total = float(np.sum(a))
    if total <= 0.0:
        return _result(
            True, 0.0, [min_frac, max_frac],
            report_only=True, in_guidance_band=False, calm_area=0.0, total_area=total,
            min_frac=min_frac, max_frac=max_frac,
        )
    weights = m.astype(np.float64) if m.dtype == np.bool_ else np.clip(m_f, 0.0, 1.0)
    calm = float(np.sum(a * weights))
    frac = calm / total
    in_band = bool(min_frac <= frac <= max_frac)
    return _result(
        True, frac, [min_frac, max_frac],
        report_only=True, in_guidance_band=in_band, calm_area=calm, total_area=total,
        min_frac=min_frac, max_frac=max_frac,
    )


def check_no_blown_pixels(rgb_u8, max_val=235, *, capture_kind="clay"):
    """Clay captures only: 0 px > max_val (235) highlight clipping guard (painted emission uses faction limits)."""
    _need_np()
    max_val_f = _validate_finite_scalar(max_val, "max_val", min_val=0.0)
    if capture_kind != "clay":
        raise ValueError(
            f"check_no_blown_pixels is for clay captures only (got capture_kind={capture_kind!r}); "
            "painted emission is judged by faction emission limits"
        )
    arr = np.asarray(rgb_u8)
    if np.issubdtype(arr.dtype, np.bool_) or not (
        np.issubdtype(arr.dtype, np.integer) or np.issubdtype(arr.dtype, np.floating)
    ):
        raise ValueError(f"check_no_blown_pixels requires numeric pixel array, got dtype {arr.dtype}")
    if np.issubdtype(arr.dtype, np.floating) and not np.all(np.isfinite(arr)):
        raise ValueError("check_no_blown_pixels received non-finite pixel values")
    if arr.size == 0:
        raise ValueError("check_no_blown_pixels: image array is empty (refusing vacuous pass)")
    has_ch = arr.ndim >= 2 and arr.shape[-1] in (3, 4)
    rgb = arr[..., :3] if has_ch else arr
    blown = np.any(rgb > max_val_f, axis=-1) if has_ch else (rgb > max_val_f)
    total, blown_n = int(blown.size), int(np.sum(blown))
    return _result(
        blown_n == 0, int(np.max(rgb)), int(max_val_f),
        blown_pixels=blown_n, total_pixels=total, blown_fraction=float(blown_n / total) if total else 0.0,
        scope="clay_captures_only", capture_kind="clay",
    )
