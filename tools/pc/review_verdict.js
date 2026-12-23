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

function approvalHeld(reviews) {
  // The Board and Neon can both post as rcbailey12. Do not overwrite the Board's request for changes.
  const latest = reviews.findLast(review => review.user?.login === 'rcbailey12' &&
    ['APPROVED', 'CHANGES_REQUESTED', 'DISMISSED'].includes(review.state));
  return latest?.state === 'CHANGES_REQUESTED';
}

// Markdown and HTML marks are not part of a name, a verdict or a SHA, and "_" would hide where one starts.
const plain = line => line.replace(/[_*`]|<\/?[a-z]{1,6}>/gi, ' ').replace(/\s+/g, ' ');

// The one full SHA a verdict pins: on its first line, or on a "Head:" or "Reviewed commit:" line under it. A base does not
// count. The header is the first line, the lines joined to it and the label lines. Any other commit in the header, a second
// full SHA in the top lines, or another short one there with a word like "head" before it, makes the pin unclear: null.
// Prose under the header may name main or an old round's commit in short, as reviewers do ("clean merge on 9fab80a49").
const LABEL = /^\W*(?:(?:pinned|reviewed|new|old|current)\s+)?(?:head|commit)\b|^\W*reviewed\W+[a-f0-9]{7,}/i;
const MOVES = /[-=~]>|\u2192|\bmoved\b|\bfrom\b.*\bto\b|\bbase\W+(?:head|tip)\b/i;
// Only a SHA right after the word is the base. A comma or any other word ends it, so "Base: main, Head: X" leaves X.
const BASED = /\b(?:(?:re)?based\s+(?:on(?:to)?|at)|base)[\s:]+(?:(?:is|at|commit)[\s:]+){0,2}(?:(?:origin\/)?main[\s:@]+(?:at\s+)?)?[a-f0-9]{4,40}\b/gi;
const LEAD = String.raw`\b(?:head|commit|tip|sha|now|pinned|reviewed)\b[^a-z0-9]*(?:(?:is|at|now|to|commit|sha|head|moved|reviewed|pinned)\b[^a-z0-9]*){0,3}`;
const NAMED = new RegExp(`(${LEAD})([a-z0-9]{4,})`, 'gi');
const ENDS_IN_LABEL = new RegExp(LEAD + '$', 'i');
// Every run of 7 or more hex digits, also one with letters stuck to it. The start of "feedback" is not a SHA.
const hexIn = text => (text.match(/[a-z0-9]+/gi) || []).flatMap(word =>
  (word.match(/[a-f0-9]{7,}/gi) || []).filter(id => id === word || id.length > 9 || /\d/.test(id))).map(id => id.toLowerCase());
// Git takes 4 digits. So short, a number ("#4361", "1050 files") and a word ("added") look the same as a SHA, so elsewhere in
// the header it needs both digits and letters. Where a head belongs, any 4 count: after "Head:", after "at" or "to", at the
// start of a label line, and after the verdict on the first line. Only "commit added" in the middle of a line needs a digit.
const shortIn = text => (text.match(/(?<![a-z0-9])(?=[a-f]*\d)(?=\d*[a-f])[a-f0-9]{4,6}(?![a-z0-9])/gi) || []).map(id => id.toLowerCase());
const VERDICT_PIN = /\b(?:at|on|to|head|commit|sha|PASS)\b[^a-z0-9#]*([a-f0-9]{4,40})(?![a-z0-9])/gi;
const namedIn = (line, row) => [...line.matchAll(NAMED)].flatMap(({ 1: lead, 2: word, index }) => {
  const sure = /:[^a-z0-9]*$|\b(?:at|to)\b/i.test(lead), label = /\b(?:head|commit|tip|sha)\b/i.test(lead);
  const brief = /^[a-f0-9]{4,6}$/i.test(word) && (sure || (label && (/\d/.test(word) || !/[a-z0-9]/i.test(line.slice(0, index)))));
  return [...hexIn(word), ...shortIn(word), ...brief ? [word.toLowerCase()] : []];
}).concat(row ? [] : [...line.matchAll(VERDICT_PIN)].map(m => m[1].toLowerCase()));

function pinnedSha(body) {
  // A label at the end of a line belongs to the SHA that starts the next line with text on it.
  const lines = [];
  for (let i = 0; i < body.length && lines.length < 6; i++) {
    let line = plain(body[i]);
    if (ENDS_IN_LABEL.test(line)) {
      let next = i + 1;
      while (next < body.length && !plain(body[next]).trim()) next++;
      if (next < body.length && /^\W*[a-f0-9]{4,}(?![a-z0-9])/i.test(plain(body[next]))) { line += ' ' + plain(body[next]); i = next; }
    }
    lines.push(line);
  }
  const joined = lines.findIndex(line => !line.trim());
  const labels = lines.slice(1).filter(line => LABEL.test(line));
  if ([lines[0], ...labels].some(line => MOVES.test(line))) return null;
  const left = lines.map(line => line.replace(BASED, ' '));
  const header = left.filter((_, i) => i === 0 || joined < 0 || i < joined || LABEL.test(lines[i]));
  const full = left.flatMap(hexIn).filter(id => id.length >= 40);
  const sha = full[0];
  // The start of the same SHA is not another commit.
  if (sha?.length !== 40 || [...full, ...left.flatMap(namedIn), ...header.flatMap(hexIn), ...header.flatMap(shortIn)].some(id => !sha.startsWith(id))) return null;
  const first = /\b(?:at|head|commit|pinned to|PASS|FIRST)\W{1,4}([a-f0-9]{40})\b/i;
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
// header, and after CODE PASS only its commit, base, delta and references. Anything else there ("withdrawn", "?") is a hold,
// because dropping the line would leave that reviewer's earlier pass standing.
const HEADER = /^\W*(\w+) (?:blind review R\d+|\(review\)) ?: \W*([A-Z][A-Z ]*[A-Z])\b(.*)$/;
// "opus/issue-1" is a branch and "board.gd" a file.
const NAMES = new RegExp(`\\b(${[...SIGNERS.keys()].join('|')})\\b(?!/\\w+-\\d|\\.[a-z]{2,4}\\b)`, 'gi');
const HOLD = new RegExp(['FIX(?:ES)?[ -]?FIRST', 'HOLD(?:S|ING)?', 'HELD', 'BLOCK(?:S|ED|ING)?', '(?<!\\b(?:no|zero|0|without) )BLOCKERS?(?! ?: ?(?:none|0))',
  'REQUEST(?:S|ED|ING)? CHANGES', 'CHANGES REQUESTED', 'WITH CHANGES', 'WITHDR[AE]W[NS]?', 'REVOKED?', 'RETRACT(?:S|ED)?', 'RESCIND(?:S|ED)?', 'VOID(?:ED)?', 'CANCEL(?:L?ED)?', 'SUPERSEDED', 'INVALID', 'NO LONGER',
  '(?:NO|NOT|NEVER)(?: \\w+){0,2} CODE PASS'].map(word => `\\b${word}\\b`).join('|'), 'i');
const STRUCK = /~~|<(?:del|s|strike)>/i;
const TAIL_WORD = /^(?:at|on|for|head|commit|sha|pinned|reviewed|to|delta|from|base|based|rebased|onto|origin|main|merged?|with|and|pr|issue|refs?|r?\d+|[a-f0-9]{40}|(?=[a-f]*\d)[a-f0-9]{4,40})$/i;
const passTail = tail => (tail.match(/[^\s.,:;()#\/+|\u2013\u2014-]+/g) || []).every(word => TAIL_WORD.test(word));
function verdictsIn(raw) {
  const line = plain(raw), m = HEADER.exec(line), signed = SIGNERS.get(m?.[1].toLowerCase());
  const holds = word => (signed ? [signed] : [...new Set([...line.matchAll(NAMES)].map(name => SIGNERS.get(name[1].toLowerCase())))]).map(signer => [signer, word]);
  const word = HOLD.exec(line)?.[0].toUpperCase();
  if (word) return holds(word);
  if (STRUCK.test(raw)) return holds('STRUCK OUT');
  if (!signed || NOT_CODE.includes(m[2])) return [];
  return m[2] !== 'CODE PASS' || passTail(m[3]) ? [[signed, m[2]]] : holds('UNCLEAR CODE PASS');
}

// The newest code verdict from each signer, on this exact commit or (with no sha) on any. Comments come oldest first.
function verdictsAt(comments, sha) {
  const latest = new Map();
  for (const { user, body } of comments) {
    if (user?.login !== 'rcbailey12') continue;
    const lines = String(body || '').trimStart().split(/\r?\n/);
    const pinned = pinnedSha(lines);
    for (const [signer, verdict] of verdictsIn(lines[0])) {
      // A pass that pins no commit proves nothing, so it cannot lift an earlier hold either.
      if (sha ? pinned === sha : pinned || verdict !== 'CODE PASS') latest.set(signer, verdict);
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

  // The proof took a while. Whatever carries reviews forward must still be true when it is posted.
  function recheckCarry() {
    if (!carries) return;
    checkPasses({ receipt, sha, pr, authors: authorFamilies(info.head.ref, authorFamily), api });
    if (hostedChecks(api, sha, info.head.ref) !== 'green') throw new Error('All checks is no longer green at the new head. Nothing was posted.');
    const tip = mainTip(api);
    if (tip !== receipt.base) throw new Error(`Main moved to ${tip} while the receipt was checked. Rebase and run rebase_equiv.js again. Nothing was posted.`);
    if (!currentHead(api(pull))) throw new Error('PR closed or head changed while the receipt was checked. Nothing was posted.');
  }
  function comment(reason) {
    recheckCarry();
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
  const main = mainChecks(api);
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
  // Everything above, a carried review included, was proved against the main commit read first.
  const now = mainChecks(api);
  if (now.tip !== main.tip || now.problem !== main.problem) {
    throw new Error(`Not merging: main changed during this check (${main.tip} to ${now.tip}${now.problem ? ', ' + now.problem : ''}). Run it again. Nothing was posted.`);
  }
  recheckCarry();

  const approval = post(`${pull}/reviews`, { event: 'APPROVE', commit_id: sha, body });
  if (approval.state !== 'APPROVED' || approval.commit_id !== sha) {
    throw new Error('GitHub did not confirm approval at the reviewed commit. Auto-merge was not requested.');
  }
  const after = api(pull);
  if (after.merged && after.head?.sha === sha) return 'Approved and already merged at the reviewed commit.';
  if (!currentHead(after) || !eligible(after)) throw new Error('Approval posted, but PR closed, stopped being eligible, or head changed. Auto-merge was not requested.');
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
