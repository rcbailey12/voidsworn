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
const { verdictsAt, looseAt, timeline, round4ChairGate } = require('./review_verdict');
const { TELEMETRY, FRICTION_FILE, TYPES } = require('./log_friction');

const DIGEST_FILE = path.join(TELEMETRY, 'accel_digest.md');
const MINUTE = 60e3, HOUR = 60 * MINUTE;
const LIMITS = {
  readyMany: 2, readyManyMinutes: 20, readyOneMinutes: 30,
  queueSeconds: 120, queueJobs: 15, queueHours: 2,
  frictionTimes: 3, frictionMinutes: 15, frictionHours: 6,
  loopRound: 3, loopMinutes: 15,
};
const OWNER = 'rcbailey12';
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

// One pass is enough for tier 0 (RULEBOOK 2.10), and only where the file list proves it: under 150 lines of documents, tests or story
// text. Everything else needs two, also a setting or a constant that may be tier 0. A late alert is better than code called ready too
// early. These rules mirror tools/ci/review_tier.js (issue 4737), which should answer here once it is on main.
const DOCUMENT = /^(?:docs|\.claude\/rules|\.(?:agents|claude)\/skills|contrib\/opus\/(?:findings|loop))\/.+\.md$/;
const TEST = /^godot\/(?:.+\/)?test\/(?:.+\/)?[^/]+_(?:check|test)\.gd$|^(?:.+\/)?[^/]+_tests\.js$/;
const STORY = /^godot\/story\/data\/arcs\/[a-z]+\.json$/;
// One line of a story file that holds words a player reads: what stands before the text, the text, and the comma.
const WORDS = /^(\s*(?:"(?:charge|prior_loss|prior_win|title|skim|l|s|out|t|say)": )?)("(?:[^"\\]|\\.)*")(,?)$/;
const PLACEHOLDER = /\{[^{}]*\}|\[[^[\]]*\]|%[\d.]*[a-z]/g;
function sameButWords(before, after) {
  const [was, now] = [before, after].map(line => WORDS.exec(line));
  if (!was || !now || was[1] !== now[1] || was[3] !== now[3]) return false;
  let texts;
  try { texts = [was[2], now[2]].map(token => JSON.parse(token)); } catch { return false; }
  const [a, b] = texts.map(text => (text.match(PLACEHOLDER) || []).sort().join(' '));
  return a === b && texts.every(text => text.trim() && !/[\x00-\x1f\x7f]/.test(text)) && !/[{}[\]]/.test(texts[1].replace(PLACEHOLDER, ''));
}
// Each removed line comes back in its place with other words. The counts show that GitHub did not cut the patch.
function onlyWords({ patch, additions, deletions }) {
  const blocks = String(patch ?? '').split(/^(?![-+]).*$/m).map(block => ['-', '+'].map(sign => block.split('\n').filter(line => line[0] === sign).map(line => line.slice(1))));
  const count = side => blocks.reduce((sum, block) => sum + block[side].length, 0);
  return additions > 0 && count(0) === deletions && count(1) === additions &&
    blocks.every(([before, after]) => before.length === after.length && before.every((line, i) => sameButWords(line, after[i])));
}
const small = pr => pr.additions + pr.deletions < 150;
const tier0 = pr => small(pr) && pr.files?.length > 0 && pr.files.length === pr.changed_files && pr.files.every(file =>
  ['added', 'modified'].includes(file.status) && !/save|migrat/i.test(file.filename) &&
  (DOCUMENT.test(file.filename) || TEST.test(file.filename) || (STORY.test(file.filename) && file.status === 'modified' && onlyWords(file))));
const seatsNeeded = pr => tier0(pr) ? 1 : 2;

// The same questions review_verdict.js asks before a merge, on these posts.
function passed(pr, posts) {
  const own = ownNumbers(pr), here = verdictsAt(posts, pr.head.sha, own);
  const said = [...here, ...looseAt(posts, [pr.head.sha], own), ...verdictsAt(posts, undefined, own)];
  const asked = posts.findLast(({ state }) => ['APPROVED', 'CHANGES_REQUESTED'].includes(state));
  if (said.some(([, word]) => word !== 'CODE PASS') || asked?.state === 'CHANGES_REQUESTED' || round4ChairGate(posts).blocked) return false;
  const authors = builders(pr);
  return [...here.keys()].filter(family => family !== 'board' && !authors.has(family)).length >= seatsNeeded(pr);
}

// The gate closes from its own round on, which is 4 today. An older FIX FIRST of a high round put in front makes it answer the same
// question for round 3: has the Chair ruled since the newest FIX FIRST? Where the gate itself closes, its word stands.
const NONE = '0'.repeat(40);
const GATED = { user: { login: OWNER }, created_at: '2000-01-01T00:00:00Z',
  body: `Claude blind review R9: FIX FIRST at ${NONE}\n\n<!-- vs-verdict reviewer=claude round=9 verdict=FIX_FIRST at=${NONE} -->` };
function looping(pr, posts) {
  const { round, blocked } = round4ChairGate(posts), own = ownNumbers(pr);
  if (round < LIMITS.loopRound || blocked) return blocked;
  return round4ChairGate([GATED, ...posts]).blocked &&
    [...verdictsAt(posts, pr.head.sha, own), ...looseAt(posts, [pr.head.sha], own)].some(([, word]) => /^FIX/.test(word));
}

// The post that made this true, when it has been true ever since.
function madeTrue(posts, test) {
  if (!test(posts)) return null;
  let count = posts.length;
  while (count > 0 && test(posts.slice(0, count - 1))) count--;
  return posts[count - 1] ?? null;
}

// When this PR became ready to merge, or null. Conflicts, red or running checks, drafts and jobs parked for Ryan are not ready.
function readyAt(pr, labels) {
  const parked = [...(pr.labels || []), ...jobIssues(pr).flatMap(issue => labels.get(issue) || [])].some(label => ['ryan', 'blocked'].includes(label));
  if (pr.draft || pr.base.ref !== 'main' || pr.mergeable === false || parked) return null;
  // A check that still waits has no start, and is the newest.
  const start = check => check.started_at ? time(check.started_at) : Infinity;
  const [checks] = [...pr.checks].sort((a, b) => start(b) - start(a) || b.id - a.id);
  if (checks?.status !== 'completed' || checks.conclusion !== 'success') return null;
  const post = madeTrue(pr.posts, posts => passed(pr, posts));
  return post && Math.max(time(checks.completed_at), time(post.created_at ?? post.submitted_at));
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

// ---- the five limits, most urgent first

function evaluate(data) {
  const now = time(data.now);
  for (const list of ['main_runs', 'jobs', 'pulls', 'issues']) if (!Array.isArray(data[list])) throw new Error(`the data has no ${list} list`);
  if (!Number.isFinite(now) || typeof data.friction !== 'string') throw new Error('the data has no time or no friction log');
  const main = mainState(data.main_runs);
  if (!main.latest) throw new Error('no finished main checks run was found');
  // If that reader changes, say so. A round 3 loop would otherwise just never show.
  if (!round4ChairGate([GATED]).blocked) throw new Error('the Chair gate in review_verdict.js no longer reads a FIX FIRST');
  const labels = new Map(data.issues.map(issue => [issue.number, issue.labels]));
  const pulls = data.pulls.map(pr => ({ ...pr, posts: timeline(pr.comments, pr.reviews) }));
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
    const post = madeTrue(pr.posts, posts => looping(pr, posts));
    // A FIX FIRST counts from the last edit of its post, as in review_verdict.js.
    const age = post && now - Math.max(time(post.created_at ?? post.submitted_at), time(post.updated_at) || 0);
    return age > LIMITS.loopMinutes * MINUTE ? [{ pr, age }] : [];
  }).sort((a, b) => b.age - a.age);
  if (loops.length) {
    alert('R3_LOOP', `${loops.slice(0, 4).map(({ pr, age }) => `#${pr.number} R${round4ChairGate(pr.posts).round} FIX FIRST ${minutes(age)}m`).join(', ')}` +
      `${loops.length > 4 ? ` and ${loops.length - 4} more` : ''} with no Chair ruling. Chair: rule or split.`);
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

  const summary = `main ${main.red ? 'red' : 'green'} at ${main.latest.head_sha.slice(0, 9)}, ${pulls.length} open PRs, ${ready.length} ready, ` +
    `runner wait p90 ${waits.length ? `${Math.round(slow)}s` : 'none'} over ${waits.length} jobs, ${friction.rows.length} friction entries in ${LIMITS.frictionHours}h` +
    (friction.broken ? `, ${friction.broken} broken lines` : '');
  return { alerts, summary };
}

// At most three lines. Line 1 names every limit that broke, so a cut in line 3 hides none. Only numbers and fixed words get in: no
// PR title or logged sentence can speak to the agent that reads this.
function digest({ alerts, summary }, now) {
  const at = now.replace(/:\d\d(?:\.\d+)?Z$/, 'Z'), [first, ...rest] = alerts.map(({ id, text }) => `${id}: ${text}`);
  const lines = first ? [`STATUS: ALERT ${at} | ${alerts.map(({ id }) => id).join(', ')} | read only: propose to the Chair, change nothing`, first, rest.join(' | ')]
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
      return pages ? answer.flat() : answer;
    } finally {
      const next = waiting.shift();
      if (next) next(); else free++;
    }
  };
}

async function live(get = ghGet, now = Date.now()) {
  const read = reader(get);
  // Every row of a list that GitHub counts, over all its pages. The largest count of any page holds: a row that joins between two pages
  // pushes another one onto both, so the list repeats one and misses one. The rows must match it exactly, because past 1,000 rows
  // GitHub can count 0. A list that does not match is read once more. If it still does not, that is an error: a slow job in the gap
  // would look like a quiet queue.
  const every = async (route, key) => {
    for (let last = false; ; last = true) {
      const pages = await read(route, true), rows = new Map(pages.flatMap(page => page[key]).map(row => [row.id, row]));
      const count = Math.max(...pages.map(page => page.total_count));
      if (rows.size === count) return [...rows.values()];
      if (last) throw new Error(`GitHub counts ${count} ${key} and lists ${rows.size}`);
    }
  };
  // A rerun keeps the date of its first try, and GitHub allows one for 30 days after that. So the lists go back 31 days. One list ends
  // at 1,000 rows, so each covers one day. Two that meet share a second, and a run of that second counts once.
  const edge = days => new Date(now - days * 24 * HOUR).toISOString().replace(/\.\d+Z$/, 'Z');
  const runsOf = async workflow => {
    const lists = await Promise.all(Array.from({ length: 31 }, (_, i) =>
      every(`actions/workflows/${workflow}.yml/runs?created=${edge(i + 1)}..${edge(i)}&exclude_pull_requests=true&per_page=100`, 'workflow_runs')));
    return [...new Map(lists.flat().map(run => [run.id, run])).values()];
  };
  // Every run that still goes, or that moved in the last two hours, can hold a job of those hours.
  const active = run => run.status !== 'completed' || now - time(run.updated_at) <= LIMITS.queueHours * HOUR;
  const mainRuns = query => read(`actions/workflows/main_checks.yml/runs?branch=main&${query}`).then(page => page.workflow_runs);
  const [mainMonth, branchMonth, newest, nightly, manual, issues, open] = await Promise.all([runsOf('main_checks'), runsOf('checks'),
    // The full sweeps are asked for by themselves. On a busy day the last one is not among the newest 100 runs.
    mainRuns('per_page=100'), mainRuns('event=schedule&per_page=10'), mainRuns('event=workflow_dispatch&per_page=10'),
    read('issues?state=open&per_page=100', true), read('pulls?state=open&per_page=100', true)]);
  // Main and the PRs wait for the same runners.
  const timed = [...mainMonth, ...branchMonth].filter(active);
  const names = labels => (labels || []).map(label => label.name);
  const [jobs, pulls] = await Promise.all([
    // All attempts: the newest one of a rerun does not say how long the first one waited.
    Promise.all(timed.map(run => every(`actions/runs/${run.id}/jobs?filter=all&per_page=100`, 'jobs'))),
    Promise.all(open.map(async ({ number, draft, base, head, labels }) => {
      const [info, checks, comments, reviews] = await Promise.all([read(`pulls/${number}`),
        read(`commits/${head.sha}/check-runs?check_name=All%20checks&per_page=100`),
        read(`issues/${number}/comments?per_page=100`, true), read(`pulls/${number}/reviews?per_page=100`, true)]);
      const { additions, deletions, changed_files, mergeable } = info;
      const files = small(info) ? await read(`pulls/${number}/files?per_page=100`, true) : [];
      return { number, draft, base: { ref: base.ref }, head: { ref: head.ref, sha: head.sha }, labels: names(labels), additions, deletions, changed_files, mergeable, files,
        checks: checks.check_runs, comments, reviews };
    }))]);
  return { now: new Date(now).toISOString(), main_runs: [...newest, ...nightly, ...manual], jobs: jobs.flat(), pulls,
    issues: issues.filter(issue => !issue.pull_request).map(({ number, labels }) => ({ number, labels: names(labels) })) };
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

module.exports = { LIMITS, evaluate, digest, live, main, mainState, queueWaits, p90, readFriction };
if (require.main === module) main(process.argv.slice(2)).then(code => { process.exitCode = code; });
