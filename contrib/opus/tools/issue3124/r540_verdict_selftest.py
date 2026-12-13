# Issue 3124 (Artoo on PR 3143): the receipt's pass rule on the recorded receipts. Main's H4_11 (no skin clip) must fail,
# every rolled-out hull on this branch must pass, and the rule must agree with each receipt's recorded pass_r540_default.
import json, os, sys
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE)
from r540_verdict import verdict
R = os.path.join(HERE, 'receipts')
fails = []
names = {name for name in os.listdir(R) if name.endswith('.json')}
expected = {code + '.json' for code in ('H4_11', 'H4_11_main_27eb7e2d', 'H7_23', 'H8_23', 'H10_23', 'O2_37', 'O3_11')}
if names != expected:
    fails.append(f'receipts missing {sorted(expected - names)}, unexpected {sorted(names - expected)}')
for name in sorted(names & expected):
    rec = json.load(open(os.path.join(R, name)))
    got = verdict(rec['faction'], rec['code'], rec['detail'])
    want = not name.startswith('H4_11_main')
    if got != want: fails.append(f'{name}: verdict {got}, expected {want}')
    if got != rec['pass_r540_default']: fails.append(f'{name}: verdict {got} but the receipt recorded {rec["pass_r540_default"]}')
# Both a missing panel job and an unclipped panel job fail. The O3 exception only covers clipping.
if verdict('hegemony', 'X', {'job_0': dict(skin_clipped=False, laid=5)}): fails.append('unclipped Meridian job passed')
if verdict('hegemony', 'X', {}): fails.append('Meridian build with no panel jobs passed')
if verdict('hegemony', 'O3_11', {'job_0': dict(skin_clipped=False, laid=0)}): fails.append('O3_11 passed without laying panels')
for f in fails: print('FAIL', f)
if fails: sys.exit(1)
print('PASS r540_verdict_selftest: main H4_11 fails, every rolled-out hull passes')
