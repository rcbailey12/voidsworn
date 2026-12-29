'use strict';
// Exercise the tracked launcher with a temporary engine and local origin on PS 5.1 and pwsh.
// Issue 4841: also refresh_latest_playable.ps1 and Play_Latest_WIP.bat, on Windows. "playable" as the first argument runs only those, "runner" only the rest.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync, spawn, spawnSync } = require('node:child_process');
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
// Every run names this folder, so none of them can reach the real donors on Ryan's PC.
const pc = path.join(tmp, 'pc');
const opts = { cwd: repo, windowsHide: true, encoding: 'utf8', timeout: 30000,
  env: { ...process.env, TEMP: scratch, TMP: scratch, NO_COLOR: '1', VS_DONOR_CACHE: '', VS_NO_FRICTION_LOG: '1', RECEIPT: path.join(tmp, 'receipt') } };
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
  const args = [...ps, '-File', runner, ...mode, '-GodotExe', fake, '-PcRoot', pc, ...(donor ? ['-DonorCache', donor] : []),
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
  // Issue 4409: what an engine sees and can change when its imports are hard links to a protected donor.
  static int Linked(string project) {
    string imported = project + "/.godot/imported";
    foreach (string file in Directory.GetFiles(imported, "*.ctex")) {
      string name = Path.GetFileName(file).Split('.')[0], access = "open", text = File.ReadAllText(file);
      try { File.WriteAllText(file, "corrupt"); } catch (UnauthorizedAccessException) { access = "denied"; }
      Console.WriteLine("OUTPUT " + name + " " + text + " " + access);
    }
    // Stamps and options are private, so these writes have to work.
    foreach (string file in Directory.GetFiles(imported, "*.md5")) {
      if (!File.ReadAllText(file).Contains("source_md5=")) return 21;
      File.AppendAllText(file, "mine");
    }
    foreach (string file in Directory.GetFiles(project, "*.import")) {
      Console.WriteLine("OPTIONS " + Path.GetFileName(file) + " " + File.ReadAllText(file).Contains("importer="));
      File.AppendAllText(file, "mine");
    }
    Console.WriteLine("CLASSES " + File.ReadAllText(project + "/.godot/global_script_class_cache.cfg").Trim());
    try {
      using (File.Open(Environment.GetEnvironmentVariable("POOL_LOCK"), FileMode.Open, FileAccess.ReadWrite, FileShare.None)) { }
      Console.WriteLine("LOCK free");
    } catch (IOException) { Console.WriteLine("LOCK held"); }
    return 0;
  }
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
    if (check.EndsWith("linked.gd")) return Linked(project);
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

// Issue 4841 (R603): a run that finds no donor to link leaves one line in the friction log. Nothing else does, and the log never fails a run.
function frictionCases(worker) {
  const file = path.join(tmp, 'friction.jsonl'), home = path.join(tmp, 'friction home'), saved = { ...opts.env };
  const lines = () => fs.existsSync(file) ? fs.readFileSync(file, 'utf8').split('\n').filter(Boolean) : [];
  // HOME is a folder of this test, so a slip here cannot reach the real log either.
  Object.assign(opts.env, { VS_NO_FRICTION_LOG: '', VS_FRICTION_FILE: file, HOME: home });
  const good = (label, count, { extra = [], donor = null, expected = 'PASS' } = {}) => {
    run(worker, 'good', expected, extra, donor);
    assert.equal(lines().length, count, label);
  };
  try {
    good('no PC folder', 0);
    fs.mkdirSync(pc);
    good('no log script in this checkout', 0);
    put(path.join(repo, 'tools/pc/log_friction.js'), inputs.read(path.join(root, 'tools/pc/log_friction.js')));
    good('a full copy', 1);
    const { ts, ...entry } = JSON.parse(lines()[0]);
    assert.deepEqual(entry, { agent: 'tool', seat: 'tool', friction_type: 'bare_worktree_imports', minutes_lost: 2,
      root_cause: 'no shared Godot donor could be linked', one_line_fix: 'let a passing export publish a donor' });
    good('a named cache', 1, { donor: cache });
    good('-NoFrictionLog', 1, { extra: ['-NoFrictionLog'] });
    opts.env.VS_NO_FRICTION_LOG = '1';
    good('VS_NO_FRICTION_LOG', 1);
    opts.env.VS_NO_FRICTION_LOG = '';
    opts.env.VS_DONOR_CACHE = '';
    put(path.join(repo, 'godot/unseen.png'), 'unseen');
    good('no cache at all', 2, { expected: 'Missing or stale warm donor cache' });
    fs.unlinkSync(path.join(repo, 'godot/unseen.png'));
    opts.env.VS_DONOR_CACHE = saved.VS_DONOR_CACHE;
    opts.env.VS_FRICTION_FILE = tmp;
    good('a log that cannot be written', 2);
    assert(!fs.existsSync(path.join(home, 'Downloads')));
  } finally {
    fs.rmSync(path.join(repo, 'tools/pc'), { recursive: true, force: true });
    fs.rmSync(pc, { recursive: true, force: true });
    opts.env = saved;
  }
}

function treeState(dir) {
  // Name, size, write time, link count and bytes of every file.
  return fs.readdirSync(dir, { recursive: true }).map(String).sort().map(name => {
    const file = path.join(dir, name), stat = fs.statSync(file);
    return stat.isDirectory() ? name : [name, stat.size, stat.mtimeMs, stat.nlink, md5(fs.readFileSync(file))].join(' ');
  });
}

// A stand-in for the game: it says which profile it got and leaves a save there, as the game does beside the override.cfg of the refresher.
function compileGame(file) {
  put(path.join(tmp, 'game.cs'), String.raw`
using System;
using System.IO;
public class Game {
  public static int Main(string[] args) {
    string data = Environment.GetEnvironmentVariable("APPDATA"), saves = Path.Combine(data, "Voidsworn_WIP");
    Console.WriteLine("APPDATA " + data + "\nLOCALAPPDATA " + Environment.GetEnvironmentVariable("LOCALAPPDATA") +
      "\nFOLDER " + Environment.CurrentDirectory + "\nARGS " + string.Join("|", args));
    Directory.CreateDirectory(saves);
    File.WriteAllText(Path.Combine(saves, "settings.json"), "played");
    return 7;
  }
}`);
  const built = spawnSync(shell, [...ps, '-Command', 'Add-Type -Path $env:GAME_CS -OutputAssembly $env:GAME_EXE -OutputType ConsoleApplication'],
    { encoding: 'utf8', windowsHide: true, env: { ...process.env, GAME_CS: path.join(tmp, 'game.cs'), GAME_EXE: file } });
  assert.equal(built.status, 0, diagnostics(built));
}

// Play_Latest_WIP.bat on a made-up user folder with a space in its name. The real saves there must keep every byte and time.
function launcherCases(game) {
  const home = path.join(tmp, 'some user'), roaming = path.join(home, 'AppData/Roaming'), vt = path.join(home, 'Downloads/voidsworn_test');
  const saves = 'Godot/app_userdata/Voidsworn', real = path.join(roaming, saves), wip = path.join(vt, 'wip_profile'), mine = path.join(wip, 'Voidsworn_WIP');
  const live = path.join(vt, 'build/latest-playable'), bat = path.join(live, 'Play_Latest_WIP.bat'), tool = path.join(root, 'tools/pc/Play_Latest_WIP.bat');
  const play = (file, ...args) => spawnSync('cmd.exe', ['/d', '/s', '/c', '"' + [file, ...args].map(arg => '"' + arg + '"').join(' ') + '"'], { encoding: 'utf8',
    windowsHide: true, windowsVerbatimArguments: true, timeout: 60000, cwd: tmp, env: { ...process.env, USERPROFILE: home, APPDATA: roaming, LOCALAPPDATA: path.join(home, 'AppData/Local') } });
  const text = file => fs.readFileSync(path.join(mine, file), 'utf8');
  put(path.join(real, 'settings.json'), 'real');
  put(path.join(real, 'voidsworn_campaign.json'), 'campaign');
  put(path.join(real, 'deep/er/bake.res'), 'bake');
  fs.chmodSync(path.join(real, 'voidsworn_campaign.json'), 0o444);
  fs.utimesSync(path.join(real, 'settings.json'), 1700000000, 1700000000);
  const before = treeState(real), untouched = label => assert.deepEqual(treeState(real), before, label + ' leaves the real saves as they were');

  const none = play(tool);
  assert.equal(none.status, 1, diagnostics(none));
  assert.match(none.stdout, /There is no work in progress build yet/);
  assert(!fs.existsSync(wip), 'nothing is copied before there is a build');
  fs.mkdirSync(live, { recursive: true });
  fs.copyFileSync(game, path.join(live, 'Voidsworn.exe'));
  fs.copyFileSync(tool, bat);

  // The saves cannot be copied: the game must not start on half of them, nor on the real ones.
  put(wip, 'a file where the folder should be');
  const stuck = play(bat);
  assert.equal(stuck.status, 1, diagnostics(stuck));
  assert.match(stuck.stdout, /could not be copied\. Your real saves are unchanged/);
  assert.doesNotMatch(stuck.stdout, /^APPDATA/m);
  untouched('a failed copy');
  fs.rmSync(wip);

  // The first start, with what a stopped copy left behind.
  put(path.join(mine + '.copying', 'settings.json'), 'half');
  put(path.join(mine + '.copying', 'old/deleted_since.json'), 'stale');
  const first = play(bat, '--window', 'two words');
  assert.equal(first.status, 7, 'the exit code of the game\n' + diagnostics(first));
  for (const name of ['APPDATA', 'LOCALAPPDATA']) assert.equal(new RegExp('^' + name + ' (.*?)\\r?$', 'm').exec(first.stdout)[1], wip);
  assert.match(first.stdout, /This happens once/);
  assert.match(first.stdout, /^ARGS --window\|two words\r?$/m);
  const folder = out => path.resolve(/^FOLDER (.*?)\r?$/m.exec(out)[1]);
  assert.equal(folder(first.stdout), live);
  assert.deepEqual([text('settings.json'), text('voidsworn_campaign.json'), text('deep/er/bake.res'), fs.existsSync(mine + '.copying')],
    ['played', 'campaign', 'bake', false]);
  assert.deepEqual(fs.readdirSync(mine).sort(), ['deep', 'settings.json', 'voidsworn_campaign.json'], 'a file that is gone from the real saves does not come back');
  untouched('the first start');

  // Later starts keep the preview's own saves, also from a copy of the launcher that sits outside the build.
  put(path.join(mine, 'voidsworn_campaign_2.json'), 'preview');
  for (const file of [bat, tool]) {
    const again = play(file);
    assert.equal(again.status, 7, diagnostics(again));
    assert.doesNotMatch(again.stdout, /This happens once/);
    assert.equal(folder(again.stdout), live);
  }
  assert.equal(text('voidsworn_campaign_2.json'), 'preview');
  untouched('a later start');

  // Nobody has played here yet, so there is nothing to copy.
  fs.chmodSync(path.join(real, 'voidsworn_campaign.json'), 0o666);
  fs.chmodSync(path.join(mine, 'voidsworn_campaign.json'), 0o666);
  for (const dir of [real, wip]) fs.rmSync(dir, { recursive: true, force: true });
  const fresh = play(bat);
  assert.equal(fresh.status, 7, diagnostics(fresh));
  assert.deepEqual([fs.readdirSync(mine), fs.existsSync(real)], [['settings.json'], false]);
}

// refresh_latest_playable.ps1 on a made-up PC folder. The checkout, the ship hashes, the build stamp and the import seed are the real helpers.
// Only GitHub, the engine and the export are stand-ins.
function refreshCases(game) {
  const vt = path.join(tmp, 'pc root'), tools = path.join(tmp, 'tools live/pc'), bin = path.join(tmp, 'bin'), source = path.join(tmp, 'source');
  const build = path.join(vt, 'build'), live = path.join(build, 'latest-playable'), prev = live + '-prev', jobs = path.join(vt, 'playtest_export'), calls = path.join(tmp, 'calls.jsonl');
  fs.cpSync(path.join(root, 'tools/pc'), tools, { recursive: true });
  const facts = JSON.parse(fs.readFileSync(path.join(tools, 'facts.json'), 'utf8'));
  const floor = gb => put(path.join(tools, 'facts.json'), JSON.stringify({ ...facts, disk: { ...facts.disk, laneLaunchGb: gb } }));
  assert.deepEqual([facts.disk.floorGb, facts.disk.overnightExportGb, facts.disk.laneLaunchGb, facts.disk.overnightLaneGb], [30, 75, 120, 160], 'the four disk floors');
  const node = '"' + process.execPath + '"', bat = lines => lines.map(line => '@' + line + '\r\n').join('');
  put(path.join(bin, 'note.js'), `require('node:fs').appendFileSync(process.env.CALLS, JSON.stringify({ step: process.argv[2], args: process.argv.slice(3), cwd: process.cwd(),
  env: Object.fromEntries(Object.entries(process.env).filter(([key]) => /^(?:G2|PC_GPU|PC_REAL|PC_KEEP|TMO)_/.test(key))) }) + '\\n');`);
  put(path.join(tools, 'tmo.bat'), bat([node + ' "' + path.join(bin, 'note.js') + '" import %*', 'if "%FAILS%"=="import" exit /b 5', 'exit /b 0']));
  put(path.join(tools, 'jobs/g2_export.bat'), bat([node + ' "' + path.join(bin, 'note.js') + '" export %*', 'if "%FAILS%"=="export" exit /b 1',
    'robocopy "%~1" "%G2_EXPORT_TO%\\project" /E >nul', 'if exist "%GAME_EXE%" copy /y "%GAME_EXE%" "%G2_EXPORT_TO%\\Voidsworn.exe" >nul',
    'echo x> "%G2_EXPORT_TO%\\Play_Voidsworn.bat"', 'echo x> "%G2_EXPORT_TO%\\Play_Voidsworn_Safe.bat"', 'exit /b 0']));

  const gitIn = (dir, ...args) => execFileSync('git', ['-C', dir, ...args], { ...opts, cwd: tmp }).trim();
  const commit = title => {
    gitIn(source, 'add', '-A');
    gitIn(source, '-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.invalid', 'commit', '-qm', title);
    return gitIn(source, 'rev-parse', 'HEAD');
  };
  for (const [file, text] of [['godot/project.godot', 'config_version=5\n'], ['godot/tools/keep.txt', 'x'], ['tools/picture_font.json', '{}'],
    ['godot/assets/ships/detail/grain.png', 'new grain'], ['godot/assets/ships/README.md', 'tracked'], ['godot/assets/ships/shared.txt', 'tracked'],
    ['godot/main/a.gd', 'one']]) put(path.join(source, file), text);
  gitIn(tmp, 'init', '-q', '-b', 'main', source);
  gitIn(source, 'config', 'core.autocrlf', 'false');
  for (let n = 1; n < 12; n++) { put(path.join(source, 'docs/n.md'), String(n)); commit('Change ' + n); }
  put(path.join(source, 'godot/main/a.gd'), 'two');
  let green = commit('Change 12');
  gitIn(tmp, 'clone', '-q', '--mirror', source, path.join(vt, 'repo-mirror.git'));

  // One built hull, as a publish leaves it, and files that a copy must never put over the committed ones.
  const glb = 'hull', manifest = sha => JSON.stringify({ version: 3, complete: true,
    ships: { AA: { res: 'res://gen/AA.scn', src: JSON.stringify({ 'AA.glb': [1, glb.length, sha] }) } } });
  const whole = manifest(createHash('sha256').update(glb).digest('hex').toUpperCase()), shipList = path.join(build, 'godot/gen/manifest.json');
  for (const [file, text] of [['gen/AA.scn', 'scene'], ['gen/v3.txt', '3'], ['assets/ships/AA/AA.glb', glb], ['assets/ships/manifest.json', '{}'],
    ['assets/ships/README.md', 'built'], ['assets/ships/shared.txt', 'built'], ['assets/ships/detail/grain.png', 'old grain'], ['assets/ships/detail/extra.png', 'old']]) put(path.join(build, 'godot', file), text);
  put(shipList, whole);
  put(path.join(build, 'export/Voidsworn.exe'), 'official');
  put(path.join(build, 'export-4600-staged/Voidsworn.exe'), 'staged');
  put(path.join(vt, 'godot_path.txt'), path.join(vt, 'godot.exe') + '\r\n');
  const official = ['godot', 'export', 'export-4600-staged'].map(name => path.join(build, name));
  const state = () => official.map(treeState);

  put(path.join(bin, 'gh.cmd'), bat([node + ' "%~dp0gh.js" %*']));
  put(path.join(bin, 'gh.js'), `const { execFileSync } = require('node:child_process'), args = process.argv.slice(2), route = args[5], sha = process.env.GREEN;
if (args.slice(0, 5).join(' ') !== 'api --hostname github.com --method GET') throw new Error('it may only read');
if (route === 'repos/rcbailey12/voidsworn/actions/workflows/main_checks.yml/runs' && args.slice(6).join(' ') === '-f branch=main -f status=success -F per_page=1') {
  console.log(JSON.stringify({ workflow_runs: sha ? [{ head_sha: sha }] : [] }));
} else if (route === 'repos/rcbailey12/voidsworn/git/trees/' + sha) {
  const rows = execFileSync('git', ['-C', process.env.SOURCE, 'ls-tree', sha], { encoding: 'utf8' }).trim().split('\\n');
  console.log(JSON.stringify({ tree: rows.map(row => ({ path: row.split('\\t')[1], sha: row.split(/\\s/)[2] })) }));
} else throw new Error('unexpected route ' + args.join(' '));`);
  // The suite can run inside a PC job, and none of that job's settings may reach these runs.
  const clean = Object.fromEntries(Object.entries(opts.env).filter(([name]) => !/^(?:G2|PC|TMO|OJ)_/i.test(name)));
  const key = Object.keys(clean).find(name => name.toUpperCase() === 'PATH');
  const names = (dir, start) => fs.existsSync(dir) ? fs.readdirSync(dir).filter(name => name.startsWith(start)).sort() : [];
  const refresh = (code, says, { extra = [], env = {}, running = 'VoidswornFixture', whole = true } = {}) => {
    fs.rmSync(calls, { force: true });
    const before = whole && state();
    const res = spawnSync(shell, [...ps, '-File', path.join(tools, 'jobs/refresh_latest_playable.ps1'), '-PcRoot', vt, '-Game', running, ...extra],
      { ...opts, cwd: tmp, timeout: 180000, env: { ...clean, [key]: bin + ';' + clean[key], PC_TEST_HELPER: '1', PC_TEST_HELPER_VT: vt, PC_TEST_SOURCE: source,
        CALLS: calls, GREEN: green, SOURCE: source, GAME_EXE: game, FAILS: '',
        // What an earlier job in the same window could have left set.
        G2_NO_PROMOTE: '1', G2_PROMOTE_CHECK: 'x', G2_PROMOTE_ONLY_IDLE: '1', G2_KEEP_ISSUE: '1', G2_EXPORT_HEADLESS: '1', TMO_SHARED_IMPORT: 'x', PC_REAL_PROFILE: 'x', PC_KEEP_GODOT_PROFILE: 'x', ...env } });
    const last = names(jobs, 'out_wip_').at(-1), log = last && path.join(jobs, last, 'status.txt');
    const detail = says + '\n' + diagnostics(res) + '\n' + (log && fs.existsSync(log) ? fs.readFileSync(log, 'utf8') : '');
    assert.equal(res.status, code, detail);
    assert.match(res.stdout, says, detail);
    assert.deepEqual(whole && state(), before, 'the official builds and the built ships stay as they are: ' + detail);
    // Only the small logs of a run stay.
    assert.deepEqual([names(jobs, 'out_wip_').filter(name => fs.existsSync(path.join(jobs, name, 'new'))), names(build, 'latest-playable-new'),
      gitIn(path.join(vt, 'repo-mirror.git'), 'for-each-ref', 'refs/voidsworn/checkouts')], [[], [], ''], 'leftovers of: ' + detail);
    return fs.existsSync(calls) ? fs.readFileSync(calls, 'utf8').trim().split('\n').map(line => JSON.parse(line)) : [];
  };
  const go = path.join(vt, 'gpu_go.txt'), clear = () => put(go, 'GPU cleared: fixture\r\n');

  // Each of these alone keeps it from starting, also with -Force.
  floor(1);
  refresh(3, /HELD: gpu_go\.txt is not cleared/);
  for (const line of ['GPU cleared later, wait', 'HOLD\r\nGPU cleared', '']) {
    put(go, line + '\r\n');
    refresh(3, /HELD: gpu_go\.txt is not cleared/, { extra: ['-Force'] });
  }
  clear();
  refresh(3, /HELD: powershell is running/, { running: 'powershell' });
  floor(999999);
  refresh(3, /HELD: \d+ GB is free and the floor is 999999 GB/, { extra: ['-Force'] });
  floor(undefined);
  refresh(3, /HELD: \d+ GB is free and the floor is  GB/);
  floor(1);
  const lock = fs.openSync(live + '.lock', 'w');
  refresh(3, /HELD: another refresh is running/);
  fs.closeSync(lock);
  assert.deepEqual([names(jobs, ''), names(build, '')], [[], ['export', 'export-4600-staged', 'godot', 'latest-playable.lock']], 'a held run makes nothing');

  // A PC root with no build folder yet has no built ships, and nobody else holds the lock.
  const away = path.join(vt, 'build away');
  fs.renameSync(build, away);
  try { refresh(1, /FAILED: .*manifest\.json/, { whole: false }); } finally { fs.rmSync(build, { recursive: true, force: true }); fs.renameSync(away, build); }

  // A failure before there is any build, then the first one.
  refresh(1, /FAILED: no green main run was found/, { env: { GREEN: '' } });
  assert.deepEqual(names(jobs, ''), []);
  const [imported, exported, ...more] = refresh(0, /OK: .*latest-playable is [0-9a-f]{40}/);
  assert.equal(more.length, 0);
  assert.deepEqual([imported.step, imported.args[0], imported.args.slice(2, 4), imported.args.at(-1)], ['import', '5400', ['--headless', '--path'], '--import']);
  const project = imported.args[4], attempt = path.join(jobs, names(jobs, 'out_wip_')[0]);
  assert.equal(path.resolve(project), path.join(attempt, 'new/godot'));
  assert.deepEqual([exported.step, exported.args, path.resolve(exported.cwd)], ['export', [project], build]);
  assert.deepEqual(Object.keys(exported.env).sort(), ['G2_EXPORT_TO', 'G2_LOG', 'G2_SEEDED_PROJECT', 'PC_GPU_ISSUE'], 'nothing an earlier job left set reaches the export');
  assert.match(path.basename(exported.env.G2_EXPORT_TO), /^latest-playable-new-\d{8}_\d{6}$/);
  assert.equal(imported.env.PC_GPU_MODE, 'none', 'the import books no GPU');

  const read = (file, dir = live) => fs.readFileSync(path.join(dir, file), 'utf8').replace(/\r\n/g, '\n');
  assert.deepEqual(names(live, ''), ['Play_Latest_WIP.bat', 'Voidsworn.exe', 'WHATS_NEW.txt', 'override.cfg', 'project', 'wip_receipt.json'], 'no launcher of the real saves');
  // Started without the launcher, the exe must not find the real saves either. Both files name one folder, and project.godot names another.
  const folder = /^\[application\]\nconfig\/custom_user_dir_name="(\w+)"\n$/.exec(read('override.cfg'))[1];
  assert(read('Play_Latest_WIP.bat').includes(`set "SAVES=%WIP%\\${folder}"\n`), folder);
  const real = /^config\/custom_user_dir_name="Godot\/app_userdata\/(\w+)"\r?$/m.exec(inputs.read(path.join(root, 'godot/project.godot')).toString())[1];
  assert.deepEqual([folder, real, read('Play_Latest_WIP.bat').includes(`set "REAL=%APPDATA%\\Godot\\app_userdata\\${real}"\n`)], ['Voidsworn_WIP', 'Voidsworn', true]);
  assert.equal(read('Play_Latest_WIP.bat'), inputs.read(path.join(root, 'tools/pc/Play_Latest_WIP.bat')).replace(/\r\n/g, '\n'));
  assert.deepEqual(['gen/AA.scn', 'assets/ships/AA/AA.glb', 'assets/ships/README.md', 'assets/ships/shared.txt', 'assets/ships/detail/grain.png', 'main/a.gd'].map(file => read('project/' + file)),
    ['scene', 'hull', 'tracked', 'tracked', 'new grain', 'two'], 'the built ships go in and the committed files stay');
  for (const file of ['assets/ships/manifest.json', 'assets/ships/detail/extra.png']) assert(!fs.existsSync(path.join(live, 'project', file)), file);
  const inputsNow = sha => gitIn(source, 'rev-parse', sha + ':godot') + ' ' + createHash('sha256').update(fs.readFileSync(shipList)).digest('hex').toUpperCase();
  assert.deepEqual([JSON.parse(read('project/build_info.json')).commit, JSON.parse(read('wip_receipt.json')).commit, JSON.parse(read('wip_receipt.json')).inputs], [green, green, inputsNow(green)]);
  const news = read('WHATS_NEW.txt').trim().split('\n');
  assert.deepEqual(news.slice(-10), Array.from({ length: 10 }, (_, i) => '- Change ' + (12 - i)));
  assert(news[1].startsWith('Commit ' + green + ', ') && news.join(' ').includes('8/8 Visual Gate has not run'));

  // No game change: nothing is built. That also holds when only the docs moved on. What a stopped run left goes even then.
  const stopped = () => {
    put(path.join(jobs, 'out_wip_20200101_000000/new/godot/half.txt'), 'x');
    put(path.join(build, 'latest-playable-new-20200101_000000/half.txt'), 'x');
  };
  const unchanged = (label, action) => { const old = treeState(live); action(); assert.deepEqual(treeState(live), old, label); };
  unchanged('already current', () => assert.deepEqual(refresh(0, /Already current/), []));
  const first = green;
  put(path.join(source, 'docs/n.md'), 'docs only');
  green = commit('Docs only');
  stopped();
  unchanged('only docs changed', () => assert.deepEqual(refresh(0, /Already current/), []));

  // The PC stopped between the two renames of a swap: the older build comes back before anything else.
  unchanged('half a swap', () => { fs.renameSync(live, prev); refresh(0, /Already current/); });
  assert(!fs.existsSync(prev));

  // Every failure keeps the build that is there.
  put(path.join(source, 'godot/main/a.gd'), 'three');
  green = commit('Change 13');
  unchanged('failed import', () => refresh(1, /FAILED: import ended with exit 5/, { env: { FAILS: 'import' } }));
  unchanged('failed export', () => refresh(1, /FAILED: export ended with exit 1/, { env: { FAILS: 'export' } }));
  put(shipList, manifest('0'.repeat(64)));
  unchanged('a ship published during the copy', () => assert.deepEqual(refresh(1, /FAILED: hash the ships ended with exit/), []));
  put(shipList, whole);

  // The folders of others stay. The commit is new to the mirror, so the real helper fetches it.
  stopped();
  const others = [path.join(jobs, 'out_1200/new/godot/keep.txt'), path.join(build, 'export-candidate-1/keep.txt')];
  for (const file of others) put(file, 'x');
  refresh(0, /OK: /);
  for (const file of others) assert(fs.existsSync(file), file);
  assert.deepEqual([read('project/main/a.gd'), read('project/main/a.gd', prev), JSON.parse(read('wip_receipt.json', prev)).commit], ['three', 'two', first]);

  // Windows moves no folder while one of its files is open, so the build that is in use stays.
  const busy = fs.openSync(path.join(live, 'Voidsworn.exe'), 'r');
  try { unchanged('a file of the build is open', () => refresh(1, /FAILED: /, { extra: ['-Force'] })); } finally { fs.closeSync(busy); }

  // A published ship changes no commit, and the preview still takes it.
  put(path.join(build, 'godot/assets/ships/AA/AA.glb'), 'HULL');
  put(shipList, manifest(createHash('sha256').update('HULL').digest('hex').toUpperCase()));
  refresh(0, /OK: /);
  assert.deepEqual([read('project/assets/ships/AA/AA.glb'), read('project/assets/ships/AA/AA.glb', prev), JSON.parse(read('wip_receipt.json')).inputs], ['HULL', 'hull', inputsNow(green)]);
  refresh(0, /Already current/);

  // -Force builds the same commit again and keeps one older build, not two.
  refresh(0, /OK: /, { extra: ['-Force'] });
  assert.deepEqual([names(build, 'latest-playable'), read('project/main/a.gd', prev)], [['latest-playable', 'latest-playable-prev', 'latest-playable.lock'], 'three']);
}

function poolCases() {
  // Issue 4409. The donor comes from the real publisher of issue 4359, out of a checkout with LF files. The worktree has
  // CRLF text, one generated .import with a uid of its own, one asset the donor never saw and one SVG no donor may hold.
  const helper = 'tools/pc/shared_godot_import.ps1';
  for (const file of [helper, 'tools/pc/jobs/slot_payloads.ps1']) put(path.join(repo, file), inputs.read(path.join(root, file)));
  const config = 'config_version=5\n\n[rendering]\n\nx/y=1\n';
  const svg = '<svg>\n<rect fill="url(#a)"/>\n</svg>\n';
  const options = (asset, uid = 'one') => '[remap]\n\nimporter="texture"\nuid="uid://' + uid + '"\npath="res://.godot/imported/' + stem(asset) +
    '.ctex"\n\n[deps]\n\nsource_file="res://' + asset + '"\ndest_files=["res://.godot/imported/' + stem(asset) + '.ctex"]\n';
  const stamp = (source, output) => 'source_md5="' + md5(source) + '"\ndest_md5="' + md5(output) + '"\n\n';
  const crlf = text => text.replace(/\n/g, '\r\n');
  const attempt = path.join(pc, 'playtest_export/out_1');
  const donorProject = path.join(attempt, 'checkout/godot');
  const work = path.join(tmp, 'pool work');
  // Issue 4983: reproduce a 275-character donor path alongside the short outputs.
  const pool = path.join(pc, 'slots/shared_godot');
  const legacy = path.join(pool, 'import-' + 'a'.repeat(40) + '-' + 'b'.repeat(64), 'imported');
  const deep = 'a'.repeat(Math.max(1, 275 - path.join(legacy, stem('.png') + '.ctex').length)) + '.png';
  const shared = [deep, 'local.png', 'pinned.png'];
  put(path.join(donorProject, 'project.godot'), config);
  put(path.join(donorProject, 'pinned.png.import'), options('pinned.png'));
  put(path.join(work, 'godot/project.godot'), crlf(config));
  put(path.join(work, 'godot/pinned.png.import'), crlf(options('pinned.png')));
  put(path.join(work, 'godot/local.png.import'), options('local.png', 'two'));
  put(path.join(work, 'godot/fresh.png'), 'fresh.png');
  put(path.join(work, 'godot/crest.svg'), crlf(svg));
  put(path.join(work, 'godot/test/linked.gd'), 'extends SceneTree\n');
  const ready = path.join(tmp, 'finished import');
  for (const asset of shared) {
    put(path.join(donorProject, asset), asset);
    put(path.join(work, 'godot', asset), asset);
    put(path.join(ready, stem(asset) + '.ctex'), 'linked');
    put(path.join(ready, stem(asset) + '.md5'), stamp(asset, 'linked'));
  }
  const donorGit = (...args) => execFileSync('git', ['-C', path.join(attempt, 'checkout'), ...args], opts).trim();
  donorGit('init', '-q');
  donorGit('add', 'godot');
  donorGit('-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.invalid', 'commit', '-qm', 'Fixture');
  put(path.join(attempt, 'status.txt'), 'PASS');
  put(path.join(attempt, 'checkouts.txt'), 'checkout ' + donorGit('rev-parse', 'HEAD') + '\n');
  for (const asset of [deep, 'local.png']) put(path.join(donorProject, asset + '.import'), options(asset));
  const lib = path.join(repo, helper);
  const power = (params, script, ...args) => {
    put(path.join(tmp, 'pool.ps1'), 'param($lib, ' + params + ')\n$ErrorActionPreference = "Stop"\n. $lib\n' + script);
    const res = spawnSync(shell, [...ps, '-File', path.join(tmp, 'pool.ps1'), ...args], opts);
    assert.equal(res.status, 0, diagnostics(res));
    return res.stdout;
  };
  assert.match(power('$pc, $project, $exe, $ready', `$why = Save-SharedImportIdentity $project $exe '--headless --import'
if ($why) { throw $why }
[IO.Directory]::Move($ready, (Join-Path $project '.godot/imported'))
(Publish-SharedExportDonor $pc $project $exe).Lines`, lib, pc, donorProject, fake, ready), /published import-\S+ with 3 assets/);
  let donor = path.join(pool, fs.readdirSync(pool).find(name => name.startsWith('import-')));
  const output = asset => path.join(donor, 'imported', stem(asset) + '.ctex');
  assert(path.join(legacy, path.basename(output(deep))).length >= 275 && output(deep).length < 240, output(deep));
  const manifest = JSON.parse(fs.readFileSync(path.join(donor, 'ready.json'), 'utf8'));
  assert.equal(manifest.pin, donorGit('rev-parse', 'HEAD'));
  assert.match(manifest.compat, /^[a-f0-9]{64}$/);
  const setKey = compat => put(path.join(donor, 'ready.json'), JSON.stringify({ ...manifest, compat }));
  opts.env.POOL_LOCK = path.join(pool, '.lock');

  const copyCache = path.join(tmp, 'copy/.godot');
  const buildCache = path.join(pc, 'build/godot/.godot');
  for (const [dir, label] of [[copyCache, 'copied'], [buildCache, 'build']]) {
    put(path.join(dir, 'global_script_class_cache.cfg'), 'list=[]');
    for (const [asset, source] of [...shared, 'fresh.png'].map(name => [name, name]).concat([['crest.svg', svg]])) {
      put(path.join(dir, 'imported', stem(asset) + '.ctex'), label);
      put(path.join(dir, 'imported', stem(asset) + '.md5'), stamp(source, label));
      put(path.join(dir, '..', asset + '.import'), options(asset));
    }
  }
  opts.env.VS_DONOR_CACHE = copyCache;
  const mode = ['-Worktree', work];
  const check = (label, { linked, rest = 'copied', extra = [], says = [], donorCache = null }) => {
    const before = [donor, copyCache, buildCache].map(treeState);
    const out = run(mode, 'linked', 'PASS', extra, donorCache);
    for (const asset of shared) {
      assert.match(out, new RegExp('OUTPUT ' + asset.split('.')[0] + ' ' + (linked ? 'linked denied' : rest + ' open')), label + '\n' + out);
    }
    for (const asset of ['crest', 'fresh']) assert.match(out, new RegExp('OUTPUT ' + asset + ' ' + rest + ' open'), label + '\n' + out);
    assert.equal(out.match(/^OPTIONS \S+ True/gm)?.length, 5, label + '\n' + out);
    assert.match(out, /^CLASSES list=\[\]/m, label);
    for (const text of says) assert.match(out, text, label + '\n' + out);
    assert.equal(/^Hard-linked/m.test(out), linked, label + '\n' + out);
    assert.deepEqual([donor, copyCache, buildCache].map(treeState), before, label + ' leaves every cache as it was');
  };
  const copying = /Copying the import cache instead of linking it: /;
  // The worktree sits outside the PC folder and has no cache of its own, so the full copy has only the PC build to use.
  const onlyBuild = (label, says) => {
    const saved = opts.env.VS_DONOR_CACHE;
    opts.env.VS_DONOR_CACHE = '';
    try { check(label, { linked: false, rest: 'build', says }); } finally { opts.env.VS_DONOR_CACHE = saved; }
  };

  check('matching donor', { linked: true, says: [/^Hard-linked 3 assets/m, /^Copied 2 assets/m, /^LOCK free/m] });
  check('matching donor, hashed', { linked: true, extra: ['-VerifyDonor'] });
  setKey(manifest.compat.slice(0, 63) + (manifest.compat.endsWith('0') ? '1' : '0'));
  check('matching prefix, wrong key', { linked: false, says: [/incompatible/, copying] });
  setKey(undefined);
  check('missing full key', { linked: false, says: [/identity/, copying] });
  setKey(manifest.compat);
  check('named copy cache', { linked: false, extra: ['-VerifyDonor'], donorCache: copyCache });
  opts.env.VS_DONOR_CACHE = '';
  check('the PC build covers the rest', { linked: true, rest: 'build' });
  opts.env.VS_DONOR_CACHE = copyCache;

  const protect = asset => power('$file', 'Set-PayloadReadOnly $file', lib, output(asset));
  const unprotect = asset => execFileSync('icacls', [output(asset), '/remove:d', '*S-1-1-0'], opts);
  unprotect('pinned.png');
  check('unprotected output', { linked: false, says: [/not write-protected/, copying] });
  onlyBuild('unprotected output, only the PC build is warm', [/not write-protected/, copying]);
  // A changed byte behind a valid deny rule is what -VerifyDonor is for.
  const good = fs.statSync(output('pinned.png'));
  fs.writeFileSync(output('pinned.png'), 'linkes');
  protect('pinned.png');
  check('changed output, hashed', { linked: false, extra: ['-VerifyDonor'], says: [/does not match its recorded hash/, copying] });
  unprotect('pinned.png');
  fs.writeFileSync(output('pinned.png'), 'linked');
  fs.utimesSync(output('pinned.png'), good.atime, good.mtime);
  protect('pinned.png');

  fs.renameSync(output('local.png'), output('local.png') + '.away');
  check('missing output', { linked: false, says: [/missing donor output/, copying] });
  fs.renameSync(output('local.png') + '.away', output('local.png'));

  put(path.join(work, 'godot/project.godot'), crlf(config).replace('x/y=1', 'x/y=2'));
  check('another compatibility key', { linked: false, says: [/no donor for key/, copying] });
  onlyBuild('another compatibility key, only the PC build is warm', [/no donor for key/, copying]);
  // A named cache stays the only one, even with the PC build warm.
  const named = run(mode, 'linked', 'Missing or stale warm donor cache', [], path.join(tmp, 'stale/.godot'));
  assert(!named.includes(buildCache), named);
  put(path.join(work, 'godot/project.godot'), crlf(config));

  put(path.join(work, 'godot/named.gd'), 'extends Node\n@tool class_name Named\n');
  check('class_name', { linked: false, says: [/declares a class_name/, copying] });
  fs.unlinkSync(path.join(work, 'godot/named.gd'));

  // A publisher or the janitor holds the pool.
  const held = path.join(tmp, 'held');
  put(path.join(tmp, 'hold.ps1'), 'param($lock, $held)\n$s = [IO.File]::Open($lock, "Open", "ReadWrite", "None")\n' +
    '[IO.File]::WriteAllText($held, "1")\nStart-Sleep -Seconds 120\n');
  const holder = spawn(shell, [...ps, '-File', path.join(tmp, 'hold.ps1'), opts.env.POOL_LOCK, held], { ...opts, stdio: 'ignore' });
  try {
    for (let i = 0; i < 300 && !fs.existsSync(held); i++) Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 100);
    assert(fs.existsSync(held), 'the pool lock is held');
    check('locked pool', { linked: false, extra: ['-PoolLockSec', '0'], says: [/timed out after 0 s/, copying] });
  } finally { holder.kill(); }
  for (let i = 0; i < 100 && holder.exitCode === null; i++) {
    try { fs.closeSync(fs.openSync(opts.env.POOL_LOCK, 'r+')); break; } catch { Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 100); }
  }

  // Windows allows 1,024 names for one file, so the real call fails here after the first outputs were linked.
  const names = path.join(tmp, 'names');
  fs.mkdirSync(names);
  let made = 0;
  try { for (; made < 1100; made++) fs.linkSync(output('pinned.png'), path.join(names, String(made))); } catch { /* full */ }
  assert(made > 1000 && made < 1100, 'the donor output has all the names Windows allows: ' + made);
  check('failed hard link', { linked: false, says: [/Donor import-\S+ not used: /, copying] });
  fs.rmSync(names, { recursive: true, force: true });
  check('matching donor again', { linked: true });

  // Issue 4841. A donor from a CRLF checkout has another key in its folder name for the same settings, as both donors on the PC had.
  const key = text => {
    put(path.join(tmp, 'key.godot'), text);
    return power('$exe, $file', "Get-SharedImportCompat (Get-SharedGodotEngineHash $exe) (Get-SharedProjectHash $file) '--headless --import'",
      lib, fake, path.join(tmp, 'key.godot')).trim();
  };
  assert.equal(manifest.compat, key(config));
  for (const [label, configText, text] of [['CRLF donor, CRLF worktree', crlf(config), crlf(config)], ['CRLF donor, LF worktree', crlf(config), config],
    ['CRLF donor with a byte order mark', '\uFEFF' + crlf(config), '\uFEFF' + crlf(config)], ['LF donor, LF worktree', config, config]]) {
    const compat = key(configText);
    const folder = path.join(pool, 'import-' + manifest.pin + '-' + compat.slice(0, 16));
    if (folder !== donor) fs.renameSync(donor, folder);
    donor = folder;
    setKey(compat);
    put(path.join(work, 'godot/project.godot'), text);
    check(label, { linked: true, says: [/^Hard-linked 3 assets/m] });
  }
  opts.env.VS_DONOR_CACHE = '';
}

try {
  fs.mkdirSync(scratch);
  if (windows && process.argv[2] !== 'runner') {
    const game = path.join(tmp, 'Voidsworn.exe');
    compileGame(game);
    launcherCases(game);
    refreshCases(game);
    console.log('PASS the work in progress launcher and its refresher');
  }
  if (process.argv[2] === 'playable') return;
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
  frictionCases(worker);
  assert(!inputs.read(path.join(root, runner)).includes('t3-9c87dd52'), 'no fixed worktree name');
  // Without Windows links there is only the copy path, which every case above has covered.
  if (windows) poolCases();
} finally {
  fs.rmSync(tmp, { recursive: true, force: true, maxRetries: 3 });
  assert(!fs.existsSync(tmp));
}
console.log('PASS run_local_godot_check_tests: parse, archive, worker, donors, profiles, logs, validation and cleanup (' +
  shell + ' ' + probe.stdout.trim() + (windows ? ', timeout, exit race and hard-linked donors' : '') + ')');
