"""Where Ryan Plays (issue 4387): the gate before the GPU, and the review packet after it.

  python where_ryan_plays_sheets.py gate  --commit SHA
  python where_ryan_plays_sheets.py build --raw DIR --out DIR --commit SHA --ffmpeg FFMPEG.EXE
  python where_ryan_plays_sheets.py check --out DIR
  python where_ryan_plays_sheets.py selftest

gate   Refuses unless SHA is a full commit, PC_REAL_PROFILE is unset, gpu_go.txt clears the GPU, All checks is green at SHA
       and one plain CODE PASS names SHA, not taken back since, with no reviewer holding it. Standard library only, so the
       installed tools copy can run it before any checkout.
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
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import stat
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
WORKERS = 4   # frames checked at once: this runs beside other jobs on the PC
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


# ---- Bundle A3b (issue 5353): crisp machine-tag-only verdict & chair parser mirroring tools/pc/review_verdict.js.
# Only explicit machine tags from the owner account (rcbailey12), outside fenced code blocks and open HTML comments, are parsed:
#   <!-- vs-verdict reviewer=<seat> round=<n> verdict=<CODE_PASS|PASS|FIX_FIRST|HOLD|BLOCKING|WITHDRAWN> at=<40-hex> -->
#   <!-- vs-hold reviewer=<seat> [round=<n>] [at=<40-hex>] -->
#   <!-- vs-chair action=hold [round=<n>] [at=<40-hex>] -->
#   <!-- vs-chair action=clear round=<n> at=<40-hex> -->
# Automated bot comments (e.g. gemini-code-assist[bot]) and free-form prose (including Artoo notes) without an explicit
# machine tag are ignored by default and never emit false holds.

VOICES = {
    'neon': 'Neon', 'gemini': 'Neon',
    'opus': 'Claude', 'claude': 'Claude', 'fable': 'Claude', 'sonnet': 'Claude',
    'astra': 'Codex', 'codex': 'Codex',
    'deepseek': 'DeepSeek',
    'board': 'Board',
}
family = lambda seat: VOICES.get(str(seat or '').lower(), seat)


OWNER_LOWER = OWNER.lower()


def is_owner(login):
    return isinstance(login, str) and login.lower() == OWNER_LOWER


def resolve_voice(raw):
    # Strict exact full authorized seat/alias match only (rejects substring/malformed names like unknown-codex).
    return VOICES.get(str(raw or '').lower())


def one_end(body):
    return re.sub(r'\r\n?', '\n', (body or '').lstrip('\ufeff'))


MARK = re.compile(r'((?:[ \t>*+-]|\d+[.)](?=[ \t]))*)(`{3,}(?=[^`]*$)|~{3,})(.*)')
INLINE_CODE = re.compile(r'(?<!`)(`+)(?!`)[^\n]*?(?<!`)\1(?!`)')
HTML_CLOSE = re.compile(r'--!?>')

VERDICT_TAG = re.compile(
    r'<!-- vs-verdict reviewer=(\w+) round=([1-9]\d*) verdict=(CODE_PASS|PASS|FIX_FIRST|HOLD|BLOCKING|WITHDRAWN) at=([0-9a-f]{40}) -->\s*',
    re.A,
)
HOLD_TAG = re.compile(
    r'<!-- vs-hold reviewer=([a-zA-Z][\w-]*)(?: round=([1-9]\d*))?(?: at=([0-9a-f]{40}))? -->\s*',
    re.A,
)
CHAIR_HOLD_TAG = re.compile(
    r'<!-- vs-chair action=hold(?: round=([1-9]\d*))?(?: at=([0-9a-f]{40}))? -->\s*',
    re.A,
)
CHAIR_CLEAR_TAG = re.compile(
    r'<!-- vs-chair action=clear round=([1-9]\d*) at=([0-9a-f]{40}) -->\s*',
    re.A,
)


def is_blocked_above(above):
    """True if an unclosed code fence or unclosed HTML comment outside fences/inline code hides what follows.

    Closed fenced code blocks (``` and ~~~) ignore any lone `<!--` inside them.
    """
    fence = lead = ''
    in_comment = False
    for line in str(above or '').split('\n'):
        if fence:
            mark = MARK.match(line)
            ends = mark and mark[2].startswith(fence) and not mark[3].strip(' \t')
            if ends and mark[1] == lead:
                fence = lead = ''
                continue
            if ends or line.strip() and not (line + ' ').startswith(lead):
                return True
            continue
        if not in_comment:
            mark = MARK.match(line)
            if mark:
                fence, lead = mark[2], re.sub(r'[^\s>]', ' ', mark[1])
                continue
        pos = 0
        while pos < len(line):
            if in_comment:
                close = HTML_CLOSE.search(line[pos:])
                if not close:
                    break
                pos += close.end()
                in_comment = False
            else:
                rest = line[pos:]
                open_idx = rest.find('<!--')
                if open_idx < 0:
                    break
                code_m = INLINE_CODE.search(rest)
                if code_m and code_m.start() < open_idx:
                    pos += code_m.end()
                    continue
                after = rest[open_idx + 4:]
                if after.startswith('>'):
                    pos += open_idx + 5
                    continue
                if after.startswith('->'):
                    pos += open_idx + 6
                    continue
                pos += open_idx + 4
                in_comment = True
    return bool(fence) or in_comment


def split_tag(body):
    """(comment without its vs-verdict tag, (seat, round_str, verdict_str, sha) or None)."""
    text = one_end(body)
    lines = text.split('\n')
    last = next((i for i in range(len(lines) - 1, -1, -1) if lines[i].strip()), -1)
    if last < 0:
        return text, None
    found = VERDICT_TAG.fullmatch(lines[last])
    seat = found and VOICES.get(found[1].lower())
    if not seat or is_blocked_above('\n'.join(lines[:last])):
        return text, None
    return '\n'.join(lines[:last]), (seat, found[2], found[3], found[4])


def opened(body):
    """Parses all valid machine tags in a comment outside fenced code blocks and open HTML comments."""
    text = re.sub(r'\A(?:[^\S\n]*\n)+', '', one_end(body))
    all_lines = text.split('\n')
    rest, tag = split_tag(text)
    last = next((i for i in range(len(all_lines) - 1, -1, -1) if all_lines[i].strip()), -1)
    passes, stops = [], []
    if tag:
        seat, turn, word, at = tag
        if word == 'CODE_PASS':
            passes.append(((seat, 'code', 'pass', {at}), int(turn), at))
        elif word == 'PASS':
            passes.append(((seat, 'visual', 'pass', {at}), int(turn), at))
        elif word == 'WITHDRAWN':
            stops.append(((seat, 'code', 'withdrawn', {at}), int(turn), at))
        else:
            stops.append(((seat, 'code', 'hold', {at}), int(turn), at))
    for i in range(last + 1):
        line = all_lines[i]
        hold = HOLD_TAG.fullmatch(line)
        chair_hold = None if hold else CHAIR_HOLD_TAG.fullmatch(line)
        chair_clear = None if (hold or chair_hold or i != last) else CHAIR_CLEAR_TAG.fullmatch(line)
        if not hold and not chair_hold and not chair_clear:
            continue
        if is_blocked_above('\n'.join(all_lines[:i])):
            continue
        if chair_clear:
            passes.append((('Chair', 'code', 'cleared', set()), int(chair_clear[1]), chair_clear[2]))
        elif chair_hold:
            stops.append((('Chair', 'code', 'hold', {''}), int(chair_hold[1]) if chair_hold[1] else 0, chair_hold[2]))
        else:
            seat = resolve_voice(hold[1])
            if seat:
                stops.append(((seat, 'code', 'hold', {''}), int(hold[2]) if hold[2] else 0, hold[3]))
    said = passes + stops
    chaired = any(line.startswith('<!-- vs-chair') for line in all_lines)
    return rest.split('\n'), tag, 0, said, bool(said), chaired


def read_tags(body):
    *_, said, alone, _ = opened(body)
    return [one for one, *_ in said], alone


def read_verdicts(body, own=()):
    """All machine-tag verdicts of a comment, ignoring free-form prose and bots."""
    return read_tags(body)[0]


def read_verdict(body, own=()):
    return next(iter(read_verdicts(body, own)), None)


CHAIR_ROUND = 3


def on_time(note):
    return note.get('created_at') or note.get('submitted_at') or ''


def chair_gate(sha, comments, reviews):
    """(last_failed_round, blocked, held), mirroring round4ChairGate in review_verdict.js."""
    said, last = [], 0
    notes = [*comments, *(note for note in reviews if note.get('state') not in ('PENDING', 'DISMISSED'))]
    for note in sorted((note for note in notes if is_owner((note.get('user') or {}).get('login'))), key=on_time):
        _, tag, _, tags, _, _ = opened(note.get('body'))
        at = lambda stops: max(on_time(note), note.get('updated_at') or '') if stops else on_time(note)
        for (seat, _, word, commits), turn, commit in tags:
            if seat == 'Chair':
                said.append((at(word == 'hold'), word == 'hold', True, turn, commit))
            elif tag and tag[2] == 'FIX_FIRST' and seat == tag[0] and word == 'hold' and commits == {tag[3]}:
                last = max(last, turn)
                said.append((at(True), True, False, turn, commit or note.get('commit_id')))
    failed = held = None
    still = False
    for _, stops, chair, turn, commit in sorted(said, key=lambda one: (one[0], one[1] and one[0] > '')):
        lifts = lambda had: had and turn >= had[0] and commit in (had[1], sha)
        if stops and chair:
            held = max(turn, held[0] if held else 0), commit
        elif stops:
            still, failed = True, (turn, commit) if turn >= (failed[0] if failed else 0) else failed
        elif not chair:
            still = False
        else:
            held, still = None if lifts(held) else held, still and not lifts(failed)
    return last, bool(held or still and failed and last >= CHAIR_ROUND), bool(held)


def standing_verdicts(sha, comments, reviews, own=()):
    """({(reviewer, kind): 'pass' or 'hold'}, [notes]) at this commit from explicit owner machine tags only."""
    standing, notes = {}, []
    said = [(c.get('created_at') or '', c, None) for c in comments] + [(v.get('submitted_at') or '', v, v.get('state')) for v in reviews]
    rows = []
    for at, note, state in said:
        if is_owner((note.get('user') or {}).get('login')) and state not in ('PENDING', 'DISMISSED'):
            verdicts = read_verdicts(note.get('body'), own)
            if verdicts:
                for verdict in verdicts:
                    stops = verdict[2] not in ('pass', 'cleared') or state == 'CHANGES_REQUESTED'
                    rows.append((max(at, note.get('updated_at') or '') if stops else at, stops, note, state, verdict))
            elif state == 'CHANGES_REQUESTED':
                rows.append((max(at, note.get('updated_at') or ''), True, note, state, None))
    for *_, note, state, verdict in sorted(rows, key=lambda row: (row[0], row[1] and row[0] > '')):
        on = note.get('commit_id')
        if state == 'CHANGES_REQUESTED':
            standing['GitHub review', 'code'] = 'hold'
        if verdict is None:
            continue
        seat, kind, word, commits = verdict
        if seat == 'Chair':
            continue
        commits = commits or ({on} if on else set())
        about = not commits or any(sha.startswith(commit) for commit in commits)
        if word == 'hold':
            if about or on == sha:
                standing[seat, kind] = 'hold'
        elif word == 'withdrawn':
            if about or on == sha:
                standing[seat, kind] = 'hold'
                notes.append('%s was withdrawn at %s' % (seat, sha[:8]))
        elif word == 'pass' and about and on in (None, sha):
            standing[seat, kind] = 'pass'
            if kind == 'visual':
                notes.append('%s passed the pictures, not the code' % seat)
            elif state == 'APPROVED':
                standing.pop(('GitHub review', 'code'), None)
    if chair_gate(sha, comments, reviews)[2]:
        standing['Chair', 'code'] = 'hold'
    return standing, notes


def judge(sha, api):
    """Reads GitHub through api(route) and returns the passed gate, or raises Refused. Anything unexpected refuses."""
    pulls = [p for p in api(f'repos/{REPO}/commits/{sha}/pulls?per_page=100')
             if p['head']['sha'] == sha and p['base']['ref'] == 'main' and (p['head'].get('repo') or {}).get('full_name') == REPO
             and (p['state'] == 'open' or p.get('merged_at'))]
    if not pulls:
        raise Refused('no open or merged pull request from this repo into main has %s as its head (after a merge, pass the '
                      'PR head, not the merge commit)' % sha)
    standing, notes, by, gated = {}, [], {}, []
    for pull in pulls:
        number, branch = pull['number'], quote(pull['head']['ref'], safe='')
        own = {number, *map(int, re.findall(r'issue-(\d+)', pull['head']['ref']))}
        runs = api(f'repos/{REPO}/actions/workflows/checks.yml/runs?head_sha={sha}&branch={branch}&per_page=1')['workflow_runs']
        run = runs[0] if runs else {}
        if run.get('head_sha') != sha or run.get('status') != 'completed' or run.get('conclusion') != 'success':
            raise Refused('All checks is not green at %s (%s, %s)' % (sha, run.get('status', 'no run'), run.get('conclusion', '-')))
        jobs = api(f"repos/{REPO}/actions/runs/{run['id']}/attempts/{run['run_attempt']}/jobs?per_page=100", 'jobs')
        if not any(j['name'] == 'All checks' and j['head_sha'] == sha and j['status'] == 'completed'
                   and j['conclusion'] == 'success' for j in jobs):
            raise Refused('the checks run at %s has no green All checks job' % sha)
        said = api(f'repos/{REPO}/issues/{number}/comments?per_page=100', 'list'), api(f'repos/{REPO}/pulls/{number}/reviews?per_page=100', 'list')
        found, why = standing_verdicts(sha, *said, own)
        notes += why
        last, _, held_by_chair = chair_gate(sha, *said)
        if held_by_chair:
            gated.append('PR %d at round %d' % (number, last))
        for who, word in found.items():
            if standing.get(who) != 'hold':
                standing[who], by[who] = word, (number, run['id'])
    held = sorted('%s (%s, PR %d)' % (*who, by[who][0]) for who, word in standing.items() if word == 'hold')
    if held:
        raise Refused('held at %s by: %s' % (sha, ', '.join(held)))
    if gated:
        raise Refused('the Chair hold (R597) stops %s: the Board Chair holds this PR' % ', '.join(gated))
    passed = sorted(who for who, word in standing.items() if word == 'pass' and who[1] == 'code' and who[0] != 'Board')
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


def raw_folder(raw, gid):
    """RAW/<group>, where one group's pictures are. Neither it nor RAW may be a link, and it is never the shared Desk."""
    raw = Path(os.path.abspath(raw))
    folder = raw / leaf(gid)
    if is_desk(folder) or Path(os.path.realpath(folder)) != Path(os.path.realpath(raw.parent), raw.name, gid):
        raise ValueError('%s is a link that leads out of the job folder' % folder)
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


def bench_picture(folder, row, order, code, cam, name):
    """look_bench's picture of this hull at this camera. It numbers hulls by their place in hull_table.gd, so there is one
    right name: NN_CODE.png at 170, NN_CODE__cCAM.png nearer. With no links allowed, no two rows can share one file."""
    want = 'fleet/%s/%02d_%s%s.png' % (row['sky'], order.index(code), code, '' if cam == BENCH_CAM else '__c%d' % cam)
    if name != want:
        raise ValueError('%s is not the look_bench picture of %s at camera %d, %s' % (name, code, cam, want))
    if Path(os.path.realpath(Path(folder) / name)) != Path(os.path.realpath(folder)) / name:
        raise ValueError('%s leads out of %s' % (name, folder))
    return Path(folder) / name


def deletable(path, flags):
    """The opener of a new file. On Windows its handle may also delete the file, whatever its path leads to by then."""
    if os.name != 'nt':
        return os.open(path, flags, 0o666)
    import ctypes
    import msvcrt
    create = ctypes.WinDLL('kernel32', use_last_error=True).CreateFileW
    create.argtypes, create.restype = [ctypes.c_wchar_p, *[ctypes.c_uint32] * 2, ctypes.c_void_p, *[ctypes.c_uint32] * 2, ctypes.c_void_p], ctypes.c_void_p
    handle = create(str(path), 0x40010000, 3, None, 1, 0x80, None)   # GENERIC_WRITE and DELETE, others may read and write, CREATE_NEW
    if handle == ctypes.c_void_p(-1).value:
        code = ctypes.get_last_error()
        raise OSError(None, ctypes.FormatError(code), str(path), code)
    return msvcrt.open_osfhandle(handle, os.O_NOINHERIT)


def discard(new):
    """Deletes the file behind an open handle from deletable, wherever it is. Nothing is looked up by the name it was opened with."""
    if os.name != 'nt':
        return os.unlink(os.readlink('/proc/self/fd/%d' % new.fileno()))
    import ctypes
    import msvcrt
    mark = ctypes.WinDLL('kernel32', use_last_error=True).SetFileInformationByHandle
    mark.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p, ctypes.c_uint32]
    if not mark(msvcrt.get_osfhandle(new.fileno()), 4, ctypes.byref(ctypes.c_ubyte(1)), 1):   # FileDispositionInfo: gone once it is closed
        raise ctypes.WinError(ctypes.get_last_error())


class Folder:
    """One folder of the packet, known by its identity and not only by its name. A long encode runs between two writes, and the
    folder must still be this one afterwards."""

    def __init__(self, path):
        self.path = Path(path)
        self.made = os.lstat(self.path)
        self.check()

    def fault(self):
        """Why this is no longer the folder it was, or ''. Neither it nor any folder above it may be a link."""
        if is_desk(self.path):
            return 'the packet stays in the job folder, never in Downloads/voidsworn_test/desk: %s' % self.path
        full = Path(os.path.abspath(self.path))
        try:
            for at in (full, *full.parents):
                seen = os.lstat(at)
                if stat.S_ISLNK(seen.st_mode) or getattr(seen, 'st_file_attributes', 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT:
                    return '%s is a link that leads out of the job folder' % at
            return '' if os.path.samestat(os.lstat(full), self.made) else '%s is not the folder this run made' % full
        except OSError as exc:
            return '%s cannot be read any more: %s' % (full, exc)

    def check(self):
        fault = self.fault()
        if fault:
            raise Refused(fault)

    def create(self, name, data):
        """Writes a file that must not be there yet, so a link put in its place is never written through. It is opened empty, then
        the folder is checked, and only then written: Windows will not move, remove or link a folder while a file in it is open. If
        anything is wrong, or goes wrong, the file is deleted again."""
        if Path(name).name != name:
            raise ValueError('%r is not a plain file name' % (name,))
        path = self.path / name
        self.check()
        try:
            new = open(path, 'xb', opener=deletable)
        except FileExistsError:
            raise Refused('%s was already there: something else is writing in this job folder' % path)
        with new:
            kept = False
            try:
                self.check()
                if not os.path.lexists(path) or not os.path.samestat(os.lstat(path), os.fstat(new.fileno())):
                    raise Refused('%s is not where it was put' % path)
                new.write(data)
                new.flush()
                kept = True
            finally:
                if not kept:
                    discard(new)   # by its handle: the folder may be back in its place by now, and this file somewhere else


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
        self.files, self.groups, self.folders = [], {}, {}

    # -- reading

    def open(self, path, size=None, exact=False):
        """A capture with the pixels under its stamp put back and any footer cut off, plus its provenance record."""
        record = self.tools.verify(path)
        wrong = {s['source_commit'] for s in record['sources']} - {self.commit}
        if wrong:
            raise ValueError('%s was drawn from %s, not %s' % (path.name, ', '.join(sorted(wrong)), self.commit))
        image = self.tools.open_picture(path, required=True).convert('RGB')
        if size:
            if image.width != size[0] or image.height < size[1] or exact and image.height != size[1]:
                raise ValueError('%s is %dx%d, not %dx%d' % (path.name, *image.size, *size))
            image = image.crop((0, 0, *size))
        # A JPEG smears its stamp a few pixels up, which is enough to make a flat frame look drawn. Look above that.
        top = record['stamp_box'][1] - 16 if path.suffix == '.jpg' else image.height
        why = fault(image.crop((0, 0, image.width, max(1, top))))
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

    def make_folders(self):
        self.desk.mkdir(parents=True, exist_ok=True)
        self.folders = {'out': Folder(self.desk.parent), 'desk': Folder(self.desk)}
        for kind in ('sheets', 'crops', 'clips'):
            self.folders['desk'].check()
            (self.desk / kind).mkdir()
            self.folders[kind] = Folder(self.desk / kind)

    @contextmanager
    def making(self):
        """A new folder in the job folder, gone again afterwards. Tools that overwrite, like ffmpeg, only ever write in here, and
        one open file keeps it in its place until they are done."""
        self.folders['out'].check()
        with tempfile.TemporaryDirectory(prefix='making_', dir=self.desk.parent, ignore_cleanup_errors=True) as new:
            with open(Path(new) / 'held', 'xb'):
                Folder(new)
                yield Path(new)

    def place(self, kind, name):
        """Where a packet file goes. Its folder must really be this packet's own, and the name a plain one."""
        self.folders[kind].check()
        return self.desk / kind / leaf(name)

    def publish(self, made, path):
        """Copies a finished file, and its stamp record if it has one, to a place in the packet where nothing is yet. The folder is
        checked again for each of them: an encode may have run since place()."""
        folder, side = self.folders[path.parent.name], self.tools.sidecar(made)
        folder.create(path.name, made.read_bytes())
        if side.is_file():
            folder.create(self.tools.sidecar(path).name, side.read_bytes())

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
        with self.making() as new:
            self.tools.save_picture(canvas, new / path.name, self.stage, sources=records)
            self.publish(new / path.name, path)
        width, height = check_sheet(path)
        return self.keep('sheet', path, group, sorted({s['code'] for s in shots}), width=width, height=height,
                         shots=[s['file'] for s in shots])

    def crop(self, group, shot):
        from PIL import Image, ImageChops, ImageDraw
        x, y, w, h = shot.get('crop') or (0, 0, *shot['image'].size)
        pixels = shot['image'].crop((x, y, x + w, y + h))
        path = self.place('crops', crop_name(group, shot['file']))
        foot = self.footer_height(path.name, [shot['record']], w)
        canvas = Image.new('RGB', (w, h + LABEL + foot), BG)
        canvas.paste(pixels, (0, 0))
        ImageDraw.Draw(canvas).text((GAP, h + 3), '%s   %s' % (shot['code'], shot['label']), font=font(15), fill=FG)
        with self.making() as new:
            self.tools.save_picture(canvas, new / path.name, self.stage, sources=[shot['record']])
            with Image.open(new / path.name) as saved:
                if ImageChops.difference(saved.convert('RGB').crop((0, 0, w, h)), pixels).getbbox():
                    raise ValueError('%s: the stamp or label touched the picture' % path.name)
            self.publish(new / path.name, path)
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
        # Every frame: its stamp, its commit, its size and that it shows something. One black frame is a flash Ryan would see.
        with ThreadPoolExecutor(WORKERS) as pool:
            for _ in pool.map(lambda frame: self.open(frame, self.plan['resolution'], exact=True) and None, frames):
                pass
        path = self.place('clips', clip['id'] + '.mp4')
        with self.making() as new:
            made = new / path.name
            self.run_ffmpeg('-framerate', str(clip['fps']), '-i', str(source / 'f_%04d.jpg'), '-vf', 'scale=trunc(iw/2)*2:trunc(ih/2)*2',
                            '-c:v', 'libx264', '-preset', 'medium', '-crf', '16', '-pix_fmt', 'yuv420p', '-movflags', '+faststart', str(made))
            self.publish(made, path)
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
        folder, order = raw_folder(self.raw, row['id']), fleet_order()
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
                    image, record = self.open(bench_picture(folder, row, order, code, cam, stills[code, cam]))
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
        folder = raw_folder(self.raw, gid)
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
                    for i in moments(len(frames)):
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


def fleet_order():
    """The hull codes in hull_table.gd's own order, from this same checkout. look_bench numbers its pictures by it."""
    table = re.search(r'const AI_HULLS := \{(.*?)\n\}', find_up('godot/render/hull_table.gd').read_text(encoding='utf-8'), re.S)
    order = re.findall(r'"[\w-]+\|[\w -]+": "(\w+)"', table[1]) if table else []
    if not order or len(set(order)) != len(order):
        raise Refused('godot/render/hull_table.gd does not list each hull once')
    return order


def crop_name(gid, file):
    stem = Path(file).stem
    return (stem if stem.startswith(gid) else gid + '_' + stem) + '.png'


def moments(frames):
    """The four frames of the Sun clip that make its sheet."""
    return 0, frames // 3, 2 * frames // 3, frames - 1


def planned(row, plan):
    """What a complete group delivers, one by one, from the plan alone:
    {still file: (code, sheet)}, {clip id: (code, fewest frames, most frames)}, {sheet: its pictures}. The names are the
    driver's."""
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
    sheets = {'sun_20s': ['f_%04d.jpg' % i for i in moments(row['frames'])]} if gid == 'sun_clip' else {}
    for file, (_, sheet) in stills.items():
        sheets.setdefault(sheet, []).append(file)
    return stills, clips, sheets


def gaps(row, plan, files):
    """What the plan asks for that these packet files do not hold, and what they hold that it does not. Each picture has one
    right path, so a row can never stand in for another: not another ship, not another camera of the same ship."""
    gid = row['id']
    stills, clips, sheets = planned(row, plan)
    right = {'crops/' + crop_name(gid, file): ('crop', [file], [code]) for file, (code, _) in stills.items()}
    right.update({'clips/%s.mp4' % name: ('clip', [name], [clip[0]]) for name, clip in clips.items()})
    right.update({'sheets/%s.png' % name: ('sheet', files, None) for name, files in sheets.items()})
    seen, wrong, shown, short = set(), [], set(), []
    for f in files:
        if f['group'] != gid:
            continue
        kind, shots, codes = right.get(f['path'], (None, None, None))
        same = set(f['shots']) <= set(shots or ()) if kind == 'sheet' else f['shots'] == shots and f['codes'] == codes
        if f['kind'] != kind or not same or f['path'] in seen:
            wrong.append(f['path'])
            continue
        seen.add(f['path'])
        if kind == 'sheet':
            shown.update(f['shots'])
        elif kind == 'clip' and not clips[shots[0]][1] <= f['frames'] <= clips[shots[0]][2]:
            short.append(shots[0])
    lost = {kind: sorted(shots[0] if kind != 'sheet' else Path(path).stem for path, (k, shots, _) in right.items() if k == kind and path not in seen)
            for kind in ('crop', 'sheet', 'clip')}
    unseen = sorted({shot for shots in sheets.values() for shot in shots} - shown)
    return ['%s %s' % (what, ', '.join(which)) for what, which in (
        ('no full-size picture of', lost['crop']), ('not on a sheet:', unseen), ('no sheet', lost['sheet']), ('no clip', lost['clip']),
        ('wrong length:', short), ('not what the plan puts there:', wrong)) if which]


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


def find_up(name):
    """A file of the checkout this script is in."""
    path = next((p / name for p in Path(__file__).resolve().parents if (p / name).is_file()), None)
    if path is None:
        raise Refused('no %s above this script' % name)
    return path


def load_plan():
    return json.loads(find_up('godot/bench/where_ryan_plays.json').read_text(encoding='utf-8'))


def build(raw, out, commit, ffmpeg, plan=None):
    if not FULL_SHA.fullmatch(commit or ''):
        raise Refused('pass the full 40-character commit, got %r' % (commit or ''))
    desk = packet_folder(out)
    plan = plan or load_plan()
    if plan['sheet'] != {'width': SHEET_W, 'max_height': SHEET_MAX_H}:
        raise Refused('where_ryan_plays.json asks for sheets that are not %d wide and at most %d tall' % (SHEET_W, SHEET_MAX_H))
    packet = Packet(raw, desk, commit, plan, ffmpeg)
    packet.make_folders()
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
    for folder in packet.folders.values():
        folder.check()   # the list below speaks for what is in them
    packet.folders['desk'].create('packet.json', (json.dumps({
        'schema': 1, 'issue': plan['issue'], 'commit': commit, 'complete': complete,
        'made': datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ'), 'groups': packet.groups, 'files': packet.files,
    }, indent=2) + '\n').encode('utf-8'))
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
        if path.stat().st_nlink != 1:
            raise ValueError('%s is also a file somewhere else (a hard link)' % row['path'])
        if hashlib.sha256(path.read_bytes()).hexdigest() != row['sha256']:
            raise ValueError('%s changed after the packet was made' % row['path'])
        if row['kind'] != 'clip':
            tools.verify(path)
    missing = ['%s: not a group of the plan' % f['path'] for f in packet['files'] if f['group'] not in {row['id'] for row in plan['groups']}]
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
