"""Where Ryan Plays (issue 4387): the gate before the GPU, and the review packet after it.

  python where_ryan_plays_sheets.py gate  --commit SHA
  python where_ryan_plays_sheets.py build --raw DIR --out DIR --commit SHA --ffmpeg FFMPEG.EXE
  python where_ryan_plays_sheets.py check --out DIR
  python where_ryan_plays_sheets.py selftest

gate   Refuses unless SHA is a full commit, PC_REAL_PROFILE is unset, gpu_go.txt clears the GPU, All checks is green at SHA
       and a review passed at SHA. Standard library only, so the installed tools copy can run it before any checkout.
build  Turns the raw folder of godot/bench/where_ryan_plays.gd and look_bench.tscn into DIR/desk:
         sheets/   contact sheets, 1280 wide and never over 720 tall, the code name on every picture
         crops/    the same pictures at full size, pixels untouched, with the label below them
         clips/    one mp4 per clip
         packet.json  every file with its size and hash, and what each shot group is missing
       DIR is the job's own output folder. Downloads/voidsworn_test/desk is refused: the Desk thread links to a packet, a
       job never writes there. A group that failed is named in the packet and the rest are still built.
check  Checks a finished packet again: sheet sizes, hashes and picture stamps.
Exit 0 complete, 1 something is missing, 2 refused, 3 a contact sheet is over the height limit.
"""
import argparse
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True
REPO = 'rcbailey12/voidsworn'
OWNER = REPO.split('/')[0]
FULL_SHA = re.compile(r'[0-9a-f]{40}')
SHEET_W, SHEET_MAX_H = 1280, 720
BG, FG, DIM = (14, 15, 18), (225, 228, 232), (150, 155, 162)
HEAD, LABEL, GAP = 40, 24, 8


class Refused(Exception):
    """Nothing was done, and nothing should be. Exit 2."""


class TooTall(Exception):
    """A contact sheet breaks the 720 px rule. Exit 3."""


# ---------------------------------------------------------------- the gate

def local_refusal(sha, env):
    """The reasons that need no network. '' when there is none."""
    if not FULL_SHA.fullmatch(sha or ''):
        return 'pass the full 40-character commit, got %r' % (sha or '')
    if env.get('PC_REAL_PROFILE'):
        return 'PC_REAL_PROFILE is set: a capture never runs on the real game profile'
    go = Path(env.get('USERPROFILE') or env.get('HOME') or '') / 'Downloads/voidsworn_test/gpu_go.txt'
    try:
        first = (go.read_text(encoding='utf-8-sig').splitlines() or [''])[0].strip()
    except OSError:
        return 'no gpu_go.txt: wait for the Board to clear the GPU'
    # The same line tools/pc/capture_preflight.ps1 -Gpu accepts.
    if not re.fullmatch(r'GPU cleared(?:\s*:.*)?', first, re.IGNORECASE):
        return 'gpu_go.txt does not clear the GPU'
    return ''


VERDICT = re.compile(r"(Neon|Board|Codex|Opus|Astra|Artoo)(?:['’]s)?\s+\(?(?:blind |technical )?review\)?(?:\s+R\d+)?\s*:\s*(.+)", re.I)
PASSING = re.compile(r'(?:CODE PASS|PASS|MERGE|APPROVED?)(?=\s*(?:$|at\b|on\b|[(.,:;]))', re.I)


def standing_verdicts(sha, comments, reviews):
    """{reviewer: 'pass' or 'block'} at this commit. Each reviewer's newest word wins.

    A pass counts only when its first line names this commit. A FIX FIRST with no commit counts against every head until
    that reviewer passes this one. Only the owner's account speaks for a reviewer (every seat posts through it)."""
    standing = {}
    for note in comments:
        if (note.get('user') or {}).get('login') != OWNER:
            continue
        line = re.sub(r'[*`]', '', ((note.get('body') or '').strip().splitlines() or [''])[0])
        match = VERDICT.match(line)
        if not match:
            continue
        reviewer, words = match[1].title(), match[2].strip()
        named = re.findall(r'\b[0-9a-f]{40}\b', line.lower())
        if named and sha not in named:
            continue
        if 'FIX FIRST' in words.upper():
            standing[reviewer] = 'block'
        elif named and PASSING.match(words):
            standing[reviewer] = 'pass'
    for review in reviews:
        if (review.get('user') or {}).get('login') != OWNER:
            continue
        if review.get('state') == 'CHANGES_REQUESTED':
            standing['GitHub review'] = 'block'
        elif review.get('state') == 'APPROVED' and review.get('commit_id') == sha:
            standing['GitHub review'] = 'pass'
        elif review.get('state') in ('APPROVED', 'DISMISSED'):
            standing.pop('GitHub review', None)
    return standing


def judge(sha, api):
    """Reads GitHub through api(route) and returns the passed gate, or raises Refused. Anything unexpected refuses."""
    pulls = [p for p in api(f'repos/{REPO}/commits/{sha}/pulls?per_page=100')
             if p['head']['sha'] == sha and p['base']['ref'] == 'main']
    if not pulls:
        raise Refused('no pull request into main has %s as its head (after a merge, pass the PR head, not the merge commit)' % sha)
    runs = api(f'repos/{REPO}/actions/workflows/checks.yml/runs?head_sha={sha}&per_page=1')['workflow_runs']
    run = runs[0] if runs else {}
    if run.get('head_sha') != sha or run.get('status') != 'completed' or run.get('conclusion') != 'success':
        raise Refused('All checks is not green at %s (%s, %s)' % (sha, run.get('status', 'no run'), run.get('conclusion', '-')))
    jobs = api(f"repos/{REPO}/actions/runs/{run['id']}/attempts/{run['run_attempt']}/jobs?per_page=100", 'jobs')
    if not any(j['name'] == 'All checks' and j['head_sha'] == sha and j['status'] == 'completed'
               and j['conclusion'] == 'success' for j in jobs):
        raise Refused('the checks run at %s has no green All checks job' % sha)
    for pull in pulls:
        number = pull['number']
        standing = standing_verdicts(sha, api(f'repos/{REPO}/issues/{number}/comments?per_page=100', 'list'),
                                     api(f'repos/{REPO}/pulls/{number}/reviews?per_page=100', 'list'))
        blocked = sorted(k for k, v in standing.items() if v == 'block')
        if blocked:
            raise Refused('PR %d is held at %s by: %s' % (number, sha, ', '.join(blocked)))
        passed = sorted(k for k, v in standing.items() if v == 'pass')
        if passed:
            return {'pr': number, 'commit': sha, 'passed_by': passed, 'checks_run': run['id']}
    raise Refused('no review has passed at %s' % sha)


def gh_api(route, pages=None):
    """gh api, REST GET only. pages: 'list' or a key joins every page's rows."""
    exe = shutil.which('gh') or next((str(p) for p in (
        Path(os.environ.get('ProgramFiles', '')) / 'GitHub CLI/gh.exe',
        Path(os.environ.get('LOCALAPPDATA', '')) / 'Programs/GitHub CLI/gh.exe') if p.is_file()), None)
    if not exe:
        raise Refused('GitHub CLI gh is missing, so the review and checks cannot be read')
    args = [exe, 'api', '--hostname', 'github.com', '--method', 'GET', route] + (['--paginate', '--slurp'] if pages else [])
    try:
        got = subprocess.run(args, capture_output=True, text=True, encoding='utf-8', timeout=60)
    except (OSError, subprocess.TimeoutExpired) as exc:
        raise Refused('gh could not read %s: %s' % (route, exc))
    if got.returncode:
        raise Refused('gh could not read %s: %s' % (route, got.stderr.strip()[:200]))
    data = json.loads(got.stdout)
    return data if not pages else [row for page in data for row in (page if pages == 'list' else page[pages])]


def gate(sha, env=os.environ, api=gh_api):
    why = local_refusal(sha, env)
    if why:
        raise Refused(why)
    try:
        return judge(sha, api)
    except (KeyError, TypeError, IndexError, ValueError) as exc:
        raise Refused('GitHub gave an answer this gate does not understand (%s: %s)' % (type(exc).__name__, exc))


# ---------------------------------------------------------------- where the packet may go

def is_desk(path):
    """True for the shared Desk folder or anything in it, also through a link or an odd spelling."""
    text = str(path)
    for form in (text, os.path.abspath(text), os.path.realpath(text)):
        if '/voidsworn_test/desk/' in '/' + form.replace('\\', '/').lower().strip('/') + '/':
            return True
    return False


def packet_folder(out):
    if is_desk(out) or is_desk(Path(out) / 'desk'):
        raise Refused('the packet stays in the job folder, never in Downloads/voidsworn_test/desk: ' + str(out))
    desk = Path(out) / 'desk'
    if desk.exists() and any(desk.iterdir()):
        raise Refused('%s already holds a packet: every run gets its own folder' % desk)
    return desk


# ---------------------------------------------------------------- pictures

def picture_tools():
    here = Path(__file__).resolve()
    tools = next((p / 'tools' for p in here.parents if (p / 'tools/picture_provenance.py').is_file()), None)
    if tools is None:
        raise Refused('build needs the checkout copy of this script: no tools/picture_provenance.py above ' + str(here))
    if str(tools) not in sys.path:
        sys.path.insert(0, str(tools))
    import picture_provenance
    return picture_provenance


def font(size):
    from PIL import ImageFont
    try:
        return ImageFont.load_default(size=size)
    except TypeError:
        return ImageFont.load_default()


def fault(image):
    """'' for a real picture. Blank means the whole frame is one flat level, as an unrendered viewport is."""
    small = image.convert('RGB').resize((64, 36))
    low, high = zip(*small.getextrema())
    return 'is blank' if max(high) - min(low) <= 3 else ''


def fit(size, box):
    scale = min(box[0] / size[0], box[1] / size[1], 1.0)   # never enlarge: a sheet must not invent pixels
    return max(1, round(size[0] * scale)), max(1, round(size[1] * scale))


def grid(shots, columns, room):
    """[(shot, x, y, w, h)] for equal cells that fit in room (width, height), labels included, and the height used."""
    rows = -(-len(shots) // columns)
    cell = ((room[0] - GAP * (columns + 1)) // columns, (room[1] - rows * (LABEL + GAP)) // rows)
    placed, y = [], 0
    for row in range(rows):
        line = shots[row * columns:(row + 1) * columns]
        sizes = [fit(s['image'].size, cell) for s in line]
        for col, (shot, (w, h)) in enumerate(zip(line, sizes)):
            placed.append((shot, GAP + col * (cell[0] + GAP), y, w, h))
        y += max(h for _, h in sizes) + LABEL + GAP
    return placed, y


def beside(shots, room):
    """One ship: its closest view large on the left, the others stacked at the right, camera 170 at true pixel size."""
    side = min(420, room[0] // 3)
    big = fit(shots[0]['image'].size, (room[0] - side - GAP * 3, room[1] - LABEL - GAP))
    placed, y = [(shots[0], GAP, 0, *big)], 0
    each = (room[1] - (LABEL + GAP) * (len(shots) - 1)) // max(1, len(shots) - 1)
    for shot in shots[1:]:
        w, h = fit(shot['image'].size, (side, each))
        placed.append((shot, GAP * 2 + big[0], y, w, h))
        y += h + LABEL + GAP
    return placed, max(y, big[1] + LABEL + GAP)


class Packet:
    def __init__(self, raw, desk, commit, plan, ffmpeg):
        self.tools = picture_tools()
        self.raw, self.desk, self.commit, self.plan, self.ffmpeg = Path(raw), Path(desk), commit, plan, ffmpeg
        self.stage = 'installed in game'   # picture_provenance turns this into pre-merge when any source is
        self.files, self.groups = [], {}

    # -- reading

    def open(self, path, size=None):
        """A capture with the pixels under its stamp put back and any footer cut off, plus its provenance record."""
        record = self.tools.verify(path)
        wrong = {s['source_commit'] for s in record['sources']} - {self.commit}
        if wrong:
            raise ValueError('%s was drawn from %s, not %s' % (path.name, ', '.join(sorted(wrong)), self.commit))
        image = self.tools.open_picture(path, required=True).convert('RGB')
        if size:
            if image.width != size[0] or image.height < size[1]:
                raise ValueError('%s is %dx%d, not %dx%d' % (path.name, *image.size, *size))
            image = image.crop((0, 0, *size))
        why = fault(image)
        if why:
            raise ValueError('%s %s' % (path.name, why))
        return image, record

    def footer_height(self, name, records, width):
        """How tall save_picture will make this picture's stamp, so it lands under the pixels and not on them."""
        stage = self.stage
        sources = [s for r in records for s in r['sources']]
        if any(s['stage'] == self.tools.PRE_MERGE_STAGE for s in sources):
            stage = self.tools.PRE_MERGE_STAGE
            sources = [dict(s, stage=stage) for s in sources]
        draft = {'picture_name': name, 'stage': stage, 'sources': sources, 'date': '2026-01-01T00:00:00Z'}
        return self.tools.strip_for(draft, (width, 1 << 20)).height

    # -- writing

    def keep(self, kind, path, group, codes, **facts):
        data = path.read_bytes()
        row = {'path': path.relative_to(self.desk).as_posix(), 'kind': kind, 'group': group, 'codes': codes,
               'bytes': len(data), 'sha256': hashlib.sha256(data).hexdigest(), **facts}
        self.files.append(row)
        return row

    def sheet(self, group, name, title, shots, layout):
        from PIL import Image, ImageDraw
        path = self.desk / 'sheets' / (name + '.png')
        records = [s['record'] for s in shots]
        foot = self.footer_height(path.name, records, SHEET_W)
        placed, used = layout(shots, (SHEET_W, self.plan['sheet']['max_height'] - HEAD - foot))
        canvas = Image.new('RGB', (SHEET_W, HEAD + used + foot), BG)
        draw = ImageDraw.Draw(canvas)
        draw.text((GAP, 9), title, font=font(20), fill=FG)
        for shot, x, y, w, h in placed:
            image = shot['image'] if (w, h) == shot['image'].size else shot['image'].resize((w, h), Image.Resampling.LANCZOS)
            canvas.paste(image, (x, HEAD + y))
            draw.text((x, HEAD + y + h + 3), '%s   %s' % (shot['code'], shot['label']), font=font(15), fill=FG)
        self.tools.save_picture(canvas, path, self.stage, sources=records)
        width, height = check_sheet(path)
        return self.keep('sheet', path, group, sorted({s['code'] for s in shots}), width=width, height=height)

    def crop(self, group, shot):
        from PIL import Image, ImageChops, ImageDraw
        x, y, w, h = shot.get('crop') or (0, 0, *shot['image'].size)
        pixels = shot['image'].crop((x, y, x + w, y + h))
        stem = Path(shot['file']).stem
        path = self.desk / 'crops' / ((stem if stem.startswith(group) else group + '_' + stem) + '.png')
        foot = self.footer_height(path.name, [shot['record']], w)
        canvas = Image.new('RGB', (w, h + LABEL + foot), BG)
        canvas.paste(pixels, (0, 0))
        ImageDraw.Draw(canvas).text((GAP, h + 3), '%s   %s' % (shot['code'], shot['label']), font=font(15), fill=FG)
        self.tools.save_picture(canvas, path, self.stage, sources=[shot['record']])
        with Image.open(path) as saved:
            if ImageChops.difference(saved.convert('RGB').crop((0, 0, w, h)), pixels).getbbox():
                raise ValueError('%s: the stamp or label touched the picture' % path.name)
        self.keep('crop', path, group, [shot['code']], width=w, height=h)

    def clip(self, group, folder, clip):
        frames = sorted((folder / clip['id']).glob('f_*.jpg'))
        want = ['f_%04d.jpg' % i for i in range(int(clip['frames']))]
        if not want or [f.name for f in frames] != want:
            raise ValueError('clip %s has %d frames in order, not %d' % (clip['id'], len(frames), len(want)))
        for i, frame in enumerate(frames):
            if i in (0, len(frames) // 2, len(frames) - 1):
                self.open(frame)   # the whole stamp, commit and blank check
                continue
            record = json.loads(self.tools.sidecar(frame).read_text(encoding='utf-8'))
            if record['source_commit'] != self.commit or record['image_sha256'] != hashlib.sha256(frame.read_bytes()).hexdigest():
                raise ValueError('clip %s: frame %d is not the one this commit drew' % (clip['id'], i))
        path = self.desk / 'clips' / (clip['id'] + '.mp4')
        path.parent.mkdir(parents=True, exist_ok=True)
        self.run_ffmpeg('-framerate', str(clip['fps']), '-i', str(folder / clip['id'] / 'f_%04d.jpg'), '-vf', 'scale=trunc(iw/2)*2:trunc(ih/2)*2',
                        '-c:v', 'libx264', '-preset', 'medium', '-crf', '16', '-pix_fmt', 'yuv420p', '-movflags', '+faststart', str(path))
        counted = re.findall(r'frame=\s*(\d+)', self.run_ffmpeg('-i', str(path), '-map', '0:v', '-f', 'null', '-'))
        if not counted or int(counted[-1]) != len(want):
            raise ValueError('%s holds %s frames, not %d' % (path.name, counted[-1:] or 'no', len(want)))
        self.keep('clip', path, group, [clip['code']], frames=len(want), fps=clip['fps'], label=clip['label'], cues=clip['cues'])
        return frames

    def run_ffmpeg(self, *args):
        got = subprocess.run([self.ffmpeg, '-hide_banner', '-nostdin', '-y', '-stats', *args], capture_output=True, text=True,
                             encoding='utf-8', errors='replace', timeout=1200)
        if got.returncode:
            raise ValueError('ffmpeg failed: ' + got.stderr.strip()[-300:])
        return got.stderr

    # -- the groups

    def look_bench_shots(self, row):
        folder = self.raw / row['id']
        report = json.loads((folder / 'bench.json').read_text(encoding='utf-8'))
        if report.get('commit') != self.commit:
            raise ValueError('bench.json is for commit %r' % report.get('commit'))
        stills = {(s['code'], int(s['cam'])): s for s in report['stills'] if s.get('sky') == row['sky']}
        for code in row['codes']:
            shots = []
            for cam in row['cams']:
                if (code, cam) not in stills:
                    raise ValueError('no picture of %s at camera %d' % (code, cam))
                file = stills[code, cam]['file']
                image, record = self.open(folder / file)
                shots.append({'file': '%s_c%d.png' % (code, cam), 'code': code, 'label': 'camera %d' % cam, 'image': image, 'record': record})
            yield code, shots

    def build_group(self, row, note):
        """note(problem) records what is missing and lets the rest of the group go on."""
        gid = row['id']
        if row['driver'] == 'look_bench':
            seen = 0
            for code, shots in self.look_bench_shots(row):
                self.sheet(gid, 'ships_' + code, code, shots, beside)
                for shot in shots:
                    self.crop(gid, shot)
                seen += 1
            return seen
        folder = self.raw / gid
        receipt = json.loads((folder / 'receipt.json').read_text(encoding='utf-8'))
        if receipt.get('group') != gid or receipt.get('commit') != self.commit or receipt.get('rehearsal') is not False:
            raise ValueError('receipt.json is not a capture of %s at %s' % (gid, self.commit))
        for problem in receipt['problems']:
            note(problem)
        sheets = {}
        for still in receipt['stills']:
            try:
                image, record = self.open(folder / still['file'], still['size'])
                shot = dict(still, image=image, record=record)
                self.crop(gid, shot)
                sheets.setdefault(still['sheet'], []).append(shot)
            except (OSError, ValueError, KeyError) as exc:
                note(str(exc))
        for clip in receipt['clips']:
            try:
                frames = self.clip(gid, folder, clip)
                if gid == 'sun_clip':   # the one clip with no stills of its own: four moments of it make its sheet
                    for i in (0, len(frames) // 3, 2 * len(frames) // 3, len(frames) - 1):
                        image, record = self.open(frames[i])
                        sheets.setdefault(clip['id'], []).append({'code': clip['code'], 'label': '%.1f s' % (i / clip['fps']),
                                                                 'image': image, 'record': record})
            except (OSError, ValueError, KeyError, subprocess.TimeoutExpired) as exc:
                note(str(exc))
        for name, shots in sheets.items():
            camera = re.search(r'_c(\d+)$', name)
            title = row['title'] + (', camera ' + camera[1] if camera else '')
            self.sheet(gid, name, title, shots, lambda s, room: grid(s, 2 if len(s) in (2, 4) else 3, room))
        return len(sheets)


def check_sheet(path):
    from PIL import Image
    with Image.open(path) as image:
        width, height = image.size
    if height > SHEET_MAX_H:
        raise TooTall('%s is %d px tall. A contact sheet is at most %d.' % (Path(path).name, height, SHEET_MAX_H))
    if width != SHEET_W:
        raise ValueError('%s is %d px wide, not %d' % (Path(path).name, width, SHEET_W))
    return width, height


def expected(row):
    """What a complete group must deliver: (codes, clips)."""
    if row['driver'] == 'look_bench':
        return set(row['codes']), 0
    codes = {s['code'] for s in row.get('ships', [])} | ({row['code']} if 'code' in row else set())
    codes |= {r.get('code') or '%s_%s' % (r['fac'], r['kind']) for r in row.get('rows', [])}
    return codes, {'sun_clip': 1, 'stopped_wake': len(row['cams']) if 'cams' in row else 0,
                   'one_shot_kill': 1, 'battle_end_kill': 1}.get(row['id'], 0)


def load_plan():
    path = next((p / 'godot/bench/where_ryan_plays.json' for p in Path(__file__).resolve().parents
                 if (p / 'godot/bench/where_ryan_plays.json').is_file()), None)
    if path is None:
        raise Refused('no godot/bench/where_ryan_plays.json above this script')
    return json.loads(path.read_text(encoding='utf-8'))


def build(raw, out, commit, ffmpeg, plan=None):
    if not FULL_SHA.fullmatch(commit or ''):
        raise Refused('pass the full 40-character commit, got %r' % (commit or ''))
    desk = packet_folder(out)
    plan = plan or load_plan()
    if plan['sheet'] != {'width': SHEET_W, 'max_height': SHEET_MAX_H}:
        raise Refused('where_ryan_plays.json asks for sheets that are not %d wide and at most %d tall' % (SHEET_W, SHEET_MAX_H))
    packet = Packet(raw, desk, commit, plan, ffmpeg)
    for name in ('sheets', 'crops', 'clips'):
        (desk / name).mkdir(parents=True, exist_ok=True)
    too_tall = None
    for row in plan['groups']:
        problems = []
        try:
            packet.build_group(row, problems.append)
        except TooTall as exc:
            too_tall = exc
            problems.append(str(exc))
        except FileNotFoundError as exc:
            problems.append('nothing was captured: no %s' % Path(exc.filename or '').name)
        except (OSError, ValueError, KeyError, TypeError) as exc:
            problems.append('%s: %s' % (type(exc).__name__, exc))
        mine = [f for f in packet.files if f['group'] == row['id']]
        codes, clips = expected(row)
        lost = sorted(codes - {c for f in mine if f['kind'] == 'sheet' for c in f['codes']})
        if lost:
            problems.append('not on any sheet: ' + ', '.join(lost))
        made = sum(f['kind'] == 'clip' for f in mine)
        if made != clips:
            problems.append('%d of %d clips' % (made, clips))
        packet.groups[row['id']] = {'title': row['title'], 'ok': not problems, 'problems': problems}
        print('%-16s %s' % (row['id'], 'ok' if not problems else 'INCOMPLETE: ' + '; '.join(problems)))
    complete = all(g['ok'] for g in packet.groups.values())
    (desk / 'packet.json').write_text(json.dumps({
        'schema': 1, 'issue': plan['issue'], 'commit': commit, 'complete': complete,
        'made': datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ'), 'groups': packet.groups, 'files': packet.files,
    }, indent=2) + '\n', encoding='utf-8', newline='\n')
    if too_tall:
        raise too_tall
    print('%s %s' % ('PACKET_COMPLETE' if complete else 'PACKET_INCOMPLETE', desk))
    return 0 if complete else 1


def check(out):
    """A finished packet, read back from disk. Any sheet in the folder counts, listed or not."""
    desk = Path(out) / 'desk'
    tools = picture_tools()
    packet = json.loads((desk / 'packet.json').read_text(encoding='utf-8'))
    for path in sorted((desk / 'sheets').iterdir()):
        if path.suffix.lower() in ('.png', '.jpg', '.jpeg'):
            check_sheet(path)
    for row in packet['files']:
        path = desk / row['path']
        if hashlib.sha256(path.read_bytes()).hexdigest() != row['sha256']:
            raise ValueError('%s changed after the packet was made' % row['path'])
        if row['kind'] != 'clip':
            tools.verify(path)
    print('PACKET_CHECKED %d files, complete=%s' % (len(packet['files']), packet['complete']))
    return 0 if packet['complete'] else 1


# ---------------------------------------------------------------- selftest

def selftest():
    """The layout and the height limit on made-up pictures. Never opens a real capture or the Desk."""
    from PIL import Image
    def shots(*sizes):
        return [{'image': Image.effect_noise(s, 60).convert('RGB'), 'code': 'X', 'label': 'x'} for s in sizes]
    room = (SHEET_W, SHEET_MAX_H - HEAD - 100)
    cases = [(beside, shots((1920, 1080), (1133, 680), (400, 240)))]
    cases += [(lambda s, r, c=c: grid(s, c, r), shots(*[size] * n)) for n, c in ((1, 3), (2, 2), (4, 2), (5, 3), (6, 3))
              for size in ((1920, 1080), (1240, 1040), (400, 240))]
    for layout, made in cases:
        placed, used = layout(made, room)
        assert len(placed) == len(made) and used <= room[1], (used, room)
        boxes = [(x, y, x + w, y + h + LABEL) for _, x, y, w, h in placed]
        assert all(x1 <= SHEET_W for _, _, x1, _ in boxes), boxes
        for i, a in enumerate(boxes):
            for b in boxes[i + 1:]:
                assert a[2] <= b[0] or b[2] <= a[0] or a[3] <= b[1] or b[3] <= a[1], ('overlap', a, b)
    assert next(p for p in beside(shots((1920, 1080), (1133, 680), (400, 240)), room)[0] if p[0]['image'].width == 400)[3:] == (400, 240)
    assert fault(Image.new('RGB', (1920, 1080), (9, 9, 9))) and not fault(shots((1920, 1080))[0]['image'])
    with tempfile.TemporaryDirectory(prefix='where-ryan-plays-') as temp:
        for height, ok in ((SHEET_MAX_H, True), (SHEET_MAX_H + 1, False)):
            path = Path(temp) / ('%d.png' % height)
            Image.new('RGB', (SHEET_W, height), BG).save(path)
            try:
                check_sheet(path)
                assert ok, 'a %d px sheet was accepted' % height
            except TooTall:
                assert not ok, 'a %d px sheet was refused' % height
    print('SELFTEST_OK')
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    sub = parser.add_subparsers(dest='command', required=True)
    sub.add_parser('gate').add_argument('--commit', required=True)
    make = sub.add_parser('build')
    for name in ('raw', 'out', 'commit', 'ffmpeg'):
        make.add_argument('--' + name, required=True)
    sub.add_parser('check').add_argument('--out', required=True)
    sub.add_parser('selftest')
    a = parser.parse_args()
    try:
        if a.command == 'gate':
            print('GATE_PASSED ' + json.dumps(gate(a.commit), sort_keys=True))
            return 0
        if a.command == 'build':
            return build(a.raw, a.out, a.commit, a.ffmpeg)
        return check(a.out) if a.command == 'check' else selftest()
    except Refused as exc:
        print('REFUSED: %s' % exc)
        return 2
    except TooTall as exc:
        print('SHEET_TOO_TALL: %s' % exc)
        return 3
    except (OSError, ValueError, KeyError) as exc:
        print('FAILED: %s: %s' % (type(exc).__name__, exc))
        return 1


if __name__ == '__main__':
    sys.exit(main())
