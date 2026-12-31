"""Meridian Directorate Picket 3C. Indexed geometry is the single sculpt in h7_hybrid.
+X bow, +Y port and +Z up. Plain imports need only the standard library."""
from pathlib import Path
import hashlib
import json
import math
try:
    import numpy as np
except ImportError:
    np = None
CODE = 'hegemony_H7'
NAME = 'Picket frigate (Meridian Directorate Navy escort)'
FACTION = 'Meridian Directorate (hegemony)'
CLASS = 'Frigate'
LENGTH = 6.5
GAME = "data.js h_picket (cls 'Frigate', 'Directorate picket'; the Godot rules table godot/rules/data/tables.json carries it); length from godot/render/hull_table.gd CLS_LEN['Frigate'] = 6.5; game folder H7_23 (AI_HULLS hegemony|Frigate)"
BEAUTY = 'docs/ship_pipeline/build_sheets/hegemony_H7/concept_beauty.jpg'
KIT = 'hegemony'
CONCEPT_SHEET = 'docs/ship_pipeline/build_sheets/hegemony_H7/concept_sheet.jpg'
CONCEPT_VIEWS = dict(top=dict(box=(1290, 45, 1700, 1180), largest=True, flip=False, rot=90), side=dict(box=(80, 735, 1100, 950), largest=True, flip=False))
CROPS = [('bow (the blunt face and the casemate)', (380, 620, 1000, 950)), ('midships (the receiver and the barbette)', (650, 380, 1300, 850)),
         ('stern (the taper and the nozzle pods)', (1100, 280, 1600, 700))]
HYBRID_FILES = {'h7_hybrid/armour.npz': '3ec3587f28c64d70b9f4dbbe1f9ab702056c330fe539bc23bf0710a4b3f43e61',
 'h7_hybrid/fittings.npz': '309fb23c70f2677372a898dd4ac5644a0bf05a4f311b15eda58bfd05076693ca',
 'h7_hybrid/hull.npz': '0a412c02db12e692e5ad403759ceacb9ab97c51004f893c7187a5155d1563135',
 'h7_hybrid/inside.npz': 'c09cc6f7419c344d5501db20a05e93429bf1cbd6c1d2befafef39837cba8d675'}
HYBRID_TRIANGLES = 175856
SPAN = 6.503999948501587
PIVOT = (-0.809999978005886, 0.0, 0.4600000126361847)
STATIONS = [(-2.9, 0.907, 0.345),
 (-2.74, 0.9723825968070975, 0.345),
 (-2.46, 0.9723825968070975, 0.345),
 (-1.85, 1.106451632067958, 0.345),
 (-1.67, 1.124944845526796, 0.345),
 (-1.32, 1.149, 0.345),
 (-0.3, 1.147222289085388, 0.345),
 (0.24, 1.147222289085388, 0.345),
 (0.78, 1.105, 0.345),
 (1.21, 1.035, 0.345),
 (1.37, 1.002, 0.345),
 (1.48, 0.9709999811351354, 0.318),
 (1.66, 0.9305002095460596, 0.28),
 (2.16, 0.760028245495562, 0.24),
 (2.44, 0.760028245495562, 0.24),
 (2.78, 0.615, 0.216),
 (3.17, 0.502, 0.198)]
ROOMS = [{'bounds': [-2.45, -2.09, -0.6570767123287672, -0.45707671232876723, -0.13, 0.072],
  'name': 'drive-1',
  'role': 'engroom'},
 {'bounds': [-2.43, -2.11, -0.5730767123287672, -0.5410767123287672, 0.145, 0.158],
  'name': 'drive_light-1',
  'role': 'hemerg'},
 {'bounds': [-2.45, -2.09, 0.45707671232876723, 0.6570767123287672, -0.13, 0.072],
  'name': 'drive1',
  'role': 'engroom'},
 {'bounds': [-2.43, -2.11, 0.5410767123287672, 0.5730767123287672, 0.145, 0.158],
  'name': 'drive_light1',
  'role': 'hemerg'},
 {'bounds': [-1.43, -1.07, -0.6929610619469025, -0.4929610619469026, -0.13, 0.072],
  'name': 'reactor-1',
  'role': 'core'},
 {'bounds': [-1.41, -1.09, -0.6089610619469026, -0.5769610619469026, 0.145, 0.158],
  'name': 'reactor_light-1',
  'role': 'hemerg'},
 {'bounds': [-1.43, -1.07, 0.4929610619469026, 0.6929610619469025, -0.13, 0.072], 'name': 'reactor1', 'role': 'core'},
 {'bounds': [-1.41, -1.09, 0.5769610619469026, 0.6089610619469026, 0.145, 0.158],
  'name': 'reactor_light1',
  'role': 'hemerg'},
 {'bounds': [-0.43, -0.07, -0.69722, -0.49722, -0.13, 0.072], 'name': 'control-1', 'role': 'bridge'},
 {'bounds': [-0.41000000000000003, -0.09, -0.61322, -0.58122, 0.145, 0.158],
  'name': 'control_light-1',
  'role': 'hemerg'},
 {'bounds': [-0.43, -0.07, 0.49722, 0.69722, -0.13, 0.072], 'name': 'control1', 'role': 'bridge'},
 {'bounds': [-0.41000000000000003, -0.09, 0.58122, 0.61322, 0.145, 0.158],
  'name': 'control_light1',
  'role': 'hemerg'},
 {'bounds': [0.55, 0.9099999999999999, -0.6744945945945946, -0.47449459459459464, -0.13, 0.072],
  'name': 'sensors-1',
  'role': 'hcorr'},
 {'bounds': [0.57, 0.89, -0.5904945945945946, -0.5584945945945946, 0.145, 0.158],
  'name': 'sensors_light-1',
  'role': 'hemerg'},
 {'bounds': [0.55, 0.9099999999999999, 0.47449459459459464, 0.6744945945945946, -0.13, 0.072],
  'name': 'sensors1',
  'role': 'hcorr'},
 {'bounds': [0.57, 0.89, 0.5584945945945946, 0.5904945945945946, 0.145, 0.158],
  'name': 'sensors_light1',
  'role': 'hemerg'},
 {'bounds': [1.7, 2.06, -0.56228, -0.36228000000000005, -0.13, 0.072], 'name': 'capacitors-1', 'role': 'magazine'},
 {'bounds': [1.72, 2.04, -0.47828000000000004, -0.44628, 0.145, 0.158],
  'name': 'capacitors_light-1',
  'role': 'hemerg'},
 {'bounds': [1.7, 2.06, 0.36228000000000005, 0.56228, -0.13, 0.072], 'name': 'capacitors1', 'role': 'magazine'},
 {'bounds': [1.72, 2.04, 0.44628, 0.47828000000000004, 0.145, 0.158], 'name': 'capacitors_light1', 'role': 'hemerg'},
 {'bounds': [2.34, 2.7, -0.4644656716417911, -0.264465671641791, -0.13, 0.072], 'name': 'feed-1', 'role': 'hrack'},
 {'bounds': [2.36, 2.68, -0.38046567164179107, -0.34846567164179104, 0.145, 0.158],
  'name': 'feed_light-1',
  'role': 'hemerg'},
 {'bounds': [2.34, 2.7, 0.264465671641791, 0.4644656716417911, -0.13, 0.072], 'name': 'feed1', 'role': 'hrack'},
 {'bounds': [2.36, 2.68, 0.34846567164179104, 0.38046567164179107, 0.145, 0.158],
  'name': 'feed_light1',
  'role': 'hemerg'}]
SEAMS = [{'name': 'ring0',
  'path': [[-1.76, -1.1236986301369862],
           [-1.725, -0.4494794520547945],
           [-1.784, 0.4494794520547945],
           [-1.76, 1.1236986301369862]]},
 {'name': 'ring1', 'path': [[1.57, -0.95875], [1.605, -0.3835], [1.546, 0.3835], [1.57, 0.95875]]}]
ANCHORS = [{'kind': 'breach',
  'name': 'hp_breach_0',
  'pos': [-0.27060270816968174, -0.17277039345547163, -0.0076875769366386865],
  'section': 'eng',
  'side': 'S'},
 {'kind': 'breach',
  'name': 'hp_breach_1',
  'pos': [0.24138991581045477, 0.1474092877600468, -0.0076875769366386865],
  'section': 'prow',
  'side': 'P'},
 {'bore_radius': 0.0019987700035260588,
  'kind': 'rcs',
  'mouth_dir': [1.0, 0.0, 0.0],
  'mouths': [[0.5003074991184855, -0.060731859449020674, -0.0023831488114096928],
             [0.5003074991184855, -0.060731859449020674, -0.008379458659321439]],
  'name': 'hp_rcs_0',
  'pos': [0.49569495735536906, -0.060731859449020674, -0.005381303878557845],
  'section': '',
  'side': 'S'},
 {'bore_radius': 0.0031980320056416937,
  'kind': 'rcs',
  'mouth_dir': [0.0, -0.8246251940727234, 0.5656794309616089],
  'mouths': [[0.3536285317539349, -0.1117220709439708, 0.02861757720093727],
             [0.3536285317539349, -0.11714924618269089, 0.0207060411250791]],
  'name': 'hp_rcs_1',
  'pos': [0.3536285317539349, -0.1083498629917947, 0.02048705316356787],
  'section': '',
  'side': 'S'},
 {'bore_radius': 0.0031980320056416937,
  'kind': 'rcs',
  'mouth_dir': [0.0, -0.8723939657211304, 0.4888034760951996],
  'mouths': [[-0.3997539860423223, -0.14222319938160732, 0.0364405013124569],
             [-0.3997539860423223, -0.1469128221212267, 0.028070669756430713]],
  'name': 'hp_rcs_2',
  'pos': [-0.3997539860423223, -0.13812967808029641, 0.028648179109246334],
  'section': '',
  'side': 'S'},
 {'bore_radius': 0.0019987700035260588,
  'kind': 'rcs',
  'mouth_dir': [1.0, 0.0, 0.0],
  'mouths': [[0.5003074991184855, 0.060731859449020674, -0.0023831488114096928],
             [0.5003074991184855, 0.060731859449020674, -0.008379458659321439]],
  'name': 'hp_rcs_3',
  'pos': [0.49569495735536906, 0.060731859449020674, -0.005381303878557845],
  'section': '',
  'side': 'P'},
 {'bore_radius': 0.0031980320056416937,
  'kind': 'rcs',
  'mouth_dir': [0.0, 0.8246251940727234, 0.5656794309616089],
  'mouths': [[0.3536285317539349, 0.11714924618269089, 0.0207060411250791],
             [0.3536285317539349, 0.1117220709439708, 0.02861757720093727]],
  'name': 'hp_rcs_4',
  'pos': [0.3536285317539349, 0.1083498629917947, 0.02048705316356787],
  'section': '',
  'side': 'P'},
 {'bore_radius': 0.0031980320056416937,
  'kind': 'rcs',
  'mouth_dir': [0.0, 0.8723939657211304, 0.4888034760951996],
  'mouths': [[-0.3997539860423223, 0.1469128221212267, 0.028070669756430713],
             [-0.3997539860423223, 0.14222319938160732, 0.0364405013124569]],
  'name': 'hp_rcs_5',
  'pos': [-0.3997539860423223, 0.13812967808029641, 0.028648179109246334],
  'section': '',
  'side': 'P'},
 {'kind': 'board',
  'name': 'hp_board_0',
  'pos': [-0.0030750307746554746, -0.17638718193509872, -0.005381303855647081],
  'section': '',
  'side': 'S'},
 {'kind': 'board',
  'name': 'hp_board_1',
  'pos': [-0.0030750307746554746, 0.17638718193509872, -0.005381303855647081],
  'section': '',
  'side': 'P'},
 {'kind': 'core',
  'name': 'hp_core',
  'pos': [-0.19218942341596715, 0.0, -0.006150061549310949],
  'section': '',
  'side': ''}]
HARDWARE = {'bays': [],
 'engines': [{'aperture': [0.07687576936638686, 0.07533825397905912],
              'aspect': 1.0204081632653061,
              'dir': [-1.0, 0.0, 0.0],
              'height': 0.07533825397905912,
              'inner_r': 0.02071801984424126,
              'name': 'drive0',
              'pos': [-0.4996925008815146, -0.07456949848482866, -0.0006150061841423197],
              'radius': 0.04185885641999765,
              'recess': 0.025690344606859164,
              'shape': 'rect',
              'width': 0.07687576936638686},
             {'aperture': [0.07687576936638686, 0.07533825397905912],
              'aspect': 1.0204081632653061,
              'dir': [-1.0, 0.0, 0.0],
              'height': 0.07533825397905912,
              'inner_r': 0.02071801984424126,
              'name': 'drive1',
              'pos': [-0.4996925008815146, 0.07456949848482866, -0.0006150061841423197],
              'radius': 0.04185885641999765,
              'recess': 0.025690344606859164,
              'shape': 'rect',
              'width': 0.07687576936638686}],
 'muzzles': [{'aim': [1.0, 0.0, 0.0],
              'name': 'bow_0',
              'normal': [0.0, 0.0, 1.0],
              'part': 'turret',
              'radius': 0.003997540007052117,
              'slot': 0,
              'socket': 'bow',
              'tip': [0.4989237622496069, -0.01439114363498819, -0.005381303878557845]},
             {'aim': [1.0, 0.0, 0.0],
              'name': 'bow_1',
              'normal': [0.0, 0.0, 1.0],
              'part': 'turret',
              'radius': 0.003997540007052117,
              'slot': 0,
              'socket': 'bow',
              'tip': [0.4989237622496069, 0.01439114363498819, -0.005381303878557845]},
             {'aim': [0.9961947202682495, 0.0, 0.08715572208166122],
              'name': 'dorsal_0',
              'normal': [0.0, 0.0, 1.0],
              'part': 'turret',
              'radius': 0.0026906519278235403,
              'slot': 1,
              'socket': 'dorsal',
              'tip': [-0.052550682002142766, -0.016143911062904418, 0.10024881823526775]},
             {'aim': [0.9961947202682495, 0.0, 0.08715572208166122],
              'name': 'dorsal_1',
              'normal': [0.0, 0.0, 1.0],
              'part': 'turret',
              'radius': 0.0026906519278235403,
              'slot': 1,
              'socket': 'dorsal',
              'tip': [-0.052550682002142766, 0.0, 0.10024881823526775]},
             {'aim': [0.9961947202682495, 0.0, 0.08715572208166122],
              'name': 'dorsal_2',
              'normal': [0.0, 0.0, 1.0],
              'part': 'turret',
              'radius': 0.0026906519278235403,
              'slot': 1,
              'socket': 'dorsal',
              'tip': [-0.052550682002142766, 0.016143911062904418, 0.10024881823526775]}]}
PALETTE = {'core': [0.07, 0.075, 0.083],
 'cut_edge': [0.29, 0.32, 0.39],
 'deck': [0.07, 0.075, 0.083],
 'frame': [0.065, 0.07, 0.078],
 'machinery': [0.085, 0.088, 0.096],
 'scorched': [0.033, 0.042, 0.062],
 'trim': [0.105, 0.117, 0.145],
 'wall': [0.08, 0.085, 0.095]}
SHEET = dict(version=9, round='Wave 4B Batch 5, locked 3C', date='2026-12-30', blend=CODE,
             blend_where='Rebuild through Stage 4', before='Picket v3', before_note='Original fitted dart')
SHELL = .032
INSIDE_ROLE = dict(armour='frame', frame='frame', deck='deck', core='core', machinery='machinery',
                   magazine='machinery', hrack='machinery', engroom='machinery', bridge='wall', hcorr='wall',
                   hemerg='wall', directorate_lens='wall')

def read_hybrid():
    count = 0
    for rel, digest in HYBRID_FILES.items():
        path = Path(__file__).parent / rel
        if hashlib.sha256(path.read_bytes()).hexdigest() != digest:
            raise ValueError('Changed 3C packet ' + rel)
        with np.load(path, allow_pickle=False) as data:
            vertices, faces = data['V'], data['T']
            rows = json.loads(data['objects'].item())
        v = t = 0
        for name, mat, grp, role, kind, nv, nt in rows:
            V, T = vertices[v:v+nv], faces[t:t+nt]
            if T.max() >= nv:
                raise ValueError(name)
            yield name, mat, grp, role, kind, V, T
            v += nv
            t += nt
        if v != len(vertices) or t != len(faces):
            raise ValueError(rel)
        count += t
    if count != HYBRID_TRIANGLES:
        raise ValueError('Unexpected count in H7 packets')

def scale(p):
    return tuple(x * SPAN for x in p)

def records(K):
    from importlib.util import module_from_spec, spec_from_file_location
    spec = spec_from_file_location(CODE + '_inv', Path(__file__).with_name(CODE + '_inv.py'))
    inv = module_from_spec(spec)
    spec.loader.exec_module(inv)
    def part(fid, kind, typ, item, subs):
        K.built.append(dict(id=fid, kind=kind, type=typ, inv=[item], shaped=True, detailed=True, subs=subs))
    for fid, weapon, slot, pitch, p, radius, item in (
        ('bow', 'laser', 'F', 0, (2.94, 0., -.035), .026, 'casemate'),
        ('dorsal', 'flak', 'T', 5, PIVOT, .0175, 'barbette')):
        tips = [scale(q['tip']) for q in HARDWARE['muzzles'] if q['socket']==fid]
        fixed = slot == 'F'
        aim = (math.cos(math.radians(pitch)), 0., math.sin(math.radians(pitch)))
        up = (0., 0., 1.)
        K.features.append(dict(id=fid, kind='gun', what='Open lance pair' if fixed else 'Triple geared flak',
            count=len(tips), pos=p, aim=(0., pitch), slot=slot, weapon=weapon, src='designed', note='Locked 3C',
            muzzle=tips, normal=up, fixed=fixed, inv=[item]))
        K.fitdata.append(dict(id=fid, kind='gun', slot=slot, pivot=p, up=up, mount='spinal' if fixed else 'turret',
            ring=p, rest_yaw=0., reach=.305 if fixed else .469, band=(0, 10, 20, 30), muzzles=tips, aim=aim,
            cal=2*radius, hous_r=.185 if fixed else .30, rest_pitch=pitch, bore=radius,
            lanes=[dict(apex=q,dir=aim,u=(0.,1.,0.),w=up,hu=.026,hw=.026,half=3.,length=LENGTH*.8,what='firing lane') for q in tips] if fixed else []))
        part(fid,'spinal' if fixed else 'gun','gun',item,['ring','housing','mantlet','barrel','coil','muzzle','bore'])
    for row in HARDWARE['engines']:
        fid=row['name']
        p=scale(row['pos'])
        dim={k:row[k]*SPAN for k in ('width','height','radius','recess','inner_r')}
        K.fitdata.append(dict(id=fid,kind='engine',cones=[dict(apex=p,dir=(-1.,0.,0.),r0=dim['radius'],half=12.,length=.22*LENGTH)]))
        K.features.append(dict(id=fid,kind='engine',what='Recessed rectangular drive',count=1,pos=p,aim=(180.,0.),
            src='picture',note='Shuttered drive',exit=p,inv=['engines'],shape='rect',aspect=row['aspect'],aperture=scale(row['aperture']),**dim))
        part(fid,'engine','engine','engines',['housing','lip','lining','throat','vane','band'])
    for row in ANCHORS:
        p=scale(row['pos'])
        if row['kind']=='rcs':
            i=int(row['name'].split('_')[-1])
            fid='Q'+str(1+i%3)+('s' if i<3 else 'p')
            d=tuple(row['mouth_dir'])
            K.features.append(dict(id=fid,kind='thruster',what='Armored reaction pocket',count=1,pos=p,aim=None,
                src='designed',note='Paired jets',inv=['thrusters'],mouths=[scale(v) for v in row['mouths']],
                mouth_dir=d,bore_radius=row['bore_radius']*SPAN))
            K.fitdata.append(dict(id=fid,kind='thruster',cones=[dict(apex=p,dir=d,r0=.05 if i%3==0 else .08,half=20.,length=.72)]))
            part(fid,'thruster','thruster','thrusters',['block','nozzle'])
        else:
            if row['name']=='hp_board_0':
                K.rcs_from_thrusters()
            K.point(row['kind'],row['name'],p,side=row['side'],section=row['section'])
    part('receiver','antenna','antenna','sensor_fin',['root','fin','window','lens'])
    for row in inv.INVENTORY:
        item=row['id']
        if item in ('casemate','barbette','engines','thrusters','sensor_fin'):
            continue
        for i in range(row['count']):
            part(item+'_'+str(i),row['type'],row['type'],item,[row['type']])
    K.open_room_boxes=[]
    for r in ROOMS:
        a,b,c,d,f,g=r['bounds']
        K.inside.append(dict(kind='space',name=r['name'],mat=r['role'],x=(a,b),y=(c,d),z=(f,g),note=''))
        K.open_room_boxes.append(dict(name=r['name'],kind=r['role'],lo=[a,c,f],hi=[b,d,g]))
    for r in SEAMS:
        K.break_line(r['name'],r['path'][0][0],'Split across a framed module joint',path=r['path'])
    K.armour('hull',SHELL,'Closed plating and channel returns')
    K.colour('Pale grey, brushed metal and recessed blue light',3.17,-3.25,'Meridian stack')
    K.change('Open accelerator trench, three-step flak seat and framed ERA','Locked 3C pick with the fitted dart and live game sockets')

def topology(name,mat,V,T):
    if mat=='directorate_lens':
        # Quad islands give each diffuser exactly one UV tile per face.
        q=np.array([[0,3,2,1],[4,5,6,7],[0,1,5,4],[1,2,6,5],[2,3,7,6],[3,0,4,7]])
        F=(q[None]+np.arange(0,len(V),8)[:,None,None]).reshape(-1,4)
        return F.tolist(),np.tile([[0,0],[0,1],[1,1],[1,0]],(len(F),1))
    if name.endswith('_crest_trim_bars'):
        F=[]
        for i in range(0,len(V),14):
            F.extend([list(range(i+5,i-1,-1)),list(range(i+6,i+12))])
            for j in range(6):
                a,b=i+j,i+(j+1)%6
                F.append([a,b,b+6,a+6])
        return F,None
    tri=V[T].astype(float)
    axis=np.abs(np.cross(tri[:,1]-tri[:,0],tri[:,2]-tri[:,0])).argmax(1)
    uv=np.take_along_axis(tri,np.array([(1,2),(0,2),(0,1)])[axis][:,None,:],2)/(.055*LENGTH)
    return T.tolist(),uv

def build(K):
    import bpy,kit
    from mathutils import Matrix
    kit.MATS.update(kit.HP.MATS)
    for mat,role in INSIDE_ROLE.items():
        kit.MATS[mat]=(tuple(PALETTE[role]),.45 if mat=='directorate_lens' else 0)
    K.interior_kit_off=True
    K.hull_sections=[(x,w,w,-.33,z,.12) for x,w,z in STATIONS]
    K.hull_rounded=False
    pivot=bpy.data.objects.new('dorsal_turret',None)
    K.coll.objects.link(pivot)
    pivot.matrix_world=Matrix.Translation(PIVOT)
    for k,v in dict(turret=1,slot='T',weapon='flak',arc_lo=-180.,arc_hi=180.,arc_deg=360.,rest_yaw=0.,rest_pitch=5.,
                    turns_about='local +Z (the mount normal)',arc_frame='bearing from the bow, + to port (core.js inArc)').items():
        pivot[k]=v
    for name,mat,grp,role,kind,V,T in read_hybrid():
        inside=role=='interior'
        F,uv=topology(name,mat,V,T)
        if name.endswith('_crest_trim_bars'):
            # Drop the two unused fan centers from each hexagonal stud.
            V=V.reshape(-1,14,3)[:,:12].reshape(-1,3)
            F=[[i-2*(i//14) for i in face] for face in F]
            uv=np.vstack([V[face][:,[0,1]] if len(face)==6 else np.array([[0,0],[1,0],[1,1],[0,1]]) for face in F])
        at=V.astype(float)-PIVOT if role=='turn' else V
        ob=K._obj(name,at.tolist(),F,mat,inside=inside,grp=grp,role=role,recalc_normals=False)
        me=ob.data
        if len(me.polygons)!=len(F) or len(me.vertices)!=len(V):
            raise ValueError('Repaired geometry on '+name)
        me.uv_layers.new(name='UVMap').data.foreach_set('uv',np.asarray(uv,dtype='f').ravel())
        ob['zone']=mat
        if inside:
            ob['interior_kit'],ob['wreck_skin_ratio']=3,SHELL/LENGTH
            me.materials[0]['interior_zone'],me.materials[0]['interior_role']=mat,INSIDE_ROLE[mat]
            if name.startswith('in_portal_'):
                ob['bay_member'],ob['dress_of']='frame',name
            if mat=='directorate_lens' or name=='in_light_surround':
                ob['dress_of']='wall_lights'
        if role not in ('hull','interior'):
            ob['part_kind'],ob['machine']=kind,int(kind!='hatch')
        if role=='turn':
            ob.parent=pivot
        if kind=='gun':
            ob['turret']=1
        if kind=='spinal':
            ob['gun_fixed'],ob['turret']=1,0
        if name==CODE+'_hull':
            skin=ob.modifiers.new('skin','SOLIDIFY')
            skin.thickness,skin.offset,skin.use_rim,skin.use_rim_only=SHELL,-1.,True,True
            K.mass('Picket dart',ob,'Machined modular skin')
    records(K)
    bpy.context.view_layer.update()
INV_NOTES={}
