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

function runAsync(exe, args, env, cwd = fixture) {
  return new Promise((resolve, reject) => {
    const child = spawn(exe, args, { env, cwd, windowsHide: true });
    let stdout = '';
    let stderr = '';
    const timer = setTimeout(() => {
      try { child.kill(); } catch {}
      reject(new Error(`${exe} ${args.join(' ')} timed out`));
    }, 120000);
    child.stdout.on('data', chunk => { stdout += chunk.toString('utf8'); });
    child.stderr.on('data', chunk => { stderr += chunk.toString('utf8'); });
    child.on('error', err => { clearTimeout(timer); reject(err); });
    child.on('close', code => {
      clearTimeout(timer);
      if (code !== 0) reject(new Error(`${exe} ${args.join(' ')} failed (${code}):\n${stdout}\n${stderr}`));
      else resolve(stdout);
    });
  });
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
    '  if ($env:FAKE_GH_TOCTOU_FILE -and $env:FAKE_GH_TOCTOU_COUNT) {',
    '    $c = 0',
    '    if ([IO.File]::Exists($env:FAKE_GH_TOCTOU_COUNT)) { $c = [int]([IO.File]::ReadAllText($env:FAKE_GH_TOCTOU_COUNT).Trim()) }',
    '    $c++',
    '    [IO.File]::WriteAllText($env:FAKE_GH_TOCTOU_COUNT, [string]$c)',
    '    if ($c -eq 2) { [IO.File]::AppendAllText($env:FAKE_GH_TOCTOU_FILE, "late edit during final github lookup`n") }',
    '  }',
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
  put(path.join(work, 'godot/.gitignore'), '.godot/\ngen/\n*.import\n!assets/luts/*.png.import\n*.uid\nassets/ships/*/\n');
  put(path.join(work, 'godot/rules/tiny_edit.gd'), 'extends RefCounted\nconst V := 1\n');
  put(path.join(work, 'godot/assets/luts/newlut.png'), Buffer.from('FAKE_LUT_PNG_BYTES'));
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
  attemptPathOverride = null,
  ownerAttemptOverride = null,
  holdAttemptOverride = null,
  attemptLeaf = 'out_20261215_100000_1',
  ageDate,
  writeSha256 = true,
  sha256Override = null,
  tamperLastUse = false,
  ownerOnlyIssue = null,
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
  } else if (ownerOnlyIssue !== null) {
    const ownerAttempt = path.join(fx.pc, `opus${ownerOnlyIssue}x`, attemptLeaf);
    fs.mkdirSync(ownerAttempt, { recursive: true });
    const ownerPath = put(path.join(archive, 'owner.txt'),
      `attempt ${ownerAttempt}\ntoken ${'a'.repeat(32)}\nreleased 2026-12-15T11:00:00Z\n`);
    const holdPath = put(path.join(archive, 'hold.txt'), 'released fixture without last use\n');
    put(path.join(archive, 'released_hold.txt'), fs.readFileSync(holdPath));
    hashes['hold.txt'] = sha256File(holdPath);
    hashes['owner.txt'] = sha256File(ownerPath);
    if (writeSha256) put(path.join(archive, 'sha256.json'), JSON.stringify(sha256Override || hashes));
  } else if (issueNum !== null || attemptPathOverride !== null) {
    const attemptDir = attemptPathOverride || path.join(fx.pc, `job${issueNum}_look`, attemptLeaf);
    fs.mkdirSync(attemptDir, { recursive: true });
    const lastUsePath = put(path.join(archive, 'last_use.txt'),
      `attempt ${attemptDir}\nname new\npin ${checkoutSha}\nat 2026-12-15T10:00:00Z\n`);
    const ownerAttempt = ownerAttemptOverride || attemptDir;
    fs.mkdirSync(ownerAttempt, { recursive: true });
    const ownerPath = put(path.join(archive, 'owner.txt'),
      `attempt ${ownerAttempt}\ntoken ${'a'.repeat(32)}\nreleased 2026-12-15T11:00:00Z\n`);
    const holdAttempt = holdAttemptOverride || attemptDir;
    const holdPath = put(path.join(archive, 'hold.txt'),
      `the last job's leftovers could not be saved\nlast use: ${holdAttempt} new\nWrite ledger hold.\nThe Board removes this file once it has looked.\n`);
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
      put(path.join(archive, 'sha256.json'), JSON.stringify(sha256Override !== null ? sha256Override : hashes));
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

(async () => {
try {
  const nowIso = '2026-12-18T12:00:00Z';
  const nowMs = Date.parse(nowIso);
  const old60h = new Date(nowMs - 60 * 3600e3);
  const exact48h = new Date(nowMs - 48 * 3600e3);
  const recent36h = new Date(nowMs - 36 * 3600e3);
  const testCap = String(64 * 1024); // 64 KiB cap in fixture to prove >cap exclusion without 200 MiB temp files.

  // =========================================================================
  // 1. POSITIVE: >cap rebuildable .godot/ + SHA-256 verified build/godot copies
  //    inside a >48h closed-issue squash-merged quarantine release cleanly via
  //    janitor.ps1 while saving:
  //      - verified git bundle of ALL unconfirmed commits (including a separate
  //        local-wip branch commit, proven recoverable after quarantine deletion!),
  //      - tiny real tracked edit + untracked note + non-ignored (??) custom .import,
  //      - verified squash_merge_proof.json and delete_receipt.json.
  // =========================================================================
  {
    const fx = makeQuarantineFixture('pos-squash');
    const bigCtex = Buffer.alloc(96 * 1024, 0x11);
    const bigShip = Buffer.alloc(96 * 1024, 0x22);
    const bigGen = Buffer.alloc(96 * 1024, 0x33);

    // Seed live build/godot with exact copies of bigShip and bigGen.
    put(path.join(fx.pc, 'build/godot/assets/ships/V16_37/big_ship.glb'), bigShip);
    put(path.join(fx.pc, 'build/godot/gen/ships/big_gen.scn'), bigGen);

    let localWipSha = '';
    const id = 'a'.repeat(32);
    const seeded = seedQuarantineArchive(fx, {
      id,
      checkoutSha: fx.unconfirmedPrSha,
      issueNum: 40921,
      ageDate: old60h,
      setupRepo: qRepo => {
        // Add a separate local unconfirmed branch with unique work (must be recoverable from saved bundle!).
        runSync('git', ['-C', qRepo, 'checkout', '-qb', 'local-wip', fx.baseSha], fx.gEnv);
        put(path.join(qRepo, 'local_secret/work.txt'), 'unique branch work preserved in bundle\n');
        runSync('git', ['-C', qRepo, 'add', 'local_secret/work.txt'], fx.gEnv);
        runSync('git', ['-C', qRepo, 'commit', '-qm', 'separate unconfirmed local commit'], fx.gEnv);
        localWipSha = runSync('git', ['-C', qRepo, 'rev-parse', 'HEAD'], fx.gEnv).trim();
        runSync('git', ['-C', qRepo, 'checkout', '-q', '--detach', fx.unconfirmedPrSha], fx.gEnv);

        // >cap rebuildable .godot/ import cache
        put(path.join(qRepo, 'godot/.godot/imported/big_hull-1234.ctex'), bigCtex);
        put(path.join(qRepo, 'godot/.godot/uid_cache.bin'), Buffer.alloc(1024, 0x12));
        // >cap byte-verified copies of live build/godot ship & gen files + git-ignored (!!) sidecar
        put(path.join(qRepo, 'godot/assets/ships/V16_37/big_ship.glb'), bigShip);
        put(path.join(qRepo, 'godot/assets/ships/V16_37/big_ship.glb.import'), '[remap]\nimporter="scene"\n');
        put(path.join(qRepo, 'godot/gen/ships/big_gen.scn'), bigGen);
        // Untracked non-ignored (??) custom LUT .import file (un-ignored by !assets/luts/*.png.import) -> MUST BE SAVED!
        put(path.join(qRepo, 'godot/assets/luts/newlut.png.import'), '[remap]\nimporter="texture"\ncustom_lut=true\n');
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
      PC_TEST_HELPER: '1',
      PC_TEST_HELPER_VT: fx.pc,
      PC_TEST_JANITOR_NOW: nowIso,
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

    // Live run saves tiny real patch + untracked files + verified unconfirmed_commits.bundle, and removes quarantine atomically.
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
    assert.equal(fs.readFileSync(path.join(saved, 'files/godot/assets/luts/newlut.png.import'), 'utf8'), '[remap]\nimporter="texture"\ncustom_lut=true\n',
      'non-ignored (??) custom .import file MUST be saved, never excluded');
    assert.match(fs.readFileSync(path.join(saved, 'changes.patch'), 'utf8'), /const V := 3 # tiny real edit/);
    assert(!fs.existsSync(path.join(saved, 'files/godot/.godot/imported/big_hull-1234.ctex')), 'rebuildable .godot file excluded from salvage');
    assert(!fs.existsSync(path.join(saved, 'files/godot/assets/ships/V16_37/big_ship.glb')), 'live build/godot ship copy excluded from salvage');
    assert(!fs.existsSync(path.join(saved, 'files/godot/assets/ships/V16_37/big_ship.glb.import')), 'git-ignored (!!) proven ship .import sidecar excluded from salvage');
    assert(!fs.existsSync(path.join(saved, 'files/godot/gen/ships/big_gen.scn')), 'live build/godot gen copy excluded from salvage');

    const proofDoc = JSON.parse(fs.readFileSync(path.join(saved, 'quarantine/squash_merge_proof.json'), 'utf8'));
    assert.equal(proofDoc.issue, 40921);
    assert.equal(proofDoc.merged_pr, 40999);
    assert.equal(proofDoc.head, fx.unconfirmedPrSha);
    assert(proofDoc.unconfirmed_commits.includes(fx.unconfirmedPrSha));
    assert(proofDoc.unconfirmed_commits.includes(localWipSha), 'separate unconfirmed local branch commit recorded in proof');
    assert.equal(proofDoc.bundle_file, 'unconfirmed_commits.bundle');
    const bundlePath = path.join(saved, 'quarantine', proofDoc.bundle_file);
    assert(fs.existsSync(bundlePath), 'unconfirmed_commits.bundle saved outside quarantine');
    assert.equal(sha256File(bundlePath), proofDoc.bundle_sha256, 'bundle SHA-256 matches proof record');
    assert.equal(fs.statSync(bundlePath).size, proofDoc.bundle_bytes, 'bundle byte size matches proof record');

    // Recover BOTH unconfirmed commits from saved bundle + mirror alone (original_repo is already deleted!).
    const recoverGit = path.join(fixture, 'pos-recover.git');
    runSync('git', ['init', '-q', '--bare', recoverGit], fx.gEnv);
    put(path.join(recoverGit, 'objects/info/alternates'), path.join(fx.mirror, 'objects').replace(/\\/g, '/') + '\n');
    runSync('git', ['-C', recoverGit, 'bundle', 'verify', bundlePath], fx.gEnv);
    runSync('git', ['-C', recoverGit, 'bundle', 'unbundle', bundlePath], fx.gEnv);
    runSync('git', ['-C', recoverGit, 'update-ref', `refs/recovered/${localWipSha}`, localWipSha], fx.gEnv);
    runSync('git', ['-C', recoverGit, 'update-ref', `refs/recovered/${fx.unconfirmedPrSha}`, fx.unconfirmedPrSha], fx.gEnv);
    runSync('git', ['-C', recoverGit, 'fsck', '--connectivity-only', '--no-reflogs'], fx.gEnv);
    assert.equal(
      runSync('git', ['-C', recoverGit, 'show', `${localWipSha}:local_secret/work.txt`], fx.gEnv),
      'unique branch work preserved in bundle\n',
      'exact commit tree of separate unconfirmed local branch must be 100% recoverable from saved bundle'
    );
    assert.match(
      runSync('git', ['-C', recoverGit, 'show', `${fx.unconfirmedPrSha}:godot/rules/tiny_edit.gd`], fx.gEnv),
      /const V := 2/
    );

    const delReceipt = JSON.parse(fs.readFileSync(path.join(saved, 'quarantine/delete_receipt.json'), 'utf8'));
    assert.equal(delReceipt.schema, 'voidsworn-quarantine-delete-receipt-v1');
    assert.equal(delReceipt.issue, 40921);
    assert.equal(delReceipt.issue_state, 'closed');
    assert.equal(delReceipt.bundle_sha256, proofDoc.bundle_sha256);

    // 1b. Valid Board attempt path regex preserves $Matches (board/issue-40921 AND board_b/issue-40921/out_* -> #40921, NOT #0!).
    for (const [hex, relAttempt] of [
      ['1', path.join(fx.pc, 'board', 'issue-40921')],
      ['2', path.join(fx.pc, 'board_b', 'issue-40921', 'out_20261215_100000_1')],
    ]) {
      const boardId = hex.repeat(32);
      const qBoard = seedQuarantineArchive(fx, {
        id: boardId,
        checkoutSha: fx.unconfirmedPrSha,
        attemptPathOverride: relAttempt,
        ageDate: old60h,
      });
      const boardOut = runSync(shell, [
        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', HEAD, 'slotquarantinetrim', 'slot_gpu_1', boardId, 'live', nowIso,
      ], jEnv);
      assert.match(boardOut, /removed .*confirmed via closed issue #40921 merged PR #40999/, boardOut);
      assert(!fs.existsSync(qBoard.archive), 'valid board path regex must resolve #40921 without $Matches clobber');
    }

    // 1c. Self-contained bundle hardening: an unconfirmed commit stacked on an ephemeral non-main remote branch
    //     MUST exclude only main/tags so the bundle still verifies and recovers against a bare main-only clone
    //     even AFTER that ephemeral non-main remote branch is deleted!
    runSync('git', ['-C', fx.work, 'checkout', '-qb', 'ephemeral-base', fx.mainSha], fx.gEnv);
    put(path.join(fx.work, 'ephemeral/base.txt'), 'ephemeral non-main parent commit\n');
    runSync('git', ['-C', fx.work, 'add', 'ephemeral/base.txt'], fx.gEnv);
    runSync('git', ['-C', fx.work, 'commit', '-qm', 'ephemeral base branch commit'], fx.gEnv);
    const ephemeralBaseSha = runSync('git', ['-C', fx.work, 'rev-parse', 'HEAD'], fx.gEnv).trim();
    runSync('git', ['-C', fx.work, 'push', '-q', fx.origin, 'ephemeral-base:refs/heads/ephemeral-base'], fx.gEnv);
    runSync('git', ['--git-dir', fx.mirror, 'fetch', '-q', fx.origin, 'refs/heads/ephemeral-base:refs/heads/ephemeral-base'], fx.gEnv);
    runSync('git', ['-C', fx.work, 'checkout', '-q', 'main'], fx.gEnv);

    let stackedSha = '';
    const savesBefore1c = new Set(fs.readdirSync(savesRoot));
    const stackedId = '3'.repeat(32);
    const qStacked = seedQuarantineArchive(fx, {
      id: stackedId,
      checkoutSha: fx.mainSha,
      issueNum: 40921,
      ageDate: old60h,
      setupRepo: qRepo => {
        runSync('git', ['-C', qRepo, 'checkout', '-q', '--detach', ephemeralBaseSha], fx.gEnv);
        put(path.join(qRepo, 'ephemeral/stacked.txt'), 'stacked commit above deleted non-main branch\n');
        runSync('git', ['-C', qRepo, 'add', 'ephemeral/stacked.txt'], fx.gEnv);
        runSync('git', ['-C', qRepo, 'commit', '-qm', 'unconfirmed stacked commit'], fx.gEnv);
        stackedSha = runSync('git', ['-C', qRepo, 'rev-parse', 'HEAD'], fx.gEnv).trim();
      },
    });
    const stackedOut = runSync(shell, [
      '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', HEAD, 'slotquarantinetrim', 'slot_gpu_1', stackedId, 'live', nowIso,
    ], jEnv);
    assert.match(stackedOut, /removed .*confirmed via closed issue #40921 merged PR #40999/, stackedOut);
    assert(!fs.existsSync(qStacked.archive), 'stacked unconfirmed quarantine must release cleanly');
    const newSave1c = fs.readdirSync(savesRoot).find(d => !savesBefore1c.has(d));
    assert(newSave1c, 'stacked unconfirmed quarantine must write a verified salvage folder');
    const stackedBundle = path.join(savesRoot, newSave1c, 'quarantine', 'unconfirmed_commits.bundle');
    assert(fs.existsSync(stackedBundle), 'stacked unconfirmed bundle must exist');

    // Delete ephemeral-base from origin and recover into a clean bare MAIN-ONLY clone (no ephemeralBaseSha!).
    runSync('git', ['--git-dir', fx.origin, 'branch', '-D', 'ephemeral-base'], fx.gEnv);
    const mainOnlyBare = path.join(fixture, 'pos-main-only-recover.git');
    runSync('git', ['clone', '-q', '--no-local', '--bare', '--branch', 'main', '--single-branch', fx.origin, mainOnlyBare], fx.gEnv);
    assert.notEqual(
      spawnSync('git', ['--git-dir', mainOnlyBare, 'cat-file', '-e', ephemeralBaseSha], { env: fx.gEnv, windowsHide: true }).status,
      0,
      'main-only bare clone must not already contain deleted ephemeral-base commit'
    );
    runSync('git', ['-C', mainOnlyBare, 'bundle', 'verify', stackedBundle], fx.gEnv);
    runSync('git', ['-C', mainOnlyBare, 'bundle', 'unbundle', stackedBundle], fx.gEnv);
    runSync('git', ['-C', mainOnlyBare, 'update-ref', `refs/recovered/${stackedSha}`, stackedSha], fx.gEnv);
    runSync('git', ['-C', mainOnlyBare, 'fsck', '--connectivity-only', '--no-reflogs'], fx.gEnv);
    assert.equal(
      runSync('git', ['-C', mainOnlyBare, 'show', `${stackedSha}:ephemeral/stacked.txt`], fx.gEnv),
      'stacked commit above deleted non-main branch\n'
    );
    assert.equal(
      runSync('git', ['-C', mainOnlyBare, 'show', `${stackedSha}:ephemeral/base.txt`], fx.gEnv),
      'ephemeral non-main parent commit\n'
    );

    console.log('PASS #4092 positive: >cap rebuildable exclusions, non-ignored (??) .import saved, self-contained bundle recovers both separate branch and commit stacked on deleted non-main branch against main-only clone, Board path regex preserves $Matches');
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
    const runTrim = (id, mode = 'live', extra = {}, slot = 'slot_gpu_1') => runSync(shell, [
      '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', HEAD, 'slotquarantinetrim', slot, id, mode, nowIso,
    ], trimEnv(extra));
    const runTrimAsync = (slot, id, mode = 'live', extra = {}) => runAsync(shell, [
      '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', HEAD, 'slotquarantinetrim', slot, id, mode, nowIso,
    ], trimEnv(extra));

    // Seed independent negative cases across 4 warm slots (1 worker per slot -> zero lock contention, fast on Windows & Linux CI).
    const slotNames = ['slot_gpu_1', 'slot_gpu_2', 'slot_gpu_3', 'slot_gpu_4'];
    const slotQueues = new Map(slotNames.map(s => [s, []]));
    let rr = 0;
    const queueNeg = (label, seedOpts, runs) => {
      const slot = slotNames[rr++ % slotNames.length];
      const q = seedQuarantineArchive(fx, { slot, ...seedOpts });
      slotQueues.get(slot).push({ label, slot, id: seedOpts.id, archive: q.archive, runs });
      return q;
    };

    // 2a. Open issue quarantine (#3068) -> MUST KEEP!
    queueNeg('open-issue', { id: '1'.repeat(32), checkoutSha: fx.unconfirmedPrSha, issueNum: 3068, ageDate: old60h }, [
      { mode: 'live', rx: /kept quarantined slot.*issue #3068 is open/ },
    ]);

    // 2b. Closed issue with NO merged PR (#40922), unmerged PR (#40923), fork PR (#40924), running label (#40925) -> MUST KEEP!
    for (const [label, hex, num, rx] of [
      ['closed-no-pr', '2', 40922, /no merged PR referencing #40922/],
      ['closed-unmerged-pr', '3', 40923, /no merged PR referencing #40923/],
      ['closed-fork-pr', '4', 40924, /no merged PR referencing #40924/],
      ['closed-running-label', '5', 40925, /issue #40925 is running/],
    ]) {
      queueNeg(label, { id: hex.repeat(32), checkoutSha: fx.unconfirmedPrSha, issueNum: num, ageDate: old60h }, [
        { mode: 'live', rx },
      ]);
    }

    // 2c. Failed GitHub lookup (API error AND missing PC_TEST_GH) -> MUST KEEP!
    queueNeg('gh-fail', { id: '6'.repeat(32), checkoutSha: fx.unconfirmedPrSha, issueNum: 40921, ageDate: old60h }, [
      { mode: 'live', extra: { FAKE_GH_FAIL: '1' }, rx: /kept quarantined slot.*GitHub API GET issues\/40921 failed/ },
      { mode: 'live', extra: { PC_TEST_GH: '' }, rx: /kept quarantined slot.*PC_TEST_GH not set/ },
    ]);

    // 2d. Genuine >cap non-rebuildable art file -> MUST KEEP (in both dry and live)!
    queueNeg('big-art', {
      id: '7'.repeat(32),
      checkoutSha: fx.unconfirmedPrSha,
      issueNum: 40921,
      ageDate: old60h,
      setupRepo: qRepo => {
        put(path.join(qRepo, 'art/unique_hero.png'), Buffer.alloc(96 * 1024, 0x77));
      },
    }, [
      { mode: 'dry', rx: /kept quarantined slot.*more than the 65536 bytes the save may take/ },
      { mode: 'live', rx: /kept quarantined slot.*more than the 65536 bytes the save may take/ },
    ]);

    // 2e. Modified/untracked ship file differing from live build/godot (SHA-256 mismatch!) -> MUST KEEP when >cap!
    queueNeg('ship-mismatch', {
      id: '8'.repeat(32),
      checkoutSha: fx.unconfirmedPrSha,
      issueNum: 40921,
      ageDate: old60h,
      setupRepo: qRepo => {
        put(path.join(qRepo, 'godot/assets/ships/V16_37/mismatch_ship.glb'), bigMismatchBytes);
      },
    }, [
      { mode: 'live', rx: /kept quarantined slot.*more than the 65536 bytes the save may take/ },
    ]);

    // 2f. Modified tracked ship file differing from live build/godot (>cap diff) -> MUST KEEP in BOTH dry and live!
    queueNeg('tracked-diff-cap', {
      id: '9'.repeat(32),
      checkoutSha: fx.mainSha,
      issueNum: 40921,
      ageDate: old60h,
      setupRepo: qRepo => {
        const chunks = [];
        for (let i = 0; i < 1600; i++) chunks.push(crypto.createHash('sha512').update('block-' + i).digest());
        put(path.join(qRepo, 'godot/assets/ships/tracked_ship.glb'), Buffer.concat(chunks));
      },
    }, [
      { mode: 'dry', rx: /kept quarantined slot.*exceed the save limit/ },
      { mode: 'live', rx: /kept quarantined slot.*exceed the save limit/ },
    ]);

    // 2f-ii. Huge >cap unconfirmed commit bundle -> MUST KEEP in BOTH dry and live!
    queueNeg('big-bundle-cap', {
      id: '0'.repeat(30) + '10',
      checkoutSha: fx.unconfirmedPrSha,
      issueNum: 40921,
      ageDate: old60h,
      setupRepo: qRepo => {
        const chunks = [];
        for (let i = 0; i < 1600; i++) chunks.push(crypto.createHash('sha512').update('bundle-block-' + i).digest());
        runSync('git', ['-C', qRepo, 'checkout', '-qb', 'huge-local', fx.baseSha], fx.gEnv);
        put(path.join(qRepo, 'huge_local.bin'), Buffer.concat(chunks));
        runSync('git', ['-C', qRepo, 'add', 'huge_local.bin'], fx.gEnv);
        runSync('git', ['-C', qRepo, 'commit', '-qm', 'huge unconfirmed commit'], fx.gEnv);
        runSync('git', ['-C', qRepo, 'checkout', '-q', '--detach', fx.unconfirmedPrSha], fx.gEnv);
      },
    }, [
      { mode: 'dry', rx: /kept quarantined slot.*exceed the save limit/ },
      { mode: 'live', rx: /kept quarantined slot.*exceed the save limit/ },
    ]);

    // 2g. Quarantine <48h old (36h old) AND exact 48h boundary (age == 48h) -> MUST KEEP (strictly > 48h required)!
    queueNeg('young-36h', { id: 'b'.repeat(32), checkoutSha: fx.unconfirmedPrSha, issueNum: 40921, ageDate: recent36h }, [
      { mode: 'live', rx: /kept quarantined slot.*strictly older than 48 hours/ },
    ]);
    queueNeg('exact-48h', { id: '0'.repeat(30) + '48', checkoutSha: fx.unconfirmedPrSha, issueNum: 40921, ageDate: exact48h }, [
      { mode: 'live', rx: /kept quarantined slot.*strictly older than 48 hours/ },
    ]);

    // 2i. Reparse point / junction inside quarantine -> MUST KEEP and never touch target!
    const outsideTarget = path.join(fixture, 'outside-junction-target');
    const sentinel = put(path.join(outsideTarget, 'precious.txt'), 'never delete me\n');
    queueNeg('junction', {
      id: 'd'.repeat(32),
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
    }, [
      { mode: 'live', rx: /kept quarantined slot.*linked quarantine entry/ },
    ]);

    // 2j. Arbitrary text, owner.txt vs unparseable last_use.txt, conflicting leftovers metadata,
    //     empty/null/missing/bad sha256.json, published-commit open/running/unavailable issue checks, and local stash -> ALL MUST KEEP!
    queueNeg('arbitrary-text', { id: 'e'.repeat(32), checkoutSha: fx.unconfirmedPrSha, arbitraryTextOnly: true, ageDate: old60h }, [
      { mode: 'live', rx: /kept quarantined slot.*not confirmed on GitHub/ },
    ]);
    queueNeg('owner-poison', {
      id: '0'.repeat(30) + '11',
      checkoutSha: fx.unconfirmedPrSha,
      attemptPathOverride: path.join(fx.pc, 'neon3562death', 'out_1'),
      ownerAttemptOverride: path.join(fx.pc, 'opus40921x', 'out_1'),
      ageDate: old60h,
    }, [
      { mode: 'live', rx: /kept quarantined slot.*unparseable quarantine job metadata in last_use\.txt/ },
    ]);
    queueNeg('owner-only', { id: '0'.repeat(30) + '12', checkoutSha: fx.unconfirmedPrSha, ownerOnlyIssue: 40921, ageDate: old60h }, [
      { mode: 'live', rx: /kept quarantined slot.*without verifiable leftovers issue attribution/ },
    ]);
    // Blocker 2: Published checkout with valid sha256.json and ONLY owner.txt + GitHub failure -> MUST KEEP (never null issue/state receipt)!
    queueNeg('pub-owner-only-gh-fail', { id: '0'.repeat(30) + '22', checkoutSha: fx.mainSha, ownerOnlyIssue: 40921, ageDate: old60h }, [
      { mode: 'live', extra: { FAKE_GH_FAIL: '1' }, rx: /kept quarantined slot.*without verifiable leftovers issue attribution/ },
    ]);
    // Blocker 1: Missing sha256.json manifest MUST fail closed on BOTH release paths (unconfirmed AND published)!
    queueNeg('missing-sha256-squash', { id: '0'.repeat(30) + '23', checkoutSha: fx.unconfirmedPrSha, issueNum: 40921, writeSha256: false, ageDate: old60h }, [
      { mode: 'live', rx: /kept quarantined slot.*sha256\.json is missing/ },
    ]);
    queueNeg('missing-sha256-pub', { id: '0'.repeat(30) + '24', checkoutSha: fx.mainSha, issueNum: 40921, writeSha256: false, ageDate: old60h }, [
      { mode: 'live', rx: /kept quarantined slot.*sha256\.json is missing/ },
    ]);
    // Blocker 4: Top-level quarantine-root evidence/log file exceeding cap (80 KiB vs 64 KiB) AND combined root+work > cap -> MUST KEEP in BOTH dry and live!
    queueNeg('root-evidence-over-cap', {
      id: '0'.repeat(30) + '25',
      checkoutSha: fx.unconfirmedPrSha,
      issueNum: 40921,
      ageDate: old60h,
      setupRepo: (_qRepo, archive) => {
        put(path.join(archive, 'big_root.log'), Buffer.alloc(80 * 1024, 0x39));
      },
    }, [
      { mode: 'dry', rx: /kept quarantined slot.*more than the 65536 bytes the save may take/ },
      { mode: 'live', rx: /kept quarantined slot.*more than the 65536 bytes the save may take/ },
    ]);
    queueNeg('root-plus-new-over-cap', {
      id: '0'.repeat(30) + '26',
      checkoutSha: fx.unconfirmedPrSha,
      issueNum: 40921,
      ageDate: old60h,
      setupRepo: (qRepo, archive) => {
        put(path.join(archive, 'root_half.log'), Buffer.alloc(40 * 1024, 0x38));
        put(path.join(qRepo, 'notes/new_half.bin'), Buffer.alloc(32 * 1024, 0x37));
      },
    }, [
      { mode: 'dry', rx: /kept quarantined slot.*more than the 65536 bytes the save may take/ },
      { mode: 'live', rx: /kept quarantined slot.*more than the 65536 bytes the save may take/ },
    ]);
    queueNeg('conflict-leftovers', {
      id: 'f'.repeat(32),
      checkoutSha: fx.unconfirmedPrSha,
      issueNum: 40921,
      publicationRef: 'refs/heads/codex/issue-40922',
      ageDate: old60h,
    }, [
      { mode: 'live', rx: /kept quarantined slot.*conflicting issues/ },
    ]);
    queueNeg('tamper-sha256', { id: '0'.repeat(31) + '1', checkoutSha: fx.unconfirmedPrSha, issueNum: 40921, tamperLastUse: true, ageDate: old60h }, [
      { mode: 'live', rx: /kept quarantined slot.*hash mismatch/ },
    ]);
    queueNeg('sha256-empty', { id: '0'.repeat(30) + '13', checkoutSha: fx.unconfirmedPrSha, issueNum: 40921, sha256Override: {}, ageDate: old60h }, [
      { mode: 'live', rx: /kept quarantined slot.*sha256\.json is empty/ },
    ]);
    queueNeg('sha256-null', {
      id: '0'.repeat(30) + '14',
      checkoutSha: fx.unconfirmedPrSha,
      issueNum: 40921,
      sha256Override: { 'last_use.txt': null, 'hold.txt': 'a'.repeat(64) },
      ageDate: old60h,
    }, [
      { mode: 'live', rx: /kept quarantined slot.*invalid null sha256\.json digest/ },
    ]);
    queueNeg('sha256-bad-hex', {
      id: '0'.repeat(30) + '15',
      checkoutSha: fx.unconfirmedPrSha,
      issueNum: 40921,
      sha256Override: { 'last_use.txt': 'not-a-valid-hex-hash' },
      ageDate: old60h,
    }, [
      { mode: 'live', rx: /kept quarantined slot.*invalid sha256\.json hash/ },
    ]);
    // sha256.json with valid hold.txt + owner.txt hashes but MISSING entry for existing last_use.txt -> MUST KEEP!
    queueNeg('sha256-missing-entry', {
      id: '0'.repeat(30) + '21',
      checkoutSha: fx.unconfirmedPrSha,
      issueNum: 40921,
      ageDate: old60h,
      setupRepo: (_qRepo, archive) => {
        const cur = JSON.parse(fs.readFileSync(path.join(archive, 'sha256.json'), 'utf8'));
        delete cur['last_use.txt'];
        put(path.join(archive, 'sha256.json'), JSON.stringify(cur));
      },
    }, [
      { mode: 'live', rx: /kept quarantined slot.*missing entry for last_use\.txt/ },
    ]);
    // Published-commit quarantines carrying verified issue metadata MUST enforce open/running/unavailable checks!
    queueNeg('pub-open', { id: '0'.repeat(30) + '16', checkoutSha: fx.mainSha, issueNum: 3068, ageDate: old60h }, [
      { mode: 'live', rx: /kept quarantined slot.*issue #3068 is open/ },
    ]);
    queueNeg('pub-running', { id: '0'.repeat(30) + '17', checkoutSha: fx.mainSha, issueNum: 40925, ageDate: old60h }, [
      { mode: 'live', rx: /kept quarantined slot.*issue #40925 is running/ },
    ]);
    queueNeg('pub-gh-fail', { id: '0'.repeat(30) + '18', checkoutSha: fx.mainSha, issueNum: 40921, ageDate: old60h }, [
      { mode: 'live', extra: { FAKE_GH_FAIL: '1' }, rx: /kept quarantined slot.*GitHub API GET issues\/40921 failed/ },
    ]);
    queueNeg('local-stash', {
      id: '0'.repeat(31) + '2',
      checkoutSha: fx.unconfirmedPrSha,
      issueNum: 40921,
      ageDate: old60h,
      setupRepo: qRepo => {
        put(path.join(qRepo, 'godot/rules/tiny_edit.gd'), 'extends RefCounted\nconst V := 99\n');
        runSync('git', ['-C', qRepo, 'stash', 'push', '-q', '-m', 'local stash'], fx.gEnv);
      },
    }, [
      { mode: 'live', rx: /kept quarantined slot.*local stash present/ },
    ]);

    await Promise.all(slotNames.map(async slot => {
      for (const item of slotQueues.get(slot)) {
        for (const r of item.runs) {
          const out = await runTrimAsync(slot, item.id, r.mode, r.extra || {});
          assert.match(out, r.rx, `${item.label} (${r.mode}): ${out}`);
          assert(fs.existsSync(item.archive), `${item.label} (${r.mode}) must stay`);
        }
      }
    }));
    assert.equal(fs.readFileSync(sentinel, 'utf8'), 'never delete me\n', 'junction target must remain untouched');

    // 2h. Active .slot-lease held on slot -> MUST KEEP!
    const idLease = 'c'.repeat(32);
    const qLease = seedQuarantineArchive(fx, { id: idLease, checkoutSha: fx.unconfirmedPrSha, issueNum: 40921, ageDate: old60h });
    withHeldLock(path.join(qLease.slotDir, '.slot-lease'), () => {
      const leaseOut = runTrim(idLease, 'live');
      assert.match(leaseOut, /kept quarantined slot/, leaseOut);
      assert(fs.existsSync(qLease.archive), 'active .slot-lease must keep quarantine');
    });

    // Locked/unreadable live build/godot copy must fail closed (never swallow error) and KEEP quarantine!
    const idLockedLive = '0'.repeat(30) + '19';
    const liveLockedBytes = Buffer.alloc(1024, 0x44);
    const liveLockedPath = put(path.join(fx.pc, 'build/godot/assets/ships/V16_37/locked_ship.glb'), liveLockedBytes);
    const qLockedLive = seedQuarantineArchive(fx, {
      id: idLockedLive,
      checkoutSha: fx.unconfirmedPrSha,
      issueNum: 40921,
      ageDate: old60h,
      setupRepo: qRepo => {
        put(path.join(qRepo, 'godot/assets/ships/V16_37/locked_ship.glb'), liveLockedBytes);
      },
    });
    if (process.platform === 'win32') {
      withHeldLock(liveLockedPath, () => {
        const lockOut = runTrim(idLockedLive, 'live');
        assert.match(lockOut, /kept quarantined slot/, lockOut);
        assert(fs.existsSync(qLockedLive.archive), 'locked live build/godot file must fail closed and keep quarantine');
      });
    } else if (typeof process.getuid !== 'function' || process.getuid() !== 0) {
      fs.chmodSync(liveLockedPath, 0o000);
      try {
        const lockOut = runTrim(idLockedLive, 'live');
        assert.match(lockOut, /kept quarantined slot/, lockOut);
        assert(fs.existsSync(qLockedLive.archive), 'unreadable live build/godot file must fail closed and keep quarantine');
      } finally {
        fs.chmodSync(liveLockedPath, 0o644);
      }
    }

    // TOCTOU: late edit to original_repo during the final GitHub REST lookup MUST be caught and keep quarantine!
    const idToctou = '0'.repeat(30) + '20';
    const qToctou = seedQuarantineArchive(fx, {
      id: idToctou,
      checkoutSha: fx.unconfirmedPrSha,
      issueNum: 40921,
      ageDate: old60h,
      setupRepo: qRepo => {
        put(path.join(qRepo, 'notes/toctou_note.txt'), 'initial note\n');
      },
    });
    const toctouCountFile = path.join(temp, 'toctou-gh-count.txt');
    const toctouOut = runTrim(idToctou, 'live', {
      FAKE_GH_TOCTOU_FILE: path.join(qToctou.qRepo, 'notes/toctou_note.txt'),
      FAKE_GH_TOCTOU_COUNT: toctouCountFile,
    });
    assert.match(toctouOut, /kept quarantined slot.*(?:saved file does not match|checkout changed during save)/, toctouOut);
    assert(fs.existsSync(qToctou.archive), 'TOCTOU late edit during final GitHub lookup must keep quarantine');
    assert.match(fs.readFileSync(path.join(qToctou.qRepo, 'notes/toctou_note.txt'), 'utf8'), /late edit during final github lookup/);

    // 2k. Interrupted .deleting-<32hex> sweep safety in slotleftovertrim:
    //     - Unverified .deleting-* (no matching delete_receipt.json) -> MUST KEEP!
    //     - .deleting-* with open-issue receipt (#3068) -> MUST KEEP!
    //     - Receipt-verified .deleting-* (matching intact salvage + bundle + closed #40921) -> SWEPT CLEANLY!
    const unverifiedDel = path.join(fx.pc, 'slots/slot_gpu_1/saved-leftovers/.deleting-' + 'e'.repeat(32));
    put(path.join(unverifiedDel, 'unsaved.bin'), 'unsaved work');
    let trimLeftOut = runSync(shell, [
      '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', HEAD, 'slotleftovertrim', 'slot_gpu_1',
    ], trimEnv());
    assert.match(trimLeftOut, /kept interrupted saved-leftovers delete.*no verified quarantine delete receipt/, trimLeftOut);
    assert(fs.existsSync(unverifiedDel), 'unverified .deleting-* without salvage receipt MUST be kept');

    const openDelName = '.deleting-' + 'c'.repeat(32);
    const openDel = path.join(fx.pc, 'slots/slot_gpu_1/saved-leftovers', openDelName);
    put(path.join(openDel, 'partial.bin'), 'partial open');
    const openSaveDir = path.join(fx.pc, 'board/saved_slot_leftovers', 'd'.repeat(32));
    const openLeftPath = put(path.join(openSaveDir, 'leftovers.txt'), 'checkout x\nHEAD ' + fx.mainSha + '\n');
    put(path.join(openSaveDir, 'quarantine/released_hold.txt'), 'hold\n');
    put(path.join(openSaveDir, 'quarantine/delete_receipt.json'), JSON.stringify({
      schema: 'voidsworn-quarantine-delete-receipt-v1',
      slot: 'slot_gpu_1',
      archive_id: 'c'.repeat(32),
      deleting_name: openDelName,
      head: fx.mainSha,
      proof: 'github',
      issue: 3068,
      issue_state: 'closed',
      leftovers_sha256: sha256File(openLeftPath),
      index_patch_sha256: null,
      changes_patch_sha256: null,
      bundle_file: null,
      bundle_sha256: null,
      verified_at_utc: nowIso,
    }));
    trimLeftOut = runSync(shell, [
      '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', HEAD, 'slotleftovertrim', 'slot_gpu_1',
    ], trimEnv());
    assert.match(trimLeftOut, /kept interrupted saved-leftovers delete.*issue #3068 is open/, trimLeftOut);
    assert(fs.existsSync(openDel), '.deleting-* for open issue MUST be kept even with receipt');

    const verifiedDelName = '.deleting-' + 'a'.repeat(32);
    const verifiedDel = path.join(fx.pc, 'slots/slot_gpu_1/saved-leftovers', verifiedDelName);
    put(path.join(verifiedDel, 'partial.bin'), 'verified partial');
    const verSaveDir = path.join(fx.pc, 'board/saved_slot_leftovers', 'b'.repeat(32));
    const verCopyPath = put(path.join(verSaveDir, 'files/notes/ok.txt'), 'saved copy\n');
    const verLeftPath = put(path.join(verSaveDir, 'leftovers.txt'),
      `checkout x\nHEAD ${fx.unconfirmedPrSha}\ncopied ${sha256File(verCopyPath)} ${fs.statSync(verCopyPath).size} notes/ok.txt\n`);
    put(path.join(verSaveDir, 'quarantine/released_hold.txt'), 'hold\n');
    const verBundlePath = put(path.join(verSaveDir, 'quarantine/unconfirmed_commits.bundle'), 'verified bundle bytes');
    const verBundleSha = sha256File(verBundlePath);
    put(path.join(verSaveDir, 'quarantine/squash_merge_proof.json'), JSON.stringify({
      schema: 'voidsworn-quarantine-squash-proof-v1',
      issue: 40921,
      merged_pr: 40999,
      merged_at: '2026-12-15T12:00:00Z',
      head: fx.unconfirmedPrSha,
      unconfirmed_commits: [fx.unconfirmedPrSha],
      bundle_file: 'unconfirmed_commits.bundle',
      bundle_bytes: fs.statSync(verBundlePath).size,
      bundle_sha256: verBundleSha,
      verified_at_utc: nowIso,
    }));
    put(path.join(verSaveDir, 'quarantine/delete_receipt.json'), JSON.stringify({
      schema: 'voidsworn-quarantine-delete-receipt-v1',
      slot: 'slot_gpu_1',
      archive_id: 'a'.repeat(32),
      deleting_name: verifiedDelName,
      head: fx.unconfirmedPrSha,
      proof: 'closed_issue_squash_merge',
      issue: 40921,
      issue_state: 'closed',
      leftovers_sha256: sha256File(verLeftPath),
      index_patch_sha256: null,
      changes_patch_sha256: null,
      bundle_file: 'unconfirmed_commits.bundle',
      bundle_sha256: verBundleSha,
      verified_at_utc: nowIso,
    }));
    trimLeftOut = runSync(shell, [
      '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', HEAD, 'slotleftovertrim', 'slot_gpu_1',
    ], trimEnv());
    assert.match(trimLeftOut, /removed interrupted saved-leftovers delete/, trimLeftOut);
    assert(!fs.existsSync(verifiedDel), 'receipt-verified .deleting-* folder must be cleaned by slotleftovertrim');
    assert(fs.existsSync(unverifiedDel), 'unverified .deleting-* must remain untouched alongside verified sweep');

    console.log('PASS #4092 negative safety suite: open/running/unavailable issue (both paths), owner.txt poison, empty/null/bad sha256.json, locked live build copy, TOCTOU late edit, >cap patch & bundle (dry+live), exact 48h, unverified .deleting-*, active .slot-lease, junction, and local stash ALL KEPT');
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
      PC_TEST_HELPER: '1',
      PC_TEST_HELPER_VT: fx.pc,
      PC_TEST_JANITOR_NOW: nowIso,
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
})().catch(err => {
  console.error(err);
  process.exit(1);
});
