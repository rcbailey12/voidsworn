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
from mathutils import Vector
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
                lo=Z['sworn']['lo'],
                hi=_scale_rgb(wear_hi, 0.62),
                accent=wear_hi,
                rough=0.72,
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
                lo=_scale_rgb(trim_hi, 0.45),
                hi=_scale_rgb(cap_lin, 0.60),
                accent=cap_lin,
                rough=0.70,
                metal=float(Z['hmetal']['metal']),
                soot=0.06,
                stack_ref='ZONES.hmetal + CAP',
            ),
        }
    elif faction == 'corsair':
        Z = stack_mod.ZONES
        C = stack_mod.CONCEPT
        blood_hi = _srgb255_to_lin(C['blood'][1])
        bare_lo = _srgb255_to_lin(C['bare'][0])
        steel_hi = _srgb255_to_lin(C['steel'][1])
        zones = {
            'armor': dict(
                style='forged_iron',
                lo=Z['soot']['hi'],
                hi=_blend_rgb(steel_hi, blood_hi, 0.52),
                accent=bare_lo,
                rough=float(Z['blood']['rough']),
                metal=float(Z['soot']['metal']) + 0.04,
                soot=0.68,
                stack_ref='ZONES.soot + ZONES.blood + CONCEPT.steel + CONCEPT.bare',
            ),
            'frame': dict(
                style='forged_iron',
                lo=_scale_rgb(Z['soot2']['hi'], 2.10),
                hi=_scale_rgb(steel_hi, 1.65),
                accent=bare_lo,
                rough=float(Z['iron']['rough']) + 0.16,
                metal=float(Z['iron']['metal']) - 0.10,
                soot=0.65,
                stack_ref='ZONES.iron + ZONES.soot2 + CONCEPT.steel + CONCEPT.bare',
            ),
            'trim': dict(
                style='forged_iron',
                lo=_scale_rgb(steel_hi, 2.00),
                hi=_scale_rgb(bare_lo, 0.60),
                accent=bare_lo,
                rough=0.68,
                metal=float(Z['steel']['metal']),
                soot=0.42,
                stack_ref='ZONES.steel + CONCEPT.bare',
            ),
            'edge': dict(
                style='forged_iron',
                lo=steel_hi,
                hi=_scale_rgb(bare_lo, 0.70),
                accent=bare_lo,
                rough=0.76,
                metal=0.62,
                soot=0.26,
                stack_ref='CONCEPT.steel + CONCEPT.bare',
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
                lo=_clamp_violet_rgb(lilac_hi),
                hi=_clamp_violet_rgb(_scale_rgb(bare_hi, 0.58)),
                accent=_clamp_violet_rgb(_scale_rgb(bare_hi, 0.70)),
                rough=0.70,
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
    slot = zname.rsplit('_', 1)[-1]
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
        rough = np.clip(base_rough + step_line * 0.10 + fine * 0.05, 0.20, 0.85 if slot == 'edge' else 0.60)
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

    if faction in ('chorus', 'ithar'):
        metal = np.zeros_like(rough)
        if faction == 'ithar':
            # Retain mosaic shards in the dark brass-coloured leading.
            if slot == 'trim':
                rgb = _mix_rgb(rgb * 0.58, (0.105, 0.078, 0.044), 0.52)
            rough = np.maximum(rough, 0.38 + 0.14 * fine)
        else:
            rgb = _mix_rgb(rgb, (0.63, 0.55, 0.42), 0.28 if slot in ('edge', 'trim') else 0.10)
    elif slot == 'edge':
        # Broad, dull scuffs across oxidized cuts. Keep Eclipse's violet tint.
        scuff = np.clip(0.54 + macro * 1.35 + fine * 0.42, 0.0, 1.0)
        if faction == 'deathless':
            rgb *= (0.36 + scuff * 0.46)[..., None]
        else:
            steel = np.minimum(rgb * 0.36, 0.056) + (0.060, 0.074, 0.092)
            rgb = _mix_rgb((0.020, 0.024, 0.030), steel, scuff)
        metal = np.minimum(metal, 0.20 + scuff * 0.44)
        rough = np.maximum(rough, 0.88 - scuff * 0.24)
    elif faction == 'deathless':
        rgb *= 0.81 if slot == 'trim' else 0.34
        rough = np.maximum(rough, 0.54 + 0.12 * macro)
    else:
        ash = np.clip(0.22 - macro * 0.66 + fine * 0.15, 0.0, 0.82)
        rgb = _mix_rgb(rgb, (0.018, 0.022, 0.029), ash)
        rough = np.maximum(rough, 0.44 + ash * 0.54)
        metal *= 1.0 - ash * 0.85
    if faction == 'voidsworn' and slot == 'trim':
        rgb = _mix_rgb(rgb, (0.49, 0.294, 0.106), np.clip(.48 + fine * .36, 0, 1))
    elif faction == 'corsair' and slot == 'armor':
        oxide = np.clip(.46 + macro * .85 + fine * .31, 0, 1)
        rgb = _mix_rgb(rgb, (.177, .112, .079), oxide)
        rgb[..., 1] = np.maximum(rgb[..., 1], rgb[..., 0] * .52)
    # Grain, chips and raised fastener rims at the hull kit's secondary scale.
    # Keep the material breakup off the fracture, which carries a dull oxide.
    grit = np.random.default_rng(61362 + seed).standard_normal(xx.shape).astype(np.float32)
    if style in ('forged_iron', 'machined_panel') and slot != 'edge':
        pitch = 8 if faction == 'corsair' else 12
        dx = np.abs(((xx * pitch) % 1) - .5) / pitch
        dy = np.abs(((yy * 4 + .13) % 1) - .5) / 4
        distance = np.hypot(dx, dy)
        ring = np.clip(1 - abs(distance - .013) * 200, 0, 1)
        stud = np.clip(1 - distance * 90, 0, 1)
        chip = np.clip((grit + fine * 2.6 - 1.56) * .72, 0, 1)
        h += .0023 * stud - .0016 * ring - .0007 * chip
        rgb *= (1 - .52 * ring + .065 * grit)[..., None]
        rgb = _mix_rgb(rgb, (.31, .32, .34), .55 * stud + chip * .28)
        rough = np.clip(rough + grit * .036 - .12 * chip, .36, .95)
    elif style in ('dry_bone', 'dry_hide', 'carapace'):
        rgb *= (1 + .12 * grit + .34 * grain)[..., None]
        h += .00039 * grit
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


class Plating:
    """Form the skin, its fittings and the exposed frame in one hull coordinate system."""

    def __init__(self, faction, piece):
        self.faction = faction
        self.piece = piece
        self.slots = ['armor', 'frame', 'trim', 'edge', 'socket']
        self.builders_used = []
        self.subparts = []

    def point(self, x, y, z):
        # x runs along the hull. y is distance around the shell in the flat pattern.
        # Bend every layer together so fasteners stay buried even at the broken rim.
        f = self.faction
        if f == 'ithar':
            x += .20 * math.sin(6 * y) + .19 * y
            z += .085 * math.cos(6 * y) + .15 * x * y
        elif f == 'deathless':
            x += .89 * abs(y) - .22
            z -= .27 * abs(y)
        elif f == 'chorus':
            x += .28 * math.cos(5 * y) - .08
            z += .125 * math.cos(4 * y) + .09 * x
        elif f == 'voidsworn':
            z -= .22 * abs(y)
        elif f == 'corsair':
            x += .19 * y
            z += .065 * math.sin(5 * y) + .10 * x * y
        if self.piece == 'conduit_module':
            # Only a sector of the annulus remains, with its inner lining intact.
            sweep = {'voidsworn': 4.2, 'hegemony': 3.0, 'corsair': 4.55,
                     'chorus': 3.3, 'ithar': 3.62, 'deathless': 2.78}
            a = y * sweep[f] + .34
            r = .46 + z + .11 * x
            return (x * .86, r * math.sin(a), r * math.cos(a))
        if self.piece == 'rib_frame':
            # A swept vane twisted away from its deep, split root.
            return (x * (.82 - .52 * y) + .82 * y, y * 1.32,
                    z * (1.06 - .58 * y) + .56 * max(0, y) + .42 * x * y)
        return (x * 1.13 + .23 * y, y * (1.0 - .27 * x),
                z - .76 * y * y + .23 * x * y)

    def add(self, vf, slot, builder=None):
        if builder and builder not in self.builders_used:
            self.builders_used.append(builder)
        points, faces = vf
        bm = bmesh.new()
        verts = [bm.verts.new(self.point(*p)) for p in points]
        for i, face in enumerate(faces):
            polygon = bm.faces.new([verts[k] for k in face])
            polygon.material_index = self.slots.index(slot if isinstance(slot, str) else slot[i])
        _close_bmesh_subpart(bm, self.slots.index('edge'))
        bmesh.ops.triangulate(bm, faces=list(bm.faces))
        self.subparts.append(bm)

    def course(self, stations, bottom, top, paint, bevel=0, rim=None, torn=False):
        """Loft along (y, left x, right x) stations. Return a solid with cut ends.
        Each shoulder has its own faces, preserving the chamfer at grazing angles.
        """
        vertices, faces, paints = [], [], []
        n = 6 if bevel else 4
        for i, (y, left, right) in enumerate(stations):
            ring = [(left, bottom), (right, bottom)]
            if bevel:
                ring += [(right, top - bevel), (right - bevel, top),
                         (left + bevel, top), (left, top - bevel)]
            else:
                ring += [(right, top), (left, top)]
            vertices.extend((x, y, z) for x, z in ring)
            if i == 0:
                continue
            for k in range(n):
                a = (i - 1) * n + k
                b = (i - 1) * n + (k + 1) % n
                faces.append((a, b, b + n, a + n))
                shade = rim if bevel and k in (2, 4) and rim else paint
                paints.append('edge' if torn and k == n - 1 else shade)
        last = len(vertices) - n
        faces.extend([tuple(range(n)), tuple(range(last, last + n))])
        paints.extend(['edge' if torn else paint, paint])
        self.add((vertices, faces), paints)

    def finish(self, name, mats):
        faction = self.faction
        # Budget at source. Never decimate away the bevel or discard a fitting.
        total = sum(len(sub.faces) for sub in self.subparts)
        if total > MAX_TRIS:
            raise ValueError(f'{name}: {total} triangles exceed {MAX_TRIS}')
        _separate_subparts(self.subparts)
        points = np.array([tuple(v.co) for sub in self.subparts for v in sub.verts])
        centre = Vector((points.min(axis=0) + points.max(axis=0)) * .5)
        scale = TARGET_RADIUS / max((v.co - centre).length for sub in self.subparts for v in sub.verts)
        for sub in self.subparts:
            for v in sub.verts:
                v.co = (v.co - centre) * scale

        # Merge closed 2-manifold subparts into master WITHOUT cross-subpart welding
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
def _break_line(faction, piece):
    # Each station is shared along the sheet, never across its thickness.
    # Rotate the tear pattern between wrecks to avoid repeating the silhouette.
    cuts = [-.77, -.44, -.58, -.29, -.53, -.38, -.72, -.46, -.60]
    offset = (FACTIONS.index(faction) + 3 * PIECES.index(piece)) % len(cuts)
    return cuts[offset:] + cuts[:offset]


def _framework(b, cuts):
    """Split double skin. The shadowed gap is open between the bent webs."""
    vane = b.piece == 'rib_frame'
    cowl = b.piece == 'conduit_module'
    depth = .19 if vane else (.12 if cowl else .155)
    # The inner and outer fracture lines run past each other.
    b.course([(-.52 + .13 * i, cuts[i] + .05, .49 - .10 * abs(i - 4) / 4)
              for i in range(9)], -.061, .006, 'frame', torn=True)
    b.course([(-.49 + .1225 * i, cuts[8 - i] * .83, .55 if cowl else .39 + .055 * math.sin(i))
              for i in range(9)], -depth - .038, -depth, 'socket', torn=True)
    for i, y in enumerate((-.438, -.194, .054, .31, .45)):
        tip = (-.92, -.54, -.79, -.65, -.48)[i]
        # A raked, splintered end exposes the depth of the web.
        b.course([(y - .021, tip, .35), (y + .021, tip + .106, .37)],
                 -depth - .019, -.024, 'frame', torn=True)
        if i in (0, 2, 3) and not cowl:
            b.course([(y - .035, tip + .025, -.14), (y + .035, tip + .13, -.17)],
                     -depth - .027, -depth + .012, 'edge')


def _outer_courses(b, cuts):
    f = b.faction
    cowl = b.piece == 'conduit_module'
    vane = b.piece == 'rib_frame'
    # The three big courses are separately sheared. No painted-on silhouette.
    layout = ((0, 3), (3, 5), (5, 8)) if not vane else ((0, 2), (2, 6), (6, 8))
    for j, (start, end) in enumerate(layout):
        row = []
        for i in range(start, end + 1):
            y = -.52 + .13 * i + (.007 if i == start else -.007 if i == end else 0)
            left = cuts[i] + (.094, -.036, .056)[j]
            right = (.42, .54, .39)[j] if not cowl else .31
            if f == 'deathless':
                right += .19 * (1.0 - abs(i - 4) / 4)
            elif f in ('ithar', 'chorus'):
                right += .14 * math.sin(math.pi * (i - start) / (end - start))
            elif f == 'corsair':
                right -= .055 * (i - start)
            row.append((y, left, right))
        rim = 'trim' if f in ('voidsworn', 'deathless', 'ithar') else 'frame'
        b.course(row, -.032, .064 if j != 1 else .083, 'armor', .025, rim, torn=True)
    if cowl:
        # Split lip, broken out on the near side, plus a dark sleeve inside it.
        b.course([(-.39 + .125 * i, .42 if i > 0 else .49, .63 if i != 6 else .55)
                  for i in range(7)], -.155, .071, 'frame', .042, 'trim', torn=True)
    elif vane:
        # Root cap and a diagonal spar that continues past the break.
        b.course([(-.59, -.31, .23), (-.46, -.54, .56), (-.39, -.36, .53)],
                 -.022, .112, 'frame', .026, 'trim', torn=True)
        b.course([(-.48, -.18, -.07), (-.05, .08, .17), (.49, .27, .32)],
                 .008, .128, 'trim', .016, torn=True)
    else:
        b.course([(-.56, -.18, .29), (-.51, -.77, .56), (-.455, -.51, .44)],
                 -.037, .097, 'frame', .028, 'trim', torn=True)
        b.course([(-.423, -.67, .30), (-.392, -.52, .38)],
                 .031, .082, 'trim', torn=True)


def _hardware(b, kit, plating):
    """Use exterior kit fittings in the same coordinates as the surrounding skin."""
    f = b.faction
    up = Vector((0, 0, 1))
    if f == 'voidsworn':
        # Stepped gold coaming, nested dark inlay and two runs of hull studs.
        for y, size in ((.26, .115), (-.245, .082)):
            for w, z, paint in ((size, .113, 'trim'), (size * .54, .132, 'armor')):
                corners = [(-.38, y - w, z - .038), (.25, y - w, z - .038),
                           (.18, y + w, z - .038), (-.26, y + w, z - .038)]
                plate, _ = kit.plate_slab(corners, up, .038, rivets=False)
                b.add(plate, paint, 'voidsworn.parts.plate_slab')
            for x in (-.20, -.11, -.02, .07):
                b.add(kit._stud((x, y, .124), up, .021), 'trim', 'voidsworn.parts._stud')
        b.course([(-.067, -.23, .25), (.004, -.32, .28), (.07, -.20, .23)],
                 .046, .122, 'trim', .023)
    elif f == 'corsair':
        # Overlapping salvage with a different bolt pitch on each patch.
        for x, y, w, h, paint in ((-.09, .27, .46, .235, 'trim'),
                                  (-.12, -.21, .53, .185, 'frame'), (.02, .018, .30, .16, 'armor')):
            base = [(x - w/2, y - h/2, .056), (x + w/2, y - h/2 + .027, .056),
                    (x + w/2 - .044, y + h/2, .056), (x - w/2, y + h/2, .056)]
            panel, bolts = kit.plate_slab(base, up, .057, rr=.022)
            b.add(panel, paint, 'hullbreakers.parts.plate_slab')
            b.add(bolts, 'edge' if paint == 'trim' else 'trim')
        b.add(plating._slab(Vector((-.18, .04, .085)), up, Vector((1, 0, 0)),
                            Vector((0, 1, 0)), .072, .76, .054, .72, -.046, .061),
              'frame', 'hullbreakers.plating._slab')
    elif f == 'hegemony':
        # Raised shoulder plates leave a recessed slotted service channel between.
        for y in (-.247, .247):
            for x in (-.145, .115):
                corners = [(x + dx, y + dy, .054) for dx, dy in
                           ((-.132, -.113), (.116, -.113), (.116, .074), (.072, .114), (-.132, .114))]
                b.add(kit.panel_slab(corners, up, .052, bevel=.23), 'armor', 'hegemony.parts.panel_slab')
        b.course([(-.102, -.32, .23), (.098, -.27, .24)], .057, .092, 'socket')
        for i in range(5):
            x = -.24 + .092 * i
            b.course([(-.085, x, x + .032), (.083, x + .042, x + .074)],
                     .071, .123, 'trim' if i in (0, 4) else 'frame', .009)
    elif f == 'ithar':
        # Rose-cut petals over the broken coloured glazing.
        for i in range(5):
            y = -.345 + .172 * i
            x = -.063 + .078 * math.sin(i * 2)
            b.add(kit.cut_lens((x, y, .042), up, .096, .15 if i == 2 else .12,
                               sides=5, ry=.096, rz=.334), 'trim' if i in (1, 3) else 'armor',
                  'ithar.parts.cut_lens')
    elif f == 'chorus':
        # Grown, tapering calcified ridges curve across the remaining chitin.
        for i in range(5):
            y = -.346 + i * .173
            pts = [(-.46 + .04 * i, y + .052, .043), (-.19, y, .114),
                   (.052, y - .012, .088), (.31, y + .042, .041)]
            b.add(kit.tube(pts, [.012, .086, .077, .018], n=5, up=up, flat=1.06),
                  'trim' if i % 2 == 0 else 'armor', 'chorus.parts.tube')
    else:
        # Deeply chamfered interlocking facets with broken, cold leading edges.
        for i in range(5):
            y = -.346 + i * .173
            x = -.11 - .56 * abs(y)
            corners = [(x - .23, y, .057), (x + .19, y - .095, .057),
                       (x + .51, y, .057), (x + .16, y + .095, .057)]
            facet, _ = kit.plate_slab(corners, up, .095 if i % 2 == 0 else .054, rivets=False)
            b.add(facet, 'armor', 'eclipse.parts.plate_slab')
            b.course([(y - .014, x + .06, x + .34), (y + .014, x + .01, x + .29)],
                     .082, .158 if i % 2 == 0 else .12, 'trim')


def build_fragment(faction, piece, mats, kit, plating):
    b = Plating(faction, piece)
    cuts = _break_line(faction, piece)
    _framework(b, cuts)
    _outer_courses(b, cuts)
    _hardware(b, kit, plating)
    return b.finish(f'{faction}_{piece}', mats)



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
        winding = collections.Counter()
        degen = 0
        for face, (a, b, c) in enumerate(all_tris):
            ka, kb, kc = keys[a], keys[b], keys[c]
            if ka == kb or kb == kc or kc == ka:
                degen += 1
                continue
            for u, v in ((ka, kb), (kb, kc), (kc, ka)):
                e = (u, v) if u < v else (v, u)
                edge_faces[e].append(face)
                winding[e] += 1 if u < v else -1
        op = sum(1 for faces in edge_faces.values() if len(faces) == 1)
        nm = sum(1 for faces in edge_faces.values() if len(faces) > 2)
        if op or nm or degen or any(winding.values()):
            raise RuntimeError(
                f'{glb_path}: failed binary welded topology at tol={label} '
                f'(open_edges={op}, non_manifold_edges={nm}, degenerate_tris={degen}, '
                f'unbalanced_edges={sum(bool(v) for v in winding.values())})'
            )
        shells = 0
        contacts = []
        for shell, volume in _signed_shells(pts, triangles, edge_faces.values()):
            if not volume > 0:
                raise RuntimeError(f'{glb_path}: {len(shell)}-triangle shell at tol={label} '
                                   f'has invalid signed volume {volume}')
            shells += 1
            if scale == 1e6:
                # A sealed bolt floating above the plate still passes volume and winding.
                coords = pts[triangles[shell]].reshape(-1, 3).tolist()
                faces = [(i, i + 1, i + 2) for i in range(0, len(coords), 3)]
                contacts.append(BVHTree.FromPolygons(coords, faces, all_triangles=True))
        if contacts:
            joined = [contacts.pop()]
            for tree in joined:
                for other in contacts[:]:
                    if tree.overlap(other):
                        joined.append(other)
                        contacts.remove(other)
            if contacts:
                raise RuntimeError(f'{glb_path}: {len(contacts)} disconnected shells')
        worst_open = max(worst_open, op)
        worst_nm = max(worst_nm, nm)
        worst_degen = max(worst_degen, degen)
    return len(all_tris), worst_open, worst_nm, shells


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
        if faction == 'corsair':
            orange |= (r >= 80) & (g < r * 0.68) & (b < r * 0.68)
        if faction not in ('chorus', 'ithar') and mname.endswith('_edge'):
            if rgb_orm[..., 1].min() * pbr.get('roughnessFactor', 1.0) < 0.62 * 255 or rgb_bc.max() > 128:
                raise RuntimeError(f'{glb_path}: {mname} glossy or pale torn metal')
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
    if radius > 1.0 or radius < 0.78:
        raise RuntimeError(f'{out_path}: radius {radius:.4f} outside normalized [0.78, 1.0]')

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
                ob, builders_used = build_fragment(faction, piece, mats, parts_mod, plating_mod)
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
