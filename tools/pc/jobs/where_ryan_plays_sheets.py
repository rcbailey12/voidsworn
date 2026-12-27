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
from bisect import bisect, bisect_left
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
from datetime import datetime, timezone
from functools import lru_cache
import hashlib
import html
from itertools import chain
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


# The seats that review here. The most exact name in a header is the reviewer ("Codex Astra" is Astra).
SEATS = ('Artoo', 'Astra', 'Neon', 'Opus', 'Fable', 'Sonnet', 'Muse', 'Rey', 'DeepSeek', 'Gemini', 'Claude', 'Codex', 'Board')
SEAT = re.compile(r'\b(%s)\b' % '|'.join(SEATS), re.I)
REVIEW_WORD = re.compile(r'\b(re-?|cross-?)?(review(ed)?|verdict|look|audit)\b', re.I)
VISUAL = re.compile(r'\b(visuals?|look|pictures?|screenshots?|clips?|audio|sound)\b', re.I)
# Hold words. Two or more words (TWO) hold in any case. The single ones (LOUD) and HOLD itself (PAUSE) are also everyday
# English, so they hold in capitals, or in any case where a verdict is said.
TWO = r"FIX[\s_-]+FIRST|REQUEST(?:ING)?[\s_-]+CHANGES|CHANGES[\s_-]+REQUESTED|APPROVE[\s_-]+WITH[\s_-]+CHANGES" \
      r"|(?:DO[\s_-]+NOT|DON['\u2019]?T)[\s_-]+(?:(?:EVER|YET)[\s_-]+)*(?:(?:(?:ENABLE|ARM|USE|SET|QUEUE|REQUEST|START|ALLOW|TURN[\s_-]+ON)[\s_-]+)?AUTO[\s_-]*)?MERGE|COMBINE[\s_-]+FIRST|CODE[\s_-]+FAIL(?:ED|S)?"
LOUD = r"BLOCK(?:ING|ED|S|ERS?)?|VETO(?:ED|ES)?|REJECT(?:ED|S|ING|ION)?|FIX(?:ES[\s_-]+FIRST|(?:ES)?[\s_-]+NEEDED)|NOT[\s_-]+(?:READY|APPROVED)" \
       r"|NO[\s_-]+(?:AUTO[\s_-]*)?(?:MERGE|LAND|CARRY|GO)(?![\s_-]+CONFLICT)" \
       r"|(?:NOT|DON['\u2019]?T|CAN['\u2019]?T|CANNOT|NEVER)(?:[\s_-]+\w+){0,2}[\s_-]+(?:(?:AUTO)?MERGE|LAND|APPROVE|CARRY)"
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
         re.compile('(?:' + POINT + '|' + VERDICT_SPOT + ')' + START + r'(BLOCKING|VETO|BLOCKERS?(?=\s*:))\b', re.I),                    # "- Blocking: the wake"
         re.compile(SAID + '(' + LOUD + '|' + PAUSE + r'|FAIL(?:ED|S)?)\b', re.I),                                     # "Verdict: hold", "I say reject"
         re.compile(r"\b(?:I|let(?:'?s|\s+us))\s+(?:(?:still|now|must|will|would|have\s+to)\s+)*(VETO|REJECT|BLOCK|HOLD(?=\s+(?:this|it|the)\b|\W*$))\b", re.I),
         re.compile(r'(?:^\W*|[:|(]\s*|[.;!?]\s+|\b(?:this|it|verdict|decision)\s+(?:is|stays|remains)\s+|' + SAID +                  # "Verdict: not a code pass"
                    r')(NOT\s+(?:YET\s+)?(?:AN?\s+)?(?:CODE[\s_-]+)?PASS|NO\s+CODE[\s_-]+PASS)\b', re.I),
         re.compile(r'(?:^|[.;!?:|]\s)\W*(?:(?:my|the|this|a|is|verdict)\b\W*){0,12}(conditional\s+(?:code\s+)?pass|(?:code\s+)?pass\b\W*(?:(?:is|now|only)\s+)*(?:conditional|withheld|pending|once|after|if|when|provided|unless|until))\b', re.I),   # "CODE PASS once the wake is fixed"
         # HOLD is also what a button says, and a mission's name
         re.compile(r'(?<![\w-])(?<!\w\.)(' + PAUSE + r')\b(?!\s+(?:THE\s+STATION|(?i:buttons?|labels?|keys?|texts?|orders?|icons?|captions?))\b)'),
         # "Hold: the wake", "this is on hold", "keep it on hold", "Board hold"
         re.compile('(?:' + POINT + r'(?=hold\s*(?::|$))|(?:^\W*|:\s*|(?:\b(?:this|it)\b|' + NUMBER + ')' + STAYS +
                    r'|\b(?:keep|put|putting|leave)\s+(?:(?:this|it)\s+)?)\bon\s+|^' + BOARD.pattern + r'\W+)(hold|(?:block|reject|fail)(?:ed)?(?=\W*$|:))\b', re.I))
# "#3077 stays open on HOLD" holds 3077. It is said in one sentence, with a verb: "Refs #3077. HOLD" and "#3077: HOLD" hold this one.
OTHER = re.compile(r'(?:#|\b(?:pr|pull\s+request|issue)\s+)(\d+)\)?(?:\s+(?:is|stays|goes|remains|still|now|open|kept|put|on))+\s+$', re.I)
# One of these is a decision in any case when it is all a sentence says ("Hold.", "Board: Cannot merge", "This PR is not ready yet.").
# In the middle of a sentence it is everyday English, and only a comment that decides something is read for them. "It holds" is
# not here: it says that something is true. "Not merged" is not either: a status note says it.
NOT = r"(?:(?:can|do|does|did|should|must|will|would|could)\s+not|cannot|(?:ca|ai|do|does|did|should|must|wo|would|could|is|are|was)n['\u2019]?t|never|not)"
FILLER = r'%s|chair|t3|final(?:ly)?|verdict|decision|result|status|outcome|overall|update|correction|edit|my|call|for|from|now|still|sorry' \
         r'|this|it|is|on|i|m|s|re|am|we|are|be|the|an?|review|r\d+|let|us|have|has|must|would|vote|pr|pull|request|merg(?:e|ing)|head|branch|commit|to|as|stays?|remains?|should(?=\s+(?:be|wait)\b)|\d+' % '|'.join(SEATS)
LEAD = r'(?:\W|\b(?:' + FILLER + r'|so|then|please)\b)*?(?<!\w)'
MORE = r'(?:\s+(?:this|that|it|here|head|pr|commit|one|off|on|the|to|go|be|run|use|for|from|me|enough|review|before|a|r\d+|author|back' \
       r'|(?:auto[\s-]?)?merg(?:e|ed|ing)|land(?:ed|ing)?|captur(?:e|ing))\b)*'
ENDS = r'\W*$|\s*[;|]|\s*:(?!\W*(?:none|nothing|no|n/?a|0|lifted|cleared|released|over|gone|done|fixed)\b)|\s+(?:yet|for\s+now|until|pending|because|please|again|at)\b'
FIRM = '|'.join((   # also with a comma after it: "Not ready, the wake is off"
    r'hold(?:ing)?|held|stop(?:ped)?|unacceptable|incomplete|no\s*-?go|(?<=\bthis )blocks|(?:block|reject|veto)(?:ed|ing)?',
    r'(?!not\s+(?:yet\s+)?(?:merg|land)ed)' + NOT + r'\s+(?:(?:yet|be|auto|enable|arm|use|safely|ever|now|still|an?|code|quite|going|to)[\s-]+)*(?:(?:auto)?merg(?:ed?|ing|eable)|land(?:ed|ing)?|approv(?:ed?|ing)'
    r'|carry|pass(?:ed|ing)?|capture|ship|ready|acceptable|complete|good|ok(?:ay)?|done|finished|safe|clear(?:ed)?)',
    r'no\s+auto[\s-]*merge|(?:pause|disable|cancel|disarm|turn\s+off)\s+(?:the\s+)?auto[\s-]?merge|(?:turn|switch|keep|leave)\s+(?:the\s+)?auto[\s-]?merge\s+(?:off|disabled|paused)|auto[\s-]?merge\s+(?:(?:must|should|has\s+to|needs\s+to)\s+(?:be|stay|remain)\s+(?:off|disabled|paused|cancell?ed)|(?:is|must|should|may)\s+not\s+(?:allowed|safe|ok(?:ay)?|run|happen|land|merge))|no\s+(?:code\s+)?(?:approval|pass)|(?:code\s+)?(?:pass|approval|merge)\s+(?:is\s+|was\s+)?(?:denied|refused|withheld|not\s+given)|withholding\s+(?:(?:my|the|code)\s+)*(?:pass|approval)',
    r'(?:[1-9]\d*|one|two|three|there(?:\s+(?:is|are))?)(?:\s+(?:an?|one|two|three|still|open|new|more))*\s+blockers?(?:\s+(?:left|open|remains?|remaining))?'))
SOFT = '|'.join((
    r"fail(?:s|ed|ing)?|nack|not\s+yet|(?:do\s+not|don['\u2019]?t|(?:must|should)(?:\s+not|n['\u2019]?t)|never)\s+(?:run|use)|hold(?:ing)?\s+for\s[^,;]{0,60}?\bfix(?:es)?|want\s+changes",
    r'(?:send(?:ing)?|sent|return(?:ed|ing)?)\s+(?:(?:it|this)\s+)?(?:back|to\s+(?:the\s+)?author)|back\s+to\s+(?:the\s+)?author',
    r'needs?\s+(?:(?:an?|more|some|further|another|small|the|real)\s+)*(?:(?:re-?)?work|fix(?:es|ing)?|changes?|look|round)|(?:fix(?:es)?|changes?|(?:re-?)?work|re-?review)\s+(?:(?:is|are)\s+)?(?:needed|required)',
    r'fix(?:es)?\s+(?:(?:this|it|these|them)\s+)?(?:first|before\s+(?:(?:the|we|any|it)\s+)?(?:merg(?:e|ing)|land(?:s|ing)?|captur(?:e|ing)))',
    r'needs?\s+(?:an?\s+)?(?:(?:new|fresh|another|full)\s+|re-?\s?)review|review\s+again|(?:(?:all|both|the)\s+)*reviews?\s+(?:(?:is|are)\s+)?reset|reset(?:ting)?\s+(?:(?:all|both|the)\s+)*reviews?'))
LAST = '|'.join((   # and nothing after it
    r'denied|declined?|refused?|nope|no(?:\s+from\s+me)?|wait(?:\s+(?:for|until)(?:\s+[^\s,;]+){1,4}?)?', r'(?:open|new|remaining)\s+blockers?\b(?!\W*(?:none|no|0)\b).{0,80}'))
STOP = '(?:' + FIRM + ')' + MORE + r'(?=,\s|' + ENDS + ')|(?:' + SOFT + ')' + MORE + '(?=' + ENDS + ')|(?:' + LAST + r')(?=\W*$)'
BARE = re.compile(LEAD + '(' + STOP + ')', re.I)
# The same stops after other words of their sentence: "The test failed, so please hold this PR." (R4 on PR 4629). Each starts after a mark
# or a joining word (OPENER), and no run of fillers passes over one, so no word is read twice. An order that names what it stops may
# follow "I think we should" too, and anything may follow it ("Hold this PR while I look").
TARGET = r'(?:this(?=\s*(?:$|[^\w\s]|(?:yet|and|until|till|before|while|as|now|because|since|so|for|if|or|again|please)\b))|(?:(?:this|the|your)\s+)?(?:(?:pr|pull\s+request)(?:\s+#?\d+)?|auto[\s-]?merge|merg(?:e|ing)|landing|batch)\b|this\s+(?:head|branch|commit|change|one)\b|#\d+\b)' \
         r"(?!['\u2019]s|\s+#?\d|\s+(?:to|up|button|queue|order|commits?|conflicts?|base|helper|step|rows?|rule|gate|tool|check|list|lock)\b)"
ORDERED = '|'.join((
    r'(?:hold|stop|wait|block|pause|delay|postpone|reject|veto|abort|halt)(?:p?ing)?\s+(?:(?:off|back|up)\s+)?(?:(?:on|with)\s+)?' + TARGET,
    r'(?:disable|cancel|disarm|(?:turn|switch)\s+off)\s+(?:the\s+)?auto[\s-]?merge\b|(?:turn|switch|keep|leave)\s+(?:the\s+)?auto[\s-]?merge\s+(?:(?:turned|switched)\s+)?(?:off|disabled|paused)\b',
    '(?:' + NOT + r'|(?:nobody|no\s+one)\s+(?:can|may|must|should))\s+(?:(?:yet|auto|ever|now|to)[\s-]+)*(?:(?:push|press|click|hit)\s+(?:the\s+)?(?:auto[\s-]?)?merge\b|(?:(?:auto)?merge|land|approve|pass|carry|ship)\s+' + TARGET + ')',
    r"no\s+merg(?:e|ing)\s+(?:yet|for\s+now|until|before|please)\b|(?:(?:do|should|must|can)\s+not|cannot|(?:do|should|must|ca)n['\u2019]?t)\s+(?:proceed|go\s+ahead)\b|(?:consider|treat|count|mark|chang(?:e|ing))\s+(?:this|it)\s+(?:pr\s+)?(?:(?:as|an?|on|still|to)\s+)*(?:hold|held|blocked|failed|fail|no-?go|veto)\b|fix\s+(?:[\w'-]+\s+){1,8}?before\s+(?:(?:the|we|you|any|it|this)\s+)?(?:merg(?:e|ing)|land(?:s|ing)?)\b"))
ASKS = r'%s|chair|i|we|you|us|let|am|are|is|m|s|re|d|ll|ve|must|should|shall|would|will|need|have|has|had|ought|better|ask|want|decided|going|recommend|suggest|propose|vote|my|the|verdict|decision|review(?:ers?)?|to|that|now|still|also|just|again|kindly|sorry|update|correction|r\d+' % '|'.join(SEATS)
NEAR = r'(?:[^\w,;:|(.!?\u2192>-]|(?<=\w)-(?=\w))'
OPENER = r'(?:^|[,;:|(\u2192]|[-=]>|(?<!-)-{2,}|(?<!\S)-(?=\s)|\b(?:(so|therefore|thus|hence|please|means(?:\s+that)?|(?:i|we)\s+(?:(?:still|also|now|do)\s+)?(?:think|believe|say)(?:\s+that)?)|and|but|then)\b)'
CLAUSE = re.compile(OPENER + '(?:(?:' + NEAR + r'|\b(?:' + FILLER + r')\b)*?(?<!\w)(' + STOP + ')|(?:' + NEAR + r'|\b(?:' + ASKS + r')\b)*?(?<!\w)(' + ORDERED + '))', re.I)
# A bare word such as "failed" can be said of anything ("1545 passed, 0 failed"), so there it has to be about this PR.
STATUS = re.compile(r"(?:h[eo]ld(?:ing)?|stop(?:ped)?|unacceptable|incomplete|(?:block|reject|veto)(?:ed|ing)?|fail(?:s|ed|ing)?|nack|no(?:pe)?|denied|declined?|refused?|wait|(?:(?:do|does|did)\s+not|(?:do|does|did|is|are|was)n['\u2019]?t|not)\s+(?:yet\s+)?(?:(?:an?\s+)?(?:(?:code\s+)?pass|capture|merge)|\w+ed|passing|complete|good|ok(?:ay)?|done|safe|clear|acceptable|ready)"
                    r'|(?:\d+|one|two|three)\s+blockers?)(?:\s+(?:it|here|back|off|on|up|to|now|the|a|one))*', re.I)
# What makes an order without "this" or "please" a rule or a list of what a tool can do: "If main is red, hold the merge."
RULE = re.compile(r'(?:^|[,;:|(.]\s*|\b(?:so|and|but)\s+)\W*(?:if|when|whenever|once|where|in\s+case)\b[^,;:]*$', re.I)
LISTED = re.compile(r"\b(?:can|could|may|might|will|would|to(?!\s+(?:the\s+)?(?:next\s+)?r(?:ound\b|\s?\d))|lets?|helps?)\s+(?:[\w'-]+\s+){0,6}[\w'-]+\W*$", re.I)
BAD = re.compile(r'\b(?:fail\w*|red|br[eo]ak\w*|broken?|regress\w*|wrong|crash\w*|bugs?|errors?|missing|missed|stuck|stale|stops?|holds?|blocks?)\b', re.I)
IN_QUOTES = re.compile(r'''(?<![\w"])"(?=\S)[^"]*"(?!\w)|\u201c[^\u201c\u201d]*\u201d|\u2018(?:[^\u2018\u2019]|(?<=\w)\u2019(?=\w))*\u2019|(?<![\w'])'(?=\S)[^']*'(?!\w)''')
# A line of a review that gives its verdict by name is a hold unless it plainly gives a pass ("Verdict: needs another look").
NAMED_VERDICT = re.compile(r"\W*(?:[\w.'\u2019/-]+\s+){0,4}?(?:verdict|(?:final|review|code)\s+decision)\b(?!\s*\(\W*(?:code\s+)?pass\b)(?:\s*\([^)]*\))?\s*(?:is\b|[:=|-])\W*(\w[^\s.;:,]*)", re.I)
FINE = re.compile(r'(?:(?:I|we|say|vote|it|this|is|an?|the|still|now|both|all|code|visual|technical|blind|clean|clear)\b[\s:_-]*)*'
                  r'(?:pass(?:es|ed)?\b(?!.{0,80}\b(?:but|unless|except|provided|once|if)\b)|merged?|approved?|lands?|landed|lgtm|ok(?:ay)?|good|green|clean|clear(?:ed)?|accept(?:ed)?|ship|carry|go(?!\s+back)|none|nothing|n/?a|unchanged|see|below|above'
                  r'|no\s+(?:new\s+|open\s+)?(?:blockers?|blocking|findings?|issues?|holds?|changes?))\b', re.I)
# The only sentences that name a hold and do not give one: they say in full that there is none, or that it is over. Any other
# sentence with a hold word in it is a hold, however it is put ("I say FIX FIRST", "BLOCKING: no validation").
WHAT = r'(?:\s+(?:verdicts?|items?|findings?|issues?|blockers?|holds?|reviews?))?'
OLDER = r'(?:(?:earlier|prior|previous|old|last|blind|review|R\d+|\d+)\s+)*'
TAKEN_BACK = r'withdrawn|retracted|rescinded|revoked|superseded|cancell?ed|voided'
OVER = re.compile(r'(?:' + BOARD.pattern + r'\s*:)?\W*(?:'
    r'(?:[\w ]{0,30}[:|]\W*)?' + ANY_HOLD + WHAT + r'\W*(?:none|nothing|no|n/?a|0)(?:\s+(?:found|left|open|remaining))?'            # BLOCKING: none
    r'|(?:no|0|zero)\s+(?:(?:open|new|other|remaining)\s+)*' + ANY_HOLD + WHAT + r'(?:\s+(?:found|left|open|remain|remaining))?'   # no BLOCKING items
    r'|(?:this|it)\s+(?:pass\s+|verdict\s+|review\s+)?(?:supersedes|replaces|lifts|clears|withdraws)\s+(?:my|the|our|all)\s+' + OLDER + ANY_HOLD + WHAT +
    r'|(?:this|it)\s+(?:answers|addresses|fixes|closes)\s+(?:all|each|every)\s+(?:(?:of\s+)?the\s+)?' + OLDER + ANY_HOLD + WHAT + r'(?:\s+(?:of|from|in)\s+R\d+)?'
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
# hold. The others are also everyday English (ships withdraw, a tween is cancelled). The second row needs "I" before it, or the
# pass or the review in its sentence, or to be all the line says. The third needs the pass, or the review right beside it. FIT is what a
# verdict no longer is: "Verdict: no longer a pass", "This is no longer approved" (R2 on PR 4629).
FIT = r'(?:(?:an?|my|the|our)\s+)?(?:(?:code|clean|clear|valid|plain|full|blind|technical)[\s_-]+)*(?:pass(?:es|ed|ing)?|stands?|approv(?:es?|ed|ing)|valid|ready|mergeable|good|ok(?:ay)?|safe|green|clean|clear(?:ed)?|accept(?:ed|able))'
NO_PASS = r'no\s+longer\s+(?:an?|my|the|our)\s+(?:(?:code|clean|clear|valid|plain|full|blind|technical)[\s_-]+)*pass(?!\s+(?:of\s+its|over|through|per)\b)'
WITHDRAWN = re.compile(r'\b(' + TAKEN_BACK + r'|withdrew|taken\s+back|not\s+an?\s+(?:code\s+)?pass\s+any\s*(?:more|longer)|' + NO_PASS +
                       r"|(?:I|we)(?:['\u2019](?:m|d|ll|re))?\s+(?:(?:can|could|do|would|will|am|are)\s+)?no\s+longer\s+(?:(?:able|willing|happy|ready)\s+to\s+)?(?:pass|stand|approve|recommend|support|accept|sign|(?:consider|think|believe|call)\s+(?:(?:this|it|that|the|pr|head)\s+){1,2}(?:(?:is|to\s+be)\s+)?" + FIT + r'))\b', re.I)
GIVEN = r'(?:pass(?:es)?|verdict|approval|review|sign-?\s?off)'
NOUNS = r'withdrawal|retraction|revocation|rescission'
WHOSE = r"\b(?:my|our|the|this|that|its|%s|\w+['\u2019]s)\s+" % '|'.join(SEATS)
WITHDRAWS = re.compile(r'\b(' + NOUNS + r'|withdraw(?:s|ing|als)?|retract(?:s|ing|ions)?|rescind(?:s|ing)?|revok(?:es?|ing)|supersed(?:es?|ing)'
                       r'|t(?:akes?|aking|ook)\s+(?:(?:it|this|that|' + WHOSE + r'(?:[\w.-]+\s+){0,4}?(?:pass|verdict|approval|review|word)(?:\s+(?:of|on|for|at)\s+(?:\S+\s+){0,4}?\S+)?)\s+)?back)\b', re.I)
VOIDS = re.compile(r'\b(cancel(?:s|l?ing)?|no\s+longer(?:\s+' + FIT + r'\b)?|(?<!->\s)void(?:s|ing)?|annul\w*|nullif\w+|invalid(?:at\w+)?|disregard|ignore|scrap(?:ped|ping)?|overturn\w*)\b', re.I)
# A pass taken back without any of these words: "I was wrong to pass this", "my pass was premature", "do not count my review"
MINE = r"(?:my|our|(?:%s)['\u2019]s|the(?=\s+(?:(?:code|blind|review|last|earlier|above|previous|old|%s|R?\d+)\s+)*(?:pass|approval)\b))\s+(?:[\w.-]+\s+){0,4}?" % (2 * ('|'.join(SEATS),)) + "(?:" + GIVEN + "|comment)"
REGRET = re.compile(r'(\b(?:' + '|'.join((
    r"(?:I|we)\s+(?:was|were)\s+(?:wrong|mistaken|too\s+(?:quick|early|fast))\s+to\s+(?:pass|approve|sign)|(?:I|we)\s+should(?:\s+not|n['\u2019]?t)\s+have\s+(?:passed|approved|signed)",
    r'(?:I|we)\s+un-?(?:pass|approve)|un-?(?:pass|approv)ing\s+(?:this|it)|t(?:ake|aking|ook)\s+back\s+(?:what|everything)\s+(?:I|we)\s+said',
    r'(?:remov|pull|drop|undo|never\s?mind|revers|delet|strik|discard)(?:e|es|ed|ing|ping|ped)?\s+' + MINE,
    r"(?:do\s+not|don['\u2019]?t|never|stop)\s+(?:us(?:e|ing)|count(?:ing)?|trust(?:ing)?|(?:rely(?:ing)?|merge|act)\s+on)\s+(?:" + MINE + r'|this\s+(?:(?:code|blind|review)\s+)*(?:pass|verdict|approval|review))',
    MINE + r"\s+(?:(?:does|should|must)(?:\s+not|n['\u2019]?t)|can\s?not|can['\u2019]?t)\s+(?:be\s+)?(?:count(?:ed)?|stand|apply|hold|used|trusted)",
    MINE + r'\s+(?:is|was)\s+(?:(?:now|also|an?)\s+)*(?:mistake|premature|(?:in\s+)?error|wrong|stale|out\s+of\s+date|outdated|not\s+valid|no\s+good|too\s+early|dead|off)')) + r')\b|'
    # and these when they are all a sentence says: "I was wrong.", "Please disregard my last comment."
    r'(?:^|(?<=[.;!?:]\s))\W*(?:(?:sorry|please|update|correction|edit)\b\W*){0,9}(?:(?:I|we)\s+(?:was\s+wrong|made\s+a\s+mistake|spoke\s+too\s+soon|changed\s+my\s+mind|missed\s+(?:one|something))'
    r'|(?:disregard|ignore|scratch|strike|forget|never\s?mind)(?:\s+(?:that|this|it|all|the\s+above|(?:my|the|our)\s+(?:[\w.]+\s+){0,3}(?:above|comment|message|post|note|pass|review|verdict|approval)))?(?:\s+above)?'
    r'|no\s+(?:pass|review|verdict)(?:es|s)?\s+stands?)(?=\s*(?:$|[.,;!])))', re.I)
# "This is no longer a pass", "I can no longer approve" and "so I withdraw this." are about the verdict too. "The bloom is no longer a
# pass" is about the bloom, and "I withdraw this finding" about a finding.
PASS_NAMED = re.compile(r"(?:\b(?:this|that|it)(?:\s+(?:is|was)|['\u2019]s)\s+(?:now\s+)?|(?:^|[,;:.!(]|\bso\s)\s*)" + NO_PASS + r'\b|(?:^|[,;:.!(]|\b(?:so|and)\s)\s*(?:this|it)(?:\s+(?:is|was)|[\'\u2019]s)\s+(?:now\s+)?no\s+longer\s+(?:approved|mergeable)\b|\b(?:I|we)\s+(?:(?:can|could|do|will)\s+)?no\s+longer\s+(?:pass|approve)\b|\b(?:I|we)\s+(?:withdraw|retract|revoke|rescind)\s+this(?=\s*(?:$|[.,;!]))|\bthe\s+(?:' + '|'.join(SEATS) + r')\s+(?:(?:code|blind|review|R\d+)\s+)*(?:pass|verdict|approval)\b|'
                        r'\bcode[\s_-]+pass(?:es)?\b|\bthe\s+(?:(?:above|earlier|last|previous|old|blind|R\d+)\s+)*(?:pass|verdict|approval)\b'
                        r'|\b(?:my|this|that|our|\w+[\'\u2019]s)\s+(?:[\w.]+\s+){0,3}(?:pass|verdict|approval)\b|\b(?:all|both|every|each|no)\s+(?:(?:code|blind|earlier|previous|review|old|of|the)\s+)*(?:pass(?:es)?|verdicts?|approvals?)\b', re.I)
# "my blind review", "the R6 review", and with a dead word right beside it for the third row: "ignore my review", "my review is void"
REVIEW_NAMED = re.compile(WHOSE + r'(?:(?:above|earlier|last|previous|old|whole|full|own|blind|code|technical|independent|final|visual|R?\d+(?:\.\d+)*|%s)\s+)*reviews?(?:\s+above)?\b|\b(?:all|both|every|each)\s+(?:(?:code|blind|earlier|previous|old|of|the)\s+)*reviews?\b' % '|'.join(SEATS), re.I)
BESIDE = re.compile(VOIDS.pattern + r'\s+(?:' + REVIEW_NAMED.pattern + ')|(?:' + REVIEW_NAMED.pattern + r')\s+(?:(?:is|was|are|has|been|now|as|to|be)\s+)*' + VOIDS.pattern, re.I)
HEADED = re.compile(r'^[^:|]{0,120}\breview\b[^:|]{0,60}[:|](?=\s)', re.I)   # "Artoo's review: ..." opens a comment, and says nothing of a review
# "This supersedes my R4 review" in a new pass is about the old one
NEWER = re.compile(r'\W*(?:this|it)\s+(?:(?:pass|verdict|review|comment)\s+)?supersedes\b', re.I)
I_DO = re.compile(r'\b(?:I|we)(?:[\'\u2019](?:m|ve|ll|d|re))?\s+(?:\w+\s+){0,2}$', re.I)
ASIDE = re.compile(r'</?\w+>|[][<>-]|\b(?:code[\s_-]+pass|pass(?:es)?|reviews?|above|all|both|every|each|that|those|these|please|are|earlier|previous|last|comment|approval|sign-?\s?off|verdict|result|decision|outcome|update|status|correction|edit|(?:i|we)(?:[\'\u2019]\w+)?|am|must|have to|need to|hereby|my|this|it|the|is|was|now|has|been)\b', re.I)
THIS_ONE = re.compile(r'\W*(?:$|[^\w\s]|(?:by|at|on|see|for|as|because|until|pending|it|this|pass)\b)', re.I)   # what may follow a word that is all a line says
THIS_FIT = re.compile(r'\W*(?:$|[^\w\s]|(?:to|since|after|with|here|now|from|and|but|so|by|at|on|for|as|because|until|pending)\b)', re.I)   # or "no longer approved"
# A short commit has a letter and a digit: a run number, a comment number or a date is never one.
FULL, SHORT = re.compile(r'\b[0-9a-f]{40}\b'), re.compile(r'\b(?=[a-f]*\d)(?=\d*[a-f])[0-9a-f]{7,39}\b')
# All a passing header may hold besides the seat, one commit and the verdict. Anything else ("pending", "old", "base") and
# it is not a plain pass.
PLAIN = re.compile(r'\b(?:pull request|pr|issue|refs?)\s*#?\d+\b|\b(blind|technical|code|independent|final|(re-?|cross-?)?review(ed)?|verdict|via'
                   r'|antigravity|chair|r\d+|round|low|med|medium|high|xhigh|max|at|on|for|to|the|exact|head|commit|sha|pinned|pull request|pr|issue|refs?)\b'
                   r"|['\u2019]s\b|#\d+|\b\d{1,2}(\.\d+)*\b|[\s()|,.:;]+", re.I)

# A verdict that is a hold word or takes a pass back is read by those rules: "Verdict: the FIX FIRST stands", "My verdict is void"
READ_ELSEWHERE = re.compile(r'(?:\b(?:my|the|this|it|is|now)\b\W+)*(?:' + '|'.join((ANY_HOLD, WITHDRAWN.pattern, VOIDS.pattern)) + ')', re.I)
ABOUT_HOLD = re.compile(r'(?:\b(?:my|the|this|it|is|now)\b\W+)*(?:' + VOIDS.pattern + r'\s+(?:(?:an?|the|my|on)\s+)*)?' + ANY_HOLD, re.I)


@lru_cache(maxsize=4)
def breaks(line):
    return [0] + [m.end() for m in re.finditer(r'[.;!?](?=\s)', line)] + [len(line) + 1]


def sentence(line, at):
    """The (start, end) of the sentence that the place at is in."""
    after = bisect(breaks(line), at)
    return breaks(line)[after - 1], breaks(line)[after]


def decisions(line, own=(), heard=True, given=None):
    """The holds that are a whole sentence, or all that follows a plain label, and in a review the named verdicts that are no pass."""
    ends, taken = breaks(line), None
    starts = [(start, min(end, start + 400, len(line))) for start, end in zip(ends, ends[1:])]   # a decision is short, and a long line slow
    for label in re.finditer(r'[:|]\s+', line[:400]):   # "Board, Dec 14 00:40 UTC: blocked", "Astra 5.6 blind review R5 (head X) | FAIL | ..."
        before = line[:label.start()]
        if BOARD.match(before) or OPENS.match(before) or REVIEW_WORD.search(before) and not plain_rest(before):
            starts.append((label.end(), min(label.end() + 400, len(line))))
    for start, end in starts:
        hold = BARE.match(line, start, end)
        if hold and {int(n) for n in re.findall(r'(?i)(?:#|\bpr |\brequest )(\d+)', hold[0])} <= set(own):   # "PR #99 is not ready" is about that one
            yield hold
        named = heard and NAMED_VERDICT.match(line, start, end)
        at = named and named.start(1)   # only the verdict's own words count: "Verdict: pending. No blockers." is a hold
        if named and not FINE.match(line, at) and not OVER.fullmatch(line, at, sentence(line, at)[1]):
            other = READ_ELSEWHERE.match(line, at)
            # A dead word that takes nothing back here ("Verdict: void at SHA") still gives no pass, unless a hold is what is dead.
            about_hold = other and ABOUT_HOLD.match(line, at)
            if other and not about_hold and taken is None:
                taken = any(True for _ in taken_back([line], given, own))
            if not other or not (about_hold or taken):
                yield named


# A quotation is the writer's own word by itself, after a label, a verdict or a reviewer who says it ('Verdict: "FIX FIRST"').
SPEAKS = re.compile(r"(?:\b(?:verdict|decision|ruling|result|status|outcome|answer|call|conclusion|vote)\s+(?:(?:is|was|stays|remains|still|now)\s+)+|\b(?:%s|chair|ryan|i|we|reviewers?|seats?)(?:['\u2019]s)?\s+(?:\w+(?:['\u2019]\w+)?\s+){0,2}?(?:say|says|said|write|writes|wrote|ask|asks|asked|answers?|answered|reply|replies|replied|rules?|ruled|votes?|voted|decides?|decided|means?|meant|puts?(?:\s+it)?)\b|\b(?:read|treat|take|count|consider)\s+(?:this|it)\s+(?:\w+\s+)?as\s+(?:an?\s+)?|\b(?:%s|chair|ryan)['\u2019]s\s+(?:\w+\s+){0,2}words?\b)\W*$" % (('|'.join(SEATS),) * 2), re.I)
OWNS = re.compile(r"(?:\b(?:this|it|that|we|both|(?:the\s+)?(?:pr|pull\s+request|head|batch|merge))\s+(?:(?:is|are|was|were|stays?|remains?|now|still|on|an?)\s+)+|\b(?:set|sets|marks?|marked|treat|consider|take|read|count|call|label|labell?ed|tag|tagged|change|changes|changed|move|moved|switch|switched|goes|went|back)\b(?:\s+#?\w+(?:['\u2019]\w+)?){0,4}|\b(?:%s|chair|ryan|board|reviewer)['\u2019]s\s+(?:\w+\s+){0,2}\w+)\W*$" % '|'.join(SEATS), re.I)
STANDS = re.compile(r"^\W*(?:(?:is|was|stays|remains|still|now)\s+)*(?:(?:(?:my|our|the|\w+['\u2019]s)\s+)(?:\w+\s+){0,2}?(?:verdict|decision|ruling|result|status|outcome|answer|call|conclusion|vote|word|order)\b|(?:stands|stays|remains|holds)(?:\W*$|\s+(?:for|until|here|on|at|because|as|now)\b))", re.I)
EXAMPLE, TALKED_OF = re.compile(r"\b(?:rows?|tests?|examples?|words?|wordings?|phrases?|lines?|strings?|cases?|quot\w*|inputs?|samples?|patterns?|parsers?|readers?|handles?|reads?|hears?|catch(?:es)?|covers?|like)\b|\be\.g\.|\b(?:add(?:s|ed)|fix(?:es|ed)|removed|checked|tested|tried|expected|prob(?:es?|ed)|fixtures?|nits?)\s*:\W*$", re.I), re.compile(r"\W*(?:\x22\S|['\u2018\u201c]\S|(?:is|are|was|were|and|or|in|as|has|does|did|stops?|holds?|stays?|counts?|reads?|now|twice|still|should|must|can|will|no\s+longer|takes?|pass(?:es|ed)?|gives?|works?|above|under|means|refused|heard|caught|missed|covered)\b)", re.I)
# "For PR #999," and "PR #999:" open a sentence about that one, unless it speaks of this one too.
A_PR = r"(?:(?:the\s+)?(?:(?:prs?|pull\s+requests?|issues?)\s*#?|#)\d+\b|(?:the\s+other|that)\s+(?:pr|pull\s+request)\b(?!\s*#?\d)(?:\s*\(#?\d+\))?)(?!['\u2019]s)"
PRS = A_PR + r'(?:(?:\s*(?:,|&|\band\b|\bor\b))+\s*(?:' + A_PR + r'|\d+\b))*'
ELSEWHERE = re.compile(r"\W*(?:(?:and|but|so|also|then|now|still|note|update|please|same)\b\W*)*(?:(?:for|on|in|about|re|regarding|as\s+(?:for|to)|over\s+(?:on|in))\b[\s:]*(" + PRS + r")(?:\s+only\b)?\s*(?:[,:(-]|please\b)|(" + PRS + r")(?:\s+only\b)?\s*:)", re.I)
# "For PR #999, do not use this pass": it still counts here.
NOT_THERE = re.compile(r"^\W*(?:please\s+)?(?:do\s+not|don['\u2019]?t|never)\s+(?:use|count|trust|cite|apply|take|rely\s+on)\s+this\s+(?:pass|verdict|approval|review)\b", re.I)
HERE = re.compile(r"\b(?:this\s+(?:pr|pull\s+request|one|head|branch|commit|change|merge|batch|pass|verdict|approval|review)|here|both|too|as\s+well)\b", re.I)
# "Keep auto-merge off for PR #999" and "FIX FIRST on PR #999" are about that one. "Hold the merge for PR #999" can mean that this one waits
# for it, and the number in "Do not merge PR #999" can be a slip.
ON_THAT = re.compile(r'\s+(?:on|in|of|(for))\s+(' + PRS + ')', re.I)


def only_shown(line):
    """Asks whether a place of a line is in a quotation that only shows words: 'The parser hears "hold this PR".'"""
    ends, quotes = breaks(line), [quote.span() for quote in IN_QUOTES.finditer(line)]

    def shown(at, to):
        start, end = quotes[max(0, bisect(quotes, (at, len(line) + 1)) - 1)] if quotes else (0, 0)
        if not start <= at <= to <= end or not end:
            return False
        before = re.sub(r'^\W*(?:\d+[.)]\s+)?', '', line[max(ends[bisect(ends, start) - 1], start - 160):start])
        last, after = before[-80:], line[end:min(ends[bisect_left(ends, end)], end + 80)]
        if SPEAKS.search(last) or (re.search(r'[:=|]\W*$', last) or OWNS.search(last) or STANDS.match(after)) and not EXAMPLE.search(before):
            return False
        if re.search(r'[a-z0-9]', before, re.I):
            return bool(re.search(r'[a-z0-9]', plain_rest(re.sub(r'(?i)\b(?:is|stays|remains|now|please|so|and|but|sorry)\b', '', I_SAY.sub('', before))), re.I))
        return bool(TALKED_OF.match(after) and not (re.search(r'[.!?]\W*$', line[start:end]) and re.match(r'\s+[A-Z]', after)))   # a sentence of its own, and then the next one
    return shown


def about_this(text, own):
    return HERE.search(text) or {int(n) for n in re.findall(r'(?i)(?:#|\b(?:pr|request|issue)\s+|/(?:pull|issues)/)(\d+)', text)} & set(own)


def elsewhere_in(line, own):
    """The (start, end) of every sentence that opens with another PR and says nothing of this one."""
    ends = breaks(line)
    for start, end in zip(ends, ends[1:]):
        said = line[start:end]
        named = ELSEWHERE.match(said)
        if named and not {int(n) for n in re.findall(r'\d+', named[1] or named[2] or '')} & set(own) and not about_this(NOT_THERE.sub('', said[named.end():]), own):
            yield start, end


def not_here(line, own):
    """Asks whether the words from one place of a line to another stop nothing here: they are only shown, or they are about another PR."""
    found = []

    def aside(at, to):
        if not found:
            found.extend((only_shown(line), list(elsewhere_in(line, own))))
        if any(first <= at < last for first, last in found[1]) or found[0](at, to):
            return True
        that, said = ON_THAT.match(line[to:to + 200]), line[at:to]
        return bool(that and re.search(r'\b(?:(?:auto[\s-]?)?merge|land|approve|fix\s+first)\b', said, re.I) and not (that[1] and re.match(r'hold|wait|stop|pause|delay', said, re.I))
                    and not {int(n) for n in re.findall(r'\d+', that[2])} & set(own) and not about_this(line[slice(*sentence(line, at))], own))
    return aside


def clause_stops(line, own=()):
    """Every stop that opens a clause, as a match with it in group 1. A rule is none, nor is what is said of another PR."""
    ends = breaks(line)
    numbers = lambda text: {int(n) for n in re.findall(r'(?i)(?:#|\bpr |\bissue |\brequest )(\d+)', text)}
    for start, hold in ((start, hold) for start, end in zip(ends, ends[1:]) for hold in CLAUSE.finditer(line[start:end])):
        said, strong, stop = hold[0], hold[1], hold[2]
        opens, at, to = (start + place for place in (hold.start(), *hold.span(2 if stop else 3)))
        lead, before, this = line[opens:at], line[max(start, opens - 300):opens], re.search(r'\bthis\b', said, re.I)
        others = numbers(before)
        if not numbers(said) <= set(own):
            continue
        if others and not others & set(own) and re.search(r'\b(?:it|that)\b', said, re.I) and not this:
            continue
        mine = strong and not re.search(r'\bit\b', lead, re.I) and not (re.search(r'\b(?:i|we)\b', lead, re.I) and re.search(r'(?:ed|held)\b', stop or '', re.I))   # "so I stopped" is about the reviewer
        if stop and STATUS.fullmatch(stop) and not mine and not re.search(r'\b(?:this|pr|request|head)\b', said, re.I) \
                and not (re.match(r'(?:hold(?:ing)?|stop|wait|not\s+ready)\b', stop, re.I) and BAD.search(before)):
            continue
        if strong or this or not (RULE.search(before) or re.match(r'\s+(?:if|when|whenever|once)\b', line[to:to + 12], re.I) or LISTED.search(before) and not BAD.search(before)):
            yield re.compile(r'(.+)').match(line, at, to)


def live_holds(line, own=(), heard=False, alone=False, given=None, in_prose=False, top=False):
    """The holds this line gives, as matches with the hold word in group 1. own are the numbers of this pull request and its issue:
    a HOLD said of another number is that one's. Short sentences count in a comment that is heard, or that says nothing else. given is
    the pass the comment gives itself. A hold word on its top line counts in quotes too, and whatever number stands there."""
    aside = not_here(line, own)
    for pattern in HOLDS:
        for hold in pattern.finditer(line):
            start, end = sentence(line, hold.start(1))
            before = line[start:hold.start(1)]
            other = OTHER.search(before) if re.fullmatch(PAUSE, hold[1], re.I) else None
            if other and int(other[1]) not in own and not re.search(r'\b(?:this|it)\b', before, re.I) and not {int(n) for n in re.findall(r'#(\d+)', before)} & set(own):
                continue
            if not OVER.fullmatch(line[start:end]) and (top or not aside(*hold.span(1))):
                yield hold
    if heard or alone:
        for hold in chain(clause_stops(line, own) if in_prose else (), decisions(line, own, heard, given)):
            if not OVER.fullmatch(line[slice(*sentence(line, hold.start(1)))]) and not aside(*hold.span(1)):   # "| BLOCKING | none |"
                yield hold


def taken_back(lines, given=None, own=(), top=None):
    """Every (line, match, sentence) that takes a pass back. given is the pass this comment gives itself. Where it gives none, the
    sentence has to name the pass or the review, or to say nothing else. The top line of a comment is read as for a hold."""
    for line in lines:
        named, bare = {}, ASIDE.sub(lambda m: ' ' * len(m[0]), line)   # each sentence is searched once, however many of these words it holds
        aside = not_here(line, own)
        for word in (word for row in (WITHDRAWN, WITHDRAWS, VOIDS, REGRET) for word in row.finditer(line) if line is top and row is not REGRET or not aside(*word.span())):
            at, before, after = sentence(line, word.start()), line[max(0, word.start() - 60):word.start()], line[word.end():word.end() + 12]
            if at not in named:
                said = line[slice(*at)]
                text = HEADED.sub('', said)
                named[at] = (PASS_NAMED.search(said), REVIEW_NAMED.search(text), BESIDE.search(text), given or re.search(r'\bPASS(?:ED)?\b', said),
                             OVER.fullmatch(said) or given and given[2] and NEWER.match(said))
            passed, reviewed, beside, about, other = named[at]
            # "This is no longer approved" says it all in its own sentence. "The old test is no longer valid" is about the test.
            fit = word.re is VOIDS and re.match(r'no\s+longer\s+\S', word[1], re.I)
            before_it = bare[at[0]:word.start()]
            alone = (THIS_FIT if fit else THIS_ONE).match(line[word.end():]) and len(before_it.strip()) < 200 and not plain_rest(before_it)
            headed = word.re is WITHDRAWS and re.fullmatch(NOUNS, word[1], re.I) and re.search(r'(?:^|[:|.])\W*$', before) and re.match(r'\W*(?:$|:)|\s*[-(,]', after)   # "Retraction: ..."
            if word.re is WITHDRAWS:
                mine = headed or alone or I_DO.search(before) or passed or reviewed
            else:
                mine = word.re in (WITHDRAWN, REGRET) or passed or beside or alone and (fit or re.match(r'\W*(?:$|(?:this|it)\b)', after, re.I))
            if mine and not other and (about or alone or passed or reviewed or headed or word.re is REGRET):
                yield line, word, line[slice(*at)]


def withdrawal(lines, given, own=(), top=None):
    """(reviewer, kind, 'withdrawn', commits) for a comment that takes a pass back ("Neon blind review R5: withdrawn", "Update:
    retracted.", "Superseded by PR #9"), or None. A line such as "Superseded probes are gone" is about something else. The Board,
    or a comment that names no reviewer or several, takes back everyone's: the reviewer is then ''."""
    first = lines[0]
    for line, word, said in taken_back(lines, given, own, top):
        if given and given[2]:
            return '' if given[0] == 'Board' else given[0], given[1], 'withdrawn', given[3]
        # "Codex Astra" is one reviewer. A comment with a pass that is not plain is read here too: its commits may be any it talks about.
        named = {seat.lower() for seat in SEAT.findall(re.sub(r'(?i)\bcodex\s+(?=astra\b)|(?<=\()board\b', '', first + ' ' + said))}
        seat = next((name for name in SEATS if {name.lower()} == named and name != 'Board'), '')
        commits = pinned_to(ASIDE.sub(lambda m: ' ' * len(m[0]), line), word, '' if line is first else first)
        return seat, 'visual' if picture_heading(first) else 'code', 'withdrawn', commits


SEEN = r'(?:visuals?|look|pictures?|images?|screenshots?|clips?|audio|sounds?)'
FILE = r'(?<![\w./\\-])[\w./\\-]+\.(?:gd|py|js|json|tscn|bat|ps1|png|md)\b'
FILE_NAME, NOT_SCOPE = re.compile(FILE, re.I), re.compile(FILE + r'|\blook_(?![\s_-]*(?:only|review)|\w*only\b)\w+|\bread[\s_-]only\b', re.I)   # look_bench, read-only
PIXELS = r'(?:%s|pixels?|eyes|stills?|renders?|captures?|frames?|art|(?:the )?look(?: and feel)?)' % SEEN
# "Scope: visual (no code)", "Scope (R6): look_check_only". Read before look_bench is taken out: a declared scope means what it says.
SCOPED = re.compile(r'^\W*(?:(?:my|the|review|this) ){0,2}(?:scope|kind|type|mode|coverage|lens)(?: (?:of|for|is|was|this|the|my|review|pass|r\d+)\b)*(?: ?\([^)]*\))?\W+(?:(?:only|just|the) )*' + PIXELS +
                    r'\b(?!.*(?:\band|[+&,/]) *(?:the )?code\b(?! (?:not|was|is|excluded|unread)))', re.I)
ONLY_LOOKED = re.compile(
    r'\b(?:visually|' + SEEN + r')(?: \w+){0,2}?,? only\b'                                                 # visual only, visual review only
    r'|(?<!the )\b(?:only|just|purely|solely) (?:visually|(?:(?:at|the|looked|checked|reviewed|judged|watched|viewed|on) ){0,3}' + SEEN + r')\b'   # only looked at the pictures
    r'|\b(?:limited|restricted|confined) to (?:the )?' + SEEN + r'\b'
    r'|\bthis (?:is|was) (?:only |just )?(?:an? |the |my )?(?:visual|look|picture|art) (?:review|verdict|check|audit|pass)\b(?! gate)'
    r'|\b(?:not|no|without) (?:an? |any )?code review\b|\bcode(?: review)?(?: was| is|:)? (?:not|never) (?:yet )?(?:read|reviewed|checked|done|looked at)\b|\bno code (?:was |is |has been )?(?:read|reviewed|checked)\b'
    r'|\bcode(?: review)?: (?:none|skipped|pending|n/a)(?=\W*$)|\bcode (?:is |was )?(?:still )?(?:to be|needs? (?:an? |to be )?|awaits|awaiting|pending) ?(?:read|review(?:ed)?)\b'
    r'|\b(?:the |not |no )?code (?:is |was )?(?:(?:out of|not in) scope|excluded)\b|\bexclud(?:es|ing) (?:the )?code\b|\bskipp?(?:ed|ing) (?:the )?code(?=\W*$)|(?:^\W*|[,;] )(?:not|no) (?:the )?code(?=\W*$)'
    r'|\bwithout (?:reading|opening|checking|looking at) (?:the |any )?code\b|\b' + SEEN + r' alone\b|\bcode not(?=\W*$)|^\W*' + PIXELS + r',? only(?=\W*$)'
    r"|\b(?:not|never|didn['\u2019]?t|haven['\u2019]?t) (?:read|review(?:ed)?|check(?:ed)?|open(?:ed)?|look(?:ed)? at) (?:the |any )?code\b", re.I)


def only_looked(line):
    """'Visual review only', 'Scope: visual_only' and the like, on any line, limits the whole comment to the pictures. Spaces,
    hyphens and underscores are all one here."""
    return SCOPED.search(re.sub(r'[\s_-]+', ' ', FILE_NAME.sub(' x ', line))) or ONLY_LOOKED.search(re.sub(r'[\s_-]+', ' ', NOT_SCOPE.sub(' x ', line)))


# A review of the pictures says so in its heading: "visual review", "look R2", "(visual)". "Blind review R6 (visual gate)" is a code
# review of something with pictures in its name.
PICTURE_REVIEW = re.compile(r'\b' + SEEN + r'[\s_-]+(?:only[\s_-]+)?(?:re-?)?(?:reviews?|verdicts?|looks?|audits?|only)\b(?![\s_-]+gate)|\blook[\s_-]+(?:r\d|verdict|$|[:|(])|\(\s*' + SEEN + r'\s*\)', re.I)


CODE_REVIEW = re.compile(r'\b(?:blind|technical|independent|code[\s_-]+(?:re-?)?(?:review|verdict|audit|pass))', re.I)


def picture_heading(first):
    return PICTURE_REVIEW.search(first) and not CODE_REVIEW.search(first)


def picture_hold(where, first, lines):
    """A hold on the pictures alone, which a passed look may lift. In doubt it is a code hold."""
    if CODE_REVIEW.search(first):
        return False
    declared = (only_looked(line) for line in lines)
    return bool(picture_heading(where)) or any(found and (found.re is SCOPED or not re.search(r'\w', found.string[:found.start()] + found.string[found.end():])) for found in declared)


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
    """(reviewer, kind, plain, commits) of the pass this comment gives, or None. Only one on the first line is plain, as in
    review_verdict.js (issue 4609). One below a heading is read so that it can be named, and so that no older pass stands beside it."""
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
    plain = not end and len(named) == 1 and not plain_rest(VISUAL.sub('', rest) if look else rest)
    return seat, 'visual' if look else 'code', plain, named


# A tag as Markdown knows it, on one line. "i<n" and "a <b" in a review are no tags, whatever ">" comes further down (issue 4609).
ATTR = r'''(?:[ \t]+[a-z_:][a-z0-9_.:-]*(?:[ \t]*=[ \t]*(?:"[^"\n]*"|'[^'\n]*'|[^\s"'=<>`]+))?)*[ \t]*/?>'''
BLOCK = re.compile(r'</?(?:br|p|div|li|[uo]l|d[ltd]|tr|h[1-6r]|table|thead|tbody|tfoot|caption|blockquote|pre|details|summary|section|article|header|footer|main|aside|nav|figure|figcaption|center)' + ATTR, re.I)
CELL = re.compile('</?t[dh]' + ATTR, re.I)
INLINE = re.compile('</?(?:b|i|u|em|strong|code|kbd|samp|span|font|small|big|mark|su[bp]|a|tt|q|cite|var|abbr|ins|time|dfn|wbr)' + ATTR, re.I)
# Any other tag may run over several lines. HID stands where a comment was, so no tag is found around one.
ANY_TAG, HID = re.compile(r'</?[a-z][a-z0-9-]*' + ATTR.replace(r'[ \t]', r'\s'), re.I), '<\0>'
# An HTML comment hides text only where Markdown reads one: not in a fence or a code span, and over several lines only from the start
# of a line. The first group is code, which the page shows.
COMMENTED = re.compile(r'((?:^[ \t>*+-]*)(`{3,}(?=[^`\n]*$)|~{3,})[^\n]*(?:\n[\s\S]*?)??(?:^[ \t>]*\2[`~]*[ \t]*$|\Z)|(?<!`)(`+)(?!`)[^\n]*?(?<!`)\3(?!`))'
                       r'|^ {0,3}<!--(?:-?>|[\s\S]*?--!?>)|<!--(?:-?>|(?:(?!<!--)[^\n])*?--!?>)', re.M)


def one_end(body):
    """A comment with one kind of line end and no byte order mark, before anything is read. A browser posts CR LF."""
    return re.sub(r'\r\n?', '\n', (body or '').lstrip('\ufeff'))


def uncommented(text, mark, sure=True):
    """The text with mark for every HTML comment, or only for those that Markdown surely hides. One that never closes hides nothing here."""
    end = max(text.rfind('-->') + 3, text.rfind('--!>') + 4)
    return (COMMENTED.sub(lambda m: m[1] or mark, text[:end]) if sure else re.sub(r'(?s)<!--(?:-?>|.*?--!?>)', mark, text[:end])) + text[end:]


def visible(body, gap=''):
    """A comment as GitHub shows it: no HTML comments and no tags, "&nbsp;" and an escaped "_" as what they stand for, and no letters
    that cannot be seen. With no gap, one inside a word leaves the word whole, and struck-out words (<del>, <s>) keep their tag, so a
    struck-out pass is not a plain one. With a gap, every one of them parts the words beside it, and only what Markdown surely hides
    is gone. review_verdict.js has the same rules under the same names."""
    text = uncommented(one_end(body), HID, bool(gap))   # one kind of line end before anything looks for one
    text = CELL.sub(' | ', BLOCK.sub('\n', text))
    text = (ANY_TAG.sub(gap, text) if gap else INLINE.sub('', text)).replace(HID, gap)
    return re.sub(r'[\u00ad\u200b-\u200f\u2060\ufeff\r]', '', re.sub(r'\\(?=[!-/:-@\[-`{-~])', '', html.unescape(text))).replace('\u00a0', ' ')


def rejoined(text):
    """The text with "FIX" at the end of one line and "FIRST" on the next as one line."""
    return re.sub(r"(?i)(?<![^\W_])(fix|do|do\s+not|don['\u2019]?t|not|no|cannot|can['\u2019]?t|request(?:ing)?|changes|combine|code)[ \t]*\n[ \t]*"
                  r"(?=(?:first|not|merge|land|approve|changes|requested|ready|approved|fail(?:ed|s)?)(?![^\W_]))", r'\1 ', text)


# R597: the verdict tag on a comment's last line, and the Board Chair's ruling on the Chair gate, as tools/pc/review_verdict.js reads them.
TAG = re.compile(r'<!-- vs-verdict reviewer=(\w+) round=([1-9]\d*) verdict=(CODE_PASS|PASS|FIX_FIRST) at=([0-9a-f]{40}) -->\s*', re.A)
KIN = {'Astra': 'Codex', 'Opus': 'Claude', 'Fable': 'Claude', 'Sonnet': 'Claude', 'Rey': 'Muse', 'Gemini': 'Neon'}   # one model family, one reviewer
family = lambda seat: KIN.get(seat, seat)
STRUCK = re.compile(r'~~|<(?:del|s|strike)\b', re.I)
BASE = re.compile(r'(?im)^(?:base|based on|merge[ -]base)[ :`]{1,4}[0-9a-f]{7,40}[`.]{0,2}[ \t]*$')
NEAR_HEAD = re.compile(r'(?:\b(?:head|tip|commit|sha|against)\b|^[ >*+-]{0,9}(?:(?:or|aka|vs)\b|(?=[0-9a-f]{4,40}\W{0,3}$)))\W{0,9}(?:(?:is|was|at|now|sha|commit)\b\W{0,9}){0,2}([0-9a-f]{4,40})\b', re.I | re.M)   # "Head is X", and "or X" or X alone on a line
ON_LINE = re.compile(r'(?<![\w#])(?<!\d\.)(?<!PR[ -])(?<!issue )(?<!pull/)(?<!issues/)([0-9a-f]{4,40})(?!\w|-\d\d-)', re.I)   # any other commit after it
HEAD_MOVED = re.compile(r'\b(?:head|tip|(?:commit|sha)\W{1,9}[0-9a-f]{7,40})\b.{0,200}?(?:\bmoved\b|[-=~]>|\u2192)', re.I)   # its own search: a commit may stand in between
CHAIR = re.compile(r'[^\w>]*(?:Board Chair|(?:Board )?Chair Gate)(?: ?\([^)]*\))? ?:(.*)', re.I)
CHAIR_OPENS = re.compile(r'\ufeff?(?:#{1,6} )?[*_]*(?:<b>)?(?:Board|Chair)\b', re.I)
RULED = re.compile(r'\b(?:clear(?:s|ed)|clear(?= ?(?:$|[.,;!(]))|overrid(?:e|es|den)|rul(?:ing|ed)|lift(?:s|ed)|approve[sd]?|(?:proceed|continue)s? (?:to|with) (?:R ?\d+|round))\b', re.I)
NOT_RULED = re.compile(r"\?|\b(?:stop|wait|paus|await|request|draft|requir)\w*|\b(?:pending|until|unless|if|once|later|soon|tomorrow|to follow|still|yet|needs?|needed|missing|lacks?|lacking|"
                       r"conditional(?:ly)?|provisional(?:ly)?|tentative(?:ly)?|provided|assuming|subject to|for now|in principle|tb[cd]|only (?:when|after|with))\b"
                       r"|\b(?:no|not|never|without|cannot|cant|dont|wont|\w+n['\u2019]t)\W+(?:\w+\W+){0,2}(?:clear|overrid|rul(?:ing|ed)|lift|approv|proceed|continu|invariant|fuzz|split)"
                       r'|\b(?:will|would|might|to be|before)\W+(?:\w+\W+){0,3}(?:clear|rul(?:ing|ed)|lift|approv|proceed|continu)', re.I)
OVERRIDE = re.compile(r'(?:<!-- )?chair_override=true\b')
CHAIR_ORDER = re.compile(r'\W*(?:MERGE|APPROVE|CARRY FORWARD) at [a-f0-9]{40}\W*')   # its own order to merge, and nothing else
FIXES = r'\bFIX(?:ES)?[ -]?FIRST\b'
EARLIER = re.compile(r"(?i)(\b(?:the|after|earlier|prior|previous|old|last)\s+(?:[\w'\u2019]+\s+)?R ?\d+\s+)" + FIXES)
# Issue 4736, all of it as in review_verdict.js under the same names: the form the Chair really posts, whose brackets and one invariant
# sentence describe the code, what still asks for something there, and the words of a note that say it holds nothing.
DESCRIBED = re.compile(r'[^\w>]*(?:Board Chair|(?:Board )?Chair Gate)( ?\([^)]*\))? ?: ?cleared(?: for R ?\d{1,2})? ?(\(R ?\d{1,2}\b(?:[^()]|\([^()]*\))*\))?\.?(?: (Invariant: .*))?', re.I)
DENIED = (r"\?|\b(?:no|not|never|without|cannot|cant|dont|wont|\w+n['\u2019]t)\W+(?:\w+\W+){0,2}(?:clear|overrid|rul(?:ing|ed)|lift|approv|proceed|continu|invariant|fuzz|split)"
          r'|\b(?:will|would|might|to be|before)\W+(?:\w+\W+){0,3}(?:clear|rul(?:ing|ed)|lift|approv|proceed|continu)')
ASKS_FOR = re.compile(DENIED + r'|\b(?:wait\w*|await\w*|pending|until|unless|once|after|before|if|when|needs?|needed|requir\w*|request\w*|stop\w*|paus\w*|draft\w*|missing|lacks?|lacking|still|yet)\b'
                      r'[^.;]{0,60}\b(?:Ryan|Board|Chair|CI|green|checks?|tests?|suites?|lints?|builds?|results?|review\w*|merg\w*|approv\w*|sign-?off|Artoo|Neon|Opus|Astra|Codex|Claude|Gemini|fuzz\w*|ruling|clear\w*|PR)\b|\bconditional(?:ly)? (?:on|upon)\b|\bsubject to\b', re.I)
FOUND = re.compile(r'\bstop[ -]clauses?\b|\b[a-z]+-wait\b', re.I | re.A)
IN_CODE = re.compile(r'\batlas requests?\b|\bunless (?:it|the resource) is (?:already )?cached\b|\buntil swap\b', re.I | re.A)
# Line 1 over a vs-chair clear: the ruling and nothing else, at most with its round (RULEBOOK 2.10).
CLEARED = re.compile(r'(?:#{1,6} )?[*_]{0,3}(?:Board Chair|(?:Board )?Chair Gate)[*_]{0,3}:[*_]{0,3} ?[*_]{0,3}cleared(?: for R[0-9]{1,2}| \(R[0-9]{1,2}\))?[*_]{0,3}\.?[*_]{0,3}[ \t]*', re.I | re.A)
# The words that stop a PR on a first line, as review_verdict.js has them under this name.
HOLD = re.compile('|'.join(r'\b%s\b' % word for word in (
    r'FIX(?:ES)?[ -]?FIRST', r'HOLD(?:S|ING)?', 'HELD', r'BLOCK(?:S|ED|ING)?', r'(?<!\bno )(?<!\bzero )(?<!\b0 )(?<!\bwithout )BLOCKERS?(?! ?: ?(?:none|0))', r'REQUEST(?:S|ED|ING)? CHANGES', 'CHANGES REQUESTED', 'WITH CHANGES',
    r'WITHDR(?:AW(?:ING|ALS?|N|S)?|EW)', r'RETRACT(?:ED|ING|IONS?|S)?', r'REVOK(?:E|ED|ING|ES)', 'REVOCATION', r'RESCIND(?:S|ED|ING)?', r'VOID(?:S|ED|ING)?', r'CANCEL(?:S|L?ED|L?ING)?', 'SUPERSEDED', 'INVALID', 'NO LONGER',
    r'(?<!\bno )(?<!\bzero )(?<!\b0 )(?<!\bwithout )VETO(?:E[SD]|ING)?', r'REJECT(?:S|ED|ING|ION)?', r'(?:NOT|DON.?T|CAN.?T|CANNOT|NEVER)(?: \w+){0,2}[ -](?:(?:AUTO)?MERGED?|LAND(?:ED)?|APPROVED?|CARR(?:Y|IED|YING))',
    r'NO[ -](?:AUTO[ -]?)?(?:MERG(?:E|ING)|LAND(?:ING)?|CARRY)(?![ -](?:tree|conflict|commit|problem|issue|error|blocker)s?\b)', r'(?:NO|NOT|NEVER)(?: \w+){0,2} CODE PASS')), re.I | re.A)
ADVISORY = re.compile(r'\bnot[ \t*_]+an?[ \t*_]+(?:(?:new|separate|extra|further)[ \t*_]+)?merge[ \t-]+(?:gate|block|hold)\b'
                      r'|\bnot[ \t*_]+(?:an?[ \t*_]+(?:(?:new|separate|extra|further)[ \t*_]+)?(?:merge[ \t-]+)?|merge-)?block(?:er|ing)\b|\bnon-?blocking\b', re.I)


NAMELESS = 'a reviewer with no name'
MARK = re.compile(r'((?:[ \t>*+-]|\d+[.)](?=[ \t]))*)(`{3,}(?=[^`]*$)|~{3,})(.*)')


def unclosed(text):
    """True when a code fence may still be open after this text, so that what follows is part of an example. Only a mark right below the
    opening one, in the same list or quote, surely closes it. Any other mark that could, and a line outside that list, leaves it in doubt."""
    fence = lead = ''
    for line in text.split('\n'):
        mark = MARK.match(line)
        if not fence:
            if mark:
                fence, lead = mark[2], re.sub(r'[^\s>]', ' ', mark[1])
            continue
        ends = mark and mark[2].startswith(fence) and not mark[3].strip(' \t')
        if ends and mark[1] == lead:
            fence = ''
        elif ends or line.strip() and not (line + ' ').startswith(lead):
            return True
    return bool(fence)


def split_tag(body):
    """(the comment without its tag, the tag as (reviewer, round, verdict, commit) or None). Only the last line with text can be one. In a
    code fence only a FIX_FIRST is a tag: a hold always counts, and an example passes nothing. A fence can stand in a hidden comment, so
    the text is read with those and without. A reviewer nobody knows keeps the name, so a FIX_FIRST is never dropped over a misspelled one."""
    text = one_end(body)
    above, _, last = text.rstrip().rpartition('\n')
    found = TAG.fullmatch(last)
    if not found or found[3] != 'FIX_FIRST' and (unclosed(above) or unclosed(uncommented(above, ''))):
        return text, None
    return above, (next((seat for seat in SEATS if seat.lower() == found[1].lower()), found[1]), *found.groups()[1:])


def sampled(body):
    """True when a comment only shows what a pass looks like. A pass is the first line that is not blank, as it was typed, and it starts
    with its first word, behind heading or bold marks at the most. A line under a fence, an indent, a list number, a quote or a hidden
    comment is an example, and so is a verdict with a code mark or any other tag before it. review_verdict.js has the same rule. The
    commit after the verdict may stand in a code span. Nobody writes a line of over 5,000 characters, so a pass above one is none."""
    lines = one_end(body).split('\n')
    top = next((line for line in lines if line.strip()), '')
    return any(len(line.strip()) > 5000 for line in lines) or not re.match(r'(?i)(?:#{1,6} )?[*_]*(?:<b>)?[a-z]', top) or bool(re.match(r'(?i)[^`<]*(?:</?(?:b|i|em|strong)>[^`<]*)*(?:`|<(?!/?(?:b|i|em|strong)>)).*\bPASS\b', top))


def calm(line, fixes=' '):
    """A ruling may speak about earlier FIX FIRST rounds, and an invariant that holds is no hold. "Invariant: hold for the rerun" is an order."""
    order = re.compile(r'\w+ ?: ?(?:please )?(?:hold|wait|pending|pause|stop)\b', re.I | re.A)
    return re.sub(r'\b[Ii]nvariants?\b(?:(?!\b[Ii]nvariant)[^.,;])*? holds?\b', lambda said: said[0] if order.match(said[0]) else ' invariant ', re.sub('(?i)' + FIXES, fixes, line))


def unnamed(line):
    """The line without names from the code, such as R._end_hold. "_pending_" and "__HOLD__" are words in italics and bold."""
    return re.sub(r'(?a)[\w./]+', lambda m: 'x' if re.search(r'(?i)[a-z0-9.]_+[a-z0-9]', m[0]) and not re.search(r'^_.*_[./]*$', m[0]) else m[0], line)


def described(raw):
    """True for a ruling with no tag: "Chair Gate: cleared (R5 what it was about). Invariant: ... Fuzzer: ...". "FX atlas request" and "unless
    it is cached" describe the code in that one sentence. Only the finds in FOUND are let through in the brackets, and only those in IN_CODE in the
    invariant. Every other word counts, however long the sentence is, as in "WAIT for the rerun"."""
    found = len(raw) <= 5000 and DESCRIBED.fullmatch(plain_marks(unnamed(raw)).rstrip())
    if not found:
        return False
    invariant, *more = re.split(r'(?<=[.!?]) (?=[A-Z])', found[3] or '')
    named, keep = (found[1] or '', found[2] or ''), lambda fix: fix[0]
    rest = ' '.join([named[0], FOUND.sub(' ', named[1]), IN_CODE.sub(' ', invariant), *more])
    return not any(HOLD.search(calm(part, keep)) or ASKS_FOR.search(part) for part in (*named, invariant)) \
        and not NOT_RULED.search(rest) and all(part.startswith('Fuzzer: ') and not HOLD.search(part) for part in more)


def chair_rules(lines, first):
    """Whether these lines are a ruling of the Chair in words, as chairRules in review_verdict.js."""
    raw = lines[first]
    if len(raw) > 5000 or STRUCK.search(raw):   # and nobody writes a ruling that long
        return False
    top = plain_marks(raw)
    chair = CHAIR.match(top)
    said = chair[1] if chair else ''
    if re.search(r'(?i)(?:^|:)\W*FIX[ -]?FIRST', said):
        return False
    if not first and CHAIR_OPENS.match(raw) and described(raw):
        return True
    if HOLD.search(calm(top)) or NOT_RULED.search(calm(top)):
        return False
    over = next((i for i, line in enumerate(lines) if OVERRIDE.match(line)), -1)
    return over >= 0 and not any(map(A_FENCE.fullmatch, lines[:over])) or not first and bool(CHAIR_OPENS.match(raw) and RULED.search(said))


def chair_line(text):
    """(text, whether the Chair stops the PR). Where the first line is a genuine Chair ruling, the FIX FIRST it settles is taken out of
    the text, and everything else in it is still read, with its code marks. In "cleared, but FIX FIRST." it is the Chair's own word. A
    quoted, struck out or fenced ruling, or one with a hold in it, stays whole. Any other line of the Chair but its order to merge stops the
    PR, as in review_verdict.js: "waiting for a second look", "NOT cleared", "not a new merge gate"."""
    lines = re.sub(r'\A(?:[^\S\n]*\n)+', '', text).split('\n')
    first = first_words(lines)
    chair = CHAIR.match(plain_marks(lines[first]))
    if not chair:
        return text, False
    if not chair_rules(lines, first):
        return text, not CHAIR_ORDER.fullmatch(chair[1])
    kept = re.sub(r'\s+', ' ', re.sub(r'(?i)[_*]|</?[a-z]{1,6}>', ' ', lines[first]))
    own = lambda m: re.search(r'(?i)(?:\b(?:but|so|please)|[,.;!>-](?:\W*and)?)\W*$', kept[max(0, m.start() - 9):m.start()]) and re.match(r'\W*(?:$|[.;!])', kept[m.end():m.end() + 9])
    settled = calm(kept, lambda m: m[0] if own(m) else ' ')
    return '\n'.join(settled if i == first else line if NOT_RULED.search(line) else EARLIER.sub(r'\1', line) for i, line in enumerate(lines)), False


# ---- Issue 4736: machine tags. A comment with a valid tag is read by its tags and nothing else. The rules and the names are those of
# review_verdict.js, with the reasons there. Change both files together: where_ryan_plays_tests.js runs both on the same comments.
VOICES = ('Neon', 'Opus', 'Claude', 'Astra', 'Codex', 'DeepSeek', 'Board', 'Gemini', 'Fable', 'Sonnet')   # the last three give no header
seat_named = lambda name: next((seat for seat in VOICES if seat.lower() == name.lower()), None)
CLEARS, STOPPED = re.compile(r'<!-- vs-chair action=clear round=([1-9]\d*) at=([0-9a-f]{40}) -->\s*', re.A), re.compile(r' {0,3}<!-- vs-(?:(hold)|chair action=hold)\b[^<>]*-->\s*', re.A)
plain_marks = lambda line: re.sub(r'\s+', ' ', re.sub(r'(?i)[_*`]|</?[a-z]{1,6}>', ' ', line))
HEADER = re.compile(r'\W*(\w+) (?:blind review R\d+|\(review\)) ?:(.*)', re.A)
CLAUSES = (lambda some, main, refs: (lambda clause: '%s(?:,%s)*' % (clause, clause))('(?:' + '|'.join((
    r'(?:(?:at|on) )?(?:(?:head|commit) )?[a-f0-9]{40}', r'delta (?:from )?(?:R\d+|(?:R\d+ )?%s(?:\.\.%s)?)(?:\+merge with %s %s)?' % (some, some, main, some),
    'base (?:%s )?%s' % (main, some), 'merged with %s %s' % (main, some), refs)) + ')'))(r'(?:[a-f0-9]{40}|(?=[a-f]*\d)[a-f0-9]{7,39})', '(?:origin/)?main', r'(?:Refs|Issue|PR)#\d+')
PASSED = re.compile(r' ?CODE PASS(?: for PR#\d+)?(?: %s)?(?:\(%s\))?(?:\.(?:Refs|Issue|PR)#\d+(?:,(?:Refs|Issue|PR)#\d+)*)?\.?' % (CLAUSES, CLAUSES), re.I | re.A)
BOARD_PASS = re.compile(r'(?a)Board \(review\): CODE PASS at [a-f0-9]{40}\s*')
GIVES = re.compile(r'[^\w>]*(%s)\b.*\bCODE PASS\b' % '|'.join(VOICES[:-3]), re.I | re.A)
FIRST_PIN = re.compile(r'(?:^ ?CODE PASS(?: for PR#\d+)? |[(,])(?:(?:at|on) )?(?:(?:head|commit) )?([a-f0-9]{40})(?=[,).(]|$)', re.I | re.A)
HEAD_LINE = re.compile(r'[*_]{0,3}(?:head|reviewed commit)[*_]{0,3}:[*_]{0,3} ?[*_`]{0,4}([a-f0-9]{40})(?![a-z0-9])', re.I)
A_FENCE = re.compile(r'(?:[\s>*+-]|\d+[.)]\s)*(?:`{3,}[^`]*|~{3,}.*)')
struck = lambda line: re.search(r'(?i)~~|<(?:del|s|strike)\b[^>]*>', line)


def signals(text):
    """The vs-hold and vs-chair tags, as (what each says, its round, its commit or None). A hold counts on any line of its own outside a code
    example, also with a slip in it. A clear counts only in full, on the last line with text."""
    lines, said = text.rstrip().split('\n'), []
    for i, line in enumerate(lines):
        last, stops = i == len(lines) - 1, not re.search(r'\bat=(?![a-f0-9]{7})', line) and STOPPED.fullmatch(line)
        clears = last and CLEARS.fullmatch(line)
        if not stops and not clears:
            continue
        above = '\n'.join(lines[:i])
        still_open = unclosed(above), unclosed(uncommented(above, ''))
        if stops and (last or not all(still_open)):
            name, turn, at = (re.search(r'(?a:\b%s)' % part, line) for part in (r'reviewer=([\w-]+)', r'round=(\d+)', r'at=([a-f0-9]{40})\b'))
            seat = next(filter(None, map(seat_named, re.split('[^a-z]', name[1].lower()))), 'Board') if name else 'Board'
            said.append(((seat if stops[1] else 'Chair', 'code', 'hold', {''}), int(turn[1]) if turn else 0, at and at[1]))   # '' starts every commit, so it holds every head
        elif clears and not any(still_open):
            said.append((('Chair', 'code', 'cleared', set()), int(clears[1]), clears[2]))
    return said


# A line that gives a reviewer's own verdict, in the forms used on PRs, and the round in it. Three digits are a ruling, not a round.
ROUND = r'R(?:ound)?[ -]?\d{1,2}\b'


def verdict_line(word):
    who, aside, ends = r"(?:neon|opus|claude|astra|codex|deepseek|board)\b(?!['\u2019])", r'(?: ?\([^)]*\))?', r'(?= ?(?:$|[(|,.;:]| (?:at|on|for)\b| [a-f0-9]{7,40}\b))'
    return re.compile(rf'[^\w>]*(?:(?:{ROUND} (?:from|by) )?{who}[^:|]*[:|]\W*(?:{word}\b|{ROUND}\W*{word}\b{ends})|'
                      rf'{who}(?: [\d.]+)?{aside}(?: (?:cross-family|blind|visual|review|look))*(?: {ROUND})?{aside} {word}\b{ends}|'
                      rf'(?:{ROUND}\W*)?{word}(?: (?:at|on))?(?: [a-f0-9]{{7,40}})? ?[|(,] ?(?:by |from )?{who}[^|]*)', re.I | re.A)


FAILED, GAVE_PASS = verdict_line('FIX(?:ES)?[ -]?FIRST'), verdict_line('(?:CODE )?PASS')
NAMES = re.compile(r'\b(%s)\b(?!/\w+-\d|\.[a-z]{2,4}\b)' % '|'.join(VOICES), re.I | re.A)


def headline(raw):
    """(reviewer, the words after the header, whether it holds the PR, the first commit or None) of line 1, or None for any other line. The
    header may have a version ("Astra 6.3 blind review R3: ..."). A FIX FIRST counts in every form that the Chair gate reads."""
    if len(raw) > 5000:
        return None
    line = plain_marks(raw).rstrip()
    header, failed = HEADER.fullmatch(re.sub(r'(?a)^(\W*\w+) \d[\d.]*(?= (?:blind review|\(review\)))', r'\1', line)), FAILED.match(line)
    seat = header and seat_named(header[1])
    seat = seat if seat and seat not in VOICES[-3:] else failed and NAMES.search(failed[0]) and seat_named(NAMES.search(failed[0])[1])
    if not seat:
        return None
    sha = re.search(r'(?ai)\b[a-f0-9]{40}\b', line)
    return seat, re.sub(r' ?([(),.;+#]) ?', r'\1', header[2] if header else ''), bool(failed or HOLD.search(line)), sha and sha[0].lower()


def first_words(lines):
    """The number of the first line that shows words, below fences, tags and hidden comments."""
    text = '\n'.join(lines)
    end, blank = text.rfind('>') + 1, lambda m: re.sub(r'[^\n]', ' ', m[0])
    text = re.sub(r'(?i)<!--[\s\S]*?-->|<[a-z/!?][^>]*>', blank, text[:end]) + text[end:]
    text = re.sub(r'(?m)^[^\S\n]*\[[^\]\n]+\]:.*$|&#?\w{1,30};', blank, text)
    return next((i for i, line in enumerate(text.split('\n')) if not A_FENCE.fullmatch(lines[i]) and re.search(r'(?ai)[a-z0-9]', line)), 0)


def judged(verdict):
    """The commits that a plain verdict gives its word on. A base, the start of a delta and the main that was merged are none."""
    verdict = re.sub(r'(?ai)\b(?:base (?:(?:origin/)?main )?|merged? with (?:origin/)?main )[a-f0-9]{7,40}', '', verdict)
    verdict = re.sub(r'(?ai)\bdelta (?:from )?(?:R\d+ )?[a-f0-9]{7,40}(?:\.\.([a-f0-9]{7,40}))?', lambda m: ' ' + (m[1] or ''), verdict)
    return [sha.lower() for sha in re.findall(r'(?ai)\b[a-f0-9]{7,40}\b', verdict)]


def plainly(raw, head):
    """The verdict of line 1 where that is the plain one: the clauses of PASSED and nothing after them. Else None."""
    said = head and re.sub(r'(?ai)^ ?(?:CODE )?PASS\b', ' CODE PASS', head[1])
    fits = head and (BOARD_PASS.fullmatch(raw) if head[0] == 'Board' and re.match(r'(?ai) ?CODE PASS\b', head[1]) else PASSED.fullmatch(said))
    return said if fits and not struck(raw) and not sampled(raw[:re.search(r'(?i)\bPASS\b|$', raw).end()]) else None


def agrees(tag, lines, head):
    """True while line 1 is the plain verdict of the passing tag: the same reviewer, verdict and commit. Any other word there, whatever it
    says, makes the tag say nothing."""
    name, _, word, at = tag
    said = plainly(lines[0], head)
    if not said or family(head[0]) != family(name) or bool(re.match(r'(?ai) ?CODE PASS\b', head[1])) != (word == 'CODE_PASS') or not all(map(at.startswith, judged(said))):
        return False
    pin = FIRST_PIN.search(said) or HEAD_LINE.match(next((line for line in lines[1:] if line.strip()), ''))
    return not pin or pin[1].lower() == at


def muddled(body):
    """(reviewer, line) of a first line with words that gives CODE PASS and has something else beside it: "CODE PASS at SHA (HOLD)". Else None."""
    lines, _, first, *_ = opened(body)
    raw = lines[first]
    seat = GIVES.match(plain_marks(raw))
    return (seat_named(seat[1]), raw.lower()) if seat and (seat_named(seat[1]) != 'Board' or headline(raw)) and (first or not plainly(raw, headline(raw))) else None


def opened(body):
    """What the tags of a comment say, as opening() in review_verdict.js: its lines without the verdict tag, that tag, the number of the first
    line that shows words, (what each valid tag says, its round, its commit), whether the text is not read, and whether a vs-chair tag is in it.
    A first line that holds the PR is still read beside a hold tag that does not say the same: another reviewer's name, or another commit."""
    text = ADVISORY.sub('advisory', re.sub(r'\A(?:[^\S\n]*\n)+', '', one_end(body)))
    (rest, tag), seen, head = split_tag(text), signals(text), headline(text.split('\n')[0])
    tag = tag if tag and seat_named(tag[0]) else None
    if not tag:
        rest = text
    lines, chaired = rest.split('\n'), bool(re.search(r'(?m)^ {0,3}<!-- vs-chair\b', text))
    first, same = first_words(lines), tag and head and family(tag[0]) == family(head[0])
    who = head[0] if same else tag and tag[0]
    fix = [((who, 'code', 'hold', {tag[3]}), int(tag[1]), tag[3])] if tag and tag[2] == 'FIX_FIRST' else []
    stops = [one for one in seen if one[0][2] == 'hold'] + fix
    if stops:
        said, alone = stops, not (head and head[2]) or bool(fix and same and (head[3] or tag[3]) == tag[3])
    else:
        alone = not first and (bool(CLEARED.fullmatch(lines[0])) if seen else bool(tag and agrees(tag, lines, head)))
        said = [] if not alone else seen or [((who, 'code' if tag[2] == 'CODE_PASS' else 'visual', 'pass', {tag[3]}), int(tag[1]), tag[3])]
    return lines, tag, first, said, alone, chaired


def read_tags(body):
    """(what the valid tags of a comment say, whether its text is not read)."""
    *_, said, alone, _ = opened(body)
    return [one for one, *_ in said], alone


def read_verdicts(body, own=()):
    """Every verdict of a comment, the strictest first. A hold on another commit under a pass is no verdict on the commit that passed,
    so it comes last, as 'elsewhere' (issue 4609)."""
    elsewhere = []
    return read_strictest(body, own, elsewhere) + [said for i, said in enumerate(elsewhere) if said not in elsewhere[:i]]


def read_strictest(body, own, elsewhere):
    """The verdict of the text and of its tag, the strictest first. A FIX_FIRST tag always holds its commit. Any other tag has to
    say what the plain text says. It names the commit where the text names none. It passes nothing by itself. While its first line agrees
    with it, the rest of the text is not read (issue 4736). Otherwise a hold or a withdrawal there is heard as that reviewer's (issue 4609)."""
    tagged, alone = read_tags(body)
    if alone:
        return tagged
    said = read_text(body, own, elsewhere)
    return [one for one in tagged if one not in said] + said


def read_text(body, own, elsewhere):
    """The verdict of a comment without a valid tag, or beside a hold tag that says something else. A Chair line that is no ruling holds
    every head, whatever else stands there, as in review_verdict.js."""
    text, tag = split_tag(ADVISORY.sub('advisory', one_end(body)))
    text, stopped = chair_line(text)
    chair, said = ('Board', 'code', 'hold', set()), read_worded(text, tag, own, elsewhere)
    return [chair, *(one for one in said if one != chair)] if stopped else said


def read_worded(text, tag, own, elsewhere):
    """What the words of a comment say, and its verdict tag beside them."""
    said = read_shown(text, own, elsewhere)
    if not tag:
        return [said] if said else []
    name, turn, word, at = tag
    kin = lambda: said and family(said[0]) == family(name)
    if said and said[2] == 'hold' and said[0] == NAMELESS:
        said = (name, *said[1:])   # a hold without a name is of the reviewer whose tag stands below it
    if not said:
        titled = read_shown('%s blind review R%s\n\n%s' % (name, turn, text), own)
        said = titled if titled and titled[2] in ('hold', 'withdrawn') else None
    strict = [said] if said and said[2] in ('hold', 'withdrawn') else []
    if word == 'FIX_FIRST':
        return [(said[0] if kin() else name, 'code', 'hold', {at})] + strict
    kind = 'code' if word == 'CODE_PASS' else 'visual'
    if not strict and said and said[2:] == ('unclear', set()):
        shown = [re.sub(r'[*_`]', ' ', line) for line in rejoined(visible(text)).split('\n')]
        near = NEAR_HEAD.findall('\n'.join(shown)) + [c for line in shown for head in [NEAR_HEAD.search(line)] if head for c in ON_LINE.findall(line, head.start(1))]
        if max(map(len, shown)) <= 5000 and not any(map(HEAD_MOVED.search, shown)) and all(at.startswith(c.lower()) for c in (*near, *commits_in(BASE.sub('', text)))):
            said = read_shown(re.sub(r'(?i)\b((?:CODE )?PASS)\b', r'\1 at ' + at, text, count=1), own)
            strict = [said] if said and said[2] in ('hold', 'withdrawn') else []
    top = text.split('\n')[0]
    if strict or kin() and said[1:] == (kind, 'pass', {at}) and (plainly(top, headline(top)) or not headline(top)):
        return [said]
    return [(said[0] if said else name, 'visual' if kind == 'visual' and (not said or said[1] == 'visual') else 'code', 'unclear', {at} | (said[3] if said else set()))]


def read_verdict(body, own=()):
    """The strictest verdict of a comment, or None."""
    return next(iter(read_verdicts(body, own)), None)


# The shown lines as prose: every soft wrap undone and code taken out, so that "Do not" above "auto-merge." reads as one sentence. A
# blank line, a heading, a list item, a quote, a table row or a fence starts a new paragraph. Pages here also have lines with one
# statement each, so a capital word starts one too, unless the line above still hangs, and so does a sentence that says there is no hold.
NEW_BLOCK, ONE_LINE, CAPITAL = re.compile(r'#{1,6}\s|[-+*]\s|\d+[.)]\s|\|'), re.compile(r'#{1,6}\s|\|'), re.compile(r'[^A-Za-z0-9]*(?:[A-Z][a-z]|I(?:\s|$))')
HANGS = re.compile(r"(?:(?<![^\W_])(?:an?|the|no|not|never|longer|my|our|this|that|it|to|is|be|of|for|on|at|by|with|from|and|or|but|so|if|i|we|do|does|can|cannot|must|should|will|please|enable|still|now|code|fix|request(?:ing)?|changes|combine|needs?|turn|switch|keep|leave|pause|disable|cancel|disarm|auto[\s-]?merge|take|withdraw|retract|revoke|rescind|withholding|consider|want|stay|remain|off|one|two|three|open|another|new|before|hold(?:ing)?|stop|wait|count|send|means)|n['\u2019]t|[,(])[*_]*$", re.I)
SPAN = re.compile(r'(?<!`)(`+)(?!`)(.*?)(?<!`)\1(?!`)')


def few_marks(line):
    """Forty marks in a row say no more than one, and they are slow to search. One of the kind stays: the end of a sentence, a label
    or a dash."""
    return re.sub(r'\W{40,}', lambda m: ' . ' if re.search(r'[.;!?]\s', m[0]) else ' | ' if re.search(r'[:|(]', m[0]) else ' - ', line)


def in_pieces(line):
    """A line or a paragraph too long to read as one, in pieces that overlap, so no phrase is cut in two."""
    if len(line) <= 5000:
        return [line]
    pieces = [re.sub(r'^\S*\s', '', line[at:at + 2000]) if at else line[:2000] for at in range(0, len(line), 1700)]   # no piece starts or ends inside a word
    return [re.sub(r'\s\S*$', '', piece) if at * 1700 + 2000 < len(line) else piece for at, piece in enumerate(pieces)]


def stops_alone(said, own):
    """Whether a code span stops something or takes a pass back by itself, as if a pass stood above it."""
    under = '', 'code', True
    return any(True for _ in live_holds(said, own, True, True, under, True)) or any(True for _ in taken_back([said], under, own))


# A line surely goes on in the next one after "do not", "so" or a comma, and inside a quotation. "The wake is off" can be a whole sentence.
UNFINISHED = re.compile(r"(?:(?<![^\W_])(?:an?|the|no|not|never|cannot|without|to|so|and|or|but|if|when|because|since|until|unless|of|by|is|are|be|was|were|must|should|will|would|can|could|may|do|does|did|i|we|please|(?:so|and|but|if|when|that|because|while|until|where)\s+(?:it|they)|no\s+longer|which|means)|n['\u2019]t|[,(])[*_]*$", re.I)


def left_open(line):
    """The mark that would close the quotation or the code that a line leaves open."""
    text = SPAN.sub(' ', line)
    return next((mark for pattern, mark in ((r'`(?=\S)[^`]*$', '`'), (r'(?<![\w"])"(?=\S)[^"]*$', '"'), (r'\u201c[^\u201c\u201d]*$', '\u201d')) if re.search(pattern, text)), '')


def goes_on(last, words, quoting):
    """Whether a line surely goes on in the next. A capital can open a new sentence: "Hold this PR." under "The answer is no"."""
    return not re.match(r'\W*[A-Z][a-z]', words) and (quoting or UNFINISHED.search(last) or re.match(r'(?:to|of|than|nor|which)\b', words) or re.search(r'(?i)\b(?:pr|issue)$', last) and re.match(r'#?\d', words))


def unwrapped(lines, own=()):
    """The shown lines as the reading line by line takes them: "do not" above "hold this PR." is one line and holds nothing. The first
    line stands by itself. A code span that only shows a stop is taken out, as a quotation is passed over."""
    has = lambda line: re.search(r'[a-z0-9]', line, re.I)
    block = lambda line: not has(line) or MARK.match(line) or NEW_BLOCK.match(re.sub(r'^[\s>]+', '', line))
    top = next((i for i, line in enumerate(lines) if has(line)), -1)
    out, open_, quoted, mark = [], False, False, ''
    for i, line in enumerate(lines):
        words, quote, last = re.sub(r'^[\s>]+', '', line), re.match(r'\s*>', line), out[-1].rstrip() if out else ''
        closed = False
        for after in lines[i:i + 9] if mark else ():
            if block(after):
                break
            closed = closed or mark in after
        joins = open_ and not block(line) and (not quote or quoted) and len(last) + len(words) < 5000 and goes_on(last[-40:], words, closed)
        if joins:
            out[-1] = last + ' ' + words
        else:
            out.append(line)
        if not joins or not mark:
            mark = left_open(words)
        elif mark in words:
            mark = left_open(words.split(mark, 1)[1])
        open_, quoted = i > top and has(words) and not MARK.match(line) and not ONE_LINE.match(words), quote
    for i, line in enumerate(out):
        if i <= top or len(line) > 5000 or '`' not in line:
            continue
        # each span as a quotation of the same length, to ask whether it is an example
        pad = lambda m: ' ' * (len(m[1]) - 1)
        shown = only_shown(SPAN.sub(lambda m: pad(m) + '\u201c' + re.sub(r'[\u201c\u201d]', "'", m[2]) + '\u201d' + pad(m), line))
        out[i] = SPAN.sub(lambda m: ' x ' if stops_alone(m[2], own) and shown(m.start(2), m.start(2)) else m[0], line)
    return out


def prose(lines, own=()):
    out, alone, open_, quoted, i = [], set(), False, False, -1
    while i + 1 < len(lines):
        i += 1
        mark = MARK.match(lines[i])
        if mark:
            # Only a fence that surely closes takes its lines out. One without an end is asked for once.
            lead = re.sub(r'[^\s>]', ' ', mark[1])
            closes = lambda m: m and m[1] == lead and m[2].startswith(mark[2]) and not m[3].strip(' \t')
            end = None if mark[1] + mark[2] in alone else next((j for j in range(i + 1, len(lines)) if closes(MARK.match(lines[j]))), None)
            if end is None:
                alone.add(mark[1] + mark[2])
            else:
                i = end
            open_ = False
            continue
        before, line = re.match(r'([\s>]*)([\s\S]*)\Z', lines[i]).groups()
        quote, last = '>' in before, out[-1][-300:] if out else ''
        if not re.search(r'[a-z0-9]', line, re.I):
            open_ = False
            continue
        if not open_ or NEW_BLOCK.match(line) or quote and not quoted or CAPITAL.match(line) and not HANGS.search(last.rstrip()[-40:]) \
                or OVER.fullmatch(last[slice(*sentence(last, len(last)))]) or OVER.fullmatch(line[slice(*sentence(line, 0))]):
            out.append(line)
        else:
            out[-1] += ('' if re.search(r'\w-$', last) else ' ') + line
        open_, quoted = not ONE_LINE.match(line), quote
    # A code span that stops something by itself is a quotation. Any other one is a word of its sentence ("Do not `auto-merge`").
    return [SPAN.sub(lambda m: ' x ' if stops_alone(m[2], own) else m[0], line) for whole in out for line in in_pieces(few_marks(whole))]


def read_shown(body, own=(), elsewhere=None):
    """What read_lines says of a comment without its tag. Where HTML is cut out, the words beside it are read joined ("HO<!-- x -->LD", as
    GitHub shows it) and apart ("off.<!-- x -->HOLD"). Each is read line by line and as prose, and the strictest reading counts."""
    said = []
    for shown in [visible(body)] + ([visible(body, ' ')] if '<' in (body or '') else []):
        lines = shown.splitlines()
        plain = read_lines(rejoined('\n'.join(unwrapped(lines, own))), own, elsewhere)
        if plain and plain[2] in ('pass', 'unclear'):   # the line of a pass stands by itself. Any other first line can run on
            top = next((i for i, line in enumerate(lines) if re.search(r'[a-z0-9]', line, re.I)), 0) + 1
            lines[top:top] = ['']
        said += [plain, read_lines('\n\n'.join(prose(lines, own)), own, elsewhere, True)]
    if all(one == said[0] for one in said):
        return said[0][:2] + ('unclear', said[0][3]) if said[0] and said[0][2] == 'pass' and sampled(body) else said[0]
    for word in ('hold', 'withdrawn', 'unclear'):
        ones = [one for one in said if one and one[2] == word]
        if ones:   # the widest of them: everyone's, about the code, and on every head unless all name a commit
            return '' if any(not one[0] for one in ones) else ones[0][0], 'code' if any(one[1] == 'code' for one in ones) else 'visual', word, set().union(*(one[3] for one in ones)) if all(one[3] for one in ones) else set()
    some = next(one for one in said if one)
    return some[:2] + ('unclear', some[3])   # they do not agree on a pass


def read_lines(text, own=(), elsewhere=None, as_prose=False):
    """(reviewer, 'code' or 'visual', 'hold', 'withdrawn', 'pass' or 'unclear', commits) for a review, else None. The whole
    comment is read: a hold on any line beats a pass on any other, so does a pass taken back, and doubt never passes. A hold with
    no commit has an empty set. A withdrawal with no reviewer takes back everyone's pass. A hold under a plain pass that is pinned to
    other commits goes to the list elsewhere. In prose every sentence is heard, whatever the comment calls itself."""
    # bold, italics and code marks go, every kind of hyphen is one, and so is every run of spaces
    lines = [re.sub(r'\s+', ' ', re.sub(r'^[#\s]+|[*`]|(?<!\w)_+|(?<!_)_+(?!\w)', '', re.sub(r'[\u2010-\u2015]', '-', re.sub(r'(?i)(?<=\w)[\u2014\u2015](?=[a-z])', ' - ', line)))).strip() for line in text.splitlines()]
    lines = [few_marks(re.sub(r'[\s:|(]{9,}', ' | ', line)) for line in lines if line]   # a long run of separators is slow to search
    lines = [line for line in lines if len(line) <= 5000] or ['']   # prose() has a longer one in pieces
    first, top = lines[0], None if as_prose else lines[0]
    named, plain = SEAT.search(first), not plain_rest(re.sub(ANY_HOLD, '', VISUAL.sub('', first)))
    titled = REVIEW_WORD.search(first)
    review = titled and (named or plain)
    given = read_pass(lines, review and named and plain)   # below a heading a pass is read only when the heading is plain
    sure = given and given[1:3] == ('code', True)
    heard, holds = as_prose or review or named and plain or OPENS.match(first) or given or re.search(r'\b(?:board|chair)\b', first, re.I), []
    for line, hold in ((line, hold) for line in lines for hold in live_holds(line, own, heard, len(lines) == 1, given, as_prose, line is top)):
        before = I_SAY.sub('', line[max(0, hold.start(1) - 2000):hold.start(1)]).strip()
        # Any hold counts in a review, in a comment that gives a pass, below or after a seat's name, and where the first line has
        # the Board in it. Elsewhere it has to be the line's verdict ("Neon: FIX FIRST").
        if not (heard or VERDICT_LABEL.fullmatch(before) or SEAT.search(before) and not plain_rest(before) or line is first and titled):
            continue
        commits = pinned_to(line, hold, '' if line is first else first)
        if line is first:
            holds.append((reviewer(before, first), before or first, commits))
        else:
            # A plain first line names the commit under review. One with more words may name an earlier round's.
            who = reviewer(first, first) or (reviewer(before, line) if re.match(r'\W*' + SEAT.pattern, line, re.I) else '')   # or the line's own
            if sure and commits and not any(full.startswith(c) for c in commits for full in given[3]):
                if elsewhere is not None:
                    elsewhere.append((given[0], 'code', 'elsewhere', commits))
                continue
            holds.append((who, first, commits or (commits_in(first) if plain and one_round(first) else set())))
        if holds and not holds[-1][2] and (holds[-1][0] or len(holds) > 50):
            break   # it holds every head already, and nothing further down changes that
    if holds:
        look = all(picture_hold(where, first, lines) for _, where, _ in holds)   # a picture pass must not lift a code hold
        commits = set() if any(not c for *_, c in holds) else set().union(*(c for *_, c in holds))
        return next((seat for seat, *_ in holds if seat), NAMELESS), 'visual' if look else 'code', 'hold', commits
    return withdrawal(lines, given, own, top) or given and (given[0], given[1], 'pass' if given[2] else 'unclear', given[3])


CHAIR_ROUND = 3


def on_time(note):
    return note.get('created_at') or note.get('submitted_at') or ''


FAILED_AT = re.compile(r'\bFIX(?:ES)?[ -]?FIRST\W{0,3}(?:(?:at|on|for) \W?)?(?:(?:head|commit) \W?)?([a-f0-9]{40})\b', re.I | re.A)


def commit_of(lines, failed, given):
    """The commit that a comment gives its verdict on, as commitOf in review_verdict.js: the one on its plain FIX FIRST line, whatever tag stands
    below, then the one of a tag that counts, then a "Head:" line, then the text where it names just one. Nothing hidden names one."""
    shown = [re.sub(r'<!--[^\n]*?(?:-->|$)', ' ', line) for line in lines]
    def one(text):
        named = {sha for sha in judged(plain_marks(text)) if len(sha) == 40}
        return named.pop() if len(named) == 1 else None
    line = '' if failed is None else shown[failed]
    at, heads = FAILED_AT.search(plain_marks(line)), (HEAD_LINE.match(text) for text in shown)
    return at and at[1].lower() or one(line) or given or next((head[1].lower() for head in heads if head), None) or one('\n'.join(shown))


def chair_gate(sha, comments, reviews):
    """(the last round that failed, whether the Chair gate stops this head, whether a vs-chair hold does), as round4ChairGate in
    review_verdict.js, with the reasons there. A pass lifts none of it: only a ruling of the Chair that is newer than the last failed round
    does (R597). A vs-chair clear has to be of that round or a later one, and name the commit that it stopped at or this head."""
    said, seen, now, last = [], {}, 0, 0
    notes = [*comments, *(note for note in reviews if note.get('state') not in ('PENDING', 'DISMISSED'))]
    for note in sorted((note for note in notes if (note.get('user') or {}).get('login') == OWNER), key=on_time):
        body = one_end(note.get('body'))
        lines, tag, first, tags, alone, chaired = opened(body)
        at, top = lambda stops: max(on_time(note), note.get('updated_at') or '') if stops else on_time(note), plain_marks(lines[first])
        chair = not alone and CHAIR.match(top)
        find = lambda verdict: next(((found[0], i) for i, found in enumerate(map(verdict.match, map(plain_marks, lines[:first + 1]))) if found and not chair), None)
        failed = find(FAILED)
        fails = bool(failed or tag and tag[2] == 'FIX_FIRST')
        for (seat, _, word, _), turn, commit in tags:
            if seat == 'Chair':
                said.append((at(word == 'hold'), word == 'hold', True, turn, commit))
        numbered = max([0, int(tag[1]) if tag else 0, *(int(re.search(r'\d+', found)[0]) for found in re.findall(r'(?ai)\b' + ROUND, (failed or find(GAVE_PASS) or [''])[0]))])
        counts, its = tag and (tag[2] == 'FIX_FIRST' or any(seat != 'Chair' and word == 'pass' for (seat, _, word, _), *_ in tags)), 0
        head = commit_of(lines, failed and failed[1], tag[3] if counts else None)
        if fails or numbered:
            its = numbered or seen.get(head) or now + 1
            if head:
                seen[head] = max(its, seen.get(head, 0))
            now = max(now, its)
            last = max(last, its) if fails else last
        ruled = not alone and chair_rules(lines, first)
        stops = bool(fails or chair and not ruled and HOLD.search(calm(top)))
        if stops or ruled and not chaired:
            said.append((at(stops), stops, False, its, head or note.get('commit_id')))
    failed = held = None
    still = False
    for _, stops, chair, turn, commit in sorted(said, key=lambda one: (one[0], one[1] and one[0] > '')):   # in the same second a stop comes last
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
    """({(reviewer, kind): 'pass', 'hold' or 'gone'}, [why a pass did not count]) at this commit. Each reviewer's newest word wins. A plain
    pass counts from when it was posted, and any other word from the last edit of its comment, after a pass in the same second (issue
    4609): a hold edited into an old comment is newer than a pass given since, and a small edit to an old pass lifts no hold.

    A pass counts only when its header is plain and names this one commit. A hold that names no commit counts against every
    head until that reviewer passes this one. A visual verdict never stands for a code review, or lifts a code hold.
    GitHub's own approval passes nothing by itself: its text needs the same plain CODE PASS. Requested changes hold until
    an approval that has it. Only the owner's account speaks for a reviewer (every seat posts through it). A word that takes a pass back
    takes those of its whole model family, whichever of its names it is signed with. A first line that gives this commit CODE PASS
    with another word beside it, "CODE PASS at SHA (HOLD)", stays as 'gone' until that family passes, as in review_verdict.js (issue 4736)."""
    standing, notes = {}, []
    said = [(c.get('created_at') or '', c, None) for c in comments] + [(v.get('submitted_at') or '', v, v.get('state')) for v in reviews]
    rows = []
    for at, note, state in said:
        if (note.get('user') or {}).get('login') == OWNER and state not in ('PENDING', 'DISMISSED'):
            for verdict in read_verdicts(note.get('body'), own) or [None]:
                stops = not verdict or verdict[2] not in ('pass', 'cleared') or state == 'CHANGES_REQUESTED'
                rows.append((max(at, note.get('updated_at') or '') if stops else at, stops, note, state, verdict))
    for *_, note, state, verdict in sorted(rows, key=lambda row: (row[0], row[1] and row[0] > '')):   # rows without a time keep their order
        on = note.get('commit_id')   # GitHub's own pin on a review; a comment has none
        if state == 'CHANGES_REQUESTED':
            standing['GitHub review', 'code'] = 'hold'
        if verdict is None:
            continue
        seat, kind, word, commits = verdict
        if seat == 'Chair':
            continue   # the Chair clears no code, and chair_gate says if its own hold still stands (issue 4736)
        commits = commits or ({on} if on else set())
        about = not commits or any(sha.startswith(commit) for commit in commits)
        if word == 'hold':
            # A hold on another commit does not count here, unless its text or GitHub's own pin names this one after all.
            if about or on == sha or not read_tags(note['body'])[1] and sha[:7] in note['body'].lower():
                standing[seat, kind] = 'hold'
        elif word == 'elsewhere':
            if about:
                standing[seat, kind] = 'hold'
        elif word == 'withdrawn':
            if about:
                for who in [who for who, had in standing.items() if had == 'pass' and family(seat) in ('', family(who[0])) and kind in ('code', who[1])]:
                    del standing[who]
                notes.append('%s was taken back, or has a word like withdrawn or superseded in it. Post the plain line again by itself'
                             % (seat + "'s pass" if seat else 'every earlier pass'))
        elif about:
            if word == 'pass' and on in (None, sha):
                for who in [who for who, had in standing.items() if had != 'pass' and family(seat) == family(who[0]) and kind == who[1]]:
                    del standing[who]   # one model family is one reviewer, whichever of its names a hold tag has
                standing[seat, kind] = 'pass'
                if kind == 'visual':
                    notes.append('%s passed the pictures, not the code' % seat)
                elif state == 'APPROVED':
                    standing.pop(('GitHub review', 'code'), None)
            else:
                # not a plain pass: it adds nothing, lifts no hold, and an older pass from the same reviewer no longer stands
                for who in [who for who, had in standing.items() if had == 'pass' and family(seat) == family(who[0]) and kind == who[1]]:
                    del standing[who]
                notes.append("%s's pass does not name exactly this one commit in a plain first line" % seat)
        mixed = word != 'pass' and kind == 'code' and muddled(note['body'])
        if mixed and (sha[:7] in mixed[1] and (word, mixed[0]) != ('withdrawn', 'Board') or word == 'unclear' and (about or on == sha)):
            standing.setdefault((mixed[0], kind), 'gone')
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
        own = {number, *map(int, re.findall(r'issue-(\d+)', pull['head']['ref']))}   # what "#4387 is on HOLD" may mean here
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
        last, stops, _ = chair_gate(sha, *said)
        if stops:
            gated.append('PR %d at round %d' % (number, last))
        for who, word in found.items():
            if standing.get(who) != 'hold' and not (word == 'pass' and standing.get(who) == 'gone'):   # on every pull request of this commit
                standing[who], by[who] = word, (number, run['id'])
    held = sorted('%s (%s, PR %d)' % (*who, by[who][0]) for who, word in standing.items() if word == 'hold')
    if held:
        raise Refused('held at %s by: %s' % (sha, ', '.join(held)))
    if gated:   # whatever passed since: only the Chair opens it
        raise Refused('the Chair gate (R597) stops %s: it ended in FIX FIRST and the Board Chair has not ruled since' % ', '.join(gated))
    passed = sorted(who for who, word in standing.items() if word == 'pass' and who[1] == 'code')
    if not passed:
        raise Refused('no code review has passed at %s%s' % (sha, ''.join('. ' + n for n in notes)))
    gone = sorted(who[0] for who, word in standing.items() if word == 'gone' and who[1] == 'code')
    if gone:
        raise Refused('at %s the first line of %s is no plain pass%s' % (sha, ', '.join(gone), ''.join('. ' + n for n in notes)))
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
