'use strict';

const { spawnSync } = require('node:child_process');
const { randomUUID } = require('node:crypto');
const { readFileSync } = require('node:fs');
const { parseArgs } = require('node:util');
const { hostedChecks, logFriction, preflight: runPreflight } = require('../ci/pr_preflight');
const equiv = require('../ci/rebase_equiv');
const { MAIN_IGNORES, BATCH_ON, BATCH_MAX, TIER_2_MAX } = require('../ci/plan');
const { TIERS, classifyDiff, reviewTier } = require('../ci/review_tier');

const REPO = 'rcbailey12/voidsworn';
const OWNER = 'rcbailey12';
const REVIEWERS = new Map([['neon', 'Neon'], ['board', 'Board'], ['codex', 'Codex']]);
// Model families that review code. Two passes from one family are one pass.
const FAMILIES = new Map([['neon', 'neon'], ['opus', 'claude'], ['claude', 'claude'],
  ['astra', 'codex'], ['codex', 'codex'], ['deepseek', 'deepseek']]);
// Board is a seat, never a model family's pass, though its CODE_PASS lifts a Board hold.
const SIGNERS = new Map([...FAMILIES, ['board', 'board']]);
// Aliases of the same model families.
const VOICES = new Map([...SIGNERS, ['gemini', 'neon'], ['fable', 'claude'], ['sonnet', 'claude']]);
// Who can own a branch. Muse builds but does not review code.
const BUILDERS = new Map([...FAMILIES, ['muse', 'muse'], ['openai', 'codex'], ['sonnet', 'claude']]);
const CARRY = 'CARRY FORWARD';
// Non-code file extensions that Neon may pass alone on Tier 1 (matching pipeline_accel_probe.js).
const NO_CODE_FILE = /\.(?:md|png|jpe?g|webp|gif|svg|mp4|webm|pdf|glb|ogg|wav|mp3|ttf|otf|import|uid)$/i;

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

const isOwner = login => typeof login === 'string' && login.toLowerCase() === OWNER;

function approvalHeld(reviews) {
  // The Board and Neon can both post as rcbailey12. Do not overwrite the Board's request for changes. Dismissing that request
  // turns it into DISMISSED, and approving by hand after it lifts it too. An approval from this helper does not.
  const latest = reviews.findLast(review => isOwner(review.user?.login) &&
    ['APPROVED', 'CHANGES_REQUESTED'].includes(review.state) && !(review.state === 'APPROVED' && HELPER.test(String(review.body || '').trimStart())));
  return latest?.state === 'CHANGES_REQUESTED';
}

// ---- Bundle A3b (issue 5353): crisp machine-tag-only verdict & chair parser.
// Only explicit machine tags from the owner account (rcbailey12), outside fenced code blocks and open HTML comments, are parsed:
//   <!-- vs-verdict reviewer=<seat> round=<n> verdict=<CODE_PASS|PASS|FIX_FIRST|HOLD|BLOCKING|WITHDRAWN> at=<40-hex> -->  (last non-empty line)
//   <!-- vs-hold reviewer=<seat> [round=<n>] [at=<40-hex>] -->                                                           (own line, whole-PR hold)
//   <!-- vs-chair action=hold [round=<n>] [at=<40-hex>] -->                                                              (own line, explicit Chair hold)
//   <!-- vs-chair action=clear round=<n> at=<40-hex> -->                                                                 (last non-empty line, lifts Chair hold)
//   <!-- vs-chair action=allow_size [at=<40-hex> | pr=<N>] -->                                                           (last non-empty line, PR-wide size waiver)
// Automated bot comments (e.g. gemini-code-assist[bot]) and free-form prose (including Artoo notes) without an explicit machine tag
// are ignored by default and never emit false holds. tools/pc/jobs/where_ryan_plays_sheets.py mirrors these exact rules.

const MARK = /^((?:[ \t>*+-]|\d+[.)](?=[ \t]))*)(`{3,}(?=[^`]*$)|~{3,})([^]*)$/;
const INLINE_CODE_ONE = /(?<!`)(`+)(?!`)[^\n]*?(?<!`)\1(?!`)/;

function normalizeBody(body) {
  return String(body || '').replace(/^\ufeff+/, '').replace(/\r\n?/g, '\n');
}

// Single-pass fence- and comment-aware scanner: returns true if an unclosed code fence (``` or ~~~) or an unclosed
// HTML comment outside fenced code blocks and inline code spans leaves what follows inside an example or hidden comment.
// Closed fenced code blocks ignore any lone `<!--` inside them.
function isBlockedAbove(above) {
  let fence = null;
  let inComment = false;
  for (const line of String(above || '').split('\n')) {
    if (fence) {
      const [, lead, mark, more] = MARK.exec(line) ?? [];
      const ends = mark?.startsWith(fence.mark) && !/[^ \t]/.test(more);
      if (ends && lead === fence.lead) { fence = null; continue; }
      if (ends || (line.trim() && !`${line} `.startsWith(fence.lead))) return true;
      continue;
    }
    if (!inComment) {
      const [, lead, mark] = MARK.exec(line) ?? [];
      if (mark) {
        fence = { mark, lead: lead.replace(/[^\s>]/g, ' ') };
        continue;
      }
    }
    let pos = 0;
    while (pos < line.length) {
      if (inComment) {
        const close = /--!?>/.exec(line.slice(pos));
        if (!close) break;
        pos += close.index + close[0].length;
        inComment = false;
      } else {
        const rest = line.slice(pos);
        const openIdx = rest.indexOf('<!--');
        if (openIdx < 0) break;
        const codeM = INLINE_CODE_ONE.exec(rest);
        if (codeM && codeM.index < openIdx) {
          pos += codeM.index + codeM[0].length;
          continue;
        }
        const after = rest.slice(openIdx + 4);
        if (after.startsWith('>')) { pos += openIdx + 5; continue; }
        if (after.startsWith('->')) { pos += openIdx + 6; continue; }
        pos += openIdx + 4;
        inComment = true;
      }
    }
  }
  return Boolean(fence) || inComment;
}

// Strict exact full authorized seat/alias match only (rejects substring/malformed names like unknown-codex).
const resolveVoice = raw => VOICES.get(String(raw || '').toLowerCase()) ?? null;

const VERDICT_TAG = /^<!-- vs-verdict reviewer=(\w+) round=([1-9]\d*) verdict=(CODE_PASS|PASS|FIX_FIRST|HOLD|BLOCKING|WITHDRAWN) at=([a-f0-9]{40}) -->\s*$/;
const HOLD_TAG = /^<!-- vs-hold reviewer=([a-zA-Z][\w-]*)(?: round=([1-9]\d*))?(?: at=([a-f0-9]{40}))? -->\s*$/;
const CHAIR_HOLD_TAG = /^<!-- vs-chair action=hold(?: round=([1-9]\d*))?(?: at=([a-f0-9]{40}))? -->\s*$/;
const CHAIR_CLEAR_TAG = /^<!-- vs-chair action=clear round=([1-9]\d*) at=([a-f0-9]{40}) -->\s*$/;
const ALLOW_SIZE = /^<!-- vs-chair action=allow_size(?: (?:at=[a-f0-9]{40}|pr=([1-9]\d*)))? -->\s*$/;

// Extracts a valid vs-verdict tag from the last non-empty line, rejecting fenced code blocks and open HTML comments.
function splitTag(lines) {
  const last = lines.findLastIndex(line => line.trim());
  if (last < 0) return { rest: lines, tag: null };
  const m = VERDICT_TAG.exec(lines[last]);
  const signer = m && VOICES.get(m[1].toLowerCase());
  if (!signer || isBlockedAbove(lines.slice(0, last).join('\n'))) return { rest: lines, tag: null };
  return {
    rest: lines.slice(0, last),
    tag: { signer, round: Number(m[2]), verdict: m[3].replace('_', ' '), sha: m[4], line: m[0].trimEnd(), all: false },
  };
}

function pinnedSha(all) {
  const { tag } = splitTag(all);
  return tag?.verdict === 'CODE PASS' ? tag.sha : null;
}

// Retained for waiting_work.js legacy Artoo record filtering.
const ADVISORY = /\bnot[ \t*_]+an?[ \t*_]+(?:(?:new|separate|extra|further)[ \t*_]+)?merge[ \t-]+(?:gate|block|hold)\b|\bnot[ \t*_]+(?:an?[ \t*_]+(?:(?:new|separate|extra|further)[ \t*_]+)?(?:merge[ \t-]+)?|merge-)?block(?:er|ing)\b|\bnon-?blocking\b/gi;
const advisoryNote = line => /^[^\w>]*Artoo\b/i.test(String(line || '')) &&
  /\badvisory\b/i.test(line = String(line || '').replace(ADVISORY, 'advisory')) &&
  !/\b(?:is|are|remains?) (?:still |now )?(?:an? )?(?:\w+ )?blockers?\b/i.test(line);

// Scans a comment for all valid machine tags outside code fences and open HTML comments.
function opening(body) {
  const all = normalizeBody(body).replace(/^(?:[^\S\n]*\n)+/, '').split('\n');
  const { rest: lines, tag } = splitTag(all);
  const last = all.findLastIndex(line => line.trim());
  const passes = [], stops = [];
  if (tag) (['CODE PASS', 'PASS'].includes(tag.verdict) ? passes : stops).push(tag);
  for (let i = 0; i <= last; i++) {
    const line = all[i];
    const hold = HOLD_TAG.exec(line);
    const chairHold = !hold && CHAIR_HOLD_TAG.exec(line);
    const chairClear = !hold && !chairHold && i === last && CHAIR_CLEAR_TAG.exec(line);
    if (!hold && !chairHold && !chairClear) continue;
    if (isBlockedAbove(all.slice(0, i).join('\n'))) continue;
    if (chairClear) {
      passes.push({ signer: 'chair', round: Number(chairClear[1]), verdict: 'CLEAR', sha: chairClear[2], all: false });
    } else if (chairHold) {
      stops.push({ signer: 'chair', round: Number(chairHold[1] ?? 0), verdict: 'HOLD', sha: chairHold[2], all: true });
    } else {
      const signer = resolveVoice(hold[1]);
      if (signer) stops.push({ signer, round: Number(hold[2] ?? 0), verdict: 'HOLD', sha: hold[3], all: true });
    }
  }
  const said = [...passes, ...stops];
  const chaired = all.some(line => /^<!-- vs-chair\b/.test(line));
  return { lines, tag, first: 0, said, alone: said.length > 0, chaired };
}

// R603 (Bundle A3a, issue 5347): <!-- vs-chair action=allow_size --> (or legacy at=<40-hex> or matching pr=<N>) allows a PR over the
// added source line cap of pr_preflight.js across follow-up fix pushes on the same PR. When pr=<N> is present it must match prNumber.
const chairAllowsSize = (comments, _sha, prNumber) => {
  const prNum = /^[1-9]\d*$/.test(String(prNumber ?? '')) ? Number(prNumber) : null;
  return timeline(comments).some(({ body }) => {
    const lines = normalizeBody(body).trimEnd().split('\n');
    const above = lines.slice(0, -1).join('\n');
    const m = ALLOW_SIZE.exec(lines.at(-1) ?? '');
    if (!m || isBlockedAbove(above)) return false;
    return m[1] === undefined || (prNum !== null && Number(m[1]) === prNum);
  });
};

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

// What the owner's account said on a PR, in posting order: comments and submitted (non-PENDING, non-DISMISSED) reviews.
const when = post => post.created_at ?? post.submitted_at ?? '';
const timeline = (comments, reviews = []) => [...comments, ...reviews.filter(({ state }) => !['PENDING', 'DISMISSED'].includes(state))]
  .filter(post => isOwner(post.user?.login))
  .sort((a, b) => when(a) < when(b) ? -1 : Number(when(a) > when(b)));

// Stops count from their last edit; passes/clears count from posting time. On a tie, stops come last.
const saidAt = (post, stops) => stops && post.updated_at > when(post) ? post.updated_at : when(post);
const inOrder = said => said.sort((a, b) => a.at < b.at ? -1 : a.at > b.at ? 1 : a.at ? a.stops - b.stops : 0);

const CHAIR_ROUND = 3;

function stands(said, heads) {
  let failed = null, open = false, held = null;
  for (const { stops, chair, turn, sha } of inOrder([...said])) {
    const lifts = had => had && turn >= had.turn && (sha === had.sha || heads.includes(sha));
    if (stops && chair) held = { turn: Math.max(turn, held?.turn ?? 0), sha };
    else if (stops) { open = true; if (turn >= (failed?.turn ?? 0)) failed = { turn, sha }; }
    else if (!chair) open = false;
    else { if (lifts(held)) held = null; if (lifts(failed)) open = false; }
  }
  return { failed: open ? failed : null, held };
}

const chairSaid = (post, { verdict, round, sha }) => ({
  at: saidAt(post, verdict === 'HOLD'), stops: verdict === 'HOLD', chair: true, turn: round, sha,
});

// Round 3+ FIX_FIRST telemetry and explicit Chair hold state, parsed strictly from machine tags.
function round4ChairGate(comments, reviews = [], heads = []) {
  const said = [];
  let round = 0;
  for (const post of timeline(comments, reviews)) {
    const { said: tags } = opening(post.body);
    for (const item of tags) {
      if (item.signer === 'chair') {
        said.push(chairSaid(post, item));
      } else if (item.verdict === 'FIX FIRST') {
        round = Math.max(round, item.round);
        said.push({ at: saidAt(post, true), stops: true, chair: false, turn: item.round, sha: item.sha ?? post.commit_id });
      }
    }
  }
  const headList = [heads].flat().filter(Boolean);
  const { failed, held } = stands(said, headList);
  const failing = Boolean(failed) && round >= CHAIR_ROUND;
  const left = [held, failing && failed].filter(Boolean);
  return {
    round,
    blocked: left.length > 0,
    held: Boolean(held),
    failing,
    asks: {
      round: Math.max(1, ...left.map(({ turn }) => turn)),
      sha: left.length > 0 && left.every(({ sha }) => sha === left[0].sha) ? left[0]?.sha : undefined,
    },
  };
}

// Machine-tag-only verdict reducer. Non-owner comments and prose without explicit machine tags produce nothing.
function newest(comments, passCounts, holdCounts, heads) {
  const heard = [], chairs = [];
  for (const post of comments) {
    if (!isOwner(post.user?.login)) continue;
    const { commit_id: on } = post;
    const { said } = opening(post.body);
    for (const item of said) {
      const { signer, verdict, sha, all } = item;
      if (signer === 'chair') {
        chairs.push(chairSaid(post, item));
        continue;
      }
      if (verdict === 'PASS') continue; // visual PASS neither passes nor holds code
      const stops = verdict !== 'CODE PASS';
      if (!stops) {
        const effectiveSha = on && on !== sha ? null : sha;
        if (passCounts(effectiveSha)) heard.push({ signer, verdict, stops: false, at: saidAt(post, false) });
      } else {
        const ids = [sha, on].filter(Boolean);
        if (holdCounts({ ids, loose: Boolean(all) })) heard.push({ signer, verdict, stops: true, at: saidAt(post, true) });
      }
    }
  }
  const words = new Map(inOrder(heard).map(({ signer, verdict }) => [signer, verdict]));
  return stands(chairs, [heads].flat().filter(Boolean)).held ? words.set('chair', 'HOLD') : words;
}

const verdictsAt = (comments, sha, _own = [], heads = [sha]) => sha
  ? newest(comments, pinned => pinned === sha, held => held.ids.some(id => sha.startsWith(id)), heads)
  : newest(comments, pinned => Boolean(pinned), () => true, heads);

// Whole-PR holds (vs-hold and vs-chair action=hold). Lifted only by a CODE_PASS at one of `shas` (or vs-chair clear).
const looseAt = (comments, shas, _own = []) => newest(comments, pinned => shas.includes(pinned), held => held.loose, shas);

// Who looks at a PR next, for pr_preflight.js.
function dispatchSeats({ comments, reviews = [], sha, ref = '', pr }) {
  const posts = timeline(comments, reviews), own = ownNumbers(pr, ref);
  const latest = verdictsAt(posts, undefined, own, [sha]), here = verdictsAt(posts, sha, own);
  const holds = new Map([...looseAt(posts, [sha], own), ...here, ...latest].filter(([, word]) => word !== 'CODE PASS'));
  const families = new Set(FAMILIES.values());
  let authors = new Set();
  try { authors = authorFamilies(ref, []); } catch { /* branch does not name an author family */ }
  const reviewer = name => families.has(name) && !authors.has(name);
  const blocking = [...holds.keys()].filter(reviewer).sort();
  const others = [...holds].filter(([name]) => !reviewer(name)).map(([name, word]) => `${name} ${word}`).join(' and ');
  const also = others && ` Also held by ${others}, and only its own word lifts that.`;
  const passed = [...new Set([...latest, ...here].filter(([name, word]) => word === 'CODE PASS' && reviewer(name) && !holds.has(name)).map(([name]) => name))].sort();
  const older = passed.filter(name => here.get(name) !== 'CODE PASS');
  const { round, held } = round4ChairGate(comments, reviews, sha);
  if (held) return { seats: [], why: 'Nobody looks again until the Board Chair lifts the hold (R597).' + also };
  if (blocking.length) return { seats: blocking, why: `R${round + 1}: only a seat that blocks looks at the fixes.${passed.length ? ` Do not send ${passed.join(' or ')} again before that block is cleared.` : ''}${also}` };
  if (others) return { seats: [], why: `Held by ${others}, and only its own word lifts that.` };
  if (older.length) return { seats: older, why: 'No block is left. A seat that passed an older commit looks once more at this head, unless rebase_equiv.js proves a pure rebase (R594).' };
  if (passed.length) return { seats: [], why: `Passed at this head by ${passed.join(' and ')}.${passed.length < 2 ? ' That is enough for one-seat work. Any other PR still needs a second model family.' : ''}` };
  return { seats: null, why: 'R1: send every seat its review tier asks for (tools/ci/review_tier.js reads it from the diff), none from the model family that built it.' };
}

// ---- R594 carry-forward proof

function checkReceipt(receipt, sha) {
  if (receipt?.tool !== 'rebase_equiv' || receipt.version !== equiv.VERSION || receipt.status !== 'EQUIVALENT' ||
      ![receipt.old, receipt.new, receipt.base].every(id => typeof id === 'string' && /^[a-f0-9]{40}$/.test(id))) {
    throw new Error('The carry-forward receipt is not an EQUIVALENT rebase_equiv.js result. This head needs a new blind review.');
  }
  if (receipt.new !== sha || receipt.old === sha) throw new Error('The carry-forward receipt is for another head. Nothing was posted.');
}

function checkCarry({ receipt, sha, pr, ref, authors, api, compare }) {
  const against = api(`repos/${REPO}/compare/${receipt.base}...main`);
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

const ownNumbers = (pr, ref) => [String(pr), ...[...String(ref).matchAll(/issue-(\d+)/g)].map(([, issue]) => issue)];

function checkPasses({ receipt, sha, pr, ref, authors, api, need = 2, what = 'Carry-forward' }) {
  const all = route => api(`repos/${REPO}/${route}`, ['--paginate', '--slurp']).flat();
  const posts = timeline(all(`issues/${pr}/comments`), all(`pulls/${pr}/reviews`));
  const own = ownNumbers(pr, ref), heads = [receipt.old, sha], before = verdictsAt(posts, receipt.old, own, heads);
  const families = new Set(FAMILIES.values());
  const passed = [...before].filter(([signer, verdict]) => verdict === 'CODE PASS' && families.has(signer) && !authors.has(signer))
    .map(([signer]) => signer).sort();
  const held = [...before, ...verdictsAt(posts, sha, own, heads), ...looseAt(posts, heads, own), ...verdictsAt(posts, undefined, own, heads)]
    .filter(([, verdict]) => verdict !== 'CODE PASS');
  if (held.length) throw new Error('A review still holds this PR: ' + [...new Set(held.map(hold => hold.join(' ')))].join(', '));
  if (passed.length < need) {
    throw new Error(`${what} needs CODE PASS from ${need === 1 ? 'one non-author model family' : 'two non-author model families'} on this PR at ${receipt.old}. Found: ${passed.join(', ') || 'none'}.`);
  }
  return passed;
}

// ---- Main branch health & disjoint bookkeeping tolerance

const ignoredOnMain = file => typeof file === 'string' &&
  MAIN_IGNORES.some(rule => rule.endsWith('/**') ? file.startsWith(rule.slice(0, -2)) : file === rule);

const BOOKKEEPING_DOC = /^(?:docs\/.+\.(?:md|txt)|contrib\/.+\.md)$/i;
const isDisjointBookkeeping = file => typeof file === 'string' && !file.split('/').includes('..') &&
  (ignoredOnMain(file) || BOOKKEEPING_DOC.test(file));

// True only when `toSha` is strictly ahead of `fromSha`, GitHub lists all changed files (< 300), every changed/renamed file
// (both previous_filename and filename) is a non-executable bookkeeping/docs path, and none overlap with `touched`.
function isBookkeepingAdvance(api, fromSha, toSha, touched = new Set()) {
  if (!/^[a-f0-9]{40}$/.test(fromSha || '') || !/^[a-f0-9]{40}$/.test(toSha || '')) return false;
  if (fromSha === toSha) return true;
  try {
    const { status, files } = api(`repos/${REPO}/compare/${fromSha}...${toSha}`);
    if (status !== 'ahead' || !Array.isArray(files) || !files.length || files.length >= 300) return false;
    if (files.some(f => f.status === 'renamed' && !f.previous_filename)) return false;
    const paths = files.flatMap(f => f.previous_filename === undefined ? [f.filename] : [f.filename, f.previous_filename]);
    return paths.length > 0 && paths.every(file => isDisjointBookkeeping(file) && !touched.has(file));
  } catch {
    return false;
  }
}

function mainTip(api) {
  const { sha } = api(`repos/${REPO}/commits/main`);
  if (!/^[a-f0-9]{40}$/.test(sha)) throw new Error('GitHub gave no current main commit. Nothing was posted.');
  return sha;
}

const fullSweep = runs => runs.find(r => (r.status === 'completed' || r.run_attempt > 1) &&
  (r.event === 'schedule' || (r.event === 'workflow_dispatch' && r.conclusion !== 'cancelled')));
function sweepProblem(runs) {
  const sweep = fullSweep(runs);
  return !sweep || sweep.conclusion === 'success' ? '' : `main is red in its newest full sweep (${sweep.event}, ` +
    `${sweep.conclusion || sweep.status} at ${sweep.head_sha}, run ${sweep.id}), and only a newer green full sweep clears it`;
}

const mainPage = api => api(`repos/${REPO}/actions/workflows/main_checks.yml/runs?branch=main&per_page=100`).workflow_runs || [];
const mainRuns = api => mainPage(api).filter(r => r.head_branch === 'main' && r.conclusion !== 'skipped');

function runsProblem(runs) {
  const newest = runs.find(r => r.event !== 'schedule' || r.conclusion === 'success');
  if (!newest) return { problem: 'no main checks run was found' };
  const named = `at ${newest.head_sha}, run ${newest.id}`;
  return { newest, named, problem: newest.status !== 'completed' ? `the newest main checks run has not finished (${newest.status} ${named})`
    : newest.conclusion === 'cancelled' ? `the newest main checks run was cancelled (${named})`
      : newest.conclusion !== 'success' ? `main is red (${newest.conclusion} ${named})` : sweepProblem(runs) };
}

const ACTIVE = ['requested', 'waiting', 'pending', 'queued', 'in_progress'];
const attempt = run => run.run_attempt ?? 1;
const ending = run => run.status === 'completed' ? run.conclusion ?? 'completed' : 'not finished';

function addRow(found, run) {
  const had = found.get(run.id);
  if (!had || attempt(run) > attempt(had)) found.set(run.id, run);
  if (!had || attempt(run) !== attempt(had)) return;
  const said = new Set([...had.said ?? [ending(had)], ending(run)]);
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

function sweepUnproved(runs) {
  const swept = [...runs].sort((a, b) => b.id - a.id);
  return fullSweep(swept) ? sweepProblem(swept) : 'no finished full sweep of main was found, nightly or manual, so nothing proves all of it green';
}

const DAY = 24 * 60 * 60 * 1000;
function stillOpen(runs) {
  const newest = Math.max(...runs.map(r => Date.parse(r.created_at)).filter(Number.isFinite));
  const stuck = r => r.status === 'queued' && newest - Date.parse(r.created_at) > DAY;
  const open = runs.find(r => r.status !== 'completed' && !(r.run_attempt === 1 && (r.event === 'schedule' || stuck(r))));
  return open ? `a main checks run has not finished (${open.status} at ${open.head_sha}, run ${open.id})` : '';
}

function mainChecks(api) {
  const tip = mainTip(api), { newest, named, problem } = runsProblem(mainRuns(api));
  if (problem || newest.head_sha === tip) return { tip, problem };
  const { status, files } = api(`repos/${REPO}/compare/${newest.head_sha}...${tip}`);
  const untested = `main at ${tip} is untested, the newest green run is ${named}`;
  if (status !== 'ahead' || !Array.isArray(files) || files.length >= 300) return { tip, problem: untested };
  const code = files.flatMap(f => [f.filename, ...f.previous_filename === undefined ? [] : [f.previous_filename]]).filter(file => !ignoredOnMain(file));
  return { tip, problem: code.length ? `${untested}, and ${code.slice(0, 3).join(', ')} changed since` : '' };
}

const refuseMethod = ({ auto_merge: auto }) => {
  if (auto && String(auto.merge_method).toLowerCase() !== 'squash') {
    throw new Error(`Not merging: auto-merge is already on with the method "${auto.merge_method}", not squash. Turn it off and run this again. Nothing was posted.`);
  }
};

const isLogin = login => typeof login === 'string' && login !== '';
function viewerLogin(api) {
  const { login } = api('user');
  if (!isLogin(login)) throw new Error('GitHub did not say which account is signed in, so an own PR cannot be told from another one. Nothing was posted.');
  return login;
}
const eligible = info => !info.draft && info.base?.ref === 'main' && info.head?.repo?.full_name === REPO;

// Verifies whether a single own PR has all required machine-tagged verdicts at `sha` (or verified carry-forward) with no standing holds,
// so single-PR MERGE can execute a direct REST squash merge cleanly instead of stalling in mergeable_state=blocked behind bot comments.
function requiredVerdictsMet({ pr, sha, info, api, authorFamily = [], carried = false }) {
  try {
    const all = route => api(`repos/${REPO}/${route}`, ['--paginate', '--slurp']).flat();
    const comments = all(`issues/${pr}/comments`), reviews = all(`pulls/${pr}/reviews`);
    if (approvalHeld(reviews)) return { ok: false, why: 'Board has requested changes' };
    const posts = timeline(comments, reviews);
    if (round4ChairGate(comments, reviews, sha).held) return { ok: false, why: 'Board Chair holds this PR' };
    const ownNums = ownNumbers(pr, info.head.ref);
    const here = verdictsAt(posts, sha, ownNums);
    const held = [...here, ...looseAt(posts, [sha], ownNums), ...verdictsAt(posts, undefined, ownNums, [sha])]
      .filter(([, verdict]) => verdict !== 'CODE PASS');
    if (held.length) return { ok: false, why: `standing hold: ${held.map(h => h.join(' ')).join(', ')}` };
    if (carried) return { ok: true, passed: ['carried'] };
    const authors = authorFamilies(info.head.ref, authorFamily);
    const families = new Set(FAMILIES.values());
    const passed = [...here].filter(([signer, verdict]) => verdict === 'CODE PASS' && families.has(signer) && !authors.has(signer))
      .map(([signer]) => signer).sort();
    let need = 2, needCoder = true;
    try {
      const rawFiles = api(`repos/${REPO}/pulls/${pr}/files?per_page=100`, ['--paginate', '--slurp']).flat();
      const count = info.changed_files;
      if (Array.isArray(rawFiles) && rawFiles.length > 0 && (!Number.isInteger(count) || rawFiles.length === count)) {
        const STATUS = { added: 'A', modified: 'M', removed: 'D' };
        const mapped = rawFiles.map(({ filename, status, additions, deletions, patch }) => {
          const s = STATUS[status];
          const text = (additions || 0) + (deletions || 0) > 0 || patch !== undefined;
          return { path: filename, status: s, oldMode: '100644', newMode: s === 'D' ? '000000' : '100644', added: text ? additions : null, deleted: text ? deletions : null };
        });
        const issue = /issue-(\d+)/.exec(info.head.ref)?.[1];
        const { tier, seats } = classifyDiff(mapped, { issue });
        need = seats;
        needCoder = tier === '2' || (tier === '1' && mapped.some(f => !NO_CODE_FILE.test(f.path)));
      }
    } catch { /* fail closed to Tier 2 (need = 2, needCoder = true) */ }
    if (passed.length < need) return { ok: false, why: `needs ${need} non-author CODE PASS at ${sha}, found ${passed.length}` };
    if (needCoder && !passed.some(name => ['claude', 'codex'].includes(name))) {
      return { ok: false, why: `needs Opus or Astra CODE PASS at ${sha}, found ${passed.join(', ') || 'none'}` };
    }
    return { ok: true, passed };
  } catch (error) {
    return { ok: false, why: error.message };
  }
}

const VERDICT_TAGS = new Map([
  ['CODE PASS', 'CODE_PASS'],
  ['PASS', 'PASS'],
  ['FIX FIRST', 'FIX_FIRST'],
  ['HOLD', 'HOLD'],
  ['BLOCKING', 'BLOCKING'],
  ['WITHDRAWN', 'WITHDRAWN'],
  ['DO NOT MERGE', 'HOLD'],
  ['COMBINE FIRST', 'HOLD'],
  ['APPROVE WITH CHANGES', 'HOLD'],
  ['REQUEST CHANGES', 'HOLD'],
  ['CHANGES REQUESTED', 'HOLD'],
]);

function verdictMachineTag({ reviewer, verdict, sha, round = 1, notes = '' }) {
  if (['MERGE', 'APPROVE', CARRY].includes(verdict)) return '';
  const signer = VOICES.get(reviewer);
  if (!signer) return '';
  const tagWord = VERDICT_TAGS.get(verdict);
  if (tagWord) {
    const existing = splitTag(normalizeBody(notes).split('\n')).tag;
    if (existing && existing.signer === signer && existing.sha === sha && existing.verdict === tagWord.replace('_', ' ')) {
      return '';
    }
    const r = /^[1-9]\d*$/.test(String(round)) ? Number(round) : 1;
    return `<!-- vs-verdict reviewer=${reviewer} round=${r} verdict=${tagWord} at=${sha} -->`;
  }
  const existingHold = opening(notes).said.some(item => item.signer === signer && item.verdict === 'HOLD' && item.sha === sha);
  return existingHold ? '' : `<!-- vs-hold reviewer=${reviewer} at=${sha} -->`;
}

function assertEmittedTagParses({ body, reviewer, verdict, sha }) {
  const signer = VOICES.get(reviewer);
  const tagWord = VERDICT_TAGS.get(verdict);
  const expectedVerdict = tagWord ? tagWord.replace('_', ' ') : 'HOLD';
  const matched = opening(body).said.some(item => item.signer === signer && item.verdict === expectedVerdict && item.sha === sha);
  if (!matched) {
    throw new Error(`Assembled comment body hides its ${tagWord ? 'vs-verdict' : 'vs-hold'} tag (e.g. unclosed code fence or HTML comment in notes). Fix notes and retry. Nothing was posted.`);
  }
}

const isSelfApprove422 = (error, author, viewer) => /HTTP 422|422 Unprocessable/i.test(String(error?.message || '')) &&
  (/approve your own|own pull request/i.test(String(error?.message || '')) ||
    (isLogin(author) && isLogin(viewer) && author.toLowerCase() === viewer.toLowerCase()));

const postVerdict = (args, run = gh, compare = equiv.compare) => decide(args, run, compare);

function decide({ pr, sha, reviewer, verdict, signoff, notes, receipt, repairMain = false, authorFamily = [], dryRun = false, round = 1 }, run, compare, batch) {
  if (!/^[1-9]\d*$/.test(pr) || !/^[a-f0-9]{40}$/i.test(sha) || !REVIEWERS.has(reviewer) ||
      !verdict?.trim() || /[\r\n]/.test(verdict) || !['no-ryan-signoff', 'hold-for-ryan'].includes(signoff)) {
    throw new Error('Expected a PR number, full reviewed SHA, reviewer, verdict and explicit sign-off status.');
  }
  sha = sha.toLowerCase();
  verdict = verdict.trim().toUpperCase();
  const pull = `repos/${REPO}/pulls/${pr}`;
  const approves = ['MERGE', 'APPROVE'].includes(verdict);
  const carries = receipt !== undefined;
  if (carries !== (verdict === CARRY) && !(carries && approves)) {
    throw new Error(`A carry-forward receipt goes with ${CARRY}, MERGE or APPROVE, and ${CARRY} needs one.`);
  }
  if (carries && reviewer !== 'board') throw new Error('Only the Board carries reviews forward.');
  if (authorFamily.length && !carries) throw new Error('--author-family only goes with a carry-forward receipt.');
  if (carries) checkReceipt(receipt, sha);
  if (repairMain && !approves) throw new Error('--repair-main only goes with MERGE or APPROVE.');
  const machineTag = verdictMachineTag({ reviewer, verdict, sha, round, notes });
  let body = [`${REVIEWERS.get(reviewer)} (review): ${verdict} at ${sha}`, notes.trim() ? notes.trimEnd() : '', machineTag].filter(Boolean).join('\n\n');
  if (!approves && verdict !== CARRY) assertEmittedTagParses({ body, reviewer, verdict, sha });
  const api = (route, flags = []) => JSON.parse(run(['api', '--hostname', 'github.com', route, ...flags]));
  const send = (method, route, data) => JSON.parse(run(['api', '--hostname', 'github.com', '-X', method, route, '--input', '-'], JSON.stringify(data)));
  const post = (route, data) => send('POST', route, data);
  const currentHead = info => info.state === 'open' && info.head?.sha === sha;
  const info = api(pull);
  if (!currentHead(info)) throw new Error('PR closed or head changed. Review the current commit before posting.');

  let main;
  function recheck() {
    if (approvalHeld(api(`${pull}/reviews`, ['--paginate', '--slurp']).flat())) throw new Error('The Board has requested changes. Nothing was posted.');
    if (carries) {
      checkPasses({ receipt, sha, pr, ref: info.head.ref, authors: authorFamilies(info.head.ref, authorFamily), api });
      if (hostedChecks(api, sha, info.head.ref) !== 'green') throw new Error('All checks is no longer green at the new head. Nothing was posted.');
    }
    if (batch) batch.recheck();
    else if (main) {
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
    if (dryRun) return `Dry run: would post comment (${verdict}) at ${sha}. Nothing was posted.`;
    post(`repos/${REPO}/issues/${pr}/comments`, { body });
    return reason;
  }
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

  const author = before.user?.login;
  let viewer = batch ? batch.viewer : undefined;
  const getViewer = () => (viewer ??= viewerLogin(api));
  let own = isLogin(author) && author.toLowerCase() === getViewer().toLowerCase();
  let [event, state, what, What] = own ? ['COMMENT', 'COMMENTED', 'receipt', 'Receipt'] : ['APPROVE', 'APPROVED', 'approval', 'Approval'];
  if (!batch) {
    const preGate = requiredVerdictsMet({ pr, sha, info: before, api, authorFamily, carried: carries });
    if (!preGate.ok) {
      throw new Error(dryRun
        ? `Dry run: would refuse to merge (${preGate.why}). Nothing was posted.`
        : `Not merging: ${preGate.why}. Nothing was posted.`);
    }
  }
  if (dryRun) {
    const direct = !batch && own && green && before.mergeable === true;
    return `Dry run: would post ${what} at ${sha} and ${direct ? 'REST squash merge' : 'request squash auto-merge'}. Nothing was posted.`;
  }

  const tag = `<!-- review_verdict run ${randomUUID()} -->`;
  let approval;
  if (batch) batch.tag = tag;
  function takeBack() {
    if (own) return 'The receipt is only a comment, so it approves nothing.';
    try {
      const ids = approval?.id ? [approval.id] : api(`${pull}/reviews`, ['--paginate', '--slurp']).flat()
        .filter(review => isOwner(review.user?.login) && review.state === 'APPROVED' && String(review.body || '').includes(tag)).map(review => review.id);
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
  try {
    approval = post(`${pull}/reviews`, { event, commit_id: sha, body: `${body}\n\n${tag}` });
  } catch (error) {
    // Bundle A3b (issue 5353): when APPROVE hits GitHub HTTP 422 on a self-approve (single-owner account), fall back to a COMMENT receipt.
    if (event === 'APPROVE' && isSelfApprove422(error, author, viewer)) {
      own = true;
      [event, state, what, What] = ['COMMENT', 'COMMENTED', 'receipt', 'Receipt'];
      try {
        approval = post(`${pull}/reviews`, { event, commit_id: sha, body: `${body}\n\n${tag}` });
      } catch (fallbackError) {
        throw new Error(`The ${what} request failed: ${fallbackError.message}. Auto-merge was not requested. ${takeBack()}`);
      }
    } else {
      throw new Error(`The ${what} request failed: ${error.message}. Auto-merge was not requested. ${takeBack()}`);
    }
  }
  if (approval?.state !== state || approval.commit_id !== sha) stop('GitHub did not confirm it at the reviewed commit.');

  let last;
  let directMerge = null;
  try {
    const after = api(pull);
    if (after.merged && after.head?.sha === sha) return `${own ? 'Receipt posted' : 'Approved'} and already merged at the reviewed commit.`;
    last = recheck();
    // Bundle A3b (issue 5353): enforce full requiredVerdictsMet gate before BOTH PUT /merge and gh pr merge --auto --squash
    // for own AND non-own PRs, regardless of hosted check state or mergeable value (also covers HTTP 422 self-approve fallback).
    if (!batch) {
      const postGate = requiredVerdictsMet({ pr, sha, info: last, api, authorFamily, carried: carries });
      if (!postGate.ok) throw new Error(postGate.why);
      if (own && green && last.mergeable === true) {
        const checksNow = hostedChecks(api, sha, last.head.ref);
        if (checksNow !== 'green') throw new Error(`All checks is ${checksNow} at ${sha}.`);
        const issueNum = /issue-(\d+)/.exec(last.head.ref)?.[1];
        directMerge = {
          sha,
          merge_method: 'squash',
          ...(issueNum ? { commit_message: `Refs #${issueNum}` } : {}),
        };
      }
    }
  } catch (error) { stop(error.message); }
  const done = `${own ? 'Receipt posted on an own PR' : 'Approved'} at ${sha}. ${green ? 'All checks green.' : 'All checks not green; GitHub enforces the required check.'}`;

  try {
    if (batch) {
      const landed = send('PUT', `${pull}/merge`, { sha, merge_method: 'squash' });
      if (landed.merged !== true) throw new Error(landed.message || 'GitHub did not confirm the merge');
      return done;
    }
    if (directMerge) {
      const landed = send('PUT', `${pull}/merge`, directMerge);
      if (landed.merged !== true) throw new Error(landed.message || 'GitHub did not confirm the merge');
      return `${done}\nMerged via REST squash at ${sha}${landed.sha ? ` (squash ${landed.sha})` : ''}.`;
    }
    const result = run(['pr', 'merge', pr, '--repo', `github.com/${REPO}`, '--auto', '--squash', '--match-head-commit', sha]);
    return `${done}${result ? `\n${result}` : ''}`;
  } catch (error) {
    let now;
    try { now = api(pull); } catch { /* now stays unset, which counts as refused */ }
    if (now?.head?.sha === sha && (now.merged || (!batch && currentHead(now) && eligible(now) && !last.auto_merge && String(now.auto_merge?.merge_method).toLowerCase() === 'squash'))) {
      return `${done}\nThe merge request ended with an error, but GitHub shows this PR ${now.merged ? 'merged' : 'with auto-merge on'}: ${error.message}`;
    }
    throw new Error(`${What} posted at ${sha}, but squash auto-merge failed: ${error.message}. ${now ? 'GitHub shows no merge and no new squash auto-merge.' : 'The PR could not be read again.'} ${takeBack()}`);
  }
}

// ---- R598 batch merges

function batchReady({ pr, sha, tierFor, authorFamily, api, wait }) {
  const pull = `repos/${REPO}/pulls/${pr}`;
  let info = api(pull);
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
  const { level, seats } = tierFor(info.head.ref);
  const passed = checkPasses({ receipt: { old: sha }, sha, pr, ref: info.head.ref, authors: authorFamilies(info.head.ref, authorFamily), api, need: seats, what: `Tier ${level}` });
  if (level === 2 && !passed.some(name => ['claude', 'codex'].includes(name))) throw new Error(`Tier 2 needs Opus or Astra as one of its two reviewers (RULEBOOK 2.10). Found: ${passed.join(', ')}`);
  return { info, passed };
}

function changedFiles(api, pr, count) {
  const files = api(`repos/${REPO}/pulls/${pr}/files?per_page=100`, ['--paginate', '--slurp']).flat();
  if (!files.length || files.length !== count) throw new Error(`GitHub listed ${files.length} of its ${count} changed files, so an overlap could hide`);
  return new Set(files.flatMap(f => f.previous_filename === undefined ? [f.filename] : [f.filename, f.previous_filename]));
}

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
  const tierFor = (pr, sha, ref) => {
    if (tiers.has(pr)) return tiers.get(pr);
    const issue = /issue-(\d+)/.exec(ref)?.[1], found = tier({ base: bases.get(pr), head: sha, issue });
    const read = typeof found?.tier === 'string' && Object.hasOwn(TIERS, found.tier) ? found : { tier: '2', reasons: [`review_tier.js gave no tier it knows: ${found?.tier}`] };
    const own = Number(read.tier[0]), level = Math.max(own, named.get(pr) ?? 0), raised = level > own;
    const says = `its diff is tier ${read.tier} (${read.reasons?.[0] ?? 'no reason given'})`;
    if (named.get(pr) < own) throw new Error(`it is named tier ${named.get(pr)}, and ${says}`);
    if (level > maxTier) throw new Error(`--max-tier is ${maxTier}, and ${raised ? 'it is named tier ' + level : says}`);
    const known = { level, seats: Math.max(TIERS[raised ? level : read.tier].seats, read.seats ?? 0), says: raised ? 'it is named tier ' + level : says };
    if (bases.has(pr)) tiers.set(pr, known);
    return known;
  };
  const ready = ({ pr, sha }) => batchReady({ pr, sha, tierFor: ref => tierFor(pr, sha, ref), authorFamily, api, wait });
  const attempt = (name, test) => { try { test(); } catch (error) { problems.push(`${name}: ${error.message.replace(' Nothing was posted.', '')}`); } };
  for (const { pr, sha } of prs) {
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
  let main;
  attempt('main', () => {
    main = mainChecks(api);
    const runs = main.problem ? [] : openAndNewest(api, wait), problem = main.problem || unsettled(runs) || sweepUnproved(runs) || stillOpen(runs);
    if (problem) throw new Error(problem);
  });
  const touchedSet = new Set(touched.keys());
  // Bundle A3b (issue 5353): tolerate main advancing by disjoint bookkeeping/docs commits since preflight ran.
  if (main) {
    for (const [pr, base] of bases) {
      if (base !== main.tip && !isBookkeepingAdvance(api, base, main.tip, touchedSet)) {
        problems.push(`PR ${pr} preflight: it ran on main at ${base || 'no known commit'}, and main is at ${main.tip}. Run the batch again`);
      }
    }
  }
  if (problems.length) throw new Error(`Batch refused. Nothing was posted or merged.\n- ${problems.join('\n- ')}`);
  const about = pr => `PR ${pr} (${tiers.get(pr).level < 2 ? `tier ${tiers.get(pr).level}, ` : ''}${passes.get(pr) ? 'CODE PASS from ' + passes.get(pr) : 'no review seat'})`;
  if (checkOnly) return `Batch check passed on green main ${main.tip}: ${names.map(about).join(', ')}. No file is shared. Nothing was posted or merged.`;

  const merged = [], squashes = [];
  let expectedTip = main.tip;
  const expected = () => expectedTip;
  function mainHolds() {
    const runs = openAndNewest(api, wait), tip = mainTip(api), ours = runs.filter(r => r.event === 'push' && squashes.includes(r.head_sha));
    if (tip !== expected()) {
      if (isBookkeepingAdvance(api, expected(), tip, touchedSet)) expectedTip = tip;
      else throw new Error(`main moved to ${tip} during this batch, and ${expected()} was expected`);
    }
    const ended = ours.find(r => r.run_attempt > 1 || [...r.said ?? [ending(r)]].some(said => !['not finished', 'cancelled'].includes(said)));
    const others = runs.filter(r => !ours.includes(r));
    if (ended) throw new Error(`the main checks run of this batch already ended (${ended.said ? [...ended.said].join(' and ') : ended.conclusion || ended.status} at ${ended.head_sha}, run ${ended.id}). Land the rest as a new batch on a green main`);
    const problem = unsettled(others) || runsProblem(others).problem || sweepUnproved(others) || stillOpen(others);
    if (problem) throw new Error(problem);
  }
  const approvedHere = (pr, tag) => Boolean(tag) && api(`repos/${REPO}/pulls/${pr}/reviews`, ['--paginate', '--slurp']).flat()
    .some(review => isOwner(review.user?.login) && String(review.body || '').includes(tag));

  function confirmSquash(pr) {
    let tip = mainTip(api);
    for (let i = 0; i < 10 && tip === expected(); i++) { wait(); tip = mainTip(api); }
    const { merge_commit_sha: squash } = api(`repos/${REPO}/pulls/${pr}`);
    if (!/^[a-f0-9]{40}$/.test(squash)) throw new Error('GitHub gave no squash commit for it');
    const parents = (api(`repos/${REPO}/commits/${squash}`).parents || []).map(parent => parent.sha);
    if (parents.length !== 1 || (parents[0] !== expected() && !isBookkeepingAdvance(api, expected(), parents[0], touchedSet))) {
      throw new Error(`its squash ${squash} landed on ${parents.join(' and ') || 'nothing'}, and ${expected()} was expected`);
    }
    if (tip !== squash && !isBookkeepingAdvance(api, squash, tip, touchedSet)) {
      throw new Error(`main is at ${tip}, not at its squash ${squash}`);
    }
    squashes.push(squash);
    expectedTip = tip;
  }

  for (const { pr, sha } of prs) {
    const order = { main, viewer, recheck: () => { ready({ pr, sha }); mainHolds(); } };
    try {
      if (merged.length) wait();
      decide({ pr, sha, reviewer: 'board', verdict: 'MERGE', signoff, notes: `${notes.trimEnd()}\n\n${BATCH_ON}${main.tip}: ${names.map(about).join(', ')}.`.trim() }, run, equiv.compare, order);
    } catch (error) {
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

function cancelEarlier(squashes, run, wait) {
  const tip = squashes.at(-1), route = `repos/${REPO}/actions`, stopped = [], failed = [];
  const pushes = sha => (JSON.parse(run(['api', '--hostname', 'github.com', `${route}/workflows/main_checks.yml/runs?branch=main&event=push&head_sha=${sha}&per_page=100`])).workflow_runs || [])
    .filter(r => r.head_sha === sha && r.event === 'push' && r.head_branch === 'main');
  try {
    let last = pushes(tip);
    for (let i = 0; i < 5 && !last.length; i++) { wait(); last = pushes(tip); }
    if (!last.some(r => ACTIVE.includes(r.status) || r.conclusion === 'success')) return `No earlier run was cancelled: GitHub shows no main checks run for ${tip} that waits, runs or is green.`;
    for (const sha of squashes.slice(0, -1).reverse()) for (const { id, status } of pushes(sha)) {
      if (!ACTIVE.includes(status) || !Number.isInteger(id)) continue;
      try { run(['api', '--hostname', 'github.com', '-X', 'POST', `${route}/runs/${id}/cancel`]); stopped.push(`${id} at ${sha}`); } catch (error) { failed.push(`${id} at ${sha} (${error.message})`); }
    }
  } catch (error) { failed.push(`the runs could not be read (${error.message})`); }
  return [stopped.length ? `Cancelled the earlier main checks of this batch: ${stopped.join(', ')}.` : 'No earlier main checks run of this batch was open.',
    ...failed.length ? [`NOT cancelled, so the last run may wait longer: ${failed.join(', ')}.`] : []].join(' ');
}

const frictionOf = said => [[/request failed: [^]*HTTP 422/, 'self_approve_422', 'GitHub refused the review with HTTP 422', 'post it as a comment'],
  [/\(R597\)|CHAIR|chair HOLD/, 'chair_gate_regex', 'the Chair gate stopped the merge', 'the Board Chair rules or splits'],
  [/^Batch (?:refused|stopped)[^]*line cap/, 'oversized_pr_split', 'a PR of the batch is over the line cap', 'split the PR'],
  [/^Batch (?:refused|stopped)/, 'other', 'the batch was refused', 'fix the named PRs']].find(([kind]) => kind.test(said))?.slice(1);

module.exports = {
  frictionOf, chairAllowsSize, postVerdict, postBatch, batchReady, verdictsAt, looseAt, timeline,
  pinnedSha, splitTag, opening, advisoryNote, round4ChairGate, dispatchSeats,
  isDisjointBookkeeping, isBookkeepingAdvance, CHAIR_ROUND, MAIN_IGNORES,
};

if (require.main === module) {
  try {
    const { values, positionals } = parseArgs({ allowPositionals: true, options: {
      'carry-forward': { type: 'string' }, 'repair-main': { type: 'boolean' }, 'dry-run': { type: 'boolean' },
      round: { type: 'string' },
      'author-family': { type: 'string', multiple: true }, 'check-only': { type: 'boolean' }, tier0: { type: 'string', multiple: true },
      tier1: { type: 'string', multiple: true }, tier2: { type: 'string', multiple: true }, 'max-tier': { type: 'string' },
    } });
    const batch = positionals[0] === 'batch';
    if (batch ? values['carry-forward'] !== undefined || values['repair-main'] || values['dry-run']
      : values['check-only'] || values.tier0 || values.tier1 || values.tier2 || values['max-tier'] !== undefined) {
      throw new Error('--check-only, --tier0, --tier1, --tier2 and --max-tier only go with batch. --carry-forward, --repair-main and --dry-run never do. Nothing was posted.');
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
        '[--carry-forward RECEIPT.json [--author-family neon|claude|codex|deepseek|muse]...] [--repair-main] [--dry-run]');
    }
    const receipt = values['carry-forward'] === undefined ? undefined : JSON.parse(readFileSync(values['carry-forward'], 'utf8').replace(/^\uFEFF/, ''));
    console.log(postVerdict({ pr, sha, reviewer, verdict, signoff, notes: readFileSync(notesFile, 'utf8'), receipt, repairMain: values['repair-main'],
      authorFamily: values['author-family'], dryRun: values['dry-run'], round: values.round }));
  } catch (error) {
    console.error(error.message);
    const [type, cause, fix] = frictionOf(error.message) ?? [];
    if (type) logFriction({ type, cause, fix, pr: /^[1-9]\d*$/.exec(process.argv[2])?.[0] });
    process.exitCode = 1;
  }
}
