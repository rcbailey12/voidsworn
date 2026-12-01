# Issue 2437: fitgate.py fails a nonzero or missing fit count and a failed weapon match, and passes a clean model.
# usage: python3 fitgate_selftest.py   (exit 0 when every case behaves)
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fitgate
clean = dict(fit_counts={k: 0 for k in fitgate.REQUIRED}, weapon_match=dict(result='PASS'))
cases = [
    ('clean', clean, True),
    ('one clash', dict(clean, fit_counts=dict(clean['fit_counts'], CLASH=2)), False),
    ('new nonzero count', dict(clean, fit_counts=dict(clean['fit_counts'], NEWCHECK=1)), False),
    ('missing count', dict(clean, fit_counts={k: 0 for k in fitgate.REQUIRED if k != 'EXHAUST'}), False),
    ('no counts at all', dict(clean, fit_counts={}), False),
    ('weapon match failed', dict(clean, weapon_match=dict(result='FAIL')), False),
    ('torpedo sweep touch', dict(clean, fit_counts=dict(clean['fit_counts'], TORP_SWEEP=2)), False),   # torpsweep.py (round 5)
    ('torpedo sweep clear', dict(clean, fit_counts=dict(clean['fit_counts'], TORP_SWEEP=0)), True),
]
bad = 0
for name, model, ok in cases:
    got = not fitgate.problems(model)
    print('%-20s %s' % (name, 'ok' if got == ok else 'WRONG'), fitgate.problems(model))
    bad += got != ok
sys.exit(1 if bad else 0)
