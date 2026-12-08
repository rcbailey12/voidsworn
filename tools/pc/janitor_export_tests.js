'use strict';
// Issue 3076. Driven by janitor_r455_tests.js inside its TEMP fixture: old export folders after a promote (g2_export.bat's
// janitor --after-export call) and in every janitor run (keeps the newest candidate), plus a TEMP folder that vanishes
// in the middle of a janitor scan.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const guid = n => `0000000${n}-aaaa-4bbb-8ccc-${String(n).padStart(12, '0')}`;

function exportTree({ root, put, dateTree, now }) {
  const build = path.join(root, 'build');
  fs.rmSync(build, { recursive: true, force: true });
  const hoursAgo = h => new Date(Date.parse(now) - h * 3600e3);
  const folder = (name, hours, extra = {}) => {
    const dir = path.join(build, name);
    put(path.join(dir, 'Voidsworn.pck'), name);
    put(path.join(dir, 'Voidsworn.exe'), 'exe');
    for (const [file, text] of Object.entries(extra)) put(path.join(dir, file), text);
    dateTree(dir, hoursAgo(hours));
    return dir;
  };
  return {
    build,
    live: folder('export', 30),
    oldCandidate: folder(`export-candidate-${guid(1)}`, 50),
    keptOpen: folder(`export-candidate-${guid(2)}`, 49, { 'KEEP_3001.txt': 'Board: hold for the 3001 look check' }),
    keptClosed: folder(`export-candidate-${guid(3)}`, 48, { 'KEEP_note.txt': 'held for issue #3002' }),
    keptNoIssue: folder(`export-candidate-${guid(4)}`, 47, { 'KEEP_me.txt': 'please keep' }),
    busy: folder(`export-candidate-${guid(5)}`, 1),
    dayOldCandidate: folder(`export-candidate-${guid(6)}`, 20),
    oldPrevious: folder(`export-previous-${guid(7)}`, 70),
    playtest: folder('export-previous-pt1122', 300),
    newestPrevious: folder(`export-previous-${guid(8)}`, 30),
    oldTest: folder('export-3055-a5afda25', 8),
    busyTest: folder('export-3055-e514548c', 1),
  };
}

function testExportCleanup({ root, put, dateTree, run, shell, tools, fixture, now, env }) {
  put(path.join(fixture, 'issue-states.json'), JSON.stringify({ 3001: 'open', 3002: 'closed' }));
  const janitor = ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', path.join(tools, 'janitor.ps1')];

  // 1. Right after a promote: every older candidate goes, except KEEP'd and busy ones; one previous stays.
  let t = exportTree({ root, put, dateTree, now });
  const before = new Set(fs.readdirSync(root));
  let log = run(shell, [...janitor, '--after-export', t.build + path.sep + '.', `export-candidate-${guid(9)}`]);
  for (const gone of [t.oldCandidate, t.keptClosed, t.dayOldCandidate, t.oldPrevious, t.playtest, t.oldTest]) {
    assert(!fs.existsSync(gone), `after-export removal ${gone}\n${log}`);
  }
  for (const kept of [t.live, t.keptOpen, t.keptNoIssue, t.busy, t.newestPrevious, t.busyTest]) {
    assert(fs.existsSync(kept), `after-export keep ${kept}\n${log}`);
  }
  assert.match(log, /old export removed: .*export-candidate-00000001-.* \(\d+ bytes/);
  assert.match(log, /old export kept: .*a KEEP note names open issue #3001/);
  assert.match(log, /old export kept: .*a KEEP note names no issue/);
  assert.match(log, /old export kept: .*written in the last 3 hours/);
  const logs = fs.readdirSync(root).filter(n => !before.has(n) && /^janitor_\d{8}-\d{4}-[0-9a-f]{32}\.txt$/.test(n));
  assert.equal(logs.length, 1, `one janitor log for the after-export run: ${logs}`);
  assert.match(fs.readFileSync(path.join(root, logs[0]), 'utf8'), /old export removed: .*export-previous-pt1122/);

  // A build folder other than the PC's own is refused, and nothing is touched.
  t = exportTree({ root, put, dateTree, now });
  const elsewhere = path.join(fixture, 'not-the-build');
  fs.cpSync(t.build, elsewhere, { recursive: true });
  const refused = spawnStatus(env, shell, [...janitor, '--after-export', elsewhere, `export-candidate-${guid(9)}`]);
  assert.match(refused, /old exports skipped: usage/);
  assert.equal(fs.readdirSync(elsewhere).length, 12);

  // 2. The janitor's own pass (the nightly backstop) also keeps the newest candidate, here the busy one.
  log = run(shell, [...janitor.slice(0, -1), put(path.join(fixture, 'export-pass.ps1'), `
$source = [IO.File]::ReadAllText((Join-Path $env:R455_TOOLS 'janitor.ps1'))
$definitions = $source.Substring(0, $source.IndexOf(([string][char]10) + '$trigger = $args[0]')).Replace('$PSScriptRoot', '$env:R455_TOOLS')
. ([scriptblock]::Create($definitions))
$root = Join-Path $env:USERPROFILE 'Downloads/voidsworn_test'
$now = [DateTime]::Parse($env:PC_TEST_JANITOR_NOW).ToUniversalTime()
Log 'fixture: dry run'
Clear-ExportFolders (Join-Path $root 'build') '' $true $now
Log 'fixture: live run'
Clear-ExportFolders (Join-Path $root 'build') '' $false $now
`)], undefined, { R455_TOOLS: tools });
  const [, dry] = log.split(/^fixture: .*\r?\n/m);
  assert.equal((dry.match(/^old export would remove: /gm) || []).length, 6, log);
  for (const gone of [t.oldCandidate, t.keptClosed, t.dayOldCandidate, t.oldPrevious, t.playtest, t.oldTest]) {
    assert(!fs.existsSync(gone), `janitor removal ${gone}\n${log}`);
  }
  for (const kept of [t.live, t.keptOpen, t.keptNoIssue, t.busy, t.newestPrevious, t.busyTest]) {
    assert(fs.existsSync(kept), `janitor keep ${kept}\n${log}`);
  }
  console.log('PASS janitor_export_tests: after a promote and in every janitor run, old export candidates and all but the newest previous export go; KEEP notes on open issues, busy folders and the live export stay');
}

function testVanishedTemp({ run, shell, tools, temp }) {
  // Dec 6 15:20 UTC: an after-job janitor inherited its finished job's private TEMP, already removed, and stopped.
  const gone = path.join(temp, 'voidsworn-run-' + 'd'.repeat(32));
  assert(!fs.existsSync(gone));
  const log = run(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', path.join(tools, 'janitor.ps1'), '--dry-run'],
    undefined, { PC_RUN_TEMP: gone });
  assert.doesNotMatch(log, /janitor stopped/, log);
  assert.match(log, /time: TEMP folders done/, log);
  assert.match(log, /^all done$/m, log);
  console.log('PASS janitor_export_tests: a janitor started with a removed job TEMP scans the shared TEMP and finishes');
}

function spawnStatus(env, shell, args) {
  // The refusal exits 1; read its output without failing the fixture's run helper.
  const { spawnSync } = require('node:child_process');
  const r = spawnSync(shell, args, { encoding: 'utf8', env, timeout: 120000, windowsHide: true });
  assert.equal(r.status, 1, `${r.stdout}\n${r.stderr}`);
  return r.stdout;
}

module.exports = { testExportCleanup, testVanishedTemp };
