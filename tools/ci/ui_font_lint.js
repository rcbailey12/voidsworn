'use strict';
// Issue 4446 (Refs 4366, R436): the UI has one font loader, godot/ui/theme/glass_shell.gd, and hand-set fonts may only go down.
// Scans the .gd files under ROOTS, test folders left out. Comments and strings do not count.
//   1. FontFile.new( is allowed only in the files of LOADERS, up to the count given there.
//   2. All add_theme_font_override( and add_theme_font_size_override( calls together stay at or under the baselines.
// Take fonts from glass_shell.gd or orders_kit.gd, and sizes from a theme type variation or OrdersKit.set_text_role.
// When a screen drops overrides, lower the baseline to the printed count in the same PR. Never raise it.
// Usage: node tools/ci/ui_font_lint.js [repo root]
const fs = require('node:fs');
const path = require('node:path');
const { scanGdScript } = require('./gd_graph');

const ROOTS = ['godot/ui', 'godot/scenes', 'godot/main', 'godot/render'];
const LOADERS = {
  'godot/ui/theme/glass_shell.gd': 1,
  'godot/ui/campaign/campaign_ui.gd': 1,   // until slice 4a-2b removes it
};
const OVERRIDES = { add_theme_font_override: 51, add_theme_font_size_override: 70 };

function sources(root) {
  return ROOTS.flatMap(dir => fs.readdirSync(path.join(root, dir), { recursive: true, withFileTypes: true })
    .filter(entry => entry.isFile() && entry.name.endsWith('.gd'))
    .map(entry => path.relative(root, path.join(entry.parentPath, entry.name)).replace(/\\/g, '/')))
    .filter(file => !file.split('/').includes('test')).sort()
    .map(file => ({ file, text: fs.readFileSync(path.join(root, file), 'utf8') }));
}

// files: [{ file, text }] with paths from the repo root.
function lint(files, loaders = LOADERS, overrides = OVERRIDES) {
  const problems = [];
  const totals = Object.fromEntries(Object.keys(overrides).map(name => [name, 0]));
  for (const { file, text } of files) {
    const code = scanGdScript(text).masked;
    const raw = [...code.matchAll(/\bFontFile\s*\.\s*new\s*\(/g)];
    const allowed = Object.hasOwn(loaders, file) ? loaders[file] : 0;
    if (raw.length > allowed) {
      const lines = raw.map(m => code.slice(0, m.index).split('\n').length).join(', ');
      problems.push(`${file}: ${raw.length} FontFile.new( at line ${lines}, ${allowed} allowed. Use glass_shell.gd's fonts`);
    }
    for (const name of Object.keys(totals)) totals[name] += [...code.matchAll(new RegExp(`\\b${name}\\s*\\(`, 'g'))].length;
  }
  for (const [name, total] of Object.entries(totals)) {
    if (total > overrides[name]) problems.push(`${name}: ${total} calls, the ceiling is ${overrides[name]}. Use a theme type or OrdersKit`);
  }
  return { problems, totals };
}

module.exports = { LOADERS, OVERRIDES, lint, sources };

if (require.main === module) {
  const files = sources(path.resolve(process.argv[2] || path.join(__dirname, '../..')));
  const { problems, totals } = lint(files);
  for (const problem of problems) console.log('  ' + problem);
  for (const [name, total] of Object.entries(totals)) {
    if (total < OVERRIDES[name]) console.log(`NOTE ${name}: lower the ceiling from ${OVERRIDES[name]} to ${total}`);
  }
  const counts = Object.entries(totals).map(([name, total]) => `${name} ${total} of ${OVERRIDES[name]}`).join(', ');
  console.log(`${problems.length ? 'FAIL' : 'PASS'}: ui_font_lint, ${files.length} files, ${counts}`);
  process.exitCode = problems.length ? 1 : 0;
}
