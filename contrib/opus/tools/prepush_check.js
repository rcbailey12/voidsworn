#!/usr/bin/env node
'use strict';
// Refs #4013, Refs #4221, Refs #4206. Node 22, from any directory. Both preview modes run Git only.
// node contrib/opus/tools/prepush_check.js [--smart | --full] [--jobs 4] [--max-checks 35] [--budget-sec 60]
//   [--base origin/main] [--committed-only] [--no-godot] [--dry-run | --json]
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { parseArgs } = require('node:util');
const { execFileSync, spawn: spawnChild, spawnSync } = require('node:child_process');
const { ROOT, buildChecks, selectionSkips, rowEnv } = require('./run_all_checks');
const { select, localGameChecks } = require('../../../tools/ci/select_checks');
const {
  DEFAULT_MAX_CHECKS,
  DEFAULT_BUDGET_SEC,
  DEFAULT_JOBS,
  selectLocalChecks,
} = require('../../../tools/ci/select_local_checks');

const PRE_PUSH_LINT_REL = 'tools/ci/pre_push_lint.js';

function relaunchNode22(argv, version = process.versions.node, exists = fs.existsSync, spawn = spawnSync,
  sourceEnv = process.env) {
  if (version.split('.')[0] === '22') return null;
  const node22 = sourceEnv.VS_NODE22 ? path.resolve(sourceEnv.VS_NODE22)
    : path.join(os.homedir(), 'Downloads/voidsworn_test/node/node.exe');
  if (!exists(node22)) return null;
  if (sourceEnv.VS_PREPUSH_RELAUNCHED || process.execPath.toLowerCase() === node22.toLowerCase()) {
    throw new Error('Bundled Node must be version 22, found ' + version);
  }
  // Windows can expose Path instead of PATH. Avoid duplicate keys in the child.
  const env = { ...sourceEnv, VS_PREPUSH_RELAUNCHED: '1' };
  const inheritedPath = env.PATH || env.Path || '';
  for (const key of Object.keys(env)) if (key.toUpperCase() === 'PATH') delete env[key];
  env.PATH = [path.dirname(node22), inheritedPath].filter(Boolean).join(path.delimiter);
  const result = spawn(node22, [__filename, ...argv], { env, stdio: 'inherit', windowsHide: true });
  if (result.error) throw result.error;
  return result.status ?? 1;
}

function gitExec(cwd, ...args) {
  return execFileSync('git', args, {
    cwd,
    encoding: 'utf8',
    windowsHide: true,
    maxBuffer: 64 * 1024 * 1024,
  });
}

function changedFiles(base, committedOnly, cwd = ROOT) {
  const tip = gitExec(cwd, 'rev-parse', '--verify', '--end-of-options', base + '^{commit}').trim();
  const merge = gitExec(cwd, 'merge-base', tip, 'HEAD').trim();
  // Keep both sides of a move across areas. NUL separation preserves spaces and non-ASCII paths.
  const diff = (...refs) => gitExec(cwd, 'diff', '--name-only', '--no-renames', '-z', ...refs, '--');
  let names = diff(merge + '..HEAD');
  if (!committedOnly) {
    names += diff('--cached', 'HEAD') + diff() + gitExec(cwd, 'ls-files', '--others', '--exclude-standard', '-z');
  }
  return [...new Set(names.split('\0').filter(Boolean))].sort();
}

function changedDiff(base, committedOnly, cwd = ROOT) {
  const tip = gitExec(cwd, 'rev-parse', '--verify', '--end-of-options', base + '^{commit}').trim();
  const merge = gitExec(cwd, 'merge-base', tip, 'HEAD').trim();
  let text = gitExec(cwd, 'diff', '--no-renames', '-U1', merge + '..HEAD', '--');
  if (!committedOnly) {
    text += '\n' + gitExec(cwd, 'diff', '--no-renames', '-U1', '--cached', 'HEAD', '--');
    text += '\n' + gitExec(cwd, 'diff', '--no-renames', '-U1', '--');
  }
  return text;
}

function makePlan(files, optsOrNoGodot = false) {
  // Keep legacy 1-arg / boolean-2nd-arg signature (used by select_checks_4083_tests.js) in full mode.
  const legacyCall = typeof optsOrNoGodot !== 'object' || optsOrNoGodot === null;
  const opts = legacyCall ? { noGodot: Boolean(optsOrNoGodot), mode: 'full' } : optsOrNoGodot;
  const mode = opts.mode || 'smart';
  const noGodot = Boolean(opts.noGodot);
  const jobs = Math.max(1, Number(opts.jobs) || (mode === 'smart' ? DEFAULT_JOBS : 1));
  const maxChecks = Math.max(1, Number(opts.maxChecks) || DEFAULT_MAX_CHECKS);
  const budgetSec = opts.budgetSec !== undefined ? Number(opts.budgetSec) : DEFAULT_BUDGET_SEC;
  const lintFile = opts.lintPath || path.join(ROOT, PRE_PUSH_LINT_REL);

  if (!files.length) {
    if (legacyCall) return { files, node: [], godot: [] };
    return {
      mode,
      jobs,
      prePushLint: null,
      files,
      node: [],
      godot: [],
      godotSummary: mode === 'smart'
        ? {
            totalRegistered: 0,
            matchedCandidates: 0,
            skippedCount: 0,
            skippedCandidates: 0,
            estimatedCpuSec: 0,
            estimatedWallSec: 0,
            maxChecks,
            budgetSec,
            jobs,
            elapsedMs: 0,
          }
        : null,
    };
  }

  const checks = buildChecks();
  const skips = selectionSkips(checks, select(files, true).skipRows.join(','));
  const node = checks.filter(c => !skips.has(c.name)).map(c => c.name);

  if (mode === 'full') {
    const godot = noGodot ? [] : localGameChecks(files);
    if (legacyCall) return { files, node, godot };
    return { mode: 'full', jobs, prePushLint: null, files, node, godot, godotSummary: null };
  }

  const prePushLint = fs.existsSync(lintFile) ? PRE_PUSH_LINT_REL : null;
  if (noGodot) {
    return {
      mode: 'smart',
      jobs,
      prePushLint,
      files,
      node,
      godot: [],
      godotSummary: {
        totalRegistered: 0,
        matchedCandidates: 0,
        skippedCount: 0,
        skippedCandidates: 0,
        estimatedCpuSec: 0,
        estimatedWallSec: 0,
        maxChecks,
        budgetSec,
        jobs,
        elapsedMs: 0,
      },
    };
  }

  const selection = selectLocalChecks({
    files,
    diffText: opts.diffText || '',
    maxChecks,
    budgetSec,
    jobs,
  });

  return {
    mode: 'smart',
    jobs,
    prePushLint,
    files,
    node,
    godot: selection.selected,
    godotSummary: {
      totalRegistered: selection.totalRegistered,
      matchedCandidates: selection.matchedCandidates,
      skippedCount: selection.skippedCount,
      skippedCandidates: selection.skippedCandidates,
      estimatedCpuSec: selection.estimatedCpuSec,
      estimatedWallSec: selection.estimatedWallSec,
      maxChecks: selection.maxChecks,
      budgetSec: selection.budgetSec,
      jobs: selection.jobs,
      elapsedMs: selection.elapsedMs,
    },
  };
}

function findGodot() {
  const configured = process.env.GODOT_EXE || process.env.GODOT;
  if (configured) return configured;
  const bundled = path.join(os.homedir(), 'Downloads/voidsworn_test/godot/Godot_v4.7.2-stable_win64_console.exe');
  if (process.platform === 'win32' && fs.existsSync(bundled)) return bundled;
  for (const name of ['godot', 'godot4']) {
    const probe = spawnSync(name, ['--version'], { windowsHide: true, timeout: 15000 });
    if (probe.status === 0) return name;
    if (probe.error?.code !== 'ENOENT') throw probe.error || new Error(name + ' --version failed');
  }
  return null;
}

const NONZERO_FAIL_COUNT = /(?:\bFAIL(?:ED|URES?|S)?\s*[:= ]\s*[1-9]\d*\b|\b[1-9]\d*\s+FAIL(?:ED|URES?|S)?\b(?!\s*[:= ]\s*\d))/i;

// Detect Godot errors and check FAIL lines even when Godot exits 0.
function hasGodotFailure(output) {
  const text = String(output || '');
  if (/SCRIPT ERROR|Parse Error/.test(text)) return true;
  for (const raw of text.split(/\r?\n/)) {
    const line = raw.trim();
    if (!line) continue;
    if (NONZERO_FAIL_COUNT.test(line)) return true;
    if (/^(?:PASS|ok|SKIP|CI_CHECK_SKIPPED:)\b/i.test(line)) continue;
    if (/^FAIL(?:\b|:)/.test(line)) return true;
    if (/\bFAIL(?:ED)?\b/.test(line) && !/\b0\s+FAIL(?:ED)?\b/i.test(line)) return true;
  }
  return false;
}

function defaultSpawnAsync(command, args, options) {
  return new Promise(resolve => {
    const child = spawnChild(command, args, {
      cwd: options.cwd,
      env: options.env,
      windowsHide: options.windowsHide !== false,
      stdio: options.stdio || ['ignore', 'pipe', 'pipe'],
    });
    const stdoutChunks = [];
    const stderrChunks = [];
    let settled = false;
    let timer = null;
    const finish = (status, error) => {
      if (settled) return;
      settled = true;
      if (timer) clearTimeout(timer);
      resolve({
        status,
        stdout: Buffer.concat(stdoutChunks).toString('utf8'),
        stderr: Buffer.concat(stderrChunks).toString('utf8'),
        error,
      });
    };
    if (child.stdout) {
      child.stdout.on('data', chunk => {
        stdoutChunks.push(Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk));
      });
    }
    if (child.stderr) {
      child.stderr.on('data', chunk => {
        stderrChunks.push(Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk));
      });
    }
    if (options.timeout && options.timeout > 0) {
      timer = setTimeout(() => {
        try { child.kill(); } catch { /* ignore */ }
        finish(null, new Error('timed out after ' + options.timeout + ' ms'));
      }, options.timeout);
    }
    child.on('error', error => finish(null, error));
    child.on('close', status => finish(status, null));
  });
}

async function runGameCheck(binary, { script, setup, args }, spawnRunner) {
  // The onboarding guard requires this exact layout, including the profile argument.
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'voidsworn-onboarding-'));
  try {
    const profile = path.join(temp, 'profile');
    fs.mkdirSync(profile);
    const env = Object.fromEntries(Object.entries(process.env)
      .filter(([key]) => !/^(APPDATA|LOCALAPPDATA|XDG_DATA_HOME)$/i.test(key)));
    Object.assign(env, { APPDATA: profile, LOCALAPPDATA: profile, XDG_DATA_HOME: profile });
    const options = { cwd: ROOT, env, windowsHide: true, encoding: 'utf8', timeout: 300000, maxBuffer: 32 * 1024 * 1024 };
    const log = path.join(temp, 'godot.log');
    const fixture = path.join(temp, 'fixture.json');
    const extra = [];
    if (setup === 'userdir') extra.push(profile);
    else if (setup.startsWith('fixture:')) {
      const result = await spawnRunner(process.execPath, [path.join(__dirname, setup.slice(8)), fixture], { ...options, stdio: 'inherit' });
      if (result.error || result.status !== 0) throw result.error || new Error('Fixture failed for ' + script);
    } else if (setup !== '-') throw new Error('Unknown setup for ' + script + ': ' + setup);
    if (args !== '-') {
      for (const arg of args.split(/\s+/)) extra.push(arg.replace('{repo}', ROOT).replace('{fixture}', fixture));
    }
    const command = ['--headless', '--path', 'godot', '--log-file', log, '--script', 'res://' + script];
    if (extra.length) command.push('--', ...extra);
    const result = await spawnRunner(binary, command, options);
    const output = [result.stdout, result.stderr, fs.existsSync(log) ? fs.readFileSync(log, 'utf8') : ''].join('\n');
    if (result.error || result.status !== 0 || hasGodotFailure(output)) {
      throw new Error(script + ' failed (' + (result.error?.message || 'exit ' + result.status) + ')\n' + output.trim());
    }
    const skip = /^CI_CHECK_SKIPPED:(.*)$/m.exec(output);
    return skip ? 'SKIP ' + script + skip[1] : 'PASS ' + script;
  } finally {
    fs.rmSync(temp, { recursive: true, force: true, maxRetries: 3 });
  }
}

async function runPool(items, jobs, workerFn) {
  const count = Math.max(1, Math.min(jobs, items.length));
  let cursor = 0;
  const results = new Array(items.length);

  async function worker() {
    while (true) {
      const idx = cursor++;
      if (idx >= items.length) return;
      try {
        results[idx] = { message: await workerFn(items[idx], idx) };
      } catch (err) {
        const detail = err.message || String(err);
        const script = items[idx].script;
        results[idx] = { failed: true, message: detail.includes(script) ? detail : script + ': ' + detail };
      }
    }
  }

  await Promise.all(Array.from({ length: count }, () => worker()));
  return results;
}

function needsScratch(project = path.join(ROOT, 'godot')) {
  const cache = path.join(project, '.godot');
  const imports = path.join(cache, 'imported');
  if (!fs.existsSync(path.join(cache, 'global_script_class_cache.cfg')) || !fs.existsSync(imports)) return true;
  const files = new Set(fs.readdirSync(imports));
  for (const file of files) {
    const stem = /^(.+-[a-f0-9]{32})\.(?!md5$).+/.exec(file)?.[1];
    if (stem && files.has(stem + '.md5')) return false;
  }
  return true;
}

async function execute(plan, spawn = defaultSpawnAsync, locate = findGodot, print = console.log,
  scratch = plan.godot.length > 0 && process.platform === 'win32' && needsScratch()) {
  const spawnRunner = (cmd, args, opts) => Promise.resolve(spawn(cmd, args, opts));
  const failures = [];
  // The standing runner and scratch launcher print their own per-row verdicts.
  async function stage(label, exe, args) {
    try {
      const result = await spawnRunner(exe, args, {
        cwd: ROOT, env: rowEnv(), windowsHide: true, stdio: 'inherit',
      });
      if (result.error) throw result.error;
      if (result.status !== 0) throw new Error('exit ' + result.status);
      print('PASS ' + label);
    } catch (err) {
      const message = label + ' failed (' + err.message + ')';
      failures.push(message);
      print('FAIL ' + message);
    }
  }

  if (plan.prePushLint) {
    const lintAbs = path.isAbsolute(plan.prePushLint)
      ? plan.prePushLint
      : path.join(ROOT, plan.prePushLint);
    await stage('Pre-push lint', process.execPath, [lintAbs]);
  }

  if (plan.node.length) {
    // Keep the standing runner's baseline verdicts, fixture isolation and row timeouts.
    await stage('Standing checks', process.execPath, [path.join(__dirname, 'run_all_checks.js'),
      '--no-godot', '--only', plan.node.join(',')]);
  }

  if (!plan.godot.length) {
    if (plan.mode === 'smart' && plan.godotSummary && plan.godotSummary.totalRegistered > 0) {
      print(
        `SKIPPED COVERAGE: ${plan.godotSummary.skippedCount} of ${plan.godotSummary.totalRegistered} ` +
        'registered headless checks skipped (no impacted Godot checks selected; use --full for full suite).'
      );
    }
  } else {
    const binary = locate();
    const jobs = Math.max(1, Number(plan.jobs) || (plan.mode === 'smart' ? DEFAULT_JOBS : 1));
    if (!binary) {
      print('SKIP Godot not found. Set GODOT_EXE to run the headless checks.');
    } else if (scratch) {
      await stage('Scratch Godot checks', 'powershell.exe', ['-NoProfile', '-NonInteractive', '-ExecutionPolicy',
        'Bypass', '-File', path.join(ROOT, 'tools/ci/run_local_godot_check.ps1'), '-Worktree', ROOT,
        '-GodotExe', binary, '-Jobs', String(Math.min(64, jobs)), '-TimeoutSec', '300', '-UseManifest',
        '-Checks', plan.godot.map(c => 'res://' + c.script).join(',')]);
    } else {
      const messages = await runPool(plan.godot, jobs, check => runGameCheck(binary, check, spawnRunner));
      for (const { failed, message } of messages) {
        print(failed ? 'FAIL ' + message : message);
        if (failed) failures.push(message);
      }
    }
  }
  if (plan.godot.length && plan.mode === 'smart' && plan.godotSummary && plan.godotSummary.totalRegistered > 0) {
    print(
      `SKIPPED COVERAGE: ${plan.godotSummary.skippedCount} of ${plan.godotSummary.totalRegistered} ` +
      `registered headless checks not run in --smart mode ` +
      `(${plan.godotSummary.skippedCandidates} lower-ranked or over-budget candidates; use --full or CI for full suite).`
    );
  }
  if (failures.length) throw new Error(failures.join('\n'));
}

function parseIntArg(raw, name, fallback, min = 0) {
  if (raw === undefined) return fallback;
  const n = Number(raw);
  if (!Number.isInteger(n) || n < min) {
    throw new Error(`Invalid --${name}: ${raw} (expected integer >= ${min})`);
  }
  return n;
}

function main(argv, cwd = ROOT, run = execute, print = console.log) {
  const { values } = parseArgs({
    args: argv,
    options: {
      base: { type: 'string', default: 'origin/main' },
      smart: { type: 'boolean', default: false },
      full: { type: 'boolean', default: false },
      jobs: { type: 'string' },
      'max-checks': { type: 'string' },
      'budget-sec': { type: 'string' },
      'dry-run': { type: 'boolean' },
      json: { type: 'boolean' },
      'committed-only': { type: 'boolean' },
      'no-godot': { type: 'boolean' },
    },
  });

  if (values.smart && values.full) {
    throw new Error('Cannot combine --smart and --full');
  }
  const mode = values.full ? 'full' : 'smart';
  const jobs = parseIntArg(values.jobs, 'jobs', mode === 'smart' ? DEFAULT_JOBS : 1, 1);
  const maxChecks = parseIntArg(values['max-checks'], 'max-checks', DEFAULT_MAX_CHECKS, 1);
  const budgetSec = parseIntArg(values['budget-sec'], 'budget-sec', DEFAULT_BUDGET_SEC, 0);

  const files = changedFiles(values.base, values['committed-only'], cwd);
  const diffText = mode === 'smart' && files.length && !values['no-godot']
    ? changedDiff(values.base, values['committed-only'], cwd)
    : '';
  const plan = makePlan(files, {
    mode,
    noGodot: Boolean(values['no-godot']),
    jobs,
    maxChecks,
    budgetSec,
    diffText,
  });

  if (values.json) return print(JSON.stringify(plan, null, 2));

  print(`Mode: ${plan.mode} (jobs=${plan.jobs}${plan.mode === 'smart' ? `, max-checks=${maxChecks}, budget-sec=${budgetSec}` : ''})`);
  if (plan.prePushLint) print('Pre-push lint: ' + plan.prePushLint);
  print('Changed files (' + files.length + ') against ' + values.base);
  for (const file of files) print('  ' + file);
  print('Node standing checks (' + plan.node.length + ')');
  for (const name of plan.node) print('  ' + name);
  print('Godot headless checks (' + plan.godot.length + ')');
  for (const item of plan.godot) {
    const suffix = item.reasons && item.reasons.length
      ? ` (${item.seconds}s, score=${item.score}) - ${item.reasons.join('; ')}`
      : '';
    print(
      '  godot/' + item.script +
      (item.setup === '-' ? '' : ' [' + item.setup + ']') +
      (item.args === '-' ? '' : ' -- ' + item.args) +
      suffix
    );
  }
  if (plan.mode === 'smart' && plan.godotSummary && plan.godotSummary.totalRegistered > 0) {
    print(
      `Skipped coverage: ${plan.godotSummary.skippedCount} of ${plan.godotSummary.totalRegistered} ` +
      `registered headless checks (${plan.godotSummary.skippedCandidates} lower-ranked or over-budget candidates; ` +
      `est ~${plan.godotSummary.estimatedWallSec}s wall on ${plan.godotSummary.jobs} workers; use --full for all checks)`
    );
  }
  if (!values['dry-run'] && files.length) return run(plan);
}

if (require.main === module) {
  Promise.resolve()
    .then(() => {
      const argv = process.argv.slice(2);
      const status = relaunchNode22(argv);
      if (status === null) return main(argv);
      process.exitCode = status;
    })
    .catch(error => {
      console.error('FAIL: ' + (error && error.message ? error.message : String(error)));
      process.exitCode = 1;
    });
}

module.exports = {
  relaunchNode22,
  needsScratch,
  changedFiles,
  changedDiff,
  makePlan,
  hasGodotFailure,
  execute,
  main,
};
