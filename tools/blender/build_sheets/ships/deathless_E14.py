"""Eclipse Jackal. One shared annulus and drive, with a deck seal or an Archive Guard mount."""
import hashlib
import json
from pathlib import Path

CODE = 'deathless_E14'
NAME = 'Eclipse Jackal 5C'
FACTION = 'Eclipse (deathless)'
CLASS = 'Destroyer'
LENGTH = 9.5
GAME = "data.js d_jackal (cls 'Destroyer'); length from godot/render/hull_table.gd CLS_LEN['Destroyer'] = 9.5 (drawn x SHIP_K 1.6 = 15.2 on the board)"
BEAUTY = 'contrib/muse/design/class_family_deathless_2026_11/deathless_E14_flare.jpg'
KIT = 'eclipse'
CONCEPT_SHEET = 'contrib/muse/design/class_family_deathless_2026_11/deathless_E14_flare_sheet.jpg'
# the sheet's middle view draws the ring upright and edge-on from the beam, as built here, so its height now compares; its left
# view draws the ring face-on with the spar across it (a plan of a flat ring), kept as the plan crop for the length only
CONCEPT_VIEWS = dict(top=dict(box=(28, 255, 795, 1010), largest=False, flip=False), side=dict(box=(815, 255, 1115, 1010), largest=False, flip=False))
CROPS = [('bow (the ring, the lance\'s muzzle at its centre)', (60, 420, 1000, 1180)), ('midships (the core in its cage, the spar)', (100, 60, 1120, 1000)),
         ('stern (the spar, the dorsal housing and the engine ring)', (950, 220, 1800, 760))]
HULL = [
    (1.47, 0.22, 0.22, -0.2, 0.2, 0.06, 0.06),      # seated in the core's aft hub collar, clear of its gimbal
    (1.25, 0.4, 0.4, -0.38, 0.4, 0.15, 0.13),
    (1.05, 0.5, 0.5, -0.46, 0.5, 0.2, 0.17),             # the first step
    (-0.9, 0.5, 0.5, -0.46, 0.5, 0.2, 0.17),
    (-1.0, 0.56, 0.56, -0.5, 0.54, 0.21, 0.18),          # the second step
    (-2.25, 0.56, 0.56, -0.5, 0.54, 0.21, 0.18),
    (-2.4, 0.68, 0.68, -0.6, 0.66, 0.24, 0.2),           # the stern block
    (-3.5, 0.72, 0.72, -0.64, 0.7, 0.25, 0.21),
    (-3.62, 0.62, 0.62, -0.56, 0.6, 0.22, 0.18),
]

SHEET = dict(version=5, round='D20-HYBRID 5C', date='2026-12-30', blend='Jackal',
             before='Upright annulus', during='Razor rails, open core, recessed ports and broken return halo')
WORK = 2.7423619796396535
SHELL = .06
DATA = Path(__file__).with_name('d20_hybrid')
HYBRID_FILES = (
    'd20_hybrid/citadel.npz',
    'd20_hybrid/cover.npz',
    'd20_hybrid/decks.npz',
    'd20_hybrid/drive.npz',
    'd20_hybrid/focus_c.npz',
    'd20_hybrid/focus_p.npz',
    'd20_hybrid/focus_rim.npz',
    'd20_hybrid/focus_s.npz',
    'd20_hybrid/guard.npz',
    'd20_hybrid/lance.npz',
    'd20_hybrid/ports.npz',
    'd20_hybrid/reactor.npz',
    'd20_hybrid/ring_rooms.npz',
    'd20_hybrid/rooms.npz',
    'd20_hybrid/spar.npz',
    'd20_hybrid/D20_23_contract.json',
    'd20_hybrid/d_jackal_h_contract.json',
    'd20_hybrid/exact_frames.py',
)
ZONE = dict(rib='shade2', shade_part='shade', glass='lens', drive='corona', drive_case='gunv', wall='archive')
INV_NOTES = {}


def payload(c):
    import numpy as np
    total = 0
    for packet in c['packets']:
        f = DATA / packet['file']
        if f.stat().st_size > 2000000 or hashlib.sha256(f.read_bytes()).hexdigest() != packet['sha256']:
            raise ValueError('E14 packet mismatch ' + f.name)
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
        raise ValueError('E14 incomplete geometry')


def route(name, group, inside):
    if inside:
        return 'hull', 'interior', ''
    if group != 'hull':
        return group, 'turn', 'gun'
    if name.startswith('seat_'):
        return name.split('_')[1], 'mount', 'gun'
    tag = name.split('_')[0]
    if tag == 'L1':
        return tag, 'body', 'spinal'
    if tag == 'TP1':
        return tag, 'body', 'bow_launcher'
    if tag == 'E1':
        return tag, 'mount', 'engine'
    if tag in ('Q1p','Q1s','Q2p','Q2s','Q3p','Q3s'):
        return tag.replace('Q3', 'Q1'), 'mount', 'thruster'
    if tag == 'C1':
        return tag, 'reactor' if name == 'C1_reactor' else 'body', 'core'
    # The annulus and its spokes are tearable hull.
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
    label = CODE + '_hull' if name == 'spar_upper' else 'E14_' + name + '_' + raw
    if role == 'turn':
        pivot = pivots[group]
        inv = np.array([list(r) for r in pivot.matrix_world.inverted()])
        v = v @ inv[:3,:3].T + inv[:3,3]
        normals = normals @ inv[:3,:3].T
    mesh = bpy.data.meshes.new(label)
    mesh.from_pydata(v.tolist(), [], [r if r[-1] >= 0 else r[:3] for r in f.tolist()])
    if mesh.validate(verbose=False):
        raise ValueError('E14 mesh needed repair ' + label)
    mesh.update()
    mesh.polygons.foreach_set('use_smooth', [True]*len(f))
    mesh.uv_layers.new(name='UVMap').data.foreach_set('uv', uv[f>=0].astype('f').ravel())
    e = np.empty(2*len(mesh.edges), dtype='i')
    mesh.edges.foreach_get('vertices', e)
    a, b = np.sort(e.reshape(-1,2).astype('int64'), axis=1).T
    hard = np.isin(a*len(v)+b, sharp[:,0]*len(v)+sharp[:,1])
    if hard.sum() != len(sharp):
        raise ValueError('E14 lost creases ' + label)
    mesh.edges.foreach_set('use_edge_sharp', hard.tolist())
    mesh.normals_split_custom_set(normals[f>=0].tolist())
    mesh.materials.append(material(kit, zone, inside))
    obj = bpy.data.objects.new(label, mesh)
    (K.cin if inside else K.coll).objects.link(obj)
    obj['part_kind'], obj['machine'] = kind, int(kind in kit.HP.MACHINES)
    obj['grp'], obj['role'], obj['inside'], obj['zone'] = group, role, inside, zone
    if kind in ('spinal','bow_launcher'):
        obj['gun_fixed'], obj['turret'] = 1, 0
    if inside:
        obj['interior_kit'], obj['wreck_skin_ratio'] = 3, SHELL/LENGTH
        if name.startswith('in_switch_'):
            obj['bay_member'], obj['dress_of'] = name.split('_')[-1], 'in_capacitor_bank'
    if zone in ('corona', 'lens', 'ecore'):
        obj['emissive_zone'] = zone
        obj['core_gain' if zone == 'ecore' else 'corona_gain'] = .58
    if role == 'turn':
        obj.parent, obj['turret'] = pivot, 1
    if name in ('spar_upper','spar_lower','citadel','heart') or name.startswith('ring_shade_') and raw=='shade':
        K.mass(name, obj, zone, src='designed')
    if name == 'spar_upper':
        # The liner is modeled. A closed hull has no open rim to duplicate.
        skin = obj.modifiers.new('skin', 'SOLIDIFY')
        skin.thickness, skin.offset = SHELL, -1.0
        skin.use_rim = skin.use_rim_only = True


def fitting_records(K,c):
    import bpy
    import numpy as np
    from mathutils import Matrix
    scale = c['work_units_per_ship_length']/WORK
    pivots = {}
    for tag,wk,kind,typ in (('L1','nlance','gun','nullcannon'),('TP1','torp','launcher','bow_launcher')):
        bores=[n for n in c['nodes'] if n['extras'].get('socket')==tag]
        muzzle=[tuple(np.array(b['matrix'])[:3,3]/WORK) for b in bores]
        f=tuple(np.array(bores[0]['matrix'])[:3,1])
        rad=bores[0]['extras']['radius']*scale
        root=(3.30,0.,0.) if tag=='L1' else (2.86,0.,float(muzzle[0][2]))
        lanes=[dict(apex=pt,dir=f,u=(0,1,0),w=(0,0,1),hu=rad+.04,hw=rad+.04,
                    half=3.,length=LENGTH*.8,what='firing lane') for pt in muzzle]
        record=dict(id=tag,kind=kind,slot='F',lanes=lanes)
        if tag=='L1':
            record.update(pivot=root,up=(0,0,1),mount='spinal',ring=root,rest_yaw=0.,
                          reach=muzzle[0][0]-root[0],band=(-10,0,10,20),muzzles=muzzle,
                          cal=.55,hous_r=.55,rest_pitch=0.,aim=f,bore=rad)
        else:
            record.update(apertures=[dict(pos=pt,dir=f,r=rad,length=LENGTH*.8,cone=4.,what='launch tube') for pt in muzzle])
        K.fitdata.append(record)
        K.features.append(dict(id=tag,kind=kind,what=typ,count=len(muzzle),pos=root,aim=(0.,0.),
                               slot='F',weapon=wk,src='designed',note='',muzzle=muzzle,normal=f,fixed=True,inv=['gun_heart']))
        K.built.append(dict(id=tag,kind=kind,type=typ,inv=['gun_heart'],shaped=True,detailed=True,
                            subs=['housing','rail','bore','collar','aperture']))

    for node in c['nodes']:
        m = np.array(node['matrix'])
        e, name = node['extras'], node['name']
        kind, p = e['kind'], tuple((m[:3,3]/WORK).tolist())
        if kind == 'turret':
            tag, wk, pitch = e['id'], e['weapon'], e['rest_pitch']
            up = 1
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
            muzzles = [tuple((np.array(x['matrix'])[:3,3]/WORK).tolist()) for x in bores]
            bore = bores[0]['extras']['radius']*scale
            aim = tuple(np.array(bores[0]['matrix'])[:3,1].tolist())
            normal, inv = (0.,0.,float(up)), ['guard_spire']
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
    code = 'd_jackal_h' if K.variant else 'D20_23'
    c = json.loads((DATA/(code+'_contract.json')).read_bytes())
    if (K.game_ship or 'd_jackal') != c['game_ship']:
        raise ValueError('E14 loadout')
    identity.ensure_materials()
    for k, spec in identity.TRIM_SPECS.items():
        kit.MATS.setdefault(k, (tuple(spec['rgb']), 0))
    K.hull_sections = HULL
    K.hull_rounded = False
    K.open_room_boxes = []
    for name,(lo,hi) in c['rooms'].items():
        zone = dict(dark_decks='darkdeck',archive_vault='archive',magazine='magazine',
                    engine_room='engroom',core='ecore').get(name,'machinery')
        K.inside.append(dict(kind='space',name=name,mat=zone,x=(lo[0],hi[0]),y=(lo[1],hi[1]),
                             z=(lo[2],hi[2]),note='Open Eclipse interior'))
        K.open_room_boxes.append(dict(name=name,kind=zone,lo=lo,hi=hi))
    for x in (-9.18,-8.30,-6.98,-5.5,-3.25,-1.1,1.2,3.55,7.72,8.64):
        K.inside.append(dict(kind='bulkhead',name='frame_%g'%x,x=x/WORK))
    K.inside.append(dict(kind='deck',name='main',z=.05/WORK,x=(-5.62/WORK,3.6/WORK)))
    K.inside.append(dict(kind='deck',name='archive',z=.06/WORK,x=(-9.22/WORK,-5.98/WORK)))
    K.armour('annulus',.09,'Faceted radial armor and phase emitter channels')
    K.armour('spar',SHELL,'Upper and lower pressure shells')
    K.armour('stern',.12,'Open vented arch with four integral supports')
    k = c['work_units_per_ship_length']/WORK
    for j,seam in enumerate(c['root_extras']['voidsworn_destruct']['seams']):
        K.break_line('B-%d'%(2-j),seam['p'][0]*k,('Archive opens','Core splits')[j],
                     path=[(x*k,-z*k) for x,z in seam['path']])
    pivots = fitting_records(K,c)
    for row in payload(c):
        install(K,pivots,row)
    K.change('D20-HYBRID 5C','Enlarged scalloped return halo with a low dorsal firing lane. Twelve inset RCS mouths.')
    K.colour('Obsidian shades',4.75,-4.75,'Eclipse shield courses and turret apron')
    K.colour('Violet corona',4.75,-4.75,'Recessed light channels')
    K.own_surface_finish = K.interior_kit_off = True
    def finish():
        if K._pending:
            raise ValueError('A deferred kit surface would cut the completed E14')
        bpy.context.view_layer.update()
    K.finish = finish


def build_guard(K):
    if not any(f['id']=='G1' for f in K.fitdata):
        raise ValueError('Guard requires its dorsal G1 spire')
    K.change('Archive Guard','G1 replaces the sealed cover inside the aft terrace.')


VARIANTS = {'d_jackal_h':build_guard}
