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

import bpy  # noqa: E402
import paint_stack as PS  # noqa: E402
import sheet_hull as SH  # noqa: E402
import surface_rule  # noqa: E402
from chorus import armour_variants as AV  # noqa: E402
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

    for code in ('B16_23', 'B19_11', 'B20_11', 'B23_11', None):
        check(S.for_ship(code) is None, f'chorus.stack.for_ship({code!r}): uses rollout stack')

    for code in ('B21_11', 'B22_11'):
        locked = S.for_ship(code)
        check(locked is not None, f'chorus.stack.for_ship({code!r}): returns pinned stack')
        check('membrane' in locked.GLOW and 'membrane' not in locked.ZONES,
              f'chorus.stack.for_ship({code!r}): keeps membrane in locked GLOW')
        for z in locked.GLOW:
            m = locked.glow_material(z, hull=False)
            PS.mark_glow([m])
            check(surface_rule.material_class(m) == 'glow',
                  f'locked {code} glow zone {z}: reads as glow')


def check_scute_math():
    # Sunlit dorsal crown (th = pi/2, sin(th) = 1.0): fleet_scutes must carry ridges and damp.
    damps = []
    ridges = []
    for u in np.linspace(-5.0, 7.0, 240):
        _, ridge, damp = AV.fleet_scutes(float(u), math.pi * 0.5, -5.45, 7.90, 2.35)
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


def _mat_names(obj):
    return {m.name for m in obj.data.materials if m is not None}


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
    check(damp_attr is not None and ridge_attr is not None,
          f'{ship_name}: hull loft carries scute_damp and scute_ridge attributes')
    if damp_attr is not None and ridge_attr is not None:
        dv = np.empty(len(damp_attr.data), dtype=np.float32)
        damp_attr.data.foreach_get('value', dv)
        rv = np.empty(len(ridge_attr.data), dtype=np.float32)
        ridge_attr.data.foreach_get('value', rv)
        dp90 = float(np.percentile(dv[dorsal], 90))
        rp90 = float(np.percentile(rv[dorsal], 90))
        damp_floor = 0.15 if ship_name == 'chorus_CS1BA2' else 0.30
        check(dp90 >= damp_floor, f'{ship_name}: dorsal scute_damp p90={dp90:.3f} (>= {damp_floor:.2f})')
        check(rp90 >= 0.50, f'{ship_name}: dorsal scute_ridge p90={rp90:.3f} (>= 0.50)')

    PS.use(S)
    _, P, G, _ = PS.split()
    glow_zones = {PS.glow_zone(o) for o in G}
    check('membrane' not in glow_zones,
          f'{ship_name}: membrane meshes are excluded from glow ({sorted(glow_zones)})')
    if ship_name in ('chorus_C10', 'chorus_C12', 'chorus_C13'):
        mem_in_parts = [o.name for o in P if 'membrane' in _mat_names(o)]
        check(len(mem_in_parts) > 0,
              f'{ship_name}: membrane meshes routed into baked parts atlas ({len(mem_in_parts)} objects)')

    if ship_name == 'chorus_C10':
        for nm in ('head_folds_p', 'head_folds_s', 'tail_folds', 'flank_fold_p', 'flank_fold_s',
                   'flank_fold_edge_p', 'flank_fold_edge_s', 'T1_mount_flesh', 'T1_mount_flesh2',
                   'G1_mount_carapace', 'G2_mount_carapace', 'G3_mount_carapace'):
            ob = bpy.data.objects.get(nm)
            check(ob is not None and 'carapace' in _mat_names(ob),
                  f'chorus_C10: {nm} joined into carapace zone')
        # Recessed maw glow only on M1/M2 mount bilewet, not on outer body funnel.
        check(bpy.data.objects.get('M1_body_bilewet') is None and bpy.data.objects.get('M2_body_bilewet') is None,
              'chorus_C10: M1/M2 outer mouth funnels are dark wet throat, not bilewet glow')
        check(bpy.data.objects.get('M1_mount_bilewet') is not None and bpy.data.objects.get('M2_mount_bilewet') is not None,
              'chorus_C10: M1/M2 keep recessed bilewet throat cores')

    elif ship_name == 'chorus_C12':
        for nm in ('M1_mount_tissue', 'T1_mount_flesh', 'T1_mount_flesh2'):
            ob = bpy.data.objects.get(nm)
            check(ob is not None and 'carapace' in _mat_names(ob),
                  f'chorus_C12: {nm} joined into carapace zone')
        check(bpy.data.objects.get('T1_body_bilewet') is None and bpy.data.objects.get('T1_body_pore') is not None,
              'chorus_C12: T1 tendril tips use matte pore instead of bilewet caps')

    elif ship_name == 'chorus_C13':
        for nm in ('W1_mount_flesh', 'W2_mount_flesh', 'W3_mount_flesh', 'SB1_mount_flesh',
                   'knolls_flesh', 'knolls_flesh2', 'H1_mount_flesh'):
            ob = bpy.data.objects.get(nm)
            check(ob is not None and 'carapace' in _mat_names(ob),
                  f'chorus_C13: {nm} joined into carapace zone')


if __name__ == '__main__':
    check_stack_contract()
    check_scute_math()
    for code in ('chorus_C10', 'chorus_C12', 'chorus_C13', 'chorus_CS1BA2'):
        check_ship(code)
    print(('FAIL' if fails else 'PASS') + f' chorus satin rollout selftest: {fails} failures', flush=True)
    sys.exit(1 if fails else 0)
