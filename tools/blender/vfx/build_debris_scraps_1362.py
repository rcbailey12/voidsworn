"""Pure-CPU Blender 4.5 generator for Issue #1362 faction debris-hex wreck scraps.

Builds 3 distinct torn hull/part-kit scrap GLBs per faction across all 6 factions
(18 GLBs total) under godot/world/wreckage/<faction>/<piece>.glb:
  - voidsworn  (Sunward Crusade):     riveted forged iron, bronze collars, ember conduits
  - hegemony   (Meridian Directorate): beveled steel-blue modular plates, nozzles, blue conduits
  - corsair    (Ashfall Hullbreakers): welded salvage quilt, rust seams, pipes, casemate box
  - ithar      (The Glasswrights):     cracked pearl ribbons, prism crystal shards, stained glass (metal=0.0, zero soot)
  - deathless  (Eclipse):              faceted obsidian plates, split phase ring, violet-only lines (R372)
  - chorus     (The Chorus):           torn keratin carapace, weathered bone ribs, brood ridge (metal=0.0, zero soot)

Every map (albedo, ORM, normal, emissive) is baked on CPU as a 256x256 lossless PNG
and embedded directly in each GLB, verified by a strict binary GLB v2 + PNG magic-byte +
faction material invariant audit. Strictly CPU-only (compute_device_type='NONE', never GPU).

Usage:
  $env:PC_GPU_MODE='none'
  blender.exe -b --python-exit-code 1 -P tools/blender/vfx/build_debris_scraps_1362.py
"""

import argparse
import json
import math
import os
import struct
import sys
import tempfile
from pathlib import Path

import bmesh
import bpy
import numpy as np
from mathutils import Euler, Matrix, Vector
from mathutils.bvhtree import BVHTree

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[2]
KITS = REPO / 'tools' / 'blender' / 'kits'
OUT_ROOT = REPO / 'godot' / 'world' / 'wreckage'

TEX_RES = 192
TILE_WORLD = 0.78
TARGET_RADIUS = 0.98

FACTIONS = ('voidsworn', 'hegemony', 'corsair', 'ithar', 'deathless', 'chorus')
PIECES = ('armor_plate', 'rib_frame', 'conduit_module')

STACK_NAME = {
    'voidsworn': 'voidsworn',
    'hegemony': 'hegemony',
    'corsair': 'hullbreakers',
    'ithar': 'ithar',
    'deathless': 'eclipse',
    'chorus': 'chorus',
}


def force_cpu_only():
    """Lock Blender Cycles to CPU only so the RTX 5080 is never touched."""
    os.environ['PC_GPU_MODE'] = 'none'
    sc = bpy.context.scene
    sc.render.engine = 'CYCLES'
    sc.cycles.device = 'CPU'
    addon = bpy.context.preferences.addons.get('cycles')
    if addon is not None:
        prefs = addon.preferences
        prefs.compute_device_type = 'NONE'
        for dev in prefs.devices:
            dev.use = (dev.type == 'CPU')


# ---------------------------------------------------------------------------
# Periodic seamless procedural PBR synthesis (pure CPU NumPy, CC0)
# ---------------------------------------------------------------------------
def _periodic_fbm(xx, yy, seed=0, freqs=(3, 6, 12, 24), aniso=(1.0, 1.0)):
    rng = np.random.default_rng(13620 + seed * 137)
    acc = np.zeros_like(xx, dtype=np.float32)
    amp = 0.5
    total = 0.0
    ax, ay = aniso
    for freq in freqs:
        fx = max(1, int(round(freq * ax)))
        fy = max(1, int(round(freq * ay)))
        for _ in range(3):
            kx = int(rng.integers(-fx, fx + 1))
            ky = int(rng.integers(-fy, fy + 1))
            if kx == 0 and ky == 0:
                kx = fx
            ph = float(rng.uniform(0.0, math.tau))
            acc += amp * np.sin((xx * kx + yy * ky) * math.tau + ph)
            total += amp
        amp *= 0.52
    return acc / max(total, 1e-6)


def _periodic_voronoi(n, n_cells, seed):
    rng = np.random.default_rng(136200 + seed * 89)
    pts_x = rng.uniform(0.0, 1.0, size=n_cells).astype(np.float32)
    pts_y = rng.uniform(0.0, 1.0, size=n_cells).astype(np.float32)
    chash = rng.uniform(0.0, 1.0, size=n_cells).astype(np.float32)
    ctx = rng.uniform(-1.0, 1.0, size=n_cells).astype(np.float32)
    cty = rng.uniform(-1.0, 1.0, size=n_cells).astype(np.float32)

    yy, xx = np.mgrid[0:n, 0:n].astype(np.float32) / float(n)
    d1 = np.full((n, n), 1e9, dtype=np.float32)
    d2 = np.full((n, n), 1e9, dtype=np.float32)
    cid = np.zeros((n, n), dtype=np.int32)

    for i in range(n_cells):
        dx = xx - pts_x[i]
        dx -= np.round(dx)
        dy = yy - pts_y[i]
        dy -= np.round(dy)
        dist = np.sqrt(dx * dx + dy * dy)
        b1 = dist < d1
        b2 = (~b1) & (dist < d2)
        d2 = np.where(b1, d1, np.where(b2, dist, d2))
        d1 = np.where(b1, dist, d1)
        cid = np.where(b1, i, cid)

    return d1, d2 - d1, chash[cid], ctx[cid], cty[cid]


def _height_to_normal(height, strength=1.15):
    n = height.shape[0]
    gx = (np.roll(height, -1, axis=1) - np.roll(height, 1, axis=1)) / (2.0 * TILE_WORLD / n)
    gy = (np.roll(height, -1, axis=0) - np.roll(height, 1, axis=0)) / (2.0 * TILE_WORLD / n)
    nx = -gx * strength
    ny = -gy * strength
    nz = np.ones_like(height, dtype=np.float32)
    inv = 1.0 / np.maximum(np.sqrt(nx * nx + ny * ny + nz * nz), 1e-6)
    out = np.ones((n, n, 4), dtype=np.float32)
    out[..., 0] = np.clip(nx * inv * 0.5 + 0.5, 0.0, 1.0)
    out[..., 1] = np.clip(ny * inv * 0.5 + 0.5, 0.0, 1.0)
    out[..., 2] = np.clip(nz * inv * 0.5 + 0.5, 0.0, 1.0)
    return out


def _mix_rgb(a, b, f):
    aa = np.asarray(a, dtype=np.float32)
    bb = np.asarray(b, dtype=np.float32)
    ff = np.clip(f, 0.0, 1.0)[..., None]
    return aa * (1.0 - ff) + bb * ff


def _lin_to_srgb(x):
    x = np.clip(x, 0.0, 1.0)
    return np.where(x <= 0.0031308, x * 12.92, 1.055 * np.power(np.maximum(x, 1e-8), 1.0 / 2.4) - 0.055)


def _save_png(arr_rgba, path: Path, is_srgb: bool):
    """Write a strictly lossless 8-bit PNG via Blender's image saver."""
    n = arr_rgba.shape[0]
    im = bpy.data.images.new(path.stem, width=n, height=n, alpha=False, float_buffer=False)
    im.colorspace_settings.name = 'sRGB' if is_srgb else 'Non-Color'
    data = np.ascontiguousarray(np.clip(arr_rgba, 0.0, 1.0), dtype=np.float32)
    im.pixels.foreach_set(data.ravel())
    im.filepath_raw = str(path)
    im.file_format = 'PNG'
    sc = bpy.context.scene
    sc.render.image_settings.file_format = 'PNG'
    sc.render.image_settings.color_mode = 'RGB'
    sc.render.image_settings.color_depth = '8'
    sc.render.image_settings.compression = 15
    im.save()
    bpy.data.images.remove(im)


def _load_packed_png(path: Path, name: str, is_srgb: bool):
    im = bpy.data.images.load(str(path))
    im.name = name
    im.colorspace_settings.name = 'sRGB' if is_srgb else 'Non-Color'
    im.pack()
    return im


# ---------------------------------------------------------------------------
# Faction-calibrated procedural PBR tile synthesis
# ---------------------------------------------------------------------------
def _synth_zone(zname, cfg, seed, tmp_dir: Path):
    n = TEX_RES
    yy, xx = np.mgrid[0:n, 0:n].astype(np.float32) / float(n)
    style = cfg['style']
    lo = cfg['lo']
    hi = cfg['hi']
    accent = cfg.get('accent', hi)
    base_rough = float(cfg['rough'])
    base_metal = float(cfg['metal'])
    soot_amt = float(cfg.get('soot', 0.0))

    macro = _periodic_fbm(xx, yy, seed=seed, freqs=(2, 4, 8))
    fine = _periodic_fbm(xx, yy, seed=seed + 3, freqs=(8, 16, 32))

    if style == 'forged_iron':
        # Sunward Crusade: forged plate grain, subtle rivet/seam grooves, carbon soot (never rust)
        brush = _periodic_fbm(xx, yy, seed=seed + 5, freqs=(4, 10, 24), aniso=(0.4, 1.8))
        seam_x = np.abs(((xx * 2.0) % 1.0) - 0.5)
        seam_y = np.abs(((yy * 2.0) % 1.0) - 0.5)
        groove = np.clip(1.0 - np.minimum(seam_x, seam_y) / 0.028, 0.0, 1.0)
        rivet_x = np.abs(((xx * 16.0) % 1.0) - 0.5)
        rivet_y = np.abs(((yy * 2.0 + 0.08) % 1.0) - 0.5)
        rivet = np.clip(1.0 - np.sqrt(rivet_x ** 2 + (rivet_y * 8.0) ** 2) / 0.24, 0.0, 1.0)
        h = brush * 0.0018 + fine * 0.0010 - groove * 0.0032 + rivet * 0.0024
        t = np.clip(0.50 + macro * 0.32 + brush * 0.22 - groove * 0.38, 0.0, 1.0)
        rgb = _mix_rgb(lo, hi, t)
        rgb = _mix_rgb(rgb, accent, rivet * 0.45)
        if soot_amt > 0.0:
            soot_mask = np.clip(-macro * 0.7 + groove * 0.55 + 0.22, 0.0, 1.0) * soot_amt
            rgb = _mix_rgb(rgb, (0.022, 0.019, 0.018), soot_mask * 0.65)
        ao = np.clip(0.92 - groove * 0.28 + rivet * 0.04, 0.55, 1.0)
        rough = np.clip(base_rough + groove * 0.16 - rivet * 0.10 + fine * 0.07, 0.22, 0.90)
        metal = np.clip(base_metal + rivet * 0.10 - groove * 0.12, 0.0, 1.0)

    elif style == 'machined_panel':
        # Meridian Directorate: clean chamfered panel seams, precision brushed satin, subtle cool scorch
        brush = _periodic_fbm(xx, yy, seed=seed + 7, freqs=(6, 16, 36), aniso=(0.25, 2.2))
        sx = np.abs(((xx * 3.0) % 1.0) - 0.5)
        sy = np.abs(((yy * 3.0) % 1.0) - 0.5)
        seam = np.clip(1.0 - np.minimum(sx, sy) / 0.022, 0.0, 1.0)
        lip = np.clip(1.0 - np.abs(np.minimum(sx, sy) - 0.032) / 0.014, 0.0, 1.0)
        h = brush * 0.0009 - seam * 0.0028 + lip * 0.0012
        t = np.clip(0.52 + macro * 0.22 + brush * 0.15 - seam * 0.35 + lip * 0.22, 0.0, 1.0)
        rgb = _mix_rgb(lo, hi, t)
        rgb = _mix_rgb(rgb, accent, lip * 0.30)
        if soot_amt > 0.0:
            cool_scorch = np.clip(-macro * 0.6 + seam * 0.45 + 0.15, 0.0, 1.0) * soot_amt
            rgb = _mix_rgb(rgb, (0.040, 0.048, 0.068), cool_scorch * 0.50)
        ao = np.clip(0.94 - seam * 0.24, 0.60, 1.0)
        rough = np.clip(base_rough + seam * 0.14 - lip * 0.08 + fine * 0.04, 0.18, 0.85)
        metal = np.clip(base_metal + lip * 0.06 - seam * 0.04, 0.0, 1.0)

    elif style == 'salvage_quilt':
        # Ashfall Hullbreakers: rough welded patchwork, rust blooms, heavy soot
        d1, ed, chash, _, _ = _periodic_voronoi(n, 10, seed=seed + 11)
        weld = np.clip(1.0 - ed / 0.028, 0.0, 1.0)
        rust_m = np.clip(0.45 + macro * 0.45 + fine * 0.30 + weld * 0.35, 0.0, 1.0)
        h = fine * 0.0024 + macro * 0.0016 + weld * 0.0032
        t = np.clip(0.35 + chash * 0.45 + macro * 0.22, 0.0, 1.0)
        rgb = _mix_rgb(lo, hi, t)
        rgb = _mix_rgb(rgb, accent, np.clip((rust_m - 0.45) * 1.3, 0.0, 1.0) * 0.55)
        if soot_amt > 0.0:
            soot_m = np.clip(-macro * 0.65 + (1.0 - chash) * 0.35, 0.0, 1.0) * soot_amt
            rgb = _mix_rgb(rgb, (0.018, 0.015, 0.014), soot_m * 0.62)
        ao = np.clip(0.88 - weld * 0.18 - np.clip(-macro, 0.0, 1.0) * 0.16, 0.52, 1.0)
        rough = np.clip(base_rough + rust_m * 0.16 - weld * 0.08, 0.30, 0.94)
        metal = np.clip(base_metal * (1.0 - rust_m * 0.45) + weld * 0.12, 0.0, 1.0)

    elif style == 'pearl_nacre':
        # Glasswrights: spotless pearlescent strands + subtle rose-lilac-champagne sheen, ZERO metal, ZERO soot
        strands = np.sin((yy * 12.0 + macro * 0.35) * math.tau).astype(np.float32) * 0.5 + 0.5
        silk = _periodic_fbm(xx, yy, seed=seed + 13, freqs=(4, 12, 28), aniso=(0.25, 2.2))
        d1, ed, _, _, _ = _periodic_voronoi(n, 22, seed=seed + 17)
        hairline = np.clip(1.0 - ed / 0.012, 0.0, 1.0)
        h = strands * 0.0011 + silk * 0.0007 - hairline * 0.0022
        t = np.clip(0.42 + strands * 0.38 + silk * 0.20, 0.0, 1.0)
        rgb = _mix_rgb(lo, hi, t)
        irid = (0.5 + 0.5 * np.sin((xx * 2.0 + yy * 3.0) * math.tau)) * 0.22 + hairline * 0.25
        rgb = _mix_rgb(rgb, accent, irid)
        ao = np.clip(0.95 - hairline * 0.16, 0.72, 1.0)
        rough = np.clip(base_rough + hairline * 0.10 + (1.0 - strands) * 0.04, 0.08, 0.34)
        metal = np.zeros_like(rough)  # Strictly metal=0.0 for Glasswright crystal/glass

    elif style == 'crystal_facet':
        # Glasswrights: annealed prism crystal cleavage facets & stained-glass cells, ZERO metal, ZERO soot
        d1, ed, chash, ctx, cty = _periodic_voronoi(n, 28, seed=seed + 19)
        cleave = np.clip(1.0 - ed / 0.018, 0.0, 1.0)
        facet_h = (ctx * np.sin(xx * math.tau) + cty * np.cos(yy * math.tau)) * 0.0026 + chash * 0.0024
        h = facet_h - cleave * 0.0028 + fine * 0.0005
        if cfg.get('mosaic'):
            # Saturated stained-glass cells (amber, sapphire, emerald, violet) framed by deep crystal lines
            pal = np.array([
                [0.86, 0.48, 0.12],
                [0.20, 0.42, 0.88],
                [0.14, 0.72, 0.46],
                [0.54, 0.24, 0.86],
            ], dtype=np.float32)
            idx = np.clip((chash * 4.0).astype(np.int32), 0, 3)
            cell_col = pal[idx]
            rgb = cell_col * (0.68 + 0.32 * (1.0 - d1 * 3.5))[..., None]
            rgb = _mix_rgb(rgb, (0.14, 0.17, 0.22), cleave * 0.78)
        else:
            rgb = _mix_rgb(lo, hi, np.clip(0.25 + chash * 0.55 + ctx * 0.18, 0.0, 1.0))
            rgb = _mix_rgb(rgb, accent, cleave * 0.52)
        ao = np.clip(0.94 - cleave * 0.16, 0.72, 1.0)
        rough = np.clip(base_rough + cleave * 0.14 + chash * 0.05, 0.06, 0.32)
        metal = np.zeros_like(rough)  # Strictly metal=0.0 for Glasswright crystal

    elif style == 'obsidian_violet':
        # Eclipse: matte-satin honed violet-black obsidian, strictly B > R > G everywhere (R372)
        hone = _periodic_fbm(xx, yy, seed=seed + 23, freqs=(6, 16, 36), aniso=(0.25, 2.0))
        d1, ed, chash, _, _ = _periodic_voronoi(n, 16, seed=seed + 29)
        step_line = np.clip(1.0 - ed / 0.016, 0.0, 1.0)
        h = hone * 0.0012 - step_line * 0.0022 + fine * 0.0006
        t = np.clip(0.45 + macro * 0.28 + hone * 0.22 + chash * 0.12, 0.0, 1.0)
        rgb = _mix_rgb(lo, hi, t)
        rgb = _mix_rgb(rgb, accent, step_line * 0.38)
        # Hard R372 violet-only clamp: never allow green dominance or warm yellow/orange drift
        rgb[..., 1] = np.minimum(rgb[..., 1], rgb[..., 0] * 0.84)
        rgb[..., 2] = np.maximum(rgb[..., 2], np.maximum(rgb[..., 0] * 1.24, rgb[..., 1] * 1.48))
        ao = np.clip(0.92 - step_line * 0.20, 0.58, 1.0)
        rough = np.clip(base_rough + step_line * 0.10 + fine * 0.05, 0.20, 0.60)
        metal = np.clip(base_metal + step_line * 0.08, 0.0, 1.0)

    elif style in ('carapace', 'dry_bone', 'dry_hide'):
        # Chorus: weathered keratin carapace, dry bone ribs, desiccated umber hide; ZERO metal, ZERO soot
        grain = _periodic_fbm(xx, yy, seed=seed + 31, freqs=(4, 10, 24), aniso=(0.35, 1.6))
        ridges = np.sin((yy * 11.0 + macro * 0.50) * math.tau).astype(np.float32) * 0.5 + 0.5
        d1, ed, _, _, _ = _periodic_voronoi(n, 32, seed=seed + 37)
        pores = np.clip(1.0 - d1 / 0.036, 0.0, 1.0) ** 2.0
        cracks = np.clip(1.0 - ed / 0.014, 0.0, 1.0)
        if style == 'dry_hide':
            h = grain * 0.0024 + fine * 0.0012 - cracks * 0.0022 - pores * 0.0018
            t = np.clip(0.48 + macro * 0.30 + grain * 0.22 - cracks * 0.34, 0.0, 1.0)
        else:
            h = grain * 0.0020 + ridges * 0.0016 - pores * 0.0024 + fine * 0.0008
            t = np.clip(0.44 + macro * 0.26 + ridges * 0.24 - pores * 0.32, 0.0, 1.0)
        rgb = _mix_rgb(lo, hi, t)
        rgb = _mix_rgb(rgb, accent, np.clip(ridges * 0.45 * (1.0 - pores), 0.0, 1.0) * 0.42)
        ao = np.clip(0.90 - pores * 0.24 - cracks * 0.18, 0.55, 1.0)
        rough = np.clip(base_rough + pores * 0.10 + cracks * 0.08 - ridges * 0.05, 0.58, 0.94)
        metal = np.zeros_like(rough)  # Strictly metal=0.0 for all Chorus bio-debris

    else:
        raise ValueError(f'Unknown style {style}')

    # Albedo saved as sRGB PNG (Blender expects linear float array when saving to sRGB image)
    alb = np.ones((n, n, 4), dtype=np.float32)
    alb[..., :3] = np.clip(rgb, 0.0, 1.0)

    orm = np.ones((n, n, 4), dtype=np.float32)
    orm[..., 0] = ao
    orm[..., 1] = rough
    orm[..., 2] = metal

    nrm = _height_to_normal(h, strength=1.20)

    p_alb = tmp_dir / f'{zname}_albedo.png'
    p_orm = tmp_dir / f'{zname}_orm.png'
    p_nrm = tmp_dir / f'{zname}_normal.png'
    _save_png(alb, p_alb, is_srgb=True)
    _save_png(orm, p_orm, is_srgb=False)
    _save_png(nrm, p_nrm, is_srgb=False)

    out = dict(albedo=p_alb, orm=p_orm, normal=p_nrm)
    if 'emit_rgb' in cfg:
        er, eg, eb = cfg['emit_rgb']
        mod = np.clip(0.55 + 0.35 * np.sin((xx * 3.0 + macro * 1.4) * math.tau) + 0.15 * fine, 0.25, 1.0)
        em = np.ones((n, n, 4), dtype=np.float32)
        em[..., 0] = np.clip(er * mod, 0.0, 1.0)
        em[..., 1] = np.clip(eg * mod, 0.0, 1.0)
        em[..., 2] = np.clip(eb * mod, 0.0, 1.0)
        p_em = tmp_dir / f'{zname}_emit.png'
        _save_png(em, p_em, is_srgb=True)
        out['emit'] = p_em
    return out


FACTION_ZONES = {
    'voidsworn': {
        'armor': dict(style='forged_iron', lo=(0.042, 0.038, 0.036), hi=(0.140, 0.136, 0.134), accent=(0.24, 0.235, 0.23), rough=0.46, metal=0.62, soot=0.48),
        'frame': dict(style='forged_iron', lo=(0.028, 0.025, 0.024), hi=(0.092, 0.088, 0.086), accent=(0.18, 0.175, 0.17), rough=0.52, metal=0.80, soot=0.55),
        'trim':  dict(style='forged_iron', lo=(0.075, 0.044, 0.018), hi=(0.240, 0.148, 0.068), accent=(0.32, 0.20, 0.095), rough=0.38, metal=0.84, soot=0.22),
        'edge':  dict(style='forged_iron', lo=(0.16, 0.145, 0.13), hi=(0.38, 0.35, 0.32), accent=(0.48, 0.44, 0.40), rough=0.34, metal=0.88, soot=0.18),
        'glow':  dict(style='forged_iron', lo=(0.08, 0.04, 0.018), hi=(0.16, 0.07, 0.025), accent=(0.26, 0.11, 0.03), rough=0.42, metal=0.25, soot=0.10, emit_rgb=(0.95, 0.42, 0.10), emit_strength=1.15),
    },
    'hegemony': {
        'armor': dict(style='machined_panel', lo=(0.068, 0.084, 0.118), hi=(0.148, 0.168, 0.208), accent=(0.20, 0.22, 0.26), rough=0.40, metal=0.16, soot=0.20),
        'frame': dict(style='machined_panel', lo=(0.036, 0.046, 0.068), hi=(0.088, 0.104, 0.138), accent=(0.15, 0.17, 0.21), rough=0.44, metal=0.34, soot=0.25),
        'trim':  dict(style='machined_panel', lo=(0.11, 0.13, 0.17), hi=(0.22, 0.24, 0.29), accent=(0.28, 0.30, 0.35), rough=0.28, metal=0.84, soot=0.10),
        'edge':  dict(style='machined_panel', lo=(0.20, 0.23, 0.29), hi=(0.34, 0.38, 0.45), accent=(0.42, 0.46, 0.54), rough=0.30, metal=0.86, soot=0.08),
        'glow':  dict(style='machined_panel', lo=(0.05, 0.10, 0.18), hi=(0.10, 0.18, 0.28), accent=(0.16, 0.26, 0.38), rough=0.32, metal=0.20, soot=0.0, emit_rgb=(0.34, 0.68, 1.00), emit_strength=1.10),
    },
    'corsair': {
        'armor': dict(style='salvage_quilt', lo=(0.032, 0.030, 0.034), hi=(0.195, 0.068, 0.042), accent=(0.24, 0.090, 0.042), rough=0.68, metal=0.08, soot=0.70),
        'frame': dict(style='salvage_quilt', lo=(0.026, 0.025, 0.028), hi=(0.085, 0.080, 0.082), accent=(0.18, 0.068, 0.034), rough=0.58, metal=0.76, soot=0.68),
        'trim':  dict(style='salvage_quilt', lo=(0.10, 0.095, 0.095), hi=(0.19, 0.18, 0.175), accent=(0.22, 0.085, 0.042), rough=0.48, metal=0.80, soot=0.45),
        'edge':  dict(style='salvage_quilt', lo=(0.18, 0.14, 0.11), hi=(0.34, 0.27, 0.21), accent=(0.38, 0.22, 0.14), rough=0.42, metal=0.84, soot=0.30),
        'glow':  dict(style='salvage_quilt', lo=(0.09, 0.025, 0.015), hi=(0.16, 0.04, 0.02), accent=(0.22, 0.05, 0.02), rough=0.50, metal=0.20, soot=0.20, emit_rgb=(0.94, 0.22, 0.06), emit_strength=1.05),
    },
    'ithar': {
        # Strictly metal=0.0 and zero soot across every Glasswright material
        'armor': dict(style='pearl_nacre', lo=(0.56, 0.50, 0.50), hi=(0.82, 0.74, 0.72), accent=(0.76, 0.68, 0.80), rough=0.16, metal=0.0, soot=0.0),
        'frame': dict(style='crystal_facet', lo=(0.12, 0.16, 0.20), hi=(0.24, 0.30, 0.36), accent=(0.48, 0.56, 0.64), rough=0.20, metal=0.0, soot=0.0),
        'trim':  dict(style='crystal_facet', lo=(0.38, 0.30, 0.24), hi=(0.72, 0.60, 0.56), accent=(0.84, 0.88, 0.94), rough=0.14, metal=0.0, soot=0.0, mosaic=True),
        'edge':  dict(style='crystal_facet', lo=(0.58, 0.68, 0.76), hi=(0.86, 0.92, 0.96), accent=(0.94, 0.96, 1.00), rough=0.10, metal=0.0, soot=0.0),
        'glow':  dict(style='crystal_facet', lo=(0.26, 0.58, 0.50), hi=(0.46, 0.84, 0.72), accent=(0.78, 0.96, 0.90), rough=0.10, metal=0.0, soot=0.0, emit_rgb=(0.36, 0.90, 0.70), emit_strength=0.95),
    },
    'deathless': {
        # Strictly violet-only (R372): B > R > G everywhere, zero green dominance, zero gold/orange
        'armor': dict(style='obsidian_violet', lo=(0.046, 0.032, 0.088), hi=(0.098, 0.068, 0.168), accent=(0.145, 0.098, 0.245), rough=0.36, metal=0.22, soot=0.0),
        'frame': dict(style='obsidian_violet', lo=(0.032, 0.022, 0.062), hi=(0.068, 0.046, 0.122), accent=(0.110, 0.072, 0.190), rough=0.40, metal=0.30, soot=0.0),
        'trim':  dict(style='obsidian_violet', lo=(0.072, 0.052, 0.128), hi=(0.140, 0.098, 0.228), accent=(0.190, 0.132, 0.305), rough=0.28, metal=0.80, soot=0.0),
        'edge':  dict(style='obsidian_violet', lo=(0.115, 0.080, 0.185), hi=(0.185, 0.128, 0.288), accent=(0.240, 0.165, 0.365), rough=0.32, metal=0.42, soot=0.0),
        'glow':  dict(style='obsidian_violet', lo=(0.095, 0.045, 0.185), hi=(0.160, 0.078, 0.300), accent=(0.220, 0.110, 0.400), rough=0.24, metal=0.18, soot=0.0, emit_rgb=(0.54, 0.24, 1.00), emit_strength=1.20),
    },
    'chorus': {
        # Strictly metal=0.0 and zero soot across every Chorus bio-debris material
        'armor': dict(style='carapace', lo=(0.068, 0.050, 0.024), hi=(0.168, 0.126, 0.058), accent=(0.225, 0.172, 0.082), rough=0.70, metal=0.0, soot=0.0),
        'frame': dict(style='dry_hide', lo=(0.048, 0.030, 0.015), hi=(0.112, 0.072, 0.034), accent=(0.145, 0.094, 0.044), rough=0.80, metal=0.0, soot=0.0),
        'trim':  dict(style='dry_bone', lo=(0.205, 0.162, 0.092), hi=(0.385, 0.312, 0.188), accent=(0.450, 0.372, 0.230), rough=0.68, metal=0.0, soot=0.0),
        'edge':  dict(style='carapace', lo=(0.128, 0.088, 0.044), hi=(0.235, 0.168, 0.084), accent=(0.295, 0.215, 0.112), rough=0.74, metal=0.0, soot=0.0),
        'glow':  dict(style='dry_hide', lo=(0.065, 0.052, 0.018), hi=(0.130, 0.105, 0.032), accent=(0.180, 0.148, 0.042), rough=0.76, metal=0.0, soot=0.0, emit_rgb=(0.52, 0.44, 0.08), emit_strength=0.42),
    },
}


def _build_materials_for_faction(faction: str, tmp_dir: Path):
    fdir = tmp_dir / faction
    fdir.mkdir(parents=True, exist_ok=True)
    gltf_grp = bpy.data.node_groups.get('glTF Material Output')
    if gltf_grp is None:
        gltf_grp = bpy.data.node_groups.new('glTF Material Output', 'ShaderNodeTree')
        gltf_grp.interface.new_socket(name='Occlusion', in_out='INPUT', socket_type='NodeSocketFloat')

    mats = {}
    for slot_i, (slot, cfg) in enumerate(FACTION_ZONES[faction].items()):
        zname = f'scrap_{faction}_{slot}'
        paths = _synth_zone(zname, cfg, seed=FACTIONS.index(faction) * 41 + slot_i * 7, tmp_dir=fdir)

        m = bpy.data.materials.new(zname)
        m.use_nodes = True
        m.use_backface_culling = False
        m['authored_look'] = 1
        m['paint_stack'] = STACK_NAME[faction]
        m['debris_faction'] = faction
        m['debris_slot'] = slot

        nt = m.node_tree
        bs = nt.nodes.get('Principled BSDF')

        im_alb = _load_packed_png(paths['albedo'], f'{zname}_albedo', True)
        im_orm = _load_packed_png(paths['orm'], f'{zname}_orm', False)
        im_nrm = _load_packed_png(paths['normal'], f'{zname}_normal', False)

        t_alb = nt.nodes.new('ShaderNodeTexImage')
        t_alb.image = im_alb
        t_alb.extension = 'REPEAT'

        t_orm = nt.nodes.new('ShaderNodeTexImage')
        t_orm.image = im_orm
        t_orm.extension = 'REPEAT'

        t_nrm = nt.nodes.new('ShaderNodeTexImage')
        t_nrm.image = im_nrm
        t_nrm.extension = 'REPEAT'

        vcol = nt.nodes.new('ShaderNodeVertexColor')
        vcol.layer_name = 'scrap_wear'
        mul = nt.nodes.new('ShaderNodeMix')
        mul.data_type = 'RGBA'
        mul.blend_type = 'MULTIPLY'
        mul.inputs['Factor'].default_value = 1.0
        nt.links.new(t_alb.outputs['Color'], mul.inputs['A'])
        nt.links.new(vcol.outputs['Color'], mul.inputs['B'])
        nt.links.new(mul.outputs['Result'], bs.inputs['Base Color'])

        sep = nt.nodes.new('ShaderNodeSeparateColor')
        nt.links.new(t_orm.outputs['Color'], sep.inputs['Color'])
        nt.links.new(sep.outputs['Green'], bs.inputs['Roughness'])
        if faction in ('chorus', 'ithar'):
            # Leave Metallic unlinked at 0.0 so glTF exports metallicFactor=0.0 AND ORM blue channel=0.0.
            bs.inputs['Metallic'].default_value = 0.0
        else:
            nt.links.new(sep.outputs['Blue'], bs.inputs['Metallic'])

        occ = nt.nodes.new('ShaderNodeGroup')
        occ.node_tree = gltf_grp
        nt.links.new(sep.outputs['Red'], occ.inputs['Occlusion'])

        nmap = nt.nodes.new('ShaderNodeNormalMap')
        nmap.inputs['Strength'].default_value = 0.95
        nt.links.new(t_nrm.outputs['Color'], nmap.inputs['Color'])
        nt.links.new(nmap.outputs['Normal'], bs.inputs['Normal'])

        if 'emit' in paths:
            im_em = _load_packed_png(paths['emit'], f'{zname}_emit', True)
            t_em = nt.nodes.new('ShaderNodeTexImage')
            t_em.image = im_em
            t_em.extension = 'REPEAT'
            nt.links.new(t_em.outputs['Color'], bs.inputs['Emission Color'])
            bs.inputs['Emission Strength'].default_value = float(cfg.get('emit_strength', 1.0))

        mats[slot] = m
    return mats


# ---------------------------------------------------------------------------
# Compact bmesh geometry toolkit for faction-authentic torn hull scraps
# ---------------------------------------------------------------------------
class ScrapBuilder:
    """Multi-material bmesh builder for crisp, jagged faction debris silhouettes."""

    def __init__(self, mat_slots=('armor', 'frame', 'trim', 'edge', 'glow')):
        self.bm = bmesh.new()
        self.slots = list(mat_slots)
        self.slot_idx = {k: i for i, k in enumerate(self.slots)}

    def _mi(self, slot: str) -> int:
        return self.slot_idx[slot]

    def _tag(self, faces, slot: str, smooth: bool = False):
        mi = self._mi(slot)
        for f in faces:
            if f.is_valid:
                f.material_index = mi
                f.smooth = smooth

    def add_box(self, size, loc=(0, 0, 0), rot=(0, 0, 0), slot='armor', bevel=0.0, smooth=False):
        sx, sy, sz = size
        m = Matrix.Translation(loc) @ Euler(rot, 'XYZ').to_matrix().to_4x4() @ Matrix.Diagonal((sx, sy, sz, 1.0))
        res = bmesh.ops.create_cube(self.bm, size=1.0, matrix=m)
        verts = res['verts']
        faces = list({f for v in verts for f in v.link_faces})
        edges = list({e for f in faces for e in f.edges})
        if bevel > 0.0:
            bev = bmesh.ops.bevel(self.bm, geom=edges, offset=bevel, segments=1, affect='EDGES', clamp_overlap=True)
            bverts = [v for v in bev.get('verts', []) if v.is_valid]
            faces = list({f for f in faces if f.is_valid} | {f for f in bev.get('faces', []) if f.is_valid} | {f for v in bverts for f in v.link_faces if f.is_valid})
        self._tag(faces, slot, smooth=smooth)
        return verts

    def add_cyl(self, r1, r2, depth, segs=12, loc=(0, 0, 0), rot=(0, 0, 0), slot='frame', smooth=True):
        m = Matrix.Translation(loc) @ Euler(rot, 'XYZ').to_matrix().to_4x4()
        res = bmesh.ops.create_cone(
            self.bm, cap_ends=True, cap_tris=False, segments=segs,
            radius1=r1, radius2=r2, depth=depth, matrix=m,
        )
        verts = res['verts']
        faces = list({f for v in verts for f in v.link_faces})
        self._tag(faces, slot, smooth=smooth)
        return verts

    def add_extruded_poly(self, pts_2d, thickness, z0=0.0, loc=(0, 0, 0), rot=(0, 0, 0),
                          face_slot='armor', edge_slot='edge', warp_fn=None, smooth=False):
        """Extrude an arbitrary jagged 2D polygon into a thick torn plate with separate cut-edge slot."""
        n = len(pts_2d)
        xf = Matrix.Translation(loc) @ Euler(rot, 'XYZ').to_matrix().to_4x4()
        bot = []
        top = []
        for x, y in pts_2d:
            dz0, dz1 = (0.0, 0.0)
            if warp_fn is not None:
                dz0, dz1 = warp_fn(x, y)
            vb = self.bm.verts.new(xf @ Vector((x, y, z0 + dz0)))
            vt = self.bm.verts.new(xf @ Vector((x, y, z0 + thickness + dz1)))
            bot.append(vb)
            top.append(vt)

        # Triangulate caps using centroid fan (safe for star-shaped jagged slabs)
        cb = self.bm.verts.new(sum((v.co for v in bot), Vector()) / float(n))
        ct = self.bm.verts.new(sum((v.co for v in top), Vector()) / float(n))
        cap_faces = []
        side_faces = []
        for i in range(n):
            j = (i + 1) % n
            try:
                cap_faces.append(self.bm.faces.new((ct, top[i], top[j])))
            except ValueError:
                pass
            try:
                cap_faces.append(self.bm.faces.new((cb, bot[j], bot[i])))
            except ValueError:
                pass
            try:
                side_faces.append(self.bm.faces.new((bot[i], bot[j], top[j], top[i])))
            except ValueError:
                pass
        self._tag(cap_faces, face_slot, smooth=smooth)
        self._tag(side_faces, edge_slot, smooth=False)
        return bot + top

    def add_swept_tube(self, centers, radii, segs=8, slot='trim', cap_slot='edge', smooth=True):
        """Sweep a curved tapered organic rib, pipe, crystal tine, or structural arc."""
        rings = []
        n = len(centers)
        prev_up = Vector((0.0, 0.0, 1.0))
        for i, c in enumerate(centers):
            c = Vector(c)
            if i == 0:
                t = (Vector(centers[1]) - c).normalized()
            elif i == n - 1:
                t = (c - Vector(centers[i - 1])).normalized()
            else:
                t = (Vector(centers[i + 1]) - Vector(centers[i - 1])).normalized()
            if abs(t.dot(prev_up)) > 0.94:
                prev_up = Vector((1.0, 0.0, 0.0)) if abs(t.x) < 0.8 else Vector((0.0, 1.0, 0.0))
            side = t.cross(prev_up).normalized()
            up = side.cross(t).normalized()
            prev_up = up
            rx, ry = radii[i] if isinstance(radii[i], (tuple, list)) else (radii[i], radii[i])
            ring = []
            for k in range(segs):
                a = k * math.tau / segs
                p = c + side * (math.cos(a) * rx) + up * (math.sin(a) * ry)
                ring.append(self.bm.verts.new(p))
            rings.append(ring)

        side_faces = []
        for i in range(n - 1):
            r0, r1 = rings[i], rings[i + 1]
            for k in range(segs):
                kn = (k + 1) % segs
                try:
                    side_faces.append(self.bm.faces.new((r0[k], r0[kn], r1[kn], r1[k])))
                except ValueError:
                    pass
        self._tag(side_faces, slot, smooth=smooth)

        cap_faces = []
        for ring, flip in ((rings[0], True), (rings[-1], False)):
            cc = self.bm.verts.new(sum((v.co for v in ring), Vector()) / float(segs))
            for k in range(segs):
                kn = (k + 1) % segs
                tri = (cc, ring[kn], ring[k]) if flip else (cc, ring[k], ring[kn])
                try:
                    cap_faces.append(self.bm.faces.new(tri))
                except ValueError:
                    pass
        self._tag(cap_faces, cap_slot, smooth=False)

    def add_crystal_prism(self, length, r_base, r_tip, segs=6, loc=(0, 0, 0), rot=(0, 0, 0),
                          slot='armor', tip_slot='edge'):
        """Sharp faceted hexagonal/pentagonal prism crystal shard with cleaved end."""
        xf = Matrix.Translation(loc) @ Euler(rot, 'XYZ').to_matrix().to_4x4()
        r0 = []
        r1 = []
        for k in range(segs):
            a = k * math.tau / segs
            # Slight asymmetric natural crystal facet width
            skew = 1.0 + 0.14 * math.cos(a * 2.0)
            r0.append(self.bm.verts.new(xf @ Vector((math.cos(a) * r_base * skew, math.sin(a) * r_base, -length * 0.45))))
            r1.append(self.bm.verts.new(xf @ Vector((math.cos(a) * r_tip * skew, math.sin(a) * r_tip, length * 0.35 + 0.06 * math.sin(a)))))
        apex = self.bm.verts.new(xf @ Vector((0.03 * r_base, -0.02 * r_base, length * 0.56)))
        base_c = self.bm.verts.new(xf @ Vector((0.0, 0.0, -length * 0.50)))

        body_f = []
        tip_f = []
        for k in range(segs):
            kn = (k + 1) % segs
            body_f.append(self.bm.faces.new((r0[k], r0[kn], r1[kn], r1[k])))
            tip_f.append(self.bm.faces.new((r1[k], r1[kn], apex)))
            tip_f.append(self.bm.faces.new((base_c, r0[kn], r0[k])))
        self._tag(body_f, slot, smooth=False)
        self._tag(tip_f, tip_slot, smooth=False)

    def finish(self, name: str, mats: dict, faction: str):
        bmesh.ops.recalc_face_normals(self.bm, faces=self.bm.faces)
        # Normalize centroid to origin and max vertex radius to TARGET_RADIUS (<= 1.0)
        xs = [v.co.x for v in self.bm.verts]
        ys = [v.co.y for v in self.bm.verts]
        zs = [v.co.z for v in self.bm.verts]
        center = Vector(((min(xs) + max(xs)) * 0.5, (min(ys) + max(ys)) * 0.5, (min(zs) + max(zs)) * 0.5))
        for v in self.bm.verts:
            v.co -= center
        max_r = max((v.co.length for v in self.bm.verts), default=1.0)
        if max_r > 1e-5:
            scale = TARGET_RADIUS / max_r
            for v in self.bm.verts:
                v.co *= scale

        # Split creases > 50 deg between smooth faces for clean silhouette shading
        sharp = [
            e for e in self.bm.edges
            if len(e.link_faces) == 2
            and (e.link_faces[0].smooth or e.link_faces[1].smooth)
            and e.calc_face_angle(0.0) > math.radians(50.0)
        ]
        if sharp:
            bmesh.ops.split_edges(self.bm, edges=sharp)

        me = bpy.data.meshes.new(name)
        self.bm.to_mesh(me)
        self.bm.free()

        # Prune unused material slots BEFORE finalizing polygon material indices
        # (me.materials.clear() resets polygon material_index to 0 in Blender 4.5).
        orig_indices = [p.material_index for p in me.polygons]
        used_indices = sorted(set(orig_indices))
        remap = {old: new for new, old in enumerate(used_indices)}
        for old in used_indices:
            me.materials.append(mats[self.slots[old]])
        for p, old in zip(me.polygons, orig_indices):
            p.material_index = remap[old]

        me.validate()
        me.update()

        ob = bpy.data.objects.new(name, me)
        bpy.context.scene.collection.objects.link(ob)
        _bake_scrap_uv_and_wear(ob, faction)
        return ob


def _bake_scrap_uv_and_wear(ob, faction: str):
    """Box-project UVs and bake 9-ray BVH cavity AO + faction-authentic cut-edge wear into COLOR_0."""
    me = ob.data
    uv_layer = me.uv_layers.new(name='scrap_uv')
    ca = me.color_attributes.new(name='scrap_wear', type='FLOAT_COLOR', domain='CORNER')
    me.color_attributes.active_color = ca

    verts_co = [v.co.copy() for v in me.vertices]
    polys_idx = [tuple(p.vertices) for p in me.polygons]
    tree = BVHTree.FromPolygons(verts_co, polys_idx)

    v_smooth = [Vector((0.0, 0.0, 0.0)) for _ in range(len(me.vertices))]
    for p in me.polygons:
        n = p.normal
        for vi in p.vertices:
            v_smooth[vi] += n
    for vn in v_smooth:
        if vn.length > 1e-6:
            vn.normalize()

    n_loops = len(me.loops)
    uvs = np.zeros((n_loops, 2), dtype=np.float32)
    cols = np.ones((n_loops, 4), dtype=np.float32)

    for p in me.polygons:
        n = p.normal
        axis = max(range(3), key=lambda k: abs(n[k]))
        u_ax, v_ax = ((1, 2), (2, 0), (0, 1))[axis]
        sign = 1.0 if n[axis] >= 0.0 else -1.0

        m = me.materials[p.material_index] if p.material_index < len(me.materials) else None
        slot = str(m.get('debris_slot', '')) if m is not None else ''
        is_glow = (slot == 'glow')
        is_edge = (slot == 'edge')

        c = p.center
        t1 = n.cross(Vector((0.0, 0.0, 1.0)))
        if t1.length < 0.1:
            t1 = n.cross(Vector((0.0, 1.0, 0.0)))
        t1.normalize()
        t2 = n.cross(t1)

        cavity = 1.0
        if not is_glow:
            hits = 0
            ray_dirs = (
                n,
                (n + t1 * 0.72).normalized(),
                (n - t1 * 0.72).normalized(),
                (n + t2 * 0.72).normalized(),
                (n - t2 * 0.72).normalized(),
                (n + (t1 + t2) * 0.56).normalized(),
                (n + (t1 - t2) * 0.56).normalized(),
                (n + (-t1 + t2) * 0.56).normalized(),
                (n + (-t1 - t2) * 0.56).normalized(),
            )
            for rd in ray_dirs:
                if tree.ray_cast(c + n * 0.004, rd, 0.42)[0] is not None:
                    hits += 1
            step = 0.036 if faction == 'ithar' else 0.056
            cavity = 1.0 - hits * step

        bevel = 1.0 - max(abs(n.x), abs(n.y), abs(n.z))

        for li in p.loop_indices:
            vi = me.loops[li].vertex_index
            co = verts_co[vi]
            uvs[li, 0] = co[u_ax] / TILE_WORLD
            uvs[li, 1] = co[v_ax] / TILE_WORLD * sign

            if is_glow:
                cols[li] = (1.0, 1.0, 1.0, 1.0)
                continue

            edge_dot = max(0.0, min(1.0, n.dot(v_smooth[vi])))
            ew = (1.0 - edge_dot) * 0.28 + bevel * 0.16 + (0.20 if is_edge else 0.0)

            if faction == 'ithar':
                # Clean annealed crystal depth, zero soot darkening
                v = max(0.76, cavity * 0.96 + ew * 0.08)
                cols[li] = (min(1.05, v), min(1.05, v * 0.99), min(1.08, v * 1.03), 1.0)
            elif faction == 'chorus':
                # Dry weathered chitin/bone ridge lift, warm crevice shade, zero black metal soot
                v = max(0.56, cavity * 0.92)
                cols[li] = (min(1.12, v + ew * 0.14), min(1.08, v * 0.97 + ew * 0.10), min(0.98, v * 0.90 + ew * 0.05), 1.0)
            elif faction == 'deathless':
                # Crisp cold lilac-violet bevel catch, strictly B >= R > G
                v = max(0.52, cavity * 0.92)
                r = min(1.12, v + ew * 0.16)
                g = min(1.02, v * 0.92 + ew * 0.08)
                b = min(1.22, v * 1.08 + ew * 0.24)
                cols[li] = (r, g, b, 1.0)
            elif faction == 'hegemony':
                # Cool steel-blue precision bevel highlights, subtle cool scorch
                v = max(0.54, cavity * 0.92)
                cols[li] = (min(1.08, v * 0.96 + ew * 0.12), min(1.12, v * 1.00 + ew * 0.14), min(1.18, v * 1.05 + ew * 0.18), 1.0)
            elif faction == 'corsair':
                # Heavy R416 soot in cavities + scraped steel edge contrast
                v = max(0.42, cavity * 0.86)
                cols[li] = (min(1.15, v * 1.02 + ew * 0.20), min(1.08, v * 0.96 + ew * 0.15), min(1.04, v * 0.93 + ew * 0.12), 1.0)
            else:
                # Sunward forged iron: charcoal soot crevices + bright forged bevel edge glint
                v = max(0.46, cavity * 0.89)
                cols[li] = (min(1.16, v * 1.01 + ew * 0.22), min(1.14, v * 0.99 + ew * 0.19), min(1.10, v * 0.97 + ew * 0.16), 1.0)

    uv_layer.data.foreach_set('uv', uvs.ravel())
    ca.data.foreach_set('color', cols.ravel())


# ---------------------------------------------------------------------------
# 6 Factions x 3 Torn Part-Kit Scrap Silhouettes (18 bespoke builds)
# ---------------------------------------------------------------------------
def _build_voidsworn(piece: str, mats: dict):
    b = ScrapBuilder()
    if piece == 'armor_plate':
        # Torn riveted clinker hull plate with curved ribs, bronze gun-collar flange, curled edge
        pts = [
            (-0.92, -0.44), (-0.42, -0.56), (0.18, -0.50), (0.68, -0.58), (0.94, -0.22),
            (0.76, 0.08), (0.88, 0.36), (0.44, 0.56), (0.04, 0.42), (-0.36, 0.54),
            (-0.84, 0.34), (-0.70, -0.04),
        ]
        b.add_extruded_poly(
            pts, 0.11, z0=-0.05, face_slot='armor', edge_slot='edge',
            warp_fn=lambda x, y: (0.12 * x * x + 0.08 * max(0.0, x - 0.35), 0.12 * x * x + 0.10 * max(0.0, x - 0.35)),
        )
        # Overlapping clinker armor strake
        pts2 = [(-0.78, -0.34), (0.34, -0.38), (0.50, -0.06), (0.24, 0.16), (-0.72, 0.12)]
        b.add_extruded_poly(
            pts2, 0.075, z0=0.05, face_slot='armor', edge_slot='edge',
            warp_fn=lambda x, y: (0.12 * x * x, 0.12 * x * x),
        )
        # Forged backing ribs & bronze mounting collar
        for rx in (-0.54, -0.06, 0.42):
            b.add_box((0.12, 0.84, 0.16), loc=(rx, -0.02, -0.10 + 0.10 * rx * rx), rot=(0.0, -0.18 * rx, 0.04), slot='frame', bevel=0.02)
        b.add_cyl(0.24, 0.21, 0.18, segs=12, loc=(-0.18, 0.04, 0.18), rot=(0.12, -0.10, 0.0), slot='trim')
        b.add_cyl(0.14, 0.14, 0.22, segs=10, loc=(-0.18, 0.04, 0.19), rot=(0.12, -0.10, 0.0), slot='frame')
        # Forged rivet studs along the ridge
        for rx in (-0.64, -0.44, -0.24, 0.04, 0.24):
            b.add_box((0.055, 0.055, 0.045), loc=(rx, 0.14, 0.14 + 0.10 * rx * rx), slot='trim', bevel=0.01)
    elif piece == 'rib_frame':
        # Snapped cathedral-foundry bulkhead rib buttress with sheared heat-jacket barrel stub
        b.add_box((1.48, 0.22, 0.28), loc=(0.0, 0.0, -0.16), rot=(0.0, 0.05, 0.0), slot='frame', bevel=0.03)
        b.add_box((0.26, 0.92, 0.24), loc=(-0.44, 0.06, 0.06), rot=(0.08, -0.12, 0.05), slot='armor', bevel=0.03)
        b.add_box((0.24, 0.78, 0.22), loc=(0.34, -0.06, 0.04), rot=(-0.06, 0.14, -0.04), slot='armor', bevel=0.03)
        # Diagonal cathedral gusset arches
        for gx, sgn in ((-0.20, 1.0), (0.14, -1.0)):
            b.add_box((0.56, 0.14, 0.16), loc=(gx, sgn * 0.26, 0.18), rot=(sgn * 0.35, 0.42 * sgn, 0.22), slot='frame', bevel=0.02)
        # Torn upper deck plate fragment
        deck = [(-0.74, -0.32), (0.58, -0.28), (0.76, 0.14), (0.18, 0.38), (-0.54, 0.26)]
        b.add_extruded_poly(deck, 0.09, z0=0.22, face_slot='armor', edge_slot='edge')
        # Sheared bronze-collared barrel / heat jacket stub
        b.add_cyl(0.16, 0.15, 0.62, segs=12, loc=(0.32, 0.18, 0.06), rot=(0.14, 1.38, 0.26), slot='frame')
        b.add_cyl(0.21, 0.20, 0.18, segs=12, loc=(0.12, 0.14, 0.09), rot=(0.14, 1.38, 0.26), slot='trim')
        b.add_box((0.24, 0.06, 0.08), loc=(0.56, 0.02, -0.12), rot=(0.0, 0.1, 0.08), slot='glow')
    else:
        # Shattered radiator spire / vented thermal bulkhead module with cooling fins & ember channel
        b.add_box((1.18, 0.66, 0.36), loc=(0.0, 0.0, -0.06), rot=(0.04, -0.05, 0.03), slot='armor', bevel=0.04)
        # Stacked angled Sunward radiator fins (two bent/snapped)
        for i in range(6):
            fx = -0.48 + i * 0.19
            bend = 0.24 if i >= 4 else 0.0
            h_fin = 0.56 if i < 4 else 0.38
            b.add_box((0.065, 0.78, h_fin), loc=(fx, 0.04 * (i % 2), 0.24 + 0.04 * (i == 3)), rot=(bend, 0.16 + bend * 0.5, 0.04), slot='frame', bevel=0.01)
        # Bronze manifold collar & sheared conduit pipes
        b.add_box((0.92, 0.18, 0.18), loc=(-0.08, -0.34, 0.12), rot=(0.0, 0.04, 0.0), slot='trim', bevel=0.02)
        b.add_cyl(0.11, 0.10, 0.66, segs=10, loc=(0.48, -0.22, 0.08), rot=(0.18, 1.48, -0.22), slot='trim')
        # Recessed dying ember vent bars
        for i in range(3):
            b.add_box((0.09, 0.44, 0.06), loc=(-0.38 + i * 0.19, 0.0, 0.15), slot='glow')
        # Broken flange lip on shear end
        lip = [(0.44, -0.36), (0.86, -0.22), (0.72, 0.28), (0.42, 0.34)]
        b.add_extruded_poly(lip, 0.08, z0=-0.18, face_slot='armor', edge_slot='edge')
    return b.finish(f'voidsworn_{piece}', mats, 'voidsworn')


def _build_hegemony(piece: str, mats: dict):
    b = ScrapBuilder()
    if piece == 'armor_plate':
        # Chamfered beveled steel-blue modular hull panel with sheared latch rails & clean break
        pts = [
            (-0.92, -0.52), (0.44, -0.52), (0.88, -0.24), (0.64, 0.06),
            (0.90, 0.32), (0.36, 0.54), (-0.86, 0.54), (-0.96, 0.12),
        ]
        b.add_extruded_poly(pts, 0.12, z0=-0.06, face_slot='armor', edge_slot='edge')
        # Clean stepped modular armor sub-blocks
        b.add_box((0.76, 0.44, 0.10), loc=(-0.38, 0.18, 0.10), slot='armor', bevel=0.025)
        b.add_box((0.68, 0.38, 0.09), loc=(-0.28, -0.24, 0.09), slot='armor', bevel=0.022)
        # Machined titanium structural latch rails
        for ry in (-0.42, 0.42):
            b.add_box((1.32, 0.09, 0.14), loc=(-0.18, ry, -0.02), slot='trim', bevel=0.015)
        # Recessed dark frame ribs underneath
        for rx in (-0.56, 0.04):
            b.add_box((0.12, 0.92, 0.14), loc=(rx, 0.0, -0.12), slot='frame', bevel=0.015)
        # Faint hairline blue modular sensor strip
        b.add_box((0.52, 0.045, 0.03), loc=(-0.32, 0.18, 0.155), slot='glow')
    elif piece == 'rib_frame':
        # Split rectangular Meridian thruster nozzle box housing with internal guide vanes
        b.add_box((1.24, 0.86, 0.14), loc=(0.0, 0.0, -0.34), slot='armor', bevel=0.03)
        b.add_box((1.06, 0.82, 0.14), loc=(-0.08, 0.0, 0.34), rot=(0.0, -0.06, 0.0), slot='armor', bevel=0.03)
        b.add_box((1.16, 0.14, 0.72), loc=(-0.04, -0.38, 0.0), slot='armor', bevel=0.025)
        # Torn partial opposite sidewall
        wall = [(-0.62, -0.34), (0.32, -0.34), (0.54, -0.04), (0.18, 0.32), (-0.62, 0.34)]
        b.add_extruded_poly(wall, 0.11, z0=0.30, rot=(math.pi * 0.5, 0.0, 0.0), face_slot='armor', edge_slot='edge')
        # Internal thruster guide vanes & machined nozzle collar
        for vy in (-0.18, 0.02, 0.20):
            b.add_box((0.76, 0.045, 0.54), loc=(0.12, vy, 0.0), slot='frame', bevel=0.008)
        b.add_box((0.18, 0.92, 0.78), loc=(-0.56, 0.0, 0.0), slot='trim', bevel=0.025)
        b.add_box((0.10, 0.52, 0.16), loc=(-0.34, 0.0, 0.0), slot='glow')
    else:
        # Sheared twin-rail machined turret glacis & power conduit trunk
        b.add_box((1.34, 0.72, 0.34), loc=(-0.08, 0.0, -0.04), slot='armor', bevel=0.045)
        # Angled wedge glacis cap
        b.add_box((0.92, 0.56, 0.24), loc=(-0.16, 0.0, 0.18), rot=(0.0, 0.18, 0.0), slot='armor', bevel=0.035)
        # Twin machined rail barrels (one snapped shorter)
        b.add_box((0.88, 0.13, 0.13), loc=(0.48, -0.18, 0.14), slot='trim', bevel=0.018)
        b.add_box((0.52, 0.13, 0.13), loc=(0.30, 0.18, 0.14), rot=(0.0, 0.08, 0.10), slot='trim', bevel=0.018)
        # Sheared modular power cells protruding from break
        for cy in (-0.22, 0.0, 0.22):
            b.add_box((0.36, 0.15, 0.18), loc=(0.60, cy, -0.08), slot='frame', bevel=0.015)
        b.add_box((0.68, 0.05, 0.04), loc=(-0.18, 0.0, 0.31), rot=(0.0, 0.18, 0.0), slot='glow')
        b.add_box((0.32, 0.04, 0.04), loc=(0.56, -0.18, 0.21), slot='glow')
    return b.finish(f'hegemony_{piece}', mats, 'hegemony')


def _build_corsair(piece: str, mats: dict):
    b = ScrapBuilder()
    if piece == 'armor_plate':
        # Jagged welded salvage-quilt slab with crooked bolted patch plate & bent tear teeth
        pts = [
            (-0.96, -0.42), (-0.52, -0.60), (-0.12, -0.46), (0.34, -0.62), (0.86, -0.34),
            (0.68, -0.04), (0.94, 0.24), (0.52, 0.56), (0.14, 0.36), (-0.24, 0.58),
            (-0.74, 0.44), (-0.64, 0.08), (-0.92, -0.12),
        ]
        b.add_extruded_poly(
            pts, 0.10, z0=-0.04, face_slot='armor', edge_slot='edge',
            warp_fn=lambda x, y: (0.10 * math.sin(x * 2.4) + 0.06 * y, 0.10 * math.sin(x * 2.4) + 0.06 * y),
        )
        # Crooked overlapping trophy-grey bolted patch plate
        patch = [(-0.48, -0.28), (0.42, -0.22), (0.48, 0.28), (-0.38, 0.34)]
        b.add_extruded_poly(patch, 0.075, z0=0.08, loc=(0.06, -0.04, 0.02), rot=(0.06, -0.09, 0.18), face_slot='trim', edge_slot='edge')
        # Welded I-beam bracing bars & ragged flange
        b.add_box((1.36, 0.13, 0.15), loc=(-0.06, -0.18, -0.12), rot=(0.05, 0.08, -0.12), slot='frame', bevel=0.015)
        b.add_box((0.92, 0.11, 0.13), loc=(0.14, 0.22, -0.10), rot=(-0.08, -0.06, 0.24), slot='frame', bevel=0.015)
        # Heavy bolt lugs around patch
        for bx, by in ((-0.26, -0.16), (0.34, -0.10), (0.38, 0.20), (-0.22, 0.24)):
            b.add_box((0.08, 0.08, 0.06), loc=(bx, by, 0.17), rot=(0.0, 0.0, 0.3), slot='frame')
    elif piece == 'rib_frame':
        # Snapped asymmetric salvage girder truss with crooked pipes & half a battered fuel drum
        b.add_box((1.54, 0.16, 0.18), loc=(0.0, -0.24, -0.08), rot=(0.06, -0.08, 0.05), slot='frame', bevel=0.015)
        b.add_box((1.22, 0.14, 0.16), loc=(-0.14, 0.28, 0.12), rot=(-0.10, 0.12, -0.08), slot='frame', bevel=0.015)
        for sx in (-0.54, -0.08, 0.38):
            b.add_box((0.12, 0.68, 0.12), loc=(sx, 0.02, 0.02), rot=(0.24, 0.12 * sx, 0.34), slot='frame', bevel=0.01)
        # Battered cylindrical fuel drum strapped to truss
        b.add_cyl(0.28, 0.26, 0.64, segs=12, loc=(-0.22, 0.04, 0.24), rot=(0.18, 1.38, 0.22), slot='armor')
        b.add_cyl(0.30, 0.30, 0.07, segs=12, loc=(-0.38, 0.00, 0.27), rot=(0.18, 1.38, 0.22), slot='trim')
        b.add_cyl(0.30, 0.30, 0.07, segs=12, loc=(-0.06, 0.08, 0.21), rot=(0.18, 1.38, 0.22), slot='trim')
        # Bent exhaust pipes sticking out of broken end
        b.add_swept_tube(
            [(0.18, -0.18, 0.02), (0.48, -0.10, 0.12), (0.82, 0.06, 0.06)],
            [0.065, 0.062, 0.055], segs=8, slot='trim', cap_slot='edge',
        )
        b.add_swept_tube(
            [(0.06, 0.18, -0.06), (0.38, 0.26, -0.18), (0.72, 0.18, -0.26)],
            [0.055, 0.052, 0.045], segs=8, slot='frame', cap_slot='edge',
        )
    else:
        # Sheared casemate gun box / riveted manifold with bent recoil barrel & dim red slit
        b.add_box((1.06, 0.78, 0.52), loc=(-0.12, 0.0, 0.0), rot=(0.06, -0.08, 0.05), slot='armor', bevel=0.03)
        # Bolted asymmetric gun-shield brow
        brow = [(-0.56, -0.44), (0.48, -0.38), (0.58, 0.18), (0.22, 0.48), (-0.52, 0.42)]
        b.add_extruded_poly(brow, 0.09, z0=0.26, rot=(0.05, 0.14, 0.06), face_slot='trim', edge_slot='edge')
        # Bent recoil sleeve & broken barrel stub
        b.add_cyl(0.18, 0.16, 0.42, segs=10, loc=(0.44, -0.06, 0.06), rot=(0.14, 1.44, -0.12), slot='frame')
        b.add_cyl(0.11, 0.10, 0.72, segs=10, loc=(0.68, -0.10, 0.08), rot=(0.24, 1.32, -0.20), slot='trim')
        # Rusty exhaust stack, bolted recoil yoke, & dying red warning slit
        b.add_cyl(0.12, 0.11, 0.44, segs=10, loc=(-0.44, 0.36, 0.24), rot=(0.35, -0.18, 0.0), slot='frame')
        b.add_cyl(0.09, 0.085, 0.52, segs=10, loc=(-0.38, -0.34, 0.18), rot=(-0.28, -0.14, 0.12), slot='trim')
        b.add_box((0.28, 0.44, 0.22), loc=(0.32, -0.04, 0.04), rot=(0.06, -0.06, 0.04), slot='frame', bevel=0.02)
        b.add_box((0.36, 0.06, 0.07), loc=(0.24, -0.38, 0.12), rot=(0.0, -0.06, 0.05), slot='glow')
        for rx in (-0.42, -0.16, 0.12):
            b.add_box((0.10, 0.84, 0.10), loc=(rx, 0.0, -0.26), rot=(0.04, -0.06, 0.03), slot='frame', bevel=0.015)
    return b.finish(f'corsair_{piece}', mats, 'corsair')


def _build_ithar(piece: str, mats: dict):
    b = ScrapBuilder()
    if piece == 'armor_plate':
        # Swept curved pearl-nacre ribbon hull shard with diamond crystal cleavage tips & stained-glass inlay
        pts = [
            (-0.98, -0.16), (-0.56, -0.42), (0.04, -0.46), (0.64, -0.28), (0.98, 0.04),
            (0.62, 0.26), (0.18, 0.44), (-0.34, 0.36), (-0.78, 0.22),
        ]
        b.add_extruded_poly(
            pts, 0.09, z0=-0.04, face_slot='armor', edge_slot='edge',
            warp_fn=lambda x, y: (0.18 * math.sin(x * 1.6) - 0.12 * y * y, 0.18 * math.sin(x * 1.6) - 0.10 * y * y),
            smooth=False,
        )
        # Stained-glass mosaic inlay panel nestled along the inner pearl curve
        mosaic = [(-0.56, -0.20), (0.48, -0.16), (0.58, 0.14), (-0.42, 0.18)]
        b.add_extruded_poly(
            mosaic, 0.06, z0=0.04, face_slot='trim', edge_slot='edge',
            warp_fn=lambda x, y: (0.18 * math.sin(x * 1.6), 0.18 * math.sin(x * 1.6)),
        )
        # Sharp annealed crystal cleavage shards jutting from the fracture end
        b.add_crystal_prism(0.68, 0.14, 0.05, segs=6, loc=(0.66, -0.06, 0.16), rot=(0.26, 1.24, 0.18), slot='edge', tip_slot='glow')
        b.add_crystal_prism(0.52, 0.11, 0.04, segs=5, loc=(0.54, 0.16, 0.10), rot=(-0.22, 1.38, -0.28), slot='armor', tip_slot='edge')
        # Smoked kiln-glass inner backing rib
        b.add_box((1.12, 0.12, 0.10), loc=(-0.06, 0.0, -0.10), rot=(0.0, -0.14, 0.06), slot='frame', bevel=0.02)
    elif piece == 'rib_frame':
        # Shattered arched kiln-rib & open faceted prism vault with cleaved crystal tines
        arc1 = [(math.cos(a) * 0.82, math.sin(a) * 0.56, 0.12 * math.sin(a * 2.0)) for a in np.linspace(-0.25, 2.55, 9)]
        b.add_swept_tube(arc1, [(0.13, 0.085)] * len(arc1), segs=6, slot='armor', cap_slot='edge', smooth=False)
        arc2 = [(math.cos(a) * 0.58, math.sin(a) * 0.40 - 0.10, -0.14 + 0.08 * math.cos(a)) for a in np.linspace(0.15, 2.35, 8)]
        b.add_swept_tube(arc2, [(0.095, 0.070)] * len(arc2), segs=6, slot='frame', cap_slot='edge', smooth=False)
        # Faceted stained-glass web spans bridging the broken arch
        web = [(-0.48, 0.14), (0.36, 0.10), (0.56, 0.44), (-0.28, 0.50)]
        b.add_extruded_poly(web, 0.055, z0=-0.04, face_slot='trim', edge_slot='edge')
        # Sharp broken prism crystal spikes radiating from the fractured crown
        b.add_crystal_prism(0.64, 0.12, 0.04, segs=6, loc=(0.58, 0.34, 0.06), rot=(0.32, 0.88, 0.46), slot='edge', tip_slot='glow')
        b.add_crystal_prism(0.56, 0.11, 0.04, segs=6, loc=(-0.62, 0.28, -0.02), rot=(-0.28, -0.96, -0.34), slot='armor', tip_slot='edge')
        b.add_crystal_prism(0.46, 0.09, 0.03, segs=5, loc=(0.08, 0.58, 0.12), rot=(0.14, 0.22, 0.10), slot='edge', tip_slot='edge')
    else:
        # Cracked faceted stained-glass lens ring & radial prism crystal cluster housing
        ring = [(math.cos(a) * 0.64, math.sin(a) * 0.64, 0.0) for a in np.linspace(-0.4, 4.15, 11)]
        b.add_swept_tube(ring, [(0.14, 0.10)] * len(ring), segs=6, slot='armor', cap_slot='edge', smooth=False)
        # Cracked mosaic lens core
        lens = [(math.cos(a) * 0.48, math.sin(a) * 0.48) for a in np.linspace(0.0, 4.3, 8)]
        b.add_extruded_poly(lens, 0.12, z0=-0.06, face_slot='trim', edge_slot='edge')
        # Radial shattered prism crystal cluster
        for ang, ln, rb, sl in (
            (0.2, 0.78, 0.14, 'edge'),
            (1.1, 0.66, 0.12, 'armor'),
            (2.2, 0.72, 0.13, 'edge'),
            (3.4, 0.58, 0.11, 'frame'),
            (5.1, 0.62, 0.12, 'armor'),
        ):
            b.add_crystal_prism(
                ln, rb, rb * 0.32, segs=6,
                loc=(math.cos(ang) * 0.32, math.sin(ang) * 0.32, 0.14),
                rot=(math.sin(ang) * 0.72, -math.cos(ang) * 0.72, ang),
                slot=sl, tip_slot='edge',
            )
        # Stored-light crystal heart shard
        b.add_crystal_prism(0.44, 0.13, 0.05, segs=6, loc=(0.04, 0.06, 0.18), rot=(0.18, -0.24, 0.4), slot='glow', tip_slot='glow')
    return b.finish(f'ithar_{piece}', mats, 'ithar')


def _build_deathless(piece: str, mats: dict):
    b = ScrapBuilder()
    if piece == 'armor_plate':
        # Faceted matte-satin obsidian monolith shade plate with stepped precision break & recessed violet line
        pts = [
            (-0.96, -0.28), (-0.42, -0.56), (0.36, -0.52), (0.94, -0.14),
            (0.62, 0.08), (0.82, 0.32), (0.24, 0.56), (-0.52, 0.48), (-0.92, 0.16),
        ]
        b.add_extruded_poly(
            pts, 0.13, z0=-0.06, face_slot='armor', edge_slot='edge',
            warp_fn=lambda x, y: (-0.10 * abs(y), -0.08 * abs(y)),
        )
        # Raised chamfered obsidian monolith crown facet
        crown = [(-0.64, -0.24), (0.34, -0.24), (0.58, 0.0), (0.28, 0.26), (-0.58, 0.24)]
        b.add_extruded_poly(crown, 0.11, z0=0.06, face_slot='armor', edge_slot='trim')
        # Stepped precision inner frame bus
        b.add_box((1.24, 0.26, 0.12), loc=(-0.10, 0.0, -0.12), slot='frame', bevel=0.02)
        b.add_box((0.28, 0.76, 0.12), loc=(-0.22, 0.0, -0.12), slot='trim', bevel=0.02)
        # Recessed cold violet hairline corona channel
        b.add_box((0.92, 0.042, 0.032), loc=(-0.10, -0.24, 0.11), slot='glow')
        b.add_box((0.76, 0.042, 0.032), loc=(-0.14, 0.24, 0.11), slot='glow')
    elif piece == 'rib_frame':
        # Split annular phase-ring arc & dark gunmetal-violet monolith bulkhead rib
        arc = [(math.cos(a) * 0.86, math.sin(a) * 0.86, 0.0) for a in np.linspace(-0.35, 2.45, 10)]
        b.add_swept_tube(arc, [(0.15, 0.11)] * len(arc), segs=6, slot='armor', cap_slot='edge', smooth=False)
        inner = [(math.cos(a) * 0.66, math.sin(a) * 0.66, 0.0) for a in np.linspace(-0.20, 2.30, 9)]
        b.add_swept_tube(inner, [(0.055, 0.065)] * len(inner), segs=6, slot='trim', cap_slot='edge', smooth=False)
        # Stepped monolith bus struts spanning the broken ring
        for a in (0.25, 1.05, 1.85):
            b.add_box(
                (0.46, 0.14, 0.18),
                loc=(math.cos(a) * 0.52, math.sin(a) * 0.52, 0.0),
                rot=(0.0, 0.0, a), slot='frame', bevel=0.02,
            )
        # Thin recessed cold violet arc trace along inner rim
        glow_arc = [(math.cos(a) * 0.74, math.sin(a) * 0.74, 0.06) for a in np.linspace(0.05, 2.10, 8)]
        b.add_swept_tube(glow_arc, [(0.022, 0.022)] * len(glow_arc), segs=4, slot='glow', cap_slot='glow', smooth=False)
    else:
        # Broken teardrop cowling / shade-disc projector housing fragment
        cowl = [
            (-0.98, 0.0), (-0.54, -0.44), (0.26, -0.52), (0.76, -0.28),
            (0.56, 0.0), (0.82, 0.24), (0.22, 0.50), (-0.54, 0.44),
        ]
        b.add_extruded_poly(cowl, 0.22, z0=-0.11, face_slot='armor', edge_slot='edge')
        # Layered dark stepped obsidian baffles
        b.add_box((0.96, 0.52, 0.14), loc=(-0.12, 0.0, 0.16), rot=(0.0, -0.08, 0.0), slot='armor', bevel=0.03)
        b.add_box((0.68, 0.34, 0.14), loc=(-0.18, 0.0, -0.18), rot=(0.0, 0.08, 0.0), slot='frame', bevel=0.025)
        # Machined gunmetal-violet emitter spine & stepped prongs
        b.add_box((0.66, 0.14, 0.18), loc=(0.48, -0.18, 0.02), slot='trim', bevel=0.02)
        b.add_box((0.46, 0.14, 0.18), loc=(0.38, 0.18, 0.02), slot='trim', bevel=0.02)
        # Recessed violet phase slit
        b.add_box((0.84, 0.055, 0.06), loc=(-0.02, 0.0, 0.02), slot='glow')
    return b.finish(f'deathless_{piece}', mats, 'deathless')


def _build_chorus(piece: str, mats: dict):
    b = ScrapBuilder()
    if piece == 'armor_plate':
        # Torn overlapping ribbed keratin carapace scute with fractured underside hide & bone rib
        pts = [
            (-0.94, -0.34), (-0.48, -0.54), (0.12, -0.52), (0.68, -0.36), (0.94, -0.06),
            (0.74, 0.24), (0.36, 0.52), (-0.18, 0.48), (-0.68, 0.38), (-0.88, 0.08),
        ]
        b.add_extruded_poly(
            pts, 0.12, z0=-0.05, face_slot='armor', edge_slot='edge',
            warp_fn=lambda x, y: (-0.22 * y * y - 0.10 * x * x, -0.22 * y * y - 0.10 * x * x + 0.04 * math.cos(x * 3.0)),
            smooth=True,
        )
        # Overlapping ridged dorsal scute crest
        scute = [(-0.70, -0.26), (0.48, -0.24), (0.66, 0.02), (0.38, 0.26), (-0.64, 0.22)]
        b.add_extruded_poly(
            scute, 0.09, z0=0.06, face_slot='armor', edge_slot='edge',
            warp_fn=lambda x, y: (-0.18 * y * y, -0.14 * y * y + 0.06 * (1.0 - abs(y) * 2.0)),
            smooth=True,
        )
        # Exposed weathered bone ribs curving across the underside & protruding from tear
        for off_x, tilt in ((-0.36, -0.18), (0.06, 0.04), (0.46, 0.22)):
            rib_pts = [
                (off_x - 0.08, -0.62, -0.16),
                (off_x, -0.24, -0.06),
                (off_x + 0.04, 0.20, -0.05),
                (off_x + 0.14 + tilt * 0.3, 0.64, -0.18),
            ]
            b.add_swept_tube(rib_pts, [(0.055, 0.045), (0.075, 0.060), (0.070, 0.055), (0.038, 0.032)], segs=8, slot='trim', cap_slot='edge', smooth=True)
        # Desiccated hide underside layer
        hide = [(-0.62, -0.34), (0.44, -0.30), (0.52, 0.28), (-0.54, 0.30)]
        b.add_extruded_poly(hide, 0.07, z0=-0.13, face_slot='frame', edge_slot='edge', smooth=True)
    elif piece == 'rib_frame':
        # Fractured curved organic bone-hoop ribcage arc & twin chitin crest spines
        spine = [(-0.88 + i * 0.22, 0.14 * math.sin(i * 0.55), -0.06 + 0.08 * math.cos(i * 0.5)) for i in range(9)]
        b.add_swept_tube(
            spine,
            [(0.11, 0.09), (0.14, 0.12), (0.15, 0.13), (0.15, 0.12), (0.14, 0.12), (0.13, 0.11), (0.12, 0.10), (0.10, 0.08), (0.07, 0.06)],
            segs=8, slot='armor', cap_slot='edge', smooth=True,
        )
        # Five curved broken bone ribs arcing out of the dorsal spine
        for idx, rx in enumerate((-0.62, -0.26, 0.10, 0.44, 0.72)):
            sgn = 1.0 if idx % 2 == 0 else -1.0
            span = 0.74 if idx < 3 else 0.52
            rib = [
                (rx, 0.0, -0.02),
                (rx + 0.06, sgn * span * 0.42, 0.18),
                (rx + 0.12, sgn * span * 0.80, 0.10),
                (rx + 0.16, sgn * span * 1.05, -0.14),
            ]
            b.add_swept_tube(rib, [(0.085, 0.065), (0.075, 0.055), (0.058, 0.044), (0.032, 0.026)], segs=7, slot='trim', cap_slot='edge', smooth=True)
        # Dried fibrous tendon web spanning two ribs
        web = [(-0.56, 0.04), (0.18, 0.02), (0.24, 0.52), (-0.42, 0.48)]
        b.add_extruded_poly(web, 0.055, z0=0.06, face_slot='frame', edge_slot='edge', smooth=True)
    else:
        # Ruptured calcified brood/gland ridge shell with bone hoops & hollow pore cavity
        shell = [
            (-0.86, -0.36), (-0.36, -0.58), (0.30, -0.56), (0.82, -0.24),
            (0.88, 0.18), (0.44, 0.54), (-0.28, 0.56), (-0.82, 0.24),
        ]
        b.add_extruded_poly(
            shell, 0.26, z0=-0.16, face_slot='armor', edge_slot='edge',
            warp_fn=lambda x, y: (-0.12 * (x * x + y * y), 0.18 * (1.0 - 0.65 * (x * x + y * y))),
            smooth=True,
        )
        # Three weathered arched bone hoops clasping the ruptured brood ridge
        for rx in (-0.44, 0.0, 0.42):
            hoop = [
                (rx, -0.54, -0.06),
                (rx, -0.28, 0.24),
                (rx, 0.0, 0.34),
                (rx, 0.28, 0.24),
                (rx, 0.54, -0.06),
            ]
            b.add_swept_tube(hoop, [(0.055, 0.055), (0.078, 0.068), (0.086, 0.072), (0.078, 0.068), (0.055, 0.055)], segs=7, slot='trim', cap_slot='edge', smooth=True)
        # Ruptured inner fibrous gland recess with faint restrained olive-amber spore pore
        b.add_cyl(0.30, 0.22, 0.18, segs=10, loc=(0.14, 0.04, 0.16), rot=(0.18, -0.24, 0.0), slot='frame')
        b.add_cyl(0.14, 0.10, 0.12, segs=8, loc=(0.16, 0.04, 0.22), rot=(0.18, -0.24, 0.0), slot='glow')
    return b.finish(f'chorus_{piece}', mats, 'chorus')


BUILDERS = {
    'voidsworn': _build_voidsworn,
    'hegemony': _build_hegemony,
    'corsair': _build_corsair,
    'ithar': _build_ithar,
    'deathless': _build_deathless,
    'chorus': _build_chorus,
}


# ---------------------------------------------------------------------------
# Strict binary GLB v2 + lossless PNG + faction invariant auditor
# ---------------------------------------------------------------------------
def _decode_png_rgb_bytes(raw: bytes):
    """Minimal stdlib-only PNG decoder returning (w, h, np.uint8[h,w,3]) for audit."""
    import zlib
    if raw[:8] != b'\x89PNG\r\n\x1a\n':
        raise RuntimeError('Not a PNG stream')
    pos = 8
    w = h = bd = ct = 0
    idat = bytearray()
    while pos + 8 <= len(raw):
        ln, tag = struct.unpack_from('>I4s', raw, pos)
        chunk = raw[pos + 8:pos + 8 + ln]
        pos += 12 + ln
        if tag == b'IHDR':
            w, h, bd, ct = struct.unpack_from('>IIBB', chunk, 0)
        elif tag == b'IDAT':
            idat.extend(chunk)
        elif tag == b'IEND':
            break
    if bd != 8 or ct not in (2, 6):
        raise RuntimeError(f'Unsupported PNG format bit_depth={bd} color_type={ct}')
    bpp = 3 if ct == 2 else 4
    stride = w * bpp
    decomp = zlib.decompress(bytes(idat))
    out = np.zeros((h, stride), dtype=np.uint8)
    prev = np.zeros(stride, dtype=np.int16)
    idx = 0
    for y in range(h):
        flt = decomp[idx]
        idx += 1
        row = np.frombuffer(decomp, dtype=np.uint8, count=stride, offset=idx).astype(np.int16)
        idx += stride
        cur = np.zeros(stride, dtype=np.int16)
        if flt == 0:
            cur = row
        elif flt == 1:
            for i in range(stride):
                cur[i] = (row[i] + (cur[i - bpp] if i >= bpp else 0)) & 0xFF
        elif flt == 2:
            cur = (row + prev) & 0xFF
        elif flt == 3:
            for i in range(stride):
                left = cur[i - bpp] if i >= bpp else 0
                cur[i] = (row[i] + ((left + prev[i]) >> 1)) & 0xFF
        elif flt == 4:
            for i in range(stride):
                a = cur[i - bpp] if i >= bpp else 0
                b = prev[i]
                c = prev[i - bpp] if i >= bpp else 0
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                cur[i] = (row[i] + pr) & 0xFF
        else:
            raise RuntimeError(f'Unknown PNG filter {flt}')
        out[y] = cur.astype(np.uint8)
        prev = cur
    img = out.reshape((h, w, bpp))
    return w, h, img[..., :3]


def audit_glb(glb_path: Path, faction: str):
    data = glb_path.read_bytes()
    magic, version, total_len = struct.unpack_from('<4sII', data, 0)
    if magic != b'glTF' or version != 2:
        raise RuntimeError(f'{glb_path}: invalid GLB v2 header ({magic!r}, v{version})')
    json_len, json_type = struct.unpack_from('<II', data, 12)
    if json_type != 0x4E4F534A:
        raise RuntimeError(f'{glb_path}: missing JSON chunk')
    gltf = json.loads(data[20:20 + json_len].decode('utf-8'))
    bin_off = 20 + json_len
    bin_len, bin_type = struct.unpack_from('<II', data, bin_off)
    if bin_type != 0x004E4942:
        raise RuntimeError(f'{glb_path}: missing BIN chunk')
    bin_data = data[bin_off + 8:bin_off + 8 + bin_len]

    images = gltf.get('images', [])
    textures = gltf.get('textures', [])
    bviews = gltf.get('bufferViews', [])
    materials = gltf.get('materials', [])
    meshes = gltf.get('meshes', [])

    if not meshes or not materials:
        raise RuntimeError(f'{glb_path}: empty meshes or materials')

    # Verify every primitive has an authored material
    for mesh in meshes:
        for pi, prim in enumerate(mesh.get('primitives', [])):
            mi = prim.get('material', -1)
            if mi < 0 or mi >= len(materials):
                raise RuntimeError(f'{glb_path}: primitive {pi} missing authored material')

    def img_bytes(img_idx):
        im = images[img_idx]
        bv = bviews[im['bufferView']]
        off = bv.get('byteOffset', 0)
        return im, bin_data[off:off + bv['byteLength']]

    # Verify 100% embedded images are lossless PNGs
    png_count = 0
    for idx in range(len(images)):
        im, raw = img_bytes(idx)
        if im.get('mimeType') != 'image/png' or not raw.startswith(b'\x89PNG\r\n\x1a\n'):
            raise RuntimeError(f'{glb_path}: image[{idx}] {im.get("name")} is not lossless PNG (mime={im.get("mimeType")})')
        png_count += 1

    # Faction material invariants
    max_metal_seen = 0.0
    for mat in materials:
        mname = mat.get('name', '')
        pbr = mat.get('pbrMetallicRoughness', {})
        mf = float(pbr.get('metallicFactor', 1.0))
        orm_ref = pbr.get('metallicRoughnessTexture')
        if orm_ref is not None:
            _, raw_orm = img_bytes(textures[orm_ref['index']]['source'])
            _, _, rgb_orm = _decode_png_rgb_bytes(raw_orm)
            tex_max_metal = float(rgb_orm[..., 2].max()) / 255.0
            eff_metal = mf * tex_max_metal
        else:
            eff_metal = mf
        max_metal_seen = max(max_metal_seen, eff_metal)

        if faction in ('chorus', 'ithar') and (mf > 0.001 or eff_metal > 0.001):
            raise RuntimeError(f'{glb_path}: {faction} material {mname} has non-zero metal (factor={mf:.4f}, eff={eff_metal:.4f})')

        if faction == 'deathless':
            bc_ref = pbr.get('baseColorTexture')
            if bc_ref is not None:
                _, raw_bc = img_bytes(textures[bc_ref['index']]['source'])
                _, _, rgb_bc = _decode_png_rgb_bytes(raw_bc)
                r_m, g_m, b_m = rgb_bc[..., 0].mean(), rgb_bc[..., 1].mean(), rgb_bc[..., 2].mean()
                if g_m >= b_m or g_m > r_m * 0.98:
                    raise RuntimeError(f'{glb_path}: Eclipse {mname} baseColor violates violet-only (mean RGB={r_m:.1f},{g_m:.1f},{b_m:.1f})')
            em_ref = mat.get('emissiveTexture')
            if em_ref is not None:
                _, raw_em = img_bytes(textures[em_ref['index']]['source'])
                _, _, rgb_em = _decode_png_rgb_bytes(raw_em)
                r_m, g_m, b_m = rgb_em[..., 0].mean(), rgb_em[..., 1].mean(), rgb_em[..., 2].mean()
                if b_m <= r_m or b_m <= g_m * 1.4:
                    raise RuntimeError(f'{glb_path}: Eclipse {mname} emission violates violet-only (mean RGB={r_m:.1f},{g_m:.1f},{b_m:.1f})')

    return dict(bytes=len(data), png_images=png_count, materials=len(materials), max_metallic=round(max_metal_seen, 4))


def export_piece(ob, out_path: Path, faction: str):
    out_path.parent.mkdir(parents=True, exist_ok=True)
    me = ob.data
    me.calc_loop_triangles()
    tris = len(me.loop_triangles)
    verts = len(me.vertices)
    radius = max((v.co.length for v in me.vertices), default=0.0)
    if radius > 1.001 or radius < 0.80:
        raise RuntimeError(f'{out_path}: radius {radius:.4f} outside normalized [0.80, 1.001]')

    bpy.ops.object.select_all(action='DESELECT')
    ob.select_set(True)
    bpy.context.view_layer.objects.active = ob
    bpy.ops.export_scene.gltf(
        filepath=str(out_path),
        export_format='GLB',
        use_selection=True,
        export_yup=True,
        export_apply=True,
        export_extras=True,
        export_animations=False,
        export_materials='EXPORT',
        export_vertex_color='NAME',
        export_vertex_color_name='scrap_wear',
        export_all_vertex_colors=False,
        export_image_format='AUTO',
        export_image_add_webp=False,
        export_image_webp_fallback=False,
    )
    audit = audit_glb(out_path, faction)
    return dict(
        name=out_path.stem,
        path=out_path.relative_to(OUT_ROOT).as_posix(),
        triangles=tris,
        vertices=verts,
        radius=round(float(radius), 4),
        bytes=audit['bytes'],
        png_images=audit['png_images'],
        materials=audit['materials'],
        max_metallic=audit['max_metallic'],
    )


def main():
    argv = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else []
    ap = argparse.ArgumentParser()
    ap.add_argument('--factions', default='all', help='Comma-separated factions or "all"')
    args = ap.parse_args(argv)

    targets = FACTIONS if args.factions == 'all' else tuple(f.strip() for f in args.factions.split(',') if f.strip())
    manifest = {
        'issue': 1362,
        'source': 'tools/blender/vfx/build_debris_scraps_1362.py',
        'pieces_per_faction': list(PIECES),
        'factions': {},
    }

    with tempfile.TemporaryDirectory(prefix='debris_scraps_1362_') as td:
        tmp_dir = Path(td)
        for faction in targets:
            bpy.ops.wm.read_factory_settings(use_empty=True)
            force_cpu_only()
            mats = _build_materials_for_faction(faction, tmp_dir)
            fac_rows = []
            for piece in PIECES:
                ob = BUILDERS[faction](piece, mats)
                out_path = OUT_ROOT / faction / f'{piece}.glb'
                row = export_piece(ob, out_path, faction)
                fac_rows.append(row)
                print(
                    f'[debris_1362] {faction:10s} {piece:15s} tris={row["triangles"]:4d} '
                    f'verts={row["vertices"]:4d} r={row["radius"]:.3f} '
                    f'size={row["bytes"]/1024.0:6.1f}KiB pngs={row["png_images"]:2d} '
                    f'max_metal={row["max_metallic"]:.3f}',
                    flush=True,
                )
                bpy.data.objects.remove(ob, do_unlink=True)
            manifest['factions'][faction] = fac_rows

    man_path = OUT_ROOT / 'faction_scraps.json'
    man_path.write_text(json.dumps(manifest, indent=2) + '\n', encoding='utf-8')
    total_bytes = sum(r['bytes'] for rows in manifest['factions'].values() for r in rows)
    total_glbs = sum(len(rows) for rows in manifest['factions'].values())
    print(f'[debris_1362] PASS: exported {total_glbs} faction scrap GLBs ({total_bytes / 1024.0:.1f} KiB total) -> {man_path}', flush=True)


if __name__ == '__main__':
    main()
