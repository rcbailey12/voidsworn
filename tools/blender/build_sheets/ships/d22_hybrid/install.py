"""Put the approved D22 hybrid (Opus hull, Astra crescent mass and drives) in place of the older sheet's construction meshes.

Every record the game reads (guns, muzzles, pivots, engines, seams, rooms, hard points) stays the sheet's own. The meshes come from the split
packets beside this file, frozen and audited in sheet units, +X to the bow. One object holds one material, so a light is always an object of its own."""
import importlib.util
import json
from pathlib import Path

HERE = Path(__file__).resolve().parent
PACKETS = ('hull', 'crescent', 'machines', 'interior')
SHELL = .22                                                                      # the older hull's own plate thickness, in sheet units
GLOW = ('corona', 'ecore', 'lens')
MASSES = (('lid_upper', 'Upper lid', 'one razor edged obsidian lid from the jaws to the stern'), ('lid_lower', 'Lower lid', 'its mirror below the open seam'),
          ('crown', 'Dorsal crown', 'one faceted blade that carries T2 and runs aft under F1'), ('collar', 'Band collar', 'two ribs round the waist; the aft thrusters lie in the bay between them'),
          ('shade_blade_p', 'Crescent, port', 'one closed blade with an open ribbed bay'), ('shade_blade_s', 'Crescent, starboard', 'one closed blade with an open ribbed bay'),
          ('shade_plate_p', 'Crescent lames, port', 'five heavy faceted plates with folded lips'), ('shade_plate_s', 'Crescent lames, starboard', 'five heavy faceted plates with folded lips'),
          ('jaw_fore', 'Bow jaws', 'four split jaws round the doom eye'), ('stern_jaw', 'Stern jaws', 'the two halves of one housing that holds all three drives'),
          ('stern_tongue', 'Stern tongues', 'the dark blade between the jaws, closing on the middle drive'),
          ('seat_T1_drum', 'Barbette T1', 'sixteen sided and stepped, inside its own terrace'), ('seat_T2_drum', 'Barbette T2', 'sixteen sided and stepped, inside its own terrace'))
GONE = ('L0p', 'L1p', 'L2p', 'L3p', 'L0s', 'L1s', 'L2s', 'L3s', 'V1p', 'V1s', 'HB1', 'H1', 'H2', 'H3', 'H4')      # fittings the hybrid hull has no use for
PORT = (-4.86, 0.0, 1.97)                                                        # where the hybrid's core port sits


def helper(name):
    spec = importlib.util.spec_from_file_location('d22_' + name, HERE / (name + '.py'))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def objects():
    """every object of the ship: its row from D22_23.json with V, F, UV and E (F ends in -1 for a triangle, E lists the creases)"""
    import numpy as np
    rows = json.loads((HERE / 'D22_23.json').read_text(encoding='ascii'))
    if rows['game_ship'] != 'd_boss' or rows['triangles'] > 199999:
        raise ValueError('not the D22 packet')
    out = []
    for packet in PACKETS:
        with np.load(HERE / (packet + '.npz'), allow_pickle=False) as z:
            V, F, UV, E = z['V'].astype(float), z['F'].astype(np.int64), z['UV'].astype(float), z['E'].astype(np.int64)
        v = f = e = 0
        for row in rows['objects'][packet]:
            a, b, c = row['count']
            out.append(dict(row, V=V[v:v + a], F=F[f:f + b], UV=UV[f:f + b], E=E[e:e + c]))
            v, f, e = v + a, f + b, e + c
        if (v, f, e) != (len(V), len(F), len(E)):
            raise ValueError('%s.npz does not match D22_23.json' % packet)
    if sum(2 * len(o['F']) - int((o['F'][:, 3] < 0).sum()) for o in out) != rows['triangles']:
        raise ValueError('lost triangles in the split')
    return out


def refit(K):
    """drop the records of small fittings that are gone and move the core port. Guns, engines, jets, seams, rooms and points stay."""
    K.features[:] = [f for f in K.features if f['id'] not in GONE]
    K.fitdata[:] = [f for f in K.fitdata if f['id'] not in GONE]
    for f in K.features:
        if f['id'] == 'CW1':
            f['pos'] = PORT
    for f in K.fitdata:
        if f['id'] == 'CW1':
            for a in f.get('apertures', ()):
                a['pos'] = (PORT[0], PORT[1], PORT[2] + .12)


def clear(K, bpy):
    for collection in (K.coll, K.cin):
        for ob in list(collection.objects):
            if ob.type == 'MESH':
                K.xunits.pop(ob.name, None)
                mesh = ob.data
                bpy.data.objects.remove(ob, do_unlink=True)
                if mesh.users == 0:
                    bpy.data.meshes.remove(mesh)
    bpy.context.view_layer.update()


def install(K, kit):
    import bpy
    import numpy as np
    from eclipse import identity
    surface = helper('surface')
    K.interior_kit_off = True                                                    # the packet brings its own rooms: no second dressing pass
    K.finish()
    K.finish = lambda: None                                                      # variants.build() finishes again after this: that pass would recut the approved mesh
    clear(K, bpy)
    refit(K)
    identity.ensure_materials()
    K.masses.clear()
    made = {}
    for row in objects():
        name, group, role, zone, inside = row['name'], row['grp'], row['role'], row['zone'], row['role'] == 'interior'
        V, F, UV = row['V'], row['F'], row['UV']
        normals = surface.corner_normals(V, F, row['E'])
        pivot = bpy.data.objects[group + '_turret'] if role == 'turn' else None
        if pivot is not None:                                                    # a turning part lives in its pivot's own frame (R219)
            inv = np.asarray(pivot.matrix_world.inverted())
            V, normals = V @ inv[:3, :3].T + inv[:3, 3], normals @ inv[:3, :3].T
        on = F.reshape(-1) >= 0
        mesh = bpy.data.meshes.new(name)
        mesh.from_pydata(V.tolist(), [], [[i for i in face if i >= 0] for face in F.tolist()])
        if mesh.validate(verbose=True):
            raise ValueError('Blender had to repair ' + name)
        mesh.update()
        mesh.uv_layers.new(name='UVMap').data.foreach_set('uv', UV.reshape(-1, 2)[on].astype('f').ravel())
        mesh.polygons.foreach_set('use_smooth', np.ones(len(F), bool))
        mesh.normals_split_custom_set(normals.reshape(-1, 3)[on].tolist())
        material = kit.mat(zone)
        if inside:
            material['interior_role'], material['interior_zone'] = row['room'], zone
        mesh.materials.append(material)
        ob = bpy.data.objects.new(name, mesh)
        if ob.name != name:
            raise ValueError('two objects named ' + name)
        (K.cin if inside else K.coll).objects.link(ob)
        ob['grp'], ob['role'], ob['inside'], ob['zone'] = group, role, inside, zone
        ob['part_kind'], ob['machine'] = row['kind'], row['machine']
        if inside:
            ob['interior_kit'], ob['wreck_skin_ratio'] = 3, SHELL / K.length
        if zone in GLOW:
            ob['emissive_zone'] = zone
        elif zone in ('etrim', 'eobs') or group != 'hull':
            identity._author_trim_frame(ob, K.length)                            # brushed grain runs along each machined part
        if pivot is not None:
            ob.parent = pivot
        if row['kind'] == 'gun':
            ob['turret'] = 1
        elif row['kind'] == 'spinal':
            ob['gun_fixed'], ob['turret'] = 1, 0
        made[name] = ob
    skin = made['E11_lid_upper_shade'].modifiers.new(name='skin', type='SOLIDIFY')
    skin.thickness, skin.offset, skin.use_rim, skin.use_rim_only = SHELL, -1.0, True, True       # a closed solid has no rim: the thickness is on record, no second liner is made
    for part, label, note in MASSES:
        ob = made[mass_object(part, made)]
        ob['mass'] = 1
        K.masses.append(dict(name=label, obj=ob.name, role='Eclipse shade plate', src='D22 hybrid', note=note))
    K.change('The whole hull, its rooms and its fittings are the approved D22 hybrid.', 'D22-HYBRID: the Opus hull and turrets, with the heavier faceted Astra crescent and its cylindrical drives in one stern housing.')
    bpy.context.view_layer.update()


def mass_object(part, made):
    """the biggest object of one part, whatever its colour"""
    names = [n for n in made if n.startswith('E11_%s_' % part)]
    if not names:
        raise ValueError('no object for ' + part)
    return max(names, key=lambda n: len(made[n].data.polygons))
