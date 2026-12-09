# Issue 3155 (D2): export receipt that the Sunward kit builds forged scale BY DEFAULT on any Sunward hull, and that the hull
# records its turrets. Generalises contrib/opus/tools/issue2851/default_receipt.py (Vigil only) to every Sunward ship json.
# It builds the hull exactly as recipe stage 4 does (tools/blender/r209/sheet_hull.py, no variant, no look flag) and counts
# what the kit laid: chevron lames, lapped courses, clean band tiers, domed rivet heads, old straight strakes (must be 0),
# triangles (the Vigil lays the same kit pieces by hand in its sheet, so forged_scale_calls is 0 there); then the turret pivots against the game's turret slots (arc T in godot/rules/data/tables.json): every T slot
# needs turning turrets, and a hull with no T slot records 0 turrets with its fixed guns named (casemates, spinal, bow guns
# never turn, RULEBOOK 6.17). It refuses to run when any VS_* / R209_PAINT_* / look-variant variable is set.
# Usage (bpy 4.5 module or Blender's own python):
#   env -i HOME=$HOME PATH=/usr/bin:/bin R209_SHIP=tools/recipe/ships/voidsworn_V17.json <python> forged_receipt.py OUT.json
# On the PC: set R209_SHIP and run: blender -b -P forged_receipt.py -- OUT.json
import os, sys, json, hashlib
REPO = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..', '..'))
FLAGS = [k for k in os.environ if k.startswith(('VS_', 'R209_PAINT', 'SHIP_FILE', 'LOOK_VARIANT', 'PILOT')) or 'VARIANT' in k]
argv = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else sys.argv[1:]
if FLAGS:
    raise SystemExit('forged_receipt: refuses to run with look/variant variables set: %s' % ', '.join(sorted(FLAGS)))
R = os.path.join(REPO, 'tools', 'blender', 'r209'); sys.path.insert(0, R)
for p in (os.path.join(REPO, 'tools', 'blender', 'kits', 'shared'), os.path.join(REPO, 'tools', 'recipe'),
          os.path.join(REPO, 'tools', 'blender', 'build_sheets')):
    sys.path.insert(0, p)
import bpy
import kit
import variants

COUNT = dict(forged_scale_calls=0, chevron_lames=0, lapped_courses=0, clean_band_tiers=0, rivet_heads=0,
             straight_strake_calls=0, straight_strakes=0)
_load = kit._load_kit


def _counting_kit(name):
    m = _load(name)
    if name != 'voidsworn':
        return m
    lames, courses, band, scale, strakes = m.scale_lames, m.clinker, m.collar_band, m.forged_scale, m.forged_plates

    def w_lames(*a, **k):
        r = lames(*a, **k); COUNT['chevron_lames'] += r[3]; COUNT['rivet_heads'] += len(r[2][1]) // 6; return r

    def w_courses(*a, **k):
        r = courses(*a, **k); COUNT['lapped_courses'] += r[3]; COUNT['rivet_heads'] += len(r[2][1]) // 6; return r

    def w_band(*a, **k):
        r = band(*a, **k); COUNT['clean_band_tiers'] += len(r[0]); COUNT['rivet_heads'] += len(r[1][1]) // 6; return r

    def w_scale(*a, **k):
        COUNT['forged_scale_calls'] += 1; return scale(*a, **k)

    def w_strakes(*a, **k):
        r = strakes(*a, **k); COUNT['straight_strake_calls'] += 1; COUNT['straight_strakes'] += r[2]; return r
    m.scale_lames, m.clinker, m.collar_band, m.forged_scale, m.forged_plates = w_lames, w_courses, w_band, w_scale, w_strakes
    return m


kit._load_kit = _counting_kit
CAP = {}
_build = variants.build


def _capture(design, game=None):
    K = _build(design, game); CAP['K'] = K; CAP['design'] = design; return K


variants.build = _capture
import sheet_hull as SH
ship = SH.load_ship()
code = ship.get('game_code')
if ship.get('faction') != 'voidsworn':
    raise SystemExit('forged_receipt: %s is not a Sunward hull' % code)
OUT = argv[0] if argv else os.path.join(os.getcwd(), '%s_forged_receipt.json' % code)
SH.build_geometry()
K = CAP['K']
meshes = [o for o in bpy.context.scene.objects if o.type == 'MESH']


def tris(o):
    return sum(len(p.vertices) - 2 for p in o.data.polygons)


c = dict(COUNT)
c['exterior_triangles_stage4'] = sum(tris(o) for o in meshes if o.get('role') != 'interior')
c['all_triangles_stage4'] = sum(tris(o) for o in meshes)

# turrets: the blend's turning pivots (kits/shared/turrets.py) against the game's turret slots
import turrets as TURRETS
pivots = TURRETS.pivots(bpy.context.scene)
game = ship.get('game_ship')
table = json.load(open(os.path.join(REPO, 'godot', 'rules', 'data', 'tables.json'), encoding='utf-8'))['tables']['HULLS']
slots = table.get(game, {}).get('w', [])
t_slots = [w for w, arc in slots if arc == 'T']
guns = [f for f in K.features if f.get('kind') in ('gun', 'spinal', 'lance')]
fixed = sorted({f['id'] for f in K.features if f.get('kind') in ('gun', 'spinal', 'lance')} - {pv.name[:-len('_turret')] for pv, _ in pivots})
turrets = dict(pivots=len(pivots), names=sorted(pv.name for pv, _ in pivots), turning_meshes=sum(len(ms) for _, ms in pivots),
               game_turret_slots=t_slots, game_slots=slots, fixed_guns=fixed,
               note=('%d turning turret(s) for %d T slot(s)' % (len(pivots), len(t_slots)) if t_slots else
                     '0 turrets by design: no T slot in the game table; every gun is fixed (%s)' % ', '.join(
                         '%s %s' % (w, a) for w, a in slots)))
turret_ok = (len(pivots) >= len(t_slots) and all(ms for _, ms in pivots)) if t_slots else not pivots

sheet = CAP['design'].__file__
inputs = [sheet, os.path.join(REPO, 'tools', 'blender', 'build_sheets', 'kit.py'),
          os.path.join(REPO, 'tools', 'blender', 'build_sheets', 'voidsworn_capital.py')] + \
         [os.path.join(REPO, 'tools', 'blender', 'kits', 'voidsworn', f) for f in ('parts.py', 'stack.py')]
rep = dict(code=code, game_ship=game, ship_json=os.path.relpath(os.environ.get('R209_SHIP', ''), REPO) if os.environ.get('R209_SHIP') else None,
           variant=CAP.get('game') if CAP.get('game') not in (None, game) else None, env_flags=FLAGS,
           built_by='tools/blender/r209/sheet_hull.py build_geometry (recipe stage 4, no variant, no look flag)',
           inputs={os.path.relpath(p, REPO): hashlib.sha256(open(p, 'rb').read()).hexdigest()[:16] for p in inputs},
           counts=c, turrets=turrets)
os.makedirs(os.path.dirname(os.path.abspath(OUT)), exist_ok=True)
json.dump(rep, open(OUT, 'w'), indent=1)
print('RECEIPT', code, json.dumps(c))
print('RECEIPT %s counts ' % code + ' '.join('%s=%s' % (k, v) for k, v in c.items()))
print('RECEIPT %s turrets %d pivots for %d T slots; %s' % (code, len(pivots), len(t_slots), turrets['note']))
ok = (c['chevron_lames'] > 0 and c['lapped_courses'] > 0 and c['straight_strakes'] == 0)
print('RECEIPT %s forged scale by default:' % code, 'PASS' if ok else 'FAILED')
print('RECEIPT %s turrets recorded:' % code, 'PASS' if turret_ok else 'FAILED')
sys.exit(0 if ok and turret_ok else 1)
