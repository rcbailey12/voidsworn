# Issue 2437 (Artoo on PR 2446): the detail agents' build passes only when the sheet's fit check counts are all present and
# zero and the weapon match is PASS. build.py's fit mode exits 0 whatever the counts, so dbuild.py checks them here before it
# saves a blend or reports success. No bpy needed; fitgate_selftest.py proves it on known-bad models.
REQUIRED = ('CLASH', 'MOUNT', 'STRUT', 'DRESS', 'CROSS', 'ARC', 'SENSOR', 'SWEEP', 'EXHAUST', 'EXIT', 'LANE',   # STRUT, DRESS, CROSS: PR 2467
            'TORP_SWEEP')   # dbuild.py's own count (torpsweep.py, round 5 of PR 2446): the drawn torpedo leaves every torp launcher clean


def problems(model):
    """the reasons a built model fails the gate (empty when it passes)"""
    out = []
    fc = model.get('fit_counts') or {}
    for k in REQUIRED:
        if k not in fc:
            out.append('fit count %s missing' % k)
        elif fc[k] != 0:
            out.append('fit count %s = %s' % (k, fc[k]))
    for k, v in fc.items():   # a count the fit check adds later fails too, without an edit here
        if k not in REQUIRED and v != 0:
            out.append('fit count %s = %s' % (k, v))
    if (model.get('weapon_match') or {}).get('result') != 'PASS':
        out.append('weapon match %s' % (model.get('weapon_match') or {}).get('result'))
    return out
