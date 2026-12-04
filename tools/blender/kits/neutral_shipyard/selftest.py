"""Check the written kit and prove its export checker rejects broken evidence."""
import argparse
from copy import deepcopy
from io import BytesIO
import json
from pathlib import Path
import sys

import numpy as np
from PIL import Image

HERE = Path(__file__).resolve().parent
sys.path.insert(0,str(HERE.parents[2]/'recipe'))
sys.path.insert(0,str(HERE.parent/'shared'))
from check_export import accessor, read_glb, world_matrices
import neutral_finish_check as N
from prop_check import inspect


def load(scratch, code):
    folder = scratch/code
    spec = json.loads((folder/'recipe.json').read_text(encoding='utf-8'))
    g, blob = read_glb(folder/(code+'.glb'))
    return spec, folder, g, blob


def geometry(g, blob, module):
    world, _ = world_matrices(g)
    points = []
    for i,node in enumerate(g['nodes']):
        if node.get('extras',{}).get('module')==module and 'mesh' in node:
            for prim in g['meshes'][node['mesh']]['primitives']:
                p = accessor(g,blob,prim['attributes']['POSITION'])
                part = p @ world[i][:3,:3].T+world[i][:3,3]
                points.append(part)
    return np.unique(np.round(np.concatenate(points),5),axis=0) if points else None


def lift_anchor(g):
    clamp = next(n for n in g['nodes'] if n['name'].startswith('anchor_clamp_'))
    clamp['translation'][1] += 8


def no_normal(g):
    next(m for m in g['materials'] if m['name']=='S2_neutral_steel').pop('normalTexture')


def no_motion(g):
    channels = g['animations'][0]['channels']
    channels[:] = [c for c in channels if c['target']['path']!='translation']


def no_lods(g):
    index = g['scenes'][0]['nodes'][0]
    g['nodes'][index]['extras']['generate_lods'] = False


def outside_station(g):
    for node in g['nodes']:
        if 'mesh' in node and node.get('extras',{}).get('module') == 'tower_east':
            node.setdefault('translation',[0,0,0])[0] += 6


def restore_crown_height(g):
    for node in g['nodes']:
        if 'mesh' in node and node.get('extras',{}).get('module') == 'post_2_-1':
            node.setdefault('translation',[0,0,0])[1] += 16


def restore_outer_corner(g):
    for node in g['nodes']:
        if 'mesh' in node and node.get('extras',{}).get('module') == 'post_0_-1':
            node.setdefault('translation',[0,0,0])[1] += 7


def remove_frame_race(g):
    for node in g['nodes']:
        if node.get('extras',{}).get('module') == 'race_0_-1':
            node.pop('mesh',None)


def relight_work_lens(g):
    next(m for m in g['materials'] if m['name']=='glass_dark')['emissiveFactor'] = [1,1,1]


def check_microfinish(code, folder, g, blob):
    """Guard against blotches and screen-scale grain in the exported trim."""
    manifest = json.loads((folder/'manifest.json').read_text(encoding='utf-8'))
    steel = next(m for m in g['materials'] if m['name']=='S2_neutral_steel')
    pbr = steel['pbrMetallicRoughness']
    slots = dict(albedo=pbr['baseColorTexture'], orm=pbr['metallicRoughnessTexture'], normal=steel['normalTexture'])
    failures = []
    for role,slot in slots.items():
        source = g['textures'][slot['index']]['source']
        view = g['bufferViews'][g['images'][source]['bufferView']]
        start = view.get('byteOffset',0)
        with Image.open(BytesIO(blob[start:start+view['byteLength']])) as baked:
            if role == 'albedo':
                rows = N.albedo_noise(baked, manifest['map_repeat'])
                failures.extend(N.problems(rows))
            failures.extend(N.grain_problems(baked, manifest['map_repeat'], role))
    if failures:
        raise AssertionError((code,failures))
    for cam,rms,share,_,_ in rows:
        print(f'PASS {code} albedo, roughness and normal grain at cam {cam}: '
              f'{rms:.2f}/255 albedo RMS, {share:.2%} unmasked outliers')


def test(scratch):
    N.selftest()
    codes = {code:load(scratch,code) for code in ('S2','S2w')}
    for spec,folder,g,blob in codes.values():
        errors = inspect(spec,folder,g,blob)['problems']
        if errors:
            raise AssertionError((spec['ship'],errors))
        check_microfinish(spec['ship'],folder,g,blob)
    for mod in ('partial_frame','tower_west','tower_east','service_module','rail_3_-1','post_0_+1',
                'clamp_-11.8_-1','clamp_-11.8_+1','clamp_+11.8_-1','clamp_+11.8_+1'):
        a,b=(geometry(g,blob,mod) for _,_,g,blob in codes.values())
        if a is None or b is None or not np.array_equal(a,b):
            raise AssertionError('wreck moved geometry that should survive: '+mod)
    for code,mutate,reason in (
            ('S2',lift_anchor,'off its housing or frame'),
            ('S2',no_normal,'normal/ORM stack missing'),
            ('S2',outside_station,'19-hex fit at 30 degrees'),
            ('S2',remove_frame_race,'missing geometry: race_0_-1'),
            ('S2w',no_motion,'expected drift and beacon motion'),
            ('S2w',no_lods,'common fit/import contract is missing'),
            ('S2w',restore_crown_height,'camera-side collapse'),
            ('S2w',restore_outer_corner,'west outer corner did not snap'),
            ('S2w',relight_work_lens,'live work lights or windows')):
        spec,folder,g,blob = codes[code]
        fake = deepcopy(g)
        mutate(fake)
        problems = inspect(spec,folder,fake,blob)['problems']
        if not any(reason in line for line in problems):
            raise AssertionError(f'{mutate.__name__} was not detected: {problems}')
        print('PASS rejects', mutate.__name__, flush=True)
    print('PASS S2 kit selftest: intact and wreck, same fitted core, nine broken exports rejected')


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('scratch',type=Path)
    test(parser.parse_args().scratch)
