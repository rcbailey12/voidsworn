# Issue 2851 run 23: export receipt that the Sunward kit builds the Vigil's forged scale BY DEFAULT.
# Lesson from 3018: an approved look built only behind a variant came out as the old shell in its final bake. This builds
# V16_37 exactly as recipe stage 4 does (tools/blender/r209/sheet_hull.py, no variant, no look flag) and counts the forged
# scale pieces: clinker strakes, chevron lames, collars and clean bands, lips, rivet rows, bronze, triangles. It refuses to
# run when any VS_* / R209_PAINT_* / look-variant variable is set, so a pass means "a clean environment builds this".
# Usage (bpy 4.5 module or Blender's own python):
#   env -i HOME=$HOME PATH=/usr/bin:/bin R209_SHIP=tools/recipe/ships/voidsworn_S10.json <python> contrib/opus/tools/issue2851/default_receipt.py OUT.json
# On the PC: set R209_SHIP and run it with Blender: blender -b -P default_receipt.py -- OUT.json
import os, sys, json, re, hashlib
REPO = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..', '..'))
FLAGS = [k for k in os.environ if k.startswith(('VS_', 'R209_PAINT', 'SHIP_FILE', 'LOOK_VARIANT', 'PILOT')) or 'VARIANT' in k]
argv = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else sys.argv[1:]
OUT = argv[0] if argv else os.path.join(os.getcwd(), 'V16_37_default_receipt.json')
if FLAGS:
    raise SystemExit('default_receipt: refuses to run with look/variant variables set: %s' % ', '.join(sorted(FLAGS)))
R = os.path.join(REPO, 'tools', 'blender', 'r209'); sys.path.insert(0, R)
for p in (os.path.join(REPO, 'tools', 'blender', 'kits', 'shared'), os.path.join(REPO, 'tools', 'recipe'),
          os.path.join(REPO, 'tools', 'blender', 'build_sheets')):
    sys.path.insert(0, p)
import bpy, bmesh
import variants
CAP = {}
_build = variants.build
def _capture(design, game=None):
    K = _build(design, game); CAP['K'] = K; CAP['game'] = game; return K
variants.build = _capture
import sheet_hull as SH
ship = SH.load_ship()
if ship.get('game_code') != 'V16_37':
    raise SystemExit('default_receipt: R209_SHIP must be the Vigil (voidsworn_S10.json), got %r' % ship.get('game_code'))
SH.build_geometry()
K = CAP['K']
dg = bpy.context.evaluated_depsgraph_get()

def islands(o):
    bm = bmesh.new(); bm.from_mesh(o.data); bm.verts.ensure_lookup_table(); seen = set(); n = 0
    for v in bm.verts:
        if v.index in seen: continue
        n += 1; stack = [v]; seen.add(v.index)
        while stack:
            w = stack.pop()
            for e in w.link_edges:
                u = e.other_vert(w)
                if u.index not in seen: seen.add(u.index); stack.append(u)
    bm.free(); return n

def tris(o):
    return sum(len(p.vertices) - 2 for p in o.data.polygons)

meshes = [o for o in bpy.context.scene.objects if o.type == 'MESH']
kinds = {b['id']: b.get('kind') for b in K.built if str(b.get('id', '')).endswith('_plates')}
c = dict(clinker_strakes=0, chevron_lames=0, clinker_jobs=0, lame_jobs=0, collar_tiers=0, clean_band_tiers=0, rivet_objects=0,
         rivet_heads=0, edge_rails=0, bronze_pieces=0, separate_lip_strips=0)
per_job = {}
for job, kind in sorted(kinds.items()):
    nm = job[:-len('_plates')]
    objs = [o for o in meshes if o.name.startswith(nm + '_plates_')]
    n = sum(islands(o) for o in objs)
    per_job[nm] = dict(kind='lames' if kind == 'lame' else 'clinker', pieces=n, objects=len(objs))
    if kind == 'lame': c['chevron_lames'] += n; c['lame_jobs'] += 1
    else: c['clinker_strakes'] += n; c['clinker_jobs'] += 1
for o in meshes:
    n = o.name
    if re.match(r'S10_collar_(bow|stern)_\d+$', n): c['collar_tiers'] += 1
    elif re.match(r'S10_band\d+_[a-z]+(_cap)?$', n): c['clean_band_tiers'] += 1
    elif re.match(r'S10_rail_\d+$', n): c['edge_rails'] += 1
    elif n.startswith(('S10_portbezel_', 'S10_spirecollar_')): c['bronze_pieces'] += 1
    elif re.match(r'S10_.*_lips$', n): c['separate_lip_strips'] += 1
    if n.startswith('S10_') and n.endswith('_rivets'):
        c['rivet_objects'] += 1; c['rivet_heads'] += islands(o)
exterior = [o for o in meshes if o.get('role') != 'interior']
c['exterior_triangles_stage4'] = sum(tris(o) for o in exterior)
c['all_triangles_stage4'] = sum(tris(o) for o in meshes)
sheet = os.path.join(REPO, 'tools', 'blender', 'build_sheets', 'ships', 'voidsworn_S10.py')
kitf = [os.path.join(REPO, 'tools', 'blender', 'kits', 'voidsworn', f) for f in ('parts.py', 'stack.py')]
rep = dict(code='V16_37', ship_json=os.path.relpath(os.environ.get('R209_SHIP', ''), REPO) if os.environ.get('R209_SHIP') else None,
           variant=CAP.get('game') if CAP.get('game') != ship.get('game_ship') else None, env_flags=FLAGS,
           built_by='tools/blender/r209/sheet_hull.py build_geometry (recipe stage 4, no variant, no look flag)',
           inputs={os.path.relpath(p, REPO): hashlib.sha256(open(p, 'rb').read()).hexdigest()[:16] for p in [sheet] + kitf},
           counts=c, jobs=per_job)
os.makedirs(os.path.dirname(os.path.abspath(OUT)), exist_ok=True)
json.dump(rep, open(OUT, 'w'), indent=1)
print('RECEIPT', json.dumps(c))
# a plain line with no quotes, for findstr /c: in FINAL2851.bat
print('RECEIPT counts ' + ' '.join('%s=%s' % (k, v) for k, v in c.items()))
ok = c['clinker_strakes'] > 0 and c['chevron_lames'] > 0 and c['collar_tiers'] >= 4 and c['clean_band_tiers'] > 0 and c['separate_lip_strips'] == 0
print('RECEIPT forged scale by default:', 'PASS' if ok else 'FAILED')
sys.exit(0 if ok else 1)
