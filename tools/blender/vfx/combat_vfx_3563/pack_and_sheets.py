"""Pack Issue 3563 Stage 1 combat VFX frames into 4x4 atlases, enforce quality gate, and render Ryan review sheets.

Usage:
  python tools/blender/vfx/combat_vfx_3563/pack_and_sheets.py BAKE_DIR OUT_DIR \\
      [--assets a,b] [--atlas-size 2048] [--allow-cpu-selftest]

Strict full-vs-subset scope contract:
  - Unfiltered pack_all(assets_arg="") explicitly requires ALL 7 assets in ASSET_ORDER
    (fails with "missing record in bake.json" if any asset is absent).
  - Filtered subset runs (--assets ...) set "scope": "partial" in bake_manifest.json and
    quality_report.json and emit sheets/partial_subset_overview.png labelled
    "PARTIAL SUBSET (N/7 ASSETS)".
  - Full 7/7 runs set "scope": "full" and emit sheets/all_7_combat_vfx_overview.png.
  - Every asset gets a <= 720 px tall 16-frame raw contact strip AND 1:1 native tile crops
    for 3 key frames (early, peak, late), plus packed 4x4 color, flow, thickness (and normal
    where useful) PNG atlases inside the immutable Stage 1 run pack folder.
"""

import argparse
import hashlib
import json
from pathlib import Path
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFont

PACKAGE_PARENT = Path(__file__).resolve().parent.parent
if str(PACKAGE_PARENT) not in sys.path:
    sys.path.insert(0, str(PACKAGE_PARENT))

from combat_vfx_3563 import quality_gate as QG
from combat_vfx_3563.specs import ASSET_ORDER, ASSET_SPECS, FRAMES, GRID, parse_asset_filter

MATTE_BG = (10, 14, 24)
CARD_BG = (16, 22, 36)
GRID_BORDER = (44, 58, 86)
TEXT_PRIMARY = (238, 242, 248)
TEXT_MUTED = (168, 186, 212)
TEXT_ACCENT = (120, 224, 255)
TEXT_WARN = (255, 200, 96)
MAX_SHEET_HEIGHT = 720


def _sha256(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def _load_font(size):
    try:
        return ImageFont.load_default(size=size)
    except TypeError:
        return ImageFont.load_default()


def _blur_grid(x):
    return (x + np.roll(x, 1, 0) + np.roll(x, -1, 0) + np.roll(x, 1, 1) + np.roll(x, -1, 1)) / 5.0


def _warp_grid(x, u, v):
    yy, xx = np.indices(x.shape)
    xx = np.clip(xx + u, 0.0, x.shape[1] - 1.001)
    yy = np.clip(yy + v, 0.0, x.shape[0] - 1.001)
    xi = xx.astype(int)
    yi = yy.astype(int)
    xf = xx - xi
    yf = yy - yi
    return (
        (x[yi, xi] * (1.0 - xf) + x[yi, xi + 1] * xf) * (1.0 - yf)
        + (x[yi + 1, xi] * (1.0 - xf) + x[yi + 1, xi + 1] * xf) * yf
    )


def compute_optical_flow(aa_u8, bb_u8, tile):
    """Coarse-to-fine Horn-Schunck flow matching pack_death.py conventions (+/- 0.125 UV/frame)."""
    if tile <= 64:
        levels = [24]
        warps = 2
        iters = 8
    else:
        levels = [n for n in (24, 48, 96, 192) if n <= tile] or [24]
        warps = 3
        iters = 24 if tile >= 256 else 14
    u = v = None
    for n in levels:
        x = np.array(Image.fromarray(aa_u8).resize((n, n), Image.Resampling.BILINEAR), dtype=np.float32) / 255.0
        y = np.array(Image.fromarray(bb_u8).resize((n, n), Image.Resampling.BILINEAR), dtype=np.float32) / 255.0
        if u is None:
            u = np.zeros_like(x)
            v = np.zeros_like(x)
        else:
            u = np.array(Image.fromarray(u).resize((n, n), Image.Resampling.BILINEAR), dtype=np.float32) * 2.0
            v = np.array(Image.fromarray(v).resize((n, n), Image.Resampling.BILINEAR), dtype=np.float32) * 2.0
        for _ in range(warps):
            yw = _warp_grid(y, u, v)
            gy, gx = np.gradient((x + yw) * 0.5)
            dt = yw - x
            du = np.zeros_like(x)
            dv = np.zeros_like(x)
            for __ in range(iters):
                ub = _blur_grid(du)
                vb = _blur_grid(dv)
                q = (gx * ub + gy * vb + dt) / (0.008 + gx * gx + gy * gy)
                du = ub - gx * q
                dv = vb - gy * q
            u += du
            v += dv
    n_final = float(levels[-1])
    return np.stack([u / n_final, v / n_final], axis=-1)


def compute_normal_cell(rgba_u8):
    """Derive a clean tangent-space normal tile from frame alpha and luminance relief."""
    raw = rgba_u8.astype(np.float32) / 255.0
    alpha = raw[:, :, 3]
    luma = raw[:, :, :3].mean(axis=2)
    height = alpha * 0.65 + luma * alpha * 0.35
    gy, gx = np.gradient(height)
    scale = 3.2
    nx = -gx * scale
    ny = gy * scale  # Image rows run down, card Y points up.
    nz = np.ones_like(height)
    inv_len = 1.0 / np.sqrt(nx * nx + ny * ny + nz * nz + 1e-8)
    nx *= inv_len
    ny *= inv_len
    nz *= inv_len
    out = np.stack([
        np.clip(nx * 0.5 + 0.5, 0.0, 1.0),
        np.clip(ny * 0.5 + 0.5, 0.0, 1.0),
        np.clip(nz * 0.5 + 0.5, 0.0, 1.0),
        alpha,
    ], axis=-1)
    return np.uint8(np.clip(out * 255.0, 0.0, 255.0))


def load_sequence_frames(asset_dir, prefix="lit"):
    """Load <prefix>_00.png .. <prefix>_15.png as list of HxWx4 uint8 numpy arrays."""
    frames = []
    for i in range(FRAMES):
        p = Path(asset_dir) / f"{prefix}_{i:02d}.png"
        if not p.is_file():
            raise FileNotFoundError(f"Missing rendered frame: {p}")
        with Image.open(p) as im:
            frames.append(np.array(im.convert("RGBA"), dtype=np.uint8))
    return frames


def load_optional_sequence_frames(asset_dir, prefix):
    """Load optional auxiliary sequence <prefix>_00.png .. <prefix>_15.png if all 16 exist."""
    paths = [Path(asset_dir) / f"{prefix}_{i:02d}.png" for i in range(FRAMES)]
    if not all(p.is_file() for p in paths):
        return None
    frames = []
    for p in paths:
        with Image.open(p) as im:
            frames.append(np.array(im.convert("RGBA"), dtype=np.uint8))
    return frames


def load_aux_normal_frames(asset_dir, asset_id, required=False, expected_size=None):
    """Load authored Cycles normal_00.png .. normal_15.png frames; fail closed on missing or partial sequences."""
    asset_dir = Path(asset_dir)
    paths = [asset_dir / f"normal_{i:02d}.png" for i in range(FRAMES)]
    present = [p for p in paths if p.is_file()]
    missing = [p.name for p in paths if not p.is_file()]

    if not present:
        if required:
            raise FileNotFoundError(
                f"{asset_id} requires authored Cycles normal frames (0/{FRAMES} found in {asset_dir}); "
                f"missing: {missing}"
            )
        return None

    if missing:
        raise FileNotFoundError(
            f"{asset_id} has incomplete authored normal sequence ({len(present)}/{FRAMES} found in {asset_dir}); "
            f"missing: {missing}"
        )

    frames = []
    for p in paths:
        with Image.open(p) as im:
            if expected_size is not None and im.size != tuple(expected_size):
                raise ValueError(
                    f"{asset_id} authored normal frame {p.name} has size {im.size}, expected {tuple(expected_size)}"
                )
            frames.append(np.array(im.convert("RGBA"), dtype=np.uint8))
    return frames


def composite_on_matte(rgba_u8, target_size=None):
    """Composite one straight-RGBA uint8 frame onto MATTE_BG for visual inspection sheets."""
    im = Image.fromarray(rgba_u8, mode="RGBA")
    if target_size is not None and im.size != (target_size, target_size):
        im = im.resize((target_size, target_size), Image.Resampling.LANCZOS)
    bg = Image.new("RGBA", im.size, (*MATTE_BG, 255))
    bg.alpha_composite(im)
    return bg.convert("RGB")


def pack_asset_atlases(
    asset_id,
    frames_rgba,
    out_asset_dir,
    atlas_size=0,
    extra_channels=(),
    aux_normal_frames=None,
    requires_authored_normal=False,
):
    """Pack 4x4 color, flow, thickness (and optional normal) atlases into out_asset_dir."""
    out_asset_dir = Path(out_asset_dir)
    out_asset_dir.mkdir(parents=True, exist_ok=True)
    tile = int(frames_rgba[0].shape[0])
    target_atlas = int(atlas_size) if int(atlas_size) > 0 else tile * GRID
    cell = target_atlas // GRID

    use_normal = "normal" in extra_channels
    if requires_authored_normal:
        if not use_normal:
            raise ValueError(f"{asset_id} sets requires_authored_normal=True without 'normal' in extra_channels")
        if aux_normal_frames is None or len(aux_normal_frames) != FRAMES:
            got = 0 if aux_normal_frames is None else len(aux_normal_frames)
            raise RuntimeError(
                f"{asset_id} requires {FRAMES} authored Cycles normal frames (got {got}); "
                "refusing silent fallback to lit-derived normals"
            )
    if aux_normal_frames is not None and len(aux_normal_frames) != FRAMES:
        raise ValueError(
            f"{asset_id} aux_normal_frames must have {FRAMES} frames (got {len(aux_normal_frames)})"
        )

    # Detail-weighted signal for Horn-Schunck optical flow
    signals = []
    for arr in frames_rgba:
        a = arr[:, :, 3].astype(np.float32)
        luma = arr[:, :, :3].mean(axis=2) / 255.0
        signals.append(np.uint8(np.clip(a * (0.68 + 0.32 * luma), 0.0, 255.0)))

    forwards = [compute_optical_flow(signals[i], signals[min(i + 1, FRAMES - 1)], tile) for i in range(FRAMES)]
    backwards = [compute_optical_flow(signals[i], signals[max(i - 1, 0)], tile) for i in range(FRAMES)]

    color_atlas = Image.new("RGBA", (cell * GRID, cell * GRID), (0, 0, 0, 0))
    flow_atlas = Image.new("RGBA", (cell * GRID, cell * GRID), (127, 127, 127, 127))
    thick_atlas = Image.new("RGBA", (cell * GRID, cell * GRID), (0, 0, 0, 0))
    normal_atlas = Image.new("RGBA", (cell * GRID, cell * GRID), (128, 128, 255, 0)) if use_normal else None

    for i, arr in enumerate(frames_rgba):
        raw = arr.astype(np.float32) / 255.0
        alpha = raw[:, :, 3]
        luma = raw[:, :, :3].mean(axis=2)
        # Heat/emission proxy: bright hot core pixels stand out cleanly from darker cool smoke
        max_rgb = raw[:, :, :3].max(axis=2)
        heat = np.clip((max_rgb - 0.35) / 0.65, 0.0, 1.0) * (alpha > 0.04)

        color_cell = Image.fromarray(arr, mode="RGBA")
        flow_comps = [
            np.array(Image.fromarray(field[:, :, ch]).resize((cell, cell), Image.Resampling.BILINEAR), dtype=np.float32)
            for field in (forwards[i], backwards[i])
            for ch in (0, 1)
        ]
        flow_u8 = np.uint8(np.clip(np.stack(flow_comps, axis=-1) / 0.25 + 0.5, 0.0, 1.0) * 255.0)
        flow_cell = Image.fromarray(flow_u8, mode="RGBA")

        tau = -np.log(np.maximum(1.0 - alpha, 0.005)) / 5.3
        thick_u8 = np.uint8(np.clip(np.stack([tau, luma, heat, alpha], axis=-1), 0.0, 1.0) * 255.0)
        thick_cell = Image.fromarray(thick_u8, mode="RGBA")

        if cell != tile:
            color_cell = color_cell.resize((cell, cell), Image.Resampling.BILINEAR)
            thick_cell = Image.merge("RGBA", [c.resize((cell, cell), Image.Resampling.BILINEAR) for c in thick_cell.split()])

        xy = ((i % GRID) * cell, (i // GRID) * cell)
        color_atlas.paste(color_cell, xy)
        flow_atlas.paste(flow_cell, xy)
        thick_atlas.paste(thick_cell, xy)

        if use_normal:
            if aux_normal_frames is not None:
                n_arr = aux_normal_frames[i]
                n_cell = Image.fromarray(n_arr, mode="RGBA")
            else:
                n_cell = Image.fromarray(compute_normal_cell(arr), mode="RGBA")
            if n_cell.size != (cell, cell):
                n_cell = Image.merge("RGBA", [c.resize((cell, cell), Image.Resampling.BILINEAR) for c in n_cell.split()])
            normal_atlas.paste(n_cell, xy)

    files = {}
    outputs = [
        ("color", color_atlas),
        ("flow", flow_atlas),
        ("thickness", thick_atlas),
    ]
    if use_normal:
        outputs.append(("normal", normal_atlas))

    use_opt = tile >= 128
    for ch_name, img in outputs:
        target = out_asset_dir / f"{asset_id}_{ch_name}.png"
        img.save(target, optimize=use_opt)
        files[ch_name] = {
            "path": target.name,
            "width": int(img.width),
            "height": int(img.height),
            "bytes": int(target.stat().st_size),
            "sha256": _sha256(target),
        }
    return files


def render_contact_strip(asset_id, frames_rgba, eval_res, record, target_path):
    """Render a 16-frame 2x8 raw contact strip strictly <= 720 px tall."""
    spec = ASSET_SPECS[asset_id]
    cell_px = 176
    cols, rows = 8, 2
    pad = 12
    gap_x = 8
    gap_y = 26
    header_h = 58
    width = pad * 2 + cols * cell_px + (cols - 1) * gap_x
    height = header_h + rows * (cell_px + gap_y) + pad
    if height > MAX_SHEET_HEIGHT:
        raise RuntimeError(f"Contact strip height {height} exceeds {MAX_SHEET_HEIGHT} px limit")

    board = Image.new("RGB", (width, height), MATTE_BG)
    draw = ImageDraw.Draw(board)
    f_title = _load_font(15)
    f_sub = _load_font(12)
    f_cell = _load_font(11)

    m = eval_res["metrics"]
    hero_i = int(m.get("hero_frame", m["peak_bbox_frame"]))
    title = f"{spec['code_name']} ({asset_id}) | ISSUE 3563 STAGE 1 RAW"
    subtitle = (
        f"mode={record.get('mode', '?')}  backend={record.get('render_backend', '?')}  "
        f"solver={record.get('sim_solver', 'none')}  tile={m['tile']}px  "
        f"hero=f{hero_i:02d}  peak_bbox={m['peak_bbox_pct']:.1f}%(f{m['peak_bbox_frame']:02d})  "
        f"peak_area={m['peak_visible_area_pct']:.1f}%  border_max_a={m['max_border_alpha']}  "
        f"active={m['nonempty_frames']}/16  delta={m.get('mean_temporal_delta', 0.0):.4f}"
    )
    draw.text((pad, 10), title, fill=TEXT_PRIMARY, font=f_title)
    draw.text((pad, 32), subtitle, fill=TEXT_ACCENT, font=f_sub)

    for i in range(FRAMES):
        r, c = divmod(i, cols)
        x = pad + c * (cell_px + gap_x)
        y = header_h + r * (cell_px + gap_y)
        tile_rgb = composite_on_matte(frames_rgba[i], target_size=cell_px)
        board.paste(tile_rgb, (x, y))
        outline_col = TEXT_ACCENT if i == hero_i else GRID_BORDER
        draw.rectangle([x - 1, y - 1, x + cell_px, y + cell_px], outline=outline_col, width=1)
        fm = eval_res["per_frame"][i]
        tag_star = "*" if i == hero_i else ""
        lbl = f"f{i:02d}{tag_star} bb={fm['bbox_max_frac'] * 100:.0f}% a={fm['visible_area_pct']:.0f}%"
        draw.text((x + 2, y + cell_px + 4), lbl, fill=TEXT_ACCENT if i == hero_i else TEXT_MUTED, font=f_cell)

    target_path = Path(target_path)
    target_path.parent.mkdir(parents=True, exist_ok=True)
    board.save(target_path, optimize=m["tile"] >= 128)
    return {"path": target_path.name, "width": board.width, "height": board.height}


def render_native_crops(asset_id, frames_rgba, eval_res, record, sheet_path, crops_dir):
    """Emit 3 key frames (early, peak, late) at 1:1 native tile size (512px on GPU; <= 720px tall sheet)."""
    spec = ASSET_SPECS[asset_id]
    tile = int(frames_rgba[0].shape[0])
    # Use alpha-weighted hero frame for PEAK so dead late smoke is never chosen as the peak crop.
    hero_i = int(eval_res["metrics"].get("hero_frame", eval_res["metrics"]["peak_bbox_frame"]))
    early_i = int(spec["key_frames"][0])
    late_i = int(spec["key_frames"][2])
    if early_i >= hero_i:
        early_i = max(0, hero_i - 1)
    if late_i <= hero_i:
        late_i = min(FRAMES - 2, max(hero_i + 2, int(spec["key_frames"][2])))
    if early_i == hero_i:
        hero_i = min(FRAMES - 2, early_i + 1)
    if late_i == hero_i:
        late_i = min(FRAMES - 1, hero_i + 1)
    peak_i = hero_i

    picks = (
        ("EARLY", early_i),
        ("PEAK", peak_i),
        ("LATE", late_i),
    )

    crops_dir = Path(crops_dir)
    crops_dir.mkdir(parents=True, exist_ok=True)
    crop_files = []
    for tag, idx in picks:
        out_crop = crops_dir / f"{asset_id}_{tag.lower()}_f{idx:02d}_{tile}px.png"
        composite_on_matte(frames_rgba[idx], target_size=None).save(out_crop, optimize=tile >= 128)
        crop_files.append({"label": tag, "frame": idx, "path": f"crops/{out_crop.name}", "tile": tile})

    # Side-by-side 1:1 native strip (at 512px tile -> 58 + 512 + 34 = 604 px <= 720 px!)
    display_tile = min(tile, 512)
    pad = 14
    gap = 12
    header_h = 56
    footer_h = 34
    width = pad * 2 + 3 * display_tile + 2 * gap
    height = header_h + display_tile + footer_h
    if height > MAX_SHEET_HEIGHT:
        raise RuntimeError(f"1:1 crop sheet height {height} exceeds {MAX_SHEET_HEIGHT} px limit")

    board = Image.new("RGB", (width, height), MATTE_BG)
    draw = ImageDraw.Draw(board)
    f_title = _load_font(15)
    f_sub = _load_font(12)

    draw.text(
        (pad, 10),
        f"{spec['code_name']} ({asset_id}) | 1:1 NATIVE {tile}px CROPS",
        fill=TEXT_PRIMARY,
        font=f_title,
    )
    draw.text(
        (pad, 32),
        f"mode={record.get('mode', '?')}  backend={record.get('render_backend', '?')}  native_tile={tile}x{tile}",
        fill=TEXT_ACCENT,
        font=f_sub,
    )

    for col, (tag, idx) in enumerate(picks):
        x = pad + col * (display_tile + gap)
        y = header_h
        tile_rgb = composite_on_matte(frames_rgba[idx], target_size=display_tile if display_tile != tile else None)
        board.paste(tile_rgb, (x, y))
        draw.rectangle([x - 1, y - 1, x + display_tile, y + display_tile], outline=GRID_BORDER, width=1)
        fm = eval_res["per_frame"][idx]
        lbl = f"{tag} f{idx:02d}  bbox={fm['bbox_max_frac'] * 100:.1f}%  area={fm['visible_area_pct']:.1f}%  bA={fm['border_max_alpha']}"
        draw.text((x + 2, y + display_tile + 8), lbl, fill=TEXT_MUTED, font=f_sub)

    sheet_path = Path(sheet_path)
    sheet_path.parent.mkdir(parents=True, exist_ok=True)
    board.save(sheet_path, optimize=tile >= 128)
    return {
        "sheet": {"path": sheet_path.name, "width": board.width, "height": board.height, "native_tile": tile},
        "individual_crops": crop_files,
    }


def render_overview_sheet(packed_items, scope, target_path):
    """Render full 7/7 or clearly labelled PARTIAL SUBSET (N/7 ASSETS) overview sheet (<= 720 px tall)."""
    n_items = len(packed_items)
    is_full = scope == "full" and n_items == len(ASSET_ORDER)

    if n_items <= 4:
        cols = max(1, n_items)
        rows = 1
        cell_px = 280
    else:
        cols = 4
        rows = 2
        cell_px = 264

    pad = 14
    gap_x = 12
    gap_y = 46
    header_h = 62
    width = pad * 2 + cols * cell_px + (cols - 1) * gap_x
    height = header_h + rows * (cell_px + gap_y) + pad
    if height > MAX_SHEET_HEIGHT:
        raise RuntimeError(f"Overview sheet height {height} exceeds {MAX_SHEET_HEIGHT} px limit")

    board = Image.new("RGB", (width, height), MATTE_BG)
    draw = ImageDraw.Draw(board)
    f_title = _load_font(16)
    f_sub = _load_font(12)
    f_lbl = _load_font(12)
    f_small = _load_font(11)

    if is_full:
        heading = "ALL 7 COMBAT VFX PEAK FRAMES - ISSUE 3563 STAGE 1 RAW SIGN-OFF"
        heading_col = TEXT_PRIMARY
    else:
        heading = f"PARTIAL SUBSET ({n_items}/{len(ASSET_ORDER)} ASSETS) - ISSUE 3563 STAGE 1 RAW SIGN-OFF"
        heading_col = TEXT_WARN

    draw.text((pad, 10), heading, fill=heading_col, font=f_title)
    draw.text(
        (pad, 34),
        f"scope={scope}  packed={n_items}/{len(ASSET_ORDER)}  gate={QG.GATE_SCOPE}  raw flipbooks before Godot Stage 2 wiring",
        fill=TEXT_ACCENT,
        font=f_sub,
    )

    for idx, item in enumerate(packed_items):
        r, c = divmod(idx, cols)
        x = pad + c * (cell_px + gap_x)
        y = header_h + r * (cell_px + gap_y)
        asset_id = item["asset_id"]
        spec = ASSET_SPECS[asset_id]
        m = item["eval"]["metrics"]
        hero_i = int(m.get("hero_frame", m["peak_bbox_frame"]))
        tile_rgb = composite_on_matte(item["frames"][hero_i], target_size=cell_px)
        board.paste(tile_rgb, (x, y))
        draw.rectangle([x - 1, y - 1, x + cell_px, y + cell_px], outline=GRID_BORDER, width=1)
        draw.text((x + 2, y + cell_px + 4), f"{spec['code_name']} (f{hero_i:02d})", fill=TEXT_PRIMARY, font=f_lbl)
        draw.text(
            (x + 2, y + cell_px + 20),
            f"{asset_id} | bb={m['peak_bbox_pct']:.0f}% a={m['peak_visible_area_pct']:.0f}% bA={m['max_border_alpha']}",
            fill=TEXT_MUTED,
            font=f_small,
        )

    # Slot 8 summary card on full 7/7 2x4 grid
    if rows == 2 and n_items < cols * rows:
        r, c = divmod(n_items, cols)
        x = pad + c * (cell_px + gap_x)
        y = header_h + r * (cell_px + gap_y)
        draw.rectangle([x, y, x + cell_px, y + cell_px], fill=CARD_BG, outline=GRID_BORDER, width=1)
        lines = [
            "STAGE 1 SIGN-OFF GATE",
            f"Scope: {scope.upper()} ({n_items}/{len(ASSET_ORDER)})",
            f"Gate: {QG.GATE_SCOPE}",
            "Peak bbox: 55% to 80%",
            "Peak area: >= 12%",
            "Border alpha: <= 8 (all 16f)",
            "Active frames: >= 10/16",
            "1:1 crops: sheets/*_crops_1to1.png",
            "Strips: sheets/*_strip.png",
        ]
        for li, line in enumerate(lines):
            col = TEXT_ACCENT if li == 0 else TEXT_MUTED
            draw.text((x + 12, y + 14 + li * 24), line, fill=col, font=f_small)

    target_path = Path(target_path)
    target_path.parent.mkdir(parents=True, exist_ok=True)
    use_opt = bool(packed_items and packed_items[0]["eval"]["metrics"]["tile"] >= 128)
    board.save(target_path, optimize=use_opt)
    return {"path": target_path.name, "width": board.width, "height": board.height, "heading": heading}


def pack_all(bake_dir, out_dir, assets_arg="", atlas_size=0, allow_cpu_selftest=False):
    """Pack requested (or all 7) combat VFX flipbooks, run anti-stub gate, and write manifests/sheets."""
    bake_dir = Path(bake_dir).resolve()
    out_dir = Path(out_dir).resolve()
    bake_json_path = bake_dir / "bake.json"
    if not bake_json_path.is_file():
        raise FileNotFoundError(f"Missing bake.json in {bake_dir}")

    bake_data = json.loads(bake_json_path.read_text(encoding="utf-8"))
    records = bake_data.get("records", {})
    if not isinstance(records, dict):
        raise RuntimeError(f"Invalid bake.json records map in {bake_json_path}")

    requested, is_filtered = parse_asset_filter(assets_arg)

    # Strict Artoo contract: unfiltered pack MUST explicitly require all 7 assets in ASSET_ORDER.
    if not is_filtered:
        missing = [a for a in ASSET_ORDER if a not in records]
        if missing:
            raise RuntimeError(f"missing record in bake.json for unfiltered full pack: {missing}")
    else:
        missing = [a for a in requested if a not in records]
        if missing:
            raise RuntimeError(f"missing record in bake.json for requested subset: {missing}")

    is_full = len(requested) == len(ASSET_ORDER) and set(requested) == set(ASSET_ORDER)
    scope = "full" if is_full else "partial"

    out_dir.mkdir(parents=True, exist_ok=True)
    atlases_root = out_dir / "atlases"
    sheets_root = out_dir / "sheets"
    crops_root = sheets_root / "crops"
    atlases_root.mkdir(parents=True, exist_ok=True)
    sheets_root.mkdir(parents=True, exist_ok=True)

    packed_items = []
    manifest_assets = {}
    quality_assets = {}
    all_failures = []

    for asset_id in requested:
        spec = ASSET_SPECS[asset_id]
        record = records[asset_id]
        frames_rgba = load_sequence_frames(bake_dir / asset_id)
        extra_channels = spec.get("extra_channels", ())
        requires_authored_normal = bool(spec.get("requires_authored_normal", False))
        tile_shape = (int(frames_rgba[0].shape[1]), int(frames_rgba[0].shape[0]))
        if "normal" in extra_channels:
            aux_normal = load_aux_normal_frames(
                bake_dir / asset_id,
                asset_id,
                required=requires_authored_normal,
                expected_size=tile_shape,
            )
            normal_source = "authored_cycles_normal" if aux_normal is not None else "lit_derived"
        else:
            if requires_authored_normal:
                raise ValueError(f"{asset_id} sets requires_authored_normal=True without 'normal' in extra_channels")
            aux_normal = None
            normal_source = "none"
        eval_res = QG.evaluate_sequence(
            asset_id,
            frames_rgba,
            record,
            allow_cpu_selftest=allow_cpu_selftest,
        )
        quality_assets[asset_id] = eval_res
        if not eval_res["passed"]:
            all_failures.extend([f"{asset_id}: {msg}" for msg in eval_res["failures"]])

        atlas_files = pack_asset_atlases(
            asset_id,
            frames_rgba,
            atlases_root / asset_id,
            atlas_size=atlas_size,
            extra_channels=extra_channels,
            aux_normal_frames=aux_normal,
            requires_authored_normal=requires_authored_normal,
        )
        strip_info = render_contact_strip(
            asset_id,
            frames_rgba,
            eval_res,
            record,
            sheets_root / f"{asset_id}_strip.png",
        )
        crops_info = render_native_crops(
            asset_id,
            frames_rgba,
            eval_res,
            record,
            sheets_root / f"{asset_id}_crops_1to1.png",
            crops_root,
        )
        manifest_assets[asset_id] = {
            "asset_id": asset_id,
            "code_name": spec["code_name"],
            "category": spec["category"],
            "replaces": list(spec["replaces"]),
            "normal_source": normal_source,
            "provenance": {
                "mode": record.get("mode", ""),
                "status": record.get("status", "baked"),
                "render_backend": record.get("render_backend", ""),
                "render_devices": record.get("render_devices", []),
                "sim_solver": record.get("sim_solver", "none"),
                "mantaflow_resolution": record.get("mantaflow_resolution", 0),
                "mantaflow_noise_scale": record.get("mantaflow_noise_scale", 0),
                "tile": record.get("tile", int(frames_rgba[0].shape[0])),
                "samples": record.get("samples", 0),
                "view_transform": record.get("view_transform", ""),
                "look": record.get("look", ""),
                "denoiser": record.get("denoiser", ""),
                "normal_source": normal_source,
            },
            "metrics": eval_res["metrics"],
            "gate_passed": eval_res["passed"],
            "atlases": atlas_files,
            "strip": strip_info,
            "crops_1to1": crops_info,
        }
        packed_items.append({"asset_id": asset_id, "frames": frames_rgba, "eval": eval_res})
        m = eval_res["metrics"]
        print(
            f"PACKED {asset_id} pass={eval_res['passed']} peak_bbox={m.get('peak_bbox_pct')}% "
            f"peak_area={m.get('peak_visible_area_pct')}% border_a={m.get('max_border_alpha')} "
            f"active={m.get('nonempty_frames')}/16 normal_source={normal_source}",
            flush=True,
        )

    overview_name = "all_7_combat_vfx_overview.png" if is_full else "partial_subset_overview.png"
    overview_info = render_overview_sheet(packed_items, scope, sheets_root / overview_name)

    quality_report = {
        "issue": 3563,
        "stage": "stage1_raw_signoff",
        "scope": scope,
        "packed_count": len(requested),
        "expected_count": len(ASSET_ORDER),
        "gate_scope": QG.GATE_SCOPE,
        "gate_note": QG.GATE_NOTE,
        "allow_cpu_selftest": bool(allow_cpu_selftest),
        "passed": len(all_failures) == 0,
        "failures": all_failures,
        "assets": quality_assets,
    }
    (out_dir / "quality_report.json").write_text(json.dumps(quality_report, indent=2) + "\n", encoding="utf-8")

    bake_manifest = {
        "issue": 3563,
        "stage": "stage1_raw_signoff",
        "scope": scope,
        "packed_count": len(requested),
        "expected_count": len(ASSET_ORDER),
        "asset_order": list(ASSET_ORDER),
        "packed_assets": list(requested),
        "gate_scope": QG.GATE_SCOPE,
        "gate_note": QG.GATE_NOTE,
        "overview_sheet": overview_info,
        "source_blender": bake_data.get("blender", ""),
        "mode": bake_data.get("mode", ""),
        "render_backend": bake_data.get("render_backend", ""),
        "quality_passed": len(all_failures) == 0,
        "assets": manifest_assets,
    }
    (out_dir / "bake_manifest.json").write_text(json.dumps(bake_manifest, indent=2) + "\n", encoding="utf-8")

    if all_failures:
        raise RuntimeError("Combat VFX quality gate FAILED:\n  - " + "\n  - ".join(all_failures))

    print(f"PACK_ALL_DONE scope={scope} count={len(requested)}/{len(ASSET_ORDER)} overview={overview_name}", flush=True)
    return bake_manifest, quality_report


def main():
    p = argparse.ArgumentParser(description="Pack Issue 3563 Stage 1 combat VFX flipbooks and review sheets")
    p.add_argument("bake_dir", help="Directory containing bake.json and rendered asset folders")
    p.add_argument("out_dir", help="Destination pack directory")
    p.add_argument("--assets", default="", help="Optional comma-separated subset of ASSET_ORDER")
    p.add_argument("--atlas-size", type=int, default=0, help="Target 4x4 atlas edge (default 4 * tile)")
    p.add_argument("--allow-cpu-selftest", action="store_true", help="Allow cpu-selftest provenance (isolated tests only)")
    args = p.parse_args()
    pack_all(
        args.bake_dir,
        args.out_dir,
        assets_arg=args.assets,
        atlas_size=args.atlas_size,
        allow_cpu_selftest=args.allow_cpu_selftest,
    )


if __name__ == "__main__":
    main()
