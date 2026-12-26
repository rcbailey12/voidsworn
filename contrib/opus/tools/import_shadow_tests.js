'use strict';
// Issue 3975 (Phase 1A): proves the retired import cache experiment (tools/ci/import_shadow.js and .sh)
// is keyed, isolated and fail-safe, without Godot or the network:
//   1. the import-inputs key ignores .gd-only edits and changes for assets, .import settings, project.godot, the prep
//      script and the engine (pure rows and a real Git fixture);
//   2. a modified PNG under a cached key changes the key, a prefix restore reimports it and matches a cold import, a lazy
//      importer that trusts the stale cache is caught by the byte comparison, and ci-godot-tree == MERGED_TREE stays;
//   3. a miss, an evicted archive or a damaged archive falls back to the cold import with the same exit and verdict;
//   4. the retired job stays absent and Prepare Godot retains its exact cache; select_checks.js names both defaults.
// Issue 4086 adds: load pass with differing bytes never reads "yes"; missing, extra and incomplete comparisons; the
// clean-control envelope never hides a stale asset; truncated and marker-less archives fall back to a cold import with no
// partial godot/.godot debris. Review round 1 adds: only structurally proven glb node_ids differences are within the
// envelope (a "node_ids" bait in mesh bytes is refused); BC7 differences are counted apart as unverified BC7 with block
// percentages; a stale channel remap (.import [params]) and zeroed BC7 blocks read no; an asset named
// filesystem_cache_patch.png is compared; within also needs outside_envelope_count 0; caches go through prepare_godot.sh
// archive and restore, so a pre-manifest archive is refused.
// Issue 4735: only the settings in project.godot that an importer may read name the import cache. Runtime settings keep it,
// unknown ones count as import settings, and a file that cannot be read with certainty counts whole.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const zlib = require('node:zlib');
const { createHash } = require('node:crypto');
const Module = require('node:module');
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
    ['100644', blob('a'), 'godot/addons/ship_picture_export/plugin.gd'],
    ['100644', blob('b'), 'godot/addons/ship_picture_export/plugin.gd.uid'],
    ['100644', blob('1'), 'godot/addons/test/hull.glb'],
    ['100644', blob('2'), 'godot/addons/test/hull.glb.import'],
    ['100644', blob('c'), 'godot/tools/post_import.gd'],
    ['100644', blob('d'), 'godot/tools/post_helper.gd'],
    ['100644', blob('e'), 'godot/tools/addon_helper.gd'],
    ['100644', blob('3'), 'godot/tools/post.gd'],
    ['100644', blob('4'), 'godot/tools/my helper.gd'],
    ['100644', blob('5'), 'godot/tools/sub dir/rel helper.gd'],
    ['100644', blob('f'), 'godot/ships/hull.glb.import'],
  ].map(([mode, b, file]) => ({ mode, type: 'blob', blob: b, file }));
  const fileTexts = new Map([
    ['godot/ui/icon.png.import', '[remap]\nimporter="texture"\n[params]\ncompress/mode=2\n'],
    ['godot/ships/hull.glb.import', '[params]\nimport_script/path="res://tools/post_import.gd"\n'],
    ['godot/addons/test/hull.glb.import', '[params]\nimport_script/path="res://tools/post.gd"\n'],
    ['godot/tools/post.gd', 'const Helper = preload("res://tools/my helper.gd")\n'],
    ['godot/tools/my helper.gd', 'const Rel = preload("sub dir/rel helper.gd")\n'],
    ['godot/tools/sub dir/rel helper.gd', 'extends RefCounted\n'],
    ['godot/tools/post_import.gd', 'const Helper = preload("res://tools/post_helper.gd")\n'],
    ['godot/tools/post_helper.gd', 'extends RefCounted\n'],
    ['godot/addons/ship_picture_export/plugin.gd', 'const H = preload("res://tools/addon_helper.gd")\n'],
    ['godot/tools/addon_helper.gd', 'extends RefCounted\n'],
  ]);
  const keys = (rows, extra = {}) => shadow.cacheKeys({ rows, projectTree: blob('9'), engine: ENGINE, recipeBlobs: RECIPE, fileTexts, ...extra });
  const swap = (file, b) => base.map(r => (r.file === file ? { ...r, blob: b } : r));
  const before = keys(base);
  assert.match(before.winner_key, /^godot-import-inputs-v2-e{16}-[a-f0-9]{16}-[a-f0-9]{16}-[a-f0-9]{64}$/);
  assert.ok(before.winner_key.startsWith(before.winner_prefix));
  assert.equal(before.loser_prefix, 'godot-import-headtree-v1-' + 'e'.repeat(16) + '-', 'the engine leads the Loser key');
  assert.match(before.loser_key, new RegExp('^godot-import-headtree-v1-e{16}-' + blob('9') + '-[a-f0-9]{16}$'));
  const importerSelected = shadow.selectImporterInputs(base, fileTexts).map(r => r.file);
  assert.deepEqual(importerSelected, [
    'godot/addons/ship_picture_export/plugin.cfg',
    'godot/addons/ship_picture_export/plugin.gd',
    'godot/addons/test/hull.glb',
    'godot/addons/test/hull.glb.import',
    'godot/fx/atlases/pilot/.gdignore',
    'godot/project.godot',
    'godot/tools/addon_helper.gd',
    'godot/tools/my helper.gd',
    'godot/tools/post.gd',
    'godot/tools/post_helper.gd',
    'godot/tools/post_import.gd',
    'godot/tools/sub dir/rel helper.gd',
  ]);
  const selected = shadow.selectImportInputs(base, fileTexts).map(r => r.file);
  assert.deepEqual(selected, [
    'godot/addons/ship_picture_export/plugin.cfg',
    'godot/addons/ship_picture_export/plugin.gd',
    'godot/addons/test/hull.glb',
    'godot/addons/test/hull.glb.import',
    'godot/audio/boom.wav',
    'godot/audio/hit.ogg',
    'godot/fx/atlases/pilot/.gdignore',
    'godot/project.godot',
    'godot/ships/hull.glb',
    'godot/ships/hull.glb.import',
    'godot/tools/addon_helper.gd',
    'godot/tools/my helper.gd',
    'godot/tools/post.gd',
    'godot/tools/post_helper.gd',
    'godot/tools/post_import.gd',
    'godot/tools/sub dir/rel helper.gd',
    'godot/ui/crest.svg',
    'godot/ui/icon.png',
    'godot/ui/icon.png.import',
  ]);
  // Never inputs: ordinary scripts, .uid files, scenes, saved data, the temporary .gdignore folders and tracked .gdignore folders.
  for (const file of ['godot/battle/battle.gd', 'godot/battle/battle.gd.uid', 'godot/battle/battle.tscn',
    'godot/rules/test/saved/records/r1.json.br', 'godot/fx/test/out.png', 'godot/portraits/sheets/sheet.png',
    'godot/fx/atlases/pilot/frame.png', 'godot/addons/ship_picture_export/plugin.gd.uid']) {
    const after = keys(swap(file, blob('5')));
    assert.equal(after.winner_key, before.winner_key, file + ' must not change the import-inputs key');
    assert.equal(after.winner_prefix, before.winner_prefix, file + ' must not change the import-inputs prefix');
  }
  // Importer/global inputs (project.godot, .gdignore, addons/**, .import-referenced scripts and transitive helpers)
  // MUST invalidate BOTH the primary key AND the prefix (Artoo review on #4360).
  for (const file of importerSelected) {
    const after = keys(swap(file, blob('6')));
    assert.notEqual(after.winner_key, before.winner_key, file + ' must change the primary key');
    assert.notEqual(after.winner_prefix, before.winner_prefix, file + ' must also invalidate the prefix');
  }
  // Newly tracking a .uid path changes winner_key (keeping winner_prefix) so verified_restore never repeatedly refuses
  // an earlier exact archive that packed that .uid as an untracked sidecar.
  const addedUid = keys([...base, { mode: '100644', type: 'blob', blob: blob('a'), file: 'godot/battle/new_script.gd.uid' }]);
  assert.notEqual(addedUid.winner_key, before.winner_key, 'newly tracking a .uid path must move the primary key');
  assert.equal(addedUid.winner_prefix, before.winner_prefix, 'newly tracking a .uid path keeps the prefix');
  // Asset files and ordinary .import files change the primary key while KEEPING the prefix for incremental restore.
  const assetOnly = selected.filter(f => !importerSelected.includes(f));
  for (const file of assetOnly) {
    const after = keys(swap(file, blob('5')));
    assert.notEqual(after.winner_key, before.winner_key, file + ' must change the primary key');
    assert.equal(after.winner_prefix, before.winner_prefix, file + ' keeps the prefix for warm partial restore');
  }
  // A new asset, a removed asset and a renamed asset change the primary key while keeping the prefix. A mode change does too.
  for (const rows of [[...base, { mode: '100644', type: 'blob', blob: blob('c'), file: 'godot/ui/icon2.png' }],
    base.filter(r => r.file !== 'godot/ships/hull.glb'),
    base.map(r => (r.file === 'godot/ui/crest.svg' ? { ...r, file: 'godot/ui/crest2.svg' } : r)),
    base.map(r => (r.file === 'godot/ui/crest.svg' ? { ...r, mode: '100755' } : r))]) {
    assert.notEqual(keys(rows).winner_key, before.winner_key);
    assert.equal(keys(rows).winner_prefix, before.winner_prefix);
  }
  // The prep script and the engine are in the Winner key and prefix: an older recipe or engine is never restored.
  const recipe = keys(base, { recipeBlobs: { ...RECIPE, 'tools/ci/prepare_godot.sh': blob('a') } });
  const engine = keys(base, { engine: 'f'.repeat(64) });
  for (const changed of [recipe, engine]) {
    assert.notEqual(changed.winner_key, before.winner_key);
    assert.notEqual(changed.winner_prefix, before.winner_prefix);
    assert.notEqual(changed.loser_key, before.loser_key);
  }
  // The Loser's one prefix line falls back across recipes but never across engines.
  assert.equal(recipe.loser_prefix, before.loser_prefix, 'a recipe change keeps the Loser prefix');
  assert.notEqual(engine.loser_prefix, before.loser_prefix, 'another engine never matches the Loser prefix');
  assert.ok(!before.loser_key.startsWith(engine.loser_prefix));
  // A .gd-only edit gives a new HEAD:godot tree: the Loser key changes, the Winner key does not.
  assert.notEqual(keys(base, { projectTree: blob('8') }).loser_key, before.loser_key);
  assert.equal(keys(base, { projectTree: blob('8') }).winner_key, before.winner_key);
  assert.throws(() => keys(base, { engine: '' }), /engine/);
  assert.throws(() => keys(base, { projectTree: 'nope' }), /projectTree/);
  assert.equal(shadow.parseLsTree('100644 blob ' + blob('a') + '\tgodot/a b.png\0')[0].file, 'godot/a b.png');
  console.log('PASS import-inputs key: .gd, .uid, scene and data edits keep it; assets keep prefix; addon/import scripts, project.godot, .gdignore, recipe and engine invalidate both key and prefix');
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
  const seeded = spawnSync(bash, ['-c', 'tar --force-local -tf "$1"', 'tar', tarOf('winner')], { cwd: repo, encoding: 'utf8' }).stdout;
  assert.match(seeded, /^godot\/\.godot\/ci_import_manifest\.sha256$/m, 'the seed carries its sha256 manifest (prepare_godot.sh archive)');
  const exact = arm('winner', 'true', repoKeys().winner_key);
  assert.equal(exact.status, 0, exact.out);
  assert.equal(exact.json.hit, 'exact');
  assert.equal(exact.reimported, 0, 'an exact hit reimports nothing');
  assert.equal(exact.json.load, 'pass');
  assert.equal(exact.json.comparison.byte_exact, true, JSON.stringify(exact.json.comparison));
  assert.equal(exact.json.comparison.compared, 4, 'two .ctex and two .md5 files; uid_cache.bin and filesystem_cache10 are excluded');
  // finalize wrote the explicit verdict fields beside the raw result.
  for (const [key, want] of [['load_ok', true], ['comparison_complete', true], ['missing_files', 0], ['extra_files', 0],
    ['byte_diff_count', 0], ['byte_exact', true], ['within_clean_envelope', true], ['baseline_agreement', 'yes'], ['damaged_archive', false],
    ['archive_refused', '']]) {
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
  assert.match(table, /\| Winner \(import-inputs key \+ prefix\) \| prefix \| [0-9]+ \| [0-9]+ \| true \| true \| false \| false \| 0 \/ 2 \| no \| 2 \/ 2 \/ 0 \/ 0 \|/);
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
  // Review round 1: a whole archive in main's pre-manifest layout (imported files and a sidecar, no sha256 manifest), as
  // the Loser's cross-recipe prefix line can still find, is refused too, so it never stands in for a verified cache.
  const old = path.join(tmp, 'old-src');
  fs.mkdirSync(path.join(old, 'godot/.godot/imported'), { recursive: true });
  fs.mkdirSync(path.join(old, 'godot/ui'), { recursive: true });
  fs.writeFileSync(path.join(old, 'godot/.godot/imported/ui_a.png.ctex'), 'stale bytes from an old seed');
  fs.writeFileSync(path.join(old, 'godot/.godot/debris_4086.bin'), 'debris');
  fs.writeFileSync(path.join(old, 'godot/ui/a.png.import'), 'uid="uid://stale4086"\n');
  gnuTar(old, '--force-local', '-cf', tarOf('loser'), 'godot/.godot', 'godot/ui/a.png.import');
  const preManifest = arm('loser', 'false', 'godot-import-headtree-v1-old-recipe');
  noDebris('pre-manifest archive');
  for (const run of [cold, evicted, damaged, truncated, noMarker, preManifest]) {
    assert.equal(run.status, 0, run.out);
    assert.equal(run.json.hit, 'miss');
    assert.equal(run.json.matched_key, '');
    assert.equal(run.reimported, 2, 'a miss imports everything');
    assert.equal(run.json.load, 'pass');
    assert.equal(run.json.comparison.byte_exact, true);
    assert.equal(run.json.baseline_agreement, 'yes');
  }
  for (const run of [cold, evicted]) assert.equal(run.json.damaged_archive, false);
  for (const [run, why] of [[damaged, /^tar could not read it to the end$/], [truncated, /^tar could not read it to the end$/],
    [noMarker, /^it has no sha256 manifest/], [preManifest, /^it has no sha256 manifest/]]) {
    assert.equal(run.json.damaged_archive, true);
    assert.match(run.json.archive_refused, why);
    assert.match(run.out, /::warning::Shadow loser: the restored cache was refused \(.+\), so this arm imports cold\./);
  }
  assert.match(shadow.main(['summary', 'loser'], { RUNNER_TEMP: temp }),
    /\| Cheap-Test Loser \(HEAD:godot \+ prefix\) \| miss \(archive refused: it has no sha256 manifest \(packed before issue 4086 or by another tool\)\) \|/);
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
  console.log('PASS fallback: miss, evicted, damaged, truncated, marker-less and pre-manifest archives import cold with no debris; ' +
    'failures match on hit and miss');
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
const md5Hex = data => require('node:crypto').createHash('md5').update(data).digest('hex');
const HEX = c => c.repeat(32);
// A BPTC_RGBA GST2 texture laid out as Godot writes it: w x h pixels, no mipmaps, one 16-byte BC7 block per 4x4 pixels.
// Every block starts with a valid mode byte (its low bit set).
function gst2(w, h, seed = 1) {
  const header = Buffer.alloc(52);
  header.write('GST2', 0, 'latin1');
  header.writeUInt32LE(1, 4);
  header.writeUInt32LE(w, 8);
  header.writeUInt32LE(h, 12);
  header.writeUInt16LE(w, 40);
  header.writeUInt16LE(h, 42);
  header.writeUInt32LE(0, 44);
  header.writeUInt32LE(22, 48);
  const data = Buffer.alloc(Math.ceil(w / 4) * Math.ceil(h / 4) * 16);
  for (let i = 0; i < data.length; i++) data[i] = (i * 31 + seed) & 255;
  for (let i = 0; i < data.length; i += 16) data[i] |= 1;
  return Buffer.concat([header, data]);
}
const block = (k, byte = 5) => 52 + 16 * k + byte;
// RSCC around a payload, as FileAccessCompressed writes it: header, block sizes, zstd blocks, then "RSCC" again.
function rscc(payload, blockSize = 64) {
  const frames = [];
  for (let at = 0; at < payload.length; at += blockSize) frames.push(zlib.zstdCompressSync(payload.subarray(at, at + blockSize)));
  const head = Buffer.alloc(16 + 4 * frames.length);
  head.write('RSCC', 0, 'latin1');
  head.writeUInt32LE(2, 4);
  head.writeUInt32LE(blockSize, 8);
  head.writeUInt32LE(payload.length, 12);
  frames.forEach((f, i) => head.writeUInt32LE(f.length, 16 + 4 * i));
  return Buffer.concat([head, ...frames, Buffer.from('RSCC', 'latin1')]);
}
// A Godot 4 binary resource as RSCC carries it (format 6, no leading "RSRC"): one sub-resource holding mesh bytes, then
// the PackedScene with its _bundled Dictionary. Options break it in the ways sceneNodeIds must refuse.
const u32 = v => { const b = Buffer.alloc(4); b.writeUInt32LE(v >>> 0); return b; };
const i32 = v => { const b = Buffer.alloc(4); b.writeInt32LE(v); return b; };
const u64 = v => { const b = Buffer.alloc(8); b.writeBigUInt64LE(BigInt(v)); return b; };
const rstr = s => Buffer.concat([u32(Buffer.byteLength(s, 'latin1') + 1), Buffer.from(s + '\0', 'latin1')]);
const V = {
  int: n => Buffer.concat([u32(3), i32(n)]),
  str: s => Buffer.concat([u32(5), rstr(s)]),
  ints: list => Buffer.concat([u32(32), u32(list.length), ...list.map(i32)]),
  bytes: b => Buffer.concat([u32(31), u32(b.length), b, Buffer.alloc((4 - (b.length % 4)) % 4)]),
  names: list => Buffer.concat([u32(34), u32(list.length), ...list.map(rstr)]),
  dict: entries => Buffer.concat([u32(26), u32(entries.length), ...entries.flatMap(([k, v]) => [V.str(k), v])]),
};
function scenePayload(ids, { mesh = Buffer.from('mesh arrays and materials'.repeat(8), 'latin1'), nodeCount = ids.length,
  extraIds = false, badOffset = false, trailing = null } = {}) {
  const strings = ['resource_name', 'data', '_bundled'];
  const header = Buffer.concat([u32(0), u32(0), u32(4), u32(7), u32(6), rstr('PackedScene'), u64(0), u32(3), u64(0x1234),
    Buffer.alloc(44), u32(strings.length), ...strings.map(rstr), u32(0)]);
  const sub = Buffer.concat([rstr('ArrayMesh'), u32(1), u32(1), V.bytes(mesh)]);
  const bundled = [['names', V.names(['Root', 'Mesh'])], ['node_count', V.int(nodeCount)], ['nodes', V.ints([-1, -1, 1, 0])],
    ['node_ids', V.ints(ids)], ['conn_count', V.int(0)], ['conns', V.ints([])], ['version', V.int(3)]];
  if (extraIds) bundled.push(['node_ids', V.ints(ids)]);
  const main = Buffer.concat([rstr('PackedScene'), u32(1), u32(2), V.dict(bundled)]);
  const paths = ['local://ArrayMesh_a1', 'local://PackedScene_b2'];
  const tableLength = 4 + paths.reduce((n, p) => n + rstr(p).length + 8, 0);
  const first = header.length + tableLength;
  const table = Buffer.concat([u32(2), rstr(paths[0]), u64(first + (badOffset ? 4 : 0)), rstr(paths[1]), u64(first + sub.length)]);
  return Buffer.concat([header, table, sub, main, Buffer.from('RSRC', 'latin1'), ...(trailing ? [trailing] : [])]);
}
// The bait of review round 1: "node_ids" spelled out inside mesh bytes, followed by a colour that changes.
const bait = colour => Buffer.concat([Buffer.from([9, 0, 0, 0]), Buffer.from('node_ids\0', 'latin1'), u32(32), u32(2), colour,
  Buffer.from('more mesh data', 'latin1')]);
const sidecar = (source, dest) => `source_md5="${source}"\ndest_md5="${md5Hex(dest)}"\n`;
const settings = (out, params) => `[remap]\n\nimporter="texture"\ntype="CompressedTexture2D"\nuid="uid://${Math.random()}"\n` +
  `path.bptc="res://.godot/imported/${out}"\n\n[deps]\n\nsource_file="res://x"\ndest_files=["res://.godot/imported/${out}"]\n\n` +
  `[params]\n\n${params}\n`;
const TEXTURE_PARAMS = 'compress/mode=2\nmipmaps/generate=true\nprocess/channel_remap/red=0\nprocess/channel_remap/green=1';

// Two roots with godot/.godot/imported files and the .import files under godot/; each entry maps a path to
// { baseline, arm } contents (undefined leaves it out on that side).
function envelopeRoots(name, entries) {
  const roots = {};
  for (const side of ['baseline', 'arm']) {
    roots[side] = path.join(tmp, 'env-' + name, side);
    for (const [rel, sides] of Object.entries(entries)) {
      if (sides[side] === undefined) continue;
      fs.mkdirSync(path.dirname(path.join(roots[side], rel)), { recursive: true });
      fs.writeFileSync(path.join(roots[side], rel), sides[side]);
    }
  }
  return shadow.compareTrees(roots.baseline, roots.arm);
}

// One import of res://<res>: its output and .md5 sidecar per side, and its .import file per side. A stale sidecar keeps
// the baseline's dest_md5; params and importer vary the .import on the arm side.
function importPair(res, type, out, { armSource = HEX('a'), staleSidecar = false, armParams = TEXTURE_PARAMS, armImporter = 'texture',
  armImport = true } = {}) {
  const file = res.slice(res.lastIndexOf('/') + 1);
  const stem = `${file}-${md5Hex('res://' + res)}`;
  const output = stem + type;
  return {
    [`godot/.godot/imported/${output}`]: out,
    [`godot/.godot/imported/${stem}.md5`]: { baseline: sidecar(HEX('a'), out.baseline),
      arm: staleSidecar ? sidecar(armSource, out.baseline) : sidecar(armSource, out.arm) },
    [`godot/${res}.import`]: { baseline: settings(output, TEXTURE_PARAMS),
      arm: armImport ? settings(output, armParams).replace('importer="texture"', `importer="${armImporter}"`) : undefined },
  };
}
const verdictOf = r => shadow.armVerdict({ load: 'pass', comparison: r }).baseline_agreement;

function envelope() {
  const zstd = typeof zlib.zstdCompressSync === 'function';
  // ---- the structural node_ids slot, on raw payloads (runs without zstd too) ----
  const pa = scenePayload([0x1234, 0x5678]);
  const slot = shadow.sceneNodeIds(pa);
  assert.equal(slot.end - slot.start, 8, 'two PackedInt32Array values');
  assert.equal(pa.readInt32LE(slot.start), 0x1234);
  assert.equal(shadow.scenePayloadCheck(pa, scenePayload([0x9abc, 0xdef0])), '', 'node_ids values alone may differ');
  assert.equal(shadow.scenePayloadCheck(pa, scenePayload([0x1234, 0x5678], { mesh: Buffer.from('MESH'.repeat(50)) })),
    'scene differs outside node_ids');
  // The review round 1 spoof: "node_ids" inside mesh bytes is data. A byte search would mask the colour after it and pass a
  // white to cyan change; the walk masks only the real slot, so the change stays visible.
  const white = Buffer.alloc(8, 0xff);
  const cyan = Buffer.from([0x00, 0xff, 0xff, 0xff, 0x00, 0xff, 0xff, 0xff]);
  const spoofA = scenePayload([1, 2], { mesh: bait(white) });
  const spoofB = scenePayload([3, 4], { mesh: bait(cyan) });
  const byteSearch = p => { const b = Buffer.from(p); const at = b.indexOf(Buffer.concat([u32(9), Buffer.from('node_ids\0', 'latin1')])); b.fill(0, at + 21, at + 29); return b; };
  const spoofSlot = shadow.sceneNodeIds(spoofA).start;
  assert.ok(!spoofA.subarray(0, spoofSlot).equals(spoofB.subarray(0, spoofSlot)), 'the colour change sits before the real slot');
  assert.ok(byteSearch(spoofA).subarray(0, spoofSlot).equals(byteSearch(spoofB).subarray(0, spoofSlot)),
    'the bait does fool a byte search (so this regression has teeth)');
  assert.ok(spoofSlot > spoofA.indexOf('node_ids'), 'the walk finds the real slot after the bait');
  assert.equal(shadow.scenePayloadCheck(spoofA, spoofB), 'scene differs outside node_ids');
  // Layouts the walk refuses: bytes after the end magic, a second node_ids, a count that is not node_count, a wrong offset,
  // a cut payload.
  for (const [bad, why] of [[scenePayload([1, 2], { trailing: Buffer.from([0]) }), /does not end with RSRC exactly/],
    [scenePayload([1, 2], { extraIds: true }), /node_ids is repeated/],
    [scenePayload([1, 2], { nodeCount: 3 }), /no single node_ids as long as node_count/],
    [scenePayload([1, 2], { badOffset: true }), /offsets do not match/],
    [pa.subarray(0, pa.length - 9), /ends early|does not end with RSRC/]]) {
    assert.throws(() => shadow.sceneNodeIds(bad), why);
  }
  // ---- RSCC: the end magic and nothing after it ----
  assert.throws(() => shadow.rsccPayload(Buffer.from('RSRC0000000000000000')), /not an RSCC resource/);
  if (zstd) {
    const wrapped = rscc(pa);
    assert.ok(shadow.rsccPayload(wrapped).equals(pa));
    assert.throws(() => shadow.rsccPayload(Buffer.concat([wrapped, Buffer.from([0])])), /trailing bytes/);
    assert.throws(() => shadow.rsccPayload(wrapped.subarray(0, wrapped.length - 4)), /trailing bytes or no end magic|runs past/);
  }
  // Node before 22.15 has no zstd (the PC's bundled Node 22.11): scenes then stay outside the envelope, never inside.
  const rsccHeaderOnly = tag => Buffer.concat([Buffer.from('RSCC', 'latin1'), u32(2), u32(64), u32(1), Buffer.from([tag])]);
  const sceneA = zstd ? rscc(scenePayload([0x1234, 0x5678])) : rsccHeaderOnly(1);
  const sceneB = zstd ? rscc(scenePayload([0x9abc, 0xdef0])) : rsccHeaderOnly(2);
  // ---- proven: node_ids only ----
  const glbParams = { armParams: TEXTURE_PARAMS };
  const scenes = envelopeRoots('scenes', importPair('ships/armor_plate.glb', '.scn', { baseline: sceneA, arm: sceneB }, glbParams));
  assert.deepEqual(scenes.byte_diff_by_ext, { '.md5': 1, '.scn': 1 });
  if (zstd) {
    assert.equal(scenes.within_clean_envelope, true, scenes.unexplained_sample.join('; '));
    assert.equal(scenes.proven_equivalent_count, 2);
    assert.equal(scenes.outside_envelope_count, 0);
    assert.equal(verdictOf(scenes), 'within clean envelope');
  } else {
    assert.equal(scenes.within_clean_envelope, false);
    assert.match(scenes.unexplained_sample.join(), /zstd unavailable/);
  }
  // ---- BC7: never proven; counted with block percentages ----
  const texA = gst2(80, 80);                         // 400 blocks
  const texB = Buffer.from(texA);
  texB[block(7)] ^= 0xff;                      // one block of 400 differs
  const mixed = envelopeRoots('mixed', {
    ...importPair('ships/previews/B16_23.jpg', '.bptc.ctex', { baseline: texA, arm: texB }),
    ...importPair('ships/armor_plate.glb', '.scn', { baseline: sceneA, arm: sceneB }, glbParams),
    ...importPair('audio/hit.ogg', '.oggvorbisstr', { baseline: 'same audio', arm: 'same audio' }),
  });
  assert.equal(mixed.byte_exact, false);
  assert.deepEqual(mixed.byte_diff_by_ext, { '.md5': 2, '.bptc.ctex': 1, '.scn': 1 });
  assert.deepEqual(mixed.byte_diff_by_source, { glb: 2, jpg: 2 });
  assert.equal(mixed.within_clean_envelope, false, 'an unverified BC7 difference is never within the envelope');
  assert.equal(verdictOf(mixed), 'no');
  assert.equal(mixed.bptc_unverified_count, 2, 'the texture and its .md5');
  assert.equal(mixed.bptc_unverified_textures, 1);
  assert.equal(mixed.bptc_blocks_differing, 1);
  assert.equal(mixed.bptc_blocks_total, 400);
  assert.equal(mixed.bptc_block_pct, 0.25);
  assert.equal(mixed.bptc_max_block_pct, 0.25);
  assert.match(mixed.bptc_unverified_sample[0], /B16_23\.jpg-[0-9a-f]{32}\.bptc\.ctex \(bptc_unverified_diff: 1 of 400 BC7 blocks, 0\.25%\)/);
  assert.equal(mixed.unexplained_count, zstd ? 0 : 2);
  assert.equal(mixed.proven_equivalent_count, zstd ? 2 : 0);
  assert.equal(mixed.outside_envelope_count, mixed.bptc_unverified_count + mixed.unexplained_count);
  // Many differing blocks (2 percent) are unverified too, never a pass by threshold.
  const many = Buffer.from(texA);
  for (let i = 0; i < 8; i++) many[block(i * 40)] ^= 0xff;
  const manyBlocks = envelopeRoots('many', importPair('ships/previews/B16_23.jpg', '.bptc.ctex', { baseline: texA, arm: many }));
  assert.equal(manyBlocks.bptc_blocks_differing, 8);
  assert.equal(manyBlocks.bptc_max_block_pct, 2);
  assert.equal(manyBlocks.unexplained_count, 0);
  assert.equal(verdictOf(manyBlocks), 'no');
  // ---- unexplained: each of these is a wrong, stale or damaged import, with its reason ----
  const unexplained = (name, entries, reason) => {
    const r = envelopeRoots(name, entries);
    assert.equal(r.within_clean_envelope, false, name);
    assert.equal(verdictOf(r), 'no', name);
    assert.ok(r.unexplained_count > 0, name + ': counted as unexplained, not as unverified BC7');
    assert.ok(r.unexplained_sample.some(s => reason.test(s)), name + ': ' + r.unexplained_sample.join('; '));
    return r;
  };
  // Review round 1: a stale channel remap changes one block of 4096 (0.024 percent) and red 0.902 to 0.196. The same
  // source_md5 and current dest_md5 lines, but the .import [params] differ.
  const big = gst2(256, 256);
  const remapped = Buffer.from(big);
  remapped[block(1234)] ^= 0x5a;
  unexplained('stale-remap', importPair('ships/previews/B16_23.jpg', '.bptc.ctex', { baseline: big, arm: remapped },
    { armParams: TEXTURE_PARAMS.replace('channel_remap/red=0', 'channel_remap/red=1') }), /import params differ/);
  // Review round 1: 40 contiguous zeroed blocks are damaged data, not encoder noise.
  const zeroed = Buffer.from(big);
  zeroed.fill(0, 52 + 16 * 100, 52 + 16 * 140);
  unexplained('zeroed-blocks', importPair('ships/previews/B16_23.jpg', '.bptc.ctex', { baseline: big, arm: zeroed }),
    /40 of 40 differing BC7 blocks have no valid mode/);
  unexplained('stale-source', importPair('ships/previews/B16_23.jpg', '.bptc.ctex', { baseline: texA, arm: texB },
    { armSource: HEX('b') }), /source_md5 differs/);
  unexplained('stale-output', importPair('ships/previews/B16_23.jpg', '.bptc.ctex', { baseline: texA, arm: texB },
    { staleSidecar: true }), /dest_md5 does not describe/);
  const header = Buffer.from(texB);
  header[16] ^= 1;
  unexplained('header', importPair('ships/previews/B16_23.jpg', '.bptc.ctex', { baseline: texA, arm: header }), /texture header differs/);
  unexplained('padded', importPair('ships/previews/B16_23.jpg', '.bptc.ctex', { baseline: texA, arm: Buffer.concat([texB, Buffer.alloc(16, 1)]) }),
    /not a whole BPTC_RGBA GST2 mip chain/);
  unexplained('importer', importPair('ships/previews/B16_23.jpg', '.bptc.ctex', { baseline: texA, arm: texB },
    { armImporter: 'texture_atlas' }), /importer differs/);
  unexplained('no-import', importPair('ships/previews/B16_23.jpg', '.bptc.ctex', { baseline: texA, arm: texB },
    { armImport: false }), /\.import settings not found on the arm side/);
  const unlisted = importPair('ships/previews/B16_23.jpg', '.bptc.ctex', { baseline: texA, arm: texB });
  unlisted['godot/ships/previews/B16_23.jpg.import'].arm = unlisted['godot/ships/previews/B16_23.jpg.import'].arm.replace(/dest_files=.*/, 'dest_files=[]');
  unexplained('unlisted', unlisted, /\.import does not list this output/);
  unexplained('class', importPair('ui/icon.webp', '.bptc.ctex', { baseline: texA, arm: texB }), /webp \.bptc\.ctex is not a proven clean-control class/);
  unexplained('audio', importPair('audio/hit.ogg', '.oggvorbisstr', { baseline: 'audio one', arm: 'audio two' }), /ogg \.oggvorbisstr is not a proven/);
  if (zstd) {
    const moved = rscc(scenePayload([0x9abc, 0xdef0], { mesh: Buffer.from('mesh arrays and MATERIALS'.repeat(8), 'latin1') }));
    unexplained('scene-body', importPair('ships/armor_plate.glb', '.scn', { baseline: sceneA, arm: moved }, glbParams), /scene differs outside node_ids/);
    unexplained('scene-spoof', importPair('ships/armor_plate.glb', '.scn', { baseline: rscc(spoofA), arm: rscc(spoofB) }, glbParams),
      /scene differs outside node_ids/);
    unexplained('scene-trailing', importPair('ships/armor_plate.glb', '.scn', { baseline: sceneA, arm: Buffer.concat([sceneB, Buffer.from([7])]) },
      glbParams), /RSCC has trailing bytes/);
  }
  // Sidecars: more than dest_md5 changed, dest_md5 changed over an identical output, and a repeated dest_md5 line.
  const stem = `B16_23.jpg-${md5Hex('res://ships/previews/B16_23.jpg')}`;
  const extraLine = importPair('ships/previews/B16_23.jpg', '.bptc.ctex', { baseline: texA, arm: texB });
  extraLine[`godot/.godot/imported/${stem}.md5`].arm += 'importer_version=2\n';
  unexplained('sidecar-extra', extraLine, /\.md5 sidecar differs beyond dest_md5/);
  const sidecarOnly = importPair('ships/previews/B16_23.jpg', '.bptc.ctex', { baseline: texA, arm: texA });
  sidecarOnly[`godot/.godot/imported/${stem}.md5`].arm = `source_md5="${HEX('a')}"\ndest_md5="${HEX('d')}"\n`;
  unexplained('sidecar-only', sidecarOnly, /dest_md5 does not describe|output identical/);
  const twice = importPair('ships/previews/B16_23.jpg', '.bptc.ctex', { baseline: texA, arm: texB });
  twice[`godot/.godot/imported/${stem}.md5`].arm += `dest_md5="${md5Hex(texA)}"\n`;
  unexplained('sidecar-twice', twice, /needs exactly one source_md5 and one dest_md5 line/);
  assert.equal(shadow.parseMd5Sidecar(Buffer.from(`source_md5="${HEX('a')}"\ndest_md5="${HEX('b')}"\ndest_md5="${HEX('b')}"\n`)).dest, null);
  // ---- structural: missing and extra files are never within the envelope ----
  const structural = envelopeRoots('structural', {
    [`godot/.godot/imported/gone.png-${HEX('c')}.ctex`]: { baseline: 'x' }, [`godot/.godot/imported/new.png-${HEX('c')}.ctex`]: { arm: 'y' },
    [`godot/.godot/imported/same.png-${HEX('c')}.ctex`]: { baseline: 'z', arm: 'z' },
  });
  assert.equal(structural.missing_files, 1);
  assert.deepEqual(structural.missing_sample, [`godot/.godot/imported/gone.png-${HEX('c')}.ctex`]);
  assert.equal(structural.extra_files, 1);
  assert.deepEqual(structural.extra_sample, [`godot/.godot/imported/new.png-${HEX('c')}.ctex`]);
  assert.equal(structural.byte_diff_count, 0);
  assert.equal(structural.byte_exact, false);
  assert.equal(structural.within_clean_envelope, false);
  assert.equal(verdictOf(structural), 'no');
  // Review round 1: an asset named filesystem_cache_patch.png imports under imported/ and is compared like any other, so
  // deleting its outputs is 2 missing files and no, not 0 missing and yes.
  const patch = `filesystem_cache_patch.png-${md5Hex('res://ui/filesystem_cache_patch.png')}`;
  const deleted = envelopeRoots('fs-cache-name', {
    [`godot/.godot/imported/${patch}.ctex`]: { baseline: 'patch texture' }, [`godot/.godot/imported/${patch}.md5`]: { baseline: 'sums' },
    [`godot/.godot/imported/keep.png-${HEX('c')}.ctex`]: { baseline: 'k', arm: 'k' },
  });
  assert.equal(deleted.missing_files, 2);
  assert.deepEqual(deleted.missing_sample, [`godot/.godot/imported/${patch}.ctex`, `godot/.godot/imported/${patch}.md5`]);
  assert.equal(verdictOf(deleted), 'no');
  // Naming helpers.
  assert.deepEqual(shadow.importParts('godot/.godot/imported/B16_23.jpg-ec67469371a56e8078773ef4db4fdac1.bptc.ctex'),
    { base: 'godot/.godot/imported/B16_23.jpg-ec67469371a56e8078773ef4db4fdac1', source: 'jpg', type: '.bptc.ctex' });
  assert.deepEqual(shadow.importParts('godot/.godot/imported/odd_name'), { base: null, source: 'other', type: 'other' });
  assert.equal(shadow.bptcBlocks(texA), 400);
  assert.equal(shadow.bptcBlocks(texA.subarray(0, texA.length - 16)), 0, 'a cut mip chain is not a texture');
  console.log('PASS clean envelope: structural node_ids only (spoof refused), BC7 counted apart as unverified with block ' +
    'percentages; stale remap, zeroed blocks, stale source or output, header, importer, params, class, scene body, sidecar, ' +
    'missing, extra and a filesystem_cache-named asset all read no');
}

function workflow() {
  const checks = fs.readFileSync(path.join(root, '.github/workflows/checks.yml'), 'utf8').replace(/\r\n/g, '\n');
  const cacheWarm = fs.readFileSync(path.join(root, '.github/workflows/cache_warm.yml'), 'utf8').replace(/\r\n/g, '\n');
  const engine = checks.split('\n  godot-prepare:\n')[1].split('\n  standing-checks:')[0];
  const verdict = checks.split('\n  all-checks:\n')[1];
  assert.match(verdict, /needs: \[changes, prepare, godot-prepare, standing-checks, godot-parity, rules-safety, godot-game, a16-fixture\]\n/);
  assert.doesNotMatch(verdict, /godot-import-shadow|import_shadow/);
  assert.match(engine, /outputs:\n +tree: \$\{\{ steps\.pack\.outputs\.tree \}\}\n/);
  assert.match(engine, /run: sh tools\/ci\/prepare_godot\.sh key --github-output/);
  assert.match(engine, /name: Restore import cache \(exact or importer-compatible prefix\)\n +id: assets\n +if: steps\.cold-control\.outputs\.cold != 'true'\n +uses: actions\/cache\/restore@v4\n +with:\n +path: \$\{\{ runner\.temp \}\}\/ci-import\.tar\n +key: \$\{\{ steps\.asset-key\.outputs\.key \}\}\n +restore-keys: \|\n +\$\{\{ steps\.asset-key\.outputs\.prefix \}\}\n/);
  assert.match(engine, /- name: Import the game's assets once\n +id: import\n +env:\n +CACHE_HIT: \$\{\{ steps\.assets\.outputs\.cache-hit \}\}\n +CACHE_MATCHED_KEY: \$\{\{ steps\.assets\.outputs\.cache-matched-key \}\}\n +COLD_IMPORT_CONTROL: .+\n +run: sh tools\/ci\/prepare_godot\.sh import "\$CACHE_HIT" "\$CACHE_MATCHED_KEY"\n/);
  assert.match(engine, /sh tools\/ci\/prepare_godot\.sh pack\n +test "\$\(cat "\$RUNNER_TEMP\/ci-godot-tree"\)" = "\$MERGED_TREE"/);
  assert.match(verdict, /assert\.equal\(jobs\['godot-prepare'\]\.outputs\.tree, plan\.merged_tree, 'Wrong prepared import'\)/);
  assert.equal((checks.match(/test "\$\(cat "\$RUNNER_TEMP\/ci-godot-tree"\)" = "\$MERGED_TREE"/g) || []).length, 5,
    'Prepare Godot pack and its four consumers still check ci-godot-tree against MERGED_TREE');
  assert.doesNotMatch(checks, /godot-import-shadow|import_shadow/);
  // cache_warm.yml uses prepare_godot.sh directly so it warms the exact same key namespace checks.yml reads,
  // with daily cold import control on schedule and XDG_DATA_HOME configured via $GITHUB_ENV (never job-level runner.*).
  assert.match(cacheWarm, /cron: '23 8 \* \* \*'/);
  assert.match(cacheWarm, /echo "XDG_DATA_HOME=\$RUNNER_TEMP\/ci-godot-user" >> "\$GITHUB_ENV"/);
  assert.doesNotMatch(cacheWarm, /^    env:\n(?:      [^\n]*\n)*      [^\n]*runner\./m);
  assert.match(cacheWarm, /run: sh tools\/ci\/prepare_godot\.sh key --github-output/);
  assert.match(cacheWarm, /run: sh tools\/ci\/prepare_godot\.sh import "\$CACHE_HIT" "\$CACHE_MATCHED_KEY"/);
  assert.match(cacheWarm, /run: sh tools\/ci\/prepare_godot\.sh load/);
  assert.match(cacheWarm, /sh tools\/ci\/prepare_godot\.sh pack/);
  // The skip list in the key matches the folders prepare_godot.sh hides.
  const prep = fs.readFileSync(path.join(root, 'tools/ci/prepare_godot.sh'), 'utf8');
  const hidden = /for dir in ([^;]+); do/.exec(prep)[1].trim().split(/\s+/).map(d => d + '/');
  assert.deepEqual(hidden, shadow.SKIP_DIRS);
  const script = fs.readFileSync(path.join(root, 'tools/ci/import_shadow.sh'), 'utf8');
  assert.equal(/for dir in ([^;]+); do/.exec(script)[1].trim().split(/\s+/).map(d => d + '/').join(), hidden.join());
  console.log('PASS workflow: Prepare Godot cut over to import-inputs key + prefix restore + cold control, cache_warm aligned, shadow retired, tree checks intact');
}

// A comparison result as compareManifests writes it, for the verdict and table fixtures.
const comparison = (over = {}) => ({ comparison_complete: true, incomplete_reasons: [], compared: 3040, match: 3040,
  byte_diff_count: 0, byte_diff_by_ext: {}, byte_diff_by_source: {}, byte_diff_sample: [], missing_files: 0, missing_sample: [],
  extra_files: 0, extra_sample: [], byte_exact: true, within_clean_envelope: true, proven_equivalent_count: 0,
  bptc_unverified_count: 0, bptc_unverified_textures: 0, bptc_blocks_differing: 0, bptc_blocks_total: 0, bptc_block_pct: 0,
  bptc_max_block_pct: 0, bptc_unverified_sample: [], unexplained_count: 0, unexplained_sample: [], outside_envelope_count: 0,
  outside_envelope_sample: [], ...over });

function summary() {
  // The live failure of issue 4086: load_all passed while 414 imported files differed, and the old table printed "yes".
  const live = comparison({ match: 2626, byte_diff_count: 414, byte_diff_by_ext: { '.bptc.ctex': 207, '.md5': 207 },
    byte_diff_sample: ['godot/.godot/imported/B16_23.jpg-ec67469371a56e8078773ef4db4fdac1.bptc.ctex'], byte_exact: false,
    within_clean_envelope: false, outside_envelope_count: 414, unexplained_count: 414,
    unexplained_sample: ['godot/.godot/imported/B16_23.jpg-ec67469371a56e8078773ef4db4fdac1.bptc.ctex (source_md5 differs (different source bytes))'] });
  const table = shadow.summaryTable([
    { label: 'Winner (import-inputs key + prefix)', hit: 'exact', import_seconds: 9, total_seconds: 48, load: 'pass',
      matched_key: 'godot-import-inputs-v1-x', comparison: live },
    { label: 'Cheap-Test Loser (HEAD:godot + prefix)', hit: 'prefix', import_seconds: 8, total_seconds: 46, load: 'pass',
      comparison: comparison({ match: 3036, byte_diff_count: 4, byte_diff_by_ext: { '.scn': 2, '.md5': 2 }, byte_exact: false,
        proven_equivalent_count: 4 }) },
    // The live Linux shape: proven scenes plus BC7 differences that nothing proves, so no, with the BC7 counted apart.
    { label: 'Cold BC7 pair', hit: 'miss', import_seconds: 245, total_seconds: 278, load: 'pass',
      comparison: comparison({ match: 2240, byte_diff_count: 800, byte_diff_by_ext: { '.md5': 400, '.bptc.ctex': 264, '.scn': 136 },
        byte_exact: false, within_clean_envelope: false, proven_equivalent_count: 272, bptc_unverified_count: 528,
        bptc_unverified_textures: 264, bptc_blocks_differing: 9000, bptc_blocks_total: 4000000, bptc_block_pct: 0.225,
        bptc_max_block_pct: 2.916, outside_envelope_count: 528,
        bptc_unverified_sample: ['godot/.godot/imported/B16_23_damage.jpg-21c4f9e692602673206f036b97d2d0df.bptc.ctex (bptc_unverified_diff: 514 of 17629 BC7 blocks, 2.916%)'] }) },
  ]);
  assert.match(table, /\| Arm \| Cache hit \| Import s \| Total prep s \| load_ok \| Comparison complete \| Byte exact \| Within clean envelope \| Unverified BC7 \/ unexplained \| Baseline agreement \| Files \(match \/ byte diff \/ missing \/ extra\) \| Byte diffs by type \|/);
  assert.match(table, /\| Winner \(import-inputs key \+ prefix\) \| exact \| 9 \| 48 \| true \| true \| false \| false \| 0 \/ 414 \| no \| 2626 \/ 414 \/ 0 \/ 0 \| \.bptc\.ctex 207, \.md5 207 \|/,
    'load pass with differing bytes is never yes');
  assert.match(table, /\| Cheap-Test Loser \(HEAD:godot \+ prefix\) \| prefix \| 8 \| 46 \| true \| true \| false \| true \| 0 \/ 0 \| within clean envelope \| 3036 \/ 4 \/ 0 \/ 0 \| \.scn 2, \.md5 2 \|/,
    'proven node_ids variation is labeled within clean envelope, not yes');
  assert.match(table, /\| Cold BC7 pair \| miss \| 245 \| 278 \| true \| true \| false \| false \| 528 \/ 0 \| no \| 2240 \/ 800 \/ 0 \/ 0 \|/,
    'unverified BC7 differences read no, counted apart from unexplained ones');
  assert.match(table, /Cold BC7 pair unverified BC7: 264 textures, 9000 of 4000000 BC7 blocks differ \(0\.225%\), worst 2\.916%\./);
  assert.match(table, /Cold BC7 pair unverified BC7 textures, worst first: godot\/\.godot\/imported\/B16_23_damage\.jpg-[0-9a-f]{32}\.bptc\.ctex \(bptc_unverified_diff: 514 of 17629 BC7 blocks, 2\.916%\)/);
  assert.doesNotMatch(table, /\| yes \|/);
  assert.match(table, /Winner \(import-inputs key \+ prefix\) unexplained differences: godot\/\.godot\/imported\/B16_23\.jpg-[0-9a-f]{32}\.bptc\.ctex \(source_md5 differs/);
  assert.match(table, /Winner \(import-inputs key \+ prefix\) first byte diffs: godot\/\.godot\/imported\/B16_23\.jpg/);
  assert.match(table, /Compared: every file under godot\/\.godot\/imported, none excluded\. Never compared \(outside imported\/\): godot\/\.godot\/uid_cache\.bin, godot\/\.godot\/editor\/filesystem_cache\*, \.uid sidecars\./);
  assert.match(table, /Within clean envelope covers only proven differences/);
  assert.match(table, /Baseline agreement is yes only when load_ok is true and the comparison is complete and byte exact/);
  assert.match(table, /\| Prepare Godot \(baseline, exact HEAD:godot key\) \| miss \(cold baseline\) \|/, 'no output means a miss');
  for (const [hit, restore, label] of [['true', 'exact', 'exact hit (not cold; exclude from cold-control count)'],
    ['false', 'miss', 'miss (cold baseline)'], ['', '', 'miss (cold baseline)'],
    ['false', 'damaged', 'exact archive refused, imported cold (cold baseline)']]) {
    assert.equal(shadow.baselineHit(hit, restore), label);
    assert.ok(shadow.summaryTable([], hit, restore).includes('| ' + label + ' |'));
  }
  // Only a byte-exact, complete comparison with load_ok reads yes; each other case says why it is not.
  const verdict = (load, over) => shadow.armVerdict({ load, comparison: comparison(over) });
  assert.equal(verdict('pass', {}).baseline_agreement, 'yes');
  assert.deepEqual(verdict('pass', {}), { load_ok: true, comparison_complete: true, missing_files: 0, extra_files: 0,
    byte_diff_count: 0, byte_diff_by_ext: {}, byte_exact: true, within_clean_envelope: true, bptc_unverified_count: 0,
    unexplained_count: 0, baseline_agreement: 'yes' });
  // Review round 1 hardening: within needs outside_envelope_count 0 as well as within_clean_envelope true.
  for (const over of [{ outside_envelope_count: 1 }, { outside_envelope_count: undefined }, { outside_envelope_count: -1 }]) {
    const claimed = verdict('pass', { byte_diff_count: 2, byte_exact: false, within_clean_envelope: true, ...over });
    assert.equal(claimed.within_clean_envelope, false, JSON.stringify(over));
    assert.equal(claimed.baseline_agreement, 'no', JSON.stringify(over));
  }
  const bc7 = verdict('pass', { byte_diff_count: 2, byte_exact: false, within_clean_envelope: false, bptc_unverified_count: 2,
    outside_envelope_count: 2 });
  assert.equal(bc7.baseline_agreement, 'no', 'unverified BC7 alone still reads no');
  assert.equal(bc7.bptc_unverified_count, 2);
  assert.match(shadow.verdictLines('winner', bc7), /unverified BC7 2, unexplained 0/);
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
  assert.equal((out.match(/\| false \| false \| false \| n\/a \| no \| not compared \| n\/a \|/g) || []).length, 2);
  for (const file of ['godot/.godot/uid_cache.bin', 'godot/.godot/editor/filesystem_cache10', 'godot/ui/a.gd.uid']) {
    assert.ok(shadow.excluded(file), file);
  }
  // Review round 1: the exclusions are anchored to their own paths, never a name under godot/.godot/imported.
  for (const file of ['godot/.godot/imported/a.png-1.ctex', 'godot/.godot/imported/filesystem_cache_patch.png-' + 'c'.repeat(32) + '.ctex',
    'godot/.godot/imported/uid_cache.bin', 'godot/.godot/imported/x.uid', 'godot/ui/filesystem_cache_patch.png']) {
    assert.ok(!shadow.excluded(file), file);
  }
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

// Issue 4360 R2: prove in a real Git repo that an .import sidecar inside godot/addons/ scans its external script refs
// and that quoted res:// and relative paths containing spaces invalidate both winner_key and winner_prefix.
function addonSidecarAndSpacesGit() {
  const dir = path.join(tmp, 'addon-space-repo');
  fs.mkdirSync(dir, { recursive: true });
  const put = (rel, data) => {
    const full = path.join(dir, rel);
    fs.mkdirSync(path.dirname(full), { recursive: true });
    fs.writeFileSync(full, data);
  };
  const g = (...args) => execFileSync('git', ['-c', 'user.name=CI Fixture', '-c', 'user.email=ci@example.invalid',
    '-c', 'commit.gpgsign=false', '-c', 'core.autocrlf=false', ...args], { cwd: dir, encoding: 'utf8', timeout: 20000 }).trim();
  g('init', '-q', '-b', 'main');
  for (const file of ['tools/ci/import_shadow.js', 'tools/ci/import_shadow.sh', 'tools/ci/prepare_godot.sh']) {
    put(file, fs.readFileSync(path.join(root, file)));
  }
  put('godot/project.godot', 'config_version=5\n');
  put('godot/addons/test/hull.glb', 'glb-bytes');
  put('godot/addons/test/hull.glb.import', '[params]\nimport_script/path="res://tools/post.gd"\n');
  put('godot/tools/post.gd', 'const H = preload("res://tools/my helper.gd")\n');
  put('godot/tools/my helper.gd', 'const R = preload("sub dir/rel helper.gd")\n');
  put('godot/tools/sub dir/rel helper.gd', 'extends RefCounted\nconst V = 1\n');
  g('add', '-A');
  g('commit', '-qm', 'init');

  const k0 = shadow.keysFromRepo(ENGINE, dir);
  put('godot/tools/post.gd', 'const H = preload("res://tools/my helper.gd")\n# changed post\n');
  g('commit', '-qam', 'edit addon-import external post.gd');
  const k1 = shadow.keysFromRepo(ENGINE, dir);
  assert.notEqual(k1.winner_key, k0.winner_key, 'editing external res://tools/post.gd referenced by addons/ .import must change key');
  assert.notEqual(k1.winner_prefix, k0.winner_prefix, 'editing external res://tools/post.gd referenced by addons/ .import must invalidate prefix');

  put('godot/tools/my helper.gd', 'const R = preload("sub dir/rel helper.gd")\n# changed helper\n');
  g('commit', '-qam', 'edit spaced res:// helper');
  const k2 = shadow.keysFromRepo(ENGINE, dir);
  assert.notEqual(k2.winner_key, k1.winner_key, 'editing spaced preload("res://tools/my helper.gd") must change key');
  assert.notEqual(k2.winner_prefix, k1.winner_prefix, 'editing spaced preload("res://tools/my helper.gd") must invalidate prefix');

  put('godot/tools/sub dir/rel helper.gd', 'extends RefCounted\nconst V = 2\n');
  g('commit', '-qam', 'edit spaced relative helper');
  const k3 = shadow.keysFromRepo(ENGINE, dir);
  assert.notEqual(k3.winner_key, k2.winner_key, 'editing spaced relative preload must change key');
  assert.notEqual(k3.winner_prefix, k2.winner_prefix, 'editing spaced relative preload must invalidate prefix');
  console.log('PASS addon sidecar + spaced res:///relative refs (real Git): both key and prefix invalidate');
}

// Issue 4735. Each law takes the tool under test, so the same laws can judge a copy with a planted fault.
const PROJECT = 'godot/project.godot';
const liveProject = fs.readFileSync(path.join(root, PROJECT), 'utf8').replace(/\r\n/g, '\n');
// Put a line at the start of a section, or in a new section at the end.
const withLine = (section, line) => liveProject.includes(`[${section}]\n`)
  ? liveProject.replace(`[${section}]\n`, () => `[${section}]\n${line}\n`) : liveProject + `\n[${section}]\n\n${line}\n`;
const change = (from, to) => {
  assert.equal(liveProject.split(from).length, 2, 'the live project.godot no longer holds one: ' + from);
  return liveProject.replace(from, () => to);
};
// The cache names of a tree whose project.godot holds this text. Its blob id follows the text, as in Git.
function namesOf(tool, text) {
  const id = createHash('sha1').update(text).digest('hex');
  const rows = [[id, PROJECT], [blob('b'), 'godot/ships/hull.glb']].map(([b, file]) => ({ mode: '100644', type: 'blob', blob: b, file }));
  const { winner_key: exact, winner_prefix: prefix } = tool.cacheKeys({ rows, projectTree: blob('9'), engine: ENGINE, recipeBlobs: RECIPE,
    fileTexts: new Map([[PROJECT, text]]) });
  assert(exact.startsWith(prefix));
  return { exact, prefix };
}
const projectLaws = {
  // Settings known to be read only by the running game: a new value, a value for one system or a lost one keeps the cache.
  runtime(tool) {
    const before = namesOf(tool, liveProject);
    for (const [what, text] of Object.entries({
      'the pipeline cache chunk (#4715)': change('pipeline_cache/save_chunk_size_mb=1024.0', 'pipeline_cache/save_chunk_size_mb=2048.0'),
      'no pipeline cache chunk': change('rendering_device/pipeline_cache/save_chunk_size_mb=1024.0\n', ''),
      'the version, with marks in the text': change('config/version="0.9.0"', 'config/version="1.0; [editor_plugins] = \\"beta\\""'),
      'the main scene': change('run/main_scene="res://main/main.tscn"', 'run/main_scene="res://main/other.tscn"'),
      'the shadow size': change('lights_and_shadows/directional_shadow/size=4096', 'lights_and_shadows/directional_shadow/size=8192'),
      'a shader global': change('"value": 0.5556', '"value": 0.75'),
      'the log files kept': change('file_logging/max_log_files=', 'file_logging/max_log_files=1'),
      'the physics engine': change('3d/physics_engine="', '3d/physics_engine="Other '),
      'a window size': change('window/size/viewport_width=1920', 'window/size/viewport_width=2560'),
      'the name on one system': withLine('application', 'config/name.windows="Embers"'),
      'a render limit on two systems': withLine('rendering', 'limits/cluster_builder/max_clustered_elements.mobile.web=64'),
      'a comment and blank lines': '; a note = [with] {marks}\n\n\n' + liveProject,
    })) {
      assert.notEqual(text, liveProject, what);
      assert.deepEqual(namesOf(tool, text), before, what + ' must keep the import cache');
    }
  },
  // Settings an importer reads, or might: the full name and the prefix both move, so the import starts cold.
  importing(tool) {
    const before = namesOf(tool, liveProject);
    const seen = new Map([[before.prefix, 'the live file']]);
    // A name nobody listed counts in every section, the ones that hold known runtime settings included, and so does its value.
    const unknown = {};
    for (const [section, key] of [...['application', 'audio', 'autoload', 'debug', 'display', 'editor', 'input', 'input_devices', 'layer_names',
      'physics', 'rendering', 'shader_globals', 'brand_new', 'brand_newer', 'constructor'].map(name => [name, 'new_key']),
      ...['limits/new_key', 'limits/cluster_builder/new_key', 'effects/new_key', 'anti_aliasing/quality/new_key', 'environment/new_key',
        'scaling_3d/new_key', 'viewport/new_key', 'lights_and_shadows/directional_shadow/new_key', 'rendering_device/pipeline_cache/new_key',
        'rendering_device/vsync/new_key', 'limits/cluster_builder/max_clustered_elements_new', 'limits/cluster_builder/max_clustered_elements/new_key',
        'limits/cluster_builder', 'brand_new/new_key'].map(key => ['rendering', key]),
      ...['config/new_key', 'config/versioning', 'config/version/new_key', 'run/new_key', 'boot_splash/new_key'].map(key => ['application', key]),
      ['audio', 'config/version'], ['importer_defaults', 'config/version'], ['display', 'window/size/new_key'], ['physics', '3d/new_key'],
      ['shader_globals', 'fx_gain_new'], ['debug', 'file_logging/new_key'], ['autoload', 'Saver']]) {
      for (const value of [1, 2, true]) unknown[`[${section}] ${key}=${value}`] = withLine(section, key + '=' + value);
    }
    for (const [what, text] of Object.entries({
      ...unknown,
      'a texture default': change('"compress/high_quality": true', '"compress/high_quality": false'),
      'a default for another importer': withLine('importer_defaults', 'scene={\n"meshes/ensure_tangents": false\n}'),
      'no importer defaults': liveProject.slice(0, liveProject.indexOf('[importer_defaults]')),
      'the enabled plugins': change('enabled=PackedStringArray("res://addons/ship_picture_export/plugin.cfg")', 'enabled=PackedStringArray()'),
      'the engine features': change('PackedStringArray("4.7", "Forward Plus")', 'PackedStringArray("4.8", "Forward Plus")'),
      'the texture formats': change('textures/vram_compression/import_s3tc_bptc=true', 'textures/vram_compression/import_s3tc_bptc=false'),
      'another texture format': withLine('rendering', 'textures/vram_compression/import_etc2_astc=true'),
      'lossless compression': withLine('rendering', 'textures/lossless_compression/force_png=true'),
      'the renderer': change('renderer/rendering_method="forward_plus"', 'renderer/rendering_method="mobile"'),
      'the renderer on one system': withLine('rendering', 'renderer/rendering_method.web="gl_compatibility"'),
      'the graphics driver': change('rendering_device/driver.windows="vulkan"', 'rendering_device/driver.windows="d3d12"'),
      'the project file version': change('config_version=5', 'config_version=6'),
      'an autoload': withLine('autoload', 'Saver="*res://autoload/saver.gd"'),
      'a file system rule': withLine('filesystem', 'import/blender/enabled=false'),
      'an editor setting': withLine('editor', 'import/reimport_missing_imported_files=false'),
      'an override file': withLine('application', 'config/project_settings_override="res://other.godot"'),
      'another autoload': withLine('autoload', 'Saver="*res://autoload/other.gd"'),
      'a new shader global': withLine('shader_globals', 'fx_new={\n"type": "float",\n"value": 1.0\n}'),
      'an input action': withLine('input', 'fire={\n"deadzone": 0.5,\n"events": [Object(InputEventKey,"keycode":70)]\n}'),
      'an audio setting': withLine('audio', 'buses/default_bus_layout="res://audio/other.tres"'),
      'a warning raised to an error, which can stop an import script': change('gdscript/warnings/integer_division=1', 'gdscript/warnings/integer_division=2'),
      'a runtime name above every section': 'config/version="1"\n' + liveProject,
    })) {
      const after = namesOf(tool, text);
      // namesOf holds the full name to its prefix, so a new prefix is a new full name too.
      assert(!seen.has(after.prefix), what + ' gives the cache names of ' + seen.get(after.prefix));
      seen.set(after.prefix, what);
    }
    assert(seen.size > 130, 'only ' + seen.size + ' settings were tried');
  },
  // A file this tool cannot read as surely as Godot does counts whole: any change to it moves the cache name.
  doubtful(tool) {
    const live = tool.projectSettings(liveProject);
    assert(live && live.length > 50, 'the live project.godot must be readable, or every edit starts a cold import');
    const hashed = live.filter(({ section, key }) => !tool.isRuntimeSetting(section, key)).map(({ section, key }) => section + '/' + key);
    for (const name of ['/config_version', 'application/config/features', 'editor_plugins/enabled', 'rendering/renderer/rendering_method',
      'rendering/textures/vram_compression/import_s3tc_bptc', 'importer_defaults/texture']) assert(hashed.includes(name), name + ' is an import setting');
    for (const [what, text] of Object.entries({
      'two settings on one line': withLine('audio', 'a=1 textures/b=2'),
      'a section after a value': withLine('audio', 'a=1 [importer_defaults]'),
      'a section after a string, with its own settings': withLine('audio', 'a="x" [importer_defaults]\ntexture={}'),
      'a comment inside a value': withLine('audio', 'a={\n; }\n"b": 1\n}'),
      'a comment after a value': withLine('audio', 'a=1 ; note'),
      'a repeated setting': withLine('audio', 'a=1\na=2'),
      'an open bracket': withLine('audio', 'a={\n"b": 1\n'),
      'crossed brackets': withLine('audio', 'a=[1, {2]}'),
      'an open string': withLine('audio', 'a="b\n'),
      'a number that runs into a setting': withLine('audio', 'a=1textures/b=2'),
      'a bare word': withLine('audio', 'a=yes'),
      'no value': withLine('audio', 'a='),
      'a line that is no setting': withLine('audio', 'just words'),
      'a quoted name': withLine('audio', '"a b"=1'),
      'a section with a space': withLine('odd section', 'a=1'),
      'a control character': withLine('audio', 'a\u0001b=1'),
      'bytes that are not text': withLine('audio', 'a="\ufffd"'),
      'a byte order mark': '\ufeff' + liveProject,
    })) {
      assert.equal(tool.projectSettings(text), null, what + ' must not be read as settings');
      assert.notEqual(namesOf(tool, text).prefix, namesOf(tool, text + '\n; a note\n').prefix, what + ' must count the whole file');
    }
    const row = { mode: '100644', type: 'blob', blob: blob('7'), file: PROJECT };
    for (const texts of [new Map(), new Map([[PROJECT, '']])]) {
      assert.equal(tool.selectImporterInputs([row], texts)[0].blob, row.blob, 'without its text the file counts by its blob');
    }
  },
  // The same through real commits: the tool reads HEAD, not the folder.
  committed(tool) {
    const dir = fs.mkdtempSync(path.join(tmp, 'project-repo-'));
    const put = (rel, data) => { fs.mkdirSync(path.dirname(path.join(dir, rel)), { recursive: true }); fs.writeFileSync(path.join(dir, rel), data); };
    const g = (...args) => execFileSync('git', ['-c', 'user.name=CI Fixture', '-c', 'user.email=ci@example.invalid', '-c', 'commit.gpgsign=false',
      '-c', 'core.autocrlf=false', ...args], { cwd: dir, encoding: 'utf8', timeout: 20000 });
    const commit = text => { put(PROJECT, text); g('add', '-A'); g('commit', '-qm', 'fixture'); return tool.keysFromRepo(ENGINE, dir); };
    g('init', '-q', '-b', 'main');
    for (const file of Object.keys(RECIPE)) put(file, fs.readFileSync(path.join(root, file)));
    put('godot/ships/hull.glb', 'glb');
    const first = commit(liveProject);
    const runtime = commit(change('save_chunk_size_mb=1024.0', 'save_chunk_size_mb=512.0'));
    assert.deepEqual([runtime.winner_key, runtime.winner_prefix], [first.winner_key, first.winner_prefix], 'a committed runtime setting must keep the cache');
    put(PROJECT, change('import_s3tc_bptc=true', 'import_s3tc_bptc=false'));
    assert.equal(tool.keysFromRepo(ENGINE, dir).winner_key, first.winner_key, 'an edit that is not committed does not count');
    const importing = commit(change('import_s3tc_bptc=true', 'import_s3tc_bptc=false'));
    assert.notEqual(importing.winner_prefix, first.winner_prefix, 'a committed import setting must move the prefix');
    assert.notEqual(commit(liveProject + 'a=1 b=2\n').winner_prefix, first.winner_prefix, 'a doubtful file must move the prefix');
    // Unknown settings beside known ones, one commit after another: every commit has names of its own.
    const names = [first];
    for (const [section, line] of [['rendering', 'limits/new_key=1'], ['rendering', 'limits/new_key=2'], ['audio', 'new_key=true'],
      ['audio', 'new_key=false'], ['autoload', 'Saver="*res://autoload/saver.gd"']]) {
      const next = commit(withLine(section, line));
      for (const old of names) {
        assert.notEqual(next.winner_prefix, old.winner_prefix, `[${section}] ${line} must move the prefix`);
        assert.notEqual(next.winner_key, old.winner_key, `[${section}] ${line} must move the full name`);
      }
      names.push(next);
    }
    const back = commit(liveProject);
    assert.deepEqual([back.winner_key, back.winner_prefix], [first.winner_key, first.winner_prefix], 'the first settings must give the first names again');
  },
};

function projectSettingsLaws() {
  const file = path.join(root, 'tools/ci/import_shadow.js');
  const source = fs.readFileSync(file, 'utf8').replace(/\r\n/g, '\n');
  const copyOf = (from, to) => {
    if (from) assert.equal(source.split(from).length, 2, 'a planted fault must change exactly one place: ' + from);
    const copy = new Module(file, module);
    copy.filename = file;
    copy.paths = module.paths;
    copy._compile(from ? source.replace(from, () => to) : source, file);
    return copy.exports;
  };
  const control = copyOf();   // unchanged, loaded the way the faults are
  for (const law of Object.values(projectLaws)) { law(shadow); law(control); }
  const kept = 'settings.filter(({ section, key }) => !isRuntimeSetting(section, key))';
  const judge = "RUNTIME_SETTINGS.has(section + '/' + key.split('.')[0])", any = test => `[...RUNTIME_SETTINGS].some(known => ${test})`;
  const faults = [
    ['runtime', 'the whole file counts again', 'if (!settings) return row.blob;', 'return row.blob;'],
    ['runtime', 'the pipeline cache counts as an import setting', ", 'rendering/rendering_device/pipeline_cache/save_chunk_size_mb'", ''],
    ['runtime', 'shader globals count as import settings', "map(name => 'shader_globals/' + name)", "map(name => 'globals/' + name)"],
    ['runtime', 'a value for one system counts as another setting', "key.split('.')[0]", 'key'],
    ['importing', 'no setting counts', kept, '[]'],
    ['importing', 'the section does not count', kept, kept + '.map(({ key, value }) => [key, value])'],
    ['importing', 'the value does not count', kept, kept + '.map(({ section, key }) => [section, key])'],
    ['importing', 'every rendering setting counts as runtime', judge, judge + " || section === 'rendering'"],
    ['importing', 'every audio setting counts as runtime', judge, judge + " || section === 'audio'"],
    ['importing', 'every autoload counts as runtime', judge, judge + " || section === 'autoload'"],
    ['importing', 'the warnings count as runtime', judge, judge + " || key.startsWith('gdscript/warnings/')"],
    ['importing', 'a section with a runtime setting counts whole', judge, any("known.startsWith(section + '/')")],
    ['importing', 'an unknown section counts as runtime', judge, judge + ' || !' + any("known.startsWith(section + '/')")],
    ['importing', 'a group with a runtime setting counts whole', judge, any("known.split('/', 2).join('/') === (section + '/' + key).split('/', 2).join('/')")],
    ['importing', 'the neighbours of a runtime setting count as runtime', judge, any("path.posix.dirname(known) === path.posix.dirname(section + '/' + key)")],
    ['importing', 'a longer name counts as a runtime one', judge, any("(section + '/' + key).startsWith(known)")],
    ['importing', 'a name below a runtime one counts as runtime', judge, any("(section + '/' + key + '/').startsWith(known + '/')")],
    ['importing', 'a runtime name counts in any section', judge, any("known.endsWith('/' + key)")],
    ['importing', 'the graphics driver counts as runtime', "'rendering/effects/idle_motion', ", "'rendering/effects/idle_motion', 'rendering/rendering_device/driver', "],
    ['importing', 'the texture formats count as runtime', "'rendering/effects/idle_motion', ", "'rendering/effects/idle_motion', 'rendering/textures/vram_compression/import_s3tc_bptc', "],
    ['importing', 'an override file counts as runtime', "'application/config/version', ", "'application/config/version', 'application/config/project_settings_override', "],
    ['doubtful', 'the rest of a line is ignored', String.raw`if (!take(/[ \t]*(?:\r?\n|$)/y)) return null;`, String.raw`take(/[^\n]*/y);`],
    ['doubtful', 'a repeated setting is accepted', String.raw`if (!key || settings.has(section + '\n' + key[1])) return null;`, 'if (!key) return null;'],
    ['doubtful', 'control characters are accepted', String.raw`if (/[^\t\n\r -\ufffc\ufffe\uffff]/.test(text)) return null;`, ''],
    ['doubtful', 'a doubtful file does not count', 'if (!settings) return row.blob;', "if (!settings) return 'settings-none';"],
    ['committed', 'the settings around a runtime one count as runtime', judge, any("known.startsWith(section + '/' + key.split('/')[0] + '/')")],
    ['committed', 'the committed text is never read', 'if (byFile.has(PROJECT)) for', 'if (false) for'],
  ];
  for (const [law, what, from, to] of faults) {
    const copy = copyOf(from, to);
    assert.throws(() => projectLaws[law](copy), { code: 'ERR_ASSERTION' }, `planted fault not caught by ${law}: ${what}`);
  }
  console.log(`PASS project.godot: runtime settings keep the import cache, import and unknown settings move it, a doubtful file counts whole (${faults.length} planted faults)`);
}

try {
  keysPure();
  projectSettingsLaws();
  addonSidecarAndSpacesGit();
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
