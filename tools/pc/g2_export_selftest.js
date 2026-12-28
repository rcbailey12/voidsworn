'use strict';
// The actual batch job runs against fake templates and a fake tmo, with no Godot or GPU.
const assert = require('assert');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { spawn, spawnSync } = require('child_process');

if (process.platform !== 'win32') {
  console.log('SKIP: playtest export fixture needs Windows cmd.exe');
  process.exit(0);
}
const root = fs.mkdtempSync(path.join(os.tmpdir(), 'export 1100 '));
try {
const app = path.join(root, 'fake appdata');
const build = path.join(root, 'build with spaces');
const job = path.join(__dirname, 'jobs/g2_export.bat');
const log = path.join(root, 'shots/g2_export_log.txt');
const files = ['Voidsworn.exe', 'Voidsworn.console.exe', 'Voidsworn.pck'];
const safeName = 'Play_Voidsworn_Safe.bat';
const playName = 'Play_Voidsworn.bat';   // the normal full-graphics launcher ships beside the safe one (Nov 30 playtest)
const put = (p, value) => {
  fs.mkdirSync(path.dirname(p), { recursive: true });
  fs.writeFileSync(p, value);
};
const read = p => fs.readFileSync(p, 'utf8').trim();
const templateNames = ['windows_release_x86_64.exe', 'windows_release_x86_64_console.exe'];
for (const name of templateNames) put(path.join(app, 'Godot/export_templates/4.7.2.stable', name), 'stub');

// Exercise the batch installer alone. Substitute a local ZIP and digest for the two HTTP calls.
{
  const batch = read(job).replace(/\r\n/g, '\n');
  const block = batch.slice(batch.indexOf('set "TPL_NAMES='), batch.indexOf('rem Issue 4458'));
  const install = block.replace(/  \$release = Invoke-RestMethod .*?;/, "  $release = @{assets=@(@{name=$asset;digest=$env:DIGEST})};")
    .replace(/  Invoke-WebRequest .*?;/, "  [IO.File]::Copy($env:ARCHIVE,$archive);");
  assert(install.includes('Get-FileHash') && !/Invoke-WebRequest|Invoke-RestMethod/.test(install));
  const dir = path.join(root, 'install');
  const bat = path.join(dir, 'install.bat');
  const tpl = path.join(dir, 'installed');
  put(bat, ('@echo off\n' + install + 'exit /b 0\n').replaceAll('\n', '\r\n'));
  put(path.join(tpl, templateNames[0]), 'original');
  for (const name of templateNames) put(path.join(dir, 'templates', name), name);
  const archive = path.join(dir, 'fixture.zip');
  const settings = { ARCHIVE: archive, TPL: tpl, LOG: path.join(dir, 'log.txt'), TEMP: dir };
  const zip = spawnSync('powershell.exe', ['-NoProfile', '-Command', 'Compress-Archive -Path templates -DestinationPath $env:ARCHIVE -ErrorAction Stop'],
    { cwd: dir, env: { ...process.env, ...settings }, encoding: 'utf8', windowsHide: true });
  assert.equal(zip.status, 0, zip.stdout + zip.stderr);
  const run = digest => spawnSync(process.env.ComSpec, ['/d', '/c', bat],
    { env: { ...process.env, ...settings, DIGEST: digest }, encoding: 'utf8', windowsHide: true }).status;
  assert.equal(run('sha256:' + '0'.repeat(64)), 1);
  assert.equal(read(path.join(tpl, templateNames[0])), 'original');
  assert.match(read(settings.LOG), /SHA-256 mismatch/);
  const digest = 'sha256:' + require('crypto').createHash('sha256').update(fs.readFileSync(archive)).digest('hex');
  assert.equal(run(digest), 0, read(settings.LOG));
  assert.equal(read(path.join(tpl, templateNames[1])), templateNames[1], 'missing console repaired');
  put(path.join(tpl, templateNames[0]), '');
  assert.equal(run(digest), 0, read(settings.LOG));
  for (const name of templateNames) assert.equal(read(path.join(tpl, name)), name);
  fs.unlinkSync(archive);
  assert.equal(run('no download needed'), 0);
  assert(!fs.readdirSync(dir).some(name => name.startsWith('gd_tpl-')));
  console.log('Windows: interrupted template install repairs both files, rejects wrong digest and cleans private staging');
}
put(path.join(root, 'godot_path.txt'), 'unused fake Godot.exe\r\n');
put(path.join(build, 'godot/gen/v3.txt'), 'no asset build');
put(path.join(build, 'godot/gen/manifest.json'), JSON.stringify({ version: 3, complete: true, ships: { V14_23: { v: 3 } } }));
fs.mkdirSync(path.dirname(log));
const gitExec = (dir, args) => {
  const r = spawnSync('git', ['-C', dir, ...args], { encoding: 'utf8', windowsHide: true });
  assert.equal(r.status, 0, `git ${args.join(' ')} failed: ${r.stderr}`);
  return r.stdout.trim();
};
// Issue 4458: every export compares its ship detail maps with the ones its own commit holds, so each project commits some.
const detailMaps = ['voidsworn_n.png', 'mm_trial/voidsworn_grain.png'];
const commitDetail = repo => {
  gitExec(repo, ['init', '-q', '-b', 'main']);
  for (const f of detailMaps) put(path.join(repo, 'godot/assets/ships/detail', f), 'committed map ' + f);
  gitExec(repo, ['add', 'godot/assets/ships/detail']);
  gitExec(repo, ['-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.invalid', 'commit', '-qm', 'detail maps']);
};
commitDetail(build);
for (const f of files) put(path.join(build, 'export', f), 'last good\r\n');
put(path.join(build, 'tools/pc/tmo.bat'), [
  '@echo off',
  'if "%~3"=="--rendering-driver" if "%~4"=="vulkan" if "%~7"=="--export-release" goto export_vulkan',
  'if "%~3"=="--headless" if "%~6"=="--export-release" goto export_headless',
  'if "%~6"=="--script" goto assets',
  'if "%~5"=="--check-export" goto package',
  'if "%~5"=="--bot-runs" goto smoke',
  'if "%~6"=="--import" goto import_step',
  'exit /b 99',
  ':import_step',
  'echo fixture import project="%~5" limit=%~1',
  // Issue 4359: a cold import has taken over 51 minutes. The real watchdog ends one that needs longer than its limit.
  'if not exist "%~5\\.godot\\imported\\*.ctex" if %~1 LEQ 3060 (echo fixture import stopped at its limit of %~1 seconds & exit /b 124)',
  'if exist "%~5\\.godot\\imported\\*.ctex" (echo fixture import saw seeded ctex) else (echo fixture import cold)',
  // Issue 4359: the pool as the seed step left it, and a stand-in for Godot's import, for the cases that ask.
  'if defined FIXTURE_POOL "%FIXTURE_NODE%" "%FIXTURE_TREE%" "%FIXTURE_POOL%" "%FIXTURE_POOL_OUT%"',
  'if defined FIXTURE_IMPORT "%FIXTURE_NODE%" "%FIXTURE_IMPORT%" "%~5"',
  'exit /b 0',
  ':assets',
  'echo fixture asset build',
  'if "%FIXTURE_FAILURE%"=="assets-crash" exit /b -1073741819',
  'if "%FIXTURE_FAILURE%"=="assets-incomplete" exit /b 2',
  'exit /b 0',
  ':export_vulkan',
  'echo fixture export driver=vulkan gpu_mode=%PC_GPU_MODE% gpu_why=%PC_GPU_SHARED_WHY%',
  'for %%F in (Voidsworn.exe Voidsworn.console.exe Voidsworn.pck assets.dll) do echo candidate>"%~dp9%%F"',
  'if "%FIXTURE_FAILURE%"=="export" exit /b 51',
  'if "%FIXTURE_FAILURE%"=="export-crash" exit /b -1073741819',
  'exit /b 0',
  ':export_headless',
  'echo fixture export driver=headless gpu_mode=%PC_GPU_MODE%',
  'for %%F in (Voidsworn.exe Voidsworn.console.exe Voidsworn.pck assets.dll) do echo candidate>"%~dp8%%F"',
  'if "%FIXTURE_FAILURE%"=="export" exit /b 51',
  'if "%FIXTURE_FAILURE%"=="export-crash" exit /b -1073741819',
  'exit /b 0',
  ':package',
  'echo fixture package check gpu_mode=%PC_GPU_MODE%',
  'call :check "%~f2"',
  'if errorlevel 1 exit /b 54',
  'if "%FIXTURE_FAILURE%"=="package" exit /b 52',
  'if "%FIXTURE_FAILURE%"=="package-crash" exit /b -1073741819',
  // Issue 4287: a resource the package lost is only an ERROR line, and the check still exits 0.
  'if "%FIXTURE_FAILURE%"=="package-load" echo ERROR: Failed loading resource: res://ui/theme/h5/card_frame.svg.',
  'if "%FIXTURE_FAILURE%"=="package-parse" echo SCRIPT ERROR: Parse Error: Could not preload resource file',
  'if not "%FIXTURE_FAILURE%"=="package-locked" exit /b 0',
  'echo ERROR: Failed loading resource: res://ui/theme/h5/card_frame.svg.',
  'call :lock "%CHECK_OUT%"',
  'exit /b 0',
  ':smoke',
  'echo fixture smoke check gpu_mode=%PC_GPU_MODE%',
  'call :check "%~f2"',
  'if errorlevel 1 exit /b 55',
  'if "%FIXTURE_FAILURE%"=="smoke" exit /b 53',
  'if "%FIXTURE_FAILURE%"=="promotion" move "%~dp2." "%~dp2..\\unavailable-candidate" >nul',
  // Issue 1365: the smoke's report is the ninth argument after the program; write the one this case needs.
  'shift & shift & shift & shift & shift & shift & shift & shift & shift',
  'echo fixture smoke report path %~nx1',
  'echo ok the asset builder ran without script errors',
  'if "%FIXTURE_FAILURE%"=="parse" echo SCRIPT ERROR: Parse Error: Expected end of statement',
  ...['smoke-load', 'smoke-locked'].map(f =>
    `if "%FIXTURE_FAILURE%"=="${f}" echo \x1b[1;31mERROR:\x1b[0;91m Failed loading resource: res://portraits/painted/aelith.webp.`),
  'if "%FIXTURE_FAILURE%"=="no-report" exit /b 0',
  // copy keeps the old write time, like a report some earlier run left behind
  'if "%FIXTURE_FAILURE%"=="stale-report" (',
  '  copy /y "%FIXTURE_STALE%" "%~1" >nul',
  '  exit /b 0',
  ')',
  'set "FIXTURE_RUNS={},{}"',
  'if "%FIXTURE_FAILURE%"=="one-run" set "FIXTURE_RUNS={}"',
  'set "FIXTURE_ERRORS=0"',
  'if "%FIXTURE_FAILURE%"=="errors" set "FIXTURE_ERRORS=1"',
  'set "FIXTURE_SOFTLOCKS=0"',
  'if "%FIXTURE_FAILURE%"=="softlocks" set "FIXTURE_SOFTLOCKS=1"',
  '>"%~1" echo {"runs":[%FIXTURE_RUNS%],"errors":%FIXTURE_ERRORS%,"softlocks":%FIXTURE_SOFTLOCKS%}',
  'if "%FIXTURE_FAILURE%"=="smoke-locked" call :lock "%SMOKE_OUT%"',
  'exit /b 0',
  // Asks the helper further down to lock this step's own output file, and goes on only once the lock is held.
  ':lock',
  '>"%FIXTURE_LOCK%.want" echo %~1',
  ':lock_wait',
  'if not exist "%FIXTURE_LOCK%.got" (ping -n 2 127.0.0.1 >nul & goto lock_wait)',
  'exit /b 0',
  ':check',
  'set /p "CHECK_CANDIDATE="<"%~1"',
  'set /p "CHECK_LIVE="<"%CD%\\export\\Voidsworn.exe"',
  'if not "%CHECK_CANDIDATE%"=="candidate" exit /b 1',
  'if not "%CHECK_LIVE%"=="last good" exit /b 1',
  'exit /b 0',
].join('\r\n') + '\r\n');

const smokeReport = path.join(root, 'shots/g2_export_smoke.json');
const staleReport = path.join(root, 'stale smoke.json');
put(staleReport, '{"runs":[{},{}],"errors":0,"softlocks":0}');
fs.utimesSync(staleReport, new Date('2026-11-19T00:00:00Z'), new Date('2026-11-19T00:00:00Z'));

const cleanEnv = (extra = {}) => {
  const env = { ...process.env, APPDATA: app, FIXTURE_FAILURE: '', FIXTURE_STALE: staleReport, ...extra };
  for (const key of ['G2_EXPORT_TO', 'G2_NO_PROMOTE', 'G2_LOG', 'G2_PROMOTE_ONLY_IDLE', 'G2_PROMOTE_CHECK', 'G2_SEEDED_PROJECT',
      'G2_EXPORT_HEADLESS', 'G2_SHARED_IMPORT', 'G2_SHARED_ROOT', 'PC_GPU_MODE', 'PC_GPU_SHARED_WHY']) {
    if (!(key in extra)) delete env[key];
  }
  return env;
};
const assertLiveUntouched = label => {
  for (const f of files) assert.equal(read(path.join(build, 'export', f)), 'last good', `${label}: live ${f}`);
  assert.equal(fs.existsSync(path.join(build, 'export/assets.dll')), false, `${label}: live assets.dll`);
  assert.equal(fs.existsSync(path.join(build, 'export', safeName)), false, `${label}: live safe launcher`);
  assert.equal(fs.existsSync(path.join(build, 'export', playName)), false, `${label}: live normal launcher`);
  assert.deepEqual(
    fs.readdirSync(build).filter(n => n.startsWith('export-previous-')),
    [],
    `${label}: no export-previous-* backup should exist when promotion did not run`
  );
};
const assertCandidateFolder = (dir, label) => {
  for (const f of [...files, 'assets.dll']) assert.equal(read(path.join(dir, f)), 'candidate', `${label}: ${f}`);
  assert.deepEqual(fs.readFileSync(path.join(dir, safeName)), fs.readFileSync(path.join(__dirname, safeName)));
  assert.deepEqual(fs.readFileSync(path.join(dir, playName)), fs.readFileSync(path.join(__dirname, playName)));
};

// Issue 3055 run 8 (Artoo & Muse FIX FIRST on PR 3506): old-caller G2_EXPORT_TO (with G2_NO_PROMOTE unset)
// moves the checked candidate to the named folder, prints G2_CANDIDATE=, refuses an existing target folder,
// and leaves the seeded live build\export directory completely untouched.
const namedDest = path.join(build, 'export-3055-old caller');
const oldCallerLog = path.join(root, 'shots/g2_export_old_caller.txt');
put(smokeReport, '{"runs":[{},{}],"errors":0,"softlocks":0}');
const rOld = spawnSync('cmd.exe', ['/d', '/s', '/c', `call "${job}"`], {
  cwd: build, windowsVerbatimArguments: true, windowsHide: true, timeout: 45000, encoding: 'utf8',
  env: cleanEnv({ G2_EXPORT_TO: namedDest, G2_LOG: oldCallerLog }),
});
const oldText = read(oldCallerLog);
assert.equal(rOld.status, 0, `G2_EXPORT_TO old caller failed: ${rOld.error || ''}\n${oldText}\n${rOld.stdout}\n${rOld.stderr}`);
assert.ok(rOld.stdout.split(/\r?\n/).includes(`G2_CANDIDATE=${namedDest}`), `G2_EXPORT_TO must print G2_CANDIDATE=: ${rOld.stdout}`);
assert.ok(oldText.includes(`OK, not promoted: ${namedDest}\\Voidsworn.exe`), `missing OK, not promoted line: ${oldText}`);
assert.match(oldText, /fixture export driver=vulkan gpu_mode=shared gpu_why=Vulkan shader baker export/,
  `default g2_export must use --rendering-driver vulkan with shared GPU mode: ${oldText}`);
assert.match(oldText, /fixture package check gpu_mode=\r?\n/, `PC_GPU_MODE must clear before --check-export: ${oldText}`);
assert.match(oldText, /fixture smoke check gpu_mode=\r?\n/, `PC_GPU_MODE must clear before --bot-runs: ${oldText}`);
assertCandidateFolder(namedDest, 'G2_EXPORT_TO');
assertLiveUntouched('G2_EXPORT_TO');

// Issue 3081 / 4101: G2_EXPORT_HEADLESS=1 opts out to --headless --export-release for headless fixtures.
const headlessLog = path.join(root, 'shots/g2_export_headless.txt');
put(smokeReport, '{"runs":[{},{}],"errors":0,"softlocks":0}');
const rHeadless = spawnSync('cmd.exe', ['/d', '/s', '/c', `call "${job}"`], {
  cwd: build, windowsVerbatimArguments: true, windowsHide: true, timeout: 45000, encoding: 'utf8',
  env: cleanEnv({ G2_NO_PROMOTE: '1', G2_EXPORT_HEADLESS: '1', G2_LOG: headlessLog }),
});
const headlessText = read(headlessLog);
assert.equal(rHeadless.status, 0, `G2_EXPORT_HEADLESS=1 failed:\n${headlessText}\n${rHeadless.stdout}\n${rHeadless.stderr}`);
assert.match(headlessText, /fixture export driver=headless gpu_mode=\r?\n/,
  `G2_EXPORT_HEADLESS=1 must pass --headless with no GPU mode: ${headlessText}`);
assertLiveUntouched('G2_EXPORT_HEADLESS=1');
console.log('PASS: g2_export defaults to Vulkan shader-baker export (shared GPU mode cleared afterward) and supports G2_EXPORT_HEADLESS=1');

// Issue 4458: a detail map one byte off the committed one, or a missing one, stops the export before its asset build and
// import, even with the ships manifest that makes every real export rebuild gen. The clean run above passed the same check. A project outside git is held to the repo beside the job, here this very checkout.
assert.match(headlessText, /^ship detail maps in sync: 2 png file\(s\) match /m, headlessText);
const detailFile = f => path.join(build, 'godot/assets/ships/detail', f);
const noGit = path.join(root, 'no git/godot');
put(path.join(noGit, 'gen/v3.txt'), 'no asset build');
fs.copyFileSync(path.join(build, 'godot/gen/manifest.json'), path.join(noGit, 'gen/manifest.json'));
const rebuildMarks = [path.join(build, 'godot'), noGit].map(p => path.join(p, 'assets/ships/manifest.json'));
for (const p of rebuildMarks) put(p, '{"ships":{"V14_23":{}}}');
for (const [label, breakIt, project, mismatch] of [
  ['stale', () => put(detailFile(detailMaps[1]), 'Committed map ' + detailMaps[1]), '',
    /^detail mismatch: assets\/ships\/detail\/mm_trial\/voidsworn_grain\.png stale \(repo=[0-9a-f]{64} export=[0-9a-f]{64}\)/m],
  ['missing', () => fs.rmSync(detailFile(detailMaps[0])), '', /^detail mismatch: assets\/ships\/detail\/voidsworn_n\.png missing/m],
  ['no git', () => {}, ` "${noGit}"`, /^detail mismatch: assets\/ships\/detail\/[\w/]+\.png missing/m],
]) {
  breakIt();
  const detailLog = path.join(root, `shots/g2_export_detail_${label}.txt`);
  const r = spawnSync('cmd.exe', ['/d', '/s', '/c', `call "${job}"${project}`], {
    cwd: build, windowsVerbatimArguments: true, windowsHide: true, timeout: 45000, encoding: 'utf8',
    env: cleanEnv({ G2_NO_PROMOTE: '1', G2_LOG: detailLog }),
  });
  const text = read(detailLog);
  assert.equal(r.status, 1, `${label} detail map must fail the export: ${text}\n${r.stderr}`);
  assert.match(text, mismatch, text);
  assert.match(text, /^FAIL: ship detail maps are stale, missing or could not be checked/m, text);
  assert.doesNotMatch(text, /^importing|^exporting|fixture (?:asset build|import|export)/m, `${label}: nothing may bake, import or export: ${text}`);
  assert.doesNotMatch(r.stdout, /G2_CANDIDATE=/, label);
  assertLiveUntouched(`${label} detail map`);
  for (const f of detailMaps) put(detailFile(f), 'committed map ' + f);
}
for (const p of rebuildMarks) fs.rmSync(p);
console.log('PASS: a stale or missing ship detail map stops the export before the asset build and import; matching maps pass');

// Existing G2_EXPORT_TO destination must fail closed without touching the existing target or live build\export.
const existingMarker = path.join(namedDest, 'existing.txt');
put(existingMarker, 'keep me\r\n');
const existingLog = path.join(root, 'shots/g2_export_existing.txt');
const beforeCands = new Set(fs.readdirSync(build).filter(n => n.startsWith('export-candidate-')));
put(smokeReport, '{"runs":[{},{}],"errors":0,"softlocks":0}');
const rExists = spawnSync('cmd.exe', ['/d', '/s', '/c', `call "${job}"`], {
  cwd: build, windowsVerbatimArguments: true, windowsHide: true, timeout: 45000, encoding: 'utf8',
  env: cleanEnv({ G2_EXPORT_TO: namedDest, G2_LOG: existingLog }),
});
const existsText = read(existingLog);
assert.equal(rExists.status, 1, `existing G2_EXPORT_TO must fail: ${existsText}\n${rExists.stdout}`);
assert.ok(!/^G2_CANDIDATE=/m.test(rExists.stdout), `existing G2_EXPORT_TO must not print G2_CANDIDATE=: ${rExists.stdout}`);
assert.ok(existsText.includes(`FAIL: ${namedDest} already exists, so the candidate stays in `), `missing already-exists FAIL: ${existsText}`);
assert.ok(!/^OK[,:]/m.test(existsText), `existing G2_EXPORT_TO must not log OK: ${existsText}`);
assert.equal(read(existingMarker), 'keep me', 'existing target marker must remain untouched');
const afterCands = fs.readdirSync(build).filter(n => n.startsWith('export-candidate-') && !beforeCands.has(n));
assert.equal(afterCands.length, 1, 'refused existing-target run should keep its checked candidate folder on disk');
assertLiveUntouched('G2_EXPORT_TO existing');

// G2_NO_PROMOTE=1 (with G2_EXPORT_TO unset) keeps the candidate in export-candidate-<id>, prints G2_CANDIDATE=,
// and leaves live build\export completely untouched.
const noPromoteLog = path.join(root, 'shots/g2_export_no_promote.txt');
put(smokeReport, '{"runs":[{},{}],"errors":0,"softlocks":0}');
const rNoPromote = spawnSync('cmd.exe', ['/d', '/s', '/c', `call "${job}"`], {
  cwd: build, windowsVerbatimArguments: true, windowsHide: true, timeout: 45000, encoding: 'utf8',
  env: cleanEnv({ G2_NO_PROMOTE: '1', G2_LOG: noPromoteLog }),
});
const noPromoteText = read(noPromoteLog);
assert.equal(rNoPromote.status, 0, `G2_NO_PROMOTE=1 failed: ${rNoPromote.error || ''}\n${noPromoteText}\n${rNoPromote.stdout}\n${rNoPromote.stderr}`);
const candLine = rNoPromote.stdout.split(/\r?\n/).find(l => l.startsWith('G2_CANDIDATE='));
assert.ok(candLine, `G2_NO_PROMOTE=1 must print G2_CANDIDATE=: ${rNoPromote.stdout}`);
const keptCand = candLine.slice('G2_CANDIDATE='.length);
assert.ok(path.basename(keptCand).startsWith('export-candidate-'), `unexpected candidate path: ${keptCand}`);
assert.ok(noPromoteText.includes(`OK: candidate checked and kept in ${keptCand}; the live export was not replaced`), noPromoteText);
assertCandidateFolder(keptCand, 'G2_NO_PROMOTE=1');
assertLiveUntouched('G2_NO_PROMOTE=1');
console.log('PASS: G2_EXPORT_TO (old caller + existing-target refusal) and G2_NO_PROMOTE=1 print G2_CANDIDATE= and leave live build\\export untouched');

// Negative Windows crash exit codes and incomplete/stale asset caches must fail cleanly (issue 3727).
for (const crash of ['export-crash', 'package-crash']) {
  const rc = spawnSync('cmd.exe', ['/d', '/s', '/c', `call "${job}"`], {
    cwd: build, windowsVerbatimArguments: true, windowsHide: true, timeout: 45000, encoding: 'utf8',
    env: cleanEnv({ FIXTURE_FAILURE: crash }),
  });
  assert.equal(rc.status, 1, `${crash} must fail cleanly: ${read(log)}`);
  assertLiveUntouched(crash);
}
const genManifest = path.join(build, 'godot/gen/manifest.json');
const savedGenManifest = fs.readFileSync(genManifest, 'utf8');
fs.rmSync(genManifest, { force: true });
const rMissingManifest = spawnSync('cmd.exe', ['/d', '/s', '/c', `call "${job}"`], {
  cwd: build, windowsVerbatimArguments: true, windowsHide: true, timeout: 45000, encoding: 'utf8',
  env: cleanEnv({ FIXTURE_FAILURE: 'assets-incomplete' }),
});
assert.equal(rMissingManifest.status, 1, `missing gen/manifest.json must trigger asset build and fail: ${read(log)}`);
assert.match(read(log), /fixture asset build/, 'missing gen/manifest.json must run build_assets.gd');
assertLiveUntouched('missing-gen-manifest');
put(genManifest, savedGenManifest);
const shipsManifest = path.join(build, 'godot/assets/ships/manifest.json');
put(shipsManifest, '{"ships":{"V14_23":{}}}');
const rStampRefresh = spawnSync('cmd.exe', ['/d', '/s', '/c', `call "${job}"`], {
  cwd: build, windowsVerbatimArguments: true, windowsHide: true, timeout: 45000, encoding: 'utf8',
  env: cleanEnv({ FIXTURE_FAILURE: 'assets-crash' }),
});
assert.equal(rStampRefresh.status, 1, `installed ships manifest must run source-stamp check and catch negative crash code: ${read(log)}`);
assert.match(read(log), /fixture asset build/, 'installed ships manifest must run build_assets.gd');
assertLiveUntouched('ships-stamp-refresh');
fs.rmSync(shipsManifest, { force: true });
console.log('PASS: negative exit codes, missing gen/manifest.json, and installed ship stamp refreshes are enforced');

// Astra on PR 4293: another program holds the output file while the step's exit code and report are both good. The output
// names a lost resource that nobody can read, so the gate has to stop because the read itself failed.
const lockHelper = [
  '$f = $env:FIXTURE_LOCK; $p = $null',
  'while (-not $p) { Start-Sleep -Milliseconds 50; if (Test-Path -LiteralPath "$f.want") { try { $p = [IO.File]::ReadAllText("$f.want").Trim() } catch { } } }',
  '$h = New-Object IO.FileStream($p, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]"ReadWrite, Delete")',
  '$h.Lock(0, [long]::MaxValue)',
  '[IO.File]::WriteAllText("$f.got", "locked")',
  'Start-Sleep -Seconds 60',
].join('\n');
for (const [failure, message] of [
  ['package-locked', /^FAIL: the package check printed a load or script error, or its output could not be read/m],
  ['smoke-locked', /^FAIL: smoke output could not be read: /m],
]) {
  const lock = path.join(root, `lock ${failure}`);
  const env = cleanEnv({ FIXTURE_FAILURE: failure, FIXTURE_LOCK: lock });
  const helper = spawn('powershell.exe', ['-NoProfile', '-EncodedCommand', Buffer.from(`$ErrorActionPreference = "Stop"\n${lockHelper}`, 'utf16le').toString('base64')],
    { env, stdio: 'ignore', windowsHide: true });
  try {
    const r = spawnSync('cmd.exe', ['/d', '/s', '/c', `call "${job}"`], {
      cwd: build, windowsVerbatimArguments: true, windowsHide: true, timeout: 45000, encoding: 'utf8', env,
    });
    const text = read(log);
    assert.ok(fs.existsSync(`${lock}.got`), `${failure}: the output file was never locked, so this case proved nothing\n${text}`);
    assert.equal(r.status, 1, `${failure}: ${r.error || ''}\n${text}\n${r.stderr}`);
    assert.match(text, message, `${failure}: ${text}`);
    assert.doesNotMatch(text, /^OK/m, text);
    assertLiveUntouched(failure);
  } finally {
    helper.kill();
  }
}
console.log('PASS: a package check or smoke output that cannot be read stops the export');

// Report-level failures: the smoke exits 0, so only the report and output checks can stop the promotion (issue 1365).
const reportFailures = ['no-report', 'stale-report', 'one-run', 'errors', 'softlocks', 'parse', 'smoke-load'];
const packageFailures = ['package', 'package-load', 'package-parse'];   // the last two exit 0 (issue 4287)
const shotsLeft = pattern => fs.readdirSync(path.dirname(smokeReport)).filter(n => pattern.test(n));
for (const failure of ['export', ...packageFailures, 'smoke', ...reportFailures, 'promotion', '']) {
  // A good report from an earlier run is on disk before every case; it must never count for this one.
  put(smokeReport, '{"runs":[{},{}],"errors":0,"softlocks":0}');
  // Each case starts several PowerShell checks. A loaded lane ran past 15 s during the import and smoke cases.
  const r = spawnSync('cmd.exe', ['/d', '/s', '/c', `call "${job}"`], {
    cwd: build, windowsVerbatimArguments: true, windowsHide: true, timeout: 45000, encoding: 'utf8',
    env: cleanEnv({ FIXTURE_FAILURE: failure }),
  });
  const text = read(log);
  assert.equal(r.status, failure ? 1 : 0, `${failure || 'clean export'}: ${r.error || ''}\n${text}\n${r.stderr}`);
  for (const f of files) assert.equal(read(path.join(build, 'export', f)), failure ? 'last good' : 'candidate', `${failure}: live ${f}`);
  assert.equal(fs.existsSync(path.join(build, 'export/assets.dll')), !failure);
  const safe = path.join(build, 'export', safeName);
  assert.equal(fs.existsSync(safe), !failure, `${failure}: safe launcher ships only with the promoted export`);
  if (!failure) assert.deepEqual(fs.readFileSync(safe), fs.readFileSync(path.join(__dirname, safeName)));
  const playBat = path.join(build, 'export', playName);
  assert.equal(fs.existsSync(playBat), !failure, `${failure}: the normal launcher ships only with the promoted export`);
  if (!failure) assert.deepEqual(fs.readFileSync(playBat), fs.readFileSync(path.join(__dirname, playName)));
  if (!failure) assert.ok(!fs.readFileSync(playBat, 'utf8').includes('gl_compatibility'), 'the normal launcher never forces the low graphics renderer');
  assert.equal(text.includes('fixture package check'), failure !== 'export');
  assert.equal(text.includes('fixture smoke check'), !['export', ...packageFailures].includes(failure), text);
  assert.equal(/^FAIL: the package check printed a load or script error/m.test(text), ['package-load', 'package-parse'].includes(failure), text);
  if (failure === 'package-load') assert.match(text, /^ERROR: Failed loading resource: res:\/\/ui\/theme\/h5\/card_frame\.svg\./m, text);
  assert.equal(/^package check output: no load or script errors/m.test(text), !['export', ...packageFailures].includes(failure), text);
  assert.deepEqual(shotsLeft(/^g2_export_check.*[0-9a-f]{12}\./), [], `${failure}: per-run package check output left behind`);
  if (failure !== 'export') assert.ok(fs.existsSync(path.join(root, 'shots/g2_export_check_output.txt')), `${failure}: the latest package check output for people`);
  assert.equal(/^OK:/m.test(text), !failure);
  if (reportFailures.includes(failure)) assert.match(text, /^FAIL: (?:the smoke|smoke)/m, `${failure}: ${text}`);
  // Artoo on PR 1366: the gate reads only this candidate's own report and output, never the fixed-name copies
  if (!['export', ...packageFailures, 'smoke'].includes(failure)) {
    assert.match(text, /^fixture smoke report path g2_export_smoke_[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\.json$/m, text);
    assert.deepEqual(shotsLeft(/^g2_export_smoke.*[0-9a-f]{12}\./), [], `${failure}: per-run smoke files left behind`);
    assert.ok(fs.existsSync(path.join(root, 'shots/g2_export_smoke_output.txt')), `${failure}: the latest smoke output for people`);
  }
  if (failure === 'no-report') assert.ok(!fs.existsSync(smokeReport), 'the old fixed-name report is gone when this run wrote none');
  if (['stale-report', 'one-run', 'errors', 'softlocks', 'parse', 'smoke-load', ''].includes(failure)) assert.ok(fs.existsSync(smokeReport), `${failure}: the latest report for people`);
  if (failure === 'stale-report') assert.match(text, /older than this run/, text);
  if (failure === 'parse') assert.match(text, /smoke output has a load or script error: SCRIPT ERROR: Parse Error/, text);
  if (failure === 'smoke-load') assert.match(text, /smoke output has a load or script error: .*Failed loading resource: res:\/\/portraits/, text);
  if (!failure) assert.match(text, /smoke report checked: 2 runs, 0 errors, 0 softlocks/);
}
console.log('PASS: export, check, smoke report (missing, stale, short, errors, softlocks, parse error, lost resource) and promotion failures keep the live build; a clean run promotes all companions together');

// Test the shipped batch in a standalone folder. A tiny native probe captures
// the argv and CWD Godot would receive, without opening a window or using a GPU.
const release = path.join(root, 'standalone release');
fs.cpSync(path.join(build, 'export'), release, { recursive: true });
const probeSource = path.join(root, 'LaunchProbe.cs');
const probeExe = path.join(root, 'LaunchProbe.exe');
const probeMarker = path.join(root, 'safe launched.txt');
put(probeSource, [
  'using System;',
  'using System.IO;',
  'public static class LaunchProbe {',
  '  public static int Main(string[] args) {',
  '    File.WriteAllLines(Environment.GetEnvironmentVariable("SAFE_MARKER"),',
  '      new[] { Environment.CurrentDirectory, String.Join("|", args) });',
  '    return 23;',
  '  }',
  '}',
].join('\n'));
const probe = spawnSync('powershell.exe', ['-NoProfile', '-Command',
  'Add-Type -Path $env:SAFE_PROBE_SOURCE -OutputAssembly $env:SAFE_PROBE_EXE -OutputType ConsoleApplication -ErrorAction Stop'], {
  windowsHide: true, timeout: 15000, encoding: 'utf8',
  env: { ...process.env, SAFE_PROBE_SOURCE: probeSource, SAFE_PROBE_EXE: probeExe },
});
assert.equal(probe.status, 0, `${probe.error || ''}\n${probe.stdout}\n${probe.stderr}`);
fs.copyFileSync(probeExe, path.join(release, 'Voidsworn.exe'));
assert.ok(!fs.existsSync(path.join(release, 'project.godot')));
const safePlayed = spawnSync('cmd.exe', ['/d', '/s', '/c', `call "${path.join(release, safeName)}" --headless "two words"`], {
  cwd: root, windowsVerbatimArguments: true, windowsHide: true, timeout: 10000, encoding: 'utf8',
  env: { ...process.env, SAFE_MARKER: probeMarker },
});
assert.equal(safePlayed.status, 23, `${safePlayed.error || ''}\n${safePlayed.stdout}\n${safePlayed.stderr}`);
const [safeCwd, safeArgs] = read(probeMarker).split(/\r?\n/);
assert.equal(safeCwd.toLowerCase(), release.toLowerCase());
assert.equal(safeArgs, '--rendering-method|gl_compatibility|--headless|two words');
console.log('PASS: the shipped safe launcher runs the adjacent EXE from an export-only folder and passes gl_compatibility');
// Nov 30 playtest (Artoo on PR 2457): the normal launcher runs the same EXE from its own folder with the caller's quoted
// arguments and never adds a renderer flag, so the game starts in the project's default renderer (Forward+).
fs.rmSync(probeMarker, { force: true });
const playPlayed = spawnSync('cmd.exe', ['/d', '/s', '/c', `call "${path.join(release, playName)}" --headless "two words"`], {
  cwd: root, windowsVerbatimArguments: true, windowsHide: true, timeout: 10000, encoding: 'utf8',
  env: { ...process.env, SAFE_MARKER: probeMarker },
});
assert.equal(playPlayed.status, 23, `${playPlayed.error || ''}\n${playPlayed.stdout}\n${playPlayed.stderr}`);
const [playCwd, playArgs] = read(probeMarker).split(/\r?\n/);
assert.equal(playCwd.toLowerCase(), release.toLowerCase());
assert.equal(playArgs, '--headless|two words');
console.log('PASS: the shipped normal launcher runs the adjacent EXE from an export-only folder with no renderer flag');

// Try the real Play launcher with a harmless executable in the promoted folder.
const play = path.join(build, 'tools/pc/play_godot.bat');
fs.copyFileSync(path.join(__dirname, 'play_godot.bat'), play);
put(path.join(build, 'godot/project.godot'), '; fake project');
const live = path.join(build, 'export/Voidsworn.exe');
fs.renameSync(live, live + '.fixture');
// Always copy: hard links to node.exe left in kept TEMP scratch pushed it to NTFS's 1023-link limit (issue 1854).
fs.copyFileSync(process.execPath, live);
const marker = path.join(root, 'played.txt');
const launch = path.join(build, 'launch.js');
put(launch, `require('fs').writeFileSync(${JSON.stringify(marker)}, process.execPath);`);
const played = spawnSync('cmd.exe', ['/d', '/s', '/c', `call "${play}" "${launch}"`], {
  cwd: build, windowsVerbatimArguments: true, windowsHide: true, timeout: 10000, encoding: 'utf8',
});
assert.equal(played.status, 0, played.stderr);
const deadline = Date.now() + 5000;
while (!fs.existsSync(marker) && Date.now() < deadline) Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 50);
assert.equal(read(marker).toLowerCase(), live.toLowerCase());
console.log('PASS: Play launches the promoted export in a path with spaces');

// Issue 3398 / 4101: g2_export.bat warm shared Godot import seed reuse, stale/corrupt fallback, and zero seed mutation.
const crypto = require('crypto');
const sha256Text = s => crypto.createHash('sha256').update(s, 'utf8').digest('hex').toLowerCase();
// Its own script, so the fixture's import step can take the same snapshot between the seed and the donor save.
const treeScript = path.join(root, 'tree snapshot.js');
put(treeScript, String.raw`
const crypto = require('crypto'), fs = require('fs'), path = require('path');
const sha256File = p => crypto.createHash('sha256').update(fs.readFileSync(p)).digest('hex').toUpperCase();
const snapshotTree = dir => {
  const out = {};
  const rootSt = fs.lstatSync(dir, { bigint: true });
  out['./'] = { mtimeNs: rootSt.mtimeNs.toString() };
  const walk = cur => {
    for (const entry of fs.readdirSync(cur, { withFileTypes: true }).sort((a, b) => a.name.localeCompare(b.name))) {
      const full = path.join(cur, entry.name);
      const rel = path.relative(dir, full).replace(/\\/g, '/');
      const st = fs.lstatSync(full, { bigint: true });
      if (entry.isDirectory()) {
        out[rel + '/'] = { mtimeNs: st.mtimeNs.toString() };
        walk(full);
      } else {
        out[rel] = { size: Number(st.size), mtimeNs: st.mtimeNs.toString(), hash: sha256File(full) };
      }
    }
  };
  walk(dir);
  return out;
};
module.exports = { sha256File, snapshotTree };
if (require.main === module) fs.writeFileSync(process.argv[3], JSON.stringify(snapshotTree(process.argv[2])));
`);
const { sha256File, snapshotTree } = require(treeScript);
const seedSnap = path.join(root, 'pool after seeding.json');
const seedEnv = poolPath => ({ FIXTURE_NODE: process.execPath, FIXTURE_TREE: treeScript, FIXTURE_POOL: poolPath, FIXTURE_POOL_OUT: seedSnap });
// A passed export may refresh its own donor's age and stage beside it. No file in the pool may change or go.
const poolFiles = tree => Object.fromEntries(Object.entries(tree).filter(([name]) => name !== '.lock' && !name.endsWith('/')));
const backdateTree = (dir, when) => {
  const dirs = [];
  const walk = cur => {
    dirs.push(cur);
    for (const entry of fs.readdirSync(cur, { withFileTypes: true })) {
      const full = path.join(cur, entry.name);
      if (entry.isDirectory()) walk(full);
      else fs.utimesSync(full, when, when);
    }
  };
  walk(dir);
  for (let i = dirs.length - 1; i >= 0; i--) fs.utimesSync(dirs[i], when, when);
};
const makePlaytestAttempt = (pcRoot, attemptName, projectCfgText) => {
  const attempt = path.join(pcRoot, 'playtest_export', attemptName);
  const repo = path.join(attempt, 'new');
  const proj = path.join(repo, 'godot');
  fs.mkdirSync(proj, { recursive: true });
  put(path.join(proj, 'project.godot'), projectCfgText);
  put(path.join(proj, 'hit.png'), 'pixels');
  put(path.join(proj, 'hit.png.import'), 'settings');
  put(path.join(proj, 'gen/v3.txt'), 'no asset build');
  put(path.join(proj, 'gen/manifest.json'), JSON.stringify({ version: 3, complete: true, ships: { V14_23: { v: 3 } } }));
  commitDetail(repo);
  gitExec(repo, ['add', 'godot/project.godot', 'godot/hit.png', 'godot/hit.png.import']);
  gitExec(repo, ['-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.invalid', 'commit', '-qm', 'init']);
  const pin = gitExec(repo, ['rev-parse', 'HEAD']);
  put(path.join(attempt, 'status.txt'), 'start\r\n');
  put(path.join(attempt, 'checkouts.txt'), `new ${pin}\r\n`);
  return { attempt, repo, proj, pin };
};

const fakeGodot = path.join(root, 'fake_godot_console.exe');
put(fakeGodot, 'fake godot engine bytes');
put(path.join(root, 'godot_path.txt'), fakeGodot + '\r\n');
const pcWarm = path.join(root, 'pc_warm');
const ptWarm = makePlaytestAttempt(pcWarm, 'out_20261218_120000_1', 'config_version=5\n');
const stemPs = spawnSync('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command',
  `. "${path.join(__dirname, 'shared_godot_import.ps1')}"; Get-SlotImportBasename 'godot/hit.png'`], {
  encoding: 'utf8', windowsHide: true, timeout: 15000,
});
assert.equal(stemPs.status, 0, stemPs.stderr);
const hitStem = stemPs.stdout.trim();
const compatHash = sha256Text(sha256File(fakeGodot) + sha256File(path.join(ptWarm.proj, 'project.godot')) + '--headless --import');
const poolDir = path.join(pcWarm, 'slots/shared_godot');
const donorDir = path.join(poolDir, `import-${ptWarm.pin}-${compatHash}`);
const donorCtex = path.join(donorDir, 'imported', `${hitStem}.ctex`);
put(donorCtex, 'shared ctex bytes');
const goodCtexHash = sha256File(donorCtex).toLowerCase();
put(path.join(donorDir, 'ready.json'), JSON.stringify({
  assets: [{
    path: 'hit.png.import',
    source: sha256File(path.join(ptWarm.proj, 'hit.png')),
    options: sha256File(path.join(ptWarm.proj, 'hit.png.import')),
    files: [`${hitStem}.ctex`],
    file_hashes: { [`${hitStem}.ctex`]: goodCtexHash },
    stamp: Buffer.from('stamp-ok').toString('base64'),
  }],
}));
put(path.join(poolDir, '.lock'), '');
// Backdate every file and folder in the pool so any unintended touch on the seed is detected tick-for-tick.
const oldTime = new Date('2026-11-01T00:00:00Z');
backdateTree(poolDir, oldTime);
const poolBeforeWarm = snapshotTree(poolDir);

// Restore live export fixtures for g2_export's smoke check (previous test replaced Voidsworn.exe with node.exe).
fs.rmSync(live, { force: true });
fs.renameSync(live + '.fixture', live);
for (const f of files) put(path.join(build, 'export', f), 'last good\r\n');
fs.rmSync(path.join(build, 'export/assets.dll'), { force: true });
fs.rmSync(path.join(build, 'export', safeName), { force: true });
fs.rmSync(path.join(build, 'export', playName), { force: true });

// Case 1: warm shared seed reuse + zero mutation of shared seed (tick-for-tick across every file and folder).
const warmLog = path.join(root, 'shots/g2_export_warm_seed.txt');
put(smokeReport, '{"runs":[{},{}],"errors":0,"softlocks":0}');
const rWarm = spawnSync('cmd.exe', ['/d', '/s', '/c', `call "${job}" "${ptWarm.proj}"`], {
  cwd: build, windowsVerbatimArguments: true, windowsHide: true, timeout: 45000, encoding: 'utf8',
  env: cleanEnv({ G2_NO_PROMOTE: '1', G2_LOG: warmLog, G2_SHARED_ROOT: pcWarm, ...seedEnv(poolDir) }),
});
const warmText = read(warmLog);
assert.equal(rWarm.status, 0, `warm shared seed export failed:\n${warmText}\n${rWarm.stdout}\n${rWarm.stderr}`);
assert.match(warmText, /shared Godot seed: warm reuse .*1 assets, 17 linked bytes \(read-only seed\)/, warmText);
assert.match(warmText, /fixture import saw seeded ctex/, warmText);
assert.ok(fs.existsSync(path.join(ptWarm.proj, '.godot/imported', `${hitStem}.ctex`)), 'seeded ctex must exist in checkout');
assert.ok(fs.existsSync(path.join(ptWarm.proj, '.godot/imported', `${hitStem}.md5`)), 'private md5 stamp must exist in checkout');
assert.deepEqual(JSON.parse(read(seedSnap)), poolBeforeWarm, 'warm seed reuse must never mutate slots/shared_godot');
assert.deepEqual(poolFiles(snapshotTree(poolDir)), poolFiles(poolBeforeWarm), 'a passed warm export keeps every pool file as it was');
assert.match(warmText, /shared Godot donor: import-[0-9a-f]{40}-[0-9a-f]{64} is already in the pool and verified/, warmText);

// Case 2: stale seed (changed project.godot) falls back cleanly to cold --import with zero seed mutation.
backdateTree(poolDir, oldTime);
const ptStale = makePlaytestAttempt(pcWarm, 'out_20261218_120001_2', 'config_version=5\n[rendering]\ntextures/vram_compression/import_etc2_astc=true\n');
const staleSeedLog = path.join(root, 'shots/g2_export_stale_seed.txt');
put(smokeReport, '{"runs":[{},{}],"errors":0,"softlocks":0}');
const rStale = spawnSync('cmd.exe', ['/d', '/s', '/c', `call "${job}" "${ptStale.proj}"`], {
  cwd: build, windowsVerbatimArguments: true, windowsHide: true, timeout: 45000, encoding: 'utf8',
  env: cleanEnv({ G2_NO_PROMOTE: '1', G2_LOG: staleSeedLog, G2_SHARED_ROOT: pcWarm, ...seedEnv(poolDir) }),
});
const staleSeedText = read(staleSeedLog);
assert.equal(rStale.status, 0, `stale seed fallback export failed:\n${staleSeedText}\n${rStale.stdout}\n${rStale.stderr}`);
assert.match(staleSeedText, /shared Godot seed: fallback to cold --import .*incompatible=1/, staleSeedText);
assert.match(staleSeedText, /fixture import cold/, staleSeedText);
// An overnight export comes here without an import of its own, so the cold one gets the time playtest_export gives it.
const coldLimit = (fs.readFileSync(path.join(__dirname, 'jobs/playtest_export.bat'), 'utf8').match(/run (\d+) "%JW_GODOT%" --headless --path "%OJ_REPO%\\godot" --import/) || [])[1];
assert.equal(coldLimit, '5400', 'the cold import limit of playtest_export');
assert.ok(staleSeedText.includes('fixture import project="' + ptStale.proj + '" limit=' + coldLimit), 'the cold import limit of g2_export: ' + staleSeedText);
assert.deepEqual(JSON.parse(read(seedSnap)), poolBeforeWarm, 'stale seed fallback must never mutate slots/shared_godot');
assert.deepEqual(poolFiles(snapshotTree(poolDir)), poolFiles(poolBeforeWarm), 'an import with no provable output is never saved');
assert.match(staleSeedText, /shared Godot donor: not published \(no asset passed verification\)/, staleSeedText);

// Case 3: corrupt seeds (bad JSON, missing ctex, traversal path ../hit.png.import, truncated 3-byte ctex, and
// same-size in-place byte-corrupted ctex) all fall back cleanly to cold --import with exit 0 and zero seed mutation.
const pcCorrupt = path.join(root, 'pc_corrupt');
const ptCorrupt = makePlaytestAttempt(pcCorrupt, 'out_20261218_120002_3', 'config_version=5\n');
const corruptCompat = sha256Text(sha256File(fakeGodot) + sha256File(path.join(ptCorrupt.proj, 'project.godot')) + '--headless --import');
const corruptPool = path.join(pcCorrupt, 'slots/shared_godot');
const corruptSrcHash = sha256File(path.join(ptCorrupt.proj, 'hit.png'));
const corruptOptHash = sha256File(path.join(ptCorrupt.proj, 'hit.png.import'));
const badJsonDonor = path.join(corruptPool, `import-${ptCorrupt.pin}-${corruptCompat}`);
put(path.join(badJsonDonor, 'ready.json'), '{not valid json');
fs.mkdirSync(path.join(badJsonDonor, 'imported'), { recursive: true });
const missingFileDonor = path.join(corruptPool, `import-${'b'.repeat(40)}-${corruptCompat}`);
put(path.join(missingFileDonor, 'ready.json'), JSON.stringify({
  assets: [{
    path: 'hit.png.import',
    source: corruptSrcHash,
    options: corruptOptHash,
    files: [`${hitStem}.ctex`],
    file_hashes: { [`${hitStem}.ctex`]: goodCtexHash },
    stamp: Buffer.from('stamp-ok').toString('base64'),
  }],
}));
fs.mkdirSync(path.join(missingFileDonor, 'imported'), { recursive: true });
const traversalDonor = path.join(corruptPool, `import-${'c'.repeat(40)}-${corruptCompat}`);
put(path.join(traversalDonor, 'imported', `${hitStem}.ctex`), 'shared ctex bytes');
put(path.join(traversalDonor, 'ready.json'), JSON.stringify({
  assets: [{
    path: '../hit.png.import',
    source: corruptSrcHash,
    options: corruptOptHash,
    files: [`${hitStem}.ctex`],
    file_hashes: { [`${hitStem}.ctex`]: goodCtexHash },
    stamp: Buffer.from('stamp-ok').toString('base64'),
  }],
}));
const truncDonor = path.join(corruptPool, `import-${'d'.repeat(40)}-${corruptCompat}`);
put(path.join(truncDonor, 'imported', `${hitStem}.ctex`), 'bad');
put(path.join(truncDonor, 'ready.json'), JSON.stringify({
  assets: [{
    path: 'hit.png.import',
    source: corruptSrcHash,
    options: corruptOptHash,
    files: [`${hitStem}.ctex`],
    file_hashes: { [`${hitStem}.ctex`]: goodCtexHash },
    stamp: Buffer.from('stamp-ok').toString('base64'),
  }],
}));
const sameSizeFlipDonor = path.join(corruptPool, `import-${'e'.repeat(40)}-${corruptCompat}`);
put(path.join(sameSizeFlipDonor, 'imported', `${hitStem}.ctex`), 'Xhared ctex bytes');
put(path.join(sameSizeFlipDonor, 'ready.json'), JSON.stringify({
  assets: [{
    path: 'hit.png.import',
    source: corruptSrcHash,
    options: corruptOptHash,
    files: [`${hitStem}.ctex`],
    file_hashes: { [`${hitStem}.ctex`]: goodCtexHash },
    stamp: Buffer.from('stamp-ok').toString('base64'),
  }],
}));
backdateTree(corruptPool, oldTime);
const corruptBefore = snapshotTree(corruptPool);
const corruptLog = path.join(root, 'shots/g2_export_corrupt_seed.txt');
put(smokeReport, '{"runs":[{},{}],"errors":0,"softlocks":0}');
const rCorrupt = spawnSync('cmd.exe', ['/d', '/s', '/c', `call "${job}" "${ptCorrupt.proj}"`], {
  cwd: build, windowsVerbatimArguments: true, windowsHide: true, timeout: 45000, encoding: 'utf8',
  env: cleanEnv({ G2_NO_PROMOTE: '1', G2_LOG: corruptLog, G2_SHARED_ROOT: pcCorrupt, ...seedEnv(corruptPool) }),
});
const corruptText = read(corruptLog);
assert.equal(rCorrupt.status, 0, `corrupt seed fallback export failed:\n${corruptText}\n${rCorrupt.stdout}\n${rCorrupt.stderr}`);
assert.match(corruptText, /shared Godot seed: fallback to cold --import .*invalidDonor=[1-9]/, corruptText);
assert.match(corruptText, /fixture import cold/, corruptText);
assert.equal(fs.existsSync(path.join(ptCorrupt.proj, '.godot/imported', `${hitStem}.ctex`)), false, 'corrupt seed must not leave ctex in checkout');
assert.equal(fs.existsSync(path.join(ptCorrupt.proj, '.godot/imported', `${hitStem}.md5`)), false, 'corrupt seed must not leave md5 stamp in checkout');
assert.deepEqual(JSON.parse(read(seedSnap)), corruptBefore, 'corrupt seed fallback must never mutate slots/shared_godot');
assert.deepEqual(poolFiles(snapshotTree(corruptPool)), poolFiles(corruptBefore), 'a donor is replaced only by a verified one');

// Case 4: already-warm checkout with truncated 3-byte ctex OR same-size byte-corrupted ctex must be rejected
// (NOT reported as already_warm / warm reuse), unlinked cleanly, and fall back to cold --import with zero donor edits.
for (const [label, payload] of [['warm_trunc', 'bad'], ['warm_same_size_flip', 'Xhared ctex bytes']]) {
  const ptDamaged = makePlaytestAttempt(pcCorrupt, `out_20261218_${label}`, 'config_version=5\n');
  put(path.join(ptDamaged.proj, '.godot/global_script_class_cache.cfg'), 'list=[]\n');
  put(path.join(ptDamaged.proj, '.godot/imported', `${hitStem}.ctex`), payload);
  put(path.join(ptDamaged.proj, '.godot/imported', `${hitStem}.md5`), 'source_md5="0123456789abcdef0123456789abcdef"\n');
  put(path.join(ptDamaged.proj, '.godot/shared_import_links.txt'), `${hitStem}.ctex\t${goodCtexHash}\r\n`);
  backdateTree(corruptPool, oldTime);
  const dmgBefore = snapshotTree(corruptPool);
  const dmgLog = path.join(root, `shots/g2_export_${label}.txt`);
  put(smokeReport, '{"runs":[{},{}],"errors":0,"softlocks":0}');
  const rDmg = spawnSync('cmd.exe', ['/d', '/s', '/c', `call "${job}" "${ptDamaged.proj}"`], {
    cwd: build, windowsVerbatimArguments: true, windowsHide: true, timeout: 45000, encoding: 'utf8',
    env: cleanEnv({ G2_NO_PROMOTE: '1', G2_LOG: dmgLog, G2_SHARED_ROOT: pcCorrupt, ...seedEnv(corruptPool) }),
  });
  const dmgText = read(dmgLog);
  assert.equal(rDmg.status, 0, `${label} fallback export failed:\n${dmgText}\n${rDmg.stdout}\n${rDmg.stderr}`);
  assert.doesNotMatch(dmgText, /checkout already warm|warm reuse/, `${label} must not be reported as warm reuse:\n${dmgText}`);
  assert.match(dmgText, /shared Godot seed: fallback to cold --import/, dmgText);
  assert.match(dmgText, /fixture import cold/, `${label} must unlink damaged ctex before --import:\n${dmgText}`);
  assert.equal(fs.existsSync(path.join(ptDamaged.proj, '.godot/imported', `${hitStem}.ctex`)), false, `${label}: damaged ctex must be unlinked`);
  assert.equal(fs.existsSync(path.join(ptDamaged.proj, '.godot/imported', `${hitStem}.md5`)), false, `${label}: damaged md5 must be unlinked`);
  assert.deepEqual(JSON.parse(read(seedSnap)), dmgBefore, `${label}: fallback must never mutate slots/shared_godot`);
  assert.match(dmgText, /shared Godot donor: this checkout will not be published \(it was imported before its project\.godot was recorded\)/, dmgText);
}
console.log('PASS: g2_export warm shared import seed reuse, malformed/digest/corrupt cold fallback, and zero seed mutation');

// Issue 4359: every export used to start cold because nothing saved a finished import. The import stand-in writes real
// Godot stamps and rewrites project.godot, as Godot can, so the donor has to carry the key recorded before it ran.
const importScript = path.join(root, 'fake import.js');
put(importScript, String.raw`
const crypto = require('crypto'), fs = require('fs'), path = require('path');
const project = process.argv[2], md5 = b => crypto.createHash('md5').update(b).digest('hex');
const out = path.join(project, '.godot/imported');
fs.mkdirSync(out, { recursive: true });
let count = 0;
for (const name of fs.readdirSync(project).filter(n => n.endsWith('.png'))) {
  const stem = name + '-' + md5('res://' + name), stamp = path.join(out, stem + '.md5'), source = md5(fs.readFileSync(path.join(project, name)));
  if (fs.existsSync(stamp) && fs.readFileSync(stamp, 'utf8').includes('source_md5="' + source + '"')) continue;
  const data = Buffer.from('imported ' + name + ' ' + source);
  fs.writeFileSync(path.join(out, stem + '.ctex'), data);
  fs.writeFileSync(stamp, 'source_md5="' + source + '"\ndest_md5="' + md5(data) + '"\n\n');
  count++;
}
fs.writeFileSync(path.join(project, '.godot/global_script_class_cache.cfg'), 'list=[]\n');
fs.appendFileSync(path.join(project, 'project.godot'), '\n[added_by_import]\nx=1\n');
console.log('fixture reimported=' + count);
`);
const fakeBin = path.join(root, 'fake bin');
put(path.join(fakeBin, 'tasklist.bat'), '@echo off\r\nif defined FIXTURE_PLAYING echo "Voidsworn.exe","1"\r\nexit /b 0\r\n');
const gateHeld = path.join(root, 'gate held.ps1');
put(gateHeld, 'param($Check)\nWrite-Output "skipped: fixture"\nexit 3\n');
const pcDonor = path.join(root, 'pc_donor');
fs.mkdirSync(pcDonor);
const donorPool = path.join(pcDonor, 'slots/shared_godot');
const stemOf = name => name + '-' + crypto.createHash('md5').update('res://' + name).digest('hex');
const makeImportable = (jobFolder, name, config) => {
  const made = makePlaytestAttempt(path.join(root, 'staging'), name, config);
  const attempt = path.join(pcDonor, jobFolder, name);
  fs.mkdirSync(path.dirname(attempt), { recursive: true });
  fs.renameSync(made.attempt, attempt);
  const repo = path.join(attempt, 'new'), proj = path.join(repo, 'godot');
  for (const file of ['hit.png', 'more.png']) {
    put(path.join(proj, file), 'pixels of ' + file);
    put(path.join(proj, file + '.import'), '[remap]\nimporter="texture"\npath="res://.godot/imported/' + stemOf(file) + '.ctex"\n\n[deps]\nsource_file="res://' + file + '"\ndest_files=["res://.godot/imported/' + stemOf(file) + '.ctex"]\n');
  }
  gitExec(repo, ['add', 'godot/hit.png', 'godot/hit.png.import', 'godot/more.png', 'godot/more.png.import']);
  gitExec(repo, ['-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.invalid', 'commit', '-qm', 'pictures']);
  const pin = gitExec(repo, ['rev-parse', 'HEAD']);
  put(path.join(attempt, 'checkouts.txt'), 'new ' + pin + '\r\n');
  return { proj, pin };
};
const donorExport = (label, proj, extra) => {
  const donorLog = path.join(root, 'shots/g2_export_' + label + '.txt');
  put(smokeReport, '{"runs":[{},{}],"errors":0,"softlocks":0}');
  const r = spawnSync('cmd.exe', ['/d', '/s', '/c', 'call "' + job + '" "' + proj + '"'], {
    cwd: build, windowsVerbatimArguments: true, windowsHide: true, timeout: 60000, encoding: 'utf8',
    env: cleanEnv({ G2_LOG: donorLog, G2_SHARED_ROOT: pcDonor, FIXTURE_NODE: process.execPath, FIXTURE_IMPORT: importScript,
      ...Object.fromEntries(Object.entries(process.env).filter(([k]) => /^path$/i.test(k)).map(([k, v]) => [k, fakeBin + ';' + v])), ...extra }),
  });
  const text = read(donorLog);
  return { status: r.status, out: r.stdout.split(/\r?\n/), text, said: label + '\n' + text + '\n' + r.stdout + '\n' + r.stderr };
};
// The clean promotion above left one backup of the old export, so only its count can be compared here.
const backups = () => fs.readdirSync(build).filter(n => n.startsWith('export-previous-'));
const oldBackups = backups();
const assertNothingPromoted = label => {
  for (const file of files) assert.equal(read(path.join(build, 'export', file)), 'last good', label + ': live ' + file);
  assert.deepEqual(backups(), oldBackups, label + ': no backup, because nothing was promoted');
};
const donors = () => fs.existsSync(donorPool) ? fs.readdirSync(donorPool).filter(n => n !== '.lock').sort() : [];
const configA = 'config_version=5\n\n[application]\n\nconfig/name="Embers"\nconfig/icon="res://old.png"\n\n[rendering]\n\nx/quality=2\n';
// What the canonical hash keeps of it, written out by hand.
const keptA = 'config_version=5\n\n[application]\n\n\n[rendering]\n\nx/quality=2\n';
const donorKey = sha256Text(sha256File(fakeGodot) + sha256Text(keptA).toUpperCase() + '--headless --import');
const donorName = pin => 'import-' + pin + '-' + donorKey.slice(0, 16);

// The overnight job's checkout: a cold import, a promotion the night gates hold back, and still a saved donor.
const nightJob = makeImportable('opus1663night', 'out_20261223_020000_1', configA);
let d = donorExport('donor_cold', nightJob.proj, { G2_PROMOTE_ONLY_IDLE: '1', G2_PROMOTE_CHECK: gateHeld });
assert.equal(d.status, 3, 'a held promotion is not a failure and not a pass: ' + d.said);
assert.ok(d.out.includes('G2_HELD=the overnight gates no longer hold') && d.out.some(l => /^G2_CANDIDATE=.*export-candidate-/.test(l)), d.said);
assert.match(d.text, /^CANDIDATE: the overnight gates no longer hold, so the live export was not replaced; the candidate stays in /m, d.said);
assert.doesNotMatch(d.text, /^(?:OK|FAIL)\b/m, d.said);
assertCandidateFolder(d.out.find(l => l.startsWith('G2_CANDIDATE=')).slice('G2_CANDIDATE='.length), 'held candidate');
assertNothingPromoted('held candidate');
assert.match(d.text, /shared Godot seed: fallback to cold --import \(shared pool missing\)/, d.said);
assert.match(d.text, /fixture reimported=2/, d.said);
const nightDonor = donorName(nightJob.pin);
assert.ok(d.text.includes('shared Godot donor: published ' + nightDonor + ' with 2 assets'), d.said);
assert.deepEqual(donors(), [nightDonor], 'one finished donor under the key recorded before the import rewrote project.godot');
assert.equal(JSON.parse(read(path.join(donorPool, nightDonor, 'ready.json'))).compat, donorKey);

// The next export has a new icon and version and starts warm. Ryan is playing, so it also ends as a candidate.
const nextJob = makeImportable('playtest_export', 'out_20261223_120000_2', configA.replace('old.png', 'new.png').replace('config/icon', 'config/version="2"\nconfig/icon'));
assert.notEqual(nextJob.pin, nightJob.pin);
const nightFiles = snapshotTree(path.join(donorPool, nightDonor, 'imported'));
d = donorExport('donor_warm', nextJob.proj, { G2_PROMOTE_ONLY_IDLE: '1', FIXTURE_PLAYING: '1' });
assert.equal(d.status, 3, d.said);
assert.ok(d.out.includes('G2_HELD=Voidsworn is running'), d.said);
assertNothingPromoted('Ryan is playing');
assert.match(d.text, /shared Godot seed: warm reuse [0-9a-f]{40}: 2 assets, [1-9][0-9]* linked bytes \(read-only seed\)/, d.said);
assert.match(d.text, /fixture reimported=0/, 'nothing is imported twice: ' + d.said);
const nextDonor = donorName(nextJob.pin);
assert.ok(d.text.includes('shared Godot donor: published ' + nextDonor + ' with 2 assets'), d.said);
assert.deepEqual(donors(), [nightDonor, nextDonor].sort(), 'both pins, one key, no unfinished stage');
assert.equal(JSON.parse(read(path.join(donorPool, nextDonor, 'ready.json'))).compat, donorKey);
assert.deepEqual(snapshotTree(path.join(donorPool, nightDonor, 'imported')), nightFiles, 'saving borrowed outputs again leaves the first donor as it was');
for (const file of ['hit.png', 'more.png']) {
  for (const ext of ['.ctex', '.md5']) assert.ok(fs.existsSync(path.join(nextJob.proj, '.godot/imported', stemOf(file) + ext)), 'the checkout keeps ' + file + ext);
  assert.equal(fs.statSync(path.join(nextJob.proj, '.godot/imported', stemOf(file) + '.ctex'), { bigint: true }).ino, fs.statSync(path.join(donorPool, nightDonor, 'imported', stemOf(file) + '.ctex'), { bigint: true }).ino, 'one copy on disk: ' + file);
}

// A failed export saves nothing. G2_SEEDED_PROJECT skips the second look at the pool for exactly this project.
const failedJob = makeImportable('playtest_export', 'out_20261223_120001_3', configA);
d = donorExport('donor_failed', failedJob.proj, { FIXTURE_FAILURE: 'package', G2_SEEDED_PROJECT: failedJob.proj });
assert.equal(d.status, 1, d.said);
assert.match(d.text, /shared Godot seed: skipped, the caller already seeded and imported this checkout/, d.said);
assert.doesNotMatch(d.text, /shared Godot (?:seed: (?:warm|fallback)|donor:)/, d.said);
assert.deepEqual(donors(), [nightDonor, nextDonor].sort(), 'a failed export publishes no donor');

// A donor that cannot be saved is one log line. The export still passes and is promoted.
fs.rmSync(donorPool, { recursive: true, force: true });
put(donorPool, 'not a folder');
const blockedJob = makeImportable('playtest_export', 'out_20261223_120002_4', configA);
d = donorExport('donor_blocked', blockedJob.proj, { G2_SEEDED_PROJECT: nextJob.proj });
assert.equal(d.status, 0, d.said);
assert.match(d.text, /shared Godot seed: fallback to cold --import/, 'another project does not skip the seed: ' + d.said);
assert.match(d.text, /shared Godot donor: not published \(.+\); the export is not affected/, d.said);
assert.match(d.text, /^OK: /m, d.said);
assert.equal(read(path.join(build, 'export/Voidsworn.exe')), 'candidate', 'the export was promoted');
assert.equal(fs.readFileSync(donorPool, 'utf8'), 'not a folder');
console.log('PASS: g2_export saves a verified donor after a pass or a held promotion, the next export starts warm through an icon change, and a failed export or a failed save changes nothing else');
} finally {
  try { fs.rmSync(root, { recursive: true, force: true }); } catch {}
}
