'use strict';
// Stale work sweep (ways-of-working audit, Nov 25 2026). One cheap script instead of another LLM "dropped work" audit:
// it lists work that was done but is not moving, and re-opens the one gap the pipeline itself leaves: a job branch that
// was pushed while auto_pr.yml failed (GitHub outage, Nov 25: codex/issue-2148 and 2149 got no PR) has no second chance,
// because auto_pr only runs on a push.
//
//   node contrib/opus/tools/stale_work.js --github [--dispatch] [--issue N]   live, with gh (Actions or Ryan's PC)
//   node contrib/opus/tools/stale_work.js --data snapshot.json                 offline, from saved data
//   node contrib/opus/tools/stale_work_tests.js                                tests
//
// Rules (each one a list in the report):
//   1 job branch, no PR: a branch that auto_pr's branch policy covers (tools/ci/plan.js routes), whose tip commit is the head of no pull request
//     on that branch in any state and whose issue has no open non-look build PR (tools/ci/pr_dedup.js, issue 3512), with a tip dated 15 minutes
//     to 14 days ago (REST exposes commit time, not push time).
//     Check merged heads too: a squash can leave the original tip ahead even after delivery.
//   2 partial runs: <branch>-partial older than 24 hours whose full branch does not contain the partial tip.
//   3 open PRs: green and untouched for 12 hours (waiting on a merge), red for 24 hours (waiting on a fix).
//   4 job issues closed as done in the last 7 days that no merged pull request names.
//   5 comments posted on a pull request after it merged (review findings that may never land), last 7 days.
// Since Dec 7 2026 (Ryan; Neon audit 3214) the report opens with waiting_work.js: work waiting with nobody moving it
// (idle job issues, lifted holds, Neon reviews with no next step, unreviewed green PRs, PRs with no checks or a conflict),
// each item aged and flagged past 2 hours. The workflow runs hourly so the Board clears that list each hour.
// Issue 3230 adds the PC (pc_status_check.js): queues, running jobs and the janitor, from the PC's pushed status file.
// It only reads, except --dispatch (starts auto_pr for the rule 1 branches) and --issue N (rewrites that one issue's body).
const fs = require('node:fs');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const waiting = require('./waiting_work.js');
const pcStatus = require('./pc_status_check.js');
const { findOpenBuildPrForBranch, parseIssueBranch, isReviewRecordArm } = require('../../../tools/ci/pr_dedup.js');

const HOUR = 3600e3;
const PULL_WINDOW_DAYS = 14;
const MAX_CLOSED_PR_PAGES = 10;
const SEAT_PREFIX = /^(codex|work|opus|muse|neon|claude|deepseek|sonnet)\//;
const JOB_LABELS = ['codex', 'opus', 'muse', 'neon', 'deepseek', 'sonnet'];

// Since issue 2787 auto_pr.yml only has a static push envelope and tools/ci/plan.js owns the branch policy; read it there.
const PLAN_POLICY = 'plan.js';
function branchPatterns(yml) {
  if (/plan\.js owns branch policy/.test(yml)) return [PLAN_POLICY];
  const block = /^on:\n  push:\n    branches:\n((?:      [^\n]*\n|\s*#[^\n]*\n)*)/m.exec(yml.replace(/\r\n/g, '\n'));
  if (!block) throw new Error('auto_pr.yml: no on.push.branches list');
  return [...block[1].matchAll(/^      - '([^']+)'/gm)].map(m => m[1]);
}
function globRe(glob) {
  const src = glob.replace(/[.+?^${}()|[\]\\]/g, '\\$&').replace(/\*\*|\*/g, s => (s === '**' ? '.*' : '[^/]*'));
  return new RegExp('^' + src + '$');
}
// GitHub's filter rules: read in order, the last pattern that matches decides.
function covered(patterns, branch) {
  if (patterns.length === 1 && patterns[0] === PLAN_POLICY) return require('../../../tools/ci/plan.js').routes(branch).auto_pr;
  let on = false;
  for (const p of patterns) {
    const neg = p.startsWith('!');
    if (globRe(neg ? p.slice(1) : p).test(branch)) on = !neg;
  }
  return on;
}
function issueOf(text) {
  const m = /issue-(\d{2,5})\b/.exec(text || '') || /^Issue (\d{2,5}):/.exec(text || '');
  return m ? Number(m[1]) : null;
}
const age = (now, iso) => (now - Date.parse(iso)) / HOUR;
const hrs = h => (h < 48 ? `${Math.round(h)} h` : `${Math.round(h / 24)} days`);

// data: { branches: [{name, sha, date}], pulls: [{number, state, merged_at, updated_at, head, head_sha, title, checks}],
//         issues: [{number, state_reason, closed_at, labels, title}], comments: [{issue, user, created_at, updated_at, body}] }
function analyze(data, patterns, now, containsPartial = () => false, defaultBranch = 'main') {
  const localPulls = data.pulls.filter(p => p.local_head !== false);
  // Head repo can be null after deletion. An identical commit merged into main under any ref is delivered.
  const mergedHeads = new Set(data.pulls.filter(p => p.merged_at && (!p.base || p.base === defaultBranch)).map(p => p.head_sha));
  const prHeads = new Set(localPulls.map(p => p.head + ':' + p.head_sha));
  const openHeads = new Set(localPulls.filter(p => p.state === 'open').map(p => p.head));
  const out = { noPr: [], unseen: [], partial: [], green: [], red: [], closedNoPr: [], afterMerge: [] };
  const byName = new Map(data.branches.map(b => [b.name, b]));
  for (const b of data.branches) {
    const a = age(now, b.date);
    if (b.name.endsWith('-partial')) {
      if (!SEAT_PREFIX.test(b.name) || !(a > 24)) continue;
      const full = byName.get(b.name.slice(0, -8));
      // Timestamps and PR edits do not prove that the full branch contains the work.
      const recovered = full && (full.sha === b.sha || containsPartial(b, full));
      if (!recovered) out.partial.push({ branch: b.name, age: a });
      continue;
    }
    if (mergedHeads.has(b.sha) || prHeads.has(b.name + ':' + b.sha) || openHeads.has(b.name)) continue;
    if (!Number.isFinite(a) || a < 0.25 || a > 14 * 24) continue;
    if (covered(patterns, b.name)) {
      if (!findOpenBuildPrForBranch(b.name, localPulls)) {
        out.noPr.push({ branch: b.name, sha: b.sha, age: a, issue: issueOf(b.name) });
      }
    }
    // A seat's branch that auto_pr's patterns miss (neon/holistic-and-looks-1123 sat with no PR): listed, never sent.
    else if (SEAT_PREFIX.test(b.name) && !/^muse\/wip-|\/pin-/.test(b.name)) out.unseen.push({ branch: b.name, sha: b.sha, age: a });
  }
  // GitHub's "since" feed includes edits. A new comment is activity even if it arrived after the
  // pull list was read. An edit is not another post, either here or in the after-merge list.
  const latestPost = new Map();
  for (const c of data.comments) {
    const number = Number(c.issue), time = Date.parse(c.created_at);
    if (time > (latestPost.get(number) ?? -Infinity)) latestPost.set(number, time);
  }
  for (const p of data.pulls) {
    if (p.state !== 'open') continue;
    const submissions = (p.head_reviews || []).map(review => review.submitted_at);
    const activity = Math.max(latestPost.get(p.number) ?? -Infinity,
      ...[p.updated_at, p.created_at, p.head_date, p.green_at, ...submissions].map(Date.parse).filter(Number.isFinite));
    if (!Number.isFinite(activity)) continue;
    const a = (now - activity) / HOUR;
    if (p.checks === 'success' && a > 12) out.green.push({ pr: p.number, title: p.title, age: a });
    if (p.checks === 'failure' && a > 24) out.red.push({ pr: p.number, title: p.title, age: a });
  }
  const mergedIssues = new Set();
  for (const p of data.pulls) {
    if (!p.merged_at) continue;
    for (const t of [p.head, p.title]) { const n = issueOf(t); if (n) mergedIssues.add(n); }
    for (const m of (p.body || '').matchAll(/\bRefs #(\d{2,5})\b/g)) mergedIssues.add(Number(m[1]));
  }
  for (const i of data.issues) {
    if (i.state_reason !== 'completed' || !(age(now, i.closed_at) <= 7 * 24)) continue;
    if (!i.labels.some(l => JOB_LABELS.includes(l))) continue;
    if (!mergedIssues.has(i.number)) out.closedNoPr.push({ issue: i.number, title: i.title, age: age(now, i.closed_at) });
  }
  const merged = new Map(data.pulls.filter(p => p.merged_at).map(p => [p.number, p]));
  for (const c of data.comments) {
    const p = merged.get(Number(c.issue));
    if (!p || age(now, c.created_at) > 7 * 24) continue;
    if (Date.parse(c.created_at) > Date.parse(p.merged_at)) out.afterMerge.push({ pr: p.number, user: c.user, at: c.created_at, first: (c.body || '').split('\n')[0].slice(0, 120) });
  }
  // Keep the newest orphan tips first for the capped dispatch queue. Show the longest waits first.
  const branchOrder = (x, y) => x.branch.localeCompare(y.branch);
  out.noPr.sort((x, y) => x.age - y.age || branchOrder(x, y));
  for (const rows of [out.unseen, out.partial]) rows.sort((x, y) => y.age - x.age || branchOrder(x, y));
  for (const rows of [out.green, out.red]) rows.sort((x, y) => y.age - x.age || x.pr - y.pr);
  out.closedNoPr.sort((x, y) => y.age - x.age || x.issue - y.issue);
  out.afterMerge.sort((x, y) => Date.parse(y.at) - Date.parse(x.at) || x.pr - y.pr ||
    String(x.user).localeCompare(String(y.user)) || x.first.localeCompare(y.first));
  return { out, branchCount: byName.size };
}

function report(r, now, dispatched) {
  const o = r.out; const L = [];
  L.push(`# Waiting and stale work, ${new Date(now).toISOString().slice(0, 16).replace('T', ' ')} UTC`, '');
  L.push(`Written every hour by contrib/opus/tools/stale_work.js (a plain script, no AI). This body is replaced each run.`, '');
  if (r.waiting) L.push(waiting.reportWaiting(r.waiting), '');
  if (r.pc) L.push(pcStatus.reportPc(r.pc), '');
  if (r.waiting || r.pc) L.push('# Done but not moving', '');
  const sec = (title, rows, fmt) => { L.push(`## ${title} (${rows.length})`, ''); for (const x of rows) L.push('- ' + fmt(x)); if (!rows.length) L.push('- none'); L.push(''); };
  sec('Job branches with no pull request', o.noPr, x => `${x.branch} (${x.sha.slice(0, 8)}, tip ${hrs(x.age)} old)${x.manual ? ': check by hand, this arm diverged and related work merged' : dispatched.includes(x.branch) ? ': sent back through auto-pr' : ''}`);
  sec('Seat branches auto-pr never sees (open a PR by hand or rename)', o.unseen, x => `${x.branch} (${x.sha.slice(0, 8)}, tip ${hrs(x.age)} old)`);
  sec('Partial runs nobody finished', o.partial, x => `${x.branch} (${hrs(x.age)} old)`);
  // A held PR or an unresolved review must not also read as ready to merge.
  const active = x => !r.waiting?.heldPrs.includes(x.pr) && !r.waiting?.needsFix.some(f => f.pr === x.pr);
  sec('Green pull requests waiting on a merge', o.green.filter(active), x => `#${x.pr} ${x.title} (untouched ${hrs(x.age)})`);
  sec('Red pull requests waiting on a fix', o.red.filter(active), x => `#${x.pr} ${x.title} (untouched ${hrs(x.age)})`);
  sec('Job issues closed as done with no merged pull request', o.closedNoPr, x => `#${x.issue} ${x.title} (closed ${hrs(x.age)} ago)`);
  sec('Comments posted after a merge', o.afterMerge, x => `#${x.pr} ${x.user} at ${x.at.slice(0, 16)}: ${x.first}`);
  return L.join('\n');
}

// ---- live data through gh (REST only, RULEBOOK 2.5)
function gh(args, input) { return execFileSync('gh', args, { input, encoding: 'utf8', maxBuffer: 1 << 28, timeout: 60000, windowsHide: true }); }
const jsonLines = s => s.split('\n').filter(Boolean).map(l => JSON.parse(l));
const autoPrPath = path.join(__dirname, '../../../.github/workflows/auto_pr.yml');

// Fetch all open PRs plus closed PRs updated within the recency window (stopping pagination at the cutoff).
const PULL_JQ = repo => `{number, state, merged_at, closed_at, updated_at, created_at, head: .head.ref, head_sha: .head.sha, base: .base.ref, title, body, local_head: (((.head.repo.full_name // "") | ascii_downcase) == ${JSON.stringify(repo.toLowerCase())})}`;
function fetchPulls(repo, now, request = gh) {
  const jq = `.[] | ${PULL_JQ(repo)}`, byNumber = new Map(), cutoff = now - PULL_WINDOW_DAYS * 24 * HOUR;
  for (const p of jsonLines(request(['api', `repos/${repo}/pulls?state=open&per_page=100&sort=updated&direction=desc`, '--paginate', '--jq', jq]))) byNumber.set(p.number, p);
  for (let page = 1; page <= MAX_CLOSED_PR_PAGES; page++) {
    const batch = jsonLines(request(['api', `repos/${repo}/pulls?state=closed&per_page=100&sort=updated&direction=desc&page=${page}`, '--jq', jq]));
    let hitCutoff = false;
    for (const p of batch) {
      const updated = Date.parse(p.updated_at || p.merged_at || p.created_at);
      if (Number.isFinite(updated) && updated < cutoff) { hitCutoff = true; continue; }
      if (!byNumber.has(p.number)) byNumber.set(p.number, p);
    }
    if (hitCutoff || batch.length < 100) break;
  }
  return [...byNumber.values()];
}

// Backfill >14-day PRs that open holds or job delivery checks still depend on (without paginating full PR history).
function backfillWaitingPulls(repo, pulls, openIssues, closedIssues, request = gh) {
  if (!openIssues.length && !closedIssues.length) return pulls;
  const byNumber = new Map(pulls.map(p => [p.number, p])), oneJq = PULL_JQ(repo), listJq = `.[] | ${oneJq}`;
  const knownIssues = new Set([...openIssues, ...closedIssues].map(i => i.number)), owner = repo.split('/')[0];
  const fetchOnePr = n => {
    if (byNumber.has(n)) return byNumber.get(n);
    try {
      const p = JSON.parse(request(['api', `repos/${repo}/pulls/${n}`, '--jq', oneJq]));
      if (p?.number === n) { byNumber.set(n, p); return p; }
    } catch { /* ordinary issue or missing: waiting_work reads /issues/N */ }
    return null;
  };
  const holdNums = new Set(), openRefNums = new Set(), openByNum = new Map(openIssues.map(i => [i.number, i]));
  for (const i of openIssues) {
    const sec = waiting.currentSection(i.body);
    const refs = (i.labels || []).includes('blocked') ? waiting.holdRefs(i.body, sec).refs : waiting.holdDeps(sec) || [];
    for (const n of refs) {
      if (openByNum.has(n)) openRefNums.add(n);
      else if (!knownIssues.has(n) && (!byNumber.has(n) || (byNumber.get(n).state === 'closed' && !byNumber.get(n).merged_at))) holdNums.add(n);
    }
  }
  const seenHeads = new Set();
  for (const n of [...holdNums].slice(0, 60)) {
    const p = fetchOnePr(n);
    if (p && p.state === 'closed' && !p.merged_at && p.head && p.local_head !== false && !seenHeads.has(p.head)) {
      seenHeads.add(p.head);
      try {
        for (const q of jsonLines(request(['api', `repos/${repo}/pulls?state=closed&head=${encodeURIComponent(owner + ':' + p.head)}&per_page=100`, '--jq', listJq]))) {
          if (!byNumber.has(q.number)) byNumber.set(q.number, q);
        }
      } catch { /* optional same-branch check */ }
    }
  }
  const tlJq = `.[] | select(.event == "cross-referenced" and .source.issue.pull_request.merged_at != null and (((.source.issue.repository.full_name // "") | ascii_downcase) == ${JSON.stringify(repo.toLowerCase())})) | {number: .source.issue.number, merged_at: .source.issue.pull_request.merged_at}`;
  const backfillIssue = (num, minTime = -Infinity) => {
    try {
      for (const e of jsonLines(request(['api', `repos/${repo}/issues/${num}/timeline?per_page=100`, '--paginate', '--jq', tlJq]))) {
        if (!byNumber.has(e.number) && (!Number.isFinite(minTime) || Date.parse(e.merged_at) >= minTime)) fetchOnePr(e.number);
      }
    } catch { /* unreadable timeline: keep existing window */ }
  };
  for (const i of openIssues) {
    if (openRefNums.has(i.number)) { backfillIssue(i.number); continue; }
    const labels = i.labels || [], isJob = labels.some(l => JOB_LABELS.includes(l)) || /^Owner:\s*\S/m.test(i.body || '');
    const sec = waiting.currentSection(i.body), hasRun = /^## THIS IS THE JOB NOW/m.test(i.body || '');
    if (!isJob || !hasRun || labels.some(l => ['running', 'ryan', 'blocked'].includes(l))) continue;
    const start = waiting.runStart(i, sec);
    const hasOpen = !waiting.holdDeps(sec) && [...byNumber.values()].some(p => p.state === 'open' && waiting.prIssues(p).has(i.number));
    const delivered = hasOpen || [...byNumber.values()].some(p => waiting.prIssues(p).has(i.number) && !/^neon\/issue-\d{2,5}-/.test(p.head || '') && waiting.deliversRun(p, start));
    if (!delivered) backfillIssue(i.number, start.at);
  }
  const mergedIss = new Set([...byNumber.values()].filter(p => p.merged_at).flatMap(p => [...waiting.prIssues(p)]));
  for (const i of closedIssues) {
    if (i.state_reason === 'completed' && (i.labels || []).some(l => JOB_LABELS.includes(l)) && !mergedIss.has(i.number)) backfillIssue(i.number);
  }
  return [...byNumber.values()];
}

function fetchGithub(repo, now, request = gh) {
  const since = new Date(now - 7 * 24 * HOUR).toISOString();
  const defaultBranch = request(['api', `repos/${repo}`, '--jq', '.default_branch']).trim();
  if (!defaultBranch) throw new Error('Could not read the default branch for ' + repo);
  const refs = jsonLines(request(['api', `repos/${repo}/branches?per_page=100`, '--paginate', '--jq', '.[] | {name, sha: .commit.sha}']));
  const issues = jsonLines(request(['api', `repos/${repo}/issues?state=closed&since=${since}&per_page=100`, '--paginate', '--jq',
    '.[] | select(.pull_request == null) | {number, title, state, state_reason, closed_at, labels: [.labels[].name]}']));
  const openIssuesRoute = `repos/${repo}/issues?state=open&per_page=100`;
  const openIssuesRaw = request(['api', openIssuesRoute, '--paginate', '--jq',
    '.[] | select(.pull_request == null) | {number, title, body, created_at, updated_at, labels: [.labels[].name]}']);
  const openIssues = jsonLines(openIssuesRaw);
  const pulls = backfillWaitingPulls(repo, fetchPulls(repo, now, request), openIssues, issues, request);
  const patterns = branchPatterns(fs.readFileSync(autoPrPath, 'utf8'));
  const localPulls = pulls.filter(p => p.local_head);
  const coveredHeads = new Set(localPulls.map(p => p.head + ':' + (p.state === 'open' ? '' : p.head_sha)));
  const mergedHeads = new Set(pulls.filter(p => p.merged_at && (!p.base || p.base === defaultBranch)).map(p => p.head_sha));
  const activeIssues = new Set([...openIssues.map(i => i.number), ...issues.map(i => i.number),
    ...pulls.flatMap(p => [issueOf(p.head), issueOf(p.title), ...[...(p.body || '').matchAll(/\bRefs #(\d{2,5})\b/g)].map(m => Number(m[1]))].filter(Boolean))]);
  const maxKnownIssue = activeIssues.size ? Math.max(...activeIssues) : 0;
  const byName = new Map(refs.map(r => [r.name, r])), commitDates = new Map(), branches = [];
  // Dates only where a rule needs one: branches with no PR at their tip (and no open build PR for their issue), and partial branches.
  for (const r of refs) {
    const isPartial = r.name.endsWith('-partial'), full = isPartial ? byName.get(r.name.slice(0, -8)) : null;
    const iss = isPartial ? null : issueOf(r.name);
    const staleClosed = Boolean(iss && openIssues.length && iss <= maxKnownIssue && !activeIssues.has(iss));
    const need = isPartial ? SEAT_PREFIX.test(r.name) && !(full && full.sha === r.sha) : SEAT_PREFIX.test(r.name) &&
      !mergedHeads.has(r.sha) && !coveredHeads.has(r.name + ':') && !coveredHeads.has(r.name + ':' + r.sha) &&
      !(covered(patterns, r.name) ? findOpenBuildPrForBranch(r.name, localPulls) : /^muse\/wip-|\/pin-/.test(r.name)) && !staleClosed;
    if (need && !commitDates.has(r.sha)) commitDates.set(r.sha, request(['api', `repos/${repo}/commits/${r.sha}`, '--jq', '.commit.committer.date']).trim());
    r.date = need ? commitDates.get(r.sha) : new Date(now).toISOString();
    branches.push(r);
  }
  for (const p of pulls) {
    if (p.state !== 'open') continue;
    const check = request(['api', `repos/${repo}/commits/${p.head_sha}/check-runs?check_name=All%20checks&filter=latest`,
      '--jq', '[.check_runs[] | select(.app.slug == "github-actions")] | if length == 0 then "none" else (sort_by(.started_at, .id) | last | [.conclusion // "pending", .completed_at] | @tsv) end']).trim();
    [p.checks, p.green_at] = check.split('\t');
  }
  const comments = jsonLines(request(['api', `repos/${repo}/issues/comments?since=${since}&per_page=100`, '--paginate', '--jq',
    '.[] | {issue: (.issue_url | split("/") | last), user: .user.login, created_at, updated_at, body}']));
  const waitingReq = args => (args[0] === 'api' && args[1] === openIssuesRoute) ? openIssuesRaw : request(args);
  const waitingData = waiting.fetchWaiting(repo, now, { pulls, issues, comments }, waitingReq);
  const r = analyze({ branches, pulls, issues, comments }, patterns, now, (partial, full) => {
    // Compare immutable SHAs in this order: an "ahead" full head contains the partial tip.
    // If the compare cannot establish that, keep the partial visible.
    try {
      return request(['api', `repos/${repo}/compare/${partial.sha}...${full.sha}?per_page=1`, '--jq', '.status']).trim() === 'ahead';
    } catch {
      return false;
    }
  }, defaultBranch);
  const base = encodeURIComponent(defaultBranch);
  const compare = x => {
    const [raw, status] = request(['api', `repos/${repo}/compare/${base}...${x.sha}?per_page=1`, '--jq', '[.ahead_by, .status] | @tsv']).trim().split('\t');
    if (!/^\d+$/.test(raw)) throw new Error('Could not check whether ' + x.branch + ' is ahead of ' + defaultBranch);
    // A divergent side arm with no PR history may only be partly incorporated (#3757).
    // Keep it visible. A new head on a known branch and independent look arms still get their PRs.
    const arm = parseIssueBranch(x.branch)?.arm;
    if (status === 'diverged' && arm && !isReviewRecordArm(arm) && !localPulls.some(p => p.head === x.branch) &&
        pulls.some(p => p.merged_at && p.base === defaultBranch && parseIssueBranch(p.head)?.issue === x.issue)) x.manual = true;
    return Number(raw) > 0;
  };
  r.out.noPr = r.out.noPr.filter(compare);
  r.waiting = waiting.analyzeWaiting(waitingData, now);
  // Issue 3230: what the PC is doing, from the status file it pushes to voidsworn-relay-2.
  const pc = pcStatus.fetchPc(process.env.PC_STATUS_TOKEN);
  r.pc = pcStatus.analyzePc(pc.status, now, pc.error);
  return { ...r, defaultBranch };
}

function dispatch(repo, defaultBranch, candidates, request = gh) {
  const sent = [];
  const failed = [];
  for (const x of candidates.filter(x => !x.manual).slice(0, 20)) {
    try {
      // The sweep takes minutes. Don't dispatch a moved branch or a tip delivered during the scan.
      const head = request(['api', `repos/${repo}/commits/${encodeURIComponent(x.branch)}`, '--jq', '.sha']).trim();
      if (head !== x.sha) continue;
      const ahead = request(['api', `repos/${repo}/compare/${encodeURIComponent(defaultBranch)}...${head}?per_page=1`, '--jq', '.ahead_by']).trim();
      if (!/^[1-9]\d*$/.test(ahead)) continue;
      const merged = request(['api', `repos/${repo}/commits/${head}/pulls?per_page=100`, '--paginate', '--jq',
        `.[] | select(.merged_at and .base.ref == ${JSON.stringify(defaultBranch)} and .head.sha == ${JSON.stringify(head)}) | .number`]);
      if (merged.trim()) continue;
      // Run main's workflow. The orphaned branch may predate workflow_dispatch and must not supply its own workflow.
      request(['api', '-X', 'POST', `repos/${repo}/actions/workflows/auto_pr.yml/dispatches`,
        '-f', `ref=${defaultBranch}`, '-f', `inputs[branch]=${x.branch}`, '--silent']);
      sent.push(x.branch);
    } catch (error) {
      failed.push(x.branch + ': ' + error.message);
    }
  }
  return { sent, failed };
}

function main() {
  const argv = process.argv.slice(2);
  const opt = k => { const i = argv.indexOf(k); return i >= 0 ? argv[i + 1] : null; };
  const now = opt('--now') ? Date.parse(opt('--now')) : Date.now();
  if (!Number.isFinite(now)) throw new Error('--now requires a valid date');
  const issue = opt('--issue');
  if (argv.includes('--issue') && !/^[1-9]\d*$/.test(issue || '')) throw new Error('--issue requires a positive issue number');
  let result, liveRepo = null;
  if (argv.includes('--github')) {
    const repo = process.env.GITHUB_REPOSITORY || opt('--repo');
    if (!repo) throw new Error('--github needs GITHUB_REPOSITORY or --repo owner/name');
    result = fetchGithub(repo, now);
    liveRepo = repo;
  } else if (opt('--data')) {
    const data = JSON.parse(fs.readFileSync(opt('--data'), 'utf8'));
    const patterns = branchPatterns(fs.readFileSync(opt('--auto-pr') || autoPrPath, 'utf8'));
    result = analyze(data, patterns, now);
    if (data.openIssues) result.waiting = waiting.analyzeWaiting(data, now);
    if ('pcStatus' in data) result.pc = pcStatus.analyzePc(data.pcStatus, now, data.pcStatus ? '' : 'no file');
  } else { console.error('usage: stale_work.js --github [--dispatch] [--issue N] | --data file.json [--now ISO]'); process.exit(2); }
  const { sent, failed } = argv.includes('--dispatch') && liveRepo
    ? dispatch(liveRepo, result.defaultBranch, result.out.noPr) : { sent: [], failed: [] };
  const md = report(result, now, sent);
  console.log(md);
  if (process.env.GITHUB_STEP_SUMMARY) fs.appendFileSync(process.env.GITHUB_STEP_SUMMARY, md + '\n');
  if (issue && liveRepo) {
    gh(['api', '-X', 'PATCH', `repos/${liveRepo}/issues/${issue}`, '-F', 'body=@-', '--silent'], md);
  }
  for (const failure of failed) console.error('Dispatch failed: ' + failure);
  if (failed.length) process.exitCode = 1;
}
if (require.main === module) main();
module.exports = { analyze, branchPatterns, covered, report, fetchPulls, backfillWaitingPulls, fetchGithub, dispatch, PULL_WINDOW_DAYS, MAX_CLOSED_PR_PAGES };
