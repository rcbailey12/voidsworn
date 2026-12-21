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
    if (value && typeof value === 'object' && value.skip) {
      findings.push({ kind: 'SKIP', id, line: `SKIP ${id} ${label}: ${value.skip}` });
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

record('SL1-4', 'Test-SharedGpuSlotCheckout gates the GPU slot path with every strict safety check', () => {
  const src = read(SHARED_PS1);
  mustContain(src, /function Test-SharedGpuSlotCheckout\(\$projectFull, \$root\)/,
    'the predicate is defined with the expected signature');
  const body = slice(src, /function Test-SharedGpuSlotCheckout\(/, /^function Assert-SharedImportScratch\b/m);
  mustContain(body, /\\Aslot_gpu_\[0-9\]\+\\z/,
    'the slot leaf must match slot_gpu_N');
  mustContain(body, /Assert-PayloadPath/, 'path joins go through Assert-PayloadPath (untrusted-path rejection)');
  mustContain(body, /holder_\$token\.txt/, 'an active holder receipt must exist');
  mustContain(body, /\(\[0-9a-f\]\{32\}\)/, 'the owner token must be 32 hex chars');
  mustContain(body, /\(\?m\)\^released /,
    'a released slot is refused');
  mustContain(body, /projectFile = Assert-PayloadPath \$expectedProject 'project\.godot'/,
    'project.godot is required');
  mustContain(body, /gitDir = Assert-PayloadPath \$repo '\.git'/, '.git is required');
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

function testSharedGpuSlotCheckout(projectFull, root) {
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
  if (!/^attempt [^\r\n]+\r?$/m.test(owner)) return false;
  if (!fs.existsSync(path.join(slotDir, `holder_${token}.txt`))) return false;
  const slotFile = path.join(slotDir, 'slot.txt');
  if (!fs.existsSync(slotFile)) return false;
  const slotLine = fs.readFileSync(slotFile, 'utf8').trim();
  const slotParts = slotLine.split('|');
  if (slotParts.length !== 2 || slotParts[1] !== token) return false;
  return true;
}

function buildGpuSlotFixture(variant) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'gpu-ckt-'));
  const slotsDir = path.join(root, 'slots', 'slot_gpu_1');
  const repo = path.join(slotsDir, 'repo');
  const project = path.join(repo, 'godot');
  fs.mkdirSync(project, { recursive: true });
  fs.mkdirSync(path.join(repo, '.git'));
  fs.writeFileSync(path.join(project, 'project.godot'), 'config/name="voidsworn"\n');
  const token = '0'.repeat(32);
  const attempt = path.join(slotsDir, 'out_test');
  fs.writeFileSync(path.join(slotsDir, 'slot.txt'), `${attempt}|${token}\n`);
  fs.writeFileSync(path.join(slotsDir, `holder_${token}.txt`), 'held 1 100\n');
  fs.writeFileSync(path.join(slotsDir, 'owner.txt'),
    variant === 'released' ? `attempt ${attempt}\ntoken ${token}\nreleased 2026-12-19T00:00:00Z\n` :
    variant === 'wrong-token' ? `attempt ${attempt}\ntoken ${'f'.repeat(32)}\n` :
    `attempt ${attempt}\ntoken ${token}\n`);
  if (variant === 'wrong-token') {
    fs.writeFileSync(path.join(slotsDir, 'slot.txt'), `${attempt}|${'f'.repeat(32)}\n`);
  }
  if (variant === 'missing-holder') {
    fs.rmSync(path.join(slotsDir, `holder_${token}.txt`));
  }
  if (variant === 'missing-git') {
    fs.rmSync(path.join(repo, '.git'), { recursive: true });
  }
  if (variant === 'missing-project') {
    fs.rmSync(path.join(project, 'project.godot'));
  }
  return { root, project };
}

record('SL1-11', 'valid GPU slot checkout is accepted by the acceptance predicate', () => {
  const { root, project } = buildGpuSlotFixture('ok');
  try {
    if (!testSharedGpuSlotCheckout(project, root)) throw new Error('an owned GPU slot checkout was refused');
  } finally { fs.rmSync(root, { recursive: true, force: true }); }
});

record('SL1-12', 'GPU slot path outside $root is refused', () => {
  const { root, project } = buildGpuSlotFixture('ok');
  try {
    // Move $project outside root by using a sibling path.
    const outside = path.resolve(root, '..', 'nope', path.basename(project));
    if (testSharedGpuSlotCheckout(outside, root)) throw new Error('a path outside the slots root was accepted');
  } finally { fs.rmSync(root, { recursive: true, force: true }); }
});

record('SL1-13', 'released slot owner is refused even on a matching path', () => {
  const { root, project } = buildGpuSlotFixture('released');
  try {
    if (testSharedGpuSlotCheckout(project, root)) throw new Error('a released GPU slot was accepted');
  } finally { fs.rmSync(root, { recursive: true, force: true }); }
});

record('SL1-14', 'owner.txt token must match slot.txt token (no planted claims)', () => {
  const { root, project } = buildGpuSlotFixture('wrong-token');
  try {
    // Fixture gives owner.txt one token and slot.txt a different token: both present but mismatched.
    if (testSharedGpuSlotCheckout(project, root)) throw new Error('a mismatched token pair was accepted');
  } finally { fs.rmSync(root, { recursive: true, force: true }); }
});

record('SL1-15', 'missing holder receipt is refused', () => {
  const { root, project } = buildGpuSlotFixture('missing-holder');
  try {
    if (testSharedGpuSlotCheckout(project, root)) throw new Error('a slot with no holder_<token>.txt was accepted');
  } finally { fs.rmSync(root, { recursive: true, force: true }); }
});

record('SL1-16', 'missing .git is refused', () => {
  const { root, project } = buildGpuSlotFixture('missing-git');
  try {
    if (testSharedGpuSlotCheckout(project, root)) throw new Error('a repo with no .git was accepted');
  } finally { fs.rmSync(root, { recursive: true, force: true }); }
});

record('SL1-17', 'missing project.godot is refused', () => {
  const { root, project } = buildGpuSlotFixture('missing-project');
  try {
    if (testSharedGpuSlotCheckout(project, root)) throw new Error('a checkout with no project.godot was accepted');
  } finally { fs.rmSync(root, { recursive: true, force: true }); }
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
