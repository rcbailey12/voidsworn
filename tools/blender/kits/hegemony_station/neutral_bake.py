"""Build the three 2486 pilot GLBs in scratch. This route cannot install assets."""
import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import random
import sys

import bpy
from mathutils import Matrix, Vector
from mathutils.bvhtree import BVHTree

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[3]
sys.path[:0] = [str(HERE), str(HERE.parent/'shared'), str(HERE.parent/'../build_sheets')]
sys.path.insert(0,str(REPO/'tools/recipe'))
import detail_check
import interior_kit as IK
import prop_finish
from wreck_kit import torn_skin
import outpost
from parts import Parts
import review
from scale import contract
import neutral_surface as S

CODES = ('station_T2','station_outpost','station_T2_broken')
STATION_GROUPS = int(os.environ.get('STATION_ATLAS_GROUPS', '4'))
BAKE_SAMPLES = int(os.environ.get('STATION_BAKE_SAMPLES', '8'))
LOST = (6,7,8,9)
R0 = 290


def ring_angle(index):
    return math.radians(R0+320*index/11)


def frame(pos, angle):
    return Matrix.Translation(Vector(pos)) @ Matrix.Rotation(angle,4,'Z')


def lap(p, center, angle, width, height, marking=None):
    """Shallow real plate, seated fasteners and short stitch welds; x is outward."""
    p.matrix = frame(center,angle)
    p.box((.018,0,0),(.078,width,height),'lap')
    if marking:
        p.box((.058,0,0),(.012,width*.53,height*.50),marking)
    for y in (-.40*width,.40*width):
        for z in (-.36*height,.36*height):
            p.rod((.052,y,z),(.085,y,z),.043,'fastener',n=6)
    for z in (-height*.49,height*.49):
        for j in (-1,0,1):
            y = j*width*.22
            p.rod((.015,y-width*.07,z),(.015,y+width*.07,z),.026,'weld',n=5)
    p.matrix = Matrix.Identity(4)


def dress(root, move, variant):
    wreck, small = variant == CODES[2], variant == CODES[1]
    drums = outpost.DRUMS if small else review.D.DRUMS
    arms = outpost.ARMS if small else review.D.ARMS
    holes = outpost.BREACH if small else review.D.BREACHES
    zones = ('lap','fastener','weld','scar','edge','frame','rack','deck','plate','plant','hazard','stencil')
    placeholder = bpy.data.materials.new('pilot_dressing')
    p = Parts(dict.fromkeys(zones,placeholder))
    lap_count = 0

    def fitted_lap(center, angle, width, height, marking=None):
        nonlocal lap_count
        lap(p,center,angle,width,height,marking)
        lap_count += 1

    for i,d in enumerate(drums):
        p.record(f'core_cladding_{i+1:02d}','lap_plate','pressure drum laps and bolted collars')
        radius,z,h = d['radius'],d['bottom'],d['height']
        for deg in range(17+(i%2)*12,360,45 if not small else 60):
            hole = holes.get(i, (-70,4.8) if not small and i==8 else None)
            if hole and abs((deg-hole[0]+180)%360-180) < math.degrees(hole[1]/radius)*.72+8:
                continue
            if not small and i == review.D.VIEWPORT['deck'] and abs((deg+108+180)%360-180)<38:
                continue
            a = math.radians(deg)
            fitted_lap(((radius-.02)*math.cos(a),(radius-.02)*math.sin(a),z+h*.51),a,.95,h*.45,
                       'stencil' if i in (2,6) and 110<deg<220 else None)
        # V2 modeled equipment, not the old plain blocks. The axial shaft remains clear.
        p.record(f'core_plant_{i+1:02d}','interior_plant','paired turbine housings with ribbed collars and brackets')
        for j in range(4):
            a = j*math.pi/2+.37
            p.matrix = frame((radius*.47*math.cos(a),radius*.47*math.sin(a),z+h*.26),a)
            for verts, faces in (IK.tube((0,0,0),(0,0,h*.56),h*.14,n=12),
                                 IK.ring((0,0,h*.12),(0,0,1),h*.18,.065,.055,n=12),
                                 IK.ring((0,0,h*.48),(0,0,1),h*.18,.065,.055,n=12)):
                p.mesh('v2_turbine',verts,faces,'plant',True)
            for dy in (-.24,.24):
                p.box((0,dy,.02),(h*.37,.12,.16),'frame',True)
        p.matrix = Matrix.Identity(4)
    for i,arm in enumerate(arms):
        p.record(f'arm_dressing_{i+1}','dock_plate','dock service plates and fitted service racks')
        a = math.radians(arm['angle'])
        xf = frame((arm['root']*math.cos(a),arm['root']*math.sin(a),arm['z']),a)
        length = arm['tip']-arm['root']-(1 if small else 1.2)
        if not small and i == 3:
            continue  # the bent and open stub keeps its original clear mouth
        for frac in (.25,.50,.72):
            # The planar pressure sides are at y=+/- half width. Fit from the inside of the seam.
            for side in (-1,1):
                center = xf @ Vector((length*frac,side*(arm['width']*.52+.048),arm['width']*.155))
                fitted_lap(center,a+side*math.pi/2,min(1.2,length*.20),arm['width']*.22,
                           'hazard' if frac==.72 else None)
            p.matrix = xf
            x = length*frac
            for dy in (-.22,.22):
                vv,ff = IK.tube((x-.29,dy,-arm['width']*.16),(x+.29,dy,-arm['width']*.16),.105,n=10)
                p.mesh('v2_dock_service',vv,ff,'plant',True)
        p.matrix = Matrix.Identity(4)
    if not small:
        r = review.D.RING
        for i in range(r['slots']):
            if wreck and i in LOST:
                continue
            p.record(f'ring_dressing_{i:02d}','ring_lap','riveted weather flanges and ribbed habitat fittings')
            for f in (.16,.36,.61,.83):
                a = ring_angle(i+f)
                radius = r['outer']+.022
                fitted_lap((radius*math.cos(a),radius*math.sin(a),r['bottom']+.39),a,.83,.41)
                p.matrix = frame(((r['inner']+.48)*math.cos(a),(r['inner']+.48)*math.sin(a),r['bottom']+.55),a)
                for height in (0,.26,.52):
                    p.box((0,0,height),(.32,.55,.11),'rack',True)
                for y in (-.24,.24):
                    p.rod((-.1,y,-.15),(-.1,y,.65),.042,'frame',n=6,inside=True)
            p.matrix = Matrix.Identity(4)
    # Face-mounted service plates on the spires follow the existing stiles and rings.
    towers = ([dict(x=outpost.TOWER['dist']*math.cos(math.radians(outpost.TOWER['angle'])),
               y=outpost.TOWER['dist']*math.sin(math.radians(outpost.TOWER['angle'])),
               base=outpost.TOWER['base'], height=outpost.TOWER['height'])] if small else review.D.TOWERS)
    for i,t in enumerate(towers):
        p.record(f'spire_dressing_{i+1}','spire_lap','raised inspection metal between collar shoulders')
        for j in range(4):
            radius = (.75 if small else 1.05 if i==0 else .85)*(1-.085*j)
            for a in (.54,2.14,3.92,5.40):
                fitted_lap((t['x']+(radius-.025)*math.cos(a),t['y']+(radius-.025)*math.sin(a),
                            t['base']+t['height']*(j+.48)/4),a,.37,min(.88,t['height']*.11))
    obs = p.finish(root,move)
    return obs,p.rows,lap_count


def wreckage(root):
    r = review.D.RING
    zones = ('scar','edge','frame','rack','deck','plate','scorch','heated_steel','bare_metal','recess')
    p = Parts(dict.fromkeys(zones,bpy.data.materials.new('wreck_dressing')))
    for side,slot in ((1,LOST[0]),(-1,LOST[-1]+1)):
        a = ring_angle(slot)-side*.025
        rad = (r['inner']+r['outer'])/2
        p.record(f'snap_{slot:02d}','broken_pressure_end','torn laminated ends, exposed deck ribs and bent service pipes')
        p.matrix = frame((rad*math.cos(a),rad*math.sin(a),r['bottom']+.30),a+side*math.pi/2)
        torn_skin(p,2.2,2.5,.19,.60*side,'heated_steel')
        p.matrix @= Matrix.Translation((.28,0,2.36))
        torn_skin(p,2.6,2.6,.18,.81*side,'heated_steel')
        p.matrix @= Matrix.Translation((-.28,0,-2.36))
        for y in (-.94,-.41,.50,.95):
            p.rod((-.26,y,-.03),(.97,y*1.03,.15*side),.066,'frame',inside=True)
            p.rod((-.28,y,1.65),(.60,y*.83,1.78),.058,'rack',inside=True)
    fixed = p.finish(root,root)
    cloud = review.empty('station_debris_drift',root)
    # Small pieces only, around the missing arc. The parent circle has room for the entire drift.
    p = Parts(dict.fromkeys(zones,bpy.data.materials['wreck_dressing']))
    # A recognizable section of ring, rotated inward and out of plane. It
    # retains its twin pressure walls, open deck and rib frame.
    p.record('displaced_ring','displaced_ring','kicked-in pressure corridor with two open torn ends')
    p.moving = True
    a = ring_angle(7.6)
    centre = Vector((12.1*math.cos(a),12.1*math.sin(a),r['bottom']-.65))
    arc = frame(centre,a+math.pi/2+.30) @ Matrix.Rotation(.31,4,'X') @ Matrix.Rotation(-.34,4,'Y')
    p.matrix = arc
    for side in (-1,1):
        p.box((0,side*1.08,1.15),(4.5,.16,2.20),'scorch')
        p.box((0,side*.94,1.15),(4.4,.11,2.06),'recess',True)
    p.box((0,0,.16),(4.45,2.10,.23),'deck',True)
    p.box((0,0,2.33),(4.40,2.34,.22),'heated_steel')
    for x in (-1.8,-.94,.08,1.13,1.93):
        for y in (-.91,.91):
            p.rod((x,y,.03),(x,y,2.35),.092,'frame',n=8,inside=True)
        p.rod((x,-.98,2.06),(x,.98,2.06),.093,'frame',n=8,inside=True)
    for side in (-1,1):
        p.matrix = arc @ Matrix.Translation((side*2.08,0,2.42)) @ Matrix.Rotation(0 if side>0 else math.pi,4,'Z')
        torn_skin(p,2.5,2.22,.18,.77*side,'heated_steel')
        for y in (-.64,.65):
            p.rod((-.54,y,-.48),(1.10,y*1.19,-.64),.075,'bare_metal',n=8,inside=True)
    rng = random.Random(2486)
    for i in range(22):
        a = ring_angle(LOST[0]+.28+rng.random()*3.40)
        radius = rng.uniform(10.7,15.1)
        p.record(f'debris_{i:02d}','debris','detached charred pressure sheet')
        p.moving = True
        p.matrix = frame((radius*math.cos(a),radius*math.sin(a),rng.uniform(-2.1,1.5)),a+rng.random())
        p.matrix @= Matrix.Rotation(rng.uniform(-1,1),4,'X')
        torn_skin(p,rng.uniform(.22,1.35),rng.uniform(.20,.98),.068,rng.uniform(-.7,.7),'heated_steel')
    loose = p.finish(root,cloud)
    for frame_no,angle in ((1,0),(1441,.022),(2881,0),(4321,-.022),(5761,0)):
        cloud.rotation_euler.z = angle
        cloud.keyframe_insert(data_path='rotation_euler',index=2,frame=frame_no)
    cloud.animation_data.action.name = 'station_wreck_slow_drift'
    return cloud,fixed,loose,p.rows


def wreck_breaks(root):
    """the station wreck's breaks in world space (point, burn, reach): both snapped ring ends, the displaced corridor's torn
    ends and the drums' hull breaches. prop_finish paints the wound contract's scorch around each"""
    r = review.D.RING
    rad = (r['inner']+r['outer'])/2
    M = root.matrix_world
    scale = root.matrix_world.to_scale()[0]
    out = []
    for side,slot in ((1,LOST[0]),(-1,LOST[-1]+1)):
        a = ring_angle(slot)-side*.025
        out.append((M @ Vector((rad*math.cos(a),rad*math.sin(a),r['bottom']+1.2)), 1.0, 4.6*scale))
    a = ring_angle(7.6)
    centre = Vector((12.1*math.cos(a),12.1*math.sin(a),r['bottom']-.65))
    out.append((M @ centre, .9, 4.0*scale))
    for i,(deg,width) in review.D.BREACHES.items():
        d = review.D.DRUMS[i]
        t = math.radians(deg)
        out.append((M @ Vector((d['radius']*math.cos(t),d['radius']*math.sin(t),d['bottom']+d['height']*.5)), .85, 2.6*scale))
    return out


def surface_tree(objects):
    deps = bpy.context.evaluated_depsgraph_get()
    verts,faces = [],[]
    for ob in objects:
        ev = ob.evaluated_get(deps); mesh = ev.to_mesh()
        offset = len(verts)
        verts += [ev.matrix_world @ v.co for v in mesh.vertices]
        faces += [tuple(offset+i for i in f.vertices) for f in mesh.polygons]
        ev.to_mesh_clear()
    return BVHTree.FromPolygons(verts,faces)


def anchors(root, obs, small, scale):
    def near(kind, module, pos, prefix=None, direction=None):
        objects = [o for o in obs if (o['module']==module or prefix and o['module'].startswith(module)) and not o['inside']]
        if not objects:
            raise RuntimeError('missing anchor fitting '+module)
        tree = surface_tree(objects)
        target = Vector(pos)*scale
        if direction is None:
            p,n,index,distance = tree.find_nearest(target)
        else:
            direction = Vector(direction).normalized()
            p,n,index,distance = tree.ray_cast(target+direction*scale*.65,-direction,scale*2.0)
        if p is None or (p-target).length > scale*1.2:
            raise RuntimeError(f'anchor {kind} not on intended {module} metal: {pos} {p}')
        counter = 1+sum(child.name.startswith('hp_'+kind+'_') for child in root.children)
        ob = review.empty(f'hp_{kind}_{counter:02d}',root,root.matrix_world.inverted() @ p)
        ob.rotation_euler = n.to_track_quat('Y','Z').to_euler()
        ob['kind'] = kind; ob['module'] = module
        return ob

    drums = outpost.DRUMS if small else review.D.DRUMS
    for i in (0,len(drums)//2,len(drums)-1):
        d = drums[i]
        for a in (.82,2.83,4.25):
            near('breach',f'core_{i+1:02d}',(d['radius']*math.cos(a),d['radius']*math.sin(a),d['bottom']+d['height']*.51))
    arms = outpost.ARMS if small else review.D.ARMS
    for i,arm in enumerate(arms[:2] if small else arms[:3]):
        a = math.radians(arm['angle']); f = arm['tip']-(1.0 if small else 1.2)
        near('board',f'arm_{i+1}',(f*math.cos(a),f*math.sin(a),arm['z']+arm['width']*.57))
    lamp = next(o for o in obs if o['module']=='emergency_lights' and o['zone']=='blue')
    for v in list(lamp.data.vertices)[::max(8,8*(len(lamp.data.vertices)//40))][:5]:
        near('light','emergency_lights',v.co)
    quad = next(o for o in obs if o['module']=='ring_attitude_control' and not o['inside'])
    for v in list(quad.data.vertices)[::max(1,len(quad.data.vertices)//4)][:4]:
        near('rcs','ring_attitude_control',v.co)


def joined(objects, name):
    if not objects:
        return None
    bpy.ops.object.select_all(action='DESELECT')
    for o in objects:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objects[0]
    bpy.ops.object.convert(target='MESH')
    bpy.ops.object.join()
    o = bpy.context.object; o.name = name
    mod = o.modifiers.new('export_triangles','TRIANGULATE')
    mod.keep_custom_normals = True
    bpy.ops.object.modifier_apply(modifier=mod.name)
    for k in list(o.keys()):
        del o[k]
    return o


def build(code, folder):
    print('NEUTRAL STATION START',code,flush=True)
    wreck, small = code==CODES[2], code==CODES[1]
    if small:
        root,move,obs,rows,_ = outpost.build(neutral_ports=True)
    else:
        root,move,obs,rows,_ = review.build(repair_loose=True,missing_slots=LOST if wreck else (),neutral_ports=True)
    root.name = code
    root['status'] = 'pilot bake, not installed'
    bpy.context.view_layer.update()
    # The current table is a range, not a license to resize the installed art.
    # The measured installed X span on the 19-hex cluster is 99.2.
    baseline = json.loads((REPO/'docs/shots/look_bench/station/production_checks.json').read_text(encoding='utf-8'))
    span = float(baseline['bounds'][0])
    assert contract()['range'][0] <= span <= contract()['range'][1], 'installed baseline is outside the live station range'
    scale = span / (51.69 if small or wreck else max(review.bounds(obs)['size']))
    root.scale = (scale,)*3
    obs_add,new_rows,lap_count = dress(root,move,code)
    cloud,free = None,[]
    if wreck:
        cloud,attached,free,wreck_rows = wreckage(root)
        obs_add += attached
        new_rows += wreck_rows
    bpy.context.scene.frame_set(1)
    if wreck:
        move.animation_data_clear()  # dead radiator holds at rest, the export's one clip is the debris drift
    bpy.context.view_layer.update()
    bounds = review.bounds(obs)
    band = 4096 if max(bounds['size']) >= 21 else 2048 if max(bounds['size']) >= 6.5 else 1024
    # Run 7 (issue 2924): the outside metal is painted by the ships' own bake (shared/paint_stack.run through prop_finish,
    # kits/neutral/stack.py): masks from the station's geometry, per-plate tones, rivet rows on real plate edges, grime and
    # runoff in real recesses, edge wear, decals. The modelled insides keep the interior kit trim (neutral_surface).
    band = int(os.environ.get('STATION_MAP_RES', band))
    P = prop_finish.neutral_stack()
    interior = S.inside_materials(folder.parent/'neutral_trim')
    lamps = S.lamps(wreck)
    anchors(root,obs,small,scale)
    profiles = {}
    outside = []
    for ob in obs+obs_add+free:
        if ob['zone']=='trim':
            for mod in list(ob.modifiers):
                ob.modifiers.remove(mod)
        if ob['inside']:
            S.paint(ob,None,interior,lamps)
            continue
        if ob['zone'] in lamps:
            S.paint(ob,None,interior,lamps)
            ob['role'] = 'part'
            continue
        outside.append(ob)
    bpy.ops.object.select_all(action='DESELECT')
    for ob in outside:
        ob.select_set(True)
    bpy.context.view_layer.objects.active = outside[0]
    bpy.ops.object.convert(target='MESH')
    for ob in outside:
        ob.modifiers.new('triangulate_for_normal_maps','TRIANGULATE')
    bpy.ops.object.convert(target='MESH')
    if wreck:
        prop_finish.set_scorch(outside, wreck_breaks(root), P.wound()['scorch_reach']*P.REF_LENGTH)
    metal_h, metal_p, _ = prop_finish.assign(outside, P, lambda ob: ob['zone'], lambda ob: False)
    groups = prop_finish.spatial_groups(metal_h+metal_p, STATION_GROUPS, axis=2)
    folder.mkdir(parents=True,exist_ok=True)
    recipe = folder/'recipe.json'
    recipe.write_text(json.dumps(dict(faction='neutral'))+'\n',encoding='utf-8')
    reports = prop_finish.paint(groups, root, str(folder/'paint'), code, band, band, BAKE_SAMPLES, P)
    for rep in reports:
        for k in ('decals', 'texel_density'):
            profiles.setdefault(k, []).append(rep.get(k))
    detail = prop_finish.detail(code, len(groups), folder, recipe)
    if detail['verdict'] == 'FAIL':
        raise ValueError(code+' stage 5 detail check failed: '+detail['line'])
    # The ship damage reader uses a root-space contract in GLB coordinates.
    drums = outpost.DRUMS if small else review.D.DRUMS
    seams = [dict(p=[0,d['bottom'],0],n=[0,1,0],span=[-d['radius'],d['radius']]) for d in drums[2::2]]
    seams += [dict(p=[p,0,0],n=[1,0,0]) for p in ((-3.7,3.8) if small else (-12.8,12.8))]
    root['voidsworn_destruct'] = dict(version=1,seams=seams,interior_kit=2,
        interior_materials=[m.name for m in interior.values()],
        interior_roles={m.name:k for k,m in interior.items()})
    root['station_pilot'] = dict(issue=2486,status='pilot bake, not installed',map_band=band,
        finish=dict(paint_stack='kits/neutral/stack.py through shared/paint_stack.run (prop_finish)',atlas_groups=len(groups),
                    ao_light=P.AUTHORED_EXTRAS['ao_light'],authored_look=1),removed_ring_slots=list(LOST) if wreck else [],world_fit=scale,
        generate_lods=True,origin='original kit axes and origin')
    joints = [o for o in obs_add if not o['inside'] and o.get('kit_zone', o['zone']) in S.JOINT_ZONES]
    body = [o for o in obs+obs_add if o not in joints]
    fixed = [o for o in body if o.parent != move]
    moving = [o for o in body if o.parent == move]
    ports = [o for o in fixed if o['zone'] in ('port_frame','port_dark','port_dim','port_lit')]
    fixed = [o for o in fixed if o not in ports]
    ring = [ob for ob in free if ob['module']=='displaced_ring']
    fragments = [ob for ob in free if ob['module']!='displaced_ring']
    nodes = [joined(fixed,code+'_structure'),joined(moving,code+'_radiator'),
             joined(joints,code+'_joints'),joined(fragments,code+'_drifting_fragments'),
             joined(ring,code+'_displaced_ring'),
             joined(ports,code+'_ports')]
    bpy.ops.object.select_all(action='DESELECT')
    for o in [root,move,cloud]+nodes+list(root.children):
        if o:
            o.select_set(True)
    bpy.context.scene.frame_end = 5761
    folder.mkdir(parents=True,exist_ok=True)
    destination = folder/(code+'.glb')
    bpy.ops.export_scene.gltf(filepath=str(destination),export_format='GLB',use_selection=True,
        export_extras=True,export_yup=True,export_animations=True,export_frame_range=True,
        export_animation_mode='ACTIONS',export_force_sampling=False,export_tangents=False,
        export_vertex_color='NONE',export_attributes=True)  # the wreck's _ps_scorch burn (run 7)
    source = [HERE/name for name in ('neutral_bake.py','neutral_surface.py','design.py','review.py','outpost.py','parts.py','scale.py')]
    source += [HERE.parent/'shared'/name for name in ('neutral_stack.py','paint_stack.py','prop_finish.py','wreck_kit.py')]
    source += [HERE.parent/'neutral'/'stack.py']
    source += [REPO/'tools/blender/build_sheets/interior_kit.py']
    yard_manifest = folder.parent/'S2'/'manifest.json'
    board_run = os.environ.get('SHIPYARD_BOARD_RUN')
    if not board_run and yard_manifest.is_file():
        board_run = json.loads(yard_manifest.read_text(encoding='utf-8'))['run']
    # Run 7 item 3: the camera 26 ring crop looks at the outer bearing ring where the battle key (look.gd V2_KEY_DIR, low and
    # from +x +z in Godot) lights its outer face and the pilot camera (a -1.94) sees it. On the wreck it sits just past the
    # snapped end at slot 10, so the torn end is in frame. Godot coordinates: (x, z, -y) of the Blender world.
    if small:
        crop = None
    else:
        a = ring_angle(10.55 if wreck else .6)
        w = root.matrix_world @ Vector((review.D.RING['outer']*math.cos(a),review.D.RING['outer']*math.sin(a),
                                        review.D.RING['bottom']+review.D.RING['height']*.5))
        crop = [round(w.x,4),round(w.z,4),round(-w.y,4)]
    manifest = dict(asset=code,stage='pilot bake, not installed',run=int(board_run or 0),crop=crop,
        bounds=bounds,scale=scale,band=band,
        lap_joints=lap_count,paint_profiles=profiles,
        modules=rows+new_rows,glb_sha256=hashlib.sha256(destination.read_bytes()).hexdigest(),
        source={str(p.relative_to(REPO)).replace('\\','/'):hashlib.sha256(p.read_bytes()).hexdigest() for p in source})
    (folder/'manifest.json').write_text(json.dumps(manifest,indent=2)+'\n',encoding='utf-8')
    print('NEUTRAL STATION EXPORTED',code,band,destination.stat().st_size,flush=True)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--out',type=Path,required=True)
    ap.add_argument('--asset',choices=CODES,action='append')
    args = ap.parse_args(sys.argv[sys.argv.index('--')+1:])
    for code in args.asset or CODES:
        # A clean file keeps deterministic material names across all three assets.
        bpy.ops.wm.read_factory_settings(use_empty=True)
        build(code,args.out/code)


if __name__ == '__main__':
    main()
