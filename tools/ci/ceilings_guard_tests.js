'use strict';
// Refs #4685. The standing row exercises both mutations and the actual candidate.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const { files, readBase, check } = require('./ceilings_guard');
const { lint: lintFonts } = require('./ui_font_lint');

const root = path.resolve(__dirname, '../..');
const env = { ...process.env };
for (const name of ['GIT_DIR', 'GIT_WORK_TREE', 'GIT_INDEX_FILE', 'GIT_COMMON_DIR']) delete env[name];

function fixtures() {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'ceilings-'));
  const git = (...args) => execFileSync('git', ['-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.invalid',
    '-c', 'commit.gpgSign=false', '-c', 'core.hooksPath=disabled-hooks', ...args], { cwd: tmp, env, stdio: 'pipe' });
  const write = (file, value) => fs.writeFileSync(path.join(tmp, file), value);
  const voice = 'tools/ci/ui_voice_lint_baseline.json';
  const font = 'tools/ci/ui_font_lint.js';
  const laws = 'tools/ci/ui_static_laws_lint.js';
  const big = 'tools/ci/big_files_allowlist.json';
  const fx = 'contrib/opus/tools/authored_fx_allow.json';
  const checks = 'contrib/opus/tools/checks_baseline.json';
  const seed = {
    [voice]: JSON.stringify({ ceilings: { V02_semicolon: 4, 'rules.V02_semicolon': 1, V16_hunt_timer: 0 } }),
    [font]: "const LOADERS = { 'a.gd': 1 };\nconst OVERRIDES = { size: 5 };\nconst MAX_FONT = 3;",
    [laws]: "const RAW_SCREENS = new Set(['a.gd']);\nconst SIGNALS = { 'b.gd': 'pressed' };",
    [big]: JSON.stringify({ limitBytes: 20, exemptPrefixes: ['art/'], files: { 'a.png': 50 } }),
    [fx]: JSON.stringify([{ file: 'a.gd', function: 'draw', shapes: { noise: 3 } }]),
    [checks]: JSON.stringify({ namingHardHits: 2 }),
  };
  try {
    git('init', '-q', '-b', 'main');
    for (const file of files) {
      fs.mkdirSync(path.dirname(path.join(tmp, file)), { recursive: true });
      write(file, seed[file]);
    }
    git('add', '.');
    git('commit', '-qm', 'Seed ceilings (Refs #4685)');
    const trusted = readBase(tmp, 'main', env);
    assert.deepEqual(check(tmp, trusted), []);
    assert.throws(() => readBase(tmp, 'missing-base', env));
    // The override keys choose which APIs are scanned. Only a present zero rejects the first call.
    const planted = [{ file: 'screen.gd', text: 'label.add_theme_font_size_override("font_size", 20)' }];
    assert.equal(lintFonts(planted, {}, { add_theme_font_size_override: 0 }).problems.length, 1);
    assert.equal(lintFonts(planted, {}, {}).problems.length, 0);
    for (const [file, before, after, expected] of [
      [voice, ':4', ':3'],
      [voice, '"V02_semicolon":4,', ''],
      [voice, ',"V16_hunt_timer":0', ''],
      [voice, '"ceilings"', '"other"', 'expected ceiling map'],
      [voice, ':4', ':5', 'V02_semicolon'],
      [voice, ':1', ':2', 'rules.V02_semicolon'],
      [voice, ':4', ':4,"new":1', 'new'],
      [voice, ':4', ':4,"new":0'],
      [voice, ':4', ':"4"', 'invalid'],
      [voice, ':4', ':-1', 'invalid'],
      [font, 'size: 5', 'size: 4'],
      [font, 'size: 5', 'size: 0'],
      [font, 'size: 5', '', 'missing ceiling OVERRIDES.size'],
      [font, 'const OVERRIDES = { size: 5 };', '', 'missing or invalid OVERRIDES'],
      [font, 'const MAX_FONT = 3;', '', 'missing ceiling MAX_FONT'],
      [font, 'size: 5', 'size: 6', 'OVERRIDES.size'],
      [font, 'size: 5', 'size: 5 + 1', 'OVERRIDES'],
      [font, 'MAX_FONT = 3', 'MAX_FONT = 4', 'MAX_FONT'],
      [font, "'a.gd': 1", "'a.gd': 2", 'LOADERS'],
      [font, "'a.gd': 1", ''],
      [laws, "'a.gd'", "'a.gd', 'c.gd'", 'RAW_SCREENS'],
      [laws, "'a.gd'", ''],
      [laws, 'pressed', 'released', 'SIGNALS'],
      [big, '50', '51', 'a.png'],
      [big, '20', '21', 'limitBytes'],
      [big, 'art/', 'more/', 'exemptPrefixes'],
      [fx, ':3', ':2'],
      [fx, ':3', ':4', 'noise'],
      [fx, 'draw', 'paint', 'paint'],
      [checks, ':2', ':1'],
      [checks, ':2', ':3', 'namingHardHits'],
      [checks, '"namingHardHits":2', '', 'invalid ceiling namingHardHits'],
      [checks, ':2', ':"2"', 'invalid ceiling namingHardHits'],
      [checks, ':2', ':-1', 'invalid ceiling namingHardHits'],
    ]) {
      assert.ok(seed[file].includes(before));
      write(file, seed[file].replace(before, after));
      const errors = check(tmp, trusted);
      if (expected) assert.ok(errors.some(e => e.includes(file) && e.includes(expected)), file + ' ' + after + ': ' + errors);
      else assert.deepEqual(errors, []);
      write(file, seed[file]);
    }
    for (const file of files) {
      fs.unlinkSync(path.join(tmp, file));
      assert.ok(check(tmp, trusted).some(e => e.includes(file)), file + ' deleted');
      write(file, '{}');
      assert.ok(check(tmp, trusted).some(e => e.includes(file)), file + ' malformed');
      write(file, seed[file]);
    }
    git('rm', '-q', voice);
    git('commit', '-qm', 'Remove base fixture (Refs #4685)');
    assert.throws(() => readBase(tmp, 'HEAD', env), /ui_voice_lint_baseline/);
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
}

fixtures();
const ref = process.env.CI_PLAN_MAIN || 'origin/main';
const problems = check(root, readBase(root, ref, env));
assert.deepEqual(problems, [], problems.join('\n'));
console.log('PASS ceilings_guard_tests (temporary Git repo and candidate against ' + ref + ')');
