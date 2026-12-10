"""Read the three station exports with the recipe checkers, not the Blender scene."""
import argparse
from collections import Counter
import copy
import hashlib
import io
import json
import os
from pathlib import Path
import sys

import numpy as np
from PIL import Image

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[3]
sys.path.insert(0,str(REPO/'tools/recipe'))
sys.path.insert(0,str(HERE.parent/'shared'))
import check_export as X
import detail_check as D
import re
from neutral_surface import DETAIL_FLOOR

ASSETS = ('station_T2','station_outpost','station_T2_broken')
ROLES = ('albedo','normal','orm')
TOLERANCE = .075  # world units, tighter than the usual 1.2 percent ship gate


def glb(folder):
    path = folder / (folder.name+'.glb')
    return X.read_glb(path)


def image(g,blob,slot):
    source = g['textures'][slot['index']]['source']
    v = g['bufferViews'][g['images'][source]['bufferView']]
    offset = v.get('byteOffset',0)
    return blob[offset:offset+v['byteLength']]


def pbr(mat):
    p = mat.get('pbrMetallicRoughness',{})
    return dict(albedo=p.get('baseColorTexture'),normal=mat.get('normalTexture'),orm=p.get('metallicRoughnessTexture'))


# Run 7 (issue 2924): the outside metal is the ships' own paint stack, baked per atlas group as
# <code>_g<i>_(hull|parts)_mat by shared/prop_finish.py. The old quiet-field check (no grain, mottle or
# seam in a flat swatch) is gone with the flat swatch: wear, grain and rivets are the point now.
SCORCH = '_PS_SCORCH'


def painted(code):
    return re.compile(re.escape(code)+r'_g(\d+)_(hull|parts)_mat')


def skin_names(g, code):
    return [m['name'] for m in g['materials'] if painted(code).fullmatch(m['name'])]


def skin_material(g, code=None):
    code = code or next(n['name'] for n in g['nodes'] if n['name'] in ASSETS)
    return next(m for m in g['materials'] if painted(code).fullmatch(m['name']))


def joint_shells(points, faces):
    """Recover connected pieces from indexed faces, welding normal/UV splits."""
    points, remap = np.unique(points,axis=0,return_inverse=True)
    faces = remap[faces]
    parent = list(range(len(points)))

    def root(i):
        while parent[i] != i:
            parent[i] = parent[parent[i]]
            i = parent[i]
        return i

    for a,b,c in faces:
        rb, rc = root(b), root(c)
        parent[rb] = parent[rc] = root(a)
    shells = {}
    for face in faces:
        shells.setdefault(root(face[0]),[]).append(face)
    return points, shells.values()


def joint_geometry(code, g, blob, lap_count):
    """Every painted lap, stitch and fastener must survive as a solid in the GLB."""
    shape = {(8,12):'lap', (12,20):'fastener', (10,16):'weld'}
    W, parents = X.world_matrices(g)
    nodes = [(i,n) for i,n in enumerate(g['nodes']) if n['name']==code+'_joints' and 'mesh' in n]
    if len(nodes)!=1 or nodes[0][0] not in parents or g['nodes'][parents[nodes[0][0]]]['name']!=code:
        return ['joint paint has no unique exported joint mesh under the station root'],{}
    i,node = nodes[0]
    counts = Counter()
    problems = []
    for prim in g['meshes'][node['mesh']]['primitives']:
        attrs = prim['attributes']
        if not painted(code).fullmatch(g['materials'][prim['material']]['name']):
            problems.append('joint mesh lost its fitted metal paint')
        points = X.accessor(g,blob,attrs['POSITION']) @ W[i][:3,:3].T + W[i][:3,3]
        faces = X.accessor(g,blob,prim['indices']).reshape(-1,3)
        points, shells = joint_shells(points,faces)
        for shell in shells:
            ids = np.unique(shell)
            role = shape.get((len(ids),len(shell)))
            if not role:
                counts['unrecognized'] += 1
                continue
            vertices = points[ids]
            edges = Counter(tuple(sorted((a,b))) for u,v,w in shell for a,b in ((u,v),(v,w),(w,u)))
            thickness = np.linalg.svd(vertices-vertices.mean(0),compute_uv=False)[-1]/np.sqrt(len(ids))
            if set(edges.values())!={2} or thickness<.008:
                if not any('closed mesh relief' in p for p in problems):
                    problems.append(f'painted {role} has no closed mesh relief near {vertices.mean(0).round(3).tolist()}')
            counts[role] += 1
    if not lap_count or counts != {'lap':lap_count, 'fastener':4*lap_count, 'weld':6*lap_count}:
        problems.append(f'joint geometry does not match {lap_count} fitted laps: {dict(counts)}')
    return problems, dict(counts)


def emission_peak(mat):
    strength = mat.get('extensions',{}).get('KHR_materials_emissive_strength',{}).get('emissiveStrength',1)
    return max(mat.get('emissiveFactor',[0,0,0]))*strength


def port_geometry(code, g):
    """Audit the actual frame and glass triangles and the exported linear lamp budget."""
    ports = [n for n in g['nodes'] if n['name']==code+'_ports' and 'mesh' in n]
    if len(ports)!=1:
        return ['missing the modeled window port mesh'],{}
    problems = []
    peaks = {m['name']:emission_peak(m) for m in g['materials'] if m['name'].startswith('station_lamp_')}
    if not peaks or max(peaks.values())>.45 or any('emissiveTexture' in m for m in g['materials']):
        problems.append('station lamps exceed the flat window emission budget (0.45 linear)')
    counts = Counter()
    frame_tri = 0
    for prim in g['meshes'][ports[0]['mesh']]['primitives']:
        name = g['materials'][prim['material']]['name']
        tri = g['accessors'][prim['indices']]['count']//3
        if painted(code).fullmatch(name):
            frame_tri += tri
        else:
            if name not in peaks or tri%12:
                problems.append('window panes are not separate modeled bays')
            counts[name] += tri//12
    total = sum(counts.values())
    if total<200 or frame_tri!=32*total:
        problems.append('window panes lost their one-to-one modeled metal bezels')
    dark = counts['station_lamp_dark']
    if code==ASSETS[2]:
        if not .80*total <= dark < total or not 0 < peaks.get('station_lamp_cold',0) <= .15:
            problems.append('wreck should have mostly dark bays and a few dim cold ports')
    elif not .25*total <= dark < .60*total or not counts['station_lamp_warm'] or not counts['station_lamp_warm_dim']:
        problems.append('intact ports need a mix of dark, dim, and warm bays')
    return problems,dict(bezels=frame_tri//32,panes=dict(counts),emission_peaks=peaks)


def detail(folder):
    folder = Path(folder)
    g,blob = glb(folder)
    # Use the visible-UV weights from the stage 5 scene, with the exact
    # embedded export pixels. An unused atlas swatch cannot pass the check.
    # Each atlas group is measured on its exported maps, weighted by the visible texels the bake saved.
    # The station keeps its higher run 5 floor over the shared neutral (Meridian) floor.
    code = folder.name; floors,_,_ = D.floors_for(dict(faction='neutral')); rows = []
    floors = {k: max(floors[k], DETAIL_FLOOR[k]) for k in D.KEYS}
    for m in g['materials']:
        hit = painted(code).fullmatch(m['name'])
        if not hit:
            continue
        cell = f'{code}_g{hit.group(1)}'
        for role,slot in pbr(m).items():
            if slot is None:
                raise ValueError(f'missing exported {m["name"]} {role}')
            (folder/f'{cell}_{hit.group(2)}_{role}.png').write_bytes(image(g,blob,slot))
    for w in sorted(folder.glob(code+'_g*_weights.npz')):
        with np.load(w) as weights:
            r = D.measure(str(folder),w.name[:-len('_weights.npz')],masks={k:weights[k] for k in weights.files})
        if r:
            rows.append(r)
    if not rows:
        print('FAIL',code,'detail check: no measured atlas group'); return 1
    t = sum(r['texels'] for r in rows); got = {k: sum(r[k]*r['texels'] for r in rows)/t for k in D.KEYS}
    low = [k for k in D.KEYS if got[k] < floors[k]]
    line = ', '.join('%s %.3f (floor %.3f)' % (k,got[k],floors[k]) for k in D.KEYS)
    (folder/'detail_check.json').write_text(json.dumps(dict(verdict='FAIL' if low else 'PASS',floors=floors,measured=got,
        groups=len(rows),texels=t),indent=1)+'\n',encoding='utf-8')
    print(('FAIL' if low else 'PASS'),code,'detail check:',line,f'over {len(rows)} atlas groups')
    return 1 if low else 0


def cost(g,blob):
    textures,bc,rgba = [],0,0
    for im in g['images']:
        v = g['bufferViews'][im['bufferView']]; at = v.get('byteOffset',0)
        w,h = Image.open(io.BytesIO(blob[at:at+v['byteLength']])).size
        # Same conservative 8-bit BC5/BC7 block byte rate, compared on both sides.
        b,r = 0,0; u,vv = w,h
        while True:
            b += ((u+3)//4)*((vv+3)//4)*16; r += u*vv*4
            if u==vv==1:
                break
            u,vv = max(1,u//2),max(1,vv//2)
        bc += b; rgba += r
        textures.append([w,h])
    prim = [p for m in g['meshes'] for p in m['primitives']]
    access = {i for p in prim for i in [p['indices'],*p['attributes'].values()]}
    views = {g['accessors'][i]['bufferView'] for i in access}
    return dict(triangles=sum(g['accessors'][p['indices']]['count']//3 for p in prim),
        surfaces=len(prim),textures=len(textures),texture_dimensions=textures,
        bc_mip_bytes=bc,rgba8_mip_bytes=rgba,glb_geometry_bytes=sum(g['bufferViews'][i]['byteLength'] for i in views))


def verify(code,g,blob):
    probs = []
    def require(ok,problem):
        if not ok:
            probs.append(problem)
    roots = [(i,n) for i,n in enumerate(g['nodes']) if n['name']==code]
    if len(roots)!=1:
        return ['missing unique named station root'],{}
    root_id,root = roots[0]
    W,parents = X.world_matrices(g)
    ex = root.get('extras',{})
    pilot = ex.get('station_pilot',{})
    require(pilot.get('status')=='pilot bake, not installed' and 'translation' not in root and 'rotation' not in root,
            'pilot label or original station origin missing')
    require(pilot.get('generate_lods') is True and .35 <= pilot.get('finish',{}).get('ao_light',0) <= .55,
            'missing import LOD or calibrated AO intent')
    require(pilot.get('finish',{}).get('authored_look')==1,'not an authored look')
    d = ex.get('voidsworn_destruct',{})
    inside = d.get('interior_roles',{})
    require(d.get('interior_kit')==2 and d.get('version')==1 and len(d.get('seams',[]))>=3,
            'missing V2 spaces or damage seams')
    require(set(inside.values())=={'wall','deck','frame','machinery'} and set(inside)==set(d.get('interior_materials',[])),
            'missing or inconsistent interior material roles')
    for seam in d.get('seams',[]):
        require(len(seam.get('p',[])) == len(seam.get('n',[])) == 3 and abs(np.linalg.norm(seam['n'])-1)<1e-5,
                'invalid damage seam plane')
    seen = Counter(); meshes = []; skin = []; structural = []; drift = []
    scorch_areas = np.zeros(2)
    for i,n in enumerate(g['nodes']):
        if 'mesh' not in n:
            continue
        for p in g['meshes'][n['mesh']]['primitives']:
            a = p['attributes']; m = g['materials'][p['material']]; name = m['name']
            points = X.accessor(g,blob,a['POSITION']) @ W[i][:3,:3].T + W[i][:3,3]
            indices = X.accessor(g,blob,p['indices']).ravel().reshape(-1,3)
            seen[name] += len(indices)
            meshes.append(points)
            if n['name'].endswith(('_drifting_fragments','_displaced_ring')):
                drift.append(points)
            else:
                structural.append(points)
            skin_mat = bool(painted(code).fullmatch(name))
            if skin_mat:
                name = 'skin'
                seen[name] += len(indices)
            if name in inside or skin_mat:
                require('TEXCOORD_0' in a and 'NORMAL' in a,'missing UVs or normals on '+m['name'])
            if skin_mat and 'TEXCOORD_0' in a:
                uv = X.accessor(g,blob,a['TEXCOORD_0'])
                require(np.isfinite(uv).all() and uv.min()>=-.001 and uv.max()<=1.001,m['name']+' reads outside its baked atlas')
            if skin_mat and code==ASSETS[2] and SCORCH in a and not n['name'].endswith(('_drifting_fragments','_displaced_ring')):
                # Run 7: the wound contract's scorch (faction_looks.json "_neutral"), exported as the burn the paint stack
                # baked. The two attached ring mouths are on opposite sides of the GLB Z axis: both need a wide shoulder.
                burn = X.accessor(g,blob,a[SCORCH]).ravel()[indices].mean(axis=1)
                tris = points[indices[burn>=.35]]
                aa,bb,cc = tris.transpose(1,0,2)
                sides = tris[:,:,2].mean(1)>0
                areas = .5*np.linalg.norm(np.cross(bb-aa,cc-aa),axis=1)
                scorch_areas += np.bincount(sides,weights=areas,minlength=2)
            if name not in inside and not n['name'].endswith(('_drifting_fragments','_displaced_ring')):
                skin.append(points[indices])
    require(bool(meshes) and all(seen[k]>100 for k in inside),'missing modeled inside faces')
    require(seen['skin']>1000,'no neutral exterior painted by the ships\' paint stack')
    if not structural or not skin:
        return probs+['missing fixed structure or anchor surface'],{}
    b = np.concatenate(structural); span = np.ptp(b,axis=0)
    expected_band = 4096 if max(span)>=21 else 2048 if max(span)>=6.5 else 1024
    expected_band = int(os.environ.get('STATION_MAP_RES', expected_band))  # cloud preview bakes only
    require(pilot.get('map_band')==expected_band,'map band does not match the exported station span')
    if code != 'station_outpost':
        installed = json.loads((REPO/'docs/shots/look_bench/station/production_checks.json').read_text(encoding='utf-8'))
        require(np.allclose(span,installed['bounds'],atol=.2,rtol=0),'changed the installed T2 span')
    else:
        require(20<max(span)<40,'outpost no longer matches the compact fitting scale')
    for m in g['materials']:
        name = m['name']
        if name not in inside and not painted(code).fullmatch(name):
            require(name.startswith('station_lamp_'),'non-neutral material '+name)
            continue
        for role,slot in pbr(m).items():
            if slot is None:
                require(False,f'{name} missing {role}')
                continue
            im = Image.open(io.BytesIO(image(g,blob,slot)))
            require(im.size==(expected_band,)*2 if name not in inside else im.size==(1024,)*2,'incorrect map size on '+name)
            require(im.format=='PNG' or role=='albedo',f'{name} {role} is not lossless PNG')
        orm = pbr(m)['orm'] or {}
        require(bool(orm) and m.get('occlusionTexture',{}).get('index')==orm.get('index'),name+' does not use packed AO')
        if name in inside:
            require(max(m['pbrMetallicRoughness'].get('baseColorFactor',[1,1,1])[:3]) <= .22,
                    name+' exceeds the shared wall value cap')
    tri = np.concatenate(skin); lo = tri.min(1); hi = tri.max(1)
    points = []
    for i,n in enumerate(g['nodes']):
        name = n['name']
        if not name.startswith('hp_'):
            continue
        p = W[i][:3,3]
        ok = np.all((lo <= p + TOLERANCE) & (hi >= p - TOLERANCE),axis=1)
        candidates = tri[ok]
        dist = float(np.min(X.tri_dist(p,*candidates.transpose(1,0,2)))) if len(candidates) else float('inf')
        kind = n.get('extras',{}).get('kind')
        require(parents.get(i)==root_id and kind==name.split('_')[1],name+' missing its root or role')
        require(dist<=TOLERANCE,name+' is off the exterior')
        points.append(dict(name=name,kind=kind,position=p.tolist(),off=dist>TOLERANCE,
                           distance=dist if np.isfinite(dist) else None))
    counts = Counter(p['kind'] for p in points)
    require(all(counts[k]>=n for k,n in {'breach':9,'board':2,'light':3,'rcs':4}.items()),'missing station anchor roles')
    if code == ASSETS[2]:
        drift_channels = [ch['target'] for anim in g.get('animations',[]) if 'drift' in anim.get('name','').lower()
                          for ch in anim['channels']]
        drift_clip = any(t['path']=='rotation' and g['nodes'][t['node']]['name']=='station_debris_drift' for t in drift_channels)
        require(pilot.get('removed_ring_slots')==[6,7,8,9] and drift and drift_clip,
                'missing contiguous snapped arc or animated debris')
        detached = [(i,n) for i,n in enumerate(g['nodes']) if n['name']==code+'_displaced_ring' and 'mesh' in n]
        require(len(detached)==1 and g['nodes'][parents.get(detached[0][0],0)]['name']=='station_debris_drift',
                'missing the displaced ring section')
        require(np.all(scorch_areas>17),'an attached ring break lacks broad surface scorch')
        if drift:
            radius = np.linalg.norm(np.concatenate(drift)[:,[0,2]],axis=1).max()
            # Rotation about the station axis cannot change the fragment reach.
            require(radius <= 17.0*W[root_id][0,0],'wreck drift leaves original bearing radius')
    else:
        require(not drift and pilot.get('removed_ring_slots')==[],'wreck geometry leaked into an intact build')
    return probs,dict(span=span.tolist(),map_band=expected_band,inside_triangles=sum(seen[k] for k in inside),
                      anchors=points,scorch_area=round(float(scorch_areas.sum()),2),
                      scorch_area_by_end=scorch_areas.round(2).tolist(),
                      off_hull=sum(q['distance'] is None or q['distance']>TOLERANCE for q in points))


def export(folder, baseline=None, selftest=False):
    folder = Path(folder); code = folder.name
    g,blob = glb(folder)
    probs,report = verify(code,g,blob)
    manifest = json.loads((folder/'manifest.json').read_text(encoding='utf-8'))
    joint_problems, joint_counts = joint_geometry(code,g,blob,manifest.get('lap_joints',0))
    probs.extend(joint_problems)
    port_problems, report['window_ports'] = port_geometry(code,g)
    probs.extend(port_problems)
    report['joint_components'] = joint_counts
    path = folder/(code+'.glb')
    sha = hashlib.sha256(path.read_bytes()).hexdigest()
    if manifest.get('glb_sha256') != sha:
        probs.append('manifest names a different pilot export')
    for source,expected in manifest['source'].items():
        if hashlib.sha256((REPO/source).read_bytes()).hexdigest() != expected:
            probs.append('source hash changed after export: '+source)
    if selftest and not probs:
        rejected = []
        for name in ('anchor off hull','missing normal map','missing wear','missing interior labels','wrong scale'):
            bad = copy.deepcopy(g)
            if name == 'anchor off hull':
                next(n for n in bad['nodes'] if n['name'].startswith('hp_board'))['translation'] = [999,0,0]
            elif name == 'missing interior labels':
                next(n for n in bad['nodes'] if n['name']==code)['extras']['voidsworn_destruct']['interior_roles'].clear()
            elif name == 'wrong scale':
                next(n for n in bad['nodes'] if n['name']==code)['scale'] = [.1]*3
            elif name == 'missing wear':
                pi = next(p for m in bad['meshes'] for p in m['primitives']
                          if painted(code).fullmatch(bad['materials'][p['material']]['name']))
                pi['attributes'].pop('TEXCOORD_0')
            else:
                skin_material(bad,code).pop('normalTexture')
            findings,_ = verify(code,bad,blob)
            wanted = {'anchor off hull':'is off the exterior','missing interior labels':'interior material roles',
                      'wrong scale':'span' if code!=ASSETS[1] else 'compact fitting scale',
                      'missing normal map':'missing normal','missing wear':'missing UVs'}[name]
            if not any(wanted in s for s in findings):
                probs.append('selftest failed to reject '+name)
            else:
                rejected.append(name)
        bad = copy.deepcopy(g)
        next(n for n in bad['nodes'] if n['name']==code+'_joints')['scale'] = [1,0,1]
        findings,_ = joint_geometry(code,bad,blob,manifest['lap_joints'])
        if not any('closed mesh relief' in p or 'joint geometry does not match' in p for p in findings):
            probs.append('selftest accepted joint paint on flattened geometry')
        else:
            rejected.append('flattened painted joints')
        if code == ASSETS[2]:
            bad = copy.deepcopy(g)
            for m in bad['meshes']:
                for p in m['primitives']:
                    p['attributes'].pop(SCORCH,None)
            if not any('broad surface scorch' in p for p in verify(code,bad,blob)[0]):
                probs.append('selftest accepted a wreck with no scorch')
            else:
                rejected.append('wreck without scorch')
        bad = copy.deepcopy(g)
        lamp = next(m for m in bad['materials'] if emission_peak(m)>0)
        lamp['emissiveFactor'] = [1,1,1]
        if not any('emission budget' in p for p in port_geometry(code,bad)[0]):
            probs.append('selftest accepted an overbright port')
        else:
            rejected.append('overbright port')
        bad = copy.deepcopy(g)
        port = next(n for n in bad['nodes'] if n['name']==code+'_ports')
        prims = bad['meshes'][port['mesh']]['primitives']
        prims[:] = [p for p in prims if not painted(code).fullmatch(bad['materials'][p['material']]['name'])]
        if not any('modeled metal bezels' in p for p in port_geometry(code,bad)[0]):
            probs.append('selftest accepted ports without metal frames')
        else:
            rejected.append('missing port bezels')
        report['planted_faults'] = rejected
    report.update(cost(g,blob),glb_bytes=path.stat().st_size,glb_sha256=sha,ok=not probs,problems=probs)
    if baseline:
        report['installed_T2'] = dict(cost(*X.read_glb(baseline)),glb_bytes=Path(baseline).stat().st_size)
    (folder/'export_check.json').write_text(json.dumps(report,indent=2)+'\n',encoding='utf-8')
    print(('FAIL' if probs else 'PASS'),code,'station export:', '; '.join(probs) or
          f"{report['triangles']} triangles, {report['glb_bytes']} bytes, {report['off_hull']} anchors off hull")
    return 1 if probs else 0


def export_cli(argv):
    arg = argparse.ArgumentParser()
    arg.add_argument('folder',type=Path)
    arg.add_argument('--baseline',type=Path)
    arg.add_argument('--selftest',action='store_true')
    a = arg.parse_args(argv)
    return export(a.folder,a.baseline,a.selftest)
