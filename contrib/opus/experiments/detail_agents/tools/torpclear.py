# Issue 2437 round 5 (Codex review on PR 2446: "the accented S11 torpedo clips both new rims"): the torpedo sweep for the Harrow
# (voidsworn_S11), piece by piece. The torpedo the game draws (godot/fx/munition_bodies/voidsworn_torp.glb) is put at both launch
# points at battle scale and swept along its push-out slide against each piece of the launcher (the bright rim, the dark sleeve,
# the loading rings, the bore floor, the next round's seated nose, the casemate) and the hull. The scale, the pose and the touch
# test are torpsweep.py's (the gate dbuild.py runs on every build); this prints the clearances behind it.
# usage: V/bin/python torpclear.py <voidsworn_S11.blend from dbuild.py> [steps]
# Exit 0 when every pose along the game's own launch direction is clear (for a level tube, its axis). The slide tipped up to
# LAUNCH_MAX_RISE (about 20 degrees) is reported beside it as a worst case: the game only ever tips a tube that points up further
# than that down to it, so a level deck tube never leaves tipped.
import bpy
import json
import math
import os
import re
import sys
import importlib.util
from mathutils import Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import torpsweep as TS  # noqa: E402

argv = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else sys.argv[1:]
BLEND = argv[0]
STEPS = int(argv[1]) if len(argv) > 1 else 48
REPO = TS.REPO
CODE = 'voidsworn_S11'
G = TS.game()

# the launcher rebuilt from the kit with the sheet's numbers, so each piece is its own (the built blend merges them by material)
sheet = open(os.path.join(REPO, 'tools', 'blender', 'build_sheets', 'ships', CODE + '.py')).read()
C = {k: float(re.search(r'^%s = ([\d.]+)' % k, sheet, re.M).group(1)) for k in ('TUBE_X', 'TUBE_Y', 'TUBE_R', 'TUBE_Z')}
tm = re.search(r'^TUBE_TAIL = ([\d.]+)', sheet, re.M)
DEPTH = float(re.search(r'HP\.torpedo_pair\(TUBE_R, ([\d.]+), 2 \* TUBE_Y', sheet).group(1))
KW = dict(tail=float(tm.group(1))) if tm and 'tail=TUBE_TAIL' in sheet else {}
spec = importlib.util.spec_from_file_location('vs_parts', os.path.join(REPO, 'tools', 'blender', 'kits', 'voidsworn', 'parts.py'))
HP = importlib.util.module_from_spec(spec)
spec.loader.exec_module(HP)
part = HP.torpedo_pair(C['TUBE_R'], DEPTH, 2 * C['TUBE_Y'], s=0.6, cowl=True, **KW)
O = Vector((C['TUBE_X'], 0.0, C['TUBE_Z']))
GROUPS = [('rim', ('collar_',)), ('sleeve', ('collarsleeve',)), ('loading rings', ('loadring',)), ('bore floor', ('bore_',)),
          ('seated nose', ('noseshell_', 'fuse_')), ('casemate', ('housing', 'spinestrap', 'studs'))]
pieces = {g: ([], []) for g, _ in GROUPS}
for c in part.comps:
    for g, pre in GROUPS:
        if c['name'].startswith(pre):
            V, F = pieces[g]
            b = len(V)
            V.extend(Vector(v) + O for v in c['verts'])
            F.extend(tuple(i + b for i in f) for f in c['faces'])
            break
exits = [(Vector(e['pos'][1]) + O, Vector(e['axis'][1]).normalized(), e['radius']) for e in part.fit['exits']]

bpy.ops.wm.open_mainfile(filepath=BLEND)
model = json.load(open(os.path.join(os.path.dirname(BLEND), CODE + '_model.json')))
pieces['hull'] = TS.scene_pieces(bpy, CODE, 'T1')['hull']
rnd = TS.Round(*TS.load_round('voidsworn'))
sw = TS.Sweep(rnd, pieces, [(p, a) for p, a, _ in exits], model['cls'], model['model_length'], G)

print('TORPCLEAR %s: model length %.3f drawn %.2f (S %.4f world per model unit), ka %.3f, ROUND_SIZE %.2f, push %.2f round lengths'
      % (CODE, model['model_length'], TS.class_length(model['cls']) * G['SHIP_K'], sw.S, sw.ka, G['ROUND'], G['PUSH']))
print('  torpedo glb: envelope radius %.4f (fin tips), tail %.4f behind its origin' % (rnd.R, rnd.tail))
for (mz, ax, rh) in exits:
    print('  launch point (%.3f, %.3f, %.3f), bore radius %.4f' % (mz.x, mz.y, mz.z, rh))
side = [v for v in pieces['rim'][0] if (v.y > 0) == (exits[0][0].y > 0)]
rim_in = min(math.hypot(v.y - exits[0][0].y, v.z - exits[0][0].z) for v in side)
print('  rim inner radius %.4f; bore floor %.4f behind the muzzle' % (rim_in, exits[0][0].x - max(v.x for v in pieces['bore floor'][0])))
ok = True
for tilt in (False, True):
    for size in G['SIZES']:
        rk, push = sw.scale(size)
        rise = math.degrees(math.asin(TS.launch_dir(exits[0][1], G, tilt).z))
        print('\n%s, pulse %.2f: drawn radius %.4f model (%.4f world), tail %.4f behind the muzzle at release, slide %.3f model'
              % ('WORST CASE slide tipped %.0f deg up (not reached by a level tube)' % rise if tilt else
                 'game launch direction (rise %.1f deg)' % rise, size, rnd.R * rk, rnd.R * rk * sw.S, rnd.tail * rk, push))
        hit, best = sw.run(size, tilt, STEPS)
        for g in sw.bvh:
            if hit[g]:
                print('  %-14s TOUCHES at %d of %d poses (launch point, slide world, envelope gap model: %s)'
                      % (g, len(hit[g]), len(exits) * (STEPS + 1), hit[g][:5]))
                ok = ok and tilt
            else:
                print('  %-14s clear, closest %.4f model (%.4f world) to the envelope, at slide %s world'
                      % (g, best[g][0], best[g][0] * sw.S, best[g][1]))
print('\nTORPCLEAR', 'CLEAR (the game launch direction, every pulse size)' if ok else 'NOT CLEAR')
sys.exit(0 if ok else 1)
