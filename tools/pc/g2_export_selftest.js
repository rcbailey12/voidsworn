'use strict';
// The actual batch job runs against fake templates and a fake tmo, with no Godot or GPU.
const assert = require('assert');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { spawnSync } = require('child_process');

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
put(path.join(app, 'Godot/export_templates/4.7.2.stable/windows_release_x86_64.exe'), 'stub');
put(path.join(root, 'godot_path.txt'), 'unused fake Godot.exe\r\n');
put(path.join(build, 'godot/gen/v3.txt'), 'no asset build');
put(path.join(build, 'godot/gen/manifest.json'), JSON.stringify({ version: 3, complete: true, ships: { V14_23: { v: 3 } } }));
fs.mkdirSync(path.dirname(log));
for (const f of files) put(path.join(build, 'export', f), 'last good\r\n');
put(path.join(build, 'tools/pc/tmo.bat'), [
  '@echo off',
  'if "%~6"=="--export-release" goto export',
  'if "%~6"=="--script" goto assets',
  'if "%~5"=="--check-export" goto package',
  'if "%~5"=="--bot-runs" goto smoke',
  'if "%~6"=="--import" exit /b 0',
  'exit /b 99',
  ':assets',
  'echo fixture asset build',
  'if "%FIXTURE_FAILURE%"=="assets-crash" exit /b -1073741819',
  'if "%FIXTURE_FAILURE%"=="assets-incomplete" exit /b 2',
  'exit /b 0',
  ':export',
  'for %%F in (Voidsworn.exe Voidsworn.console.exe Voidsworn.pck assets.dll) do echo candidate>"%~dp8%%F"',
  'if "%FIXTURE_FAILURE%"=="export" exit /b 51',
  'if "%FIXTURE_FAILURE%"=="export-crash" exit /b -1073741819',
  'exit /b 0',
  ':package',
  'echo fixture package check',
  'call :check "%~f2"',
  'if errorlevel 1 exit /b 54',
  'if "%FIXTURE_FAILURE%"=="package" exit /b 52',
  'if "%FIXTURE_FAILURE%"=="package-crash" exit /b -1073741819',
  'exit /b 0',
  ':smoke',
  'echo fixture smoke check',
  'call :check "%~f2"',
  'if errorlevel 1 exit /b 55',
  'if "%FIXTURE_FAILURE%"=="smoke" exit /b 53',
  'if "%FIXTURE_FAILURE%"=="promotion" move "%~dp2." "%~dp2..\\unavailable-candidate" >nul',
  // Issue 1365: the smoke's report is the ninth argument after the program; write the one this case needs.
  'shift & shift & shift & shift & shift & shift & shift & shift & shift',
  'echo fixture smoke report path %~nx1',
  'echo ok the asset builder ran without script errors',
  'if "%FIXTURE_FAILURE%"=="parse" echo SCRIPT ERROR: Parse Error: Expected end of statement',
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
  for (const key of ['G2_EXPORT_TO', 'G2_NO_PROMOTE', 'G2_LOG', 'G2_PROMOTE_ONLY_IDLE', 'G2_PROMOTE_CHECK']) {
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
assertCandidateFolder(namedDest, 'G2_EXPORT_TO');
assertLiveUntouched('G2_EXPORT_TO');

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

// Report-level failures: the smoke exits 0, so only the report and output checks can stop the promotion (issue 1365).
const reportFailures = ['no-report', 'stale-report', 'one-run', 'errors', 'softlocks', 'parse'];
for (const failure of ['export', 'package', 'smoke', ...reportFailures, 'promotion', '']) {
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
  assert.equal(text.includes('fixture smoke check'), !['export', 'package'].includes(failure), text);
  assert.equal(/^OK:/m.test(text), !failure);
  if (reportFailures.includes(failure)) assert.match(text, /^FAIL: (?:the smoke|smoke)/m, `${failure}: ${text}`);
  // Artoo on PR 1366: the gate reads only this candidate's own report and output, never the fixed-name copies
  if (!['export', 'package', 'smoke'].includes(failure)) {
    assert.match(text, /^fixture smoke report path g2_export_smoke_[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\.json$/m, text);
    assert.deepEqual(fs.readdirSync(path.dirname(smokeReport)).filter(n => /^g2_export_smoke.*[0-9a-f]{12}\./.test(n)), [], `${failure}: per-run smoke files left behind`);
    assert.ok(fs.existsSync(path.join(root, 'shots/g2_export_smoke_output.txt')), `${failure}: the latest smoke output for people`);
  }
  if (failure === 'no-report') assert.ok(!fs.existsSync(smokeReport), 'the old fixed-name report is gone when this run wrote none');
  if (['stale-report', 'one-run', 'errors', 'softlocks', 'parse', ''].includes(failure)) assert.ok(fs.existsSync(smokeReport), `${failure}: the latest report for people`);
  if (failure === 'stale-report') assert.match(text, /older than this run/, text);
  if (failure === 'parse') assert.match(text, /has a script error: SCRIPT ERROR: Parse Error/, text);
  if (!failure) assert.match(text, /smoke report checked: 2 runs, 0 errors, 0 softlocks/);
}
console.log('PASS: export, check, smoke report (missing, stale, short, errors, softlocks, parse error) and promotion failures keep the live build; a clean run promotes all companions together');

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
} finally {
  try { fs.rmSync(root, { recursive: true, force: true }); } catch {}
}
