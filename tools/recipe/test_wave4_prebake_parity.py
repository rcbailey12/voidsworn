"""Pure-CPU parity tests for Wave 4 pre-bake G glow calibration and Phase 1 variant guards (Refs #5194)."""
import importlib, os, sys, unittest
from pathlib import Path
from types import SimpleNamespace as NS
from unittest.mock import MagicMock, patch
import numpy as np

ROOT = Path(__file__).resolve().parents[2]; KITS = ROOT / 'tools' / 'blender' / 'kits'
_NN = lambda p: p is not None
_W4_SUN = lambda p: (p is not None and getattr(p, 'AO_FLOOR', 0) == 71 / 255
                     and bool(getattr(p, 'PARTS_EMISSIVE_ATLAS', False)) and not getattr(p, 'SELF_LIGHTS', ()))
WAVE4 = {
    'voidsworn': ((('voidsworn_S10', 'V16_37'), ('voidsworn_S11', 'V15_37'), ('voidsworn_V18', 'V18_51'),
                   ('voidsworn_S8', 'V1b_r_23'), ('voidsworn_S9O', 'V14_23')), ('voidsworn_V17', 'V17_37'), _W4_SUN),
    'hegemony': ((('hegemony_H9E', 'H9_23'), ('hegemony_IM5', 'H4_11'), ('hegemony_H8', 'H8_23'),
                  ('hegemony_H7', 'H7_23')), ('hegemony_H10', 'H10_23'), _NN),
    'eclipse': ((('deathless_E11', 'D22_23'), ('deathless_E12', 'D21_23'), ('deathless_E12_turreted', 'd_harvester_t'),
                 ('deathless_E13', 'D9_23'), ('deathless_E13_sentinel', 'd_scythe_s'), ('deathless_E14', 'D20_23'),
                 ('deathless_E14_guard', 'd_jackal_h')), ('deathless_E15', 'E15'), _NN),
    'chorus': ((('chorus_C10', 'B16_23'), ('chorus_C11', 'B21_11'), ('chorus_C12', 'B19_11'), ('chorus_C13', 'B20_11')),
               ('chorus_C14', 'B22_11'), lambda p: p is not None and bool(getattr(p, 'PARTS_EMISSIVE_ATLAS', False))),
    'hullbreakers': ((('corsair_A17', 'C15s_23'), ('corsair_A18', 'C13s_23'), ('corsair_A19', 'C14s_23'),
                      ('corsair_A20', 'C16s_23'), ('corsair_KF1', 'corsair_KF1'), ('corsair_KB1CC', 'corsair_KB1CC')),
                     ('corsair_A16', 'C19_51'), _NN),
    'ithar': ((('ithar_GP1', 'I15_11'), ('ithar_GL1', 'I11_37'), ('ithar_GS1', 'I14_23'), ('ithar_GA1', 'I16_11'),
               ('ithar_GV2', 'ithar_GV2'), ('ithar_GW4', 'ithar_GW4')), ('ithar_CD5', 'I8_37'), _NN),
}
VARIANTS = ({'R209_LOOK_VARIANT': 'C0'}, {'R209_LOOK_VARIANT': 'G3s'},
            {'R209_PAINT_VARIANT': 'control'}, {'R209_PAINT_VARIANT': 'contrast_a'})


class _Mat(dict):
    def __init__(self, name): super().__init__(); self.name, self.use_nodes, self.node_tree = name, False, None
    def copy(self): c = _Mat(self.name + '.copy'); c.update(self); return c


class _Polys(list): foreach_set = lambda self, *_a: None


class _Obj:
    def __init__(self, name, role='', mat=None, kind='MESH', part_kind='', hide=False):
        self.name, self.type, self.hide_render, self._p = name, kind, hide, {'role': role, 'part_kind': part_kind}
        if mat is not None:
            m = _Mat(mat)
            self.data, self.material_slots = NS(materials=[m], polygons=_Polys([0]), uv_layers={}), [NS(material=m)]
    def get(self, k, d=None): return self._p.get(k, d)


def _load():
    bpy = MagicMock(); bpy.context.scene = MagicMock(); bpy.context.scene.get = lambda k, d=None: d
    stubs = dict(bpy=bpy, bmesh=MagicMock(), mathutils=NS(Vector=MagicMock(), Matrix=MagicMock()),
                 **{'mathutils.bvhtree': NS(BVHTree=MagicMock())})
    paths = [str(KITS / 'shared'), str(ROOT / 'tools' / 'blender' / 'r209'), str(KITS), *sys.path]
    with patch.dict(sys.modules, stubs), patch.object(sys, 'path', paths):
        return importlib.import_module('paint_stack'), {k: importlib.import_module(f'{k}.stack') for k in WAVE4}


PS, STACKS = _load()


class Wave4PrebakeParityTests(unittest.TestCase):
    def test_run_impl_assigns_calibrated_glow_before_self_light(self):
        h, p = _Obj('h0', 'hull', 'carapace'), _Obj('p0', 'part', 'flesh')
        gp, gh, interior = _Obj('gp', 'part', 'bile'), _Obj('gh', 'hull', 'bile'), _Obj('rm', 'interior', 'room')
        events, seen, inside_vis, orig = [], {}, [], getattr(PS, '_assign_glow_materials', None)
        def fake_sl(J, _ml, _alb, _src, glows, _m):
            grp = 'H' if '_H_' in J.name else 'P'; events.append(('self_light', grp))
            seen[grp] = ([(o.data.materials[0].name, o.data.materials[0].get('ps_glow')) for o in glows], interior.hide_render)
            return 0.1
        S = NS(GLOW={'bile': ((.52, .78, .06), 2.2)}, GLOW_HULL=('bile',), ZONES={'carapace': {}, 'flesh': {}}, FALLBACK='flesh',
               PARTS_EMISSIVE_ATLAS=True, SELF_LIGHTS=(), surface_layers=None, trim_sheet=lambda: {},
               decal_atlas=lambda: np.zeros((2, 2, 4), np.float32),
               glow_material=lambda z, hull=False: _Mat(f'cal_{z}_hull' if hull else f'cal_{z}'),
               inside_material=lambda z, trim=False: (inside_vis.append(interior.hide_render), _Mat(f'in_{z}'))[1])
        noop = lambda *_a, **_k: None
        mocks = dict(split=lambda: ([h], [p], [gp, gh], [interior]), gpu=lambda _s: 'CPU', np_image=lambda n, *_a, **_k: NS(name=n),
                     place_decals=lambda *_a: ([], []), unwrap=noop, triangulate_for_tangents=noop, mask_material=lambda n, *_a: _Mat(n),
                     bake_copy=lambda objs, n, *_a: NS(name=n, material_slots=[NS(material=objs[0].data.materials[0])]),
                     zone_material=lambda _S, z, *_a: _Mat(f'z_{z}'), new_image=lambda n, *_a, **_k: NS(name=n), _target=noop,
                     _emit_switch=noop, bake=lambda *_a: 0.1, save=noop, textured=lambda n, *_a: _Mat(n), add_emission=noop,
                     texel_density=lambda *_a: {}, bake_self_light=fake_sl)
        PS.INFO.clear()
        with patch.multiple(PS, **mocks):
            wrap = patch.object(PS, '_assign_glow_materials', side_effect=lambda *a, **k: (events.append('assign_glow'), orig(*a, **k))[1]) if orig else patch.dict(PS.INFO)
            with wrap: PS._run_impl(S, '/tmp', 'cell', 512, 256, 16)
        for grp in ('H', 'P'): self.assertEqual(seen[grp], ([('cal_bile', 1), ('cal_bile_hull', 1)], True))
        self.assertEqual((events, inside_vis, interior.hide_render, PS.INFO['glow_materials']),
                         (['assign_glow', ('self_light', 'H'), ('self_light', 'P')], [False], False, ['cal_bile', 'cal_bile_hull']))
        PS.INFO.clear(); PS._assign_glow_materials(S, [], '/tmp', 'cell', 512, 16); self.assertEqual(PS.INFO['glow_materials'], [])
        ep, eh = _Obj('e0', 'part', 'glow', part_kind='engine'), _Obj('t0', 'hull', 'glow', part_kind='engine')
        S_eg = NS(ENGINE_GLOW={'zones': ('glow',), 'kind': 'engine', 'res_frac': .5}, GLOW_HULL=('glow',))
        with patch.object(PS, 'bake_engine_glow', side_effect=lambda *_a: (PS.INFO.update(bake_engine_glow_s=0.2, engine_glow={'engines': 1}), _Mat('p3_glow'))[1]):
            PS._assign_glow_materials(S_eg, [ep, eh], '/tmp', 'cell', 512, 16)
        self.assertEqual((PS.INFO['bake_engine_glow_s'], PS.INFO['engine_glow'], PS.INFO['glow_materials'],
                          ep.data.materials[0].get('ps_glow'), eh.data.materials[0].get('hull_surface')),
                         (0.2, {'engines': 1}, ['p3_glow', 'p3_glow_hull'], 1, 1))

    def test_bake_self_light_hides_and_restores_glow_with_sources(self):
        bpy, seen = PS.bpy, []
        gv, gh, lamp = _Obj('gv', hide=False), _Obj('gh', hide=True), _Obj('L', kind='LIGHT', hide=False)
        bpy.context.scene.objects, bpy.context.scene.world = [lamp], object()
        bpy.context.scene.render.bake = NS(margin=4, margin_type='ADJACENT_FACES')
        sources = (dict(position=(.1, 0, 0), color=(1, .3, .1), energy=.001),)
        with patch.object(bpy.ops.object, 'bake', side_effect=lambda **_k: seen.append((gv.hide_render, gh.hide_render, lamp.hide_render))):
            PS.bake_self_light(MagicMock(), [], None, sources, [gv, gh], 8); PS.bake_self_light(MagicMock(), [], None, (), [gv, gh], 8)
        self.assertEqual((seen, gv.hide_render, gh.hide_render, lamp.hide_render), ([(True, True, True), (False, True, True)], False, True, False))
        with patch.object(bpy.ops.object, 'bake', side_effect=RuntimeError('abort')):
            with self.assertRaisesRegex(RuntimeError, 'abort'): PS.bake_self_light(MagicMock(), [], None, sources, [gv, gh], 8)
        self.assertEqual((gv.hide_render, gh.hide_render, lamp.hide_render), (False, True, False))

    def test_bake_engine_glow_sets_extend_margin_type(self):
        bpy, calls, baked = PS.bpy, [], []
        rb = NS(use_selected_to_active=True, margin=0, target='', margin_type='ADJACENT_FACES')
        orig_bake = PS.bake
        def spy_bake(*a, **k):
            calls.append((a, k))
            return orig_bake(*a, **k)
        with patch.object(bpy.context.scene.render, 'bake', rb), \
             patch.object(bpy.ops.object, 'bake', side_effect=lambda **k: baked.append((k, rb.margin, rb.margin_type))):
            PS.bake(MagicMock(), 'EMIT', 4, extend=False)
            self.assertEqual(baked[-1], ({'type': 'EMIT'}, 4, 'ADJACENT_FACES'))
            PS.bake(MagicMock(), 'EMIT', 4, extend=True)
            self.assertEqual(baked[-1], ({'type': 'EMIT'}, 4, 'EXTEND'))
            rb.margin_type = 'ADJACENT_FACES'
            e = _Obj('e0_disc', 'part', 'glow', part_kind='engine')
            e.matrix_world = type('_Id', (), {'__matmul__': lambda _s, v: v})()
            e.data.vertices = [NS(co=NS(x=0.0, y=1.0, z=0.0)), NS(co=NS(x=1.0, y=-1.0, z=0.0))]
            e.data.color_attributes = {'ps_glow': NS(data=[NS(color=None), NS(color=None)]),
                                       'ps_glow_pos': NS(data=[NS(color=None), NS(color=None)])}
            J = MagicMock(material_slots=[NS(material=None)])
            S = NS(ENGINE_GLOW={'kind': 'engine', 'strength': 2.0}, engine_glow_nodes=lambda *_a: MagicMock())
            noop = lambda *_a, **_k: None
            PS.INFO.clear()
            with patch.multiple(PS, unwrap=noop, bake_copy=lambda *_a: J, new_image=lambda n, *_a, **_k: NS(name=n),
                                _target=noop, save=noop, bake=spy_bake):
                PS.bake_engine_glow(S, [e], '/tmp', 'cell', 256, 16)
        self.assertEqual(calls, [((J, 'EMIT', 4), {'extend': True})])
        self.assertEqual(baked, [({'type': 'EMIT'}, 4, 'ADJACENT_FACES'), ({'type': 'EMIT'}, 4, 'EXTEND'), ({'type': 'EMIT'}, 4, 'EXTEND')])
        self.assertEqual((e.hide_render, PS.INFO['engine_glow']), (False, {'engines': 1, 'map': 'cell_engine_emission.png', 'res': 256}))

    def test_wave4_variant_guards_and_anchor_isolation(self):
        clean, leaks = dict(R209_LOOK_VARIANT='', R209_PAINT_VARIANT='', R209_STAGE1=''), []
        for faction, (pairs, anchor, is_w4) in WAVE4.items():
            st = STACKS[faction]
            for stem, code in pairs:
                with patch.dict(os.environ, {**clean, 'R209_SHIP': f'{stem}.json'}): self.assertTrue(is_w4(st.for_ship(code)))
                for v in VARIANTS:
                    with patch.dict(os.environ, {**clean, 'R209_SHIP': f'{stem}.json', **v}):
                        if is_w4(st.for_ship(code)): leaks.append((faction, stem, code, v))
            for v in ({}, *VARIANTS):
                with patch.dict(os.environ, {**clean, 'R209_SHIP': f'{anchor[0]}.json', **v}): self.assertFalse(is_w4(st.for_ship(anchor[1])))
        self.assertEqual(leaks, [], f'{len(leaks)} Wave 4 preview leaks found')
        sun, cho = STACKS['voidsworn'], STACKS['chorus']
        with patch.dict(os.environ, {**clean, 'R209_SHIP': 'voidsworn_S10.json', 'R209_LOOK_VARIANT': 'C0'}):
            v16 = sun.for_ship('V16_37')
            self.assertEqual((v16.LAYERS['colour_grain'], sun.for_ship('voidsworn_SF3').LAYERS['colour_grain']), (0.0, 0.11))
            self.assertIsNot(v16.DECALS, sun.DECALS)
        with patch.dict(os.environ, {**clean, 'R209_SHIP': 'voidsworn_V17.json', 'R209_STAGE1': '1'}):
            v17 = sun.for_ship('V17_37'); self.assertEqual((len(v17.SELF_LIGHTS), _W4_SUN(v17)), (13, False))
        for stem, code, extra in (('chorus_C14', 'B22_11', {}), ('chorus_C11', 'B21_11', {'R209_PAINT_VARIANT': 'control'})):
            with patch.dict(os.environ, {**clean, 'R209_SHIP': f'{stem}.json', **extra}):
                locked = cho.for_ship(code); self.assertTrue('membrane' in locked.GLOW and 'membrane' not in locked.ZONES)


if __name__ == '__main__': unittest.main()
