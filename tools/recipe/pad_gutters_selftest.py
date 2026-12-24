# Issue 4376: prove tools/recipe/pad_gutters.py on tiny made-up ships in a temporary folder. No Blender, no Godot, no
# installed ship. The ship is a 128 x 128 atlas with two flat islands ten texels apart, a rotated triangle and a small
# island far from the rest. Every check reads the files the tool wrote, and the planted failures must be caught.
# usage: python pad_gutters_selftest.py       (exit 0 when every case behaves; SKIP and exit 0 without numpy or PIL)
import base64
import contextlib
import functools
import io
import json
import os
from pathlib import Path
import shutil
import struct
import sys
import tempfile
import time
import zlib

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
try:
    import numpy as np
    from PIL import Image
except ImportError as e:
    print(f'SKIP pad_gutters selftest: {e.name} is not installed here')
    sys.exit(0)
import pad_gutters as P  # noqa: E402

N = 128
RED, BLUE = (200, 60, 40), (30, 90, 210)
# Island boxes in texels: left, top, right, bottom. RED and BLUE face each other over columns 40 to 49.
BOXES = dict(red=(16, 16, 40, 56), blue=(50, 16, 80, 56), small=(100, 100, 108, 108))
CORNER = [(20, 80), (52, 72), (40, 104)]      # a rotated triangle: its edges cross texels
bad = 0


def check(name, ok, detail=''):
    global bad
    bad += not ok
    print('ok   ' if ok else 'WRONG', name, detail if not ok else '')


def quad(x0, y0, x1, y1):
    return [[(x0, y0), (x1, y0), (x1, y1)], [(x0, y0), (x1, y1), (x0, y1)]]


def triangles(size=N):
    tri = [t for box in BOXES.values() for t in quad(*box)] + [CORNER]
    return np.array(tri, float) / size


@functools.cache
def inside(size=N):
    """the island texels, worked out one by one without the tool's rasteriser"""
    mask = np.zeros((size, size), bool)
    for x0, y0, x1, y1 in BOXES.values():
        mask[y0:y1, x0:x1] = True
    for y in range(size):
        for x in range(size):
            side = [(b[0] - a[0]) * (y + .5 - a[1]) - (b[1] - a[1]) * (x + .5 - a[0])
                    for a, b in zip(CORNER, CORNER[1:] + CORNER[:1])]
            mask[y, x] |= min(side) >= 0 or max(side) <= 0
    mask.setflags(write=False)
    return mask


def glb(path, uv, images, materials=None, extra=None, strip_uv=False, wrap=None, index=None):
    """a small glb: one mesh with one primitive per material, all with the same UVs"""
    uv = np.asarray(uv, '<f4').reshape(-1, 2)
    index = np.arange(len(uv), dtype='<u2') if index is None else index
    blob = uv.tobytes() + index.tobytes()
    blob += b'\0' * (-len(blob) % 4)
    names = list(images)
    materials = materials or [dict(
        pbrMetallicRoughness={k: dict(index=names.index(r)) for k, r in
                              (('baseColorTexture', 'base'), ('metallicRoughnessTexture', 'orm')) if r in names},
        **{k: dict(index=names.index(r)) for k, r in
           (('normalTexture', 'normal'), ('occlusionTexture', 'orm'), ('emissiveTexture', 'emission')) if r in names})]
    doc = dict(asset=dict(version='2.0'), buffers=[dict(byteLength=len(blob))],
               bufferViews=[dict(buffer=0, byteOffset=0, byteLength=uv.nbytes),
                            dict(buffer=0, byteOffset=uv.nbytes, byteLength=index.nbytes)],
               accessors=[dict(bufferView=0, componentType=5126, count=len(uv), type='VEC2'),
                          dict(bufferView=1, componentType=5122 if index.dtype.kind == 'i' else 5123, count=len(index), type='SCALAR')],
               images=[dict(uri=u) for u in images.values()], textures=[dict(source=i) for i in range(len(names))],
               materials=materials,
               meshes=[dict(primitives=[dict(attributes=dict(POSITION=0) if strip_uv else dict(TEXCOORD_0=0), indices=1, material=i)
                                        for i in range(len(materials))])])
    if wrap:
        doc['samplers'] = [dict(wrapS=wrap[0], wrapT=wrap[1])]
        for texture in doc['textures']:
            texture['sampler'] = 0
    doc.update(extra or {})
    data = json.dumps(doc).encode()
    data += b' ' * (-len(data) % 4)
    path.write_bytes(struct.pack('<4sIII4s', b'glTF', 2, 28 + len(data) + len(blob), len(data), b'JSON') + data
                     + struct.pack('<I4s', len(blob), b'BIN\0') + blob)


def paint():
    """the four maps, black outside the islands as an unpadded bake leaves them, with a little detail on the islands"""
    mask = inside()
    y, x = np.mgrid[:N, :N]
    grain = ((x * 7 + y * 13) % 9)[..., None].astype(np.uint8)
    base = np.zeros((N, N, 3), np.uint8)
    base[:] = np.where(x[..., None] < 45, RED, BLUE)
    maps = dict(base=base + grain, orm=np.full((N, N, 3), (240, 120, 30), np.uint8) + grain,
                normal=np.full((N, N, 3), (150, 110, 235), np.uint8) + grain,
                emission=np.full((N, N, 3), (90, 200, 250), np.uint8))
    for a in maps.values():
        a[~mask] = 0
    return maps


FILES = dict(base='T_base.png', orm='T_orm.png', normal='T_normal.png', emission='T_emission.png')


def ship(folder, maps=None, files=FILES, **options):
    folder.mkdir(parents=True)
    maps = maps or paint()
    for role, name in files.items():
        Image.fromarray(maps[role]).save(folder / name, **(dict(quality=95) if name.endswith('jpg') else {}))
    glb(folder / 'T.glb', triangles(), files, **options)
    return maps


def run(*args):
    """(exit code, everything printed); an uncaught error is a failed case, not a crash of the selftest"""
    out = io.StringIO()
    with contextlib.redirect_stdout(out), contextlib.redirect_stderr(out):
        try:
            code = P.main([str(a) for a in args])
        except SystemExit as e:
            code = e.code
        except Exception as e:      # noqa: BLE001
            code = f'uncaught {type(e).__name__}: {e}'
    return code, out.getvalue()


def read(path):
    with Image.open(path) as im:
        return np.asarray(im)


def snapshot(folder):
    return {p.relative_to(folder).as_posix(): p.read_bytes() for p in folder.rglob('*') if p.is_file()}


def mip3_error(a, mask, truth):
    """mean colour error of the 8 x 8 blocks an island only partly covers, against the island's own colour"""
    errors = []
    for y in range(0, N, 8):
        for x in range(0, N, 8):
            here = mask[y:y + 8, x:x + 8]
            if here.any() and not here.all():
                block = (slice(y, y + 8), slice(x, x + 8))
                errors.append(np.abs(a[block].mean(axis=(0, 1)) - truth[block][here].mean(axis=0)).max())
    return float(np.mean(errors))


def distance(mask):
    """distance from every texel to the nearest island texel, by brute force"""
    ys, xs = np.nonzero(mask)
    y, x = np.mgrid[:N, :N]
    return np.sqrt(((y[..., None] - ys) ** 2 + (x[..., None] - xs) ** 2).min(axis=2))


def core_cases(root):
    maps, mask = ship(root / 'plain'), inside()
    before, far = snapshot(root / 'plain'), distance(mask)
    code, text = run(root / 'plain', '--check-only', '--json', root / 'plain.json')
    check('check-only on black gutters exits 1', code == 1, text)
    check('check-only writes nothing in the ship folder', snapshot(root / 'plain') == before)
    code, _ = run(root / 'plain')
    check('no mode flag is a dry run', code == 1 and snapshot(root / 'plain') == before)
    rows = {m['role']: m for m in json.loads((root / 'plain.json').read_text())['ships'][0]['maps']}
    check('the report shows a fully black ring and band', all(
        rows['base']['before'][k] > 99 and rows['base']['after'][k] == 0
        for k in ('ring_1_2_unpadded_pct', 'band_3_16_unpadded_pct')), str(rows['base']))

    code, text = run(root / 'plain', '--out-dir', root / 'padded')
    check('out-dir exits 0 and leaves the source alone', code == 0 and snapshot(root / 'plain') == before, text)
    out = {role: read(root / 'padded' / name) for role, name in FILES.items()}
    for role in ('base', 'orm', 'normal'):
        check(f'{role}: island texels are byte for byte the same', np.array_equal(out[role][mask], maps[role][mask]))
        near = ~mask & (far <= 16)
        check(f'{role}: no black texel within 16 of an island', not (out[role][near].max(axis=1) <= 1).any())
    check('base and orm: nothing past the pad is touched', not any(out[r][far > 16.001].any() for r in ('base', 'orm')))
    check('normal: the far background is flat, never black', (out['normal'][far > 16.001] == (128, 128, 255)).all())
    near = ~mask & (far <= 16)
    check('normal: the gutter takes the island normals, not flat', (out['normal'][near][:, 0] >= 150).all())
    check('emission: the file is the same, its gutters black', (root / 'padded' / FILES['emission']).read_bytes()
          == before[FILES['emission']] and not out['emission'][~mask].any())

    # Columns 40 to 49 are empty between RED and BLUE: 40 to 44 belong to RED, 45 to 49 to BLUE.
    gap = out['base'][24:48, 40:50, 0]
    check('two islands meet halfway', (gap[:, :5] >= 200).all() and (gap[:, 5:] <= 40).all(), str(gap[0]))
    ys, xs = np.nonzero(near)
    seed_y, seed_x = np.nonzero(mask)
    good = 0
    for y, x in zip(ys, xs):
        d = (seed_y - y) ** 2 + (seed_x - x) ** 2
        tie = d == d.min()
        good += any(all((out[r][y, x] == maps[r][sy, sx]).all() for r in ('base', 'orm', 'normal'))
                    for sy, sx in zip(seed_y[tie], seed_x[tie]))
    check('every padded texel is its true nearest island texel, the same one in all maps', good == len(ys), f'{good} of {len(ys)}')

    was, now = (mip3_error(a, mask, maps['base']) for a in (maps['base'], out['base']))
    check('mip 3 island edge error falls at least five times', was > 40 and now * 5 < was, f'{was:.1f} to {now:.1f}')
    check('the tool measures the same edge error', abs(rows['base']['before']['mip3_edge_error'] - was) < was * .5
          and rows['base']['after']['mip3_wrong_pct'] < rows['base']['before']['mip3_wrong_pct'] / 3, str(rows['base']))

    code, text = run(root / 'padded', '--check-only')
    check('check-only on the padded copy exits 0', code == 0, text)
    padded = snapshot(root / 'padded')
    code, _ = run(root / 'padded', '--in-place')
    check('padding twice changes nothing', code == 0 and snapshot(root / 'padded') == padded)

    ship(root / 'inplace')
    code, _ = run(root / 'inplace', '--in-place')
    check('in-place writes the same maps and leaves no temporary file', code == 0 and snapshot(root / 'inplace') == padded)
    ship(root / 'pad4')
    run(root / 'pad4', '--in-place', '--pad', 4)
    a = read(root / 'pad4' / FILES['base'])
    check('--pad 4 stops at 4', a[~mask & (far <= 4)].any(axis=1).all() and not a[far > 4.001].any())
    code, _ = run(root / 'pad4', '--in-place', '--fill-all')
    a = read(root / 'pad4' / FILES['base'])
    check('--fill-all leaves no black texel', code == 0 and (a.max(axis=2) > 1).all() and (a[mask] == maps['base'][mask]).all())


def rim_cases(root):
    # A bake that missed the outer texel of RED: black on the rim, paint inside. ORM shows it was never baked.
    maps = paint()
    rim = np.zeros((N, N), bool)
    rim[16:56, 39] = True
    for role in ('base', 'orm', 'normal'):
        maps[role][rim] = 0
    ship(root / 'rim', maps)
    code, _ = run(root / 'rim', '--in-place')
    a = read(root / 'rim' / FILES['base'])
    check('an unbaked rim is not copied outward', code == 0 and (a[24:48, 40:44, 0] >= 200).all(), str(a[30, 38:46, 0]))
    check('and the rim itself is not changed', not a[rim].any())

    # One map alone can miss its rim: the others are intact, and only that one is padded from further inside.
    for role in ('base', 'orm', 'normal'):
        for width in (1, 2):
            maps = paint()
            rim = np.zeros((N, N), bool)
            rim[16:56, 40 - width:40] = True
            maps[role][rim] = 0
            folder = root / f'rim_{role}_{width}'
            ship(folder, maps)
            code, text = run(folder, '--in-place', '--pad', 16)
            a = {k: read(folder / v) for k, v in FILES.items()}
            check(f'only {role} misses {width} texels of its rim: no gutter texel stays black', code == 0 and all(
                a[k][16:56, 40:45].any(axis=2).all() for k in ('base', 'orm', 'normal')) and not a[role][rim].any(), text)
            check(f'{role} {width}: the paint inside its rim is copied, and it checks clean', (
                a[role][24:48, 40] == maps[role][24:48, 39 - width]).all() and run(folder, '--pad', 16)[0] == run(folder)[0] == 0)
            check(f'{role} {width}: the other maps still copy their own rim', all(
                (a[k][24:48, 40] == maps[k][24:48, 39]).all() for k in ('base', 'orm', 'normal') if k != role))
            a[role] = a[role].copy()
            a[role][16:56, 40:45] = 0
            Image.fromarray(a[role]).save(folder / FILES[role])
            check(f'{role} {width}: a black gutter beside that rim is found', run(folder)[0] == run(folder, '--pad', 16)[0] == 1)
    # --pad counts from the edge of the island, not from the paint inside its unbaked rim.
    box, away = np.zeros((N, N), bool), (P.CLAMP, P.CLAMP)
    box[24:56, 24:56] = True
    for reach in (1, 2, 16, 40):
        a, orm = np.zeros((N, N, 3), np.uint8), np.zeros((N, N, 3), np.uint8)
        a[box], orm[box] = RED, (240, 120, 30)
        a[24:56, 54:56] = 0
        folder = root / f'reach_{reach}'
        ship(folder, dict(base=a, orm=orm), files=dict(base='T_base.png', orm='T_orm.png'))
        glb(folder / 'T.glb', np.array(quad(24, 24, 56, 56), float) / N, dict(base='T_base.png', orm='T_orm.png'), wrap=away)
        code, text = run(folder, '--in-place', '--pad', reach)
        far = distance(box)
        b, c = read(folder / 'T_base.png'), read(folder / 'T_orm.png')
        want = (far > 0) & (far <= reach)
        check(f'--pad {reach} fills exactly {reach} texels beside an unbaked rim', code == 0 and all(np.array_equal(
            x.any(axis=2) & ~box, want) for x in (b, c)) and (b[want] == RED).all() and run(folder, '--pad', reach)[0] == 0, text)
        b = b.copy()
        b[40, 55 + reach] = 0
        Image.fromarray(b).save(folder / 'T_base.png')
        check(f'--pad {reach}: its outermost texel is checked', run(folder, '--pad', reach)[0] == 1)
    a = np.zeros((N, N, 3), np.uint8)
    a[box] = RED
    a[24:56, 54:56] = 0
    a[(distance(box) > 0) & (distance(box) <= 16)] = RED
    a[24:56, 56:58] = 0
    folder = root / 'ring_check'
    ship(folder, dict(base=a), files=dict(base='T_base.png'))
    glb(folder / 'T.glb', np.array(quad(24, 24, 56, 56), float) / N, dict(base='T_base.png'), wrap=away)
    code, text = run(folder, '--json', root / 'ring.json')
    row = json.loads((root / 'ring.json').read_text())['ships'][0]['maps'][0]['before']
    ring = (distance(box) > 0) & (distance(box) <= 2)
    check('the report counts its rings from the island too', code == 1 and row['ring_1_2_texels'] == ring.sum()
          and row['ring_1_2_unpadded_pct'] == 100 * 64 / ring.sum(), text)

    # A really black island beside a painted one keeps its own black, however thin it is and however narrow the gap.
    for name, red, dark in (('strip', (20, 24, 40, 64), quad(41, 24, 43, 64)), ('wide', (20, 24, 40, 64), quad(42, 24, 46, 64)),
                            ('astra', (24, 24, 56, 56), quad(57, 32, 59, 48)), ('tip', (10, 24, 40, 64), [[(42, 44), (72, 29), (72, 59)]])):
        uv = np.array([*quad(*red), *dark], float) / N
        spot = P.coverage({away: np.array(dark, float) / N}, (N, N))[0]
        a, orm = np.zeros((N, N, 3), np.uint8), np.zeros((N, N, 3), np.uint8)
        a[red[1]:red[3], red[0]:red[2]] = RED
        orm[P.coverage({away: uv}, (N, N))[0]] = (240, 120, 30)
        folder = root / f'beside_{name}'
        ship(folder, dict(base=a, orm=orm), files=dict(base='T_base.png', orm='T_orm.png'))
        glb(folder / 'T.glb', uv, dict(base='T_base.png', orm='T_orm.png'), wrap=away)
        code, text = run(folder, '--in-place', '--pad', 16)
        b, near = read(folder / 'T_base.png'), distance(spot)
        other = np.zeros((N, N), bool)
        other[red[1]:red[3], red[0]:red[2]] = True
        own = (near > 0) & (near < distance(other)) & (near <= 16)
        check(f'a black island one gap from paint keeps its black gutter, {name}', code == 0 and own.sum() > 40 and not b[own].any()
              and run(folder)[0] == run(folder, '--pad', 16)[0] == 0, f'{b[own].any(axis=1).sum()} of {own.sum()} {text}')
    # A black sliver far from any paint: its gutter is part of --pad too.
    a = np.zeros((N, N, 3), np.uint8)
    a[box] = RED
    folder = root / 'far_sliver'
    ship(folder, dict(base=a), files=dict(base='T_base.png'))
    glb(folder / 'T.glb', np.array([*quad(24, 24, 56, 56), [(110.45, 90), (110.55, 90), (110.5, 120)]], float) / N,
        dict(base='T_base.png'), wrap=away)
    code, text = run(folder, '--in-place', '--pad', 4)
    b = read(folder / 'T_base.png')
    check('beside a far black sliver the pad is filled as well', code == 0 and (b[95:105, [106, 109, 111, 114]] == RED).all()
          and not b[95:105, [105, 110, 115]].any() and run(folder, '--pad', 4)[0] == 0, text)

    # Black that carries on into the island is paint, also where it meets another colour: the gutter beside it stays black.
    for width in (3, 10):
        maps = paint()
        maps['base'][16:56, 40 - width:40] = 0
        ship(root / f'panel_{width}', maps)
        code, text = run(root / f'panel_{width}', '--in-place', '--pad', 16)
        a = read(root / f'panel_{width}' / FILES['base'])
        check(f'a black panel {width} texels wide pads with its own black', code == 0 and not a[24:48, 40:45].any()
              and a[24:48, 45:50].any(axis=2).all() and run(root / f'panel_{width}')[0] == 0, text)

    # An island that is really black keeps a black gutter, and that is clean.
    maps = paint()
    maps['base'][16:56, 16:40] = 0
    ship(root / 'dark', maps)
    code, _ = run(root / 'dark', '--in-place')
    a = read(root / 'dark' / FILES['base'])
    check('a truly black island pads with its own black', code == 0 and not a[24:48, 40:45].any() and a[24:48, 45:50].any(axis=2).all())
    check('and then checks clean', run(root / 'dark')[0] == 0)

    # A sliver a tenth of a texel thick runs down the gap through texel centres. It must not claim the gap for itself.
    folder = root / 'sliver'
    ship(folder)
    line = np.array([[(44.45, 16), (44.55, 16), (44.5, 56)]]) / N
    glb(folder / 'T.glb', np.concatenate([triangles(), line]), FILES)
    source = read(folder / FILES['base']).copy()
    source[:, 44] = 0
    Image.fromarray(source).save(folder / FILES['base'])
    code, _ = run(folder, '--in-place')
    a = read(folder / FILES['base'])
    check('a black sliver does not spread', code == 0 and a[24:40, [40, 43, 45, 49]].any(axis=2).all())


def format_cases(root):
    mask = inside()
    files = dict(FILES, base='T_base.jpg')
    extra = dict(nodes=[dict(extras=dict(interior_map_means={'T_base.jpg': [.1, .2, .3]}))])
    ship(root / 'jpg', files=files, extra=extra)
    source = read(root / 'jpg' / 'T_base.jpg')
    code, text = run(root / 'jpg', '--out-dir', root / 'jpg_out')
    doc, _ = P.read_glb(root / 'jpg_out' / 'T.glb')
    check('a JPEG base becomes a PNG and the glb names it', code == 0 and doc['images'][0]['uri'] == 'T_base.png'
          and doc['nodes'][0]['extras']['interior_map_means'] == {'T_base.png': [.1, .2, .3]}
          and not (root / 'jpg_out' / 'T_base.jpg').exists(), text)
    a = read(root / 'jpg_out' / 'T_base.png')
    check('its island texels are the decoded JPEG exactly', np.array_equal(a[mask], source[mask]))
    check('the copy checks clean', run(root / 'jpg_out')[0] == 0)
    old_bin, new_bin = (P.read_glb(root / d / 'T.glb')[1] for d in ('jpg', 'jpg_out'))
    check('the glb geometry is untouched', old_bin == new_bin)

    code, text = run(root / 'jpg', '--out-dir', root / 'jpg_keep', '--keep-format')
    with Image.open(root / 'jpg_keep' / 'T_base.jpg') as im:
        kept = im.format
    check('--keep-format stays JPEG and says island texels changed', code == 0 and kept == 'JPEG' and 're-encoded' in text, text)
    check('a kept JPEG checks clean', run(root / 'jpg_keep')[0] == 0)

    ship(root / 'clash', files=files)
    (root / 'clash' / 'T_base.png').write_bytes(b'someone else')
    before = snapshot(root / 'clash')
    code, text = run(root / 'clash', '--in-place')
    check('an unrelated T_base.png is never overwritten', code == 2 and snapshot(root / 'clash') == before, text)

    maps = paint()
    alpha = np.where(mask, 200, 255).astype(np.uint8)
    maps['base'] = np.dstack([maps['base'], alpha])
    ship(root / 'alpha', maps)
    run(root / 'alpha', '--in-place', '--json', root / 'alpha.json')
    row = next(m for m in json.loads((root / 'alpha.json').read_text())['ships'][0]['maps'] if m['role'] == 'base')
    check('opaque black still counts as black', row['before']['ring_1_2_unpadded_pct'] > 99, str(row))
    a = read(root / 'alpha' / FILES['base'])
    check('an alpha channel is kept as it is', a.shape[2] == 4 and np.array_equal(a[..., 3], alpha) and a[30, 41, 0] >= 200)

    ship(root / 'case')
    glb(root / 'case' / 'T.glb', triangles(), dict(FILES, base='./t_BASE.png'))
    code, text = run(root / 'case', '--in-place')
    check('a map named in the wrong case is found', code == 0 and read(root / 'case' / FILES['base'])[30, 41, 0] >= 200, text)


def binding_cases(root):
    # A second glb (a wreck) uses another part of the same maps: that part is an island too. Its normals were never baked.
    maps = paint()
    maps['base'][60:68, 90:120] = (9, 180, 9)
    ship(root / 'two', maps)
    glb(root / 'two' / 'T_wreck.glb', np.array(quad(90, 60, 120, 68), float) / N, FILES)
    run(root / 'two', '--in-place')
    a = read(root / 'two' / FILES['base'])
    check('islands of every glb in the folder are kept', (a[60:68, 90:120] == (9, 180, 9)).all() and (a[58, 90:120] == (9, 180, 9)).all())
    n = read(root / 'two' / FILES['normal'])
    check('an island with black normals gets a flat gutter', (n[58, 90:120] == (128, 128, 255)).all() and not n[60:68, 90:120].any())

    # The same islands moved by whole tiles cover the same texels.
    ship(root / 'wrapped')
    glb(root / 'wrapped' / 'T.glb', triangles() + [-3, 2], FILES)
    run(root / 'wrapped', '--in-place')
    check('UVs outside 0..1 wrap', snapshot(root / 'wrapped')[FILES['base']] == snapshot(root.parent / 'core_cases' / 'inplace')[FILES['base']])
    span = P.coverage({(P.REPEAT, P.REPEAT): np.array(quad(.75, .1, 1.25, .3))}, (40, 40))[0]
    want = np.zeros((40, 40), bool)
    want[4:12, 30:] = want[4:12, :10] = True
    check('a triangle across the edge of the map covers both sides', np.array_equal(span, want))

    # A map used for emission as well as base colour is an emission map.
    ship(root / 'glow')
    both = [dict(pbrMetallicRoughness=dict(baseColorTexture=dict(index=0)), emissiveTexture=dict(index=0))]
    glb(root / 'glow' / 'T.glb', triangles(), FILES, materials=both)
    before = snapshot(root / 'glow')
    run(root / 'glow', '--in-place')
    check('a base map that also glows is skipped', snapshot(root / 'glow') == before)

    # A map outside the ship folder belongs to other ships.
    ship(root / 'yard' / 'one')
    (root / 'yard' / 'shared_inside').mkdir()
    shared = root / 'yard' / 'shared_inside' / 'S_base.png'
    Image.fromarray(paint()['base']).save(shared)
    before = shared.read_bytes()
    glb(root / 'yard' / 'one' / 'T.glb', triangles(), dict(FILES, base='../shared_inside/S_base.png'))
    code, text = run(root / 'yard' / 'one', '--in-place')
    check('a shared map is skipped by name', code == 0 and shared.read_bytes() == before and 'shared with other ships' in text, text)


def wrap_cases(root):
    # Each wrap mode against a plain model: look at every texel centre of a 5 x 5 tile plane and wrap it by hand.
    w, h = 20, 12
    tri = np.array([[(-1.31, .2), (.44, -.63), (.71, 1.37)], [(1.2, .1), (2.13, .3), (1.6, .93)], [(-.4, 1.1), (-.1, 1.2), (-.2, 1.9)]])
    y, x = (np.mgrid[-2 * h:3 * h, -2 * w:3 * w] + .5)
    by_hand = {P.REPEAT: lambda i, n: i % n, P.CLAMP: lambda i, n: np.clip(i, 0, n - 1),
               P.MIRROR: lambda i, n: np.where(i // n % 2 == 0, i % n, n - 1 - i % n)}
    good = {}
    for ws in by_hand:
        for wt in by_hand:
            want = np.zeros((h, w), bool)
            for t in tri * [w, h]:
                side = [(b[0] - a[0]) * (y - a[1]) - (b[1] - a[1]) * (x - a[0]) for a, b in zip(t, np.roll(t, -1, axis=0))]
                hit = (np.min(side, axis=0) >= 0) | (np.max(side, axis=0) <= 0)
                want[by_hand[wt](np.floor(y[hit]).astype(int), h), by_hand[ws](np.floor(x[hit]).astype(int), w)] = True
            got = P.coverage({(ws, wt): tri}, (h, w))[0]
            # Clamping may keep a few more texels, on the edge only: the ones whose centre the triangle just misses.
            spare = got & ~want
            edge = np.zeros((h, w), bool)
            if ws == P.CLAMP:
                edge[:, [0, -1]] = True
            if wt == P.CLAMP:
                edge[[0, -1]] = True
            good[ws, wt] = not (want & ~got).any() and not (spare & ~edge).any() and spare.sum() <= 4
    check('repeat, clamp and mirror cover the texels they read, in every pairing', all(good.values()), str(good))

    # The review's case: a mirrored map with U below 0. The island lies at columns 20 to 27.
    def flat_ship(name, box, size=(64, 32)):
        folder = root / name
        folder.mkdir()
        mask = np.zeros(size[::-1], bool)
        mask[box[1]:box[3], box[0]:box[2]] = True
        base = np.zeros((*mask.shape, 3), np.uint8)
        base[mask] = (np.arange(mask.sum() * 3) % 200 + 40).reshape(-1, 3)
        Image.fromarray(base).save(folder / 'T_base.png')
        return folder, base, mask

    folder, base, mask = flat_ship('mirror', (20, 4, 28, 12))
    glb(folder / 'T.glb', np.array(quad(-28, 4, -20, 12), float) / (64, 32), dict(base='T_base.png'), wrap=(P.MIRROR, P.MIRROR))
    code, text = run(folder, '--in-place')
    a = read(folder / 'T_base.png')
    check('a mirrored island keeps every texel', code == 0 and np.array_equal(a[mask], base[mask]) and a[8, 19].any(), text)
    folder, base, mask = flat_ship('clamp', (0, 4, 1, 12))
    glb(folder / 'T.glb', np.array(quad(-28, 4, -20, 12), float) / (64, 32), dict(base='T_base.png'), wrap=(P.CLAMP, P.CLAMP))
    code, text = run(folder, '--in-place')
    a = read(folder / 'T_base.png')
    check('a clamped island keeps the edge texels it reads', code == 0 and np.array_equal(a[mask], base[mask]), text)
    check('and a clamped map does not pad across to the far edge', a[8, 16].any() and not a[8, 17:].any())
    folder, base, mask = flat_ship('odd_mode', (0, 4, 8, 12))
    glb(folder / 'T.glb', np.array(quad(0, 4, 8, 12), float) / (64, 32), dict(base='T_base.png'), wrap=(1, 2))
    check('an unknown wrap mode is refused', run(folder, '--in-place')[0] == 2)

    # Where a map repeats, the texel left of column 0 is the last column.
    folder, base, mask = flat_ship('loop', (0, 0, 8, 8))
    glb(folder / 'T.glb', np.array(quad(0, 0, 8, 8), float) / (64, 32), dict(base='T_base.png'))
    code, _ = run(folder, '--check-only', '--json', root / 'loop.json')
    run(folder, '--in-place', '--pad', 4)
    a = read(folder / 'T_base.png')
    check('an island on the edge pads the opposite edge', code == 1 and np.array_equal(a[2, 60:], np.repeat(base[2:3, 0], 4, axis=0))
          and np.array_equal(a[28:, 2], np.repeat(base[0:1, 2], 4, axis=0)) and not a[2, 12:60].any() and a[31, 63].any())
    a = a.copy()
    a[:, 60:] = 0
    Image.fromarray(a).save(folder / 'T_base.png')
    check('and the check sees it missing', run(folder, '--pad', 4)[0] == 1)
    seed = np.zeros((9, 14), bool)
    seed[[0, 8, 3], [1, 7, 13]] = True
    gy, gx = np.mgrid[:9, :14]
    away = [(np.abs(gy - y), np.abs(gx - x)) for y, x in np.argwhere(seed)]
    every = np.min([np.minimum(dy, 9 - dy) ** 2 + np.minimum(dx, 14 - dx) ** 2 for dy, dx in away], axis=0)
    for reach in (3, 40):
        at, source, found = P.nearest(seed, seed, reach, (True, True))
        ys, xs = np.nonzero(seed)
        dy, dx = np.abs(at[:, None] // 14 - ys), np.abs(at[:, None] % 14 - xs)
        true = (np.minimum(dy, 9 - dy) ** 2 + np.minimum(dx, 14 - dx) ** 2)
        mine = true[np.arange(len(at)), np.argmax((ys * 14 + xs) == source[:, None], axis=1)]
        check(f'distances around the edges are exact, reach {reach}', (mine == true.min(axis=1)).all() and (mine == found).all()
              and len(at) == ((every > 0) & (every <= reach ** 2)).sum(), len(at))


def review_cases(root):
    far = distance(inside())
    # The report must never land on a map, a glb or anything else of the ship.
    ship(root / 'report')
    before = snapshot(root / 'report')
    for name, target in (('a map', root / 'report' / FILES['base']), ('the ship folder', root / 'report' / 'x.json'),
                         ('a map elsewhere', root / 'elsewhere.png'), ('a missing folder', root / 'no' / 'x.json')):
        code, text = run(root / 'report', '--check-only', '--json', target)
        check(f'--json into {name} is refused', code == 2 and snapshot(root / 'report') == before and not target.is_dir()
              and (target.exists() == (name == 'a map')), text)
    code, _ = run(root / 'report', '--out-dir', root / 'report_out', '--json', root / 'report_out' / 'x.json')
    check('--json into the output folder is refused before writing', code == 2 and not (root / 'report_out').exists())

    # Two maps that would become the same PNG.
    ship(root / 'twins', files=dict(FILES, base='T_a.jpg', orm='T_a.jpeg'))
    before = snapshot(root / 'twins')
    for flags in (('--in-place',), ('--out-dir', root / 'twins_out')):
        code, text = run(root / 'twins', *flags)
        check(f'two maps never share one PNG name ({flags[0]})', code == 2 and snapshot(root / 'twins') == before
              and not (root / 'twins_out').exists() and 'both be written' in text, text)
    check('--keep-format still pads them', run(root / 'twins', '--in-place', '--keep-format')[0] == 0)

    # A 16 bit RGB PNG, written by hand: PIL would read it as 8 bit.
    maps = ship(root / 'deep')
    deep = np.stack([maps['base'], np.full_like(maps['base'], 77)], axis=-1).reshape(N, -1)
    raw = b''.join(b'\0' + row.tobytes() for row in deep)
    chunk = lambda t, d: struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d))  # noqa: E731
    (root / 'deep' / FILES['base']).write_bytes(
        b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', N, N, 16, 2, 0, 0, 0))
        + chunk(b'IDAT', zlib.compress(raw)) + chunk(b'IEND', b''))
    with Image.open(root / 'deep' / FILES['base']) as im:
        planted = im.mode == 'RGB'
    before = snapshot(root / 'deep')
    code, text = run(root / 'deep', '--in-place')
    check('a 16 bit PNG is refused, not cut to 8 bit', planted and code == 2 and '16 bit' in text and snapshot(root / 'deep') == before, text)

    # Normal maps: flat past the pad, whether or not the gutter needed padding.
    ship(root / 'far')
    run(root / 'far', '--in-place')
    good = read(root / 'far' / FILES['normal'])
    base = (root / 'far' / FILES['base']).read_bytes()
    for name, value in (('black', 0), ('dark', 9), ('nearly flat', (128, 129, 255))):
        a = good.copy()
        a[far > 17] = value
        Image.fromarray(a).save(root / 'far' / FILES['normal'])
        code, text = run(root / 'far')
        check(f'a {name} normal background fails the check and is named', code == 1 and 'was not flat' in text, text)
        code, _ = run(root / 'far', '--in-place')
        check(f'a {name} normal background is made flat, and only that', code == 0 and (root / 'far' / FILES['base']).read_bytes() == base
              and np.array_equal(read(root / 'far' / FILES['normal']), good) and run(root / 'far')[0] == 0)
    maps = paint()
    maps['normal'][far > 17] = 9
    ship(root / 'far_dirty', maps)
    run(root / 'far_dirty', '--in-place')
    check('and with dirty gutters too', np.array_equal(read(root / 'far_dirty' / FILES['normal']), good))
    ship(root / 'far_jpg', maps, files=dict(FILES, normal='T_normal.jpg'))
    code, _ = run(root / 'far_jpg', '--in-place', '--keep-format')
    check('a kept JPEG normal map checks clean', code == 0 and run(root / 'far_jpg')[0] == 0)
    ship(root / 'far_jpg_dark', files=dict(FILES, normal='T_normal.jpg'))
    run(root / 'far_jpg_dark', '--in-place', '--keep-format')
    a = read(root / 'far_jpg_dark' / 'T_normal.jpg').copy()
    a[far > 17] = 9
    Image.fromarray(a).save(root / 'far_jpg_dark' / 'T_normal.jpg', quality=95)
    check('a dark JPEG normal background fails the check', run(root / 'far_jpg_dark')[0] == 1)
    # A sheet that repeats over the hull has paint outside this ship's UVs; only black is made flat.
    folder = root / 'sheet'
    folder.mkdir()
    a = np.full((N, N, 3), (140, 120, 250), np.uint8)
    a[100:104, 60:64] = 0
    Image.fromarray(a).save(folder / 'T_normal.png')
    glb(folder / 'T.glb', np.array(quad(-64, 0, 192, 40), float) / N, dict(normal='T_normal.png'))
    code, _ = run(folder, '--in-place')
    b = read(folder / 'T_normal.png')
    check('a repeating sheet keeps its paint', code == 0 and (b[100:104, 60:64] == P.FLAT).all()
          and np.array_equal(np.delete(b, range(100, 104), 0), np.delete(a, range(100, 104), 0)))

    # A normal map on its own with an unbaked rim: the paint inside the rim is copied, not flat.
    maps = paint()
    maps['normal'][16:56, 39] = 0
    folder = root / 'lone'
    folder.mkdir()
    Image.fromarray(maps['normal']).save(folder / 'T_normal.png')
    glb(folder / 'T.glb', triangles(), dict(normal='T_normal.png'))
    run(folder, '--in-place')
    check('a lone normal map pads from inside an unbaked rim', (read(folder / 'T_normal.png')[24:48, 40:44, 0] >= 150).all())

    # A glb image no material uses may be missing: it must not stop a relink.
    folder = root / 'spare'
    ship(folder, files=dict(FILES, base='T_base.jpg'))
    images = [dict(uri=u) for u in ('T_base.jpg', *list(FILES.values())[1:], 'gone.png', 'extra.png')]
    Image.new('RGB', (4, 4), (1, 2, 3)).save(folder / 'extra.png')
    glb(folder / 'T.glb', triangles(), dict(FILES, base='T_base.jpg'), extra=dict(images=images))
    code, text = run(folder, '--out-dir', root / 'spare_out')
    check('unused images do not stop a relink, and are copied when there', code == 0 and (root / 'spare_out' / 'extra.png').exists()
          and P.read_glb(root / 'spare_out' / 'T.glb')[0]['images'][0]['uri'] == 'T_base.png', text)


def shared_cases(root):
    yard = root / 'dock'
    for code in ('A_1', 'B_2'):
        ship(yard / code)
        glb(yard / code / 'T.glb', triangles(), dict(FILES, orm='../shared_inside/S_orm.png'))
        (yard / code / FILES['orm']).unlink()
    glb(yard / 'B_2' / 'T.glb', triangles(), dict(FILES, orm='../shared_inside/S_orm.png', emission='../A_1/T_base.png'))
    (yard / 'shared_inside').mkdir()
    Image.fromarray(paint()['orm']).save(yard / 'shared_inside' / 'S_orm.png')
    before, out = snapshot(yard), root / 'dock_out'
    code, text = run('--fleet', yard, '--out-dir', out, '--jobs', 2)
    check('a staged fleet carries its shared maps', code == 0 and snapshot(yard) == before
          and (out / 'shared_inside' / 'S_orm.png').read_bytes() == before['shared_inside/S_orm.png'], text)
    code, text = run('--fleet', out)
    check('and the staged fleet checks clean', code == 0, text)
    check('a map that is also an emission map stays black outside', (out / 'A_1' / 'T_base.png').read_bytes() == before['A_1/T_base.png'])
    code, text = run(yard / 'A_1', '--out-dir', root / 'alone')
    check('one ship with shared maps is refused before writing', code == 2 and '--fleet' in text and not (root / 'alone').exists(), text)
    # A's base is also B's emission map, or B's base on other UVs: neither ship's needs may spoil the other's.
    other = np.array(quad(41, 16, 49, 40), float) / N       # inside the gap between A's islands
    for role in ('emission', 'base'):
        yard = root / f'cross_{role}'
        ship(yard / 'A')
        ship(yard / 'B')
        glb(yard / 'B' / 'T.glb', other if role == 'base' else triangles(), {**FILES, role: '../A/T_base.png'})
        before, out = snapshot(yard), root / f'cross_{role}_out'
        code, text = run('--fleet', yard, '--out-dir', out)
        check(f'a map that is also another ship\'s {role} stays as it is', code == 0 and snapshot(yard) == before
              and (out / 'A' / 'T_base.png').read_bytes() == before['A/T_base.png'] and 'error' not in text, text)
        check('while the maps of one ship alone are padded', read(out / 'A' / FILES['orm'])[30, 41].any())
        check('and that staged fleet checks clean', run('--fleet', out)[0] == 0)
        code, text = run(yard / 'A', '--out-dir', root / 'cross_alone')
        check('nor can the owner be staged alone', code == 2 and '--fleet' in text and not (root / 'cross_alone').exists(), text)
        code, text = run(yard / 'A', '--in-place')
        after = snapshot(yard)
        check('nor does --in-place on one ship touch it', code == 0 and 'shared with other ships' in text
              and after['A/T_base.png'] == before['A/T_base.png'] and after['A/T_orm.png'] != before['A/T_orm.png'], text)


def link(path, target):
    """a folder link; on Windows a junction, which needs no special rights"""
    if os.name == 'nt':
        import _winapi
        _winapi.CreateJunction(str(target), str(path))
    else:
        path.symlink_to(target, target_is_directory=True)


def output_cases(root):
    # The output folder must be new or empty: whatever is in it, or behind a link in it, stays as it is.
    yard = root / 'links'
    for code in ('A', 'B'):
        ship(yard / code)
        glb(yard / code / 'T.glb', triangles(), dict(FILES, orm='../shared_inside/S_orm.png'))
    (yard / 'shared_inside').mkdir()
    Image.fromarray(paint()['orm']).save(yard / 'shared_inside' / 'S_orm.png')
    before = snapshot(yard)
    for name in ('A', 'shared_inside'):
        out = root / f'links_out_{name}'
        out.mkdir()
        link(out / name, yard / name)
        code, text = run('--fleet', yard, '--out-dir', out)
        check(f'an output folder with a link to the source {name} is refused', code == 2 and snapshot(yard) == before
              and [p.name for p in out.iterdir()] == [name], text)
        os.unlink(out / name)
    link(root / 'links_self', yard)
    code, text = run('--fleet', yard, '--out-dir', root / 'links_self')
    check('an output folder that is a link to the source is refused', code == 2 and snapshot(yard) == before, text)
    code, text = run('--fleet', yard, '--out-dir', root / 'links_self' / 'A' / 'new')
    check('so is a new folder below that link', code == 2 and snapshot(yard) == before, text)
    os.unlink(root / 'links_self')
    # A ship folder that is itself a link: its real folder is a source too.
    ship(root / 'real_ship')
    before = snapshot(root / 'real_ship')
    (root / 'linked_yard').mkdir()
    link(root / 'linked_yard' / 'L', root / 'real_ship')
    code, text = run('--fleet', root / 'linked_yard', '--out-dir', root / 'real_ship' / 'new')
    check('an output folder inside a linked ship is refused', code == 2 and snapshot(root / 'real_ship') == before, text)
    code, text = run('--fleet', root / 'linked_yard', '--out-dir', root / 'linked_out')
    check('a linked ship is staged under its own name', code == 0 and snapshot(root / 'real_ship') == before
          and run(root / 'linked_out' / 'L')[0] == 0, text)
    os.unlink(root / 'linked_yard' / 'L')
    # A map reached through a folder link inside the ship: the copy has the real folder only.
    ship(root / 'via')
    (root / 'via' / 'maps').mkdir()
    (root / 'via' / FILES['base']).rename(root / 'via' / 'maps' / FILES['base'])
    link(root / 'via' / 'way', root / 'via' / 'maps')
    glb(root / 'via' / 'T.glb', triangles(), dict(FILES, base='way/T_base.png'))
    code, text = run(root / 'via', '--out-dir', root / 'via_out')
    check('a map behind a link is staged where the glb looks', code == 0 and run(root / 'via_out')[0] == 0
          and P.read_glb(root / 'via_out' / 'T.glb')[0]['images'][0]['uri'] == 'maps/T_base.png', text)
    os.unlink(root / 'via' / 'way')

    ship(root / 'stale')
    for name in ('T.glb', 'Old.glb', FILES['base'], 'notes.txt'):
        out = root / f'stale_{name}'
        out.mkdir()
        (out / name).write_bytes(b'someone else made this')
        code, text = run(root / 'stale', '--out-dir', out)
        check(f'an output folder that holds {name} is refused', code == 2 and snapshot(out) == {name: b'someone else made this'}, text)
    (root / 'stale_file').write_bytes(b'x')
    code, text = run(root / 'stale', '--out-dir', root / 'stale_file')
    check('so is a file in its place', code == 2 and 'Traceback' not in text and (root / 'stale_file').read_bytes() == b'x', text)
    (root / 'stale_empty').mkdir()
    check('an empty output folder is fine', run(root / 'stale', '--out-dir', root / 'stale_empty')[0] == 0)


def reach_cases(root):
    # The review's case: one normal island, padded by 16, then asked for more. The scores were good already.
    value, box = (165, 110, 245), np.zeros((N, N), bool)
    box[16:32, 16:32] = True
    def lone(name, ext='png'):      # noqa: E306
        folder = root / f'reach_{name}'
        folder.mkdir()
        a = np.zeros((N, N, 3), np.uint8)
        a[box] = value
        Image.fromarray(a).save(folder / f'T_normal.{ext}', **(dict(quality=95) if ext == 'jpg' else {}))
        glb(folder / 'T.glb', np.array(quad(16, 16, 32, 32), float) / N, dict(normal=f'T_normal.{ext}'), wrap=(P.CLAMP, P.CLAMP))
        return folder, folder / f'T_normal.{ext}'
    folder, path = lone('png')
    run(folder, '--in-place')
    first = read(path)
    check('pad 16 stops at 16', (first[20, 47] == value).all() and (first[20, 50] == P.FLAT).all())
    check('asking for what is there changes nothing', run(folder, '--pad', 16)[0] == 0 and run(folder, '--pad', 8)[0] == 0)
    code, text = run(folder, '--pad', 32)
    check('--pad 32 is checked, not only the scores', code == 1 and 'asked pad' in text and np.array_equal(read(path), first), text)
    code, _ = run(folder, '--in-place', '--pad', 32)
    second = read(path)
    check('--pad 32 reaches 32', code == 0 and (second[20, 50] == value).all() and (second[20, 63] == value).all()
          and (second[20, 65] == P.FLAT).all() and run(folder, '--pad', 32)[0] == 0)
    for flags in ((), ('--pad', 8), ('--pad', 31)):
        code, text = run(folder, '--in-place', *flags)
        check(f'a smaller pad keeps the larger one {flags}', code == 0 and np.array_equal(read(path), second), text)
    a = second.copy()
    a[100, 100] = 9
    Image.fromarray(a).save(path)
    check('one stray texel beyond a larger pad is still seen', run(folder)[0] == 1)
    code, _ = run(folder, '--in-place', '--fill-all')
    check('--fill-all reaches everything, and then checks clean', code == 0 and (read(path) == value).all()
          and run(folder, '--fill-all')[0] == 0 and run(folder)[0] == 0)
    folder, path = lone('jpg', 'jpg')
    run(folder, '--in-place', '--keep-format')
    code, _ = run(folder, '--in-place', '--keep-format', '--pad', 32)
    check('--pad 32 works on a kept JPEG', code == 0 and np.abs(read(path)[20, 50].astype(int) - value).max() < 32
          and run(folder, '--pad', 32, '--keep-format')[0] == 0 and run(folder)[0] == 0)
    ship(root / 'reach_all')
    run(root / 'reach_all', '--in-place')
    run(root / 'reach_all', '--in-place', '--pad', 32)
    fresh = ship(root / 'reach_fresh')
    run(root / 'reach_fresh', '--in-place', '--pad', 32)
    check('padding twice gives the same maps as asking once', all(
        np.array_equal(read(root / 'reach_all' / f), read(root / 'reach_fresh' / f)) for f in FILES.values()) and len(fresh) == 4)

    # A clamped map never repeats, however wide its UVs: its background is made flat like any other.
    uv = np.array(quad(-64, 0, 192, 40), float) / N
    for name, wrap, kept in (('clamp', (P.CLAMP, P.CLAMP), False), ('clamp_s', (P.CLAMP, P.REPEAT), False),
                             ('repeat_s', (P.REPEAT, P.CLAMP), True), ('mirror_s', (P.MIRROR, P.CLAMP), True)):
        for state in ('clean', 'dirty'):
            folder = root / f'wide_{name}_{state}'
            folder.mkdir()
            a = np.full((N, N, 3), value, np.uint8)
            a[40:56] = value if state == 'clean' else 0
            a[60:110] = 9
            Image.fromarray(a).save(folder / 'T_normal.png')
            glb(folder / 'T.glb', uv, dict(normal='T_normal.png'), wrap=wrap)
            run(folder, '--in-place')
            b = read(folder / 'T_normal.png')
            check(f'{name}, {state}: the background is {"paint and kept" if kept else "made flat"}',
                  (b[62:104] == (9 if kept else P.FLAT)).all() and (b[:40] == value).all() and run(folder)[0] == 0)

    # Black normals on an island: the gutter beside them must still be flat, even when nothing else is wrong.
    ship(root / 'black_n')
    run(root / 'black_n', '--in-place')
    a = read(root / 'black_n' / FILES['normal']).copy()
    a[100:108, 100:108] = 0
    good = a.copy()
    a[98:110, 98:110][~inside()[98:110, 98:110]] = 0
    Image.fromarray(a).save(root / 'black_n' / FILES['normal'])
    code, _ = run(root / 'black_n')
    done, _ = run(root / 'black_n', '--in-place')
    b = read(root / 'black_n' / FILES['normal'])
    check('a black gutter beside black normals is found and made flat', code == 1 and done == 0 and run(root / 'black_n')[0] == 0
          and (b[99, 100:108] == P.FLAT).all() and (b[100:108, 100:108] == 0).all() and np.array_equal(b[:80], good[:80]))

    # The report never claims a change to a map that was left alone.
    report = root / 'untouched.json'
    ship(root / 'untouched')
    run(root / 'untouched', '--in-place')
    a = read(root / 'untouched' / FILES['normal']).copy()
    a[distance(inside()) > 17] = 9
    Image.fromarray(a).save(root / 'untouched' / FILES['normal'])
    a = read(root / 'untouched' / FILES['base']).copy()
    a[47, 48:50] = 90
    Image.fromarray(a).save(root / 'untouched' / FILES['base'])
    for flag in ('--check-only', '--in-place'):
        run(root / 'untouched', flag, '--json', report)
        rows = {m['role']: m for m in json.loads(report.read_text())['ships'][0]['maps']}
        check(f'an untouched map reports the same before and after ({flag})', rows['base']['before'] == rows['base']['after']
              and rows['normal']['before']['far_not_flat_pct'] > 50 and rows['normal']['after']['far_not_flat_pct'] == 0
              and rows['normal']['before'] != rows['normal']['after'])
    # A map stored inside the glb is measured, not rewritten.
    folder = root / 'stored'
    ship(folder)
    g, blob = P.read_glb(folder / 'T.glb')
    data = (folder / FILES['base']).read_bytes()
    blob = bytes(blob) + b'\0' * (-len(blob) % 4)
    g['images'][0] = dict(bufferView=len(g['bufferViews']), mimeType='image/png')
    g['bufferViews'].append(dict(buffer=0, byteOffset=len(blob), byteLength=len(data)))
    blob += data + b'\0' * (-len(data) % 4)
    g['buffers'][0]['byteLength'] = len(blob)
    text = json.dumps(g).encode()
    text += b' ' * (-len(text) % 4)
    (folder / 'T.glb').write_bytes(struct.pack('<4sIII4s', b'glTF', 2, 28 + len(text) + len(blob), len(text), b'JSON') + text
                                   + struct.pack('<I4s', len(blob), b'BIN\0') + blob)
    code, _ = run(folder, '--in-place', '--json', report)
    row = next(m for m in json.loads(report.read_text())['ships'][0]['maps'] if m['role'] == 'base')
    check('a map stored inside the glb is reported as it still is', code == 1 and row['before'] == row['after']
          and row['before']['ring_1_2_unpadded_pct'] > 99, row)


def link_cases(root):
    # The ship folder is a link: ships beside the link and beside the real folder can both name its maps.
    for where in ('link', 'real'):
        yard, far = root / f'{where}_yard', root / f'{where}_elsewhere'
        yard.mkdir()
        ship(far / 'A')
        link(yard / 'A', far / 'A')
        other = (yard if where == 'link' else far) / 'B'
        ship(other)
        glb(other / 'T.glb', triangles(), dict(FILES, emission='../A/T_base.png'))
        before = snapshot(far / 'A')
        code, text = run(yard / 'A', '--out-dir', root / 'alone')
        check(f'a linked ship with a map shared beside the {where} is not staged alone', code == 2 and '--fleet' in text
              and not (root / 'alone').exists(), text)
        code, text = run(yard / 'A', '--in-place')
        after = snapshot(far / 'A')
        check('nor is that map padded in place', code == 0 and after['T_base.png'] == before['T_base.png']
              and after['T_orm.png'] != before['T_orm.png'], text)
        os.unlink(yard / 'A')
    # The other ship is the link.
    ship(root / 'b_yard' / 'A')
    ship(root / 'b_real' / 'B')
    glb(root / 'b_real' / 'B' / 'T.glb', triangles(), dict(FILES, emission='../A/T_base.png'))
    link(root / 'b_yard' / 'B', root / 'b_real' / 'B')
    before = snapshot(root / 'b_yard' / 'A')
    run(root / 'b_yard' / 'A', '--in-place')
    check('a linked ship beside it counts too', snapshot(root / 'b_yard' / 'A')['T_base.png'] == before['T_base.png'])
    os.unlink(root / 'b_yard' / 'B')

    # A fleet whose ship is a link: the ships beside the real folder count, though they are not staged.
    for role in ('emission', 'base'):
        yard, real = root / f'fleet_{role}', root / f'fleet_{role}_real'
        for code in ('A', 'B'):
            ship(real / code)
        glb(real / 'B' / 'T.glb', triangles(), {**FILES, role: '../A/T_base.png'})
        ship(yard / 'C')
        link(yard / 'A', real / 'A')
        before, out = snapshot(real), root / f'fleet_{role}_out'
        code, text = run('--fleet', yard, '--out-dir', out)
        check(f'a fleet does not pad a map that is {role} for a ship beside the real folder', code == 1 and snapshot(real) == before
              and 'also used by B' in text and [p.name for p in out.iterdir()] == ['C'] and run('--fleet', out)[0] == 0, text)
        code, text = run('--fleet', yard, '--json', root / 'fleet.json')
        rows = {s['ship']: s['maps'] for s in json.loads((root / 'fleet.json').read_text())['ships']}
        check('its check reports that map as shared, and only lists its own ships', sorted(rows) == ['A', 'C'] and any(
            m['map'] == 'T_base.png' and 'shared' in m.get('skipped', '') for m in rows['A']), text)
        code, text = run('--fleet', real, '--out-dir', root / f'fleet_{role}_both')
        check('and the folder that holds both can be staged', code == 0 and run('--fleet', root / f'fleet_{role}_both')[0] == 0
              and (root / f'fleet_{role}_both' / 'A' / 'T_base.png').read_bytes() == before['A/T_base.png'], text)
        os.unlink(yard / 'A')

    # A shared map named through a folder link: the copy holds the real folder only, so the glb would miss it.
    yard = root / 'short'
    ship(yard / 'A')
    glb(yard / 'A' / 'T.glb', triangles(), dict(FILES, orm='../way/S_orm.png'))
    (yard / 'shared_inside').mkdir()
    (yard / 'A' / FILES['orm']).rename(yard / 'shared_inside' / 'S_orm.png')
    link(yard / 'way', yard / 'shared_inside')
    code, text = run('--fleet', yard, '--out-dir', root / 'short_out')
    check('a shared map behind a folder link is refused before writing', code == 1 and 'through a link' in text
          and not (root / 'short_out' / 'A').exists(), text)
    os.unlink(yard / 'way')

    # A ship that names its own folder: the copy has another name, so every link is written from inside the folder.
    names = {k: f'../Own/{v}' for k, v in dict(FILES, base='T_base.jpg').items()}
    ship(root / 'Own', files=dict(FILES, base='T_base.jpg'))
    glb(root / 'Own' / 'T.glb', triangles(), names)
    shutil.copytree(root / 'Own', root / 'own_place' / 'Own')
    for flags in ((), ('--keep-format',)):
        out = root / 'stage' / f'New{len(flags)}'
        code, text = run(root / 'Own', '--out-dir', out, *flags)
        got = [i['uri'] for i in P.read_glb(out / 'T.glb')[0]['images']]
        check(f'links through its own folder name work in a copy {flags}', code == 0 and run(out)[0] == 0
              and got == ['T_base.jpg' if flags else 'T_base.png', *list(FILES.values())[1:]], f'{got} {text}')
    code, text = run(root / 'own_place' / 'Own', '--in-place')
    check('and in place', code == 0 and run(root / 'own_place' / 'Own')[0] == 0, text)

    # Relinking works on the decoded path, whatever the glb's spelling.
    for n, (uri, want) in enumerate((('maps%2FT%20a%25.jpg', 'maps/T%20a%25.png'), ('maps%5CT%20a%25.jpg', 'maps/T%20a%25.png'),
                                     ('./maps/../maps/T%20a%25.jpg', 'maps/T%20a%25.png'))):
        folder = root / f'uri_{n}'
        ship(folder)
        (folder / 'maps').mkdir()
        Image.fromarray(paint()['base']).save(folder / 'maps' / 'T a%.jpg', quality=95)
        (folder / FILES['base']).unlink()
        glb(folder / 'T.glb', triangles(), dict(FILES, base=uri))
        for flags, out in ((('--out-dir', root / f'uri_out_{n}'), root / f'uri_out_{n}'), (('--in-place',), folder)):
            code, text = run(folder, *flags)
            check(f'{uri} is relinked to its PNG ({flags[0]})', code == 0 and (out / 'maps' / 'T a%.png').is_file()
                  and P.read_glb(out / 'T.glb')[0]['images'][0]['uri'] == want and run(out)[0] == 0, text)
    folder = root / 'uri_link'
    ship(folder, files=dict(FILES, base='T_base.jpg'))
    (folder / 'maps').mkdir()
    (folder / 'T_base.jpg').rename(folder / 'maps' / 'T_base.jpg')
    link(folder / 'way', folder / 'maps')
    glb(folder / 'T.glb', triangles(), dict(FILES, base='way/T_base.jpg'))
    code, text = run(folder, '--in-place')
    check('a folder link inside the ship still finds the PNG', code == 0 and run(folder)[0] == 0, text)
    os.unlink(folder / 'way')


def atlas_cases(root):
    value, other = (165, 110, 245), (95, 170, 240)

    def one(name, uv, a, role='normal', wrap=None):
        folder = root / name
        folder.mkdir()
        Image.fromarray(a).save(folder / f'T_{role}.png')
        glb(folder / 'T.glb', np.array(uv, float) / N, {role: f'T_{role}.png'}, wrap=wrap)
        return folder, folder / f'T_{role}.png'

    # Two separate islands more than one map apart are no trim sheet: across the edge, and one whole map further on.
    for name, boxes, spots in (('seam', ((10, 16, 36, 48), (116, 16, 143, 48)), ((10, 36), (116, 128), (0, 15))),
                               ('udim', ((16, 16, 40, 48), (188, 16, 212, 48)), ((16, 40), (60, 84)))):
        a = np.full((N, N, 3), P.FLAT, np.uint8)
        for x0, x1 in spots:
            a[16:48, x0:x1] = value
        a[90:100, 60:70] = 9
        folder, path = one(name, [t for b in boxes for t in quad(*b)], a)
        run(folder, '--in-place')
        b = read(path)
        check(f'{name}: the background of an ordinary atlas is made flat', (b[90:100, 60:70] == P.FLAT).all() and run(folder)[0] == 0)
        code, text = run(folder, '--pad', 32)
        done, _ = run(folder, '--in-place', '--pad', 32)
        check(f'{name}: and --pad 32 is honoured', code == 1 and 'trim' not in text and done == 0
              and (read(path)[70, 20] == value).all() and run(folder, '--pad', 32)[0] == 0, text)
    # A line across the map has no area, so it is no trim sheet; nor does it join two islands into one.
    line, thin = [(16, 16), (16, 16), (192, 16)], [(16, 16), (192, 16), (192, 16.2)]
    for name, extra in (('line', [line]), ('turned_line', [[(y, x) for x, y in line]]), ('thin', [thin]),
                        ('joined', [[(32, 32), (32, 32), (150, 40)], *quad(150, 40, 170, 60)])):
        for role in ('normal', 'base'):
            a = np.full((N, N, 3), P.FLAT if role == 'normal' else 60, np.uint8)
            a[16:32, 16:32] = value
            a[40:60, 22:42] = value
            folder, path = one(f'{name}_{role}', [*quad(16, 16, 32, 32), *extra], a, role)
            code, text = run(folder, '--fill-all')
            done, _ = run(folder, '--in-place', '--fill-all')
            check(f'{name}, {role}: --fill-all paints the whole map', code == 1 and done == 0 and 'trim' not in text
                  and (read(path) == value).all() and run(folder, '--fill-all')[0] == 0, text)

    # Specks far from the island are no larger pad: it must reach out from the island with paint in every ring.
    lone = np.zeros((N, N, 3), np.uint8)
    lone[16:32, 16:32] = value
    plain = None
    for name, spots in (('none', ()), ('two', ((20, 48), (100, 100))), ('next', ((20, 49), (20, 50))),
                        ('trail', [(20, x) for x in range(32, 127)])):
        a = lone.copy()
        for spot in spots:
            a[spot] = value
        folder, path = one(f'specks_{name}', quad(16, 16, 32, 32), a, wrap=(P.CLAMP, P.CLAMP))
        code, text = run(folder, '--in-place', '--pad', 16)
        b = read(path)
        plain = b if plain is None else plain
        check(f'specks, {name}: flat past the pad', code == 0 and (b != P.FLAT).any(axis=2).sum() == 2012
              and np.array_equal(b, plain) and run(folder)[0] == run(folder, '--pad', 16)[0] == 0, text)

    # The same on a flat JPEG background, where every speck excuses the noise around it: 7% paint is no pad.
    folder = root / 'specks_jpg'
    folder.mkdir()
    a = np.full((N, N, 3), P.FLAT, np.uint8)
    square = np.zeros((N, N), bool)
    square[16:32, 16:32] = True
    far = distance(square)
    a[far <= 17] = value
    for y in range(4, 126, 13):
        for x in range(4, 126, 13):
            if far[y - 1:y + 2, x - 1:x + 2].min() > 17:
                a[y - 1:y + 2, x - 1:x + 2] = value
    Image.fromarray(a).save(folder / 'T_normal.jpg', quality=95, subsampling=0)
    glb(folder / 'T.glb', np.array(quad(16, 16, 32, 32), float) / N, dict(normal='T_normal.jpg'), wrap=(P.CLAMP, P.CLAMP))
    code, text = run(folder)
    done, _ = run(folder, '--out-dir', root / 'specks_jpg_out', '--pad', 16)
    b = read(root / 'specks_jpg_out' / 'T_normal.png')
    check('specks on a flat JPEG background are no larger pad', code == 1 and 'was not flat' in text and done == 0
          and np.array_equal((b != P.FLAT).any(axis=2), far <= 16) and run(root / 'specks_jpg_out')[0] == 0, text)

    y, x = np.mgrid[:N, :N]
    # A background 7 of 255 off flat, which JPEG noise allows, and paint only 5 from it: it is still no paint.
    paint_, back = (140, 128, 255), (135, 128, 255)
    folder = root / 'faint_jpg'
    folder.mkdir()
    for name, patch in (('alone', False), ('with a patch', True)):
        a = np.full((N, N, 3), back, np.uint8)
        a[far <= 17] = paint_
        if patch:
            a[100:108, 100:108] = paint_
        Image.fromarray(a).save(folder / 'T_normal.jpg', quality=100, subsampling=0)
        glb(folder / 'T.glb', np.array(quad(16, 16, 32, 32), float) / N, dict(normal='T_normal.jpg'), wrap=(P.CLAMP, P.CLAMP))
        out = root / f'faint_{patch}'
        code, text = run(folder, '--out-dir', out, '--pad', 16)
        b = read(out / 'T_normal.png')
        check(f'a faint background is no paint, {name}', code == 0 and np.array_equal((b != P.FLAT).any(axis=2), far <= 16)
              and run(out)[0] == run(out, '--pad', 16)[0] == 0, f'{(b != P.FLAT).any(axis=2).sum()} {text}')
    # A JPEG background that is not a larger pad must go flat past 16 whatever it holds: a far patch where the island is
    # too faint to tell from flat, a tilted background nearer to paint than to flat, or a band of that tilt.
    steep, tilt = (200, 60, 240), (180, 80, 240)
    grid = (y - 4) % 13 < 3
    grid &= ((x - 4) % 13 < 3) & (far > 17)
    faint = np.full((N, N, 3), P.FLAT, np.uint8)
    faint[far <= 17] = paint_
    faint[square] = back
    patched = faint.copy()
    patched[100:108, 100:108] = paint_
    tilted, band = np.full((N, N, 3), tilt, np.uint8), np.full((N, N, 3), P.FLAT, np.uint8)
    tilted[(far <= 17) | grid] = steep
    spoke = tilted.copy()       # some true paint in every ring, out to the far corner
    spoke[(np.abs(y - x) < 3) & (far > 17)] = steep
    band[far <= 34] = steep
    band[(far > 17) & (far <= 32)] = tilt
    for name, a in (('faint', faint), ('patched', patched), ('tilted', tilted), ('spoke', spoke), ('band', band)):
        folder, out = root / f'far_{name}', root / f'far_{name}_out'
        folder.mkdir()
        Image.fromarray(a).save(folder / 'T_normal.jpg', quality=100, subsampling=0)
        glb(folder / 'T.glb', np.array(quad(16, 16, 32, 32), float) / N, dict(normal='T_normal.jpg'), wrap=(P.CLAMP, P.CLAMP))
        found, more = run(folder)
        code, text = run(folder, '--out-dir', out, '--pad', 16)
        b = read(out / 'T_normal.png')
        count = (b != P.FLAT).any(axis=2).sum()
        check(f'a far background, {name}: flat past the pad', code == 0 and count == 2012 and np.array_equal(
            (b != P.FLAT).any(axis=2), far <= 16) and run(out)[0] == run(out, '--pad', 16)[0] == 0 and (
                name == 'faint' or found == 1 and 'was not flat' in more), f'{found} {count} {text}')
    # A PNG is exact, so a ring where flat is the right paint says nothing against the pad. Here one slanted ray of paint
    # skips rings 38 and 41.
    a = np.full((N, N, 3), P.FLAT, np.uint8)
    tri = [[(42, 44), (58, 69), (17, 24)]]
    a[40, 32] = value
    folder, path = one('ray', tri, a, wrap=(P.CLAMP, P.CLAMP))
    code, text = run(folder, '--in-place', '--pad', 48)
    b = read(path)
    away = distance(P.coverage({(P.CLAMP, P.CLAMP): np.array(tri, float) / N}, (N, N))[0])
    rings = set(np.ceil(away[(b != P.FLAT).any(axis=2)]).astype(int))
    check('a larger pad whose paint skips a ring is kept', code == 0 and max(rings) == 43 and not {38, 41} & rings
          and run(folder)[0] == run(folder, '--pad', 16)[0] == 0, f'{max(rings)} {text}')
    before = snapshot(folder)
    for reach in (37, 38, 40, 41, 48):       # also when the first ring past the pad is one of those it skips
        code, text = run(folder, '--check-only', '--pad', reach)
        done, _ = run(folder, '--in-place', '--pad', reach)
        check(f'and --pad {reach} finds it there', code == done == 0 and snapshot(folder) == before, text)
    for name, size, tri, spot, reach in (('astra', 64, [(23, 13), (37, 45), (16, 27)], (19, 25), 32),
                                         ('neon', N, [(42, 44), (45, 81), (17, 24)], (50, 30), 48)):
        folder = root / f'skip_{name}'
        folder.mkdir()
        a = np.full((size, size, 3), P.FLAT, np.uint8)
        a[spot] = value
        Image.fromarray(a).save(folder / 'T_normal.png')
        uv = np.array([tri], float) / size
        glb(folder / 'T.glb', uv, dict(normal='T_normal.png'), wrap=(P.CLAMP, P.CLAMP))
        out = root / f'skip_{name}_out'
        code, text = run(folder, '--out-dir', out, '--pad', reach)
        b, before = read(out / 'T_normal.png'), snapshot(out)
        isle = P.coverage({(P.CLAMP, P.CLAMP): uv}, (size, size))[0]
        at, _, away = P.nearest(isle, isle, reach, (False, False))
        rings = set(np.ceil(np.sqrt(away[(b != P.FLAT).any(axis=2).ravel()[at]])).astype(int))
        check(f'a pad of {reach} that skips ring 17 passes the default check, {name}', code == 0 and 17 not in rings and max(rings) > 17
              and run(out)[0] == run(out, '--in-place')[0] == 0 and snapshot(out) == before, f'{sorted(rings)[-3:]} {text}')
        # One stray texel in that ring, or one far out, is still found.
        for stray in (min(at[(away > 16 ** 2) & (away <= 17 ** 2)]), at[np.argmax(away)]):
            c = b.copy()
            c.reshape(-1, 3)[stray] = (129, 128, 255)
            Image.fromarray(c).save(out / 'T_normal.png')
            check(f'and a stray texel beside it does not, {name}', run(out)[0] == 1)
    # The same on a JPEG, with the slanted triangle twice.
    folder = root / 'skip_jpg'
    folder.mkdir()
    a = np.full((N, N, 3), P.FLAT, np.uint8)
    pair = np.array([[(42, 44), (45, 81), (17, 24)], [(92, 44), (95, 81), (67, 24)]], float) / N
    a[50, 30] = a[50, 80] = value
    Image.fromarray(a).save(folder / 'T_normal.jpg', quality=100, subsampling=0)
    glb(folder / 'T.glb', pair, dict(normal='T_normal.jpg'), wrap=(P.CLAMP, P.CLAMP))
    code, text = run(folder, '--in-place', '--keep-format', '--pad', 48)
    check('a JPEG pad that skips a ring passes the default check', code == 0 and run(folder)[0] == 0, run(folder)[1])

    # A uniform pad with every third block wrong: 24 off in all channels, or not padded at all. Only a jump in the expected
    # colour excuses noise, and there is none inside this pad.
    for name, reach, colour_, third, count_ in (('tilted', 72, (176, 84, 216), 1, 2531), ('tilted', 48, (176, 84, 216), 0, 1289),
                                        ('tilted', 27, (176, 84, 216), 0, 404), ('flat', 27, P.FLAT, 0, 404)):
        a = np.full((N, N, 3), P.FLAT, np.uint8)
        a[far <= reach] = steep
        spots = ((y // 8 + x // 8) % 3 == third) & (far > 16) & (far <= reach)
        a[spots] = colour_
        folder, out = root / f'third_{name}_{reach}', root / f'third_{name}_{reach}_out'
        folder.mkdir()
        Image.fromarray(a).save(folder / 'T_normal.jpg', quality=95, subsampling=0)
        glb(folder / 'T.glb', np.array(quad(16, 16, 32, 32), float) / N, dict(normal='T_normal.jpg'), wrap=(P.CLAMP, P.CLAMP))
        found, more = run(folder)
        code, text = run(folder, '--out-dir', out, '--pad', 16)
        count = (read(out / 'T_normal.png') != P.FLAT).any(axis=2).sum()
        check(f'a pad of {reach} with a third {name} is no pad', found == 1 and code == 0 and count == 2012 and spots.sum() == count_
              and run(out)[0] == 0, f'{found} {count} {spots.sum()} {more}')
    # A band 24 off flat just past the asked pad: beside the pad, but not beside a jump in the expected colour.
    folder = root / 'thin_band'
    folder.mkdir()
    a = np.full((N, N, 3), P.FLAT, np.uint8)
    a[far <= 24] = (104, 128, 255)
    a[far <= 16] = steep
    Image.fromarray(a).save(folder / 'T_normal.jpg', quality=95, subsampling=0)
    glb(folder / 'T.glb', np.array(quad(16, 16, 32, 32), float) / N, dict(normal='T_normal.jpg'), wrap=(P.CLAMP, P.CLAMP))
    found, more = run(folder)
    done, _ = run(folder, '--in-place')
    count = (read(folder / 'T_normal.png') != P.FLAT).any(axis=2).sum() if (folder / 'T_normal.png').exists() else done
    check('a tilted band just past the pad is found', found == 1 and 'was not flat' in more and count == 2012, f'{found} {count} {more}')
    # And a good JPEG pad with sharp detail is still known, so a later run leaves it alone.
    sharp = np.kron(np.random.default_rng(3).integers((110, 80, 200), (200, 170, 255), (32, 32, 3)), np.ones((4, 4, 1))).astype(np.uint8)
    for name, pixels in (('plain', np.full((N, N, 3), steep, np.uint8)), ('sharp', sharp)):
        for reach in (17, 24, 40):
            folder = root / f'good_{name}_{reach}'
            maps = paint()
            maps['normal'] = np.where(inside()[..., None], pixels, 0).astype(np.uint8)
            ship(folder, maps, files=dict(FILES, normal='T_normal.jpg'))
            code, text = run(folder, '--in-place', '--keep-format', '--pad', reach)
            before = snapshot(folder)
            check(f'a {name} JPEG pad of {reach} is kept', code == 0 and run(folder)[0] == run(folder, '--in-place', '--keep-format')[0] == 0
                  and snapshot(folder) == before, run(folder)[1])

    # Paint over the whole map, with a quarter of it flat in 4 x 4 patches: well inside a pad, flat is not JPEG noise.
    folder = root / 'patches_jpg'
    folder.mkdir()
    a = np.full((N, N, 3), value, np.uint8)
    a[(y % 8 < 4) & (x % 8 < 4) & (far > 16)] = P.FLAT
    Image.fromarray(a).save(folder / 'T_normal.jpg', quality=95, subsampling=0)
    glb(folder / 'T.glb', np.array(quad(16, 16, 32, 32), float) / N, dict(normal='T_normal.jpg'), wrap=(P.CLAMP, P.CLAMP))
    code, text = run(folder)
    done, _ = run(folder, '--in-place', '--pad', 16)
    b = read(folder / 'T_normal.png') if done == 0 else a
    check('a pad with flat patches is no larger pad', code == 1 and np.array_equal((b != P.FLAT).any(axis=2), far <= 16)
          and run(folder)[0] == 0, text)

    # Past the edge of a clamped map: a triangle with no area reads nothing, and a sliver is still a sliver.
    clamp = (P.CLAMP, P.CLAMP)
    for name, tri, thin in (('no area', [(140, 10), (150, 60), (145, 35)], 0), ('a point', [(140, 10)] * 3, 0),
                            ('sliver', [(140, 10), (140.2, 60), (140, 60)], 50)):
        got, slivers = P.coverage({clamp: np.array([tri], float) / N}, (N, N))
        check(f'{name} past the edge', got.sum() == slivers.sum() == thin, f'{got.sum()} {slivers.sum()}')

    # A strip of short joined quads is longer than the map: a trim sheet, though no triangle is.
    strip = [t for x in range(0, 192, 32) for t in quad(x, 0, x + 32, 40)]
    check('joined pieces count as one', P.repeating(np.array(strip, float) / N, 0) and not P.repeating(np.array(strip, float) / N, 1)
          and not P.repeating(np.array(strip[:8], float) / N, 0))
    shuffled = np.array(strip, float)[np.random.default_rng(4).permutation(len(strip))]
    check('in any order', P.repeating(shuffled / N, 0))
    for name, uv in (('long', quad(-64, 0, 192, 40)), ('strip', strip)):
        for role in ('normal', 'base'):
            a = np.full((N, N, 3), value, np.uint8)
            a[40:56] = 0
            a[56:] = other
            folder, path = one(f'{name}_{role}', uv, a, role)
            for flags in ((), ('--pad', 32), ('--fill-all',)):
                Image.fromarray(a).save(path)
                code, text = run(folder, '--in-place', *flags)
                b = read(path)
                check(f'a {name} trim sheet, {role} {flags}: gaps filled, paint kept', code == 0 and (b[56:] == other).all()
                      and (b[:40] == value).all() and b[40:56].any(axis=2).all() and run(folder, *flags)[0] == 0, text)

    # Not one black texel may stay outside the islands of a normal map.
    folder = root / 'speck'
    ship(folder, files=dict(FILES, base='T_base.jpg'))
    run(folder, '--in-place', '--keep-format')
    good, others = read(folder / FILES['normal']), snapshot(folder)
    for spot in ((30, 44), (70, 100)):
        a = good.copy()
        a[spot] = 0
        Image.fromarray(a).save(folder / FILES['normal'])
        code, text = run(folder)
        done, _ = run(folder, '--in-place')
        after = snapshot(folder)
        check(f'one black normal at {spot} is found and filled, and nothing else changes', code == 1 and 'black texels' in text
              and done == 0 and np.array_equal(read(folder / FILES['normal']), good)
              and all(after[f] == others[f] for f in others if f != FILES['normal']) and len(after) == len(others), text)
    box = np.full((N, N, 3), P.FLAT, np.uint8)
    box[16:32, 16:32] = 0
    box[90, 90] = 0
    folder, path = one('black_island', quad(16, 16, 32, 32), box, wrap=(P.CLAMP, P.CLAMP))
    code, _ = run(folder)
    run(folder, '--in-place')
    check('a black texel far off is not excused by a black island', code == 1 and (read(path)[90, 90] == P.FLAT).all()
          and (read(path)[16:32, 16:32] == 0).all() and run(folder)[0] == 0)
    # The same inside a larger pad: the hole is filled with that pad's paint, and the pad stays.
    a = np.zeros((N, N, 3), np.uint8)
    a[16:32, 16:32] = value
    folder, path = one('hole', quad(16, 16, 32, 32), a, wrap=(P.CLAMP, P.CLAMP))
    run(folder, '--in-place', '--pad', 32)
    good = read(path)
    for spot in ((20, 55), (100, 100)):
        a = good.copy()
        a[spot] = 0
        Image.fromarray(a).save(path)
        code, _ = run(folder)
        run(folder, '--in-place')
        check(f'a black hole at {spot} in or past a larger pad is filled, and the pad stays', code == 1
              and np.array_equal(read(path), good) and run(folder)[0] == 0)
    # Island paint that does not join the pad is stray, not a larger pad.
    a = np.zeros((N, N, 3), np.uint8)
    a[16:32, 16:32] = value
    folder, path = one('detached', quad(16, 16, 32, 32), a, wrap=(P.CLAMP, P.CLAMP))
    run(folder, '--in-place', '--pad', 20)
    good = read(path)
    a = good.copy()
    a[100:110, 100:110] = value
    Image.fromarray(a).save(path)
    check('a loose patch of island paint is stray', run(folder)[0] == 1 and run(folder, '--in-place')[0] == 0
          and (read(path)[100:110, 100:110] == P.FLAT).all())

    # JPEG normals: a tilted background is not noise, and a faint island still gets the pad that was asked for.
    def jpeg(name, colour, tilt=None):
        folder = root / name
        folder.mkdir()
        a = np.full((N, N, 3), P.FLAT, np.uint8)
        a[:48, :48] = colour
        if tilt:
            y, x = np.mgrid[:N, :N]
            a[(np.maximum(y, x) > 52)] = tilt
        Image.fromarray(a).save(folder / 'T_normal.jpg', quality=95, subsampling=0)
        glb(folder / 'T.glb', np.array(quad(16, 16, 32, 32), float) / N, dict(normal='T_normal.jpg'), wrap=(P.CLAMP, P.CLAMP))
        return folder

    folder = jpeg('tilt', value, (128, 155, 255))
    code, text = run(folder)
    done, _ = run(folder, '--in-place', '--keep-format')
    check('a tilted JPEG background is found and made flat', code == 1 and 'was not flat' in text and done == 0
          and np.abs(read(folder / 'T_normal.jpg')[80:, 80:].astype(int) - P.FLAT).max() < 4 and run(folder)[0] == 0, text)
    for flags, spot in ((('--pad', 32), (20, 55)), (('--fill-all',), (100, 100))):
        folder = jpeg(f'faint{flags[0]}', (142, 114, 251))
        plain, _ = run(folder)
        code, text = run(folder, *flags)
        done, _ = run(folder, '--in-place', *flags)
        b = read(folder / 'T_normal.png').astype(int)
        check(f'a faint JPEG island gets {flags}', plain == 0 and code == 1 and done == 0
              and np.abs(b[spot] - (142, 114, 251)).max() < 4 and run(folder, *flags)[0] == 0 and run(folder)[0] == 0, text)
    # A JPEG ship with an unbaked rim is stored as PNG: the same texels must count as black afterwards.
    maps = paint()
    for a in maps.values():
        a[16:56, 38:40] = 5
    ship(root / 'rim_jpg', maps, files={k: v.replace('png', 'jpg') for k, v in FILES.items()})
    code, _ = run(root / 'rim_jpg', '--in-place', '--pad', 32)
    code_2, text = run(root / 'rim_jpg', '--pad', 32)
    check('a converted ship passes the exact check it was written for', code == 0 and code_2 == 0, text)


def turned_cases(root):
    # KHR_texture_transform, worked out by hand as paint_lint.py rgb_at does it: scale, then turn, then move.
    for n, (turn, offset, scale) in enumerate(((np.pi / 2, (1, 0), (1, 1)), (np.pi / 2, (.75, .125), (.5, 2)),
                                               (np.pi / 6, (.3, .1), (1, 1)), (-np.pi / 2, (0, 1), (1, 1)))):
        uv = np.array(quad(16, 24, 32, 40), float) / N
        cos, sin = np.cos(turn), np.sin(turn)
        used = np.zeros((N, N), bool)
        for v in (np.arange(24, 40, .125) + .0625) / N:
            for u in (np.arange(16, 32, .125) + .0625) / N:
                x = offset[0] + cos * u * scale[0] - sin * v * scale[1]
                y = offset[1] + sin * u * scale[0] + cos * v * scale[1]
                used[int(y % 1 * N), int(x % 1 * N)] = True
        solid = used & ~P.grow(~used, 1) if n == 2 else used        # a slanted edge only grazes some texels
        folder = root / f'turn_{n}'
        folder.mkdir()
        a = np.zeros((N, N, 3), np.uint8)
        a[used] = (165, 110, 245)
        Image.fromarray(a).save(folder / 'T_normal.png')
        move = dict(KHR_texture_transform=dict(offset=list(offset), rotation=turn, scale=list(scale)))
        glb(folder / 'T.glb', uv, dict(normal='T_normal.png'), materials=[dict(normalTexture=dict(index=0, extensions=move))])
        code, text = run(folder, '--in-place')
        b = read(folder / 'T_normal.png')
        check(f'a turned map keeps every texel it uses, case {n}', code == 0 and (n != 0 or used.sum() == 256)
              and solid.any() and np.array_equal(b[solid], a[solid]) and 'rotated' in text and run(folder)[0] == 0, text)


def convert_cases(root):
    # A JPEG normal map with a larger pad from an earlier run, stored as PNG now: the PNG is checked exactly.
    value, uv = (165, 110, 245), np.array(quad(16, 16, 32, 32), float) / N

    def lone(name):
        folder = root / name
        folder.mkdir()
        a = np.zeros((N, N, 3), np.uint8)
        a[16:32, 16:32] = value
        Image.fromarray(a).save(folder / 'T_normal.jpg', quality=95)
        glb(folder / 'T.glb', uv, dict(normal='T_normal.jpg'), wrap=(P.CLAMP, P.CLAMP))
        run(folder, '--in-place', '--keep-format', '--pad', 32)
        return folder

    def many(name):
        ship(root / name, files={k: v.replace('png', 'jpg') for k, v in FILES.items()})
        run(root / name, '--in-place', '--keep-format', '--pad', 24)
        return root / name

    def spoil(folder, name, *boxes):
        a = read(folder / name).copy()
        for y0, y1, x0, x1 in boxes:
            a[y0:y1, x0:x1] = 0
        Image.fromarray(a).save(folder / name, quality=95, subsampling=0)

    cases = [('hole', lone, [('T_normal.jpg', (16, 24, 40, 48))], ()), ('far_hole', lone, [('T_normal.jpg', (96, 104, 96, 104))], ()),
             ('pad_16', lone, [], ('--pad', 16)), ('pad_8', lone, [], ('--pad', 8)), ('many_16', many, [], ('--pad', 16)),
             ('dirty_base', many, [('T_base.jpg', (16, 56, 41, 49))], ()), ('many_hole', many, [('T_normal.jpg', (64, 72, 90, 98))], ())]
    for name, build, spots, flags in cases:
        folder, report = build(name), root / f'{name}.json'
        for file, *boxes in spots:
            spoil(folder, file, *boxes)
        out = root / f'{name}_out'
        code, text = run(folder, '--out-dir', out, '--json', report, *flags)
        row = next(m for m in json.loads(report.read_text())['ships'][0]['maps'] if m['role'] == 'normal')
        plain, more = run(out)
        a = read(out / 'T_normal.png') if (out / 'T_normal.png').exists() else np.zeros((N, N, 3), int)
        flat = (a == P.FLAT).all(axis=2)
        check(f'{name}: the PNG checks clean', code == 0 and plain == 0 and run(out, *flags)[0] == 0
              and row['after']['far_not_flat_pct'] == 0 and row['after']['black_texels'] == 0, text + more)
        if build is lone:       # the pad is kept to about 32 (JPEG blurs where it ends) and is exactly flat past it
            check(f'{name}: the larger pad is kept and all past it is flat', not flat[16:32, 32:63].any() and flat[72:, :].all()
                  and flat[:, 72:].all())
        spoil(folder, 'T_normal.jpg', (16, 24, 40, 48))
        code, text = run(folder, '--in-place', '--keep-format')
        check(f'{name}: and as a JPEG', code == 0 and run(folder)[0] == 0, text)


@contextlib.contextmanager
def failing(name, when):
    """os.replace or tempfile.mkstemp that fails when when(number of the call, its arguments) says so"""
    module = P.os if name == 'replace' else P.tempfile
    real, calls = getattr(module, name), []

    def call(*args, **more):
        calls.append(args)
        if when(len(calls), args):
            raise PermissionError(13, f'planted failure {len(calls)}')
        return real(*args, **more)

    setattr(module, name, call)
    try:
        yield calls
    finally:
        setattr(module, name, real)


def write_cases(root):
    # A ship is written whole or not at all: every file operation is made to fail once, in both ways of writing.
    files = dict(FILES, base='maps/T_base.jpg')

    def made(folder):
        (folder / 'maps').mkdir(parents=True)
        for role, name in files.items():
            Image.fromarray(paint()[role]).save(folder / name)
        glb(folder / 'T.glb', triangles(), files)
        return folder, snapshot(folder)

    for mode in ('--in-place', '--out-dir', '--out-dir empty'):
        folder, before = made(root / f'late_{mode.replace(" ", "_")}')
        out = root / 'late_out' / mode[2:].replace(' ', '_') / 'deep'
        if 'empty' in mode:
            out.mkdir(parents=True)
        flags = ('--in-place',) if mode == '--in-place' else ('--out-dir', out)
        for name in ('mkstemp', 'replace'):
            clean, n = [], 0
            while n < 40:
                n += 1
                with failing(name, lambda i, args: i == n) as calls:
                    code, text = run(folder, *flags)
                if len(calls) < n:      # there was no such call: the ship is written
                    break
                clean.append(code == 2 and 'planted' in text and snapshot(folder) == before and (
                    mode == '--in-place' or (out.is_dir() and not any(out.iterdir()) if 'empty' in mode else not out.parent.exists())))
            check(f'{mode}: a failure at any {name} leaves everything as it was', len(clean) >= 5 and all(clean) and code == 0, f'{clean} {text}')
            check(f'{mode}: and the run after it works', run(folder if mode == '--in-place' else out)[0] == 0
                  and not [p for p in (*folder.rglob('*'), *out.rglob('*')) if p.is_file() and not p.suffix])
            if mode == '--in-place':
                shutil.rmtree(folder)
                made(folder)
            else:
                shutil.rmtree(out if 'empty' in mode else out.parent)
                if 'empty' in mode:
                    out.mkdir()

    # A write protected or open glb is the last file of a ship: the maps before it must not have changed.
    folder, before = made(root / 'protected')
    for name in ('T.glb', FILES['orm']):
        (folder / name).chmod(0o444)
        code, text = run(folder, '--in-place')
        check(f'a write protected {name} stops the ship before anything is written', code == 2 and 'write protected' in text
              and snapshot(folder) == before, text)
        code, text = run(folder, '--out-dir', root / f'protected_{name}')
        check(f'but not a copy ({name})', code == 0 and snapshot(folder) == before and run(root / f'protected_{name}')[0] == 0, text)
        (folder / name).chmod(0o666)
    if os.name == 'nt':
        with open(folder / 'T.glb', 'rb'):       # Windows does not let an open file be moved
            code, text = run(folder, '--in-place')
        check('a glb open elsewhere leaves the maps as they were', code == 2 and snapshot(folder) == before, text)
    check('and once it is free the same run works', run(folder, '--in-place')[0] == run(folder)[0] == 0)
    # When even putting back fails, the originals stay on disk and are named.
    folder, before = made(root / 'stuck')
    with failing('replace', lambda i, args: i >= 6):
        code, text = run(folder, '--in-place')
    kept = {p.name: p.read_bytes() for p in folder.rglob('*') if p.is_file()}
    check('an original that cannot be put back is kept and named', code == 2 and 'could not be put back' in text
          and all(data in kept.values() for data in before.values()) and all(
              name in text for name, data in kept.items() if '.' not in name and data in before.values()), text)

    # In a fleet the ships share the output folder, but not each other's failures.
    for code in 'ABCDEF':
        made(root / 'dock' / code)
    before = snapshot(root / 'dock')
    for bad_ships in ('B', 'ABCDEF'):
        out = root / f'dock_{bad_ships}' / 'out'
        with failing('replace', lambda i, args: Path(args[1]).name == 'T.glb' and Path(args[1]).parent.name in bad_ships):
            code, text = run('--fleet', root / 'dock', '--out-dir', out, '--jobs', 4)
        there = sorted(p.name for p in out.iterdir()) if out.exists() else []
        check(f'a fleet leaves nothing of the ships that failed: {bad_ships}', code == 1 and there == sorted(set('ABCDEF') - set(bad_ships))
              and out.exists() == bool(there)
              and snapshot(root / 'dock') == before and (not there or run('--fleet', out)[0] == 0), f'{there} {text}')


    # A shared map that cannot be read or put in place takes down the ships that need it, whole, and no other ship.
    yard = root / 'harbour'
    for code in 'ABC':
        ship(yard / code)
    for code in 'AB':
        glb(yard / code / 'T.glb', triangles(), dict(FILES, orm='../shared_inside/S_orm.png'))
        (yard / code / FILES['orm']).unlink()
    (yard / 'shared_inside').mkdir()
    Image.fromarray(paint()['orm']).save(yard / 'shared_inside' / 'S_orm.png')
    before, whole_read = snapshot(yard), Path.read_bytes

    def locked(path):
        if path.name == 'S_orm.png':
            raise PermissionError(13, 'locked', str(path))
        return whole_read(path)

    @contextlib.contextmanager
    def locked_map():
        Path.read_bytes = locked
        try:
            yield
        finally:
            Path.read_bytes = whole_read

    for name, fault in (('read', locked_map), ('swapped in', lambda: failing(
            'replace', lambda i, args: Path(args[1]).name == 'S_orm.png'))):
        for jobs in (1, 3):
            out = root / f'harbour_{name[:4]}_{jobs}' / 'deep' / 'out'
            with fault():
                code, text = run('--fleet', yard, '--out-dir', out, '--jobs', jobs)
            there = sorted(p.name for p in out.iterdir()) if out.exists() else None
            lines = {line.split()[0]: line for line in text.splitlines() if line.strip()}
            check(f'a shared map that cannot be {name} stops only the ships that need it, --jobs {jobs}', code == 1 and there == ['C']
                  and 'error' in lines['A'] and 'error' in lines['B'] and 'written' in lines['C'] and snapshot(yard) == before
                  and run('--fleet', out)[0] == 0, f'{there} {text}')
    # A shared map that is no picture: never padded, but a ship that needs it does not load.
    (yard / 'shared_inside' / 'S_orm.png').write_bytes(b'not an image')
    spoilt = snapshot(yard)
    for jobs in (1, 3):
        out = root / f'harbour_junk_{jobs}'
        code, text = run('--fleet', yard, '--out-dir', out, '--jobs', jobs)
        lines = {line.split()[0]: line for line in text.splitlines() if line.strip()}
        check(f'a broken shared map stops only the ships that need it, --jobs {jobs}', code == 1 and [p.name for p in out.iterdir()] == ['C']
              and all('error' in lines[k] and 'S_orm.png' in lines[k] for k in 'AB') and 'written' in lines['C']
              and snapshot(yard) == spoilt and run('--fleet', out)[0] == 0, text)
    code, text = run('--fleet', yard)
    lines = {line.split()[0]: line for line in text.splitlines() if line.strip()}
    check('and the check alone finds it', code == 1 and 'error' in lines['A'] and 'error' in lines['B'] and 'needs padding' in lines['C'], text)
    check('nor is one of them padded in place', run(yard / 'A', '--in-place')[0] == 2 and snapshot(yard) == spoilt)
    (yard / 'shared_inside' / 'S_orm.png').write_bytes(before['shared_inside/S_orm.png'])
    # Ships are measured side by side but written one at a time, or one could rely on a map that another then takes back.
    write, busy, most = P.write_all, [], []

    def slow(plan):
        busy.append(1)
        most.append(len(busy))
        time.sleep(.3)
        write(plan)
        busy.pop()

    P.write_all = slow
    try:
        code, text = run('--fleet', yard, '--out-dir', root / 'harbour_slow', '--jobs', 3)
    finally:
        P.write_all = write
    check('ships are written one at a time', code == 0 and most == [1, 1, 1], f'{most} {text}')
    # While a failing ship takes its folders back, Windows names them by their place among the deleted files.
    resolve, whole_fleet = Path.resolve, P.fleet

    def moving(path, strict=False):
        if 'harbour_moving' in path.parts:
            raise PermissionError(13, 'being deleted', str(path))
        return resolve(path, strict)

    def during(*args):
        Path.resolve = moving
        try:
            return whole_fleet(*args)
        finally:
            Path.resolve = resolve

    P.fleet = during
    try:
        code, text = run('--fleet', yard, '--out-dir', root / 'harbour_moving')
    finally:
        P.fleet = whole_fleet
    check('no ship looks up an output folder that another may be taking back', code == 0 and 'error' not in text, text)
    # One failure is one ship: the next one brings the map itself.
    out = root / 'harbour_once'
    with failing('replace', lambda i, args: i == 1):
        code, text = run('--fleet', yard, '--out-dir', out)
    check('a shared map that fails once stops one ship', code == 1 and sorted(p.name for p in out.iterdir()) == ['B', 'C', 'shared_inside']
          and run('--fleet', out)[0] == 0, text)
    # A ship that fails after another has used its shared map leaves that map where the other needs it.
    glb(yard / 'A' / 'T.glb', triangles(), dict(FILES, orm='../shared_inside/S_orm.png', emission='../B/T_base.png'))
    out = root / 'harbour_owner'
    with failing('replace', lambda i, args: Path(args[1]).parent.name == 'B' and Path(args[1]).name == 'T.glb'):
        code, text = run('--fleet', yard, '--out-dir', out)
    check('a ship that fails leaves the map another ship needs', code == 1 and [p.name for p in (out / 'B').iterdir()] == ['T_base.png']
          and (out / 'B' / 'T_base.png').read_bytes() == before['B/T_base.png'] and run('--fleet', out)[0] == 0, text)
    with failing('replace', lambda i, args: Path(args[1]).name == 'T.glb'):
        run('--fleet', yard, '--out-dir', root / 'none' / 'deep' / 'out', '--jobs', 3)
    check('a fleet of which nothing is written leaves no folder', not (root / 'none').exists())

    # An output folder that cannot be made is told at once, by name.
    (root / 'plainfile').write_bytes(b'x')
    before = snapshot(yard)
    for flags in (('--fleet', yard), (yard / 'C',)):
        for tail in ('out', 'deep/out'):
            code, text = run(*flags, '--out-dir', root / 'plainfile' / tail)
            check(f'an output folder below a file is refused, {flags[0] if len(flags) > 1 else "one ship"} {tail}', code == 2
                  and 'cannot be made' in text and 'plainfile' in text and (root / 'plainfile').read_bytes() == b'x'
                  and snapshot(yard) == before, f'{code} {text}')
    code, text = run(yard / 'C', '--out-dir', root / 'trial' / 'out', '--json', root / 'trial.txt')
    check('and one that can be made is not left behind by a later refusal', code == 2 and not (root / 'trial').exists(), text)


def broken_cases(root):
    def case(name, build, want=2, flags=('--check-only',)):
        folder = root / name.replace(' ', '_') / 'ship'
        build(folder)
        before = snapshot(folder) if folder.is_dir() else None
        code, text = run(folder, *flags)
        after = snapshot(folder) if folder.is_dir() else None
        check(f'{name}: one line, no traceback', code == want and 'Traceback' not in text and before == after, f'{code} {text}')

    def spoil(change):
        def build(folder):
            ship(folder)
            change(folder)
        return build

    def cut(folder):
        path = folder / 'T.glb'
        path.write_bytes(path.read_bytes()[:-200])

    case('missing folder', lambda f: None)
    case('empty folder', lambda f: f.mkdir(parents=True))
    case('not a glb', spoil(lambda f: (f / 'T.glb').write_bytes(b'hello')))
    case('cut off glb', spoil(cut))
    case('negative vertex number', spoil(lambda f: glb(f / 'T.glb', triangles(), FILES, index=np.array([0, 1, -2, 0], '<i2'))))
    for key, extra in (('source', dict(textures=[dict(source=-1)] * 4)), ('sampler', dict(textures=[dict(source=0, sampler=-1)] * 4,
                       samplers=[{}]))):
        case(f'negative {key} number', spoil(lambda f: glb(f / 'T.glb', triangles(), FILES, extra=extra)), flags=('--in-place',))
    case('negative texture number', spoil(lambda f: glb(f / 'T.glb', triangles(), FILES, materials=[
        dict(normalTexture=dict(index=-1))])), flags=('--in-place',))
    # Geometry and images must lie inside their own view of the glb's own buffer, or nothing is written.
    def patched(name, i, **change):     # noqa: E306
        def build(folder):
            ship(folder)
            doc = P.read_glb(folder / 'T.glb')[0]
            for key, value in change.items():
                doc[name][i].pop(key) if value is None else doc[name][i].update({key: value})
            glb(folder / 'T.glb', triangles(), FILES, extra={name: doc[name]})
        return build

    size = triangles().size * 4
    for name, i, change in (
            ('bufferViews', 0, dict(buffer=-1)), ('bufferViews', 0, dict(buffer=1)), ('bufferViews', 0, dict(buffer=None)),
            ('bufferViews', 0, dict(byteLength=8)), ('bufferViews', 0, dict(byteLength=size - 1)),
            ('bufferViews', 0, dict(byteLength=None)), ('bufferViews', 0, dict(byteLength=-1)),
            ('bufferViews', 0, dict(byteOffset=-8)), ('bufferViews', 0, dict(byteStride=4)), ('bufferViews', 0, dict(byteStride=-8)),
            ('bufferViews', 1, dict(byteLength=10 ** 6)), ('accessors', 0, dict(byteOffset=8)), ('accessors', 0, dict(count=-1)),
            ('buffers', 0, dict(byteLength=size + 48)), ('buffers', 0, dict(byteLength=size + 40)), ('bufferViews', 1, dict(byteStride=2)),
            ('bufferViews', 1, dict(byteStride=4)), ('bufferViews', 0, dict(byteStride=9)), ('bufferViews', 0, dict(byteStride=10)),
            ('bufferViews', 0, dict(byteStride=256)), ('accessors', 0, dict(count=1, byteOffset=2)),
            ('accessors', 0, dict(count=0, byteOffset=size + 4)), ('accessors', 1, dict(byteOffset=1, count=3)),
            ('accessors', 1, dict(type='VEC2', count=9)), ('accessors', 1, dict(componentType=5126, count=9)),
            ('accessors', 1, dict(componentType=5122)), ('accessors', 1, dict(normalized=True)), ('accessors', 0, dict(type='SCALAR')),
            ('accessors', 0, dict(bufferView=False)), ('textures', 0, dict(source=False)), ('accessors', 0, dict(count=1.5)), ('accessors', 1, dict(byteOffset=-2)), ('buffers', 0, dict(byteLength=size)),
            ('buffers', 0, dict(byteLength=None)), ('buffers', 0, dict(uri='other.bin'))):
        case(f'{name} {i} with {" ".join(f"{k} {v}" for k, v in change.items())}', patched(name, i, **change), flags=('--in-place',))
    # The two offsets cancel out, so only the sign gives it away.
    case('a negative accessor offset inside a later view', spoil(lambda f: glb(f / 'T.glb', triangles(), FILES, extra=dict(
        bufferViews=[dict(buffer=0, byteOffset=8, byteLength=size), dict(buffer=0, byteOffset=size, byteLength=42)],
        accessors=[dict(bufferView=0, byteOffset=-8, componentType=5126, count=size // 8, type='VEC2'),
                   dict(bufferView=1, componentType=5123, count=size // 8, type='SCALAR')]))), flags=('--in-place',))
    for name, cut_ in (('one byte', lambda b: b[:-1]), ('half its geometry', lambda b: b[:-100]), ('one byte too many', lambda b: b + b'x'),
                       ('a chunk too long', lambda b: b.replace(struct.pack('<I4s', 212, b'BIN\0'), struct.pack(
                           '<I4s', 216, b'BIN\0')))):
        case(f'a glb cut by {name}', spoil(lambda f: (f / 'T.glb').write_bytes(cut_((f / 'T.glb').read_bytes()))), flags=('--in-place',))
    for value in (True, -1, 9):
        case(f'material number {value}', spoil(lambda f: glb(f / 'T.glb', triangles(), FILES, extra=dict(meshes=[dict(primitives=[
            dict(attributes=dict(TEXCOORD_0=0), indices=1, material=k) for k in (0, value)])]))), flags=('--in-place',))
    # Each of these holds every vertex, so only the rule it breaks can give it away.
    def laid(stride, start=0, view=None, index=None, uvs=None):     # noqa: E306
        """a ship whose UVs lie start bytes into the glb, stride bytes apart"""
        def build(folder):
            ship(folder)
            corners = triangles().reshape(-1, 2).astype('<f4')
            data = b'\0' * start + b''.join(c.tobytes().ljust(stride, b'\0') for c in corners)
            data = data.ljust(-(-len(data) // 8) * 8, b'\0')
            numbers = np.repeat(np.arange(len(corners), dtype='<u2'), 2) if index else np.arange(len(corners), dtype='<u2')
            glb(folder / 'T.glb', np.frombuffer(data, '<f4'), FILES, index=numbers, extra=dict(
                bufferViews=[dict(dict(buffer=0, byteOffset=start, byteLength=len(data) - start), **(view or {})),
                             dict(dict(buffer=0, byteOffset=len(data), byteLength=numbers.nbytes), **(index or {}))],
                accessors=[dict(dict(bufferView=0, componentType=5126, count=len(corners), type='VEC2'), **(uvs or {})),
                           dict(bufferView=1, componentType=5123, count=(uvs or {}).get('count', len(corners)), type='SCALAR')]))
        return build

    for name, build in (('UVs 9 bytes apart', laid(9, view=dict(byteStride=9))), ('UVs 10 bytes apart', laid(10, view=dict(byteStride=10))),
                        ('UVs 256 bytes apart', laid(256, view=dict(byteStride=256))), ('UVs that start on byte 2', laid(8, 2)),
                        ('vertex numbers with a stride', laid(8, index=dict(byteStride=4))),
                        ('no UVs, past the end', laid(128, view=dict(byteStride=128, byteLength=160), uvs=dict(count=0, byteOffset=200)))):
        case(name, build, flags=('--in-place',))
    # The other component types glTF allows for UVs, and those it does not.
    def typed(kind, component, normalized, gap=0, start=0):     # noqa: E306
        def build(folder):
            ship(folder)
            uv = triangles().reshape(-1, 2)
            uv = uv.astype(kind) if kind == '<f4' else np.round(uv * np.iinfo(kind).max).astype(kind)
            size = uv[0].nbytes + gap
            data = b'\0' * start + b''.join(c.tobytes() + b'\0' * gap for c in uv)
            data = data.ljust(-(-len(data) // 8) * 8, b'\0')
            glb(folder / 'T.glb', np.frombuffer(data, '<f4'), FILES, index=np.arange(len(uv), dtype='<u2'), extra=dict(
                bufferViews=[dict(dict(buffer=0, byteOffset=0, byteLength=len(data)), **(dict(byteStride=size) if gap else {})),
                             dict(buffer=0, byteOffset=len(data), byteLength=2 * len(uv))],
                accessors=[dict(bufferView=0, byteOffset=start, componentType=component, count=len(uv), type='VEC2', normalized=normalized),
                           dict(bufferView=1, componentType=5123, count=len(uv), type='SCALAR')]))
        return build

    # null is not false, and each side has a type that only the other may use.
    def indexed(component, kind, **more):       # noqa: E306
        def build(folder):
            ship(folder)
            uv, numbers = triangles().astype('<f4'), (np.arange(21) + (.7 if kind == '<f4' else 0)).astype(kind)
            data = (uv.tobytes() + numbers.tobytes()).ljust(-(-(size + numbers.nbytes) // 8) * 8, b'\0')
            glb(folder / 'T.glb', np.frombuffer(data, '<f4'), FILES, index=np.arange(2, dtype='<u2'), extra=dict(
                bufferViews=[dict(buffer=0, byteOffset=0, byteLength=size), dict(buffer=0, byteOffset=size, byteLength=numbers.nbytes)],
                accessors=[dict(bufferView=0, componentType=5126, count=21, type='VEC2'),
                           dict(bufferView=1, componentType=component, count=21, type='SCALAR', **more)]))
        return build

    for name, build in (('float vertex numbers', indexed(5126, '<f4')), ('float vertex numbers, normalized null', indexed(
            5126, '<f4', normalized=None)), ('vertex numbers, normalized null', indexed(5123, '<u2', normalized=None)),
                        ('float UVs, normalized null', typed('<f4', 5126, None)),
                        ('a component type that is no whole number', indexed(5123., '<u2'))):
        case(name, build, flags=('--in-place',))
    # Small whole UVs, so that nothing but their type is wrong.
    def whole_uvs(folder, **more):      # noqa: E306
        ship(folder)
        data = np.array([0, 0, 1, 0, 0, 1], '<u4').tobytes()
        glb(folder / 'T.glb', np.frombuffer(data, '<f4'), FILES, index=np.arange(3, dtype='<u2'), extra=dict(accessors=[
            dict(bufferView=0, componentType=5125, count=3, type='VEC2', **more),
            dict(bufferView=1, componentType=5123, count=3, type='SCALAR')]))

    for name, more in (('', {}), (', normalized null', dict(normalized=None)), (', normalized', dict(normalized=True))):
        case(f'whole 32 bit UVs{name}', functools.partial(whole_uvs, **more), flags=('--in-place',))
    indexed(5125, '<u4', normalized=False)(root / 'long_numbers')
    check('32 bit vertex numbers are read', run(root / 'long_numbers', '--in-place')[0] == run(root / 'long_numbers')[0] == 0)
    for name, build in (('packed byte UVs', typed('<u1', 5121, True)), ('short UVs that start on byte 2', typed('<u2', 5123, True, start=2)),
                        ('32 bit UVs', typed('<u4', 5125, True)), ('32 bit UVs as they are', typed('<u4', 5125, False)),
                        ('signed byte UVs', typed('<i1', 5120, True, 2)), ('signed short UVs', typed('<i2', 5122, True)),
                        ('short UVs as they are', typed('<u2', 5123, False)), ('normalized floats', typed('<f4', 5126, True)),
                        ('normalized is 1', typed('<u2', 5123, 1))):
        case(name, build, flags=('--in-place',))
    for name, build in (('bytes', typed('<u1', 5121, True, 2)), ('shorts', typed('<u2', 5123, True)), ('spaced shorts', typed('<u2', 5123, True, 4, 4))):
        build(root / f'typed_{name}')
        code, text = run(root / f'typed_{name}', '--in-place')
        a = read(root / f'typed_{name}' / 'T_base.png')
        check(f'normalized {name} are read as UVs', code == 0 and run(root / f'typed_{name}')[0] == 0 and a[20:50, 42:44, 0].min() >= 200
              and a[20:50, 46:48, 2].min() >= 200, text)

    # One JSON chunk and one BIN chunk: with two, the views could mean either.
    def chunks(*extra):     # noqa: E306
        def build(folder):
            ship(folder)
            data = (folder / 'T.glb').read_bytes()
            data += b''.join(struct.pack('<I4s', len(body), kind) + body for kind, body in extra)
            (folder / 'T.glb').write_bytes(data[:8] + struct.pack('<I', len(data)) + data[12:])
        return build

    moved = (triangles() + [1 / 16, 0]).astype('<f4').tobytes() + np.arange(21, dtype='<u2').tobytes() + b'\0\0'
    case('a second BIN chunk', chunks((b'BIN\0', moved)), flags=('--in-place',))
    case('an empty second BIN chunk', chunks((b'BIN\0', b'')), flags=('--in-place',))
    case('an unknown chunk', chunks((b'ABCD', b'\0' * 8)), flags=('--in-place',))

    # false equals 0, so it would share the group of UV set 0 and then find no such set.
    def bound(ref, prim=None):      # noqa: E306
        def build(folder):
            ship(folder)
            doc = P.read_glb(folder / 'T.glb')[0]
            doc['materials'][0]['pbrMetallicRoughness']['baseColorTexture'].update(ref)
            doc['meshes'][0]['primitives'][0].update(prim or {})
            glb(folder / 'T.glb', triangles(), FILES, extra=dict(materials=doc['materials'], meshes=doc['meshes']))
        return build

    for value in (False, True, -1, 0.0, '0', None):
        name = f'{type(value).__name__} {value}'
        case(f'texCoord {name}', bound(dict(texCoord=value)), flags=('--in-place',))
        case(f'transform texCoord {name}', bound(dict(extensions=dict(KHR_texture_transform=dict(texCoord=value)))), flags=('--in-place',))
        case(f'mode {name}', bound({}, dict(mode=value)), flags=('--in-place',))
    case('a texCoord that is false behind a good one', bound(dict(texCoord=False, extensions=dict(
        KHR_texture_transform=dict(texCoord=0)))), flags=('--in-place',))
    case('mode 7', bound({}, dict(mode=7)), flags=('--in-place',))
    for name, move in (('three offsets', dict(offset=[0, 0, 0])), ('a scale that is true', dict(scale=[True, 1])),
                       ('a rotation in words', dict(rotation='0'))):
        case(name, bound(dict(extensions=dict(KHR_texture_transform=move))), flags=('--in-place',))
    for value in (False, [], 0, None):
        name = f'{type(value).__name__} {value}'
        case(f'extensions {name}', bound(dict(extensions=value)), flags=('--in-place',))
        case(f'transform {name}', bound(dict(extensions=dict(KHR_texture_transform=value))), flags=('--in-place',))
        for key in ('pbrMetallicRoughness', 'normalTexture'):
            case(f'{key} {name}', spoil(lambda f: glb(f / 'T.glb', triangles(), FILES, materials=[
                dict(dict(pbrMetallicRoughness=dict(baseColorTexture=dict(index=0))), **{key: value})])), flags=('--in-place',))
    for value in (float('nan'), float('inf')):
        case(f'an offset that is {value}', bound(dict(extensions=dict(KHR_texture_transform=dict(offset=[value, 0])))), flags=('--in-place',))
    case('a wrap mode that is no whole number', spoil(lambda f: glb(f / 'T.glb', triangles(), FILES, wrap=(10497.0, 10497))),
         flags=('--in-place',))
    case('a broken material that nothing uses', spoil(lambda f: glb(f / 'T.glb', triangles(), FILES, extra=dict(materials=[
        P.read_glb(f / 'T.glb')[0]['materials'][0], dict(normalTexture=dict(index=2, texCoord=False))]))), flags=('--in-place',))
    bound(dict(texCoord=5, extensions=dict(KHR_texture_transform=dict(texCoord=0))), dict(mode=4))(root / 'moved_set')
    check('the UV set of the transform wins', run(root / 'moved_set', '--in-place')[0] == run(root / 'moved_set')[0] == 0
          and read(root / 'moved_set' / 'T_base.png')[30, 42].any())
    laid(12, 4, view=dict(byteStride=12))(root / 'spaced')
    check('UVs 12 bytes apart are read', run(root / 'spaced', '--in-place')[0] == 0 and np.array_equal(
        read(root / 'spaced' / 'T_base.png')[inside()], paint()['base'][inside()]) and run(root / 'spaced')[0] == 0)
    good = root / 'whole'
    patched('bufferViews', 0, byteStride=8)(good)
    check('a view with an exact stride and length is read', run(good, '--in-place')[0] == 0)

    def rooted(uri):
        def build(folder):
            ship(folder)
            glb(folder / 'T.glb', triangles(), dict(FILES, base=uri(folder / FILES['base'])))
        return build

    # From the root of the drive, or with a drive or a server: the file is there, but the link leaves the ship folder.
    rootless = lambda path: path.as_posix()[2 if os.name == 'nt' else 0:]     # noqa: E731
    for name, uri in (('slash', rootless), ('coded slash', lambda path: '%2F' + rootless(path)[1:]),
                      ('backslash', lambda path: rootless(path).replace('/', '\\')), ('full path', lambda path: path.as_posix())):
        case(f'uri from the root, {name}', rooted(uri), flags=('--in-place',))
        code, text = run(root / f'uri_from_the_root,_{name.replace(" ", "_")}' / 'ship')
        check(f'uri from the root, {name}: the reason is told', code == 2 and 'not a relative path' in text, text)
    case('missing map', spoil(lambda f: (f / FILES['orm']).unlink()), flags=('--in-place',))
    case('broken map', spoil(lambda f: (f / FILES['base']).write_bytes(b'\x89PNG\r\n\x1a\nnope')), flags=('--in-place',))
    case('bad texture number', spoil(lambda f: glb(f / 'T.glb', triangles(), FILES, materials=[
        dict(normalTexture=dict(index=99))])))
    case('one black sliver and nothing else', spoil(lambda f: glb(
        f / 'T.glb', np.array([(10.45, 90), (10.55, 90), (10.5, 99)]) / N, FILES)), want=1)
    # A folder where a map should be is refused before anything is written, in place or staged.
    def folder_map(f):      # noqa: E306
        (f / FILES['emission']).unlink()
        (f / FILES['emission']).mkdir()
    for flags in (('--in-place',), ('--out-dir', root / 'broken_out')):
        case(f'a folder for a map {flags[0]}', spoil(folder_map), flags=flags)
    check('and no part of a copy is left', not (root / 'broken_out').exists())
    for name in ('images', 'textures', 'materials', 'meshes', 'accessors', 'bufferViews', 'buffers', 'samplers', 'nodes'):
        for value in (None, {'0': 1}, [None]):
            case(f'{name} is {type(value).__name__} {value}'.replace(':', ''), spoil(lambda f: glb(
                f / 'T.glb', triangles(), FILES, extra={name: value})), flags=('--in-place',))
    ship(root / 'report_ship')
    before = snapshot(root / 'report_ship')
    if os.name == 'nt':
        code, text = run(root / 'report_ship', '--out-dir', root / 'report_out', '--json', root / 'what?.json')
        check('a --json name that cannot be written is refused first', code == 2 and not (root / 'report_out').exists()
              and snapshot(root / 'report_ship') == before, text)
    case('no UVs', spoil(lambda f: glb(f / 'T.glb', triangles(), FILES, strip_uv=True)), want=0)
    for value in (np.nan, np.inf):
        spoilt = triangles().copy()
        spoilt[0, 0, 0] = value
        case(f'one UV that is {value}', spoil(lambda f: glb(f / 'T.glb', spoilt, FILES)), flags=('--in-place',))
    short = np.arange(20, dtype='<u2')
    case('20 corners, no whole number of triangles', spoil(lambda f: glb(f / 'T.glb', triangles(), FILES, index=short)), flags=('--in-place',))
    for mode in (5, 6):
        case(f'2 corners in mode {mode}', spoil(lambda f: glb(f / 'T.glb', triangles(), FILES, index=short[:2], extra=dict(meshes=[dict(
            primitives=[dict(attributes=dict(TEXCOORD_0=0), indices=1, material=0, mode=mode)])]))), flags=('--in-place',))
    one = dict(attributes=dict(TEXCOORD_0=0), indices=1, material=0)
    for name, more in (('attributes in a list', dict(primitives=[one, dict(one, attributes=['POSITION'])])),
                       ('attributes in a word', dict(primitives=[one, dict(one, attributes='POSITION')])),
                       ('no attributes', dict(primitives=[one, dict(indices=1, material=0)])), ('primitives in an object', dict(primitives={})),
                       ('primitives in a word', dict(primitives='')), ('primitives that are null', dict(primitives=None)),
                       ('no primitives', {}), ('an empty list of primitives', dict(primitives=[])), ('a primitive that is a number', dict(primitives=[one, 1]))):
        case(name, spoil(lambda f: glb(f / 'T.glb', triangles(), FILES, extra=dict(meshes=[dict(primitives=[one]), more]))), flags=('--in-place',))
    # Beside a sound primitive, broken ones that no map is padded for: each must still stop the ship. The first three are the
    # cases of the R10 review.
    def beside(prims=(), rows=(), spoilt=None, count=21, first=False):       # noqa: E306
        """a sound ship with more primitives, and more accessors into the same bytes; count: vertex numbers of the sound one;
        first: it has the first 18 vertices only"""
        def build(folder):
            ship(folder)
            uv = triangles().reshape(-1, 2)
            if spoilt:
                uv[spoilt[0], 0] = spoilt[1]
            doc = P.read_glb(folder / 'T.glb')[0]
            doc['materials'].append(dict(emissiveTexture=dict(index=3)))
            doc['accessors'] += [{k: v for k, v in row.items() if v is not None} for row in rows]
            doc['accessors'][1]['count'] = count
            if first:
                doc['accessors'][0]['count'] = 18
            glb(folder / 'T.glb', uv, FILES, extra=dict(materials=doc['materials'], accessors=doc['accessors'], meshes=[
                dict(primitives=[one, *prims])]))
        return build

    numbers = dict(bufferView=1, componentType=5123, type='SCALAR')
    uvs = dict(bufferView=0, componentType=5126, type='VEC2')
    part = dict(attributes=dict(TEXCOORD_0=0), indices=2)
    at = dict(bufferView=0, componentType=5126, type='VEC3', count=21)
    sparse = dict(count=2, indices=dict(bufferView=1, componentType=5123), values=dict(bufferView=0, byteOffset=8))
    for name, build in (
            ('20 corners on an emission map', beside([dict(part, material=1)], [dict(numbers, count=20)])),
            ('no corners at all', beside([dict(part, material=0)], [dict(numbers, count=0)])),
            ('a nan that no triangle uses', beside(spoilt=(20, np.nan), count=18)),
            ('an inf that no triangle uses', beside(spoilt=(20, np.inf), count=18)),
            ('a nan only an emission map reads', beside([dict(attributes=dict(TEXCOORD_0=2), material=1)], [
                dict(uvs, byteOffset=24, count=18)], spoilt=(20, np.nan), count=18, first=True)),
            ('20 corners and no material', beside([part], [dict(numbers, count=20)])),
            ('20 corners without UVs', beside([dict(part, attributes=dict(POSITION=0))], [dict(numbers, count=20)])),
            ('20 vertices without numbers', beside([dict(attributes=dict(TEXCOORD_0=2), material=1)], [dict(uvs, count=20)])),
            ('no vertices', beside([dict(attributes=dict(TEXCOORD_0=2), material=1)], [dict(uvs, count=0)])),
            ('an empty accessor that nothing uses', beside(rows=[dict(uvs, count=0)])),
            ('attributes of two lengths', beside([dict(attributes=dict(POSITION=0, TEXCOORD_0=2), material=1)], [dict(uvs, count=18)])),
            ('attributes with nothing in them', beside([dict(attributes={}, material=1)])),
            ('a vertex that is not there on an emission map', beside([dict(attributes=dict(TEXCOORD_0=2), indices=1, material=1)], [
                dict(uvs, count=18)])),
            ('signed UVs in a second set', beside([dict(attributes=dict(TEXCOORD_0=0, TEXCOORD_1=2), material=1)], [
                dict(uvs, componentType=5122, count=21)])),
            ('positions in a view that is not there', beside([dict(attributes=dict(POSITION=2), material=1)], [
                dict(at, bufferView=99)])),
            ('positions past the end', beside([dict(attributes=dict(POSITION=2), material=1)], [at])),
            ('a colour past the end that nothing uses', beside(rows=[dict(at, type='VEC4')])),
            ('an unknown accessor type', beside(rows=[dict(uvs, type='VEC5', count=1)])),
            ('matrices past the end', beside(rows=[dict(bufferView=0, componentType=5121, type='MAT3', count=15)])),
            ('floats that start on byte 2', beside(rows=[dict(uvs, byteOffset=2, count=1)])),
            ('a morph target of another length', beside([dict(part, material=1, indices=1, targets=[dict(POSITION=2)])], [dict(uvs, count=20)])),
            ('a morph target that is not there', beside([dict(part, material=1, indices=1, targets=[dict(POSITION=9)])])),
            ('morph targets in an object', beside([dict(part, material=1, indices=1, targets={})])),
            ('a sparse part past the end', beside(rows=[dict(uvs, count=21, sparse=dict(sparse, count=21))])),
            ('sparse numbers past the end', beside(rows=[dict(uvs, count=40, bufferView=None, sparse=dict(sparse, count=22))])),
            ('more sparse values than places', beside(rows=[dict(uvs, count=2, sparse=dict(sparse, count=3))])),
            ('a sparse part without values', beside(rows=[dict(uvs, count=21, sparse=dict(count=1, indices=sparse['indices']))])),
            ('21 corners of lines', beside([dict(part, mode=1)], [dict(numbers, count=21)])),
            ('one corner of a line strip', beside([dict(part, mode=3)], [dict(numbers, count=1)]))):
        case(name, build, flags=('--in-place',))
    for name, build in (('points', beside([dict(part, mode=0)], [dict(numbers, count=1)])), ('lines', beside([
            dict(part, mode=1)], [dict(numbers, count=20)])), ('a line strip', beside([dict(part, mode=3)], [dict(numbers, count=2)])),
                        ('positions that are all zero', beside([
                            dict(attributes=dict(POSITION=2), material=1)], [dict(at, bufferView=None)])),
                        ('sparse positions', beside([dict(attributes=dict(POSITION=2), material=1)], [
                            dict(at, bufferView=None, sparse=dict(sparse, values=dict(bufferView=0)))])),
                        ('a morph target', beside([dict(part, material=1, indices=1, targets=[dict(POSITION=0)])])),
                        ('matrices', beside(rows=[dict(bufferView=0, componentType=5121, type='MAT3', count=14)])),
                        ('a second UV set', beside([dict(attributes=dict(TEXCOORD_0=0, TEXCOORD_1=2), material=1)], [dict(uvs, count=21)]))):
        build(root / f'sound_{name}')
        check(f'{name} beside the triangles are fine', run(root / f'sound_{name}', '--in-place')[0] == run(root / f'sound_{name}')[0] == 0)
    # Finite UVs that a texture transform throws out of reach, in one step or only once they are measured in texels.
    for scale in (1e308, 1e306, 1e160):
        for turn in (0, 1):
            case(f'a scale of {scale} turned by {turn}', bound(dict(extensions=dict(KHR_texture_transform=dict(
                scale=[scale, scale], rotation=turn, offset=[scale, 0])))), flags=('--in-place',))
    # The same in every slot, whatever this tool does with the map, and with a scale the arithmetic itself could still hold.
    def slotted(role, move):     # noqa: E306
        def build(folder):
            ship(folder)
            doc = P.read_glb(folder / 'T.glb')[0]
            one, ref = doc['materials'][0], dict(index=3, extensions=dict(KHR_texture_transform=move))
            if role == 'clearcoat':
                one['extensions'] = dict(KHR_materials_clearcoat=dict(clearcoatTexture=ref))
            else:
                owner = one if role in one else one['pbrMetallicRoughness']
                owner[role] = dict(ref, index=owner[role]['index'])
            glb(folder / 'T.glb', triangles(), FILES, extra=dict(materials=doc['materials']))
        return build

    for role in ('emissiveTexture', 'clearcoat', 'occlusionTexture', 'normalTexture', 'metallicRoughnessTexture', 'baseColorTexture'):
        for scale, more in ((1e308, 1.7e308), (1e160, 0), (1e39, 0)):
            case(f'{role} scaled by {scale}', slotted(role, dict(scale=[scale, scale], offset=[more, 0])), flags=('--in-place',))
        slotted(role, dict(offset=[1, 0]))(root / f'slot_{role}')
        check(f'{role} moved by one map is fine', run(root / f'slot_{role}', '--in-place')[0] == run(root / f'slot_{role}')[0] == 0)
    case('an extension that is no object', spoil(lambda f: glb(f / 'T.glb', triangles(), FILES, materials=[
        dict(pbrMetallicRoughness=dict(baseColorTexture=dict(index=0)), extensions=dict(KHR_materials_clearcoat=[]))])), flags=('--in-place',))
    # A base map that an extension reads with other UVs keeps the texels it reads there.
    for name, more in (('twice', dict(offset=[.5, 0])), ('once', {})):
        folder = root / f'coat_{name}'
        ship(folder)
        whole_map = np.full((N, N, 3), (10, 200, 90), np.uint8)
        Image.fromarray(whole_map).save(folder / FILES['base'])
        Image.fromarray(whole_map).save(folder / FILES['orm'])
        doc = P.read_glb(folder / 'T.glb')[0]
        doc['materials'][0]['extensions'] = dict(KHR_materials_clearcoat=dict(clearcoatTexture=dict(
            index=0, extensions=dict(KHR_texture_transform=more))))
        glb(folder / 'T.glb', triangles(), FILES, extra=dict(materials=doc['materials']))
        code, text = run(folder, '--json', root / 'coat.json')
        share = {m['role']: m.get('island_pct') for m in json.loads((root / 'coat.json').read_text())['ships'][0]['maps']}
        check(f'a base map read {name} by a clearcoat', 1.9 < share['base'] / share['orm'] < 2.1 if name == 'twice' else share['base'] == share['orm'], f'{share} {text}')

    # Every picture a ship names must open, also one that is only copied or left alone.
    good = io.BytesIO()
    Image.fromarray(paint()['emission']).save(good, 'PNG')
    good = good.getvalue()
    mark = good.index(b'IDAT')
    other = io.BytesIO()
    Image.fromarray(paint()['emission']).save(other, 'BMP')
    size_ = struct.unpack('>I', good[mark - 4:mark])[0]
    bent = good[:mark + 4 + size_] + bytes(4) + good[mark + 8 + size_:]
    for role in ('emission', 'base'):
        for name, data in (('no picture', b'not an image'), ('cut off', good[:len(good) // 2]), ('of a wrong checksum', bent),
                           ('of another format', other.getvalue()), ('empty', b'')):
            for flags in (('--in-place',), ('--check-only',)):
                case(f'{role} map {name} {flags[0]}', spoil(lambda f: (f / FILES[role]).write_bytes(data)), flags=flags)
    for name, file, data, want in (('png', 'spare.png', b'not an image', 2), ('ktx2', 'spare.ktx2', b'not an image', 0), ('good', 'spare.png', good, 0)):
        def spare(folder):
            ship(folder)
            (folder / file).write_bytes(data)
            glb(folder / 'T.glb', triangles(), FILES, extra=dict(images=[*(dict(uri=u) for u in FILES.values()), dict(uri=file)]))
        spare(root / f'spare_{name}')
        before = snapshot(root / f'spare_{name}')
        code, text = run(root / f'spare_{name}', '--in-place')
        check(f'a spare map, {name}: exit {want}', code == want and (not want or snapshot(root / f'spare_{name}') == before), text)
    for name, uri, want in (('good', 'data:image/png;base64,' + base64.b64encode(good).decode(), 0), ('broken', 'data:image/png;base64,bm90', 2),
                            ('no base64', 'data:image/png;base64,***', 2)):
        folder = root / f'data_{name}'
        ship(folder)
        glb(folder / 'T.glb', triangles(), FILES, extra=dict(images=[*(dict(uri=FILES[k]) for k in ('base', 'orm', 'normal')), dict(uri=uri)]))
        before = snapshot(folder)
        code, text = run(folder, '--in-place')
        check(f'an emission map in a data uri, {name}: exit {want}', code == want and (not want or snapshot(folder) == before), text)

    far = root / 'far_out'
    bound(dict(extensions=dict(KHR_texture_transform=dict(scale=[1e308, 1e308], offset=[1.7e308, 0]))))(far)
    code, text = run(far)
    check('and the transform is named', code == 2 and 'KHR_texture_transform turns TEXCOORD_0' in text, text)
    for value in (False, 0, [], '', None):
        case(f'a spare image with the uri {value!r}'.replace("'", ''), spoil(lambda f: glb(f / 'T.glb', triangles(), FILES, extra=dict(
            images=[*(dict(uri=u) for u in FILES.values()), dict(uri=value)]))), flags=('--in-place',))
    case('UVs over far too many tiles', spoil(lambda f: glb(f / 'T.glb', triangles() * 1e6, FILES)))
    case('UVs that are not numbers', spoil(lambda f: glb(f / 'T.glb', triangles() * np.nan, FILES)))
    case('out-dir inside the ship', ship, flags=('--out-dir', root / 'out-dir_inside_the_ship' / 'ship' / 'x'))


def fleet_cases(root):
    yard = root / 'fleet'
    ship(yard / 'A_dirty')
    ship(yard / 'C_ship', files=dict(FILES, base='T_base.jpg'))
    (yard / 'B_broken').mkdir()
    (yard / 'B_broken' / 'T.glb').write_bytes(b'glTF')
    (yard / 'previews').mkdir()
    before = snapshot(yard)
    code, text = run('--fleet', yard, '--jobs', 2)
    lines = {line.split()[0]: line for line in text.splitlines() if line.strip()}
    check('fleet check: one row a ship, exit 1', code == 1 and 'needs padding' in lines['A_dirty'] and 'needs padding' in lines['C_ship']
          and 'error' in lines['B_broken'] and 'skipped' in lines['previews'] and 'Traceback' not in text, text)
    code, text = run('--fleet', yard, '--out-dir', root / 'fleet_out')
    check('fleet out-dir writes the good ships and still reports the broken one', code == 1 and snapshot(yard) == before
          and sorted(p.name for p in (root / 'fleet_out').iterdir()) == ['A_dirty', 'C_ship'], text)
    check('the written fleet checks clean', run('--fleet', root / 'fleet_out')[0] == 0)
    listing = Path.iterdir

    def locked(path):
        if path.name == 'A_dirty':
            raise PermissionError(13, 'no access')
        return listing(path)

    Path.iterdir = locked
    try:
        code, text = run('--fleet', yard)
    finally:
        Path.iterdir = listing
    check('a folder that may not be read is one error line, and the rest go on', code == 1 and 'PermissionError' in text
          and 'C_ship' in text, text)
    for value in (None, 7, [None]):
        glb(yard / 'B_broken' / 'T.glb', triangles(), FILES, extra=dict(images=value))
        code, text = run('--fleet', yard)
        lines = {line.split()[0]: line for line in text.splitlines() if line.strip()}
        check(f'a glb whose images are {value} fails alone', code == 1 and 'error' in lines.get('B_broken', '')
              and 'needs padding' in lines['A_dirty'] and 'needs padding' in lines['C_ship'], text)
        code, text = run(yard / 'A_dirty')
        check('and does not stop the ship beside it', code == 1 and 'needs padding' in text, text)
    (yard / 'B_broken' / 'T.glb').write_bytes(b'glTF')
    check('fleet in-place is refused', run('--fleet', yard, '--in-place')[0] == 2 and snapshot(yard) == before)


def main():
    with tempfile.TemporaryDirectory() as folder:
        root = Path(folder)
        for cases in (core_cases, rim_cases, format_cases, binding_cases, wrap_cases, review_cases, shared_cases, output_cases,
                      reach_cases, link_cases, atlas_cases, turned_cases, convert_cases, write_cases, broken_cases,
                      fleet_cases):
            (root / cases.__name__).mkdir()     # apart, as a ship is also checked against the ships beside it
            cases(root / cases.__name__)
    check('the temporary folder is gone', not root.exists())
    print('PASS pad_gutters selftest' if not bad else f'FAIL pad_gutters selftest: {bad} cases did not behave')
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main())
