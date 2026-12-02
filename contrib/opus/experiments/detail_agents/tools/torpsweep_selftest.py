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
CHECK = ('\t\t\tvar vsize: float = 1.0 if case_i < 3 else 1.6\n\t\t\tFXW._launch(fx, c[0], from, c[1], to, 1.0, 3.0, Color.WHITE, fac, vsize)\n'
         '\t\t\t\t\tvar drawn_pulse: float = round_node.scale.x / base\n'
         '\t\t\t\t\tvar want: float = minf(pulse, FXW.TORP_PULSE_CAP) if c[0] == "torp" else pulse\n')
parse = [('cap declared, game check asserts it', DECL, CHECK, 1.12),
         ('cap declared, no game check', DECL, None, None),
         ('game check, no cap declared', '', CHECK, None),
         ('cap only in a comment', '# ' + DECL, CHECK, None),
         ('game check assertion commented out', DECL, CHECK.replace('\t\t\t\t\tvar want', '\t\t\t\t\t# var want'), None),
         ('game check never launches at the accent', DECL, CHECK.replace('1.6', '1.0'), None)]
for name, txt, chk, want in parse:
    got = TS.cap_from_text(txt, chk)
    print('%-52s cap %-5s %s' % (name, got, 'ok' if got == want else 'WRONG'))
    bad += got != want
no_torp = TS.gate(None, dict(features=[dict(id='G1', weapon='las', muzzle=[[0, 0, 0]])]), 'voidsworn_S8')
print('%-45s TORP_SWEEP %d  %s' % ('a sheet with no torp launcher', no_torp, 'ok' if no_torp == 0 else 'WRONG'))
bad += no_torp != 0
print('TORPSWEEP SELFTEST', 'PASS' if not bad else 'FAIL')
sys.exit(1 if bad else 0)
