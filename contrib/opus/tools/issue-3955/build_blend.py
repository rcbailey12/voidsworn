# Issue 3955 proof helper: build one Meridian (hegemony) sheet, run the weapon-match and fit checks, save the blend.
# usage: blender -b -P build_blend.py -- <code> <out.blend> [<fit_out_dir>]
# Run it on a checkout of main for the BEFORE blend and on the branch for the AFTER blend (the sheets import each other).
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
spec = importlib.util.spec_from_file_location(CODE, os.path.join(HERE, 'ships', CODE + '.py'))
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
os.makedirs(os.path.dirname(os.path.abspath(BLEND)), exist_ok=True)
bpy.ops.wm.save_as_mainfile(filepath=os.path.abspath(BLEND))
print('SAVED', BLEND)
