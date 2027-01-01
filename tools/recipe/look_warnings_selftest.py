# Issue 3069 (R555, R556; Ryan Dec 6 2026: "Yes make all those limit changes", "anything that's artificially limiting our
# capabilities for no reason, we need to get rid of"): look numbers are warnings, map bands are floors, the Glasswright
# bare-glass cap is gone, and a part may be more detailed than its hull. Plain Python (numpy, Pillow; no Blender), so CI runs
# it (contrib/opus/tools/look_warnings_tests.js). Each planted case must behave:
#   export check, end to end (tools/recipe/check_export.py on the C19_51 fixture glb, painted here with flat trim maps):
#     painted          the fixture as painted, maps at the floor                          must PASS (the control)
#     map_over         maps 4x over the band floor                                        must PASS, "over the ... floor (allowed" line
#     map_under        maps half the band floor                                           must FAIL "maps under the"
#     wall_02          the faction's wall colour 0.2 (table and room agree)               must PASS with a WARNING (wall value guide)
#     tint_off         one room's wall albedo off the faction table (under WALL_MAX)      must PASS with a WARNING (off the faction table)
#     emission_04      one room's trim light 0.4                                          must PASS with a WARNING (emission guide)
#     trim_mask        a trim+mask pilot ship (V16_37, ship json trim_mask), maps far     must PASS with its pilot notes
#                      under the floor, the report naming a sheet and a mask
#     trim_mask_none   the same with no mask maps listed                                  must FAIL "no trim_mask mask maps"
#     trim_unmarked    the same small maps without the pilot mark                         must FAIL "maps under the"
#     trim_third_hull  the mark on a hull outside R554's two (C19_51)                     must FAIL "pilots it on V16_37 and I15_11
#                      only", and its maps are still held to the floor (trim_third_floor)
#   kit caps, unit (the kit files loaded with a stand-in bpy):
#     slits_05         a Hullbreaker slit tint at 0.5                                     a WARNING line, slit_material does not refuse
#     glass_08         a Glasswright hull at 0.8 bare glass                               mosaic_gate returns, prints a report line
#     frost            Sunward frost marks over 6 percent                                  ok stays True, a WARNING line
#     density_over     a part type twice the hull's density                               not flagged
#     density_under    a part type at half the hull's density                             flagged (the lower side stays)
#     room_wall        interior_trim.wall_warning at 0.2 and fit_strength area_fit False  a warning line; the strength as written
#     room_light       fit_strength fitting a trim down (issue 3095)                     prints its before and after strength
#     full_crops       build_sheets/full_crops.py beside a 1280 x 720 sheet (issue 3095)  one trimmed full-size crop, tiny views skipped
#   tangent_nan        test_check_export_tangent_nan.py (issue 4908): a face with no area, a lost tangent frame    all its cases pass
# usage: python look_warnings_selftest.py      (exit 0 when every case behaves)
import contextlib, copy, gzip, importlib.util, io, json, os, shutil, struct, sys, tempfile, types, unittest

HERE = os.path.dirname(os.path.abspath(__file__)); REPO = os.path.normpath(os.path.join(HERE, '..', '..'))
KITS = os.path.join(REPO, 'tools', 'blender', 'kits'); SHARED = os.path.join(KITS, 'shared')
sys.path[:0] = [HERE, SHARED]
import numpy as np
from PIL import Image
import check_export as CE, interior_trim as IT
from glb_io import read_glb

bad = 0


def ok(cond, msg):
    global bad
    bad += not cond
    print(('ok  ' if cond else 'WRONG'), msg)


def write_glb(path, g, blob):
    js = json.dumps(g, separators=(',', ':')).encode(); js += b' ' * (-len(js) % 4); blob = blob + b'\0' * (-len(blob) % 4)
    open(path, 'wb').write(struct.pack('<III', 0x46546C67, 2, 28 + len(js) + len(blob)) + struct.pack('<II', len(js), 0x4E4F534A)
                           + js + struct.pack('<II', len(blob), 0x004E4942) + blob)


CODE = 'C19_51'; SHIP = os.path.join(HERE, 'ships', 'corsair_A16.json'); FAC = 'corsair'
GREY = 128; GREY_LIN = ((GREY / 255 + 0.055) / 1.055) ** 2.4      # the flat trim base map's linear mean


def png(path, size, value=GREY):
    Image.new('RGB', (size, size), (value, value, value)).save(path)


def export(d, size=256, floor=256, wall=None, lit=None, trim_mask=None, code=CODE):
    """the C19_51 fixture glb as a painted export: hull and parts maps at size, the report's floor, every room a corsair
    wall painted with flat trim maps (wall: the room albedo, default the table's own; lit: one room's trim light), and, for
    the pilot, the report's trim_mask block; code renames the hull (the fixture carried as a pilot identity, R554)"""
    os.makedirs(d, exist_ok=True)
    with gzip.open(os.path.join(REPO, 'godot', 'fx', 'test', 'fixtures', 'C19_51_unbaked.glb.gz')) as f:
        raw = f.read()
    tmp = os.path.join(d, '_src.glb'); open(tmp, 'wb').write(raw); g, blob = read_glb(tmp); os.remove(tmp)
    if code != CODE: g = json.loads(json.dumps(g).replace(CODE, code))
    g['asset']['extras']['unbaked'] = False
    maps = [f'{code}_{r}.png' for r in ('base', 'orm', 'normal')]
    trims = ['trim_base.png', 'trim_orm.png', 'trim_normal.png', 'trim_emission.png']
    g['images'] = [dict(uri=u) for u in maps + trims]
    g['textures'] = [dict(source=i) for i in range(len(g['images']))]
    for u in maps: png(os.path.join(d, u), size)
    png(os.path.join(d, 'trim_base.png'), 8); png(os.path.join(d, 'trim_orm.png'), 8, 255); png(os.path.join(d, 'trim_normal.png'), 8)
    png(os.path.join(d, 'trim_emission.png'), 8, 255)      # linear mean 1.0, so a room's light is its factor x strength
    root = next(n for n in g['nodes'] if n.get('name') == code); contract = root['extras']['voidsworn_destruct']
    ref = np.array(IT.faction_interior(FAC)['roles']['wall'], float) * np.array(IT.faction_interior(FAC).get('zone_tint', {}).get('hangar', (1, 1, 1)))
    alb = ref if wall is None else np.full(3, wall)
    rooms = [m for m in g['materials'] if m['name'].startswith(code + '_inside_') and m['name'] != code + '_inside_skin']
    for i, m in enumerate(rooms):
        m['pbrMetallicRoughness'] = dict(baseColorFactor=[float(c) / GREY_LIN for c in alb] + [1], baseColorTexture=dict(index=3),
                                         metallicRoughnessTexture=dict(index=4), metallicFactor=0.0, roughnessFactor=1.0)
        m['normalTexture'] = dict(index=5); m['occlusionTexture'] = dict(index=4)
        m['extras'] = dict(interior_role='wall', interior_zone='hangar'); contract['interior_roles'][m['name']] = 'wall'
        m.pop('extensions', None); m['emissiveFactor'] = [0, 0, 0]
        if lit is not None and i == 0:
            m['emissiveTexture'] = dict(index=6); m['emissiveFactor'] = [1, 1, 1]
            m['extensions'] = dict(KHR_materials_emissive_strength=dict(emissiveStrength=float(lit)))
    write_glb(os.path.join(d, code + '.glb'), g, blob)
    c = {}
    for n in g['nodes']:
        ex = n.get('extras') or {}
        if ex.get('kind') and str(n.get('name', '')).startswith('hp_'): c[ex['kind']] = c.get(ex['kind'], 0) + 1
    json.dump(dict(hardpoints=c, breaches=c.get('breach', 0), cls='Battle-barge'), open(os.path.join(d, 'manifest_entry.json'), 'w'))
    rep = dict(maps_target=floor)
    if trim_mask is not None: rep['trim_mask'] = trim_mask
    json.dump(rep, open(os.path.join(d, code + '_export.json'), 'w'))
    return d


def check(d, ship=SHIP, wall_table=None):
    """check_export.py run in this process (so a planted faction table reaches it): (exit code, output)"""
    looks = IT._LOOKS
    if wall_table is not None:
        IT.faction_interior(FAC); IT._LOOKS = copy.deepcopy(looks)
        IT._LOOKS[IT.LOOKS_KEY[FAC]]['interior']['roles']['wall'] = [wall_table] * 3
    out, argv = io.StringIO(), sys.argv
    sys.argv = ['check_export.py', ship, d]
    try:
        with contextlib.redirect_stdout(out):
            try: CE.main(); code = 0
            except SystemExit as e: code = e.code or 0
    finally:
        sys.argv = argv; IT._LOOKS = looks
    return code, out.getvalue()


def case(name, d, want, line, **kw):
    code, text = check(d, **kw)
    probs = [l for l in text.splitlines() if 'PROBLEM' in l]
    good = code == want and line in text
    ok(good, f'{name}: exit {code} (want {want}), "{line}" ' + ('shown' if line in text else 'MISSING') +
       ('' if good else ' | ' + ' | '.join(probs[:3])))
    for l in text.splitlines():
        if line in l: print('      ', l.strip()[:220]); break


base = tempfile.mkdtemp(prefix='look3069_')
try:
    IT.faction_interior(FAC)      # load the table once, so a planted copy can stand in for it
    case('painted', export(os.path.join(base, 'painted')), 0, 'PASS C19_51 game export')
    case('map_over', export(os.path.join(base, 'map_over'), size=1024, floor=256), 0, 'over the 256 floor (allowed, R555')
    case('map_under', export(os.path.join(base, 'map_under'), size=128, floor=256), 1, 'maps under the 256 floor')
    case('wall_02', export(os.path.join(base, 'wall_02'), wall=0.2), 0, 'WARNING: interior palette', wall_table=0.2)
    case('tint_off', export(os.path.join(base, 'tint_off'), wall=0.09), 0, 'is off the faction table')
    case('emission_04', export(os.path.join(base, 'emission_04'), lit=0.4), 0, 'over the faction\'s 0.25 emission guide')
    # R554: the pilot runs on V16_37 and I15_11 only. The fixture is carried under V16_37's name for the pilot cases; the same
    # mark on the fixture's own hull (C19_51) is refused (Artoo on PR 3074)
    P = 'V16_37'
    pilot = json.load(open(SHIP)); pilot['trim_mask'] = True; pilot['game_code'] = P
    pj = os.path.join(base, 'pilot_ship.json'); json.dump(pilot, open(pj, 'w'))
    other = json.load(open(SHIP)); other['trim_mask'] = True
    oj = os.path.join(base, 'other_ship.json'); json.dump(other, open(oj, 'w'))
    plain = json.load(open(SHIP)); plain['game_code'] = P
    nj = os.path.join(base, 'plain_ship.json'); json.dump(plain, open(nj, 'w'))
    tm = lambda c: dict(sheet=[f'{c}_base.png', f'{c}_normal.png'], mask=[f'{c}_orm.png'])
    case('trim_mask', export(os.path.join(base, 'trim_mask'), size=64, floor=4096, trim_mask=tm(P), code=P), 0,
         'trim+mask pilot (issue 3065): the per-ship R411 map floor is not applied', ship=pj)
    case('trim_mask_none', export(os.path.join(base, 'trim_mask_none'), size=64, floor=4096, trim_mask=dict(sheet=tm(P)['sheet'], mask=[]), code=P), 1,
         'no trim_mask mask maps', ship=pj)
    case('trim_unmarked', export(os.path.join(base, 'trim_unmarked'), size=64, floor=4096, trim_mask=tm(P), code=P), 1,
         'maps under the 4096 floor', ship=nj)
    case('trim_third_hull', export(os.path.join(base, 'trim_third_hull'), size=64, floor=4096, trim_mask=tm(CODE)), 1,
         'sets trim_mask but R554 pilots it on V16_37 and I15_11 only', ship=oj)
    case('trim_third_floor', export(os.path.join(base, 'trim_third_floor'), size=64, floor=4096, trim_mask=tm(CODE)), 1,
         'maps under the 4096 floor', ship=oj)
finally:
    shutil.rmtree(base, ignore_errors=True)

# ---- the kit caps, loaded with a stand-in bpy (no Blender here)
sys.modules.setdefault('bpy', types.ModuleType('bpy'))
sys.path[:0] = [os.path.join(KITS, 'hullbreakers'), KITS]


def kit(fac, mod):
    sp = importlib.util.spec_from_file_location(f'{fac}_{mod}_3069', os.path.join(KITS, fac, f'{mod}.py'))
    m = importlib.util.module_from_spec(sp); sp.loader.exec_module(m); return m


HB = kit('hullbreakers', 'stack')
ok(HB.slit_warnings() == [], 'slits: today\'s three tints sit under the guide, so the build prints no warning')
HB.SLITS['tints']['slit_planted'] = ((255, 255, 255), .5 / (max(HB._lin((255, 255, 255))) * HB.LIGHT_GAIN))      # brightness 0.5
w = HB.slit_warnings(['slit_planted'])
ok(abs(HB.slit_brightness('slit_planted') - .5) < 1e-6 and len(w) == 1 and w[0].startswith('WARNING'),
   f'slits_05: a slit at {HB.slit_brightness("slit_planted"):.2f} gives a warning line: {w[0] if w else "none"}')
src = open(os.path.join(KITS, 'hullbreakers', 'stack.py')).read()
body = src[src.index('def slit_material'):src.index('\n\n', src.index('def slit_material'))]
ok('raise' not in body and 'SystemExit' not in body, 'slits_05: slit_material never refuses a tint (no raise in it)')

GW = kit('ithar', 'hull')
GW.mosaic_share = lambda objs, res=160: dict(top=.8, side=.8, battle=.8)
out = io.StringIO()
with contextlib.redirect_stdout(out):
    try: share = GW.mosaic_gate(types.SimpleNamespace(coll=types.SimpleNamespace(objects=[])), 'I15_11'); raised = None
    except Exception as e: share, raised = None, e
ok(raised is None and share == dict(top=.8, side=.8, battle=.8) and 'report only, no cap' in out.getvalue(),
   f'glass_08: 0.8 bare glass passes the kit gate with a report line: {out.getvalue().strip() or raised}')
ok(not hasattr(kit('ithar', 'stack'), 'MOSAIC_MAX'), 'glass: the 0.42 MOSAIC_MAX cap is gone from the Glasswright stack')

SW = kit('voidsworn', 'stack')
ok(SW.frost_warning(.10) and SW.frost_warning(.10).startswith('WARNING') and SW.frost_warning(.02) is None,
   f'frost: 10 percent frost marks give a warning line, 2 percent none: {SW.frost_warning(.10)}')

sp = importlib.util.spec_from_file_location('density_3069', os.path.join(HERE, 'density.py'))
DN = importlib.util.module_from_spec(sp); sp.loader.exec_module(DN)
hull = dict(tris_per_unit2=100.0, edges_per_unit2=50.0, texels_per_unit2=4000.0, paint_detail_share=.3)
over = DN.part_flags(dict(hull=dict(hull), gun={k: v * 2 for k, v in hull.items()}))
under = DN.part_flags(dict(hull=dict(hull), gun={k: v * .5 for k, v in hull.items()}))
mesh_only = DN.summarize(dict(hull=dict(hull), gun=dict(hull, tris_per_unit2=50.0, edges_per_unit2=25.0)))
ok(over == [], 'density_over: a part twice as detailed as its hull is not flagged')
ok(len(under) == 2 and all('texels' in f or 'paint' in f for f in under),
   f'density_under: part_flags enforces paint density only ({len(under)} paint flags)')
ok(mesh_only['ok'] and not mesh_only['paint_flags'] and len(mesh_only['mesh_flags']) == 2 and DN.exit_code(mesh_only) == 0,
   f'density_mesh_info: low mesh density is info-only telemetry ({len(mesh_only["mesh_flags"])} mesh flags)')

ww = IT.wall_warning('corsair', 'wall', 'hangar', .2, IT.WALL_MAX)
ok(bool(ww) and ww.startswith('WARNING') and IT.wall_warning('corsair', 'bone', 'bonefr', .9, IT.WALL_MAX) is None,
   f'room_wall: a 0.2 room wall is a warning line, bone is exempt: {ww}')
ok(IT.fit_strength(1.0, .33, .25, area_fit=False) == 1.0 and abs(IT.fit_strength(1.0, .33, .25) - .25 * .98 / .33) < 1e-9,
   'room_light: a trim that sets area_fit False keeps its strength; the default fit is unchanged')
_buf = io.StringIO()
with contextlib.redirect_stdout(_buf):
    IT.fit_strength(1.0, .33, .25, role='glow (crys)')
ok('strength fitted from 1.000 to' in _buf.getvalue() and 'area_fit False' in _buf.getvalue(),
   f'room_light: a fitted-down trim prints its before and after strength (issue 3095): {_buf.getvalue().strip()}')
src = open(os.path.join(SHARED, 'interior_trim.py')).read()
body = src[src.index('def role_material'):]
ok('wall ceiling' not in body and 'is over the' not in body.split('def ', 2)[1], 'room_wall: role_material no longer raises on the wall value')

# issue 3095 (R556): a sheet tool writes a full-size close crop beside each 720 px sheet, cropped to what is on it
sys.path.insert(0, os.path.join(REPO, 'tools', 'blender', 'build_sheets'))
import full_crops as FC


class _Pics:
    def __init__(self): self.sources, self.saved = ['src'], {}

    def save(self, im, path, sources=(), **_):
        if not sources: raise ValueError('no sources')
        self.saved[path] = im.size; self.sources = []


_pics = _Pics(); _big = Image.new('RGB', (2400, 1600), (14, 15, 18)); _big.paste((200, 90, 40), (600, 500, 1800, 1100))
_tiny = Image.new('RGB', (200, 120), (14, 15, 18))
with contextlib.redirect_stdout(io.StringIO()):
    _out = FC.save_with_crops(_pics, Image.new('RGB', (1280, 720)), '/x/A16_sheet.jpg', [('Side view', _big), ('tiny', _tiny)], quality=90)
ok(_out == ['/x/A16_sheet_full_side_view.jpg'] and _pics.saved.get('/x/A16_sheet.jpg') == (1280, 720)
   and _pics.saved.get(_out[0]) == (1232, 632),
   f'full_crops: the sheet saved, one full-size crop beside it trimmed to the ship, a tiny view skipped: {_pics.saved}')

# issue 4908, 4918, 5342: export check tangent/no-area, stage 7 frame hygiene, and BUNDLE-B1 gate calibration
for _mod, _tag in (('test_check_export_tangent_nan', 'tangent_nan'),
                   ('test_gltf_frame_clean', 'gltf_frame_clean'),
                   ('test_gate_calibration', 'gate_calibration')):
    _log = io.StringIO()
    _ran = unittest.TextTestRunner(stream=_log, warnings='ignore').run(unittest.defaultTestLoader.loadTestsFromName(_mod))
    ok(_ran.wasSuccessful() and _ran.testsRun > 0, f'{_tag}: {_ran.testsRun} cases')
    if not _ran.wasSuccessful(): print(_log.getvalue())

print(('FAIL' if bad else 'PASS') + f' look warnings selftest (issue 3069): {bad} wrong')
sys.exit(1 if bad else 0)
