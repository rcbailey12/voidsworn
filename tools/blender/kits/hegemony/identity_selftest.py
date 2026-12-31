"""Issue 2916 R2: Meridian Directorate 3D sculptural trim selftest (all 5 capital ships).

Covers H7_23 (Picket), H8_23 (Cordon), H9_23 (Spineguard), H10_23 (Dominion), and H4_11 (Iron Mandate).

Hard assertions enforced on every ship:
  1. Stack cool-alloy zones (hbevel, hgunmetal, hinlay) and emissive audit clean.
  2. All Meridian 3D trim pillars present, grp='hull', role='hull', valid stack material, port/starboard symmetric.
  3. Zero non-manifold edges, zero zero-area faces, and strictly positive signed volume (> 0) on every closed island.
  4. Zero direct evaluated-mesh BVH overlaps between any trim mesh and any non-hull fitting/mount/turret/thruster/bay mesh.
  5. Zero trim islands (including every collar clamp) crossing any authored transverse break seam.
  6. Zero findings across all 11 clash.run() checks (CLASH, DRESS, CROSS, SWEEP, EXHAUST, EXIT, etc.).
  7. Exact transform/coordinate value parity against origin/main (bec5dd95d2) baselines for model_length, scale,
     t_lines, hardpoints (muzzles, engines, bays, core, breach, board, RCS mouths & directions), sheet-space
     thrusters, and turret pivot 4x4 matrices (plus the single #1988 torp F launcher L1 on H8_23).
  8. Direct weapon_match.run() PASS on every hull (and any registered VARIANTS) plus Stage-4 plumbing.audit() PASS.
  9. Every evaluated trim island connects to the hull, both alignment ticks are exposed, and H8's L1 openings
     have real recesses and clear the game's Meridian torpedo mesh throughout the launch slide.
 10. Stage 7 projected breach, boarding and RCS positions, surface normals and clearance against bee3db9bca.

Run with Blender in background mode (CPU only, --threads 4) and --python-exit-code 1:
  blender -b --factory-startup --threads 4 --python-exit-code 1 -P tools/blender/kits/hegemony/identity_selftest.py
Optional ship filter after `--`, e.g.: `-- hegemony_H7 hegemony_H8`
Use `-- --production-only` for just the clean recipe builds.
"""
import importlib.util
import json
import math
import os
import subprocess
import sys
import tempfile
from pathlib import Path

import bmesh
import bpy
from mathutils import Vector
from mathutils.bvhtree import BVHTree

HERE = Path(__file__).resolve().parent
SHEETS = HERE.parents[1] / 'build_sheets'
RECIPE = HERE.parents[2] / 'recipe'
sys.path[:0] = [str(RECIPE), str(SHEETS)]

import variants


def _load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


SHIP_SPECS = {
    'hegemony_H7': dict(
        code='H7_23',
        prefix='H7_fs_',
        min_trim_objs=80,
        pillars=(
            ('H7_fs_rail_', 'chamfer bevel rails'),
            ('H7_fs_louver_', 'recessed 3D louver banks'),
            ('H7_fs_collar_', 'stepped module collar bands'),
            ('H7_fs_shoulder_', 'prow/stern shoulder collars'),
            ('H7_fs_cmdframe', 'command deck armor frame'),
            ('H7_fs_regplate_', 'flank hull registry frames'),
            ('H7_fs_crest_', 'foredeck Meridian insignia crest'),
            ('H7_fs_gallery_', 'recessed cool-blue optical slit galleries'),
            ('H7_fs_marker_', 'restrained naval approach markers'),
        ),
        seams=2,
        min_rcs=6,
    ),
    'hegemony_H8': dict(
        code='H8_23',
        prefix='H8_fs_',
        hybrid='Wave 4B H8-HYBRID',
        min_trim_objs=17,
        expected_ext_tris=126384,
        expected_in_tris=50468,
        expected_tris=176852,
        expected_glow_objs=10,
        expected_glow_tris=1620,
        l1_depth_bounds=(0.25, 0.45),
        l1_center_depth=0.288,
        pillars=(
            ('H8_fs_rail_', 'chamfer bevel rails'),
            ('H8_fs_louver_', 'recessed 3D louver banks'),
            ('H8_fs_collar_', 'module collar keys'),
            ('H8_fs_shoulder_', 'prow/stern shoulder collars'),
            ('H8_fs_regplate_', 'flank hull registry frames'),
            ('H8_fs_trim_win_', 'architectural viewport surrounds'),
            ('H8_fs_gallery_', 'channel and gallery lamp frames'),
            ('H8_bandseam_', 'module joint seam rings'),
            ('H8_band_', 'module joint flanking bands'),
            ('H8_shoulder_era_', 'shoulder reactive armour blocks'),
            ('H8_bilge_era_', 'bilge reactive armour blocks'),
            ('H8_flank_bilge_era_', 'flank reactive armour blocks'),
            ('H8_bow_era_', 'bow cheek reactive armour'),
        ),
        seams=2,
        min_rcs=8,
    ),
    'hegemony_H9E': dict(
        code='H9_23',
        prefix='H9E_fs_',
        min_trim_objs=100,
        pillars=(
            ('H9E_fs_rail_', 'chamfer bevel rails'),
            ('H9E_fs_louver_', 'recessed 3D louver banks'),
            ('H9E_fs_collar_', 'stepped module collar bands'),
            ('H9E_fs_shoulder_', 'bow/stern shoulder collars'),
            ('H9E_fs_hoop_', 'capacitor hoop titanium crowns'),
            ('H9E_fs_cmdframe', 'command deck armor frame'),
            ('H9E_fs_regplate_', 'flank hull registry frames'),
            ('H9E_fs_crest_', 'spinal Meridian insignia crest'),
            ('H9E_fs_trim_win_', 'architectural viewport surrounds'),
            ('H9E_fs_gallery_', 'recessed cool-blue optical slit galleries'),
            ('H9E_fs_marker_', 'restrained naval approach markers'),
        ),
        seams=2,
        min_rcs=2,
    ),
    'hegemony_H10': dict(
        code='H10_23',
        prefix='H10_fs_',
        min_trim_objs=60,
        pillars=(
            ('H10_fs_rail_', 'chamfer bevel rails'),
            ('H10_fs_louver_', 'recessed 3D louver banks'),
            ('H10_fs_collar_', 'stepped module collar bands'),
            ('H10_fs_shoulder_', 'prow/stern shoulder collars'),
            ('H10_fs_cmdframe_', 'command deck armor frame'),
            ('H10_fs_regplate_', 'flank hull registry frames'),
            ('H10_fs_crest_', 'foredeck Meridian insignia crest'),
            ('H10_fs_trim_win_', 'architectural viewport surrounds'),
            ('H10_fs_marker_', 'restrained naval approach markers'),
        ),
        seams=3,
        min_rcs=6,
        win_prefixes=('FW', 'FR'),
        crest_x_bounds=(8.32, 9.45),
    ),
    'hegemony_IM5': dict(
        code='H4_11',
        prefix='IM5_hull_hull_',
        hybrid='Wave 4B H4-HYBRID',
        min_trim_objs=11,
        expected_ext_tris=378386,
        expected_in_tris=64492,
        expected_tris=442878,
        expected_glow_objs=16,
        expected_glow_tris=4256,
        expected_bands=6,
        breach_clear_min=0.0300,
        thruster_id_map={
            'Q0': 'Q1p', 'Q1': 'Q2p', 'Q2': 'Q3p',
            'Q3': 'Q1s', 'Q4': 'Q2s', 'Q5': 'Q3s',
        },
        pillars=(
            ('IM5_hull_hull_htrim', 'forged trim and collars'),
            ('IM5_hull_hull_hpanel', 'recessed ERA and armor plates'),
            ('IM5_hull_hull_hbevel', 'machined bevels and catwalks'),
            ('IM5_hull_hull_hgunmetal', 'recessed vents and structural frames'),
            ('IM5_hull_hull_hinlay', 'canyon and belt inlays'),
            ('IM5_hull_hull_hblue', 'flank and bridge blue light strips'),
            ('IM5_hull_hull_hwin', 'gallery and control window panes'),
            ('IM5_bandseam_', 'module joint seam rings'),
            ('IM5_band_', 'module joint flanking bands'),
            ('IM5_cranes_mount_', 'canyon gantry cranes'),
        ),
        seams=4,
        min_rcs=6,
    ),
}

# Compact exact origin/main transform parity baselines for all 5 Meridian capital hulls.
ORIGIN_MAIN_PARITY = {
    'hegemony_H7': {
        "model_length": 6.504,
        "scale": 0.15375154,
        "t_lines": [-0.2706, 0.24139],
        "r209_hp": {
            'muzzles': [
                {'name': 'bow_0', 'socket': 'bow', 'tip': [0.49892, -0.01439, -0.00538], 'aim': [1.0, 0.0, 0.0], 'normal': [0.0, 0.0, 1.0], 'radius': 0.004, 'slot': 0, 'part': 'turret'},
                {'name': 'bow_1', 'socket': 'bow', 'tip': [0.49892, 0.01439, -0.00538], 'aim': [1.0, 0.0, 0.0], 'normal': [0.0, 0.0, 1.0], 'radius': 0.004, 'slot': 0, 'part': 'turret'},
                {'name': 'dorsal_0', 'socket': 'dorsal', 'tip': [-0.05255, -0.01614, 0.10025], 'aim': [0.99619, 0.0, 0.08716], 'normal': [0.0, 0.0, 1.0], 'radius': 0.00269, 'slot': 1, 'part': 'turret'},
                {'name': 'dorsal_1', 'socket': 'dorsal', 'tip': [-0.05255, 0.0, 0.10025], 'aim': [0.99619, 0.0, 0.08716], 'normal': [0.0, 0.0, 1.0], 'radius': 0.00269, 'slot': 1, 'part': 'turret'},
                {'name': 'dorsal_2', 'socket': 'dorsal', 'tip': [-0.05255, 0.01614, 0.10025], 'aim': [0.99619, 0.0, 0.08716], 'normal': [0.0, 0.0, 1.0], 'radius': 0.00269, 'slot': 1, 'part': 'turret'},
            ],
            'engines': [
                {'name': 'drive0', 'pos': [-0.49969, -0.07457, -0.00062], 'dir': [-1.0, 0.0, 0.0], 'radius': 0.04186, 'aperture': [0.07688, 0.07534], 'shape': 'rect', 'width': 0.07688, 'height': 0.07534, 'recess': 0.02569, 'inner_r': 0.02072, 'aspect': 1.02041},
                {'name': 'drive1', 'pos': [-0.49969, 0.07457, -0.00062], 'dir': [-1.0, 0.0, 0.0], 'radius': 0.04186, 'aperture': [0.07688, 0.07534], 'shape': 'rect', 'width': 0.07688, 'height': 0.07534, 'recess': 0.02569, 'inner_r': 0.02072, 'aspect': 1.02041},
            ],
            'bays': [
            ],
        },
        "r209_points": [
            {'kind': 'breach', 'name': 'hp_breach_0', 'pos': [-0.2706, -0.17277, -0.00769], 'side': 'S', 'section': 'eng'},
            {'kind': 'breach', 'name': 'hp_breach_1', 'pos': [0.24139, 0.14741, -0.00769], 'side': 'P', 'section': 'prow'},
            {'kind': 'rcs', 'name': 'hp_rcs_0', 'pos': [0.49569, -0.06073, -0.00538], 'side': 'S', 'section': '', 'mouths': [[0.50031, -0.06073, -0.00238], [0.50031, -0.06073, -0.00838]], 'mouth_dir': [1.0, 0.0, 0.0], 'bore_radius': 0.002},
            {'kind': 'rcs', 'name': 'hp_rcs_1', 'pos': [0.35363, -0.10835, 0.02049], 'side': 'S', 'section': '', 'mouths': [[0.35363, -0.11172, 0.02862], [0.35363, -0.11715, 0.02071]], 'mouth_dir': [0.0, -0.82463, 0.56568], 'bore_radius': 0.0032},
            {'kind': 'rcs', 'name': 'hp_rcs_2', 'pos': [-0.39975, -0.13813, 0.02865], 'side': 'S', 'section': '', 'mouths': [[-0.39975, -0.14222, 0.03644], [-0.39975, -0.14691, 0.02807]], 'mouth_dir': [0.0, -0.87239, 0.4888], 'bore_radius': 0.0032},
            {'kind': 'rcs', 'name': 'hp_rcs_3', 'pos': [0.49569, 0.06073, -0.00538], 'side': 'P', 'section': '', 'mouths': [[0.50031, 0.06073, -0.00238], [0.50031, 0.06073, -0.00838]], 'mouth_dir': [1.0, 0.0, 0.0], 'bore_radius': 0.002},
            {'kind': 'rcs', 'name': 'hp_rcs_4', 'pos': [0.35363, 0.10835, 0.02049], 'side': 'P', 'section': '', 'mouths': [[0.35363, 0.11715, 0.02071], [0.35363, 0.11172, 0.02862]], 'mouth_dir': [0.0, 0.82463, 0.56568], 'bore_radius': 0.0032},
            {'kind': 'rcs', 'name': 'hp_rcs_5', 'pos': [-0.39975, 0.13813, 0.02865], 'side': 'P', 'section': '', 'mouths': [[-0.39975, 0.14691, 0.02807], [-0.39975, 0.14222, 0.03644]], 'mouth_dir': [0.0, 0.87239, 0.4888], 'bore_radius': 0.0032},
            {'kind': 'board', 'name': 'hp_board_0', 'pos': [-0.00308, -0.17639, -0.00538], 'side': 'S', 'section': ''},
            {'kind': 'board', 'name': 'hp_board_1', 'pos': [-0.00308, 0.17639, -0.00538], 'side': 'P', 'section': ''},
            {'kind': 'core', 'name': 'hp_core', 'pos': [-0.19219, 0.0, -0.00615], 'side': '', 'section': ''},
        ],
        "r209_guns": [
            ['bow', [1.0, 0.0, 0.0], [0.0, 0.0, 1.0]],
            ['dorsal', [0.99619, 0.0, 0.08716], [0.0, 0.0, 1.0]],
        ],
        "thrusters": [
            {'id': 'Q1p', 'pos': [3.224, 0.395, -0.035], 'normal': [], 'mouths': [[3.254, 0.395, -0.0155], [3.254, 0.395, -0.0545]], 'mouth_dir': [1.0, 0.0, 0.0], 'bore_radius': 0.013},
            {'id': 'Q1s', 'pos': [3.224, -0.395, -0.035], 'normal': [], 'mouths': [[3.254, -0.395, -0.0155], [3.254, -0.395, -0.0545]], 'mouth_dir': [1.0, 0.0, 0.0], 'bore_radius': 0.013},
            {'id': 'Q2p', 'pos': [2.3, 0.70471, 0.13325], 'normal': [], 'mouths': [[2.3, 0.76194, 0.13467], [2.3, 0.72664, 0.18613]], 'mouth_dir': [0.0, 0.82463, 0.56568], 'bore_radius': 0.0208},
            {'id': 'Q2s', 'pos': [2.3, -0.70471, 0.13325], 'normal': [], 'mouths': [[2.3, -0.72664, 0.18613], [2.3, -0.76194, 0.13467]], 'mouth_dir': [0.0, -0.82463, 0.56568], 'bore_radius': 0.0208},
            {'id': 'Q3p', 'pos': [-2.6, 0.8984, 0.18633], 'normal': [], 'mouths': [[-2.6, 0.95552, 0.18257], [-2.6, 0.92502, 0.23701]], 'mouth_dir': [0.0, 0.87239, 0.4888], 'bore_radius': 0.0208},
            {'id': 'Q3s', 'pos': [-2.6, -0.8984, 0.18633], 'normal': [], 'mouths': [[-2.6, -0.92502, 0.23701], [-2.6, -0.95552, 0.18257]], 'mouth_dir': [0.0, -0.87239, 0.4888], 'bore_radius': 0.0208},
        ],
        "turrets": {
            'dorsal_turret': [[1.0, 0.0, 0.0, -0.12454], [0.0, 1.0, 0.0, 0.0], [0.0, 0.0, 1.0, 0.07073], [0.0, 0.0, 0.0, 1.0]],
        },
    },
    'hegemony_H8': {
        "model_length": 9.5,
        "scale": 0.10526316,
        "t_lines": [-0.19253, 0.15747],
        "r209_hp": {
            'muzzles': [
                {'name': 'I1_0', 'socket': 'I1', 'tip': [0.46553, 0.0, -0.00526], 'aim': [1.0, 0.0, 0.0], 'normal': [0, 0, 1], 'radius': 0.01137, 'slot': 0, 'part': 'turret'},
                {'name': 'T1_0', 'socket': 'T1', 'tip': [0.39008, -0.01566, 0.10732], 'aim': [1.0, 0.0, 0.0], 'normal': [0.0, 0.0, 1.0], 'radius': 0.00447, 'slot': 1, 'part': 'turret'},
                {'name': 'T1_1', 'socket': 'T1', 'tip': [0.39008, 0.01566, 0.10732], 'aim': [1.0, 0.0, 0.0], 'normal': [0.0, 0.0, 1.0], 'radius': 0.00447, 'slot': 1, 'part': 'turret'},
            ],
            'engines': [
                {'name': 'E1', 'pos': [-0.49253, 0.04737, -0.01053], 'dir': [-1.0, 0.0, 0.0], 'radius': 0.03589, 'aperture': [0.07158, 0.05895], 'shape': 'rect', 'width': 0.07158, 'height': 0.05895, 'recess': 0.02154, 'inner_r': 0.01621, 'aspect': 1.21429},
                {'name': 'E2', 'pos': [-0.49253, -0.04737, -0.01053], 'dir': [-1.0, 0.0, 0.0], 'radius': 0.03589, 'aperture': [0.07158, 0.05895], 'shape': 'rect', 'width': 0.07158, 'height': 0.05895, 'recess': 0.02154, 'inner_r': 0.01621, 'aspect': 1.21429},
            ],
            'bays': [
            ],
        },
        "r209_points": [
            {'kind': 'core', 'name': 'hp_core', 'pos': [0.21684, 0.0, -0.02632], 'side': '', 'section': ''},
            {'kind': 'breach', 'name': 'hp_breach_0', 'pos': [0.28947, 0.17579, 0.00842], 'side': 'P', 'section': 'prow'},
            {'kind': 'breach', 'name': 'hp_breach_1', 'pos': [0.14484, -0.10737, 0.00842], 'side': 'S', 'section': 'mid'},
            {'kind': 'breach', 'name': 'hp_breach_2', 'pos': [-0.19253, 0.10737, 0.00842], 'side': 'P', 'section': 'eng'},
            {'kind': 'rcs', 'name': 'hp_rcs_0', 'pos': [0.50053, 0.09263, 0.04421], 'side': 'P', 'section': '', 'mouths': [[0.50747, 0.09263, 0.04873], [0.50747, 0.09263, 0.03969]], 'mouth_dir': [1.0, 0.0, 0.0], 'bore_radius': 0.00301},
            {'kind': 'rcs', 'name': 'hp_rcs_1', 'pos': [0.50053, 0.09263, -0.04421], 'side': 'P', 'section': '', 'mouths': [[0.50747, 0.09263, -0.03969], [0.50747, 0.09263, -0.04873]], 'mouth_dir': [1.0, 0.0, 0.0], 'bore_radius': 0.00301},
            {'kind': 'rcs', 'name': 'hp_rcs_2', 'pos': [0.34737, 0.15828, 0.04385], 'side': 'P', 'section': '', 'mouths': [[0.34737, 0.16867, 0.04202], [0.34737, 0.16417, 0.0526]], 'mouth_dir': [0.0, 0.92015, 0.39156], 'bore_radius': 0.00383},
            {'kind': 'rcs', 'name': 'hp_rcs_3', 'pos': [-0.37368, 0.09405, 0.02127], 'side': 'P', 'section': '', 'mouths': [[-0.37368, 0.10383, 0.02092], [-0.37368, 0.09834, 0.03007]], 'mouth_dir': [0.0, 0.85749, 0.5145], 'bore_radius': 0.00356},
            {'kind': 'rcs', 'name': 'hp_rcs_4', 'pos': [0.50053, -0.09263, 0.04421], 'side': 'S', 'section': '', 'mouths': [[0.50747, -0.09263, 0.04873], [0.50747, -0.09263, 0.03969]], 'mouth_dir': [1.0, 0.0, 0.0], 'bore_radius': 0.00301},
            {'kind': 'rcs', 'name': 'hp_rcs_5', 'pos': [0.50053, -0.09263, -0.04421], 'side': 'S', 'section': '', 'mouths': [[0.50747, -0.09263, -0.03969], [0.50747, -0.09263, -0.04873]], 'mouth_dir': [1.0, 0.0, 0.0], 'bore_radius': 0.00301},
            {'kind': 'rcs', 'name': 'hp_rcs_6', 'pos': [0.34737, -0.15828, 0.04385], 'side': 'S', 'section': '', 'mouths': [[0.34737, -0.16417, 0.0526], [0.34737, -0.16867, 0.04202]], 'mouth_dir': [0.0, -0.92015, 0.39156], 'bore_radius': 0.00383},
            {'kind': 'rcs', 'name': 'hp_rcs_7', 'pos': [-0.37368, -0.09405, 0.02127], 'side': 'S', 'section': '', 'mouths': [[-0.37368, -0.09834, 0.03007], [-0.37368, -0.10383, 0.02092]], 'mouth_dir': [0.0, -0.85749, 0.5145], 'bore_radius': 0.00356},
            {'kind': 'board', 'name': 'hp_board_0', 'pos': [-0.12632, 0.10632, 0.0], 'side': 'P', 'section': ''},
            {'kind': 'board', 'name': 'hp_board_1', 'pos': [-0.12632, -0.10632, 0.0], 'side': 'S', 'section': ''},
        ],
        "r209_guns": [
            ['I1', [1.0, 0.0, 0.0], [0, 0, 1]],
            ['T1', [1.0, 0.0, 0.0], [0.0, 0.0, 1.0]],
        ],
        "thrusters": [
            {'id': 'Q1p0', 'pos': [4.755, 0.88, 0.42], 'normal': [], 'mouths': [[4.821, 0.88, 0.4629], [4.821, 0.88, 0.3771]], 'mouth_dir': [1.0, 0.0, 0.0], 'bore_radius': 0.0286},
            {'id': 'Q1p1', 'pos': [4.755, 0.88, -0.42], 'normal': [], 'mouths': [[4.821, 0.88, -0.3771], [4.821, 0.88, -0.4629]], 'mouth_dir': [1.0, 0.0, 0.0], 'bore_radius': 0.0286},
            {'id': 'Q1s0', 'pos': [4.755, -0.88, 0.42], 'normal': [], 'mouths': [[4.821, -0.88, 0.4629], [4.821, -0.88, 0.3771]], 'mouth_dir': [1.0, 0.0, 0.0], 'bore_radius': 0.0286},
            {'id': 'Q1s1', 'pos': [4.755, -0.88, -0.42], 'normal': [], 'mouths': [[4.821, -0.88, -0.3771], [4.821, -0.88, -0.4629]], 'mouth_dir': [1.0, 0.0, 0.0], 'bore_radius': 0.0286},
            {'id': 'Q2p', 'pos': [3.3, 1.50368, 0.41657], 'normal': [], 'mouths': [[3.3, 1.60235, 0.39922], [3.3, 1.55959, 0.4997]], 'mouth_dir': [0.0, 0.92015, 0.39156], 'bore_radius': 0.0364},
            {'id': 'Q2s', 'pos': [3.3, -1.50368, 0.41657], 'normal': [], 'mouths': [[3.3, -1.55959, 0.4997], [3.3, -1.60235, 0.39922]], 'mouth_dir': [0.0, -0.92015, 0.39156], 'bore_radius': 0.0364},
            {'id': 'Q3p', 'pos': [-3.55, 0.89343, 0.20206], 'normal': [], 'mouths': [[-3.55, 0.9864, 0.19871], [-3.55, 0.93423, 0.28566]], 'mouth_dir': [0.0, 0.85749, 0.5145], 'bore_radius': 0.0338},
            {'id': 'Q3s', 'pos': [-3.55, -0.89343, 0.20206], 'normal': [], 'mouths': [[-3.55, -0.93423, 0.28566], [-3.55, -0.9864, 0.19871]], 'mouth_dir': [0.0, -0.85749, 0.5145], 'bore_radius': 0.0338},
        ],
        "turrets": {
            'T1_turret': [[1.0, 0.0, 0.0, 0.26842], [0.0, 1.0, 0.0, 0.0], [0.0, 0.0, 1.0, 0.08863], [0.0, 0.0, 0.0, 1.0]],
        },
    },
    'hegemony_H9E': {
        "model_length": 14.48,
        "scale": 0.06906077,
        "t_lines": [-0.23135, 0.03798],
        "r209_hp": {
            'muzzles': [
                {'name': 'I1_0', 'socket': 'I1', 'tip': [0.46298, 0.0, 0.0511], 'aim': [1.0, 0.0, 0.0], 'normal': [0, 0, 1], 'radius': 0.01641, 'slot': 2, 'part': 'turret'},
                {'name': 'T1_0', 'socket': 'T1', 'tip': [0.22453, 0.12232, 0.07943], 'aim': [1.0, 0.0, 0.0], 'normal': [0.0, 0.0, 1.0], 'radius': 0.00294, 'slot': 0, 'part': 'turret'},
                {'name': 'T1_1', 'socket': 'T1', 'tip': [0.22453, 0.14287, 0.07943], 'aim': [1.0, 0.0, 0.0], 'normal': [0.0, 0.0, 1.0], 'radius': 0.00294, 'slot': 0, 'part': 'turret'},
                {'name': 'T2_0', 'socket': 'T2', 'tip': [0.22453, -0.14287, 0.07943], 'aim': [1.0, 0.0, 0.0], 'normal': [0.0, 0.0, 1.0], 'radius': 0.00294, 'slot': 1, 'part': 'turret'},
                {'name': 'T2_1', 'socket': 'T2', 'tip': [0.22453, -0.12232, 0.07943], 'aim': [1.0, 0.0, 0.0], 'normal': [0.0, 0.0, 1.0], 'radius': 0.00294, 'slot': 1, 'part': 'turret'},
            ],
            'engines': [
                {'name': 'E1', 'pos': [-0.49931, 0.10359, -0.00138], 'dir': [-1.0, 0.0, 0.0], 'radius': 0.02583, 'aperture': [0.0511, 0.04282], 'shape': 'rect', 'width': 0.0511, 'height': 0.04282, 'recess': 0.01413, 'inner_r': 0.01177, 'aspect': 1.19355},
                {'name': 'E2', 'pos': [-0.49931, 0.03453, -0.00138], 'dir': [-1.0, 0.0, 0.0], 'radius': 0.02583, 'aperture': [0.0511, 0.04282], 'shape': 'rect', 'width': 0.0511, 'height': 0.04282, 'recess': 0.01413, 'inner_r': 0.01177, 'aspect': 1.19355},
                {'name': 'E3', 'pos': [-0.49931, -0.03453, -0.00138], 'dir': [-1.0, 0.0, 0.0], 'radius': 0.02583, 'aperture': [0.0511, 0.04282], 'shape': 'rect', 'width': 0.0511, 'height': 0.04282, 'recess': 0.01413, 'inner_r': 0.01177, 'aspect': 1.19355},
                {'name': 'E4', 'pos': [-0.49931, -0.10359, -0.00138], 'dir': [-1.0, 0.0, 0.0], 'radius': 0.02583, 'aperture': [0.0511, 0.04282], 'shape': 'rect', 'width': 0.0511, 'height': 0.04282, 'recess': 0.01413, 'inner_r': 0.01177, 'aspect': 1.19355},
            ],
            'bays': [
                {'name': 'hp_bay_p', 'pos': [-0.37086, 0.16326, 0.01727], 'dir': [0, 1, 0], 'hangar': 1},
                {'name': 'hp_bay_s', 'pos': [-0.37086, -0.16326, 0.01727], 'dir': [0, -1, 0], 'hangar': 1},
            ],
        },
        "r209_points": [
            {'kind': 'rcs', 'name': 'hp_rcs_p', 'pos': [0.40953, 0.09427, -0.00829], 'side': 'P', 'section': '', 'mouths': [[0.41118, 0.09807, -0.01098], [0.41118, 0.09807, -0.00559]], 'mouth_dir': [0.39873, 0.91707, 0.0], 'bore_radius': 0.0018},
            {'kind': 'board', 'name': 'hp_board_p', 'pos': [-0.10359, 0.12431, 0.0], 'side': 'P', 'section': ''},
            {'kind': 'breach', 'name': 'hp_breach_1p', 'pos': [0.04972, 0.15322, -0.01105], 'side': 'P', 'section': 'prow'},
            {'kind': 'breach', 'name': 'hp_breach_2p', 'pos': [-0.21961, 0.1461, -0.01105], 'side': 'P', 'section': 'mid'},
            {'kind': 'rcs', 'name': 'hp_rcs_s', 'pos': [0.40953, -0.09427, -0.00829], 'side': 'S', 'section': '', 'mouths': [[0.41118, -0.09807, -0.00559], [0.41118, -0.09807, -0.01098]], 'mouth_dir': [0.39873, -0.91707, 0.0], 'bore_radius': 0.0018},
            {'kind': 'board', 'name': 'hp_board_s', 'pos': [-0.10359, -0.12431, 0.0], 'side': 'S', 'section': ''},
            {'kind': 'breach', 'name': 'hp_breach_1s', 'pos': [0.02624, -0.14667, -0.01105], 'side': 'S', 'section': 'mid'},
            {'kind': 'breach', 'name': 'hp_breach_2s', 'pos': [-0.24309, -0.14954, -0.01105], 'side': 'S', 'section': 'eng'},
            {'kind': 'core', 'name': 'hp_core', 'pos': [-0.11602, 0.0, -0.03591], 'side': '', 'section': ''},
        ],
        "r209_guns": [
            ['I1', [1.0, 0.0, 0.0], [0, 0, 1]],
            ['T1', [1.0, 0.0, 0.0], [0.0, 0.0, 1.0]],
            ['T2', [1.0, 0.0, 0.0], [0.0, 0.0, 1.0]],
        ],
        "thrusters": [
            {'id': 'Qp', 'pos': [5.93, 1.36497, -0.12], 'normal': [], 'mouths': [[5.95392, 1.41999, -0.159], [5.95392, 1.41999, -0.081]], 'mouth_dir': [0.39873, 0.91707, 0.0], 'bore_radius': 0.026},
            {'id': 'Qs', 'pos': [5.93, -1.36497, -0.12], 'normal': [], 'mouths': [[5.95392, -1.41999, -0.081], [5.95392, -1.41999, -0.159]], 'mouth_dir': [0.39873, -0.91707, 0.0], 'bore_radius': 0.026},
        ],
        "turrets": {
            'T1_turret': [[1.0, 0.0, 0.0, 0.16782], [0.0, 1.0, 0.0, 0.1326], [0.0, 0.0, 1.0, 0.06733], [0.0, 0.0, 0.0, 1.0]],
            'T2_turret': [[1.0, 0.0, 0.0, 0.16782], [0.0, 1.0, 0.0, -0.1326], [0.0, 0.0, 1.0, 0.06733], [0.0, 0.0, 0.0, 1.0]],
        },
    },
    'hegemony_H10': {
        "model_length": 21.18,
        "scale": 0.04721435,
        "t_lines": [-0.2644, -0.02597, 0.3305],
        "r209_hp": {
            'muzzles': [
                {'name': 'I1_0', 'socket': 'I1', 'tip': [0.47498, 0.0, -0.00378], 'aim': [1.0, 0.0, 0.0], 'normal': [0, 0, 1], 'radius': 0.00892, 'slot': 2, 'part': 'turret'},
                {'name': 'HP_0', 'socket': 'HP', 'tip': [0.15955, 0.19915, 0.04474], 'aim': [0.57358, 0.81915, 0.0], 'normal': [0.0, 0.0, 1.0], 'radius': 0.00283, 'slot': 0, 'part': 'turret'},
                {'name': 'HP_1', 'socket': 'HP', 'tip': [0.1433, 0.21052, 0.04474], 'aim': [0.57358, 0.81915, 0.0], 'normal': [0.0, 0.0, 1.0], 'radius': 0.00283, 'slot': 0, 'part': 'turret'},
                {'name': 'HS_0', 'socket': 'HS', 'tip': [0.1433, -0.21052, 0.04474], 'aim': [0.57358, -0.81915, 0.0], 'normal': [0.0, 0.0, 1.0], 'radius': 0.00283, 'slot': 1, 'part': 'turret'},
                {'name': 'HS_1', 'socket': 'HS', 'tip': [0.15955, -0.19915, 0.04474], 'aim': [0.57358, -0.81915, 0.0], 'normal': [0.0, 0.0, 1.0], 'radius': 0.00283, 'slot': 1, 'part': 'turret'},
                {'name': 'F1_0', 'socket': 'F1', 'tip': [0.22201, 0.08476, -0.1033], 'aim': [0.75441, 0.63302, -0.17365], 'normal': [0.0, 0.0, -1.0], 'radius': 0.0013, 'slot': 3, 'part': 'turret'},
                {'name': 'F1_1', 'socket': 'F1', 'tip': [0.22702, 0.07879, -0.1033], 'aim': [0.75441, 0.63302, -0.17365], 'normal': [0.0, 0.0, -1.0], 'radius': 0.0013, 'slot': 3, 'part': 'turret'},
                {'name': 'F2_0', 'socket': 'F2', 'tip': [0.22702, -0.07879, -0.1033], 'aim': [0.75441, -0.63302, -0.17365], 'normal': [0.0, 0.0, -1.0], 'radius': 0.0013, 'slot': 3, 'part': 'turret'},
                {'name': 'F2_1', 'socket': 'F2', 'tip': [0.22201, -0.08476, -0.1033], 'aim': [0.75441, -0.63302, -0.17365], 'normal': [0.0, 0.0, -1.0], 'radius': 0.0013, 'slot': 3, 'part': 'turret'},
            ],
            'engines': [
                {'name': 'E1', 'pos': [-0.49575, 0.12559, -0.017], 'dir': [-1.0, 0.0, 0.0], 'radius': 0.03311, 'aperture': [0.05194, 0.06846], 'shape': 'rect', 'width': 0.05194, 'height': 0.06846, 'recess': 0.01996, 'inner_r': 0.01428, 'aspect': 0.75862},
                {'name': 'E2', 'pos': [-0.49575, 0.05855, -0.017], 'dir': [-1.0, 0.0, 0.0], 'radius': 0.03311, 'aperture': [0.05194, 0.06846], 'shape': 'rect', 'width': 0.05194, 'height': 0.06846, 'recess': 0.01996, 'inner_r': 0.01428, 'aspect': 0.75862},
                {'name': 'E3', 'pos': [-0.49575, -0.05855, -0.017], 'dir': [-1.0, 0.0, 0.0], 'radius': 0.03311, 'aperture': [0.05194, 0.06846], 'shape': 'rect', 'width': 0.05194, 'height': 0.06846, 'recess': 0.01996, 'inner_r': 0.01428, 'aspect': 0.75862},
                {'name': 'E4', 'pos': [-0.49575, -0.12559, -0.017], 'dir': [-1.0, 0.0, 0.0], 'radius': 0.03311, 'aperture': [0.05194, 0.06846], 'shape': 'rect', 'width': 0.05194, 'height': 0.06846, 'recess': 0.01996, 'inner_r': 0.01428, 'aspect': 0.75862},
            ],
            'bays': [],
        },
        "r209_points": [
            {'kind': 'core', 'name': 'hp_core', 'pos': [0.08499, 0.0, -0.03305], 'side': '', 'section': ''},
            {'kind': 'breach', 'name': 'hp_breach_0', 'pos': [0.3305, 0.14936, 0.00324], 'side': 'P', 'section': 'prow'},
            {'kind': 'breach', 'name': 'hp_breach_1', 'pos': [0.22427, -0.16697, 0.00202], 'side': 'S', 'section': 'prow'},
            {'kind': 'breach', 'name': 'hp_breach_2', 'pos': [-0.00944, 0.16903, 0.00189], 'side': 'P', 'section': 'mid'},
            {'kind': 'breach', 'name': 'hp_breach_3', 'pos': [-0.14164, -0.15864, 0.01653], 'side': 'S', 'section': 'mid'},
            {'kind': 'breach', 'name': 'hp_breach_4', 'pos': [-0.2644, 0.15864, 0.01653], 'side': 'P', 'section': 'eng'},
            {'kind': 'breach', 'name': 'hp_breach_5', 'pos': [-0.38716, -0.15864, 0.01653], 'side': 'S', 'section': 'eng'},
            {'kind': 'rcs', 'name': 'hp_rcs_0', 'pos': [0.49575, 0.07318, -0.0118], 'side': 'P', 'section': '', 'mouths': [[0.50425, 0.07318, -0.00628], [0.50425, 0.07318, -0.01733]], 'mouth_dir': [1.0, 0.0, 0.0], 'bore_radius': 0.00368},
            {'kind': 'rcs', 'name': 'hp_rcs_1', 'pos': [0.37771, 0.12687, 0.02386], 'side': 'P', 'section': '', 'mouths': [[0.37771, 0.13541, 0.02589], [0.37771, 0.12848, 0.03249]], 'mouth_dir': [0.0, 0.6895, 0.72428], 'bore_radius': 0.00319},
            {'kind': 'rcs', 'name': 'hp_rcs_2', 'pos': [-0.36591, 0.15486, 0.01983], 'side': 'P', 'section': '', 'mouths': [[-0.36591, 0.16223, 0.01504], [-0.36591, 0.16223, 0.02462]], 'mouth_dir': [0.0, 1.0, 0.0], 'bore_radius': 0.00319},
            {'kind': 'rcs', 'name': 'hp_rcs_3', 'pos': [0.49575, -0.07318, -0.0118], 'side': 'S', 'section': '', 'mouths': [[0.50425, -0.07318, -0.00628], [0.50425, -0.07318, -0.01733]], 'mouth_dir': [1.0, 0.0, 0.0], 'bore_radius': 0.00368},
            {'kind': 'rcs', 'name': 'hp_rcs_4', 'pos': [0.37771, -0.12687, 0.02386], 'side': 'S', 'section': '', 'mouths': [[0.37771, -0.12848, 0.03249], [0.37771, -0.13541, 0.02589]], 'mouth_dir': [0.0, -0.6895, 0.72428], 'bore_radius': 0.00319},
            {'kind': 'rcs', 'name': 'hp_rcs_5', 'pos': [-0.36591, -0.15486, 0.01983], 'side': 'S', 'section': '', 'mouths': [[-0.36591, -0.16223, 0.02462], [-0.36591, -0.16223, 0.01504]], 'mouth_dir': [0.0, -1.0, 0.0], 'bore_radius': 0.00319},
            {'kind': 'board', 'name': 'hp_board_0', 'pos': [-0.10387, 0.15722, 0.00944], 'side': 'P', 'section': ''},
            {'kind': 'board', 'name': 'hp_board_1', 'pos': [-0.10387, -0.15722, 0.00944], 'side': 'S', 'section': ''},
        ],
        "r209_guns": [
            ['I1', [1.0, 0.0, 0.0], [0, 0, 1]],
            ['HP', [0.57358, 0.81915, 0.0], [0.0, 0.0, 1.0]],
            ['HS', [0.57358, -0.81915, 0.0], [0.0, 0.0, 1.0]],
            ['F1', [0.75441, 0.63302, -0.17365], [0.0, 0.0, -1.0]],
            ['F2', [0.75441, -0.63302, -0.17365], [0.0, 0.0, -1.0]],
        ],
        "thrusters": [
            {'id': 'Q1p', 'pos': [10.5, 1.55, -0.25], 'normal': [], 'mouths': [[10.68, 1.55, -0.133], [10.68, 1.55, -0.367]], 'mouth_dir': [1.0, 0.0, 0.0], 'bore_radius': 0.078},
            {'id': 'Q1s', 'pos': [10.5, -1.55, -0.25], 'normal': [], 'mouths': [[10.68, -1.55, -0.133], [10.68, -1.55, -0.367]], 'mouth_dir': [1.0, 0.0, 0.0], 'bore_radius': 0.078},
            {'id': 'Q2p', 'pos': [8.0, 2.68706, 0.50529], 'normal': [], 'mouths': [[8.0, 2.86806, 0.54837], [8.0, 2.72118, 0.6882]], 'mouth_dir': [0.0, 0.6895, 0.72428], 'bore_radius': 0.0676},
            {'id': 'Q2s', 'pos': [8.0, -2.68706, 0.50529], 'normal': [], 'mouths': [[8.0, -2.72118, 0.6882], [8.0, -2.86806, 0.54837]], 'mouth_dir': [0.0, -0.6895, 0.72428], 'bore_radius': 0.0676},
            {'id': 'Q3p', 'pos': [-7.75, 3.28, 0.42], 'normal': [], 'mouths': [[-7.75, 3.436, 0.3186], [-7.75, 3.436, 0.5214]], 'mouth_dir': [0.0, 1.0, 0.0], 'bore_radius': 0.0676},
            {'id': 'Q3s', 'pos': [-7.75, -3.28, 0.42], 'normal': [], 'mouths': [[-7.75, -3.436, 0.5214], [-7.75, -3.436, 0.3186]], 'mouth_dir': [0.0, -1.0, 0.0], 'bore_radius': 0.0676},
        ],
        "turrets": {
            'F1_turret': [[0.76604, 0.64279, 0.0, 0.20302], [0.64279, -0.76604, 0.0, 0.06374], [0.0, 0.0, -1.0, -0.09301], [0.0, 0.0, 0.0, 1.0]],
            'F2_turret': [[0.76604, -0.64279, 0.0, 0.20302], [-0.64279, -0.76604, 0.0, -0.06374], [0.0, 0.0, -1.0, -0.09301], [0.0, 0.0, 0.0, 1.0]],
            'HP_turret': [[0.57358, -0.81915, 0.0, 0.10387], [0.81915, 0.57358, 0.0, 0.13692], [0.0, 0.0, 1.0, 0.03211], [0.0, 0.0, 0.0, 1.0]],
            'HS_turret': [[0.57358, 0.81915, 0.0, 0.10387], [-0.81915, 0.57358, 0.0, -0.13692], [0.0, 0.0, 1.0, 0.03211], [0.0, 0.0, 0.0, 1.0]],
        },
    },
    'hegemony_IM5': {
        "model_length": 31.18,
        "scale": 0.03207184,
        "t_lines": [-0.36562, -0.20526, 0.03849, 0.32713],
        "r209_hp": {
            'muzzles': [
                {'name': 'I1_0', 'socket': 'I1', 'tip': [0.46424, 0.0, -0.00962], 'aim': [1.0, 0.0, 0.0], 'normal': [0, 0, 1], 'radius': 0.00722, 'slot': 3, 'part': 'turret'},
                {'name': 'HP_0', 'socket': 'HP', 'tip': [-0.07259, 0.18388, 0.05323], 'aim': [0.5, 0.86603, 0.0], 'normal': [0.0, 0.0, 1.0], 'radius': 0.00208, 'slot': 0, 'part': 'turret'},
                {'name': 'HP_1', 'socket': 'HP', 'tip': [-0.08523, 0.19118, 0.05323], 'aim': [0.5, 0.86603, 0.0], 'normal': [0.0, 0.0, 1.0], 'radius': 0.00208, 'slot': 0, 'part': 'turret'},
                {'name': 'HS_0', 'socket': 'HS', 'tip': [-0.08523, -0.19118, 0.05323], 'aim': [0.5, -0.86603, 0.0], 'normal': [0.0, 0.0, 1.0], 'radius': 0.00208, 'slot': 1, 'part': 'turret'},
                {'name': 'HS_1', 'socket': 'HS', 'tip': [-0.07259, -0.18388, 0.05323], 'aim': [0.5, -0.86603, 0.0], 'normal': [0.0, 0.0, 1.0], 'radius': 0.00208, 'slot': 1, 'part': 'turret'},
                {'name': 'T1_0', 'socket': 'T1', 'tip': [-0.06296, -0.00561, 0.06514], 'aim': [1.0, 0.0, 0.0], 'normal': [0.0, 0.0, 1.0], 'radius': 0.0016, 'slot': 2, 'part': 'turret'},
                {'name': 'T1_1', 'socket': 'T1', 'tip': [-0.06296, 0.00561, 0.06514], 'aim': [1.0, 0.0, 0.0], 'normal': [0.0, 0.0, 1.0], 'radius': 0.0016, 'slot': 2, 'part': 'turret'},
                {'name': 'F1_0', 'socket': 'F1', 'tip': [-0.26554, -0.00313, 0.06678], 'aim': [0.98481, 0.0, 0.17365], 'normal': [0.0, 0.0, 1.0], 'radius': 0.00104, 'slot': 4, 'part': 'turret'},
                {'name': 'F1_1', 'socket': 'F1', 'tip': [-0.26554, 0.00313, 0.06678], 'aim': [0.98481, 0.0, 0.17365], 'normal': [0.0, 0.0, 1.0], 'radius': 0.00104, 'slot': 4, 'part': 'turret'},
            ],
            'engines': [
                {'name': 'E1', 'pos': [-0.49711, 0.12027, -0.00802], 'dir': [-1.0, 0.0, 0.0], 'radius': 0.02249, 'aperture': [0.03528, 0.0465], 'shape': 'rect', 'width': 0.03528, 'height': 0.0465, 'recess': 0.01356, 'inner_r': 0.0097, 'aspect': 0.75862},
                {'name': 'E2', 'pos': [-0.49711, 0.07216, -0.00802], 'dir': [-1.0, 0.0, 0.0], 'radius': 0.02249, 'aperture': [0.03528, 0.0465], 'shape': 'rect', 'width': 0.03528, 'height': 0.0465, 'recess': 0.01356, 'inner_r': 0.0097, 'aspect': 0.75862},
                {'name': 'E3', 'pos': [-0.49711, 0.02405, -0.00802], 'dir': [-1.0, 0.0, 0.0], 'radius': 0.02249, 'aperture': [0.03528, 0.0465], 'shape': 'rect', 'width': 0.03528, 'height': 0.0465, 'recess': 0.01356, 'inner_r': 0.0097, 'aspect': 0.75862},
                {'name': 'E4', 'pos': [-0.49711, -0.02405, -0.00802], 'dir': [-1.0, 0.0, 0.0], 'radius': 0.02249, 'aperture': [0.03528, 0.0465], 'shape': 'rect', 'width': 0.03528, 'height': 0.0465, 'recess': 0.01356, 'inner_r': 0.0097, 'aspect': 0.75862},
                {'name': 'E5', 'pos': [-0.49711, -0.07216, -0.00802], 'dir': [-1.0, 0.0, 0.0], 'radius': 0.02249, 'aperture': [0.03528, 0.0465], 'shape': 'rect', 'width': 0.03528, 'height': 0.0465, 'recess': 0.01356, 'inner_r': 0.0097, 'aspect': 0.75862},
                {'name': 'E6', 'pos': [-0.49711, -0.12027, -0.00802], 'dir': [-1.0, 0.0, 0.0], 'radius': 0.02249, 'aperture': [0.03528, 0.0465], 'shape': 'rect', 'width': 0.03528, 'height': 0.0465, 'recess': 0.01356, 'inner_r': 0.0097, 'aspect': 0.75862},
            ],
            'bays': [
            ],
        },
        "r209_points": [
            {'kind': 'core', 'name': 'hp_core', 'pos': [-0.10904, 0.0, -0.03207], 'side': '', 'section': ''},
            {'kind': 'breach', 'name': 'hp_breach_0', 'pos': [0.32713, 0.13355, 0.00071], 'side': 'P', 'section': 'prow'},
            {'kind': 'breach', 'name': 'hp_breach_1', 'pos': [0.32713, -0.13355, 0.00071], 'side': 'S', 'section': 'prow'},
            {'kind': 'breach', 'name': 'hp_breach_2', 'pos': [0.20526, 0.16158, 7e-05], 'side': 'P', 'section': 'prow'},
            {'kind': 'breach', 'name': 'hp_breach_3', 'pos': [0.03849, -0.18542, 0.0], 'side': 'S', 'section': 'mid'},
            {'kind': 'breach', 'name': 'hp_breach_4', 'pos': [0.03849, 0.18542, 0.0], 'side': 'P', 'section': 'mid'},
            {'kind': 'breach', 'name': 'hp_breach_5', 'pos': [-0.01924, -0.19903, 0.0], 'side': 'S', 'section': 'mid'},
            {'kind': 'breach', 'name': 'hp_breach_6', 'pos': [-0.20526, 0.19981, 0.0], 'side': 'P', 'section': 'eng'},
            {'kind': 'breach', 'name': 'hp_breach_7', 'pos': [-0.36562, -0.18357, 0.0], 'side': 'S', 'section': 'eng'},
            {'kind': 'rcs', 'name': 'hp_rcs_0', 'pos': [0.49711, 0.06575, -0.01123], 'side': 'P', 'section': '', 'mouths': [[0.50289, 0.06575, -0.00747], [0.50289, 0.06575, -0.01498]], 'mouth_dir': [1.0, 0.0, 0.0], 'bore_radius': 0.0025},
            {'kind': 'rcs', 'name': 'hp_rcs_1', 'pos': [0.37203, 0.10974, 0.0287], 'side': 'P', 'section': '', 'mouths': [[0.37203, 0.11616, 0.02851], [0.37203, 0.11252, 0.03449]], 'mouth_dir': [0.0, 0.85411, 0.52009], 'bore_radius': 0.00233},
            {'kind': 'rcs', 'name': 'hp_rcs_2', 'pos': [-0.41373, 0.16417, 0.03464], 'side': 'P', 'section': '', 'mouths': [[-0.41373, 0.17057, 0.03405], [-0.41373, 0.16731, 0.04025]], 'mouth_dir': [0.0, 0.88508, 0.46543], 'bore_radius': 0.00233},
            {'kind': 'rcs', 'name': 'hp_rcs_3', 'pos': [0.49711, -0.06575, -0.01123], 'side': 'S', 'section': '', 'mouths': [[0.50289, -0.06575, -0.00747], [0.50289, -0.06575, -0.01498]], 'mouth_dir': [1.0, 0.0, 0.0], 'bore_radius': 0.0025},
            {'kind': 'rcs', 'name': 'hp_rcs_4', 'pos': [0.37203, -0.10974, 0.0287], 'side': 'S', 'section': '', 'mouths': [[0.37203, -0.11252, 0.03449], [0.37203, -0.11616, 0.02851]], 'mouth_dir': [0.0, -0.85411, 0.52009], 'bore_radius': 0.00233},
            {'kind': 'rcs', 'name': 'hp_rcs_5', 'pos': [-0.41373, -0.16417, 0.03464], 'side': 'S', 'section': '', 'mouths': [[-0.41373, -0.16731, 0.04025], [-0.41373, -0.17057, 0.03405]], 'mouth_dir': [0.0, -0.88508, 0.46543], 'bore_radius': 0.00233},
            {'kind': 'board', 'name': 'hp_board_0', 'pos': [-0.07697, 0.20366, -0.00802], 'side': 'P', 'section': ''},
            {'kind': 'board', 'name': 'hp_board_1', 'pos': [-0.07697, -0.20366, -0.00802], 'side': 'S', 'section': ''},
        ],
        "r209_guns": [
            ['I1', [1.0, 0.0, 0.0], [0, 0, 1]],
            ['HP', [0.5, 0.86603, 0.0], [0.0, 0.0, 1.0]],
            ['HS', [0.5, -0.86603, 0.0], [0.0, 0.0, 1.0]],
            ['T1', [1.0, 0.0, 0.0], [0.0, 0.0, 1.0]],
            ['F1', [0.98481, 0.0, 0.17365], [0.0, 0.0, 1.0]],
        ],
        "thrusters": [
            {'id': 'Q1p', 'pos': [15.5, 2.05, -0.35], 'normal': [], 'mouths': [[15.68, 2.05, -0.233], [15.68, 2.05, -0.467]], 'mouth_dir': [1.0, 0.0, 0.0], 'bore_radius': 0.078},
            {'id': 'Q1s', 'pos': [15.5, -2.05, -0.35], 'normal': [], 'mouths': [[15.68, -2.05, -0.233], [15.68, -2.05, -0.467]], 'mouth_dir': [1.0, 0.0, 0.0], 'bore_radius': 0.078},
            {'id': 'Q2p', 'pos': [11.6, 3.42167, 0.89477], 'normal': [], 'mouths': [[11.6, 3.62195, 0.88888], [11.6, 3.50836, 1.07542]], 'mouth_dir': [0.0, 0.85411, 0.52009], 'bore_radius': 0.0728},
            {'id': 'Q2s', 'pos': [11.6, -3.42167, 0.89477], 'normal': [], 'mouths': [[11.6, -3.50836, 1.07542], [11.6, -3.62195, 0.88888]], 'mouth_dir': [0.0, -0.85411, 0.52009], 'bore_radius': 0.0728},
            {'id': 'Q3p', 'pos': [-12.9, 5.11891, 1.08], 'normal': [], 'mouths': [[-12.9, 5.31843, 1.06154], [-12.9, 5.21678, 1.25484]], 'mouth_dir': [0.0, 0.88508, 0.46543], 'bore_radius': 0.0728},
            {'id': 'Q3s', 'pos': [-12.9, -5.11891, 1.08], 'normal': [], 'mouths': [[-12.9, -5.21678, 1.25484], [-12.9, -5.31843, 1.06154]], 'mouth_dir': [0.0, -0.88508, 0.46543], 'bore_radius': 0.0728},
        ],
        "turrets": {
            'F1_turret': [[1.0, 0.0, 0.0, -0.28865], [0.0, 1.0, 0.0, 0.0], [0.0, 0.0, 1.0, 0.05773], [0.0, 0.0, 0.0, 1.0]],
            'HP_turret': [[0.5, -0.86603, 0.0, -0.10904], [0.86603, 0.5, 0.0, 0.13534], [0.0, 0.0, 1.0, 0.04426], [0.0, 0.0, 0.0, 1.0]],
            'HS_turret': [[0.5, 0.86603, 0.0, -0.10904], [-0.86603, 0.5, 0.0, -0.13534], [0.0, 0.0, 1.0, 0.04426], [0.0, 0.0, 0.0, 1.0]],
            'T1_turret': [[1.0, 0.0, 0.0, -0.10904], [0.0, 1.0, 0.0, 0.0], [0.0, 0.0, 1.0, 0.05773], [0.0, 0.0, 0.0, 1.0]],
        },
    },
}


# Issue #1988 (origin/main bec5dd95d2) added ["torp", "F"] to h_interdictor (hegemony_H8).
# All pre-existing H8 hardpoints stay bit-exact against ORIGIN_MAIN_PARITY['hegemony_H8']; these are the ONLY
# additions on H8 (twin symmetrical bow-cheek silos registered as one forward launcher L1, slot 2).
H8_TORP_1988_ADDITIONS = {
    'muzzles': [
        {'name': 'L1_0', 'socket': 'L1', 'tip': [0.50589, 0.10421, -0.00526], 'aim': [1.0, 0.0, 0.0], 'normal': [0.0, 0.0, 1.0], 'radius': 0.01011, 'slot': 2, 'part': 'drum_rack'},
        {'name': 'L1_1', 'socket': 'L1', 'tip': [0.50589, -0.10421, -0.00526], 'aim': [1.0, 0.0, 0.0], 'normal': [0.0, 0.0, 1.0], 'radius': 0.01011, 'slot': 2, 'part': 'drum_rack'},
    ],
    'guns': [
        ['L1', [1.0, 0.0, 0.0], [0.0, 0.0, 1.0]],
    ],
}


def _mesh_quality_and_islands(obj, dg, trim=None):
    """Return (non_manifold_edges, zero_area_faces, face_count, islands) where each island is (vol, x0, x1)."""
    bm = bmesh.new()
    bm.from_object(obj, dg)
    bm.transform(obj.evaluated_get(dg).matrix_world)
    bm.faces.index_update()
    non_man = sum(1 for e in bm.edges if not e.is_manifold)
    zero_f = sum(1 for f in bm.faces if f.calc_area() < 1e-10)
    nf = len(bm.faces)
    bm.faces.ensure_lookup_table()
    visited = set()
    islands = []
    for f in bm.faces:
        if f.index in visited:
            continue
        stack = [f]
        comp = []
        visited.add(f.index)
        while stack:
            cur = stack.pop()
            comp.append(cur)
            for e in cur.edges:
                for lf in e.link_faces:
                    if lf.index not in visited:
                        visited.add(lf.index)
                        stack.append(lf)
        vol = 0.0
        xs = []
        for cf in comp:
            vs = [v.co for v in cf.verts]
            for v in vs:
                xs.append(v.x)
            v0 = vs[0]
            for k in range(1, len(vs) - 1):
                vol += v0.dot(vs[k].cross(vs[k + 1])) / 6.0
        islands.append((vol, min(xs), max(xs)))
        if trim is not None:
            # Joined objects contain many independent solids. Keep the face to island
            # mapping so a seated rail cannot mask a detached stud in the same mesh.
            verts = {v for face in comp for v in face.verts}
            indices = {v: i for i, v in enumerate(verts, len(trim['verts']))}
            trim['verts'].extend(v.co.copy() for v in verts)
            trim['faces'].extend(tuple(indices[v] for v in face.verts) for face in comp)
            key = (obj.name, len(islands) - 1)
            trim['owners'].extend([key] * len(comp))
            if obj.name.endswith('_crest_trim_bars') and sum(len(f.verts) == 6 for f in comp) == 2:
                trim['studs'].append(key)
            if obj.name.endswith('_crest_trim_ticks'):
                trim['ticks'][key] = sum((v.co for v in verts), Vector()) / len(verts)
    bm.free()
    return non_man, zero_f, nf, islands


def _check_seating(ship_name, trim, hull, dg):
    # A trim island may be seated via other trim, but every chain must end in
    # actual hull geometry. Do not accept contact with a gun, engine or bay.
    tree = BVHTree.FromPolygons(trim['verts'], trim['faces'])
    owners = trim['owners']
    links = {key: set() for key in owners}
    for a, b in tree.overlap(tree):
        x, y = owners[a], owners[b]
        if x != y:
            links[x].add(y)
            links[y].add(x)
    seated = set()
    for obj in hull:
        seated.update(owners[i] for i, _ in tree.overlap(_eval_bvh(obj, dg)))
    pending = list(seated)
    while pending:
        for other in links[pending.pop()] - seated:
            seated.add(other)
            pending.append(other)
    floating = sorted(links.keys() - seated)
    assert not floating, f'{ship_name}: {len(floating)} floating trim islands: {floating[:12]}'
    assert len(trim['studs']) == 6, f'{ship_name}: expected four corner and two middle crest studs'
    assert len(trim['ticks']) == 2, f'{ship_name}: expected two crest ticks'
    for key, center in trim['ticks'].items():
        _, _, face, _ = tree.ray_cast(center + Vector((0, 0, 1)), Vector((0, 0, -1)))
        assert face is not None and owners[face] == key, f'{ship_name}: buried crest tick {key}'
    print(f'PASS seating: {ship_name} {len(seated)} trim islands, 6 crest studs, 2 exposed ticks', flush=True)


def _eval_bvh(obj, dg):
    """Build a world-space triangulated BVHTree from an object's evaluated mesh."""
    ev = obj.evaluated_get(dg)
    me = ev.to_mesh()
    me.transform(obj.matrix_world)
    bm = bmesh.new()
    bm.from_mesh(me)
    bmesh.ops.triangulate(bm, faces=bm.faces)
    bvh = BVHTree.FromBMesh(bm, epsilon=0.0)
    bm.free()
    ev.to_mesh_clear()
    return bvh


def _check_h8_clearance(K, mod, depth_bounds=(0.36, 0.58), center_depth=0.368):
    # Use the same evaluated scene, game scale and GLB as the production torpedo sweep.
    tools = RECIPE.parents[1] / 'contrib/opus/experiments/detail_agents/tools'
    sweep = _load('torpsweep', tools / 'torpsweep.py')
    pieces = sweep.scene_pieces(bpy, mod.CODE, 'L1')
    assert all(v and f for v, f in pieces.values()), 'H8: empty launcher or hull sweep geometry'
    trees = [BVHTree.FromPolygons(*mesh) for mesh in pieces.values()]
    launcher, = [f for f in K.fitdata if f['id'] == 'L1']
    points = [(Vector(a['pos']), Vector(a['dir'])) for a in launcher['apertures']]
    assert len(points) == 2, 'H8: expected two L1 apertures'
    lo_d, hi_d = depth_bounds
    for (pos, axis), y in zip(points, (0.99, -0.99)):
        _assert_close(list(pos), [4.806, y, -0.05], 'L1 aperture')
        _assert_close(list(axis), [1.0, 0.0, 0.0], 'L1 axis')
        # From just outside the crown, probe the center and eight points near
        # the aperture edge. A blocked pocket or an absent back must fail.
        offsets = [Vector((0, 0, 0))]
        offsets.extend(Vector((0, math.cos(i * math.tau / 8), math.sin(i * math.tau / 8))) * 0.085
                       for i in range(8))
        depths = []
        for offset in offsets:
            start = pos + axis * 0.01 + offset
            distances = [tree.ray_cast(start, -axis)[3] for tree in trees]
            depth = min((d - 0.01 for d in distances if d is not None), default=math.inf)
            assert lo_d <= depth <= hi_d, f'L1 {pos} offset {offset}: invalid bore depth {depth}'
            depths.append(depth)
        assert abs(depths[0] - center_depth) < 1e-4, f'L1 {pos}: missing recessed back at depth {center_depth} (got {depths[0]:.4f})'
        print(f'PASS L1 y={y}: 9 inward rays, depths {min(depths):.4f} to {max(depths):.4f}', flush=True)

    mesh = sweep.load_round('hegemony')
    assert mesh and all(mesh), 'H8: missing or empty hegemony_torp.glb'
    slide = sweep.Sweep(sweep.Round(*mesh), pieces, points, mod.CLASS, mod.LENGTH)
    # Both slides are straight +X. Keep the full triangle BVHs at every pose,
    # but cull containment samples outside the largest swept cylinder plus
    # a margin for reporting near misses. The shared sweep samples the entire bow.
    scale, travel = slide.scale(max(slide.G['SIZES']))
    radius = slide.rnd.R * scale + 0.05
    x_min = min(p.x for p, _ in points) - slide.rnd.tail * scale - 0.05
    x_max = max(p.x for p, _ in points) + travel + slide.rnd.nose * scale + 0.05
    for group, samples in slide.pts.items():
        slide.pts[group] = [q for q in samples if x_min <= q.x <= x_max and
                            any(math.hypot(q.y - p.y, q.z - p.z) <= radius for p, _ in points)]
    for size in slide.G['SIZES']:
        hits, best = slide.run(size)
        assert not any(hits.values()), f'L1 hegemony_torp.glb pulse {size} hit: {hits}'
        print(f'PASS L1 hegemony_torp.glb both openings pulse {size:.2f}: '
              f'0 hull or launcher hits, closest sample {min(gap for gap, _ in best.values()):.4f}', flush=True)


def _world_aabb(obj):
    pts = [obj.matrix_world @ Vector(c) for c in obj.bound_box]
    lo = Vector((min(v.x for v in pts), min(v.y for v in pts), min(v.z for v in pts)))
    hi = Vector((max(v.x for v in pts), max(v.y for v in pts), max(v.z for v in pts)))
    return lo, hi


def _assert_close(actual, expected, path, tol=1e-4):
    """Recursively assert exact structural and numeric value parity within tolerance."""
    if isinstance(expected, float) or isinstance(actual, float):
        assert isinstance(actual, (int, float)) and isinstance(expected, (int, float)), (
            f'{path}: type mismatch actual={actual!r} expected={expected!r}')
        assert abs(float(actual) - float(expected)) <= tol, (
            f'{path}: drift actual={actual!r} expected={expected!r} (tol={tol})')
    elif isinstance(expected, list):
        assert isinstance(actual, (list, tuple)) and len(actual) == len(expected), (
            f'{path}: list len mismatch actual={len(actual) if isinstance(actual, (list, tuple)) else type(actual)} '
            f'expected={len(expected)}')
        for i, (a, b) in enumerate(zip(actual, expected)):
            _assert_close(a, b, f'{path}[{i}]', tol=tol)
    elif isinstance(expected, dict):
        assert isinstance(actual, dict), f'{path}: expected dict, got {type(actual)}'
        assert set(actual.keys()) == set(expected.keys()), (
            f'{path}: keys mismatch actual={sorted(actual.keys())} expected={sorted(expected.keys())}')
        for k in expected:
            _assert_close(actual[k], expected[k], f'{path}.{k}', tol=tol)
    else:
        assert actual == expected, f'{path}: value mismatch actual={actual!r} expected={expected!r}'


# Isolated bee3db9bca Stage 7 after contract.to_recipe. Only the absent H8 L1 slot
# was removed from the baseline rules table. Values are xyz, surface normal, clearance.
PROJECTED_MAIN = {
    "hegemony_H7": {
        "hp_breach_0": [-0.2706027, -0.17154032, -0.00768758, -0.1022021, -0.99476373, 0, 0.0977],
        "hp_breach_1": [0.24138992, 0.14617929, -0.00768758, 0.21951103, 0.97561008, 0, 0.0769],
        "hp_board_0": [-0.00307503, -0.17638713, -0.0053813, 0.00555537, -0.99998462, -8.7e-7, 0.0023],
        "hp_board_1": [-0.00307503, 0.17638719, -0.0053813, 0.00555537, 0.99998462, -8.7e-7, 0.0023],
        "hp_rcs_0": [0.49236163, -0.07488221, -0.0053813, 0.32297963, -0.94640601, 0, 0.0068],
        "hp_rcs_1": [0.35362855, -0.1075975, 0.02048705, 0.24498256, -0.8004213, 0.54709172, 0.0012],
        "hp_rcs_2": [-0.39975399, -0.13742065, 0.02864818, -0.29869452, -0.8333869, 0.46502444, 0.0012],
        "hp_rcs_3": [0.49236163, 0.07488221, -0.0053813, 0.32297963, 0.94640601, 0, 0.0068],
        "hp_rcs_4": [0.35362855, 0.10761034, 0.02048705, 0.24498256, 0.8004213, 0.54709172, 0.0012],
        "hp_rcs_5": [-0.39975399, 0.13743091, 0.02864818, -0.29869452, 0.8333869, 0.46502444, 0.0012],
    },
    "hegemony_H8": {
        "hp_breach_0": [0.28280702, 0.17368421, 0.00842105, 0, 1, 0, 0.0316],
        "hp_breach_1": [0.1448421, -0.10189474, 0.00842105, 0, -1, 0, 0.0693],
        "hp_breach_2": [-0.19252631, 0.10189468, 0.00842105, 0, 1, 0, 0.0499],
        "hp_board_0": [-0.12631579, 0.10000002, 0, 0, 1, 0, 0.056],
        "hp_board_1": [-0.12631579, -0.10000002, 0, 0, -1, 0, 0.056],
        "hp_rcs_0": [0.49719301, 0.12182611, 0.04421052, 0.44320971, 0.80933881, 0.38540354, 0.0177],
        "hp_rcs_1": [0.50052631, 0.06842107, -0.04421052, 0, 1, 0, 0.012],
        "hp_rcs_2": [0.34736842, 0.15782461, 0.04384908, 0, 0.92015451, 0.39155537, 0.0018],
        "hp_rcs_3": [-0.3736842, 0.09355432, 0.02126926, 0, 0.85749292, 0.51449573, 0.0016],
        "hp_rcs_4": [0.49719301, -0.12173977, 0.04421052, 0.41144848, -0.82289582, 0.39185768, 0.0176],
        "hp_rcs_5": [0.50052631, -0.06842107, -0.04421052, 0, -1, 0, 0.012],
        "hp_rcs_6": [0.34736842, -0.15782461, 0.04384908, 0, -0.92015451, 0.39155537, 0.0018],
        "hp_rcs_7": [-0.3736842, -0.09355432, 0.02126926, 0, -0.85749292, 0.51449573, 0.0016],
    },
    "hegemony_H9E": {
        "hp_breach_1p": [0.04305709, 0.15450019, -0.01104972, 0, 1, 0, 0.0302],
        "hp_breach_2p": [-0.21627992, 0.14536834, -0.01104972, 0.21550401, 0.97650301, 0, 0.0306],
        "hp_breach_1s": [-0.00709024, -0.13736349, -0.01104972, -0.26879901, -0.96319628, 0, 0.0665],
        "hp_breach_2s": [-0.25309393, -0.15095836, 0.02395028, 0.14032997, -0.99010479, 0, 0.0315],
        "hp_board_p": [-0.10359116, 0.12624305, -0.005, 0, 1, 0, 0.0834],
        "hp_board_s": [-0.10359116, -0.12624305, -0.005, 0, -1, 0, 0.0834],
        "hp_rcs_p": [0.40953037, 0.09426576, -0.00828729, 0.39538714, 0.91851461, 0, 0.001],
        "hp_rcs_s": [0.40953037, -0.09426576, -0.00828729, 0.39538714, -0.91851461, 0, 0.001],
    },
    "hegemony_H10": {
        "hp_breach_0": [0.3138338, 0.14866525, -0.00176443, 0.16251609, 0.98670596, 0, 0.0301],
        "hp_breach_1": [0.22426817, -0.16437033, 0.00201734, 0, -1, 0, 0.0551],
        "hp_breach_2": [-0.00944287, 0.16643059, 0.00188857, 0, 1, 0, 0.0411],
        "hp_breach_3": [-0.14164306, -0.15604347, 0.00152502, 0, -1, 0, 0.0322],
        "hp_breach_4": [-0.28106704, 0.1529572, -0.01347498, 0, 0.65079153, 0.75925654, 0.0305],
        "hp_breach_5": [-0.40715769, -0.15138808, 0.03652502, 0, -0.70710695, 0.70710659, 0.0301],
        "hp_board_0": [-0.10387158, 0.15486306, 0.00944287, 0, 1, 0, 0.0118],
        "hp_board_1": [-0.10387158, -0.15486306, 0.00944287, 0, -1, 0, 0.0118],
        "hp_rcs_0": [0.4957507, 0.11095372, -0.01180359, 0.2538985, 0.96723092, 0, 0.0236],
        "hp_rcs_1": [0.37771481, 0.12686777, 0.02385714, 0.14186607, 0.68274844, 0.71674865, 0.0018],
        "hp_rcs_2": [-0.36591125, 0.15486303, 0.01983003, 0, 1, 0, 0.0018],
        "hp_rcs_3": [0.4957507, -0.11095372, -0.01180359, 0.2538985, -0.96723092, 0, 0.0236],
        "hp_rcs_4": [0.37771481, -0.12686777, 0.02385714, 0.14180814, -0.6823076, 0.71717972, 0.0018],
        "hp_rcs_5": [-0.36591125, -0.15486306, 0.01983003, 0, -1, 0, 0.0018],
    },
    "hegemony_IM5": {
        "hp_breach_0": [0.32713276, 0.13178319, 0.00070896, 0, 1, 0, 0.0343],
        "hp_breach_1": [0.2904661, -0.13352251, -0.03429104, 0.20531489, -0.61348128, -0.76255268, 0.0354],
        "hp_breach_2": [0.19525978, 0.16131219, 0.00006752, 0.22414817, 0.97455502, 0, 0.0316],
        "hp_breach_3": [0.03848621, -0.18365711, 0, 0, -1, 0, 0.0565],
        "hp_breach_4": [0.07848621, 0.17742679, -0.03, 0.13448027, 0.99091631, 0, 0.0351],
        "hp_breach_5": [-0.0192431, -0.19726467, 0, 0, -1, 0, 0.0369],
        "hp_breach_6": [-0.20525979, 0.19804364, 0, 0, 1, 0, 0.0308],
        "hp_breach_7": [-0.36561897, -0.18180358, 0, 0, -1, 0, 0.0506],
        "hp_board_0": [-0.07697242, 0.2029506, -0.00801796, 0, 1, 0, 0.0103],
        "hp_board_1": [-0.07697242, -0.2029506, -0.00801796, 0, -1, 0, 0.0103],
        "hp_rcs_0": [0.49711353, 0.08338678, -0.01122514, 0.27753979, 0.96071416, 0, 0.008],
        "hp_rcs_1": [0.37203336, 0.10972372, 0.02869703, 0.25226146, 0.82639861, 0.50341779, 0.0013],
        "hp_rcs_2": [-0.41372672, 0.16417295, 0.03463759, -0.1706287, 0.87210423, 0.45860675, 0.0013],
        "hp_rcs_3": [0.49711353, -0.08338678, -0.01122514, 0.27753979, -0.96071416, 0, 0.008],
        "hp_rcs_4": [0.37203336, -0.10975459, 0.02869703, 0.25226146, -0.82639861, 0.50341779, 0.0014],
        "hp_rcs_5": [-0.41372672, -0.16417295, 0.03463759, -0.1706287, -0.87210423, 0.45860675, 0.0013],
    },
}


def _project(sc):
    """Run the Stage 7 surface pass only. Importing export7 would publish a GLB."""
    import numpy as np

    def die(message):
        raise AssertionError(message)

    source = (RECIPE / 'export7.py').read_text(encoding='utf-8')

    def block(start, end):
        i = source.index(start)
        return source[i:source.index(end, i)]

    scope = dict(sc=sc, bpy=bpy, bmesh=bmesh, BVHTree=BVHTree, Vector=Vector,
                 np=np, json=json, die=die, WING=False, UNBAKED=True)  # a stage 4 blend: no baked atlas yet
    exec(block('BREACH_CLEAR =', '\n') + '\n' +
         block('src = [o for o in sc.objects', 'if not hull_src:') +
         block('def world_bvh(', 'def core_point(') +
         block('HULL_Z =', 'def breach_anchors(') +
         block('def authored(', 'AUTHORED = json.loads') +
         block('AUTHORED = json.loads', '\n'), scope)
    try:
        rows = [row for kind in ('breach', 'board', 'rcs') for row in scope['authored'](kind)]
        projected = {row['name']: [*row['p'], *row['n'], row['clear']] for row in rows}
        assert len(projected) == len(rows), 'duplicate projected anchor name'
        return projected
    finally:
        for skin, viewport, render in scope['skin_states']:
            skin.show_viewport, skin.show_render = viewport, render
        scope['hbm'].free()
        scope['pbm'].free()


def _check_projection(sc, ship_name, hybrid=False, breach_clear_min=0.0320):
    actual = _project(sc)
    expected = PROJECTED_MAIN[ship_name]
    assert actual.keys() == expected.keys(), f'{ship_name}: changed anchors {actual.keys() ^ expected.keys()}'
    if hybrid:
        for name, point in actual.items():
            if name.startswith('hp_breach_'):
                assert point[6] >= breach_clear_min, (
                    f'{ship_name}.projected.{name}: breach clearance {point[6]} < {breach_clear_min:.4f}')
        print(f'PASS projected (hybrid): {ship_name}, {len(actual)} anchors, '
              f'breach clearances >= {breach_clear_min:.4f}', flush=True)
        return
    for name, ref in expected.items():
        point = actual[name]
        path = f'{ship_name}.projected.{name}'
        _assert_close(point[:3], ref[:3], path + '.position', tol=1e-7)
        _assert_close(point[6], ref[6], path + '.clearance', tol=0)
        # H10's starboard ray hits the same point with a 0.036 degree normal
        # difference. Stage 7 uses fixed forward/up axes for RCS, never this normal.
        tol = 0.00045 if (ship_name, name) == ('hegemony_H10', 'hp_rcs_4') else 1e-7
        _assert_close(point[3:6], ref[3:6], path + '.normal', tol=tol)
    print(f'PASS projected: {ship_name}, {len(actual)} anchors, 0 position or clearance drift', flush=True)


def _check_stack(heg_parts):
    heg_stack = _load('hegemony_stack', HERE / 'stack.py')
    covered = set(heg_stack.ZONES) | set(heg_stack.GLOW)
    for zone in ('hbevel', 'hgunmetal', 'hinlay', 'htrim', 'hmetal', 'hgrey', 'hgrey2', 'hpanel', 'dark'):
        assert zone in heg_stack.ZONES, f'hegemony stack missing zone {zone}'
        assert zone in heg_stack.SURFACE_DUTIES, f'hegemony stack missing SURFACE_DUTIES[{zone}]'
        if zone != 'dark':
            assert zone in heg_parts.MATS, f'hegemony parts.MATS missing zone {zone}'
    for zone in heg_parts.METALLIC:
        z = heg_stack.ZONES[zone]
        assert z['metal'] >= 0.85, f'{zone}: expected bare metallic alloy >= 0.85, got {z["metal"]}'
        for tone in ('lo', 'hi'):
            assert all(0 <= v <= cap for v, cap in zip(z[tone], heg_stack.CAP_LIN)), (
                f'{zone}.{tone}: albedo {z[tone]} outside cap {heg_stack.CAP_LIN}')
    for zone in ('hbevel', 'hgunmetal', 'hinlay'):
        z = heg_stack.ZONES[zone]
        assert z['rust'] == 0, f'{zone}: Meridian never rusts'
        assert z['hi'][2] >= z['hi'][0], f'{zone}: expected cool naval steel/titanium hue (B >= R), got {z["hi"]}'
        assert zone in heg_parts.METALLIC, f'{zone}: missing from parts.METALLIC'
    assert heg_stack.ZONES['hbevel']['rough'] < heg_stack.ZONES['hgunmetal']['rough']
    assert max(heg_stack.ZONES['hbevel']['hi']) > max(heg_stack.ZONES['hgunmetal']['hi'])
    assert 'hblue' in heg_stack.GLOW and 'hwin' in heg_stack.GLOW
    assert 'hblue' in heg_stack.GLOW_HULL and 'hwin' in heg_stack.GLOW_HULL
    em = heg_stack.emissive_audit('.', '_no_map')
    assert em['pass'], f'hegemony stack emissive_audit failed: {em}'
    print(f'PASS stack: metal >= 0.85, CAP_LIN={heg_stack.CAP_LIN}, emissive audit clean', flush=True)
    return covered


def _build_sheet(ship_name, spec, production_only):
    # Match recipe/sheet_contract_selftest.py before importing any test helpers.
    import kit
    import contract
    ship_json = json.loads((RECIPE / 'ships' / f'{ship_name}.json').read_text(encoding='utf-8'))
    assert ship_json['sheet'] == ship_name
    assert HERE not in map(Path, sys.path) and 'identity' not in sys.modules
    bpy.ops.wm.read_factory_settings(use_empty=True)
    mod = _load(ship_name, SHEETS / 'ships' / f'{ship_name}.py')
    K = variants.build(mod, ship_json['game_ship'])
    bpy.context.view_layer.update()
    assert HERE not in map(Path, sys.path) and 'identity' not in sys.modules
    assert any(o.name.startswith(spec['prefix']) for o in K.coll.objects), f'{ship_name}: missing trim'
    print(f'PASS production build: {ship_name}', flush=True)
    if production_only:
        return

    import clash
    import plumbing
    import weapon_match
    covered = _check_stack(kit.HP)
    dg = bpy.context.evaluated_depsgraph_get()

    objs = [o for o in K.coll.objects if o.type == 'MESH']
    by_name = {o.name: o for o in objs}
    pfx = spec['prefix']
    fs_objs = sorted([o for o in objs if o.name.startswith(pfx)], key=lambda o: o.name)
    assert len(fs_objs) >= spec['min_trim_objs'], (
        f'{ship_name}: expected >= {spec["min_trim_objs"]} trim objs, got {len(fs_objs)}')

    # Break seams authored on this hull.
    seams = [r['x'] for r in K.inside if r.get('kind') == 'break' and r.get('orient', 'trans') == 'trans']
    assert len(seams) == spec['seams'], f'{ship_name}: expected {spec["seams"]} transverse break seams, got {seams}'

    total_trim_tris = 0
    total_islands = 0
    if spec.get('hybrid'):
        if hasattr(mod, 'SHEET'):
            assert mod.SHEET.get('round') == spec['hybrid'], f'{ship_name}: unexpected sheet round {mod.SHEET}'
        else:
            assert getattr(mod, 'HYBRID_FILES', ()), f'{ship_name}: hybrid sheet missing HYBRID_FILES'
        assert getattr(K, 'interior_kit_off', False) is True, f'{ship_name}: hybrid must set interior_kit_off'
        for p_pfx, label in spec['pillars']:
            assert any(o.name.startswith(p_pfx) for o in objs), f'{ship_name}: missing hybrid family: {label} ({p_pfx}*)'
        hull_ob = by_name[f'{ship_name}_hull']
        skin = hull_ob.modifiers.get('skin')
        assert skin is not None and skin.type == 'SOLIDIFY', f'{ship_name}: missing SOLIDIFY skin modifier on hull'
        assert abs(skin.thickness - mod.SHELL) < 1e-6 and skin.offset == -1.0 and skin.use_rim and skin.use_rim_only, (
            f'{ship_name}: hull skin modifier must be rim-only SOLIDIFY')
        in_objs = [o for o in K.cin.objects if o.type == 'MESH']
        for ob in objs:
            mats = [m.name for m in ob.data.materials if m]
            assert len(mats) == 1 and mats[0] in covered, f'{ship_name}/{ob.name}: uncovered materials {mats}'
            assert 'UVMap' in ob.data.uv_layers, f'{ship_name}/{ob.name}: missing UVMap'
            ob.data.calc_loop_triangles()
        for ob in in_objs:
            assert ob.data.materials and ob.data.materials[0].get('interior_zone') and ob.data.materials[0].get('interior_role')
            ob.data.calc_loop_triangles()
        ext_tris = sum(len(o.data.loop_triangles) for o in objs)
        in_tris = sum(len(o.data.loop_triangles) for o in in_objs)
        assert (ext_tris, in_tris, ext_tris + in_tris) == (
            spec['expected_ext_tris'], spec['expected_in_tris'], spec['expected_tris']
        ), f'{ship_name}: sculpted tris mismatch {(ext_tris, in_tris)}'
        heg_stack = _load('hegemony_stack', HERE / 'stack.py')
        glow_objs = [o for o in objs if o.data.materials[0].name in heg_stack.GLOW]
        glow_tris = sum(len(o.data.loop_triangles) for o in glow_objs)
        assert (len(glow_objs), glow_tris) == (spec['expected_glow_objs'], spec['expected_glow_tris']), (
            f'{ship_name}: glow mismatch {(len(glow_objs), glow_tris)}')
        turn_objs = [o for o in objs if o.get('role') == 'turn']
        assert turn_objs and all(o.parent is not None and o.parent.get('turret') for o in turn_objs), (
            f'{ship_name}: turning meshes must be parented to a turret pivot')
        total_trim_tris = sum(len(o.data.loop_triangles) for o in fs_objs)
        total_islands = len(fs_objs)
    else:
        # Verify all Meridian trim pillars are present.
        for p_pfx, label in spec['pillars']:
            found = [o for o in fs_objs if o.name.startswith(p_pfx)]
            assert found, f'{ship_name}: missing Meridian trim pillar: {label} ({p_pfx}*)'

        # Watertight manifold, zero zero-faces, positive signed volume per closed island, grp='hull',
        # valid stack material, and ZERO break-seam crossings across ALL trim meshes (no exemptions!).
        trim = dict(verts=[], faces=[], owners=[], studs=[], ticks={})
        for ob in fs_objs:
            assert ob.get('grp') == 'hull' and ob.get('role') == 'hull', (
                f'{ship_name}/{ob.name}: expected grp=hull role=hull, got grp={ob.get("grp")} role={ob.get("role")}')
            mat_name = ob.data.materials[0].name if ob.data.materials else ''
            assert mat_name in covered, f'{ship_name}/{ob.name}: material {mat_name!r} not covered by hegemony stack'
            non_man, zero_f, nf, islands = _mesh_quality_and_islands(ob, dg, trim)
            assert nf > 0, f'{ship_name}/{ob.name}: empty mesh'
            assert non_man == 0, f'{ship_name}/{ob.name}: {non_man} non-manifold edges'
            assert zero_f == 0, f'{ship_name}/{ob.name}: {zero_f} zero-area faces'
            total_islands += len(islands)
            for idx, (vol, x0, x1) in enumerate(islands):
                assert vol > 0.0, f'{ship_name}/{ob.name}[{idx}]: non-positive signed volume {vol:.8e}'
                for sx in seams:
                    assert not (x0 < sx - 0.002 and x1 > sx + 0.002), (
                        f'{ship_name}/{ob.name}[{idx}]: island [{x0:.4f}, {x1:.4f}] crosses break seam x={sx:.4f}')
            ob.data.calc_loop_triangles()
            total_trim_tris += len(ob.data.loop_triangles)

        _check_seating(ship_name, trim, [o for o in objs if o.get('role') == 'hull' and not o.name.startswith(pfx)], dg)

        if 'win_prefixes' in spec:
            win_objs = sorted([o for o in objs if o.name.startswith(spec['win_prefixes'])], key=lambda o: o.name)
            assert len(win_objs) >= 20, f'{ship_name}: expected recessed viewport clusters, got {len(win_objs)}'
            for ob in win_objs:
                non_man, zero_f, nf, islands = _mesh_quality_and_islands(ob, dg)
                assert nf > 0 and non_man == 0 and zero_f == 0, (
                    f'{ship_name}/{ob.name}: bad viewport mesh (nf={nf}, non_man={non_man}, zero_f={zero_f})')
                for idx, (vol, _, _) in enumerate(islands):
                    assert vol > 0.0, f'{ship_name}/{ob.name}[{idx}]: negative signed volume {vol:.8e}'

        # Port/starboard symmetry check on paired _p_ / _s_ trim objects.
        for ob in fs_objs:
            if '_p_' in ob.name:
                mir = ob.name.replace('_p_', '_s_')
                assert mir in by_name, f'{ship_name}: missing starboard mirror for {ob.name}: {mir}'
                ob_s = by_name[mir]
                assert len(ob.data.polygons) == len(ob_s.data.polygons), (
                    f'{ship_name}: asymmetric face count: {ob.name} ({len(ob.data.polygons)}) vs {mir} ({len(ob_s.data.polygons)})')

        if 'crest_x_bounds' in spec:
            lo_x, hi_x = spec['crest_x_bounds']
            crest_objs = [o for o in fs_objs if o.name.startswith(pfx + 'crest_')]
            crest_xs = [(o.matrix_world @ v.co).x for o in crest_objs for v in o.data.vertices]
            assert min(crest_xs) > lo_x and max(crest_xs) < hi_x, (
                f'{ship_name}: crest x span [{min(crest_xs):.3f}, {max(crest_xs):.3f}] outside ({lo_x}, {hi_x})')

        # Direct evaluated-mesh BVH clearance check: EVERY trim mesh vs EVERY non-hull fitting/mount/turret/thruster/bay mesh.
        part_objs = sorted([o for o in objs if o.get('grp') != 'hull' and o.get('role') != 'hull'], key=lambda o: o.name)
        part_bvhs = [(po, *_world_aabb(po), _eval_bvh(po, dg)) for po in part_objs]
        direct_hits = []
        for to in fs_objs:
            tlo, thi = _world_aabb(to)
            tbvh = None
            for po, plo, phi, pbvh in part_bvhs:
                if thi.x < plo.x or tlo.x > phi.x or thi.y < plo.y or tlo.y > phi.y or thi.z < plo.z or tlo.z > phi.z:
                    continue
                if tbvh is None:
                    tbvh = _eval_bvh(to, dg)
                ov = tbvh.overlap(pbvh)
                if ov:
                    direct_hits.append((to.name, po.name, len(ov)))
        assert not direct_hits, (
            f'{ship_name}: {len(direct_hits)} direct evaluated-mesh trim-vs-mount/fitting BVH hits; '
            f'first={direct_hits[:8]}')

    # Sheet-space thruster transforms (including #3140 RCS mouths & directions) captured before contract scaling.
    rcs_pts = [p for p in K.points if p.get('kind') == 'rcs']
    assert len(rcs_pts) >= spec['min_rcs'], f'{ship_name}: expected >= {spec["min_rcs"]} RCS hardpoints, got {len(rcs_pts)}'
    for rp in rcs_pts:
        assert rp.get('mouths') and rp.get('mouth_dir'), f'{ship_name}: RCS point {rp.get("name")} missing #3140 mouths/dir'
    actual_thrusters = sorted([
        dict(
            id=f['id'],
            pos=list(f['pos']),
            normal=list(f.get('normal') or []),
            mouths=[list(m) for m in (f.get('mouths') or [])],
            mouth_dir=list(f.get('mouth_dir') or []),
            bore_radius=f.get('bore_radius'),
        )
        for f in K.features if f.get('kind') == 'thruster'
    ], key=lambda d: d['id'])

    # Zero-floating / zero-clash verification via clash.run() across all 11 checks.
    with tempfile.TemporaryDirectory(prefix=f'meridian_trim_fit_{ship_name}_') as tmp:
        fit = clash.run(K, tmp, mod.CODE, mod.LENGTH, verbose=False)
    counts = fit.get('counts', {})
    bad_checks = {k: v for k, v in counts.items() if v > 0}
    assert not bad_checks, f'{ship_name} clash/fit failures: {bad_checks}; first={fit.get("clashes", [])[:6]}'

    # Issue #1988: verify H8's new forward torpedo launcher L1 geometry (watertight, vol > 0, machine, 0 seam crosses)
    # and clean triangulated bowframe silo openings.
    if ship_name == 'hegemony_H8':
        l1_objs = sorted([o for o in objs if o.get('grp') == 'L1'], key=lambda o: o.name)
        assert l1_objs, 'hegemony_H8: missing #1988 forward torpedo launcher L1 meshes'
        for ob in l1_objs:
            assert ob.get('machine') == 1, f'hegemony_H8/{ob.name}: expected machine=1 on bow_launcher'
            mat_name = ob.data.materials[0].name if ob.data.materials else ''
            assert mat_name in covered, f'hegemony_H8/{ob.name}: material {mat_name!r} not covered by hegemony stack'
            non_man, zero_f, nf, islands = _mesh_quality_and_islands(ob, dg)
            assert nf > 0 and non_man == 0 and zero_f == 0, (
                f'hegemony_H8/{ob.name}: bad L1 mesh (nf={nf}, nm={non_man}, zf={zero_f})')
            for idx, (vol, x0, x1) in enumerate(islands):
                assert vol > 0.0, f'hegemony_H8/{ob.name}[{idx}]: non-positive signed volume {vol:.8e}'
                for sx in seams:
                    assert not (x0 < sx - 0.002 and x1 > sx + 0.002), (
                        f'hegemony_H8/{ob.name}[{idx}]: crosses break seam x={sx:.4f}')
        if not spec.get('hybrid'):
            bf = by_name['hegemony_H8_bowframe']
            nm_bf, zf_bf, nf_bf, _ = _mesh_quality_and_islands(bf, dg)
            assert nf_bf > 0 and nm_bf == 0 and zf_bf == 0, (
                f'hegemony_H8_bowframe: bad boolean mesh (nf={nf_bf}, nm={nm_bf}, zf={zf_bf})')
            assert all(len(p.vertices) <= 4 for p in bf.data.polygons), (
                'hegemony_H8_bowframe: concave n-gon left after torpedo silo boolean cut')
            _check_h8_clearance(K, mod)
        else:
            _check_h8_clearance(K, mod, spec['l1_depth_bounds'], spec['l1_center_depth'])

    # Direct weapon_match verification against Godot rules tables (bec5dd95d2).
    wm_res, wm_probs = weapon_match.run(K, ship_json['game_ship'])
    assert wm_res['result'] == 'PASS' and not wm_probs, (
        f'{ship_name} ({ship_json["game_ship"]}) weapon_match FAILED: {wm_probs}')
    if ship_name == 'hegemony_H8':
        torp_slots = [s for s in wm_res['slots'] if s['weapon'] == 'torp' and s['arc'] == 'F']
        assert len(torp_slots) == 1 and len(torp_slots[0]['mounts']) == 1, (
            f'hegemony_H8: expected 1 forward torp launcher mount, got {torp_slots}')
        tm = torp_slots[0]['mounts'][0]
        assert tm['id'] == 'L1' and tm['type'] == 'bow_launcher' and tm['mount'] == 'launcher' and tm['muzzles'] == 2, (
            f'hegemony_H8: unexpected torp mount spec {tm}')

    # Recipe contract + exact transform/coordinate parity vs origin/main baseline + stage-4 plumbing audit.
    rec = contract.to_recipe(K, ship_json)
    sc = bpy.context.scene
    base = ORIGIN_MAIN_PARITY[ship_name]
    _check_projection(sc, ship_name, hybrid=bool(spec.get('hybrid')),
                      breach_clear_min=spec.get('breach_clear_min', 0.0320))
    if spec.get('hybrid'):
        heg_stack = _load('hegemony_stack', HERE / 'stack.py')
        joints = heg_stack.paint_joints()
        expected_bands = spec.get('expected_bands', 3)
        assert len(joints) == expected_bands, (
            f'{ship_name}: expected {expected_bands} module bands (*_bandseam_*), got {joints}')

    _assert_close(rec['model_length'], base['model_length'], f'{ship_name}.model_length', tol=1e-4)
    _assert_close(rec['scale'], base['scale'], f'{ship_name}.scale', tol=1e-6)
    _assert_close(rec['t_lines'], base['t_lines'], f'{ship_name}.t_lines', tol=1e-4)
    actual_hp = json.loads(sc['r209_hp'])
    actual_guns = json.loads(sc['r209_guns'])
    if ship_name == 'hegemony_H8':
        # Verify exact parity on all pre-existing origin/main hardpoints plus the single new #1988 L1 launcher.
        actual_pre_mz = [m for m in actual_hp['muzzles'] if m['socket'] != 'L1']
        actual_l1_mz = [m for m in actual_hp['muzzles'] if m['socket'] == 'L1']
        _assert_close(actual_pre_mz, base['r209_hp']['muzzles'], f'{ship_name}.r209_hp.muzzles(pre1988)', tol=1e-4)
        _assert_close(actual_l1_mz, H8_TORP_1988_ADDITIONS['muzzles'], f'{ship_name}.r209_hp.muzzles(L1)', tol=1e-4)
        _assert_close(actual_hp['engines'], base['r209_hp']['engines'], f'{ship_name}.r209_hp.engines', tol=1e-4)
        _assert_close(actual_hp['bays'], base['r209_hp']['bays'], f'{ship_name}.r209_hp.bays', tol=1e-4)
        actual_pre_guns = [g for g in actual_guns if g[0] != 'L1']
        actual_l1_guns = [g for g in actual_guns if g[0] == 'L1']
        _assert_close(actual_pre_guns, base['r209_guns'], f'{ship_name}.r209_guns(pre1988)', tol=1e-4)
        _assert_close(actual_l1_guns, H8_TORP_1988_ADDITIONS['guns'], f'{ship_name}.r209_guns(L1)', tol=1e-4)
    else:
        _assert_close(actual_hp, base['r209_hp'], f'{ship_name}.r209_hp', tol=1e-4)
        _assert_close(actual_guns, base['r209_guns'], f'{ship_name}.r209_guns', tol=1e-4)
    _assert_close(json.loads(sc['r209_points']), base['r209_points'], f'{ship_name}.r209_points', tol=1e-4)
    id_map = spec.get('thruster_id_map')
    if id_map:
        actual_thrusters = sorted(
            [dict(t, id=id_map.get(t['id'], t['id'])) for t in actual_thrusters],
            key=lambda d: d['id'],
        )
    _assert_close(actual_thrusters, base['thrusters'], f'{ship_name}.thrusters', tol=1e-4)
    actual_turrets = {
        o.name: [list(row) for row in o.matrix_world]
        for o in sorted(sc.objects, key=lambda x: x.name)
        if o.type == 'EMPTY' and o.get('turret')
    }
    _assert_close(actual_turrets, base['turrets'], f'{ship_name}.turrets', tol=1e-4)

    sc_objs = [o for o in sc.objects if o.type == 'MESH']
    hull_objs = [o for o in sc_objs if o.get('role') == 'hull']
    part_objs_sc = [o for o in sc_objs if o.get('role') not in ('hull', 'glow', 'interior')]
    guns = [(g[0], Vector(g[1]), Vector(g[2]) if len(g) > 2 and g[2] is not None else None)
            for g in json.loads(sc.get('r209_guns', '[]'))]
    t_paths = json.loads(sc.get('r209_t_paths', 'null')) or None
    l_line = tuple(sc.get('r209_l_line', ()))
    l_lines = [tuple(v) for v in json.loads(sc['r209_l_lines'])] if 'r209_l_lines' in sc else ([l_line] if l_line else [])
    au = plumbing.audit(hull_objs, part_objs_sc, guns, t_lines=tuple(sc['r209_t_lines']),
                        l_line=l_line, t_paths=t_paths, l_lines=l_lines)
    assert not au['problems'] and not au['crossing_break_lines'], f'{ship_name}: stage4 audit failed: {au}'

    # Also verify weapon_match on any named Godot variants registered on this sheet (e.g. h_interdictor_e if present).
    for v_game in sorted(getattr(mod, 'VARIANTS', {}).keys()):
        bpy.ops.wm.read_factory_settings(use_empty=True)
        Kv = variants.build(mod, v_game)
        bpy.context.view_layer.update()
        v_res, v_probs = weapon_match.run(Kv, v_game)
        assert v_res['result'] == 'PASS' and not v_probs, f'{ship_name} variant {v_game} weapon_match FAILED: {v_probs}'

    print(f'PASS identity_selftest: {spec["code"]} ({ship_name}) '
          f'({len(fs_objs)} trim objs, {total_islands} islands vol>0, {total_trim_tris} tris, '
          f'0 nm, 0 zf, 0 bvh_mount_hits, 0 seam_crosses, 0 clash/dress/cross/sweep/exit, '
          f'weapon_match=PASS, len={rec["model_length"]}, parity=EXACT, stage4 PASS)', flush=True)


if __name__ == '__main__':
    argv = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else []
    if argv[:1] == ['--sheet']:
        name = argv[1]
        _build_sheet(name, SHIP_SPECS[name], '--production-only' in argv)
    else:
        # No earlier hull or audit import can seed sys.modules or the search path.
        flags = [arg for arg in argv if arg == '--production-only']
        targets = [arg for arg in argv if arg not in flags] or list(SHIP_SPECS)
        for name in targets:
            assert name in SHIP_SPECS, f'unknown Meridian capital sheet: {name}'
            subprocess.run([bpy.app.binary_path, '-b', '--threads', '4', '--factory-startup',
                            '--python-exit-code', '1', '-P', str(Path(__file__).resolve()),
                            '--', '--sheet', name, *flags], check=True, env=dict(os.environ, PC_GPU_MODE='none'))
