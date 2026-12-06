"""Issue 3056: report where the installed game's ship manifest has drifted from main's, with a patch per row.

  manifest_drift.py GAME MAIN_MANIFEST.json OUT_DIR [MAIN_SHA]

GAME is the installed game (build\\godot), MAIN_MANIFEST.json is godot/assets/ships/manifest.json as it is on origin/main
(manifest_drift.bat downloads it). For every hull code whose row in GAME/assets/ships/manifest.json differs from main's
row, or is missing on main, it writes OUT_DIR/manifest_patch_CODE.json with publish_ship.py manifest-patch (the same file a
publish writes, checked against the installed files), for the Board to apply with publish_ship.py apply-patch. A row
manifest-patch refuses (its files on disk do not match it, as V16_37 on Nov 30) gets no patch and is listed as refused:
that one needs a look on the PC. A row only main has is listed and nothing more.

Writes OUT_DIR/drift.txt (CRLF, so cmd's set /p reads the first line alone; one line per drifting code; the first line is the summary) and OUT_DIR/drift_key.txt (a hash of
what drifted, so the caller relays a repeat only when something changed). Prints the summary line, "MANIFEST DRIFT NONE"
or "MANIFEST DRIFT <n> rows ...". Drift is a report, never a failure: exit 0 unless an input cannot be read or another install holds the
game's install lock (then "MANIFEST DRIFT FAILED: ..." and exit 1; the next run tries again).
"""
import hashlib
import json
from pathlib import Path
import sys

import publish_ship


def _glb(row, code):
    entry = (row.get('files') or {}).get(f'{code}.glb') if isinstance(row, dict) else None
    digest = entry.get('sha256') if isinstance(entry, dict) else None
    return digest[:8] if isinstance(digest, str) else 'none'


def drift(game, main_manifest, out, main_sha=''):
    game, out = Path(game), Path(out)
    live = publish_ship.read_json(game / publish_ship.ASSET).get('ships')
    main = publish_ship.read_json(main_manifest).get('ships')
    if not isinstance(live, dict) or not isinstance(main, dict):
        raise ValueError('a manifest has no ships table')
    out.mkdir(parents=True, exist_ok=True)
    lines, key = [], []
    patched = refused = main_only = 0
    for code in sorted(set(live) | set(main)):
        here, there = live.get(code), main.get(code)
        if here == there:
            continue
        key.append([code, here, there])
        if here is None:
            main_only += 1
            lines.append(f'{code} main only: main has a row (glb {_glb(there, code)}), the installed game has none')
            continue
        side = 'new on the PC' if there is None else f'main glb {_glb(there, code)}'
        note = ''
        if there is not None and _glb(here, code) == _glb(there, code):
            note = '; same glb, other fields differ: check main is not the newer row before applying'
        try:
            publish_ship.manifest_patch(game, code, out / f'manifest_patch_{code}.json')
        except ValueError as exc:
            refused += 1
            lines.append(f'{code} refused: installed glb {_glb(here, code)}, {side}; no patch, needs a PC look: {exc}')
            continue
        patched += 1
        lines.append(f'{code} patch: installed glb {_glb(here, code)}, {side}{note}; manifest_patch_{code}.json')
    if lines:
        head = (f'MANIFEST DRIFT {len(lines)} rows: {patched} patched, {refused} refused, {main_only} main only '
                f'(installed {game} vs main {main_sha or "?"})')
    else:
        head = f'MANIFEST DRIFT NONE (installed {game} vs main {main_sha or "?"})'
    (out / 'drift.txt').write_text('\n'.join([head] + lines) + '\n', encoding='utf-8', newline='\r\n')
    digest = hashlib.sha256(json.dumps(key, sort_keys=True).encode('utf-8')).hexdigest() if key else 'none'
    (out / 'drift_key.txt').write_text(digest + '\n', encoding='utf-8', newline='\r\n')
    print(head)
    for line in lines:
        print('  ' + line)
    return 0


if __name__ == '__main__':
    if len(sys.argv) not in (4, 5):
        sys.exit('usage: manifest_drift.py GAME MAIN_MANIFEST.json OUT_DIR [MAIN_SHA]')
    try:
        sys.exit(drift(*sys.argv[1:]))
    except (OSError, ValueError, TypeError, KeyError, RuntimeError) as exc:
        sys.exit(f'MANIFEST DRIFT FAILED: {exc}')
