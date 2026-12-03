'use strict';

const fs = require('node:fs');
const path = require('node:path');

const ROOT = path.resolve(__dirname, '../../..');
const FINDINGS = 'contrib/opus/FINDINGS.md';
const LOOP = 'contrib/opus/LOOP.md';
const RULINGS = 'contrib/opus/findings';
const LATEST = 'contrib/opus/loop';
const LATEST_LIMIT = 15;
const RULING_FILE = /^(R[1-9]\d*)\.md$/;
const RULING_LINE = /^\|[ \t]*(R[1-9]\d*)[ \t]*\|.+\|[ \t]*$/;
const LATEST_FILE = /^(\d{4}-\d{2}-\d{2})T(\d{2})(\d{2})Z(?:-[a-z0-9]+(?:-[a-z0-9]+)*)?\.md$/;
const LATEST_LINE = /^[ \t]*(?:[-*][ \t]+)?LATEST\b/i;
const RULING_MARKER = /^<!-- rulings:(\d+)(?:-(\d+)|(\+))? -->$/;
const LATEST_MARKER = '<!-- latest -->';

function isBoardLog(file) {
  return file === LOOP ||
    (file.startsWith(RULINGS + '/') && RULING_FILE.test(file.slice(RULINGS.length + 1))) ||
    (file.startsWith(LATEST + '/') && LATEST_FILE.test(file.slice(LATEST.length + 1)));
}

const read = (root, file) => fs.readFileSync(path.join(root, file), 'utf8').replace(/\r\n/g, '\n');

function records(root, dir, parse) {
  return fs.readdirSync(path.join(root, dir), { withFileTypes: true }).map(entry => {
    const file = dir + '/' + entry.name;
    if (!entry.isFile()) throw new Error(file + ' must be a regular record file');
    const line = read(root, file).replace(/\n$/, '');
    if (!line || /[\r\n]/.test(line)) throw new Error(file + ' must hold exactly one line');
    return { file, line, ...parse(entry.name, line, file) };
  });
}

function readRulings(root) {
  const rulings = records(root, RULINGS, (name, line, file) => {
    const id = RULING_FILE.exec(name)?.[1];
    if (!id || RULING_LINE.exec(line)?.[1] !== id) {
      throw new Error(file + ' must be named for the ruling ID in its Markdown table row');
    }
    const number = Number(id.slice(1));
    if (!Number.isSafeInteger(number)) throw new Error(file + ' has an out-of-range ruling ID');
    const cells = line.trim().slice(1, -1).split('|');
    const status = cells.at(-1).trim();
    return { id, number, status, superseded: /^SUPERSEDED\b/i.test(status) };
  });
  return rulings.sort((a, b) => a.number - b.number);
}

function readLatest(root) {
  const rows = records(root, LATEST, (name, line, file) => {
    const stamp = LATEST_FILE.exec(name);
    if (!stamp || !LATEST_LINE.test(line)) {
      throw new Error(file + ' must use a UTC YYYY-MM-DDTHHMMZ name and hold one LATEST line');
    }
    const iso = `${stamp[1]}T${stamp[2]}:${stamp[3]}:00.000Z`;
    const time = Date.parse(iso);
    if (!Number.isFinite(time) || new Date(time).toISOString() !== iso) throw new Error(file + ' has an invalid UTC date');
    return {};
  });
  return rows.sort((a, b) => a.file < b.file ? 1 : -1);
}

function readLoopTemplate(root) {
  const template = read(root, LOOP);
  const lines = template.split('\n');
  if (lines.filter(line => line === LATEST_MARKER).length !== 1 || lines.some(line => LATEST_LINE.test(line))) {
    throw new Error(LOOP + ' must have one latest marker and no inline LATEST lines. Write LATEST lines in ' + LATEST);
  }
  return template;
}

function renderFindings(root) {
  const rulings = readRulings(root);
  const used = new Set();
  const text = read(root, FINDINGS).split('\n').flatMap(line => {
    if (/^\|\s*R\d+\s*\|/.test(line)) throw new Error(FINDINGS + ' has an inline ruling. Write rulings in ' + RULINGS);
    const marker = RULING_MARKER.exec(line);
    if (!marker) return [line];
    const first = Number(marker[1]);
    const last = marker[3] ? Infinity : Number(marker[2] || marker[1]);
    return rulings.filter(row => row.number >= first && row.number <= last).map(row => {
      if (used.has(row.id)) throw new Error(FINDINGS + ' places ' + row.id + ' more than once');
      used.add(row.id);
      return row.line;
    });
  }).join('\n');
  if (!rulings.length || used.size !== rulings.length) throw new Error(FINDINGS + ' does not place every ruling');
  return text;
}

function renderLoop(root) {
  const latest = readLatest(root).slice(0, LATEST_LIMIT).map(row => row.line).join('\n');
  return readLoopTemplate(root).replace(LATEST_MARKER, () => latest);
}

if (require.main === module) {
  try {
    const [view, ...extra] = process.argv.slice(2);
    const render = new Map([['FINDINGS.md', renderFindings], ['LOOP.md', renderLoop]]);
    if (extra.length || !render.has(view)) throw new Error('Usage: node contrib/opus/tools/board_logs.js FINDINGS.md|LOOP.md (prints Markdown)');
    process.stdout.write(render.get(view)(ROOT));
  } catch (error) {
    console.error(error.message);
    process.exitCode = 1;
  }
}

module.exports = { FINDINGS, LOOP, RULINGS, LATEST, LATEST_LIMIT, isBoardLog, readRulings, readLatest, readLoopTemplate, renderFindings, renderLoop };
