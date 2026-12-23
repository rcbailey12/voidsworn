'use strict';
// Issue 4086: tools/ci/prepare_godot.sh import recovers from a damaged exact import cache with a real cold import.
// Before, `tar -xf` ran under set -e, so a truncated or corrupt cached tarball ended Prepare Godot (a required job).
// Proven here on a real Git fixture with a fake engine that imports the way Godot does (a source checksum per import),
// without Godot or the network:
//   1. the exact cache key and its namespace are unchanged (same derivation and text, godot-import-exact-v1-);
//   2. a valid archive carries a sha256 manifest, restores as an exact hit, reimports nothing, and leaves no manifest or
//      staging folder behind (review round 1: manifest round trip);
//   3. a truncated archive (tar stops partway through a member), a corrupt one, one with no manifest and an evicted one
//      each log a warning, leave no partial godot/.godot or stale untracked sidecar, import cold and pass;
//   4. review round 1: tar alone is not proof. A single flipped bit inside a member (still valid tar), an archive cut at a
//      512-byte member boundary (GNU tar exits 0), an extra appended file, a foreign archive that would overwrite tracked
//      .import and .uid files (with or without a manifest), a path outside godot/ and an untracked non-sidecar file are
//      all refused before anything reaches godot/, and import cold;
//   5. tracked .import and .uid files survive every case; the temporary .gdignore folders are removed again;
//   6. a failed import fails the same way after a refused restore as on a miss, and a recovered run packs a cache that
//      restores exactly next time; the import step reports exact, miss or damaged for the shadow baseline label;
//   7. the archive and restore subcommands the issue 3975 shadow uses behave the same way.
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync, execFileSync } = require('node:child_process');
const shadow = require('../../../tools/ci/import_shadow.js');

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
const MANIFEST = 'godot/.godot/ci_import_manifest.sha256';
const TRACKED_META = 'godot/.godot/ci_import_tracked_meta.json';

// Fake Godot using real Godot-style <basename>-<md5("res://" + rel)> stems and reading .import options + addon scripts
// so partial restore tests prove changed .import options, removed/renamed assets, and changed importer/helper scripts!
const FAKE_GODOT = `'use strict';
const fs = require('fs'), path = require('path'), crypto = require('crypto');
const args = process.argv.slice(2);
const sum = f => crypto.createHash('sha256').update(fs.readFileSync(f)).digest('hex');
const md5 = s => crypto.createHash('md5').update(s).digest('hex');
if (!args.includes('--import')) process.exit(3);
if (process.env.FAKE_IMPORT_FAIL) { console.log('ERROR: fake import failure'); process.exit(1); }
if (!fs.existsSync('godot/fx/test/.gdignore')) { console.log('ERROR: fx/test was not hidden'); process.exit(1); }
const out = 'godot/.godot/imported';
fs.mkdirSync(out, { recursive: true });
fs.mkdirSync('godot/.godot/editor', { recursive: true });
fs.writeFileSync('godot/.godot/uid_cache.bin', String(Math.random()));
fs.writeFileSync('godot/.godot/editor/filesystem_cache10', 'fs-cache');
const addonTag = fs.existsSync('godot/addons/test_imp/plugin.gd') ? fs.readFileSync('godot/addons/test_imp/plugin.gd', 'utf8').trim() : 'none';
let reimported = 0;
const walk = dir => {
  if (fs.existsSync(path.join(dir, '.gdignore'))) return;
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = dir + '/' + e.name;
    if (e.isDirectory()) { if (e.name !== '.godot') walk(full); continue; }
    if (!e.name.endsWith('.png')) continue;
    const rel = full.slice('godot/'.length);
    const stem = e.name + '-' + md5('res://' + rel);
    const ctex = out + '/' + stem + '.ctex';
    const md5File = out + '/' + stem + '.md5';
    const want = sum(full);
    const opts = fs.existsSync(full + '.import') ? fs.readFileSync(full + '.import', 'utf8').trim() : 'default';
    // Emulates real Godot: skips reimport if source_md5 and output exist (does NOT re-check .import options or addon
    // scripts on its own, which is why prefix invalidation and prune-partial are required!).
    if (!fs.existsSync(md5File) || !fs.existsSync(ctex) || fs.readFileSync(md5File, 'utf8') !== want) {
      fs.writeFileSync(ctex, 'imported:' + fs.readFileSync(full, 'utf8') + '|opts:' + opts + '|addon:' + addonTag);
      fs.writeFileSync(md5File, want);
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
  write('tools/ci/import_shadow.js', fs.readFileSync(path.join(root, 'tools/ci/import_shadow.js')));
  write('godot/project.godot', 'config_version=5\n');
  write('godot/addons/test_imp/plugin.cfg', '[plugin]\nscript="plugin.gd"\n');
  write('godot/addons/test_imp/plugin.gd', 'v1\n');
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
const stemOf = rel => shadow.importStemOf(rel);
const A_CTEX = 'godot/.godot/imported/' + stemOf('godot/ui/a.png') + '.ctex';
const B_CTEX = 'godot/.godot/imported/' + stemOf('godot/ui/b.png') + '.ctex';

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
  return { status: r.status, stdout: r.stdout, out: r.stdout + r.stderr, output: fs.readFileSync(outputFile, 'utf8'),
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
function tarRun(cwd, ...args) {
  return spawnSync(bash, ['-c', 'tar "$@"', 'tar', ...args], { cwd, encoding: 'utf8', timeout: 20000 });
}
function gnuTar(cwd, ...args) {
  const r = tarRun(cwd, ...args);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  return r.stdout;
}

// The members of a ustar archive: name, header offset, data offset and size.
function tarMembers(buf) {
  const members = [];
  for (let at = 0; at + 512 <= buf.length;) {
    const header = buf.subarray(at, at + 512);
    if (header.every(b => b === 0)) break;
    const field = (from, to) => header.toString('latin1', from, to).replace(/\0.*$/s, '');
    const size = parseInt(field(124, 136).trim() || '0', 8);
    members.push({ name: field(0, 100), at, data: at + 512, size });
    at += 512 + Math.ceil(size / 512) * 512;
  }
  return members;
}

function pack() {
  fs.rmSync(path.join(temp, 'ci-godot-bin'), { recursive: true, force: true });
  const r = prepare(['pack']);
  assert.equal(r.status, 0, r.out);
  assert.equal(fs.readFileSync(path.join(temp, 'ci-godot-tree'), 'utf8').trim(), TREE);
  return fs.readFileSync(cache);
}

// An archive built from the given files, with a sha256 manifest made the way prepare_godot.sh makes one (so it matches on
// this platform) unless manifest is false. Paths outside godot/ are archived but never in the manifest.
function archiveFrom(name, files, { manifest = true } = {}) {
  const src = path.join(tmp, name);
  fs.rmSync(src, { recursive: true, force: true });
  for (const [rel, data] of Object.entries(files)) {
    fs.mkdirSync(path.dirname(path.join(src, rel)), { recursive: true });
    fs.writeFileSync(path.join(src, rel), data);
  }
  const members = Object.keys(files);
  if (manifest) {
    const r = spawnSync(bash, ['-c', `find godot -type f ! -path ${MANIFEST} -print0 | LC_ALL=C sort -zu | xargs -0 -r sha256sum -- > ${MANIFEST}`],
      { cwd: src, encoding: 'utf8' });
    assert.equal(r.status, 0, r.stderr);
    members.push(MANIFEST);
  }
  const file = path.join(tmp, name + '.tar');
  gnuTar(src, '--force-local', '-cf', slash(file), ...members);
  return fs.readFileSync(file);
}

// An archive in the pack layout that stops partway through its last member, after a stale import, a stray file in
// godot/.godot and a stale untracked .import sidecar have already unpacked.
function truncatedArchive() {
  const whole = archiveFrom('trunc-src', {
    [A_CTEX]: 'stale bytes from a damaged cache',
    'godot/.godot/debris_4086.bin': 'debris',
    'godot/ui/a.png.import': 'uid="uid://stale4086"\n',
    'godot/.godot/zz_big.bin': Buffer.alloc(64 * 1024, 7),
  }, { manifest: false });
  return whole.subarray(0, whole.length - 40 * 1024);
}

// A whole archive with no godot/.godot/imported and no manifest: an empty or foreign cache.
const markerlessArchive = () => archiveFrom('empty-src', { 'godot/.godot/editor/x.cfg': 'editor', 'godot/.godot/debris_4086.bin': 'debris' },
  { manifest: false });

// Review round 1, case (c): a foreign archive that holds import state and new copies of tracked files.
const foreignFiles = {
  [A_CTEX]: 'imported:FOREIGN',
  'godot/.godot/debris_4086.bin': 'debris',
  'godot/ui/b.png.import': 'foreign settings that must never land\n',
  'godot/battle/battle.gd.uid': 'uid://foreign_battle\n',
};

function keyImportInputsAndPrefix() {
  const r = prepare(['key']);
  assert.equal(r.status, 0, r.out);
  const key = r.stdout.trim();
  assert.match(key, /^godot-import-inputs-v2-[0-9a-f]{16}-[0-9a-f]{16}-[0-9a-f]{16}-[0-9a-f]{64}$/, 'production import-inputs v2 shape');
  const engine = crypto.createHash('sha256').update(fs.readFileSync(path.join(tmp, 'bin/godot'))).digest('hex');
  const want = shadow.keysFromRepo(engine, repo);
  assert.equal(key, want.winner_key);
  assert.equal(r.output, `key=${want.winner_key}\nprefix=${want.winner_prefix}\n`, 'key writes both key and prefix to GITHUB_OUTPUT');
  const ghOut = prepare(['key', '--github-output']);
  assert.equal(ghOut.status, 0, ghOut.out);
  assert.equal(ghOut.stdout, `key=${want.winner_key}\nprefix=${want.winner_prefix}\n`);
  assert.equal(ghOut.output, `key=${want.winner_key}\nprefix=${want.winner_prefix}\n`);
  // checks.yml and cache_warm.yml both use prepare_godot.sh key --github-output, restore-keys, CACHE_MATCHED_KEY, and cold control.
  const checks = fs.readFileSync(path.join(root, '.github/workflows/checks.yml'), 'utf8').replace(/\r\n/g, '\n');
  const engineJob = checks.split('\n  godot-prepare:\n')[1].split('\n  standing-checks:')[0];
  assert.match(engineJob, /run: sh tools\/ci\/prepare_godot\.sh key --github-output/);
  assert.match(engineJob, /restore-keys: \|\n +\$\{\{ steps\.asset-key\.outputs\.prefix \}\}/);
  assert.match(engineJob, /CACHE_MATCHED_KEY: \$\{\{ steps\.assets\.outputs\.cache-matched-key \}\}/);
  assert.match(engineJob, /COLD_IMPORT_CONTROL:/);
  console.log('PASS import-inputs key: prepare_godot.sh emits godot-import-inputs-v2 primary key and importer-aware prefix');
}

const noStage = label => {
  for (const leftover of ['ci-import-stage', 'ci-import-stage.sha256', 'ci-import-stage.paths']) {
    assert.ok(!fs.existsSync(path.join(temp, leftover)), `${label}: no ${leftover} left behind`);
  }
};

function coldThenExact() {
  const cold = prepare(['import', 'false']);
  assert.equal(cold.status, 0, cold.out);
  assert.match(cold.out, /Asset import: cache miss, \d+ s, exit 0/);
  assert.equal(cold.output, 'hit=miss\n');
  assert.equal(cold.reimported, 2, 'a.png and b.png import; fx/test stays hidden');
  const before = fs.readFileSync(path.join(repo, A_CTEX));
  const sidecar = fs.readFileSync(path.join(repo, 'godot/ui/a.png.import'), 'utf8');
  const valid = pack();
  // Review round 1 (d): the archive lists every payload file in its manifest, one sha256 line each.
  const names = tarMembers(valid).map(m => m.name);
  assert.ok(names.includes(MANIFEST), names.join());
  assert.ok(names.includes(TRACKED_META), 'archive carries tracked .import metadata for partial-restore pruning');
  const lines = fs.readFileSync(path.join(repo, MANIFEST), 'utf8').trim().split('\n');
  assert.deepEqual(lines.map(l => l.replace(/^[0-9a-f]{64} [ *]/, '')).sort(), names.filter(n => n !== MANIFEST && !n.endsWith('/')).sort(),
    'one manifest line for every archived file but the manifest itself');
  assert.ok(lines.every(l => /^[0-9a-f]{64} [ *]godot\//.test(l)), lines.join('\n'));
  reset();
  fs.writeFileSync(cache, valid);
  const exact = prepare(['import', 'true']);
  assert.equal(exact.status, 0, exact.out);
  assert.match(exact.out, /Asset import: cache exact, \d+ s, exit 0/);
  assert.doesNotMatch(exact.out, /::warning::/);
  assert.equal(exact.output, 'hit=exact\n');
  assert.equal(exact.reimported, 0, 'an exact restore reimports nothing');
  assert.match(fs.readFileSync(summaryFile, 'utf8'), /Asset import: cache exact/);
  assert.ok(fs.readFileSync(path.join(repo, A_CTEX)).equals(before), 'restored bytes are the packed bytes');
  assert.equal(fs.readFileSync(path.join(repo, 'godot/ui/a.png.import'), 'utf8'), sidecar, 'the untracked sidecar is restored');
  assert.ok(!fs.existsSync(path.join(repo, MANIFEST)), 'the manifest is archive metadata, not import state');
  assert.ok(!fs.existsSync(path.join(repo, TRACKED_META)), 'tracked metadata is removed after restore');
  noStage('exact restore');
  console.log('PASS valid archive: cold miss imports 2; the pack carries a complete sha256 manifest and restores as an exact hit, ' +
    'byte for byte, reimporting 0, with no manifest or staging folder left');
  return valid;
}

function damaged(valid) {
  const members = tarMembers(valid);
  // (a) one flipped bit inside an imported file: still a valid tar archive that unpacks without complaint.
  const ctex = members.find(m => m.name === A_CTEX);
  const bitFlip = Buffer.from(valid);
  bitFlip[ctex.data + 3] ^= 0x04;
  // (b) cut at a 512-byte member boundary: GNU tar reads it to the end and exits 0, and godot/.godot/imported is there.
  const boundary = valid.subarray(0, members[members.length - 1].at);
  for (const [name, bytes] of [['single bit', bitFlip], ['member boundary', boundary]]) {
    fs.writeFileSync(path.join(tmp, 'premise.tar'), bytes);
    const listed = tarRun(tmp, '--force-local', '-tf', slash(path.join(tmp, 'premise.tar')));
    assert.equal(listed.status, 0, `${name}: GNU tar accepts it (${listed.stderr}), so tar's exit status alone proves nothing`);
    assert.match(listed.stdout, /^godot\/\.godot\/imported\//m, `${name}: and it holds godot/.godot/imported`);
  }
  // An extra file appended to a valid archive, outside its manifest.
  const appended = path.join(tmp, 'appended.tar');
  fs.writeFileSync(appended, valid);
  fs.mkdirSync(path.join(tmp, 'append-src/godot/.godot'), { recursive: true });
  fs.writeFileSync(path.join(tmp, 'append-src/godot/.godot/debris_4086.bin'), 'debris');
  gnuTar(path.join(tmp, 'append-src'), '--force-local', '-rf', slash(appended), 'godot/.godot/debris_4086.bin');
  const cases = [
    ['truncated', truncatedArchive(), /^tar could not read it to the end$/],
    ['corrupt', Buffer.from('not a tar archive at all'), /^tar could not read it to the end$/],
    ['no manifest', markerlessArchive(), /^it has no sha256 manifest/],
    ['evicted', null, /^no archive on disk$/],
    ['single bit', bitFlip, /^its files do not match its sha256 manifest/],
    ['member boundary', boundary, /^its files do not match its sha256 manifest/],
    ['appended', fs.readFileSync(appended), /^its files do not match its sha256 manifest/],
    // (c) a foreign archive that would overwrite tracked .import and .uid files, without and with a manifest.
    ['foreign, no manifest', archiveFrom('foreign-bare', foreignFiles, { manifest: false }), /^it has no sha256 manifest/],
    ['foreign over tracked files', archiveFrom('foreign-signed', foreignFiles), /^it would overwrite tracked files$/],
    ['outside godot/', archiveFrom('outside', { [A_CTEX]: 'x', 'ci-godot-tree': TREE }),
      /^its top level is not exactly godot\/$/],
    ['not a sidecar', archiveFrom('not-sidecar', { [A_CTEX]: 'x', 'godot/battle/added.gd': 'extends Node\n' }),
      /^it holds files outside godot\/\.godot that are not \.import or \.uid sidecars$/],
  ];
  for (const [name, bytes, why] of cases) {
    reset();
    if (bytes) fs.writeFileSync(cache, bytes); else fs.rmSync(cache, { force: true });
    const r = prepare(['import', 'true']);
    assert.equal(r.status, 0, name + ': ' + r.out);
    const warning = /::warning::Prepare Godot: the exact import cache was refused \((.+)\), so this run imports cold\./.exec(r.out);
    assert.ok(warning, name + ': ' + r.out);
    assert.match(warning[1], why, name);
    assert.match(r.out, /Asset import: cache damaged \(imported cold\), \d+ s, exit 0/, name);
    assert.equal(r.output, 'hit=damaged\n', name);
    assert.equal(r.reimported, 2, name + ': a genuine cold import of every asset');
    assert.ok(!fs.existsSync(path.join(repo, 'godot/.godot/debris_4086.bin')), name + ': no partial godot/.godot debris');
    assert.ok(!fs.existsSync(path.join(repo, 'godot/.godot/zz_big.bin')), name + ': no partly written file');
    assert.match(fs.readFileSync(path.join(repo, A_CTEX), 'utf8'), /^imported:A1\|/, name + ': fresh import, not stale bytes');
    assert.match(fs.readFileSync(path.join(repo, 'godot/ui/a.png.import'), 'utf8'), /uid:\/\/fresh/, name + ': no stale sidecar');
    assert.equal(fs.readFileSync(path.join(repo, 'godot/ui/b.png.import'), 'utf8'), 'tracked settings for b\n', name + ': tracked .import kept');
    assert.equal(fs.readFileSync(path.join(repo, 'godot/battle/battle.gd.uid'), 'utf8'), 'uid://tracked_battle\n', name + ': tracked .uid kept');
    assert.ok(!fs.existsSync(path.join(repo, 'godot/battle/added.gd')), name + ': no untracked file from the archive');
    assert.ok(!fs.existsSync(path.join(repo, 'ci-godot-tree')), name + ': nothing outside godot/');
    assert.ok(!fs.existsSync(path.join(repo, 'godot/fx/test/.gdignore')), name + ': the temporary .gdignore is removed');
    assert.equal(git('status', '--porcelain', '--untracked-files=no'), '', name + ': no tracked file changed');
    noStage(name);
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
  // A failed import fails the same way after a refused restore as on a miss: recovery never hides a real failure.
  reset();
  const failMiss = prepare(['import', 'false'], { FAKE_IMPORT_FAIL: '1' });
  reset();
  fs.writeFileSync(cache, bitFlip);
  const failDamaged = prepare(['import', 'true'], { FAKE_IMPORT_FAIL: '1' });
  for (const run of [failMiss, failDamaged]) {
    assert.notEqual(run.status, 0);
    assert.match(run.out, /ERROR: fake import failure/);
  }
  assert.equal(failDamaged.status, failMiss.status);
  console.log(`PASS refused archives (${cases.length} cases): truncated, corrupt, no manifest, evicted, one flipped bit, a ` +
    'member-boundary cut (GNU tar exits 0), an appended file, foreign archives over tracked .import and .uid files, a path ' +
    'outside godot/ and a non-sidecar file all warn, touch nothing, import cold and pass; tracked files kept; the recovered ' +
    'pack restores exactly; import failures still fail');
}

// Issue 4360 (Artoo review): verify partial (prefix) restore, changed .import options, removed/renamed assets,
// importer/addon/helper prefix invalidation, damaged partial fallback, and cold import control.
function partialAndColdControl(valid) {
  const snapshotImported = () => {
    const dir = path.join(repo, 'godot/.godot/imported');
    const out = {};
    for (const f of fs.readdirSync(dir).sort()) out[f] = fs.readFileSync(path.join(dir, f), 'utf8');
    return out;
  };
  const keyAndPrefix = () => {
    const r = prepare(['key', '--github-output']);
    assert.equal(r.status, 0, r.out);
    return Object.fromEntries(r.stdout.trim().split('\n').map(l => l.split(/=(.*)/s).slice(0, 2)));
  };
  const baseHead = git('rev-parse', 'HEAD');
  const baseKeys = keyAndPrefix();

  // 1. Cold import control skips restore even when a valid archive sits on disk, and labels output separately.
  reset();
  fs.writeFileSync(cache, valid);
  const coldCtrl = prepare(['import', 'true', baseKeys.key], { COLD_IMPORT_CONTROL: '1' });
  assert.equal(coldCtrl.status, 0, coldCtrl.out);
  assert.equal(coldCtrl.output, 'hit=cold-control\n');
  assert.match(coldCtrl.out, /Asset import: cache cold-control \(imported cold\), \d+ s, exit 0/);
  assert.equal(coldCtrl.reimported, 2, 'cold control ignores cached archive and imports all assets cold');

  // 2. Partial restore with modified tracked .import options ([params]): prune-partial removes ONLY b.png's stale
  //    imported output so Godot reimports b.png with new options while a.png stays warm, matching cold control.
  write('godot/ui/b.png.import', 'tracked settings for b v2 (changed channel remap)\n');
  git('commit', '-qam', 'change tracked .import options');
  const optKeys = keyAndPrefix();
  assert.notEqual(optKeys.key, baseKeys.key, 'changed tracked .import changes primary key');
  assert.equal(optKeys.prefix, baseKeys.prefix, 'changed tracked .import options keep prefix for incremental restore');
  reset();
  const coldOpts = prepare(['import', 'false']);
  assert.equal(coldOpts.status, 0, coldOpts.out);
  const expectedOpts = snapshotImported();
  reset();
  fs.writeFileSync(cache, valid);
  const partialOpts = prepare(['import', 'false', baseKeys.key]);
  assert.equal(partialOpts.status, 0, partialOpts.out);
  assert.equal(partialOpts.output, 'hit=partial\n');
  assert.match(partialOpts.out, /Asset import: cache partial, \d+ s, exit 0/);
  assert.equal(partialOpts.reimported, 1, 'only b.png reimported; a.png stayed warm from partial cache');
  assert.deepEqual(snapshotImported(), expectedOpts, 'partial restore after tracked .import edit matches cold control byte-for-byte');
  assert.match(fs.readFileSync(path.join(repo, B_CTEX), 'utf8'), /opts:tracked settings for b v2/);
  assert.ok(!fs.existsSync(path.join(repo, TRACKED_META)));

  // 3. Partial restore after removing and renaming assets: orphan imported outputs and orphan untracked .import
  //    sidecars are pruned so final imported folder matches cold control with zero extra or missing files.
  git('mv', 'godot/ui/a.png', 'godot/ui/a_moved.png');
  git('commit', '-qam', 'rename a.png to a_moved.png');
  const renameKeys = keyAndPrefix();
  assert.notEqual(renameKeys.key, optKeys.key);
  assert.equal(renameKeys.prefix, baseKeys.prefix);
  reset();
  const coldRename = prepare(['import', 'false']);
  assert.equal(coldRename.status, 0, coldRename.out);
  const expectedRename = snapshotImported();
  reset();
  fs.writeFileSync(cache, valid);
  const partialRename = prepare(['import', 'false', baseKeys.key]);
  assert.equal(partialRename.status, 0, partialRename.out);
  assert.equal(partialRename.output, 'hit=partial\n');
  assert.deepEqual(snapshotImported(), expectedRename, 'partial restore after rename matches cold control with zero orphan imports');
  assert.ok(!fs.existsSync(path.join(repo, 'godot/ui/a.png.import')), 'orphan untracked .import sidecar for removed a.png was pruned');

  // 4. Corrupted partial archive and partial archive without tracked metadata both fall back cold cleanly.
  reset();
  fs.writeFileSync(cache, Buffer.from('corrupt partial archive'));
  const badPartial = prepare(['import', 'false', baseKeys.key]);
  assert.equal(badPartial.status, 0, badPartial.out);
  assert.equal(badPartial.output, 'hit=damaged\n');
  assert.match(badPartial.out, /::warning::Prepare Godot: the partial import cache was refused/);
  assert.equal(badPartial.reimported, 2);
  assert.deepEqual(snapshotImported(), expectedRename);
  reset();
  const noMeta = archiveFrom('partial-no-meta', { [B_CTEX]: 'stale', 'godot/.godot/imported/x.md5': 'stale' });
  fs.writeFileSync(cache, noMeta);
  const missingMetaPartial = prepare(['import', 'false', baseKeys.key]);
  assert.equal(missingMetaPartial.status, 0, missingMetaPartial.out);
  assert.equal(missingMetaPartial.output, 'hit=damaged\n');
  assert.match(missingMetaPartial.out, /missing tracked import metadata/);
  assert.equal(missingMetaPartial.reimported, 2);
  assert.deepEqual(snapshotImported(), expectedRename);

  // 5. Changed addon script, helper script, or project.godot invalidates the PREFIX too (so old archive is never matched).
  write('godot/addons/test_imp/plugin.gd', 'v2\n');
  git('commit', '-qam', 'change addon script');
  const addonKeys = keyAndPrefix();
  assert.notEqual(addonKeys.prefix, baseKeys.prefix, 'addon script change must invalidate prefix');
  assert.notEqual(addonKeys.key, baseKeys.key);
  write('godot/tools/custom_post.gd', 'const H = preload("res://tools/custom_helper.gd")\n');
  write('godot/tools/custom_helper.gd', 'v1\n');
  write('godot/ui/b.png.import', '[params]\nimport_script/path="res://tools/custom_post.gd"\n');
  git('add', '-A');
  git('commit', '-qam', 'add .import-referenced script and helper');
  const scriptKeys = keyAndPrefix();
  assert.notEqual(scriptKeys.prefix, addonKeys.prefix, 'adding a .import-referenced script must invalidate prefix');
  write('godot/tools/custom_helper.gd', 'v2\n');
  git('commit', '-qam', 'edit transitive helper of .import script');
  const helperKeys = keyAndPrefix();
  assert.notEqual(helperKeys.prefix, scriptKeys.prefix, 'editing a transitive helper of a .import script must invalidate prefix');
  write('godot/battle/battle.gd', 'extends Node2D\n');
  git('commit', '-qam', 'ordinary gameplay script edit');
  assert.deepEqual(keyAndPrefix(), helperKeys, 'ordinary .gd script edit keeps both primary key and prefix');

  // Restore repo back to baseHead for subcommands().
  git('reset', '--hard', '-q', baseHead);
  git('clean', '-fdq');
  console.log('PASS partial restore & cold control: cold control isolated, changed .import options and renamed assets match cold control byte-for-byte, corrupt/metadata-less partial falls back cold, addon/helper/.import scripts invalidate prefix');
}

// The subcommands the issue 3975 shadow calls: archive writes the same layout, restore promotes or refuses with a reason.
function subcommands() {
  reset();
  const cold = prepare(['import', 'false']);
  assert.equal(cold.status, 0, cold.out);
  const tar = slash(path.join(temp, 'shadow-winner.tar'));
  const archived = prepare(['archive', tar]);
  assert.equal(archived.status, 0, archived.out);
  assert.ok(tarMembers(fs.readFileSync(tar)).some(m => m.name === MANIFEST));
  reset();
  const restored = prepare(['restore', tar]);
  assert.equal(restored.status, 0, restored.out);
  assert.equal(restored.stdout, '', 'nothing printed on success');
  assert.match(fs.readFileSync(path.join(repo, A_CTEX), 'utf8'), /^imported:A1\|/);
  assert.ok(!fs.existsSync(path.join(repo, TRACKED_META)), 'restore removes tracked metadata');
  reset();
  fs.writeFileSync(tar, archiveFrom('foreign-shadow', foreignFiles));
  const refused = prepare(['restore', tar]);
  assert.equal(refused.status, 1);
  assert.equal(refused.stdout, 'it would overwrite tracked files\n');
  assert.ok(!fs.existsSync(path.join(repo, 'godot/.godot')), 'a refused restore leaves no godot/.godot');
  assert.equal(git('status', '--porcelain', '--untracked-files=no'), '');
  noStage('shadow restore');
  assert.equal(prepare(['restore']).status, 2, 'restore needs an archive path');
  assert.equal(prepare(['other']).status, 2);
  console.log('PASS archive and restore subcommands: the shadow packs the same manifest layout and gets the same refusal');
}

try {
  keyImportInputsAndPrefix();
  const valid = coldThenExact();
  damaged(valid);
  partialAndColdControl(valid);
  subcommands();
  console.log('PASS prepare_godot_recovery_4086_tests: import-inputs key + prefix, manifest-verified exact/partial restore, cold control, refused archives import cold');
} finally {
  fs.rmSync(tmp, { recursive: true, force: true });
}
