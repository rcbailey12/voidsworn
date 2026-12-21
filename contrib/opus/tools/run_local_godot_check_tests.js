'use strict';
// Exercise the real PS 5.1 launcher, with a temporary console executable and local origin.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync, spawnSync } = require('node:child_process');
if (process.platform !== 'win32') {
  console.log('SKIP Windows PowerShell 5.1 Godot runner tests on ' + process.platform);
  process.exit(0);
}
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'vs runner '));
const repo = path.join(tmp, 'repo');
const runner = 'tools/ci/run_local_godot_check.ps1';
const fake = path.join(tmp, 'Fake Godot.exe');
const cache = path.join(tmp, 'donor/.godot');
const scratch = path.join(tmp, 'scratch');
const opts = { cwd: repo, windowsHide: true, encoding: 'utf8', timeout: 30000,
  env: { ...process.env, TEMP: scratch, TMP: scratch, VS_DONOR_CACHE: '', RECEIPT: path.join(tmp, 'receipt') } };
// Reproduce a shell where Git for Windows shadows the system tar.
const gitBin = path.join(process.env.ProgramFiles, 'Git/usr/bin');
const pathKey = Object.keys(opts.env).find(k => k.toUpperCase() === 'PATH');
if (fs.existsSync(path.join(gitBin, 'tar.exe'))) opts.env[pathKey] = gitBin + ';' + opts.env[pathKey];
const git = (...args) => execFileSync('git', args, opts).trim();
const ps = ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass'];
const put = (file, text) => {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, text);
};
function makeCache(dir, label) {
  put(path.join(dir, 'global_script_class_cache.cfg'), 'list=[]');
  put(path.join(dir, 'imported/texture'), 'warm');
  put(path.join(dir, 'origin.txt'), label);
  put(path.join(dir, '../art.png.import'), 'remap');
  put(path.join(dir, '../pinned.png.import'), 'wrong');
}
function run(mode, checks, expected, extra = [], donor = cache) {
  const args = [...ps, '-File', runner, ...mode, '-GodotExe', fake, ...(donor ? ['-DonorCache', donor] : []),
    '-Checks', checks.split(',').map(c => 'res://test/' + c + '.gd').join(','), ...extra];
  const result = spawnSync('powershell.exe', args, opts);
  if (result.error) throw result.error;
  const out = result.stdout + result.stderr;
  assert.equal(result.status === 0, expected === 'PASS', out);
  assert.match(out, new RegExp(expected, 'i'), out);
  assert.deepEqual(fs.readdirSync(scratch).filter(x => x.startsWith('vs_local_check_')), [], out);
  for (const [, dir] of out.matchAll(/^Scratch (.+)$/gm)) assert(!fs.existsSync(dir.trim()), dir);
  return out;
}

try {
  fs.mkdirSync(scratch);
  put(path.join(repo, runner), fs.readFileSync(path.resolve(__dirname, '../../..', runner)));
  makeCache(cache, 'explicit');
  put(path.join(repo, 'godot/project.godot'), 'project');
  put(path.join(repo, 'godot/art.png'), 'art');
  put(path.join(repo, 'godot/pinned.png'), 'art');
  put(path.join(repo, 'godot/pinned.png.import'), 'tracked');
  for (const name of ['good', 'second', 'script', 'parse', 'fail', 'nonzero', 'slow'])
    put(path.join(repo, 'godot/test', name + '.gd'), 'archive');

  // The fake engine checks the CMD quoting, remaps, profile and project isolation itself.
  put(path.join(tmp, 'fake.cs'), String.raw`
using System;
using System.IO;
using System.Threading;
public class Engine {
  public static int Main(string[] args) {
    string project = args[2], check = args[4], profile = Environment.GetEnvironmentVariable("APPDATA");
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
    if (check.EndsWith("script.gd")) Console.Error.WriteLine("SCRIPT ERROR: broken");
    if (check.EndsWith("parse.gd")) Console.WriteLine("Parse Error: broken");
    if (check.EndsWith("fail.gd")) Console.Error.WriteLine("FAIL: broken");
    if (check.EndsWith("nonzero.gd")) return 7;
    if (check.EndsWith("slow.gd")) {
      File.WriteAllText(Environment.GetEnvironmentVariable("RECEIPT"), System.Diagnostics.Process.GetCurrentProcess().Id.ToString());
      Thread.Sleep(20000);
    }
    return 0;
  }
}`);
  execFileSync('powershell.exe', [...ps, '-Command',
    'Add-Type -Path ../fake.cs -OutputAssembly "../Fake Godot.exe" -OutputType ConsoleApplication'], opts);
  git('init', '-q');
  git('config', 'user.email', 'fixture@example.invalid');
  git('config', 'user.name', 'Fixture');
  git('add', '.');
  git('commit', '-qm', 'Fixture');
  const sha = git('rev-parse', 'HEAD');
  git('init', '--bare', '-q', '../origin.git');
  git('remote', 'add', 'origin', path.join(tmp, 'origin.git'));
  git('push', '-q', 'origin', 'HEAD:refs/heads/main');
  put(path.join(repo, 'godot/test/good.gd'), 'worktree');
  const worker = ['-Worktree', repo], review = ['-Head', sha];
  const before = git('status', '--porcelain');
  const out = run(review, 'good,second', 'PASS', ['-Jobs', '2']);
  assert.match(out, /Verified and archived/);
  assert.equal(out.match(/SOURCE archive/g)?.length, 2);
  assert.equal(new Set(out.match(/PROFILE .+/g)).size, 2);
  assert.match(run(worker, 'good', 'PASS'), /SOURCE worktree/);
  assert.equal(before, git('status', '--porcelain'));
  assert.equal(fs.readFileSync(path.join(cache, 'imported/texture'), 'utf8'), 'warm');
  run(worker, 'script,parse,fail,nonzero', '4 Godot check');
  run(worker, 'script', 'SCRIPT ERROR');
  run(worker, 'slow', 'Timeout after', ['-TimeoutSec', '1']);
  assert.throws(() => process.kill(Number(fs.readFileSync(opts.env.RECEIPT)), 0), { code: 'ESRCH' });
  run(worker, 'missing', 'Missing check');
  run(worker, '../bad', 'Invalid check path');
  run(worker, 'good', 'warm donor', [], path.join(tmp, 'empty'));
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
  opts.env.VS_DONOR_CACHE = path.join(tmp, 'env/.godot');
  makeCache(opts.env.VS_DONOR_CACHE, 'environment');
  assert.match(run(worker, 'good', 'PASS', [], null), /DONOR environment/);
  assert.match(run(worker, 'good', 'PASS'), /DONOR explicit/);
} finally {
  fs.rmSync(tmp, { recursive: true, force: true, maxRetries: 3 });
  assert(!fs.existsSync(tmp));
}
console.log('PASS run_local_godot_check_tests: archive, worker, profiles, logs, timeout, validation and cleanup');
