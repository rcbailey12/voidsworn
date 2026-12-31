"""V14-HYBRID 2C. Warden, built in sheet units on one continuous station grid."""
from pathlib import Path
import hashlib
import json

try:
    import numpy as np
except ImportError:
    np = None

CODE = 'voidsworn_S9O'
NAME='Warden-class frigate (Sunward Crusade), 2C'
CLASS='Frigate'
FACTION='Sunward Crusade (voidsworn)'
LENGTH=6.5
KIT='voidsworn'
GAME="data.js warden (cls 'Frigate'); length from godot/render/hull_table.gd CLS_LEN['Frigate'] = 6.5"
BEAUTY='docs/ship_pipeline/build_sheets/voidsworn_S9/concept_beauty.jpg'
CONCEPT_SHEET=dict(version=1,round='2C',before='Warden',during='Forged armor and rotary gun chapel')
INV_NOTES={}
ST=[(-2.91, 0.74, 0.262, 0.13, -0.182, -0.32), (-2.695, 0.721, 0.2135, 0.101, -0.15, -0.2955), (-2.48, 0.702, 0.165, 0.072, -0.118, -0.271), (-2.12, 0.702, 0.165, 0.072, -0.118, -0.271), (-1.86, 0.702, 0.165, 0.072, -0.118, -0.271), (-1.57, 0.702, 0.165, 0.072, -0.118, -0.271), (-1.28, 0.702, 0.165, 0.072, -0.118, -0.271), (-0.994, 0.702, 0.165, 0.072, -0.118, -0.271), (-0.885, 0.821, 0.165, 0.072, -0.118, -0.271, 0.8), (-0.415, 0.821, 0.165, 0.072, -0.118, -0.271, 0.8), (-0.28, 0.682, 0.165, 0.072, -0.118, -0.271), (0.04, 0.669, 0.165, 0.072, -0.118, -0.271), (0.34, 0.651, 0.165, 0.072, -0.118, -0.271), (0.64, 0.628, 0.165, 0.072, -0.118, -0.271), (0.94, 0.602, 0.165, 0.072, -0.118, -0.271), (1.24, 0.578, 0.165, 0.072, -0.118, -0.271), (1.5, 0.52, 0.165, 0.048, -0.107, -0.251), (1.76, 0.461, 0.152, 0.024, -0.097, -0.235), (1.98, 0.412, 0.127, 0.009, -0.081, -0.212), (2.17, 0.385, 0.127, 0.013, -0.061, -0.206), (2.31, 0.377, 0.127, 0.028, -0.056, -0.205), (2.59, 0.377, 0.127, 0.028, -0.056, -0.205), (2.795, 0.244, 0.093, 0.021, -0.042, -0.15), (2.985, 0.146, 0.062, 0.018, -0.033, -0.098), (3.13, 0.076, 0.031, 0.008, -0.031, -0.067), (3.21, 0.032, 0.008, -0.003, -0.027, -0.041), (3.25, 0.0145, -0.008, -0.012, -0.022, -0.028)]
HULL=[(r[0],r[1],r[1],r[5],r[2],0.,0.) for r in reversed(ST)]
SHELL=.06
DATA = Path(__file__).resolve().parent / 'v14_hybrid'
HYBRID_FILES=('v14_hybrid/V14_23_contract.json', 'v14_hybrid/hull.npz', 'v14_hybrid/armor.npz', 'v14_hybrid/mounts.npz', 'v14_hybrid/weapons.npz', 'v14_hybrid/interior.npz')
TRIANGLES=int('695482')
GUNS={'F1': [-0.649999994, 0.62207724, 0.204000013], 'F2': [-0.649999994, -0.62207724, 0.204000013]}
INTERIOR_ROLES = dict(deck='deck', frame='frame', armour='frame', core='core', engroom='machinery',
                      machinery='machinery', magazine='machinery', hold='wall', crew='wall', bridge='wall', vigil_lamp='wall')


def records():
    raw = (DATA / 'V14_23_contract.json').read_bytes()
    if hashlib.sha256(raw).hexdigest() != '359e06c58e9b505da01ec886c8dfd2f485ef5926b2b32e9ec91168f0d2b57fb7':
        raise ValueError('Warden contract differs')
    return json.loads(raw)


def _smooth_normals(verts, faces, n, area2, cos_thresh=0.883):
    """Smooth corner normals across curved walls (< 28 deg dihedral) while keeping sharp folds crisp."""
    nq = len(faces)
    out = np.repeat(n[:, None, :], 4, axis=1)
    if nq < 12:
        return out
    quad = faces[:, 3] >= 0
    # Build (vertex, face) pairs across all face corners.
    f_tri = np.repeat(np.arange(nq), 3)
    v_tri = faces[:, :3].ravel()
    if quad.any():
        q_idx = np.flatnonzero(quad)
        f_ids = np.concatenate([f_tri, q_idx])
        v_ids = np.concatenate([v_tri, faces[q_idx, 3]])
    else:
        f_ids, v_ids = f_tri, v_tri
    order = np.argsort(v_ids, kind='mergesort')
    vs, fs = v_ids[order], f_ids[order]
    starts = np.flatnonzero(np.concatenate(([True], vs[1:] != vs[:-1])))
    ends = np.concatenate((starts[1:], [len(vs)]))
    # Quick scan: only smooth vertices that actually sit on a curved wall (0.883 <= dot < 0.99995).
    wn = n * area2[:, None]
    for s, e in zip(starts, ends):
        if e - s < 2:
            continue
        fl = fs[s:e]
        nf = n[fl]
        dots = nf @ nf.T
        if not np.any((dots >= cos_thresh) & (dots < 0.99995)):
            continue
        vi = vs[s]
        mask = dots >= cos_thresh
        acc = mask @ wn[fl]
        norms = np.linalg.norm(acc, axis=1, keepdims=True)
        acc = np.where(norms > 1e-12, acc / np.maximum(norms, 1e-12), nf)
        for fi, nv_i in zip(fl, acc):
            row_f = faces[fi]
            for ck in range(4 if row_f[3] >= 0 else 3):
                if row_f[ck] == vi:
                    out[fi, ck] = nv_i
    return out


def payload():
    """Every packed mesh as a dict: names, paint zone, points, quads (-1 closes a triangle), corner normals and UVs."""
    if np is None:
        raise ModuleNotFoundError("No module named 'numpy'")
    rows = []
    for chunk in records()['chunks']:
        name, want = chunk['file'], chunk['sha256']
        path = DATA / name
        if hashlib.sha256(path.read_bytes()).hexdigest() != want:
            raise ValueError('V14 payload hash mismatch for ' + path.name)
        with np.load(path, allow_pickle=False) as data:
            f = {k: data[k] for k in data.files}
        v = q = 0
        for i, (nv, nq) in enumerate(f['count'].tolist()):
            row = {k: str(f[k][i]) for k in ('name','zone','grp','role','kind')}
            verts, faces = f['V'][v:v+nv], f['F'][q:q+nq]
            xyz = verts[faces[:,:3]].astype(float)
            n = np.cross(xyz[:,1]-xyz[:,0],xyz[:,2]-xyz[:,0])
            area2 = np.linalg.norm(n,axis=1)
            n /= area2[:,None]
            # Smooth corner normals on curved cylindrical hardware, flat on hull/armor/windows/interior.
            if (row['role'] != 'interior' and row['name'] != CODE + '_hull'
                    and row['zone'] not in ('sun_window', 'vigil_lamp')):
                cn = _smooth_normals(verts, faces, n, area2)
            else:
                cn = np.repeat(n[:,None,:],4,axis=1)
            # World-space projection onto the dominant plane for MikkTSpace tangents.
            uv = np.empty((nq,4,2),np.float32)
            if row['zone']=='vigil_lamp':
                uv[:]=[(0,0),(1,0),(1,1),(0,1)]
            else:
                dominant=np.argmax(abs(n),axis=1)
                for k in range(2):
                    uv[:,:3,k]=np.take_along_axis(xyz,((dominant+1+k)%3)[:,None,None],axis=2)[:,:,0]
                uv[:,3]=0
                if row['role']=='interior':
                    uv /= .055 * LENGTH
            rows.append(dict(row,V=verts,F=faces,N=cn,UV=uv))
            v += nv
            q += nq
    if sum(len(r['F']) + int((r['F'][:, 3] >= 0).sum()) for r in rows) != TRIANGLES:
        raise ValueError('V14 triangle count differs')
    return rows


def triangles(row):
    """The audited 0-2 diagonal: vertex ids, corner normals and corner UVs of every triangle."""
    F, quad = row['F'], row['F'][:, 3] >= 0
    face = np.concatenate([np.arange(len(F)), np.flatnonzero(quad)])
    corner = np.concatenate([np.tile([0, 1, 2], (len(F), 1)), np.tile([0, 2, 3], (int(quad.sum()), 1))])
    order = np.argsort(face, kind='stable')
    face, corner = face[order, None], corner[order]
    return F[face, corner].astype(np.int32), row['N'][face, corner], row['UV'][face, corner]


ROOMS=(('repeater_magazine', 'magazine', (1.5, 2.55), (-0.129, 0.129), (-0.04, 0.104)), ('bow_stores', 'hold', (1.5, 2.3), (-0.127, 0.127), (-0.17, -0.08)), ('crew_fwd', 'crew', (0.1, 1.15), (-0.31, 0.31), (0.04, 0.144)), ('galleries', 'gallery', (-0.3, 1.15), (-0.41, 0.41), (-0.07, 0)), ('command', 'bridge', (-1.0, -0.45), (-0.3, 0.3), (0.04, 0.145)), ('flak_magazine', 'magazine', (-1.0, -0.4), (-0.438, 0.438), (-0.07, 0)), ('reactor', 'core', (-2.25, -1.3), (-0.4, 0.4), (-0.07, 0.15)), ('engine_room', 'engroom', (-2.85, -2.62), (-0.414, 0.414), (-0.12, 0.12)))


def mount_records(K, data):
    units = data['sheet_units_per_ship_length']
    scene = data['scene_extras']
    hp = json.loads(scene['r209_hp'])
    def scaled(point):
        return tuple(v*units for v in point)
    for fid in ('A1','F1','F2'):
        group = [m for m in hp['muzzles'] if m['socket']==fid]
        muzzles = [scaled(m['tip']) for m in group]
        fixed = fid=='A1'
        ring = (2.385,0.,.23325) if fixed else GUNS[fid]
        pitch = 0. if fixed else 12.
        yaw = 0. if fixed else (25. if fid=='F1' else -25.)
        slot = 'F' if fixed else 'T'
        K.features.append(dict(id=fid, kind='gun', what='Three bore rotary' if fixed else 'Twin flak',
                               count=len(muzzles),pos=ring,aim=(yaw,pitch),slot=slot,weapon='autocannon' if fixed else 'flak',
                               src='designed',note='Live muzzle axes',muzzle=muzzles,normal=(0.,0.,1.),inv=['guns']))
        K.fitdata.append(dict(id=fid,kind='gun',slot=slot,mount='casemate' if fixed else 'turret',
                              ring=ring,up=(0.,0.,1.),pivot=ring if fixed else (ring[0],ring[1],ring[2]+.106),
                              rest_yaw=yaw,rest_pitch=pitch,reach=.348 if fixed else .246,
                              band=(-10,0,10,20),muzzles=muzzles,cal=.018 if fixed else .022,
                              hous_r=.073 if fixed else .125,aim=tuple(group[0]['aim']),bore=group[0]['radius']*units))
        K.built.append(dict(id=fid,kind='gun',type='gun',inv=['guns'],shaped=True,detailed=True,
                            subs=['bore','jacket','mantlet','muzzle','ring','barrel']))
    for e in hp['engines']:
        fid, exit_, radius = e['name'], scaled(e['pos']), e['radius'] * units
        K.features.append(dict(id=fid, kind='engine', what='Caged bell', count=1, pos=exit_, aim=(180., 0.),
                               src='designed', note='Forged cage under a folded hood.', exit=exit_, radius=radius,
                               inv=['engines']))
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
    B1,B2,B5,PEEL,reach=1.3,-2.5,-.2,-.14,1.5
    SPINE_X,SPINE_TOP=(-.52,-2.42),.36
    K.break_line('B-1', B1, 'the spearhead tears from the hull at its root, the casemate and its magazine going with it',
                 path=[(B1, reach), (B1, 0.4), (1.34, 0.15), (1.26, -0.1), (1.33, -0.35), (B1, -reach)])
    K.break_line('B-2', B2, 'the drive section tears from the reactor section, behind the radiator bank',
                 path=[(B2, reach), (-2.47, 0.4), (-2.53, 0.12), (-2.48, -0.15), (-2.54, -0.4), (B2, -reach)])
    K.break_line('B-5', B5, 'the reactor section tears from the crew section midships, behind the galleries and ahead of the flak tubs and the spine block',
                 path=[(B5, reach), (B5, 0.45), (-0.16, 0.18), (-0.24, -0.08), (-0.17, -0.38), (B5, -reach)])
    K.break_line('B-3', 0.0, 'lengthwise along the band: the belly tears away below the galleries, from the spearhead root back to the midships break',
                 path=[(1.15, PEEL), (0.7, PEEL + 0.01), (0.3, PEEL - 0.01), (-0.15, PEEL)], kind='long')
    K.break_line('B-4', -1.6, 'the radiator bank snaps off as one piece, the spine block tearing along its root',
                 path=[(SPINE_X[0] - 0.02, SPINE_TOP - 0.1), (-1.1, SPINE_TOP - 0.11), (-1.8, SPINE_TOP - 0.1), (SPINE_X[1] + 0.02, SPINE_TOP - 0.11)], kind='long')

def pivot(K, bpy, fid):
    ob = bpy.data.objects.new(fid + '_turret', None)
    K.coll.objects.link(ob)
    ob.location = GUNS[fid]
    for k, v in dict(turret=1, slot='T', weapon='flak', arc_lo=-180., arc_hi=180., arc_deg=360.,
                     rest_yaw=25. if fid == 'F1' else -25., rest_pitch=12.,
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
    elif row['grp']=='A1':
        ob['gun_fixed'], ob['turret'] = 1, 0
    if zone == 'sun_window' and hasattr(me.color_attributes, 'new'):
        import warm_shell
        from mathutils import Vector
        centres = V.reshape(3,-1,3).mean(1)
        fit = dict(p=Vector(centres[1]), u=Vector(centres[2]-centres[0]).normalized(), v=Vector((0.,0.,1.)))
        warm_shell._author_sun_window_attributes(ob, fit, [(x-.029,x+.029) for x in (-.072,0.,.072)],
                                                 -.034,.034,name.split('_amber')[0],False)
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
    mount_records(K, records())
    insides(K)
    pivots = {fid:pivot(K,bpy,fid) for fid in GUNS}
    for row in payload():
        ob=place(K,kit,row,pivots)
        if row['name']==CODE+'_hull':
            K.mass('Hull',ob,'Forged Warden',note='One station grid supporting all armor courses.')
            skin=ob.modifiers.new(name='skin',type='SOLIDIFY')
            skin.thickness,skin.offset=SHELL,-1.
            skin.use_rim,skin.use_rim_only=True,True
    K.change('Forged rotary gun chapel with three open bores.', 'Live autocannon socket A1.')
    K.change('Recessed verniers replace external pods.', 'One dedicated plate cell per manifold.')
    K.change('Three sloped radiator fins.', 'Sunward heat vanes with blunt armored caps.')

    def finish():
        if K._pending:
            raise ValueError('Unexpected deferred plating')
        bpy.context.view_layer.update()
        if hasattr(bpy,'app'):
            import warm_shell
            warm_shell._apply_preview_pbr()
    K.finish=finish
