'use strict';
// Refs #4013, Refs #4221, Refs #4206. Only temporary Git repositories and fake child processes are run.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const { changedFiles, makePlan, hasGodotFailure, main, execute: runPlan, needsScratch, relaunchNode22 } = require('./prepush_check');
// Use the direct engine path in fixtures regardless of the test host's import state.
const execute = (plan, spawn, locate, log = () => {}) => runPlan(plan, spawn, locate, log, false);
const { buildChecks } = require('./run_all_checks');
const { select, checksForShard, WIDE_READ_CHECKS } = require('../../../tools/ci/select_checks');

async function runTests() {
  assert.equal(relaunchNode22([], '22.11.0', () => assert.fail('already on 22')), null);
  assert.equal(relaunchNode22([], '24.0.0', exe => {
    assert.equal(exe, path.join(os.homedir(), 'Downloads/voidsworn_test/node/node.exe'));
    return false;
  }, undefined, {}), null);
  const customNode = path.join(os.tmpdir(), 'custom node', 'node.exe');
  assert.equal(relaunchNode22(['--smart'], '24.0.0', () => true, (exe, args, opts) => {
    assert.equal(exe, customNode);
    assert.deepEqual(args, [require.resolve('./prepush_check'), '--smart']);
    assert.equal(opts.env.PATH, path.dirname(exe) + path.delimiter + 'old-path');
    assert.throws(() => relaunchNode22([], '24.0.0', () => true, () => assert.fail('relaunch loop'), opts.env),
      /Bundled Node must be version 22/);
    assert.deepEqual(Object.keys(opts.env).filter(k => /^path$/i.test(k)), ['PATH']);
    return { status: 1 };
  }, { VS_NODE22: customNode, Path: 'old-path' }), 1);
  // 1. Legacy full-mode makePlan compatibility (also relied on by select_checks_4083_tests.js).
  function verifyFullPlan(files, shards) {
    const plan = makePlan(files);
    const skips = new Set(select(files, true).skipRows);
    assert.deepEqual(plan.node, buildChecks().map(c => c.name).filter(name => !skips.has(name)));
    const names = shards.flatMap(shard => checksForShard(shard));
    if (files.some(file => file.startsWith('godot/'))) {
      names.push(...WIDE_READ_CHECKS.map(script => path.posix.basename(script, '.gd')));
    }
    assert.deepEqual(plan.godot.map(c => c.name).sort(), [...new Set(names)].sort());
    return plan;
  }

  const pc = verifyFullPlan(['tools/pc/jobs/publish_station.ps1'], []);
  assert(pc.node.includes('publish_station_tests') && pc.node.includes('prepush_check_tests'));
  const docs = verifyFullPlan(['docs/notes.md'], []);
  assert(!docs.node.includes('publish_station_tests') && !docs.node.includes('prepush_check_tests'));
  const ui = verifyFullPlan(['godot/ui/campaign/map_intel.gd'], [2, 3]);
  assert(ui.godot.some(c => c.script === 'ui/campaign/test/ui_overflow_3005_check.gd'));
  assert(!ui.godot.some(c => c.name === 'late_shader_check'));
  const fx = verifyFullPlan(['godot/fx/fx_weapons.gd'], [1]);
  assert(fx.node.includes('authored_fx_lint'));
  assert(fx.godot.some(c => c.script === 'fx/test/late_shader_check.gd'));
  assert(!fx.godot.some(c => c.name === 'death_seam_check')); // Dedicated workflow step.
  assert.deepEqual(makePlan([...fx.files, ...docs.files, ...pc.files]).godot, fx.godot);
  assert.deepEqual(makePlan(ui.files, true), { ...ui, godot: [] });
  assert.deepEqual(makePlan([]), { files: [], node: [], godot: [] });
  console.log('PASS legacy full-mode plans match standing inventory and named headless checks');

  // 2. Smart mode plan bounds + explicit skipped coverage + conditional pre_push_lint.js detection.
  {
    const smartFx = makePlan(['godot/fx/fx_breach.gd'], { mode: 'smart', jobs: 4 });
    assert.equal(smartFx.mode, 'smart');
    assert.equal(smartFx.jobs, 4);
    assert(smartFx.godot.length > 0 && smartFx.godot.length <= 35,
      `expected bounded smart plan (1..35), got ${smartFx.godot.length}`);
    assert(smartFx.godot.some(c => c.name === 'breach_lod_plates_perf_check'));
    assert(smartFx.godotSummary.totalRegistered >= 400);
    assert.equal(smartFx.godotSummary.skippedCount, smartFx.godotSummary.totalRegistered - smartFx.godot.length);

    // Conditional pre_push_lint.js detection (works cleanly both before and after SL-2 merges).
    const tmpLintDir = fs.mkdtempSync(path.join(os.tmpdir(), 'prepush-lint-'));
    try {
      const missingLint = path.join(tmpLintDir, 'missing_pre_push_lint.js');
      const existingLint = path.join(tmpLintDir, 'pre_push_lint.js');
      fs.writeFileSync(existingLint, '// stub\n');
      assert.equal(makePlan(['godot/fx/fx_breach.gd'], { mode: 'smart', lintPath: missingLint }).prePushLint, null);
      assert.equal(makePlan(['godot/fx/fx_breach.gd'], { mode: 'smart', lintPath: existingLint }).prePushLint,
        'tools/ci/pre_push_lint.js');
    } finally {
      fs.rmSync(tmpLintDir, { recursive: true, force: true });
    }
    console.log('PASS --smart bounded selection, skipped-coverage metadata and conditional pre_push_lint detection');
  }

  // 3. Git discovery and CLI preview modes (--smart default, --full fallback, --dry-run, --json).
  for (const key of ['GIT_DIR', 'GIT_COMMON_DIR', 'GIT_WORK_TREE', 'GIT_INDEX_FILE', 'GIT_OBJECT_DIRECTORY',
    'GIT_ALTERNATE_OBJECT_DIRECTORIES']) delete process.env[key];
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'prepush-4221-'));
  try {
    const git = (...args) => execFileSync('git', ['-c', 'user.name=fixture', '-c', 'user.email=test@example.invalid',
      '-c', 'commit.gpgsign=false', '-c', 'core.hooksPath=' + path.join(tmp, 'hooks'),
      '-c', 'core.autocrlf=false', ...args], { cwd: tmp, windowsHide: true });
    const put = (file, content = 'fixture') => {
      fs.mkdirSync(path.dirname(path.join(tmp, file)), { recursive: true });
      fs.writeFileSync(path.join(tmp, file), content);
    };
    git('init', '-q', '-b', 'main');
    put('docs/old.md');
    put('.gitignore', 'ignored.js\n');
    git('add', '.');
    git('commit', '-qm', 'base');
    git('branch', 'work');
    put('upstream.js');
    git('add', '.');
    git('commit', '-qm', 'main moved');
    git('switch', '-q', 'work');
    put('godot/fx/fx_breach.gd', 'var pending_spec := {}\n');
    git('add', '.');
    git('commit', '-qm', 'branch');
    put(pc.files[0]);
    git('add', '.');
    fs.unlinkSync(path.join(tmp, 'docs/old.md'));
    put('docs/with spaces.md');
    put('ignored.js');
    put('godot/fx/fx_breach.gd', 'var pending_spec := {}\n# unstaged too\n');

    const preview = (...args) => {
      const lines = [];
      main(['--base', 'main', ...args], tmp, () => assert.fail('preview executed checks'), line => lines.push(line));
      return lines.join('\n');
    };

    // Default CLI mode is --smart!
    const smartCommitted = JSON.parse(preview('--committed-only', '--json'));
    assert.equal(smartCommitted.mode, 'smart');
    assert.equal(smartCommitted.jobs, 4);
    assert(smartCommitted.godot.length > 0 && smartCommitted.godot.length <= 35);
    assert(smartCommitted.godot.some(c => c.name === 'breach_lod_plates_perf_check'));
    assert(smartCommitted.godotSummary.skippedCount > 350);

    // --full preserves legacy full area selection!
    const fullCommitted = JSON.parse(preview('--full', '--committed-only', '--json'));
    assert.equal(fullCommitted.mode, 'full');
    assert.equal(fullCommitted.jobs, 1);
    assert(fullCommitted.godot.length > 200, `expected full mode > 200 checks, got ${fullCommitted.godot.length}`);

    const allSmart = JSON.parse(preview('--json'));
    assert.deepEqual(allSmart.files, ['docs/old.md', 'docs/with spaces.md', 'godot/fx/fx_breach.gd', ...pc.files]);
    assert(allSmart.node.includes('publish_station_tests'));
    assert.deepEqual(JSON.parse(preview('--json', '--no-godot')).godot, []);

    const dry = preview('--dry-run');
    assert.match(dry, /Mode: smart \(jobs=4/);
    assert.match(dry, /authored_fx_lint\b/);
    assert.match(dry, /godot\/fx\/test\/breach_lod_plates_perf_check\.gd/);
    assert.match(dry, /Skipped coverage:/);

    assert.deepEqual(changedFiles('HEAD', true, tmp), []);
    assert.throws(() => preview('--bogus'), /Unknown option/);
    assert.throws(() => preview('--smart', '--full'), /Cannot combine --smart and --full/);
    assert.throws(() => preview('--jobs', '0'), /Invalid --jobs/);

    let executed;
    await main(['--base', 'main', '--committed-only', '--jobs', '2'], tmp, plan => { executed = plan; }, () => {});
    assert.equal(executed.mode, 'smart');
    assert.equal(executed.jobs, 2);
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
  console.log('PASS CLI --smart default, --full fallback, skipped-coverage dry-run, and Git change detection');

  // 4. Godot failure detector (SCRIPT ERROR / Parse Error / FAIL / FAILED even on exit 0; no false positives).
  assert.equal(hasGodotFailure('phase5eb_perf_check failures=0\n'), false);
  assert.equal(hasGodotFailure('WEAPON_LAYER_ATLAS PASS: 42 kinds, 0 failures\n'), false);
  assert.equal(hasGodotFailure('PASS 12/12 checks (0 FAIL)\n'), false);
  assert.equal(hasGodotFailure('PASS (0 failed)\n'), false);
  assert.equal(hasGodotFailure('pass without script errors'), false);
  for (const line of ['  ok   a core living 0.8 s: FAIL (expected)',
    'PASS rejected input: FAIL (expected)', '  SKIP unavailable case: FAIL (expected)']) {
    assert.equal(hasGodotFailure(line), false, line);
  }
  for (const line of ['  FAIL something', '  FAIL: hull is wrong', 'summary: FAIL 1', 'check: FAIL (1)',
    'SCRIPT ERROR: broken', 'Parse Error: broken']) {
    assert.equal(hasGodotFailure(line), true, line);
  }
  assert.equal(hasGodotFailure('PASS 10 checks, 0 failures, 0 failed\n'), false);
  assert.equal(hasGodotFailure('PASS 9 FAILED 0\n'), false);
  assert.equal(hasGodotFailure('breach_lod_plates_perf_check PASS\n'), false);
  assert.equal(hasGodotFailure('SCRIPT ERROR: bad method\n'), true);
  assert.equal(hasGodotFailure('Parse Error: unexpected token\n'), true);
  assert.equal(hasGodotFailure('FAIL: wrong count\n'), true);
  assert.equal(hasGodotFailure('  FAIL pilot origin outside silhouette\n'), true);
  assert.equal(hasGodotFailure('STAGE2 FAIL: only the Hullbreakers throw grit\n'), true);
  assert.equal(hasGodotFailure('breach_lod_plates_perf_check FAILED (2)\n'), true);
  assert.equal(hasGodotFailure('PASS 9 FAILED 1\n'), true);
  assert.equal(hasGodotFailure('PASS 9, 1 failed\n'), true);
  assert.equal(hasGodotFailure('ok: 5 passed, failures=2\n'), true);
  assert.equal(hasGodotFailure('phase5eb_perf_check failures=1\n'), true);
  console.log('PASS hasGodotFailure detects SCRIPT ERROR, Parse Error, FAIL, FAILED and PASS+nonzero-fail lines without false positives');

  // 5. Execution: parallel workers, isolated profiles and complete reporting even on failures.
  const onboarding = ui.godot.find(c => c.name === 'onboarding_test');
  const ok = { status: 0, stdout: '', stderr: '' };
  const locate = () => 'fake-godot';

  // 5a. Lint and Node failures must still leave every Godot verdict visible.
  {
    const tmpLint = fs.mkdtempSync(path.join(os.tmpdir(), 'prepush-exec-lint-'));
    try {
      const lintFile = path.join(tmpLint, 'pre_push_lint.js');
      fs.writeFileSync(lintFile, '// lint stub\n');
      const order = [];
      const lintPlan = {
        mode: 'smart',
        jobs: 2,
        prePushLint: lintFile,
        node: ['authored_fx_lint'],
        godot: [onboarding],
        godotSummary: { totalRegistered: 486, skippedCount: 485, skippedCandidates: 10 },
      };
      const logs = [];
      await execute(lintPlan, (exe, args) => {
        if (exe === process.execPath && args[0] === lintFile) order.push('lint');
        else if (exe === process.execPath) order.push('node');
        else order.push('godot');
        return ok;
      }, locate, msg => logs.push(msg));
      assert.deepEqual(order, ['lint', 'node', 'godot']);
      assert(logs.some(l => l.startsWith('PASS ')));
      assert(logs.some(l => l.startsWith('SKIPPED COVERAGE: 485 of 486')));

      const failed = [];
      const checks = ['first', 'middle', 'last'].map(name => ({ ...onboarding, script: name + '.gd' }));
      await assert.rejects(execute({ ...lintPlan, jobs: 1, godot: checks }, (exe, args) => {
        if (args[0] === lintFile) throw new Error('lint unavailable');
        return args.includes('res://middle.gd') ? ok : { status: 1 };
      }, locate, line => failed.push(line)), /Pre-push lint failed.*\nStanding checks failed.*\nfirst\.gd failed[\s\S]*last\.gd failed/);
      assert.deepEqual(failed.map(line => line.split(' ')[0]), ['FAIL', 'FAIL', 'FAIL', 'PASS', 'FAIL', 'SKIPPED']);
      await assert.rejects(execute({ ...lintPlan, godot: [] }, () => ({ status: 1 }), locate), /Standing checks failed/);

      const imports = path.join(tmpLint, '.godot/imported');
      assert(needsScratch(tmpLint));
      fs.mkdirSync(imports, { recursive: true });
      fs.writeFileSync(path.join(tmpLint, '.godot/global_script_class_cache.cfg'), '');
      assert(needsScratch(tmpLint));
      const stem = 'art.png-' + 'a'.repeat(32);
      fs.writeFileSync(path.join(imports, stem + '.md5'), '');
      assert(needsScratch(tmpLint));
      fs.writeFileSync(path.join(imports, stem + '.s3tc.ctex'), 'output');
      assert(!needsScratch(tmpLint));
      const calls = [];
      await assert.rejects(runPlan({ ...lintPlan, godot: checks }, (exe, args) => {
        calls.push({ exe, args });
        return { status: 1 };
      }, locate, () => {}, true), /Standing checks failed.*\nScratch Godot checks failed/);
      assert.equal(calls.length, 3);
      const { exe, args } = calls[2];
      assert.equal(exe, 'powershell.exe');
      assert.equal(path.basename(args[args.indexOf('-File') + 1]), 'run_local_godot_check.ps1');
      assert.equal(args[args.indexOf('-Jobs') + 1], '2');
      assert(args.includes('-UseManifest'));
      assert.equal(args[args.indexOf('-Checks') + 1], 'res://first.gd,res://middle.gd,res://last.gd');
    } finally {
      fs.rmSync(tmpLint, { recursive: true, force: true });
    }
  }

  // 5b. True parallel worker pool (--jobs 3 across 6 checks) with distinct isolated temp profiles, cleaned up afterward.
  {
    const sixChecks = Array.from({ length: 6 }, (_, i) => ({
      name: `check_${i}`,
      script: `fx/test/check_${i}.gd`,
      setup: '-',
      args: '-',
    }));
    const poolPlan = {
      mode: 'smart',
      jobs: 3,
      prePushLint: null,
      node: [],
      godot: sixChecks,
      godotSummary: { totalRegistered: 486, skippedCount: 480, skippedCandidates: 12 },
    };
    let inFlight = 0;
    let maxInFlight = 0;
    const seenProfiles = new Set();
    const outLines = [];
    await execute(poolPlan, async (_exe, _args, options) => {
      inFlight++;
      if (inFlight > maxInFlight) maxInFlight = inFlight;
      const prof = options.env.APPDATA;
      assert.equal(options.env.LOCALAPPDATA, prof);
      assert.equal(options.env.XDG_DATA_HOME, prof);
      assert(fs.existsSync(prof), 'isolated profile must exist while worker runs');
      assert(!seenProfiles.has(prof), 'parallel workers must not share a profile dir');
      seenProfiles.add(prof);
      await new Promise(resolve => setTimeout(resolve, 25));
      inFlight--;
      return { status: 0, stdout: 'PASS ok\n', stderr: '' };
    }, locate, msg => outLines.push(msg));
    assert.equal(seenProfiles.size, 6);
    assert(maxInFlight >= 2 && maxInFlight <= 3, `expected 2..3 concurrent workers, observed maxInFlight=${maxInFlight}`);
    for (const prof of seenProfiles) {
      assert(!fs.existsSync(prof), 'isolated profile must be cleaned up after worker exits: ' + prof);
    }
    assert.equal(outLines.filter(l => l.startsWith('PASS ')).length, 6);
    assert(outLines.some(l => l.startsWith('SKIPPED COVERAGE: 480 of 486')));
  }

  // 5c. Isolated onboarding profile wiring, standing failures, and zero-exit errors on stdout/stderr/log-file.
  {
    const plan = { mode: 'full', jobs: 1, prePushLint: null, node: ['authored_fx_lint'], godot: [onboarding] };
    let profile;
    const calls = [];
    await execute(plan, (exe, args, options) => {
      calls.push(exe);
      if (exe === process.execPath) {
        assert.deepEqual(args.slice(1), ['--no-godot', '--only', 'authored_fx_lint']);
      } else {
        profile = options.env.APPDATA;
        assert.equal(options.env.XDG_DATA_HOME, profile);
        assert(fs.existsSync(profile));
        assert.deepEqual(args.slice(0, 3), ['--headless', '--path', 'godot']);
        assert.deepEqual(args.slice(-4), ['--script', 'res://' + onboarding.script, '--', profile]);
      }
      return ok;
    }, locate, message => assert.match(message, /^PASS /));
    assert.deepEqual(calls, [process.execPath, 'fake-godot']);
    assert(!fs.existsSync(profile));

    const wiring = buildChecks(undefined, { noGodot: true }).filter(c => c.args.includes('--wiring-only'));
    assert.deepEqual(wiring.map(c => c.name), ['fx_death_spawn_tests', 'fx_late_shader_tests']);
    assert(!buildChecks().some(c => c.args.includes('--wiring-only')));

    await assert.rejects(() => execute(plan, () => ({ status: 1 }), locate), /Standing checks failed/);

    const gameOnly = { mode: 'full', jobs: 1, prePushLint: null, node: [], godot: [onboarding] };
    await execute(gameOnly, () => ({ ...ok, stdout: 'CI_CHECK_SKIPPED: fixture missing' }), locate,
      message => assert.match(message, /^SKIP .*fixture missing/));

    for (const result of [
      { ...ok, stdout: 'SCRIPT ERROR: fixture' },
      { ...ok, stderr: 'Parse Error: fixture' },
      { ...ok, stdout: 'FAIL: assertion failed on exit 0' },
      { ...ok, stderr: 'STAGE2 FAIL: thrust mismatch' },
      { ...ok, stdout: 'PASS 9 FAILED 1\n' },
      { ...ok, status: 1 },
      { ...ok, error: new Error('timed out') },
    ]) {
      await assert.rejects(() => execute(gameOnly, () => result, locate), /onboarding_test\.gd failed/);
    }
    await execute(gameOnly, () => ({ ...ok, stdout: 'PASS (0 failed)\n' }), locate,
      message => assert.match(message, /^PASS /));

    await assert.rejects(() => execute(gameOnly, (_, args) => {
      fs.writeFileSync(args[args.indexOf('--log-file') + 1], 'SCRIPT ERROR: log only');
      return ok;
    }, locate), /SCRIPT ERROR: log only/);

    await assert.rejects(() => execute(gameOnly, (_, args) => {
      fs.writeFileSync(args[args.indexOf('--log-file') + 1], 'FAIL: log file failure on exit 0');
      return ok;
    }, locate), /FAIL: log file failure on exit 0/);

    await execute(gameOnly, () => assert.fail('missing engine ran'), () => null,
      message => assert.match(message, /^SKIP /));
  }
  console.log('PASS parallel worker pool, isolated profiles, pre-push lint hook, and zero-exit FAIL/error detection');
}

runTests().catch(err => {
  console.error('FAIL:', err && err.stack ? err.stack : err);
  process.exitCode = 1;
});
