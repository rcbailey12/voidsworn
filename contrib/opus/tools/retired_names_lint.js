'use strict';
// Refs #2339: lint the live project guidance, not archived docs, review evidence or FINDINGS.
const fs = require('node:fs');
const path = require('node:path');
const checkInputs = require('./sparse_check_inputs');

const GUIDE_FILES = [
  'AGENTS.md', 'CLAUDE.md', 'GLOSSARY.md', 'HANDOFF.md', '.claude/hooks/README.md',
  'contrib/opus/LOOP.md', 'contrib/opus/briefs/muse_standing_rule.md', 'tools/pc/work/README.md',
];
const GUIDE_DIRS = ['docs', '.claude/rules'];
// Shots and per-ship build records describe the inputs at the time of a run.
// Top-level pipeline guidance, including the build-sheet schema, is live.
const RECORD_DIR = /^(?:docs\/(?:archive|shots)(?:\/|$)|docs\/ship_pipeline\/build_sheets\/[^/]+\/)/;
const JS = String.raw`(?<![\w.-])(?:data|battle|core)\.js(?![\w-]|\.\w)`;
const LEDGER = String.raw`\bE1\s+Ledger\b`;
const MUSE = String.raw`\bMuse\s+draws\b`;
const RETIRED = new RegExp([JS, MUSE, LEDGER].join('|'), 'gi');
const JS_REF = '\\x60?' + JS + '\\x60?';
const JS_LIST = JS_REF + '(?:(?:\\s*,\\s*(?:and\\s+)?|\\s+and\\s+)' + JS_REF + ')*';
const HISTORY = [
  // Match only the phrase marking a name retired, not its whole line or paragraph.
  new RegExp('\\b(?:retired|frozen|historical)(?:\\s+(?:root|browser|rules|JS|source|files?))*\\s+' + JS_LIST, 'gi'),
  new RegExp('\\(' + JS_LIST + '(?:,|\\s+and)?\\s*(?:the\\s+)?(?:campaign files(?: at the repo root)?)?\\)\\s+(?:are|were)\\s+(?:retired|frozen)\\b', 'gi'),
  new RegExp(JS_LIST + '\\s+(?:is|are|was|were)\\s+(?:retired|frozen|historical)\\b', 'gi'),
  new RegExp('\\b(?:replac(?:ed|ing)|retir(?:ed|ing))\\s+(?:the\\s+)?\\x60?' + LEDGER, 'gi'),
  new RegExp('(?:' + LEDGER + '|' + MUSE + ')[\\x60"\']?(?:\\s+rail)?\\s+(?:is|was)\\s+(?:retired|replaced)\\b', 'gi'),
  new RegExp('\\bretired\\s+(?:phrase|name|label|layout)\\s+[\\x60"\']?(?:' + MUSE + '|' + LEDGER + ')', 'gi'),
];

function livePath(file) {
  return /\.md$/i.test(file) && !RECORD_DIR.test(file) &&
    (GUIDE_FILES.includes(file) || GUIDE_DIRS.some(dir => file.startsWith(dir + '/')));
}

function findings(file, content) {
  if (!livePath(file) || /^HISTORY\b/i.test(content)) return [];
  const history = HISTORY.flatMap(pattern => Array.from(content.matchAll(pattern),
    hit => [hit.index, hit.index + hit[0].length]));
  return Array.from(content.matchAll(RETIRED)).filter(hit =>
    !history.some(([start, end]) => hit.index >= start && hit.index + hit[0].length <= end)
  ).map(hit => {
    const line = content.slice(0, hit.index).split('\n').length;
    return file + ':' + line + ': "' + hit[0].replace(/\s+/g, ' ') +
      '" is retired. Name the current source, seat or layout, or mark the reference as history.';
  });
}

function scan(root) {
  const files = GUIDE_FILES.slice();
  function walk(dir) {
    for (const entry of fs.readdirSync(path.join(root, dir), { withFileTypes: true })) {
      const file = dir + '/' + entry.name;
      if (entry.isDirectory() && !RECORD_DIR.test(file + '/')) walk(file);
      if (entry.isFile() && livePath(file)) files.push(file);
    }
  }
  GUIDE_DIRS.forEach(walk);
  // The PC lanes and CI omit build sheets, including the two top-level guides.
  const inputs = checkInputs(root);
  const omitted = inputs.skipped(path.join(root, 'docs/ship_pipeline/build_sheets')).filter(livePath);
  return [...new Set([...files, ...omitted])].sort().flatMap(file => findings(file, inputs.read(path.join(root, file))));
}

function selfTest() {
  const assert = require('node:assert/strict');
  const sample = 'docs/playbooks/example.md';
  for (const text of [
    'Read \x60data.js\x60 for weapon slots.', 'The source is BATTLE.JS.', 'Use ../core.js for the rules.',
    'Muse\n draws the new concept.', 'Use the E1 LEDGER layout.',
    'The retired data.js and battle.js are historical. Use core.js for hulls.',
    'KEEL replaced E1 Ledger. Use E1 Ledger for the next screen.',
  ]) assert.equal(findings(sample, text).length, 1, text);
  for (const text of [
    'The frozen root files data.js, core.js, battle.js are historical.',
    'The browser rules (data.js, core.js, battle.js and the campaign files at the repo root)\nare retired.',
    'KEEL opens the board, replacing the E1 Ledger rail.', 'E1 Ledger was replaced by KEEL.',
    'The phrase "Muse draws" was retired.', 'KEEL superseded the retired layout E1 Ledger.',
    'Godot is the rules source. The recording tool is sfx_data.js; rules_data.js is a helper.',
    'HISTORY: Old audit, not guidance.\nThe rules source is data.js.',
  ]) assert.deepEqual(findings(sample, text), [], text);
  for (const file of [
    'docs/archive/playbooks/old.md', 'docs/shots/old/README.md', 'docs/ship_pipeline/build_sheets/ship/README.md',
    'contrib/muse/reviews/old.md', 'contrib/opus/FINDINGS.md',
  ]) {
    assert.deepEqual(findings(file, 'Use data.js as the source.'), [], file);
  }
  for (const file of [
    'AGENTS.md', '.claude/rules/ships.md', 'docs/ship_pipeline/RECIPE.md', 'docs/ship_pipeline/build_sheets/manifest_schema.md',
  ]) {
    assert.match(findings(file, 'Live guide.\n\nRead data.js for weapon slots.')[0], /:3: "data\.js"/);
  }
  console.log('PASS: retired-name fixtures reject live instructions and preserve history');
}

if (process.argv.includes('--self-test')) {
  selfTest();
} else {
  const results = scan(process.env.VS_ROOT || path.resolve(__dirname, '../../..'));
  if (results.length) {
    console.error(results.join('\n'));
    console.error('FAIL: ' + results.length + ' retired name references in live docs');
    process.exitCode = 1;
  } else {
    console.log('PASS: no retired names used as current in live docs');
  }
}
