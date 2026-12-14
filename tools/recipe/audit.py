# Ship recipe, stage 4: audit an opened build (blender -b CELL.blend -P audit.py -- OUT.json): floating parts, parts across a break
# line, guns aimed backward or into the ship, with the shared one-pass audit (tools/blender/kits/shared/plumbing.py).
# It fails loudly (exit 1, and audit.json says why) when the build carries no transverse break lines of its own (common.set_break
# or the build sheet contract writes r209_t_lines into the blend; the module defaults belong to an older hull) or carries them
# empty, when its longitudinal seam (r209_l_line) is present but not one [z, x0, x1] with x0 < x1, when any gun
# lacks its mount normal (the into-the-ship test could not run for it; Muse condition 1 on PR 341), and when the audit lists any
# problem or any machine across a break line (R226, Board, Nov 12, from R186 "blown apart, never sliced": guns, turrets,
# casemates, launchers, engines, thrusters, claws and sensor masts ride whole with one piece; structure such as plating, ribs,
# rails and the launch bay may tear across and is listed in structure_across_seams; a part's kind comes from the build itself,
# tools/blender/kits/<kit>/parts.py MACHINES, and a seam with a plan path is tested along it). The longitudinal seam is optional (issue 592; the export contract's version 1 format,
# RECIPE.md stage 7): a build without one (r209_l_line missing or []) is audited on its transverse seams alone, and no seam is
# ever borrowed from another hull (RULEBOOK 0.9: a check reads the ship's own entry).
# What the floating test proves: every part intersects the hull or another part (BVH overlap: faces that cross), or has a sampled
# vertex within .002 of the hull. A part resting exactly on another part without crossing its faces is not excused by it. A part
# intersecting only another part is excused, so a chain of parts can hang off one that meets the hull; it does not prove each part
# sits on its own mount.
import os, sys, json
HERE = os.path.dirname(os.path.abspath(__file__))
for p in (os.path.join(HERE, '..', 'blender', 'r209'), os.path.join(HERE, '..', 'blender', 'kits', 'shared')): sys.path.insert(0, os.path.normpath(p))
import bpy
from mathutils import Vector
import common as C, plumbing as PB
out = sys.argv[sys.argv.index('--') + 1]
sc = bpy.context.scene
objs = [o for o in sc.objects if o.type == 'MESH']
hull = [o for o in objs if o.get('role') == 'hull']; parts = [o for o in objs if o.get('role') not in ('hull', 'glow', 'interior')]
guns = []
for g in json.loads(sc.get('r209_guns', '[]')):        # (name, aim) or (name, aim, mount normal), recorded by the hull module
    guns.append((g[0], Vector(g[1]), Vector(g[2]) if len(g) > 2 and g[2] is not None else None))
fail = []
L_LINE = tuple(sc.get('r209_l_line', ()))
# issue 618: a build sheet may author several longitudinal seams (r209_l_lines, JSON, the contract's home for them); an older
# build has at most the one r209_l_line
L_LINES = [tuple(v) for v in json.loads(sc['r209_l_lines'])] if 'r209_l_lines' in sc else ([L_LINE] if L_LINE else [])
if 'r209_t_lines' not in sc:
    fail.append('the build has no break lines of its own (r209_t_lines); the audit will not fall back to an older hull\'s')
elif not len(sc['r209_t_lines']):
    fail.append('the build\'s break lines are empty (r209_t_lines): an empty list tests no break line')
for ll in L_LINES:
    if len(ll) != 3 or not ll[1] < ll[2]:
        fail.append(f'the build\'s longitudinal seam is not one [z, x0, x1] with x0 below x1: {list(ll)}')
if not hull: fail.append('no hull object (role hull) in the build')
def _unarmed():
    """issue 1413: an objective prop (gamedata.OBJECTIVES, e.g. the Convoy transport) has no weapon slot, so no gun is right"""
    sys.path.insert(0, HERE)
    import gamedata
    try:
        return gamedata.weapons(str(sc.get('r209_game_ship', ''))) == []
    except ValueError:
        return False


if not guns and not _unarmed(): fail.append('no guns recorded (r209_guns is empty)')
else:
    bare = [g[0] for g in guns if g[2] is None]
    if bare: fail.append(f'{len(bare)} of {len(guns)} guns carry no mount normal, so the into-the-ship test could not run for them: ' + ', '.join(bare[:8]))
if fail:
    au = dict(result='FAIL', failures=fail, problems=[], crossing_break_lines=[], guns=len(guns), guns_with_normals=sum(g[2] is not None for g in guns))
else:
    T_PATHS = json.loads(sc.get('r209_t_paths', 'null')) or None      # a seam's plan path, written by the build sheet contract
    au = PB.audit(hull, parts, guns, t_lines=tuple(sc['r209_t_lines']), l_line=L_LINE, t_paths=T_PATHS, l_lines=L_LINES)
    au['guns'] = len(guns); au['break_lines'] = dict(t_lines=list(sc['r209_t_lines']), l_line=list(L_LINE), l_lines=[list(v) for v in L_LINES])
    au['result'] = 'FAIL' if (au['problems'] or au['crossing_break_lines']) else 'PASS'
# issue 3155 (Ryan Dec 8 2026, every faction): plate runs that stop short of their neighbour with bare hull between. A
# warning, never a stage failure (R555: look checks warn; plate_ends.py, self-test plate_ends_selftest.py).
# The mutated copies test hard failures. Scan the original build once, not every copy.
if not globals().get("AUDIT_SELFTEST", False):
    sys.path.insert(0, HERE)
    import plate_ends as PE
    try:
        pe = PE.check(objs)
        au['plate_ends'] = dict(share=round(pe['share'], 4), short_area=round(pe['short_area'], 5), samples=pe['samples'],
                                limit=PE.LIMIT, clusters=pe['clusters'][:12], note=pe.get('note', ''))
        if pe['share'] > PE.LIMIT:
            print('[audit] WARNING plate runs ending short: %.2f percent of the hull masses (limit %.2f), largest at %s'
                  % (100 * pe['share'], 100 * PE.LIMIT, pe['clusters'][0]['at'] if pe['clusters'] else '-'), flush=True)
    except Exception as e:   # the warning never stops the stage
        au['plate_ends'] = dict(error=repr(e))
json.dump(au, open(out, 'w'), indent=1)
print('[audit]', json.dumps(au)[:2000], flush=True)
print('[audit]', au['result'], flush=True)
sys.exit(0 if au['result'] == 'PASS' else 1)
