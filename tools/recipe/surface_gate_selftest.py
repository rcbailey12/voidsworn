"""Run the real CLI on small planted failures, plus the Stage 5 detail bands."""
import contextlib
import io
import json
from pathlib import Path
import struct
import subprocess
import sys
import tempfile

import numpy as np
from PIL import Image

import detail_check

HERE = Path(__file__).resolve().parent
SIZE = 128


def fixture(folder, defect):
    folder.mkdir(exist_ok=True)
    doc = dict(asset=dict(version='2.0'), scene=0, scenes=[dict(nodes=[])], nodes=[], meshes=[],
               accessors=[], bufferViews=[], textures=[dict(source=i) for i in range(3)],
               images=[dict(uri=f'{k}.png') for k in ('base', 'orm', 'normal')],
               materials=[dict(name='Probe_hull', normalTexture=dict(index=2), occlusionTexture=dict(index=1),
                               pbrMetallicRoughness=dict(baseColorTexture=dict(index=0),
                                                         metallicRoughnessTexture=dict(index=1)))])
    blob = bytearray()

    def array(values):
        data = np.array(values, dtype='<f4')
        i = len(doc['accessors'])
        doc['bufferViews'].append(dict(buffer=0, byteOffset=len(blob), byteLength=data.nbytes))
        blob.extend(data.tobytes())
        doc['accessors'].append(dict(bufferView=i, componentType=5126, type='VEC%d' % data.shape[1],
                                     count=len(data), min=data.min(0).tolist(), max=data.max(0).tolist()))
        return i

    def mesh(name, pos, uv, normals):
        i = len(doc['nodes'])
        doc['scenes'][0]['nodes'].append(i)
        doc['nodes'].append(dict(name=name, mesh=i, translation=[0, i, 0]))
        attr = dict(POSITION=array(pos), NORMAL=array(normals), TEXCOORD_0=array(np.array(uv) / SIZE))
        doc['meshes'].append(dict(primitives=[dict(material=0, attributes=attr)]))

    pos, uv, normals = [], [], []
    strips = 24 if defect == 'sliver' else 1
    for j in range(strips):
        z = j / strips
        end = z + .9 / strips
        a, b, c, d = (0, 0, z), (0, 0, end), (1, 0, end), (1, 0, z)
        x = 48 if defect == 'starved' else 112
        y = 16 + j * 96 / strips
        top = y + 96 / strips - (1 if strips > 1 else 0)
        u, v, w, t = (16, y), (16, top), (x, top), (x, y)
        if defect == 'collapsed':
            t = u
        n = [0, 1, 0]
        if defect in ('split', 'facet'):
            d = (.5, .7, .45) if defect == 'split' else (1, .25, 0)
        pos.extend([a, b, c, a, c, d])
        uv.extend([u, v, w, u, w, t])
        other = np.cross(np.subtract(c, a), np.subtract(d, a))
        normals.extend([n] * 3 + [other / np.linalg.norm(other)] * 3)
    if defect == 'density':
        pos = np.array(pos) * 3
    mesh('skin', pos, uv, normals)
    if defect in ('overlap', 'third'):
        mesh('flank', pos, uv, normals)
    if defect == 'third':
        mesh('other', pos, uv, normals)
    if defect == 'parts':
        doc['materials'].append(dict(doc['materials'][0], name='Probe_parts'))
        mesh('fittings', pos, uv, normals)
        doc['meshes'][-1]['primitives'][0]['material'] = 1
    if defect == 'tiny':
        mesh('bolt', [(0, 0, 0), (0, 0, .01), (.01, 0, 0)], [(1, 1), (1, 3), (3, 1)], [[0, 1, 0]] * 3)
    doc['buffers'] = [dict(byteLength=len(blob))]
    js = json.dumps(doc).encode()
    js += b' ' * (-len(js) % 4)
    path = folder / 'Probe.glb'
    path.write_bytes(struct.pack('<4sIII4s', b'glTF', 2, 28 + len(js) + len(blob), len(js), b'JSON')
                     + js + struct.pack('<I4s', len(blob), b'BIN\0') + blob)
    base, orm, normal = [np.full((SIZE, SIZE, 3), rgb, np.uint8)
                         for rgb in ((100, 110, 120), (220, 128, 100), (128, 128, 255))]
    if defect == 'gutter':
        base[:16] = orm[:16] = 0
    if defect == 'outer':
        orm[:12, :, 0] = 0
    if defect in ('noise', 'brushed'):
        orm[:, :, 1] += ((np.indices((SIZE, SIZE)).sum(0) % 2) * (32 if defect == 'noise' else 7)).astype('uint8')
    if defect == 'black':
        base[:] = 38
    if defect == 'bump':
        normal[:, :, 0] = 145
    Image.fromarray(base).save(folder / 'base.png', format='JPEG' if defect == 'lossy' else 'PNG')
    Image.fromarray(orm).save(folder / 'orm.png')
    Image.fromarray(normal).save(folder / 'normal.png')
    return path


def run(folder, defect, expected=(), extra=(), mode='--strict'):
    path = fixture(folder, defect)
    args = [str(path)] if '--fleet' not in extra else []
    result = subprocess.run([sys.executable, str(HERE / 'surface_gate.py'), mode, *args, *extra],
                            capture_output=True, text=True)
    assert result.returncode == int(bool(expected) and mode == '--strict'), (defect, result.stderr)
    ship, = json.loads(result.stdout)['ships']
    if defect == 'parts':
        hull, parts = ship['atlases']
        assert parts['atlas'] == 'parts' and parts['occupancy_pct'] == hull['occupancy_pct']
        assert parts['deck_texels'] == 0 and hull['deck_texels'] > 0
    failed = {f.split()[0].split('.')[-1] for f in ship['failures']}
    assert failed == set(expected), (defect, failed, result.stderr)
    for metric in expected:
        assert metric in result.stderr and 'requires' in result.stderr
    print('PASS', defect, mode, ', '.join(expected) or 'clean')
    return ship['atlases'][0]


def detail(tmp):
    # Four native pixels per reference texel. A checkerboard disappears
    # completely in the 1024 reference but must still fail the grain ceiling.
    path = tmp / 'ship.json'
    path.write_text(json.dumps(dict(faction='meridian')))
    y, x = np.indices((1024, 1024), dtype=np.uint16)
    plates = (x // 4) % 2
    for defect in ('brushed', 'flat', 'grain', 'normal', 'albedo', 'rough'):
        alb = 20 + 210 * plates if defect == 'albedo' else 100 + 24 * plates
        normal = np.full((1024, 1024, 3), (128, 128, 255), np.uint8)
        normal[:, :, 0] += ((60 if defect == 'normal' else 5) * plates).astype(np.uint8)
        rough = 100 + 16 * ((x // 128) % 2)
        if defect == 'rough':
            rough = 255 * ((x // 128) % 2)
        if defect == 'flat':
            alb[:] = rough[:] = 100
            normal[:, :, 0] = 128
        rough = rough.repeat(2, 0).repeat(2, 1)
        if defect == 'grain':
            rough[::2, 1::2] += 32
            rough[1::2, ::2] += 32
        for key, pixels in [('orm', rough), ('normal', normal), ('albedo', alb)]:
            Image.fromarray(pixels.astype(np.uint8)).save(tmp / f'X_hull_{key}.png')
        with contextlib.redirect_stdout(io.StringIO()):
            rc = detail_check.main(str(tmp), 'X', str(path), masks={'hull': np.ones_like(x)})
        rec = json.loads((tmp / 'detail_check.json').read_text())
        assert rc == int(defect != 'brushed'), rec
        if defect == 'flat':
            assert set(rec['low']) == set(detail_check.KEYS), rec
            assert rec['floor_miss'] and rec['line'].startswith('detail check FAIL: a flat clay surface'), rec
        elif defect != 'brushed':
            assert defect in rec['high'] and not rec['floor_miss'], rec
        print('PASS stage 5', defect)


def main():
    with tempfile.TemporaryDirectory(prefix='surface_gate_') as temp:
        tmp = Path(temp)
        folder = tmp / 'Probe'
        clean = run(folder, 'clean')
        assert clean['occupancy_pct'] == 56.25 and clean['islands'] == 1 and clean['overlap_pct'] == 0
        assert abs(clean['c26_median'] - 96 / np.sqrt(.9)) < .001
        run(folder, 'parts')
        assert run(folder, 'tiny')['tiny_islands'] == 1
        assert run(folder, 'facet')['faceted_edges'] == 1
        for defect, metric in [('starved', 'occupancy_pct c26_median'), ('density', 'c26_median'),
                               ('sliver', 'sliver_area_pct occupancy_pct'),
                               ('collapsed', 'collapsed_area_pct occupancy_pct c26_median'),
                               ('overlap', 'unapproved_overlap_pct'), ('black', 'near_black_pct'),
                               ('noise', 'rough_rms'), ('bump', 'deck_p95_deg deck_rms_deg'),
                               ('lossy', 'base_format'), ('split', 'raw_split_pct'),
                               ('outer', 'gutter_3_16_ao_pct')]:
            run(folder, defect, metric.split())
        run(folder, 'gutter', [f'gutter_{band}_{k}_pct' for band in ('1_2', '3_16')
                               for k in ('albedo', 'rough', 'ao')])
        run(folder, 'brushed', ['rough_rms'], ['--material', 'polished'])
        run(folder, 'brushed', extra=['--material', 'painted'])
        allow = tmp / 'allow.json'
        allow.write_text(json.dumps({'Probe': {'hull': [['skin', 'flank']]}}))
        opt = ['--allow-overlap', str(allow)]
        allowed = run(folder, 'overlap', extra=opt)
        assert allowed['occupancy_pct'] == clean['occupancy_pct'] and allowed['overlap_pct'] == 100
        run(folder, 'third', ['unapproved_overlap_pct'], opt)
        fleet = ['--fleet', '--root', str(tmp)]
        run(folder, 'lossy', ['base_format'], fleet, '--report-only')
        bad = tmp / 'Broken'
        bad.mkdir()
        (bad / 'Broken.glb').write_bytes(b'glTF')
        result = subprocess.run([sys.executable, str(HERE / 'surface_gate.py'), *fleet],
                                capture_output=True, text=True)
        broken, probe = json.loads(result.stdout)['ships']
        assert result.returncode == 2 and broken['failures'] and probe['atlases'], result.stderr
        print('PASS fleet continues after truncated GLB')
        (folder / 'manifest_entry.json').write_text(json.dumps(dict(length_world=1)))
        curve = tmp / 'curve.json'
        curve.write_text('[[0,0],[1,3]]')
        run(folder, 'clean', ['c26_median'], ['--size-curve', str(curve)])
        detail(tmp)


if __name__ == '__main__':
    main()
