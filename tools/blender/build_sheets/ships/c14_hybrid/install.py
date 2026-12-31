"""Put the approved C14 hybrid (C14s_23, Reaver) into the built corsair_A19 sheet.

The sheet builds first, so every gun, drive, jet, seam, room and hard point is registered by the kit as before. Then this step
takes the sheet's construction meshes away and builds the audited solids of the split packets in their place. Nothing here makes a
shape: the packets hold every point, face, UV and hard edge. One object is one paint surface of one machine or hull area."""
import importlib.util
import re
from pathlib import Path
import numpy as np

HERE = Path(__file__).resolve().parent
TRIANGLES = dict(exterior=137412, interior=61428)     # set by pack_candidate.py
WALL = 0.15                                   # the pressure hull's skin, sheet units
TRIM_TILE = 0.055                             # interior_kit.py TILE: one interior trim repeat as a share of the ship's length
HULL_ZONES = ('skin', 'plate', 'rib')
SEAMS = (-2.95, 2.42)
MASSES = {'hull_core': 'Pressure hull', 'ram_plate': 'Shovel ram', 'spine_M1': 'Fore spine block', 'spine_M2': 'Battery block',
          'spine_M3': 'Aft spine block', 'shelf': 'Port side shelf', 'stern_block': 'Stern block'}
MACHINE = re.compile(r'^(J[1-4]|D[12]|R2|I1|S[45]|E[123]|Q[1-4]|AN1|L[0-6])_')
SEAT = re.compile(r'^seat_[a-z]+_(S[45])')
KIND = {'J': 'claw_arm', 'D': 'dish', 'R': 'bow_launcher', 'I': 'tube', 'S': 'gun', 'E': 'engine', 'Q': 'thruster', 'A': 'antenna', 'L': 'lamp'}

# ---------------------------------------------------------------------------------------------------------------- paint zones
BY_NAME = {
    'hull_core': 'soot', 'stern_block': 'soot', 'shelf': 'soot2', 'ram_plate': 'iron',
    'ram_cutter': 'steel', 'ram_serration': 'steel', 'ram_beak': 'steel', 'ram_strap': 'steel', 'ram_ridge': 'steel', 'casemate_knife': 'steel',
    'ram_chevron': 'soot', 'ram_horn': 'iron', 'ram_advance': 'iron', 'ram_spine': 'iron', 'knife_slab': 'iron',
    'trophy_pale': 'pale', 'trophy_violet': 'violet', 'trophy_rust': 'rust', 'salvage_patch': 'blood', 'blank_strap': 'steel',
    'breach_slab': 'soot', 'bridge_cab': 'soot2', 'bridge_window': 'iron', 'bridge_roof': 'soot', 'stern_trunk': 'soot2',
    'thrust_wall': 'soot2', 'thrust_boss': 'steel', 'deck_grate': 'steel', 'stem_edge': 'steel', 'ram_strip': 'steel', 'stern_strap': 'steel',
    'gear_strap': 'steel', 'gear_sleeper': 'iron', 'thrust_link': 'steel', 'thrust_shoe': 'iron',
    'slot_pipe': 'brass', 'feed_pipe': 'brass', 'feed_clip': 'steel', 'bay_conduit': 'brass', 'deck_conduit': 'steel'}
BY_SUFFIX = {
    'engine': {'throat_glow': 'glow', 'throat_ember': 'ember', 'bell': 'steel', 'liner': 'iron', 'lip': 'steel', 'band': 'steel', 'hoop': 'steel', 'drum': 'soot2', 'valve': 'brass'},
    'gun': {'house': 'soot', 'cheek': 'soot', 'cheek_plate': 'iron', 'bustle': 'soot2', 'roof': 'iron', 'feed': 'brass', 'ammo_box': 'rust', 'jacket': 'iron', 'turntable': 'soot2',
            'lid': 'iron', 'ear': 'iron', 'mantlet': 'soot2'},
    'thruster': {'throat': 'dark', 'flange': 'iron', 'block': 'soot2', 'deck': 'iron', 'nozzle': 'steel', 'collar': 'steel', 'brow': 'iron', 'rib': 'steel'},
    'claw_arm': {'arm': 'soot', 'arm_slab': 'iron', 'block': 'soot2', 'fore': 'iron', 'talon': 'steel', 'talon_slab': 'iron', 'ram': 'steel', 'rod': 'steel', 'pin': 'steel'},
    'bow_launcher': {'tube': 'iron', 'clamp': 'steel', 'rod': 'brass'}, 'tube': {'wall': 'iron', 'bar': 'steel', 'back': 'dark'},
    'dish': {'bowl': 'dish', 'base': 'iron'}, 'antenna': {'block': 'soot2', 'whip': 'steel', 'foot': 'iron'}, 'lamp': {'lens': 'light', 'hood': 'steel'}}
BY_ZONE = {'bolt': 'steel', 'gear': 'soot2', 'glass': 'dark', 'hatch': 'iron', 'louvre': 'dark', 'pipe': 'brass', 'rib': 'iron', 'truss': 'rust', 'seat': 'iron', 'plate': 'soot', 'skin': 'soot'}
# the welded salvage courses: no two neighbours of one course come from the same wreck
COURSE = ('soot', 'iron', 'soot2', 'iron', 'rust', 'soot', 'iron', 'soot2')
COURSES = re.compile(r'^(deck_c|side_deck|roof$|edge_slab|bow_slab|belly_slab|floor_slab|strake|shoulder$|brick|M\d_side|stern_(slab|roof|floor|bilge|shoulder)|fore_slab|aft_slab|chin_slab|shelf_plate|board_slab|bridge_cheek|bridge_roof_slab|casemate_)')
INSIDE = {'core': ('core', 'core'), 'crew': ('crew', 'wall'), 'wall': ('bridge', 'wall'), 'deck': ('deck', 'deck'), 'liner': ('deck', 'deck'), 'frame': ('frame', 'frame'),
          'hold': ('hold', 'wall'), 'machinery': ('machinery', 'machinery'), 'magazine': ('magazine', 'machinery'), 'pipe': ('machinery', 'machinery')}

# the plain fittings' records follow the fittings (kind of part: place, outward normal). Guns, drives, jets, seams and rooms never move
MOVED = {'TP2': ((2.660, -.638, .500), None), 'HS1': ((-2.46, 1.498, -.165), (0, 1, 0)), 'HS2': ((-3.545, 1.265, .080), (0, 1, 0)),
         'VSp': ((-3.545, 1.246, .330), (0, 1, 0)), 'VSs': ((-3.545, -1.246, .330), (0, -1, 0)), 'SL1': ((.017, -.030, .704), (1, 0, 0)), 'AN1': ((-3.470, .500, .660), None),
         'HB1': ((.200, .766, .330), None), 'HB2': ((-1.160, .766, .330), None), 'PH1': ((3.180, .060, -.636), None),
         'L0': ((3.099, 1.021, -.148), (.264, .964, 0)), 'L1': ((1.170, 1.160, .030), (0, 1, 0)), 'L2': ((-2.460, 1.474, -.375), (0, 1, 0)), 'L3': ((1.940, -1.252, -.215), (0, -1, 0)),
         'L4': ((.370, -1.252, -.215), (0, -1, 0)), 'L5': ((-1.285, -1.252, -.215), (0, -1, 0)), 'L6': ((-2.700, -1.252, -.215), (0, -1, 0))}
POINTS = {'hp_breach_0': (2.062207, 1.137227, .046653), 'hp_breach_1': (-.061, -1.1732, -.25), 'hp_breach_2': (-1.15, 1.4833, -.12), 'hp_breach_3': (-3.0823, -1.2241, -.0933),
          'hp_board_0': (0.0, 1.4936, -.3), 'hp_board_1': (-1.75, -1.1637, -.36), 'hp_core': (-.6, .1, -.36)}


def surface():
    spec = importlib.util.spec_from_file_location('c14_hybrid_surface', HERE / 'surface.py')
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def solids(files):
    """every closed solid of the packets, in packing order: dict(name, zone, grp, inside, V, F, UV, E)"""
    out = []
    for name in files:
        with np.load(HERE / Path(name).name, allow_pickle=False) as z:
            d = {k: z[k] for k in z.files}
        end = np.cumsum(d['count'].astype(np.int64), 0)
        words = d['words']
        for i, ((v1, f1, e1), (v, f, e)) in enumerate(zip(end, d['count'].astype(np.int64))):
            nm, zone, grp = (str(words[k]) for k in d['label'][i])
            out.append(dict(name=nm, zone=zone, grp=grp, inside=bool(d['inside'][i]), V=d['V'][v1 - v:v1].astype(np.float64), F=d['F'][f1 - f:f1].astype(np.int64),
                            UV=d['UV'][f1 - f:f1].astype(np.float64), E=d['E'][e1 - e:e1].astype(np.int64)))
    return out


def classify(p, turn):
    """(object label, group, role, part kind, paint zone) of one solid. turn: how many of this name came before it"""
    name, zone = p['name'], p['zone']
    if p['inside']:
        x = p['V'][:, 0]
        bay = 'stern' if x.max() < SEAMS[0] + .12 else 'bow' if x.min() > SEAMS[1] - .12 else 'mid'
        mat, _ = INSIDE[zone]
        if zone == 'machinery' and bay == 'stern':
            mat = 'engroom'
        return '%s_%s' % (zone, bay), zone, 'interior', zone, mat
    m = MACHINE.match(name) or SEAT.match(name)
    if zone in HULL_ZONES or not m:
        mat = BY_NAME.get(name) or (COURSE[(turn + sum(map(ord, name))) % len(COURSE)] if COURSES.match(name) and zone == 'plate' else None)
        if mat is None:
            mat = 'soot' if name.startswith('spine_') else BY_ZONE[zone]
        if zone in HULL_ZONES:
            return name if zone == 'skin' else zone, 'hull', 'hull', '', mat
        return zone, zone, 'body', zone, mat
    grp = m.group(1)
    kind = KIND[grp[0]]
    part = name[len(grp) + 1:] if not name.startswith('seat_') else 'seat'
    if zone in ('bolt', 'glass') or part.endswith('bolt'):
        mat = BY_ZONE['bolt' if zone != 'glass' else 'glass']
    else:
        mat = BY_SUFFIX.get(kind, {}).get(part) or BY_ZONE.get(zone, 'steel' if kind != 'engine' else 'iron')
    role = 'turn' if p['grp'] in ('S4', 'S5') else 'mount' if zone == 'seat' or part == 'bolt' and kind in ('dish', 'antenna') else 'body'
    label = part if kind in ('engine', 'lamp') and mat in ('glow', 'ember', 'light') else kind          # every light is an object of its own
    return label, grp, role, kind, mat


def streams(files):
    """one row per object: (key, points, triangles, corner normals, corner UVs), key = (label, group, role, kind, paint zone)"""
    S = surface()
    seen, rows = {}, {}
    for p in solids(files):
        k = (p['name'], p['inside'])
        rows.setdefault(classify(p, seen.get(k, 0)), []).append(p)
        seen[k] = seen.get(k, 0) + 1
    for key, parts in rows.items():
        o = np.cumsum([0] + [len(p['V']) for p in parts])
        V = np.concatenate([p['V'] for p in parts])
        F = np.concatenate([np.where(p['F'] >= 0, p['F'] + k, -1) for p, k in zip(parts, o)])
        U = np.concatenate([p['UV'] for p in parts])
        N = S.corner_normals(V, F, np.concatenate([p['E'] + k for p, k in zip(parts, o)]))
        q = F[:, 3] >= 0
        fan = lambda A: np.concatenate([A[:, [0, 1, 2]], A[q][:, [0, 2, 3]]])
        yield key, V, fan(F), fan(N), fan(U)


def refit(K):
    """move the records of the plain fittings to where the fittings are, and the outside points to the authored skin"""
    fits = {}
    for f in K.fitdata:
        fits.setdefault(f['id'], []).append(f)
    for f in K.features:
        if f['id'] not in MOVED:
            continue
        pos, n = MOVED[f['id']]
        f['pos'] = tuple(pos)
        if f['id'] == 'PH1':
            f['end'] = (1.080, .060, -.636)
        for row in fits.get(f['id'], ()):
            for a in row.get('apertures', ()):
                if n:
                    a['pos'], a['dir'] = tuple(p + .12 * q for p, q in zip(pos, n)), tuple(n)
    rows = {p['name']: p for p in K.points}
    for name, pos in POINTS.items():
        rows[name]['pos'] = pos                # a missing point is an error, by name


def pressure_skin(ob):
    """the hull thickness the recipe reads. The pressure hull is closed and carries its own rooms, so only an open edge would get a rim:
    no second liner is ever made"""
    skin = ob.modifiers.new('skin', 'SOLIDIFY')
    skin.thickness = WALL
    skin.offset = -1.0
    skin.use_rim = True
    skin.use_rim_only = True


def install(K, kit, files):
    import bpy
    K.interior_kit_off = True                  # the packets carry the finished rooms
    for collection in (K.coll, K.cin):
        for ob in list(collection.objects):
            if ob.type == 'MESH':
                K.xunits.pop(ob.name, None)
                mesh = ob.data
                bpy.data.objects.remove(ob, do_unlink=True)
                if mesh.users == 0:
                    bpy.data.meshes.remove(mesh)
    bpy.context.view_layer.update()
    # The sheet hung its slit and trim passes on finish(), and variants.build calls it once more after this step. Both belong to the
    # plating that was just taken away, so they stop here.
    K._pending, K._slit_cands = [], []
    K.finish = lambda: None
    refit(K)
    K.masses.clear()
    count = dict(exterior=0, interior=0)
    for num, ((label, grp, role, kind, zone), V, T, N, U) in enumerate(streams(files)):
        inside = role == 'interior'
        pivot = bpy.data.objects[grp + '_turret'] if role == 'turn' else None
        if pivot is not None:
            inv = np.asarray([list(r) for r in pivot.matrix_world.inverted()], np.float64)
            V, N = V @ inv[:3, :3].T + inv[:3, 3], N @ inv[:3, :3].T
        if inside:
            U = U / (TRIM_TILE * K.length)
        name = ('in_%s_%s' % (label, zone)) if inside else 'A19_%s_%s_%s' % (grp, label, zone) if grp != label else 'A19_%s_%s' % (label, zone)
        mesh = bpy.data.meshes.new(name)
        mesh.from_pydata(V.tolist(), [], T.tolist())
        if mesh.validate(verbose=True):
            raise ValueError('C14 hybrid: Blender had to repair ' + name)
        mesh.update()
        mesh.uv_layers.new(name='UVMap').data.foreach_set('uv', U.astype(np.float32).ravel())
        mesh.polygons.foreach_set('use_smooth', np.ones(len(T), bool))
        mesh.normals_split_custom_set(N.reshape(-1, 3).tolist())
        material = kit.mat(zone)
        if inside:
            material['interior_zone'], material['interior_role'] = zone, INSIDE.get(label.rsplit('_', 1)[0], ('', 'machinery'))[1]
        mesh.materials.append(material)
        ob = bpy.data.objects.new(name, mesh)
        (K.cin if inside else K.coll).objects.link(ob)
        ob['grp'], ob['role'], ob['inside'], ob['zone'] = grp, role, inside, zone
        if inside:
            ob['interior_kit'], ob['wreck_skin_ratio'] = 3, WALL / K.length
        elif role != 'hull':
            ob['part_kind'], ob['machine'] = kind, int(kind in KIND.values() and kind != 'lamp')
            if kind == 'gun':
                ob['turret'] = 1
            if pivot is not None:
                ob.parent = pivot
        if label in MASSES and role == 'hull':
            if label == 'hull_core':
                pressure_skin(ob)
            K.mass(MASSES[label], ob, zone, src='C14-HYBRID')
        count['interior' if inside else 'exterior'] += len(mesh.polygons)
    if count != TRIANGLES or min(count.values()) <= 0:
        raise ValueError('C14 hybrid: the packets hold %s triangles, not %s' % (count, TRIANGLES))
    if len(K.masses) != len(MASSES):
        raise ValueError('C14 hybrid: a main mass is missing')
    bpy.context.view_layer.update()
