"""Issue 3056: report where the installed game's ship manifest has drifted from main's, with a patch per row.

  manifest_drift.py GAME MAIN_MANIFEST.json OUT_DIR [MAIN_SHA] [--check-files]

GAME is the installed game (build\\godot), MAIN_MANIFEST.json is godot/assets/ships/manifest.json as it is on origin/main
(manifest_drift.bat downloads it). For every hull code whose row in GAME/assets/ships/manifest.json differs from main's
row, or is missing on main, it writes OUT_DIR/manifest_patch_CODE.json with publish_ship.py manifest-patch (the same file a
publish writes, checked against the installed files), for the Board to apply with publish_ship.py apply-patch. A row
manifest-patch refuses (its files on disk do not match it, as V16_37 on Nov 30) gets no patch and is listed as refused:
that one needs a look on the PC. A row only main has is listed and nothing more. Each patch also carries main_row, the row it
replaces, so apply-patch refuses it once main's row has changed. A row with a different glb is marked "direction unknown".
With --check-files (the nightly and by-hand runs) rows that agree are also checked against the installed files, and a
mismatch is listed as "wrong files" with no patch.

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


def _files_differ(game, code, row):
    """the reason the installed files under GAME/assets/ships/CODE do not match CODE's row, or '' when they do"""
    try:
        publish_ship._row_files(game, code, row, game / publish_ship.ASSET)
    except ValueError as exc:
        return str(exc)
    return ''


def drift(game, main_manifest, out, main_sha='', check_files=False):
    game, out = Path(game), Path(out)
    live = publish_ship.read_json(game / publish_ship.ASSET).get('ships')
    main = publish_ship.read_json(main_manifest).get('ships')
    if not isinstance(live, dict) or not isinstance(main, dict):
        raise ValueError('a manifest has no ships table')
    out.mkdir(parents=True, exist_ok=True)
    lines, key = [], []
    patched = refused = main_only = wrong_files = 0
    for code in sorted(set(live) | set(main)):
        here, there = live.get(code), main.get(code)
        if here == there:
            # Artoo on PR 3059: before PR 3054 both V16_37 rows agreed while the glb on disk matched neither. Hashing every
            # hull is slow, so only the nightly and by-hand runs do it; the result is a diagnosis, never a patch.
            why = _files_differ(game, code, here) if check_files else ''
            if why:
                wrong_files += 1
                key.append([code, 'files', why])
                lines.append(f'{code} wrong files: both rows agree, the installed files do not match them; no patch, '
                             f'needs a PC look: {why}')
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
        elif there is not None:
            note = '; different glb, direction unknown: apply only if the installed build is the accepted one'
        try:
            publish_ship.manifest_patch(game, code, out / f'manifest_patch_{code}.json')
            # the row this patch replaces, so apply-patch refuses once main's row has moved on (Artoo on PR 3059)
            made = publish_ship.read_json(out / f'manifest_patch_{code}.json')
            made['main_row'] = there
            publish_ship.write_json(out / f'manifest_patch_{code}.json', made)
        except ValueError as exc:
            refused += 1
            lines.append(f'{code} refused: installed glb {_glb(here, code)}, {side}; no patch, needs a PC look: {exc}')
            continue
        patched += 1
        lines.append(f'{code} patch: installed glb {_glb(here, code)}, {side}{note}; manifest_patch_{code}.json')
    if lines:
        head = (f'MANIFEST DRIFT {len(lines)} rows: {patched} patched, {refused} refused, {main_only} main only, '
                f'{wrong_files} wrong files '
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
    argv = sys.argv[1:]
    check = '--check-files' in argv
    argv = [a for a in argv if a != '--check-files']
    if len(argv) not in (3, 4):
        sys.exit('usage: manifest_drift.py GAME MAIN_MANIFEST.json OUT_DIR [MAIN_SHA] [--check-files]')
    try:
        sys.exit(drift(*argv, check_files=check))
    except (OSError, ValueError, TypeError, KeyError, RuntimeError) as exc:
        sys.exit(f'MANIFEST DRIFT FAILED: {exc}')
