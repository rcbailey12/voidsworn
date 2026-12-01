# Issue 2437 (R486): build one sheet ship in cloud Blender (pip bpy 4.5) to a blend plus its model json, with the fit check
# and the weapon-match check, and no sheet renders (faster than build.py render). The detail agents rebuild with this after
# each kit edit, then render with drender.py.
# usage: V/bin/python dbuild.py <code> <outdir>
import sys, os, runpy, json
code, out = sys.argv[1], sys.argv[2]
REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..', '..', '..', '..'))
BUILD = os.path.join(REPO, 'tools', 'blender', 'build_sheets', 'build.py')
os.makedirs(out, exist_ok=True)
sys.argv = [BUILD, '--', code, out, 'fit']
rc = 0
try:
    runpy.run_path(BUILD, run_name='__main__')
except SystemExit as e:
    rc = int(e.code or 0)
import bpy
if rc:
    print('DBUILD FAIL: build.py exited', rc); sys.exit(rc)
mpath = os.path.join(out, code + '_model.json')
m = json.load(open(mpath))
# Artoo on PR 2446: build.py's fit mode exits 0 whatever the counts, so the gate is checked here, before anything is saved
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fitgate
# Codex on PR 2446 (round 5): the drawn torpedo swept out of every torp launcher at battle scale, touching nothing (torpsweep.py);
# its failures are a fit count, so fitgate fails them like any other
import torpsweep
m.setdefault('fit_counts', {})['TORP_SWEEP'] = torpsweep.gate(bpy, m, code, log=lambda s: print('DBUILD', s))
json.dump(m, open(mpath, 'w'), indent=1)
bad = fitgate.problems(m)
if bad:
    print('DBUILD FAIL:', '; '.join(bad)); sys.exit(1)
path = os.path.join(out, code + '.blend')
bpy.ops.wm.save_as_mainfile(filepath=path)
# triangle counts by part kind (outside) and by inside material, so each detail agent reports what its change cost
kinds = {p['id']: p['kind'] for p in m['parts']}
dg = bpy.context.evaluated_depsgraph_get(); tri = {'outside': {}, 'inside': {}}
for c, key in ((bpy.data.collections.get(code), 'outside'), (bpy.data.collections.get(code + '_inside'), 'inside')):
    for o in (c.all_objects if c else []):
        if o.type != 'MESH':
            continue
        e = o.evaluated_get(dg); me = e.to_mesh(); me.calc_loop_triangles(); n = len(me.loop_triangles); e.to_mesh_clear()
        k = kinds.get(o.get('grp'), 'hull') if key == 'outside' else (o.data.materials[0].name if o.data.materials else '?')
        tri[key][k] = tri[key].get(k, 0) + n
tri['total_outside'] = sum(tri['outside'].values()); tri['total_inside'] = sum(tri['inside'].values())
json.dump(tri, open(os.path.join(out, code + '_tris.json'), 'w'), indent=1, sort_keys=True)
print('DBUILD TRIS outside', tri['total_outside'], 'inside', tri['total_inside'])
print('DBUILD OK', path, 'fit', json.dumps(m.get('fit_counts')), 'weapon match', (m.get('weapon_match') or {}).get('result'))
