"""Opus service records in the H9 sheet frame."""
RIDGE = 1.15
SIDES = (('p', 1), ('s', -1))
TRUNKS = (('PT0', 5.93, 0.79), ('PT1', 0.31, -3.11))
TRUNK_Y = 0.405
COOLANT = (('CL0', -2.04, 0.29), ('CL1', 2.31, 4.04), ('CL2', 4.76, 5.8), ('CL3', -3.08, -2.76), ('CL4', -3.86, -3.55))
COOLANT_Y = 0.672
HATCH3 = (5.3, 1.11)
GONE = ('L1p', 'L1s')
KIND = {'T': 'gun', 'I': 'spinal', 'E': 'engine', 'Q': 'thruster', 'A': 'antenna', 'CB': 'capbank', 'HX': 'exchanger', 'PT': 'pipe', 'CL': 'pipe', 'WC': 'slit', 'W': 'slit', 'D': 'bay', 'H': 'hatch', 'L': 'latch'}
MACHINE = ('gun', 'spinal', 'engine', 'thruster', 'antenna', 'capbank', 'exchanger')

def wells():
    return {'V3': (4.25, 1.155, 1.178, 1), 'V1': (-5.49, 1.16, 1.178, 1), 'V2': (-1.25, 0.78, -0.928618556701031, -1)}

def kind(grp):
    """the kit's own part kind for a group name, and whether the kit calls it a machine"""
    k = KIND.get(grp.rstrip('ps0123456789'), '')
    return k, int(k in MACHINE)

def refit(K):
    """move the sheet's records of plain fittings to where those fittings are now. Guns, engines, jets, pivots, seams, rooms and
    every hard point are not touched. Returns what moved."""
    log = []
    feats = {f['id']: f for f in K.features}
    fits = {f['id']: f for f in K.fitdata}

    def move(fid, pos, n=None):
        f = feats[fid]
        old = tuple(round(float(c), 4) for c in f['pos'])
        f['pos'] = tuple(float(c) for c in pos)
        if n is not None and fid in fits:
            a = fits[fid]['apertures'][0]
            a['pos'] = tuple(p + .12 * q for p, q in zip(pos, n))
        log.append([fid, list(old), [round(c, 4) for c in f['pos']]])
    for t, sg in SIDES:
        for n, a, b in TRUNKS:
            move(n + t, (a, sg * TRUNK_Y, .38))
            feats[n + t]['end'] = (b, sg * TRUNK_Y, .38)
        for n, a, b in COOLANT:
            if n + t not in feats:
                row = dict(feats['CL0' + t], id=n + t, what='coolant line, %.1f long' % (b - a), pos=(b, sg * COOLANT_Y, .76), end=(a, sg * COOLANT_Y, .76))
                K.features.append(row)
                feats[n + t] = row
                log.append([n + t, None, [b, sg * COOLANT_Y, .76]])
                continue
            move(n + t, (b, sg * COOLANT_Y, .76))
            feats[n + t]['end'] = (a, sg * COOLANT_Y, .76)
        for n, (x, y, z, up) in wells().items():
            move(n + t, (x, sg * y, z), (0, 0, up))
        move('H3' + t, (HATCH3[0], sg * HATCH3[1], RIDGE + .028), (0, 0, 1))
    K.features[:] = [f for f in K.features if f['id'] not in GONE]
    K.fitdata[:] = [f for f in K.fitdata if f['id'] not in GONE]
    log += [[g, 'removed', None] for g in GONE]
    return log
