"""D21-HYBRID. The kit owns mechanical records. The approved solids own every surface."""
import math
from pathlib import Path

try:
    import numpy as np
except ModuleNotFoundError:
    np = None  # Table checks import design modules without Blender or NumPy.

CODE = 'deathless_E12'
NAME = 'Eclipse zenith (the ring cruiser)'
FACTION = 'Eclipse (deathless)'
CLASS = 'Cruiser'
LENGTH = 14.5
GAME = "data.js d_harvester (cls 'Cruiser'); length from godot/render/hull_table.gd CLS_LEN['Cruiser'] = 14.5 (drawn x SHIP_K 1.6 = 23.2 on the board)"
BEAUTY = 'contrib/muse/design/concept_round8c_2026_11/deathless_E12_beauty.jpg'
KIT = 'eclipse'
CONCEPT_SHEET = 'contrib/muse/design/concept_round8c_2026_11/deathless_E12_sheet.jpg'
CONCEPT_VIEWS = dict(top=dict(box=(116, 40, 1376, 770), largest=False, flip=True), side=dict(box=(100, 850, 1395, 1080), largest=False, flip=True))
CROPS = [('bow (fore arcs, emitter, fore battery)', (1150, 40, 2000, 1000)), ('midships (core and centre arcs)', (620, 40, 1300, 1000)),
         ('stern (engine block, aft arcs)', (150, 200, 780, 900))]
SHEET = dict(version=7, round='D21-HYBRID', date='2026-12-30', blend='Wave 4A approved clay',
             alt_cameras=dict(fwd='best ring overlap (forward of the starboard beam, high): the ring layout lines up, the bells cannot show'),
             before='Zenith', before_note='Original sheet fittings and game hard points.',
             during='D21-HYBRID carries the approved closed solids, UVs and creases for both loadouts.')

XC, AR, BR, WR = 0.97, 6.5, 4.07, 1.4    # the ring: centre x, outer semi-axes (along, across), radial depth
ZR, HR = 0.15, 0.42                      # the ring plane (on the spine's axis, issue 618: the core shows above and below it) and its depth
ZS = 0.15                                # the spine axis
# Legacy ring stations remain available to sheet and layout tools.
FRAME_GIVE = 6.2    # degrees: bay frames cleared where the crescent half-arch root grips the arc's inner floor lip
STRUTS = [('fore', 48.0, 48.0), ('centre', 77.0, 77.0), ('centre', 103.5, 98.0), ('aft', 131.0, 130.0)]
ARCS_T = [('fore', 15.0, 62.0), ('centre', 66.0, 104.0), ('aft', 108.0, 146.0), ('stern', 150.0, 168.0)]   # parametric angle, from the bow to port
RING_GAPS = [
    # (id_num, fore_arc, t_fore, aft_arc, t_aft, r_lo, r_hi)
    # Bow mouth (-15..+15) stays completely open; stern arcs seat directly into the stern block.
    # R3 stays on r 0.08..0.38 so every claw and filament sits cleanly aft of B-2 (-3.4..-3.9) on both sides.
    (1, 'fore', 62.0, 'centre', 66.0, 0.08, 0.44),
    (2, 'centre', 104.0, 'aft', 108.0, 0.08, 0.44),
    (3, 'aft', 146.0, 'stern', 150.0, 0.08, 0.38),
]
SPLIT_ARCH_GAP = 0.34   # world units: deliberate floating air gap between opposing lock-claw emitter faces
# Section reference for the kit.
HULL = [
    (0.12, 0.18, 0.18, ZS - 0.16, ZS + 0.16, 0.05, 0.05),   # issue 618: seated in the bigger core's aft hub, clear of its equator gimbal
    (-2.7, 0.2, 0.2, ZS - 0.17, ZS + 0.17, 0.05, 0.05),
    (-2.95, 0.42, 0.42, -0.3, 0.52, 0.12, 0.1),
    (-3.7, 0.68, 0.68, -0.6, 0.82, 0.22, 0.18),
    (-5.95, 0.72, 0.72, -0.62, 0.84, 0.24, 0.2),
    (-6.3, 0.68, 0.68, -0.55, 0.76, 0.22, 0.18),
]   # issue 618, the Board's massing round: the plan beam 1.44 (was 3.0), the concept's pod about a third of the ring's half-height across; the side height kept
PEXP = None         # the block's section is the chamfered octagon (issue 618); the sheet's rounded box read as a cone
PL = dict(keep3d=True, size=(0.2, 0.45), thick=(0.04, 0.1), skip=0.06, stack=0.5, mats={'shade2': 5, 'violet': 3, 'shade': 3, 'mauve': 1})


def ring_pt(t_deg, r):
    """a point on the ring at parametric angle t (0 = bow, + to port), r = 0 the outer edge, 1 the inner edge: (x, y)"""
    t = math.radians(t_deg)
    a = AR - WR * r; b = BR - WR * r
    return XC + a * math.cos(t), b * math.sin(t)


HYBRID_FILES = (
    'd21_hybrid/common_hull.npz',
    'd21_hybrid/common_arcs.npz',
    'd21_hybrid/common_interior.npz',
    'd21_hybrid/D21_23.npz',
    'd21_hybrid/d_harvester_t.npz',
)


def _solids(game):
    """Local indices, original quads and triangles, per-corner UVs and frozen hard edges."""
    packet = {'d_harvester': HYBRID_FILES[3], 'd_harvester_t': HYBRID_FILES[4]}[game]
    for file in (*HYBRID_FILES[:3], packet):
        with np.load(Path(__file__).parent / file, allow_pickle=False) as archive:
            a = dict(archive)
        v = f = e = 0
        for i, (nv, nf, ne) in enumerate(a['count']):
            yield (str(a['name'][i]), str(a['zone'][i]), str(a['grp'][i]), bool(a['inside'][i]),
                   a['V'][v:v+nv], a['F'][f:f+nf], a['UV'][f:f+nf], a['sharp'][e:e+ne])
            v, f, e = v + nv, f + nf, e + ne


def _route(name, zone, group, inside):
    """One material per object. Keep the engine halos separate from hull corona."""
    if inside:
        return 'hull', 'interior', '', {'etrim': 'machinery', 'violet_bus': 'machinery'}.get(zone, zone)
    zone = {'glass': 'sglass', 'drive': 'corona'}.get(zone, zone)
    if name == 'A1_lens':
        zone = 'lens'
    if group != 'hull':
        return group, 'turn', 'gun', zone
    tag = name.split('_')[0]
    if tag == 'A1':
        return tag, 'body', 'spinal', zone
    if tag in ('E1', 'E2', 'E3'):
        return tag, 'body', 'engine', zone
    if tag in ('Q1p', 'Q1s', 'Q2p', 'Q2s'):
        if name == tag and zone == 'shade2':
            return 'hull', 'hull', '', zone
        return tag, 'body', 'thruster', zone
    if tag == 'C1':
        return tag, 'reactor' if zone == 'ecore' else 'body', 'core', zone
    return 'hull', 'hull', '', zone


def _streams(game):
    batches = {}
    for name, zone, group, inside, v, f, uv, sharp in _solids(game):
        key = (name, *_route(name, zone, group, inside))
        batches.setdefault(key, []).append((v, f, uv, sharp))
    for key, pieces in batches.items():
        base, faces, edges = 0, [], []
        for v, f, uv, sharp in pieces:
            faces.append(np.where(f < 0, -1, f.astype(np.int32) + base))
            edges.append(sharp.astype(np.int64) + base)
            base += len(v)
        verts, _, uvs, _ = zip(*pieces)
        yield key, np.concatenate(verts), np.concatenate(faces), np.concatenate(uvs), np.concatenate(edges)


def _surface(mesh, v, f, uv, sharp):
    faces = [row if row[3] >= 0 else row[:3] for row in f.tolist()]
    mesh.from_pydata(v.tolist(), [], faces)
    if mesh.validate(verbose=False):
        raise ValueError('D21 mesh needed repair: ' + mesh.name)
    mesh.update()
    mesh.polygons.foreach_set('use_smooth', np.ones(len(f), bool))
    mesh.uv_layers.new(name='UVMap').data.foreach_set('uv', uv[f >= 0].astype('f').ravel())
    edges = np.empty(len(mesh.edges) * 2, np.int32)
    mesh.edges.foreach_get('vertices', edges)
    a, b = np.sort(edges.reshape(-1, 2).astype(np.int64), axis=1).T
    sharp_sorted = np.sort(sharp, axis=1)
    hard = np.isin(a * len(v) + b, sharp_sorted[:, 0] * len(v) + sharp_sorted[:, 1])
    if hard.sum() != len(sharp):
        raise ValueError('D21 lost a crease: ' + mesh.name)
    mesh.edges.foreach_set('use_edge_sharp', hard.tolist())


def _fixture_pair(centre, length_axis, facing, hx, hy, depth):
    """One recessed Kit 3 bezel housing and its 8-vertex, 6-quad service lens."""
    c = np.asarray(centre, float)
    u = np.asarray(length_axis, float)
    n = np.asarray(facing, float)
    u = u / np.linalg.norm(u)
    n = n / np.linalg.norm(n)
    v = np.cross(n, u)
    corners = ((-1, -1), (1, -1), (1, 1), (-1, 1))

    def loop(x, y, z):
        return [tuple((c + u * (a * x) + v * (b * y) + n * z).tolist()) for a, b in corners]

    hv = (loop(hx, hy, 0.0) + loop(hx * 0.91, hy * 0.9, depth) +
          loop(hx * 0.76, hy * 0.62, depth) + loop(hx * 0.73, hy * 0.56, depth * 0.47))
    hf = [(3, 2, 1, 0)]
    for k in (0, 4, 8):
        for i in range(4):
            j = (i + 1) % 4
            hf.append((k + i, k + j, k + 4 + j, k + 4 + i))
    hf.append((12, 13, 14, 15))
    lv = loop(hx * 0.71, hy * 0.53, depth * 0.49) + loop(hx * 0.71, hy * 0.53, depth * 0.84)
    lf = [(i, (i + 1) % 4, 4 + (i + 1) % 4, 4 + i) for i in range(4)] + [(3, 2, 1, 0), (4, 5, 6, 7)]
    return (hv, hf), (lv, lf)


def _add_interior_mesh(K, label, verts, faces, zone, *, lens_uv=False, dress_of=None, bay_member=None):
    import bpy
    import kit
    from interior_trim import role_of

    mesh = bpy.data.meshes.new(label)
    mesh.from_pydata(verts, [], faces)
    if mesh.validate(verbose=False):
        raise ValueError('D21 interior mesh needed repair: ' + label)
    mesh.update()
    mesh.polygons.foreach_set('use_smooth', [False] * len(faces))
    uv = mesh.uv_layers.new(name='UVMap').data
    quad_uv = ((0.0, 0.0), (1.0, 0.0), (1.0, 1.0), (0.0, 1.0))
    for poly in mesh.polygons:
        for i, li in enumerate(poly.loop_indices):
            uv[li].uv = quad_uv[i] if lens_uv else quad_uv[i % 4]
    mat = kit.mat(zone)
    mat['interior_zone'], mat['interior_role'] = zone, role_of(zone)
    mesh.materials.append(mat)
    obj = bpy.data.objects.new(label, mesh)
    K.cin.objects.link(obj)
    obj['grp'], obj['role'], obj['inside'], obj['zone'] = 'hull', 'interior', True, zone
    obj['part_kind'], obj['machine'] = '', 0
    obj['interior_kit'], obj['wreck_skin_ratio'] = 3, .15 / K.length
    if dress_of:
        obj['dress_of'] = dress_of
    if bay_member:
        obj['bay_member'] = bay_member
    return obj


def _install_kit3_bays(K, by_name):
    import interior_kit
    import kit

    kit.MATS.setdefault('violet_bus', ((0.05, 0.044, 0.035), 0))
    rooms = ('in_engine_room', 'in_archive_vault', 'in_dark_decks', 'in_sentry_magazine', 'in_battery_feeds')
    for ob in K.cin.objects:
        if ob.type != 'MESH':
            continue
        for room in rooms:
            if ob.name.startswith('E12_' + room + '_'):
                ob['dress_of'] = room
                break
    by_name['E12_in_engine_room_frame']['bay_member'] = 'frame'
    by_name['E12_in_engine_room_machinery']['bay_member'] = 'hardware'

    bv, bf, lv, lf = [], [], [], []
    for sy in (-1, 1):
        for sz in (-1, 1):
            (hv, hf), (gv, gf) = _fixture_pair(
                (-5.19, sy * 0.36, -0.08 + sz * 0.14), (1.0, 0.0, 0.0), (0.0, -sy, 0.0),
                0.08, 0.024, 0.020,
            )
            bo, lo = len(bv), len(lv)
            bv.extend(hv)
            bf.extend(tuple(i + bo for i in face) for face in hf)
            lv.extend(gv)
            lf.extend(tuple(i + lo for i in face) for face in gf)
    _add_interior_mesh(K, 'E12_in_engine_room_bezels_frame', bv, bf, 'frame', dress_of='in_engine_room')
    _add_interior_mesh(K, 'E12_in_engine_room_violet_bus', lv, lf, 'violet_bus',
                       lens_uv=True, dress_of='in_engine_room', bay_member='lamp')

    # Structural rib crossing break line B-1 inside the closed core cage.
    x0, x1, y0, y1, z0, z1 = 0.85, 1.42, -0.04, 0.04, 0.11, 0.19
    tv = [(x0, y0, z0), (x1, y0, z0), (x1, y1, z0), (x0, y1, z0),
          (x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1)]
    tf = [(i, (i + 1) % 4, 4 + (i + 1) % 4, 4 + i) for i in range(4)] + [(3, 2, 1, 0), (4, 5, 6, 7)]
    _add_interior_mesh(K, 'E12_in_seam_B1_frame', tv, tf, 'frame', bay_member='truss')
    interior_kit.bay_finish(K, 'eclipse', interior_kit.BAY_PROFILES['eclipse'])


def _install(K):
    import bpy
    import kit
    from eclipse import identity
    from interior_trim import role_of

    identity.ensure_materials()
    for collection in (K.coll, K.cin):
        for obj in list(collection.objects):
            if obj.type == 'MESH':
                mesh = obj.data
                bpy.data.objects.remove(obj, do_unlink=True)
                if not mesh.users:
                    bpy.data.meshes.remove(mesh)
    K.xunits.clear()
    bpy.context.view_layer.update()
    game = K.game_ship or 'd_harvester'
    total = 0
    by_name = {}
    for (name, group, role, kind, zone), v, f, uv, sharp in _streams(game):
        inside = role == 'interior'
        pivot = bpy.data.objects[group + '_turret'] if role == 'turn' else None
        if pivot is not None:
            inv = np.asarray(pivot.matrix_world.inverted())
            v = v @ inv[:3, :3].T + inv[:3, 3]
        label = CODE + '_hull' if name == 'block_shell' else 'E12_' + name + '_' + zone
        mesh = bpy.data.meshes.new(label)
        _surface(mesh, v, f, uv, sharp)
        mat = kit.mat(zone)
        mesh.materials.append(mat)
        obj = bpy.data.objects.new(label, mesh)
        (K.cin if inside else K.coll).objects.link(obj)
        by_name[label] = obj
        obj['grp'], obj['role'], obj['inside'], obj['zone'] = group, role, inside, zone
        obj['part_kind'], obj['machine'] = kind, int(kind in kit.HP.MACHINES)
        if inside:
            mat['interior_zone'], mat['interior_role'] = zone, role_of(zone)
            obj['interior_kit'], obj['wreck_skin_ratio'] = 3, .15 / K.length
        if pivot is not None:
            obj.parent = pivot
            obj['turret'] = 1
        if kind == 'spinal':
            obj['gun_fixed'], obj['turret'] = 1, 0
        if name.startswith('arc_') and zone == 'corona':
            obj['corona_gain'] = .65
        if role == 'reactor':
            obj['core_gain'] = .65
        if name == 'block_shell':
            # Closed shell. The authored liner supplies the inner wall.
            skin = obj.modifiers.new('skin', 'SOLIDIFY')
            skin.thickness = 0.15
            skin.offset = -1.0
            skin.use_rim = True
            skin.use_rim_only = True
        if name in ('block_shell', 'keel', 'stern_bulkhead') or name.endswith('_blade'):
            K.mass(name, obj, zone, src='D21-HYBRID')
        normal = obj.modifiers.new('weighted normals', 'WEIGHTED_NORMAL')
        normal.mode, normal.weight, normal.thresh, normal.keep_sharp = 'FACE_AREA_WITH_ANGLE', 50, .01, True
        total += len(f) + int((f[:, 3] >= 0).sum())
    if total != {'d_harvester': 198208, 'd_harvester_t': 189788}[game]:
        raise ValueError('D21 triangle count changed')
    _install_kit3_bays(K, by_name)
    bpy.context.view_layer.update()


def build(K):
    import kit
    # Preserve the kit fit records, points, seams and pivots in sheet units.
    K.hull_sections = HULL
    K.core('C1', (XC, 0.0, ZS), .85, inv='core', part=kit.HP.reactor_core(.85))
    for i, x in enumerate((3.2, -1.35)):
        if not (K.variant == 'd_harvester_t' and i == 0):
            K.gun('T%d' % (i + 1), (x, 0.0, ZS + 0.46), 0, 4, barrels=2, cal=0.08, blen=1.3, size=0.86,
                  slot='T', weapon='gauss', inv='main_guns', variant=i)
    if K.variant != 'd_harvester_t':
        K.spinal('A1', (5.3, 0.0, ZS), 1.05, r=0.24, collar_r=0.4, collar_len=0.45, block_len=0.36,
                 block_r=0.33, slot='F', weapon='doom', inv='emitter')
    K.gun('G1', (-5.1, 0.0, 0.98), 0, 6, barrels=2, cal=0.055, blen=0.8, size=0.62,
          slot='T', weapon='gsentry', inv='sentry', variant=2)
    for i, z in enumerate((0.77, 0.07, -0.63)):
        K.engine('E%d' % (i + 1), (-7.25, 0.0, z), 0.26, 0.62, bell=1.18, body_r=0.3, rings=2,
                 nose='flat', inv='engines')
    for side, sn in ((1, 'p'), (-1, 's')):
        K.thruster('Q1' + sn, (-4.3, side * .585, .72), (0, side * .7, .7), r=.2, inv='thrusters')
        K.thruster('Q2' + sn, (-4.3, side * .6, -.52), (0, side * .7, -.7), r=.2, inv='thrusters')

    zt = ZR + HR / 2
    breach_slots = ((40.0, 'prow', 'port'), (-85.0, 'mid', 'stbd'), (95.0, 'mid', 'port'), (-135.0, 'eng', 'stbd'))
    # ---------------- colour zones ----------------
    K.colour('deep violet plate, violet-black shade (paint stage)', 7.25, -7.25, 'whole ship')
    K.colour('cold violet-white corona line and magnetic lock filaments', 7.2, -5.6, 'arc outer rims, split-arch couplers, ring lock gaps and core gyro-band')
    K.colour('core light', 1.8, 0.2, 'the caged core')
    for name, z in (('block_lower', -.3), ('block_upper', .38)):
        K.inside.append(dict(kind='deck', name=name, z=z, x=(-5.95, -4.0)))
    for i, x in enumerate((-3.4, -4.4, -5.3, -6.0)):
        K.inside.append(dict(kind='bulkhead', name='F%d' % i, x=x))
    K.room('conduit_aft', 'machinery', -3.2, 0.0, -0.1, 0.1, ZS - 0.09, ZS + 0.09, note='the spine\'s power conduits from the core to the drives')
    K.room('conduit_fore', 'machinery', 2.0, 5.2, -0.1, 0.1, ZS - 0.09, ZS + 0.09, note='conduits to the emitter and the fore battery')
    # Leave the low corner of the B-2 tear clear without moving the cut or its machines.
    K.room('archive_vault', 'archive', -4.0, -3.4, -0.34, 0.34, -0.26, 0.4, note='the archive vault in the block\'s forward taper')
    K.room('dark_decks', 'darkdeck', -4.8, -4.05, -0.4, 0.4, 0.4, 0.6, note='dark decks: machine crew stations')
    K.room('sentry_magazine', 'magazine', -5.8, -4.85, -0.34, 0.34, 0.4, 0.6, note='under the null spire')
    K.room('engine_room', 'engroom', -6.0, -4.4, -0.44, 0.44, -0.45, 0.3, note='engine room and the three drives\' feeds')
    K.room('battery_feeds', 'magazine', 3.0, 3.4, -0.12, 0.12, ZS + 0.18, ZS + 0.38, note='the fore battery\'s feed under its saddle')
    K.inside.append(dict(kind='space', name='core', mat='ecore', x=(XC - 0.55, XC + 0.55), y=(-0.55, 0.55), z=(ZS - 0.55, ZS + 0.55),
                         note='the core of trapped light, caged in the open (hp_core)'))
    K.armour('ring arcs (outer walls and top plates)', 0.14, 'the shade: thickest on the outer wall')
    K.armour('stern block', 0.3, '')
    K.armour('spine', 0.12, 'thin; the ring shades it')
    K.break_line('B-1', XC, 'the spine parts at the core: the cage bursts, the fore spine and the bow arcs tear away (a ragged bite where the core goes)',
                 path=[(XC + 0.4, 0.95), (XC - 0.2, 0.5), (XC + 0.3, 0.0), (XC - 0.3, -0.45)])
    K.break_line('B-2', -3.6, 'the block tears from the spine at its taper, opening the archive vault and the engine room',
                 path=[(-3.4, 0.8), (-3.85, 0.3), (-3.45, -0.15), (-3.9, -0.6)])
    K.inside.append(dict(kind='note', name='insides', note='Eclipse breaks in layers (factions.md): the ring arcs peel away first, band by band, as their struts snap, their open bays spilling frames and machinery; then the bare spine parts at the core and the block tears away. Full interiors throughout (R215), hidden until a piece breaks.'))
    K.point('core', 'hp_core', (XC, 0, ZS))
    # four breach anchors on the shade arcs (Cruiser base 4, Eclipse +0): prow 1, mid 2, engine 1, alternating sides
    for i, (t, sec, side) in enumerate(breach_slots):
        x, y = ring_pt(t, 0.3)
        K.point('breach', 'hp_breach_%d' % i, (x, y, zt + 0.01), side=side, section=sec, note='on a shade arc')
    K.rcs_from_thrusters()
    # issue 618: the boarding origins the game contract needs (HARDPOINTS.md: one a side, mid hull): the centre arcs' outer
    # walls, where the reclaim swarms leave the open bays
    for i, t in enumerate((85.0, -85.0)):
        x, y = ring_pt(t, 0.0)
        K.point('board', 'hp_board_%d' % i, (x, y, ZR), side='port' if t > 0 else 'stbd')
    K.open_room_boxes = [dict(name=r['name'], kind=r['mat'], lo=[r[a][0] for a in 'xyz'], hi=[r[a][1] for a in 'xyz'])
                         for r in K.inside if r['kind'] == 'space' and r['name'] != 'core']
    K.change('D21-HYBRID', 'Stepped barbettes, flat chevron deck, twelve louvered ports and one three-drive stern.')
    # variants.build calls finish after the optional A1 callback. Let the kit
    # finish its temporary fittings first so it never recuts the approved mesh.
    K.own_surface_finish = K.interior_kit_off = True
    finish = K.finish

    def finish_hybrid():
        finish()
        _install(K)

    K.finish = finish_hybrid


def build_turreted(K):
    from variant_parts import eclipse_arc_turret
    K.gun('A1', (3.2, 0.0, ZS + 0.46), 0, barrels=1, cal=0.24, size=0.86,
          slot='T', weapon='doom', inv='emitter', part=eclipse_arc_turret(),
          note='Turreted zenith only: the existing corona arc on a traverse foot on the fore saddle')
    K.change('Turreted zenith replaces the fore null cannon and fixed bow emitter with a turreted corona arc',
             'data.js d_harvester_t has gauss T, doom T and gsentry T; the aft cannon and stern spire stay')


VARIANTS = {'d_harvester_t': build_turreted}
