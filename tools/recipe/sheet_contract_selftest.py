# Ship recipe: prove the build sheet contract (issue 592; tools/blender/build_sheets/contract.py). It builds the ship's sheet
# with the sheet kit, keeps the sheet's own records, applies the contract, and checks that every datum the recipe reads came
# from the sheet unchanged in all but units: the outside is one ship length long; the class length is the sheet's; every
# transverse seam sits at the sheet's x; every gun and launcher muzzle is the kit's own, in the right data.js slot; every turret
# pivot survives with its turning meshes; every engine exit is the sheet's; the insides are visible as role interior; the hull
# thickness is the sheet's, scaled. Then three broken inputs must be refused, each by name: a ship whose data.js weapon list
# lacks one of the sheet's weapons, a longitudinal seam that runs across a transverse seam (each weakens one compartment), and
# a visible gun that is no data.js weapon (the weapon match, issue 676, R241).
# Every longitudinal seam of the sheet reaches r209_l_lines at its own height and span (issue 618: E11 authors two), and a
# data.js weapon and arc listed twice gets a gun of its own in each slot (issue 618: 'gauss T' twice on d_boss, d_harvester).
# Stage 4 runs it for every ship built from a sheet. usage: blender -b -P sheet_contract_selftest.py -- SHIP_JSON OUT_DIR
import os, sys, json, copy, importlib.util
HERE = os.path.dirname(os.path.abspath(__file__)); REPO = os.path.normpath(os.path.join(HERE, '..', '..'))
SHEETS = os.path.join(REPO, 'tools', 'blender', 'build_sheets'); sys.path.insert(0, SHEETS); sys.path.insert(0, HERE)
import bpy
from mathutils import Vector
import kit, contract, gamedata, variants

a = sys.argv[sys.argv.index('--') + 1:]
SHIP = json.load(open(a[0])); OUT = a[1]; os.makedirs(OUT, exist_ok=True)
rows = []; bad = 0


def check(ok, what):
    global bad
    bad += not ok; rows.append(('ok  ' if ok else 'BAD ') + ' ' + what); print(rows[-1], flush=True)


def build():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    sp = importlib.util.spec_from_file_location(SHIP['sheet'], os.path.join(SHEETS, 'ships', SHIP['sheet'] + '.py'))
    d = importlib.util.module_from_spec(sp); sp.loader.exec_module(d)
    K = variants.build(d, SHIP['game_ship']); bpy.context.view_layer.update()
    return d, K


d, K = build()
feats = copy.deepcopy(K.features); fit = copy.deepcopy(K.fitdata); inside = copy.deepcopy(K.inside)
shell = {o.name: md.thickness for o in bpy.context.scene.objects for md in o.modifiers if md.type == 'SOLIDIFY'}
n_inside = len(K.cin.objects)
rec = contract.to_recipe(K, SHIP); s = rec['scale']; sc = bpy.context.scene
outside = [o for o in K.coll.objects if o.type == 'MESH']
lo, hi = contract._bbox(outside)
check(abs((hi.x - lo.x) - 1.0) < 1e-4, f'the outside is one ship length long ({hi.x - lo.x:.6f})')
check(sc['r209_length_world'] == d.LENGTH, f'the class length is the sheet\'s ({sc["r209_length_world"]} = LENGTH {d.LENGTH})')
tx = sorted(r['x'] for r in inside if r.get('kind') == 'break' and r.get('orient', 'trans') == 'trans')
check(len(tx) == len(sc['r209_t_lines']) and all(abs(x * s - t) < 1e-6 for x, t in zip(tx, sc['r209_t_lines'])),
      f'{len(tx)} transverse seams at the sheet\'s stations')
lw = sorted([sum(p[1] for p in r['path']) / len(r['path']) * s, min(p[0] for p in r['path']) * s, max(p[0] for p in r['path']) * s]
            for r in inside if r.get('kind') == 'break' and r.get('orient') == 'long')
lg = sorted(json.loads(sc['r209_l_lines']))
check(len(lw) == len(lg) and all(abs(a_ - b_) < 1e-6 for u, v in zip(lw, lg) for a_, b_ in zip(u, v)),
      f'{len(lw)} longitudinal seams at the sheet\'s heights and spans')
hp = json.loads(sc['r209_hp']); weapons = gamedata.weapons(SHIP['game_ship'])
mz = {}
for m in hp['muzzles']: mz.setdefault(m['socket'], []).append(m)
ok = True
for f in fit:
    if f['kind'] not in ('gun', 'launcher'): continue
    src = f['muzzles'] if f['kind'] == 'gun' else [e['pos'] for e in f['apertures']]
    got = mz.get(f['id'], [])
    wk = next(x for x in feats if x['id'] == f['id']).get('weapon')
    ok &= len(got) == len(src) and all((Vector(m['tip']) - Vector(p) * s).length < 1e-6 for m, p in zip(got, src))
    ok &= all(weapons[m['slot']] == (wk, f['slot']) for m in got)
check(ok, f'{len(hp["muzzles"])} muzzles are the kit\'s own, each in the data.js slot of its weapon and arc')
check(set(m['slot'] for m in hp['muzzles']) == set(range(len(weapons))), f'every data.js slot ({len(weapons)}) has muzzles of its own')
pivots = [o for o in sc.objects if o.type == 'EMPTY' and o.get('turret')]
want = [f['id'] for f in fit if f['kind'] == 'gun' and f.get('mount') not in ('casemate', 'spinal')]   # a casemate or spinal gun is fixed
check(sorted(p.name[:-7] for p in pivots) == sorted(want) and all(any(c.type == 'MESH' for c in p.children) and isinstance(p['slot'], int) for p in pivots),
      f'{len(pivots)} turret pivots kept, each with its turning meshes and a data.js slot')
eng = [x for x in feats if x['kind'] == 'engine']
check(len(eng) == len(hp['engines']) and all((Vector(e['pos']) - Vector(x['exit']) * s).length < 1e-6 and abs(e['radius'] - x['radius'] * s) < 1e-9
                                             for e, x in zip(hp['engines'], eng)), f'{len(eng)} engine exits and bell radii are the sheet\'s')
meta_ok = all((e.get('shape') == x.get('shape')) and all(abs(e[k] - x[k] * s) < 1e-9 for k in ('width', 'height', 'recess', 'inner_r') if k in x)
              for e, x in zip(hp['engines'], eng))
check(meta_ok, 'engine nozzle shape and dimensional metadata survive contract scaling')
ins = [o for o in sc.objects if o.type == 'MESH' and o.get('role') == 'interior']
check(len(ins) == n_inside > 0 and not any(o.hide_render for o in ins), f'{len(ins)} inside objects are visible role interior')
if SHIP.get('destruct_v2') and getattr(K, 'interior_summary', {}).get('version') == 3:
    # Compare against K.room's original sheet rows, independently of the dressing pass.
    spaces = {r['name']: r for r in inside if r.get('kind') == 'space' and 'in_' + r['name'] not in sc.objects}
    boxes = json.loads(sc.get('r209_room_boxes', '[]'))
    check(sorted(r['name'] for r in boxes) == sorted(spaces), f'{len(spaces)} removed room markers retained as metadata')
    for box in boxes:
        room = spaces.get(box['name'])
        check(room and box['kind'] == room['mat'] and all(
            abs(box[end][i] - room[axis][j] * s) < 1e-6
            for i, axis in enumerate('xyz') for j, end in enumerate(('lo', 'hi'))),
            f'{box["name"]} retains its kind and scaled sheet bounds')
sk = [(o.name, md.thickness) for o in sc.objects for md in o.modifiers if md.type == 'SOLIDIFY']
check(sk and all(o.modifiers.get('skin') for o in sc.objects if o.name in shell) and all(abs(t - shell[n] * s) < 1e-9 for n, t in sk),
      f'the hull thickness is the sheet\'s, scaled, on {len(sk)} skin modifiers')

# broken inputs, each refused by name
# the ship's own data.js list with one of the sheet's weapons taken out (R225 (c): the item's own numbers, never another ship id;
# the first version swapped in c_marauder, which is A17's own ship and lacks nothing)
d, K = build(); own = gamedata.weapons(SHIP['game_ship'])
used = {(x.get('weapon'), f['slot']) for f in fit for x in feats if x['id'] == f['id'] and f['kind'] in ('gun', 'launcher')}
drop = next((w for w in own if w in used), None)
if drop is None:
    # issue 1413: an unarmed objective prop (gamedata.OBJECTIVES) has no weapon to take out; the decorative gun case below still runs
    check(not own and not used, 'an unarmed objective: no data.js weapon and no sheet weapon, so no weapon can be taken out')
else:
    lacking = [w for w in own if w != drop]
    _weapons = gamedata.weapons; gamedata.weapons = lambda gid, tables_json=None: lacking if gid == SHIP['game_ship'] else _weapons(gid, tables_json)
    try: contract.to_recipe(K, SHIP); check(False, f'a ship whose weapon list lacks a sheet weapon ({drop[0]} {drop[1]}) was refused')
    except contract.ContractError as e: check('names 0 slots' in str(e), f'a ship whose weapon list lacks a sheet weapon ({drop[0]} {drop[1]}) was refused: {e}')
    finally: gamedata.weapons = _weapons
d, K = build()
t0 = tx[0]
K.inside += [dict(kind='break', name='L-x', x=0, orient='long', path=[(t0 + 0.5, 0.5), (t0 - 0.5, 0.5)])]
try: contract.to_recipe(K, SHIP); check(False, 'a longitudinal seam across a transverse seam was refused')
except contract.ContractError as e: check('runs across the transverse seam' in str(e), f'a longitudinal seam across a transverse seam was refused: {e}')
# issue 676 (R241): a visible gun that is no data.js weapon is refused by the weapon match before the recipe sees the ship
d, K = build()
K.built.append(dict(id='X9', kind='gun', type='gun'))
try: contract.to_recipe(K, SHIP); check(False, 'a decorative gun with no data.js slot was refused')
except contract.ContractError as e: check('weapon match' in str(e) and 'EXTRA X9' in str(e), f'a decorative gun with no data.js slot was refused: {str(e)[:160]}')
json.dump(dict(ok=not bad, rows=rows, record=rec), open(os.path.join(OUT, 'sheet_contract_selftest.json'), 'w'), indent=1)
print('PASS the build sheet contract keeps the sheet\'s data' if not bad else 'FAIL the build sheet contract changed or lost a datum', flush=True)
sys.exit(1 if bad else 0)
