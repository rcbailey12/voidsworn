"""D9-HYBRID 5C. Frozen surfaces, Eclipse paint routing and live kit records."""
import hashlib
import json
from pathlib import Path

CODE = 'deathless_E13'
NAME = 'Eclipse Scythe (D9-HYBRID 5C)'
FACTION = 'Eclipse (deathless)'
CLASS = 'Frigate'
LENGTH = 6.5
GAME = "data.js d_scythe (cls 'Frigate'); length from godot/render/hull_table.gd CLS_LEN['Frigate'] = 6.5 (drawn x SHIP_K 1.6 = 10.4 on the board)"
BEAUTY = 'contrib/muse/design/class_family_deathless_2026_11/deathless_E13_mote.jpg'
KIT = 'eclipse'
CONCEPT_SHEET = 'contrib/muse/design/class_family_deathless_2026_11/deathless_E13_mote_sheet.jpg'
# the sheet's true views (x0, y0, x1, y1): the plan on the left and the side view in the middle, both BOW ON THE LEFT
CONCEPT_VIEWS = dict(top=dict(box=(28, 420, 650, 870), largest=True, flip=False), side=dict(box=(700, 560, 1365, 725), largest=True, flip=False))
CROPS = [('bow (the plate tips and the nose)', (120, 560, 1020, 1160)), ('midships (the core gap and the crest plate)', (520, 300, 1260, 1000)),
         ('stern (the plates\' roots, the gun and the engine ring)', (900, 120, 1500, 940))]
HULL = [
    (3.25, 0.03, 0.03, -0.04, 0.02, 0.0, 0.0),
    (2.95, 0.15, 0.15, -0.1, 0.08, 0.05, 0.04),
    (2.6, 0.24, 0.24, -0.15, 0.12, 0.07, 0.06),
    (2.0, 0.32, 0.32, -0.2, 0.17, 0.09, 0.07),
    (1.2, 0.38, 0.38, -0.24, 0.21, 0.11, 0.09),
    (0.3, 0.4, 0.4, -0.26, 0.23, 0.12, 0.1),
    (-0.3, 0.33, 0.33, -0.22, 0.19, 0.1, 0.08),
    (-0.615, 0.15, 0.15, -0.13, 0.13, 0.04, 0.04),   # seated in the core's fore hub collar, clear of its gimbal
]

SHEET = dict(version=5, round='D9-HYBRID 5C', date='2026-12-30', blend='Eclipse Spear',
             before='Fan frigate', during='Recessed ports and four hollow ground blades share the stern.')
SHELL = .06
DATA = Path(__file__).with_name('d9_hybrid')
HYBRID_FILES = (
    'd9_hybrid/battery.npz',
    'd9_hybrid/dart.npz',
    'd9_hybrid/reactor.npz',
    'd9_hybrid/rooms.npz',
    'd9_hybrid/scythes.npz',
    'd9_hybrid/sentinel.npz',
    'd9_hybrid/stern.npz',
    'd9_hybrid/D9_23_contract.json',
    'd9_hybrid/d_scythe_s_contract.json',
    'd9_hybrid/exact_frames.py',
)
ZONE = dict(rib='shade2', shade_part='shade', glass='lens', drive='corona', drive_case='gunv', wall='archive')
INV_NOTES = {}


def payload(c):
    import numpy as np
    total = 0
    for packet in c['packets']:
        f = DATA / packet['file']
        if f.stat().st_size > 2000000 or hashlib.sha256(f.read_bytes()).hexdigest() != packet['sha256']:
            raise ValueError('E13 packet mismatch ' + f.name)
        with np.load(f, allow_pickle=False) as archive:
            a = dict(archive)
        v = j = e = 0
        for key, (nv, nf, ne) in zip(a['meta'], a['count']):
            name, zone, group, inside = map(str, key)
            faces = a['F'][j:j+nf]
            total += len(faces) + int((faces[:, 3] >= 0).sum())
            yield (name, zone, group, inside == 'True', a['V'][v:v+nv], faces,
                   a['UV'][j:j+nf], a['N'][j:j+nf], a['E'][e:e+ne].astype('int64'))
            v, j, e = v+nv, j+nf, e+ne
        if (v, j, e) != (len(a['V']), len(a['F']), len(a['E'])):
            raise ValueError('Unclaimed packet tail ' + f.name)
    if total != c['total'] or total < 155000:
        raise ValueError('E13 incomplete geometry')


def route(name, group, inside):
    if inside:
        return 'hull', 'interior', ''
    if group != 'hull':
        return group, 'turn', 'gun'
    if name.startswith('seat_'):
        return name.split('_')[1], 'mount', 'gun'
    tag = name.split('_')[0]
    if tag == 'E1':
        return tag, 'mount', 'engine'
    if tag in ('Q1p','Q1s','Q2p','Q2s','Q3p','Q3s'):
        return tag.replace('Q3', 'Q1'), 'mount', 'thruster'
    if tag == 'C1':
        return tag, 'reactor' if name == 'C1_reactor' else 'body', 'core'
    # The full length shade, root sleeve and the long cowl are tearable hull.
    return 'hull', 'hull', ''


def material(kit, zone, inside):
    if not inside:
        return kit.mat(zone)
    import interior_trim as trim
    look = trim.faction_interior('eclipse')
    role = trim.role_of(zone)
    rgb = look['roles'][role]
    kit.MATS.setdefault(zone, (tuple(rgb), 0))
    mat = kit.mat(zone)
    mat['interior_zone'], mat['interior_role'] = zone, role
    bs = mat.node_tree.nodes['Principled BSDF'].inputs
    bs['Base Color'].default_value = (*rgb, 1.)
    bs['Metallic'].default_value = .52
    bs['Roughness'].default_value = look['skin']['roughness']
    if zone == 'violet_bus':
        bs['Emission Color'].default_value = (*look['cut']['light'], 1.)
        bs['Emission Strength'].default_value = trim.SERVICE_STRENGTH
    return mat


def install(K, pivots, row):
    import bpy, kit
    import numpy as np
    name, raw, grp, inside, v, f, uv, normals, sharp = row
    group, role, kind = route(name, grp, inside)
    zone = ZONE.get(raw,raw)
    label = CODE + '_hull' if name == 'dart_upper' else 'E13_' + name + '_' + raw
    if role == 'turn':
        pivot = pivots[group]
        inv = np.array([list(r) for r in pivot.matrix_world.inverted()])
        v = v @ inv[:3,:3].T + inv[:3,3]
        normals = normals @ inv[:3,:3].T
    mesh = bpy.data.meshes.new(label)
    mesh.from_pydata(v.tolist(), [], [r if r[-1] >= 0 else r[:3] for r in f.tolist()])
    if mesh.validate(verbose=False):
        raise ValueError('E13 mesh needed repair ' + label)
    mesh.update()
    mesh.polygons.foreach_set('use_smooth', [True]*len(f))
    mesh.uv_layers.new(name='UVMap').data.foreach_set('uv', uv[f>=0].astype('f').ravel())
    e = np.empty(2*len(mesh.edges), dtype='i')
    mesh.edges.foreach_get('vertices', e)
    a, b = np.sort(e.reshape(-1,2).astype('int64'), axis=1).T
    hard = np.isin(a*len(v)+b, sharp[:,0]*len(v)+sharp[:,1])
    if hard.sum() != len(sharp):
        raise ValueError('E13 lost creases ' + label)
    mesh.edges.foreach_set('use_edge_sharp', hard.tolist())
    mesh.normals_split_custom_set(normals[f>=0].tolist())
    mesh.materials.append(material(kit, zone, inside))
    obj = bpy.data.objects.new(label, mesh)
    (K.cin if inside else K.coll).objects.link(obj)
    obj['part_kind'], obj['machine'] = kind, int(kind in kit.HP.MACHINES)
    obj['grp'], obj['role'], obj['inside'], obj['zone'] = group, role, inside, zone
    if inside:
        obj['interior_kit'], obj['wreck_skin_ratio'] = 3, SHELL/LENGTH
        if name.startswith('in_switch_'):
            obj['bay_member'], obj['dress_of'] = name.split('_')[-1], 'in_capacitors'
    if zone in ('corona', 'lens', 'ecore'):
        obj['emissive_zone'] = zone
        obj['core_gain' if zone == 'ecore' else 'corona_gain'] = .58
    if role == 'turn':
        obj.parent, obj['turret'] = pivot, 1
    if name in ('dart_upper','dart_lower','citadel','nose') or name.startswith('blade_') and name.endswith('_body'):
        K.mass(name, obj, zone, src='designed')
    if name == 'dart_upper':
        # The liner is modeled. A closed hull has no open rim to duplicate.
        skin = obj.modifiers.new('skin', 'SOLIDIFY')
        skin.thickness, skin.offset = SHELL, -1.0
        skin.use_rim = skin.use_rim_only = True


def fitting_records(K,c):
    import bpy
    import numpy as np
    from mathutils import Matrix
    scale = c['work_units_per_ship_length']/4
    pivots = {}
    for node in c['nodes']:
        m = np.array(node['matrix'])
        e, name = node['extras'], node['name']
        kind, p = e['kind'], tuple((m[:3,3]/4).tolist())
        if kind == 'turret':
            tag, wk, pitch = e['id'], e['weapon'], e['rest_pitch']
            up = 1 if tag == 'T1' else -1
            pv = bpy.data.objects.new(tag+'_turret', None)
            K.coll.objects.link(pv)
            # Blender local X points forward. export7 turns X into the glTF turret basis.
            pv.matrix_world = Matrix(((1,0,0,p[0]),(0,up,0,p[1]),(0,0,up,p[2]),(0,0,0,1)))
            for key,value in dict(turret=1,slot='T',weapon=wk,arc_lo=-180.,arc_hi=180.,arc_deg=360.,
                                  rest_yaw=0.,rest_pitch=pitch,turns_about='local +Z (the mount normal)',
                                  arc_frame='bearing from the bow, + to port (core.js inArc)').items():
                pv[key] = value
            pivots[tag] = pv
            bores = [x for x in c['nodes'] if x['extras'].get('kind')=='gun' and x['extras']['socket']==tag]
            muzzles = [tuple((np.array(x['matrix'])[:3,3]/4).tolist()) for x in bores]
            bore = bores[0]['extras']['radius']*scale
            aim = tuple(np.array(bores[0]['matrix'])[:3,1].tolist())
            normal, inv = (0.,0.,float(up)), ['main_gun' if up>0 else 'sentinel_spire']
            reach = max(float(np.linalg.norm(np.subtract(q,p))) for q in muzzles)
            K.features.append(dict(id=tag,kind='gun',what='twin turret',count=2,pos=p,aim=(0.,pitch),
                                   weapon=wk,slot='T',normal=normal,muzzle=muzzles,inv=inv,src='designed',note=''))
            K.fitdata.append(dict(id=tag,kind='gun',slot='T',ring=p,up=normal,pivot=p,rest_pitch=pitch,
                                  mount='turret' if up>0 else 'belly turret',rest_yaw=0.,reach=reach,
                                  band=(0,10,20,30),muzzles=muzzles,cal=bore*3.1,hous_r=reach,aim=aim,bore=bore))
            K.built.append(dict(id=tag,kind='gun',type='spire' if tag=='G1' else 'nullcannon',inv=inv,shaped=True,detailed=True,
                                subs=['barrel','mantlet','journal','cheek','ring','bore']))
        elif kind == 'engine':
            dims = {k:e[k]*scale for k in ('width','height','radius','recess','inner_r')}
            K.features.append(dict(id='E1',kind='engine',what='eclipse ring',pos=p,exit=p,aim=(180.,0.),
                                   count=1,src='designed',inv=['engine'],note='',shape=e['shape'],aspect=e['aspect'],**dims))
            K.fitdata.append(dict(id='E1',kind='engine',cones=[dict(apex=p,dir=(-1,0,0),r0=dims['radius'],
                                                                     half=12.,length=5*dims['radius'])]))
            K.built.append(dict(id='E1',kind='engine',type='engine',inv=['engine'],shaped=True,detailed=True,
                                subs=['bell','lining','throat','housing','collar']))
        elif kind == 'rcs':
            def vector(q):
                return m[:3,:3] @ np.array([q[0],-q[2],q[1]])
            mouths = [(vector(q)*scale+p).tolist() for q in e['mouths']]
            direction = vector(e['mouth_dir']).tolist()
            K.point('rcs',name,p,side=e['side'],mouths=mouths,mouth_dir=direction,radius=e['radius']*scale)
            tag = ('Q1p','Q2p','Q1s','Q2s')[int(name[-1])]
            K.features.append(dict(id=tag,kind='thruster',what='recessed louvers',count=3,pos=p,mouths=mouths,
                                   mouth_dir=direction,bore_radius=e['radius']*scale,src='designed',note=''))
            K.built.append(dict(id=tag,kind='thruster',type='thruster',inv=['nose_thrusters' if tag[1]=='1' else 'stern_thrusters'],
                                shaped=True,detailed=True,subs=['recess','vane','light']))
        elif kind in ('board','breach','core'):
            K.point(kind,name,p,side=e.get('side',''),section=e.get('section',''))
    bpy.context.view_layer.update()
    return pivots


def build(K):
    import bpy,kit
    from eclipse import identity
    code = 'd_scythe_s' if K.variant else 'D9_23'
    c = json.loads((DATA/(code+'_contract.json')).read_bytes())
    if (K.game_ship or 'd_scythe') != c['game_ship']:
        raise ValueError('E13 loadout')
    identity.ensure_materials()
    K.hull_sections = HULL
    K.hull_rounded = False
    K.open_room_boxes = []
    for name,(lo,hi) in c['rooms'].items():
        zone = dict(dark_decks='darkdeck',archive_vault='archive',magazine='magazine',
                    engine_room='engroom',core='ecore').get(name,'machinery')
        K.inside.append(dict(kind='space',name=name,mat=zone,x=(lo[0],hi[0]),y=(lo[1],hi[1]),
                             z=(lo[2],hi[2]),note='Open Eclipse interior'))
        K.open_room_boxes.append(dict(name=name,kind=zone,lo=lo,hi=hi))
    for x in (2.18,1.47,.65,-.12,-1.70,-2.10,-2.32):
        K.inside.append(dict(kind='bulkhead',name='frame_%g'%x,x=x))
    K.inside.append(dict(kind='deck',name='main',z=-.025,x=(-.525,2.2625)))
    K.inside.append(dict(kind='deck',name='block',z=.06,x=(-2.405,-1.43)))
    K.armour('shade plates',.09,'Hollow ground edge')
    K.armour('dart',SHELL,'Faceted pressure shell')
    K.armour('stern block',.12,'One return around the drive')
    seam = c['root_extras']['voidsworn_destruct']['seams'][0]
    k = c['work_units_per_ship_length']/4
    K.break_line('B-1',seam['p'][0]*k,'The gyro opens and the four blades tear through their ribs.',
                 path=[(x*k,-z*k) for x,z in seam['path']])
    pivots = fitting_records(K,c)
    for row in payload(c):
        install(K,pivots,row)
    K.change('D9-HYBRID 5C','Spear dart, four swept blades, armored bearing seats and one open Phase Fold cage.')
    K.colour('Obsidian shades',3.25,-3.25,'Eclipse shield courses and turret apron')
    K.colour('Violet corona',3.1,-3.25,'Recessed, independently painted channels')
    K.own_surface_finish = K.interior_kit_off = True
    def finish():
        if K._pending:
            raise ValueError('A deferred kit surface would cut the completed E13')
        bpy.context.view_layer.update()
    K.finish = finish


def build_sentinel(K):
    if not any(f['id']=='G1' for f in K.fitdata):
        raise ValueError('Sentinel requires its ventral null spire')
    K.change('Sentinel','Adds the G1 battery on the shared keel socket.')


VARIANTS = {'d_scythe_s':build_sentinel}
