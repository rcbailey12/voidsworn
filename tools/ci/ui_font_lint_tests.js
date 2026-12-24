'use strict';
// Issue 4446: the UI font lint passes the repo and fails a planted loader or a planted font override.
const assert = require('node:assert/strict');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const { LOADERS, lint, sources } = require('./ui_font_lint');

const cli = spawnSync(process.execPath, [path.join(__dirname, 'ui_font_lint.js')], { encoding: 'utf8' });
assert.equal(cli.status, 0, cli.stdout + cli.stderr);
assert.match(cli.stdout, /^PASS: ui_font_lint, \d+ files/m);

const repo = sources(path.resolve(__dirname, '../..'));
const names = repo.map(f => f.file);
assert.ok(Object.keys(LOADERS).every(file => names.includes(file)), 'both listed loaders are scanned');
assert.ok(names.some(file => file.startsWith('godot/scenes/')) && !names.some(file => file.includes('/test/')));
const { problems, totals } = lint(repo);
assert.deepEqual(problems, []);

// Hold the ceilings at today's counts, so a later drop below them cannot hide a planted call.
const plant = (file, text) => lint([...repo.filter(f => f.file !== file),
  { file, text: (repo.find(f => f.file === file)?.text ?? '') + '\n' + text }], LOADERS, totals).problems;
const fresh = 'godot/ui/fresh_screen.gd';
for (const file of [fresh, 'godot/ui/battle/brand.gd', ...Object.keys(LOADERS)]) {
  const found = plant(file, 'func planted():\n\treturn FontFile.new()\n');
  assert.equal(found.length, 1, file);
  assert.ok(found[0].startsWith(file + ': ') && found[0].includes('FontFile.new('), found[0]);
}
for (const name of Object.keys(totals)) {
  const found = plant(fresh, `func planted(l):\n\tl.${name}("font", null)\n`);
  assert.equal(found.length, 1, name);
  assert.ok(found[0].startsWith(`${name}: ${totals[name] + 1} calls`), found[0]);
}
assert.deepEqual(plant(fresh, '# FontFile.new()\nvar s := "add_theme_font_override("\n'), [], 'comments and strings do not count');
console.log('PASS: ui_font_lint_tests');
