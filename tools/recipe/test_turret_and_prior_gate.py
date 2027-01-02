"""Unit tests for board_size helpers, weapon_match single-mount gate, turret_scale_gate, and check_export --prior-glb.

Plain Python + numpy (no Blender, no Godot, no GPU, zero external build/godot dependency).
Usage: python tools/recipe/test_turret_and_prior_gate.py
"""
import copy
import datetime
import hashlib
import json
import math
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

import numpy as np

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
BUILD_SHEETS = REPO / 'tools' / 'blender' / 'build_sheets'
SHARED = REPO / 'tools' / 'blender' / 'kits' / 'shared'
for _p in (str(HERE), str(BUILD_SHEETS), str(SHARED)):
    if _p not in sys.path:
        sys.path.insert(0, _p)

import board_size
import check_export as CE
import contract_selftest as CS
import gamedata
import hardpoints as H
import surface_gate as SG
import turret_scale_gate as TSG
import weapon_match as WM

SHIP_C15 = HERE / 'ships' / 'C15s_23.json'


def _write_glb_raw(path, g, blob):
    js = json.dumps(g, separators=(',', ':')).encode('utf-8')
    js += b' ' * (-len(js) % 4)
    blob = bytes(blob) + b'\0' * (-len(blob) % 4)
    total = 12 + 8 + len(js) + 8 + len(blob)
    with open(path, 'wb') as fh:
        fh.write(struct.pack('<4sII', b'glTF', 2, total))
        fh.write(struct.pack('<I4s', len(js), b'JSON'))
        fh.write(js)
        fh.write(struct.pack('<I4s', len(blob), b'BIN\0'))
        fh.write(blob)


def _quat_yaw(yaw_deg, ventral=False):
    """Quaternion whose node -Z points at ship bearing yaw_deg (+X bow, -Z port) and +Y points up (or down if ventral)."""
    rad = math.radians(yaw_deg)
    fwd = [math.cos(rad), 0.0, -math.sin(rad)]
    up = [0.0, -1.0, 0.0] if ventral else [0.0, 1.0, 0.0]
    return CS.quat(fwd, up)


def _make_box_verts(x0, x1, y0, y1, z0, z1):
    verts, faces = CS.box(x0, x1, y0, y1, z0, z1)
    return np.asarray(verts, dtype=np.float32), np.asarray([i for f in faces for i in f], dtype=np.uint16)


def _append_accessor(g, blob, arr, comp_type, acc_type, normalized=False, with_minmax=False):
    raw = np.asarray(arr).tobytes()
    pad = (-len(blob)) % 4
    if pad:
        blob.extend(b'\0' * pad)
    offset = len(blob)
    blob.extend(raw)
    pad2 = (-len(blob)) % 4
    if pad2:
        blob.extend(b'\0' * pad2)
    g['bufferViews'].append(dict(buffer=0, byteOffset=offset, byteLength=len(raw)))
    acc = dict(
        bufferView=len(g['bufferViews']) - 1,
        componentType=comp_type,
        count=len(arr),
        type=acc_type,
    )
    if normalized:
        acc['normalized'] = True
    if with_minmax:
        a = np.asarray(arr, dtype=np.float64)
        acc['min'] = a.min(axis=0).tolist()
        acc['max'] = a.max(axis=0).tolist()
    g['accessors'].append(acc)
    return len(g['accessors']) - 1


def _build_synthetic_turret_glb(
    path,
    *,
    code,
    game_ship,
    hull_box=(-0.5, 0.5, -0.10, 0.10, -0.20, 0.20),
    turrets=(),
    fixed_organs=(),
    weapon_fit_bounds=None,
    fx_extra_box=None,
):
    """Build a minimal standalone GLB for turret_scale_gate / board_size tests."""
    g = dict(
        asset=dict(version='2.0', generator='test_turret_and_prior_gate', extras=dict(game_ship=game_ship)),
        scene=0,
        scenes=[dict(nodes=[0])],
        nodes=[],
        meshes=[],
        materials=[dict(name=code + '_hull'), dict(name=code + '_parts')],
        buffers=[dict(byteLength=0)],
        bufferViews=[],
        accessors=[],
    )
    blob = bytearray()

    def add_mesh(verts, idx, mat=0):
        p_acc = _append_accessor(g, blob, verts, 5126, 'VEC3', with_minmax=True)
        i_acc = _append_accessor(g, blob, idx, 5123, 'SCALAR')
        g['meshes'].append(dict(primitives=[dict(attributes=dict(POSITION=p_acc), indices=i_acc, material=mat)]))
        return len(g['meshes']) - 1

    hv, hi = _make_box_verts(*hull_box)
    root_mesh = add_mesh(hv, hi, mat=0)
    root_extras = {}
    if weapon_fit_bounds is not None:
        root_extras['weapon_fit_bounds'] = list(weapon_fit_bounds)
    g['nodes'].append(dict(name=code, mesh=root_mesh, children=[], extras=root_extras))

    if fx_extra_box is not None:
        fv, fi = _make_box_verts(*fx_extra_box)
        fm = add_mesh(fv, fi, mat=1)
        g['nodes'][0]['children'].append(len(g['nodes']))
        g['nodes'].append(dict(name='fx_shield_aura', mesh=fm))

    for k, spec in enumerate(turrets):
        # Local box spans W along X, H along Y, L along Z (barrel -Z).
        l_u, w_u, h_u = spec['local_LWH']
        tv, ti = _make_box_verts(-w_u * 0.5, w_u * 0.5, 0.0, h_u, -l_u * 0.7, l_u * 0.3)
        t_mesh = add_mesh(tv, ti, mat=1)
        yaw = spec.get('actual_yaw', spec.get('rest_yaw', 0.0))
        ventral = bool(spec.get('ventral', False))
        rot = spec.get('rotation')
        if rot is None:
            rot = _quat_yaw(yaw, ventral=ventral)
        piv_pos = list(spec.get('pos', [0.0, -0.10 if ventral else 0.10, 0.0]))
        ex = dict(
            kind='turret',
            id=spec['socket'],
            socket=spec['socket'],
            slot=spec['slot'],
            weapon=spec['weapon'],
            arc_lo=-180.0,
            arc_hi=180.0,
            rest_pitch=0.0,
        )
        if 'rest_yaw' in spec and spec['rest_yaw'] is not None:
            ex['rest_yaw'] = float(spec['rest_yaw'])
        elif 'rest_yaw' not in spec:
            ex['rest_yaw'] = float(yaw)
        if spec.get('arc') is not None:
            ex['arc'] = spec['arc']
        if spec.get('fixed'):
            ex['fixed'] = True
        if spec.get('skin_bone'):
            ex['skin_bone'] = spec['skin_bone']
        if spec.get('skin_role'):
            ex['skin_role'] = spec['skin_role']

        t_node = dict(name=f'turret_{k}', translation=piv_pos, rotation=rot, children=[], extras=ex)
        if 'scale' in spec:
            t_node['scale'] = list(spec['scale'])
        t_idx = len(g['nodes'])
        g['nodes'][0]['children'].append(t_idx)
        g['nodes'].append(t_node)

        turn_idx = len(g['nodes'])
        t_node['children'].append(turn_idx)
        g['nodes'].append(dict(name=f'turret_{k}_turn', mesh=t_mesh, children=[]))

        # Optional nested barrel descendant under turret_N_turn to verify full descendant traversal.
        if 'extra_descendant_LWH' in spec:
            el, ew, eh = spec['extra_descendant_LWH']
            dv, di = _make_box_verts(-ew * 0.5, ew * 0.5, 0.0, eh, -el, 0.0)
            d_mesh = add_mesh(dv, di, mat=1)
            d_idx = len(g['nodes'])
            g['nodes'][turn_idx]['children'].append(d_idx)
            g['nodes'].append(dict(name=f'turret_{k}_barrel_ext', mesh=d_mesh))

        arc = spec.get('arc', 'T')
        hp_idx = len(g['nodes'])
        t_node['children'].append(hp_idx)
        g['nodes'].append(dict(
            name=f'hp_w{spec["slot"]}_{spec["weapon"]}_{arc}_{k}',
            translation=[0.0, h_u * 0.5, -l_u * 0.7],
            rotation=[0.0, 0.0, 0.0, 1.0],
            extras=dict(
                kind='gun', size='S', arc=arc, arc_deg=135, slot=spec['slot'],
                weapon=spec['weapon'], radius=0.01, socket=spec['socket'], turret=k,
            ),
        ))

    for j, fspec in enumerate(fixed_organs):
        pos = list(fspec.get('pos', [0.0, 0.10, 0.0]))
        rot = fspec.get('rotation', _quat_yaw(fspec.get('yaw', 0.0), ventral=bool(fspec.get('ventral', False))))
        arc = fspec.get('arc', 'T')
        hp_idx = len(g['nodes'])
        g['nodes'][0]['children'].append(hp_idx)
        g['nodes'].append(dict(
            name=f'hp_w{fspec["slot"]}_{fspec["weapon"]}_{arc}_{j}',
            translation=pos,
            rotation=rot,
            extras=dict(
                kind='gun', size='S', arc=arc, arc_deg=135, slot=fspec['slot'],
                weapon=fspec['weapon'], radius=float(fspec.get('radius', 0.015)),
                socket=fspec['socket'],
            ),
        ))
        if 'local_LWH' in fspec:
            ol, ow, oh = fspec['local_LWH']
            ov, oi = _make_box_verts(-ow * 0.5, ow * 0.5, 0.0, oh, -ol * 0.5, ol * 0.5)
            om = add_mesh(ov, oi, mat=1)
            g['nodes'][0]['children'].append(len(g['nodes']))
            g['nodes'].append(dict(
                name=f'organ_{j}',
                mesh=om,
                translation=pos,
                rotation=rot,
                extras=dict(fixed=True, slot=fspec['slot'], socket=fspec['socket']),
            ))

    g['buffers'][0]['byteLength'] = len(blob)
    _write_glb_raw(path, g, blob)
    return g, bytes(blob)


def _add_color0_to_prim(g, blob, pr, alpha_slots, *, comp_type=5123):
    """Attach a VEC4 COLOR_0 attribute encoding the given micro_id slot sequence (uint8 5121 or uint16 5123)."""
    pos_acc = g['accessors'][pr['attributes']['POSITION']]
    n = pos_acc['count']
    slot_vals = [alpha_slots[i % len(alpha_slots)] for i in range(n)]
    if comp_type == 5121:
        rows = np.empty((n, 4), dtype=np.uint8)
        rows[:, :3] = 255
        rows[:, 3] = [16 + 32 * s if s < 7 else 255 for s in slot_vals]
    elif comp_type == 5123:
        rows = np.empty((n, 4), dtype=np.uint16)
        rows[:, :3] = 65535
        rows[:, 3] = [(16 + 32 * s) * 257 if s < 7 else 65535 for s in slot_vals]
    else:
        rows = np.ones((n, 4), dtype=np.float32)
        rows[:, 3] = [(16 + 32 * s) / 255.0 if s < 7 else 1.0 for s in slot_vals]
    pr['attributes']['COLOR_0'] = _append_accessor(g, blob, rows, comp_type, 'VEC4', normalized=(comp_type != 5126))


def _make_check_export_pair(base_dir, *, mutate_cand=None, mutate_prior=None, with_maps=True):
    """Create valid immutable prior/ and cand/ C15s_23 export folders that pass check_export.py cleanly."""
    ship = json.loads(SHIP_C15.read_text(encoding='utf-8'))
    prior_dir = Path(base_dir) / 'prior'
    cand_dir = Path(base_dir) / 'cand'
    prior_dir.mkdir(parents=True, exist_ok=True)
    cand_dir.mkdir(parents=True, exist_ok=True)

    def make_one(folder, color0_ct=5123, fixture_hash='d43bfe1c', panels_hashes=('a9f54ac0', '55629de5')):
        code = CS.build(ship, str(folder))
        glb_path = folder / f'{code}.glb'
        g, blob = CE.read_glb(str(glb_path))
        blob = bytearray(blob)

        # Populate destruct machines so lost-machines checks can be tested.
        root = next(n for n in g['nodes'] if n.get('name') == code)
        root['extras']['voidsworn_destruct']['machines'] = [
            dict(name=f'mach_{i}', seg=0) for i in range(6)
        ]

        # Add COLOR_0 micro_id slots {0, 1} on hull, parts, and turrets.
        for node in g['nodes']:
            if 'mesh' not in node:
                continue
            for pr in g['meshes'][node['mesh']]['primitives']:
                mat = g['materials'][pr['material']].get('name', '') if 'material' in pr else ''
                if '_inside_' in mat:
                    continue
                _add_color0_to_prim(g, blob, pr, (0, 1), comp_type=color0_ct)

        # Add companion inside_fixture_* and inside_panels_* images on disk and in glTF images[].
        if with_maps:
            images = []
            img_names = [
                f'{code}_inside_fixture_{fixture_hash}_base.png',
                f'{code}_inside_fixture_{fixture_hash}_orm.png',
                f'{code}_inside_fixture_{fixture_hash}_normal.png',
            ]
            for ph in panels_hashes:
                img_names.extend([
                    f'{code}_inside_panels_{ph}_base.png',
                    f'{code}_inside_panels_{ph}_orm.png',
                ])
            for fname in img_names:
                (folder / fname).write_bytes(b'\x89PNG\r\n\x1a\n' + b'\x00' * 32)
                images.append(dict(uri=fname))
            g['images'] = images

        g['buffers'][0]['byteLength'] = len(blob)
        _write_glb_raw(glb_path, g, blob)

        # Record real SHA-256 hashes in manifest_entry.json for prior integrity verification.
        mp = folder / 'manifest_entry.json'
        mentry = json.loads(mp.read_text(encoding='utf-8'))
        files = {}
        for fpath in sorted(folder.iterdir()):
            if fpath.is_file() and fpath.suffix.lower() in ('.glb', '.png', '.jpg'):
                files[fpath.name] = dict(
                    bytes=fpath.stat().st_size,
                    sha256=hashlib.sha256(fpath.read_bytes()).hexdigest(),
                )
        mentry['files'] = files
        mp.write_text(json.dumps(mentry, indent=1), encoding='utf-8')
        return code, glb_path

    code, prior_glb = make_one(prior_dir)
    _, cand_glb = make_one(cand_dir)

    if mutate_prior:
        g, blob = CE.read_glb(str(prior_glb))
        blob = bytearray(blob)
        mutate_prior(prior_dir, g, blob, code)
        g['buffers'][0]['byteLength'] = len(blob)
        _write_glb_raw(prior_glb, g, blob)

    if mutate_cand:
        g, blob = CE.read_glb(str(cand_glb))
        blob = bytearray(blob)
        mutate_cand(cand_dir, g, blob, code)
        g['buffers'][0]['byteLength'] = len(blob)
        _write_glb_raw(cand_glb, g, blob)

    return code, prior_dir, cand_dir


def _run_check_export(cand_dir, prior_arg=None, extra=()):
    cmd = [sys.executable, str(HERE / 'check_export.py'), str(SHIP_C15), str(cand_dir), 'unbaked=1']
    if prior_arg is not None:
        cmd.extend(['--prior-glb', str(prior_arg)])
    cmd.extend(extra)
    res = subprocess.run(cmd, capture_output=True, text=True)
    return res.returncode, res.stdout + res.stderr


class TestBoardSizeHelpers(unittest.TestCase):
    def test_reuses_surface_gate_drawn_length_across_all_categories(self):
        cases = [
            ('C15s_23', 'Cruiser', {}),
            ('V1b_r_23', 'Dreadnought', {}),
            ('H4_11', 'Super-dreadnought', {}),
            ('V14_23', 'Frigate', {}),
            ('H8_23', 'Destroyer', {}),
            ('V17_37', 'Battleship', {}),
            ('S1_51', 'Squadron', {}),
            ('B23_51', 'Squadron', {}),
            ('voidsworn_SF3', 'Squadron', {}),
            ('O1_37', 'station', {}),
            ('O2_37', 'transport', {}),
            ('O3_11', 'beacon', {}),
        ]
        for code, cls, extra in cases:
            with self.subTest(code=code, cls=cls):
                entry = dict(cls='Transport' if cls.lower() == 'transport' else cls, **extra)
                want = SG.drawn_length(code, entry)
                got = board_size.ship_drawn_length(code=code, cls=cls, entry=extra)
                self.assertAlmostEqual(got, want, places=6)

    def test_no_pillow_fallback_parses_multiline_cls_len_and_matches_surface_gate(self):
        # Direct calls to _fallback_ship_drawn_length and sheet_to_board when surface_gate cannot import (e.g. Blender without PIL).
        cases = [
            ('', 'Destroyer', {}),
            ('C15s_23', 'Cruiser', {}),
            ('O3_11', 'beacon', {}),
            ('S1_51', 'Squadron', {}),
            ('V1b_r_23', 'Dreadnought', {}),
            ('O1_37', 'station', {}),
            ('O2_37', 'Transport', {}),
        ]
        for code, cls, extra in cases:
            with self.subTest(code=code, cls=cls):
                entry = dict(cls=cls, **extra)
                want = SG.drawn_length(code, entry)
                got = board_size._fallback_ship_drawn_length(code, entry)
                self.assertAlmostEqual(got, want, places=6)

        with mock.patch.object(board_size, '_surface_gate_drawn_length', side_effect=ImportError('No module named PIL')):
            self.assertAlmostEqual(board_size.sheet_to_board(1.0, 10.0, 'Destroyer'), 1.5, places=6)
            self.assertAlmostEqual(board_size.ship_drawn_length('C15s_23', 'Cruiser'), SG.drawn_length('C15s_23', {'cls': 'Cruiser'}), places=6)
            self.assertAlmostEqual(board_size.ship_drawn_length('O3_11', 'beacon'), SG.drawn_length('O3_11', {'cls': 'beacon'}), places=6)
            self.assertAlmostEqual(board_size.ship_drawn_length('S1_51', 'Squadron'), SG.drawn_length('S1_51', {'cls': 'Squadron'}), places=6)
            self.assertAlmostEqual(board_size.ship_drawn_length('V1b_r_23', 'Dreadnought'), SG.drawn_length('V1b_r_23', {'cls': 'Dreadnought'}), places=6)

    def test_board_to_sheet_and_sheet_to_board_roundtrip(self):
        # Verify SIZE_CURVE non-linearity: Destroyer 1.579x vs Battleship 0.952x vs Dreadnought 1.283x.
        for sheet_len, cls, board_dim in ((6.5, 'Frigate', 1.0), (9.5, 'Destroyer', 2.3), (21.0, 'Battleship', 2.1), (27.0, 'Dreadnought', 2.5)):
            s = board_size.board_to_sheet(board_dim, sheet_len, cls)
            b = board_size.sheet_to_board(s, sheet_len, cls)
            self.assertAlmostEqual(b, board_dim, places=6)
        self.assertGreater(
            board_size.board_to_sheet(2.0, 21.0, 'Battleship'),
            board_size.board_to_sheet(2.0, 9.5, 'Destroyer'),
        )

    def test_legacy_drawn_length_compatibility(self):
        # Matches battle_view_selftest.py expectation for numeric length + class.
        self.assertAlmostEqual(board_size.drawn_length(9.5, 'Destroyer'), 15.0, places=4)
        self.assertAlmostEqual(board_size.drawn_length(12.5, 'Cruiser'), board_size.drawn(12.5), places=4)
        self.assertAlmostEqual(board_size.drawn_length(28.0, 'Dreadnought'), 34.641, places=3)

    def test_canonical_fit_scale_glasswrights_weapon_fit_bounds_and_fx_skip(self):
        with tempfile.TemporaryDirectory(prefix='bs-wfb-') as tmp:
            p = Path(tmp) / 'I15_11.glb'
            # Raw hull mesh spans X in [-0.6, +0.6] (extent 1.2), fx_* spans [-2.0, +2.0],
            # but weapon_fit_bounds spans [-0.5, +0.5] (extent 1.0) on root node rotated 0 deg.
            g, blob = _build_synthetic_turret_glb(
                p, code='I15_11', game_ship='i_song',
                hull_box=(-0.6, 0.6, -0.1, 0.1, -0.2, 0.2),
                weapon_fit_bounds=[-0.5, -0.1, -0.2, 0.5, 0.1, 0.2],
                fx_extra_box=(-2.0, 2.0, -2.0, 2.0, -2.0, 2.0),
            )
            # For Glasswrights (ithar), weapon_fit_bounds extent = 1.0 -> k = 17.3 / 1.0 = 17.3.
            k_gw = board_size.canonical_fit_scale(g, blob, code='I15_11', cls='Cruiser', fac='glasswrights')
            self.assertAlmostEqual(k_gw, 17.3, places=4)
            # Alias fit_scale matches canonical_fit_scale.
            self.assertEqual(board_size.fit_scale, board_size.canonical_fit_scale)
            # For non-Glasswrights, weapon_fit_bounds is ignored, fx_* is skipped -> hull extent = 1.2 -> 17.3 / 1.2.
            k_sun = board_size.canonical_fit_scale(g, blob, code='V16_37', cls='Cruiser', fac='sunward')
            self.assertAlmostEqual(k_sun, 17.3 / 1.2, places=4)

            # Rotate root 30 deg about Y so transformed weapon_fit_bounds X extent is cos(30)*1.0 + sin(30)*0.4.
            g2 = copy.deepcopy(g)
            g2['nodes'][0]['rotation'] = _quat_yaw(-30.0)
            # Note: _quat_yaw(-30) maps -Z to (cos 30, 0, sin 30), so X extent of [1.0, 0.2, 0.4] under M[:3,:3]:
            WM, _ = CE.world_matrices(g2)
            want_ex = float(np.dot(np.abs(WM[0][0, :3]), np.array([1.0, 0.2, 0.4])))
            k_rot = board_size.canonical_fit_scale(g2, blob, code='I15_11', cls='Cruiser', fac='ithar')
            self.assertAlmostEqual(k_rot, 17.3 / want_ex, places=4)


class TestWeaponMatchSingleMount(unittest.TestCase):
    def _single_mount_ship(self, *, code, faction, cls, weapon, arc, board_dims, mount='turret', normal=(0, 0, 1)):
        lo, hi = WM.ARCS[arc]
        m = dict(
            id='T1', weapon=weapon, letter=arc, type='gun', mount=mount, barrels=2, size=0.5,
            board_dims=board_dims, normal=normal, rest_yaw=0.0,
            muzzles=[dict(pos=(0.0, 0.0, 1.0), aim=(1.0, 0.0, 0.0), radius=0.03, d_part=0.0, d_turn=0.0),
                     dict(pos=(0.0, 0.1, 1.0), aim=(1.0, 0.0, 0.0), radius=0.03, d_part=0.0, d_turn=0.0)],
            turret=dict(arc_lo=lo, arc_hi=hi, letter=arc, under=True) if mount == 'turret' else None,
        )
        return dict(
            code=code, faction=faction, cls=cls, sheet_len=14.5,
            weapons=[(weapon, arc)],
            stats={weapon: gamedata.weapon_stats(weapon)},
            parts=[dict(id='T1', kind='gun', type='gun')],
            mounts=[m],
        )

    def test_single_mount_vs_penitent_g_bloat_rejected(self):
        # Single-mount slot (len(slot_mounts) == 1) oversized cruiser turret must FAIL!
        ship = self._single_mount_ship(
            code='vs_penitent_g', faction='sunward', cls='Cruiser',
            weapon='battery', arc='T', board_dims=(1.71, 1.41, 0.68),
        )
        probs = WM.check(ship)
        self.assertTrue(any(p.startswith('SIZE ') and 'MED_SUNWARD_DOME' in p for p in probs), probs)

    def test_single_mount_h8_shrink_rejected(self):
        ship = self._single_mount_ship(
            code='H8_23', faction='meridian', cls='Destroyer',
            weapon='turbo', arc='T', board_dims=(1.63, 0.91, 0.34),
        )
        probs = WM.check(ship)
        self.assertTrue(any(p.startswith('SIZE ') and 'HEAVY_DESTROYER_MAIN' in p for p in probs), probs)

    def test_single_mount_compliant_dome_passes(self):
        ship = self._single_mount_ship(
            code='vs_penitent_g', faction='sunward', cls='Cruiser',
            weapon='battery', arc='T', board_dims=(1.15, 0.78, 0.32),
        )
        self.assertEqual(WM.check(ship), [])

    def test_single_mount_ventral_t_slot_rejected(self):
        ship = self._single_mount_ship(
            code='h_interdictor_e', faction='meridian', cls='Destroyer',
            weapon='flak', arc='T', board_dims=(0.85, 0.60, 0.24), normal=(0.0, 0.0, -1.0),
        )
        probs = WM.check(ship)
        self.assertTrue(any(p.startswith('VISIBILITY ') for p in probs), probs)

    def test_single_mount_sheet_dims_and_scalar_size_fallback(self):
        # Verify sheet-unit `dims` conversion via board_size.sheet_to_board catches Battleship compression.
        # Battleship sheet_len=21.0 -> drawn=20.0 (0.952x). Sheet dims (1.20, 0.72, 0.28) -> board (1.14, 0.69, 0.27) < HEAVY_BB_MAIN!
        lo, hi = WM.ARCS['T']
        m = dict(
            id='TP', weapon='gauss', letter='T', type='nullcannon', mount='turret', barrels=2, size=0.35,
            dims=(1.20, 0.72, 0.28), normal=(0.0, 0.0, 1.0), rest_yaw=0.0,
            muzzles=[dict(pos=(0.0, 0.0, 1.0), aim=(1.0, 0.0, 0.0), radius=0.03, d_part=0.0, d_turn=0.0),
                     dict(pos=(0.0, 0.1, 1.0), aim=(1.0, 0.0, 0.0), radius=0.03, d_part=0.0, d_turn=0.0)],
            turret=dict(arc_lo=lo, arc_hi=hi, letter='T', under=True),
        )
        ship = dict(
            code='E15', faction='eclipse', cls='Battleship', sheet_len=21.0,
            weapons=[('gauss', 'T')],
            stats={'gauss': gamedata.weapon_stats('gauss')},
            parts=[dict(id='TP', kind='gun', type='nullcannon')],
            mounts=[m],
        )
        probs = WM.check(ship)
        self.assertTrue(any(p.startswith('SIZE ') and 'HEAVY_BB_MAIN' in p for p in probs), probs)

        # Scalar `size` fallback (no dims/board_dims): housing radius 0.35 -> diameter 0.70 * 20/21 = 0.667u < 0.95u!
        ship2 = copy.deepcopy(ship)
        ship2['mounts'][0].pop('dims')
        probs2 = WM.check(ship2)
        self.assertTrue(any(p.startswith('SIZE ') and 'HEAVY_BB_MAIN' in p for p in probs2), probs2)

    def test_fixed_t_organ_sized_and_checked_without_turret_pivot(self):
        # Chorus fixed T tendril mane: exempt from turret pivot check, still sized & visibility checked.
        m = dict(
            id='M1', weapon='tendril', letter='T', type='mane', mount='fixed', barrels=1, size=0.4,
            board_dims=(1.50, 1.10, 0.70), normal=(0.0, 0.0, 1.0), rest_yaw=0.0,
            muzzles=[dict(pos=(0.0, 0.0, 1.0), aim=(1.0, 0.0, 0.0), radius=0.05, d_part=0.0, d_turn=None)],
            turret=None,
        )
        ship = dict(
            code='B21_11', faction='chorus', cls='Cruiser', sheet_len=14.5,
            weapons=[('tendril', 'T')],
            stats={'tendril': gamedata.weapon_stats('tendril')},
            parts=[dict(id='M1', kind='organ', type='mane')],
            mounts=[m],
        )
        self.assertEqual(WM.check(ship), [])
        # Oversized fixed T organ must fail SIZE.
        ship['mounts'][0]['board_dims'] = (3.50, 2.50, 1.50)
        probs = WM.check(ship)
        self.assertTrue(any(p.startswith('SIZE ') for p in probs), probs)

    def test_sheet_code_maps_to_game_code_for_waivers(self):
        # Sheet code chorus_C12 -> game_code B19_11 (ventral waiver on slot 1 tendril T1).
        self.assertEqual(TSG.sheet_to_game_code('chorus_C12'), 'B19_11')
        self.assertEqual(TSG.sheet_to_game_code('corsair_A16'), 'C19_51')
        self.assertEqual(TSG.sheet_to_game_code('corsair_KF1'), 'corsair_KF1')
        lo, hi = WM.ARCS['T']
        m_fwd = dict(
            id='B1', weapon='bioplasma', letter='F', type='throat', mount='fixed', barrels=1, size=0.4,
            muzzles=[dict(pos=(1.0, 0.0, 0.0), aim=(1.0, 0.0, 0.0), radius=0.05, d_part=0.0, d_turn=None)],
            turret=None,
        )
        m_ven = dict(
            id='T1', weapon='tendril', letter='T', type='tendril', mount='turret', barrels=1, size=0.3,
            board_dims=(0.59, 0.63, 0.23), normal=(0.0, 0.0, -1.0), rest_yaw=0.0,
            muzzles=[dict(pos=(0.0, 0.0, -0.5), aim=(1.0, 0.0, 0.0), radius=0.03, d_part=0.0, d_turn=0.0)],
            turret=dict(arc_lo=lo, arc_hi=hi, letter='T', under=True),
        )
        ship_b19 = dict(
            code='chorus_C12', faction='chorus', cls='Frigate', sheet_len=6.5,
            weapons=[('bioplasma', 'F'), ('tendril', 'T')],
            stats={'bioplasma': gamedata.weapon_stats('bioplasma'), 'tendril': gamedata.weapon_stats('tendril')},
            parts=[dict(id='B1', kind='organ', type='throat'), dict(id='T1', kind='gun', type='tendril')],
            mounts=[m_fwd, m_ven],
        )
        self.assertEqual(WM.check(ship_b19), [])
        # Growing past waived max_H (0.25) still fails via sheet code!
        ship_b19_big = copy.deepcopy(ship_b19)
        ship_b19_big['mounts'][1]['board_dims'] = (0.59, 0.63, 0.45)
        probs = WM.check(ship_b19_big)
        self.assertTrue(any(p.startswith('VISIBILITY ') and 'exceeded baseline' in p for p in probs), probs)

        # Sheet code corsair_A16 -> game_code C19_51 (envelope waiver on scatter P1).
        lo_p, hi_p = WM.ARCS['P']
        m_p1 = dict(
            id='P1', weapon='scatter', letter='P', type='gun', mount='turret', barrels=2, size=1.0,
            board_dims=(4.70, 2.10, 0.98), normal=(0.0, 0.0, 1.0), rest_yaw=90.0,
            muzzles=[dict(pos=(0.0, 0.5, 0.5), aim=(0.0, 1.0, 0.0), radius=0.03, d_part=0.0, d_turn=0.0),
                     dict(pos=(0.1, 0.5, 0.5), aim=(0.0, 1.0, 0.0), radius=0.03, d_part=0.0, d_turn=0.0)],
            turret=dict(arc_lo=lo_p, arc_hi=hi_p, letter='P', under=True),
        )
        ship_c19 = dict(
            code='corsair_A16', faction='hullbreakers', cls='Battle-barge', sheet_len=26.0,
            weapons=[('scatter', 'P')],
            stats={'scatter': gamedata.weapon_stats('scatter')},
            parts=[dict(id='P1', kind='gun', type='gun')],
            mounts=[m_p1],
        )
        self.assertEqual(WM.check(ship_c19), [])
        ship_c19_big = copy.deepcopy(ship_c19)
        ship_c19_big['mounts'][0]['board_dims'] = (5.10, 2.10, 0.98)
        probs_c19 = WM.check(ship_c19_big)
        self.assertTrue(any(p.startswith('SIZE ') and 'waived max 4.820u' in p for p in probs_c19), probs_c19)


class TestTurretScaleGate(unittest.TestCase):
    def test_canted_turret_uses_pivot_local_axes_and_retains_scale(self):
        with tempfile.TemporaryDirectory(prefix='tsg-canted-') as tmp:
            # C15s_23 (Cruiser, drawn_length ~ 17.342u, hull extent 1.0 -> k ~ 17.342).
            # Canted 40 deg scatter turret: local 2.06L x 1.01W x 0.59H (world AABB would be ~2.23 x 2.10 x 0.59,
            # which would FALSE-FAIL W_max=1.45 if world AABB were used!).
            k = board_size.ship_drawn_length('C15s_23', 'Cruiser')
            p_ok = Path(tmp) / 'C15s_23.glb'
            _build_synthetic_turret_glb(
                p_ok, code='C15s_23', game_ship='c_marauder',
                turrets=[
                    dict(socket='P1', slot=0, weapon='scatter', arc='P', rest_yaw=40.0, pos=[0.1, 0.10, -0.1],
                         local_LWH=(2.06 / k, 1.01 / k, 0.59 / k)),
                    dict(socket='S1', slot=1, weapon='scatter', arc='S', rest_yaw=-40.0, pos=[0.1, 0.10, 0.1],
                         local_LWH=(2.06 / k, 1.01 / k, 0.59 / k)),
                    dict(socket='T1', slot=3, weapon='flak', arc='T', rest_yaw=0.0, pos=[-0.1, 0.10, 0.0],
                         local_LWH=(1.00 / k, 0.56 / k, 0.30 / k)),
                ],
            )
            rep = TSG.audit_glb(p_ok, cls='Cruiser', fac='hullbreakers')
            self.assertTrue(rep['ok'], rep['failures'])
            t0 = rep['turrets'][0]
            self.assertAlmostEqual(t0['loc_L'], 2.06, places=2)
            self.assertAlmostEqual(t0['loc_W'], 1.01, places=2)
            self.assertAlmostEqual(t0['loc_H'], 0.59, places=2)

            # Same turret mesh with pivot scale=[0.5, 0.5, 0.5] MUST retain scale (measure 1.03L x 0.505W) and FAIL!
            p_shrunk = Path(tmp) / 'C15s_23_shrunk.glb'
            _build_synthetic_turret_glb(
                p_shrunk, code='C15s_23', game_ship='c_marauder',
                turrets=[
                    dict(socket='P1', slot=0, weapon='scatter', arc='P', rest_yaw=40.0, pos=[0.1, 0.10, -0.1],
                         scale=[0.5, 0.5, 0.5], local_LWH=(2.06 / k, 1.01 / k, 0.59 / k)),
                    dict(socket='S1', slot=1, weapon='scatter', arc='S', rest_yaw=-40.0, pos=[0.1, 0.10, 0.1],
                         local_LWH=(2.06 / k, 1.01 / k, 0.59 / k)),
                    dict(socket='T1', slot=3, weapon='flak', arc='T', rest_yaw=0.0, pos=[-0.1, 0.10, 0.0],
                         local_LWH=(1.00 / k, 0.56 / k, 0.30 / k)),
                ],
            )
            rep_s = TSG.audit_glb(p_shrunk, code='C15s_23', cls='Cruiser', fac='hullbreakers')
            self.assertFalse(rep_s['ok'])
            self.assertAlmostEqual(rep_s['turrets'][0]['loc_L'], 1.03, places=2)
            self.assertTrue(any('R4_BOARD_ENVELOPE' in f for f in rep_s['failures']), rep_s['failures'])

    def test_descendant_meshes_projected_into_pivot_local_frame(self):
        with tempfile.TemporaryDirectory(prefix='tsg-desc-') as tmp:
            k = board_size.ship_drawn_length('V16_37', 'Cruiser')
            p = Path(tmp) / 'vs_penitent_g.glb'
            # Turret housing is small (1.10L), but nested grandchild barrel_ext pushes local L to 2.20u (> 1.38 max!).
            _build_synthetic_turret_glb(
                p, code='vs_penitent_g', game_ship='vs_penitent_g',
                turrets=[
                    dict(socket='T1', slot=2, weapon='battery', arc='T', rest_yaw=0.0, pos=[0.0, 0.10, 0.0],
                         local_LWH=(1.10 / k, 0.80 / k, 0.32 / k),
                         extra_descendant_LWH=(2.20 / k, 0.20 / k, 0.10 / k)),
                ],
            )
            rep = TSG.audit_glb(p, code='vs_penitent_g', cls='Cruiser', fac='sunward')
            self.assertFalse(rep['ok'])
            self.assertGreater(rep['turrets'][0]['loc_L'], 2.15)
            self.assertTrue(any('R4_BOARD_ENVELOPE(MED_SUNWARD_DOME)' in f for f in rep['failures']), rep['failures'])

    def test_vs_penitent_g_frame_90deg_bug_and_single_mount_bloat_exit_rc1(self):
        with tempfile.TemporaryDirectory(prefix='tsg-pen-') as tmp:
            k = board_size.ship_drawn_length('vs_penitent_g', 'Cruiser')
            p = Path(tmp) / 'vs_penitent_g.glb'
            # Identity quaternion [0,0,0,1] -> -Z points port (+90 deg) while rest_yaw=0.0 (90 deg error!)
            # plus giant 1.71 x 1.41 x 0.68 box.
            _build_synthetic_turret_glb(
                p, code='vs_penitent_g', game_ship='vs_penitent_g',
                turrets=[
                    dict(socket='T1', slot=2, weapon='battery', arc='T', rest_yaw=0.0,
                         rotation=[0.0, 0.0, 0.0, 1.0], pos=[0.0, 0.10, 0.0],
                         local_LWH=(1.41 / k, 1.71 / k, 0.68 / k)),
                ],
            )
            res = subprocess.run(
                [sys.executable, str(HERE / 'turret_scale_gate.py'), str(p), '--cls', 'Cruiser', '--faction', 'sunward'],
                capture_output=True, text=True,
            )
            self.assertEqual(res.returncode, 1, res.stdout + res.stderr)
            self.assertIn('R3_TURRET_FRAME', res.stderr)
            self.assertIn('R4_BOARD_ENVELOPE(MED_SUNWARD_DOME)', res.stderr)

    def test_wrapped_rest_yaw_tolerance(self):
        self.assertAlmostEqual(TSG.wrap_deg(179.0 - (-179.5)), -1.5, places=6)
        self.assertAlmostEqual(TSG.wrap_deg(-179.0 - 179.5), 1.5, places=6)
        with tempfile.TemporaryDirectory(prefix='tsg-yaw-') as tmp:
            k = board_size.ship_drawn_length('V14_23', 'Frigate')
            p_ok = Path(tmp) / 'V14_23.glb'
            _build_synthetic_turret_glb(
                p_ok, code='V14_23', game_ship='warden',
                turrets=[dict(socket='F1', slot=1, weapon='flak', arc='T', rest_yaw=25.0, actual_yaw=26.8,
                              local_LWH=(0.70 / k, 0.50 / k, 0.25 / k))],
            )
            self.assertTrue(TSG.audit_glb(p_ok, code='V14_23', cls='Frigate', fac='sunward')['ok'])
            p_bad = Path(tmp) / 'V14_23_bad.glb'
            _build_synthetic_turret_glb(
                p_bad, code='V14_23', game_ship='warden',
                turrets=[dict(socket='F1', slot=1, weapon='flak', arc='T', rest_yaw=25.0, actual_yaw=27.5,
                              local_LWH=(0.70 / k, 0.50 / k, 0.25 / k))],
            )
            rep = TSG.audit_glb(p_bad, code='V14_23', cls='Frigate', fac='sunward')
            self.assertFalse(rep['ok'])
            self.assertTrue(any('R3_TURRET_FRAME' in f for f in rep['failures']), rep['failures'])

    def test_fixed_t_organ_exempt_from_pivot_checks_but_sized_and_visibility_checked(self):
        with tempfile.TemporaryDirectory(prefix='tsg-fixed-') as tmp:
            k = board_size.ship_drawn_length('B20_11', 'Destroyer')
            # Dorsal fixed bioplasma T organ on B20_11 (no turret pivot, arbitrary yaw=140 deg): MUST PASS!
            p_ok = Path(tmp) / 'B20_11.glb'
            _build_synthetic_turret_glb(
                p_ok, code='B20_11', game_ship='b_spitter',
                fixed_organs=[
                    dict(socket='W2', slot=0, weapon='bioplasma', arc='T', yaw=140.0,
                         pos=[0.0, 0.08, 0.0], radius=0.25 / k,
                         local_LWH=(0.95 / k, 0.85 / k, 0.50 / k)),
                ],
            )
            rep = TSG.audit_glb(p_ok, code='B20_11', cls='Destroyer', fac='chorus')
            self.assertTrue(rep['ok'], rep['failures'])
            self.assertEqual(len(rep['fixed_organs']), 1)

            # Same fixed T organ moved ventrally under belly -> MUST FAIL dorsal visibility!
            p_ven = Path(tmp) / 'B20_11_ven.glb'
            _build_synthetic_turret_glb(
                p_ven, code='B20_11', game_ship='b_spitter',
                fixed_organs=[
                    dict(socket='W2', slot=0, weapon='bioplasma', arc='T', ventral=True,
                         pos=[0.0, -0.15, 0.0], radius=0.25 / k,
                         local_LWH=(0.95 / k, 0.85 / k, 0.50 / k)),
                ],
            )
            rep_v = TSG.audit_glb(p_ven, code='B20_11', cls='Destroyer', fac='chorus')
            self.assertFalse(rep_v['ok'])
            self.assertTrue(any('R2_DORSAL_VISIBILITY' in f for f in rep_v['failures']), rep_v['failures'])

            # Same fixed T organ oversized height (0.91H > 0.65 max) -> MUST FAIL envelope!
            p_big = Path(tmp) / 'B20_11_big.glb'
            _build_synthetic_turret_glb(
                p_big, code='B20_11', game_ship='b_spitter',
                fixed_organs=[
                    dict(socket='W2', slot=0, weapon='bioplasma', arc='T',
                         pos=[0.0, 0.08, 0.0], radius=0.25 / k,
                         local_LWH=(1.10 / k, 1.10 / k, 0.91 / k)),
                ],
            )
            rep_b = TSG.audit_glb(p_big, code='B20_11', cls='Destroyer', fac='chorus')
            self.assertFalse(rep_b['ok'])
            self.assertTrue(any('R4_BOARD_ENVELOPE(ESCORT_ORGANIC)' in f for f in rep_b['failures']), rep_b['failures'])

            # Sideways fixed T organ (up.y = 0.0, fwd.y = 0.0, even above centerline) -> MUST FAIL >= 0.45 dorsal threshold!
            p_side = Path(tmp) / 'B20_11_side.glb'
            _build_synthetic_turret_glb(
                p_side, code='B20_11', game_ship='b_spitter',
                fixed_organs=[
                    dict(socket='W2', slot=0, weapon='bioplasma', arc='T',
                         rotation=CS.quat([0.0, 0.0, 1.0], [1.0, 0.0, 0.0]),
                         pos=[0.0, 0.08, 0.15], radius=0.25 / k,
                         local_LWH=(0.95 / k, 0.85 / k, 0.50 / k)),
                ],
            )
            rep_side = TSG.audit_glb(p_side, code='B20_11', cls='Destroyer', fac='chorus')
            self.assertFalse(rep_side['ok'])
            self.assertTrue(any('R2_DORSAL_VISIBILITY' in f for f in rep_side['failures']), rep_side['failures'])

            # Dorsal upward-firing spout (B20_11 style: -Z points up +0.95, +Y horizontal +0.31) -> MUST PASS!
            p_spout = Path(tmp) / 'B20_11_spout.glb'
            _build_synthetic_turret_glb(
                p_spout, code='B20_11', game_ship='b_spitter',
                fixed_organs=[
                    dict(socket='W2', slot=0, weapon='bioplasma', arc='T',
                         rotation=CS.quat([0.3, 0.95, 0.0], [-0.95, 0.3, 0.0]),
                         pos=[0.0, 0.08, 0.0], radius=0.25 / k,
                         local_LWH=(0.95 / k, 0.85 / k, 0.50 / k)),
                ],
            )
            rep_spout = TSG.audit_glb(p_spout, code='B20_11', cls='Destroyer', fac='chorus')
            self.assertTrue(rep_spout['ok'], rep_spout['failures'])

    def test_dated_waivers_honor_baselines_and_reject_growth_or_new_ventral(self):
        with tempfile.TemporaryDirectory(prefix='tsg-waiver-') as tmp:
            # 1. Grandfathered B19_11 ventral within baseline passes with waiver note.
            k19 = board_size.ship_drawn_length('B19_11', 'Frigate')
            p_b19_ok = Path(tmp) / 'B19_11.glb'
            _build_synthetic_turret_glb(
                p_b19_ok, code='B19_11', game_ship='b_drone',
                turrets=[dict(socket='T1', slot=1, weapon='tendril', arc='T', ventral=True,
                              local_LWH=(0.59 / k19, 0.63 / k19, 0.23 / k19))],
            )
            rep_ok = TSG.audit_glb(p_b19_ok, code='B19_11', cls='Frigate', fac='chorus')
            self.assertTrue(rep_ok['ok'], rep_ok['failures'])
            self.assertTrue(any('B19_11 T1' in n for n in rep_ok['waivers_applied']))

            # 2. Grandfathered B19_11 ventral grown to 0.48H (> waived max 0.25) FAILS!
            p_b19_grow = Path(tmp) / 'B19_11_grow.glb'
            _build_synthetic_turret_glb(
                p_b19_grow, code='B19_11', game_ship='b_drone',
                turrets=[dict(socket='T1', slot=1, weapon='tendril', arc='T', ventral=True,
                              local_LWH=(0.60 / k19, 0.63 / k19, 0.48 / k19))],
            )
            rep_grow = TSG.audit_glb(p_b19_grow, code='B19_11', cls='Frigate', fac='chorus')
            self.assertFalse(rep_grow['ok'])
            self.assertTrue(any('ventral waiver exceeded' in f for f in rep_grow['failures']), rep_grow['failures'])

            # 3. Grandfathered B19_11 with a NEW unwaived ventral socket T2 FAILS!
            p_b19_new = Path(tmp) / 'B19_11_new.glb'
            _build_synthetic_turret_glb(
                p_b19_new, code='B19_11', game_ship='b_drone',
                turrets=[dict(socket='T2', slot=1, weapon='tendril', arc='T', ventral=True,
                              local_LWH=(0.59 / k19, 0.63 / k19, 0.23 / k19))],
            )
            rep_new = TSG.audit_glb(p_b19_new, code='B19_11', cls='Frigate', fac='chorus')
            self.assertFalse(rep_new['ok'])
            self.assertTrue(any('no valid ventral waiver' in f for f in rep_new['failures']), rep_new['failures'])

            # 4. Grandfathered C19_51 scatter baseline (4.73 x 2.12 x 1.00) passes; growth to 5.10L FAILS!
            k_c19 = board_size.ship_drawn_length('C19_51', 'Battle-barge')
            p_c19_ok = Path(tmp) / 'C19_51.glb'
            _build_synthetic_turret_glb(
                p_c19_ok, code='C19_51', game_ship='c_boss',
                turrets=[
                    dict(socket='P1', slot=0, weapon='scatter', arc='P', rest_yaw=30.0, pos=[0.1, 0.1, -0.1],
                         local_LWH=(4.73 / k_c19, 2.12 / k_c19, 1.00 / k_c19)),
                    dict(socket='T2', slot=3, weapon='flak', arc='T', rest_yaw=0.0, pos=[-0.1, 0.1, 0.0],
                         local_LWH=(1.90 / k_c19, 1.10 / k_c19, 0.60 / k_c19)),
                ],
            )
            rep_c19 = TSG.audit_glb(p_c19_ok, code='C19_51', cls='Battle-barge', fac='hullbreakers')
            self.assertTrue(rep_c19['ok'], rep_c19['failures'])
            self.assertTrue(any('C19_51 P1' in n for n in rep_c19['waivers_applied']))

            p_c19_big = Path(tmp) / 'C19_51_big.glb'
            _build_synthetic_turret_glb(
                p_c19_big, code='C19_51', game_ship='c_boss',
                turrets=[
                    dict(socket='P1', slot=0, weapon='scatter', arc='P', rest_yaw=30.0, pos=[0.1, 0.1, -0.1],
                         local_LWH=(5.10 / k_c19, 2.12 / k_c19, 1.00 / k_c19)),
                    dict(socket='T2', slot=3, weapon='flak', arc='T', rest_yaw=0.0, pos=[-0.1, 0.1, 0.0],
                         local_LWH=(1.90 / k_c19, 1.10 / k_c19, 0.60 / k_c19)),
                ],
            )
            rep_c19_big = TSG.audit_glb(p_c19_big, code='C19_51', cls='Battle-barge', fac='hullbreakers')
            self.assertFalse(rep_c19_big['ok'])
            self.assertTrue(any('waived max 4.820u' in f for f in rep_c19_big['failures']), rep_c19_big['failures'])

            # 5. Expired waiver fails; wildcard waiver rejected by schema validator.
            exp_waiver = TSG.validate_waivers(dict(waivers=[dict(
                code='B19_11', rule='ventral', date='2026-12-10', expires='2026-12-31',
                approved_by='ryan', issue=3551, reason='expired test',
                sockets=dict(T1=dict(slot=1, weapon='tendril', max_L=0.63, max_W=0.67, max_H=0.25)),
            )]))
            rep_exp = TSG.audit_glb(
                p_b19_ok, code='B19_11', cls='Frigate', fac='chorus',
                waivers=exp_waiver, as_of=datetime.date(2027, 1, 2),
            )
            self.assertFalse(rep_exp['ok'])
            with self.assertRaises(ValueError):
                TSG.validate_waivers(dict(waivers=[dict(
                    code='B19_11', rule='ventral', date='2026-12-10', approved_by='ryan', reason='bad wildcard',
                    sockets={'*': dict(max_L=1.0, max_W=1.0, max_H=1.0)},
                )]))

            # 6. String vs datetime.date normalization for BOTH as_of and raw waiver['expires'] / waiver['date'].
            raw_str_waivers = [dict(
                code='B19_11', rule='ventral', date='2026-12-10', expires='2026-12-31',
                approved_by='ryan', issue=3551, reason='raw string dates',
                sockets=dict(T1=dict(slot=1.0, weapon='tendril', max_L=0.63, max_W=0.67, max_H=0.25)),
            )]
            # String as_of vs date expires (validated waiver) and date as_of vs string expires (raw waiver) must never TypeError.
            self.assertIsNone(TSG.find_socket_waiver(exp_waiver, 'B19_11', 'ventral', 'T1', 1, 'tendril', as_of='2027-01-02'))
            self.assertIsNotNone(TSG.find_socket_waiver(exp_waiver, 'B19_11', 'ventral', 'T1', 1, 'tendril', as_of='2026-12-20'))
            self.assertIsNone(TSG.find_socket_waiver(raw_str_waivers, 'B19_11', 'ventral', 'T1', 1.0, 'tendril', as_of=datetime.date(2027, 1, 2)))
            self.assertIsNotNone(TSG.find_socket_waiver(raw_str_waivers, 'B19_11', 'ventral', 'T1', 1.0, 'tendril', as_of=datetime.date(2026, 12, 20)))
            rep_str_ok = TSG.audit_glb(
                p_b19_ok, code='B19_11', cls='Frigate', fac='chorus',
                waivers=raw_str_waivers, as_of='2026-12-20',
            )
            self.assertTrue(rep_str_ok['ok'], rep_str_ok['failures'])
            rep_str_exp = TSG.audit_glb(
                p_b19_ok, code='B19_11', cls='Frigate', fac='chorus',
                waivers=raw_str_waivers, as_of='2027-01-02',
            )
            self.assertFalse(rep_str_exp['ok'])

    def test_integer_valued_float_extras_slot_accepted(self):
        self.assertEqual(TSG._parse_int_slot(1.0), 1)
        self.assertEqual(TSG._parse_int_slot(0.0), 0)
        self.assertIsNone(TSG._parse_int_slot(1.5))
        self.assertIsNone(TSG._parse_int_slot(True))
        self.assertIsNone(TSG._parse_int_slot(float('nan')))

        with tempfile.TemporaryDirectory(prefix='tsg-fslot-') as tmp:
            k = board_size.ship_drawn_length('V14_23', 'Frigate')
            p = Path(tmp) / 'V14_23.glb'
            _build_synthetic_turret_glb(
                p, code='V14_23', game_ship='warden',
                turrets=[dict(socket='F1', slot=1, weapon='flak', arc='T', rest_yaw=0.0,
                              local_LWH=(0.70 / k, 0.50 / k, 0.25 / k))],
            )
            # Rewrite glTF extras.slot as integer-valued floats (1.0), as some JSON exporters emit.
            g, blob = CE.read_glb(str(p))
            for n in g['nodes']:
                ex = n.get('extras')
                if isinstance(ex, dict) and 'slot' in ex:
                    ex['slot'] = float(ex['slot'])
            _write_glb_raw(p, g, blob)
            rep = TSG.audit_glb(p, code='V14_23', cls='Frigate', fac='sunward')
            self.assertTrue(rep['ok'], rep['failures'])
            self.assertEqual(rep['turrets'][0]['slot'], 1)
            self.assertIsInstance(rep['turrets'][0]['slot'], int)

            # Fixed T organ with float extras.slot = 0.0 on both muzzle and organ mesh node.
            kb = board_size.ship_drawn_length('B20_11', 'Destroyer')
            pb = Path(tmp) / 'B20_11.glb'
            _build_synthetic_turret_glb(
                pb, code='B20_11', game_ship='b_spitter',
                fixed_organs=[dict(socket='W2', slot=0, weapon='bioplasma', arc='T',
                                   pos=[0.0, 0.08, 0.0], radius=0.25 / kb,
                                   local_LWH=(0.95 / kb, 0.85 / kb, 0.50 / kb))],
            )
            gb, blobb = CE.read_glb(str(pb))
            for n in gb['nodes']:
                ex = n.get('extras')
                if isinstance(ex, dict) and 'slot' in ex:
                    ex['slot'] = float(ex['slot'])
            _write_glb_raw(pb, gb, blobb)
            rep_b = TSG.audit_glb(pb, code='B20_11', cls='Destroyer', fac='chorus')
            self.assertTrue(rep_b['ok'], rep_b['failures'])
            self.assertEqual(rep_b['fixed_organs'][0]['slot'], 0)
            self.assertTrue(rep_b['fixed_organs'][0]['has_own_mesh'])

    def test_negative_scale_ventral_and_undefined_yaw_frame_rejected(self):
        with tempfile.TemporaryDirectory(prefix='tsg-neg-') as tmp:
            k = board_size.ship_drawn_length('h_interdictor_e', 'Destroyer')
            # Negative scale [0.5, -0.5, -0.5] flips +Y downward (up.y = -1.0) and retains scale!
            p_neg = Path(tmp) / 'h_interdictor_e.glb'
            _build_synthetic_turret_glb(
                p_neg, code='h_interdictor_e', game_ship='h_interdictor_e',
                turrets=[
                    dict(socket='T1', slot=1, weapon='turbo', arc='T', rest_yaw=0.0, pos=[0.0, 0.10, 0.0],
                         local_LWH=(2.30 / k, 1.25 / k, 0.44 / k)),
                    dict(socket='F1', slot=3, weapon='flak', arc='T', rest_yaw=0.0, pos=[-0.2, -0.10, 0.0],
                         scale=[0.5, -0.5, -0.5], local_LWH=(1.60 / k, 1.20 / k, 0.48 / k)),
                ],
            )
            rep = TSG.audit_glb(p_neg, code='h_interdictor_e', cls='Destroyer', fac='meridian')
            self.assertFalse(rep['ok'])
            self.assertTrue(any('R2_DORSAL_VISIBILITY' in f and 'F1' in f for f in rep['failures']), rep['failures'])

            # Turning turret with -Z pointing straight up (+Y) -> undefined horizontal yaw frame!
            p_vert = Path(tmp) / 'V14_vert.glb'
            kv = board_size.ship_drawn_length('V14_23', 'Frigate')
            _build_synthetic_turret_glb(
                p_vert, code='V14_23', game_ship='warden',
                turrets=[
                    dict(socket='F1', slot=1, weapon='flak', arc='T', rest_yaw=0.0,
                         rotation=CS.quat([0.0, 1.0, 0.0], [1.0, 0.0, 0.0]),
                         local_LWH=(0.70 / kv, 0.50 / kv, 0.25 / kv)),
                ],
            )
            rep_v = TSG.audit_glb(p_vert, code='V14_23', cls='Frigate', fac='sunward')
            self.assertFalse(rep_v['ok'])
            self.assertTrue(any('undefined horizontal yaw frame' in f for f in rep_v['failures']), rep_v['failures'])

    def test_all_six_factions_envelope_classification(self):
        cases = [
            ('sunward', 'Cruiser', 'battery', 'MED_SUNWARD_DOME'),
            ('meridian', 'Destroyer', 'turbo', 'HEAVY_DESTROYER_MAIN'),
            ('hullbreakers', 'Destroyer', 'scatter', 'MED_SALVAGE_BATTERY'),
            ('chorus', 'Bio-titan', 'spores', 'FLAGSHIP_PD_ORGANIC'),
            ('glasswrights', 'Ark', 'flak', 'FLAGSHIP_PD_GLASS'),
            ('eclipse', 'Battleship', 'gauss', 'HEAVY_BB_MAIN'),
            ('sunward', 'Dreadnought', 'turret', 'CAPITAL_SUPER'),
            ('eclipse', 'Frigate', 'gsentry', 'PD_FLAK'),
            ('sunward', 'Squadron', 'guns', 'SQUADRON_GUNS'),
        ]
        for fac, cls, wk, want in cases:
            with self.subTest(fac=fac, cls=cls, wk=wk):
                self.assertEqual(TSG.classify_weapon_envelope(fac, cls, wk), want)

    def test_beam_pct_static_scan_flags_code_and_ignores_comments_exiting_rc1(self):
        with tempfile.TemporaryDirectory(prefix='tsg-beam-') as tmp:
            clean_py = Path(tmp) / 'clean_builder.py'
            clean_py.write_text('"""Never use beam_pct rules."""\n# width_pct_beam is banned\nSIZE = 1.2\n', encoding='utf-8')
            bad_py = Path(tmp) / 'rogue_gate.py'
            bad_py.write_text("def gate(q):\n    assert q['beam_pct'] <= 8\n", encoding='utf-8')
            self.assertEqual(TSG.scan_beam_pct_rules([clean_py]), [])
            hits = TSG.scan_beam_pct_rules([bad_py])
            self.assertEqual(len(hits), 1)
            self.assertIn('beam_pct', hits[0])
            res = subprocess.run(
                [sys.executable, str(HERE / 'turret_scale_gate.py'), '--scan-beam-pct', str(bad_py)],
                capture_output=True, text=True,
            )
            self.assertEqual(res.returncode, 1)

    def test_fleet_nonexistent_and_empty_root_fail_closed_rc1(self):
        with tempfile.TemporaryDirectory(prefix='tsg-fleet-') as tmp:
            missing_root = Path(tmp) / 'does_not_exist'
            res_missing = subprocess.run(
                [sys.executable, str(HERE / 'turret_scale_gate.py'), '--fleet', '--root', str(missing_root), '--json'],
                capture_output=True, text=True,
            )
            self.assertEqual(res_missing.returncode, 1, res_missing.stdout + res_missing.stderr)
            self.assertIn('does not exist', res_missing.stderr)
            payload_m = json.loads(res_missing.stdout)
            self.assertFalse(payload_m['ok'])

            empty_root = Path(tmp) / 'empty_ships'
            empty_root.mkdir()
            # Stray non-matching GLB should not satisfy CODE/CODE.glb fleet discovery.
            (empty_root / 'stray.glb').write_bytes(b'')
            res_empty = subprocess.run(
                [sys.executable, str(HERE / 'turret_scale_gate.py'), '--fleet', '--root', str(empty_root), '--json'],
                capture_output=True, text=True,
            )
            self.assertEqual(res_empty.returncode, 1, res_empty.stdout + res_empty.stderr)
            self.assertIn('found 0 matching', res_empty.stderr)
            payload_e = json.loads(res_empty.stdout)
            self.assertFalse(payload_e['ok'])

    def test_unresolved_ship_fails_closed_and_recognized_zero_weapon_props_pass(self):
        # classify_weapon_envelope must refuse unknown/empty cls instead of silently defaulting.
        with self.assertRaises(ValueError):
            TSG.classify_weapon_envelope('sunward', '', 'battery')
        with self.assertRaises(ValueError):
            TSG.classify_weapon_envelope('sunward', 'UnknownClass', 'battery')

        with tempfile.TemporaryDirectory(prefix='tsg-unres-') as tmp:
            # 1. Unknown ZZZ.glb with no valid tables.json ship fails closed in audit_glb and CLI (RC=1).
            p_zzz = Path(tmp) / 'ZZZ.glb'
            _build_synthetic_turret_glb(p_zzz, code='ZZZ', game_ship=None)
            rep = TSG.audit_glb(p_zzz)
            self.assertFalse(rep['ok'])
            self.assertTrue(any('R0_UNRESOLVED_SHIP' in f for f in rep['failures']), rep['failures'])

            res = subprocess.run(
                [sys.executable, str(HERE / 'turret_scale_gate.py'), str(p_zzz)],
                capture_output=True, text=True,
            )
            self.assertEqual(res.returncode, 1, res.stdout + res.stderr)
            self.assertIn('R0_UNRESOLVED_SHIP', res.stderr)

            # Even with --cls Cruiser, unmapped ZZZ still lacks tables.json weapons and fails closed.
            rep_cls_only = TSG.audit_glb(p_zzz, cls='Cruiser', fac='sunward')
            self.assertFalse(rep_cls_only['ok'])
            self.assertTrue(any('R0_UNRESOLVED_SHIP' in f and 'weapons' in f for f in rep_cls_only['failures']), rep_cls_only['failures'])

            # 2. Unknown game_ship='bogus_ship' also fails closed.
            p_bogus = Path(tmp) / 'ZZZ_bogus.glb'
            _build_synthetic_turret_glb(p_bogus, code='ZZZ_bogus', game_ship='bogus_ship')
            rep_b = TSG.audit_glb(p_bogus)
            self.assertFalse(rep_b['ok'])
            self.assertTrue(any('R0_UNRESOLVED_SHIP' in f for f in rep_b['failures']), rep_b['failures'])

            # 3. Explicitly recognized zero-weapon station/beacon/transport props pass cleanly with 0 turrets.
            for exempt_code in ('O1_37', 'O2_37', 'O3_11'):
                p_ex = Path(tmp) / f'{exempt_code}.glb'
                _build_synthetic_turret_glb(p_ex, code=exempt_code, game_ship=None)
                rep_ex = TSG.audit_glb(p_ex)
                self.assertTrue(rep_ex['ok'], (exempt_code, rep_ex['failures']))

            # 4. A stray turret on an exempt zero-weapon station still fails R1 slot parity.
            p_o1_tur = Path(tmp) / 'O1_37_stray.glb'
            _build_synthetic_turret_glb(
                p_o1_tur, code='O1_37', game_ship=None,
                turrets=[dict(socket='T1', slot=0, weapon='flak', arc='T', rest_yaw=0.0,
                              local_LWH=(0.05, 0.04, 0.02))],
            )
            rep_o1_tur = TSG.audit_glb(p_o1_tur, code='O1_37')
            self.assertFalse(rep_o1_tur['ok'])
            self.assertTrue(any('R1_SLOT_PARITY' in f for f in rep_o1_tur['failures']), rep_o1_tur['failures'])

            # 5. Bad / meshless GLB exits RC=1 (matching "RC=1 on any failure"), never RC=0 or RC=2.
            p_corrupt = Path(tmp) / 'V14_23_bad.glb'
            p_corrupt.write_bytes(b'not-a-valid-glb')
            res_bad = subprocess.run(
                [sys.executable, str(HERE / 'turret_scale_gate.py'), str(p_corrupt)],
                capture_output=True, text=True,
            )
            self.assertEqual(res_bad.returncode, 1, res_bad.stdout + res_bad.stderr)
            self.assertIn('input error:', res_bad.stderr)


class TestCheckExportPriorGlb(unittest.TestCase):
    def test_clean_prior_diff_allows_node_reorder_rehash_uint8_and_seam_split(self):
        with tempfile.TemporaryDirectory(prefix='prior-clean-') as tmp:
            def mutate_clean(cand_dir, g, blob, code):
                # 1. Reorder turret nodes (swap turret_0 and turret_1 in nodes[] and root children)
                t0 = next(i for i, n in enumerate(g['nodes']) if n.get('name') == 'turret_0')
                t1 = next(i for i, n in enumerate(g['nodes']) if n.get('name') == 'turret_1')
                root = g['nodes'][0]
                i0, i1 = root['children'].index(t0), root['children'].index(t1)
                root['children'][i0], root['children'][i1] = root['children'][i1], root['children'][i0]
                # Swap node names turret_0 <-> turret_1 (and their _turn children + hp extras.turret)
                g['nodes'][t0]['name'], g['nodes'][t1]['name'] = 'turret_1', 'turret_0'
                for tidx, new_num in ((t0, 1), (t1, 0)):
                    for c in g['nodes'][tidx]['children']:
                        cn = g['nodes'][c]
                        if cn['name'].endswith('_turn'):
                            cn['name'] = f'turret_{new_num}_turn'
                        elif cn['name'].startswith('hp_w'):
                            cn['extras']['turret'] = new_num

                # 2. Rehash inside_fixture_* and inside_panels_* 8-hex hashes cleanly.
                new_imgs = []
                for im in g['images']:
                    old = im['uri']
                    new = old.replace('d43bfe1c', '11223344').replace('a9f54ac0', 'aabbccdd').replace('55629de5', '99887766')
                    (cand_dir / old).unlink()
                    (cand_dir / new).write_bytes(b'\x89PNG\r\n\x1a\n' + b'\x01' * 32)
                    new_imgs.append(dict(uri=new))
                g['images'] = new_imgs

                # 3. Re-encode COLOR_0 from uint16 (5123) to uint8 (5121) AND seam-split hull prim into 2 prims.
                for node in g['nodes']:
                    if 'mesh' not in node:
                        continue
                    mesh = g['meshes'][node['mesh']]
                    for pr in list(mesh['primitives']):
                        mat = g['materials'][pr['material']].get('name', '') if 'material' in pr else ''
                        if '_inside_' in mat:
                            continue
                        _add_color0_to_prim(g, blob, pr, (0, 1), comp_type=5121)
                        if mat == code + '_hull':
                            # Duplicate primitive to emulate an intentional seam split (same decoded slots {0, 1}).
                            mesh['primitives'].append(copy.deepcopy(pr))

            _, prior_dir, cand_dir = _make_check_export_pair(tmp, mutate_cand=mutate_clean)
            rc, out = _run_check_export(cand_dir, prior_dir)
            self.assertEqual(rc, 0, out)
            self.assertIn('PASS C15s_23 game export', out)

    def test_prior_validation_rejects_missing_ambiguous_missing_map_and_self_diff(self):
        with tempfile.TemporaryDirectory(prefix='prior-val-') as tmp:
            code, prior_dir, cand_dir = _make_check_export_pair(tmp)
            # Missing path
            rc, out = _run_check_export(cand_dir, Path(tmp) / 'nonexistent')
            self.assertEqual(rc, 1)
            self.assertIn('does not exist', out)
            # Self diff
            rc, out = _run_check_export(cand_dir, cand_dir)
            self.assertEqual(rc, 1)
            self.assertIn('points to the candidate GLB itself', out)
            # Wrong explicit SHA-256
            rc, out = _run_check_export(cand_dir, prior_dir, extra=['--prior-sha256', '0' * 64])
            self.assertEqual(rc, 1)
            self.assertIn('SHA-256', out)
            # Ambiguous prior dir (extra .glb file)
            (prior_dir / 'extra.glb').write_bytes((prior_dir / f'{code}.glb').read_bytes())
            rc, out = _run_check_export(cand_dir, prior_dir)
            self.assertEqual(rc, 1)
            self.assertIn('ambiguous prior directory', out)
            (prior_dir / 'extra.glb').unlink()
            # Missing companion map in prior dir
            first_png = next(p for p in prior_dir.glob('*.png'))
            first_png.unlink()
            rc, out = _run_check_export(cand_dir, prior_dir)
            self.assertEqual(rc, 1)
            self.assertIn('missing companion map', out)

    def test_hull_height_squash_fails_over_8_pct(self):
        with tempfile.TemporaryDirectory(prefix='prior-squash-') as tmp:
            def squash_hull(cand_dir, g, blob, code):
                # Squash hull Y coordinates by -15% (and keep root hardpoints inside/on hull).
                root = g['nodes'][0]
                for pr in g['meshes'][root['mesh']]['primitives']:
                    acc = g['accessors'][pr['attributes']['POSITION']]
                    pos = CE.accessor(g, blob, pr['attributes']['POSITION']).astype(np.float32).copy()
                    pos[:, 1] *= 0.85
                    pr['attributes']['POSITION'] = _append_accessor(g, blob, pos, 5126, 'VEC3', with_minmax=True)
                for n in g['nodes'][1:]:
                    if 'translation' in n and abs(n['translation'][1] - 0.08) < 1e-4:
                        n['translation'][1] *= 0.85

            _, prior_dir, cand_dir = _make_check_export_pair(tmp, mutate_cand=squash_hull)
            rc, out = _run_check_export(cand_dir, prior_dir)
            self.assertEqual(rc, 1, out)
            self.assertIn('hull bbox H squashed', out)

    def test_turret_pivot_local_shrink_and_bloat_fail(self):
        with tempfile.TemporaryDirectory(prefix='prior-tscale-') as tmp:
            # Shrink turret_0 by 0.72x on all axes (>20% dim AND 0.37x < 0.65x vol).
            def shrink_turret(cand_dir, g, blob, code):
                t0 = next(n for n in g['nodes'] if n.get('name') == 'turret_0')
                t0['scale'] = [0.72, 0.72, 0.72]

            _, prior_dir, cand_dir = _make_check_export_pair(tmp, mutate_cand=shrink_turret)
            rc, out = _run_check_export(cand_dir, prior_dir)
            self.assertEqual(rc, 1, out)
            self.assertIn('shrunk on L', out)
            self.assertIn('volume shrunk', out)

        with tempfile.TemporaryDirectory(prefix='prior-tbloat-') as tmp:
            # Bloat turret_0 by 1.32x on H (>25% dim) and 1.15x on L/W (>1.40x vol).
            def bloat_turret(cand_dir, g, blob, code):
                t0 = next(n for n in g['nodes'] if n.get('name') == 'turret_0')
                t0['scale'] = [1.15, 1.32, 1.15]

            _, prior_dir, cand_dir = _make_check_export_pair(tmp, mutate_cand=bloat_turret)
            rc, out = _run_check_export(cand_dir, prior_dir)
            self.assertEqual(rc, 1, out)
            self.assertIn('bloated on H', out)
            self.assertIn('volume bloated', out)

    def test_dorsal_to_ventral_flip_fails(self):
        with tempfile.TemporaryDirectory(prefix='prior-flip-') as tmp:
            def flip_ventral(cand_dir, g, blob, code):
                t0 = next(n for n in g['nodes'] if n.get('name') == 'turret_0')
                t0['translation'][1] = -0.08
                t0['rotation'] = _quat_yaw(0.0, ventral=True)

            _, prior_dir, cand_dir = _make_check_export_pair(tmp, mutate_cand=flip_ventral)
            rc, out = _run_check_export(cand_dir, prior_dir)
            self.assertEqual(rc, 1, out)
            self.assertIn('flipped dorsal-to-ventral', out)

    def test_lost_hardpoints_and_destruct_machines_fail(self):
        with tempfile.TemporaryDirectory(prefix='prior-lost-') as tmp:
            def lose_stuff(cand_dir, g, blob, code):
                # Drop 1 of 3 engines (2 still pass base contract >=1, so ONLY prior diff catches it!)
                eng2 = next(i for i, n in enumerate(g['nodes']) if n.get('name') == 'hp_eng_2')
                g['nodes'][0]['children'].remove(eng2)
                g['nodes'][eng2]['name'] = 'removed_eng'
                # Drop 2 destruct machines (6 -> 4)
                g['nodes'][0]['extras']['voidsworn_destruct']['machines'] = g['nodes'][0]['extras']['voidsworn_destruct']['machines'][:4]
                # Keep manifest_entry.json counts synced so base check does not mask prior diff
                mp = cand_dir / 'manifest_entry.json'
                m = json.loads(mp.read_text(encoding='utf-8'))
                m['hardpoints']['engine'] -= 1
                mp.write_text(json.dumps(m, indent=1), encoding='utf-8')

            _, prior_dir, cand_dir = _make_check_export_pair(tmp, mutate_cand=lose_stuff)
            rc, out = _run_check_export(cand_dir, prior_dir)
            self.assertEqual(rc, 1, out)
            self.assertIn('lost hp_engine hardpoints (3 -> 2)', out)
            self.assertIn('lost destruct machines (6 -> 4)', out)

    def test_inside_fixture_and_inside_panels_multiset_drop_fails(self):
        with tempfile.TemporaryDirectory(prefix='prior-inside-') as tmp:
            def drop_inside_fixture_and_one_panel(cand_dir, g, blob, code):
                # Drop all inside_fixture_* maps AND drop 1 of the 2 inside_panels_* hash sets.
                kept = []
                for im in g['images']:
                    u = im['uri']
                    if 'inside_fixture_' in u or '55629de5' in u:
                        (cand_dir / u).unlink()
                        continue
                    kept.append(im)
                g['images'] = kept

            _, prior_dir, cand_dir = _make_check_export_pair(tmp, mutate_cand=drop_inside_fixture_and_one_panel)
            rc, out = _run_check_export(cand_dir, prior_dir)
            self.assertEqual(rc, 1, out)
            self.assertIn('dropped interior role multiset inside_fixture (base): prior 1 -> new 0', out)
            self.assertIn('dropped interior role multiset inside_panels (base): prior 2 -> new 1', out)

    def test_color0_slot_flattening_c19_p4_style_fails(self):
        with tempfile.TemporaryDirectory(prefix='prior-c0-') as tmp:
            def flatten_turret_color0(cand_dir, g, blob, code):
                # Prior had uint16 slots {0, 1} on turret_0_turn; flatten candidate to uint8 slot {0} only!
                t0_turn = next(n for n in g['nodes'] if n.get('name') == 'turret_0_turn')
                for pr in g['meshes'][t0_turn['mesh']]['primitives']:
                    _add_color0_to_prim(g, blob, pr, (0,), comp_type=5121)

            _, prior_dir, cand_dir = _make_check_export_pair(tmp, mutate_cand=flatten_turret_color0)
            rc, out = _run_check_export(cand_dir, prior_dir)
            self.assertEqual(rc, 1, out)
            self.assertIn('COLOR_0 slot flattening/loss on turret:3:', out)
            self.assertIn('lost [1]', out)

    def test_khr_mesh_quantization_reintroduction_fails(self):
        with tempfile.TemporaryDirectory(prefix='prior-quant-') as tmp:
            def add_quant(cand_dir, g, blob, code):
                g['extensionsRequired'] = ['KHR_mesh_quantization']
                g['extensionsUsed'] = ['KHR_mesh_quantization']

            _, prior_dir, cand_dir = _make_check_export_pair(tmp, mutate_cand=add_quant)
            rc, out = _run_check_export(cand_dir, prior_dir)
            self.assertEqual(rc, 1, out)
            self.assertIn('KHR_mesh_quantization re-introduced', out)

    def test_ambiguous_and_missing_turret_keys_and_quantized_tangent_fail(self):
        with tempfile.TemporaryDirectory(prefix='prior-ambig-') as tmp:
            # Make turret_1 share turret_0's socket -> ambiguous (slot, socket, side) key!
            def make_ambiguous(cand_dir, g, blob, code):
                t0 = next(n for n in g['nodes'] if n.get('name') == 'turret_0')
                t1 = next(n for n in g['nodes'] if n.get('name') == 'turret_1')
                t1['extras']['socket'] = t0['extras']['socket']
                t1['extras']['id'] = t0['extras']['id']

            _, prior_dir, cand_dir = _make_check_export_pair(tmp, mutate_cand=make_ambiguous)
            rc, out = _run_check_export(cand_dir, prior_dir)
            self.assertEqual(rc, 1, out)
            self.assertIn('ambiguous candidate turret match', out)

        with tempfile.TemporaryDirectory(prefix='prior-qtan-') as tmp:
            # Quantized TANGENT componentType 5122 (SHORT) without extension still fails!
            def add_short_tangent(cand_dir, g, blob, code):
                pr = g['meshes'][0]['primitives'][0]
                n = g['accessors'][pr['attributes']['POSITION']]['count']
                tans = np.zeros((n, 4), dtype=np.int16)
                tans[:, 0] = 32767
                tans[:, 3] = 32767
                pr['attributes']['TANGENT'] = _append_accessor(g, blob, tans, 5122, 'VEC4', normalized=True)

            _, prior_dir, cand_dir = _make_check_export_pair(tmp, mutate_cand=add_short_tangent)
            rc, out = _run_check_export(cand_dir, prior_dir)
            self.assertEqual(rc, 1, out)
            self.assertIn('quantized TANGENT accessor', out)

    def test_meshless_root_node_collects_child_hull_meshes_and_catches_squash(self):
        with tempfile.TemporaryDirectory(prefix='prior-meshless-') as tmp:
            code = 'V14_23'
            k = board_size.ship_drawn_length(code, 'Frigate')

            def build_meshless(folder, hull_half_h):
                folder.mkdir(parents=True, exist_ok=True)
                glb_path = folder / f'{code}.glb'
                g = dict(
                    asset=dict(version='2.0', generator='test_meshless_root', extras=dict(game_ship='warden')),
                    scene=0,
                    scenes=[dict(nodes=[0])],
                    nodes=[],
                    meshes=[],
                    materials=[dict(name=code + '_hull'), dict(name=code + '_parts')],
                    buffers=[dict(byteLength=0)],
                    bufferViews=[],
                    accessors=[],
                )
                blob = bytearray()

                def add_mesh(verts, idx, mat=0):
                    p_acc = _append_accessor(g, blob, verts, 5126, 'VEC3', with_minmax=True)
                    i_acc = _append_accessor(g, blob, idx, 5123, 'SCALAR')
                    g['meshes'].append(dict(primitives=[dict(attributes=dict(POSITION=p_acc), indices=i_acc, material=mat)]))
                    return len(g['meshes']) - 1

                # Node 0: meshless ship root holding child hull meshes + tall turret_0 + giant fx_aura.
                g['nodes'].append(dict(name=code, children=[1, 2, 3, 5], extras=dict(voidsworn_destruct=dict(version=1, seams=[], machines=[]))))
                hv1, hi1 = _make_box_verts(-0.5, 0.5, -hull_half_h, hull_half_h * 0.5, -0.15, 0.15)
                hv2, hi2 = _make_box_verts(-0.2, 0.2, 0.0, hull_half_h, -0.08, 0.08)
                g['nodes'].append(dict(name='hull_body', mesh=add_mesh(hv1, hi1, mat=0)))
                g['nodes'].append(dict(name='hull_spire', mesh=add_mesh(hv2, hi2, mat=0)))

                # Tall turret child (reaches y = +0.40, far above hull_half_h) must NOT mask hull squash.
                tv, ti = _make_box_verts(-0.025, 0.025, 0.0, 0.30, -0.04, 0.02)
                t_mesh = add_mesh(tv, ti, mat=1)
                g['nodes'].append(dict(
                    name='turret_0', translation=[0.0, 0.10, 0.0], rotation=_quat_yaw(0.0), children=[4],
                    extras=dict(kind='turret', id='F1', socket='F1', slot=1, weapon='flak', arc='T', arc_lo=-180.0, arc_hi=180.0, rest_yaw=0.0),
                ))
                g['nodes'].append(dict(name='turret_0_turn', mesh=t_mesh))

                # Huge fx_ aura child must be ignored completely.
                fv, fi = _make_box_verts(-3.0, 3.0, -3.0, 3.0, -3.0, 3.0)
                g['nodes'].append(dict(name='fx_shield_aura', mesh=add_mesh(fv, fi, mat=1)))

                g['buffers'][0]['byteLength'] = len(blob)
                _write_glb_raw(glb_path, g, blob)
                return g, bytes(blob), glb_path

            prior_dir = Path(tmp) / 'prior'
            cand_dir = Path(tmp) / 'cand'
            pg, pblob, pglb = build_meshless(prior_dir, 0.10)
            ng, nblob, nglb = build_meshless(cand_dir, 0.08)

            # Direct _hull_board_bbox check: excludes turret_0 (top 0.40) and fx_shield_aura (6.0), measuring 2*hull_half_h*k.
            pbox = CE._hull_board_bbox(pg, pblob, code, k)
            nbox = CE._hull_board_bbox(ng, nblob, code, k)
            self.assertAlmostEqual(pbox[2], 0.20 * k, places=3)
            self.assertAlmostEqual(nbox[2], 0.16 * k, places=3)

            # prior_regression_diff catches the -20% child hull squash even with a meshless root and unchanged tall turret!
            probs, _, summary = CE.prior_regression_diff(
                prior_dir, ng, nblob, nglb,
                code=code, cls='Frigate', fac='voidsworn',
                weapons=gamedata.weapons('warden'), game_ship='warden',
            )
            self.assertFalse(summary['ok'])
            self.assertTrue(any('hull bbox H squashed' in p for p in probs), probs)

    def test_prior_diff_writes_summary_with_hash_to_check_json(self):
        with tempfile.TemporaryDirectory(prefix='prior-json-') as tmp:
            code, prior_dir, cand_dir = _make_check_export_pair(tmp)
            want_sha = hashlib.sha256((prior_dir / f'{code}.glb').read_bytes()).hexdigest()
            rc, out = _run_check_export(cand_dir, prior_dir, extra=['--prior-sha256', want_sha])
            self.assertEqual(rc, 0, out)
            chk = json.loads((cand_dir / f'{code}_check.json').read_text(encoding='utf-8'))
            self.assertIn('prior_diff', chk)
            self.assertTrue(chk['prior_diff']['ok'])
            self.assertEqual(chk['prior_diff']['prior_sha256'], want_sha)

    def test_no_circular_imports_in_any_order(self):
        orders = [
            ('board_size', 'surface_gate', 'check_export', 'turret_scale_gate', 'weapon_match'),
            ('check_export', 'surface_gate', 'board_size', 'turret_scale_gate', 'weapon_match'),
            ('turret_scale_gate', 'weapon_match', 'board_size', 'check_export', 'surface_gate'),
            ('weapon_match', 'board_size', 'turret_scale_gate', 'surface_gate', 'check_export'),
        ]
        for order in orders:
            with self.subTest(order=order):
                snippet = (
                    f'import sys; sys.path[:0] = [{str(HERE)!r}, {str(BUILD_SHEETS)!r}, {str(SHARED)!r}]; '
                    + '; '.join(f'import {m}' for m in order)
                )
                res = subprocess.run([sys.executable, '-c', snippet], capture_output=True, text=True)
                self.assertEqual(res.returncode, 0, res.stderr)


if __name__ == '__main__':
    unittest.main(verbosity=2, warnings='ignore')
