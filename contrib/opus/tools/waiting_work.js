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
//   E held jobs (issue 3927): every job labelled blocked, and every job whose current run waits on a PR or issue, is
//     inspected, not skipped. Its named prerequisites are split into merged, closed unmerged and still open, with a
//     suggested action (release, replace or retain) for the Board. Report only: nothing is released, relabelled or edited.
// Delivery counts against the current run only (issue 3927): a merged PR hides a job only if it lands the run that is
// current now. A date-only heading ("run 2 (Board Dec 13 2026)") does not let a PR merged earlier that day count.
const fs = require('node:fs');
const path = require('node:path');
const Module = require('node:module');
const { execFileSync } = require('node:child_process');
const { dateNear } = require('../../../tools/ci/date_near');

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
// Returns { at, dayEnd, run }: dayEnd is set when the heading gives a date with no time, because the run then started
// at some unknown time that day, not at midnight (issue 3927: #3864 run 2 was hidden by run 1's PR merged that evening).
function runStart(i, section) {
  const heading = section.split('\n')[0];
  const run = Number((/\brun (\d{1,3})\b/i.exec(heading) || [])[1]) || null;
  const stamp = /\b((?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)[a-z]* \d{1,2},?(?: 20\d\d)?|20\d\d-\d\d-\d\d)(?:,? (?:at )?|T)?(\d\d?:\d\d(?::\d\d)?)?/i.exec(heading);
  if (stamp) {
    let date = stamp[1].replace(',', '');
    if (!/20\d\d/.test(date)) {
      // The heading was written before the update, so "Dec 30" on an issue updated on Jan 2 is last year's (issue 4619).
      // A month ahead leaves room for a run booked after New Year.
      date = dateNear(date, i.updated_at || i.created_at, { aheadDays: 31 })?.toISOString().slice(0, 10);
    }
    const time = date ? Date.parse(date + ' ' + (stamp[2] || '00:00') + ' UTC') : NaN;
    if (Number.isFinite(time)) return { at: time, dayEnd: stamp[2] ? null : time + 24 * HOUR, run };
  }
  return { at: Date.parse(/\brun 1\b/i.test(heading) && i.created_at || i.updated_at || i.created_at), dayEnd: null, run };
}

// Which runs a pull request says it delivers ("#3864 run 2", "Issue 3122 run 4", "run 2:"). Empty when it names none.
function prRuns(p) {
  return new Set([...`${p.title || ''}\n${p.body || ''}`.matchAll(/\brun (\d{1,3})\b/gi)].map(m => Number(m[1])));
}
// A review record or look arm is not the job's work landing (Artoo on PR 3226). A seat's own build branch is, Neon
// included (Artoo on PR 3929: neon/issue-3857, PR 3862, delivered #3857's mockups). reviewPrs: PRs known to add a
// contrib/neon/reviews/ record.
const REVIEW_ARM = /^neon\/issue-\d{2,5}-.*\b(?:look|review|audit|clips)\b/;
const REVIEW_ONLY = (p, reviewPrs) => /-(?:look|clips)$/.test(p.head || '') || REVIEW_ARM.test(p.head || '') || !!reviewPrs?.has(p.number);
// Does a merged PR deliver the current run? It must be merged after the run started; with a date-only heading, after
// that whole day, unless it names the current run. A PR that names other runs only never delivers this one.
function deliversRun(p, start, reviewPrs) {
  if (!p.merged_at || REVIEW_ONLY(p, reviewPrs)) return false;
  const merged = Date.parse(p.merged_at);
  const runs = prRuns(p);
  const named = start.run && runs.size ? runs.has(start.run) : null;
  if (named === false) return false;
  if (start.dayEnd) return merged > start.dayEnd || (named === true && merged >= start.at);
  return merged > start.at;
}

// When a dependency finished. A PR: its merge. An issue: closed as done, or a merged PR from that issue's own job branch
// (<seat>/issue-N, issues stay open after merges here). A Neon review branch or a PR that only says "Refs #N" does not
// count: a review or audit of N is not N's work landing (Artoo on PR 3226).
const BUILD_BRANCH = /^(codex|opus|work|muse|neon|deepseek|sonnet)\/issue-(\d{2,5})$/;
function doneAt(n, ctx) {
  const pr = ctx.pullByNumber.get(n);
  if (pr) return pr.merged_at || null;
  const iss = ctx.issueByNumber.get(n);
  if (iss && iss.state === 'closed' && iss.state_reason !== 'not_planned') return iss.closed_at;
  const merged = ctx.pulls.filter(p => p.merged_at && Number((BUILD_BRANCH.exec(p.head || '') || [])[2]) === n)
    .map(p => p.merged_at).sort();
  return merged.length ? merged[merged.length - 1] : null;
}

// Where a named prerequisite stands (issue 3927). merged: PR merged, issue closed as done, or the issue's own job branch
// merged. closed_unmerged: PR closed without merging, issue closed as not planned. open: still to land. unknown: not in
// the data (an issue closed long ago that the lookup could not read).
function depState(n, ctx) {
  const pr = ctx.pullByNumber.get(n);
  if (pr) {
    if (pr.merged_at) return { n, state: 'merged', at: pr.merged_at, pr: true };
    if (pr.state !== 'closed') return { n, state: 'open', pr: true };
    // Superseded, not failed (Artoo on PR 3929: PR 3093 closed, its #3080 completed through PR 3670): every issue the
    // closed PR names is closed as done, or another PR from the same branch merged.
    const named = [...prIssues(pr)].map(k => ctx.issueByNumber.get(k));
    const doneIssues = named.length && named.every(iss => iss && iss.state === 'closed' && iss.state_reason !== 'not_planned');
    const sameBranch = ctx.pulls.find(q => q.merged_at && q.head && q.head === pr.head);
    if (doneIssues || sameBranch) {
      return { n, state: 'merged', at: sameBranch?.merged_at || named.map(iss => iss.closed_at).filter(Boolean).sort().at(-1) || null, pr: true, superseded: true };
    }
    return { n, state: 'closed_unmerged', at: pr.closed_at || pr.updated_at || null, pr: true };
  }
  const iss = ctx.issueByNumber.get(n);
  if (!iss) return { n, state: 'unknown' };
  if (iss.state === 'closed') {
    return iss.state_reason === 'not_planned' ? { n, state: 'closed_unmerged', at: iss.closed_at } : { n, state: 'merged', at: iss.closed_at };
  }
  // An open issue with a current run lands only when that run is delivered (#3540 waits on #3804 run 2, not on the
  // run 1 PR that already merged). An open issue with no current run falls back to its job branch merge.
  // An open issue that is itself held has not landed, whatever merged under it before (#3540 waits on #3804's publish).
  if ((iss.labels || []).includes('blocked')) return { n, state: 'open' };
  const section = currentSection(iss.body);
  if (/^## THIS IS THE JOB NOW/.test(section)) {
    const start = runStart(iss, section);
    const hit = ctx.pulls.filter(p => prIssues(p).has(n) && deliversRun(p, start, ctx.reviewPrs)).map(p => p.merged_at).sort().at(-1);
    return hit ? { n, state: 'merged', at: hit } : { n, state: 'open' };
  }
  const done = doneAt(n, ctx);
  return done ? { n, state: 'merged', at: done } : { n, state: 'open' };
}

// What a held job names as its prerequisites: the hold lines of the preamble (above the first "## ") and of the current
// section, plus its heading when it says it waits. Older sections are history and are not read.
const HOLD_LINE = /^\s*(?:[-*>]\s*)?(?:\*\*)?(?:Hold|Waiting|Blocked|Shelved|Deferred|Parked|Start (?:only )?after|Queue (?:only )?after)\b/i;
const LATER = /\b(?:post-playtest|after the playtest|shelved|shelf|parked|deferred|later)\b/i;
function holdRefs(body, section) {
  const text = (body || '').replace(/\r\n/g, '\n');
  const pre = text.split(/^## /m)[0];
  const head = section.split('\n')[0];
  const lines = [...pre.split('\n'), ...section.split('\n').slice(1)].filter(l => HOLD_LINE.test(l));
  if (HOLD_WORDS.test(head) || LATER.test(head) || /\bHOLD\b/.test(head)) lines.unshift(head);
  const refs = new Set();
  for (const l of lines) {
    for (const m of l.matchAll(/(?:\bPRs?\s*#?|\bissues?\s*#?|#)(\d{3,5})\b/gi)) refs.add(Number(m[1]));
    // "queue after 2851 MERGES": a bare number right before a landing word, as holdDeps reads it.
    for (const m of l.matchAll(/([^\n.;]{0,60}?)\b(merges?|merged|lands|landed|is done|closes)\b/gi)) {
      for (const n of m[1].matchAll(/#?\b(\d{3,5})\b/g)) refs.add(Number(n[1]));
    }
  }
  return { refs: [...refs], lines, later: lines.some(l => LATER.test(l)) };
}

// The Board's next step for one hold. Text only; the Board decides and edits the issue by hand.
// A merged prerequisite is not finished proof (Artoo on PR 3929, #3759): RELEASE only when the hold lines ask for nothing
// but merges and no Board note on the issue came after the last merge. Otherwise list the merges and retain.
const PROOF_WORDS = /\b(?:proof|prove[sn]?|OK|approv\w*|pick|Ryan|pictures?|verif\w*|measur\w*|receipts?|live run|look)\b/;
function holdAdvice(deps, later, { lines = [], boardNote = null } = {}) {
  const by = s => deps.filter(d => d.state === s);
  const [merged, gone, open, unknown] = ['merged', 'closed_unmerged', 'open', 'unknown'].map(by);
  // A post-playtest or deferred hold waits on the playtest, not on its prerequisites: retain, but say what changed.
  if (later) {
    return { action: 'retain', why: 'post-playtest, shelved or deferred' +
      (gone.length ? `; ${gone.map(d => '#' + d.n).join(', ')} closed without merging, so name a replacement when it reopens`
        : deps.length && !open.length && !unknown.length ? '; its named prerequisites already landed' : deps.length ? '' : '; no prerequisite named') };
  }
  // Something still open keeps the hold whatever else closed; say so, but do not count it as overdue (Artoo on PR 3929).
  if ((open.length || unknown.length) && gone.length) {
    return { action: 'retain', why: `waits on ${[...open, ...unknown].map(d => '#' + d.n).join(', ')}; ` +
      `${gone.map(d => '#' + d.n).join(', ')} also closed without merging, so name its replacement before lifting` };
  }
  if (gone.length) {
    return { action: 'replace', why: `${gone.map(d => '#' + d.n).join(', ')} closed without merging; name its replacement or defer with a reason`,
      at: gone.map(d => d.at).filter(Boolean).sort().at(-1) || null };
  }
  if (open.length || unknown.length) return { action: 'retain', why: `waits on ${[...open, ...unknown].map(d => '#' + d.n).join(', ')}` };
  if (merged.length) {
    const at = merged.map(d => d.at).filter(Boolean).sort().at(-1) || null;
    const proof = lines.map(l => PROOF_WORDS.exec(l)?.[0]).find(Boolean);
    if (proof) return { action: 'retain', why: `named prerequisites merged, but the hold also asks for "${proof}"; lift only once that is shown` };
    if (boardNote && at && Date.parse(boardNote) > Date.parse(at)) {
      return { action: 'retain', why: `named prerequisites merged; a Board note at ${boardNote.slice(0, 16).replace('T', ' ')} UTC came after, so follow that note` };
    }
    return { action: 'release', why: 'every named prerequisite merged and no later Board note; check the hold and Done when, then lift it by hand', at };
  }
  return { action: 'retain', why: 'no prerequisite named; a person lifts it' };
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
    reviewPrs: new Set((data.reviews || []).map(r => r.pr)),
    issueByNumber: new Map([...(data.issues || []), ...(data.openIssues || []).map(i => ({ ...i, state: 'open' }))].map(i => [i.number, i])),
  };
  const openPrsFor = n => pulls.filter(p => p.state === 'open' && prIssues(p).has(n));
  const out = { idle: [], lifted: [], held: [], holds: [], heldPrs: [], neon: [], needsFix: [], unreviewed: [], noChecks: [], conflict: [], unread: reader.why };
  // Issue 3927: a held job is inspected, never skipped. Report only.
  const inspect = (i, section, deps, blocked) => {
    const states = deps.map(n => depState(n, ctx));
    const refs = holdRefs(i.body, section);
    const boardNote = (data.issueComments || []).filter(c => Number(c.issue) === i.number && BOARD_USERS.includes(c.user) &&
      /^\s*(?:\*\*)?Board\b/.test(c.body || '')).map(c => c.created_at).sort().at(-1) || null;
    const advice = holdAdvice(states, refs.later || LATER.test(i.title || ''), { lines: refs.lines, boardNote });
    const pick = s => states.filter(d => d.state === s).map(d => d.superseded ? `${d.n} (superseded)` : d.n);
    out.holds.push({ issue: i.number, title: i.title, blocked, merged: pick('merged'), closedUnmerged: pick('closed_unmerged'),
      open: pick('open'), unknown: pick('unknown'), ...advice, ...(advice.at ? { age: age(now, advice.at) } : {}) });
  };
  const held = new Set(), delivered = new Set();
  const commentsFor = p => (data.comments || []).filter(c => Number(c.issue) === p.number);
  const parked = new Set(pulls.filter(p => p.state === 'open' && boardHold(commentsFor(p))).map(p => p.number));

  for (const i of data.openIssues || []) {
    const labels = i.labels || [];
    const isJob = labels.some(l => JOB_LABELS.includes(l)) || /^Owner:\s*\S/m.test(i.body || '');
    const section = currentSection(i.body);
    if (labels.includes('blocked')) {
      held.add(i.number);
      inspect(i, section, holdRefs(i.body, section).refs, true);
      continue;
    }
    if (!isJob) continue;
    const open = openPrsFor(i.number);
    const deps = holdDeps(section);
    const done = (deps || []).map(n => doneAt(n, ctx));
    if (deps && (!deps.length || done.some(d => !d))) {
      held.add(i.number);
      out.held.push({ issue: i.number, title: i.title, deps });
      inspect(i, section, deps, false);
      continue;
    }
    if (labels.some(l => QUIET_LABELS.includes(l)) || /^Branch:\s*none\b/im.test((i.body || '').split(/^## /m)[0])) continue;
    if (open.some(p => parked.has(p.number))) continue;
    const start = runStart(i, section);
    if (pulls.some(p => prIssues(p).has(i.number) && deliversRun(p, start, ctx.reviewPrs))) {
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
  const ACTION_ORDER = { release: 0, replace: 1, retain: 2 };
  out.holds.sort((a, b) => ACTION_ORDER[a.action] - ACTION_ORDER[b.action] || (b.age ?? -1) - (a.age ?? -1) || a.issue - b.issue);
  return out;
}

function reportWaiting(w) {
  const L = [];
  // A hold the Board can act on (release or replace) counts; a hold still waiting does not.
  const actionable = (w.holds || []).filter(x => x.action !== 'retain').map(x => ({ ...x, age: x.age ?? 0 }));
  const all = [...w.idle, ...w.lifted, ...w.neon, ...w.needsFix, ...w.unreviewed, ...w.noChecks, ...w.conflict, ...actionable];
  const over = all.filter(x => x.age > FLAG_HOURS).length;
  if (w.unread) L.push(`**The verdict reader did not load (${w.unread}), so no comment counts as a pass here.** Fix ${READER} or its loading in waiting_work.js.`, '');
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
  const nums = a => a.map(n => '#' + n).join(', ');
  sec('Held jobs, inspected (suggested action for the Board; nothing is released automatically)', w.holds || [], x => {
    const parts = [x.merged.length && `merged ${nums(x.merged)}`, x.closedUnmerged.length && `closed unmerged ${nums(x.closedUnmerged)}`,
      x.open.length && `open ${nums(x.open)}`, x.unknown.length && `not found ${nums(x.unknown)}`].filter(Boolean);
    const since = x.action !== 'retain' && x.age != null ? `, ${hrs(x.age)} ago` : '';
    return `#${x.issue} ${x.title}${x.blocked ? ' [blocked]' : ''}: ${x.action.toUpperCase()} (${x.why}${since})` +
      `; prerequisites: ${parts.length ? parts.join('; ') : 'none named'}${x.action !== 'retain' ? flag(x.age ?? 0) : ''}`;
  });
  // A text hold the Board can act on is counted in the held-jobs section above, not here.
  const stillHeld = w.held.filter(x => !(w.holds || []).some(h => h.issue === x.issue && h.action !== 'retain'));
  L.push(`Held and still waiting (not counted): ${stillHeld.length ? stillHeld.map(x => '#' + x.issue + (x.deps.length ? ' on ' + x.deps.map(n => '#' + n).join('+') : '')).join(', ') : 'none'}.`, '');
  return L.join('\n');
}

// A worker reply or a link to a different commit is not a review pin. Use the opener and explicit verdict/head lines.
// Neon's delta looks open "Neon look r3 (delta): FIX FIRST (head <sha>)" (PR 3841, Dec 13); a look note with no verdict changes nothing.
const REVIEW_OPENER = /^(?:(?:Artoo|Neon|Board|Muse|Duet|Opus|Claude|Codex|Astra|DeepSeek)\b.{0,30}?\b(?:review|look|follow-up|verdict|audit)|Review\b|Verdict\b|MERGE\b|APPROVE\b|(?:CODE )?PASS\b|FIX FIRST\b|REQUEST CHANGES\b|BLOCKING\b)/i;
function reviewHeader(body, lines) {
  const first = body.trim().split('\n')[0];
  return [first, ...lines.slice(visible(first).lines.length)].map(line => line.replace(/[*`]/g, ''))
    .filter((line, i) => !i || /^(?:Verdict|Head|Commit|SHA)\s*:/i.test(line)).join(' ');
}

// Issue 4619: tools/pc/review_verdict.js is the one reader of code verdicts (RULEBOOK 2.10). Three rounds on PR 4627 each found a
// finding that a second reader here had cleared, so the text rules below may add a finding or refuse a pass, and never grant a
// CODE PASS. The hourly job checks out neither that file nor every tool it loads. There its text comes from Git, as in
// tools/ci/select_checks.js, and without its own helpers, because reading a verdict needs none. When it cannot be read, no comment
// counts as a pass, and the report says so on top.
const READER = 'tools/pc/review_verdict.js';
function loadReader() {
  const root = path.resolve(__dirname, '../../..'), file = path.join(root, READER);
  const whole = read => {
    if (typeof read !== 'function') throw new Error('it exports no verdictsAt');
    return { read };
  };
  try { return whole(require('../../../tools/pc/review_verdict.js').verdictsAt); } catch { /* not all of it is checked out */ }
  try {
    const text = fs.existsSync(file) ? fs.readFileSync(file, 'utf8')
      : execFileSync('git', ['show', ':' + READER], { cwd: root, encoding: 'utf8', stdio: 'pipe', timeout: 60000, windowsHide: true });
    const tool = new Module(file, module), load = tool.require.bind(tool);
    tool.filename = file;
    tool.require = id => id.startsWith('.') ? {} : load(id);
    tool._compile(text, file);
    return whole(tool.exports.verdictsAt);
  } catch (error) { return { read: null, why: String(error.message).split('\n')[0] }; }
}
const reader = loadReader();

// The repository is public, so only these accounts can pass anything or hold for the Board. The verdict reader knows the first one.
const BOARD_USERS = ['rcbailey12', 'rcbailey12fortnite-stack'];

// Who signed, by model family. Two names of one family are one reviewer, as in the verdict reader. A name signs as "Neon look r2
// (anything): ...", in brackets with only review words beside it ("PASS at <sha> (Neon)"), or in the tag. Null when nobody signs or
// two signatures differ. A tag under a line that names somebody else signs nothing.
const FAMILY = new Map([['opus', 'claude'], ['astra', 'codex'],
  ...['claude', 'codex', 'neon', 'deepseek', 'board', 'artoo', 'muse', 'duet'].map(name => [name, name])]);
const KIND = '(?:blind|code|technical|visual|delta|merge|review|look|follow-up|verdict|audit)';
const LEADS = new RegExp(`^(?:#{1,6} )?(\\w+)(?:['\u2019]s)?(?: \\d[\\d.]*)? \\(?(?:${KIND} )*(?:review|look|follow-up|verdict|audit)\\b`, 'i');
const IN_BRACKETS = new RegExp(`\\((\\w+)(?:,? (?:${KIND}|r?\\d[\\d.]*))*\\)`, 'gi');
function signer(header, tag) {
  const family = name => FAMILY.get(name?.toLowerCase());
  const signed = [family(LEADS.exec(header)?.[1]), ...[...header.matchAll(IN_BRACKETS)].map(m => family(m[1]))].filter(Boolean);
  const others = signed.length ? [] : (header.match(/\w+/g) || []).map(family).filter(Boolean);
  const all = new Set([...signed, ...(tag?.who ? [tag.who, ...others] : [])]);
  return all.size === 1 ? [...all][0] : null;
}

// The vs-verdict tag on a comment's last line, or null, also when it is misspelled. No pass agrees with an incomplete one.
function verdictTag(body, sha) {
  const inside = /^<!-- vs-verdict\b(.*)-->$/i.exec(body.trimEnd().split('\n').at(-1))?.[1];
  if (inside === undefined) return null;
  const field = name => new RegExp('\\b' + name + '=([\\w-]+)', 'i').exec(inside)?.[1].toLowerCase() || '';
  const verdict = field('verdict').replace(/[_-]/g, ' ').toUpperCase(), at = field('at');
  const onHead = at.length >= 8 && Boolean(sha?.startsWith(at));
  return { who: FAMILY.get(field('reviewer')) || null, verdict, onHead,
    holds: onHead && ['FIX FIRST', 'BLOCK', 'BLOCKING', 'REQUEST CHANGES'].includes(verdict) };
}

// Rounds 4 and 5 of PR 4627: a comment is read to its last line, so no hold and no other commit is too far down to count.
// "lines" are the lines a person reads: no closed code block or HTML comment, and no tags, marks or letters that cannot be seen.
// Struck-out words keep their marks, and a code block or comment that never closes hides nothing. joined[i] is the line that carries
// on line i in the same paragraph. "paragraphs" are such lines as one text, so "No longer" and "a pass" on two lines are one hold.
// Anyone can comment here, so each pattern below reads a character a fixed number of times, also in 65,536 of the same one.
const HIDDEN = /^ {0,3}(([`~])\2\2+)(?!\2)(?!.*[`~]).*\n(?:(?! {0,3}\1.*\w).*\n)*?^ {0,3}\1\2*(?!\2)[^\S\n]*$|^ {0,3}<!--(?:(?!<!--)[^])*?-->|<!--(?:(?!<!--)[^`\n])*?-->/gm;
const unbroken = body => (body || '').replace(/\r\n?|[\v\f\u0085\u2028\u2029]/g, '\n');
function visible(body) {
  const text = unbroken(body).normalize('NFKC').replace(/\p{Cf}/gu, '').replace(HIDDEN, (...found) => /[.;:!?]/.test(found.at(-1)[found.at(-2) - 1]) ? ' ' : '')
    .replace(/<\/?(?:br|p|div|li|[uo]l|tr|h[1-6r]|table|blockquote|pre|details|summary)\b[^<>]*>/gi, '\n')
    .replace(/<\/?t[dh]\b[^<>]*>/gi, ' | ').replace(/<\/?(?:del|s|strike)\b[^<>]*>/gi, '~~').replace(/<\/?[a-z]+\b[^<>]*>/gi, '')
    .replace(/&(?:#39|#x27|#8217|apos|[lr]squo);|[\u2018\u2019\u02bc\u2032]/gi, "'").replace(/&#?\w{1,30};/g, ' ').replace(/[\u2010-\u2012\u2212]/g, '-')
    .replace(/\\(?=[^\w\s]|\n)/g, '').replace(/^([> \t]*)\*(?=[ \t])/gm, '$1-').replace(/\*|(?<!\w)_+|(?<!_)_+(?!\w)/g, '').replace(/[^\S\n]+/g, ' ');
  const lines = [], joined = [], paragraphs = [];
  let open = [];
  const end = () => { if (open.length > 1) paragraphs.push(open.join(' ')); open = []; };
  for (const raw of text.split('\n')) {
    const line = raw.trim(), bare = line.replace(/^[> \t]+/, ''), one = /^(?:#{1,6}\s|\|)/.test(bare); // a heading or a table row stands alone
    if (one || !/[^\W_]/.test(line) || /^(?:[-+\u2022]|\d{1,9}[.)])\s/.test(bare)) end();
    if (!/[^\W_]/.test(line)) continue;
    if (open.length) joined[lines.length - 1] = line;
    lines.push(line);
    joined.push('');
    open.push(bare);
    if (one) end();
  }
  end();
  return { lines, joined, paragraphs };
}

// Where a statement can start: each word after a stop, a colon, a table bar or a dash.
const STOPS = /(?:^|[.;!?:|](?=\s)|\s[\u2013\u2014-]+(?=\s))[^\w~]*/g;
const starts = text => [...text.matchAll(STOPS)].map(stop => stop.index + stop[0].length);
const from = (pattern, text, start) => { pattern.lastIndex = start; return pattern.exec(text); }; // for a sticky pattern
// Line i and up to four lines that carry it on: they start in lower case or with a number.
const carried = ({ joined }, lines, i) => { let k = i; while (k < i + 4 && /^[^\w~]*(?:[a-z\d]|[A-F\d]{7})/.test(joined[k] || '')) k++; return lines.slice(i, k + 1).join(' '); };

// The first hold or withdrawal a comment states, as a word for the report, or null. Every line and paragraph is read, by four rules:
// 1. A line labelled verdict, status or decision must plainly pass, and one that opens with blockers must say there are none.
// 2. A hold or a withdrawal counts where it is stated: at the start of a line or sentence, after a colon, or in brackets beside a pass.
// 3. "Do not merge", "no auto-merge", "cannot approve", "not a pass" and the like count anywhere, whatever follows them.
// 4. FIX FIRST and the like in any case, HOLD or WITHDRAWN in capitals, and a pass or review taken back count anywhere.
// A word in a code span or in quotes is only talked about, unless it starts the line or follows the label of a reviewer or a verdict.
const WHO = [...FAMILY.keys()].join('|');
// Up to so many other words before a label, and one joined to it as in "R1/verdict". A word splits in one way only, or a long "no-no-no-" would stall the run.
const after = most => `(?:\\w[\\w.'\\u2019/#-]*[^\\w.'\\u2019/#-]\\W*){0,${most}}?(?:\\w[\\w.'\\u2019/#-]*[.'\\u2019/#-])?`;
const NAMED = new RegExp(`^\\W*(?:${WHO}|verdict|status|decision)\\b`, 'i');
const OPENING = /^[^\w`"\u201c]*(?:`[^`]*`|"[^"]*"|\u201c[^\u201c\u201d]*\u201d)?/;
const QUOTED = '(?:(?<!`)(`+)(?!`).+?(?<!`)\\1(?!`)|"[^"]*"|\\u201c[^\\u201c\\u201d]*\\u201d)';
const ANY_QUOTE = new RegExp(QUOTED, 'g'), FREE_QUOTE = new RegExp('(?=[`"\\u201c])(?<![:|=]\\s*)' + QUOTED, 'g');
function unquoted(text, quotes = NAMED.test(text) ? FREE_QUOTE : ANY_QUOTE, quoted = () => true) {
  const own = OPENING.exec(text)[0].length;
  return (text.slice(0, own) + text.slice(own).replace(quotes, quote => quoted(quote) ? 'x' : quote)).replace(/`/g, '');
}
const BECOMES = '(?:\\s+(?:for|on|of|at|from)(?:\\s+[\\w.#]+){1,4}?)?(?:\\s*\\((?!\\W*(?:code )?pass\\b)[^)]*\\))?(?:\\s*(?:[:=|\\u2192]|->)+|\\s+[\\u2013\\u2014-]+\\s|(?:\\s+(?:is|was|now|remains|stays)\\b)+\\s*:?|\\s*$)';
const SAYS = new RegExp(`^\\W*(?:${after(4)}verdict` +
  `|(?:(?:my|the|this|our|final|overall|current|new|review|pr|merge|gate|code|blind|look|visual|r?\\d+|${WHO})\\W+)*(?:status|decision|recommendation))${BECOMES}`, 'i');
const PASSES = new RegExp(`^[^\\w~]*(?:(?:i|we|say|it|this|is|an?|the|now|all|both|checks?|ci|hosted|clean|plain|blind|technical|visual|look|code|review|r\\d+|${WHO})\\b[^\\w~]*)*` +
  '(?:pass(?:es|ed|ing)?|merge(?:d|able)?|approved?|lgtm|ok(?:ay)?|good|green|clean|clear(?:ed)?|accepted|success(?:ful)?|complete|done|ready|none|no (?:open |new )?(?:block|finding|issue|hold)\\w*)\\b' +
  '(?!.{0,80}\\b(?:but|unless|except|provided|once|if|until|pending|after|when|not|with changes)\\b)', 'i');
const BLOCKERS = /^\W*(?:\d+[.)]\W*)?(?:(?:P\d|R\d+|open|remaining|new|code|all)\W+)*block(?:er|ing)s?\b(?! \d)/i;
const NOTHING = /^\W*(?:(?:findings?|issues?|items?|all|both|now|are|is|left|found)\W+)*(?:none|nothing|no|0|zero|n\/?a|cleared|fixed|resolved|closed)\b/i;
const LEAD = '[^\\w~]*(?:(?:this|that|the|an?|my|our|it|i|we|so|then|and|but|is|are|am|was|has|have|been|be|now|still|currently|again|hereby|must|please|on|to|put|keep|final|overall|update|edit|correction|sorry' +
  `|code|blind|pass|review|verdict|decision|status|result|outcome|approval|comment|pr|pull|request|head|branch|merge|r?\\d+|[0-9a-f]{7,40}|chair|${WHO})\\b[^\\w~]*){0,12}?`;
// What may follow a stated "hold" or "blocked". A noun may not: "Superseded probe" and "Hold velocity" are names of things.
const ENDS = '(?=\\W*$|\\s*[.,;|:)!?]|\\s+(?:until|till|pending|because|since|while|please|for|on|by|at|in favou?r|again|yet|this|it|that|merge|merging|off|before|without|after|due|unless|if|when|once|as|given|from|now|here)\\b)';
const NOT = "(?:do not|don['\\u2019]?t|cannot|can not|can['\\u2019]?t|must not|should not|never|not|no)";
const STATED = new RegExp(`${LEAD}\\b((?:hold(?:ing)?|(?<!\\b(?:it|this|that|and|but) )held|block(?:ed)?|veto(?:ed)?|reject(?:ed)?|withdrawn|withdrawal|retracted|retraction|rescinded|revoked|superseded|void(?:ed)?|cancell?ed|invalid)${ENDS}` +
  '|(?:withdraw|retract|rescind|revoke|disregard|ignore)(?:ing)? (?:this|that|it|my|the|our)\\b' +
  `|${NOT} (?:(?:yet|be|ready|safe|to|an?|code|auto|ever)[ -]+)*(?:merg(?:e|ing|eable)|carry|pass|ready)${ENDS}` +
  `|${NOT.replace('|no)', ')')} (?:(?:yet|be|ready|safe|to|ever)[ -]+)*(?:land(?:ed|ing)?|approv(?:e|ed))\\b` +
  `|no longer (?:an? )?(?:code )?(?:valid|stands?|pass|approv|counts?|appl|current|good|safe|ready|clean|holds?)|needs? (?:work|(?:a |more |some |another )?(?:fix(?:es)?|changes|round))${ENDS})`, 'iy');
const DONT = "(?:(?:do|must|should|may|will) not|(?:do|must|should|ca|wo)n'?t|cannot|can not|never)(?:,[^,.;]{0,40},)?(?: (?:yet|ever|be|to|please|just|simply|you|we)){0,4}";
const FORBIDS = new RegExp(`\\b(${DONT} (?:(?:auto|admin|squash)[ -]*)?(?:merged?|approved?)|${DONT} land(?:ed)?(?=\\W*$|\\s*[.,;)]|\\s+(?:this|it|yet|until|before|without|on main|the (?:pr|branch|change))\\b)` +
  "|(?:no|disable|turn off|stop|cancel)(?: the| any)? auto[ -]?merg(?:e|ing)|(?:not|isn't|no longer)(?: yet)?(?: an?)?(?: (?:clean|full|valid|blind|code))* (?:pass|approval|approved))\\b", 'i');
const ORDERS = /\b(fix(?:es)?[\s-]+first|request(?:ing)? changes|changes requested|(?:approved?|pass|merge) with changes|code fail(?:ed)?|(?<!round |exactly )(?:[1-9]\d?|one|two|three|four|five|there(?: is| are|'s)(?: an?)?)(?: (?:open|new|more|remaining|code|p\d)){0,4} blockers?)\b/i;
const LOUD = /\b(HOLD(?! +(?:THE\b|(?:button|label|key|text|order|icon|caption|mission)s?\b))|HELD|BLOCKED|REJECTED|WITHDRAWN|SUPERSEDED|RETRACTED|RESCINDED|REVOKED|BLOCK(?:ER|ING)S?(?!\W*(?:(?:FINDINGS?|ISSUES?|ITEMS?)\W*)?(?:NONE|NO|NOTHING|0)\b)|(?:DO NOT|DON['\u2019]?T|CANNOT|NEVER|NOT)(?: \w+){0,2}[ -]+(?:MERGE|LAND|APPROVED?)|NO LONGER|NOT READY)\b/;
const MINE = `(?:(?:my|our|this)(?: [\\w.]+){0,4}?|(?:the|that|above|earlier|previous)(?: (?:code|blind|earlier|above|last|previous|old|full|final|technical|r\\d+|${WHO})){0,5}) (?:pass|verdict|review|approval|sign-?off)`;
const TAKEN = new RegExp(`\\b${MINE}\\b[^.;:]{0,60}?\\b(withdrawn|retracted|rescinded|revoked|superseded|void(?:ed)?|cancell?ed|invalid|no longer (?:an? )?(?:code )?(?:valid|stands?|pass|counts?|appl|good|holds?)|premature|(?:was|is) wrong|a mistake|in error|on hold|blocked)` +
  `|\\b(withdr[ae]w|retract|rescind|revoke|disregard|ignore|cancel|void|take back)(?:s|ing|ed)? ${MINE}\\b|\\b(take) ${MINE} back\\b`, 'i');
// "This supersedes my earlier FIX FIRST" and "the R1 FIX FIRST is fixed" speak of a hold that is over.
const OLD_HOLD = /\b(?:no|zero|(?:my|the|earlier|prior|previous|old|last|both|all|R ?\d+)(?: \w+)?) (?:fix(?:es)?[ -]first|request changes|changes requested)\b|\bblockers?\b/i;
const SETTLED = /\b(?:supersedes|replaces|clear(?:s|ed)|lift(?:s|ed)|fixed|resolved|closed|addressed|settled|gone|done|(?:no|zero) (?:\w+ )?fix first)\b/i;
const STILL = /\b(?:not|never|\w+n['\u2019]t|still|until|unless|remains?|stands?|but|open|partly|must|should|needs?|will|once|when|after|if)\b/i;
const isOver = said => OLD_HOLD.test(said) && SETTLED.test(said) && !STILL.test(said);
function statedHold(text) {
  for (const start of starts(text)) { const word = from(STATED, text, start)?.[1]; if (word) return word; }
  if (/\b(?:PASS|MERGE|APPROVED?|verdict)\b/.test(text)) {
    for (const [, aside] of text.matchAll(/\(([^(),]{1,80})\)/g)) { const word = from(STATED, aside, 0)?.[1]; if (word) return word; }
  }
  for (const said of text.split(/(?<=[.;!?])\s/)) {
    const word = isOver(said) ? null : ORDERS.exec(said)?.[1] || TAKEN.exec(said)?.slice(1).find(Boolean);
    if (word) return word;
  }
  // "Vetoes (VETO, Do not merge, Never merge) hold" lists such words. It orders nothing.
  const orders = text.replace(/(?<=\b(?:vetoes|holds|words|wordings|phrases|lines|forms|labels) )\([^()]*\)/gi, list => list.split(FORBIDS).length > 3 ? '' : list);
  return FORBIDS.exec(orders)?.[1] || LOUD.exec(orders)?.[1];
}
function heldBy(seen) {
  const { lines, paragraphs } = seen, said = lines.map(line => unquoted(line)), plain = lines.map(line => line.replace(/`/g, ''));
  const word = [...said, ...paragraphs.map(text => unquoted(text))].reduce((found, text) => found || statedHold(text), null);
  if (word) return word.toUpperCase();
  // What follows a label: the rest of its line and a line that carries it on, or else the next line. Null when the line has no such label.
  const value = (label, i) => {
    const found = label.test(said[i]) ? label.exec(plain[i])?.[0] : undefined;
    return found === undefined ? null : /\w/.test(plain[i].slice(found.length)) ? carried(seen, plain, i).slice(found.length) : carried(seen, plain, i + 1);
  };
  let unclear = null;
  for (const i of lines.keys()) {
    const verdict = value(SAYS, i), blockers = value(BLOCKERS, i);
    if (verdict !== null && !PASSES.test(verdict)) return 'UNCLEAR VERDICT';
    if (blockers !== null && !NOTHING.test(blockers) && !(SETTLED.test(said[i]) && !STILL.test(said[i]))) unclear ||= 'BLOCKERS';
  }
  return unclear;
}

// Whether a comment pins another commit. Every commit in the value of a label like "Head:" or "Commit reviewed:" is a pin, on any line
// and on the lines that carry it on, and so are "PASS at <sha>" and each vs-verdict tag. Only a base is none: "origin/main <sha>",
// "Base: <sha>", "merge base <sha>", "delta from <sha>" and the left side of a range.
const PIN_WORD = '(?:head|commit|commits reviewed|sha|tip|pin(?:ned)?|reviewed|revision)';
const PIN_SMALL = `(?:${PIN_WORD}|review|under|is|was|at|on|now|moved|to|for|of|this|the|pr|hash|id|current|exact|full|live|latest|r\\d+)`, PIN_MORE = `(?:${PIN_SMALL}\\b\\W*){0,8}`;
const PIN_START = new RegExp(`${after(3)}${PIN_WORD}\\b\\W*${PIN_MORE}`, 'iy'), PIN_COLON = new RegExp(`\\b${PIN_WORD}\\b(?:[^\\w:=]+${PIN_SMALL}\\b){0,8}(?:[^\\w:=(]*\\([^()]{0,60}\\))?[^\\w:=]*[:=]`, 'i');
const PINNED = /\b(?:head|commit|sha|tip|at)\b\W*(?:(?:sha|is|was|at|now|moved|to)\b\W*){0,6}([0-9a-f]{7,40})\b/gi;
const PASSED_AT = new RegExp(`\\b(?:(?:pass(?:ed)?|verdict|approved?|merge|review(?:ed)?)\\b[^.;]{0,40}?\\b(?:at|on|for)|pass(?:ed)?|verdict|approved?)\\b\\W*` +
  '(?:(?:the|exact|pr|pinned|reviewed|head|commit|sha)\\b\\W*){0,6}([0-9a-f]{40})\\b(?!\\.{2,3}[0-9a-f]{7})', 'gi');
const HASH = /\b(?=[a-f]*\d)(?!(?<=\b(?:runs?|jobs?|checks?|green|passed|comment)\W{0,3})\d{10,12}\b)[0-9a-f]{7,40}\b(?!\.{2,3}[0-9a-f]{7})/gi; // "green (51731106186)" is a run
const REFERENCE = new RegExp("\\b(?:(?:[Mm]erge[ -]?)?[Bb]ase(?: (?:[Hh]ead|[Cc]ommit|SHA|sha|tip))?|(?:origin\\/)?[Mm]ain(?:['\\u2019]s)?(?: (?:head|commit|sha|SHA|tip))?|[Dd]elta (?:from|since)(?: R\\d+)?)\\b" +
  '(?:(?![.,;!?]\\s)\\W)*(?:(?:is|was|at|now)\\b(?:(?![.,;!?]\\s)\\W)*)?[0-9a-fA-F]{7,40}\\b', 'g');
function otherPin(header, seen, body, sha) {
  const { lines, paragraphs } = seen;
  // "`Head: 123456789`" within a sentence is an example. A line of its own is a pin, and so is "Head: `<sha>`".
  const plain = lines.map(line => unquoted(line, FREE_QUOTE, quote => PIN_COLON.test(quote))), bare = text => text.replace(REFERENCE, ' ');
  const found = [...bare(header.replace(/`/g, '')).matchAll(PINNED)].map(pin => pin[1]);
  const label = (text, i) => { // where its value starts. The first line of a comment may name the code beside the head of a look
    const colon = PIN_COLON.exec(text), first = colon ? colon.index + colon[0].length : Infinity;
    for (const start of i ? starts(text) : []) { const pin = from(PIN_START, text, start)?.[0]; if (pin) return Math.min(first, start + pin.length); }
    return first;
  };
  for (const [i, line] of plain.entries()) {
    const own = bare(line), value = label(own, i);
    if (value === Infinity) continue;
    // A value with no commit in it yet goes on to the next lines of its paragraph, however they start.
    const pins = text => bare(text).slice(label(bare(text), i)).match(HASH) || [];
    let text = /\w/.test(own.slice(value)) ? carried(seen, plain, i) : line + ' ' + carried(seen, plain, i + 1);
    for (let k = i; k < i + 4 && seen.joined[k] && !pins(text).length; k++) text = plain.slice(i, k + 2).join(' ');
    found.push(...pins(text));
  }
  for (const text of [...plain, ...paragraphs]) for (const pass of bare(text).matchAll(PASSED_AT)) found.push(pass[1]);
  const shown = unbroken(body).replace(HIDDEN, (all, fence) => fence ? '' : all); // a tag in a code block is an example
  for (const tag of shown.matchAll(/\bvs-verdict\b(?:(?!\bat=|\bvs-verdict\b)[^>\n])*\bat=([\w-]+)/gi)) found.push(tag[1]);
  return found.some(id => id && !sha.startsWith(id.toLowerCase()));
}

// What one comment or formal review says about this head: its holds [{ reason, who, kind }], and its pass { who, settles } or null.
// "settles" is 'code' or 'look' for findings of that kind by the same named reviewer, because reviews are blind. It is 'all' only
// for a formal approval and for the Board's MERGE or APPROVE (RULEBOOK 2.2). A hold with no name needs one of those too.
const VERDICT = /(?:^|:\s*)(MERGE|APPROVE|CODE PASS|PASS|BLOCKING|REQUEST CHANGES|FIX FIRST)\b(?! WITH CHANGES)(.*)/i;
const HOLD_WORD = /\b(?:FIX FIRST|REQUEST CHANGES|WITHDR\w+|RETRACT\w*|REVOK\w*|RESCIND\w*)\b/i;
// "Neon look r3 (delta): ..." is a look. "Neon look at battle.gd, blind review R1: ..." is not, so it needs a CODE PASS.
const LOOK = /^\w+(?:['\u2019]s)?(?: \d[\d.]*)? \(?(?:(?:blind|visual|delta|follow-up) )*look(?: review)?(?: r?\d+)?\)?(?: \([^)]*\))?(?: (?:at|on) [0-9a-f]{7,40})? ?:(?!.*\bCODE PASS\b)/i;
// Nothing may follow the Board's MERGE but the commit and the name: "MERGE once Codex passes" is not a MERGE.
const NOTHING_MORE = /^\W*(?:(?:at|on|head|commit|sha|board|[0-9a-f]{7,40})\b\W*)*$/i;
function readPost({ user, body: raw, state }, sha, formal) {
  const ours = BOARD_USERS.includes(user), approved = state === 'APPROVED';
  const body = unbroken(raw), seen = visible(body), header = reviewHeader(body, seen.lines), tag = verdictTag(body, sha), who = signer(header, tag);
  // The verdict reader sees one comment at a time. It keeps each signer's newest verdict, so its answers add up to its own result.
  const ask = at => ours && reader.read ? [...reader.read([{ user: { login: BOARD_USERS[0] }, body: raw }], at)] : [];
  const told = ask(sha), clean = ([, says]) => says === 'CODE PASS', unclear = ([, says]) => says.startsWith('UNCLEAR');
  const firm = said => !clean(said) && !unclear(said), pin = /\b[0-9a-f]{8,40}\b/i.exec(header)?.[0].toLowerCase();
  const reads = formal || (REVIEW_OPENER.test(header) && Boolean(pin && sha.startsWith(pin)));
  const [, says, rest] = (reads && VERDICT.exec(header)) || [], verdict = says?.toUpperCase();
  const word = (reads && !approved && (verdict === 'BLOCKING' ? verdict : HOLD_WORD.exec(header)?.[0].toUpperCase()))
    || (ours && (reads || told.length || tag?.onHead) ? heldBy(seen) : null);

  const holds = [], hold = (reason, by, kind) => holds.push({ reason, who: by, kind });
  if (state === 'CHANGES_REQUESTED') hold('REQUEST CHANGES', null, 'code');
  else if (/^Artoo\b/i.test(header) && (reads || told.some(firm))) hold('Artoo', null, 'code');
  else if (word && LOOK.test(header)) hold(word, who, 'look');
  else if (told.some(firm)) for (const [by, reason] of told.filter(firm)) hold(reason, by, 'code');
  else if (word) hold(word, who, 'code');
  if (tag?.holds && !holds.some(h => h.who === tag.who)) hold(tag.verdict, tag.who, 'code');

  let pass = null;
  if (approved) pass = { who, settles: 'all' };
  else if (['MERGE', 'APPROVE'].includes(verdict)) pass = who !== 'board' ? { who, settles: null } : NOTHING_MORE.test(rest) ? { who, settles: 'all' } : null;
  else if (verdict === 'PASS') pass = { who, settles: 'look' };
  else if (user === BOARD_USERS[0] && told.length === 1 && clean(told[0]) && told[0][0] === who) pass = { who, settles: 'code' };
  // A hold beats a pass in the same comment, also a hold that names no commit. The text and the tag must agree on everything.
  if (holds.length || !ours || (!approved && (!reader.read || ask().some(firm))) || otherPin(header, seen, body, sha)) pass = null;
  if (pass && tag && (!tag.onHead || tag.who !== pass.who || (verdict && verdict !== tag.verdict))) pass = null;
  // A verdict the reader cannot read holds as well, unless it is one of the sweep's own passes.
  if (!pass) for (const [by, reason] of told.filter(unclear)) hold(reason, by, 'code');
  return { holds, pass };
}

function headStatus(sha, reviews, comments, look) {
  if (!sha) return { reviewed: false, fix: null };
  const posts = [];
  for (const r of reviews) {
    if (r.commit_id === sha && !BOTS.test(r.user || '') && r.state !== 'DISMISSED') posts.push({ at: r.submitted_at, ...readPost(r, sha, true) });
  }
  for (const c of comments) {
    if (!BOTS.test(c.user || '')) posts.push({ at: c.created_at, ...readPost({ user: c.user, body: c.body }, sha, false) });
  }
  if (look && look.pin && sha.startsWith(look.pin)) {
    const passed = look.verdict === 'PASS';
    posts.push({ at: look.at, look, pass: passed ? { who: 'neon', settles: 'look' } : null,
      holds: passed ? [] : [{ reason: look.verdict, who: 'neon', kind: 'look' }] });
  }
  posts.sort((a, b) => Date.parse(a.at) - Date.parse(b.at));
  let open = [], reviewed = false; // open findings, newest last
  for (const { at, look: record, holds, pass } of posts) {
    if (pass) reviewed = true;
    if (pass?.settles === 'all') open = [];
    else if (pass?.who) open = open.filter(fix => fix.who !== pass.who || fix.kind !== pass.settles);
    open.push(...holds.map(hold => ({ ...hold, at, look: record })));
  }
  // A finding says more than a verdict nobody can read, so it is the one to show.
  const { reason, at, look: record } = open.findLast(fix => !fix.reason.startsWith('UNCLEAR')) || open.at(-1) || {};
  const fix = reason ? { reason, at, look: record } : null;
  return { reviewed: reviewed && !fix, fix };
}
function headReviewed(sha, reviews, comments) {
  return headStatus(sha, reviews, comments).reviewed;
}

// Legacy Board holds (e.g. PR 3381) predate the Hold: field. Never accept a hold from an outside account.
function boardHold(comments) {
  const last = comments.filter(c => BOARD_USERS.includes(c.user) &&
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
  // Issue 3927: a hold can name an issue closed weeks ago, outside the seven-day closed list. Read those one by one
  // (REST, bounded) so the hold shows merged or closed unmerged, not "not found".
  const known = new Set([...base.pulls, ...base.issues, ...openIssues].map(x => x.number));
  const wanted = new Set();
  for (const i of openIssues) {
    const section = currentSection(i.body);
    const refs = (i.labels || []).includes('blocked') ? holdRefs(i.body, section).refs : holdDeps(section) || [];
    for (const n of refs) {
      if (!known.has(n)) wanted.add(n);
      // A closed-unmerged PR prerequisite: read the issues it names, to tell superseded from failed.
      const pr = base.pulls.find(p => p.number === n);
      if (pr && pr.state === 'closed' && !pr.merged_at) for (const k of prIssues(pr)) if (!known.has(k)) wanted.add(k);
    }
  }
  const issues = [...base.issues];
  for (const n of [...wanted].slice(0, 60)) {
    try {
      const x = JSON.parse(request(['api', `repos/${repo}/issues/${n}`, '--jq',
        '{number, state, state_reason, closed_at, pull_request: (.pull_request != null)}']));
      if (x && x.number === n && !x.pull_request) issues.push(x);
    } catch { /* missing or unreadable: the hold lists it as not found */ }
  }
  // Board notes on held issues (the seven-day comment feed), so a hold the Board already reread is not flagged again.
  const heldIssues = new Set(openIssues.filter(i => (i.labels || []).includes('blocked') || holdDeps(currentSection(i.body))).map(i => i.number));
  const issueComments = (base.comments || []).filter(c => heldIssues.has(Number(c.issue)));
  return { openIssues, issues, pulls: base.pulls, reviews, comments, issueComments };
}

module.exports = { headReviewed, analyzeWaiting, reportWaiting, fetchWaiting, holdDeps, holdRefs, runStart, deliversRun,
  currentSection, verdictOf, prIssues, FLAG_HOURS };
