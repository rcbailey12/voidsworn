#!/usr/bin/env node
'use strict';
// Refs #4013. Node 22, from any directory. Both preview modes run Git only.
// node contrib/opus/tools/prepush_check.js [--base origin/main] [--committed-only] [--no-godot] [--dry-run | --json]
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { parseArgs } = require('node:util');
const { execFileSync, spawnSync } = require('node:child_process');
const { ROOT, buildChecks, selectionSkips, rowEnv } = require('./run_all_checks');
const { select, localGameChecks } = require('../../../tools/ci/select_checks');

function changedFiles(base, committedOnly, cwd = ROOT) {
  const git = (...args) => execFileSync('git', args, {
    cwd, encoding: 'utf8', windowsHide: true, maxBuffer: 32 * 1024 * 1024,
  });
  const tip = git('rev-parse', '--verify', '--end-of-options', base + '^{commit}').trim();
  const merge = git('merge-base', tip, 'HEAD').trim();
  // Keep both sides of a move across areas. NUL separation preserves spaces and non-ASCII paths.
  const diff = (...refs) => git('diff', '--name-only', '--no-renames', '-z', ...refs, '--');
  let names = diff(merge + '..HEAD');
  if (!committedOnly) {
    names += diff('--cached', 'HEAD') + diff() + git('ls-files', '--others', '--exclude-standard', '-z');
  }
  return [...new Set(names.split('\0').filter(Boolean))].sort();
}

function makePlan(files, noGodot = false) {
  if (!files.length) return { files, node: [], godot: [] };
  const checks = buildChecks();
  const skips = selectionSkips(checks, select(files, true).skipRows.join(','));
  return {
    files,
    node: checks.filter(c => !skips.has(c.name)).map(c => c.name),
    godot: noGodot ? [] : localGameChecks(files),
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

function runGameCheck(binary, { script, setup, args }, spawn) {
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
      const result = spawn(process.execPath, [path.join(__dirname, setup.slice(8)), fixture], { ...options, stdio: 'inherit' });
      if (result.error || result.status !== 0) throw result.error || new Error('Fixture failed for ' + script);
    } else if (setup !== '-') throw new Error('Unknown setup for ' + script + ': ' + setup);
    if (args !== '-') {
      for (const arg of args.split(/\s+/)) extra.push(arg.replace('{repo}', ROOT).replace('{fixture}', fixture));
    }
    const command = ['--headless', '--path', 'godot', '--log-file', log, '--script', 'res://' + script];
    if (extra.length) command.push('--', ...extra);
    const result = spawn(binary, command, options);
    const output = [result.stdout, result.stderr, fs.existsSync(log) ? fs.readFileSync(log, 'utf8') : ''].join('\n');
    if (result.error || result.status !== 0 || /SCRIPT ERROR|Parse Error/i.test(output)) {
      throw new Error(script + ' failed (' + (result.error?.message || 'exit ' + result.status) + ')\n' + output.trim());
    }
    const skip = /^CI_CHECK_SKIPPED:(.*)$/m.exec(output);
    return skip ? 'SKIP ' + script + skip[1] : 'PASS ' + script;
  } finally {
    fs.rmSync(temp, { recursive: true, force: true, maxRetries: 3 });
  }
}

function execute(plan, spawn = spawnSync, locate = findGodot, print = console.log) {
  if (plan.node.length) {
    // Keep the standing runner's baseline verdicts, fixture isolation and row timeouts.
    const result = spawn(process.execPath, [path.join(__dirname, 'run_all_checks.js'),
      '--no-godot', '--only', plan.node.join(',')], {
      cwd: ROOT, env: rowEnv(), windowsHide: true, stdio: 'inherit',
    });
    if (result.error || result.status !== 0) throw result.error || new Error('Standing checks failed');
  }
  if (!plan.godot.length) return;
  const binary = locate();
  if (!binary) return print('SKIP Godot not found. Set GODOT_EXE to run the headless checks.');
  for (const check of plan.godot) print(runGameCheck(binary, check, spawn));
}

function main(argv, cwd = ROOT, run = execute, print = console.log) {
  const { values } = parseArgs({ args: argv, options: {
    base: { type: 'string', default: 'origin/main' },
    'dry-run': { type: 'boolean' }, json: { type: 'boolean' },
    'committed-only': { type: 'boolean' }, 'no-godot': { type: 'boolean' },
  } });
  const files = changedFiles(values.base, values['committed-only'], cwd);
  const plan = makePlan(files, values['no-godot']);
  if (values.json) return print(JSON.stringify(plan, null, 2));
  print('Changed files (' + files.length + ') against ' + values.base);
  for (const file of files) print('  ' + file);
  print('Node standing checks (' + plan.node.length + ')');
  for (const name of plan.node) print('  ' + name);
  print('Godot headless checks (' + plan.godot.length + ')');
  for (const { script, setup, args } of plan.godot) {
    print('  godot/' + script + (setup === '-' ? '' : ' [' + setup + ']') + (args === '-' ? '' : ' -- ' + args));
  }
  if (!values['dry-run'] && files.length) run(plan);
}

if (require.main === module) {
  try { main(process.argv.slice(2)); }
  catch (error) { console.error('FAIL: ' + error.message); process.exitCode = 1; }
}

module.exports = { changedFiles, makePlan, execute, main };
