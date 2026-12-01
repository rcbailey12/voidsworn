# Issue 2437 round 5: torpsweep.py fails a launcher whose bore is too small for the round the game draws, and passes one that holds
# it. The Harrow's casemate is built from the kit twice on a flat deck: once with the sheet's numbers, once with a planted
# too-small bore (round 4's 0.082, before the sweep existed). A sheet with no torp launcher is not swept.
# usage: V/bin/python torpsweep_selftest.py   (exit 0 when every case behaves)
import os
import re
import sys
import importlib.util
import bpy  # noqa: F401  (the bpy wheel provides mathutils)
from mathutils import Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import torpsweep as TS  # noqa: E402

sheet = open(os.path.join(TS.REPO, 'tools', 'blender', 'build_sheets', 'ships', 'voidsworn_S11.py')).read()
C = {k: float(re.search(r'^%s = ([\d.]+)' % k, sheet, re.M).group(1)) for k in ('TUBE_X', 'TUBE_Y', 'TUBE_R', 'TUBE_Z', 'TUBE_TAIL')}
spec = importlib.util.spec_from_file_location('vs_parts', os.path.join(TS.REPO, 'tools', 'blender', 'kits', 'voidsworn', 'parts.py'))
HP = importlib.util.module_from_spec(spec)
spec.loader.exec_module(HP)
rnd = TS.Round(*TS.load_round('voidsworn'))
G = TS.game()
DECK = ([Vector((1.0, -1.0, 0.25)), Vector((6.0, -1.0, 0.25)), Vector((6.0, 1.0, 0.25)), Vector((1.0, 1.0, 0.25))], [(0, 1, 2, 3)])


def touches(R, tail, z, sizes=None):
    part = HP.torpedo_pair(R, 1.3, 2 * C['TUBE_Y'], s=0.6, cowl=True, tail=tail)
    O = Vector((C['TUBE_X'], 0.0, z))
    V, F = [], []
    for c in part.comps:
        b = len(V)
        V.extend(Vector(v) + O for v in c['verts'])
        F.extend(tuple(i + b for i in f) for f in c['faces'])
    pts = [(Vector(e['pos'][1]) + O, e['axis'][1]) for e in part.fit['exits']]
    sw = TS.Sweep(rnd, {'launcher': (V, F), 'hull': DECK}, pts, 'Destroyer', 9.488, G)
    n = 0
    for size in (sizes or G['SIZES']):
        hit, _ = sw.run(size, steps=16)
        n += sum(len(h) for h in hit.values())
    return n


CAPPED = (1.0, 1.12)   # the drawn sizes once the game caps the drawn scale at TORP_PULSE_CAP 1.12 (issue 2465, R504)
print('game torpedo sizes swept now:', G['SIZES'], '(cap %s)' % G['CAP'])
cases = [('the sheet\'s bore (%.3f, tail %.2f), capped' % (C['TUBE_R'], C['TUBE_TAIL']), touches(C['TUBE_R'], C['TUBE_TAIL'], C['TUBE_Z'], CAPPED), False),
         ('the sheet\'s bore at the 1.6 accent (no cap)', touches(C['TUBE_R'], C['TUBE_TAIL'], C['TUBE_Z'], (G['ACCENT'],)), True),
         ('the sheet\'s bore at two plain pulses 1.12 x 1.12', touches(C['TUBE_R'], C['TUBE_TAIL'], C['TUBE_Z'], (1.12 * 1.12,)), True),
         ('planted small bore (0.082, round 4)', touches(0.082, 0.0, C['TUBE_Z'], CAPPED), True),
         ('sheet bore, fittings at the mouth (tail 0)', touches(C['TUBE_R'], 0.0, C['TUBE_Z'], CAPPED), True)]
bad = 0
for name, n, want in cases:
    got = n > 0
    print('%-45s touching poses %4d  %s' % (name, n, 'ok' if got == want else 'WRONG'))
    bad += got != want
# the cap parser (Codex sol on PR 2446 at b6bf64d1): only a clamp on the drawn PRODUCT counts. Lines from PR 2489's two revisions.
DECL = 'const TORP_PULSE_CAP := 1.12\n'
PRE = '\t\tvar pulse := float(shot["size"])\n\t\tvar round_size := float(ROUND_SIZE.get(lk, 1.0))\n'
GOOD = '\t\t\tvar vs := maxf(vsize, 0.001)\n\t\t\tbody_scale = (k / vs) * minf(vs * pulse, TORP_PULSE_CAP) * round_size\n'
ONE = '\t\tvar body_scale: float = k * min(pulse, TORP_PULSE_CAP) * round_size\n'
parse = [('2489 d634d7f6: k * min(pulse, cap), one factor', DECL + PRE + ONE, None),
         ('2489 ab87d932: minf(vs * pulse, cap), the product', DECL + PRE + GOOD, 1.12),
         ('pulse x base round size in the clamp (Codex)', DECL + PRE + '\t\tvar body_scale: float = k * minf(pulse * round_size, TORP_PULSE_CAP)\n', None),
         ('the right clamp only in a comment (Codex)', DECL + PRE + '\t\t# body_scale = (k / vs) * minf(vs * pulse, TORP_PULSE_CAP) * round_size\n' + ONE, None),
         ('declared but never used', DECL, None),
         ('no declaration', PRE + GOOD.replace('TORP_PULSE_CAP', '1.12'), None)]
for name, txt, want in parse:
    got = TS.cap_from_text(txt)
    print('%-52s cap %-5s %s' % (name, got, 'ok' if got == want else 'WRONG'))
    bad += got != want
no_torp = TS.gate(None, dict(features=[dict(id='G1', weapon='las', muzzle=[[0, 0, 0]])]), 'voidsworn_S8')
print('%-45s TORP_SWEEP %d  %s' % ('a sheet with no torp launcher', no_torp, 'ok' if no_torp == 0 else 'WRONG'))
bad += no_torp != 0
print('TORPSWEEP SELFTEST', 'PASS' if not bad else 'FAIL')
sys.exit(1 if bad else 0)
