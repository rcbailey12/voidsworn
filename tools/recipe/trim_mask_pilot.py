# Trim sheet + mask pilot runner (issue 3065, R554): bakes and exports a SIDE COPY of a pilot ship (V16_37, I15_11) whose atlas
# surfaces take the faction trim + mask shader in the game (godot/render/trim_mask_material.gd). Nothing is installed and
# nothing is deleted: the output folder is new, and the game's own ship folders are never written.
#
#   stage 5 (bake): builds the ship from its build sheet exactly as tools/blender/r209/bake_sheet.py does, paints it with the
#     faction stack (tools/blender/kits/shared/paint_stack.py: the glows, decals, running lights, insides and engine maps as
#     today), then tools/blender/kits/shared/trim_mask.py bakes the pilot maps from the same stack graph and puts them on the
#     ship's atlas surfaces; saves OUT/<CELL>.blend and OUT/<CELL>.json
#   stage 7 (export): runs tools/recipe/export7.py on that blend into OUT/export/<CODE>/, then writes the mask (<CODE>_aux.png,
#     <CODE>_parts_aux.png), the faction trim set (trim_<faction>.json and its layers) and <CODE>_trim_pilot.json (what each
#     map costs on the GPU, the pilot against the installed band); the glb names the masks and trim layers, the export report
#     lists them under trim_mask, and check_export.py runs on the folder in its trim+mask pilot mode (issue 3069) through a side
#     copy of the ship json that sets trim_mask (OUT/<CODE>_trim_pilot_ship.json; the real ship json is never changed)
#
# usage (Blender 4.5, or the cloud bpy wheel's python with no -b -P):
#   blender -b -P tools/recipe/trim_mask_pilot.py -- SHIP_JSON OUT [tint=1024] [parts=512] [samples=16] [glow=4096] [only=bake|export|check]
#   tint: the hull's tint, ORM, normal and mask size; parts: the parts atlas size; glow: the stage 5 size the engine glow map is
#   taken from (the installed ships bake at 4096), so the pilot's glows match the installed ones.
import os, sys, json, time, runpy, shutil, importlib.util
from types import SimpleNamespace
HERE = os.path.dirname(os.path.abspath(__file__)); REPO = os.path.normpath(os.path.join(HERE, '..', '..'))
KITS = os.path.join(REPO, 'tools', 'blender', 'kits')
for p in (os.path.join(KITS, 'shared'), HERE, os.path.join(REPO, 'tools', 'blender', 'r209')):
    if p not in sys.path: sys.path.insert(0, p)
import bpy

A = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else sys.argv[1:]
SHIPJ, OUT = os.path.abspath(A[0]), os.path.abspath(A[1])
KW = dict(x.split('=', 1) for x in A[2:] if '=' in x)
TINT, PARTS = int(KW.get('tint', 1024)), int(KW.get('parts', 512))
SAMPLES, GLOW = int(KW.get('samples', 16)), int(KW.get('glow', 4096))
ONLY = KW.get('only', '')
os.environ['R209_SHIP'] = SHIPJ
SHIP = json.load(open(SHIPJ, encoding='utf-8'))
CODE, CELL, FACTION = SHIP['game_code'], SHIP['cell'], SHIP['faction']
import trim_mask as TM
if not TM.pilot_ship(CODE):
    raise SystemExit(f'trim_mask_pilot: {CODE} is not a pilot ship ({", ".join(TM.PILOT_SHIPS)}); R554 allows the pilot on those two only')
BLEND = os.path.join(OUT, f'{CELL}.blend')
EXPORT = os.path.join(OUT, 'export', CODE)


def stack_for():
    p = os.path.join(KITS, FACTION, 'stack.py')
    sp = importlib.util.spec_from_file_location('stack_' + FACTION, p); m = importlib.util.module_from_spec(sp); sp.loader.exec_module(m)
    return (m.for_ship(CODE) if hasattr(m, 'for_ship') else None) or m


def bake():
    t0 = time.time(); os.makedirs(OUT, exist_ok=True)
    import sheet_hull as SH, paint_stack as PS
    SH.load_ship()
    S = stack_for()
    SH.build_geometry()
    if SHIP.get('diet'):
        import diet as DIET
        DIET.run(cell=CELL, save=False)
    # the stack's own run paints everything the pilot keeps (glows, insides, decals, running lights) at a token atlas size; the
    # engine glow map keeps the installed size (its res_frac of the glow size), and trim_mask then bakes the atlases it replaces
    token = 64
    eg = dict(getattr(S, 'ENGINE_GLOW', {}) or {})
    Sx = SimpleNamespace(**{k: getattr(S, k) for k in dir(S) if not k.startswith('__')})
    if eg:
        Sx.ENGINE_GLOW = dict(eg, res_frac=eg.get('res_frac', .25) * GLOW / token)
    with TM.recording_zones(PS):
        paint = PS.run(Sx, OUT, CELL, token, token, SAMPLES, textures_dir=os.path.join(OUT, 'textures'))
    if eg: Sx.ENGINE_GLOW = eg
    pilot = TM.bake_pilot(PS, Sx, FACTION, CODE, CELL, OUT, TINT, PARTS, SAMPLES)
    trim = TM.write_trim(S, FACTION, os.path.join(OUT, 'trim'))
    meta = dict(cell=CELL, code=CODE, route=f'trim + mask pilot (issue 3065): build sheet {SHIP.get("sheet")}, the {FACTION} stack, '
                'tools/blender/kits/shared/trim_mask.py', seconds=round(time.time() - t0, 1), res=TINT, parts_res=PARTS,
                samples=SAMPLES, glow_from=GLOW, paint=paint, trim_pilot=pilot, trim=dict(layers=trim['layers'], files=trim['files']))
    bpy.ops.wm.save_as_mainfile(filepath=BLEND)
    json.dump(meta, open(os.path.join(OUT, f'{CELL}.json'), 'w'), indent=1, default=str)
    print('[3065] baked', CELL, json.dumps(pilot)[:1500], flush=True)


def export():
    if bpy.data.filepath != BLEND:
        bpy.ops.wm.open_mainfile(filepath=BLEND)
    os.makedirs(EXPORT, exist_ok=True)
    argv = sys.argv
    sys.argv = ['blender', '--', SHIPJ, EXPORT]
    try:
        runpy.run_path(os.path.join(HERE, 'export7.py'), run_name='__main__')
    except SystemExit as e:
        if e.code not in (None, 0): raise
    finally:
        sys.argv = argv
    meta = json.load(open(os.path.join(OUT, f'{CELL}.json'), encoding='utf-8'))
    files = meta['trim_pilot']['files']
    shutil.copyfile(os.path.join(OUT, files['hull_aux']), os.path.join(EXPORT, f'{CODE}_aux.png'))
    shutil.copyfile(os.path.join(OUT, files['parts_aux']), os.path.join(EXPORT, f'{CODE}_parts_aux.png'))
    trim_dir = os.path.join(OUT, 'trim')
    sheet = []
    for fn in sorted(os.listdir(trim_dir)):
        shutil.copyfile(os.path.join(trim_dir, fn), os.path.join(EXPORT, fn))
        if fn.endswith('.png'): sheet.append(fn)
    # the glb names every map the pilot draws with (issue 3069's check_export pilot mode reads the glb's images): the aux masks
    # and the faction trim layers join its image list by uri, beside the tint, ORM and normal maps its materials already use
    mask = [f'{CODE}_aux.png', f'{CODE}_parts_aux.png']
    name_in_glb(os.path.join(EXPORT, f'{CODE}.glb'), mask + sheet)
    rp = os.path.join(EXPORT, f'{CODE}_export.json')
    rec = json.load(open(rp, encoding='utf-8'))
    own = [f'{CODE}{a}_{r}' for a in ('', '_parts') for r in ('base.jpg', 'orm.png', 'normal.png')]
    rec['trim_mask'] = dict(sheet=sheet, mask=[f for f in own if os.path.exists(os.path.join(EXPORT, f))] + mask, issue=3065)
    json.dump(rec, open(rp, 'w', encoding='utf-8'), indent=1)
    write_report()
    print('[3065] exported', EXPORT, flush=True)
    check()


def name_in_glb(glb, uris):
    """adds image entries (uri only) to a .glb's JSON chunk for files that sit beside it; the binary chunk is kept as written"""
    import struct
    data = open(glb, 'rb').read()
    magic, version, _ = struct.unpack_from('<III', data, 0)
    jlen, jtype = struct.unpack_from('<II', data, 12)
    g = json.loads(data[20:20 + jlen])
    rest = data[20 + jlen:]
    have = {im.get('uri') for im in g.get('images', [])}
    for u in uris:
        if u not in have:
            g.setdefault('images', []).append(dict(uri=u, name=os.path.splitext(u)[0]))
    js = json.dumps(g, separators=(',', ':')).encode('utf-8')
    js += b' ' * (-len(js) % 4)
    with open(glb, 'wb') as f:
        f.write(struct.pack('<III', magic, version, 20 + len(js) + len(rest)) + struct.pack('<II', len(js), jtype) + js + rest)


def check():
    """stage 7's check on the pilot folder through a side copy of the ship json that sets trim_mask (issue 3069's pilot mode);
    the real ship json stays as it is, so the installed ship keeps its R411 floor"""
    import subprocess
    side = dict(SHIP, trim_mask=True)
    sj = os.path.join(OUT, f'{CODE}_trim_pilot_ship.json')
    json.dump(side, open(sj, 'w', encoding='utf-8'), indent=1)
    py = os.environ.get('R209_PLAIN_PYTHON') or sys.executable      # Blender's own python has numpy; check_export needs no bpy
    r = subprocess.run([py, os.path.join(HERE, 'check_export.py'), sj, EXPORT], capture_output=True, text=True)
    tail = (r.stdout + r.stderr).strip().splitlines()[-12:]
    print('[3065] check_export (trim+mask pilot mode) exit', r.returncode, *tail, sep='\n', flush=True)
    rp = os.path.join(EXPORT, f'{CODE}_trim_pilot.json')
    rep = json.load(open(rp, encoding='utf-8'))
    rep['check_export'] = dict(exit=r.returncode, ship_json=os.path.basename(sj), tail=tail)
    json.dump(rep, open(rp, 'w', encoding='utf-8'), indent=1)


def write_report():
    """what each map costs in the game (BC7/BC5, one byte a texel plus a third for mipmaps), pilot against the installed band"""
    from PIL import Image
    sys.path.insert(0, os.path.join(KITS, 'shared'))
    import hardpoints as HPC, gamedata
    cls = gamedata.ship_attr(SHIP['game_ship'], 'cls', default='Cruiser')
    band = HPC.map_size(cls, SHIP.get('length_world'))
    rec = json.load(open(os.path.join(EXPORT, f'{CODE}_export.json'), encoding='utf-8'))
    per_ship, shared = {}, {}
    for fn in sorted(os.listdir(EXPORT)):
        if not fn.lower().endswith(('.png', '.jpg')): continue
        with Image.open(os.path.join(EXPORT, fn)) as im: w, h = im.size
        (shared if fn.startswith('trim_') else per_ship)[fn] = dict(size=[w, h], gpu_bytes=TM.gpu_bytes(max(w, h)))
    atlas = [fn for fn in per_ship if fn.startswith(CODE + '_') and any(fn[:-4].endswith(s) for s in ('_base', '_orm', '_normal', '_aux'))
             and '_inside_' not in fn and '_glow' not in fn]
    pilot = sum(per_ship[f]['gpu_bytes'] for f in atlas)
    control_maps = 6 + (1 if FACTION == 'ithar' else 0)      # hull + parts: base, ORM, normal (+ the Glasswright hull emission)
    control = control_maps * TM.gpu_bytes(band)
    trim = sum(v['gpu_bytes'] for v in shared.values())
    rep = dict(code=CODE, faction=FACTION, cls=cls, band=band, issue=3065,
               atlas_maps=sorted(atlas), atlas_gpu_bytes=pilot,
               control=dict(maps=control_maps, size=band, gpu_bytes=control,
                            note='the installed ship at its 5.18 band: hull and parts base, ORM, normal' + (' and hull emission' if FACTION == 'ithar' else '')),
               trim_gpu_bytes_shared_by_faction=trim,
               saving_atlas=round(1 - pilot / control, 3), saving_with_whole_trim=round(1 - (pilot + trim) / control, 3),
               unchanged_maps=sorted(f for f in per_ship if f not in atlas),
               per_ship=per_ship, trim=shared, export_maps_measured=rec.get('maps_measured'),
               note='GPU bytes are what build_assets.gd compresses to (BC7 colour, BC5 normal); the Godot probe '
                    'godot/render/test/trim_mask_probe.gd measures the same with Performance texture memory')
    json.dump(rep, open(os.path.join(EXPORT, f'{CODE}_trim_pilot.json'), 'w'), indent=1)
    print('[3065] gpu', json.dumps({k: rep[k] for k in ('atlas_gpu_bytes', 'control', 'trim_gpu_bytes_shared_by_faction',
                                                       'saving_atlas', 'saving_with_whole_trim')}), flush=True)


if ONLY in ('', 'bake'): bake()
if ONLY in ('', 'export'): export()
if ONLY == 'check': check()
