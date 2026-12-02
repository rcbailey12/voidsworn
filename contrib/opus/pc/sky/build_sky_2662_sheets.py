"""Compose labelled, provenance-checked <=720px look-dev sheets for issue #2662 (R512 / R517)."""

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
    """Amplify dark gradients x12 around black to expose any 8-bit banding or contour rings."""
    arr = np.asarray(img, dtype=np.float32) * 12.0
    return Image.fromarray(np.clip(arr, 0.0, 255.0).astype(np.uint8), mode="RGB")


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


def make_radiance_metrics_tile(rad: dict, tw: int, th: int) -> Image.Image:
    """Render isolated Sun/Galaxy radiance probe metrics + live cubemap update canary card."""
    out = Image.new("RGB", (tw, th), (14, 19, 28))
    draw = ImageDraw.Draw(out)
    draw.rectangle((1, 1, tw - 2, th - 2), outline="#334155")
    f_hd = font(13)
    f_tx = font(11)
    sun_d = rad.get("sun_only_sphere_diff", {})
    gal_d = rad.get("gal_only_sphere_diff", {})
    sh_d = rad.get("shear_60f_sphere_diff", {})
    updates = rad.get("cubemap_updates_during_60f_shear", -1)
    ctrl_ok = bool(rad.get("canary_positive_control_fired", False))
    zero_ok = bool(rad.get("zero_cubemap_refresh_during_shear", False))
    lines = [
        ("Isolated Radiance + Update Canary", "#f8fafc", f_hd),
        (f"Sun-only in cubemap: {rad.get('sun_present_in_cubemap', False)} (d={sun_d.get('max_diff', 0):.3f})", "#86efac" if rad.get("sun_present_in_cubemap") else "#fca5a5", f_tx),
        (f"P1-only in cubemap: {rad.get('galaxy_present_in_cubemap', False)} (d={gal_d.get('max_diff', 0):.3f})", "#86efac" if rad.get("galaxy_present_in_cubemap") else "#fca5a5", f_tx),
        (f"Canary 60f shear updates: {updates} (ctrl={ctrl_ok})", "#86efac" if (ctrl_ok and updates == 0) else "#fca5a5", f_tx),
        (f"  r0={rad.get('canary_r_t0', 0):.3f} r60={rad.get('canary_r_t60', 0):.3f} dirty={rad.get('canary_r_after_dirty', 0):.3f}", "#cbd5e1", f_tx),
        (f"Shear 60f sphere px={sh_d.get('changed_pixels', -1)} pass={zero_ok}", "#cbd5e1", f_tx),
        (f"INCREMENTAL={rad.get('process_mode_incremental', False)} SKY={rad.get('reflection_source_sky', False)}", "#94a3b8", f_tx),
    ]
    y = 12
    for txt, col, fnt in lines:
        draw.text((10, y), txt, font=fnt, fill=col)
        y += 26
    return out


def _valid_pos_ms(val) -> float | None:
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


def parse_bench207(bench_dir: Path) -> dict:
    """Parse RULEBOOK 3.9 #207 scene_gate.json with strict 12.5 ms ceiling for BOTH 1080p frame and 4K GPU + valid samples."""
    sg_path = bench_dir / "scene_gate.json"
    if not sg_path.exists():
        return {"present": False, "passes_1080p_frame_12_5ms": False, "passes_4k_gpu_12_5ms": False, "passes_rulebook_3_9": False}
    sg = json.loads(sg_path.read_text(encoding="utf-8"))
    modes = sg.get("modes", {})
    base_rows = modes.get("base", [])
    r2160_rows = modes.get("res_2160", [])
    base = base_rows[0] if base_rows else {}
    r2160 = r2160_rows[0] if r2160_rows else {}

    base_frame = _valid_pos_ms(base.get("frame_median"))
    base_gpu = _valid_pos_ms(base.get("gpu_median"))
    base_samples = _valid_samples(base.get("frames"))

    r2160_frame = _valid_pos_ms(r2160.get("frame_median"))
    r2160_gpu = _valid_pos_ms(r2160.get("gpu_median"))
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


def compare_banding_metrics(before_doc: dict, after_doc: dict) -> dict:
    """Compare true base (BEFORE_SHA) vs candidate (AFTER_SHA) #1502 banding metrics and enforce <= 1.0% brightness parity."""
    out = {"views": {}, "all_within_1pct": True}
    b_views = before_doc.get("views", {})
    a_views = after_doc.get("views", {})
    planned = {"nebula_storm", "deep_storm"} | set(before_doc.get("planned_views", [])) | set(after_doc.get("planned_views", []))
    all_names = set(b_views.keys()) | set(a_views.keys()) | planned
    out["missing_views"] = sorted(n for n in all_names if n not in b_views or n not in a_views)
    if out["missing_views"]:
        out["all_within_1pct"] = False
    for vname in sorted(set(b_views.keys()) & set(a_views.keys())):
        bv = b_views[vname]
        av = a_views[vname]
        b_raw = bv.get("baked_dark_stats", {}).get("mean_luminance")
        a_raw = av.get("baked_dark_stats", {}).get("mean_luminance")
        if b_raw is None or a_raw is None:
            out["all_within_1pct"] = False
            out["views"][vname] = {"missing_luminance": True, "brightness_parity_within_1pct": False}
            continue
        b_lum = float(b_raw)
        a_lum = float(a_raw)
        delta_pct = abs(a_lum - b_lum) / max(b_lum, 1e-5) * 100.0
        within_1pct = delta_pct <= 1.0
        if not within_1pct:
            out["all_within_1pct"] = False
        out["views"][vname] = {
            "before_is_rgbah": bool(bv.get("is_rgbah", False)),
            "after_is_rgbah": bool(av.get("is_rgbah", False)),
            "before_baked_levels": bv.get("baked_dark_stats", {}).get("unique_dark_levels", 0),
            "after_baked_levels": av.get("baked_dark_stats", {}).get("unique_dark_levels", 0),
            "before_screen_gas_levels": bv.get("screen_gas_stats", {}).get("unique_dark_levels", 0),
            "after_screen_gas_levels": av.get("screen_gas_stats", {}).get("unique_dark_levels", 0),
            "before_halo_radial_levels": bv.get("screen_sun_halo_stats", {}).get("unique_radial_levels", 0),
            "after_halo_radial_levels": av.get("screen_sun_halo_stats", {}).get("unique_radial_levels", 0),
            "before_halo_plateaus": bv.get("screen_sun_halo_stats", {}).get("plateau_runs", 0),
            "after_halo_plateaus": av.get("screen_sun_halo_stats", {}).get("plateau_runs", 0),
            "mean_luminance_delta_pct": round(delta_pct, 3),
            "brightness_parity_within_1pct": within_1pct,
        }
    if not out["views"]:
        out["all_within_1pct"] = False
    return out


def save_sheet(pictures, verify, sheet: Image.Image, out_path: Path, sources: list, min_y: int) -> Path:
    if sheet.height > 720:
        raise ValueError(f"Sheet {out_path.name} height {sheet.height} exceeds 720 px limit")
    pictures.save(sheet, out_path, sources=sources, quality=95)
    meta = verify(out_path)
    if meta["stamp_box"][1] < min_y:
        raise ValueError(f"Provenance footer covers content in {out_path.name}")
    return out_path


def run_self_test() -> None:
    """Verify RULEBOOK 3.9 #207 gate parser and #1502 1% brightness parity logic fail when they should and pass on valid data."""
    with tempfile.TemporaryDirectory() as td:
        d = Path(td)
        # 1. Must REJECT 14.0 ms 1080p frame median (> 12.5 ms) and 0.0 ms 4K GPU median / 0 samples.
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

        # 2. Must REJECT 0.0 ms 4K GPU even when frames=360.
        (d / "scene_gate.json").write_text(json.dumps({
            "adapter": "test",
            "modes": {
                "base": [{"frame_median": 9.5, "gpu_median": 3.2, "frames": 360, "texture_mb": 100, "late_shaders": 0}],
                "res_2160": [{"frame_median": 11.0, "gpu_median": 0.0, "frames": 360, "texture_mb": 100, "late_shaders": 0}],
            },
        }), encoding="utf-8")
        bad0 = parse_bench207(d)
        assert bad0["passes_1080p_frame_12_5ms"], f"valid 9.5 ms 1080p should PASS: {bad0}"
        assert not bad0["passes_4k_gpu_12_5ms"], f"0.0 ms 4K GPU must FAIL even with 360 frames: {bad0}"
        assert not bad0["passes_rulebook_3_9"], f"overall gate must FAIL on 0.0 ms 4K GPU: {bad0}"

        # 3. Must PASS valid <= 12.5 ms measured rows with >= 60 samples.
        (d / "scene_gate.json").write_text(json.dumps({
            "adapter": "test",
            "modes": {
                "base": [{"frame_median": 9.8, "gpu_median": 4.2, "frames": 360, "texture_mb": 110, "late_shaders": 0}],
                "res_2160": [{"frame_median": 12.1, "gpu_median": 10.9, "frames": 360, "texture_mb": 140, "late_shaders": 0}],
            },
        }), encoding="utf-8")
        good = parse_bench207(d)
        assert good["passes_1080p_frame_12_5ms"] and good["passes_4k_gpu_12_5ms"] and good["passes_rulebook_3_9"], f"valid #207 row should PASS: {good}"

        # 4. Banding 1% brightness parity check must fail on > 1.0% drift and pass on <= 1.0%.
        b_bad = compare_banding_metrics(
            {"views": {"nebula_storm": {"baked_dark_stats": {"mean_luminance": 0.100, "unique_dark_levels": 60}}, "deep_storm": {"baked_dark_stats": {"mean_luminance": 0.100, "unique_dark_levels": 60}}}},
            {"views": {"nebula_storm": {"baked_dark_stats": {"mean_luminance": 0.1015, "unique_dark_levels": 124}}, "deep_storm": {"baked_dark_stats": {"mean_luminance": 0.100, "unique_dark_levels": 124}}}},
        )
        assert not b_bad["all_within_1pct"], f"1.5% brightness drift must FAIL 1% parity: {b_bad}"
        b_ok = compare_banding_metrics(
            {"views": {"nebula_storm": {"baked_dark_stats": {"mean_luminance": 0.100, "unique_dark_levels": 60}}, "deep_storm": {"baked_dark_stats": {"mean_luminance": 0.100, "unique_dark_levels": 60}}}},
            {"views": {"nebula_storm": {"baked_dark_stats": {"mean_luminance": 0.1004, "unique_dark_levels": 124}}, "deep_storm": {"baked_dark_stats": {"mean_luminance": 0.1002, "unique_dark_levels": 124}}}},
        )
        assert b_ok["all_within_1pct"], f"0.4% brightness drift should PASS 1% parity: {b_ok}"
        one = {"views": {"nebula_storm": {"baked_dark_stats": {"mean_luminance": 0.100}}}}
        b_shared_missing = compare_banding_metrics(one, one)
        assert not b_shared_missing["all_within_1pct"], f"both reports omitting deep_storm must FAIL parity: {b_shared_missing}"

    print("PASS: build_sky_2662_sheets self-test (#207 12.5 ms + valid samples + #1502 1% parity)")


def main() -> None:
    if "--self-test" in sys.argv:
        run_self_test()
        return

    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("tools", type=Path)
    parser.add_argument("raw_dir", type=Path)
    parser.add_argument("bench207_dir", type=Path)
    parser.add_argument("review_dir", type=Path)
    a = parser.parse_args()

    sys.path.insert(0, str(a.tools))
    from picture_provenance import Review, verify

    a.review_dir.mkdir(parents=True, exist_ok=True)
    pictures = Review("pre-merge capture")

    meta4k = json.loads((a.raw_dir / "heroes_4k_meta.json").read_text(encoding="utf-8"))
    t1080 = json.loads((a.raw_dir / "timing_1920x1080.json").read_text(encoding="utf-8"))
    t4k = json.loads((a.raw_dir / "timing_3840x2160.json").read_text(encoding="utf-8"))
    rad = json.loads((a.raw_dir / "radiance_probe.json").read_text(encoding="utf-8"))
    b207 = parse_bench207(a.bench207_dir)

    band_before_p = a.raw_dir / "banding_before_metrics.json"
    band_after_p = a.raw_dir / "banding_after_metrics.json"
    if band_before_p.exists() and band_after_p.exists():
        band_cmp = compare_banding_metrics(
            json.loads(band_before_p.read_text(encoding="utf-8")),
            json.loads(band_after_p.read_text(encoding="utf-8")),
        )
    else:
        band_cmp = {"views": {}, "all_within_1pct": False, "note": "missing before/after banding JSONs"}

    f_title = font(18)
    f_lbl = font(13)
    f_sm = font(11)
    outputs = []

    # ---- Sheet A: 4K Native 1:1 Hero Close-Ups + x12 Contrast Banding Audit
    tw, th = 310, 310
    sheet_a = Image.new("RGB", (16 + 5 * (tw + 8), 720), (12, 15, 22))
    da = ImageDraw.Draw(sheet_a)
    da.text((12, 8), "Sheet A: 4K Native 1:1 Hero Close-Ups (HS1, HS2, HS3, P1 2048, x12 Corona Audit)", font=f_title, fill="white")
    src_a = []
    a_items = [
        ("HS1 (1.5 deg, 4K 1:1)", "hs1_crop_4k.png", False),
        ("HS2 (3.5 deg, 4K 1:1)", "hs2_crop_4k.png", False),
        ("HS3 (6.5 deg, 4K 1:1)", "hs3_crop_4k.png", False),
        ("P1 Spiral (2048, 4K 1:1)", "p1_2048_crop_4k.png", False),
        ("HS3 Corona x12 Contrast", "hs3_corona_4k.png", True),
    ]
    for i, (lbl, fname, x12) in enumerate(a_items):
        im, recs = open_clean(pictures, a.raw_dir / fname)
        src_a.extend(recs)
        tile = fit_tile(contrast_x12(im) if x12 else im, tw, th, native_crop=not x12)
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
    bw, bh = 370, 210
    sheet_b = Image.new("RGB", (16 + 4 * (bw + 8), 720), (12, 15, 22))
    db = ImageDraw.Draw(sheet_b)
    db.text((12, 8), "Sheet B: Full In-Battle Cohesion (Top: Cam 170 Before / HS1 / HS2 / HS3; Bottom: Cam 26 HS1 / HS2 / HS3 / Ship Transit)", font=f_title, fill="white")
    src_b = []
    b_rows = [
        [("Before (Today) c170", "battle_before_c170.png"), ("HS1 + P1 + STB c170", "battle_hs1_c170.png"),
         ("HS2 + P1 + STB c170", "battle_hs2_c170.png"), ("HS3 + P1 + STB c170", "battle_hs3_c170.png")],
        [("HS1 c26", "battle_hs1_c26.png"), ("HS2 c26", "battle_hs2_c26.png"),
         ("HS3 c26", "battle_hs3_c26.png"), ("Ship Transiting HS3 c26", "ship_transit_c26.png")],
    ]
    for r_i, row in enumerate(b_rows):
        y = 52 + r_i * (bh + 32)
        for c_i, (lbl, fname) in enumerate(row):
            im, recs = open_clean(pictures, a.raw_dir / fname)
            src_b.extend(recs)
            x = 12 + c_i * (bw + 8)
            sheet_b.paste(fit_tile(im, bw, bh), (x, y))
            db.text((x + 4, y - 18), lbl, font=f_lbl, fill="#dce7f2")
    outputs.append(save_sheet(pictures, verify, sheet_b, a.review_dir / "sheet_B_battle_cohesion.jpg", src_b, 535))

    # ---- Sheet C: P1 Galaxy Export A/B (512 vs 1024 vs 2048 vs 1080p mip) + ST-B Stars Before/After
    cw, ch = 360, 210
    sheet_c = Image.new("RGB", (16 + 4 * (cw + 8), 720), (12, 15, 22))
    dc = ImageDraw.Draw(sheet_c)
    pin_cnt = meta4k.get("stb_pinpoint_count_45deg", -1)
    dc.text((12, 8), f"Sheet C: P1 Export A/B (Top) & ST-B Stars Before/After (Bottom; isolated 45-deg count={pin_cnt}, RULEBOOK 10.11 target ~400)", font=f_title, fill="white")
    src_c = []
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
            sheet_c.paste(fit_tile(im, cw, ch), (x, y))
            dc.text((x + 4, y - 18), lbl, font=f_lbl, fill="#dce7f2")
    outputs.append(save_sheet(pictures, verify, sheet_c, a.review_dir / "sheet_C_galaxy_ab_and_stars.jpg", src_c, 535))

    # ---- Sheet D: Gas Detail, Hull Reflection, Accessibility & Motion Variants
    dw, dh = 360, 210
    sheet_d = Image.new("RGB", (16 + 4 * (dw + 8), 720), (12, 15, 22))
    dd = ImageDraw.Draw(sheet_d)
    rm_ok = meta4k.get("reduce_motion_identical", False)
    m_px = meta4k.get("motion_t0_vs_t10_diff", {}).get("changed_pixels", -1)
    dd.text((12, 8), f"Sheet D: Gas Detail, V2 Hull Reflection, Quality & Shear (t0->t10 changed_px={m_px}; Reduce Motion bit-identical={rm_ok})", font=f_title, fill="white")
    src_d = []
    d_rows = [
        [("Gas Detail OFF (4K)", "gas_detail_off_4k.png"), ("Gas Detail ON (4K)", "gas_detail_on_4k.png"),
         ("V2 Hull Reflection (Sun Glint)", "hull_reflection_c26.png"), ("Low Quality Analytic Sun", "low_quality_4k.png")],
        [("HS3 Motion t=0s (4K)", "motion_t0_4k.png"), ("HS3 Motion t=10s (shear)", "motion_t10_4k.png"),
         ("Reduce Motion t=10s (static)", "reduce_motion_t10_4k.png"), ("Reduce Flashing (constant)", "reduce_flashing_4k.png")],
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
    ew, eh = 360, 200
    sheet_e = Image.new("RGB", (16 + 4 * (ew + 8), 720), (12, 15, 22))
    de = ImageDraw.Draw(sheet_e)
    de.text((12, 8), "Sheet E: #1502 Actual Base vs Candidate (x12 Contrast), 4K Orbit Strip, Squint & #207 Gate (12.5 ms Ceiling)", font=f_title, fill="white")
    src_e = []
    e_top = [
        ("nebula_storm Gas BASE x12", "banding_nebula_storm_gas_before.png", True),
        ("nebula_storm Gas AFTER x12", "banding_nebula_storm_gas_after.png", True),
        ("nebula_storm Sun Halo BASE x12", "banding_nebula_storm_sun_before.png", True),
        ("nebula_storm Sun Halo AFTER x12", "banding_nebula_storm_sun_after.png", True),
    ]
    for i, (lbl, fname, x12) in enumerate(e_top):
        im, recs = open_clean(pictures, a.raw_dir / fname)
        src_e.extend(recs)
        x = 12 + i * (ew + 8)
        sheet_e.paste(fit_tile(contrast_x12(im) if x12 else im, ew, eh), (x, 52))
        de.text((x + 4, 34), lbl, font=f_lbl, fill="#dce7f2")

    for i in range(3):
        im, recs = open_clean(pictures, a.raw_dir / f"orbit_{i}_4k.png")
        src_e.extend(recs)
        x = 12 + i * (ew + 8)
        sheet_e.paste(fit_tile(im, ew, eh), (x, 282))
        de.text((x + 4, 264), f"4K Orbit Frame {i + 1}/3", font=f_lbl, fill="#dce7f2")

    hs3_battle, recs_h = open_clean(pictures, a.raw_dir / "battle_hs3_c170.png")
    src_e.extend(recs_h)
    sheet_e.paste(make_histogram_tile(hs3_battle, ew, eh), (12 + 3 * (ew + 8), 282))
    de.text((12 + 3 * (ew + 8) + 4, 264), "HS3 Battle Squint & Histogram", font=f_lbl, fill="#dce7f2")

    if b207.get("present") and b207.get("base_valid") and b207.get("res2160_valid"):
        gate_line = (
            f"Binding #207 (RULEBOOK 3.9 ceiling 12.5 ms): base 1080p frame={b207['base_frame_median_ms']:.2f}ms "
            f"(n={b207['base_samples']}, {'PASS' if b207['passes_1080p_frame_12_5ms'] else 'FAIL'}) | "
            f"res_2160 4K gpu={b207['res2160_gpu_median_ms']:.2f}ms (n={b207['res2160_samples']}, "
            f"{'PASS' if b207['passes_4k_gpu_12_5ms'] else 'FAIL'}) | 1% parity={band_cmp['all_within_1pct']}"
        )
    else:
        gate_line = f"Binding #207 (RULEBOOK 3.9 ceiling 12.5 ms): INVALID OR MISSING SAMPLES (base_valid={b207.get('base_valid')}, 4k_valid={b207.get('res2160_valid')})"
    de.text((12, 494), gate_line, font=f_sm, fill="#e2e8f0")
    outputs.append(save_sheet(pictures, verify, sheet_e, a.review_dir / "sheet_E_banding_and_orbit.jpg", src_e, 520))

    # ---- Sheet F: Map & Podium Before/After Parity + Isolated Sun/Galaxy Radiance Probes + Update Canary
    fw, fh = 360, 210
    sheet_f = Image.new("RGB", (16 + 4 * (fw + 8), 720), (12, 15, 22))
    df = ImageDraw.Draw(sheet_f)
    df.text((12, 8), "Sheet F: Map & Podium Before/After (Top) & Isolated Sun/Galaxy Radiance Probes + Update Canary (Bottom)", font=f_title, fill="white")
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
    sheet_f.paste(make_radiance_metrics_tile(rad, fw, fh), (12 + 3 * (fw + 8), 294))
    df.text((12 + 3 * (fw + 8) + 4, 276), "Radiance & Canary Update Count", font=f_lbl, fill="#dce7f2")
    outputs.append(save_sheet(pictures, verify, sheet_f, a.review_dir / "sheet_F_map_podium_and_radiance.jpg", src_f, 535))

    # Write markdown metrics receipt strictly inside review_dir (inside %OJ_OUT%)
    bake_ab = t4k.get("sky_bake_ab", {})
    b8 = bake_ab.get("rgba8", {})
    b16 = bake_ab.get("rgba16f", {})
    summary_lines = [
        "# Issue 2662 Run 1 Look-Dev Capture Summary",
        "",
        f"- Adapter: `{t4k.get('adapter', '?')}` ({t4k.get('renderer', '?')}, quality `{t4k.get('quality', '?')}`)",
        "",
        "## 1. Binding RULEBOOK 3.9 / #207 Scene Gate (`bench/scene_gate.tscn`, 20 ships, ceiling 12.5 ms)",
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
        "## 2. Diagnostic Preview A/B Timing (NOT the #207 gate)",
        "",
        f"- 1080p Cam 170 GPU median: baseline RGBA8 `{t1080['rows']['baseline_rgba8_c170']['gpu_median_ms']} ms`, HS3+P1+STB RGBA16F static `{t1080['rows']['hs3_p1_stb_static_c170']['gpu_median_ms']} ms` (delta `{t1080['delta_c170_static_gpu_ms']:+.3f} ms`), animated `{t1080['rows']['hs3_p1_stb_anim_c170']['gpu_median_ms']} ms` (delta `{t1080['delta_c170_anim_gpu_ms']:+.3f} ms`)",
        f"- 4K Cam 170 GPU median: baseline RGBA8 `{t4k['rows']['baseline_rgba8_c170']['gpu_median_ms']} ms`, HS3+P1+STB RGBA16F static `{t4k['rows']['hs3_p1_stb_static_c170']['gpu_median_ms']} ms` (delta `{t4k['delta_c170_static_gpu_ms']:+.3f} ms`), animated `{t4k['rows']['hs3_p1_stb_anim_c170']['gpu_median_ms']} ms` (delta `{t4k['delta_c170_anim_gpu_ms']:+.3f} ms`)",
        f"- 4K Cam 26 GPU median: baseline RGBA8 `{t4k['rows']['baseline_rgba8_c26']['gpu_median_ms']} ms`, HS3+P1+STB RGBA16F static `{t4k['rows']['hs3_p1_stb_static_c26']['gpu_median_ms']} ms` (delta `{t4k['delta_c26_static_gpu_ms']:+.3f} ms`), animated `{t4k['rows']['hs3_p1_stb_anim_c26']['gpu_median_ms']} ms` (delta `{t4k['delta_c26_anim_gpu_ms']:+.3f} ms`)",
        f"- Draw calls (4K c170): `{t4k['rows']['hs3_p1_stb_static_c170']['draw_calls']}` vs baseline `{t4k['rows']['baseline_rgba8_c170']['draw_calls']}`",
        "",
        "## 3. Same-Seed RGBA8 vs RGBA16F Sky Bake Memory & Load A/B",
        "",
        f"- RGBA8 (ordinary Run 1 default): `{b8.get('mib', '?')} MiB` ({b8.get('bytes', '?')} B), cold bake `{b8.get('cold_bake_ms', '?')} ms`, warm disk load `{b8.get('warm_disk_load_ms', '?')} ms`",
        f"- RGBA16F (preview / opt-in): `{b16.get('mib', '?')} MiB` ({b16.get('bytes', '?')} B), cold bake `{b16.get('cold_bake_ms', '?')} ms`, warm disk load `{b16.get('warm_disk_load_ms', '?')} ms`, delta `+{bake_ab.get('vram_delta_mib', '?')} MiB`",
        "",
        "## 4. Isolated Radiance Probes, Canary Update Counter, Motion, Stars & True #1502 A/B",
        "",
        f"- Isolated Sun-only in cubemap: `{rad.get('sun_present_in_cubemap')}` (max_diff `{rad.get('sun_only_sphere_diff', {}).get('max_diff')}`)",
        f"- Isolated P1-only in cubemap: `{rad.get('galaxy_present_in_cubemap')}` (max_diff `{rad.get('gal_only_sphere_diff', {}).get('max_diff')}`)",
        f"- Live cubemap update canary: `cubemap_updates_during_60f_shear={rad.get('cubemap_updates_during_60f_shear')}`, positive control fired=`{rad.get('canary_positive_control_fired')}` (`r0={rad.get('canary_r_t0')}`, `r60={rad.get('canary_r_t60')}`, `dirty={rad.get('canary_r_after_dirty')}`), zero refresh verdict=`{rad.get('zero_cubemap_refresh_during_shear')}`",
        f"- ST-B isolated 45-deg pinpoint count: `{pin_cnt}` (RULEBOOK 10.11 target ~400)",
        f"- Motion t=0s vs t=10s changed pixels: `{m_px}`; Reduce Motion t=0s vs t=10s bit-identical: `{rm_ok}`",
        f"- #1502 true BEFORE_SHA vs AFTER_SHA banding comparison (all within 1% brightness parity=`{band_cmp['all_within_1pct']}`): `{json.dumps(band_cmp.get('views', {}))}`",
        "",
    ])
    gate_ok = bool(b207.get("present")) and bool(b207.get("passes_rulebook_3_9")) and bool(band_cmp.get("all_within_1pct"))
    summary_lines.append(f"- Required gates (#207 and 1% parity): `{'PASS' if gate_ok else 'FAIL'}`")
    (a.review_dir / "summary_2662.md").write_text("\n".join(summary_lines), encoding="utf-8")
    if not gate_ok:
        print("FAIL: a required gate failed (#207 12.5 ms or 1% brightness parity); sheets and summary kept, no PASS marker")
        sys.exit(1)
    (a.review_dir / "PASS.txt").write_text(
        f"PASS: {len(outputs)} labelled <=720px look-dev sheets + provenance sidecars + #207 scene gate (12.5 ms ceiling) + true base/candidate #1502 A/B\n",
        encoding="utf-8",
    )


if __name__ == "__main__":
    main()
