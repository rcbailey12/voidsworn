"""CPU-only Blender route for S2 and S2w. Builds, checks detail, exports to scratch."""
import argparse
from collections import defaultdict
import json
import math
from pathlib import Path
import os
import re
import subprocess
import sys

import bpy
from mathutils import Matrix, Vector

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[3]
for path in (HERE, HERE.parent, HERE.parent/'shared', REPO/'tools/blender/r209', REPO/'tools/recipe'):
    sys.path.insert(0, str(path))

import detail_check
import hardpoints
import joint_check
import prop_finish
from hegemony_station.parts import Parts
from layout import Yard
import stack

SPEC = {
    'S2': dict(asset_kind='neutral_shipyard', ship='S2', faction='neutral', length_world=72, variant='intact'),
    'S2w': dict(asset_kind='neutral_shipyard', ship='S2w', faction='neutral', length_world=72, variant='wreck'),
}
FIT_SCALE = .90
# The yard is two battleship lengths and mostly frame: it bakes in several atlas groups, each at the battleship texel density.
ATLAS_GROUPS = int(os.environ.get('SHIPYARD_ATLAS_GROUPS', '4'))
SAMPLES = int(os.environ.get('SHIPYARD_BAKE_SAMPLES', '8'))


def write(path, value):
    path.write_text(json.dumps(value,indent=2)+'\n', encoding='utf-8')


def empty(name, parent=None, pos=(0,0,0)):
    ob = bpy.data.objects.new(name,None)
    bpy.context.collection.objects.link(ob)
    ob.parent = parent
    ob.location = pos
    return ob


def animate(pivot, row, ordinal):
    if row['type'] == 'drift':
        start = Vector(row['pivot'])
        phase = row['phase']*.72
        for i in range(9):
            a = i*math.tau/8
            d = math.sin(a+phase)-math.sin(phase)
            pivot.location = start+Vector((.76*d,.62*math.sin(a),.41*d))
            pivot.rotation_euler = (.19*d,.24*d,.29*math.sin(a))
            frame = 1+i*60
            pivot.keyframe_insert(data_path='location',frame=frame)
            pivot.keyframe_insert(data_path='rotation_euler',frame=frame)
    elif row['state'] in ('blink','flicker'):
        pattern = (1,.06,1,.06,1) if row['state']=='blink' else (1,.20,.72,.10,1)
        frames = (0,24,46,71,95) if row['state']=='blink' else (0,11,17,36,95)
        for cycle in range(5):
            for i, frame in enumerate(frames):
                at = (cycle*96+frame+(ordinal%4)*3)%480+1
                pivot.scale = (pattern[i],)*3
                pivot.keyframe_insert(data_path='scale',frame=at)
        action = pivot.animation_data.action
        for curve in action.fcurves:
            start = curve.evaluate(1)
            curve.keyframe_points.insert(481,start)
    elif row['state'] == 'dark':
        return
    if pivot.animation_data is not None:
        pivot.animation_data.action.name = 'yard_'+pivot.name


def batch_modules(geometry):
    """One render object per module and damage role. Keep metal and lenses separate."""
    batches = defaultdict(list)
    for ob in geometry:
        batches[ob['module'],ob['damage_role'],bool(ob.get('emissive_zone'))].append(ob)
    result = []
    for batch in batches.values():
        ob = batch[0]
        if len(batch) > 1:
            bpy.ops.object.select_all(action='DESELECT')
            for member in batch:
                member.select_set(True)
            bpy.context.view_layer.objects.active = ob
            bpy.ops.object.join()
        ob.name = ob['module']+'_'+ob['damage_role']+('_glass' if ob.get('emissive_zone') else '_mesh')
        result.append(ob)
    return result


def build(code, scratch, revision, run):
    print('BUILD', code, flush=True)
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.render.fps = 24
    scene.frame_end = 481
    spec = SPEC[code]
    out = scratch / code
    out.mkdir(parents=True,exist_ok=True)
    recipe = out / 'recipe.json'
    write(recipe,spec)
    root = empty(code)
    root['asset_kind'] = spec['asset_kind']
    root['variant'] = spec['variant']
    root['footprint'] = 'station_large'
    root['bearing_deg'] = 30.0
    root['source_revision'] = revision
    root['generate_lods'] = True
    res = hardpoints.map_size('Battleship', spec['length_world'])
    # A cloud preview may bake smaller (SHIPYARD_MAP_RES); the PC pilot always bakes at the battleship band or larger (R411, R555).
    res = int(os.environ.get('SHIPYARD_MAP_RES', res))
    S = prop_finish.neutral_stack()
    materials = stack.materials(S.KIT_ZONES)
    parts = Parts(materials)
    parts.matrix = Matrix.Scale(FIT_SCALE,4)
    yard = Yard(parts, spec['variant']=='wreck')
    yard.build()
    geometry = parts.finish(root, root)
    kinds = {row['id']:row['kind'] for row in parts.rows}
    for ob in geometry:
        ob['kit'] = 'neutral_shipyard'
        ob['damage_role'] = {
            'sheared_bay':'fracture', 'folded_crane':'buckled', 'buckled_span':'buckled',
            'torn_deck':'exposed_interior' if ob['inside'] else 'fracture',
            'drifting_debris':'fragment', 'unfinished_hull':'exposed_frame',
        }.get(kinds[ob['module']],
              'exposed_interior' if ob['inside'] else 'structure')
        if spec['variant']=='wreck' and ob['module'] in ('portal_2','post_2_-1'):
            ob['damage_role'] = 'fracture'
    joint_faces = stack.finish(geometry)
    if yard.breaks:
        prop_finish.set_scorch(geometry, yard.breaks, S.wound()['scorch_reach']*S.REF_LENGTH)
    metal_h, metal_p, lights = prop_finish.assign(geometry, S, lambda ob: ob['zone'], lambda ob: ob['zone'] in stack.GLASS)
    groups = prop_finish.spatial_groups(metal_h+metal_p, ATLAS_GROUPS)
    for ob in lights:
        min(groups, key=lambda g: min((o.location-ob.location).length for o in g)).append(ob)
    reports = prop_finish.paint(groups, root, str(out/'paint'), code, res, res, SAMPLES, S)
    detail = prop_finish.detail(code, len(groups), out, recipe)
    geometry = batch_modules(geometry)
    pivots = {}
    for i,(name,row) in enumerate(yard.motion.items()):
        motion = empty(name+'_pivot',root,row['pivot'])
        motion['kind'] = row['type']
        for ob in geometry:
            if ob['module'] == name:
                ob.parent = motion
                ob.data.transform(Matrix.Translation(-Vector(row['pivot'])))
        animate(motion,row,i)
        pivots[name] = motion.name
    for row in yard.anchors:
        mark = empty(row['name'],root,row['point'])
        for k,v in row.items():
            if k not in ('name','point'):
                mark[k] = v
    scene.frame_set(1)
    bpy.ops.export_scene.gltf(filepath=str(out/(code+'.glb')), export_format='GLB', export_extras=True,
                             export_animations=True, export_animation_mode='SCENE', export_anim_scene_split_object=False,
                             export_texcoords=True, export_normals=True, export_tangents=True,
                             export_image_format='AUTO', export_vertex_color='NONE', export_attributes=True)
    for row in parts.details:
        row.pop('anchors')
    write(out/'manifest.json',dict(code=code, stage='pilot bake, not installed', revision=revision, run=run,
                                  build_sheet='docs/ship_pipeline/build_sheets/neutral_shipyard/README.md',
                                  source_maps=res, ao_light_affect=S.AUTHORED_EXTRAS['ao_light'], atlas_groups=len(groups),
                                  paint_stack='kits/neutral/stack.py through shared/paint_stack.run (prop_finish)',
                                  painted_joint_faces=joint_faces, detail_check=detail, paint_reports=reports,
                                  modules=parts.rows, fittings=parts.details, anchors=yard.anchors,
                                  movement=pivots))
    if detail['verdict'] == 'FAIL':
        raise ValueError(code+' detail check failed: '+detail['line'])
    return out


def job_run():
    # The Board's run number for this job. The runner's own Run-Number in commit messages counts
    # runner attempts, not Board runs, so it is never used (Artoo on PR 2934 at 20bde768).
    board = os.environ.get('SHIPYARD_BOARD_RUN', '').strip()
    if board:
        if not re.fullmatch(r'[1-9][0-9]*', board):
            raise ValueError(f'SHIPYARD_BOARD_RUN must be a whole run number, got {board!r}')
        return int(board)
    task = REPO/'CODEX_TASK.md'
    match = None
    if task.is_file():
        match = re.search(r'^## THIS IS THE JOB NOW \(run ([1-9][0-9]*)\b',
                          task.read_text(encoding='utf-8-sig'), re.M)
    if not match:
        raise ValueError('Cannot find the shipyard job run: set SHIPYARD_BOARD_RUN to the Board run '
                         '(the pilot from a detached checkout has no task file)')
    return int(match[1])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--out', required=True, type=Path)
    parser.add_argument('--variant', choices=SPEC)
    args = parser.parse_args(sys.argv[sys.argv.index('--')+1:])
    # Do not let a review route become a game installation.
    out = args.out.resolve()
    if out == REPO or REPO in out.parents:
        parser.error('use a scratch folder outside the checkout')
    revision = subprocess.check_output(['git','-C',str(REPO),'rev-parse','HEAD'],text=True).strip()
    run = job_run()
    print('Shipyard job run', run, flush=True)
    joint_check.selftest()
    for code in ([args.variant] if args.variant else SPEC):
        build(code,out,revision,run)


if __name__ == '__main__':
    main()
