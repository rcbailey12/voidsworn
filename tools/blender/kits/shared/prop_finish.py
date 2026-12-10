"""Paint a built prop (the neutral station, the shipyard and their wrecks) with the ships' own paint machinery.

Issue 2924 run 7 (Board, Dec 4 2026; Ryan 20:12 UTC: one model, never faked with paint): a prop is painted exactly the way a
sheet ship's stage 5 paints a hull. shared/paint_stack.run() bakes masks from the prop's own geometry, builds the neutral
stack's layers (kits/neutral/stack.py) and bakes unique albedo, ORM and normal atlases. Nothing here has a look of its own:

1. each kit object gets the stack zone for its kit zone (neutral stack KIT_ZONES) and a role: big plated surfaces on the hull
   atlas, frames and fittings on the parts atlas, lenses and lamps kept as their own lights;
2. the prop is scaled by 1 / REF_LENGTH for the bake, so every stack size (rivet pitch, scuffs, grime reach, occlusion) has the
   world size it has on the reference battleship, then scaled back;
3. a wreck's scorch comes from the shared wound contract (godot/fx/faction_looks.json "_neutral" wound, the fields the ships'
   MARK and wreck shaders read): a per-vertex burn amount around each break, painted by the stack's last colour layer.

Large props bake in several atlas groups (the shipyard is two hulls long and mostly frame): each group is one paint_stack.run()
with its own cell, so every group keeps the battleship texel density.
"""
import importlib.util
import math
import os
import sys

import bpy
import numpy as np
from mathutils import Matrix, Vector

HERE = os.path.dirname(os.path.abspath(__file__))
if HERE not in sys.path:
    sys.path.insert(0, HERE)
R209 = os.path.normpath(os.path.join(HERE, '..', '..', 'r209'))
if R209 not in sys.path:
    sys.path.insert(0, R209)
import paint_stack as PS

SCORCH_ATTR = '_ps_scorch'   # the leading underscore lets the glTF exporter carry it (export_attributes)


def neutral_stack():
    spec = importlib.util.spec_from_file_location('neutral_paint_stack', os.path.join(HERE, '..', 'neutral', 'stack.py'))
    S = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(S)
    S.authored_albedo = _scorch_layer(S)
    return S


def _scorch_layer(S):
    """the wound contract's burn, last colour layer of every zone: black soot at the break, heat-tinted steel around it"""
    w = S.wound()
    soot = tuple(w['scorch_col']); heat = tuple(w['heat_col'])
    weight = float(w['soot_weight']) * (.55 + float(w['wreck_soot']))

    def layer(c, col):
        from paint_stack import math_, mixc, node, ramp
        nt = c.nt
        burn = node(nt, 'ShaderNodeAttribute', attribute_type='GEOMETRY', attribute_name=SCORCH_ATTR).outputs['Fac']
        # broken up by soot drift, never a clean circle; the heat band sits on the outer shoulder of the burn
        drift = ramp(nt, c.noise(26.0, 4, .62), .30, .72)
        core = math_(nt, 'MULTIPLY', ramp(nt, burn, .30, .70), math_(nt, 'ADD', .78, math_(nt, 'MULTIPLY', drift, .22)))
        shoulder = math_(nt, 'MULTIPLY', ramp(nt, burn, .08, .38), math_(nt, 'SUBTRACT', 1, ramp(nt, burn, .45, .75)))
        col = mixc(nt, col, heat, math_(nt, 'MULTIPLY', shoulder, math_(nt, 'MULTIPLY', drift, .70)))
        return mixc(nt, col, soot, math_(nt, 'MULTIPLY', core, min(.97, weight), clamp=True))
    return layer


def set_scorch(objects, breaks, reach):
    """per-vertex burn amount (1 at a break, 0 at reach world units): breaks are (point, strength) in world space"""
    for ob in objects:
        if ob.type != 'MESH':
            continue
        me = ob.data
        if me.attributes.get(SCORCH_ATTR) is None:
            me.attributes.new(SCORCH_ATTR, 'FLOAT', 'POINT')
        n = len(me.vertices)
        co = np.empty(n * 3, np.float32); me.vertices.foreach_get('co', co)
        co = co.reshape(-1, 3)
        M = np.array(ob.matrix_world, np.float32)
        W = co @ M[:3, :3].T + M[:3, 3]
        v = np.zeros(n, np.float32)
        for (p, k, r) in breaks:
            d = np.linalg.norm(W - np.asarray(p, np.float32), axis=1)
            v = np.maximum(v, k * np.clip(1 - d / (r or reach), 0, 1) ** 1.3)
        me.attributes[SCORCH_ATTR].data.foreach_set('value', v)


def _placeholder(name):
    return bpy.data.materials.get(name) or bpy.data.materials.new(name)


def assign(objects, S, zone_of, emissive_of):
    """kit zone to stack zone and role. Returns (hull objects, part objects, light objects)"""
    H, P, G = [], [], []
    for ob in objects:
        if ob.type != 'MESH' or not ob.data.polygons:
            continue
        kit_zone = zone_of(ob)
        if emissive_of(ob):
            ob['emissive_zone'] = kit_zone
            ob['role'] = 'part'
            G.append(ob)
            continue
        zone = S.KIT_ZONES.get(kit_zone, S.FALLBACK)
        ob.data.materials.clear()
        ob.data.materials.append(_placeholder(zone))
        ob['role'] = 'hull' if zone in S.HULL_ZONES else 'part'
        (H if ob['role'] == 'hull' else P).append(ob)
    return H, P, G


def wire_occlusion(mat):
    """export the ORM map's red channel as glTF occlusion too (the packed AO the game's ao_light reads)"""
    if mat is None or not mat.use_nodes:
        return
    nt = mat.node_tree
    orm = next((n for n in nt.nodes if n.type == 'TEX_IMAGE' and n.image and n.image.name.endswith('_orm')), None)
    if orm is None or any(n.type == 'GROUP' and n.node_tree and n.node_tree.name == 'glTF Material Output' for n in nt.nodes):
        return
    group = bpy.data.node_groups.get('glTF Material Output')
    if group is None:
        group = bpy.data.node_groups.new('glTF Material Output', 'ShaderNodeTree')
        group.interface.new_socket(name='Occlusion', in_out='INPUT', socket_type='NodeSocketFloat')
    sep = nt.nodes.new('ShaderNodeSeparateColor')
    nt.links.new(orm.outputs['Color'], sep.inputs[0])
    node = nt.nodes.new('ShaderNodeGroup')
    node.node_tree = group
    nt.links.new(sep.outputs[0], node.inputs['Occlusion'])


def paint(groups, root, out, cell, res, parts_res, samples, S=None):
    """groups: lists of mesh objects already zoned by assign(); each group is one paint_stack.run() (its own atlases).
    root is the object every group hangs from (scaled for the bake). Returns the run reports."""
    S = S or neutral_stack()
    scene = bpy.context.scene
    os.makedirs(out, exist_ok=True)
    scene['r209_length_world'] = S.REF_LENGTH
    k = 1.0 / S.REF_LENGTH
    old = root.matrix_world.copy()
    root.matrix_world = Matrix.Scale(k, 4) @ old
    bpy.context.view_layer.update()
    reports = []
    everything = [o for g in groups for o in g]
    try:
        for i, group in enumerate(groups):
            members = set(group)
            # paint_stack.split() reads every mesh in the scene: everything outside this group (the other groups, the
            # modelled insides on their own interior trim) waits outside the scene for this run
            unlinked = []
            for o in list(scene.objects):
                if o.type != 'MESH' or o in members:
                    continue
                for col in list(o.users_collection):
                    col.objects.unlink(o)
                    unlinked.append((o, col))
            try:
                hull = [o for o in group if o.get('role') == 'hull']
                if not hull:
                    # paint_stack bakes a hull atlas for every run; give a frame-only group its largest pieces as hull
                    big = sorted((o for o in group if not o.get('emissive_zone')), key=lambda o: -len(o.data.polygons))
                    for o in big[:max(1, len(big) // 3)]:
                        o['role'] = 'hull'
                rep = PS.run(S, out, f'{cell}_g{i}', res, parts_res, samples, textures_dir=os.path.join(out, 'textures'))
                reports.append(dict(rep))
                for atlas in ('hull', 'parts'):
                    wire_occlusion(bpy.data.materials.get(f'{cell}_g{i}_{atlas}_mat'))
            finally:
                for o, col in unlinked:
                    col.objects.link(o)
    finally:
        root.matrix_world = old
        bpy.context.view_layer.update()
    return reports


def spatial_groups(objects, count, axis=0):
    """split objects into count groups of about equal surface area along an axis (by object centre)"""
    def area(o):
        return sum(p.area for p in o.data.polygons) * max(1e-9, abs(o.matrix_world.determinant())) ** (2 / 3)
    rows = []
    for o in objects:
        c = o.matrix_world @ (sum((Vector(b) for b in o.bound_box), Vector()) / 8)
        rows.append((c[axis], area(o), o))
    rows.sort(key=lambda r: r[0])
    total = sum(r[1] for r in rows) or 1.0
    out = [[] for _ in range(count)]
    acc = 0.0
    for _, a, o in rows:
        i = min(count - 1, int(acc / total * count))
        out[i].append(o)
        acc += a
    return [g for g in out if g]


def detail(code, groups, out, recipe):
    """recipe stage 5's detail check (tools/recipe/detail_check.py) over every atlas group, against the neutral floor (the
    Meridian floor, docs/ship_pipeline/detail_floors.md); each group's numbers weigh by the texels it measured"""
    import json
    sys.path.insert(0, os.path.normpath(os.path.join(HERE, '..', '..', '..', 'recipe')))
    import detail_check as D
    ship = json.load(open(recipe, encoding='utf-8'))
    floors, _, problem = D.floors_for(dict(ship, faction='neutral'))
    rows = []
    for i in range(groups):
        # the visible-texel weights go beside the export, so the station's export check re-measures the embedded maps
        m = D.measure(str(out), f'{code}_g{i}', weights_out=os.path.join(str(out), f'{code}_g{i}_weights.npz'))
        if m:
            rows.append(m)
    if not rows:
        rec = dict(verdict='FAIL', line=f'detail check FAIL: {code} has no measured skin', floors=floors)
    else:
        t = sum(r['texels'] for r in rows)
        m = {k: sum(r[k] * r['texels'] for r in rows) / t for k in D.KEYS}
        low = [k for k in D.KEYS if m[k] < floors[k]]
        line = 'normal relief %.2f deg (floor %.2f), albedo contrast %.3f (floor %.3f), roughness spread %.3f (floor %.3f), %d texels over %d atlas groups' % (
            m['normal'], floors['normal'], m['albedo'], floors['albedo'], m['rough'], floors['rough'], t, len(rows))
        verdict = 'FAIL' if low or problem else 'PASS'
        rec = dict(verdict=verdict, floors=floors, measured=m, groups=[{k: r[k] for k in ('normal', 'albedo', 'rough', 'texels')} for r in rows],
                   line=('PASS detail check: ' if verdict == 'PASS' else 'detail check FAIL: %s under the neutral floor: ' % ', '.join(low)) + line)
    with open(os.path.join(str(out), 'detail_check.json'), 'w', encoding='utf-8') as f:
        json.dump(rec, f, indent=1)
    print(rec['line'], flush=True)
    return rec
