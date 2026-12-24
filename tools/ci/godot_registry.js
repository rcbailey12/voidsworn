'use strict';
// Issue 4408 (R595): the one reader of the headless Godot check list. The full list is every row of
// godot/tools/ci/godot_checks.txt plus one plain row for each godot/**/test/*_check.gd or *_test.gd that has no row.
// A row is still needed for setup, arguments, a gpu or retired check, or any other file name.
// Usage: node tools/ci/godot_registry.js --list <godot folder>
//   stdout: the full list, one class|script|setup|args|reason row per line, without comments or removed rows.
//   stderr: one "  list: FAIL, ..." block per problem. Exit 0 = whole, 1 = listed with problems, 2 = no list at all.
//   GODOT_CHECKS_TIMES names another times file. A relative path starts at the godot folder, as in run_checks.sh's shard plan.
// Keep this file free of other repo modules: run_checks.sh and the PC runner start it on its own.
const fs = require('node:fs');
const path = require('node:path');

const LIST = 'tools/ci/godot_checks.txt';
const TIMES = 'tools/ci/godot_check_times.txt';
const CLASSES = ['headless', 'gpu', 'retired', 'removed'];
const TEST_SCRIPT = /(?:^|\/)test\/.*\.gd$/;
// run_checks.sh uses the bare name for folders and arguments, so an unusual path needs a person to look at it.
const PLAIN_SCRIPT = /^(?:[A-Za-z0-9_.-]+\/)*test\/(?:[A-Za-z0-9_.-]+\/)*[A-Za-z0-9_-]+_(?:check|test)\.gd$/;
// A removed row excuses a deleted check, so it must name one real test script path: no bare name, no step out of the folder.
const isTestPath = script => TEST_SCRIPT.test(script) && !/[\s\\:]/.test(script) && !script.startsWith('/') &&
  script.split('/').every(part => part && part !== '.' && part !== '..');
const AUTO_REASON = 'found by name (R595)';
const nameOf = script => path.posix.basename(script, '.gd');
const linesOf = text => text.split(/\r?\n/).filter(line => line && !line.startsWith('#'));
const repeats = values => [...new Set(values.filter((value, i) => values.indexOf(value) !== i))];

// Every .gd file below a test folder, relative to godot/. The import cache and the built files hold no checks.
function testScripts(godotDir) {
  const found = [];
  const walk = (dir, prefix) => {
    for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
      const rel = prefix + entry.name;
      if (entry.isDirectory()) {
        if (rel !== '.godot' && rel !== 'gen') walk(path.join(dir, entry.name), rel + '/');
      } else if (TEST_SCRIPT.test(rel)) found.push(rel);
    }
  };
  walk(godotDir, '');
  return found.sort();
}

const wellFormed = row => row.length === 5 && row.every(field => field.trim()) && CLASSES.includes(row[0]) &&
  (row[0] !== 'removed' || (isTestPath(row[1]) && row[2] === '-' && row[3] === '-' && row[4].trim() !== '-'));

// files: the test scripts that exist. Returns the full list and everything wrong with it.
function build({ text, files, times = '' }) {
  const lines = linesOf(text);
  const rows = lines.map(line => line.split('|'));
  // A malformed removed row is reported below and excuses nothing.
  const removed = rows.filter(row => row[0] === 'removed' && wellFormed(row)).map(row => row[1]);
  const live = rows.filter(row => row[0] !== 'removed').map(row => row[1]);
  const listed = new Set([...live, ...removed]);
  const onDisk = new Set(files);
  const unlisted = files.filter(file => !listed.has(file));
  const auto = unlisted.filter(file => PLAIN_SCRIPT.test(file)).map(file => `headless|${file}|-|-|${AUTO_REASON}`);
  const all = [...lines.filter((line, i) => rows[i][0] !== 'removed'), ...auto];
  const headless = [...new Set(all.map(line => line.split('|')).filter(row => row[0] === 'headless' && row[1]).map(row => row[1]))];

  const timeLines = linesOf(times);
  const timed = timeLines.map(line => line.split(' ')[0]);
  const known = new Set([...files, ...removed].map(nameOf));
  const missing = unlisted.filter(file => !PLAIN_SCRIPT.test(file));
  const problems = [
    ['test scripts not in godot_checks.txt (only a plain *_check.gd or *_test.gd needs no row)', missing],
    ['listed but missing (delete the row, or turn it into removed|<path>|-|-|<reason>)', live.filter(file => file && !onDisk.has(file))],
    ['marked removed but still there', removed.filter(file => onDisk.has(file))],
    ['listed twice', repeats([...live, ...removed].filter(Boolean))],
    ['headless checks that share a file name', repeats(headless.map(nameOf))],
    ['lines that are not class|script|setup|args|reason (a removed row is removed|<folders>/test/<name>.gd|-|-|<reason>)',
      lines.filter((line, i) => !wellFormed(rows[i]))],
    ['godot_check_times.txt names a check twice (keep one line; refresh with contrib/opus/tools/check_times.js)', repeats(timed)],
    ['godot_check_times.txt lines that are not "name N"', timeLines.filter(line => !/^\S+ \d+$/.test(line))],
    ['godot_check_times.txt names a check that no longer exists (restore it, or add removed|<path>|-|-|<reason> to godot_checks.txt)',
      [...new Set(timed)].filter(name => !known.has(name))],
  ].filter(([, items]) => items.length).map(([what, items]) => ({ what, items }));
  return { lines: all, missing, problems };
}

const read = file => fs.existsSync(file) ? fs.readFileSync(file, 'utf8') : '';
function load(godotDir, timesFile = path.join(godotDir, TIMES)) {
  return build({ text: fs.readFileSync(path.join(godotDir, LIST), 'utf8'), files: testScripts(godotDir), times: read(timesFile) });
}

// The full list as text, for the selectors. They read what is there; run_checks.sh is what fails on a problem.
const listText = godotDir => load(godotDir).lines.join('\n') + '\n';

module.exports = { build, listText, load, testScripts };

if (require.main === module) {
  try {
    const [mode, dir, ...rest] = process.argv.slice(2);
    if (mode !== '--list' || !dir || rest.length) throw new Error('usage: node tools/ci/godot_registry.js --list <godot folder>');
    const { lines, problems } = load(dir, path.resolve(dir, process.env.GODOT_CHECKS_TIMES || TIMES));
    for (const { what, items } of problems) {
      fs.writeSync(2, `  list: FAIL, ${what}:\n` + items.map(item => `    ${item}\n`).join(''));
    }
    process.stdout.write(lines.join('\n') + '\n');
    process.exitCode = problems.length ? 1 : 0;
  } catch (error) {
    console.error('FAIL: no Godot check list: ' + error.message);
    process.exitCode = 2;
  }
}
