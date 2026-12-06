# Issue 3124 (Artoo on PR 3143): the receipt's pass rule on the recorded receipts. Main's H4_11 (no skin clip) must fail,
# every rolled-out hull on this branch must pass, and the rule must agree with each receipt's recorded pass_r540_default.
import json, os, sys
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE)
from r540_verdict import verdict
R = os.path.join(HERE, 'receipts')
fails = []
for name in sorted(os.listdir(R)):
    if not name.endswith('.json'): continue
    rec = json.load(open(os.path.join(R, name)))
    got = verdict(rec['faction'], rec['code'], rec['detail'])
    want = not name.startswith('H4_11_main')
    if got != want: fails.append(f'{name}: verdict {got}, expected {want}')
    if got != rec['pass_r540_default']: fails.append(f'{name}: verdict {got} but the receipt recorded {rec["pass_r540_default"]}')
# a Meridian job laid but not clipped fails; an empty Eclipse build fails
if verdict('hegemony', 'X', {'job_0': dict(skin_clipped=False, laid=5)}): fails.append('unclipped Meridian job passed')
if verdict('eclipse', 'X', {}): fails.append('Eclipse build with no machined skin passed')
for f in fails: print('FAIL', f)
if fails: sys.exit(1)
print('PASS r540_verdict_selftest: main H4_11 fails, every rolled-out hull passes')
