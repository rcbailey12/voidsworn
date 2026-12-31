"""Iron Den build adapter. Solid-local indices keep the UV islands and authored hard edges intact."""
import importlib.util
import re
from pathlib import Path
import numpy as np

HERE = Path(__file__).resolve().parent
TRIANGLES = dict(exterior=144242, interior=68042)
WALL = .14
HULL = ('skin', 'plate', 'rib')
MACHINE = re.compile(r'^(J[1-4]|D[12]|I[123]|T[12]|E[1-5]|Q[1-4]|AN1|SB1|L\d+)_')
KIND = dict(J='claw_arm', D='dish', I='tube', T='gun', E='engine',
            Q='thruster', A='antenna', S='engine', L='lamp')
INTERIOR = dict(core='core', crew='crew', wall='hold', hold='hold', deck='deck', liner='deck', frame='frame',
                hangar='machinery', craft='machinery', machinery='machinery', magazine='magazine',
                pipe='machinery', work_lamp='work_lamp')
# Preserve the approved finish of each armor course and the original
# flight-lamp IDs independently of bolt, brace or fitting counts.
PLATE_FINISHES = {
    'bastion_T1': ('soot2', 'soot'),
    'bastion_T2': ('blood', 'soot2'),
    'bastion_slab': ('blood', 'soot', 'iron', 'blood', 'iron', 'soot', 'soot2', 'soot', 'soot2', 'rust', 'blood', 'soot2', 'blood', 'rust', 'soot2', 'iron', 'soot2', 'soot2', 'iron', 'soot2', 'blood', 'rust', 'soot2', 'rust', 'iron', 'soot', 'rust', 'soot', 'iron', 'blood'),
    'bay_floor': ('soot', 'soot', 'soot', 'soot', 'soot', 'soot', 'soot', 'soot', 'soot', 'soot', 'soot', 'soot'),
    'bay_panel': ('soot2', 'iron', 'soot', 'blood', 'iron', 'soot', 'blood', 'soot2'),
    'beam_slab': ('blood', 'soot2', 'soot', 'soot', 'rust'),
    'bell_bed': ('soot2',),
    'belly_slab': ('soot', 'rust', 'soot2', 'iron', 'iron', 'blood', 'soot2', 'soot', 'soot', 'rust', 'soot2', 'iron', 'iron', 'blood', 'soot2', 'soot', 'soot', 'rust', 'soot2', 'iron', 'iron', 'blood', 'soot2', 'soot', 'soot', 'rust', 'soot2', 'iron', 'iron', 'blood', 'soot2', 'soot', 'soot', 'rust', 'soot2', 'iron', 'iron', 'blood', 'soot2', 'soot', 'soot', 'rust'),
    'blast_door': ('soot', 'soot'),
    'blast_leaf': ('soot2', 'soot2', 'soot2', 'soot2'),
    'board_p_door': ('iron',),
    'board_p_leaf': ('iron',),
    'board_s_door': ('blood',),
    'board_s_leaf': ('soot2',),
    'bow_backbone_doubler': ('soot', 'rust'),
    'bow_roof': ('iron', 'iron', 'blood', 'soot', 'soot', 'iron', 'iron', 'soot', 'rust', 'iron', 'soot'),
    'bow_roof_doubler': ('soot2', 'soot'),
    'bow_shoulder': ('soot2', 'iron', 'soot2', 'soot', 'rust', 'soot2'),
    'bow_wall': ('soot', 'iron', 'blood', 'iron', 'soot', 'soot'),
    'breach_slab': ('soot', 'rust'),
    'brick': ('iron', 'rust'),
    'brick_face': ('soot2', 'iron'),
    'brow': ('iron',),
    'brow_doubler': ('rust', 'soot'),
    'bulwark': ('soot', 'soot', 'rust', 'soot', 'blood', 'rust'),
    'cabin_bed': ('soot',),
    'cabin_cheek': ('soot', 'soot2'),
    'cabin_house': ('soot2',),
    'cabin_roof': ('iron', 'iron'),
    'cabin_side': ('iron', 'soot2', 'soot2', 'blood'),
    'cabin_visor': ('soot2',),
    'cabin_window': ('soot2', 'soot', 'iron', 'rust', 'soot2', 'iron', 'soot', 'blood', 'soot2', 'blood', 'soot2', 'soot', 'iron', 'rust', 'soot2', 'soot', 'blood', 'soot2', 'soot', 'iron', 'rust'),
    'cable_cover': ('soot',),
    'cable_cover_lid': ('blood', 'soot2'),
    'cheek_foot': ('soot', 'soot2', 'soot', 'soot', 'soot', 'soot'),
    'cheek_guard': ('blood', 'iron'),
    'cheek_service': ('soot', 'soot', 'iron', 'iron'),
    'cheek_slab': ('iron', 'soot2', 'soot2', 'soot', 'soot', 'soot2', 'soot2', 'iron', 'iron'),
    'cheek_slab_doubler': ('rust', 'rust', 'soot2'),
    'chin_jaw': ('steel', 'steel'),
    'deck_plate': ('rust', 'soot', 'soot2', 'iron', 'blood', 'soot2', 'soot', 'blood', 'soot2', 'rust', 'soot', 'rust', 'soot2', 'iron', 'iron', 'blood', 'soot2', 'soot', 'soot2', 'blood', 'soot', 'iron', 'soot'),
    'deck_plate_doubler': ('iron', 'iron', 'soot2'),
    'deck_trunk': ('blood',),
    'dish_plinth': ('soot', 'soot'),
    'edge_slab': ('blood', 'soot', 'rust', 'soot', 'iron'),
    'fore_edge': ('soot2', 'iron', 'rust', 'soot2'),
    'fore_edge_doubler': ('iron', 'soot'),
    'fore_slab': ('rust', 'soot', 'rust', 'soot2', 'iron'),
    'fore_slab_doubler': ('iron',),
    'lower_slab': ('soot2', 'rust', 'iron', 'soot', 'soot', 'rust', 'soot2', 'iron', 'iron', 'blood'),
    'neck_plate': ('soot2', 'blood'),
    'nose_guard': ('iron',),
    'portal_gusset': ('iron', 'soot', 'blood', 'soot', 'blood', 'soot2'),
    'portal_tooth_face': ('iron', 'blood', 'soot', 'soot2'),
    'rim_plate': ('rust', 'soot2', 'blood', 'soot2', 'soot', 'soot'),
    'sill_ramp': ('iron', 'rust'),
    'stern_cheek': ('soot', 'rust'),
    'stern_crown': ('iron', 'iron'),
    'stern_crown_swage': ('iron', 'soot', 'blood', 'soot', 'iron', 'rust', 'soot2'),
    'stern_edge': ('soot', 'soot2', 'rust', 'iron', 'soot', 'soot'),
    'stern_edge_doubler': ('soot2',),
    'stern_sill': ('soot', 'soot', 'iron', 'iron', 'soot'),
    'stern_slab': ('iron', 'soot2', 'soot2', 'soot2', 'soot2', 'iron'),
    'stern_slab_doubler': ('blood',),
    'stern_slab_swage': ('soot', 'soot2', 'soot', 'soot2'),
    'stern_strip': ('blood', 'soot2', 'iron', 'iron'),
    'stern_trunk': ('iron',),
    'strake': ('soot', 'rust', 'soot2', 'blood', 'soot2', 'iron'),
    'thrust_boss': ('steel', 'steel', 'steel', 'steel', 'steel'),
    'thrust_wall': ('soot2',),
    'tier_brow': ('rust', 'soot2', 'iron'),
    'tier_front': ('iron', 'soot2', 'rust', 'soot2', 'blood', 'soot'),
    'tier_roof': ('iron', 'soot', 'iron', 'soot2', 'soot2', 'iron', 'iron', 'iron', 'soot2', 'iron', 'iron', 'rust', 'soot2', 'soot', 'rust', 'soot2'),
    'tier_roof_doubler': ('blood', 'iron'),
    'tier_side': ('soot2', 'iron', 'iron', 'blood', 'soot2', 'soot2', 'iron', 'iron', 'soot', 'rust', 'soot2'),
    'trophy_pale': ('pale',),
    'trophy_violet': ('violet',),
    'trunk_doubler': ('soot2',),
    'trunk_lid': ('iron', 'soot', 'soot2'),
    'trunk_side': ('iron', 'soot2'),
    'visor': ('soot', 'blood'),
    'waist_slab': ('rust',),
    'waist_slab_doubler': ('soot2',),
    'well_plate': ('blood', 'soot2', 'rust', 'soot', 'soot', 'iron'),
}
FLIGHT_LAMPS = (2790, 2795, 2800, 2848, 2853, 2858, 3236, 3242)
FINISH = dict(rib='iron', bolt='steel', truss='rust', glass='dark', gear='soot2', lamp='steel', pipe='brass',
              louvre='dark', hatch='iron', seat='iron', bay='iron', craft='soot2', bell='steel', drive='iron',
              turret='steel', claw='iron', intake='steel', scoop='iron', dish='iron', antenna='steel', rcs='steel')
PAINT = dict(trophy_pale='pale', trophy_violet='violet', brow='iron', chin_jaw='steel', truss_wall='rust',
             bay_track='steel', bay_floor='soot', blast_leaf='soot2', blast_door='soot', cabin_roof='iron',
             landing_light_hood='iron', throat_bed='soot', thrust_wall='soot2', thrust_boss='steel')
PART = dict(bowl='dish', valve='brass', feed='brass', block='soot2', drum='soot2', gun='iron', band='steel',
            house='soot', roof='iron', bustle='soot2', recoil='iron', throat='dark', vane='iron',
            jacket='iron', cage='steel', collar='steel', hoop='steel', lip='steel', hood='iron',
            arm_slab='soot2', cheek='soot2', lash='rust', guard='iron', pad='iron')


def helper(path):
    spec = importlib.util.spec_from_file_location('iron_den_' + path.stem, path)
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


def solids(files):
    for file in files:
        with np.load(HERE / Path(file).name, allow_pickle=False) as z:
            d = {k:z[k] for k in z.files}
        for i, ((a,b,c), (v,f,e)) in enumerate(zip(np.cumsum(d['count'],0), d['count'])):
            name,zone,grp = (str(d['words'][j]) for j in d['label'][i])
            yield dict(name=name,zone=zone,grp=grp,inside=bool(d['inside'][i]),
                       V=d['V'][a-v:a].astype(float), F=d['F'][b-f:b].astype(np.int64),
                       UV=d['UV'][b-f:b].astype(float), E=d['E'][c-e:c].astype(np.int64))


def classify(p, index):
    name, zone, turn = p['name'], p['zone'], p['grp']
    if p['inside']:
        # A separate object for each open transverse frame, with a matching recessed lens bank.
        if name=='in_frame' or name.startswith('in_lamp_'):
            station = 'ring_%+05d' % p['frame_station']
            return station, 'interior', 'frame' if name=='in_frame' else 'lamp' if zone=='work_lamp' else 'hardware', INTERIOR[zone]
        return zone, 'interior', 'truss' if zone=='frame' else 'hardware', INTERIOR[zone]
    if zone in HULL:
        mat = PLATE_FINISHES[name][index] if zone=='plate' else PAINT.get(name,'soot' if zone=='skin' else 'iron')
        return name if zone=='skin' else zone, 'hull', '', mat
    m = MACHINE.match(name)
    if name.startswith('seat_'):
        return name[-2:], 'mount', 'gun', 'steel'
    if m:
        group = m.group(1)
        suffix = name[len(group)+1:]
        kind = KIND[group[0]]
        role = 'turn' if turn in ('T1','T2') else 'mount' if zone=='seat' else 'body'
        if zone=='glow':
            mat = {'throat_glow':'glow','throat_ember':'ember','lens':'light'}[suffix]
        else:
            mat = PART.get(suffix, FINISH[zone])
            if group=='E4' and suffix=='drum':
                mat='violet'
        return group, role, kind, mat
    if zone=='glow':
        return 'flight_light_%02d' % index, 'body', 'lamp', 'light'
    return zone, 'body', zone, PAINT.get(name,FINISH[zone])


def streams(files):
    surface = helper(HERE/'surface.py')
    groups = {}
    parts = list(solids(files))
    frames = [round(p['V'][:,0].mean()*1000) for p in parts if p['name']=='in_frame']
    course = {}
    lights = iter(FLIGHT_LAMPS)
    for i,p in enumerate(parts):
        if not p['inside'] and p['zone']=='plate':
            i = course.get(p['name'],0)
            course[p['name']] = i+1
        elif not p['inside'] and p['zone']=='glow' and not MACHINE.match(p['name']):
            i = next(lights)
        if p['name']=='in_frame' or p['name'].startswith('in_lamp_'):
            x = p['V'][:,0].mean()*1000
            p['frame_station'] = min(frames, key=lambda u: abs(x-u))
        groups.setdefault(classify(p,i),[]).append(p)
    if course!={k:len(v) for k,v in PLATE_FINISHES.items()} or next(lights,None) is not None:
        raise ValueError('Plate or flight light inventory changed')
    for key, parts in groups.items():
        offsets = np.cumsum([0]+[len(p['V']) for p in parts])
        V = np.concatenate([p['V'] for p in parts])
        F = np.concatenate([np.where(p['F']>=0,p['F']+k,-1) for k,p in zip(offsets,parts)])
        U = np.concatenate([p['UV'] for p in parts])
        N = surface.corner_normals(V,F,np.concatenate([p['E']+k for k,p in zip(offsets,parts)]))
        if key[-1]=='work_lamp':
            yield key,V,F,N,U
        else:
            quad = F[:,3]>=0
            def fan(a):
                return np.concatenate([a[:,[0,1,2]],a[quad][:,[0,2,3]]])
            yield key,V,fan(F),fan(N),fan(U)


def install(K,kit,files):
    import bpy
    # Keep the kit's pivot empties and all gameplay records. Replace its marker geometry.
    K.interior_kit_off=True
    for collection in (K.coll,K.cin):
        for ob in list(collection.objects):
            if ob.type!='MESH':
                continue
            K.xunits.pop(ob.name,None)
            mesh=ob.data
            bpy.data.objects.remove(ob,do_unlink=True)
            if mesh.users==0:
                bpy.data.meshes.remove(mesh)
    bpy.context.view_layer.update()
    count=dict(exterior=0,interior=0)
    for (group,role,kind,zone),V,F,N,U in streams(files):
        inside=role=='interior'
        pivot=bpy.data.objects[group+'_turret'] if role=='turn' else None
        if pivot is not None:
            inv=np.asarray([list(r) for r in pivot.matrix_world.inverted()],float)
            V,N=V@inv[:3,:3].T+inv[:3,3], N@inv[:3,:3].T
        if inside and zone!='work_lamp':
            U=U/(.055*K.length)
        name=('%s_%s_%s_%s_%s' % ('in' if inside else 'A20',group,role,kind,zone))
        mesh=bpy.data.meshes.new(name)
        mesh.from_pydata(V.tolist(),[],F.tolist())
        if mesh.validate(verbose=True):
            raise ValueError('Invalid Iron Den mesh '+name)
        mesh.update()
        mesh.uv_layers.new(name='UVMap').data.foreach_set('uv',U.astype(np.float32).ravel())
        mesh.polygons.foreach_set('use_smooth',np.ones(len(F),bool))
        mesh.normals_split_custom_set(N.reshape(-1,3).tolist())
        if zone=='work_lamp':
            mat=bpy.data.materials.get(zone) or bpy.data.materials.new(zone)
            mat.use_nodes=True
        else:
            mat=kit.mat(zone)
        mesh.materials.append(mat)
        ob=bpy.data.objects.new(name,mesh)
        (K.cin if inside else K.coll).objects.link(ob)
        ob['grp'],ob['role'],ob['zone'],ob['inside']=group,role,zone,inside
        if inside:
            ob['interior_kit'],ob['wreck_skin_ratio']=3,WALL/K.length
            ob['dress_of'],ob['bay_member']=group,kind
        elif role=='hull':
            if group=='hull_core':
                skin=ob.modifiers.new('shell','SOLIDIFY')
                skin.thickness,skin.offset,skin.use_rim,skin.use_rim_only=WALL,-1.,True,True
            if group not in ('plate','rib'):
                K.mass(group,ob,zone,src='3A')
        else:
            ob['part_kind'],ob['machine']=kind,int(kind in kit.HP.MACHINES)
            if kind=='gun':
                ob['turret']=1
            if pivot is not None:
                ob.parent=pivot
        count['interior' if inside else 'exterior']+=len(F)*(F.shape[1]-2)
    if count!=TRIANGLES:
        raise ValueError('Incomplete C16 solids: %r'%count)
    trim=helper(HERE.parents[1]/'interior_kit.py')
    trim.bay_finish(K,'hullbreakers',trim.BAY_PROFILES['hullbreakers'])
    bpy.context.view_layer.update()
