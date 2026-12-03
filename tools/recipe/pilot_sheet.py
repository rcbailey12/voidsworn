"""Ship exteriors Wave 0 pilot sheet (issue 2398, plan contrib/opus/plans/ship_exteriors_plan.md Wave 0 item 3).

One comparison sheet per faction from two look bench fleet runs (before and after), both taken with
`--part fleet --fleet-cams 170,26` and the V2 ship look on. The look bench already takes the stills and stamps them; this is
only the glue: it pairs each hull class across the two runs, lays them out and labels every tile with its code name,
revision and stage. The double-click wrapper on the PC is tools/recipe/pilot_sheet.bat.

usage: python tools/recipe/pilot_sheet.py --before RUN --after RUN --out DIR [--faction voidsworn ...] [--sky frontier]
                                          [--before-rev TEXT] [--after-rev TEXT] [--before-accepted RNNN] [--after-accepted RNNN]
  RUN        a look bench run folder (bench.json and fleet/<sky>/ inside; tools/pc/jobs/look_bench.bat runs\\<commit>)
  --faction  one faction id per flag (voidsworn, corsair, ithar, deathless, chorus, hegemony); default every faction
  --sky      which bench sky to use (default: the first sky in the after run)
  --*-rev    the revision label shown before the commit, for example "rev 0" or "r3 bake 2" (default: none)
  --*-accepted  the FINDINGS row (R number) where Ryan accepted that side's look; only then is its stage "accepted"
The stage on every tile comes from the stills' own provenance stamps (a bench still is "installed" on main or "pre-merge
capture" on a job branch), never from the caller, and every stamp must name the commit its bench.json says it ran
(Artoo on PR 2400: an old still copied into a newer run, or a stage typed by hand, must not get a newer or stronger label).

Writes into DIR/<faction>/:
  <faction>_c170_p<N>.jpg   camera 170 (the battle camera), before and after side by side at true pixel size, never scaled
  <faction>_c26_<code>.jpg  camera 26 (the closest), one page per hull class, before and after, scaled down only to fit
  pages.json                every page and every tile with its label, source file and size
Every page is at most 720 px tall (AGENTS.md) and carries the provenance strip of the stills it was built from.
Exit 0 with "pilot sheet written: N pages in DIR", or exit 1 with "pilot sheet REFUSED: <why>" and nothing written.
"""
import argparse
import json
from pathlib import Path
import re
import sys

sys.dont_write_bytecode = True
HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))

HEIGHT = 720              # AGENTS.md: pictures for Ryan are no taller than 720 px
HEADER = 34
LABEL = 22
LABEL2 = 40               # the two-line label over a camera 170 tile (400 px wide)
GAP = 6
STAGES = ('sheet built', 'paint proof', 'installed', 'accepted')   # the four stages the ship exteriors plan keeps apart
STAMP_STAGE = {'installed in game': 'installed', 'pre-merge capture': 'pre-merge capture'}   # what a bench still can be
RULINGS = HERE.parents[1] / 'contrib' / 'opus' / 'findings'
FACTIONS = {'voidsworn': 'Sunward Crusade', 'corsair': 'Ashfall Hullbreakers', 'ithar': 'Glasswrights',
            'deathless': 'Eclipse', 'chorus': 'Chorus', 'hegemony': 'Meridian Directorate'}
BG = (14, 15, 18)
FG = (225, 228, 232)
BEFORE_BAND = (60, 44, 24)
AFTER_BAND = (24, 52, 40)


class Refused(Exception):
    pass


def load_run(run, side):
    run = Path(run)
    bj = run / 'bench.json'
    if not bj.is_file():
        raise Refused(f'{side} run {run} has no bench.json: not a look bench run folder')
    try:
        rep = json.loads(bj.read_text(encoding='utf-8'))
    except ValueError as e:
        raise Refused(f'{side} run {bj} is not valid JSON ({e})') from None
    v2 = rep.get('ship_look_v2')
    if v2 is None:
        raise Refused(f'{side} run {run.name} does not record the ship look (bench.json has no ship_look_v2): '
                      f'rerun it with the current look bench (LB_TOOL_REF origin/main)')
    if v2 is not True:
        raise Refused(f'{side} run {run.name} was taken with the V2 ship look off (VS_SHIP_LOOK_V2=0); the pilot needs it on')
    if rep.get('wounds_v2') is False:
        raise Refused(f'{side} run {run.name} was taken with Wounds V2 off (VS_WOUNDS_V2=0); the pilot needs it on')
    stills = {}
    for s in rep.get('stills', []):
        if s.get('part') not in ('fleet', 'fleet_cam'):
            continue
        cam = int(s.get('cam', 170))
        if cam not in (170, 26):
            continue
        stills[(str(s.get('sky', '')), str(s.get('what', '')), cam)] = s
    if not any(k[2] == 26 for k in stills):
        raise Refused(f'{side} run {run.name} has no camera 26 fleet stills: run the bench with --part fleet --fleet-cams 170,26')
    if not any(k[2] == 170 for k in stills):
        raise Refused(f'{side} run {run.name} has no camera 170 fleet stills: run the bench with --part fleet --fleet-cams 170,26')
    full = str(rep.get('commit', '')).strip().lower()
    cf = run / 'commit.txt'                # look_bench.bat writes the full commit beside bench.json
    if cf.is_file():
        txt = cf.read_text(encoding='utf-8', errors='replace').strip().lower()
        if full and not txt.startswith(full):
            raise Refused(f'{side} run {run.name}: bench.json commit {full} does not match commit.txt {txt[:12]}')
        full = txt or full
    if len(full) < 7 or any(c not in '0123456789abcdef' for c in full):
        raise Refused(f'{side} run {run.name} does not record which commit it benched (bench.json commit {full!r})')
    return dict(dir=run, rep=rep, stills=stills, full=full, commit=full[:8])


def accepted_row(rnum, side):
    """'accepted' needs a FINDINGS row: the R number must exist there, so a typed word alone never raises the stage"""
    if not rnum:
        return ''
    r = rnum.strip().upper()
    if not re.fullmatch(r'R[1-9][0-9]*', r):
        raise Refused(f'--{side}-accepted takes a FINDINGS row like R480, not {rnum!r}')
    file = RULINGS / (r + '.md')
    try:
        row = file.read_text(encoding='utf-8').removesuffix('\n')
    except OSError:
        raise Refused(f'--{side}-accepted {r}: cannot read {file} to check the acceptance row') from None
    if not re.fullmatch(r'\|[ \t]*' + r + r'[ \t]*\|.+\|[ \t]*', row):
        raise Refused(f'--{side}-accepted {r}: no matching ruling row in {file}')
    return r


def label(side, run, rev, stage, code, cam):
    who = ('%s @%s' % (rev, run['commit'])) if rev else '@' + run['commit']
    view = 'cam 170, true pixels' if cam == 170 else 'cam 26'
    return '%s  %s  %s\nstage: %s  |  %s' % (code, side.upper(), who, stage, view)


def font(size):
    from PIL import ImageFont
    for name in ('DejaVuSans.ttf', 'arial.ttf'):
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            pass
    try:
        return ImageFont.load_default(size=size)
    except TypeError:
        return ImageFont.load_default()


def footer_height(width, n_sources):
    """the height picture_provenance's strip takes at the bottom left: kept clear so it never covers a tile"""
    scale = 2 if width >= 1000 else 1
    lines = 2 + max(1, n_sources)         # picture name, one line per source revision and stage, the sheet's own stage
    return (lines * 13 + 10) * scale + 4


def build(before, after, out, factions=None, sky=None, before_rev='', after_rev='', before_accepted='',
          after_accepted=''):
    from PIL import Image, ImageDraw
    from picture_provenance import Review
    acc = {'before': accepted_row(before_accepted, 'before'), 'after': accepted_row(after_accepted, 'after')}
    b = load_run(before, 'before')
    a = load_run(after, 'after')
    seen = {'before': set(), 'after': set()}      # the stamp stages each side's stills carry
    skies = []
    for k in a['stills']:
        if k[0] not in skies:
            skies.append(k[0])
    sky = sky or skies[0]
    if sky not in skies:
        raise Refused(f'the after run has no sky {sky!r}; it has: {", ".join(skies)}')
    want = list(factions or FACTIONS)
    bad = [f for f in want if f not in FACTIONS]
    if bad:
        raise Refused(f'unknown faction {", ".join(bad)}; use one of: {", ".join(FACTIONS)}')
    review = Review('installed in game')
    F, FB = font(15), font(19)

    def tile(run, s, side):
        p = run['dir'] / s['file']
        if not p.is_file():
            raise Refused(f'{side} still {p} is listed in bench.json but missing')
        try:
            im = review.open(p).convert('RGB')
        except (ValueError, OSError, KeyError) as e:
            raise Refused(f'{side} still {p.name} has no valid provenance stamp ({e}); rerun the bench, do not relabel') from None
        recs = review.take_sources()
        srcs = [src for r in recs for src in [r, *r.get('sources', [])]]
        if any(src['stage'] == 'cloud direction check' for src in srcs):
            raise Refused(f'{side} still {p.name} is a cloud direction check (software renderer), not a PC capture')
        wrong = sorted({src['source_commit'][:12] for src in srcs if not src['source_commit'].lower().startswith(run['full'])})
        if wrong:
            raise Refused(f'{side} still {p.name} was rendered at {", ".join(wrong)}, not at {run["commit"]} that its '
                          f'bench.json claims: an old still in a newer run; rerun the bench, do not relabel')
        for src in srcs:
            if src['stage'] not in STAMP_STAGE:
                raise Refused(f'{side} still {p.name} is stamped {src["stage"]!r}, not a game capture')
            seen[side].add(STAMP_STAGE[src['stage']])
        return im, p, recs

    def stage_of(side):
        if len(seen[side]) != 1:
            raise Refused(f'the {side} stills mix stamp stages ({", ".join(sorted(seen[side]))}): bench one revision per run')
        st = next(iter(seen[side]))
        if acc[side]:
            if st != 'installed':
                raise Refused(f'--{side}-accepted {acc[side]}: the {side} stills are a {st}, not installed on main')
            return 'accepted (%s)' % acc[side]
        return st

    plan = []          # (faction, what, before c170, after c170, before c26, after c26)
    for fac in want:
        whats = []
        for (sk, what, cam) in a['stills']:
            if sk == sky and cam == 170 and what.split('|')[0] == fac and what not in whats:
                whats.append(what)
        for what in whats:
            row = [a['stills'].get((sky, what, c)) for c in (170, 26)]
            prev = [b['stills'].get((sky, what, c)) for c in (170, 26)]
            if row[1] is None:
                raise Refused(f'the after run has no camera 26 still of {what} on {sky}')
            if prev[0] is None or prev[1] is None:
                raise Refused(f'the before run has no camera 170 and 26 stills of {what} on {sky}: bench both runs the same way')
            plan.append((fac, what, prev[0], row[0], prev[1], row[1]))
    if not plan:
        raise Refused(f'no hulls of {", ".join(want)} in the after run on {sky}')

    pages = []         # (path, image, sources, tiles)
    for fac in want:
        rows = [r for r in plan if r[0] == fac]
        if not rows:
            continue
        name = FACTIONS[fac]
        d = Path(out) / fac
        # camera 170: two ships a row, before and after at true pixel size
        cells = [(tile(b, r[2], 'before'), tile(a, r[3], 'after'), r) for r in rows]
        cw = max(max(x[0][0].width, x[1][0].width) for x in cells)
        ch = max(max(x[0][0].height, x[1][0].height) for x in cells)
        pair_w = 2 * cw + GAP
        per_row = 2 if len(cells) > 1 else 1
        W = per_row * pair_w + (per_row - 1) * 3 * GAP
        foot = footer_height(W, 2)
        rows_fit = (HEIGHT - HEADER - foot) // (LABEL2 + ch + GAP)
        if rows_fit < 1:
            raise Refused(f'a camera 170 still of {ch} px does not fit a {HEIGHT} px page')
        per_page = rows_fit * per_row
        chunks = [cells[i:i + per_page] for i in range(0, len(cells), per_page)]
        for pn, chunk in enumerate(chunks, 1):
            n_rows = (len(chunk) + per_row - 1) // per_row
            H = HEADER + n_rows * (LABEL2 + ch + GAP) + foot
            sheet = Image.new('RGB', (W, H), BG)
            dr = ImageDraw.Draw(sheet)
            dr.text((8, 7), '%s pilot  |  camera 170, true pixel size  |  %s sky  |  before %s  vs  after %s  |  page %d of %d' % (
                name, sky, b['commit'], a['commit'], pn, len(chunks)), fill=FG, font=FB)
            tiles = []
            src = [rec for (_, _, rb), (_, _, ra), _ in chunk for rec in rb + ra]
            for i, ((ib, pb, _), (ia, pa, _), r) in enumerate(chunk):
                x0 = (i % per_row) * (pair_w + 3 * GAP)
                y = HEADER + (i // per_row) * (LABEL2 + ch + GAP)
                for side, im, p, s, rev, x, band in (
                        ('before', ib, pb, r[2], before_rev, x0, BEFORE_BAND),
                        ('after', ia, pa, r[3], after_rev, x0 + cw + GAP, AFTER_BAND)):
                    stage = stage_of(side)
                    text = label(side, b if side == 'before' else a, rev, stage, s.get('code', '?'), 170)
                    dr.rectangle((x, y, x + cw - 1, y + LABEL2 - 2), fill=band)
                    dr.multiline_text((x + 4, y + 1), text, fill=FG, font=F, spacing=2)
                    sheet.paste(im, (x, y + LABEL2))          # never resized: camera 170 stays 1 to 1
                    tiles.append(dict(label=text.replace('\n', '  |  '), side=side, cam=170, code=s.get('code', '?'), what=r[1], file=str(p),
                                      box=[x, y + LABEL2, x + im.width, y + LABEL2 + im.height], size=list(im.size),
                                      scaled=False))
            pages.append((d / ('%s_c170_p%d.jpg' % (fac, pn)), sheet, src, tiles))
        # camera 26: one page per hull class, before and after, scaled down only
        for r in rows:
            (ib, pb, rb), (ia, pa, ra) = tile(b, r[4], 'before'), tile(a, r[5], 'after')
            src = rb + ra
            tw = max(ib.width, ia.width)
            th = max(ib.height, ia.height)
            W = 2 * min(tw, 960) + GAP
            foot = footer_height(W, len(src))
            avail = HEIGHT - HEADER - LABEL - foot
            s = min(1.0, (W - GAP) / 2 / tw, avail / th)
            sw, sh = max(1, int(tw * s)), max(1, int(th * s))
            W = 2 * sw + GAP
            H = HEADER + LABEL + sh + foot
            sheet = Image.new('RGB', (W, H), BG)
            dr = ImageDraw.Draw(sheet)
            code_a = r[5].get('code', '?')
            dr.text((8, 7), '%s pilot  |  %s  |  camera 26 (closest)  |  %s sky' % (name, r[1].split('|')[-1], sky),
                    fill=FG, font=FB)
            tiles = []
            for side, im, p, st, rev, x, band in (
                    ('before', ib, pb, r[4], before_rev, 0, BEFORE_BAND),
                    ('after', ia, pa, r[5], after_rev, sw + GAP, AFTER_BAND)):
                stage = stage_of(side)
                text = label(side, b if side == 'before' else a, rev, stage, st.get('code', '?'), 26).replace('\n', '  |  ')
                if s < 1.0:
                    text += '  (shown at %d%%)' % round(s * 100)
                small = im if s >= 1.0 else im.resize((max(1, int(im.width * s)), max(1, int(im.height * s))), Image.LANCZOS)
                dr.rectangle((x, HEADER, x + sw - 1, HEADER + LABEL - 2), fill=band)
                dr.text((x + 4, HEADER + 2), text[:110], fill=FG, font=F)
                sheet.paste(small, (x, HEADER + LABEL))
                tiles.append(dict(label=text, side=side, cam=26, code=st.get('code', '?'), what=r[1], file=str(p),
                                  box=[x, HEADER + LABEL, x + small.width, HEADER + LABEL + small.height],
                                  size=list(small.size), scaled=s < 1.0))
            pages.append((d / ('%s_c26_%s.jpg' % (fac, code_a)), sheet, src, tiles))

    for path, im, src, tiles in pages:
        if im.height > HEIGHT:
            raise Refused(f'{path.name} would be {im.height} px tall, over {HEIGHT}')
    index = {}
    for path, im, src, tiles in pages:
        review.save(im, path, sources=src, quality=92)
        index.setdefault(path.parent.name, []).append(dict(page=path.name, size=list(im.size), tiles=tiles))
    for fac, entries in index.items():
        (Path(out) / fac / 'pages.json').write_text(json.dumps(dict(
            faction=fac, name=FACTIONS[fac], sky=sky, before=dict(run=str(b['dir']), commit=b['commit'], rev=before_rev,
                                                                  stage=stage_of('before')),
            after=dict(run=str(a['dir']), commit=a['commit'], rev=after_rev, stage=stage_of('after')), pages=entries),
            indent=1) + '\n', encoding='utf-8')
    return [p for p, *_ in pages]


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument('--before', required=True)
    ap.add_argument('--after', required=True)
    ap.add_argument('--out', required=True)
    ap.add_argument('--faction', action='append')
    ap.add_argument('--sky')
    ap.add_argument('--before-rev', default='')
    ap.add_argument('--after-rev', default='')
    ap.add_argument('--before-accepted', default='')
    ap.add_argument('--after-accepted', default='')
    a = ap.parse_args(argv)
    try:
        pages = build(a.before, a.after, a.out, a.faction, a.sky, a.before_rev, a.after_rev, a.before_accepted,
                      a.after_accepted)
    except Refused as e:
        print('pilot sheet REFUSED: %s' % e)
        return 1
    print('pilot sheet written: %d pages in %s' % (len(pages), a.out))
    return 0


if __name__ == '__main__':
    sys.exit(main())
