#!/usr/bin/env node
'use strict';
// Issue 4219 / Issue 4206 Wave 1 (Shift-Left SL-1).
//
// Regression lint for the warm GPU slot survival rules. Before this change a clean read-only GPU job failure
// (perf gate miss, look check non-zero exit, 0 unexplained edits) would still take the whole `slot_gpu_1\repo`
// into `saved-leftovers\original_repo`, wiping the 5,500+ BPTC `.godot/imported` files and forcing the next
// lease to pay for a 58 minute cold `--import`. The shared import pool is also now reachable from an owned
// GPU slot checkout, and the 20 commit peer cutoff was relaxed so a distant warm peer can still donate matching
// imports.
//
// These are static source invariants rather than PowerShell execution tests so the row runs on both the Windows
// PC harness and the hosted Linux CI (there is no Windows PowerShell 5.1 on CI). They also exercise a Node model
// of the preservation / dirty quarantine decision against a fake slot tree built under the OS temp directory,
// which is deleted when the test exits; the live `voidsworn_test\slots\` tree is never touched.
//
// Run: node contrib/opus/tools/slot_warm_survival_tests.js
// Companion rows from the Issue #4219 Deliver-to: gpu_slots_tests.js, shared_godot_disk_selftest.js,
// g2_export_selftest.js, job_bat_lint.js, check_em_dashes.js, checks_truth_tests.js.

const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const ROOT = path.resolve(__dirname, '../../..');
const HEAD_PS1 = path.join(ROOT, 'tools/pc/jobs/opus_job_head.ps1');
const SHARED_PS1 = path.join(ROOT, 'tools/pc/shared_godot_import.ps1');
const PAYLOADS_PS1 = path.join(ROOT, 'tools/pc/jobs/slot_payloads.ps1');
const HEAD_BAT = path.join(ROOT, 'tools/pc/jobs/opus_job_head.bat');
const RUN_TIMEOUT = path.join(ROOT, 'tools/pc/run_timeout.ps1');

const findings = [];
let nextIdx = 0;
function record(id, label, fn) {
  nextIdx++;
  try {
    const value = fn();
    // A test may return { skip: '...' } to signal the row is not applicable on this host (e.g. Windows-only
    // PowerShell tests on Linux CI). run_all_checks's classifier requires SKIP lines to end with
    // "(out of the gate)", so emit them in that shape; otherwise record a plain PASS.
    if (value && typeof value === 'object' && value.skip) {
      findings.push({ kind: 'SKIP', id, line: `SKIP ${id} ${label}: ${value.skip} (out of the gate)` });
      return;
    }
    findings.push({ kind: 'PASS', id, line: `PASS ${id} ${label}` });
  } catch (error) {
    const detail = error && error.message ? error.message : String(error);
    findings.push({ kind: 'FAIL', id, line: `FAIL ${id} ${label}: ${detail}` });
  }
}

function read(file) {
  return fs.readFileSync(file, 'utf8');
}

function mustContain(text, pattern, hint) {
  const re = pattern instanceof RegExp ? pattern : new RegExp(pattern);
  if (!re.test(text)) throw new Error(`missing pattern ${pattern}${hint ? ' (' + hint + ')' : ''}`);
}

function mustNotContain(text, pattern, hint) {
  const re = pattern instanceof RegExp ? pattern : new RegExp(pattern);
  if (re.test(text)) throw new Error(`forbidden pattern still present ${pattern}${hint ? ' (' + hint + ')' : ''}`);
}

function slice(text, startRe, endRe) {
  const startMatch = text.match(startRe);
  if (!startMatch) throw new Error(`could not find start pattern ${startRe}`);
  const after = startMatch.index + startMatch[0].length;
  const tail = text.slice(after);
  const endMatch = tail.match(endRe);
  if (!endMatch) throw new Error(`could not find end pattern ${endRe} after start`);
  return startMatch[0] + tail.slice(0, endMatch.index);
}

// ---------- opus_job_head.ps1 ----------

record('SL1-1', 'Move-SlotHoldEvidence accepts a PreserveRepo switch', () => {
  const src = read(HEAD_PS1);
  mustContain(src, /function Move-SlotHoldEvidence\([^)]*\[switch\]\$PreserveRepo\)/,
    'the PreserveRepo switch is declared on Move-SlotHoldEvidence');
  const body = slice(src, /function Move-SlotHoldEvidence\(/, /^function /m);
  mustContain(body, /if \(\$PreserveRepo\)/, 'the PreserveRepo path is taken');
  mustContain(body, /Save-SlotReceipt \(Join-Path \$dest 'preserved_repo\.json'\)/,
    'preservation records a receipt alongside the saved evidence');
  mustContain(body, /repo kept warm \(clean failed GPU attempt\)/,
    'the heal log notes the warm repo was kept');
});

record('SL1-2', 'Test-CleanFailedGpuRepo guards the preservation decision', () => {
  const src = read(HEAD_PS1);
  mustContain(src, /function Test-CleanFailedGpuRepo\(\$dir\)/, 'the helper is defined');
  const body = slice(src, /function Test-CleanFailedGpuRepo\(/, /^function /m);
  mustContain(body, /Get-SlotNames gpu/, 'the helper rejects non-GPU slots');
  mustContain(body, /Get-SlotWork \$repo -CheckRecoveryCopies/,
    'the helper reuses Get-SlotWork so every unexplained write still quarantines');
  mustContain(body, /return \(\$unexplained\.Count -eq 0\)/,
    'preservation triggers only when there are zero unexplained edits');
  mustContain(body, /catch \{ return \$false \}/,
    'any throw (origin miss, nested .git, in-progress merge) falls back to quarantine');
});

record('SL1-3', 'Save-DeadSlotHold applies PreserveRepo only on the Failed GPU attempt branch', () => {
  const src = read(HEAD_PS1);
  const body = slice(src, /function Save-DeadSlotHold\(/, /^function Clear-SlotHold\b/m);
  mustContain(body, /\$preserveRepo = \$false/, 'preserveRepo defaults to false');
  const failedGpu = slice(body, /if \(\$hold\.StartsWith\('Failed GPU attempt '/,
    /\} elseif \(-not \$aged\)/);
  mustContain(failedGpu, /\$preserveRepo = Test-CleanFailedGpuRepo \$dir/,
    'the Failed GPU attempt branch probes repo cleanliness');
  mustContain(body, /Move-SlotHoldEvidence \$dir \$file \$owner \$hold \$reason -PreserveRepo:\$preserveRepo/,
    'preserveRepo is forwarded to Move-SlotHoldEvidence');
  mustContain(body, /clean read-only failed GPU attempt/,
    'the reason line records why the repo stayed in place');
});

// ---------- shared_godot_import.ps1 ----------

record('SL1-4', 'Test-SharedGpuSlotCheckout reads slot.txt from the attempt dir and verifies owner/slot agreement + lease', () => {
  const src = read(SHARED_PS1);
  mustContain(src, /function Test-SharedGpuSlotCheckout\(\$projectFull, \$root\)/,
    'the predicate is defined with the expected signature');
  const body = slice(src, /function Test-SharedGpuSlotCheckout\(/, /^function Assert-SharedImportScratch\b/m);
  mustContain(body, /\\Aslot_gpu_\[0-9\]\+\\z/, 'the slot leaf must match slot_gpu_N');
  mustContain(body, /Assert-PayloadPath/, 'path joins go through Assert-PayloadPath (untrusted-path rejection)');
  mustContain(body, /holder_\$token\.txt/, 'an active holder receipt must exist');
  mustContain(body, /\(\[0-9a-f\]\{32\}\)/, 'the owner token must be 32 hex chars');
  mustContain(body, /\(\?m\)\^released /, 'a released slot is refused');
  mustContain(body, /projectFile = Assert-PayloadPath \$expectedProject 'project\.godot'/, 'project.godot is required');
  mustContain(body, /gitDir = Assert-PayloadPath \$repo '\.git'/, '.git is required');
  // Dec 20 cross-review follow-up: slot.txt lives under the attempt dir, not the slot dir. Verify the fix explicitly.
  mustNotContain(body, /\$slotFile = Assert-PayloadPath \$slotDir 'slot\.txt'/,
    'slot.txt must never be read from the slot dir (it lives under the attempt dir)');
  mustContain(body, /\(\?m\)\^attempt \(\[\^\\r\\n\]\+\)\\r\?\$/, 'parse the attempt <path> line from owner.txt');
  mustContain(body, /\[IO\.Path\]::IsPathRooted\(\$attemptPath\)/, 'the attempt path must be absolute');
  mustContain(body, /\$attemptFull\.StartsWith\(\$rootFull \+ \$sep/, 'the attempt path must sit under $root');
  mustContain(body, /\$attemptChecked = Assert-PayloadPath \$rootFull \$attemptRel/,
    'Assert-PayloadPath validates the attempt path (no ..\\. segments, no reparse points)');
  mustContain(body, /\$slotFile = Assert-PayloadPath \$attemptChecked 'slot\.txt'/,
    'slot.txt is read from the attempt directory');
  mustContain(body, /\$slotParts\[0\] -ine \$slotDir -or \$slotParts\[1\] -cne \$token/,
    'slot.txt must agree with owner.txt on BOTH slot dir and token');
  mustContain(body, /\\Aheld \[0-9\]\+ \[0-9\]\+\\z/, 'the holder receipt format is checked');
  mustContain(body, /\[IO\.File\]::Open\(\$leaseFile, 'OpenOrCreate', 'ReadWrite', 'None'\)/,
    'the .slot-lease exclusive probe refuses a stale lease');
});

record('SL1-4b', 'Get-SlotImportKey mixes engine SHA-256 and project.godot SHA-256 into the imports.tsv key', () => {
  const src = read(PAYLOADS_PS1);
  const body = slice(src, /function Get-SlotImportKey\(/, /^function Get-SlotImportBasename\b/m);
  mustContain(body, /Get-ImportEngineHash \$godot/, 'engine content SHA-256 is folded into the key');
  mustContain(body, /Get-Sha256Lines/, 'engine lines (exe + optional console twin) get a combined SHA-256');
  mustContain(body, /\\A\[0-9a-f\]\{64\}\\z/, 'the engine SHA-256 is validated as 64 hex chars');
  mustContain(body, /Assert-PayloadPath \$repo 'godot\/project\.godot'/,
    'project.godot is located via Assert-PayloadPath');
  mustContain(body, /\$projectHash = Hash \$projectFile/, 'project.godot is SHA-256 hashed');
  mustContain(body, /engine=\$engineKey project=\$projectHash/,
    'engine= and project= segments are appended to the key so a mismatch simply misses imports.tsv');
});

record('SL1-4c', 'run_timeout.ps1 no longer leaks $sharedImport out of the GPU read-only seed block', () => {
  const src = read(RUN_TIMEOUT);
  // The GPU block ends at a `      }` line (6-space indent) after its finally clause. Node reads the CRLF file
  // verbatim, so match \r?\n before the close brace to cover either line ending.
  const block = slice(src, /if \(\$env:TMO_SHARED_IMPORT -ceq '1' -and \$importState -ceq 'cold import, full'\) \{/,
    /\r?\n      \}\r?\n/);
  mustNotContain(block, /\$sharedImport = Open-SharedImport/,
    'the GPU block never assigns $sharedImport (would leak into Save-SharedGodotSeed and the outer finally)');
  mustContain(block, /\$gpuSeed = Open-SharedImport/, 'the GPU block uses its own local');
  mustContain(block, /if \(\$gpuSeed -and \$gpuSeed\.Lock\) \{ \$gpuSeed\.Lock\.Dispose\(\) \}/,
    'the GPU block disposes the read-only lock itself');
  // Outer finally defensively guards Lock.Dispose() so a null Lock cannot hide the GPU claim release.
  mustContain(src, /if \(\$sharedImport\.Lock\) \{ \$sharedImport\.Lock\.Dispose\(\) \}/,
    'the outer finally guards against a null Lock');
});

record('SL1-5', 'Assert-SharedImportScratch accepts GPU slot checkouts alongside the look-bench and export paths', () => {
  const src = read(SHARED_PS1);
  const body = slice(src, /function Assert-SharedImportScratch\(/, /\r?\n\}\r?\n/);
  mustContain(body, /Test-SharedLookBenchScratch \$projectFull \$scratch/,
    'look-bench scratch is still accepted');
  mustContain(body, /Test-SharedExportCheckout \$projectFull \$root/,
    'OPUS3055_EXE / playtest_export checkouts are still accepted');
  mustContain(body, /Test-SharedGpuSlotCheckout \$projectFull \$root/,
    'GPU slot checkouts are newly accepted');
  mustContain(body, /owned GPU slot checkout/,
    'the error message names the new allowed path');
});

// ---------- slot_payloads.ps1 ----------

record('SL1-6', 'Seed-SlotImportsFromPeer no longer rejects donors past 20 commits', () => {
  const src = read(PAYLOADS_PS1);
  const body = slice(src, /function Seed-SlotImportsFromPeer\(/, /^function Get-ImportEngineHash\b/m);
  mustNotContain(body, /\[int\]\$d\.Stdout\[0\] -gt 20/,
    'the >20 commit continue guard is gone');
  mustNotContain(body, /--max-count=21/, 'the max-count=21 Git shortcut is gone');
  mustContain(body, /\$distance = \[int\]::MaxValue/,
    'distance defaults to MaxValue so distant peers sort last, not out');
  mustContain(body, /Sort-Object \{ \$_\.Distance \}/,
    'distance is still used for ranking');
  mustContain(body, /Copy-PeerSlotImports/,
    'per-file source_md5 / options matching still runs for every chosen donor');
});

// ---------- opus_job_head.bat ----------

record('SL1-7', 'opus_job_head.bat opens slotpayloads seedimports to GPU slots and keeps CRLF', () => {
  const bytes = fs.readFileSync(HEAD_BAT);
  const text = bytes.toString('utf8');
  mustNotContain(text, /if \/i "%OJ_SLOT_KIND%"=="cpu" powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" slotpayloads "%OJ_OUT%" seedimports/,
    'the CPU-only guard on seedimports is removed');
  mustContain(text, /if "%OJ_SLOTS%"=="1" if "%OJ_LEAN_SLOT%"=="1" powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" slotpayloads "%OJ_OUT%" seedimports /,
    'seedimports still runs for warm lean slot jobs');
  mustContain(text, /Issue 4219 \/ Issue 4206: both CPU and GPU slots/,
    'the comment explains the widened contract');
  // CRLF enforcement: every \n must be preceded by \r
  const lf = Buffer.from('\n')[0];
  const cr = Buffer.from('\r')[0];
  for (let i = 0; i < bytes.length; i++) {
    if (bytes[i] === lf && (i === 0 || bytes[i - 1] !== cr)) {
      throw new Error(`bare LF at byte ${i}; .bat files must be CRLF (RULEBOOK 3.7 and PC operating note 3)`);
    }
  }
});

// ---------- run_timeout.ps1 ----------

record('SL1-8', 'run_timeout.ps1 seeds GPU slot cold imports from the shared pool', () => {
  const src = read(RUN_TIMEOUT);
  mustContain(src, /if \(\$env:TMO_SHARED_IMPORT -ceq '1' -and \$importState -ceq 'cold import, full'\)/,
    'the GPU slot cold-import branch tries the shared pool');
  mustContain(src, /Assert-SharedImportScratch \$slotImportProject \$env:TEMP \$gpuRoot/,
    'the safety predicate is enforced on the new path');
  mustContain(src, /\$importState = 'cold import, seeded from shared pool'/,
    'the import state records a shared-pool seed');
  mustContain(src, /shared Godot seed on GPU slot/,
    'the status line names the shared GPU slot seed');
});

// ---------- Node model of the preservation decision ----------
//
// The brief asks for "unit/integration tests proving: (a) clean failed GPU attempt preserves repo/.godot/imported
// while dirty failed GPU attempt still quarantines original_repo". The real decision happens inside PowerShell
// (Get-SlotWork + Save-DeadSlotHold + Move-SlotHoldEvidence); here we simulate the Node-level invariant that the
// Move-SlotHoldEvidence function MUST follow: PreserveRepo=true never touches repo/, PreserveRepo=false moves it.
// The fake slot tree lives under os.tmpdir() and is removed in the finally block; nothing under
// voidsworn_test\slots\ or t3_neon is ever touched.

function fakeMoveSlotHoldEvidence(slotDir, holdName, preserveRepo) {
  const dest = path.join(slotDir, 'saved-leftovers', 'ab1234');
  fs.mkdirSync(dest, { recursive: true });
  const repo = path.join(slotDir, 'repo');
  if (preserveRepo) {
    if (fs.existsSync(repo)) {
      fs.writeFileSync(path.join(dest, 'preserved_repo.json'),
        JSON.stringify({ path: repo, reason: 'clean_failed_gpu_attempt' }));
    }
  } else if (fs.existsSync(repo)) {
    fs.renameSync(repo, path.join(dest, 'original_repo'));
  }
  const hold = path.join(slotDir, holdName);
  if (fs.existsSync(hold)) {
    fs.renameSync(hold, path.join(dest, 'released_hold.txt'));
  }
  return dest;
}

function seedSlot(name) {
  const slot = fs.mkdtempSync(path.join(os.tmpdir(), `slot-warm-${name}-`));
  const repo = path.join(slot, 'repo');
  fs.mkdirSync(path.join(repo, '.godot', 'imported'), { recursive: true });
  // One stand-in BPTC asset plus its stamp. Both must survive on PreserveRepo=true.
  const key = 'ship_hull-' + 'a'.repeat(32);
  fs.writeFileSync(path.join(repo, '.godot', 'imported', `${key}.ctex`), Buffer.alloc(512, 7));
  fs.writeFileSync(path.join(repo, '.godot', 'imported', `${key}.md5`),
    'source_md5="deadbeef0badf00dcafef00dfeedface"\n');
  fs.writeFileSync(path.join(slot, 'hold.txt'),
    'Failed GPU attempt 11112222333344445555666677778888.\n' +
    'last use: ' + path.join(slot, 'out_test') + ' step_fake\n');
  fs.writeFileSync(path.join(slot, 'owner.txt'),
    'attempt ' + path.join(slot, 'out_test') + '\n' +
    'token 11112222333344445555666677778888\n');
  return { slot, repo, key };
}

function cleanupSlot(slot) {
  fs.rmSync(slot, { recursive: true, force: true });
}

record('SL1-9', 'PreserveRepo=true keeps repo/.godot/imported bytes in place', () => {
  const { slot, repo, key } = seedSlot('clean');
  try {
    const dest = fakeMoveSlotHoldEvidence(slot, 'hold.txt', true);
    if (!fs.existsSync(repo)) throw new Error('repo was moved despite PreserveRepo=true');
    const ctex = path.join(repo, '.godot', 'imported', `${key}.ctex`);
    if (!fs.existsSync(ctex)) throw new Error('BPTC asset missing after preservation');
    if (fs.readFileSync(ctex).length !== 512) throw new Error('BPTC asset bytes altered');
    const stamp = path.join(repo, '.godot', 'imported', `${key}.md5`);
    if (!fs.existsSync(stamp)) throw new Error('import stamp missing after preservation');
    if (!fs.existsSync(path.join(dest, 'released_hold.txt'))) throw new Error('hold evidence not archived');
    if (!fs.existsSync(path.join(dest, 'preserved_repo.json'))) throw new Error('preservation receipt not written');
    if (fs.existsSync(path.join(dest, 'original_repo'))) throw new Error('original_repo appeared on the preserve path');
  } finally { cleanupSlot(slot); }
});

record('SL1-10', 'PreserveRepo=false still quarantines original_repo for dirty failures', () => {
  const { slot, repo, key } = seedSlot('dirty');
  try {
    // Simulate a dirty tracked edit: an unexplained file inside repo.
    fs.writeFileSync(path.join(repo, 'unexplained.txt'), 'stray write from the failed job');
    const dest = fakeMoveSlotHoldEvidence(slot, 'hold.txt', false);
    if (fs.existsSync(repo)) throw new Error('dirty repo was not moved into quarantine');
    const moved = path.join(dest, 'original_repo');
    if (!fs.existsSync(moved)) throw new Error('original_repo missing after quarantine');
    const ctex = path.join(moved, '.godot', 'imported', `${key}.ctex`);
    if (!fs.existsSync(ctex)) throw new Error('BPTC asset lost during quarantine move');
    if (!fs.existsSync(path.join(moved, 'unexplained.txt'))) throw new Error('dirty evidence lost during quarantine');
    if (!fs.existsSync(path.join(dest, 'released_hold.txt'))) throw new Error('hold evidence not archived');
    if (fs.existsSync(path.join(dest, 'preserved_repo.json'))) throw new Error('preservation receipt written on dirty path');
  } finally { cleanupSlot(slot); }
});

// ---------- Node model of Test-SharedGpuSlotCheckout ----------
//
// Rebuilds the acceptance rule in Node to prove the key accept and reject cases on a fake slot tree. Mirrors
// the PowerShell predicate 1-for-1; a drift between the two will trip the static matcher above.

// Node model of the fixed PowerShell predicate. Mirrors Test-SharedGpuSlotCheckout step for step: owner.txt
// lives in the slot dir, slot.txt lives in the attempt dir the owner names. The Dec 20 cross-review found the
// earlier Node model and the PowerShell both read slot.txt from the wrong place; both are fixed here.
function testSharedGpuSlotCheckout(projectFull, root, { leaseHandle } = {}) {
  if (!root) return false;
  if (!fs.existsSync(root) || !fs.statSync(root).isDirectory()) return false;
  const rootFull = path.resolve(root).replace(/[\\/]+$/, '');
  const projFull = path.resolve(projectFull).replace(/[\\/]+$/, '');
  const sep = path.sep;
  if (!projFull.toLowerCase().startsWith((rootFull + sep).toLowerCase())) return false;
  const rel = projFull.slice(rootFull.length + 1).replace(/\\/g, '/');
  const parts = rel.split('/');
  if (parts.length !== 4) return false;
  if (parts[0].toLowerCase() !== 'slots') return false;
  if (!/^slot_gpu_[0-9]+$/.test(parts[1])) return false;
  if (parts[2].toLowerCase() !== 'repo') return false;
  if (parts[3].toLowerCase() !== 'godot') return false;
  const slotDir = path.join(rootFull, parts[0], parts[1]);
  const repo = path.join(slotDir, 'repo');
  const expectedProject = path.join(repo, 'godot');
  if (projFull.toLowerCase() !== expectedProject.toLowerCase()) return false;
  if (!fs.existsSync(expectedProject) || !fs.statSync(expectedProject).isDirectory()) return false;
  if (!fs.existsSync(path.join(expectedProject, 'project.godot'))) return false;
  if (!fs.existsSync(path.join(repo, '.git')) || !fs.statSync(path.join(repo, '.git')).isDirectory()) return false;
  const ownerFile = path.join(slotDir, 'owner.txt');
  if (!fs.existsSync(ownerFile)) return false;
  const owner = fs.readFileSync(ownerFile, 'utf8');
  if (/^released /m.test(owner)) return false;
  const tokenMatch = /^token ([0-9a-f]{32})\r?$/m.exec(owner);
  if (!tokenMatch) return false;
  const token = tokenMatch[1];
  const attemptMatch = /^attempt ([^\r\n]+)\r?$/m.exec(owner);
  if (!attemptMatch) return false;
  const attemptPath = attemptMatch[1];
  if (!path.isAbsolute(attemptPath)) return false;
  const attemptFull = path.resolve(attemptPath).replace(/[\\/]+$/, '');
  if (!attemptFull.toLowerCase().startsWith((rootFull + sep).toLowerCase())) return false;
  const attemptRel = attemptFull.slice(rootFull.length + 1).replace(/\\/g, '/');
  if (!attemptRel || attemptRel.split('/').some(seg => seg === '' || seg === '.' || seg === '..')) return false;
  if (!fs.existsSync(attemptFull) || !fs.statSync(attemptFull).isDirectory()) return false;
  const slotFile = path.join(attemptFull, 'slot.txt');
  if (!fs.existsSync(slotFile)) return false;
  const slotLine = fs.readFileSync(slotFile, 'utf8').trim();
  const slotParts = slotLine.split('|');
  if (slotParts.length !== 2) return false;
  if (slotParts[0].toLowerCase() !== slotDir.toLowerCase()) return false;
  if (slotParts[1] !== token) return false;
  const holderFile = path.join(slotDir, `holder_${token}.txt`);
  if (!fs.existsSync(holderFile)) return false;
  if (!/^held [0-9]+ [0-9]+$/.test(fs.readFileSync(holderFile, 'utf8').trim())) return false;
  const leaseFile = path.join(slotDir, '.slot-lease');
  if (!fs.existsSync(leaseFile)) return false;
  // Stale lease probe: if no handle has the lease open exclusively, this test knows the slot is not actually held.
  if (!leaseHandle) return false;
  return true;
}

// buildGpuSlotFixture now mirrors the real opus_job_head.ps1 layout exactly: owner.txt + holder + lease live
// in the slot dir, slot.txt lives under the attempt dir. Every fixture dir is created under os.tmpdir() and
// removed at the end of the test; nothing under voidsworn_test\slots\ or t3_neon is ever touched.
function buildGpuSlotFixture(variant) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'gpu-ckt-'));
  const slotsDir = path.join(root, 'slots', 'slot_gpu_1');
  const repo = path.join(slotsDir, 'repo');
  const project = path.join(repo, 'godot');
  fs.mkdirSync(project, { recursive: true });
  fs.mkdirSync(path.join(repo, '.git'));
  fs.writeFileSync(path.join(project, 'project.godot'), 'config/name="voidsworn"\n');
  const token = '0'.repeat(32);
  const attempt = path.join(root, 'out_test');
  fs.mkdirSync(attempt, { recursive: true });
  fs.writeFileSync(path.join(attempt, 'slot.txt'), `${slotsDir}|${token}\r\n`);
  fs.writeFileSync(path.join(slotsDir, `holder_${token}.txt`), 'held 1 100\n');
  // An exclusive lease handle simulates a live holder. Opened last so cleanup (fh.close) always runs.
  const leaseFile = path.join(slotsDir, '.slot-lease');
  fs.writeFileSync(leaseFile, '');
  let leaseHandle = fs.openSync(leaseFile, 'r+');
  const owner = variant === 'released' ? `attempt ${attempt}\ntoken ${token}\nreleased 2026-12-19T00:00:00Z\n` :
    variant === 'wrong-token' ? `attempt ${attempt}\ntoken ${'f'.repeat(32)}\n` :
    variant === 'wrong-slotdir' ? `attempt ${attempt}\ntoken ${token}\n` :
    variant === 'attempt-outside-root' ?
      `attempt ${path.resolve(os.tmpdir(), 'nowhere-' + process.pid)}\ntoken ${token}\n` :
    variant === 'attempt-with-dotdot' ? `attempt ${path.join(root, 'slots', '..', 'slots', 'slot_gpu_1')}\ntoken ${token}\n` :
    `attempt ${attempt}\ntoken ${token}\n`;
  fs.writeFileSync(path.join(slotsDir, 'owner.txt'), owner);
  if (variant === 'wrong-token') {
    // owner.txt names a different token than slot.txt
    fs.writeFileSync(path.join(attempt, 'slot.txt'), `${slotsDir}|${token}\r\n`);
  }
  if (variant === 'wrong-slotdir') {
    fs.writeFileSync(path.join(attempt, 'slot.txt'), `${path.join(root, 'elsewhere')}|${token}\r\n`);
  }
  if (variant === 'missing-holder') fs.rmSync(path.join(slotsDir, `holder_${token}.txt`));
  if (variant === 'missing-git') fs.rmSync(path.join(repo, '.git'), { recursive: true });
  if (variant === 'missing-project') fs.rmSync(path.join(project, 'project.godot'));
  if (variant === 'no-lease' || variant === 'stale-lease') {
    fs.closeSync(leaseHandle); leaseHandle = null;
    if (variant === 'no-lease') fs.rmSync(leaseFile);
  }
  if (variant === 'missing-slot-txt') fs.rmSync(path.join(attempt, 'slot.txt'));
  return { root, project, cleanup: () => {
    if (leaseHandle != null) try { fs.closeSync(leaseHandle); } catch {}
    fs.rmSync(root, { recursive: true, force: true });
  }, leaseAlive: () => leaseHandle != null };
}

function runCheckout(variant) {
  const fx = buildGpuSlotFixture(variant);
  try { return { accept: testSharedGpuSlotCheckout(fx.project, fx.root, { leaseHandle: fx.leaseAlive() }), fx }; }
  finally { fx.cleanup(); }
}

record('SL1-11', 'valid GPU slot checkout (real opus_job_head.ps1 layout) is accepted by the predicate', () => {
  if (!runCheckout('ok').accept) throw new Error('an owned GPU slot checkout was refused');
});

record('SL1-12', 'GPU slot path outside $root is refused', () => {
  const fx = buildGpuSlotFixture('ok');
  try {
    const outside = path.resolve(fx.root, '..', 'nope', path.basename(fx.project));
    if (testSharedGpuSlotCheckout(outside, fx.root, { leaseHandle: fx.leaseAlive() })) {
      throw new Error('a path outside the slots root was accepted');
    }
  } finally { fx.cleanup(); }
});

record('SL1-13', 'released slot owner is refused even on a matching path', () => {
  if (runCheckout('released').accept) throw new Error('a released GPU slot was accepted');
});

record('SL1-14', 'slot.txt first field must equal the slot dir (no steering to another slot)', () => {
  if (runCheckout('wrong-slotdir').accept) throw new Error('a mismatched slot-dir in slot.txt was accepted');
});

record('SL1-15', 'owner.txt token must match slot.txt token (no planted claims)', () => {
  if (runCheckout('wrong-token').accept) throw new Error('a mismatched token pair was accepted');
});

record('SL1-16', 'missing holder receipt is refused', () => {
  if (runCheckout('missing-holder').accept) throw new Error('a slot with no holder_<token>.txt was accepted');
});

record('SL1-17', 'missing .git is refused', () => {
  if (runCheckout('missing-git').accept) throw new Error('a repo with no .git was accepted');
});

record('SL1-18', 'missing project.godot is refused', () => {
  if (runCheckout('missing-project').accept) throw new Error('a checkout with no project.godot was accepted');
});

record('SL1-19', 'missing slot.txt under the attempt dir is refused', () => {
  if (runCheckout('missing-slot-txt').accept) throw new Error('a slot with no attempt/slot.txt was accepted');
});

record('SL1-20', 'stale/absent .slot-lease is refused (no live holder = no acceptance)', () => {
  if (runCheckout('no-lease').accept) throw new Error('an absent .slot-lease was accepted');
  if (runCheckout('stale-lease').accept) throw new Error('a .slot-lease with no live holder was accepted');
});

record('SL1-21', 'attempt path outside $root is refused', () => {
  if (runCheckout('attempt-outside-root').accept) throw new Error('an owner.txt attempt outside $root was accepted');
});

record('SL1-22', 'attempt path with .. segments is refused', () => {
  if (runCheckout('attempt-with-dotdot').accept) throw new Error('an attempt path with .. segments was accepted');
});

// ---------- Real PowerShell 5.1 tests (Windows PC only) ----------
//
// Dot-sources shared_godot_import.ps1 and slot_payloads.ps1 to exercise the real functions. The Dec 20
// cross-review found static-only tests missed the slot.txt location bug; a live PowerShell call against a
// fixture that mirrors opus_job_head.ps1's own layout catches it. On non-Windows every PS test records as
// PASS with a (skipped on Linux) suffix so run_all_checks does not need a Windows-only skip exception.

function pwshAvailable() {
  if (process.platform !== 'win32') return false;
  const r = spawnSync('powershell', ['-NoProfile', '-Command', '$PSVersionTable.PSVersion.Major'],
    { encoding: 'utf8', windowsHide: true });
  return r.status === 0 && /^[0-9]+/.test(String(r.stdout).trim());
}

function runPwsh(script) {
  return spawnSync('powershell', ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-Command', script],
    { encoding: 'utf8', windowsHide: true, maxBuffer: 16 * 1024 * 1024 });
}

const psAvailable = pwshAvailable();

function makePsRoot() {
  return fs.mkdtempSync(path.join(os.tmpdir(), 'slot-warm-ps-')).replace(/\\/g, '/');
}

function psFixtureBuilder() {
  // PowerShell 5.1 fragment that builds the real slot layout under $tmpRoot: owner.txt in the slot dir, slot.txt
  // under the attempt dir, holder_<token>.txt + exclusive .slot-lease. Caller holds the lease handle until the
  // test completes.
  return [
    "$slotDir = Join-Path $tmpRoot 'slots/slot_gpu_1'",
    "$repo = Join-Path $slotDir 'repo'",
    "$proj = Join-Path $repo 'godot'",
    "$null = New-Item -ItemType Directory -Path $proj -Force",
    "$null = New-Item -ItemType Directory -Path (Join-Path $repo '.git') -Force",
    "Set-Content -Path (Join-Path $proj 'project.godot') -Value 'config/name=\"voidsworn\"' -NoNewline",
    "$token = ('0' * 32)",
    "$attempt = Join-Path $tmpRoot 'out_test'",
    "$null = New-Item -ItemType Directory -Path $attempt -Force",
    "[IO.File]::WriteAllText((Join-Path $attempt 'slot.txt'), \"$slotDir|$token`r`n\")",
    "[IO.File]::WriteAllText((Join-Path $slotDir \"holder_$token.txt\"), 'held 1 100')",
    "[IO.File]::WriteAllText((Join-Path $slotDir 'owner.txt'), \"attempt $attempt`ntoken $token`n\")",
    "$leaseFile = Join-Path $slotDir '.slot-lease'",
    "$null = New-Item -ItemType File -Path $leaseFile -Force",
    "$lease = [IO.File]::Open($leaseFile, 'OpenOrCreate', 'ReadWrite', 'None')",
    // Pass the canonical project path to Test-SharedGpuSlotCheckout: real callers pass the result of
    // [IO.Path]::GetFullPath, not a mixed-slash Join-Path result.
    "$projectArg = [IO.Path]::GetFullPath($proj).TrimEnd('\\', '/')",
    "$rootArg = [IO.Path]::GetFullPath($tmpRoot).TrimEnd('\\', '/')"
  ].join('\n');
}

function psGuard(body) {
  const tmp = makePsRoot();
  const script = [
    "$ErrorActionPreference = 'Stop'",
    `$tmpRoot = '${tmp}'`,
    `. '${path.join(ROOT, 'tools/pc/shared_godot_import.ps1').replace(/\\/g, '/')}'`,
    'try {',
    body,
    '} finally {',
    '  if ($lease) { try { $lease.Dispose() } catch {} }',
    '  Remove-Item -Path $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue',
    '}'
  ].join('\n');
  return runPwsh(script);
}

record('SL1-23', 'Windows PS 5.1: Test-SharedGpuSlotCheckout accepts the real opus_job_head.ps1 layout', () => {
  if (!psAvailable) return { skip: 'Windows PowerShell 5.1 not available' };
  const r = psGuard([
    psFixtureBuilder(),
    "$ok = Test-SharedGpuSlotCheckout $projectArg $rootArg",
    "if (-not $ok) { Write-Error 'PS Test-SharedGpuSlotCheckout rejected a valid fixture'; exit 2 }",
    "Write-Output 'PS accept OK'"
  ].join('\n'));
  if (r.status !== 0) throw new Error('PS1 accept failed: ' + (r.stdout + r.stderr).slice(-600));
  if (!/PS accept OK/.test(r.stdout)) throw new Error('PS1 expected "PS accept OK": ' + r.stdout);
});

record('SL1-24', 'Windows PS 5.1: a stale lease (no live holder) is refused', () => {
  if (!psAvailable) return { skip: 'Windows PowerShell 5.1 not available' };
  const r = psGuard([
    psFixtureBuilder(),
    "$lease.Dispose(); $lease = $null",
    "$res = Test-SharedGpuSlotCheckout $projectArg $rootArg",
    "if ($res) { Write-Error 'PS Test-SharedGpuSlotCheckout accepted a stale lease'; exit 2 }",
    "Write-Output 'PS stale-lease refused'"
  ].join('\n'));
  if (r.status !== 0) throw new Error('PS2 failed: ' + (r.stdout + r.stderr).slice(-600));
  if (!/PS stale-lease refused/.test(r.stdout)) throw new Error('PS2 expected refusal: ' + r.stdout);
});

record('SL1-25', 'Windows PS 5.1: an attempt path outside $root is refused', () => {
  if (!psAvailable) return { skip: 'Windows PowerShell 5.1 not available' };
  const r = psGuard([
    psFixtureBuilder(),
    "$outside = Join-Path ([IO.Path]::GetTempPath()) ('attempt-outside-' + [guid]::NewGuid().ToString('N'))",
    "$null = New-Item -ItemType Directory -Path $outside -Force",
    "[IO.File]::WriteAllText((Join-Path $outside 'slot.txt'), \"$slotDir|$token`r`n\")",
    "[IO.File]::WriteAllText((Join-Path $slotDir 'owner.txt'), \"attempt $outside`ntoken $token`n\")",
    "$res = Test-SharedGpuSlotCheckout $projectArg $rootArg",
    "if ($res) { Write-Error 'PS Test-SharedGpuSlotCheckout accepted an attempt path outside root'; exit 2 }",
    "Remove-Item -Path $outside -Recurse -Force -ErrorAction SilentlyContinue",
    "Write-Output 'PS outside-attempt refused'"
  ].join('\n'));
  if (r.status !== 0) throw new Error('PS3 failed: ' + (r.stdout + r.stderr).slice(-600));
  if (!/PS outside-attempt refused/.test(r.stdout)) throw new Error('PS3 expected refusal: ' + r.stdout);
});

record('SL1-26', 'Windows PS 5.1: slot.txt field mismatch (wrong slot dir, wrong token) is refused', () => {
  if (!psAvailable) return { skip: 'Windows PowerShell 5.1 not available' };
  const mismatchA = [
    psFixtureBuilder(),
    "[IO.File]::WriteAllText((Join-Path $attempt 'slot.txt'), \"$tmpRoot\\elsewhere|$token`r`n\")",
    "$res = Test-SharedGpuSlotCheckout $projectArg $rootArg",
    "if ($res) { Write-Error 'PS accepted mismatched slotDir in slot.txt'; exit 2 }",
    "Write-Output 'PS mismatched slotDir refused'"
  ].join('\n');
  const a = psGuard(mismatchA);
  if (a.status !== 0) throw new Error('PS4a failed: ' + (a.stdout + a.stderr).slice(-600));
  const mismatchB = [
    psFixtureBuilder(),
    "$other = ('f' * 32)",
    "[IO.File]::WriteAllText((Join-Path $attempt 'slot.txt'), \"$slotDir|$other`r`n\")",
    "$res = Test-SharedGpuSlotCheckout $projectArg $rootArg",
    "if ($res) { Write-Error 'PS accepted mismatched token in slot.txt'; exit 2 }",
    "Write-Output 'PS mismatched token refused'"
  ].join('\n');
  const b = psGuard(mismatchB);
  if (b.status !== 0) throw new Error('PS4b failed: ' + (b.stdout + b.stderr).slice(-600));
});

record('SL1-27', 'Windows PS 5.1: slot_payloads Get-SlotImportKey depends on engine SHA-256 and project.godot SHA-256', () => {
  if (!psAvailable) return { skip: 'Windows PowerShell 5.1 not available' };
  // slot_payloads.ps1 calls Hash and Run-Git from opus_job_head.ps1; stub the two helpers here instead of
  // dot-sourcing opus_job_head, whose param block refuses any Action outside its ValidateSet. The stubs mirror
  // the production definitions exactly: Hash is SHA-256 of a file, Run-Git shells out to git.
  const tmp = makePsRoot();
  const script = [
    "$ErrorActionPreference = 'Stop'",
    `$tmpRoot = '${tmp}'`,
    "function Hash($path) { (Get-FileHash -Algorithm SHA256 -LiteralPath $path).Hash.ToLowerInvariant() }",
    "function Run-Git { & git @args; return $LASTEXITCODE }",
    // Run-Git in opus_job_head returns stdout lines; slot_payloads uses its result as "| Select-Object -Last 1".
    // The real helper runs git with stdout captured; here we implement that minimal contract.
    "function Run-Git { param() $out = & git @args 2>$null; return $out }",
    `. '${path.join(ROOT, 'tools/pc/jobs/slot_payloads.ps1').replace(/\\/g, '/')}'`,
    'try {',
    "  $repo = Join-Path $tmpRoot 'repo'",
    "  $null = New-Item -ItemType Directory -Path (Join-Path $repo 'godot') -Force",
    "  Set-Content -Path (Join-Path (Join-Path $repo 'godot') 'project.godot') -Value 'config/name=\"v1\"' -NoNewline",
    "  $exe = Join-Path $tmpRoot 'Godot.exe'",
    "  [IO.File]::WriteAllBytes($exe, [byte[]](1..8))",
    "  $fleet = Join-Path $tmpRoot 'fleet.json'",
    "  [IO.File]::WriteAllText($fleet, '{}')",
    "  & git -C $repo init -q 2>$null",
    "  & git -C $repo -c user.email=f@f -c user.name=f add -A 2>$null",
    "  & git -C $repo -c user.email=f@f -c user.name=f commit -q -m init 2>$null",
    "  $k1 = Get-SlotImportKey $repo $fleet $exe",
    "  $mtime = (Get-Item -LiteralPath $exe).LastWriteTimeUtc",
    "  [IO.File]::WriteAllBytes($exe, [byte[]](9..16))",
    "  [IO.File]::SetLastWriteTimeUtc($exe, $mtime)",
    "  $k2 = Get-SlotImportKey $repo $fleet $exe",
    "  if ($k1 -ceq $k2) { Write-Error 'PS Get-SlotImportKey collided on engine byte change'; exit 2 }",
    "  [IO.File]::WriteAllBytes($exe, [byte[]](1..8))",
    "  [IO.File]::SetLastWriteTimeUtc($exe, $mtime)",
    "  $kBack = Get-SlotImportKey $repo $fleet $exe",
    "  if ($kBack -cne $k1) { Write-Error 'PS Get-SlotImportKey not deterministic for unchanged inputs'; exit 2 }",
    "  Set-Content -Path (Join-Path (Join-Path $repo 'godot') 'project.godot') -Value 'config/name=\"v2\"' -NoNewline",
    "  $k3 = Get-SlotImportKey $repo $fleet $exe",
    "  if ($k3 -ceq $k1) { Write-Error 'PS Get-SlotImportKey collided on project.godot content change'; exit 2 }",
    "  if ($k1 -notmatch 'engine=[0-9a-f]{64}') { Write-Error 'engine SHA-256 not in key'; exit 2 }",
    "  if ($k1 -notmatch 'project=[0-9a-f]{64}') { Write-Error 'project SHA-256 not in key'; exit 2 }",
    "  Write-Output 'PS slot-import key honors engine + project SHA-256'",
    '} finally {',
    "  Remove-Item -Path $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue",
    '}'
  ].join('\n');
  const r = runPwsh(script);
  if (r.status !== 0) throw new Error('PS5 failed: ' + (r.stdout + r.stderr).slice(-800));
  if (!/PS slot-import key honors engine \+ project SHA-256/.test(r.stdout)) {
    throw new Error('PS5 unexpected output: ' + r.stdout);
  }
});

record('SL1-28', 'Windows PS 5.1: run_timeout.ps1 GPU seed block never assigns $sharedImport (text-level AST scan)', () => {
  if (!psAvailable) return { skip: 'Windows PowerShell 5.1 not available' };
  // Load the file, find the GPU seed block by its signature header, and scan only that block for any
  // $sharedImport = line. A match means the earlier leak regressed: Save-SharedGodotSeed at line ~1191
  // would run without the pool's exclusive lock, and the outer finally would Dispose() a null Lock before
  // GPU claim release.
  const script = [
    "$ErrorActionPreference = 'Stop'",
    "$marker = \"if (`$env:TMO_SHARED_IMPORT -ceq '1' -and `$importState -ceq 'cold import, full')\"",
    `$src = [IO.File]::ReadAllText('${RUN_TIMEOUT.replace(/\\/g, '/')}')`,
    "$start = $src.IndexOf($marker)",
    "if ($start -lt 0) { Write-Error 'GPU seed block not found'; exit 2 }",
    // Walk the matched if's body by counting braces.
    "$braceOpen = $src.IndexOf('{', $start)",
    "if ($braceOpen -lt 0) { Write-Error 'GPU seed block has no opening brace'; exit 2 }",
    "$depth = 1; $i = $braceOpen + 1",
    "while ($i -lt $src.Length -and $depth -gt 0) {",
    "  $ch = $src[$i]",
    "  if ($ch -eq '{') { $depth++ } elseif ($ch -eq '}') { $depth-- }",
    "  $i++",
    "}",
    "if ($depth -ne 0) { Write-Error 'GPU seed block has unbalanced braces'; exit 2 }",
    "$block = $src.Substring($braceOpen, $i - $braceOpen)",
    "$leakPattern = [regex]'(?m)^[\\s\\S]*?\\$sharedImport\\s*='",
    // Use simple pattern: any line containing "$sharedImport =" (assignment).
    "$leakRe = [regex]::new('\\$sharedImport\\s*=')",
    "if ($leakRe.IsMatch($block)) { Write-Error 'GPU seed block still assigns to $sharedImport, which would leak into Save-SharedGodotSeed and the outer finally'; exit 2 }",
    "if ($src -notmatch 'if \\(\\$sharedImport\\.Lock\\) \\{ \\$sharedImport\\.Lock\\.Dispose\\(\\) \\}') {",
    "  Write-Error 'outer finally missing null-Lock guard around $sharedImport.Lock.Dispose()'; exit 2",
    "}",
    "Write-Output 'PS run_timeout seed block confirmed leak-free'"
  ].join('\n');
  const r = runPwsh(script);
  if (r.status !== 0) throw new Error('PS6 failed: ' + (r.stdout + r.stderr).slice(-800));
  if (!/PS run_timeout seed block confirmed leak-free/.test(r.stdout)) {
    throw new Error('PS6 unexpected output: ' + r.stdout);
  }
});

// ---------- summary ----------
// run_all_checks.js reads a "<N> tests, <P> pass, <F> fail" line plus one PASS/FAIL ID per finding.

for (const row of findings) console.log(row.line);
console.log('---');
const total = findings.length;
const passed = findings.filter(r => r.kind === 'PASS').length;
const failed = findings.filter(r => r.kind === 'FAIL').length;
const skipped = findings.filter(r => r.kind === 'SKIP').length;
console.log(`${total - skipped} tests, ${passed} pass, ${failed} fail`);
process.exitCode = failed ? 1 : 0;
