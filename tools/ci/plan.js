'use strict';

// Actions runs this with no arguments. Preview a newline-delimited diff with --sample <file> [--no-pr].
const fs = require('node:fs');
const path = require('node:path');
const { execFileSync, spawnSync } = require('node:child_process');
const { setTimeout: delay } = require('node:timers/promises');
const { classify } = require('./docs_only');
const { assess, carriesOnPurpose } = require('./pr_checks');
const { isLookBranch } = require('./pr_dedup');
const { select, checksForShard, a16InputChanged, a16HashedInputChanged, covers, RUN_EVERYTHING } = require('./select_checks');

const PLAN_ROOT = path.resolve(__dirname, '../..');
const FACTS = 'tools/pc/facts.json';
function branchFacts() {
  const file = path.join(PLAN_ROOT, FACTS);
  // Hosted workflows check out only tools/ci. Read the omitted facts from this trusted checkout, not the candidate.
  return JSON.parse(fs.existsSync(file) ? fs.readFileSync(file, 'utf8')
    : execFileSync('git', ['show', ':' + FACTS], { cwd: PLAN_ROOT, encoding: 'utf8' })).branches;
}

function accepts(patterns, branch) {
  let accepted = false;
  for (const pattern of patterns) {
    const exclude = pattern.startsWith('!');
    const glob = exclude ? pattern.slice(1) : pattern;
    const regex = glob.replace(/[.*+?^${}()|[\]\\]/g, c => c === '*' ? '*' : '\\' + c)
      .replace(/\*\*|\*/g, token => token === '**' ? '.*' : '[^/]*');
    if (new RegExp('^' + regex + '$').test(branch)) accepted = !exclude;
  }
  return accepted;
}

// The YAML push triggers are just envelopes. A manual checks dispatch may still test any branch.
function routes(branch = '') {
  if (!branch.includes('/') || branch.endsWith('/')) return { checks: false, auto_pr: false };
  const { checks, autoPr } = branchFacts();
  const eligible = accepts(checks, branch);
  return { checks: eligible, auto_pr: eligible && accepts(autoPr, branch) && !isLookBranch(branch) };
}
// Issue 3050: a branch push runs the branch's own copy of these workflows. ci_plan_tests checks the list against the files.
const BRANCH_WORKFLOWS = ['.github/workflows/checks.yml', '.github/workflows/auto_pr.yml'];
function workflowLag(changed, own) {
  const mine = new Set(own || []);
  return BRANCH_WORKFLOWS.filter(file => changed.includes(file) && !mine.has(file));
}
const takeMainFirst = files => 'Take main first: main changed ' + files.join(', ') + ' after this branch was cut, and a ' +
  'push runs the branch\'s own copy, so these checks would use old rules. Merge main into this branch and push again.';

// Issue 3050: #2975 merged 18 unreviewed 2851 commits through its runner base. Hold a PR that carries a job branch whose
// own PR is still open, unless the PR body says "Carries #N on purpose" (or names the branch).
const RUNNER_BASE = /^Runner Base: origin\/(\S+)$/;
const issueOf = branch => /(?:^|\/)issue-(\d+)/.exec(branch)?.[1] || '';
function carriedBases(log, branch) {
  const found = new Map();
  for (const line of log.split('\n')) {
    const [sha, subject = ''] = line.split('\0');
    const base = RUNNER_BASE.exec(subject.trim())?.[1];
    if (!base || base === 'main' || base === branch || (issueOf(base) && issueOf(base) === issueOf(branch))) continue;
    if (!found.has(base)) found.set(base, sha);
  }
  return [...found].map(([base, sha]) => ({ base, sha }));
}
function stackedHolds(carried, body, openPrs) {
  return carried.filter(({ base }) => !carriesOnPurpose(body, base, issueOf(base))).flatMap(({ base, sha }) => {
    const open = openPrs(base);
    return open.length ? ['Held: this branch carries ' + base + ' (runner base commit ' + sha.slice(0, 10) + ') while its PR #' +
      open[0].number + ' is still open. Merge that PR first and rebuild this branch from main, or add the line "Carries ' +
      (issueOf(base) ? '#' + issueOf(base) : base) + ' on purpose" to this PR\'s body and rerun checks.'] : [];
  });
}

const JOBS = {
  'standing-checks': 'run_standing',
  'godot-parity': 'run_parity',
  'rules-safety': 'run_rules_safety',
  'godot-game': 'run_game',
  'a16-fixture': 'run_a16',
};
const GODOT_CONSUMERS = ['run_game', 'run_a16', 'run_parity', 'run_rules_safety'];
const needsGodot = outputs => GODOT_CONSUMERS.some(key => outputs[key] === true || outputs[key] === 'true');
const SHA = /^[a-f0-9]{40}$/;
const pathsOf = data => data.split('\0').filter(Boolean);
const areaEnabled = env => !['0', 'false', 'full'].includes(env.GODOT_CHANGED_AREA_CHECKS?.toLowerCase());
const prepareEnabled = env => env.CI_PREPARE === '1';

function makePlan({ paths = [], branchPaths = paths, main = false, pin = '', prHead = '', eligible = true, ahead = true,
  forceFull = false, area = true, prepare = false, tree = '' }) {
  const selection = select(forceFull ? [] : paths, area && !forceFull);
  const docs = classify(paths);
  const trusted = main || Boolean(prHead);
  const canRun = eligible && trusted && ahead;
  const game = canRun && (forceFull || selection.runGame);
  const a16 = canRun && (forceFull || a16InputChanged(paths));
  const rules = game && selection.rules;
  const outputs = {
    eligible, main_sha: pin, pr_head_sha: prHead,
    run_standing: eligible, run_parity: rules, run_rules_safety: rules, run_game: game, run_a16: a16,
    // An unreadable branch diff (branchPaths null) is unknown, not 'nothing changed': a stale record must fail (Artoo, PR 2993).
    require_fresh_a16: a16 && !main && (branchPaths === null || a16HashedInputChanged(branchPaths)),
    run_campaign_reads: game && !rules,
    // The workflow passes GAME_MODE, the current matrix number and the count to each isolated runner.
    // Carry the areas, so every runner splits the same union of checks from the prepared tree.
    game_mode: !game ? 'none' : selection.gameMode === 'area' ? 'area:' + selection.gameAreas.join(',') : selection.gameMode,
    game_shards: JSON.stringify(game ? selection.gameShards : []),
    game_core_shard: game ? selection.gameCoreShard : 0,
    game_shard_count: selection.gameShards.length,
    skip_rows: !eligible ? '' : (!ahead || forceFull
      ? select(paths).browserSkips : selection.skipRows).join(','),
  };
  // The live envelope opts in after this planner lands on main. Standing only needs the source tree.
  if (prepare) Object.assign(outputs, { run_prepare: eligible, run_godot_prepare: needsGodot(outputs), merged_tree: tree });
  const notes = !eligible ? ['Not a checks branch.'] : [
    'Pinned main ' + pin,
    !trusted ? 'No open PR was verified for this exact commit. All Godot jobs skipped.' :
      !ahead ? 'Nothing ahead of pinned main. All Godot jobs skipped.' :
        forceFull ? 'Full checks requested, or the comparison could not be proved.' :
          docs.docsOnly ? 'Docs-only change: game and rules jobs are skipped. ' + docs.reason :
          !game ? 'Only tools and optional docs changed. Standing checks run without Godot.' :
            'Code changed: the Godot game checks run. ' + docs.reason,
    ...(game ? selection.why : []),
    ...(outputs.skip_rows ? ['Standing rows skipped: ' + outputs.skip_rows] : []),
    'Jobs skipped: ' + (Object.entries(JOBS).filter(([, key]) => !outputs[key]).map(([job]) => job).join(', ') || 'none'),
    'Game shards: ' + outputs.game_shards,
  ];
  return { outputs, notes };
}

function report(lines, env = process.env) {
  for (const line of lines) console.log(line.replace(/\r?\n/g, ' '));
  if (env.GITHUB_STEP_SUMMARY) fs.appendFileSync(env.GITHUB_STEP_SUMMARY, lines.join('\n') + '\n');
}

function emit(outputs, env = process.env) {
  const data = Object.entries(outputs).map(([name, value]) => `${name}=${value}\n`).join('');
  if (env.GITHUB_OUTPUT) fs.appendFileSync(env.GITHUB_OUTPUT, data);
  else process.stdout.write(data);
}

const git = (...args) => execFileSync('git', args, { encoding: 'utf8', maxBuffer: 16 * 1024 * 1024 });
const diff = (...refs) => pathsOf(git('diff', '--name-only', '--no-renames', '-z', ...refs, '--'));
const checkoutPin = root => git('-C', root, 'rev-parse', '--verify', 'HEAD').trim();

// Send just the objects made by merge-tree. The prepare checkout already has the two input trees.
function packMerge(file, tree, head, pin) {
  const objects = git('rev-list', '--objects', '--no-object-names', tree, `^${head}^{tree}`, `^${pin}^{tree}`);
  const fd = fs.openSync(file, 'w');
  try {
    execFileSync('git', ['pack-objects', '--stdout'], { input: objects, stdio: ['pipe', fd, 'inherit'] });
  } finally {
    fs.closeSync(fd);
  }
}

const ask = (route, ...fields) => JSON.parse(execFileSync('gh', ['api', '--method', 'GET', route, ...fields.flatMap(field => ['-f', field])],
  { encoding: 'utf8', timeout: 10000, stdio: ['ignore', 'pipe', 'inherit'] }));
const greenPushes = repo => ask(`repos/${repo}/actions/workflows/main_checks.yml/runs`, 'branch=main', 'event=push', 'status=success', 'per_page=20').workflow_runs;
// The paths main_checks.yml ignores. A push of only these starts no run. review_verdict_tests.js compares this list with the workflow.
const MAIN_IGNORES = ['contrib/opus/LOOP.md', 'contrib/opus/FINDINGS.md', 'contrib/opus/loop/**', 'contrib/opus/findings/**', 'HANDOFF.md'];
// Issue 4609: PRs merged together (R598, or by hand) land seconds apart, and the run of the first one ends green before the run of
// the last one is planned. That green run proves the first PR without the others, so it is no base for the last. A run only is one
// when it ended before the next commit that starts a run landed. Both times are GitHub's own.
// "landed" is those commits after the run's own, the newest first, as "sha time" lines.
const landedSince = (base, sha) => git('log', '--first-parent', '--format=%H %ct', `${base}..${sha}`, '--', ':/', ...MAIN_IGNORES.map(rule => ':(top,exclude,glob)' + rule))
  .split('\n').filter(Boolean).map(line => line.split(' '));
const endedInTime = (run, landed) => !landed.length || Date.parse(run.updated_at) < Number(landed.at(-1)[1]) * 1000;
// The times alone cannot tell a batch from two PRs that landed one by one: its first run can end green in the second before its last
// PR lands. So review_verdict.js writes the main commit a batch started from and its PRs into the approval of each of them, on this line,
// and no run after that commit is a base for them. The newest such approval counts, dismissed or not, because a merge can outrun a dismissal.
// Issue 4736: on the account's own PR that approval is a review that only comments, and it counts the same. A batch has up to 3 PRs, or up to
// 6 when the line names every one of them tier 0 or tier 1.
const BATCH_ON = 'Batch (R598) on green main ', BATCH_MAX = 6, TIER_2_MAX = 3;
const BATCH_LINE = /^Batch \(R598\) on green main ([0-9a-f]{40}): (PR \d+ \([^()]*\)(?:, PR \d+ \([^()]*\))+)\.$/;
// The batch that the reviews of a PR put it in, as { start, prs }, or null for none. A line that opens like the helper's and is not all
// there (a short commit, a cut list, a list without this PR, more PRs than a batch may have) could be any batch, so it throws, and
// everything is tested.
function batchIn(reviews, owner, number) {
  const order = reviews.findLast(review => review.user?.login === owner && String(review.body || '').startsWith('Board (review): MERGE at '));
  // The notes stand above this line, so the last one is the helper's own.
  const line = order?.body.split(/\r\n?|\n/).findLast(text => /^\W*Batch \(R598\) on\b/i.test(text));
  if (line === undefined) return null;
  const [, start, list = ''] = BATCH_LINE.exec(line.trimEnd()) ?? [], rows = [...list.matchAll(/PR (\d+) \(([^()]*)\)/g)], prs = rows.map(([, pr]) => Number(pr));
  // A PR with two tiers on it is no low one.
  const most = rows.every(([, , about]) => /^tier [01], (?!.*\btier\b)/i.test(about)) ? BATCH_MAX : TIER_2_MAX;
  if (!prs.includes(Number(number)) || prs.length > most || new Set(prs).size !== prs.length) throw new Error('The batch line in the approval of PR ' + number + ' could not be read.');
  return { start, prs };
}
// The PRs that this squash landed, each with its batch. Every commit that starts a run on main is the squash of a PR, so one with no PR
// is an answer that came too early, and nothing is proved.
function landedBy(repo, commit) {
  const pulls = ask(`repos/${repo}/commits/${commit}/pulls`).filter(pr => pr.merge_commit_sha === commit);
  if (!pulls.length) throw new Error('No merged PR was found for ' + commit + '.');
  return pulls.map(({ number }) => {
    const reviews = ask(`repos/${repo}/pulls/${number}/reviews`, 'per_page=100');
    if (!Array.isArray(reviews) || reviews.length >= 100) throw new Error('The reviews of PR ' + number + ' could not be read whole.');
    return { number, batch: batchIn(reviews, repo.split('/')[0], number) };
  });
}
const isAncestor = (older, newer) => { try { git('merge-base', '--is-ancestor', older, newer); return true; } catch { return false; } };
// Issue 4462: diff a push against the newest green push run, not the commit before it. The files of a run that failed or was
// dropped from the queue then stay in the diff until a run passes. No proved base means no paths, which runs everything.
function compareMain(env) {
  if (env.GITHUB_EVENT_NAME !== 'push') return { paths: null, note: 'Full sweep: a nightly or manual run has no diff.' };
  try {
    const greens = greenPushes(env.GITHUB_REPOSITORY).filter(run => run.event === 'push' && run.head_branch === 'main' &&
      run.status === 'completed' && run.conclusion === 'success');
    if (!greens.length || !greens.every(run => SHA.test(run.head_sha))) throw new Error('No green push run was found.');
    if (git('rev-parse', '--is-shallow-repository').trim() === 'true') {
      git('fetch', '-q', '--no-tags', '--filter=blob:none', '--unshallow', 'origin', greens[0].head_sha);
    }
    const known = new Map(), about = commit => {
      if (!known.has(commit)) known.set(commit, landedBy(env.GITHUB_REPOSITORY, commit));
      return known.get(commit);
    };
    // The squashes of a batch sit right on each other, so a batch around this run has one of the commits right after it. Somebody else's
    // merge can slip in between, and an order by hand can be a different one, so as many are asked as a batch has PRs beside the one of
    // this run. A PR that somebody else landed before the batch could approve it names no batch, so there the PR of the run is asked if
    // its batch names it.
    const inBatch = (run, landed) => landed.slice(1 - BATCH_MAX).some(([commit]) => about(commit).some(({ number, batch }) => batch ? !isAncestor(run.head_sha, batch.start) :
      about(run.head_sha).some(first => first.batch?.prs.includes(number))));
    const at = greens.findIndex(run => {
      git('merge-base', '--is-ancestor', run.head_sha, env.GITHUB_SHA);
      const landed = landedSince(run.head_sha, env.GITHUB_SHA);
      return endedInTime(run, landed) && !inBatch(run, landed);
    });
    if (at < 0) throw new Error('Every green push run ended after the next merge had landed, or stands inside a batch.');
    const base = greens[at].head_sha;
    return { paths: diff(base, env.GITHUB_SHA), note: 'Compared with the last green main commit ' + base +
      (at ? `. Passed over ${at} newer green run(s) that ended after the next merge had landed, or stand inside a batch.` : '') };
  } catch (error) {
    return { paths: null, note: 'Full sweep: the last green main commit could not be proved. ' + error.message };
  }
}

function pullList(repo, branch) {
  return JSON.parse(execFileSync('gh', ['api', '--method', 'GET', `repos/${repo}/pulls`,
    // Issue 3215 (Dec 9): no base=main filter. A stacked PR (its base is another same-repo PR branch) is verified by its
    // exact head the same way; the merged tree is still checked against pinned main.
    '-f', 'state=open', '-f', `head=${repo.split('/')[0]}:${branch}`],
  { encoding: 'utf8', timeout: 10000, stdio: ['ignore', 'pipe', 'inherit'] }));
}

async function checkPlan(env, { pulls = pullList, wait = () => delay(5000), planRoot = PLAN_ROOT } = {}) {
  const { GITHUB_REF: ref, GITHUB_REF_NAME: branch, GITHUB_SHA: sha, GITHUB_REPOSITORY: repo,
    GITHUB_EVENT_NAME: event, BASE: base } = env;
  const main = ref === 'refs/heads/main';
  const prepare = prepareEnabled(env);
  if (event === 'push' && !main && !routes(branch).checks) return makePlan({ eligible: false, prepare });
  if (!SHA.test(sha) || git('rev-parse', 'HEAD').trim() !== sha) throw new Error('Checkout does not match the event SHA.');
  // The script location supplies the pin. Git commands without -C read the candidate in the working directory.
  const pin = checkoutPin(planRoot);
  if (!SHA.test(pin) || (main && pin !== sha)) throw new Error('Trusted main checkout does not match the plan.');
  const area = areaEnabled(env);
  if (main) {
    const { paths, note } = compareMain(env);
    // Only a proved, nonempty push diff can waive checks. The nightly and manual sweeps have none, so they run everything.
    const forceFull = !paths || !paths.length || paths.some(p => covers(RUN_EVERYTHING, p));
    const plan = makePlan({ paths: paths ?? [], main, pin, forceFull, area: !forceFull && area, prepare,
      tree: prepare ? git('rev-parse', 'HEAD^{tree}').trim() : '' });
    plan.notes.splice(1, 0, note);
    return plan;
  }

  const deepen = git('rev-parse', '--is-shallow-repository').trim() === 'true' ? ['--unshallow'] : [];
  git('fetch', '-q', '--no-tags', '--filter=blob:none', ...deepen, 'origin', pin);
  let tree;
  try {
    tree = git('merge-tree', '--write-tree', sha, pin).split(/\r?\n/)[0];
  } catch (error) {
    report([error.stdout || error.message], env);
    throw new Error('This branch could not merge with pinned main. Check the merge-tree output above.');
  }
  const merged = diff(pin, tree);
  const attempts = event === 'push' ? 12 : 1;
  let verdict, open;
  for (let i = 0; i < attempts; i++) {
    open = pulls(repo, branch);
    verdict = assess(open, repo, branch, sha, merged);
    if (verdict.prHeadSha) break;
    if (i + 1 < attempts) await wait();
  }
  // An orphan still needs to reach the named late-PR gate. The retry rechecks the saved-results note.
  if (verdict.prHeadSha && verdict.error) throw new Error(verdict.error);
  // Only the branch's own changes make a stale record blocking. Keep the broader union for job selection.
  let branchPaths;
  try { branchPaths = diff(`${pin}...${sha}`); } catch { branchPaths = null; }
  const lag = workflowLag(diff(pin, sha), branchPaths);
  const problems = lag.length ? [takeMainFirst(lag)] : [];
  if (verdict.prHeadSha) {
    const carried = carriedBases(git('log', '--format=%H%x00%s', `${pin}..${sha}`), branch);
    const body = open.find(pr => pr.head?.sha === sha && pr.head?.ref === branch)?.body;
    problems.push(...stackedHolds(carried, body, base => pulls(repo, base)));
  }
  if (problems.length) throw new Error(problems.join(' '));
  const paths = branchPaths && [...new Set([...branchPaths, ...merged])].sort();
  const forceFull = !paths || (event === 'workflow_dispatch' && !base) || Boolean(base && base !== 'main');
  const ahead = forceFull || Boolean(git('rev-list', '-1', `${pin}..${sha}`).trim());
  if (prepare) {
    if (!SHA.test(tree)) throw new Error('Merge did not produce a tree.');
    packMerge(path.join(env.RUNNER_TEMP, 'ci-merge.pack'), tree, sha, pin);
  }
  return makePlan({ paths: paths ?? [], branchPaths, pin, prHead: verdict.prHeadSha, ahead, forceFull, area, prepare, tree });
}

function verify(results, env, pin) {
  const lines = Object.entries(results).map(([job, state]) => job + ': ' + state.result);
  const plan = results.changes?.outputs;
  if (results.changes?.result !== 'success') throw new Error('The changes job did not pass, so no check can be waived.');
  const main = env.GITHUB_REF === 'refs/heads/main';
  const prepare = prepareEnabled(env);
  const jobsByOutput = prepare ? { ...JOBS, prepare: 'run_prepare', 'godot-prepare': 'run_godot_prepare' } : JOBS;
  if (!main && plan?.pr_head_sha !== env.GITHUB_SHA) throw new Error('No open PR was verified for this exact commit.');
  if (plan?.eligible !== 'true' || plan.run_standing !== 'true' || !SHA.test(plan.main_sha) || plan.main_sha !== pin ||
      (main && plan.main_sha !== env.GITHUB_SHA) || Object.values(jobsByOutput).some(key => !['true', 'false'].includes(plan[key])) ||
      (prepare && (plan.run_prepare !== 'true' || plan.run_godot_prepare !== String(needsGodot(plan)) ||
        !SHA.test(plan.merged_tree) || /^0+$/.test(plan.merged_tree)))) {
    throw new Error('Missing or invalid check plan for this commit.');
  }
  const jobs = new Set([...Object.keys(jobsByOutput), ...Object.keys(results).filter(job => job !== 'changes')]);
  const bad = [...jobs].filter(job => results[job]?.result !== 'success' &&
    !(results[job]?.result === 'skipped' && plan[jobsByOutput[job]] === 'false'));
  if (bad.length) throw new Error('Jobs failed, were cancelled, or were unexpectedly skipped: ' + bad.join(', '));
  return ['Pinned main ' + plan.main_sha, ...lines, 'PASS'];
}

// One runner's worth of checks for each of count runners, from the union of the area groups.
function balanceAreas(groups, seconds, count = groups.length) {
  // checksForShard rejects duplicate manifest names. Within this one tree each name
  // identifies exactly one (script, setup, args) row. run_checks.sh reads that row unchanged.
  const names = [...new Set(groups.flat())];
  const cost = name => seconds.get(name) ?? 10;
  const loads = Array(count).fill(0);
  const batches = loads.map(() => []);
  // Stable ties follow area and manifest order. Start the longest checks first.
  for (const name of names.sort((a, b) => cost(b) - cost(a))) {
    const i = loads.indexOf(Math.min(...loads));
    batches[i].push(name);
    loads[i] += cost(name);
  }
  // No name arguments would accidentally run the entire manifest.
  if (batches.some(batch => !batch.length)) throw new Error('Empty Godot area shard.');
  return batches;
}

function gameChecks(mode, shard, count, dir) {
  if (mode === 'full') return [];
  if (!/^area:[1-9]\d*(?:,[1-9]\d*)*$/.test(mode)) throw new Error('Invalid Godot shard plan.');
  const areas = mode.slice(5).split(',').map(Number);
  if (shard > count || areas.some((n, i) => i && n <= areas[i - 1])) {
    throw new Error('Invalid Godot area selection.');
  }
  const seconds = new Map();
  // No times file means no known times, as in run_checks.sh and godot_registry.js.
  const times = path.join(dir, 'tools/ci/godot_check_times.txt');
  for (const line of fs.existsSync(times) ? fs.readFileSync(times, 'utf8').split(/\r?\n/) : []) {
    const row = /^(\S+) (\d+)$/.exec(line);
    if (row) seconds.set(row[1], Number(row[2]));
  }
  return balanceAreas(areas.map(i => checksForShard(i, dir)), seconds, count)[shard - 1];
}

function runGame(env) {
  const { GAME_MODE: mode, GAME_SHARD: shard, GAME_SHARD_COUNT: count } = env;
  if (!/^[1-9]\d*$/.test(shard) || !/^[1-9]\d*$/.test(count) || Number(shard) > Number(count)) {
    throw new Error('Invalid Godot shard plan.');
  }
  const names = gameChecks(mode, Number(shard), Number(count), path.resolve('godot'));
  const child = spawnSync('sh', ['godot/tools/ci/run_checks.sh', ...names], {
    env: { ...env, SHARD: mode === 'full' ? `${shard}/${count}` : '1/1' }, stdio: 'inherit',
  });
  if (child.error) throw child.error;
  return child.status ?? 1;
}

async function cli([mode, arg, flag], env) {
  if (mode === '--auto-pr') return emit({ open_pr: routes(arg).auto_pr }, env);
  if (mode === '--verify') return report(verify(JSON.parse(env.RESULTS), env, checkoutPin(PLAN_ROOT)), env);
  if (mode === '--game') { process.exitCode = runGame(env); return; }
  if (mode && mode !== '--sample') throw new Error('Unknown CI plan mode: ' + mode);
  const result = mode === '--sample' ? makePlan({ paths: fs.readFileSync(arg, 'utf8').split(/\r?\n/), area: areaEnabled(env),
    pin: 'a'.repeat(40), prHead: flag === '--no-pr' ? '' : 'b'.repeat(40), prepare: prepareEnabled(env),
    tree: 'c'.repeat(40) }) : await checkPlan(env);
  emit(result.outputs, env);
  report(result.notes, env);
}

if (require.main === module) cli(process.argv.slice(2), process.env).catch(error => {
  report(['::error::' + error.message]);
  process.exitCode = 1;
});

module.exports = { JOBS, BRANCH_WORKFLOWS, MAIN_IGNORES, BATCH_ON, BATCH_MAX, TIER_2_MAX, batchIn, balanceAreas, gameChecks, checkPlan, carriedBases, makePlan, routes, stackedHolds, verify, workflowLag };
