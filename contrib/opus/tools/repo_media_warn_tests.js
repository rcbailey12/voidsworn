'use strict';

// Issue 3396 fixtures: all tests run in isolated TEMP git repositories (never touching live trees).
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync, spawnSync } = require('node:child_process');
const {
  MEDIA_BASELINE,
  MB,
  isMedia,
  isExempt,
  isWarnTarget,
  scanMediaGrowth,
} = require('./repo_media_warn');

// 1. Unit checks: baseline SHA format, media extensions, and allowed prefixes.
assert.match(MEDIA_BASELINE, /^[0-9a-f]{40}$/);

for (const ext of ['png', 'jpg', 'jpeg', 'webp', 'exr', 'mp4', 'webm', 'wav', 'ogg', 'glb', 'blend', 'zip', 'PNG']) {
  assert.equal(isMedia(`contrib/sample.${ext}`), true, `expected media extension .${ext}`);
}
for (const ext of ['md', 'js', 'json', 'txt', 'gd', 'gdshader', 'ps1']) {
  assert.equal(isMedia(`contrib/sample.${ext}`), false, `unexpected media extension .${ext}`);
}

for (const allowed of [
  'godot/fx/smoke.png',
  'assets/ui/icon.webp',
  'hulls_hi/ship.blend',
  'rocks_hi/asteroid.glb',
  'docs/ship_pipeline/sheet.png',
]) {
  assert.equal(isExempt(allowed), true, `expected exempt: ${allowed}`);
  assert.equal(isWarnTarget(allowed), false, `exempt file must not warn: ${allowed}`);
}
for (const flagged of [
  'contrib/neon/crop.png',
  'docs/shots/hud.png',
  'godotx/foo.png',
  'assets_old/foo.png',
  'hulls_hi2/foo.glb',
  'rocks_hi_bak/foo.blend',
  'docs/ship_pipeline_v2/foo.png',
]) {
  assert.equal(isExempt(flagged), false, `must not be exempt: ${flagged}`);
  assert.equal(isWarnTarget(flagged), true, `expected warn target: ${flagged}`);
}

function gitIn(cwd, ...args) {
  return execFileSync('git', args, { cwd, encoding: 'utf8', windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'] }).trim();
}

function commitIn(cwd, message) {
  gitIn(cwd, '-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.test', '-c', 'commit.gpgsign=false', 'commit', '-qm', message);
}

function writeBytes(root, rel, size, fill = 0x55) {
  const full = path.join(root, rel);
  fs.mkdirSync(path.dirname(full), { recursive: true });
  fs.writeFileSync(full, Buffer.alloc(size, fill));
}

function installTools(root) {
  const tools = 'contrib/opus/tools/';
  fs.mkdirSync(path.join(root, tools), { recursive: true });
  for (const name of ['run_all_checks.js', 'repo_media_warn.js', 'ci_diff_base.js', 'checks_baseline.json']) {
    fs.copyFileSync(path.join(__dirname, name), path.join(root, tools, name));
  }
}

function runStandingRow(root, pin, expectedStatus, summaryFile) {
  const env = {
    ...process.env,
    CI_PLAN_MAIN: pin,
    GITHUB_STEP_SUMMARY: summaryFile || '',
  };
  const result = spawnSync(process.execPath, ['contrib/opus/tools/run_all_checks.js', '--only', 'repo_media_warn'], {
    cwd: root,
    encoding: 'utf8',
    windowsHide: true,
    env,
  });
  assert.ifError(result.error);
  assert.equal(result.status, expectedStatus, result.stdout + result.stderr);
  return result.stdout + result.stderr;
}

// 2. PR fixtures + unfetchable main-push failure through run_all_checks.js.
{
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'repo-media-pr-'));
  const summaryPath = path.join(root, 'step_summary.md');
  try {
    installTools(root);
    gitIn(root, 'init', '-q');
    gitIn(root, 'config', 'core.autocrlf', 'false');
    writeBytes(root, 'contrib/existing_grow.png', 256 * 1024, 0x11);
    writeBytes(root, 'contrib/existing_shrink.png', 512 * 1024, 0x22);
    fs.writeFileSync(path.join(root, 'README.md'), 'fixture\n');
    gitIn(root, 'add', 'contrib/existing_grow.png', 'contrib/existing_shrink.png', 'README.md');
    commitIn(root, 'Base commit');
    const pin = gitIn(root, 'rev-parse', 'HEAD');
    gitIn(root, 'update-ref', 'refs/remotes/origin/main', pin);

    // Case 2a: PR adding a 3 MB png under godot/ (and other exempt roots) does NOT warn.
    gitIn(root, 'checkout', '-q', '-b', 'pr-allowed');
    writeBytes(root, 'godot/fx/burst.png', 3 * MB, 0x33);
    writeBytes(root, 'assets/logo.webp', 8 * 1024, 0x34);
    writeBytes(root, 'hulls_hi/hull.blend', 8 * 1024, 0x35);
    writeBytes(root, 'rocks_hi/rock.glb', 8 * 1024, 0x36);
    writeBytes(root, 'docs/ship_pipeline/guide.png', 8 * 1024, 0x37);
    fs.writeFileSync(path.join(root, 'contrib/notes.md'), 'plain text only\n');
    gitIn(root, 'add', 'godot', 'assets', 'hulls_hi', 'rocks_hi', 'docs', 'contrib/notes.md');
    commitIn(root, 'Add allowed media');
    const allowedOut = runStandingRow(root, pin, 0, summaryPath);
    assert.match(allowedOut, /PASS: repo_media_warn \(0 media files added or grown outside allowed roots\)/);
    assert.doesNotMatch(allowedOut, /WARN media/);
    assert.equal(fs.existsSync(summaryPath), false, 'step summary must stay empty when nothing warns');

    // Case 2b: PR adding a 3 MB png under contrib/ warns with 3.00 MB and stays green (exit 0).
    gitIn(root, 'checkout', '-q', '-b', 'pr-contrib', pin);
    writeBytes(root, 'contrib/neon/crop.png', 3 * MB, 0x44);
    gitIn(root, 'add', 'contrib/neon/crop.png');
    commitIn(root, 'Add 3 MB contrib png');
    const contribOut = runStandingRow(root, pin, 0, summaryPath);
    assert.match(contribOut, /repo_media_warn \| PASS \|/);
    assert.match(contribOut, /PASS: WARN 3\.00 MB media added in 1 file\(s\) outside allowed roots/);
    assert.match(contribOut, /WARN media: contrib\/neon\/crop\.png \+3\.00 MB \(added, 3\.00 MB\)/);
    assert.match(contribOut, /WARN media total: 3\.00 MB added in 1 file\(s\)/);
    const summaryText = fs.readFileSync(summaryPath, 'utf8');
    assert.match(summaryText, /Repo media warning/);
    assert.match(summaryText, /contrib\/neon\/crop\.png \+3\.00 MB/);
    assert.match(summaryText, /\*\*Total media added:\*\* 3\.00 MB/);
    fs.rmSync(summaryPath, { force: true });

    // Case 2c: growing an existing png warns with only the growth delta; shrinking does not warn.
    writeBytes(root, 'contrib/existing_grow.png', 768 * 1024, 0x55);
    writeBytes(root, 'contrib/existing_shrink.png', 128 * 1024, 0x66);
    gitIn(root, 'add', 'contrib/existing_grow.png', 'contrib/existing_shrink.png');
    commitIn(root, 'Grow one png and shrink another');
    const grown = scanMediaGrowth(root, pin);
    assert.deepEqual(grown.findings.map(f => [f.path, f.kind, f.deltaBytes]), [
      ['contrib/neon/crop.png', 'added', 3 * MB],
      ['contrib/existing_grow.png', 'grown', 512 * 1024],
    ]);
    assert.equal(grown.totalBytes, 3 * MB + 512 * 1024);

    // Case 2c2 (Artoo on PR 3408): an unchanged png moved between warning-scope folders is not growth; a copy of an
    // exempt-root file into contrib/ still warns.
    gitIn(root, 'checkout', '-q', '-b', 'pr-move', pin);
    fs.mkdirSync(path.join(root, 'contrib/moved'), { recursive: true });
    gitIn(root, 'mv', 'contrib/existing_shrink.png', 'contrib/moved/existing_shrink.png');
    commitIn(root, 'Move one png within contrib');
    const moved = scanMediaGrowth(root, pin);
    assert.deepEqual(moved.findings, [], 'a same-content move inside the warning scope must not warn');
    assert.equal(moved.totalBytes, 0);
    gitIn(root, 'checkout', '-q', 'pr-contrib');

    // Case 2d: main push (CI_PLAN_MAIN === HEAD) with an unfetchable baseline FAILS loudly.
    const head = gitIn(root, 'rev-parse', 'HEAD');
    assert.throws(() => scanMediaGrowth(root, head, 'f'.repeat(40)), /baseline f{40} could not be fetched/);
    const failOut = runStandingRow(root, head, 1, summaryPath);
    assert.match(failOut, /FAIL: repo_media_warn/);
    assert.match(failOut, /could not be fetched/);
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
}

// 3. Depth-1 shallow + blob-less sparse checkout (exact CI main-push shape):
//    proves baseline fetch, ancestry check, and exact sizes even for sparse-excluded paths (docs/shots/).
{
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'repo-media-shallow-'));
  const origin = path.join(tmp, 'origin');
  const shallow = path.join(tmp, 'shallow');
  try {
    fs.mkdirSync(origin, { recursive: true });
    gitIn(origin, 'init', '-q');
    gitIn(origin, 'config', 'core.autocrlf', 'false');
    gitIn(origin, 'config', 'uploadpack.allowFilter', 'true');
    gitIn(origin, 'config', 'uploadpack.allowAnySHA1InWant', 'true');
    fs.writeFileSync(path.join(origin, 'README.md'), 'before baseline\n');
    writeBytes(origin, 'docs/shots/old.png', 128 * 1024, 0x10);
    gitIn(origin, 'add', '.');
    commitIn(origin, 'Recorded baseline');
    const base = gitIn(origin, 'rev-parse', 'HEAD');

    // Side commit that is NOT an ancestor of main.
    gitIn(origin, 'checkout', '-q', '-b', 'side');
    fs.writeFileSync(path.join(origin, 'side.txt'), 'off main\n');
    gitIn(origin, 'add', '.');
    commitIn(origin, 'Side commit');
    const side = gitIn(origin, 'rev-parse', 'HEAD');

    // Two pushes on main after the baseline (simulating a cancelled first main run).
    gitIn(origin, 'checkout', '-q', '-');
    writeBytes(origin, 'docs/shots/push1.png', 2 * MB, 0x20);
    writeBytes(origin, 'godot/fx/allowed.png', 256 * 1024, 0x21);
    gitIn(origin, 'add', '.');
    commitIn(origin, 'Push 1');
    writeBytes(origin, 'contrib/neon/push2.webp', 1 * MB, 0x22);
    gitIn(origin, 'add', '.');
    commitIn(origin, 'Push 2');

    // Clone depth 1, blob-less, sparse-excluding docs/shots/ (matching .github/workflows/checks.yml).
    gitIn(tmp, 'clone', '-q', '--depth=1', '--filter=blob:none', '--no-checkout', '--no-local', '--',
      'file://' + origin.replace(/\\/g, '/'), shallow);
    gitIn(shallow, 'sparse-checkout', 'set', '--no-cone', '/*', '!/docs/shots/');
    gitIn(shallow, 'checkout', '-q');
    assert.equal(gitIn(shallow, 'rev-parse', '--is-shallow-repository'), 'true');
    assert.equal(fs.existsSync(path.join(shallow, 'docs/shots/push1.png')), false, 'docs/shots/ must be sparse-excluded');

    const head = gitIn(shallow, 'rev-parse', 'HEAD');
    const res = scanMediaGrowth(shallow, head, base);
    assert.deepEqual(res.findings.map(f => [f.path, f.deltaBytes]), [
      ['docs/shots/push1.png', 2 * MB],
      ['contrib/neon/push2.webp', 1 * MB],
    ]);
    assert.equal(res.totalBytes, 3 * MB);

    // Side commit is not an ancestor -> must fail loudly.
    assert.throws(() => scanMediaGrowth(shallow, head, side), /is not an ancestor of HEAD/);
    // Unfetchable commit -> must fail loudly.
    assert.throws(() => scanMediaGrowth(shallow, head, 'e'.repeat(40)), /could not be fetched/);

    // Also prove the standing runner passes with WARN on the main push when MEDIA_BASELINE matches base.
    installTools(shallow);
    const toolPath = path.join(shallow, 'contrib/opus/tools/repo_media_warn.js');
    fs.writeFileSync(toolPath, fs.readFileSync(toolPath, 'utf8').replace(MEDIA_BASELINE, base));
    const mainOut = runStandingRow(shallow, head, 0, '');
    assert.match(mainOut, /repo_media_warn \| PASS \|/);
    assert.match(mainOut, /PASS: WARN 3\.00 MB media added in 2 file\(s\) outside allowed roots/);
    assert.match(mainOut, /WARN media: docs\/shots\/push1\.png \+2\.00 MB/);
    assert.match(mainOut, /WARN media: contrib\/neon\/push2\.webp \+1\.00 MB/);
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
}

console.log('PASS: repo_media_warn fixtures (PR warning, exempt roots, growth/shrink, shallow sparse main push, unprovable base fails)');
