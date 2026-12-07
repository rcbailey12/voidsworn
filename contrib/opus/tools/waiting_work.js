'use strict';
// Waiting work sweep (Ryan, Dec 7 2026; Neon audit 3214). A plain script, no model calls: it lists work that is waiting
// with nobody moving it, so the Board clears a list each hour instead of remembering a long chat. stale_work.js runs it
// and puts its sections at the top of the same report on the same tracking issue.
//
// Lists (each item carries its age; anything over 2 hours is marked so the Board takes it to Ryan):
//   A job issues nobody is on: open, has an owner label or an "Owner:" line, a "## THIS IS THE JOB NOW" section (a run
//     ready to go; issues without one are backlog), not labelled running, ryan or blocked, no open pull request names it,
//     and not a hold that is still waiting.
//   B holds that lifted: the current section waits on a PR or issue ("queue after PR 2881 merges", "start only when
//     issue 3043 lands") and every one it names is done, but no run started and no open PR moved since.
//   C Neon reviews with no next step: a Neon review (neon/ branch that adds contrib/neon/reviews/*.md) from the last
//     3 days whose target issue is still open, not labelled ryan or running, and whose open PR has no new push since.
//     A PASS clears when the Board sends it to Ryan and puts the ryan label on the issue; a FIX FIRST clears when the fix
//     is pushed or a run starts.
//   D open pull requests that stall: green with no review of the current head for over an hour after the push, no checks run
//     at all for over an hour, or a conflict with main.
const HOUR = 3600e3;
const FLAG_HOURS = 2;
const JOB_LABELS = ['codex', 'opus', 'muse', 'neon', 'deepseek', 'sonnet'];
const QUIET_LABELS = ['running', 'ryan', 'blocked'];
const BOTS = /\[bot\]$|^github-actions$/;

const age = (now, iso) => (now - Date.parse(iso)) / HOUR;
const hrs = h => (h < 1 ? `${Math.max(1, Math.round(h * 60))} min` : h < 48 ? `${Math.round(h)} h` : `${Math.round(h / 24)} days`);

// Which issue numbers a pull request names: branch issue-N, title "Issue N:", body "Refs #N".
function prIssues(p) {
  const out = new Set();
  const b = /issue-(\d{2,5})\b/.exec(p.head || ''); if (b) out.add(Number(b[1]));
  const t = /^Issue (\d{2,5}):/.exec(p.title || ''); if (t) out.add(Number(t[1]));
  for (const m of (p.body || '').matchAll(/\bRefs #(\d{2,5})\b/g)) out.add(Number(m[1]));
  return out;
}

// The current section: the first "## " section of the body (the runner reads "THIS IS THE JOB NOW" first if present).
function currentSection(body) {
  const text = (body || '').replace(/\r\n/g, '\n');
  const now = /^## THIS IS THE JOB NOW[^\n]*\n[\s\S]*?(?=^## |(?![\s\S]))/m.exec(text);
  if (now) return now[0];
  const first = /^## [^\n]*\n[\s\S]*?(?=^## |(?![\s\S]))/m.exec(text);
  return first ? first[0] : '';
}

// A hold: the section's heading, or a line of it that starts with HOLD or Waiting, says it waits and names what on.
// A line saying "Hold lifted" ends the hold.
const HOLD_WORDS = /\b(HOLD|Waiting|not started|queue(?: only)? after|start only (?:when|after)|only after|wait(?:s)? (?:for|on))\b/i;
function holdDeps(section) {
  const lines = section.split('\n');
  if (lines.some(l => /\bhold lifted\b/i.test(l))) return null;
  const holdLines = [lines[0], ...lines.slice(1).filter(l => /^\s*(?:[-*>]\s*)?(?:\*\*)?(?:HOLD|Hold|Waiting)\b/.test(l))]
    .filter(l => HOLD_WORDS.test(l));
  const deps = new Set();
  for (const l of holdLines) {
    for (const m of l.matchAll(/([^\n.;]{0,60}?)\b(merges|merged|lands|landed|is done|closes)\b/gi)) {
      for (const n of m[1].matchAll(/#?\b(\d{3,5})\b/g)) deps.add(Number(n[1]));
    }
  }
  return deps.size ? [...deps] : null;
}

// When a dependency finished. A PR: its merge. An issue: closed as done, or a merged PR from that issue's own job branch
// (<seat>/issue-N, issues stay open after merges here). A Neon review branch or a PR that only says "Refs #N" does not
// count: a review or audit of N is not N's work landing (Artoo on PR 3226).
const BUILD_BRANCH = /^(codex|opus|work|muse|deepseek|sonnet)\/issue-(\d{2,5})$/;
function doneAt(n, ctx) {
  const pr = ctx.pullByNumber.get(n);
  if (pr) return pr.merged_at || null;
  const iss = ctx.issueByNumber.get(n);
  if (iss && iss.state === 'closed' && iss.state_reason !== 'not_planned') return iss.closed_at;
  const merged = ctx.pulls.filter(p => p.merged_at && Number((BUILD_BRANCH.exec(p.head || '') || [])[2]) === n)
    .map(p => p.merged_at).sort();
  return merged.length ? merged[merged.length - 1] : null;
}

// Neon's verdict word, read from the first lines of the review file. The Board reads the file; this only sorts.
function verdictOf(text) {
  const top = (text || '').split('\n').slice(0, 40).join('\n');
  const fix = /\bFIX FIRST\b|\bBLOCKING\b/i.test(top);
  const pass = /\bPASS\b/.test(top);
  return fix ? (pass ? 'mixed' : 'FIX FIRST') : pass ? 'PASS' : 'see file';
}

// data: { openIssues: [{number, title, labels, body, created_at, updated_at}],
//         issues: closed issues [{number, state:'closed', state_reason, closed_at}],
//         pulls: [{number, state, merged_at, updated_at, created_at, head, head_sha, title, body, checks,
//                  mergeable_state, head_date, head_reviewed, draft}],
//         reviews: [{pr, file, at, verdict, target}] }   (Neon reviews)
function analyzeWaiting(data, now) {
  const pulls = data.pulls || [];
  const ctx = {
    pulls,
    pullByNumber: new Map(pulls.map(p => [p.number, p])),
    issueByNumber: new Map([...(data.issues || []), ...(data.openIssues || []).map(i => ({ ...i, state: 'open' }))].map(i => [i.number, i])),
  };
  const openPrsFor = n => pulls.filter(p => p.state === 'open' && prIssues(p).has(n));
  const out = { idle: [], lifted: [], held: [], neon: [], unreviewed: [], noChecks: [], conflict: [] };

  for (const i of data.openIssues || []) {
    const labels = i.labels || [];
    const isJob = labels.some(l => JOB_LABELS.includes(l)) || /^Owner:\s*\S/m.test(i.body || '');
    if (!isJob || labels.some(l => QUIET_LABELS.includes(l))) continue;
    const open = openPrsFor(i.number);
    const deps = holdDeps(currentSection(i.body));
    if (deps) {
      const done = deps.map(n => doneAt(n, ctx));
      if (done.some(d => !d)) { out.held.push({ issue: i.number, title: i.title, deps }); continue; }
      const liftedAt = done.sort()[done.length - 1];
      const moved = open.some(p => p.head_date && Date.parse(p.head_date) > Date.parse(liftedAt));
      if (!moved) out.lifted.push({ issue: i.number, title: i.title, deps, age: age(now, liftedAt) });
      continue;
    }
    // Only a ready current run counts as waiting; an issue with no "THIS IS THE JOB NOW" section is backlog.
    if (open.length || !/^## THIS IS THE JOB NOW/m.test(i.body || '')) continue;
    out.idle.push({ issue: i.number, title: i.title, age: age(now, i.updated_at || i.created_at) });
  }

  // One row per target issue: its newest Neon review.
  const newest = new Map();
  for (const r of data.reviews || []) {
    if (!r.target || age(now, r.at) > 72) continue;
    const prev = newest.get(r.target);
    if (!prev || Date.parse(r.at) > Date.parse(prev.at)) newest.set(r.target, r);
  }
  for (const r of newest.values()) {
    const iss = ctx.issueByNumber.get(r.target);
    const targetPr = ctx.pullByNumber.get(r.target);
    if (targetPr) { if (targetPr.state !== 'open') continue; } // a review that names a PR number directly
    else if (!iss || iss.state !== 'open') continue;
    if (iss && (iss.labels || []).some(l => l === 'ryan' || l === 'running')) continue;
    const prs = targetPr ? [targetPr] : openPrsFor(r.target).filter(p => !/^neon\//.test(p.head || ''));
    if (prs.some(p => p.head_date && Date.parse(p.head_date) > Date.parse(r.at))) continue;
    if (pulls.some(p => p.merged_at && Date.parse(p.merged_at) > Date.parse(r.at) && prIssues(p).has(r.target) && !/^neon\//.test(p.head))) continue;
    out.neon.push({ ...r, age: age(now, r.at), prs: prs.map(p => p.number) });
  }

  for (const p of pulls) {
    if (p.state !== 'open') continue;
    if (p.mergeable_state === 'dirty') out.conflict.push({ pr: p.number, title: p.title, age: age(now, p.head_date || p.updated_at) });
    const since = p.head_date || p.created_at || p.updated_at;
    if (!since) continue;
    if (p.checks === 'none' && age(now, since) > 1) out.noChecks.push({ pr: p.number, title: p.title, age: age(now, since) });
    if (p.checks === 'success' && !p.draft && age(now, since) > 1 &&
        !p.head_reviewed) {
      out.unreviewed.push({ pr: p.number, title: p.title, age: age(now, since) });
    }
  }
  for (const k of ['idle', 'lifted', 'neon', 'unreviewed', 'noChecks', 'conflict']) out[k].sort((a, b) => b.age - a.age);
  return out;
}

function reportWaiting(w) {
  const L = [];
  const all = [...w.idle, ...w.lifted, ...w.neon, ...w.unreviewed, ...w.noChecks, ...w.conflict];
  const over = all.filter(x => x.age > FLAG_HOURS).length;
  L.push(`**Waiting with nobody moving it: ${all.length} items, ${over} over ${FLAG_HOURS} hours.** The Board clears this list every hour and takes anything over ${FLAG_HOURS} hours to Ryan.`, '');
  const flag = h => (h > FLAG_HOURS ? ' **OVER 2 H**' : '');
  const sec = (title, rows, fmt) => { L.push(`## ${title} (${rows.length})`, ''); for (const x of rows) L.push('- ' + fmt(x)); if (!rows.length) L.push('- none'); L.push(''); };
  sec('Job issues nobody is on (no running label, no open PR)', w.idle, x => `#${x.issue} ${x.title} (quiet ${hrs(x.age)})${flag(x.age)}`);
  sec('Holds that lifted but nothing started', w.lifted, x => `#${x.issue} ${x.title} (waited on ${x.deps.map(n => '#' + n).join(', ')}, done ${hrs(x.age)} ago)${flag(x.age)}`);
  sec('Neon reviews with no next step (send PASS to Ryan and label the issue ryan; push or run the fix for FIX FIRST)', w.neon,
    x => `#${x.target} ${x.verdict}: ${x.file} (review PR #${x.pr}, ${hrs(x.age)} ago${x.prs.length ? ', work PR ' + x.prs.map(n => '#' + n).join(', ') : ''})${flag(x.age)}`);
  sec('Green pull requests with no review of the current head (a GitHub review on it, or a review comment naming its sha)', w.unreviewed, x => `#${x.pr} ${x.title} (green, ${hrs(x.age)} since push)${flag(x.age)}`);
  sec('Pull requests with no checks run', w.noChecks, x => `#${x.pr} ${x.title} (${hrs(x.age)} since push)${flag(x.age)}`);
  sec('Pull requests that conflict with main', w.conflict, x => `#${x.pr} ${x.title} (last push ${hrs(x.age)} ago)${flag(x.age)}`);
  L.push(`Held and still waiting (not counted): ${w.held.length ? w.held.map(x => '#' + x.issue + ' on ' + x.deps.map(n => '#' + n).join('+')).join(', ') : 'none'}.`, '');
  return L.join('\n');
}

// A comment is a review when its first line opens like one (the reviewer's name and "review", or a verdict word) and
// it names the head's sha. Worker replies and status notes name shas too, so the sha alone is not enough (Artoo, PR 3226).
const REVIEW_OPENER = /^\s*(?:\*\*)?\s*(?:(?:Artoo|Neon|Board|Muse|Duet|Opus|Codex)\b[^\n]{0,20}?\b(?:review|follow-up)|Review\b|Verdict\b|MERGE\b|APPROVE\b|FIX FIRST\b|REQUEST CHANGES\b|BLOCKING\b)/i;
function headReviewed(sha, reviews, comments) {
  if (reviews.some(r => r.commit_id === sha && !BOTS.test(r.user || ''))) return true;
  const short = (sha || '').slice(0, 8);
  return short.length === 8 && comments.some(c => {
    const body = c.body || '';
    return REVIEW_OPENER.test(body.split('\n')[0]) && body.includes(short);
  });
}

// ---- live data, REST only (RULEBOOK 2.5). `request(args)` runs gh and returns stdout.
function fetchWaiting(repo, now, base, request) {
  const jsonLines = s => s.split('\n').filter(Boolean).map(l => JSON.parse(l));
  const openIssues = jsonLines(request(['api', `repos/${repo}/issues?state=open&per_page=100`, '--paginate', '--jq',
    '.[] | select(.pull_request == null) | {number, title, body, created_at, updated_at, labels: [.labels[].name]}']));
  for (const p of base.pulls) {
    if (p.state !== 'open') continue;
    const d = JSON.parse(request(['api', `repos/${repo}/pulls/${p.number}`, '--jq', '{mergeable_state, draft, created_at}']));
    Object.assign(p, d);
    p.head_date = request(['api', `repos/${repo}/commits/${p.head_sha}`, '--jq', '.commit.committer.date']).trim();
    if (p.checks === 'success') {
      // Reviewed = a review of this exact head: a GitHub review on the head commit, or a comment that names the head's
      // sha (reviews are pinned to the commit read). A status note like "GPU queued" is not a review (Artoo, PR 3226).
      const rv = jsonLines(request(['api', `repos/${repo}/pulls/${p.number}/reviews?per_page=100`, '--jq', '.[] | {commit_id, user: .user.login}']));
      const cm = base.comments.filter(c => Number(c.issue) === p.number && !BOTS.test(c.user || ''));
      p.head_reviewed = headReviewed(p.head_sha, rv, cm);
    }
  }
  // Neon reviews: neon/ pull requests from the last 3 days that add or change contrib/neon/reviews/*.md.
  const reviews = [];
  for (const p of base.pulls) {
    if (!/^neon\//.test(p.head || '') || p.local_head === false) continue;
    const at = p.merged_at || p.created_at || p.updated_at;
    if (!at || age(now, at) > 72 || (p.state !== 'open' && !p.merged_at)) continue;
    if (!p.created_at) p.created_at = request(['api', `repos/${repo}/pulls/${p.number}`, '--jq', '.created_at']).trim();
    const files = jsonLines(request(['api', `repos/${repo}/pulls/${p.number}/files?per_page=100`, '--jq', '.[] | {filename, status}']))
      .filter(f => /^contrib\/neon\/reviews\/[^/]+\.md$/.test(f.filename) && f.status !== 'removed');
    for (const f of files) {
      let text = '';
      try {
        text = request(['api', `repos/${repo}/contents/${f.filename}?ref=${p.head_sha}`, '-H', 'Accept: application/vnd.github.raw']);
      } catch { /* unreadable file: still listed */ }
      // The review PR's branch names the issue it reviews (neon/issue-3125-ear-r3); else the file name (ear_3125_r3.md).
      const fromName = /_(\d{4,5})(?=[_r.])/.exec(f.filename.split('/').pop());
      const target = [...prIssues(p)][0] || (fromName ? Number(fromName[1]) : null);
      reviews.push({ pr: p.number, file: f.filename.split('/').pop(), at: p.created_at, verdict: verdictOf(text), target });
    }
  }
  return { openIssues, issues: base.issues, pulls: base.pulls, reviews };
}

module.exports = { headReviewed, analyzeWaiting, reportWaiting, fetchWaiting, holdDeps, currentSection, verdictOf, prIssues, FLAG_HOURS };
