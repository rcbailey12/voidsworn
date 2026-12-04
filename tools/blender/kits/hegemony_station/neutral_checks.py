"""Read the three station exports with the recipe checkers, not the Blender scene."""
import argparse
from collections import Counter
import copy
import hashlib
import io
import json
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
import neutral_finish_check as N
from neutral_surface import PERIOD_WORLD, PATCH

ASSETS = ('station_T2','station_outpost','station_T2_broken')
ROLES = ('albedo','normal','orm')
TOLERANCE = .075  # world units, tighter than the usual 1.2 percent ship gate
# RGB reference of the weather-only period, independent of the painter. Comparing
# with the live generator would pass if it started drawing false joints again.
WEATHER_RGB = {
    'albedo': 'b4f34ca83e263dd9aa309ad8b59c1ebb37f021746bdc32c4cb74faf3633b80a0',
    'normal': 'cc378afe9acf3ae3e0c22e5f479fa570a15fa3579b27bb1da111ecd0ed0b89a3',
    'orm': '10613634bc1e0433afa71bc18a90b03a7ee4e6cebebefd0b310d80ca60bfe20a',
}
# Measured from the baked run 5 GLBs at 30afa5ff. Round up, never down.
RUN5_DETAIL = dict(normal=2.754, albedo=.144, rough=.149)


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


def skin_material(g):
    return next(m for m in g['materials'] if m['name']=='station_neutral_skin')


def weather_problems(g, blob):
    """Only the weathering maps may be projected across unbroken metal."""
    problems, checked = [], set()
    for mat in g['materials']:
        name = mat['name']
        if name != 'station_neutral_skin' and not name.startswith('station_in_'):
            continue
        for role, slot in pbr(mat).items():
            if slot is None or (role, slot['index']) in checked:
                continue  # verify() requires every map
            checked.add((role, slot['index']))
            with Image.open(io.BytesIO(image(g,blob,slot))) as im:
                width, height = im.size
                repeat_world = PERIOD_WORLD*(width//PATCH)
                if role=='albedo':
                    rows = N.albedo_noise(im, repeat_world)
                    problems.extend(f'{name} {p}' for p in N.problems(rows))
                problems.extend(f'{name} {p}' for p in N.grain_problems(im, repeat_world, role))
                period = im.crop((0,0,PATCH,PATCH)).convert('RGB')
                strip = np.tile(np.asarray(period),(1,width//PATCH,1))
                if (hashlib.sha256(period.tobytes()).hexdigest()!=WEATHER_RGB[role]
                    or any(not np.array_equal(np.asarray(im.crop((0,y,width,y+PATCH)).convert('RGB')),strip)
                           for y in range(0,height,PATCH))):
                    problems.append(f'{name} {role} contains paint outside the weather-only tile')
    return problems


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
        if 'COLOR_0' not in attrs or g['materials'][prim['material']]['name']!='station_neutral_skin':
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
        if name=='station_neutral_skin':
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
    # All exterior metal uses this one repeating set, including the bolted
    # fittings. A full period is the correct domain, not a clamped 0..1 atlas UV.
    maps = pbr(skin_material(g))
    for role,slot in maps.items():
        if slot is None:
            raise ValueError('missing exported skin '+role)
        (folder/f'{folder.name}_hull_{role}.png').write_bytes(image(g,blob,slot))
    cfg = folder/'station_detail_config.json'
    cfg.write_text(json.dumps(dict(faction='neutral station',surface_detail=RUN5_DETAIL))+'\n',encoding='utf-8')
    return D.main(folder,folder.name,cfg,masks={'hull': np.ones((D.REF,D.REF))})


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
    for i,n in enumerate(g['nodes']):
        if 'mesh' not in n:
            continue
        for p in g['meshes'][n['mesh']]['primitives']:
            a = p['attributes']; m = g['materials'][p['material']]; name = m['name']
            points = X.accessor(g,blob,a['POSITION']) @ W[i][:3,:3].T + W[i][:3,3]
            indices = X.accessor(g,blob,p['indices']).ravel().reshape(-1,3)
            seen[name] += len(indices)
            meshes.append(points)
            if 'drifting_fragments' in n['name']:
                drift.append(points)
            else:
                structural.append(points)
            if name in inside or name == 'station_neutral_skin':
                require('TEXCOORD_0' in a and 'NORMAL' in a,'missing UVs or normals on '+name)
            if name == 'station_neutral_skin':
                require('COLOR_0' in a,'the station skin lost its authored wear and material value layout')
            if name not in inside and 'drifting_fragments' not in n['name']:
                skin.append(points[indices])
    require(bool(meshes) and all(seen[k]>100 for k in inside),'missing modeled inside faces')
    require(seen['station_neutral_skin']>1000,'no neutral exterior')
    if not structural or not skin:
        return probs+['missing fixed structure or anchor surface'],{}
    b = np.concatenate(structural); span = np.ptp(b,axis=0)
    expected_band = 4096 if max(span)>=21 else 2048 if max(span)>=6.5 else 1024
    require(pilot.get('map_band')==expected_band,'map band does not match the exported station span')
    if code != 'station_outpost':
        installed = json.loads((REPO/'docs/shots/look_bench/station/production_checks.json').read_text(encoding='utf-8'))
        require(np.allclose(span,installed['bounds'],atol=.2,rtol=0),'changed the installed T2 span')
    else:
        require(20<max(span)<40,'outpost no longer matches the compact fitting scale')
    for m in g['materials']:
        name = m['name']
        if name not in inside and name != 'station_neutral_skin':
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
        points.append(dict(name=name,kind=kind,distance=dist if np.isfinite(dist) else None))
    counts = Counter(p['kind'] for p in points)
    require(all(counts[k]>=n for k,n in {'breach':9,'board':2,'light':3,'rcs':4}.items()),'missing station anchor roles')
    if code == ASSETS[2]:
        drift_channels = [ch['target'] for anim in g.get('animations',[]) if 'drift' in anim.get('name','').lower()
                          for ch in anim['channels']]
        drift_clip = any(t['path']=='rotation' and g['nodes'][t['node']]['name']=='station_debris_drift' for t in drift_channels)
        require(pilot.get('removed_ring_slots')==[6,7,8,9] and drift and drift_clip,
                'missing contiguous snapped arc or animated debris')
        if drift:
            radius = np.linalg.norm(np.concatenate(drift)[:,[0,2]],axis=1).max()
            # Rotation about the station axis cannot change the fragment reach.
            require(radius <= 17.0*W[root_id][0,0],'wreck drift leaves original bearing radius')
    else:
        require(not drift and pilot.get('removed_ring_slots')==[],'wreck geometry leaked into an intact build')
    return probs,dict(span=span.tolist(),map_band=expected_band,inside_triangles=sum(seen[k] for k in inside),
                      anchors=points,off_hull=sum(q['distance'] is None or q['distance']>TOLERANCE for q in points))


def export(folder, baseline=None, selftest=False):
    folder = Path(folder); code = folder.name
    g,blob = glb(folder)
    probs,report = verify(code,g,blob)
    manifest = json.loads((folder/'manifest.json').read_text(encoding='utf-8'))
    joint_problems, joint_counts = joint_geometry(code,g,blob,manifest.get('lap_joints',0))
    probs.extend(joint_problems)
    probs.extend(weather_problems(g,blob))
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
        N.selftest()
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
                          if bad['materials'][p['material']]['name']=='station_neutral_skin')
                pi['attributes'].pop('COLOR_0')
            else:
                skin_material(bad).pop('normalTexture')
            findings,_ = verify(code,bad,blob)
            wanted = {'anchor off hull':'is off the exterior','missing interior labels':'interior material roles',
                      'wrong scale':'span' if code!=ASSETS[1] else 'compact fitting scale',
                      'missing normal map':'missing normal','missing wear':'lost its authored wear'}[name]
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
        bad = copy.deepcopy(g)
        slot = pbr(skin_material(bad))['albedo']
        with Image.open(io.BytesIO(image(bad,blob,slot))) as im:
            im.paste((12,12,12),(24,40,im.width-24,47))
            fake = io.BytesIO()
            im.save(fake,format='PNG')
        source = bad['textures'][slot['index']]['source']
        bad['images'][source]['bufferView'] = len(bad['bufferViews'])
        bad['bufferViews'].append(dict(byteOffset=len(blob),byteLength=fake.getbuffer().nbytes))
        if not weather_problems(bad,blob+fake.getvalue()):
            probs.append('selftest accepted a texture-only seam')
        else:
            rejected.append('texture-only seam')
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
        prims[:] = [p for p in prims if bad['materials'][p['material']]['name']!='station_neutral_skin']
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
