'use strict';
// Issue 962: run an unchanged copy of the CLI against temporary fixture rows.
// The next row reads the redirected log while the suite is still running.
// Every *_tests.js in this folder is discovered by the standing checks.
const assert = require('assert');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { execFileSync, spawnSync } = require('child_process');
const { prepareTexts, runBlock } = require('./workflow_patch_fixture');
const { ROOT } = require('./run_all_checks');
const root = fs.mkdtempSync(path.join(os.tmpdir(), 'checks962 proof '));
const runner = path.join(root, 'contrib/opus/tools/run_all_checks.js');
const launchTimeout = process.platform === 'win32' ? 180000 : 60000;
const codex = fs.readFileSync(path.join(ROOT, 'tools/pc/codex_issue.bat'), 'utf8');
const write = (file, text) => {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, text);
};
write(runner, fs.readFileSync(path.join(__dirname, 'run_all_checks.js')));
write(path.join(path.dirname(runner), 'checks_baseline.json'), JSON.stringify({
  knownFindingsFailures: ['DEMO-1'], checksCeiling: 0, namingHardHits: 0,
}));
const failName = 'a_fixture_fail_tests';
const failFile = path.join(path.dirname(runner), failName + '.js');
const nextName = 'b_fixture_next_tests';
const lines = Array.from({ length: 20 }, (_, i) => 'fixture output ' + String(i + 1).padStart(2, '0'));
write(failFile,
  'console.log(' + JSON.stringify(lines.concat('FAIL: fixture reason').join('\n')) + ');\nprocess.exitCode = 7;\n');
write(path.join(path.dirname(runner), nextName + '.js'), `
const fs = require('fs'), assert = require('assert');
if (process.env.CHECKS962_VERIFY_LIVE === '1') {
  const log = fs.readFileSync(process.env.CHECKS962_LOG, 'utf8');
  const next = log.indexOf('Running ${nextName} ');
  assert(next >= 0);
  assert(/FAIL: ${failName} \\(\\d+\\.\\d{2} s\\) \\| FAIL: fixture reason/.test(log.slice(0, next)), log);
  for (let n = 1; n <= 20; n++) assert(log.indexOf('fixture output ' + String(n).padStart(2, '0')) < next && log.includes('fixture output ' + String(n).padStart(2, '0')), log);
  assert(!log.includes('check | result | seconds | detail'), log);
}
console.log('PASS: next fixture saw the live failure');
`);
// Two discovered harness fixtures join the explicit lane tools row (issue 4430).
const harnessRows = ['janitor_r505_tests', 'lane_tools_refresh_selftest', 'opus_job_head_tests'];
write(path.join(path.dirname(runner), 'janitor_r505_tests.js'), "console.log('PASS: harness fixture ran');\n");
write(path.join(path.dirname(runner), 'opus_job_head_tests.js'), "console.log('PASS ps1 fixtures: harness fixture ran');\n");
// Preloaded into a run, this gives either host the other one's platform branch.
// Load os first: it reads the platform once, and a claimed win32 would break os.tmpdir() on Linux.
const platformShim = path.join(root, 'platform-shim.js');
write(platformShim, "require('os');\nObject.defineProperty(process, 'platform', { value: process.env.CHECKS962_PLATFORM });\n");
const onPlatform = platform => ({ CHECKS962_PLATFORM: platform,
  NODE_OPTIONS: '--require ' + JSON.stringify(platformShim.replace(/\\/g, '/')) });
// Supply tiny successful rows and a known finding for the CLI's explicitly registered checks too.
// Discovery comes from the copied runner, so no real suite or Windows matrix runs here.
for (const c of require(runner).buildChecks()) {
  const file = path.join(root, c.file);
  if (fs.existsSync(file)) continue;
  if (c.kind === 'findings') {
    write(file, "console.log('FAIL DEMO-1 planted finding\\n1 tests, 0 pass, 1 fail');\nprocess.exitCode = 1;\n");
    continue;
  }
  write(file, 'console.log(' + JSON.stringify([
    'SUMMARY: 0 FAIL, 0 CHECK', 'naming_lint_game: 0 hard, 0 word',
    'PASS: fixture row',
  ].join('\n')) + ');\n');
}
let runs = 0;
function run(args, verifyLive = false, ci = false, env = {}) {
  const logFile = path.join(root, 'run-' + (++runs) + '.txt');
  const fd = fs.openSync(logFile, 'w');
  let result;
  try {
    result = spawnSync(process.execPath, [runner, ...args], {
      cwd: root, env: { ...process.env, CI: ci ? 'true' : '', CHECKS962_LOG: logFile, CHECKS962_VERIFY_LIVE: verifyLive ? '1' : '0', ...env },
      stdio: ['ignore', fd, fd], windowsHide: true, timeout: launchTimeout,
    });
  } finally { fs.closeSync(fd); }
  assert.ifError(result.error);
  return { status: result.status, output: fs.readFileSync(logFile, 'utf8') };
}
const full = run(['--json'], true);
assert.equal(full.status, 1, full.output);
const report = JSON.parse(fs.readFileSync(path.join(root, 'checks_report.json'), 'utf8'));
assert.deepEqual(report.filter(r => r.result === 'FAIL').map(r => r.check), [failName], full.output);
assert.equal(report[0].exitCode, 7);
assert.equal(report[0].output, lines.join('\n') + '\nFAIL: fixture reason\n');
assert(report.some(r => r.result === 'KNOWN'), full.output);
for (const row of report) {
  const live = row.result + ': ' + row.check + ' (' + row.seconds.toFixed(2) + ' s) | ' + row.detail;
  assert(full.output.includes(live), live);
  assert(full.output.indexOf(live) < full.output.indexOf('check | result | seconds | detail'), live);
  assert(full.output.includes(`${row.check} | ${row.result} | ${row.seconds.toFixed(2)} | ${row.detail}`));
}
// Issue 1739: a FAIL row's whole output is in the log, not only its first 15 lines.
assert.equal((full.output.match(new RegExp('FAIL ' + failName + ' output:', 'g')) || []).length, 1);
assert(full.output.includes('fixture output 16'), full.output);
assert(full.output.includes(lines[lines.length - 1]), full.output);
const onlyFail = run(['--only', failName]);
assert.equal(onlyFail.status, 1, onlyFail.output);
assert(!onlyFail.output.includes('Running ' + nextName));
const onlyPass = run(['--only', 'contrib/opus/tools/' + nextName + '.js']);
assert.equal(onlyPass.status, 0, onlyPass.output);
assert(!onlyPass.output.includes('Running ' + failName));
const fast = run(['--fast', '--json']);
assert.equal(fast.status, 0, fast.output);
const fastReport = JSON.parse(fs.readFileSync(path.join(root, 'checks_report.json'), 'utf8'));
for (const row of fastReport) assert(fast.output.includes(row.result + ': ' + row.check + ' (' + row.seconds.toFixed(2) + ' s) | ' + row.detail));
assert(fastReport.some(r => r.check === failName && r.result === 'SKIP' && r.detail === 'SKIP: fast'));
assert(fastReport.some(r => r.check === 'tree_handoff_test' && r.result === 'PASS'));
assert(!fastReport.some(r => r.check === 'nem_assign_enum'));
assert.equal(run(['--only', 'missing_fixture']).status, 1);
assert(require(runner).buildChecks().some(c => c.file === '.claude/hooks/guard.test.cjs'));

// Exercise the successful CLI exit with a real KNOWN row. On Windows feed that exit through the Codex check
// step too, with a stand-in watchdog and parity command so this fixture never starts the real suite or Godot.
write(failFile, "console.log('PASS: fixture repaired');\n");
write(path.join(path.dirname(runner), 'workflow_config_tests.js'), "console.log('PASS: existing row');\n");
if (process.platform === 'win32') {
  const bat = path.join(root, 'tools/pc/codex_issue.bat');
  write(bat, codex);
  for (const file of ['runner_common.ps1', 'run_timeout.ps1']) {
    fs.copyFileSync(path.join(ROOT, 'tools/pc', file), path.join(path.dirname(bat), file));
  }
  write(path.join(path.dirname(bat), 'tmo.bat'), [
    '@echo off',
    'if /i "%~2"=="%COMSPEC%" exit /b 0',
    '"%CHECKS962_NODE%" "%~3" --json --jobs 4',
    'exit /b %ERRORLEVEL%',
  ].join('\r\n') + '\r\n');
  const checked = spawnSync(process.env.ComSpec || 'cmd.exe', ['/d', '/s', '/c', `call "${bat}" checks "${root}"`], {
    cwd: root, env: { ...process.env, CHECKS962_NODE: process.execPath,
      PC_RUNNER_TEST: '1', PC_TEST_PROFILE_PLAYING: '', APPDATA: path.join(root, 'player-profile'),
      TEMP: root, TMP: root, TMPDIR: root }, windowsVerbatimArguments: true,
    encoding: 'utf8', windowsHide: true, timeout: launchTimeout,
  });
  assert.ifError(checked.error);
  const nodeLog = fs.readFileSync(path.join(root, 'checks_node.txt'), 'utf8');
  assert.equal(checked.status, 0, nodeLog + checked.stderr);
  assert.match(fs.readFileSync(path.join(root, 'result.txt'), 'utf8'), /checks: node exit 0, parity exit 0/);
} else {
  const checked = run(['--json', '--jobs', '4']);
  assert.equal(checked.status, 0, checked.output);
}
const accepted = JSON.parse(fs.readFileSync(path.join(root, 'checks_report.json'), 'utf8'));
assert(accepted.every(row => ['PASS', 'KNOWN'].includes(row.result)));
assert(accepted.some(row => row.result === 'PASS'));
assert(accepted.some(row => row.result === 'KNOWN' && row.detail.includes('DEMO-1')));

// Pin the tiny unsharded checkout. Only the PR registers the new explicit row.
const git = (...args) => execFileSync('git', ['-c', 'user.name=Fixture', '-c', 'user.email=test@example.invalid',
  '-c', 'commit.gpgsign=false', ...args], { cwd: root, encoding: 'utf8', stdio: 'pipe' }).trim();
const timings = path.join(root, 'tools/ci/standing_seconds.json');
const seconds = { [nextName]: 12, workflow_config_tests: 1 };
write(timings, JSON.stringify(seconds));
git('init', '-q');
git('add', 'contrib/opus/tools', 'tools/ci');
git('commit', '-qm', 'baseline');
const pin = git('rev-parse', 'HEAD');
git('clone', '-q', '.', 'trusted-main');
write(runner, "if (require.main !== module) throw Error('candidate runner imported');\n" +
  fs.readFileSync(runner, 'utf8').replace('  return checks;', "  add('tools/ci/new_explicit.js');\n  return checks;"));
write(path.join(root, 'tools/ci/new_explicit.js'), "console.log('PASS: new explicit row');\n");
seconds.new_explicit = 1;
write(timings, JSON.stringify(seconds));
git('add', 'contrib/opus/tools', 'tools/ci');
git('commit', '-qm', 'declare new explicit row');

// Exercise all four hosted CLI invocations and pass their outputs through the
// workflow's actual inventory and verifier, including the pinned waiver.
// Hosted CI is Linux, so each host takes that branch here. A harness row is skipped but never waived.
const suites = [];
const hostedSkips = [];
const reports = {};
for (const shard of ['1', '2', '3', '4']) {
  const output = path.join(root, 'suite' + shard);
  const args = ['--jobs', '4', '--standing-shard', shard, '--skip-rows', failName, '--json'];
  const result = run(args, false, true, { ...onPlatform('linux'), GITHUB_ACTIONS: 'true', SKIP_ROWS: failName, GITHUB_OUTPUT: output });
  assert.equal(result.status, 0, result.output);
  const rows = JSON.parse(fs.readFileSync(path.join(root, 'checks_report.json'), 'utf8'));
  assert(rows.length);
  const proof = rows.map(r => [r.check, r.check === failName]);
  hostedSkips.push(...rows.filter(r => r.result === 'SKIP').map(r => r.check));
  const preview = run(['--shard', shard, '--no-godot', '--dry-run', '--skip-rows', failName],
    false, true, { ...onPlatform('linux'), GITHUB_ACTIONS: 'true', SKIP_ROWS: failName });
  assert.equal(preview.status, 0, preview.output);
  assert.deepEqual(preview.output.trim().split(/\r?\n/).map(line => line.split(' | ').slice(0, 2)), rows.map(r =>
    [r.check, r.check === failName ? 'SKIP' : harnessRows.includes(r.check) ? 'SKIP (Linux CI)' : 'RUN']));
  reports['suite' + shard] = proof;
  for (const row of rows.filter(r => r.check === 'new_explicit')) assert.equal(row.result, 'PASS');
  assert.equal(fs.readFileSync(output, 'utf8').trim(), 'suite' + shard + '=' + JSON.stringify(proof));
  for (const row of rows) assert(result.output.includes(row.result + ': ' + row.check + ' ('));
  suites.push(...proof);
}
assert.deepEqual(hostedSkips.sort(), [failName, ...harnessRows].sort());
assert.deepEqual(suites.sort(), [...accepted.map(r => [r.check, r.check === failName]), ['new_explicit', false]].sort());
const workflow = prepareTexts().get('checks.yml');
const bash = process.platform === 'win32' ? path.join(process.env.ProgramFiles, 'Git/bin/bash.exe') : 'bash';
function step(name, env) {
  const result = spawnSync(bash, ['-e', '-c', runBlock(workflow, name, 10)], {
    cwd: root, encoding: 'utf8', timeout: 15000, env: { ...process.env, ...env },
  });
  assert.ifError(result.error);
  return result;
}
function coverage(omit, pass) {
  const output = path.join(root, 'inventory');
  write(output, '');
  const inventory = step('Record the trusted standing inventory', {
    PINNED_MAIN: pin, GITHUB_OUTPUT: output.replace(/\\/g, '/'), SKIP_ROWS: failName,
  });
  assert.equal(inventory.status, 0, inventory.stdout + inventory.stderr);
  const prepare = Object.fromEntries(fs.readFileSync(output, 'utf8').trim().split(/\r?\n/).map(line => line.split('=')));
  const outputs = Object.fromEntries(Object.entries(reports).map(([key, rows]) =>
    [key, JSON.stringify(rows.filter(([id]) => id !== omit))]));
  const verified = step('Verify prepared trees and exact standing coverage', { RESULTS: JSON.stringify({
    changes: { outputs: { merged_tree: git('rev-parse', 'HEAD^{tree}') } },
    prepare: { outputs: prepare }, 'standing-checks': { outputs },
  }) });
  assert.equal(verified.status, pass ? 0 : 1, verified.stdout + verified.stderr);
  if (!pass) assert.match(verified.stderr, /Standing rows or waivers differ from the plan/);
}
coverage(null, true);
const candidate = fs.readFileSync(runner, 'utf8');
for (const [id, time] of [['__proto__', 1], ['constructor', 1], ['new_explicit', 0]]) {
  write(runner, candidate.replace('new_explicit.js', id + '.js'));
  write(timings, JSON.stringify({ [nextName]: 12, workflow_config_tests: 1, [id]: time }));
  git('commit', '-qam', 'invalid timing for matching row ' + id);
  const error = 'Invalid standing declaration: ' + JSON.stringify(id);
  const cli = run(['--dry-run', '--jobs', '4', '--standing-shard', '1']);
  assert.equal(cli.status, 1, cli.output);
  assert(cli.output.includes(error), cli.output);
  const inventory = step('Record the trusted standing inventory', {
    PINNED_MAIN: pin, GITHUB_OUTPUT: 'invalid-inventory', SKIP_ROWS: failName,
  });
  assert.equal(inventory.status, 1, inventory.stderr);
  assert(inventory.stderr.includes(error), inventory.stderr);
}
write(runner, candidate);
console.log('PASS: CLI and trusted inventory reject reserved names and zero seconds');
delete seconds.new_explicit;
write(timings, JSON.stringify(seconds));
git('commit', '-qam', 'drop declaration only');
coverage(null, false);
seconds.new_explicit = 1;
delete seconds.workflow_config_tests;
write(timings, JSON.stringify(seconds));
git('rm', '-q', 'contrib/opus/tools/workflow_config_tests.js');
git('commit', '-qam', 'drop existing test and timing together');
coverage('workflow_config_tests', false);
console.log('PASS: explicit addition runs once, undeclared addition and deleted baseline test fail coverage');
for (const options of [['0'], ['5'], ['1', '--fast'], ['2', '--only', nextName], ['1', '--standing-shard', '2'], ['4', '--shard', '1']]) {
  assert.equal(run(['--dry-run', '--jobs', '4', '--standing-shard', ...options]).status, 1);
}

// Issue 4430: the same three rows skip only when CI is set and the host is not Windows.
for (const [platform, ci, result] of [['linux', true, 'SKIP'], ['linux', false, 'PASS'], ['win32', true, 'PASS'], ['win32', false, 'PASS']]) {
  const label = platform + (ci ? ' in CI' : ' without CI');
  const probe = run(['--only', [...harnessRows, nextName].join(','), '--json'], false, ci, onPlatform(platform));
  assert.equal(probe.status, 0, label + '\n' + probe.output);
  const rows = JSON.parse(fs.readFileSync(path.join(root, 'checks_report.json'), 'utf8'));
  assert.deepEqual(rows.map(r => [r.check, r.result]).sort(), [...harnessRows.map(name => [name, result]), [nextName, 'PASS']].sort(), label);
  if (result === 'SKIP') {
    for (const row of rows.filter(r => r.check !== nextName)) {
      assert.deepEqual([row.seconds, row.detail], [0, 'SKIP: Windows PC harness fixture (runs locally on Windows; Linux CI runs PC smoke subset per R597)']);
    }
  }
}
console.log('PASS: harness fixtures skip on Linux CI only, and stay unwaived in the standing proof');

const optional = require(runner).buildChecks().find(c => c.kind === 'optional');
write(path.join(root, optional.file), "console.error('Cannot find module: planted dependency'); process.exitCode = 1;\n");
const localMissing = run(['--only', optional.name]);
assert.equal(localMissing.status, 0, localMissing.output);
assert.match(localMissing.output, /SKIP: fixture_check/);
const ciMissing = run(['--only', optional.name], false, true);
assert.equal(ciMissing.status, 1, ciMissing.output);
assert.match(ciMissing.output, /FAIL: check could not run in CI: SKIP: Cannot find module/);

write(failFile, "console.log('PASS: static fixture'); console.log('SKIP fixture: no pwsh');\n");
const localSkip = run(['--only', failName]);
assert.equal(localSkip.status, 0, localSkip.output);
assert.match(localSkip.output, new RegExp('SKIP: ' + failName));
const ciSkip = run(['--only', failName], false, true);
assert.equal(ciSkip.status, 1, ciSkip.output);
assert.match(ciSkip.output, /FAIL: check could not run in CI: SKIP fixture: no pwsh/);

// #3515: only the hosted TraceSource startup crash warrants one whole fresh fixture.
const crash = [
  'Unhandled exception. System.IO.FileLoadException: The given assembly name was invalid.',
  "File name: 'System.Diagnostics.TraceSource, Version=10.0.0.0, Culture=neutral, PublicKeyToke??'",
  '   at System.Reflection.AssemblyNameParser.Parse(ReadOnlySpan`1 name)',
].join('\n');
function interruptedFixture(message, second, ci = true) {
  // Exercise the real parser's error reporting with a controlled pwsh result.
  const first = typeof message === 'string' ? `console.error(${JSON.stringify(message)}); process.exitCode = 1;` : `
    require('child_process').spawnSync = (_, args) => args.includes('-Command')
      ? { status: 0, stdout: '7.6.10' }
      : { status: null, signal: 'SIGABRT', ...${JSON.stringify(message)} };
    require(${JSON.stringify(path.join(__dirname, 'ps1_parse_tests.js'))});
  `;
  write(failFile, `
    const fs = require('fs'), marker = process.env.CHECKS962_LOG + '.attempt';
    if (fs.existsSync(marker)) { ${second} }
    else {
      fs.writeFileSync(marker, 'first');
      ${first}
    }
  `);
  const result = run(['--only', failName + ',' + nextName, '--json'], false, ci);
  const rows = JSON.parse(fs.readFileSync(path.join(root, 'checks_report.json'), 'utf8'));
  assert.deepEqual(rows.map(r => r.check), [failName, nextName]);
  const attempts = result.output.split('Running ' + failName + ' ').length - 1;
  return { ...result, row: rows[0], attempts };
}
const success = "console.log('PASS: fresh fixture completed');";
const recovered = interruptedFixture(crash, success);
assert.equal(recovered.status, 0, recovered.output);
assert.equal(recovered.row.result, 'PASS');
assert.strictEqual(recovered.attempts, 2);
assert.equal(recovered.row.previousAttempt.output.trim(), crash);
assert(recovered.output.lastIndexOf('Running ' + failName) > recovered.output.indexOf('PASS: ' + nextName));
const persistent = interruptedFixture(crash, `console.error(${JSON.stringify(crash)}); process.exitCode = 1;`);
assert.equal(persistent.status, 1, persistent.output);
assert.strictEqual(persistent.attempts, 2);
for (const second of ["console.log('SKIP fixture: no pwsh');", "throw Error('real assertion failure');"]) {
  const failed = interruptedFixture(crash, second);
  assert.equal(failed.status, 1, failed.output);
  assert.equal(failed.row.result, 'FAIL');
}
const abort = {
  stderr: crash + '\n   at System.Reflection.AssemblyName.ParseAsAssemblySpec(Char* pAssemblyName, Void* pAssemblySpec)',
  stdout: 'An error has occurred that was not properly handled. Additional information is shown below. The PowerShell process will exit.',
};
const parsed = interruptedFixture(abort, success);
assert.equal(parsed.status, 0, parsed.output);
assert.strictEqual(parsed.attempts, 2);
assert.equal(parsed.row.previousAttempt.output.trim(), 'pwsh exited (SIGABRT):\n' + abort.stderr + '\n' + abort.stdout);
for (const message of [
  'pwsh missing', 'AssertionError: cleanup failed', 'FAIL: another check failed\n' + crash,
  crash.replace('TraceSource', 'Other'), crash.split('\n').reverse().join('\n'),
  crash + '\nParserError: Missing closing } in statement block.',
  crash + '\nSystem.IO.FileNotFoundException: Could not find file script.ps1',
  'Error: ENOENT: no such file or directory\n' + crash,
  crash + '\nAssertionError [ERR_ASSERTION]: cleanup failed',
  crash + '\nTypeError: bad input', crash + '\nSyntaxError: unexpected token',
  crash + '\n    at Object.<anonymous> (test.js:1:1)',
  { ...abort, stdout: 'PARSE|broken.ps1|1|2|Unexpected token' },
  { ...abort, stderr: abort.stderr.padEnd(450) + '\nError: independent failure' },
  { ...abort, stderr: abort.stderr.replace('ParseAsAssemblySpec', 'Other') },
  null, // pure crash outside CI
]) {
  const result = interruptedFixture(message ?? crash, success, message !== null);
  assert.equal(result.status, 1, result.output);
  assert.equal(result.row.result, 'FAIL');
  assert.strictEqual(result.attempts, 1);
  assert(!result.row.previousAttempt);
}
const windowsOnly = 'tools/pc/g2_export_selftest.js';
const windowsMessage = 'SKIP: playtest export fixture needs Windows cmd.exe';
write(path.join(root, windowsOnly), 'console.log(' + JSON.stringify(windowsMessage) + ');\n');
const ciWindows = run(['--only', windowsOnly], false, true);
assert.equal(ciWindows.status, process.platform === 'win32' ? 1 : 0, ciWindows.output);
const { windowsSkipAllowed } = require(runner);
assert.equal(windowsSkipAllowed(windowsOnly, windowsMessage, 'linux'), true);
assert.equal(windowsSkipAllowed(windowsOnly, windowsMessage + '\nSKIP no pwsh', 'linux'), false);

const work = fs.readFileSync(path.join(ROOT, 'tools/pc/work_issue.bat'), 'utf8');
assert(/call :smoke/.test(codex));
assert(/checks-run "%O%" codex_issue\.bat\s+manual/.test(codex));
assert(/checks-run "%O%" work_issue\.bat/.test(work));
assert(/call "%TP%tmo\.bat" 5400 node contrib\\opus\\tools\\run_all_checks\.js/.test(codex));
assert(/call "%TP%tmo\.bat" 1500 "%COMSPEC%" \/c tools\\pc\\parity\.bat/.test(codex));
assert(!/run_all_checks\.js|parity\.bat/.test(work), 'Workhorse must not run the full suite after jobs');
// Issue 1739: rows never inherit the lane runner's job variables, but keep PATH, TEMP and the GPU lane.
const { rowEnv, usesPcFixtures, fixtureEnv, fixtureParent, buildChecks, LINUX_CI_WINDOWS_HARNESS_SKIPS, linuxCiHarnessSkip } = require(path.join(__dirname, 'run_all_checks.js'));
const leaked = rowEnv({ PATH: 'p', TEMP: 't', PC_GPU_LANE: 'C', PC_RUN_TEMP: 'x', PC_RUN_SCRATCH: 'x', PC_RUNNER_LOCKED_ISSUE: '1693',
  CODEX_MODEL: 'gpt-6.2-astra', CODEX_LOCKED_REPO: 'r', WORK_LOCKED_REPO: 'r', TMO_REPO: 'r', CHECKS_OK: '0', PC_WAIT_FOR: 'w' });
assert.deepEqual(leaked, { PATH: 'p', TEMP: 't', PC_GPU_LANE: 'C' });
const rows = new Map(buildChecks().map(c => [c.name, c]));
assert.equal(rows.get('opus_job_head_tests').timeout, process.platform === 'win32' ? 300 : 600);
assert.equal(rows.get('waiter_loop_tests').timeout, process.platform === 'win32' ? 300 : 600);
for (const name of ['runner_job_tests', 'lane_tools_refresh_selftest', 'prune_relay_branches_tests',
  'relay_push_tests', 'runner_selftest', 'pc_jobs_1194_tests']) assert(usesPcFixtures(rows.get(name)), name);
assert.equal(LINUX_CI_WINDOWS_HARNESS_SKIPS.size, 18);
for (const name of LINUX_CI_WINDOWS_HARNESS_SKIPS) {
  assert(rows.has(name) && !rows.get(name).gate, name + ' must be a real row and not a gate');
  assert.match(linuxCiHarnessSkip(name, { CI: 'true' }, 'linux'), /^SKIP: Windows PC harness fixture /, name);
  for (const [env, platform] of [[{ CI: 'true' }, 'win32'], [{}, 'win32'], [{}, 'linux'], [{ CI: '' }, 'linux']]) {
    assert.equal(linuxCiHarnessSkip(name, env, platform), '', name + ' must run on ' + platform + ' with ' + JSON.stringify(env));
  }
}
// The fast PC smoke rows stay on hosted Linux.
for (const name of ['job_bat_lint_tests', 'job_bat_lint', 'pc_ephemeral_lint', 'gpu_slots_tests', 'review_verdict_tests',
  'pr_preflight_tests', 'prepush_check_tests', 'ci_plan_tests', 'ci_false_red_3050_tests', 'godot_shard_tests',
  'auto_pr_body_tests', 'run_all_checks_live_tests', 'workflow_config_tests', 'workflow_trust_tests', 'ps1_parse_tests',
  'gpu_queue_tests', 'setup_disk_tests', 'overnight_export_tests', 'board_events_review_tests', 'pc_jobs_1194_tests',
  'where_ryan_plays_tests']) {
  assert(rows.has(name), name);
  assert.equal(linuxCiHarnessSkip(name, { CI: 'true' }, 'linux'), '', name + ' must run on hosted Linux');
}
const a = fs.mkdtempSync(path.join(root, 'a-')), b = fs.mkdtempSync(path.join(root, 'b-'));
assert.equal(fixtureParent({ PC_RUN_TEMP: root, PC_RUN_SCRATCH: a }, a), root);
assert.equal(fixtureParent({ PC_RUN_TEMP: b, PC_RUN_SCRATCH: a }, a), a);
const live = { PATH: 'p', temp: 'live', TMP: 'live', TMPDIR: 'live', PC_RUN_SCRATCH: 'live', PC_GPU_LANE: 'C',
  USERPROFILE: 'live', GIT_DIR: 'live', PC_TEST_GH_DB: 'live', O: 'live', BOARD: 'live' };
const first = fixtureEnv(live, a), second = fixtureEnv(live, b);
assert.equal(first.TEMP, path.join(a, 't'));
assert.equal(first.TEMP, first.TMP);
assert.equal(first.TEMP, first.TMPDIR);
assert.equal(first.PC_GPU_LANE, 'C');
assert(!['O', 'BOARD', 'GIT_DIR', 'PC_RUN_SCRATCH', 'PC_TEST_GH_DB', 'temp'].some(name => name in first));
assert.notEqual(first.USERPROFILE, second.USERPROFILE);
assert.notEqual(first.TEMP, second.TEMP);
console.log('PASS: live failures precede the next row; table and JSON agree; PASS with reasoned KNOWN rows exits 0; FAIL exits 1; Codex keeps the manual full-suite entry point');
console.log('Evidence: ' + root);
