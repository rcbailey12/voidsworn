'use strict';
// Refs #2339: lint the live project guidance, not archived docs, review evidence or FINDINGS.
const fs = require('node:fs');
const path = require('node:path');
const LOOP = 'contrib/opus/LOOP.md';

const GUIDE_FILES = [
  'AGENTS.md', 'CLAUDE.md', 'GLOSSARY.md', 'HANDOFF.md', '.claude/hooks/README.md',
  LOOP, 'contrib/opus/briefs/muse_standing_rule.md', 'tools/pc/work/README.md',
];
const GUIDE_DIRS = ['docs', '.claude/rules', '.agents/skills'];
const inputGlobs = [...GUIDE_FILES, ...GUIDE_DIRS.map(dir => dir + '/'), 'contrib/opus/tools/retired_names_lint.js',
  'contrib/opus/tools/sparse_check_inputs.js'];
// Quotes, shots and per-ship build records describe what was said or done at the time.
// Top-level pipeline guidance, including the build-sheet schema, is live. FINDINGS is outside the guide paths.
const RECORD_DIR = /^(?:docs\/(?:archive|shots|words)(?:\/|$)|docs\/ship_pipeline\/build_sheets\/[^/]+\/)/;
const JS = String.raw`(?<![\w.-])(?:data|battle|core)\.js(?![\w-]|\.\w)`;
const NAMES = [
  JS, '\\bE1[\\s_-]+Ledger\\b', '(?<![\\w.-])ledger\\.gd(?![\\w-]|\\.\\w)',
  "\\bMuse(?:\\s+draws|\\s+image\\s+rounds|['\u2019]s\\s+image\\s+models)\\b",
  '\\b(?:both\\s+)?rules\\s+(?:twins?|copies)\\b',
].join('|');
const RETIRED = new RegExp(NAMES, 'gi');
const OPEN_QUOTE = '[\\x60"\'\u2018\u201c]?';
const CLOSE_QUOTE = '[\\x60"\'\u2019\u201d]?';
const JS_REF = OPEN_QUOTE + JS + CLOSE_QUOTE;
const JS_LIST = JS_REF + '(?:(?:\\s*,\\s*(?:and\\s+)?|\\s+and\\s+)' + JS_REF + ')*';
const REF = OPEN_QUOTE + '(?:[\\w.-]+/)*(?:' + NAMES + ')' + CLOSE_QUOTE;
const OLD_FILES = '\\b(?:retired|frozen|historical)(?:\\s+(?:root|browser|rules|JS|source|files?))*\\s+';
const RETIREMENT = '(?:retired|frozen|historical|replaced|superseded)';
const HISTORY = [
  // Match only the phrase marking a name retired, not its whole line or paragraph.
  new RegExp(OLD_FILES + '\\(?' + JS_LIST, 'gi'),
  new RegExp('\\(' + JS_LIST + '(?:,|\\s+and)?\\s*(?:the\\s+)?(?:campaign files(?: at the repo root)?)?\\)\\s+(?:are|were)\\s+(?:retired|frozen)\\b', 'gi'),
  new RegExp('(?:' + JS_LIST + '|' + REF + ')(?:\\s+rail)?(?:\\s+(?:is|are|was|were)\\s+|,\\s*)' + RETIREMENT + '\\b', 'gi'),
  new RegExp('\\b(?:replac(?:ed|ing)|retir(?:ed|ing)|supersed(?:ed|ing)|moved\\s+from)\\s+(?:the\\s+)?' + REF, 'gi'),
  new RegExp('\\bretired\\s+(?:(?:phrase|name|label|layout|file|source)\\s+)?' + REF, 'gi'),
  new RegExp("\\b(?:do not|don['\u2019]t|never|no longer)\\s+(?:read|use|edit|change|open|follow)\\s+(?:the\\s+)?" + REF, 'gi'),
  // An attributed quote can wrap within a paragraph. It cannot swallow the next paragraph or heading.
  /\bRyan(?:[ \t]*\([^)\r\n]*\))?:[ \t]*(?:"(?:(?!\r?\n[ \t]*(?:\r?\n|#))[^"])*"|\u201c(?:(?!\r?\n[ \t]*(?:\r?\n|#))[^\u201d])*\u201d)/gi,
];
const LOOP_HISTORY = /^[ \t]*(?:[-*][ \t]+)?(?:LATEST\b|\*\*Summary,)[^\r\n]*/gim;

function livePath(file) {
  return /\.md$/i.test(file) && !RECORD_DIR.test(file) &&
    (GUIDE_FILES.includes(file) || GUIDE_DIRS.some(dir => file.startsWith(dir + '/')));
}

function findings(file, content) {
  if (!livePath(file)) return [];
  const patterns = file === LOOP ? [...HISTORY, LOOP_HISTORY] : HISTORY;
  const history = patterns.flatMap(pattern => Array.from(content.matchAll(pattern),
    hit => [hit.index, hit.index + hit[0].length]));
  return Array.from(content.matchAll(RETIRED)).filter(hit =>
    !history.some(([start, end]) => hit.index >= start && hit.index + hit[0].length <= end)
  ).map(hit => {
    const line = content.slice(0, hit.index).split('\n').length;
    return file + ':' + line + ': "' + hit[0].replace(/\s+/g, ' ') +
      '" is retired. Name the current source, seat or layout, or mark the reference as history.';
  });
}

function scanGuides(root, guideFiles, guideDirs) {
  const files = guideFiles.slice();
  const inputs = require('./sparse_check_inputs')(root);
  function walk(dir) {
    for (const entry of fs.readdirSync(path.join(root, dir), { withFileTypes: true })) {
      const file = dir + '/' + entry.name;
      if (entry.isDirectory() && !RECORD_DIR.test(file + '/')) walk(file);
      if (entry.isFile() && livePath(file)) files.push(file);
    }
  }
  // Lean checkouts omit some live guides too, such as the top-level build-sheet schema.
  for (const dir of guideDirs) {
    const absolute = path.join(root, dir);
    const skipped = inputs.skipped(absolute);
    if (fs.existsSync(absolute) || !skipped.length) walk(dir);
    files.push(...skipped.filter(livePath));
  }
  return [...new Set(files)].sort().flatMap(file => findings(file, inputs.read(path.join(root, file))));
}

function selfTest() {
  const assert = require('node:assert/strict');
  const sample = 'docs/playbooks/example.md';
  for (const text of [
    'Read \x60data.js\x60 for weapon slots.', 'The source is BATTLE.JS.', 'Use ../core.js for the rules.',
    'Muse\n draws the new concept.', 'Use the E1 LEDGER layout.',
    'Use E1_ledger for battle.', 'Use E1-Ledger for battle.', 'Edit godot/ui/battle/ledger.gd for the HUD.',
    'Muse image rounds supply the next concepts.', "Use Muse's image models for ships.",
    'Update both rules twins.', 'Keep the rules copies in sync.',
    'Use "data.js" for the rules.', 'Use "E1 Ledger" on the battle screen.',
    'HISTORY: browser port\n\n## Current process\nUse data.js as the rules source.',
    'The retired data.js and battle.js are historical. Use core.js for hulls.',
    'KEEL replaced E1 Ledger. Use E1 Ledger for the next screen.',
    'Do not use data.js as a rules source. Use core.js instead.',
    'Ryan: "Back then the layout was E1 Ledger." Use E1 Ledger today.',
    'Ryan: "An unfinished quote.\n\n## Current process\nUse data.js instead of "Godot".',
  ]) assert.equal(findings(sample, text).length, 1, text);
  for (const text of [
    'The frozen root files data.js, core.js, battle.js are historical.',
    'The browser rules (data.js, core.js, battle.js and the campaign files at the repo root)\nare retired.',
    'KEEL opens the board, replacing the E1 Ledger rail.', 'E1 Ledger was replaced by KEEL.',
    'The phrase "Muse draws" was retired.', 'KEEL superseded the retired layout E1 Ledger.',
    'data.js was replaced by godot/rules/data/tables.json.', 'Moved from data.js to tables.json in R422.',
    'R210 picked E1 Ledger, superseded by KEEL (issue 1021).',
    'The frozen root files (data.js, core.js, battle.js) stay untouched.',
    'Do not use data.js as a rules source. Use the Godot tables.',
    'The retired name "data.js" is kept for history.', 'The retired layout \u201cE1 Ledger\u201d is kept for history.',
    'The retired E1 Ledger is shown in the old screenshot.',
    'Ryan (Nov 2): "The source for that browser build was data.js."',
    'Ryan: "On the browser build,\nI used data.js."',
    'Godot is the rules source. The recording tool is sfx_data.js; rules_data.js is a helper.',
  ]) assert.deepEqual(findings(sample, text), [], text);
  const mergeNote = 'LATEST Nov 29 19:00 UTC (Board): merged PR 2352 (data.js, E1 Ledger, Muse draws).';
  assert.deepEqual(findings(LOOP, mergeNote + '\r\n- ' + mergeNote +
    '\r\n**Summary, Nov 29:** data.js and E1 Ledger were discussed.'), []);
  assert.match(findings(LOOP, mergeNote + '\r\nUse E1 Ledger now.')[0], /:2: "E1 Ledger"/);
  assert.equal(findings(sample, mergeNote).length, 3, 'LATEST is history only in LOOP');
  for (const file of [
    'docs/archive/playbooks/old.md', 'docs/words/2026-11.md', 'docs/shots/old/README.md',
    'docs/ship_pipeline/build_sheets/ship/README.md',
    'contrib/muse/reviews/old.md', 'contrib/opus/FINDINGS.md',
  ]) {
    assert.deepEqual(findings(file, 'Use data.js as the source and E1 Ledger for the HUD.'), [], file);
  }
  for (const file of [
    'AGENTS.md', '.claude/rules/ships.md', '.agents/skills/ship-kit/SKILL.md',
    'docs/ship_pipeline/RECIPE.md', 'docs/ship_pipeline/build_sheets/manifest_schema.md',
  ]) {
    assert.match(findings(file, 'Live guide.\n\nRead data.js for weapon slots.')[0], /:3: "data\.js"/);
  }
  console.log('PASS: retired-name fixtures reject live instructions and preserve history');
}

module.exports = { scanGuides, inputGlobs };

if (require.main === module) {
  selfTest();
  if (!process.argv.includes('--self-test')) {
    const results = scanGuides(process.env.VS_ROOT || path.resolve(__dirname, '../../..'), GUIDE_FILES, GUIDE_DIRS);
    if (results.length) {
      console.error(results.join('\n'));
      console.error('FAIL: ' + results.length + ' retired name references in live docs');
      process.exitCode = 1;
    } else {
      console.log('PASS: no retired names used as current in live docs');
    }
  }
}
