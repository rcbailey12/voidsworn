"""Issue 3124: check_export.open_rectangular_exhaust must refuse an opening recorded too wide when nozzle pods sit side by
side (H4_11's six). Before the fix, a doubled width found the neighbour pod's rim at every corner and passed.
Reads the function out of tools/recipe/check_export.py (a script, not importable) and runs it on a synthetic row of pods."""
import ast, os, sys
import numpy as np

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..'))
src = open(os.path.join(ROOT, 'tools', 'recipe', 'check_export.py'), encoding='utf-8').read()
fn = next(n for n in ast.parse(src).body if isinstance(n, ast.FunctionDef) and n.name == 'open_rectangular_exhaust')
ns = {'np': np}
exec(compile(ast.Module(body=[fn], type_ignores=[]), 'check_export.py', 'exec'), ns)
check = ns['open_rectangular_exhaust']

W, H, PITCH, WALL = .035, .047, .041, .003    # H4_11's aperture; pods 0.041 apart, 0.003 walls
fwd, up = np.array((-1., 0, 0)), np.array((0, 0, 1.))


def pod(cy):
    """one nozzle pod: a rim on the exit plane (x = 0), its throat upstream (x > 0 here, as fwd points -x)"""
    pts = []
    for x in (0., .01, .02, .03):
        for y in np.linspace(-W / 2 - WALL, W / 2 + WALL, 13):
            for z in (-H / 2 - WALL, -H / 2, H / 2, H / 2 + WALL):
                pts.append((x, cy + y, z))
        for z in np.linspace(-H / 2 - WALL, H / 2 + WALL, 13):
            for y in (-W / 2 - WALL, -W / 2, W / 2, W / 2 + WALL):
                pts.append((x, cy + y, z))
    pts += [(.02, cy + y, z) for y in np.linspace(-W / 3, W / 3, 5) for z in np.linspace(-H / 3, H / 3, 5)]   # throat floor
    return pts


V = np.array([p for k in range(6) for p in pod((k - 2.5) * PITCH)])
fails = []
for k in range(6):
    p = np.array((0., (k - 2.5) * PITCH, 0.))
    good = check(p, fwd, up, [W, H], V, .01)
    if not good['ok']:
        fails.append(f'pod {k}: the true opening failed: {good["why"]}')
    for name, ap in (('width', [2 * W, H]), ('height', [W, 2 * H])):
        bad = check(p, fwd, up, ap, V, .01)
        if bad['ok']:
            fails.append(f'pod {k}: an opening recorded at double {name} passed')
for f in fails:
    print('FAIL', f)
if fails:
    sys.exit(1)
print('PASS rect_exhaust_selftest: 6 pods side by side, true openings pass, doubled width and height fail')
