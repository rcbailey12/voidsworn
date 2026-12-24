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
from bisect import bisect
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
from datetime import datetime, timezone
from functools import lru_cache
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


# The seats that review here. The most exact name in a header is the reviewer ("Codex Astra" is Astra).
SEATS = ('Artoo', 'Astra', 'Neon', 'Opus', 'Fable', 'Sonnet', 'Muse', 'Rey', 'DeepSeek', 'Gemini', 'Claude', 'Codex', 'Board')
SEAT = re.compile(r'\b(%s)\b' % '|'.join(SEATS), re.I)
REVIEW_WORD = re.compile(r'\b(re-?|cross-?)?(review(ed)?|verdict|look|audit)\b', re.I)
VISUAL = re.compile(r'\b(visuals?|look|pictures?|screenshots?|clips?|audio|sound)\b', re.I)
# Hold words. Two or more words (TWO) hold in any case. The single ones (LOUD) and HOLD itself (PAUSE) are also everyday
# English, so they hold in capitals, or in any case where a verdict is said.
TWO = r"FIX[\s_-]+FIRST|REQUEST(?:ING)?[\s_-]+CHANGES|CHANGES[\s_-]+REQUESTED|APPROVE[\s_-]+WITH[\s_-]+CHANGES" \
      r"|(?:DO[\s_-]+NOT|DON['\u2019]?T)[\s_-]+MERGE|COMBINE[\s_-]+FIRST|CODE[\s_-]+FAIL(?:ED|S)?"
LOUD = r"BLOCK(?:ING|ED|S|ERS?)?|VETO(?:ED|ES)?|REJECT(?:ED|S|ING|ION)?|FIX(?:ES[\s_-]+FIRST|(?:ES)?[\s_-]+NEEDED)|NOT[\s_-]+(?:READY|APPROVED)" \
       r"|NO[\s_-]+(?:AUTO[\s_-]+)?(?:MERGE|LAND|CARRY|GO)(?![\s_-]+CONFLICT)" \
       r"|(?:NOT|DON['\u2019]?T|CAN['\u2019]?T|CANNOT|NEVER)(?:[\s_-]+\w+){0,2}[\s_-]+(?:MERGE|LAND|APPROVE|CARRY)"
PAUSE = r'HOLD|HELD'
ANY_HOLD = r'(?<!\w)(?:' + '|'.join((TWO, LOUD, PAUSE)) + r')\b'
START = r'(?<!\w)(?<!\w\.)(?<![Nn][Oo][Nn][\s-])(?<!NOT\s)'   # not the table in "r.TB.BLOCKING[kind]", and not "NON-BLOCKING"
# A comment that opens with the Board is the Board's own word, whichever seat holds the chair: "## Board", "Board Chair (T3 Neon): ..."
BOARD = re.compile(r'\W*(?:the\s+)?(?:board(?:\s+chair)?|chair)\b(?:\s*\([^)]*\))?', re.I)
POINT = r'^\W*(?:\d+[.)]\W*)?(?:P\d\W+)?'   # the start of a line, its bullet or its number
VERDICT_SPOT = r'(?:^|[:|(]|\bverdict\b|\bstill\b)[\s:|(]*'
SAID = r'''(?:\b(?:verdict|decision|outcome)\b(?:\s*\([^)]*\))?|\b(?:I|we|board|chair)\s+(?:(?:still|now)\s+)*(?:says?|votes?|recommends?)\b)''' \
       r'''(?:[\s:|="'(*-]|\b(?:I|we|say|vote|for|to|it|this|is|still|now|an?|the|my)\b){0,12}'''
NUMBER = r'(?:#|\bpr\s+|\bpull\s+request\s+)\d+\W*'
STAYS = r'(?:\s*\b(?:pr|pull\s+request|head|is|stays|goes|remains|still|now|open|kept|put)\b)*\s*'
HOLDS = (re.compile(START + '(' + TWO + '|' + LOUD + r')\b'),
         re.compile(r'(?<!\w)(' + TWO + r')\b', re.I),
         re.compile('(?:' + POINT + '|' + VERDICT_SPOT + ')' + START + r'(BLOCKING|VETO)\b', re.I),                    # "- Blocking: the wake"
         re.compile(SAID + '(' + LOUD + '|' + PAUSE + r'|FAIL(?:ED|S)?)\b', re.I),                                     # "Verdict: hold", "I say reject"
         re.compile(r"\b(?:I|let(?:'?s|\s+us))\s+(?:(?:still|now|must|will|would|have\s+to)\s+)*(VETO|REJECT|BLOCK|HOLD(?=\s+(?:this|it|the)\b|\W*$))\b", re.I),
         re.compile(r'(?:^\W*|\b(?:this|it)\s+is\s+)(NOT\s+(?:YET\s+)?(?:AN?\s+)?(?:CODE\s+)?PASS)\b', re.I),
         # HOLD is also what a button says, and a mission's name
         re.compile(r'(?<![\w-])(?<!\w\.)(' + PAUSE + r')\b(?!\s+(?:THE\s+STATION|(?i:buttons?|labels?|keys?|texts?|orders?|icons?|captions?))\b)'),
         # "Hold: the wake", "this is on hold", "keep it on hold", "Board hold"
         re.compile('(?:' + POINT + r'(?=hold\s*(?::|$))|(?:^\W*|:\s*|(?:\b(?:this|it)\b|' + NUMBER + ')' + STAYS +
                    r'|\b(?:keep|put|putting|leave)\s+(?:(?:this|it)\s+)?)\bon\s+|^' + BOARD.pattern + r'\W+)(hold|(?:block|reject|fail)(?:ed)?(?=\W*$|:))\b', re.I))
OTHER = re.compile('(' + NUMBER + ')' + STAYS + r'(?:\bon\s+)?$', re.I)   # "#3077 stays open on HOLD" holds 3077
# The only sentences that name a hold and do not give one: they say in full that there is none, or that it is over. Any other
# sentence with a hold word in it is a hold, however it is put ("I say FIX FIRST", "BLOCKING: no validation").
WHAT = r'(?:\s+(?:verdicts?|items?|findings?|issues?|blockers?|holds?|reviews?))?'
OLDER = r'(?:(?:earlier|prior|previous|old|last|blind|review|R\d+|\d+)\s+)*'
TAKEN_BACK = r'withdrawn|retracted|rescinded|revoked|superseded|cancell?ed'
OVER = re.compile(r'(?:' + BOARD.pattern + r'\s*:)?\W*(?:'
    r'(?:[\w ]{0,30}[:|]\W*)?' + ANY_HOLD + WHAT + r'\W*(?:none|nothing|no|n/?a|0)(?:\s+(?:found|left|open|remaining))?'            # BLOCKING: none
    r'|(?:no|0|zero)\s+(?:(?:open|new|other|remaining)\s+)*' + ANY_HOLD + WHAT + r'(?:\s+(?:found|left|open|remain|remaining))?'   # no BLOCKING items
    r'|(?:this|it)\s+(?:pass\s+|verdict\s+|review\s+)?(?:supersedes|replaces|lifts|clears|withdraws)\s+(?:my|the|our|all)\s+' + OLDER + ANY_HOLD + WHAT +
    r'|(?:(?:the|all|both|my|our)\s+)*' + OLDER + ANY_HOLD + WHAT + r'\s+(?:is|are|was|were)\s+(?:(?:all|both|now)\s+)*'
    r'(?:gone|done|fixed|closed|cleared|resolved|lifted|addressed|' + TAKEN_BACK + ')'                  # the R1 FIX FIRST items are fixed
    r'|' + BOARD.pattern + r'\s+hold\s+(?:is\s+|was\s+)?(?:now\s+)?(?:lifted|cleared|released|over)(?:\s+(?:at|on)\s+[0-9a-f]{7,40})?'
    r')[^\w?]*', re.I)
# In a comment that is no review, gives no pass, and is no seat's own or the Board's, a hold counts where a line gives it as the
# verdict: it opens the line or its numbered point, or follows a short label ("Code verdict (R4): FIX FIRST", "| Captures | FIX FIRST |").
VERDICT_LABEL = re.compile(r"[\W_]*(?:\d+[.)]\W*)?(?:P\d\W+)?(?:[\w .,&/()#'\u2019+-]{0,60}(?:[:|]|\b(?:verdict|decision|status|result)\b(?:\s+is)?)[\W_]*)?", re.I)
I_SAY = re.compile(r'\b(?:I|we)\s+(?:(?:still|now)\s+)*(?:say|vote|recommend)\b|\b(?:this|it)\s+(?:is|stays|remains)\b|\bstill\b', re.I)
OPENS = re.compile(r'\W*(?:(?:codex|t3)\s+)?(?:%s)\b[\s\d.]*(?:\([^)]*\))?\W*(?:[:|,]|$)' % '|'.join(SEATS), re.I)   # "Neon: ...", "Astra 5.6 (R4), ..."
# MERGE and APPROVE are not here: permission to merge is not a code review.
PASS_WORDS = re.compile(r'\b(CODE PASS)\b|' + VERDICT_SPOT + r'(PASS)\b', re.I)
# A pass taken back. In the comment that gives the pass, any word of the first row counts, unless its whole sentence is about a
# hold. The others are also everyday English (ships withdraw, a tween is cancelled). The second row needs "I" before it or the pass
# in its sentence, the third needs the pass.
WITHDRAWN = re.compile(r'\b(' + TAKEN_BACK + r'|withdrew|taken\s+back|not\s+an?\s+(?:code\s+)?pass\s+any\s*(?:more|longer)|I\s+no\s+longer\s+(?:pass|stand|approve))\b', re.I)
WITHDRAWS = re.compile(r'\b(withdraw(?:s|ing|als?)?|retract(?:s|ing|ions?)?|rescind(?:s|ing)?|revok(?:es?|ing)|t(?:akes?|aking|ook)\s+(?:(?:it|this|that|my\s+\w+)\s+)?back)\b', re.I)
VOIDS = re.compile(r'\b(cancel(?:s|l?ing)?|no\s+longer|void(?:ed|s)?|invalid(?:ated)?|disregard|ignore)\b', re.I)
PASS_NAMED = re.compile(r'\bcode[\s_-]+pass\b|\bthe\s+(?:(?:above|earlier|last|previous|old|R\d+)\s+)*(?:pass|verdict|approval)\b'
                        r'|\b(?:my|this|our|\w+[\'\u2019]s)\s+(?:[\w.]+\s+){0,3}(?:pass|verdict|approval)\b|\b(?:my|this)\s+(?:[\w.]+\s+){0,2}review\s+(?:is|was|has)\b', re.I)
I_DO = re.compile(r'\bI\s+(?:\w+\s+){0,2}$')
ASIDE = re.compile(r'</?\w+>|[][<>-]|\b(?:code[\s_-]+pass|pass|verdict|update|status|correction|edit|i|hereby|my|this|it|the|is|was|now|has|been)\b', re.I)
# A short commit has a letter and a digit: a run number, a comment number or a date is never one.
FULL, SHORT = re.compile(r'\b[0-9a-f]{40}\b'), re.compile(r'\b(?=[a-f]*\d)(?=\d*[a-f])[0-9a-f]{7,39}\b')
# All a passing header may hold besides the seat, one commit and the verdict. Anything else ("pending", "old", "base") and
# it is not a plain pass.
PLAIN = re.compile(r'\b(?:pull request|pr|issue|refs?)\s*#?\d+\b|\b(blind|technical|code|independent|final|(re-?|cross-?)?review(ed)?|verdict|via'
                   r'|antigravity|chair|r\d+|round|low|med|medium|high|xhigh|max|at|on|for|to|the|exact|head|commit|sha|pinned|pull request|pr|issue|refs?)\b'
                   r"|['\u2019]s\b|#\d+|\b\d{1,2}(\.\d+)*\b|[\s()|,.:;]+", re.I)


@lru_cache(maxsize=4)
def breaks(line):
    return [0] + [m.end() for m in re.finditer(r'[.;!?](?=\s)', line)] + [len(line) + 1]


def sentence(line, at):
    """The (start, end) of the sentence that the place at is in."""
    after = bisect(breaks(line), at)
    return breaks(line)[after - 1], breaks(line)[after]


def live_holds(line, number=0):
    """The holds this line gives, as matches with the hold word in group 1. number is this pull request: a HOLD said of another
    number is that one's."""
    for pattern in HOLDS:
        for hold in pattern.finditer(line):
            other = OTHER.search(line[:hold.start(1)]) if re.fullmatch(PAUSE, hold[1], re.I) else None
            if not (other and int(re.search(r'\d+', other[1])[0]) != number or OVER.fullmatch(line[slice(*sentence(line, hold.start(1)))])):
                yield hold


def taken_back(lines):
    """Every (line, match, sentence) that takes a pass back."""
    for line in lines:
        names = {}   # each sentence is searched once, however many of these words it holds
        for word in (word for row in (WITHDRAWN, WITHDRAWS, VOIDS) for word in row.finditer(line)):
            at, before, after = sentence(line, word.start()), line[max(0, word.start() - 60):word.start()], line[word.end():word.end() + 9]
            if at not in names:
                names[at] = PASS_NAMED.search(line, *at), OVER.fullmatch(line[slice(*at)])
            headed = word[1].lower() == 'withdrawal' and re.search(r'(?:^|[:|])\W*$', before) and re.match(r'\W*(?:$|:)', after)   # "Withdrawal: ..."
            mine = word.re is WITHDRAWN or word.re is WITHDRAWS and (headed or I_DO.search(before))
            if (mine or names[at][0]) and not names[at][1]:
                yield line, word, line[slice(*at)]


def withdrawal(lines, given):
    """(reviewer, kind, 'withdrawn', commits) for a comment that takes a pass back, or None. given is the pass it gives itself.
    Where it gives none, the sentence has to name the pass, or be all the line has to say ("Neon blind review R5: withdrawn",
    "Update: retracted.", "Superseded by PR #9"). A line such as "Superseded probes are gone" is about something else. The Board,
    or a comment that names no reviewer or several, takes back everyone's: the reviewer is then ''."""
    first = lines[0]
    for line, word, said in taken_back(lines):
        if given and given[2]:
            return given[0], given[1], 'withdrawn', given[3]
        bare = ASIDE.sub(lambda m: ' ' * len(m[0]), line)
        commits = pinned_to(bare, word, '' if line is first else first)
        if given:   # not a plain pass, so its commits may be any it talks about, and a bare PASS may be either kind
            return given[0], given[1] if VISUAL.search(first) else 'code', 'withdrawn', commits
        alone = not plain_rest(bare[:word.start()]) and re.match(r'\W*(?:$|[^\w\s]|(?:by|at|on|see|for|as|because|until|pending|it|this|pass)\b)', line[word.end():], re.I)
        if alone or PASS_NAMED.search(said) or re.search(r'\bPASS(?:ED)?\b', said):
            seats = {name.title() for name in SEAT.findall(first + ' ' + said)}
            return seats.pop() if len(seats) == 1 and seats != {'Board'} else '', 'code', 'withdrawn', commits


SEEN = r'(?:visuals?|look|pictures?|images?|screenshots?|clips?|audio|sounds?)'
NOT_SCOPE = re.compile(r'(?<![\w./\\-])[\w./\\-]+\.(?:gd|py|js|json|tscn|bat|ps1|png|md)\b|\blook_(?![\s_-]*(?:only|review))\w+|\bread[\s_-]only\b', re.I)   # look_bench, read-only
ONLY_LOOKED = re.compile(
    r'\b(?:visually|' + SEEN + r')(?: \w+){0,2}? only\b'                                                 # visual only, visual review only
    r'|(?<!the )\b(?:only|just|purely|solely) (?:visually|(?:(?:at|the|looked|checked|reviewed|judged|on) ){0,3}' + SEEN + r')\b'   # only looked at the pictures
    r'|^\W*(?:review )?(?:scope|kind|type|mode|coverage)\W+' + SEEN + r'\b(?!.*(?:\band|[+&,/]) *(?:the )?code\b(?! (?:not|was|is|excluded|unread)))'   # Scope: visual (no code)
    r'|\b(?:limited|restricted|confined) to (?:the )?' + SEEN + r'\b'
    r'|\b(?:not|no|without) (?:an? |any )?code review\b|\bcode (?:was |is )?(?:not|never) (?:read|reviewed|checked)\b'
    r"|\b(?:not|never|didn['\u2019]?t|haven['\u2019]?t) (?:read|reviewed?|checked?) (?:the |any )?code\b", re.I)


def only_looked(line):
    """'Visual review only', 'Scope: visual_only' and the like, on any line, limits the whole comment to the pictures. Spaces,
    hyphens and underscores are all one here."""
    return ONLY_LOOKED.search(re.sub(r'[\s_-]+', ' ', NOT_SCOPE.sub(' x ', line)))


def plain_rest(text):
    """What is left of a header once everything a plain verdict may say is taken out."""
    return PLAIN.sub('', SEAT.sub('', FULL.sub('', text)))


def commits_in(text):
    return set(FULL.findall(text.lower())) | set(SHORT.findall(text.lower()))


def only_plain(text):
    """Nothing here but the plain words of a header. A branch, a second hold word and one aside before "at" are plain too."""
    return not plain_rest(re.sub(r'(?i)\b(?:codex|muse|work|opus|neon|claude)/[\w-]+|[@/]|^\s*\([^()]*\)(?=\s+at\b)|' + ANY_HOLD, '', VISUAL.sub('', text)))


def one_round(text):
    """False when text names two rounds ("R5 (R4 head X)"): then its commit may be the earlier one's."""
    return len(set(re.findall(r'\br\d+\b', text.lower()))) < 2


def pinned_to(line, hold, heading=''):
    """The commit a hold is for: the one right after it ("FIX FIRST at X", "FIX FIRST on opus/issue-1 at X"), else those in the
    plain label right before it ("Head X: FIX FIRST"). It is in the same sentence and the same round. A commit, a link or a
    number anywhere else on the line is only talked about, and an empty set means the hold is for every head. A line that gives
    no round before its hold is in the heading's."""
    before, after = line[:hold.start(1)].lower(), line[hold.end(1):].lower()
    so_far = before if re.search(r'\br\d', before) else heading + ' ' + before
    named = re.match(r'((?:(?![.;]\s|(?<!head)(?<!commit)(?<!sha):).)*?)(?<![/-])(%s|%s)(?!\s+\w|[/-])' % (FULL.pattern, SHORT.pattern), after)
    if named and only_plain(named[1]) and one_round(so_far + named[1]):
        return {named[2]}
    label = re.split(r'[.;]\s', before)[-1]
    if re.search(ANY_HOLD, label, re.I) or not one_round(before) or not only_plain(SHORT.sub('', label)):
        return set()
    return commits_in(label)


def reviewer(before, line):
    """The seat named before the verdict, or right after one that opens the line. A name further on is only mentioned."""
    if BOARD.match(line):
        return 'Board'
    named = {name.title() for name in SEAT.findall(before.strip(' :|(') or line)}
    return next((name for name in SEATS if name.title() in named), '')


def read_pass(lines, bare):
    """(reviewer, kind, plain, commits) of the pass this comment gives, or None. Everything from the first line down to the
    verdict has to be plain, so no line in between ("Lint: PASS", "Visual review only") can be skipped over."""
    end = 0
    if bare:
        end = next((i for i, line in enumerate(lines) if re.search(r'\bCODE PASS\b', line, re.I)),
                   next((i for i, line in enumerate(lines) if PASS_WORDS.search(line)), 0))
    text = ' : '.join(lines[:end + 1])
    word = PASS_WORDS.search(text)
    if not word or (text[:word.start()].strip() and not REVIEW_WORD.search(text)):
        return None
    seat = reviewer(lines[0] if end else text[:word.start()], text)
    if not seat:
        return None
    at = word.span(1) if word[1] else word.span(2)
    rest, named = text[:at[0]] + ' ' + text[at[1]:], set(FULL.findall(text.lower()))
    look = VISUAL.search(text) or not word[1] or any(only_looked(line) for line in lines)   # a bare PASS is the visual verdict
    plain = len(named) == 1 and not plain_rest(VISUAL.sub('', rest) if look else rest)
    return seat, 'visual' if look else 'code', plain, named


def read_verdict(body, number=0):
    """(reviewer, 'code' or 'visual', 'hold', 'withdrawn', 'pass' or 'unclear', commits) for a review, else None. The whole
    comment is read: a hold on any line beats a pass on any other, so does a pass taken back, and doubt never passes. A hold with
    no commit has an empty set. A withdrawal with no reviewer takes back everyone's pass."""
    text = re.sub(r'(?ms)^\s*<!--.*?-->[ \t]*$', '', re.sub(r'[\u00ad\u200b-\u200f\u2060\ufeff]', '', body or ''))   # no letters that cannot be seen
    # bold, italics and code marks go, and every kind of hyphen is one
    lines = [re.sub(r'^[#\s]+|[*`]|(?<!\w)_+|_+(?!\w)', '', re.sub(r'[\u2010-\u2015]', '-', line)).strip() for line in text.splitlines()]
    lines = [re.sub(r'[\s:|(]{9,}', ' | ', line) for line in lines if line] or ['']   # a long run of separators is slow to search
    first = lines[0]
    named, plain = SEAT.search(first), not plain_rest(re.sub(ANY_HOLD, '', VISUAL.sub('', first)))
    review = REVIEW_WORD.search(first) and (named or plain)
    given = read_pass(lines, review and named and plain)   # below a heading a pass is read only when the heading is plain
    sure = given and given[1:3] == ('code', True)
    heard, holds = review or named and plain or OPENS.match(first) or given or re.search(r'\b(?:board|chair)\b', first, re.I), []
    for line, hold in ((line, hold) for line in lines for hold in live_holds(line, number)):
        before = I_SAY.sub('', line[:hold.start(1)]).strip()
        # Any hold counts in a review, in a comment that gives a pass, below or after a seat's name, and where the first line has
        # the Board in it. Elsewhere it has to be the line's verdict ("Neon: FIX FIRST").
        if not (heard or VERDICT_LABEL.fullmatch(before) or SEAT.search(before) and not plain_rest(before) or line is first and REVIEW_WORD.search(first)):
            continue
        commits = pinned_to(line, hold, '' if line is first else first)
        if line is first:
            holds.append((reviewer(before, first), before or first, commits))
        elif not (sure and commits and not any(full.startswith(c) for c in commits for full in given[3])):   # else it is an older commit's
            # A plain first line names the commit under review. One with more words may name an earlier round's.
            who = reviewer(first, first) or (reviewer(before, line) if re.match(r'\W*' + SEAT.pattern, line, re.I) else '')   # or the line's own
            holds.append((who, first, commits or (commits_in(first) if plain and one_round(first) else set())))
        if holds and holds[-1][0] and not holds[-1][2]:
            break   # it holds every head already, and nothing further down changes that
    if holds:
        look = all(VISUAL.search(where) for _, where, _ in holds)   # by the heading alone: a picture pass must not lift a code hold
        commits = set() if any(not c for *_, c in holds) else set().union(*(c for *_, c in holds))
        return next((seat for seat, *_ in holds if seat), 'a reviewer with no name'), 'visual' if look else 'code', 'hold', commits
    return withdrawal(lines, given) or given and (given[0], given[1], 'pass' if given[2] else 'unclear', given[3])


def standing_verdicts(sha, comments, reviews, number=0):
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
        verdict = read_verdict(note.get('body'), number)
        if state == 'CHANGES_REQUESTED':
            standing['GitHub review', 'code'] = 'hold'
        if verdict is None:
            continue
        seat, kind, word, commits = verdict
        commits = commits or ({on} if on else set())
        about = not commits or any(sha.startswith(commit) for commit in commits)
        if word == 'hold':
            # A hold on another commit does not count here, unless its text or GitHub's own pin names this one after all.
            if about or on == sha or sha[:7] in note['body'].lower():
                standing[seat, kind] = 'hold'
        elif word == 'withdrawn':
            if about:
                for who in [who for who, had in standing.items() if had == 'pass' and seat in ('', who[0]) and kind in ('code', who[1])]:
                    del standing[who]
                notes.append('%s was taken back, or has a word like withdrawn or superseded in it. Post the plain line again by itself'
                             % (seat + "'s pass" if seat else 'every earlier pass'))
        elif about:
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
                                       api(f'repos/{REPO}/pulls/{number}/reviews?per_page=100', 'list'), number)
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


def create(path, data):
    """Writes a file that must not be there yet, so a hard link or symlink put in its place is refused and never written through."""
    try:
        with open(path, 'xb') as new:
            new.write(data)
    except FileExistsError:
        raise Refused('%s was already there: something else is writing in this job folder' % path)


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

    @contextmanager
    def making(self):
        """A new folder in the job folder, gone again afterwards. Tools that overwrite, like ffmpeg, only ever write in here."""
        with tempfile.TemporaryDirectory(prefix='making_', dir=self.desk.parent, ignore_cleanup_errors=True) as new:
            yield Path(new)

    def place(self, kind, name):
        """Where a packet file goes. Its folder must really be this packet's own, and the name must stay in it."""
        return inside(job_folder(self.desk.parent, kind), name)

    def publish(self, made, path):
        """Copies a finished file, and its stamp record if it has one, to a place in the packet where nothing is yet."""
        side = self.tools.sidecar(made)
        create(path, made.read_bytes())
        if side.is_file():
            create(self.tools.sidecar(path), side.read_bytes())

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
    desk.mkdir(parents=True, exist_ok=True)
    for name in ('sheets', 'crops', 'clips'):
        job_folder(out, name).mkdir()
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
    create(inside(job_folder(out), 'packet.json'), (json.dumps({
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
