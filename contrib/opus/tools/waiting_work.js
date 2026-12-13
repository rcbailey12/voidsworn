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
//   D open pull requests with unresolved findings, green drafts or unreviewed heads, missing checks or conflicts.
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
  const sections = text.split(/(?=^## )/m);
  return sections.find(s => s.startsWith('## THIS IS THE JOB NOW')) || sections.find(s => s.startsWith('## ')) || '';
}

// A hold: the section's heading, or a line of it that starts with HOLD or Waiting, says it waits and names what on.
// A line saying "Hold lifted" ends the hold.
const HOLD_WORDS = /\b(HOLD|Waiting|not started|queue(?: only)? after|start only (?:when|after)|only after|wait(?:s)? (?:for|on))\b/i;
function holdDeps(section) {
  const lines = section.split('\n');
  if (lines.some(l => /\bhold lifted\b/i.test(l))) return null;
  const holdLines = [lines[0], ...lines.slice(1).filter(l => /^\s*(?:[-*>]\s*)?(?:\*\*)?(?:Hold|Waiting)\b/i.test(l))]
    .filter(l => HOLD_WORDS.test(l));
  const deps = new Set();
  for (const l of holdLines) {
    for (const m of l.matchAll(/([^\n.;]{0,60}?)\b(merges?|merged|lands|landed|is done|closes)\b/gi)) {
      for (const n of m[1].matchAll(/#?\b(\d{3,5})\b/g)) deps.add(Number(n[1]));
    }
  }
  // An explicit Hold without a merge condition needs a human release. An empty list never auto-lifts.
  return deps.size || holdLines.some(l => /\bhold\s*:/i.test(l)) ? [...deps] : null;
}

// Issue updated_at moves on labels and comments too. Prefer the Board's UTC run heading.
// For an undated rerun, keep it visible if the issue changed after the last delivery.
function runStart(i, section) {
  const heading = section.split('\n')[0];
  const stamp = /\b((?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)[a-z]* \d{1,2},?(?: 20\d\d)?|20\d\d-\d\d-\d\d)(?:[ T](\d\d?:\d\d(?::\d\d)?))?/i.exec(heading);
  if (stamp) {
    let date = stamp[1].replace(',', '');
    if (!/20\d\d/.test(date)) date += ' ' + (i.updated_at || i.created_at || '').slice(0, 4);
    const time = Date.parse(date + ' ' + (stamp[2] || '00:00') + ' UTC');
    if (Number.isFinite(time)) return time;
  }
  return Date.parse(/\brun 1\b/i.test(heading) && i.created_at || i.updated_at || i.created_at);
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

// Only the explicit verdict counts. Ryan's bar can have many individual PASS rows in a failed look.
function verdictLine(text) {
  return (text || '').split('\n').map(l => l.replace(/[*_`]/g, '').trim())
    .find(l => /^(?:#+\s*|[-+]\s*)?(?:overall )?verdict\s*:/i.test(l)) || '';
}
function verdictOf(text) {
  const m = /:\s*(FIX FIRST|BLOCKING|REQUEST CHANGES|PASS)\b/i.exec(verdictLine(text));
  return m ? (m[1].toUpperCase() === 'PASS' ? 'PASS' : 'FIX FIRST') : 'see file';
}

// data: { openIssues: [{number, title, labels, body, created_at, updated_at}],
//         issues: closed issues [{number, state:'closed', state_reason, closed_at}],
//         pulls: [{number, state, merged_at, updated_at, created_at, head, head_sha, title, body, checks,
//                  mergeable_state, head_date, head_reviews, draft}], comments: [{issue, user, created_at, body}],
//         reviews: [{pr, file, at, verdict, target}] }   (Neon reviews)
function analyzeWaiting(data, now) {
  const pulls = data.pulls || [];
  const ctx = {
    pulls,
    pullByNumber: new Map(pulls.map(p => [p.number, p])),
    issueByNumber: new Map([...(data.issues || []), ...(data.openIssues || []).map(i => ({ ...i, state: 'open' }))].map(i => [i.number, i])),
  };
  const openPrsFor = n => pulls.filter(p => p.state === 'open' && prIssues(p).has(n));
  const out = { idle: [], lifted: [], held: [], heldPrs: [], neon: [], needsFix: [], unreviewed: [], noChecks: [], conflict: [] };
  const held = new Set(), delivered = new Set();
  const commentsFor = p => (data.comments || []).filter(c => Number(c.issue) === p.number);
  const parked = new Set(pulls.filter(p => p.state === 'open' && boardHold(commentsFor(p))).map(p => p.number));

  for (const i of data.openIssues || []) {
    const labels = i.labels || [];
    const isJob = labels.some(l => JOB_LABELS.includes(l)) || /^Owner:\s*\S/m.test(i.body || '');
    if (labels.includes('blocked')) held.add(i.number);
    if (!isJob || labels.includes('blocked')) continue;
    const open = openPrsFor(i.number);
    const section = currentSection(i.body);
    const deps = holdDeps(section);
    const done = (deps || []).map(n => doneAt(n, ctx));
    if (deps && (!deps.length || done.some(d => !d))) {
      held.add(i.number);
      out.held.push({ issue: i.number, title: i.title, deps });
      continue;
    }
    if (labels.some(l => QUIET_LABELS.includes(l)) || /^Branch:\s*none\b/im.test((i.body || '').split(/^## /m)[0])) continue;
    if (open.some(p => parked.has(p.number))) continue;
    const start = runStart(i, section);
    if (pulls.some(p => Date.parse(p.merged_at) > start && prIssues(p).has(i.number))) {
      delivered.add(i.number);
      continue;
    }
    if (deps) {
      const liftedAt = done.sort()[done.length - 1];
      const moved = open.some(p => p.head_date && Date.parse(p.head_date) > Date.parse(liftedAt));
      if (!moved) out.lifted.push({ issue: i.number, title: i.title, deps, age: age(now, liftedAt) });
      continue;
    }
    // Only a ready current run counts as waiting; an issue with no "THIS IS THE JOB NOW" section is backlog.
    if (open.length || !/^## THIS IS THE JOB NOW/m.test(i.body || '')) continue;
    out.idle.push({ issue: i.number, title: i.title, age: age(now, i.updated_at || i.created_at) });
  }

  const onHold = p => parked.has(p.number) || [...prIssues(p)].some(n => held.has(n));
  // Attach a pinned look to its work PR so a later verdict can settle it and we count a fix only once.
  const looks = new Map();
  const newest = new Map();
  for (const r of data.reviews || []) {
    if (!r.target) continue;
    // A current-head blocker has no three-day expiry. The age limit is for loose review reminders.
    if (r.pin && ['FIX FIRST', 'PASS'].includes(r.verdict)) {
      const target = ctx.pullByNumber.get(r.target);
      for (const p of target ? [target] : openPrsFor(r.target)) {
        if (p.number === r.pr || !p.head_sha?.startsWith(r.pin)) continue;
        const previous = looks.get(p.number);
        if (!previous || Date.parse(r.at) > Date.parse(previous.at)) looks.set(p.number, r);
      }
    }
    if (age(now, r.at) > 72) continue;
    const prev = newest.get(r.target);
    if (!prev || Date.parse(r.at) > Date.parse(prev.at)) newest.set(r.target, r);
  }
  for (const r of newest.values()) {
    const iss = ctx.issueByNumber.get(r.target);
    const targetPr = ctx.pullByNumber.get(r.target);
    if (targetPr) { if (targetPr.state !== 'open') continue; } // a review that names a PR number directly
    else if (!iss || iss.state !== 'open') continue;
    if (held.has(r.target) || (iss && (iss.labels || []).some(l => l === 'ryan' || l === 'running'))) continue;
    const prs = targetPr ? [targetPr] : openPrsFor(r.target).filter(p => p.number !== r.pr && !/-look\b|-clips\b/.test(p.head || ''));
    if (prs.some(onHold) || (!prs.length && delivered.has(r.target) && r.verdict === 'see file')) continue;
    if (r.pin && prs.length && (r.verdict === 'FIX FIRST' || !prs.some(p => p.head_sha?.startsWith(r.pin)))) continue;
    if (prs.some(p => p.head_date && Date.parse(p.head_date) > Date.parse(r.at))) continue;
    if (pulls.some(p => p.merged_at && Date.parse(p.merged_at) > Date.parse(r.at) && prIssues(p).has(r.target) && !/^neon\//.test(p.head))) continue;
    out.neon.push({ ...r, age: age(now, r.at), prs: prs.map(p => p.number) });
  }

  for (const p of pulls) {
    if (p.state !== 'open') continue;
    if (onHold(p)) { out.heldPrs.push(p.number); continue; }
    const since = p.head_date || p.created_at || p.updated_at;
    const status = headStatus(p.head_sha, p.head_reviews || [], commentsFor(p), looks.get(p.number));
    if (status.fix) {
      out.needsFix.push({ pr: p.number, title: p.title, draft: p.draft, ...status.fix, age: age(now, status.fix.at || since) });
      continue;
    }
    if (p.mergeable_state === 'dirty') out.conflict.push({ pr: p.number, title: p.title, age: age(now, since) });
    if (!since) continue;
    if (p.checks === 'none' && age(now, since) > 1) out.noChecks.push({ pr: p.number, title: p.title, age: age(now, since) });
    const greenSince = p.green_at || since;
    if (p.checks === 'success' && age(now, greenSince) > 1 && (p.draft || !(status.reviewed || p.head_reviewed))) {
      out.unreviewed.push({ pr: p.number, title: p.title, draft: p.draft, age: age(now, greenSince) });
    }
  }
  for (const rows of [out.idle, out.lifted, out.neon, out.needsFix, out.unreviewed, out.noChecks, out.conflict]) {
    rows.sort((a, b) => b.age - a.age);
  }
  return out;
}

function reportWaiting(w) {
  const L = [];
  const all = [...w.idle, ...w.lifted, ...w.neon, ...w.needsFix, ...w.unreviewed, ...w.noChecks, ...w.conflict];
  const over = all.filter(x => x.age > FLAG_HOURS).length;
  L.push(`**Waiting with nobody moving it: ${all.length} items, ${over} over ${FLAG_HOURS} hours.** The Board clears this list every hour and takes anything over ${FLAG_HOURS} hours to Ryan.`, '');
  const flag = h => (h > FLAG_HOURS ? ' **OVER 2 H**' : '');
  const sec = (title, rows, fmt) => { L.push(`## ${title} (${rows.length})`, ''); for (const x of rows) L.push('- ' + fmt(x)); if (!rows.length) L.push('- none'); L.push(''); };
  sec('Job issues nobody is on (no running label, no open PR)', w.idle, x => `#${x.issue} ${x.title} (quiet ${hrs(x.age)})${flag(x.age)}`);
  sec('Holds that lifted but nothing started', w.lifted, x => `#${x.issue} ${x.title} (waited on ${x.deps.map(n => '#' + n).join(', ')}, done ${hrs(x.age)} ago)${flag(x.age)}`);
  sec('Neon reviews with no next step (send PASS to Ryan and label the issue ryan; push or run the fix for FIX FIRST)', w.neon,
    x => `#${x.target} ${x.verdict}: ${x.file} (review PR #${x.pr}, ${hrs(x.age)} ago${x.prs.length ? ', work PR ' + x.prs.map(n => '#' + n).join(', ') : ''})${flag(x.age)}`);
  sec('Needs fix', w.needsFix, x => {
    const why = x.look ? `#${x.look.target} FIX FIRST: ${x.look.file} (review PR #${x.look.pr}, work PR #${x.pr})` : `#${x.pr} ${x.reason}: ${x.title}`;
    return `${why} (${x.draft ? 'draft, ' : ''}${hrs(x.age)} ago)${flag(x.age)}`;
  });
  sec('Green drafts and pull requests with no review of the current head', w.unreviewed, x => `#${x.pr} ${x.title} (${x.draft ? 'draft, ' : ''}green for ${hrs(x.age)})${flag(x.age)}`);
  sec('Pull requests with no checks run', w.noChecks, x => `#${x.pr} ${x.title} (${hrs(x.age)} since push)${flag(x.age)}`);
  sec('Pull requests that conflict with main', w.conflict, x => `#${x.pr} ${x.title} (last push ${hrs(x.age)} ago)${flag(x.age)}`);
  L.push(`Held and still waiting (not counted): ${w.held.length ? w.held.map(x => '#' + x.issue + (x.deps.length ? ' on ' + x.deps.map(n => '#' + n).join('+') : '')).join(', ') : 'none'}.`, '');
  return L.join('\n');
}

// A worker reply or a link to a different commit is not a review pin. Use the opener and explicit verdict/head lines.
// Neon's delta looks open "Neon look r3 (delta): FIX FIRST (head <sha>)" (PR 3841, Dec 13); a look note with no verdict changes nothing.
const REVIEW_OPENER = /^(?:(?:Artoo|Neon|Board|Muse|Duet|Opus|Codex|Astra)\b.{0,30}?\b(?:review|look|follow-up|verdict|audit)|Review\b|Verdict\b|MERGE\b|APPROVE\b|PASS\b|FIX FIRST\b|REQUEST CHANGES\b|BLOCKING\b)/i;
function reviewHeader(body) {
  const lines = (body || '').trim().replace(/[*`]/g, '').split(/\r?\n/);
  return [lines[0], ...lines.slice(1).filter(l => /^(?:Verdict|Head|Commit|SHA)\s*:/i.test(l))].join(' ');
}

function headStatus(sha, reviews, comments, look) {
  const events = [];
  for (const r of reviews) {
    if (!sha || r.commit_id !== sha || BOTS.test(r.user || '') || r.state === 'DISMISSED') continue;
    events.push({ at: r.submitted_at, header: reviewHeader(r.body), state: r.state });
  }
  for (const c of comments) {
    const header = reviewHeader(c.body);
    const pin = /\b[0-9a-f]{8,40}\b/i.exec(header)?.[0].toLowerCase();
    if (BOTS.test(c.user || '') || !REVIEW_OPENER.test(header) || !pin || !sha?.startsWith(pin)) continue;
    events.push({ at: c.created_at, header });
  }
  if (look && look.pin && sha?.startsWith(look.pin)) events.push({ at: look.at, header: look.verdict, look });
  events.sort((a, b) => Date.parse(a.at) - Date.parse(b.at));
  let fix = null, reviewed = false;
  for (const e of events) {
    const line = e.header;
    const reason = e.state === 'CHANGES_REQUESTED' ? 'REQUEST CHANGES' : /^Artoo\b/i.test(line) ? 'Artoo' : null;
    const verdict = /(?:^|:\s*)(MERGE|APPROVE|PASS|BLOCKING|REQUEST CHANGES|FIX FIRST)\b(?! WITH CHANGES)/i.exec(line)?.[1].toUpperCase();
    if (reason) fix = { reason, at: e.at };
    else if (e.state === 'APPROVED' || ['MERGE', 'APPROVE', 'PASS'].includes(verdict)) {
      fix = null;
      reviewed = true;
    } else {
      const blocker = verdict || /\b(FIX FIRST|REQUEST CHANGES)\b/i.exec(line)?.[1].toUpperCase();
      if (blocker) fix = { reason: blocker, at: e.at, look: e.look };
    }
  }
  return { reviewed: reviewed && !fix, fix };
}
function headReviewed(sha, reviews, comments) {
  return headStatus(sha, reviews, comments).reviewed;
}

// Legacy Board holds (e.g. PR 3381) predate the Hold: field. Never accept a hold from an outside account.
function boardHold(comments) {
  const last = comments.filter(c => ['rcbailey12', 'rcbailey12fortnite-stack'].includes(c.user) &&
    /^\s*(?:\*\*)?Board (?:HOLD|UNHOLD)\b/i.test(c.body)).sort((a, b) => Date.parse(a.created_at) - Date.parse(b.created_at)).at(-1);
  return last && !/\b(?:unhold|hold lifted|hold released)\b/i.test(last.body.split('\n')[0]);
}

// ---- live data, REST only (RULEBOOK 2.5). `request(args)` runs gh and returns stdout.
function fetchWaiting(repo, now, base, request) {
  const jsonLines = s => s.split('\n').filter(Boolean).map(l => JSON.parse(l));
  const openIssues = jsonLines(request(['api', `repos/${repo}/issues?state=open&per_page=100`, '--paginate', '--jq',
    '.[] | select(.pull_request == null) | {number, title, body, created_at, updated_at, labels: [.labels[].name]}']));
  const comments = [];
  for (const p of base.pulls) {
    if (p.state !== 'open') continue;
    const d = JSON.parse(request(['api', `repos/${repo}/pulls/${p.number}`, '--jq', '{mergeable_state, draft, created_at, comments}']));
    Object.assign(p, d);
    p.head_date = request(['api', `repos/${repo}/commits/${p.head_sha}`, '--jq', '.commit.committer.date']).trim();
    p.head_reviews = jsonLines(request(['api', `repos/${repo}/pulls/${p.number}/reviews?per_page=100`, '--paginate', '--jq',
      '.[] | {commit_id, user: .user.login, submitted_at, state, body}']));
    // The seven-day after-merge feed can omit old blockers and Board holds.
    const recent = base.comments.filter(c => Number(c.issue) === p.number);
    if (recent.length < d.comments) {
      comments.push(...jsonLines(request(['api', `repos/${repo}/issues/${p.number}/comments?per_page=100`, '--paginate', '--jq',
        '.[] | {user: .user.login, created_at, body}'])).map(c => ({ ...c, issue: p.number })));
    } else comments.push(...recent);
  }
  // Read older Neon records only if they could review a still-open head.
  const openHeads = new Map();
  for (const p of base.pulls) {
    if (p.state !== 'open') continue;
    for (const n of [p.number, ...prIssues(p)]) {
      openHeads.set(n, Math.min(openHeads.get(n) ?? Infinity, Date.parse(p.head_date || p.created_at)));
    }
  }
  const reviews = [];
  for (const p of base.pulls) {
    if (!/^neon\//.test(p.head || '') || p.local_head === false) continue;
    const at = p.merged_at || p.created_at || p.updated_at;
    if (!at || (p.state !== 'open' && !p.merged_at)) continue;
    if (age(now, at) > 72 && ![...prIssues(p)].some(n => openHeads.get(n) <= Date.parse(at))) continue;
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
      const pin = /\b[0-9a-f]{8,40}\b/i.exec(verdictLine(text))?.[0].toLowerCase();
      reviews.push({ pr: p.number, file: f.filename.split('/').pop(), at: p.created_at, verdict: verdictOf(text), target, pin });
    }
  }
  return { openIssues, issues: base.issues, pulls: base.pulls, reviews, comments };
}

module.exports = { headReviewed, analyzeWaiting, reportWaiting, fetchWaiting, holdDeps, currentSection, verdictOf, prIssues, FLAG_HOURS };
