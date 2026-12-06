# Issue 3124: export receipt that the Meridian (hegemony) and Eclipse kits build the R540 surface BY DEFAULT on a hull.
# Lesson from 3018: an approved look built only behind a variant or flag came out as the old finish in its final bake.
# Builds the ship exactly as recipe stage 4 does (tools/blender/r209/sheet_hull.py, no look flag) and counts:
#   Eclipse: faces of the armour skins that carry the machined cut (ps_eclipse_cut > 0) and the band finish, per skin.
#   Meridian: machined flush panel pieces per plate job and whether each job is clipped to its skin (R540 + R551, the H10 path).
# Refuses to run with any VS_* / R209_PAINT* / variant variable set, so a pass means "a clean environment builds this".
# Usage (bpy 4.5 module or Blender's own python):
#   env -i HOME=$HOME PATH=/usr/bin:/bin R209_SHIP=tools/recipe/ships/<ship>.json <python> contrib/opus/tools/issue3124/r540_receipt.py OUT.json
import os, sys, json, hashlib
REPO = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..', '..'))
FLAGS = [k for k in os.environ if k.startswith(('VS_', 'R209_PAINT', 'SHIP_FILE', 'LOOK_VARIANT', 'PILOT')) or 'VARIANT' in k]
argv = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else sys.argv[1:]
if FLAGS:
    raise SystemExit('r540_receipt: refuses to run with look/variant variables set: %s' % ', '.join(sorted(FLAGS)))
R = os.path.join(REPO, 'tools', 'blender', 'r209'); sys.path.insert(0, R)
for p in (os.path.join(REPO, 'tools', 'blender', 'kits', 'shared'), os.path.join(REPO, 'tools', 'blender', 'kits'),
          os.path.join(REPO, 'tools', 'recipe'), os.path.join(REPO, 'tools', 'blender', 'build_sheets')):
    sys.path.insert(0, p)
import bpy
import variants

# Hulls whose panels need no skin clip, with the reason (Board reviews this list).
ALLOW_UNCLIPPED = {
    'O3_11': 'the relay beacon is a chamfered box with flat faces between its panel stations, so clipping changes nothing; '
             'its hull is lofted from ring_fine (death seam) and its panels from ring, so the two share no vertex layout',
}
CAP = {}
_build = variants.build
def _capture(design, game=None):
    K = _build(design, game); CAP['K'] = K; CAP['game'] = game; return K
variants.build = _capture

# Meridian: record each module_panels call (skin clipped or not, pieces laid).
HP_CALLS = []
def _wrap(HP):
    if getattr(HP, '_r540_wrapped', False) or not hasattr(HP, 'module_panels'):
        return HP
    orig = HP.module_panels
    def module_panels(rings, faces, *a, **kw):
        acc, laid = orig(rings, faces, *a, **kw)
        HP_CALLS.append(dict(faces=list(faces), skin_clipped=kw.get('skin_mesh') is not None, laid=int(laid),
                             tris=sum(sum(len(f) - 2 for f in F) for V, F in acc.values())))
        return acc, laid
    HP.module_panels = module_panels; HP._r540_wrapped = True
    return HP
import kit
_use_kit = kit.use_kit
def use_kit(name):
    HP = _wrap(_use_kit(name)); kit.HP = HP; return HP
kit.use_kit = use_kit

import sheet_hull as SH
ship = SH.load_ship()
OUT = argv[0] if argv else os.path.join(os.getcwd(), '%s_r540_receipt.json' % ship['game_code'])
SH.build_geometry()
K = CAP['K']
sc = bpy.context.scene
meshes = [o for o in sc.objects if o.type == 'MESH']
exterior = [o for o in meshes if o.get('role') != 'interior' and not o.get('inside')]
tris = lambda o: sum(len(p.vertices) - 2 for p in o.data.polygons)
fac = ship.get('faction')
counts = dict(exterior_objects=len(exterior), exterior_triangles_stage4=sum(tris(o) for o in exterior))
per = {}
if fac == 'eclipse':
    cut_faces = band_faces = coat_faces = 0
    for o in exterior:
        a = o.data.attributes.get('ps_eclipse_cut'); b = o.data.attributes.get('ps_eclipse_band')
        if a is None: continue
        n_cut = sum(1 for v in a.data if v.value > 0)
        n_band = sum(1 for v in b.data if v.value > 0) if b is not None else 0
        cut_faces += n_cut; band_faces += n_band; coat_faces += len(a.data)
        if n_cut: per[o.name] = dict(cut_faces=n_cut, band_faces=n_band, faces=len(a.data))
    counts.update(machined_objects=len(per), cut_faces=cut_faces, band_finish_faces=band_faces, machined_object_faces=coat_faces,
                  band_registers=len(getattr(K, '_eclipse_bands', {})))
    ok = len(per) > 0 and cut_faces > 0
elif fac == 'hegemony':
    counts.update(panel_jobs=len(HP_CALLS), panel_jobs_skin_clipped=sum(c['skin_clipped'] for c in HP_CALLS),
                  panel_cells_laid=sum(c['laid'] for c in HP_CALLS), panel_triangles=sum(c['tris'] for c in HP_CALLS))
    per = {'job_%d' % i: c for i, c in enumerate(HP_CALLS)}
    allowed = ALLOW_UNCLIPPED.get(ship['game_code'])
    ok = bool(HP_CALLS) and all(c['laid'] > 0 and (c['skin_clipped'] or allowed) for c in HP_CALLS)
    if allowed:
        counts['unclipped_allowed'] = allowed
else:
    raise SystemExit('r540_receipt: %s is not a Meridian or Eclipse ship' % ship.get('game_code'))
sheet = os.path.join(REPO, 'tools', 'blender', 'build_sheets', 'ships', ship['sheet'] + '.py')
kitd = os.path.join(REPO, 'tools', 'blender', 'kits', fac)
kitf = [os.path.join(kitd, f) for f in sorted(os.listdir(kitd)) if f.endswith('.py')]
rep = dict(code=ship['game_code'], game_ship=ship.get('game_ship'), faction=fac,
           ship_json=os.path.relpath(SH.SHIP, REPO), env_flags=FLAGS, pass_r540_default=ok,
           built_by='tools/blender/r209/sheet_hull.py build_geometry (recipe stage 4, no look flag)',
           inputs={os.path.relpath(p, REPO): hashlib.sha256(open(p, 'rb').read()).hexdigest()[:16] for p in [sheet] + kitf},
           counts=counts, detail=per)
json.dump(rep, open(OUT, 'w'), indent=1)
print('r540_receipt', ship['game_code'], 'PASS' if ok else 'FAIL', json.dumps(counts), flush=True)
