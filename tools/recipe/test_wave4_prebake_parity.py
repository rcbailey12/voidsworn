"""Pure-CPU parity tests for Wave 4 pre-bake glow, baseColorFactor and margin parity (Refs #5194, #5225)."""
import ast, importlib, json, os, sys, unittest
from pathlib import Path
from types import SimpleNamespace as NS
from unittest.mock import MagicMock, patch
import numpy as np

ROOT = Path(__file__).resolve().parents[2]; KITS = ROOT / 'tools' / 'blender' / 'kits'
_NN = lambda p: p is not None
_W4_SUN = lambda p: (p is not None and getattr(p, 'AO_FLOOR', 0) == 71 / 255
                     and bool(getattr(p, 'PARTS_EMISSIVE_ATLAS', False)) and not getattr(p, 'SELF_LIGHTS', ()))
WAVE4 = {
    'voidsworn': ((('voidsworn_S10', 'V16_37'), ('voidsworn_S10_gunship', 'vs_penitent_g'),
                   ('voidsworn_S10_lance', 'vs_penitent_l'), ('voidsworn_S11', 'V15_37'),
                   ('voidsworn_V18', 'V18_51'), ('voidsworn_S8', 'V1b_r_23'), ('voidsworn_S9O', 'V14_23')),
                  ('voidsworn_V17', 'V17_37'), _W4_SUN),
    'hegemony': ((('hegemony_H9E', 'H9_23'), ('hegemony_H9E_gunship', 'h_vanguard_g'), ('hegemony_IM5', 'H4_11'),
                  ('hegemony_H8', 'H8_23'), ('hegemony_H7', 'H7_23')), ('hegemony_H10', 'H10_23'), _NN),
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
    paths = [str(KITS / 'shared'), str(ROOT / 'tools' / 'blender' / 'r209'), str(KITS), str(ROOT / 'tools' / 'recipe'), *sys.path]
    with patch.dict(sys.modules, stubs), patch.object(sys, 'path', paths):
        return (importlib.import_module('paint_stack'), {k: importlib.import_module(f'{k}.stack') for k in WAVE4},
                importlib.import_module('export_map_policy'))


PS, STACKS, EMP = _load()


class Wave4PrebakeParityTests(unittest.TestCase):
    def setUp(self): self._saved_info = dict(PS.INFO); PS.INFO.clear()
    def tearDown(self): PS.INFO.clear(); PS.INFO.update(self._saved_info)

    def _run_stack(self, **spec_extra):
        h, p, noop = _Obj('h0', 'hull', 'siron'), _Obj('p0', 'part', 'siron'), (lambda *_a, **_k: None)
        S = NS(GLOW=(), ZONES={'siron': {}}, FALLBACK='siron', surface_layers=None, trim_sheet=lambda: {}, decal_atlas=lambda: np.zeros((2, 2, 4), np.float32), **spec_extra)
        mocks = dict(split=lambda: ([h], [p], [], []), gpu=lambda _s: 'CPU', np_image=lambda n, *_a, **_k: NS(name=n), place_decals=lambda *_a: ([], []),
                     unwrap=noop, triangulate_for_tangents=noop, mask_material=lambda n, *_a: _Mat(n), zone_material=lambda _S, z, *_a: _Mat(f'z_{z}'),
                     bake_copy=lambda objs, n, *_a: NS(name=n, material_slots=[NS(material=objs[0].data.materials[0])]), new_image=lambda n, *_a, **_k: NS(name=n),
                     _target=noop, _emit_switch=noop, bake=lambda *_a: 0.1, save=noop, textured=lambda n, *_a: _Mat(n), texel_density=lambda *_a: {})
        with patch.multiple(PS, **mocks): PS._run_impl(S, '/tmp', 'cell', 512, 256, 16)
        return h.data.materials[0], p.data.materials[0]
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
            PS.bake(MagicMock(), 'EMIT', 4, extend=False); self.assertEqual((baked[-1], rb.margin_type), (({'type': 'EMIT'}, 4, 'ADJACENT_FACES'), 'ADJACENT_FACES'))
            e = _Obj('e0_disc', 'part', 'glow', part_kind='engine')
            e.matrix_world = type('_Id', (), {'__matmul__': lambda _s, v: v})()
            e.data.vertices = [NS(co=NS(x=0.0, y=1.0, z=0.0)), NS(co=NS(x=1.0, y=-1.0, z=0.0))]
            e.data.color_attributes = {'ps_glow': NS(data=[NS(color=None), NS(color=None)]),
                                       'ps_glow_pos': NS(data=[NS(color=None), NS(color=None)])}
            J = MagicMock(material_slots=[NS(material=None)])
            S = NS(ENGINE_GLOW={'kind': 'engine', 'strength': 2.0}, engine_glow_nodes=lambda *_a: MagicMock())
            noop = lambda *_a, **_k: None
            with patch.multiple(PS, unwrap=noop, bake_copy=lambda *_a: J, new_image=lambda n, *_a, **_k: NS(name=n),
                                _target=noop, save=noop, bake=spy_bake):
                PS.bake_engine_glow(S, [e], '/tmp', 'cell', 256, 16)
            PS.bake(MagicMock(), 'EMIT', 4, extend=False)
        self.assertEqual(calls, [((J, 'EMIT', 4), {'extend': True})])
        self.assertEqual([b[2] for b in baked], ['ADJACENT_FACES', 'EXTEND', 'ADJACENT_FACES', 'EXTEND', 'ADJACENT_FACES'])
        self.assertEqual((e.hide_render, rb.margin_type, PS.INFO['engine_glow']), (False, 'ADJACENT_FACES', {'engines': 1, 'map': 'cell_engine_emission.png', 'res': 256}))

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

    def test_run_impl_base_color_factor_stamping_and_validation(self):
        for extra in ({}, {'BASE_COLOR_FACTOR': None}):
            hm, pm = self._run_stack(**extra); self.assertTrue('base_color_factor' not in hm and 'base_color_factor' not in pm)
        hm, pm = self._run_stack(BASE_COLOR_FACTOR={'hull': (0.25, 0.25, 0.25), 'parts': (0.31, 0.31, 0.31)})
        self.assertEqual((hm['base_color_factor'], pm['base_color_factor']), ([0.25, 0.25, 0.25, 1.0], [0.31, 0.31, 0.31, 1.0]))
        hm, pm = self._run_stack(BASE_COLOR_FACTOR=(0.2, 0.3, 0.4, 0.8))
        self.assertEqual((hm['base_color_factor'], pm['base_color_factor']), ([0.2, 0.3, 0.4, 0.8], [0.2, 0.3, 0.4, 0.8]))
        hm, pm = self._run_stack(BASE_COLOR_FACTOR={'hull': (0, 1, 0.5)})
        self.assertEqual((hm['base_color_factor'], 'base_color_factor' in pm), ([0.0, 1.0, 0.5, 1.0], False))
        for bad in ((True, 0.5, 0.5), (0.5, False, 0.5), (float('nan'), 0.5, 0.5), (float('inf'), 0.5, 0.5),
                    (-0.01, 0.5, 0.5), (1.01, 0.5, 0.5), (0.5, 0.5), (0.5,) * 5, '012', 0.5, {'bad': (0.5, 0.5, 0.5)}):
            with self.subTest(bad=bad), self.assertRaises(ValueError): self._run_stack(BASE_COLOR_FACTOR=bad)

    def test_wave4_base_color_factor_profiles_and_isolation(self):
        clean = dict(R209_LOOK_VARIANT='', R209_PAINT_VARIANT='', R209_STAGE1='', R209_SHIP='')
        sun_want = {'hull': (0.25, 0.25, 0.25), 'parts': (0.31, 0.31, 0.31)}
        for faction, want in (('voidsworn', sun_want), ('eclipse', None)):
            pairs, anchor, _ = WAVE4[faction]; st = STACKS[faction]
            for stem, code in pairs:
                with patch.dict(os.environ, {**clean, 'R209_SHIP': f'{stem}.json'}):
                    prof = st.for_ship(code); self.assertIsNotNone(prof)
                    self.assertEqual(getattr(prof, 'BASE_COLOR_FACTOR', None), want)
                for v in VARIANTS:
                    with patch.dict(os.environ, {**clean, 'R209_SHIP': f'{stem}.json', **v}): self.assertIsNone(getattr(st.for_ship(code), 'BASE_COLOR_FACTOR', None))
            for extra in ({}, {'R209_STAGE1': '1'}, *VARIANTS):
                with patch.dict(os.environ, {**clean, 'R209_SHIP': f'{anchor[0]}.json', **extra}): self.assertIsNone(getattr(st.for_ship(anchor[1]), 'BASE_COLOR_FACTOR', None))
        with patch.dict(os.environ, clean):
            for code in ('V16_37', 'vs_penitent_g', 'vs_penitent_l', 'voidsworn_SF3', 'voidsworn_SB4'):
                self.assertIsNone(getattr(STACKS['voidsworn'].for_ship(code), 'BASE_COLOR_FACTOR', None))
            self.assertIsNone(STACKS['eclipse'].for_ship('D22_23'))

    def test_apply_base_color_factors_and_export7_wiring(self):
        doc = {'materials': [
            {'name': 'V16_37_hull', 'pbrMetallicRoughness': {'baseColorTexture': {'index': 0}}, 'extras': {'base_color_factor': [0.25, 0.25, 0.25], 'authored_look': 1, 'rim': 0.018}},
            {'name': 'V16_37_parts', 'extras': {'base_color_factor': [0.31, 0.31, 0.31, 1.0]}},
            {'name': 'V16_37_glow', 'extras': {'base_color_factor': [0.9, 0.1, 0.1, 1.0]}},
            {'name': 'V16_37_inside_hull', 'extras': {'base_color_factor': 'ignored'}},
            {'name': 'other_hull', 'extras': {'authored_look': 1}},
        ]}
        EMP.apply_base_color_factors(doc, 'V16_37')
        hull, parts, glow, inside, other = doc['materials']
        self.assertEqual((hull['pbrMetallicRoughness'], hull['extras']), ({'baseColorTexture': {'index': 0}, 'baseColorFactor': [0.25, 0.25, 0.25, 1.0]}, {'authored_look': 1, 'rim': 0.018}))
        self.assertEqual((parts['pbrMetallicRoughness'], 'extras' in parts), ({'baseColorFactor': [0.31, 0.31, 0.31, 1.0]}, False))
        self.assertEqual((glow['extras'], inside['extras'], other), ({'base_color_factor': [0.9, 0.1, 0.1, 1.0]}, {'base_color_factor': 'ignored'}, {'name': 'other_hull', 'extras': {'authored_look': 1}}))
        plain = {'materials': [{'name': 'E11_hull', 'extras': {'authored_look': 1}}]}
        EMP.apply_base_color_factors(plain, 'E11'); self.assertNotIn('pbrMetallicRoughness', plain['materials'][0])
        for bad in (None, 'abc', [0.2, 0.2], [0.2] * 5, [True, 0.2, 0.2], [float('nan'), 0.2, 0.2], [float('inf'), 0.2, 0.2], [-0.1, 0.2, 0.2], [0.2, 1.1, 0.2]):
            with self.subTest(bad=bad), self.assertRaises(ValueError): EMP.apply_base_color_factors({'materials': [{'name': 'X_hull', 'extras': {'base_color_factor': bad}}]}, 'X')
        tree = ast.parse((ROOT / 'tools' / 'recipe' / 'export7.py').read_text(encoding='utf-8'))
        load_line = next(n.lineno for n in tree.body if isinstance(n, ast.Assign) and ast.unparse(n.targets[0]) == 'g')
        guard_line = next(n.lineno for n in ast.walk(tree) if isinstance(n, ast.Constant) and n.value == 'metallicFactor')
        call_if = [n for n in tree.body if isinstance(n, ast.If) and ast.unparse(n.test) == 'not UNBAKED'
                   and any('apply_base_color_factors(g, CODE)' in ast.unparse(c) for c in ast.walk(n))]
        self.assertTrue(len(call_if) == 1 and load_line < call_if[0].lineno < guard_line)
        block, died = compile(ast.Module([call_if[0]], []), 'export7.py', 'exec'), []
        bad_doc = {'materials': [{'name': 'V16_37_hull', 'extras': {'base_color_factor': [True, 0.2, 0.2]}}]}
        exec(block, {'UNBAKED': False, 'export_map_policy': EMP, 'g': bad_doc, 'CODE': 'V16_37', 'die': died.append})
        exec(block, {'UNBAKED': True, 'export_map_policy': EMP, 'g': bad_doc, 'CODE': 'V16_37', 'die': died.append})
        self.assertEqual(len(died), 1)

    def test_h9_gunship_stencil_and_finish_parity(self):
        st = STACKS['hegemony']
        gunship = json.loads((ROOT / 'tools' / 'recipe' / 'ships' / 'hegemony_H9E_gunship.json').read_text(encoding='utf-8'))
        stencil = ''.join(ch for ch in str(gunship['cell']).upper() if ch in st._FONT)
        self.assertEqual(stencil, 'H9')
        self.assertNotEqual(stencil, 'H9HI')
        clean = dict(R209_LOOK_VARIANT='', R209_PAINT_VARIANT='', R209_STAGE1='')
        with patch.dict(os.environ, {**clean, 'R209_SHIP': 'hegemony_H9E.json'}):
            base_prof = st.for_ship('H9_23')
        with patch.dict(os.environ, {**clean, 'R209_SHIP': 'hegemony_H9E_gunship.json'}):
            gun_prof = st.for_ship('h_vanguard_g')
        self.assertIsNotNone(base_prof)
        self.assertIsNotNone(gun_prof)
        self.assertEqual((gun_prof.LAYERS, gun_prof.ZONES, gun_prof.AO_FLOOR),
                         (base_prof.LAYERS, base_prof.ZONES, base_prof.AO_FLOOR))

    def test_v16_variants_hull_number_and_finish_parity(self):
        st = STACKS['voidsworn']
        clean = dict(R209_LOOK_VARIANT='', R209_PAINT_VARIANT='', R209_STAGE1='')
        ships_dir = ROOT / 'tools' / 'recipe' / 'ships'
        with patch.dict(os.environ, {**clean, 'R209_SHIP': str(ships_dir / 'voidsworn_S10.json')}):
            base_prof = st.for_ship('V16_37')
            base_code = st.ship_code()
            base_atlas = st.decal_atlas(res=192)
        self.assertEqual(base_code, 'V16')
        zero_atlas = st.decal_atlas(res=192, code='V00')
        cell = 192 // st.DECAL_CELLS
        num_sl = (slice(cell, 2 * cell), slice(cell, 2 * cell))
        self.assertFalse(np.array_equal(base_atlas[num_sl], zero_atlas[num_sl]))
        for stem, code in (('voidsworn_S10_gunship', 'vs_penitent_g'), ('voidsworn_S10_lance', 'vs_penitent_l')):
            recipe_path = ships_dir / f'{stem}.json'
            recipe = json.loads(recipe_path.read_text(encoding='utf-8'))
            self.assertEqual((recipe['ship'], recipe['game_ship'], recipe['game_code'], recipe['sheet'], recipe['cell']),
                             (stem, code, code, 'voidsworn_S10', 'S10'))
            with patch.dict(os.environ, {**clean, 'R209_SHIP': str(recipe_path)}):
                prof = st.for_ship(code)
                self.assertEqual(st.ship_code(), 'V16')
                atlas_env = st.decal_atlas(res=192)
            atlas_direct = st.decal_atlas(res=192, code=code)
            self.assertIsNotNone(prof)
            self.assertEqual((prof.LAYERS, prof.ZONES, prof.AO_FLOOR, prof.BASE_COLOR_FACTOR,
                              prof.BEVEL_NORMAL, prof.EMISSIVE_ATLAS, prof.PARTS_EMISSIVE_ATLAS,
                              prof.DECALS, prof.panel_nodes.func, prof.panel_nodes.keywords),
                             (base_prof.LAYERS, base_prof.ZONES, base_prof.AO_FLOOR, base_prof.BASE_COLOR_FACTOR,
                              base_prof.BEVEL_NORMAL, base_prof.EMISSIVE_ATLAS, base_prof.PARTS_EMISSIVE_ATLAS,
                              base_prof.DECALS, base_prof.panel_nodes.func, base_prof.panel_nodes.keywords))
            self.assertTrue(np.array_equal(atlas_env, base_atlas))
            self.assertTrue(np.array_equal(atlas_direct, base_atlas))
            self.assertFalse(np.array_equal(atlas_direct[num_sl], zero_atlas[num_sl]))

    def test_v18_hybrid_payload_and_finish_parity(self):
        sheets_dir = str(ROOT / 'tools' / 'blender' / 'build_sheets')
        with patch.object(sys, 'path', [sheets_dir, *sys.path]):
            v18 = importlib.import_module('ships.voidsworn_V18')
        for rel in v18.HYBRID_FILES:
            shard = ROOT / 'tools' / 'blender' / 'build_sheets' / 'ships' / rel
            self.assertTrue(shard.is_file(), rel)
            self.assertLessEqual(shard.stat().st_size, 2 * 1024 * 1024, rel)
        rows = v18.payload()
        ext = [r for r in rows if r['role'] != 'interior']
        ins = [r for r in rows if r['role'] == 'interior']
        ntris = lambda r: len(r['F']) + int((r['F'][:, 3] >= 0).sum())
        ext_tris, in_tris = sum(map(ntris, ext)), sum(map(ntris, ins))
        self.assertEqual((len(ext), len(ins), ext_tris, in_tris, ext_tris + in_tris), (612, 54, 170844, 36732, 207576))
        st = STACKS['voidsworn']
        glow_rows = [r for r in ext if r['zone'] in st.GLOW]
        self.assertEqual((len(glow_rows), sum(map(ntris, glow_rows))), (26, 4868))
        by_zone = {}
        for r in glow_rows:
            by_zone[r['zone']] = by_zone.get(r['zone'], 0) + 1
        self.assertEqual(by_zone, {'sun_window': 11, 'glow': 10, 'ember': 4, 'embar': 1})
        clean = dict(R209_LOOK_VARIANT='', R209_PAINT_VARIANT='', R209_STAGE1='')
        recipe_path = ROOT / 'tools' / 'recipe' / 'ships' / 'voidsworn_V18.json'
        with patch.dict(os.environ, {**clean, 'R209_SHIP': str(recipe_path)}):
            prof = st.for_ship('V18_51')
            self.assertEqual(st.ship_code(), 'V18')
            self.assertEqual(prof.BASE_COLOR_FACTOR, {'hull': (0.25, 0.25, 0.25), 'parts': (0.31, 0.31, 0.31)})
            self.assertTrue(_W4_SUN(prof))

    def test_c14_hybrid_build_sheet_and_glow_parity(self):
        import importlib.util
        ships_dir = ROOT / 'tools' / 'recipe' / 'ships'
        recipe = json.loads((ships_dir / 'corsair_A19.json').read_text(encoding='utf-8'))
        self.assertEqual((recipe['ship'], recipe['game_ship'], recipe['game_code'], recipe['sheet'],
                          recipe['hull'], recipe['bake'], recipe['atlas'], recipe['cell']),
                         ('corsair_A19', 'c_reaver', 'C14s_23', 'corsair_A19', 'sheet_hull', 'stack', 2, 'A19'))
        st = STACKS['hullbreakers']
        clean = dict(R209_LOOK_VARIANT='', R209_PAINT_VARIANT='', R209_STAGE1='')
        with patch.dict(os.environ, {**clean, 'R209_SHIP': str(ships_dir / 'corsair_A19.json')}):
            self.assertIsNotNone(st.for_ship('C14s_23'))

        sheet_path = ROOT / 'tools' / 'blender' / 'build_sheets' / 'ships' / 'corsair_A19.py'
        bpy_stubs = dict(numpy=None, bpy=MagicMock(), bmesh=MagicMock(), mathutils=MagicMock(),
                         **{'mathutils.bvhtree': MagicMock(), 'mathutils.geometry': MagicMock()})
        with patch.dict(sys.modules, bpy_stubs):
            sp = importlib.util.spec_from_file_location('corsair_A19_no_np', sheet_path)
            mod_no_np = importlib.util.module_from_spec(sp); sp.loader.exec_module(mod_no_np)
            self.assertIsNone(mod_no_np.np)
            self.assertEqual(len(mod_no_np.HYBRID_FILES), 5)
            with self.assertRaises(RuntimeError):
                mod_no_np.install_hybrid(NS(), NS())

        # Pure-CPU mock of c14_hybrid/install.py + hullbreakers/stack.py + paint_stack.split()
        class _UVData:
            def foreach_set(self, attr, vals): self.attr, self.size = attr, len(vals)
        class _UVLayers(dict):
            def new(self, name='UVMap'): u = NS(name=name, data=_UVData()); self[name] = u; return u
        class _Mesh:
            def __init__(self, name):
                self.name, self.users, self.vertices, self.polygons = name, 1, [], _Polys()
                self.uv_layers, self.materials = _UVLayers(), []
            def from_pydata(self, v, _e, f): self.vertices, self.polygons = v, _Polys(f)
            def validate(self, verbose=False): return False
            def update(self): pass
            def normals_split_custom_set(self, normals): self.custom_normals = len(normals)
        class _Mods(dict):
            def new(self, name, kind): m = NS(name=name, type=kind); self[name] = m; return m
        class _BpyObj(dict):
            def __init__(self, name, data=None, otype='MESH'):
                super().__init__(); self.name, self.data, self.type = name, data, otype
                self.parent, self.modifiers = None, _Mods()
                self.matrix_world = NS(inverted=lambda: [[1, 0, 0, 0], [0, 1, 0, 0], [0, 0, 1, 0], [0, 0, 0, 1]])
        class _Coll:
            def __init__(self): self.objects = _CollObjs()
        class _CollObjs(list):
            def link(self, ob): self.append(ob)

        meshes_reg, objs_reg = {}, {}
        for tid in ('S4_turret', 'S5_turret'):
            objs_reg[tid] = _BpyObj(tid, None, 'EMPTY')
        coll, cin = _Coll(), _Coll()
        stale = _BpyObj('hull_fs_old', _Mesh('hull_fs_old')); coll.objects.link(stale); objs_reg[stale.name] = stale
        def _new_mesh(name): m = _Mesh(name); meshes_reg[name] = m; return m
        def _new_obj(name, data): o = _BpyObj(name, data); objs_reg[name] = o; return o
        def _rm_obj(ob, do_unlink=True):
            for c in (coll.objects, cin.objects):
                if ob in c: c.remove(ob)
            objs_reg.pop(ob.name, None)
            if ob.data is not None: ob.data.users = max(0, ob.data.users - 1)
        def _rm_mesh(m): meshes_reg.pop(m.name, None)
        fake_bpy = NS(
            data=NS(meshes=NS(new=_new_mesh, remove=_rm_mesh), objects=type('_OM', (dict,), {'new': staticmethod(_new_obj), 'remove': staticmethod(_rm_obj)})(objs_reg)),
            context=NS(view_layer=NS(update=lambda: None), scene=NS(objects=[])),
        )
        sp_inst = importlib.util.spec_from_file_location('c14_hybrid_install_ut', sheet_path.parent / 'c14_hybrid' / 'install.py')
        inst = importlib.util.module_from_spec(sp_inst); sp_inst.loader.exec_module(inst)
        K = NS(
            length=9.5, coll=coll, cin=cin, xunits={stale.name: 1}, _pending=[1], _slit_cands=[1],
            finish=lambda: (_ for _ in ()).throw(AssertionError('legacy finish must not run')),
            features=[dict(id=fid, pos=(0, 0, 0)) for fid in inst.MOVED],
            fitdata=[dict(id=fid, apertures=[dict(pos=(0, 0, 0), dir=(0, 0, 1))]) for fid in inst.MOVED],
            points=[dict(name=nm, pos=(0, 0, 0)) for nm in inst.POINTS],
            masses=[],
        )
        K.mass = lambda label, ob, zone, src='': K.masses.append((label, ob.name, zone, src))
        kit = NS(mat=lambda z: _Mat(z))
        with patch.dict(sys.modules, {'bpy': fake_bpy}):
            inst.install(K, kit, ['hull.npz', 'fittings.npz', 'interior.npz'])
        K.finish()  # must now be a no-op
        ext_objs, in_objs = list(coll.objects), list(cin.objects)
        self.assertTrue(K.interior_kit_off)
        self.assertEqual((len(ext_objs), len(in_objs)), (127, 21))
        self.assertFalse(any(o.name.startswith('hull_fs_') for o in ext_objs))
        ext_tris = sum(len(o.data.polygons) for o in ext_objs)
        int_tris = sum(len(o.data.polygons) for o in in_objs)
        self.assertEqual((ext_tris, int_tris, ext_tris + int_tris), (137412, 61428, 198840))
        covered, micro = set(st.ZONES) | set(st.GLOW), set(st.MICRO_BY_ZONE)
        for o in ext_objs:
            mname = o.data.materials[0].name
            self.assertIn(mname, covered)
            self.assertIn(mname, micro)
            self.assertIn('UVMap', o.data.uv_layers)
        by_name = {o.name: o for o in ext_objs}
        skin = by_name['A19_hull_hull_core_soot'].modifiers['skin']
        self.assertEqual((skin.type, skin.thickness, skin.offset, skin.use_rim, skin.use_rim_only),
                         ('SOLIDIFY', inst.WALL, -1.0, True, True))
        self.assertEqual(len(K.masses), len(inst.MASSES))
        for tid in ('S4', 'S5'):
            turns = [o for o in ext_objs if o.get('grp') == tid and o.get('role') == 'turn']
            self.assertTrue(turns and all(o.parent is objs_reg[tid + '_turret'] and o.get('turret') == 1 for o in turns))
        self.assertEqual({p['name']: p['pos'] for p in K.points}, inst.POINTS)
        prev_glow = set(PS.GLOW_ZONES)
        try:
            PS.GLOW_ZONES = set(st.GLOW)
            H, P, G, I = PS.split(NS(objects=ext_objs + in_objs))
        finally:
            PS.GLOW_ZONES = prev_glow
        glow_tris = sum(len(o.data.polygons) for o in G)
        expected_glow_names = {
            *(f'A19_E{i}_throat_{z}_{z}' for i in (1, 2, 3) for z in ('glow', 'ember')),
            *(f'A19_L{i}_lens_light' for i in range(7)),
        }
        self.assertEqual({o.name for o in G}, expected_glow_names)
        self.assertEqual((len(G), glow_tris, len(I), len(H) + len(P) + len(G)), (13, 2596, 21, 127))
        self.assertTrue(all(len(o.data.polygons) > 0 for o in G))

    def test_i16_hybrid_build_sheet_and_finish_parity(self):
        import hashlib
        ships_dir = ROOT / 'tools' / 'recipe' / 'ships'
        recipe_path = ships_dir / 'ithar_GA1.json'
        recipe = json.loads(recipe_path.read_text(encoding='utf-8'))
        self.assertEqual((recipe['ship'], recipe['game_ship'], recipe['game_code'], recipe['sheet'],
                          recipe['cell'], recipe['atlas'], recipe['diet'], recipe['bake']),
                         ('ithar_GA1', 'i_carrier', 'I16_11', 'ithar_GA1', 'GA1', 2, 0, 'stack'))
        # Plain-Python (numpy-free) import check and pinned payload SHA-256 verification.
        sheet_dir = str(ROOT / 'tools' / 'blender' / 'build_sheets' / 'ships')
        sys.modules.pop('ithar_GA1', None)
        with patch.dict(sys.modules, {'numpy': None}), patch.object(sys, 'path', [sheet_dir, *sys.path]):
            ga1 = importlib.import_module('ithar_GA1')
            self.assertIsNone(ga1.np)
            self.assertEqual(ga1.HYBRID_FILES, (
                'i16_hybrid/hull.npz', 'i16_hybrid/fittings.npz',
                'i16_hybrid/rooms.npz', 'i16_hybrid/machines.npz',
            ))
        sys.modules.pop('ithar_GA1', None)
        expected_sha = {
            'i16_hybrid/hull.npz': '06ea29a754668023132ebcaabb851ac04038371b289c11e73a63126994645a64',
            'i16_hybrid/fittings.npz': '72e36b2d778777f14f123d4d391b363098e0c25d912f45c97cb694e3cd2a5bcd',
            'i16_hybrid/rooms.npz': 'fd9c5782727770da1b4188cb576ba915b244b3b4309f38bcc2481c51d85262f9',
            'i16_hybrid/machines.npz': '544cd9660391b91f3488818ffe6bdeee3b34a1429f73209a40a7800ccb0b4548',
        }
        light_zone, light_tris, light_objs = 3, 0, []
        for rel, want_sha in expected_sha.items():
            p = ROOT / 'tools' / 'blender' / 'build_sheets' / 'ships' / rel
            raw = p.read_bytes()
            self.assertLessEqual(len(raw), 2_000_000)
            self.assertEqual(hashlib.sha256(raw).hexdigest(), want_sha)
            with np.load(p, allow_pickle=False) as d:
                for i, name in enumerate(d['names']):
                    z = d[f'z{i}']
                    if str(name).endswith('_light'):
                        self.assertTrue(np.all(z == light_zone), name)
                        light_tris += len(z)
                        light_objs.append(str(name))
                    else:
                        self.assertFalse(np.any(z == light_zone), name)
        self.assertEqual(len(light_objs), 8)
        self.assertEqual(light_tris, 3220)
        # Wave 4 Glasswrights finish parity with GP1 (I15_11) and anchor CD5 (I8_37) isolation.
        st = STACKS['ithar']
        clean = dict(R209_LOOK_VARIANT='', R209_PAINT_VARIANT='', R209_STAGE1='')
        with patch.dict(os.environ, {**clean, 'R209_SHIP': str(ships_dir / 'ithar_GP1.json')}):
            gp1_prof = st.for_ship('I15_11')
        with patch.dict(os.environ, {**clean, 'R209_SHIP': str(recipe_path)}):
            ga1_prof = st.for_ship('I16_11')
        self.assertIsNotNone(ga1_prof)
        self.assertEqual((ga1_prof.PEARL_METAL, ga1_prof.EMISSIVE_STRENGTH, ga1_prof.PARTS_EMISSIVE_ATLAS,
                          ga1_prof.AO_FLOOR, ga1_prof.AUTHORED_EXTRAS),
                         (gp1_prof.PEARL_METAL, gp1_prof.EMISSIVE_STRENGTH, gp1_prof.PARTS_EMISSIVE_ATLAS,
                          gp1_prof.AO_FLOOR, gp1_prof.AUTHORED_EXTRAS))
        for v in VARIANTS:
            with patch.dict(os.environ, {**clean, 'R209_SHIP': str(recipe_path), **v}):
                self.assertIsNone(st.for_ship('I16_11'))
        with patch.dict(os.environ, {**clean, 'R209_SHIP': str(ships_dir / 'ithar_CD5.json')}):
            self.assertIsNone(st.for_ship('I8_37'))

    def test_i11_lancet_hybrid_contract_and_finish_parity(self):
        import hashlib, runpy
        sheet_path = ROOT / 'tools' / 'blender' / 'build_sheets' / 'ships' / 'ithar_GL1.py'
        with patch.dict(sys.modules, {'numpy': None}):
            ns = runpy.run_path(str(sheet_path))
        self.assertIsNone(ns['np'])
        self.assertEqual(ns['HYBRID_CONTRACT'], 'i11_hybrid/i11_contract.json')
        self.assertEqual(len(ns['HYBRID_FILES']), 7)
        self.assertEqual(len(ns['skin'](0.4, 0.3)), 3)
        ships_dir = sheet_path.parent
        contract = json.loads((ships_dir / ns['HYBRID_CONTRACT']).read_text(encoding='utf-8'))
        recipe_path = ROOT / 'tools' / 'recipe' / 'ships' / 'ithar_GL1.json'
        recipe = json.loads(recipe_path.read_text(encoding='utf-8'))
        self.assertEqual((recipe['ship'], recipe['sheet'], recipe['game_ship'], recipe['game_code'],
                          recipe['atlas'], recipe['cell']),
                         ('ithar_GL1', 'ithar_GL1', 'i_blade', 'I11_37', 2, 'GL1'))
        self.assertEqual((contract['code'], contract['sheet'], contract['game_ship'],
                          contract['scene']['r209_length_world']),
                         ('I11_37', 'ithar_GL1', 'i_blade', 9.5))
        light_idx = ns['ZONES'].index('gw_light')
        mosaic_idx = ns['ZONES'].index('gw_mosaic')
        glow_objs, mosaic_tris, stray_glow = {}, 0, []
        for rel in ns['HYBRID_FILES']:
            p = ships_dir / rel
            raw = p.read_bytes()
            self.assertLessEqual(len(raw), 2_000_000)
            self.assertEqual(hashlib.sha256(raw).hexdigest(), contract['packet_sha256'][p.stem])
            with np.load(p, allow_pickle=False) as d:
                for i, raw_name in enumerate(d['names']):
                    name, z = str(raw_name), d[f'z{i}']
                    n_light = int((z == light_idx).sum())
                    if name.endswith('_light'):
                        self.assertEqual(n_light, len(z), name)
                        glow_objs[name] = n_light
                    elif n_light:
                        stray_glow.append((name, n_light))
                    if name == 'weave_crystal':
                        mosaic_tris += int((z == mosaic_idx).sum())
        self.assertEqual(stray_glow, [])
        self.assertEqual((len(glow_objs), sum(glow_objs.values()), mosaic_tris), (10, 14449, 64512))
        st = STACKS['ithar']
        clean = dict(R209_LOOK_VARIANT='', R209_PAINT_VARIANT='', R209_STAGE1='')
        with patch.dict(os.environ, {**clean, 'R209_SHIP': str(recipe_path)}):
            prof = st.for_ship('I11_37')
        self.assertIsNotNone(prof)
        self.assertEqual((prof.PEARL_METAL, prof.EMISSIVE_STRENGTH, prof.PARTS_EMISSIVE_ATLAS, prof.AO_FLOOR),
                         (0.0, 0.85, True, 0.28))
        for v in VARIANTS:
            with patch.dict(os.environ, {**clean, 'R209_SHIP': str(recipe_path), **v}):
                self.assertIsNone(st.for_ship('I11_37'))
        with patch.dict(os.environ, {**clean, 'R209_SHIP': str(ROOT / 'tools' / 'recipe' / 'ships' / 'ithar_CD5.json')}):
            self.assertIsNone(st.for_ship('I8_37'))

    def test_v1br_hybrid_payload_and_finish_parity(self):
        import importlib.util
        sheet_path = ROOT / 'tools' / 'blender' / 'build_sheets' / 'ships' / 'voidsworn_S8.py'
        with patch.dict(sys.modules, {'numpy': None}):
            sp = importlib.util.spec_from_file_location('voidsworn_S8_no_np', sheet_path)
            mod_no_np = importlib.util.module_from_spec(sp); sp.loader.exec_module(mod_no_np)
            self.assertIsNone(mod_no_np.np)
            self.assertEqual(len(mod_no_np.HYBRID_FILES), 8)
            with self.assertRaises(ModuleNotFoundError):
                mod_no_np.payload()

        sheets_dir = str(ROOT / 'tools' / 'blender' / 'build_sheets')
        with patch.object(sys, 'path', [sheets_dir, *sys.path]):
            s8 = importlib.import_module('ships.voidsworn_S8')
        for rel in s8.HYBRID_FILES:
            shard = ROOT / 'tools' / 'blender' / 'build_sheets' / 'ships' / rel
            self.assertTrue(shard.is_file(), rel)
            self.assertLessEqual(shard.stat().st_size, 2 * 1024 * 1024, rel)
        rows = s8.payload()
        ext = [r for r in rows if r['role'] != 'interior']
        ins = [r for r in rows if r['role'] == 'interior']
        ntris = lambda r: len(r['F']) + int((r['F'][:, 3] >= 0).sum())
        ext_tris, in_tris = sum(map(ntris, ext)), sum(map(ntris, ins))
        self.assertEqual((len(ext), len(ins), ext_tris, in_tris, ext_tris + in_tris), (437, 57, 416086, 40856, 456942))
        self.assertEqual(s8.TRIANGLES, 456942)
        st = STACKS['voidsworn']
        covered = set(st.ZONES) | set(st.GLOW)
        self.assertEqual({r['zone'] for r in ext} - covered, set())
        glow_rows = [r for r in ext if r['zone'] in st.GLOW]
        self.assertEqual((len(glow_rows), sum(map(ntris, glow_rows))), (30, 6392))
        by_zone = {}
        for r in glow_rows:
            by_zone[r['zone']] = by_zone.get(r['zone'], 0) + 1
        self.assertEqual(by_zone, {'ember': 12, 'glow': 7, 'sun_tip': 7, 'sun_window': 4})

        # Verify paint_stack.split isolates all 30 standalone glow objects without dropping any glow faces.
        mock_objs = [_Obj(r['name'].replace('_bezel_', '_recess_frame_'), r['role'], r['zone'], part_kind=r['kind'])
                     for r in rows]
        for o, r in zip(mock_objs, rows):
            o.data.polygons = _Polys(range(ntris(r)))
        prev_glow = set(PS.GLOW_ZONES)
        try:
            PS.GLOW_ZONES = set(st.GLOW)
            H, P, G, I = PS.split(NS(objects=mock_objs))
        finally:
            PS.GLOW_ZONES = prev_glow
        self.assertEqual((len(H) + len(P) + len(G), len(G), len(I), sum(len(o.data.polygons) for o in G)),
                         (437, 30, 57, 6392))

        clean = dict(R209_LOOK_VARIANT='', R209_PAINT_VARIANT='', R209_STAGE1='')
        recipe_path = ROOT / 'tools' / 'recipe' / 'ships' / 'voidsworn_S8.json'
        recipe = json.loads(recipe_path.read_text(encoding='utf-8'))
        self.assertEqual((recipe['ship'], recipe['game_ship'], recipe['game_code'], recipe['sheet'],
                          recipe['hull'], recipe['bake'], recipe['atlas'], recipe['cell']),
                         ('voidsworn_S8', 'ascendant', 'V1b_r_23', 'voidsworn_S8', 'sheet_hull', 'stack', 2, 'S8'))
        with patch.dict(os.environ, {**clean, 'R209_SHIP': str(recipe_path)}):
            prof = st.for_ship('V1b_r_23')
            self.assertEqual(st.ship_code(), 'V1b')
            self.assertEqual(prof.BASE_COLOR_FACTOR, {'hull': (0.25, 0.25, 0.25), 'parts': (0.31, 0.31, 0.31)})
            self.assertTrue(_W4_SUN(prof))

    def test_i14_hybrid_build_sheet_and_finish_parity(self):
        import hashlib
        ships_dir = ROOT / 'tools' / 'recipe' / 'ships'
        recipe_path = ships_dir / 'ithar_GS1.json'
        recipe = json.loads(recipe_path.read_text(encoding='utf-8'))
        self.assertEqual((recipe['ship'], recipe['game_ship'], recipe['game_code'], recipe['sheet'],
                          recipe['cell'], recipe['atlas'], recipe['diet'], recipe['bake']),
                         ('ithar_GS1', 'i_wisp', 'I14_23', 'ithar_GS1', 'GS1', 2, 0, 'stack'))
        # Plain-Python (numpy-free) import check and pinned payload SHA-256 verification.
        sheet_dir = str(ROOT / 'tools' / 'blender' / 'build_sheets' / 'ships')
        sys.modules.pop('ithar_GS1', None)
        with patch.dict(sys.modules, {'numpy': None}), patch.object(sys, 'path', [sheet_dir, *sys.path]):
            gs1 = importlib.import_module('ithar_GS1')
            self.assertIsNone(gs1.np)
            self.assertEqual(gs1.HYBRID_FILES, (
                'i14_hybrid/glass.npz', 'i14_hybrid/ribbons.npz',
                'i14_hybrid/fittings.npz', 'i14_hybrid/rooms.npz',
            ))
            with self.assertRaises(RuntimeError):
                gs1.payload('i14_hybrid/glass.npz')
        sys.modules.pop('ithar_GS1', None)
        expected_sha = {
            'i14_hybrid/glass.npz': '451ed48266cfbc072313792f605e78ba10d51d4d802cf24e9fb09acdbc72f480',
            'i14_hybrid/ribbons.npz': '8ea405695299d2c11b0359bd4c08b3dfcffafa50600baa7a278423249f8a0ad5',
            'i14_hybrid/fittings.npz': 'a10d555c841816efe7362a00710671637cab423d8a55505c325126facd089318',
            'i14_hybrid/rooms.npz': '67aabea10c07a2b745eab1df8424515b4227c462a2f9130896026858e3a93cb4',
        }
        light_zone, light_tris, light_objs = 3, 0, []
        for rel, want_sha in expected_sha.items():
            p = ROOT / 'tools' / 'blender' / 'build_sheets' / 'ships' / rel
            raw = p.read_bytes()
            self.assertLessEqual(len(raw), 2_000_000)
            self.assertEqual(hashlib.sha256(raw).hexdigest(), want_sha)
            with np.load(p, allow_pickle=False) as d:
                for i, name in enumerate(d['names']):
                    z = d[f'z{i}']
                    if str(name).endswith('_light'):
                        self.assertTrue(np.all(z == light_zone), name)
                        light_tris += len(z)
                        light_objs.append(str(name))
                    else:
                        self.assertFalse(np.any(z == light_zone), name)
        self.assertEqual((len(light_objs), light_tris), (24, 22656))
        # Wave 4 Glasswrights finish parity with GP1 (I15_11) and anchor CD5 (I8_37) isolation.
        st = STACKS['ithar']
        clean = dict(R209_LOOK_VARIANT='', R209_PAINT_VARIANT='', R209_STAGE1='')
        with patch.dict(os.environ, {**clean, 'R209_SHIP': str(ships_dir / 'ithar_GP1.json')}):
            gp1_prof = st.for_ship('I15_11')
        with patch.dict(os.environ, {**clean, 'R209_SHIP': str(recipe_path)}):
            gs1_prof = st.for_ship('I14_23')
        self.assertIsNotNone(gs1_prof)
        self.assertEqual((gs1_prof.PEARL_METAL, gs1_prof.EMISSIVE_STRENGTH, gs1_prof.PARTS_EMISSIVE_ATLAS,
                          gs1_prof.AO_FLOOR, gs1_prof.AUTHORED_EXTRAS),
                         (gp1_prof.PEARL_METAL, gp1_prof.EMISSIVE_STRENGTH, gp1_prof.PARTS_EMISSIVE_ATLAS,
                          gp1_prof.AO_FLOOR, gp1_prof.AUTHORED_EXTRAS))
        for v in VARIANTS:
            with patch.dict(os.environ, {**clean, 'R209_SHIP': str(recipe_path), **v}):
                self.assertIsNone(st.for_ship('I14_23'))
        with patch.dict(os.environ, {**clean, 'R209_SHIP': str(ships_dir / 'ithar_CD5.json')}):
            self.assertIsNone(st.for_ship('I8_37'))

    def test_c16_hybrid_build_sheet_and_glow_parity(self):
        import importlib.util
        ships_dir = ROOT / 'tools' / 'recipe' / 'ships'
        recipe = json.loads((ships_dir / 'corsair_A20.json').read_text(encoding='utf-8'))
        self.assertEqual((recipe['ship'], recipe['game_ship'], recipe['game_code'], recipe['sheet'],
                          recipe['hull'], recipe['bake'], recipe['atlas'], recipe['cell']),
                         ('corsair_A20', 'c_hulk', 'C16s_23', 'corsair_A20', 'sheet_hull', 'stack', 2, 'A20'))
        st = STACKS['hullbreakers']
        clean = dict(R209_LOOK_VARIANT='', R209_PAINT_VARIANT='', R209_STAGE1='')
        with patch.dict(os.environ, {**clean, 'R209_SHIP': str(ships_dir / 'corsair_A20.json')}):
            self.assertIsNotNone(st.for_ship('C16s_23'))

        sheet_path = ROOT / 'tools' / 'blender' / 'build_sheets' / 'ships' / 'corsair_A20.py'
        with patch.dict(sys.modules, {'numpy': None}):
            sp = importlib.util.spec_from_file_location('corsair_A20_no_np', sheet_path)
            mod_no_np = importlib.util.module_from_spec(sp); sp.loader.exec_module(mod_no_np)
            self.assertEqual((mod_no_np.CODE, mod_no_np.LENGTH, len(mod_no_np.HYBRID_FILES)),
                             ('corsair_A20', 16.5, 6))
            for rel in mod_no_np.HYBRID_FILES:
                shard = sheet_path.parent / rel
                self.assertTrue(shard.is_file(), rel)
                self.assertLessEqual(shard.stat().st_size, 2 * 1024 * 1024, rel)

        # Pure-CPU mock of c16_hybrid/install.py + hullbreakers/stack.py + paint_stack.split()
        class _UVData:
            def foreach_set(self, attr, vals): self.attr, self.size = attr, len(vals)
        class _UVLayers(dict):
            def new(self, name='UVMap'): u = NS(name=name, data=_UVData()); self[name] = u; return u
        class _Mesh:
            def __init__(self, name):
                self.name, self.users, self.vertices, self.polygons = name, 1, [], _Polys()
                self.uv_layers, self.materials = _UVLayers(), []
            def from_pydata(self, v, _e, f): self.vertices, self.polygons = v, _Polys(f)
            def validate(self, verbose=False): return False
            def update(self): pass
            def normals_split_custom_set(self, normals): self.custom_normals = len(normals)
        class _Mods(dict):
            def new(self, name, kind): m = NS(name=name, type=kind); self[name] = m; return m
        class _BpyObj(dict):
            def __init__(self, name, data=None, otype='MESH'):
                super().__init__(); self.name, self.data, self.type = name, data, otype
                self.parent, self.modifiers = None, _Mods()
                self.matrix_world = NS(inverted=lambda: [[1, 0, 0, 0], [0, 1, 0, 0], [0, 0, 1, 0], [0, 0, 0, 1]])
        class _Coll:
            def __init__(self): self.objects = _CollObjs()
        class _CollObjs(list):
            def link(self, ob): self.append(ob)

        meshes_reg, objs_reg, mats_reg = {}, {}, {}
        for tid in ('T1_turret', 'T2_turret'):
            objs_reg[tid] = _BpyObj(tid, None, 'EMPTY')
        coll, cin = _Coll(), _Coll()
        stale = _BpyObj('hull_fs_old', _Mesh('hull_fs_old')); coll.objects.link(stale); objs_reg[stale.name] = stale
        def _new_mesh(name): m = _Mesh(name); meshes_reg[name] = m; return m
        def _new_obj(name, data): o = _BpyObj(name, data); objs_reg[name] = o; return o
        def _new_mat(name): m = _Mat(name); mats_reg[name] = m; return m
        def _rm_obj(ob, do_unlink=True):
            for c in (coll.objects, cin.objects):
                if ob in c: c.remove(ob)
            objs_reg.pop(ob.name, None)
            if ob.data is not None: ob.data.users = max(0, ob.data.users - 1)
        def _rm_mesh(m): meshes_reg.pop(m.name, None)
        fake_bpy = NS(
            data=NS(
                meshes=NS(new=_new_mesh, remove=_rm_mesh),
                materials=type('_MM', (dict,), {'new': staticmethod(_new_mat)})(mats_reg),
                objects=type('_OM', (dict,), {'new': staticmethod(_new_obj), 'remove': staticmethod(_rm_obj)})(objs_reg),
            ),
            context=NS(view_layer=NS(update=lambda: None), scene=NS(objects=[])),
        )
        sp_inst = importlib.util.spec_from_file_location('c16_hybrid_install_ut', sheet_path.parent / 'c16_hybrid' / 'install.py')
        inst = importlib.util.module_from_spec(sp_inst); sp_inst.loader.exec_module(inst)
        K = NS(length=16.5, coll=coll, cin=cin, xunits={stale.name: 1}, masses=[])
        K.mass = lambda label, ob, zone, src='': K.masses.append((label, ob.name, zone, src))
        machines_set = ('gun', 'spinal', 'rack', 'tube', 'engine', 'thruster',
                        'claw', 'claw_arm', 'prong', 'antenna', 'dish', 'bow_launcher')
        kit = NS(mat=lambda z: _Mat(z), HP=NS(MACHINES=machines_set))
        orig_helper = inst.helper
        bay_calls = []
        def _fake_helper(path):
            if path.name == 'interior_kit.py':
                return NS(BAY_PROFILES={'hullbreakers': {}}, bay_finish=lambda *a: bay_calls.append(a))
            return orig_helper(path)
        with patch.dict(sys.modules, {'bpy': fake_bpy}), patch.object(inst, 'helper', _fake_helper):
            inst.install(K, kit, ['hull.npz', 'fittings.npz', 'interior.npz'])
        self.assertEqual(len(bay_calls), 1)
        ext_objs, in_objs = list(coll.objects), list(cin.objects)
        self.assertTrue(K.interior_kit_off)
        self.assertEqual((len(ext_objs), len(in_objs)), (154, 68))
        self.assertFalse(any(o.name.startswith('hull_fs_') for o in ext_objs))
        ntris = lambda o: sum(len(f) - 2 for f in o.data.polygons)
        ext_tris = sum(ntris(o) for o in ext_objs)
        int_tris = sum(ntris(o) for o in in_objs)
        self.assertEqual((ext_tris, int_tris, ext_tris + int_tris), (144242, 68042, 212284))
        covered, micro = set(st.ZONES) | set(st.GLOW), set(st.MICRO_BY_ZONE)
        for o in ext_objs:
            mname = o.data.materials[0].name
            self.assertIn(mname, covered)
            self.assertIn(mname, micro)
            self.assertIn('UVMap', o.data.uv_layers)
        by_name = {o.name: o for o in ext_objs}
        shell = by_name['A20_hull_core_hull__soot'].modifiers['shell']
        self.assertEqual((shell.type, shell.thickness, shell.offset, shell.use_rim, shell.use_rim_only),
                         ('SOLIDIFY', inst.WALL, -1.0, True, True))
        self.assertEqual({m[0] for m in K.masses}, {
            'hull_core', 'well_rim_p', 'well_rim_s', 'wing_shell_p', 'wing_shell_s',
            'bow_root', 'bow_shell', 'tier_fore', 'tier_aft',
        })
        for tid in ('T1', 'T2'):
            turns = [o for o in ext_objs if o.get('grp') == tid and o.get('role') == 'turn']
            self.assertEqual(len(turns), 6)
            self.assertTrue(all(o.parent is objs_reg[tid + '_turret'] and o.get('turret') == 1 for o in turns))
        machine_groups = sorted({o.get('grp') for o in ext_objs if o.get('machine')})
        self.assertEqual(len(machine_groups), 22)
        prev_glow = set(PS.GLOW_ZONES)
        try:
            PS.GLOW_ZONES = set(st.GLOW)
            H, P, G, I = PS.split(NS(objects=ext_objs + in_objs))
        finally:
            PS.GLOW_ZONES = prev_glow
        glow_tris = sum(ntris(o) for o in G)
        expected_glow_names = {
            *(f'A20_E{i}_body_engine_{z}' for i in (1, 2, 3, 4, 5) for z in ('glow', 'ember')),
            *(f'A20_L{i}_body_lamp_light' for i in (0, 1, 2, 3, 4, 6, 7, 8, 9, 10, 11, 12)),
            *(f'A20_flight_light_{lid}_body_lamp_light' for lid in inst.FLIGHT_LAMPS),
        }
        self.assertEqual({o.name for o in G}, expected_glow_names)
        self.assertEqual((len(H), len(P), len(G), glow_tris, len(I)), (19, 105, 30, 2544, 68))
        self.assertTrue(all(len(o.data.polygons) > 0 for o in G))

if __name__ == '__main__': unittest.main()
