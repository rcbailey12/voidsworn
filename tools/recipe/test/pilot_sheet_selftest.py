"""Issue 2398: the ship exteriors pilot sheet (tools/recipe/pilot_sheet.py) on small dummy look bench runs.

  python tools/recipe/test/pilot_sheet_selftest.py

Builds two fake fleet runs (bench.json plus stamped stills at cameras 170 and 26) in TEMP, makes the sheets, and checks:
pages at most 720 px tall, camera 170 tiles pasted 1 to 1, every tile labelled with code, revision and stage, the
provenance strip clear of every tile, and a refusal (nothing written) for each broken input. Every file stays in TEMP.
"""
import json
from pathlib import Path
import shutil
import sys
import tempfile

sys.dont_write_bytecode = True
HERE = Path(__file__).resolve().parent
RECIPE = HERE.parent
sys.path.insert(0, str(RECIPE))
sys.path.insert(0, str(RECIPE.parent))
import pilot_sheet as PS  # noqa: E402
import picture_provenance as PP  # noqa: E402
from picture_provenance import open_picture, save_picture, verify  # noqa: E402
from PIL import Image  # noqa: E402

FAILS = []
HULLS = [('voidsworn|Frigate', 'S1_23'), ('voidsworn|Destroyer', 'S2_23'), ('voidsworn|Cruiser', 'S3_23'),
         ('chorus|Frigate', 'C1_23')]


def ok(cond, what):
    print(('ok   ' if cond else 'FAIL ') + what)
    if not cond:
        FAILS.append(what)


def full(c):
    """a fake 40 character commit from a short hex word"""
    return (c * 40)[:40]


def fake_run(root, name, colour, commit, v2=True, wounds=True, cams=(170, 26), stage='installed in game', skies=('deep',),
             new_codes=False, stamp_commit=None):
    """stills are stamped at stamp_commit (default: the run's own commit), as the bench stamps them from its checkout"""
    run = root / name
    PP.revision = lambda repo: dict(source_commit=full(stamp_commit or commit), source_dirty=False, source_diff_sha256='')
    stills = []
    for sky in skies:
        d = run / 'fleet' / sky
        for n, (what, code) in enumerate(HULLS):
            code = code.replace('_23', '_24') if new_codes else code
            for cam in cams:
                size = (400, 240) if cam == 170 else (640, 360)   # the real camera 26 cell is 1920x1080; small here
                im = Image.new('RGB', size, colour)
                im.paste((240, 240, 240), (size[0] // 2 - 20, size[1] // 2 - 8, size[0] // 2 + 20, size[1] // 2 + 8))
                fn = '%02d_%s.png' % (n, code) if cam == 170 else '%02d_%s__c%d.png' % (n, code, cam)
                save_picture(im, d / fn, stage)
                stills.append(dict(part='fleet' if cam == 170 else 'fleet_cam', cam=cam, sky=sky, file='fleet/%s/%s' % (sky, fn),
                                   code=code, what=what, length=10.0, step=0))
    rep = dict(commit=full(commit)[:8], stills=stills, warnings=[], parts={})
    if v2 is not None:
        rep['ship_look_v2'] = v2
    rep['wounds_v2'] = wounds
    run.mkdir(parents=True, exist_ok=True)
    (run / 'bench.json').write_text(json.dumps(rep), encoding='utf-8')
    (run / 'commit.txt').write_text(full(commit) + '\n', encoding='utf-8')
    return run


def overlap(a, b):
    return a[0] < b[2] and b[0] < a[2] and a[1] < b[3] and b[1] < a[3]


def main():
    tmp = Path(tempfile.mkdtemp(prefix='pilot-sheet-selftest-'))
    try:
        before = fake_run(tmp, 'before', (120, 60, 40), 'a')
        after = fake_run(tmp, 'after', (40, 90, 140), 'b', new_codes=True, stage='pre-merge capture')
        acc_row = next(ln.split('|')[1].strip() for ln in PS.FINDINGS.read_text(encoding='utf-8').splitlines()
                       if ln.startswith('| R'))
        out = tmp / 'sheets'
        rc = PS.main(['--before', str(before), '--after', str(after), '--out', str(out), '--before-rev', 'rev 0',
                      '--after-rev', 'rev 1', '--before-accepted', acc_row])
        ok(rc == 0, 'the sheet builds from two fleet runs at cameras 170 and 26')
        pages = sorted(out.glob('*/*.jpg'))
        names = sorted(p.name for p in pages)
        ok(names == ['chorus_c170_p1.jpg', 'chorus_c26_C1_24.jpg', 'voidsworn_c170_p1.jpg', 'voidsworn_c170_p2.jpg',
                     'voidsworn_c26_S1_24.jpg', 'voidsworn_c26_S2_24.jpg', 'voidsworn_c26_S3_24.jpg'],
           'camera 170 pages (two hulls a page) and one camera 26 page per hull class, per faction: %s' % names)
        ok(all(Image.open(p).height <= 720 for p in pages), 'every page is at most 720 px tall')
        for p in pages:
            try:
                verify(p)
                good = True
            except Exception as e:  # noqa: BLE001
                good = False
                print('     ', p.name, e)
            ok(good, '%s carries a valid provenance stamp' % p.name)
        idx = json.loads((out / 'voidsworn' / 'pages.json').read_text(encoding='utf-8'))
        tiles = [t for pg in idx['pages'] for t in pg['tiles']]
        ok(len(tiles) == 12, 'twelve Sunward tiles: three hulls, before and after, two cameras')
        ok(all(t['code'] in t['label'] and t['side'].upper() in t['label'] and 'stage: ' in t['label'] for t in tiles),
           'every tile label names its code, side and stage')
        ok(all(('rev 0 @aaaaaaaa' in t['label'] and 'stage: accepted (%s)' % acc_row in t['label']) if t['side'] == 'before'
               else ('rev 1 @bbbbbbbb' in t['label'] and 'stage: pre-merge capture' in t['label']) for t in tiles),
           'before tiles carry rev 0, its commit and "accepted" with its FINDINGS row; after tiles rev 1, its commit and '
           'the stage their stamps carry (pre-merge capture)')
        ok(any(t['code'] == 'S1_23' and t['side'] == 'before' for t in tiles) and
           any(t['code'] == 'S1_24' and t['side'] == 'after' for t in tiles),
           'a rebuilt hull with a new code is paired with the old one by its class')
        c170 = [t for t in tiles if t['cam'] == 170]
        ok(all(t['size'] == [400, 240] and not t['scaled'] for t in c170), 'camera 170 tiles are true pixel size, never scaled')
        page = open_picture(out / 'voidsworn' / 'voidsworn_c170_p1.jpg').convert('RGB')
        t = next(t for t in c170 if t['side'] == 'after')
        x0, y0 = t['box'][0], t['box'][1]
        px = page.getpixel((x0 + 30, y0 + 30))
        ctr = page.getpixel((x0 + 200, y0 + 120))
        ok(all(abs(a - b) < 12 for a, b in zip(px, (40, 90, 140))) and min(ctr) > 200,
           'the camera 170 tile sits 1 to 1 at its box (background and centre mark where the source has them)')
        for pg in idx['pages']:
            rec = verify(out / 'voidsworn' / pg['page'])
            ok(not any(overlap(rec['stamp_box'], tt['box']) for tt in pg['tiles']),
               '%s: the provenance strip covers no tile' % pg['page'])
        c26 = [t for t in tiles if t['cam'] == 26]
        ok(all(t['size'][1] <= 360 for t in c26), 'camera 26 tiles are never scaled up')

        def refused(what, b, a, *extra):
            o = tmp / ('ref_' + what.replace(' ', '_')[:30])
            try:
                rc = PS.main(['--before', str(b), '--after', str(a), '--out', str(o), *extra])
            except SystemExit as e:          # argparse turns an unknown option away before anything runs
                rc = 1 if e.code else 0
            ok(rc == 1 and not o.exists(), 'refuses, writing nothing: ' + what)

        refused('V2 ship look off', fake_run(tmp, 'v2off', (9, 9, 9), 'c', v2=False), after)
        refused('a run that does not record the V2 look', fake_run(tmp, 'v2none', (9, 9, 9), 'd', v2=None), after)
        refused('Wounds V2 off', before, fake_run(tmp, 'woff', (9, 9, 9), 'e', wounds=False))
        refused('no camera 26 stills', fake_run(tmp, 'no26', (9, 9, 9), 'f', cams=(170,)), after)
        refused('a cloud direction check still', before,
                fake_run(tmp, 'cloud', (9, 9, 9), '12', stage='cloud direction check'))
        refused('a validly stamped still from another commit (an old still copied into a newer run)', before,
                fake_run(tmp, 'oldstill', (9, 9, 9), '34', stamp_commit='a'))
        refused('a paint proof stamp passed off as a bench capture', before,
                fake_run(tmp, 'paintproof', (9, 9, 9), '56', stage='paint proof'))
        refused('"accepted" with no FINDINGS row', before, after, '--before-accepted', 'R999999')
        refused('"accepted" on pre-merge stills', before, after, '--after-accepted', acc_row)
        bad = fake_run(tmp, 'unstamped', (9, 9, 9), '23')
        for p in (bad / 'fleet' / 'deep').glob('*.json'):
            p.unlink()
        refused('an unstamped still', before, bad)
        refused('a stage typed by hand is not an option', before, after, '--after-stage', 'accepted')
        refused('an unknown faction', before, after, '--faction', 'navy')
        refused('a sky the after run lacks', before, after, '--sky', 'storm')
        refused('not a bench run', tmp / 'nowhere', after)
        o = tmp / 'one'
        rc = PS.main(['--before', str(before), '--after', str(after), '--out', str(o), '--faction', 'chorus'])
        ok(rc == 0 and sorted(p.name for p in o.iterdir()) == ['chorus'], '--faction makes only that faction\'s sheet')
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    print('pilot sheet selftest: %s' % ('FAILED %d' % len(FAILS) if FAILS else 'PASS'))
    return 1 if FAILS else 0


if __name__ == '__main__':
    sys.exit(main())
