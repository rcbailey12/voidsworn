'use strict';
// Issue 3975 (Phase 1A): proves the non-required Godot import cache shadow (tools/ci/import_shadow.js and .sh, the
// godot-import-shadow job in checks.yml) is keyed, isolated and fail-safe, without Godot or the network:
//   1. the import-inputs key ignores .gd-only edits and changes for assets, .import settings, project.godot, the prep
//      script and the engine (pure rows and a real Git fixture);
//   2. a modified PNG under a cached key changes the key, a prefix restore reimports it and matches a cold import, a lazy
//      importer that trusts the stale cache is caught by the byte comparison, and ci-godot-tree == MERGED_TREE stays;
//   3. a miss, an evicted archive or a damaged archive falls back to the cold import with the same exit and verdict;
//   4. the job stays outside All checks and never writes Prepare Godot's artifact; select_checks.js names both defaults.
// Issue 4086 adds: load pass with differing bytes never reads "yes"; missing, extra and incomplete comparisons; the
// clean-control envelope (glb node_ids, a few BC7 blocks, their dest_md5) never hides a stale asset; truncated and
// marker-less archives fall back to a cold import with no partial godot/.godot debris.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const zlib = require('node:zlib');
const { spawnSync, execFileSync } = require('node:child_process');
const shadow = require('../../../tools/ci/import_shadow.js');

const root = path.resolve(__dirname, '../../..');
const bash = process.platform === 'win32' ? path.join(process.env.ProgramFiles, 'Git/bin/bash.exe') : 'bash';
const slash = p => p.split(path.sep).join('/');
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'import-shadow-3975-'));
const blob = c => c.repeat(40);
const ENGINE = 'e'.repeat(64);
const RECIPE = { 'tools/ci/prepare_godot.sh': blob('1'), 'tools/ci/import_shadow.sh': blob('2'), 'tools/ci/import_shadow.js': blob('3') };

function keysPure() {
  const base = [
    ['100644', blob('a'), 'godot/project.godot'],
    ['100644', blob('b'), 'godot/ships/hull.glb'],
    ['100644', blob('c'), 'godot/ui/icon.png'],
    ['100644', blob('d'), 'godot/ui/icon.png.import'],
    ['100644', blob('e'), 'godot/ui/crest.svg'],
    ['100644', blob('f'), 'godot/audio/hit.ogg'],
    ['100644', blob('0'), 'godot/audio/boom.wav'],
    ['100644', blob('1'), 'godot/battle/battle.gd'],
    ['100644', blob('2'), 'godot/battle/battle.gd.uid'],
    ['100644', blob('3'), 'godot/battle/battle.tscn'],
    ['100644', blob('4'), 'godot/rules/test/saved/records/r1.json.br'],
    ['100644', blob('5'), 'godot/fx/test/out.png'],
    ['100644', blob('6'), 'godot/portraits/sheets/sheet.png'],
    ['100644', blob('7'), 'godot/fx/atlases/pilot/.gdignore'],
    ['100644', blob('8'), 'godot/fx/atlases/pilot/frame.png'],
    ['100644', blob('9'), 'godot/addons/ship_picture_export/plugin.cfg'],
  ].map(([mode, b, file]) => ({ mode, type: 'blob', blob: b, file }));
  const keys = (rows, extra = {}) => shadow.cacheKeys({ rows, projectTree: blob('9'), engine: ENGINE, recipeBlobs: RECIPE, ...extra });
  const swap = (file, b) => base.map(r => (r.file === file ? { ...r, blob: b } : r));
  const before = keys(base);
  assert.match(before.winner_key, /^godot-import-inputs-v1-e{16}-[a-f0-9]{16}-[a-f0-9]{64}$/);
  assert.ok(before.winner_key.startsWith(before.winner_prefix));
  assert.equal(before.loser_prefix, 'godot-import-headtree-v1-' + 'e'.repeat(16) + '-', 'the engine leads the Loser key');
  assert.match(before.loser_key, new RegExp('^godot-import-headtree-v1-e{16}-' + blob('9') + '-[a-f0-9]{16}$'));
  const selected = shadow.selectImportInputs(base).map(r => r.file);
  assert.deepEqual(selected, ['godot/addons/ship_picture_export/plugin.cfg', 'godot/audio/boom.wav', 'godot/audio/hit.ogg',
    'godot/fx/atlases/pilot/.gdignore', 'godot/project.godot', 'godot/ships/hull.glb', 'godot/ui/crest.svg', 'godot/ui/icon.png',
    'godot/ui/icon.png.import']);
  // Never inputs: scripts, their .uid files, scenes, saved data, the temporary .gdignore folders and tracked .gdignore folders.
  for (const file of ['godot/battle/battle.gd', 'godot/battle/battle.gd.uid', 'godot/battle/battle.tscn',
    'godot/rules/test/saved/records/r1.json.br', 'godot/fx/test/out.png', 'godot/portraits/sheets/sheet.png',
    'godot/fx/atlases/pilot/frame.png']) {
    assert.equal(keys(swap(file, blob('f'))).winner_key, before.winner_key, file + ' must not change the import-inputs key');
  }
  // Every import input changes the key, and keeps the prefix so the fallback still finds main's seed.
  for (const file of selected) {
    const after = keys(swap(file, blob('5')));
    assert.notEqual(after.winner_key, before.winner_key, file + ' must change the import-inputs key');
    assert.equal(after.winner_prefix, before.winner_prefix);
  }
  // A new asset, a removed asset and a renamed asset change it too. A mode change does as well.
  for (const rows of [[...base, { mode: '100644', type: 'blob', blob: blob('c'), file: 'godot/ui/icon2.png' }],
    base.filter(r => r.file !== 'godot/ships/hull.glb'),
    base.map(r => (r.file === 'godot/ui/crest.svg' ? { ...r, file: 'godot/ui/crest2.svg' } : r)),
    base.map(r => (r.file === 'godot/ui/crest.svg' ? { ...r, mode: '100755' } : r))]) {
    assert.notEqual(keys(rows).winner_key, before.winner_key);
  }
  // The prep script and the engine are in the Winner key and prefix: an older recipe or engine is never restored.
  const recipe = keys(base, { recipeBlobs: { ...RECIPE, 'tools/ci/prepare_godot.sh': blob('a') } });
  const engine = keys(base, { engine: 'f'.repeat(64) });
  for (const changed of [recipe, engine]) {
    assert.notEqual(changed.winner_key, before.winner_key);
    assert.notEqual(changed.winner_prefix, before.winner_prefix);
    assert.notEqual(changed.loser_key, before.loser_key);
  }
  // The Loser's one prefix line falls back across recipes (as Prepare Godot's key would) but never across engines.
  assert.equal(recipe.loser_prefix, before.loser_prefix, 'a recipe change keeps the Loser prefix');
  assert.notEqual(engine.loser_prefix, before.loser_prefix, 'another engine never matches the Loser prefix');
  assert.ok(!before.loser_key.startsWith(engine.loser_prefix));
  // A .gd-only edit gives a new HEAD:godot tree: the Loser key changes, the Winner key does not.
  assert.notEqual(keys(base, { projectTree: blob('8') }).loser_key, before.loser_key);
  assert.equal(keys(base, { projectTree: blob('8') }).winner_key, before.winner_key);
  assert.throws(() => keys(base, { engine: '' }), /engine/);
  assert.throws(() => keys(base, { projectTree: 'nope' }), /projectTree/);
  assert.equal(shadow.parseLsTree('100644 blob ' + blob('a') + '\tgodot/a b.png\0')[0].file, 'godot/a b.png');
  console.log('PASS import-inputs key: .gd, .uid, scene and data edits keep it; asset, .import, project.godot, plugin, recipe and engine edits change it');
}

// ---- A real Git fixture with a fake engine that imports the way Godot does: a source checksum per import. ----
const repo = path.join(tmp, 'repo');
const temp = path.join(tmp, 'runner');
const fakeLog = path.join(tmp, 'fake.log');
fs.mkdirSync(temp);
const write = (rel, data) => {
  const file = path.join(repo, rel);
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, data);
};
const git = (...args) => execFileSync('git', ['-c', 'user.name=CI Fixture', '-c', 'user.email=ci@example.invalid',
  '-c', 'commit.gpgsign=false', '-c', 'core.autocrlf=false', ...args], { cwd: repo, encoding: 'utf8', timeout: 20000 }).trim();
const FAKE_GODOT = `'use strict';
const fs = require('fs'), path = require('path'), crypto = require('crypto');
const args = process.argv.slice(2);
const sum = f => crypto.createHash('sha256').update(fs.readFileSync(f)).digest('hex');
const log = line => fs.appendFileSync(process.env.FAKE_LOG, line + '\\n');
if (args.includes('--import')) {
  if (process.env.FAKE_IMPORT_FAIL) { console.log('ERROR: fake import failure'); process.exit(1); }
  const out = 'godot/.godot/imported';
  fs.mkdirSync(out, { recursive: true });
  fs.mkdirSync('godot/.godot/editor', { recursive: true });
  // Godot rewrites these every run: the comparison must ignore them.
  fs.writeFileSync('godot/.godot/uid_cache.bin', String(Math.random()));
  fs.writeFileSync('godot/.godot/editor/filesystem_cache10', String(Math.random()));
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
      const known = fs.existsSync(md5);
      if (!(process.env.FAKE_LAZY && known) && (!known || fs.readFileSync(md5, 'utf8') !== want)) {
        fs.writeFileSync(out + '/' + name + '.ctex', 'imported:' + fs.readFileSync(full, 'utf8'));
        fs.writeFileSync(md5, want);
        reimported++;
      }
      if (!fs.existsSync(full + '.import')) fs.writeFileSync(full + '.import', 'uid="uid://' + Math.random() + '"\\n');
    }
  };
  walk('godot');
  log('import reimported=' + reimported);
  process.exit(0);
}
if (args.includes('--script')) {
  log('load');
  console.log('load all: 3 scripts, 0 scenes, 0 failed');
  process.exit(process.env.FAKE_LOAD_FAIL ? 1 : 0);
}
process.exit(3);
`;

function fixture() {
  fs.mkdirSync(repo);
  git('init', '-q', '-b', 'main');
  for (const file of ['tools/ci/import_shadow.js', 'tools/ci/import_shadow.sh', 'tools/ci/prepare_godot.sh', 'godot/tools/ci/check_godot_log.sh']) {
    write(file, fs.readFileSync(path.join(root, file)));
  }
  write('godot/project.godot', 'config_version=5\n');
  write('godot/ui/a.png', 'A1');
  write('godot/ui/b.png', 'B1');
  write('godot/battle/battle.gd', 'extends Node\n');
  write('godot/fx/test/t.png', 'hidden by the temporary .gdignore');
  write('godot/ui/b.png.import', 'tracked settings for b\n');
  git('add', '-A');
  git('commit', '-qm', 'fixture');
  const bin = path.join(tmp, 'bin');
  fs.mkdirSync(bin);
  fs.writeFileSync(path.join(bin, 'fake_godot.js'), FAKE_GODOT);
  fs.writeFileSync(path.join(bin, 'godot'), '#!/bin/sh\nexec node "' + slash(path.join(bin, 'fake_godot.js')) + '" "$@"\n', { mode: 0o755 });
  return slash(path.join(bin, 'godot'));
}

const GODOT = fixture();
const baseline = path.join(tmp, 'baseline');
const tarOf = arm => slash(path.join(temp, `shadow-${arm}.tar`));

function arm(name, flag, matched, env = {}) {
  fs.writeFileSync(fakeLog, '');
  const r = spawnSync(bash, ['tools/ci/import_shadow.sh', 'arm', name, tarOf(name), flag, matched], {
    cwd: repo, encoding: 'utf8', timeout: 60000,
    env: { ...process.env, GODOT, RUNNER_TEMP: slash(temp), SHADOW_BASELINE: slash(baseline), FAKE_LOG: slash(fakeLog),
      SHADOW_CLOCK: '', SHADOW_PACK: '0', GITHUB_OUTPUT: '', GITHUB_STEP_SUMMARY: '', ...env },
  });
  assert.ifError(r.error);
  const json = JSON.parse(fs.readFileSync(path.join(temp, `shadow-${name}.json`), 'utf8'));
  const reimported = (/import reimported=(\d+)/.exec(fs.readFileSync(fakeLog, 'utf8')) || [])[1];
  return { status: r.status, out: r.stdout + r.stderr, json, reimported: reimported === undefined ? null : Number(reimported) };
}

// The cold baseline: what Prepare Godot uploads for this tree (a miss is exactly its cold import).
function coldBaseline() {
  fs.rmSync(baseline, { recursive: true, force: true });
  fs.mkdirSync(baseline);
  const cold = arm('winner', '', '');
  assert.equal(cold.status, 0, cold.out);
  fs.cpSync(path.join(repo, 'godot/.godot'), path.join(baseline, 'godot/.godot'), { recursive: true });
  return cold;
}

function repoKeys() {
  return shadow.keysFromRepo(ENGINE, repo);
}

function armKeys() {
  for (const name of ['winner', 'loser']) {
    const output = path.join(temp, 'out-' + name);
    const r = spawnSync(bash, ['tools/ci/import_shadow.sh', 'keys', name], { cwd: repo, encoding: 'utf8', timeout: 20000,
      env: { ...process.env, GODOT, GITHUB_OUTPUT: slash(output) } });
    assert.equal(r.status, 0, r.stdout + r.stderr);
    const values = Object.fromEntries(fs.readFileSync(output, 'utf8').trim().split('\n').map(l => l.split(/=(.*)/s).slice(0, 2)));
    const engine = require('node:crypto').createHash('sha256').update(fs.readFileSync(GODOT)).digest('hex');
    const want = shadow.keysFromRepo(engine, repo);
    assert.equal(values.arm, name);
    assert.equal(values.key, want[name + '_key']);
    assert.equal(values.prefix, want[name + '_prefix']);
    assert.ok(values.key.startsWith(values.prefix));
  }
  const bad = spawnSync(bash, ['tools/ci/import_shadow.sh', 'keys', 'other'], { cwd: repo, encoding: 'utf8',
    env: { ...process.env, GODOT, GITHUB_OUTPUT: '' } });
  assert.notEqual(bad.status, 0, 'an unknown arm is refused');
  console.log('PASS arm keys: the matrix leg gets its own exact and prefix values, both engine-scoped');
}

function missAndExact() {
  const cold = coldBaseline();
  assert.equal(cold.json.hit, 'miss');
  assert.equal(cold.reimported, 2, 'a.png and b.png import; fx/test stays hidden by the temporary .gdignore');
  assert.ok(!fs.existsSync(path.join(repo, 'godot/fx/test/.gdignore')), 'the temporary .gdignore is removed again');
  assert.equal(git('status', '--porcelain', '--untracked-files=no'), '', 'no tracked file changes');
  // Seed as main would, then restore that exact key.
  const seed = arm('winner', '', '', { SHADOW_PACK: '1' });
  assert.equal(seed.status, 0, seed.out);
  assert.ok(fs.existsSync(tarOf('winner')), 'main packs a validated import for the seed');
  const exact = arm('winner', 'true', repoKeys().winner_key);
  assert.equal(exact.status, 0, exact.out);
  assert.equal(exact.json.hit, 'exact');
  assert.equal(exact.reimported, 0, 'an exact hit reimports nothing');
  assert.equal(exact.json.load, 'pass');
  assert.equal(exact.json.comparison.byte_exact, true, JSON.stringify(exact.json.comparison));
  assert.equal(exact.json.comparison.compared, 4, 'two .ctex and two .md5 files; uid_cache.bin and filesystem_cache10 are excluded');
  // finalize wrote the explicit verdict fields beside the raw result.
  for (const [key, want] of [['load_ok', true], ['comparison_complete', true], ['missing_files', 0], ['extra_files', 0],
    ['byte_diff_count', 0], ['byte_exact', true], ['within_clean_envelope', true], ['baseline_agreement', 'yes'], ['damaged_archive', false]]) {
    assert.equal(exact.json[key], want, key);
  }
  assert.match(exact.out, /Shadow winner verdict: load_ok true, comparison_complete true, byte_exact true, within_clean_envelope true, baseline_agreement yes/);
  assert.equal(fs.readFileSync(path.join(repo, 'godot/ui/b.png.import'), 'utf8'), 'tracked settings for b\n',
    'the tracked .import file wins over the cached copy');
  console.log('PASS miss then exact: cold import of 2, exact hit reimports 0, imported bytes identical, tracked .import kept');
}

function spoofing() {
  // Seed from the current tree, keep the archive aside (an arm deletes the other arm's archive), then edit one PNG.
  const before = repoKeys();
  const seed = arm('winner', '', '', { SHADOW_PACK: '1' });
  assert.equal(seed.status, 0, seed.out);
  const stale = path.join(tmp, 'stale-seed.tar');
  fs.copyFileSync(tarOf('winner'), stale);
  write('godot/ui/a.png', 'A2 spoofed');
  git('commit', '-qam', 'modified png');
  const after = repoKeys();
  assert.notEqual(after.winner_key, before.winner_key, 'a modified PNG changes the import-inputs key');
  assert.equal(after.winner_prefix, before.winner_prefix, 'so the old seed is only a prefix match');
  write('godot/battle/battle.gd', 'extends Node2D\n');
  git('commit', '-qam', 'script only');
  assert.equal(repoKeys().winner_key, after.winner_key, 'a .gd-only commit keeps the import-inputs key');
  assert.notEqual(repoKeys().loser_key, after.loser_key, 'and changes the HEAD:godot key');
  write('godot/battle/battle.gd.uid', 'uid://untracked\n');
  assert.equal(repoKeys().winner_key, after.winner_key, 'an untracked .uid sidecar is not an input');
  fs.rmSync(path.join(repo, 'godot/battle/battle.gd.uid'));
  coldBaseline();
  fs.copyFileSync(stale, tarOf('winner'));
  const prefix = arm('winner', 'false', before.winner_key);
  assert.equal(prefix.status, 0, prefix.out);
  assert.equal(prefix.json.hit, 'prefix');
  assert.equal(prefix.json.matched_key, before.winner_key);
  assert.equal(prefix.reimported, 1, 'only the modified PNG reimports');
  assert.equal(prefix.json.comparison.byte_exact, true, 'a prefix restore matches the cold import byte for byte');
  assert.equal(prefix.json.baseline_agreement, 'yes');
  // An importer that trusted the stale cache would ship old bytes while load_all still passes: the comparison catches it,
  // warns, and the verdict is no (issue 4086: before, a passing load printed yes here).
  fs.copyFileSync(stale, tarOf('winner'));
  const lazy = arm('winner', 'false', before.winner_key, { FAKE_LAZY: '1' });
  assert.equal(lazy.json.load, 'pass');
  assert.equal(lazy.json.comparison.byte_diff_count, 2, JSON.stringify(lazy.json.comparison));
  assert.deepEqual(lazy.json.comparison.byte_diff_by_ext, { '.ctex': 1, '.md5': 1 });
  assert.equal(lazy.json.byte_exact, false);
  assert.equal(lazy.json.within_clean_envelope, false, 'a stale import is never within the clean envelope');
  assert.equal(lazy.json.baseline_agreement, 'no');
  assert.match(lazy.out, /::warning::Shadow winner: imported bytes differ from Prepare Godot's import: 2 byte diffs, 0 missing, 0 extra/);
  assert.ok(lazy.json.comparison.byte_diff_sample.includes('godot/.godot/imported/ui_a.png.ctex'), lazy.json.comparison.byte_diff_sample.join());
  const table = shadow.main(['summary', 'winner'], { RUNNER_TEMP: temp });
  assert.match(table, /\| Winner \(import-inputs key \+ prefix\) \| prefix \| [0-9]+ \| [0-9]+ \| true \| true \| false \| false \| no \| 2 \/ 2 \/ 0 \/ 0 \|/);
  console.log('PASS stale-PNG spoofing: new key, prefix restore reimports 1 and matches cold, a stale import reads no with load_all passing');
}

// The same GNU tar the scripts use (Git's bash on Windows, never System32 bsdtar).
function gnuTar(cwd, ...args) {
  const r = spawnSync(bash, ['-c', 'tar "$@"', 'tar', ...args], { cwd, encoding: 'utf8', timeout: 20000 });
  assert.equal(r.status, 0, r.stdout + r.stderr);
}

// Issue 4086: a tar archive that stops partway through a member, after unpacking a stale .ctex, a stray file in
// godot/.godot and a stale untracked .import sidecar. tar fails, and none of that may survive into the cold import.
function truncatedArchive(file) {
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
  fs.writeFileSync(file, bytes.subarray(0, bytes.length - 40 * 1024), 'binary');
}

function noDebris(label) {
  assert.ok(!fs.existsSync(path.join(repo, 'godot/.godot/debris_4086.bin')), label + ': no partial godot/.godot debris');
  assert.ok(!fs.existsSync(path.join(repo, 'godot/.godot/zz_big.bin')), label + ': no partly written file');
  assert.doesNotMatch(fs.readFileSync(path.join(repo, 'godot/ui/a.png.import'), 'utf8'), /stale4086/, label + ': no stale sidecar');
}

function fallback() {
  const cold = arm('loser', '', '');
  // The cache said exact but the archive is gone (evicted after lookup): cold import, same verdict.
  fs.rmSync(tarOf('loser'), { force: true });
  const evicted = arm('loser', 'true', 'godot-import-headtree-v1-gone');
  // A damaged archive: one warning, then the same cold import.
  fs.writeFileSync(tarOf('loser'), 'not a tar archive');
  const damaged = arm('loser', 'false', 'godot-import-headtree-v1-old');
  // A truncated archive that unpacked part of its contents before tar failed.
  truncatedArchive(tarOf('loser'));
  const truncated = arm('loser', 'true', 'godot-import-headtree-v1-cut');
  noDebris('truncated shadow archive');
  // A whole archive that holds no godot/.godot/imported (an empty or foreign cache) is not a restore either.
  const empty = path.join(tmp, 'empty-src');
  fs.mkdirSync(path.join(empty, 'godot/.godot/editor'), { recursive: true });
  fs.writeFileSync(path.join(empty, 'godot/.godot/debris_4086.bin'), 'debris');
  gnuTar(empty, '--force-local', '-cf', tarOf('loser'), 'godot/.godot');
  const noMarker = arm('loser', 'true', 'godot-import-headtree-v1-empty');
  noDebris('archive without godot/.godot/imported');
  for (const run of [cold, evicted, damaged, truncated, noMarker]) {
    assert.equal(run.status, 0, run.out);
    assert.equal(run.json.hit, 'miss');
    assert.equal(run.json.matched_key, '');
    assert.equal(run.reimported, 2, 'a miss imports everything');
    assert.equal(run.json.load, 'pass');
    assert.equal(run.json.comparison.byte_exact, true);
    assert.equal(run.json.baseline_agreement, 'yes');
  }
  for (const run of [cold, evicted]) assert.equal(run.json.damaged_archive, false);
  for (const run of [damaged, truncated, noMarker]) {
    assert.equal(run.json.damaged_archive, true);
    assert.match(run.out, /::warning::Shadow loser: the restored cache would not unpack \(truncated, damaged or no godot\/\.godot\/imported\), so this arm imports cold\./);
  }
  assert.match(shadow.main(['summary', 'loser'], { RUNNER_TEMP: temp }), /\| Cheap-Test Loser \(HEAD:godot \+ prefix\) \| miss \(damaged archive\) \|/);
  // A failed import or load fails the arm the same way on a miss and on a cache hit, like Prepare Godot.
  arm('loser', '', '', { SHADOW_PACK: '1' });
  const seedTar = path.join(tmp, 'loser-seed.tar');
  fs.copyFileSync(tarOf('loser'), seedTar);
  const failMiss = arm('loser', '', '', { FAKE_IMPORT_FAIL: '1' });
  fs.copyFileSync(seedTar, tarOf('loser'));
  const failHit = arm('loser', 'true', 'godot-import-headtree-v1-x', { FAKE_IMPORT_FAIL: '1' });
  for (const run of [failMiss, failHit]) {
    assert.notEqual(run.status, 0);
    assert.equal(run.json.import, 'fail');
    assert.equal(run.json.import_exit, 1);
    assert.equal(run.json.load, 'not run (import failed)');
  }
  assert.equal(failMiss.status, failHit.status);
  const loadFail = arm('loser', '', '', { FAKE_LOAD_FAIL: '1', SHADOW_PACK: '1' });
  assert.notEqual(loadFail.status, 0);
  assert.equal(loadFail.json.load, 'fail');
  assert.ok(!fs.existsSync(tarOf('loser')), 'a failed arm never packs a seed');
  const usage = spawnSync(bash, ['tools/ci/import_shadow.sh', 'arm', 'other', 'x'], { cwd: repo, encoding: 'utf8' });
  assert.equal(usage.status, 2);
  console.log('PASS fallback: miss, evicted, damaged, truncated and marker-less archives import cold with no debris; failures match on hit and miss');
}

// Issue 4086: a comparison that cannot see both imports is incomplete, never a match and never yes.
function incomplete() {
  const nowhere = path.join(tmp, 'no-baseline');
  fs.mkdirSync(nowhere, { recursive: true });
  const run = arm('winner', '', '', { SHADOW_BASELINE: slash(nowhere) });
  assert.equal(run.status, 0, 'the arm itself still imports and loads');
  assert.equal(run.json.comparison.comparison_complete, false);
  assert.deepEqual(run.json.comparison.incomplete_reasons, ['baseline has no godot/.godot/imported']);
  assert.equal(run.json.byte_exact, false);
  assert.equal(run.json.baseline_agreement, 'incomplete');
  assert.match(run.out, /::warning::Shadow winner: the imported-bytes comparison is incomplete/);
  // An empty baseline import and an arm with no import are incomplete too, as pure comparisons.
  const empty = path.join(tmp, 'empty-import');
  fs.mkdirSync(path.join(empty, 'godot/.godot/imported'), { recursive: true });
  assert.deepEqual(shadow.compareTrees(empty, repo).incomplete_reasons, ['baseline import is empty']);
  const noArm = shadow.compareTrees(baseline, nowhere);
  assert.equal(noArm.comparison_complete, false);
  assert.deepEqual(noArm.incomplete_reasons, ['arm has no godot/.godot/imported']);
  assert.equal(noArm.missing_files, 4, 'every baseline file is still counted as missing');
  assert.equal(noArm.within_clean_envelope, false);
  // A comparison that crashed leaves {} in the arm JSON: finalize reads it as incomplete.
  const raw = path.join(tmp, 'crashed.json');
  fs.writeFileSync(raw, JSON.stringify({ label: 'Winner', arm: 'winner', hit: 'exact', load: 'pass', comparison: {} }));
  assert.match(shadow.main(['finalize', raw]), /comparison_complete false.*baseline_agreement incomplete/);
  const done = JSON.parse(fs.readFileSync(raw, 'utf8'));
  assert.equal(done.baseline_agreement, 'incomplete');
  assert.equal(done.byte_exact, false);
  assert.equal(done.byte_diff_count, null);
  console.log('PASS incomplete comparison: a missing or empty import and a crashed comparison read incomplete, never yes');
}

// ---- Issue 4086: the clean-control envelope on Godot-named files (no engine needed) ----
const HEX = c => c.repeat(32);
function gst2(blocks, seed = 1) {
  const header = Buffer.alloc(52);
  header.write('GST2', 0, 'latin1');
  header.writeUInt32LE(1, 4);
  header.writeUInt16LE(blocks * 4, 40);
  header.writeUInt16LE(4, 42);
  const data = Buffer.alloc(blocks * 16);
  for (let i = 0; i < data.length; i++) data[i] = (i * 31 + seed) & 255;
  return Buffer.concat([header, data]);
}
function rscc(payload, blockSize = 64) {
  const frames = [];
  for (let at = 0; at < payload.length; at += blockSize) frames.push(zlib.zstdCompressSync(payload.subarray(at, at + blockSize)));
  const head = Buffer.alloc(16 + 4 * frames.length);
  head.write('RSCC', 0, 'latin1');
  head.writeUInt32LE(2, 4);
  head.writeUInt32LE(blockSize, 8);
  head.writeUInt32LE(payload.length, 12);
  frames.forEach((f, i) => head.writeUInt32LE(f.length, 16 + 4 * i));
  return Buffer.concat([head, ...frames]);
}
function scenePayload(ids, body = 'mesh arrays and materials') {
  const key = Buffer.concat([Buffer.from([9, 0, 0, 0]), Buffer.from('node_ids\0', 'latin1')]);
  const value = Buffer.alloc(8 + 4 * ids.length);
  value.writeUInt32LE(32, 0);
  value.writeUInt32LE(ids.length, 4);
  ids.forEach((id, i) => value.writeUInt32LE(id, 8 + 4 * i));
  return Buffer.concat([Buffer.from('RSRC' + body.repeat(20), 'latin1'), key, value, Buffer.from('conn_count RSRC', 'latin1')]);
}
const sidecar = (source, dest) => `source_md5="${source}"\ndest_md5="${require('node:crypto').createHash('md5').update(dest).digest('hex')}"\n`;

function envelopeRoots(name, entries) {
  const roots = {};
  for (const side of ['baseline', 'arm']) {
    roots[side] = path.join(tmp, 'env-' + name, side);
    const dir = path.join(roots[side], 'godot/.godot/imported');
    fs.mkdirSync(dir, { recursive: true });
    for (const [file, sides] of Object.entries(entries)) if (sides[side] !== undefined) fs.writeFileSync(path.join(dir, file), sides[side]);
  }
  return shadow.compareTrees(roots.baseline, roots.arm);
}

// One import: its output on both sides and a .md5 sidecar per side (arm source_md5 may differ, as in a stale cache).
function importPair(stem, type, out, { armSource = HEX('a'), baseSource = HEX('a'), staleSidecar = false } = {}) {
  return {
    [`${stem}-${HEX('c')}${type}`]: out,
    [`${stem}-${HEX('c')}.md5`]: { baseline: sidecar(baseSource, out.baseline), arm: staleSidecar ? sidecar(armSource, out.baseline) : sidecar(armSource, out.arm) },
  };
}

function envelope() {
  const texA = gst2(400);
  const texB = Buffer.from(texA);
  texB[52 + 16 * 7] ^= 0xff;                     // one BC7 block of 400 differs (0.25 percent, under the 1 percent limit)
  // Node before 22.15 has no zstd (the PC's bundled Node 22.11): scenes then stay outside the envelope, never inside.
  const zstd = typeof zlib.zstdCompressSync === 'function';
  const rsccHeaderOnly = tag => {
    const b = Buffer.alloc(17);
    b.write('RSCC', 0, 'latin1');
    b.writeUInt32LE(2, 4);
    b.writeUInt32LE(64, 8);
    b[16] = tag;
    return b;
  };
  const sceneA = zstd ? rscc(scenePayload([0x1234, 0x5678])) : rsccHeaderOnly(1);
  const sceneB = zstd ? rscc(scenePayload([0x9abc, 0xdef0])) : rsccHeaderOnly(2);
  const clean = envelopeRoots('clean', {
    ...importPair('B16_23.jpg', '.bptc.ctex', { baseline: texA, arm: texB }),
    ...importPair('armor_plate.glb', '.scn', { baseline: sceneA, arm: sceneB }),
    ...importPair('hit.ogg', '.oggvorbisstr', { baseline: 'same audio', arm: 'same audio' }),
  });
  assert.equal(clean.byte_exact, false);
  assert.deepEqual(clean.byte_diff_by_ext, { '.md5': 2, '.bptc.ctex': 1, '.scn': 1 });
  assert.deepEqual(clean.byte_diff_by_source, { glb: 2, jpg: 2 });
  if (zstd) {
    assert.equal(clean.within_clean_envelope, true, clean.outside_envelope_sample.join('; '));
    assert.equal(shadow.armVerdict({ load: 'pass', comparison: clean }).baseline_agreement, 'within clean envelope');
  } else {
    assert.equal(clean.within_clean_envelope, false);
    assert.match(clean.outside_envelope_sample.join(), /zstd unavailable/);
  }
  // Each of these must stay outside the envelope.
  const outside = (name, entries, reason) => {
    const r = envelopeRoots(name, entries);
    assert.equal(r.within_clean_envelope, false, name);
    assert.equal(shadow.armVerdict({ load: 'pass', comparison: r }).baseline_agreement, 'no', name);
    assert.ok(r.outside_envelope_sample.some(s => reason.test(s)), name + ': ' + r.outside_envelope_sample.join('; '));
  };
  // Stale asset: the arm imported other source bytes, even though only one BC7 block differs.
  outside('stale-source', importPair('B16_23.jpg', '.bptc.ctex', { baseline: texA, arm: texB }, { armSource: HEX('b') }), /source_md5 differs/);
  // The arm's sidecar describes bytes it no longer has (a stale or damaged output under a current .md5).
  outside('stale-output', importPair('B16_23.jpg', '.bptc.ctex', { baseline: texA, arm: texB }, { staleSidecar: true }), /dest_md5 does not describe/);
  const many = Buffer.from(texA);
  for (let i = 0; i < 8; i++) many[52 + 16 * i * 40] ^= 0xff;    // 8 of 400 blocks (2 percent)
  outside('many-blocks', importPair('B16_23.jpg', '.bptc.ctex', { baseline: texA, arm: many }), /8 of 400 BC7 blocks differ \(limit 1%\)/);
  const header = Buffer.from(texB);
  header[40] ^= 1;
  outside('header', importPair('B16_23.jpg', '.bptc.ctex', { baseline: texA, arm: header }), /texture header differs/);
  outside('class', importPair('icon.webp', '.bptc.ctex', { baseline: texA, arm: texB }), /webp \.bptc\.ctex is not a proven clean-control class/);
  outside('audio', importPair('hit.ogg', '.oggvorbisstr', { baseline: 'audio one', arm: 'audio two' }), /ogg \.oggvorbisstr is not a proven/);
  if (zstd) {
    const moved = rscc(scenePayload([0x9abc, 0xdef0], 'mesh arrays and MATERIALS'));
    outside('scene-body', importPair('armor_plate.glb', '.scn', { baseline: sceneA, arm: moved }), /scene differs outside node_ids/);
  }
  // A sidecar that differs beyond dest_md5, and a dest_md5 change over an identical output.
  const extraLine = importPair('B16_23.jpg', '.bptc.ctex', { baseline: texA, arm: texB });
  const md5Name = `B16_23.jpg-${HEX('c')}.md5`;
  extraLine[md5Name].arm += 'importer_version=2\n';
  outside('sidecar-extra', extraLine, /\.md5 sidecar differs beyond dest_md5/);
  outside('sidecar-only', { [`B16_23.jpg-${HEX('c')}.bptc.ctex`]: { baseline: texA, arm: texA },
    [md5Name]: { baseline: sidecar(HEX('a'), texA), arm: `source_md5="${HEX('a')}"\ndest_md5="${HEX('d')}"\n` } }, /dest_md5 does not describe|output identical/);
  // Missing and extra files are never within the envelope, whatever the bytes.
  const structural = envelopeRoots('structural', {
    [`gone.png-${HEX('c')}.ctex`]: { baseline: 'x' }, [`new.png-${HEX('c')}.ctex`]: { arm: 'y' }, [`same.png-${HEX('c')}.ctex`]: { baseline: 'z', arm: 'z' },
  });
  assert.equal(structural.missing_files, 1);
  assert.deepEqual(structural.missing_sample, [`godot/.godot/imported/gone.png-${HEX('c')}.ctex`]);
  assert.equal(structural.extra_files, 1);
  assert.deepEqual(structural.extra_sample, [`godot/.godot/imported/new.png-${HEX('c')}.ctex`]);
  assert.equal(structural.byte_diff_count, 0);
  assert.equal(structural.byte_exact, false);
  assert.equal(structural.within_clean_envelope, false);
  assert.equal(shadow.armVerdict({ load: 'pass', comparison: structural }).baseline_agreement, 'no');
  // Naming and container helpers.
  assert.deepEqual(shadow.importParts('godot/.godot/imported/B16_23.jpg-ec67469371a56e8078773ef4db4fdac1.bptc.ctex'),
    { base: 'godot/.godot/imported/B16_23.jpg-ec67469371a56e8078773ef4db4fdac1', source: 'jpg', type: '.bptc.ctex' });
  assert.deepEqual(shadow.importParts('godot/.godot/imported/odd_name'), { base: null, source: 'other', type: 'other' });
  assert.throws(() => shadow.rsccPayload(Buffer.from('RSRC0000000000000000')), /not an RSCC resource/);
  assert.equal(shadow.BPTC_BLOCK_LIMIT, 0.01);
  console.log('PASS clean envelope: node_ids and a few BC7 blocks with the same source_md5 pass; stale source, stale output, ' +
    'too many blocks, header, class, scene body, sidecar, missing and extra stay outside');
}

function workflow() {
  const checks = fs.readFileSync(path.join(root, '.github/workflows/checks.yml'), 'utf8').replace(/\r\n/g, '\n');
  const job = checks.split('\n  godot-import-shadow:\n')[1].split(/\n  [a-z0-9-]+:\n/)[0];
  const engine = checks.split('\n  godot-prepare:\n')[1].split('\n  standing-checks:')[0];
  const verdict = checks.split('\n  all-checks:\n')[1];
  // Not required: continue-on-error, never a dependency of All checks, and its arms cannot fail the job.
  assert.match(job, /^    continue-on-error: true$/m);
  assert.match(job, /^    timeout-minutes: 18$/m);
  // Winner and Loser run in parallel beside the game checks, so the shadow does not hold the run open.
  assert.match(job, /strategy:\n +fail-fast: false\n +matrix:\n +arm: \[winner, loser\]\n/);
  assert.match(job, /SHADOW_ARM: \$\{\{ matrix\.arm \}\}/);
  assert.match(job, /needs: \[changes, prepare, godot-prepare\]\n +if: needs\.changes\.outputs\.run_godot_prepare == 'true' && needs\.prepare\.result == 'success' && needs\.godot-prepare\.result == 'success'/);
  assert.match(verdict, /needs: \[changes, prepare, godot-prepare, standing-checks, godot-parity, rules-safety, godot-game, a16-fixture\]\n/);
  assert.doesNotMatch(verdict, /godot-import-shadow|import_shadow/);
  assert.match(job, /id: arm\n +continue-on-error: true/);
  // Only main seeds, only from a validated arm, only on a miss of its exact key.
  assert.ok(job.includes("if: github.ref == 'refs/heads/main' && steps.arm.outcome == 'success' && steps.cache.outputs.cache-hit != 'true'"));
  assert.equal((job.match(/uses: actions\/cache\/save@v4/g) || []).length, 1);
  assert.equal((job.match(/uses: actions\/cache\/restore@v4/g) || []).length, 1);
  // Each leg restores its own arm: exact key plus exactly one engine-scoped restore-keys line (the Loser's is loser_prefix).
  assert.match(job, /run: sh tools\/ci\/import_shadow\.sh keys "\$SHADOW_ARM"/);
  assert.match(job, /path: \$\{\{ runner\.temp \}\}\/shadow-\$\{\{ matrix\.arm \}\}\.tar\n +key: \$\{\{ steps\.keys\.outputs\.key \}\}\n +restore-keys: \$\{\{ steps\.keys\.outputs\.prefix \}\}\n +- name:/);
  assert.equal((job.match(/restore-keys:/g) || []).length, 1);
  // The baseline row says whether Prepare Godot itself imported cold. Issue 4086: the import step reports the class, so a
  // damaged exact archive that fell back to a cold import is labeled cold, not as an exact hit.
  assert.match(engine, /outputs:\n +tree: \$\{\{ steps\.pack\.outputs\.tree \}\}\n(?: +#.*\n)* +cache_hit: \$\{\{ steps\.import\.outputs\.hit == 'exact' \}\}\n +cache_restore: \$\{\{ steps\.import\.outputs\.hit \}\}\n/);
  assert.match(engine, /- name: Import the game's assets once\n +id: import\n +env:\n +CACHE_HIT: \$\{\{ steps\.assets\.outputs\.cache-hit \}\}\n +run: sh tools\/ci\/prepare_godot\.sh import "\$CACHE_HIT"\n/);
  assert.match(job, /BASELINE_CACHE_HIT: \$\{\{ needs\.godot-prepare\.outputs\.cache_hit \}\}\n +BASELINE_RESTORE: \$\{\{ needs\.godot-prepare\.outputs\.cache_restore \}\}\n +run: node tools\/ci\/import_shadow\.js summary "\$SHADOW_ARM"/);
  // It reads Prepare Godot's artifact and never writes it, and checks it was made for the same merged tree.
  assert.doesNotMatch(job, /upload-artifact|> "\$RUNNER_TEMP\/ci-godot-tree"|prepare_godot\.sh|setup-godot/);
  assert.match(job, /name: ci-prepared-godot\n +path: \$\{\{ runner\.temp \}\}\/shadow-baseline/);
  assert.match(job, /test "\$\(cat "\$b\/ci-godot-tree"\)" = "\$MERGED_TREE"/);
  assert.match(job, /test "\$\(git rev-parse 'HEAD\^\{tree\}'\)" = "\$MERGED_TREE"/);
  // Prepare Godot and its consumers are unchanged: exact key, no fallback, the tree hand-off still checked.
  assert.match(engine, /name: Restore only an exact import cache\n +id: assets\n +uses: actions\/cache\/restore@v4\n +with:\n +path: \$\{\{ runner\.temp \}\}\/ci-import\.tar\n +key: \$\{\{ steps\.asset-key\.outputs\.key \}\}\n +- name:/);
  assert.doesNotMatch(engine, /restore-keys|import_shadow/);
  assert.match(engine, /sh tools\/ci\/prepare_godot\.sh pack\n +test "\$\(cat "\$RUNNER_TEMP\/ci-godot-tree"\)" = "\$MERGED_TREE"/);
  assert.match(verdict, /assert\.equal\(jobs\['godot-prepare'\]\.outputs\.tree, plan\.merged_tree, 'Wrong prepared import'\)/);
  assert.equal((checks.match(/test "\$\(cat "\$RUNNER_TEMP\/ci-godot-tree"\)" = "\$MERGED_TREE"/g) || []).length, 5,
    'Prepare Godot pack and its four consumers still check ci-godot-tree against MERGED_TREE');
  assert.equal((checks.match(/import_shadow/g) || []).length, 3, 'only the shadow job runs the shadow scripts');
  // The skip list in the key matches the folders prepare_godot.sh hides.
  const prep = fs.readFileSync(path.join(root, 'tools/ci/prepare_godot.sh'), 'utf8');
  const hidden = /for dir in ([^;]+); do/.exec(prep)[1].trim().split(/\s+/).map(d => d + '/');
  assert.deepEqual(hidden, shadow.SKIP_DIRS);
  const script = fs.readFileSync(path.join(root, 'tools/ci/import_shadow.sh'), 'utf8');
  assert.equal(/for dir in ([^;]+); do/.exec(script)[1].trim().split(/\s+/).map(d => d + '/').join(), hidden.join());
  console.log('PASS workflow: shadow outside All checks, continue-on-error, main-only seeds, one Loser restore-keys line, Prepare Godot unchanged');
}

// A comparison result as compareManifests writes it, for the verdict and table fixtures.
const comparison = (over = {}) => ({ comparison_complete: true, incomplete_reasons: [], compared: 3040, match: 3040,
  byte_diff_count: 0, byte_diff_by_ext: {}, byte_diff_by_source: {}, byte_diff_sample: [], missing_files: 0, missing_sample: [],
  extra_files: 0, extra_sample: [], byte_exact: true, within_clean_envelope: true, outside_envelope_count: 0,
  outside_envelope_sample: [], ...over });

function summary() {
  // The live failure of issue 4086: load_all passed while 414 imported files differed, and the old table printed "yes".
  const live = comparison({ match: 2626, byte_diff_count: 414, byte_diff_by_ext: { '.bptc.ctex': 207, '.md5': 207 },
    byte_diff_sample: ['godot/.godot/imported/B16_23.jpg-ec67469371a56e8078773ef4db4fdac1.bptc.ctex'], byte_exact: false,
    within_clean_envelope: false, outside_envelope_count: 414,
    outside_envelope_sample: ['godot/.godot/imported/B16_23.jpg-ec67469371a56e8078773ef4db4fdac1.bptc.ctex (source_md5 differs (different source bytes))'] });
  const table = shadow.summaryTable([
    { label: 'Winner (import-inputs key + prefix)', hit: 'exact', import_seconds: 9, total_seconds: 48, load: 'pass',
      matched_key: 'godot-import-inputs-v1-x', comparison: live },
    { label: 'Cheap-Test Loser (HEAD:godot + prefix)', hit: 'prefix', import_seconds: 8, total_seconds: 46, load: 'pass',
      comparison: comparison({ match: 3036, byte_diff_count: 4, byte_diff_by_ext: { '.scn': 2, '.md5': 2 }, byte_exact: false }) },
  ]);
  assert.match(table, /\| Arm \| Cache hit \| Import s \| Total prep s \| load_ok \| Comparison complete \| Byte exact \| Within clean envelope \| Baseline agreement \| Files \(match \/ byte diff \/ missing \/ extra\) \| Byte diffs by type \|/);
  assert.match(table, /\| Winner \(import-inputs key \+ prefix\) \| exact \| 9 \| 48 \| true \| true \| false \| false \| no \| 2626 \/ 414 \/ 0 \/ 0 \| \.bptc\.ctex 207, \.md5 207 \|/,
    'load pass with differing bytes is never yes');
  assert.match(table, /\| Cheap-Test Loser \(HEAD:godot \+ prefix\) \| prefix \| 8 \| 46 \| true \| true \| false \| true \| within clean envelope \| 3036 \/ 4 \/ 0 \/ 0 \| \.scn 2, \.md5 2 \|/,
    'clean-control variation is labeled within clean envelope, not yes');
  assert.doesNotMatch(table, /\| yes \|/);
  assert.match(table, /Winner \(import-inputs key \+ prefix\) outside the clean envelope: godot\/\.godot\/imported\/B16_23\.jpg-[0-9a-f]{32}\.bptc\.ctex \(source_md5 differs/);
  assert.match(table, /Winner \(import-inputs key \+ prefix\) first byte diffs: godot\/\.godot\/imported\/B16_23\.jpg/);
  assert.match(table, /Excluded: uid_cache\.bin, filesystem_cache\*, \.uid sidecars/);
  assert.match(table, /Baseline agreement is yes only when load_ok is true and the comparison is complete and byte exact/);
  assert.match(table, /\| Prepare Godot \(baseline, exact HEAD:godot key\) \| miss \(cold baseline\) \|/, 'no output means a miss');
  for (const [hit, restore, label] of [['true', 'exact', 'exact hit (not cold; exclude from cold-control count)'],
    ['false', 'miss', 'miss (cold baseline)'], ['', '', 'miss (cold baseline)'],
    ['false', 'damaged', 'damaged exact archive, imported cold (cold baseline)']]) {
    assert.equal(shadow.baselineHit(hit, restore), label);
    assert.ok(shadow.summaryTable([], hit, restore).includes('| ' + label + ' |'));
  }
  // Only a byte-exact, complete comparison with load_ok reads yes; each other case says why it is not.
  const verdict = (load, over) => shadow.armVerdict({ load, comparison: comparison(over) });
  assert.equal(verdict('pass', {}).baseline_agreement, 'yes');
  assert.deepEqual(verdict('pass', {}), { load_ok: true, comparison_complete: true, missing_files: 0, extra_files: 0,
    byte_diff_count: 0, byte_diff_by_ext: {}, byte_exact: true, within_clean_envelope: true, baseline_agreement: 'yes' });
  const mismatch = verdict('pass', { byte_diff_count: 1, byte_exact: true, within_clean_envelope: false });
  assert.equal(mismatch.byte_exact, false, 'byte_exact is recomputed from the counts, never trusted');
  assert.equal(mismatch.baseline_agreement, 'no');
  assert.equal(verdict('pass', { missing_files: 1, within_clean_envelope: true }).baseline_agreement, 'no', 'a missing file is never within the envelope');
  assert.equal(verdict('pass', { extra_files: 2, within_clean_envelope: true }).baseline_agreement, 'no', 'an extra file is never within the envelope');
  assert.equal(verdict('pass', { comparison_complete: false }).baseline_agreement, 'incomplete');
  assert.equal(verdict('fail', {}).baseline_agreement, 'no', 'identical bytes never excuse a failed load_all');
  assert.equal(verdict('fail', {}).load_ok, false);
  assert.equal(shadow.armVerdict({ load: 'pass', comparison: {} }).baseline_agreement, 'incomplete', 'a crashed comparison ({}) is incomplete');
  assert.equal(shadow.armVerdict({ load: 'pass' }).comparison_complete, false);
  assert.match(shadow.verdictLines('winner', mismatch), /::warning::Shadow winner: imported bytes differ from Prepare Godot's import: 1 byte diffs/);
  assert.match(shadow.verdictLines('loser', verdict('pass', { comparison_complete: false })), /::warning::Shadow loser: the imported-bytes comparison is incomplete/);
  assert.doesNotMatch(shadow.verdictLines('winner', verdict('pass', {})), /::warning::/);
  // A matrix leg writes the baseline row and its own arm only.
  const leg = shadow.main(['summary', 'loser'], { RUNNER_TEMP: path.join(tmp, 'empty'), BASELINE_CACHE_HIT: 'true' });
  assert.match(leg, /exact hit \(not cold; exclude from cold-control count\)/);
  assert.match(leg, /Cheap-Test Loser/);
  assert.doesNotMatch(leg, /\| Winner/);
  assert.throws(() => shadow.main(['summary', 'other'], {}), /winner or loser/);
  const out = shadow.main(['summary'], { RUNNER_TEMP: path.join(tmp, 'empty') });
  assert.equal((out.match(/did not run/g) || []).length, 4, 'a missing arm result shows as did not run');
  assert.equal((out.match(/\| false \| false \| false \| no \| not compared \| n\/a \|/g) || []).length, 2);
  for (const file of ['godot/.godot/uid_cache.bin', 'godot/.godot/editor/filesystem_cache10', 'godot/ui/a.gd.uid']) {
    assert.ok(shadow.excluded(file), file);
  }
  assert.ok(!shadow.excluded('godot/.godot/imported/a.png-1.ctex'));
  console.log('PASS summary table: load pass with differing bytes reads no, envelope and incomplete labeled apart, verdict fields explicit');
}

function selectChecksWording() {
  const text = fs.readFileSync(path.join(root, 'tools/ci/select_checks.js'), 'utf8');
  assert.doesNotMatch(text, /Only GODOT_CHANGED_AREA_CHECKS=1 enables the area plan|GODOT_CHANGED_AREA_CHECKS is not 1/);
  const why = require('../../../tools/ci/select_checks.js').select(['godot/ui/hud.gd'], false).why.join('\n');
  assert.match(why, /workflow plan turns them off for GODOT_CHANGED_AREA_CHECKS=0, false or full/);
  assert.match(why, /standalone CLI needs GODOT_CHANGED_AREA_CHECKS=1/);
  const plan = fs.readFileSync(path.join(root, 'tools/ci/plan.js'), 'utf8');
  assert.match(plan, /const areaEnabled = env => !\['0', 'false', 'full'\]\.includes\(env\.GODOT_CHANGED_AREA_CHECKS\?\.toLowerCase\(\)\);/,
    'the wording describes plan.js areaEnabled: update both together');
  console.log('PASS select_checks wording: workflow default on unless 0, false or full; standalone CLI needs =1');
}

try {
  keysPure();
  workflow();
  summary();
  selectChecksWording();
  envelope();
  armKeys();
  missAndExact();
  spoofing();
  fallback();
  incomplete();
  console.log('PASS import_shadow_tests: key, verdict fields, clean envelope, spoofing, fallback, incomplete, workflow isolation and wording');
} finally {
  fs.rmSync(tmp, { recursive: true, force: true });
}
