"""Replace the registered H9 construction meshes with the approved triangle streams."""
import importlib.util
import json
from pathlib import Path
import numpy as np

HERE = Path(__file__).resolve().parent


def helper(name):
    spec = importlib.util.spec_from_file_location('h9_' + name, HERE / (name + '.py'))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def packet(game):
    code = {'h_vanguard': 'H9_23', 'h_vanguard_g': 'h_vanguard_g'}[game]
    manifest = json.loads((HERE / (code + '.json')).read_text(encoding='utf8'))
    if manifest['asset']['extras']['game_ship'] != game:
        raise ValueError('wrong receiver packet')
    with np.load(HERE / (code + '.npz'), allow_pickle=False) as data:
        v, keep = data['V'], data['keep']
        t, owner = data['T'][keep].astype(np.int64), data['owner'][keep]
        meta = json.loads(str(data['pieces']))
    # R553: ships have no triangle cap; log triangle count as telemetry only.
    print(f'[h9_hybrid] {code} triangles (telemetry): {len(t)}', flush=True)
    return manifest, v, t, owner, meta


def streams(v, t, owner, meta):
    surface = helper('surface')
    normal, fan, _ = surface.corner_normals(v, t, np.array([p['gate'] for p in meta])[owner])
    uv, _ = surface.box_uv(v, t)
    groups = {}
    for i, p in enumerate(meta):
        key = tuple(p[k] for k in ('tag', 'grp', 'role', 'zone'))
        groups.setdefault(key, []).append(i)
    for key, ids in sorted(groups.items()):
        pick = np.isin(owner, ids)
        points, indices = np.unique(t[pick], return_inverse=True)
        yield key, v[points], indices.reshape(-1, 3), normal[pick], uv[pick]


def interior_material(kit, tag):
    zone, role = {'52_Waist': ('core', 'core'), '51_Stern': ('engroom', 'machinery'),
                  '53_Fore': ('magazine', 'machinery'), 'launch': ('hold', 'machinery'),
                  'liner': ('deck', 'deck')}.get(tag, ('deck', 'deck'))
    mat = kit.mat(zone)
    mat['interior_role'], mat['interior_zone'] = role, zone
    return mat


def install(K, kit):
    import bpy
    manifest, v, t, owner, meta = packet(K.game_ship)
    fittings = helper('fittings')
    # Complete any pending plates before changing hosts. The packet supplies
    # the second skin and open decks, so no second procedural dressing pass.
    K.interior_kit_off = True
    K.finish()
    for collection in (K.coll, K.cin):
        for ob in list(collection.objects):
            if ob.type == 'MESH':
                K.xunits.pop(ob.name, None)
                mesh = ob.data
                bpy.data.objects.remove(ob, do_unlink=True)
                if mesh.users == 0:
                    bpy.data.meshes.remove(mesh)
    bpy.context.view_layer.update()
    fittings.refit(K)
    for kind in ('breach', 'board'):
        expected = [n for n in manifest['nodes'] if n['name'].startswith('hp_' + kind + '_')]
        rows = [p for p in K.points if p['kind'] == kind]
        if len(rows) != len(expected):
            raise ValueError(kind + ' count changed')
        for row, node in zip(rows, expected):
            x, z, my = node['translation']
            row['pos'] = (x * 14.48, -my * 14.48, z * 14.48)
    K.masses.clear()
    hull = {}
    count = 0
    for num, (key, xyz, faces, normals, uv) in enumerate(streams(v, t, owner, meta)):
        tag, group, role, zone = key
        inside = role == 'interior'
        pivot = bpy.data.objects[group + '_turret'] if role == 'turn' else None
        if pivot is not None:
            inv = np.asarray(pivot.matrix_world.inverted())
            xyz = xyz @ inv[:3, :3].T + inv[:3, 3]
            normals = normals @ inv[:3, :3].T
        band = ''
        if role == 'hull' and tag in ('J1', 'J2'):
            band = {'htrim': 'bandseam_', 'hbevel': 'band_'}.get(zone, '')
        name = ('in_' if inside else '') + f'H9_{tag}_{band}{group}_{role}_{zone}_{num}'
        mesh = bpy.data.meshes.new(name)
        mesh.from_pydata(xyz.tolist(), [], faces.tolist())
        if mesh.validate(verbose=True):
            raise ValueError('mesh needed repair ' + name)
        mesh.update()
        mesh.uv_layers.new(name='UVMap').data.foreach_set('uv', uv.astype('f').ravel())
        mesh.polygons.foreach_set('use_smooth', np.ones(len(faces), bool))
        mesh.normals_split_custom_set(normals.reshape(-1, 3).tolist())
        mesh.materials.append(interior_material(kit, tag) if inside else kit.mat(zone))
        ob = bpy.data.objects.new(name, mesh)
        (K.cin if inside else K.coll).objects.link(ob)
        ob['grp'], ob['role'], ob['inside'], ob['zone'] = group, role, inside, zone
        ob['part_kind'], ob['machine'] = fittings.kind(group)
        if inside:
            ob['interior_kit'], ob['wreck_skin_ratio'] = 3, .15 / K.length
        if pivot is not None:
            ob.parent = pivot
            ob['turret'] = 1
        elif group == 'I1':
            ob['gun_fixed'], ob['turret'] = 1, 0
        elif group in ('T1', 'T2', 'T3'):
            ob['turret'] = 1
        if role == 'hull':
            hull.setdefault(tag, []).append(ob)
        count += len(mesh.polygons)
    if count != len(t):
        raise ValueError('lost faces during material split')
    for tag, label in [('saddle', 'Armoured saddle'), ('stern', 'Stern module'),
                       ('BR1', 'Bridge deck 1'), ('BR2', 'Bridge deck 2'),
                       ('BR3', 'Bridge deck 3'), ('chin', 'Armoured bow')]:
        ob = max(hull[tag], key=lambda obj: len(obj.data.polygons))
        if tag == 'saddle':
            # The closed saddle has no boundary edges. Keep the contract's
            # scaled skin thickness without duplicating the authored liner.
            skin = ob.modifiers.new(name='skin', type='SOLIDIFY')
            skin.thickness = 0.15
            skin.offset = -1.0
            skin.use_rim = True
            skin.use_rim_only = True
        ob['mass'] = 1
        K.masses.append(dict(name=label, obj=ob.name, role='pale plate', src='H9 hybrid', note=''))
    K.change('Opus bridge, armour and drives. Astra accelerator, paired lances and rooms.',
             'H9-HYBRID-OPUS-LEAD. The aft race and sealed magazines belong to Vector only.')
    bpy.context.view_layer.update()
