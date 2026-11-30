"""Issue 2410 receipts for a stage 5 job folder: the Sunward emissive audit (stack.emissive_audit) and the frost cap
(stack.frost_share over the decals the bake placed, read from CELL.json), which the shared bake does not run itself yet.
usage: R209_SHIP=<ship json> V/bin/python receipts.py JOB_DIR CELL   (Sunward jobs only; prints one JSON line)"""
import importlib.util, json, os, sys
from pathlib import Path
sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parents[4]
sys.path.insert(0, str(ROOT / 'tools' / 'blender' / 'kits' / 'shared'))
import bpy
job, cell = sys.argv[1:3]
sp = importlib.util.spec_from_file_location('stack_voidsworn', ROOT / 'tools' / 'blender' / 'kits' / 'voidsworn' / 'stack.py')
S = importlib.util.module_from_spec(sp); sp.loader.exec_module(S)
bpy.ops.wm.open_mainfile(filepath=os.path.join(job, cell + '.blend'))
rules = {r['name']: r for r in S.DECALS}
placed = [d for d in json.load(open(os.path.join(job, cell + '.json')))['paint']['decals'] if d['placed']]
hull = [o for o in bpy.data.objects if o.type == 'MESH' and o.get('role') == 'hull']
out = dict(job=job, emissive=S.emissive_audit(job, cell),
           frost=S.frost_share(hull, [dict(w=rules[d['rule']]['w'], h=rules[d['rule']]['h']) for d in placed]),
           decals_placed=len(placed), decals_missed=sum(1 for d in json.load(open(os.path.join(job, cell + '.json')))['paint']['decals'] if not d['placed']))
print('[2410 receipts]', json.dumps(out))
sys.exit(0 if out['emissive']['pass'] and out['frost']['ok'] else 1)
