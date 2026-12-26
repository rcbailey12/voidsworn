"""Strict anti-stub quality assertions for Issue 3562 Stage 1 (Pick A) death flipbooks.

Pure Python (numpy + Pillow, zero bpy) so both the PC GPU packer and CI unit tests run the exact same checks.
"""
from __future__ import annotations

import numpy as np

from specs import ASSETS, DEFAULT_TILE, FRAMES, GRID


FORBIDDEN_MODES = ("cpu-smoke", "smoke", "draft", "stub", "placeholder")
FORBIDDEN_STATUSES = ("placeholder", "stub", "provisional", "cpu-smoke")
VALID_GPU_BACKENDS = ("OPTIX", "CUDA")


def measure_frame(rgba: np.ndarray, alpha_thresh: int = 16) -> dict:
    """Measure alpha framing, area coverage, border cleanliness, and luminance contrast on one tile."""
    if rgba.ndim != 3 or rgba.shape[2] != 4:
        raise ValueError(f"Expected HxWx4 RGBA array, got {rgba.shape}")
    h, w, _ = rgba.shape
    alpha = rgba[:, :, 3]
    rgb = rgba[:, :, :3].astype(np.float32)
    mask = alpha > alpha_thresh
    area_fill = float(mask.mean())
    max_alpha = int(alpha.max())

    border = np.concatenate([alpha[0, :], alpha[-1, :], alpha[:, 0], alpha[:, -1]])
    border_max_alpha = int(border.max())

    if mask.any():
        ys, xs = np.nonzero(mask)
        bw = int(xs.max() - xs.min() + 1)
        bh = int(ys.max() - ys.min() + 1)
        bbox_fill = float(max(bw / w, bh / h))
        vis_rgb = rgb[mask]
        luma = vis_rgb[:, 0] * 0.2126 + vis_rgb[:, 1] * 0.7152 + vis_rgb[:, 2] * 0.0722
        luma_p50 = float(np.percentile(luma, 50))
        luma_p95 = float(np.percentile(luma, 95))
        mean_rgb = [round(float(vis_rgb[:, c].mean()), 1) for c in range(3)]
        vis_alpha = alpha[mask].astype(np.float32) / 255.0
        vis_luma = luma * vis_alpha
        vis_luma_p50 = float(np.percentile(vis_luma, 50))
        vis_luma_p95 = float(np.percentile(vis_luma, 95))
        mean_vis_alpha = float(vis_alpha.mean())
        effective_area_fill = float(area_fill * mean_vis_alpha)
    else:
        bbox_fill = 0.0
        luma_p50 = 0.0
        luma_p95 = 0.0
        mean_rgb = [0.0, 0.0, 0.0]
        vis_luma_p50 = 0.0
        vis_luma_p95 = 0.0
        mean_vis_alpha = 0.0
        effective_area_fill = 0.0

    return {
        "max_alpha": max_alpha,
        "bbox_fill": round(bbox_fill, 4),
        "area_fill": round(area_fill, 4),
        "border_max_alpha": border_max_alpha,
        "luma_p50": round(luma_p50, 2),
        "luma_p95": round(luma_p95, 2),
        "vis_luma_p50": round(vis_luma_p50, 2),
        "vis_luma_p95": round(vis_luma_p95, 2),
        "mean_vis_alpha": round(mean_vis_alpha, 4),
        "effective_area_fill": round(effective_area_fill, 4),
        "mean_rgb": mean_rgb,
    }


def record_matches_live_spec(asset_key: str, rec: dict) -> bool:
    """True when a bake record was made with the simulation settings specs.py asks for today.

    The one rule for both users: bake_all.py drops carried-over records that fail it, and
    validate_manifest_provenance refuses to pack them (issues 4580 and 4612). The match is exact, so a
    Dec 24 wavelet bake (noise_scale 2) is as stale as one below the required resolution.
    """
    spec = ASSETS.get(asset_key)
    if spec is None:
        return False
    if spec["requires_mantaflow"]:
        # A simulated asset must state both settings. A missing one proves nothing.
        return rec.get("resolution") == spec["mantaflow_res"] and rec.get("noise_scale") == spec["noise_scale"]
    # A geometry-only asset has no simulation. It writes 0 or leaves the fields out.
    return not rec.get("resolution") and not rec.get("noise_scale")


def validate_manifest_provenance(
    manifest: dict,
    *,
    allow_cpu_selftest: bool = False,
    selected: list[str] | None = None,
) -> list[str]:
    """Reject cpu-smoke, placeholder, non-GPU or stale records in production manifests.

    `selected` names the assets being packed. Only those must match the live spec, because the packer
    leaves every other record out of its manifest. None checks them all.
    """
    errors: list[str] = []
    mode = str(manifest.get("mode", "")).strip().lower()
    status = str(manifest.get("status", "")).strip().lower()

    if not allow_cpu_selftest:
        if not mode or mode in FORBIDDEN_MODES or "cpu" in mode or "smoke" in mode:
            errors.append(f"Forbidden production bake mode: '{manifest.get('mode')}' (must be optix-full or cuda-full)")
        if not status or status in FORBIDDEN_STATUSES:
            errors.append(f"Forbidden manifest status: '{manifest.get('status')}' (must not be placeholder/stub)")
    else:
        if status in FORBIDDEN_STATUSES:
            errors.append(f"Forbidden manifest status even in selftest: '{manifest.get('status')}'")

    records = manifest.get("records") or {}
    if not isinstance(records, dict) or not records:
        errors.append("Manifest has no asset records")
        return errors

    for asset_key, rec in records.items():
        if asset_key not in ASSETS:
            errors.append(f"Unknown asset key in manifest: '{asset_key}'")
            continue
        spec = ASSETS[asset_key]
        rec_mode = str(rec.get("mode", "")).strip().lower()
        rec_status = str(rec.get("status", "")).strip().lower()
        backend = str(rec.get("backend", "")).strip().upper()
        devices = rec.get("device") or []
        if rec_status in FORBIDDEN_STATUSES:
            errors.append(f"{asset_key}: forbidden status '{rec.get('status')}'")
        if not allow_cpu_selftest:
            if not rec_mode or rec_mode in FORBIDDEN_MODES or "cpu" in rec_mode or "smoke" in rec_mode:
                errors.append(f"{asset_key}: forbidden mode '{rec.get('mode')}'")
            if backend not in VALID_GPU_BACKENDS:
                errors.append(f"{asset_key}: expected GPU backend OPTIX or CUDA, got '{backend}'")
            if not devices or any("CPU" == str(d).upper() for d in devices):
                errors.append(f"{asset_key}: missing real GPU device list: {devices}")
            if int(rec.get("tile", 0)) < DEFAULT_TILE:
                errors.append(f"{asset_key}: tile {rec.get('tile')} < required {DEFAULT_TILE}px")
            if (selected is None or asset_key in selected) and not record_matches_live_spec(asset_key, rec):
                errors.append(
                    f"{asset_key}: stale record, resolution={rec.get('resolution')} noise_scale={rec.get('noise_scale')} "
                    f"but specs.py needs resolution={spec['mantaflow_res']} noise_scale={spec['noise_scale']}; bake it again"
                )
    return errors


def select_hero_frame(metrics: list[dict]) -> tuple[int, float]:
    """Select the peak visual-drama hero frame over active detonation frames f00..f11.

    Weights alpha-weighted (premultiplied) median and p95 luminance against alpha-weighted
    area coverage so a solid luminous detonation frame reliably beats both cold dark late
    smoke (f12..f15) and nearly transparent high-RGB haze (e.g. white alpha-24 frames),
    while keeping peak_frame / peak_bbox_fill / peak_area_fill / max_luma_p95 untouched.
    """
    n = len(metrics)
    if n == 0:
        raise ValueError("Cannot select hero frame from an empty metrics list")
    active = list(range(0, min(n - 4, 12))) if n >= 8 else (list(range(0, n - 1)) if n >= 4 else list(range(n)))

    def _vis_stats(m: dict) -> tuple[float, float, float]:
        alpha_scale = m["max_alpha"] / 255.0
        vl50 = float(m.get("vis_luma_p50", m["luma_p50"] * alpha_scale))
        vl95 = float(m.get("vis_luma_p95", m["luma_p95"] * alpha_scale))
        eff_area = float(m.get("effective_area_fill", m["area_fill"] * alpha_scale))
        return vl50, vl95, eff_area

    def _score(idx: int) -> float:
        m = metrics[idx]
        if m["max_alpha"] < 24 or m["area_fill"] < 0.01:
            return -1.0
        vl50, vl95, eff_area = _vis_stats(m)
        if eff_area <= 0.0:
            return -1.0
        bright = 0.55 * (vl50 / 255.0) + 0.45 * (vl95 / 255.0)
        luma_weight = 0.08 + 0.92 * (bright ** 1.35)
        mid_bias = 1.0 - 0.18 * abs(idx - 6) / 6.0
        return float((eff_area ** 0.65) * luma_weight * mid_bias)

    def _rank(idx: int) -> tuple[float, float, float, float]:
        vl50, vl95, eff_area = _vis_stats(metrics[idx])
        return (_score(idx), vl50, vl95, eff_area)

    best_idx = max(active, key=_rank)
    best_score = _score(best_idx)
    if best_score < 0.0 or (
        metrics[best_idx]["max_alpha"] < 64
        and any(m["max_alpha"] >= 64 and _score(i) >= 0.0 for i, m in enumerate(metrics))
    ):
        best_idx = max(range(n), key=_rank)
        best_score = max(0.0, _score(best_idx))
    return best_idx, round(best_score, 4)


def evaluate_asset_frames(
    asset_key: str,
    frames_rgba: list[np.ndarray],
    *,
    allow_cpu_selftest: bool = False,
) -> dict:
    """Measure all 16 frames of one asset and check strict anti-stub visual framing gates."""
    if asset_key not in ASSETS:
        raise ValueError(f"Unknown asset key: {asset_key}")
    spec = ASSETS[asset_key]
    errors: list[str] = []

    if len(frames_rgba) != FRAMES:
        errors.append(f"{asset_key}: expected {FRAMES} frames, got {len(frames_rgba)}")
        return {"asset": asset_key, "pass": False, "errors": errors, "frames": []}

    tile = frames_rgba[0].shape[0]
    for i, arr in enumerate(frames_rgba):
        if arr.shape != (tile, tile, 4):
            errors.append(f"{asset_key}: frame {i:02d} shape {arr.shape} != ({tile}, {tile}, 4)")

    if not allow_cpu_selftest and tile < DEFAULT_TILE:
        errors.append(f"{asset_key}: tile size {tile}px < required {DEFAULT_TILE}px")

    metrics = [measure_frame(arr) for arr in frames_rgba]
    nonempty = sum(1 for m in metrics if m["max_alpha"] >= 24 and m["area_fill"] >= 0.01)
    peak_idx = max(range(FRAMES), key=lambda idx: (metrics[idx]["bbox_fill"], metrics[idx]["area_fill"]))
    hero_idx, hero_score = select_hero_frame(metrics)
    max_alpha_all = max(m["max_alpha"] for m in metrics)
    max_border_all = max(m["border_max_alpha"] for m in metrics)
    max_luma_p95 = max(m["luma_p95"] for m in metrics)
    peak_area_all = max(m["area_fill"] for m in metrics)
    peak_bbox_all = max(m["bbox_fill"] for m in metrics)

    # Measure mean frame-to-frame visible evolution from both alpha and alpha-weighted RGB
    # (rgb * alpha) so frozen static frames and hidden-RGB changes under alpha == 0 both yield 0.0,
    # without diluting dark-smoke/obsidian silhouettes by 4x channel averaging.
    deltas = []
    alpha_deltas = []
    rgb_vis_deltas = []
    for i in range(FRAMES - 1):
        f0 = frames_rgba[i].astype(np.float32) / 255.0
        f1 = frames_rgba[i + 1].astype(np.float32) / 255.0
        a0 = f0[:, :, 3:4]
        a1 = f1[:, :, 3:4]
        ad = float(np.abs(a1 - a0).mean())
        rd = float(np.abs(f1[:, :, :3] * a1 - f0[:, :, :3] * a0).mean())
        alpha_deltas.append(ad)
        rgb_vis_deltas.append(rd)
        deltas.append(max(ad, rd))
    mean_delta = float(np.mean(deltas)) if deltas else 0.0
    mean_alpha_delta = float(np.mean(alpha_deltas)) if alpha_deltas else 0.0
    mean_rgb_vis_delta = float(np.mean(rgb_vis_deltas)) if rgb_vis_deltas else 0.0

    if nonempty < spec["min_nonempty_frames"]:
        errors.append(
            f"{asset_key}: only {nonempty}/{FRAMES} non-empty frames (need >= {spec['min_nonempty_frames']})"
        )
    if max_alpha_all < spec["min_peak_alpha"]:
        errors.append(f"{asset_key}: peak alpha {max_alpha_all} < required {spec['min_peak_alpha']}")
    if peak_bbox_all < spec["min_peak_bbox_fill"]:
        errors.append(
            f"{asset_key}: peak bbox fill {peak_bbox_all:.3f} < floor {spec['min_peak_bbox_fill']:.2f} "
            "(too small or dot-like)"
        )
    if peak_bbox_all > spec["max_peak_bbox_fill"]:
        errors.append(
            f"{asset_key}: peak bbox fill {peak_bbox_all:.3f} > ceiling {spec['max_peak_bbox_fill']:.2f} "
            "(risk of clipping tile edges)"
        )
    if peak_area_all < spec["min_peak_area_fill"]:
        errors.append(
            f"{asset_key}: peak visible area fill {peak_area_all:.3f} < floor {spec['min_peak_area_fill']:.2f} "
            "(looks like a sparse stub/dot)"
        )
    if peak_area_all > spec["max_peak_area_fill"]:
        errors.append(
            f"{asset_key}: peak visible area fill {peak_area_all:.3f} > ceiling {spec['max_peak_area_fill']:.2f} "
            "(overfilled solid square)"
        )
    if max_border_all > spec["max_border_alpha"]:
        errors.append(
            f"{asset_key}: artwork touches tile border (border max alpha={max_border_all} > {spec['max_border_alpha']})"
        )
    if max_luma_p95 < spec["min_luma_p95"]:
        errors.append(
            f"{asset_key}: peak luminance p95={max_luma_p95:.1f} < required {spec['min_luma_p95']} (too dim/flat)"
        )
    if mean_delta < spec["min_temporal_delta"]:
        errors.append(
            f"{asset_key}: mean frame-to-frame visible RGBA delta {mean_delta:.4f} < {spec['min_temporal_delta']} (static/frozen)"
        )

    return {
        "asset": asset_key,
        "faction_id": spec["faction_id"],
        "faction_name": spec["faction_name"],
        "gate_scope": "peak_anti_stub_pass",
        "gate_note": "Peak-frame bbox/area framing plus non-empty progression across 16 frames (startup/fade frames may be smaller than peak).",
        "tile": tile,
        "atlas_size": tile * GRID,
        "pass": len(errors) == 0,
        "errors": errors,
        "nonempty_frames": nonempty,
        "peak_frame": peak_idx,
        "hero_frame": hero_idx,
        "hero_score": hero_score,
        "peak_bbox_fill": round(peak_bbox_all, 4),
        "peak_area_fill": round(peak_area_all, 4),
        "peak_alpha": max_alpha_all,
        "border_max_alpha": max_border_all,
        "max_luma_p95": round(max_luma_p95, 2),
        "mean_temporal_delta": round(mean_delta, 4),
        "mean_alpha_delta": round(mean_alpha_delta, 4),
        "mean_rgb_vis_delta": round(mean_rgb_vis_delta, 4),
        "frames": metrics,
    }
