"""Strict Anti-Stub Provenance and Peak Framing Gate for Issue 3563 Stage 1 Combat VFX.

Enforces:
  1. Provenance anti-stub guard: rejects cpu-smoke, placeholder, stub modes/statuses,
     and CPU render backends (unless allow_cpu_selftest=True for isolated TEMP unit tests).
  2. Peak framing & coverage guard (gate_scope="peak_anti_stub_pass"):
     - Peak bounding-box span across 16 frames within [55%, 80%] of tile edge.
     - Peak visible area >= 12% of tile pixels (rejects 0.1%-2.8% dot stubs).
     - Zero tile-border clipping: border_max_alpha <= 8 on EVERY frame 0..15.
     - Active non-empty progression across 16 frames (rejects 1-frame / 15-empty atlases).
     - Temporal motion delta > threshold (rejects frozen/static sequences).
"""

import numpy as np

GATE_SCOPE = "peak_anti_stub_pass"
GATE_NOTE = (
    "Peak-frame anti-stub framing gate: enforces peak bbox span 55-80%, "
    "peak visible area >= 12%, zero border clipping (border_max_alpha <= 8 on all 16 frames), "
    "non-empty progression across 16 frames, and inter-frame temporal motion delta; "
    "ignition lead-in and late fade-out frames may intentionally occupy less than peak bounds."
)

FORBIDDEN_MODES = frozenset(("cpu-smoke", "placeholder", "stub", "fallback", "cpu-fallback"))
FORBIDDEN_STATUSES = frozenset(("placeholder", "stub", "empty", "failed"))
ALLOWED_GPU_BACKENDS = frozenset(("OPTIX", "CUDA"))

ALPHA_VISIBLE_THRESHOLD = 16
MIN_PEAK_BBOX_FRAC = 0.55
MAX_PEAK_BBOX_FRAC = 0.80
MIN_PEAK_VISIBLE_AREA_PCT = 12.0
MAX_BORDER_ALPHA = 8
MIN_NONEMPTY_FRAMES = 10
MIN_TEMPORAL_DELTA = 0.012


def validate_provenance(record, allow_cpu_selftest=False):
    """Return a list of provenance errors for one asset bake record."""
    errors = []
    if not isinstance(record, dict):
        return ["missing or invalid bake record dictionary"]

    mode = str(record.get("mode", "")).strip().lower()
    status = str(record.get("status", "baked")).strip().lower()
    backend = str(record.get("render_backend", "")).strip().upper()
    devices = record.get("render_devices", record.get("device", []))
    if isinstance(devices, str):
        devices = [devices]

    if not mode:
        errors.append("provenance missing 'mode' field")
    elif mode in FORBIDDEN_MODES:
        errors.append(f"forbidden stub mode '{mode}'")
    elif mode == "cpu-selftest" and not allow_cpu_selftest:
        errors.append("cpu-selftest mode refused outside --allow-cpu-selftest")

    if status in FORBIDDEN_STATUSES:
        errors.append(f"forbidden stub status '{status}'")

    if "sim_solver" not in record:
        errors.append("provenance missing separate 'sim_solver' field")

    if not allow_cpu_selftest:
        if backend not in ALLOWED_GPU_BACKENDS:
            errors.append(
                f"render_backend '{backend or 'missing'}' is not GPU (required OPTIX or CUDA)"
            )
        if not devices or any("CPU" in str(d).upper() for d in devices):
            errors.append(f"CPU device detected in GPU bake provenance: {devices}")
    else:
        if not backend:
            errors.append("provenance missing 'render_backend' field")

    return errors


def measure_frame_rgba(rgba):
    """Compute bounding-box coverage, visible area %, border alpha, and brightness for one frame."""
    arr = np.asarray(rgba, dtype=np.uint8)
    if arr.ndim != 3 or arr.shape[2] != 4 or arr.shape[0] != arr.shape[1]:
        raise ValueError(f"Expected square HxWx4 RGBA frame, got shape {arr.shape}")

    tile = int(arr.shape[0])
    alpha = arr[:, :, 3]
    max_alpha = int(alpha.max())

    top = int(alpha[0, :].max())
    bottom = int(alpha[-1, :].max())
    left = int(alpha[:, 0].max())
    right = int(alpha[:, -1].max())
    border_max_alpha = max(top, bottom, left, right)

    mask = alpha > ALPHA_VISIBLE_THRESHOLD
    vis_px = int(mask.sum())
    vis_pct = (vis_px * 100.0) / float(tile * tile)

    if vis_px > 0:
        ys, xs = np.nonzero(mask)
        bbox_w = int(xs.max() - xs.min() + 1)
        bbox_h = int(ys.max() - ys.min() + 1)
        bbox_w_frac = bbox_w / float(tile)
        bbox_h_frac = bbox_h / float(tile)
        bbox_max_frac = max(bbox_w_frac, bbox_h_frac)
        rgb = arr[:, :, :3].astype(np.float32) / 255.0
        luma = float(rgb[mask].mean())
    else:
        bbox_w_frac = 0.0
        bbox_h_frac = 0.0
        bbox_max_frac = 0.0
        luma = 0.0

    return {
        "tile": tile,
        "max_alpha": max_alpha,
        "visible_pixels": vis_px,
        "visible_area_pct": round(vis_pct, 3),
        "bbox_w_frac": round(bbox_w_frac, 4),
        "bbox_h_frac": round(bbox_h_frac, 4),
        "bbox_max_frac": round(bbox_max_frac, 4),
        "border_max_alpha": border_max_alpha,
        "mean_visible_luma": round(luma, 4),
    }


def evaluate_sequence(asset_id, frames_rgba, record, allow_cpu_selftest=False):
    """Evaluate all 16 RGBA frames plus bake provenance against the Stage 1 anti-stub gate."""
    failures = list(validate_provenance(record, allow_cpu_selftest=allow_cpu_selftest))

    if len(frames_rgba) != 16:
        failures.append(f"expected 16 frames, got {len(frames_rgba)}")
        return {
            "asset_id": asset_id,
            "passed": False,
            "gate_scope": GATE_SCOPE,
            "gate_note": GATE_NOTE,
            "metrics": {},
            "per_frame": [],
            "failures": failures,
        }

    per_frame = [measure_frame_rgba(frame) for frame in frames_rgba]
    tile = per_frame[0]["tile"]
    if any(m["tile"] != tile for m in per_frame):
        failures.append("inconsistent tile sizes across 16 frames")

    peak_bbox_frame = max(range(16), key=lambda i: per_frame[i]["bbox_max_frac"])
    peak_bbox_frac = per_frame[peak_bbox_frame]["bbox_max_frac"]

    peak_area_frame = max(range(16), key=lambda i: per_frame[i]["visible_area_pct"])
    peak_visible_area_pct = per_frame[peak_area_frame]["visible_area_pct"]

    worst_border_frame = max(range(16), key=lambda i: per_frame[i]["border_max_alpha"])
    max_border_alpha = per_frame[worst_border_frame]["border_max_alpha"]

    nonempty_frames = sum(
        1 for m in per_frame if m["visible_area_pct"] >= 0.5 and m["max_alpha"] >= 32
    )

    deltas = []
    for i in range(15):
        a = np.asarray(frames_rgba[i], dtype=np.float32) / 255.0
        b = np.asarray(frames_rgba[i + 1], dtype=np.float32) / 255.0
        a_vis = np.concatenate((a[..., :3] * a[..., 3:4], a[..., 3:4]), axis=-1)
        b_vis = np.concatenate((b[..., :3] * b[..., 3:4], b[..., 3:4]), axis=-1)
        deltas.append(float(np.abs(b_vis - a_vis).mean()))
    mean_temporal_delta = float(sum(deltas) / len(deltas)) if deltas else 0.0
    max_temporal_delta = float(max(deltas)) if deltas else 0.0

    # Framing & anti-stub gate assertions
    if peak_bbox_frac < MIN_PEAK_BBOX_FRAC:
        failures.append(
            f"peak bbox too small: {peak_bbox_frac * 100.0:.1f}% < {MIN_PEAK_BBOX_FRAC * 100.0:.0f}% "
            f"(frame f{peak_bbox_frame:02d})"
        )
    if peak_bbox_frac > MAX_PEAK_BBOX_FRAC:
        failures.append(
            f"peak bbox too large: {peak_bbox_frac * 100.0:.1f}% > {MAX_PEAK_BBOX_FRAC * 100.0:.0f}% "
            f"(frame f{peak_bbox_frame:02d})"
        )
    if peak_visible_area_pct < MIN_PEAK_VISIBLE_AREA_PCT:
        failures.append(
            f"peak visible area too low (stub/dot): {peak_visible_area_pct:.2f}% < {MIN_PEAK_VISIBLE_AREA_PCT:.1f}% "
            f"(frame f{peak_area_frame:02d})"
        )
    if max_border_alpha > MAX_BORDER_ALPHA:
        failures.append(
            f"border clipping detected: border_max_alpha={max_border_alpha} > {MAX_BORDER_ALPHA} "
            f"(frame f{worst_border_frame:02d})"
        )
    if nonempty_frames < MIN_NONEMPTY_FRAMES:
        failures.append(
            f"insufficient active frames across flipbook: {nonempty_frames}/16 < {MIN_NONEMPTY_FRAMES}"
        )
    if mean_temporal_delta < MIN_TEMPORAL_DELTA:
        failures.append(
            f"insufficient temporal motion delta: {mean_temporal_delta:.4f} < {MIN_TEMPORAL_DELTA:.4f}"
        )

    metrics = {
        "tile": tile,
        "frames": 16,
        "peak_bbox_frac": round(peak_bbox_frac, 4),
        "peak_bbox_pct": round(peak_bbox_frac * 100.0, 2),
        "peak_bbox_frame": peak_bbox_frame,
        "peak_visible_area_pct": round(peak_visible_area_pct, 2),
        "peak_area_frame": peak_area_frame,
        "max_border_alpha": max_border_alpha,
        "worst_border_frame": worst_border_frame,
        "nonempty_frames": nonempty_frames,
        "mean_temporal_delta": round(mean_temporal_delta, 4),
        "max_temporal_delta": round(max_temporal_delta, 4),
    }
    return {
        "asset_id": asset_id,
        "passed": len(failures) == 0,
        "gate_scope": GATE_SCOPE,
        "gate_note": GATE_NOTE,
        "metrics": metrics,
        "per_frame": per_frame,
        "failures": failures,
    }
