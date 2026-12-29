"""Build, paint, and export the authored zero-G orbital shipyard bay kit (issue 3598, refs 3296, 2910).

Bakes repeating seamless PBR tiles directly from the Sunward Crusade Run 3B ship
paint stack (tools/blender/kits/voidsworn/stack.py via tools/blender/kits/shared/paint_stack.py),
adds authentic seamless forged-iron hammered grain, brushed bronze/gold patina,
and subtle micro-roughness/AO wear (zero texture-only construction stamps per R549;
all seams, flanges, louvers, hatches, mullions, and bolts are real 3D geometry in parts.py),
bakes a 4x4 multi-tone Run 3B recessed viewport emission atlas directly through
voidsworn/stack.py sun_window_nodes() (peak <= 0.70, smoked obsidian-bronze glass finish),
builds all 15 zero-G orbital bay parts from tools/blender/kits/shipyard_bay/parts.py,
computes per-part 3D BVH cavity AO and bevel edge wear into COLOR_0 (bay_wear), and exports
godot/assets/shipyard/shipyard_bay_kit.glb with lossless PNG normal, ORM, and window maps
(RULEBOOK 3.14).

Run strictly on CPU (PC_GPU_MODE=none) or via tmo.bat on Ryan's PC:
  Full bake + export (CPU):
    PC_GPU_MODE=none blender.exe -b --python-exit-code 1 -P tools/blender/kits/shipyard_bay/build_bay_kit.py -- \
      --cpu --tiles-out <dir> --out godot/assets/shipyard/shipyard_bay_kit.glb --preview <preview_dir>
  Rebuild meshes reusing baked tiles (CPU):
    PC_GPU_MODE=none blender.exe -b --python-exit-code 1 -P tools/blender/kits/shipyard_bay/build_bay_kit.py -- \
      --cpu --tiles-out <dir> --reuse-tiles --out godot/assets/shipyard/shipyard_bay_kit.glb
"""
import argparse
import importlib.util
import json
import math
import struct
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

import paint_stack as PS  # noqa: E402
import parts as BAY_PARTS  # noqa: E402
sys.path.append(str(REPO / 'tools' / 'recipe'))
from gltf_frame_clean import clean_glb  # noqa: E402

ALBEDO_RES = 1024
DATA_RES = 512   # lossless PNG resolution for seamless normal and packed ORM tiles (~410 texels/bay-unit)
WIN_RES = 512
TILE_WORLD = 1.25  # world repeat scale in bay units

# Each bay structural material maps to a real Sunward Run 3B voidsworn/stack.py zone.
# Six PBR tile sets total (matching prior count so GLB size stays lean under ~3.0 MiB).
BAY_ZONES = {
    'bay_frame':  dict(vs_zone='siron',      gain=0.72, style='girder', metal_floor=0.45),
    'bay_plate':  dict(vs_zone='siron',      gain=0.84, style='plate',  metal_floor=0.48),
    'bay_dark':   dict(vs_zone='siron2',     gain=0.70, style='dark',   metal_floor=0.0),
    'bay_trim':   dict(vs_zone='sworn',      gain=0.98, style='worked', metal_floor=0.82),
    'bay_bronze': dict(vs_zone='sun_bronze', gain=0.92, style='bronze', metal_floor=0.80),
    'bay_gold':   dict(vs_zone='sun_gold',   gain=0.94, style='gold',   metal_floor=0.86),
}

# Authored emissive lens / beacon / vent materials. Look.hull("voidsworn") scales non-window
# emission by 1.6x under V2, so strengths stay richly colored without blowing out to white.
# Windows use p3_sun_window (hull_surface=1, ps_glow=1) which Look.hull preserves untouched
# at peak <= 0.70 with smoked obsidian-bronze glass finish (issue 2910 Run 3B parity).
EMISSIVE_MATS = {
    'bay_vent_ember': dict(base=(0.10, 0.035, 0.012), emit=(0.95, 0.28, 0.04), strength=0.55, rough=0.35),
    'bay_glow_amber': dict(base=(0.28, 0.10, 0.015),  emit=(1.0, 0.40, 0.05),  strength=0.76, rough=0.12),
    'bay_glow_red':   dict(base=(0.30, 0.03, 0.02),   emit=(1.0, 0.08, 0.04),  strength=0.88, rough=0.12),
    'bay_glow_work':  dict(base=(0.30, 0.26, 0.20),   emit=(1.0, 0.85, 0.65),  strength=0.75, rough=0.10),
}

# Deterministic 4x4 grid of Sunward Run 3B window pane seeds (row 0 = bright champagne-gold,
# row 1 = mid honey-amber, row 2 = dim smoldering copper-umber, row 3 = dark smoked glass).
WINDOW_CELL_SEEDS = (
    # row 0: bright incandescent champagne-gold tier
    (0.86, 1.0), (0.93, 1.0), (0.89, 1.0), (0.96, 1.0),
    # row 1: warm molten honey-amber mid tier
    (0.45, 1.0), (0.54, 1.0), (0.61, 1.0), (0.49, 1.0),
    # row 2: dim smoldering copper-umber watch tier
    (0.06, 0.85), (0.14, 0.88), (0.21, 0.90), (0.10, 0.85),
    # row 3: dark unlit smoked obsidian-bronze glass panes (faint ambient reflection)
    (0.02, 0.22), (0.04, 0.18), (0.01, 0.25), (0.03, 0.20),
)


def load_voidsworn_stack():
    spec = importlib.util.spec_from_file_location('bay_vs_stack', KITS / 'voidsworn' / 'stack.py')
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def _make_seamless(arr):
    """Blend a baked procedural coupon with its half-shifted copy via smooth raised-cosine weights."""
    n = arr.shape[0]
    yy, xx = np.mgrid[0:n, 0:n].astype(np.float32) / float(n)
    wx = 0.5 - 0.5 * np.cos(xx * math.tau)
    wy = 0.5 - 0.5 * np.cos(yy * math.tau)
    w = (wx * wy)[..., None]
    shifted = np.roll(np.roll(arr, n // 2, axis=0), n // 2, axis=1)
    return arr * w + shifted * (1.0 - w)


def _periodic_fbm(xx, yy, seed=0):
    """Seamless periodic multi-octave hammered-forged iron height field (own work, CC0)."""
    rng = np.random.default_rng(3598 + seed * 97)
    acc = np.zeros_like(xx, dtype=np.float32)
    amp = 0.5
    total = 0.0
    for freq in (3, 6, 12, 24, 48):
        for _ in range(3):
            kx = int(rng.integers(-freq, freq + 1))
            ky = int(rng.integers(-freq, freq + 1))
            if kx == 0 and ky == 0:
                kx = freq
            ph = float(rng.uniform(0.0, math.tau))
            acc += amp * np.sin((xx * kx + yy * ky) * math.tau + ph)
            total += amp
        amp *= 0.52
    return acc / max(total, 1e-6)


def _add_forged_material_grain(zone_name, style, albedo, orm, normal, bare_lin):
    """Layer authentic seamless Sunward Run 3B forged-iron grain, brushed patina, and micro-wear.

    Strictly zero texture-only construction stamps (R549): no painted hatches, louvres,
    panel grid lines, checkerboard plates, or painted rivets. Every structural seam, flange,
    louvre, mullion, and bolt lives on the 3D geometry in parts.py.
    All procedural patterns are own work dedicated CC0 (RULEBOOK 5.13).
    """
    n_alb = albedo.shape[0]
    n_dat = orm.shape[0]
    yy_a, xx_a = np.mgrid[0:n_alb, 0:n_alb].astype(np.float32) / float(n_alb)
    yy_d, xx_d = np.mgrid[0:n_dat, 0:n_dat].astype(np.float32) / float(n_dat)

    seed = sum(ord(ch) for ch in zone_name)

    def forged_fields(xx, yy):
        macro = _periodic_fbm(xx, yy, seed=seed)
        fine = _periodic_fbm((xx * 3.0) % 1.0, (yy * 3.0) % 1.0, seed=seed + 19)
        patina = _periodic_fbm(xx, yy, seed=seed + 53)
        brush = (
            0.016 * np.sin(xx * math.tau * 84.0 + 0.55 * np.sin(yy * math.tau * 4.0))
            + 0.009 * np.sin(xx * math.tau * 188.0 - 0.35 * np.sin(yy * math.tau * 8.0))
        ).astype(np.float32)
        return macro, fine, patina, brush

    macro_a, fine_a, patina_a, brush_a = forged_fields(xx_a, yy_a)
    macro_d, fine_d, patina_d, brush_d = forged_fields(xx_d, yy_d)

    # Continuous hammered forged-iron / brushed bronze-gold micro-relief (no painted seams or stamps)
    hammer_amp = 0.0019 if style in ('plate', 'girder') else (
        0.0013 if style in ('worked', 'bronze', 'gold') else 0.0009
    )
    height_d = (
        brush_d * 0.00050
        + macro_d * hammer_amp
        + fine_d * (hammer_amp * 0.58)
    ).astype(np.float32)

    # Normal perturbation from seamless forged height gradient
    gx = (np.roll(height_d, -1, axis=1) - np.roll(height_d, 1, axis=1)) / (2.0 * TILE_WORLD / n_dat)
    gy = (np.roll(height_d, -1, axis=0) - np.roll(height_d, 1, axis=0)) / (2.0 * TILE_WORLD / n_dat)
    nv = normal[..., :3] * 2.0 - 1.0
    nv[..., 0] -= gx * 1.12
    nv[..., 1] -= gy * 1.12
    nv /= np.maximum(np.linalg.norm(nv, axis=2, keepdims=True), 1e-6)
    normal_out = normal.copy()
    normal_out[..., :3] = np.clip(nv * 0.5 + 0.5, 0.0, 1.0)

    # Continuous micro-trough soot/tarnish and micro-crest burnish derived strictly from hammered grain
    micro_dip_a = np.clip(-macro_a * 0.72 - fine_a * 0.28, 0.0, 1.0)
    micro_crest_a = np.clip(macro_a * 0.68 + fine_a * 0.32, 0.0, 1.0)
    micro_dip_d = np.clip(-macro_d * 0.72 - fine_d * 0.28, 0.0, 1.0)
    micro_crest_d = np.clip(macro_d * 0.68 + fine_d * 0.32, 0.0, 1.0)

    # Albedo: Run 3B forged colour_grain breakup + subtle brushed patina (zero stamped geometry)
    albedo_out = albedo.copy()
    colour_grain_amp = 0.22 if style in ('plate', 'girder') else (
        0.15 if style in ('bronze', 'gold', 'worked') else 0.08
    )
    hammer_tone = 1.0 + macro_a * colour_grain_amp + fine_a * (colour_grain_amp * 0.28)
    if style in ('bronze', 'gold'):
        # Oil-rubbed Sunward bronze/gold patina: deeper warm tarnish in micro-dips, burnished crests
        patina_mod = 1.0 + patina_a * 0.10 - micro_dip_a * 0.14
        albedo_out[..., :3] *= np.clip(hammer_tone * patina_mod + brush_a, 0.22, 1.24)[..., None]
        burnish = micro_crest_a * 0.16
        warm_hi = np.clip(albedo_out[..., :3] * 1.28 + np.array([0.045, 0.026, 0.008], dtype=np.float32), 0.0, 1.0)
        albedo_out[..., :3] = albedo_out[..., :3] * (1.0 - burnish[..., None]) + warm_hi * burnish[..., None]
    else:
        soot_mod = 1.0 - micro_dip_a * (0.20 if style != 'dark' else 0.12)
        albedo_out[..., :3] *= np.clip(hammer_tone * soot_mod + brush_a, 0.18, 1.24)[..., None]
        if style in ('plate', 'girder', 'worked'):
            crest_wear = micro_crest_a * (0.14 if style == 'worked' else 0.08)
            bare_arr = np.asarray(bare_lin, dtype=np.float32)
            albedo_out[..., :3] = albedo_out[..., :3] * (1.0 - crest_wear[..., None]) + bare_arr * crest_wear[..., None]
    albedo_out[..., :3] = np.clip(albedo_out[..., :3], 0.0, 1.0)

    # ORM: R=AO, G=Roughness, B=Metallic (Sunward Run 3B satin/worked PBR split)
    orm_out = orm.copy()
    orm_out[..., 0] = np.clip(orm_out[..., 0] * (1.0 - micro_dip_d * 0.18), 0.62, 1.0)
    rough_shift = -0.09 if style in ('bronze', 'gold') else 0.0
    rough_var = micro_dip_d * 0.11 - micro_crest_d * 0.08 + patina_d * 0.045
    orm_out[..., 1] = np.clip(orm_out[..., 1] + rough_shift + rough_var, 0.16, 0.94)
    orm_out[..., 2] = np.clip(orm_out[..., 2] * (1.0 - micro_dip_d * 0.08) + micro_crest_d * 0.04, 0.0, 0.96)
    return albedo_out, orm_out, normal_out


def _set_cycles_device(samples: int, use_cpu: bool):
    sc = bpy.context.scene
    sc.render.engine = 'CYCLES'
    sc.cycles.samples = samples
    if use_cpu:
        sc.cycles.device = 'CPU'
        return 'CPU'
    return PS.gpu(samples)


def bake_window_atlas(tiles_dir: Path, S, use_cpu: bool = True):
    """Bake 4x4 multi-tone Sunward Run 3B window emission atlas directly via voidsworn/stack.py sun_window_nodes()."""
    from paint3 import node, math_, mixc, mulc, ramp

    _set_cycles_device(4, use_cpu)
    g = BAY_PARTS.WINDOW_ATLAS_GRID
    verts = []
    faces = []
    uv_data = []
    ps_glow_pts = []
    cell_scales = []

    for row in range(g):
        for col in range(g):
            idx = row * g + col
            seed, scale = WINDOW_CELL_SEEDS[idx]
            x0, x1 = col / g, (col + 1) / g
            y0, y1 = row / g, (row + 1) / g
            off = len(verts)
            # Subtle 2% bleed margin baked seamlessly inside each cell
            verts.extend([
                (x0, y0, 0.0),
                (x1, y0, 0.0),
                (x1, y1, 0.0),
                (x0, y1, 0.0),
            ])
            faces.append((off, off + 1, off + 2, off + 3))
            uv_data.extend([(x0, y0), (x1, y0), (x1, y1), (x0, y1)])
            # ps_glow: R=v_local (0 sill..1 visor), G=seed, B=u_local (0..1), A=0.0 (viewport mode)
            ps_glow_pts.extend([
                (0.0, seed, 0.0, 0.0),
                (0.0, seed, 1.0, 0.0),
                (1.0, seed, 1.0, 0.0),
                (1.0, seed, 0.0, 0.0),
            ])
            cell_scales.append((row, col, scale))

    me = bpy.data.meshes.new('bay_window_atlas_mesh')
    me.from_pydata(verts, [], faces)
    uv_layer = me.uv_layers.new(name='UVMap')
    for li, uv in enumerate(uv_data):
        uv_layer.data[li].uv = uv
    ca = me.color_attributes.new(name='ps_glow', type='FLOAT_COLOR', domain='POINT')
    ca.data.foreach_set('color', np.asarray(ps_glow_pts, dtype=np.float32).ravel())

    ob = bpy.data.objects.new('bay_window_atlas_plane', me)
    bpy.context.scene.collection.objects.link(ob)

    mat = bpy.data.materials.new('bay_window_atlas_bake')
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    outn = node(nt, 'ShaderNodeOutputMaterial')
    em = node(nt, 'ShaderNodeEmission')
    nt.links.new(em.outputs[0], outn.inputs[0])

    at = node(nt, 'ShaderNodeAttribute', attribute_type='GEOMETRY', attribute_name='ps_glow')
    sp = node(nt, 'ShaderNodeSeparateColor')
    nt.links.new(at.outputs['Color'], sp.inputs[0])
    r, e, d, a = sp.outputs[0], sp.outputs[1], sp.outputs[2], at.outputs['Alpha']
    tc = node(nt, 'ShaderNodeTexCoord')

    def noise(vec, scale, detail=3, rough=0.6):
        nn = node(nt, 'ShaderNodeTexNoise')
        nn.inputs['Scale'].default_value = scale
        nn.inputs['Detail'].default_value = detail
        nn.inputs['Roughness'].default_value = rough
        nt.links.new(vec, nn.inputs['Vector'])
        return nn.outputs['Fac']

    H = dict(node=node, math_=math_, ramp=ramp, mixc=mixc, mulc=mulc, noise=noise)
    win_col = S.sun_window_nodes(nt, r, e, d, a, tc, H)
    nt.links.new(win_col, em.inputs['Color'])
    em.inputs['Strength'].default_value = 1.0

    im = PS.new_image('bay_window_atlas', WIN_RES, colour=True)
    PS._target([mat], im)
    me.materials.append(mat)
    PS.bake(ob, 'EMIT', 0)

    px = np.empty(WIN_RES * WIN_RES * 4, dtype=np.float32)
    im.pixels.foreach_get(px)
    arr = px.reshape(WIN_RES, WIN_RES, 4)

    # Apply per-cell tier dimming (for dark/unlit row 3 and dim row 2) and clamp strictly <= SUN_WINDOW_PEAK
    cell_px = WIN_RES // g
    for row, col, sc_val in cell_scales:
        if sc_val < 1.0:
            y0, y1 = row * cell_px, (row + 1) * cell_px
            x0, x1 = col * cell_px, (col + 1) * cell_px
            arr[y0:y1, x0:x1, :3] *= sc_val

    arr[..., :3] = np.clip(arr[..., :3], 0.0, float(S.SUN_WINDOW_PEAK))
    # Verify Sunward emissive invariants: peak <= 0.70, never blue > green
    peak = float(arr[..., :3].max())
    blue_over_green = int(((arr[..., 2] > arr[..., 1] + 1e-4) & (arr[..., :3].max(axis=2) > 0.02)).sum())
    if peak > float(S.SUN_WINDOW_PEAK) + 1e-3 or blue_over_green > 0:
        raise RuntimeError(f'Window atlas failed Sunward Run 3B audit: peak={peak:.4f}, blue_over_green={blue_over_green}')

    im.pixels.foreach_set(arr.ravel())
    PS.save(im, str(tiles_dir), 'bay_window_atlas')
    bpy.data.images.remove(im)
    bpy.data.objects.remove(ob, do_unlink=True)
    print(f'[bay_kit] baked Run 3B window atlas ({WIN_RES}x{WIN_RES}): peak_lin={peak:.4f}, blue_over_green={blue_over_green}', flush=True)
    return dict(res=WIN_RES, peak_linear=round(peak, 4), blue_over_green=blue_over_green)


def bake_tiles(tiles_dir: Path, samples: int = 8, use_cpu: bool = True):
    """Bake repeating PBR tiles and Run 3B multi-tone window atlas from voidsworn/stack.py."""
    tiles_dir.mkdir(parents=True, exist_ok=True)
    bpy.ops.wm.read_factory_settings(use_empty=True)
    S_raw = load_voidsworn_stack()
    # Inherit Sunward Run 3B forged-scale stack (hammered iron grain, colour_grain, forged bronze/gold accents)
    S = S_raw.for_ship('V18_51')
    S.LAYERS = dict(S.LAYERS, mottle_range=0.02, side_dark=0.0)
    dev = _set_cycles_device(samples, use_cpu)
    print(f'[bay_kit] tile bake device: {dev}, albedo={ALBEDO_RES}, data={DATA_RES}, samples={samples}', flush=True)

    trim_rows = S.trim_sheet()
    tiles = {k: PS.np_image(f'bay_trim_{k}', v, colour=True) for k, v in trim_rows.items()}
    masks = PS.new_image('bay_coupon_masks', 8, False, (1.0, 0.0, 1.0, 1.0))

    bpy.ops.mesh.primitive_plane_add(size=0.22)
    plane = bpy.context.object
    plane.name = 'bay_paint_coupon'
    tone = plane.data.attributes.new('ps_module_tone', 'FLOAT', 'POINT')
    tone.data.foreach_set('value', [1.0] * len(plane.data.vertices))
    ap = plane.data.attributes.new('ps_authored_panels', 'FLOAT', 'POINT')
    ap.data.foreach_set('value', [1.0] * len(plane.data.vertices))
    for v in plane.data.vertices:
        v.co.x += 0.11
        v.co.y += 0.11
        v.co.z = 0.06

    raw_cache = {}
    for vs_zone in sorted({cfg['vs_zone'] for cfg in BAY_ZONES.values()}):
        mat = PS.zone_material(S, vs_zone, 'P', masks, tiles, [], None, ())
        plane.data.materials.clear()
        plane.data.materials.append(mat)
        baked = {}
        for ch, out_lbl, res in (('albedo', 'ALBEDO', ALBEDO_RES), ('orm', 'ORM', DATA_RES), ('normal', None, DATA_RES)):
            im = PS.new_image(f'raw_{vs_zone}_{ch}', res, ch == 'albedo')
            PS._target([mat], im)
            PS._emit_switch(mat, out_lbl)
            PS.bake(plane, 'NORMAL' if ch == 'normal' else 'EMIT', 0)
            px = np.empty(res * res * 4, dtype=np.float32)
            im.pixels.foreach_get(px)
            arr = _make_seamless(px.reshape(res, res, 4))
            if ch == 'normal':
                nv = arr[..., :3] * 2.0 - 1.0
                nv /= np.maximum(np.linalg.norm(nv, axis=2, keepdims=True), 1e-6)
                arr[..., :3] = np.clip(nv * 0.5 + 0.5, 0.0, 1.0)
            baked[ch] = arr
            bpy.data.images.remove(im)
        raw_cache[vs_zone] = baked
        print(f'[bay_kit] baked seamless Run 3B voidsworn zone {vs_zone}', flush=True)

    bpy.data.objects.remove(plane, do_unlink=True)

    bare_lin = tuple(float(c) for c in S.BARE)
    summary = {}
    for zname, cfg in BAY_ZONES.items():
        raw = raw_cache[cfg['vs_zone']]
        alb = raw['albedo'].copy()
        alb[..., :3] = np.clip(alb[..., :3] * cfg['gain'], 0.0, 1.0)
        orm = raw['orm'].copy()
        if cfg['metal_floor'] > 0.0:
            orm[..., 2] = np.maximum(orm[..., 2], cfg['metal_floor'])
        nrm = raw['normal'].copy()
        alb, orm, nrm = _add_forged_material_grain(zname, cfg['style'], alb, orm, nrm, bare_lin)
        # Save albedo as JPEG (sRGB) and ORM + normal strictly as lossless PNG (RULEBOOK 3.14)
        # so glTF export_image_format='AUTO' preserves lossless PNG for all normal and ORM maps.
        im_alb = PS.new_image(f'{zname}_albedo', ALBEDO_RES, True)
        im_alb.pixels.foreach_set(alb.ravel())
        im_alb.filepath_raw = str(tiles_dir / f'{zname}_albedo.jpg')
        im_alb.file_format = 'JPEG'
        im_alb.save()
        bpy.data.images.remove(im_alb)
        for ch, arr in (('orm', orm), ('normal', nrm)):
            im = PS.new_image(f'{zname}_{ch}', DATA_RES, False)
            im.pixels.foreach_set(arr.ravel())
            PS.save(im, str(tiles_dir), f'{zname}_{ch}')
            bpy.data.images.remove(im)
        mean_lin = float(alb[..., :3].mean())
        mean_srgb = (mean_lin ** (1.0 / 2.2)) * 255.0
        summary[zname] = dict(
            vs_zone=cfg['vs_zone'],
            albedo_res=ALBEDO_RES,
            data_res=DATA_RES,
            mean_srgb=round(mean_srgb, 1),
            mean_rough=round(float(orm[..., 1].mean()), 3),
            mean_metal=round(float(orm[..., 2].mean()), 3),
        )
        print(f'[bay_kit] tile {zname:10s}: mean_sRGB={mean_srgb:.1f} rough={orm[..., 1].mean():.2f} metal={orm[..., 2].mean():.2f}', flush=True)

    summary['p3_sun_window'] = bake_window_atlas(tiles_dir, S_raw, use_cpu=use_cpu)
    (tiles_dir / 'tiles_report.json').write_text(json.dumps(summary, indent=2) + '\n', encoding='utf-8')


def load_tile_images(tiles_dir: Path):
    loaded = {}
    for zname in BAY_ZONES:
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
    win_path = tiles_dir / 'bay_window_atlas.png'
    if not win_path.exists():
        raise FileNotFoundError(f'Missing baked window atlas: {win_path}')
    win_im = bpy.data.images.load(str(win_path))
    win_im.name = 'bay_window_atlas'
    win_im.colorspace_settings.name = 'sRGB'
    win_im.pack()
    loaded['_window_atlas'] = win_im
    return loaded


def build_materials(tile_images, S_raw):
    mats = {}
    for zname in BAY_ZONES:
        maps = tile_images[zname]
        m = bpy.data.materials.new(zname)
        m.use_nodes = True
        m['authored_look'] = 1
        m['rim_soft'] = True
        m['ao_light'] = 0.50
        m['paint_stack'] = 'voidsworn'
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

        gltf_grp = bpy.data.node_groups.get('glTF Material Output')
        if gltf_grp is None:
            gltf_grp = bpy.data.node_groups.new('glTF Material Output', 'ShaderNodeTree')
            gltf_grp.interface.new_socket(name='Occlusion', in_out='INPUT', socket_type='NodeSocketFloat')
        occ_node = nt.nodes.new('ShaderNodeGroup')
        occ_node.node_tree = gltf_grp
        nt.links.new(sep.outputs['Red'], occ_node.inputs['Occlusion'])

        nrm = nt.nodes.new('ShaderNodeNormalMap')
        nrm.inputs['Strength'].default_value = 0.92
        nt.links.new(tex['normal'].outputs['Color'], nrm.inputs['Color'])
        nt.links.new(nrm.outputs['Normal'], bs.inputs['Normal'])
        mats[zname] = m

    # Sunward Run 3B recessed smoked obsidian-bronze glass viewport material (p3_sun_window).
    # Extras hull_surface=1 and ps_glow=1 instruct godot/render/look.gd _is_sunward_window()
    # to preserve this exact smoked glass finish and <= 0.70 emission map untouched (no 1.6x bloom blowout!).
    wm = bpy.data.materials.new('p3_sun_window')
    wm.use_nodes = True
    wm['authored_look'] = 1
    wm['hull_surface'] = 1
    wm['ps_glow'] = 1
    wm['rim_soft'] = 1
    wm['ps_peak'] = float(S_raw.SUN_WINDOW_PEAK)
    wnt = wm.node_tree
    wbs = wnt.nodes.get('Principled BSDF')
    wbs.inputs['Base Color'].default_value = (*S_raw.SUN_WINDOW_GLASS['base'], 1.0)
    wbs.inputs['Metallic'].default_value = 0.0
    wbs.inputs['Roughness'].default_value = S_raw.SUN_WINDOW_GLASS['rough']
    if 'Specular IOR Level' in wbs.inputs:
        wbs.inputs['Specular IOR Level'].default_value = S_raw.SUN_WINDOW_GLASS['spec']
    if 'Coat Weight' in wbs.inputs:
        wbs.inputs['Coat Weight'].default_value = S_raw.SUN_WINDOW_GLASS['coat']
    if 'Coat Roughness' in wbs.inputs:
        wbs.inputs['Coat Roughness'].default_value = S_raw.SUN_WINDOW_GLASS['coat_rough']
    wtex = wnt.nodes.new('ShaderNodeTexImage')
    wtex.image = tile_images['_window_atlas']
    wtex.extension = 'CLIP'
    wnt.links.new(wtex.outputs['Color'], wbs.inputs['Emission Color'])
    wbs.inputs['Emission Strength'].default_value = 1.0
    mats['p3_sun_window'] = wm

    for ename, cfg in EMISSIVE_MATS.items():
        m = bpy.data.materials.new(ename)
        m.use_nodes = True
        m['authored_look'] = 1
        m['rim_soft'] = True
        m['ps_glow'] = 1
        nt = m.node_tree
        bs = nt.nodes.get('Principled BSDF')
        bs.inputs['Base Color'].default_value = (*cfg['base'], 1.0)
        bs.inputs['Roughness'].default_value = cfg['rough']
        bs.inputs['Metallic'].default_value = 0.0
        bs.inputs['Emission Color'].default_value = (*cfg['emit'], 1.0)
        bs.inputs['Emission Strength'].default_value = cfg['strength']
        mats[ename] = m

    return mats


def create_part_object(name, part, mats, parent):
    """Build one clean multi-material Blender mesh object with verified outward normals and optional explicit UVs."""
    by_mat = {}
    for comp in part.comps:
        mname = comp['mat']
        if mname not in mats:
            raise RuntimeError(f'Unknown material {mname} in part {name}')
        verts, faces, uvs = by_mat.setdefault(mname, ([], [], []))
        off = len(verts)
        cverts = [tuple(Vector(v)) for v in comp['verts']]
        verts.extend(cverts)
        cuvs = comp.get('uvs')
        if cuvs is not None:
            uvs.extend(tuple(uv) for uv in cuvs)
        else:
            uvs.extend([None] * len(cverts))
        faces.extend(tuple(off + idx for idx in f) for f in comp['faces'])

    all_verts = []
    all_uvs = []
    all_faces = []
    face_mats = []
    mat_list = list(by_mat.keys())
    for mi, mname in enumerate(mat_list):
        verts, faces, uvs = by_mat[mname]
        off = len(all_verts)
        all_verts.extend(verts)
        all_uvs.extend(uvs)
        for f in faces:
            if len(set(f)) >= 3:
                all_faces.append(tuple(off + idx for idx in f))
                face_mats.append(mi)

    me = bpy.data.meshes.new(name)
    me.from_pydata(all_verts, [], all_faces)
    for mname in mat_list:
        me.materials.append(mats[mname])
    for poly, mi in zip(me.polygons, face_mats):
        poly.material_index = mi
        poly.use_smooth = False

    bm = bmesh.new()
    bm.from_mesh(me)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(me)
    bm.free()
    me.validate()
    me.update()

    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    ob.parent = parent
    return ob, all_uvs


def bake_uv_and_wear(ob, explicit_uvs):
    """Assign world-scale box UVs (preserving explicit pane UVs) and 9-ray BVH cavity AO + bevel wear in COLOR_0."""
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

    emissive_names = set(EMISSIVE_MATS.keys()) | {'p3_sun_window'}
    has_explicit = len(explicit_uvs) == len(me.vertices)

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
            cavity = 1.0 - hits * 0.062  # 0.442..1.0 (deep forged recess contrast, never #000000)

        bevel = 1.0 - max(abs(n.x), abs(n.y), abs(n.z))

        for li in p.loop_indices:
            vi = me.loops[li].vertex_index
            co = verts_co[vi]
            if has_explicit and explicit_uvs[vi] is not None:
                uvs[li, 0] = explicit_uvs[vi][0]
                uvs[li, 1] = explicit_uvs[vi][1]
            else:
                uvs[li, 0] = co[u_ax] / TILE_WORLD
                uvs[li, 1] = co[v_ax] / TILE_WORLD * sign

            if is_emissive:
                cols[li] = (1.0, 1.0, 1.0, 1.0)
            else:
                edge_dot = max(0.0, min(1.0, n.dot(v_smooth[vi])))
                edge_wear = (1.0 - edge_dot) * 0.28 + bevel * 0.20
                z_norm = (co.z - z_min) / z_span
                grime = 0.84 + 0.16 * z_norm
                val = cavity * grime
                # Subtle warm/cool forged-iron edge highlight without washing out dark iron
                if mname in ('bay_bronze', 'bay_gold'):
                    r = min(1.12, val * (1.0 - edge_wear) + 1.12 * edge_wear)
                    g = min(1.10, val * (1.0 - edge_wear) + 1.08 * edge_wear)
                    b = min(1.06, val * (1.0 - edge_wear) + 1.00 * edge_wear)
                else:
                    r = min(1.10, val * (1.0 - edge_wear) + 1.08 * edge_wear)
                    g = min(1.10, val * (1.0 - edge_wear) + 1.09 * edge_wear)
                    b = min(1.12, val * (1.0 - edge_wear) + 1.11 * edge_wear)
                cols[li] = (max(0.42, r), max(0.42, g), max(0.43, b), 1.0)

    uv_layer.data.foreach_set('uv', uvs.ravel())
    ca.data.foreach_set('color', cols.ravel())


def build_kit_scene(tiles_dir: Path):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    S_raw = load_voidsworn_stack()
    tile_images = load_tile_images(tiles_dir)
    mats = build_materials(tile_images, S_raw)

    root = bpy.data.objects.new('shipyard_bay_kit', None)
    bpy.context.scene.collection.objects.link(root)
    root['kit'] = 'shipyard_bay'
    root['issue'] = 3598
    root['paint_stack'] = 'voidsworn'

    objs = {}
    stats = {}
    for name, builder in BAY_PARTS.BUILDERS.items():
        part = builder()
        ob, explicit_uvs = create_part_object(name, part, mats, root)
        bake_uv_and_wear(ob, explicit_uvs)
        ob.data.calc_loop_triangles()
        tris = len(ob.data.loop_triangles)
        objs[name] = ob
        stats[name] = dict(verts=len(ob.data.vertices), tris=tris, mats=[m.name for m in ob.data.materials])
        print(f'[bay_kit] part {name:20s} verts={len(ob.data.vertices):5d} tris={tris:5d}', flush=True)

    return root, objs, stats


def verify_glb_image_formats(out_path: Path):
    """Verify embedded GLB JSON mimeTypes and binary magic bytes (RULEBOOK 3.14 lossless normal/ORM)."""
    data = out_path.read_bytes()
    magic, version, total_len = struct.unpack_from('<4sII', data, 0)
    if magic != b'glTF' or version != 2 or total_len != len(data):
        raise RuntimeError(f'Invalid GLB header in {out_path}')
    json_len, json_type = struct.unpack_from('<II', data, 12)
    if json_type != 0x4E4F534A:
        raise RuntimeError(f'Missing GLB JSON chunk in {out_path}')
    gltf = json.loads(data[20:20 + json_len].decode('utf-8'))
    bin_off = 20 + json_len
    bin_len, bin_type = struct.unpack_from('<II', data, bin_off)
    if bin_type != 0x004E4942:
        raise RuntimeError(f'Missing GLB BIN chunk in {out_path}')
    bin_start = bin_off + 8
    bin_data = data[bin_start:bin_start + bin_len]

    images = gltf.get('images', [])
    textures = gltf.get('textures', [])
    bviews = gltf.get('bufferViews', [])

    def image_info(img_idx):
        img = images[img_idx]
        bv = bviews[img['bufferView']]
        off = bv.get('byteOffset', 0)
        raw = bin_data[off:off + bv['byteLength']]
        is_png = raw.startswith(b'\x89PNG\r\n\x1a\n')
        is_jpg = raw.startswith(b'\xff\xd8\xff')
        return img.get('name', f'img_{img_idx}'), img.get('mimeType', ''), bv['byteLength'], is_png, is_jpg

    lossless_slots = set()
    for mat in gltf.get('materials', []):
        pbr = mat.get('pbrMetallicRoughness', {})
        for slot, ref in (
            ('normal', mat.get('normalTexture')),
            ('orm', pbr.get('metallicRoughnessTexture')),
            ('occlusion', mat.get('occlusionTexture')),
            ('emission', mat.get('emissiveTexture')),
        ):
            if ref is None:
                continue
            src = textures[ref['index']]['source']
            lossless_slots.add((src, mat.get('name', ''), slot))

    failures = []
    for src, mname, slot in sorted(lossless_slots):
        iname, mime, nbytes, is_png, _ = image_info(src)
        if mime != 'image/png' or not is_png:
            failures.append(f'{mname}.{slot} -> {iname} (mime={mime}, png_sig={is_png}, bytes={nbytes})')
    if failures:
        raise RuntimeError('RULEBOOK 3.14 violation: non-PNG data/emission map(s): ' + '; '.join(failures))

    png_count = 0
    jpg_count = 0
    for idx in range(len(images)):
        iname, mime, nbytes, is_png, is_jpg = image_info(idx)
        if mime == 'image/png' and is_png:
            png_count += 1
        elif mime == 'image/jpeg' and is_jpg:
            jpg_count += 1
        else:
            raise RuntimeError(f'Image [{idx}] {iname} mime/magic mismatch: mime={mime} png={is_png} jpg={is_jpg}')
        print(f'[bay_kit]   img[{idx:2d}] {iname:24s} {mime:10s} {nbytes:7d} B', flush=True)
    print(f'[bay_kit] GLB format audit PASS: {png_count} lossless PNG (100% normal/ORM/emission), {jpg_count} JPEG albedo', flush=True)


def export_glb(root, objs, out_path: Path, stats: dict):
    out_path.parent.mkdir(parents=True, exist_ok=True)
    bpy.ops.object.select_all(action='DESELECT')
    root.select_set(True)
    for ob in objs.values():
        ob.select_set(True)
    bpy.context.view_layer.objects.active = root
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
        export_vertex_color_name='bay_wear',
        export_all_vertex_colors=False,
        export_image_format='AUTO',
        export_jpeg_quality=92,
        export_image_add_webp=False,
        export_image_webp_fallback=False,
    )
    for name, dropped in clean_glb(out_path).items():
        stats[name]['tris'] -= dropped
    size_kb = out_path.stat().st_size / 1024.0
    print(f'[bay_kit] exported {out_path} ({size_kb:.1f} KiB)', flush=True)
    verify_glb_image_formats(out_path)


def render_preview(objs, preview_dir: Path, use_cpu: bool = True):
    """Assemble the exact zero-G 1044x771 shipyard bay layout in Blender and render CPU inspection views."""
    preview_dir.mkdir(parents=True, exist_ok=True)
    sc = bpy.context.scene
    _set_cycles_device(24 if use_cpu else 32, use_cpu)
    sc.cycles.use_denoising = True
    sc.view_settings.view_transform = 'AgX'
    sc.view_settings.look = 'None'

    # Warm-amber deep-space nebula world echoing the live campaign shipyard backdrop
    world = bpy.data.worlds.new('BayPreviewWorld')
    sc.world = world
    world.use_nodes = True
    bg = world.node_tree.nodes.get('Background')
    bg.inputs['Color'].default_value = (0.095, 0.042, 0.022, 1.0)
    bg.inputs['Strength'].default_value = 0.65

    for ob in objs.values():
        ob.hide_render = True
        ob.hide_viewport = True

    def place(part_name, pos_godot, scale=(1.0, 1.0, 1.0), rot_godot_xyz=(0.0, 0.0, 0.0)):
        bx, by, bz = pos_godot[0], -pos_godot[2], pos_godot[1]
        dup = objs[part_name].copy()
        dup.parent = None
        dup.hide_render = False
        dup.hide_viewport = False
        dup.location = (bx, by, bz)
        dup.scale = (scale[0], scale[2], scale[1])
        dup.rotation_euler = Euler((rot_godot_xyz[0], -rot_godot_xyz[2], rot_godot_xyz[1]), 'XYZ')
        sc.collection.objects.link(dup)
        return dup

    def place_aimed(part_name, pos_godot, target_godot, scale=(1.0, 1.0, 1.0)):
        from_b = Vector((pos_godot[0], -pos_godot[2], pos_godot[1]))
        to_b = Vector((target_godot[0], -target_godot[2], target_godot[1]))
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
        return dup

    def place_span(part_name, a_g, b_g, width, base_w=0.26, bays=-1):
        a = Vector((a_g[0], -a_g[2], a_g[1]))
        b = Vector((b_g[0], -b_g[2], b_g[1]))
        d = b - a
        length = d.length
        if length < 0.01:
            return
        nb = bays if bays > 0 else max(1, int(round(length / (width * 2.4))))
        seg_len = length / nb
        ax = d.normalized()
        up = Vector((0, 0, 1)) if abs(ax.z) < 0.94 else Vector((1, 0, 0))
        right = ax.cross(up).normalized()
        real_up = right.cross(ax).normalized()
        rot_m = Matrix((
            (right.x, ax.x, real_up.x, 0),
            (right.y, ax.y, real_up.y, 0),
            (right.z, ax.z, real_up.z, 0),
            (0, 0, 0, 1),
        ))
        ws = width / base_w
        for i in range(nb):
            mid = a.lerp(b, (i + 0.5) / nb)
            dup = objs[part_name].copy()
            dup.parent = None
            dup.hide_render = False
            dup.hide_viewport = False
            dup.matrix_world = Matrix.Translation(mid) @ rot_m @ Matrix.Diagonal((ws, seg_len, ws, 1.0))
            sc.collection.objects.link(dup)

    # Exact 1044x771 zero-G orbital bay layout matching flagship_podium.gd
    side = 3.87
    top = 2.41
    floor_y = -1.70
    back = -3.60
    near = 4.60
    mid_y = floor_y + (top - floor_y) * 0.56
    inner_rail_x = side - 0.82

    # 1. Rear orbital bulkhead space-truss frame (5 posts + 3 horizontal rails + corner joints)
    for i in range(5):
        x = -side + i * side * 0.5
        place_span('bay_truss_unit', (x, floor_y, back), (x, top, back), 0.30, bays=5)
        for jy in (floor_y, mid_y, top):
            js = (0.88, 0.70, 0.88) if abs(jy - top) < 0.01 else (0.95, 0.95, 0.95)
            place('bay_truss_joint', (x, jy, back), js)
    for y in (floor_y, mid_y, top):
        place_span('bay_truss_unit', (-side, y, back), (side, y, back), 0.26)

    # 2. Side orbital drydock frames, overhead cross-girders, and diagonal corner space-frame braces
    for sx in (-1.0, 1.0):
        place_span('bay_truss_unit', (sx * side, floor_y, -1.0), (sx * side, top, -1.0), 0.26, bays=5)
        place_span('bay_truss_unit', (sx * side, top, back), (sx * side, top, 1.6), 0.26)
        place('bay_truss_joint', (sx * side, top, -1.0), (0.90, 0.90, 0.90))
        place('bay_truss_joint', (sx * side, top, 1.2), (0.85, 0.85, 0.85))
        place('bay_truss_joint', (sx * side, floor_y, -1.0), (0.90, 0.90, 0.90))
        # Diagonal corner space-frame gusset braces (strictly clear of Hollow Sun cone)
        place_span('bay_orbital_brace', (sx * side, top - 0.65, -1.0), (sx * (side - 0.65), top, -1.0), 0.16, base_w=0.16, bays=1)
        place_span('bay_orbital_brace', (sx * side, floor_y + 0.72, -1.0), (sx * inner_rail_x, floor_y, -1.0), 0.16, base_w=0.16, bays=1)
    for z in (-1.0, 1.2):
        place_span('bay_truss_unit', (-side, top, z), (side, top, z), 0.22)

    # 3. OPEN ZERO-G LOWER PERIMETER RAILS (NO center floor tracks, NO turntable plate, NO pedestal!)
    # Only outer perimeter spines and short flanking tie-beams; wide-open deep space under the ship!
    for sx in (-1.0, 1.0):
        place_span('bay_keel_rail', (sx * side, floor_y, back), (sx * side, floor_y, near), 0.24)
        place_span('bay_keel_rail', (sx * inner_rail_x, floor_y, back), (sx * inner_rail_x, floor_y, near), 0.22)
        for tz in (-1.8, -0.2, 1.4, 3.6):
            place_span('bay_truss_unit', (sx * side, floor_y, tz), (sx * inner_rail_x, floor_y, tz), 0.20, bays=1)
            place('bay_truss_joint', (sx * inner_rail_x, floor_y, tz), (0.76, 0.76, 0.76))
    # Rear lower perimeter beam is already built above; add far-front framing beam between inner rails (zero overlap)
    place_span('bay_truss_unit', (-inner_rail_x, floor_y, 3.6), (inner_rail_x, floor_y, 3.6), 0.20)

    # Narrow perimeter zero-G mag-track service strips along outer flanks and rear gallery ONLY, meeting edge-to-edge
    flank_mid_x = (side + inner_rail_x) * 0.5
    flank_w = max(0.42, min(0.58, (side - inner_rail_x) * 0.68))
    flank_outer_x = flank_mid_x + flank_w * 0.5
    back_depth = 0.62
    back_center_z = back + 0.46
    back_front_z = back_center_z + back_depth * 0.5
    back_span_x = flank_outer_x * 2.0
    nw_back = max(1, int(round(back_span_x)))
    back_seg = back_span_x / nw_back
    for i in range(nw_back):
        wx = -flank_outer_x + (i + 0.5) * back_seg
        place('bay_walkway_panel', (wx, floor_y + 0.14, back_center_z), (back_seg, 1.0, back_depth))
    flank_span_z = near - back_front_z
    nw_side = max(1, int(round(flank_span_z)))
    side_seg = flank_span_z / nw_side
    for sx in (-1.0, 1.0):
        for i in range(nw_side):
            wz = back_front_z + (i + 0.5) * side_seg
            place('bay_walkway_panel', (sx * flank_mid_x, floor_y + 0.14, wz), (flank_w, 1.0, side_seg))

    # 4. FOUR CANTILEVERED ZERO-G MAGNETIC MOORING PYLONS framing the open space void under the ship
    outrigger_len = 0.85
    for sx in (-1.0, 1.0):
        for pz in (-1.80, 1.40):
            rail_pt = (sx * inner_rail_x, floor_y, pz)
            tip_x = sx * (inner_rail_x - outrigger_len)
            place_aimed('bay_outrigger_arm', rail_pt, (tip_x, floor_y, pz), (1.0, 1.0, outrigger_len))
            pylon_pos = (sx * (inner_rail_x - outrigger_len * 0.94), floor_y + 0.10, pz)
            place_aimed('bay_mooring_pylon', pylon_pos, (0.0, floor_y + 0.10, 0.0))

    # 5. Control towers + red beacons + service gallery + roof baffle canopies
    tower_h = top - floor_y - 0.2
    for sx in (-1.0, 1.0):
        place('bay_control_tower', (sx * (side + 0.45), (top + floor_y - 0.2) * 0.5, back - 0.1),
              (sx, tower_h / 4.0, 1.0))
        place('bay_beacon_red', (sx * (side + 0.62), top - 0.05, back + 0.18), (0.88, 0.88, 0.88))
    place('bay_service_module', (-0.9, mid_y + 0.22, back - 0.4))
    for i in range(3):
        place('bay_roof_plate', (-side * 0.6 + i * side * 0.6, top + 0.05, back + 0.7))

    # 6. ZERO-G RAIL-MOUNTED ROBOTIC WELDER GANTRY & ARTICULATED UMBILICAL BOOMS
    # Overhead robotic welder gantry (clamped to front overhead girder at cx = +1.12, leaning LEFT away from Hollow Sun)
    place('bay_welder_gantry', (1.12, top, -1.0))
    # Upper-left articulated umbilical boom clamped to overhead girder reaching down-inward toward port-dorsal bay
    place_aimed('bay_umbilical_arm', (-1.52, top - 0.02, -1.0), (-0.84, top - 0.88, -0.32), (0.92, 0.92, 1.06))
    # Left & right side-post zero-G umbilical booms reaching horizontally inward (right boom at y=-0.15, well below Hollow Sun!)
    place_aimed('bay_umbilical_arm', (-side, 0.22, -1.0), (-2.981, 0.05, -0.78), (0.92, 0.92, 0.916))
    place_aimed('bay_umbilical_arm', (side, -0.15, -1.0), (2.981, -0.02, -0.78), (0.92, 0.92, 0.916))
    # Pair of rear lower-mid telemetry umbilical booms anchored cleanly below service gallery & Hollow Sun (clear of R=2.88)
    for sx in (-1.0, 1.0):
        place_aimed('bay_umbilical_arm', (sx * side * 0.5, -0.45, back), (sx * side * 0.44, -0.38, back + 0.72), (0.85, 0.85, 0.74))

    # 7. Top back rail amber running beacons + 4 aimed armored work floodlights
    for i in range(3):
        place('bay_beacon_amber', (-side + side * i, top + 0.125, back), (0.72, 0.48, 0.72))
    flood_heads = (
        (-side + 0.16, top - 0.88, back + 0.14),
        (side - 0.16, top - 0.88, back + 0.14),
        (-side, top - 0.15, 1.2),
        (side, top - 0.15, 1.2),
    )
    for spot_g in flood_heads:
        place_aimed('bay_floodlight', spot_g, (0.0, 0.0, 0.0))

    # Battle key + fill lighting approximating Look.apply V2
    key_data = bpy.data.lights.new('Key', 'SUN')
    key_data.energy = 4.6
    key_data.color = (1.0, 0.96, 0.90)
    key_obj = bpy.data.objects.new('Key', key_data)
    sc.collection.objects.link(key_obj)
    key_obj.rotation_euler = Vector((-0.70, 0.70, -0.13)).to_track_quat('-Z', 'Y').to_euler()

    fill_data = bpy.data.lights.new('Fill', 'SUN')
    fill_data.energy = 0.72
    fill_data.color = (0.55, 0.68, 0.90)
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
    shots = [
        ('bay_full_1044x771.png', (1044, 771), Vector((0.0, -math.cos(tilt) * dist, math.sin(tilt) * dist)), Vector((0.0, 0.0, 0.0))),
        ('crop_lower_zerog_void.png', (720, 540), Vector((2.1, -4.6, 0.45)), Vector((0.0, 0.2, -1.45))),
        ('crop_tower_windows.png', (720, 540), Vector((-1.9, 1.3, 1.35)), Vector((-4.15, 3.65, 0.85))),
        ('crop_welder_and_umbilical.png', (720, 540), Vector((0.4, -3.2, 1.75)), Vector((0.35, 1.0, 1.65))),
    ]
    for fname, (rw, rh), eye, target in shots:
        sc.render.resolution_x = rw
        sc.render.resolution_y = rh
        sc.render.resolution_percentage = 100
        cam_obj.location = eye
        cam_obj.rotation_euler = (target - eye).to_track_quat('-Z', 'Y').to_euler()
        sc.render.filepath = str(preview_dir / fname)
        bpy.ops.render.render(write_still=True)
        print(f'[bay_kit] rendered {fname}', flush=True)


def main():
    argv = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else []
    ap = argparse.ArgumentParser()
    ap.add_argument('--tiles-out', required=True, help='Folder to write or reuse baked PBR tiles')
    ap.add_argument('--out', required=True, help='Output .glb path')
    ap.add_argument('--reuse-tiles', action='store_true', help='Skip Cycles tile bake and load existing tiles')
    ap.add_argument('--samples', type=int, default=8, help='Cycles bake samples per tile')
    ap.add_argument('--cpu', action='store_true', help='Run Cycles strictly on CPU (for PC_GPU_MODE=none)')
    ap.add_argument('--preview', default='', help='Optional folder to render Cycles bay inspection shots')
    args = ap.parse_args(argv)

    tiles_dir = Path(args.tiles_out)
    out_path = Path(args.out)

    if not args.reuse_tiles:
        bake_tiles(tiles_dir, samples=args.samples, use_cpu=args.cpu)

    root, objs, stats = build_kit_scene(tiles_dir)
    export_glb(root, objs, out_path, stats)

    report_path = tiles_dir / 'kit_manifest.json'
    report_path.write_text(json.dumps(dict(
        glb=str(out_path),
        part_count=len(stats),
        total_tris=sum(v['tris'] for v in stats.values()),
        parts=stats,
    ), indent=2) + '\n', encoding='utf-8')
    print(f'[bay_kit] total parts={len(stats)} total_tris={sum(v["tris"] for v in stats.values())}', flush=True)

    if args.preview:
        render_preview(objs, Path(args.preview), use_cpu=args.cpu)


if __name__ == '__main__':
    main()
