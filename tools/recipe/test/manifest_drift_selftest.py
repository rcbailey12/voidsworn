"""Issue 3056: manifest_drift.py against a stand-in installed game and a stand-in main manifest (no Godot, no Windows).

  python tools/recipe/test/manifest_drift_selftest.py
No drift reports NONE with key "none". A newer installed row (the PR 3054 case) gets a manifest_patch carrying main_row
that apply-patch puts into main's manifest, after which drift is NONE again; the same patch is refused once main's row has
moved on. Rows that agree while the installed glb differs are "wrong files" with --check-files only, never a patch. A hull new on the PC gets a patch; a row only main has is
listed with no patch; a row whose installed files do not match it (V16_37 on Nov 30) is refused with no patch and exit 0;
a row with the same glb but other fields changed carries the "check main is not the newer row" note. The drift key is
the same for the same drift and changes when the drift changes. An unreadable main manifest fails with exit 1.
Prints PASS lines and exits 0, or stops at the first failure.
"""
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
TOOL = HERE.parent / 'manifest_drift.py'
PUBLISH = HERE.parent / 'publish_ship.py'
passed = 0


def ok(what):
    global passed
    passed += 1
    print('PASS ' + what)


def run(tool, *args):
    r = subprocess.run([sys.executable, '-B', str(tool), *map(str, args)], capture_output=True, text=True,
                       cwd=str(tool.parent))
    return r.returncode, r.stdout + r.stderr


def put_ship(game, code, glb):
    """writes CODE's files under GAME/assets/ships/CODE and returns its manifest row"""
    folder = game / 'assets' / 'ships' / code
    folder.mkdir(parents=True, exist_ok=True)
    files = {}
    for name, data in ((f'{code}.glb', glb), (f'{code}_base.jpg', b'jpg ' + glb)):
        (folder / name).write_bytes(data)
        files[name] = dict(bytes=len(data), sha256=hashlib.sha256(data).hexdigest())
    return dict(files=files, hardpoints=dict(hp_w=2))


def write(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(data, indent=1) + '\n', encoding='utf-8', newline='\n')


def main():
    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)
        game = tmp / 'build' / 'godot'
        (game).mkdir(parents=True)
        (game / 'project.godot').write_text('', encoding='utf-8')
        a = put_ship(game, 'A1_11', b'glb A new')
        b = put_ship(game, 'B2_22', b'glb B')
        live = dict(version=3, ships=dict(A1_11=a, B2_22=b))
        write(game / 'assets' / 'ships' / 'manifest.json', live)
        main_path = tmp / 'main_manifest.json'

        # no drift
        write(main_path, live)
        code, log = run(TOOL, game, main_path, tmp / 'd0', 'abc123')
        assert code == 0 and 'MANIFEST DRIFT NONE' in log, log
        assert (tmp / 'd0' / 'drift_key.txt').read_text().strip() == 'none'
        assert not list((tmp / 'd0').glob('manifest_patch_*.json'))
        ok('no drift: NONE, key none, no patches')

        # main holds an older A1_11 row (the PR 3054 case): one patch, which apply-patch lands on main
        old = dict(a, files={k: dict(v, sha256='0' * 64) for k, v in a['files'].items()})
        write(main_path, dict(version=3, ships=dict(A1_11=old, B2_22=b)))
        code, log = run(TOOL, game, main_path, tmp / 'd1')
        assert code == 0 and 'MANIFEST DRIFT 1 rows: 1 patched, 0 refused, 0 main only, 0 wrong files' in log, log
        patch = tmp / 'd1' / 'manifest_patch_A1_11.json'
        assert json.loads(patch.read_text())['row'] == a and json.loads(patch.read_text())['main_row'] == old
        assert 'different glb, direction unknown' in log, log
        # main moved on after the report: the patch is refused and main's newer row stays (Artoo on PR 3059)
        newer = dict(old, hardpoints=dict(hp_w=9))
        write(main_path, dict(version=3, ships=dict(A1_11=newer, B2_22=b)))
        moved = main_path.read_bytes()
        code, log = run(PUBLISH, 'apply-patch', patch, main_path)
        assert code != 0 and 'main moved on' in log and main_path.read_bytes() == moved, log
        write(main_path, dict(version=3, ships=dict(A1_11=old, B2_22=b)))
        key1 = (tmp / 'd1' / 'drift_key.txt').read_text()
        code, log = run(TOOL, game, main_path, tmp / 'd1b')
        assert code == 0 and (tmp / 'd1b' / 'drift_key.txt').read_text() == key1, log
        code, log = run(PUBLISH, 'apply-patch', patch, main_path)
        assert code == 0, log
        code, log = run(TOOL, game, main_path, tmp / 'd1c')
        assert code == 0 and 'MANIFEST DRIFT NONE' in log, log
        ok('older row on main: one patch, same key on a rerun, NONE after apply-patch')

        # both rows agree but the installed glb is not the one they list (V16_37 before PR 3054): only --check-files sees it
        glb = game / 'assets' / 'ships' / 'B2_22' / 'B2_22.glb'
        glb.write_bytes(b'glb B swapped on disk')
        code, log = run(TOOL, game, main_path, tmp / 'd1d')
        assert code == 0 and 'MANIFEST DRIFT NONE' in log, log
        code, log = run(TOOL, game, main_path, tmp / 'd1e', '--check-files')
        assert code == 0 and '1 wrong files' in log and 'B2_22 wrong files' in log, log
        assert not list((tmp / 'd1e').glob('manifest_patch_*.json'))
        assert (tmp / 'd1e' / 'drift_key.txt').read_text().strip() != 'none'
        glb.write_bytes(b'glb B')
        code, log = run(TOOL, game, main_path, tmp / 'd1f', '--check-files')
        assert code == 0 and 'MANIFEST DRIFT NONE' in log, log
        ok('rows agree, installed glb differs: wrong files with --check-files only, no patch; NONE once fixed')

        # a hull new on the PC, a row only main has, and a same-glb row with another field changed
        c = put_ship(game, 'C3_33', b'glb C')
        live['ships']['C3_33'] = c
        write(game / 'assets' / 'ships' / 'manifest.json', live)
        b_main = dict(b, hardpoints=dict(hp_w=4))
        write(main_path, dict(version=3, ships=dict(A1_11=a, B2_22=b_main, Z9_99=dict(files={}))))
        code, log = run(TOOL, game, main_path, tmp / 'd2')
        assert code == 0 and 'MANIFEST DRIFT 3 rows: 2 patched, 0 refused, 1 main only, 0 wrong files' in log, log
        text = (tmp / 'd2' / 'drift.txt').read_text()
        assert 'C3_33 patch' in text and 'new on the PC' in text, text
        assert 'Z9_99 main only' in text and not (tmp / 'd2' / 'manifest_patch_Z9_99.json').exists(), text
        assert 'B2_22 patch' in text and 'check main is not the newer row' in text, text
        assert (tmp / 'd2' / 'drift_key.txt').read_text() != key1
        ok('new on the PC patched, main only listed, same glb flagged, key changes')

        # the installed row no longer matches its files (V16_37): refused, no patch, still exit 0
        (game / 'assets' / 'ships' / 'C3_33' / 'C3_33.glb').write_bytes(b'glb C rebuilt by hand')
        code, log = run(TOOL, game, main_path, tmp / 'd3')
        assert code == 0 and '1 refused' in log and 'C3_33 refused' in log, log
        assert not (tmp / 'd3' / 'manifest_patch_C3_33.json').exists()
        ok('row that does not match its files: refused, no patch, exit 0')

        # an unreadable main manifest is a failure, not a NONE
        main_path.write_text('{not json', encoding='utf-8')
        code, log = run(TOOL, game, main_path, tmp / 'd4')
        assert code == 1 and 'MANIFEST DRIFT FAILED' in log, log
        ok('unreadable main manifest: FAILED, exit 1')
    print(f'manifest_drift_selftest: {passed} passed')


if __name__ == '__main__':
    sys.exit(main())
