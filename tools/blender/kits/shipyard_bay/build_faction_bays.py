"""Build, paint, audit, and export the 3 non-industrial faction 3D orbital shipyard bays
(issue 3648, refs 3598, 3245):

  - chorus:      Organic Growth Cradle  -> godot/assets/shipyard/shipyard_bay_chorus.glb
  - eclipse:     Obsidian Monolith Dock -> godot/assets/shipyard/shipyard_bay_eclipse.glb
  - glasswright: Prism Kiln             -> godot/assets/shipyard/shipyard_bay_glasswright.glb

Each bay uses 100% bespoke faction 3D geometry (zero human industrial steel trusses,
zero gravity floors/pedestals, zero texture-only painted construction seams per R549/R558),
seamless periodic PBR tiles calibrated directly from each faction's ship paint stack
(chorus/stack.py, eclipse/stack.py, ithar/stack.py), per-part 9-ray 3D BVH cavity AO
and edge wear in COLOR_0 (bay_wear), and lossless PNG normal, ORM, and emissive maps
verified by binary GLB magic-byte audit (RULEBOOK 3.14).

Run strictly on CPU (PC_GPU_MODE=none):
  $env:PC_GPU_MODE='none'
  blender.exe -b --python-exit-code 1 -P tools/blender/kits/shipyard_bay/build_faction_bays.py -- \
    --bay all --tiles-out $env:TEMP\shipyard_faction_tiles --cpu
"""
import argparse
import importlib.util
import json
import math
import sys
from pathlib import Path

import bmesh
import bpy
import numpy as np
from mathutils import Euler, Matrix, Vector
from mathutils.bvhtree import BVHTree

HERE = Path(__file__).resolve().parent
KITS = HERE.parent
REPO = HERE.parents[3]
SHARED = KITS / 'shared'
R209 = REPO / 'tools' / 'blender' / 'r209'

for p in (HERE, SHARED, R209):
    if str(p) not in sys.path:
        sys.path.insert(0, str(p))

import build_bay_kit as BASE_KIT  # noqa: E402
import paint_stack as PS  # noqa: E402
import parts_chorus as CHORUS_PARTS  # noqa: E402
import parts_eclipse as ECLIPSE_PARTS  # noqa: E402
import parts_glasswright as GLASS_PARTS  # noqa: E402

ALBEDO_RES = 1024
DATA_RES = 512   # lossless PNG resolution for seamless normal and packed ORM tiles
EMIT_RES = 256   # lossless PNG resolution for procedural emissive variation maps
TILE_WORLD = 1.25


# ---------------------------------------------------------------------------
# Load faction stack constants directly (single home per fact, RULEBOOK 0.9)
# ---------------------------------------------------------------------------
def _load_stack(rel_folder: str, mod_name: str):
    spec = importlib.util.spec_from_file_location(mod_name, KITS / rel_folder / 'stack.py')
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


# ---------------------------------------------------------------------------
# True periodic seamless procedural synthesis (own work, CC0, zero R549 stamps)
# ---------------------------------------------------------------------------
def _periodic_fbm(xx, yy, seed=0, freqs=(3, 6, 12, 24, 48), aniso=(1.0, 1.0)):
    """Exact torus-periodic multi-octave fBM field in [-1, 1]."""
    rng = np.random.default_rng(3648 + seed * 131)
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


def _periodic_voronoi(n: int, n_cells: int, seed: int):
    """Exact torus-periodic Voronoi cell field: returns (d1, edge_dist, cell_id, cell_vec)."""
    rng = np.random.default_rng(36480 + seed * 73)
    pts_x = rng.uniform(0.0, 1.0, size=n_cells).astype(np.float32)
    pts_y = rng.uniform(0.0, 1.0, size=n_cells).astype(np.float32)
    # Random per-cell properties (tint hash & 2D facet tilt)
    cell_hash = rng.uniform(0.0, 1.0, size=n_cells).astype(np.float32)
    cell_tx = rng.uniform(-1.0, 1.0, size=n_cells).astype(np.float32)
    cell_ty = rng.uniform(-1.0, 1.0, size=n_cells).astype(np.float32)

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
        better1 = dist < d1
        better2 = (~better1) & (dist < d2)
        d2 = np.where(better1, d1, np.where(better2, dist, d2))
        d1 = np.where(better1, dist, d1)
        cid = np.where(better1, i, cid)

    edge_dist = d2 - d1
    return d1, edge_dist, cell_hash[cid], cell_tx[cid], cell_ty[cid]


def _height_to_normal(height: np.ndarray, strength: float = 1.0) -> np.ndarray:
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


def _save_tile_set(tiles_dir: Path, zname: str, alb: np.ndarray, orm: np.ndarray, nrm: np.ndarray):
    """Save sRGB JPEG albedo + strictly lossless PNG ORM and normal maps (RULEBOOK 3.14)."""
    im_alb = PS.new_image(f'{zname}_albedo', alb.shape[0], True)
    im_alb.pixels.foreach_set(np.ascontiguousarray(alb, dtype=np.float32).ravel())
    im_alb.filepath_raw = str(tiles_dir / f'{zname}_albedo.jpg')
    im_alb.file_format = 'JPEG'
    im_alb.save()
    bpy.data.images.remove(im_alb)

    for ch, arr in (('orm', orm), ('normal', nrm)):
        im = PS.new_image(f'{zname}_{ch}', arr.shape[0], False)
        im.pixels.foreach_set(np.ascontiguousarray(arr, dtype=np.float32).ravel())
        PS.save(im, str(tiles_dir), f'{zname}_{ch}')
        bpy.data.images.remove(im)


def _save_png_srgb(tiles_dir: Path, name: str, arr: np.ndarray):
    im = PS.new_image(name, arr.shape[0], True)
    im.pixels.foreach_set(np.ascontiguousarray(arr, dtype=np.float32).ravel())
    PS.save(im, str(tiles_dir), name)
    bpy.data.images.remove(im)


def _mix_rgb(a, b, f):
    aa = np.asarray(a, dtype=np.float32)
    bb = np.asarray(b, dtype=np.float32)
    ff = np.clip(f, 0.0, 1.0)[..., None]
    return aa * (1.0 - ff) + bb * ff


# ---------------------------------------------------------------------------
# Faction 1: Chorus Organic Growth Cradle tile synthesis (metal=0.0 everywhere)
# ---------------------------------------------------------------------------
def bake_chorus_tiles(tiles_dir: Path):
    tiles_dir.mkdir(parents=True, exist_ok=True)
    S = _load_stack('chorus', 'bay_chorus_stack')

    zones = {
        'chorus_chitin': dict(
            hi=(0.088, 0.064, 0.032), lo=S.PLATE_DARK, accent=(0.185, 0.142, 0.072),
            rough=0.50, rough_span=0.09, kind='chitin',
        ),
        'chorus_bone': dict(
            hi=(0.255, 0.205, 0.110), lo=(0.095, 0.068, 0.034), accent=(0.295, 0.242, 0.138),
            rough=0.60, rough_span=0.08, kind='bone',
        ),
        'chorus_hide': dict(
            hi=(0.148, 0.114, 0.058), lo=(0.046, 0.034, 0.017), accent=(0.172, 0.134, 0.068),
            rough=0.80, rough_span=0.08, kind='hide',
        ),
        'chorus_seam': dict(
            hi=(0.095, 0.026, 0.018), lo=S.SEAM_DEEP, accent=(0.068, 0.018, 0.012),
            rough=0.35, rough_span=0.06, kind='seam',
        ),
        'chorus_membrane': dict(
            hi=(0.088, 0.052, 0.025), lo=(0.028, 0.014, 0.007), accent=S.SEAM_CRIMSON,
            rough=0.88, rough_span=0.04, kind='membrane',
        ),
        'chorus_pore': dict(
            hi=(0.036, 0.016, 0.009), lo=(0.010, 0.004, 0.002), accent=(0.024, 0.010, 0.005),
            rough=0.91, rough_span=0.04, kind='pore',
        ),
    }

    yy_a, xx_a = np.mgrid[0:ALBEDO_RES, 0:ALBEDO_RES].astype(np.float32) / float(ALBEDO_RES)
    yy_d, xx_d = np.mgrid[0:DATA_RES, 0:DATA_RES].astype(np.float32) / float(DATA_RES)
    summary = {}

    for zi, (zname, cfg) in enumerate(zones.items()):
        kind = cfg['kind']
        seed = 100 + zi * 17

        def fields(xx, yy, res_n):
            macro = _periodic_fbm(xx, yy, seed=seed, freqs=(3, 6, 12))
            if kind in ('chitin', 'bone'):
                # Keratin growth striations along one axis + fine fibrous lines across
                grain = _periodic_fbm(xx, yy, seed=seed + 3, freqs=(4, 10, 24, 48), aniso=(0.35, 1.5))
                waves = np.sin((yy * 14.0 + macro * 0.45) * math.tau).astype(np.float32) * 0.5 + 0.5
                d1, _, _, _, _ = _periodic_voronoi(res_n, 44, seed=seed + 9)
                pores = np.clip(1.0 - d1 / 0.032, 0.0, 1.0) ** 2.0
                h = grain * 0.0020 + waves * 0.0012 - pores * 0.0026 + macro * 0.0014
                dark = np.clip(0.45 - macro * 0.25 - grain * 0.22 + pores * 0.65, 0.0, 1.0)
                crest = np.clip((grain * 0.5 + waves * 0.5) * (1.0 - pores), 0.0, 1.0)
                return h, dark, crest, pores
            elif kind in ('hide', 'membrane'):
                # Striated organic hide folds, micro-wrinkles, and breathing pores
                folds = _periodic_fbm(xx, yy, seed=seed + 5, freqs=(4, 8, 16), aniso=(0.5, 1.3))
                fibres = _periodic_fbm(xx, yy, seed=seed + 11, freqs=(12, 24, 48), aniso=(0.4, 1.6))
                d1, ed, _, _, _ = _periodic_voronoi(res_n, 58, seed=seed + 13)
                cracks = np.clip(1.0 - ed / 0.014, 0.0, 1.0)
                pores = np.clip(1.0 - d1 / 0.024, 0.0, 1.0) ** 2.0
                h = folds * 0.0024 + fibres * 0.0012 - cracks * 0.0018 - pores * 0.0020
                dark = np.clip(0.48 - folds * 0.30 + cracks * 0.42 + pores * 0.55, 0.0, 1.0)
                crest = np.clip(folds * 0.5 + 0.35 - cracks * 0.5, 0.0, 1.0)
                return h, dark, crest, np.maximum(cracks, pores)
            else:
                # Deep vascular crimson-umber sinew / pore bore
                vein_n = _periodic_fbm(xx, yy, seed=seed + 7, freqs=(5, 11, 22), aniso=(0.7, 1.2))
                vein_r = np.clip(1.0 - np.abs(vein_n) * 4.5, 0.0, 1.0) ** 1.6
                fine = _periodic_fbm(xx, yy, seed=seed + 15, freqs=(16, 32))
                h = vein_r * 0.0026 + macro * 0.0014 + fine * 0.0008
                dark = np.clip(0.55 - macro * 0.25 - vein_r * 0.35, 0.0, 1.0)
                crest = vein_r
                return h, dark, crest, np.clip(-macro, 0.0, 1.0)

        _, dark_a, crest_a, pit_a = fields(xx_a, yy_a, ALBEDO_RES)
        h_d, dark_d, crest_d, pit_d = fields(xx_d, yy_d, DATA_RES)

        alb_rgb = _mix_rgb(cfg['hi'], cfg['lo'], dark_a)
        alb_rgb = _mix_rgb(alb_rgb, cfg['accent'], crest_a * (0.38 if kind in ('chitin', 'bone', 'seam') else 0.24))
        alb_rgb *= (1.0 - pit_a * 0.28)[..., None]
        alb = np.ones((ALBEDO_RES, ALBEDO_RES, 4), dtype=np.float32)
        alb[..., :3] = np.clip(alb_rgb, 0.0, 1.0)

        orm = np.ones((DATA_RES, DATA_RES, 4), dtype=np.float32)
        orm[..., 0] = np.clip(1.0 - pit_d * 0.24 - dark_d * 0.14, 0.58, 1.0)
        rough = cfg['rough'] + (dark_d - 0.5) * cfg['rough_span'] - crest_d * 0.04
        if kind == 'seam':
            rough = rough - pit_d * 0.05
        orm[..., 1] = np.clip(rough, 0.30, 0.95)
        orm[..., 2] = 0.0  # Strictly zero metal on all Chorus organic materials

        nrm = _height_to_normal(h_d, strength=1.25)
        _save_tile_set(tiles_dir, zname, alb, orm, nrm)
        summary[zname] = dict(mean_rough=round(float(orm[..., 1].mean()), 3), mean_metal=0.0)

    # Lossless PNG organic spore-vein bioluminescence modulation texture (R542 murky olive-amber)
    yy_e, xx_e = np.mgrid[0:EMIT_RES, 0:EMIT_RES].astype(np.float32) / float(EMIT_RES)
    d1, ed, chash, _, _ = _periodic_voronoi(EMIT_RES, 28, seed=901)
    pulse = np.clip(1.0 - d1 / 0.14, 0.0, 1.0)
    veins = np.clip(1.0 - ed / 0.026, 0.0, 1.0)
    mod = np.clip(0.48 + 0.42 * pulse * (0.65 + 0.35 * chash) + 0.25 * veins, 0.28, 1.0)
    emit_tex = np.ones((EMIT_RES, EMIT_RES, 4), dtype=np.float32)
    emit_tex[..., 0] = np.clip(mod * 0.62, 0.0, 1.0)
    emit_tex[..., 1] = np.clip(mod * 0.48, 0.0, 1.0)
    emit_tex[..., 2] = np.clip(mod * 0.065, 0.0, 1.0)
    _save_png_srgb(tiles_dir, 'chorus_bio_emit', emit_tex)
    return summary


# ---------------------------------------------------------------------------
# Faction 2: Eclipse Obsidian Monolith Dock tile synthesis (zero green!)
# ---------------------------------------------------------------------------
def bake_eclipse_tiles(tiles_dir: Path):
    tiles_dir.mkdir(parents=True, exist_ok=True)
    S = _load_stack('eclipse', 'bay_eclipse_stack')

    def epair(k, scale=1.0):
        lo, hi = S.pair(k)
        return tuple(min(1.0, float(c) * scale) for c in lo), tuple(min(1.0, float(c) * scale) for c in hi)

    zones = {
        'eclipse_obsidian': dict(pair=epair('shade', 1.15), rough=0.37, metal=0.20, style='honed'),
        'eclipse_basalt':   dict(pair=epair('shade2', 1.15), rough=0.40, metal=0.28, style='honed'),
        'eclipse_violet':   dict(pair=epair('violet', 1.10), rough=0.34, metal=0.34, style='band'),
        'eclipse_gunv':     dict(pair=epair('gunv', 1.12), rough=0.27, metal=0.86, style='metal'),
        'eclipse_sglass':   dict(pair=epair('sglass', 1.00), rough=0.11, metal=0.04, style='glass'),
        'eclipse_trim':     dict(pair=epair('bare', 0.58), rough=0.25, metal=0.88, style='metal'),
    }

    yy_a, xx_a = np.mgrid[0:ALBEDO_RES, 0:ALBEDO_RES].astype(np.float32) / float(ALBEDO_RES)
    yy_d, xx_d = np.mgrid[0:DATA_RES, 0:DATA_RES].astype(np.float32) / float(DATA_RES)
    summary = {}

    for zi, (zname, cfg) in enumerate(zones.items()):
        lo, hi = cfg['pair']
        style = cfg['style']
        seed = 200 + zi * 19

        def fields(xx, yy):
            # Precision directional obsidian honing + fine satin peen (Gatehouse r20, zero painted grids)
            broad = _periodic_fbm(xx, yy, seed=seed, freqs=(2, 5, 10))
            hone = _periodic_fbm(xx, yy, seed=seed + 3, freqs=(8, 20, 44), aniso=(0.25, 2.0))
            peen = _periodic_fbm(xx, yy, seed=seed + 7, freqs=(24, 48), aniso=(1.0, 1.0))
            if style == 'glass':
                h = broad * 0.00025 + peen * 0.00012
                tone = np.clip(0.5 + broad * 0.18, 0.0, 1.0)
                return h, tone, peen
            amp = 0.00085 if style in ('honed', 'band') else 0.00110
            h = hone * amp + peen * (amp * 0.45) + broad * (amp * 0.35)
            tone = np.clip(0.52 + broad * 0.24 + hone * 0.16 + peen * 0.08, 0.0, 1.0)
            return h, tone, hone

        _, tone_a, hone_a = fields(xx_a, yy_a)
        h_d, tone_d, hone_d = fields(xx_d, yy_d)

        alb = np.ones((ALBEDO_RES, ALBEDO_RES, 4), dtype=np.float32)
        alb[..., :3] = np.clip(_mix_rgb(lo, hi, tone_a), 0.0, 1.0)

        orm = np.ones((DATA_RES, DATA_RES, 4), dtype=np.float32)
        orm[..., 0] = np.clip(0.92 + tone_d * 0.08, 0.72, 1.0)
        orm[..., 1] = np.clip(cfg['rough'] + (0.5 - tone_d) * 0.07 + hone_d * 0.03, 0.08, 0.65)
        orm[..., 2] = np.clip(cfg['metal'] + hone_d * 0.03, 0.0, 0.94)

        nrm = _height_to_normal(h_d, strength=1.10)
        _save_tile_set(tiles_dir, zname, alb, orm, nrm)
        summary[zname] = dict(mean_rough=round(float(orm[..., 1].mean()), 3), mean_metal=round(float(orm[..., 2].mean()), 3))

    # Lossless PNG cold violet-white phase corona arc modulation map (zero green dominance!)
    yy_e, xx_e = np.mgrid[0:EMIT_RES, 0:EMIT_RES].astype(np.float32) / float(EMIT_RES)
    arc = _periodic_fbm(xx_e, yy_e, seed=902, freqs=(2, 5, 10), aniso=(0.5, 1.5))
    shimmer = np.clip(0.68 + 0.32 * arc, 0.42, 1.0)
    emit_tex = np.ones((EMIT_RES, EMIT_RES, 4), dtype=np.float32)
    emit_tex[..., 0] = np.clip(shimmer * 0.78, 0.0, 1.0)
    emit_tex[..., 1] = np.clip(shimmer * 0.56, 0.0, 1.0)
    emit_tex[..., 2] = np.clip(shimmer * 1.00, 0.0, 1.0)
    _save_png_srgb(tiles_dir, 'eclipse_corona_emit', emit_tex)
    return summary


# ---------------------------------------------------------------------------
# Faction 3: Glasswright Prism Kiln tile synthesis (blown pearl + cut prisms)
# ---------------------------------------------------------------------------
def bake_glasswright_tiles(tiles_dir: Path):
    tiles_dir.mkdir(parents=True, exist_ok=True)
    S = _load_stack('ithar', 'bay_ithar_stack')
    P = S.LOOK['pearl']

    zones = {
        'glass_pearl':      dict(kind='pearl', base=P['base'], tones=P['tones'], iris=P['iris'], rough=0.28, metal=0.64),
        'glass_champagne':  dict(kind='champagne', base=(0.94, 0.82, 0.68), tones=P['tones'], iris=P['iris'], rough=0.24, metal=0.56),
        'glass_silver':     dict(kind='silver', base=S.LOOK['silver']['base'], rough=0.28, metal=0.96),
        'glass_prism_gold': dict(kind='prism', deep=S.TONES['amber'][0], hot=S.TONES['amber'][1], rough=0.16, metal=0.0),
        'glass_prism_cyan': dict(kind='prism', deep=(0.04, 0.24, 0.44), hot=(0.30, 0.88, 0.86), rough=0.14, metal=0.0),
        'glass_smoke':      dict(kind='smoke', base=S.LOOK['smoke']['base'], rough=0.22, metal=0.0),
    }

    yy_a, xx_a = np.mgrid[0:ALBEDO_RES, 0:ALBEDO_RES].astype(np.float32) / float(ALBEDO_RES)
    yy_d, xx_d = np.mgrid[0:DATA_RES, 0:DATA_RES].astype(np.float32) / float(DATA_RES)
    summary = {}

    for zi, (zname, cfg) in enumerate(zones.items()):
        kind = cfg['kind']
        seed = 300 + zi * 23

        if kind in ('pearl', 'champagne'):
            # Smooth combed Venetian drawn-cane nacre silk strands with rose-lilac-aqua sheen (R572)
            def nacre_fields(xx, yy):
                wander = 0.045 * np.sin((yy * 4.0 + xx * 2.0) * math.tau)
                strands = np.sin(((xx * 18.0 + wander) * math.tau)).astype(np.float32) * 0.5 + 0.5
                silk = _periodic_fbm(xx, yy, seed=seed, freqs=(14, 30), aniso=(2.2, 0.25))
                iris_f = _periodic_fbm(xx, yy, seed=seed + 5, freqs=(2, 4)) * 0.5 + 0.5
                h = strands * 0.00042 + silk * 0.00028
                return h, strands, silk, iris_f

            _, str_a, silk_a, iris_a = nacre_fields(xx_a, yy_a)
            h_d, str_d, silk_d, _ = nacre_fields(xx_d, yy_d)

            t0 = cfg['base']
            t1 = cfg['tones'][1] if kind == 'pearl' else (0.86, 0.72, 0.56)
            col = _mix_rgb(t0, t1, str_a * 0.55 + np.clip(silk_a * 0.35 + 0.25, 0.0, 1.0) * 0.45)
            # Subtle iridescent rose-lilac-aqua sheen from ithar/stack.py LOOK['pearl']['iris']
            iris_col = _mix_rgb(cfg['iris'][1], cfg['iris'][3], iris_a)
            col = _mix_rgb(col, iris_col, 0.22 * (0.4 + 0.6 * str_a))
            alb = np.ones((ALBEDO_RES, ALBEDO_RES, 4), dtype=np.float32)
            alb[..., :3] = np.clip(col, 0.0, 1.0)

            orm = np.ones((DATA_RES, DATA_RES, 4), dtype=np.float32)
            orm[..., 0] = np.clip(0.94 + str_d * 0.06, 0.85, 1.0)
            orm[..., 1] = np.clip(cfg['rough'] + silk_d * 0.04 - str_d * 0.03, 0.14, 0.45)
            orm[..., 2] = np.clip(cfg['metal'] + str_d * 0.05, 0.45, 0.82)
            nrm = _height_to_normal(h_d, strength=0.85)

        elif kind == 'prism':
            # Cut translucent-feel faceted stained kiln glass with true flat per-cell tilted facet normals!
            _, ed_a, ch_a, _, _ = _periodic_voronoi(ALBEDO_RES, 42, seed=seed)
            _, ed_d, ch_d, tx_d, ty_d = _periodic_voronoi(DATA_RES, 42, seed=seed)
            ripple_a = _periodic_fbm(xx_a, yy_a, seed=seed + 9, freqs=(12, 24)) * 0.5 + 0.5
            # Subtle silver-dark cames between cut prism facets (not industrial bolts!)
            open_a = np.clip((ed_a - 0.004) / 0.008, 0.0, 1.0)
            open_d = np.clip((ed_d - 0.004) / 0.008, 0.0, 1.0)

            body = _mix_rgb(cfg['deep'], cfg['hot'], np.clip(0.28 + 0.58 * ch_a + 0.14 * ripple_a, 0.0, 1.0))
            came_col = np.array([0.08, 0.075, 0.085], dtype=np.float32)
            alb = np.ones((ALBEDO_RES, ALBEDO_RES, 4), dtype=np.float32)
            alb[..., :3] = np.clip(came_col * (1.0 - open_a[..., None]) + body * open_a[..., None], 0.0, 1.0)

            orm = np.ones((DATA_RES, DATA_RES, 4), dtype=np.float32)
            orm[..., 0] = np.clip(0.76 + 0.24 * open_d, 0.65, 1.0)
            orm[..., 1] = np.clip(cfg['rough'] + (1.0 - open_d) * 0.24 + (ch_d - 0.5) * 0.07, 0.08, 0.50)
            orm[..., 2] = np.clip((1.0 - open_d) * 0.72, 0.0, 0.85)  # subtle metallic cames, pure glass cells

            # True flat cut-prism facet normals per Voronoi crystal cell
            nx = tx_d * 0.28 * open_d
            ny = ty_d * 0.28 * open_d
            nz = np.ones_like(nx, dtype=np.float32)
            inv = 1.0 / np.maximum(np.sqrt(nx * nx + ny * ny + nz * nz), 1e-6)
            nrm = np.ones((DATA_RES, DATA_RES, 4), dtype=np.float32)
            nrm[..., 0] = np.clip(nx * inv * 0.5 + 0.5, 0.0, 1.0)
            nrm[..., 1] = np.clip(ny * inv * 0.5 + 0.5, 0.0, 1.0)
            nrm[..., 2] = np.clip(nz * inv * 0.5 + 0.5, 0.0, 1.0)

        elif kind == 'silver':
            twist_a = _periodic_fbm(xx_a, yy_a, seed=seed, freqs=(10, 24), aniso=(0.4, 2.0))
            twist_d = _periodic_fbm(xx_d, yy_d, seed=seed, freqs=(10, 24), aniso=(0.4, 2.0))
            alb = np.ones((ALBEDO_RES, ALBEDO_RES, 4), dtype=np.float32)
            base = np.asarray(cfg['base'], dtype=np.float32)
            alb[..., :3] = np.clip(base * (0.94 + 0.06 * twist_a[..., None]), 0.0, 1.0)
            orm = np.ones((DATA_RES, DATA_RES, 4), dtype=np.float32)
            orm[..., 0] = 0.96
            orm[..., 1] = np.clip(cfg['rough'] + twist_d * 0.04, 0.18, 0.40)
            orm[..., 2] = cfg['metal']
            nrm = _height_to_normal(twist_d * 0.00055, strength=0.9)

        else:
            # Smoked dark optical glass
            rip_a = _periodic_fbm(xx_a, yy_a, seed=seed, freqs=(6, 14))
            rip_d = _periodic_fbm(xx_d, yy_d, seed=seed, freqs=(6, 14))
            alb = np.ones((ALBEDO_RES, ALBEDO_RES, 4), dtype=np.float32)
            base = np.asarray(cfg['base'], dtype=np.float32)
            alb[..., :3] = np.clip(base * (0.88 + 0.18 * (rip_a * 0.5 + 0.5)[..., None]), 0.0, 1.0)
            orm = np.ones((DATA_RES, DATA_RES, 4), dtype=np.float32)
            orm[..., 0] = 0.94
            orm[..., 1] = np.clip(cfg['rough'] + rip_d * 0.04, 0.12, 0.34)
            orm[..., 2] = 0.0
            nrm = _height_to_normal(rip_d * 0.0006, strength=0.85)

        _save_tile_set(tiles_dir, zname, alb, orm, nrm)
        summary[zname] = dict(mean_rough=round(float(orm[..., 1].mean()), 3), mean_metal=round(float(orm[..., 2].mean()), 3))

    # Lossless PNG faceted warm gold-cyan kiln refraction caustic map
    _, ed_e, ch_e, _, _ = _periodic_voronoi(EMIT_RES, 34, seed=903)
    open_e = np.clip((ed_e - 0.004) / 0.012, 0.0, 1.0)
    gold_rgb = _mix_rgb((0.72, 0.42, 0.08), (1.0, 0.78, 0.30), ch_e) * (0.45 + 0.55 * open_e[..., None])
    cyan_rgb = _mix_rgb((0.14, 0.62, 0.68), (0.48, 0.98, 0.88), ch_e) * (0.45 + 0.55 * open_e[..., None])
    g_tex = np.ones((EMIT_RES, EMIT_RES, 4), dtype=np.float32)
    g_tex[..., :3] = np.clip(gold_rgb, 0.0, 1.0)
    c_tex = np.ones((EMIT_RES, EMIT_RES, 4), dtype=np.float32)
    c_tex[..., :3] = np.clip(cyan_rgb, 0.0, 1.0)
    _save_png_srgb(tiles_dir, 'glass_emit_gold_map', g_tex)
    _save_png_srgb(tiles_dir, 'glass_emit_cyan_map', c_tex)
    return summary


# ---------------------------------------------------------------------------
# Faction registry (geometry module, zones, emissives, Look metadata)
# ---------------------------------------------------------------------------
BAY_CONFIGS = {
    'chorus': dict(
        root_name='shipyard_bay_chorus',
        paint_stack='chorus',
        out_rel='godot/assets/shipyard/shipyard_bay_chorus.glb',
        parts_mod=CHORUS_PARTS,
        baker=bake_chorus_tiles,
        zones=('chorus_chitin', 'chorus_bone', 'chorus_hide', 'chorus_seam', 'chorus_membrane', 'chorus_pore'),
        extras=dict(authored_look=1, rim_soft=True, ao_light=0.45, paint_stack='chorus'),
        wear_style='chorus',
        emissives=dict(
            chorus_bio_olive=dict(base=(0.12, 0.09, 0.015), emit=(0.56, 0.44, 0.060), strength=0.82, rough=0.28, map='chorus_bio_emit.png'),
            chorus_bio_amber=dict(base=(0.16, 0.07, 0.012), emit=(0.74, 0.38, 0.055), strength=0.88, rough=0.26, map=None),
        ),
    ),
    'eclipse': dict(
        root_name='shipyard_bay_eclipse',
        paint_stack='deathless',
        out_rel='godot/assets/shipyard/shipyard_bay_eclipse.glb',
        parts_mod=ECLIPSE_PARTS,
        baker=bake_eclipse_tiles,
        zones=('eclipse_obsidian', 'eclipse_basalt', 'eclipse_violet', 'eclipse_gunv', 'eclipse_sglass', 'eclipse_trim'),
        extras=dict(authored_look=1, rim_soft=True, rim=0.40, rim_tint=0.0, ao_light=0.40, paint_stack='deathless'),
        wear_style='eclipse',
        emissives=dict(
            eclipse_corona=dict(base=(0.06, 0.04, 0.10), emit=(0.76, 0.56, 1.00), strength=0.76, rough=0.14, map='eclipse_corona_emit.png'),
            eclipse_indigo=dict(base=(0.04, 0.02, 0.09), emit=(0.48, 0.22, 1.00), strength=0.68, rough=0.16, map=None),
            eclipse_whitegold=dict(base=(0.18, 0.15, 0.10), emit=(1.00, 0.88, 0.62), strength=0.66, rough=0.14, map=None),
        ),
    ),
    'glasswright': dict(
        root_name='shipyard_bay_glasswright',
        paint_stack='ithar',
        out_rel='godot/assets/shipyard/shipyard_bay_glasswright.glb',
        parts_mod=GLASS_PARTS,
        baker=bake_glasswright_tiles,
        zones=('glass_pearl', 'glass_champagne', 'glass_silver', 'glass_prism_gold', 'glass_prism_cyan', 'glass_smoke'),
        extras=dict(authored_look=1, ao_light=0.25, paint_stack='ithar'),
        wear_style='glasswright',
        emissives=dict(
            glass_emit_gold=dict(base=(0.24, 0.14, 0.03), emit=(1.00, 0.68, 0.18), strength=0.80, rough=0.10, map='glass_emit_gold_map.png'),
            glass_emit_cyan=dict(base=(0.05, 0.22, 0.20), emit=(0.30, 0.94, 0.82), strength=0.78, rough=0.10, map='glass_emit_cyan_map.png'),
            glass_emit_prism=dict(base=(0.30, 0.28, 0.24), emit=(0.98, 0.94, 0.86), strength=0.82, rough=0.08, map=None),
        ),
    ),
}


# ---------------------------------------------------------------------------
# Material, mesh, BVH wear/AO, export & CPU preview assembly
# ---------------------------------------------------------------------------
def _load_faction_images(tiles_dir: Path, cfg: dict):
    loaded = {}
    for zname in cfg['zones']:
        loaded[zname] = {}
        for ch in ('albedo', 'orm', 'normal'):
            ext = 'jpg' if ch == 'albedo' else 'png'
            fpath = tiles_dir / f'{zname}_{ch}.{ext}'
            if not fpath.exists():
                raise FileNotFoundError(f'Missing baked tile map: {fpath}')
            im = bpy.data.images.load(str(fpath))
            im.name = f'{zname}_{ch}'
            im.colorspace_settings.name = 'sRGB' if ch == 'albedo' else 'Non-Color'
            im.pack()
            loaded[zname][ch] = im
    loaded['_emit'] = {}
    for ename, ecfg in cfg['emissives'].items():
        mfile = ecfg.get('map')
        if mfile:
            epath = tiles_dir / mfile
            if not epath.exists():
                raise FileNotFoundError(f'Missing baked emissive map: {epath}')
            im = bpy.data.images.load(str(epath))
            im.name = ename + '_emit'
            im.colorspace_settings.name = 'sRGB'
            im.pack()
            loaded['_emit'][ename] = im
    return loaded


def _build_faction_materials(tile_images: dict, cfg: dict):
    mats = {}
    gltf_grp = bpy.data.node_groups.get('glTF Material Output')
    if gltf_grp is None:
        gltf_grp = bpy.data.node_groups.new('glTF Material Output', 'ShaderNodeTree')
        gltf_grp.interface.new_socket(name='Occlusion', in_out='INPUT', socket_type='NodeSocketFloat')

    for zname in cfg['zones']:
        maps = tile_images[zname]
        m = bpy.data.materials.new(zname)
        m.use_nodes = True
        for k, v in cfg['extras'].items():
            m[k] = v
        m['tile_world_units'] = TILE_WORLD

        nt = m.node_tree
        bs = nt.nodes.get('Principled BSDF')
        tex = {}
        for ch, im in maps.items():
            node = nt.nodes.new('ShaderNodeTexImage')
            node.image = im
            node.extension = 'REPEAT'
            tex[ch] = node

        vcol = nt.nodes.new('ShaderNodeVertexColor')
        vcol.layer_name = 'bay_wear'
        mul = nt.nodes.new('ShaderNodeMix')
        mul.data_type = 'RGBA'
        mul.blend_type = 'MULTIPLY'
        mul.inputs['Factor'].default_value = 1.0
        nt.links.new(tex['albedo'].outputs['Color'], mul.inputs['A'])
        nt.links.new(vcol.outputs['Color'], mul.inputs['B'])
        nt.links.new(mul.outputs['Result'], bs.inputs['Base Color'])

        sep = nt.nodes.new('ShaderNodeSeparateColor')
        nt.links.new(tex['orm'].outputs['Color'], sep.inputs['Color'])
        nt.links.new(sep.outputs['Green'], bs.inputs['Roughness'])
        nt.links.new(sep.outputs['Blue'], bs.inputs['Metallic'])

        occ_node = nt.nodes.new('ShaderNodeGroup')
        occ_node.node_tree = gltf_grp
        nt.links.new(sep.outputs['Red'], occ_node.inputs['Occlusion'])

        nrm = nt.nodes.new('ShaderNodeNormalMap')
        nrm.inputs['Strength'].default_value = 0.90
        nt.links.new(tex['normal'].outputs['Color'], nrm.inputs['Color'])
        nt.links.new(nrm.outputs['Normal'], bs.inputs['Normal'])
        mats[zname] = m

    for ename, ecfg in cfg['emissives'].items():
        m = bpy.data.materials.new(ename)
        m.use_nodes = True
        for k, v in cfg['extras'].items():
            m[k] = v
        m['ps_glow'] = 1
        nt = m.node_tree
        bs = nt.nodes.get('Principled BSDF')
        bs.inputs['Base Color'].default_value = (*ecfg['base'], 1.0)
        bs.inputs['Roughness'].default_value = ecfg['rough']
        bs.inputs['Metallic'].default_value = 0.0
        if ename in tile_images['_emit']:
            etex = nt.nodes.new('ShaderNodeTexImage')
            etex.image = tile_images['_emit'][ename]
            etex.extension = 'REPEAT'
            nt.links.new(etex.outputs['Color'], bs.inputs['Emission Color'])
        else:
            bs.inputs['Emission Color'].default_value = (*ecfg['emit'], 1.0)
        bs.inputs['Emission Strength'].default_value = ecfg['strength']
        mats[ename] = m

    return mats


def _create_part_object(name: str, part, mats: dict, parent):
    """Build one clean multi-material Blender mesh with per-component smooth/flat shading and sharp-angle splits."""
    by_mat = {}
    for comp in part.comps:
        mname = comp['mat']
        if mname not in mats:
            raise RuntimeError(f'Unknown material {mname} in part {name}')
        verts, faces, smooths = by_mat.setdefault(mname, ([], [], []))
        off = len(verts)
        cverts = [tuple(Vector(v)) for v in comp['verts']]
        verts.extend(cverts)
        sm = bool(comp.get('smooth', False))
        for f in comp['faces']:
            faces.append(tuple(off + idx for idx in f))
            smooths.append(sm)

    all_verts = []
    all_faces = []
    face_mats = []
    face_smooth = []
    mat_list = list(by_mat.keys())
    for mi, mname in enumerate(mat_list):
        verts, faces, smooths = by_mat[mname]
        off = len(all_verts)
        all_verts.extend(verts)
        for f, sm in zip(faces, smooths):
            if len(set(f)) >= 3:
                all_faces.append(tuple(off + idx for idx in f))
                face_mats.append(mi)
                face_smooth.append(sm)

    me = bpy.data.meshes.new(name)
    me.from_pydata(all_verts, [], all_faces)
    for mname in mat_list:
        me.materials.append(mats[mname])
    for poly, mi, sm in zip(me.polygons, face_mats, face_smooth):
        poly.material_index = mi
        poly.use_smooth = sm

    bm = bmesh.new()
    bm.from_mesh(me)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    # Split creases > 54 deg between smooth faces so curved ribs & end-caps export clean normals
    sharp = [
        e for e in bm.edges
        if len(e.link_faces) == 2
        and (e.link_faces[0].smooth or e.link_faces[1].smooth)
        and e.calc_face_angle(0.0) > math.radians(54.0)
    ]
    if sharp:
        bmesh.ops.split_edges(bm, edges=sharp)
    bm.to_mesh(me)
    bm.free()
    me.validate()
    me.update()

    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    ob.parent = parent
    return ob


def _bake_faction_uv_and_wear(ob, cfg: dict):
    """Assign world-scale box UVs and 9-ray BVH cavity AO + faction-calibrated bevel accents into COLOR_0."""
    me = ob.data
    me.uv_layers.new(name='bay_tile_uv')
    me.color_attributes.new(name='bay_wear', type='FLOAT_COLOR', domain='CORNER')
    uv_layer = me.uv_layers['bay_tile_uv']
    ca = me.color_attributes['bay_wear']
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

    z_vals = [v.co.z for v in me.vertices]
    z_min, z_max = min(z_vals), max(z_vals)
    z_span = max(z_max - z_min, 1e-4)

    n_loops = len(me.loops)
    uvs = np.zeros((n_loops, 2), dtype=np.float32)
    cols = np.ones((n_loops, 4), dtype=np.float32)

    emissive_names = set(cfg['emissives'].keys())
    wstyle = cfg['wear_style']

    for p in me.polygons:
        n = p.normal
        axis = max(range(3), key=lambda k: abs(n[k]))
        u_ax, v_ax = ((1, 2), (2, 0), (0, 1))[axis]
        sign = 1.0 if n[axis] >= 0.0 else -1.0

        c = p.center
        t1 = n.cross(Vector((0.0, 0.0, 1.0)))
        if t1.length < 0.1:
            t1 = n.cross(Vector((0.0, 1.0, 0.0)))
        t1.normalize()
        t2 = n.cross(t1)

        mname = me.materials[p.material_index].name if p.material_index < len(me.materials) else ''
        is_emissive = mname in emissive_names

        cavity = 1.0
        if not is_emissive:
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
                if tree.ray_cast(c + n * 0.004, rd, 0.40)[0] is not None:
                    hits += 1
            cavity = 1.0 - hits * (0.042 if wstyle == 'glasswright' else 0.058)

        bevel = 1.0 - max(abs(n.x), abs(n.y), abs(n.z))

        for li in p.loop_indices:
            vi = me.loops[li].vertex_index
            co = verts_co[vi]
            uvs[li, 0] = co[u_ax] / TILE_WORLD
            uvs[li, 1] = co[v_ax] / TILE_WORLD * sign

            if is_emissive:
                cols[li] = (1.0, 1.0, 1.0, 1.0)
                continue

            edge_dot = max(0.0, min(1.0, n.dot(v_smooth[vi])))
            edge_wear = (1.0 - edge_dot) * 0.24 + bevel * 0.16
            z_norm = (co.z - z_min) / z_span

            if wstyle == 'chorus':
                # Warm organic ridge brightening (weathered ochre crests) and deep warm crevices
                val = cavity * (0.86 + 0.14 * z_norm)
                r = min(1.14, val * (1.0 - edge_wear) + 1.12 * edge_wear)
                g = min(1.10, val * (1.0 - edge_wear) + 1.06 * edge_wear)
                b = min(1.02, val * (1.0 - edge_wear) + 0.94 * edge_wear)
                cols[li] = (max(0.45, r), max(0.42, g), max(0.38, b), 1.0)
            elif wstyle == 'eclipse':
                # Crisp cold lilac-violet bevel edge highlights on dark obsidian monoliths
                val = cavity * (0.88 + 0.12 * z_norm)
                r = min(1.12, val * (1.0 - edge_wear) + 1.08 * edge_wear)
                g = min(1.08, val * (1.0 - edge_wear) + 1.02 * edge_wear)
                b = min(1.18, val * (1.0 - edge_wear) + 1.18 * edge_wear)
                cols[li] = (max(0.44, r), max(0.42, g), max(0.48, b), 1.0)
            else:
                # Glasswrights: spotless pearl & prism optical depth (no dirt/grime, soft cool rose-lilac recess)
                val = cavity * (0.94 + 0.06 * z_norm)
                r = min(1.04, val * 1.00 + edge_wear * 0.05)
                g = min(1.04, val * 0.99 + edge_wear * 0.05)
                b = min(1.06, val * 1.02 + edge_wear * 0.06)
                cols[li] = (max(0.68, r), max(0.66, g), max(0.70, b), 1.0)

    uv_layer.data.foreach_set('uv', uvs.ravel())
    ca.data.foreach_set('color', cols.ravel())


def build_faction_bay(bay_key: str, tiles_dir: Path, out_path: Path, reuse_tiles: bool = False,
                      preview_dir: Path = None, use_cpu: bool = True):
    cfg = BAY_CONFIGS[bay_key]
    sub_tiles = tiles_dir / bay_key

    bpy.ops.wm.read_factory_settings(use_empty=True)
    if not reuse_tiles:
        tile_report = cfg['baker'](sub_tiles)
        (sub_tiles / 'tiles_report.json').write_text(json.dumps(tile_report, indent=2) + '\n', encoding='utf-8')
        print(f'[bay:{bay_key}] synthesized {len(tile_report)} seamless PBR tile sets', flush=True)

    bpy.ops.wm.read_factory_settings(use_empty=True)
    tile_images = _load_faction_images(sub_tiles, cfg)
    mats = _build_faction_materials(tile_images, cfg)

    root = bpy.data.objects.new(cfg['root_name'], None)
    bpy.context.scene.collection.objects.link(root)
    root['kit'] = cfg['root_name']
    root['issue'] = 3648
    root['paint_stack'] = cfg['paint_stack']

    objs = {}
    stats = {}
    for name, builder in cfg['parts_mod'].BUILDERS.items():
        part = builder()
        ob = _create_part_object(name, part, mats, root)
        _bake_faction_uv_and_wear(ob, cfg)
        ob.data.calc_loop_triangles()
        tris = len(ob.data.loop_triangles)
        objs[name] = ob
        stats[name] = dict(verts=len(ob.data.vertices), tris=tris, mats=[m.name for m in ob.data.materials])
        print(f'[bay:{bay_key}] part {name:24s} verts={len(ob.data.vertices):5d} tris={tris:5d}', flush=True)

    BASE_KIT.export_glb(root, objs, out_path)
    total_tris = sum(v['tris'] for v in stats.values())
    print(f'[bay:{bay_key}] total parts={len(stats)} total_tris={total_tris}', flush=True)

    if preview_dir is not None:
        render_faction_preview(bay_key, objs, preview_dir, use_cpu=use_cpu)

    return dict(bay=bay_key, glb=str(out_path), bytes=out_path.stat().st_size,
                part_count=len(stats), total_tris=total_tris, parts=stats)


def render_faction_preview(bay_key: str, objs: dict, preview_dir: Path, use_cpu: bool = True):
    """Assemble the exact zero-G faction bay layout and render a CPU Cycles inspection shot."""
    preview_dir.mkdir(parents=True, exist_ok=True)
    sc = bpy.context.scene
    BASE_KIT._set_cycles_device(16 if use_cpu else 24, use_cpu)
    sc.cycles.use_denoising = True
    sc.view_settings.view_transform = 'AgX'
    sc.view_settings.look = 'None'

    bg_cols = {
        'chorus': (0.042, 0.046, 0.018, 1.0),
        'eclipse': (0.036, 0.018, 0.068, 1.0),
        'glasswright': (0.025, 0.042, 0.072, 1.0),
    }
    world = bpy.data.worlds.new(f'BayPreviewWorld_{bay_key}')
    sc.world = world
    world.use_nodes = True
    bg = world.node_tree.nodes.get('Background')
    bg.inputs['Color'].default_value = bg_cols[bay_key]
    bg.inputs['Strength'].default_value = 0.65

    for ob in objs.values():
        ob.hide_render = True
        ob.hide_viewport = True

    def place(part_name, pos_g, scale=(1.0, 1.0, 1.0), yaw_deg=0.0):
        bx, by, bz = pos_g[0], -pos_g[2], pos_g[1]
        dup = objs[part_name].copy()
        dup.parent = None
        dup.hide_render = False
        dup.hide_viewport = False
        dup.location = (bx, by, bz)
        dup.scale = (scale[0], scale[2], scale[1])
        dup.rotation_euler = Euler((0.0, 0.0, math.radians(yaw_deg)), 'XYZ')
        sc.collection.objects.link(dup)
        return dup

    def place_aimed(part_name, pos_g, target_g, scale=(1.0, 1.0, 1.0)):
        from_b = Vector((pos_g[0], -pos_g[2], pos_g[1]))
        to_b = Vector((target_g[0], -target_g[2], target_g[1]))
        d = (to_b - from_b).normalized()
        up = Vector((0, 0, 1)) if abs(d.z) < 0.94 else Vector((1, 0, 0))
        right = d.cross(up).normalized()
        real_up = right.cross(d).normalized()
        rm = Matrix((
            (right.x, d.x, real_up.x, 0),
            (right.y, d.y, real_up.y, 0),
            (right.z, d.z, real_up.z, 0),
            (0, 0, 0, 1),
        ))
        dup = objs[part_name].copy()
        dup.parent = None
        dup.hide_render = False
        dup.hide_viewport = False
        dup.matrix_world = Matrix.Translation(from_b) @ rm @ Matrix.Diagonal((scale[0], scale[2], scale[1], 1.0))
        sc.collection.objects.link(dup)

    def place_span(part_name, a_g, b_g, width=0.26, bays=-1):
        a = Vector((a_g[0], -a_g[2], a_g[1]))
        b = Vector((b_g[0], -b_g[2], b_g[1]))
        d = b - a
        length = d.length
        if length < 0.01:
            return
        nb = bays if bays > 0 else max(1, int(round(length / (width * 2.5))))
        seg_len = length / nb
        ax = d.normalized()
        up = Vector((0, 0, 1)) if abs(ax.z) < 0.94 else Vector((1, 0, 0))
        right = ax.cross(up).normalized()
        real_up = right.cross(ax).normalized()
        rm = Matrix((
            (right.x, ax.x, real_up.x, 0),
            (right.y, ax.y, real_up.y, 0),
            (right.z, ax.z, real_up.z, 0),
            (0, 0, 0, 1),
        ))
        ws = width / 0.26
        for i in range(nb):
            mid = a.lerp(b, (i + 0.5) / nb)
            dup = objs[part_name].copy()
            dup.parent = None
            dup.hide_render = False
            dup.hide_viewport = False
            dup.matrix_world = Matrix.Translation(mid) @ rm @ Matrix.Diagonal((ws, seg_len, ws, 1.0))
            sc.collection.objects.link(dup)

    side, top, floor_y, back, near = 3.87, 2.41, -1.70, -3.60, 4.40
    mid_y = floor_y + (top - floor_y) * 0.56
    arch_cy = (top + floor_y) * 0.5
    arch_sy = (top - floor_y) * 0.5 / 2.05
    bridge_sx = side / 3.0
    tower_h = top - floor_y - 0.2

    if bay_key == 'chorus':
        for az in (back, -1.85, -0.35, 1.15):
            for sx, yaw in ((1.0, 0.0), (-1.0, 180.0)):
                place('chorus_cradle_rib', (sx * side, arch_cy, az), (1.0, arch_sy, 1.0), yaw_deg=yaw)
        for bz in (back, -1.0):
            place('chorus_overhead_arch', (0.0, top, bz), (bridge_sx, 1.0, 1.0))
        for sx in (-1.0, 1.0):
            place_span('chorus_spine_segment', (sx * side, floor_y, back), (sx * side, floor_y, near), 0.28)
            place_span('chorus_spine_segment', (sx * side, top, back), (sx * side, top, 1.4), 0.26)
            place('chorus_brood_pillar', (sx * (side + 0.45), (top + floor_y - 0.2) * 0.5, back - 0.1),
                  (1.0, tower_h / 4.0, 1.0), yaw_deg=(0.0 if sx > 0 else 180.0))
            place('chorus_spore_lantern', (sx * (side + 0.55), top - 0.08, back + 0.15), (0.9, 0.9, 0.9))
            for pz in (-1.80, 1.35):
                place_aimed('chorus_tendon_bridge', (sx * side, floor_y, pz), (sx * (side - 0.88), floor_y, pz), (1.0, 1.0, 0.88))
                place_aimed('chorus_bio_polyp', (sx * (side - 0.82), floor_y + 0.10, pz), (0.0, floor_y + 0.10, 0.0))
        # Integrated rear organic ribs rooting the brooding gallery into the rear perimeter
        for rx_post in (-1.85, 0.35):
            place_span('chorus_spine_segment', (rx_post, floor_y, back), (rx_post, top, back), 0.26, bays=5)
            place('chorus_root_node', (rx_post, floor_y, back), (0.9, 0.9, 0.9))
            place('chorus_root_node', (rx_post, top, back), (0.9, 0.9, 0.9))
        place_span('chorus_spine_segment', (-side, floor_y, back), (side, floor_y, back), 0.28)
        for i in range(3):
            place('chorus_root_node', (-side + side * i, top, back), (0.95, 0.95, 0.95))
            place('chorus_spore_lantern', (-side + side * i, top + 0.16, back), (0.78, 0.55, 0.78))
            place('chorus_canopy_frond', (-side * 0.58 + i * side * 0.58, top + 0.12, back + 0.75))
        place('chorus_incubator_sac', (-0.75, mid_y + 0.22, back - 0.18))
        place('chorus_crown_cilia', (1.05, top + 0.08, -1.0))
        place_aimed('chorus_feeder_tendril', (-1.48, top + 0.05, -1.0), (-0.88, top - 0.82, -0.35), (0.92, 0.92, 0.96))
        place_aimed('chorus_feeder_tendril', (-side, 0.22, -1.0), (-3.15, 0.06, -0.82), (0.92, 0.92, 0.76))
        place_aimed('chorus_feeder_tendril', (side, -0.15, -1.0), (3.15, -0.02, -0.82), (0.92, 0.92, 0.76))

    elif bay_key == 'eclipse':
        for az in (back, -1.55, 0.85):
            for sx, yaw in ((1.0, 0.0), (-1.0, 180.0)):
                place('eclipse_phase_arc', (sx * side, arch_cy, az), (1.0, arch_sy, 1.0), yaw_deg=yaw)
        for bz in (back, -1.0):
            place('eclipse_overhead_ring', (0.0, top, bz), (bridge_sx, 1.0, 1.0))
        for sx in (-1.0, 1.0):
            place_span('eclipse_spine_bar', (sx * side, floor_y, back), (sx * side, floor_y, near), 0.26)
            place_span('eclipse_spine_bar', (sx * side, top, back), (sx * side, top, 1.4), 0.24)
            place('eclipse_monolith_pillar', (sx * (side + 0.48), (top + floor_y - 0.2) * 0.5, back - 0.12),
                  (1.0, tower_h / 4.0, 1.0), yaw_deg=(0.0 if sx > 0 else 180.0))
            place('eclipse_phase_beacon', (sx * (side + 0.58), top - 0.06, back + 0.16), (0.9, 0.9, 0.9))
            for pz in (-1.75, 1.35):
                place_aimed('eclipse_grav_pylon', (sx * (side - 0.72), floor_y + 0.12, pz), (0.0, floor_y + 0.12, 0.0))
        for rx_post in (-1.85, 0.35):
            place_span('eclipse_spine_bar', (rx_post, floor_y, back), (rx_post, top, back), 0.26, bays=5)
            place('eclipse_anchor_node', (rx_post, floor_y, back), (0.9, 0.9, 0.9))
            place('eclipse_anchor_node', (rx_post, top, back), (0.9, 0.9, 0.9))
        place_span('eclipse_spine_bar', (-side, floor_y, back), (side, floor_y, back), 0.26)
        for i in range(3):
            place('eclipse_anchor_node', (-side + side * i, top, back), (0.92, 0.92, 0.92))
            place('eclipse_phase_beacon', (-side + side * i, top + 0.18, back), (0.78, 0.55, 0.78))
            place('eclipse_shade_baffle', (-side * 0.58 + i * side * 0.58, top + 0.14, back + 0.72))
        place('eclipse_archive_vault', (-0.75, mid_y + 0.22, back - 0.18))
        place('eclipse_crown_projector', (1.05, top + 0.10, -1.0))
        place_aimed('eclipse_tether_emitter', (-1.48, top + 0.06, -1.0), (-0.88, top - 0.82, -0.35), (0.92, 0.92, 0.96))
        place_aimed('eclipse_tether_emitter', (-side, 0.22, -1.0), (-3.15, 0.06, -0.82), (0.92, 0.92, 0.76))
        place_aimed('eclipse_tether_emitter', (side, -0.15, -1.0), (3.15, -0.02, -0.82), (0.92, 0.92, 0.76))
        for spot_g in ((-side + 0.2, top - 0.85, back + 0.18), (side - 0.2, top - 0.85, back + 0.18)):
            place_aimed('eclipse_lens_projector', spot_g, (0.0, 0.0, 0.0))

    else:
        for az in (back, -1.70, -0.15, 1.15):
            for sx, yaw in ((1.0, 0.0), (-1.0, 180.0)):
                place('glass_kiln_arch', (sx * side, arch_cy, az), (1.0, arch_sy, 1.0), yaw_deg=yaw)
        for bz in (back, -1.0):
            place('glass_overhead_vault', (0.0, top, bz), (bridge_sx, 1.0, 1.0))
        for sx in (-1.0, 1.0):
            place_span('glass_prism_rib', (sx * side, floor_y, back), (sx * side, floor_y, near), 0.26)
            place_span('glass_prism_rib', (sx * side, top, back), (sx * side, top, 1.4), 0.24)
            place('glass_kiln_spire', (sx * (side + 0.46), (top + floor_y - 0.2) * 0.5, back - 0.12),
                  (1.0, tower_h / 4.0, 1.0), yaw_deg=(0.0 if sx > 0 else 180.0))
            place('glass_refraction_beacon', (sx * (side + 0.56), top - 0.06, back + 0.16), (0.9, 0.9, 0.9))
            for pz in (-1.75, 1.35):
                place_aimed('glass_cantilever_cane', (sx * side, floor_y, pz), (sx * (side - 0.85), floor_y, pz), (1.0, 1.0, 0.85))
                place_aimed('glass_kiln_pylon', (sx * (side - 0.80), floor_y + 0.10, pz), (0.0, floor_y + 0.10, 0.0))
        for rx_post in (-1.85, 0.35):
            place_span('glass_prism_rib', (rx_post, floor_y, back), (rx_post, top, back), 0.26, bays=5)
            place('glass_lens_node', (rx_post, floor_y, back), (0.9, 0.9, 0.9))
            place('glass_lens_node', (rx_post, top, back), (0.9, 0.9, 0.9))
        place_span('glass_prism_rib', (-side, floor_y, back), (side, floor_y, back), 0.26)
        for i in range(3):
            place('glass_lens_node', (-side + side * i, top, back), (0.92, 0.92, 0.92))
            place('glass_refraction_beacon', (-side + side * i, top + 0.18, back), (0.78, 0.55, 0.78))
            place('glass_canopy_lens', (-side * 0.58 + i * side * 0.58, top + 0.14, back + 0.72))
        place('glass_refraction_gallery', (-0.75, mid_y + 0.22, back - 0.18))
        place('glass_prism_crown', (1.05, top + 0.10, -1.0))
        place_aimed('glass_filament_tether', (-1.48, top + 0.06, -1.0), (-0.88, top - 0.82, -0.35), (0.92, 0.92, 0.96))
        place_aimed('glass_filament_tether', (-side, 0.22, -1.0), (-3.15, 0.06, -0.82), (0.92, 0.92, 0.76))
        place_aimed('glass_filament_tether', (side, -0.15, -1.0), (3.15, -0.02, -0.82), (0.92, 0.92, 0.76))
        for spot_g in ((-side + 0.2, top - 0.85, back + 0.18), (side - 0.2, top - 0.85, back + 0.18)):
            place_aimed('glass_kiln_lamp', spot_g, (0.0, 0.0, 0.0))

    # Faction-calibrated key + fill lights
    key_cols = {
        'chorus': (1.00, 0.92, 0.72),
        'eclipse': (0.86, 0.82, 1.00),
        'glasswright': (1.00, 0.95, 0.86),
    }
    fill_cols = {
        'chorus': (0.65, 0.58, 0.32),
        'eclipse': (0.58, 0.42, 0.95),
        'glasswright': (0.48, 0.84, 0.96),
    }
    key_data = bpy.data.lights.new('Key', 'SUN')
    key_data.energy = 4.2
    key_data.color = key_cols[bay_key]
    key_obj = bpy.data.objects.new('Key', key_data)
    sc.collection.objects.link(key_obj)
    key_obj.rotation_euler = Vector((-0.70, 0.70, -0.13)).to_track_quat('-Z', 'Y').to_euler()

    fill_data = bpy.data.lights.new('Fill', 'SUN')
    fill_data.energy = 0.85
    fill_data.color = fill_cols[bay_key]
    fill_obj = bpy.data.objects.new('Fill', fill_data)
    sc.collection.objects.link(fill_obj)
    fill_obj.rotation_euler = Vector((0.60, -0.75, -0.20)).to_track_quat('-Z', 'Y').to_euler()

    cam_data = bpy.data.cameras.new('PreviewCam')
    cam_data.lens_unit = 'FOV'
    cam_data.sensor_fit = 'VERTICAL'
    cam_data.angle = math.radians(30.0)
    cam_obj = bpy.data.objects.new('PreviewCam', cam_data)
    sc.collection.objects.link(cam_obj)
    sc.camera = cam_obj

    tilt = math.radians(18.0)
    dist = 11.4
    eye = Vector((0.0, -math.cos(tilt) * dist, math.sin(tilt) * dist))
    sc.render.resolution_x = 960
    sc.render.resolution_y = 708
    sc.render.resolution_percentage = 100
    cam_obj.location = eye
    cam_obj.rotation_euler = (Vector((0.0, 0.0, 0.0)) - eye).to_track_quat('-Z', 'Y').to_euler()
    out_img = preview_dir / f'bay_{bay_key}_preview.png'
    sc.render.filepath = str(out_img)
    bpy.ops.render.render(write_still=True)
    print(f'[bay:{bay_key}] rendered preview {out_img}', flush=True)


def main():
    argv = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else []
    ap = argparse.ArgumentParser()
    ap.add_argument('--bay', default='all', choices=('all', 'chorus', 'eclipse', 'glasswright'))
    ap.add_argument('--tiles-out', required=True, help='Folder to write or reuse baked PBR tiles')
    ap.add_argument('--out-dir', default=str(REPO / 'godot' / 'assets' / 'shipyard'), help='Output folder for GLBs')
    ap.add_argument('--reuse-tiles', action='store_true', help='Skip tile generation and reuse existing tiles')
    ap.add_argument('--cpu', action='store_true', help='Run strictly on CPU (PC_GPU_MODE=none)')
    ap.add_argument('--preview', default='', help='Optional folder for Cycles inspection renders')
    args = ap.parse_args(argv)

    tiles_dir = Path(args.tiles_out)
    out_dir = Path(args.out_dir)
    preview_dir = Path(args.preview) if args.preview else None
    targets = ('chorus', 'eclipse', 'glasswright') if args.bay == 'all' else (args.bay,)

    manifest = {}
    for bay_key in targets:
        cfg = BAY_CONFIGS[bay_key]
        out_path = out_dir / Path(cfg['out_rel']).name
        manifest[bay_key] = build_faction_bay(
            bay_key, tiles_dir, out_path, reuse_tiles=args.reuse_tiles,
            preview_dir=preview_dir, use_cpu=args.cpu,
        )

    (tiles_dir / 'faction_bays_manifest.json').write_text(json.dumps(manifest, indent=2) + '\n', encoding='utf-8')
    print('[faction_bays] DONE: ' + ', '.join(
        f'{k}={v["bytes"] / 1024.0:.1f}KiB/{v["total_tris"]}tris' for k, v in manifest.items()
    ), flush=True)


if __name__ == '__main__':
    main()
