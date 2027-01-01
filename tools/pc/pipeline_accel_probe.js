'use strict';
// Is the merge pipeline stuck? A plain script with no model calls (issue 4738). A wrapper runs it every 30 to 45 minutes and wakes
// a read-only Accelerator agent only on exit 2.
//
//   node tools/pc/pipeline_accel_probe.js [--out DIGEST.md] [--friction FILE.jsonl] [--fixture DATA.json]
//
// It only reads. Every GitHub call is a GET, and the one file it writes is the digest, at most three lines, outside the repo.
// It never merges, posts, labels, reruns or claims anything: the Board Chair owns the queue.
//   exit 0  STATUS: GREEN    nothing is stuck
//   exit 2  STATUS: ALERT    at least one limit below is broken
//   exit 1  STATUS: UNKNOWN  something could not be read. That is no pass, and it replaces an older GREEN
// --fixture reads DATA.json (what live() returns) and calls nothing. Without --out it only prints, so a test run cannot replace
// the real digest.
const fs = require('node:fs');
const path = require('node:path');
const { execFile } = require('node:child_process');
const { parseArgs } = require('node:util');
const { REPO } = require('../ci/pr_preflight');
const { classifyDiff } = require('../ci/review_tier');
const { verdictsAt, looseAt, timeline, round4ChairGate } = require('./review_verdict');
const { TELEMETRY, FRICTION_FILE, TYPES } = require('./log_friction');
const { isBoardLog } = require('../../contrib/opus/tools/board_logs');

const DIGEST_FILE = path.join(TELEMETRY, 'accel_digest.md');
const MINUTE = 60e3, HOUR = 60 * MINUTE;
const LIMITS = {
  readyMany: 2, readyManyMinutes: 20, readyOneMinutes: 30,
  queueSeconds: 120, queueJobs: 15, queueHours: 2,
  frictionTimes: 3, frictionMinutes: 15, frictionHours: 6,
  loopMinutes: 15,
  debtStopTier2: 16, debtStopAll: 20, debtResume: 10,
};
const OWNER = 'rcbailey12';
// How often a list that moves is read.
const READS = 5;
const LINE = 320;

const time = iso => Date.parse(iso ?? '');
const minutes = ms => Math.floor(ms / MINUTE);
const newestFirst = rows => [...rows].sort((a, b) => time(b.created_at) - time(a.created_at) || b.id - a.id);

// ---- main

// A cancelled run was only pushed out of the queue by a newer merge, so it says nothing. As in review_verdict.js, a green push run
// does not clear a red nightly or manual sweep, because only those run every check (issue 4462).
function mainState(runs) {
  const rows = newestFirst(runs).filter(run => run.conclusion !== 'skipped');
  const done = rows.filter(run => run.status === 'completed' && run.conclusion !== 'cancelled');
  const sweep = done.find(run => ['schedule', 'workflow_dispatch'].includes(run.event));
  return { latest: done[0], red: [done[0], sweep].find(run => run && run.conclusion !== 'success'), busy: rows.find(run => run.status !== 'completed') };
}

// ---- pull requests. review_verdict.js reads every comment. Nothing here reads the words of a review.

const jobIssues = pr => [...pr.head.ref.matchAll(/issue-(\d+)/g)].map(([, issue]) => Number(issue));
const ownNumbers = pr => [pr.number, ...jobIssues(pr)].map(String);
// Who built the branch, by family. Nobody passes their own work.
const BUILDERS = { opus: 'claude', claude: 'claude', sonnet: 'claude', codex: 'codex', astra: 'codex', openai: 'codex', neon: 'neon', muse: 'muse', deepseek: 'deepseek' };
const builders = pr => new Set(pr.head.ref.toLowerCase().split(/[^a-z]+/).map(word => BUILDERS[word]).filter(Boolean));

// R603: tools/ci/review_tier.js says how many seats a PR needs. GitHub's file list holds no whole file text, so a story, JSON or project file is not
// proved harmless here and gets two seats, and so does a list that was cut. A late alert is better than code called ready too early.
const STATUS = { added: 'A', modified: 'M', removed: 'D' };
function tierOf(pr) {
  const files = (pr.files?.length === pr.changed_files && pr.files || []).map(({ filename, status, additions, deletions, patch }) => {
    const text = additions + deletions > 0 || patch !== undefined;
    const mapped = STATUS[status];
    return { path: filename, status: mapped, oldMode: '100644', newMode: mapped === 'D' ? '000000' : '100644', added: text ? additions : null, deleted: text ? deletions : null };
  });
  return classifyDiff(files, { issue: jobIssues(pr)[0] });
}

// The Chair gate at the head, as the merge tool asks it: a clear may name the commit that failed or the head (R597).
const gate = (pr, posts) => round4ChairGate(posts, [], pr.head.sha);
// What Neon may pass alone on a Tier 1 PR: documents, pictures, models and sounds. All else is code and needs Opus or Astra (R603).
const NO_CODE = /\.(?:md|png|jpe?g|webp|gif|svg|mp4|webm|pdf|glb|ogg|wav|mp3|ttf|otf|import|uid)$/i;

// How many passes this PR still lacks, or null while a finding, a hold or the Chair gate stands. The same questions review_verdict.js asks
// before a merge, on these posts.
function owed(pr, posts) {
  const own = ownNumbers(pr), here = verdictsAt(posts, pr.head.sha, own);
  const said = [...here, ...looseAt(posts, [pr.head.sha], own), ...verdictsAt(posts, undefined, own, [pr.head.sha])];
  const asked = posts.findLast(({ state }) => ['APPROVED', 'CHANGES_REQUESTED'].includes(state));
  if (said.some(([, word]) => word !== 'CODE PASS') || asked?.state === 'CHANGES_REQUESTED' || gate(pr, posts).held) return null;
  const authors = builders(pr), passes = [...here.keys()].filter(family => family !== 'board' && !authors.has(family));
  const { tier, seats, files } = pr.review, coder = tier === '2' || (tier === '1' && files.some(file => !NO_CODE.test(file.path)));
  return Math.max(seats - passes.length, coder && !passes.some(family => ['claude', 'codex'].includes(family)) ? 1 : 0);
}

// A FIX FIRST of round 3, where the gate must close.
const NONE = '0'.repeat(40);
const GATED = { user: { login: OWNER }, created_at: '2000-01-01T00:00:00Z',
  body: `Claude blind review R3: FIX FIRST at ${NONE}\n\n<!-- vs-verdict reviewer=claude round=3 verdict=FIX_FIRST at=${NONE} -->` };

// The post that made this true, when it has been true ever since.
function madeTrue(posts, test) {
  if (!test(posts)) return null;
  let count = posts.length;
  while (count > 0 && test(posts.slice(0, count - 1))) count--;
  return posts[count - 1] ?? null;
}

// The newest All checks. One that still waits has no start, and is the newest.
function latestCheck(pr) {
  const start = check => check.started_at ? time(check.started_at) : Infinity;
  return [...pr.checks].sort((a, b) => start(b) - start(a) || b.id - a.id)[0];
}
// Whether this PR only waits for checks, seats or the Chair. A draft, a conflict, red checks and a job parked for Ryan wait for something else.
function actionable(pr, labels) {
  const parked = [...(pr.labels || []), ...jobIssues(pr).flatMap(issue => labels.get(issue) || [])].some(label => ['ryan', 'blocked'].includes(label));
  const checks = latestCheck(pr), red = checks?.status === 'completed' && checks.conclusion !== 'success';
  return !(pr.draft || pr.base.ref !== 'main' || pr.mergeable === false || parked || red);
}
// When this PR became ready to merge, or null.
function readyAt(pr, labels) {
  const checks = latestCheck(pr), free = posts => owed(pr, posts) === 0;
  if (!actionable(pr, labels) || checks?.status !== 'completed' || !free(pr.posts)) return null;
  // Tier 0A needs no seat, so no post made it ready and its checks alone start the clock.
  const post = madeTrue(pr.posts, free);
  return Math.max(time(checks.completed_at), post ? time(post.created_at ?? post.submitted_at) : 0);
}

// ---- the runner queue

// Seconds each job of the last two hours waited for a runner. A job still in the queue counts with its wait so far, however old it is,
// or a full stop would look healthy. A skipped job never had a runner, and a rerun lists the jobs it kept with a start before their
// creation.
function queueWaits(jobs, now) {
  return jobs.flatMap(job => {
    const made = time(job.created_at), started = time(job.started_at);
    if (job.status === 'queued') return now >= made ? [(now - made) / 1000] : [];
    if (!(now - made <= LIMITS.queueHours * HOUR)) return [];
    return job.conclusion !== 'skipped' && job.runner_name && started >= made ? [(started - made) / 1000] : [];
  }).sort((a, b) => a - b);
}
const p90 = sorted => sorted[Math.ceil(sorted.length * 0.9) - 1];

// ---- the friction log

function readFriction(text, now) {
  const rows = [];
  let broken = 0;
  for (const line of text.split('\n').map(row => row.trim()).filter(Boolean)) {
    let row;
    try { row = JSON.parse(line); } catch { /* counted below */ }
    if (!TYPES.includes(row?.friction_type) || !Number.isFinite(row.minutes_lost) || row.minutes_lost < 0 || !Number.isFinite(time(row.ts))) broken++;
    else if (now - time(row.ts) <= LIMITS.frictionHours * HOUR && time(row.ts) - now < 5 * MINUTE) rows.push(row);
  }
  return { rows, broken };
}

// ---- read-only merge_bypass check (issue 5114, 4A-NOW)

const DOC_LANDING = /^(?:docs|\.claude\/rules|\.agents\/skills|\.claude\/skills)\/.+\.md$/i;
const SHA40 = /^[a-f0-9]{40}$/i;
const MERGE_RECEIPT = /^(?:Neon|Board|Codex) \(review\): (?:MERGE|APPROVE) at ([a-f0-9]{40})\b/i;
const VERDICT_RUN = /^<!-- review_verdict run [a-f0-9-]{8,} -->$/i;
const RECEIPT_STATES = new Set(['APPROVED', 'COMMENTED']);

const commitFiles = files => (files || []).flatMap(f => typeof f === 'string' ? [f] : [f?.filename, f?.previous_filename].filter(Boolean));
const isBookkeeping = files => files.length > 0 && files.every(file => isBoardLog(file) || file === 'HANDOFF.md' || file === 'contrib/opus/FINDINGS.md' || DOC_LANDING.test(file));
const prNumberOf = message => {
  const first = String(message || '').split(/\r?\n/)[0].trim();
  const match = /\(#([1-9]\d*)\)$/.exec(first) || /^Merge pull request #([1-9]\d*)\b/.exec(first);
  return match ? Number(match[1]) : null;
};
function hasVerdictReceipt(reviews, headSha, mergedAt) {
  if (!SHA40.test(String(headSha || ''))) return false;
  const want = String(headSha).toLowerCase(), mergedMs = mergedAt ? time(mergedAt) : NaN;
  return (reviews || []).some(review => {
    if (review?.user?.login !== OWNER || !RECEIPT_STATES.has(review?.state)) return false;
    if (String(review.commit_id || '').toLowerCase() !== want) return false;
    const body = String(review.body || '').trim(), header = MERGE_RECEIPT.exec(body);
    if (!header || header[1].toLowerCase() !== want) return false;
    if (!VERDICT_RUN.test(body.split(/\r?\n/).at(-1).trim())) return false;
    const at = time(review.submitted_at ?? review.created_at);
    return !Number.isFinite(mergedMs) || !Number.isFinite(at) || at <= mergedMs;
  });
}
function mergeBypasses(commits) {
  if (!Array.isArray(commits)) return [];
  const hits = [];
  for (const commit of commits) {
    if (!commit || typeof commit !== 'object') continue;
    if (isBookkeeping(commitFiles(commit.files))) continue;
    const sha = String(commit.sha || '').slice(0, 9) || 'unknown';
    const parents = Array.isArray(commit.parents) ? commit.parents.length : Number(commit.parents || 0);
    const pr = Number.isInteger(commit.pr) ? commit.pr : prNumberOf(commit.message ?? commit.commit?.message);
    if (parents > 1) hits.push(`${pr ? `#${pr}@` : ''}${sha} (${parents} parents)`);
    else if (pr && SHA40.test(String(commit.pr_head_sha || '')) && Array.isArray(commit.reviews) && !hasVerdictReceipt(commit.reviews, commit.pr_head_sha, commit.merged_at)) {
      hits.push(`#${pr}@${sha} missing review_verdict.js receipt`);
    }
  }
  return hits;
}

// ---- the six limits, most urgent first

function evaluate(data) {
  const now = time(data.now);
  for (const list of ['main_runs', 'jobs', 'pulls', 'issues']) if (!Array.isArray(data[list])) throw new Error(`the data has no ${list} list`);
  if (!Number.isFinite(now) || typeof data.friction !== 'string') throw new Error('the data has no time or no friction log');
  const main = mainState(data.main_runs);
  if (!main.latest) throw new Error('no finished main checks run was found');
  // If that reader changes, say so. A round 3 loop would otherwise just never show.
  if (!round4ChairGate([GATED]).blocked) throw new Error('the Chair gate in review_verdict.js no longer reads a FIX FIRST');
  const labels = new Map(data.issues.map(issue => [issue.number, issue.labels]));
  const pulls = data.pulls.map(pr => ({ ...pr, posts: timeline(pr.comments, pr.reviews), review: tierOf(pr) }));
  const alerts = [], alert = (id, text) => alerts.push({ id, text });

  if (main.red) {
    const { id, event, conclusion, head_sha: sha } = main.red;
    alert('RED_MAIN', `${event} run ${id} ended ${conclusion} at ${sha.slice(0, 9)}. Repair or revert before any other merge.`);
  }

  const ready = pulls.map(pr => ({ pr, at: readyAt(pr, labels) })).filter(({ at }) => at !== null).map(({ pr, at }) => ({ pr, waited: now - at }))
    .sort((a, b) => b.waited - a.waited);
  // The clock is the PR's own, also while a newer main run is going. Of the 2 h 57 min that PR 4707 waited, 2 h 28 min were behind
  // main runs, so a clock that stops for them would have missed the backlog this limit is for.
  const late = ready.filter(({ waited }) => waited > LIMITS.readyManyMinutes * MINUTE);
  if (!main.red && (late.length >= LIMITS.readyMany || late[0]?.waited > LIMITS.readyOneMinutes * MINUTE)) {
    alert('READY_STALL', `${late.length} ready on green main: ${late.slice(0, 6).map(({ pr, waited }) => `#${pr.number}@${pr.head.sha.slice(0, 9)} ${minutes(waited)}m`).join(', ')}` +
      `${late.length > 6 ? ` and ${late.length - 6} more` : ''}. Chair: merge ${late.length > 1 ? 'a batch' : 'it'}${main.busy ? ` when main run ${main.busy.id} ends` : ' now'}.`);
  }

  const loops = pulls.flatMap(pr => {
    const post = madeTrue(pr.posts, posts => gate(pr, posts).held);
    // A Chair hold counts from the last edit of its post, as in review_verdict.js.
    const age = post && now - Math.max(time(post.created_at ?? post.submitted_at), time(post.updated_at) || 0);
    return age > LIMITS.loopMinutes * MINUTE ? [{ pr, age }] : [];
  }).sort((a, b) => b.age - a.age);
  if (loops.length) {
    alert('R3_LOOP', `${loops.slice(0, 4).map(({ pr, age }) => `#${pr.number} R${round4ChairGate(pr.posts).round} CHAIR HOLD ${minutes(age)}m`).join(', ')}` +
      `${loops.length > 4 ? ` and ${loops.length - 4} more` : ''} held by Chair. Chair: clear or split.`);
  }

  // R603 (Bundle A3a, issue 5347): the seats that open PRs still owe, reported as a per-family queue warning rather than a global launch freeze.
  const waiting = pulls.filter(pr => actionable(pr, labels)).map(pr => owed(pr, pr.posts) ?? 0), debt = waiting.reduce((sum, seats) => sum + seats, 0);
  if (debt >= LIMITS.debtStopTier2) {
    alert('REVIEW_DEBT', `${debt} reviews owed on ${waiting.filter(Boolean).length} PRs (${debt >= LIMITS.debtStopAll ? 'high' : 'elevated'} per-family queue warning; clear backed-up reviewer queues until ${LIMITS.debtResume} or less, keep unaffected tracks moving).`);
  }

  const waits = queueWaits(data.jobs, now), slow = p90(waits);
  if (waits.length >= LIMITS.queueJobs && slow > LIMITS.queueSeconds) {
    alert('QUEUE_STARVED', `runner wait p90 ${Math.round(slow)}s over ${waits.length} jobs in ${LIMITS.queueHours}h. Hold or bundle small pushes.`);
  }

  const friction = readFriction(data.friction, now);
  const spikes = TYPES.filter(type => type !== 'none').map(type => {
    const rows = friction.rows.filter(row => row.friction_type === type);
    // Whole hundredths of a minute: 2.3 + 6.1 + 6.6 is 14.999999999999998 in one order and 15 in another.
    return { type, times: rows.length, lost: rows.reduce((sum, row) => sum + Math.round(row.minutes_lost * 100), 0) };
  }).filter(({ times, lost }) => times >= LIMITS.frictionTimes && lost >= LIMITS.frictionMinutes * 100).sort((a, b) => b.lost - a.lost);
  if (spikes.length) {
    alert('FRICTION_SPIKE', `${spikes.slice(0, 3).map(({ type, times, lost }) => `${type} ${times}x ${Math.round(lost / 100)}m`).join(', ')} in ${LIMITS.frictionHours}h. Propose one fix.`);
  }

  const bypasses = mergeBypasses(data.main_commits);
  if (bypasses.length) {
    alert('merge_bypass', `${bypasses.slice(0, 4).join(', ')}${bypasses.length > 4 ? ` and ${bypasses.length - 4} more` : ''} landed on main without squash review_verdict.js receipt. Read only: report to Chair.`);
  }

  const summary = `main ${main.red ? 'red' : 'green'} at ${main.latest.head_sha.slice(0, 9)}, ${pulls.length} open PRs, ${ready.length} ready, review_debt=${debt}${debt > LIMITS.debtResume ? ` (per-family queue warning until ${LIMITS.debtResume})` : ''}, ` +
    `runner wait p90 ${waits.length ? `${Math.round(slow)}s` : 'none'} over ${waits.length} jobs, ${friction.rows.length} friction entries in ${LIMITS.frictionHours}h` +
    (friction.broken ? `, ${friction.broken} broken lines` : '');
  return { alerts, summary, debt };
}

// At most three lines. Line 1 names every limit that broke, so a cut in line 3 hides none. Only numbers and fixed words get in: no
// PR title or logged sentence can speak to the agent that reads this.
function digest({ alerts, summary, debt }, now) {
  const at = now.replace(/:\d\d(?:\.\d+)?Z$/, 'Z'), [first, ...rest] = alerts.map(({ id, text }) => `${id}: ${text}`);
  const lines = first ? [`STATUS: ALERT ${at} | ${alerts.map(({ id }) => id).join(', ')} | review_debt=${debt} | read only: propose to the Chair, change nothing`, first, rest.join(' | ')]
    : [`STATUS: GREEN ${at} | ${summary}`];
  return lines.filter(Boolean).map(line => line.length > LINE ? line.slice(0, LINE - 3) + '...' : line).join('\n') + '\n';
}

// ---- GitHub, reading only

const oneLine = error => String(error.stderr || error.message).trim().split(/\r\n|\r|\n/)[0].slice(0, 160);
function ghGet(route, pages) {
  return new Promise((resolve, reject) => {
    execFile('gh', ['api', '--hostname', 'github.com', '--method', 'GET', route, ...pages ? ['--paginate', '--slurp'] : []],
      { encoding: 'utf8', timeout: 30000, maxBuffer: 64 << 20, windowsHide: true }, (error, stdout, stderr) => {
        if (error) return reject(new Error(oneLine({ stderr, message: error.message })));
        try { resolve(JSON.parse(stdout)); } catch { reject(new Error('GitHub sent no JSON')); }
      });
  });
}

// Eight calls at a time, and a second try for each.
function reader(get) {
  let free = 8;
  const waiting = [];
  return async (route, pages = false) => {
    if (free > 0) free--;
    else await new Promise(go => waiting.push(go));
    try {
      const read = () => get(`repos/${REPO}/${route}`, pages);
      const answer = await read().catch(read).catch(error => { throw new Error(`GET ${route.split('?')[0]} failed: ${error.message}`); });
      // A row that slips to the next page while the pages are read comes twice, and a PR that counts twice owes its reviews twice.
      return pages ? [...new Map(answer.flat().map(row => [row.id ?? row, row])).values()] : answer;
    } finally {
      const next = waiting.shift();
      if (next) next(); else free++;
    }
  };
}

async function readMainCommits(get, read) {
  let list;
  try { list = await get(`repos/${REPO}/commits?sha=main&per_page=15`, false); } catch { return undefined; }
  if (!Array.isArray(list)) return undefined;
  return Promise.all(list.map(async c => {
    const sha = c.sha, parents = (c.parents || []).map(p => p.sha ?? p);
    const message = String(c.commit?.message ?? c.message ?? '').split(/\r?\n/)[0];
    const pr = prNumberOf(message);
    const rawFiles = Array.isArray(c.files) ? c.files : await read(`commits/${sha}`).then(d => d?.files || []).catch(() => []);
    const files = commitFiles(rawFiles);
    if (isBookkeeping(files) || parents.length > 1 || !pr) return { sha, parents, message, pr, files, pr_head_sha: null, merged_at: null, reviews: [] };
    const [info, reviews] = await Promise.all([
      read(`pulls/${pr}`).catch(() => null),
      read(`pulls/${pr}/reviews?per_page=100`, true).catch(() => null),
    ]);
    return { sha, parents, message, pr, files, pr_head_sha: info?.head?.sha ?? null, merged_at: info?.merged_at ?? null, reviews };
  }));
}

async function live(get = ghGet, now = Date.now()) {
  const read = reader(get);
  // Every row of a list that GitHub counts, over all its pages. One page is one answer. Several are not: a row that joins, leaves or goes back into the
  // list between two of them can push an old one over the seam, and the numbers can still fit (issue 4984). So such a list needs two reads in a row
  // with the same rows, each with one count on all pages and as many rows, none of them twice. A list that moves is read again, and after READS times
  // it is an error, like one that is cut: a slow job in the gap would look like a quiet queue. Past 1,000 rows GitHub can count 0.
  const every = async (route, key) => {
    for (let tries = 1, last; ; tries++) {
      const pages = await read(route, true), rows = pages.flatMap(page => page[key]), counts = pages.map(page => page.total_count);
      const ids = [...new Set(rows.map(row => row.id))].sort(), whole = pages.length > 0 && ids.length === rows.length && counts.every(count => count === ids.length);
      if (whole && (pages.length === 1 || ids.join() === last)) return rows;
      if (tries === READS) throw new Error(whole ? `the list of ${key} changed on every read` : `GitHub counts ${Math.max(...counts)} ${key} and lists ${ids.length}`);
      last = whole ? ids.join() : undefined;
    }
  };
  // R603: a job of the last two hours is in a run made since, or in one that still goes. Three short lists find both, where there were 31 for each
  // workflow. A rerun keeps the date of its first try, so one of an older run counts while it goes and no longer.
  const since = new Date(now - LIMITS.queueHours * HOUR).toISOString().replace(/\.\d+Z$/, 'Z');
  const runsOf = async workflow => {
    const lists = await Promise.all([`created=%3E%3D${since}`, 'status=in_progress', 'status=queued'].map(query =>
      every(`actions/workflows/${workflow}.yml/runs?${query}&exclude_pull_requests=true&per_page=100`, 'workflow_runs')));
    return [...new Map(lists.flat().map(run => [run.id, run])).values()];
  };
  const mainRuns = query => read(`actions/workflows/main_checks.yml/runs?branch=main&${query}`).then(page => page.workflow_runs);
  const [mainTimed, branchTimed, newest, nightly, manual, issues, open] = await Promise.all([runsOf('main_checks'), runsOf('checks'),
    // The full sweeps are asked for by themselves. On a busy day the last one is not among the newest 100 runs.
    mainRuns('per_page=100'), mainRuns('event=schedule&per_page=10'), mainRuns('event=workflow_dispatch&per_page=10'),
    read('issues?state=open&per_page=100', true), read('pulls?state=open&per_page=100', true)]);
  const names = labels => (labels || []).map(label => label.name);
  const [jobs, pulls] = await Promise.all([
    // Main and the PRs wait for the same runners. All attempts: the newest one of a rerun does not say how long the first one waited.
    Promise.all([...mainTimed, ...branchTimed].map(run => every(`actions/runs/${run.id}/jobs?filter=all&per_page=100`, 'jobs'))),
    // A PR from another repo cannot merge here, so it owes nothing.
    Promise.all(open.filter(({ head }) => head.repo?.full_name === REPO).map(async ({ number, draft, base, head, labels }) => {
      const [info, files, checks, comments, reviews] = await Promise.all([read(`pulls/${number}`), read(`pulls/${number}/files?per_page=100`, true),
        read(`commits/${head.sha}/check-runs?check_name=All%20checks&per_page=100`),
        read(`issues/${number}/comments?per_page=100`, true), read(`pulls/${number}/reviews?per_page=100`, true)]);
      const { changed_files, mergeable } = info;
      return { number, draft, base: { ref: base.ref }, head: { ref: head.ref, sha: head.sha }, labels: names(labels), changed_files, mergeable, files,
        checks: checks.check_runs, comments, reviews };
    }))]);
  const main_commits = await readMainCommits(get, read);
  return { now: new Date(now).toISOString(), main_runs: [...newest, ...nightly, ...manual], jobs: jobs.flat(), pulls,
    issues: issues.filter(issue => !issue.pull_request).map(({ number, labels }) => ({ number, labels: names(labels) })),
    ...(main_commits !== undefined ? { main_commits } : {}) };
}

function readLog(file) {
  try { return fs.readFileSync(file, 'utf8'); } catch (error) { if (error.code === 'ENOENT') return ''; throw error; }
}

async function main(argv, get = ghGet) {
  let out, text, code;
  try {
    const string = { type: 'string' };
    const { values } = parseArgs({ args: argv, options: { out: string, friction: string, fixture: string } });
    if (values.out === '') throw new Error('--out needs a path');
    out = values.out ?? (values.fixture === undefined ? DIGEST_FILE : undefined);
    const data = values.fixture === undefined ? await live(get) : JSON.parse(fs.readFileSync(values.fixture, 'utf8'));
    if (values.friction !== undefined || values.fixture === undefined) data.friction = readLog(values.friction ?? FRICTION_FILE);
    const result = evaluate(data);
    text = digest(result, data.now);
    code = result.alerts.length ? 2 : 0;
  } catch (error) {
    text = `STATUS: UNKNOWN ${new Date().toISOString().replace(/:\d\d\.\d+Z$/, 'Z')} | the probe could not finish: ${oneLine(error)}\n`;
    code = 1;
  }
  process.stdout.write(text);
  if (out) {
    try {
      fs.mkdirSync(path.dirname(out), { recursive: true });
      fs.writeFileSync(out, text, 'utf8');
    } catch (error) {
      console.error(`The digest could not be written: ${oneLine(error)}`);
      code = 1;
    }
  }
  return code;
}

module.exports = { LIMITS, evaluate, digest, live, main, mainState, queueWaits, p90, readFriction, mergeBypasses, hasVerdictReceipt, isBookkeeping };
if (require.main === module) main(process.argv.slice(2)).then(code => { process.exitCode = code; });
