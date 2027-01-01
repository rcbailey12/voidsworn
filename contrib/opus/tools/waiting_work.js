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
const { dateNear } = require('../../../tools/ci/date_near');

function loadVerdicts() {
  try {
    return require('../../../tools/pc/review_verdict.js');
  } catch (cause) {
    throw new Error('Cannot load tools/pc/review_verdict.js. Restore the parser and its dependencies in the stale_work.yml sparse checkout before running the sweep.', { cause });
  }
}
const { timeline, verdictsAt, looseAt, round4ChairGate, opening, advisoryNote } = loadVerdicts();

const HOUR = 3600e3;
const FLAG_HOURS = 2;
const JOB_LABELS = ['codex', 'opus', 'muse', 'neon', 'deepseek', 'sonnet'];
const QUIET_LABELS = ['running', 'ryan', 'blocked'];
const BOARD_USERS = ['rcbailey12', 'rcbailey12fortnite-stack'];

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

// Neon review files have a dedicated Verdict: field. Ryan's bar can have individual PASS rows in a failed look.
function verdictLine(text) {
  return (text || '').split('\n').map(l => l.replace(/[*_`]/g, '').trim())
    .find(l => /^(?:#+\s*|[-+]\s*)?(?:overall )?verdict\s*:/i.test(l)) || '';
}
function verdictOf(text) {
  const value = verdictLine(text).split(':')[1]?.trim().toUpperCase() || '';
  const words = value.split(/\W+/);
  if (words[0] === 'PASS') return 'PASS';
  if (words[0] === 'BLOCKING' || ['FIX FIRST', 'REQUEST CHANGES'].includes(words.slice(0, 2).join(' '))) return 'FIX FIRST';
  return 'see file';
}

// data: { openIssues: [{number, title, labels, body, created_at, updated_at}],
//         issues: closed issues [{number, state:'closed', state_reason, closed_at}],
//         pulls: [{number, state, merged_at, updated_at, created_at, head, head_sha, title, body, checks,
//                  mergeable_state, head_date, head_reviews, draft}], comments: [{issue, user, created_at, updated_at, body}],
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
  const out = { idle: [], lifted: [], held: [], holds: [], heldPrs: [], neon: [], needsFix: [], unreviewed: [], noChecks: [], conflict: [] };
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
    const status = headStatus(p.head_sha, p.head_reviews || [], commentsFor(p), looks.get(p.number), [p.number, ...prIssues(p)]);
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

// REST snapshots store login strings. Give the parser GitHub's shape and all original dates and bodies.
const githubPost = post => typeof post.user === 'string' ? { ...post, user: { login: post.user } } : post;
const posted = post => post.created_at ?? post.submitted_at;
const changed = post => Date.parse(post.updated_at) > Date.parse(posted(post)) ? post.updated_at : posted(post);

// Issue 4736: a comment with a valid machine tag is read by review_verdict.js alone, never by the older words below.
const tagsOf = post => { const { said, alone } = opening(post.body); return alone ? said : null; };

// Legacy job parking commands (PR 3381) predate the issue's Hold: field. They park the whole job.
function parking(post) {
  const line = (post.body || '').split(/[\r\n]/, 1)[0].replaceAll('**', '').trim().toUpperCase();
  if (!BOARD_USERS.includes(githubPost(post).user?.login) || tagsOf(post)) return null;
  if (['BOARD UNHOLD', 'BOARD HOLD LIFTED', 'BOARD HOLD RELEASED'].includes(line.replace(/\.$/, ''))) return false;
  return line === 'BOARD HOLD' || line.startsWith('BOARD HOLD (') || line.startsWith('BOARD HOLD:') ? true : null;
}
function boardHold(comments) {
  const commands = comments.map(c => {
    const hold = parking(c);
    return { hold, at: Date.parse(hold ? changed(c) : posted(c)) };
  }).filter(c => c.hold !== null);
  return commands.sort((a, b) => a.at - b.at || a.hold - b.hold).at(-1)?.hold;
}

// Administrative and look records are separate from code reviews. Only these old report formats use short pins.
function legacyRecord(post, sha) {
  const text = (post.body || '').trim(), tags = tagsOf(post);
  if (tags) return tags.some(({ verdict, sha: at }) => verdict === 'PASS' && at === sha) ? 'look' : null;
  const command = /^Board (?:review|verdict) at ([a-f0-9]{8,40}): (?:MERGE|APPROVE)$/i.exec(text);
  if (command) return sha?.startsWith(command[1].toLowerCase()) ? 'approval' : 'old';
  const visual = /^Neon review\r?\nHead: ([a-f0-9]{8,40})\r?\nVerdict: PASS$/i.exec(text);
  if (visual && sha?.startsWith(visual[1].toLowerCase())) return 'look';
  // An Artoo note that says it is no merge gate, or non-blocking, is no finding to fix. A real stop in it is still heard as code words.
  if (/^Artoo\b.{0,30}?\breview\b/i.test(text.replace(/^[*]+/, '')) && !advisoryNote(text.split(/[\r\n]/, 1)[0])) {
    const pin = /\b[a-f0-9]{8,40}\b/i.exec(text.split(/[\r\n]/, 1)[0])?.[0];
    if (pin && sha?.startsWith(pin.toLowerCase())) return 'Artoo';
  }
  const first = text.split(/[\r\n]/, 1)[0];
  if (sha && ['Board', 'Neon', 'Codex'].some(name => first === name + ' (review): PASS at ' + sha)) return 'look';
  if (sha && ['MERGE', 'APPROVE'].some(word => first === 'Board (review): ' + word + ' at ' + sha)) return 'order';
  return null;
}

function headStatus(sha, reviews, comments, look, own = []) {
  const posts = timeline(comments.map(githubPost), reviews.map(githubPost));
  const events = [], code = [];
  for (const post of posts) {
    const record = legacyRecord(post, sha);
    if (post.state && sha && post.commit_id === sha) {
      if (post.state === 'CHANGES_REQUESTED') events.push({ at: posted(post), reason: 'REQUEST CHANGES' });
      // On the account's own PR the merge order is a review that only comments (issue 4736).
      if (post.state === 'APPROVED' || (post.state === 'COMMENTED' && record === 'order')) events.push({ at: posted(post), approval: true });
    }
    if (!post.state && record === 'Artoo') events.push({ at: changed(post), reason: record });
    if (!post.state && ['approval', 'order', 'look'].includes(record)) events.push({ at: posted(post), approval: record !== 'look' });
    if (record === 'approval' || record === 'old') continue;
    if (parking(post) === null) code.push(post);
    else {
      // The first line parks a job. Any separate findings below it still count.
      const body = post.body.split(/\r\n?|\n/).slice(1).join('\n');
      if (body) code.push({ ...post, body: 'Job note.\n' + body });
    }
  }
  if (look?.pin && sha?.startsWith(look.pin)) events.push({ at: look.at, reason: look.verdict === 'PASS' ? null : look.verdict, look });
  events.sort((a, b) => Date.parse(a.at) - Date.parse(b.at) || Boolean(a.reason) - Boolean(b.reason));
  let fix = null, lookFix = null, reviewed = false;
  for (const e of events) {
    if (e.reason && e.look) lookFix = e;
    else if (e.reason) fix = e;
    else {
      if (e.approval) fix = null;
      lookFix = null;
      reviewed = true;
    }
  }

  // Explicit Chair holds outlast the head that was held. Look across commits only to date that stop.
  if (round4ChairGate(posts, [], sha).held) {
    const last = newestEdits(code).find(post => [...verdictsAt([post], undefined, own).values()].some(word => word !== 'CODE PASS'));
    return { reviewed: false, fix: { reason: 'Chair Hold', at: last && changed(last) } };
  }
  const status = codeStatus(code, sha, own);
  fix ??= status.fix ?? lookFix;
  return { reviewed: !fix && (reviewed || status.reviewed), fix };
}

const newestEdits = posts => [...posts].sort((a, b) => Date.parse(changed(b)) - Date.parse(changed(a)));
function codeStatus(posts, sha, own) {
  // Read the full timeline in both scopes. Only loose holds follow a push (REVIEW_PROTOCOL section 5).
  const atHead = rows => sha ? verdictsAt(rows, sha, own) : new Map();
  const loose = rows => looseAt(rows, sha ? [sha] : [], own);
  const head = atHead(posts), wide = loose(posts);
  const stops = ([, word]) => word !== 'CODE PASS';
  const held = [...head, ...wide].find(stops);
  if (!held) return { reviewed: [...head.values()].includes('CODE PASS') };

  // Date the standing finding in its own scope, so an old head's edit cannot reset its age.
  const match = (words, standing) => [...words].find(([who, word]) => word !== 'CODE PASS' && standing.get(who) === word);
  for (const post of newestEdits(posts)) {
    const hold = match(atHead([post]), head) || match(loose([post]), wide);
    if (hold) return { fix: { reason: hold[1], at: changed(post) } };
  }
  return { fix: { reason: held[1] } };
}
function headReviewed(sha, reviews, comments) {
  return !boardHold(comments) && headStatus(sha, reviews, comments).reviewed;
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
        '.[] | {user: .user.login, created_at, updated_at, body}'])).map(c => ({ ...c, issue: p.number })));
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
