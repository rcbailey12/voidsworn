'use strict';

const { spawnSync } = require('node:child_process');
const { randomUUID } = require('node:crypto');
const { readFileSync } = require('node:fs');
const { parseArgs } = require('node:util');
const { hostedChecks } = require('../ci/pr_preflight');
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
// The same line as it looks on the page: "5308**f9d6**" is one word there. An "_" inside a word is part of it.
const shown = line => line.replace(/[*`]|(?<![a-z0-9])_|_(?![a-z0-9])|<\/?[a-z]{1,6}>/gi, '').replace(/\s+/g, ' ');

// How a comment names commits. Both readers below use the same top lines and take every hex word of 4 to 40 digits as a
// possible commit, whatever stands between them. A pass pins a commit only when its top lines name no other one, except right
// after "based on", "base", "merge base" or "delta from". No other wording is read, however clear it looks. That refuses some
// honest passes, and those PRs then get a new blind review. A hold stands at every commit in its top lines, those included.
//
// Up to three words may stand before a label with a colon ("PR #4364 head:"), and one before a label without ("Live head X").
const LABEL = new RegExp([String.raw`(?:(?:pinned|reviewed|new|old|current)\s+)?(?:head|commit)\b`, String.raw`reviewed\W+[a-f0-9]{7,}`,
  String.raw`(?:[a-z0-9]+\W+){0,3}(?:head|commit|tip|sha)(?:\W+(?:sha|commit|is|was|at|reviewed))?\W*[:=]`, String.raw`(?:[a-z]+\s+)?(?:head|commit|tip|sha)\W+(?:[a-f0-9]{7,40}|(?=[a-f]*\d)[a-f0-9]{4,6})\b`].map(form => `^\\W*${form}`).join('|'), 'i');
const headMoved = line => /\bmoved\b|[-=~]>|\u2192/i.test(/\b(?:head|tip)\b(.*)/i.exec(line)?.[1] ?? '');
const MOVES = /[-=~]>|\u2192|\bmoved\b|\bfrom\b.*\bto\b|\bbase\W+(?:head|tip)\b/i;
// "Remote head matches: base X" says where the head is, so a base or delta is set aside only when no word about the head or the
// review leads up to it. A full SHA in between ends that ("Head: SHA (base X)"), punctuation does not. Small words such as "at"
// lead up to it only in the same clause. "Rebased at X", "rebased onto X" and "re-based on X" are not on the list.
const ROLE = /(?<![a-z0-9])(?:based\s+on|(?:merge[ -])?base|delta\s+from)\b[\s:=@(]*(?:(?:is|at|commit|sha|R\d+)\b[\s:]*){0,2}(?:(?:origin\/)?main\b[\s:@(]*(?:at\s+)?)?(?<id>[a-f0-9]{4,40})\b/gi;
const LEADS_UP = /\b(?:head|tip|sha|commit|live|against|match\w*|equal\w*|verif\w*|reviewed|pin(?:s|ned)?|rebas\w*|checked|confirmed)\b|\b(?:with|at|on|onto|to|is|was|now|re)\b[^.,;]*$/i;
const sinceSha = text => text.slice(-400).split(/[a-f0-9]{40}/i).at(-1);
// The line without the commits it sets aside, and "kept", the ones it may not. "before" is the unfinished text of the line above.
function withoutRoles(line, before = '') {
  let left = '', end = 0;
  const kept = [];
  for (const { 0: role, index, groups: { id } } of line.matchAll(ROLE)) {
    left += line.slice(end, index);
    const clause = sinceSha(`${before} ${left.slice(-400)}`), leads = clause.length >= 300 || /[^\s(\[{"'|,;:]$/.test(line.slice(0, index)) || LEADS_UP.test(clause);
    if (leads) kept.push(id.toLowerCase());
    left += leads ? role : ' ';
    end = index + role.length;
  }
  return { left: left + line.slice(end), kept };
}
// "A..5308" ends at a commit, however short and whatever marks stand around the dots.
const RANGE_END = /[a-f0-9]{4,40}\W{0,6}(?:\.{2,3}|\u2026)\W{0,6}(?<id>[a-f0-9]{4,40})(?![a-z0-9])/gi;
// "on 2026-12-23" is a day, not a commit.
const NO_DATE = String.raw`(?!\d{4}(?<sep>[-/])\d\d?\k<sep>\d\d?(?!\d))`;
const LEAD = String.raw`\b(?:head|commit|tip|sha|now|pinned|reviewed)\b[^a-z0-9]*(?:(?:is|was|at|on|now|to|commit|sha|head|moved|reviewed|pinned|still|equals|match(?:es|ed)?|against)\b[^a-z0-9]*){0,3}`;
const NAMED = new RegExp(`(?<lead>${LEAD})${NO_DATE}(?<word>[a-z0-9]{4,})`, 'gi');
const ENDS_IN_LABEL = new RegExp(`(?:${LEAD}|\\b(?:at|on|to|against|match(?:es|ed)?)\\b[^a-z0-9#]*)$`, 'i');
// Every run of 7 or more hex digits, also one with letters stuck to it. The start of "feedback" is not a SHA.
const hexIn = text => (text.match(/[a-z0-9]+/gi) || []).flatMap(word =>
  (word.match(/[a-f0-9]{7,}/gi) || []).filter(id => id === word || id.length > 9 || /\d/.test(id))).map(id => id.toLowerCase());
// Git takes 4 digits. So short, a number ("1050 files") and a word ("added") look the same as a SHA. One with both digits and
// letters counts anywhere. The others count where a head belongs: on a label line, after "head", "at", "on" or "against", and
// next to a full SHA or at the start of a line (see offered). In "the commit added 12 rows" the word "added" is just a word.
const shortIn = text => (text.match(/(?<![a-z0-9])(?=[a-f]*\d)(?=\d*[a-f])[a-f0-9]{4,6}(?![a-z0-9])/gi) || []).map(id => id.toLowerCase());
const PLACED_PIN = new RegExp(String.raw`\b(?:at|on|to|onto|from|against|match(?:es|ed)?|equals?|now|head|sha|commit(?!\W+added\b)|PASS)\b[^a-z0-9#]*${NO_DATE}(?<id>[a-f0-9]{4,40})(?![a-z0-9])`, 'gi');
// Every commit a label line could mean. "#4361", "PR 4364", "opus/issue-4361" and a date are not commits.
const ANY_PIN = new RegExp(String.raw`(?<![a-z0-9#]|\b(?:PR|issue|refs?)[ -])${NO_DATE}(?<id>[a-f0-9]{4,40})(?![a-z0-9])`, 'gi');
const pinsIn = (pattern, text) => [...text.matchAll(pattern)].map(m => m.groups.id.toLowerCase());
const namedIn = line => [...line.matchAll(NAMED)].flatMap(({ index, 0: all, groups: { lead, word } }) => {
  const placed = /:[^a-z0-9]*$|\b(?:at|on|to|is|was)\b/i.test(lead), label = /\b(?:head|commit|tip|sha)\b/i.test(lead);
  const brief = /^[a-f0-9]{4,6}$/i.test(word) && (placed || (label && (/\d/.test(word) || !/[a-z0-9]/i.test(line.slice(0, index)) || /^\W*$|^\s*[.,;)]/.test(line.slice(index + all.length)))));
  return [...hexIn(word), ...shortIn(word), ...brief ? [word.toLowerCase()] : []];
});
// A commit next to another one or at the start of a line, with only marks and small words between, over any number of lines:
// "X / 5308", "- /\n- 5308 (new)", "or\nat\n5308". A number before a word is an amount ("1050 files") unless "or" or a slash
// offers it. A word such as "added" must end its phrase. The other one has 7 digits or more, both digits and letters, or is the
// start of the pinned SHA, because "3441/3441" counts tests. Below the top lines only a full SHA is read as the other one.
const SMALL = 'or|and|aka|also|vs|versus|alternatively|maybe|perhaps|possibly|at|on|to|in|the|is|now|then|not|but|rather|new|old|head|commit|tip|sha';
const OFFER = new RegExp(String.raw`(?<=^|(?<![a-z0-9])(?<by>[a-f0-9]{4,40}))(?<gap>(?:[^a-z0-9#]|(?:${SMALL})\b)*)(?<![a-z0-9])${NO_DATE}(?<id>[a-f0-9]{4,40})(?![a-z0-9]|[\/.-]\d)`, 'gim');
const BEFORE = /(?<![a-z0-9#.\/-]|\b(?:PR|issue|refs?)[ -])(?<id>[a-f0-9]{4,40})(?=[^a-z0-9#\n]*(?:(?:or|and|aka|vs|versus)\b|[\/|,])[^a-z0-9#\n]*(?:(?:at|on|to|in|the|head|commit)\b[^a-z0-9#\n]*){0,3}(?<by>[a-f0-9]{4,40})(?![a-z0-9]))/gi;
const offered = (rows, sha, least) => {
  const text = rows.map(row => row.left).join('\n');
  // After a line end the start of the line is enough, whatever word came before it.
  const commit = ({ groups: { by, gap } }) => by === undefined || gap?.includes('\n') || by.length > 39 || (by.length >= least && (by.length > 6 || (/\d/.test(by) && /[a-f]/i.test(by)) || sha.startsWith(by.toLowerCase())));
  return [...text.matchAll(OFFER)].filter(commit).filter(({ index, 0: all, groups: { gap, id } }) => {
    const after = text.slice(index + all.length, index + all.length + 80), or = /\b(?:or|and|aka|also|vs|versus|alternatively|maybe|perhaps|possibly)\b|[\/|]/i.test(gap);
    if (/^[a-f]{4,39}$/i.test(id)) return /^[^a-z0-9]*(?:\n|$)/i.test(after) || (or && /^\s*[(,.;|\/]/.test(after));
    return or || !/^ [a-z]/i.test(after);
  }).concat([...text.matchAll(BEFORE)].filter(commit)).map(m => m.groups.id.toLowerCase());
};

// The first ten lines with text. A label or an "at" at the end of a line takes the commit that starts the next one with it.
// "top" lines are the ones where any commit counts. "clean" drops the marks on a line.
function rowsOf(body, clean = plain) {
  const rows = [];
  for (let i = 0, before = ''; i < body.length && rows.length < 10; i++) {
    const row = { line: clean(body[i]), top: i < 6 || rows.length < 4 };
    if (!row.line.trim()) continue;
    while (ENDS_IN_LABEL.test(row.line)) {
      let next = i + 1;
      while (next < body.length && !clean(body[next]).trim()) next++;
      if (next >= body.length || !/^\W*(?:(?:at|on|to)\W+)?[a-f0-9]{4,}(?![a-z0-9])/i.test(clean(body[next]))) break;
      row.line += ' ' + clean(body[next]);
      i = next;
    }
    row.label = rows.length > 0 && LABEL.test(row.line);
    Object.assign(row, withoutRoles(row.line, before));
    // "Remote head matches:" speaks about the next line too. A finished sentence does not.
    before = /[.;!?)][^a-z0-9:]*$/i.test(row.line) ? '' : sinceSha(`${before} ${row.left}`);
    rows.push(row);
  }
  return rows;
}

// Every commit the top lines name, apart from the ones set aside.
function namedCommits(rows) {
  const top = rows.filter(row => row.top || row.label);
  return [...top.flatMap(row => [...row.kept, ...hexIn(row.left), ...shortIn(row.left), ...namedIn(row.left), ...pinsIn(RANGE_END, row.line)]),
    ...rows.filter(row => row.label).flatMap(row => pinsIn(ANY_PIN, row.left)), ...pinsIn(PLACED_PIN, top.map(row => row.left).join('\n'))];
}

// The one full SHA a pass pins: on its first line, or at the start of the first line with text under it, as "Head: SHA" or
// "Reviewed commit: SHA". That line is read raw, so an indent, a quote, a list item or an opening code fence there pins nothing.
// Null when the top lines hold two commits of which one is not the start of the other.
const HEAD_LINE = /^[*_]*(?:head|reviewed commit)[*_]*:[*_]* ?[*_`]*[a-f0-9]{40}(?![a-z0-9])/i;
function pinnedSha(body) {
  const rows = rowsOf(body), page = rowsOf(body, shown);
  if (!rows.length || rows.some((row, i) => ((!i || row.label) && MOVES.test(row.line)) || (row.top && headMoved(row.line)))) return null;
  const found = [...namedCommits(rows), ...namedCommits(page)];
  const sha = found.find(id => id.length >= 40);
  if (sha?.length !== 40) return null;
  for (const lines of [rows, page]) found.push(...offered(lines, sha, 40), ...offered(lines.filter(row => row.top || row.label), sha, 4));
  if (found.some(id => !sha.startsWith(id))) return null;
  const first = /(?<!\bbased )\b(?:at|on|head|commit|tip|sha|pinned to|PASS|FIRST)\W{1,4}([a-f0-9]{40})\b/i;
  return first.test(withoutRoles(plain(body[0])).left) || HEAD_LINE.test(body.slice(1).find(line => line.trim()) ?? '') ? sha : null;
}

// Every commit in the top lines of a hold, full or short, in any form. A hold is "loose", so it holds the whole PR, unless its
// first line is exactly a reviewer's "FIX FIRST at <SHA>". Nothing else narrows a hold, on that line or under it.
const ONE_COMMIT = new RegExp(`^(?:#{1,6} )?[*_]*(?:${[...FAMILIES.keys()].join('|')})[*_]* (?:blind review R\\d+|\\(review\\))[*_]*:[*_]* [*_]*FIX FIRST[*_]* at [*_\\x60]*[a-f0-9]{40}[*_\\x60]*\\.?[*_]*\\s*$`, 'i');
function heldAt(body) {
  const rows = rowsOf(body).filter(row => row.top || row.label);
  return { ids: rows.flatMap(row => [...pinsIn(ANY_PIN, row.line), ...hexIn(row.line)]), loose: !ONE_COMMIT.test(body[0]) };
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
const PASS = (() => {
  const some = '(?:[a-f0-9]{40}|(?=[a-f]*\\d)[a-f0-9]{7,39})', main = '(?:origin/)?main', refs = '(?:Refs|Issue|PR)#\\d+';
  const clause = `(?:${[`(?:(?:at|on) )?(?:(?:head|commit) )?[a-f0-9]{40}`, `delta (?:from )?(?:R\\d+|(?:R\\d+ )?${some}(?:\\.\\.${some})?)(?:\\+merge with ${main} ${some})?`,
    `base (?:${main} )?${some}`, `merged with ${main} ${some}`, refs].join('|')})`;
  const list = `${clause}(?:,${clause})*`;
  return new RegExp(`^ ?CODE PASS(?: for PR#\\d+)?(?: ${list})?(?:\\(${list}\\))?(?:\\.${refs}(?:,${refs})*)?\\.?$`, 'i');
})();
// The Board's pass lifts a veto, so it has one exact form, as this helper writes it: no marks, no other words. Any other line the
// Board signs is a hold, except the other verdicts this helper posts itself, which say nothing about the code.
const BOARD_PASS = /^Board \(review\): CODE PASS at [a-f0-9]{40}\s*$/;
const BY_BOARD = /^\W*(?:the )?board(?:(?: blind)? review\b| ?\([^)]*\)| R\d+\b)* ?[:|]|^\W*(?:the )?board\b.*\bCODE PASS\b/i;
const BOARD_POSTS = new RegExp(`^\\W*Board \\(review\\): (?:${NOT_CODE.join('|')}) at [a-f0-9]{40}\\W*$`);
function verdictsIn(raw) {
  const line = plain(raw).trimEnd(), m = HEADER.exec(line), signed = SIGNERS.get(m?.[2].toLowerCase());
  const holds = word => (signed ? [signed] : [...new Set([...line.matchAll(NAMES)].map(name => SIGNERS.get(name[1].toLowerCase())))]).map(signer => [signer, word]);
  const word = HOLD.exec(line)?.[0].toUpperCase();
  // The account belongs to the Board, so a hold that no reviewer signed is the Board's too, whoever else it names.
  if (word) return SIGNED.test(line) ? holds(word) : [['board', word], ...holds(word).filter(([signer]) => signer !== 'board')];
  if (STRUCK.test(raw)) return holds('STRUCK OUT');
  if (BOARD_PASS.test(raw)) return [['board', 'CODE PASS']];
  if (BY_BOARD.test(line)) return BOARD_POSTS.test(line) ? [] : [['board', /\bCODE PASS\b/i.test(line) ? 'UNCLEAR CODE PASS' : 'UNCLEAR VERDICT']];
  const opens = OPENS.exec(line), rest = m?.[4] ?? '';
  // Only a heading and bold or italic marks may stand before the name, and nothing before CODE PASS. A quote ("> Astra ..."), a
  // list item or a line of code repeats someone's verdict and is not a signature.
  if (signed && /^(?:#{1,6} )?[*_]*(?:<b>)?[a-z]/i.test(raw) &&
    !/(?:`|<(?!\/?(?:b|i|em|strong)>)).*\bPASS\b/i.test(raw) && PASS.test(rest.replace(/ ?([(),.;+#]) ?/g, '$1'))) return [[signed, 'CODE PASS']];
  if (opens) return [[SIGNERS.get(opens[1].toLowerCase()), 'UNCLEAR CODE PASS']];
  if (!signed) return [];
  const said = /^\W*([A-Z][A-Z ]*[A-Z])\b/.exec(rest)?.[1];
  // A blind review with any other words is no pass, so it holds. A "(review)" line in small letters is only a note.
  return NOT_CODE.includes(said) || (!said && m[3] === '(review)') ? [] : [[signed, said === 'CODE PASS' ? 'UNCLEAR CODE PASS' : said || 'UNCLEAR VERDICT']];
}

// The newest verdict from each signer, out of the passes and holds that count. Comments come oldest first.
function newest(comments, passCounts, holdCounts) {
  const latest = new Map();
  for (const { user, body } of comments) {
    if (user?.login !== 'rcbailey12') continue;
    // Keep the spaces before the first word: four of them make it code.
    const lines = String(body || '').replace(/^(?:[^\S\n]*\n)+/, '').split(/\r?\n/);
    for (const [signer, verdict] of verdictsIn(lines[0])) {
      if (verdict === 'CODE PASS' ? passCounts(pinnedSha(lines)) : holdCounts(heldAt(lines))) latest.set(signer, verdict);
    }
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

// The families whose passes carry. Throws when anyone holds the PR or there are fewer than two.
function checkPasses({ receipt, sha, pr, authors, api }) {
  const comments = api(`repos/${REPO}/issues/${pr}/comments`, ['--paginate', '--slurp']).flat();
  const before = verdictsAt(comments, receipt.old);
  // Nobody reviews their own work: a pass from a family that built the branch does not count. Neither does the Board seat's.
  const families = new Set(FAMILIES.values());
  const passed = [...before].filter(([signer, verdict]) => verdict === 'CODE PASS' && families.has(signer) && !authors.has(signer))
    .map(([signer]) => signer).sort();
  // Any other word is a hold, at the old commit, at this one, with no commit, or as a signer's newest word on a commit in between.
  const held = [...before, ...verdictsAt(comments, sha), ...looseAt(comments, receipt.old, sha), ...verdictsAt(comments)].filter(([, verdict]) => verdict !== 'CODE PASS');
  if (held.length) throw new Error('A review still holds this PR: ' + [...new Set(held.map(hold => hold.join(' ')))].join(', '));
  if (passed.length < 2) {
    throw new Error(`Carry-forward needs CODE PASS from two non-author model families on this PR at ${receipt.old}. Found: ${passed.join(', ') || 'none'}.`);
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

// The current main commit, and why it is not proved green ('' when it is). A waiting or cancelled run proves nothing, and an
// older green run does not stand in for it.
function mainChecks(api) {
  const tip = mainTip(api);
  const runs = api(`repos/${REPO}/actions/workflows/main_checks.yml/runs?branch=main&per_page=30`).workflow_runs || [];
  const newest = runs.find(r => r.head_branch === 'main' && r.conclusion !== 'skipped');
  if (!newest) return { tip, problem: 'no main checks run was found' };
  const named = `at ${newest.head_sha}, run ${newest.id}`;
  if (newest.status !== 'completed') return { tip, problem: `the newest main checks run has not finished (${newest.status} ${named})` };
  if (newest.conclusion === 'cancelled') return { tip, problem: `the newest main checks run was cancelled (${named})` };
  if (newest.conclusion !== 'success') return { tip, problem: `main is red (${newest.conclusion} ${named})` };
  if (newest.head_sha === tip) return { tip, problem: '' };
  // Board log commits start no run. Anything else after the green commit is untested.
  const { status, files } = api(`repos/${REPO}/compare/${newest.head_sha}...${tip}`);
  const untested = `main at ${tip} is untested, the newest green run is ${named}`;
  // GitHub lists at most 300 files, so a full list may be cut.
  if (status !== 'ahead' || !Array.isArray(files) || files.length >= 300) return { tip, problem: untested };
  const code = files.flatMap(f => [f.filename, ...f.previous_filename === undefined ? [] : [f.previous_filename]]).filter(file => !ignoredOnMain(file));
  return { tip, problem: code.length ? `${untested}, and ${code.slice(0, 3).join(', ')} changed since` : '' };
}

function postVerdict({ pr, sha, reviewer, verdict, signoff, notes, receipt, repairMain = false, authorFamily = [] }, run = gh, compare = equiv.compare) {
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
  // An approval can be the last thing GitHub waits for, so an auto-merge that is already on may land the PR before this helper asks for a squash.
  const refuseMethod = ({ auto_merge: auto }) => {
    if (auto && String(auto.merge_method).toLowerCase() !== 'squash') {
      throw new Error(`Not merging: auto-merge is already on with the method "${auto.merge_method}", not squash. Turn it off and run this again. Nothing was posted.`);
    }
  };
  const eligible = info => !info.draft && info.base?.ref === 'main' && info.head?.repo?.full_name === REPO;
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
    if (main) {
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
  main = mainChecks(api);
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
    // With no admin override, GitHub's main ruleset still applies when All checks is not green.
    const result = run(['pr', 'merge', pr, '--repo', `github.com/${REPO}`, '--auto', '--squash', '--match-head-commit', sha]);
    return `${done}${result ? `\n${result}` : ''}`;
  } catch (error) {
    // The request can fail here and still have reached GitHub (a timeout). Keep the approval only when the PR shows that: merged at
    // this commit, or with a squash auto-merge that was not there right before the request. Anything else takes it back.
    let now;
    try { now = api(pull); } catch { /* now stays unset, which counts as refused */ }
    if (now?.head?.sha === sha && (now.merged || (currentHead(now) && eligible(now) && !last.auto_merge && now.auto_merge?.merge_method === 'squash'))) {
      return `${done}\nThe merge request ended with an error, but GitHub shows this PR ${now.merged ? 'merged' : 'with auto-merge on'}: ${error.message}`;
    }
    throw new Error(`Approval posted at ${sha}, but squash auto-merge failed: ${error.message}. ${now ? 'GitHub shows no merge and no new squash auto-merge.' : 'The PR could not be read again.'} ${takeBack()}`);
  }
}

if (require.main === module) {
  try {
    const { values, positionals } = parseArgs({ allowPositionals: true, options: { 'carry-forward': { type: 'string' }, 'repair-main': { type: 'boolean' },
      'author-family': { type: 'string', multiple: true } } });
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

module.exports = { postVerdict, verdictsAt, pinnedSha, MAIN_IGNORES };
