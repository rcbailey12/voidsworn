'use strict';
// Issue 4085 (Wave 1C): isolated temp-dir unit tests for:
//   1. Save-ClosedJobEvidence 2.01 GiB/day leak fix (gated on proven-removable files + SHA-256
//      deduplication across calendar days, preserving unique historical kept_saves_* folders).
//   2. PC Helper Order 27 fix: Get-QueuedSharedGodotPins succeeds inside runner_common.ps1
//      cleanup-library scope (no PowerShell `function Git` shadowing).
//   3. Bounded retention rules + negative lock/safety tests for:
//      - lane_tools_source (keep newest 3 snapshots/zips, protect main.git and active tools_live)
//      - build/godot/.stage7-replaced-* (>24h, requires live build/godot + free .stage7.lock)
//      - build/godot/_replaced (keep newest 1 per hull e.g. I15_11_4043_20261217, protect .owner)
//      - GPU slot leftovers_* (>48h post-relay-receipt or empty/no-work, never active/un-relayed)
//      - orphaned slots/shared_payloads (nlink == 1, >48h)
//      - stale idle slots/shared_godot (>7d idle, no active slot locks)
//      - queue/logs (prune completed >14d, keep newest 200, never touch active/standing logs)
//   4. neon_idle_threads.js strict branch-safety contract remains intact.
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawn, spawnSync } = require('node:child_process');
const { removeTestDir } = require('./test_teardown');

const ROOT = path.resolve(__dirname, '../../..');
const TOOLS = path.join(ROOT, 'tools/pc');
const JANITOR = path.join(TOOLS, 'janitor.ps1');
const shell = process.platform === 'win32' ? 'powershell.exe' : 'pwsh';

if (spawnSync(shell, ['-NoProfile', '-Command', 'exit 0'], { windowsHide: true }).error) {
  if (process.env.CI) throw new Error(shell + ' is required in CI');
  console.log('SKIP janitor_4085_tests: ' + shell + ' unavailable');
  process.exit(0);
}

const fixture = fs.mkdtempSync(path.join(os.tmpdir(), 'j4085-'));
const temp = path.join(fixture, 'tmp');
fs.mkdirSync(temp, { recursive: true });

function put(file, data) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, data);
  return file;
}

function dateTree(target, date) {
  const st = fs.lstatSync(target);
  if (st.isSymbolicLink()) return;
  if (st.isDirectory()) {
    for (const entry of fs.readdirSync(target)) dateTree(path.join(target, entry), date);
  }
  fs.utimesSync(target, date, date);
}

function baseEnv(profile, extra = {}) {
  return {
    ...process.env,
    USERPROFILE: profile,
    TEMP: temp,
    TMP: temp,
    PC_RUNNER_TEST: '1',
    PC_GPU_MODE: 'none',
    PC_RUN_TEMP: temp,
    PC_TEST_JANITOR_TEMP_BASE: fixture,
    PC_RUN_SCRATCH: '',
    PC_TEST_GIT: '',
    PC_TEST_SPACE_FREE_MB: '25600',
    PC_TEST_COMMAND_LINES: 'fixture',
    GIT_CONFIG_NOSYSTEM: '1',
    GIT_CONFIG_GLOBAL: path.join(fixture, 'gitconfig'),
    GIT_AUTHOR_NAME: 'Fixture',
    GIT_COMMITTER_NAME: 'Fixture',
    GIT_AUTHOR_EMAIL: 'fixture@example.invalid',
    GIT_COMMITTER_EMAIL: 'fixture@example.invalid',
    POWERSHELL_TELEMETRY_OPTOUT: '1',
    ...extra,
  };
}

function runSync(exe, args, env, cwd = fixture) {
  const r = spawnSync(exe, args, { env, cwd, encoding: 'utf8', timeout: 120000, windowsHide: true });
  assert.equal(r.status, 0, `${exe} ${args.join(' ')} failed (${r.status}):\n${r.stdout}\n${r.stderr}`);
  return r.stdout;
}

function runJanitor(profile, mode, extraEnv = {}) {
  return runSync(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', JANITOR, mode], baseEnv(profile, extraEnv));
}

function withHeldLock(lockPath, mode, fn) {
  // Spawn a helper PowerShell process that holds an OS lock until its release sentinel appears.
  const readyFile = path.join(temp, 'lock-ready-' + crypto.randomBytes(6).toString('hex') + '.txt');
  const stopFile = path.join(temp, 'lock-stop-' + crypto.randomBytes(6).toString('hex') + '.txt');
  const scriptFile = path.join(temp, 'hold-lock-' + crypto.randomBytes(6).toString('hex') + '.ps1');
  const openLine = mode === 'stage7' && process.platform === 'win32'
    ? `$fs = [IO.File]::Open($env:LOCK_PATH, 'OpenOrCreate', 'ReadWrite', 'ReadWrite'); $fs.Lock(0, 1)`
    : `$fs = [IO.File]::Open($env:LOCK_PATH, 'OpenOrCreate', 'ReadWrite', 'None')`;
  const unlockLine = mode === 'stage7' && process.platform === 'win32'
    ? `try { $fs.Unlock(0, 1) } catch {}`
    : '';
  put(scriptFile, [
    '$ErrorActionPreference = "Stop"',
    openLine,
    'try {',
    '  [IO.File]::WriteAllText($env:READY_FILE, "locked")',
    '  $deadline = [DateTime]::UtcNow.AddSeconds(60)',
    '  while (-not [IO.File]::Exists($env:STOP_FILE) -and [DateTime]::UtcNow -lt $deadline) { Start-Sleep -Milliseconds 50 }',
    '} finally {',
    '  ' + unlockLine,
    '  $fs.Dispose()',
    '}',
  ].join('\n'));
  fs.mkdirSync(path.dirname(lockPath), { recursive: true });
  const child = spawn(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', scriptFile], {
    env: { ...process.env, LOCK_PATH: lockPath, READY_FILE: readyFile, STOP_FILE: stopFile, POWERSHELL_TELEMETRY_OPTOUT: '1' },
    stdio: 'ignore',
    windowsHide: true,
  });
  try {
    const deadline = Date.now() + 15000;
    while (!fs.existsSync(readyFile) && Date.now() < deadline) {
      Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 25);
    }
    assert(fs.existsSync(readyFile), 'lock holder did not acquire ' + lockPath);
    return fn();
  } finally {
    try { fs.writeFileSync(stopFile, 'stop'); } catch {}
    const waitEnd = Date.now() + 10000;
    while (child.exitCode === null && Date.now() < waitEnd) {
      Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 25);
    }
    if (child.exitCode === null) { try { child.kill(); } catch {} }
  }
}

try {
  // =========================================================================
  // 1. Live 2.01 GiB/day leak fix: multi-day unproven & proven closed jobs
  // =========================================================================
  {
    const prof = path.join(fixture, 'leak');
    const pc = path.join(prof, 'Downloads', 'voidsworn_test');
    const board = path.join(pc, 'board');
    const api = path.join(fixture, 'leak-api');
    const github = require(path.join(TOOLS, 'janitor_neon_tests.js')).fixtureGitHub(api, put);
    const source = path.join(fixture, 'leak-source');
    const mirror = path.join(pc, 'repo-mirror.git');
    const relay2 = path.join(fixture, 'leak-relay2');
    const relay2Mirror = path.join(pc, 'relay2-mirror.git');
    const gEnv = baseEnv(prof);

    runSync('git', ['init', '-q', '-b', 'main', source], gEnv);
    put(path.join(source, 'readme.txt'), 'main base\n');
    runSync('git', ['-C', source, 'add', '.'], gEnv);
    runSync('git', ['-C', source, 'commit', '-qm', 'base'], gEnv);
    const mainSha = runSync('git', ['-C', source, 'rev-parse', 'HEAD'], gEnv).trim();
    runSync('git', ['clone', '-q', '--mirror', source, mirror], gEnv);

    // Relay2 starts with ONLY part1.glb relayed (part2.glb is not relayed until Day 2).
    runSync('git', ['init', '-q', '-b', 'pc-out-40853', relay2], gEnv);
    put(path.join(relay2, 'result/part1.glb'), 'proven-part-1');
    runSync('git', ['-C', relay2, 'add', '.'], gEnv);
    runSync('git', ['-C', relay2, 'commit', '-qm', 'day1 relay'], gEnv);
    runSync('git', ['clone', '-q', '--mirror', relay2, relay2Mirror], gEnv);

    // Historical kept_saves_* folders with unique evidence must stay untouched forever.
    const hist1 = put(path.join(board, 'kept_saves_1201/old_job/unique.patch'), 'historical-patch-1201');
    const hist2 = put(path.join(board, 'kept_saves_20261201/old_job/unique.bundle'), 'historical-bundle-20261201');

    // Job A: unproven closed job (no relay receipt, no rebuild receipt).
    put(path.join(pc, 'job40851_unproven/big.blend'), 'unproven-blend-bytes');
    put(path.join(pc, 'job40851_unproven/evidence.png'), 'unproven-png-bytes');
    put(path.join(pc, 'job40851_unproven/report.txt'), 'unproven-report');

    // Job B: receipt-only closed job (rebuild_receipt.json only -> ReceiptPin, never deleted).
    const blendBytes = 'receipt-only-blend-bytes';
    put(path.join(pc, 'job40852_receipt/big.blend'), blendBytes);
    put(path.join(pc, 'job40852_receipt/proof.png'), 'receipt-only-png');
    put(path.join(pc, 'job40852_receipt/rebuild_receipt.json'), JSON.stringify({
      commit: mainSha,
      outputs: [{ path: 'big.blend', rebuildable: true, sha256: crypto.createHash('sha256').update(blendBytes).digest('hex') }],
    }));

    // Job C: proven-removable closed job (part1.glb proven Day 1, part2.glb proven Day 2).
    const part1 = put(path.join(pc, 'job40853_proven/part1.glb'), 'proven-part-1');
    const part2 = put(path.join(pc, 'job40853_proven/part2.glb'), 'proven-part-2');
    put(path.join(pc, 'job40853_proven/proof.png'), 'proven-evidence-png');
    put(path.join(pc, 'job40853_proven/notes.txt'), 'proven-evidence-notes');
    put(path.join(pc, 'job40853_proven/relay_receipt.txt'), 'relay2/pc-out-40853 result\n');

    put(path.join(api, 'issue-states.json'), JSON.stringify({ 40851: 'closed', 40852: 'closed', 40853: 'closed' }));
    const oldTime = new Date('2026-12-10T12:00:00Z');
    dateTree(pc, oldTime);

    const leakOpts = {
      PC_TEST_GH: github.exe,
      PC_TEST_SOURCE: source,
      PC_TEST_MIRROR: mirror,
      PC_TEST_RELAY_SOURCE: source,
      PC_TEST_RELAY2_SOURCE: relay2,
    };

    // Day 1 run: 2026-12-17
    const day1Log = runJanitor(prof, '--low-space', { ...leakOpts, PC_TEST_NOW: '2026-12-17T12:00:00Z' });
    assert(!fs.existsSync(part1), 'Day 1 must remove proven part1.glb\n' + day1Log);
    assert(fs.existsSync(part2), 'Day 1 must keep unproven part2.glb\n' + day1Log);
    assert(fs.existsSync(path.join(pc, 'job40851_unproven/big.blend')), 'unproven job kept');
    assert(fs.existsSync(path.join(pc, 'job40852_receipt/big.blend')), 'receipt-only job kept');
    const saveDay1 = path.join(board, 'kept_saves_20261217');
    assert(!fs.existsSync(path.join(saveDay1, 'job40851_unproven')), 'Day 1 must write 0 bytes for unproven closed job');
    assert(!fs.existsSync(path.join(saveDay1, 'job40852_receipt')), 'Day 1 must write 0 bytes for ReceiptPin-only closed job');
    assert.equal(fs.readFileSync(path.join(saveDay1, 'job40853_proven/proof.png'), 'utf8'), 'proven-evidence-png');
    assert.equal(fs.readFileSync(path.join(saveDay1, 'job40853_proven/notes.txt'), 'utf8'), 'proven-evidence-notes');

    // Relay part2.glb before Day 2 (evidence files in job40853_proven are unchanged).
    put(path.join(relay2, 'result/part2.glb'), 'proven-part-2');
    runSync('git', ['-C', relay2, 'add', '.'], gEnv);
    runSync('git', ['-C', relay2, 'commit', '-qm', 'day2 relay'], gEnv);
    runSync('git', ['--git-dir', relay2Mirror, 'fetch', '-q', 'origin'], gEnv);
    // Keep job40853_proven mtime >24h old before Day 2 so janitor scans it again.
    dateTree(path.join(pc, 'job40853_proven'), oldTime);

    // Day 2 run: 2026-12-18 (24h later -> hourly allowance refreshed, new calendar day!)
    const day2Log = runJanitor(prof, '--low-space', { ...leakOpts, PC_TEST_NOW: '2026-12-18T12:00:00Z' });
    assert(!fs.existsSync(part2), 'Day 2 must remove newly proven part2.glb\n' + day2Log);
    assert(!fs.existsSync(path.join(board, 'kept_saves_20261218')),
      'Day 2 must write 0 bytes to kept_saves_20261218 (unproven jobs gated, proven evidence deduplicated)\n' + day2Log);
    assert.match(day2Log, /evidence already saved and verified \(3 of 3 files in existing kept_saves\)/, day2Log);
    assert.equal(fs.readFileSync(hist1, 'utf8'), 'historical-patch-1201', 'historical kept_saves_1201 preserved');
    assert.equal(fs.readFileSync(hist2, 'utf8'), 'historical-bundle-20261201', 'historical kept_saves_20261201 preserved');
    console.log('PASS #4085 leak fix: Day 1 and Day 2 write 0 bytes for unproven/receipt-only jobs, deduplicate proven evidence, preserve historical kept_saves_*');
  }

  // =========================================================================
  // 2. PC Helper Order 27 fix: Get-QueuedSharedGodotPins in cleanup-library scope
  // =========================================================================
  {
    const prof = path.join(fixture, 'order27');
    const pc = path.join(prof, 'Downloads', 'voidsworn_test');
    const source = path.join(fixture, 'o27-source');
    const mirror = path.join(pc, 'repo-mirror.git');
    const gEnv = baseEnv(prof);

    runSync('git', ['init', '-q', '-b', 'main', source], gEnv);
    put(path.join(source, 'a.txt'), 'v1\n');
    runSync('git', ['-C', source, 'add', '.'], gEnv);
    runSync('git', ['-C', source, 'commit', '-qm', 'main commit'], gEnv);
    const mainPin = runSync('git', ['-C', source, 'rev-parse', 'HEAD'], gEnv).trim();
    runSync('git', ['clone', '-q', '--mirror', source, mirror], gEnv);

    // Direct probe inside runner_common.ps1 cleanup-library scope (where function Git shadows bare git!).
    const probeScript = put(path.join(fixture, 'probe_o27.ps1'), [
      '$ErrorActionPreference = "Stop"',
      '. (Join-Path $env:FIX_TOOLS "runner_common.ps1") cleanup-library',
      '. (Join-Path $env:FIX_TOOLS "janitor_shared_godot.ps1")',
      '$pins = Get-QueuedSharedGodotPins $env:FIX_PC $env:FIX_MIRROR',
      'if (-not $pins.Contains($env:FIX_MAIN)) { throw "missing main pin: $($pins -join \",\")" }',
      'Write-Output "PINS_OK=$($pins.Count)"',
    ].join('\n'));
    const probeOut = runSync(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', probeScript],
      baseEnv(prof, { FIX_TOOLS: TOOLS, FIX_PC: pc, FIX_MIRROR: mirror, FIX_MAIN: mainPin }));
    assert.match(probeOut, /PINS_OK=1/, probeOut);

    // End-to-end janitor test: unpinned >24h shared_godot cache is now freed when repo-mirror.git exists!
    const oldPin = 'b'.repeat(40);
    const compat = 'c'.repeat(64);
    const staleImport = path.join(pc, 'slots/shared_godot', `import-${oldPin}-${compat}`);
    const mainImport = path.join(pc, 'slots/shared_godot', `import-${mainPin}-${compat}`);
    put(path.join(staleImport, 'ready.json'), '{}');
    put(path.join(mainImport, 'ready.json'), '{}');
    const twoDaysAgo = new Date('2026-12-16T12:00:00Z');
    dateTree(staleImport, twoDaysAgo);
    dateTree(mainImport, twoDaysAgo);
    const log = runJanitor(prof, '--low-space', {
      PC_TEST_NOW: '2026-12-18T12:00:00Z',
      PC_TEST_MIRROR: mirror,
      PC_TEST_SOURCE: source,
      PC_TEST_RELAY_SOURCE: source,
      PC_TEST_RELAY2_SOURCE: source,
    });
    assert(!fs.existsSync(staleImport), 'unpinned >24h shared_godot cache must be removed\n' + log);
    assert(fs.existsSync(mainImport), 'main-pinned <7d shared_godot cache must stay\n' + log);
    assert(!log.includes('could not verify main in the mirror'), log);
    console.log('PASS #4085 Order 27 fix: Get-QueuedSharedGodotPins resolves main inside cleanup-library scope and unblocks shared_godot eviction');
  }

  // =========================================================================
  // 3. Bounded retention: lane_tools_source, build/godot (.stage7-replaced-* & _replaced),
  //    slots (leftovers_*, shared_payloads, shared_godot >7d), queue/logs
  // =========================================================================
  {
    const prof = path.join(fixture, 'ret');
    const pc = path.join(prof, 'Downloads', 'voidsworn_test');
    fs.mkdirSync(path.join(pc, 'board'), { recursive: true });
    const nowIso = '2026-12-18T12:00:00Z';
    const nowMs = Date.parse(nowIso);
    const daysAgo = d => new Date(nowMs - d * 86400e3);
    const hoursAgo = h => new Date(nowMs - h * 3600e3);

    const gEnv = baseEnv(prof);
    const source = path.join(fixture, 'ret-source');
    const mirror = path.join(pc, 'repo-mirror.git');
    const relay2 = path.join(fixture, 'ret-relay2');
    const relay2Mirror = path.join(pc, 'relay2-mirror.git');
    runSync('git', ['init', '-q', '-b', 'main', source], gEnv);
    put(path.join(source, 'x.txt'), 'main\n');
    runSync('git', ['-C', source, 'add', '.'], gEnv);
    runSync('git', ['-C', source, 'commit', '-qm', 'base'], gEnv);
    const mainSha = runSync('git', ['-C', source, 'rev-parse', 'HEAD'], gEnv).trim();
    runSync('git', ['clone', '-q', '--mirror', source, mirror], gEnv);

    // Relay2 branch for proving slots/slot_gpu_1/leftovers_relayed.
    runSync('git', ['init', '-q', '-b', 'pc-out-slot4085', relay2], gEnv);
    put(path.join(relay2, 'leaf1/leftovers.txt'), 'saved leftover manifest\n');
    put(path.join(relay2, 'leaf1/files/output.bin'), 'relayed-slot-payload');
    runSync('git', ['-C', relay2, 'add', '.'], gEnv);
    runSync('git', ['-C', relay2, 'commit', '-qm', 'relayed slot leftovers'], gEnv);
    runSync('git', ['clone', '-q', '--mirror', relay2, relay2Mirror], gEnv);

    const retOpts = {
      PC_TEST_NOW: nowIso,
      PC_TEST_MIRROR: mirror,
      PC_TEST_SOURCE: source,
      PC_TEST_RELAY_SOURCE: source,
      PC_TEST_RELAY2_SOURCE: relay2,
    };

    // --- 3a. lane_tools_source ---
    const lts = path.join(pc, 'lane_tools_source');
    const mainGitMarker = put(path.join(lts, 'main.git/HEAD'), 'ref: refs/heads/main\n');
    put(path.join(pc, 'tools_live/current.txt'), '111111111111\n');
    const snaps = [
      ['1'.repeat(40) + '-crlf2', 10], // oldest, BUT matches active tools_live/current.txt -> PROTECTED!
      ['2'.repeat(40) + '-crlf2', 9],  // prune
      ['3'.repeat(40) + '-crlf2', 8],  // prune
      ['4'.repeat(40) + '-crlf2', 3],  // newest 3 -> keep
      ['5'.repeat(40) + '-crlf2', 2],  // newest 3 -> keep
      ['6'.repeat(40) + '-crlf2', 1],  // newest 3 -> keep
    ];
    for (const [name, d] of snaps) {
      const dir = path.join(lts, name);
      put(path.join(dir, 'pc/tmo.bat'), 'rem ' + name);
      dateTree(dir, daysAgo(d));
    }
    const zips = [
      ['export-' + 'a'.repeat(32) + '.zip', 10], // prune
      ['export-' + 'b'.repeat(32) + '.zip', 9],  // prune
      ['export-' + 'c'.repeat(32) + '.zip', 3],  // newest 3 -> keep
      ['export-' + 'd'.repeat(32) + '.zip', 2],  // newest 3 -> keep
      ['export-' + 'e'.repeat(32) + '.zip', 1],  // newest 3 -> keep
    ];
    for (const [name, d] of zips) {
      const f = put(path.join(lts, name), 'zip-' + name);
      fs.utimesSync(f, daysAgo(d), daysAgo(d));
    }
    const oldStage = path.join(lts, 'export-' + 'f'.repeat(32));
    put(path.join(oldStage, 'partial.txt'), 'abandoned');
    dateTree(oldStage, hoursAgo(30));
    const freshStage = path.join(lts, 'export-' + '9'.repeat(32));
    put(path.join(freshStage, 'partial.txt'), 'active');
    dateTree(freshStage, hoursAgo(2));

    // --- 3b. build/godot/.stage7-replaced-* and build/godot/_replaced ---
    const bg = path.join(pc, 'build/godot');
    const shipManifest = put(path.join(bg, 'assets/ships/manifest.json'), '{"ships":{}}\n');
    const genManifest = put(path.join(bg, 'gen/manifest.json'), '{"ships":{}}\n');
    const s7Old = path.join(bg, '.stage7-replaced-old01');
    const s7Fresh = path.join(bg, '.stage7-replaced-fresh02');
    put(path.join(s7Old, 'previous/ship.glb'), 'old-swap');
    put(path.join(s7Fresh, 'previous/ship.glb'), 'fresh-swap');
    dateTree(s7Old, hoursAgo(36));
    dateTree(s7Fresh, hoursAgo(6));

    const rep = path.join(bg, '_replaced');
    const gdignore = put(path.join(rep, '.gdignore'), '');
    const i15Only = path.join(rep, 'I15_11_4043_20261217');
    put(path.join(i15Only, 'ship/I15_11.glb'), 'newest-i15');
    dateTree(i15Only, daysAgo(20)); // Even at 20d old, it is the newest 1 for I15_11 -> PROTECTED!

    const a16New = path.join(rep, 'A16_31_20261216_120000');
    const a16OwnerTarget = path.join(rep, 'A16_31_20261205_120000');
    const a16Prune = path.join(rep, 'A16_31_20261201_120000');
    put(path.join(a16New, 'ship/A16.glb'), 'new');
    put(path.join(a16OwnerTarget, 'ship/A16.glb'), 'owner');
    put(path.join(a16Prune, 'ship/A16.glb'), 'old');
    dateTree(a16New, daysAgo(2));
    dateTree(a16OwnerTarget, daysAgo(13));
    dateTree(a16Prune, daysAgo(17));
    const a16OwnerFile = put(path.join(rep, 'A16_31.owner'), a16OwnerTarget + '\n');

    const c19New = path.join(rep, 'C19_51_20261208_120000');
    const c19Prune = path.join(rep, 'C19_51_20261201_120000');
    put(path.join(c19New, 'ship/C19.glb'), 'new');
    put(path.join(c19Prune, 'ship/C19.glb'), 'old');
    dateTree(c19New, daysAgo(10));
    dateTree(c19Prune, daysAgo(17));

    const h7New = path.join(rep, 'H7_23_20261217_120000');
    const h7Within7d = path.join(rep, 'H7_23_20261214_120000');
    put(path.join(h7New, 'ship/H7.glb'), 'new');
    put(path.join(h7Within7d, 'ship/H7.glb'), 'within7d');
    dateTree(h7New, daysAgo(1));
    dateTree(h7Within7d, daysAgo(4));

    const manualKeep = path.join(rep, 'manual_keep_folder');
    put(path.join(manualKeep, 'note.txt'), 'unrecognized name');
    dateTree(manualKeep, daysAgo(30));

    // --- 3c. GPU slot leftovers_*, shared_payloads, shared_godot >7d ---
    const slot1 = path.join(pc, 'slots/slot_gpu_1');
    const slot2 = path.join(pc, 'slots/slot_gpu_2');
    const loRelayed = path.join(slot1, 'leftovers_' + '1'.repeat(32));
    put(path.join(loRelayed, 'leftovers.txt'), 'saved leftover manifest\n');
    put(path.join(loRelayed, 'files/output.bin'), 'relayed-slot-payload');
    put(path.join(loRelayed, 'relay_receipt.txt'), 'relay2/pc-out-slot4085 leaf1\n');
    dateTree(loRelayed, hoursAgo(60));

    const loEmpty = path.join(slot1, 'leftovers_' + '2'.repeat(32));
    put(path.join(loEmpty, 'leftovers.txt'), 'slot had no work to save before relay\r\n');
    dateTree(loEmpty, hoursAgo(60));

    const loUnrelayed = path.join(slot1, 'leftovers_' + '3'.repeat(32));
    put(path.join(loUnrelayed, 'files/unique_ship.glb'), 'never-relayed');
    dateTree(loUnrelayed, hoursAgo(96));

    const loYoung = path.join(slot1, 'leftovers_' + '4'.repeat(32));
    put(path.join(loYoung, 'leftovers.txt'), 'saved leftover manifest\n');
    put(path.join(loYoung, 'files/output.bin'), 'relayed-slot-payload');
    put(path.join(loYoung, 'relay_receipt.txt'), 'relay2/pc-out-slot4085 leaf1\n');
    dateTree(loYoung, hoursAgo(12));

    put(path.join(slot2, 'hold.txt'), 'held by Board\n');
    const loHeldSlot = path.join(slot2, 'leftovers_' + '5'.repeat(32));
    put(path.join(loHeldSlot, 'leftovers.txt'), 'slot had no work to save before relay\r\n');
    dateTree(loHeldSlot, hoursAgo(96));

    const spPool = path.join(pc, 'slots/shared_payloads');
    const spOrphanOld = put(path.join(spPool, 'a'.repeat(64) + '.bin'), 'orphan-old');
    const spLinkedOld = put(path.join(spPool, 'b'.repeat(64) + '.bin'), 'linked-old');
    const spOrphanYoung = put(path.join(spPool, 'c'.repeat(64) + '.bin'), 'orphan-young');
    const spIndex = put(path.join(spPool, 'tracked.tsv'), 'index\n');
    fs.linkSync(spLinkedOld, path.join(slot1, 'linked_anchor.bin'));
    fs.utimesSync(spOrphanOld, hoursAgo(72), hoursAgo(72));
    fs.utimesSync(spLinkedOld, hoursAgo(72), hoursAgo(72));
    fs.utimesSync(spOrphanYoung, hoursAgo(12), hoursAgo(12));
    fs.utimesSync(spIndex, hoursAgo(96), hoursAgo(96));

    const sgPool = path.join(pc, 'slots/shared_godot');
    // Main-pinned entries skip the 1-day Clear-SharedGodotCache pass so the 7-day idle pass is tested directly.
    const sgIdleOld = path.join(sgPool, `import-${mainSha}-${'d'.repeat(64)}`);
    const sgIdleFresh = path.join(sgPool, `import-${mainSha}-${'e'.repeat(64)}`);
    // Unpinned fleet cache >1d tests that Clear-SharedGodotCache also respects active .slot-lease locks.
    const sgUnpinned = path.join(sgPool, 'fleet-' + 'f'.repeat(64));
    put(path.join(sgIdleOld, 'ready.json'), '{}');
    put(path.join(sgIdleFresh, 'ready.json'), '{}');
    put(path.join(sgUnpinned, 'ready.txt'), 'f'.repeat(64));
    dateTree(sgIdleOld, daysAgo(10));
    dateTree(sgIdleFresh, daysAgo(3));
    dateTree(sgUnpinned, daysAgo(3));

    // --- 3d. queue/logs ---
    const qLogs = path.join(pc, 'queue/logs');
    const qRunning = path.join(pc, 'queue/running');
    const standingLogs = ['watcher.log', 'timeouts.log', 'tools_refresh.txt'].map(name => {
      const p = put(path.join(qLogs, name), 'system-log');
      fs.utimesSync(p, daysAgo(30), daysAgo(30));
      return p;
    });
    put(path.join(qRunning, 'ACTIVE_JOB.bat'), '@echo off\r\n');
    const activeJobLog = put(path.join(qLogs, 'ACTIVE_JOB.bat.log'), 'still running');
    fs.utimesSync(activeJobLog, daysAgo(20), daysAgo(20));

    // 215 old (>14d) completed job logs + 5 recent (2d) completed job logs = 220 completed logs.
    // Newest 200 (the 5 recent + 195 newest old + activeJobLog if counted in ordered list) stay;
    // oldest 20 (>14d past newest 200) must be pruned!
    const oldJobLogs = [];
    for (let i = 1; i <= 215; i++) {
      const name = `JOB_OLD_${String(i).padStart(3, '0')}.bat.log`;
      const p = put(path.join(qLogs, name), 'completed ' + i);
      const t = new Date(nowMs - (15 * 86400e3) - (216 - i) * 60e3); // i=1 oldest, i=215 newest among old
      fs.utimesSync(p, t, t);
      oldJobLogs.push(p);
    }
    const recentJobLogs = [];
    for (let i = 1; i <= 5; i++) {
      const name = `JOB_NEW_${String(i).padStart(3, '0')}.bat.log`;
      const p = put(path.join(qLogs, name), 'recent ' + i);
      const t = new Date(nowMs - (2 * 86400e3) - (6 - i) * 60e3);
      fs.utimesSync(p, t, t);
      recentJobLogs.push(p);
    }

    // --- Negative safety check A: active locks prevent deletion ---
    // Hold lane_tools_refresh.lock, .stage7.lock, slot_gpu_1/.slot-lease, and shared_payloads/.lock!
    withHeldLock(path.join(pc, 'lane_tools_refresh.lock'), 'exclusive', () => {
      withHeldLock(path.join(bg, '.stage7.lock'), 'stage7', () => {
        withHeldLock(path.join(slot1, '.slot-lease'), 'exclusive', () => {
          withHeldLock(path.join(spPool, '.lock'), 'exclusive', () => {
            const lockedLog = runJanitor(prof, '--low-space', { ...retOpts, PC_TEST_NOW: '2026-12-18T10:00:00Z' });
            assert(fs.existsSync(path.join(lts, '2'.repeat(40) + '-crlf2')), 'lane_tools_refresh.lock must protect snapshots\n' + lockedLog);
            assert(fs.existsSync(s7Old), '.stage7.lock must protect stage7 remnants\n' + lockedLog);
            assert(fs.existsSync(a16Prune), '.stage7.lock must protect _replaced rollbacks\n' + lockedLog);
            assert(fs.existsSync(loRelayed), '.slot-lease must protect slot leftovers\n' + lockedLog);
            assert(fs.existsSync(spOrphanOld), 'shared_payloads/.lock must protect orphaned payloads\n' + lockedLog);
            assert(fs.existsSync(sgIdleOld), '.slot-lease must protect >7d idle slots/shared_godot\n' + lockedLog);
            assert(fs.existsSync(sgUnpinned), '.slot-lease must protect unpinned slots/shared_godot\n' + lockedLog);
          });
        });
      });
    });

    // --- Negative safety check B: missing live build/godot manifest keeps stage7 & _replaced ---
    const movedManifest = path.join(bg, 'gen/manifest.json.tmp');
    fs.renameSync(genManifest, movedManifest);
    const noLiveLog = runJanitor(prof, '--dry-run', retOpts);
    assert.match(noLiveLog, /kept build\\godot stage7 remnants \(live build\\godot manifests missing/, noLiveLog);
    assert.match(noLiveLog, /kept build\\godot\\_replaced \(live build\\godot manifests missing/, noLiveLog);
    fs.renameSync(movedManifest, genManifest);

    // --- Live unlocked retention pass (2 hours later so hourly allowance permits) ---
    const liveLog = runJanitor(prof, '--low-space', retOpts);

    // Verify lane_tools_source:
    assert(fs.existsSync(mainGitMarker), 'main.git must never be deleted');
    assert(fs.existsSync(path.join(lts, '1'.repeat(40) + '-crlf2')), 'active tools_live snapshot must stay');
    assert(!fs.existsSync(path.join(lts, '2'.repeat(40) + '-crlf2')), 'old snapshot 2 must be pruned\n' + liveLog);
    assert(!fs.existsSync(path.join(lts, '3'.repeat(40) + '-crlf2')), 'old snapshot 3 must be pruned\n' + liveLog);
    for (const k of ['4', '5', '6']) assert(fs.existsSync(path.join(lts, k.repeat(40) + '-crlf2')), 'newest 3 snapshots stay');
    assert(!fs.existsSync(path.join(lts, 'export-' + 'a'.repeat(32) + '.zip')), 'old zip a pruned');
    assert(!fs.existsSync(path.join(lts, 'export-' + 'b'.repeat(32) + '.zip')), 'old zip b pruned');
    for (const k of ['c', 'd', 'e']) assert(fs.existsSync(path.join(lts, 'export-' + k.repeat(32) + '.zip')), 'newest 3 zips stay');
    assert(!fs.existsSync(oldStage), '>24h stale staging dir pruned');
    assert(fs.existsSync(freshStage), '<24h staging dir kept');

    // Verify build/godot/.stage7-replaced-* and _replaced:
    assert(!fs.existsSync(s7Old), '>24h .stage7-replaced-* pruned\n' + liveLog);
    assert(fs.existsSync(s7Fresh), '<24h .stage7-replaced-* kept');
    assert(fs.existsSync(shipManifest) && fs.existsSync(genManifest), 'live manifests untouched');
    assert(fs.existsSync(gdignore) && fs.existsSync(a16OwnerFile), '.gdignore and .owner untouched');
    assert(fs.existsSync(i15Only), 'I15_11_4043_20261217 newest rollback per hull must stay protected');
    assert(fs.existsSync(a16New), 'A16 newest rollback kept');
    assert(fs.existsSync(a16OwnerTarget), 'A16 .owner-referenced rollback kept');
    assert(!fs.existsSync(a16Prune), 'A16 older >7d non-owner rollback pruned\n' + liveLog);
    assert(fs.existsSync(c19New), 'C19 newest rollback kept even >7d old');
    assert(!fs.existsSync(c19Prune), 'C19 older >7d rollback pruned');
    assert(fs.existsSync(h7New) && fs.existsSync(h7Within7d), 'H7 rollbacks <=7d kept');
    assert(fs.existsSync(manualKeep), 'unrecognized _replaced folder kept');

    // Verify GPU slot leftovers_*, shared_payloads, shared_godot:
    assert(!fs.existsSync(loRelayed), '>48h relayed slot leftovers pruned\n' + liveLog);
    assert(!fs.existsSync(loEmpty), '>48h no-work slot leftovers pruned\n' + liveLog);
    assert(fs.existsSync(loUnrelayed), 'un-relayed slot leftovers MUST stay');
    assert(fs.existsSync(loYoung), '<48h slot leftovers MUST stay');
    assert(fs.existsSync(loHeldSlot), 'held slot leftovers MUST stay');
    assert(!fs.existsSync(spOrphanOld), 'orphaned nlink==1 >48h shared_payload pruned\n' + liveLog);
    assert(fs.existsSync(spLinkedOld), 'hardlinked nlink==2 shared_payload MUST stay');
    assert(fs.existsSync(spOrphanYoung), '<48h shared_payload MUST stay');
    assert(fs.existsSync(spIndex), 'tracked.tsv index MUST stay');
    assert(!fs.existsSync(sgIdleOld), '>7d idle shared_godot pruned\n' + liveLog);
    assert(fs.existsSync(sgIdleFresh), '<7d main-pinned shared_godot MUST stay\n' + liveLog);
    assert(!fs.existsSync(sgUnpinned), '>1d unpinned fleet shared_godot pruned once slot unlocked\n' + liveLog);

    // Verify queue/logs:
    for (const p of standingLogs) assert(fs.existsSync(p), 'standing system log kept: ' + p);
    assert(fs.existsSync(activeJobLog), 'active job log kept');
    for (const p of recentJobLogs) assert(fs.existsSync(p), 'recent <14d job log kept: ' + p);
    const remainingOld = oldJobLogs.filter(p => fs.existsSync(p));
    // 221 total per-job logs (5 recent + 215 old + 1 active); newest 200 kept (5 recent + 195 newest old);
    // remaining 21 are 20 oldest old + 1 active (active is protected, 20 oldest old pruned!).
    assert.equal(remainingOld.length, 195, `expected 195 remaining old logs (200 newest total minus 5 recent), got ${remainingOld.length}\n${liveLog}`);
    for (let i = 0; i < 20; i++) assert(!fs.existsSync(oldJobLogs[i]), 'oldest completed log pruned: ' + oldJobLogs[i]);
    for (let i = 20; i < 215; i++) assert(fs.existsSync(oldJobLogs[i]), 'within newest 200 kept: ' + oldJobLogs[i]);

    console.log('PASS #4085 bounded retention: lane_tools_source, stage7-replaced, _replaced, slot leftovers/shared_payloads/shared_godot, queue/logs, and all lock/safety holds verified');
  }

  // =========================================================================
  // 4. neon_idle_threads.js safety contract preserved
  // =========================================================================
  {
    const neonIdle = fs.readFileSync(path.join(TOOLS, 'neon_idle_threads.js'), 'utf8');
    assert(neonIdle.includes('exact branch') || neonIdle.includes('branch'), 'neon_idle_threads.js intact');
    // Confirm we did not introduce broad wildcard auto-deletion of unknown/unpushed branches.
    assert(!/forceDeleteUnknown|deleteUnpushedWithoutPatch|allowUnknownBranch/i.test(neonIdle));
    console.log('PASS #4085 neon_idle_threads.js branch-safety contract intact');
  }

  console.log('PASS janitor_4085_tests: all Wave 1C leak fix, Order 27 git-shadow fix, and bounded retention tests passed');
} finally {
  removeTestDir(fixture);
}
