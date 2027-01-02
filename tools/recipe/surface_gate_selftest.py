"""Run the real CLI on small planted failures, plus the Stage 5 detail bands."""
import ast
import contextlib
import hashlib
import io
import json
import os
import shutil
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
from unittest.mock import patch

import numpy as np
from PIL import Image

import detail_check
import surface_gate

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

    def array(values, dtype='<f4', kind=5126):
        data = np.array(values, dtype=dtype)
        i = len(doc['accessors'])
        doc['bufferViews'].append(dict(buffer=0, byteOffset=len(blob), byteLength=data.nbytes))
        blob.extend(data.tobytes())
        doc['accessors'].append(dict(bufferView=i, componentType=kind, type='VEC%d' % data.shape[1], normalized=kind != 5126,
                                     count=len(data), min=data.min(0).tolist(), max=data.max(0).tolist()))
        return i

    def mesh(name, pos, uv, normals, alpha=None):
        i = len(doc['nodes'])
        doc['scenes'][0]['nodes'].append(i)
        doc['nodes'].append(dict(name=name, mesh=i, translation=[0, i, 0]))
        attr = dict(POSITION=array(pos), NORMAL=array(normals), TEXCOORD_0=array(np.array(uv) / SIZE))
        if alpha is not None:  # a normalized short, as Blender 4.5 writes a byte colour
            attr['COLOR_0'] = array([[65535, 65535, 65535, alpha * 257]] * len(pos), '<u2', 5123)
        doc['meshes'].append(dict(primitives=[dict(material=0, attributes=attr)]))

    pos, uv, normals = [], [], []
    strips = 24 if defect in ('sliver', 'hidden', 'unmarked') else 1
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
    if defect == 'mirrored':
        doc['nodes'][0]['scale'] = [1, 1, -1]
    if defect == 'inverted':
        doc['nodes'][0]['rotation'] = [1, 0, 0, 0]
    if defect == 'scaled':
        doc['materials'][0]['normalTexture']['scale'] = .1
    if defect == 'tinted':
        doc['materials'][0]['pbrMetallicRoughness']['baseColorFactor'] = [0.25, 0.25, 0.25, 1.0]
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
    if defect in ('studs', 'hidden', 'unmarked', 'under', 'faked'):
        # Issue 4404: 400 rivets on one 16 px cell beside the hull. 'unmarked' leaves out their slot, 'under' slides the
        # cell below the hull's own paint, 'faked' gives the slot to one lone sliver.
        x, y, wide = (64, 64, 16) if defect == 'under' else (113, 2, 14)
        tall = 1 if defect == 'faked' else wide
        for k in range(1 if defect == 'faked' else 400):
            at = np.array([k % 20, 0, k // 20]) / 20
            quad = [at + np.array(q) * .001 for q in ((0, 0, 0), (0, 0, 1), (1, 0, 1), (1, 0, 0))]
            cell = [(x, y), (x, y + tall), (x + wide, y + tall), (x + wide, y)]
            studs = studs if k else ([], [])
            studs[0].extend(quad[i] for i in (0, 1, 2, 0, 2, 3))
            studs[1].extend(cell[i] for i in (0, 1, 2, 0, 2, 3))
        mesh('studs', *studs, [[0, 1, 0]] * len(studs[0]), None if defect == 'unmarked' else 144)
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
    if defect == 'empty':
        base[32:96, 32:96] = orm[32:96, 32:96] = 0
    if defect == 'pinhole':
        base[60:62, 60:62] = orm[60:62, 60:62] = 0
    if defect == 'obsidian':
        base[:] = (0, 0, 1)
        orm[:] = (200, 170, 74)
    if defect == 'tinted':
        base[:] = 60
    if defect == 'bright_metal':
        orm[:, :SIZE // 2, 1], orm[:, :SIZE // 2, 2] = 76, 230
        orm[:, SIZE // 2:, 1], orm[:, SIZE // 2:, 2] = 179, 26
    if defect == 'clay_pbr':
        orm[:, :, 1], orm[:, :, 2] = 191, 26
    if defect in ('bump', 'mirrored', 'scaled'):
        normal[:, :, 0] = 145
    if defect == 'deck_3p5':
        normal[:, :, 0] = 135
    if defect == 'deck_5p5':
        normal[:, :, 0] = 140
    if defect == 'deck_10':
        normal[:, :, 0] = 150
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


def check_writer(tmp):
    """Execute only the real Stage 7 image loop, with no Blender initialisation."""
    script = HERE / 'export7.py'
    tree = ast.parse(script.read_text(encoding='utf-8'))
    loop, = [n for n in tree.body if isinstance(n, ast.For)
             and any(isinstance(v, ast.Name) and v.id == 'lossless' for v in ast.walk(n))]
    out = tmp / 'written'
    out.mkdir()
    roles = [('Probe_base', 'base'), ('Probe_parts_base', 'base'),
             ('Probe_inside_steel_12345678_base', 'base'), ('Probe_normal', 'normal'),
             ('Probe_orm', 'orm'), ('Probe_glow_emission', 'emission')]
    images = []
    for i, (name, slot) in enumerate(roles):
        legacy = i == 1
        source = tmp / (name + ('.jpg' if legacy else '.png'))
        Image.new('RGB', (8, 8), (31, 52, 117)).save(source)
        images.append(dict(uri=source.name, mimeType='image/jpeg' if legacy else 'image/png'))
    env = dict(g=dict(images=images), role=dict(enumerate(roles)), tmp=tmp, OUT=out,
               os=os, shutil=shutil, Image=Image)
    exec(compile(ast.Module([loop], type_ignores=[]), str(script), 'exec'), env)
    for image, (name, slot) in zip(images, roles):
        fmt = 'JPEG' if slot == 'emission' else 'PNG'
        assert image['uri'] == name + ('.jpg' if fmt == 'JPEG' else '.png')
        assert image['mimeType'] == 'image/' + fmt.lower()
        with Image.open(out / image['uri']) as written:
            assert written.format == fmt
            if fmt == 'PNG':
                with Image.open(tmp / (name + ('.jpg' if name == 'Probe_parts_base' else '.png'))) as src:
                    assert written.tobytes() == src.tobytes()
    print('PASS Stage 7 lossless bases including JPEG input, unchanged emission format')


def check_contrast(tmp):
    path = tmp / 'meridian.json'
    path.write_text(json.dumps(dict(faction='hegemony')))
    for relief in (1.49, 1.50, 1.51, 1.60, 1.80):
        for contrast, spread, expected in [(.0951, .1774, 1), (.070, .149, 1), (.093, .150, 0), (.101, .109, 0)]:
            measured = dict(normal=relief, albedo=contrast, rough=spread, texels=4096,
                            grain_by_atlas=dict(hull=dict(rms=.012, size=4096)))
            with patch.object(detail_check, 'measure', return_value=measured), contextlib.redirect_stdout(io.StringIO()):
                rc = detail_check.main(str(tmp), 'X', str(path))
            rec = json.loads((tmp / 'detail_check.json').read_text())
            assert rc == expected and rec['low'] == (['albedo'] if expected else []), rec
    print('PASS O2 and O3 clay, HB1 bands and brushed alloy on both sides of 1.5 degrees')


def check_masks():
    # Transparent and UV border jumps must stay out of the native interior.
    pixels = np.full((32, 32, 4), 255, dtype=np.uint8)
    pixels[8:16, :, 1] = 0
    pixels[8:16, :, 3] = 0
    pixels[7, :, 1] = 5
    image = detail_check._native_roughness(Image.fromarray(pixels))
    assert detail_check._grain(image, np.ones((32, 32))) == 0
    # Blender V runs upward. Place noise in the upper half and sample the lower half.
    uv = np.array([[[0, 0], [0, .5], [1, .5]], [[0, 0], [1, .5], [1, 0]]])
    green = Image.fromarray(pixels[:, :, 1])
    assert detail_check._grain(green, None, [uv]) == 0
    assert detail_check._grain(green, None, [uv + [0, .5]]) > .1
    print('PASS alpha and visible UV borders excluded from grain')


def detail(tmp):
    # Four native pixels per reference texel. A checkerboard disappears
    # completely in the 1024 reference but must still fail the grain ceiling.
    path = tmp / 'ship.json'
    y, x = np.indices((1024, 1024), dtype=np.uint16)
    plates = (x // 4) % 2
    rng = np.random.default_rng(4373)
    for defect in ('brushed', 'polished', 'clay', 'flat', 'grain', 'partial', 'speckle', 'pits', 'normal', 'albedo', 'rough'):
        path.write_text(json.dumps(dict(faction='eclipse' if defect == 'polished' else 'meridian')))
        alb = 20 + 210 * plates if defect == 'albedo' else 100 + 24 * plates
        normal = np.full((1024, 1024, 3), (128, 128, 255), np.uint8)
        normal[:, :, 0] += ((60 if defect == 'normal' else 5) * plates).astype(np.uint8)
        rough = 100 + 16 * ((x // 128) % 2)
        if defect == 'clay':
            # Flatter than O3 on all three measures, with enough contrast to pass the old .035 clamp.
            alb = 102 + 12 * plates
            normal[:, :, 0] = 128 + 4 * plates
            rough = 100 + 39 * ((x // 128) % 2)
        if defect == 'rough':
            alb[:] = 100 + 32 * plates  # keep contrast above Meridian's raised 0.10 floor so only the ceiling fires
            rough = 255 * ((x // 128) % 2)
        if defect == 'flat':
            alb[:] = rough[:] = 100
            normal[:, :, 0] = 128
        rough = rough.repeat(2, 0).repeat(2, 1)
        if defect == 'grain':
            rough[::2, 1::2] += 32
            rough[1::2, ::2] += 32
        if defect == 'partial':
            patch = rough[:900].astype(float) + rng.normal(0, 40, rough[:900].shape)
            rough[:900] = np.clip(patch, 0, 255)
        if defect == 'speckle':
            alb = 100 + 32 * plates  # keep contrast in band despite the broad spread
            speckles = rng.choice([-50, 50], size=x.shape)
            rough = rough + speckles.repeat(2, 0).repeat(2, 1)
        if defect == 'pits':
            # Smooth, eight-pixel-wide pits with flat paint between them.
            axis = (np.arange(2048) % 14) - 7
            radius2 = axis[:, None] ** 2 + axis[None, :] ** 2
            rough -= (95 * np.maximum(0, 1 - radius2 / 16)).astype(np.uint16)
        for key, pixels in [('orm', rough), ('normal', normal), ('albedo', alb)]:
            Image.fromarray(pixels.astype(np.uint8)).save(tmp / f'X_hull_{key}.png')
        with contextlib.redirect_stdout(io.StringIO()):
            rc = detail_check.main(str(tmp), 'X', str(path), masks={'hull': np.ones_like(x)})
        rec = json.loads((tmp / 'detail_check.json').read_text())
        clean = defect in ('brushed', 'polished')
        floor_defect = defect in ('clay', 'flat')
        assert rc == int(floor_defect), rec
        if clean:
            assert not rec['low'] and not rec['high'] and not rec.get('warnings'), rec
        elif defect == 'clay':
            m = rec['measured']
            assert m['normal'] <= .91 and m['albedo'] <= .048 and m['rough'] <= .078, rec
            assert rec['floors']['albedo'] == .075 and rec['low'] == ['albedo'] and not rec['high'], rec
        elif defect == 'flat':
            assert set(rec['low']) == set(detail_check.KEYS), rec
            assert rec['floor_miss'] and rec['line'].startswith('detail check FAIL: a flat clay surface'), rec
        else:
            # R555 (PR #5350): upper ceilings emit warnings and keep rc=0; only lower floors fail stage 5.
            key = 'grain' if defect in ('partial', 'speckle', 'pits') else defect
            assert key in rec['high'] and not rec['floor_miss'], rec
            assert rec['verdict'] == 'PASS' and any(key in w for w in rec.get('warnings', ())), rec
            if key == 'grain':
                assert rec['high'] == ['grain'] and not rec['low'], rec
        print('PASS stage 5', defect)


def main():
    with tempfile.TemporaryDirectory(prefix='surface_gate_') as temp:
        tmp = Path(temp)
        check_writer(tmp)
        check_masks()
        check_contrast(tmp)
        for code, entry in [('B23_51', {}), ('Probe', dict(cls='Squadron'))]:
            assert np.isclose(surface_gate.drawn_length(code, entry), 1.6 * 15 / 9.5 * .9)
        assert surface_gate.drawn_length('O1_37', dict(length_world=30)) == 46.
        print('PASS squadron and station drawn lengths')
        folder = tmp / 'Probe'
        clean = run(folder, 'clean')
        assert clean['occupancy_pct'] == 56.25 and clean['islands'] == 1 and clean['overlap_pct'] == 0
        assert abs(clean['c26_median'] - 96 / np.sqrt(.9)) < .001
        run(folder, 'parts')
        run(folder, 'scaled')
        run(folder, 'mirrored', ['deck_p95_deg', 'deck_rms_deg'])
        run(folder, 'inverted', ['deck_texels'])
        assert run(folder, 'tiny')['tiny_islands'] == 1
        assert run(folder, 'facet')['faceted_edges'] == 1
        studs = run(folder, 'studs')
        assert (studs['islands'], studs['strip_copies'], studs['overlap_pct']) == (2, 399, 0), studs
        hidden = run(folder, 'hidden', ['sliver_area_pct', 'occupancy_pct'])
        # The planted failure: the same atlas without the slot reads its real slivers as a tenth of their share.
        unmarked = run(folder, 'unmarked', ['unapproved_overlap_pct', 'sliver_area_pct', 'occupancy_pct'])
        assert hidden['slivers'] == unmarked['slivers'] == 24, (hidden, unmarked)
        assert hidden['islands'] == 25 and hidden['strip_copies'] == 399 and unmarked['islands'] == 424
        assert hidden['sliver_area_pct'] > 90 and unmarked['sliver_area_pct'] < 10, (hidden, unmarked)
        assert run(folder, 'under', ['unapproved_overlap_pct'])['overlap_pct'] > 2
        faked = run(folder, 'faked')
        assert (faked['islands'], faked['slivers'], faked['strip_copies']) == (2, 1, 0), faked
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
        allow.write_text(json.dumps({'Probe': {'hull': [['skin', 'skin', 'flank']]}}))
        result = subprocess.run([sys.executable, str(HERE / 'surface_gate.py'), '--strict',
                                 str(fixture(folder, 'overlap')), *opt], capture_output=True, text=True)
        assert result.returncode == 2 and 'invalid overlap owners' in result.stderr
        print('PASS duplicate overlap owner rejected')
        fleet = ['--fleet', '--root', str(tmp)]
        run(folder, 'lossy', ['base_format'], fleet, '--report-only')
        for value in ([], None):
            (folder / 'manifest_entry.json').write_text(json.dumps(value))
            result = subprocess.run([sys.executable, str(HERE / 'surface_gate.py'), *fleet],
                                    capture_output=True, text=True)
            assert result.returncode == 2 and 'input error' in json.loads(result.stdout)['ships'][0]['failures'][0]
        (folder / 'manifest_entry.json').write_text('{}')
        print('PASS malformed manifest entries reported')
        manifest = tmp / 'manifest.json'
        manifest.write_text(json.dumps({'ships': {'Probe': {}, 'Absent': {}}}))
        fixture(folder, 'clean')
        for mode, rc in (('--strict', 1), ('--report-only', 0)):
            result = subprocess.run([sys.executable, str(HERE / 'surface_gate.py'), mode, *fleet],
                                    capture_output=True, text=True)
            assert result.returncode == rc and 'Absent' in result.stderr
            assert json.loads(result.stdout)['fleet'] == dict(expected=2, present=1, missing=['Absent'])
        print('PASS fleet accounts for missing manifest GLBs')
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
        check_effective_and_bright_metal(tmp)
        check_p1a_material_and_ashfall_gates(tmp)
        detail(tmp)


def check_effective_and_bright_metal(tmp):
    folder = tmp / 'PbrProbe'
    # Effective albedo: raw PNG > 39 darkened by linear baseColorFactor=0.25 reports eff_luma < 39.
    # Unknown faction keeps tinted green while known-faction ships enforce unity baseColorFactor.
    tinted = run(folder, 'tinted')
    assert tinted['near_black_pct'] == 0 and tinted['effective_near_black_pct'] == 100
    assert tinted['raw_luma_median'] == 60.0 and tinted['effective_luma_median'] < 39.0
    assert np.allclose(tinted['base_color_factor'], [0.25, 0.25, 0.25])
    # Dark factions make near_black_pct report-only while keeping true zero-ORM holes a hard failure.
    # Ashfall (hullbreakers/corsair) also enforces the occupied-red hull gate (Fail C on 0%-red probes).
    for fac in ('eclipse', 'deathless', 'hullbreakers', 'corsair', 'meridian', 'hegemony'):
        ashfall_extra = ['ashfall_red_share_pct'] if fac in ('hullbreakers', 'corsair') else []
        (folder / 'manifest_entry.json').write_text(json.dumps(dict(faction=fac)))
        dark = run(folder, 'black', ashfall_extra)
        assert dark['near_black_pct'] == 100 and dark['empty_texel_pct'] == 0
        obs = run(folder, 'obsidian', ashfall_extra)
        assert obs['empty_texel_pct'] == 0 and obs['gutter_1_2_albedo_pct'] == 0 and obs['gutter_3_16_albedo_pct'] == 0
        run(folder, 'pinhole', ['empty_texel_pct', *ashfall_extra])
        run(folder, 'empty', ['empty_texel_pct', 'rough_rms', *ashfall_extra])
    for fac in ('sunward', 'glasswrights', 'chorus'):
        (folder / 'manifest_entry.json').write_text(json.dumps(dict(faction=fac)))
        run(folder, 'black', ['near_black_pct'])
        run(folder, 'pinhole', ['empty_texel_pct'])
        run(folder, 'empty', ['empty_texel_pct', 'near_black_pct', 'rough_rms'])
    # Faction deck_p95_deg / deck_rms_deg bands (4 deg ceramic/forged/obsidian, 6 deg hullbreakers/glasswrights, 8 deg chorus).
    for fac, want_lim in (('meridian', 4.0), ('sunward', 4.0), ('eclipse', 4.0)):
        (folder / 'manifest_entry.json').write_text(json.dumps(dict(faction=fac)))
        r = run(folder, 'deck_3p5')
        assert r['deck_limit_deg'] == want_lim and 3.0 < r['deck_p95_deg'] < 4.0
        run(folder, 'deck_5p5', ['deck_p95_deg', 'deck_rms_deg'])
    for fac, want_lim in (('hullbreakers', 6.0), ('glasswrights', 6.0), ('chorus', 8.0)):
        ashfall_extra = ['ashfall_red_share_pct'] if fac == 'hullbreakers' else []
        (folder / 'manifest_entry.json').write_text(json.dumps(dict(faction=fac)))
        r = run(folder, 'deck_5p5', ashfall_extra)
        assert r['deck_limit_deg'] == want_lim and 5.0 < r['deck_p95_deg'] < 6.0
        run(folder, 'deck_10', ['deck_p95_deg', 'deck_rms_deg', *ashfall_extra])
    (folder / 'manifest_entry.json').write_text('{}')
    # Bright-metal share (R < 0.50 and M > 0.60) and clay detection are report-only and printed on stderr.
    bm = run(folder, 'bright_metal')
    assert 45.0 <= bm['bright_metal_pct'] <= 55.0 and bm['rough_p05'] < 0.35 and bm['metal_p95'] > 0.85
    clay = run(folder, 'clay_pbr')
    assert clay['bright_metal_pct'] == 0.0 and clay['rough_median'] > 0.70 and clay['metal_median'] < 0.15
    res = subprocess.run([sys.executable, str(HERE / 'surface_gate.py'), '--strict', str(fixture(folder, 'bright_metal'))],
                         capture_output=True, text=True)
    assert res.returncode == 0 and 'bright_metal=' in res.stderr and 'eff<39=' in res.stderr, res.stderr
    print('PASS effective baseColorFactor, dark-faction report-only, empty-texel guard and bright-metal summary')


def _p1a_fixture(folder, code='Probe', *, faction=None, hull_pbr=None, parts_pbr=None,
                 hull_mat_name=None, extra_mat=None, hull_base=None, hull_orm=None,
                 parts_base=None, parts_orm=None, pad_byte=b''):
    folder.mkdir(parents=True, exist_ok=True)
    images = [dict(uri='hull_base.png'), dict(uri='hull_orm.png'), dict(uri='normal.png')]
    textures = [dict(source=0), dict(source=1), dict(source=2)]
    hull_mat = dict(
        name=hull_mat_name or (code + '_hull'),
        normalTexture=dict(index=2), occlusionTexture=dict(index=1),
        pbrMetallicRoughness=dict(baseColorTexture=dict(index=0), metallicRoughnessTexture=dict(index=1), **(hull_pbr or {})),
    )
    materials = [hull_mat]
    has_parts = parts_pbr is not None or parts_base is not None or parts_orm is not None
    if has_parts:
        images.extend([dict(uri='parts_base.png'), dict(uri='parts_orm.png')])
        textures.extend([dict(source=3), dict(source=4)])
        materials.append(dict(
            name=code + '_parts',
            normalTexture=dict(index=2), occlusionTexture=dict(index=4),
            pbrMetallicRoughness=dict(baseColorTexture=dict(index=3), metallicRoughnessTexture=dict(index=4), **(parts_pbr or {})),
        ))
    if extra_mat is not None:
        materials.append(extra_mat)
    doc = dict(asset=dict(version='2.0'), scene=0, scenes=[dict(nodes=[])], nodes=[], meshes=[],
               accessors=[], bufferViews=[], textures=textures, images=images, materials=materials)
    blob = bytearray()

    def array(values):
        data = np.array(values, dtype='<f4')
        i = len(doc['accessors'])
        doc['bufferViews'].append(dict(buffer=0, byteOffset=len(blob), byteLength=data.nbytes))
        blob.extend(data.tobytes())
        doc['accessors'].append(dict(bufferView=i, componentType=5126, type='VEC%d' % data.shape[1],
                                     normalized=False, count=len(data),
                                     min=data.min(0).tolist(), max=data.max(0).tolist()))
        return i

    def add_mesh(name, mat_idx, y_off=0):
        pos = [(0, 0, 0), (0, 0, .9), (1, 0, .9), (0, 0, 0), (1, 0, .9), (1, 0, 0)]
        uv = [(16, 16), (16, 112), (112, 112), (16, 16), (112, 112), (112, 16)]
        nrm = [[0, 1, 0]] * 6
        i = len(doc['nodes'])
        doc['scenes'][0]['nodes'].append(i)
        doc['nodes'].append(dict(name=name, mesh=i, translation=[0, y_off, 0]))
        attr = dict(POSITION=array(pos), NORMAL=array(nrm), TEXCOORD_0=array(np.array(uv) / SIZE))
        doc['meshes'].append(dict(primitives=[dict(material=mat_idx, attributes=attr)]))

    add_mesh('skin', 0, 0)
    if has_parts:
        add_mesh('fittings', 1, 1)
    if extra_mat is not None:
        add_mesh('extra', len(materials) - 1, 2)
    if pad_byte:
        doc['asset']['extras'] = dict(tag=pad_byte.decode('ascii'))
    doc['buffers'] = [dict(byteLength=len(blob))]
    js = json.dumps(doc).encode()
    js += b' ' * (-len(js) % 4)
    path = folder / f'{code}.glb'
    path.write_bytes(struct.pack('<4sIII4s', b'glTF', 2, 28 + len(js) + len(blob), len(js), b'JSON')
                     + js + struct.pack('<I4s', len(blob), b'BIN\0') + blob)
    if faction is None:
        (folder / 'manifest_entry.json').write_text('{}', encoding='utf-8')
    else:
        (folder / 'manifest_entry.json').write_text(json.dumps(dict(faction=faction, drawn_length=1.0)), encoding='utf-8')

    default_base = np.full((SIZE, SIZE, 3), (100, 110, 120), np.uint8)
    default_orm = np.full((SIZE, SIZE, 3), (220, 128, 10), np.uint8)
    normal = np.full((SIZE, SIZE, 3), (128, 128, 255), np.uint8)
    Image.fromarray(default_base if hull_base is None else hull_base).save(folder / 'hull_base.png')
    Image.fromarray(default_orm if hull_orm is None else hull_orm).save(folder / 'hull_orm.png')
    Image.fromarray(normal).save(folder / 'normal.png')
    if has_parts:
        Image.fromarray(default_base if parts_base is None else parts_base).save(folder / 'parts_base.png')
        Image.fromarray(default_orm if parts_orm is None else parts_orm).save(folder / 'parts_orm.png')
    return path


def _run_p1a(path, expected=(), extra=(), mode='--strict'):
    result = subprocess.run([sys.executable, str(HERE / 'surface_gate.py'), mode, str(path), *extra],
                            capture_output=True, text=True)
    assert result.returncode == int(bool(expected) and mode == '--strict'), (path.name, result.returncode, result.stderr)
    ship, = json.loads(result.stdout)['ships']
    failed = {f.split()[0].split('.')[-1] for f in ship['failures']}
    assert failed == set(expected), (path.name, failed, expected, result.stderr)
    for metric in expected:
        assert metric in result.stderr and 'requires' in result.stderr, (metric, result.stderr)
    return ship


def _ashfall_maps(red_rgb, red_metal_u8, red_cols=48):
    """Build hull base/ORM maps with grey iron background and a band of Ashfall red paint."""
    base = np.full((SIZE, SIZE, 3), (90, 92, 95), np.uint8)
    orm = np.full((SIZE, SIZE, 3), (220, 140, 180), np.uint8)
    if red_cols > 0:
        base[:, 16:16 + red_cols] = red_rgb
        orm[:, 16:16 + red_cols, 2] = red_metal_u8
    return base, orm


def check_p1a_material_and_ashfall_gates(tmp):
    root = tmp / 'P1A'
    # 1. Known-faction unity baseColorFactor and scalar metallic/roughness locks on exact <CODE>_hull and <CODE>_parts.
    p = _p1a_fixture(root / 'bcf_omitted', faction='meridian')
    _run_p1a(p)
    p = _p1a_fixture(root / 'bcf_within_tol', faction='meridian',
                     hull_pbr=dict(baseColorFactor=[0.996, 1.0, 1.0, 1.0], metallicFactor=0.997, roughnessFactor=1.003))
    _run_p1a(p)
    p = _p1a_fixture(root / 'bcf_rgb_fail', faction='meridian',
                     hull_pbr=dict(baseColorFactor=[0.57, 0.52, 0.5, 1.0]))
    _run_p1a(p, ['base_color_factor'])
    _run_p1a(p, ['base_color_factor'], mode='--report-only')
    p = _p1a_fixture(root / 'bcf_alpha_fail', faction='meridian',
                     hull_pbr=dict(baseColorFactor=[1.0, 1.0, 1.0, 0.8]))
    _run_p1a(p, ['base_color_factor'])
    p = _p1a_fixture(root / 'bcf_parts_fail', faction='meridian',
                     parts_pbr=dict(baseColorFactor=[0.6, 0.6, 0.6, 1.0]))
    ship_parts = _run_p1a(p, ['base_color_factor'])
    assert any(f.startswith('parts.base_color_factor ') for f in ship_parts['failures']), ship_parts['failures']
    p = _p1a_fixture(root / 'scalar_metal_fail', faction='meridian', hull_pbr=dict(metallicFactor=0.5))
    _run_p1a(p, ['metallic_factor'])
    p = _p1a_fixture(root / 'scalar_rough_fail', faction='meridian', hull_pbr=dict(roughnessFactor=0.5))
    _run_p1a(p, ['roughness_factor'])
    # Non-exact material names (bare 'hull' and non-hull extras like p3_glow_hull) stay outside the exact-name lock.
    p = _p1a_fixture(root / 'non_exact_hull', faction='meridian', hull_mat_name='hull',
                     hull_pbr=dict(baseColorFactor=[0.5, 0.5, 0.5, 1.0]))
    _run_p1a(p)
    p = _p1a_fixture(root / 'glow_ignored', faction='meridian',
                     extra_mat=dict(name='p3_glow_hull', pbrMetallicRoughness=dict(
                         baseColorFactor=[0.01, 0.01, 0.01, 1.0], metallicFactor=0.0, roughnessFactor=0.2)))
    _run_p1a(p)
    print('PASS P1A known-faction unity baseColorFactor and scalar metallic/roughness locks')

    # 2. Code + exact GLB SHA waiver registry (positive, SHA mismatch, bcf mismatch, scalar M/R not waived).
    good_red_b, good_red_o = _ashfall_maps((100, 30, 30), 10, red_cols=48)
    waived_p = _p1a_fixture(root / 'sha_waived', code='W1_11', faction='hullbreakers',
                            hull_pbr=dict(baseColorFactor=[0.57, 0.52, 0.5, 1.0]),
                            hull_base=good_red_b, hull_orm=good_red_o)
    waived_sha = hashlib.sha256(waived_p.read_bytes()).hexdigest()
    wfile = root / 'waivers.json'
    wfile.write_text(json.dumps(dict(
        schema_version=1, bcf_tol=0.005,
        sha_waivers={'W1_11': {waived_sha: dict(reason='selftest', base_color_factor=dict(hull=[0.57, 0.52, 0.5, 1.0]))}},
        faction_code_allowlist={},
    )), encoding='utf-8')
    wship = _run_p1a(waived_p, extra=['--waivers', str(wfile)])
    assert wship['glb_sha256'] == waived_sha and wship['atlases'][0]['base_color_factor_waiver'] == f'sha:{waived_sha[:12]}'
    # Different GLB bytes -> different SHA -> fails base_color_factor.
    mut_p = _p1a_fixture(root / 'sha_mismatch', code='W1_11', faction='hullbreakers',
                         hull_pbr=dict(baseColorFactor=[0.57, 0.52, 0.5, 1.0]),
                         hull_base=good_red_b, hull_orm=good_red_o, pad_byte=b'x')
    _run_p1a(mut_p, ['base_color_factor'], extra=['--waivers', str(wfile)])
    # Wrong expected factor for the same SHA -> fails base_color_factor.
    wfile_bad = root / 'waivers_bad_bcf.json'
    wfile_bad.write_text(json.dumps(dict(
        schema_version=1, bcf_tol=0.005,
        sha_waivers={'W1_11': {waived_sha: dict(reason='selftest', base_color_factor=dict(hull=[0.66, 0.6, 0.56, 1.0]))}},
        faction_code_allowlist={},
    )), encoding='utf-8')
    _run_p1a(waived_p, ['base_color_factor'], extra=['--waivers', str(wfile_bad)])
    # Scalar metallicFactor still fails even when baseColorFactor is SHA-waived.
    mf_p = _p1a_fixture(root / 'sha_waived_bad_m', code='W1_11', faction='hullbreakers',
                        hull_pbr=dict(baseColorFactor=[0.57, 0.52, 0.5, 1.0], metallicFactor=0.4),
                        hull_base=good_red_b, hull_orm=good_red_o)
    mf_sha = hashlib.sha256(mf_p.read_bytes()).hexdigest()
    wfile_mf = root / 'waivers_mf.json'
    wfile_mf.write_text(json.dumps(dict(
        schema_version=1, bcf_tol=0.005,
        sha_waivers={'W1_11': {mf_sha: dict(reason='selftest', base_color_factor=dict(hull=[0.57, 0.52, 0.5, 1.0]))}},
        faction_code_allowlist={},
    )), encoding='utf-8')
    _run_p1a(mf_p, ['metallic_factor'], extra=['--waivers', str(wfile_mf)])
    print('PASS P1A code+SHA waiver positive and negative cases')

    # 3. Real material_waivers.json voidsworn .25/.31 allowlist (stack.py:409-412).
    p = _p1a_fixture(root / 'vs_allow_ok', code='V16_37', faction='sunward',
                     hull_pbr=dict(baseColorFactor=[0.25, 0.25, 0.25, 1.0]),
                     parts_pbr=dict(baseColorFactor=[0.31, 0.31, 0.31, 1.0]))
    vship = _run_p1a(p)
    assert all(a.get('base_color_factor_waiver') == 'allowlist:voidsworn:V16_37' for a in vship['atlases'])
    p = _p1a_fixture(root / 'vs_allow_wrong_val', code='V16_37', faction='sunward',
                     hull_pbr=dict(baseColorFactor=[0.4, 0.4, 0.4, 1.0]))
    _run_p1a(p, ['base_color_factor'])
    p = _p1a_fixture(root / 'vs_unlisted_code', code='V99_99', faction='sunward',
                     hull_pbr=dict(baseColorFactor=[0.25, 0.25, 0.25, 1.0]))
    _run_p1a(p, ['base_color_factor'])
    print('PASS P1A voidsworn .25/.31 allowlist positive and negative cases')

    # 4. Ashfall (corsair / hullbreakers, hull atlas only) occupied-red PBR gate.
    # Pass: standard dielectric red (R=100, sat=0.70, metal=0.039).
    ash_b, ash_o = _ashfall_maps((100, 30, 30), 10, red_cols=32)
    p = _p1a_fixture(root / 'ash_pass', faction='hullbreakers', hull_base=ash_b, hull_orm=ash_o)
    ash_ship = _run_p1a(p)
    assert ash_ship['atlases'][0]['ashfall_red_share_pct'] > 30.0
    # Pass: C13-like bright saturated red (R=125 > 110, sat=0.80 >= 0.65, metal=0.039).
    c13_b, c13_o = _ashfall_maps((125, 25, 25), 10, red_cols=24)
    _run_p1a(_p1a_fixture(root / 'ash_pass_c13', faction='corsair', hull_base=c13_b, hull_orm=c13_o))
    # Pass: C19-P3-like muted darker red (R=98 <= 110, sat=0.592 < 0.65, metal=0.082).
    c19_b, c19_o = _ashfall_maps((98, 40, 40), 21, red_cols=40)
    _run_p1a(_p1a_fixture(root / 'ash_pass_c19p3', faction='hullbreakers', hull_base=c19_b, hull_orm=c19_o))
    # Fail A: metallic red (metal=0.349 > 0.15).
    fa_b, fa_o = _ashfall_maps((115, 30, 30), 89, red_cols=32)
    fa_p = _p1a_fixture(root / 'ash_fail_a', faction='hullbreakers', hull_base=fa_b, hull_orm=fa_o)
    _run_p1a(fa_p, ['ashfall_red_metal_median'])
    _run_p1a(fa_p, ['ashfall_red_metal_median'], mode='--report-only')
    # Fail B (calibration): salmon washed red (R=128 > 110 and sat=0.594 < 0.65, dielectric metal=0.039).
    fb_b, fb_o = _ashfall_maps((128, 52, 52), 10, red_cols=32)
    _run_p1a(_p1a_fixture(root / 'ash_fail_b', faction='corsair', hull_base=fb_b, hull_orm=fb_o),
             ['ashfall_red_calibration'])
    # Fail C: missing red (0% red) and starved red (about 5% < 10%).
    fc0_b, fc0_o = _ashfall_maps((100, 30, 30), 10, red_cols=0)
    _run_p1a(_p1a_fixture(root / 'ash_fail_c0', faction='hullbreakers', hull_base=fc0_b, hull_orm=fc0_o),
             ['ashfall_red_share_pct'])
    fc5_b, fc5_o = _ashfall_maps((100, 30, 30), 10, red_cols=5)
    _run_p1a(_p1a_fixture(root / 'ash_fail_c5', faction='hullbreakers', hull_base=fc5_b, hull_orm=fc5_o),
             ['ashfall_red_share_pct'])
    # Hull-only scope: salmon/metallic red on parts must NOT fail when hull passes.
    _run_p1a(_p1a_fixture(root / 'ash_parts_exempt', faction='hullbreakers',
                          hull_base=ash_b, hull_orm=ash_o, parts_base=fb_b, parts_orm=fa_o))
    # Non-Ashfall faction with metallic red hull must NOT trigger Ashfall gate.
    _run_p1a(_p1a_fixture(root / 'meridian_red_ok', faction='meridian', hull_base=fa_b, hull_orm=fa_o))
    # Direct unit checks: 4-channel RGBA input never lets alpha pollute max(), and huge ints never raise OverflowError.
    rgba_red = np.full((16, 4), (100, 30, 30, 255), np.uint8)
    rgba_stats = surface_gate.ashfall_red_stats(rgba_red, np.full((16,), 0.04, np.float32))
    assert rgba_stats['ashfall_red_share_pct'] == 100.0 and rgba_stats['ashfall_red_r_median'] == 100.0, rgba_stats
    assert not surface_gate._finite_real(10 ** 400) and not surface_gate._finite_real(True)
    print('PASS P1A Ashfall occupied-red PBR gate (pass, Fail A, Fail B, Fail C, hull-only and faction scoping)')


if __name__ == '__main__':
    main()
