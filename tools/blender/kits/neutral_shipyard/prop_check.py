"""Read back the neutral shipyard's external GLB. No game ship data or installation."""
from collections import Counter, defaultdict
import hashlib
import json
import math
import struct

import numpy as np

from check_export import accessor, read_glb, seg_dist, tri_dist, world_matrices
from hardpoints import map_size
from lossless_maps import glb_problems, image_head
import os
import re

ANCHORS = dict(lamp=21, clamp=4, service=1, hoist=None, damage=None)
SEAT_TOL = .38
HEX_R = 10.
RT = math.sqrt(3.)
BEARING = 30.
MIN_LENGTH, MAX_LENGTH = 69.28, 207.85
SOOT_SITES = ('post_0_-1','portal_0','rail_0_-1','tower_ties_west','post_2_-1','portal_2',
              'rail_1_-1','rail_2_-1','deck_fracture','crane_fold','fallen_truss')


PAINTED = re.compile(r'S2w?_g\d+_(hull|parts)_mat')
SCORCH = '_PS_SCORCH'
_LUM = {}


def _albedo_lum(g, blob, out, image, uv):
    """sRGB luminance of the embedded albedo PNG at these UVs (nearest texel)"""
    if image not in _LUM:
        from io import BytesIO
        from PIL import Image
        view = g['bufferViews'][g['images'][image]['bufferView']]
        start = view.get('byteOffset',0)
        with Image.open(BytesIO(blob[start:start+view['byteLength']])) as im:
            a = np.asarray(im.convert('RGB'),np.float32)/255
        _LUM[image] = a @ np.array([.2126,.7152,.0722],np.float32)
    lum = _LUM[image]
    h,w = lum.shape
    x = np.clip((uv[:,0]*w).astype(int),0,w-1); y = np.clip((uv[:,1]*h).astype(int),0,h-1)
    return lum[y,x]


def blueprint(wreck):
    groups = {f'post_{i}_{s:+d}' for i in range(5) for s in (-1,1)}
    groups |= {f'portal_{i}' for i in range(5)}
    groups |= {f'{level}_{i}_{s:+d}' for level in ('rail','sole') for i in range(4) for s in (-1,1)}
    groups |= {f'race_{i}_{s:+d}' for i in range(4) for s in (-1,1) if not (wreck and s==-1 and i<3) and not (wreck and s==1 and i==0)}
    groups |= {f'roof_cover_{i}' for i in range(3)}
    groups |= {f'clamp_{x:+g}_{s:+d}' for x in (-11.8,11.8) for s in (-1,1)}
    groups |= {f'catwalk_{i}_{s:+d}' for i in range(2) for s in (-1,1)} | {'jib_-1','jib_+1'}
    groups |= {'tower_west','tower_east','service_module','work_deck','deck_skin','partial_frame','crane_bridge'}
    groups |= {'tower_ties_west','tower_ties_east'} | {f'work_mount_{i}_{s:+d}' for i in range(2) for s in (-1,1)}
    groups |= {'crane_fold','deck_fracture','fallen_truss',*(f'debris_{i}' for i in range(6))} if wreck else {'rigged_plate'}
    return groups


def deck_at(tri, x, z):
    """Vertical sample through the deck and backing, taken from the export."""
    a,b,c = tri.transpose(1,0,2)
    u,v = b-a,c-a
    det = u[:,0]*v[:,2]-u[:,2]*v[:,0]
    valid = abs(det)>1e-8
    p,q = x-a[:,0],z-a[:,2]
    s = np.divide(p*v[:,2]-q*v[:,0],det,out=np.zeros_like(det),where=valid)
    t = np.divide(u[:,0]*q-u[:,2]*p,det,out=np.zeros_like(det),where=valid)
    y = a[:,1]+s*u[:,1]+t*v[:,1]
    return bool(np.any(valid & (s>=0) & (t>=0) & (s+t<=1.00001) & (y>-2.61) & (y<-1.76)))


def work_bay_problems(groups, wreck, soot_area):
    problems = []
    deck = np.concatenate(groups['deck_skin']+groups.get('deck_fracture',[]))
    for x,z in ((-5.6,4.5),(-3.2,4.5),(-5.6,5.5),(-3.2,5.5)):
        if deck_at(deck,x,z) == wreck:
            problems.append(f'work deck skin or backing is wrong at {x:g}, {z:g}')
    if wreck:
        for x,z,covered in ((-9.56,5.20,True),(-9.56,4.57,False),(-9.56,3.48,True)):
            if deck_at(deck,x,z) != covered:
                problems.append(f'deck tear lost the jagged cut-in at {x:g}, {z:g}')
        top = np.concatenate(groups['post_2_-1'])[...,1].max()
        # Upper chord tips only. The deck shoes sit in the same assembly but
        # do not restore the snapped crown.
        left, right = (np.concatenate(groups[m]).reshape(-1,3) for m in ('rail_1_-1','rail_2_-1'))
        left, right = left[left[:,1]>7,0], right[right[:,1]>7,0]
        fallen = np.concatenate(groups['fallen_truss'])
        if top >= 7.2 or not len(left) or not len(right) or right.min()-left.max() < 15 or np.ptp(fallen[...,1]) < 6.5:
            problems.append('camera-side collapse did not remove the crown and hang a span across the deck')
        outer = np.concatenate(groups['post_0_-1'])
        bow = np.concatenate(groups['rail_0_-1'])
        roof = np.concatenate(groups['portal_0'])
        if not 10 < outer[...,1].max() < 15 or roof[...,2].max() > 10 or bow[...,2].max() < 17.75:
            problems.append('west outer corner did not snap and bow away from the yard')
        for module in SOOT_SITES:
            if soot_area[module] < (.45 if module=='tower_ties_west' else .80):
                problems.append(f'{module} lost the scorch around its break')
        for i in range(6):
            if sum(len(t) for t in groups[f'debris_{i}']) < 90:
                problems.append(f'debris_{i} lost its thick edges, torn ribs or hollow mouth')
        corner = np.concatenate(groups['debris_0']).reshape(-1,3)
        if np.ptp(corner,axis=0).max()<6.0:
            problems.append('the removed outer corner did not survive as a displaced frame section')
    return problems


def footprint(points):
    """Contain rotated points in the 19-hex cluster. Report margin to its true outside edges."""
    a = math.radians(BEARING)
    points = np.unique(points,axis=0) @ np.array([[math.cos(a),-math.sin(a)],[math.sin(a),math.cos(a)]])
    centres = np.array([(RT*HEX_R*(q+r/2),1.5*HEX_R*r) for q in range(-2,3) for r in range(-2,3)
                        if abs(q+r)<=2])
    delta = abs(points[:,None,:]-centres)
    bound = ((delta[:,:,0]<RT*HEX_R/2+1e-5) &
             (delta[:,:,1]+delta[:,:,0]/RT<HEX_R+1e-5))
    edge_counts = Counter()
    for c in centres:
        vertices = [tuple(np.round(c+HEX_R*np.array([math.sin(k*math.tau/6), math.cos(k*math.tau/6)]),5))
                    for k in range(6)]
        for p,q in zip(vertices, vertices[1:]+vertices[:1]):
            edge_counts[tuple(sorted((p,q)))] += 1
    clearance = np.full(len(points),np.inf)
    for (p,q), count in edge_counts.items():
        if count==1:
            clearance = np.minimum(clearance,seg_dist(points,np.broadcast_to(p,points.shape),
                                                     np.broadcast_to(q,points.shape)))
    return int((~bound.any(axis=1)).sum()), float(clearance.min())


def png_size(head):
    return struct.unpack_from('>II',head,16) if head and head.startswith(b'\x89PNG\r\n\x1a\n') else None


def inspect(spec, out, g, blob):
    code = spec['ship']
    wreck = spec['variant']=='wreck'
    nodes = g['nodes']
    problems, notes, formats = glb_problems(g,blob,out,code)
    width = int(os.environ.get('SHIPYARD_MAP_RES') or map_size('Battleship',spec['length_world']))
    world, parent = world_matrices(g)
    root_ids = g['scenes'][g.get('scene',0)]['nodes']
    root = nodes[root_ids[0]]
    ex = root.get('extras',{})
    if (len(root_ids)!=1 or root['name']!=code or not np.array_equal(world[root_ids[0]],np.eye(4))
            or ex.get('asset_kind')!='neutral_shipyard' or ex.get('variant')!=spec['variant']
            or ex.get('footprint')!='station_large' or ex.get('bearing_deg')!=BEARING
            or not ex.get('generate_lods')):
        problems.append('yard root or common fit/import contract is missing')
    if any(n.get('name','').startswith('hp_') for n in nodes):
        problems.append('unarmed prop exports ship weapon or motion hardpoints')
    groups = defaultdict(list)
    mesh_nodes = 0
    materials = g.get('materials',[])
    installed_roles = Counter()
    rows = defaultdict(set)
    soot_area = defaultdict(float)
    burnt_lum, clean_lum = [0.,0.], [0.,0.]
    static_points = []
    for i,node in enumerate(nodes):
        if 'mesh' not in node:
            continue
        extras = node.get('extras',{})
        mod = extras.get('module','')
        installed_roles[extras.get('damage_role')] += 1
        if not mod or extras.get('kit')!='neutral_shipyard':
            problems.append(f'{node["name"]} has no kit module')
        rows[mod].add(extras.get('damage_role'))
        mesh_nodes += 1
        for prim in g['meshes'][node['mesh']]['primitives']:
            attrs=prim['attributes']
            mat=materials[prim['material']]
            painted = bool(PAINTED.fullmatch(mat['name']))
            if painted and not {'NORMAL','TANGENT','TEXCOORD_0'}<=attrs.keys():
                problems.append(f'{node["name"]} lost normals, tangents or atlas UVs')
            if prim.get('mode',4)!=4:
                problems.append(f'{node["name"]} is not a triangle mesh')
                continue
            pos=accessor(g,blob,attrs['POSITION'])
            pos=pos @ world[i][:3,:3].T + world[i][:3,3]
            if not len(pos) or not np.isfinite(pos).all():
                problems.append(f'{node["name"]} has no finite vertices')
                continue
            indices=accessor(g,blob,prim['indices']).ravel() if 'indices'in prim else np.arange(len(pos))
            indices = indices.reshape(-1,3)
            if painted and 'TEXCOORD_0' in attrs:
                uv = accessor(g,blob,attrs['TEXCOORD_0'])
                if not np.isfinite(uv).all() or uv.min() < -.001 or uv.max() > 1.001:
                    problems.append(f'{node["name"]} reads outside its baked atlas')
            triangles = pos[indices]
            groups[mod].append(triangles)
            if wreck and painted and SCORCH in attrs and 'TEXCOORD_0' in attrs:
                # Run 7: the burn is the wound contract's scorch (godot/fx/faction_looks.json "_neutral"), baked into the atlas
                # by the paint stack. Measure the burnt area per site, and sample the baked albedo to prove it is dark there.
                burn = accessor(g,blob,attrs[SCORCH]).ravel()[indices].mean(axis=1)
                a,b,c = triangles.transpose(1,0,2)
                area = .5*np.linalg.norm(np.cross(b-a,c-a),axis=1)
                hot = burn >= .35
                if mod in SOOT_SITES:
                    soot_area[mod] += float(area[hot].sum())
                img = mat.get('pbrMetallicRoughness',{}).get('baseColorTexture',{}).get('index')
                if img is not None:
                    lum = _albedo_lum(g,blob,out,g['textures'][img]['source'],accessor(g,blob,attrs['TEXCOORD_0'])[indices].mean(axis=1))
                    # like for like: only pieces that are partly burnt, so dark recesses and pale plates elsewhere do not
                    # move the clean reference
                    if (burn >= .6).any() and (burn <= .01).any():
                        burnt_lum[0] += float((lum[burn >= .6]*area[burn >= .6]).sum()); burnt_lum[1] += float(area[burn >= .6].sum())
                        clean_lum[0] += float((lum[burn <= .01]*area[burn <= .01]).sum()); clean_lum[1] += float(area[burn <= .01].sum())
        if mod.startswith('debris_'):
            if parent.get(i) is None or nodes[parent[i]].get('extras',{}).get('kind')!='drift':
                problems.append(f'{mod} is not attached to a drift pivot')
    missing = blueprint(wreck)-groups.keys()
    if missing:
        problems.append('missing geometry: '+', '.join(sorted(missing)))
    else:
        problems.extend(work_bay_problems(groups,wreck,soot_area))
    if wreck and ('rigged_plate' in groups or any(role not in installed_roles for role in ('buckled','fracture','fragment','exposed_frame','exposed_interior'))):
        problems.append('wreck lacks damage labels or carries the intact lifted panel')
    if not wreck and any(role in installed_roles for role in ('buckled','fracture','fragment')):
        problems.append('intact kit carries wreck geometry')
    if any('fire' in m.get('name','').lower() for m in materials):
        problems.append('yard carries permanent fire')
    if wreck and any(any(m.get('emissiveFactor',[])) and m['name']!='lamp_red' for m in materials):
        problems.append('wreck carries live work lights or windows')

    painted = [m for m in materials if PAINTED.fullmatch(m.get('name',''))]
    if not painted:
        problems.append('no material painted by the neutral stack (shared paint_stack atlases)')
    for steel in painted:
        finish = steel.get('extras',{})
        pbr = steel.get('pbrMetallicRoughness',{})
        refs = (pbr.get('baseColorTexture'),pbr.get('metallicRoughnessTexture'),steel.get('occlusionTexture'),steel.get('normalTexture'))
        if finish.get('authored_look')!=1 or abs(float(finish.get('ao_light',0))-.45)>1e-6 or None in refs:
            problems.append(f'{steel["name"]}: authored finish or complete base/normal/ORM stack missing')
            continue
        images = {g['textures'][ref['index']]['source'] for ref in refs}
        if len(images)!=3 or refs[1]['index']!=refs[2]['index'] and g['textures'][refs[1]['index']]['source']!=g['textures'][refs[2]['index']]['source']:
            problems.append(f'{steel["name"]}: expected three unique maps with shared occlusion and metallic-roughness')
        for i in images:
            label, head, _ = image_head(g,blob,out,i)
            if png_size(head)!=(width,width) or 'bufferView' not in g['images'][i]:
                problems.append(f'{label} is not an embedded {width}x{width} PNG')
    if wreck:
        if not burnt_lum[1] or not clean_lum[1]:
            problems.append('wreck has no baked scorch to measure')
        elif burnt_lum[0]/burnt_lum[1] > .70*clean_lum[0]/clean_lum[1]:
            problems.append('the baked scorch is not darker than the clean metal')
    anchor_rows = []
    counts = Counter()
    dead_lamps = 0
    for i,node in enumerate(nodes):
        if not node.get('name','').startswith('anchor_'):
            continue
        name = node['name']
        e = node.get('extras',{})
        m = e.get('module')
        kind = e.get('kind')
        counts[kind] += 1
        if m not in groups or parent.get(i)!=root_ids[0] or 'mesh' in node:
            problems.append(f'{name} lacks a valid fitted module or root')
            continue
        tri = np.concatenate(groups[m])
        p=world[i][:3,3]
        d=float(min(tri_dist(p,tri[:,0],tri[:,1],tri[:,2])))
        off = not math.isfinite(d) or d>SEAT_TOL
        anchor_rows.append(dict(name=name, module=m, kind=kind, position=p.tolist(), distance=round(d,5), off=off))
        if off:
            problems.append(f'{name} is {d:.3f} units off its housing or frame')
        if kind=='lamp' and e.get('state') not in ('dark','steady','flicker','blink'):
            problems.append(f'{name} missing lamp state')
        dead_lamps += kind=='lamp' and e.get('state')=='dark'
    expected = dict(ANCHORS,hoist=1 if wreck else 2,damage=4 if wreck else 0)
    if counts != Counter(expected) or len({r['name'] for r in anchor_rows})!=sum(counts.values()):
        problems.append(f'anchor inventory differs: {dict(counts)} vs {expected}')
    if dead_lamps != (ANCHORS['lamp']-1 if wreck else 0):
        problems.append(f'{dead_lamps} dead lamps on {code}, wrong damage state')

    animated = defaultdict(dict)
    animations = g.get('animations',[])
    if len(animations)!=1:
        problems.append('expected one simultaneous beacon and drift loop')
    for anim in animations:
        for channel in anim['channels']:
            target=channel['target']
            sampler=anim['samplers'][channel['sampler']]
            output=accessor(g,blob,sampler['output'])
            if not np.isfinite(output).all() or not np.allclose(output[0],output[-1],atol=.001):
                problems.append('motion does not close its loop')
            if np.ptp(output,axis=0).max()>.01:
                animated[target['node']][target['path']]=output
    drift = [i for i,a in animated.items() if {'translation','rotation'}<=a.keys()]
    blinking = [i for i,a in animated.items() if 'scale' in a]
    if len(drift)!=(6 if wreck else 0) or len(blinking)!=(1 if wreck else 5):
        problems.append(f'expected drift and beacon motion, read {len(drift)} drifters and {len(blinking)} beacons')
    if any(nodes[i].get('extras',{}).get('kind')!='lens' for i in blinking):
        problems.append('warning animation moves something other than its lens')

    # Use vertices and edge midpoints for the static silhouette. Loose pieces must also fit
    # their conservative swept spheres around every exported location sample.
    all_tri = np.concatenate([t for group in groups.values() for t in group])
    if not len(all_tri):
        raise ValueError('no triangles in shipyard')
    lo, hi = all_tri.min(axis=(0,1)),all_tri.max(axis=(0,1))
    if not MIN_LENGTH<=hi[0]-lo[0]<=MAX_LENGTH:
        problems.append('yard is outside the station length band')
    directions = np.array([(math.cos(a),math.sin(a)) for a in np.arange(32)*math.tau/32])
    for i in drift:
        m=nodes[i]['name'].removesuffix('_pivot')
        points=np.concatenate(groups[m]).reshape(-1,3)
        reach=1.01*float(np.linalg.norm(points-world[i][:3,3],axis=1).max())
        # The displaced three-way knee is larger than the loose sheet pieces.
        # Both still use their true swept radii for the board-fit check below.
        if reach>(5.5 if m=='debris_0' else 3) or np.ptp(animated[i]['translation'],axis=0).max()>2:
            problems.append(f'{m} drifts too far from its break')
        for c in animated[i]['translation'][::3]:
            static_points.extend(np.column_stack((directions[:,0]*reach+c[0],
                                                  np.full(32,c[1]), directions[:,1]*reach+c[2])))
    fixed=np.concatenate([t for m,group in groups.items() if not m.startswith('debris_') for t in group])
    static_points.append(fixed.reshape(-1,3))
    static_points.append(((fixed+np.roll(fixed,1,axis=1))/2).reshape(-1,3))
    pts=np.vstack(static_points)
    outside,margin=footprint(pts[:,[0,2]])
    if outside or margin<.15:
        problems.append(f'19-hex fit at {BEARING:g} degrees: {outside} samples outside, {margin:.3f} u margin')
    # Mipped BC textures use one byte per pixel per 4x4 block at BC7/BC5 density.
    gpu_geom=sum(bv['byteLength'] for bv in g['bufferViews'] if bv.get('target') in (34962,34963))
    report=dict(problems=problems,notes=notes,triangles=len(all_tri),mesh_nodes=mesh_nodes,
                scorch=dict(burnt_albedo=round(burnt_lum[0]/max(burnt_lum[1],1e-9),4),clean_albedo=round(clean_lum[0]/max(clean_lum[1],1e-9),4),
                            sites={k:round(v,2) for k,v in soot_area.items()}) if wreck else None,
                bounds=[lo.tolist(),hi.tolist()],length=float(hi[0]-lo[0]), clearance=round(margin,3),
                bearing_deg=BEARING,draw_materials=len(materials),maps=formats,anchors=anchor_rows,
                off_hull=sum(r['off'] for r in anchor_rows),drifters=len(drift),animated_beacons=len(blinking),
                atlases=len(painted),
                estimated_vram_bc_mib=round((len(painted)*3*width*width*4/3+gpu_geom)/2**20,2),
                estimated_vram_decoded_mib=round((len(painted)*3*width*width*16/3+gpu_geom)/2**20,2))
    return report


def run(spec, out):
    code=spec['ship']
    path=out/(code+'.glb')
    g, blob=read_glb(path)
    result=inspect(spec,out,g,blob)
    result['glb_bytes']=path.stat().st_size
    with path.open('rb') as source:
        result['glb_sha256']=hashlib.file_digest(source,'sha256').hexdigest()
    result['ok']=not result['problems']
    (out/(code+'_check.json')).write_text(json.dumps(result,indent=2)+'\n',encoding='utf-8')
    for error in result['problems']:
        print('[check] PROBLEM:',error)
    print(f"{'PASS' if result['ok'] else 'FAIL'} {code} prop export: {result['triangles']} tris, "
          f"{result['glb_bytes']/2**20:.2f} MiB GLB, {result['estimated_vram_bc_mib']:.2f} MiB estimated BC VRAM, "
          f"anchor_overlay {result['off_hull']} off hull, {result['clearance']:.2f} u sampled edge clearance")
    return int(not result['ok'])
