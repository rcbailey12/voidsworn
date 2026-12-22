'use strict';
// Exercise the tracked launcher with a temporary engine and local origin on PS 5.1 and pwsh.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync, spawnSync } = require('node:child_process');
const { createHash } = require('node:crypto');
function diagnostics({ status, signal, stdout, stderr, error }) {
  return ['status=' + status, 'signal=' + signal, 'error=' + (error?.stack || error || '<none>'),
    'stdout=' + (stdout || '<empty>'), 'stderr=' + (stderr || '<empty>')].join('\n');
}
assert.match(diagnostics({ status: null, signal: 'SIGKILL', error: 'interrupted' }),
  /status=null\nsignal=SIGKILL\nerror=interrupted\nstdout=<empty>\nstderr=<empty>/);
const windows = process.platform === 'win32';
const shell = windows ? 'powershell.exe' : 'pwsh';
const ps = ['-NoProfile', '-NonInteractive', ...(windows ? ['-ExecutionPolicy', 'Bypass'] : [])];
const probe = spawnSync(shell, [...ps, '-Command', '$PSVersionTable.PSVersion.ToString()'],
  { encoding: 'utf8', windowsHide: true });
if (probe.error || probe.status !== 0) throw new Error(shell + ' required: ' + diagnostics(probe));
const root = path.resolve(__dirname, '../../..');
const inputs = require('./sparse_check_inputs')(root);
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'vs runner '));
const repo = path.join(tmp, 'repo');
const runner = 'tools/ci/run_local_godot_check.ps1';
const fake = path.join(tmp, 'Fake Godot.exe');
const cache = path.join(tmp, 'donor/.godot');
const scratch = path.join(tmp, 'scratch');
const opts = { cwd: repo, windowsHide: true, encoding: 'utf8', timeout: 30000,
  env: { ...process.env, TEMP: scratch, TMP: scratch, NO_COLOR: '1', VS_DONOR_CACHE: '', RECEIPT: path.join(tmp, 'receipt') } };
const git = (...args) => execFileSync('git', args, opts).trim();
const put = (file, text) => {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, text);
};
const md5 = value => createHash('md5').update(value).digest('hex');
const stem = asset => asset + '-' + md5('res://' + asset);
function makeCache(dir, label) {
  put(path.join(dir, 'global_script_class_cache.cfg'), 'list=[]');
  put(path.join(dir, 'imported/texture'), 'warm');
  put(path.join(dir, 'origin.txt'), label);
  put(path.join(dir, '../art.png.import'), 'remap');
  put(path.join(dir, '../pinned.png.import'), 'wrong');
  for (const asset of ['art.png', 'pinned.png']) {
    put(path.join(dir, 'imported', stem(asset) + '.md5'), 'source_md5="' + md5('art') + '"\n');
    put(path.join(dir, 'imported', stem(asset) + '.ctex'), 'texture');
  }
}
function run(mode, checks, expected, extra = [], donor = cache) {
  const args = [...ps, '-File', runner, ...mode, '-GodotExe', fake, ...(donor ? ['-DonorCache', donor] : []),
    '-Checks', checks.split(',').map(c => 'res://test/' + c + '.gd').join(','), ...extra];
  const result = spawnSync(shell, args, opts);
  const detail = diagnostics(result);
  if (result.error || result.signal || result.status === null) throw new Error(detail);
  const out = result.stdout + result.stderr;
  assert.equal(result.status === 0, expected === 'PASS', detail);
  assert.match(out, new RegExp(expected, 'i'), detail);
  assert.deepEqual(fs.readdirSync(scratch).filter(x => x.startsWith('vs_local_check_')), [], detail);
  for (const [, dir] of out.matchAll(/^Scratch (.+)$/gm)) assert(!fs.existsSync(dir.trim()), dir);
  return out;
}

function windowsFixtures() {
  // Reproduce a shell where Git for Windows shadows the system tar.
  const gitBin = path.join(process.env.ProgramFiles, 'Git/usr/bin');
  const pathKey = Object.keys(opts.env).find(k => k.toUpperCase() === 'PATH');
  if (fs.existsSync(path.join(gitBin, 'tar.exe'))) opts.env[pathKey] = gitBin + ';' + opts.env[pathKey];

  // The fake engine checks the CMD quoting, remaps, profile and project isolation itself.
  put(path.join(tmp, 'fake.cs'), String.raw`
using System;
using System.IO;
using System.Threading;
public class Engine {
  public static int Main(string[] args) {
    string receipt = Environment.GetEnvironmentVariable("RECEIPT");
    // When invoked as the test's taskkill.exe, let the fake engine exit first.
    if (args[0] == "/PID") {
      using (var child = System.Diagnostics.Process.GetProcessById(int.Parse(args[1]))) {
        File.WriteAllText(receipt + ".release", args[1]);
        if (!child.WaitForExit(5000)) return 2;
      }
      File.WriteAllText(receipt + ".exited", args[1]);
      Console.Error.WriteLine("ERROR: The process was not found.");
      return 128;
    }
    string project = args[2], check = args[4], profile = Environment.GetEnvironmentVariable("APPDATA");
    string temp = Environment.GetEnvironmentVariable("TEMP");
    if (Environment.GetEnvironmentVariable("TMP") != temp ||
        Path.GetDirectoryName(temp) != Path.Combine(Environment.CurrentDirectory, "godot_checks", "xdg") ||
        profile != Path.Combine(temp, "voidsworn-onboarding-" + Path.GetFileName(temp), "profile")) return 20;
    if (args[0] != "--headless" || args[1] != "--path" || args[3] != "--script" ||
        Array.IndexOf(args, "--import") >= 0 || !profile.Contains("vs_local_check_") ||
        !project.StartsWith(Environment.CurrentDirectory + "\\") ||
        Environment.GetEnvironmentVariable("LOCALAPPDATA") != profile ||
        Environment.GetEnvironmentVariable("XDG_DATA_HOME") != profile ||
        File.ReadAllText(project + "/.godot/imported/texture") != "warm" ||
        File.ReadAllText(project + "/art.png.import") != "remap" ||
        File.ReadAllText(project + "/pinned.png.import") != "tracked") return 17;
    File.WriteAllText(project + "/.godot/imported/texture", "warm");
    File.WriteAllText(project + "/created", "temp");
    Console.WriteLine("PROFILE " + profile);
    Console.WriteLine("DONOR " + File.ReadAllText(project + "/.godot/origin.txt"));
    Console.WriteLine("SOURCE " + File.ReadAllText(project + "/" + check.Substring(6)));
    if (check.EndsWith("good.gd")) Console.WriteLine("pass without script errors (expected FAIL diagnostic)");
    if (check.EndsWith("profile.gd") && (args.Length != 9 || args[7] != "--" || args[8] != profile)) return 18;
    if (check.EndsWith("args.gd") && (args.Length != 10 || args[7] != "--" || args[8] != "run" || args[9] != "2")) return 19;
    if (check.EndsWith("script.gd")) Console.Error.WriteLine("SCRIPT ERROR: broken");
    if (check.EndsWith("log.gd")) File.WriteAllText(args[6], "SCRIPT ERROR: log only");
    if (check.EndsWith("skip.gd")) Console.WriteLine("CI_CHECK_SKIPPED: no fixture");
    if (check.EndsWith("parse.gd")) Console.WriteLine("Parse Error: broken");
    if (check.EndsWith("fail.gd")) Console.Error.WriteLine("FAIL: broken");
    if (check.EndsWith("indented.gd")) Console.Error.WriteLine("  FAIL: hull is wrong");
    if (check.EndsWith("summary.gd")) Console.WriteLine("check: FAIL (1)");
    if (check.EndsWith("nonzero.gd")) return 7;
    if (check.EndsWith("slow.gd")) {
      File.WriteAllText(receipt, System.Diagnostics.Process.GetCurrentProcess().Id.ToString());
      for (int i = 0; i < 400 && !File.Exists(receipt + ".release"); ++i) Thread.Sleep(50);
    }
    return 0;
  }
}`);
  execFileSync(shell, [...ps, '-Command',
    'Add-Type -Path ../fake.cs -OutputAssembly "../Fake Godot.exe" -OutputType ConsoleApplication'], opts);
}

function unixFixtures() {
  // Only replace the Windows copy utility and the engine. Git, tar, pwsh,
  // profile creation, log classification and cleanup run as in the launcher.
  opts.env.PATH = tmp + path.delimiter + opts.env.PATH;
  const copy = path.join(tmp, 'robocopy.exe');
  put(copy, `#!/usr/bin/env node
const fs = require('node:fs'), path = require('node:path');
const [src, dest, ...args] = process.argv.slice(2);
const excluded = args.slice(args.indexOf('/XD') + 1);
try {
  fs.cpSync(src, dest, { recursive: true, filter: p => p === src ||
    (!excluded.includes(path.basename(p)) && !fs.lstatSync(p).isSymbolicLink()) });
} catch (e) { console.error(e); process.exit(8); }
`);
  put(fake, `#!/usr/bin/env node
const fs = require('node:fs'), path = require('node:path'), assert = require('node:assert/strict');
const args = process.argv.slice(2);
const project = args[2], check = args[4], profile = process.env.APPDATA;
const extra = check.endsWith('profile.gd') ? ['--', profile] : check.endsWith('args.gd') ? ['--', 'run', '2'] : [];
assert.deepEqual(args, ['--headless', '--path', path.join(process.cwd(), 'godot'),
  '--script', check, '--log-file', path.join(profile, 'godot.log'), ...extra]);
const temp = process.env.TEMP;
assert.equal(process.env.TMP, temp);
assert.equal(path.dirname(temp), path.join(process.cwd(), 'godot_checks/xdg'));
assert.equal(profile, path.join(temp, 'voidsworn-onboarding-' + path.basename(temp), 'profile'));
assert.equal(process.env.LOCALAPPDATA, profile);
assert.equal(process.env.XDG_DATA_HOME, profile);
const read = file => fs.readFileSync(path.join(project, file), 'utf8');
assert.equal(read('.godot/imported/texture'), 'warm');
assert.equal(read('art.png.import'), 'remap');
assert.equal(read('pinned.png.import'), 'tracked');
fs.writeFileSync(path.join(project, 'created'), 'temp');
console.log('PROFILE ' + profile);
console.log('DONOR ' + read('.godot/origin.txt'));
console.log('SOURCE ' + read(check.slice(6)));
if (check.endsWith('good.gd')) console.log('pass without script errors (expected FAIL diagnostic)');
if (check.endsWith('script.gd')) console.error('SCRIPT ERROR: broken');
if (check.endsWith('log.gd')) fs.writeFileSync(args[6], 'SCRIPT ERROR: log only');
if (check.endsWith('skip.gd')) console.log('CI_CHECK_SKIPPED: no fixture');
if (check.endsWith('parse.gd')) console.log('Parse Error: broken');
if (check.endsWith('fail.gd')) console.error('FAIL: broken');
if (check.endsWith('indented.gd')) console.error('  FAIL: hull is wrong');
if (check.endsWith('summary.gd')) console.log('check: FAIL (1)');
if (check.endsWith('nonzero.gd')) process.exitCode = 7;
`);
  for (const file of [copy, fake]) fs.chmodSync(file, 0o755);
}

try {
  fs.mkdirSync(scratch);
  put(path.join(repo, runner), inputs.read(path.join(root, runner)));
  execFileSync(shell, [...ps, '-Command',
    '$errors = $null; [void][System.Management.Automation.Language.Parser]::ParseFile(' +
    '(Resolve-Path "' + runner + '").Path, [ref]$null, [ref]$errors); if ($errors) { throw ($errors -join "`n") }'], opts);
  makeCache(cache, 'explicit');
  put(path.join(repo, 'godot/project.godot'), 'project');
  put(path.join(repo, 'godot/art.png'), 'art');
  put(path.join(repo, 'godot/pinned.png'), 'art');
  put(path.join(repo, 'godot/pinned.png.import'), 'tracked');
  put(path.join(repo, 'godot/tools/ci/godot_checks.txt'),
    'headless|test/profile.gd|userdir|-|profile\nheadless|test/args.gd|-|run 2|args\n');
  put(path.join(repo, 'godot/ignored/.gdignore'), '');
  put(path.join(repo, 'godot/ignored/no-remap.png'), 'ignored');
  for (const name of ['good', 'second', 'script', 'parse', 'fail', 'nonzero', 'slow', 'profile', 'args', 'log', 'skip',
    'indented', 'summary'])
    put(path.join(repo, 'godot/test', name + '.gd'), 'archive');
  if (windows) windowsFixtures();
  else unixFixtures();
  git('init', '-q');
  git('config', 'user.email', 'fixture@example.invalid');
  git('config', 'user.name', 'Fixture');
  git('add', '.');
  git('commit', '-qm', 'Fixture');
  const sha = git('rev-parse', 'HEAD');
  git('init', '--bare', '-q', '../origin.git');
  git('remote', 'add', 'origin', path.join(tmp, 'origin.git'));
  git('push', '-q', 'origin', 'HEAD:refs/heads/main');
  // Both fake engines echo the source. flash_verdict_check passes when a bad flash is rejected.
  const expectedDiagnostics = ['  ok   a core living 0.8 s: FAIL (expected)',
    'PASS rejected input: FAIL (expected)', '  SKIP unavailable case: FAIL (expected)'];
  put(path.join(repo, 'godot/test/good.gd'), ['worktree', ...expectedDiagnostics].join('\n'));
  put(path.join(repo, 'godot/test/plain.gd'), 'worktree\n  FAIL something');
  put(path.join(repo, 'godot/test/count.gd'), 'worktree\nsummary: FAIL 1');
  const worker = ['-Worktree', repo], review = ['-Head', sha];
  const before = git('status', '--porcelain');
  const out = run(review, 'good,second', 'PASS', ['-Jobs', '2']);
  assert.match(out, /Verified and archived/);
  assert.match(out, /missing=0 stale=0/);
  assert.equal(out.match(/SOURCE archive/g)?.length, 2);
  assert.equal(new Set(out.match(/PROFILE .+/g)).size, 2);
  assert.match(run(worker, 'good', 'PASS'), /SOURCE worktree/);
  run(worker, 'profile,args', 'PASS', ['-UseManifest']);
  assert.equal(before, git('status', '--porcelain'));
  assert.equal(fs.readFileSync(path.join(cache, 'imported/texture'), 'utf8'), 'warm');
  const verdicts = run(worker, 'script,parse,fail,nonzero,indented,summary,plain,count,good', '8 Godot check');
  for (const name of ['script', 'parse', 'fail', 'indented', 'summary', 'plain', 'count']) {
    assert(verdicts.includes('FAIL res://test/' + name + '.gd (exit 0)'), name);
  }
  for (const line of expectedDiagnostics) assert(verdicts.includes(line), line);
  assert.match(verdicts, /pass without script errors/);
  assert.match(verdicts, /PASS res:\/\/test\/good\.gd/);
  run(worker, 'script', 'SCRIPT ERROR');
  if (windows) {
    assert.match(run(worker, 'slow,second', 'Timeout after', ['-TimeoutSec', '5']), /PASS res:\/\/test\/second/);
    assert.throws(() => process.kill(Number(fs.readFileSync(opts.env.RECEIPT)), 0), { code: 'ESRCH' });

    // PS 5.1 can throw on native stderr even with 2>$null. Force the exit race without relying on timing.
    fs.copyFileSync(fake, path.join(tmp, 'taskkill.exe'));
    const key = Object.keys(opts.env).find(k => k.toUpperCase() === 'PATH');
    const saved = opts.env[key];
    try {
      opts.env[key] = tmp + path.delimiter + saved;
      const race = run(worker, 'slow,second', '1 Godot check', ['-TimeoutSec', '5']);
      assert.equal(fs.readFileSync(opts.env.RECEIPT + '.exited', 'utf8'), fs.readFileSync(opts.env.RECEIPT, 'utf8'));
      assert.match(race, /FAIL res:\/\/test\/slow\.gd Timeout after 5 seconds/);
      assert.match(race, /PASS res:\/\/test\/second\.gd/);
    } finally { opts.env[key] = saved; }
  }
  const mixed = run(worker, 'missing,log,skip,second', '2 Godot check');
  assert.match(mixed, /Missing check/);
  assert.match(mixed, /SCRIPT ERROR: log only/);
  assert.match(mixed, /SKIP res:\/\/test\/skip/);
  assert.match(mixed, /PASS res:\/\/test\/second/);
  run(worker, '../bad', 'Invalid check path');
  run(worker, 'good', 'warm donor', [], path.join(tmp, 'empty'));
  // Issue 4297: importer="keep" under [remap] intentionally produces zero .godot/imported/ outputs;
  // Test-WarmCache must accept a fresh donor cache without them while still rejecting missing non-keep assets
  // and files where importer="keep" appears only outside [remap] (such as under [params]).
  put(path.join(repo, 'godot/hud_keep.svg'), '<svg/>');
  put(path.join(repo, 'godot/hud_keep.svg.import'), '[remap]\n\nimporter="keep"\n');
  try {
    const keepOut = run(worker, 'good', 'PASS');
    assert.match(keepOut, /missing=0 stale=0/, keepOut);
    put(path.join(repo, 'godot/missing_normal.svg'), '<svg/>');
    try {
      assert.doesNotMatch(run(worker, 'good', 'missing=1 stale=0'), /SOURCE worktree/);
    } finally {
      fs.unlinkSync(path.join(repo, 'godot/missing_normal.svg'));
    }
    put(path.join(repo, 'godot/params_keep.svg'), '<svg/>');
    put(path.join(repo, 'godot/params_keep.svg.import'), '[remap]\nimporter="texture"\n[params]\nimporter="keep"\n');
    try {
      assert.doesNotMatch(run(worker, 'good', 'missing=1 stale=0'), /SOURCE worktree/);
    } finally {
      fs.unlinkSync(path.join(repo, 'godot/params_keep.svg'));
      fs.unlinkSync(path.join(repo, 'godot/params_keep.svg.import'));
    }
  } finally {
    fs.unlinkSync(path.join(repo, 'godot/hud_keep.svg'));
    fs.unlinkSync(path.join(repo, 'godot/hud_keep.svg.import'));
  }
  const stale = path.join(tmp, 'stale/.godot');
  makeCache(stale, 'stale');
  put(path.join(stale, 'imported', stem('art.png') + '.md5'), 'source_md5="' + md5('old') + '"\n');
  fs.unlinkSync(path.join(stale, 'imported', stem('pinned.png') + '.md5'));
  put(path.join(repo, 'godot/new.png'), 'new');
  assert.doesNotMatch(run(worker, 'good', 'missing=2 stale=1', [], stale), /SOURCE worktree/);
  fs.unlinkSync(path.join(repo, 'godot/new.png'));
  put(path.join(stale, 'imported', stem('art.png') + '.md5'), 'source_md5="invalid"');
  run(worker, 'good', 'missing=1 stale=1', [], stale);
  run(worker, 'good', 'Jobs', ['-Jobs', '0']);
  run(worker, 'good', 'TimeoutSec', ['-TimeoutSec', '0']);
  run([...worker, ...review], 'good', 'parameter set');
  run(['-Head', 'HEAD'], 'good', 'pattern');
  git('commit', '--allow-empty', '-qm', 'Unpublished');
  const rejected = run(['-Head', git('rev-parse', 'HEAD')], 'good', 'No live origin pin');
  assert.doesNotMatch(rejected, /^Scratch |Get-Item|Cleanup failed/im);

  // Only the temporary repository and its sibling are eligible in these cases.
  const local = path.join(repo, 'godot/.godot');
  makeCache(local, 'worktree');
  put(path.join(repo, 'godot/pinned.png.import'), 'tracked');
  assert.match(run(worker, 'good', 'PASS', [], null), /DONOR worktree/);
  makeCache(path.join(tmp, 'build/godot/.godot'), 'build');
  assert.match(run(review, 'good', 'PASS', [], null), /DONOR build/);
  opts.env.VS_DONOR_CACHE = stale;
  assert.match(run(worker, 'good', 'PASS', [], null), /DONOR build/);
  opts.env.VS_DONOR_CACHE = path.join(tmp, 'env/.godot');
  makeCache(opts.env.VS_DONOR_CACHE, 'environment');
  assert.match(run(worker, 'good', 'PASS', [], null), /DONOR environment/);
  assert.match(run(worker, 'good', 'PASS'), /DONOR explicit/);
} finally {
  fs.rmSync(tmp, { recursive: true, force: true, maxRetries: 3 });
  assert(!fs.existsSync(tmp));
}
console.log('PASS run_local_godot_check_tests: parse, archive, worker, donors, profiles, logs, validation and cleanup (' +
  shell + ' ' + probe.stdout.trim() + (windows ? ', timeout and exit race' : '') + ')');
