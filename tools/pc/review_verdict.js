'use strict';

const { spawnSync } = require('node:child_process');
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

// The one full SHA a verdict pins: on its first line, or on a "Head:" or "Reviewed commit:" line under it. A base does not
// count. The header is the first line, the lines joined to it and the label lines. Any other commit in the header, a second
// full SHA in the top lines, or another short one there with a word like "head" before it, makes the pin unclear: null.
// Prose under the header may name main or an old round's commit in short, as reviewers do ("clean merge on 9fab80a49").
// Up to three words may stand before a label with a colon ("PR #4364 head:"), and one before a label without ("Live head X").
const LABEL = new RegExp([String.raw`(?:(?:pinned|reviewed|new|old|current)\s+)?(?:head|commit)\b`, String.raw`reviewed\W+[a-f0-9]{7,}`,
  String.raw`(?:[a-z0-9]+\W+){0,3}(?:head|commit|tip|sha)(?:\W+(?:sha|commit|is|at|reviewed))?\W*[:=]`, String.raw`(?:[a-z]+\s+)?(?:head|commit|tip|sha)\W+(?:[a-f0-9]{7,40}|(?=[a-f]*\d)[a-f0-9]{4,6})\b`].map(form => `^\\W*${form}`).join('|'), 'i');
const MOVES = /[-=~]>|\u2192|\bmoved\b|\bfrom\b.*\bto\b|\bbase\W+(?:head|tip)\b/i;
// Only a SHA right after the word is the base. A comma or any other word ends it, so "Base: main, Head: X" leaves X.
const BASED = /\b(?:(?:re)?based\s+(?:on(?:to)?|at)|base)[\s:]+(?:(?:is|at|commit)[\s:]+){0,2}(?:(?:origin\/)?main[\s:@]+(?:at\s+)?)?[a-f0-9]{4,40}\b/gi;
// "on 2026-12-23" is a day, not a commit.
const NO_DATE = String.raw`(?!\d{4}(?<sep>[-/])\d\d?\k<sep>\d\d?(?!\d))`;
const LEAD = String.raw`\b(?:head|commit|tip|sha|now|pinned|reviewed)\b[^a-z0-9]*(?:(?:is|at|on|now|to|commit|sha|head|moved|reviewed|pinned)\b[^a-z0-9]*){0,3}`;
const NAMED = new RegExp(`(?<lead>${LEAD})${NO_DATE}(?<word>[a-z0-9]{4,})`, 'gi');
const ENDS_IN_LABEL = new RegExp(`(?:${LEAD}|\\b(?:at|on|to)\\b[^a-z0-9#]*)$`, 'i');
// Every run of 7 or more hex digits, also one with letters stuck to it. The start of "feedback" is not a SHA.
const hexIn = text => (text.match(/[a-z0-9]+/gi) || []).flatMap(word =>
  (word.match(/[a-f0-9]{7,}/gi) || []).filter(id => id === word || id.length > 9 || /\d/.test(id))).map(id => id.toLowerCase());
// Git takes 4 digits. So short, a number ("#4361", "1050 files") and a word ("added") look the same as a SHA, so elsewhere in
// the header it needs both digits and letters. Where a head belongs, any 4 count: after "Head:", after "at", "on" or "to" in the
// header, also over a line end, at the start of a label line, after the verdict and alone on a line. Only "commit added" in the
// middle of a line needs a digit.
const shortIn = text => (text.match(/(?<![a-z0-9])(?=[a-f]*\d)(?=\d*[a-f])[a-f0-9]{4,6}(?![a-z0-9])/gi) || []).map(id => id.toLowerCase());
const HEADER_PIN = new RegExp(String.raw`\b(?:at|on|to|head|commit|sha|PASS)\b[^a-z0-9#]*${NO_DATE}(?<id>[a-f0-9]{4,40})(?![a-z0-9])`, 'gi');
const ALONE = /^\W*(?:(?:at|on|to)\b\W*)?([a-f0-9]{4,40})\W*$/i;
// Every commit a label line could mean. "#4361", "PR 4364", "opus/issue-4361" and a date are not commits.
const LABEL_PIN = new RegExp(String.raw`(?<![a-z0-9#]|\b(?:PR|issue|refs?)[ -])${NO_DATE}(?<id>[a-f0-9]{4,40})(?![a-z0-9])`, 'gi');
// Another commit offered after the first: "or 5308" at the start of a line, wherever it stands, or right after a full SHA.
const OR = String.raw`(?:or|and|aka|also|vs|versus|alternatively|maybe|perhaps|possibly)\b`;
const OR_PIN = new RegExp(String.raw`(?:^|(?<![a-z0-9])[a-f0-9]{40})[^a-z0-9#]*(?:${OR}[^a-z0-9#]*)(?:(?:or|also|maybe|perhaps|possibly|at|on|the|head|commit|sha)\b[^a-z0-9#]*){0,4}` +
  String.raw`${NO_DATE}(?<id>(?=[a-f]*\d)[a-f0-9]{4,40}(?![a-z0-9])|[a-f]{4,40}(?=\W*$|\s*[(,.;|\/]))`, 'gi');
// A line that is only "or" or "/", or ends in "or", goes on with the next line that has text.
const OR_GOES_ON = new RegExp(String.raw`(?:^|[^a-z0-9])${OR}[^a-z0-9#]*$|^\s*[\/|]+\s*$`, 'i');
function joinOrs(lines) {
  const out = [];
  for (let i = 0; i < lines.length; i++) {
    let line = lines[i];
    while (i + 1 < lines.length && OR_GOES_ON.test(line)) line = line.replace(/^\s*[\/|]+\s*$/, 'or') + ' ' + lines[++i];
    out.push(line);
  }
  return out;
}
const pinsIn = header => [...header.matchAll(HEADER_PIN)].map(m => m.groups.id.toLowerCase());
const namedIn = line => [...line.matchAll(NAMED)].flatMap(({ index, groups: { lead, word } }) => {
  const sure = /:[^a-z0-9]*$|\b(?:at|on|to)\b/i.test(lead), label = /\b(?:head|commit|tip|sha)\b/i.test(lead);
  const brief = /^[a-f0-9]{4,6}$/i.test(word) && (sure || (label && (/\d/.test(word) || !/[a-z0-9]/i.test(line.slice(0, index)))));
  return [...hexIn(word), ...shortIn(word), ...brief ? [word.toLowerCase()] : []];
}).concat(ALONE.exec(line)?.[1].toLowerCase() ?? []);

function pinnedSha(body) {
  // A label at the end of a line belongs to the SHA that starts the next line with text on it.
  const lines = [];
  let i = 0;
  for (; i < body.length && lines.length < 6; i++) {
    let line = plain(body[i]);
    if (ENDS_IN_LABEL.test(line)) {
      let next = i + 1;
      while (next < body.length && !plain(body[next]).trim()) next++;
      if (next < body.length && /^\W*[a-f0-9]{4,}(?![a-z0-9])/i.test(plain(body[next]))) { line += ' ' + plain(body[next]); i = next; }
    }
    lines.push(line);
  }
  // An "or 5308" under the last of them still belongs to it, also when it takes a few lines.
  const under = body.slice(i).map(plain).filter(line => line.trim()).slice(0, 6);
  const joined = lines.findIndex(line => !line.trim());
  const labels = lines.slice(1).filter(line => LABEL.test(line));
  if ([lines[0], ...labels].some(line => MOVES.test(line))) return null;
  const left = lines.map(line => line.replace(BASED, ' '));
  const header = left.filter((_, i) => i === 0 || joined < 0 || i < joined || LABEL.test(lines[i]));
  const full = left.flatMap(hexIn).filter(id => id.length >= 40);
  const sha = full[0];
  // "Head: X or Y" names no single head, also with the "or" or the Y on a later line.
  const below = [...left, under[0] ?? ''], text = left.filter(line => line.trim());
  const offered = joinOrs([...text, ...under]).slice(0, text.length + 1);
  const labelled = left.flatMap((line, at) => at && LABEL.test(lines[at]) ?
    [line + (/(?:\b(?:or|and|aka)|[\/,|])\s*$/i.test(line) ? ' ' + (below.slice(at + 1).find(next => next.trim()) ?? '') : '')] : []);
  const heads = [...labelled.flatMap(line => [...line.matchAll(LABEL_PIN)]), ...offered.flatMap(line => [...line.matchAll(OR_PIN)])].map(m => m.groups.id.toLowerCase());
  // The start of the same SHA is not another commit.
  if (sha?.length !== 40 || [...full, ...heads, ...left.flatMap(namedIn), ...pinsIn(header.join('\n')), ...header.flatMap(hexIn), ...header.flatMap(shortIn)].some(id => !sha.startsWith(id))) return null;
  const first = /\b(?:at|on|head|commit|tip|sha|pinned to|PASS|FIRST)\W{1,4}([a-f0-9]{40})\b/i;
  const label = /^\W*(?:(?:(?:pinned|reviewed)\s+)?(?:head|commit)\b(?:(?!\bbase)[^:])*:?|reviewed)\W*\b([a-f0-9]{40})\b/i;
  return first.test(left[0]) || left.slice(1).some(line => LABEL.test(line) && label.test(line)) ? sha : null;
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
const OPENS = new RegExp(`^\\W*(${[...FAMILIES.keys()].join('|')})\\b.*\\bCODE PASS\\b`, 'i');
const HOLD = new RegExp(['FIX(?:ES)?[ -]?FIRST', 'HOLD(?:S|ING)?', 'HELD', 'BLOCK(?:S|ED|ING)?', '(?<!\\b(?:no|zero|0|without) )BLOCKERS?(?! ?: ?(?:none|0))',
  'REQUEST(?:S|ED|ING)? CHANGES', 'CHANGES REQUESTED', 'WITH CHANGES', 'WITHDR(?:AW(?:ING|ALS?|N|S)?|EW)', 'RETRACT(?:ED|ING|IONS?|S)?', 'REVOK(?:E|ED|ING|ES)', 'REVOCATION',
  'RESCIND(?:S|ED|ING)?', 'VOID(?:S|ED|ING)?', 'CANCEL(?:S|L?ED|L?ING)?', 'SUPERSEDED', 'INVALID', 'NO LONGER', '(?<!\\b(?:no|zero|0|without) )VETO(?:E[SD]|ING)?', 'REJECT(?:S|ED|ING|ION)?',
  '(?:NOT|DON.?T|CAN.?T|CANNOT|NEVER)(?: \\w+){0,2}[ -](?:MERGED?|LAND(?:ED)?|APPROVED?)', '(?:NO|NOT|NEVER)(?: \\w+){0,2} CODE PASS'].map(word => `\\b${word}\\b`).join('|'), 'i');
// The account belongs to the Board, so a line that opens with a veto is the Board's, whoever else it names.
const UNSIGNED = /^\W*(?:PLEASE )?(?:VETO(?:E[SD]|ING)?|(?:DO NOT|DON.?T|NEVER)(?: \w+)?[ -]MERGE)\b/i;
const STRUCK = /~~|<(?:del|s|strike)>/i;
// The clauses reviewers use after CODE PASS, with the spaces around punctuation taken out: "at SHA(delta from R1 SHA,Refs#1)."
const PASS = (() => {
  const some = '(?:[a-f0-9]{40}|(?=[a-f]*\\d)[a-f0-9]{7,39})', main = '(?:origin/)?main', refs = '(?:Refs|Issue|PR)#\\d+';
  const clause = `(?:${[`(?:(?:at|on) )?(?:(?:head|commit) )?[a-f0-9]{40}`, `delta (?:from )?(?:R\\d+|(?:R\\d+ )?${some}(?:\\.\\.${some})?)(?:\\+merge with ${main} ${some})?`,
    `base (?:${main} )?${some}`, `merged with ${main} ${some}`, refs].join('|')})`;
  const list = `${clause}(?:,${clause})*`;
  return new RegExp(`^ ?CODE PASS(?: for PR#\\d+)?(?: ${list})?(?:\\(${list}\\))?(?:\\.${refs}(?:,${refs})*)?\\.?$`, 'i');
})();
function verdictsIn(raw) {
  const line = plain(raw).trimEnd(), m = HEADER.exec(line), signed = SIGNERS.get(m?.[2].toLowerCase());
  const holds = word => (signed ? [signed] : [...new Set([...line.matchAll(NAMES)].map(name => SIGNERS.get(name[1].toLowerCase())))]).map(signer => [signer, word]);
  const word = HOLD.exec(line)?.[0].toUpperCase();
  if (word) return UNSIGNED.test(line) ? [['board', word], ...holds(word).filter(([signer]) => signer !== 'board')] : holds(word);
  if (STRUCK.test(raw)) return holds('STRUCK OUT');
  const opens = OPENS.exec(line), rest = m?.[4] ?? '';
  // Only a heading, quote or list mark may stand before the name, and nothing before CODE PASS.
  if (signed && /^[\s#>-]*$/.test(m[1]) && PASS.test(rest.replace(/ ?([(),.;+#]) ?/g, '$1'))) return [[signed, 'CODE PASS']];
  if (opens) return [[SIGNERS.get(opens[1].toLowerCase()), 'UNCLEAR CODE PASS']];
  if (!signed) return [];
  const said = /^\W*([A-Z][A-Z ]*[A-Z])\b/.exec(rest)?.[1];
  // A blind review with any other words is no pass, so it holds. A "(review)" line in small letters is only a note.
  return NOT_CODE.includes(said) || (!said && m[3] === '(review)') ? [] : [[signed, said || 'UNCLEAR VERDICT']];
}

// Every commit but a base that a hold names on its first line or a label line, full or short. A pass must pin one commit in
// the documented form. A hold stands at each of these in any form, so a later pass elsewhere does not clear it there.
const heldAt = lines => lines.slice(0, 6).map(plain).filter((line, i) => !i || LABEL.test(line)).flatMap(line => hexIn(line.replace(BASED, ' ')));

// The newest code verdict from each signer, on this exact commit or (with no sha) on any. Comments come oldest first.
function verdictsAt(comments, sha) {
  const latest = new Map();
  for (const { user, body } of comments) {
    if (user?.login !== 'rcbailey12') continue;
    const lines = String(body || '').trimStart().split(/\r?\n/);
    const pinned = pinnedSha(lines);
    for (const [signer, verdict] of verdictsIn(lines[0])) {
      const hold = verdict !== 'CODE PASS';
      // A pass that pins no commit proves nothing, so it cannot lift an earlier hold either.
      if (sha ? pinned === sha || (hold && heldAt(lines).some(id => sha.startsWith(id))) : pinned || hold) latest.set(signer, verdict);
    }
  }
  return latest;
}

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
  // Any other word is a hold, at the old commit, at this one, or as a signer's newest word on a commit in between.
  const held = [...before, ...verdictsAt(comments, sha), ...verdictsAt(comments)].filter(([, verdict]) => verdict !== 'CODE PASS');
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
  const post = (route, data) => JSON.parse(run(['api', '--hostname', 'github.com', '-X', 'POST', route, '--input', '-'], JSON.stringify(data)));
  const currentHead = info => info.state === 'open' && info.head?.sha === sha;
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

  const approval = post(`${pull}/reviews`, { event: 'APPROVE', commit_id: sha, body });
  if (approval.state !== 'APPROVED' || approval.commit_id !== sha) {
    throw new Error('GitHub did not confirm approval at the reviewed commit. Auto-merge was not requested.');
  }
  const after = api(pull);
  if (after.merged && after.head?.sha === sha) return 'Approved and already merged at the reviewed commit.';
  if (!currentHead(after) || !eligible(after)) throw new Error('Approval posted, but PR closed, stopped being eligible, or head changed. Auto-merge was not requested.');
  try { recheck(); } catch (error) {
    throw new Error(`Approval posted, but this PR may no longer merge. Auto-merge was not requested. Dismiss the approval if this stands: ${error.message.replace(' Nothing was posted.', '')}`);
  }
  try {
    // With no admin override, GitHub's main ruleset still applies when All checks is not green.
    const result = run(['pr', 'merge', pr, '--repo', `github.com/${REPO}`, '--auto', '--squash', '--match-head-commit', sha]);
    return `Approved at ${sha}. ${green ? 'All checks green.' : 'All checks not green; GitHub enforces the required check.'}${result ? `\n${result}` : ''}`;
  } catch (error) {
    throw new Error(`Approval posted at ${sha}, but squash auto-merge failed: ${error.message}`);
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
