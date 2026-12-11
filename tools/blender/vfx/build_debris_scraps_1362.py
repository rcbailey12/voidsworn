"""Pure-CPU Blender 4.5 generator for Issue #1362 faction debris-hex wreck scraps.

Builds 3 distinct torn hull/part-kit scrap GLBs per faction across all 6 factions
(18 GLBs total) under godot/world/wreckage/<faction>/<piece>.glb by directly importing
and invoking the real faction ship part kits and paint stacks in tools/blender/kits/:
  - voidsworn  (Sunward Crusade):     voidsworn/parts.py + voidsworn/stack.py
  - hegemony   (Meridian Directorate): hegemony/parts.py + hegemony/stack.py
  - corsair    (Ashfall Hullbreakers): hullbreakers/parts.py + plating.py + stack.py
  - ithar      (The Glasswrights):     ithar/parts.py + ithar/stack.py (metal=0.0, raw ORM blue=0, zero soot)
  - deathless  (Eclipse):              eclipse/parts.py + eclipse/stack.py (strictly violet-only R372)
  - chorus     (The Chorus):           chorus/parts.py + chorus/stack.py (metal=0.0, raw ORM blue=0, zero soot)

Every map (albedo, ORM, normal) is baked on CPU as a 192x192 lossless PNG
and embedded directly in each GLB, verified by a strict binary GLB v2 + PNG magic-byte +
watertightness + triangle budget (<= 600 tris) + raw ORM blue + per-texel Eclipse audit.
Strictly CPU-only (compute_device_type='NONE', scene.cycles.device='CPU', never GPU).

Usage:
  $env:PC_GPU_MODE='none'
  blender.exe -b --threads 4 --python-exit-code 1 -P tools/blender/vfx/build_debris_scraps_1362.py
"""

import argparse
import collections
import importlib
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
R209 = REPO / 'tools' / 'blender' / 'r209'
OUT_ROOT = REPO / 'godot' / 'world' / 'wreckage'

for _p in (str(KITS), str(KITS / 'shared'), str(R209)):
    if _p not in sys.path:
        sys.path.insert(0, _p)

TEX_RES = 192
TILE_WORLD = 0.78
TARGET_RADIUS = 0.98
MAX_TRIS = 600

FACTIONS = ('voidsworn', 'hegemony', 'corsair', 'ithar', 'deathless', 'chorus')
PIECES = ('armor_plate', 'rib_frame', 'conduit_module')

KIT_DIR_NAME = {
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


def _srgb255_to_lin(rgb):
    return tuple((float(c) / 255.0) ** 2.2 for c in rgb[:3])


def _scale_rgb(rgb, factor, lo=0.0, hi=1.0):
    return tuple(max(lo, min(hi, float(c) * factor)) for c in rgb[:3])


def _blend_rgb(a, b, t):
    return tuple(float(a[i]) * (1.0 - t) + float(b[i]) * t for i in range(3))


def _clamp_violet_rgb(rgb):
    """Enforce R372 Eclipse violet-only invariant (B > R > G, zero gold/orange/green)."""
    r, g, b = float(rgb[0]), float(rgb[1]), float(rgb[2])
    r = max(r, 0.022)
    g = min(g, r * 0.76)
    b = max(b, max(r * 1.42, g * 1.85))
    return (min(r, 0.98), min(g, 0.98), min(b, 0.98))


def _load_kit_modules(faction: str):
    """Import real faction ship kit geometry and paint stack modules from tools/blender/kits/."""
    kdir = KIT_DIR_NAME[faction]
    parts_mod = importlib.import_module(f'{kdir}.parts')
    stack_mod = importlib.import_module(f'{kdir}.stack')
    plating_mod = importlib.import_module(f'{kdir}.plating') if faction == 'corsair' else None
    return parts_mod, stack_mod, plating_mod


def _derive_faction_zones(faction: str, stack_mod):
    """Derive scrap PBR zone configs directly from the faction's real tools/blender/kits/<kit>/stack.py."""
    if faction == 'voidsworn':
        Z = stack_mod.ZONES
        C = stack_mod.CONCEPT
        wear_hi = _srgb255_to_lin(C['wear'][1])
        bronze_lo = _srgb255_to_lin(C['bronze'][0])
        bronze_hi = _srgb255_to_lin(C['bronze'][1])
        zones = {
            'armor': dict(
                style='forged_iron',
                lo=_scale_rgb(Z['siron']['lo'], 1.85),
                hi=_scale_rgb(Z['siron']['hi'], 1.55),
                accent=wear_hi,
                rough=float(Z['siron']['rough']) + 0.12,
                metal=float(Z['siron']['metal']),
                soot=0.45,
                stack_ref='ZONES.siron + CONCEPT.wear',
            ),
            'frame': dict(
                style='forged_iron',
                lo=_scale_rgb(Z['siron2']['lo'], 2.40),
                hi=_scale_rgb(Z['siron2']['hi'], 1.55),
                accent=_scale_rgb(wear_hi, 0.78),
                rough=float(Z['siron2']['rough']),
                metal=max(0.65, float(Z['siron']['metal']) + 0.15),
                soot=0.52,
                stack_ref='ZONES.siron2',
            ),
            'trim': dict(
                style='forged_iron',
                lo=_scale_rgb(bronze_lo, 2.10),
                hi=_scale_rgb(bronze_hi, 1.05),
                accent=_scale_rgb(bronze_hi, 1.25),
                rough=float(Z['sbronze']['rough']),
                metal=float(Z['sbronze']['metal']),
                soot=0.20,
                stack_ref='ZONES.sbronze + CONCEPT.bronze',
            ),
            'edge': dict(
                style='forged_iron',
                lo=_scale_rgb(Z['sworn']['lo'], 3.20),
                hi=_scale_rgb(wear_hi, 1.45),
                accent=_scale_rgb(wear_hi, 1.80),
                rough=float(Z['sworn']['rough']) + 0.10,
                metal=float(Z['sworn']['metal']),
                soot=0.14,
                stack_ref='ZONES.sworn + CONCEPT.wear',
            ),
        }
    elif faction == 'hegemony':
        Z = stack_mod.ZONES
        C = stack_mod.CONCEPT
        cap_lin = _srgb255_to_lin(stack_mod.CAP)
        hull_lo = _srgb255_to_lin(C['hull'][0])
        hull_hi = _srgb255_to_lin(C['hull'][1])
        shade_lo = _srgb255_to_lin(C['hull_shade'][0])
        shade_hi = _srgb255_to_lin(C['hull_shade'][1])
        trim_lo = _srgb255_to_lin(C['trim'][0])
        trim_hi = _srgb255_to_lin(C['trim'][1])
        zones = {
            'armor': dict(
                style='machined_panel',
                lo=_blend_rgb(Z['hgrey']['lo'], hull_lo, 0.25),
                hi=_blend_rgb(Z['hgrey']['hi'], hull_hi, 0.65),
                accent=cap_lin,
                rough=float(Z['hgrey']['rough']) + 0.08,
                metal=float(Z['hgrey']['metal']),
                soot=0.18,
                stack_ref='ZONES.hgrey + CONCEPT.hull + CAP',
            ),
            'frame': dict(
                style='machined_panel',
                lo=_scale_rgb(shade_lo, 2.20),
                hi=_scale_rgb(shade_hi, 1.50),
                accent=trim_lo,
                rough=float(Z['hgrey2']['rough']),
                metal=float(Z['hgrey2']['metal']) + 0.14,
                soot=0.22,
                stack_ref='ZONES.hgrey2 + CONCEPT.hull_shade',
            ),
            'trim': dict(
                style='machined_panel',
                lo=_scale_rgb(trim_lo, 1.80),
                hi=_scale_rgb(trim_hi, 1.15),
                accent=_scale_rgb(cap_lin, 1.35),
                rough=float(Z['htrim']['rough']),
                metal=float(Z['htrim']['metal']),
                soot=0.08,
                stack_ref='ZONES.htrim + CONCEPT.trim + CAP',
            ),
            'edge': dict(
                style='machined_panel',
                lo=_scale_rgb(trim_hi, 1.15),
                hi=_scale_rgb(cap_lin, 1.75),
                accent=_scale_rgb(cap_lin, 2.15),
                rough=float(Z['hmetal']['rough']),
                metal=float(Z['hmetal']['metal']),
                soot=0.06,
                stack_ref='ZONES.hmetal + CAP',
            ),
        }
    elif faction == 'corsair':
        Z = stack_mod.ZONES
        C = stack_mod.CONCEPT
        rust_hi = _srgb255_to_lin(C['rust'][1])
        blood_hi = _srgb255_to_lin(C['blood'][1])
        bare_lo = _srgb255_to_lin(C['bare'][0])
        bare_hi = _srgb255_to_lin(C['bare'][1])
        steel_hi = _srgb255_to_lin(C['steel'][1])
        zones = {
            'armor': dict(
                style='salvage_quilt',
                lo=_scale_rgb(Z['soot']['hi'], 1.60),
                hi=_blend_rgb(rust_hi, blood_hi, 0.45),
                accent=_scale_rgb(rust_hi, 1.35),
                rough=float(Z['rust']['rough']),
                metal=float(Z['soot']['metal']) + 0.04,
                soot=0.68,
                stack_ref='ZONES.soot + ZONES.rust + CONCEPT.blood',
            ),
            'frame': dict(
                style='salvage_quilt',
                lo=_scale_rgb(Z['soot2']['hi'], 2.10),
                hi=_scale_rgb(steel_hi, 1.65),
                accent=rust_hi,
                rough=float(Z['iron']['rough']) + 0.16,
                metal=float(Z['iron']['metal']) - 0.10,
                soot=0.65,
                stack_ref='ZONES.iron + ZONES.soot2 + CONCEPT.steel',
            ),
            'trim': dict(
                style='salvage_quilt',
                lo=_scale_rgb(steel_hi, 2.00),
                hi=_scale_rgb(bare_lo, 0.90),
                accent=rust_hi,
                rough=float(Z['steel']['rough']),
                metal=float(Z['steel']['metal']),
                soot=0.42,
                stack_ref='ZONES.steel + ZONES.slit_frame + CONCEPT.bare',
            ),
            'edge': dict(
                style='salvage_quilt',
                lo=_scale_rgb(bare_lo, 0.92),
                hi=_scale_rgb(bare_hi, 0.85),
                accent=rust_hi,
                rough=0.42,
                metal=0.84,
                soot=0.26,
                stack_ref='CONCEPT.bare + CONCEPT.scrape',
            ),
        }
    elif faction == 'ithar':
        # Glasswrights: STRICTLY metal=0.0, raw ORM blue=0, ZERO soot!
        L = stack_mod.LOOK['pearl']
        T = stack_mod.TONES
        pearl_hi = L['tones'][0]
        pearl_lo = L['tones'][3]
        pearl_iris = L['iris'][3]
        mosaic_pal = [
            _blend_rgb(T['amber'][0], T['amber'][1], 0.55),
            _blend_rgb(T['blue'][0], T['blue'][1], 0.65),
            _blend_rgb(T['green'][0], T['green'][1], 0.60),
            _blend_rgb(T['violet'][0], T['violet'][1], 0.60),
        ]
        zones = {
            'armor': dict(
                style='pearl_nacre',
                lo=_scale_rgb(pearl_lo, 0.82),
                hi=_scale_rgb(pearl_hi, 0.92),
                accent=pearl_iris,
                rough=0.16,
                metal=0.0,
                soot=0.0,
                stack_ref='LOOK.pearl.tones + LOOK.pearl.iris',
            ),
            'frame': dict(
                style='crystal_facet',
                lo=_scale_rgb(pearl_lo, 0.24),
                hi=_scale_rgb(pearl_iris, 0.42),
                accent=_scale_rgb(pearl_hi, 0.68),
                rough=0.20,
                metal=0.0,
                soot=0.0,
                stack_ref='LOOK.pearl + CONCEPT.pearl',
            ),
            'trim': dict(
                style='crystal_facet',
                lo=T['amber'][0],
                hi=T['amber'][1],
                accent=pearl_hi,
                rough=0.14,
                metal=0.0,
                soot=0.0,
                mosaic=True,
                mosaic_pal=mosaic_pal,
                stack_ref='TONES.amber/blue/green/violet + PANEL',
            ),
            'edge': dict(
                style='crystal_facet',
                lo=_blend_rgb(pearl_lo, pearl_iris, 0.45),
                hi=pearl_hi,
                accent=_blend_rgb(pearl_hi, (0.94, 0.96, 1.0), 0.55),
                rough=0.10,
                metal=0.0,
                soot=0.0,
                stack_ref='LOOK.pearl.tones[0] + LOOK.pearl.iris[3]',
            ),
        }
    elif faction == 'deathless':
        # Eclipse: STRICTLY violet-only R372 on every single texel (B > R > G, zero gold/orange/green)!
        Z = stack_mod.ZONES
        C = stack_mod.CONCEPT
        v_lo = _srgb255_to_lin(C['violet'][0])
        v_hi = _srgb255_to_lin(C['violet'][1])
        lilac_hi = _srgb255_to_lin(C['lilac'][1])
        bare_hi = _srgb255_to_lin(C['bare'][1])
        shade2_hi = _srgb255_to_lin(C['shade2'][1])
        zones = {
            'armor': dict(
                style='obsidian_violet',
                lo=_clamp_violet_rgb(_scale_rgb(shade2_hi, 2.80)),
                hi=_clamp_violet_rgb(_scale_rgb(v_hi, 2.40)),
                accent=_clamp_violet_rgb(_scale_rgb(lilac_hi, 3.20)),
                rough=float(Z['shade2']['rough']),
                metal=float(Z['shade2']['metal']),
                soot=0.0,
                stack_ref='ZONES.shade2 + CONCEPT.violet + CONCEPT.lilac',
            ),
            'frame': dict(
                style='obsidian_violet',
                lo=_clamp_violet_rgb(_scale_rgb(v_lo, 2.60)),
                hi=_clamp_violet_rgb(_scale_rgb(v_hi, 1.80)),
                accent=_clamp_violet_rgb(_scale_rgb(lilac_hi, 2.40)),
                rough=float(Z['shade']['rough']) + 0.04,
                metal=float(Z['violet']['metal']),
                soot=0.0,
                stack_ref='ZONES.shade + ZONES.violet',
            ),
            'trim': dict(
                style='obsidian_violet',
                lo=_clamp_violet_rgb(_scale_rgb(lilac_hi, 1.90)),
                hi=_clamp_violet_rgb(_scale_rgb(bare_hi, 0.88)),
                accent=_clamp_violet_rgb(_scale_rgb(bare_hi, 1.15)),
                rough=float(Z['gunv']['rough']) - 0.08,
                metal=float(Z['gunv']['metal']),
                soot=0.0,
                stack_ref='ZONES.gunv + CONCEPT.lilac + CONCEPT.bare',
            ),
            'edge': dict(
                style='obsidian_violet',
                lo=_clamp_violet_rgb(_scale_rgb(lilac_hi, 2.60)),
                hi=_clamp_violet_rgb(_scale_rgb(bare_hi, 1.05)),
                accent=_clamp_violet_rgb(_scale_rgb(bare_hi, 1.35)),
                rough=0.32,
                metal=0.42,
                soot=0.0,
                stack_ref='CONCEPT.bare + CONCEPT.lilac',
            ),
        }
    elif faction == 'chorus':
        # Chorus: STRICTLY metal=0.0, raw ORM blue=0, ZERO soot!
        Z = stack_mod.ZONES
        car_hi, car_lo, car_r = Z['carapace']
        chi_hi, chi_lo, chi_r = Z['chitin']
        hide_hi, hide_lo, hide_r = Z['hide']
        bone_hi, bone_lo, bone_r = Z['bone']
        scar_hi, scar_lo, scar_r = Z['scar']
        zones = {
            'armor': dict(
                style='carapace',
                lo=_blend_rgb(car_lo, chi_lo, 0.45),
                hi=_blend_rgb(car_hi, chi_hi, 0.45),
                accent=_scale_rgb(car_hi, 1.30),
                rough=max(0.64, float(car_r) + 0.12),
                metal=0.0,
                soot=0.0,
                stack_ref='ZONES.carapace + ZONES.chitin',
            ),
            'frame': dict(
                style='dry_hide',
                lo=_scale_rgb(hide_lo, 2.20),
                hi=_scale_rgb(hide_hi, 1.85),
                accent=_scale_rgb(scar_lo, 2.00),
                rough=0.80,
                metal=0.0,
                soot=0.0,
                stack_ref='ZONES.hide + ZONES.flesh',
            ),
            'trim': dict(
                style='dry_bone',
                lo=_scale_rgb(bone_lo, 0.85),
                hi=_scale_rgb(bone_hi, 0.82),
                accent=_scale_rgb(bone_hi, 0.94),
                rough=max(0.64, float(bone_r) + 0.06),
                metal=0.0,
                soot=0.0,
                stack_ref='ZONES.bone',
            ),
            'edge': dict(
                style='carapace',
                lo=_blend_rgb(scar_lo, bone_lo, 0.70),
                hi=bone_hi,
                accent=_blend_rgb(scar_hi, bone_hi, 0.80),
                rough=0.74,
                metal=0.0,
                soot=0.0,
                stack_ref='ZONES.scar + ZONES.bone',
            ),
        }
    else:
        raise ValueError(f'Unknown faction {faction}')
    # Retain the kit's sockets, lenses and ducts as inert, recessed structure.
    # Glass lenses frost over, gland tissue dries and metal housings blacken.
    source = zones['edge' if faction == 'ithar' else 'frame']
    zones['socket'] = {**source, 'stack_ref': source['stack_ref'] + ' (unpowered)'}
    return zones


# ---------------------------------------------------------------------------
# Periodic seamless procedural PBR synthesis (pure CPU NumPy)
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


def _save_png(arr_rgba, path: Path, is_srgb: bool):
    """Write a strictly lossless 8-bit PNG via Blender's image saver."""
    n = arr_rgba.shape[0]
    im = bpy.data.images.new(path.stem, width=n, height=n, alpha=False, float_buffer=False)
    im.colorspace_settings.name = 'sRGB' if is_srgb else 'Non-Color'
    data = np.ascontiguousarray(np.clip(arr_rgba, 0.0, 1.0), dtype=np.float32)
    if is_srgb:
        # Blender byte images take encoded samples. Keep dark linear steel and
        # obsidian above the 8-bit black floor without lifting ORM or normals.
        rgb = data[..., :3]
        rgb[:] = np.where(rgb <= 0.0031308, 12.92 * rgb, 1.055 * rgb ** (1.0 / 2.4) - 0.055)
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


def _synth_zone(zname, cfg, seed, tmp_dir: Path, faction: str):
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
        metal = np.zeros_like(rough)

    elif style == 'crystal_facet':
        d1, ed, chash, ctx, cty = _periodic_voronoi(n, 28, seed=seed + 19)
        cleave = np.clip(1.0 - ed / 0.018, 0.0, 1.0)
        facet_h = (ctx * np.sin(xx * math.tau) + cty * np.cos(yy * math.tau)) * 0.0026 + chash * 0.0024
        h = facet_h - cleave * 0.0028 + fine * 0.0005
        if cfg.get('mosaic'):
            pal = np.array(cfg['mosaic_pal'], dtype=np.float32)
            idx = np.clip((chash * float(len(pal))).astype(np.int32), 0, len(pal) - 1)
            cell_col = pal[idx]
            rgb = cell_col * (0.68 + 0.32 * (1.0 - d1 * 3.5))[..., None]
            rgb = _mix_rgb(rgb, (0.14, 0.17, 0.22), cleave * 0.78)
        else:
            rgb = _mix_rgb(lo, hi, np.clip(0.25 + chash * 0.55 + ctx * 0.18, 0.0, 1.0))
            rgb = _mix_rgb(rgb, accent, cleave * 0.52)
        ao = np.clip(0.94 - cleave * 0.16, 0.72, 1.0)
        rough = np.clip(base_rough + cleave * 0.14 + chash * 0.05, 0.06, 0.32)
        metal = np.zeros_like(rough)

    elif style == 'obsidian_violet':
        hone = _periodic_fbm(xx, yy, seed=seed + 23, freqs=(6, 16, 36), aniso=(0.25, 2.0))
        d1, ed, chash, _, _ = _periodic_voronoi(n, 16, seed=seed + 29)
        step_line = np.clip(1.0 - ed / 0.016, 0.0, 1.0)
        h = hone * 0.0012 - step_line * 0.0022 + fine * 0.0006
        t = np.clip(0.45 + macro * 0.28 + hone * 0.22 + chash * 0.12, 0.0, 1.0)
        rgb = _mix_rgb(lo, hi, t)
        rgb = _mix_rgb(rgb, accent, step_line * 0.38)
        # Hard per-texel R372 violet-only clamp (strictly B > R > G everywhere after 8-bit sRGB quantization)
        rgb[..., 0] = np.maximum(rgb[..., 0], 0.020)
        rgb[..., 1] = np.minimum(rgb[..., 1], rgb[..., 0] * 0.74)
        rgb[..., 2] = np.maximum(rgb[..., 2], np.maximum(rgb[..., 0] * 1.48, rgb[..., 1] * 1.95))
        ao = np.clip(0.92 - step_line * 0.20, 0.58, 1.0)
        rough = np.clip(base_rough + step_line * 0.10 + fine * 0.05, 0.20, 0.60)
        metal = np.clip(base_metal + step_line * 0.08, 0.0, 1.0)

    elif style in ('carapace', 'dry_bone', 'dry_hide'):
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
        metal = np.zeros_like(rough)

    else:
        raise ValueError(f'Unknown style {style}')

    slot = zname.rsplit('_', 1)[-1]
    if faction in ('chorus', 'ithar'):
        metal = np.zeros_like(rough)
        if faction == 'ithar':
            # Retain mosaic shards in the dark brass-coloured leading.
            if slot == 'trim':
                rgb = _mix_rgb(rgb * 0.58, (0.105, 0.078, 0.044), 0.52)
            rough = np.maximum(rough, 0.38 + 0.14 * fine)
        else:
            rgb = _mix_rgb(rgb, (0.63, 0.55, 0.42), 0.28 if slot in ('edge', 'trim') else 0.10)
    elif faction == 'deathless':
        rgb *= 0.72 if slot == 'edge' else 0.46
        rough = np.maximum(rough, 0.54 + 0.12 * macro)
    else:
        # Thin scuffed steel breaks through matte ash on the faces of the tears.
        if slot == 'edge':
            bright = np.clip(0.55 + macro * 1.6 + fine * 0.54, 0.0, 1.0)
            rgb = _mix_rgb((0.023, 0.027, 0.033), rgb * 0.32 + (0.28, 0.32, 0.36), bright)
            metal = 0.09 + bright * 0.80
            rough = 0.88 - bright * 0.51
        else:
            ash = np.clip(0.22 - macro * 0.66 + fine * 0.15, 0.0, 0.82)
            rgb = _mix_rgb(rgb, (0.018, 0.022, 0.029), ash)
            rough = np.maximum(rough, 0.44 + ash * 0.54)
            metal *= 1.0 - ash * 0.85
    if slot == 'socket':
        rgb *= 0.66 if faction in ('chorus', 'ithar') else 0.32
        rough = np.maximum(rough, 0.76)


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

    return dict(albedo=p_alb, orm=p_orm, normal=p_nrm)


def _build_materials_for_faction(faction: str, stack_mod, tmp_dir: Path):
    fdir = tmp_dir / faction
    fdir.mkdir(parents=True, exist_ok=True)
    gltf_grp = bpy.data.node_groups.get('glTF Material Output')
    if gltf_grp is None:
        gltf_grp = bpy.data.node_groups.new('glTF Material Output', 'ShaderNodeTree')
        gltf_grp.interface.new_socket(name='Occlusion', in_out='INPUT', socket_type='NodeSocketFloat')

    zones = _derive_faction_zones(faction, stack_mod)
    mats = {}
    stack_refs = {}
    for slot_i, (slot, cfg) in enumerate(zones.items()):
        zname = f'scrap_{faction}_{slot}'
        stack_refs[slot] = cfg['stack_ref']
        paths = _synth_zone(zname, cfg, seed=FACTIONS.index(faction) * 41 + slot_i * 7, tmp_dir=fdir, faction=faction)

        m = bpy.data.materials.new(zname)
        m.use_nodes = True
        m.use_backface_culling = False
        m['authored_look'] = 1
        m['paint_stack'] = KIT_DIR_NAME[faction]
        m['stack_zone'] = cfg['stack_ref']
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

        # Always wire ORM Blue -> Metallic so Blender packs our exact lossless ORM PNG
        # (including raw blue = 0 on every texel for Chorus and Glasswrights).
        # _patch_zero_metallic_factor() then pins metallicFactor = 0.0 explicitly in GLB JSON too.
        sep = nt.nodes.new('ShaderNodeSeparateColor')
        nt.links.new(t_orm.outputs['Color'], sep.inputs['Color'])
        nt.links.new(sep.outputs['Green'], bs.inputs['Roughness'])
        nt.links.new(sep.outputs['Blue'], bs.inputs['Metallic'])

        occ = nt.nodes.new('ShaderNodeGroup')
        occ.node_tree = gltf_grp
        nt.links.new(sep.outputs['Red'], occ.inputs['Occlusion'])

        nmap = nt.nodes.new('ShaderNodeNormalMap')
        nmap.inputs['Strength'].default_value = 0.95
        nt.links.new(t_nrm.outputs['Color'], nmap.inputs['Color'])
        nt.links.new(nmap.outputs['Normal'], bs.inputs['Normal'])

        mats[slot] = m
    return mats, stack_refs


# ---------------------------------------------------------------------------
# Kit-sourced watertight bmesh assembler & shear/fracture pipeline
# ---------------------------------------------------------------------------
def _make_xform(loc=(0.0, 0.0, 0.0), rot=(0.0, 0.0, 0.0), scale=(1.0, 1.0, 1.0)):
    if isinstance(scale, (int, float)):
        sx = sy = sz = float(scale)
    else:
        sx, sy, sz = float(scale[0]), float(scale[1]), float(scale[2])
    return Matrix.Translation(loc) @ Euler(rot, 'XYZ').to_matrix().to_4x4() @ Matrix.Diagonal((sx, sy, sz, 1.0))


def _signed_shells(points, triangles, edge_faces):
    """Traverse shared edges, never joining separate shells at a touching vertex."""
    neighbours = [[] for _ in triangles]
    for faces in edge_faces:
        if len(faces) != 2:
            raise RuntimeError('Expected a closed two-manifold scrap shell')
        a, b = faces
        neighbours[a].append(b)
        neighbours[b].append(a)
    seen = set()
    for start in range(len(triangles)):
        if start in seen:
            continue
        shell = [start]
        seen.add(start)
        for face in shell:
            for other in neighbours[face]:
                if other not in seen:
                    seen.add(other)
                    shell.append(other)
        # Use a local origin to keep small off-centre fragments accurate.
        xyz = points[triangles[shell]]
        a, b, c = (xyz - xyz[0, 0]).transpose(1, 0, 2)
        yield shell, np.sum(a * np.cross(b, c)) / 6.0


def _orient_closed_shells(bm):
    bm.verts.index_update()
    bm.faces.index_update()
    faces = list(bm.faces)
    points = np.array([tuple(v.co) for v in bm.verts], dtype=np.float64)
    triangles = np.array([[v.index for v in f.verts] for f in faces])
    edge_faces = ([f.index for f in edge.link_faces] for edge in bm.edges)
    for shell, volume in _signed_shells(points, triangles, edge_faces):
        if volume < 0:
            bmesh.ops.reverse_faces(bm, faces=[faces[i] for i in shell])
    bm.normal_update()


def _bmesh_welded_topology(bm: bmesh.types.BMesh, scales=(1e6, 1e5, 1e4)):
    """Check closed 2-manifoldness across multiple position-welding tolerances on triangulated bmesh."""
    verts = list(bm.verts)
    coords = {v: (float(v.co.x), float(v.co.y), float(v.co.z)) for v in verts}
    tris = []
    for f in bm.faces:
        fv = list(f.verts)
        if len(fv) < 3:
            return (1, 0, 1)
        for i in range(1, len(fv) - 1):
            tris.append((fv[0], fv[i], fv[i + 1]))
    if not tris:
        return (1, 0, 0)
    worst_open = 0
    worst_nm = 0
    worst_degen = 0
    for sc in scales:
        keys = {v: (int(round(c[0] * sc)), int(round(c[1] * sc)), int(round(c[2] * sc))) for v, c in coords.items()}
        ec = collections.Counter()
        degen = 0
        for a, b, c in tris:
            ka, kb, kc = keys[a], keys[b], keys[c]
            if ka == kb or kb == kc or kc == ka:
                degen += 1
                continue
            for u, v in ((ka, kb), (kb, kc), (kc, ka)):
                e = (u, v) if u < v else (v, u)
                ec[e] += 1
        op = sum(1 for n in ec.values() if n == 1)
        nm = sum(1 for n in ec.values() if n > 2)
        worst_open = max(worst_open, op)
        worst_nm = max(worst_nm, nm)
        worst_degen = max(worst_degen, degen)
    return (worst_open, worst_nm, worst_degen)


def _close_bmesh_subpart(bm: bmesh.types.BMesh, edge_mi: int, weld_dist: float = 1e-4):
    """Weld close verts, fill any open boundary loops, and orient normals outward."""
    if len(bm.verts) == 0:
        return
    bmesh.ops.remove_doubles(bm, verts=list(bm.verts), dist=weld_dist)
    bmesh.ops.dissolve_degenerate(bm, dist=weld_dist, edges=list(bm.edges))
    open_edges = [e for e in bm.edges if len(e.link_faces) == 1]
    if open_edges:
        res = bmesh.ops.holes_fill(bm, edges=open_edges, sides=64)
        for f in res.get('faces', []):
            if f.is_valid:
                f.material_index = edge_mi
                f.smooth = False
    open_edges = [e for e in bm.edges if len(e.link_faces) == 1]
    if open_edges:
        try:
            res = bmesh.ops.edgeloop_fill(bm, edges=open_edges)
            for f in res.get('faces', []):
                if f.is_valid:
                    f.material_index = edge_mi
                    f.smooth = False
        except Exception:
            pass
    bmesh.ops.recalc_face_normals(bm, faces=list(bm.faces))


def _try_decimate_subpart(sub: bmesh.types.BMesh, ratio: float, edge_mi: int):
    """Safely decimate ONE closed 2-manifold subpart; return new bmesh only if strictly 2-manifold & valid."""
    tmp_me = bpy.data.meshes.new('_sub_dec_tmp')
    sub.to_mesh(tmp_me)
    tmp_ob = bpy.data.objects.new('_sub_dec_tmp', tmp_me)
    bpy.context.collection.objects.link(tmp_ob)
    mod = tmp_ob.modifiers.new('DecSub', 'DECIMATE')
    mod.decimate_type = 'COLLAPSE'
    mod.ratio = float(ratio)
    mod.use_collapse_triangulate = True
    bpy.context.view_layer.objects.active = tmp_ob
    bpy.ops.object.select_all(action='DESELECT')
    tmp_ob.select_set(True)
    bpy.ops.object.modifier_apply(modifier=mod.name)
    res_me = tmp_ob.data
    had_invalid = res_me.validate(verbose=False)
    cand = bmesh.new()
    cand.from_mesh(res_me)
    bpy.data.objects.remove(tmp_ob, do_unlink=True)
    bpy.data.meshes.remove(res_me, do_unlink=True)
    if had_invalid or len(cand.faces) < 4:
        cand.free()
        return None
    bmesh.ops.triangulate(cand, faces=list(cand.faces))
    _close_bmesh_subpart(cand, edge_mi, weld_dist=3e-4)
    bmesh.ops.triangulate(cand, faces=list(cand.faces))
    op, nm, deg = _bmesh_welded_topology(cand)
    if op != 0 or nm != 0 or deg != 0 or len(cand.faces) < 4:
        cand.free()
        return None
    return cand


def _separate_subparts(subparts: list, min_gap: float = 6e-4):
    """Ensure no two distinct closed subparts share a vertex within min_gap (prevents welded >2-face edges)."""
    placed_pts = []
    # Golden-direction micro-offsets (all invisible < 3.5 mm on a 2 m scrap, strictly > 1e-4 weld grid)
    dirs = []
    for k in range(1, 33):
        phi = k * 2.399963229728653
        z = 1.0 - (2.0 * k) / 33.0
        r = math.sqrt(max(0.0, 1.0 - z * z))
        dirs.append(Vector((r * math.cos(phi), r * math.sin(phi), z)).normalized())

    for si, sub in enumerate(subparts):
        pts = np.array([[v.co.x, v.co.y, v.co.z] for v in sub.verts], dtype=np.float64)
        if not placed_pts:
            placed_pts.append(pts)
            continue
        other = np.vstack(placed_pts)

        def min_dist_sq(p_arr):
            # Pairwise squared distance against previously placed subpart vertices
            diff = p_arr[:, None, :] - other[None, :, :]
            return float(np.min(np.sum(diff * diff, axis=2)))

        gap_sq = min_gap * min_gap
        if min_dist_sq(pts) < gap_sq:
            best_shift = Vector((0.0, 0.0, 0.0))
            found = False
            for step in (0.0011, 0.0018, 0.0028, 0.0042):
                for d_idx in range(len(dirs)):
                    d = dirs[(si * 5 + d_idx) % len(dirs)]
                    cand_shift = d * step
                    cand_pts = pts + np.array([cand_shift.x, cand_shift.y, cand_shift.z], dtype=np.float64)
                    if min_dist_sq(cand_pts) >= gap_sq:
                        best_shift = cand_shift
                        pts = cand_pts
                        found = True
                        break
                if found:
                    break
            if not found:
                best_shift = dirs[si % len(dirs)] * 0.0065
                pts = pts + np.array([best_shift.x, best_shift.y, best_shift.z], dtype=np.float64)
            for v in sub.verts:
                v.co += best_shift
        placed_pts.append(pts)


def _shear_bmesh_subpart(bm: bmesh.types.BMesh, planes, edge_mi: int):
    """Apply clean fracture cut planes to a closed kit subpart and cap cuts in edge_mi."""
    for p_co, p_no in planes:
        if len(bm.faces) == 0:
            break
        geom = list(bm.verts) + list(bm.edges) + list(bm.faces)
        res = bmesh.ops.bisect_plane(
            bm,
            geom=geom,
            dist=1e-4,
            plane_co=Vector(p_co),
            plane_no=Vector(p_no).normalized(),
            use_snap_center=False,
            clear_outer=True,
            clear_inner=False,
        )
        cut_edges = [g for g in res.get('geom_cut', []) if isinstance(g, bmesh.types.BMEdge) and g.is_valid]
        open_cut = [e for e in cut_edges if len(e.link_faces) == 1]
        if open_cut:
            filled = bmesh.ops.holes_fill(bm, edges=open_cut, sides=64)
            for f in filled.get('faces', []):
                if f.is_valid:
                    f.material_index = edge_mi
                    f.smooth = False
    _close_bmesh_subpart(bm, edge_mi)


class KitScrapAssembler:
    """Assembles torn ship-kit subparts from tools/blender/kits/ into a watertight GLB mesh."""

    def __init__(self, mat_slots=('armor', 'frame', 'trim', 'edge', 'socket')):
        self.slots = list(mat_slots)
        self.slot_idx = {k: i for i, k in enumerate(self.slots)}
        self.subparts = []   # list of standalone closed bmesh objects
        self.builders_used = []

    def record(self, builder_name: str):
        if builder_name not in self.builders_used:
            self.builders_used.append(builder_name)

    def _mi(self, slot: str) -> int:
        return self.slot_idx[slot]

    def add_vf(self, verts, faces, slot='armor', xf=None, smooth=False, shear_planes=()):
        if not verts or not faces:
            return
        bm = bmesh.new()
        mi = self._mi(slot)
        bverts = []
        for p in verts:
            v = Vector(p)
            if xf is not None:
                v = xf @ v
            bverts.append(bm.verts.new(v))
        bm.verts.ensure_lookup_table()
        for fidx in faces:
            # Skip degenerate faces with repeated vertices
            uniq = []
            for idx in fidx:
                bv = bverts[idx]
                if bv not in uniq:
                    uniq.append(bv)
            if len(uniq) < 3:
                continue
            try:
                f = bm.faces.new(uniq)
                f.material_index = mi
                f.smooth = smooth
            except ValueError:
                pass
        if len(bm.faces) == 0:
            bm.free()
            return
        _close_bmesh_subpart(bm, self._mi('edge'))
        if shear_planes:
            _shear_bmesh_subpart(bm, shear_planes, self._mi('edge'))
        if len(bm.faces) > 0:
            self.subparts.append(bm)
        else:
            bm.free()

    def add_part(self, part, mat_map, default_slot='armor', xf=None, smooth=False, shear_planes=()):
        """Import every component of a real kit Part(comps) into watertight subparts."""
        for comp in part.comps:
            slot = mat_map.get(comp['mat'], default_slot)
            self.add_vf(comp['verts'], comp['faces'], slot=slot, xf=xf, smooth=smooth, shear_planes=shear_planes)

    def add_solid_ribbon(self, verts, faces, thickness=0.06, face_slot='armor', edge_slot='edge',
                         xf=None, smooth=True, shear_planes=()):
        """Solidify an open Glasswright Ribbon strip (V, F) into a closed thick prism shard."""
        if not verts or not faces:
            return
        bm = bmesh.new()
        f_mi = self._mi(face_slot)
        e_mi = self._mi(edge_slot)
        bverts = [bm.verts.new((xf @ Vector(p)) if xf is not None else Vector(p)) for p in verts]
        bm.verts.ensure_lookup_table()
        for fidx in faces:
            uniq = []
            for idx in fidx:
                bv = bverts[idx]
                if bv not in uniq:
                    uniq.append(bv)
            if len(uniq) >= 3:
                try:
                    f = bm.faces.new(uniq)
                    f.material_index = f_mi
                    f.smooth = smooth
                except ValueError:
                    pass
        if len(bm.faces) == 0:
            bm.free()
            return
        bmesh.ops.recalc_face_normals(bm, faces=list(bm.faces))
        bm.verts.ensure_lookup_table()
        bm.normal_update()
        # Offset copy along vertex normals to build a clean watertight thickened slab
        orig_verts = list(bm.verts)
        orig_faces = list(bm.faces)
        orig_edges = [e for e in bm.edges if len(e.link_faces) == 1]
        v_map = {}
        half_t = thickness * 0.5
        for v in orig_verts:
            nrm = v.normal.normalized() if v.normal.length > 1e-6 else Vector((0.0, 0.0, 1.0))
            v.co = v.co + nrm * half_t
            v_map[v] = bm.verts.new(v.co - nrm * thickness)
        for f in orig_faces:
            try:
                bf = bm.faces.new([v_map[v] for v in reversed(f.verts)])
                bf.material_index = f_mi
                bf.smooth = smooth
            except ValueError:
                pass
        for e in orig_edges:
            v0, v1 = e.verts[0], e.verts[1]
            try:
                sf = bm.faces.new((v0, v1, v_map[v1], v_map[v0]))
                sf.material_index = e_mi
                sf.smooth = False
            except ValueError:
                pass
        _close_bmesh_subpart(bm, e_mi)
        if shear_planes:
            _shear_bmesh_subpart(bm, shear_planes, e_mi)
        if len(bm.faces) > 0:
            self.subparts.append(bm)
        else:
            bm.free()

    def finish(self, name: str, mats: dict, faction: str):
        edge_mi = self._mi('edge')

        # Deform the assembly together, including fasteners. Break up long,
        # straight shears before triangulation so the ripped outline survives.
        for sub in self.subparts:
            if name.endswith('armor_plate') and faction not in ('ithar', 'chorus'):
                tears = [e for e in sub.edges if e.calc_length() > 0.32
                         and sum(f.material_index == edge_mi for f in e.link_faces) == 1]
                if tears:
                    bmesh.ops.subdivide_edges(sub, edges=tears, cuts=5, use_grid_fill=False)
            for v in sub.verts:
                x, y, z = v.co
                if name.endswith('armor_plate'):
                    if faction not in ('ithar', 'chorus'):
                        v.co.z += 0.58 * max(0.0, x - 0.23) - 0.40 * max(0.0, -y - 0.24)
                        if any(f.material_index == edge_mi for f in v.link_faces):
                            bite = 0.050 * math.sin(35 * (y - x)) + 0.025 * math.sin(21 * y)
                            v.co.x += bite
                            v.co.y += bite * 0.68
                elif name.endswith('rib_frame'):
                    # A torsional buckle through the spine, with a kink at one end.
                    a = x * 0.65
                    v.co.y = y * math.cos(a) - z * math.sin(a)
                    v.co.z = z * math.cos(a) + y * math.sin(a) + 0.38 * max(0.0, x - 0.18)

        # 1. Compute global normalization transform across all subparts before cleaning at final scale
        all_coords = np.array(
            [[v.co.x, v.co.y, v.co.z] for sub in self.subparts for v in sub.verts],
            dtype=np.float64,
        )
        lo = all_coords.min(axis=0)
        hi = all_coords.max(axis=0)
        ctr = Vector((lo + hi) * 0.5)
        max_r = max(((v.co - ctr).length for sub in self.subparts for v in sub.verts), default=1.0)
        sc = TARGET_RADIUS / max(max_r, 1e-6)

        clean_subs = []
        for sub in self.subparts:
            for v in sub.verts:
                v.co = (v.co - ctr) * sc
            bmesh.ops.triangulate(sub, faces=list(sub.faces))
            _close_bmesh_subpart(sub, edge_mi, weld_dist=3e-4)
            bmesh.ops.triangulate(sub, faces=list(sub.faces))
            op, nm, deg = _bmesh_welded_topology(sub)
            if op == 0 and nm == 0 and deg == 0 and len(sub.faces) >= 4:
                clean_subs.append(sub)
            else:
                # Re-try slightly firmer weld on microscopic sheared sliver; drop only zero-thickness slivers
                _close_bmesh_subpart(sub, edge_mi, weld_dist=8e-4)
                bmesh.ops.triangulate(sub, faces=list(sub.faces))
                op, nm, deg = _bmesh_welded_topology(sub)
                if op == 0 and nm == 0 and deg == 0 and len(sub.faces) >= 4:
                    clean_subs.append(sub)
                else:
                    sub.free()
        self.subparts = clean_subs

        # 2. If total triangles exceed MAX_TRIS, safely decimate ONLY large closed 2-manifold subparts individually
        #    (reverting any ratio that causes invalid/open/non-manifold edges) so watertightness is never broken.
        total_tris = sum(len(s.faces) for s in self.subparts)
        if total_tris > MAX_TRIS:
            # Order largest subparts first so organic shells (e.g. Chorus chitin/bone_crest) reduce cleanly
            order = sorted(range(len(self.subparts)), key=lambda i: len(self.subparts[i].faces), reverse=True)
            for si in order:
                if total_tris <= MAX_TRIS - 12:
                    break
                sub = self.subparts[si]
                n_f = len(sub.faces)
                if n_f < 32:
                    continue
                excess = total_tris - (MAX_TRIS - 16)
                want_f = max(24, n_f - excess)
                base_ratio = max(0.22, float(want_f) / float(n_f))
                for mult in (1.0, 1.25, 1.5, 1.75):
                    r_try = min(0.92, base_ratio * mult)
                    cand = _try_decimate_subpart(sub, r_try, edge_mi)
                    if cand is not None and len(cand.faces) < n_f:
                        total_tris -= (n_f - len(cand.faces))
                        sub.free()
                        self.subparts[si] = cand
                        break

        # If still slightly over MAX_TRIS (e.g. many tiny repeated detail subparts), drop smallest duplicate-slot slivers
        if sum(len(s.faces) for s in self.subparts) > MAX_TRIS:
            def sub_vol(bm_s):
                try:
                    return abs(bm_s.calc_volume(signed=True))
                except Exception:
                    return 0.0
            def sub_slot(bm_s):
                return bm_s.faces[0].material_index if len(bm_s.faces) else 0
            while sum(len(s.faces) for s in self.subparts) > MAX_TRIS and len(self.subparts) > 2:
                slot_counts = collections.Counter(sub_slot(s) for s in self.subparts)
                removable = [i for i, s in enumerate(self.subparts) if slot_counts[sub_slot(s)] > 1]
                if not removable:
                    break
                drop_i = min(removable, key=lambda i: (sub_vol(self.subparts[i]), len(self.subparts[i].faces)))
                self.subparts[drop_i].free()
                self.subparts.pop(drop_i)

        # 3. Guarantee strict inter-subpart vertex separation (> 6e-4 >> 1e-4 weld tolerance)
        _separate_subparts(self.subparts, min_gap=6e-4)

        # Re-clamp radius gently if micro-separation nudged outer vertex slightly past TARGET_RADIUS
        max_r = max((v.co.length for sub in self.subparts for v in sub.verts), default=1.0)
        if max_r > 0.992:
            sc2 = TARGET_RADIUS / max_r
            for sub in self.subparts:
                for v in sub.verts:
                    v.co *= sc2

        # 4. Merge disjoint closed 2-manifold subparts into master WITHOUT cross-subpart welding
        master = bmesh.new()
        for sub in self.subparts:
            v_map = {}
            for v in sub.verts:
                v_map[v] = master.verts.new(v.co)
            for f in sub.faces:
                nf = master.faces.new([v_map[v] for v in f.verts])
                nf.material_index = f.material_index
                nf.smooth = f.smooth
            sub.free()
        self.subparts.clear()

        bmesh.ops.recalc_face_normals(master, faces=list(master.faces))
        _orient_closed_shells(master)

        # Box-projected UVs scaled to TILE_WORLD
        uv_layer = master.loops.layers.uv.verify()
        for f in master.faces:
            nx, ny, nz = abs(f.normal.x), abs(f.normal.y), abs(f.normal.z)
            for loop in f.loops:
                p = loop.vert.co
                if nz >= nx and nz >= ny:
                    u, v = p.x / TILE_WORLD, p.y / TILE_WORLD
                elif nx >= ny and nx >= nz:
                    u, v = p.y / TILE_WORLD, p.z / TILE_WORLD
                else:
                    u, v = p.x / TILE_WORLD, p.z / TILE_WORLD
                loop[uv_layer].uv = (u, v)

        me = bpy.data.meshes.new(name)
        master.to_mesh(me)
        master.free()
        had_invalid = me.validate(verbose=False)
        me.update()
        if had_invalid:
            raise RuntimeError(f'{name}: Blender mesh validation modified/deleted invalid geometry')

        for slot in self.slots:
            me.materials.append(mats[slot])

        # Strip unused material slots while remapping polygon material_index cleanly
        used_indices = sorted({p.material_index for p in me.polygons})
        if len(used_indices) < len(me.materials):
            remap = {old_i: new_i for new_i, old_i in enumerate(used_indices)}
            orig_mats = [me.materials[i] for i in used_indices]
            orig_poly_idx = [remap[p.material_index] for p in me.polygons]
            me.materials.clear()
            for mat in orig_mats:
                me.materials.append(mat)
            for p, new_i in zip(me.polygons, orig_poly_idx):
                p.material_index = new_i

        # Bake 9-ray CPU BVH cavity AO + torn edge highlight into COLOR_0 ('scrap_wear')
        _bake_scrap_vertex_colors(me, faction)

        ob = bpy.data.objects.new(name, me)
        bpy.context.collection.objects.link(ob)
        return ob, list(self.builders_used)


def _bake_scrap_vertex_colors(me: bpy.types.Mesh, faction: str):
    """Bake CPU BVH AO + edge accent into linear BYTE_COLOR attribute 'scrap_wear'."""
    bm = bmesh.new()
    bm.from_mesh(me)
    bm.normal_update()
    bvh = BVHTree.FromBMesh(bm)

    hem = []
    for k in range(9):
        u = (k + 0.5) / 9.0
        phi = k * 2.399963229728653
        r = math.sqrt(max(0.0, 1.0 - u * u))
        hem.append(Vector((r * math.cos(phi), r * math.sin(phi), u)))

    ao_by_v = {}
    edge_by_v = {}
    for v in bm.verts:
        n = v.normal.normalized() if v.normal.length > 1e-6 else Vector((0.0, 0.0, 1.0))
        ref = Vector((0.0, 0.0, 1.0)) if abs(n.z) < 0.9 else Vector((1.0, 0.0, 0.0))
        tx = n.cross(ref).normalized()
        ty = n.cross(tx).normalized()
        origin = v.co + n * 0.014
        occ = 0.0
        for d in hem:
            wdir = (tx * d.x + ty * d.y + n * d.z).normalized()
            hit = bvh.ray_cast(origin, wdir, 0.65)
            if hit[0] is not None:
                occ += 1.0 - (hit[3] / 0.65) * 0.6
        ao_by_v[v.index] = max(0.46, 1.0 - (occ / 9.0) * 0.52)

        sharp = 0.0
        for e in v.link_edges:
            if len(e.link_faces) == 2:
                ang = e.calc_face_angle(0.0)
                sharp = max(sharp, ang)
        edge_by_v[v.index] = min(1.0, max(0.0, (sharp - 0.55) / 1.1))

    col_attr = me.color_attributes.get('scrap_wear')
    if col_attr is not None:
        me.color_attributes.remove(col_attr)
    col_attr = me.color_attributes.new(name='scrap_wear', type='BYTE_COLOR', domain='CORNER')

    if faction == 'deathless':
        wear_tint = (0.94, 0.90, 1.00)
    elif faction == 'ithar':
        wear_tint = (0.98, 0.97, 1.00)
    elif faction == 'chorus':
        wear_tint = (0.98, 0.95, 0.88)
    else:
        wear_tint = (1.00, 0.98, 0.96)

    # Darken the skin beside actual breaks, leaving the cut itself exposed.
    cut_verts = {vi for poly in me.polygons if me.materials[poly.material_index]['debris_slot'] == 'edge'
                 for vi in poly.vertices}
    for poly in me.polygons:
        skin = me.materials[poly.material_index]['debris_slot'] != 'edge'
        for li in poly.loop_indices:
            vi = me.loops[li].vertex_index
            ao = ao_by_v.get(vi, 0.9)
            ed = edge_by_v.get(vi, 0.0)
            lift = min(1.0, ao + ed * 0.14)
            if skin and vi in cut_verts and faction not in ('chorus', 'ithar'):
                lift *= 0.32
            col_attr.data[li].color = (
                min(1.0, lift * wear_tint[0]),
                min(1.0, lift * wear_tint[1]),
                min(1.0, lift * wear_tint[2]),
                1.0,
            )
    bm.free()


# ---------------------------------------------------------------------------
# Faction kit-sourced scrap builders (all 6 factions x 3 pieces)
# ---------------------------------------------------------------------------
def _build_voidsworn(piece: str, mats: dict, parts_mod, _plating_mod):
    b = KitScrapAssembler()
    mat_map = {
        'siron': 'armor', 'siron_radiator': 'armor', 'siron_engine': 'armor', 'siron_gun': 'armor',
        'siron2': 'frame', 'siron2_radiator': 'frame', 'siron2_engine': 'frame', 'dark': 'frame',
        'sbronze': 'trim', 'sun_bronze': 'trim', 'sun_gold': 'trim',
        'sworn': 'edge', 'sworn_radiator': 'edge',
        'glow': 'socket', 'ember': 'socket', 'embar': 'socket', 'frost': 'socket',
    }
    if piece == 'armor_plate':
        # Two overlapping riveted Sunward armor plates + sheared bronze collar ring
        bot1 = [Vector((-0.82, -0.48, -0.06)), Vector((0.74, -0.52, -0.06)),
                Vector((0.86, 0.36, -0.06)), Vector((-0.68, 0.50, -0.06))]
        slab1, riv1 = parts_mod.plate_slab(bot1, Vector((0, 0, 1)), 0.16, bevel=0.25, rivets=True, rr=0.032)
        b.record('voidsworn.parts.plate_slab')
        planes = [((0.46, 0.18, 0.0), (0.82, 0.54, 0.18)), ((-0.52, -0.26, 0.0), (-0.75, -0.62, -0.15))]
        b.add_vf(slab1[0], slab1[1], slot='armor', shear_planes=planes)
        b.add_vf(riv1[0], riv1[1], slot='trim', shear_planes=planes)

        bot2 = [Vector((-0.44, -0.32, 0.08)), Vector((0.36, -0.26, 0.08)),
                Vector((0.30, 0.34, 0.08)), Vector((-0.42, 0.30, 0.08))]
        slab2, riv2 = parts_mod.plate_slab(bot2, Vector((0, 0, 1)), 0.10, bevel=0.30, rivets=True, rr=0.025)
        b.add_vf(slab2[0], slab2[1], slot='frame', shear_planes=planes)
        b.add_vf(riv2[0], riv2[1], slot='trim', shear_planes=planes)

        ring_vf = parts_mod.bronze_ring(Vector((0.16, -0.04, 0.16)), Vector((0, 0, 1)), 0.16, 0.27, 0.14, n=12)
        b.record('voidsworn.parts.bronze_ring')
        b.add_vf(ring_vf[0], ring_vf[1], slot='trim', shear_planes=planes)

    elif piece == 'rib_frame':
        # Sheared Sunward radiator fin spine + riveted backing plate
        rad = parts_mod.radiator(h=0.58, L=1.36, spread=0.34, fins=4, pitch=0.26, t=0.14, seed=7, bars=2, open_fins=False)
        b.record('voidsworn.parts.radiator')
        planes = [((0.48, 0.0, 0.0), (0.86, 0.42, 0.22)), ((-0.52, 0.0, 0.0), (-0.88, -0.36, 0.18))]
        b.add_part(rad, mat_map, default_slot='frame', xf=_make_xform(rot=(0.14, 0.08, 0.10)), shear_planes=planes)

        bot = [Vector((-0.64, -0.24, -0.12)), Vector((0.58, -0.22, -0.12)),
               Vector((0.56, 0.24, -0.12)), Vector((-0.60, 0.22, -0.12))]
        slab, riv = parts_mod.plate_slab(bot, Vector((0, 0, -1)), 0.10, bevel=0.25, rivets=True, rr=0.026)
        b.record('voidsworn.parts.plate_slab')
        b.add_vf(slab[0], slab[1], slot='armor', shear_planes=planes)
        b.add_vf(riv[0], riv[1], slot='trim', shear_planes=planes)

    else:
        # Sheared Sunward hatchbox + slotted radiator vent + bronze ring collar
        hb = parts_mod.hatchbox(w=0.76, l=1.08, h=0.44, fins=0)
        b.record('voidsworn.parts.hatchbox')
        vt = parts_mod.vent(w=0.62, h=0.40, slats=3, depth=0.12, fr=0.05)
        b.record('voidsworn.parts.vent')
        ring_vf = parts_mod.bronze_ring(Vector((0.20, 0.0, 0.42)), Vector((0.2, 0.0, 1.0)), 0.14, 0.26, 0.14, n=10)
        b.record('voidsworn.parts.bronze_ring')
        planes = [((0.36, 0.26, 0.16), (0.74, 0.58, 0.34))]
        b.add_part(hb, mat_map, default_slot='armor', xf=_make_xform(loc=(0.0, 0.0, -0.18)), shear_planes=planes)
        b.add_part(vt, mat_map, default_slot='frame', xf=_make_xform(loc=(-0.18, 0.0, 0.26), rot=(0.0, -0.18, 0.0)), shear_planes=planes)
        b.add_vf(ring_vf[0], ring_vf[1], slot='trim', shear_planes=planes)
        # Exposed unpowered conduit core from a sheared radiator fin element
        rad_core = parts_mod.radiator(h=0.24, L=0.48, spread=0.18, fins=2, pitch=0.16, t=0.08, seed=11, bars=1, glow='fins')
        b.record('voidsworn.parts.radiator')
        b.add_part(rad_core, mat_map, default_slot='socket', xf=_make_xform(loc=(0.14, 0.08, 0.08), rot=(0.3, 0.2, 0.4)), shear_planes=planes)

    return b.finish(f'voidsworn_{piece}', mats, 'voidsworn')


def _build_hegemony(piece: str, mats: dict, parts_mod, _plating_mod):
    b = KitScrapAssembler()
    mat_map = {
        'hgrey': 'armor', 'hpanel': 'armor', 'hroof': 'armor', 'nozzle_hgrey': 'armor', 'nozzle_hpanel': 'armor',
        'hgrey2': 'frame', 'dark': 'frame', 'nozzle_hgrey2': 'frame',
        'htrim': 'trim', 'hmetal': 'trim', 'hinlay': 'trim', 'nozzle_htrim': 'trim', 'nozzle_hmetal': 'trim',
        'hblue': 'socket', 'hlens': 'socket', 'hnozzle': 'socket', 'hlining': 'socket', 'hwin': 'socket',
    }
    if piece == 'armor_plate':
        # Stepped Meridian beveled panels + precision latches + recessed slit housing
        bot1 = [Vector((-0.84, -0.50, -0.07)), Vector((0.80, -0.50, -0.07)),
                Vector((0.80, 0.48, -0.07)), Vector((-0.84, 0.48, -0.07))]
        p1 = parts_mod.panel_slab(bot1, Vector((0, 0, 1)), 0.16, bevel=0.42)
        b.record('hegemony.parts.panel_slab')
        bot2 = [Vector((-0.48, -0.34, 0.09)), Vector((0.46, -0.34, 0.09)),
                Vector((0.46, 0.30, 0.09)), Vector((-0.48, 0.30, 0.09))]
        p2 = parts_mod.panel_slab(bot2, Vector((0, 0, 1)), 0.09, bevel=0.45)
        lt = parts_mod.latch(n=3, pitch=0.24, w=0.16)
        b.record('hegemony.parts.latch')
        sl = parts_mod.slit(w=0.44, h=0.12, depth=0.07, fr=0.035)
        b.record('hegemony.parts.slit')
        planes = [((0.48, 0.24, 0.0), (0.85, 0.52, 0.08)), ((-0.58, -0.26, 0.0), (-0.72, -0.68, 0.12))]
        b.add_vf(p1[0], p1[1], slot='armor', shear_planes=planes)
        b.add_vf(p2[0], p2[1], slot='frame', shear_planes=planes)
        b.add_part(lt, mat_map, default_slot='trim', xf=_make_xform(loc=(0.0, 0.26, 0.17)), shear_planes=planes)
        b.add_part(sl, mat_map, default_slot='socket', xf=_make_xform(loc=(-0.08, -0.06, 0.18)), shear_planes=planes)

    elif piece == 'rib_frame':
        # Meridian finned exchanger bulkhead + beveled structural plate
        ex = parts_mod.exchanger(l=1.32, w=0.86, h=0.44, fins=5)
        b.record('hegemony.parts.exchanger')
        bot = [Vector((-0.66, -0.40, -0.14)), Vector((0.66, -0.40, -0.14)),
               Vector((0.66, 0.40, -0.14)), Vector((-0.66, 0.40, -0.14))]
        ps = parts_mod.panel_slab(bot, Vector((0, 0, 1)), 0.12, bevel=0.40)
        b.record('hegemony.parts.panel_slab')
        planes = [((0.42, 0.28, 0.08), (0.78, 0.58, 0.22)), ((-0.54, -0.22, 0.0), (-0.84, -0.52, -0.12))]
        b.add_part(ex, mat_map, default_slot='frame', xf=_make_xform(loc=(0.0, 0.0, -0.06)), shear_planes=planes)
        b.add_vf(ps[0], ps[1], slot='armor', shear_planes=planes)

    else:
        # Iconic Meridian rectangular engine_bell nozzle (with guide vanes) + sheared capbank
        bell = parts_mod.engine_bell(r_exit=0.44, body_len=0.78, bell_len=0.52, throat=0.60, rings=1, seg=6, cells=2)
        b.record('hegemony.parts.engine_bell')
        cb = parts_mod.capbank(n=2, l=0.74, w=0.48, h=0.28)
        b.record('hegemony.parts.capbank')
        planes = [((0.34, 0.22, 0.14), (0.70, 0.62, 0.34))]
        b.add_part(bell, mat_map, default_slot='armor', xf=_make_xform(loc=(-0.10, 0.0, 0.0), rot=(0.0, 0.12, 0.0)), shear_planes=planes)
        b.add_part(cb, mat_map, default_slot='trim', xf=_make_xform(loc=(0.12, 0.0, 0.30), rot=(0.0, -0.10, 0.0)), shear_planes=planes)

    return b.finish(f'hegemony_{piece}', mats, 'hegemony')


def _build_corsair(piece: str, mats: dict, parts_mod, plating_mod):
    b = KitScrapAssembler()
    mat_map = {
        'soot': 'armor', 'rust': 'armor', 'blood': 'armor', 'pale': 'armor',
        'soot2': 'frame', 'iron': 'frame', 'dark': 'frame', 'iron_bay': 'frame',
        'steel': 'trim', 'brass': 'trim', 'slit_frame': 'trim', 'bell': 'trim', 'dish': 'trim', 'warhead': 'trim',
        'iron_edge': 'edge',
        'slit_a': 'socket', 'slit_b': 'socket', 'slit_c': 'socket', 'glow': 'socket', 'ember': 'socket', 'light': 'socket',
    }
    n_up = Vector((0.0, 0.0, 1.0))
    u_x = Vector((1.0, 0.0, 0.0))
    v_y = Vector((0.0, 1.0, 0.0))

    if piece == 'armor_plate':
        # Hullbreaker lap-welded patchwork slabs + weld beads + salvaged slit housing
        s1 = plating_mod._slab(Vector((-0.08, 0.0, -0.06)), n_up, u_x, v_y, 1.44, 0.96, 1.34, 0.88, 0.0, 0.13)
        s2 = plating_mod._slab(Vector((0.26, 0.14, 0.05)), n_up, u_x, v_y, 0.86, 0.64, 0.78, 0.56, 0.0, 0.11)
        s3 = plating_mod._slab(Vector((-0.34, -0.18, 0.04)), n_up, u_x, v_y, 0.68, 0.52, 0.62, 0.46, 0.0, 0.10)
        b.record('hullbreakers.plating._slab')
        wb1 = plating_mod._weld_bead(Vector((-0.14, -0.18, 0.09)), Vector((-0.14, 0.40, 0.09)),
                                     Vector((0.0, 0.0, 0.0)), n_up, 0.045, 0.022, 6)
        wb2 = plating_mod._weld_bead(Vector((-0.62, 0.08, 0.08)), Vector((0.10, 0.08, 0.08)),
                                     Vector((0.0, 0.0, 0.0)), n_up, 0.040, 0.020, 6)
        b.record('hullbreakers.plating._weld_bead')
        slit_dict = plating_mod.salvaged_slit(Vector((0.18, -0.16, 0.14)), n_up, u_x, v_y, 0.34, 0.09, 0.04, 0.07, 'slit_b')
        b.record('hullbreakers.plating.salvaged_slit')
        planes = [((0.50, 0.24, 0.0), (0.82, 0.55, 0.16)), ((-0.54, -0.28, 0.0), (-0.76, -0.62, -0.18))]
        b.add_vf(s1[0], s1[1], slot='armor', shear_planes=planes)
        b.add_vf(s2[0], s2[1], slot='frame', shear_planes=planes)
        b.add_vf(s3[0], s3[1], slot='trim', shear_planes=planes)
        b.add_vf(wb1[0], wb1[1], slot='trim', shear_planes=planes)
        b.add_vf(wb2[0], wb2[1], slot='trim', shear_planes=planes)
        for mk, vf in slit_dict.items():
            b.add_vf(vf[0], vf[1], slot=mat_map.get(mk, 'trim'), shear_planes=planes)

    elif piece == 'rib_frame':
        # Sheared Hullbreaker hatchbox + salvage vent grille + lap-welded structural girder
        hb = parts_mod.hatchbox(w=0.84, l=1.12, h=0.40, fins=2)
        b.record('hullbreakers.parts.hatchbox')
        vt = parts_mod.vent(w=0.66, h=0.42, slats=4, depth=0.14)
        b.record('hullbreakers.parts.vent')
        girder = plating_mod._slab(Vector((0.0, 0.0, -0.22)), n_up, u_x, v_y, 1.56, 0.36, 1.48, 0.30, 0.0, 0.14)
        b.record('hullbreakers.plating._slab')
        planes = [((0.46, 0.20, 0.10), (0.84, 0.50, 0.20)), ((-0.54, -0.24, 0.0), (-0.82, -0.52, -0.24))]
        b.add_part(hb, mat_map, default_slot='armor', xf=_make_xform(loc=(0.0, 0.0, -0.12), rot=(0.08, 0.05, 0.12)), shear_planes=planes)
        b.add_part(vt, mat_map, default_slot='frame', xf=_make_xform(loc=(0.06, 0.04, 0.26), rot=(-0.12, 0.14, 0.0)), shear_planes=planes)
        b.add_vf(girder[0], girder[1], slot='trim', shear_planes=planes)

    else:
        # Sheared Hullbreaker launch_tube + barrel stub + salvaged slit casemate
        lt = parts_mod.launch_tube(r=0.28, depth=0.72, lip=0.14, hood=0.16, bands=1, grille=False, seg=8, wall=0.10)
        b.record('hullbreakers.parts.launch_tube')
        br = parts_mod.barrel(L=0.88, cal=0.12, brake=False, sleeve=0.34, seg=6)
        b.record('hullbreakers.parts.barrel')
        case_s = plating_mod._slab(Vector((-0.14, 0.0, -0.28)), n_up, u_x, v_y, 1.18, 0.78, 1.08, 0.68, 0.0, 0.24)
        b.record('hullbreakers.plating._slab')
        slit_dict = plating_mod.salvaged_slit(Vector((0.04, 0.34, -0.08)), Vector((0, 1, 0)), u_x, n_up, 0.36, 0.10, 0.04, 0.06, 'slit_a')
        b.record('hullbreakers.plating.salvaged_slit')
        planes = [((0.42, 0.26, 0.14), (0.76, 0.56, 0.32))]
        b.add_part(lt, mat_map, default_slot='frame', xf=_make_xform(loc=(0.08, -0.06, 0.12), rot=(0.0, 0.10, -0.18)), shear_planes=planes)
        b.add_part(br, mat_map, default_slot='trim', xf=_make_xform(loc=(-0.22, 0.24, 0.20), rot=(0.0, -0.14, 0.16)), shear_planes=planes)
        b.add_vf(case_s[0], case_s[1], slot='armor', shear_planes=planes)
        for mk, vf in slit_dict.items():
            b.add_vf(vf[0], vf[1], slot=mat_map.get(mk, 'trim'), shear_planes=planes)

    return b.finish(f'corsair_{piece}', mats, 'corsair')


def _build_ithar(piece: str, mats: dict, parts_mod, _plating_mod):
    b = KitScrapAssembler()

    # Compact elliptical hull-core surface for real Glasswright Ribbon.mesh() sampling
    def core_fn(x, a):
        t = max(-1.0, min(1.0, x / 1.1))
        rad = 0.42 * math.sqrt(max(0.18, 1.0 - 0.52 * t * t))
        return (x, rad * math.cos(a), rad * 0.68 * math.sin(a))

    if piece == 'armor_plate':
        # Sweeping Glasswright pearl Ribbon shard + stained-glass mosaic backing + cut_lens jewel
        rib = parts_mod.Ribbon(
            x0=-0.92, x1=0.88,
            centre=lambda x: 0.55 + 0.45 * x,
            half=lambda t: 0.68 * parts_mod.leaf(p=0.65, floor=0.22, peak=0.46, tip=0.14)(t),
            lift=lambda t, v: 0.08 + 0.07 * (v * v),
            name='pearl_shard',
        )
        V, F, _ = rib.mesh(core_fn, nu=10, nv=4)
        b.record('ithar.parts.Ribbon.mesh')
        b.record('ithar.parts.leaf')
        planes = [((0.52, 0.24, 0.18), (0.82, 0.52, 0.24)), ((-0.58, -0.26, 0.0), (-0.78, -0.58, 0.22))]
        b.add_solid_ribbon(V, F, thickness=0.075, face_slot='armor', edge_slot='edge', smooth=True, shear_planes=planes)

        # Mosaic backing ribbon tucked under the pearl ribbon
        mos = parts_mod.Ribbon(
            x0=-0.62, x1=0.58,
            centre=lambda x: 0.52 + 0.42 * x,
            half=lambda t: 0.48 * parts_mod.leaf(p=0.75, floor=0.28, peak=0.5, tip=0.20)(t),
            lift=lambda t, v: -0.01,
            name='mosaic_core',
        )
        Vm, Fm, _ = mos.mesh(core_fn, nu=8, nv=3)
        b.add_solid_ribbon(Vm, Fm, thickness=0.065, face_slot='trim', edge_slot='edge', smooth=False, shear_planes=planes)

        lv, lf = parts_mod.cut_lens(Vector((0.06, 0.18, 0.34)), Vector((0.2, 0.5, 0.85)), 0.20, 0.12, sides=8)
        b.record('ithar.parts.cut_lens')
        b.add_vf(lv, lf, slot='socket', smooth=False, shear_planes=planes)

    elif piece == 'rib_frame':
        # Twin crossed Glasswright pearl ribbon spars framing a cleaved stained-glass prism facet
        r1 = parts_mod.Ribbon(
            x0=-0.95, x1=0.92,
            centre=lambda x: 0.35 + 0.55 * x,
            half=lambda t: 0.32 * parts_mod.leaf(p=0.60, floor=0.24, peak=0.42, tip=0.18)(t),
            lift=lambda t, v: 0.10 + 0.05 * abs(v),
            name='spar_a',
        )
        r2 = parts_mod.Ribbon(
            x0=-0.82, x1=0.80,
            centre=lambda x: 1.35 - 0.50 * x,
            half=lambda t: 0.28 * parts_mod.leaf(p=0.70, floor=0.22, peak=0.55, tip=0.16)(t),
            lift=lambda t, v: 0.06 + 0.04 * abs(v),
            name='spar_b',
        )
        V1, F1, _ = r1.mesh(core_fn, nu=10, nv=3)
        V2, F2, _ = r2.mesh(core_fn, nu=8, nv=3)
        b.record('ithar.parts.Ribbon.mesh')
        b.record('ithar.parts.leaf')
        planes = [((0.46, 0.30, 0.18), (0.76, 0.58, 0.28)), ((-0.54, -0.32, 0.0), (-0.82, -0.52, -0.22))]
        b.add_solid_ribbon(V1, F1, thickness=0.070, face_slot='armor', edge_slot='edge', smooth=True, shear_planes=planes)
        b.add_solid_ribbon(V2, F2, thickness=0.065, face_slot='frame', edge_slot='edge', smooth=True, shear_planes=planes)

        lv1, lf1 = parts_mod.cut_lens(Vector((0.0, 0.12, 0.26)), Vector((0.0, 0.25, 0.96)), 0.26, 0.16, sides=8)
        lv2, lf2 = parts_mod.cut_lens(Vector((-0.24, 0.22, 0.22)), Vector((-0.3, 0.5, 0.8)), 0.16, 0.12, sides=6)
        b.record('ithar.parts.cut_lens')
        b.add_vf(lv1, lf1, slot='trim', smooth=False, shear_planes=planes)
        b.add_vf(lv2, lf2, slot='socket', smooth=False, shear_planes=planes)

    else:
        # Fractured Glasswright faceted cut_lens optic housing cradled by a torn pearl Ribbon arc
        lv_main, lf_main = parts_mod.cut_lens(Vector((0.0, 0.0, 0.06)), Vector((0.15, 0.22, 0.96)), 0.56, 0.34, sides=10)
        lv_core, lf_core = parts_mod.cut_lens(Vector((0.06, 0.04, 0.22)), Vector((0.15, 0.22, 0.96)), 0.28, 0.20, sides=8)
        b.record('ithar.parts.cut_lens')
        cradle = parts_mod.Ribbon(
            x0=-0.78, x1=0.76,
            centre=lambda x: -0.35 + 0.65 * x,
            half=lambda t: 0.44 * parts_mod.leaf(p=0.68, floor=0.30, peak=0.50, tip=0.22)(t),
            lift=lambda t, v: 0.06,
            name='lens_cradle',
        )
        Vc, Fc, _ = cradle.mesh(core_fn, nu=8, nv=3)
        b.record('ithar.parts.Ribbon.mesh')
        b.record('ithar.parts.leaf')
        planes = [((0.36, 0.24, 0.16), (0.72, 0.62, 0.30))]
        b.add_vf(lv_main, lf_main, slot='trim', smooth=False, shear_planes=planes)
        b.add_vf(lv_core, lf_core, slot='socket', smooth=False, shear_planes=planes)
        b.add_solid_ribbon(Vc, Fc, thickness=0.075, face_slot='armor', edge_slot='edge',
                           xf=_make_xform(loc=(0.0, -0.06, -0.14), rot=(0.45, 0.12, 0.0)), smooth=True, shear_planes=planes)

    return b.finish(f'ithar_{piece}', mats, 'ithar')


def _build_deathless(piece: str, mats: dict, parts_mod, _plating_mod):
    b = KitScrapAssembler()
    mat_map = {
        'shade2': 'armor', 'violet': 'armor', 'mauve': 'armor',
        'shade': 'frame', 'dark': 'frame', 'iron': 'frame', 'sglass': 'frame',
        'gunv': 'trim', 'lilac': 'trim', 'steel': 'trim', 'bell': 'trim',
        'corona': 'socket', 'ecore': 'socket', 'lens': 'socket',
    }
    if piece == 'armor_plate':
        # Faceted Eclipse obsidian plate_slabs + machined angular brace strut
        bot1 = [Vector((-0.82, -0.44, -0.07)), Vector((0.68, -0.50, -0.07)),
                Vector((0.86, 0.24, -0.07)), Vector((-0.24, 0.56, -0.07)), Vector((-0.86, 0.22, -0.07))]
        s1, r1 = parts_mod.plate_slab(bot1, Vector((0, 0, 1)), 0.16, bevel=0.38, rivets=False)
        b.record('eclipse.parts.plate_slab')
        bot2 = [Vector((-0.44, -0.26, 0.09)), Vector((0.40, -0.22, 0.09)),
                Vector((0.28, 0.32, 0.09)), Vector((-0.48, 0.24, 0.09))]
        s2, _ = parts_mod.plate_slab(bot2, Vector((0, 0, 1)), 0.10, bevel=0.40, rivets=False)
        st = parts_mod.strut(Vector((-0.58, -0.16, 0.20)), Vector((0.48, 0.18, 0.22)), w=0.18, r=0.04, machined=True)
        b.record('eclipse.parts.strut')
        planes = [((0.48, 0.22, 0.0), (0.84, 0.52, 0.14)), ((-0.56, -0.24, 0.0), (-0.76, -0.62, 0.18))]
        b.add_vf(s1[0], s1[1], slot='armor', shear_planes=planes)
        b.add_vf(s2[0], s2[1], slot='frame', shear_planes=planes)
        b.add_part(st, mat_map, default_slot='trim', shear_planes=planes)

    elif piece == 'rib_frame':
        # Iconic shattered Eclipse phase core_cage arc + radial machined struts
        cage = parts_mod.core_cage(r=0.76, hub_r=0.22, seg=8)
        b.record('eclipse.parts.core_cage')
        st1 = parts_mod.strut(Vector((-0.70, -0.10, 0.0)), Vector((0.48, 0.34, 0.06)), w=0.18, r=0.036, machined=False)
        b.record('eclipse.parts.strut')
        # Shear cleanly through one quadrant so the phase ring reads as a broken curved arc
        planes = [((0.18, 0.28, 0.0), (0.64, 0.76, 0.12)), ((-0.26, -0.46, 0.0), (-0.42, -0.90, 0.14))]
        b.add_part(cage, mat_map, default_slot='armor', xf=_make_xform(rot=(0.14, 0.10, 0.0)), shear_planes=planes)
        b.add_part(st1, mat_map, default_slot='trim', shear_planes=planes)

    else:
        # Sheared Eclipse corewin barred aperture + obsidian hatchbox + recessed violet corona
        cw = parts_mod.corewin(r=0.44, depth=0.16, bars=3)
        b.record('eclipse.parts.corewin')
        hb = parts_mod.hatchbox(w=0.78, l=1.02, h=0.38, fins=2)
        b.record('eclipse.parts.hatchbox')
        vt = parts_mod.vent(w=0.52, h=0.34, slats=3, depth=0.10)
        b.record('eclipse.parts.vent')
        planes = [((0.36, 0.26, 0.16), (0.72, 0.62, 0.30))]
        b.add_part(hb, mat_map, default_slot='armor', xf=_make_xform(loc=(0.0, 0.0, -0.18)), shear_planes=planes)
        b.add_part(cw, mat_map, default_slot='socket', xf=_make_xform(loc=(0.04, 0.0, 0.22), rot=(0.0, 0.10, 0.0)), shear_planes=planes)
        b.add_part(vt, mat_map, default_slot='frame', xf=_make_xform(loc=(-0.18, 0.22, 0.08), rot=(0.4, 0.0, 0.0)), shear_planes=planes)

    return b.finish(f'deathless_{piece}', mats, 'deathless')


def _build_chorus(piece: str, mats: dict, parts_mod, _plating_mod):
    b = KitScrapAssembler()
    mat_map = {
        'carapace': 'armor', 'chitin': 'armor',
        'flesh': 'frame', 'flesh2': 'frame', 'hide': 'frame', 'maw': 'frame',
        'pore': 'frame', 'pit': 'frame', 'membrane': 'frame', 'vein': 'frame',
        'bone': 'trim',
        'scar': 'edge', 'tissue': 'edge',
        'bile': 'socket', 'bilewet': 'socket', 'amber': 'socket',
    }
    if piece == 'armor_plate':
        # Torn Chorus keratin chitin scute + weathered bone_crest keel + organic breathing pores
        scute = parts_mod.chitin(w=1.08, l=1.42, t=0.14, growth=3, seed=13)
        b.record('chorus.parts.chitin')
        crest = parts_mod.bone_crest(length=1.10, h=0.28, w=0.22, knuckles=3, seed=19, jagged=0.18)
        b.record('chorus.parts.bone_crest')
        pr1 = parts_mod.pore(Vector((0.20, 0.22, 0.10)), Vector((0.0, 0.12, 0.99)), 0.12, depth=0.10, n=7)
        b.record('chorus.parts.pore')
        planes = [((0.46, 0.26, 0.04), (0.80, 0.56, 0.20)), ((-0.54, -0.28, 0.0), (-0.78, -0.60, -0.18))]
        b.add_part(scute, mat_map, default_slot='armor', smooth=True, shear_planes=planes)
        b.add_part(crest, mat_map, default_slot='trim', xf=_make_xform(loc=(-0.06, 0.0, 0.08)), smooth=True, shear_planes=planes)
        b.add_vf(pr1[0], pr1[1], slot='frame', smooth=True, shear_planes=planes)

    elif piece == 'rib_frame':
        # Broken Chorus calcified bone_crest + serrated spine_blade cluster
        crest = parts_mod.bone_crest(length=1.46, h=0.40, w=0.28, knuckles=3, seed=23, jagged=0.22)
        b.record('chorus.parts.bone_crest')
        sp1 = parts_mod.spine_blade(h=0.84, w=0.30, t=0.11, rake=24.0, teeth=3, growth=3, seed=29)
        sp2 = parts_mod.spine_blade(h=0.68, w=0.26, t=0.09, rake=30.0, teeth=3, growth=2, seed=31)
        b.record('chorus.parts.spine_blade')
        planes = [((0.48, 0.24, 0.12), (0.84, 0.50, 0.22)), ((-0.56, -0.26, 0.0), (-0.82, -0.54, -0.18))]
        b.add_part(crest, mat_map, default_slot='trim', xf=_make_xform(loc=(0.0, 0.0, -0.14)), smooth=True, shear_planes=planes)
        b.add_part(sp1, mat_map, default_slot='armor', xf=_make_xform(loc=(-0.18, 0.12, 0.04), rot=(0.24, 0.10, -0.28)), smooth=True, shear_planes=planes)
        b.add_part(sp2, mat_map, default_slot='trim', xf=_make_xform(loc=(0.22, -0.14, 0.02), rot=(-0.22, -0.14, 0.36)), smooth=True, shear_planes=planes)

    else:
        # Ruptured Chorus organic vessel tube + chitin shell shroud + breathing pore + faint bile gland
        pts = [Vector((-0.68, -0.20, -0.06)), Vector((-0.22, 0.06, 0.14)),
               Vector((0.24, 0.12, 0.10)), Vector((0.66, -0.10, -0.08))]
        radii = [0.16, 0.24, 0.22, 0.14]
        tv, tf = parts_mod.tube(pts, radii, n=8, cap0=True, cap1=True, flat=0.85)
        b.record('chorus.parts.tube')
        scute = parts_mod.chitin(w=0.96, l=1.22, t=0.12, growth=3, seed=37)
        b.record('chorus.parts.chitin')
        pr = parts_mod.pore(Vector((0.12, 0.08, 0.26)), Vector((0.1, 0.1, 0.99)), 0.18, depth=0.14, n=8)
        b.record('chorus.parts.pore')
        gland_v, gland_f = parts_mod.tube(
            [Vector((0.02, 0.02, 0.06)), Vector((0.14, 0.08, 0.22))], [0.11, 0.07], n=7, cap0=True, cap1=True,
        )
        planes = [((0.40, 0.26, 0.14), (0.76, 0.56, 0.32))]
        b.add_vf(tv, tf, slot='frame', smooth=True, shear_planes=planes)
        b.add_part(scute, mat_map, default_slot='armor', xf=_make_xform(loc=(0.0, 0.0, -0.12), rot=(0.12, -0.08, 0.0)), smooth=True, shear_planes=planes)
        b.add_vf(pr[0], pr[1], slot='trim', smooth=True, shear_planes=planes)
        b.add_vf(gland_v, gland_f, slot='socket', smooth=True, shear_planes=planes)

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
# Post-export GLB JSON patch (zero-metallic pinning) + strict binary auditor
# ---------------------------------------------------------------------------
def _patch_zero_metallic_factor(glb_path: Path):
    """Explicitly set metallicFactor = 0.0 in GLB JSON while keeping BIN chunk bit-for-bit identical."""
    data = glb_path.read_bytes()
    magic, version, _ = struct.unpack_from('<4sII', data, 0)
    if magic != b'glTF' or version != 2:
        raise RuntimeError(f'{glb_path}: invalid GLB v2 header')
    json_len, json_type = struct.unpack_from('<II', data, 12)
    if json_type != 0x4E4F534A:
        raise RuntimeError(f'{glb_path}: missing JSON chunk')
    gltf = json.loads(data[20:20 + json_len].decode('utf-8'))
    bin_rest = data[20 + json_len:]

    for mat in gltf.get('materials', []):
        pbr = mat.setdefault('pbrMetallicRoughness', {})
        pbr['metallicFactor'] = 0.0

    jb = json.dumps(gltf, separators=(',', ':'), ensure_ascii=True).encode('utf-8')
    pad = (-len(jb)) % 4
    if pad:
        jb += b' ' * pad
    total_len = 12 + 8 + len(jb) + len(bin_rest)
    out = struct.pack('<4sII', b'glTF', 2, total_len) + struct.pack('<II', len(jb), 0x4E4F534A) + jb + bin_rest
    glb_path.write_bytes(out)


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


def _audit_glb_binary_topology(gltf: dict, bin_data: bytes, glb_path: Path):
    """Reconstruct all indexed triangles across all meshes & primitives and verify 2-manifold watertightness."""
    accessors = gltf.get('accessors', [])
    bviews = gltf.get('bufferViews', [])
    comp_fmt = {5120: 'b', 5121: 'B', 5122: 'h', 5123: 'H', 5125: 'I', 5126: 'f'}
    type_n = {'SCALAR': 1, 'VEC2': 2, 'VEC3': 3, 'VEC4': 4}

    def read_acc(ai: int):
        a = accessors[ai]
        bv = bviews[a['bufferView']]
        off = bv.get('byteOffset', 0) + a.get('byteOffset', 0)
        cnt = a['count']
        k = type_n[a['type']]
        f = comp_fmt[a['componentType']]
        sz = struct.calcsize('<' + f)
        stride = bv.get('byteStride', sz * k)
        out = np.empty((cnt, k), dtype=np.float64 if f == 'f' else np.int64)
        for i in range(cnt):
            out[i] = struct.unpack_from('<' + f * k, bin_data, off + i * stride)
        return out

    all_pts = []
    all_tris = []
    voff = 0
    for mesh in gltf.get('meshes', []):
        for prim in mesh.get('primitives', []):
            pos = read_acc(prim['attributes']['POSITION'])
            idx = read_acc(prim['indices']).ravel()
            all_pts.append(pos)
            for t in range(0, len(idx), 3):
                all_tris.append((int(idx[t]) + voff, int(idx[t + 1]) + voff, int(idx[t + 2]) + voff))
            voff += len(pos)
    if not all_pts or not all_tris:
        raise RuntimeError(f'{glb_path}: empty binary mesh geometry')

    pts = np.vstack(all_pts)
    triangles = np.asarray(all_tris)
    worst_open = 0
    worst_nm = 0
    worst_degen = 0
    for label, scale in (('1e-6', 1e6), ('1e-5', 1e5), ('1e-4', 1e4)):
        keys = [tuple(int(round(c * scale)) for c in p) for p in pts]
        edge_faces = collections.defaultdict(list)
        degen = 0
        for face, (a, b, c) in enumerate(all_tris):
            ka, kb, kc = keys[a], keys[b], keys[c]
            if ka == kb or kb == kc or kc == ka:
                degen += 1
                continue
            for u, v in ((ka, kb), (kb, kc), (kc, ka)):
                e = (u, v) if u < v else (v, u)
                edge_faces[e].append(face)
        op = sum(1 for faces in edge_faces.values() if len(faces) == 1)
        nm = sum(1 for faces in edge_faces.values() if len(faces) > 2)
        if op != 0 or nm != 0 or deg_check(degen):
            raise RuntimeError(
                f'{glb_path}: failed binary welded topology at tol={label} '
                f'(open_edges={op}, non_manifold_edges={nm}, degenerate_tris={degen})'
            )
        shells = 0
        for shell, volume in _signed_shells(pts, triangles, edge_faces.values()):
            if not volume > 0:
                raise RuntimeError(f'{glb_path}: {len(shell)}-triangle shell at tol={label} '
                                   f'has invalid signed volume {volume}')
            shells += 1
        worst_open = max(worst_open, op)
        worst_nm = max(worst_nm, nm)
        worst_degen = max(worst_degen, degen)
    return len(all_tris), worst_open, worst_nm, shells


def deg_check(degen: int) -> bool:
    return degen != 0


def audit_glb(glb_path: Path, faction: str):
    data = glb_path.read_bytes()
    magic, version, total_len = struct.unpack_from('<4sII', data, 0)
    if magic != b'glTF' or version != 2 or total_len != len(data):
        raise RuntimeError(f'{glb_path}: invalid GLB v2 header ({magic!r}, v{version}, len={total_len}/{len(data)})')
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

    for mesh in meshes:
        for pi, prim in enumerate(mesh.get('primitives', [])):
            mi = prim.get('material', -1)
            if mi < 0 or mi >= len(materials):
                raise RuntimeError(f'{glb_path}: primitive {pi} missing authored material')

    bin_tris, bin_open, bin_nm, shells = _audit_glb_binary_topology(gltf, bin_data, glb_path)
    if bin_tris > MAX_TRIS:
        raise RuntimeError(f'{glb_path}: binary triangle count {bin_tris} exceeds budget {MAX_TRIS}')

    def img_bytes(img_idx):
        im = images[img_idx]
        bv = bviews[im['bufferView']]
        off = bv.get('byteOffset', 0)
        return im, bin_data[off:off + bv['byteLength']]

    png_count = 0
    for idx in range(len(images)):
        im, raw = img_bytes(idx)
        if im.get('mimeType') != 'image/png' or not raw.startswith(b'\x89PNG\r\n\x1a\n'):
            raise RuntimeError(f'{glb_path}: image[{idx}] {im.get("name")} is not lossless PNG (mime={im.get("mimeType")})')
        png_count += 1

    max_metal_factor = 0.0
    max_raw_orm_blue = 0
    for mat in materials:
        mname = mat.get('name', '')
        pbr = mat.get('pbrMetallicRoughness', {})
        if ('emissiveTexture' in mat or any(mat.get('emissiveFactor', []))
                or 'KHR_materials_emissive_strength' in mat.get('extensions', {})):
            raise RuntimeError(f'{glb_path}: powered scrap material {mname}')
        mf = float(pbr.get('metallicFactor', 1.0))
        max_metal_factor = max(max_metal_factor, mf)

        orm_ref = pbr.get('metallicRoughnessTexture')
        if orm_ref is None:
            raise RuntimeError(f'{glb_path}: material {mname} missing ORM metallicRoughnessTexture')
        _, raw_orm = img_bytes(textures[orm_ref['index']]['source'])
        _, _, rgb_orm = _decode_png_rgb_bytes(raw_orm)
        raw_blue_max = int(rgb_orm[..., 2].max())
        max_raw_orm_blue = max(max_raw_orm_blue, raw_blue_max)

        # Independent strict checks (NO masking product!) for Chorus & Glasswrights
        if faction in ('chorus', 'ithar'):
            if mf > 1e-6:
                raise RuntimeError(f'{glb_path}: {faction} material {mname} has non-zero metallicFactor={mf:.6f}')
            if raw_blue_max != 0:
                raise RuntimeError(f'{glb_path}: {faction} material {mname} has non-zero raw ORM blue channel (max={raw_blue_max})')

        bc_ref = pbr.get('baseColorTexture')
        if bc_ref is None:
            raise RuntimeError(f'{glb_path}: material {mname} missing baseColorTexture')
        _, raw_bc = img_bytes(textures[bc_ref['index']]['source'])
        _, _, rgb_bc = _decode_png_rgb_bytes(raw_bc)
        r, g, b = rgb_bc.transpose(2, 0, 1)
        orange = (r >= 200) & (g < r * 0.75) & (b < r * 0.40)
        if np.any(orange):
            py, px = np.argwhere(orange)[0]
            raise RuntimeError(f'{glb_path}: {mname} bright-orange albedo at ({px},{py})')
        if faction == 'deathless':
            bad_albedo = (b <= r) | (b <= g) | (g > r)
            if np.any(bad_albedo):
                py, px = np.argwhere(bad_albedo)[0]
                raise RuntimeError(
                    f'{glb_path}: Eclipse {mname} baseColor per-texel violet violation at ({px},{py}) '
                    f'RGB=({int(r[py,px])},{int(g[py,px])},{int(b[py,px])})'
                )

    return dict(
        bytes=len(data),
        png_images=png_count,
        materials=len(materials),
        triangles=bin_tris,
        positive_shells=shells,
        open_edges=bin_open,
        non_manifold_edges=bin_nm,
        watertight=(bin_open == 0 and bin_nm == 0),
        max_metallic_factor=round(max_metal_factor, 4),
        raw_orm_blue_max=max_raw_orm_blue,
    )


def export_piece(ob, builders_used: list, stack_refs: dict, out_path: Path, faction: str):
    out_path.parent.mkdir(parents=True, exist_ok=True)
    me = ob.data
    me.calc_loop_triangles()
    tris = len(me.loop_triangles)
    verts = len(me.vertices)
    radius = max((v.co.length for v in me.vertices), default=0.0)
    if tris > MAX_TRIS:
        raise RuntimeError(f'{out_path}: triangle count {tris} exceeds budget {MAX_TRIS}')
    if radius > 1.001 or radius < 0.78:
        raise RuntimeError(f'{out_path}: radius {radius:.4f} outside normalized [0.78, 1.001]')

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
    if faction in ('chorus', 'ithar'):
        _patch_zero_metallic_factor(out_path)
    audit = audit_glb(out_path, faction)
    kdir = KIT_DIR_NAME[faction]
    kit_files = [f'tools/blender/kits/{kdir}/parts.py']
    if faction == 'corsair':
        kit_files.append(f'tools/blender/kits/{kdir}/plating.py')
    return dict(
        name=out_path.stem,
        path=out_path.relative_to(OUT_ROOT).as_posix(),
        kit_files=kit_files,
        stack_file=f'tools/blender/kits/{kdir}/stack.py',
        kit_builders=builders_used,
        stack_zones=stack_refs,
        triangles=audit['triangles'],
        positive_shells=audit['positive_shells'],
        vertices=verts,
        watertight=audit['watertight'],
        open_edges=audit['open_edges'],
        non_manifold_edges=audit['non_manifold_edges'],
        radius=round(float(radius), 4),
        bytes=audit['bytes'],
        png_images=audit['png_images'],
        materials=audit['materials'],
        max_metallic_factor=audit['max_metallic_factor'],
        raw_orm_blue_max=audit['raw_orm_blue_max'],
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
        'kits_root': 'tools/blender/kits',
        'pieces_per_faction': list(PIECES),
        'factions': {},
    }

    with tempfile.TemporaryDirectory(prefix='debris_scraps_1362_') as td:
        tmp_dir = Path(td)
        for faction in targets:
            bpy.ops.wm.read_factory_settings(use_empty=True)
            force_cpu_only()
            parts_mod, stack_mod, plating_mod = _load_kit_modules(faction)
            mats, stack_refs = _build_materials_for_faction(faction, stack_mod, tmp_dir)
            fac_rows = []
            for piece in PIECES:
                ob, builders_used = BUILDERS[faction](piece, mats, parts_mod, plating_mod)
                out_path = OUT_ROOT / faction / f'{piece}.glb'
                row = export_piece(ob, builders_used, stack_refs, out_path, faction)
                fac_rows.append(row)
                print(
                    f'[debris_1362] {faction:10s} {piece:15s} tris={row["triangles"]:3d} '
                    f'verts={row["vertices"]:3d} open={row["open_edges"]} nm={row["non_manifold_edges"]} '
                    f'positive_shells={row["positive_shells"]} '
                    f'r={row["radius"]:.3f} size={row["bytes"]/1024.0:6.1f}KiB pngs={row["png_images"]:2d} '
                    f'mf={row["max_metallic_factor"]:.3f} orm_b={row["raw_orm_blue_max"]:3d} '
                    f'kits={",".join(builders_used)}',
                    flush=True,
                )
                bpy.data.objects.remove(ob, do_unlink=True)
            manifest['factions'][faction] = fac_rows

    man_path = OUT_ROOT / 'faction_scraps.json'
    man_path.write_bytes((json.dumps(manifest, indent=2) + '\n').encode('utf-8'))
    total_bytes = sum(r['bytes'] for rows in manifest['factions'].values() for r in rows)
    total_glbs = sum(len(rows) for rows in manifest['factions'].values())
    print(f'[debris_1362] PASS: exported {total_glbs} kit-sourced faction scrap GLBs ({total_bytes / 1024.0:.1f} KiB total) -> {man_path}', flush=True)


if __name__ == '__main__':
    main()
