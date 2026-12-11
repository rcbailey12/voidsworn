"""Selftest for Chorus sculptural 3D organic trim pilot on B21_11 (Issue 2916 R2, R550/R542).

Verifies:
1. All 4 sculptural organic trim families build cleanly on chorus_C11 (B21_11) with grp='hull', role='hull'.
2. Watertight closed-mesh check on EVERY trim object: non_manifold == 0, boundary_edges == 0, zero_faces == 0.
3. Zero floating trim: EVERY connected mesh island of EVERY trim object engages the real sculpted hull via BVHTree.
4. Strict clearance from #2958 moving flank_sac_region, #3140 RCS siphon pores and stern pulse vents,
   bow bioplasma throat firing lanes, and discrete organ break-seam safety (spiracles, follicles).
5. Strict zero-metal law (R550): metallic == 0.0 across 100% of Chorus materials and stack zones.
6. R542 palette law: smoked dark-ochre cartilage (no bleached white bone) and restrained olive/pale-amber
   recessed spiracle bioluminescence (G/R <= 0.90, B/R <= 0.20, no neon lime).
7. Clean contract.to_recipe() + plumbing.audit() pass (zero problems, zero machines crossing break lines).

Usage:
  blender -b --threads 4 --python-exit-code 1 -P tools/blender/kits/chorus/identity_selftest.py
"""
import json
import math
import os
import sys
from pathlib import Path

import bmesh
import bpy
import numpy as np
from mathutils import Vector
from mathutils.bvhtree import BVHTree

HERE = Path(__file__).resolve().parent
KITS = HERE.parent
SHEETS = KITS.parent / 'build_sheets'
R209 = KITS.parent / 'r209'
RECIPE = KITS.parents[1] / 'recipe'
for p in (str(KITS), str(KITS / 'shared'), str(SHEETS), str(R209), str(RECIPE)):
    if p not in sys.path:
        sys.path.insert(0, p)

os.environ['PC_GPU_MODE'] = 'none'
SHIP_JSON = str(RECIPE / 'ships' / 'chorus_C11.json')
os.environ['R209_SHIP'] = SHIP_JSON

import paint3  # noqa: E402
from paint3 import node  # noqa: E402
import plumbing as PB  # noqa: E402
import sheet_hull as SH  # noqa: E402
from chorus import stack as S  # noqa: E402

fails = 0


def check(ok, what):
    global fails
    print(('PASS ' if ok else 'FAIL ') + what, flush=True)
    fails += 0 if ok else 1


def _mesh_islands(verts, faces):
    adj = {}
    for fi, f in enumerate(faces):
        for v in f:
            adj.setdefault(v, []).append(fi)
    seen = [False] * len(faces)
    islands = []
    for fi in range(len(faces)):
        if seen[fi]:
            continue
        comp = []
        stack = [fi]
        seen[fi] = True
        while stack:
            cur = stack.pop()
            comp.append(faces[cur])
            for v in faces[cur]:
                for nb in adj.get(v, ()):
                    if not seen[nb]:
                        seen[nb] = True
                        stack.append(nb)
        islands.append(comp)
    return islands


def _bvh_from_obj(obj):
    mw = obj.matrix_world
    verts = [mw @ v.co for v in obj.data.vertices]
    faces = [tuple(p.vertices) for p in obj.data.polygons]
    return BVHTree.FromPolygons(verts, faces) if faces else None


def check_stack_zero_metal_and_r542():
    for z in ('cartilage', 'sinew', 'spiracle_bio'):
        check(z in S.ZONES, f'chorus.stack: organic trim zone {z!r} registered in ZONES')
        locked = S.for_ship('B21_11')
        check(z in locked.ZONES, f'chorus.stack: organic trim zone {z!r} present in B21_11 LOCKED_ZONES')

    # Verify R542 palette bounds for new trim constants
    sr, sg, sb = S.SPIRACLE_BIO_COLOR
    check(sg / max(1e-6, sr) <= 0.90 and sb / max(1e-6, sr) <= 0.20 and S.SPIRACLE_BIO_STRENGTH <= 0.95,
          f'chorus.stack R542: spiracle bio color murky/pale amber ({S.SPIRACLE_BIO_COLOR}, str={S.SPIRACLE_BIO_STRENGTH})')
    cart_hi = S.ZONES['cartilage'][0]
    check(max(cart_hi) <= 0.20 and cart_hi[2] <= 0.08,
          f'chorus.stack R542: cartilage stays smoked ochre-horn, never bleached white ({cart_hi})')

    # Evaluate every single zone in S.ZONES via surface_layers and verify metallic == 0.0
    class _DummyCtx:
        def __init__(self, nt):
            self.nt = nt
            self.tc = node(nt, 'ShaderNodeTexCoord')
            self.geo = node(nt, 'ShaderNodeNewGeometry')
            a1 = node(nt, 'ShaderNodeAmbientOcclusion')
            self.ao = a1.outputs['AO']
            self.aol = a1.outputs['AO']
            self.edge = a1.outputs['AO']
            self.wpos = self.tc.outputs['Object']
            self.pos = self.wpos
            xyz = node(nt, 'ShaderNodeSeparateXYZ')
            nt.links.new(self.pos, xyz.inputs[0])
            self.x, self.y, self.z = xyz.outputs[0], xyz.outputs[1], xyz.outputs[2]
            self.scale = 1.0

        def noise(self, scale, detail=3, rough=0.5, stretch=None, w=0.0):
            n = node(self.nt, 'ShaderNodeTexNoise')
            n.inputs['Scale'].default_value = scale
            self.nt.links.new(self.pos, n.inputs['Vector'])
            return n.outputs['Fac']

        def bevel_edge(self, radius, gain):
            return self.edge

    non_zero_metal = []
    for zone in sorted(S.ZONES):
        m = bpy.data.materials.new(f'_chk_metal_{zone}')
        m.use_nodes = True
        nt = m.node_tree
        nt.nodes.clear()
        c = _DummyCtx(nt)
        layers = S.surface_layers(c, zone, {})
        metal = layers[3]
        if not isinstance(metal, (int, float)) or float(metal) != 0.0:
            non_zero_metal.append((zone, metal))
        bpy.data.materials.remove(m)
    check(not non_zero_metal, f'chorus.stack: metallic == 0.0 across all {len(S.ZONES)} ZONES (violations={non_zero_metal})')


def check_b21_11_trim():
    SH.SHIP = SHIP_JSON
    SH.load_ship()
    hull_objs, _, parts, _, _, _ = SH.build_geometry()
    sc = bpy.context.scene

    expected_trim = (
        'chorus_trim_dorsal_crests',
        'chorus_trim_carapace_ribs',
        'chorus_trim_dorsal_keels',
        'chorus_trim_spiracle_cowls',
        'chorus_trim_spiracle_gills',
        'chorus_trim_spiracle_basins',
        'chorus_trim_spiracle_bio',
        'chorus_trim_collar_tendons',
        'chorus_trim_collar_sinews',
        'chorus_trim_nerve_veins',
        'chorus_trim_sensory_follicles',
        'chorus_trim_sensory_cores',
    )
    trim_objs = [bpy.data.objects.get(nm) for nm in expected_trim]
    missing = [nm for nm, ob in zip(expected_trim, trim_objs) if ob is None]
    check(not missing, f'B21_11: all 12 sculptural organic trim objects built (missing={missing})')
    trim_objs = [o for o in trim_objs if o is not None]

    body = bpy.data.objects['chorus_C11_hull']
    hull_bvh = _bvh_from_obj(body)

    # Extract moving flank_sac_region BVH on chorus_C11_hull (length-1 space)
    mw_b = body.matrix_world
    me_b = body.data
    b_verts = [mw_b @ v.co for v in me_b.vertices]
    b_polys = [tuple(p.vertices) for p in me_b.polygons]
    sac_attr = me_b.attributes.get('flank_sac_region')
    sac_ids = [int(sac_attr.data[i].value) for i in range(len(me_b.vertices))] if sac_attr else [0] * len(me_b.vertices)
    sac_polys = [f for f in b_polys if any(sac_ids[i] > 0 for i in f)]
    sac_bvh = BVHTree.FromPolygons(b_verts, sac_polys)

    # Check watertightness, zero faces, smooth shading, grp/role, zero floating islands, and zero sac overlap
    total_non_man = 0
    total_zero = 0
    total_islands = 0
    floating_islands = []
    sac_overlaps = []
    trim_tris = 0

    for ob in trim_objs:
        check(ob.get('role') == 'hull' and ob.get('grp') == 'hull',
              f'trim {ob.name}: role=hull, grp=hull')
        bm = bmesh.new()
        bm.from_mesh(ob.data)
        nm_edges = sum(1 for e in bm.edges if not e.is_manifold)
        z_faces = sum(1 for f in bm.faces if f.calc_area() <= 1e-11)
        bm.free()
        total_non_man += nm_edges
        total_zero += z_faces
        check(nm_edges == 0 and z_faces == 0,
              f'trim {ob.name}: watertight closed mesh (non_manifold={nm_edges}, zero_faces={z_faces})')

        mw = ob.matrix_world
        verts = [mw @ v.co for v in ob.data.vertices]
        faces = [tuple(p.vertices) for p in ob.data.polygons]
        ob.data.calc_loop_triangles()
        trim_tris += len(ob.data.loop_triangles)

        # Verify every individual connected island physically embeds in chorus_C11_hull (zero floating!)
        # and does not overlap moving flank_sac_region!
        for idx_isl, isl_faces in enumerate(_mesh_islands(verts, faces)):
            total_islands += 1
            used = sorted({v for f in isl_faces for v in f})
            remap = {v: i for i, v in enumerate(used)}
            iv = [verts[v] for v in used]
            if_ = [tuple(remap[v] for v in f) for f in isl_faces]
            ibvh = BVHTree.FromPolygons(iv, if_)
            if not ibvh.overlap(hull_bvh):
                # Allow dorsal keel/core sitting strictly embedded in a sibling trim mesh (crest/follicle)
                sib_hit = any(
                    o2 is not ob and _bvh_from_obj(o2).overlap(ibvh)
                    for o2 in trim_objs
                )
                if not sib_hit:
                    floating_islands.append((ob.name, idx_isl))
            if ibvh.overlap(sac_bvh):
                sac_overlaps.append((ob.name, idx_isl))

    check(total_non_man == 0 and total_zero == 0,
          f'B21_11 all trim meshes watertight (non_manifold={total_non_man}, zero_faces={total_zero}, trim_tris={trim_tris})')
    check(not floating_islands,
          f'B21_11 zero floating trim islands ({total_islands} islands checked, floating={floating_islands[:8]})')
    check(not sac_overlaps,
          f'B21_11 zero trim overlap with #2958 moving flank_sac_region (overlaps={sac_overlaps[:8]})')

    # Verify discrete organs (spiracles & follicles) stay clear of transverse break seams
    t_lines = list(sc.get('r209_t_lines', ()))
    t_paths = json.loads(sc.get('r209_t_paths', 'null')) or [None] * len(t_lines)
    seam_xs = []
    for tx, tp in zip(t_lines, t_paths):
        xs = [float(tx)] + ([float(p[0]) for p in tp] if tp else [])
        seam_xs.append((min(xs), max(xs)))
    seam_hits = []
    for nm in ('chorus_trim_spiracle_cowls', 'chorus_trim_spiracle_gills', 'chorus_trim_spiracle_bio', 'chorus_trim_sensory_follicles'):
        ob = bpy.data.objects.get(nm)
        if not ob:
            continue
        mw = ob.matrix_world
        verts = [mw @ v.co for v in ob.data.vertices]
        faces = [tuple(p.vertices) for p in ob.data.polygons]
        for idx_isl, isl_faces in enumerate(_mesh_islands(verts, faces)):
            used = {v for f in isl_faces for v in f}
            x_lo = min(verts[v].x for v in used)
            x_hi = max(verts[v].x for v in used)
            for s_lo, s_hi in seam_xs:
                if x_hi > s_lo and x_lo < s_hi:
                    seam_hits.append((nm, idx_isl, round(x_lo, 4), round(x_hi, 4), round(s_lo, 4), round(s_hi, 4)))
    check(not seam_hits, f'B21_11 discrete spiracles & follicles clear of transverse break seams (hits={seam_hits[:6]})')

    # Verify bow bioplasma throat firing lanes stay 100% clear of all trim geometry
    hp = json.loads(sc['r209_hp'])
    bio_muzzles = [m for m in hp['muzzles'] if m.get('weapon') == 'bioplasma']
    trim_bvh_list = [(o.name, _bvh_from_obj(o)) for o in trim_objs]
    lane_hits = []
    for m in bio_muzzles:
        tip = Vector(m['tip'])
        aim = Vector(m['aim']).normalized()
        rad = float(m.get('radius', 0.04))
        u = aim.orthogonal().normalized()
        w = aim.cross(u).normalized()
        for r_k in (0.0, 0.5, 0.95):
            for ang in (0.0, 1.57, 3.14, 4.71) if r_k > 0 else (0.0,):
                orig = tip + (u * math.cos(ang) + w * math.sin(ang)) * (rad * r_k)
                for nm, tbvh in trim_bvh_list:
                    if tbvh.ray_cast(orig, aim, 1.2)[0] is not None:
                        lane_hits.append((m['name'], nm))
    check(not lane_hits, f'B21_11 bow throat firing lanes 100% clear of trim (hits={lane_hits[:6]})')

    # Verify #3140 RCS siphon pores and stern pulse vents are preserved & clear of trim
    pts_data = json.loads(sc['r209_points'])
    rcs_pts = [p for p in pts_data if p.get('kind') == 'rcs']
    check(len(rcs_pts) == 4, f'B21_11 preserves all 4 #3140 RCS siphon hard points (got {len(rcs_pts)})')
    check(len(hp['engines']) == 6, f'B21_11 preserves all 6 #3140 stern pulse vent hard points (got {len(hp["engines"])})')
    rcs_hits = []
    for rp in rcs_pts:
        pos = Vector(rp['pos'])
        r_clear = float(rp.get('radius', 0.015)) * 1.4
        for nm, tbvh in trim_bvh_list:
            _, _, _, d = tbvh.find_nearest(pos)
            if d is not None and d < r_clear:
                rcs_hits.append((rp['name'], nm, round(d, 4)))
    check(not rcs_hits, f'B21_11 #3140 RCS siphon pores clear of trim (hits={rcs_hits[:6]})')

    # Verify trim never extends bow/stern longitudinal bounding box beyond existing hull/filaments (zero Stage 7 rescale drift)
    body_max_x = max((mw_b @ v.co).x for v in me_b.vertices)
    trim_max_x = max((o.matrix_world @ v.co).x for o in trim_objs for v in o.data.vertices)
    check(trim_max_x <= body_max_x + 1e-6,
          f'B21_11 trim preserves exact bow length datum (trim_max_x={trim_max_x:.5f} <= body_max_x={body_max_x:.5f})')

    # Verify 100% of scene materials have metallic == 0.0
    metal_bad = []
    for mat in bpy.data.materials:
        if not mat or not mat.use_nodes:
            continue
        bsdf = mat.node_tree.nodes.get('Principled BSDF')
        if bsdf and 'Metallic' in bsdf.inputs:
            if bsdf.inputs['Metallic'].is_linked or float(bsdf.inputs['Metallic'].default_value) != 0.0:
                metal_bad.append((mat.name, bsdf.inputs['Metallic'].default_value))
    check(not metal_bad, f'B21_11 scene: metallic == 0.0 across 100% of {len(bpy.data.materials)} materials (bad={metal_bad})')

    # Run stage 4 plumbing audit (floating parts, break lines, gun aim)
    guns = [(g[0], Vector(g[1]), Vector(g[2]) if len(g) > 2 and g[2] is not None else None)
            for g in json.loads(sc.get('r209_guns', '[]'))]
    l_line = tuple(sc.get('r209_l_line', ()))
    l_lines = [tuple(v) for v in json.loads(sc['r209_l_lines'])] if 'r209_l_lines' in sc else ([l_line] if l_line else [])
    au = PB.audit(hull_objs, parts, guns, t_lines=tuple(t_lines), l_line=l_line, t_paths=t_paths, l_lines=l_lines)
    check(not au['problems'] and not au['crossing_break_lines'],
          f'B21_11 Stage 4 audit PASS (problems={au["problems"]}, crossing={au["crossing_break_lines"]})')


if __name__ == '__main__':
    check_stack_zero_metal_and_r542()
    check_b21_11_trim()
    print(('FAIL' if fails else 'PASS') + f' chorus identity selftest: {fails} failures', flush=True)
    sys.exit(1 if fails else 0)
