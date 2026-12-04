"""Compose provenance-checked look-dev sheets and native battle frames for issue #2662."""

import argparse
import json
import math
import sys
import tempfile
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

sys.dont_write_bytecode = True

RULEBOOK_3_9_CEILING_MS = 12.5
MIN_VALID_BENCH_SAMPLES = 60
MIN_RADIANCE_SHEAR_FRAMES = 60
MIN_RADIANCE_HOLD_FRAMES = 24
PREVIEW_4K_GPU_CEILING_MS = 12.5
PREVIEW_4K_ROWS = tuple(f"hs3_p1_stb_{motion}_c{camera}" for motion in ("static", "anim") for camera in (170, 26))
PREVIEW_4K_SPREAD_ROWS = ("p1_veil_c26", "nebula_bank_c170")
GODOT_FORMAT_RGBA8 = 5
GODOT_FORMAT_RGBAH = 15
SPREAD_SEEDS = (2662, 2663, 2664)
SPREAD_VIEWS = (("hs", "Hollow Sun", 170), ("gal", "P1 in dust", 26), ("bank", "Nebula bank", 170))
CONTEXT_VIEWS = (("hs", "Hollow Sun"), ("gal", "P1 galaxy"))
CONTEXT_SIZE = (1920, 1080)
SPREAD_SUN_MIN_DEG = 101.0
P1_BANK_OFFSET_DEG = (5.0, 14.0)
# Verified run 7 HS3 native 420x420 crop, capture rev 73052af01c7ab88a5c24e88f59981f8d9935a2b3.
# This includes the bloom and dark shadow, not just an average of the lit ring pixels.
RUN7_HS3_MEAN_LINEAR_LUMA = 0.0685051013


def font(size: int):
    try:
        return ImageFont.load_default(size=size)
    except TypeError:
        return ImageFont.load_default()


def open_clean(pictures, path: Path) -> tuple[Image.Image, list]:
    """Open a provenance-stamped PNG and strip its appended footer so only rendered pixels enter the sheet."""
    img = pictures.open(path)
    recs = pictures.take_sources()
    if recs and "stamp_box" in recs[0]:
        y_cut = int(recs[0]["stamp_box"][1])
        if 0 < y_cut < img.height:
            img = img.crop((0, 0, img.width, y_cut))
    return img.convert("RGB"), recs


def contrast_x12(img: Image.Image) -> Image.Image:
    """The same linear-light dark-tail stretch on every control, with a soft highlight shoulder."""
    srgb = np.asarray(img, dtype=np.float32) / 255.0
    linear = np.where(srgb <= 0.04045, srgb / 12.92, ((srgb + 0.055) / 1.055) ** 2.4)
    exposed = linear * 12.0
    mapped = exposed / (1.0 + exposed)
    out = np.where(mapped <= 0.0031308, mapped * 12.92, 1.055 * mapped ** (1.0 / 2.4) - 0.055)
    return Image.fromarray(np.rint(out * 255.0).astype(np.uint8), mode="RGB")


def contain_tile(img: Image.Image, tw: int, th: int) -> Image.Image:
    canvas = Image.new("RGB", (tw, th), (8, 10, 16))
    fit = img.copy()
    fit.thumbnail((tw, th), Image.Resampling.LANCZOS)
    canvas.paste(fit, ((tw - fit.width) // 2, (th - fit.height) // 2))
    return canvas


def galaxy_tile(img: Image.Image, tw: int, th: int) -> Image.Image:
    """Fit the whole galaxy above a matched native-pixel inset into the dust and star knots."""
    tile = contain_tile(img, tw, th)
    split = th * 2 // 3
    tile.paste(contain_tile(img, tw, split), (0, 0))
    cx, cy = int(img.width * 0.63), int(img.height * 0.53)
    inset = img.crop((cx - tw // 2, cy, cx - tw // 2 + tw, cy + th - split))
    tile.paste(inset, (0, split))
    return tile


def shadow_patch_rgb(img: Image.Image) -> list[float]:
    """Darkest 16x16 mean inside the HS3 shadow, not out in background space."""
    cx, cy = img.width // 2, img.height // 2
    if min(cx, cy) < 32:
        return [math.inf] * 3
    arr = np.asarray(img, dtype=np.float32)
    patches = [arr[cy + y:cy + y + 16, cx + x:cx + x + 16].mean(axis=(0, 1))
               for y in range(-24, 9, 2) for x in range(-24, 9, 2)
               if (x + 8) ** 2 + (y + 8) ** 2 <= 16 ** 2]
    return min(patches, key=lambda rgb: float(max(rgb))).round(2).tolist()


def hs3_mean_linear_luma(img: Image.Image) -> float:
    if img.size != (420, 420):
        raise ValueError("HS3 brightness check requires the native 420x420 4K crop")
    s = np.asarray(img, dtype=np.float64) / 255.0
    lin = np.where(s <= 0.04045, s / 12.92, ((s + 0.055) / 1.055) ** 2.4)
    return float((lin @ np.array([0.2126, 0.7152, 0.0722])).mean())


def fit_tile(img: Image.Image, tw: int, th: int, native_crop: bool = False) -> Image.Image:
    if native_crop:
        cx, cy = img.width // 2, img.height // 2
        x0 = max(0, cx - tw // 2)
        y0 = max(0, cy - th // 2)
        cropped = img.crop((x0, y0, min(img.width, x0 + tw), min(img.height, y0 + th)))
        if cropped.size == (tw, th):
            return cropped
        canvas = Image.new("RGB", (tw, th), (8, 10, 16))
        canvas.paste(cropped, ((tw - cropped.width) // 2, (th - cropped.height) // 2))
        return canvas
    return img.resize((tw, th), Image.Resampling.LANCZOS)


def make_histogram_tile(img: Image.Image, tw: int, th: int) -> Image.Image:
    """Render a compact luminance histogram + squint-test blur tile proving bloom discipline."""
    out = Image.new("RGB", (tw, th), (12, 15, 22))
    half_w = tw // 2 - 6
    squint = img.resize((half_w, th - 26), Image.Resampling.LANCZOS).filter(ImageFilter.GaussianBlur(radius=4.5))
    out.paste(squint, (4, 22))
    draw = ImageDraw.Draw(out)
    f_lbl = font(11)
    draw.text((6, 5), "Squint test (ships lead)", font=f_lbl, fill="#dce7f2")

    arr = np.asarray(img, dtype=np.float32) / 255.0
    lum = arr[..., 0] * 0.2126 + arr[..., 1] * 0.7152 + arr[..., 2] * 0.0722
    hist, _ = np.histogram(lum, bins=64, range=(0.0, 1.0))
    hist = np.log1p(hist.astype(np.float32))
    hmax = max(float(hist.max()), 1.0)
    hx0 = half_w + 10
    hw = tw - hx0 - 6
    hy1 = th - 18
    hh = th - 46
    draw.text((hx0, 5), "Luminance log-hist (HS3)", font=f_lbl, fill="#dce7f2")
    draw.rectangle((hx0, 22, hx0 + hw, hy1), outline="#334155")
    bw = max(1, hw // 64)
    for i, val in enumerate(hist):
        bh = int((val / hmax) * (hh - 2))
        x = hx0 + i * bw
        col = "#f59e0b" if i >= 50 else "#60a5fa"
        draw.rectangle((x, hy1 - bh, x + max(1, bw - 1), hy1), fill=col)
    p99 = float(np.percentile(lum, 99.0))
    bright_pct = float((lum > 0.85).mean() * 100.0)
    draw.text((hx0, hy1 + 3), f"p99={p99:.2f}  >0.85={bright_pct:.2f}%", font=f_lbl, fill="#cbd5e1")
    return out


def _check_shear_run(run: dict) -> dict:
    if not isinstance(run, dict):
        return {"passed": False, "frames_checked": 0, "cubemap_refreshes": -1, "positive_control_fired": False, "instrumented_real_sky_shader": False}
    real_sh = run.get("instrumented_real_sky_shader") is True
    frames = _valid_samples(run.get("frames_checked"))
    refreshes_raw = run.get("cubemap_refreshes")
    refreshes = int(refreshes_raw) if isinstance(refreshes_raw, int) and not isinstance(refreshes_raw, bool) else -1
    ctrl_ok = run.get("positive_control_fired") is True
    held = _valid_samples(run.get("hold_frames_checked"))
    passed = (real_sh and frames >= MIN_RADIANCE_SHEAR_FRAMES and held >= MIN_RADIANCE_HOLD_FRAMES
              and refreshes == 0 and ctrl_ok and run.get("late_dirty_injected") is False)
    return {
        "passed": passed,
        "instrumented_real_sky_shader": real_sh,
        "frames_checked": frames,
        "cubemap_refreshes": refreshes,
        "positive_control_fired": ctrl_ok,
        "r_t0": run.get("r_t0"),
        "hold_frames_checked": held,
        "r_after_hold": run.get("r_after_hold"),
        "r_after_dirty": run.get("r_after_dirty"),
    }


def check_radiance_probe(rad: dict) -> dict:
    """Validate isolated Sun-only and Galaxy-only presence plus per-landmark real AT_CUBEMAP_PASS refresh counts."""
    if not isinstance(rad, dict):
        return {"passes_radiance_proof": False}
    proc_inc = rad.get("process_mode_incremental") is True
    refl_sky = rad.get("reflection_source_sky") is True
    sun_present = rad.get("sun_present_in_cubemap") is True
    gal_present = rad.get("galaxy_present_in_cubemap") is True
    sun_shear = _check_shear_run(rad.get("sun_only_shear", {}))
    gal_shear = _check_shear_run(rad.get("gal_only_shear", {}))
    late = _as_dict(rad.get("late_dirty_negative"))
    late_run = _check_shear_run(late)
    early = late.get("refreshes_before_hold")
    negative_ok = (late.get("late_dirty_injected") is True and late.get("passed") is False
                   and late_run["instrumented_real_sky_shader"]
                   and late_run["frames_checked"] >= MIN_RADIANCE_SHEAR_FRAMES
                   and late_run["hold_frames_checked"] >= MIN_RADIANCE_HOLD_FRAMES
                   and type(early) is int and early == 0 and late_run["cubemap_refreshes"] > 0
                   and late_run["positive_control_fired"])
    shear_px = _as_dict(rad.get("shear_60f_sphere_diff")).get("changed_pixels")
    shear_still_ok = type(shear_px) is int and shear_px == 0
    ok = all((proc_inc, refl_sky, sun_present, gal_present, sun_shear["passed"], gal_shear["passed"],
              shear_still_ok, negative_ok))
    return {
        "passes_radiance_proof": ok,
        "process_mode_incremental": proc_inc,
        "reflection_source_sky": refl_sky,
        "sun_present_in_cubemap": sun_present,
        "galaxy_present_in_cubemap": gal_present,
        "sun_only_shear": sun_shear,
        "gal_only_shear": gal_shear,
        "shear_still_ok": shear_still_ok,
        "late_dirty_negative_ok": negative_ok,
    }


def make_radiance_metrics_tile(rad: dict, rad_check: dict, tw: int, th: int) -> Image.Image:
    """Render isolated Sun-only and Galaxy-only real cubemap refresh counts as a crisp card."""
    out = Image.new("RGB", (tw, th), (14, 19, 28))
    draw = ImageDraw.Draw(out)
    draw.rectangle((1, 1, tw - 2, th - 2), outline="#334155")
    f_hd = font(13)
    f_tx = font(11)
    sun_d = rad.get("sun_only_sphere_diff", {})
    gal_d = rad.get("gal_only_sphere_diff", {})
    s_sh = rad_check.get("sun_only_shear", {})
    g_sh = rad_check.get("gal_only_shear", {})
    ok = rad_check.get("passes_radiance_proof", False)
    lines = [
        (f"Real Cubemap Pass Proof: {'PASS' if ok else 'FAIL'}", "#86efac" if ok else "#fca5a5", f_hd),
        (f"Sun-only presence: {rad_check.get('sun_present_in_cubemap')} (d={sun_d.get('max_diff', 0):.3f})", "#86efac" if rad_check.get("sun_present_in_cubemap") else "#fca5a5", f_tx),
        (f"Sun-only 60f refreshes: {s_sh.get('cubemap_refreshes', -1)}/{s_sh.get('frames_checked', 0)}f (ctrl={s_sh.get('positive_control_fired')})", "#86efac" if s_sh.get("passed") else "#fca5a5", f_tx),
        (f"P1-only presence: {rad_check.get('galaxy_present_in_cubemap')} (d={gal_d.get('max_diff', 0):.3f})", "#86efac" if rad_check.get("galaxy_present_in_cubemap") else "#fca5a5", f_tx),
        (f"P1-only 60f refreshes: {g_sh.get('cubemap_refreshes', -1)}/{g_sh.get('frames_checked', 0)}f (ctrl={g_sh.get('positive_control_fired')})", "#86efac" if g_sh.get("passed") else "#fca5a5", f_tx),
        (f"Sun r0/dirty={s_sh.get('r_t0')}/{s_sh.get('r_after_dirty')} P1={g_sh.get('r_t0')}/{g_sh.get('r_after_dirty')}", "#cbd5e1", f_tx),
        (f"INCREMENTAL={rad_check.get('process_mode_incremental')} SKY={rad_check.get('reflection_source_sky')}", "#94a3b8", f_tx),
    ]
    y = 12
    for txt, col, fnt in lines:
        draw.text((10, y), txt, font=fnt, fill=col)
        y += 26
    return out


def _valid_pos_float(val) -> float | None:
    if val is None or isinstance(val, bool):
        return None
    try:
        f = float(val)
    except (TypeError, ValueError):
        return None
    if not math.isfinite(f) or f <= 0.0:
        return None
    return f


def _valid_samples(val) -> int:
    if val is None or isinstance(val, bool):
        return 0
    try:
        n = int(val)
    except (TypeError, ValueError):
        return 0
    return n if n > 0 else 0


def _as_dict(value) -> dict:
    return value if isinstance(value, dict) else {}


def read_receipt(path: Path) -> dict:
    try:
        return _as_dict(json.loads(path.read_text(encoding="utf-8")))
    except (OSError, ValueError):
        return {}


def angle_deg(a, b) -> float:
    cosine = sum(x * y for x, y in zip(a, b)) / (math.hypot(*a) * math.hypot(*b))
    return math.degrees(math.acos(max(-1.0, min(1.0, cosine))))


def spread_layouts(receipt: dict) -> list:
    layouts = receipt.get("layouts")
    if not isinstance(layouts, list) or tuple(_as_dict(row).get("seed") for row in layouts) != SPREAD_SEEDS:
        raise ValueError("Sheet G requires all three consecutive battle seeds")
    previous = None
    for row in layouts:
        views = _as_dict(row.get("views"))
        directions = []
        for tag, _, camera in SPREAD_VIEWS:
            view = _as_dict(views.get(tag))
            expected = f"spread_{row['seed']}_{tag}_c{camera}.png"
            if view.get("file") != expected or view.get("camera") != camera or view.get("hud_clear") is not True:
                raise ValueError(f"Missing HUD-clear frame {expected}")
            d = view.get("dir")
            if (not isinstance(d, list) or len(d) != 3 or not all(type(x) in (int, float) for x in d)
                    or math.hypot(d[0], d[2]) < 1e-5
                    or not math.isclose(math.hypot(*d), 1, abs_tol=1e-5)):
                raise ValueError(f"Invalid dome direction for {expected}")
            directions.append(d)
        sun, galaxy, bank = directions
        for target, name in ((galaxy, "P1"), (bank, "its gas bank")):
            horizontal = angle_deg((sun[0], sun[2]), (target[0], target[2]))
            if min(angle_deg(sun, target), horizontal) <= SPREAD_SUN_MIN_DEG:
                raise ValueError(f"Sun and {name} too close in seed {row['seed']}")
        if not P1_BANK_OFFSET_DEG[0] < angle_deg(galaxy, bank) < P1_BANK_OFFSET_DEG[1]:
            raise ValueError(f"P1 is not embedded at the edge of its gas bank in seed {row['seed']}")
        if previous == directions:
            raise ValueError("Neighbouring seeds have the same sky layout")
        previous = directions
    return layouts


def context_pose(view: dict, camera: int, searched: bool, expected: str) -> dict:
    pose = _as_dict(view.get("pose"))
    target = pose.get("target")
    if (view.get("searched") is not searched or pose.get("zoom") != camera
            or not isinstance(target, list) or len(target) != 3
            or not all(type(x) in (int, float) and math.isfinite(x)
                       for x in (pose.get("yaw"), pose.get("pitch"), pose.get("zoom"), *target))):
        raise ValueError(f"Sheet H has no valid camera pose receipt for {expected}")
    return dict(pose, searched=searched)


def context_frames(receipt: dict, spread: list, require_close_board: bool = False,
                   require_default: bool = False) -> list:
    layouts = receipt.get("layouts")
    if not isinstance(layouts, list) or tuple(_as_dict(row).get("seed") for row in layouts) != SPREAD_SEEDS:
        raise ValueError("Sheet H requires all three battle seeds")
    results = []
    for row, dome in zip(layouts, spread):
        seed = row["seed"]
        frames = _as_dict(row.get("frames"))
        if require_default:
            entry = _as_dict(frames.get("default_c170"))
            view = _as_dict(entry.get("view"))
            expected = f"spread_{seed}_default_c170.png"
            if (view.get("file") != expected or view.get("camera") != 170 or entry.get("size") != list(CONTEXT_SIZE)):
                raise ValueError(f"Sheet H requires the native default battle frame: {expected}")
            pose = context_pose(view, 170, False, expected)
            results.append((seed, "Default view", 170, expected, f"sheet_H_{seed}_default_c170.png", pose))
        for camera in (170, 26):
            for tag, label in CONTEXT_VIEWS:
                key = f"{tag}_c{camera}"
                entry = _as_dict(frames.get(key))
                expected = f"spread_{seed}_{key}.png"
                view = _as_dict(entry.get("view"))
                if (view.get("file") != expected or view.get("camera") != camera or view.get("hud_clear") is not True
                        or ((camera == 170 or require_close_board) and entry.get("board_clear") is not True)
                        or entry.get("size") != list(CONTEXT_SIZE) or view.get("dir") != dome["views"][tag]["dir"]):
                    raise ValueError(f"Sheet H requires an unobstructed, native battle frame: {expected}")
                pose = context_pose(view, camera, True, expected) if require_default else None
                results.append((seed, label, camera, view["file"], f"sheet_H_{seed}_{key}.png", pose))
    return results


def save_context_frame(pictures, verify, raw_dir: Path, review_dir: Path, candidate: str, run_label: str, frame: tuple) -> Path:
    seed, label, camera, source, name, pose = frame
    img, records = open_clean(pictures, raw_dir / source)
    if img.size != CONTEXT_SIZE or not records or any(rec["source_commit"] != candidate for rec in records):
        raise ValueError(f"Sheet H frame has the wrong size or revision: {source}")
    # The title and provenance have their own space. Never resize or cover a battle pixel.
    panel = Image.new("RGB", (img.width, img.height + 144), (12, 15, 22))
    panel.paste(img, (0, 36))
    ImageDraw.Draw(panel).text((12, 8), f"{run_label} | Sheet H | Seed {seed} | {label} | Cam {camera} | HUD on",
                               font=font(18), fill="white")
    out = review_dir / name
    record = pictures.save(panel, out, sources=records)
    if pose is not None:
        record["camera_pose"] = pose
        out.with_name(out.name + ".provenance.json").write_text(json.dumps(record, indent=2) + "\n", encoding="utf-8")
    if verify(out)["stamp_box"][1] < img.height + 36:
        raise ValueError(f"Sheet H provenance covers battle pixels: {out.name}")
    return out


def check_preview_4k(doc: dict, spread=False) -> bool:
    rows = _as_dict(doc.get("rows"))
    if doc.get("resolution") != "3840x2160":
        return False
    for name in PREVIEW_4K_ROWS + (PREVIEW_4K_SPREAD_ROWS if spread else ()):
        row = _as_dict(rows.get(name))
        ms = _valid_pos_float(row.get("gpu_median_ms"))
        if ms is None or ms > PREVIEW_4K_GPU_CEILING_MS or _valid_samples(row.get("samples")) < MIN_VALID_BENCH_SAMPLES:
            return False
    return True


def parse_bench207(bench_dir: Path) -> dict:
    """Parse RULEBOOK 3.9 #207 scene_gate.json with strict 12.5 ms ceiling for BOTH 1080p frame and 4K GPU + valid samples."""
    sg_path = bench_dir / "scene_gate.json"
    if not sg_path.exists():
        return {"present": False, "passes_1080p_frame_12_5ms": False, "passes_4k_gpu_12_5ms": False, "passes_rulebook_3_9": False}
    sg = read_receipt(sg_path)
    modes = _as_dict(sg.get("modes"))
    base_rows = modes.get("base", [])
    r2160_rows = modes.get("res_2160", [])
    base = _as_dict(base_rows[0]) if isinstance(base_rows, list) and base_rows else {}
    r2160 = _as_dict(r2160_rows[0]) if isinstance(r2160_rows, list) and r2160_rows else {}

    base_frame = _valid_pos_float(base.get("frame_median"))
    base_gpu = _valid_pos_float(base.get("gpu_median"))
    base_samples = _valid_samples(base.get("frames"))

    r2160_frame = _valid_pos_float(r2160.get("frame_median"))
    r2160_gpu = _valid_pos_float(r2160.get("gpu_median"))
    r2160_samples = _valid_samples(r2160.get("frames"))

    base_valid = base_samples >= MIN_VALID_BENCH_SAMPLES and base_frame is not None and base_gpu is not None
    r2160_valid = r2160_samples >= MIN_VALID_BENCH_SAMPLES and r2160_gpu is not None and r2160_frame is not None

    pass_1080 = base_valid and base_frame <= RULEBOOK_3_9_CEILING_MS
    pass_4k = r2160_valid and r2160_gpu <= RULEBOOK_3_9_CEILING_MS

    return {
        "present": True,
        "adapter": sg.get("adapter", "?"),
        "ceiling_ms": RULEBOOK_3_9_CEILING_MS,
        "min_samples": MIN_VALID_BENCH_SAMPLES,
        "base_frame_median_ms": base_frame,
        "base_gpu_median_ms": base_gpu,
        "base_samples": base_samples,
        "base_valid": base_valid,
        "base_texture_mb": base.get("texture_mb"),
        "base_late_shaders": base.get("late_shaders"),
        "res2160_frame_median_ms": r2160_frame,
        "res2160_gpu_median_ms": r2160_gpu,
        "res2160_samples": r2160_samples,
        "res2160_valid": r2160_valid,
        "res2160_texture_mb": r2160.get("texture_mb"),
        "res2160_late_shaders": r2160.get("late_shaders"),
        "passes_1080p_frame_12_5ms": pass_1080,
        "passes_4k_gpu_12_5ms": pass_4k,
        "passes_rulebook_3_9": pass_1080 and pass_4k,
    }


def _check_control_1pct(before_val, after_val) -> tuple[bool, float | None]:
    b = _valid_pos_float(before_val)
    a = _valid_pos_float(after_val)
    if b is None or a is None:
        return False, None
    delta_pct = abs(a - b) / b * 100.0
    return delta_pct <= 1.0, round(delta_pct, 3)


def compare_banding_metrics(before_doc: dict, after_doc: dict, after_format=GODOT_FORMAT_RGBAH) -> dict:
    """Compare true base (BEFORE_SHA) vs candidate (AFTER_SHA) #1502 banding metrics.
    Requires:
      - both nebula_storm and deep_storm present on both sides
      - real bakes with the expected formats, positive dark and radial levels, and positive means
      - <= 1.0% mean luminance parity on ALL THREE controls: baked_dark, screen_gas, and screen_sun_halo.
    """
    out = {"views": {}, "all_within_1pct": True}
    b_views = _as_dict(before_doc.get("views"))
    a_views = _as_dict(after_doc.get("views"))
    planned = {"nebula_storm", "deep_storm"}
    for doc in (before_doc, after_doc):
        requested = doc.get("planned_views")
        if isinstance(requested, list):
            planned.update(v for v in requested if isinstance(v, str))
    all_names = set(b_views.keys()) | set(a_views.keys()) | planned
    out["missing_views"] = sorted(n for n in all_names if n not in b_views or n not in a_views)
    if out["missing_views"]:
        out["all_within_1pct"] = False
    for vname in sorted(set(b_views.keys()) & set(a_views.keys())):
        bv = _as_dict(b_views[vname])
        av = _as_dict(a_views[vname])
        b_bytes = _valid_samples(bv.get("baked_bytes"))
        a_bytes = _valid_samples(av.get("baked_bytes"))
        b_real_rgba8 = (bv.get("baked_present") is True and b_bytes > 0
                        and bv.get("baked_format") == GODOT_FORMAT_RGBA8 and bv.get("is_rgbah") is False)
        a_format_ok = (av.get("baked_present") is True and a_bytes > 0 and av.get("baked_format") == after_format
                       and av.get("is_rgbah") is (after_format == GODOT_FORMAT_RGBAH))
        formats_valid = b_real_rgba8 and a_format_ok
        level_controls = (("baked_dark_stats", "unique_dark_levels"),
                          ("screen_gas_stats", "unique_dark_levels"),
                          ("screen_sun_halo_stats", "unique_radial_levels"))
        levels_valid = all(_valid_samples(_as_dict(v.get(group)).get(key)) > 0
                           for v in (bv, av) for group, key in level_controls)

        baked_ok, baked_pct = _check_control_1pct(
            _as_dict(bv.get("baked_dark_stats")).get("mean_luminance"),
            _as_dict(av.get("baked_dark_stats")).get("mean_luminance"),
        )
        gas_ok, gas_pct = _check_control_1pct(
            _as_dict(bv.get("screen_gas_stats")).get("mean_luminance"),
            _as_dict(av.get("screen_gas_stats")).get("mean_luminance"),
        )
        halo_ok, halo_pct = _check_control_1pct(
            _as_dict(bv.get("screen_sun_halo_stats")).get("mean_halo_luminance"),
            _as_dict(av.get("screen_sun_halo_stats")).get("mean_halo_luminance"),
        )
        within_1pct = formats_valid and levels_valid and baked_ok and gas_ok and halo_ok
        if not within_1pct:
            out["all_within_1pct"] = False
        out["views"][vname] = {
            "before_real_rgba8": b_real_rgba8,
            "after_expected_format": after_format,
            "after_format_valid": a_format_ok,
            "levels_valid": levels_valid,
            "formats_valid": formats_valid,
            "before_baked_bytes": b_bytes,
            "after_baked_bytes": a_bytes,
            "before_baked_levels": _as_dict(bv.get("baked_dark_stats")).get("unique_dark_levels", 0),
            "after_baked_levels": _as_dict(av.get("baked_dark_stats")).get("unique_dark_levels", 0),
            "before_screen_gas_levels": _as_dict(bv.get("screen_gas_stats")).get("unique_dark_levels", 0),
            "after_screen_gas_levels": _as_dict(av.get("screen_gas_stats")).get("unique_dark_levels", 0),
            "before_halo_radial_levels": _as_dict(bv.get("screen_sun_halo_stats")).get("unique_radial_levels", 0),
            "after_halo_radial_levels": _as_dict(av.get("screen_sun_halo_stats")).get("unique_radial_levels", 0),
            "before_halo_plateaus": _as_dict(bv.get("screen_sun_halo_stats")).get("plateau_runs", 0),
            "after_halo_plateaus": _as_dict(av.get("screen_sun_halo_stats")).get("plateau_runs", 0),
            "baked_luminance_delta_pct": baked_pct,
            "gas_luminance_delta_pct": gas_pct,
            "halo_luminance_delta_pct": halo_pct,
            "baked_within_1pct": baked_ok,
            "gas_within_1pct": gas_ok,
            "halo_within_1pct": halo_ok,
            "brightness_parity_within_1pct": within_1pct,
        }
    if not out["views"]:
        out["all_within_1pct"] = False
    return out


def save_sheet(pictures, verify, sheet: Image.Image, out_path: Path, sources: list, min_y: int) -> Path:
    """Save with the provenance strip clear of every drawn pixel. The content bottom is measured from the sheet
    itself (min_y is only a floor). If the strip would cover content, the content is scaled down to fit above it
    rather than failing the whole compose step (sky r7 lost sheets B and E to hand-guessed min_y values)."""
    if sheet.height > 720:
        raise ValueError(f"Sheet {out_path.name} height {sheet.height} exceeds 720 px limit")
    bg = sheet.getpixel((sheet.width - 1, sheet.height - 1))
    rows = np.where((np.asarray(sheet.convert("RGB")) != np.array(bg[:3])).any(axis=(1, 2)))[0]
    bottom = max(min_y if rows.size == 0 else int(rows[-1]) + 1, 1)
    pictures.save(sheet, out_path, sources=sources, quality=95)
    top = int(verify(out_path)["stamp_box"][1])
    if top >= bottom:
        return out_path
    fit_h = top - 4
    scale = fit_h / bottom
    content = sheet.crop((0, 0, sheet.width, bottom)).resize((max(1, int(sheet.width * scale)), fit_h), Image.LANCZOS)
    fitted = Image.new("RGB", sheet.size, bg[:3])
    fitted.paste(content, ((sheet.width - content.width) // 2, 0))
    pictures.save(fitted, out_path, sources=sources, quality=95)
    if int(verify(out_path)["stamp_box"][1]) < fit_h:
        raise ValueError(f"Provenance footer covers content in {out_path.name}")
    print(f"{out_path.name}: content scaled to {scale:.3f} to clear the provenance strip")
    return out_path


def _make_view_fixture(is_after: bool, baked_lum=0.00781, gas_lum=0.28948, halo_lum=0.47193,
                       baked_bytes=None, baked_fmt=None, baked_present=True) -> dict:
    if baked_bytes is None:
        baked_bytes = 89478488 if is_after else 44739244
    if baked_fmt is None:
        baked_fmt = GODOT_FORMAT_RGBAH if is_after else GODOT_FORMAT_RGBA8
    return {
        "baked_present": baked_present,
        "baked_format": baked_fmt,
        "is_rgbah": is_after,
        "baked_bytes": baked_bytes,
        "baked_dark_stats": {"mean_luminance": baked_lum, "unique_dark_levels": 302 if is_after else 224},
        "screen_gas_stats": {"mean_luminance": gas_lum, "unique_dark_levels": 718 if is_after else 717},
        "screen_sun_halo_stats": {"mean_halo_luminance": halo_lum, "unique_radial_levels": 187, "plateau_runs": 1},
    }


def run_self_test() -> None:
    seeded = {"shots": [
        {"seed": seed, "size_scale": size, "camera": camera, "stage": 2, "hud_clear": True,
         "searched": True, "pose": {"yaw": 0.8, "pitch": 1.2, "zoom": camera, "target": [7, 0, 12]},
         "file": f"seeded_sun_{seed}_c{camera}.png"}
        for seed, size, camera in ((2662, 2.0, 26), (2664, 2.43, 60), (2660, 3.0, 170))
    ]}
    assert [label.rsplit("HS2 ", 1)[1] for label, _ in seeded_sun_tiles(seeded)[0]] == [
        "2.00x Run 16", "2.43x Run 16", "3.00x Run 16"]
    for field, bad_value in (("size_scale", 2.99), ("seed", 2662), ("hud_clear", False), ("pose", {})):
        broken = json.loads(json.dumps(seeded))
        broken["shots"][-1][field] = bad_value
        try:
            seeded_sun_tiles(broken)
        except ValueError:
            pass
        else:
            raise AssertionError(f"Sheet A2 accepted a broken {field} receipt")
    fixture = {"layouts": [
        {"seed": seed, "views": {
            tag: {"file": f"spread_{seed}_{tag}_c{camera}.png", "camera": camera, "hud_clear": True,
                  "dir": [math.sin(math.radians(deg) + k / 10), 0.0, -math.cos(math.radians(deg) + k / 10)]}
            for deg, (tag, _, camera) in zip((0, 115, 125), SPREAD_VIEWS)
        }} for k, seed in enumerate(SPREAD_SEEDS)
    ]}
    assert len(spread_layouts(fixture)) == 3
    for fault in ("missing_seed", "hud", "overlap", "too_close", "bank_too_close_to_sun", "detached_bank", "same_layout"):
        broken = json.loads(json.dumps(fixture))
        views = broken["layouts"][1]["views"]
        if fault == "missing_seed":
            broken["layouts"].pop()
        elif fault == "hud":
            views["bank"]["hud_clear"] = False
        elif fault == "overlap":
            views["gal"]["dir"] = views["hs"]["dir"]
        elif fault == "too_close":
            views["gal"]["dir"] = [math.sin(math.radians(103)), 0.0, -math.cos(math.radians(103))]
        elif fault == "bank_too_close_to_sun":
            views["bank"]["dir"] = views["hs"]["dir"]
        elif fault == "detached_bank":
            views["bank"]["dir"] = [0.0, 0.0, 1.0]
        else:
            for tag in views:
                views[tag]["dir"] = broken["layouts"][0]["views"][tag]["dir"]
        try:
            spread_layouts(broken)
        except ValueError:
            pass
        else:
            raise AssertionError(f"Sheet G accepted {fault}")
    spread = spread_layouts(fixture)
    context = {"layouts": [{"seed": row["seed"], "frames": {
        f"{tag}_c{camera}": {"view": dict(row["views"][tag], file=f"spread_{row['seed']}_{tag}_c{camera}.png",
                                          camera=camera), "size": list(CONTEXT_SIZE), "board_clear": True}
        for tag, _ in CONTEXT_VIEWS for camera in (170, 26)}} for row in spread]}
    assert len(context_frames(context, spread)) == 12
    assert len(context_frames(context, spread, require_close_board=True)) == 12
    for key, value in (("size", [520, 292]), ("board_clear", False), ("view", {})):
        broken = json.loads(json.dumps(context))
        broken["layouts"][0]["frames"]["hs_c170"][key] = value
        try:
            context_frames(broken, spread)
        except ValueError:
            pass
        else:
            raise AssertionError(f"Sheet H accepted bad {key}")
    broken = json.loads(json.dumps(context))
    broken["layouts"][0]["frames"]["hs_c26"]["board_clear"] = False
    try:
        context_frames(broken, spread, require_close_board=True)
    except ValueError:
        pass
    else:
        raise AssertionError("Run 11 Sheet H accepted a board crossing at Cam 26")
    for row in context["layouts"]:
        for entry in row["frames"].values():
            view = entry["view"]
            view.update(searched=True, pose={"yaw": 1.0, "pitch": 1.2, "zoom": view["camera"], "target": [2, 0, 4]})
        row["frames"]["default_c170"] = {"size": list(CONTEXT_SIZE), "view": {
            "file": f"spread_{row['seed']}_default_c170.png", "camera": 170, "searched": False,
            "pose": {"yaw": -1.0, "pitch": 1.0, "zoom": 170, "target": [0, 0, 2]}}}
    frames = context_frames(context, spread, require_close_board=True, require_default=True)
    assert len(frames) == 15 and all(frames[i][1] == "Default view" for i in (0, 5, 10))
    assert frames[0][0] == 2662 and frames[0][-1]["searched"] is False
    for tag, key, value in (("default_c170", "file", ""), ("default_c170", "searched", True),
                            ("hs_c170", "pose", {}), ("gal_c26", "pose", {"zoom": 170})):
        broken = json.loads(json.dumps(context))
        broken["layouts"][0]["frames"][tag]["view"][key] = value
        try:
            context_frames(broken, spread, require_close_board=True, require_default=True)
        except ValueError:
            pass
        else:
            raise AssertionError(f"Run 12 Sheet H accepted bad {key} for {tag}")
    assert hs3_mean_linear_luma(Image.new("RGB", (420, 420), (70, 70, 70))) < RUN7_HS3_MEAN_LINEAR_LUMA
    assert hs3_mean_linear_luma(Image.new("RGB", (420, 420), (80, 80, 80))) > RUN7_HS3_MEAN_LINEAR_LUMA

    """Verify RULEBOOK 3.9 #207 gate, #1502 format + 3-control 1% parity, and isolated radiance proof checks."""
    with tempfile.TemporaryDirectory() as td:
        d = Path(td)
        # 1. #207: Must REJECT 14.0 ms 1080p frame median (> 12.5 ms) and 0.0 ms 4K GPU / 0 samples.
        (d / "scene_gate.json").write_text(json.dumps({
            "adapter": "test",
            "modes": {
                "base": [{"frame_median": 14.0, "gpu_median": 4.0, "frames": 360, "texture_mb": 100, "late_shaders": 0}],
                "res_2160": [{"frame_median": 12.0, "gpu_median": 0.0, "frames": 0, "texture_mb": 100, "late_shaders": 0}],
            },
        }), encoding="utf-8")
        bad = parse_bench207(d)
        assert not bad["passes_1080p_frame_12_5ms"], f"14.0 ms 1080p must FAIL: {bad}"
        assert not bad["passes_4k_gpu_12_5ms"], f"0.0 ms / 0 samples 4K GPU must FAIL: {bad}"
        assert not bad["passes_rulebook_3_9"], f"invalid #207 row must FAIL: {bad}"

        # 2. #207: Must REJECT 0.0 ms 4K GPU even when frames=360.
        (d / "scene_gate.json").write_text(json.dumps({
            "adapter": "test",
            "modes": {
                "base": [{"frame_median": 9.5, "gpu_median": 3.2, "frames": 360, "texture_mb": 100, "late_shaders": 0}],
                "res_2160": [{"frame_median": 11.0, "gpu_median": 0.0, "frames": 360, "texture_mb": 100, "late_shaders": 0}],
            },
        }), encoding="utf-8")
        bad0 = parse_bench207(d)
        assert bad0["passes_1080p_frame_12_5ms"] and not bad0["passes_4k_gpu_12_5ms"] and not bad0["passes_rulebook_3_9"]

        # 3. #207: Must PASS valid <= 12.5 ms measured rows with >= 60 samples.
        (d / "scene_gate.json").write_text(json.dumps({
            "adapter": "test",
            "modes": {
                "base": [{"frame_median": 9.8, "gpu_median": 4.2, "frames": 360, "texture_mb": 110, "late_shaders": 0}],
                "res_2160": [{"frame_median": 12.1, "gpu_median": 10.9, "frames": 360, "texture_mb": 140, "late_shaders": 0}],
            },
        }), encoding="utf-8")
        good = parse_bench207(d)
        assert good["passes_1080p_frame_12_5ms"] and good["passes_4k_gpu_12_5ms"] and good["passes_rulebook_3_9"]

        # 4. #1502 parity: valid real RTX 5080 numbers -> PASS.
        base_ok = {"views": {
            "nebula_storm": _make_view_fixture(False, 0.00781, 0.28948, 0.47193),
            "deep_storm": _make_view_fixture(False, 0.00263, 0.16316, 0.45410),
        }}
        cand_ok = {"views": {
            "nebula_storm": _make_view_fixture(True, 0.00782, 0.28948, 0.47219),
            "deep_storm": _make_view_fixture(True, 0.00264, 0.16334, 0.45444),
        }}
        res_ok = compare_banding_metrics(base_ok, cand_ok)
        assert res_ok["all_within_1pct"], f"valid RTX 5080 parity should PASS: {res_ok}"
        assert compare_banding_metrics(base_ok, base_ok, GODOT_FORMAT_RGBA8)["all_within_1pct"]
        assert not compare_banding_metrics(base_ok, {}, GODOT_FORMAT_RGBA8)["all_within_1pct"]
        assert not compare_banding_metrics(base_ok, cand_ok, GODOT_FORMAT_RGBA8)["all_within_1pct"]
        for group, key, bad_val in (
            ("baked_dark_stats", "unique_dark_levels", 0),
            ("screen_gas_stats", "unique_dark_levels", 0),
            ("screen_sun_halo_stats", "unique_radial_levels", 0),
            ("baked_dark_stats", "mean_luminance", None),
            ("screen_gas_stats", "mean_luminance", 0.0),
            ("screen_sun_halo_stats", "mean_halo_luminance", 0),
        ):
            invalid = json.loads(json.dumps(cand_ok))
            invalid["views"]["deep_storm"][group][key] = bad_val
            assert not compare_banding_metrics(base_ok, invalid)["all_within_1pct"], (group, key, bad_val)
        invalid["views"]["deep_storm"]["baked_dark_stats"] = None
        assert not compare_banding_metrics(base_ok, invalid)["all_within_1pct"]

        preview = {"resolution": "3840x2160", "rows": {
            name: {"gpu_median_ms": 12.5, "samples": 60} for name in PREVIEW_4K_ROWS}}
        assert check_preview_4k(preview)
        assert not check_preview_4k(preview, spread=True)
        for name in PREVIEW_4K_SPREAD_ROWS:
            preview["rows"][name] = {"gpu_median_ms": 12.5, "samples": 60}
        assert check_preview_4k(preview, spread=True)
        preview["rows"]["nebula_bank_c170"]["gpu_median_ms"] = 12.51
        assert not check_preview_4k(preview, spread=True) and check_preview_4k(preview)
        for bad_row in ({"gpu_median_ms": 12.51, "samples": 60},
                        {"gpu_median_ms": 8, "samples": 59},
                        {"gpu_median_ms": 0, "samples": 60}, {}):
            preview["rows"][PREVIEW_4K_ROWS[-1]] = bad_row
            assert not check_preview_4k(preview)

        ramp = np.tile(np.arange(256, dtype=np.uint8)[None, :, None], (4, 1, 3))
        mapped = np.asarray(contrast_x12(Image.fromarray(ramp)))
        assert mapped.max() < 255 and mapped[0, 32, 0] > 70 and mapped[0, 0, 0] == 0
        assert (np.diff(mapped[0, :, 0].astype(int)) >= 0).all()
        shadow = Image.new("RGB", (80, 80), (44, 40, 38))
        shadow.paste((8, 9, 10), (32, 32, 48, 48))
        assert shadow_patch_rgb(shadow) == [8, 9, 10]

        # 5. #1502 parity: 50% gas drift -> FAIL (even when baked dark matches!).
        cand_gas_drift = {"views": {
            "nebula_storm": _make_view_fixture(True, 0.00781, 0.43422, 0.47193),
            "deep_storm": _make_view_fixture(True, 0.00263, 0.16316, 0.45410),
        }}
        assert not compare_banding_metrics(base_ok, cand_gas_drift)["all_within_1pct"], "50% gas drift must FAIL"

        # 6. #1502 parity: 50% halo drift -> FAIL (even when baked dark & gas match!).
        cand_halo_drift = {"views": {
            "nebula_storm": _make_view_fixture(True, 0.00781, 0.28948, 0.70789),
            "deep_storm": _make_view_fixture(True, 0.00263, 0.16316, 0.45410),
        }}
        assert not compare_banding_metrics(base_ok, cand_halo_drift)["all_within_1pct"], "50% halo drift must FAIL"

        # 7. #1502 parity: 1.5% baked dark drift -> FAIL.
        cand_baked_drift = {"views": {
            "nebula_storm": _make_view_fixture(True, 0.00793, 0.28948, 0.47193),
            "deep_storm": _make_view_fixture(True, 0.00263, 0.16316, 0.45410),
        }}
        assert not compare_banding_metrics(base_ok, cand_baked_drift)["all_within_1pct"], "1.5% baked drift must FAIL"

        # 8. #1502 parity: missing bakes on both sides (0 bytes / format -1 / 0 or null lum) -> FAIL!
        miss_base = {"views": {
            "nebula_storm": _make_view_fixture(False, 0.0, 0.28948, 0.47193, baked_bytes=0, baked_fmt=-1, baked_present=False),
            "deep_storm": _make_view_fixture(False, 0.0, 0.16316, 0.45410, baked_bytes=0, baked_fmt=-1, baked_present=False),
        }}
        miss_cand = {"views": {
            "nebula_storm": _make_view_fixture(True, 0.0, 0.28948, 0.47193, baked_bytes=0, baked_fmt=-1, baked_present=False),
            "deep_storm": _make_view_fixture(True, 0.0, 0.16316, 0.45410, baked_bytes=0, baked_fmt=-1, baked_present=False),
        }}
        assert not compare_banding_metrics(miss_base, miss_cand)["all_within_1pct"], "missing bakes must FAIL"

        # 9. #1502 parity: wrong bake format (candidate stayed RGBA8) -> FAIL!
        wrong_fmt = {"views": {
            "nebula_storm": _make_view_fixture(False, 0.00781, 0.28948, 0.47193),
            "deep_storm": _make_view_fixture(False, 0.00263, 0.16316, 0.45410),
        }}
        assert not compare_banding_metrics(base_ok, wrong_fmt)["all_within_1pct"], "wrong bake format must FAIL"

        # 10. #1502 parity: both reports omitting deep_storm -> FAIL!
        one_b = {"views": {"nebula_storm": _make_view_fixture(False)}}
        one_a = {"views": {"nebula_storm": _make_view_fixture(True)}}
        assert not compare_banding_metrics(one_b, one_a)["all_within_1pct"], "shared missing deep_storm must FAIL"

        # 11. Radiance proof: must pass isolated Sun-only + Galaxy-only 60f 0-refresh real shader runs with positive controls.
        rad_ok = {
            "process_mode_incremental": True,
            "reflection_source_sky": True,
            "sun_present_in_cubemap": True,
            "galaxy_present_in_cubemap": True,
            "shear_60f_sphere_diff": {"changed_pixels": 0},
            "sun_only_shear": {"instrumented_real_sky_shader": True, "frames_checked": 60, "hold_frames_checked": 24, "late_dirty_injected": False, "cubemap_refreshes": 0, "positive_control_fired": True},
            "gal_only_shear": {"instrumented_real_sky_shader": True, "frames_checked": 60, "hold_frames_checked": 24, "late_dirty_injected": False, "cubemap_refreshes": 0, "positive_control_fired": True},
        }
        rad_ok["late_dirty_negative"] = {
            **rad_ok["sun_only_shear"], "late_dirty_injected": True, "refreshes_before_hold": 0,
            "cubemap_refreshes": 1, "passed": False,
        }
        assert check_radiance_probe(rad_ok)["passes_radiance_proof"], "valid radiance proof should PASS"
        # Must fail on non-zero refreshes, unfired positive control, or < 60 frames on either landmark.
        rad_bad_sun = json.loads(json.dumps(rad_ok))
        rad_bad_sun["sun_only_shear"]["cubemap_refreshes"] = 1
        assert not check_radiance_probe(rad_bad_sun)["passes_radiance_proof"], "Sun-only refresh > 0 must FAIL"
        rad_bad_gal = json.loads(json.dumps(rad_ok))
        rad_bad_gal["gal_only_shear"]["positive_control_fired"] = False
        assert not check_radiance_probe(rad_bad_gal)["passes_radiance_proof"], "Galaxy-only unfired control must FAIL"
        rad_bad_frames = json.loads(json.dumps(rad_ok))
        rad_bad_frames["gal_only_shear"]["frames_checked"] = 10
        assert not check_radiance_probe(rad_bad_frames)["passes_radiance_proof"], "< 60 checked frames must FAIL"

        old_schema = json.loads(json.dumps(rad_ok))
        del old_schema["sun_only_shear"]["hold_frames_checked"]
        assert not check_radiance_probe(old_schema)["passes_radiance_proof"]
        missed_late_event = json.loads(json.dumps(rad_ok))
        missed_late_event["late_dirty_negative"]["cubemap_refreshes"] = 0
        assert not check_radiance_probe(missed_late_event)["passes_radiance_proof"]

    print("PASS: build_sky_2662_sheets self-test (seeded Sun, spread, native context, HUD and board, GPU ceilings, banding, luma, shadow and late-dirty)")


def capture_grid(pictures, verify, raw_dir, review_dir, candidate, filename, title, rows, tile_size):
    """Every cell reads a named, verified frame. Its revision and input hash reach the sheet sidecar."""
    tw, th = tile_size
    sheet = Image.new("RGB", (24 + max(map(len, rows)) * (tw + 8), 720), (12, 15, 22))
    draw = ImageDraw.Draw(sheet)
    draw.text((12, 8), title, font=font(18), fill="white")
    sources = []
    y = 54
    for row in rows:
        for index, (label, name) in enumerate(row):
            img, records = open_clean(pictures, raw_dir / name)
            if not records or any(r["source_commit"] != candidate for r in records):
                raise ValueError(f"Mixed or missing capture provenance for {name}")
            sources.extend(records)
            x = 12 + index * (tw + 8)
            draw.text((x, y - 18), label, font=font(13), fill="#dce7f2")
            sheet.paste(contain_tile(img, tw, th), (x, y))
        y += th + 23
    return save_sheet(pictures, verify, sheet, review_dir / filename, sources, y - 10)


def player_default_tiles(receipt: dict):
    if (receipt.get("seed") != 2662 or receipt.get("stage") != 1 or receipt.get("sky_preview") is not False
            or receipt.get("sky_hdr_bake") is not False):
        raise ValueError("Missing ordinary RGBA8 battle launch receipt")
    frames = _as_dict(receipt.get("frames"))
    tiles = []
    bearings = []
    for tag, label in CONTEXT_VIEWS:
        expected = f"player_default_{tag}_c170.png"
        frame = _as_dict(frames.get(tag))
        pose = _as_dict(frame.get("pose"))
        ray = frame.get("dir")
        if (frame.get("file") != expected or not isinstance(ray, list) or len(ray) != 3
                or not all(type(x) in (int, float) for x in ray)
                or not math.isclose(math.hypot(*ray), 1.0, abs_tol=1e-5)):
            raise ValueError(f"Missing ordinary battle frame {expected}")
        context_pose({"pose": pose, "searched": True}, 170, True, expected)
        bearings.append(ray)
        tiles.append((f"{label} | same battle, Cam 170", expected))
    if angle_deg(*bearings) <= SPREAD_SUN_MIN_DEG:
        raise ValueError("Player proof must show both separate bearings")
    return [tiles]


def seeded_sun_tiles(receipt: dict):
    shots = receipt.get("shots")
    if not isinstance(shots, list) or len(shots) != 3:
        raise ValueError("Sheet A2 needs three seeded battle frames")
    tiles, seeds, sizes = [], set(), []
    for frame, camera in zip(shots, (26, 60, 170)):
        frame = _as_dict(frame)
        seed, size = frame.get("seed"), frame.get("size_scale")
        name = f"seeded_sun_{seed}_c{camera}.png"
        if (type(seed) is not int or seed in seeds or type(size) not in (int, float)
                or not 2.0 <= size <= 3.0 or frame.get("camera") != camera
                or frame.get("stage") != 2 or frame.get("hud_clear") is not True or frame.get("file") != name):
            raise ValueError(f"Sheet A2 has an invalid seeded Sun receipt for Cam {camera}")
        context_pose(frame, camera, True, name)
        seeds.add(seed)
        sizes.append(size)
        tiles.append((f"Cam {camera} | Seed {seed} | HS2 {size:.2f}x Run 16", name))
    if not (sizes[0] == 2.0 and 2.0 < sizes[1] < 3.0 and sizes[2] == 3.0):
        raise ValueError("Sheet A2 needs the default, a medium and the largest seeded Sun")
    return [tiles]


def main() -> None:
    if "--self-test" in sys.argv:
        run_self_test()
        return

    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("tools", type=Path)
    parser.add_argument("raw_dir", type=Path)
    parser.add_argument("bench207_dir", type=Path)
    parser.add_argument("review_dir", type=Path)
    parser.add_argument("--run", type=int, default=1, help="Run number shown on every sheet")
    a = parser.parse_args()

    sys.path.insert(0, str(a.tools))
    from picture_provenance import Review, verify

    a.review_dir.mkdir(parents=True, exist_ok=True)
    pictures = Review("pre-merge capture")
    candidate = verify(a.raw_dir / "hs3_crop_4k.png")["source_commit"]
    run_label = f"RUN {a.run} / LOOK-DEV | {candidate[:12]}"
    layouts = spread_layouts(read_receipt(a.raw_dir / "spread_1080.json")) if a.run >= 8 else []
    context = context_frames(read_receipt(a.raw_dir / "context_1080.json"), layouts,
                             require_close_board=a.run >= 11, require_default=a.run >= 12) if a.run >= 9 else []

    meta4k = json.loads((a.raw_dir / "heroes_4k_meta.json").read_text(encoding="utf-8"))
    t1080 = json.loads((a.raw_dir / "timing_1920x1080.json").read_text(encoding="utf-8"))
    t4k = json.loads((a.raw_dir / "timing_3840x2160.json").read_text(encoding="utf-8"))
    rad = json.loads((a.raw_dir / "radiance_probe.json").read_text(encoding="utf-8"))
    rad_check = check_radiance_probe(rad)
    b207 = parse_bench207(a.bench207_dir)

    band_base = read_receipt(a.raw_dir / "banding_before_metrics.json")
    band_cmp = compare_banding_metrics(band_base, read_receipt(a.raw_dir / "banding_after_metrics.json"))
    band8_cmp = compare_banding_metrics(
        band_base, read_receipt(a.raw_dir / "banding_after_8bit_metrics.json"), GODOT_FORMAT_RGBA8)
    band_ok = band_cmp["all_within_1pct"] and band8_cmp["all_within_1pct"]
    preview_4k_ok = check_preview_4k(t4k, spread=a.run >= 8)

    f_title = font(18)
    f_lbl = font(13)
    f_sm = font(11)
    outputs = []

    if a.run >= 16:
        if a.run >= 19:
            size_tiles = seeded_sun_tiles(read_receipt(a.raw_dir / "seeded_sun_1080.json"))
            outputs.append(capture_grid(pictures, verify, a.raw_dir, a.review_dir, candidate, "sheet_A2_sun_size.jpg",
                           f"{run_label} | Sheet A2: HS2 size across seeded battles", size_tiles, (640, 360)))
        else:
            size_tiles = [[(f"Cam {camera} | {scale}", f"hs1_size_{tag}_c{camera}.png")
                           for tag, scale in (("100", "1.0x (default)"), ("160", "1.6x"), ("200", "2.0x"))]
                          for camera in (26, 60, 170)]
            outputs.append(capture_grid(pictures, verify, a.raw_dir, a.review_dir, candidate, "sheet_A2_sun_size.jpg",
                           f"{run_label} | Sheet A2: HS1 apparent size at matched poses", size_tiles, (330, 185)))
        comparisons = [[("Background lens OFF", "hs3_lens_off_4k.png"), ("Background lens ON", "hs3_lens_on_4k.png")],
                       [("28 steps (player)", "hs3_crop_4k.png"), ("36 steps (diagnostic)", "hs3_steps36_crop_4k.png")]]
        outputs.append(capture_grid(pictures, verify, a.raw_dir, a.review_dir, candidate, "sheet_A3_ray_and_lens.jpg",
                       f"{run_label} | Sheet A3: Matched lens and ray diagnostics", comparisons, (440, 270)))
        outputs.append(capture_grid(pictures, verify, a.raw_dir, a.review_dir, candidate, "sheet_I_player_default.jpg",
                       f"{run_label} | Sheet I: Ordinary battle launch, HS1 and P1, no preview flags",
                       player_default_tiles(read_receipt(a.raw_dir / "player_default_1080.json")), (640, 360)))

    # ---- Sheet A: 4K Native 1:1 Hero Close-Ups + x12 Contrast Banding Audit
    tw, th = 310, 310
    sheet_a = Image.new("RGB", (16 + 5 * (tw + 8), 720), (12, 15, 22))
    da = ImageDraw.Draw(sheet_a)
    da.text((12, 8), f"{run_label} | Sheet A: 4K Native 1:1 Hero Close-Ups (HS1, HS2, HS3, P1 2048, x12 Corona Audit)", font=f_title, fill="white")
    src_a = []
    hs3_patch = [math.inf] * 3
    hs3_luma = math.inf
    a_items = [
        ("HS1 (4K 1:1)", "hs1_crop_4k.png", False),
        ("HS2 (4K 1:1)", "hs2_crop_4k.png", False),
        ("HS3 (4K 1:1)", "hs3_crop_4k.png", False),
        ("P1 Spiral (2048, 4K source)", "p1_2048_crop_4k.png", False),
        ("HS3 Corona x12 Contrast", "hs3_corona_4k.png", True),
    ]
    for i, (lbl, fname, x12) in enumerate(a_items):
        im, recs = open_clean(pictures, a.raw_dir / fname)
        src_a.extend(recs)
        if fname == "hs3_crop_4k.png":
            if a.run >= 19:
                crop_scale = meta4k.get("hs_crop_scale")
                if (type(crop_scale) not in (int, float) or not 2.0 <= crop_scale <= 3.0
                        or im.size != (math.floor(420 * crop_scale + 0.5),) * 2):
                    raise ValueError("HS3 brightness crop must match the original field in Sun radii")
            hs3_patch = shadow_patch_rgb(im)
            hs3_luma = hs3_mean_linear_luma(im)
        tile = (contain_tile(im, tw, th) if fname.startswith("p1_") else
                fit_tile(contrast_x12(im) if x12 else im, tw, th, native_crop=not x12))
        x = 12 + i * (tw + 8)
        y = 54
        sheet_a.paste(tile, (x, y))
        da.text((x + 4, 34), lbl, font=f_lbl, fill="#dce7f2")
    da.text((12, 376),
            "Ref notes (described, not downloaded): NASA Goddard 2019 (thin photon ring, sheared disc, Doppler asymmetry), "
            "EHT M87* (HS1 eye), Hubble M81/NGC 4414 (P1 bulge, dust lanes, OB/H-II knots).",
            font=f_sm, fill="#94a3b8")
    da.text((12, 396),
            f"Diagnostic preview A/B (4K c170, NOT #207 gate): base_rgba8={t4k['rows']['baseline_rgba8_c170']['gpu_median_ms']:.2f}ms  "
            f"HS3+P1+STB static={t4k['rows']['hs3_p1_stb_static_c170']['gpu_median_ms']:.2f}ms (d={t4k['delta_c170_static_gpu_ms']:+.2f}ms)  "
            f"anim={t4k['rows']['hs3_p1_stb_anim_c170']['gpu_median_ms']:.2f}ms (d={t4k['delta_c170_anim_gpu_ms']:+.2f}ms)",
            font=f_sm, fill="#e2e8f0")
    outputs.append(save_sheet(pictures, verify, sheet_a, a.review_dir / "sheet_A_heroes_4k.jpg", src_a, 420))

    # ---- Sheet B: Full In-Battle Cohesion (Cam 170 Row 1, Cam 26 + Ship Transit Row 2)
    bw, bh = 370, 160   # three rows end at y 596, clear of the provenance footer (sky r7 failed at 173)
    sheet_b = Image.new("RGB", (16 + 4 * (bw + 8), 720), (12, 15, 22))
    db = ImageDraw.Draw(sheet_b)
    db.text((12, 8), f"{run_label} | Sheet B: Full In-Battle Cohesion (Top: Cam 170 Before / HS1 / HS2 / HS3; Bottom: Cam 26 HS1 / HS2 / HS3 / Ship Transit)", font=f_title, fill="white")
    src_b = []
    b_rows = [
        [("Before (Today) c170", "battle_before_c170.png"), ("HS1 + P1 + STB c170", "battle_hs1_c170.png"),
         ("HS2 + P1 + STB c170", "battle_hs2_c170.png"), ("HS3 + P1 + STB c170", "battle_hs3_c170.png")],
        [("HS1 c26", "battle_hs1_c26.png"), ("HS2 c26", "battle_hs2_c26.png"),
         ("HS3 c26", "battle_hs3_c26.png"), ("Ship Transiting HS3 c26", "ship_transit_c26.png")],
        [("HS3 Transit: Entry", "ship_transit_entry_c26.png"),
         ("HS3 Transit: Exit", "ship_transit_exit_c26.png")],
    ]
    for r_i, row in enumerate(b_rows):
        y = 52 + r_i * (bh + 32)
        for c_i, (lbl, fname) in enumerate(row):
            im, recs = open_clean(pictures, a.raw_dir / fname)
            src_b.extend(recs)
            x = 12 + c_i * (bw + 8)
            sheet_b.paste(fit_tile(im, bw, bh), (x, y))
            db.text((x + 4, y - 18), lbl, font=f_lbl, fill="#dce7f2")
    outputs.append(save_sheet(pictures, verify, sheet_b, a.review_dir / "sheet_B_battle_cohesion.jpg", src_b, 52 + 2 * (bh + 32) + bh))

    # ---- Sheet C: P1 Galaxy Export A/B (512 vs 1024 vs 2048 vs 1080p mip) + ST-B Stars Before/After
    cw, ch = 360, 210
    sheet_c = Image.new("RGB", (16 + 4 * (cw + 8), 720), (12, 15, 22))
    dc = ImageDraw.Draw(sheet_c)
    pin_cnt = meta4k.get("stb_pinpoint_count_45deg", -1)
    dc.text((12, 8), f"{run_label} | Sheet C: P1 Export A/B (Top) & ST-B Stars Before/After (Bottom; isolated 45-deg count={pin_cnt}, RULEBOOK 10.11 target ~400)", font=f_title, fill="white")
    src_c = []
    galaxy_ab = {}
    c_rows = [
        [("P1 512x256 (4K crop)", "p1_512_crop_4k.png"), ("P1 1024x512 (4K crop)", "p1_1024_crop_4k.png"),
         ("P1 2048x1024 (4K crop)", "p1_2048_crop_4k.png"), ("P1 2048 at 1080p (mip)", "p1_1080_mip.png")],
        [("Stars Before (4K band)", "stars_before_band_4k.png"), ("ST-B After (4K band)", "stars_after_band_4k.png"),
         ("Stars Before (4K sparse)", "stars_before_sparse_4k.png"), ("ST-B After (4K sparse)", "stars_after_sparse_4k.png")],
    ]
    for r_i, row in enumerate(c_rows):
        y = 52 + r_i * (ch + 32)
        for c_i, (lbl, fname) in enumerate(row):
            im, recs = open_clean(pictures, a.raw_dir / fname)
            src_c.extend(recs)
            x = 12 + c_i * (cw + 8)
            if fname.startswith("p1_") and fname.endswith("_4k.png"):
                galaxy_ab[fname] = np.asarray(im, dtype=np.int16)
                tile = galaxy_tile(im, cw, ch)
            else:
                tile = contain_tile(im, cw, ch)
            sheet_c.paste(tile, (x, y))
            dc.text((x + 4, y - 18), lbl, font=f_lbl, fill="#dce7f2")
    p1_delta = np.abs(galaxy_ab["p1_2048_crop_4k.png"] - galaxy_ab["p1_512_crop_4k.png"]).max(axis=-1)
    p1_changed_pct = float((p1_delta > 2).mean() * 100.0)
    dc.text((12, 520), f"Top row includes 1:1 crops. Pixels >2 RGB levels apart (512 vs 2048): {p1_changed_pct:.2f}%.",
            font=f_sm, fill="#cbd5e1")
    outputs.append(save_sheet(pictures, verify, sheet_c, a.review_dir / "sheet_C_galaxy_ab_and_stars.jpg", src_c, 535))

    # ---- Sheet D: Gas Detail, Hull Reflection, Accessibility & Motion Variants
    dw, dh = 280, 210
    sheet_d = Image.new("RGB", (16 + 5 * (dw + 8), 720), (12, 15, 22))
    dd = ImageDraw.Draw(sheet_d)
    rm_ok = meta4k.get("reduce_motion_identical", False)
    m_px = meta4k.get("motion_t0_vs_t10_diff", {}).get("changed_pixels", -1)
    dd.text((12, 8), f"{run_label} | Sheet D: Gas Detail, V2 Hull Reflection, Quality & Shear (t0->t10 changed_px={m_px}; Reduce Motion bit-identical={rm_ok})", font=f_title, fill="white")
    src_d = []
    d_rows = [
        [("Gas Detail OFF (4K)", "gas_detail_off_4k.png"), ("Gas Detail ON (4K)", "gas_detail_on_4k.png"),
         ("V2 Hull Before", "hull_reflection_before_c26.png"), ("V2 Hull + Sun Reflection", "hull_reflection_after_c26.png"), ("Low Quality Analytic Sun", "low_quality_4k.png")],
        [("HS3 Motion t=0s (4K)", "motion_t0_4k.png"), ("HS3 Motion t=10s (shear)", "motion_t10_4k.png"),
         ("Reduce Motion t=0s", "reduce_motion_t0_4k.png"), ("Reduce Motion t=10s (static)", "reduce_motion_t10_4k.png"), ("Reduce Flashing (constant)", "reduce_flashing_4k.png")],
    ]
    for r_i, row in enumerate(d_rows):
        y = 52 + r_i * (dh + 32)
        for c_i, (lbl, fname) in enumerate(row):
            im, recs = open_clean(pictures, a.raw_dir / fname)
            src_d.extend(recs)
            x = 12 + c_i * (dw + 8)
            sheet_d.paste(fit_tile(im, dw, dh), (x, y))
            dd.text((x + 4, y - 18), lbl, font=f_lbl, fill="#dce7f2")
    outputs.append(save_sheet(pictures, verify, sheet_d, a.review_dir / "sheet_D_gas_refl_variants.jpg", src_d, 535))

    # ---- Sheet E: True Base (BEFORE_SHA) vs Candidate (AFTER_SHA) #1502 x12 Contrast, Orbit Strip, Squint & #207 Gate
    ew, eh = 244, 144
    sheet_e = Image.new("RGB", (16 + 6 * (ew + 8), 720), (12, 15, 22))
    de = ImageDraw.Draw(sheet_e)
    de.text((12, 8), f"{run_label} | Sheet E: #1502 Real Bake A/B (x12 Dark Tail), 4K Orbit and Production #207 Gate", font=f_title, fill="white")
    src_e = []
    for row, (name, display) in enumerate((("nebula_storm", "Nebula"), ("deep_storm", "Deep"))):
        y = 52 + row * (eh + 36)
        for col, (control, shot) in enumerate(
            (k, p) for k in ("gas", "sun") for p in ("before", "after_8bit", "after")
        ):
            kind = "Gas" if control == "gas" else "Halo"
            fmt = {"before": "BASE 8-bit", "after_8bit": "AFTER 8-bit", "after": "AFTER 16F"}[shot]
            im, recs = open_clean(pictures, a.raw_dir / f"banding_{name}_{control}_{shot}.png")
            src_e.extend(recs)
            x = 12 + col * (ew + 8)
            sheet_e.paste(contain_tile(contrast_x12(im), ew, eh), (x, y))
            de.text((x + 4, y - 18), f"{display} {kind} {fmt}", font=f_lbl, fill="#dce7f2")

    for i in range(3):
        im, recs = open_clean(pictures, a.raw_dir / f"orbit_{i}_4k.png")
        src_e.extend(recs)
        x = 12 + i * (ew + 8)
        sheet_e.paste(fit_tile(im, ew, eh), (x, 412))
        de.text((x + 4, 394), f"4K Orbit Frame {i + 1}/3", font=f_lbl, fill="#dce7f2")

    hs3_battle, recs_h = open_clean(pictures, a.raw_dir / "battle_hs3_c170.png")
    src_e.extend(recs_h)
    sheet_e.paste(make_histogram_tile(hs3_battle, ew, eh), (12 + 3 * (ew + 8), 412))
    de.text((12 + 3 * (ew + 8) + 4, 394), "HS3 Battle Squint & Histogram", font=f_lbl, fill="#dce7f2")

    if b207.get("present") and b207.get("base_valid") and b207.get("res2160_valid"):
        gate_line = (
            f"Binding #207 (RULEBOOK 3.9 ceiling 12.5 ms): base 1080p frame={b207['base_frame_median_ms']:.2f}ms "
            f"(n={b207['base_samples']}, {'PASS' if b207['passes_1080p_frame_12_5ms'] else 'FAIL'}) | "
            f"res_2160 4K gpu={b207['res2160_gpu_median_ms']:.2f}ms (n={b207['res2160_samples']}, "
            f"{'PASS' if b207['passes_4k_gpu_12_5ms'] else 'FAIL'}) | #1502 3-ctrl 1% parity={'PASS' if band_ok else 'FAIL'}"
        )
    else:
        gate_line = f"Binding #207 (RULEBOOK 3.9 ceiling 12.5 ms): INVALID OR MISSING SAMPLES (base_valid={b207.get('base_valid')}, 4k_valid={b207.get('res2160_valid')})"
    de.text((12, 572), gate_line, font=f_sm, fill="#e2e8f0")
    outputs.append(save_sheet(pictures, verify, sheet_e, a.review_dir / "sheet_E_banding_and_orbit.jpg", src_e, 600))

    # ---- Sheet F: Map & Podium Before/After Parity + Isolated Sun/Galaxy Real Cubemap Pass Proof
    fw, fh = 360, 210
    sheet_f = Image.new("RGB", (16 + 4 * (fw + 8), 720), (12, 15, 22))
    df = ImageDraw.Draw(sheet_f)
    df.text((12, 8), f"{run_label} | Sheet F: Map & Podium Before/After (Top) & Isolated Sun/Galaxy Real Cubemap Refresh Proof (Bottom)", font=f_title, fill="white")
    src_f = []
    f_top = [
        ("Map Sector 3 BEFORE (main)", "before_map_hollow_sun.png"),
        ("Map Sector 3 AFTER (shared Sun)", "after_map_hollow_sun.png"),
        ("Podium BEFORE (main)", "before_podium_hollow_sun.png"),
        ("Podium AFTER (shared Sun)", "after_podium_hollow_sun.png"),
    ]
    for c_i, (lbl, fname) in enumerate(f_top):
        im, recs = open_clean(pictures, a.raw_dir / fname)
        src_f.extend(recs)
        x = 12 + c_i * (fw + 8)
        sheet_f.paste(fit_tile(im, fw, fh), (x, 52))
        df.text((x + 4, 34), lbl, font=f_lbl, fill="#dce7f2")

    f_bot = [
        ("Mirror Probe: Sun ONLY", "radiance_probe_sun_only.png"),
        ("Mirror Probe: P1 Galaxy ONLY", "radiance_probe_gal_only.png"),
        ("Mirror Probe: Both + 60f Shear", "radiance_probe_shear60.png"),
    ]
    for c_i, (lbl, fname) in enumerate(f_bot):
        im, recs = open_clean(pictures, a.raw_dir / fname)
        src_f.extend(recs)
        x = 12 + c_i * (fw + 8)
        sheet_f.paste(fit_tile(im, fw, fh), (x, 294))
        df.text((x + 4, 276), lbl, font=f_lbl, fill="#dce7f2")
    sheet_f.paste(make_radiance_metrics_tile(rad, rad_check, fw, fh), (12 + 3 * (fw + 8), 294))
    df.text((12 + 3 * (fw + 8) + 4, 276), "Real Cubemap Refresh Counts", font=f_lbl, fill="#dce7f2")
    outputs.append(save_sheet(pictures, verify, sheet_f, a.review_dir / "sheet_F_map_podium_and_radiance.jpg", src_f, 535))

    if layouts:
        gw, gh = 320, 180
        sheet_g = Image.new("RGB", (16 + 3 * (gw + 8), 720), (12, 15, 22))
        dg = ImageDraw.Draw(sheet_g)
        dg.text((12, 8), f"{run_label} | Sheet G: Three Battles, Three Bearings", font=f_title, fill="white")
        src_g = []
        for c_i, row in enumerate(layouts):
            x = 12 + c_i * (gw + 8)
            for r_i, (tag, label, camera) in enumerate(SPREAD_VIEWS):
                y = 56 + r_i * (gh + 24)
                view = row["views"][tag]
                vx, vy, vz = view["dir"]
                az = math.degrees(math.atan2(vx, -vz)) % 360
                el = math.degrees(math.asin(max(-1, min(1, vy))))
                im, recs = open_clean(pictures, a.raw_dir / view["file"])
                if not recs or any(rec["source_commit"] != candidate for rec in recs):
                    raise ValueError(f"Sheet G frame from a different revision: {view['file']}")
                src_g.extend(recs)
                sheet_g.paste(contain_tile(im, gw, gh), (x, y))
                dg.text((x, y - 17), f"{row['seed']} | {label} | Cam {camera} | {az:.0f} / {el:+.0f} deg",
                        font=f_lbl, fill="#dce7f2")
        outputs.append(save_sheet(pictures, verify, sheet_g, a.review_dir / "sheet_G_seed_spread.jpg", src_g, 645))

    full_frames = [save_context_frame(pictures, verify, a.raw_dir, a.review_dir, candidate, run_label, frame)
                   for frame in context]

    # Write markdown metrics receipt strictly inside review_dir (inside %OJ_OUT%)
    bake_ab = t4k.get("sky_bake_ab", {})
    b8 = bake_ab.get("rgba8", {})
    b16 = bake_ab.get("rgba16f", {})
    s_sh = rad_check.get("sun_only_shear", {})
    g_sh = rad_check.get("gal_only_shear", {})
    summary_lines = [
        f"# Issue 2662 {run_label} Capture Summary",
        "",
        f"- Adapter: `{t4k.get('adapter', '?')}` ({t4k.get('renderer', '?')}, quality `{t4k.get('quality', '?')}`)",
        "",
        "## 1. Binding #207 Scene Gate (production defaults, 20 ships, ceiling 12.5 ms)",
        "",
    ]
    if b207.get("present"):
        summary_lines.extend([
            f"- `base` (1080p): frame median `{b207['base_frame_median_ms']} ms`, GPU median `{b207['base_gpu_median_ms']} ms`, samples `{b207['base_samples']}` (valid=`{b207['base_valid']}`), texture `{b207['base_texture_mb']} MiB`, late shaders `{b207['base_late_shaders']}`, 12.5 ms gate: `{'PASS' if b207['passes_1080p_frame_12_5ms'] else 'FAIL'}`",
            f"- `res_2160` (4K): GPU median `{b207['res2160_gpu_median_ms']} ms`, frame median `{b207['res2160_frame_median_ms']} ms`, samples `{b207['res2160_samples']}` (valid=`{b207['res2160_valid']}`), texture `{b207['res2160_texture_mb']} MiB`, late shaders `{b207['res2160_late_shaders']}`, 12.5 ms gate: `{'PASS' if b207['passes_4k_gpu_12_5ms'] else 'FAIL'}`",
            f"- Overall RULEBOOK 3.9 verdict: `{'PASS' if b207['passes_rulebook_3_9'] else 'FAIL'}`",
        ])
    else:
        summary_lines.append("- `scene_gate.json` missing -> `FAIL`.")

    summary_lines.extend([
        "",
        "## 2. Separate 4K Preview Ceiling (NOT the #207 gate)",
        "",
        f"- 1080p Cam 170 GPU median: player default RGBA8 `{t1080['rows']['baseline_rgba8_c170']['gpu_median_ms']} ms`, HS3+P1+STB RGBA16F static `{t1080['rows']['hs3_p1_stb_static_c170']['gpu_median_ms']} ms` (delta `{t1080['delta_c170_static_gpu_ms']:+.3f} ms`), animated `{t1080['rows']['hs3_p1_stb_anim_c170']['gpu_median_ms']} ms` (delta `{t1080['delta_c170_anim_gpu_ms']:+.3f} ms`)",
        f"- 4K Cam 170 GPU median: player default RGBA8 `{t4k['rows']['baseline_rgba8_c170']['gpu_median_ms']} ms`, HS3+P1+STB RGBA16F static `{t4k['rows']['hs3_p1_stb_static_c170']['gpu_median_ms']} ms` (delta `{t4k['delta_c170_static_gpu_ms']:+.3f} ms`), animated `{t4k['rows']['hs3_p1_stb_anim_c170']['gpu_median_ms']} ms` (delta `{t4k['delta_c170_anim_gpu_ms']:+.3f} ms`)",
        f"- 4K Cam 26 GPU median: player default RGBA8 `{t4k['rows']['baseline_rgba8_c26']['gpu_median_ms']} ms`, HS3+P1+STB RGBA16F static `{t4k['rows']['hs3_p1_stb_static_c26']['gpu_median_ms']} ms` (delta `{t4k['delta_c26_static_gpu_ms']:+.3f} ms`), animated `{t4k['rows']['hs3_p1_stb_anim_c26']['gpu_median_ms']} ms` (delta `{t4k['delta_c26_anim_gpu_ms']:+.3f} ms`)",
        f"- Look-dev 4K budget: {PREVIEW_4K_GPU_CEILING_MS} ms GPU median at both cameras, static and animated, at least {MIN_VALID_BENCH_SAMPLES} samples per case: `{'PASS' if preview_4k_ok else 'FAIL'}`",
        f"- Draw calls (4K c170): `{t4k['rows']['hs3_p1_stb_static_c170']['draw_calls']}` vs baseline `{t4k['rows']['baseline_rgba8_c170']['draw_calls']}`",
        "",
        "## 3. Same-Seed RGBA8 vs RGBA16F Sky Bake Memory & Load A/B",
        "",
        f"- RGBA8 (ordinary player default): `{b8.get('mib', '?')} MiB` ({b8.get('bytes', '?')} B), cold bake `{b8.get('cold_bake_ms', '?')} ms`, warm disk load `{b8.get('warm_disk_load_ms', '?')} ms`",
        f"- RGBA16F (preview / opt-in): `{b16.get('mib', '?')} MiB` ({b16.get('bytes', '?')} B), cold bake `{b16.get('cold_bake_ms', '?')} ms`, warm disk load `{b16.get('warm_disk_load_ms', '?')} ms`, delta `+{bake_ab.get('vram_delta_mib', '?')} MiB`",
        "",
        "## 4. Isolated Real Cubemap Pass Counts, Motion, Stars & #1502 3-Control Parity",
        "",
        f"- Isolated Sun-only in cubemap: `{rad_check.get('sun_present_in_cubemap')}` (max_diff `{rad.get('sun_only_sphere_diff', {}).get('max_diff')}`), real-pass 60f shear refreshes=`{s_sh.get('cubemap_refreshes')}` / `{s_sh.get('frames_checked')}`f, positive control=`{s_sh.get('positive_control_fired')}` (`r0={s_sh.get('r_t0')}`, `r held={s_sh.get('r_after_hold')}`, `dirty={s_sh.get('r_after_dirty')}`)",
        f"- Isolated P1-only in cubemap: `{rad_check.get('galaxy_present_in_cubemap')}` (max_diff `{rad.get('gal_only_sphere_diff', {}).get('max_diff')}`), real-pass 60f shear refreshes=`{g_sh.get('cubemap_refreshes')}` / `{g_sh.get('frames_checked')}`f, positive control=`{g_sh.get('positive_control_fired')}` (`r0={g_sh.get('r_t0')}`, `r held={g_sh.get('r_after_hold')}`, `dirty={g_sh.get('r_after_dirty')}`)",
        f"- Radiance proof verdict (`PROCESS_MODE_INCREMENTAL={rad_check.get('process_mode_incremental')}`, `REFLECTION_SOURCE_SKY={rad_check.get('reflection_source_sky')}`): `{'PASS' if rad_check.get('passes_radiance_proof') else 'FAIL'}`",
        f"- ST-B isolated 45-deg pinpoint count: `{pin_cnt}` (RULEBOOK 10.11 target ~400)",
        f"- Motion t=0s vs t=10s changed pixels: `{m_px}`; Reduce Motion t=0s vs t=10s bit-identical: `{rm_ok}`",
        f"- Late-dirty negative detected in the clean hold: `{rad_check.get('late_dirty_negative_ok')}`",
        f"- HS3 darkest 16x16 within the shadow, RGB8 mean: `{hs3_patch}` (all channels below 12)",
        f"- P1 512 vs 2048 at matched 4K framing: `{p1_changed_pct:.2f}%` of pixels differ by more than 2 RGB8 levels",
        f"- #1502 production 8-bit base vs candidate parity: `{band8_cmp['all_within_1pct']}` ({json.dumps(band8_cmp.get('views', {}))})",
        f"- #1502 true BEFORE_SHA vs AFTER_SHA banding comparison (real bake formats + 1% parity on baked dark, gas, and halo=`{band_cmp['all_within_1pct']}`): `{json.dumps(band_cmp.get('views', {}))}`",
        "",
    ])
    if layouts:
        spread_timings = [_as_dict(t4k.get("rows")).get(name, {}) for name in PREVIEW_4K_SPREAD_ROWS]
        summary_lines.append(f"- Extra 4K preview timing in the separate P1 veil and nebula bank views (same 12.5 ms ceiling): `{spread_timings}`.")
        summary_lines.append(f"- HS3 matched 4K crop mean linear luminance `{hs3_luma:.6f}`, run 7 ceiling `{RUN7_HS3_MEAN_LINEAR_LUMA:.6f}`.")
        summary_lines.append("- Sheet G: all nine views HUD-clear, with hero bearings over 101 degrees apart in each of three neighbouring seeds.")
    if a.run >= 19:
        sparse, band = (meta4k["stb_sparse_crop"], meta4k["stb_band_crop"])
        summary_lines.append(f"- Fixed 4K sky crops (Run 16 floor): `{sparse['pinpoints']}` sparse stars and "
                             f"`{band['mean_luma'] * 255:.3f}` mean band luma in 8-bit display levels.")
    if full_frames:
        summary_lines.extend(["", "## Sheet H | Full battle frames", "",
                              f"All {len(full_frames)} battle frames use native 1920x1080 pixels with the HUD on. "
                              "The 4K hero crops are extras."])
        if a.run >= 12:
            summary_lines.append("Each seed opens with the unsearched Home view at Cam 170. Every sidecar records the applied pose.")
        for seed in SPREAD_SEEDS:
            links = [f"[{label} Cam {camera}]({name})" for row_seed, label, camera, _, name, _ in context if row_seed == seed]
            summary_lines.append(f"- Seed {seed} | " + " | ".join(links))
    gate_ok = all((b207.get("passes_rulebook_3_9"), band_ok, rad_check.get("passes_radiance_proof"),
                   preview_4k_ok, max(hs3_patch) < 12.0, p1_changed_pct > 0.0,
                   rm_ok is True, _valid_samples(m_px) > 0))
    if a.run >= 8:
        gate_ok = gate_ok and 0.0 < hs3_luma <= RUN7_HS3_MEAN_LINEAR_LUMA
    summary_lines.append(f"- Required gates: `{'PASS' if gate_ok else 'FAIL'}`")
    (a.review_dir / "summary_2662.md").write_text("\n".join(summary_lines), encoding="utf-8")
    if not gate_ok:
        print("FAIL: a capture gate failed; see summary_2662.md. Sheets kept without a PASS marker.")
        sys.exit(1)
    (a.review_dir / "PASS.txt").write_text(
        f"PASS: {len(outputs)} look-dev sheets and {len(full_frames)} native battle frames "
        "with #207, preview 4K budget, 8-bit/16F banding, radiance and hero checks\n",
        encoding="utf-8",
    )


if __name__ == "__main__":
    main()
