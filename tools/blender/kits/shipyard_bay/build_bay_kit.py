"""Build, paint, and export the authored shipyard preview bay kit (issue 3296, R362).

Bakes repeating 1024x1024 PBR tiles directly from the Sunward Crusade ship paint
stack (tools/blender/kits/voidsworn/stack.py via tools/blender/kits/shared/paint_stack.py),
adds seamless industrial service seams, rivets, brushed wear, and soot streaks,
builds all 17 bay parts from tools/blender/kits/shipyard_bay/parts.py, computes
per-part 3D BVH cavity AO and bevel edge wear into COLOR_0 (bay_wear), and
exports godot/assets/shipyard/shipyard_bay_kit.glb.

Run through tmo.bat on Ryan's PC:
  Bake tiles (GPU):
    PC_GPU_MODE=shared PC_GPU_RAM_GB=4 PC_GPU_VRAM_GB=4 tmo.bat 600 blender.exe -b --python-exit-code 1 -P tools/blender/kits/shipyard_bay/build_bay_kit.py -- --tiles-out <dir> --out godot/assets/shipyard/shipyard_bay_kit.glb
  Rebuild meshes / export reusing baked tiles (CPU):
    PC_GPU_MODE=none tmo.bat 300 blender.exe -b --python-exit-code 1 -P tools/blender/kits/shipyard_bay/build_bay_kit.py -- --tiles-out <dir> --reuse-tiles --out godot/assets/shipyard/shipyard_bay_kit.glb
  Optional visual proof renders (GPU):
    add --preview <dir> to render a full bay mockup (1044x771) plus close crops.
"""
import argparse
import importlib.util
import json
import math
import os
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

RES = 1024
TILE_WORLD = 1.25  # world repeat scale in bay units (~820 texels/unit)

# Each bay structural material maps to a real voidsworn/stack.py zone + finish tuning.
BAY_ZONES = {
    'bay_frame':  dict(vs_zone='siron',   gain=0.88, style='girder', metal_floor=0.0),
    'bay_plate':  dict(vs_zone='siron',   gain=1.02, style='plate',  metal_floor=0.0),
    'bay_cradle': dict(vs_zone='siron2',  gain=0.78, style='heavy',  metal_floor=0.36),
    'bay_trim':   dict(vs_zone='sworn',   gain=1.18, style='worked', metal_floor=0.0),
    'bay_dark':   dict(vs_zone='dark',    gain=1.10, style='dark',   metal_floor=0.0),
    'bay_crane':  dict(vs_zone='sbronze', gain=1.38, style='crane',  metal_floor=0.0),
}

# Authored emissive lens / window materials. Look.hull("voidsworn") scales emission by 1.6x
# under V2, so these Blender strengths stay richly colored (amber/red/warm-white) without
# blowing out to white or casting bloom fog into adjacent trusses and dark space (run 2).
EMISSIVE_MATS = {
    'bay_window_lit': dict(base=(0.24, 0.10, 0.03), emit=(1.0, 0.48, 0.10), strength=0.90, rough=0.14),
    'bay_window_dark': dict(base=(0.03, 0.035, 0.045), emit=(0.0, 0.0, 0.0), strength=0.0, rough=0.12),
    'bay_vent_ember': dict(base=(0.14, 0.05, 0.02), emit=(0.95, 0.30, 0.05), strength=0.80, rough=0.35),
    'bay_glow_amber': dict(base=(0.38, 0.15, 0.02), emit=(1.0, 0.42, 0.05), strength=1.05, rough=0.10),
    'bay_glow_red':   dict(base=(0.36, 0.04, 0.03), emit=(1.0, 0.10, 0.06), strength=1.35, rough=0.10),
    'bay_glow_work':  dict(base=(0.36, 0.32, 0.25), emit=(1.0, 0.86, 0.66), strength=0.80, rough=0.10),
}


def load_voidsworn_stack():
    spec = importlib.util.spec_from_file_location('bay_vs_stack', KITS / 'voidsworn' / 'stack.py')
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def _periodic_blur(arr, passes=4):
    """Fast wrap-around box blur in pure NumPy (zero external image library dependency)."""
    out = arr.astype(np.float32, copy=True)
    for _ in range(passes):
        out = (
            out
            + np.roll(out, 1, axis=0) + np.roll(out, -1, axis=0)
            + np.roll(out, 1, axis=1) + np.roll(out, -1, axis=1)
        ) * 0.2
    return out


def _add_service_details(zone_name, style, albedo, orm, normal, bare_lin):
    """Layer seamless dockyard panel seams, rivets, brushed wear, and soot onto stack tiles.

    All procedural patterns are own work dedicated CC0 (RULEBOOK 5.13).
    """
    n = albedo.shape[0]
    yy, xx = np.mgrid[0:n, 0:n].astype(np.float32) / float(n)
    height = np.zeros((n, n), dtype=np.float32)
    rivet_mask = np.zeros((n, n), dtype=np.float32)

    def h_line(y0, w_px, depth):
        dist = np.abs(((yy - y0 + 0.5) % 1.0) - 0.5) * n
        mask = np.clip(1.0 - dist / max(w_px, 1.0), 0.0, 1.0)
        return -depth * (mask * mask)

    def v_line(x0, w_px, depth):
        dist = np.abs(((xx - x0 + 0.5) % 1.0) - 0.5) * n
        mask = np.clip(1.0 - dist / max(w_px, 1.0), 0.0, 1.0)
        return -depth * (mask * mask)

    def rect_seam(x0, y0, x1, y1, w_px, depth):
        dx0 = np.abs(xx - x0) * n
        dx1 = np.abs(xx - x1) * n
        dy0 = np.abs(yy - y0) * n
        dy1 = np.abs(yy - y1) * n
        in_x = (xx >= x0 - w_px / n) & (xx <= x1 + w_px / n)
        in_y = (yy >= y0 - w_px / n) & (yy <= y1 + w_px / n)
        edge = np.minimum(
            np.where(in_y, np.minimum(dx0, dx1), 1e6),
            np.where(in_x, np.minimum(dy0, dy1), 1e6),
        )
        m = np.clip(1.0 - edge / max(w_px, 1.0), 0.0, 1.0)
        return -depth * (m * m)

    def add_rivets(xs, ys, rad_px=3.2):
        nonlocal height, rivet_mask
        for rx in xs:
            dx = (((xx - rx + 0.5) % 1.0) - 0.5) * n
            for ry in ys:
                dy = (((yy - ry + 0.5) % 1.0) - 0.5) * n
                r = np.hypot(dx, dy)
                dome = np.clip(1.0 - (r / rad_px) ** 2, 0.0, 1.0)
                ring = np.exp(-((r - rad_px * 1.15) / 1.4) ** 2)
                height += dome * 0.0028 - ring * 0.0014
                rivet_mask = np.maximum(rivet_mask, dome)

    # Primary forged plate grid (seamless across 0..1)
    if style in ('plate', 'heavy', 'crane'):
        for y0 in (0.0, 0.5):
            height = np.minimum(height, h_line(y0, 4.5, 0.0055))
        for x0 in (0.0, 0.25, 0.5, 0.75):
            height = np.minimum(height, v_line(x0, 4.0, 0.0050))
        # Recessed maintenance cover + louvre vent bars inside one panel bay
        height = np.minimum(height, rect_seam(0.06, 0.08, 0.21, 0.42, 3.2, 0.0045))
        height = np.minimum(height, rect_seam(0.55, 0.58, 0.71, 0.90, 3.2, 0.0045))
        for sy in np.linspace(0.62, 0.84, 7):
            height = np.minimum(height, rect_seam(0.58, sy, 0.68, sy + 0.012, 2.0, 0.0040))
        # Ordered Sunward rivet rows along plate borders
        rx = np.linspace(0.025, 0.975, 16)
        add_rivets(rx, (0.022, 0.478, 0.522, 0.978), rad_px=3.0)
    elif style in ('girder', 'worked'):
        # Rolled forged flange seams + heavy splice bolts
        for y0 in (0.0, 0.25, 0.5, 0.75):
            height = np.minimum(height, h_line(y0, 3.5, 0.0042))
        for x0 in (0.0, 0.5):
            height = np.minimum(height, v_line(x0, 3.5, 0.0040))
        add_rivets(np.linspace(0.04, 0.96, 12), (0.03, 0.22, 0.53, 0.72), rad_px=3.2)
    else:
        # Dark recessed backing: subtle ribbed grid
        for y0 in (0.0, 0.5):
            height = np.minimum(height, h_line(y0, 3.5, 0.0035))
        for x0 in (0.0, 0.5):
            height = np.minimum(height, v_line(x0, 3.5, 0.0035))

    # Brushed directional steel grain (seamless periodic sine stack)
    brush = (
        0.014 * np.sin(xx * math.tau * 96.0 + 0.6 * np.sin(yy * math.tau * 4.0))
        + 0.008 * np.sin(xx * math.tau * 210.0 - 0.4 * np.sin(yy * math.tau * 9.0))
    ).astype(np.float32)
    height += brush * 0.0005

    # Grime shoulders along seams + sparse vertical soot streaks trailing from joints
    cavity = (height < -0.0012).astype(np.float32)
    residue = _periodic_blur(cavity, passes=10)
    residue = np.clip(residue * 2.4, 0.0, 1.0)

    streaks = np.zeros((n, n), dtype=np.float32)
    for sx, sy, amp in ((0.06, 0.42, 0.22), (0.25, 0.50, 0.18), (0.55, 0.90, 0.24), (0.75, 0.0, 0.16)):
        dx = (((xx - sx + 0.5) % 1.0) - 0.5)
        dy = (yy - sy) % 1.0
        trail = np.exp(-((dx / 0.014) ** 2)) * np.exp(-dy * 5.0) * np.clip(dy * 18.0, 0.0, 1.0)
        streaks += trail * amp
    streaks = np.clip(streaks, 0.0, 0.45)

    # Normal perturbation from seamless height gradient
    gx = (np.roll(height, -1, axis=1) - np.roll(height, 1, axis=1)) / (2.0 * TILE_WORLD / n)
    gy = (np.roll(height, -1, axis=0) - np.roll(height, 1, axis=0)) / (2.0 * TILE_WORLD / n)
    nv = normal[..., :3] * 2.0 - 1.0
    nv[..., 0] -= gx * 0.85
    nv[..., 1] -= gy * 0.85
    nv /= np.maximum(np.linalg.norm(nv, axis=2, keepdims=True), 1e-6)
    normal_out = normal.copy()
    normal_out[..., :3] = np.clip(nv * 0.5 + 0.5, 0.0, 1.0)

    # Albedo: deepen seams & soot shoulders, polish rivet crowns and seam bevel lips
    albedo_out = albedo.copy()
    recess_dark = cavity * 0.44
    albedo_out[..., :3] *= np.clip((1.0 - recess_dark) * (1.0 - residue * 0.36) * (1.0 - streaks) + brush, 0.12, 1.25)[..., None]
    lip_wear = np.clip(np.hypot(gx, gy) * 0.09, 0.0, 0.18) + rivet_mask * 0.24
    bare_arr = np.asarray(bare_lin, dtype=np.float32)
    albedo_out[..., :3] = albedo_out[..., :3] * (1.0 - lip_wear[..., None]) + bare_arr * lip_wear[..., None]

    # Gentle crane hazard chevron stripe near bottom edge on crane zone
    if style == 'crane':
        band = (yy > 0.04) & (yy < 0.13)
        diag = (((xx * 10.0 + yy * 10.0) % 1.0) < 0.46) & band
        albedo_out[diag, :3] *= 0.32

    albedo_out[..., :3] = np.clip(albedo_out[..., :3], 0.0, 1.0)

    # ORM: R=AO, G=Roughness, B=Metallic
    orm_out = orm.copy()
    orm_out[..., 0] = np.clip(orm_out[..., 0] * (1.0 - cavity * 0.45 - residue * 0.32), 0.35, 1.0)
    orm_out[..., 1] = np.clip(orm_out[..., 1] + residue * 0.18 + streaks * 0.22 - lip_wear * 0.20, 0.18, 0.94)
    orm_out[..., 2] = np.clip(orm_out[..., 2] * (1.0 - residue * 0.25) + rivet_mask * 0.20, 0.0, 0.96)
    return albedo_out, orm_out, normal_out


def _set_cycles_device(samples: int, use_cpu: bool):
    sc = bpy.context.scene
    sc.render.engine = 'CYCLES'
    sc.cycles.samples = samples
    if use_cpu:
        sc.cycles.device = 'CPU'
        return 'CPU'
    return PS.gpu(samples)


def bake_tiles(tiles_dir: Path, samples: int = 8, use_cpu: bool = False):
    """Bake repeating PBR tiles from voidsworn/stack.py via shared/paint_stack.py."""
    tiles_dir.mkdir(parents=True, exist_ok=True)
    bpy.ops.wm.read_factory_settings(use_empty=True)
    S = load_voidsworn_stack()
    # Clean repeating coupons: keep forged-iron surface look, disable ship-scale mottle drift.
    S.LAYERS = dict(S.LAYERS, mottle_range=0.02, side_dark=0.0)
    dev = _set_cycles_device(samples, use_cpu)
    print(f'[bay_kit] tile bake device: {dev}, res={RES}, samples={samples}', flush=True)

    trim_rows = S.trim_sheet()
    tiles = {k: PS.np_image(f'bay_trim_{k}', v, colour=True) for k, v in trim_rows.items()}
    masks = PS.new_image('bay_coupon_masks', 8, False, (1.0, 0.0, 1.0, 1.0))

    # Flat UV-mapped baking plane in normalized ship coordinates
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

    # Bake each distinct voidsworn zone once, then specialize per bay zone with service details
    raw_cache = {}
    for vs_zone in sorted({cfg['vs_zone'] for cfg in BAY_ZONES.values()}):
        mat = PS.zone_material(S, vs_zone, 'P', masks, tiles, [], None, ())
        plane.data.materials.clear()
        plane.data.materials.append(mat)
        baked = {}
        for ch, out_lbl in (('albedo', 'ALBEDO'), ('orm', 'ORM'), ('normal', None)):
            im = PS.new_image(f'raw_{vs_zone}_{ch}', RES, ch == 'albedo')
            PS._target([mat], im)
            PS._emit_switch(mat, out_lbl)
            PS.bake(plane, 'NORMAL' if ch == 'normal' else 'EMIT', 0)
            px = np.empty(RES * RES * 4, dtype=np.float32)
            im.pixels.foreach_get(px)
            baked[ch] = px.reshape(RES, RES, 4)
            bpy.data.images.remove(im)
        raw_cache[vs_zone] = baked
        print(f'[bay_kit] baked raw voidsworn zone {vs_zone}', flush=True)

    bpy.data.objects.remove(plane, do_unlink=True)

    # Produce finished per-zone tile maps and save to tiles_dir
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
        alb, orm, nrm = _add_service_details(zname, cfg['style'], alb, orm, nrm, bare_lin)
        for ch, arr in (('albedo', alb), ('orm', orm), ('normal', nrm)):
            im = PS.new_image(f'{zname}_{ch}', RES, ch == 'albedo')
            im.pixels.foreach_set(arr.ravel())
            PS.save(im, str(tiles_dir), f'{zname}_{ch}')
            bpy.data.images.remove(im)
        mean_lin = float(alb[..., :3].mean())
        mean_srgb = (mean_lin ** (1.0 / 2.2)) * 255.0
        summary[zname] = dict(
            vs_zone=cfg['vs_zone'],
            mean_srgb=round(mean_srgb, 1),
            mean_rough=round(float(orm[..., 1].mean()), 3),
            mean_metal=round(float(orm[..., 2].mean()), 3),
        )
        print(f'[bay_kit] tile {zname}: mean_sRGB={mean_srgb:.1f} rough={orm[..., 1].mean():.2f} metal={orm[..., 2].mean():.2f}', flush=True)

    (tiles_dir / 'tiles_report.json').write_text(json.dumps(summary, indent=2) + '\n', encoding='utf-8')


def load_tile_images(tiles_dir: Path):
    loaded = {}
    for zname in BAY_ZONES:
        loaded[zname] = {}
        for ch in ('albedo', 'orm', 'normal'):
            fpath = tiles_dir / f'{zname}_{ch}.png'
            if not fpath.exists():
                raise FileNotFoundError(f'Missing baked tile map: {fpath}')
            im = bpy.data.images.load(str(fpath))
            im.name = f'{zname}_{ch}'
            im.colorspace_settings.name = 'sRGB' if ch == 'albedo' else 'Non-Color'
            im.pack()
            loaded[zname][ch] = im
    return loaded


def build_materials(tile_images):
    mats = {}
    for zname, maps in tile_images.items():
        m = bpy.data.materials.new(zname)
        m.use_nodes = True
        # Ship-kit material extras read by godot/render/look.gd Look.hull()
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

        # Multiply albedo by geometry-baked COLOR_0 (bay_wear) cavity AO & bevel wear
        vcol = nt.nodes.new('ShaderNodeVertexColor')
        vcol.layer_name = 'bay_wear'
        mul = nt.nodes.new('ShaderNodeMix')
        mul.data_type = 'RGBA'
        mul.blend_type = 'MULTIPLY'
        mul.inputs['Factor'].default_value = 1.0
        nt.links.new(tex['albedo'].outputs['Color'], mul.inputs['A'])
        nt.links.new(vcol.outputs['Color'], mul.inputs['B'])
        nt.links.new(mul.outputs['Result'], bs.inputs['Base Color'])

        # ORM: R=Occlusion (via glTF Settings node), G=Roughness, B=Metallic
        sep = nt.nodes.new('ShaderNodeSeparateColor')
        nt.links.new(tex['orm'].outputs['Color'], sep.inputs['Color'])
        nt.links.new(sep.outputs['Green'], bs.inputs['Roughness'])
        nt.links.new(sep.outputs['Blue'], bs.inputs['Metallic'])

        # Attach Occlusion channel for glTF exporter (R of ORM)
        gltf_grp = bpy.data.node_groups.get('glTF Material Output')
        if gltf_grp is None:
            gltf_grp = bpy.data.node_groups.new('glTF Material Output', 'ShaderNodeTree')
            gltf_grp.interface.new_socket(name='Occlusion', in_out='INPUT', socket_type='NodeSocketFloat')
        occ_node = nt.nodes.new('ShaderNodeGroup')
        occ_node.node_tree = gltf_grp
        nt.links.new(sep.outputs['Red'], occ_node.inputs['Occlusion'])

        nrm = nt.nodes.new('ShaderNodeNormalMap')
        nrm.inputs['Strength'].default_value = 0.85
        nt.links.new(tex['normal'].outputs['Color'], nrm.inputs['Color'])
        nt.links.new(nrm.outputs['Normal'], bs.inputs['Normal'])
        mats[zname] = m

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
    """Build one clean multi-material Blender mesh object with verified outward normals."""
    by_mat = {}
    for comp in part.comps:
        mname = comp['mat']
        if mname not in mats:
            raise RuntimeError(f'Unknown material {mname} in part {name}')
        verts, faces = by_mat.setdefault(mname, ([], []))
        off = len(verts)
        verts.extend(tuple(Vector(v)) for v in comp['verts'])
        faces.extend(tuple(off + idx for idx in f) for f in comp['faces'])

    all_verts = []
    all_faces = []
    face_mats = []
    mat_list = list(by_mat.keys())
    for mi, mname in enumerate(mat_list):
        verts, faces = by_mat[mname]
        off = len(all_verts)
        all_verts.extend(verts)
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

    # Fix any inconsistent winding via bmesh outward normal recalculation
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
    return ob


def bake_uv_and_wear(ob):
    """Assign world-scale box UVs and BVH-raycasted cavity AO + bevel edge wear in COLOR_0."""
    me = ob.data
    me.uv_layers.new(name='bay_tile_uv')
    me.color_attributes.new(name='bay_wear', type='FLOAT_COLOR', domain='CORNER')
    uv_layer = me.uv_layers['bay_tile_uv']
    ca = me.color_attributes['bay_wear']
    me.color_attributes.active_color = ca

    # Build BVH of this part for self-cavity occlusion raycasting
    verts_co = [v.co.copy() for v in me.vertices]
    polys_idx = [tuple(p.vertices) for p in me.polygons]
    tree = BVHTree.FromPolygons(verts_co, polys_idx)

    # Smooth vertex normals to detect sharp/beveled edges (high angle = exposed worn edge)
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

    for p in me.polygons:
        n = p.normal
        axis = max(range(3), key=lambda k: abs(n[k]))
        u_ax, v_ax = ((1, 2), (2, 0), (0, 1))[axis]
        sign = 1.0 if n[axis] >= 0.0 else -1.0

        # 5-ray hemisphere cavity AO test against this part's real 3D geometry
        c = p.center
        t1 = n.cross(Vector((0.0, 0.0, 1.0)))
        if t1.length < 0.1:
            t1 = n.cross(Vector((0.0, 1.0, 0.0)))
        t1.normalize()
        t2 = n.cross(t1)
        hits = 0
        ray_dirs = (
            n,
            (n + t1 * 0.72).normalized(),
            (n - t1 * 0.72).normalized(),
            (n + t2 * 0.72).normalized(),
            (n - t2 * 0.72).normalized(),
        )
        for rd in ray_dirs:
            if tree.ray_cast(c + n * 0.004, rd, 0.36)[0] is not None:
                hits += 1
        cavity = 1.0 - hits * 0.095  # 0.525..1.0 (never crushes to black)

        # Bevel / chamfer face highlight: angled faces catch subtle worn-metal lift
        bevel = 1.0 - max(abs(n.x), abs(n.y), abs(n.z))
        mname = me.materials[p.material_index].name if p.material_index < len(me.materials) else ''
        is_emissive = mname in EMISSIVE_MATS

        for li in p.loop_indices:
            vi = me.loops[li].vertex_index
            co = verts_co[vi]
            uvs[li, 0] = co[u_ax] / TILE_WORLD
            uvs[li, 1] = co[v_ax] / TILE_WORLD * sign
            if is_emissive:
                cols[li] = (1.0, 1.0, 1.0, 1.0)
            else:
                # Edge prominence where face meets an angled neighbor
                edge_dot = max(0.0, min(1.0, n.dot(v_smooth[vi])))
                edge_wear = (1.0 - edge_dot) * 0.24 + bevel * 0.18
                # Subtle bottom-to-top industrial grime gradient (heavier soot lower down)
                z_norm = (co.z - z_min) / z_span
                grime = 0.88 + 0.14 * z_norm
                val = cavity * grime
                # Mix gently toward cool bright worn iron on exposed corners/bevels
                r = min(1.18, val * (1.0 - edge_wear) + 1.15 * edge_wear)
                g = min(1.18, val * (1.0 - edge_wear) + 1.16 * edge_wear)
                b = min(1.20, val * (1.0 - edge_wear) + 1.18 * edge_wear)
                cols[li] = (max(0.42, r), max(0.42, g), max(0.43, b), 1.0)

    uv_layer.data.foreach_set('uv', uvs.ravel())
    ca.data.foreach_set('color', cols.ravel())


def build_kit_scene(tiles_dir: Path):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    tile_images = load_tile_images(tiles_dir)
    mats = build_materials(tile_images)

    root = bpy.data.objects.new('shipyard_bay_kit', None)
    bpy.context.scene.collection.objects.link(root)
    root['kit'] = 'shipyard_bay'
    root['issue'] = 3296
    root['paint_stack'] = 'voidsworn'

    objs = {}
    stats = {}
    for name, builder in BAY_PARTS.BUILDERS.items():
        part = builder()
        ob = create_part_object(name, part, mats, root)
        bake_uv_and_wear(ob)
        ob.data.calc_loop_triangles()
        tris = len(ob.data.loop_triangles)
        objs[name] = ob
        stats[name] = dict(verts=len(ob.data.vertices), tris=tris, mats=[m.name for m in ob.data.materials])
        print(f'[bay_kit] part {name:20s} verts={len(ob.data.vertices):5d} tris={tris:5d}', flush=True)

    return root, objs, stats


def export_glb(root, objs, out_path: Path):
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
        export_image_format='JPEG',
        export_jpeg_quality=88,
    )
    size_kb = out_path.stat().st_size / 1024.0
    print(f'[bay_kit] exported {out_path} ({size_kb:.1f} KiB)', flush=True)


def render_preview(objs, preview_dir: Path, use_cpu: bool = False):
    """Assemble the exact 1044x771 shipyard bay layout in Blender and render inspection views."""
    preview_dir.mkdir(parents=True, exist_ok=True)
    sc = bpy.context.scene
    _set_cycles_device(24 if use_cpu else 32, use_cpu)
    sc.cycles.use_denoising = True
    sc.view_settings.view_transform = 'AgX'
    sc.view_settings.look = 'None'

    # Dark deep-space world with subtle cool nebula fill so shadows match Godot bay sky
    world = bpy.data.worlds.new('BayPreviewWorld')
    sc.world = world
    world.use_nodes = True
    bg = world.node_tree.nodes.get('Background')
    bg.inputs['Color'].default_value = (0.035, 0.055, 0.095, 1.0)
    bg.inputs['Strength'].default_value = 0.75

    # Hide source template parts at origin (we instance them in the assembled bay)
    for ob in objs.values():
        ob.hide_render = True
        ob.hide_viewport = True

    def place(part_name, pos_godot, scale=(1.0, 1.0, 1.0), rot_godot_xyz=(0.0, 0.0, 0.0)):
        # Godot (x, y, z) -> Blender (x, -z, y)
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

    def place_span(part_name, a_g, b_g, width, base_w=0.26, bays=-1):
        # Convert Godot endpoints to Blender coordinates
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
        # Local +Y = ax, +X = right, +Z = real_up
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

    # Exact 1044x771 bay layout from flagship_podium.gd
    side = 3.87
    top = 2.41
    floor_y = -1.7
    back = -3.6
    near = 4.6
    mid_y = floor_y + (top - floor_y) * 0.56
    keel = -0.62
    table_y = keel - 0.07
    pad_y = floor_y + 0.17

    # Back gantry posts & horizontal rails + corner joints
    for i in range(5):
        x = -side + i * side * 0.5
        place_span('bay_truss_unit', (x, floor_y, back), (x, top, back), 0.30, bays=5)
        for jy in (floor_y, mid_y, top):
            js = (0.88, 0.70, 0.88) if abs(jy - top) < 0.01 else (0.95, 0.95, 0.95)
            place('bay_truss_joint', (x, jy, back), js)
    for y in (floor_y, mid_y, top):
        place_span('bay_truss_unit', (-side, y, back), (side, y, back), 0.26)

    # Side frames & overhead
    for sx in (-1.0, 1.0):
        place_span('bay_truss_unit', (sx * side, floor_y, -1.0), (sx * side, top, -1.0), 0.26, bays=5)
        place_span('bay_truss_unit', (sx * side, top, back), (sx * side, top, 1.6), 0.26)
        place('bay_truss_joint', (sx * side, top, -1.0), (0.90, 0.90, 0.90))
        place('bay_truss_joint', (sx * side, top, 1.2), (0.85, 0.85, 0.85))
    for z in (-1.0, 1.2):
        place_span('bay_truss_unit', (-side, top, z), (side, top, z), 0.22)

    # Slipway deck keel rails, cross trusses, and plated walkways
    for sx in (-side, -0.9, 0.0, 0.9, side):
        place_span('bay_keel_rail', (sx, floor_y, back), (sx, floor_y, near), 0.24)
    for z in (back, -1.0, 0.0, 1.4, 3.8):
        place_span('bay_truss_unit', (-side, floor_y, z), (side, floor_y, z), 0.22)
    # Back walkway tiled
    nw_back = max(1, int(round(side * 2.0 / 1.0)))
    for i in range(nw_back):
        wx = -side + (i + 0.5) * (side * 2.0 / nw_back)
        place('bay_walkway_panel', (wx, floor_y + 0.16, back + 0.5), (side * 2.0 / nw_back, 1.0, 0.72))
    # Side walkways tiled
    nw_side = max(1, int(round((near - back) / 1.0)))
    for sx in (-1.0, 1.0):
        for i in range(nw_side):
            wz = back + (i + 0.5) * ((near - back) / nw_side)
            place('bay_walkway_panel', (sx * (side - 0.55), floor_y + 0.16, wz), (0.58, 1.0, (near - back) / nw_side))

    # Cradle: deck pad, turntable, pedestal, 4 hydraulic struts
    place('bay_deck_pad', (0.0, pad_y, 0.0))
    place('bay_turntable', (0.0, table_y, 0.0))
    place('bay_pedestal', (0.0, (table_y + pad_y) * 0.5, 0.0), (1.0, table_y - pad_y, 1.0))
    for a_idx in range(4):
        ang = math.pi * 0.25 + a_idx * math.pi * 0.5
        dx, dz = math.cos(ang), math.sin(ang)
        top_pt = (dx * 0.75, table_y - 0.08, dz * 0.75)
        foot_pt = ((1.0 if dx >= 0 else -1.0) * 0.90, pad_y + 0.06, (1.0 if dz >= 0 else -1.0) * 0.75)
        place_span('bay_strut', top_pt, foot_pt, 0.10, base_w=0.10, bays=1)

    # Control towers + red beacons (mounted on outboard front roof crown, clear of side overhead girders)
    tower_h = top - floor_y - 0.2
    for sx in (-1.0, 1.0):
        # Right tower (+X) faces bay inward along -X (natural). Left tower (-X) mirrors X.
        place('bay_control_tower', (sx * (side + 0.45), (top + floor_y - 0.2) * 0.5, back - 0.1),
              (sx, tower_h / 4.0, 1.0))
        place('bay_beacon_red', (sx * (side + 0.62), top - 0.05, back + 0.18), (0.88, 0.88, 0.88))

    # Service module & 3 roof plates
    place('bay_service_module', (-0.9, mid_y, back - 0.4))
    for i in range(3):
        place('bay_roof_plate', (-side * 0.6 + i * side * 0.6, top + 0.05, back + 0.7))

    # Crane trolley, hoist cable, hook block
    cx = 1.3
    hoist_top = top - 0.30
    hoist_bot = top * 0.40
    place('bay_crane_trolley', (cx, top - 0.20, -1.0))
    place('bay_hoist_cable', (cx, (hoist_top + hoist_bot) * 0.5, -1.0), (1.0, hoist_top - hoist_bot, 1.0))
    place('bay_crane_hook', (cx, hoist_bot - 0.08, -1.0))

    # 3 amber running lights along top back rail (seated flush on top joint, full dome and cage cap inside frame)
    for i in range(3):
        place('bay_beacon_amber', (-side + side * i, top + 0.125, back), (0.72, 0.48, 0.72))
    # 4 aimed work floodlights: rear pair bolted to inner rear posts below overhead truss sightline
    flood_heads = (
        (-side + 0.16, top - 0.88, back + 0.14),
        (side - 0.16, top - 0.88, back + 0.14),
        (-side, top - 0.15, 1.2),
        (side, top - 0.15, 1.2),
    )
    for spot_g in flood_heads:
        from_b = Vector((spot_g[0], -spot_g[2], spot_g[1]))
        to_b = Vector((0.0, 0.0, 0.0))
        d = (to_b - from_b).normalized()
        up = Vector((0, 0, 1))
        right = d.cross(up).normalized()
        real_up = right.cross(d).normalized()
        rm = Matrix(((right.x, d.x, real_up.x, 0), (right.y, d.y, real_up.y, 0), (right.z, d.z, real_up.z, 0), (0, 0, 0, 1)))
        dup = objs['bay_floodlight'].copy()
        dup.parent = None
        dup.hide_render = False
        dup.hide_viewport = False
        dup.matrix_world = Matrix.Translation(from_b) @ rm
        sc.collection.objects.link(dup)

    # Battle key + fill lighting approximating Look.apply V2
    key_data = bpy.data.lights.new('Key', 'SUN')
    key_data.energy = 4.2
    key_data.color = (1.0, 0.96, 0.90)
    key_obj = bpy.data.objects.new('Key', key_data)
    sc.collection.objects.link(key_obj)
    key_obj.rotation_euler = Vector((-0.70, 0.70, -0.13)).to_track_quat('-Z', 'Y').to_euler()

    fill_data = bpy.data.lights.new('Fill', 'SUN')
    fill_data.energy = 0.65
    fill_data.color = (0.55, 0.68, 0.90)
    fill_obj = bpy.data.objects.new('Fill', fill_data)
    sc.collection.objects.link(fill_obj)
    fill_obj.rotation_euler = Vector((0.60, -0.75, -0.20)).to_track_quat('-Z', 'Y').to_euler()

    # Render full bay shot (1044x771) + 3 close crops (cradle, control tower, crane+gantry)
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
        ('crop_cradle.png', (720, 540), Vector((2.2, -3.6, 0.55)), Vector((0.0, 0.0, -1.10))),
        ('crop_tower_and_service.png', (720, 540), Vector((-1.4, -1.0, 1.35)), Vector((-3.5, 3.55, 0.75))),
        ('crop_crane_and_gantry.png', (720, 540), Vector((2.6, -2.5, 1.55)), Vector((1.25, 1.15, 1.65))),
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
    export_glb(root, objs, out_path)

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
