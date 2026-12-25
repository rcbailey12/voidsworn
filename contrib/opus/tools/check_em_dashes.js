'use strict';
const fs = require('fs');
const os = require('os');
const path = require('path');
const { execFileSync, spawnSync } = require('child_process');

const revision = process.argv[2] || 'origin/main...HEAD';
const maxBuffer = 64 * 1024 * 1024;
const git = args => execFileSync('git', args, { maxBuffer });
// Source, config and prose only. Logs (`.log.txt`, `.jsonl`), CSV and TSV are not copy to lint.
// Issue 4581 (UI-BIBLE-LOCK-1, Wave 1 PR A, Refs 4366): add `.json` because the game's table files (campaign_tables.json,
// tables.json) hold every player-facing line in JSON, and the voice gate must catch em / en dashes there too. `.jsonl`
// stays out: log event streams are not copy.
const text = /\.(?:bat|cfg|cmd|css|gd|gdshader|gdshaderinc|godot|html|import|js|json|md|mjs|patch|ps1|py|sh|svg|toml|tres|tscn|txt|uid|ya?ml)$/i;
// Neon R1 polish: the comment above promises both em (U+2014) and en (U+2013) coverage, so the pattern catches both.
const mark = new RegExp('[' + String.fromCodePoint(0x2013) + String.fromCodePoint(0x2014) + ']');

function decode(bytes) {
  // Windows PowerShell 5.1 can write scripts as UTF-16. Diff the decoded lines, not the raw bytes.
  if (bytes[0] === 0xff && bytes[1] === 0xfe) return new TextDecoder('utf-16le').decode(bytes);
  if (bytes[0] === 0xfe && bytes[1] === 0xff) return new TextDecoder('utf-16be').decode(bytes);
  return bytes.toString('utf8').replace(/^\uFEFF/, '');
}

function addedMark(before, after) {
  if (!mark.test(before)) return true;
  if (before === after) return false;
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'dash-diff-'));
  try {
    fs.writeFileSync(path.join(dir, 'before'), before);
    fs.writeFileSync(path.join(dir, 'after'), after);
    const diff = spawnSync('git', ['diff', '--no-index', '--no-ext-diff', '--no-textconv', '--no-color',
      '--text', '--unified=0', '--output-indicator-new=+', '--', 'before', 'after'],
    { cwd: dir, encoding: 'utf8', maxBuffer });
    if (diff.error) throw diff.error;
    if (diff.status !== 0 && diff.status !== 1) throw new Error('Could not compare added lines: ' + diff.stderr);
    const firstHunk = diff.stdout.indexOf('\n@@ ');
    return firstHunk !== -1 && diff.stdout.slice(firstHunk).split('\n').some(line => line.startsWith('+') && mark.test(line));
  } finally {
    for (const name of ['before', 'after']) fs.rmSync(path.join(dir, name), { force: true });
    fs.rmdirSync(dir);
  }
}

// Raw entries give us both blob IDs, including across renames and in sparse checkouts. For a range, read the
// exact trees being checked, not the worktree (the PC smoke checker passes the staged delivery tree).
const entries = git(['diff', '--raw', '-z', '--no-abbrev', '--find-renames', '--diff-filter=ACMRT', revision, '--'])
  .toString('utf8').split('\0');
for (let i = 0; i < entries.length - 1;) {
  const [oldMode, newMode, oldBlob, newBlob, status] = entries[i++].split(' ');
  let file = entries[i++];
  if (/^[RC]/.test(status)) file = entries[i++];
  if (!/^100/.test(newMode) || !text.test(file) || /\.log\.txt$/i.test(file)) continue;
  const after = decode(/^0+$/.test(newBlob)
    ? (fs.existsSync(file) ? fs.readFileSync(file) : git(['show', ':' + file])) : git(['cat-file', 'blob', newBlob])).replace(/\r\n/g, '\n');
  if (!mark.test(after)) continue;
  const before = /^:100/.test(oldMode) ? decode(git(['cat-file', 'blob', oldBlob])).replace(/\r\n/g, '\n') : '';
  if (addedMark(before, after)) {
    console.error('Em dash found in added lines of ' + JSON.stringify(file));
    process.exitCode = 1;
  }
}
if (!process.exitCode) console.log('No em dashes in added source, config or prose lines.');
