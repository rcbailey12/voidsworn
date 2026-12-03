"""Directional-light Cycles proxy from unchanged installed hulls (not Godot Forward+)."""
import argparse
from datetime import datetime, timezone
import hashlib
import subprocess

import bpy
import json
import math
from pathlib import Path
import sys
import numpy as np
from mathutils import Vector
from bpy_extras.object_utils import world_to_camera_view

PILOTS = {
    'V16_37': (17.3, 1.45, .5, 1.08, .72, .62, 1.6),
    'H10_23': (20., .4, .5, 1.02, .8, .60, 1.35),
    'D21_23': (17.3, 2.2, .5, 1.12, .84, .62, 1.45),
    'C14s_23': (15., 1.25, .5, 1.08, .8, .62, 1.3),
    'I15_11': (17.3, .4, .3, 1.02, .65, .45, 1.),
    'B20_11': (15., 1.9, .5, 1., .72, .62, 1.25),
}
MAIN_AO = {'V16_37': .50, 'H10_23': .55, 'D21_23': .40, 'C14s_23': .45, 'I15_11': .20, 'B20_11': .35}
# Godot XYZ -> Blender x, -z, y. The moved sun rotates 90 degrees around +Y in Godot.
def gd(xyz):
    x,y,z = xyz
    return Vector((x,-z,y)).normalized()

def directions(xyz):
    x,y,z = xyz
    return gd(xyz), gd((-z,y,x))

def set_value(nt, sock, expr):
    if not isinstance(expr, tuple):
        if isinstance(expr, bpy.types.NodeSocket):
            nt.links.new(expr, sock)
        else:
            sock.default_value = expr
        return
    op, a, b = expr
    n = nt.nodes.new('ShaderNodeMath')
    n.operation = op
    set_value(nt, n.inputs[0], a)
    set_value(nt, n.inputs[1], b)
    nt.links.new(n.outputs[0], sock)

def world(scene, key, ambient):
    # The world lobe approximates world_sky.gd. Diffuse ambient is even while glossy
    # reflections see the coloured hemisphere and key lobe. No grade/bloom proxy.
    w = bpy.data.worlds.new('Look sky proxy')
    w.use_nodes = True
    scene.world = w
    nt = w.node_tree
    n, links = nt.nodes, nt.links
    ambient_bg = n['Background']
    ambient_bg.inputs[0].default_value = (.86,.9,1.,1.)
    ambient_bg.inputs[1].default_value = ambient
    tc = n.new('ShaderNodeTexCoord')
    dot = n.new('ShaderNodeVectorMath'); dot.operation = 'DOT_PRODUCT'
    links.new(tc.outputs['Normal'], dot.inputs[0])
    dot.inputs[1].default_value = -key
    d = dot.outputs['Value']
    lobe = n.new('ShaderNodeMath'); lobe.operation = 'POWER'
    set_value(nt, lobe.inputs[0], ('MAXIMUM',d,0.)); lobe.inputs[1].default_value = 24
    ramp = n.new('ShaderNodeValToRGB')
    ramp.color_ramp.elements[0].position = 0.
    ramp.color_ramp.elements[0].color = (.025,.036,.05,1.)
    ramp.color_ramp.elements[1].position = 1.
    ramp.color_ramp.elements[1].color = (.12,.10,.075,1.)
    set_value(nt, ramp.inputs[0], ('MULTIPLY_ADD', d, .5))
    ramp.inputs[0].links[0].from_node.inputs[2].default_value = .5
    add = n.new('ShaderNodeMixRGB'); add.blend_type = 'ADD'
    links.new(lobe.outputs[0],add.inputs[0])
    links.new(ramp.outputs[0],add.inputs[1])
    add.inputs[2].default_value = (.86,.83,.78,1.)
    spec_bg = n.new('ShaderNodeBackground')
    links.new(add.outputs[0], spec_bg.inputs[0])
    spec_bg.inputs[1].default_value = 1.
    lp=n.new('ShaderNodeLightPath')
    mix=n.new('ShaderNodeMixShader')
    links.new(lp.outputs['Is Glossy Ray'],mix.inputs[0])
    links.new(ambient_bg.outputs[0],mix.inputs[1])
    links.new(spec_bg.outputs[0],mix.inputs[2])
    links.new(mix.outputs[0],nt.nodes['World Output'].inputs[0])

def light(scene, name, direction, energy, rgb, spec=1., diffuse=1., shadows=True):
    data = bpy.data.lights.new(name, 'SUN')
    data.energy = energy
    data.color = rgb
    data.angle = math.radians(.9)
    data.use_shadow = shadows
    data.diffuse_factor = diffuse
    data.specular_factor = spec
    obj = bpy.data.objects.new(name, data)
    scene.collection.objects.link(obj)
    obj.rotation_euler = direction.to_track_quat('Z','Y').to_euler()
    return obj

def setup(code, assets, samples, threads):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene=bpy.context.scene
    bpy.ops.import_scene.gltf(filepath=str(assets / (code + '.glb')), import_pack_images=False)
    hulls = [o for o in scene.objects if o.type == 'MESH']
    points = [o.matrix_world @ Vector(x) for o in hulls for x in o.bound_box]
    lo, hi = [Vector(f(p[i] for p in points) for i in range(3)) for f in (min,max)]
    k = PILOTS[code][0] / (hi.x-lo.x)
    center = (lo + hi)/2
    bpy.ops.object.select_all(action='DESELECT')
    for o in hulls:
        pose = o.matrix_world.copy()
        o.parent = None
        o.matrix_world = pose
        o.scale *= k
        o.location = (o.location-center)*k
    scene.render.engine='CYCLES'
    scene.cycles.device='CPU'
    scene.cycles.samples=samples
    scene.cycles.use_denoising=False
    scene.cycles.max_bounces=2
    scene.cycles.diffuse_bounces=0
    scene.cycles.glossy_bounces=1
    scene.render.threads_mode='FIXED'
    scene.render.threads=threads
    scene.render.resolution_x=1920
    scene.render.resolution_y=1080
    scene.render.resolution_percentage=100
    scene.render.use_border=True
    scene.render.use_crop_to_border=True
    scene.render.film_transparent=True
    scene.render.image_settings.file_format='PNG'
    scene.render.image_settings.color_mode='RGBA'
    scene.view_settings.view_transform='AgX'
    cam=bpy.data.objects.new('Battle camera',bpy.data.cameras.new('Camera'))
    cam.data.sensor_fit='VERTICAL'
    cam.data.angle_y=math.pi/4
    scene.collection.objects.link(cam)
    scene.camera=cam
    aim=gd((0,math.cos(.98),math.sin(.98)))
    cam.rotation_euler=(-aim).to_track_quat('-Z','Y').to_euler()
    return scene, cam, aim, hulls

def materials(code, hulls, tuned, profile):
    # Separate per render to ensure no material settings accumulate.
    saved = []
    length, legacy_lift, legacy_spec, gain, spec_gain, ao_floor, emit = PILOTS[code]
    gain, spec_gain, ao_floor = profile.get('read', {}).get(code, [gain, spec_gain, ao_floor])
    replacements = {}
    for obj in hulls:
        for slot in obj.material_slots:
            source = slot.material
            if source is None or not source.use_nodes:
                continue
            saved.append((slot,source))
            if source in replacements:
                slot.material = replacements[source]
                continue
            m=source.copy(); replacements[source]=m; slot.material=m
            nt=m.node_tree
            bs=next((n for n in nt.nodes if n.type=='BSDF_PRINCIPLED'), None)
            if not bs: continue
            authored=source.get('authored_look',0)==1
            ao=next((n.inputs['Occlusion'].links[0].from_socket for n in nt.nodes
                     if n.type=='GROUP' and n.inputs.get('Occlusion') and n.inputs['Occlusion'].is_linked), None)
            base=bs.inputs['Base Color']
            mult=(1. if authored else legacy_lift) * (gain if tuned else 1.)
            # Approximate baked AO's direct-light response. Indirect self-occlusion is traced.
            if mult != 1. or ao is not None:
                mix=nt.nodes.new('ShaderNodeMixRGB'); mix.blend_type='MULTIPLY'
                mix.inputs[0].default_value=1.
                if base.is_linked: nt.links.new(base.links[0].from_socket,mix.inputs[1])
                else: mix.inputs[1].default_value=base.default_value
                if ao is None:
                    mix.inputs[2].default_value=(mult,mult,mult,1.)
                else:
                    a=float(source.get('ao_light',MAIN_AO[code])) if authored else MAIN_AO[code]
                    if tuned: a=max(a,ao_floor)
                    set_value(nt,mix.inputs[2],('ADD',(1-a)*mult,('MULTIPLY',a*mult,ao)))
                nt.links.new(mix.outputs[0],base)
            bs.inputs['Specular IOR Level'].default_value=(.5 if authored else legacy_spec) * (spec_gain if tuned else 1.)
            emission = bs.inputs['Emission Strength']
            if not emission.is_linked:
                m_emit = emit * (.15 if not authored and code=='I15_11' else 1.)
                emission.default_value *= m_emit
                if tuned and authored and code=='I15_11' and source.get('ps_glow') and not source.get('ps_emission'):
                    emission.default_value=min(emission.default_value,profile.get('pearl_cap',100))
                if tuned and source.name.startswith('chorus_light_membrane'):
                    emission.default_value*=profile.get('membrane_scale',1)
            if code in ('I15_11','B20_11','D21_23'):
                bs.inputs['Coat Weight'].default_value={'I15_11':.60,'B20_11':.35,'D21_23':.25}[code]
                bs.inputs['Coat Roughness'].default_value={'I15_11':.08,'B20_11':.35,'D21_23':.20}[code]
                if tuned and code == 'I15_11':
                    coat, blur = profile['pearl_coat']
                    metallic = bs.inputs['Metallic']
                    if metallic.is_linked:
                        set_value(nt, metallic, ('MULTIPLY', metallic.links[0].from_socket, profile['pearl_metal']))
                    else:
                        metallic.default_value *= profile['pearl_metal']
                    bs.inputs['Coat Weight'].default_value = coat
                    bs.inputs['Coat Roughness'].default_value = blur
    return saved, replacements

def crop(scene, cam, hulls, radius, aim):
    cam.location=aim*radius
    bpy.context.view_layer.update()
    p=[world_to_camera_view(scene,cam,o.matrix_world@Vector(p)) for o in hulls for p in o.bound_box]
    w,h=1920,1080
    # Snap bounds to whole pixels, hold the same padded viewport for both keys.
    left=max(0,math.floor(min(q.x for q in p)*w)-12)
    right=min(w,math.ceil(max(q.x for q in p)*w)+12)
    bottom=max(0,math.floor(min(q.y for q in p)*h)-12)
    top=min(h,math.ceil(max(q.y for q in p)*h)+12)
    scene.render.border_min_x=(left+.001)/w
    scene.render.border_max_x=(right+.001)/w
    scene.render.border_min_y=(bottom+.001)/h
    scene.render.border_max_y=(top+.001)/h
    return left,right,bottom,top

def masks(scene, cam, rect, keys, length):
    # Classify by raw geometry and visibility, never by rendered brightness.
    left,right,bottom,top=rect
    dims=(top-bottom,right-left)
    opaque=np.zeros(dims,bool)
    incidence=np.zeros((len(keys),*dims),np.float32)
    sun_visible=np.zeros((len(keys),*dims),bool)
    ao=np.ones(dims,np.float32)
    graph=bpy.context.evaluated_depsgraph_get()
    view=cam.matrix_world.to_quaternion()
    def incident(origin, direction, distance=300):
        return scene.ray_cast(graph,origin,direction,distance=distance)
    start=cam.location.copy()
    tan=math.tan(math.pi/8)
    hemi=[]
    for i in range(12):
        rr=math.sqrt((i+.5)/12)
        theta=i*2.399963229728653
        hemi.append((rr*math.cos(theta), rr*math.sin(theta),math.sqrt(1-rr*rr)))
    for j in range(top-bottom):
        for i in range(right-left):
            d=(view@Vector(((left+i+.5-960)/540*tan,(top-j-.5-540)/540*tan,-1))).normalized()
            hit,p,n,*_=incident(start,d)
            if not hit: continue
            if n.dot(d)>0: n.negate()
            opaque[j,i]=True
            origin=p+n*.001
            for ki,k in enumerate(keys):
                nk=n.dot(k)
                incidence[ki,j,i]=nk
                sun_visible[ki,j,i]=nk>0 and not incident(origin,k)[0]
            axis=n.cross(Vector((0,0,1)) if abs(n.z)<.95 else Vector((1,0,0))).normalized()
            other=n.cross(axis)
            ao[j,i]=sum(not incident(origin,axis*x+other*y+n*z,length*.09)[0] for x,y,z in hemi)/len(hemi)
    return dict(opaque=opaque,incidence=incidence,visible=sun_visible,ao=ao)

def run(code, assets, out, profiles, samples, threads):
    scene,cam,aim,hulls=setup(code, assets, samples, threads)
    shape={}
    bothkeys=[sun for p in profiles.values() for sun in directions(p['direction'])]
    for p in (170,26):
        shape[p]=crop(scene,cam,hulls,p,aim)
        if p==170:
            np.savez_compressed(out/(code+'_masks.npz'),**masks(scene,cam,shape[p],bothkeys,PILOTS[code][0]))
    for side, profile in profiles.items():
        saved, changed=materials(code,hulls,side=='after',profile)
        for az,key in zip(('battle','moved'),directions(profile['direction'])):
            world(scene,key,profile['ambient'])
            k=light(scene,'Key',key,profile['key'],(1.,.96,.90),profile['key_spec'])
            fill=light(scene,'Fill',gd((-.6,.2,-.75)),profile['fill'],(.55,.65,.85),shadows=False)
            # Camera-following rim. Pearl takes neither extra rim and the other
            # authored hulls mostly have soft rim surfaces in the installed cache.
            rim=None
            if code!='I15_11':
                a=math.radians(profile['rim_alpha'])
                rimdir=Vector((0,math.sin(.98-a),-math.cos(.98-a)))
                rim=light(scene,'Rim',rimdir,profile['rim_energy'],(.85,.9,1.),
                          profile['rim_spec']*.25,shadows=False)
            for radius in (170,26):
                crop(scene,cam,hulls,radius,aim)
                scene.render.filepath=str(out/f'{code}_{side}_{az}_{radius}.png')
                bpy.ops.render.render(write_still=True)
            for o in (k,fill,rim):
                if o: bpy.data.objects.remove(o,do_unlink=True)
        for slot,source in saved: slot.material=source
        for mat in changed.values(): bpy.data.materials.remove(mat)
    print('R545 DONE '+code,flush=True)

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--assets', type=Path, required=True, help='GLBs exported from one installed hull cache')
    parser.add_argument('--out', type=Path, required=True, help='new output directory')
    parser.add_argument('--profiles', type=Path, default=Path(__file__).with_name('lighting_profiles.json'))
    parser.add_argument('--samples', type=int, default=16)
    parser.add_argument('--threads', type=int, default=4)
    parser.add_argument('codes', nargs='*', metavar='PILOT')
    args = parser.parse_args(sys.argv[sys.argv.index('--') + 1:])
    if set(args.codes) - PILOTS.keys():
        parser.error('unknown pilot code')
    args.out.mkdir(parents=True, exist_ok=False)
    settings = json.loads(args.profiles.read_text(encoding='utf-8'))
    profiles = {side: settings[side] for side in ('before', 'after')}
    repo = Path(__file__).resolve().parents[4]

    def git(*words):
        return subprocess.check_output(['git', '-C', str(repo), *words])

    after = git('rev-parse', 'HEAD').decode().strip()
    diff = git('diff', '--binary', 'HEAD')
    source = dict(source_commit=after, source_dirty=bool(diff),
                  source_diff_sha256=hashlib.sha256(diff).hexdigest() if diff else '')
    # A draft remains a draft. Never attach a later commit to these captured pixels.
    published = False
    if not diff:
        branch = subprocess.run(['git', '-C', str(repo), 'merge-base', '--is-ancestor',
                                 after, 'refs/remotes/origin/codex/issue-2569'], check=False)
        published = branch.returncode == 0
    codes = args.codes or PILOTS
    assets = {}
    for code in codes:
        with (args.assets / (code + '.glb')).open('rb') as hull:
            assets[code] = hashlib.file_digest(hull, 'sha256').hexdigest()
        run(code, args.assets, args.out, profiles, args.samples, args.threads)
    frames = {}
    for path in args.out.glob('*.png'):
        with path.open('rb') as frame:
            frames[path.name] = hashlib.file_digest(frame, 'sha256').hexdigest()
    receipt = dict(before=settings['before_commit'], after=after, after_source=source, publishable=published,
                   profiles=profiles, samples=args.samples, assets=assets, renderer='Cycles CPU', frames=frames,
                   date=datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ'))
    (args.out / 'capture.json').write_text(json.dumps(receipt, indent=2) + '\n', encoding='utf-8')


if __name__ == '__main__':
    main()
