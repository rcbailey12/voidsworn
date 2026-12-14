# Issue 3954 proof helper: build one Hullbreaker sheet, run the weapon-match and fit (clash) checks, print the counts and the
# problems that name a part, and optionally save the blend. Adapted from contrib/opus/tools/issue-3938/build_blend.py.
# usage: blender -b --factory-startup -P fit_check.py -- <sheet code> <fit_out_dir> [<out.blend>] [<name prefix filter>]
# REPO_ROOT may point at another checkout (the "before" run reads main's sheet and kits through it).
import sys, os, json, importlib.util
sys.dont_write_bytecode = True
import bpy

REPO = os.environ.get('REPO_ROOT') or os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..', '..'))
HERE = os.path.join(REPO, 'tools', 'blender', 'build_sheets')
sys.path.insert(0, os.path.join(REPO, 'tools', 'blender', 'r209'))
sys.path.insert(0, HERE)
import kit  # noqa: E402,F401
import variants  # noqa: E402

argv = sys.argv[sys.argv.index('--') + 1:]
CODE, FIT_OUT = argv[0], argv[1]
BLEND = argv[2] if len(argv) > 2 and argv[2] != '-' else None
WATCH = argv[3].split(',') if len(argv) > 3 else []
spec = importlib.util.spec_from_file_location(CODE, os.path.join(HERE, 'ships', CODE + '.py'))
ship = importlib.util.module_from_spec(spec); spec.loader.exec_module(ship)
bpy.ops.wm.read_factory_settings(use_empty=True)
K = variants.build(ship, None)
bpy.context.view_layer.update()
import weapon_match  # noqa: E402
match, probs = weapon_match.run(K, K.game_ship)
print('WEAPON_MATCH', match.get('result'), len(probs))
for p in probs:
    print('   WM', p)
import clash  # noqa: E402
os.makedirs(FIT_OUT, exist_ok=True)
fit = clash.run(K, FIT_OUT, CODE, ship.LENGTH, verbose=False)
print('FIT_COUNTS', json.dumps(fit.get('counts', {}), sort_keys=True))
rep = json.dumps(fit, default=str)
for w in WATCH:
    for p in fit.get('clashes', []):
        if w in json.dumps(p, default=str):
            print('   FIT', w, json.dumps(p, default=str)[:300])
if BLEND:
    bpy.ops.wm.save_as_mainfile(filepath=BLEND)
    print('SAVED', BLEND)
