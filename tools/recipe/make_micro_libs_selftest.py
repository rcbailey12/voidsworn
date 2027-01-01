"""Issue 4385: the committed micro-material library holds, regenerates, and its checks fail on eight planted faults.

A planted tile is saved to a temp library whose hash is re-recorded for it. The line that compares measured values notices any
changed tile, so it does not count: the rule named on each row has to catch the fault itself. Run: python tools/recipe/make_micro_libs_selftest.py      (numpy and Pillow only, no Blender)
"""
import importlib.util
import json
import shutil
import struct
import sys
import tempfile
import zlib
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import numpy as np
from PIL import Image

import make_micro_libs as M

SPECS = {base: (faction, slot, spec) for faction, slot, spec, base in M.tiles()}
failed = 0


def check(ok, what, detail=''):
    global failed
    failed += not ok
    print(('PASS ' if ok else 'FAIL ') + what + ('' if ok or not detail else f': {detail}'), flush=True)


def pair(base):
    return [M.load(M.OUT / f'{base}_{kind}.png').copy() for kind in 'an']


def entry(doc, base):
    faction, slot, _ = SPECS[base]
    return next(m for m in doc['factions'][faction]['materials'] if m['slot'] == slot)


class Planted:
    """A temp library that holds only the tiles a row plants."""

    def __init__(self, tmp):
        self.dir = Path(tempfile.mkdtemp(dir=tmp))
        self.doc = json.loads((M.OUT / 'micro_libs.json').read_text(encoding='utf-8'))
        self.bases = []

    def put(self, base, tiles, record=True):
        self.bases.append(base)
        for kind, x in zip('an', tiles):
            path = self.dir / f'{base}_{kind}.png'
            Image.fromarray(x).save(path)
            if record:
                entry(self.doc, base)['files'][kind]['sha256'] = M.digest(path)
        return self

    def faults(self, measured=False):
        (self.dir / 'micro_libs.json').write_text(json.dumps(self.doc), encoding='utf-8')
        return [f for f in M.check_library(self.dir, only=self.bases) if measured or 'measured values' not in f]


def expect(name, faults, *words, only=False):
    """Every word names a fault. With only, there is no other fault."""
    hit = all(any(w in f for f in faults) for w in words)
    check(hit and (not only or len(faults) == len(words)), name, faults or 'nothing was caught')


def committed():
    before = {p.name: (p.stat().st_mtime_ns, p.stat().st_size) for p in M.OUT.iterdir()}
    check(M.main(['--check-only']) == 0, 'the committed library passes --check-only')
    check(before == {p.name: (p.stat().st_mtime_ns, p.stat().st_size) for p in M.OUT.iterdir()}, '--check-only writes nothing')
    doc = json.loads((M.OUT / 'micro_libs.json').read_text(encoding='utf-8'))
    check(len(SPECS) == 25 and len(list(M.OUT.glob('*.png'))) == 50, '25 materials, 50 tiles')
    named = {s['name'] for _, _, s in SPECS.values() if s['directional']}
    check(named == {'brushed_brass', 'brushed_alloy', 'pearl_glass', 'chitin_ridges'}, 'only the four named materials may have a direction', named)
    slack = [b for b in SPECS if 2 * entry(doc, b)['measured']['rms'] <= SPECS[b][2]['targets']['rms'][1]]
    check(not slack, 'doubling the roughness grain would break the cap on every tile', slack)
    for faction, lib in M.LIBRARIES.items():
        if lib['kit']:
            zones, lights = M.stack_zones(M.KITS / lib['kit'] / 'stack.py')
            mapped = doc['factions'][faction]
            check(zones == set(mapped['zones']) and lights == set(mapped['lights']),
                  f'{faction}: all {len(zones)} paint zones and {len(lights)} lights of kits/{lib["kit"]}/stack.py are mapped')
    return doc


def regenerate(pool):
    """One tile of each kind of synthesis: cells and pits, stretched strokes, warped ridges."""
    def off(base):
        faction, slot, spec = SPECS[base]
        return max(int(np.abs(np.int16(x) - np.int16(y)).max()) for x, y in zip(M.make(faction, slot, spec, M.units(faction)), pair(base)))

    bases = ('voidsworn_0_forged_iron', 'hegemony_1_brushed_alloy', 'chorus_0_chitin_ridges')
    for base, worst in zip(bases, pool.map(off, bases)):
        check(worst <= 1, f'{base} regenerates within 1/255', f'off by {worst}')


def whole_ring(pool):
    """Issue 4385 excuses four materials from the direction rule and none from the peak rule. So the script that owns the peak rule
    measures all 25 tiles itself, and has to agree with make_micro_libs.py on each. It takes two maps a tile: the slopes with the
    tint, then the roughness and cavity in the two slope channels of a flat map."""
    spec = importlib.util.spec_from_file_location('make_detail_maps', M.REPO / 'contrib/opus/tools/issue1777/make_detail_maps.py')
    owner = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(owner)
    owner.N, owner.to_lin = M.N, lambda x: x        # these tiles are 1024 wide and already linear

    def both(base):
        a, n = pair(base)
        z = np.sqrt(np.maximum(1 - ((n[..., :2] / 255.0 * 2 - 1) ** 2).sum(2), .04))
        flat = np.full((M.N, M.N), 255.0)
        maps = np.dstack([n[..., :2], (z + 1) * 127.5]), np.dstack([a[..., 3], n[..., 2], flat])
        return max(owner.measure(x, np.dstack([a[..., :3], flat]), 1.0)['peak'] for x in maps), M.measure(a, n)['peak']

    peaks = dict(zip(SPECS, pool.map(both, SPECS)))
    check(all(abs(ours / ref - 1) < 1e-3 for ref, ours in peaks.values()), 'all 25 peaks are the whole-ring peak make_detail_maps.py measures',
          {b: p for b, p in peaks.items() if abs(p[1] / p[0] - 1) >= 1e-3})
    over = {b: ref for b, (ref, _) in peaks.items() if ref > 30}
    check(not over, f'make_detail_maps.py finds no peak over 30 on any tile (worst {max(ref for ref, _ in peaks.values()):.1f})', over)


def planted(pool, tmp):
    iron, enamel, brass = 'voidsworn_0_forged_iron', 'voidsworn_1_warm_enamel', 'voidsworn_2_brushed_brass'
    (a, n), smooth, (ba, bn) = pair(iron), pair(enamel), pair(brass)
    half = M.N // 2
    torn = [np.concatenate([x[:, :half], np.roll(x[:, half:], 37, 0)], 1) for x in (a, n)]
    cut = [np.concatenate([x[:half], np.roll(x[half:], 37, 1)], 0) for x in (a, n)]
    grid, loud, tinted, striped = a.copy(), a.copy(), a.copy(), ba.copy()
    grid[::64, :, :3] -= 12
    grid[:, ::64, :3] -= 12
    striped[::16, :, 3] += 14
    # Strokes all one way crowd into a narrow fan of waves. Each wave there is no stronger than its neighbours, only than its ring.
    rng, u, wiped = np.random.default_rng(1), M.units('sunward'), ba.copy()
    wiped[..., :3] = np.rint(127.5 + 4 * M.band(rng, u, .014, .08, 9.0) + 3.6 * M.band(rng, u, .012, .04))[..., None]
    across = [np.swapaxes(ba, 0, 1), np.swapaxes(bn, 0, 1)[..., [1, 0, 2, 3]]]
    loud[..., 3] = np.clip(127.5 + 2 * (a[..., 3] - 127.5), 0, 255)
    tinted[..., 0] += 3
    rows = [
        # name, the tiles to plant, whether their hashes are re-recorded, the faults that must be named, and no others
        ('control: an untouched tile re-saved passes', {iron: (a, n)}, True, [], True),
        ('1 a shifted seam across columns fails the seam check', {iron: torn}, True, ['seam'], False),
        ('1 a shifted seam across rows fails the seam check', {iron: cut}, True, ['seam'], False),
        ('2 a grid fails the peak check', {iron: (grid, n)}, True, ['peak'], False),
        ('2 stripes along the grain fail the peak check on a directional tile', {brass: (striped, bn)}, True, ['peak'], False),
        ('2 one pass of long strokes fails the peak check on a directional tile', {brass: (wiped, bn)}, True, ['peak'], True),
        ('3 a doubled roughness RMS fails the cap', {iron: (loud, n)}, True, ['rms'], True),
        ('4 a biased mean tint fails the tint check', {iron: (tinted, n)}, True, ['mean tint'], True),
        ('5 swapped slots fail on their hashes', {enamel: (ba, bn), brass: smooth}, False,
         [f'{base}_{kind}.png: hash' for base in (enamel, brass) for kind in 'an'], False),
        ('5 swapped slots fail on their targets even when re-recorded', {enamel: (ba, bn), brass: smooth}, True,
         [f'{base}: {key}' for base in (enamel, brass) for key in ('tilt', 'aniso')], False),
        ('7 strokes across the tile fail the lean check, though their ratio is right', {brass: across}, True, ['strokes lean'], True),
    ]

    def run(row):
        lib = Planted(tmp)
        for base, tiles in row[1].items():
            lib.put(base, tiles, row[2])
        return lib.faults()

    for (name, _, _, words, only), faults in zip(rows, pool.map(run, rows)):
        expect(name, faults, *words, only=only)

    lib = Planted(tmp).put(iron, (a, n))
    saved = entry(lib.doc, iron)
    saved['measured'] = dict(reversed(saved['measured'].items()))
    expect('control: measured values are read by name, in any order', lib.faults(measured=True), only=True)
    saved['measured'].update(tilt=saved['measured']['contrast'], contrast=saved['measured']['tilt'])
    expect('8 measured values under the wrong names are caught', lib.faults(measured=True), 'micro_libs.json (contrast, tilt)', only=True)

    # Bundle A1: no 2 MiB file size failure for micro tiles inside godot/.
    big_lib = Planted(tmp).put(iron, (a, n))
    big_png = big_lib.dir / f'{iron}_a.png'
    raw_png = big_png.read_bytes()
    pad_data = b'telemetry\x00' + (b'X' * (2 * 1024 * 1024 + 4096))
    pad_chunk = struct.pack('>I', len(pad_data)) + b'tEXt' + pad_data + struct.pack('>I', zlib.crc32(b'tEXt' + pad_data) & 0xffffffff)
    big_png.write_bytes(raw_png[:-12] + pad_chunk + raw_png[-12:])
    assert big_png.stat().st_size > 2 * 1024 * 1024
    entry(big_lib.doc, iron)['files']['a']['sha256'] = M.digest(big_png)
    expect('9 a valid tile PNG over 2 MiB passes without a size cap fault', big_lib.faults(), only=True)

    kits = Path(tempfile.mkdtemp(dir=tmp))
    (kits / 'chorus').mkdir()
    shutil.copy(M.KITS / 'chorus/stack.py', kits / 'chorus')
    with open(kits / 'chorus/stack.py', 'a', encoding='utf-8') as f:
        f.write("\nfor _part in ('gill',):\n    ZONES['flesh_' + _part] = ZONES['flesh']\nGLOW['new_light'] = GLOW['bile']\n")
    chorus = json.loads((M.OUT / 'micro_libs.json').read_text(encoding='utf-8'))['factions']['chorus']
    expect('6 an unmapped zone fails the coverage check', M.zone_faults('chorus', chorus, kits),
           'unmapped zone flesh_gill', 'unmapped zone new_light', only=True)
    del chorus['zones']['carapace']
    expect('6 a zone dropped from the map fails the coverage check', M.zone_faults('chorus', chorus), 'unmapped zone carapace', only=True)


def main():
    committed()
    with ThreadPoolExecutor(M.WORKERS) as pool, tempfile.TemporaryDirectory(prefix='micro_libs_') as tmp:
        regenerate(pool)
        whole_ring(pool)
        planted(pool, tmp)
    print(f'FAIL micro library self-test: {failed} problem(s)' if failed else 'PASS micro library self-test')
    return 1 if failed else 0


if __name__ == '__main__':
    sys.exit(main())
