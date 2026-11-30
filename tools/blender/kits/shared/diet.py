# The shared triangle diet (issue 2411, Wave 2 of contrib/opus/plans/ship_exteriors_plan.md, issue 1684). Stage 4 step, every
# faction, opt-in per ship json ("diet": 1). It deletes only the outside skin faces that nobody can ever see, intact or broken:
# a face whose front side lies inside another closed solid of the ship's outside skin. The underside of a plate sitting on the
# hull, the base of a part glued into a deck, a rivet's foot inside its plate, the end cap of a weld bead or tube segment inside
# the next one, a Glasswright ribbon's underside pressed into its pane. tools/recipe/tri_report.py counts these as "buried";
# the camera 170 and 26 pictures of issue 2411 show no visible loss on C14s_23 and I15_11.
# Never touched: insides (Interior Kit V2 and every object tagged inside, RULEBOOK 5.4), the inner face of a thick hull or pane
# (it faces into the ship, not into a solid: it shows on a broken piece), the underside (faces open space), anything that moves
# (turret turn pieces, door lobes) and anything with a live modifier (its faces are not the mesh's own). Moving objects and
# insides do not hide anything either. Kept faces keep their shading (their corner normals are set back as custom normals).
# A face counts as inside a solid when points just in front of it (its corners pulled 10 percent toward its centre, and the
# centre, each nudged NUDGE of the length along its normal) all lie inside one other object's closed skin: an odd number of
# that object's faces crossed along all six axes, and the same object for every point (issue 2425: two plates each covering
# part of a face leave the rest of it exposed, so that face is kept; common_cover). A point in the gap between two solids, behind an open sheet or outside
# everything fails at least one axis, so the test only ever keeps faces it is unsure of. Second guard: any face a battle view
# ray reaches (tri_report.py's views, at the camera 26 pixel size) is kept whatever the parity says. The face's own object is never the
# solid (a weld bead's cap inside the next bead of the same object is kept: unsure, so kept).
# usage: blender -b JOB/build/CELL.blend -P tools/blender/kits/shared/diet.py -- [dry=1]
#   saves the blend in place (dry=1: counts only) and prints one line "DIET <cell> faces_before=.. deleted=.. tris_before=..
#   tris_after=..". Stage 5 (tools/blender/r209/bake_sheet.py) runs it on the fresh build, before the paint, when the ship json
#   says "diet": 1, so the painted blend stage 7 exports is the dieted one; stage 4's audit reads the full build (a superset).
# The A16 death seam fixture (godot/fx/test/fixtures, tools/recipe/sheet_fixture_hash.py) does not opt in, so its record holds.
import os
import sys

NUDGE = 2e-5          # of the ship's length: how far in front of a face its test points sit
PRE = 0.01            # of the ship's length: only faces with another surface this close in front are tested at all
AXES = ((1, 0, 0), (-1, 0, 0), (0, 1, 0), (0, -1, 0), (0, 0, 1), (0, 0, -1))


def moving(o):
    """objects that move in game: turret turn pieces and door lobes (export7 cuts them out as their own nodes)"""
    return bool(o.get('door_lobe')) or str(o.get('role', '')) == 'turn' or str(o.get('turret', '')) in ('1', 'True')


def covering(axis_counts):
    """the objects whose closed skin holds one point: odd along every one of the six axes. axis_counts holds, per axis,
    {object: faces crossed}, or None where a ray got lost; returns a set (empty when nothing holds the point)"""
    odd = None
    for n in axis_counts:
        if n is None:
            return set()
        o = {k for k, c in n.items() if c % 2}
        odd = o if odd is None else odd & o
        if not odd:
            return set()
    return odd or set()


def common_cover(samples):
    """issue 2425 (Artoo on PR 2424): a face is buried only when ONE solid holds every test point in front of it. samples
    holds the covering() set of each point; two plates each covering part of the face leave part of it exposed, so keep it"""
    common = None
    for c in samples:
        common = set(c) if common is None else common & c
        if not common:
            return set()
    return common or set()


def is_inside(o):
    return str(o.get('inside', '')).lower() in ('1', 'true') or o.get('role') == 'interior' or \
        any(c.name.endswith('_inside') for c in o.users_collection)


def run(dry=False, cell=None, save=True, kills=None):
    """delete the buried faces of the open scene's outside skin; returns the counts. save writes the blend back in place."""
    import bpy
    import bmesh
    from mathutils import Vector
    from mathutils.bvhtree import BVHTree
    cell = cell or os.path.splitext(os.path.basename(bpy.data.filepath))[0]
    objs = [o for o in bpy.data.objects if o.type == 'MESH' and not o.hide_render and not is_inside(o) and not moving(o)]
    # one tree of every static outside face, world space
    V, F, owner, base = [], [], [], {}
    for oi, o in enumerate(objs):
        base[o.name] = len(F)
        M = o.matrix_world; dg = bpy.context.evaluated_depsgraph_get(); m = o.evaluated_get(dg).to_mesh()
        b = len(V); V += [M @ v.co for v in m.vertices]
        for p in m.polygons:
            F.append([b + i for i in p.vertices]); owner.append(oi)
        o.evaluated_get(dg).to_mesh_clear()
    if not F:
        print(f'DIET {cell} faces_before=0 deleted=0 tris_before=0 tris_after=0', flush=True)
        return dict(faces_before=0, deleted=0, tris_before=0, tris_after=0)
    lo = Vector((min(v.x for v in V), min(v.y for v in V), min(v.z for v in V)))
    hi = Vector((max(v.x for v in V), max(v.y for v in V), max(v.z for v in V)))
    length = max(hi - lo)
    tree = BVHTree.FromPolygons(V, F)
    axes = [Vector(a) for a in AXES]

    step = 1e-6 * length

    def crossings(p, d, skip):
        # every object the ray from p along d passes through, with how many of its faces it crosses (the tested object left out)
        n = {}
        for _ in range(256):
            loc, nor, i, dist = tree.ray_cast(p, d)
            if i is None:
                return n
            if owner[i] != skip:
                n[owner[i]] = n.get(owner[i], 0) + 1
            p = loc + d * step
        return None

    def solids_at(p, skip):
        # the other objects whose closed skin holds p: an odd count of its faces crossed along all six axes
        return covering(crossings(p, d, skip) for d in axes)

    # second guard: the battle camera's own rays (tools/recipe/tri_report.py: every tilt the rig allows, all the way round, at
    # the camera 26 pixel size) over everything that renders, insides and moving parts included; a face any ray hits is kept
    # even when it tested inside a solid (coincident skins fool the parity count: C14s_23's RC1 slab, issue 2411)
    sys.path.insert(0, os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..', 'recipe')))
    import numpy as np
    import tri_report as TR
    dg = bpy.context.evaluated_depsgraph_get(); TV, TT, TO = [], [], []; b = 0
    for o in bpy.data.objects:
        if o.type != 'MESH' or o.hide_render:
            continue
        m = o.evaluated_get(dg).to_mesh(); m.calc_loop_triangles(); M = o.matrix_world
        TV += [tuple(M @ v.co) for v in m.vertices]
        for lt in m.loop_triangles:
            TT.append([b + i for i in lt.vertices]); TO.append((o.name, lt.polygon_index))
        b += len(m.vertices); o.evaluated_get(dg).to_mesh_clear()
    TV = np.array(TV); TT = np.array(TT)
    ttree = BVHTree.FromPolygons([Vector(p) for p in TV], TT.tolist(), all_triangles=True)
    hits, _ = TR.cast_all(TV, TT, float((TV.max(0) - TV.min(0))[0]), lambda o_, d_: ttree.ray_cast(Vector(o_), Vector(d_))[2])
    seen = {TO[i] for i in np.nonzero(hits)[0]}
    kept_seen = 0
    tris_before = tris_after = faces_before = deleted = 0
    for o in objs:
        me = o.data
        tb = sum(len(p.vertices) - 2 for p in me.polygons); tris_before += tb; faces_before += len(me.polygons)
        if o.modifiers or not me.polygons:
            tris_after += tb; continue
        M = o.matrix_world; R = M.to_3x3().inverted().transposed()
        kill = []
        b0 = base[o.name]; me_i = objs.index(o)
        for p in me.polygons:
            own = b0 + p.index
            n = (R @ p.normal).normalized(); c = M @ p.center
            if n.length < 0.5:
                continue
            loc, nor, i, dist = tree.ray_cast(c + n * (NUDGE * length), n)
            if i is None or dist > PRE * length:
                continue
            pts = [c] + [(M @ me.vertices[k].co).lerp(c, 0.1) for k in p.vertices]
            if common_cover(solids_at(q + n * (NUDGE * length), me_i) for q in pts):
                if (o.name, p.index) in seen:
                    kept_seen += 1; continue
                kill.append(p.index)
        if kills is not None:
            kills[o.name] = list(kill)
        ta = tb - sum(len(me.polygons[k].vertices) - 2 for k in kill)
        tris_after += ta; deleted += len(kill)
        if kill and not dry:
            # the kept faces keep the shading they had: on a smooth object a vertex shared with a deleted face would otherwise
            # get a new averaged normal (I15_11's ribbon edges shifted a little at camera 26), so their corner normals are
            # stored and set back as custom normals (the glb carries them)
            dead = set(kill); smooth = any(p.use_smooth for p in me.polygons)
            keep_n = []
            if smooth:
                cn = me.corner_normals
                for p in me.polygons:
                    if p.index not in dead:
                        keep_n += [tuple(cn[li].vector) for li in p.loop_indices]
            bm = bmesh.new(); bm.from_mesh(me); bm.faces.ensure_lookup_table()
            bmesh.ops.delete(bm, geom=[bm.faces[k] for k in kill], context='FACES_ONLY')
            loose = [v for v in bm.verts if not v.link_faces]
            if loose:
                bmesh.ops.delete(bm, geom=loose, context='VERTS')
            bm.to_mesh(me); bm.free(); me.update()
            if smooth and len(keep_n) == len(me.loops):
                me.normals_split_custom_set(keep_n)
            o['diet_deleted'] = len(kill)
    print(f'DIET {cell} faces_before={faces_before} deleted={deleted} kept_seen={kept_seen} tris_before={tris_before} tris_after={tris_after}'
          f'{" (dry run)" if dry else ""}', flush=True)
    if save and not dry:
        bpy.ops.wm.save_as_mainfile(filepath=bpy.data.filepath)
    return dict(faces_before=faces_before, deleted=deleted, kept_seen=kept_seen, tris_before=tris_before, tris_after=tris_after)


if __name__ == '__main__':
    argv = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else []
    run(dry='dry=1' in argv)
