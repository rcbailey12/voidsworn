'use strict';
// Issue 3442: PIN=<sha> builds that exact sha even after the branch moves past it (pin is an ancestor of branch head),
// still refuses a pin off the branch with the existing message, leaves no-PIN builds unchanged (branch head),
// and applies the same ancestor rule to paint base pinning when a pin is supplied.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const ROOT = path.resolve(__dirname, '../../..');
const PC = path.join(ROOT, 'tools', 'pc');
const windows = process.platform === 'win32';
const psExe = windows
  ? path.join(process.env.SystemRoot || 'C:\\Windows', 'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe')
  : 'pwsh';
const hasPs = windows || !spawnSync(psExe, ['-v'], { encoding: 'utf8' }).error;

function git(cwd, ...args) {
  const r = spawnSync('git', ['-C', cwd, '-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.invalid', ...args], {
    encoding: 'utf8', windowsHide: true, timeout: 30000
  });
  assert.equal(r.status, 0, `git ${args.join(' ')} failed: ${r.stdout}\n${r.stderr}`);
  return r.stdout.trim();
}

function writeFile(filePath, content) {
  fs.mkdirSync(path.dirname(filePath), { recursive: true });
  fs.writeFileSync(filePath, content);
}

function makeOriginRepo(origin) {
  fs.mkdirSync(origin, { recursive: true });
  git(origin, 'init', '-q', '-b', 'main');
  const putStage = label => {
    writeFile(path.join(origin, 'tools', 'pc', 'tmo.bat'), '@echo off\r\nrem original watchdog\r\nexit /b 0\r\n');
    writeFile(path.join(origin, 'tools', 'recipe', '1_concept_in.bat'), [
      '@echo off',
      `echo built=${label}> "%O%\\built_marker.txt"`,
      'if not exist "%RECIPE%" mkdir "%RECIPE%"',
      `echo {"commit":"${label}"}> "%RECIPE%\\concept_in_report.json"`,
      'exit /b 0',
      ''
    ].join('\r\n'));
    writeFile(path.join(origin, 'pin_marker.txt'), label + '\n');
    git(origin, 'add', '.');
    git(origin, 'commit', '-qm', 'commit ' + label);
    return git(origin, 'rev-parse', 'HEAD');
  };
  const c1 = putStage('c1');
  git(origin, 'tag', '-a', 'tag_c1', '-m', 'annotated tag on c1', c1);
  const tagC1 = git(origin, 'rev-parse', 'refs/tags/tag_c1');
  assert.notEqual(tagC1, c1, 'annotated tag sha must differ from its target commit sha');
  const c2 = putStage('c2');

  git(origin, 'checkout', '-q', '-b', 'side', c1);
  const cSide = putStage('side');

  git(origin, 'checkout', '-q', '-b', 'paint', c1);
  const p1 = putStage('p1');
  const p2 = putStage('p2');

  git(origin, 'checkout', '-q', 'main');
  return { c1, c2, cSide, p1, p2, tagC1 };
}

function runPins(commonScript, outDir, env, ...extraArgs) {
  fs.mkdirSync(outDir, { recursive: true });
  const psArgs = windows
    ? ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', commonScript, 'ship-slot-pins', outDir, ...extraArgs]
    : ['-NoProfile', '-File', commonScript, 'ship-slot-pins', outDir, ...extraArgs];
  const r = spawnSync(psExe, psArgs, { encoding: 'utf8', env, windowsHide: true, timeout: 60000 });
  const readOpt = name => {
    const p = path.join(outDir, name);
    return fs.existsSync(p) ? fs.readFileSync(p, 'utf8').trim() : null;
  };
  return {
    status: r.status,
    stdout: r.stdout || '',
    stderr: r.stderr || '',
    shipPin: readOpt('ship_pin.txt'),
    paintPin: readOpt('paint_pin.txt'),
    pinError: readOpt('ship_pin_error.txt')
  };
}

function fixture() {
  if (!hasPs) {
    console.log('SKIP ship job PIN fixture: no PowerShell on this host');
    return;
  }
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'ship-job-pin-'));
  try {
    const origin = path.join(root, 'origin');
    const mirror = path.join(root, 'repo-mirror.git');
    const scratch = path.join(root, 'scratch');
    fs.mkdirSync(scratch, { recursive: true });
    const { c1, c2, cSide, p1, p2, tagC1 } = makeOriginRepo(origin);

    const common = path.join(PC, 'runner_common.ps1');
    const parse = spawnSync(psExe, [
      '-NoProfile', '-Command',
      "$e = $null; $null = [System.Management.Automation.Language.Parser]::ParseFile($env:PARSE_TARGET, [ref]$null, [ref]$e); if ($e.Count) { $e | ForEach-Object { Write-Output $_.Message }; exit 1 }"
    ], { encoding: 'utf8', windowsHide: true, env: { ...process.env, PARSE_TARGET: common } });
    assert.equal(parse.status, 0, parse.stdout + parse.stderr);

    const baseEnv = {
      ...process.env,
      PC_RUNNER_TEST: '1',
      // This fixture exercises current.txt, never the surrounding lane's prepared bundle.
      PC_PREPARED_TOOLS_VERSION: '',
      SHIP_PC_TOOLS: '',
      PC_TEST_SOURCE: origin,
      PC_TEST_MIRROR: mirror,
      USERPROFILE: root,
      TEMP: scratch,
      TMP: scratch,
      TMPDIR: scratch
    };

    // Prime mirror with side branch too, so cSide exists as a commit object in mirror while still off main.
    const prime = runPins(common, path.join(root, 'pins_prime'), baseEnv, 'side', '');
    assert.equal(prime.status, 0, prime.stdout + prime.stderr);
    assert.equal(prime.shipPin, cSide);

    // Direct ship-slot-pins cases: exact head, ancestor, uppercase ancestor, off-branch, unknown, short, tag, paint base pin.
    const exact = runPins(common, path.join(root, 'pins_exact'), baseEnv, 'main', '', c2);
    assert.equal(exact.status, 0, exact.stdout + exact.stderr);
    assert.equal(exact.shipPin, c2);
    assert(exact.stdout.includes(`pin ${c2} is on main (head ${c2}); building the pin`), exact.stdout);

    const upper = runPins(common, path.join(root, 'pins_upper'), baseEnv, 'main', '', c1.toUpperCase());
    assert.equal(upper.status, 0, upper.stdout + upper.stderr);
    assert.equal(upper.shipPin, c1);
    assert(upper.stdout.includes(`pin ${c1} is on main (head ${c2}); building the pin`), upper.stdout);

    const missingSha = '0'.repeat(40);
    const missing = runPins(common, path.join(root, 'pins_missing'), baseEnv, 'main', '', missingSha);
    assert.equal(missing.status, 15, missing.stdout + missing.stderr);
    assert.equal(missing.shipPin, null, 'off-branch pin must not write ship_pin.txt');
    assert.equal(missing.pinError, `pin: main is ${c2}, not ${missingSha}; nothing was built`);

    const shortSha = c1.slice(0, 8);
    const shortRes = runPins(common, path.join(root, 'pins_short'), baseEnv, 'main', '', shortSha);
    assert.equal(shortRes.status, 15, shortRes.stdout + shortRes.stderr);
    assert.equal(shortRes.shipPin, null);
    assert.equal(shortRes.pinError, `pin: main is ${c2}, not ${shortSha}; nothing was built`);

    const tagRes = runPins(common, path.join(root, 'pins_tag'), baseEnv, 'main', '', tagC1);
    assert.equal(tagRes.status, 15, tagRes.stdout + tagRes.stderr);
    assert.equal(tagRes.shipPin, null, 'annotated tag object sha must not be accepted as a commit pin');
    assert.equal(tagRes.pinError, `pin: main is ${c2}, not ${tagC1}; nothing was built`);

    const paintOk = runPins(common, path.join(root, 'pins_paint_ok'), baseEnv, 'main', 'paint', '', p1);
    assert.equal(paintOk.status, 0, paintOk.stdout + paintOk.stderr);
    assert.equal(paintOk.shipPin, c2);
    assert.equal(paintOk.paintPin, p1);
    assert(paintOk.stdout.includes(`pin ${p1} is on paint (head ${p2}); building the pin`), paintOk.stdout);

    const paintBad = runPins(common, path.join(root, 'pins_paint_bad'), baseEnv, 'main', 'paint', '', cSide);
    assert.equal(paintBad.status, 15, paintBad.stdout + paintBad.stderr);
    assert.equal(paintBad.shipPin, null, 'failed paint pin must not leave partial ship_pin.txt');
    assert.equal(paintBad.paintPin, null);
    assert.equal(paintBad.pinError, `pin: paint is ${p2}, not ${cSide}; nothing was built`);

    if (!windows) {
      console.log('PASS ship job PIN fixture (pwsh ship-slot-pins: exact, ancestor, off-branch, short, tag, paint base)');
      return;
    }

    // Windows end-to-end ship_job.bat fixture with isolated temp tools_live, temp mirror, and stub slot/watchdog.
    const home = path.join(root, 'Downloads', 'voidsworn_test');
    const tools = path.join(home, 'tools_live', 'fixture', 'pc');
    fs.mkdirSync(path.join(tools, 'jobs'), { recursive: true });
    writeFile(path.join(home, 'tools_live', 'current.txt'), 'fixture\r\n');
    const shipJob = path.join(root, 'ship_job.bat');
    fs.copyFileSync(path.join(PC, 'jobs', 'ship_job.bat'), shipJob);
    for (const file of ['runner_common.ps1', 'run_timeout.ps1', 'ship_recipe_lock.js', 'gpu_slots.js', 'facts.json']) {
      fs.copyFileSync(path.join(PC, file), path.join(tools, file));
    }
    writeFile(path.join(tools, 'tmo.bat'), '@echo off\r\nrem stub watchdog: skip headless godot import in fixture\r\nexit /b 0\r\n');
    writeFile(path.join(tools, 'scratch_done.ps1'), 'exit 0\r\n');
    writeFile(path.join(tools, 'jobs', 'opus_job_head.ps1'), [
      "$ErrorActionPreference = 'Stop'",
      "$action = $args[0]",
      "if ($action -eq 'slot') {",
      "  $attempt = $args[1]; $name = $args[2]; $pin = $args[3]",
      "  if ($pin -cnotmatch '\\A[0-9a-f]{40}\\z') { throw \"invalid slot pin: $pin\" }",
      "  $repo = Join-Path $attempt 'repo'",
      "  & git.exe clone -q --local $env:PC_TEST_MIRROR $repo",
      "  if ($LASTEXITCODE -ne 0) { throw 'stub slot clone failed' }",
      "  & git.exe -C $repo checkout -q --detach $pin",
      "  if ($LASTEXITCODE -ne 0) { throw 'stub slot checkout failed' }",
      "  $head = (& git.exe -C $repo rev-parse HEAD).Trim()",
      "  if ($head -cne $pin) { throw \"stub slot head $head != $pin\" }",
      "  [IO.File]::WriteAllText((Join-Path $attempt 'slot_repo.txt'), \"$repo`r`n\")",
      "  [IO.File]::WriteAllText((Join-Path $attempt 'slots.txt'), \"$name $pin $repo`r`n\")",
      "  [IO.File]::WriteAllText((Join-Path $attempt 'slot.txt'), \"stub`r`n\")",
      "  Write-Output \"slot checkout $name $pin $repo\"",
      "  exit 0",
      "}",
      "if ($action -in @('slotrelease', 'slotdropcache')) { exit 0 }",
      "throw \"unexpected opus_job_head action: $action\"",
      ''
    ].join('\r\n'));

    const runShipJob = (jobDir, extra) => {
      const env = {
        ...baseEnv,
        SHIP: 'chorus_B19',
        CODE: 'B19_11',
        BRANCH: 'main',
        JOB_DIR: jobDir,
        STAGES: '1_concept_in',
        PIN: '',
        PAINT_BASE: '',
        CODEX_SLOT_ATTEMPT: '',
        SHIP_LOCK_WAIT_SECONDS: '15',
        ...extra
      };
      delete env.NoDefaultCurrentDirectoryInExePath;
      const r = spawnSync('cmd.exe', ['/d', '/c', shipJob], {
        cwd: root, env, encoding: 'utf8', windowsHide: true, timeout: 60000
      });
      const j = path.join(home, jobDir);
      const o = path.join(j, 'out');
      const readOpt = rel => {
        const p = path.join(o, rel);
        return fs.existsSync(p) ? fs.readFileSync(p, 'utf8') : null;
      };
      const slotDirs = fs.existsSync(j) ? fs.readdirSync(j).filter(n => n.startsWith('out_slot_')) : [];
      return {
        status: r.status,
        output: (r.stdout || '') + (r.stderr || ''),
        result: readOpt('result.txt') || '',
        shipPin: readOpt('ship_pin.txt') ? readOpt('ship_pin.txt').trim() : null,
        builtMarker: readOpt('built_marker.txt') ? readOpt('built_marker.txt').trim() : null,
        conceptReport: readOpt(path.join('recipe', 'concept_in_report.json')) ? readOpt(path.join('recipe', 'concept_in_report.json')).trim() : null,
        slotDirs
      };
    };

    // Case 1: main moved one commit past PIN (c2 > c1); job builds c1 itself.
    const moved = runShipJob('pin_ancestor', { PIN: c1 });
    assert.equal(moved.status, 0, moved.output + '\n' + moved.result);
    assert.equal(moved.shipPin, c1, 'ship_pin.txt must hold the PIN sha');
    assert(moved.result.includes(`pin ${c1} is on main (head ${c2}); building the pin`), moved.result);
    assert(moved.result.includes(`commit=${c1}`), moved.result);
    assert.match(moved.result, /done PASS[^\r\n]*\r?\nall done/);
    assert.equal(moved.builtMarker, 'built=c1', 'slot must check out and run the pinned commit, not branch head');
    assert.equal(moved.conceptReport, '{"commit":"c1"}');

    // Case 2: PIN is off the branch (cSide is on side, not an ancestor of main); job fails with existing message before building.
    const offBranch = runShipJob('pin_off_branch', { PIN: cSide });
    assert.equal(offBranch.status, 1, offBranch.output + '\n' + offBranch.result);
    assert.equal(offBranch.shipPin, null, 'off-branch pin must not write ship_pin.txt');
    assert.equal(offBranch.slotDirs.length, 0, 'off-branch pin must stop before leasing a slot');
    assert.equal(offBranch.builtMarker, null, 'off-branch pin must build nothing');
    assert(offBranch.result.includes('collect SKIPPED: no recipe stage ran'), offBranch.result);
    assert.match(offBranch.result, new RegExp(`done FAILED: pin: main is ${c2}, not ${cSide}; nothing was built[^\r\n]*\r?\nall done`));

    // Case 3: No PIN set; unchanged (builds branch head c2).
    const noPin = runShipJob('pin_none', { PIN: '' });
    assert.equal(noPin.status, 0, noPin.output + '\n' + noPin.result);
    assert.equal(noPin.shipPin, c2, 'no-PIN job builds branch head');
    assert(!noPin.result.includes('building the pin'), noPin.result);
    assert(noPin.result.includes(`commit=${c2}`), noPin.result);
    assert.match(noPin.result, /done PASS[^\r\n]*\r?\nall done/);
    assert.equal(noPin.builtMarker, 'built=c2');

    console.log('PASS ship job PIN fixture (Windows PowerShell 5.1 + cmd): ancestor PIN builds pin after branch moves, off-branch PIN fails before slot, no-PIN builds head, paint-base pin follows same rule');
  } finally {
    fs.rmSync(root, { recursive: true, force: true, maxRetries: 3 });
  }
}

fixture();
