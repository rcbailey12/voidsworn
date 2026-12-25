'use strict';
const assert = require('assert');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { spawnSync } = require('child_process');
const repo = path.resolve(__dirname, '../../..');
const cwd = fs.mkdtempSync(path.join(os.tmpdir(), 'punctuation 1100 '));
const workflow = fs.readFileSync(path.join(repo, '.github/workflows/checks.yml'), 'utf8');
const step = workflow.split('No em dashes in changed text files')[1].split('      - name:')[0];
const script = /node (contrib\/\S+\.js)/.exec(step);
assert(script, 'standing workflow must use the punctuation CLI');
function git(...args) {
  const r = spawnSync('git', args, { cwd, encoding: 'utf8' });
  assert.equal(r.status, 0, r.stderr);
  return r.stdout.trim();
}
const mark = String.fromCodePoint(0x2014);
// Issue 4581 (Wave 1 PR A Review round 1 polish): both em (U+2014) and en (U+2013) must fire,
// so test fixtures carry one of each and the assertion lists both.
const enMark = String.fromCodePoint(0x2013);
const put = (name, text) => {
  fs.mkdirSync(path.join(cwd, path.dirname(name)), { recursive: true });
  fs.writeFileSync(path.join(cwd, name), text);
};
const snapshot = () => { git('add', '-A'); return git('write-tree'); };
git('init', '-q');
put('old-name.ps1', `existing text with ${mark} in a pure rename\n`);
put('notes.md', `existing text ${mark} in an edited file\nold second line\n`);
put('deleted-line.md', `keep this ${mark} line\nremove this ${mark} line\n`);
put('tools/old.ps1', Buffer.from(`\ufeffexisting ${mark} line\r\nold line\r\n`, 'utf16le'));
const base = snapshot();
fs.renameSync(path.join(cwd, 'old-name.ps1'), path.join(cwd, 'renamed path.ps1'));
put('notes.md', `existing text ${mark} in an edited file\nnew second line\n`);
put('deleted-line.md', `keep this ${mark} line\n`);
put('tools/old.ps1', Buffer.from(`\ufeffexisting ${mark} line\r\nnew line\r\n`, 'utf16le'));
// Issue 4581 (UI-BIBLE-LOCK-1, Wave 1 PR A, Refs 4366): `.json` is now linted (the game's tables carry player copy).
// The log, JSONL event stream, CSV, TSV and binary PNG files stay out.
for (const name of ['check.log', 'run.log.txt', 'events.jsonl', 'table.csv', 'table.tsv', 'assets/image.png']) {
  put(name, `record with ${mark} punctuation\n`);
}
function scan(head = snapshot()) {
  const r = spawnSync(process.execPath, [path.join(repo, script[1]), `${base}..${head}`], { cwd, encoding: 'utf8' });
  assert.ifError(r.error);
  return { status: r.status, output: r.stdout + r.stderr };
}
const good = scan();
assert.equal(good.status, 0, good.output);

put('tools/with spaces.bat', mark);
put('tools/normal.ps1', Buffer.from('\ufeff' + mark, 'utf16le'));
put('tools/big-endian.ps1', Buffer.from('\ufeff' + mark, 'utf16le').swap16());
put('.github/workflows/sample.yml', mark);
put('notes.md', `existing text ${mark} in an edited file\n+++ added line ${mark}\n`);
put('tools/old.ps1', Buffer.from(`\ufeffexisting ${mark} line\r\nadded line ${mark}\r\n`, 'utf16le'));
put('docs/sparse/checked.md', `new text ${mark}\n`);
put('docs/en-dash-prose.md', `prose with an en dash ${enMark} between ideas\n`);
// Issue 1488: Godot shader and resource text, .toml and .cmd files are text too.
// Issue 4581 (UI-BIBLE-LOCK-1, Wave 1 PR A): the game's JSON table files carry player copy; an em dash must fire there.
const added = ['godot/fx/glow.gdshader', 'godot/fx/common.gdshaderinc', 'godot/ships/look.tres', 'tools/sample.toml', 'tools/run.cmd', 'godot/rules/data/tables.json'];
for (const name of added) put(name, `x ${mark} y\n`);
if (process.platform !== 'win32') put('tools/with\na newline.sh', mark);

const badHead = snapshot();
// The delivery tree has the file even when a sparse checkout omits it, or when an unstaged edit disagrees with it.
fs.unlinkSync(path.join(cwd, 'docs/sparse/checked.md'));
put('notes.md', 'unstaged clean text\n');
const bad = scan(badHead);
assert.equal(bad.status, 1, bad.output);
assert.deepEqual(bad.output.trim().split(/\r?\n/).sort(), [
  'tools/with spaces.bat', 'tools/normal.ps1', 'tools/big-endian.ps1', '.github/workflows/sample.yml',
  'notes.md', 'tools/old.ps1', 'docs/sparse/checked.md', 'docs/en-dash-prose.md', ...added,
  ...(process.platform !== 'win32' ? ['tools/with\na newline.sh'] : []),
].map(name => 'Em dash found in added lines of ' + JSON.stringify(name)).sort());
console.log('PASS: added prose, source and JSON tables are checked (including sparse paths and UTF-16); unchanged, deleted, renamed, log, JSONL, CSV, TSV and binary lines do not fail');
