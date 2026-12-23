"""Where Ryan Plays (issue 4387): the gate before the GPU, and the review packet after it.

  python where_ryan_plays_sheets.py gate  --commit SHA
  python where_ryan_plays_sheets.py build --raw DIR --out DIR --commit SHA --ffmpeg FFMPEG.EXE
  python where_ryan_plays_sheets.py check --out DIR
  python where_ryan_plays_sheets.py selftest

gate   Refuses unless SHA is a full commit, PC_REAL_PROFILE is unset, gpu_go.txt clears the GPU, All checks is green at SHA
       and one plain CODE PASS names SHA with no reviewer holding it. Standard library only, so the installed tools copy can run it before any checkout.
build  Turns the raw folder of godot/bench/where_ryan_plays.gd and look_bench.tscn into OUT/desk:
         sheets/   contact sheets, 1280 wide and never over 720 tall, the code name on every picture
         crops/    the same pictures at full size, pixels untouched, with the label below them
         clips/    one mp4 per clip
         packet.json  every file with its size and hash, and what each shot group is missing
       OUT is the job's own output folder. Downloads/voidsworn_test/desk is refused: the Desk thread links to a packet, a
       job never writes there. A group that failed is named in the packet and the rest are still built.
       A group is ok only when every still and clip the plan names is there, its log (OUT/<group>.txt) is clean and the job
       recorded exit 0 for it in OUT/steps.txt.
check  Checks a finished packet again: the plan, sheet sizes, hashes and picture stamps.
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
from urllib.parse import quote

sys.dont_write_bytecode = True
REPO = 'rcbailey12/voidsworn'
OWNER = REPO.split('/')[0]
FULL_SHA = re.compile(r'[0-9a-f]{40}')
SHEET_W, SHEET_MAX_H = 1280, 720
BG, FG, DIM = (14, 15, 18), (225, 228, 232), (150, 155, 162)
HEAD, LABEL, GAP = 40, 24, 8
BENCH_CELL, BENCH_CAM = (400, 240), 170   # look_bench.gd FLEET_CELL: one fleet picture at camera 170, larger as the camera nears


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


# The seats that review here. The most exact name in a header is the reviewer ("Codex Astra" is Astra).
SEATS = ('Artoo', 'Astra', 'Neon', 'Opus', 'Fable', 'Sonnet', 'Muse', 'Rey', 'DeepSeek', 'Gemini', 'Claude', 'Codex', 'Board')
SEAT = re.compile(r'\b(%s)\b' % '|'.join(SEATS), re.I)
REVIEW_WORD = re.compile(r'\b(re-?|cross-?)?(review(ed)?|verdict|look|audit)\b', re.I)
VISUAL = re.compile(r'\b(visuals?|look|pictures?|screenshots?|clips?|audio|sound)\b', re.I)
HOLD = r'(?:FIX[\s_-]+FIRST|BLOCKING|REQUEST(?:ING)?[\s_-]+CHANGES|CHANGES[\s_-]+REQUESTED|APPROVE[\s_-]+WITH[\s_-]+CHANGES' \
       r'|DO[\s_-]+NOT[\s_-]+MERGE|COMBINE[\s_-]+FIRST)\b'
# A hold counts in capitals anywhere in the header, or in any case where a verdict stands.
VERDICT_SPOT = r'(?:^|[:|(]|\bverdict\b|\bstill\b)[\s:|(]*'
HOLDS = (re.compile(r'\b' + HOLD), re.compile(VERDICT_SPOT + HOLD, re.I))
# MERGE and APPROVE are not here: permission to merge is not a code review.
PASS_WORDS = re.compile(r'\b(CODE PASS)\b|' + VERDICT_SPOT + r'(PASS)\b', re.I)
FULL, SHORT = re.compile(r'\b[0-9a-f]{40}\b'), re.compile(r'\b(?=[a-f]*\d)(?=\d*[a-f])[0-9a-f]{7,39}\b')
# All a passing header may hold besides the seat, one commit and the verdict. Anything else ("pending", "old", "base") and
# it is not a plain pass.
PLAIN = re.compile(r'\b(blind|technical|code|independent|final|(re-?|cross-?)?review(ed)?|verdict|via|antigravity|chair|r\d+|round'
                   r'|low|med|medium|high|xhigh|max|at|on|for|to|the|exact|head|commit|sha|pinned|pull request|pr|issue|refs?)\b'
                   r"|['\u2019]s\b|#\d+|\b\d+(\.\d+)*\b|[\s()|,.:;]+", re.I)


def gives_hold(line):
    return any(pattern.search(line) for pattern in HOLDS)


def header_of(body):
    """The line that carries the verdict, markup removed. A review heading with no verdict on it ("## Neon blind review R1",
    "## Astra look R2") is joined to its verdict below. Any hold phrase below it counts. A pass counts only under a plain
    heading that names its reviewer."""
    lines = [re.sub(r'^[#\s]+|[*`]', '', line).strip() for line in (body or '').strip('\ufeff \r\n\t').splitlines()]
    lines = [line for line in lines if line] or ['']
    first, below = lines[0], lines[1:]
    seat, plain = SEAT.search(first), not plain_rest(VISUAL.sub('', first))
    if not REVIEW_WORD.search(first) or not (seat or plain) or gives_hold(first) or PASS_WORDS.search(first):
        return first
    none = len(below)
    hold = next((i for i, line in enumerate(below) if gives_hold(line)), none)
    passed = next((i for i, line in enumerate(below[:11]) if seat and plain and PASS_WORDS.search(line)), none)
    # A code review's first verdict is its verdict. A picture review may pass one picture and hold the next, so there a hold wins.
    at = hold if hold < none and (hold < passed or VISUAL.search(first)) else passed
    return first if at == none else first + ' : ' + below[at]


def plain_rest(text):
    """What is left of a header once everything a plain verdict may say is taken out."""
    return PLAIN.sub('', SEAT.sub('', FULL.sub('', text)))


def read_verdict(body):
    """(reviewer, 'code' or 'visual', 'hold', 'pass' or 'unclear', commits) for a review, else None. Doubt never passes."""
    header = header_of(body)
    hold = min((h for h in (pattern.search(header) for pattern in HOLDS) if h), key=lambda h: h.start(), default=None)
    word = PASS_WORDS.search(header)
    first = hold or word
    if not first:
        return None
    before = header[:first.start()].strip()
    # A line with no review word still counts when the verdict opens it, or, for a hold, right after a name ("Board: FIX FIRST").
    if before and not REVIEW_WORD.search(header) and not (hold and SEAT.search(before) and not plain_rest(before)):
        return None
    # The reviewer is named before the verdict, or right after one that opens the line. A name further on is only mentioned.
    seats = {name.title() for name in SEAT.findall(before or header)}
    seat = next((name for name in SEATS if name.title() in seats), '')
    if not seat and not hold:
        return None
    named = set(FULL.findall(header.lower()))
    said = '' if hold else (word[1] or word[2]).upper()
    kind = 'visual' if VISUAL.search(header) or said == 'PASS' else 'code'   # a bare PASS is the visual verdict
    if hold:
        return seat or 'a reviewer with no name', kind, 'hold', named
    at = word.span(1) if word[1] else word.span(2)
    rest = header[:at[0]] + ' ' + header[at[1]:]
    if kind == 'visual':
        rest = VISUAL.sub('', rest)
    clear = len(named) == 1 and not SHORT.search(FULL.sub('', header.lower())) and not plain_rest(rest)
    return seat, kind, 'pass' if clear else 'unclear', named


def standing_verdicts(sha, comments, reviews):
    """({(reviewer, kind): 'pass' or 'hold'}, [why a pass did not count]) at this commit. Each reviewer's newest word wins.

    A pass counts only when its header is plain and names this one commit. A hold that names no commit counts against every
    head until that reviewer passes this one. A visual verdict never stands for a code review, or lifts a code hold.
    GitHub's own approval passes nothing by itself: its text needs the same plain CODE PASS. Requested changes hold until
    an approval that has it. Only the owner's account speaks for a reviewer (every seat posts through it)."""
    standing, notes = {}, []
    said = [(c.get('created_at') or '', c, None) for c in comments] + [(v.get('submitted_at') or '', v, v.get('state')) for v in reviews]
    for _, note, state in sorted(said, key=lambda row: row[0]):
        if (note.get('user') or {}).get('login') != OWNER or state in ('PENDING', 'DISMISSED'):
            continue
        on = note.get('commit_id')   # GitHub's own pin on a review; a comment has none
        verdict = read_verdict(note.get('body'))
        if state == 'CHANGES_REQUESTED':
            standing['GitHub review', 'code'] = 'hold'
        if verdict is None:
            continue
        seat, kind, word, commits = verdict
        commits = commits or ({on} if on else set())
        if word == 'hold':
            if not commits or sha in commits:
                standing[seat, kind] = 'hold'
        elif sha in commits or not commits:
            if word == 'pass' and on in (None, sha):
                standing[seat, kind] = 'pass'
                if kind == 'visual':
                    notes.append('%s passed the pictures, not the code' % seat)
                elif state == 'APPROVED':
                    standing.pop(('GitHub review', 'code'), None)
            else:
                # not a plain pass: it adds nothing, lifts no hold, and an older pass from the same reviewer no longer stands
                if standing.get((seat, kind)) == 'pass':
                    del standing[seat, kind]
                notes.append("%s's pass does not name exactly this one commit in a plain header" % seat)
    return standing, notes


def judge(sha, api):
    """Reads GitHub through api(route) and returns the passed gate, or raises Refused. Anything unexpected refuses."""
    pulls = [p for p in api(f'repos/{REPO}/commits/{sha}/pulls?per_page=100')
             if p['head']['sha'] == sha and p['base']['ref'] == 'main' and (p['head'].get('repo') or {}).get('full_name') == REPO
             and (p['state'] == 'open' or p.get('merged_at'))]
    if not pulls:
        raise Refused('no open or merged pull request from this repo into main has %s as its head (after a merge, pass the '
                      'PR head, not the merge commit)' % sha)
    standing, notes, by = {}, [], {}
    for pull in pulls:
        number, branch = pull['number'], quote(pull['head']['ref'], safe='')
        runs = api(f'repos/{REPO}/actions/workflows/checks.yml/runs?head_sha={sha}&branch={branch}&per_page=1')['workflow_runs']
        run = runs[0] if runs else {}
        if run.get('head_sha') != sha or run.get('status') != 'completed' or run.get('conclusion') != 'success':
            raise Refused('All checks is not green at %s (%s, %s)' % (sha, run.get('status', 'no run'), run.get('conclusion', '-')))
        jobs = api(f"repos/{REPO}/actions/runs/{run['id']}/attempts/{run['run_attempt']}/jobs?per_page=100", 'jobs')
        if not any(j['name'] == 'All checks' and j['head_sha'] == sha and j['status'] == 'completed'
                   and j['conclusion'] == 'success' for j in jobs):
            raise Refused('the checks run at %s has no green All checks job' % sha)
        found, why = standing_verdicts(sha, api(f'repos/{REPO}/issues/{number}/comments?per_page=100', 'list'),
                                       api(f'repos/{REPO}/pulls/{number}/reviews?per_page=100', 'list'))
        notes += why
        for who, word in found.items():
            if standing.get(who) != 'hold':
                standing[who], by[who] = word, (number, run['id'])
    held = sorted('%s (%s, PR %d)' % (*who, by[who][0]) for who, word in standing.items() if word == 'hold')
    if held:
        raise Refused('held at %s by: %s' % (sha, ', '.join(held)))
    passed = sorted(who for who, word in standing.items() if word == 'pass' and who[1] == 'code')
    if not passed:
        raise Refused('no code review has passed at %s%s' % (sha, ''.join('. ' + n for n in notes)))
    number, run = by[passed[0]]
    return {'pr': number, 'commit': sha, 'passed_by': [who[0] for who in passed], 'checks_run': run}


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


def job_folder(out, *parts):
    """OUT/desk, or a folder in it, once it is really there. A link or junction could write anywhere, even at an empty folder."""
    folder = Path(out, 'desk', *parts)
    if is_desk(out) or is_desk(folder):
        raise Refused('the packet stays in the job folder, never in Downloads/voidsworn_test/desk: ' + str(out))
    if Path(os.path.realpath(folder)) != Path(os.path.realpath(out), 'desk', *parts):
        raise Refused('%s is a link that leads out of the job folder' % folder)
    return folder


def packet_folder(out):
    desk = job_folder(out)
    if desk.exists() and any(desk.iterdir()):
        raise Refused('%s already holds a packet: every run gets its own folder' % desk)
    return desk


LEAF = re.compile(r'[A-Za-z0-9][A-Za-z0-9_-]{0,99}(\.[a-z0-9]{1,5})?')


def leaf(name):
    """A receipt's file, sheet or clip name, which must be a plain name: no folder, no '..', no device name."""
    if not isinstance(name, str) or not LEAF.fullmatch(name) or re.match(r'(con|prn|aux|nul|com\d|lpt\d)(\.|$)', name, re.I):
        raise ValueError('%r is not a plain file name' % (name,))
    return name


def inside(folder, name):
    """folder/name, once both are followed to where they really lead and that is still this very name in folder."""
    path = Path(folder) / leaf(name)
    if Path(os.path.realpath(path)) != Path(os.path.realpath(folder)) / name:
        raise ValueError('%s leads out of %s' % (name, folder))
    return path


def bench_picture(folder, sky, code, cam, name):
    """look_bench's picture of this hull at this camera. Its name carries both (NN_CODE.png at 170, NN_CODE__cCAM.png nearer)
    and no part of the path may be a link, so no two rows can share one file."""
    suffix = '' if cam == BENCH_CAM else '__c%d' % cam
    if not re.fullmatch(r'fleet/%s/\d{2,3}_%s%s\.png' % (re.escape(sky), re.escape(code), suffix), str(name)):
        raise ValueError('%s is not the look_bench picture of %s at camera %d' % (name, code, cam))
    if Path(os.path.realpath(Path(folder) / name)) != Path(os.path.realpath(folder)) / name:
        raise ValueError('%s leads out of %s' % (name, folder))
    return Path(folder) / name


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
    """'' for a real picture. Blank means no colour channel changes across the frame: black, grey or one flat tint."""
    return 'is blank' if max(high - low for low, high in image.convert('RGB').resize((64, 36)).getextrema()) <= 3 else ''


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
        if any(r['stage'] == self.tools.PRE_MERGE_STAGE for r in records + sources):
            stage = self.tools.PRE_MERGE_STAGE
            sources = [dict(s, stage=stage) for s in sources]
        draft = {'picture_name': name, 'stage': stage, 'sources': sources, 'date': '2026-01-01T00:00:00Z'}
        return self.tools.strip_for(draft, (width, 1 << 20)).height

    # -- writing

    def place(self, kind, name):
        """Where a packet file goes. Its folder must really be this packet's own, and the name must stay in it."""
        return inside(job_folder(self.desk.parent, kind), name)

    def keep(self, kind, path, group, codes, **facts):
        data = path.read_bytes()
        row = {'path': path.relative_to(self.desk).as_posix(), 'kind': kind, 'group': group, 'codes': codes,
               'bytes': len(data), 'sha256': hashlib.sha256(data).hexdigest(), **facts}
        self.files.append(row)
        return row

    def sheet(self, group, name, title, shots, layout):
        from PIL import Image, ImageDraw
        path = self.place('sheets', name + '.png')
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
        return self.keep('sheet', path, group, sorted({s['code'] for s in shots}), width=width, height=height,
                         shots=[s['file'] for s in shots])

    def crop(self, group, shot):
        from PIL import Image, ImageChops, ImageDraw
        x, y, w, h = shot.get('crop') or (0, 0, *shot['image'].size)
        pixels = shot['image'].crop((x, y, x + w, y + h))
        stem = Path(shot['file']).stem
        path = self.place('crops', (stem if stem.startswith(group) else group + '_' + stem) + '.png')
        foot = self.footer_height(path.name, [shot['record']], w)
        canvas = Image.new('RGB', (w, h + LABEL + foot), BG)
        canvas.paste(pixels, (0, 0))
        ImageDraw.Draw(canvas).text((GAP, h + 3), '%s   %s' % (shot['code'], shot['label']), font=font(15), fill=FG)
        self.tools.save_picture(canvas, path, self.stage, sources=[shot['record']])
        with Image.open(path) as saved:
            if ImageChops.difference(saved.convert('RGB').crop((0, 0, w, h)), pixels).getbbox():
                raise ValueError('%s: the stamp or label touched the picture' % path.name)
        self.keep('crop', path, group, [shot['code']], width=w, height=h, shots=[shot['file']])

    def clip(self, group, folder, clip, least, most):
        """One mp4 from the frames that are really in the folder. least and most are the plan's own count."""
        source = inside(folder, clip['id'])
        frames = sorted(source.glob('f_*.jpg'))
        want = ['f_%04d.jpg' % i for i in range(len(frames))]
        if [f.name for f in frames] != want or len(frames) != clip['frames'] or clip['bad']:
            raise ValueError('clip %s: %d frames on disk, %s in the receipt, %s of them bad' % (clip['id'], len(frames), clip['frames'], clip['bad']))
        if not least <= len(frames) <= most or clip['fps'] != self.plan['clip_fps']:
            raise ValueError('clip %s: %d frames at %s a second, the plan needs %s at %d' % (
                clip['id'], len(frames), clip['fps'], least if least == most else 'at least %d' % least, self.plan['clip_fps']))
        for i, frame in enumerate(frames):
            if i in (0, len(frames) // 2, len(frames) - 1):
                self.open(frame)   # the whole stamp, commit and blank check
                continue
            record = json.loads(self.tools.sidecar(frame).read_text(encoding='utf-8'))
            if record['source_commit'] != self.commit or record['image_sha256'] != hashlib.sha256(frame.read_bytes()).hexdigest():
                raise ValueError('clip %s: frame %d is not the one this commit drew' % (clip['id'], i))
        path = self.place('clips', clip['id'] + '.mp4')
        self.run_ffmpeg('-framerate', str(clip['fps']), '-i', str(source / 'f_%04d.jpg'), '-vf', 'scale=trunc(iw/2)*2:trunc(ih/2)*2',
                        '-c:v', 'libx264', '-preset', 'medium', '-crf', '16', '-pix_fmt', 'yuv420p', '-movflags', '+faststart', str(path))
        counted = re.findall(r'frame=\s*(\d+)', self.run_ffmpeg('-i', str(path), '-map', '0:v', '-f', 'null', '-'))
        if not counted or int(counted[-1]) != len(want):
            raise ValueError('%s holds %s frames, not %d' % (path.name, counted[-1:] or 'no', len(want)))
        self.keep('clip', path, group, [clip['code']], frames=len(want), fps=clip['fps'], label=clip['label'], cues=clip['cues'],
                  shots=[clip['id']])
        return frames

    def run_ffmpeg(self, *args):
        got = subprocess.run([self.ffmpeg, '-hide_banner', '-nostdin', '-y', '-stats', *args], capture_output=True, text=True,
                             encoding='utf-8', errors='replace', timeout=1200)
        if got.returncode:
            raise ValueError('ffmpeg failed: ' + got.stderr.strip()[-300:])
        return got.stderr

    # -- the groups

    def look_bench_group(self, row, note):
        folder = self.raw / row['id']
        report = json.loads((folder / 'bench.json').read_text(encoding='utf-8'))
        if report.get('commit') != self.commit:
            raise ValueError('bench.json is for commit %r' % report.get('commit'))
        listed = [((s['code'], int(s['cam'])), s['file']) for s in report['stills'] if s.get('sky') == row['sky']]
        stills = dict(listed)
        for code in row['codes']:
            shots = []
            for cam in row['cams']:
                try:
                    if [key for key, _ in listed].count((code, cam)) != 1:
                        raise ValueError('%s of %s at camera %d' % ('two pictures' if (code, cam) in stills else 'no picture', code, cam))
                    image, record = self.open(bench_picture(folder, row['sky'], code, cam, stills[code, cam]))
                    want = tuple(min(most, int(side * BENCH_CAM / cam + 0.5)) for most, side in zip(self.plan['resolution'], BENCH_CELL))
                    if image.size != want:
                        raise ValueError('%s is %dx%d, not the %dx%d look_bench draws at camera %d' % (stills[code, cam], *image.size, *want, cam))
                    shots.append({'file': '%s_c%d.png' % (code, cam), 'code': code, 'label': 'camera %d' % cam, 'image': image, 'record': record})
                    self.crop(row['id'], shots[-1])
                except (OSError, ValueError) as exc:
                    note(str(exc))
            if shots:
                self.sheet(row['id'], 'ships_' + code, code, shots, beside)

    def build_group(self, row, note):
        """note(problem) records what is wrong and lets the rest of the group go on."""
        gid = row['id']
        if row['driver'] == 'look_bench':
            return self.look_bench_group(row, note)
        folder = self.raw / gid
        receipt = json.loads((folder / 'receipt.json').read_text(encoding='utf-8'))
        if receipt.get('group') != gid or receipt.get('commit') != self.commit or receipt.get('rehearsal') is not False:
            raise ValueError('receipt.json is not a capture of %s at %s' % (gid, self.commit))
        for problem in receipt['problems']:
            note(problem)
        if receipt.get('ok') is not True and not receipt['problems']:
            note('receipt.json does not say ok')
        stills, clips, _ = planned(row, self.plan)
        sheets = {}
        for still in receipt['stills']:
            try:
                if stills.pop(leaf(still['file']), None) != (still['code'], leaf(still['sheet'])):
                    raise ValueError('%s (%s, sheet %s) is not a still the plan asks for, or came twice' % (still['file'], still['code'], still['sheet']))
                if still['size'] != row.get('size', self.plan['resolution']):
                    raise ValueError('%s is %s, not the size the plan asks for' % (still['file'], still['size']))
                image, record = self.open(inside(folder, still['file']), still['size'])
                shot = dict(still, image=image, record=record)
                self.crop(gid, shot)
                sheets.setdefault(still['sheet'], []).append(shot)
            except (OSError, ValueError, KeyError) as exc:
                note(str(exc))
        for clip in receipt['clips']:
            try:
                want = clips.pop(leaf(clip['id']), None)
                if want is None or want[0] != clip['code']:
                    raise ValueError('clip %s (%s) is not one the plan asks for, or came twice' % (clip['id'], clip['code']))
                frames = self.clip(gid, folder, clip, *want[1:])
                if gid == 'sun_clip':   # the one clip with no stills of its own: four moments of it make its sheet
                    for i in (0, len(frames) // 3, 2 * len(frames) // 3, len(frames) - 1):
                        image, record = self.open(frames[i])
                        sheets.setdefault(clip['id'], []).append({'file': frames[i].name, 'code': clip['code'],
                                                                 'label': '%.1f s' % (i / clip['fps']), 'image': image, 'record': record})
            except (OSError, ValueError, KeyError, subprocess.TimeoutExpired) as exc:
                note(str(exc))
        for name, shots in sheets.items():
            camera = re.search(r'_c(\d+)$', name)
            title = row['title'] + (', camera ' + camera[1] if camera else '')
            self.sheet(gid, name, title, shots, lambda s, room: grid(s, 2 if len(s) in (2, 4) else 3, room))


def check_sheet(path):
    from PIL import Image
    with Image.open(path) as image:
        width, height = image.size
    if height > SHEET_MAX_H:
        raise TooTall('%s is %d px tall. A contact sheet is at most %d.' % (Path(path).name, height, SHEET_MAX_H))
    if width != SHEET_W:
        raise ValueError('%s is %d px wide, not %d' % (Path(path).name, width, SHEET_W))
    return width, height


def planned(row, plan):
    """What a complete group delivers, one by one, from the plan alone:
    {still file: (code, sheet)}, {clip id: (code, fewest frames, most frames)}, {sheets}. The names are the driver's."""
    gid, stills, clips = row['id'], {}, {}
    any_length = 10 ** 6
    def staged(code, moments):
        stills.update({'%s_%s.png' % (gid, m): (code, gid) for m in moments})
        clips[gid] = (code, int((1 + row['tail_s']) * plan['clip_fps']), any_length)   # a second before the shot, then the tail
    if gid == 'ships':
        stills = {'%s_c%d.png' % (c, cam): (c, 'ships_' + c) for c in row['codes'] for cam in row['cams']}
    elif gid == 'sun_stills':
        stills = {'sun_%05ds.png' % t: (row['code'], gid) for t in row['clocks_s']}
    elif gid == 'sun_clip':
        clips['sun_20s'] = (row['code'], row['frames'], row['frames'])
    elif gid == 'flagships':
        stills = {'refit_%s.png' % s['code']: (s['code'], gid) for s in row['ships']}
    elif gid == 'craft_trails':
        for cam in row['cams']:
            for r in row['rows']:
                code, sheet = r.get('code') or '%s_%s' % (r['fac'], r['kind']), '%s_c%d' % (gid, cam)
                stills['%s_%s_way.png' % (sheet, code)] = (code, sheet)
    elif gid == 'stopped_wake':
        for cam in row['cams']:
            sheet = '%s_c%d' % (gid, cam)
            stills.update({'%s_%s_%s.png' % (sheet, row['code'], m): (row['code'], sheet) for m in ('way', 'stop', 'half', 'held')})
            clips['wake_c%d' % cam] = (row['code'], row['hold_s'] * plan['clip_fps'], any_length)
    elif gid == 'one_shot_kill':
        staged(row['code'], ('1_before', '2_kill_camera', '3_core', '4_camera_back'))
    elif gid == 'battle_end_kill':
        staged(row['code'], ('1_before', '2_kill_camera', '3_core', '4_camera_back', '5_end_screen'))
    else:
        raise Refused('where_ryan_plays.json names a group this script cannot check: %s' % gid)
    return stills, clips, {sheet for _, sheet in stills.values()} | ({'sun_20s'} if gid == 'sun_clip' else set())


def gaps(row, plan, files):
    """What the plan asks for that these packet files do not hold. Each picture counts by itself, not by its ship code."""
    stills, clips, sheets = planned(row, plan)
    have = {kind: [shot for f in files if f['group'] == row['id'] and f['kind'] == kind for shot in f['shots']] for kind in ('crop', 'sheet', 'clip')}
    named = {Path(f['path']).stem for f in files if f['group'] == row['id'] and f['kind'] == 'sheet'}
    lost = [('no full-size picture of', sorted(set(stills) - set(have['crop']))), ('not on a sheet:', sorted(set(stills) - set(have['sheet']))),
            ('no sheet', sorted(sheets - named)), ('no clip', sorted(set(clips) - set(have['clip'])))]
    short = [f['shots'][0] for f in files if f['group'] == row['id'] and f['kind'] == 'clip' and f['shots'][0] in clips
             and not clips[f['shots'][0]][1] <= f['frames'] <= clips[f['shots'][0]][2]]
    return ['%s %s' % (what, ', '.join(which)) for what, which in lost + [('wrong length:', short)] if which]


def job_problems(row, out):
    """What the job itself saw of this group: its exit code in steps.txt and its log. No record is a failure too."""
    gid, problems = row['id'], []
    try:
        steps = [line.split() for line in (Path(out) / 'steps.txt').read_text(encoding='utf-8', errors='replace').splitlines()]
    except OSError:
        steps = []
    codes = [step[1] if len(step) == 2 else 'unreadable' for step in steps if step and step[0] == gid]
    if not codes:
        problems.append('the job recorded no result for this step')
    problems += ['the job step ended with: ' + code for code in codes if code != '0']
    try:
        log = (Path(out) / (gid + '.txt')).read_text(encoding='utf-8', errors='replace')
    except OSError:
        return problems + ['the step left no log']
    problems += ['its log has a %s' % text for text in ('SCRIPT ERROR', 'SHADER ERROR') if text in log]
    done = 'LOOK_BENCH_DONE' if row['driver'] == 'look_bench' else 'WHERE_RYAN_PLAYS_DONE ' + gid
    return problems if done in log else problems + ['its log does not end in ' + done]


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
        problems = job_problems(row, out)
        try:
            packet.build_group(row, problems.append)
        except TooTall as exc:
            too_tall = exc
            problems.append(str(exc))
        except FileNotFoundError as exc:
            problems.append('nothing was captured: no %s' % Path(exc.filename or '').name)
        except (OSError, ValueError, KeyError, TypeError) as exc:
            problems.append('%s: %s' % (type(exc).__name__, exc))
        problems += gaps(row, plan, packet.files)
        packet.groups[row['id']] = {'title': row['title'], 'ok': not problems, 'problems': problems}
        print('%-16s %s' % (row['id'], 'ok' if not problems else 'INCOMPLETE: ' + '; '.join(problems)))
    complete = all(g['ok'] for g in packet.groups.values())
    inside(job_folder(out), 'packet.json').write_text(json.dumps({
        'schema': 1, 'issue': plan['issue'], 'commit': commit, 'complete': complete,
        'made': datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ'), 'groups': packet.groups, 'files': packet.files,
    }, indent=2) + '\n', encoding='utf-8', newline='\n')
    if too_tall:
        raise too_tall
    print('%s %s' % ('PACKET_COMPLETE' if complete else 'PACKET_INCOMPLETE', desk))
    return 0 if complete else 1


def check(out):
    """A finished packet, read back from disk against the plan. Any sheet in the folder counts, listed or not."""
    tools, plan = picture_tools(), load_plan()
    packet = json.loads(inside(job_folder(out), 'packet.json').read_text(encoding='utf-8'))
    for path in sorted(job_folder(out, 'sheets').iterdir()):
        if path.suffix.lower() in ('.png', '.jpg', '.jpeg'):
            check_sheet(path)
    for row in packet['files']:
        folder, _, name = row['path'].partition('/')
        path = inside(job_folder(out, leaf(folder)), name)
        if hashlib.sha256(path.read_bytes()).hexdigest() != row['sha256']:
            raise ValueError('%s changed after the packet was made' % row['path'])
        if row['kind'] != 'clip':
            tools.verify(path)
    missing = []
    for row in plan['groups']:
        said = packet['groups'].get(row['id']) or {'ok': False}
        lost = gaps(row, plan, packet['files']) + ([] if said['ok'] else ['the packet does not call it ok'])
        missing += ['%s: %s' % (row['id'], '; '.join(lost))] if lost else []
    complete = packet['complete'] is True and not missing
    for text in missing:
        print('MISSING ' + text)
    print('PACKET_CHECKED %d files, complete=%s' % (len(packet['files']), complete))
    return 0 if complete else 1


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
    for flat in ((9, 9, 9), (15, 26, 63), (240, 120, 10)):
        assert fault(Image.new('RGB', (1920, 1080), flat)), flat
    blue = Image.linear_gradient('L').resize((256, 144)).point(lambda v: 63 + v // 12)
    ramp = Image.merge('RGB', [Image.new('L', blue.size, 15), Image.new('L', blue.size, 26), blue])
    assert not fault(ramp) and not fault(shots((1920, 1080))[0]['image'])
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
