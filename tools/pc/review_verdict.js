'use strict';

const { spawnSync } = require('node:child_process');
const { randomUUID } = require('node:crypto');
const { readFileSync } = require('node:fs');
const { parseArgs } = require('node:util');
const { hostedChecks, logFriction, preflight: runPreflight } = require('../ci/pr_preflight');
const equiv = require('../ci/rebase_equiv');
const { MAIN_IGNORES, BATCH_ON, BATCH_MAX, TIER_2_MAX } = require('../ci/plan');
const { TIERS, reviewTier } = require('../ci/review_tier');

const REPO = 'rcbailey12/voidsworn';
const REVIEWERS = new Map([['neon', 'Neon'], ['board', 'Board'], ['codex', 'Codex']]);
// The names reviewers open their verdicts with, by model family. Two passes from one family are one pass.
const FAMILIES = new Map([['neon', 'neon'], ['opus', 'claude'], ['claude', 'claude'],
  ['astra', 'codex'], ['codex', 'codex'], ['deepseek', 'deepseek']]);
// Board is a seat, and Neon, Claude or Codex can hold it. Its word can hold a PR, but it is never a family's pass.
const SIGNERS = new Map([...FAMILIES, ['board', 'board']]);
// Other names of the same families. They hold and take back like their family, and pass nothing here. Neon is Gemini (R516).
const VOICES = new Map([...SIGNERS, ['gemini', 'neon'], ['fable', 'claude'], ['sonnet', 'claude']]);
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
  // "#4361", "PR 4364", "opus/issue-4361". Not "Head: #5308". The number is found first, because the look back is slow.
  String.raw`(?=(?:#|\b(?:PRs?|issues?|refs?)[ -]#?|\/(?:issues|pull)\/)\d{1,6}(?!\w))(?<!\b(?:head|tip|sha|commit|at|is|was|onto|against|match|matches|matched|verified|rebased)\b[^a-z0-9]*)(?:#|\b(?:PRs?|issues?|refs?)[ -]#?|\/(?:issues|pull)\/)\d{1,6}(?!\w)`].join('|');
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
// True when a code fence may still be open after this text, so that what follows is part of an example. Only a mark right below the
// opening one, in the same list or quote, surely closes it. Any other mark that could, and a line outside that list, leaves it in doubt.
const MARK = /^((?:[ \t>*+-]|\d+[.)](?=[ \t]))*)(`{3,}(?=[^`]*$)|~{3,})([^]*)$/;
function unclosed(text) {
  let fence;
  for (const line of text.split('\n')) {
    const [, lead, mark, more] = MARK.exec(line) ?? [];
    if (!fence) {
      if (mark) fence = { mark, lead: lead.replace(/[^\s>]/g, ' ') };
      continue;
    }
    const ends = mark?.startsWith(fence.mark) && !/[^ \t]/.test(more);
    if (ends && lead === fence.lead) fence = undefined;
    else if (ends || (line.trim() && !`${line} `.startsWith(fence.lead))) return true;
  }
  return Boolean(fence);
}
// The lines without the tag, and what the tag says (null without one). In a code fence only a FIX_FIRST is a tag: a hold always counts,
// and an example passes nothing. A fence can stand in a hidden comment, so the text is read with those and without.
function splitTag(lines) {
  const last = lines.findLastIndex(line => line.trim()), m = VERDICT_TAG.exec(lines[last] ?? ''), signer = VOICES.get(m?.[1].toLowerCase()), above = lines.slice(0, last).join('\n');
  if (!signer || (m[3] !== 'FIX_FIRST' && (unclosed(above) || unclosed(uncommented(above, ''))))) return { rest: lines, tag: null };
  return { rest: lines.slice(0, last), tag: { signer, round: Number(m[2]), verdict: m[3].replace('_', ' '), sha: m[4], line: m[0] } };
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
// A tag must agree with a plain pass, and it names the commit when the plain lines name none. A tag with no plain pass on the first
// line passes nothing: the reviewer has to say it where people read it (issue 4609).
const HEAD_LINE = /^[*_]{0,3}(?:head|reviewed commit)[*_]{0,3}:[*_]{0,3} ?[*_`]{0,4}([a-f0-9]{40})(?![a-z0-9])/i;
const FIRST_PIN = /(?:^ ?CODE PASS(?: for PR#\d+)? |[(,])(?:(?:at|on) )?(?:(?:head|commit) )?([a-f0-9]{40})(?=[,).(]|$)/i;
function pinnedSha(all) {
  const { rest: body, tag } = splitTag(all);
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
const NAMES = new RegExp(`\\b(${[...VOICES.keys()].join('|')})\\b(?!/\\w+-\\d|\\.[a-z]{2,4}\\b)`, 'gi');
const OPENS = new RegExp(`^\\W*(${[...SIGNERS.keys()].join('|')})\\b.*\\bCODE PASS\\b`, 'i');
const HOLD = new RegExp(['FIX(?:ES)?[ -]?FIRST', 'HOLD(?:S|ING)?', 'HELD', 'BLOCK(?:S|ED|ING)?', '(?<!\\b(?:no|zero|0|without) )BLOCKERS?(?! ?: ?(?:none|0))',
  'REQUEST(?:S|ED|ING)? CHANGES', 'CHANGES REQUESTED', 'WITH CHANGES', 'WITHDR(?:AW(?:ING|ALS?|N|S)?|EW)', 'RETRACT(?:ED|ING|IONS?|S)?', 'REVOK(?:E|ED|ING|ES)', 'REVOCATION',
  'RESCIND(?:S|ED|ING)?', 'VOID(?:S|ED|ING)?', 'CANCEL(?:S|L?ED|L?ING)?', 'SUPERSEDED', 'INVALID', 'NO LONGER', '(?<!\\b(?:no|zero|0|without) )VETO(?:E[SD]|ING)?', 'REJECT(?:S|ED|ING|ION)?',
  '(?:NOT|DON.?T|CAN.?T|CANNOT|NEVER)(?: \\w+){0,2}[ -](?:(?:AUTO)?MERGED?|LAND(?:ED)?|APPROVED?|CARR(?:Y|IED|YING))', 'NO[ -](?:AUTO[ -]?)?(?:MERG(?:E|ING)|LAND(?:ING)?|CARRY)(?![ -](?:tree|conflict|commit|problem|issue|error|blocker)s?\\b)', '(?:NO|NOT|NEVER)(?: \\w+){0,2} CODE PASS'].map(word => `\\b${word}\\b`).join('|'), 'i');
// A line that says whose verdict it is: "Astra 6.3 blind review R2: ...", "Astra R2: ...", "FIX FIRST | Astra blind review R2 | ...".
// "Astra's review: VETO" speaks about Astra, so it is not signed.
const SIGNED = (() => {
  const who = `(?:${[...VOICES.keys()].join('|')})(?: [\\d.]+)?(?: \\([^)]*\\))?`, round = '(?:(?: blind)? review(?: R\\d+)?| \\(review\\)| R\\d+)';
  return new RegExp(`^\\W*(?:(?:FIX FIRST|BLOCKING|CODE PASS)(?: (?:at|on))?(?: [a-f0-9]{7,40})? ?[|(] ?)?${who}(?:${round}(?: \\([^)]*\\))? ?(?:[:|,)]|(?=FIX|BLOCK|HOLD|on hold))| ?:)`, 'i');
})();
// Only a heading and bold or italic marks stand before the name of who signs.
const SIGNATURE = /^(?:#{1,6} )?[*_]*(?:<b>)?[a-z]/i;
// The first code mark or other tag of a line, with PASS somewhere after it. It looks once, from the start, so a long run of marks is quick.
const MARKED = /^[^`<]*(?:<\/?(?:b|i|em|strong)>[^`<]*)*(?:`|<(?!\/?(?:b|i|em|strong)>))[^]*\bPASS\b/i;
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
function verdictsIn(raw, alone, more) {
  const line = plain(raw).trimEnd(), m = HEADER.exec(line), name = m?.[2].toLowerCase(), signed = SIGNERS.get(name), voice = VOICES.get(name);
  const holds = word => (voice ? [voice] : [...new Set([...line.matchAll(NAMES)].map(found => VOICES.get(found[1].toLowerCase())))]).map(signer => [signer, word]);
  const word = HOLD.test(line) ? HOLD.exec(SIGNED.test(line) ? line : plain(ownWords(raw, more)))?.[0].toUpperCase() : undefined;
  // The account belongs to the Board, so a hold that no reviewer signed is the Board's too, whoever else it names.
  if (word) return SIGNED.test(line) ? holds(word) : [['board', word], ...holds(word).filter(([signer]) => signer !== 'board')];
  if (STRUCK.test(raw)) return holds('STRUCK OUT');
  if (alone && BOARD_PASS.test(raw)) return [['board', 'CODE PASS']];
  const end = line.lastIndexOf('>') + 1;   // no tag ends below this, and to look for one from every "<" is slow
  if (BY_BOARD.test(line.slice(0, end).replace(/<[^>]*>/g, ' ') + line.slice(end))) return alone && BOARD_POSTS.test(raw) ? [] : [['board', /\bCODE PASS\b/i.test(line) ? 'UNCLEAR CODE PASS' : 'UNCLEAR VERDICT']];
  const opens = OPENS.exec(line), rest = m?.[4] ?? '';
  // Only a heading and bold or italic marks may stand before the name, and nothing before CODE PASS. A quote ("> Astra ..."), a
  // list item or a line of code repeats someone's verdict and is not a signature.
  if (signed && SIGNATURE.test(raw) &&
    !MARKED.test(raw) && PASS.test(clauses(rest))) return [[signed, 'CODE PASS']];
  if (opens) return [[SIGNERS.get(opens[1].toLowerCase()), 'UNCLEAR CODE PASS']];
  if (!signed) return [];
  const said = /^\W*([A-Z][A-Z ]*[A-Z])\b/.exec(rest)?.[1];
  // A blind review with any other words is no pass, so it holds. A "(review)" line in small letters is only a note.
  return NOT_CODE.includes(said) || (!said && m[3] === '(review)') ? [] : [[signed, said === 'CODE PASS' ? 'UNCLEAR CODE PASS' : said || 'UNCLEAR VERDICT']];
}

// What may stand above a verdict without being words on the page: comments, tags and link targets, also over several lines. This only
// finds the first line that shows words, and it blanks too much on purpose: a pass under anything it blanked is an example. The rest of
// a comment is read by visible() below, which must not lose a line.
const HIDDEN = [/<!--[^]*?-->|<[a-z/!?][^>]*>/gi, /^[^\S\n]*\[[^\]\n]+\]:.*$|&#?\w{1,30};/gm];
function blanked(lines) {
  const text = lines.join('\n'), end = text.lastIndexOf('>') + 1, blank = hidden => hidden.replace(/[^\n]/g, ' ');
  return (text.slice(0, end).replace(HIDDEN[0], blank) + text.slice(end)).replace(HIDDEN[1], blank).split('\n');
}
// Nobody writes a line this long. Reading one could take minutes, so a pass with one pins nothing and a hold with one is on the
// whole PR.
const tooLong = lines => lines.some(line => line.trim().length > 5000);
// Issue 4736: a note that says it is "not a new merge gate" or "non-blocking" holds nothing with those words. Any other stop in it still holds.
const ADVISORY = /\bnot[ \t*_]+an?[ \t*_]+(?:(?:new|separate|extra|further)[ \t*_]+)?merge[ \t-]+(?:gate|block|hold)\b|\bnot[ \t*_]+(?:an?[ \t*_]+(?:(?:new|separate|extra|further)[ \t*_]+)?(?:merge[ \t-]+)?|merge-)?block(?:er|ing)\b|\bnon-?blocking\b/gi;
// Artoo's own note under that label is evidence. Its first line is a whole paragraph, so it is read sentence by sentence, never by single words.
const advisoryNote = line => /^[^\w>]*Artoo\b/i.test(line) && /\badvisory\b/i.test(line = line.replace(ADVISORY, 'advisory')) && !/\b(?:is|are|remains?) (?:still |now )?(?:an? )?(?:\w+ )?blockers?\b/i.test(line);
// A comment's plain lines, its tag, the number of the first plain line that shows words, and what its machine tags say.
function opening(body) {
  // Every kind of line end is one and a byte order mark is none, before anything is read. Keep the spaces before the first word: four of
  // them make it code.
  const all = String(body || '').replace(/^\ufeff+/, '').replace(/\r\n?/g, '\n').replace(/^(?:[^\S\n]*\n)+/, '').replace(ADVISORY, 'advisory').split('\n'), { rest: lines, tag } = splitTag(all);
  const first = Math.max(0, blanked(lines).findIndex((line, i) => !FENCE.test(lines[i]) && /[a-z0-9]/i.test(line)));
  return { lines, tag, first, ...tagged(all, lines, tag, first) };
}

// ---- Issue 4736: machine tags. A comment with a valid tag is read by its tags and nothing else, so a review can write "stop", "request"
// or "never passing" and hold nothing. Every other comment is read as text, further down. where_ryan_plays_sheets.py has the same rules.
//
//   <!-- vs-chair action=clear round=N at=SHA -->   the Board Chair clears the Chair gate, or stops the PR with action=hold
//   <!-- vs-hold reviewer=NAME at=SHA -->           this reviewer holds the PR, at every head, until they pass it
//
// A hold is valid on any line of its own outside a code example, also with a slip in it: a short or missing commit, or a name like
// codex-astra. A placeholder (at=SHA) is an example. What lets a PR through is valid only in full, on the last line with text, and only
// while line 1 is the plain verdict and nothing more (RULEBOOK 2.10): "Neon blind review R2: CODE PASS at SHA", "Chair Gate: cleared". Any
// other word there, whatever it says, makes the tag say nothing. So no list of words has to know every way to take a pass back. The
// comment is then read as text, and one with a vs-chair tag in it is no ruling in words either.
const CLEARS = /^<!-- vs-chair action=clear round=([1-9]\d*) at=([a-f0-9]{40}) -->\s*$/, STOPS = /^ {0,3}<!-- vs-(?:(hold)|chair action=hold)\b[^<>]*-->\s*$/, SAMPLE = /\bat=(?![a-f0-9]{7})/;
function signals(lines) {
  const last = lines.findLastIndex(line => line.trim());
  return lines.flatMap((line, i) => {
    const stops = !SAMPLE.test(line) && STOPS.exec(line), clears = i === last && CLEARS.exec(line);
    if (!stops && !clears) return [];
    const above = lines.slice(0, i).join('\n'), open = [above, uncommented(above, '')].map(unclosed);
    if (stops ? i !== last && open.every(Boolean) : open.some(Boolean)) return [];
    if (clears) return [{ signer: 'chair', round: Number(clears[1]), verdict: 'CLEAR', sha: clears[2], all: false }];
    // A hold signed with a name that no family has is the Board's, as everywhere here.
    const name = /\breviewer=([\w-]+)/.exec(line)?.[1].toLowerCase().split(/[^a-z]/).find(word => VOICES.has(word));
    return [{ signer: stops[1] ? VOICES.get(name) ?? 'board' : 'chair', round: Number(/\bround=(\d+)/.exec(line)?.[1] ?? 0), verdict: 'HOLD', sha: /\bat=([a-f0-9]{40})\b/.exec(line)?.[1], all: true }];
  });
}
// R603 (Bundle A3a, issue 5347): <!-- vs-chair action=allow_size --> (or legacy at=<40-hex> or matching pr=<N>) allows a PR over the added
// source line cap of pr_preflight.js across follow-up fix pushes on the same PR. When pr=<N> is present it must match the current PR number.
// It counts on the last line of an owner comment outside a code example or open hidden comment. It is no hold, no clear, and no verdict.
const ALLOW_SIZE = /^<!-- vs-chair action=allow_size(?: (?:at=[a-f0-9]{40}|pr=([1-9]\d*)))? -->$/;
const chairAllowsSize = (comments, _sha, prNumber) => {
  const prNum = /^[1-9]\d*$/.test(String(prNumber ?? '')) ? Number(prNumber) : null;
  return timeline(comments).some(({ body }) => {
    const lines = String(body || '').replace(/\r\n?/g, '\n').trimEnd().split('\n'), above = lines.slice(0, -1).join('\n'), shown = uncommented(above, '');
    const m = ALLOW_SIZE.exec(lines.at(-1));
    if (!m || [above, shown].some(unclosed) || shown.includes('<!--')) return false;
    return m[1] === undefined || (prNum !== null && Number(m[1]) === prNum);
  });
};
// The verdict that line 1 gives: its reviewer, the words after the header, whether it holds the PR, and the first commit on it. The header may
// have a version ("Astra 6.3 blind review R3: ..."). A FIX FIRST counts in every form that the Chair gate reads. Null for any other line.
function headline(raw = '') {
  if (raw.length > 5000) return null;
  const line = plain(raw).trimEnd(), header = HEADER.exec(line.replace(/^(\W*\w+) \d[\d.]*(?= (?:blind review|\(review\)))/, '$1')), failed = FAILED.exec(line)?.[0];
  const signer = (header && SIGNERS.get(header[2].toLowerCase())) ?? (failed && VOICES.get(failed.match(NAMES)?.[0].toLowerCase()));
  return signer ? { signer, fails: Boolean(failed) || HOLD.test(line), sha: /\b[a-f0-9]{40}\b/i.exec(line)?.[0].toLowerCase(), verdict: clauses(header?.[4] ?? '') } : null;
}
// "said" are the valid tags, and "alone" is true when the text is not read. A first line that holds the PR is still read beside a hold tag
// that does not say the same: another reviewer's name, or another commit.
function tagged(all, lines, tag, first) {
  const seen = signals(all), head = headline(lines[0]), fix = tag?.verdict === 'FIX FIRST' ? [tag] : [], stops = [...seen.filter(({ all }) => all), ...fix], chaired = all.some(line => /^ {0,3}<!-- vs-chair\b/.test(line));
  if (stops.length) return { said: stops, chaired, alone: !head?.fails || fix.some(({ signer, sha }) => signer === head.signer && (head.sha ?? sha) === sha) };
  const pass = seen.find(({ verdict }) => verdict === 'CLEAR') ?? tag, valid = Boolean(pass) && !first && (pass === tag ? agrees(tag, lines, head) : CLEARED.test(lines[0]));
  return { said: valid ? [pass] : [], chaired, alone: valid };
}
// The commits that a plain verdict gives its word on. A base, the start of a delta and the main that was merged are none.
const judged = verdict => [...verdict.replace(/\b(?:base (?:(?:origin\/)?main )?|merged? with (?:origin\/)?main )[a-f0-9]{7,40}/gi, '')
  .replace(/\bdelta (?:from )?(?:R\d+ )?[a-f0-9]{7,40}(?:\.\.([a-f0-9]{7,40}))?/gi, (all, to = '') => ' ' + to).matchAll(/\b[a-f0-9]{7,40}\b/gi)].map(([id]) => id.toLowerCase());
// Whether line 1 is the plain verdict of this tag: the same reviewer, verdict and commit, in the clauses of PASS and with nothing after them.
function agrees({ signer, verdict, sha }, lines, head) {
  const raw = lines[0], code = verdict === 'CODE PASS', said = head?.verdict.replace(/^ ?(?:CODE )?PASS\b/i, ' CODE PASS');
  if (head?.signer !== signer || /^ ?CODE PASS\b/i.test(head.verdict) !== code || STRUCK.test(raw)) return false;
  // The Board's pass lifts a veto, so it keeps its one exact form.
  if (code && signer === 'board' ? !BOARD_PASS.test(raw) : !PASS.test(said)) return false;
  if (!SIGNATURE.test(raw) || MARKED.test(raw.slice(0, raw.search(/\bPASS\b/i) + 4)) || !judged(said).every(id => sha.startsWith(id))) return false;
  return ((FIRST_PIN.exec(said) ?? HEAD_LINE.exec(lines.slice(1).find(line => line.trim()) ?? ''))?.[1].toLowerCase() ?? sha) === sha;
}

// ---- What the rest of a comment says (issue 4609).
// A reviewer can edit "Withdrawn." or "Verdict: FIX FIRST" into a comment that opens with a pass. These are the rules of
// tools/pc/jobs/where_ryan_plays_sheets.py under the same names, with the reasons there. Change both files together:
// where_ryan_plays_tests.js runs the two readers on the same lines.
const { raw } = String, words = (source, flags = 'i') => new RegExp(source, flags + 'dg');
// A tag as Markdown knows it, on one line. "i<n" and "a <b" in a review are no tags, whatever ">" comes further down.
const ATTR = raw`(?:[ \t]+[a-z_:][a-z0-9_.:-]*(?:[ \t]*=[ \t]*(?:"[^"\n]*"|'[^'\n]*'|[^\s"'=<>\x60]+))?)*[ \t]*/?>`, htmlTag = names => new RegExp(`</?(?:${names})${ATTR}`, 'gi');
const BLOCK = htmlTag('br|p|div|li|[uo]l|d[ltd]|tr|h[1-6r]|table|thead|tbody|tfoot|caption|blockquote|pre|details|summary|section|article|header|footer|main|aside|nav|figure|figcaption|center'), CELL = htmlTag('t[dh]');
const INLINE = htmlTag('b|i|u|em|strong|code|kbd|samp|span|font|small|big|mark|su[bp]|a|tt|q|cite|var|abbr|ins|time|dfn|wbr');
// Any other tag may run over several lines. HID stands where a comment was, so no tag is found around one.
const ANY_TAG = new RegExp(raw`</?[a-z][a-z0-9-]*` + ATTR.replaceAll(raw`[ \t]`, raw`\s`), 'gi'), HID = '<\0>';
// An HTML comment hides text only where Markdown reads one: not in a fence or a code span, and over several lines only from the start
// of a line. The first group is code, which the page shows.
const COMMENTED = /((?:^[ \t>*+-]*)(`{3,}(?=[^`\n]*$)|~{3,})[^\n]*(?:\n[^]*?)??(?:^[ \t>]*\2[`~]*[ \t]*$|(?![^]))|(?<!`)(`+)(?!`)[^\n]*?(?<!`)\3(?!`))|^ {0,3}<!--(?:-?>|[^]*?--!?>)|<!--(?:-?>|(?:(?!<!--)[^\n])*?--!?>)/gm;
// The characters behind "&#39;" and the names that matter to these rules. A name that is not here may be a sign or plain text.
const ENTITIES = { amp: '&', AMP: '&', lt: '<', LT: '<', gt: '>', GT: '>', quot: '"', QUOT: '"', apos: "'", nbsp: ' ', NonBreakingSpace: ' ', shy: '', Tab: '\t', NewLine: '\n', excl: '!', num: '#', dollar: '$', percnt: '%', lpar: '(', rpar: ')', ast: '*', midast: '*',
  plus: '+', comma: ',', period: '.', sol: '/', colon: ':', semi: ';', equals: '=', quest: '?', commat: '@', lsqb: '[', lbrack: '[', bsol: '\\', rsqb: ']', rbrack: ']', Hat: '^', lowbar: '_', UnderBar: '_', grave: '`', DiacriticalGrave: '`', lcub: '{', lbrace: '{', rcub: '}', rbrace: '}',
  verbar: '|', vert: '|', VerticalLine: '|', lsquo: '\u2018', OpenCurlyQuote: '\u2018', rsquo: '\u2019', rsquor: '\u2019', CloseCurlyQuote: '\u2019', ldquo: '\u201c', rdquo: '\u201d', hyphen: '-', dash: '-', ndash: '-', mdash: '-', horbar: '-', rarr: '\u2192',
  ensp: ' ', emsp: ' ', emsp13: ' ', emsp14: ' ', numsp: ' ', puncsp: ' ', thinsp: ' ', ThinSpace: ' ', hairsp: ' ', VeryThinSpace: ' ', MediumSpace: ' ', ThickSpace: ' ', ZeroWidthSpace: '', NoBreak: '', zwj: '', zwnj: '', lrm: '', rlm: '' };
function unescape(text, gap) {
  return text.replace(/&(?:#(x[\da-f]+|\d+);?|([a-z][a-z0-9]{1,31});?)/gi, (all, number, name) => {
    if (number) {
      const code = Number(number.replace(/^x/i, '0x'));
      if (code > 127 && code < 160) return new TextDecoder('windows-1252').decode(Uint8Array.of(code));
      return code < 9 || code === 11 || (code > 13 && code < 32) || code === 127 ? '' : code > 0x10ffff || (code >= 0xd800 && code < 0xe000) ? '\ufffd' : String.fromCodePoint(code);
    }
    if (all.endsWith(';') && Object.hasOwn(ENTITIES, name)) return ENTITIES[name];
    // A few old names need no ";" after them.
    const old = /^(?:amp|AMP|lt|LT|gt|GT|quot|QUOT|nbsp|shy)/.exec(name)?.[0];
    return old ? ENTITIES[old] + all.slice(1 + old.length) : all.endsWith(';') ? gap || all : all;
  });
}
// The text with "mark" for every HTML comment, or only for those that Markdown surely hides. One that never closes hides nothing here.
function uncommented(text, mark, sure = true) {
  const end = Math.max(text.lastIndexOf('-->') + 3, text.lastIndexOf('--!>') + 4), head = text.slice(0, end);
  return (sure ? head.replace(COMMENTED, (all, code) => code ?? mark) : head.replace(/<!--(?:-?>|[^]*?--!?>)/g, mark)) + text.slice(end);
}
// The lines of a comment as the page shows them, read as visible() there does: joined, where a comment or a tag inside a word leaves the
// word whole, and with a gap, where every one of them parts the words beside it and only what Markdown surely hides is gone.
function visible(text, gap = '') {
  const bare = uncommented(text, HID, Boolean(gap)).replace(BLOCK, '\n').replace(CELL, ' | ');
  return unescape((gap ? bare.replace(ANY_TAG, gap) : bare.replace(INLINE, '')).replaceAll(HID, gap), gap)
    .replace(/\\(?=[!-/:-@[-`{-~])/g, '').replace(UNSEEN, '').replace(/\r/g, '').split(/[\n\v\f\x1c-\x1e\x85\u2028\u2029]/);
}
const SEATS = ['Artoo', 'Astra', 'Neon', 'Opus', 'Fable', 'Sonnet', 'Muse', 'Rey', 'DeepSeek', 'Gemini', 'Claude', 'Codex', 'Board'], ANY_SEAT = SEATS.join('|');
const SEAT = words(raw`\b(${ANY_SEAT})\b`), REVIEW_WORD = /\b(?:re-?|cross-?)?(?:review(?:ed)?|verdict|look|audit)\b/i, LOOK = /\b(?:visuals?|look|pictures?|screenshots?|clips?|audio|sound)\b/gi;
const TWO = raw`FIX[\s_-]+FIRST|REQUEST(?:ING)?[\s_-]+CHANGES|CHANGES[\s_-]+REQUESTED|APPROVE[\s_-]+WITH[\s_-]+CHANGES|(?:DO[\s_-]+NOT|DON['\u2019]?T)[\s_-]+(?:(?:EVER|YET)[\s_-]+)*(?:(?:(?:ENABLE|ARM|USE|SET|QUEUE|REQUEST|START|ALLOW|TURN[\s_-]+ON)[\s_-]+)?AUTO[\s_-]*)?MERGE|COMBINE[\s_-]+FIRST|CODE[\s_-]+FAIL(?:ED|S)?`;
const LOUD = raw`BLOCK(?:ING|ED|S|ERS?)?|VETO(?:ED|ES)?|REJECT(?:ED|S|ING|ION)?|FIX(?:ES[\s_-]+FIRST|(?:ES)?[\s_-]+NEEDED)|NOT[\s_-]+(?:READY|APPROVED)|NO[\s_-]+(?:AUTO[\s_-]*)?(?:MERGE|LAND|CARRY|GO)(?![\s_-]+CONFLICT)` +
  raw`|(?:NOT|DON['\u2019]?T|CAN['\u2019]?T|CANNOT|NEVER)(?:[\s_-]+\w+){0,2}[\s_-]+(?:(?:AUTO)?MERGE|LAND|APPROVE|CARRY)`;
const ANY_HOLD = raw`(?<!\w)(?:${TWO}|${LOUD}|HOLD|HELD)\b`, START = raw`(?<!\w)(?<!\w\.)(?<![Nn][Oo][Nn][\s-])(?<!NOT\s)`;
const BOARD = raw`\W*(?:the\s+)?(?:board(?:\s+chair)?|chair)\b(?:\s*\([^)]*\))?`, POINT = raw`^\W*(?:\d+[.)]\W*)?(?:P\d\W+)?`, VERDICT_SPOT = raw`(?:^|[:|(]|\bverdict\b|\bstill\b)[\s:|(]*`;
const SAID = raw`(?:\b(?:verdict|decision|outcome)\b(?:\s*\([^)]*\))?|\b(?:I|we|board|chair)\s+(?:(?:still|now)\s+)*(?:says?|votes?|recommends?)\b)(?:[\s:|="'(*-]|\b(?:I|we|say|vote|for|to|it|this|is|still|now|an?|the|my)\b){0,12}`;
const NUMBER = raw`(?:#|\bpr\s+|\bpull\s+request\s+)\d+\W*`, STAYS = raw`(?:\s*\b(?:pr|pull\s+request|head|is|stays|goes|remains|still|now|open|kept|put)\b)*\s*`;
const HOLDS = [words(raw`${START}(${TWO}|${LOUD})\b`, ''), words(raw`(?<!\w)(${TWO})\b`),
  words(raw`(?:${POINT}|${VERDICT_SPOT})${START}(BLOCKING|VETO|BLOCKERS?(?=\s*:))\b`), words(raw`${SAID}(${LOUD}|HOLD|HELD|FAIL(?:ED|S)?)\b`),
  words(raw`\b(?:I|let(?:'?s|\s+us))\s+(?:(?:still|now|must|will|would|have\s+to)\s+)*(VETO|REJECT|BLOCK|HOLD(?=\s+(?:this|it|the)\b|\W*$))\b`),
  words(raw`(?:^\W*|[:|(]\s*|[.;!?]\s+|\b(?:this|it|verdict|decision)\s+(?:is|stays|remains)\s+|${SAID})(NOT\s+(?:YET\s+)?(?:AN?\s+)?(?:CODE[\s_-]+)?PASS|NO\s+CODE[\s_-]+PASS)\b`),
  words(raw`(?:^|[.;!?:|]\s)\W*(?:(?:my|the|this|a|is|verdict)\b\W*){0,12}(conditional\s+(?:code\s+)?pass|(?:code\s+)?pass\b\W*(?:(?:is|now|only)\s+)*(?:conditional|withheld|pending|once|after|if|when|provided|unless|until))\b`),
  words(raw`(?<![\w-])(?<!\w\.)(HOLD|HELD)\b(?!\s+(?:THE\s+STATION|(?:[Bb][Uu][Tt][Tt][Oo][Nn]|[Ll][Aa][Bb][Ee][Ll]|[Kk][Ee][Yy]|[Tt][Ee][Xx][Tt]|[Oo][Rr][Dd][Ee][Rr]|[Ii][Cc][Oo][Nn]|[Cc][Aa][Pp][Tt][Ii][Oo][Nn])[Ss]?)\b)`, ''),
  words(raw`(?:${POINT}(?=hold\s*(?::|$))|(?:^\W*|:\s*|(?:\b(?:this|it)\b|${NUMBER})${STAYS}|\b(?:keep|put|putting|leave)\s+(?:(?:this|it)\s+)?)\bon\s+|^${BOARD}\W+)(hold|(?:block|reject|fail)(?:ed)?(?=\W*$|:))\b`)];
const OTHER = /(?:#|\b(?:pr|pull\s+request|issue)\s+)(\d+)\)?(?:\s+(?:is|stays|goes|remains|still|now|open|kept|put|on))+\s+$/i;
const NOT = raw`(?:(?:can|do|does|did|should|must|will|would|could)\s+not|cannot|(?:ca|ai|do|does|did|should|must|wo|would|could|is|are|was)n['\u2019]?t|never|not)`;
const FILLER = raw`${ANY_SEAT}|chair|t3|final(?:ly)?|verdict|decision|result|status|outcome|overall|update|correction|edit|my|call|for|from|now|still|sorry` +
  raw`|this|it|is|on|i|m|s|re|am|we|are|be|the|an?|review|r\d+|let|us|have|has|must|would|vote|pr|pull|request|merg(?:e|ing)|head|branch|commit|to|as|stays?|remains?|should(?=\s+(?:be|wait)\b)|\d+`;
const LEAD = raw`(?:\W|\b(?:${FILLER}|so|then|please)\b)*?(?<!\w)`;
const MORE = raw`(?:\s+(?:this|that|it|here|head|pr|commit|one|off|on|the|to|go|be|run|use|for|from|me|enough|review|before|a|r\d+|author|back|(?:auto[\s-]?)?merg(?:e|ed|ing)|land(?:ed|ing)?|captur(?:e|ing))\b)*`;
const ENDS = raw`\W*$|\s*[;|]|\s*:(?!\W*(?:none|nothing|no|n/?a|0|lifted|cleared|released|over|gone|done|fixed)\b)|\s+(?:yet|for\s+now|until|pending|because|please|again|at)\b`;
const FIRM = [raw`hold(?:ing)?|held|stop(?:ped)?|unacceptable|incomplete|no\s*-?go|(?<=\bthis )blocks|(?:block|reject|veto)(?:ed|ing)?`,
  raw`(?!not\s+(?:yet\s+)?(?:merg|land)ed)${NOT}\s+(?:(?:yet|be|auto|enable|arm|use|safely|ever|now|still|an?|code|quite|going|to)[\s-]+)*(?:(?:auto)?merg(?:ed?|ing|eable)|land(?:ed|ing)?|approv(?:ed?|ing)|carry|pass(?:ed|ing)?|capture|ship|ready|acceptable|complete|good|ok(?:ay)?|done|finished|safe|clear(?:ed)?)`,
  raw`no\s+auto[\s-]*merge|(?:pause|disable|cancel|disarm|turn\s+off)\s+(?:the\s+)?auto[\s-]?merge|(?:turn|switch|keep|leave)\s+(?:the\s+)?auto[\s-]?merge\s+(?:off|disabled|paused)|auto[\s-]?merge\s+(?:(?:must|should|has\s+to|needs\s+to)\s+(?:be|stay|remain)\s+(?:off|disabled|paused|cancell?ed)|(?:is|must|should|may)\s+not\s+(?:allowed|safe|ok(?:ay)?|run|happen|land|merge))|no\s+(?:code\s+)?(?:approval|pass)|(?:code\s+)?(?:pass|approval|merge)\s+(?:is\s+|was\s+)?(?:denied|refused|withheld|not\s+given)|withholding\s+(?:(?:my|the|code)\s+)*(?:pass|approval)`,
  raw`(?:[1-9]\d*|one|two|three|there(?:\s+(?:is|are))?)(?:\s+(?:an?|one|two|three|still|open|new|more))*\s+blockers?(?:\s+(?:left|open|remains?|remaining))?`].join('|');
const SOFT = [raw`fail(?:s|ed|ing)?|nack|not\s+yet|(?:do\s+not|don['\u2019]?t|(?:must|should)(?:\s+not|n['\u2019]?t)|never)\s+(?:run|use)|hold(?:ing)?\s+for\s[^,;]{0,60}?\bfix(?:es)?|want\s+changes`,
  raw`(?:send(?:ing)?|sent|return(?:ed|ing)?)\s+(?:(?:it|this)\s+)?(?:back|to\s+(?:the\s+)?author)|back\s+to\s+(?:the\s+)?author`,
  raw`needs?\s+(?:(?:an?|more|some|further|another|small|the|real)\s+)*(?:(?:re-?)?work|fix(?:es|ing)?|changes?|look|round)|(?:fix(?:es)?|changes?|(?:re-?)?work|re-?review)\s+(?:(?:is|are)\s+)?(?:needed|required)`,
  raw`fix(?:es)?\s+(?:(?:this|it|these|them)\s+)?(?:first|before\s+(?:(?:the|we|any|it)\s+)?(?:merg(?:e|ing)|land(?:s|ing)?|captur(?:e|ing)))`,
  raw`needs?\s+(?:an?\s+)?(?:(?:new|fresh|another|full)\s+|re-?\s?)review|review\s+again|(?:(?:all|both|the)\s+)*reviews?\s+(?:(?:is|are)\s+)?reset|reset(?:ting)?\s+(?:(?:all|both|the)\s+)*reviews?`].join('|');
const LAST = raw`denied|declined?|refused?|nope|no(?:\s+from\s+me)?|wait(?:\s+(?:for|until)(?:\s+[^\s,;]+){1,4}?)?|(?:open|new|remaining)\s+blockers?\b(?!\W*(?:none|no|0)\b).{0,80}`;
const STOP = raw`(?:${FIRM})${MORE}(?=,\s|${ENDS})|(?:${SOFT})${MORE}(?=${ENDS})|(?:${LAST})(?=\W*$)`, BARE = new RegExp(raw`^${LEAD}(${STOP})`, 'id');
// The same stops after other words of their sentence: "The test failed, so please hold this PR." (R4 on PR 4629). Each starts after a mark
// or a joining word (OPENER), and no run of fillers passes over one, so no word is read twice. An order that names what it stops may
// follow "I think we should" too, and anything may follow it ("Hold this PR while I look").
const TARGET = raw`(?:this(?=\s*(?:$|[^\w\s]|(?:yet|and|until|till|before|while|as|now|because|since|so|for|if|or|again|please)\b))|(?:(?:this|the|your)\s+)?(?:(?:pr|pull\s+request)(?:\s+#?\d+)?|auto[\s-]?merge|merg(?:e|ing)|landing|batch)\b|this\s+(?:head|branch|commit|change|one)\b|#\d+\b)` +
  raw`(?!['\u2019]s|\s+#?\d|\s+(?:to|up|button|queue|order|commits?|conflicts?|base|helper|step|rows?|rule|gate|tool|check|list|lock)\b)`;
const ORDERED = [raw`(?:hold|stop|wait|block|pause|delay|postpone|reject|veto|abort|halt)(?:p?ing)?\s+(?:(?:off|back|up)\s+)?(?:(?:on|with)\s+)?${TARGET}`,
  raw`(?:disable|cancel|disarm|(?:turn|switch)\s+off)\s+(?:the\s+)?auto[\s-]?merge\b|(?:turn|switch|keep|leave)\s+(?:the\s+)?auto[\s-]?merge\s+(?:(?:turned|switched)\s+)?(?:off|disabled|paused)\b`,
  raw`(?:${NOT}|(?:nobody|no\s+one)\s+(?:can|may|must|should))\s+(?:(?:yet|auto|ever|now|to)[\s-]+)*(?:(?:push|press|click|hit)\s+(?:the\s+)?(?:auto[\s-]?)?merge\b|(?:(?:auto)?merge|land|approve|pass|carry|ship)\s+${TARGET})`,
  raw`no\s+merg(?:e|ing)\s+(?:yet|for\s+now|until|before|please)\b|(?:(?:do|should|must|can)\s+not|cannot|(?:do|should|must|ca)n['\u2019]?t)\s+(?:proceed|go\s+ahead)\b|(?:consider|treat|count|mark|chang(?:e|ing))\s+(?:this|it)\s+(?:pr\s+)?(?:(?:as|an?|on|still|to)\s+)*(?:hold|held|blocked|failed|fail|no-?go|veto)\b|fix\s+(?:[\w'-]+\s+){1,8}?before\s+(?:(?:the|we|you|any|it|this)\s+)?(?:merg(?:e|ing)|land(?:s|ing)?)\b`].join('|');
const ASKS = raw`${ANY_SEAT}|chair|i|we|you|us|let|am|are|is|m|s|re|d|ll|ve|must|should|shall|would|will|need|have|has|had|ought|better|ask|want|decided|going|recommend|suggest|propose|vote|my|the|verdict|decision|review(?:ers?)?|to|that|now|still|also|just|again|kindly|sorry|update|correction|r\d+`;
const NEAR = raw`(?:[^\w,;:|(.!?\u2192>-]|(?<=\w)-(?=\w))`, OPENER = raw`(?:^|[,;:|(\u2192]|[-=]>|(?<!-)-{2,}|(?<!\S)-(?=\s)|\b(?:(so|therefore|thus|hence|please|means(?:\s+that)?|(?:i|we)\s+(?:(?:still|also|now|do)\s+)?(?:think|believe|say)(?:\s+that)?)|and|but|then)\b)`, CLAUSE = new RegExp(OPENER +
  raw`(?:(?:${NEAR}|\b(?:${FILLER})\b)*?(?<!\w)(${STOP})|(?:${NEAR}|\b(?:${ASKS})\b)*?(?<!\w)(${ORDERED}))`, 'gid');
// A bare word such as "failed" can be said of anything ("1545 passed, 0 failed"), so there it has to be about this PR.
const STATUS = /^(?:h[eo]ld(?:ing)?|stop(?:ped)?|unacceptable|incomplete|(?:block|reject|veto)(?:ed|ing)?|fail(?:s|ed|ing)?|nack|no(?:pe)?|denied|declined?|refused?|wait|(?:(?:do|does|did)\s+not|(?:do|does|did|is|are|was)n['\u2019]?t|not)\s+(?:yet\s+)?(?:(?:an?\s+)?(?:(?:code\s+)?pass|capture|merge)|\w+ed|passing|complete|good|ok(?:ay)?|done|safe|clear|acceptable|ready)|(?:\d+|one|two|three)\s+blockers?)(?:\s+(?:it|here|back|off|on|up|to|now|the|a|one))*$/i;
// What makes an order without "this" or "please" a rule or a list of what a tool can do: "If main is red, hold the merge."
const RULE = /(?:^|[,;:|(.]\s*|\b(?:so|and|but)\s+)\W*(?:if|when|whenever|once|where|in\s+case)\b[^,;:]*$/i, LISTED = /\b(?:can|could|may|might|will|would|to(?!\s+(?:the\s+)?(?:next\s+)?r(?:ound\b|\s?\d))|lets?|helps?)\s+(?:[\w'-]+\s+){0,6}[\w'-]+\W*$/i;
const BAD = /\b(?:fail\w*|red|br[eo]ak\w*|broken?|regress\w*|wrong|crash\w*|bugs?|errors?|missing|missed|stuck|stale|stops?|holds?|blocks?)\b/i, IN_QUOTES = /(?<![\w"])"(?=\S)[^"]*"(?!\w)|\u201c[^\u201c\u201d]*\u201d|\u2018(?:[^\u2018\u2019]|(?<=\w)\u2019(?=\w))*\u2019|(?<![\w'])'(?=\S)[^']*'(?!\w)/g;
const NAMED_VERDICT = /^\W*(?:[\w.'\u2019/-]+\s+){0,4}?(?:verdict|(?:final|review|code)\s+decision)\b(?!\s*\(\W*(?:code\s+)?pass\b)(?:\s*\([^)]*\))?\s*(?:is\b|[:=|-])\W*(\w[^\s.;:,]*)/id;
const FINE = new RegExp(raw`^(?:(?:I|we|say|vote|it|this|is|an?|the|still|now|both|all|code|visual|technical|blind|clean|clear)\b[\s:_-]*)*(?:pass(?:es|ed)?\b(?!.{0,80}\b(?:but|unless|except|provided|once|if)\b)|merged?|approved?|lands?|landed|lgtm|ok(?:ay)?|good|green|clean` +
  raw`|clear(?:ed)?|accept(?:ed)?|ship|carry|go(?!\s+back)|none|nothing|n/?a|unchanged|see|below|above|no\s+(?:new\s+|open\s+)?(?:blockers?|blocking|findings?|issues?|holds?|changes?))\b`, 'i');
const WHAT = raw`(?:\s+(?:verdicts?|items?|findings?|issues?|blockers?|holds?|reviews?))?`, OLDER = raw`(?:(?:earlier|prior|previous|old|last|blind|review|R\d+|\d+)\s+)*`;
const TAKEN_BACK = 'withdrawn|retracted|rescinded|revoked|superseded|cancell?ed|voided';
const OVER = new RegExp(raw`^(?:(?:${BOARD}\s*:)?\W*(?:(?:[\w ]{0,30}[:|]\W*)?${ANY_HOLD}${WHAT}\W*(?:none|nothing|no|n/?a|0)(?:\s+(?:found|left|open|remaining))?` +
  raw`|(?:no|0|zero)\s+(?:(?:open|new|other|remaining)\s+)*${ANY_HOLD}${WHAT}(?:\s+(?:found|left|open|remain|remaining))?` +
  raw`|(?:this|it)\s+(?:pass\s+|verdict\s+|review\s+)?(?:supersedes|replaces|lifts|clears|withdraws)\s+(?:my|the|our|all)\s+${OLDER}${ANY_HOLD}${WHAT}` +
  raw`|(?:this|it)\s+(?:answers|addresses|fixes|closes)\s+(?:all|each|every)\s+(?:(?:of\s+)?the\s+)?${OLDER}${ANY_HOLD}${WHAT}(?:\s+(?:of|from|in)\s+R\d+)?` +
  raw`|(?:(?:the|all|both|my|our)\s+)*${OLDER}${ANY_HOLD}${WHAT}\s+(?:is|are|was|were)\s+(?:(?:all|both|now)\s+)*(?:gone|done|fixed|closed|cleared|resolved|lifted|addressed|${TAKEN_BACK})` +
  raw`|${BOARD}\s+hold\s+(?:is\s+|was\s+)?(?:now\s+)?(?:lifted|cleared|released|over)(?:\s+(?:at|on)\s+[0-9a-f]{7,40})?)[^\w?]*)$`, 'i');
const VERDICT_LABEL = /^[\W_]*(?:\d+[.)]\W*)?(?:P\d\W+)?(?:[\w .,&/()#'\u2019+-]{0,60}(?:[:|]|\b(?:verdict|decision|status|result)\b(?:\s+is)?)[\W_]*)?$/i;
const I_SAY = /\b(?:I|we)\s+(?:(?:still|now)\s+)*(?:say|vote|recommend)\b|\b(?:this|it)\s+(?:is|stays|remains)\b|\bstill\b/gi;
const SEAT_OPENS = new RegExp(raw`^\W*(?:(?:codex|t3)\s+)?(?:${ANY_SEAT})\b[\s\d.]*(?:\([^)]*\))?\W*(?:[:|,]|$)`, 'i');
const FIT = raw`(?:(?:an?|my|the|our)\s+)?(?:(?:code|clean|clear|valid|plain|full|blind|technical)[\s_-]+)*(?:pass(?:es|ed|ing)?|stands?|approv(?:es?|ed|ing)|valid|ready|mergeable|good|ok(?:ay)?|safe|green|clean|clear(?:ed)?|accept(?:ed|able))`;
const NO_PASS = raw`no\s+longer\s+(?:an?|my|the|our)\s+(?:(?:code|clean|clear|valid|plain|full|blind|technical)[\s_-]+)*pass(?!\s+(?:of\s+its|over|through|per)\b)`;
const WITHDRAWN = words(raw`\b(${TAKEN_BACK}|withdrew|taken\s+back|not\s+an?\s+(?:code\s+)?pass\s+any\s*(?:more|longer)|${NO_PASS}` +
  raw`|(?:I|we)(?:['\u2019](?:m|d|ll|re))?\s+(?:(?:can|could|do|would|will|am|are)\s+)?no\s+longer\s+(?:(?:able|willing|happy|ready)\s+to\s+)?(?:pass|stand|approve|recommend|support|accept|sign|(?:consider|think|believe|call)\s+(?:(?:this|it|that|the|pr|head)\s+){1,2}(?:(?:is|to\s+be)\s+)?${FIT}))\b`);
const NOUNS = 'withdrawal|retraction|revocation|rescission', WHOSE = raw`\b(?:my|our|the|this|that|its|${ANY_SEAT}|\w+['\u2019]s)\s+`;
const WITHDRAWS = words(raw`\b(${NOUNS}|withdraw(?:s|ing|als)?|retract(?:s|ing|ions)?|rescind(?:s|ing)?|revok(?:es?|ing)|supersed(?:es?|ing)` +
  raw`|t(?:akes?|aking|ook)\s+(?:(?:it|this|that|${WHOSE}(?:[\w.-]+\s+){0,4}?(?:pass|verdict|approval|review|word)(?:\s+(?:of|on|for|at)\s+(?:\S+\s+){0,4}?\S+)?)\s+)?back)\b`);
const VOID = raw`\b(cancel(?:s|l?ing)?|no\s+longer(?:\s+${FIT}\b)?|(?<!->\s)void(?:s|ing)?|annul\w*|nullif\w+|invalid(?:at\w+)?|disregard|ignore|scrap(?:ped|ping)?|overturn\w*)\b`, VOIDS = words(VOID);
const MINE = raw`(?:my|our|(?:${ANY_SEAT})['\u2019]s|the(?=\s+(?:(?:code|blind|review|last|earlier|above|previous|old|${ANY_SEAT}|R?\d+)\s+)*(?:pass|approval)\b))\s+(?:[\w.-]+\s+){0,4}?(?:pass(?:es)?|verdict|approval|review|sign-?\s?off|comment)`;
const REGRET = words(raw`(\b(?:(?:I|we)\s+(?:was|were)\s+(?:wrong|mistaken|too\s+(?:quick|early|fast))\s+to\s+(?:pass|approve|sign)|(?:I|we)\s+should(?:\s+not|n['\u2019]?t)\s+have\s+(?:passed|approved|signed)` +
  raw`|(?:I|we)\s+un-?(?:pass|approve)|un-?(?:pass|approv)ing\s+(?:this|it)|t(?:ake|aking|ook)\s+back\s+(?:what|everything)\s+(?:I|we)\s+said|(?:remov|pull|drop|undo|never\s?mind|revers|delet|strik|discard)(?:e|es|ed|ing|ping|ped)?\s+${MINE}` +
  raw`|(?:do\s+not|don['\u2019]?t|never|stop)\s+(?:us(?:e|ing)|count(?:ing)?|trust(?:ing)?|(?:rely(?:ing)?|merge|act)\s+on)\s+(?:${MINE}|this\s+(?:(?:code|blind|review)\s+)*(?:pass|verdict|approval|review))|${MINE}\s+(?:(?:does|should|must)(?:\s+not|n['\u2019]?t)|can\s?not|can['\u2019]?t)\s+(?:be\s+)?(?:count(?:ed)?|stand|apply|hold|used|trusted)` +
  raw`|${MINE}\s+(?:is|was)\s+(?:(?:now|also|an?)\s+)*(?:mistake|premature|(?:in\s+)?error|wrong|stale|out\s+of\s+date|outdated|not\s+valid|no\s+good|too\s+early|dead|off))\b` +
  raw`|(?:^|(?<=[.;!?:]\s))\W*(?:(?:sorry|please|update|correction|edit)\b\W*){0,9}(?:(?:I|we)\s+(?:was\s+wrong|made\s+a\s+mistake|spoke\s+too\s+soon|changed\s+my\s+mind|missed\s+(?:one|something))` +
  raw`|(?:disregard|ignore|scratch|strike|forget|never\s?mind)(?:\s+(?:that|this|it|all|the\s+above|(?:my|the|our)\s+(?:[\w.]+\s+){0,3}(?:above|comment|message|post|note|pass|review|verdict|approval)))?(?:\s+above)?|no\s+(?:pass|review|verdict)(?:es|s)?\s+stands?)(?=\s*(?:$|[.,;!])))`);
// "This is no longer a pass", "I can no longer approve" and "so I withdraw this." are about the verdict too. "The bloom is no longer a
// pass" is about the bloom, and "I withdraw this finding" about a finding.
const PASS_NAMED = new RegExp(raw`(?:\b(?:this|that|it)(?:\s+(?:is|was)|['\u2019]s)\s+(?:now\s+)?|(?:^|[,;:.!(]|\bso\s)\s*)${NO_PASS}\b|(?:^|[,;:.!(]|\b(?:so|and)\s)\s*(?:this|it)(?:\s+(?:is|was)|['\u2019]s)\s+(?:now\s+)?no\s+longer\s+(?:approved|mergeable)\b|\b(?:I|we)\s+(?:(?:can|could|do|will)\s+)?no\s+longer\s+(?:pass|approve)\b|\b(?:I|we)\s+(?:withdraw|retract|revoke|rescind)\s+this(?=\s*(?:$|[.,;!]))|\bthe\s+(?:${ANY_SEAT})\s+(?:(?:code|blind|review|R\d+)\s+)*(?:pass|verdict|approval)\b|` + /\bcode[\s_-]+pass(?:es)?\b|\bthe\s+(?:(?:above|earlier|last|previous|old|blind|R\d+)\s+)*(?:pass|verdict|approval)\b|\b(?:my|this|that|our|\w+['\u2019]s)\s+(?:[\w.]+\s+){0,3}(?:pass|verdict|approval)\b|\b(?:all|both|every|each|no)\s+(?:(?:code|blind|earlier|previous|review|old|of|the)\s+)*(?:pass(?:es)?|verdicts?|approvals?)\b/.source, 'i');
const REVIEW_NAMED = raw`${WHOSE}(?:(?:above|earlier|last|previous|old|whole|full|own|blind|code|technical|independent|final|visual|R?\d+(?:\.\d+)*|${ANY_SEAT})\s+)*reviews?(?:\s+above)?\b|\b(?:all|both|every|each)\s+(?:(?:code|blind|earlier|previous|old|of|the)\s+)*reviews?\b`;
const REVIEWED = new RegExp(REVIEW_NAMED, 'i'), BESIDE = new RegExp(raw`${VOID}\s+(?:${REVIEW_NAMED})|(?:${REVIEW_NAMED})\s+(?:(?:is|was|are|has|been|now|as|to|be)\s+)*${VOID}`, 'i');
const HEADED = /^[^:|]{0,120}\breview\b[^:|]{0,60}[:|](?=\s)/i, NEWER = /^\W*(?:this|it)\s+(?:(?:pass|verdict|review|comment)\s+)?supersedes\b/i, I_DO = /\b(?:I|we)(?:['\u2019](?:m|ve|ll|d|re))?\s+(?:\w+\s+){0,2}$/i;
const ASIDE = /<\/?\w+>|[\][<>-]|\b(?:code[\s_-]+pass|pass(?:es)?|reviews?|above|all|both|every|each|that|those|these|please|are|earlier|previous|last|comment|approval|sign-?\s?off|verdict|result|decision|outcome|update|status|correction|edit|(?:i|we)(?:['\u2019]\w+)?|am|must|have to|need to|hereby|my|this|it|the|is|was|now|has|been)\b/gi;
const THIS_ONE = /^\W*(?:$|[^\w\s]|(?:by|at|on|see|for|as|because|until|pending|it|this|pass)\b)/i, THIS_FIT = /^\W*(?:$|[^\w\s]|(?:to|since|after|with|here|now|from|and|but|so|by|at|on|for|as|because|until|pending)\b)/i;
const FULL = /\b[0-9a-f]{40}\b/g, SHORT = raw`\b(?=[a-f]*\d)(?=\d*[a-f])[0-9a-f]{7,39}\b`, SHORTS = new RegExp(SHORT, 'g');
const PLAIN_WORDS = new RegExp(raw`\b(?:pull request|pr|issue|refs?)\s*#?\d+\b|\b(?:blind|technical|code|independent|final|(?:re-?|cross-?)?review(?:ed)?|verdict|via|antigravity|chair|r\d+|round|low|med|medium|high|xhigh|max|at|on|for|to|the|exact|head|commit|sha|pinned|pull request|pr|issue|refs?)\b` +
  raw`|['\u2019]s\b|#\d+|\b\d{1,2}(?:\.\d+)*\b|[\s()|,.:;]+`, 'gi');
const READ_ELSEWHERE = new RegExp(raw`^(?:\b(?:my|the|this|it|is|now)\b\W+)*(?:${ANY_HOLD}|${WITHDRAWN.source}|${VOID})`, 'i');
const ABOUT_HOLD = new RegExp(raw`^(?:\b(?:my|the|this|it|is|now)\b\W+)*(?:${VOID}\s+(?:(?:an?|the|my|on)\s+)*)?${ANY_HOLD}`, 'i');
const EARLIER = /(\b(?:the|after|earlier|prior|previous|old|last)\s+(?:[\w'\u2019]+\s+)?R ?\d+\s+)\bFIX(?:ES)?[ -]?FIRST\b/gi;

const plainRest = text => text.replace(FULL, '').replace(SEAT, '').replace(PLAIN_WORDS, '');
const onlyPlain = text => !plainRest(text.replace(LOOK, '').replace(new RegExp(raw`\b(?:codex|muse|work|opus|neon|claude)/[\w-]+|[@/]|^\s*\([^()]*\)(?=\s+at\b)|${ANY_HOLD}`, 'gi'), ''));
const oneRound = text => new Set(text.toLowerCase().match(/\br\d+\b/g)).size < 2;
const commitsNamed = text => [...text.match(FULL) ?? [], ...text.match(SHORTS) ?? []];
const PINNED = new RegExp(raw`^((?:(?![.;]\s|(?<!head)(?<!commit)(?<!sha):).)*?)(?<![/-])(\b[0-9a-f]{40}\b|${SHORT})(?!\s+\w|[/-])`);
// The commit a hold is for: the one right after it, or those in the plain label right before it. Any other is only talked about.
function pinnedTo(line, [from, to], heading) {
  const before = line.slice(0, from).toLowerCase(), named = PINNED.exec(line.slice(to).toLowerCase()), label = before.split(/[.;]\s/).at(-1);
  if (named && onlyPlain(named[1]) && oneRound((/\br\d/.test(before) ? before : heading + ' ' + before) + named[1])) return [named[2]];
  return new RegExp(ANY_HOLD, 'i').test(label) || !oneRound(before) || !onlyPlain(label.replace(SHORTS, '')) ? [] : commitsNamed(label);
}
// The [start, end] of the sentence that a place is in.
const breaks = line => [0, ...[...line.matchAll(/[.;!?](?=\s)/g)].map(mark => mark.index + 1), line.length + 1];
const sentence = (line, at) => { const ends = breaks(line), next = ends.findIndex(end => end > at); return [ends[next - 1], ends[next]]; };
const sentenceAt = (line, at) => line.slice(...sentence(line, at));
// Asks whether a place of a line is in a quotation that only shows words: 'The parser hears "hold this PR".' The writer's own word is not
// only shown: it stands by itself or after a label, a verdict or a reviewer who says it ('Verdict: "FIX FIRST"', 'Neon says "do not merge"').
const SPEAKS = new RegExp(raw`(?:\b(?:verdict|decision|ruling|result|status|outcome|answer|call|conclusion|vote)\s+(?:(?:is|was|stays|remains|still|now)\s+)+|\b(?:${ANY_SEAT}|chair|ryan|i|we|reviewers?|seats?)(?:['\u2019]s)?\s+(?:\w+(?:['\u2019]\w+)?\s+){0,2}?(?:say|says|said|write|writes|wrote|ask|asks|asked|answers?|answered|reply|replies|replied|rules?|ruled|votes?|voted|decides?|decided|means?|meant|puts?(?:\s+it)?)\b|\b(?:read|treat|take|count|consider)\s+(?:this|it)\s+(?:\w+\s+)?as\s+(?:an?\s+)?|\b(?:${ANY_SEAT}|chair|ryan)['\u2019]s\s+(?:\w+\s+){0,2}words?\b)\W*$`, 'i');
const OWNS = new RegExp(raw`(?:\b(?:this|it|that|we|both|(?:the\s+)?(?:pr|pull\s+request|head|batch|merge))\s+(?:(?:is|are|was|were|stays?|remains?|now|still|on|an?)\s+)+|\b(?:set|sets|marks?|marked|treat|consider|take|read|count|call|label|labell?ed|tag|tagged|change|changes|changed|move|moved|switch|switched|goes|went|back)\b(?:\s+#?\w+(?:['\u2019]\w+)?){0,4}|\b(?:${ANY_SEAT}|chair|ryan|board|reviewer)['\u2019]s\s+(?:\w+\s+){0,2}\w+)\W*$`, 'i'), STANDS = /^\W*(?:(?:is|was|stays|remains|still|now)\s+)*(?:(?:(?:my|our|the|\w+['\u2019]s)\s+)(?:\w+\s+){0,2}?(?:verdict|decision|ruling|result|status|outcome|answer|call|conclusion|vote|word|order)\b|(?:stands|stays|remains|holds)(?:\W*$|\s+(?:for|until|here|on|at|because|as|now)\b))/i;
const EXAMPLE = /\b(?:rows?|tests?|examples?|words?|wordings?|phrases?|lines?|strings?|cases?|quot\w*|inputs?|samples?|patterns?|parsers?|readers?|handles?|reads?|hears?|catch(?:es)?|covers?|like)\b|\be\.g\.|\b(?:add(?:s|ed)|fix(?:es|ed)|removed|checked|tested|tried|expected|prob(?:es?|ed)|fixtures?|nits?)\s*:\W*$/i;
const TALKED_OF = /^\W*(?:"\S|['\u2018\u201c]\S|(?:is|are|was|were|and|or|in|as|has|does|did|stops?|holds?|stays?|counts?|reads?|now|twice|still|should|must|can|will|no\s+longer|takes?|pass(?:es|ed)?|gives?|works?|above|under|means|refused|heard|caught|missed|covered)\b)/i;
function onlyShown(line) {
  const ends = breaks(line), quotes = [...line.matchAll(IN_QUOTES)].map(quote => [quote.index, quote.index + quote[0].length]);
  return (at, to) => {
    const [from, end] = quotes.findLast(([opens]) => opens <= at) ?? [];
    if (!(to <= end)) return false;
    const before = line.slice(Math.max(ends.findLast(stop => stop <= from), from - 160), from).replace(/^\W*(?:\d+[.)]\s+)?/, ''), last = before.slice(-80), after = line.slice(end, Math.min(ends.find(stop => stop >= end), end + 80));
    if (SPEAKS.test(last) || ((/[:=|]\W*$/.test(last) || OWNS.test(last) || STANDS.test(after)) && !EXAMPLE.test(before))) return false;
    if (/[a-z0-9]/i.test(before)) return /[a-z0-9]/i.test(plainRest(before.replace(I_SAY, '').replace(/\b(?:is|stays|remains|now|please|so|and|but|sorry)\b/gi, '')));
    return TALKED_OF.test(after) && !(/[.!?]\W*$/.test(line.slice(from, end)) && /^\s+[A-Z]/.test(after));   // a sentence of its own, and then the next one
  };
}
const asQuotes = line => line.replace(SPAN, (all, ticks, inside) => ' '.repeat(ticks.length - 1) + '\u201c' + inside.replace(/[\u201c\u201d]/g, "'") + '\u201d' + ' '.repeat(ticks.length - 1));
// Issue 4984: a first line without the hold words that it only shows, in quotation marks or as code. The words right beside one have to say so: "the
// phrase `HOLD`", "tests cover `HOLD`", "`HOLD` is a word". So does a call such as `cancelled()`. Any other quoted word may be an order,
// and so may every one in a sentence with a verdict, a gate or a person in it.
const LISTED_BEFORE = /(?:["\u201c][^"\u201c\u201d]*["\u201d][\s,/*_]*(?:(?:and|or)\s+[*_]*)?)+$/i, SHOWS = new RegExp(raw`\b(?:(?:the|these|for|of|a)\s+(?:words?|wording|phrases?|strings?)|words?\s+(?:such\s+as|like)|(?:trips?|tripped|fires?|fired)\s+on|match(?:es|ed)|print(?:s|ed)|quot(?:es|ed)|asserts?` +
  raw`|(?:tests?|checks?|rows?|cases?|fixtures?|suites?|patterns?|reader|parser|scanner|lists?)\s+(?:(?:now|also|still|both|only)\s+)*(?:cover(?:s|ed|ing)?|includ(?:es?|ing)|names?|handl(?:es?|ing)|detects?|catch(?:es)?)|(?:tests?|fixtures?|patterns?)\s+(?:for|of))[\s*_]*$`, 'i');
const SHOWN_AS = /^\W*(?:(?:is|was)\s+(?:only\s+|just\s+)?|as\s+)an?\s+(?:word|phrase|string|pattern|example|quotation)\b/i, CALL = /^\u201c[\w.]+\([^\s\u201d]*\u201d$/;
function ownWords(line, more = '') {
  if (line.length > 5000) return line;
  let label = '';
  for (let next; (next = ARTOO.exec(line.slice(label.length))); ) label += next[0];
  if (label) return label + ordersOnly(ownWords(line.slice(label.length)), more);
  const text = asQuotes(line), shown = onlyShown(text), ends = breaks(text);
  let out = '', end = 0;
  for (const { 0: quote, index } of text.matchAll(IN_QUOTES)) {
    const next = index + quote.length, before = text.slice(Math.max(0, index - 160), index).replace(LISTED_BEFORE, '');
    const around = text.slice(ends.findLast(end => end <= index), ends.find(end => end >= next)).replace(IN_QUOTES, ' ');
    if (RULES_ON.test(around) || ASKED.test(around) || !shown(index + 1, index + 1) || !(SHOWS.test(before) || SHOWN_AS.test(text.slice(next, next + 40)) || CALL.test(quote))) continue;
    out += line.slice(end, index) + ' x ';
    end = next;
  }
  return out + line.slice(end);
}
// Artoo writes evidence under its own label (RULEBOOK 2.7), a whole paragraph on the first line: "Most craft never carry that key" held PRs 4972 and
// 4973 as the Board. Under the label every hold word still holds, as it does without one, unless it has one of the SHAPES of evidence: an ordinary
// subject does it to an ordinary object, or it describes a thing. A new shape needs proof, and a phrase that nobody thought of holds. No shape fits
// where the clause names the merge, a pass, the Board or a reviewer (RULES_ON), asks or says what "this" is (ASKED), or has no subject, and none is about a
// change, a head, a look and the like (THINGS). The lines below the first are read as in any other comment.
const ARTOO = /^[*_#\s]*Artoo(?:['\u2019]s review\b| \(technical review\))([^:]{0,160}):/i;
const RULES_ON = new RegExp(raw`\b(?:(?:re-?)?merg\w*|land(?:s|ed|ing)?|prs?|pull\s+requests?|pass(?:es|ed|ing)?|approv\w*|verdicts?|sign-?\s?offs?|(?:re-?)?review\w*|audit\w*|go-?ahead|green\s?-?light|clearances?|permissions?|rulings?|decisions?|gates?|looks?|consent|endors\w*|support\w*|ryan|chair|forward|${ANY_SEAT})\b`, 'i');
const ASKED = /\b(?:i|we|you|me|us|my|mine|our|must|should|please|mark(?:s|ed)?|recommend\w*|vot(?:e[sd]?|ing)|advi[cs]e\w*|needs?|wants?|insist\w*|wait|stop|pause|nothing|nobody|until|till|pending|unless|do\s+not|don['\u2019]?t|keep|teams?|leads?|owners?|users?|testers?)\b|\b(?:this|it|that|there|here)(?:\s+(?:is|was|are|stays?|remains?|gets?)\b|['\u2019]s\b)/i;
const LITTLE = raw`the|an?|this|that|these|those|it|its|i|we|you|they|them|their|our|my|your|us|me|he|she|his|her|and|or|but|so|then|than|if|when|while|where|which|who|what|how|why|because|since|as|of|in|on|at|to|for|from|with|by|about|after|before|until|till|unless|without|within|into|over|under|up|down|off|out|again|still|yet|now|here|there|not|no|nor|never|always|only|just|also|too|very|please|be|is|are|was|were|been|being|am|has|have|had|do|does|did|can|could|may|might|must|shall|should|will|would|cannot|lets?|keep|put|both|all|any|each|every|one|two|three|other|another|such|same|more|most|less|few|many|much|some|green|red|yes|ok|okay|(?:every|any|some|no)(?:thing|one|body)|firm|hard|soft|strong|strict|full|formal|final|explicit|temporary|technical|flat|outright|clear|total|complete|wait|stop|stay|pause|pending|awaiting|status|state|decision|outcome|call|\w+ly`;
const THINGS = raw`changes?|patch(?:es)?|diffs?|heads?|branch(?:es)?|commits?|candidates?|exports?|bakes?|playtest\w*|pilots?|batch(?:es)?|releases?|rounds?|rollouts?|deploy\w*|launch\w*|shipping|looks?|art|visuals?|work|fix(?:es)?|results?|proofs?|receipts?|evidence|captures?|timings?|numbers?|reports?|ci|r\d+|#\d+`;
const START_OF = raw`(?<![\w'\u2019-])`, NOUN = raw`(?!(?:${LITTLE}|${THINGS})(?![\w-]))[a-z0-9][\w./#-]*`, SUBJECT = new RegExp(START_OF + NOUN, 'i');
// The words between a subject and its verb. No two of them can match the same text ("only" is one of \w+ly), or a long row of them takes forever.
const HELPS = raw`(?:(?:now|still|already|also|always|then|therefore|itself|themselves|\w+ly|can|could|may|might|must|should|will|would|does|do|did|not|never)\s+)*`, THE = raw`\b(?:the|an?|that|those|these|its|their|any|every|each)\s+(?:${NOUN}['\u2019]?\s+){0,2}`;
const DOER = new RegExp(raw`${START_OF}${NOUN}\s+${HELPS}$`, 'i'), OF_IT = raw`(?!(?:[\w./#-]+\s+){0,2}(?:${THINGS})(?![\w-]))${NOUN}`, DONE_TO = new RegExp(raw`^\s+(?:(?:the|an?|that|those|these|this|its|their|all|any|every|each|both|two)\s+)*${OF_IT}`, 'i');
const RUN = raw`(?:runs?|jobs?|checks?|shards?|workers?|workflows?|lanes?|loads?|requests?|timers?|tweens?|tasks?|threads?|tests?|shots?|hits?|miss(?:es)?)`;
const PROGRAM = raw`(?:\w+[._][a-z]\w*(?:\(\))?(?::[\d\u2013-]+)?|(?:${RUN}|readers?|writers?|parsers?|guards?|lints?|loaders?|helpers?|scripts?|fixtures?|engines?|servers?|sessions?|logout|login)(?:\s+\d+)?)`;
// [the hold word, what stands before it in its clause, what stands after it]. No form of "hold" or "block" is here: only the meaning tells "the loop
// blocks the tree" from "the crash blocks the wake", so all of them hold.
const SHAPES = [
  // "the logout revokes the token", "shard 3 rejects the raw image"
  [/^(?:cancel|reject|revoke)s$/i, new RegExp(raw`${START_OF}${PROGRAM}\s+${HELPS}$`, 'i'), DONE_TO],
  // "most craft never carry that key", "the fixture does not carry the two scripts"
  [/^(?:not|never|n.t)\b.*\bcarr/i, new RegExp(raw`${START_OF}${NOUN}\s+(?:does\s+|did\s+)?$`, 'i'), DONE_TO],
  // "the buffers no longer match"
  [/^no longer$/i, DOER, new RegExp(raw`^\s+(?!(?:counts?|appl(?:y|ies)|stands?|holds?|valid|good|safe|true|works?|fine|ready|current|covers?|proves?|backs?|qualif\w+|agrees?)\b)${NOUN}(?![\w./#-])(?!(?:\s+[\w-]+){0,3}\s+(?:${THINGS}|it|this|them)\b)`, 'i')],
  // "the run was cancelled by the queue", "it orders the cancelled miss before the hit", "not an invalid path", "before cancelling the battle"
  [/^cancell?ed$/i, new RegExp(raw`${START_OF}${RUN}\s+(?:is|are|was|were|gets?|got)\s+(?:(?:already|then|also|\w+ly)\s+)*$`, 'i'), /^(?:\s+(?:by|on|in|when|while|after|before|and|as)\b|\.?$)/i],
  [/^(?:cancell?ed|invalid)$/i, new RegExp(THE + '$', 'i'), new RegExp(raw`^\s+${OF_IT}(?:\s+${NOUN})?(?![\w./#-])\s*(?:$|[.,;(]|(?:\w+ly\s+|right\s+)?(?:before|after|in|on|at|of|from)\b)`, 'i')],
  [/^cancell?ing$/i, /\b(?:before|after|while|without|instead\s+of)\s+$/i, DONE_TO],
];
// "No remaining merge hold from those findings.", "I would not hold this PR on the removed filter.": a whole sentence that says this and nothing else. Any
// other word in it, such as a condition, a time or a person, and it holds: "If row 4 were green, I would not hold this PR." So it does after a question
// or a piece like "If green.", and with more to come: "No merge hold. For now."
const DEPENDS = raw`if|and|or|so|then|yet|again|other|once|when\w*|while|after|until|till|unless|but|only|before|pending|as|were|had|should|without|with|on|for|from|at|by|to|in|where|who\w*|which|because|since|though|although|provid\w*|except\w*|given|assum\w*|besides|barring|apart|aside|subject|condition\w*|cases?|later|tomorrow|next|long\w*|beyond|minus|save|alone|first|today|noon|soon|however|forever|anymore|overnight|maybe|perhaps|false|wrong|\w+(?:day|time)s?|weeks?|months?|hours?`;
const ABOUT = raw`(?:this|that|those|these|the)(?:\s+(?!(?:${DEPENDS})(?![\w-]))${NOUN}){1,2}`;
const NO_HOLD = new RegExp(raw`^\s*(?:(?:verified\s+)?at\s+[0-9a-f]{7,40}\s*:\s*)?(?:(?:this\s+does(?:\s+not|n['\u2019]t)\s+block|(?:there\s+is\s+)?no\s+need\s+to\s+hold|i\s+would\s+not\s+hold)\s+(?:this\s+pr|the\s+merge)(?:\s+on\s+${ABOUT})?\s*\.?\s*$` +
  raw`|(?:there\s+is\s+)?no\s+(?:(?:remaining|new|merge)\s+){1,3}hold(?:\s+from\s+(?:those\s+findings|${ABOUT}\s+findings?))?\s*\.?\s*$)`, 'i');
const PIECE = new RegExp(raw`[?!;]\s*$|(?:^|:)(?:[^\w:]*(?:${DEPENDS})\b[^,:]*|\s*(?:[^\s:]+\s+){0,2}[^\s:]+\s*)$`, 'i'), GOES_ON_TO = /^\W*(?:$|i\s+did(?:\s+not|n['\u2019]t)\s+(?:re-?)?run\b|(?:the\s+)?original\s+finding\b|artoo['\u2019]s\s+review\b)/i;
const EACH_HOLD = new RegExp(HOLD.source, 'gi'), CLAUSE_END = /[,;:()](?=\s|$)|\s-(?=\s)/g;
const IN_REPO = /(?<![\w/.-])(?:contrib|docs|tools|godot)\/[\w./-]*\.[a-z]\w*/g;
function ordersOnly(line, more) {
  // Link addresses, paths and branches are no words, and neither is a name from the code with a noun on both sides: _paint_hold_cap. NOT_READY,
  // hold_ship and do_not_merge are.
  let out = line.replace(/\]\(https?:[^\s()]*\)/g, ']').replace(IN_REPO, 'x').replace(/(?<![\w/.])[a-z\d]*_[a-z\d_]*(?![\w/])/g, name => {
    const words = name.replace(/_/g, ' '), sides = words.replace(EACH_HOLD, '|').split('|');
    return !RULES_ON.test(words) && sides.length > 1 && sides.every(side => SUBJECT.test(side)) ? 'x' : name;
  });
  const cut = (from, to) => { out = out.slice(0, from) + 'x'.padEnd(to - from) + out.slice(to); }, view = (from, to) => out.slice(from, to).replace(/[*_`[\]]/g, ' ');
  const text = view(), ends = breaks(text);
  ends.slice(1).forEach((to, i) => {
    const from = ends[i], said = text.slice(from, to);
    if (NO_HOLD.test(said) && !RULES_ON.test(said.replace(/\b(?:this\s+pr|the\s+merge|merge\s+hold)\b/i, '')) && !PIECE.test(text.slice(ends[i - 1] ?? from, from)) && [text.slice(to), more].every(rest => GOES_ON_TO.test(rest))) cut(from, to);
  });
  for (const { 0: word, index } of text.matchAll(EACH_HOLD)) {
    const from = ends.findLast(end => end <= index), to = ends.find(end => end > index), next = index + word.length, now = view(from, to), at = index - from;
    // The clause of the word, or the whole sentence when the clause has no subject of its own.
    const marks = [...now.matchAll(CLAUSE_END)].map(mark => mark.index), start = marks.findLast(mark => mark < at) + 1 || 0, before = now.slice(start, at), after = now.slice(next - from).trimEnd();
    const clause = SUBJECT.test(before) ? now.slice(start, marks.find(mark => mark >= next - from) ?? now.length) : now;
    if (SHAPES.some(([is, left, right]) => is.test(word) && left.test(before.slice(-200)) && right.test(after.slice(0, 200))) && !RULES_ON.test(clause) && !ASKED.test(clause)) cut(index, next);
  }
  return out;
}
// The [start, end] of every sentence that is about another PR: it opens with "For PR #999," or "PR #999:" and says nothing of this one.
const A_PR = raw`(?:(?:the\s+)?(?:(?:prs?|pull\s+requests?|issues?)\s*#?|#)\d+\b|(?:the\s+other|that)\s+(?:pr|pull\s+request)\b(?!\s*#?\d)(?:\s*\(#?\d+\))?)(?!['\u2019]s)`, PRS = raw`${A_PR}(?:(?:\s*(?:,|&|\band\b|\bor\b))+\s*(?:${A_PR}|\d+\b))*`;
const ELSEWHERE = new RegExp(raw`^\W*(?:(?:and|but|so|also|then|now|still|note|update|please|same)\b\W*)*(?:(?:for|on|in|about|re|regarding|as\s+(?:for|to)|over\s+(?:on|in))\b[\s:]*(${PRS})(?:\s+only\b)?\s*(?:[,:(-]|please\b)|(${PRS})(?:\s+only\b)?\s*:)`, 'i'), HERE = /\b(?:this\s+(?:pr|pull\s+request|one|head|branch|commit|change|merge|batch|pass|verdict|approval|review)|here|both|too|as\s+well)\b/i;
// "For PR #999, do not use this pass": it still counts here.
const NOT_THERE = /^\W*(?:please\s+)?(?:do\s+not|don['\u2019]?t|never)\s+(?:use|count|trust|cite|apply|take|rely\s+on)\s+this\s+(?:pass|verdict|approval|review)\b/i;
const others = (text, own) => [...text.matchAll(/\d+/g)].every(([number]) => !own.includes(number));
const aboutThis = (text, own) => HERE.test(text) || [...text.matchAll(/(?:#|\b(?:pr|request|issue)\s+|\/(?:pull|issues)\/)(\d+)/gi)].some(([, number]) => own.includes(number));
function elsewhere(line, own) {
  const ends = breaks(line);
  return ends.slice(0, -1).map((start, i) => [start, ends[i + 1]]).filter(([start, end]) => {
    const said = line.slice(start, end), named = ELSEWHERE.exec(said);
    return named && others(named[1] ?? named[2], own) && !aboutThis(said.slice(named[0].length).replace(NOT_THERE, ''), own);
  });
}
// "Keep auto-merge off for PR #999" and "FIX FIRST on PR #999" are about that one. "Hold the merge for PR #999" can mean that this one waits
// for it, and the number in "Do not merge PR #999" can be a slip.
const ON_THAT = new RegExp(raw`^\s+(?:on|in|of|(for))\s+(${PRS})`, 'i');
// Whether the words from one place of a line to another stop nothing here: they are only shown, or they are about another PR.
function notHere(line, own) {
  let shown, there;
  return (from, to) => {
    shown ??= onlyShown(line);
    there ??= elsewhere(line, own);
    if (there.some(([start, end]) => start <= from && from < end) || shown(from, to)) return true;
    const that = ON_THAT.exec(line.slice(to, to + 200)), orders = /\b(?:(?:auto[\s-]?)?merge|land|approve|fix\s+first)\b/i.test(line.slice(from, to));
    return Boolean(that && orders && !(that[1] && /^(?:hold|wait|stop|pause|delay)/i.test(line.slice(from, to)))) && others(that[2], own) && !aboutThis(sentenceAt(line, from), own);
  };
}
// The [start, end] of every stop that opens a clause. A rule is none, nor is what is said of another PR.
function clauseStops(line, own) {
  const ends = breaks(line), out = [], numbers = text => [...text.matchAll(/(?:#|\bpr |\bissue |\brequest )(\d+)/gi)].map(([, number]) => number);
  for (const [i, start] of ends.slice(0, -1).entries()) for (const { 0: said, 1: strong, 2: stop, index, indices } of line.slice(start, ends[i + 1]).matchAll(CLAUSE)) {
    const [from, to] = (indices[2] ?? indices[3]).map(at => at + start), lead = line.slice(start + index, from), before = line.slice(Math.max(start, start + index - 300), start + index), named = numbers(before);
    if (!numbers(said).every(number => own.includes(number))) continue;
    if (named.length && !named.some(number => own.includes(number)) && /\b(?:it|that)\b/i.test(said) && !/\bthis\b/i.test(said)) continue;
    const mine = strong && !/\bit\b/i.test(lead) && !(/\b(?:i|we)\b/i.test(lead) && /(?:ed|held)\b/i.test(stop));   // "so I stopped" is about the reviewer
    if (stop && STATUS.test(stop) && !mine && !/\b(?:this|pr|request|head)\b/i.test(said) && !(/^(?:hold(?:ing)?|stop|wait|not\s+ready)\b/i.test(stop) && BAD.test(before))) continue;
    if (strong || /\bthis\b/i.test(said) || !(RULE.test(before) || /^\s+(?:if|when|whenever|once)\b/i.test(line.slice(to, to + 12)) || (LISTED.test(before) && !BAD.test(before)))) out.push([from, to]);
  }
  return out;
}
// The [start, end] of every hold this line gives. "own" are the numbers of this pull request and its issue. Short sentences count
// in a comment that is heard as a review, or that says nothing else.
function liveHolds(line, own, heard, alone, gives, inProse = false) {
  const holds = [], aside = notHere(line, own);
  for (const pattern of HOLDS) for (const { 1: word, indices: { 1: at } } of line.matchAll(pattern)) {
    const [start, end] = sentence(line, at[0]), before = line.slice(start, at[0]), other = /^(?:HOLD|HELD)$/i.test(word) && OTHER.exec(before);
    if (other && !own.includes(other[1]) && !/\b(?:this|it)\b/i.test(before) && ![...before.matchAll(/#(\d+)/g)].some(([, number]) => own.includes(number))) continue;
    if (!OVER.test(line.slice(start, end)) && !aside(...at)) holds.push(at);
  }
  if (!heard && !alone) return holds;
  if (inProse) holds.push(...clauseStops(line, own).filter(at => !OVER.test(sentenceAt(line, at[0])) && !aside(...at)));
  const ends = breaks(line), starts = ends.slice(1).map((end, i) => [ends[i], Math.min(end, ends[i] + 400, line.length)]);
  for (const label of line.slice(0, 400).matchAll(/[:|]\s+/g)) {
    const before = line.slice(0, label.index), at = label.index + label[0].length;
    if (new RegExp('^' + BOARD, 'i').test(before) || SEAT_OPENS.test(before) || (REVIEW_WORD.test(before) && !plainRest(before))) starts.push([at, Math.min(at + 400, line.length)]);
  }
  let taken;
  for (const [start, end] of starts) {
    const part = line.slice(start, end), hold = BARE.exec(part), named = heard && NAMED_VERDICT.exec(part), found = [];
    if (hold && [...hold[0].matchAll(/(?:#|\bpr |\brequest )(\d+)/gi)].every(([, number]) => own.includes(number))) found.push(hold.indices[1].map(at => at + start));
    if (named) {
      const at = named.indices[1][0] + start, rest = line.slice(at), other = READ_ELSEWHERE.exec(rest)?.[0];
      // A dead word that takes nothing back here ("Verdict: void at SHA") still gives no pass, unless a hold is what is dead.
      const read = other && (ABOUT_HOLD.test(rest) || (taken ??= takesBack(line, gives, own)));
      if (!FINE.test(rest) && !read && !OVER.test(line.slice(at, sentence(line, at)[1]))) found.push([at, at + named[1].length]);
    }
    holds.push(...found.filter(at => !OVER.test(sentenceAt(line, at[0])) && !aside(...at)));
  }
  return holds;
}
// Whether this line takes a pass back. "gives" is true under a pass. Elsewhere the sentence has to name the pass or the review, or
// to say nothing else. Returns the sentence, or ''.
function takesBack(line, gives, own) {
  const bare = line.replace(ASIDE, all => ' '.repeat(all.length)), aside = notHere(line, own);
  for (const row of [WITHDRAWN, WITHDRAWS, VOIDS, REGRET]) for (const word of line.matchAll(row)) {
    if (aside(word.index, word.index + word[0].length)) continue;
    const at = word.index, before = line.slice(Math.max(0, at - 60), at), after = line.slice(at + word[0].length), whole = sentenceAt(line, at), text = whole.replace(HEADED, '');
    const passed = PASS_NAMED.test(whole), reviewed = REVIEWED.test(text), regret = row === REGRET;
    // "This is no longer approved" says it all in its own sentence. "The old test is no longer valid" is about the test.
    const fit = row === VOIDS && /^no\s+longer\s+\S/i.test(word[1]), said = bare.slice(sentence(line, at)[0], at);
    const alone = (fit ? THIS_FIT : THIS_ONE).test(after) && said.trim().length < 200 && !plainRest(said);
    const headed = row === WITHDRAWS && new RegExp(`^(?:${NOUNS})$`, 'i').test(word[1]) && /(?:^|[:|.])\W*$/.test(before) && /^\W*(?:$|:)|^\s*[-(,]/.test(after.slice(0, 12));
    const mine = row === WITHDRAWS ? headed || alone || I_DO.test(before) || passed || reviewed
      : row === WITHDRAWN || regret || passed || BESIDE.test(text) || (alone && (fit || /^\W*(?:$|(?:this|it)\b)/i.test(after.slice(0, 12))));
    if (mine && !OVER.test(whole) && !(gives && NEWER.test(whole)) && (gives || /\bPASS(?:ED)?\b/.test(whole) || alone || passed || reviewed || headed || regret)) return whole;
  }
  return '';
}
// The shown lines as prose: every soft wrap undone and code taken out, so that "Do not" above "auto-merge." reads as one sentence. A
// blank line, a heading, a list item, a quote, a table row or a fence starts a new paragraph. Pages here also have lines with one
// statement each, so a capital word starts one too, unless the line above still hangs, and so does a sentence that says there is no hold.
const NEW_BLOCK = /^(?:#{1,6}\s|[-+*]\s|\d+[.)]\s|\|)/, ONE_LINE = /^(?:#{1,6}\s|\|)/, CAPITAL = /^[^A-Za-z0-9]*(?:[A-Z][a-z]|I(?:\s|$))/;
const HANGS = /(?:(?<![^\W_])(?:an?|the|no|not|never|longer|my|our|this|that|it|to|is|be|of|for|on|at|by|with|from|and|or|but|so|if|i|we|do|does|can|cannot|must|should|will|please|enable|still|now|code|fix|request(?:ing)?|changes|combine|needs?|turn|switch|keep|leave|pause|disable|cancel|disarm|auto[\s-]?merge|take|withdraw|retract|revoke|rescind|withholding|consider|want|stay|remain|off|one|two|three|open|another|new|before|hold(?:ing)?|stop|wait|count|send|means)|n['\u2019]t|[,(])[*_]*$/i;
// Forty marks in a row say no more than one, and they are slow to search. One of the kind stays: the end of a sentence, a label or a dash.
const fewMarks = line => line.replace(/[^\p{L}\p{N}_]{40,}/gu, all => /[.;!?]\s/.test(all) ? ' . ' : /[:|(]/.test(all) ? ' | ' : ' - ');
// A line or a paragraph too long to read as one, in pieces that overlap, so no phrase is cut in two.
const inPieces = line => line.length <= 5000 ? [line] : Array.from({ length: Math.ceil(line.length / 1700) }, (none, n) => {
  const at = n * 1700, piece = line.slice(at, at + 2000).replace(n ? /^\S*\s/ : /^/, '');   // no piece starts or ends inside a word
  return at + 2000 < line.length ? piece.replace(/\s\S*$/, '') : piece;
});
// Whether a code span stops something or takes a pass back by itself.
const stopsAlone = (inside, own) => liveHolds(inside, own, true, true, true, true).length > 0 || Boolean(takesBack(inside, true, own));
// The shown lines as the reading line by line takes them. A line surely goes on in the next one after "do not", "so" or a comma, and inside
// a quotation, so there the two are one: "do not" above "hold this PR." holds nothing. "The wake is off" can be a whole sentence. The
// first line stands by itself. A code span that only shows a stop is taken out, as a quotation is passed over.
const UNFINISHED = /(?:(?<![^\W_])(?:an?|the|no|not|never|cannot|without|to|so|and|or|but|if|when|because|since|until|unless|of|by|is|are|be|was|were|must|should|will|would|can|could|may|do|does|did|i|we|please|(?:so|and|but|if|when|that|because|while|until|where)\s+(?:it|they)|no\s+longer|which|means)|n['\u2019]t|[,(])[*_]*$/i;
const leftOpen = line => { const text = line.replace(SPAN, ' '); return /`(?=\S)[^`]*$/.test(text) ? '`' : /(?<![\w"])"(?=\S)[^"]*$/.test(text) ? '"' : /\u201c[^\u201c\u201d]*$/.test(text) ? '\u201d' : ''; };
// A capital can open the next sentence: "The answer is no" above "Hold this PR."
const goesOn = (last, next, quoting) => !/^\W*[A-Z][a-z]/.test(next) && (quoting || UNFINISHED.test(last) || /^(?:to|of|than|nor|which)\b/.test(next) || (/\b(?:pr|issue)$/i.test(last) && /^#?\d/.test(next)));
function unwrapped(shownLines, own) {
  const top = shownLines.findIndex(line => /[a-z0-9]/i.test(line)), out = [], block = line => !/[a-z0-9]/i.test(line) || MARK.test(line) || NEW_BLOCK.test(line.replace(/^[\s>]+/, ''));
  let open = false, quoted = false, mark = '';   // the mark that would close what the line above opened
  for (const [i, line] of shownLines.entries()) {
    const words = line.replace(/^[\s>]+/, ''), quote = /^\s*>/.test(line), last = out.at(-1) ?? '';
    const below = mark ? shownLines.slice(i, i + 9) : [], ends = below.findIndex(block), closed = below.slice(0, ends < 0 ? 9 : ends).some(next => next.includes(mark));
    const joins = open && !block(line) && (!quote || quoted) && last.length + words.length < 5000 && goesOn(last.trimEnd().slice(-40), words, closed);
    if (joins) out[out.length - 1] = last.trimEnd() + ' ' + words;
    else out.push(line);
    if (!joins || !mark) mark = leftOpen(words);
    else if (words.includes(mark)) mark = leftOpen(words.slice(words.indexOf(mark) + 1));
    open = i > top && /[a-z0-9]/i.test(words) && !MARK.test(line) && !ONE_LINE.test(words);
    quoted = quote;
  }
  return out.map((line, i) => {
    if (i <= top || line.length > 5000 || !line.includes('`')) return line;
    // Each span as a quotation of the same length, to ask whether it is an example.
    const shown = onlyShown(asQuotes(line));
    return line.replace(SPAN, (all, ticks, inside, at) => stopsAlone(inside, own) && shown(at + ticks.length, at + ticks.length) ? ' x ' : all);
  });
}
function prose(shownLines, own) {
  const out = [], alone = new Set();
  let open = false, quoted = false;
  for (let i = 0; i < shownLines.length; i++) {
    const [, lead = '', mark] = MARK.exec(shownLines[i]) ?? [];
    if (mark) {
      // Only a fence that surely closes takes its lines out. One without an end is asked for once.
      const closes = line => { const m = MARK.exec(line); return m?.[1] === lead.replace(/[^\s>]/g, ' ') && m[2].startsWith(mark) && !/[^ \t]/.test(m[3]); };
      const end = alone.has(lead + mark) ? -1 : shownLines.findIndex((line, j) => j > i && closes(line));
      if (end < 0) alone.add(lead + mark); else i = end;
      open = false;
      continue;
    }
    const [, before, line] = /^([\s>]*)([^]*)$/.exec(shownLines[i]), quote = before.includes('>'), last = (out.at(-1) ?? '').slice(-300);
    if (!/[a-z0-9]/i.test(line)) { open = false; continue; }
    if (!open || NEW_BLOCK.test(line) || (quote && !quoted) || (CAPITAL.test(line) && !HANGS.test(last.trimEnd().slice(-40))) || OVER.test(sentenceAt(last, last.length)) || OVER.test(sentenceAt(line, 0))) out.push('', line);
    else out[out.length - 1] += (/\w-$/.test(last) ? '' : ' ') + line;
    open = !ONE_LINE.test(line);
    quoted = quote;
  }
  // A code span that stops something by itself is a quotation. Any other one is a word of its sentence ("Do not `auto-merge`").
  return out.map(fewMarks).flatMap(inPieces).map(line => line.replace(SPAN, (all, ticks, inside) => stopsAlone(inside, own) ? ' x ' : all));
}
const seatIn = names => { const name = SEATS.find(seat => names.some(one => one.toLowerCase() === seat.toLowerCase())); return name && (VOICES.get(name.toLowerCase()) ?? 'board'); };
const seatsOf = text => text.match(SEAT) ?? [];
// The holds and withdrawals in a comment whose first line holds nothing, as [signer, word]. "passed" is [signer, commit] of the pass
// on that line, and "tagged" the signer of a verdict tag, which makes any comment a review. A hold nobody signed is the Board's, as
// everywhere here. Under a pass, a hold pinned to other commits is not about the commit that passed. It comes with them, as
// [signer, word, commits], when nothing holds here. In "prose" every sentence is heard, whatever the comment calls itself.
function heldUnder(shownLines, own, passed, ruled, tagged, asProse = false) {
  const lines = shownLines.map(line => line.replace(/(?<=\w)[\u2014\u2015](?=[a-z])/gi, ' - ').replace(/[\u2010-\u2015]/g, '-').replace(/^[#\s]+|[*`]|(?<!\w)_+|(?<!_)_+(?!\w)/g, '').replace(/\s+/g, ' ').replace(/[\s:|(]{9,}/g, ' | ').trim()).map(fewMarks).join('\n')
    // "FIX" at the end of one line and "FIRST" on the next.
    .replace(/\b(fix|do|do\s+not|don['\u2019]?t|not|no|cannot|can['\u2019]?t|request(?:ing)?|changes|combine|code) ?\n(?=(?:first|not|merge|land|approve|changes|requested|ready|approved|fail(?:ed|s)?)\b)/gi, '$1 ').split('\n').filter(line => /[a-z0-9]/i.test(line) && line.length <= 5000);
  const [first = ''] = lines, board = new RegExp('^' + BOARD, 'i'), titled = REVIEW_WORD.test(first), named = seatsOf(first).length > 0;
  const plainly = !plainRest(first.replace(LOOK, '').replace(new RegExp(ANY_HOLD, 'gi'), '')), review = titled && (named || plainly);
  const heard = Boolean(asProse || passed || tagged || review || (named && (plainly || PASS_NAMED.test(first))) || SEAT_OPENS.test(first) || /\b(?:board|chair)\b/i.test(first)), who = board.test(first) ? 'board' : seatIn(seatsOf(first)) || tagged, elsewhere = [];
  const reviewed = passed?.[1] ? [passed[1]] : passed ? commitsNamed(first) : [];
  for (const [i, line] of lines.entries()) {
    const text = ruled && !NOT_RULED.test(line) ? line.replace(EARLIER, '$1') : line;
    for (const at of liveHolds(text, own, heard, lines.length === 1, Boolean(passed), asProse)) {
      const before = text.slice(Math.max(0, at[0] - 2000), at[0]).replace(I_SAY, '').trim(), commits = pinnedTo(text, at, i ? first : '');
      if (!heard && !VERDICT_LABEL.test(before) && !(seatsOf(before).length && !plainRest(before)) && !(!i && titled)) continue;
      const hold = [passed?.[0] || who || (new RegExp(raw`^\W*(?:${ANY_SEAT})\b`, 'i').test(text) && seatIn(seatsOf(before))) || 'board', text.slice(...at).toUpperCase().replace(/[\s_-]+/g, ' ')];
      if (!reviewed.length || !commits.length || commits.some(commit => reviewed.some(full => full.startsWith(commit)))) return [hold];
      elsewhere.push([...hold, commits]);
    }
  }
  for (const line of lines) {
    const back = takesBack(line, Boolean(passed), own);
    if (!back) continue;
    // One reviewer takes back their own pass. The Board, several or nobody take back everyone's.
    const names = new Set(seatsOf(`${first} ${back}`.replace(/\bcodex\s+(?=astra\b)|(?<=\()board\b/gi, '')).map(name => name.toLowerCase()));
    return [[passed?.[0] || (names.size === 1 && seatIn([...names])) || (!names.size && tagged) || 'board', 'WITHDRAWN']];
  }
  return elsewhere;
}

// R597: a PR that still fails at the Chair gate stops until the Board Chair rules, with a vs-chair tag (issue 4736). Without one, the ruling
// is the first line of a comment, "Board Chair: ..." or "Chair Gate: ...", with a word that decides (cleared, ruling, override, proceed to
// R5), or a line that starts with chair_override=true. A quote, struck out text, and any word that stops, waits, asks or denies is no ruling.
const CHAIR = /^[^\w>]*(?:Board Chair|(?:Board )?Chair Gate)(?: ?\([^)]*\))? ?:(.*)$/i, CHAIR_OPENS = /^\ufeff?(?:#{1,6} )?[*_]*(?:<b>)?(?:Board|Chair)\b/i;
const OVERRIDE = /^(?:<!-- )?chair_override=true\b/;
const RULED = /\b(?:clear(?:s|ed)|clear(?= ?(?:$|[.,;!(]))|overrid(?:e|es|den)|rul(?:ing|ed)|lift(?:s|ed)|approve[sd]?|(?:proceed|continue)s? (?:to|with) (?:R ?\d+|round))\b/i;
const DENIED = ['\\?', "\\b(?:no|not|never|without|cannot|cant|dont|wont|\\w+n['\\u2019]t)\\W+(?:\\w+\\W+){0,2}(?:clear|overrid|rul(?:ing|ed)|lift|approv|proceed|continu|invariant|fuzz|split)",
  '\\b(?:will|would|might|to be|before)\\W+(?:\\w+\\W+){0,3}(?:clear|rul(?:ing|ed)|lift|approv|proceed|continu)'].join('|');
const NOT_RULED = new RegExp(DENIED + '|\\b(?:stop|wait|paus|await|request|draft|requir)\\w*|\\b(?:pending|until|unless|if|once|later|soon|tomorrow|to follow|still|yet|needs?|needed|missing|lacks?|lacking|' +
  'conditional(?:ly)?|provisional(?:ly)?|tentative(?:ly)?|provided|assuming|subject to|for now|in principle|tb[cd]|only (?:when|after|with))\\b', 'i');
// Issue 4736: line 1 over a vs-chair clear (RULEBOOK 2.10): the ruling and nothing else, at most with its round. There is no room on it for a
// condition, whatever its words are. The reason goes below it.
const CLEARED = /^(?:#{1,6} )?[*_]{0,3}(?:Board Chair|(?:Board )?Chair Gate)[*_]{0,3}:[*_]{0,3} ?[*_]{0,3}cleared(?: for R[0-9]{1,2}| \(R[0-9]{1,2}\))?[*_]{0,3}\.?[*_]{0,3}[ \t]*$/i;
// Without a tag the Chair wrote "Chair Gate: cleared (R5 what it was about). Invariant: ... Fuzzer: ...". That one sentence describes the code,
// so "FX atlas request" and "unless it is cached" ask for nothing there. Only the finds in FOUND are let through in the brackets, and only those
// in IN_CODE in the invariant. Every other word counts as anywhere else on the line, however long the sentence is: "WAIT for the rerun."
const DESCRIBED = /^[^\w>]*(?:Board Chair|(?:Board )?Chair Gate)( ?\([^)]*\))? ?: ?cleared(?: for R ?\d{1,2})? ?(\(R ?\d{1,2}\b(?:[^()]|\([^()]*\))*\))?\.?(?: (Invariant: .*))?$/i;
const ASKS_FOR = new RegExp(DENIED + '|\\b(?:wait\\w*|await\\w*|pending|until|unless|once|after|before|if|when|needs?|needed|requir\\w*|request\\w*|stop\\w*|paus\\w*|draft\\w*|missing|lacks?|lacking|still|yet)\\b[^.;]{0,60}\\b(?:Ryan|Board|Chair|CI|green|checks?|tests?|suites?|lints?|builds?|results?|review\\w*|merg\\w*|approv\\w*|sign-?off|Artoo|Neon|Opus|Astra|Codex|Claude|Gemini|fuzz\\w*|ruling|clear\\w*|PR)\\b|\\bconditional(?:ly)? (?:on|upon)\\b|\\bsubject to\\b', 'i');
const FOUND = /\bstop[ -]clauses?\b|\b[a-z]+-wait\b/gi;
const IN_CODE = /\batlas requests?\b|\bunless (?:it|the resource) is (?:already )?cached\b|\buntil swap\b/gi;
// A name from the code, such as R._end_hold, is no word. "_pending_" and "__HOLD__" are words in italics and bold.
const unnamed = line => line.replace(/[\w./]+/g, name => /[a-z0-9.]_+[a-z0-9]/i.test(name) && !/^_.*_[./]*$/.test(name) ? 'x' : name);
function described(raw) {
  const [all, seat = '', label = '', text = ''] = raw.length <= 5000 && DESCRIBED.exec(plain(unnamed(raw)).trimEnd()) || [];
  if (!all) return false;
  const [invariant, ...more] = text.split(/(?<=[.!?]) (?=[A-Z])/), read = part => calm(part, fix => fix);
  const rest = [seat, label.replace(FOUND, ' '), invariant.replace(IN_CODE, ' '), ...more].join(' ');
  return [seat, label, invariant].every(part => !HOLD.test(read(part)) && !ASKS_FOR.test(part)) && !NOT_RULED.test(rest) && more.every(part => /^Fuzzer: /.test(part) && !HOLD.test(part));
}
// A ruling may speak about earlier FIX FIRST rounds, and an invariant that holds is no hold. "Invariant: hold for the rerun" is an order.
const calm = (line, fixes = ' ') => line.replace(/\bFIX(?:ES)?[ -]?FIRST\b/gi, fixes).replace(/\b[Ii]nvariants?\b(?:(?!\b[Ii]nvariant)[^.,;])*? holds?\b/g,
  said => /^\w+ ?: ?(?:please )?(?:hold|wait|pending|pause|stop)\b/i.test(said) ? said : ' invariant ');
// The line of a ruling without the FIX FIRST it settles. Everything else in it is still read: "cleared for R5, but please delay the merge."
// holds (R6 on PR 4629), and so does "cleared, but FIX FIRST." Its code marks stay, because an example in them stops nothing.
const settled = line => calm(line.replace(/[_*]|<\/?[a-z]{1,6}>/gi, ' ').replace(/\s+/g, ' '), (all, at, text) =>
  /(?:\b(?:but|so|please)|[,.;!>-](?:\W*and)?)\W*$/i.test(text.slice(Math.max(0, at - 9), at)) && /^\W*(?:$|[.;!])/.test(text.slice(at + all.length, at + all.length + 9)) ? all : ' ');
function chairRules(lines, first) {
  const raw = lines[first] ?? '', top = plain(raw), said = CHAIR.exec(top)?.[1] ?? '', over = lines.findIndex(line => OVERRIDE.test(line));
  if (raw.length > 5000 || STRUCK.test(raw) || /(?:^|:)\W*FIX[ -]?FIRST/i.test(said)) return false;   // and nobody writes a ruling that long
  if (!first && CHAIR_OPENS.test(raw) && described(raw)) return true;
  if (HOLD.test(calm(top)) || NOT_RULED.test(calm(top))) return false;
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
const FAILED_AT = /\bFIX(?:ES)?[ -]?FIRST\W{0,3}(?:(?:at|on|for) \W?)?(?:(?:head|commit) \W?)?([a-f0-9]{40})\b/i;
// The commit that a comment gives its verdict on, for the Chair gate. A plain FIX FIRST names it, whatever tag stands below: a tag that names
// another one, or that its first line has made void, moves no stop (Astra on 4757). Then a tag that counts, then a "Head:" line, then the
// text where it names just one. Nothing hidden names a commit. With none, only a ruling on the head will do.
function commitOf(lines, failed, tag) {
  const shown = lines.map(line => line.replace(/<!--[^\n]*?(?:-->|$)/g, ' ')), one = text => { const all = new Set(judged(plain(text)).filter(id => id.length === 40)); return all.size === 1 ? [...all][0] : undefined; };
  const line = failed === undefined ? '' : shown[failed];
  return FAILED_AT.exec(plain(line))?.[1].toLowerCase() ?? one(line) ?? tag?.sha ?? shown.map(text => HEAD_LINE.exec(text)?.[1].toLowerCase()).find(Boolean) ?? one(shown.join('\n'));
}
const roundIn = text => Math.max(0, ...[...text.matchAll(new RegExp(`\\b${ROUND}`, 'gi'))].map(([round]) => Number(/\d+/.exec(round))));
// The highest round that ended in FIX FIRST, and whether the newest FIX FIRST still waits for a ruling. Oldest first, a verdict with a
// number sets the round. A FIX FIRST without one, as this helper posts it, is the next round, or the same one on a commit already seen.
// Issue 4736: the gate stands at round 3, where the Chair splits the PR first. The name is from when it stood at round 4. "heads" is the commit
// that is asked about, or more than one where they are proved to be the same change.
const CHAIR_ROUND = 3;
// What still stands of a PR's stops, oldest first: the last failed round, and the Chair's own vs-chair hold, which stops a PR in any round. Each
// has its round and commit. A vs-chair clear lifts one only from that round on, and only when it names that commit or the head. So a clear of
// an older round, or of a commit that the PR has left behind, lifts nothing. A ruling in words lifts the failed round, and never the hold.
function stands(said, heads) {
  let failed = null, open = false, held = null;
  for (const { stops, chair, turn, sha } of inOrder(said)) {
    const lifts = had => had && turn >= had.turn && (sha === had.sha || heads.includes(sha));
    if (stops && chair) held = { turn: Math.max(turn, held?.turn ?? 0), sha };
    else if (stops) { open = true; if (turn >= (failed?.turn ?? 0)) failed = { turn, sha }; }
    else if (!chair) open = false;
    else { if (lifts(held)) held = null; if (lifts(failed)) open = false; }
  }
  return { failed: open ? failed : null, held };
}
const chairSaid = (post, { verdict, round, sha }) => ({ at: saidAt(post, verdict === 'HOLD'), stops: verdict === 'HOLD', chair: true, turn: round, sha });
// "held" is true for a vs-chair hold and "failing" for a failed round at the gate. "asks" is the round and the commit for the tag that lifts
// both, with no commit where only the head will do.
function round4ChairGate(comments, reviews = [], heads = []) {
  const seen = new Map(), said = [];
  let now = 0, round = 0;
  for (const post of timeline(comments, reviews)) {
    const { body } = post, { lines, tag, first, said: tags, alone, chaired } = opening(body), top = plain(lines[first] ?? ''), chair = !alone && CHAIR.test(top);
    const find = verdict => chair ? undefined : lines.slice(0, first + 1).map((line, i) => [verdict.exec(plain(line))?.[0], i]).find(([word]) => word);
    const failed = find(FAILED), fails = failed || tag?.verdict === 'FIX FIRST', [word] = failed ?? find(PASSED) ?? [];
    for (const tag of tags) if (tag.signer === 'chair') said.push(chairSaid(post, tag));
    const numbered = Math.max(roundIn(word ?? ''), tag?.round ?? 0), head = commitOf(lines, failed?.[1], tags.includes(tag) ? tag : null);
    let its = 0;
    if (fails || numbered) {
      its = numbered || (seen.get(head) ?? now + 1);
      if (head) seen.set(head, Math.max(its, seen.get(head) ?? 0));
      now = Math.max(now, its);
      if (fails) round = Math.max(round, its);
    }
    // A ruling the Chair takes back, or a Chair hold after it, closes the gate again. Beside a vs-chair tag that says nothing, the words of a
    // ruling name no round and no commit, so they clear nothing either.
    const ruled = !alone && chairRules(lines, first), stops = Boolean(fails || (chair && !ruled && HOLD.test(calm(top))));
    if (stops || (ruled && !chaired)) said.push({ at: saidAt(post, stops), stops, turn: its, sha: head ?? post.commit_id });
  }
  const { failed, held } = stands(said, [heads].flat()), failing = Boolean(failed) && round >= CHAIR_ROUND, left = [held, failing && failed].filter(Boolean);
  return { round, blocked: left.length > 0, held: Boolean(held), failing, asks: { round: Math.max(1, ...left.map(({ turn }) => turn)), sha: left.every(({ sha }) => sha === left[0].sha) ? left[0]?.sha : undefined } };
}

// Issue 4736: who looks at a PR next, for pr_preflight.js. From round 2 only the seats that block look at the fixes. A seat that passed looks
// once more at the final head, when no block is left (R597, RULEBOOK 2.10). "seats" is null in round 1, where the review tier decides.
function dispatchSeats({ comments, reviews = [], sha, ref = '', pr }) {
  const posts = timeline(comments, reviews), own = ownNumbers(pr, ref), latest = verdictsAt(posts, undefined, own, [sha]), here = verdictsAt(posts, sha, own);
  const holds = new Map([...looseAt(posts, [sha], own), ...here, ...latest].filter(([, word]) => word !== 'CODE PASS')), families = new Set(FAMILIES.values());
  let authors = new Set();
  try { authors = authorFamilies(ref, []); } catch { /* the branch does not say who built it, so nobody is left out */ }
  const reviewer = name => families.has(name) && !authors.has(name), blocking = [...holds.keys()].filter(reviewer).sort();
  const others = [...holds].filter(([name]) => !reviewer(name)).map(([name, word]) => `${name} ${word}`).join(' and '), also = others && ` Also held by ${others}, and only its own word lifts that.`;
  const passed = [...new Set([...latest, ...here].filter(([name, word]) => word === 'CODE PASS' && reviewer(name) && !holds.has(name)).map(([name]) => name))].sort(), older = passed.filter(name => here.get(name) !== 'CODE PASS');
  const { round, held } = round4ChairGate(comments, reviews, sha);
  if (held) return { seats: [], why: 'Nobody looks again until the Board Chair lifts the hold (R597).' + also };
  if (blocking.length) return { seats: blocking, why: `R${round + 1}: only a seat that blocks looks at the fixes.${passed.length ? ` Do not send ${passed.join(' or ')} again before that block is cleared.` : ''}${also}` };
  if (others) return { seats: [], why: `Held by ${others}, and only its own word lifts that.` };
  if (older.length) return { seats: older, why: 'No block is left. A seat that passed an older commit looks once more at this head, unless rebase_equiv.js proves a pure rebase (R594).' };
  if (passed.length) return { seats: [], why: `Passed at this head by ${passed.join(' and ')}.${passed.length < 2 ? ' That is enough for one-seat work. Any other PR still needs a second model family.' : ''}` };
  return { seats: null, why: 'R1: send every seat its review tier asks for (tools/ci/review_tier.js reads it from the diff), none from the model family that built it.' };
}

// What the owner's account said on a PR, by the time it was posted: its comments and its submitted GitHub reviews (issue 4609).
const when = post => post.created_at ?? post.submitted_at ?? '';
const timeline = (comments, reviews = []) => [...comments, ...reviews.filter(({ state }) => !['PENDING', 'DISMISSED'].includes(state))]
  .filter(post => post.user?.login === 'rcbailey12').sort((a, b) => when(a) < when(b) ? -1 : Number(when(a) > when(b)));
// A word that stops a PR counts from the last edit of its post, and one that lets it through from when that was posted. So a hold
// edited into an old comment is newer than a pass given since, and a small edit to an old pass lifts no hold. GitHub gives no edit
// time for a review. In the same second the word that stops comes last. Posts without a time keep their order.
const saidAt = (post, stops) => stops && post.updated_at > when(post) ? post.updated_at : when(post);
const inOrder = said => said.sort((a, b) => a.at < b.at ? -1 : a.at > b.at ? 1 : a.at ? a.stops - b.stops : 0);
// The Board's own request for changes, and the approval by hand that lifts it, are approvalHeld's to judge.
const LIFTS = /\b(?:lift|clear|releas|remov|withdr|drop)\w*\b[^.;:]{0,40}\b(?:hold|veto|block|request|FIX FIRST)\b/i;
const formal = (state, line) => state === 'CHANGES_REQUESTED' || (state === 'APPROVED' && LIFTS.test(line));
// A merge order or a receipt from this helper. The notes under it are about other people's verdicts.
const ORDER = new RegExp(`^(?:${[...REVIEWERS.values()].join('|')}) \\(review\\): (?:MERGE|APPROVE|${CARRY}) at [a-f0-9]{40}\\s*$`);

// The newest verdict from each signer, out of the passes and holds that count. "own" are the numbers of this pull request and its issue.
function newest(comments, passCounts, holdCounts, own, heads) {
  const heard = [], chairs = [];
  for (const post of comments) {
    const { user, body, state, commit_id: on } = post, hear = (signer, verdict) => { const stops = verdict !== 'CODE PASS'; heard.push({ signer, verdict, stops, at: saidAt(post, stops) }); };
    if (user?.login !== 'rcbailey12') continue;
    // Under lines that show no words, such as a code fence with its language, a tag or a comment, a hold still holds and a pass is an
    // example. A hold in such a line holds too.
    const { lines, tag, first, said: tags, alone } = opening(body), long = tooLong(lines), top = plain(lines[first] ?? '');
    for (const said of tags) {
      const { signer, verdict, sha, all } = said;
      if (signer === 'chair') chairs.push(chairSaid(post, said));
      else if (verdict === 'CODE PASS' ? passCounts(on && on !== sha ? null : sha) : verdict !== 'PASS' && holdCounts({ ids: [sha, on].filter(Boolean), loose: Boolean(all) })) hear(signer, verdict);
    }
    if (alone) continue;
    // A Chair ruling on the Chair gate is no Board hold. Anything else the Chair says there is one.
    const chair = CHAIR.test(top), ruled = chair && chairRules(lines, first), more = lines.slice(first + 1).find(line => /\w/.test(line));
    let verdicts = ruled || advisoryNote(lines[first] ?? '') ? [] : lines.slice(0, first + 1).flatMap(line => verdictsIn(line, !first, more));
    if (chair && !ruled && !verdicts.length) verdicts.push(['board', 'UNCLEAR VERDICT']);
    let elsewhere = [];
    // A pass counts on the commit its text pins, and a review only on the commit GitHub took it on. A hold counts on both.
    const pin = long ? null : pinnedSha(tag ? [...lines, tag.line] : lines), at = held => holdCounts({ ...held, ids: on ? [...held.ids, on] : held.ids });
    if (verdicts.every(([, said]) => said === 'CODE PASS') && !(verdicts.length && first) && !ORDER.test(lines[first] ?? '')) {
      // A hold in either reading counts. The language of a fence above the first words is not one of them.
      const text = lines.map((line, i) => i < first && FENCE.test(line) ? line.replace(/[^`~]/g, '') : i !== first ? line : ruled ? settled(line) : ownWords(line, more)).join('\n');
      const under = [visible(text), ...(/[<&]/.test(text) ? [visible(text, ' ')] : [])].flatMap(shown => {
        const top = shown.findIndex(line => /[a-z0-9]/i.test(line)) + 1, ours = own.map(String);
        // The line of a pass stands by itself. Any other first line can run on.
        const paragraphs = prose(verdicts.length ? [...shown.slice(0, top), '', ...shown.slice(top)] : shown, ours);
        return [unwrapped(shown, ours), paragraphs].map(lines => heldUnder(lines, ours, verdicts.length ? [verdicts[0][0], pin] : null, ruled, tag?.signer, lines === paragraphs));
      }), here = under.find(([hold]) => hold && !hold[2]);
      if (here) verdicts = here;
      else elsewhere = under.flat();
    }
    if (formal(state, top)) verdicts = verdicts.filter(([signer, said]) => signer !== 'board' || said === 'CODE PASS');
    // A pass tag that its first line made void lifts nothing, and a hold over one is on the commit that it names too.
    const named = tag && !tags.includes(tag) ? [...lines, tag.line] : lines;
    for (const [signer, said] of verdicts) {
      const verdict = first && said === 'CODE PASS' ? 'UNCLEAR CODE PASS' : said;
      if (verdict === 'CODE PASS' ? passCounts(on && on !== pin ? null : pin) : at(long ? { ids: [], loose: true } : heldAt(named, first))) hear(signer, verdict);
    }
    for (const [signer, word, ids] of elsewhere) if (holdCounts({ ids, elsewhere: true })) hear(signer, word);
  }
  // The Chair clears no code. Its tag holds every head, and only its clear takes that back.
  const words = new Map(inOrder(heard).map(({ signer, verdict }) => [signer, verdict]));
  return stands(chairs, heads).held ? words.set('chair', 'HOLD') : words;
}
// On this exact commit, or (with no sha) on any. A pass that pins no commit proves nothing, so it lifts no hold either. A hold on
// another commit under a pass is no newer word than that pass, so it only counts where its own commit is asked for.
// "heads" are the commits that a vs-chair clear may name beside the one of the hold.
const verdictsAt = (comments, sha, own = [], heads = [sha]) => sha ? newest(comments, pinned => pinned === sha, held => held.ids.some(id => sha.startsWith(id)), own, heads) :
  newest(comments, pinned => pinned, held => !held.elsewhere, own, heads);
// A loose hold is on the whole PR. Only a pass on one of these commits lifts it, not one somewhere else.
const looseAt = (comments, shas, own = []) => newest(comments, pinned => shas.includes(pinned), held => held.loose, own, shas);

// R594: a rebase that changed nothing but its base keeps the two CODE PASS verdicts of the commit they were given on.
// The receipt only says what to prove. The proof is run again here, on this PC's own Git objects.
function checkReceipt(receipt, sha) {
  if (receipt?.tool !== 'rebase_equiv' || receipt.version !== equiv.VERSION || receipt.status !== 'EQUIVALENT' ||
      ![receipt.old, receipt.new, receipt.base].every(id => typeof id === 'string' && /^[a-f0-9]{40}$/.test(id))) {
    throw new Error('The carry-forward receipt is not an EQUIVALENT rebase_equiv.js result. This head needs a new blind review.');
  }
  if (receipt.new !== sha || receipt.old === sha) throw new Error('The carry-forward receipt is for another head. Nothing was posted.');
}

function checkCarry({ receipt, sha, pr, ref, authors, api, compare }) {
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
  const passed = checkPasses({ receipt, sha, pr, ref, authors, api });
  return `Carry-forward (R594): CODE PASS from ${passed.join(' and ')} at ${receipt.old} holds at ${sha}. ` +
    `rebase_equiv.js ran again: the new head is main at ${receipt.base} with the reviewed files unchanged.`;
}

// The numbers that mean this PR in a comment: its own and its issue's.
const ownNumbers = (pr, ref) => [String(pr), ...[...String(ref).matchAll(/issue-(\d+)/g)].map(([, issue]) => issue)];
// The families whose passes count at the receipt's old commit. Throws when anyone holds the PR or there are fewer than it needs.
function checkPasses({ receipt, sha, pr, ref, authors, api, need = 2, what = 'Carry-forward' }) {
  const all = route => api(`repos/${REPO}/${route}`, ['--paginate', '--slurp']).flat();
  // A reviewer can answer in either place, so the newest word is only known with both.
  const posts = timeline(all(`issues/${pr}/comments`), all(`pulls/${pr}/reviews`));
  const own = ownNumbers(pr, ref), heads = [receipt.old, sha], before = verdictsAt(posts, receipt.old, own, heads);
  // Nobody reviews their own work: a pass from a family that built the branch does not count. Neither does the Board seat's.
  const families = new Set(FAMILIES.values());
  const passed = [...before].filter(([signer, verdict]) => verdict === 'CODE PASS' && families.has(signer) && !authors.has(signer))
    .map(([signer]) => signer).sort();
  // Any other word is a hold, at the old commit, at this one, with no commit, or as a signer's newest word on a commit in between.
  const held = [...before, ...verdictsAt(posts, sha, own, heads), ...looseAt(posts, heads, own), ...verdictsAt(posts, undefined, own, heads)].filter(([, verdict]) => verdict !== 'CODE PASS');
  if (held.length) throw new Error('A review still holds this PR: ' + [...new Set(held.map(hold => hold.join(' ')))].join(', '));
  if (passed.length < need) {
    throw new Error(`${what} needs CODE PASS from ${need === 1 ? 'one non-author model family' : 'two non-author model families'} on this PR at ${receipt.old}. Found: ${passed.join(', ') || 'none'}.`);
  }
  return passed;
}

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
const fullSweep = runs => runs.find(r => (r.status === 'completed' || r.run_attempt > 1) &&
  (r.event === 'schedule' || (r.event === 'workflow_dispatch' && r.conclusion !== 'cancelled')));
function sweepProblem(runs) {
  const sweep = fullSweep(runs);
  return !sweep || sweep.conclusion === 'success' ? '' : `main is red in its newest full sweep (${sweep.event}, ` +
    `${sweep.conclusion || sweep.status} at ${sweep.head_sha}, run ${sweep.id}), and only a newer green full sweep clears it`;
}

// The main checks runs, newest first. 100 is about three days of merges, so the last nightly is among them.
const mainPage = api => api(`repos/${REPO}/actions/workflows/main_checks.yml/runs?branch=main&per_page=100`).workflow_runs || [];
const mainRuns = api => mainPage(api).filter(r => r.head_branch === 'main' && r.conclusion !== 'skipped');

// The newest of these runs, and why they do not prove main green ('' when they do). A waiting or cancelled run proves nothing, and
// an older green run does not stand in for it.
function runsProblem(runs) {
  // A green nightly proves main like any other run. sweepProblem judges the rest of them.
  const newest = runs.find(r => r.event !== 'schedule' || r.conclusion === 'success');
  if (!newest) return { problem: 'no main checks run was found' };
  const named = `at ${newest.head_sha}, run ${newest.id}`;
  return { newest, named, problem: newest.status !== 'completed' ? `the newest main checks run has not finished (${newest.status} ${named})`
    : newest.conclusion === 'cancelled' ? `the newest main checks run was cancelled (${named})`
      : newest.conclusion !== 'success' ? `main is red (${newest.conclusion} ${named})` : sweepProblem(runs) };
}

// Issue 4609: the newest 100 runs, every other one that has not finished, and the newest full sweeps, however far down these stand. A rerun
// keeps its old place in the list, so each status and each kind of sweep is asked for by itself: the statuses in the order a run goes
// through them, then the sweeps, and the newest runs last. GitHub answers a status it does not know with an empty list, and for a moment
// it can count a run that it does not list yet. Then this asks again.
const ACTIVE = ['requested', 'waiting', 'pending', 'queued', 'in_progress'];
// One run can stand in several of these lists, and a list can be older than one read before it. So the highest attempt counts, whichever
// list shows it. Rows of one attempt that do not agree on how it ended are kept as "said", and then nothing about that run is settled.
const attempt = run => run.run_attempt ?? 1, ending = run => run.status === 'completed' ? run.conclusion ?? 'completed' : 'not finished';
function addRow(found, run) {
  const had = found.get(run.id);
  if (!had || attempt(run) > attempt(had)) found.set(run.id, run);
  if (!had || attempt(run) !== attempt(had)) return;
  const said = new Set([...had.said ?? [ending(had)], ending(run)]);
  // It can leave the queue between two lists. stillOpen passes over a first try that is stuck there, so the other word counts.
  found.set(run.id, said.size > 1 ? { ...had, said } : had.status === 'queued' ? run : had);
}
function unsettled(runs) {
  const run = runs.find(r => r.said);
  return run ? `GitHub lists one main checks run as ${[...run.said].join(' and as ')} (${run.event}, attempt ${attempt(run)} at ${run.head_sha}, run ${run.id}), so nothing is settled yet` : '';
}
function openAndNewest(api, wait) {
  const found = new Map();
  const ask = (query, what, flags, most) => {
    for (let tries = 1; ; tries++) {
      const pages = [api(`repos/${REPO}/actions/workflows/main_checks.yml/runs?branch=main&${query}&per_page=100`, flags)].flat();
      if (!pages.length || !pages.every(page => Array.isArray(page?.workflow_runs) && Number.isInteger(page.total_count))) throw new Error(`GitHub gave no list of the ${what} main checks runs`);
      const rows = pages.flatMap(page => page.workflow_runs), listed = new Set(rows.map(run => run.id)), count = Math.max(...pages.map(page => page.total_count));
      for (const run of rows) addRow(found, run);
      if (listed.size >= Math.min(count, most)) return;
      if (tries === 5) throw new Error(`GitHub counts ${count} ${what} main checks runs and lists ${listed.size}, so one could hide`);
      wait();
    }
  };
  for (const status of ACTIVE) ask(`status=${status}`, status, ['--paginate', '--slurp'], Infinity);
  for (const event of ['schedule', 'workflow_dispatch']) ask(`event=${event}`, event, [], 100);
  const newest = mainPage(api);
  for (const run of newest) addRow(found, run);
  const ids = new Set(newest.map(run => run.id)), older = [...found.keys()].filter(id => !ids.has(id)).sort((a, b) => b - a);
  return [...ids, ...older].map(id => found.get(id)).filter(r => r.head_branch === 'main' && (r.said || r.conclusion !== 'skipped'));
}
// Why the newest full sweep among these does not prove main green. A batch needs one that does, and a single merge only no red one.
function sweepUnproved(runs) {
  const swept = [...runs].sort((a, b) => b.id - a.id);
  return fullSweep(swept) ? sweepProblem(swept) : 'no finished full sweep of main was found, nightly or manual, so nothing proves all of it green';
}
// A run that still waits or runs, however old it is: a rerun of an old one hides a result. A nightly on its first try is passed over, as
// above. So is a first try that still stands in the queue a day after it came there: it will never start. One has stood there since
// December 7 (run 47899527591), and with it no batch could ever land.
const DAY = 24 * 60 * 60 * 1000;
function stillOpen(runs) {
  const newest = Math.max(...runs.map(r => Date.parse(r.created_at)).filter(Number.isFinite)), stuck = r => r.status === 'queued' && newest - Date.parse(r.created_at) > DAY;
  const open = runs.find(r => r.status !== 'completed' && !(r.run_attempt === 1 && (r.event === 'schedule' || stuck(r))));
  return open ? `a main checks run has not finished (${open.status} at ${open.head_sha}, run ${open.id})` : '';
}

// The current main commit, and why it is not proved green ('' when it is).
function mainChecks(api) {
  const tip = mainTip(api), { newest, named, problem } = runsProblem(mainRuns(api));
  if (problem || newest.head_sha === tip) return { tip, problem };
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
// Who this helper posts as. Without that name nobody can say if a PR is an own one, so nothing is posted.
const isLogin = login => typeof login === 'string' && login !== '';
function viewerLogin(api) {
  const { login } = api('user');
  if (!isLogin(login)) throw new Error('GitHub did not say which account is signed in, so an own PR cannot be told from another one. Nothing was posted.');
  return login;
}
const eligible = info => !info.draft && info.base?.ref === 'main' && info.head?.repo?.full_name === REPO;

const postVerdict = (args, run = gh, compare = equiv.compare) => decide(args, run, compare);

// "batch" comes only from postBatch: the main state it proved, and the check of this PR and of main to run again before each write. It
// gets the tag of the approval back.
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
      checkPasses({ receipt, sha, pr, ref: info.head.ref, authors: authorFamilies(info.head.ref, authorFamily), api });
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
  // cannot merge a PR before the required review tier (RULEBOOK 2.10) completes.
  // Keep the reviewer's exact verdict in the first line for the waiting-work list.
  // CARRY FORWARD (R594) records that earlier CODE PASS verdicts hold after a pure rebase. It is a comment too.
  if (carries) {
    const authors = authorFamilies(info.head.ref, authorFamily);
    if (hostedChecks(api, sha, info.head.ref) !== 'green') throw new Error('Carry-forward waits for green All checks at the new head. Nothing was posted.');
    body += '\n\n' + checkCarry({ receipt, sha, pr, ref: info.head.ref, authors, api, compare });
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

  // Issue 4736: GitHub refuses an approval of one's own PR with a 422, and every seat here posts from one account. So the order goes on an
  // own PR as a review that only comments, and an approval stays for everybody else's. Both logins have to be there: two that are missing are not the same one.
  const author = before.user?.login, own = isLogin(author) && author === (batch ? batch.viewer : viewerLogin(api));
  const [event, state, what] = own ? ['COMMENT', 'COMMENTED', 'receipt'] : ['APPROVE', 'APPROVED', 'approval'], What = own ? 'Receipt' : 'Approval';
  // This tag finds the approval of this run again when GitHub stored it but the answer got lost.
  const tag = `<!-- review_verdict run ${randomUUID()} -->`;
  let approval;
  if (batch) batch.tag = tag;
  // A live approval counts for GitHub, over the Board's own request for changes from this account. If the merge stops here, take it back.
  function takeBack() {
    // GitHub dismisses no comment, and there is nothing to dismiss: a receipt approves nothing.
    if (own) return 'The receipt is only a comment, so it approves nothing.';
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
    throw new Error(`${What} posted, but this PR may no longer merge. Auto-merge was not requested. ${takeBack()} Reason: ${reason.replace(' Nothing was posted.', '')}`);
  }
  try { approval = post(`${pull}/reviews`, { event, commit_id: sha, body: `${body}\n\n${tag}` }); }
  catch (error) { throw new Error(`The ${what} request failed: ${error.message}. Auto-merge was not requested. ${takeBack()}`); }
  if (approval?.state !== state || approval.commit_id !== sha) stop('GitHub did not confirm it at the reviewed commit.');
  // How the PR stood at the last read before the merge request.
  let last;
  try {
    const after = api(pull);
    if (after.merged && after.head?.sha === sha) return `${own ? 'Receipt posted' : 'Approved'} and already merged at the reviewed commit.`;
    last = recheck();
  } catch (error) { stop(error.message); }
  const done = `${own ? 'Receipt posted on an own PR' : 'Approved'} at ${sha}. ${green ? 'All checks green.' : 'All checks not green; GitHub enforces the required check.'}`;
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
    throw new Error(`${What} posted at ${sha}, but squash auto-merge failed: ${error.message}. ${now ? 'GitHub shows no merge and no new squash auto-merge.' : 'The PR could not be read again.'} ${takeBack()}`);
  }
}

// Everything R598 asks of one PR in a batch but its files and preflight, read fresh each time. Throws at the first thing missing.
function batchReady({ pr, sha, tierFor, authorFamily, api, wait }) {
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
  const { held } = round4ChairGate(all(`issues/${pr}/comments`), reviews, sha);
  if (held) throw new Error('the Board Chair holds it with a vs-chair tag (R597)');
  const { level, seats } = tierFor(info.head.ref), passed = checkPasses({ receipt: { old: sha }, sha, pr, ref: info.head.ref, authors: authorFamilies(info.head.ref, authorFamily), api, need: seats, what: `Tier ${level}` });
  if (level === 2 && !passed.some(name => ['claude', 'codex'].includes(name))) throw new Error(`Tier 2 needs Opus or Astra as one of its two reviewers (RULEBOOK 2.10). Found: ${passed.join(', ')}`);
  return { info, passed };
}

// Every path a PR touches. A rename touches two.
function changedFiles(api, pr, count) {
  const files = api(`repos/${REPO}/pulls/${pr}/files?per_page=100`, ['--paginate', '--slurp']).flat();
  // GitHub stops listing at 3000 files.
  if (!files.length || files.length !== count) throw new Error(`GitHub listed ${files.length} of its ${count} changed files, so an overlap could hide`);
  return new Set(files.flatMap(f => f.previous_filename === undefined ? [f.filename] : [f.filename, f.previous_filename]));
}

// R598: ready PRs that share no file land on one green main run. Nothing is written until every PR and main have passed.
// Issue 4736: a batch is up to 3 PRs, or up to 6 when none of them is tier 2. review_tier.js reads the tier from the diff, and with it how many
// passes the PR needs (RULEBOOK 2.10, R602). A tier named on the command line can only raise that.
const pause = () => Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 3000);
function postBatch({ prs, signoff, notes, tier0 = [], tier1 = [], tier2 = [], maxTier = 2, authorFamily = [], checkOnly = false }, run = gh, { preflight = runPreflight, tier = reviewTier, wait = pause } = {}) {
  if (prs.length < 2 || prs.length > BATCH_MAX) throw new Error(`A batch is 2 to ${BATCH_MAX} PRs (R598), not ${prs.length}. Nothing was posted.`);
  if (!prs.every(({ pr, sha }) => /^[1-9]\d*$/.test(pr) && /^[a-f0-9]{40}$/.test(sha))) throw new Error('Every PR in a batch needs its number and full reviewed SHA, as PR@SHA. Nothing was posted.');
  const names = prs.map(({ pr }) => pr), twice = names.find((pr, i) => names.indexOf(pr) !== i), named = new Map();
  if (twice) throw new Error(`PR ${twice} is in the batch twice. Nothing was posted.`);
  if (![0, 1, 2].includes(maxTier)) throw new Error('--max-tier is 0, 1 or 2. Nothing was posted.');
  for (const [level, list] of [tier0, tier1, tier2].entries()) for (const pr of list) {
    if (!names.includes(pr)) throw new Error(`PR ${pr} is named tier ${level} but is not in the batch. Nothing was posted.`);
    if ((named.get(pr) ?? level) !== level) throw new Error(`PR ${pr} is named tier ${named.get(pr)} and tier ${level}. Nothing was posted.`);
    named.set(pr, level);
  }
  if (signoff !== 'no-ryan-signoff') throw new Error('A batch only takes PRs with no-ryan-signoff. Nothing was posted.');
  const api = (route, flags = []) => JSON.parse(run(['api', '--hostname', 'github.com', route, ...flags]));
  const problems = [], touched = new Map(), passes = new Map(), bases = new Map(), tiers = new Map();
  // The tier of a PR, read once: its head is pinned. Without a base from its preflight the diff cannot be read, and that is tier 2.
  const tierFor = (pr, sha, ref) => {
    if (tiers.has(pr)) return tiers.get(pr);
    const issue = /issue-(\d+)/.exec(ref)?.[1], found = tier({ base: bases.get(pr), head: sha, issue });
    // An answer that names no tier of the table is tier 2.
    const read = typeof found?.tier === 'string' && Object.hasOwn(TIERS, found.tier) ? found : { tier: '2', reasons: [`review_tier.js gave no tier it knows: ${found?.tier}`] }, own = Number(read.tier[0]), level = Math.max(own, named.get(pr) ?? 0), raised = level > own;
    const says = `its diff is tier ${read.tier} (${read.reasons?.[0] ?? 'no reason given'})`;
    if (named.get(pr) < own) throw new Error(`it is named tier ${named.get(pr)}, and ${says}`);
    if (level > maxTier) throw new Error(`--max-tier is ${maxTier}, and ${raised ? 'it is named tier ' + level : says}`);
    const known = { level, seats: Math.max(TIERS[raised ? level : read.tier].seats, read.seats ?? 0), says: raised ? 'it is named tier ' + level : says };
    if (bases.has(pr)) tiers.set(pr, known);
    return known;
  };
  const ready = ({ pr, sha }) => batchReady({ pr, sha, tierFor: ref => tierFor(pr, sha, ref), authorFamily, api, wait });
  // One run shows every problem.
  const attempt = (name, test) => { try { test(); } catch (error) { problems.push(`${name}: ${error.message.replace(' Nothing was posted.', '')}`); } };
  for (const { pr, sha } of prs) {
    // First, because it fetches the commits that the tier is read from.
    attempt(`PR ${pr} preflight`, () => {
      const { ok, rows, base } = preflight({ pr, sha }, { gh: run });
      if (ok || base) bases.set(pr, base);
      if (!ok) throw new Error(rows.filter(r => !r.ok).map(r => `${r.name}: ${r.detail}`).join('; '));
    });
    attempt(`PR ${pr}`, () => {
      const { info, passed } = ready({ pr, sha });
      passes.set(pr, passed.join(' and '));
      for (const file of changedFiles(api, pr, info.changed_files)) touched.set(file, [...touched.get(file) ?? [], pr]);
    });
  }
  const high = names.filter(pr => tiers.get(pr)?.level === 2);
  if (prs.length > TIER_2_MAX && high.length) problems.push(`A batch of ${prs.length} takes only tier 0 and tier 1 PRs (at most ${TIER_2_MAX} with a tier 2 one, R598), and ${high.map(pr => `PR ${pr}: ${tiers.get(pr).says}`).join('; ')}`);
  for (const [file, by] of touched) if (by.length > 1) problems.push(`${file} is changed by PRs ${by.join(' and ')}`);
  let viewer;
  attempt('GitHub account', () => { viewer = viewerLogin(api); });
  // Last, so it is fresh at the first merge. From there mainHolds watches it, because the batch's own first merge leaves main untested.
  let main;
  attempt('main', () => {
    main = mainChecks(api);
    const runs = main.problem ? [] : openAndNewest(api, wait), problem = main.problem || unsettled(runs) || sweepUnproved(runs) || stillOpen(runs);
    if (problem) throw new Error(problem);
  });
  // Every PR was tested against one main, the green one.
  if (main) for (const [pr, base] of bases) if (base !== main.tip) problems.push(`PR ${pr} preflight: it ran on main at ${base || 'no known commit'}, and main is at ${main.tip}. Run the batch again`);
  if (problems.length) throw new Error(`Batch refused. Nothing was posted or merged.\n- ${problems.join('\n- ')}`);
  const about = pr => `PR ${pr} (${tiers.get(pr).level < 2 ? `tier ${tiers.get(pr).level}, ` : ''}${passes.get(pr) ? 'CODE PASS from ' + passes.get(pr) : 'no review seat'})`;
  if (checkOnly) return `Batch check passed on green main ${main.tip}: ${names.map(about).join(', ')}. No file is shared. Nothing was posted or merged.`;
  // Issue 4609: the squash commits this batch put on main. Nothing else may land between them, and nothing outside may turn red.
  const merged = [], squashes = [], expected = () => squashes.at(-1) ?? main.tip;
  function mainHolds() {
    const runs = openAndNewest(api, wait), tip = mainTip(api), ours = runs.filter(r => r.event === 'push' && squashes.includes(r.head_sha));
    if (tip !== expected()) throw new Error(`main moved to ${tip} during this batch, and ${expected()} was expected`);
    // Only this batch's own pushes may still wait or run. One that ended is no longer tested together with the next PR. A push run that
    // was dropped from the queue on its first try never started, but a rerun hides a try that ended.
    const ended = ours.find(r => r.run_attempt > 1 || [...r.said ?? [ending(r)]].some(said => !['not finished', 'cancelled'].includes(said))), others = runs.filter(r => !ours.includes(r));
    if (ended) throw new Error(`the main checks run of this batch already ended (${ended.said ? [...ended.said].join(' and ') : ended.conclusion || ended.status} at ${ended.head_sha}, run ${ended.id}). Land the rest as a new batch on a green main`);
    const problem = unsettled(others) || runsProblem(others).problem || sweepUnproved(others) || stillOpen(others);
    if (problem) throw new Error(problem);
  }
  // Whether this batch's own approval is on a merged PR, dismissed or not. plan.js reads from it that the PRs are tested together.
  const approvedHere = (pr, tag) => Boolean(tag) && api(`repos/${REPO}/pulls/${pr}/reviews`, ['--paginate', '--slurp']).flat()
    .some(review => review.user?.login === 'rcbailey12' && String(review.body || '').includes(tag));
  // The squash of a merged PR has to sit right on the commit this batch expected, and be the tip of main.
  function confirmSquash(pr) {
    let tip = mainTip(api);
    // GitHub can show the old tip for a moment.
    for (let i = 0; i < 10 && tip === expected(); i++) { wait(); tip = mainTip(api); }
    const { merge_commit_sha: squash } = api(`repos/${REPO}/pulls/${pr}`);
    if (!/^[a-f0-9]{40}$/.test(squash)) throw new Error('GitHub gave no squash commit for it');
    const parents = (api(`repos/${REPO}/commits/${squash}`).parents || []).map(parent => parent.sha);
    if (parents.join() !== expected()) throw new Error(`its squash ${squash} landed on ${parents.join(' and ') || 'nothing'}, and ${expected()} was expected`);
    if (tip !== squash) throw new Error(`main is at ${tip}, not at its squash ${squash}`);
    squashes.push(squash);
  }
  for (const { pr, sha } of prs) {
    const order = { main, viewer, recheck: () => { ready({ pr, sha }); mainHolds(); } };
    try {
      if (merged.length) wait();
      decide({ pr, sha, reviewer: 'board', verdict: 'MERGE', signoff, notes: `${notes.trimEnd()}\n\n${BATCH_ON}${main.tip}: ${names.map(about).join(', ')}.`.trim() }, run, equiv.compare, order);
    } catch (error) {
      // An auto-merge that was already on can land the PR at the approval, and a request that timed out may have worked. But a PR that
      // somebody else landed first has no approval of this batch, so nothing says that it is part of it.
      let now, ours = false, why = error.message;
      try {
        now = api(`repos/${REPO}/pulls/${pr}`);
        if (now.merged) ours = now.head?.sha === sha && approvedHere(pr, order.tag);
        if (now.merged && !ours) why = 'it landed without the approval of this batch. Look at main before another merge';
      } catch (unread) { if (now?.merged) why = `it landed, and the approval of this batch could not be read (${unread.message}). Look at main before another merge`; }
      if (!ours) throw new Error(`Batch stopped at PR ${pr}: ${why}\nMerged: ${merged.join(', ') || 'none'}. Stopped: ${pr}. Not tried: ${names.slice(merged.length + 1).join(', ') || 'none'}.`);
    }
    merged.push(pr);
    try { confirmSquash(pr); } catch (error) {
      throw new Error(`Batch stopped after PR ${pr} merged: ${error.message}. Look at main before another merge.\nMerged: ${merged.join(', ')}. Not tried: ${names.slice(merged.length).join(', ') || 'none'}.`);
    }
  }
  return `Batch merged: ${names.join(', ')}. The next main checks run tests them together, so wait for it before another merge. ${cancelEarlier(squashes, run, wait)}`;
}

// Issue 4736: the run of the last squash tests the whole batch, because plan.js compares it with the green main from before the batch. It
// waits in the queue for a run of an earlier squash, and that one only proves a part. So the runs of this batch's own earlier squashes are
// cancelled, and no other run ever is (R536): not the last one, no other push, no nightly and no manual run. The batch has landed by now, so
// a problem here is told and never thrown.
function cancelEarlier(squashes, run, wait) {
  const tip = squashes.at(-1), route = `repos/${REPO}/actions`, stopped = [], failed = [];
  const pushes = sha => (JSON.parse(run(['api', '--hostname', 'github.com', `${route}/workflows/main_checks.yml/runs?branch=main&event=push&head_sha=${sha}&per_page=100`])).workflow_runs || [])
    .filter(r => r.head_sha === sha && r.event === 'push' && r.head_branch === 'main');
  try {
    // A squash of files that main_checks.yml ignores starts no run. Then the run of an earlier one is the only test there is, and it stays.
    let last = pushes(tip);
    for (let i = 0; i < 5 && !last.length; i++) { wait(); last = pushes(tip); }
    if (!last.some(r => ACTIVE.includes(r.status) || r.conclusion === 'success')) return `No earlier run was cancelled: GitHub shows no main checks run for ${tip} that waits, runs or is green.`;
    // The newest first: with the oldest gone, one that still waits would start and block the last run after all.
    for (const sha of squashes.slice(0, -1).reverse()) for (const { id, status } of pushes(sha)) {
      if (!ACTIVE.includes(status) || !Number.isInteger(id)) continue;
      // GitHub answers with 202 and an empty body, so there is nothing to read.
      try { run(['api', '--hostname', 'github.com', '-X', 'POST', `${route}/runs/${id}/cancel`]); stopped.push(`${id} at ${sha}`); } catch (error) { failed.push(`${id} at ${sha} (${error.message})`); }
    }
  } catch (error) { failed.push(`the runs could not be read (${error.message})`); }
  return [stopped.length ? `Cancelled the earlier main checks of this batch: ${stopped.join(', ')}.` : 'No earlier main checks run of this batch was open.',
    ...failed.length ? [`NOT cancelled, so the last run may wait longer: ${failed.join(', ')}.`] : []].join(' ');
}

// What kind of friction a refusal of the command line is (R603), as [type, cause, fix], or undefined.
const frictionOf = said => [[/request failed: [^]*HTTP 422/, 'self_approve_422', 'GitHub refused the review with HTTP 422', 'post it as a comment'],
  [/\(R597\)|CHAIR|chair HOLD/, 'chair_gate_regex', 'the Chair gate stopped the merge', 'the Board Chair rules or splits'],
  [/^Batch (?:refused|stopped)[^]*line cap/, 'oversized_pr_split', 'a PR of the batch is over the line cap', 'split the PR'],
  [/^Batch (?:refused|stopped)/, 'other', 'the batch was refused', 'fix the named PRs']].find(([kind]) => kind.test(said))?.slice(1);

// Exports come before the command line: the preflight loads this file again.
module.exports = { frictionOf, chairAllowsSize, postVerdict, postBatch, verdictsAt, looseAt, timeline, pinnedSha, splitTag, opening, advisoryNote, round4ChairGate, dispatchSeats, CHAIR_ROUND, MAIN_IGNORES, CLAUSE_PARTS: { OPENER, NEAR, FILLER, ASKS } };

if (require.main === module) {
  try {
    const { values, positionals } = parseArgs({ allowPositionals: true, options: { 'carry-forward': { type: 'string' }, 'repair-main': { type: 'boolean' },
      'author-family': { type: 'string', multiple: true }, 'check-only': { type: 'boolean' }, tier0: { type: 'string', multiple: true },
      tier1: { type: 'string', multiple: true }, tier2: { type: 'string', multiple: true }, 'max-tier': { type: 'string' } } });
    const batch = positionals[0] === 'batch';
    if (batch ? values['carry-forward'] !== undefined || values['repair-main'] : values['check-only'] || values.tier0 || values.tier1 || values.tier2 || values['max-tier'] !== undefined) {
      throw new Error('--check-only, --tier0, --tier1, --tier2 and --max-tier only go with batch. --carry-forward and --repair-main never do. Nothing was posted.');
    }
    if (batch) {
      const [signoff, notesFile] = positionals.slice(-2);
      if (positionals.length < 4) throw new Error('Usage: node tools/pc/review_verdict.js batch PR@SHA PR@SHA [PR@SHA]... no-ryan-signoff NOTES_FILE [--check-only] [--tier0 PR]... [--tier1 PR]... [--tier2 PR]... [--max-tier 0|1|2] [--author-family NAME]... ' +
        `(at most ${TIER_2_MAX} PRs, or ${BATCH_MAX} when all of them are tier 0 or 1. The diff names the tier, and a name here can only raise it)`);
      const prs = positionals.slice(1, -2).map(pin => { const [pr, sha = ''] = pin.split('@'); return { pr, sha: sha.toLowerCase() }; });
      console.log(postBatch({ prs, signoff, notes: readFileSync(notesFile, 'utf8'), tier0: values.tier0, tier1: values.tier1, tier2: values.tier2, maxTier: /^[012]$/.test(values['max-tier'] ?? '2') ? Number(values['max-tier'] ?? 2) : NaN,
        authorFamily: values['author-family'], checkOnly: values['check-only'] }));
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
    const [type, cause, fix] = frictionOf(error.message) ?? [];
    if (type) logFriction({ type, cause, fix, pr: /^[1-9]\d*$/.exec(process.argv[2])?.[0] });
    process.exitCode = 1;
  }
}
