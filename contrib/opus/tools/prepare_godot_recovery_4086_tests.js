'use strict';
// Issue 4086: tools/ci/prepare_godot.sh import recovers from a damaged exact import cache with a real cold import.
// Before, `tar -xf` ran under set -e, so a truncated or corrupt cached tarball ended Prepare Godot (a required job).
// Proven here on a real Git fixture with a fake engine that imports the way Godot does (a source checksum per import),
// without Godot or the network:
//   1. the exact cache key and its namespace are unchanged (same derivation and text, godot-import-exact-v1-);
//   2. a valid archive restores as an exact hit and reimports nothing;
//   3. a truncated archive (tar stops partway through a member), a corrupt one, one with no godot/.godot/imported and an
//      evicted one each log a warning, leave no partial godot/.godot or stale untracked sidecar, import cold and pass;
//   4. tracked .import and .uid files survive the wipe; the temporary .gdignore folders are removed again;
//   5. a failed import fails the same way after a damaged restore as on a miss, and a recovered run packs a cache that
//      restores exactly next time; the import step reports exact, miss or damaged for the shadow baseline label.
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync, execFileSync } = require('node:child_process');

const root = path.resolve(__dirname, '../../..');
const bash = process.platform === 'win32' ? path.join(process.env.ProgramFiles, 'Git/bin/bash.exe') : 'bash';
const slash = p => p.split(path.sep).join('/');
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'prepare-recovery-4086-'));
const repo = path.join(tmp, 'repo');
const temp = path.join(tmp, 'runner');
const fakeLog = path.join(tmp, 'fake.log');
const summaryFile = path.join(tmp, 'summary.md');
const outputFile = path.join(tmp, 'output.txt');
const cache = path.join(temp, 'ci-import.tar');
const TREE = 'c'.repeat(40);

const FAKE_GODOT = `'use strict';
const fs = require('fs'), path = require('path'), crypto = require('crypto');
const args = process.argv.slice(2);
const sum = f => crypto.createHash('sha256').update(fs.readFileSync(f)).digest('hex');
if (!args.includes('--import')) process.exit(3);
if (process.env.FAKE_IMPORT_FAIL) { console.log('ERROR: fake import failure'); process.exit(1); }
if (!fs.existsSync('godot/fx/test/.gdignore')) { console.log('ERROR: fx/test was not hidden'); process.exit(1); }
const out = 'godot/.godot/imported';
fs.mkdirSync(out, { recursive: true });
fs.writeFileSync('godot/.godot/uid_cache.bin', String(Math.random()));
let reimported = 0;
const walk = dir => {
  if (fs.existsSync(path.join(dir, '.gdignore'))) return;
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = dir + '/' + e.name;
    if (e.isDirectory()) { if (e.name !== '.godot') walk(full); continue; }
    if (!e.name.endsWith('.png')) continue;
    const name = full.slice('godot/'.length).replace(/\\//g, '_');
    const md5 = out + '/' + name + '.md5';
    const want = sum(full);
    if (!fs.existsSync(md5) || fs.readFileSync(md5, 'utf8') !== want) {
      fs.writeFileSync(out + '/' + name + '.ctex', 'imported:' + fs.readFileSync(full, 'utf8'));
      fs.writeFileSync(md5, want);
      reimported++;
    }
    if (!fs.existsSync(full + '.import')) fs.writeFileSync(full + '.import', 'uid="uid://fresh' + Math.random() + '"\\n');
  }
};
walk('godot');
fs.appendFileSync(process.env.FAKE_LOG, 'import reimported=' + reimported + '\\n');
`;

const write = (rel, data) => {
  const file = path.join(repo, rel);
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, data);
};
const git = (...args) => execFileSync('git', ['-c', 'user.name=CI Fixture', '-c', 'user.email=ci@example.invalid',
  '-c', 'commit.gpgsign=false', '-c', 'core.autocrlf=false', ...args], { cwd: repo, encoding: 'utf8', timeout: 20000 }).trim();

function fixture() {
  fs.mkdirSync(repo);
  fs.mkdirSync(temp);
  git('init', '-q', '-b', 'main');
  write('tools/ci/prepare_godot.sh', fs.readFileSync(path.join(root, 'tools/ci/prepare_godot.sh')));
  write('godot/project.godot', 'config_version=5\n');
  write('godot/ui/a.png', 'A1');
  write('godot/ui/b.png', 'B1');
  write('godot/ui/b.png.import', 'tracked settings for b\n');
  write('godot/battle/battle.gd', 'extends Node\n');
  write('godot/battle/battle.gd.uid', 'uid://tracked_battle\n');
  write('godot/fx/test/t.png', 'hidden by the temporary .gdignore');
  git('add', '-A');
  git('commit', '-qm', 'fixture');
  const bin = path.join(tmp, 'bin');
  fs.mkdirSync(bin);
  fs.writeFileSync(path.join(bin, 'fake_godot.js'), FAKE_GODOT);
  fs.writeFileSync(path.join(bin, 'godot'), '#!/bin/sh\nexec node "' + slash(path.join(bin, 'fake_godot.js')) + '" "$@"\n', { mode: 0o755 });
  return slash(path.join(bin, 'godot'));
}

const GODOT = fixture();

function prepare(args, env = {}) {
  fs.writeFileSync(fakeLog, '');
  fs.writeFileSync(outputFile, '');
  const r = spawnSync(bash, ['tools/ci/prepare_godot.sh', ...args], {
    cwd: repo, encoding: 'utf8', timeout: 60000,
    env: { ...process.env, GODOT, RUNNER_TEMP: slash(temp), GITHUB_STEP_SUMMARY: slash(summaryFile), GITHUB_OUTPUT: slash(outputFile),
      MERGED_TREE: TREE, FAKE_LOG: slash(fakeLog), ...env },
  });
  assert.ifError(r.error);
  const reimported = (/import reimported=(\d+)/.exec(fs.readFileSync(fakeLog, 'utf8')) || [])[1];
  return { status: r.status, out: r.stdout + r.stderr, output: fs.readFileSync(outputFile, 'utf8'),
    reimported: reimported === undefined ? null : Number(reimported) };
}

// The state Prepare Godot starts from: the merged tree with no import state.
function reset() {
  fs.rmSync(path.join(repo, 'godot/.godot'), { recursive: true, force: true });
  for (const file of git('ls-files', '--others', '--', 'godot/**/*.import', 'godot/**/*.uid').split('\n').filter(Boolean)) {
    fs.rmSync(path.join(repo, file));
  }
}

// The same GNU tar the script uses (Git's bash on Windows, never System32 bsdtar).
function gnuTar(cwd, ...args) {
  const r = spawnSync(bash, ['-c', 'tar "$@"', 'tar', ...args], { cwd, encoding: 'utf8', timeout: 20000 });
  assert.equal(r.status, 0, r.stdout + r.stderr);
}

function pack() {
  fs.rmSync(path.join(temp, 'ci-godot-bin'), { recursive: true, force: true });
  const r = prepare(['pack']);
  assert.equal(r.status, 0, r.out);
  assert.equal(fs.readFileSync(path.join(temp, 'ci-godot-tree'), 'utf8').trim(), TREE);
  return fs.readFileSync(cache);
}

// An archive in the pack layout that stops partway through its last member, after a stale import, a stray file in
// godot/.godot and a stale untracked .import sidecar have already unpacked.
function truncatedArchive() {
  const src = path.join(tmp, 'trunc-src');
  fs.rmSync(src, { recursive: true, force: true });
  const put = (rel, data) => { fs.mkdirSync(path.dirname(path.join(src, rel)), { recursive: true }); fs.writeFileSync(path.join(src, rel), data); };
  put('godot/.godot/imported/ui_a.png.ctex', 'stale bytes from a damaged cache');
  put('godot/.godot/debris_4086.bin', 'debris');
  put('godot/ui/a.png.import', 'uid="uid://stale4086"\n');
  put('godot/.godot/zz_big.bin', Buffer.alloc(64 * 1024, 7));
  const whole = path.join(tmp, 'trunc-whole.tar');
  gnuTar(src, '--force-local', '-cf', slash(whole), 'godot/.godot/imported/ui_a.png.ctex', 'godot/.godot/debris_4086.bin',
    'godot/ui/a.png.import', 'godot/.godot/zz_big.bin');
  const bytes = fs.readFileSync(whole);
  return bytes.subarray(0, bytes.length - 40 * 1024);
}

// A whole archive with no godot/.godot/imported: an empty or foreign cache.
function markerlessArchive() {
  const src = path.join(tmp, 'empty-src');
  fs.rmSync(src, { recursive: true, force: true });
  fs.mkdirSync(path.join(src, 'godot/.godot/editor'), { recursive: true });
  fs.writeFileSync(path.join(src, 'godot/.godot/debris_4086.bin'), 'debris');
  const file = path.join(tmp, 'markerless.tar');
  gnuTar(src, '--force-local', '-cf', slash(file), 'godot/.godot');
  return fs.readFileSync(file);
}

function keyUnchanged() {
  const r = prepare(['key']);
  assert.equal(r.status, 0, r.out);
  const key = r.out.trim();
  assert.match(key, /^godot-import-exact-v1-[0-9a-f]{40}-[0-9a-f]{40}-[0-9a-f]{64}$/, 'the production namespace and shape');
  const engine = crypto.createHash('sha256').update(fs.readFileSync(path.join(tmp, 'bin/godot'))).digest('hex');
  assert.equal(key, `godot-import-exact-v1-${git('rev-parse', 'HEAD:godot')}-${git('hash-object', 'tools/ci/prepare_godot.sh')}-${engine}`);
  // The key branch is the same text as before issue 4086, so the derivation cannot drift with this change.
  const script = fs.readFileSync(path.join(root, 'tools/ci/prepare_godot.sh'), 'utf8');
  assert.ok(script.includes([
    '  key)',
    "    # Git's tree includes names, contents and modes, including settings, assets, scripts and UIDs.",
    '    # Include the actual engine and this script (import options and cache layout) in the exact key.',
    '    project=$(git rev-parse HEAD:godot)',
    '    recipe=$(git hash-object "$0")',
    '    engine=$(sha256sum < "$GODOT")',
    "    printf 'godot-import-exact-v1-%s-%s-%s\\n' \"$project\" \"$recipe\" \"${engine%% *}\"",
    '    ;;',
  ].join('\n')), 'the key branch of prepare_godot.sh is unchanged');
  // Prepare Godot still restores and saves only that exact key: no restore-keys fallback.
  const checks = fs.readFileSync(path.join(root, '.github/workflows/checks.yml'), 'utf8').replace(/\r\n/g, '\n');
  const engineJob = checks.split('\n  godot-prepare:\n')[1].split('\n  standing-checks:')[0];
  assert.match(engineJob, /key=\$\(sh tools\/ci\/prepare_godot\.sh key\)/);
  assert.match(engineJob, /name: Restore only an exact import cache\n +id: assets\n +uses: actions\/cache\/restore@v4\n +with:\n +path: \$\{\{ runner\.temp \}\}\/ci-import\.tar\n +key: \$\{\{ steps\.asset-key\.outputs\.key \}\}\n +- name:/);
  assert.match(engineJob, /Save a validated import cache on main or on the branch\n +if: steps\.assets\.outputs\.cache-hit != 'true'\n +uses: actions\/cache\/save@v4\n +with:\n +path: \$\{\{ runner\.temp \}\}\/ci-import\.tar\n +key: \$\{\{ steps\.asset-key\.outputs\.key \}\}\n/);
  assert.doesNotMatch(engineJob, /restore-keys/);
  console.log('PASS exact key: same derivation, text and godot-import-exact-v1- namespace; restore and save stay exact-key only');
}

function coldThenExact() {
  const cold = prepare(['import', 'false']);
  assert.equal(cold.status, 0, cold.out);
  assert.match(cold.out, /Asset import: cache miss, \d+ s, exit 0/);
  assert.equal(cold.output, 'hit=miss\n');
  assert.equal(cold.reimported, 2, 'a.png and b.png import; fx/test stays hidden');
  const valid = pack();
  reset();
  fs.writeFileSync(cache, valid);
  const exact = prepare(['import', 'true']);
  assert.equal(exact.status, 0, exact.out);
  assert.match(exact.out, /Asset import: cache exact, \d+ s, exit 0/);
  assert.doesNotMatch(exact.out, /::warning::/);
  assert.equal(exact.output, 'hit=exact\n');
  assert.equal(exact.reimported, 0, 'an exact restore reimports nothing');
  assert.match(fs.readFileSync(summaryFile, 'utf8'), /Asset import: cache exact/);
  console.log('PASS valid archive: cold miss imports 2, a packed archive restores as an exact hit and reimports 0');
  return valid;
}

function damaged(valid) {
  const cases = [
    ['truncated', truncatedArchive()],
    ['corrupt', Buffer.from('not a tar archive at all')],
    ['no godot/.godot/imported', markerlessArchive()],
    ['evicted', null],
  ];
  for (const [name, bytes] of cases) {
    reset();
    if (bytes) fs.writeFileSync(cache, bytes); else fs.rmSync(cache, { force: true });
    const r = prepare(['import', 'true']);
    assert.equal(r.status, 0, name + ': ' + r.out);
    assert.match(r.out, /::warning::Prepare Godot: the exact import cache would not unpack \(truncated, damaged or no godot\/\.godot\/imported\), so this run imports cold\./, name);
    assert.match(r.out, /Asset import: cache damaged \(imported cold\), \d+ s, exit 0/, name);
    assert.equal(r.output, 'hit=damaged\n', name);
    assert.equal(r.reimported, 2, name + ': a genuine cold import of every asset');
    assert.ok(!fs.existsSync(path.join(repo, 'godot/.godot/debris_4086.bin')), name + ': no partial godot/.godot debris');
    assert.ok(!fs.existsSync(path.join(repo, 'godot/.godot/zz_big.bin')), name + ': no partly written file');
    assert.equal(fs.readFileSync(path.join(repo, 'godot/.godot/imported/ui_a.png.ctex'), 'utf8'), 'imported:A1', name + ': fresh import, not stale bytes');
    assert.match(fs.readFileSync(path.join(repo, 'godot/ui/a.png.import'), 'utf8'), /uid:\/\/fresh/, name + ': no stale sidecar');
    assert.equal(fs.readFileSync(path.join(repo, 'godot/ui/b.png.import'), 'utf8'), 'tracked settings for b\n', name + ': tracked .import kept');
    assert.equal(fs.readFileSync(path.join(repo, 'godot/battle/battle.gd.uid'), 'utf8'), 'uid://tracked_battle\n', name + ': tracked .uid kept');
    assert.ok(!fs.existsSync(path.join(repo, 'godot/fx/test/.gdignore')), name + ': the temporary .gdignore is removed');
    assert.equal(git('status', '--porcelain', '--untracked-files=no'), '', name + ': no tracked file changed');
  }
  // A recovered run packs a cache that restores exactly next time.
  const recovered = pack();
  reset();
  fs.writeFileSync(cache, recovered);
  const next = prepare(['import', 'true']);
  assert.equal(next.status, 0, next.out);
  assert.equal(next.output, 'hit=exact\n');
  assert.equal(next.reimported, 0);
  assert.equal(recovered.length, valid.length, 'the recovered pack has the same layout as a cold one');
  // A failed import fails the same way after a damaged restore as on a miss: recovery never hides a real failure.
  reset();
  const failMiss = prepare(['import', 'false'], { FAKE_IMPORT_FAIL: '1' });
  reset();
  fs.writeFileSync(cache, truncatedArchive());
  const failDamaged = prepare(['import', 'true'], { FAKE_IMPORT_FAIL: '1' });
  for (const run of [failMiss, failDamaged]) {
    assert.notEqual(run.status, 0);
    assert.match(run.out, /ERROR: fake import failure/);
  }
  assert.equal(failDamaged.status, failMiss.status);
  console.log('PASS damaged archives: truncated, corrupt, marker-less and evicted caches warn, wipe partial state, import cold ' +
    'and pass; tracked files kept; the recovered pack restores exactly; import failures still fail');
}

try {
  keyUnchanged();
  const valid = coldThenExact();
  damaged(valid);
  console.log('PASS prepare_godot_recovery_4086_tests: exact key unchanged, valid restore, damaged-archive cold recovery');
} finally {
  fs.rmSync(tmp, { recursive: true, force: true });
}
