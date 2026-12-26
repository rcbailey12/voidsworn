'use strict';
// Refs #4685. Node port of tools/lint_copy.py, picked up by run_all_checks by name.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const dialogue = ['voices.json', 'situations.json', 'rival_lines.json'];
const files = [...dialogue, 'arcs.json', 'medals.json', 'titles.json'];
const contractions = /\b(?:don't|won't|can't|didn't|doesn't|isn't|aren't|haven't|hasn't|it's|we're|they're|you're|i'm|i've|i'll|that's|let's)\b/gi;
const bans = [
  ['em/en dash', /[\u2014\u2013]/],
  ['UK spelling', /\b(armour\w*|defence|colour\w*|synchronis\w*|stabilis\w*|favourable|neutralis\w*|fervour|judgement|labelled)\b/i],
  ['wet-navy leak', /\b(sink the|drydock|anchorage|over the rail|rush the rail|below decks|deck crew|every deck)\b/i],
  ['stale/IP term', /\b(Hegemony Navy|HNS |Malek Draven|Oathkeeper|Sun-eater|Endless Swarm|Razormaw|K-1 Kharon|H-3 Crucible|nova cannon|nova shell|deep throat|spit spits|new flesh is angry|Ryan's helpers)\b/i],
  // Burn-6 3A (#4611): prose may say "the Eclipse". Only the standalone label is Eclipse.
  ['Eclipse label', /^\s*the Eclipse\s*$/i],
  ['double-the flagship', /\bThe \{flagship\}/i],
  ['AI negation-contrast', /\b(it is not [a-z]+\. it is|that is not [a-z]+\. it is|not because [a-z ]+\. because|is a [a-z]+, not a)\b/i],
  ['AI fake-deep definition', /\bis (?:also )?a (?:kind|form) of\b|\bword for it\./i],
  ['anatomy break', /\b(tracker's nose|wipes his muzzle|weeping at their stations|in tears|keeper smiles|many-limbed|lost a limb)\b/i],
];

function lint(dir) {
  const errors = [];
  for (const file of files) {
    let count = 0;
    function visit(value, field) {
      if (typeof value === 'string') {
        count += (value.match(contractions) || []).length;
        for (const [name, pattern] of bans) {
          const hit = pattern.exec(value);
          if (!hit) continue;
          const context = value.slice(Math.max(0, hit.index - 50), hit.index + hit[0].length + 50);
          errors.push(field + ': [' + name + '] ' + JSON.stringify(hit[0]) + ' in ' + JSON.stringify(context));
        }
      } else if (value && typeof value === 'object') {
        for (const [key, child] of Object.entries(value)) if (key !== '_about') visit(child, field + '.' + key);
      }
    }
    try {
      visit(JSON.parse(fs.readFileSync(path.join(dir, file), 'utf8')), file);
    } catch (error) {
      errors.push(file + ': ' + error.message);
      continue;
    }
    if (dialogue.includes(file) && count < 15) errors.push(file + ': only ' + count + ' contractions, expected >= 15');
  }
  return errors;
}

function selftest() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'story-copy-'));
  const write = (file, lines) => fs.writeFileSync(path.join(dir, file), JSON.stringify({ nested: { _about: 'armour', lines } }));
  try {
    for (const file of files) write(file, ["We're ready. ".repeat(15), 'Eclipse', 'We saw the Eclipse return.']);
    assert.deepEqual(lint(dir), []);
    const late = 'Hold position. '.repeat(12) + 'The Nova cannon fired into the dark.';
    write('titles.json', ['Hit\u2013run', 'Armoured', 'Below decks', late, 'The Eclipse', 'The {flagship}',
      'It is not fire. It is dust.', 'This is a kind of fuel.', 'The keeper smiles.']);
    for (const file of dialogue) write(file, ["We're ready. ".repeat(14)]);
    const errors = lint(dir);
    assert.ok(errors.some(e => e.includes('The Nova cannon fired into the dark.')), 'show context around a late hit');
    for (const [name] of bans) assert.ok(errors.some(e => e.includes('[' + name + ']')), name);
    for (const file of dialogue) assert.ok(errors.includes(file + ': only 14 contractions, expected >= 15'), file);
    assert.equal(errors.length, bans.length + dialogue.length);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
}

if (require.main === module) {
  selftest();
  const errors = lint(path.resolve(process.argv[2] || path.join(__dirname, '../../../godot/story/data')));
  if (errors.length) {
    console.error('FAIL story_copy_tests\n' + errors.join('\n'));
    process.exitCode = 1;
  } else {
    console.log('PASS story_copy_tests (6 story files, copy and contraction fixtures)');
  }
}
