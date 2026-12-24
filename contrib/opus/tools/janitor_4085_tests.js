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
//      - unified slots/shared_godot (24h unpinned/stale-fleet expiry, mirror main/queue/queue_b/active-fleet protected, active slot locks respected, atomic .deleting-* rename)
//      - queue/logs (prune completed >14d past newest 200 complete pairs, never touch active/parked/missing/unknown/standing logs)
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

// Node 22 needs --experimental-sqlite for this module; without it the caller has already skipped.
function requireSqlite() {
  try { return require('node:sqlite'); } catch { return { DatabaseSync: ChildSqlite }; }
}
// The same few calls through a child process that has the flag. Statements run in order when the file is closed.
class ChildSqlite {
  constructor(file) { this.file = file; this.steps = []; }
  exec(sql) { this.steps.push([sql]); }
  prepare(sql) { return { run: (...values) => { this.steps.push([sql, values]); } }; }
  close() {
    const script = "const d = new (require('node:sqlite').DatabaseSync)(process.argv[1]);" +
      "for (const [sql, values] of JSON.parse(require('node:fs').readFileSync(0, 'utf8'))) values ? d.prepare(sql).run(...values) : d.exec(sql); d.close();";
    const r = spawnSync(process.execPath, ['--no-warnings', '--experimental-sqlite', '-e', script, this.file], { input: JSON.stringify(this.steps), encoding: 'utf8', windowsHide: true });
    assert.equal(r.status, 0, r.stderr);
  }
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

    // End-to-end janitor test: unpinned >24h shared_godot cache is freed while <24h unpinned and main-pinned stay!
    const oldPin = 'b'.repeat(40);
    const freshPin = 'd'.repeat(40);
    const compat = 'c'.repeat(64);
    const staleImport = path.join(pc, 'slots/shared_godot', `import-${oldPin}-${compat}`);
    const freshUnpinned = path.join(pc, 'slots/shared_godot', `import-${freshPin}-${compat}`);
    const mainImport = path.join(pc, 'slots/shared_godot', `import-${mainPin}-${compat}`);
    put(path.join(staleImport, 'ready.json'), '{}');
    put(path.join(freshUnpinned, 'ready.json'), '{}');
    put(path.join(mainImport, 'ready.json'), '{}');
    const twoDaysAgo = new Date('2026-12-16T12:00:00Z');
    const sixHoursAgo = new Date('2026-12-18T06:00:00Z');
    dateTree(staleImport, twoDaysAgo);
    dateTree(freshUnpinned, sixHoursAgo);
    dateTree(mainImport, twoDaysAgo);
    const log = runJanitor(prof, '--low-space', {
      PC_TEST_NOW: '2026-12-18T12:00:00Z',
      PC_TEST_MIRROR: mirror,
      PC_TEST_SOURCE: source,
      PC_TEST_RELAY_SOURCE: source,
      PC_TEST_RELAY2_SOURCE: source,
    });
    assert(!fs.existsSync(staleImport), 'unpinned >24h shared_godot cache must be removed\n' + log);
    assert(fs.existsSync(freshUnpinned), 'fresh <24h unpinned shared_godot cache must stay\n' + log);
    assert(fs.existsSync(mainImport), 'main-pinned >24h shared_godot cache must stay\n' + log);
    assert(!log.includes('could not verify main in the mirror'), log);
    console.log('PASS #4085 Order 27 fix: Get-QueuedSharedGodotPins resolves main inside cleanup-library scope and unblocks shared_godot eviction');
  }

  // =========================================================================
  // 2b. Issue 4359: the newest two usable donors of each compatibility key outlive the 24 h limit
  // =========================================================================
  {
    const prof = path.join(fixture, 'donors');
    const pc = path.join(prof, 'Downloads', 'voidsworn_test');
    const pool = path.join(pc, 'slots/shared_godot');
    const stem = 'hit.png-' + crypto.createHash('md5').update('res://hit.png').digest('hex');
    const now = Date.parse('2026-12-23T12:00:00Z');
    const place = (name, hours) => {
      dateTree(path.join(pool, name), new Date(now - hours * 3600e3));
      return path.join(pool, name);
    };
    let serial = 0;
    const donor = (key, hours, damage, source = 'a'.repeat(64)) => {
      const name = 'import-' + String(++serial).padStart(40, '0') + '-' + key.repeat(64);
      const data = put(path.join(pool, name, 'imported', stem + '.ctex'), 'pixels of ' + name + (damage === 'large' ? '.'.repeat(200000) : ''));
      const digest = crypto.createHash('sha256').update(fs.readFileSync(data)).digest('hex');
      const row = { path: 'hit.png.import', source, options: 'b'.repeat(64), generated: false,
        stamp: Buffer.from('stamp').toString('base64'), files: [stem + '.ctex'], file_hashes: { [stem + '.ctex']: digest } };
      put(path.join(pool, name, 'ready.json'), damage === 'json' ? '{broken' : JSON.stringify({ assets: [row] }));
      if (damage === 'bytes') fs.writeFileSync(data, fs.readFileSync(data, 'utf8').replace('pixels', 'pixelz'));
      if (damage === 'missing') fs.rmSync(data);
      if (damage === 'unfinished') fs.rmSync(path.join(pool, name, 'ready.json'));
      return place(name, hours);
    };
    const keep = { newest: donor('a', 72), second: donor('a', 96), only: donor('b', 240), young: donor('c', 3, 'json'),
      behindBadSources: donor('e', 240), scene: donor('f', 240, '', 'a'.repeat(64) + '/' + 'B'.repeat(64)) };
    const drop = { flipped: donor('a', 30, 'bytes'), unreadable: donor('a', 36, 'json'), noOutput: donor('a', 40, 'missing'),
      third: donor('a', 120), unfinished: donor('a', 144, 'unfinished'), onlyBroken: donor('d', 240, 'json'),
      badSource: donor('e', 30, '', 'bad'), badSourceToo: donor('e', 36, '', 'a'.repeat(64) + '/bad') };
    const oldStage = 'stage-' + 'e'.repeat(40) + '-' + 'f'.repeat(32), newStage = 'stage-' + 'e'.repeat(40) + '-' + '1'.repeat(32);
    put(path.join(pool, oldStage, 'imported', 'half.ctex'), 'half');
    put(path.join(pool, newStage, 'imported', 'half.ctex'), 'half');
    drop.stage = place(oldStage, 48);
    keep.stage = place(newStage, 2);
    const cutShort = '.deleting-' + 'c'.repeat(32);
    put(path.join(pool, cutShort, 'imported', 'rest.ctex'), 'rest');
    drop.cutShort = place(cutShort, 48);
    // A checkout has a link to an output of each of these, with the read-only attribute. The attribute is the file's, not the name's.
    const linked = ['third', 'stage', 'cutShort'].map(name => {
      const folder = path.join(drop[name], 'imported'), own = path.join(fixture, 'checkout-' + name + '.ctex');
      fs.linkSync(path.join(folder, fs.readdirSync(folder)[0]), own);
      fs.chmodSync(own, 0o444);
      return { own, text: fs.readFileSync(own, 'utf8') };
    });
    const opts = { PC_TEST_NOW: new Date(now).toISOString(), PC_TEST_MIRROR: '' };
    const preview = runJanitor(prof, '--dry-run', opts);
    for (const dir of Object.values(drop)) {
      assert(preview.includes('would remove ' + (dir === drop.cutShort ? 'interrupted shared Godot delete ' : 'shared Godot cache ') + path.basename(dir)), preview);
    }
    for (const dir of [...Object.values(keep), ...Object.values(drop)]) assert(fs.existsSync(dir), 'a dry run removes nothing: ' + dir);
    const log = runJanitor(prof, '--low-space', opts);
    for (const [name, dir] of Object.entries(keep)) assert(fs.existsSync(dir), name + ' must stay\n' + log);
    for (const [name, dir] of Object.entries(drop)) assert(!fs.existsSync(dir), name + ' must go\n' + log);
    for (const { own, text } of linked) {
      const left = fs.statSync(own);
      assert.equal(left.nlink, 1, own + ' is the last name of its file');
      assert.equal(left.mode & 0o222, 0, own + ' keeps the read-only attribute');
      assert.equal(fs.readFileSync(own, 'utf8'), text);
      fs.chmodSync(own, 0o666);
    }
    assert(log.includes(path.basename(drop.flipped) + ' is not kept warm: output digest mismatch'), 'a damaged newest donor never takes a place\n' + log);
    for (const dir of [drop.badSource, drop.badSourceToo]) {
      assert(log.includes(path.basename(dir) + ' is not kept warm: unusable manifest: missing or invalid source hash'), 'a donor without a source digest never takes a place\n' + log);
    }
    assert.equal(fs.readFileSync(path.join(keep.newest, 'imported', stem + '.ctex'), 'utf8'), 'pixels of ' + path.basename(keep.newest));
    console.log('PASS #4359 donor retention: the newest two usable donors per key stay past 24 h; older, damaged and unfinished ones and old stages still go, and a file they share keeps its read-only attribute');

    // A file another program holds says nothing about its donor. The hold ends between the check and the removal: a hold
    // that lasted longer would stop the removal by itself and hide a wrong answer.
    const heldProf = path.join(fixture, 'held-donors');
    const heldPool = path.join(heldProf, 'Downloads', 'voidsworn_test', 'slots/shared_godot');
    fs.mkdirSync(path.dirname(heldPool), { recursive: true });
    fs.rmSync(pool, { recursive: true });
    // Keys b and c have the busy donor in front of the two usable ones, e, f and 0 behind them. The one of key 0 has a lock
    // on a single byte, far into a large output.
    const stay = { only: donor('a', 96), busy: donor('b', 30), newest: donor('b', 72), second: donor('b', 96),
      busyOutput: donor('c', 30), newestToo: donor('c', 72), secondToo: donor('c', 96),
      lateBusy: donor('e', 108), newestLate: donor('e', 72), secondLate: donor('e', 96),
      lateBusyOutput: donor('f', 108), newestLateToo: donor('f', 72), secondLateToo: donor('f', 96),
      lateBusyByte: donor('0', 108, 'large'), newestByte: donor('0', 72), secondByte: donor('0', 96) };
    const go = { third: donor('b', 120), thirdToo: donor('c', 120), broken: donor('d', 96, 'json'), thirdLate: donor('e', 120), thirdLateToo: donor('f', 120), thirdByte: donor('0', 120, 'large') };
    const manifests = [stay.only, stay.busy, stay.lateBusy], outputs = [stay.busyOutput, stay.lateBusyOutput];
    fs.renameSync(pool, heldPool);
    const at = dir => path.join(heldPool, path.basename(dir));
    const copy = path.join(fixture, 'held-tools', 'pc');
    for (const name of fs.readdirSync(TOOLS).filter(n => /\.ps1$|^facts\.json$/.test(n))) put(path.join(copy, name), fs.readFileSync(path.join(TOOLS, name)));
    put(path.join(copy, 'jobs/slot_payloads.ps1'), fs.readFileSync(path.join(TOOLS, 'jobs/slot_payloads.ps1')));
    fs.appendFileSync(path.join(copy, 'janitor_shared_godot.ps1'), [
      '', '$script:judgeDonors = $' + '{function:Get-RetainedSharedDonors}',
      'function Get-RetainedSharedDonors($pool, $compat) {',
      "  $held = @($env:HOLD_FILES -split '\\|' | Where-Object { $_.Contains(\"-$compat\") } | ForEach-Object { [IO.File]::Open($_, 'Open', 'Read', 'None') })",
      '  if ($env:HOLD_BYTE.Contains("-$compat")) {',
      "    if ([IO.Path]::DirectorySeparatorChar -eq '\\') { $held += [IO.File]::Open($env:HOLD_BYTE, 'Open', 'Read', 'ReadWrite'); $held[0].Lock(150000, 1) }",
      "    else { $held += [IO.File]::Open($env:HOLD_BYTE, 'Open', 'Read', 'None') }   # a byte lock stops no reader there",
      '  }',
      "  Log \"fixture holds $($held.Count) files\"",
      '  try { return ,(& $script:judgeDonors $pool $compat) } finally { foreach ($file in $held) { $file.Dispose() } }',
      '}', ''].join('\n'));
    const heldEnv = { ...opts, HOLD_BYTE: path.normalize(path.join(at(stay.lateBusyByte), 'imported', stem + '.ctex')), HOLD_FILES: [...manifests.map(dir => path.join(at(dir), 'ready.json')),
      ...outputs.map(dir => path.join(at(dir), 'imported', stem + '.ctex'))].map(file => path.normalize(file)).join('|') };
    const heldLog = runSync(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', path.join(copy, 'janitor.ps1'), '--low-space'], baseEnv(heldProf, heldEnv));
    assert.equal(heldLog.split('fixture holds 1 files').length, 7, 'each of the six keys had one file held\n' + heldLog);
    for (const [name, dir] of Object.entries(stay)) assert(fs.existsSync(at(dir)), name + ' must stay\n' + heldLog);
    for (const [name, dir] of Object.entries(go)) assert(!fs.existsSync(at(dir)), name + ' must go\n' + heldLog);
    for (const dir of [...manifests, ...outputs, stay.lateBusyByte]) {
      assert(heldLog.includes('shared Godot donor ' + path.basename(dir) + ' stays for this sweep, it could not be read: '), heldLog);
      assert(!heldLog.includes(path.basename(dir) + ' is not kept warm'), heldLog);
    }
    // Once they can be read again they are judged like any other: the newest two of each key.
    const freeLog = runJanitor(heldProf, '--live', opts);
    const third = [stay.second, stay.secondToo, stay.lateBusy, stay.lateBusyOutput, stay.lateBusyByte];
    for (const dir of Object.values(stay)) {
      assert.equal(fs.existsSync(at(dir)), !third.includes(dir), path.basename(dir) + (third.includes(dir) ? ' is the third usable one now\n' : ' is one of the newest two\n') + freeLog);
    }
    console.log('PASS #4359 held donors: a donor whose manifest or output is held during the check stays, before or behind the two usable ones, and is judged again on the next sweep');
  }

  // =========================================================================
  // 3. Bounded retention: lane_tools_source, build/godot (.stage7-replaced-* & _replaced),
  //    slots (leftovers_*, shared_payloads, unified 24h unpinned shared_godot), queue/logs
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
    const currentTxt = put(path.join(pc, 'tools_live/current.txt'), '111111111111\n');
    const snaps = [
      ['1'.repeat(40) + '-crlf2', 11], // oldest, BUT matches active tools_live/current.txt -> PROTECTED!
      ['7'.repeat(40) + '-crlf2', 10], // will be held open by file lock in atomic rename test -> never half-deleted!
      ['2'.repeat(40) + '-crlf2', 9],  // prune
      ['3'.repeat(40) + '-crlf2', 8],  // prune
      ['4'.repeat(40) + '-crlf2', 3],  // newest 3 -> keep
      ['5'.repeat(40) + '-crlf2', 2],  // newest 3 -> keep
      ['6'.repeat(40) + '-crlf2', 1],  // newest 3 -> keep
    ];
    for (const [name, d] of snaps) {
      const dir = path.join(lts, name);
      put(path.join(dir, 'pc/tmo.bat'), 'rem ' + name);
      put(path.join(dir, 'pc/second.txt'), 'second ' + name);
      dateTree(dir, daysAgo(d));
    }
    const lockedSnapDir = path.join(lts, '7'.repeat(40) + '-crlf2');
    const lockedSnapFile = path.join(lockedSnapDir, 'pc/tmo.bat');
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
    // Live build/godot has A16_31 installed (glb + manifest + scene), B16_23 has ONLY metadata (.glb.import + manifest_entry.json, NO .glb!),
    // I15_11 is missing completely, and C19_51 has glb but NO gen/ships/C19_51.scn!
    const shipManifest = put(path.join(bg, 'assets/ships/manifest.json'), JSON.stringify({
      ships: { A16_31: { glb: 'A16_31.glb' }, B16_23: { glb: 'B16_23.glb' }, C19_51: { glb: 'C19_51.glb' } },
    }) + '\n');
    const genManifest = put(path.join(bg, 'gen/manifest.json'), JSON.stringify({
      ships: { A16_31: { scene: 'res://gen/ships/A16_31.scn' } },
    }) + '\n');
    put(path.join(bg, 'assets/ships/A16_31/A16_31.glb'), 'live-a16');
    put(path.join(bg, 'gen/ships/A16_31.scn'), 'live-a16-scene');
    put(path.join(bg, 'assets/ships/B16_23/B16_23.glb.import'), 'metadata-only-import');
    put(path.join(bg, 'assets/ships/B16_23/manifest_entry.json'), '{"code":"B16_23"}');
    put(path.join(bg, 'assets/ships/C19_51/C19_51.glb'), 'live-c19');
    // (Intentionally NO live B16_23.glb, NO live gen/ships/C19_51.scn, and NO live assets/ships/I15_11!)

    // Completed Stage 7 swap >24h old (incoming empty, live A16_31.glb + manifest + scene all exist) -> PRUNE.
    const s7Old = path.join(bg, '.stage7-replaced-old01');
    fs.mkdirSync(path.join(s7Old, 'incoming'), { recursive: true });
    fs.mkdirSync(path.join(s7Old, 'failed'), { recursive: true });
    put(path.join(s7Old, 'previous/A16_31/A16_31.glb'), 'old-a16-swap');
    put(path.join(s7Old, 'previous/ship.scn'), 'old-a16-scene');
    dateTree(s7Old, hoursAgo(36));

    // Fresh Stage 7 swap <24h old -> KEEP.
    const s7Fresh = path.join(bg, '.stage7-replaced-fresh02');
    put(path.join(s7Fresh, 'previous/A16_31/A16_31.glb'), 'fresh-swap');
    dateTree(s7Fresh, hoursAgo(6));

    // Interrupted Stage 7 #1: incoming/ still has staged files -> KEEP (recovery copy!).
    const s7HasIncoming = path.join(bg, '.stage7-replaced-inc03');
    put(path.join(s7HasIncoming, 'incoming/A16_31/A16_31.glb'), 'staged-incoming');
    put(path.join(s7HasIncoming, 'previous/A16_31/A16_31.glb'), 'prev-a16');
    dateTree(s7HasIncoming, hoursAgo(72));

    // Interrupted Stage 7 #2: live ship moved to previous/I15_11 and installer died before replacing -> KEEP!
    const s7MissingLiveShip = path.join(bg, '.stage7-replaced-miss04');
    put(path.join(s7MissingLiveShip, 'previous/I15_11/I15_11.glb'), 'only-recovery-copy');
    dateTree(s7MissingLiveShip, hoursAgo(72));

    // Interrupted Stage 7 #3: previous/ship.scn backed up, live gen/ships/C19_51.scn missing -> KEEP!
    const s7MissingLiveScene = path.join(bg, '.stage7-replaced-scn05');
    put(path.join(s7MissingLiveScene, 'previous/C19_51/C19_51.glb'), 'prev-c19');
    put(path.join(s7MissingLiveScene, 'previous/ship.scn'), 'prev-c19-scene');
    dateTree(s7MissingLiveScene, hoursAgo(72));

    // Interrupted Stage 7 #4: live B16_23 folder has ONLY .glb.import + manifest_entry.json (NO B16_23.glb!) -> KEEP!
    const s7MetaOnlyLive = path.join(bg, '.stage7-replaced-meta06');
    put(path.join(s7MetaOnlyLive, 'previous/B16_23/B16_23.glb'), 'only-real-b16-glb');
    dateTree(s7MetaOnlyLive, hoursAgo(72));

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

    // Unrecognized names including date-stamped manual_keep_20260101 / 20260102 MUST NEVER be grouped or deleted!
    const manualKeep = path.join(rep, 'manual_keep_folder');
    const manualDate1 = path.join(rep, 'manual_keep_20260101');
    const manualDate2 = path.join(rep, 'manual_keep_20260102');
    put(path.join(manualKeep, 'note.txt'), 'unrecognized name');
    put(path.join(manualDate1, 'note.txt'), 'manual backup 1');
    put(path.join(manualDate2, 'note.txt'), 'manual backup 2');
    dateTree(manualKeep, daysAgo(30));
    dateTree(manualDate1, daysAgo(30));
    dateTree(manualDate2, daysAgo(25));

    // --- 3c. GPU slot leftovers_*, shared_payloads, unified shared_godot ---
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

    // Unrelayed source.json or extra relay_found.txt alongside a valid relay_receipt.txt MUST block deletion!
    const loExtraSource = path.join(slot1, 'leftovers_' + '6'.repeat(32));
    put(path.join(loExtraSource, 'leftovers.txt'), 'saved leftover manifest\n');
    put(path.join(loExtraSource, 'files/output.bin'), 'relayed-slot-payload');
    put(path.join(loExtraSource, 'source.json'), '{"unique":"unrelayed-metadata"}\n');
    put(path.join(loExtraSource, 'relay_receipt.txt'), 'relay2/pc-out-slot4085 leaf1\n');
    dateTree(loExtraSource, hoursAgo(72));

    const loExtraRelayFound = path.join(slot1, 'leftovers_' + '7'.repeat(32));
    put(path.join(loExtraRelayFound, 'leftovers.txt'), 'saved leftover manifest\n');
    put(path.join(loExtraRelayFound, 'files/output.bin'), 'relayed-slot-payload');
    put(path.join(loExtraRelayFound, 'relay_found.txt'), 'unrelayed-extra-file\n');
    put(path.join(loExtraRelayFound, 'relay_receipt.txt'), 'relay2/pc-out-slot4085 leaf1\n');
    dateTree(loExtraRelayFound, hoursAgo(72));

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
    const parkedPin = '1234567890abcdef1234567890abcdef12345678';
    const qbRunPin = 'abcdef1234567890abcdef1234567890abcdef12';
    const unpinnedPin = '9999999999999999999999999999999999999999';
    put(path.join(pc, 'queue/parked/PARKED_SG.bat'), `rem pin ${parkedPin}\r\n`);
    put(path.join(pc, 'queue_b/running/QB_RUN_SG.bat'), `rem pin ${qbRunPin}\r\n`);

    const sgMainOld = path.join(sgPool, `import-${mainSha}-${'d'.repeat(64)}`);
    const sgParkedOld = path.join(sgPool, `import-${parkedPin}-${'e'.repeat(64)}`);
    const sgQbRunOld = path.join(sgPool, `import-${qbRunPin}-${'a'.repeat(64)}`);
    const sgUnpinnedOld = path.join(sgPool, `import-${unpinnedPin}-${'b'.repeat(64)}`);
    const sgUnpinnedFleet = path.join(sgPool, 'fleet-' + 'f'.repeat(64));
    const sgInterruptedDel = path.join(sgPool, '.deleting-' + 'c'.repeat(32));
    put(path.join(sgMainOld, 'ready.json'), '{}');
    put(path.join(sgParkedOld, 'ready.json'), '{}');
    put(path.join(sgQbRunOld, 'ready.json'), '{}');
    put(path.join(sgUnpinnedOld, 'ready.json'), '{}');
    put(path.join(sgUnpinnedFleet, 'ready.txt'), 'f'.repeat(64));
    put(path.join(sgInterruptedDel, 'leftover.bin'), 'interrupted');
    dateTree(sgMainOld, daysAgo(10));
    dateTree(sgParkedOld, daysAgo(10));
    dateTree(sgQbRunOld, daysAgo(10));
    dateTree(sgUnpinnedOld, daysAgo(10));
    dateTree(sgUnpinnedFleet, daysAgo(3));
    dateTree(sgInterruptedDel, daysAgo(2));

    // --- 3d. queue/logs (job-pair counting + explicit terminal status + dispatch/prepare active check) ---
    const qLogs = path.join(pc, 'queue/logs');
    const qRunning = path.join(pc, 'queue/running');
    const standingLogs = ['watcher.log', 'timeouts.log', 'tools_refresh.txt'].map(name => {
      const p = put(path.join(qLogs, name), 'system-log');
      fs.utimesSync(p, daysAgo(30), daysAgo(30));
      return p;
    });
    put(path.join(qRunning, 'ACTIVE_JOB.bat'), '@echo off\r\n');
    const activeJobLog = put(path.join(qLogs, 'ACTIVE_JOB.bat.log'), 'still running');
    const activeJobStatus = put(path.join(qLogs, 'ACTIVE_JOB.bat.status.json'), JSON.stringify({ status: 'done' }));
    fs.utimesSync(activeJobLog, daysAgo(20), daysAgo(20));
    fs.utimesSync(activeJobStatus, daysAgo(20), daysAgo(20));

    // Active bats in queue/dispatch and queue/prepare MUST protect their logs even with terminal status!
    put(path.join(pc, 'queue/dispatch/DISPATCH_JOB.bat'), '@echo off\r\n');
    const dispatchLog = put(path.join(qLogs, 'DISPATCH_JOB.bat.log'), 'dispatched');
    const dispatchStatus = put(path.join(qLogs, 'DISPATCH_JOB.bat.status.json'), JSON.stringify({ status: 'done' }));
    fs.utimesSync(dispatchLog, daysAgo(30), daysAgo(30));
    fs.utimesSync(dispatchStatus, daysAgo(30), daysAgo(30));

    put(path.join(pc, 'queue/prepare/PREPARE_JOB.bat'), '@echo off\r\n');
    const prepareLog = put(path.join(qLogs, 'PREPARE_JOB.bat.log'), 'preparing');
    const prepareStatus = put(path.join(qLogs, 'PREPARE_JOB.bat.status.json'), JSON.stringify({ status: 'done' }));
    fs.utimesSync(prepareLog, daysAgo(30), daysAgo(30));
    fs.utimesSync(prepareStatus, daysAgo(30), daysAgo(30));

    // Non-terminal / parked / missing / unknown status >14d MUST NEVER be pruned!
    const parkedLog = put(path.join(qLogs, 'PARKED_ONLY.bat.log'), 'parked');
    const parkedStatus = put(path.join(qLogs, 'PARKED_ONLY.bat.status.json'), JSON.stringify({ status: 'parked', parked: true }));
    fs.utimesSync(parkedLog, daysAgo(30), daysAgo(30));
    fs.utimesSync(parkedStatus, daysAgo(30), daysAgo(30));

    const missingStatusLog = put(path.join(qLogs, 'MISSING_STATUS.bat.log'), 'no status json');
    fs.utimesSync(missingStatusLog, daysAgo(30), daysAgo(30));

    const unknownStatusLog = put(path.join(qLogs, 'UNKNOWN_STATUS.bat.log'), 'unknown');
    const unknownStatusFile = put(path.join(qLogs, 'UNKNOWN_STATUS.bat.status.json'), JSON.stringify({ status: 'future_custom_state' }));
    fs.utimesSync(unknownStatusLog, daysAgo(30), daysAgo(30));
    fs.utimesSync(unknownStatusFile, daysAgo(30), daysAgo(30));

    // A newer status-only record (NO .bat.log!) MUST NOT count toward the 200 protected complete pairs!
    const statusOnlyNew = put(path.join(qLogs, 'STATUS_ONLY_NEW.bat.status.json'), JSON.stringify({ status: 'done' }));
    fs.utimesSync(statusOnlyNew, daysAgo(1), daysAgo(1));

    // 205 old (>14d) completed job PAIRS (.bat.log + .bat.status.json) + 5 recent (2d) completed PAIRS = 210 completed pairs.
    // Newest 200 completed pairs (all 400 files: 5 recent + 195 newest old) stay; oldest 10 completed pairs (20 files) are pruned!
    const oldJobPairs = [];
    for (let i = 1; i <= 205; i++) {
      const stem = `JOB_OLD_${String(i).padStart(3, '0')}.bat`;
      const logP = put(path.join(qLogs, stem + '.log'), 'completed ' + i);
      const stP = put(path.join(qLogs, stem + '.status.json'), JSON.stringify({ status: i % 2 === 0 ? 'failed' : 'done' }));
      const t = new Date(nowMs - (15 * 86400e3) - (206 - i) * 60e3); // i=1 oldest, i=205 newest among old
      fs.utimesSync(logP, t, t);
      fs.utimesSync(stP, t, t);
      oldJobPairs.push({ logP, stP });
    }
    const recentJobPairs = [];
    for (let i = 1; i <= 5; i++) {
      const stem = `JOB_NEW_${String(i).padStart(3, '0')}.bat`;
      const logP = put(path.join(qLogs, stem + '.log'), 'recent ' + i);
      const stP = put(path.join(qLogs, stem + '.status.json'), JSON.stringify({ status: 'done' }));
      const t = new Date(nowMs - (2 * 86400e3) - (6 - i) * 60e3);
      fs.utimesSync(logP, t, t);
      fs.utimesSync(stP, t, t);
      recentJobPairs.push({ logP, stP });
    }

    // --- Negative safety check A: active locks prevent deletion ---
    // Hold lane_tools_refresh.lock, .stage7.lock, slot_gpu_1/.slot-lease, and shared_payloads/.lock!
    withHeldLock(path.join(pc, 'lane_tools_refresh.lock'), 'exclusive', () => {
      withHeldLock(path.join(bg, '.stage7.lock'), 'stage7', () => {
        withHeldLock(path.join(slot1, '.slot-lease'), 'exclusive', () => {
          withHeldLock(path.join(spPool, '.lock'), 'exclusive', () => {
            const lockedLog = runJanitor(prof, '--low-space', { ...retOpts, PC_TEST_NOW: '2026-12-18T08:00:00Z' });
            assert(fs.existsSync(path.join(lts, '2'.repeat(40) + '-crlf2')), 'lane_tools_refresh.lock must protect snapshots\n' + lockedLog);
            assert(fs.existsSync(s7Old), '.stage7.lock must protect stage7 remnants\n' + lockedLog);
            assert(fs.existsSync(a16Prune), '.stage7.lock must protect _replaced rollbacks\n' + lockedLog);
            assert(fs.existsSync(loRelayed), '.slot-lease must protect slot leftovers\n' + lockedLog);
            assert(fs.existsSync(spOrphanOld), 'shared_payloads/.lock must protect orphaned payloads\n' + lockedLog);
            assert(fs.existsSync(sgUnpinnedOld), '.slot-lease must protect unpinned slots/shared_godot\n' + lockedLog);
            assert(fs.existsSync(sgUnpinnedFleet), '.slot-lease must protect unpinned fleet slots/shared_godot\n' + lockedLog);
          });
        });
      });
    });

    // --- Negative safety check B: fail-closed when tools_live/current.txt or *.owner is locked unreadable ---
    withHeldLock(currentTxt, 'exclusive', () => {
      withHeldLock(a16OwnerFile, 'exclusive', () => {
        const unreadableLog = runJanitor(prof, '--low-space', { ...retOpts, PC_TEST_NOW: '2026-12-18T10:00:00Z' });
        assert(fs.existsSync(path.join(lts, '2'.repeat(40) + '-crlf2')), 'locked tools_live/current.txt must abort lane_tools_source with 0 deletes\n' + unreadableLog);
        assert(fs.existsSync(a16Prune), 'locked *.owner must abort _replaced cleanup with 0 deletes\n' + unreadableLog);
        assert(fs.existsSync(c19Prune), 'locked *.owner must abort ALL _replaced rollbacks with 0 deletes\n' + unreadableLog);
      });
    });

    // --- Negative safety check C: missing live build/godot manifest keeps stage7 & _replaced ---
    const movedManifest = path.join(bg, 'gen/manifest.json.tmp');
    fs.renameSync(genManifest, movedManifest);
    const noLiveLog = runJanitor(prof, '--dry-run', retOpts);
    assert.match(noLiveLog, /kept build\\godot stage7 remnants \(live build\\godot manifests missing/, noLiveLog);
    assert.match(noLiveLog, /kept build\\godot\\_replaced \(live build\\godot manifests missing/, noLiveLog);
    fs.renameSync(movedManifest, genManifest);

    // --- Live unlocked retention pass (holding one file open in lockedSnapDir to prove atomic rename-before-delete!) ---
    let liveLog = '';
    withHeldLock(lockedSnapFile, 'exclusive', () => {
      liveLog = runJanitor(prof, '--low-space', retOpts);
    });

    // Verify lane_tools_source (incl. atomic rename-before-delete on lockedSnapDir):
    assert(fs.existsSync(mainGitMarker), 'main.git must never be deleted');
    assert(fs.existsSync(path.join(lts, '1'.repeat(40) + '-crlf2')), 'active tools_live snapshot must stay');
    // lockedSnapDir MUST EITHER remain 100% intact (move refused before any delete) OR be completely absent from trusted name!
    if (fs.existsSync(lockedSnapDir)) {
      assert(fs.existsSync(path.join(lockedSnapDir, 'pc/tmo.bat')) && fs.existsSync(path.join(lockedSnapDir, 'pc/second.txt')),
        'locked snapshot must remain 100% intact if move failed (never half-deleted under trusted <tree>-crlf2 name!)\n' + liveLog);
    }
    assert(!fs.existsSync(path.join(lts, '2'.repeat(40) + '-crlf2')), 'old snapshot 2 must be pruned\n' + liveLog);
    assert(!fs.existsSync(path.join(lts, '3'.repeat(40) + '-crlf2')), 'old snapshot 3 must be pruned\n' + liveLog);
    for (const k of ['4', '5', '6']) assert(fs.existsSync(path.join(lts, k.repeat(40) + '-crlf2')), 'newest 3 snapshots stay');
    assert(!fs.existsSync(path.join(lts, 'export-' + 'a'.repeat(32) + '.zip')), 'old zip a pruned');
    assert(!fs.existsSync(path.join(lts, 'export-' + 'b'.repeat(32) + '.zip')), 'old zip b pruned');
    for (const k of ['c', 'd', 'e']) assert(fs.existsSync(path.join(lts, 'export-' + k.repeat(32) + '.zip')), 'newest 3 zips stay');
    assert(!fs.existsSync(oldStage), '>24h stale staging dir pruned');
    assert(fs.existsSync(freshStage), '<24h staging dir kept');

    // Verify build/godot/.stage7-replaced-* (incl. interrupted-install recovery copies!) and _replaced:
    assert(!fs.existsSync(s7Old), '>24h completed .stage7-replaced-* pruned\n' + liveLog);
    assert(fs.existsSync(s7Fresh), '<24h .stage7-replaced-* kept');
    assert(fs.existsSync(s7HasIncoming), 'stage7 remnant with non-empty incoming/ MUST stay\n' + liveLog);
    assert(fs.existsSync(s7MissingLiveShip), 'stage7 remnant for interrupted install missing live ship folder MUST stay\n' + liveLog);
    assert(fs.existsSync(s7MissingLiveScene), 'stage7 remnant missing live gen/ships/<CODE>.scn MUST stay\n' + liveLog);
    assert(fs.existsSync(s7MetaOnlyLive), 'stage7 remnant where live ship folder has only .glb.import/manifest_entry.json (no .glb) MUST stay\n' + liveLog);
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
    assert(fs.existsSync(manualDate1) && fs.existsSync(manualDate2), 'date-stamped manual_keep_20260101/02 MUST stay protected');

    // Verify GPU slot leftovers_*, shared_payloads, unified shared_godot:
    assert(!fs.existsSync(loRelayed), '>48h relayed slot leftovers pruned\n' + liveLog);
    assert(!fs.existsSync(loEmpty), '>48h no-work slot leftovers pruned\n' + liveLog);
    assert(fs.existsSync(loUnrelayed), 'un-relayed slot leftovers MUST stay');
    assert(fs.existsSync(loExtraSource), 'slot leftovers with unrelayed source.json MUST stay\n' + liveLog);
    assert(fs.existsSync(loExtraRelayFound), 'slot leftovers with unrelayed extra relay_found.txt MUST stay\n' + liveLog);
    assert(fs.existsSync(loYoung), '<48h slot leftovers MUST stay');
    assert(fs.existsSync(loHeldSlot), 'held slot leftovers MUST stay');
    assert(!fs.existsSync(spOrphanOld), 'orphaned nlink==1 >48h shared_payload pruned\n' + liveLog);
    assert(fs.existsSync(spLinkedOld), 'hardlinked nlink==2 shared_payload MUST stay');
    assert(fs.existsSync(spOrphanYoung), '<48h shared_payload MUST stay');
    assert(fs.existsSync(spIndex), 'tracked.tsv index MUST stay');
    assert(fs.existsSync(sgMainOld), 'mirror main pin MUST stay protected in shared_godot even >7d old\n' + liveLog);
    assert(fs.existsSync(sgParkedOld), 'queue/parked pin MUST stay protected in shared_godot\n' + liveLog);
    assert(fs.existsSync(sgQbRunOld), 'queue_b/running pin MUST stay protected in shared_godot\n' + liveLog);
    assert(!fs.existsSync(sgUnpinnedOld), '>1d unpinned shared_godot pruned once slot unlocked\n' + liveLog);
    assert(!fs.existsSync(sgUnpinnedFleet), '>1d unpinned fleet shared_godot pruned once slot unlocked\n' + liveLog);
    assert(!fs.existsSync(sgInterruptedDel), 'interrupted .deleting-* shared_godot folder cleaned up\n' + liveLog);

    // Verify queue/logs (200 completed PAIRS + non-terminal/active/dispatch/prepare protection):
    for (const p of standingLogs) assert(fs.existsSync(p), 'standing system log kept: ' + p);
    assert(fs.existsSync(activeJobLog) && fs.existsSync(activeJobStatus), 'active job log pair kept');
    assert(fs.existsSync(dispatchLog) && fs.existsSync(dispatchStatus), 'queue/dispatch job log pair kept');
    assert(fs.existsSync(prepareLog) && fs.existsSync(prepareStatus), 'queue/prepare job log pair kept');
    assert(fs.existsSync(parkedLog) && fs.existsSync(parkedStatus), 'parked job log pair kept');
    assert(fs.existsSync(missingStatusLog), 'missing-status job log kept');
    assert(fs.existsSync(unknownStatusLog) && fs.existsSync(unknownStatusFile), 'unknown-status job log pair kept');
    assert(fs.existsSync(statusOnlyNew), 'status-only record stays untouched without displacing a complete pair');
    for (const p of recentJobPairs) {
      assert(fs.existsSync(p.logP) && fs.existsSync(p.stP), 'recent <14d completed job pair kept: ' + p.logP);
    }
    const remainingOldPairs = oldJobPairs.filter(p => fs.existsSync(p.logP) && fs.existsSync(p.stP));
    assert.equal(remainingOldPairs.length, 195, `expected 195 remaining old completed pairs (200 newest pairs minus 5 recent), got ${remainingOldPairs.length}\n${liveLog}`);
    for (let i = 0; i < 10; i++) {
      assert(!fs.existsSync(oldJobPairs[i].logP) && !fs.existsSync(oldJobPairs[i].stP), 'oldest completed pair pruned: ' + oldJobPairs[i].logP);
    }
    for (let i = 10; i < 205; i++) {
      assert(fs.existsSync(oldJobPairs[i].logP) && fs.existsSync(oldJobPairs[i].stP), 'within newest 200 completed pairs kept: ' + oldJobPairs[i].logP);
    }

    console.log('PASS #4085 bounded retention: lane_tools_source (incl. atomic rename & locked current.txt), stage7-replaced (incl. interrupted recovery), _replaced (incl. manual_keep_20260101 & locked .owner), slot leftovers/shared_payloads/unified shared_godot (incl. main/parked/queue_b), queue/logs (200 completed pairs & terminal status), and all lock/safety holds verified');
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

    // Issue 4359: opus/*, t3/* and work/* threads are read too, behind every guard the neon/* ones have.
    const sqlite = ['--no-warnings', '--experimental-sqlite'];
    if (spawnSync(process.execPath, [...sqlite, '-e', "require('node:sqlite')"], { windowsHide: true }).status !== 0) {
      console.log('SKIP #4359 T3 thread families: Node SQLite is unavailable');
    } else {
      const { DatabaseSync } = requireSqlite();
      const file = path.join(fixture, 'families.sqlite');
      const db = new DatabaseSync(file);
      db.exec([
        'CREATE TABLE projection_projects (project_id TEXT PRIMARY KEY, workspace_root TEXT)',
        'CREATE TABLE orchestration_v2_projection_threads (thread_id TEXT, project_id TEXT, payload_json TEXT, archived_at TEXT, deleted_at TEXT, updated_at TEXT)',
        'CREATE TABLE orchestration_v2_projection_runs (thread_id TEXT, status TEXT, completed_at TEXT)',
        'CREATE TABLE orchestration_v2_projection_provider_turns (thread_id TEXT, status TEXT, completed_at TEXT)',
        'CREATE TABLE orchestration_v2_projection_provider_threads (thread_id TEXT, status TEXT)',
        'CREATE TABLE orchestration_v2_thread_launch_workflows (thread_id TEXT, status TEXT)',
        'CREATE TABLE projection_thread_sessions (thread_id TEXT, status TEXT, active_turn_id TEXT)',
        "INSERT INTO projection_projects VALUES ('ours', '/pc/t3_neon'), ('other', '/pc/somewhere')",
      ].join(';'));
      const idle = '2026-12-22T00:00:00Z', fresh = '2026-12-23T11:30:00Z', want = {};
      let n = 0;
      const row = (branch, reason, { at = idle, project = 'ours', extra = '', where = '' } = {}) => {
        const id = '4359abcd-1234-4567-89ab-' + String(++n).padStart(12, '0');
        const local = where || '/t3/worktrees/t3_neon/t3-' + n;
        db.prepare('INSERT INTO orchestration_v2_projection_threads VALUES (?,?,?,NULL,NULL,?)').run(id, project, JSON.stringify({ worktreePath: local, branch }), at);
        db.prepare('INSERT INTO orchestration_v2_projection_runs VALUES (?,?,?)').run(id, 'completed', at);
        if (extra) db.exec(extra.replaceAll('$id', "'" + id + "'"));
        want[local] = reason;
      };
      for (const branch of ['neon/issue-1', 'neon/t3-look', 'opus/issue-2', 'opus/pass5/fix_a.1', 't3/5d32d7ce', 't3/fix-the-map', 'work/issue-3-r2']) row(branch, '');
      for (const branch of ['main', 'claude/project-thread-4', 'codex/issue-5', 'muse/issue-6', 'opus/', 'opus/-x', 'Opus/issue-7', 'xopus/issue-8', 'opus/a b', 'opus/a;b', 't3']) row(branch, null);
      for (const family of ['neon', 'opus', 't3', 'work']) {
        const live = 'T3 thread is active';
        row(family + '/issue-10', live, { extra: "UPDATE orchestration_v2_projection_runs SET status = 'running', completed_at = NULL WHERE thread_id = $id" });
        row(family + '/issue-11', live, { extra: "INSERT INTO orchestration_v2_projection_provider_turns VALUES ($id, 'running', NULL)" });
        row(family + '/issue-12', live, { extra: "INSERT INTO orchestration_v2_projection_provider_threads VALUES ($id, 'Working')" });
        row(family + '/issue-13', live, { extra: "INSERT INTO orchestration_v2_thread_launch_workflows VALUES ($id, 'starting')" });
        row(family + '/issue-14', live, { extra: "INSERT INTO projection_thread_sessions VALUES ($id, 'ready', 'turn-1')" });
        row(family + '/issue-15', 'T3 thread has not reached the idle cutoff', { at: fresh });
      }
      // Two threads on one folder: both must be ours, and they must agree on the branch.
      row('opus/issue-20', '', { where: '/t3/worktrees/t3_neon/shared-project' });
      row('opus/issue-20', 'another T3 workspace also names this worktree', { where: '/t3/worktrees/t3_neon/shared-project', project: 'other' });
      row('opus/issue-21', null, { where: '/t3/worktrees/t3_neon/two-branches' });
      row('opus/issue-22', null, { where: '/t3/worktrees/t3_neon/two-branches' });
      row('opus/issue-23', null, { project: 'other' });
      db.close();
      const out = runSync(process.execPath, [...sqlite, path.join(TOOLS, 'neon_idle_threads.js'), file, '/pc/t3_neon', '2026-12-23T09:00:00Z'], process.env);
      const got = new Map(out.trim().split(/\r?\n/).map(line => JSON.parse(line)).map(t => [t.path, t.keep]));
      for (const [local, reason] of Object.entries(want)) assert.equal(got.has(local) ? got.get(local) : null, reason, local + '\n' + out);
      assert.equal(got.size, Object.values(want).filter(reason => reason !== null).length);
      console.log('PASS #4359 T3 thread families: neon, opus, t3 and work only, each behind the running, turning, busy, launching, session, idle and workspace guards');
    }
  }

  console.log('PASS janitor_4085_tests: all Wave 1C leak fix, Order 27 git-shadow fix, and bounded retention tests passed');
} finally {
  removeTestDir(fixture);
}
