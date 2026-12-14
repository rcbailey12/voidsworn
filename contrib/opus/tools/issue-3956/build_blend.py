# Issue 3956 proof helper: build one Chorus sheet (default C1+A3b armour), run the weapon-match and fit checks, save the blend.
# usage: blender -b -P build_blend.py -- <code> <out.blend> [<fit_out_dir>]
# SHIP_FILE may point at another copy of the sheet (the "before" build reads main's sheet through it).
import sys, os, json, importlib.util
sys.dont_write_bytecode = True
import bpy

REPO = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..', '..'))
HERE = os.path.join(REPO, 'tools', 'blender', 'build_sheets')
sys.path.insert(0, os.path.join(REPO, 'tools', 'blender', 'r209'))
sys.path.insert(0, HERE)
import kit  # noqa: E402,F401
import variants  # noqa: E402

argv = sys.argv[sys.argv.index('--') + 1:]
CODE, BLEND = argv[0], argv[1]
FIT_OUT = argv[2] if len(argv) > 2 else None
spec = importlib.util.spec_from_file_location(CODE, os.environ.get('SHIP_FILE') or os.path.join(HERE, 'ships', CODE + '.py'))
ship = importlib.util.module_from_spec(spec); spec.loader.exec_module(ship)
bpy.ops.wm.read_factory_settings(use_empty=True)
K = variants.build(ship, None)
bpy.context.view_layer.update()
import weapon_match  # noqa: E402
match, probs = weapon_match.run(K, K.game_ship)
print('WEAPON_MATCH', match.get('result'), len(probs))
for p in probs:
    print('  ', p)
if FIT_OUT:
    import clash  # noqa: E402
    os.makedirs(FIT_OUT, exist_ok=True)
    fit = clash.run(K, FIT_OUT, CODE, ship.LENGTH)
    print('FIT_COUNTS', json.dumps(fit.get('counts', {})))
# the new collar and rim sheets are open surfaces: the game culls back faces, so each must face out of the body. Share of
# faces whose normal points away from the hull's long axis (x, 0, section centre); the hull itself is the reference.
import kit as _kit  # noqa: E402
for o in K.coll.objects:
    if o.type != 'MESH' or not (o.name.startswith('grown_collar') or o.name == 'spore_field_rim' or o.name == K.code + '_hull'):
        continue
    out = tot = 0
    for p in o.data.polygons:
        c = o.matrix_world @ p.center; n = o.matrix_world.to_3x3() @ p.normal
        s = _kit.sec_at(K.hull_sections, c.x); zc = (s[3] + s[4]) / 2
        r = c.copy(); r.x = 0.0; r.z -= zc; r.y = c.y
        tot += 1; out += n.dot(r) > 0
    print('OUTWARD %s %.4f of %d faces' % (o.name, out / max(1, tot), tot))
tris = sum(len(o.data.polygons) for o in K.coll.objects if o.type == 'MESH')
print('EXTERIOR_FACES', tris)
os.makedirs(os.path.dirname(os.path.abspath(BLEND)), exist_ok=True)
bpy.ops.wm.save_as_mainfile(filepath=BLEND)
print('SAVED', BLEND)
