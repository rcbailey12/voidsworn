# Ship recipe: prove the hard point contract on the round 7 ship without Blender or the PC. It builds a small, valid ship glb
# from the real tools/recipe/ships/C15s_23.json and the real data.js weapon list, writes the manifest entry, and runs
# check_export.py on it: PASS with the full point set, then FAIL for each required point removed, each for its own reason. This
# is the "proved on the round 7 ship" half of issue 363 item 2; the real baked export is still checked on the PC by
# check_export_selftest.py inside stage 7.
# usage: python contract_selftest.py [SHIP_JSON]      (exit 0 when every case behaves)
import os, sys, json, struct, tempfile, shutil, subprocess
HERE = os.path.dirname(os.path.abspath(__file__)); REPO = os.path.normpath(os.path.join(HERE, '..', '..'))
sys.path.insert(0, HERE); sys.path.insert(0, os.path.join(REPO, 'tools', 'blender', 'kits', 'shared'))
import gamedata, hardpoints as H, check_export as CE

SHIPJ = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, 'ships', 'C15s_23.json')


def add(a, b): return [a[0] + b[0], a[1] + b[1], a[2] + b[2]]
def sub(a, b): return [a[0] - b[0], a[1] - b[1], a[2] - b[2]]
def mul(a, s): return [a[0] * s, a[1] * s, a[2] * s]
def dot(a, b): return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
def cross(a, b): return [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]
def norm(a):
    n = dot(a, a) ** .5
    return [a[0] / n, a[1] / n, a[2] / n] if n else [0, 0, 1]


def quat(fwd, up):
    """the glTF quaternion whose node -Z is fwd and +Y is up (check_export.quat_rot uses x, y, z, w)"""
    z = mul(norm(fwd), -1.0)                         # local +Z
    y = sub(norm(up), mul(z, dot(norm(up), z)))
    if dot(y, y) < 1e-9: y = [0, 1, 0] if abs(z[1]) < .9 else [1, 0, 0]
    y = norm(y); x = norm(cross(y, z))
    m = [[x[0], y[0], z[0]], [x[1], y[1], z[1]], [x[2], y[2], z[2]]]
    tr = m[0][0] + m[1][1] + m[2][2]
    if tr > 0:
        s = (tr + 1.0) ** .5 * 2; w = .25 * s; qx = (m[2][1] - m[1][2]) / s; qy = (m[0][2] - m[2][0]) / s; qz = (m[1][0] - m[0][1]) / s
    elif m[0][0] > m[1][1] and m[0][0] > m[2][2]:
        s = (1.0 + m[0][0] - m[1][1] - m[2][2]) ** .5 * 2; w = (m[2][1] - m[1][2]) / s; qx = .25 * s; qy = (m[0][1] + m[1][0]) / s; qz = (m[0][2] + m[2][0]) / s
    elif m[1][1] > m[2][2]:
        s = (1.0 + m[1][1] - m[0][0] - m[2][2]) ** .5 * 2; w = (m[0][2] - m[2][0]) / s; qx = (m[0][1] + m[1][0]) / s; qy = .25 * s; qz = (m[1][2] + m[2][1]) / s
    else:
        s = (1.0 + m[2][2] - m[0][0] - m[1][1]) ** .5 * 2; w = (m[1][0] - m[0][1]) / s; qx = (m[0][2] + m[2][0]) / s; qy = (m[1][2] + m[2][1]) / s; qz = .25 * s
    q = [qx, qy, qz, w]; n = sum(v * v for v in q) ** .5
    return [v / n for v in q]


def box(x0, x1, y0, y1, z0, z1):
    v = [[x0, y0, z0], [x1, y0, z0], [x1, y1, z0], [x0, y1, z0], [x0, y0, z1], [x1, y0, z1], [x1, y1, z1], [x0, y1, z1]]
    f = [(0, 2, 1), (0, 3, 2), (4, 5, 6), (4, 6, 7), (0, 1, 5), (0, 5, 4), (2, 3, 7), (2, 7, 6), (1, 2, 6), (1, 6, 5), (0, 4, 7), (0, 7, 3)]
    return v, f


def write_glb(path, nodes, materials, prims, asset_extra):
    """one mesh per mesh index (prim 'mesh', default 0, the ship), one primitive per material, positions float32 and indices
    uint16"""
    blob = b''; views = []; accs = []
    for pi, pr in enumerate(prims):
        pos, idx = pr['pos'], pr['idx']
        pb = b''.join(struct.pack('<3f', *p) for p in pos); pb += b'\0' * (-len(pb) % 4)
        ib = b''.join(struct.pack('<H', i) for i in idx); ib += b'\0' * (-len(ib) % 4)
        po = len(blob); blob += pb; io = len(blob); blob += ib
        views.append(dict(buffer=0, byteOffset=po, byteLength=len(pb), target=34962))
        views.append(dict(buffer=0, byteOffset=io, byteLength=len(ib), target=34963))
        mn = [min(p[k] for p in pos) for k in range(3)]; mx = [max(p[k] for p in pos) for k in range(3)]
        accs.append(dict(bufferView=len(views) - 2, componentType=5126, count=len(pos), type='VEC3', min=mn, max=mx))
        accs.append(dict(bufferView=len(views) - 1, componentType=5123, count=len(idx), type='SCALAR'))
    g = dict(asset=dict(version='2.0', generator='issue 363 contract selftest', extras=asset_extra),
             scene=0, scenes=[dict(nodes=[0])], nodes=nodes,
             meshes=[dict(primitives=[dict(attributes=dict(POSITION=2 * i), indices=2 * i + 1, material=pr.get('material', i)) for i, pr in enumerate(prims) if pr.get('mesh', 0) == m])
                     for m in range(1 + max(pr.get('mesh', 0) for pr in prims))],
             materials=materials, buffers=[dict(byteLength=len(blob))], bufferViews=views, accessors=accs)
    js = json.dumps(g, separators=(',', ':')).encode(); js += b' ' * (-len(js) % 4)
    with open(path, 'wb') as f:
        f.write(struct.pack('<4sII', b'glTF', 2, 12 + 8 + len(js) + 8 + len(blob)))
        f.write(struct.pack('<I4s', len(js), b'JSON')); f.write(js); f.write(struct.pack('<I4s', len(blob), b'BIN\0')); f.write(blob)


def build(ship, out):
    code = ship['game_code']; game = ship['game_ship']
    weapons = gamedata.weapons(game); cls = gamedata.ship_attr(game, 'cls'); fac = gamedata.ship_attr(game, 'fac')
    hangar = int(gamedata.ship_attr(game, 'hangar', default=0) or 0)
    hv, hf = box(-.5, .5, -.08, .08, -.25, .25)
    pv, pf = box(-.10, .10, .14, .16, -.08, .08)                   # a part surface, clear of the breach anchors
    nodes = [dict(name=code, mesh=0, children=[])]; extras = []

    def node(name, p, fwd, up, ex):
        nodes[0]['children'].append(len(nodes)); nodes.append(dict(name=name, translation=p, rotation=quat(fwd, up), extras=ex))

    # turrets (issue 560): every socket the ship json marks as a turret gets its own node on the deck (+Y the turning axis, -Z
    # the rest aim, the bow), a turning box as its child and two muzzles under it; the rest of the slot's guns stay fixed
    turret_socks = [(e['name'], e.get('slot')) for e in ship.get('parts', []) if e.get('part') == 'turret']
    turret_prims = []

    def turret(k, name, slot, x):
        wk, arc = weapons[slot]; lo, hi = H.turret_arc(arc)
        tn = len(nodes); nodes[0]['children'].append(tn)
        nodes.append(dict(name=f'turret_{k}', translation=[x, .08, 0], rotation=quat([1, 0, 0], [0, 1, 0]), children=[],
                          extras=dict(kind='turret', id=name, socket=name, slot=slot, weapon=wk, arc_lo=lo, arc_hi=hi, rest_yaw=0.0, rest_pitch=0.0)))
        nodes[tn]['children'].append(len(nodes)); nodes.append(dict(name=f'turret_{k}_turn', mesh=1 + k))
        bv, bf = box(-.03, .03, 0, .04, -.06, .03)
        turret_prims.append(dict(pos=bv, idx=[i for f in bf for i in f], mesh=1 + k, material=1))
        for j in range(2):
            nodes[tn]['children'].append(len(nodes))
            nodes.append(dict(name=f'hp_w{slot}_{wk}_{arc}_{2 * k + j}', translation=[-.015 + .03 * j, .02, -.06], rotation=[0, 0, 0, 1],
                              extras=dict(kind='gun', size='S', arc=arc, arc_deg={'F': 30, 'T': 135, 'P': 60, 'S': 60}[arc], slot=slot, weapon=wk,
                                          radius=.01, socket=name, turret=k)))
    for k, (name, slot) in enumerate(turret_socks):
        turret(k, name, int(slot), -.10 - .15 * k)
    turret_slots = {int(sl) for _, sl in turret_socks}
    # two barrels per weapon slot, on the hull surface (a slot served by turrets has its muzzles on them)
    for slot, (wk, arc) in enumerate(weapons):
        if slot in turret_slots: continue
        for k in range(2):
            if arc in ('P', 'S'):
                sg = -1 if arc == 'P' else 1
                node(f'hp_w{slot}_{wk}_{arc}_{k}', [.30 - .10 * k, .02, sg * .25], [0, 0, sg], [0, 1, 0],
                     dict(kind='gun', size='M', arc=arc, arc_deg={'F': 30, 'T': 135, 'P': 60, 'S': 60}[arc], slot=slot, weapon=wk, radius=.02, socket=f's{slot}'))
            elif arc == 'F':
                node(f'hp_w{slot}_{wk}_{arc}_{k}', [.5, .02, -.08 + .08 * k], [1, 0, 0], [0, 1, 0],
                     dict(kind='gun', size='M', arc=arc, arc_deg=30, slot=slot, weapon=wk, radius=.02, socket=f's{slot}'))
            else:
                node(f'hp_w{slot}_{wk}_{arc}_{k}', [-.10 - .10 * k, .08, 0], [1, 0, 0], [0, 0, 1],
                     dict(kind='gun', size='S', arc=arc, arc_deg=135, slot=slot, weapon=wk, radius=.02, socket=f's{slot}'))
    for k in range(3):
        ex_eng = H.engine_nozzle_extras(dict(name=f'e{k}', radius=.05, shape=H.engine_shape(fac),
                                             width=.092, height=.092, aspect=1.0, recess=.022, inner_r=.025), fac)
        node(f'hp_eng_{k}', [-.5, .02, -.10 + .10 * k], [-1, 0, 0], [0, 0, 1], ex_eng)
    if hangar:
        node('hp_bay_0', [.2, .08, 0], [1, 0, 0], [0, 1, 0], dict(kind='bay', hangar=hangar))
    for k, (sec, side) in enumerate(H.breach_layout(H.expected_breach(cls, fac))):
        x = {'prow': .35, 'mid': .03, 'eng': -.30}[sec]; sg = -1 if side == 'P' else 1
        node(f'hp_breach_{k}', [x, .02, sg * .25], [1, 0, 0], [0, 0, sg], dict(kind='breach', section=sec, side=side, clear=.12))
    node('hp_core', [0, 0, 0], [0, 1, 0], [0, 0, 1], dict(kind='core'))
    if cls not in ('Squadron', 'beacon', 'station'):
        for k, sg in enumerate((-1, 1)):
            node(f'hp_rcs_{k}', [.30, .02, sg * .25], [1, 0, 0], [0, 0, 1], dict(kind='rcs', side='P' if sg < 0 else 'S'))
            node(f'hp_board_{k}', [0, .02, sg * .25], [0, 0, sg], [0, 0, 1], dict(kind='board', side='P' if sg < 0 else 'S'))
    iv, inf = box(-.48, .48, -.01, .01, -.23, .23)
    nodes[0]['extras'] = dict(voidsworn_destruct=dict(version=1, interior_materials=[code + '_inside_0'],
                                                    seams=[dict(p=[.15, 0, 0], n=[1, 0, 0])]))
    write_glb(os.path.join(out, code + '.glb'), nodes,
              [dict(name=code + '_hull'), dict(name=code + '_parts'), dict(name=code + '_inside_0')],
              [dict(pos=hv, idx=[i for f in hf for i in f]), dict(pos=pv, idx=[i for f in pf for i in f]), dict(pos=iv, idx=[i for f in inf for i in f])] + turret_prims,
              dict(recipe='contract_selftest', ship=ship['ship'], unbaked=True, turrets_marked=[n for n, _ in turret_socks]))
    counts = {}
    for n in nodes[1:]:
        if not str(n.get('name', '')).startswith('hp_'): continue
        k = n['extras']['kind']; counts[k] = counts.get(k, 0) + 1
    json.dump(dict(name=ship.get('name') or code, faction=ship.get('faction'), cls=cls, band=H.band(cls),
                   length_world=ship.get('length_world', 0), hardpoints=counts, breaches=counts.get('breach', 0), turrets=len(turret_socks), files={}),
              open(os.path.join(out, 'manifest_entry.json'), 'w'), indent=1)
    return code


def run_check(shipj, out):
    r = subprocess.run([sys.executable, os.path.join(HERE, 'check_export.py'), shipj, out, 'unbaked=1'], capture_output=True, text=True)
    return r.returncode, r.stdout + r.stderr


def main():
    ship = json.load(open(SHIPJ)); tmp = tempfile.mkdtemp(prefix='hardpoint-contract-selftest-')
    bad = 0
    try:
        # the one table, spot checks against docs/playbooks/factions.md
        table = [('Frigate', 'corsair', 3), ('Frigate', 'ithar', 1), ('Destroyer', 'corsair', 4), ('Cruiser', 'corsair', 5),
                 ('Cruiser', 'ithar', 3), ('Carrier', 'chorus', 7), ('Battleship', 'hegemony', 6), ('Dreadnought', 'corsair', 9),
                 ('Frigate', 'chorus', 2), ('Squadron', 'chorus', 0)]
        for cls, fac, want in table:
            got = H.expected_breach(cls, fac)
            ok = got == want; bad += not ok
            print(('ok  ' if ok else 'WRONG'), f'breach {cls} {fac}: {got}, expected {want}')
        cls = gamedata.ship_attr(ship['game_ship'], 'cls'); fac = gamedata.ship_attr(ship['game_ship'], 'fac')
        want = H.expected_breach(cls, fac)
        print(f'[contract] round 7 ship {ship["ship"]} ({ship["game_ship"]}): {cls} of {H.faction_key(fac)}, expected breach anchors {want} (the shipped round 7 export has 6; a PC re-export is needed for the table)')
        d = os.path.join(tmp, 'good'); os.makedirs(d)
        code = build(ship, d)
        rc, txt = run_check(SHIPJ, d)
        ok = rc == 0 and 'PASS' in txt; bad += not ok
        print(('ok  ' if ok else 'WRONG'), 'the full point set on the round 7 ship: the check', 'passed' if rc == 0 else 'failed')
        if not ok: print(txt)
        # every required type removed once, each must fail for its own reason. The manifest entry is rewritten to match the
        # broken point set, so the only problem the check can name is the one this case broke.
        def put(b, g, blob):
            js = json.dumps(g, separators=(',', ':')).encode(); js += b' ' * (-len(js) % 4)
            with open(os.path.join(b, code + '.glb'), 'wb') as f:
                f.write(struct.pack('<4sII', b'glTF', 2, 12 + 8 + len(js) + 8 + len(blob)))
                f.write(struct.pack('<I4s', len(js), b'JSON')); f.write(js); f.write(struct.pack('<I4s', len(blob), b'BIN\0')); f.write(blob)
            c = {}
            for n in g['nodes']:
                ex = n.get('extras') or {}
                if ex.get('kind') and str(n.get('name', '')).startswith('hp_'): c[ex['kind']] = c.get(ex['kind'], 0) + 1
            m = json.load(open(os.path.join(b, 'manifest_entry.json')))
            m['hardpoints'] = c; m['breaches'] = c.get('breach', 0)
            json.dump(m, open(os.path.join(b, 'manifest_entry.json'), 'w'), indent=1)
        cases = [('gun', 'hp_w', 'weapon slot'), ('engine', 'hp_eng_', 'hp_eng'), ('breach', 'hp_breach_', 'hp_breach'),
                 ('core', 'hp_core', 'hp_core'), ('rcs', 'hp_rcs_', 'hp_rcs'), ('board', 'hp_board_', 'hp_board')]
        for name, prefix, why in cases:
            b = os.path.join(tmp, name); shutil.copytree(d, b)
            g, blob = CE.read_glb(os.path.join(b, code + '.glb'))
            for n in g['nodes']:
                if str(n.get('name', '')).startswith(prefix): n['name'] = 'x' + n['name']
            put(b, g, blob)
            rc, txt = run_check(SHIPJ, b)
            ok = rc != 0 and why in txt; bad += not ok
            print(('ok  ' if ok else 'WRONG'), f'no {name}: the check', 'refused it' if ok else 'did not name the missing ' + why)
        # issue 560: the same ship with its turrets merged into the ship mesh (turret nodes gone, their muzzles on the ship node)
        b = os.path.join(tmp, 'turret_merged'); shutil.copytree(d, b)
        g, blob = CE.read_glb(os.path.join(b, code + '.glb'))
        W, par = CE.world_matrices(g)
        for i, n in enumerate(g['nodes']):
            if str(n.get('name', '')).startswith('turret_') and not n['name'].endswith('_turn'):
                for c in list(n.get('children', [])):
                    if str(g['nodes'][c].get('name', '')).startswith('hp_w'):
                        g['nodes'][c]['translation'] = [float(v) for v in W[c][:3, 3]]; g['nodes'][c]['rotation'] = n['rotation']
                        n['children'].remove(c); g['nodes'][0]['children'].append(c)
                g['nodes'][0]['children'].remove(i); n['name'] = 'x' + n['name']; n.pop('extras', None); n['children'] = []
        put(b, g, blob)
        rc, txt = run_check(SHIPJ, b)
        ok = rc != 0 and 'merged it into the ship mesh' in txt and 'merged turret' in txt; bad += not ok
        print(('ok  ' if ok else 'WRONG'), 'turrets merged into the ship mesh: the check', 'refused it' if ok else 'let it through')
        if not ok: print(txt)
        # issue 560: a turret node whose barrels were left in the ship mesh (no turning mesh under it)
        b = os.path.join(tmp, 'turret_no_mesh'); shutil.copytree(d, b)
        g, blob = CE.read_glb(os.path.join(b, code + '.glb'))
        for n in g['nodes']:
            if str(n.get('name', '')).endswith('_turn'): n['name'] = n['name'] + 'x'
        put(b, g, blob)
        rc, txt = run_check(SHIPJ, b)
        ok = rc != 0 and 'no turning mesh' in txt; bad += not ok
        print(('ok  ' if ok else 'WRONG'), 'a turret with no turning mesh: the check', 'refused it' if ok else 'let it through')
        # one anchor fewer is the wrong class and faction count
        b = os.path.join(tmp, 'breach_count'); shutil.copytree(d, b)
        g, blob = CE.read_glb(os.path.join(b, code + '.glb'))
        [n for n in g['nodes'] if str(n.get('name', '')).startswith('hp_breach_')][-1]['name'] = 'x_breach'
        put(b, g, blob)
        rc, txt = run_check(SHIPJ, b)
        ok = rc != 0 and 'hp_breach' in txt and '4 written' in txt; bad += not ok
        print(('ok  ' if ok else 'WRONG'), 'one breach anchor short: the check', 'refused it for the class and faction count' if ok else 'let it through')
        # the round 7 ship ships six anchors; the same folder must be refused for the count the table gives it
        b = os.path.join(tmp, 'six_anchors'); shutil.copytree(d, b)
        g, blob = CE.read_glb(os.path.join(b, code + '.glb'))
        secs = [('prow', 'P'), ('prow', 'S'), ('mid', 'P'), ('mid', 'S'), ('eng', 'P'), ('eng', 'S')]
        for k in range(5, 6):
            sec, side = secs[k]; sg = -1 if side == 'P' else 1
            g['nodes'].append(dict(name=f'hp_breach_{k}', translation=[-.30, .02, sg * .25], rotation=quat([1, 0, 0], [0, 0, sg]),
                                   extras=dict(kind='breach', section=sec, side=side, clear=.12)))
            g['nodes'][0]['children'].append(len(g['nodes']) - 1)
        put(b, g, blob)
        rc, txt = run_check(SHIPJ, b)
        ok = rc != 0 and '6 written' in txt; bad += not ok
        print(('ok  ' if ok else 'WRONG'), 'the round 7 six-anchor export: the check', 'refused it (the table counts 5)' if ok else 'let it through')
        # issue 3140: hp_eng_* nozzle metadata contract across all 6 factions, Sunward explicit geometry,
        # Meridian aperture compatibility, and rejection of invalid nozzle shape extras
        shape_table = [('voidsworn', 'circle'), ('corsair', 'circle'), ('hegemony', 'rect'),
                       ('deathless', 'ring'), ('ithar', 'optic'), ('chorus', 'vent')]
        for f_name, want_shape in shape_table:
            got_shape = H.engine_shape(f_name)
            ok = got_shape == want_shape; bad += not ok
            print(('ok  ' if ok else 'WRONG'), f'engine shape {f_name}: {got_shape}, expected {want_shape}')
        sun_ex = H.engine_nozzle_extras(dict(name='eng_main', radius=0.055, shape='circle', width=0.10, height=0.10,
                                             aspect=1.0, recess=0.026, inner_r=0.0275), 'voidsworn')
        ok = (sun_ex['shape'] == 'circle' and abs(sun_ex['width'] - 0.10) < 1e-6 and abs(sun_ex['height'] - 0.10) < 1e-6
              and abs(sun_ex['aspect'] - 1.0) < 1e-6 and abs(sun_ex['recess'] - 0.026) < 1e-6
              and abs(sun_ex['inner_r'] - 0.0275) < 1e-6 and not H.engine_metadata_problems('hp_eng_0', sun_ex))
        bad += not ok
        print(('ok  ' if ok else 'WRONG'), 'Sunward hp_eng extras preserve shape, width, height, aspect, recess, inner_r')
        mer_ex = H.engine_nozzle_extras(dict(name='eng_rect', radius=0.04, aperture=[0.08, 0.03]), 'hegemony')
        ok = (mer_ex['shape'] == 'rect' and mer_ex['aperture'] == [0.08, 0.03] and abs(mer_ex['width'] - 0.08) < 1e-6
              and abs(mer_ex['height'] - 0.03) < 1e-6 and abs(mer_ex['aspect'] - (0.08 / 0.03)) < 1e-5
              and not H.engine_metadata_problems('hp_eng_0', mer_ex))
        bad += not ok
        print(('ok  ' if ok else 'WRONG'), 'Meridian hp_eng extras stay 100% compatible with aperture + rect shape')
        g_good, _ = CE.read_glb(os.path.join(d, code + '.glb'))
        eng_nodes = [n for n in g_good['nodes'] if str(n.get('name', '')).startswith('hp_eng_')]
        ok = bool(eng_nodes) and all(all(k in (n.get('extras') or {}) for k in ('shape', 'width', 'height', 'aspect', 'recess', 'inner_r', 'radius')) for n in eng_nodes)
        bad += not ok
        print(('ok  ' if ok else 'WRONG'), 'exported GLB preserves all hp_eng nozzle metadata keys alongside radius')
        b = os.path.join(tmp, 'bad_eng_shape'); shutil.copytree(d, b)
        g, blob = CE.read_glb(os.path.join(b, code + '.glb'))
        next(n for n in g['nodes'] if str(n.get('name', '')).startswith('hp_eng_'))['extras']['shape'] = 'hex_prism'
        put(b, g, blob)
        rc, txt = run_check(SHIPJ, b)
        ok = rc != 0 and 'extras.shape' in txt; bad += not ok
        print(('ok  ' if ok else 'WRONG'), 'invalid hp_eng extras.shape: the check', 'refused it' if ok else 'let it through')
        if not ok: print(txt)
        # issue 3140: hp_rcs_* modeled twin-bore mouths contract (V16 r=0.20, V17 r=0.22 + outward mount offset)
        rcs_ex = H.rcs_node_extras('P', (0.30, 0.25, 0.02), (1.0, 0.0, 0.0), (0.0, 0.0, 1.0),
                                   mouths=[(0.30, 0.285, 0.006), (0.30, 0.285, 0.034)],
                                   mouth_dir=(0.0, 1.0, 0.0), bore_radius=0.0038)
        ok = (len(rcs_ex.get('mouths', [])) == 2
              and abs(rcs_ex['mouths'][0][0] - (-0.035)) < 1e-5 and abs(rcs_ex['mouths'][0][1] - (-0.014)) < 1e-5
              and abs(rcs_ex['mouths'][1][1] - 0.014) < 1e-5
              and abs(rcs_ex['mouth_dir'][0] - (-1.0)) < 1e-5
              and abs(rcs_ex['radius'] - 0.0038) < 1e-6
              and not H.rcs_metadata_problems('hp_rcs_0', rcs_ex))
        bad += not ok
        print(('ok  ' if ok else 'WRONG'), 'hp_rcs extras convert Blender twin-bore mouths and mouth_dir to glTF node-local space')
        b = os.path.join(tmp, 'rcs_mouths_ok'); shutil.copytree(d, b)
        g, blob = CE.read_glb(os.path.join(b, code + '.glb'))
        next(n for n in g['nodes'] if str(n.get('name', '')).startswith('hp_rcs_'))['extras'].update(mouths=rcs_ex['mouths'], mouth_dir=rcs_ex['mouth_dir'], radius=rcs_ex['radius'])
        put(b, g, blob)
        rc, txt = run_check(SHIPJ, b)
        ok = rc == 0 and 'PASS' in txt; bad += not ok
        print(('ok  ' if ok else 'WRONG'), 'valid hp_rcs extras.mouths and mouth_dir: the check', 'passed' if ok else 'failed')
        if not ok: print(txt)
        b = os.path.join(tmp, 'rcs_mouths_bad'); shutil.copytree(d, b)
        g, blob = CE.read_glb(os.path.join(b, code + '.glb'))
        next(n for n in g['nodes'] if str(n.get('name', '')).startswith('hp_rcs_'))['extras']['mouths'] = [[0.0, 0.0]]
        put(b, g, blob)
        rc, txt = run_check(SHIPJ, b)
        ok = rc != 0 and 'extras.mouths' in txt; bad += not ok
        print(('ok  ' if ok else 'WRONG'), 'malformed hp_rcs extras.mouths: the check', 'refused it' if ok else 'let it through')
        if not ok: print(txt)
        # Codex Run 5 Blocker: extras.mouths without a finite non-zero extras.mouth_dir must be rejected by both
        # hardpoints.rcs_metadata_problems() and check_export.py.
        no_dir_probs = H.rcs_metadata_problems('hp_rcs_0', dict(kind='rcs', side='P', mouths=rcs_ex['mouths']))
        zero_dir_probs = H.rcs_metadata_problems('hp_rcs_0', dict(kind='rcs', side='P', mouths=rcs_ex['mouths'], mouth_dir=[0.0, 0.0, 0.0]))
        ok = any('mouth_dir' in p for p in no_dir_probs) and any('mouth_dir' in p for p in zero_dir_probs); bad += not ok
        print(('ok  ' if ok else 'WRONG'), 'hardpoints.rcs_metadata_problems rejects mouths-only and zero-length mouth_dir')
        b = os.path.join(tmp, 'rcs_mouths_no_dir'); shutil.copytree(d, b)
        g, blob = CE.read_glb(os.path.join(b, code + '.glb'))
        hp_rcs_n = next(n for n in g['nodes'] if str(n.get('name', '')).startswith('hp_rcs_'))
        hp_rcs_n['extras'].update(mouths=rcs_ex['mouths'], radius=rcs_ex['radius'])
        hp_rcs_n['extras'].pop('mouth_dir', None)
        put(b, g, blob)
        rc, txt = run_check(SHIPJ, b)
        ok = rc != 0 and 'extras.mouth_dir' in txt; bad += not ok
        print(('ok  ' if ok else 'WRONG'), 'mouths-only hp_rcs without extras.mouth_dir: the check', 'refused it' if ok else 'let it through')
        if not ok: print(txt)
        b = os.path.join(tmp, 'rcs_mouths_zero_dir'); shutil.copytree(d, b)
        g, blob = CE.read_glb(os.path.join(b, code + '.glb'))
        hp_rcs_n = next(n for n in g['nodes'] if str(n.get('name', '')).startswith('hp_rcs_'))
        hp_rcs_n['extras'].update(mouths=rcs_ex['mouths'], mouth_dir=[0.0, 0.0, 0.0], radius=rcs_ex['radius'])
        put(b, g, blob)
        rc, txt = run_check(SHIPJ, b)
        ok = rc != 0 and 'extras.mouth_dir' in txt; bad += not ok
        print(('ok  ' if ok else 'WRONG'), 'hp_rcs extras.mouths with zero-length mouth_dir: the check', 'refused it' if ok else 'let it through')
        if not ok: print(txt)
        # Codex Run 6 Blocker: string and boolean values in mouths, mouth_dir, radius, or bore_radius must NOT be
        # coerced by float() and must be rejected by both hardpoints.rcs_metadata_problems() and check_export.py.
        str_dir_probs = H.rcs_metadata_problems('hp_rcs_0', dict(kind='rcs', side='P', mouths=rcs_ex['mouths'], mouth_dir=['1.0', 0.0, 0.0]))
        bool_dir_probs = H.rcs_metadata_problems('hp_rcs_0', dict(kind='rcs', side='P', mouths=rcs_ex['mouths'], mouth_dir=[True, False, False]))
        str_m_probs = H.rcs_metadata_problems('hp_rcs_0', dict(kind='rcs', side='P', mouths=[['0.0', 0.0, 0.0]], mouth_dir=rcs_ex['mouth_dir']))
        bool_r_probs = H.rcs_metadata_problems('hp_rcs_0', dict(kind='rcs', side='P', mouths=rcs_ex['mouths'], mouth_dir=rcs_ex['mouth_dir'], radius=True, bore_radius='0.01'))
        ok = (any('mouth_dir' in p for p in str_dir_probs) and any('mouth_dir' in p for p in bool_dir_probs)
              and any('mouths' in p for p in str_m_probs)
              and any('radius' in p for p in bool_r_probs) and any('bore_radius' in p for p in bool_r_probs))
        bad += not ok
        print(('ok  ' if ok else 'WRONG'), 'hardpoints.rcs_metadata_problems rejects string/bool mouth_dir, mouths, radius, and bore_radius')
        for case_name, mut_fn, want_key in (
            ('rcs_mouth_dir_str', lambda ex: ex.update(mouths=rcs_ex['mouths'], mouth_dir=['1.0', 0.0, 0.0], radius=rcs_ex['radius']), 'extras.mouth_dir'),
            ('rcs_mouth_dir_bool', lambda ex: ex.update(mouths=rcs_ex['mouths'], mouth_dir=[True, False, False], radius=rcs_ex['radius']), 'extras.mouth_dir'),
            ('rcs_mouths_str', lambda ex: ex.update(mouths=[['-0.035', '-0.014', '0.0'], ['-0.035', '0.014', '0.0']], mouth_dir=rcs_ex['mouth_dir'], radius=rcs_ex['radius']), 'extras.mouths'),
        ):
            b = os.path.join(tmp, case_name); shutil.copytree(d, b)
            g, blob = CE.read_glb(os.path.join(b, code + '.glb'))
            hp_rcs_n = next(n for n in g['nodes'] if str(n.get('name', '')).startswith('hp_rcs_'))
            mut_fn(hp_rcs_n['extras'])
            put(b, g, blob)
            rc, txt = run_check(SHIPJ, b)
            ok = rc != 0 and want_key in txt; bad += not ok
            print(('ok  ' if ok else 'WRONG'), f'{case_name}: the check', 'refused it' if ok else 'let it through')
            if not ok: print(txt)
        # Codex Run 7 Blocker #2: float32-overflowing coordinates (1e39) and huge JSON integers (10**309) must
        # return clean validation errors in hardpoints.py and check_export.py with zero OverflowError tracebacks.
        huge_int = 10 ** 309
        ovf_m_probs = H.rcs_metadata_problems('hp_rcs_0', dict(kind='rcs', side='P', mouths=[[1e39, 0.0, 0.0]], mouth_dir=rcs_ex['mouth_dir']))
        huge_m_probs = H.rcs_metadata_problems('hp_rcs_0', dict(kind='rcs', side='P', mouths=[[huge_int, 0.0, 0.0]], mouth_dir=rcs_ex['mouth_dir']))
        huge_d_probs = H.rcs_metadata_problems('hp_rcs_0', dict(kind='rcs', side='P', mouths=rcs_ex['mouths'], mouth_dir=[huge_int, 0.0, 0.0]))
        huge_r_probs = H.rcs_metadata_problems('hp_rcs_0', dict(kind='rcs', side='P', mouths=rcs_ex['mouths'], mouth_dir=rcs_ex['mouth_dir'], radius=huge_int, bore_radius=1e39))
        ok = (any('mouths' in p for p in ovf_m_probs) and any('mouths' in p for p in huge_m_probs)
              and any('mouth_dir' in p for p in huge_d_probs)
              and any('radius' in p for p in huge_r_probs) and any('bore_radius' in p for p in huge_r_probs))
        bad += not ok
        print(('ok  ' if ok else 'WRONG'), 'hardpoints.rcs_metadata_problems cleanly rejects 1e39 and 10**309 with zero OverflowError')
        for case_name, mut_fn, want_key in (
            ('rcs_mouths_1e39', lambda ex: ex.update(mouths=[[1e39, 0.0, 0.0], [-0.035, 0.014, 0.0]], mouth_dir=rcs_ex['mouth_dir'], radius=rcs_ex['radius']), 'extras.mouths'),
            ('rcs_mouths_10pow309', lambda ex: ex.update(mouths=[[huge_int, 0.0, 0.0], [-0.035, 0.014, 0.0]], mouth_dir=rcs_ex['mouth_dir'], radius=rcs_ex['radius']), 'extras.mouths'),
            ('rcs_mouth_dir_10pow309', lambda ex: ex.update(mouths=rcs_ex['mouths'], mouth_dir=[huge_int, 0.0, 0.0], radius=rcs_ex['radius']), 'extras.mouth_dir'),
            ('rcs_radius_10pow309', lambda ex: ex.update(mouths=rcs_ex['mouths'], mouth_dir=rcs_ex['mouth_dir'], radius=huge_int), 'extras.radius'),
        ):
            b = os.path.join(tmp, case_name); shutil.copytree(d, b)
            g, blob = CE.read_glb(os.path.join(b, code + '.glb'))
            hp_rcs_n = next(n for n in g['nodes'] if str(n.get('name', '')).startswith('hp_rcs_'))
            mut_fn(hp_rcs_n['extras'])
            put(b, g, blob)
            rc, txt = run_check(SHIPJ, b)
            ok = rc != 0 and want_key in txt and 'OverflowError' not in txt and 'Traceback' not in txt; bad += not ok
            print(('ok  ' if ok else 'WRONG'), f'{case_name}: the check', 'refused it cleanly (no traceback)' if ok else 'failed or crashed')
            if not ok: print(txt)
        # Issue 3140 Phase 2 (splayed multi-bore RCS): validate optional per-bore extras.mouth_dirs contract.
        splay_ex = H.rcs_node_extras('P', [0.30, 0.25, 0.0], (1, 0, 0), (0, 0, 1),
                                     mouths=[[0.29, 0.28, 0.01], [0.31, 0.28, -0.01]],
                                     mouth_dir=[0.0, 1.0, 0.0],
                                     mouth_dirs=[[-0.447214, 0.894427, 0.0], [0.447214, 0.894427, 0.0]],
                                     bore_radius=0.008)
        splay_ok = (len(splay_ex.get('mouth_dirs', [])) == 2
                    and not H.rcs_metadata_problems('hp_rcs_0', splay_ex)
                    and any('mouth_dirs' in p for p in H.rcs_metadata_problems('hp_rcs_0', dict(splay_ex, mouth_dirs=[[0.0, 0.0, 1.0]])))
                    and any('mouth_dirs' in p for p in H.rcs_metadata_problems('hp_rcs_0', dict(splay_ex, mouth_dirs=[[0.0, 0.0, 0.0], [0.0, 0.0, 1.0]])))
                    and any('mouth_dirs' in p for p in H.rcs_metadata_problems('hp_rcs_0', dict(splay_ex, mouth_dirs=[[huge_int, 0.0, 0.0], [0.0, 0.0, 1.0]]))))
        bad += not splay_ok
        print(('ok  ' if splay_ok else 'WRONG'), 'hardpoints.rcs_node_extras / rcs_metadata_problems validate per-bore mouth_dirs and reject mismatch/zero/overflow')
        print('PASS the hard point contract is proved on the round 7 ship' if not bad else f'FAIL {bad} case(s) did not behave')
        return 0 if not bad else 1
    finally:
        print('Scratch retained:', tmp)


if __name__ == '__main__':
    sys.exit(main())
