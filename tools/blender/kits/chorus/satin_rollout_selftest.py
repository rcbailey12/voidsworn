"""Selftest for the Chorus C1+A3b satin rollout across the fleet (issue 3451).

Verifies:
1. chorus.stack moves membrane veils out of GLOW into baked ZONES for rollout ships
   while pinning B21_11 (C11) and B22_11 (C14) via for_ship() so they cannot drift.
2. chorus.armour_variants.fleet_scutes preserves transverse scute ridges and scute_damp
   over the sunlit dorsal crown while leaving grown_scutes unchanged for B21_11/B22_11.
3. Stage 4 builds of chorus_C10, chorus_C12, chorus_C13 and chorus_CS1BA2 assign 100%
   carapace across the hull loft (bow to stern), carry dorsal scute_damp, route
   membrane objects into the baked parts atlas instead of glow, and apply each sheet's
   per-part material and join fixes.

Usage:
  blender -b --python-exit-code 1 -P tools/blender/kits/chorus/satin_rollout_selftest.py
"""

import json
import math
import os
import sys
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
KITS = HERE.parent
R209 = KITS.parent / 'r209'
RECIPE = KITS.parents[1] / 'recipe'
for p in (str(KITS), str(KITS / 'shared'), str(R209), str(RECIPE)):
    if p not in sys.path:
        sys.path.insert(0, p)

import bmesh  # noqa: E402
import bpy  # noqa: E402
from mathutils import Vector  # noqa: E402
from mathutils.bvhtree import BVHTree  # noqa: E402
import paint_stack as PS  # noqa: E402
import sheet_hull as SH  # noqa: E402
import surface_rule  # noqa: E402
from chorus import armour_variants as AV  # noqa: E402
from chorus import parts as HP  # noqa: E402
from chorus import plates as PL  # noqa: E402
from chorus import stack as S  # noqa: E402

fails = 0


def check(ok, what):
    global fails
    print(('PASS ' if ok else 'FAIL ') + what, flush=True)
    fails += 0 if ok else 1


def check_stack_contract():
    check('membrane' in S.ZONES and 'membrane' not in S.GLOW and 'membrane' not in S.GLOW_HULL,
          'chorus.stack: membrane is in baked ZONES and removed from GLOW/GLOW_HULL')
    expected_organs = {'flesh', 'flesh2', 'hide', 'tissue', 'vein', 'pore', 'maw', 'carapace_joint', 'amber'}
    check(expected_organs <= set(S.SATIN_ORGAN_ZONES),
          'chorus.stack: SATIN_ORGAN_ZONES covers all organic hull and part zones')

    # Issue 3551: Multi-material bio-contrast roughness, value, and R542 palette bounds.
    rough_gap = S.FLANK_ROUGH_BASE - S.PLATE_ROUGH_BASE
    check(rough_gap >= 0.25 and 0.45 <= S.PLATE_ROUGH_BASE <= 0.58 and S.FLANK_ROUGH_BASE >= 0.76,
          f'chorus.stack: dorsal plate ({S.PLATE_ROUGH_BASE:.2f}) vs dry flank ({S.FLANK_ROUGH_BASE:.2f}) roughness separation ({rough_gap:.2f} >= 0.25)')
    check(0.28 <= S.SEAM_ROUGH_WET < S.PLATE_ROUGH_BASE,
          f'chorus.stack: recessed vascular seam roughness ({S.SEAM_ROUGH_WET:.2f}) slicker than plates and >= 0.28 anti-flare floor')
    plate_lum = 0.2126 * S.PLATE_MID[0] + 0.7152 * S.PLATE_MID[1] + 0.0722 * S.PLATE_MID[2]
    flank_lum = 0.2126 * S.FLANK_MID[0] + 0.7152 * S.FLANK_MID[1] + 0.0722 * S.FLANK_MID[2]
    check(flank_lum > plate_lum * 1.5,
          f'chorus.stack: calcified dorsal plates darker than fibrous flank hide (plate_lum={plate_lum:.4f}, flank_lum={flank_lum:.4f})')
    check(max(S.PLATE_RIDGE) <= 0.16 and S.PLATE_RIDGE[2] <= 0.07,
          f'chorus.stack R542: worn plate crests stay dark weathered ochre, never bleached white bone ({S.PLATE_RIDGE})')
    check(S.SEAM_CRIMSON[0] > 2.5 * S.SEAM_CRIMSON[1] and S.SEAM_CRIMSON[0] <= 0.06,
          f'chorus.stack R542: recessed seams are deep dark crimson-umber ({S.SEAM_CRIMSON})')
    bio_r, bio_g, bio_b = S.BIO_NODE_COLOR
    check(bio_g / max(1e-6, bio_r) <= 0.92 and bio_b / max(1e-6, bio_r) <= 0.20 and S.BIO_NODE_STRENGTH <= 0.60,
          f'chorus.stack R542: bioluminescence is dim murky olive-amber, never bright neon green (rgb={S.BIO_NODE_COLOR}, strength={S.BIO_NODE_STRENGTH})')

    for code in ('B16_23', 'B19_11', 'B20_11', 'B23_11', None):
        check(S.for_ship(code) is None, f'chorus.stack.for_ship({code!r}): uses rollout stack')

    for code in ('B21_11', 'B22_11'):
        locked = S.for_ship(code)
        check(locked is not None, f'chorus.stack.for_ship({code!r}): returns pinned membrane stack')
        check('membrane' in locked.GLOW and 'membrane' not in locked.ZONES,
              f'chorus.stack.for_ship({code!r}): keeps membrane in locked GLOW')
        for z in locked.GLOW:
            m = locked.glow_material(z, hull=False)
            PS.mark_glow([m])
            check(surface_rule.material_class(m) == 'glow',
                  f'locked {code} glow zone {z}: reads as glow')
            if z in ('bile', 'bilewet', 'veilroot'):
                bsdf = m.node_tree.nodes.get('Principled BSDF')
                ec = tuple(bsdf.inputs['Emission Color'].default_value[:3])
                es = float(bsdf.inputs['Emission Strength'].default_value)
                check(ec[1] / max(1e-6, ec[0]) <= 0.92 and ec[2] / max(1e-6, ec[0]) <= 0.20 and es <= 0.60,
                      f'locked {code} glow {z} R542 murky olive-amber bounds (rgb={[round(v, 3) for v in ec]}, str={es:.2f})')


def check_scute_math():
    # Sunlit dorsal crown (th = pi/2, sin(th) = 1.0): fleet_scutes must carry ridges and damp.
    damps = []
    ridges = []
    for u in np.linspace(-5.0, 7.0, 240):
        _, ridge, damp, _ = AV.fleet_scutes(float(u), math.pi * 0.5, -5.45, 7.90, 2.35)
        damps.append(damp)
        ridges.append(ridge)
    check(max(damps) > 0.75 and float(np.percentile(damps, 90)) > 0.45,
          f'fleet_scutes dorsal crown damp active (p90={np.percentile(damps, 90):.3f}, max={max(damps):.3f})')
    check(max(ridges) > 0.80,
          f'fleet_scutes dorsal crown ridge active (max={max(ridges):.3f})')

    # Locked grown_scutes stays untouched on dorsal crown (flank == 0 at sin(th) == 1).
    g_depth, _, g_damp = AV.grown_scutes(1.0, math.pi * 0.5)
    check(g_depth == 0.0 and g_damp == 0.0,
          'grown_scutes remains unchanged for locked B21_11/B22_11')

    # Craft-scaled scutes (issue 3484): bold rhythm for 1.6-unit chorus_CS1BA2,
    # active dorsal crown ridges/damp, and proportional scaling with local_r (no floor clamp).
    check(len(AV.CRAFT_SCUTES) == 6,
          f'craft_scutes uses 6 craft-scaled scutes (got {len(AV.CRAFT_SCUTES)})')
    c_damps, c_ridges = [], []
    for u in np.linspace(-0.752, 0.800, 240):
        _, ridge, damp = AV.craft_scutes(float(u), math.pi * 0.5, -0.752, 0.800, 0.165)
        c_damps.append(damp)
        c_ridges.append(ridge)
    check(max(c_damps) > 0.75 and float(np.percentile(c_damps, 90)) > 0.45,
          f'craft_scutes dorsal crown damp active (p90={np.percentile(c_damps, 90):.3f}, max={max(c_damps):.3f})')
    check(max(c_ridges) > 0.80,
          f'craft_scutes dorsal crown ridge active (max={max(c_ridges):.3f})')
    d_bow, _, _ = AV.craft_scutes(0.0, 0.0, -0.752, 0.800, 0.04)
    d_mid, _, _ = AV.craft_scutes(0.0, 0.0, -0.752, 0.800, 0.16)
    check(abs(d_mid) > 1e-6 and abs(d_bow / d_mid - 0.25) < 1e-4,
          f'craft_scutes scales relief proportionally with local_r (ratio={d_bow / max(1e-9, d_mid):.3f})')

    # Issue 3551 r2: bio_surface_features separates dorsal/prow shields, interlocking flank chevrons,
    # lower fibrous hide, fluted dorsal keel ribs, sculpted pores, and obeys R259 on craft.
    _, pl_dorsal, _, _, _, _, r_dorsal = AV.bio_surface_features(0.5, math.pi * 0.5, 2.35, 0.5, 0.2, craft=False)
    _, pl_flank, _, _, _, _, _ = AV.bio_surface_features(0.5, -0.35, 2.35, 0.5, 0.2, craft=False)
    _, pl_prow, _, _, _, _, _ = AV.bio_surface_features(6.5, 0.0, 2.35, 0.5, 0.2, craft=False)
    check(pl_dorsal > 0.90 and pl_flank < 0.10 and pl_prow > 0.85,
          f'bio_surface_features plate separation (dorsal={pl_dorsal:.2f}, prow={pl_prow:.2f}, flank={pl_flank:.2f})')
    # Verify interlocking lateral flank chevrons between dorsal margin and lower flank.
    chev_th = math.asin(max(-0.99, min(0.99, AV.dorsal_plate_margin(0.5) - 0.28)))
    chev_ds = [AV.bio_surface_features(float(u), chev_th, 2.35, 0.2, 0.1, craft=False)[0] for u in np.linspace(-3.0, 4.0, 120)]
    check(max(chev_ds) - min(chev_ds) > 0.08,
          f'bio_surface_features interlocking flank chevron 3D step relief (span={max(chev_ds) - min(chev_ds):.4f})')
    # Verify asymmetric sawtooth shingle step: steeper drop on fore side (d>0) than aft ramp (d<0).
    rec_fore, _, _, _ = AV._shingle_fold(0.25, 0.0, 0.5, 0.14, 1.0)
    rec_aft, _, _, _ = AV._shingle_fold(-0.25, 0.0, 0.5, 0.14, 1.0)
    check(rec_aft > rec_fore * 1.4,
          f'_shingle_fold asymmetric sawtooth step (aft_ramp={rec_aft:.4f} > fore_cliff={rec_fore:.4f})')
    pore_d, _, pore_seam, pore_val, pore_bio, _, _ = AV.bio_surface_features(
        -0.25, math.asin(max(-0.99, min(0.99, AV.dorsal_plate_margin(-0.25) - 0.10))), 2.35, 0.0, 0.0, craft=False)
    check(pore_val > 0.85 and pore_d > 0.015 and pore_seam > 0.55 and pore_bio > 0.80,
          f'bio_surface_features sculpted breathing pore + bio node (pore={pore_val:.2f}, depth={pore_d:.4f}, bio={pore_bio:.2f})')
    _, _, _, craft_pore, craft_bio, _, _ = AV.bio_surface_features(
        -0.25, math.asin(max(-0.99, min(0.99, AV.dorsal_plate_margin(-0.25) - 0.10))), 0.16, 0.0, 0.0, craft=True)
    check(craft_pore == 0.0 and craft_bio == 0.0,
          'bio_surface_features keeps craft pores/bioluminescence strictly 0 (R259)')
    d_d, d_r, d_dm, _ = AV.dorsal_crown_scutes(1.35, math.pi * 0.5)
    check(d_d > 0.04 and d_dm > 0.50,
          f'dorsal_crown_scutes active on sunlit B21_11/B22_11 dorsal crown (depth={d_d:.4f}, damp={d_dm:.2f})')

    # Issue 3551 (Ryan Dec 10): carapace-plate-rhythm dorsal spine layout yields consistent centered
    # stations (zero sideways lean, smooth bow-to-peak-to-stern height graduation) for C10, C11 and C12.
    for tag, aft_x, bow_x, xf, xa, pk_h, md in (
        ('C10', -10.15, 11.75, 9.0, -7.6, 1.45, 'fleet'),
        ('C11', -5.25, 5.70, 4.9, -2.1, 1.24, 'dorsal'),
        ('C12', -1.80, 2.35, 1.60, -1.30, 0.46, 'fleet'),
    ):
        rows = list(PL.carapace_spine_layout(aft_x, bow_x, xf, xa, pk_h, mode=md))
        xs_s = [r[0] for r in rows]
        hs_s = [r[2] for r in rows]
        leans_s = [abs(r[5]) for r in rows]
        angs_s = [abs(r[1] - math.pi / 2) for r in rows]
        mono_x = all(a > b for a, b in zip(xs_s, xs_s[1:]))
        check(len(rows) >= 5 and mono_x and max(leans_s) == 0.0 and max(angs_s) < 1e-6
              and max(hs_s) <= pk_h + 1e-6 and min(hs_s) >= pk_h * 0.25,
              f'carapace_spine_layout {tag}: {len(rows)} centered plate-aligned spikes (h={min(hs_s):.2f}..{max(hs_s):.2f}, zero lean)')


def _ancestors(socket):
    seen, stack = set(), [socket.node]
    while stack:
        n = stack.pop()
        if n in seen:
            continue
        seen.add(n)
        for inp in n.inputs:
            for lk in inp.links:
                stack.append(lk.from_node)
    return seen


def check_run2_geometry_and_roughness():
    # 1. Gland crater geometry: zero duplicate coplanar faces, watertight closed shell, inward-facing throat.
    for wid, rk, ns, seed in (('W1', 0.5, 14, 41), ('W2', 0.62, 16, 42), ('W3', 0.68, 16, 43)):
        part = HP.spinal(0.95, r=0.25, style='gland', knoll=rk, spines=ns, seed=seed, gland_at=0.5)
        crater = next(c for c in part.comps if c['name'] == 'crater')
        vsets = [frozenset(f) for f in crater['faces']]
        dup_vsets = len(vsets) - len(set(vsets))
        bm = bmesh.new()
        vs = [bm.verts.new(v) for v in crater['verts']]
        for f in crater['faces']:
            bm.faces.new([vs[i] for i in f])
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        bm.normal_update()
        non_man = sum(1 for e in bm.edges if not e.is_manifold)
        bound = sum(1 for e in bm.edges if e.is_boundary)
        bm.faces.ensure_lookup_table()
        inner_faces = [f for f in bm.faces if all(v.index < 5 * 28 or v.index == len(crater['verts']) - 2 for v in f.verts)]
        min_nx = min(f.normal.x for f in inner_faces)
        tree = BVHTree.FromBMesh(bm)
        self_ov = sum(1 for a, b in tree.overlap(tree)
                      if a < b and not ({v.index for v in bm.faces[a].verts} & {v.index for v in bm.faces[b].verts}))
        bm.free()
        check(dup_vsets == 0 and non_man == 0 and bound == 0 and self_ov == 0 and min_nx > 0.2,
              f'parts.py gland {wid} crater: dup_vsets={dup_vsets} non_man={non_man} bound={bound} self_ov={self_ov} min_inner_nx={min_nx:.2f}')

    # 2. Clean veil geometry: nonzero thickness, watertight, zero flipped/self-overlap/own-rib crossings.
    for tag, r_exit, tl, veil, fan, splay, trails, sd in (
        ('C12', 0.075, 1.55, 2.7, 0.52, 30.0, 3, 0),
        ('C13', 0.16, 1.45, 3.0, 0.785, 26.0, 2, 3),
    ):
        part = HP.engine_bell(r_exit, 0.6, bell_len=1.0, body_r=r_exit * 1.35, trail='veil',
                              trails=trails, trail_len=tl, veil=veil, fan=fan, splay=splay,
                              out_dir=(0, 0.6, -0.8), seed=sd, clean_veil=True)
        min_th = 1e9
        tot_flip = tot_nm = tot_bd = tot_self = tot_rib_cross = 0
        for i in range(trails):
            sc = next(c for c in part.comps if c['name'] == f'membrane{i}')
            bm = bmesh.new()
            vs = [bm.verts.new(v) for v in sc['verts']]
            for f in sc['faces']:
                bm.faces.new([vs[k] for k in f])
            bm.normal_update()
            orig_n = [f.normal.copy() for f in bm.faces]
            bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
            bm.normal_update()
            tot_flip += sum(1 for a, b in zip(orig_n, [f.normal for f in bm.faces]) if a.dot(b) < 0)
            tot_nm += sum(1 for e in bm.edges if not e.is_manifold)
            tot_bd += sum(1 for e in bm.edges if e.is_boundary)
            nb = len(sc['verts']) // 2
            for k in range(nb):
                d = (sc['verts'][k] - sc['verts'][nb + k]).length
                if d < min_th:
                    min_th = d
            bm.faces.ensure_lookup_table()
            stree = BVHTree.FromBMesh(bm)
            tot_self += sum(1 for a, b in stree.overlap(stree)
                            if a < b and not ({v.index for v in bm.faces[a].verts} & {v.index for v in bm.faces[b].verts}))
            for q_ in range(3):
                rc = next(c for c in part.comps if c['name'] == f'membranev{i}_{q_}')
                rbm = bmesh.new()
                rvs = [rbm.verts.new(v) for v in rc['verts']]
                for f in rc['faces']:
                    rbm.faces.new([rvs[k] for k in f])
                rtree = BVHTree.FromBMesh(rbm)
                tot_rib_cross += len(stree.overlap(rtree))
                rbm.free()
            bm.free()
        check(min_th > 0.008 and tot_flip == 0 and tot_nm == 0 and tot_bd == 0 and tot_self == 0 and tot_rib_cross == 0,
              f'parts.py clean_veil {tag}: min_th={min_th:.4f} flip={tot_flip} nm={tot_nm} bd={tot_bd} self_ov={tot_self} rib_cross={tot_rib_cross}')

    # 3. Stack roughness & emission graph checks: carapace & membrane roughness never depend on c.ao;
    #    carapace exposes distinct plate/flank/seam roughness nodes and controlled EMISSIVE_ATLAS output.
    os.environ['R209_SHIP'] = str(RECIPE / 'ships' / 'chorus_C12.json')
    for zone in ('membrane', 'carapace', 'pit'):
        m = bpy.data.materials.new(f'_selftest_{zone}')
        m.use_nodes = True
        nt = m.node_tree
        nt.nodes.clear()
        masks = PS.new_image(f'_selftest_masks_{zone}', 4, colour=False)
        c = PS.Ctx(nt, masks, 1.0)
        ao_node = c.ao.node
        layers = S.surface_layers(c, zone, {})
        rough_sock = layers[2]
        uses_ao = ao_node in _ancestors(rough_sock)
        if zone in ('membrane', 'carapace'):
            check(not uses_ao, f'chorus.stack {zone}: roughness does not depend on c.ao')
        if zone == 'membrane':
            add_vals = [n.inputs[0].default_value for n in _ancestors(rough_sock)
                        if n.type == 'MATH' and n.operation == 'ADD' and not n.inputs[0].is_linked]
            check(any(v >= 0.90 for v in add_vals), f'chorus.stack membrane: matte roughness floor >= 0.90 ({add_vals})')
        elif zone == 'carapace':
            add_vals = [n.inputs[0].default_value for n in _ancestors(rough_sock)
                        if n.type == 'MATH' and n.operation == 'ADD' and not n.inputs[0].is_linked]
            sub_vals = [n.inputs[0].default_value for n in _ancestors(rough_sock)
                        if n.type == 'MATH' and n.operation == 'SUBTRACT' and not n.inputs[0].is_linked]
            check(any(abs(v - S.PLATE_ROUGH_BASE) < 1e-4 for v in add_vals)
                  and any(abs(v - S.FLANK_ROUGH_BASE) < 1e-4 for v in add_vals)
                  and any(abs(v - S.SEAM_ROUGH_WET) < 1e-4 for v in sub_vals),
                  f'chorus.stack carapace: plate ({S.PLATE_ROUGH_BASE}), dry flank ({S.FLANK_ROUGH_BASE}), seam ({S.SEAM_ROUGH_WET}) roughness nodes wired')
            check(len(layers) == 5 and layers[4] is not None,
                  'chorus.stack carapace: emits controlled murky olive-amber EMISSIVE_ATLAS layer')
            # Height blending uses clean unclamped math nodes (never clamped via roughness helper).
            height_sock = layers[1]
            h_clamped = [n.name for n in _ancestors(height_sock) if n.type == 'MATH' and n.use_clamp]
            check(not h_clamped,
                  f'chorus.stack carapace: height displacement math nodes stay unclamped ({h_clamped})')
        bpy.data.materials.remove(m)
        bpy.data.images.remove(masks)
    # Hide zones stay drier matte (>= 0.78), while vascular tissue/vein zones read slicker (<= 0.54, wet >= 0.30).
    for z in ('flesh', 'flesh2', 'hide'):
        dry, wet = S.SATIN_ORGAN_ZONES[z][2], S.SATIN_ORGAN_ZONES[z][3]
        check(dry >= 0.76 and wet >= 0.34, f'chorus.stack {z}: dry flank hide band ({dry:.2f}/{wet:.2f})')
    for z in ('tissue', 'vein', 'carapace_joint'):
        dry, wet = S.SATIN_ORGAN_ZONES[z][2], S.SATIN_ORGAN_ZONES[z][3]
        check(0.45 <= dry <= 0.56 and wet >= 0.30, f'chorus.stack {z}: crimson-umber vascular band ({dry:.2f}/{wet:.2f})')

    # 4. Craft-specific stack checks (issue 3484): chorus_CS1BA2 carapace uses multi-material roughness
    #    with no c.ao wetness, and spore-only amber zone stays matte (>= 0.75), non-emissive, no c.ao wet.
    os.environ['R209_SHIP'] = str(RECIPE / 'ships' / 'chorus_CS1BA2.json')
    for zone in ('carapace', 'amber'):
        m = bpy.data.materials.new(f'_selftest_craft_{zone}')
        m.use_nodes = True
        nt = m.node_tree
        nt.nodes.clear()
        masks = PS.new_image(f'_selftest_craft_masks_{zone}', 4, colour=False)
        c = PS.Ctx(nt, masks, 1.0)
        ao_node = c.ao.node
        layers = S.surface_layers(c, zone, {})
        rough_sock = layers[2]
        uses_ao = ao_node in _ancestors(rough_sock)
        check(not uses_ao, f'chorus.stack craft {zone}: roughness does not depend on c.ao')
        if zone == 'carapace':
            add_vals = [n.inputs[0].default_value for n in _ancestors(rough_sock)
                        if n.type == 'MATH' and n.operation == 'ADD' and not n.inputs[0].is_linked]
            sub_vals = [n.inputs[0].default_value for n in _ancestors(rough_sock)
                        if n.type == 'MATH' and n.operation == 'SUBTRACT' and not n.inputs[0].is_linked]
            check(any(abs(v - S.PLATE_ROUGH_BASE) < 1e-4 for v in add_vals)
                  and any(abs(v - S.FLANK_ROUGH_BASE) < 1e-4 for v in add_vals)
                  and any(abs(v - S.SEAM_ROUGH_WET) < 1e-4 for v in sub_vals),
                  'chorus.stack craft carapace: multi-material plate/flank/seam roughness nodes wired')
        elif zone == 'amber':
            add_vals = [n.inputs[0].default_value for n in _ancestors(rough_sock)
                        if n.type == 'MATH' and n.operation == 'ADD' and not n.inputs[0].is_linked]
            check(any(v >= 0.75 for v in add_vals),
                  f'chorus.stack craft amber: matte roughness floor >= 0.75 ({[round(v, 3) for v in add_vals]})')
            check(len(layers) == 4 and 'amber' not in S.GLOW,
                  'chorus.stack craft amber: non-emissive matte translucent fluid only (R259)')
        bpy.data.materials.remove(m)
        bpy.data.images.remove(masks)


def _mat_names(obj):
    return {m.name for m in obj.data.materials if m is not None}


def check_reserve_pod_vents(ship_name, fids):
    """Verify every reserve-pod vent opens into its pit and seals tightly around the collar."""
    trees = []
    for o in bpy.data.objects:
        if o.type != 'MESH' or o.get('role') == 'interior' or not o.data.polygons:
            continue
        bm = bmesh.new()
        bm.from_mesh(o.data)
        bm.transform(o.matrix_world)
        trees.append((o.name, BVHTree.FromBMesh(bm)))
        bm.free()

    perim_radii = (1.05, 1.15, 1.30, 1.50, 1.80, 2.05, 2.20, 2.35, 2.55, 2.80)
    perim_angles = 24
    blocked = []
    shallow = []
    leaked = []
    topo_bad = []
    cut_bad = []
    perim_rays = 0
    max_perim_depth = 0.0
    for fid in fids:
        lip_ob = bpy.data.objects.get(f'{fid}_body_flesh2')
        pit_ob = bpy.data.objects.get(f'{fid}_body_pit')
        sac_ob = bpy.data.objects.get(f'{fid}_mount_hide') or bpy.data.objects.get(f'{fid}_mount_flesh')
        if lip_ob is None or pit_ob is None or sac_ob is None or not lip_ob.data.vertices or not pit_ob.data.vertices:
            blocked.append((fid, 'missing lip, pit, or sac mesh'))
            continue
        for ob in (lip_ob, pit_ob):
            bm = bmesh.new()
            bm.from_mesh(ob.data)
            nm = sum(1 for e in bm.edges if not e.is_manifold)
            bd = sum(1 for e in bm.edges if e.is_boundary)
            bm.free()
            if nm or bd:
                topo_bad.append((ob.name, nm, bd))
        lip_pts = np.array([tuple(lip_ob.matrix_world @ v.co) for v in lip_ob.data.vertices], dtype=np.float64)
        pit_pts = np.array([tuple(pit_ob.matrix_world @ v.co) for v in pit_ob.data.vertices], dtype=np.float64)
        c_lip = lip_pts.mean(axis=0)
        c_pit = pit_pts.mean(axis=0)
        # Revolution symmetry axis of the collar ring is its smallest principal component,
        # oriented outward from the recessed pit floor toward the lip mouth.
        _, _, vt = np.linalg.svd(lip_pts - c_lip, full_matrices=False)
        axis_np = vt[-1]
        if float(np.dot(axis_np, c_lip - c_pit)) < 0.0:
            axis_np = -axis_np
        axis = Vector(axis_np).normalized()
        c_lip_v = Vector(c_lip)
        rel_lip = lip_pts - c_lip
        axial_lip = rel_lip @ np.array(axis)
        rad_lip = np.linalg.norm(rel_lip - axial_lip[:, None] * np.array(axis)[None, :], axis=1)
        r_bore = float(rad_lip.min())
        r_collar = float(rad_lip.max())
        z_crest = float(axial_lip.max())
        u = axis.orthogonal().normalized()
        w = axis.cross(u).normalized()

        # Verify the cut opening in the pod core fits tightly inside the collar wall (no exterior gap).
        bm = bmesh.new()
        bm.from_mesh(sac_ob.data)
        bm.transform(sac_ob.matrix_world)
        nm_interior = sum(1 for e in bm.edges if not e.is_manifold and not e.is_boundary)
        cut_verts = {v for e in bm.edges if e.is_boundary for v in e.verts}
        cut_rads = [((v.co - c_lip_v) - axis * (v.co - c_lip_v).dot(axis)).length for v in cut_verts]
        bm.free()
        if nm_interior or not cut_rads or min(cut_rads) < 1.05 * r_bore or max(cut_rads) > 0.96 * r_collar:
            cut_bad.append((fid, nm_interior, round(min(cut_rads) / r_bore, 2) if cut_rads else None,
                            round(max(cut_rads) / r_bore, 2) if cut_rads else None, round(r_collar / r_bore, 2)))

        # Inner bore rays: center + 8 points at 0.55 * r_bore must enter the recessed throat cup cleanly.
        offsets = [(0.0, 0.0)] + [
            (0.55 * r_bore * math.cos(k * math.tau / 8.0), 0.55 * r_bore * math.sin(k * math.tau / 8.0))
            for k in range(8)
        ]
        for du, dw in offsets:
            orig = c_lip_v + u * du + w * dw + axis * 2.5
            best_d, best_nm, best_pt = float('inf'), None, None
            for nm, tr in trees:
                h = tr.ray_cast(orig, -axis, 5.0)
                if h[0] is not None and h[3] < best_d:
                    best_d, best_nm, best_pt = h[3], nm, h[0]
            if best_nm != pit_ob.name:
                blocked.append((fid, best_nm, round(best_d, 4) if best_pt is not None else None))
                break
            recess = z_crest - float((best_pt - c_lip_v).dot(axis))
            if recess < 0.5 * r_bore:
                shallow.append((fid, round(recess, 4), round(r_bore, 4)))
                break

        # Dense 360-deg perimeter ring rays across the collar lip and surrounding cut-face neighborhood:
        # every ray outside the bore must hit this pod's own collar or outer shell at exterior surface depth,
        # never leaking past the collar into the throat pit, ship hull, or void.
        pod_leak = None
        for r_mul in perim_radii:
            for k in range(perim_angles):
                perim_rays += 1
                ang = k * math.tau / perim_angles
                orig = c_lip_v + (u * math.cos(ang) + w * math.sin(ang)) * (r_mul * r_bore) + axis * 2.5
                best_d, best_nm, best_pt = float('inf'), None, None
                for nm, tr in trees:
                    h = tr.ray_cast(orig, -axis, 5.0)
                    if h[0] is not None and h[3] < best_d:
                        best_d, best_nm, best_pt = h[3], nm, h[0]
                depth_r = (z_crest - float((best_pt - c_lip_v).dot(axis))) / r_bore if best_pt is not None else float('inf')
                if depth_r < float('inf'):
                    max_perim_depth = max(max_perim_depth, depth_r)
                if best_nm is None or not best_nm.startswith(f'{fid}_') or best_nm == pit_ob.name or depth_r > 2.6:
                    if pod_leak is None:
                        pod_leak = (fid, r_mul, k, best_nm, round(depth_r, 2) if math.isfinite(depth_r) else None)
        if pod_leak is not None:
            leaked.append(pod_leak)

    check(not topo_bad and not cut_bad,
          f'{ship_name}: all {len(fids)} reserve-pod vent collars, pits & fitted shell cuts clean (topo={topo_bad[:3]}, cut={cut_bad[:3]})')
    check(not blocked and not shallow,
          f'{ship_name}: all {len(fids)} reserve-pod vent apertures unobstructed into recessed pit (blocked={blocked[:3]}, shallow={shallow[:3]})')
    check(not leaked,
          f'{ship_name}: all {len(fids)} reserve-pod collars zero-leak ({perim_rays} perimeter rays across {len(perim_radii)} rings, max_depth={max_perim_depth:.2f}*r_bore; leaks={leaked[:3]})')


def _seam_x_at_y(path, y):
    pts = sorted(path, key=lambda p: p[1])
    if y <= pts[0][1]:
        return pts[0][0]
    if y >= pts[-1][1]:
        return pts[-1][0]
    for (xa, ya), (xb, yb) in zip(pts, pts[1:]):
        if ya <= y <= yb and yb > ya:
            return xa + (xb - xa) * (y - ya) / (yb - ya)
    return pts[0][0]


def _seg2d_intersect(a0, a1, b0, b1, eps=1e-12):
    """Exact 2D XY segment-segment intersection test (handles proper and boundary/collinear touches)."""
    ax0, ay0 = a0[0], a0[1]
    ax1, ay1 = a1[0], a1[1]
    bx0, by0 = b0[0], b0[1]
    bx1, by1 = b1[0], b1[1]
    if max(ax0, ax1) < min(bx0, bx1) - eps or max(bx0, bx1) < min(ax0, ax1) - eps:
        return False
    if max(ay0, ay1) < min(by0, by1) - eps or max(by0, by1) < min(ay0, ay1) - eps:
        return False

    def cross(ox, oy, px, py, qx, qy):
        return (px - ox) * (qy - oy) - (py - oy) * (qx - ox)

    d1 = cross(bx0, by0, bx1, by1, ax0, ay0)
    d2 = cross(bx0, by0, bx1, by1, ax1, ay1)
    d3 = cross(ax0, ay0, ax1, ay1, bx0, by0)
    d4 = cross(ax0, ay0, ax1, ay1, bx1, by1)
    if ((d1 > eps and d2 < -eps) or (d1 < -eps and d2 > eps)) and ((d3 > eps and d4 < -eps) or (d3 < -eps and d4 > eps)):
        return True

    def on_seg(px, py, qx, qy, rx, ry):
        return (min(px, rx) - eps <= qx <= max(px, rx) + eps
                and min(py, ry) - eps <= qy <= max(py, ry) + eps)

    if abs(d1) <= eps and on_seg(bx0, by0, ax0, ay0, bx1, by1):
        return True
    if abs(d2) <= eps and on_seg(bx0, by0, ax1, ay1, bx1, by1):
        return True
    if abs(d3) <= eps and on_seg(ax0, ay0, bx0, by0, ax1, ay1):
        return True
    if abs(d4) <= eps and on_seg(ax0, ay0, bx1, ay1, ax1, ay1):
        return True
    return False


def _pt_in_tri2d(pt, t0, t1, t2, eps=1e-12):
    px, py = pt[0], pt[1]

    def sign(a, b):
        return (px - b[0]) * (a[1] - b[1]) - (a[0] - b[0]) * (py - b[1])

    s1 = sign(t0, t1)
    s2 = sign(t1, t2)
    s3 = sign(t2, t0)
    has_neg = (s1 < -eps) or (s2 < -eps) or (s3 < -eps)
    has_pos = (s1 > eps) or (s2 > eps) or (s3 > eps)
    return not (has_neg and has_pos)


def _validate_welded_spines_topology(bm, sids):
    """Verify welded blade edges are manifold, welded to non-spine hull faces, and connected to the hull."""
    bm.verts.ensure_lookup_table()
    bm.edges.ensure_lookup_table()
    bm.faces.ensure_lookup_table()
    n_verts = len(bm.verts)
    spine_nm = sum(1 for e in bm.edges
                   if not e.is_manifold and (sids[e.verts[0].index] > 0 or sids[e.verts[1].index] > 0))
    # Connected components across the whole mesh; find the main non-spine hull component.
    comp_id = [-1] * n_verts
    comp_hull_counts = {}
    cid = 0
    for i in range(n_verts):
        if comp_id[i] != -1:
            continue
        stack = [i]
        comp_id[i] = cid
        hull_cnt = 0
        while stack:
            u = stack.pop()
            if sids[u] == 0:
                hull_cnt += 1
            for e in bm.verts[u].link_edges:
                o = e.other_vert(bm.verts[u]).index
                if comp_id[o] == -1:
                    comp_id[o] = cid
                    stack.append(o)
        comp_hull_counts[cid] = hull_cnt
        cid += 1
    main_hull_comp = max(comp_hull_counts, key=lambda k: comp_hull_counts[k]) if comp_hull_counts else -1

    bids = sorted(int(b) for b in set(sids) if b > 0)
    detached_blades = []
    missing_seam_blades = []
    for bid in bids:
        b_verts = [i for i in range(n_verts) if sids[i] == bid]
        if not b_verts or any(comp_id[i] != main_hull_comp for i in b_verts):
            detached_blades.append(bid)
        seam_edges = 0
        for e in bm.edges:
            if len(e.link_faces) != 2:
                continue
            f0, f1 = e.link_faces[0], e.link_faces[1]
            f0_blade = all(sids[v.index] == bid for v in f0.verts)
            f1_blade = all(sids[v.index] == bid for v in f1.verts)
            f0_hull = any(sids[v.index] == 0 for v in f0.verts)
            f1_hull = any(sids[v.index] == 0 for v in f1.verts)
            if (f0_blade and f1_hull) or (f1_blade and f0_hull):
                seam_edges += 1
        if seam_edges < 3:
            missing_seam_blades.append((bid, seam_edges))
    return spine_nm, detached_blades, missing_seam_blades


def _find_seam_crossings(wpts, polys, sids, t_lines, t_paths):
    """Test every spine triangle against straight t_lines and exact 2D XY segment intersections of t_paths."""
    plane_hits = 0
    edge_hits = 0
    vert_in_tri_hits = 0
    poly_segs = []
    for tp in t_paths:
        if not tp:
            poly_segs.append(((), ()))
            continue
        pts = sorted([(float(p[0]), float(p[1])) for p in tp], key=lambda p: p[1])
        # Extend first and last endpoints in Y (matching plumbing.path_x convention).
        ext = [(pts[0][0], pts[0][1] - 1e4)] + pts + [(pts[-1][0], pts[-1][1] + 1e4)]
        segs = list(zip(ext, ext[1:]))
        poly_segs.append((pts, segs))

    for vs in polys:
        if not any(sids[v] > 0 for v in vs):
            continue
        # Triangulate polygon fan in index order so every quad/tri edge and diagonal is covered.
        tris = [(vs[0], vs[k], vs[k + 1]) for k in range(1, len(vs) - 1)]
        for t0, t1, t2 in tris:
            p0, p1, p2 = wpts[t0], wpts[t1], wpts[t2]
            xs = (p0[0], p1[0], p2[0])
            for tl in t_lines:
                if min(xs) <= tl <= max(xs):
                    plane_hits += 1
            tri_edges = ((p0, p1), (p1, p2), (p2, p0))
            for pts_p, segs_p in poly_segs:
                if not segs_p:
                    continue
                hit_e = False
                for ea, eb in tri_edges:
                    for sa, sb in segs_p:
                        if _seg2d_intersect(ea, eb, sa, sb):
                            edge_hits += 1
                            hit_e = True
                            break
                    if hit_e:
                        break
                for q in pts_p:
                    if _pt_in_tri2d(q, p0, p1, p2):
                        vert_in_tri_hits += 1
                        break
    return plane_hits, edge_hits, vert_in_tri_hits


def _vsub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def _vcross(a, b):
    return (
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
    )


def _vdot(a, b):
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]


def _vlen(a):
    return math.sqrt(a[0] * a[0] + a[1] * a[1] + a[2] * a[2])


def _seg_tri_intersect_3d(p0, p1, t0, t1, t2, tol=1e-9, exclude_t0=False):
    """Exact float64 3D segment-triangle intersection (Moller-Trumbore) with scale-invariant det threshold."""
    d = _vsub(p1, p0)
    e1 = _vsub(t1, t0)
    e2 = _vsub(t2, t0)
    d_len = _vlen(d)
    tri_n_len = _vlen(_vcross(e1, e2))
    if d_len <= 1e-15 or tri_n_len <= 1e-15:
        return False
    h = _vcross(d, e2)
    det = _vdot(e1, h)
    if abs(det) <= 1e-12 * d_len * tri_n_len:
        return False
    inv_det = 1.0 / det
    s = _vsub(p0, t0)
    u = inv_det * _vdot(s, h)
    if u < -tol or u > 1.0 + tol:
        return False
    q = _vcross(s, e1)
    v = inv_det * _vdot(d, q)
    if v < -tol or u + v > 1.0 + tol:
        return False
    t = inv_det * _vdot(e2, q)
    if t < -tol or t > 1.0 + tol:
        return False
    if exclude_t0 and (u + v) <= 1e-7:
        return False
    return True


def _poly_area_2d(poly):
    """Positive area of a 2D polygon via shoelace formula."""
    n = len(poly)
    if n < 3:
        return 0.0
    s = 0.0
    for i in range(n):
        x0, y0 = poly[i]
        x1, y1 = poly[(i + 1) % n]
        s += x0 * y1 - x1 * y0
    return 0.5 * abs(s)


def _coplanar_tri_overlap_area_2d(tri_a, tri_b):
    """Exact float64 2D convex triangle-triangle intersection area via strict Sutherland-Hodgman clipping."""
    a0, a1, a2 = tri_a
    if (a1[0] - a0[0]) * (a2[1] - a0[1]) - (a1[1] - a0[1]) * (a2[0] - a0[0]) < 0.0:
        a1, a2 = a2, a1
    clip_edges = ((a0, a1), (a1, a2), (a2, a0))
    poly = list(tri_b)
    for e0, e1 in clip_edges:
        if not poly:
            return 0.0
        ex = e1[0] - e0[0]
        ey = e1[1] - e0[1]

        def _side(pt):
            return ex * (pt[1] - e0[1]) - ey * (pt[0] - e0[0])

        out = []
        prev = poly[-1]
        prev_s = _side(prev)
        prev_in = prev_s >= 0.0
        for cur in poly:
            cur_s = _side(cur)
            cur_in = cur_s >= 0.0
            if cur_in:
                if not prev_in:
                    denom = prev_s - cur_s
                    if denom != 0.0:
                        t = prev_s / denom
                        out.append((prev[0] + t * (cur[0] - prev[0]), prev[1] + t * (cur[1] - prev[1])))
                out.append(cur)
            elif prev_in:
                denom = prev_s - cur_s
                if denom != 0.0:
                    t = prev_s / denom
                    out.append((prev[0] + t * (cur[0] - prev[0]), prev[1] + t * (cur[1] - prev[1])))
            prev, prev_s, prev_in = cur, cur_s, cur_in
        poly = out
    return _poly_area_2d(poly)


def _coplanar_wedges_overlap_2d(a1, a2, b1, b2, eps=1e-12):
    """Return True if two non-degenerate coplanar 2D wedges sharing origin (0, 0) overlap with positive angle."""
    def _c2(p, q):
        return p[0] * q[1] - p[1] * q[0]

    def _d2(p, q):
        return p[0] * q[0] + p[1] * q[1]

    def _unit2(p):
        ln = math.hypot(p[0], p[1])
        return (p[0] / ln, p[1] / ln) if ln > 0.0 else (0.0, 0.0)

    if _c2(a1, a2) < 0.0:
        a1, a2 = a2, a1
    if _c2(b1, b2) < 0.0:
        b1, b2 = b2, b1
    ua1, ua2 = _unit2(a1), _unit2(a2)
    ub1, ub2 = _unit2(b1), _unit2(b2)
    if (_c2(ua1, ub1) > eps and _c2(ub1, ua2) > eps) or (_c2(ua1, ub2) > eps and _c2(ub2, ua2) > eps):
        return True
    if (_c2(ub1, ua1) > eps and _c2(ua1, ub2) > eps) or (_c2(ub1, ua2) > eps and _c2(ua2, ub2) > eps):
        return True
    if abs(_c2(ua1, ub1)) <= eps and _d2(ua1, ub1) > 0.0 and abs(_c2(ua2, ub2)) <= eps and _d2(ua2, ub2) > 0.0:
        return True
    return False


def _tris_intersect_3d(vi_a, vi_b, vco):
    """Exact float64 3D triangle-triangle intersection test for 0, 1, 2, or 3 shared vertices.

    Uses strict plane-distance separation (1e-12 * scale) so tilted shared-edge faces and separated
    parallel faces are never misclassified as coplanar; tests truly coplanar shared-edge pairs via
    exact signed cross products (same-side fold regardless of edge length), truly coplanar 0/1-shared
    pairs via strict Sutherland-Hodgman clipping + angular wedge test, and non-coplanar straddling
    pairs via exact float64 Moller-Trumbore.
    """
    shared = [i for i in vi_a if i in vi_b]
    n_sh = len(shared)
    if n_sh >= 3:
        return True
    va = (vco[vi_a[0]], vco[vi_a[1]], vco[vi_a[2]])
    vb = (vco[vi_b[0]], vco[vi_b[1]], vco[vi_b[2]])
    ea0, ea1, ea2 = _vsub(va[1], va[0]), _vsub(va[2], va[1]), _vsub(va[0], va[2])
    eb0, eb1, eb2 = _vsub(vb[1], vb[0]), _vsub(vb[2], vb[1]), _vsub(vb[0], vb[2])
    scale_a = max(_vlen(ea0), _vlen(ea1), _vlen(ea2), 1e-12)
    scale_b = max(_vlen(eb0), _vlen(eb1), _vlen(eb2), 1e-12)
    scale = max(scale_a, scale_b)
    na = _vcross(ea0, _vsub(va[2], va[0]))
    nb = _vcross(eb0, _vsub(vb[2], vb[0]))
    na_len = _vlen(na)
    nb_len = _vlen(nb)
    if na_len <= 1e-15 * scale_a * scale_a or nb_len <= 1e-15 * scale_b * scale_b:
        return False
    na_u = (na[0] / na_len, na[1] / na_len, na[2] / na_len)
    nb_u = (nb[0] / nb_len, nb[1] / nb_len, nb[2] / nb_len)
    plane_tol = 1e-12 * scale

    if n_sh == 2:
        e0_i, e1_i = shared[0], shared[1]
        e0, e1 = vco[e0_i], vco[e1_i]
        pa = vco[next(i for i in vi_a if i != e0_i and i != e1_i)]
        pb = vco[next(i for i in vi_b if i != e0_i and i != e1_i)]
        d_pb_a = _vdot(_vsub(pb, e0), na_u)
        d_pa_b = _vdot(_vsub(pa, e0), nb_u)
        if abs(d_pb_a) > plane_tol or abs(d_pa_b) > plane_tol:
            # Non-coplanar triangles sharing an edge meet strictly along that legal shared edge in 3D.
            return False
        # Truly coplanar 2-shared-vertex pair: same-side fold iff both opposite tips lie on the same side of edge.
        edge = _vsub(e1, e0)
        s_a = _vdot(_vcross(edge, _vsub(pa, e0)), na_u)
        s_b = _vdot(_vcross(edge, _vsub(pb, e0)), na_u)
        return (s_a > 0.0 and s_b > 0.0) or (s_a < 0.0 and s_b < 0.0)

    if n_sh == 1:
        sh_i = shared[0]
        vc = vco[sh_i]
        a1, a2 = [vco[i] for i in vi_a if i != sh_i]
        b1, b2 = [vco[i] for i in vi_b if i != sh_i]
        da_b1 = _vdot(_vsub(b1, vc), na_u)
        da_b2 = _vdot(_vsub(b2, vc), na_u)
        db_a1 = _vdot(_vsub(a1, vc), nb_u)
        db_a2 = _vdot(_vsub(a2, vc), nb_u)
        if (abs(da_b1) <= plane_tol and abs(da_b2) <= plane_tol
                and abs(db_a1) <= plane_tol and abs(db_a2) <= plane_tol):
            best_e = max((ea0, ea1, ea2), key=_vlen)
            be_len = _vlen(best_e)
            u_ax = (best_e[0] / be_len, best_e[1] / be_len, best_e[2] / be_len)
            w_ax = _vcross(na_u, u_ax)
            a1_2d = (_vdot(_vsub(a1, vc), u_ax), _vdot(_vsub(a1, vc), w_ax))
            a2_2d = (_vdot(_vsub(a2, vc), u_ax), _vdot(_vsub(a2, vc), w_ax))
            b1_2d = (_vdot(_vsub(b1, vc), u_ax), _vdot(_vsub(b1, vc), w_ax))
            b2_2d = (_vdot(_vsub(b2, vc), u_ax), _vdot(_vsub(b2, vc), w_ax))
            if _coplanar_wedges_overlap_2d(a1_2d, a2_2d, b1_2d, b2_2d):
                return True
            tri_a_2d = ((0.0, 0.0), a1_2d, a2_2d)
            tri_b_2d = ((0.0, 0.0), b1_2d, b2_2d)
            area_max = max(_poly_area_2d(tri_a_2d), _poly_area_2d(tri_b_2d), 1e-30)
            return _coplanar_tri_overlap_area_2d(tri_a_2d, tri_b_2d) > 1e-15 * area_max
        if (da_b1 > plane_tol and da_b2 > plane_tol) or (da_b1 < -plane_tol and da_b2 < -plane_tol):
            return False
        if (db_a1 > plane_tol and db_a2 > plane_tol) or (db_a1 < -plane_tol and db_a2 < -plane_tol):
            return False
        return (
            _seg_tri_intersect_3d(a1, a2, vc, b1, b2, exclude_t0=True)
            or _seg_tri_intersect_3d(b1, b2, vc, a1, a2, exclude_t0=True)
        )

    # n_sh == 0: check strict coplanarity first, then strict plane-side separation, then exact 3D edge crossings.
    da_b = (_vdot(_vsub(vb[0], va[0]), na_u), _vdot(_vsub(vb[1], va[0]), na_u), _vdot(_vsub(vb[2], va[0]), na_u))
    db_a = (_vdot(_vsub(va[0], vb[0]), nb_u), _vdot(_vsub(va[1], vb[0]), nb_u), _vdot(_vsub(va[2], vb[0]), nb_u))
    if all(abs(d) <= plane_tol for d in da_b) and all(abs(d) <= plane_tol for d in db_a):
        best_e = max((ea0, ea1, ea2), key=_vlen)
        be_len = _vlen(best_e)
        u_ax = (best_e[0] / be_len, best_e[1] / be_len, best_e[2] / be_len)
        w_ax = _vcross(na_u, u_ax)
        origin = va[0]
        tri_a_2d = [(_vdot(_vsub(p, origin), u_ax), _vdot(_vsub(p, origin), w_ax)) for p in va]
        tri_b_2d = [(_vdot(_vsub(p, origin), u_ax), _vdot(_vsub(p, origin), w_ax)) for p in vb]
        area_max = max(_poly_area_2d(tri_a_2d), _poly_area_2d(tri_b_2d), 1e-30)
        if _coplanar_tri_overlap_area_2d(tri_a_2d, tri_b_2d) > 1e-15 * area_max:
            return True
        edges_a = ((tri_a_2d[0], tri_a_2d[1]), (tri_a_2d[1], tri_a_2d[2]), (tri_a_2d[2], tri_a_2d[0]))
        edges_b = ((tri_b_2d[0], tri_b_2d[1]), (tri_b_2d[1], tri_b_2d[2]), (tri_b_2d[2], tri_b_2d[0]))
        for pa0, pa1 in edges_a:
            for pb0, pb1 in edges_b:
                if _seg2d_intersect(pa0, pa1, pb0, pb1):
                    return True
        return False
    if all(d > plane_tol for d in da_b) or all(d < -plane_tol for d in da_b):
        return False
    if all(d > plane_tol for d in db_a) or all(d < -plane_tol for d in db_a):
        return False
    for e0, e1 in ((va[0], va[1]), (va[1], va[2]), (va[2], va[0])):
        if _seg_tri_intersect_3d(e0, e1, vb[0], vb[1], vb[2]):
            return True
    for e0, e1 in ((vb[0], vb[1]), (vb[1], vb[2]), (vb[2], vb[0])):
        if _seg_tri_intersect_3d(e0, e1, va[0], va[1], va[2]):
            return True
    return False


def _count_blade_self_intersections_bmesh(bm):
    """Count exact triangle self-intersections involving any dorsal_spine_id > 0 vertex.

    Requires the dorsal_spine_id vertex layer with nonzero blade IDs (raises ValueError if missing).
    Combines BVHTree.overlap, explicit shared-vertex adjacency over blade faces, and a per-blade AABB
    sweep against all mesh faces so coplanar overlaps (0, 1, or 2 shared vertices, all omitted by
    Blender 4.5.14's BVHTree.overlap) are guaranteed to be tested in float64 precision.
    """
    bmesh.ops.triangulate(bm, faces=bm.faces)
    bm.verts.ensure_lookup_table()
    bm.faces.ensure_lookup_table()
    sid_l = bm.verts.layers.int.get('dorsal_spine_id')
    if sid_l is None:
        raise ValueError('missing dorsal_spine_id vertex layer for blade self-intersection check')
    v_sid = np.array([v[sid_l] for v in bm.verts], dtype=np.int32)
    if not np.any(v_sid > 0):
        raise ValueError('dorsal_spine_id layer has 0 blade vertices')
    vco = [(float(v.co.x), float(v.co.y), float(v.co.z)) for v in bm.verts]
    vco_np = np.array(vco, dtype=np.float64)
    fvi = [tuple(v.index for v in f.verts) for f in bm.faces]
    fvi_np = np.array(fvi, dtype=np.int32)
    f_sid = v_sid[fvi_np].max(axis=1)

    candidates = set()
    bvh = BVHTree.FromBMesh(bm)
    for a, b in bvh.overlap(bvh):
        if a == b:
            continue
        lo, hi = (a, b) if a < b else (b, a)
        if f_sid[lo] > 0 or f_sid[hi] > 0:
            candidates.add((lo, hi))

    # Explicit shared-vertex adjacency pass for every vertex incident to a blade face.
    seen_verts = set()
    for fi in np.flatnonzero(f_sid > 0):
        for v in bm.faces[int(fi)].verts:
            if v in seen_verts:
                continue
            seen_verts.add(v)
            lfaces = list(v.link_faces)
            nf = len(lfaces)
            for i in range(nf):
                ai = lfaces[i].index
                for j in range(i + 1, nf):
                    bi = lfaces[j].index
                    if f_sid[ai] > 0 or f_sid[bi] > 0:
                        candidates.add((ai, bi) if ai < bi else (bi, ai))

    # Explicit AABB overlap sweep per blade ID against all mesh faces (catches 0/1/2-shared coplanar pairs).
    tri_pts = vco_np[fvi_np]
    fmin = tri_pts.min(axis=1)
    fmax = tri_pts.max(axis=1)
    pad = 1e-6
    for bid in sorted(int(x) for x in set(f_sid.tolist()) if x > 0):
        b_idx = np.flatnonzero(f_sid == bid)
        box_min = fmin[b_idx].min(axis=0) - pad
        box_max = fmax[b_idx].max(axis=0) + pad
        near_idx = np.flatnonzero(np.all((fmin <= box_max) & (fmax >= box_min), axis=1))
        if near_idx.size <= 1:
            continue
        nmin = fmin[near_idx] - pad
        nmax = fmax[near_idx] + pad
        for start in range(0, b_idx.size, 256):
            chunk = b_idx[start:start + 256]
            ov = np.all((fmin[chunk, None, :] <= nmax[None, :, :]) & (fmax[chunk, None, :] >= nmin[None, :, :]), axis=2)
            rows, cols = np.nonzero(ov)
            for r, c in zip(rows.tolist(), cols.tolist()):
                ai = int(chunk[r])
                bi = int(near_idx[c])
                if ai != bi:
                    candidates.add((ai, bi) if ai < bi else (bi, ai))

    hits = 0
    for a, b in candidates:
        if _tris_intersect_3d(fvi[a], fvi[b], vco):
            hits += 1
    return hits


def _count_blade_self_intersections(body, evaluated=False):
    """Count triangle self-intersections involving any dorsal_spine_id > 0 vertex on base or evaluated liner mesh."""
    ev = None
    if evaluated:
        has_solidify = any(m.type == 'SOLIDIFY' and m.show_viewport for m in body.modifiers)
        if not has_solidify:
            raise ValueError(f'{body.name}: missing active SOLIDIFY liner modifier for evaluated check')
        dg = bpy.context.evaluated_depsgraph_get()
        ev = body.evaluated_get(dg)
        me = ev.to_mesh()
        if len(me.polygons) <= len(body.data.polygons):
            ev.to_mesh_clear()
            raise ValueError(f'{body.name}: evaluated SOLIDIFY mesh did not expand hull liner faces')
    else:
        me = body.data
    bm = bmesh.new()
    bm.from_mesh(me)
    try:
        return _count_blade_self_intersections_bmesh(bm)
    finally:
        bm.free()
        if ev is not None:
            ev.to_mesh_clear()


def check_spine_selftest_negative_fixtures():
    """Prove the welded-topology, 2D bent-seam, and BVH self-intersection checks reject broken fixtures (issue 3551)."""
    # Negative fixture 1: individually manifold disconnected closed blade island must be rejected.
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=2.0)
    hull_n = len(bm.verts)
    ret = bmesh.ops.create_cube(bm, size=0.4)
    for v in ret['verts']:
        v.co.z += 2.0
    sids = np.zeros(len(bm.verts), dtype=np.int32)
    sids[hull_n:] = 1
    nm, detached, missing_seam = _validate_welded_spines_topology(bm, sids)
    bm.free()
    check(nm == 0 and detached == [1] and len(missing_seam) == 1,
          f'negative fixture 1 (disconnected closed blade island): rejected despite manifold (nm={nm}, detached={detached}, missing_seam={missing_seam})')

    # Negative fixture 2: triangle with all vertices on the SAME side of C12 bent B-1 path whose edge
    # crosses the bend twice must be caught by 2D XY segment-segment intersection.
    c12_b1 = [(1.0, 3.0), (1.0, 1.15), (0.7, 0.6), (0.98, 0.1), (0.72, -0.45), (0.95, -1.1), (0.95, -3.0)]
    wpts = np.array([[0.85, 0.55, 0.0], [0.85, -0.35, 0.0], [1.05, 0.10, 0.0]], dtype=np.float64)
    vert_sides = {1 if p[0] > _seam_x_at_y(c12_b1, p[1]) else -1 for p in wpts}
    _, edge_hits, vit_hits = _find_seam_crossings(wpts, [(0, 1, 2)], np.array([1, 1, 1], dtype=np.int32), [], [c12_b1])
    check(vert_sides == {1} and edge_hits > 0 and vit_hits > 0,
          f'negative fixture 2 (same-side double-crossing of bent C12 B-1 path): caught (vert_sides={vert_sides}, edge_hits={edge_hits}, vert_in_tri={vit_hits})')

    # Negative fixture 3: two triangles sharing 1 vertex and crossing transversely along a segment must fail.
    bm3 = bmesh.new()
    sid3 = bm3.verts.layers.int.new('dorsal_spine_id')
    v0 = bm3.verts.new((0.0, 0.0, 0.0))
    va1 = bm3.verts.new((1.0, 0.0, 0.0))
    va2 = bm3.verts.new((0.0, 1.0, 0.0))
    vb1 = bm3.verts.new((0.6, 0.2, -0.5))
    vb2 = bm3.verts.new((0.2, 0.6, 0.5))
    bm3.faces.new((v0, va1, va2))
    bm3.faces.new((v0, vb1, vb2))
    for v in bm3.verts:
        v[sid3] = 1
    hits3 = _count_blade_self_intersections_bmesh(bm3)
    bm3.free()
    check(hits3 >= 1,
          f'negative fixture 3 (1-shared-vertex transverse segment crossing): caught (hits={hits3})')

    # Negative fixture 4: missing dorsal_spine_id layer must fail loudly instead of silently returning 0.
    bm4 = bmesh.new()
    v0 = bm4.verts.new((0.0, 0.0, 0.0))
    va1 = bm4.verts.new((1.0, 0.0, 0.0))
    va2 = bm4.verts.new((0.0, 1.0, 0.0))
    vb0 = bm4.verts.new((0.3, 0.3, -0.5))
    vb1 = bm4.verts.new((0.3, 0.3, 0.5))
    vb2 = bm4.verts.new((0.9, 0.9, 0.0))
    bm4.faces.new((v0, va1, va2))
    bm4.faces.new((vb0, vb1, vb2))
    missing_failed = False
    try:
        _count_blade_self_intersections_bmesh(bm4)
    except ValueError as err:
        missing_failed = 'dorsal_spine_id' in str(err)
    finally:
        bm4.free()
    check(missing_failed,
          'negative fixture 4 (missing dorsal_spine_id layer): failed loudly with ValueError instead of returning 0')

    # Negative fixture 5: 1-shared-vertex coplanar narrow wedge (V=(0,0,0), A1=(1,0,0), A2=(0,1,0))
    # vs (V, (10,1,0), (10,2,0)) must be caught via adjacency pass + exact Sutherland-Hodgman area.
    bm5 = bmesh.new()
    sid5 = bm5.verts.layers.int.new('dorsal_spine_id')
    v0 = bm5.verts.new((0.0, 0.0, 0.0))
    va1 = bm5.verts.new((1.0, 0.0, 0.0))
    va2 = bm5.verts.new((0.0, 1.0, 0.0))
    vb1 = bm5.verts.new((10.0, 1.0, 0.0))
    vb2 = bm5.verts.new((10.0, 2.0, 0.0))
    bm5.faces.new((v0, va1, va2))
    bm5.faces.new((v0, vb1, vb2))
    for v in bm5.verts:
        v[sid5] = 1
    hits5 = _count_blade_self_intersections_bmesh(bm5)
    bm5.free()
    check(hits5 >= 1,
          f'negative fixture 5 (1-shared-vertex coplanar narrow wedge): caught (hits={hits5})')

    # Negative fixture 6: 2-shared-vertex coplanar same-side fold (V, A1, (0.25,0.25,0)) must fail.
    bm6 = bmesh.new()
    sid6 = bm6.verts.layers.int.new('dorsal_spine_id')
    v0 = bm6.verts.new((0.0, 0.0, 0.0))
    va1 = bm6.verts.new((1.0, 0.0, 0.0))
    va2 = bm6.verts.new((0.0, 1.0, 0.0))
    vb2 = bm6.verts.new((0.25, 0.25, 0.0))
    bm6.faces.new((v0, va1, va2))
    bm6.faces.new((v0, va1, vb2))
    for v in bm6.verts:
        v[sid6] = 1
    hits6 = _count_blade_self_intersections_bmesh(bm6)
    bm6.free()
    check(hits6 >= 1,
          f'negative fixture 6 (2-shared-vertex coplanar same-side fold): caught (hits={hits6})')

    # Negative fixture 7: 0-shared-vertex coplanar overlap (omitted by Blender 4.5.14 BVHTree.overlap)
    # must be caught by the AABB sweep + exact Sutherland-Hodgman area check.
    bm7 = bmesh.new()
    sid7 = bm7.verts.layers.int.new('dorsal_spine_id')
    v0 = bm7.verts.new((0.0, 0.0, 0.0))
    va1 = bm7.verts.new((1.0, 0.0, 0.0))
    va2 = bm7.verts.new((0.0, 1.0, 0.0))
    vb0 = bm7.verts.new((0.1, 0.1, 0.0))
    vb1 = bm7.verts.new((1.1, 0.1, 0.0))
    vb2 = bm7.verts.new((0.1, 1.1, 0.0))
    bm7.faces.new((v0, va1, va2))
    bm7.faces.new((vb0, vb1, vb2))
    for v in bm7.verts:
        v[sid7] = 1
    hits7 = _count_blade_self_intersections_bmesh(bm7)
    bm7.free()
    check(hits7 >= 1,
          f'negative fixture 7 (0-shared-vertex coplanar overlap): caught (hits={hits7})')

    # Negative fixture 8: thin coplanar shared-edge same-side fold ((0,0,0)-(1e-7,0,0) with tips
    # (1,1,0) and (-1,1,0)) must be caught by the exact signed cross-product same-side test.
    bm8f = bmesh.new()
    sid8f = bm8f.verts.layers.int.new('dorsal_spine_id')
    e0 = bm8f.verts.new((0.0, 0.0, 0.0))
    e1 = bm8f.verts.new((1e-7, 0.0, 0.0))
    pa = bm8f.verts.new((1.0, 1.0, 0.0))
    pb = bm8f.verts.new((-1.0, 1.0, 0.0))
    bm8f.faces.new((e0, e1, pa))
    bm8f.faces.new((e0, e1, pb))
    for v in bm8f.verts:
        v[sid8f] = 1
    hits8f = _count_blade_self_intersections_bmesh(bm8f)
    bm8f.free()
    check(hits8f == 1,
          f'negative fixture 8 (thin coplanar shared-edge same-side fold): caught (hits={hits8f})')

    # Positive control 1: clean shared-edge coplanar neighbor (V, A1, (0,-1,0)) must report 0 hits.
    bm8 = bmesh.new()
    sid8 = bm8.verts.layers.int.new('dorsal_spine_id')
    v0 = bm8.verts.new((0.0, 0.0, 0.0))
    va1 = bm8.verts.new((1.0, 0.0, 0.0))
    va2 = bm8.verts.new((0.0, 1.0, 0.0))
    vb2 = bm8.verts.new((0.0, -1.0, 0.0))
    bm8.faces.new((v0, va1, va2))
    bm8.faces.new((v0, vb2, va1))
    for v in bm8.verts:
        v[sid8] = 1
    hits8 = _count_blade_self_intersections_bmesh(bm8)
    bm8.free()
    check(hits8 == 0,
          f'positive control 1 (clean shared-edge coplanar neighbor): 0 false positives (hits={hits8})')

    # Positive control Case A: clean tilted shared edge ((0,0,0)-(1,0,0) with tips (0,1,0) and (5,1,5e-6))
    # meets strictly along the legal shared edge and must report 0 hits.
    bma = bmesh.new()
    sida = bma.verts.layers.int.new('dorsal_spine_id')
    v0 = bma.verts.new((0.0, 0.0, 0.0))
    va1 = bma.verts.new((1.0, 0.0, 0.0))
    va2 = bma.verts.new((0.0, 1.0, 0.0))
    vb2 = bma.verts.new((5.0, 1.0, 5e-6))
    bma.faces.new((v0, va1, va2))
    bma.faces.new((v0, va1, vb2))
    for v in bma.verts:
        v[sida] = 1
    hits_a = _count_blade_self_intersections_bmesh(bma)
    bma.free()
    check(hits_a == 0,
          f'positive control Case A (clean tilted shared edge, dz=5e-6): 0 false positives (hits={hits_a})')

    # Positive control Case B: clean parallel separated unit triangles (dz=5e-7) must report 0 hits.
    bmb = bmesh.new()
    sidb = bmb.verts.layers.int.new('dorsal_spine_id')
    va0 = bmb.verts.new((0.0, 0.0, 0.0))
    va1 = bmb.verts.new((1.0, 0.0, 0.0))
    va2 = bmb.verts.new((0.0, 1.0, 0.0))
    vb0 = bmb.verts.new((0.0, 0.0, 5e-7))
    vb1 = bmb.verts.new((1.0, 0.0, 5e-7))
    vb2 = bmb.verts.new((0.0, 1.0, 5e-7))
    bmb.faces.new((va0, va1, va2))
    bmb.faces.new((vb0, vb1, vb2))
    for v in bmb.verts:
        v[sidb] = 1
    hits_b = _count_blade_self_intersections_bmesh(bmb)
    bmb.free()
    check(hits_b == 0,
          f'positive control Case B (clean parallel separated triangles, dz=5e-7): 0 false positives (hits={hits_b})')


def check_welded_dorsal_spines(ship_name, body, min_blades):
    """Verify continuous shell-welded dorsal blades (R550), zero detached collars, 0 seam crossings, and 0 self-intersections."""
    check(bpy.data.objects.get('blade_row_sockets') is None and bpy.data.objects.get('blade_row_bone') is None,
          f'{ship_name}: zero detached blade_row_sockets or blade_row_bone objects (continuous shell-welded roots, R550)')
    me = body.data
    sid_attr = me.attributes.get('dorsal_spine_id')
    check(sid_attr is not None, f'{ship_name}: hull carries dorsal_spine_id welded blade markers')
    if sid_attr is None:
        return
    sids = np.empty(len(me.vertices), dtype=np.int32)
    sid_attr.data.foreach_get('value', sids)
    bids = sorted(int(b) for b in set(sids) if b > 0)
    check(len(bids) >= min_blades,
          f'{ship_name}: {len(bids)} continuous welded dorsal blades on hull (>= {min_blades})')

    # Verify manifold topology AND direct weld/connectivity into the non-spine hull body.
    bm = bmesh.new()
    bm.from_mesh(me)
    spine_nm, detached, missing_seam = _validate_welded_spines_topology(bm, sids)
    bm.free()
    check(spine_nm == 0 and not detached and not missing_seam,
          f'{ship_name}: welded dorsal blades manifold and continuously connected to hull (non_man={spine_nm}, detached={detached}, missing_seam={missing_seam})')

    # Verify 0 triangle-plane and 0 2D XY segment-segment crossings against all transverse break seams.
    sc = bpy.context.scene
    t_lines = list(sc.get('r209_t_lines', ()))
    t_paths = json.loads(sc.get('r209_t_paths', 'null')) or [None] * len(t_lines)
    check(len(t_lines) > 0, f'{ship_name}: scene carries authored transverse break seams ({len(t_lines)})')
    wpts = np.array([tuple(body.matrix_world @ v.co) for v in me.vertices], dtype=np.float64)
    polys = [tuple(int(v) for v in poly.vertices) for poly in me.polygons]
    plane_hits, edge_hits, vit_hits = _find_seam_crossings(wpts, polys, sids, t_lines, t_paths)
    check(plane_hits == 0 and edge_hits == 0 and vit_hits == 0,
          f'{ship_name}: 0 dorsal blade seam crossings (plane={plane_hits}, seg2d={edge_hits}, seam_vert_in_tri={vit_hits})')

    # Verify 0 non-shared-vertex BVHTree blade self-intersections both before and after Solidify liner evaluation.
    base_ov = _count_blade_self_intersections(body, evaluated=False)
    eval_ov = _count_blade_self_intersections(body, evaluated=True)
    check(base_ov == 0 and eval_ov == 0,
          f'{ship_name}: 0 blade self-intersections (base={base_ov}, evaluated_liner={eval_ov})')


def check_ship(ship_name):
    ship_path = str(RECIPE / 'ships' / f'{ship_name}.json')
    os.environ['R209_SHIP'] = ship_path
    SH.SHIP = ship_path
    SH.load_ship()
    SH.build_geometry()

    body = bpy.data.objects.get(f'{ship_name}_hull') or bpy.data.objects.get(f'{ship_name}_body')
    check(body is not None, f'{ship_name}: hull/body loft object exists')
    check(body.get('grown_shell') == 'C1+A3b', f'{ship_name}: grown_shell is C1+A3b')

    me = body.data
    mnames = [m.name if m else '' for m in me.materials]
    non_carapace = sum(1 for p in me.polygons if mnames[p.material_index] != 'carapace')
    check(non_carapace == 0,
          f'{ship_name}: 100% carapace across hull loft bow-to-stern (non-carapace polys={non_carapace})')

    pts = np.array([tuple(body.matrix_world @ v.co) for v in me.vertices], dtype=np.float32)
    z_mid = 0.5 * (pts[:, 2].min() + pts[:, 2].max())
    z_half = max(1e-6, 0.5 * (pts[:, 2].max() - pts[:, 2].min()))
    y_half = max(1e-6, 0.5 * (pts[:, 1].max() - pts[:, 1].min()))
    th = np.arctan2((pts[:, 2] - z_mid) / z_half, pts[:, 1] / y_half)
    dorsal = np.sin(th) > 0.85

    damp_attr = me.attributes.get('scute_damp')
    ridge_attr = me.attributes.get('scute_ridge')
    plate_attr = me.attributes.get('scute_plate')
    seam_attr = me.attributes.get('scute_seam')
    pore_attr = me.attributes.get('scute_pore')
    bio_attr = me.attributes.get('scute_bio')
    check(all(a is not None for a in (damp_attr, ridge_attr, plate_attr, seam_attr, pore_attr, bio_attr)),
          f'{ship_name}: hull loft carries full bio-contrast attributes (damp/ridge/plate/seam/pore/bio)')
    if all(a is not None for a in (damp_attr, ridge_attr, plate_attr, seam_attr, pore_attr, bio_attr)):
        dv = np.empty(len(damp_attr.data), dtype=np.float32); damp_attr.data.foreach_get('value', dv)
        rv = np.empty(len(ridge_attr.data), dtype=np.float32); ridge_attr.data.foreach_get('value', rv)
        pv = np.empty(len(plate_attr.data), dtype=np.float32); plate_attr.data.foreach_get('value', pv)
        sv = np.empty(len(seam_attr.data), dtype=np.float32); seam_attr.data.foreach_get('value', sv)
        prv = np.empty(len(pore_attr.data), dtype=np.float32); pore_attr.data.foreach_get('value', prv)
        bv = np.empty(len(bio_attr.data), dtype=np.float32); bio_attr.data.foreach_get('value', bv)
        dp90 = float(np.percentile(dv[dorsal], 90))
        rp90 = float(np.percentile(rv[dorsal], 90))
        damp_floor = 0.35 if ship_name == 'chorus_CS1BA2' else 0.30
        check(dp90 >= damp_floor, f'{ship_name}: dorsal scute_damp p90={dp90:.3f} (>= {damp_floor:.2f})')
        check(rp90 >= 0.50, f'{ship_name}: dorsal scute_ridge p90={rp90:.3f} (>= {0.50:.2f})')
        lower_flank = np.sin(th) < -0.20
        check(float(np.percentile(pv[dorsal], 90)) >= 0.85 and float(np.percentile(pv[lower_flank], 10)) <= 0.15,
              f'{ship_name}: dorsal/flank scute_plate contrast (dorsal_p90={np.percentile(pv[dorsal], 90):.2f}, flank_p10={np.percentile(pv[lower_flank], 10):.2f})')
        check(float(np.percentile(sv, 95)) >= 0.55 and float(np.mean(sv)) <= 0.45,
              f'{ship_name}: recessed scute_seam localized (p95={np.percentile(sv, 95):.2f}, mean={np.mean(sv):.2f})')
        if ship_name == 'chorus_CS1BA2':
            check(float(np.max(bv)) == 0.0 and float(np.max(prv)) == 0.0,
                  f'{ship_name}: craft keeps hull scute_bio/scute_pore strictly 0 (R259)')
        else:
            check(float(np.max(prv)) >= 0.55 and float(np.max(bv)) >= 0.35 and float(np.mean(bv)) <= 0.08,
                  f'{ship_name}: sculpted pores and sparse controlled bio nodes (pore_max={np.max(prv):.2f}, bio_max={np.max(bv):.2f}, bio_mean={np.mean(bv):.4f})')

    PS.use(S)
    _, P, G, _ = PS.split()
    glow_zones = {PS.glow_zone(o) for o in G}
    if ship_name not in ('chorus_C11', 'chorus_C14'):
        check('membrane' not in glow_zones,
              f'{ship_name}: membrane meshes are excluded from glow ({sorted(glow_zones)})')
    if ship_name in ('chorus_C10', 'chorus_C12', 'chorus_C13'):
        mem_in_parts = [o.name for o in P if 'membrane' in _mat_names(o)]
        check(len(mem_in_parts) > 0,
              f'{ship_name}: membrane meshes routed into baked parts atlas ({len(mem_in_parts)} objects)')

    if ship_name == 'chorus_C11':
        # B21_11 keeps its flank-sac rig regions, carapace-aligned crest-welded blades, and tamed stern mane.
        check_welded_dorsal_spines('chorus_C11', body, min_blades=5)
        check(me.attributes.get('flank_sac_region') is not None,
              'chorus_C11: preserves flank_sac_region attribute for #2958 sac tracking')
        markers = [o for o in bpy.data.objects if o.get('flank_sac')]
        check(len(markers) == 6, f'chorus_C11: preserves 6 flank sac tracking markers (got {len(markers)})')
        t1_obs = [o for o in bpy.data.objects if o.type == 'MESH' and o.get('grp') == 'T1']
        hull_max_z = float(pts[:, 2].max())
        t1_max_z = max(float((o.matrix_world @ v.co).z) for o in t1_obs for v in o.data.vertices)
        check(t1_obs and t1_max_z < hull_max_z - 0.03,
              f'chorus_C11: tamed stern grappling crest stays cleanly below dorsal blade peak (t1_max_z={t1_max_z:.3f} < hull_max_z={hull_max_z:.3f})')

    if ship_name == 'chorus_C10':
        for nm in ('head_folds_p', 'head_folds_s', 'tail_folds', 'flank_fold_p', 'flank_fold_s',
                   'flank_fold_edge_p', 'flank_fold_edge_s', 'prow_and_crown_collars',
                   'T1_mount_carapace', 'T1_turn_carapace',
                   'G1_mount_carapace', 'G2_mount_carapace', 'G3_mount_carapace',
                   'B1p_mount_carapace', 'B1s_mount_carapace', 'B2p_mount_carapace', 'B2s_mount_carapace',
                   'B3p_mount_carapace', 'B3s_mount_carapace'):
            ob = bpy.data.objects.get(nm)
            check(ob is not None and 'carapace' in _mat_names(ob),
                  f'chorus_C10: {nm} joined into carapace zone')
        # Issue 3551 (Option B): upright dorsal plant-tuft removed; T1 tucked on ventral keel;
        # continuous shell-welded carapace-plate-aligned dorsal blades clear of all break seams.
        t1_obs = [o for o in bpy.data.objects if o.type == 'MESH' and o.get('grp') == 'T1']
        t1_max_z = max(float((o.matrix_world @ v.co).z) for o in t1_obs for v in o.data.vertices)
        check(bpy.data.objects.get('T1_mount_flesh') is None and t1_max_z < 0.0,
              f'chorus_C10: T1 relocated to compact ventral grappling socket (max_z={t1_max_z:.3f} < 0)')
        check_welded_dorsal_spines('chorus_C10', body, min_blades=8)
        # Preserve origin/main C10 mouth lip scute_plate (~0.59), never accidentally boosted by armour mask.
        for nm in ('M1_body_carapace', 'M2_body_carapace'):
            mob = bpy.data.objects.get(nm)
            pa = mob.data.attributes.get('scute_plate') if mob is not None else None
            m_mean = -1.0
            if pa is not None:
                arr = np.empty(len(pa.data), dtype=np.float32)
                pa.data.foreach_get('value', arr)
                m_mean = float(arr.mean())
            check(0.50 <= m_mean <= 0.68,
                  f'chorus_C10: {nm} preserves origin/main scute_plate band (mean={m_mean:.4f} in [0.50, 0.68])')
        # Issue 3551 r2: brood pods are streamlined elongated hull-hugging flank pods (dx > dz), never dangling globes.
        for fid in ('B1p', 'B1s', 'B2p', 'B2s', 'B3p', 'B3s'):
            pod_ob = bpy.data.objects.get(f'{fid}_mount_flesh')
            if pod_ob is not None:
                wpts = np.array([tuple(pod_ob.matrix_world @ v.co) for v in pod_ob.data.vertices])
                dx = float(wpts[:, 0].max() - wpts[:, 0].min())
                dz = float(wpts[:, 2].max() - wpts[:, 2].min())
                check(dx > dz * 1.15,
                      f'chorus_C10: {fid} reshaped into streamlined elongated hull-hugging pod (dx={dx:.2f} > 1.15*dz={1.15*dz:.2f})')
        # Recessed maw glow only on M1/M2 mount bilewet, not on outer body funnel.
        check(bpy.data.objects.get('M1_body_bilewet') is None and bpy.data.objects.get('M2_body_bilewet') is None,
              'chorus_C10: M1/M2 outer mouth funnels are dark wet throat, not bilewet glow')
        check(bpy.data.objects.get('M1_mount_bilewet') is not None and bpy.data.objects.get('M2_mount_bilewet') is not None,
              'chorus_C10: M1/M2 keep recessed bilewet throat cores')

    elif ship_name == 'chorus_C12':
        for nm in ('M1_mount_tissue', 'T1_mount_carapace', 'T1_turn_carapace', 'R1p_mount_carapace', 'R2s_mount_carapace'):
            ob = bpy.data.objects.get(nm)
            check(ob is not None and 'carapace' in _mat_names(ob),
                  f'chorus_C12: {nm} joined into carapace zone')
        t1_obs = [o for o in bpy.data.objects if o.type == 'MESH' and o.get('grp') == 'T1']
        t1_max_z = max(float((o.matrix_world @ v.co).z) for o in t1_obs for v in o.data.vertices)
        check(bpy.data.objects.get('T1_mount_flesh') is None and t1_max_z < 0.0,
              f'chorus_C12: T1 relocated to compact ventral grappling socket (max_z={t1_max_z:.3f} < 0)')
        check_welded_dorsal_spines('chorus_C12', body, min_blades=7)
        for fid in ('R1p', 'R2s'):
            pod_ob = bpy.data.objects.get(f'{fid}_mount_flesh')
            if pod_ob is not None:
                wpts = np.array([tuple(pod_ob.matrix_world @ v.co) for v in pod_ob.data.vertices])
                dx = float(wpts[:, 0].max() - wpts[:, 0].min())
                dz = float(wpts[:, 2].max() - wpts[:, 2].min())
                check(dx > dz * 1.15,
                      f'chorus_C12: {fid} reshaped into streamlined hull-hugging pod (dx={dx:.2f} > 1.15*dz={1.15*dz:.2f})')
        check(bpy.data.objects.get('T1_body_bilewet') is None and bpy.data.objects.get('T1_turn_pore') is not None,
              'chorus_C12: T1 grappling prongs use matte pore instead of bilewet caps')
        for k in range(1, 5):
            ob = bpy.data.objects.get(f'E{k}_body_membrane')
            bm = bmesh.new(); bm.from_mesh(ob.data)
            nm = sum(1 for e in bm.edges if not e.is_manifold)
            bd = sum(1 for e in bm.edges if e.is_boundary)
            bm.free()
            check(nm == 0 and bd == 0, f'chorus_C12: E{k}_body_membrane watertight (non_man={nm}, bound={bd})')
        check_reserve_pod_vents('chorus_C12', ('R1p', 'R2s'))

    elif ship_name == 'chorus_C13':
        for nm in ('W1_mount_flesh', 'W2_mount_flesh', 'W3_mount_flesh', 'SB1_mount_flesh',
                   'knolls_flesh', 'knolls_flesh2', 'H1_mount_flesh',
                   'H1_mount_carapace', 'H2_mount_carapace', 'H3_mount_carapace'):
            ob = bpy.data.objects.get(nm)
            check(ob is not None and 'carapace' in _mat_names(ob),
                  f'chorus_C13: {nm} joined into carapace zone')
        for fid in ('H1', 'H2', 'H3'):
            pod_ob = bpy.data.objects.get(f'{fid}_mount_flesh')
            if pod_ob is not None:
                wpts = np.array([tuple(pod_ob.matrix_world @ v.co) for v in pod_ob.data.vertices])
                dx = float(wpts[:, 0].max() - wpts[:, 0].min())
                dz = float(wpts[:, 2].max() - wpts[:, 2].min())
                check(dx > dz * 1.15,
                      f'chorus_C13: {fid} reshaped into streamlined ventral pod (dx={dx:.2f} > 1.15*dz={1.15*dz:.2f})')
        for k in range(1, 4):
            ob = bpy.data.objects.get(f'E{k}_body_membrane')
            bm = bmesh.new(); bm.from_mesh(ob.data)
            nm = sum(1 for e in bm.edges if not e.is_manifold)
            bd = sum(1 for e in bm.edges if e.is_boundary)
            bm.free()
            check(nm == 0 and bd == 0, f'chorus_C13: E{k}_body_membrane watertight (non_man={nm}, bound={bd})')
        for wid in ('W1', 'W2', 'W3'):
            ob = bpy.data.objects.get(f'{wid}_mount_pit')
            bm = bmesh.new(); bm.from_mesh(ob.data)
            vsets = [frozenset(v.index for v in f.verts) for f in bm.faces]
            dups = len(vsets) - len(set(vsets))
            nm = sum(1 for e in bm.edges if not e.is_manifold)
            bd = sum(1 for e in bm.edges if e.is_boundary)
            bm.free()
            check(dups == 0 and nm == 0 and bd == 0,
                  f'chorus_C13: {wid}_mount_pit watertight with 0 dup faces (dups={dups}, non_man={nm}, bound={bd})')
        check_reserve_pod_vents('chorus_C13', ('H1', 'H2', 'H3'))

    elif ship_name == 'chorus_C14':
        check_reserve_pod_vents('chorus_C14', tuple(f'S{i}{s}' for i in range(1, 10) for s in ('p', 's')))

    elif ship_name == 'chorus_CS1BA2':
        # Issue 3484: legacy callus pads removed under C1+A3b; stern folds, gill bladders and
        # orifice mounts joined into carapace with authored scute attributes; amber kept matte in parts.
        check(bpy.data.objects.get('chorus_CS1BA2_body_plates_flesh2') is None
              and bpy.data.objects.get('chorus_CS1BA2_body_plates_hide') is None,
              'chorus_CS1BA2: legacy callus pads absent under C1+A3b')
        for nm in ('CS_stern_folds', 'S1_mount_flesh', 'S1_mount_flesh2', 'S2_mount_flesh', 'S2_mount_flesh2',
                   'E1_mount_flesh', 'E1_mount_flesh2', 'E2_mount_flesh', 'E2_mount_flesh2',
                   'E3_mount_flesh', 'E3_mount_flesh2', 'E4_mount_flesh', 'E4_mount_flesh2'):
            ob = bpy.data.objects.get(nm)
            check(ob is not None and 'carapace' in _mat_names(ob)
                  and ob.data.attributes.get('scute_damp') is not None
                  and ob.data.attributes.get('scute_ridge') is not None,
                  f'chorus_CS1BA2: {nm} joined into carapace with authored scute_damp/scute_ridge')
        for nm in ('S1_mount_amber', 'S2_mount_amber'):
            ob = bpy.data.objects.get(nm)
            check(ob is not None and 'amber' in _mat_names(ob) and ob in P,
                  f'chorus_CS1BA2: {nm} keeps matte amber zone in parts atlas (not glow)')
        check(abs(float(bpy.context.scene.get('r209_length_world', 0.0)) - 1.6) < 1e-4,
              f'chorus_CS1BA2: preserves LENGTH 1.6 (r209_length_world={bpy.context.scene.get("r209_length_world")})')
        dg = bpy.context.evaluated_depsgraph_get()
        ev = body.evaluated_get(dg)
        em = ev.to_mesh()
        bm = bmesh.new(); bm.from_mesh(em)
        nm_e = sum(1 for e in bm.edges if not e.is_manifold)
        bd_e = sum(1 for e in bm.edges if e.is_boundary)
        bm.faces.ensure_lookup_table()
        tree = BVHTree.FromBMesh(bm)
        self_ov = sum(1 for a, b in tree.overlap(tree)
                      if a < b and not ({v.index for v in bm.faces[a].verts} & {v.index for v in bm.faces[b].verts}))
        bm.free(); ev.to_mesh_clear()
        check(nm_e == 0 and bd_e == 0 and self_ov == 0,
              f'chorus_CS1BA2: evaluated closed hull watertight with 0 self-overlaps (nm={nm_e}, bd={bd_e}, self_ov={self_ov})')


if __name__ == '__main__':
    check_stack_contract()
    check_scute_math()
    check_run2_geometry_and_roughness()
    check_spine_selftest_negative_fixtures()
    for code in ('chorus_C10', 'chorus_C11', 'chorus_C12', 'chorus_C13', 'chorus_C14', 'chorus_CS1BA2'):
        check_ship(code)
    print(('FAIL' if fails else 'PASS') + f' chorus satin rollout selftest: {fails} failures', flush=True)
    sys.exit(1 if fails else 0)
