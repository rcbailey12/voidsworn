# Issue 4376: prove tools/recipe/pad_gutters.py on tiny made-up ships in a temporary folder. No Blender, no Godot, no
# installed ship. The ship is a 128 x 128 atlas with two flat islands ten texels apart, a rotated triangle and a small
# island far from the rest. Every check reads the files the tool wrote, and the planted failures must be caught.
# usage: python pad_gutters_selftest.py       (exit 0 when every case behaves; SKIP and exit 0 without numpy or PIL)
import contextlib
import io
import json
import os
from pathlib import Path
import struct
import sys
import tempfile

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
    return mask


def glb(path, uv, images, materials=None, extra=None, strip_uv=False):
    """a small glb: one mesh with one primitive per material, all with the same UVs"""
    uv = np.asarray(uv, '<f4').reshape(-1, 2)
    index = np.arange(len(uv), dtype='<u2')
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
                          dict(bufferView=1, componentType=5123, count=len(index), type='SCALAR')],
               images=[dict(uri=u) for u in images.values()], textures=[dict(source=i) for i in range(len(names))],
               materials=materials,
               meshes=[dict(primitives=[dict(attributes={} if strip_uv else dict(TEXCOORD_0=0), indices=1, material=i)
                                        for i in range(len(materials))])])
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
    check('UVs outside 0..1 wrap', snapshot(root / 'wrapped')[FILES['base']] == snapshot(root / 'inplace')[FILES['base']])
    span = P.coverage(np.array([[(.75, .1), (1.25, .1), (1.25, .3)], [(.75, .1), (1.25, .3), (.75, .3)]]), (40, 40))[0]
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


def broken_cases(root):
    def case(name, build, want=2, flags=('--check-only',)):
        folder = root / 'broken' / name.replace(' ', '_')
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
    case('missing map', spoil(lambda f: (f / FILES['orm']).unlink()), flags=('--in-place',))
    case('broken map', spoil(lambda f: (f / FILES['base']).write_bytes(b'\x89PNG\r\n\x1a\nnope')), flags=('--in-place',))
    case('bad texture number', spoil(lambda f: glb(f / 'T.glb', triangles(), FILES, materials=[
        dict(normalTexture=dict(index=99))])))
    case('one black sliver and nothing else', spoil(lambda f: glb(
        f / 'T.glb', np.array([(10.45, 90), (10.55, 90), (10.5, 99)]) / N, FILES)), want=0)
    case('no UVs', spoil(lambda f: glb(f / 'T.glb', triangles(), FILES, strip_uv=True)), want=0)
    case('UVs over far too many tiles', spoil(lambda f: glb(f / 'T.glb', triangles() * 1e6, FILES)))
    case('UVs that are not numbers', spoil(lambda f: glb(f / 'T.glb', triangles() * np.nan, FILES)), want=0)
    case('out-dir inside the ship', ship, flags=('--out-dir', root / 'broken' / 'out-dir_inside_the_ship' / 'x'))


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
    check('fleet in-place is refused', run('--fleet', yard, '--in-place')[0] == 2 and snapshot(yard) == before)


def main():
    with tempfile.TemporaryDirectory() as folder:
        root = Path(folder)
        for cases in (core_cases, rim_cases, format_cases, binding_cases, broken_cases, fleet_cases):
            cases(root)
    check('the temporary folder is gone', not root.exists())
    print('PASS pad_gutters selftest' if not bad else f'FAIL pad_gutters selftest: {bad} cases did not behave')
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main())
