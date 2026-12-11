"""Selftest for Chorus sculptural 3D organic trim pilot v3 on B21_11 (Issue 2916 R2, R550/R542).

Verifies:
1. All 10 V3 sculptural organic trim objects build cleanly on chorus_C11 (B21_11) with grp='hull', role='hull',
   and zero legacy pasted-on spiracle/gill/vent objects remain.
2. Watertight closed-mesh AND strictly positive signed volume on EVERY connected island of EVERY trim object:
   non_manifold == 0, boundary_edges == 0, zero_faces == 0, signed_vol > 0.
3. Zero floating trim: EVERY connected mesh island of EVERY trim object embeds into the sculpted hull via BVHTree.
4. Zero BVH clashes/overlaps against #2958 moving flank_sac_region AND all exterior fittings (weapons M1/M2/T1,
   engines E1..E6, RCS Q1/Q2, breach collars), plus clear #3140 RCS pores and bow bioplasma throat firing lanes.
5. Zero transverse break-seam crosses across 100% of ALL connected islands of ALL trim objects (B-1 and B-2).
6. Strict zero-metal law (R550): metallic == 0.0 across 100% of Chorus materials and stack zones.
7. R542 palette law: smoked dark-ochre cartilage (never bleached white) and subtle murky olive-amber flush
   bio-luminous seam grooves (G/R <= 0.90, B/R <= 0.20, no neon lime).
8. Clean contract.to_recipe() + plumbing.audit() pass (zero problems, zero machines crossing break lines).
9. Optional --baseline-hp <json> comparison proving exact origin/main hardpoint, break-line, and bounds parity.

Usage:
  blender -b --threads 4 --python-exit-code 1 -P tools/blender/kits/chorus/identity_selftest.py [-- --baseline-hp FILE]
"""
import json
import math
import os
import sys
from pathlib import Path

import bmesh
import bpy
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


def _island_signed_volume(verts, isl_faces):
    vol = 0.0
    for f in isl_faces:
        if len(f) < 3:
            continue
        v0 = verts[f[0]]
        for k in range(1, len(f) - 1):
            vol += v0.dot(verts[f[k]].cross(verts[f[k + 1]])) / 6.0
    return vol


def _bvh_from_obj(obj):
    mw = obj.matrix_world
    verts = [mw @ v.co for v in obj.data.vertices]
    faces = [tuple(p.vertices) for p in obj.data.polygons]
    return BVHTree.FromPolygons(verts, faces) if faces else None


def check_stack_zero_metal_and_r542():
    for z in ('cartilage', 'sinew', 'bio_seam'):
        check(z in S.ZONES, f'chorus.stack: organic trim zone {z!r} registered in ZONES')
        locked = S.for_ship('B21_11')
        check(z in locked.ZONES, f'chorus.stack: organic trim zone {z!r} present in B21_11 LOCKED_ZONES')

    check('spiracle_bio' not in S.ZONES, 'chorus.stack: legacy spiracle_bio zone removed cleanly')

    # Verify R542 palette bounds for new trim constants
    sr, sg, sb = S.BIO_SEAM_COLOR
    check(sg / max(1e-6, sr) <= 0.90 and sb / max(1e-6, sr) <= 0.20 and S.BIO_SEAM_STRENGTH <= 0.65,
          f'chorus.stack R542: bio_seam color murky olive-amber ({S.BIO_SEAM_COLOR}, str={S.BIO_SEAM_STRENGTH})')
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


def check_b21_11_trim(baseline_hp_path=None):
    SH.SHIP = SHIP_JSON
    SH.load_ship()
    hull_objs, _, parts, _, _, _ = SH.build_geometry()
    sc = bpy.context.scene

    expected_trim = (
        'chorus_trim_dorsal_crests',
        'chorus_trim_carapace_ribs',
        'chorus_trim_dorsal_keels',
        'chorus_trim_flank_pleats',
        'chorus_trim_pleat_ribs',
        'chorus_trim_pleat_sutures',
        'chorus_trim_bio_seams',
        'chorus_trim_collar_tendons',
        'chorus_trim_collar_sinews',
        'chorus_trim_nerve_veins',
    )
    forbidden_legacy = (
        'chorus_trim_spiracle_cowls',
        'chorus_trim_spiracle_gills',
        'chorus_trim_spiracle_basins',
        'chorus_trim_spiracle_bio',
        'chorus_trim_gill_brow',
        'chorus_trim_sensory_follicles',
        'chorus_trim_sensory_cores',
    )
    still_present = [nm for nm in forbidden_legacy if bpy.data.objects.get(nm) is not None]
    check(not still_present, f'B21_11 v3: zero pasted-on gill/vent/follicle objects remain (found={still_present})')

    trim_objs = [bpy.data.objects.get(nm) for nm in expected_trim]
    missing = [nm for nm, ob in zip(expected_trim, trim_objs) if ob is None]
    check(not missing, f'B21_11 v3: all {len(expected_trim)} grown organic trim objects built (missing={missing})')
    trim_objs = [o for o in trim_objs if o is not None]
    trim_name_set = {o.name for o in trim_objs}

    body = bpy.data.objects['chorus_C11_hull']
    hull_bvh = _bvh_from_obj(body)

    # Moving flank_sac_region BVH on chorus_C11_hull (length-1 space)
    mw_b = body.matrix_world
    me_b = body.data
    b_verts = [mw_b @ v.co for v in me_b.vertices]
    b_polys = [tuple(p.vertices) for p in me_b.polygons]
    sac_attr = me_b.attributes.get('flank_sac_region')
    sac_ids = [int(sac_attr.data[i].value) for i in range(len(me_b.vertices))] if sac_attr else [0] * len(me_b.vertices)
    sac_polys = [f for f in b_polys if any(sac_ids[i] > 0 for i in f)]
    sac_bvh = BVHTree.FromPolygons(b_verts, sac_polys)

    # All non-hull exterior fittings/weapons/engines/RCS/collars BVH (must have ZERO overlap with trim!)
    fit_objs = [
        o for o in sc.objects
        if o.type == 'MESH' and o is not body and o.name not in trim_name_set and o.get('role') != 'interior'
    ]
    fit_bvhs = [(o.name, _bvh_from_obj(o)) for o in fit_objs if len(o.data.polygons)]

    # Break-seam bands in length-1 recipe coordinates
    t_lines = list(sc.get('r209_t_lines', ()))
    t_paths = json.loads(sc.get('r209_t_paths', 'null')) or [None] * len(t_lines)
    seam_xs = []
    for tx, tp in zip(t_lines, t_paths):
        xs = [float(tx)] + ([float(p[0]) for p in tp] if tp else [])
        seam_xs.append((min(xs), max(xs)))

    total_non_man = 0
    total_bd = 0
    total_zero = 0
    total_islands = 0
    neg_vol_islands = []
    floating_islands = []
    sac_overlaps = []
    fit_overlaps = []
    seam_hits = []
    trim_tris = 0

    for ob in trim_objs:
        check(ob.get('role') == 'hull' and ob.get('grp') == 'hull',
              f'trim {ob.name}: role=hull, grp=hull')
        bm = bmesh.new()
        bm.from_mesh(ob.data)
        nm_edges = sum(1 for e in bm.edges if not e.is_manifold)
        bd_edges = sum(1 for e in bm.edges if e.is_boundary)
        z_faces = sum(1 for f in bm.faces if f.calc_area() <= 1e-11)
        bm.free()
        total_non_man += nm_edges
        total_bd += bd_edges
        total_zero += z_faces
        check(nm_edges == 0 and bd_edges == 0 and z_faces == 0,
              f'trim {ob.name}: watertight closed mesh (non_manifold={nm_edges}, boundary={bd_edges}, zero_faces={z_faces})')

        mw = ob.matrix_world
        verts = [mw @ v.co for v in ob.data.vertices]
        faces = [tuple(p.vertices) for p in ob.data.polygons]
        ob.data.calc_loop_triangles()
        trim_tris += len(ob.data.loop_triangles)

        for idx_isl, isl_faces in enumerate(_mesh_islands(verts, faces)):
            total_islands += 1
            vol = _island_signed_volume(verts, isl_faces)
            if vol <= 1e-12:
                neg_vol_islands.append((ob.name, idx_isl, round(vol, 10)))

            used = sorted({v for f in isl_faces for v in f})
            remap = {v: i for i, v in enumerate(used)}
            iv = [verts[v] for v in used]
            if_ = [tuple(remap[v] for v in f) for f in isl_faces]
            ibvh = BVHTree.FromPolygons(iv, if_)

            if not ibvh.overlap(hull_bvh):
                sib_hit = any(
                    o2 is not ob and _bvh_from_obj(o2).overlap(ibvh)
                    for o2 in trim_objs
                )
                if not sib_hit:
                    floating_islands.append((ob.name, idx_isl))

            if ibvh.overlap(sac_bvh):
                sac_overlaps.append((ob.name, idx_isl))

            for fnm, fbvh in fit_bvhs:
                if fbvh is not None and ibvh.overlap(fbvh):
                    fit_overlaps.append((ob.name, idx_isl, fnm))

            x_lo = min(verts[v].x for v in used)
            x_hi = max(verts[v].x for v in used)
            for s_lo, s_hi in seam_xs:
                if x_hi > s_lo and x_lo < s_hi:
                    seam_hits.append((ob.name, idx_isl, round(x_lo, 4), round(x_hi, 4), round(s_lo, 4), round(s_hi, 4)))

    check(total_non_man == 0 and total_bd == 0 and total_zero == 0,
          f'B21_11 v3 all trim meshes watertight (non_manifold={total_non_man}, boundary={total_bd}, zero_faces={total_zero}, trim_tris={trim_tris})')
    check(not neg_vol_islands,
          f'B21_11 v3 positive signed volume on every closed island ({total_islands} islands checked, bad={neg_vol_islands[:8]})')
    check(not floating_islands,
          f'B21_11 v3 zero floating trim islands ({total_islands} islands checked, floating={floating_islands[:8]})')
    check(not sac_overlaps,
          f'B21_11 v3 zero trim overlap with #2958 moving flank_sac_region (overlaps={sac_overlaps[:8]})')
    check(not fit_overlaps,
          f'B21_11 v3 zero trim BVH overlap with weapons/engines/RCS/fittings ({len(fit_bvhs)} meshes checked, overlaps={fit_overlaps[:8]})')
    check(not seam_hits,
          f'B21_11 v3 zero break-seam crosses across 100% of {total_islands} trim islands (hits={seam_hits[:8]})')

    # Verify bilateral symmetry of the 7 pairs of grown dermal flank pleats (14 total islands)
    pleat_ob = bpy.data.objects['chorus_trim_flank_pleats']
    mw_p = pleat_ob.matrix_world
    p_verts = [mw_p @ v.co for v in pleat_ob.data.vertices]
    p_faces = [tuple(p.vertices) for p in pleat_ob.data.polygons]
    L_world = float(sc.get('r209_length_world', 14.5))
    pleat_centers = []
    for isl_faces in _mesh_islands(p_verts, p_faces):
        used = sorted({v for f in isl_faces for v in f})
        pts_i = [p_verts[v] for v in used]
        pleat_centers.append((sum(pts_i, Vector()) / len(pts_i)) * L_world)
    port_pleats = sorted([p for p in pleat_centers if p.y > 0.0], key=lambda p: -p.x)
    stbd_pleats = sorted([p for p in pleat_centers if p.y < 0.0], key=lambda p: -p.x)
    check(len(port_pleats) == 7 and len(stbd_pleats) == 7,
          f'B21_11 v3 dermal flank pleats: 7 matched Port/Starboard pairs (port={len(port_pleats)}, stbd={len(stbd_pleats)})')
    if len(port_pleats) == 7 and len(stbd_pleats) == 7:
        max_dx = max(abs(p.x - s.x) for p, s in zip(port_pleats, stbd_pleats))
        max_dth = max(abs(math.atan2(p.z, abs(p.y)) - math.atan2(s.z, abs(s.y))) for p, s in zip(port_pleats, stbd_pleats))
        check(max_dx < 0.04 and max_dth < 0.05,
              f'B21_11 v3 dermal flank pleats bilateral alignment (max |dx|={max_dx:.4f}, |dth|={max_dth:.4f} rad)')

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
            for ang in (0.0, 1.57, 3.14, 4.71):
                orig = tip + (u * math.cos(ang) + w * math.sin(ang)) * (rad * r_k) + aim * 0.004
                for tnm, tbvh in trim_bvh_list:
                    hit, _, _, dist = tbvh.ray_cast(orig, aim, 0.6)
                    if hit is not None:
                        lane_hits.append((m['slot'], tnm, round(dist, 4)))
    check(not lane_hits, f'B21_11 v3 bow throat firing lanes 100% clear of trim (hits={lane_hits[:6]})')

    # Verify #3140 RCS siphons and stern pulse vents are preserved and clear
    pts_data = json.loads(sc['r209_points'])
    rcs_hps = [p for p in pts_data if p.get('kind') == 'rcs']
    eng_hps = hp.get('engines', [])
    check(len(rcs_hps) == 4, f'B21_11 v3 preserves all 4 #3140 RCS siphon hard points (got {len(rcs_hps)})')
    check(len(eng_hps) == 6, f'B21_11 v3 preserves all 6 #3140 stern pulse vent hard points (got {len(eng_hps)})')
    rcs_hits = []
    for r in rcs_hps:
        pos = Vector(r['pos'])
        r_clear = float(r.get('radius', 0.015)) * 1.4
        for tnm, tbvh in trim_bvh_list:
            _, _, _, d = tbvh.find_nearest(pos)
            if d is not None and d < r_clear:
                rcs_hits.append((r.get('name', '?'), tnm, round(d, 4)))
    check(not rcs_hits, f'B21_11 v3 #3140 RCS siphon pores clear of trim (hits={rcs_hits[:6]})')

    # Verify trim stays strictly inside hull bow length datum so Stage 7 scale never drifts
    body_max_x = max((body.matrix_world @ v.co).x for v in body.data.vertices)
    trim_max_x = max((o.matrix_world @ v.co).x for o in trim_objs for v in o.data.vertices)
    check(trim_max_x <= body_max_x + 1e-6,
          f'B21_11 v3 trim preserves exact bow length datum (trim_max_x={trim_max_x:.5f} <= body_max_x={body_max_x:.5f})')

    # Verify 100% metallic == 0.0 across ALL scene materials
    bad_mats = []
    for m in bpy.data.materials:
        if not m or not m.use_nodes or not m.node_tree:
            continue
        bsdf = m.node_tree.nodes.get('Principled BSDF')
        if bsdf and 'Metallic' in bsdf.inputs and bsdf.inputs['Metallic'].default_value != 0.0:
            bad_mats.append((m.name, bsdf.inputs['Metallic'].default_value))
    check(not bad_mats, f'B21_11 v3 scene: metallic == 0.0 across 100% of {len(bpy.data.materials)} materials (bad={bad_mats})')

    # Verify Stage 4 plumbing.audit passes cleanly
    guns = [(g[0], Vector(g[1]), Vector(g[2]) if len(g) > 2 and g[2] is not None else None)
            for g in json.loads(sc.get('r209_guns', '[]'))]
    t_paths_arg = json.loads(sc.get('r209_t_paths', 'null')) or None
    au = PB.audit(hull_objs, parts, guns, t_lines=tuple(t_lines), t_paths=t_paths_arg)
    check(not au['problems'] and not au['crossing_break_lines'],
          f'B21_11 v3 Stage 4 audit PASS (problems={au["problems"]}, crossing={au["crossing_break_lines"]})')

    # Optional exact origin/main hardpoint & bounds parity check
    if baseline_hp_path:
        base = json.loads(Path(baseline_hp_path).read_text(encoding='utf-8'))
        cur_hp = json.loads(sc['r209_hp'])
        cur_pts = json.loads(sc['r209_points'])
        cur_guns = json.loads(sc.get('r209_guns', '[]'))
        cur_t_lines = [round(float(x), 6) for x in sc.get('r209_t_lines', ())]
        cur_t_paths = json.loads(sc.get('r209_t_paths', 'null'))
        check(cur_hp == base['r209_hp'], 'B21_11 v3 exact origin/main r209_hp hardpoint parity')
        check(cur_pts == base['r209_points'], 'B21_11 v3 exact origin/main r209_points parity')
        check(cur_guns == base['r209_guns'], 'B21_11 v3 exact origin/main r209_guns parity')
        check(cur_t_lines == base['r209_t_lines'], 'B21_11 v3 exact origin/main r209_t_lines parity')
        check(cur_t_paths == base['r209_t_paths'], 'B21_11 v3 exact origin/main r209_t_paths parity')
        # Exterior bounds parity
        ext = [o for o in sc.objects if o.type == 'MESH' and o.get('role') != 'interior']
        lo = [min((o.matrix_world @ v.co)[i] for o in ext for v in o.data.vertices) for i in range(3)]
        hi = [max((o.matrix_world @ v.co)[i] for o in ext for v in o.data.vertices) for i in range(3)]
        max_bdiff = max(
            max(abs(a - b) for a, b in zip(lo, base['bounds_lo'])),
            max(abs(a - b) for a, b in zip(hi, base['bounds_hi'])),
        )
        check(max_bdiff < 1e-4, f'B21_11 v3 exact origin/main exterior bounds parity (max_diff={max_bdiff:.6f})')


def main():
    argv = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else []
    baseline_hp = None
    if '--baseline-hp' in argv:
        idx = argv.index('--baseline-hp')
        if idx + 1 < len(argv):
            baseline_hp = argv[idx + 1]
    check_stack_zero_metal_and_r542()
    check_b21_11_trim(baseline_hp_path=baseline_hp)
    print(f'{"PASS" if fails == 0 else "FAIL"} chorus identity selftest: {fails} failures', flush=True)
    sys.exit(0 if fails == 0 else 1)


if __name__ == '__main__':
    main()
