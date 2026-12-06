'use strict';

// Actions runs this with no arguments. Preview a newline-delimited diff with --sample <file> [--no-pr].
const fs = require('node:fs');
const path = require('node:path');
const { execFileSync, spawnSync } = require('node:child_process');
const { setTimeout: delay } = require('node:timers/promises');
const { classify } = require('./docs_only');
const { assess, carriesOnPurpose } = require('./pr_checks');
const { select, checksForShard, a16InputChanged, a16HashedInputChanged } = require('./select_checks');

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
  return { checks: eligible, auto_pr: eligible && accepts(autoPr, branch) };
}
// Issue 3050: a worker's claude/ push with no PR is a copy of a job branch the Board moves; it skips instead of failing.
const skipsWithoutPr = branch => routes(branch).checks && accepts(branchFacts().skipWithoutPr || [], branch);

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
const GAME_SHARD_COUNT = select([]).gameShards.length;

function makePlan({ paths = [], branchPaths = paths, main = false, pin = '', prHead = '', eligible = true, ahead = true,
  forceFull = false, area = true, prepare = false, tree = '', noPr = false }) {
  const selection = select(forceFull ? [] : paths, area && !forceFull);
  const docs = classify(paths);
  const trusted = main || Boolean(prHead);
  const canRun = eligible && trusted && ahead;
  const game = canRun && (forceFull || !docs.docsOnly);
  const a16 = canRun && (main || forceFull || a16InputChanged(paths));
  const rules = game && selection.rules;
  const outputs = {
    eligible, main_sha: pin, pr_head_sha: prHead,
    run_standing: eligible, run_parity: rules, run_rules_safety: rules, run_game: game, run_a16: a16,
    // An unreadable branch diff (branchPaths null) is unknown, not 'nothing changed': a stale record must fail (Artoo, PR 2993).
    require_fresh_a16: a16 && !main && (branchPaths === null || a16HashedInputChanged(branchPaths)),
    run_campaign_reads: game && !rules,
    game_mode: game ? selection.gameMode : 'none',
    game_shards: JSON.stringify(game ? selection.gameShards : []),
    game_core_shard: game ? selection.gameCoreShard : 0,
    game_shard_count: GAME_SHARD_COUNT,
    skip_rows: !eligible ? '' : (main || !ahead || forceFull
      ? select(paths).browserSkips : selection.skipRows).join(','),
  };
  // The live envelope opts in after this planner lands on main. Standing only needs the source tree.
  if (prepare) Object.assign(outputs, { run_prepare: eligible, run_godot_prepare: needsGodot(outputs), merged_tree: tree });
  const notes = noPr ? ['No open PR for this commit after the wait. A claude/ branch without a PR skips its checks: nothing ' +
    'failed and nothing passed. Opening its PR reruns this run (late_claude_pr.yml); the job branch at this commit runs its own.'] :
    !eligible ? ['Not a checks branch.'] : [
    'Pinned main ' + pin,
    !trusted ? 'No open PR was verified for this exact commit. All Godot jobs skipped.' :
      !ahead ? 'Nothing ahead of pinned main. All Godot jobs skipped.' :
        forceFull ? 'Full checks requested, or the comparison could not be proved.' :
          docs.docsOnly ? 'Docs-only change: game and rules jobs are skipped. ' + docs.reason :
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
function compareMain(env, gitRun = git) {
  try {
    if (env.GITHUB_EVENT_NAME !== 'push') return null;
    const before = JSON.parse(fs.readFileSync(env.GITHUB_EVENT_PATH, 'utf8')).before;
    if (typeof before !== 'string' || !SHA.test(before) || /^0+$/.test(before)) return null;
    if (gitRun('rev-parse', '--is-shallow-repository').trim() === 'true') {
      gitRun('fetch', '-q', '--no-tags', '--filter=blob:none', '--unshallow', 'origin', before);
    }
    gitRun('merge-base', '--is-ancestor', before, env.GITHUB_SHA);
    return pathsOf(gitRun('diff', '--name-only', '--no-renames', '-z', before, env.GITHUB_SHA, '--'));
  } catch {
    return null;
  }
}

function pullList(repo, branch) {
  return JSON.parse(execFileSync('gh', ['api', '--method', 'GET', `repos/${repo}/pulls`,
    '-f', 'state=open', '-f', 'base=main', '-f', `head=${repo.split('/')[0]}:${branch}`],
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
    const paths = compareMain(env);
    // Main always runs A16. Only a proved comparison can waive the frozen browser rows or game and rules jobs.
    return makePlan({ paths: paths ?? [], main, pin, forceFull: !paths || !classify(paths).docsOnly, area: false,
      prepare, tree: prepare ? git('rev-parse', 'HEAD^{tree}').trim() : '' });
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
  if (!verdict.prHeadSha && event === 'push' && skipsWithoutPr(branch)) return makePlan({ eligible: false, prepare, noPr: true });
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
  const jobsByOutput = prepare ? { ...JOBS, prepare: 'run_prepare' } : JOBS;
  if (!main && plan?.pr_head_sha !== env.GITHUB_SHA) throw new Error('No open PR was verified for this exact commit.');
  if (plan?.eligible !== 'true' || plan.run_standing !== 'true' || !SHA.test(plan.main_sha) || plan.main_sha !== pin ||
      (main && plan.main_sha !== env.GITHUB_SHA) || Object.values(jobsByOutput).some(key => !['true', 'false'].includes(plan[key])) ||
      (prepare && (plan.run_prepare !== 'true' || plan.run_godot_prepare !== String(needsGodot(plan)) || !SHA.test(plan.merged_tree)))) {
    throw new Error('Missing or invalid check plan for this commit.');
  }
  const jobs = new Set([...Object.keys(jobsByOutput), ...Object.keys(results).filter(job => job !== 'changes')]);
  const bad = [...jobs].filter(job => results[job]?.result !== 'success' &&
    !(results[job]?.result === 'skipped' && plan[jobsByOutput[job]] === 'false'));
  if (bad.length) throw new Error('Jobs failed, were cancelled, or were unexpectedly skipped: ' + bad.join(', '));
  return ['Pinned main ' + plan.main_sha, ...lines, 'PASS'];
}

function runGame(env) {
  const { GAME_MODE: mode, GAME_SHARD: shard, GAME_SHARD_COUNT: count } = env;
  if (!['full', 'area'].includes(mode) || !/^[1-9]\d*$/.test(shard) || !/^[1-9]\d*$/.test(count) || Number(shard) > Number(count)) {
    throw new Error('Invalid Godot shard plan.');
  }
  const names = mode === 'area' ? checksForShard(Number(shard), path.resolve('godot')) : [];
  const child = spawnSync('sh', ['godot/tools/ci/run_checks.sh', ...names], {
    env: { ...env, SHARD: mode === 'area' ? '1/1' : `${shard}/${count}` }, stdio: 'inherit',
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

module.exports = { JOBS, BRANCH_WORKFLOWS, checkPlan, carriedBases, makePlan, routes, skipsWithoutPr, stackedHolds, verify,
  workflowLag };
