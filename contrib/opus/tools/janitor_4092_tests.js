'use strict';
// Issue 4092 (Wave 2B): isolated temp-dir unit tests for:
//   1. Root Cause A: quarantined slot saved-leftovers exclude provably rebuildable .godot/
//      import files (Test-GeneratedImportFile), sidecars of tracked/proven files, and plain
//      godot/ files SHA-256 byte-identical to live build/godot (including verified
//      *_ships_copied.txt entries whose live build/godot copy matches SHA-256) from the
//      200 MiB salvage cap, while STILL saving genuine edits/untracked files fail-closed.
//   2. Root Cause B: quarantined slot archives >48h with unconfirmed squash-merged commits
//      can release safely ONLY when strict structured metadata names one issue, GitHub REST
//      confirms that issue is closed and referenced by a merged PR in rcbailey12/voidsworn,
//      zero active leases/reparse points/stashes exist, and genuine leftovers are saved and
//      verified under the cap before atomic rename-before-delete.
//   3. Negative safety tests (MUST KEEP): open issue, closed issue without merged PR,
//      unmerged/fork PR, failed GitHub lookup, genuine >cap non-rebuildable art file,
//      SHA-256 mismatch vs live build/godot, quarantine <48h old, active .slot-lease,
//      reparse point/junction inside quarantine, arbitrary-text issue mention, conflicting
//      metadata, tampered sha256.json, local stash, and strict ordinary-checkout check.
//   4. slotleftovertrim interrupted .deleting-* cleanup and parity_campaign.bat reseal check.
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
const HEAD = path.join(TOOLS, 'jobs/opus_job_head.ps1');
const PARITY_BAT = path.join(TOOLS, 'parity_campaign.bat');
const shell = process.platform === 'win32' ? 'powershell.exe' : 'pwsh';

if (spawnSync(shell, ['-NoProfile', '-Command', 'exit 0'], { windowsHide: true }).error) {
  if (process.env.CI) throw new Error(shell + ' is required in CI');
  console.log('SKIP janitor_4092_tests: ' + shell + ' unavailable');
  process.exit(0);
}

const fixture = fs.mkdtempSync(path.join(os.tmpdir(), 'j4092-'));
const temp = path.join(fixture, 'tmp');
fs.mkdirSync(temp, { recursive: true });

function put(file, data) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, data);
  return file;
}

function sha256File(file) {
  return crypto.createHash('sha256').update(fs.readFileSync(file)).digest('hex');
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

function makeFakeGh(apiDir) {
  fs.mkdirSync(apiDir, { recursive: true });
  put(path.join(apiDir, 'issues.json'), '{}');
  put(path.join(apiDir, 'timelines.json'), '{}');
  put(path.join(apiDir, 'pulls.json'), '{}');
  const script = put(path.join(apiDir, 'fake-gh.ps1'), [
    '$global:LASTEXITCODE = 1',
    'if ($env:FAKE_GH_FAIL -eq "1") { Write-Output "simulated network failure"; return }',
    'if ($args.Count -lt 4 -or $args[0] -ne "api" -or $args[1] -ne "--method" -or $args[2] -ne "GET") { return }',
    '$route = [string]$args[3]',
    'if ($route -cmatch "^repos/rcbailey12/voidsworn/issues/([1-9][0-9]*)$") {',
    '  $num = $Matches[1]',
    '  $doc = Get-Content -LiteralPath (Join-Path $PSScriptRoot "issues.json") -Raw | ConvertFrom-Json',
    '  $prop = $doc.PSObject.Properties[$num]',
    '  if (-not $prop -or $null -eq $prop.Value) { return }',
    '  $global:LASTEXITCODE = 0',
    '  return (ConvertTo-Json -Compress -Depth 10 -InputObject $prop.Value)',
    '}',
    'if ($route -cmatch "^repos/rcbailey12/voidsworn/issues/([1-9][0-9]*)/timeline\\?per_page=100$") {',
    '  $num = $Matches[1]',
    '  $doc = Get-Content -LiteralPath (Join-Path $PSScriptRoot "timelines.json") -Raw | ConvertFrom-Json',
    '  $prop = $doc.PSObject.Properties[$num]',
    '  if ($prop -and $null -eq $prop.Value) { return }',
    '  $items = @(if ($prop) { $prop.Value })',
    '  $global:LASTEXITCODE = 0',
    '  if (-not $items.Count) { return "[[]]" }',
    '  return ("[[]," + (ConvertTo-Json -Compress -Depth 12 -InputObject $items) + "]")',
    '}',
    'if ($route -cmatch "^repos/rcbailey12/voidsworn/pulls\\?state=closed&head=([^&]+)&per_page=100$") {',
    '  $head = [uri]::UnescapeDataString($Matches[1])',
    '  $doc = Get-Content -LiteralPath (Join-Path $PSScriptRoot "pulls.json") -Raw | ConvertFrom-Json',
    '  $prop = $doc.PSObject.Properties[$head]',
    '  if ($prop -and $null -eq $prop.Value) { return }',
    '  $items = @(if ($prop) { $prop.Value })',
    '  $global:LASTEXITCODE = 0',
    '  if (-not $items.Count) { return "[[]]" }',
    '  return ("[[]," + (ConvertTo-Json -Compress -Depth 12 -InputObject $items) + "]")',
    '}',
  ].join('\n'));
  return {
    exe: script,
    setIssues: obj => put(path.join(apiDir, 'issues.json'), JSON.stringify(obj)),
    setTimelines: obj => put(path.join(apiDir, 'timelines.json'), JSON.stringify(obj)),
    setPulls: obj => put(path.join(apiDir, 'pulls.json'), JSON.stringify(obj)),
  };
}

function withHeldLock(lockPath, fn) {
  const readyFile = path.join(temp, 'lock-ready-' + crypto.randomBytes(6).toString('hex') + '.txt');
  const stopFile = path.join(temp, 'lock-stop-' + crypto.randomBytes(6).toString('hex') + '.txt');
  const scriptFile = path.join(temp, 'hold-lock-' + crypto.randomBytes(6).toString('hex') + '.ps1');
  put(scriptFile, [
    '$ErrorActionPreference = "Stop"',
    '$fs = [IO.File]::Open($env:LOCK_PATH, "OpenOrCreate", "ReadWrite", "None")',
    'try {',
    '  [IO.File]::WriteAllText($env:READY_FILE, "locked")',
    '  $deadline = [DateTime]::UtcNow.AddSeconds(60)',
    '  while (-not [IO.File]::Exists($env:STOP_FILE) -and [DateTime]::UtcNow -lt $deadline) { Start-Sleep -Milliseconds 50 }',
    '} finally {',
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

function makeQuarantineFixture(name) {
  const prof = path.join(fixture, name);
  const pc = path.join(prof, 'Downloads', 'voidsworn_test');
  const origin = path.join(fixture, name + '-origin.git');
  const work = path.join(fixture, name + '-work');
  const mirror = path.join(pc, 'repo-mirror.git');
  const apiDir = path.join(fixture, name + '-api');
  const gh = makeFakeGh(apiDir);
  const gEnv = baseEnv(prof);

  fs.mkdirSync(path.join(pc, 'board'), { recursive: true });
  fs.mkdirSync(work, { recursive: true });

  runSync('git', ['init', '-q', '-b', 'main', work], gEnv);
  put(path.join(work, '.gitignore'), 'godot/.godot\n');
  put(path.join(work, 'godot/.gitignore'), '.godot/\ngen/\n*.import\n*.uid\nassets/ships/*/\n');
  put(path.join(work, 'godot/rules/tiny_edit.gd'), 'extends RefCounted\nconst V := 1\n');
  put(path.join(work, 'godot/assets/ships/tracked_ship.glb'), Buffer.alloc(1024, 0x41));
  runSync('git', ['-C', work, 'add', '.'], gEnv);
  runSync('git', ['-C', work, 'commit', '-qm', 'base main'], gEnv);
  const baseSha = runSync('git', ['-C', work, 'rev-parse', 'HEAD'], gEnv).trim();

  // Create a feature branch commit that will be squash-merged into main (and its branch deleted).
  runSync('git', ['-C', work, 'checkout', '-qb', 'codex/issue-40921'], gEnv);
  put(path.join(work, 'godot/rules/tiny_edit.gd'), 'extends RefCounted\nconst V := 2\n');
  runSync('git', ['-C', work, 'add', '.'], gEnv);
  runSync('git', ['-C', work, 'commit', '-qm', 'pr commit before squash'], gEnv);
  const unconfirmedPrSha = runSync('git', ['-C', work, 'rev-parse', 'HEAD'], gEnv).trim();

  // Squash-merge into main and delete the feature branch so unconfirmedPrSha has zero live ancestry on origin.
  runSync('git', ['-C', work, 'checkout', '-q', 'main'], gEnv);
  put(path.join(work, 'godot/rules/tiny_edit.gd'), 'extends RefCounted\nconst V := 2\n');
  runSync('git', ['-C', work, 'add', '.'], gEnv);
  runSync('git', ['-C', work, 'commit', '-qm', 'Squash merge PR #40999 (Refs #40921)'], gEnv);
  const mainSha = runSync('git', ['-C', work, 'rev-parse', 'HEAD'], gEnv).trim();
  runSync('git', ['-C', work, 'branch', '-D', 'codex/issue-40921'], gEnv);

  runSync('git', ['clone', '-q', '--bare', work, origin], gEnv);
  runSync('git', ['clone', '-q', '--mirror', origin, mirror], gEnv);

  // Also seed unconfirmedPrSha as an object only in a temporary bundle we can fetch into quarantined checkouts.
  return { prof, pc, origin, work, mirror, gh, gEnv, baseSha, mainSha, unconfirmedPrSha };
}

function seedQuarantineArchive(fx, {
  slot = 'slot_gpu_1',
  id,
  checkoutSha,
  issueNum = null,
  attemptLeaf = 'out_20261215_100000_1',
  ageDate,
  writeSha256 = true,
  tamperLastUse = false,
  conflictingOwnerIssue = null,
  arbitraryTextOnly = false,
  publicationRef = null,
  setupRepo = null,
}) {
  const slotDir = path.join(fx.pc, 'slots', slot);
  const archive = path.join(slotDir, 'saved-leftovers', id);
  const qRepo = path.join(archive, 'original_repo');
  fs.mkdirSync(archive, { recursive: true });

  runSync('git', ['clone', '-q', '--local', fx.mirror, qRepo], fx.gEnv);
  if (checkoutSha === fx.unconfirmedPrSha) {
    // Pull the unconfirmed squash commit directly from the local work repo's object store.
    runSync('git', ['-C', qRepo, 'fetch', '-q', fx.work, fx.unconfirmedPrSha], fx.gEnv);
    runSync('git', ['-C', qRepo, 'checkout', '-q', '--detach', fx.unconfirmedPrSha], fx.gEnv);
  } else {
    runSync('git', ['-C', qRepo, 'checkout', '-q', '--detach', checkoutSha], fx.gEnv);
  }

  const hashes = {};
  if (arbitraryTextOnly) {
    const relHold = put(path.join(archive, 'released_hold.txt'), 'Released note mentioning issue #40921 in free text only\n');
    hashes['released_hold.txt'] = sha256File(relHold);
  } else if (issueNum !== null) {
    const attemptDir = path.join(fx.pc, `job${issueNum}_look`, attemptLeaf);
    fs.mkdirSync(attemptDir, { recursive: true });
    const lastUsePath = put(path.join(archive, 'last_use.txt'),
      `attempt ${attemptDir}\nname new\npin ${checkoutSha}\nat 2026-12-15T10:00:00Z\n`);
    const ownerAttempt = conflictingOwnerIssue !== null
      ? path.join(fx.pc, `job${conflictingOwnerIssue}_other`, attemptLeaf)
      : attemptDir;
    const ownerPath = put(path.join(archive, 'owner.txt'),
      `attempt ${ownerAttempt}\ntoken ${'a'.repeat(32)}\nreleased 2026-12-15T11:00:00Z\n`);
    const holdPath = put(path.join(archive, 'hold.txt'),
      `the last job's leftovers could not be saved\nlast use: ${attemptDir} new\nWrite ledger hold.\nThe Board removes this file once it has looked.\n`);
    put(path.join(archive, 'released_hold.txt'), fs.readFileSync(holdPath));
    hashes['hold.txt'] = sha256File(holdPath);
    hashes['owner.txt'] = sha256File(ownerPath);
    hashes['last_use.txt'] = sha256File(lastUsePath);
    if (publicationRef) {
      const ledgerPath = put(path.join(archive, 'write_ledger.json'), JSON.stringify({
        head: checkoutSha,
        publication: { ref: publicationRef, head: checkoutSha },
      }));
      hashes['write_ledger.json'] = sha256File(ledgerPath);
    }
    if (writeSha256) {
      put(path.join(archive, 'sha256.json'), JSON.stringify(hashes));
    }
    if (tamperLastUse) {
      put(lastUsePath, `attempt ${attemptDir}\nname new\npin ${checkoutSha}\nat 2026-12-15T10:00:01Z\n`);
    }
  } else {
    put(path.join(archive, 'released_hold.txt'), 'released fixture without issue metadata\n');
  }

  if (setupRepo) setupRepo(qRepo, archive);
  dateTree(archive, ageDate);
  return { slotDir, archive, qRepo };
}

try {
  const nowIso = '2026-12-18T12:00:00Z';
  const nowMs = Date.parse(nowIso);
  const old60h = new Date(nowMs - 60 * 3600e3);
  const recent36h = new Date(nowMs - 36 * 3600e3);
  const testCap = String(64 * 1024); // 64 KiB cap in fixture to prove >cap exclusion without 200 MiB temp files.

  // =========================================================================
  // 1. POSITIVE: >cap rebuildable .godot/ + SHA-256 verified build/godot copies
  //    inside a >48h closed-issue squash-merged quarantine release cleanly via
  //    janitor.ps1 while saving tiny real patch & untracked leftover fail-closed!
  // =========================================================================
  {
    const fx = makeQuarantineFixture('pos-squash');
    const bigCtex = Buffer.alloc(96 * 1024, 0x11);
    const bigShip = Buffer.alloc(96 * 1024, 0x22);
    const bigGen = Buffer.alloc(96 * 1024, 0x33);

    // Seed live build/godot with exact copies of bigShip and bigGen.
    const liveShip = put(path.join(fx.pc, 'build/godot/assets/ships/V16_37/big_ship.glb'), bigShip);
    put(path.join(fx.pc, 'build/godot/gen/ships/big_gen.scn'), bigGen);
    const shipSha = sha256File(liveShip);

    const id = 'a'.repeat(32);
    const seeded = seedQuarantineArchive(fx, {
      id,
      checkoutSha: fx.unconfirmedPrSha,
      issueNum: 40921,
      ageDate: old60h,
      setupRepo: (qRepo, archive) => {
        // >cap rebuildable .godot/ import cache
        put(path.join(qRepo, 'godot/.godot/imported/big_hull-1234.ctex'), bigCtex);
        put(path.join(qRepo, 'godot/.godot/uid_cache.bin'), Buffer.alloc(1024, 0x12));
        // >cap byte-verified copies of live build/godot ship & gen files + sidecar + verified *_ships_copied.txt
        put(path.join(qRepo, 'godot/assets/ships/V16_37/big_ship.glb'), bigShip);
        put(path.join(qRepo, 'godot/assets/ships/V16_37/big_ship.glb.import'), '[remap]\nimporter="scene"\n');
        put(path.join(qRepo, 'godot/gen/ships/big_gen.scn'), bigGen);
        put(path.join(archive, 'new_ships_copied.txt'), `${shipSha} ${bigShip.length} godot/assets/ships/V16_37/big_ship.glb\n`);
        // Tiny real tracked edit + tiny real untracked leftover + small SHA-256-mismatched ship file (ALL MUST BE SAVED!)
        put(path.join(qRepo, 'godot/rules/tiny_edit.gd'), 'extends RefCounted\nconst V := 3 # tiny real edit\n');
        put(path.join(qRepo, 'notes/real_leftover.txt'), 'must preserve this real note\n');
        put(path.join(fx.pc, 'build/godot/assets/ships/V16_37/small_diff.glb'), 'LIVE_BUILD_BYTES');
        put(path.join(qRepo, 'godot/assets/ships/V16_37/small_diff.glb'), 'LOCAL_EDIT_BYTES');
      },
    });

    fx.gh.setIssues({
      40921: { number: 40921, state: 'closed', labels: [] },
    });
    fx.gh.setTimelines({
      40921: [{
        event: 'cross-referenced',
        source: {
          type: 'issue',
          issue: {
            number: 40999,
            state: 'closed',
            repository: { full_name: 'rcbailey12/voidsworn' },
            pull_request: { merged_at: '2026-12-15T12:00:00Z' },
          },
        },
      }],
    });

    const jEnv = baseEnv(fx.prof, {
      PC_TEST_NOW: nowIso,
      PC_TEST_SOURCE: fx.origin,
      PC_TEST_MIRROR: fx.mirror,
      PC_TEST_RELAY_SOURCE: fx.origin,
      PC_TEST_RELAY2_SOURCE: fx.origin,
      PC_TEST_GH: fx.gh.exe,
      PC_TEST_LEFTOVER_CAP: testCap,
    });

    // Dry run previews cleanly and touches nothing.
    const dryLog = runSync(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', JANITOR, '--dry-run'], jEnv);
    assert.match(dryLog, /would save and verify quarantined slot:.*confirmed via closed issue #40921 merged PR #40999/, dryLog);
    assert(fs.existsSync(seeded.archive), 'dry run must keep quarantine');
    assert(!fs.existsSync(path.join(fx.pc, 'board/saved_slot_leftovers')), 'dry run must not write salvage');

    // Live run saves tiny real patch + untracked file, writes squash_merge_proof.json, and removes quarantine atomically.
    const liveLog = runSync(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', JANITOR, '--low-space'], jEnv);
    assert.match(liveLog, /removed .*confirmed via closed issue #40921 merged PR #40999/, liveLog);
    assert(!fs.existsSync(seeded.archive), 'live run must remove verified >48h closed-issue squash-merged quarantine');
    const leftoverParent = path.join(seeded.slotDir, 'saved-leftovers');
    assert.deepEqual(fs.readdirSync(leftoverParent), [], 'no leftover .deleting-* folder after atomic removal');

    const savesRoot = path.join(fx.pc, 'board/saved_slot_leftovers');
    const savedDirs = fs.readdirSync(savesRoot);
    assert.equal(savedDirs.length, 1, 'exactly one verified salvage directory written');
    const saved = path.join(savesRoot, savedDirs[0]);
    assert.equal(fs.readFileSync(path.join(saved, 'files/notes/real_leftover.txt'), 'utf8'), 'must preserve this real note\n');
    assert.equal(fs.readFileSync(path.join(saved, 'files/godot/assets/ships/V16_37/small_diff.glb'), 'utf8'), 'LOCAL_EDIT_BYTES');
    assert.match(fs.readFileSync(path.join(saved, 'changes.patch'), 'utf8'), /const V := 3 # tiny real edit/);
    assert(!fs.existsSync(path.join(saved, 'files/godot/.godot/imported/big_hull-1234.ctex')), 'rebuildable .godot file excluded from salvage');
    assert(!fs.existsSync(path.join(saved, 'files/godot/assets/ships/V16_37/big_ship.glb')), 'live build/godot ship copy excluded from salvage');
    assert(!fs.existsSync(path.join(saved, 'files/godot/assets/ships/V16_37/big_ship.glb.import')), 'proven ship .import sidecar excluded from salvage');
    assert(!fs.existsSync(path.join(saved, 'files/godot/gen/ships/big_gen.scn')), 'live build/godot gen copy excluded from salvage');
    const proofDoc = JSON.parse(fs.readFileSync(path.join(saved, 'quarantine/squash_merge_proof.json'), 'utf8'));
    assert.equal(proofDoc.issue, 40921);
    assert.equal(proofDoc.merged_pr, 40999);
    assert.equal(proofDoc.head, fx.unconfirmedPrSha);
    assert(proofDoc.unconfirmed_commits.includes(fx.unconfirmedPrSha));
    console.log('PASS #4092 positive: >cap rebuildable .godot/ + verified build/godot copies excluded, closed-issue squash-merge proof verified, tiny real patch saved, quarantine removed atomically');
  }

  // =========================================================================
  // 2. NEGATIVE SUITE (ALL MUST KEEP!)
  // =========================================================================
  {
    const fx = makeQuarantineFixture('neg-suite');
    const bigBuildBytes = Buffer.alloc(96 * 1024, 0x55);
    const bigMismatchBytes = Buffer.from(bigBuildBytes);
    bigMismatchBytes[bigMismatchBytes.length - 1] ^= 0xff; // Same length, 1-byte SHA-256 mismatch!
    put(path.join(fx.pc, 'build/godot/assets/ships/V16_37/mismatch_ship.glb'), bigBuildBytes);
    put(path.join(fx.pc, 'build/godot/assets/ships/tracked_ship.glb'), Buffer.alloc(96 * 1024, 0x66));

    fx.gh.setIssues({
      3068: { number: 3068, state: 'open', labels: [] },
      40921: { number: 40921, state: 'closed', labels: [] },
      40922: { number: 40922, state: 'closed', labels: [] },
      40923: { number: 40923, state: 'closed', labels: [] },
      40924: { number: 40924, state: 'closed', labels: [] },
      40925: { number: 40925, state: 'closed', labels: [{ name: 'running' }] },
    });
    fx.gh.setTimelines({
      3068: [{
        event: 'cross-referenced',
        source: { type: 'issue', issue: { number: 41000, state: 'closed', repository: { full_name: 'rcbailey12/voidsworn' }, pull_request: { merged_at: '2026-12-15T12:00:00Z' } } },
      }],
      40921: [{
        event: 'cross-referenced',
        source: { type: 'issue', issue: { number: 40999, state: 'closed', repository: { full_name: 'rcbailey12/voidsworn' }, pull_request: { merged_at: '2026-12-15T12:00:00Z' } } },
      }],
      40922: [], // Closed issue with NO merged PR!
      40923: [{
        event: 'cross-referenced',
        source: { type: 'issue', issue: { number: 41001, state: 'closed', repository: { full_name: 'rcbailey12/voidsworn' }, pull_request: { merged_at: null } } },
      }],
      40924: [{
        event: 'cross-referenced',
        source: { type: 'issue', issue: { number: 41002, state: 'closed', repository: { full_name: 'outside-fork/voidsworn' }, pull_request: { merged_at: '2026-12-15T12:00:00Z' } } },
      }],
      40925: [{
        event: 'cross-referenced',
        source: { type: 'issue', issue: { number: 41003, state: 'closed', repository: { full_name: 'rcbailey12/voidsworn' }, pull_request: { merged_at: '2026-12-15T12:00:00Z' } } },
      }],
    });

    const trimEnv = extra => baseEnv(fx.prof, {
      PC_TEST_HELPER: '1',
      PC_TEST_HELPER_VT: fx.pc,
      PC_TEST_SOURCE: fx.origin,
      PC_TEST_MIRROR: fx.mirror,
      PC_TEST_COMMAND_LINES: '',
      PC_TEST_GH: fx.gh.exe,
      PC_TEST_LEFTOVER_CAP: testCap,
      ...extra,
    });
    const runTrim = (id, mode = 'live', extra = {}) => runSync(shell, [
      '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', HEAD, 'slotquarantinetrim', 'slot_gpu_1', id, mode, nowIso,
    ], trimEnv(extra));

    // 2a. Open issue quarantine (#3068) -> MUST KEEP!
    const idOpen = '1'.repeat(32);
    const qOpen = seedQuarantineArchive(fx, { id: idOpen, checkoutSha: fx.unconfirmedPrSha, issueNum: 3068, ageDate: old60h });
    let out = runTrim(idOpen);
    assert.match(out, /kept quarantined slot.*issue #3068 is open/, out);
    assert(fs.existsSync(qOpen.archive), 'open issue quarantine must stay');

    // 2b. Closed issue with NO merged PR (#40922), unmerged PR (#40923), fork PR (#40924), running label (#40925) -> MUST KEEP!
    for (const [label, hex, num, rx] of [
      ['closed-no-pr', '2', 40922, /no merged PR referencing #40922/],
      ['closed-unmerged-pr', '3', 40923, /no merged PR referencing #40923/],
      ['closed-fork-pr', '4', 40924, /no merged PR referencing #40924/],
      ['closed-running-label', '5', 40925, /issue #40925 is running/],
    ]) {
      const id = hex.repeat(32);
      const q = seedQuarantineArchive(fx, { id, checkoutSha: fx.unconfirmedPrSha, issueNum: num, ageDate: old60h });
      out = runTrim(id);
      assert.match(out, rx, `${label}: ${out}`);
      assert(fs.existsSync(q.archive), `${label} must stay`);
    }

    // 2c. Failed GitHub lookup (API error AND missing PC_TEST_GH) -> MUST KEEP!
    const idGhFail = '6'.repeat(32);
    const qGhFail = seedQuarantineArchive(fx, { id: idGhFail, checkoutSha: fx.unconfirmedPrSha, issueNum: 40921, ageDate: old60h });
    out = runTrim(idGhFail, 'live', { FAKE_GH_FAIL: '1' });
    assert.match(out, /kept quarantined slot.*GitHub API GET issues\/40921 failed/, out);
    assert(fs.existsSync(qGhFail.archive), 'failed GitHub lookup must keep quarantine');
    out = runTrim(idGhFail, 'live', { PC_TEST_GH: '' });
    assert.match(out, /kept quarantined slot.*PC_TEST_GH not set/, out);
    assert(fs.existsSync(qGhFail.archive), 'unset PC_TEST_GH must keep quarantine');

    // 2d. Genuine >cap non-rebuildable art file -> MUST KEEP (in both dry and live)!
    const idBigArt = '7'.repeat(32);
    const qBigArt = seedQuarantineArchive(fx, {
      id: idBigArt,
      checkoutSha: fx.unconfirmedPrSha,
      issueNum: 40921,
      ageDate: old60h,
      setupRepo: qRepo => {
        put(path.join(qRepo, 'art/unique_hero.png'), Buffer.alloc(96 * 1024, 0x77));
      },
    });
    out = runTrim(idBigArt, 'dry');
    assert.match(out, /kept quarantined slot.*more than the 65536 bytes the save may take/, out);
    out = runTrim(idBigArt, 'live');
    assert.match(out, /kept quarantined slot.*more than the 65536 bytes the save may take/, out);
    assert(fs.existsSync(qBigArt.archive), 'genuine >cap art file must keep quarantine');

    // 2e. Modified/untracked ship file differing from live build/godot (SHA-256 mismatch!) -> MUST KEEP when >cap!
    const idMismatch = '8'.repeat(32);
    const qMismatch = seedQuarantineArchive(fx, {
      id: idMismatch,
      checkoutSha: fx.unconfirmedPrSha,
      issueNum: 40921,
      ageDate: old60h,
      setupRepo: qRepo => {
        put(path.join(qRepo, 'godot/assets/ships/V16_37/mismatch_ship.glb'), bigMismatchBytes);
      },
    });
    out = runTrim(idMismatch, 'live');
    assert.match(out, /kept quarantined slot.*more than the 65536 bytes the save may take/, out);
    assert(fs.existsSync(qMismatch.archive), 'SHA-256 mismatch vs live build/godot must keep quarantine when >cap');

    // 2f. Modified tracked ship file differing from live build/godot (>cap diff) -> MUST KEEP!
    const idTrackedDiff = '9'.repeat(32);
    const qTrackedDiff = seedQuarantineArchive(fx, {
      id: idTrackedDiff,
      checkoutSha: fx.mainSha,
      issueNum: 40921,
      ageDate: old60h,
      setupRepo: qRepo => {
        // Non-compressible pseudo-random bytes differing from live build/godot so binary diff exceeds 64 KiB cap!
        const rand = crypto.createHash('sha512');
        const chunks = [];
        for (let i = 0; i < 1600; i++) chunks.push(crypto.createHash('sha512').update('block-' + i).digest());
        put(path.join(qRepo, 'godot/assets/ships/tracked_ship.glb'), Buffer.concat(chunks));
      },
    });
    out = runTrim(idTrackedDiff, 'live');
    assert.match(out, /kept quarantined slot.*exceed the save limit/, out);
    assert(fs.existsSync(qTrackedDiff.archive), 'tracked >cap binary diff mismatching live build/godot must keep quarantine');

    // 2g. Quarantine <48h old (36h old) on unconfirmed squash-merged commit -> MUST KEEP!
    const idYoung = 'b'.repeat(32);
    const qYoung = seedQuarantineArchive(fx, { id: idYoung, checkoutSha: fx.unconfirmedPrSha, issueNum: 40921, ageDate: recent36h });
    out = runTrim(idYoung, 'live');
    assert.match(out, /kept quarantined slot.*younger than 48 hours/, out);
    assert(fs.existsSync(qYoung.archive), '<48h quarantine must stay');

    // 2h. Active .slot-lease held on slot -> MUST KEEP!
    const idLease = 'c'.repeat(32);
    const qLease = seedQuarantineArchive(fx, { id: idLease, checkoutSha: fx.unconfirmedPrSha, issueNum: 40921, ageDate: old60h });
    withHeldLock(path.join(qLease.slotDir, '.slot-lease'), () => {
      const leaseOut = runTrim(idLease, 'live');
      assert.match(leaseOut, /kept quarantined slot/, leaseOut);
      assert(fs.existsSync(qLease.archive), 'active .slot-lease must keep quarantine');
    });

    // 2i. Reparse point / junction inside quarantine -> MUST KEEP and never touch target!
    const idLink = 'd'.repeat(32);
    const outsideTarget = path.join(fixture, 'outside-junction-target');
    const sentinel = put(path.join(outsideTarget, 'precious.txt'), 'never delete me\n');
    const qLink = seedQuarantineArchive(fx, {
      id: idLink,
      checkoutSha: fx.unconfirmedPrSha,
      issueNum: 40921,
      ageDate: old60h,
      setupRepo: qRepo => {
        const linkPath = path.join(qRepo, 'godot/linked_escape');
        if (process.platform === 'win32') {
          runSync('cmd.exe', ['/d', '/c', 'mklink', '/J', linkPath, outsideTarget], fx.gEnv);
        } else {
          fs.symlinkSync(outsideTarget, linkPath, 'dir');
        }
      },
    });
    out = runTrim(idLink, 'live');
    assert.match(out, /kept quarantined slot.*linked quarantine entry/, out);
    assert(fs.existsSync(qLink.archive), 'quarantine with reparse point/junction must stay');
    assert.equal(fs.readFileSync(sentinel, 'utf8'), 'never delete me\n', 'junction target must remain untouched');

    // 2j. Arbitrary text mentioning #40921, conflicting metadata, tampered sha256.json, and local stash -> MUST KEEP!
    const idArb = 'e'.repeat(32);
    const qArb = seedQuarantineArchive(fx, { id: idArb, checkoutSha: fx.unconfirmedPrSha, arbitraryTextOnly: true, ageDate: old60h });
    out = runTrim(idArb, 'live');
    assert.match(out, /kept quarantined slot.*not confirmed on GitHub/, out);
    assert(fs.existsSync(qArb.archive), 'arbitrary text must never authorize closed-issue proof');

    const idConflict = 'f'.repeat(32);
    const qConflict = seedQuarantineArchive(fx, { id: idConflict, checkoutSha: fx.unconfirmedPrSha, issueNum: 40921, conflictingOwnerIssue: 40922, ageDate: old60h });
    out = runTrim(idConflict, 'live');
    assert.match(out, /kept quarantined slot.*conflicting issues/, out);
    assert(fs.existsSync(qConflict.archive), 'conflicting metadata must stay');

    const idTamper = '0'.repeat(31) + '1';
    const qTamper = seedQuarantineArchive(fx, { id: idTamper, checkoutSha: fx.unconfirmedPrSha, issueNum: 40921, tamperLastUse: true, ageDate: old60h });
    out = runTrim(idTamper, 'live');
    assert.match(out, /kept quarantined slot.*hash mismatch/, out);
    assert(fs.existsSync(qTamper.archive), 'tampered sha256.json metadata must stay');

    const idStash = '0'.repeat(31) + '2';
    const qStash = seedQuarantineArchive(fx, {
      id: idStash,
      checkoutSha: fx.unconfirmedPrSha,
      issueNum: 40921,
      ageDate: old60h,
      setupRepo: qRepo => {
        put(path.join(qRepo, 'godot/rules/tiny_edit.gd'), 'extends RefCounted\nconst V := 99\n');
        runSync('git', ['-C', qRepo, 'stash', 'push', '-q', '-m', 'local stash'], fx.gEnv);
      },
    });
    out = runTrim(idStash, 'live');
    assert.match(out, /kept quarantined slot.*local stash present/, out);
    assert(fs.existsSync(qStash.archive), 'local stash must block squash-merge fallback');

    // 2k. Interrupted .deleting-<32hex> inside saved-leftovers is swept cleanly by slotleftovertrim!
    const orphanDel = path.join(fx.pc, 'slots/slot_gpu_1/saved-leftovers/.deleting-' + 'e'.repeat(32));
    put(path.join(orphanDel, 'partial.bin'), 'stale partial');
    const trimLeftOut = runSync(shell, [
      '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', HEAD, 'slotleftovertrim', 'slot_gpu_1',
    ], trimEnv());
    assert.match(trimLeftOut, /removed interrupted saved-leftovers delete/, trimLeftOut);
    assert(!fs.existsSync(orphanDel), 'interrupted .deleting-* folder must be cleaned by slotleftovertrim');

    console.log('PASS #4092 negative safety suite: open issue, unmerged/missing/fork PR, running label, GitHub failure, >cap art, SHA-256 mismatch, <48h age, active .slot-lease, junction, arbitrary text, metadata conflict, tampered hash, and local stash ALL KEPT');
  }

  // =========================================================================
  // 3. STRICT ORDINARY CHECKOUT CHECK: Test-CleanupPublishedCommit stays strict
  //    for non-quarantine checkouts even when the owning issue is closed!
  // =========================================================================
  {
    const fx = makeQuarantineFixture('strict-ordinary');
    const relayClone = path.join(fx.pc, 'board/issue-40921/relay_clone');
    fs.mkdirSync(path.dirname(relayClone), { recursive: true });
    runSync('git', ['clone', '-q', fx.origin, relayClone], fx.gEnv);
    runSync('git', ['-C', relayClone, 'fetch', '-q', fx.work, fx.unconfirmedPrSha], fx.gEnv);
    runSync('git', ['-C', relayClone, 'checkout', '-q', '--detach', fx.unconfirmedPrSha], fx.gEnv);
    dateTree(path.join(fx.pc, 'board/issue-40921'), old60h);

    fx.gh.setIssues({ 40921: { number: 40921, state: 'closed', labels: [] } });
    fx.gh.setTimelines({
      40921: [{
        event: 'cross-referenced',
        source: { type: 'issue', issue: { number: 40999, state: 'closed', repository: { full_name: 'rcbailey12/voidsworn' }, pull_request: { merged_at: '2026-12-15T12:00:00Z' } } },
      }],
    });

    const jEnv = baseEnv(fx.prof, {
      PC_TEST_NOW: nowIso,
      PC_TEST_SOURCE: fx.origin,
      PC_TEST_MIRROR: fx.mirror,
      PC_TEST_RELAY_SOURCE: fx.origin,
      PC_TEST_RELAY2_SOURCE: fx.origin,
      PC_TEST_GH: fx.gh.exe,
    });
    const log = runSync(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', JANITOR, '--low-space'], jEnv);
    assert(fs.existsSync(relayClone), 'ordinary non-quarantine checkout with unconfirmed commit MUST stay kept:\n' + log);
    assert.match(log, /is not confirmed on GitHub/, log);
    console.log('PASS #4092 strict invariant: Test-CleanupPublishedCommit keeps unconfirmed commits on ordinary non-quarantine checkouts');
  }

  // =========================================================================
  // 4. parity_campaign.bat: retired export_campaign.js removed, reseal_tables.gd -- check wired, CRLF intact
  // =========================================================================
  {
    const batRaw = fs.readFileSync(PARITY_BAT, 'utf8');
    assert(!batRaw.includes('export_campaign.js'), 'parity_campaign.bat must not reference retired export_campaign.js');
    assert(batRaw.includes('res://rules/tools/reseal_tables.gd -- check'), 'parity_campaign.bat must call reseal_tables.gd -- check');
    assert(!/(?<!\r)\n/.test(batRaw), 'parity_campaign.bat must maintain pure CRLF line endings');
    console.log('PASS #4092 parity_campaign.bat: retired export_campaign.js replaced with reseal_tables.gd -- check with pure CRLF');
  }

  console.log('PASS janitor_4092_tests: all saved-leftovers Root Cause A + B positive/negative checks, strict ordinary-checkout invariant, atomic delete cleanup, and parity_campaign.bat checks passed');
} finally {
  removeTestDir(fixture);
}
