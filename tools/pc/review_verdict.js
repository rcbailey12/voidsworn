'use strict';

const { spawnSync } = require('node:child_process');
const { randomUUID } = require('node:crypto');
const { readFileSync } = require('node:fs');
const { parseArgs } = require('node:util');
const { hostedChecks, preflight: runPreflight } = require('../ci/pr_preflight');
const equiv = require('../ci/rebase_equiv');

const REPO = 'rcbailey12/voidsworn';
const REVIEWERS = new Map([['neon', 'Neon'], ['board', 'Board'], ['codex', 'Codex']]);
// The names reviewers open their verdicts with, by model family. Two passes from one family are one pass.
const FAMILIES = new Map([['neon', 'neon'], ['opus', 'claude'], ['claude', 'claude'],
  ['astra', 'codex'], ['codex', 'codex'], ['deepseek', 'deepseek']]);
// Board is a seat, and Neon, Claude or Codex can hold it. Its word can hold a PR, but it is never a family's pass.
const SIGNERS = new Map([...FAMILIES, ['board', 'board']]);
// Who can own a branch. Muse builds but does not review code. The API arms use OpenAI and Claude models.
const BUILDERS = new Map([...FAMILIES, ['muse', 'muse'], ['openai', 'codex'], ['sonnet', 'claude']]);
const CARRY = 'CARRY FORWARD';
// These say nothing about the code, so they neither pass nor hold it.
const NOT_CODE = ['PASS', 'MERGE', 'APPROVE', CARRY];

function gh(args, input) {
  const result = spawnSync('gh', args, {
    encoding: 'utf8', input, timeout: 30000, maxBuffer: 16 << 20, windowsHide: true,
  });
  if (result.error) throw result.error;
  if (result.status !== 0) throw new Error(result.stderr.trim() || `gh exited ${result.status}`);
  return result.stdout.trim();
}

// How every approval this helper posts begins.
const HELPER = new RegExp(`^(?:${[...REVIEWERS.values()].join('|')}) \\(review\\): (?:MERGE|APPROVE) at [a-f0-9]{40}`);

function approvalHeld(reviews) {
  // The Board and Neon can both post as rcbailey12. Do not overwrite the Board's request for changes. Dismissing that request
  // turns it into DISMISSED, and approving by hand after it lifts it too. An approval from this helper does not: a run that
  // was stopped by a late veto leaves one behind, and it would hide the veto from the next run.
  const latest = reviews.findLast(review => review.user?.login === 'rcbailey12' &&
    ['APPROVED', 'CHANGES_REQUESTED'].includes(review.state) && !(review.state === 'APPROVED' && HELPER.test(String(review.body || '').trimStart())));
  return latest?.state === 'CHANGES_REQUESTED';
}

// Markdown and HTML marks are not part of a name, a verdict or a SHA, and "_" would hide where one starts.
const plain = line => line.replace(/[_*`]|<\/?[a-z]{1,6}>/gi, ' ').replace(/\s+/g, ' ');

// These say themselves what they are: "battle.gd:1095-1151, 1160", "line 3292", "0.00015", "2026-12-23".
const PLAIN = [String.raw`\.(?:gd|gdshader|gdshaderinc|glsl|tscn|tres|godot|cfg|import|c?js|mjs|ts|py|ps1|psm1|bat|sh|md|txt|json|ya?ml|html|css|csv):\d{1,6}(?:-\d{1,6})?(?:, ?\d{1,6}(?:-\d{1,6})?)*(?!\w)`,
  String.raw`\blines? \d{1,6}(?:-\d{1,6})?(?!\w)`, String.raw`(?<![\w.])\d{1,3}\.\d+(?!\w)`, String.raw`(?<!\w)20\d\d(?<dash>[-/])\d\d?\k<dash>\d\d?(?!\w)`,
  // "#4361", "PR 4364", "opus/issue-4361". Not "Head: #5308".
  String.raw`(?<!\b(?:head|tip|sha|commit|at|is|was|onto|against|match|matches|matched|verified|rebased)\b[^a-z0-9]*)(?:#|\b(?:PRs?|issues?|refs?)[ -]#?|\/(?:issues|pull)\/)\d{1,6}(?!\w)`].join('|');
const plainOnes = new RegExp(PLAIN, 'gi'), PLAIN_OR_HEX = new RegExp(String.raw`${PLAIN}|(?<![a-z0-9]|[a-z0-9]_)[a-f0-9]{4,40}(?!_?[a-z0-9])`, 'gi');

// A number or word set as code is never an amount, whatever stands beside it (`5308`, `git checkout 5308`). \u2039 \u203a are put
// around it, so that nothing below can take it for one. Code runs from one row of backticks to the next row of the same length,
// read from the left. When a line has a row without a partner, a fence, a code tag or an escaped backtick, nobody can say from
// that line where the code ends, so "blurred" is true and all of the top lines are read as code. An indented line is code too.
const FENCE = /^(?:[\s>*+-]|\d+[.)]\s)*(?:`{3,}[^`]*|~{3,}.*)$/;
const SPAN = /(?<!`)(`+)(?!`)(.*?)(?<!`)\1(?!`)/g;
const blurred = line => FENCE.test(line) || /\\`|<\/?(?:code|kbd|samp|tt|pre|var)\b/i.test(line) || line.replace(SPAN, '').includes('`');
const asCode = text => text.replace(PLAIN_OR_HEX, word => /^[a-f0-9]+$/i.test(word) ? ` \u2039${word}\u203a ` : word);

// The two ways a line can look. "spaced" ends a word at every mark ("**Head**5308"), "shown" is the line as the page shows it
// ("5308**f9d6**" is one word). An "_" inside a word is part of it. Characters nobody can see are dropped.
const MARKS = /[*`]|(?<![a-z0-9])_|_(?![a-z0-9])|<\/?(?![a-f]{4,6}>)[a-z]{1,6}>/gi, UNSEEN = /[\u00ad\u200b-\u200f\u2060\ufeff]/g;
const spaced = (line, code = false) => (code || /^(?: {4}|\t)/.test(line) ? asCode(line.replace(UNSEEN, '')) : line.replace(UNSEEN, '').replace(SPAN, (all, ticks, inside) => ` ${asCode(inside)} `))
  .replace(MARKS, ' ').replace(/\s+/g, ' ').trim();
const shown = line => line.replace(UNSEEN, '').replace(/<!--.*?-->|<\/?[a-z][^>]*>/gi, '').replace(MARKS, '').replace(/\s+/g, ' ').trim();

// R597: the exact verdict a reviewer may add as the last line of a comment. Any other spelling is only an HTML comment.
const VERDICT_TAG = /^<!-- vs-verdict reviewer=(\w+) round=([1-9]\d*) verdict=(CODE_PASS|PASS|FIX_FIRST) at=([a-f0-9]{40}) -->\s*$/;
// The lines without the tag, and what the tag says (null without one).
function splitTag(lines) {
  const last = lines.findLastIndex(line => line.trim()), m = VERDICT_TAG.exec(lines[last] ?? ''), signer = SIGNERS.get(m?.[1].toLowerCase());
  return signer ? { rest: lines.slice(0, last), tag: { signer, round: Number(m[2]), verdict: m[3].replace('_', ' '), sha: m[4], line: m[0] } } : { rest: lines, tag: null };
}

// How a pass names commits. It pins one, and its top lines may name no other. Every word there made of 4 to 40 hex digits counts
// as a commit, wherever it stands and whatever stands around it, so line ends, ranges, "or" and slashes need no rules. Only the
// exact shapes below do not count. That refuses some honest passes, and those PRs then get a new blind review.
//
// "1050 files", "53 added files", "3441/3441 checks", "6176-byte", "RTX 5080" are left out when the noun ends its phrase. From the
// first line that speaks about a head, a check of one or a choice, or that names a commit, nothing is an amount any more, so an
// alternative on a later line counts too. "5308 checks out" and "Head: X or" above "5308 files" name a commit.
const AFTER = String.raw`(?=[.,;:)\]]|$| (?:and|in|of|on|across|per|with|were|are|pass|passed|passing|green|ok|failed|changed|added|lost)\b)`;
const AMOUNT = new RegExp(String.raw`(?<![\w./#\u2039-])(?:(?:(?:\d{1,6}(?:\/| of ))?\d{1,6} (?:ms|s|sec|mb|gb|kb|px|hz|deg|fps|bytes|lines|files|cases|tests|checks|shards|rows|hunks|frames)|\d{1,6} added (?:files|lines|tests|checks|cases|hunks))${AFTER}|\d{1,6}\/\d{1,6} (?:pass|passed|passing|green|ok|hulls|ships|seeds)\b|\d{1,6}-byte\b|RTX \d{4}(?!\w))`, 'gi');
const HEAD_TALK = /\b(?:heads?|tip|sha|commits?|at|from|onto|match\w*|equal\w*|against|re-?bas\w*|verif\w*|pin(?:s|ned)?|stands?|live|remote|actual\w*|either|or|vs|versus|instead|maybe|perhaps)\b|(?:^|\s)[/|=~]+(?=\s|$)|[-=~]>|\u2192/i;
// Runs of 7 or more hex digits count also with letters stuck to them. The start of "feedback" is not a SHA.
const hexIn = text => (text.match(/[a-z0-9]+/gi) || []).flatMap(word =>
  (word.match(/[a-f0-9]{7,}/gi) || []).filter(id => id === word || id.length > 9 || /\d/.test(id)));
const ONLY_HEAD = /^(?:head|reviewed commit): ?\u2039? ?[a-f0-9]{40} ?\u203a?\.?$/i;
function commitsIn(text) {
  let talk = false;
  text = text.split('\n').map(line => {
    const left = line.replace(plainOnes, ' , ');
    talk ||= (HEAD_TALK.test(left) || hexIn(left).length > 0) && !ONLY_HEAD.test(line);
    return talk ? left : left.replace(AMOUNT, ' , ');
  }).join('\n');
  // A part of a longer name ("wave2_4346_check") counts only with both digits and letters in it.
  return [...hexIn(text), ...text.match(/(?<![a-z0-9])(?=[a-f]*\d)(?=\d*[a-f])[a-f0-9]{4,6}(?![a-z0-9])/gi) || [],
    ...text.match(/(?<!\w)(?:\d{4,6}|[a-f]{4,6})(?!\w)/gi) || []].map(id => id.toLowerCase());
}

// A line that starts with a head label. Up to three words may stand before one with a colon ("PR #4364 head:"), and one before
// one without ("Live head X").
const LABEL = /^\W*(?:(?:(?:pinned|reviewed|new|old|current) )?(?:head|commit)\b|(?:[a-z0-9]+\W+){0,3}(?:head|commit|tip|sha)(?:\W+(?:sha|commit|is|was|at|reviewed))?\W*[:=]|(?:reviewed|(?:[a-z]+ )?(?:head|commit|tip|sha))\W+(?:[a-f0-9]{7,40}|(?=[a-f]*\d)[a-f0-9]{4,6})\b)/i;
const headMoved = line => /\bmoved\b|[-=~]>|\u2192/i.test(/\b(?:head|tip)\b(.*)/i.exec(line)?.[1] ?? '');
const MOVES = /[-=~]>|\u2192|\bmoved\b|\bfrom\b.*\bto\b|\bbase\W+(?:head|tip)\b/i;
// The first six lines, or the first four with text if those go further. A head label and the line after it count in the first
// ten. A line with nothing but small words and commits ("or", "at 5308") is not text, so it uses up none of the four.
const SMALL = /\b(?:or|and|aka|also|vs|versus|at|on|to|in|the|is|now|not|new|old|[a-f0-9]{4,40})\b/gi;
function linesOf(body) {
  const lines = [];
  for (let i = 0, text = 0, label = false; i < body.length && text < 10; i++) {
    if (!body[i].trim()) continue;
    const line = spaced(body[i]), named = i > 0 && LABEL.test(line);
    lines.push({ raw: body[i], top: i < 6 || text < 4 || named || label, label: named });
    label = named;
    if (/[a-z]{2}/i.test(line.replace(SMALL, ' '))) text++;
  }
  return lines;
}

// A pass may name another commit in three exact places. The first is its first line, in the clauses of PASS below. The second is
// a line of its own: "Base: X", "Based on X" or "Merge base: X". The third is "delta from X..HEAD", for X alone.
// The line above the last two must be finished and say nothing about a head, a check or a review, and nothing may go on after them.
// The base line and the head line above it are read raw: no indent, list mark, quote, bold or tag, and no fence or tag above them.
const HEX = '[a-f0-9]{4,40}';
const BASE_LINE = new RegExp(`^(?:base|based on|merge[ -]base)(?: ?: ?| )(?:${HEX}|\`${HEX}\`)\\.?\\s*$`, 'i');
const DELTA = new RegExp(`(?<![\\w-])(delta from (?:R\\d+ )?\\u2039?)(${HEX})(\\u203a?\\s*(?:\\.{2,3}|\\u2026)\\s*\\u2039?)(${HEX})(?!\\w)`, 'gi');
const HEAD_ALONE = /^(?:head|reviewed commit): ?(?:[a-f0-9]{40}|`[a-f0-9]{40}`)\.?\s*$/i;
const NOT_PLAIN = /^\s|^(?:[>+-]|\*\s|\d+[.)]\s)/, TAG = /<[a-z!/]/i;
const CUE = /\b(?:head|tip|sha|commit|live|remote|actual\w*|current\w*|against|match\w*|equal\w*|verif\w*|test\w*|check\w*|review\w*|pin(?:s|ned)?|re-?bas\w*|confirm\w*|stands?|seen|ran|now|moved|instead|read|built|branch|PR)\b/i;
const OPEN_END = /(?:\b(?:or|and|vs|versus|aka|is|was|at|on|to|now|not|but|then)|[^\w.!?)\]"'])$|\.\.$/i;
const GOES_ON = /^(?:or|and|vs|versus|aka|now|but|then|not|is|was|instead|rather|maybe|perhaps)\b/i;
// The lines under the first one, each with "base" when it is a base line that may stand there and "done" when the next line may
// be one or may start a delta.
function under(lines) {
  let open = blurred(lines[0].raw);
  const seen = lines.slice(1);
  for (const [i, row] of seen.entries()) {
    open ||= blurred(row.raw) || TAG.test(row.raw);
    const next = seen[i + 1] && shown(seen[i + 1].raw).replace(/^(?:[-*+>#\u2022]+ )+/, ''), line = shown(row.raw);
    // The first line is an exact verdict, so it is always finished.
    row.base = !open && BASE_LINE.test(row.raw) && (!i || (seen[i - 1].done && !NOT_PLAIN.test(seen[i - 1].raw))) && (next === undefined || (/^[A-Z]/.test(next) && !GOES_ON.test(next)));
    row.done = row.base || (!open && HEAD_ALONE.test(row.raw)) || (/[a-z0-9]/i.test(line) && !CUE.test(line) && !OPEN_END.test(line));
  }
  return seen.filter(row => row.top);
}
// Their text in one of the two looks, without the commits that may stand there.
function textOf(rows, look, sha) {
  const text = rows.map(row => row.base ? '' : look(row.raw)).join('\n');
  return text.replace(DELTA, (all, words, from, dots, to, index) => {
    const at = text.slice(0, index).split('\n'), after = text.slice(index + all.length);
    const ends = !/^\W*?(?:\.{2,3}|\u2026|[/|]|[-=~]+>|\u2192|\b(?:or|and|vs|versus|aka)\b)/i.test(after);
    return ends && sha.startsWith(to.toLowerCase()) && !CUE.test(at.at(-1)) && (at.length < 2 || rows[at.length - 2].done) ? `${words}~${dots}${to}` : all;
  });
}

// The one full SHA a pass pins: on its first line, or at the start of the first line with text under it, as "Head: SHA" or
// "Reviewed commit: SHA". That line is read raw, so an indent, a quote, a list item or an opening code fence there pins nothing.
// Null when the first line is no exact pass, or the top lines name another commit that is not the start of this one.
// A tag must agree with a plain pass, and it names the commit when the plain lines name none. Over a tag with no plain verdict, the
// verdict line it stands for is put first, so the notes above it get the same checks.
const SPEAKS = new RegExp(`^\\W*(?:${[...SIGNERS.keys()].join('|')})\\b[^:|]*[:|]|\\bFIX(?:ES)?[ -]?FIRST\\b`, 'i'), VISUAL = /(?<!\bCODE )\bPASS\b/;
const HEAD_LINE = /^[*_]*(?:head|reviewed commit)[*_]*:[*_]* ?[*_`]*([a-f0-9]{40})(?![a-z0-9])/i;
const FIRST_PIN = /(?:^ ?CODE PASS(?: for PR#\d+)? |[(,])(?:(?:at|on) )?(?:(?:head|commit) )?([a-f0-9]{40})(?=[,).(]|$)/i;
function pinnedSha(all) {
  const { rest, tag } = splitTag(all), silent = tag?.verdict === 'CODE PASS' && !rest.map(plain).some(line => SPEAKS.test(line) || VISUAL.test(line));
  const body = silent ? [`${tag.signer} (review): CODE PASS at ${tag.sha}`, '', ...rest] : rest;
  const header = HEADER.exec(plain(body[0] ?? '').trimEnd()), verdict = clauses(header?.[4] ?? '');
  if (!PASS.test(verdict)) return null;
  const sha = (FIRST_PIN.exec(verdict) ?? HEAD_LINE.exec(body.slice(1).find(line => line.trim()) ?? ''))?.[1].toLowerCase() ?? tag?.sha;
  if (!sha || (tag && (tag.sha !== sha || tag.verdict !== 'CODE PASS' || tag.signer !== SIGNERS.get(header[2].toLowerCase())))) return null;
  const lines = linesOf(body);
  if (lines.some(({ raw, top, label }, i) => [spaced(raw), shown(raw)].some(line => (top && headMoved(line)) || ((!i || label) && MOVES.test(line))))) return null;
  const first = verdict.replace(/\b(base (?:(?:origin\/)?main )?|delta from (?:R\d+ )?)([a-f0-9]{7,40})(?:\.\.([a-f0-9]{7,40}))?(?=[,).]|$)/gi,
    (all, words, from, to) => !to ? words : sha.startsWith(to.toLowerCase()) ? words + to : all);
  const rows = under(lines), code = lines.some(({ raw }) => blurred(raw));
  return [first, textOf(rows, line => spaced(line, code), sha), textOf(rows, shown, sha)].every(text => commitsIn(text).every(id => sha.startsWith(id))) ? sha : null;
}

// Every commit in the top lines of a hold, full or short, in any form. A hold is "loose", so it holds the whole PR, unless its
// first line is exactly a reviewer's "FIX FIRST at <SHA>". Nothing else narrows a hold, on that line or under it.
const ONE_COMMIT = new RegExp(`^(?:#{1,6} )?[*_]*(?:${[...FAMILIES.keys()].join('|')})[*_]* (?:blind review R\\d+|\\(review\\))[*_]*:[*_]* [*_]*FIX FIRST[*_]* at [*_\\x60]*[a-f0-9]{40}[*_\\x60]*\\.?[*_]*\\s*$`, 'i');
function heldAt(body, first) {
  const texts = [...linesOf(body), ...linesOf(body.slice(first))].filter(({ top }) => top).flatMap(({ raw }) => [spaced(raw), shown(raw)]);
  return { ids: texts.flatMap(text => [...hexIn(text), ...text.match(/(?<![a-z0-9#])[a-f0-9]{4,40}(?![a-z0-9])/gi) || []]).map(id => id.toLowerCase()), loose: !ONE_COMMIT.test(body[0]) };
}

// The model families that built a branch. A pass from any of them is a review of their own work.
function authorFamilies(branch, named) {
  const authors = new Set();
  for (const name of named) {
    const family = BUILDERS.get(String(name).trim().toLowerCase());
    if (!family) throw new Error(`--author-family must be one of ${[...new Set(BUILDERS.values())].join(', ')}, not "${name}".`);
    authors.add(family);
  }
  if (!BUILDERS.has(branch.split('/')[0]) && !authors.size) {
    throw new Error(`The branch name ${branch} does not say which model family built it. Pass --author-family. Nothing was posted.`);
  }
  for (const word of branch.toLowerCase().split(/[^a-z]+/)) if (BUILDERS.has(word)) authors.add(BUILDERS.get(word));
  return authors;
}

// What the first line of a comment says, as [signer, verdict] pairs. A hold always wins, in any order and wording: every
// reviewer the line names holds the PR, unless it has the documented header, which says whose verdict it is. A pass needs that
// header and nothing but complete clauses after it. Any other line that opens with a reviewer and says CODE PASS
// ("Withdrawing CODE PASS", "? CODE PASS") is a hold, because dropping it would leave that reviewer's earlier pass standing.
const HEADER = /^(\W*)(\w+) (blind review R\d+|\(review\)) ?:(.*)$/;
// "opus/issue-1" is a branch and "board.gd" a file.
const NAMES = new RegExp(`\\b(${[...SIGNERS.keys()].join('|')})\\b(?!/\\w+-\\d|\\.[a-z]{2,4}\\b)`, 'gi');
const OPENS = new RegExp(`^\\W*(${[...SIGNERS.keys()].join('|')})\\b.*\\bCODE PASS\\b`, 'i');
const HOLD = new RegExp(['FIX(?:ES)?[ -]?FIRST', 'HOLD(?:S|ING)?', 'HELD', 'BLOCK(?:S|ED|ING)?', '(?<!\\b(?:no|zero|0|without) )BLOCKERS?(?! ?: ?(?:none|0))',
  'REQUEST(?:S|ED|ING)? CHANGES', 'CHANGES REQUESTED', 'WITH CHANGES', 'WITHDR(?:AW(?:ING|ALS?|N|S)?|EW)', 'RETRACT(?:ED|ING|IONS?|S)?', 'REVOK(?:E|ED|ING|ES)', 'REVOCATION',
  'RESCIND(?:S|ED|ING)?', 'VOID(?:S|ED|ING)?', 'CANCEL(?:S|L?ED|L?ING)?', 'SUPERSEDED', 'INVALID', 'NO LONGER', '(?<!\\b(?:no|zero|0|without) )VETO(?:E[SD]|ING)?', 'REJECT(?:S|ED|ING|ION)?',
  '(?:NOT|DON.?T|CAN.?T|CANNOT|NEVER)(?: \\w+){0,2}[ -](?:MERGED?|LAND(?:ED)?|APPROVED?|CARR(?:Y|IED|YING))', 'NO[ -](?:AUTO[ -]?)?(?:MERG(?:E|ING)|LAND(?:ING)?|CARRY)(?![ -](?:tree|conflict|commit|problem|issue|error|blocker)s?\\b)', '(?:NO|NOT|NEVER)(?: \\w+){0,2} CODE PASS'].map(word => `\\b${word}\\b`).join('|'), 'i');
// A line that says whose verdict it is: "Astra 6.3 blind review R2: ...", "Astra R2: ...", "FIX FIRST | Astra blind review R2 | ...".
// "Astra's review: VETO" speaks about Astra, so it is not signed.
const SIGNED = (() => {
  const who = `(?:${[...SIGNERS.keys()].join('|')})(?: [\\d.]+)?(?: \\([^)]*\\))?`, round = '(?:(?: blind)? review(?: R\\d+)?| \\(review\\)| R\\d+)';
  return new RegExp(`^\\W*(?:(?:FIX FIRST|BLOCKING|CODE PASS)(?: (?:at|on))?(?: [a-f0-9]{7,40})? ?[|(] ?)?${who}(?:${round}(?: \\([^)]*\\))? ?(?:[:|,)]|(?=FIX|BLOCK|HOLD|on hold))| ?:)`, 'i');
})();
const STRUCK = /~~|<(?:del|s|strike)\b[^>]*>/i;
// The clauses reviewers use after CODE PASS, with the spaces around punctuation taken out: "at SHA(delta from R1 SHA,Refs#1)."
const clauses = text => text.replace(/ ?([(),.;+#]) ?/g, '$1');
const PASS = (() => {
  const some = '(?:[a-f0-9]{40}|(?=[a-f]*\\d)[a-f0-9]{7,39})', main = '(?:origin/)?main', refs = '(?:Refs|Issue|PR)#\\d+';
  const clause = `(?:${[`(?:(?:at|on) )?(?:(?:head|commit) )?[a-f0-9]{40}`, `delta (?:from )?(?:R\\d+|(?:R\\d+ )?${some}(?:\\.\\.${some})?)(?:\\+merge with ${main} ${some})?`,
    `base (?:${main} )?${some}`, `merged with ${main} ${some}`, refs].join('|')})`;
  const list = `${clause}(?:,${clause})*`;
  return new RegExp(`^ ?CODE PASS(?: for PR#\\d+)?(?: ${list})?(?:\\(${list}\\))?(?:\\.${refs}(?:,${refs})*)?\\.?$`, 'i');
})();
// The Board's pass lifts a veto, so it has one exact form, as this helper writes it: no marks, no other words. Any other line the
// Board signs is a hold, except the other verdicts this helper posts itself, in exactly that form. They say nothing about the code.
// A line that starts with "Board" is signed. "The Board found no veto" is a sentence, "The Board: ..." is signed.
const BOARD_PASS = /^Board \(review\): CODE PASS at [a-f0-9]{40}\s*$/;
const BY_BOARD = /^\W*(?:\d+[.)]\W*)?(?:(?:\w+\/)?board\b(?![\w./-]*\.(?:gd|c?js|ps1|py|md|json|txt|png|tscn)\b)|the board\b(?:(?: blind)? review\b| ?\([^)]*\)| R\d+\b)* ?(?:[^\w\s]|$)|the board\b.*\bCODE PASS\b)/i;
const BOARD_POSTS = new RegExp(`^Board \\(review\\): (?:${NOT_CODE.join('|')}) at [a-f0-9]{40}\\s*$`);
// "alone" is false when something stands above the line. Then it is an example and no exact Board line.
function verdictsIn(raw, alone) {
  const line = plain(raw).trimEnd(), m = HEADER.exec(line), signed = SIGNERS.get(m?.[2].toLowerCase());
  const holds = word => (signed ? [signed] : [...new Set([...line.matchAll(NAMES)].map(name => SIGNERS.get(name[1].toLowerCase())))]).map(signer => [signer, word]);
  const word = HOLD.exec(line)?.[0].toUpperCase();
  // The account belongs to the Board, so a hold that no reviewer signed is the Board's too, whoever else it names.
  if (word) return SIGNED.test(line) ? holds(word) : [['board', word], ...holds(word).filter(([signer]) => signer !== 'board')];
  if (STRUCK.test(raw)) return holds('STRUCK OUT');
  if (alone && BOARD_PASS.test(raw)) return [['board', 'CODE PASS']];
  if (BY_BOARD.test(line.replace(/<[^>]*>/g, ' '))) return alone && BOARD_POSTS.test(raw) ? [] : [['board', /\bCODE PASS\b/i.test(line) ? 'UNCLEAR CODE PASS' : 'UNCLEAR VERDICT']];
  const opens = OPENS.exec(line), rest = m?.[4] ?? '';
  // Only a heading and bold or italic marks may stand before the name, and nothing before CODE PASS. A quote ("> Astra ..."), a
  // list item or a line of code repeats someone's verdict and is not a signature.
  if (signed && /^(?:#{1,6} )?[*_]*(?:<b>)?[a-z]/i.test(raw) &&
    !/(?:`|<(?!\/?(?:b|i|em|strong)>)).*\bPASS\b/i.test(raw) && PASS.test(clauses(rest))) return [[signed, 'CODE PASS']];
  if (opens) return [[SIGNERS.get(opens[1].toLowerCase()), 'UNCLEAR CODE PASS']];
  if (!signed) return [];
  const said = /^\W*([A-Z][A-Z ]*[A-Z])\b/.exec(rest)?.[1];
  // A blind review with any other words is no pass, so it holds. A "(review)" line in small letters is only a note.
  return NOT_CODE.includes(said) || (!said && m[3] === '(review)') ? [] : [[signed, said === 'CODE PASS' ? 'UNCLEAR CODE PASS' : said || 'UNCLEAR VERDICT']];
}

// What the page does not show, or not as words: comments, tags and link targets, also over several lines.
const HIDDEN = [/<!--[^]*?-->|<[a-z/!?][^>]*>/gi, /^[^\S\n]*\[[^\]\n]+\]:.*$|&#?\w{1,30};/gm];
function visible(lines) {
  const text = lines.join('\n'), end = text.lastIndexOf('>') + 1, blank = hidden => hidden.replace(/[^\n]/g, ' ');
  return (text.slice(0, end).replace(HIDDEN[0], blank) + text.slice(end)).replace(HIDDEN[1], blank).split('\n');
}
// Nobody writes a line this long near the top. Reading one could take minutes, so a pass with one pins nothing and a hold with one
// is on the whole PR.
const tooLong = lines => lines.filter(line => line.trim()).slice(0, 20).some(line => line.length > 5000);
// A comment's plain lines, its tag, and the number of the first plain line that shows words.
function opening(body) {
  // Keep the spaces before the first word: four of them make it code.
  const { rest: lines, tag } = splitTag(String(body || '').replace(/^(?:[^\S\n]*\n)+/, '').split(/\r?\n/));
  return { lines, tag, first: Math.max(0, visible(lines).findIndex((line, i) => !FENCE.test(lines[i]) && /[a-z0-9]/i.test(line))) };
}

// R597: a PR that still fails at round 4 stops until the Board Chair rules. The ruling is the first line of a comment, "Board Chair: ..."
// or "Chair Gate: ...", with a word that decides (cleared, ruling, override, proceed to R5), or a line that starts with
// chair_override=true. A quote, struck out text, and any word that stops, waits, asks or denies is no ruling.
const CHAIR = /^[^\w>]*(?:Board Chair|(?:Board )?Chair Gate)(?: ?\([^)]*\))? ?:(.*)$/i, CHAIR_OPENS = /^\ufeff?(?:#{1,6} )?[*_]*(?:<b>)?(?:Board|Chair)\b/i;
const OVERRIDE = /^(?:<!-- )?chair_override=true\b/;
const RULED = /\b(?:clear(?:s|ed)|clear(?= ?(?:$|[.,;!(]))|overrid(?:e|es|den)|rul(?:ing|ed)|lift(?:s|ed)|approve[sd]?|(?:proceed|continue)s? (?:to|with) (?:R ?\d+|round))\b/i;
const NOT_RULED = new RegExp(['\\?', '\\b(?:stop|wait|paus|await|request|draft|requir)\\w*', '\\b(?:pending|until|unless|if|once|later|soon|tomorrow|to follow|still|yet|needs?|needed|missing|lacks?|lacking)\\b',
  "\\b(?:no|not|never|without|cannot|cant|dont|wont|\\w+n['\\u2019]t)\\W+(?:\\w+\\W+){0,2}(?:clear|overrid|rul(?:ing|ed)|lift|approv|proceed|continu|invariant|fuzz|split)",
  '\\b(?:will|would|might|to be|before)\\W+(?:\\w+\\W+){0,3}(?:clear|rul(?:ing|ed)|lift|approv|proceed|continu)'].join('|'), 'i');
// A ruling may speak about earlier FIX FIRST rounds, and an invariant that holds is no hold.
const calm = line => line.replace(/\bFIX(?:ES)?[ -]?FIRST\b/gi, ' ').replace(/\b[Ii]nvariants?\b[^.,;]*? holds?\b/g, ' invariant ');
function chairRules(lines, first) {
  const raw = lines[first] ?? '', top = plain(raw), said = CHAIR.exec(top)?.[1] ?? '', over = lines.findIndex(line => OVERRIDE.test(line));
  if (STRUCK.test(raw) || HOLD.test(calm(top)) || NOT_RULED.test(calm(top)) || /(?:^|:)\W*FIX[ -]?FIRST/i.test(said)) return false;
  return (over >= 0 && !lines.slice(0, over).some(line => FENCE.test(line))) || (!first && CHAIR_OPENS.test(raw) && RULED.test(said));
}
// A line that gives a reviewer's own verdict, in the forms used on PRs: "Astra blind review R4: FIX FIRST", "Astra | FIX FIRST | ...",
// "Astra: R4 FIX FIRST", "Astra blind review R4 FIX FIRST at ..." and "FIX FIRST at SHA (Astra blind review R4)". A quoted one
// ("> Astra ...") is an answer to it, and "Astra R4 FIX FIRST is fixed" is a sentence.
// Three digits are a ruling (R597), not a round.
const ROUND = 'R(?:ound)?[ -]?\\d{1,2}\\b';
const verdictLine = word => {
  const who = `(?:${[...SIGNERS.keys()].join('|')})\\b(?!['\\u2019])`, aside = '(?: ?\\([^)]*\\))?', ends = '(?= ?(?:$|[(|,.;:]| (?:at|on|for)\\b| [a-f0-9]{7,40}\\b))';
  return new RegExp(`^[^\\w>]*(?:(?:${ROUND} (?:from|by) )?${who}[^:|]*[:|]\\W*(?:${word}\\b|${ROUND}\\W*${word}\\b${ends})|` +
    `${who}(?: [\\d.]+)?${aside}(?: (?:cross-family|blind|visual|review|look))*(?: ${ROUND})?${aside} ${word}\\b${ends}|` +
    `(?:${ROUND}\\W*)?${word}(?: (?:at|on))?(?: [a-f0-9]{7,40})? ?[|(,] ?(?:by |from )?${who}[^|]*)`, 'i');
};
const FAILED = verdictLine('FIX(?:ES)?[ -]?FIRST'), PASSED = verdictLine('(?:CODE )?PASS');
const roundIn = text => Math.max(0, ...[...text.matchAll(new RegExp(`\\b${ROUND}`, 'gi'))].map(([round]) => Number(/\d+/.exec(round))));
// The highest round that ended in FIX FIRST, and whether the newest FIX FIRST still waits for a ruling. Oldest first, a verdict with a
// number sets the round. A FIX FIRST without one, as this helper posts it, is the next round, or the same one on a commit already seen.
function round4ChairGate(comments, reviews = []) {
  const at = post => post.created_at ?? post.submitted_at ?? '', seen = new Map();
  let open = false, now = 0, round = 0;
  for (const { body } of [...comments, ...reviews].filter(post => post.user?.login === 'rcbailey12').sort((a, b) => at(a) < at(b) ? -1 : Number(at(a) > at(b)))) {
    const { lines, tag, first } = opening(body), top = plain(lines[first] ?? ''), chair = CHAIR.test(top);
    const find = verdict => chair ? undefined : lines.slice(0, first + 1).map(line => verdict.exec(plain(line))?.[0]).find(Boolean);
    const failed = find(FAILED), fails = failed || tag?.verdict === 'FIX FIRST', said = failed ?? find(PASSED);
    const numbered = Math.max(roundIn(said ?? ''), tag?.round ?? 0), head = tag?.sha ?? /\b[a-f0-9]{40}\b/i.exec(body)?.[0].toLowerCase();
    if (fails || numbered) {
      const its = numbered || (seen.get(head) ?? now + 1);
      if (head) seen.set(head, Math.max(its, seen.get(head) ?? 0));
      now = Math.max(now, its);
      if (fails) round = Math.max(round, its);
    }
    // A ruling the Chair takes back, or a Chair hold after it, closes the gate again.
    if (fails || (chair && HOLD.test(calm(top)))) open = true;
    else if (chairRules(lines, first)) open = false;
  }
  return { round, blocked: open && round >= 4 };
}

// The newest verdict from each signer, out of the passes and holds that count. Comments come oldest first.
function newest(comments, passCounts, holdCounts) {
  const latest = new Map();
  for (const { user, body } of comments) {
    if (user?.login !== 'rcbailey12') continue;
    // Under lines that show no words, such as a code fence with its language, a tag or a comment, a hold still holds and a pass is an
    // example. A hold in such a line holds too.
    const { lines, tag, first } = opening(body), long = tooLong(lines), top = plain(lines[first] ?? '');
    // A Chair ruling on the round 4 gate is no Board hold. Anything else the Chair says there is one.
    const chair = CHAIR.test(top), ruled = chair && chairRules(lines, first);
    const verdicts = ruled ? [] : lines.slice(0, first + 1).flatMap(line => verdictsIn(line, !first));
    if (chair && !ruled && !verdicts.length) verdicts.push(['board', 'UNCLEAR VERDICT']);
    for (const [signer, said] of verdicts) {
      const verdict = first && said === 'CODE PASS' ? 'UNCLEAR CODE PASS' : said;
      if (verdict === 'CODE PASS' ? passCounts(long ? null : pinnedSha(tag ? [...lines, tag.line] : lines)) : holdCounts(long ? { ids: [], loose: true } : heldAt(lines, first))) latest.set(signer, verdict);
    }
    // The tag speaks for a comment with no plain verdict. Beside one, a FIX FIRST in either place holds.
    if (tag?.verdict === 'FIX FIRST' ? holdCounts({ ids: [tag.sha], loose: false }) :
      tag?.verdict === 'CODE PASS' && !verdicts.length && !long && passCounts(pinnedSha([...lines, tag.line]))) latest.set(tag.signer, tag.verdict);
  }
  return latest;
}
// On this exact commit, or (with no sha) on any. A pass that pins no commit proves nothing, so it lifts no hold either.
const verdictsAt = (comments, sha) => sha ? newest(comments, pinned => pinned === sha, held => held.ids.some(id => sha.startsWith(id))) :
  newest(comments, pinned => pinned, () => true);
// A loose hold is on the whole PR. Only a pass on one of these commits lifts it, not one somewhere else.
const looseAt = (comments, ...shas) => newest(comments, pinned => shas.includes(pinned), held => held.loose);

// R594: a rebase that changed nothing but its base keeps the two CODE PASS verdicts of the commit they were given on.
// The receipt only says what to prove. The proof is run again here, on this PC's own Git objects.
function checkReceipt(receipt, sha) {
  if (receipt?.tool !== 'rebase_equiv' || receipt.version !== equiv.VERSION || receipt.status !== 'EQUIVALENT' ||
      ![receipt.old, receipt.new, receipt.base].every(id => typeof id === 'string' && /^[a-f0-9]{40}$/.test(id))) {
    throw new Error('The carry-forward receipt is not an EQUIVALENT rebase_equiv.js result. This head needs a new blind review.');
  }
  if (receipt.new !== sha || receipt.old === sha) throw new Error('The carry-forward receipt is for another head. Nothing was posted.');
}

function checkCarry({ receipt, sha, pr, authors, api, compare }) {
  const against = api(`repos/${REPO}/compare/${receipt.base}...main`);
  // An older base proves nothing about what main gained since, so only the live tip will do.
  if (against.status !== 'identical') {
    throw new Error(`The carry-forward receipt is not for the current main: main against its base ${receipt.base} is ${against.status}. ` +
      'Run rebase_equiv.js again with --base origin/main after a fetch. Nothing was posted.');
  }
  const proof = compare({ old: receipt.old, new: sha, base: receipt.base });
  if (proof.status !== 'EQUIVALENT' || proof.old !== receipt.old || proof.new !== sha) {
    throw new Error('rebase_equiv.js does not confirm the receipt: ' + (proof.reasons || []).join('; ') + '. This head needs a new blind review.');
  }
  const passed = checkPasses({ receipt, sha, pr, authors, api });
  return `Carry-forward (R594): CODE PASS from ${passed.join(' and ')} at ${receipt.old} holds at ${sha}. ` +
    `rebase_equiv.js ran again: the new head is main at ${receipt.base} with the reviewed files unchanged.`;
}

// The families whose passes count at the receipt's old commit. Throws when anyone holds the PR or there are fewer than it needs.
function checkPasses({ receipt, sha, pr, authors, api, need = 2, what = 'Carry-forward' }) {
  const comments = api(`repos/${REPO}/issues/${pr}/comments`, ['--paginate', '--slurp']).flat();
  const before = verdictsAt(comments, receipt.old);
  // Nobody reviews their own work: a pass from a family that built the branch does not count. Neither does the Board seat's.
  const families = new Set(FAMILIES.values());
  const passed = [...before].filter(([signer, verdict]) => verdict === 'CODE PASS' && families.has(signer) && !authors.has(signer))
    .map(([signer]) => signer).sort();
  // Any other word is a hold, at the old commit, at this one, with no commit, or as a signer's newest word on a commit in between.
  const held = [...before, ...verdictsAt(comments, sha), ...looseAt(comments, receipt.old, sha), ...verdictsAt(comments)].filter(([, verdict]) => verdict !== 'CODE PASS');
  if (held.length) throw new Error('A review still holds this PR: ' + [...new Set(held.map(hold => hold.join(' ')))].join(', '));
  if (passed.length < need) {
    throw new Error(`${what} needs CODE PASS from ${need === 1 ? 'one non-author model family' : 'two non-author model families'} on this PR at ${receipt.old}. Found: ${passed.join(', ') || 'none'}.`);
  }
  return passed;
}

// The paths main_checks.yml ignores. A push of only these starts no run. The tests compare this list with the workflow.
const MAIN_IGNORES = ['contrib/opus/LOOP.md', 'contrib/opus/FINDINGS.md', 'contrib/opus/loop/**', 'contrib/opus/findings/**', 'HANDOFF.md'];
const ignoredOnMain = file => typeof file === 'string' &&
  MAIN_IGNORES.some(rule => rule.endsWith('/**') ? file.startsWith(rule.slice(0, -2)) : file === rule);

function mainTip(api) {
  const { sha } = api(`repos/${REPO}/commits/main`);
  if (!/^[a-f0-9]{40}$/.test(sha)) throw new Error('GitHub gave no current main commit. Nothing was posted.');
  return sha;
}

// Issue 4462: only the nightly and manual runs test everything, so a slim push run that is green later never clears a red one. A
// newer green full sweep does. A nightly on its first try is passed over until it ends, but a rerun is not: it hides an older
// result. A cancelled manual run is passed over too, because a merge push evicts one that waits.
function sweepProblem(runs) {
  const sweep = runs.find(r => (r.status === 'completed' || r.run_attempt > 1) &&
    (r.event === 'schedule' || (r.event === 'workflow_dispatch' && r.conclusion !== 'cancelled')));
  return !sweep || sweep.conclusion === 'success' ? '' : `main is red in its newest full sweep (${sweep.event}, ` +
    `${sweep.conclusion || sweep.status} at ${sweep.head_sha}, run ${sweep.id}), and only a newer green full sweep clears it`;
}

// The current main commit, and why it is not proved green ('' when it is). A waiting or cancelled run proves nothing, and an
// older green run does not stand in for it.
function mainChecks(api) {
  const tip = mainTip(api);
  // 100 runs is about three days of merges, so the last nightly is among them.
  const runs = (api(`repos/${REPO}/actions/workflows/main_checks.yml/runs?branch=main&per_page=100`).workflow_runs || [])
    .filter(r => r.head_branch === 'main' && r.conclusion !== 'skipped');
  // A green nightly proves main like any other run. sweepProblem judges the rest of them.
  const newest = runs.find(r => r.event !== 'schedule' || r.conclusion === 'success');
  if (!newest) return { tip, problem: 'no main checks run was found' };
  const named = `at ${newest.head_sha}, run ${newest.id}`;
  if (newest.status !== 'completed') return { tip, problem: `the newest main checks run has not finished (${newest.status} ${named})` };
  if (newest.conclusion === 'cancelled') return { tip, problem: `the newest main checks run was cancelled (${named})` };
  if (newest.conclusion !== 'success') return { tip, problem: `main is red (${newest.conclusion} ${named})` };
  const sweep = sweepProblem(runs);
  if (sweep) return { tip, problem: sweep };
  if (newest.head_sha === tip) return { tip, problem: '' };
  // Board log commits start no run. Anything else after the green commit is untested.
  const { status, files } = api(`repos/${REPO}/compare/${newest.head_sha}...${tip}`);
  const untested = `main at ${tip} is untested, the newest green run is ${named}`;
  // GitHub lists at most 300 files, so a full list may be cut.
  if (status !== 'ahead' || !Array.isArray(files) || files.length >= 300) return { tip, problem: untested };
  const code = files.flatMap(f => [f.filename, ...f.previous_filename === undefined ? [] : [f.previous_filename]]).filter(file => !ignoredOnMain(file));
  return { tip, problem: code.length ? `${untested}, and ${code.slice(0, 3).join(', ')} changed since` : '' };
}

// An approval can be the last thing GitHub waits for, so an auto-merge that is already on may land the PR before this helper asks for a squash.
const refuseMethod = ({ auto_merge: auto }) => {
  if (auto && String(auto.merge_method).toLowerCase() !== 'squash') {
    throw new Error(`Not merging: auto-merge is already on with the method "${auto.merge_method}", not squash. Turn it off and run this again. Nothing was posted.`);
  }
};
const eligible = info => !info.draft && info.base?.ref === 'main' && info.head?.repo?.full_name === REPO;

const postVerdict = (args, run = gh, compare = equiv.compare) => decide(args, run, compare);

// "batch" comes only from postBatch: the main state it proved, and the check of this PR to run again before each write.
function decide({ pr, sha, reviewer, verdict, signoff, notes, receipt, repairMain = false, authorFamily = [] }, run, compare, batch) {
  if (!/^[1-9]\d*$/.test(pr) || !/^[a-f0-9]{40}$/i.test(sha) || !REVIEWERS.has(reviewer) ||
      !verdict?.trim() || /[\r\n]/.test(verdict) || !['no-ryan-signoff', 'hold-for-ryan'].includes(signoff)) {
    throw new Error('Expected a PR number, full reviewed SHA, reviewer, verdict and explicit sign-off status.');
  }
  sha = sha.toLowerCase();
  verdict = verdict.trim().toUpperCase();
  const pull = `repos/${REPO}/pulls/${pr}`;
  const approves = ['MERGE', 'APPROVE'].includes(verdict);
  // Supplied means supplied. A receipt file that holds null or anything else but a proof is refused, never skipped.
  const carries = receipt !== undefined;
  if (carries !== (verdict === CARRY) && !(carries && approves)) {
    throw new Error(`A carry-forward receipt goes with ${CARRY}, MERGE or APPROVE, and ${CARRY} needs one.`);
  }
  if (carries && reviewer !== 'board') throw new Error('Only the Board carries reviews forward.');
  if (authorFamily.length && !carries) throw new Error('--author-family only goes with a carry-forward receipt.');
  if (carries) checkReceipt(receipt, sha);
  if (repairMain && !approves) throw new Error('--repair-main only goes with MERGE or APPROVE.');
  let body = `${REVIEWERS.get(reviewer)} (review): ${verdict} at ${sha}${notes.trim() ? `\n\n${notes.trimEnd()}` : ''}`;
  const api = (route, flags = []) => JSON.parse(run(['api', '--hostname', 'github.com', route, ...flags]));
  const send = (method, route, data) => JSON.parse(run(['api', '--hostname', 'github.com', '-X', method, route, '--input', '-'], JSON.stringify(data)));
  const post = (route, data) => send('POST', route, data);
  const currentHead = info => info.state === 'open' && info.head?.sha === sha;
  const info = api(pull);
  if (!currentHead(info)) throw new Error('PR closed or head changed. Review the current commit before posting.');

  // Set once the merge is allowed: the main commit it was allowed on, and what was wrong with it for a named repair.
  let main;
  // The checks above took a while. Whatever allowed this write must still be true right before it, and again between the
  // approval and auto-merge. Every approval rechecks the Board's veto, main and the PR. A carried one rechecks its reviews and checks too.
  function recheck() {
    if (approvalHeld(api(`${pull}/reviews`, ['--paginate', '--slurp']).flat())) throw new Error('The Board has requested changes. Nothing was posted.');
    if (carries) {
      checkPasses({ receipt, sha, pr, authors: authorFamilies(info.head.ref, authorFamily), api });
      if (hostedChecks(api, sha, info.head.ref) !== 'green') throw new Error('All checks is no longer green at the new head. Nothing was posted.');
    }
    if (batch) batch.recheck();
    else if (main) {
      // The tip alone is not enough: a rerun can turn main red at the same commit.
      const now = mainChecks(api);
      if (now.tip !== main.tip || now.problem !== main.problem) {
        throw new Error(`Not merging: main changed during this check (${main.tip} to ${now.tip}${now.problem ? ', ' + now.problem : ''}). Run it again. Nothing was posted.`);
      }
    } else {
      const tip = mainTip(api);
      if (tip !== receipt.base) throw new Error(`Main moved to ${tip} while the receipt was checked. Rebase and run rebase_equiv.js again. Nothing was posted.`);
    }
    const latest = api(pull);
    if (!currentHead(latest) || latest.base?.ref !== info.base?.ref || (main && !eligible(latest))) {
      throw new Error('PR closed, retargeted, no longer ready or head changed during this check. Nothing was posted.');
    }
    if (main) refuseMethod(latest);
    return latest;
  }
  function comment(reason) {
    if (batch) throw new Error(`${reason.replace('Verdict posted without approval. ', '')} Nothing was posted.`);
    if (carries) recheck();
    post(`repos/${REPO}/issues/${pr}/comments`, { body });
    return reason;
  }
  // Verdict kinds (RULEBOOK 2.10 and 2.2, REVIEW_PROTOCOL section 5, issue 4227 Shift-Left SL-6
  // reconciliation): PASS is a visual review verdict (Neon on visuals, audio and effects); CODE PASS is
  // a technical cross-review verdict from any assigned non-author reviewer (Board or Codex, and Neon when
  // a code-only PR has no visual work); MERGE and APPROVE are the separate merge-authorization verdicts.
  // ONLY MERGE and APPROVE post a GitHub approval through this helper and request squash auto-merge.
  // PASS and CODE PASS post head-pinned verdict comments on the PR without approval, so a single reviewer
  // cannot merge a PR before the two-model cross-review (facts.json review.defaultCount: 2) completes.
  // Keep the reviewer's exact verdict in the first line for the waiting-work list.
  // CARRY FORWARD (R594) records that earlier CODE PASS verdicts hold after a pure rebase. It is a comment too.
  if (carries) {
    const authors = authorFamilies(info.head.ref, authorFamily);
    if (hostedChecks(api, sha, info.head.ref) !== 'green') throw new Error('Carry-forward waits for green All checks at the new head. Nothing was posted.');
    body += '\n\n' + checkCarry({ receipt, sha, pr, authors, api, compare });
  }
  if (!approves) {
    const result = comment('Verdict posted without approval.');
    if (verdict === 'FIX FIRST' && info.auto_merge) {
      throw new Error('FIX FIRST posted. Auto-merge was already enabled. Alert the Board to turn it off immediately. Do not repost.');
    }
    return result;
  }
  if (signoff === 'hold-for-ryan') return comment('Verdict posted without approval. Waiting for Ryan.');
  if (!eligible(info)) {
    return comment('Verdict posted without approval. Only ready, same-repo PRs into main can auto-merge here.');
  }

  refuseMethod(info);
  // R594: four PRs merged onto a red main while it broke five runs in a row. Only a named repair may land unless main is green.
  main = batch ? batch.main : mainChecks(api);
  if (carries && main.tip !== receipt.base) {
    throw new Error(`Not merging: main moved to ${main.tip} after the receipt was checked. Run rebase_equiv.js again with --base origin/main after a fetch. Nothing was posted.`);
  }
  if (main.problem) {
    if (!repairMain) {
      throw new Error(`Not merging: ${main.problem}. Wait for a green main, rerun a cancelled run, or pass --repair-main when this PR is the repair. Nothing was posted.`);
    }
    if (!notes.trim()) throw new Error('--repair-main needs notes that say what this PR repairs. Nothing was posted.');
    body += `\n\nRed-main exception (R594, --repair-main): ${main.problem}. This PR is the repair.`;
  }
  const green = hostedChecks(api, sha, info.head.ref) === 'green';
  const reviews = api(`${pull}/reviews`, ['--paginate', '--slurp']).flat();
  const before = api(pull);
  if (!currentHead(before) || !eligible(before)) throw new Error('PR closed, stopped being eligible, or head changed before approval.');
  if (approvalHeld(reviews)) return comment('Verdict posted without approval. The Board has requested changes.');
  recheck();

  // This tag finds the approval of this run again when GitHub stored it but the answer got lost.
  const tag = `<!-- review_verdict run ${randomUUID()} -->`;
  let approval;
  // A live approval counts for GitHub, over the Board's own request for changes from this account. If the merge stops here, take it back.
  function takeBack() {
    try {
      const ids = approval?.id ? [approval.id] : api(`${pull}/reviews`, ['--paginate', '--slurp']).flat()
        .filter(review => review.user?.login === 'rcbailey12' && review.state === 'APPROVED' && String(review.body || '').includes(tag)).map(review => review.id);
      for (const id of ids) {
        const gone = send('PUT', `${pull}/reviews/${id}/dismissals`, { message: 'review_verdict.js stopped before auto-merge.', event: 'DISMISS' });
        if (gone.state !== 'DISMISSED') throw new Error('GitHub did not confirm it');
      }
      return ids.length ? 'The approval was dismissed.' : 'GitHub shows no approval from this run. Look at the PR once more in case it arrives late.';
    } catch (error) { return `The approval could NOT be dismissed, so dismiss it by hand (${error.message}).`; }
  }
  function stop(reason) {
    throw new Error(`Approval posted, but this PR may no longer merge. Auto-merge was not requested. ${takeBack()} Reason: ${reason.replace(' Nothing was posted.', '')}`);
  }
  try { approval = post(`${pull}/reviews`, { event: 'APPROVE', commit_id: sha, body: `${body}\n\n${tag}` }); }
  catch (error) { throw new Error(`The approval request failed: ${error.message}. Auto-merge was not requested. ${takeBack()}`); }
  if (approval?.state !== 'APPROVED' || approval.commit_id !== sha) stop('GitHub did not confirm it at the reviewed commit.');
  // How the PR stood at the last read before the merge request.
  let last;
  try {
    const after = api(pull);
    if (after.merged && after.head?.sha === sha) return 'Approved and already merged at the reviewed commit.';
    last = recheck();
  } catch (error) { stop(error.message); }
  const done = `Approved at ${sha}. ${green ? 'All checks green.' : 'All checks not green; GitHub enforces the required check.'}`;
  try {
    // A batch needs the answer now, so it merges at the pinned head and never leaves an auto-merge behind.
    if (batch) {
      const landed = send('PUT', `${pull}/merge`, { sha, merge_method: 'squash' });
      if (landed.merged !== true) throw new Error(landed.message || 'GitHub did not confirm the merge');
      return done;
    }
    // With no admin override, GitHub's main ruleset still applies when All checks is not green.
    const result = run(['pr', 'merge', pr, '--repo', `github.com/${REPO}`, '--auto', '--squash', '--match-head-commit', sha]);
    return `${done}${result ? `\n${result}` : ''}`;
  } catch (error) {
    // The request can fail here and still have reached GitHub (a timeout). Keep the approval only when the PR shows that: merged at
    // this commit, or with a squash auto-merge that was not there right before the request. Anything else takes it back.
    let now;
    try { now = api(pull); } catch { /* now stays unset, which counts as refused */ }
    if (now?.head?.sha === sha && (now.merged || (!batch && currentHead(now) && eligible(now) && !last.auto_merge && String(now.auto_merge?.merge_method).toLowerCase() === 'squash'))) {
      return `${done}\nThe merge request ended with an error, but GitHub shows this PR ${now.merged ? 'merged' : 'with auto-merge on'}: ${error.message}`;
    }
    throw new Error(`Approval posted at ${sha}, but squash auto-merge failed: ${error.message}. ${now ? 'GitHub shows no merge and no new squash auto-merge.' : 'The PR could not be read again.'} ${takeBack()}`);
  }
}

// Everything R598 asks of one PR in a batch but its files and preflight, read fresh each time. Throws at the first thing missing.
function batchReady({ pr, sha, tier0, authorFamily, api, wait }) {
  const pull = `repos/${REPO}/pulls/${pr}`;
  let info = api(pull);
  // GitHub works out "mergeable" in the background, and starts over after every merge.
  for (let i = 0; i < 10 && info.state === 'open' && typeof info.mergeable !== 'boolean'; i++) { wait(); info = api(pull); }
  if (info.state !== 'open' || info.head?.sha !== sha) throw new Error(`it is closed or its head moved: ${info.state} at ${info.head?.sha}, pinned at ${sha}`);
  if (!eligible(info)) throw new Error('it is a draft, not into main or from another repo');
  refuseMethod(info);
  if (info.mergeable !== true) throw new Error(info.mergeable === false ? 'it conflicts with main' : 'GitHub has not worked out if it is mergeable, so run this again');
  const checks = hostedChecks(api, sha, info.head.ref);
  if (checks !== 'green') throw new Error(`All checks is ${checks} at ${sha}`);
  const all = route => api(`repos/${REPO}/${route}`, ['--paginate', '--slurp']).flat(), reviews = all(`pulls/${pr}/reviews`);
  if (approvalHeld(reviews)) throw new Error('the Board has requested changes');
  const { round, blocked } = round4ChairGate(all(`issues/${pr}/comments`), reviews);
  if (blocked) throw new Error(`round ${round} ended in FIX FIRST and the Board Chair has not ruled (R597)`);
  if (tier0 && !(info.additions + info.deletions < 150)) throw new Error('tier 0 is under 150 changed lines (RULEBOOK 2.10)');
  const passed = checkPasses({ receipt: { old: sha }, sha, pr, authors: authorFamilies(info.head.ref, authorFamily), api, need: tier0 ? 1 : 2, what: tier0 ? 'Tier 0' : 'A batch' });
  return { info, passed };
}

// Every path a PR touches. A rename touches two.
function changedFiles(api, pr, count) {
  const files = api(`repos/${REPO}/pulls/${pr}/files?per_page=100`, ['--paginate', '--slurp']).flat();
  // GitHub stops listing at 3000 files.
  if (!files.length || files.length !== count) throw new Error(`GitHub listed ${files.length} of its ${count} changed files, so an overlap could hide`);
  return new Set(files.flatMap(f => f.previous_filename === undefined ? [f.filename] : [f.filename, f.previous_filename]));
}

// R598: 2 or 3 ready PRs that share no file land on one green main run. Nothing is written until every PR and main have passed.
const pause = () => Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 3000);
function postBatch({ prs, signoff, notes, tier0 = [], authorFamily = [], checkOnly = false }, run = gh, { preflight = runPreflight, wait = pause } = {}) {
  if (prs.length < 2 || prs.length > 3) throw new Error(`A batch is 2 or 3 PRs (R598), not ${prs.length}. Nothing was posted.`);
  if (!prs.every(({ pr, sha }) => /^[1-9]\d*$/.test(pr) && /^[a-f0-9]{40}$/.test(sha))) throw new Error('Every PR in a batch needs its number and full reviewed SHA, as PR@SHA. Nothing was posted.');
  const names = prs.map(({ pr }) => pr), twice = names.find((pr, i) => names.indexOf(pr) !== i), stray = tier0.find(pr => !names.includes(pr));
  if (twice || stray) throw new Error(`PR ${twice ? twice + ' is in the batch twice' : stray + ' is named tier 0 but is not in the batch'}. Nothing was posted.`);
  if (signoff !== 'no-ryan-signoff') throw new Error('A batch only takes PRs with no-ryan-signoff. Nothing was posted.');
  const api = (route, flags = []) => JSON.parse(run(['api', '--hostname', 'github.com', route, ...flags]));
  const ready = ({ pr, sha }) => batchReady({ pr, sha, tier0: tier0.includes(pr), authorFamily, api, wait });
  const problems = [], touched = new Map(), passes = new Map();
  // One run shows every problem.
  const attempt = (name, test) => { try { test(); } catch (error) { problems.push(`${name}: ${error.message.replace(' Nothing was posted.', '')}`); } };
  for (const { pr, sha } of prs) {
    attempt(`PR ${pr}`, () => {
      const { info, passed } = ready({ pr, sha });
      passes.set(pr, passed.join(' and '));
      for (const file of changedFiles(api, pr, info.changed_files)) touched.set(file, [...touched.get(file) ?? [], pr]);
    });
    attempt(`PR ${pr} preflight`, () => {
      const { ok, rows } = preflight({ pr, sha }, { gh: run });
      if (!ok) throw new Error(rows.filter(row => !row.ok).map(row => `${row.name}: ${row.detail}`).join('; ') || 'failed');
    });
  }
  for (const [file, by] of touched) if (by.length > 1) problems.push(`${file} is changed by PRs ${by.join(' and ')}`);
  // Last, so it is fresh at the first merge. It is not asked again: the batch's own first merge leaves main untested.
  let main;
  attempt('main', () => { main = mainChecks(api); if (main.problem) throw new Error(main.problem); });
  if (problems.length) throw new Error(`Batch refused. Nothing was posted or merged.\n- ${problems.join('\n- ')}`);
  const about = pr => `PR ${pr} (${tier0.includes(pr) ? 'tier 0, ' : ''}CODE PASS from ${passes.get(pr)})`;
  if (checkOnly) return `Batch check passed on green main ${main.tip}: ${names.map(about).join(', ')}. No file is shared. Nothing was posted or merged.`;
  const merged = [];
  for (const { pr, sha } of prs) {
    try {
      if (merged.length) wait();
      decide({ pr, sha, reviewer: 'board', verdict: 'MERGE', signoff, notes: `${notes.trimEnd()}\n\nBatch (R598) on green main ${main.tip}: ${names.map(about).join(', ')}.`.trim() },
        run, equiv.compare, { main, recheck: () => ready({ pr, sha }) });
    } catch (error) {
      // An auto-merge that was already on can land the PR at the approval, and a request that timed out may have worked.
      let now;
      try { now = api(`repos/${REPO}/pulls/${pr}`); } catch { /* now stays unset, which counts as stopped */ }
      if (!now?.merged || now.head?.sha !== sha) throw new Error(`Batch stopped at PR ${pr}: ${error.message}\nMerged: ${merged.join(', ') || 'none'}. Stopped: ${pr}. Not tried: ${names.slice(merged.length + 1).join(', ') || 'none'}.`);
    }
    merged.push(pr);
  }
  return `Batch merged: ${names.join(', ')}. The next main checks run tests them together, so wait for it before another merge.`;
}

// Exports come before the command line: the preflight loads this file again.
module.exports = { postVerdict, postBatch, verdictsAt, pinnedSha, splitTag, round4ChairGate, MAIN_IGNORES };

if (require.main === module) {
  try {
    const { values, positionals } = parseArgs({ allowPositionals: true, options: { 'carry-forward': { type: 'string' }, 'repair-main': { type: 'boolean' },
      'author-family': { type: 'string', multiple: true }, 'check-only': { type: 'boolean' }, tier0: { type: 'string', multiple: true } } });
    const batch = positionals[0] === 'batch';
    if (batch ? values['carry-forward'] !== undefined || values['repair-main'] : values['check-only'] || values.tier0) {
      throw new Error('--check-only and --tier0 only go with batch. --carry-forward and --repair-main never do. Nothing was posted.');
    }
    if (batch) {
      const [signoff, notesFile] = positionals.slice(-2);
      if (positionals.length < 4) throw new Error('Usage: node tools/pc/review_verdict.js batch PR@SHA PR@SHA [PR@SHA] no-ryan-signoff NOTES_FILE [--check-only] [--tier0 PR]... [--author-family NAME]...');
      const prs = positionals.slice(1, -2).map(pin => { const [pr, sha = ''] = pin.split('@'); return { pr, sha: sha.toLowerCase() }; });
      console.log(postBatch({ prs, signoff, notes: readFileSync(notesFile, 'utf8'), tier0: values.tier0, authorFamily: values['author-family'], checkOnly: values['check-only'] }));
      return;
    }
    const [pr, sha, reviewer, verdict, signoff, notesFile] = positionals;
    if (positionals.length !== 6) {
      throw new Error('Usage: node tools/pc/review_verdict.js PR SHA neon|board|codex "VERDICT" no-ryan-signoff|hold-for-ryan NOTES_FILE ' +
        '[--carry-forward RECEIPT.json [--author-family neon|claude|codex|deepseek|muse]...] [--repair-main]');
    }
    const receipt = values['carry-forward'] === undefined ? undefined : JSON.parse(readFileSync(values['carry-forward'], 'utf8').replace(/^\uFEFF/, ''));
    console.log(postVerdict({ pr, sha, reviewer, verdict, signoff, notes: readFileSync(notesFile, 'utf8'), receipt, repairMain: values['repair-main'],
      authorFamily: values['author-family'] }));
  } catch (error) {
    console.error(error.message);
    process.exitCode = 1;
  }
}
