"""CPU fleet gate for Chorus V3, including the Spitter seed pod (#2916, #1988).

Run blender -b --threads 4 --python-exit-code 1 -P tools/blender/kits/chorus/identity_selftest.py
The default comparison builds origin/main from an isolated git archive. Use -- --ref SHA
to reproduce a specific pre-rollout baseline. --baseline-hp FILE reuses the
unrounded JSON from a prior isolated snapshot. --save-scenes DIR saves the
tested recipe geometry for CPU proof renders outside the checkout.
"""
import json
import math
import os
import subprocess
import sys
import tarfile
import tempfile
from pathlib import Path
from unittest.mock import patch

import bmesh
import bpy
from mathutils import Vector
from mathutils.bvhtree import BVHTree


ARGS = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else []
BASE = '--snapshot' in ARGS
ROOT = Path.cwd() if BASE else Path(__file__).resolve().parents[4]
KITS = ROOT / 'tools/blender/kits'
SHEETS = KITS.parent / 'build_sheets'
RECIPE = ROOT / 'tools/recipe'
sys.path[:0] = list(map(str, (KITS, KITS / 'shared', SHEETS, SHEETS / 'ships', KITS.parent / 'r209', RECIPE)))
os.environ['PC_GPU_MODE'] = 'none'
import clash
import contract
import gamedata
import variants
import weapon_match
from paint3 import node
import plumbing as PB
from chorus import stack as S

FLEET = ('chorus_C13', 'chorus_C12', 'chorus_C14', 'chorus_C10', 'chorus_C11')


def build(code):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    path = RECIPE / 'ships' / (code + '.json')
    os.environ['R209_SHIP'] = str(path)
    recipe = json.loads(path.read_text(encoding='utf-8'))
    design = __import__(code)
    ship = variants.build(design, recipe['game_ship'])
    bpy.context.view_layer.update()
    if BASE:
        import kit
        for mod in (clash, contract, gamedata, variants, weapon_match, design, kit, kit.HP, S):
            assert Path(mod.__file__).resolve().is_relative_to(ROOT), mod.__file__
    return ship, recipe


def record(ship, recipe):
    with tempfile.TemporaryDirectory() as tmp:
        fit = clash.run(ship, tmp, ship.code, ship.length, verbose=False)
    print(ship.code, 'fit', fit['counts'], flush=True)
    # Main already has the extra Godot slot, but the old Spitter sheet predates it.
    # Only the archived contract needs the pre-1988 slot list.
    if BASE and ship.code == 'chorus_C13' and not any(f.get('weapon') == 'torp' for f in ship.features):
        old = gamedata.weapons(recipe['game_ship'])
        assert old.pop() == ('torp', 'F')
        with patch.object(gamedata, 'weapons', return_value=old):
            rec = contract.to_recipe(ship, recipe)
    else:
        rec = contract.to_recipe(ship, recipe)
    sc = bpy.context.scene
    result = {key: json.loads(sc['r209_' + key]) for key in ('hp', 'points', 'guns', 't_paths', 'l_lines')}
    result.update(scale=rec['scale'], lines=list(sc['r209_t_lines']),
                  pivots={o.name: [list(row) for row in o.matrix_world] for o in sc.objects
                          if o.type == 'EMPTY' and o.get('turret')})
    result['fit'] = sorted([[c['check'], c['part'], c['other'], sorted(set(c.get('bearings', [])))]
                            for c in fit['clashes']])
    return result


def baseline(ref):
    sha = subprocess.check_output(['git', 'rev-parse', ref], cwd=ROOT, text=True).strip()
    print('Isolated Chorus reference', sha, flush=True)
    with tempfile.TemporaryDirectory() as tmp:
        archive = Path(tmp) / 'source.tar'
        out = Path(tmp) / 'anchors.json'
        subprocess.run(['git', 'archive', '-o', str(archive), sha, 'tools/blender', 'tools/recipe',
                        'godot/rules/data', 'godot/render/hull_table.gd'], cwd=ROOT, check=True)
        with tarfile.open(archive) as tf:
            tf.extractall(tmp, filter='data')
        env = dict(os.environ)
        env.pop('PYTHONPATH', None)
        subprocess.run([bpy.app.binary_path, '-b', '--threads', '4', '--python-exit-code', '1',
                        '-P', str(Path(__file__).resolve()), '--', '--snapshot', str(out)],
                       cwd=tmp, env=env, check=True)
        return json.loads(out.read_text())


def snapshot():
    data = {}
    for code in FLEET:
        data[code] = record(*build(code))
        print('Baseline complete', code, flush=True)
    Path(ARGS[ARGS.index('--snapshot') + 1]).write_text(json.dumps(data))


fails = 0


def check(ok, what):
    global fails
    print(('PASS ' if ok else 'FAIL ') + what, flush=True)
    fails += 0 if ok else 1


def _mesh_islands(verts, faces):
    adj = {}
    for fi, f in enumerate(faces):
        for v in f:
            adj.setdefault(v, []).append(fi)
    seen = [False] * len(faces)
    islands = []
    for fi in range(len(faces)):
        if seen[fi]:
            continue
        comp = []
        stack = [fi]
        seen[fi] = True
        while stack:
            cur = stack.pop()
            comp.append(faces[cur])
            for v in faces[cur]:
                for nb in adj.get(v, ()):
                    if not seen[nb]:
                        seen[nb] = True
                        stack.append(nb)
        islands.append(comp)
    return islands


def _island_signed_volume(verts, isl_faces):
    vol = 0.0
    for f in isl_faces:
        if len(f) < 3:
            continue
        v0 = verts[f[0]]
        for k in range(1, len(f) - 1):
            vol += v0.dot(verts[f[k]].cross(verts[f[k + 1]])) / 6.0
    return vol


def _bvh_from_obj(obj):
    mw = obj.matrix_world
    verts = [mw @ v.co for v in obj.data.vertices]
    faces = [tuple(p.vertices) for p in obj.data.polygons]
    return BVHTree.FromPolygons(verts, faces) if faces else None


def check_seed_sweep(muzzle, meshes):
    """Sweep every GLB vertex continuously through the push, in recipe coordinates."""
    sys.path.insert(0, str(ROOT / 'contrib/opus/experiments/detail_agents/tools'))
    import torpsweep
    game = torpsweep.game()
    verts, faces = torpsweep.load_round('chorus')
    assert verts and faces and game['CAP'] is not None
    length = torpsweep.drawn_length('Destroyer')
    ka = max(game['VIS_K'], min(game['KMAX'], max(game['KMIN'], length / game['DIV'])))
    size = ka * game['CAP'] * game['ROUND']
    push = ka * game['TRAVEL'] * game['PUSH']
    tip = Vector(muzzle['tip'])
    bore, up = Vector(muzzle['aim']), Vector(muzzle['normal'])
    points, polygons, names = [], [], []
    for obj in meshes:
        offset = len(points)
        points.extend(obj.matrix_world @ v.co for v in obj.data.vertices)
        polygons.extend(tuple(offset + i for i in p.vertices) for p in obj.data.polygons)
        names.extend([obj.name] * len(obj.data.polygons))
    obstacles = BVHTree.FromPolygons(points, polygons)
    bow = max(v.x for v in points)
    print(f'SWEEP chorus_torp.glb vertices={len(verts)} triangles={len(faces)} cap={game["CAP"]} '
          f'drawn_scale={size:.5f} push={push:.5f} hull_length={length:.5f}', flush=True)

    def sweep(axis, target):
        # _launch_dir in Blender axes (+Z up), for targets in the forward arc.
        d = axis.normalized()
        if d.z > .55:
            d = (d + target * 1.1).normalized()
        if d.z > game['RISE']:
            flat = Vector((d.x, d.y, 0)).normalized()
            d = flat * math.sqrt(1 - game['RISE'] ** 2) + up * game['RISE']
        pose = torpsweep.pose_basis(d)
        start = [tip + (pose @ v) * (size / length) for v in verts]
        # The end is wholly beyond the bow. A vertex already inside a solid
        # must cross its surface on the way out, even between animation frames.
        assert min(v.x for v in start) + d.x * push / length > bow
        hits = {}
        for v in start:
            face = obstacles.ray_cast(v, d, push / length)[2]
            if face is not None:
                hits[names[face]] = hits.get(names[face], 0) + 1
        return d, hits

    for angle in (0, 45, -45):
        a = math.radians(angle)
        target = Vector((math.cos(a), math.sin(a), 0))
        d, hits = sweep(bore if muzzle.get('launch_along_bore') else up, target)
        check(not hits and (d - bore).length < 1e-6,
              f'C13 {angle:+d} deg: swept vertex hits={sum(hits.values())} {hits}, axis={tuple(d)}')
        if angle:
            _, control = sweep(up, target)
            check(any(name in control for name in ('L1_mount_tissue', 'L1_mount_pit')),
                  f'C13 {angle:+d} deg: old deck launch detected {sum(control.values())} hits {control}')


def check_stack_zero_metal_and_r542():
    code = json.loads(Path(os.environ['R209_SHIP']).read_text(encoding='utf-8'))['game_code']
    stack = S.for_ship(code) or S
    for z in ('cartilage', 'sinew', 'bio_seam'):
        check(z in S.ZONES, f'chorus.stack: organic trim zone {z!r} registered in ZONES')
        check(z in stack.ZONES, f'{code}: trim zone {z!r} present in active stack')

    check('spiracle_bio' not in S.ZONES, 'chorus.stack: legacy spiracle_bio zone removed cleanly')

    # Verify R542 palette bounds for new trim constants
    sr, sg, sb = S.BIO_SEAM_COLOR
    check(sg / max(1e-6, sr) <= 0.90 and sb / max(1e-6, sr) <= 0.20 and S.BIO_SEAM_STRENGTH <= 0.65,
          f'chorus.stack R542: bio_seam color murky olive-amber ({S.BIO_SEAM_COLOR}, str={S.BIO_SEAM_STRENGTH})')
    cart_hi = S.ZONES['cartilage'][0]
    check(max(cart_hi) <= 0.20 and cart_hi[2] <= 0.08,
          f'chorus.stack R542: cartilage stays smoked ochre-horn, never bleached white ({cart_hi})')

    # Evaluate every single zone in S.ZONES via surface_layers and verify metallic == 0.0
    class _DummyCtx:
        def __init__(self, nt):
            self.nt = nt
            self.tc = node(nt, 'ShaderNodeTexCoord')
            self.geo = node(nt, 'ShaderNodeNewGeometry')
            a1 = node(nt, 'ShaderNodeAmbientOcclusion')
            self.ao = a1.outputs['AO']
            self.aol = a1.outputs['AO']
            self.edge = a1.outputs['AO']
            self.wpos = self.tc.outputs['Object']
            self.pos = self.wpos
            xyz = node(nt, 'ShaderNodeSeparateXYZ')
            nt.links.new(self.pos, xyz.inputs[0])
            self.x, self.y, self.z = xyz.outputs[0], xyz.outputs[1], xyz.outputs[2]
            self.scale = 1.0

        def noise(self, scale, detail=3, rough=0.5, stretch=None, w=0.0):
            n = node(self.nt, 'ShaderNodeTexNoise')
            n.inputs['Scale'].default_value = scale
            self.nt.links.new(self.pos, n.inputs['Vector'])
            return n.outputs['Fac']

        def bevel_edge(self, radius, gain):
            return self.edge

    non_zero_metal = []
    for zone in sorted(stack.ZONES):
        m = bpy.data.materials.new(f'_chk_metal_{zone}')
        m.use_nodes = True
        nt = m.node_tree
        nt.nodes.clear()
        c = _DummyCtx(nt)
        layers = stack.surface_layers(c, zone, {})
        metal = layers[3]
        if not isinstance(metal, (int, float)) or float(metal) != 0.0:
            non_zero_metal.append((zone, metal))
        bpy.data.materials.remove(m)
    check(not non_zero_metal, f'chorus.stack: metallic == 0.0 across all {len(stack.ZONES)} ZONES (violations={non_zero_metal})')


def check_hull(code, state, base):
    sc = bpy.context.scene
    pilot = code == 'chorus_C11'
    spitter = code == 'chorus_C13'
    scale = state['scale']
    weapons = gamedata.weapons(sc['r209_game_ship'])
    hp = state['hp']
    old = json.loads(json.dumps(state))
    # Compare the entire unrounded recipe, including all RCS mouth vectors,
    # turrets, engine geometry and tear paths.
    if pilot:
        # The two bow throats used to share slot 1. Only M2's slot number changed.
        bow = {m['socket']: m for m in old['hp']['muzzles'] if m['socket'] in ('M1', 'M2')}
        assert bow['M1']['slot'] == 1 and weapons[1] == ('tendril', 'F')
        assert bow['M2']['slot'] == 2 and weapons[2] == ('bioplasma', 'F')
        if any(q['socket'] == 'M2' and q['slot'] == 1 for q in base['hp']['muzzles']):
            bow['M2']['slot'] = 1
    if spitter:
        new = [m for m in hp['muzzles'] if m['socket'] == 'L1']
        assert len(new) == 1 and new[0]['name'] == 'L1_0', new
        m = new[0]
        assert m['slot'] == 2 and weapons[2] == ('torp', 'F')
        assert m['aim'] == [1, 0, 0] and m['normal'] == [0, 0, 1]
        assert (Vector(m['tip']) / scale - Vector((4.64, 0, -1.02))).length < 1e-5
        assert abs(m['radius'] / scale - .10) < 1e-6
        assert [q for q in hp['muzzles'] if q['slot'] == 2] == [m]
        # Once main contains the new launcher, compare it like any other anchor.
        if not any(q['socket'] == 'L1' for q in base['hp']['muzzles']):
            old['hp']['muzzles'].remove(m)
            old['guns'].remove(['L1', [1, 0, 0], [0, 0, 1]])
    fits = old.pop('fit')
    for key in old:
        check(old[key] == base[key], f'{code}: exact origin/main {key}')
    for kind in ('ARC', 'SWEEP'):
        check([c for c in fits if c[0] == kind] == [c for c in base['fit'] if c[0] == kind],
              f'{code}: {kind} blocked bearings and contacts unchanged')
    added = [c for c in fits if c not in base['fit']]
    check(not added, f'{code}: no new fit findings ({added[:8]})')
    print('Main fit counts:', {k: sum(c[0] == k for c in base['fit'])
                               for k in sorted({c[0] for c in base['fit']})}, flush=True)

    expected = {'dorsal_crests', 'dorsal_keels', 'flank_pleats', 'pleat_ribs',
                'pleat_sutures', 'bio_seams', 'collar_sinews'}
    if pilot:
        expected.update(('carapace_ribs', 'collar_tendons', 'nerve_veins'))
    trim = [o for o in sc.objects if o.name.startswith('chorus_trim_') or o.get('chorus_trim')]
    actual = {o.name.removeprefix('chorus_trim_') for o in trim}
    check(actual == expected, f'{code}: only V3 organic trim objects, difference={actual ^ expected}')
    launcher = [o for o in sc.objects if spitter and o.type == 'MESH' and o.get('grp') == 'L1']
    if spitter:
        assert launcher and all(o.get('machine') and o.get('part_kind') == 'launcher' for o in launcher)
        assert {o.name for o in launcher} == {'L1_mount_' + mat for mat in ('flesh', 'flesh2', 'pit', 'tissue')}
    body = bpy.data.objects[code + '_hull']
    meshes = [o for o in sc.objects if o.type == 'MESH' and o.get('role') != 'interior']
    if spitter:
        check_seed_sweep(m, meshes)
    hull_objs = [o for o in meshes if o.get('role') == 'hull']
    parts = [o for o in meshes if o.get('role') != 'hull']
    fittings = [(o.name, _bvh_from_obj(o)) for o in meshes
                if o != body and o not in trim + launcher and len(o.data.polygons)]
    hull = _bvh_from_obj(body)
    attr = body.data.attributes.get('flank_sac_region')
    sacs = None
    if attr:
        sac_faces = [tuple(f.vertices) for f in body.data.polygons
                     if any(attr.data[i].value > 0 for i in f.vertices)]
        if sac_faces:
            sacs = BVHTree.FromPolygons([body.matrix_world @ v.co for v in body.data.vertices], sac_faces)
    assert not pilot or sacs
    t_lines = state['lines']
    bands = []
    for x, path in zip(t_lines, state['t_paths']):
        xs = [x] + [p[0] for p in path or []]
        bands.append((min(xs), max(xs)))
    islands = []
    hits, bad, crossed, centers = [], [], [], []
    tris = 0
    for ob in trim + launcher:
        assert ob in launcher or (ob.get('grp') == 'hull' and ob.get('role') == 'hull')
        bm = bmesh.new()
        bm.from_mesh(ob.data)
        assert all(e.is_manifold and e.is_contiguous for e in bm.edges), ob.name
        assert all(f.calc_area() > 1e-11 for f in bm.faces), ob.name
        bm.free()
        verts = [ob.matrix_world @ v.co for v in ob.data.vertices]
        faces = [tuple(f.vertices) for f in ob.data.polygons]
        tris += len(ob.data.loop_triangles)
        for i, fs in enumerate(_mesh_islands(verts, faces)):
            tag = (ob.name, i)
            used = sorted({v for f in fs for v in f})
            remap = {v: j for j, v in enumerate(used)}
            pts = [verts[v] for v in used]
            tree = BVHTree.FromPolygons(pts, [tuple(remap[v] for v in f) for f in fs])
            islands.append((tag, tree, ob in launcher))
            if _island_signed_volume(verts, fs) <= 1e-12:
                bad.append(tag)
            if ob.name.endswith('flank_pleats'):
                centers.append(sum(pts, Vector()) / len(pts) / scale)
            lo, hi = min(p.x for p in pts), max(p.x for p in pts)
            if any(hi > a and lo < b for a, b in bands):
                crossed.append(tag)
            if sacs and tree.overlap(sacs):
                hits.append((tag, 'moving sac'))
            for name, bvh in fittings:
                if tree.overlap(bvh):
                    hits.append((tag, name))
    # A lip may sit on a pleat. Require a continuous contact chain back
    # to the skin, so two floating pieces cannot vouch for each other.
    attached = [tree for _, tree, _ in islands if tree.overlap(hull)]
    loose = [(tag, tree) for tag, tree, _ in islands if tree not in attached]
    while loose:
        remain = []
        for tag, tree in loose:
            if any(tree.overlap(root) for root in attached):
                attached.append(tree)
            else:
                remain.append((tag, tree))
        if len(remain) == len(loose):
            break
        loose = remain
    trim_trees = [tree for _, tree, is_launch in islands if not is_launch]
    for tag, tree, is_launch in islands:
        if is_launch and any(tree.overlap(t) for t in trim_trees):
            hits.append((tag, 'trim'))
    check(not bad, f'{code}: positive signed volume on {len(islands)} islands, bad={bad[:10]}')
    check(not loose, f'{code}: embedded roots, loose={[tag for tag, _ in loose]}')
    check(not hits, f'{code}: zero new BVH overlaps, hits={hits[:24]}')
    check(not crossed, f'{code}: clear of every tear, hits={crossed}')
    port = sorted([p for p in centers if p.y > 0], key=lambda p: -p.x)
    star = sorted([p for p in centers if p.y < 0], key=lambda p: -p.x)
    check(len(port) == len(star) == PAIRS[code], f'{code}: {len(port)} paired pleats')
    check(all(abs(p.x - q.x) < .04 for p, q in zip(port, star)), f'{code}: matched flank stations')
    if pilot:
        assert all(abs(math.atan2(p.z, p.y) - math.atan2(q.z, -q.y)) < .05 for p, q in zip(port, star))
    assert max((o.matrix_world @ v.co).x for o in trim for v in o.data.vertices) <= max(
        (body.matrix_world @ v.co).x for v in body.data.vertices) + 1e-6

    # Resolve via slot, as export7 does. Recipe muzzles have no weapon key.
    blocked, depths = [], []
    for m in hp['muzzles']:
        weapon, arc = weapons[m['slot']]
        if weapon not in ('bioplasma', 'torp') and (weapon, arc) != ('tendril', 'F'):
            continue
        aim = Vector(m['aim']).normalized()
        u = aim.orthogonal().normalized()
        w = aim.cross(u)
        for j in range(17):
            a = j * math.tau / 16
            start = Vector(m['tip']) + (u * math.cos(a) + w * math.sin(a)) * (m['radius'] * (.95 if j else 0))
            if any(t.ray_cast(start, aim, 1.)[0] is not None for t in trim_trees):
                blocked.append(m['name'])
            if weapon == 'torp':
                trees = [hull] + [t for _, t in fittings] + [t for _, t, _ in islands]
                assert not any(t.ray_cast(start, aim, 1.)[0] is not None for t in trees), 'blocked exit'
                dist = min(d for t in trees if (d := t.ray_cast(start, -aim, scale)[3]) is not None)
                depths.append(dist / scale)
    check(not blocked, f'{code}: clear forward lanes, hits={blocked}')
    if spitter:
        check(len(depths) == 17 and min(depths) > .35 and max(depths) < .55,
              f'hp_w2_torp_F_0 open pocket, 17 rays, depth={min(depths):.4f}..{max(depths):.4f}')
    for r in state['points']:
        if r['kind'] == 'rcs':
            assert all(t.find_nearest(Vector(r['pos']))[3] > 1.4 * r.get('bore_radius', .01)
                       for t in trim_trees), r['name']
    for mat in {slot.material for ob in sc.objects for slot in ob.material_slots if slot.material}:
        assert mat.metallic == 0, mat.name
        if mat.use_nodes:
            for shader in mat.node_tree.nodes:
                if shader.type == 'BSDF_PRINCIPLED':
                    metal = shader.inputs['Metallic']
                    assert not metal.is_linked and metal.default_value == 0, mat.name
    guns = [(name, Vector(aim), Vector(up)) for name, aim, up in state['guns']]
    au = PB.audit(hull_objs, parts, guns, t_lines=t_lines, t_paths=state['t_paths'], l_lines=state['l_lines'])
    check(not au['problems'] and not au['crossing_break_lines'],
          f'{code}: Stage 4 problems={au["problems"]}, crossing={au["crossing_break_lines"]}')
    print(f'METRICS {code} pairs={len(port)} tris={tris} islands={len(islands)} bad={len(bad)} '
          f'overlaps={len(hits)} crossings={len(crossed)} floating={len(loose)} materials={len(bpy.data.materials)} '
          f'muzzles={len(hp["muzzles"])} engines={len(hp["engines"])} points={len(state["points"])} '
          f'bays={len(hp["bays"])} model_length={1/scale:.5f}', flush=True)


PAIRS = dict(chorus_C11=7, chorus_C12=7, chorus_C13=6, chorus_C14=9, chorus_C10=12)


def check_material_scope():
    import kit
    import paint_stack
    import interior_trim
    from chorus import identity
    bpy.ops.wm.read_factory_settings(use_empty=True)
    ship = kit.Kit('scope_test', 1.)
    panel = ship.box('skin', 0, 1, 0, 1, 0, 1, 'flesh')
    for zone, rgb in (('carapace', (.056, .044, .026)), ('gland', (.05, .03, .02))):
        kit.MATS.setdefault(zone, (rgb, 0.0))
    shell = ship.box('shell', 0, 1, 0, 1, 1, 2, 'carapace')
    sealed = ship.box('sealed', 0, 1, 2, 3, 0, 1, 'bone')
    gland = ship.box('gland', .2, .8, .2, .8, .2, .8, 'gland', inside=True)
    other = bpy.data.meshes.new('other_build')
    for mat in (panel.active_material, shell.active_material, gland.active_material, bpy.data.materials.new('unrelated')):
        mat.use_nodes = True
        mat.node_tree.nodes['Principled BSDF'].inputs['Metallic'].default_value = .75
        other.materials.append(mat)
    other_ob = bpy.data.objects.new('other_build', other)
    bpy.context.scene.collection.objects.link(other_ob)
    # Issue 3779: an orphan mesh (the armour pass leaves the stock shell's) still counts as a material user; it must not
    # make a copy, because a copy's name ('bone.001') is no paint zone.
    orphan = bpy.data.meshes.new('orphan_shell')
    orphan.materials.append(sealed.active_material)
    identity._finish_materials(ship)
    check(all(o.active_material.node_tree.nodes['Principled BSDF'].inputs['Metallic'].default_value == 0
              for o in (panel, shell, gland))
          and all(m.node_tree.nodes['Principled BSDF'].inputs['Metallic'].default_value == .75 for m in other.materials),
          'Chorus zero metal leaves shared and unrelated materials untouched')
    check(sealed.active_material.name == 'bone',
          f'Chorus finish keeps the zone name with an orphan user (got {sealed.active_material.name!r}, issue 3779)')
    # A live sharer still forces a copy ('carapace.001', 'gland.001'): the copy must bake and room-match as its zone.
    hull_zone = paint_stack.zone_of(shell.active_material, 'soot')
    check(shell.active_material is not other.materials[1] and hull_zone == 'carapace' and hull_zone in S.ZONES,
          f'Chorus copied shell resolves to its paint zone (name {shell.active_material.name!r}, zone {hull_zone!r})')
    room_zone = paint_stack.zone_of(gland.active_material, 'room')
    try:
        role = interior_trim.role_of(room_zone, interior_trim.FACTION_ZONES.get('chorus'))
    except KeyError:
        role = None
    check(gland.active_material is not other.materials[2] and room_zone == 'gland' and bool(role),
          f'Chorus copied interior resolves to its room role (name {gland.active_material.name!r}, zone {room_zone!r}, role {role!r})')

def main():
    if BASE:
        snapshot()
        return
    ref = ARGS[ARGS.index('--ref') + 1] if '--ref' in ARGS else 'origin/main'
    if '--baseline-hp' in ARGS:
        main_data = json.loads(Path(ARGS[ARGS.index('--baseline-hp') + 1]).read_text())
    else:
        main_data = baseline(ref)
    for code in FLEET:
        ship, recipe = build(code)
        check_stack_zero_metal_and_r542()
        wm, problems = weapon_match.run(ship, recipe['game_ship'])
        check(wm['result'] == 'PASS' and not problems, f'{code} weapon_match={wm["result"]} {problems}')
        check_hull(code, record(ship, recipe), main_data[code])
        if '--save-scenes' in ARGS:
            folder = Path(ARGS[ARGS.index('--save-scenes') + 1]).resolve()
            assert not folder.is_relative_to(ROOT)
            folder.mkdir(parents=True, exist_ok=True)
            bpy.ops.wm.save_as_mainfile(filepath=str(folder / (code + '.blend')), compress=True)
    check_material_scope()
    if fails:
        raise RuntimeError(f'Chorus V3: {fails} failures')
    print('PASS Chorus V3: 5/5 hulls, 0 failures', flush=True)


if __name__ == '__main__':
    main()
