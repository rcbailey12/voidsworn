"""Issue 3374 run 1 pilot (PC seat, Board 14:24Z Dec 8): ship cache helpers for bench3374r1.bat, adapted from the 1423 r20 bench
helpers (job1423r8 merge1423.py, hull1423.py and sheets1423.py verify). Every write is to the leased SLOT copy only, never build/godot.
  python -I cache3374.py merge  <slot game folder> <after_ships folder>
      puts each new export's manifest_entry.json under its code in the slot's godot/assets/ships/manifest.json (D21_23 and D9_23
      replace Ryan's installed entries in the copy; E15 is added), and adds "deathless|Battleship": "E15" to the slot's
      render/hull_table.gd so the bench hull preflight finds E15 (the bench puts that file back with git checkout).
  python -I cache3374.py verify <slot game folder> [<after_ships folder>]
      proves the slot cache: without after_ships, that the installed copy has D21_23 and D9_23 scenes; with it, that every
      code's cache entry was rebuilt from exactly that export's bytes.
"""
import hashlib
import json
import sys
from pathlib import Path

CODES = {'D21_23', 'D9_23', 'E15'}


def read(path):
    return json.loads(Path(path).read_text(encoding='utf-8-sig'))


def sha256(path):
    h = hashlib.sha256()
    with open(path, 'rb') as f:
        for chunk in iter(lambda: f.read(1 << 20), b''):
            h.update(chunk)
    return h.hexdigest()


def after_codes(after):
    codes = sorted(d.name for d in Path(after).iterdir() if d.is_dir())
    if not codes or any(c not in CODES for c in codes):
        raise SystemExit(f'unexpected export folders: {codes}')
    return codes


def merge(game, after):
    game = Path(game)
    mf = game / 'assets' / 'ships' / 'manifest.json'
    doc = read(mf)
    for code in after_codes(after):
        entry = read(Path(after) / code / 'manifest_entry.json')
        was = 'replaced' if code in doc['ships'] else 'added'
        doc['ships'][code] = entry
        print(f'{was} {code} ({entry.get("name")}, {entry.get("cls")}) in {mf}')
    mf.write_text(json.dumps(doc, indent=1), encoding='utf-8')
    if 'E15' in after_codes(after):
        p = game / 'render' / 'hull_table.gd'
        t = open(p, encoding='utf-8', newline='').read()  # keep the file's own line endings
        if '"deathless|Battleship"' in t:
            print('deathless|Battleship is already in ' + str(p))
            return
        anchor = '"deathless|Frigate": "D9_23",'
        if t.count(anchor) != 1:
            raise SystemExit('anchor not found once in ' + str(p))
        open(p, 'w', encoding='utf-8', newline='').write(t.replace(anchor, '"deathless|Battleship": "E15", ' + anchor))
        print('added "deathless|Battleship": "E15" to', p)


def verify(game, after=None):
    game = Path(game)
    rows = read(game / 'gen' / 'manifest.json')['ships']
    codes = ['D21_23', 'D9_23'] if after is None else after_codes(after)
    for code in codes:
        row = rows.get(code)
        if not row or row.get('res') != f'res://gen/ships/{code}.scn' or not (game / 'gen' / 'ships' / f'{code}.scn').stat().st_size:
            raise SystemExit(f'{code}: no generated ship scene in {game}')
        stamp = json.loads(row['src'])
        glb = f'{code}.glb'
        if glb not in stamp or not stamp[glb]:
            raise SystemExit(f'{code}: the cache entry names no {glb}')
        if after is None:
            print(f'BEFORE {code}: cache built from {glb} sha256 {stamp[glb][2]} ({len(stamp)} source files)')
            continue
        folder = Path(after) / code
        entry = read(folder / 'manifest_entry.json')
        if set(stamp) != set(entry.get('files', stamp)):
            raise SystemExit(f'{code}: the cache did not use the complete export ({sorted(set(entry["files"]) ^ set(stamp))})')
        for source, stat in stamp.items():
            if Path(source).name != source:
                raise SystemExit(f'{code}: unexpected source name {source}')
            digest = sha256(folder / source)
            if not stat or stat[2] != digest:
                raise SystemExit(f'{code}: cache has stale bytes for {source}')
            want = entry.get('files', {}).get(source, {}).get('sha256')
            if want and want != digest:
                raise SystemExit(f'{code}: {source} differs from its export manifest')
        print(f'AFTER {code}: cache rebuilt from the new export, {glb} sha256 {stamp[glb][2]} ({len(stamp)} files match)')
    print('Cache verified for ' + ', '.join(codes))


if __name__ == '__main__':
    mode, *rest = sys.argv[1:]
    if mode == 'merge' and len(rest) == 2:
        merge(*rest)
    elif mode == 'verify' and len(rest) in (1, 2):
        verify(*rest)
    else:
        raise SystemExit('usage: cache3374.py merge <game> <after> | verify <game> [<after>]')
