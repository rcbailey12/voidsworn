"""Daybreak 1C. Sunward Crusade. One native station grid in sheet units."""
from pathlib import Path
import hashlib
import json

try:
    import numpy as np
except ImportError:
    np = None

CODE = 'voidsworn_S8'
NAME = 'Daybreak-class dreadnought (Sunward Crusade)'
FACTION = 'Sunward Crusade (voidsworn)'
CLASS = 'Dreadnought'
LENGTH = 27.0
GAME = 'data.js ascendant (cls Dreadnought) length 27.0'
BEAUTY = 'contrib/codex/design/concept_round5_2026_11/voidsworn_S8_beauty.jpg'
CONCEPT_SHEET = 'contrib/codex/design/concept_round5_2026_11/voidsworn_S8_sheet.jpg'
KIT = 'voidsworn'
INV_NOTES = {}
HULL = [(10.77, 1.2, 1.2, -0.897, 0.735, 0.0, 0.0), (10.065, 1.365, 1.365, -0.973, 0.835, 0.0, 0.0), (9.12, 1.6, 1.6, -1.105, 0.915, 0.0, 0.0), (8.43, 1.72, 1.72, -1.195, 0.96, 0.0, 0.0), (7.64, 1.86, 1.86, -1.3, 1.0, 0.0, 0.0), (6.94, 1.963, 1.963, -1.37, 1.05, 0.0, 0.0), (6.28, 2.05, 2.05, -1.43, 1.1, 0.0, 0.0), (5.55, 2.12, 2.12, -1.5, 1.15, 0.0, 0.0), (4.72, 2.181, 2.181, -1.55, 1.17, 0.0, 0.0), (4.25, 2.188, 2.188, -1.56, 1.17, 0.0, 0.0), (2.875, 2.205, 2.205, -1.56, 1.17, 0.0, 0.0), (1.525, 2.21, 2.21, -1.56, 1.17, 0.0, 0.0), (0.175, 2.245, 2.245, -1.56, 1.17, 0.0, 0.0), (-1.175, 2.27, 2.27, -1.56, 1.17, 0.0, 0.0), (-2.38, 2.33, 2.33, -1.56, 1.17, 0.0, 0.0), (-2.56, 2.35, 2.35, -1.56, 1.17, 0.0, 0.0), (-3.08, 2.43, 2.43, -1.56, 1.18, 0.0, 0.0), (-4.16, 2.52, 2.52, -1.58, 1.2, 0.0, 0.0), (-5.01, 2.58, 2.58, -1.58, 1.21, 0.0, 0.0), (-5.86, 2.63, 2.63, -1.58, 1.21, 0.0, 0.0), (-6.68, 2.66, 2.66, -1.58, 1.21, 0.0, 0.0), (-7.58, 2.64, 2.64, -1.58, 1.21, 0.0, 0.0), (-8.48, 2.61, 2.61, -1.56, 1.21, 0.0, 0.0), (-9.36, 2.57, 2.57, -1.53, 1.21, 0.0, 0.0), (-10.15, 2.52, 2.52, -1.48, 1.2, 0.0, 0.0), (-11.05, 2.44, 2.44, -1.42, 1.17, 0.0, 0.0), (-11.6, 2.37, 2.37, -1.37, 1.14, 0.0, 0.0)]
SHELL = .28
DATA = Path(__file__).resolve().parent / 'v1br_hybrid'
HYBRID_FILES = ('v1br_hybrid/V1b_r_23_contract.json', 'v1br_hybrid/forging_a_a.npz', 'v1br_hybrid/forging_a_b.npz', 'v1br_hybrid/forging_b.npz', 'v1br_hybrid/battery.npz', 'v1br_hybrid/machinery.npz', 'v1br_hybrid/turrets.npz', 'v1br_hybrid/interior.npz')
TRIANGLES = 456942
GUNS = {'F1': (0.6000000427358074, 1.4200000156547077, 1.3000000171648054), 'F2': (0.6000000427358074, -1.4200000156547077, 1.3000000171648054), 'T1': (3.4000000913106874, 1.4200000156547077, 1.3400000501856368), 'T2': (3.4000000913106874, -1.4200000156547077, 1.3400000501856368)}
INTERIOR_ROLES = dict(deck='deck', frame='frame', armour='frame', core='core', engroom='machinery',
                      machinery='machinery', magazine='machinery', hold='wall', crew='wall', bridge='wall', vigil_lamp='wall')


def records():
    raw = (DATA / 'V1b_r_23_contract.json').read_bytes()
    if hashlib.sha256(raw).hexdigest() != 'ccd63cc5a8a24a247377bbaa4e59a5ffde65b9d776f4ae0a0278a94cce0085d1':
        raise ValueError('Daybreak contract differs')
    return json.loads(raw)


def payload():
    """Every packed mesh as a dict: names, paint zone, points, quads (-1 closes a triangle), corner normals and UVs."""
    if np is None:
        raise ModuleNotFoundError("No module named 'numpy'")
    rows = []
    for chunk in records()['chunks']:
        name, want = chunk['file'], chunk['sha256']
        path = DATA / name
        if hashlib.sha256(path.read_bytes()).hexdigest() != want:
            raise ValueError('Daybreak payload hash mismatch for ' + path.name)
        with np.load(path, allow_pickle=False) as data:
            f = {k: data[k] for k in data.files}
        v = q = 0
        for i, (nv, nq) in enumerate(f['count'].tolist()):
            rows.append(dict({k: str(f[k][i]) for k in ('name', 'zone', 'grp', 'role', 'kind')},
                             V=f['V'][v:v + nv], F=f['F'][q:q + nq], N=f['N'][q:q + nq] / 32767.0, UV=f['UV'][q:q + nq]))
            v += nv
            q += nq
    if sum(len(r['F']) + int((r['F'][:, 3] >= 0).sum()) for r in rows) != TRIANGLES:
        raise ValueError('Daybreak triangle count differs')
    return rows


def triangles(row):
    """The audited 0-2 diagonal: vertex ids, corner normals and corner UVs of every triangle."""
    F, quad = row['F'], row['F'][:, 3] >= 0
    face = np.concatenate([np.arange(len(F)), np.flatnonzero(quad)])
    corner = np.concatenate([np.tile([0, 1, 2], (len(F), 1)), np.tile([0, 2, 3], (int(quad.sum()), 1))])
    order = np.argsort(face, kind='stable')
    face, corner = face[order, None], corner[order]
    return F[face, corner].astype(np.int32), row['N'][face, corner], row['UV'][face, corner]


ROOMS = [('fire_control', 'machinery', (7.9, 9.2), (-0.3834828692229192, 0.3834828692229192), (-0.08, 0.45)), ('bow_stores', 'hold', (7.9, 9.6), (-0.5234992060411445, 0.5234992060411445), (-0.6, -0.16)), ('crew_fwd', 'crew', (5.4, 7.5), (0.04, -0.04), (-0.08, 0.74)), ('ballast_fwd', 'machinery', (5.4, 7.5), (-0.7278555555555555, 0.7278555555555555), (-0.95, -0.16)), ('gun_gallery_p', 'gallery', (-2.45, 4.6), (1.3, 1.5470255540003217), (-0.26, 0.53)), ('gun_gallery_s', 'gallery', (-2.45, 4.6), (-1.5470255540003217, -1.3), (-0.26, 0.53)), ('shell_rooms_p', 'magazine', (-2.4, 4.4), (0.94, 1.27), (0.04, 0.43)), ('shell_hoist_p', 'machinery', (-2.4, 4.4), (0.94, 1.27), (-0.15, -0.02)), ('shell_rooms_s', 'magazine', (-2.4, 4.4), (-1.27, -0.94), (0.04, 0.43)), ('shell_hoist_s', 'machinery', (-2.4, 4.4), (-1.27, -0.94), (-0.15, -0.02)), ('sear_cells', 'magazine', (2.6, 4.3), (-0.9, 0.9), (-0.26, 0.53)), ('fire_plot', 'bridge', (-1.4, 0.2), (-0.9, 0.9), (-0.26, 0.53)), ('flak_magazine', 'magazine', (0.5, 2.2), (-0.9, 0.9), (-0.26, 0.53)), ('upper_fwd_rooms', 'crew', (-2.45, 4.6), (-0.9688571428571426, 0.9688571428571426), (0.63, 0.82)), ('command', 'bridge', (-4.0, -3.15), (-1.1128888888888888, 1.1128888888888888), (0.63, 0.82)), ('reactor', 'core', (-7.6, -4.3), (-1.150866666666667, 1.150866666666667), (-1.18, 0.52)), ('coolant_p', 'machinery', (-7.6, -4.3), (1.38, 1.5374100208768269), (-0.85, 0.5)), ('coolant_s', 'machinery', (-7.6, -4.3), (-1.5374100208768269, -1.38), (-0.85, 0.5)), ('plenum', 'machinery', (-9.0, -4.15), (-1.181, 1.181), (0.63, 0.82)), ('roll_hall', 'crew', (-4.15, -3.55), (-1.8479139784946237, 1.8479139784946237), (-0.41, 0.52)), ('engine_room', 'engroom', (-10.0, -7.8), (-1.0535999999999999, 1.0535999999999999), (-1.15, 0.52))]


def mount_records(K, data):
    units = data['sheet_units_per_ship_length']
    def scaled(pt):
        return tuple(a*units for a in pt)
    scene = data['scene_extras']
    hp = json.loads(scene['r209_hp'])
    groups = {}
    for m in hp['muzzles']:
        groups.setdefault(m['socket'], []).append(m)
    for fid, records_ in groups.items():
        m = records_[0]
        arc = 'T' if fid in GUNS else fid[0]
        weapon = {'F': 'flak', 'T': 'turret'}.get(fid[0], 'hbattery')
        tips = [scaled(row['tip']) for row in records_]
        yaw, pitch = aim(fid)
        p = GUNS.get(fid, tuple(q - 1.18*d for q,d in zip(tips[0],m['aim'])))
        K.features.append(dict(id=fid,kind='gun',what=weapon,count=len(tips),pos=p,aim=(yaw,pitch),
                               slot=arc,weapon=weapon,src='designed',note='Live socket',muzzle=tips,normal=m['normal'],inv=['guns']))
        K.fitdata.append(dict(id=fid,kind='gun',slot=arc,mount=m['part'],ring=p,up=tuple(m['normal']),
                              pivot=p,rest_yaw=yaw,rest_pitch=pitch,reach=1.21,band=(0,10,20,30),
                              muzzles=tips,cal=m['radius']*units*2,hous_r=.32 if fid.startswith('F') else .44,
                              aim=tuple(m['aim']),bore=m['radius']*units))
        K.built.append(dict(id=fid,kind='gun',type='gun',inv=['guns'],shaped=True,detailed=True,
                            subs=['bore','jacket','mantlet','muzzle','ring','barrel']))
    for e in hp['engines']:
        fid, exit_, radius = e['name'], scaled(e['pos']), e['radius'] * units
        K.features.append(dict(id=fid, kind='engine', what='Caged bell', count=1, pos=exit_, aim=(180., 0.),
                               src='designed', note='Forged cage under a folded hood.', exit=exit_, radius=radius,
                               inv=['engines'], shape=e['shape'],aspect=e['aspect'],
                               **{q:e[q]*units for q in ('width','height','recess','inner_r')}))
        K.fitdata.append(dict(id=fid, kind='engine', cones=[dict(apex=exit_, dir=(-1., 0., 0.), r0=radius,
                                                                half=12., length=5*radius)]))
        K.built.append(dict(id=fid, kind='engine', type='engine', inv=['engines'], shaped=True, detailed=True,
                            subs=['housing', 'collar', 'bell', 'lining', 'throat', 'plug', 'bellring']))
    for p in json.loads(scene['r209_points']):
        kw = dict(side=p['side'], section=p['section'])
        if p['kind'] == 'rcs':
            kw.update(mouths=[scaled(pt) for pt in p['mouths']], mouth_dir=tuple(p['mouth_dir']),
                      radius=p['bore_radius'] * units)
        K.point(p['kind'], p['name'], scaled(p['pos']), **kw)


def insides(K):
    K.open_room_boxes = []
    for name, kind, x, y, z in ROOMS:
        K.inside.append(dict(kind='space', name=name, mat=kind, x=x, y=y, z=z, note='Fitted open bay'))
        K.open_room_boxes.append(dict(name=name, kind=kind, lo=list(map(min, (x, y, z))),
                                      hi=list(map(max, (x, y, z)))))
    K.armour('Pressure wall', SHELL, 'Integral inner liner, cross frames and decks')
    scene = records()['scene_extras']
    scale = scene['r209_scale']
    for i,(x,path) in enumerate(zip(scene['r209_t_lines'], json.loads(scene['r209_t_paths']))):
        K.break_line(('B-2','B-1')[i], x/scale, 'Gallery knuckle', path=[(a/scale,b/scale) for a,b in path])
    for i,(z,a,b) in enumerate(json.loads(scene['r209_l_lines'])):
        K.break_line(('B-4','B-3')[i], (a+b)/(2*scale), 'Root shear', path=[(a/scale,z/scale),(b/scale,z/scale)], kind='long')


def aim(fid):
    if fid in GUNS:
        row = next(o['extras'] for o in records()['nodes'] if o.get('extras',{}).get('kind')=='turret' and o['extras']['id']==fid)
        return row['rest_yaw'],row['rest_pitch']
    return (90. if fid.startswith('P') else -90.),0.


def pivot(K, bpy, fid):
    ob = bpy.data.objects.new(fid + '_turret', None)
    K.coll.objects.link(ob)
    ob.location = GUNS[fid]
    for k, v in dict(turret=1, slot='T', weapon='flak' if fid.startswith('F') else 'turret', arc_lo=-180., arc_hi=180., arc_deg=360.,
                     rest_yaw=aim(fid)[0], rest_pitch=aim(fid)[1],
                     turns_about='local +Z (the mount normal)', arc_frame='bearing from the bow, + to port').items():
        ob[k] = v
    return ob


def place(K, kit, row, pivots):
    # Warm shell reserves non-crest bezel names for the Vigil's weapon ports.
    zone, kind, name = row['zone'], row['kind'], row['name'].replace('_bezel_', '_recess_frame_')
    inside, turn = row['role'] == 'interior', row['role'] == 'turn'
    V = row['V'].astype(float)
    if turn:
        V -= GUNS[row['grp']]
    if zone == 'vigil_lamp':
        faces, normals, uv = row['F'], row['N'], row['UV']
        if (faces < 0).any():
            raise ValueError('Service lens needs six quad faces')
    else:
        faces, normals, uv = triangles(row)
    ob = K._obj(name, V.tolist(), faces.tolist(), zone, inside=inside, smooth=False, grp=row['grp'],
                role=row['role'], recalc_normals=False)
    me = ob.data
    ids = np.empty(len(me.loops), dtype=np.int32)
    me.loops.foreach_get('vertex_index', ids)
    if len(me.vertices) != len(V) or not np.array_equal(ids, faces.ravel()):
        raise ValueError('Mesh validation changed ' + name)
    me.uv_layers.new(name='UVMap').data.foreach_set('uv', uv.astype(np.float32).ravel())
    # Keep every structural fold explicit. Smooth only the shared normal fans.
    if hasattr(me, 'edges') and name != 'sun_crest_domed_disc':
        me.polygons.foreach_set('use_smooth', np.ones(len(faces), dtype=bool))
        edges = np.empty(len(me.edges)*2, np.int32)
        me.edges.foreach_get('vertices', edges)
        def key(a, b):
            return np.minimum(a,b).astype(np.int64)*len(V)+np.maximum(a,b)
        a, b = faces.ravel(), np.roll(faces, -1, 1).ravel()
        n, m = normals.reshape(-1,3), np.roll(normals, -1, 1).reshape(-1,3)
        order = np.argsort(key(a,b))
        if len(order) != len(me.edges)*2:
            raise ValueError('Non-manifold ' + name)
        i, j = order[::2], order[1::2]
        if not np.array_equal(a[i], b[j]) or not np.array_equal(b[i], a[j]):
            raise ValueError('Broken winding ' + name)
        cut = (np.abs(n[i]-m[j]).max(1) > .00001) | (np.abs(m[i]-n[j]).max(1) > .00001)
        me.edges.foreach_set('use_edge_sharp', np.isin(key(edges[::2],edges[1::2]),key(a[i],b[i])[cut]))
        me.update()
    if name != 'sun_crest_domed_disc':
        me.normals_split_custom_set(normals.reshape(-1, 3).tolist())
    if inside:
        ob['interior_kit'], ob['wreck_skin_ratio'] = 3, SHELL / LENGTH
        mat = me.materials[0]
        mat['interior_zone'], mat['interior_role'] = zone, INTERIOR_ROLES[zone]
        if zone == 'vigil_lamp':
            ob['dress_of'] = 'in_' + name[6:-len('_vigil_lamp')]
            nodes = mat.node_tree.nodes['Principled BSDF'].inputs
            nodes['Emission Color'].default_value = (.82, .32, .08, 1.)
            nodes['Emission Strength'].default_value = .45
        elif name.endswith('_socket_frame'):
            ob['dress_of'] = 'in_' + name[6:-13]
        elif name.startswith('in_bh_frame_'):
            # Bind each transverse arch to the closest occupied room bank.
            x, y, z = (V.max(0) + V.min(0)) * .5
            def gap(room):
                return sum(max(a-q, q-b, 0.)**2 for q, (a, b) in zip((x, y, z), room[2:]))
            ob['dress_of'] = 'in_' + min(ROOMS, key=gap)[0]
            ob['bay_member'] = 'portal'
        return ob
    ob['part_kind'] = kind
    ob['machine'] = int(kind in getattr(kit.HP, 'MACHINES', ()))
    if turn:
        ob.parent, ob['turret'] = pivots[row['grp']], 1
    elif kind == 'gun' and row['grp'] not in GUNS:
        ob['gun_fixed'], ob['turret'] = 1, 0
    if zone == 'sun_window' and hasattr(me.color_attributes, 'new'):
        import warm_shell
        from mathutils import Vector
        centres = V.reshape(3,-1,3).mean(1)
        fit = dict(p=Vector(centres[1]), u=Vector(centres[2]-centres[0]).normalized(), v=Vector((0.,0.,1.)))
        warm_shell._author_sun_window_attributes(ob, fit, [(x-.06,x+.06) for x in (-.142,0.,.142)],
                                                 -.0615,.0615,name.split('_amber')[0],False)
    return ob


def build(K):
    import bpy
    import kit
    import sys
    folder = str(DATA.parents[2] / 'kits' / 'voidsworn')
    if folder not in sys.path:
        sys.path.append(folder)
    for k, value in kit.HP.MATS.items():
        kit.MATS.setdefault(k, value)
    kit.MATS.setdefault('vigil_lamp', ((.25, .14, .05), .45))
    K.hull_sections, K.hull_rounded = HULL, False
    # Preserve the installed X/Z samples. The stock exporter still requires an
    # outward strike and adequate clearance from every fitting on the new skin.
    bpy.context.scene['r209_breach_samples'] = {
        'hp_breach_' + str(i): xy for i, xy in enumerate(
            [[0,-4], [-5,0], [-4,4], [0,0], [0,0], [0,0], [3,-2], [0,0]])}
    mount_records(K, records())
    insides(K)
    pivots = {fid: pivot(K, bpy, fid) for fid in GUNS}
    for row in payload():
        ob = place(K, kit, row, pivots)
        if row['name'] == CODE + '_hull':
            K.mass('Hull', ob, 'Forged spear', note='The pressure liner is part of the packet.')
            skin = ob.modifiers.new(name='skin', type='SOLIDIFY')
            skin.thickness, skin.offset = SHELL, -1.
            skin.use_rim, skin.use_rim_only = True, True
    K.change('Two forged jaws guard the Nova accelerator.', 'Clear the axial firing lane.')
    K.change('Four recessed reaction wells.', 'Pair the nozzles at the live offsets.')
    K.change('Seven sloped heat exchangers.', 'Keep the Sunward radiator stations.')

    def finish():
        if K._pending:
            raise ValueError('Unexpected deferred plating on evaluated geometry')
        bpy.context.view_layer.update()
        if hasattr(bpy, 'app'):
            import warm_shell
            warm_shell._apply_preview_pbr()
    K.finish = finish



