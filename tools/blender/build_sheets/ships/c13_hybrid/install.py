"""Sniffer 4C build adapter. Solid-local indices keep the UV islands and authored hard edges intact."""
import importlib.util
import re
from pathlib import Path
import numpy as np

HERE = Path(__file__).resolve().parent
TRIANGLES = dict(exterior=160200, interior=92314)
WALL = .080
HULL = ('skin', 'plate', 'rib')
MACHINE = re.compile(r'^(J[12]|D1|T1|E[1-3]|Q[1-4]|AN1|L\d+)_')
KIND = dict(J='claw_arm', D='dish', I='tube', T='gun', E='engine',
            Q='thruster', A='antenna', S='engine', L='lamp')
INTERIOR = dict(core='core', crew='crew', wall='bridge', hold='hold', deck='deck', liner='deck', frame='frame',
                hangar='machinery', craft='machinery', machinery='machinery', magazine='magazine',
                pipe='machinery', work_lamp='work_lamp')
FINISH = dict(rib='iron', bolt='steel', truss='rust', glass='dark', gear='soot2', lamp='steel', pipe='brass',
              louvre='dark', hatch='iron', seat='iron', bay='iron', craft='soot2', bell='steel', drive='iron',
              turret='steel', claw='iron', intake='steel', scoop='iron', dish='iron', antenna='steel', rcs='steel')
PAINT = dict(trophy_pale='pale', trophy_violet='violet', brow='iron', chin='steel', chin_jaw='steel', truss_wall='rust',
             bay_track='steel', bay_floor='soot', blast_leaf='soot2', blast_door='soot', cabin_roof='iron',
             landing_light_hood='iron', throat_bed='soot', thrust_wall='soot2', thrust_boss='steel',
             era_shoe='iron', bastion_chase='iron')
PART = dict(bowl='dish', valve='brass', feed='brass', block='soot2', drum='soot2', gun='iron', band='steel',
            house='soot', roof='iron', bustle='soot2', recoil='iron', throat='dark', vane='iron',
            jacket='iron', cage='steel', collar='steel', hoop='steel', lip='steel', hood='iron',
            arm_slab='soot2', cheek='soot2', lash='rust', guard='iron', pad='iron',
            coaming='iron', cross='iron', boss='steel', deck='soot', turntable='steel',
            ready_box='soot2', ready_strap='iron', mantlet='iron', brake='steel', ear='iron')


def helper(path):
    spec = importlib.util.spec_from_file_location('sniffer_' + path.stem, path)
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


def solids(files):
    for file in files:
        with np.load(HERE / Path(file).name, allow_pickle=False) as z:
            d = {k: z[k] for k in z.files}
        for i, ((a, b, c), (v, f, e)) in enumerate(zip(np.cumsum(d['count'], 0), d['count'])):
            name, zone, grp = (str(d['words'][j]) for j in d['label'][i])
            yield dict(name=name, zone=zone, grp=grp, inside=bool(d['inside'][i]),
                       V=d['V'][a - v:a].astype(float), F=d['F'][b - f:b].astype(np.int64),
                       UV=d['UV'][b - f:b].astype(float), E=d['E'][c - e:c].astype(np.int64))


def classify(p, index):
    name, zone, turn = p['name'], p['zone'], p['grp']
    if p['inside']:
        if name == 'in_frame' or name.startswith('in_lamp_'):
            station = 'ring_%+05d' % p['frame_station']
            return station, 'interior', 'frame' if name == 'in_frame' else 'lamp' if zone == 'work_lamp' else 'hardware', INTERIOR[zone]
        return zone, 'interior', 'truss' if zone == 'frame' else 'hardware', INTERIOR[zone]
    if zone in HULL:
        course = ('soot', 'soot2', 'iron', 'soot', 'iron', 'rust', 'soot2')
        mat = PAINT.get(name, course[(index + sum(map(ord, name))) % len(course)] if zone == 'plate' else 'soot' if zone == 'skin' else 'iron')
        return name if zone == 'skin' else zone, 'hull', '', mat
    m = MACHINE.match(name)
    if name.startswith('seat_'):
        return name[-2:], 'mount', 'gun', 'steel'
    if m:
        group = m.group(1)
        suffix = name[len(group) + 1:]
        kind = KIND[group[0]]
        role = 'turn' if turn in ('T1',) else 'mount' if zone == 'seat' else 'body'
        if zone == 'glow':
            mat = {'throat_glow': 'glow', 'throat_ember': 'ember', 'lens': 'light'}[suffix]
        else:
            mat = PART.get(suffix, FINISH[zone])
        return group, role, kind, mat
    if zone == 'glow':
        raise ValueError('No physical lamp at ' + name)
    return zone, 'body', zone, PAINT.get(name, FINISH[zone])


def streams(files):
    surface = helper(HERE / 'surface.py')
    groups = {}
    parts = list(solids(files))
    frames = [round(p['V'][:, 0].mean() * 1000) for p in parts if p['name'] == 'in_frame']
    course = {}
    for i, p in enumerate(parts):
        if not p['inside'] and p['zone'] == 'plate':
            i = course.get(p['name'], 0)
            course[p['name']] = i + 1
        if p['name'] == 'in_frame' or p['name'].startswith('in_lamp_'):
            x = p['V'][:, 0].mean() * 1000
            p['frame_station'] = min(frames, key=lambda u: abs(x - u))
        groups.setdefault(classify(p, i), []).append(p)
    for key, parts in groups.items():
        offsets = np.cumsum([0] + [len(p['V']) for p in parts])
        V = np.concatenate([p['V'] for p in parts])
        F = np.concatenate([np.where(p['F'] >= 0, p['F'] + k, -1) for k, p in zip(offsets, parts)])
        U = np.concatenate([p['UV'] for p in parts])
        N = surface.corner_normals(V, F, np.concatenate([p['E'] + k for k, p in zip(offsets, parts)]))
        if key[-1] == 'work_lamp':
            yield key, V, F, N, U
        else:
            quad = F[:, 3] >= 0

            def fan(a):
                return np.concatenate([a[:, [0, 1, 2]], a[quad][:, [0, 2, 3]]])

            yield key, V, fan(F), fan(N), fan(U)


def install(K, kit, files):
    import bpy
    # Keep the kit's pivot empties and all gameplay records. Replace its marker geometry.
    K.interior_kit_off = True
    for collection in (K.coll, K.cin):
        for ob in list(collection.objects):
            if ob.type != 'MESH':
                continue
            K.xunits.pop(ob.name, None)
            mesh = ob.data
            bpy.data.objects.remove(ob, do_unlink=True)
            if mesh.users == 0:
                bpy.data.meshes.remove(mesh)
    bpy.context.view_layer.update()
    K.masses.clear()
    count = dict(exterior=0, interior=0)
    for (group, role, kind, zone), V, F, N, U in streams(files):
        # Two construction units per A18 sheet unit.
        V = V * .5
        if zone != 'work_lamp':
            U = U * .5
        inside = role == 'interior'
        pivot = bpy.data.objects[group + '_turret'] if role == 'turn' else None
        if pivot is not None:
            inv = np.asarray([list(r) for r in pivot.matrix_world.inverted()], float)
            V, N = V @ inv[:3, :3].T + inv[:3, 3], N @ inv[:3, :3].T
        if inside and zone != 'work_lamp':
            U = U / (.055 * K.length)
        name = '%s_%s_%s_%s_%s' % ('in' if inside else 'A18', group, role, kind, zone)
        mesh = bpy.data.meshes.new(name)
        mesh.from_pydata(V.tolist(), [], F.tolist())
        if mesh.validate(verbose=True):
            raise ValueError('Invalid Sniffer mesh ' + name)
        mesh.update()
        mesh.uv_layers.new(name='UVMap').data.foreach_set('uv', U.astype(np.float32).ravel())
        mesh.polygons.foreach_set('use_smooth', np.ones(len(F), bool))
        mesh.normals_split_custom_set(N.reshape(-1, 3).tolist())
        if zone == 'work_lamp':
            mat = bpy.data.materials.get(zone) or bpy.data.materials.new(zone)
            mat.use_nodes = True
        else:
            mat = kit.mat(zone)
        mesh.materials.append(mat)
        ob = bpy.data.objects.new(name, mesh)
        (K.cin if inside else K.coll).objects.link(ob)
        ob['grp'], ob['role'], ob['zone'], ob['inside'] = group, role, zone, inside
        if inside:
            ob['interior_kit'], ob['wreck_skin_ratio'] = 3, WALL / K.length
            ob['dress_of'], ob['bay_member'] = group, kind
        elif role == 'hull':
            if group == 'hull_core':
                skin = ob.modifiers.new('shell', 'SOLIDIFY')
                skin.thickness, skin.offset, skin.use_rim, skin.use_rim_only = WALL, -1., True, True
            if group not in ('plate', 'rib'):
                K.mass(group, ob, zone, src='4C')
        else:
            ob['part_kind'], ob['machine'] = kind, int(kind in kit.HP.MACHINES)
            if kind == 'gun':
                ob['turret'] = 1
            if pivot is not None:
                ob.parent = pivot
        count['interior' if inside else 'exterior'] += len(F) * (F.shape[1] - 2)
    if count != TRIANGLES:
        raise ValueError('Incomplete C13 solids: %r' % count)
    trim = helper(HERE.parents[1] / 'interior_kit.py')
    trim.bay_finish(K, 'hullbreakers', trim.BAY_PROFILES['hullbreakers'])
    bpy.context.view_layer.update()
