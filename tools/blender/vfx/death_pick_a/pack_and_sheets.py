"""Pack Issue 3562 Stage 1 (Pick A) renders into 4x4 2048x2048 atlases, enforce anti-stub quality
gates, and generate <=720px raw contact strips + 1:1 native 512px tile crops for Ryan's sign-off.

Pure Python (numpy + Pillow, zero bpy). Never writes to live godot/fx/atlases/ during Stage 1.

Usage:
  python pack_and_sheets.py BAKE_OUT PACK_OUT [--commit SHA] [--assets ...] [--allow-cpu-selftest]
"""
from __future__ import annotations

import argparse
import hashlib
import json
import pathlib
import re
import subprocess
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFont

HERE = pathlib.Path(__file__).resolve().parent
if str(HERE) not in sys.path:
    sys.path.insert(0, str(HERE))

from quality_gate import evaluate_asset_frames, validate_manifest_provenance
from specs import (
    ASSETS,
    ASSET_ORDER,
    FRAMES,
    GRID,
    MAX_CONTACT_STRIP_HEIGHT,
    STATION_DEATH_POLICY,
    resolve_assets,
)


BG_DARK = (10, 15, 24)
CARD_DARK = (16, 23, 36)
BORDER_COL = (44, 58, 82)
TEXT_TITLE = (242, 238, 224)
TEXT_SUB = (168, 186, 212)
TEXT_ACCENT = (238, 198, 122)


def _load_font(px: int):
    for candidate in ("C:/Windows/Fonts/arialbd.ttf", "C:/Windows/Fonts/arial.ttf", "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"):
        try:
            return ImageFont.truetype(candidate, px)
        except Exception:
            continue
    try:
        return ImageFont.load_default(size=px)
    except TypeError:
        return ImageFont.load_default()


def _sha256(path: pathlib.Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def _resolve_commit(commit: str | None = None, *, allow_cpu_selftest: bool = False) -> tuple[str, str]:
    """Return (source_commit, rev_short10) from explicit --commit or git HEAD."""
    raw = (commit or "").strip()
    if raw:
        if not re.fullmatch(r"[0-9a-fA-F]{7,40}", raw):
            raise ValueError(f"Invalid --commit SHA '{raw}' (expected 7 to 40 hex characters)")
        full = raw.lower()
        return full, full[:10]
    for git_args in (["git", "rev-parse", "HEAD"], ["git", "rev-parse", "--short=10", "HEAD"]):
        try:
            res = subprocess.run(
                git_args,
                cwd=str(HERE),
                capture_output=True,
                text=True,
                check=True,
                timeout=10,
            )
            got = res.stdout.strip().lower()
            if re.fullmatch(r"[0-9a-f]{7,40}", got):
                return got, got[:10]
        except Exception:
            continue
    if allow_cpu_selftest:
        return "unknown", "unknown"
    raise ValueError("Unable to determine producing commit SHA; pass --commit <sha>")


def _select_crop_frames(spec: dict, peak_i: int, frame_count: int) -> list[tuple[str, int]]:
    """Select 3 distinct valid frame indices in [0, frame_count - 1], safely handling frame 0 or final-frame peaks."""
    if frame_count <= 0:
        raise ValueError("Cannot select crop frames from an empty frame list")
    last_i = frame_count - 1
    peak_clamped = max(0, min(last_i, int(peak_i)))
    if frame_count < 3:
        return [(f"f{i:02d}", i) for i in range(frame_count)]

    kf0, kf1, kf2 = spec["key_frames"]
    if peak_clamped >= last_i:
        early_i = max(0, min(max(1, kf0), last_i - 2))
        pre_peak_i = max(early_i + 1, min(kf2, last_i - 1))
        return [("early", early_i), ("pre_peak", pre_peak_i), ("peak", last_i)]
    if peak_clamped <= 0:
        mid_i = max(1, min(kf1, last_i - 1))
        late_i = min(last_i, max(mid_i + 1, min(last_i - 1, kf2)))
        return [("peak", 0), ("mid", mid_i), ("late", late_i)]

    early_i = max(0, min(max(1, kf0), peak_clamped - 1))
    late_i = min(last_i, max(peak_clamped + 1, min(last_i - 1, kf2)))
    return [("early", early_i), ("peak", peak_clamped), ("late", late_i)]


def _blur(x: np.ndarray) -> np.ndarray:
    return (x + np.roll(x, 1, 0) + np.roll(x, -1, 0) + np.roll(x, 1, 1) + np.roll(x, -1, 1)) * 0.2


def _warp(x: np.ndarray, u: np.ndarray, v: np.ndarray) -> np.ndarray:
    yy, xx = np.indices(x.shape)
    xx = np.clip(xx + u, 0, x.shape[1] - 1.001)
    yy = np.clip(yy + v, 0, x.shape[0] - 1.001)
    xi = xx.astype(int)
    yi = yy.astype(int)
    xf = xx - xi
    yf = yy - yi
    return (x[yi, xi] * (1.0 - xf) + x[yi, xi + 1] * xf) * (1.0 - yf) + (
        x[yi + 1, xi] * (1.0 - xf) + x[yi + 1, xi + 1] * xf
    ) * yf


def optical_flow(aa: np.ndarray, bb: np.ndarray, fast: bool = False) -> np.ndarray:
    """Coarse-to-fine Horn-Schunck optical flow matching pack_death.py / pack_cores.py."""
    levels = (16, 32) if fast else (24, 48, 96, 128)
    iters = 10 if fast else 24
    u = v = None
    for n in levels:
        x = np.array(Image.fromarray(aa).resize((n, n), Image.Resampling.BILINEAR), dtype=np.float32) / 255.0
        y = np.array(Image.fromarray(bb).resize((n, n), Image.Resampling.BILINEAR), dtype=np.float32) / 255.0
        if u is None:
            u = np.zeros_like(x)
            v = np.zeros_like(x)
        else:
            prev_h, prev_w = u.shape
            u = np.array(Image.fromarray(u).resize((n, n), Image.Resampling.BILINEAR)) * (n / prev_w)
            v = np.array(Image.fromarray(v).resize((n, n), Image.Resampling.BILINEAR)) * (n / prev_h)
        for _ in range(2 if fast else 3):
            yw = _warp(y, u, v)
            gy, gx = np.gradient((x + yw) * 0.5)
            dt = yw - x
            du = np.zeros_like(x)
            dv = np.zeros_like(x)
            for __ in range(iters):
                ub = _blur(du)
                vb = _blur(dv)
                q = (gx * ub + gy * vb + dt) / (0.008 + gx * gx + gy * gy)
                du = ub - gx * q
                dv = vb - gy * q
            u += du
            v += dv
    return np.stack([u / levels[-1], v / levels[-1]], axis=-1)


def _write_lossless_import(target: pathlib.Path, resource: str):
    cache = f"res://.godot/imported/{target.name}-{hashlib.md5(resource.encode()).hexdigest()}.ctex"
    target.with_suffix(".png.import").write_text(
        '[remap]\nimporter="texture"\ntype="CompressedTexture2D"\npath="'
        + cache
        + '"\n\n[deps]\nsource_file="'
        + resource
        + '"\ndest_files=["'
        + cache
        + '"]\n\n[params]\ncompress/mode=0\ncompress/normal_map=0\nmipmaps/generate=false\n'
        + 'process/fix_alpha_border=false\nprocess/premult_alpha=false\nprocess/hdr_as_srgb=false\ndetect_3d/compress_to=0\n',
        encoding="utf-8",
        newline="\n",
    )


def _composite_over_space(rgba: np.ndarray, bg=BG_DARK) -> Image.Image:
    raw = rgba.astype(np.float32) / 255.0
    a = raw[:, :, 3:4]
    bg_arr = np.array(bg, dtype=np.float32) / 255.0
    out = raw[:, :, :3] * a + bg_arr[None, None, :] * (1.0 - a)
    return Image.fromarray(np.uint8(np.clip(out * 255.0, 0, 255)), mode="RGB")


# Issue 4580: cap aux atlases (flow / thickness / normal / roughness) at 2048 px per side to match
# godot/fx/atlases/death_vfx/ VRAM budget. Color atlas keeps its full resolution (e.g. 4096 for
# damage_vent 1024 px per cell).
AUX_MAX_PX = 2048


def _per_band_lanczos_resize(img: Image.Image, size: int) -> Image.Image:
    """Resize each RGBA band independently with Lanczos so data maps (flow vectors, thickness,
    normals) never get alpha-weighted (see pillow-resize-corrupts-data-maps). Each band is a
    single-channel ``L`` image, so Pillow does a pure spatial resample on it with no cross-channel
    blending. The 4 resized bands recombine into the original RGBA mode.
    """
    if img.width == size and img.height == size:
        return img
    bands = img.split()
    resized = tuple(b.resize((size, size), Image.Resampling.LANCZOS) for b in bands)
    return Image.merge(img.mode, resized)


def _godot_import_prefix(asset_key: str) -> str:
    """Res path for the aux .png.import sidecars.

    Issue 4580: damage_vent routes to godot/fx/atlases/death_vfx/, matching main's VRAM layout
    and the fx_damage_plume.gd ATLAS path. Every Stage-1 death core stays at death_pick_a/.
    """
    return "res://fx/atlases/death_vfx" if asset_key == "damage_vent" else "res://fx/atlases/death_pick_a"


def _build_contact_strip_16f(
    asset_key: str,
    frames_rgba: list[np.ndarray],
    rec: dict,
    qreport: dict,
    out_path: pathlib.Path,
    *,
    source_commit: str,
    rev_short: str,
):
    """Build a crisp 2x8 all-16-frame contact strip strictly <= 720 px tall for Ryan's visual sign-off."""
    spec = ASSETS[asset_key]
    cell = 224
    pad = 8
    cols, rows = 8, 2
    header_h = 68
    label_h = 20
    width = pad + cols * (cell + pad)
    height = header_h + rows * (cell + label_h + pad) + pad
    if height > MAX_CONTACT_STRIP_HEIGHT:
        raise AssertionError(f"Contact strip height {height}px exceeds {MAX_CONTACT_STRIP_HEIGHT}px cap")

    sheet = Image.new("RGB", (width, height), BG_DARK)
    draw = ImageDraw.Draw(sheet)
    f_title = _load_font(22)
    f_sub = _load_font(14)
    f_cell = _load_font(12)

    title = f"{spec['code_name']}  |  {spec['faction_name']}  |  RAW STAGE 1  |  rev {rev_short}"
    res_note = (
        f"Mantaflow res={rec.get('resolution')} noise={rec.get('noise_scale')}x"
        if spec["requires_mantaflow"]
        else "Cycles 3D Raytraced"
    )
    hero_idx = qreport.get("hero_frame", qreport["peak_frame"])
    sub = (
        f"{asset_key} | tile={qreport['tile']}px (4x4={qreport['atlas_size']}px) | {res_note} | "
        f"backend={rec.get('backend')} | hero f{hero_idx:02d} | peak f{qreport['peak_frame']:02d} "
        f"bbox={qreport['peak_bbox_fill'] * 100:.1f}% area={qreport['peak_area_fill'] * 100:.1f}% "
        f"borderA={qreport['border_max_alpha']}"
    )
    draw.text((14, 10), title, fill=TEXT_TITLE, font=f_title)
    draw.text((14, 40), sub, fill=TEXT_SUB, font=f_sub)
    draw.line((10, header_h - 4, width - 10, header_h - 4), fill=BORDER_COL)

    for i, arr in enumerate(frames_rgba):
        c = i % cols
        r = i // cols
        x = pad + c * (cell + pad)
        y = header_h + r * (cell + label_h + pad)
        tile_rgb = _composite_over_space(arr).resize((cell, cell), Image.Resampling.LANCZOS)
        sheet.paste(tile_rgb, (x, y))
        is_hero = i == hero_idx
        outline = TEXT_ACCENT if is_hero else BORDER_COL
        draw.rectangle((x, y, x + cell - 1, y + cell - 1), outline=outline, width=2 if is_hero else 1)
        fm = qreport["frames"][i]
        tag = f"f{i:02d}{'*' if is_hero else ''}  b:{fm['bbox_fill']*100:.0f}% a:{fm['area_fill']*100:.0f}%"
        draw.text((x + 4, y + cell + 3), tag, fill=TEXT_ACCENT if is_hero else TEXT_SUB, font=f_cell)

    out_path.parent.mkdir(parents=True, exist_ok=True)
    sheet.save(out_path)
    return dict(
        path=str(out_path),
        width=sheet.width,
        height=sheet.height,
        title=title,
        source_commit=source_commit,
        rev_short=rev_short,
    )


def _build_native_1to1_crops(
    asset_key: str,
    frames_rgba: list[np.ndarray],
    rec: dict,
    qreport: dict,
    sheet_path: pathlib.Path,
    crops_dir: pathlib.Path,
    *,
    source_commit: str,
    rev_short: str,
):
    """Save 1:1 native tile PNG crops (3 distinct key frames) plus a 3-up side-by-side 1:1 strip <= 720 px."""
    spec = ASSETS[asset_key]
    tile = frames_rgba[0].shape[0]
    hero_idx = qreport.get("hero_frame", qreport["peak_frame"])
    picks = _select_crop_frames(spec, hero_idx, len(frames_rgba))

    crops_dir.mkdir(parents=True, exist_ok=True)
    crop_files = {}
    panels = []
    for role, fi in picks:
        comp = _composite_over_space(frames_rgba[fi])
        cpath = crops_dir / f"{asset_key}_{role}_f{fi:02d}_{tile}px.png"
        # Burn stage + revision footer beneath the unscaled 1:1 native tile (zero tile pixels rescaled or altered).
        footer_h = 28
        stamped = Image.new("RGB", (comp.width, comp.height + footer_h), BG_DARK)
        stamped.paste(comp, (0, 0))
        sd = ImageDraw.Draw(stamped)
        sd.line((0, comp.height, comp.width - 1, comp.height), fill=BORDER_COL)
        if comp.width >= 380:
            crop_lbl = f"RAW STAGE 1 | rev {rev_short} | {spec['code_name']} {role.upper()} f{fi:02d} (1:1 {tile}px)"
            sd.text((6, comp.height + 6), crop_lbl, fill=TEXT_SUB, font=_load_font(12))
        else:
            crop_lbl = f"RAW STAGE 1 | rev {rev_short} | {role.upper()} f{fi:02d}"
            f_sm = _load_font(9)
            sd.text((2, comp.height + 2), f"r:{rev_short[:7]} S1", fill=TEXT_SUB, font=f_sm)
            sd.text((2, comp.height + 14), f"{role[:4].upper()} f{fi:02d}", fill=TEXT_ACCENT, font=f_sm)
        stamped.save(cpath)
        crop_files[role] = dict(
            frame=fi,
            file=cpath.name,
            width=stamped.width,
            height=stamped.height,
            tile_width=comp.width,
            tile_height=comp.height,
            label=crop_lbl,
            source_commit=source_commit,
            rev_short=rev_short,
        )
        panels.append((role.upper(), fi, comp))

    # 3-up side-by-side true 1:1 native pixel sheet (at 512px tile: height = 608 px <= 720 px!).
    pad = 12
    header_h = 62
    label_h = 22
    panel_w = min(tile, 512)
    width = max(pad + 3 * (panel_w + pad), 1120)
    height = header_h + panel_w + label_h + pad
    if height > MAX_CONTACT_STRIP_HEIGHT:
        raise AssertionError(f"1:1 crop sheet height {height}px exceeds {MAX_CONTACT_STRIP_HEIGHT}px cap")

    board = Image.new("RGB", (width, height), BG_DARK)
    draw = ImageDraw.Draw(board)
    f_title = _load_font(20)
    f_sub = _load_font(13)
    title = f"{spec['code_name']}  |  1:1 NATIVE {tile}px CROPS  |  RAW STAGE 1  |  rev {rev_short}"
    draw.text((14, 8), title, fill=TEXT_TITLE, font=f_title)
    draw.text(
        (14, 36),
        f"{spec['faction_name']} | backend={rec.get('backend')} | samples={rec.get('samples')} | raw unscaled {tile}x{tile} tiles",
        fill=TEXT_SUB,
        font=f_sub,
    )
    draw.line((10, header_h - 4, width - 10, header_h - 4), fill=BORDER_COL)

    for idx, (role_lbl, fi, comp) in enumerate(panels):
        x = pad + idx * (panel_w + pad)
        y = header_h
        img_show = comp if comp.width == panel_w else comp.resize((panel_w, panel_w), Image.Resampling.LANCZOS)
        board.paste(img_show, (x, y))
        is_peak = role_lbl == "PEAK"
        draw.rectangle((x, y, x + panel_w - 1, y + panel_w - 1), outline=TEXT_ACCENT if is_peak else BORDER_COL, width=2 if is_peak else 1)
        fm = qreport["frames"][fi]
        draw.text(
            (x + 4, y + panel_w + 4),
            f"{role_lbl} f{fi:02d} | bbox={fm['bbox_fill']*100:.1f}% area={fm['area_fill']*100:.1f}% maxA={fm['max_alpha']}",
            fill=TEXT_ACCENT if is_peak else TEXT_SUB,
            font=f_sub,
        )

    sheet_path.parent.mkdir(parents=True, exist_ok=True)
    board.save(sheet_path)
    return dict(
        sheet=dict(
            path=str(sheet_path),
            width=board.width,
            height=board.height,
            title=title,
            source_commit=source_commit,
            rev_short=rev_short,
        ),
        crops=crop_files,
    )


def _build_master_overview(
    asset_peaks: list[tuple[str, np.ndarray, dict]],
    out_path: pathlib.Path,
    *,
    is_partial: bool = False,
    source_commit: str,
    rev_short: str,
):
    """Side-by-side overview of baked faction peak frames in one board <= 720 px tall."""
    if not asset_peaks:
        return None
    n = len(asset_peaks)
    cell = 236
    pad = 10
    header_h = 64
    label_h = 38
    width = max(pad + n * (cell + pad), 1220)
    height = header_h + cell + label_h + pad
    if height > MAX_CONTACT_STRIP_HEIGHT:
        raise AssertionError(f"Master overview height {height}px exceeds {MAX_CONTACT_STRIP_HEIGHT}px cap")

    board = Image.new("RGB", (width, height), BG_DARK)
    draw = ImageDraw.Draw(board)
    f_title = _load_font(20)
    f_hdr_sub = _load_font(13)
    f_lbl = _load_font(13)
    f_sub = _load_font(11)
    partial_run = is_partial or (n != len(ASSET_ORDER))
    heading = (
        f"VOIDSWORN ISSUE 3562  |  RAW STAGE 1 (PICK A)  |  PARTIAL SUBSET ({n}/{len(ASSET_ORDER)} ASSETS)  |  rev {rev_short}"
        if partial_run
        else f"VOIDSWORN ISSUE 3562  |  RAW STAGE 1 (PICK A)  |  ALL 6 FACTION DEATH PEAK FRAMES (7/7 ASSETS)  |  rev {rev_short}"
    )
    hdr_sub = f"source_commit={source_commit} | stage=raw_stage1 | sign-off review only (not wired to godot/fx/)"
    draw.text((14, 10), heading, fill=TEXT_TITLE, font=f_title)
    draw.text((14, 38), hdr_sub, fill=TEXT_SUB, font=f_hdr_sub)
    draw.line((10, header_h - 4, width - 10, header_h - 4), fill=BORDER_COL)

    for idx, (asset_key, peak_rgba, qreport) in enumerate(asset_peaks):
        spec = ASSETS[asset_key]
        x = pad + idx * (cell + pad)
        y = header_h
        im = _composite_over_space(peak_rgba).resize((cell, cell), Image.Resampling.LANCZOS)
        board.paste(im, (x, y))
        draw.rectangle((x, y, x + cell - 1, y + cell - 1), outline=BORDER_COL, width=1)
        hero_idx = qreport.get("hero_frame", qreport["peak_frame"])
        hero_fm = qreport["frames"][hero_idx]
        draw.text((x + 4, y + cell + 4), spec["code_name"], fill=TEXT_ACCENT, font=f_lbl)
        draw.text(
            (x + 4, y + cell + 21),
            f"{spec['faction_name']} | f{hero_idx:02d} b:{hero_fm['bbox_fill']*100:.0f}%",
            fill=TEXT_SUB,
            font=f_sub,
        )

    out_path.parent.mkdir(parents=True, exist_ok=True)
    board.save(out_path)
    return dict(
        path=str(out_path),
        width=board.width,
        height=board.height,
        scope="partial" if partial_run else "full",
        heading=heading,
        source_commit=source_commit,
        rev_short=rev_short,
    )


def pack_all(
    src_dir: pathlib.Path,
    dst_dir: pathlib.Path,
    *,
    assets_arg: str = "",
    allow_cpu_selftest: bool = False,
    commit: str = "",
) -> dict:
    src_dir = src_dir.resolve()
    dst_dir = dst_dir.resolve()
    source_commit, rev_short = _resolve_commit(commit, allow_cpu_selftest=allow_cpu_selftest)

    is_partial = bool(assets_arg and assets_arg.strip())
    selected = resolve_assets(assets_arg) if is_partial else list(ASSET_ORDER)
    if not selected:
        raise ValueError("No baked assets selected")

    bake_meta = json.loads((src_dir / "bake.json").read_text(encoding="utf-8"))
    prov_errors = validate_manifest_provenance(bake_meta, allow_cpu_selftest=allow_cpu_selftest, selected=selected)
    if prov_errors:
        raise ValueError("Anti-stub provenance gate FAILED:\n  - " + "\n  - ".join(prov_errors))

    # Check the whole selection before an earlier asset can write any output.
    extra_by_asset = {}
    for asset_key in selected:
        if not bake_meta["records"].get(asset_key):
            raise ValueError(f"{asset_key}: missing record in bake.json")
        extras = [ch for ch in ASSETS[asset_key]["channels"] if ch in ("normal", "roughness")]
        extra_by_asset[asset_key] = extras
        for ch in ("lit", *extras):
            for i in range(FRAMES):
                frame = src_dir / asset_key / f"{ch}_{i:02d}.png"
                if not frame.is_file():
                    raise ValueError(f"{asset_key}: missing rendered frame {frame.name}")

    dst_dir.mkdir(parents=True, exist_ok=True)
    atlases_root = dst_dir / "atlases"
    sheets_dir = dst_dir / "sheets"
    crops_dir = dst_dir / "crops"

    quality_reports = {}
    packed_assets = {}
    asset_peaks = []
    all_errors = []

    for asset_key in selected:
        spec = ASSETS[asset_key]
        rec = bake_meta["records"][asset_key]
        folder = src_dir / asset_key
        frames_rgba = []
        for i in range(FRAMES):
            fpath = folder / f"lit_{i:02d}.png"
            with Image.open(fpath) as im:
                frames_rgba.append(np.array(im.convert("RGBA"), dtype=np.uint8))

        qreport = evaluate_asset_frames(asset_key, frames_rgba, allow_cpu_selftest=allow_cpu_selftest)
        quality_reports[asset_key] = qreport
        if not qreport["pass"]:
            all_errors.extend(qreport["errors"])
            continue

        tile = frames_rgba[0].shape[0]
        atlas_px = tile * GRID
        alphas = [arr[:, :, 3] for arr in frames_rgba]

        # Bidirectional optical flow (RG forward, BA backward), zeroed cleanly at endpoints.
        fast_flow = allow_cpu_selftest or tile <= 128
        fw_list = [
            optical_flow(alphas[i], alphas[i + 1], fast=fast_flow) if i < FRAMES - 1 else np.zeros((tile, tile, 2), np.float32)
            for i in range(FRAMES)
        ]
        bw_list = [
            optical_flow(alphas[i], alphas[i - 1], fast=fast_flow) if i > 0 else np.zeros((tile, tile, 2), np.float32)
            for i in range(FRAMES)
        ]

        color_atlas = Image.new("RGBA", (atlas_px, atlas_px))
        flow_atlas = Image.new("RGBA", (atlas_px, atlas_px))
        thick_atlas = Image.new("RGBA", (atlas_px, atlas_px))
        extra_channels = extra_by_asset[asset_key]
        extra_atlases = {ch: Image.new("RGBA", (atlas_px, atlas_px)) for ch in extra_channels}

        for i, arr in enumerate(frames_rgba):
            xy = ((i % GRID) * tile, (i // GRID) * tile)
            raw = arr.astype(np.float32) / 255.0
            alpha = raw[:, :, 3]
            lum = raw[:, :, 0] * 0.2126 + raw[:, :, 1] * 0.7152 + raw[:, :, 2] * 0.0722

            color_atlas.paste(Image.fromarray(arr, mode="RGBA"), xy)

            fw = np.array(Image.fromarray(fw_list[i][:, :, 0]).resize((tile, tile), Image.Resampling.BILINEAR))
            fy = np.array(Image.fromarray(fw_list[i][:, :, 1]).resize((tile, tile), Image.Resampling.BILINEAR))
            bw = np.array(Image.fromarray(bw_list[i][:, :, 0]).resize((tile, tile), Image.Resampling.BILINEAR))
            by = np.array(Image.fromarray(bw_list[i][:, :, 1]).resize((tile, tile), Image.Resampling.BILINEAR))
            mo_u8 = np.uint8(np.clip(np.stack([fw, fy, bw, by], axis=-1) / 0.25 + 0.5, 0.0, 1.0) * 255.0)
            if i == 0:
                mo_u8[:, :, 2:] = 127
            if i == FRAMES - 1:
                mo_u8[:, :, :2] = 127
            flow_atlas.paste(Image.fromarray(mo_u8, mode="RGBA"), xy)

            tau = -np.log(np.maximum(1.0 - alpha, 0.005)) / 5.3
            heat = np.clip(np.maximum(lum, alpha * 0.65) * (0.25 + 0.75 * alpha), 0.0, 1.0)
            thick_u8 = np.uint8(np.clip(np.stack([tau, lum, heat, alpha], axis=-1), 0.0, 1.0) * 255.0)
            thick_atlas.paste(Image.fromarray(thick_u8, mode="RGBA"), xy)

            for ch in extra_channels:
                ch_path = folder / f"{ch}_{i:02d}.png"
                with Image.open(ch_path) as cim:
                    carr = np.array(cim.convert("RGBA"), dtype=np.uint8)
                absent = carr[:, :, 3] < 12
                fill = (128, 128, 255) if ch == "normal" else (153, 153, 153)
                carr[absent, :3] = fill
                carr[:, :, 3] = 255
                extra_atlases[ch].paste(Image.fromarray(carr, mode="RGBA"), xy)

        asset_out = atlases_root / asset_key
        asset_out.mkdir(parents=True, exist_ok=True)
        file_records = {}
        channel_images = [("color", color_atlas), ("flow", flow_atlas), ("thickness", thick_atlas)] + list(extra_atlases.items())
        import_prefix = _godot_import_prefix(asset_key)
        for ch_name, img in channel_images:
            target = asset_out / f"{asset_key}_{ch_name}.png"
            # Issue 4580: downsample aux maps per-band when atlas_px > AUX_MAX_PX. Keeps the
            # color atlas at full 4096 (damage_vent 1024 px/cell) while flow/thickness/normal/
            # roughness drop to 2048 (512 px/cell), matching the death_vfx VRAM budget.
            save_img = img
            if ch_name != "color" and img.width > AUX_MAX_PX:
                save_img = _per_band_lanczos_resize(img, AUX_MAX_PX)
            save_img.save(target)
            if ch_name != "color":
                _write_lossless_import(target, f"{import_prefix}/{asset_key}/{target.name}")
            file_records[ch_name] = dict(
                file=target.relative_to(dst_dir).as_posix(),
                width=save_img.width,
                height=save_img.height,
                bytes=target.stat().st_size,
                sha256=_sha256(target),
            )

        strip_info = _build_contact_strip_16f(
            asset_key,
            frames_rgba,
            rec,
            qreport,
            sheets_dir / f"{asset_key}_strip_16f.png",
            source_commit=source_commit,
            rev_short=rev_short,
        )
        crop_info = _build_native_1to1_crops(
            asset_key,
            frames_rgba,
            rec,
            qreport,
            sheets_dir / f"{asset_key}_crops_1to1_{tile}.png",
            crops_dir,
            source_commit=source_commit,
            rev_short=rev_short,
        )
        hero_idx = qreport.get("hero_frame", qreport["peak_frame"])
        asset_peaks.append((asset_key, frames_rgba[hero_idx], qreport))

        aux_atlas_size = min(atlas_px, AUX_MAX_PX)
        packed_assets[asset_key] = dict(
            faction_id=spec["faction_id"],
            faction_name=spec["faction_name"],
            code_name=spec["code_name"],
            frames=FRAMES,
            grid=GRID,
            tile=tile,
            atlas_size=atlas_px,
            aux_atlas_size=aux_atlas_size,
            flow_range_uv=0.125,
            channels=list(spec["channels"]),
            nonempty_frames=qreport["nonempty_frames"],
            peak_frame=qreport["peak_frame"],
            hero_frame=hero_idx,
            hero_score=qreport.get("hero_score", 0.0),
            peak_bbox_fill=qreport["peak_bbox_fill"],
            peak_area_fill=qreport["peak_area_fill"],
            border_max_alpha=qreport["border_max_alpha"],
            files=file_records,
            contact_strip=strip_info,
            native_crops=crop_info,
        )

    if all_errors:
        (dst_dir / "quality_report.json").write_text(
            json.dumps(
                dict(
                    passed=False,
                    source_commit=source_commit,
                    rev_short=rev_short,
                    stage_tag="raw_stage1",
                    errors=all_errors,
                    assets=quality_reports,
                ),
                indent=2,
            )
            + "\n",
            encoding="utf-8",
            newline="\n",
        )
        raise ValueError("Pick A anti-stub quality gate FAILED:\n  - " + "\n  - ".join(all_errors))

    scope_label = "partial" if (is_partial or set(selected) != set(ASSET_ORDER)) else "full"
    overview_name = "partial_subset_overview.png" if scope_label == "partial" else "all_6_factions_overview.png"
    overview_info = _build_master_overview(
        asset_peaks,
        sheets_dir / overview_name,
        is_partial=(scope_label == "partial"),
        source_commit=source_commit,
        rev_short=rev_short,
    )

    quality_summary = dict(
        passed=True,
        source_commit=source_commit,
        rev_short=rev_short,
        stage_tag="raw_stage1",
        gate_scope="peak_anti_stub_pass",
        scope=scope_label,
        selected_assets=selected,
        expected_full_assets=list(ASSET_ORDER),
        station_policy=STATION_DEATH_POLICY,
        errors=[],
        assets=quality_reports,
    )
    (dst_dir / "quality_report.json").write_text(
        json.dumps(quality_summary, indent=2) + "\n", encoding="utf-8", newline="\n"
    )

    # Issue 4580 Neon R1: filter the embedded `source` bake_meta to only the SELECTED asset
    # records, so a stale record for an asset not re-baked in this pack call cannot leak old
    # Dec 24 metadata (noise_scale=2 Meridian Mantaflow, etc.) into the published manifest.
    source_scoped = dict(bake_meta)
    source_scoped["records"] = {k: v for k, v in (bake_meta.get("records") or {}).items() if k in selected}
    manifest = dict(
        issue=3562,
        stage="stage1_pick_a",
        stage_tag="raw_stage1",
        source_commit=source_commit,
        rev_short=rev_short,
        scope=scope_label,
        selected_assets=selected,
        expected_full_assets=list(ASSET_ORDER),
        station_policy=STATION_DEATH_POLICY,
        gate_scope="peak_anti_stub_pass",
        mode=bake_meta["mode"],
        status=bake_meta["status"],
        grid=GRID,
        frames=FRAMES,
        frame_order="left to right, top to bottom",
        assets=packed_assets,
        overview_sheet=overview_info,
        source=source_scoped,
    )
    (dst_dir / "bake_manifest.json").write_text(
        json.dumps(manifest, indent=2) + "\n", encoding="utf-8", newline="\n"
    )
    print(f"PACK_AND_VERIFY_PASS assets={len(packed_assets)} mode={manifest['mode']} rev={rev_short} out={dst_dir}", flush=True)
    return manifest


def main():
    p = argparse.ArgumentParser()
    p.add_argument("src", type=pathlib.Path)
    p.add_argument("dst", type=pathlib.Path)
    p.add_argument("--commit", default="")
    p.add_argument("--assets", default="")
    p.add_argument("--allow-cpu-selftest", action="store_true")
    args = p.parse_args()
    pack_all(
        args.src,
        args.dst,
        assets_arg=args.assets,
        allow_cpu_selftest=args.allow_cpu_selftest,
        commit=args.commit,
    )


if __name__ == "__main__":
    main()
