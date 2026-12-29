'use strict';
// R594 (issue 4361): the machine gate to run before two blind reviewers are sent to a PR. It writes nothing on GitHub.
//   node tools/ci/pr_preflight.js --pr 4362 [--issue 4361] [--sha <expected head>] [--json] [--friction-file PATH]
// Exit 0 when every row passes. Exit 1 when any row fails or could not be read, so do not dispatch reviewers.
// DISPATCH_SEATS names who looks next (R597): from round 2 only the seats that block, until they clear.
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const { parseArgs } = require('node:util');
const { bodyProblems, redirects } = require('./pre_push_lint');
const { MAX_SOURCE, classifyDiff, readDiff } = require('./review_tier');

const ROOT = path.resolve(__dirname, '../..');
const REPO = 'rcbailey12/voidsworn';
const SHA = /^[0-9a-f]{40}$/;

function command(name, args, options = {}) {
  const r = spawnSync(name, args, { encoding: 'utf8', timeout: 120000, maxBuffer: 1 << 28, windowsHide: true, ...options });
  if (r.error) throw r.error;
  return r;
}
function cleanEnv(extra = {}) {
  const env = { ...process.env, ...extra };
  for (const key of redirects) delete env[key];
  return env;
}

// The state of "All checks" on one exact commit: green, red, pending or none. Only the newest checks.yml run counts. All checks
// needs every job, so one job that failed makes a run red while the others still work.
function hostedChecks(api, sha, branch) {
  const runs = api(`repos/${REPO}/actions/workflows/checks.yml/runs?head_sha=${sha}&branch=${encodeURIComponent(branch)}&per_page=1`);
  const latest = runs.workflow_runs?.[0];
  if (latest?.head_sha !== sha) return 'none';
  if (latest.status === 'completed' && latest.conclusion !== 'success') return 'red';
  const done = api(`repos/${REPO}/actions/runs/${latest.id}/attempts/${latest.run_attempt}/jobs?per_page=100`, ['--paginate', '--slurp'])
    .flatMap(page => page.jobs).filter(job => job.head_sha === sha && job.status === 'completed');
  if (latest.status !== 'completed') return done.some(job => !['success', 'skipped'].includes(job.conclusion)) ? 'red' : 'pending';
  return done.some(job => job.name === 'All checks' && job.conclusion === 'success') ? 'green' : 'red';
}

// The paths an issue's "Deliver to" line grants. Words around them grant nothing.
function deliverTo(body) {
  const text = String(body || '').replace(/\r\n?/g, '\n');
  const current = text.split(/^## THIS IS THE JOB NOW.*$/m)[1]?.split(/^## /m)[0] || '';
  const find = part => /^[ \t>*_-]*Deliver to[*_]*:[*_]*[ \t]*(\S.*)$/im.exec(part)?.[1];
  const line = find(current) || find(text);
  if (!line) throw new Error('The issue has no "Deliver to:" line');
  if (/\b(?:not|except|excluding|never|without)\b/i.test(line)) throw new Error('"Deliver to" names an exception. List only the allowed paths: ' + line);
  const paths = line.split(/[\s,;()`]+/).map(token => token.replace(/^['"]+|['".:]+$/g, ''))
    .filter(token => /^[\w.*<>@+-]+(?:\/[\w.*<>@+-]+)*\/?$/.test(token) && !token.split('/').includes('..') &&
      (token.includes('/') || /^(?:[A-Z][\w-]*\.md|\.\w+|[\w-]+\.(?:js|json|bat|yml|toml|py))$/.test(token)) &&
      // "**/x" or "*" would allow the whole repo.
      /^[\w.@+-]+$/.test(token.split('/')[0]));
  if (!paths.length) throw new Error('"Deliver to" names no repo path: ' + line);
  return paths;
}

function inScope(file, allowed) {
  return allowed.some(rule => {
    const bare = rule.replace(/\/$/, '');
    if (file === bare || file.startsWith(bare + '/')) return true;
    if (!/[*<]/.test(bare)) return false;
    const regex = bare.split(/(\*\*|\*|<[^>]*>)/).map(part => part === '**' ? '.*' : part === '*' || /^<.*>$/.test(part) ? '[^/]*'
      : part.replace(/[.+?^${}()|[\]\\]/g, '\\$&')).join('');
    return new RegExp(`^${regex}(?:/|$)`).test(file);
  });
}

function preflight({ pr, issue, sha: expected }, { cwd = ROOT, gh, lint } = {}) {
  if (!/^[1-9]\d*$/.test(String(pr)) || (issue !== undefined && !/^[1-9]\d*$/.test(String(issue))) ||
      (expected !== undefined && !SHA.test(expected))) throw new Error('Expected --pr N, an optional --issue N and an optional full --sha');
  const env = cleanEnv();
  const git = (args, codes = [0]) => {
    const r = command('git', args, { cwd, env });
    if (!codes.includes(r.status)) {
      const hint = /unrelated histories/.test(r.stderr) ? ' (in a shallow clone, run git fetch --unshallow first)' : '';
      throw new Error(`git ${args[0]} failed: ${r.stderr.trim() || 'exit ' + r.status}${hint}`);
    }
    return { text: r.stdout, code: r.status };
  };
  gh ??= args => {
    const r = command('gh', args, { timeout: 30000 });
    if (r.status !== 0) throw new Error(r.stderr.trim() || `gh exited ${r.status}`);
    return r.stdout;
  };
  lint ??= (base, body) => {
    const r = command(process.execPath, [path.join(__dirname, 'pre_push_lint.js'), '--base', base, '--json'], { cwd, env: cleanEnv({ PR_BODY: body }) });
    const { ok, findings } = JSON.parse(r.stdout);
    return ok && r.status === 0 ? '' : findings.filter(f => f.severity === 'error').map(f => `${f.rule} ${f.file || ''} ${f.message}`).join('; ') || 'failed';
  };
  const api = (route, flags = []) => JSON.parse(gh(['api', '--hostname', 'github.com', route, ...flags]));
  const rows = [];
  // A row that throws is a failed row. Rows after it still run, so one pass shows every problem.
  const row = (name, test) => {
    try { rows.push({ name, ok: true, detail: test() }); return true; }
    catch (error) { rows.push({ name, ok: false, detail: error.message }); return false; }
  };
  const need = (ok, message) => { if (!ok) throw new Error(message); };

  let info, head = '', base = '', files, linted = false;
  row('pull request', () => {
    info = api(`repos/${REPO}/pulls/${pr}`);
    need(info.state === 'open', `PR ${pr} is ${info.state}`);
    need(info.head?.repo?.full_name === REPO, 'The branch is not in this repo');
    need(SHA.test(info.head.sha), 'GitHub gave no head commit');
    return `${info.head.ref} into ${info.base.ref}`;
  });
  let dispatch;
  const result = () => ({ ok: rows.every(r => r.ok), pr: Number(pr), sha: info?.head?.sha || '', base, rows, ...dispatch && { dispatch } });
  if (!rows[0].ok) return result();

  // Where the two branches stand on GitHub right now, as [head, base].
  const tips = () => {
    const names = [info.head.ref, info.base.ref].map(name => 'refs/heads/' + name);
    const refs = new Map(git(['ls-remote', 'origin', ...names]).text.split('\n').filter(Boolean).map(line => line.split('\t').reverse()));
    return names.map(name => refs.get(name) || '');
  };
  row('head commit', () => {
    [head, base] = tips();
    need(head === info.head.sha, `The branch is at ${head || 'nothing'}, the PR says ${info.head.sha}`);
    need(!expected || head === expected, `Expected ${expected}, the head is ${head}`);
    need(base, 'The base branch was not found');
    return head;
  });
  row('merges cleanly', () => {
    need(head && base, 'No verified head and base');
    const have = sha => git(['cat-file', '-e', sha + '^{commit}'], [0, 1, 128]).code === 0;
    if (![head, base].every(have)) git(['fetch', '-q', '--no-tags', 'origin', 'refs/heads/' + info.head.ref, 'refs/heads/' + info.base.ref]);
    need([head, base].every(have), 'The head or base commit moved during this check. Run it again');
    const { text, code } = git(['merge-tree', '--write-tree', '--name-only', '--no-messages', base, head], [0, 1]);
    need(code === 0, 'Conflicts with ' + info.base.ref + ' in ' + text.trim().split('\n').slice(1).join(', '));
    return `onto ${info.base.ref} at ${base}`;
  });
  row('source size', () => {
    need(head && base, 'No verified head and base');
    const { added_source_lines: added, error } = classifyDiff(readDiff({ base, head, cwd }).files);
    need(!error && Number.isInteger(added), `The added source lines could not be counted: ${error}`);
    if (added <= MAX_SOURCE) return `${added} added source lines, and the cap is ${MAX_SOURCE}`;
    const comments = api(`repos/${REPO}/issues/${pr}/comments?per_page=100`, ['--paginate', '--slurp']).flat();
    need(require('../pc/review_verdict').chairAllowsSize(comments, head), `${added} added source lines, over the ${MAX_SOURCE} line cap (R603). Split the PR. ` +
      `Or the Board Chair allows this one commit with a PR comment that ends in <!-- vs-chair action=allow_size at=${head} -->`);
    return `${added} added source lines, over the ${MAX_SOURCE} line cap, and the Board Chair allows this commit`;
  });
  const checkBody = body => {
    const problems = bodyProblems(body);
    need(!problems.length, problems.map(p => `line ${p.line}: ${p.message}`).join('; '));
  };
  row('PR body', () => {
    checkBody(info.body);
    return 'marker on line 1, no em or en dashes, no closing words';
  });
  row('scope', () => {
    const number = issue ?? /\/issue-(\d+)(?:-[A-Za-z][^/]*)?$/.exec(info.head.ref)?.[1];
    need(number, 'The branch name has no issue number. Pass --issue N');
    const allowed = deliverTo(api(`repos/${REPO}/issues/${number}`).body);
    need(head && base, 'No verified head and base');
    const from = git(['merge-base', base, head]).text.trim();
    files = git(['diff', '--name-only', '--no-renames', '-z', from, head, '--']).text.split('\0').filter(Boolean);
    need(files.length, 'The PR changes no files');
    const outside = files.filter(file => !inScope(file, allowed));
    need(!outside.length, `Outside issue ${number} "Deliver to": ${outside.join(', ')}`);
    return `${files.length} file(s) inside issue ${number} "Deliver to"`;
  });
  const chairGate = () => {
    // Loaded here because review_verdict.js loads this file.
    const { round4ChairGate, dispatchSeats, CHAIR_ROUND } = require('../pc/review_verdict');
    const all = route => api(`repos/${REPO}/${route}?per_page=100`, ['--paginate', '--slurp']).flat();
    const comments = all(`issues/${pr}/comments`), reviews = all(`pulls/${pr}/reviews`), { round, held, failing, asks } = round4ChairGate(comments, reviews, info.head.sha);
    dispatch = dispatchSeats({ comments, reviews, sha: info.head.sha, ref: info.head.ref, pr });
    // The commit it stopped at, because a clear that names that one still counts after the next push.
    const clear = `<!-- vs-chair action=clear round=${asks.round} at=${asks.sha ?? info.head.sha} -->`;
    need(!failing, `R${CHAIR_ROUND} SPLIT-FIRST CHAIR GATE (R597): PR has reached round ${round} with FIX FIRST; Board Chair must split the PR, or enforce one root-cause invariant + fuzzer, before continuing. ` +
      `${held ? 'The Chair also holds it with a vs-chair tag. ' : ''}To clear it, the Chair posts a new PR comment: "Chair Gate: cleared" alone on line 1, the split or the invariant and fuzzer below it, and last ${clear}`);
    need(!held, `CHAIR HOLD (R597): the Board Chair holds this PR. The Chair lifts it with a new PR comment: "Chair Gate: cleared" alone on line 1, the reason below it, and last ${clear}`);
    return round < CHAIR_ROUND ? `${round} round(s) ended in FIX FIRST` : `round ${round} ended in FIX FIRST, and the Board Chair has ruled since`;
  };
  row('review rounds', chairGate);
  row('checks', () => {
    need(head, 'No verified head');
    const state = hostedChecks(api, head, info.head.ref);
    if (state === 'green') return 'All checks green at the head';
    need(state !== 'red', 'All checks failed or was cancelled at the head');
    need(git(['rev-parse', 'HEAD']).text.trim() === head, `All checks is ${state}. Check out ${head} to use the local lint instead`);
    const failed = lint(base, info.body || '');
    need(!failed, `All checks is ${state}, and the local lint failed: ${failed}`);
    linted = true;
    return `All checks is ${state}, local pre_push_lint green at the head`;
  });
  // The rows above can take minutes. A push, a retarget or a new main in between makes them about another merge.
  if (result().ok) row('still current', () => {
    const now = api(`repos/${REPO}/pulls/${pr}`), [headNow, baseNow] = tips();
    need(now.state === 'open', `PR ${pr} is now ${now.state}. Run it again`);
    need(now.head?.sha === head && now.head.ref === info.head.ref && headNow === head, `The head moved from ${head} to ${headNow === head ? now.head?.sha : headNow || 'nothing'} during this check. Run it again`);
    need(now.base?.ref === info.base.ref && baseNow === base, `The base moved from ${info.base.ref} at ${base} to ${now.base?.ref} at ${baseNow || 'nothing'} during this check. Run it again`);
    checkBody(now.body);
    chairGate();
    // Hosted checks can fail while the local lint runs, or a green run can be started again.
    const state = hostedChecks(api, head, info.head.ref);
    need(state !== 'red', 'All checks failed or was cancelled at the head during this check');
    need(state === 'green' || linted, `All checks was green and is now ${state}. Run it again`);
    return `head and base are the ones checked above, the PR body still passes and All checks is ${state}`;
  });
  return result();
}

// Who looks next. A failed row sends nobody, and then the names are for the time after it.
function dispatchLines({ ok, dispatch: { seats, why } }) {
  const names = seats === null ? 'every seat of the review tier' : seats.join(', ') || 'none';
  return [`DISPATCH_SEATS: ${ok ? names : 'none'}`, (ok || names === 'none' ? '' : `After the failed rows are fixed: ${names}. `) + why];
}

// R603: a merge tool that refuses leaves one line in the friction log. Only the command lines call this, and it never fails them.
// VS_NO_FRICTION_LOG=1 turns it off. Only fixed words get in, because an error can quote a stranger.
function logFriction({ type, pr, cause, fix, file = process.env.VS_FRICTION_FILE }) {
  try {
    if (process.env.VS_NO_FRICTION_LOG === '1') return;
    const { FRICTION_FILE, append, lineFor } = require('../pc/log_friction');
    append(file || FRICTION_FILE, lineFor({ agent: 'tool', seat: 'tool', type, pr: pr && String(pr), min: '2', cause, fix, force: true }));
  } catch { /* a log that cannot be written stops no merge */ }
}
// What kind of friction a failed gate is, or null. A usage error has no PR and is none.
const KINDS = [['source size', /line cap/, 'oversized_pr_split', 'split the PR'], ['review rounds', /CHAIR/, 'chair_gate_regex', 'the Board Chair rules or splits'],
  ['checks', /failed or was cancelled/, 'ci_flake_timeout', 'read the failed job, then repair or rerun it'], ['checks', /^All checks is/, 'ci_queue_wait', 'wait for the runner']];
function frictionOf({ ok, pr, rows }) {
  if (ok || !pr) return null;
  const failed = rows.filter(row => !row.ok), found = KINDS.find(([name, said]) => failed.some(row => row.name === name && said.test(row.detail)));
  return { type: found?.[2] ?? 'other', pr, cause: `pr_preflight failed: ${failed.map(row => row.name).join(', ')}`, fix: found?.[3] ?? 'fix the failed rows' };
}

// What the command line prints.
const report = result => [...result.rows.map(({ name, ok, detail }) => `${ok ? 'PASS' : 'FAIL'} ${name}: ${detail}`),
  result.ok ? `PASS pr_preflight: send reviewers to ${result.sha}` : 'FAIL pr_preflight: fix the rows above before any review', ...result.dispatch ? dispatchLines(result) : []];

function main(argv) {
  const json = argv.includes('--json');
  let result, file;
  try {
    const { values } = parseArgs({ args: argv, options: { pr: { type: 'string' }, issue: { type: 'string' }, sha: { type: 'string' }, json: { type: 'boolean' }, 'friction-file': { type: 'string' } } });
    file = values['friction-file'];
    result = preflight({ ...values, sha: values.sha?.toLowerCase() });
  } catch (error) {
    result = { ok: false, rows: [{ name: 'usage', ok: false, detail: error.message }] };
  }
  if (json) console.log(JSON.stringify(result));
  else {
    console.log(report(result).join('\n'));
  }
  const friction = frictionOf(result);
  if (friction) logFriction({ ...friction, file });
  if (!result.ok) process.exitCode = 1;
}

// Exports come first: the review rounds row loads review_verdict.js, which loads this file again.
module.exports = { REPO, cleanEnv, deliverTo, dispatchLines, frictionOf, hostedChecks, inScope, logFriction, preflight, report };
if (require.main === module) main(process.argv.slice(2));
