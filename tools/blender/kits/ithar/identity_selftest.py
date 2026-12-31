"""Glasswrights V3 fleet proof. Run in CPU Blender:
blender -b --threads 4 --python-exit-code 1 -P tools/blender/kits/ithar/identity_selftest.py
Pass -- --opened to check an already fitted scene without rebuilding it.
"""
import json
import os
import subprocess
import sys
import tempfile
import zipfile
from importlib import import_module
from pathlib import Path

os.environ['PC_GPU_MODE'] = 'none'
sys.dont_write_bytecode = True

import bmesh
import bpy
import numpy as np
from mathutils import Matrix, Vector
from mathutils.bvhtree import BVHTree

ROOT = Path(__file__).resolve().parents[4]
BLENDER = ROOT / 'tools/blender'
SHEETS = BLENDER / 'build_sheets'
RECIPE = ROOT / 'tools/recipe'
sys.path[:0] = [str(SHEETS), str(BLENDER / 'kits'), str(RECIPE)]

import clash
import contract
import variants
import weapon_match
from ithar import stack, weapons

# GA1's open launch galleries are not mosaic windows. Count connected
# panes after routing the long ribbons through the dorsal sockets.
WINDOWS = dict(ithar_GS1=42, ithar_GL1=43, ithar_GA1=28, ithar_CD5=38, ithar_GP1=43)
# Only the five original builds have unchanged authored weapon transforms.
FLEET = tuple(WINDOWS)
WINDOWS['ithar_GW4'] = 44
WINDOWS['ithar_GV2'] = 33  # the buried sleeve covers the five small fragments at the nose
# Keep the pre-3957 main comparison, including all weapon transforms and seams.
BASE = '253e4d7b499d5c7538e0754e23871ed719497061'


def optical_seats(reference):
    """Exact export7 measurements at the reworked surfaces (Blender 4.5.14)."""
    # The carrier's starboard breach sits above the rolled launch lip.
    carrier = reference['ithar_GA1']
    breach = next(p for p in carrier['points'] if p['name'] == 'hp_breach_3')
    breach['pos'] = [-0.12976710329876054, -0.09983537962155244, 0.07759512984010651]
    # Only the surface point, normal and clearance can change. Breach
    # markers take their up vector from the normal. Keep other axes pinned.
    seats = {
        ('ithar_GA1', 'hp_breach_0'): (
            [0.27133122086524963, 0.08165359497070312, 0.032073721289634705],
            [0.3141919672489166, 0.7548183798789978, 0.5757888555526733], 0.126),
        ('ithar_GA1', 'hp_breach_1'): (
            [0.2123461663722992, -0.11024489998817444, 0.038619980216026306],
            [0.3595602512359619, -0.8459838628768921, 0.3937355875968933], 0.0653),
        ('ithar_GA1', 'hp_breach_2'): (
            [0.09437607228755951, 0.08416032791137695, 0.07323669642210007],
            [-0.43113943934440613, 0.7964959144592285, 0.4239259958267212], 0.0424),
        ('ithar_GA1', 'hp_breach_3'): (
            [-0.09643377363681793, -0.0658266544342041, 0.09759513288736343],
            [0.01274094544351101, -0.885396420955658, 0.4646621346473694], 0.057),
        ('ithar_GA1', 'hp_breach_4'): (
            [-0.3572436273097992, 0.13098645210266113, 0.034353382885456085],
            [0.3159005641937256, 0.5576204657554626, 0.7676368355751038], 0.0728),
        ('ithar_GA1', 'hp_rcs_0'): (
            [-0.2949252426624298, 0.10069933533668518, 0.0],
            [0.027156949043273926, 0.760744035243988, -0.6484836935997009], 0.0648),
        ('ithar_GA1', 'hp_board_0'): (
            [-0.24773719906806946, 0.1112951934337616, 0.0],
            [-0.3741413354873657, 0.9212742447853088, -0.10617060959339142], 0.0165),
        ('ithar_GA1', 'hp_board_1'): (
            [0.2831282317638397, -0.09731560945510864, 6.938893903907228e-18],
            [0.21827952563762665, -0.7683276534080505, 0.601686418056488], 0.1278),
        ('ithar_GS1', 'hp_board_1'): (
            [0.19163894653320312, -0.06714457273483276, 6.938893903907228e-18],
            [0.2040225714445114, -0.8970598578453064, 0.39199310541152954], 0.1987),
    }
    for (code, name), (point, normal, clearance) in seats.items():
        row = reference[code]['projected'][name]
        row.update(p=point, normal=normal, clear=clearance)
        if name.startswith('hp_breach_'):
            row['up'] = normal
    # The old sheet checked a second blister inside the finished crown.
    # With the real O1 on the sheet all three tests must now be clean.
    for kind in ('CLASH', 'ARC', 'SWEEP'):
        reference['ithar_GP1'][kind] = []
    # The aft wire frames used to bound these three clearances. Preserve
    # each projected point and normal and pin the extra room to the glass.
    prism = reference['ithar_GP1']['projected']
    prism['hp_rcs_0']['clear'] = .1845
    prism['hp_rcs_1']['clear'] = .1817
    prism['hp_board_0']['clear'] = .1156
    # The swept hood bounds the forward clearances. Pin the new
    # distances while retaining the original anchors, normals and axes.
    prism['hp_breach_1']['clear'] = .2265
    prism['hp_rcs_2']['clear'] = .2038
    prism['hp_rcs_3']['clear'] = .2139
    prism['hp_board_1']['clear'] = .2012
    # The lower collars increase measured clearance. All six locked
    # side frames and the bow breach keep their positions and normals.
    ark = reference['ithar_CD5']['projected']
    for i, gap in enumerate((.1205, .1375, .1071, .1282, .1497, .0572), 1):
        ark[f'hp_breach_{i}']['clear'] = gap
    ark['hp_rcs_2']['clear'] = .0909
    ark['hp_rcs_3']['clear'] = ark['hp_board_1']['clear'] = .0843


def projected(sc, spec):
    """Run the production Stage 7 blocks in memory, stopping before mesh export."""
    import gamedata
    from shared import hardpoints, turrets
    path = RECIPE / 'export7.py'
    source = path.read_text(encoding='utf-8')

    def fail(message):
        raise AssertionError(message)

    game = spec['game_ship']
    cls = gamedata.ship_attr(game, 'cls', default='Cruiser')
    env = dict(sc=sc, bpy=bpy, bmesh=bmesh, Vector=Vector, BVHTree=BVHTree, np=np, json=json,
               os=os, WING=(cls == 'Squadron'), UNBAKED=True, die=fail, HP_CONTRACT=hardpoints, FAC='ithar', CLS=cls,
               GAME=game, CODE=spec['game_code'], TURRETS=turrets, SHARED=str(BLENDER / 'kits/shared'),
               HP=json.loads(sc['r209_hp']), WEAPONS=gamedata.weapons(game),
               HANGAR=int(gamedata.ship_attr(game, 'hangar', default=0) or 0),
               EXPECTED_BREACH=hardpoints.expected_breach(cls, 'ithar'),
               ship=dict(parts=spec.get('parts', [])), SAC_SEATS=[], IRIS_SRC={})

    def run(start, stop):
        a = source.index(start)
        b = source.index(stop, a)
        exec(compile(source[a:b], str(path), 'exec'), env)

    for key in ('BREACH_CLEAR', 'ARC_DEG', 'MOUNT_SIZE'):
        run(key + ' = ', '\n')
    run('PIVOTS = TURRETS.pivots(sc)', '# issue 1543')
    # Include the Ark's locked breach frames and their real skin/clearance checks.
    run('GW_FLEX =', 'destruction =')
    run('def world_bvh(', 'if AUTHORED:')
    try:
        run('if AUTHORED:', 'hbm.free()')
        run('HPS = [];', 'TURRET_NODES =')
        rows = {}
        for h in env['HPS']:
            row = {key: list(h[key]) for key in ('p', 'fwd', 'up')}
            rows[h['name']] = row
        for kind in ('breach', 'rcs', 'board'):
            for i, point in enumerate(env[kind.upper()]):
                rows[f'hp_{kind}_{i}'].update(normal=list(point['n']), clear=point['clear'])
        assert len(rows) == len(env['HPS'])
        return rows
    finally:
        run('hbm.free()\nif pbm:', 'inside_mats =')


def build(code):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    mod = import_module('ships.' + code)
    spec = json.loads((RECIPE / 'ships' / (code + '.json')).read_text(encoding='utf-8'))
    print('Building', code, spec['game_code'], flush=True)
    ship = variants.build(mod, spec['game_ship'])
    bpy.context.view_layer.update()
    # Check ornaments against the sheet hardware before fitting the irises.
    mounts = _bvh_of_objs([o for o in ship.coll.objects if o.get('role') != 'hull'])
    for ob in ship.coll.objects:
        if ob.get('gw_trim'):
            assert not _bvh_of_objs([ob]).overlap(mounts), (code, ob.name, 'sheet fixture clash')
    with tempfile.TemporaryDirectory() as out:
        fit = clash.run(ship, out, code, mod.LENGTH, verbose=False)
    result, problems = weapon_match.run(ship, spec['game_ship'])
    assert result['result'] == 'PASS' and not problems, (code, problems)
    rec = contract.to_recipe(ship, spec)
    sc = bpy.context.scene
    weapons.fit(ship, sc)
    bpy.context.view_layer.update()
    parity = dict(projected=projected(sc, spec), scale=rec['scale'], length=rec['model_length'],
                  points=json.loads(sc['r209_points']), hp=json.loads(sc['r209_hp']),
                  guns=json.loads(sc['r209_guns']),
                  empties={o.name: [list(row) for row in o.matrix_world]
                           for o in sc.objects if o.type == 'EMPTY'},
                  seams=json.loads(sc['r209_t_paths']), lines=list(sc['r209_t_lines']))
    for kind in ('ARC', 'SWEEP', 'CLASH'):
        parity[kind] = sorted([c['part'], c['other'], c['n'], sorted(c['bearings'] or [])]
                              for c in fit['clashes'] if c['check'] == kind)
    return parity, fit


def baseline():
    """Run the same measurements in a clean Blender process using only pinned main sources."""
    sha = BASE
    print('Isolated main', sha, flush=True)
    with tempfile.TemporaryDirectory() as tmp:
        repo = Path(tmp)
        archive = repo / 'source.zip'
        subprocess.run(['git', 'archive', '--format=zip', '-o', str(archive), sha,
                        'tools/blender', 'tools/recipe', 'godot/rules', 'godot/render',
                        'godot/fx'], cwd=ROOT, check=True)   # interior_trim reads godot/fx/faction_looks.json (PR 3682)
        with zipfile.ZipFile(archive) as z:
            z.extractall(repo)
        worker = repo / Path(__file__).resolve().relative_to(ROOT)
        worker.write_bytes(Path(__file__).read_bytes())
        env = os.environ.copy()
        env.pop('PYTHONPATH', None)
        if bpy.app.binary_path:
            cmd = [bpy.app.binary_path, '-b', '--threads', '4', '--python-exit-code', '1', '-P', str(worker)]
        else:   # the pip bpy module (cloud) has no Blender binary: run the worker in this Python
            cmd = [sys.executable, '-c', 'import bpy, runpy, sys; sys.argv = sys.argv[1:]; '
                   'runpy.run_path(sys.argv[0], run_name="__main__")', str(worker)]
        subprocess.run(cmd + ['--', '--snapshot'], cwd=repo, env=env, check=True)
        return json.loads((repo / 'snapshot.json').read_text(encoding='utf-8'))


def snapshot():
    records = {}
    for code in FLEET:
        records[code], fit = build(code)
        print(code, fit['counts'], flush=True)
    (ROOT / 'snapshot.json').write_text(json.dumps(records), encoding='utf-8')


ALLOWED_TRIM_ZONES = {'gw_pearl', 'gw_silver', 'gw_prism_lens', 'gw_light'}
BANNED_MATERIALS = {'gw_platinum', 'gw_prism_dark', 'gw_optic_glint'}
BANNED_NAME_TOKENS = ('vent', 'louver', 'refract', 'bezel', 'collar', 'fork', 'crest', 'clamp')


def check_stack_laws(stack, identity):
    """Verify v3 trim uses strictly canonical Glasswrights stack materials with zero off-theme additions."""
    covered = set(stack.ZONES) | set(stack.GLOW)
    assert set(identity.TRIM_ZONES) <= ALLOWED_TRIM_ZONES, (
        f'unexpected trim zones: {set(identity.TRIM_ZONES) - ALLOWED_TRIM_ZONES}'
    )
    assert set(identity.TRIM_ZONES) <= covered, (
        f'trim zones missing from stack: {set(identity.TRIM_ZONES) - covered}'
    )
    for bad in BANNED_MATERIALS:
        assert bad not in stack.ZONES and bad not in stack.GLOW, f'off-palette v1 material still in stack.py: {bad}'

    pearl = stack.LOOK['pearl']
    silver = stack.LOOK['silver']
    assert pearl['transmission'] == 0.0 and pearl['wear'] == 0.0
    assert silver['transmission'] == 0.0 and silver['metallic'] == 1.0
    for gz in identity.GLOW_TRIM_ZONES:
        assert gz in stack.GLOW, f'missing glow zone {gz} in stack.GLOW'
    print('PASS stack material laws (100% canonical Glasswrights palette, zero off-palette grey, zero transmission/wear)')


def _mesh_islands(verts, faces):
    par = list(range(len(verts)))

    def find(a):
        while par[a] != a:
            par[a] = par[par[a]]
            a = par[a]
        return a

    for f in faces:
        r0 = find(f[0])
        for v in f[1:]:
            rv = find(v)
            if rv != r0:
                par[rv] = r0
    groups = {}
    for f in faces:
        groups.setdefault(find(f[0]), []).append(f)
    return list(groups.values())


def _bvh_of_objs(objs, scale_mul=1.0):
    verts, faces = [], []
    for o in objs:
        if o is None or o.type != 'MESH' or not len(o.data.polygons):
            continue
        off = len(verts)
        mw = o.matrix_world
        verts.extend((mw @ v.co) * scale_mul for v in o.data.vertices)
        faces.extend(tuple(off + i for i in p.vertices) for p in o.data.polygons)
    if not faces:
        return None
    return BVHTree.FromPolygons(verts, faces)


def _check_mosaic_coverage(sc, scale):
    """Check both angular seams and every glass corner, including tiny slivers."""
    windows = 0
    for side in ('port', 'stbd'):
        ob = sc.objects[f'ithar_GP1_{side}_pane_hull']
        me = ob.data
        idx = me.materials.find('gw_mosaic')
        assert idx >= 0
        attrs = {n.attribute_name for n in me.materials[idx].node_tree.nodes if n.type == 'ATTRIBUTE'}
        assert {'gw_lattice', 'gw_along_cell', 'gw_around_cell'} <= attrs
        around = me.attributes['gw_around_cell']
        along = me.attributes['gw_along_cell']
        mask = me.attributes['gw_lattice']
        assert (mask.domain, along.domain, around.domain) == ('POINT', 'POINT', 'CORNER')
        yc = import_module('ships.ithar_GP1').YP * (1 if side == 'port' else -1)
        phases = {}
        for face in me.polygons:
            if face.material_index != idx:
                continue
            values = []
            for i in face.loop_indices:
                j = me.loops[i].vertex_index
                p = (ob.matrix_world @ me.vertices[j].co) / scale
                assert mask.data[j].value == me.attributes['gw_blown'].data[j].value == 1.
                assert abs(along.data[j].value - p.x*36/sc['r209_length_world']) < 1e-4
                phase = around.data[i].value
                delta = phase - 14*np.arctan2(p.z, p.y-yc)/(2*np.pi)
                assert abs(delta-round(delta)) < 1e-4, (side, i, delta)
                offset = phase - phases.setdefault(j, phase)
                assert abs(offset-round(offset)) < 1e-4
                values.append(phase)
            assert max(values)-min(values) < .5, (side, i, values)
        # Preserve the original 0.04 square unit threshold and edge connectivity.
        bm = bmesh.new()
        bm.from_mesh(me)
        bm.transform(ob.matrix_world)
        panes = {f for f in bm.faces if f.material_index == idx}
        while panes:
            group = [panes.pop()]
            for f in group:
                for edge in f.edges:
                    for other in edge.link_faces:
                        if other in panes:
                            panes.remove(other)
                            group.append(other)
            windows += sum(f.calc_area() for f in group) >= .04 * scale**2
        bm.free()
    assert windows == WINDOWS['ithar_GP1'], windows
    return windows


def _check_bomber_joins(sc):
    drive = _bvh_of_objs([sc.objects['E1_outer_roll'], sc.objects['E1_grown_stern']])
    bow = max(v.co.x for v in sc.objects['ithar_GW4_mosaic_core'].data.vertices)
    for i in range(12):
        ob = sc.objects[f'ithar_GW4_ribbon_{i}']
        assert _bvh_of_objs([ob]).overlap(drive), (ob.name, 'open drive end')
        assert abs(max(v.co.x for v in ob.data.vertices) - bow) < 1.e-5, (ob.name, 'short nose')
        assert ob.data.materials[ob.data.polygons[0].material_index].name == 'gw_silver'
    print('PASS all 12 bomber ribbons reach the nose and meet the drive', flush=True)


def _check_prism_turn(sc, objs):
    """Only the circular waist is shared with the stationary bridge."""
    pivot = sc.objects['O1_turret']
    crest = sc.objects['O1_split_crest']
    land = sc.objects['O1_waist']
    assert {o for o in objs if o.parent == pivot} == {land, crest}
    assert pivot['gw_flex_mount'] == 'R1B'
    blades = [o for o in objs if o.get('gw_iris')]
    assert {o['gw_iris'] for o in blades} == {'L1', 'L2'}
    for ob in blades:
        assert {m.name for m in ob.data.materials} == {'gw_pearl', 'gw_silver'}, ob.name
        assert ob.data.attributes.get('gw_iris_open') is not None
    bridge = sc.objects['ithar_GP1_bridge_fwd']
    support = _bvh_of_objs([bridge])
    surround = _bvh_of_objs([o for o in objs if o not in (land, crest, bridge)])
    origin = pivot.matrix_world.translation
    for ob, weight in ((land, 0.), (crest, 1.)):
        assert {v.value for v in ob.data.attributes['gw_flex'].data} == {weight}, ob.name
    base = _bvh_of_objs([land])
    points = [crest.matrix_world @ v.co for v in crest.data.vertices]
    moving = [tuple(f.vertices) for f in crest.data.polygons]
    # The bottom ring matches the cut on the bridge. Allow for chord error
    # between the two samplings of the same circle.
    scale = sc['r209_scale']
    _, _, height, radius = land['gw_waist']
    foot = [land.matrix_world @ v.co for v in land.data.vertices]
    rim = [p for p in foot if abs(p.z - height*scale) < 1.e-6]
    assert len(rim) >= 24
    assert max(abs((p - origin).xy.length - radius*scale) for p in rim) < 1.e-6
    assert max(support.find_nearest(p)[3] for p in rim) < .002 * scale
    assert not base.overlap(surround)
    for yaw in range(0, 360, 15):
        rot = Matrix.Rotation(np.radians(yaw), 3, 'Z')
        verts = [origin + rot @ (v - origin) for v in points]
        tree = BVHTree.FromPolygons(verts, moving)
        assert tree.overlap(base), ('O1 separated bearing', yaw)
        assert not tree.overlap(support), ('O1 bridge clash', yaw)
        assert not tree.overlap(surround), ('O1', yaw)
    print('PASS O1 24 headings clear, rotating lip seated on the fixed bridge waist', flush=True)


def _ribbon_coverage(sc, objs, scale):
    """Independent of the builder's angular scan: flood exposed, edge-connected glass faces."""
    core = sc.objects[sc['r209_sheet'] + '_mosaic_core']
    me = core.data
    blown = me.attributes['gw_blown']
    assert blown.domain == 'POINT' and all(v.value == 1.0 for v in blown.data), 'dark leading on blown glass'
    assert me.attributes.get('gw_tint') and me.attributes.get('gw_glow')
    idx = next(i for i, m in enumerate(me.materials) if m.name == 'gw_mosaic')
    mask = _bvh_of_objs([o for o in objs if o != core and not o.get('gw_trim')])
    keep_out = getattr(import_module('ships.' + sc['r209_sheet']), 'LEAD_KEEP_OUT', None)
    lattice = me.attributes['gw_lattice']
    along, around = me.attributes['gw_along_cell'], me.attributes['gw_around_cell']
    assert (lattice.domain, along.domain, around.domain) == ('POINT', 'POINT', 'CORNER')
    # A disabled vertex anywhere outside the launch wells is a hole, even
    # when that part of the grid is hidden by a mount in this camera.
    for v in me.vertices:
        p = (core.matrix_world @ v.co) / scale
        assert lattice.data[v.index].value == float(not keep_out or not keep_out(p)), (v.index, p)
    assert all(o == core or not o.data.attributes.get('gw_lattice') for o in objs)
    phases = {}
    for loop in me.loops:
        phase = around.data[loop.index].value
        offset = phase - phases.setdefault(loop.vertex_index, phase)
        assert abs(offset - round(offset)) < 1e-4, 'fractional step at the wrap'
    assert np.ptp(list(phases.values())) > 4
    assert np.ptp([v.value for v in along.data]) > 10
    attrs = {n.attribute_name for n in me.materials[idx].node_tree.nodes if n.type == 'ATTRIBUTE'}
    assert {'gw_lattice', 'gw_along_cell', 'gw_around_cell'} <= attrs
    unit = scale * sc['r209_length_world'] / 14.5
    bm = bmesh.new()
    bm.from_mesh(me)
    bm.transform(core.matrix_world)
    exposed = set()
    for f in bm.faces:
        if f.material_index != idx:
            continue
        p = f.calc_center_median()
        if keep_out and keep_out(p / scale):
            continue
        radial = Vector((0., p.y, p.z)).normalized()
        if f.normal.dot(radial) > 0 and mask.ray_cast(p, radial)[0] is None:
            exposed.add(f)
    windows, missing = 0, []
    while exposed:
        group = [exposed.pop()]
        for f in group:
            for e in f.edges:
                for n in e.link_faces:
                    if n in exposed:
                        exposed.remove(n)
                        group.append(n)
        # Same minimum pane area as the Prism, scaled with the lead width.
        if sum(f.calc_area() for f in group) < .04 * unit ** 2:
            continue
        windows += 1
        if not any(lattice.data[v.index].value for f in group for v in f.verts):
            missing.append(tuple(group[0].calc_center_median()))
    bm.free()
    print(f'{windows - len(missing)}/{windows} visible mosaic windows, missing={missing[:8]}', flush=True)
    expected = WINDOWS[sc['r209_sheet']]
    assert windows == expected and not missing, (sc['r209_sheet'], windows, missing)
    return windows


def _volume(verts, faces):
    # Local coordinates keep small faceted stones accurate at either end of a long hull.
    origin = verts[faces[0][0]]
    return sum((verts[f[0]] - origin).dot((verts[f[i]] - origin).cross(verts[f[i + 1]] - origin))
               for f in faces for i in range(1, len(f) - 1)) / 6.


def _check_hull(objs):
    count = 0
    for ob in objs:
        if ob.get('role') != 'hull' or ob.get('gw_trim'):
            continue
        verts = [ob.matrix_world @ v.co for v in ob.data.vertices]
        faces = [tuple(p.vertices) for p in ob.data.polygons]
        for group in _mesh_islands(verts, faces):
            vol = _volume(verts, group)
            assert vol > 0, f'{ob.name}: non-positive hull island {vol}'
            count += 1
    return count


def _check_seams(name, verts, lines, paths):
    for line, path in zip(lines, paths):
        lo, hi = min(v.x for v in verts), max(v.x for v in verts)
        assert not (lo < line - 1e-7 and hi > line + 1e-7), (name, line, lo, hi)
        if not path:
            continue
        xs, ys = zip(*sorted(path, key=lambda xy: xy[1]))
        if hi < min(xs) or lo > max(xs):
            continue
        delta = np.array([v.x for v in verts]) - np.interp([v.y for v in verts], ys, xs)
        assert not (delta.min() < -1e-7 and delta.max() > 1e-7), (name, line, delta.min(), delta.max())


I16_HYBRID_UNITS = 16.953449249267578
I16_HYBRID_EXTERIOR = frozenset((
    'ithar_GA1_weave', 'ithar_GA1_weave_light', 'ithar_GA1_leads',
    'ithar_GA1_bow', 'ithar_GA1_bow_light', 'ithar_GA1_stern', 'ithar_GA1_stern_light',
    'ithar_GA1_steer', 'ithar_GA1_steer_light', 'ithar_GA1_gallery', 'ithar_GA1_gallery_light',
    'ithar_GA1_starlings', 'ithar_GA1_starlings_light', 'ithar_GA1_turret_o1',
    'ithar_GA1_turret_o1_light', 'ithar_GA1_needle', 'ithar_GA1_needle_light', 'L1_iris_blades',
))
I16_HYBRID_PINNED_FRAMES = (
    'hp_bay_0', 'hp_bay_1', 'hp_core', 'hp_eng_0', 'hp_w0_pulsar_F_0', 'hp_w1_turret_T_0',
)


def _check_carrier_hybrid(sc, objs, scale):
    """Strong geometry, glow, shell, iris, and 24-heading O1 clearance checks for I16-HYBRID."""
    assert abs(scale * I16_HYBRID_UNITS - 1.0) < 1e-6, scale
    by_name = {o.name: o for o in objs}
    assert set(by_name) == I16_HYBRID_EXTERIOR, (set(by_name) ^ I16_HYBRID_EXTERIOR)
    for o in objs:
        mats = [m.name for m in o.data.materials]
        if o.name.endswith('_light'):
            assert mats == ['gw_light'], (o.name, mats)
        else:
            assert 'gw_light' not in mats, (o.name, mats)
    weave = by_name['ithar_GA1_weave']
    skin_mods = [m for m in weave.modifiers if m.type == 'SOLIDIFY']
    assert len(skin_mods) == 1 and skin_mods[0].use_rim and skin_mods[0].use_rim_only, weave.name
    for name in ('ithar_GA1_weave', 'ithar_GA1_bow'):
        me = by_name[name].data
        for attr in ('gw_along', 'gw_across', 'gw_blown', 'gw_smooth', 'gw_tint', 'gw_glow',
                     'gw_lattice', 'gw_along_cell', 'gw_around_cell'):
            assert me.attributes.get(attr) is not None, (name, attr)
        assert all(v.value == 1.0 for v in me.attributes['gw_blown'].data), name
        assert all(v.value == 1.0 for v in me.attributes['gw_lattice'].data), name
    # Closed exterior volumes: leads, bow, bow_light per island; weave + weave_light combined shell.
    hull_islands = _check_hull([by_name[n] for n in ('ithar_GA1_leads', 'ithar_GA1_bow', 'ithar_GA1_bow_light')])
    w_verts, w_faces = [], []
    for name in ('ithar_GA1_weave', 'ithar_GA1_weave_light'):
        ob = by_name[name]
        off = len(w_verts)
        w_verts.extend(ob.matrix_world @ v.co for v in ob.data.vertices)
        w_faces.extend(tuple(off + i for i in p.vertices) for p in ob.data.polygons)
    assert _volume(w_verts, w_faces) > 0, 'ithar_GA1_weave combined shell has non-positive volume'
    # L1 iris assembly.
    blades = by_name['L1_iris_blades']
    assert blades.get('gw_iris') == 'L1' and blades.get('contact_hosts') == 'ithar_GA1_needle'
    assert blades.data.attributes.get('gw_iris_open') is not None
    exit_pt = Vector(blades['gw_iris_exit'])
    b_verts = [blades.matrix_world @ v.co for v in blades.data.vertices]
    b_faces = [tuple(p.vertices) for p in blades.data.polygons]
    assert len(_mesh_islands(b_verts, b_faces)) == 7, 'L1_iris_blades must have 7 solid leaves'
    assert min((v - exit_pt).length for v in b_verts) < 0.010, 'L1_iris_exit detached from blades'
    # O1 turret 24-heading yaw clearance against all surrounding exterior geometry.
    pivot = sc.objects['O1_turret']
    o1_objs = [by_name['ithar_GA1_turret_o1'], by_name['ithar_GA1_turret_o1_light']]
    assert {o for o in objs if o.parent == pivot} == set(o1_objs)
    surround = _bvh_of_objs([o for o in objs if o not in o1_objs])
    origin = pivot.matrix_world.translation
    t_verts, t_faces = [], []
    for ob in o1_objs:
        off = len(t_verts)
        t_verts.extend(ob.matrix_world @ v.co for v in ob.data.vertices)
        t_faces.extend(tuple(off + i for i in p.vertices) for p in ob.data.polygons)
    for yaw in range(0, 360, 15):
        rot = Matrix.Rotation(np.radians(yaw), 3, 'Z')
        rotated = [origin + rot @ (v - origin) for v in t_verts]
        assert not BVHTree.FromPolygons(rotated, t_faces).overlap(surround), ('O1', yaw)
    print(f'PASS ithar_GA1: hybrid_exterior={len(objs)} hull_islands={hull_islands + 1} '
          'iris_leaves=7 O1_24_headings=clear trim_tris=0', flush=True)


I14_HYBRID_UNITS = 6.261775732040405
I14_HYBRID_EXTERIOR = frozenset((
    'ithar_GS1_mosaic_core', 'ithar_GS1_tracery', 'ithar_GS1_ribbon_pairs', 'ithar_GS1_frame_feet',
    *(f'ithar_GS1_Crest{i}' for i in range(6)),
    *(f'ithar_GS1_Crest{i}_light' for i in range(6)),
    *(f'ithar_GS1_hp_rcs_{i}' for i in range(4)),
    *(f'ithar_GS1_hp_rcs_{i}_Lens{k}_light' for i in range(4) for k in ('m1', '0', '1')),
    'ithar_GS1_drive', 'ithar_GS1_drive_light',
    'ithar_GS1_S1', 'ithar_GS1_S1_Crystal', 'ithar_GS1_S1_Crystal_light',
    *(f'ithar_GS1_S1_Shaft{i}' for i in range(3)),
    *(f'ithar_GS1_S1_Shaft{i}_light' for i in range(3)),
    'ithar_GS1_heart', 'ithar_GS1_heart_light',
))
I14_HYBRID_PINNED_FRAMES = (
    'hp_core', 'hp_eng_0', 'hp_w0_shard_F_0', 'hp_w0_shard_F_1', 'hp_w0_shard_F_2',
)


def _check_sliver_hybrid(sc, objs, scale):
    """Strong geometry, glow, shell, attribute, and machine checks for I14-HYBRID."""
    assert abs(scale * I14_HYBRID_UNITS - 1.0) < 1e-6, scale
    by_name = {o.name: o for o in objs}
    assert set(by_name) == I14_HYBRID_EXTERIOR, (set(by_name) ^ I14_HYBRID_EXTERIOR)
    light_objs = [o for o in objs if o.name.endswith('_light')]
    assert len(light_objs) == 24, len(light_objs)
    for o in objs:
        mats = [m.name for m in o.data.materials]
        if o.name.endswith('_light'):
            assert mats == ['gw_light'] and o.get('emissive_zone') == 'gw_light', (o.name, mats)
        else:
            assert 'gw_light' not in mats, (o.name, mats)
    feet = by_name['ithar_GS1_frame_feet']
    skin_mods = [m for m in feet.modifiers if m.type == 'SOLIDIFY']
    assert len(skin_mods) == 1 and skin_mods[0].use_rim and skin_mods[0].use_rim_only, feet.name
    core = by_name['ithar_GS1_mosaic_core']
    assert core.get('closed_packet_skin') is True and not any(m.type == 'SOLIDIFY' for m in core.modifiers), core.name
    me = core.data
    for attr in ('gw_along', 'gw_across', 'gw_blown', 'gw_smooth', 'gw_tint', 'gw_glow',
                 'gw_lattice', 'gw_along_cell', 'gw_around_cell'):
        assert me.attributes.get(attr) is not None, (core.name, attr)
    assert all(v.value == 1.0 for v in me.attributes['gw_blown'].data), core.name
    assert all(v.value == 1.0 for v in me.attributes['gw_lattice'].data), core.name
    around = me.attributes['gw_around_cell']
    along = me.attributes['gw_along_cell']
    assert (me.attributes['gw_lattice'].domain, along.domain, around.domain) == ('POINT', 'POINT', 'CORNER')
    phases = {}
    for loop in me.loops:
        phase = around.data[loop.index].value
        offset = phase - phases.setdefault(loop.vertex_index, phase)
        assert abs(offset - round(offset)) < 1e-4, 'fractional step at the wrap'
    assert np.ptp(list(phases.values())) > 4 and np.ptp([v.value for v in along.data]) > 10
    # Closed islands on tracery/frame_feet plus combined welded hull and exterior shells.
    hull_islands = _check_hull([by_name['ithar_GS1_tracery'], by_name['ithar_GS1_frame_feet']])
    for label, group in (
        ('hull', ('ithar_GS1_mosaic_core', 'ithar_GS1_tracery', 'ithar_GS1_ribbon_pairs', 'ithar_GS1_frame_feet')),
        ('exterior', sorted(by_name)),
    ):
        verts, faces = [], []
        for name in group:
            ob = by_name[name]
            off = len(verts)
            verts.extend(ob.matrix_world @ v.co for v in ob.data.vertices)
            faces.extend(tuple(off + i for i in p.vertices) for p in ob.data.polygons)
        assert _volume(verts, faces) > 0, f'ithar_GS1 combined {label} shell has non-positive volume'
    for name in ('ithar_GS1_drive', 'ithar_GS1_drive_light'):
        ob = by_name[name]
        assert ob.get('grp') == 'E1' and ob.get('machine') == 1 and ob.get('part_kind') == 'engine', name
    s1_names = [n for n in sorted(by_name) if n.startswith('ithar_GS1_S1')]
    assert len(s1_names) == 9, s1_names
    for name in s1_names:
        ob = by_name[name]
        assert (ob.get('grp') == 'S1' and ob.get('machine') == 1
                and ob.get('part_kind') == 'gun' and ob.get('gun_fixed') == 1), name
    print(f'PASS ithar_GS1: hybrid_exterior={len(objs)} light_objs={len(light_objs)} '
          f'hull_islands={hull_islands} trim_tris=0', flush=True)


def _check_carrier_joins(objs):
    """Test all twelve cuts inside the E1 roll and their bow and bay contacts."""
    roll = next(o for o in objs if o.name == 'E1_outer_roll')
    inv = roll.matrix_world.inverted()
    skin = BVHTree.FromPolygons([v.co for v in roll.data.vertices],
                                [tuple(f.vertices) for f in roll.data.polygons])
    bow = _bvh_of_objs([o for o in objs if o.name.startswith('L1_rolled_flute_barrel')])
    rims = _bvh_of_objs([o for o in objs if o.name in ('H1_lip', 'H2_lip')])
    # A rail can touch the oval at one end and still float at the other.
    guides = [o for o in objs if '_guide_' in o.name and o.name.endswith('_gw_pearl')]
    assert len(guides) == 8, [o.name for o in guides]
    for ob in guides:
        mesh = ob.data
        xs = [v.co.x for v in mesh.vertices]
        hits = [xs[j] for i, _ in _bvh_of_objs([ob]).overlap(rims) for j in mesh.polygons[i].vertices]
        margin = .05*(max(xs)-min(xs))
        assert hits and min(hits) < min(xs)+margin and max(hits) > max(xs)-margin, ob.name
    canes = [o for o in objs if o.name.startswith('ga1_ribbon_')]
    by_name = {ob.name: ob for ob in canes}
    for j in range(12):
        name = f'ga1_ribbon_{j}'
        me = by_name[name].data
        cane = _bvh_of_objs([by_name[name]])
        assert cane.overlap(bow), (name, 'open bow end')
        if j % 6 in (0, 5):
            assert cane.overlap(rims), (name, 'detached launch rim')
        for side, edge in (('s', 0), ('p', 11)):
            if f'{name}_silver_{side}' not in by_name:
                # Inlaid margins share the pearl's end vertices.
                zone = me.polygons[edge].material_index
                assert me.materials[zone].name == 'gw_silver', (name, side)
    for ob in canes:
        # Six vertices close each edge tube. The pearl has two rows of
        # thirteen across the shell at the same station.
        me = ob.data
        if '_silver_' in ob.name:
            start = range(6)
        else:
            start = [i for i, t in enumerate(me.attributes['gw_along'].data) if t.value == 0.]
        assert start, ob.name
        for i in start:
            v = inv @ (ob.matrix_world @ me.vertices[i].co)
            hit, normal, _, _ = skin.find_nearest(v)
            assert (v-hit).dot(normal) < 0., (ob.name, i, 'open stern end')


def _check_ark_stern(objs):
    core = next(o for o in objs if o.name.endswith('_mosaic_core'))
    # Only count contacts with the combed pearl return, never the glass
    # farther forward where the ribbon is already attached.
    faces = [tuple(f.vertices) for f in core.data.polygons
             if core.data.materials[f.material_index].name == 'gw_pearl']
    band = BVHTree.FromPolygons([core.matrix_world @ v.co for v in core.data.vertices], faces)
    for j in range(12):
        cane = next(o for o in objs if o.name == f'long_ribbon_{j}')
        assert _bvh_of_objs([cane]).overlap(band), (cane.name, 'detached from stern')


def _check_crests(objs, count):
    """clash.run sees stock sockets. Check the actual fitted, skinned crowns too."""
    crests = [o for o in objs if o.name.endswith('_split_crest')]
    assert len(crests) == count, [o.name for o in crests]
    surround = _bvh_of_objs([o for o in objs if o not in crests])
    pearl = _bvh_of_objs([o for o in objs if o.get('role') == 'hull'
                          and 'ribbon_' in o.name and '_silver_' not in o.name])
    for ob in crests:
        pivot = ob.parent
        assert pivot.get('gw_flex_mount') == 'ribbon_knot', ob.name
        weights = [w.value for w in ob.data.attributes['gw_flex'].data]
        assert set(weights) == {0., 1.}, ob.name
        moving, fixed = [], []
        for face in ob.data.polygons:
            group = {weights[i] for i in face.vertices}
            assert len(group) == 1, (ob.name, 'face bridges the rotating joint')
            (moving if group == {1.} else fixed).append(tuple(face.vertices))
        local = pivot.matrix_world.inverted() @ ob.matrix_world
        points = [local @ v.co for v in ob.data.vertices]
        # The stationary cane must physically enter pearl at each end.
        # Counting contact with the glass core would allow a floating pad.
        base = BVHTree.FromPolygons([ob.matrix_world @ v.co for v in ob.data.vertices], fixed)
        joins = [points[j].x for i, _ in base.overlap(pearl) for j in fixed[i]]
        half = max(abs(v.x) for v, w in zip(points, weights) if not w) / 3
        assert joins and min(joins) < -half and max(joins) > half, (
            ob.name, 'unseated cane', min(joins, default=0), max(joins, default=0))
        # A solid bounding cylinder encloses the moving head through every
        # intermediate angle. Its sides circumscribe the farthest vertex.
        head = [v for v, w in zip(points, weights) if w]
        radius = max(v.xy.length for v in head) / np.cos(np.pi/64)
        bounds = [min(v.z for v in head), max(v.z for v in head)]
        ring = [pivot.matrix_world @ Vector((radius*np.cos(a), radius*np.sin(a), z))
                for z in bounds for a in np.arange(64)*np.pi/32]
        shell = weapons.grid(2, 64, True) + [tuple(range(64)), tuple(range(64, 128))]
        envelope = BVHTree.FromPolygons(ring, shell)
        assert not envelope.overlap(surround), (ob.name, 'turn envelope touches hull or fixture')
        for yaw in range(0, 360, 15):
            rotate = pivot.matrix_world @ Matrix.Rotation(np.radians(yaw), 4, 'Z')
            tree = BVHTree.FromPolygons([rotate @ v for v in points], moving)
            assert not tree.overlap(surround), (ob.name, yaw)
            assert tree.overlap(base), (ob.name, 'bearing separated', yaw)
        print(ob.name, 'full turn envelope and 24 headings clear', flush=True)


def _check_lancet_hybrid(sc, objs):
    """Verify I11-HYBRID faceted diamond mosaic, standalone glow, and closed hull solids."""
    core = sc.objects['ithar_GL1_mosaic_core']
    assert bool(core.get('closed_packet_skin')), 'ithar_GL1_mosaic_core missing closed_packet_skin'
    crystal = sc.objects['ithar_GL1_weave_crystal']
    me = crystal.data
    blown = me.attributes['gw_blown']
    assert blown.domain == 'POINT' and all(v.value == 1.0 for v in blown.data), 'dark leading on GL1 crystal'
    assert me.attributes.get('gw_tint') and me.attributes.get('gw_glow')
    idx = next(i for i, m in enumerate(me.materials) if m.name == 'gw_mosaic')
    lattice, along, around = (me.attributes['gw_lattice'], me.attributes['gw_along_cell'],
                              me.attributes['gw_around_cell'])
    assert (lattice.domain, along.domain, around.domain) == ('POINT', 'POINT', 'CORNER')
    assert all(v.value == 1.0 for v in lattice.data), 'disabled GL1 mosaic lattice vertex'
    assert all(o == crystal or not o.data.attributes.get('gw_lattice') for o in objs)
    phases = {}
    for loop in me.loops:
        phase = around.data[loop.index].value
        offset = phase - phases.setdefault(loop.vertex_index, phase)
        assert abs(offset - round(offset)) < 1e-4, 'fractional step at the GL1 wrap'
    assert np.ptp(list(phases.values())) > 4 and np.ptp([v.value for v in along.data]) > 10
    attrs = {n.attribute_name for n in me.materials[idx].node_tree.nodes if n.type == 'ATTRIBUTE'}
    assert {'gw_lattice', 'gw_along_cell', 'gw_around_cell'} <= attrs
    bm = bmesh.new()
    bm.from_mesh(me)
    panes = {f for f in bm.faces if f.material_index == idx}
    assert len(panes) == 64512, len(panes)
    diamond_count = 0
    while panes:
        group = [panes.pop()]
        for f in group:
            for e in f.edges:
                for n in e.link_faces:
                    if n in panes:
                        panes.remove(n)
                        group.append(n)
        diamond_count += 1
    bm.free()
    assert diamond_count == 1152, diamond_count
    want_glow = {
        'ithar_GL1_RCS0_light': 1152, 'ithar_GL1_RCS1_light': 1152,
        'ithar_GL1_RCS2_light': 1152, 'ithar_GL1_RCS3_light': 1152,
        'ithar_GL1_S1_quill0_light': 1179, 'ithar_GL1_S1_quill1_light': 1179,
        'ithar_GL1_S1_quill2_light': 1179, 'ithar_GL1_weave_light': 1224,
        'ithar_GL1_E1_light': 1740, 'ithar_GL1_T1_light': 3340,
    }
    got_glow = {}
    for ob in objs:
        mats = {m.name for m in ob.data.materials if m}
        if ob.get('emissive_zone') == 'gw_light':
            assert mats == {'gw_light'}, (ob.name, mats)
            got_glow[ob.name] = len(ob.data.polygons)
        else:
            assert 'gw_light' not in mats, (ob.name, 'stray gw_light on non-glow object')
    assert got_glow == want_glow, (got_glow, want_glow)
    closed_solids = (
        'ithar_GL1_mosaic_core', 'ithar_GL1_coaming', 'ithar_GL1_vault',
        'ithar_GL1_bow_turn', 'ithar_GL1_stern_turn',
        'ithar_GL1_bow_strakes', 'ithar_GL1_stern_strakes',
    )
    islands = _check_hull([sc.objects[name] for name in closed_solids])
    assert islands == 37, islands
    print(f'PASS ithar_GL1: diamond_panes={diamond_count}/{diamond_count} '
          f'closed_hull_islands={islands} glow_tris={sum(got_glow.values())} trim_tris=0', flush=True)


def _check_lancet_parity(actual, expected, values, ref):
    """Strict GL1 hybrid parity: exact fixed hardpoints, zero clashes, pinned breach clearance."""
    assert actual.keys() == expected.keys(), ('ithar_GL1', actual.keys() ^ expected.keys())
    breach_clear = {'hp_breach_0': 0.0543, 'hp_breach_1': 0.1146}
    for name, row in actual.items():
        exp = expected[name]
        if name.startswith(('hp_breach_', 'hp_rcs_', 'hp_board_')):
            assert set(row) == set(exp), ('ithar_GL1', name, row.keys(), exp.keys())
            nrm = np.asarray(row['normal'], float)
            assert np.isfinite(nrm).all() and abs(np.linalg.norm(nrm) - 1.0) < 1e-4, (name, row['normal'])
            if name in breach_clear:
                assert row['clear'] >= 0.030 and abs(row['clear'] - breach_clear[name]) < 1.5e-3, (
                    name, row['clear'], breach_clear[name])
        else:
            assert set(row) == set(exp), ('ithar_GL1', name, row.keys(), exp.keys())
            for k in exp:
                assert np.allclose(row[k], exp[k], atol=1e-5), ('ithar_GL1', name, k, row[k], exp[k])
    for kind in ('CLASH', 'ARC', 'SWEEP'):
        assert values[kind] == [], ('ithar_GL1', kind, values[kind])
    assert abs(values['scale'] - ref['scale']) < 1e-5 and values['length'] == ref['length']
    assert np.allclose(values['lines'], ref['lines'], atol=1e-5)
    assert np.allclose(values['seams'], ref['seams'], atol=1e-5)
    assert values['guns'] == ref['guns']
    assert len(values['points']) == len(ref['points'])
    assert len(values['hp']['muzzles']) == len(ref['hp']['muzzles'])
    assert len(values['hp']['engines']) == len(ref['hp']['engines'])


def check_scene(identity):
    code = bpy.context.scene['r209_sheet']
    prism = code == 'ithar_GP1'
    sc = bpy.context.scene
    scale = float(sc['r209_scale'])
    inv_s = 1.0 / scale
    breaks = tuple(sc['r209_t_lines'])
    paths = json.loads(sc['r209_t_paths'])
    assert len(paths) == len(breaks) and all(paths) and not json.loads(sc['r209_l_lines'])

    objs = [o for o in sc.objects if o.type == 'MESH' and o.get('role') != 'interior']
    trim_objs = sorted([o for o in objs if o.get('gw_trim')], key=lambda o: o.name)
    if not prism:
        if code == 'ithar_GA1':
            assert not trim_objs, 'the surface grid must not add physical fixture geometry'
            _check_carrier_hybrid(sc, objs, scale)
            return
        if code == 'ithar_GS1':
            assert not trim_objs, 'the surface grid must not add physical fixture geometry'
            _check_sliver_hybrid(sc, objs, scale)
            return
        if code == 'ithar_GW4':
            _check_bomber_joins(sc)
        if code == 'ithar_CD5':
            _check_ark_stern(objs)
            _check_crests(objs, 3)
        if code == 'ithar_GV2':
            pivot = sc.objects['G1_turret'].matrix_world.translation / scale
            assert .48 <= pivot.x / sc['r209_length_world'] <= .50 and abs(pivot.z) < 1e-6, pivot
        assert not trim_objs, 'the surface grid must not add physical fixture geometry'
        if code == 'ithar_GL1':
            _check_lancet_hybrid(sc, objs)
            return
        windows = _ribbon_coverage(sc, objs, scale)
        print(f'PASS {code}: windows={windows}/{windows} hull_islands={_check_hull(objs)} trim_tris=0', flush=True)
        return
    assert trim_objs, 'no gw_trim objects found in scene'

    tags = {o.get('gw_trim_part', '') for o in trim_objs}
    expected_tags = {'filigree', 'lenses', 'bridge_edges', 'cuffs'}
    assert tags == expected_tags, f'trim category mismatch: got {tags}, expected {expected_tags}'

    for ob in trim_objs:
        low = ob.name.lower()
        for tok in BANNED_NAME_TOKENS:
            assert tok not in low, f'banned off-theme part token {tok!r} in {ob.name}'
    cuff_objs = [o for o in trim_objs if o.get('gw_trim_part') == 'cuffs']
    assert cuff_objs, 'missing bow/stern tulip-calyx crowns'
    for ob in cuff_objs:
        assert '_mid_' not in ob.name, f'cuff must never chop across midships ribbons: {ob.name}'

    bases = [o for o in objs if o.get('role') == 'hull' and not o.get('gw_trim')]
    base_bvh = _bvh_of_objs(bases)
    # Only the bridge edges and the inset lenses may touch the spans.
    adjacent = [o for o in bases if '_bridge_' in o.name]
    assert adjacent
    adjacent_bvh = _bvh_of_objs(adjacent)
    hull_count = _check_hull(objs)

    # Check the final hardware after the recipe has replaced the sheet fixtures.
    mount_objs = [o for o in objs if o.get('role') not in ('hull', 'interior') and not o.get('inside')]
    mount_bvhs = [(m.name, _bvh_of_objs([m])) for m in mount_objs]

    # Focal crystal lenses (silver tracery must never pierce any lens stone!).
    lens_prism_objs = [o for o in trim_objs if o.get('gw_trim_part') == 'lenses'
                       and o.data.materials[0].name == 'gw_prism_lens']
    assert lens_prism_objs, 'only the Prism carries rose-cut amethyst lenses'
    lens_prism_bvh = _bvh_of_objs(lens_prism_objs)

    area_eps = 1e-12
    pad_eps = 0.005 * scale
    total_tris = 0
    neg_vol_islands = 0
    mount_overlaps = []
    plate_overlaps = []
    lens_overlaps = []
    islands = []

    for ob in trim_objs:
        assert ob.get('grp') == 'hull', f'{ob.name}: expected grp=hull, got {ob.get("grp")}'
        assert ob.get('role') == 'hull', f'{ob.name}: expected role=hull, got {ob.get("role")}'
        assert ob.data.materials and ob.data.materials[0] is not None, f'{ob.name}: missing material'
        mname = ob.data.materials[0].name
        assert mname in ALLOWED_TRIM_ZONES, f'{ob.name}: non-canonical material {mname}'
        if mname in identity.GLOW_TRIM_ZONES:
            assert ob.get('emissive_zone') == mname, f'{ob.name}: missing emissive_zone={mname}'
        if mname == 'gw_pearl':
            for aname in ('gw_across', 'gw_along', 'gw_smooth', 'gw_blown'):
                assert ob.data.attributes.get(aname) is not None, f'{ob.name}: missing pearl attribute {aname}'

        me = ob.data
        me.calc_loop_triangles()
        total_tris += len(me.loop_triangles)

        bm = bmesh.new()
        bm.from_mesh(me)
        nm = sum(1 for e in bm.edges if not e.is_manifold)
        zf = sum(1 for f in bm.faces if f.calc_area() < area_eps)
        bm.free()
        assert nm == 0, f'{ob.name}: {nm} non-manifold edges'
        assert zf == 0, f'{ob.name}: {zf} zero-area faces'

        verts = [ob.matrix_world @ v.co for v in me.vertices]
        faces = [tuple(p.vertices) for p in me.polygons]
        ob_bvh = BVHTree.FromPolygons(verts, faces)
        for mn, mbvh in mount_bvhs:
            if mbvh is not None and ob_bvh.overlap(mbvh):
                mount_overlaps.append((ob.name, mn))
        tag = ob['gw_trim_part']
        if tag not in ('bridge_edges', 'lenses'):
            if ob_bvh.overlap(adjacent_bvh):
                plate_overlaps.append(ob.name)
            if ob_bvh.overlap(lens_prism_bvh):
                lens_overlaps.append(ob.name)

        for idx_i, fs in enumerate(_mesh_islands(verts, faces)):
            used = sorted({v for f in fs for v in f})
            rmap = {v: k for k, v in enumerate(used)}
            iv = [verts[v] for v in used]
            if_ = [tuple(rmap[v] for v in f) for f in fs]
            _check_seams(ob.name, iv, breaks, paths)
            vol = _volume(iv, if_)
            if vol <= 0.0:
                neg_vol_islands += 1
            lo = Vector((min(v.x for v in iv), min(v.y for v in iv), min(v.z for v in iv)))
            hi = Vector((max(v.x for v in iv), max(v.y for v in iv), max(v.z for v in iv)))
            ibvh = BVHTree.FromPolygons(iv, if_)
            islands.append(dict(
                name=f'{ob.name}#{idx_i}',
                lo=lo,
                hi=hi,
                bvh=ibvh,
                anchored=bool(ibvh.overlap(base_bvh)),
            ))

    assert neg_vol_islands == 0, f'negative/zero-volume trim islands found: {neg_vol_islands}'
    assert not mount_overlaps, f'trim overlaps weapons/engines/turret: {mount_overlaps[:10]}'
    assert not plate_overlaps, f'trim overlaps adjacent plating: {plate_overlaps[:10]}'
    assert not lens_overlaps, f'silver tracery pierces focal crystal lenses: {lens_overlaps[:10]}'

    # The aperture radius varies by class.
    all_trim_bvh = _bvh_of_objs(trim_objs, scale_mul=inv_s)
    pts_raw = json.loads(sc.get('r209_points', '[]'))
    for p in pts_raw:
        if p.get('kind', '') != 'rcs':
            continue
        pos = Vector(p['pos']) * inv_s
        _, _, _, dist = all_trim_bvh.find_nearest(pos)
        clearance = p['bore_radius'] * inv_s + .010
        assert dist >= clearance, f'trim encroaches RCS vent {p["name"]}: {dist:.4f} < {clearance}'

    # Propagate anchorage across touching trim assemblies.
    changed = True
    while changed:
        changed = False
        for a in islands:
            if a['anchored']:
                continue
            for b in islands:
                if not b['anchored']:
                    continue
                if any(a['lo'][k] > b['hi'][k] + pad_eps or b['lo'][k] > a['hi'][k] + pad_eps for k in range(3)):
                    continue
                if a['bvh'].overlap(b['bvh']):
                    a['anchored'] = True
                    changed = True
                    break
    floating = [it['name'] for it in islands if not it['anchored']]
    assert not floating, f'floating trim islands ({len(floating)}): {floating[:12]}'

    if prism:
        # Keep the structural aft span and its silver shoulders. No second
        # crown or jewel may stand above the centre of the rear bridge.
        aft = sc.objects['ithar_GP1_bridge_aft']
        span = [aft.matrix_world @ v.co for v in aft.data.vertices]
        roof = max(p.z for p in span if abs(p.y) < .6*scale)
        assert not any(o.name.startswith('gw_arch_mid_') for o in objs)
        for ob in trim_objs:
            assert not any(p.z > roof and abs(p.x/scale + 2.7) < .5 and abs(p.y) < .6*scale
                           for p in (ob.matrix_world @ v.co for v in ob.data.vertices)), ob.name

        # Verify cane convergence teardrop clasps are emitted.
        assert sc.objects.get('gw_filigree_clasps_mid_pearl') is not None, 'missing gw_filigree_clasps_mid_pearl'
        assert sc.objects.get('gw_filigree_clasps_mid_silver') is not None, 'missing gw_filigree_clasps_mid_silver'

        # Verify focal rose-cut amethyst lenses are bilaterally symmetric across y=0.
        lens_objs = [o for o in trim_objs if o.get('gw_trim_part') == 'lenses']
        assert lens_objs, 'missing integrated rose-cut focal lenses'
        for lo_ob in lens_objs:
            ys = [(lo_ob.matrix_world @ v.co).y for v in lo_ob.data.vertices]
            assert abs(min(ys) + max(ys)) < 0.06 * scale, f'asymmetric focal lenses in {lo_ob.name}: y=[{min(ys):.4f},{max(ys):.4f}]'
        windows = _check_mosaic_coverage(sc, scale)
        _check_prism_turn(sc, objs)

    print(f'PASS {code}: windows={windows}/{windows} hull_islands={hull_count} trim_islands={len(islands)} '
          f'trim_tris={total_tris} negative=0 overlaps=0 seam_crosses=0 floating=0', flush=True)


def main():
    if '--snapshot' in sys.argv:
        snapshot()
        return
    from ithar import identity
    check_stack_laws(stack, identity)
    if '--opened' in sys.argv:
        check_scene(identity)
        return
    reference = baseline()
    optical_seats(reference)
    total = 0
    for code in FLEET:
        values, fit = build(code)
        actual = values.pop('projected')
        expected = reference[code]['projected']
        if code == 'ithar_GL1':
            _check_lancet_parity(actual, expected, values, reference[code])
            total += len(actual)
            print(code, 'Stage 7 projected + hybrid parity matches', len(actual), flush=True)
            print(code, 'hp_parity=PASS ARC=PASS SWEEP=PASS weapon_match=PASS',
                  'pre-fit counts', fit['counts'], flush=True)
            check_scene(identity)
            continue
        assert actual.keys() == expected.keys(), (code, actual.keys() ^ expected.keys())
        if code == 'ithar_GA1':
            # BASE (253e4d7b) predates the Ryan-approved I16-HYBRID sculpt. Keep exact hardpoint
            # key-set and weapon/engine/bay/core frame parity against BASE while enforcing zero
            # clashes/arc/sweep faults and >= 0.030 G breach clearance on the hybrid surface.
            assert not any(values[k] for k in ('CLASH', 'ARC', 'SWEEP')), (code, fit['counts'])
            assert abs(values['scale'] * I16_HYBRID_UNITS - 1.0) < 1e-6, values['scale']
            assert abs(values['length'] - I16_HYBRID_UNITS) < 1e-4, values['length']
            assert len(values['lines']) == 3 and len(values['seams']) == 3
            assert len(values['points']) == 12 and len(values['hp']['engines']) == 1
            assert len(values['hp']['muzzles']) == 2 and len(values['hp']['bays']) == 2
            for name in I16_HYBRID_PINNED_FRAMES:
                got_row, exp_row = actual[name], expected[name]
                for field in ('p', 'fwd', 'up'):
                    assert np.allclose(got_row[field], exp_row[field], atol=1e-4), (code, name, field, got_row, exp_row)
            for name, row in actual.items():
                if name.startswith('hp_breach_'):
                    assert row['clear'] >= 0.030, (code, name, row)
                    assert abs(np.linalg.norm(row['normal']) - 1.0) < 1e-4, (code, name, row)
            total += len(actual)
            print(code, 'I16-HYBRID Stage 7 projected verified', len(actual),
                  'ARC=PASS SWEEP=PASS CLASH=PASS weapon_match=PASS', flush=True)
            check_scene(identity)
            continue
        if code == 'ithar_GS1':
            # BASE (253e4d7b) predates the Ryan-approved I14-HYBRID sculpt. Keep exact hardpoint
            # key-set and weapon/engine/core frame parity against BASE while enforcing zero
            # clashes/arc/sweep faults and >= 0.030 G breach clearance on the hybrid surface.
            assert not any(values[k] for k in ('CLASH', 'ARC', 'SWEEP')), (code, fit['counts'])
            assert abs(values['scale'] * I14_HYBRID_UNITS - 1.0) < 1e-6, values['scale']
            assert abs(values['length'] - I14_HYBRID_UNITS) < 1e-4, values['length']
            assert len(values['lines']) == 1 and len(values['seams']) == 1
            assert len(values['points']) == 8 and len(values['hp']['engines']) == 1
            assert len(values['hp']['muzzles']) == 3 and not values['hp']['bays']
            assert len(values['guns']) == 1 and values['guns'][0][0] == 'S1'
            for name in I14_HYBRID_PINNED_FRAMES:
                got_row, exp_row = actual[name], expected[name]
                for field in ('p', 'fwd', 'up'):
                    assert np.allclose(got_row[field], exp_row[field], atol=1e-4), (code, name, field, got_row, exp_row)
            breach = actual['hp_breach_0']
            assert breach['clear'] >= 0.030 and abs(np.linalg.norm(breach['normal']) - 1.0) < 1e-4, (code, breach)
            total += len(actual)
            print(code, 'I14-HYBRID Stage 7 projected verified', len(actual),
                  'ARC=PASS SWEEP=PASS CLASH=PASS weapon_match=PASS', flush=True)
            check_scene(identity)
            continue
        for name, row in actual.items():
            assert row == expected[name], (code, name, row, expected[name])
        total += len(actual)
        print(code, 'Stage 7 projected matches', len(actual), flush=True)
        for key, value in values.items():
            assert value == reference[code][key], (code, key, value, reference[code][key])
        print(code, 'hp_parity=PASS ARC=PASS SWEEP=PASS weapon_match=PASS',
              'pre-fit counts', fit['counts'], flush=True)
        check_scene(identity)
    assert total == 80, total
    # The Starling deliberately moves G1. Check the new nose location and
    # full turn separately from the unchanged capital hardpoint records.
    dart, fit = build('ithar_GV2')
    assert not any(dart[key] for key in ('CLASH', 'ARC', 'SWEEP')), fit['counts']
    x, y, z = dart['projected']['hp_w0_guns_T_0']['p']
    assert .48 <= x <= .501 and abs(y) + abs(z) < 1e-6, (x, y, z)
    check_scene(identity)
    _, fit = build('ithar_GW4')
    assert not any(fit['counts'].values()), fit['counts']
    check_scene(identity)
    print(f'PASS Glasswrights 7/7 projected={total}/80 plus nose G1, windows={sum(WINDOWS.values())}', flush=True)


if __name__ == '__main__':
    main()
