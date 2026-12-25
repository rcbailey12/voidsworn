'use strict';
// Issue 4581 (UI-BIBLE-LOCK-1, Wave 1 PR A, Refs 4366): unit tests for tools/ci/ui_voice_lint.js.
//
// Every RULE in ui_voice_lint fires on at least one planted violation (the "red" case) and does not fire on matching clean
// copy (the "green" case). The tests build a temporary fixture tree, call the public scanOne(), and assert each rule's
// count moves the right way. The real baseline is left alone.
const assert = require('node:assert');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { RULES, scanOne, isProse, isObviousCode, stringsFromGd, stringsFromJson, decodeGdEscapes, run } = require('./ui_voice_lint');

// Build a fixture tree under TMP/ui_voice_lint_test_<n>, set up ROOTS layout, run scanOne, return counts.
function withFixture(contents) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'ui_voice_lint_test_'));
  const touched = [];
  for (const [rel, text] of Object.entries(contents)) {
    const full = path.join(root, rel);
    fs.mkdirSync(path.dirname(full), { recursive: true });
    fs.writeFileSync(full, text, 'utf8');
    touched.push(full);
  }
  try {
    const { counts, samples } = scanOne(root);
    return { counts, samples };
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
}

let pass = 0, fail = 0;
function check(label, ok, detail = '') {
  if (ok) { pass++; console.log('PASS: ' + label); }
  else { fail++; console.log('FAIL: ' + label + (detail ? '  ' + detail : '')); }
}

// --- isProse heuristic: the two sides it has to sort right -----------------------------------------------------------
check('isProse rejects shader body', !isProse('METALLIC = 0.08; C = min(metal, 0.08);'));
check('isProse rejects resource path', !isProse('res://ui/theme/t3/t3_pill.png'));
check('isProse rejects node dict path', !isProse('foo.bar.baz'));
check('isProse rejects single word', !isProse('shipyard'));
check('isProse rejects pure code keywords', !isProse('var foo = get_node("bar")'));
check('isProse rejects shader keywords', !isProse('shader_type sky render_mode use_debanding'));
check('isProse accepts a real sentence', isProse('Each ship lost repairs your fleet.'));
check('isProse accepts a label phrase', isProse('All ships this round'));

// --- stringsFromGd: finds a literal and skips a comment --------------------------------------------------------------
const gd = 'extends Node\n# A comment "with a string" inside\nvar x := "A real prose string here."\n';
const literals = stringsFromGd(gd).map(l => l.text);
check('stringsFromGd skips comments', !literals.includes('with a string'));
check('stringsFromGd picks a literal', literals.includes('A real prose string here.'));

// --- stringsFromJson: walks every leaf -------------------------------------------------------------------------------
const js = JSON.stringify({ a: 'leaf one', b: ['leaf two', { c: 'leaf three' }] });
const jleaves = stringsFromJson(js).map(l => l.text);
check('stringsFromJson walks every leaf', ['leaf one', 'leaf two', 'leaf three'].every(x => jleaves.includes(x)));

// --- the rules: each has a planted red case and a matching green case -----------------------------------------------
function expectRuleFires(ruleId, prose, note = '') {
  const path = 'godot/ui/test_bucket.gd';
  const text = 'var x := ' + JSON.stringify(prose) + '\n';
  const { counts, samples } = withFixture({ [path]: text });
  check(`${ruleId} fires on: ${prose.slice(0, 40)}${note ? ' (' + note + ')' : ''}`,
    counts[ruleId] >= 1, `count=${counts[ruleId]} sample=${JSON.stringify(samples[ruleId][0] || {})}`);
}

function expectRuleClean(ruleId, prose, note = '') {
  const path = 'godot/ui/test_bucket.gd';
  const text = 'var x := ' + JSON.stringify(prose) + '\n';
  const { counts } = withFixture({ [path]: text });
  check(`${ruleId} is clean on: ${prose.slice(0, 40)}${note ? ' (' + note + ')' : ''}`,
    counts[ruleId] === 0, `count=${counts[ruleId]}`);
}

// V01 em and en dash: every voice, strings only. Short and format-string cases MUST fire too (Neon R1 Blocker 3).
expectRuleFires('V01_em_dash', 'A short pause \u2014 then the fleet moves.');
expectRuleFires('V01_em_dash', 'Range \u2013 close quarters');
expectRuleFires('V01_em_dash', 'A \u2014 B', 'short three-char string');
expectRuleFires('V01_em_dash', '%s \u2014 %s', 'format-string head');
// Neon R2 Blocker 4: punctuation-wrapped dashes (3+ non-alphanumerics on each side) must still fire
// as long as the string has at least one alphanumeric character anywhere.
expectRuleFires('V01_em_dash', '(+25%) \u2014 (+40%)', 'punctuation-wrapped em dash');
expectRuleFires('V01_em_dash', '(-25%) \u2013 (-40%)', 'punctuation-wrapped en dash');
expectRuleClean('V01_em_dash', 'A short pause - then the fleet moves.');
// A dash used as a sanitizer REPLACEMENT TARGET (single-char code arg) must NOT fire because the
// string carries no alphanumeric character for the stringTest gate.
expectRuleClean('V01_em_dash', '\u2014', 'sanitizer target');
expectRuleClean('V01_em_dash', '\u2013', 'sanitizer target');
expectRuleClean('V01_em_dash', ' \u2014 ', 'sanitizer target with spaces');
expectRuleClean('V01_em_dash', '\u2014\u2013', 'two-dash separator with no alphanumerics');

// V02 semicolon in prose.
expectRuleFires('V02_semicolon', 'She joins at 35% hull; patch her up at a shipyard.');
expectRuleClean('V02_semicolon', 'She joins at 35% hull. Patch her up at a shipyard.');

// V03 contrast frame.
expectRuleFires('V03_contrast', 'Meets you on the route, not at the gate.');
expectRuleFires('V03_contrast', 'A full clock brings the meeting sooner, never later.');
expectRuleClean('V03_contrast', 'Meets you on the route.');

// V04 robot conditional.
expectRuleFires('V04_robot_cond', 'When a ship dies, the rest repair this round.');
expectRuleFires('V04_robot_cond', 'All others, once the flagship falls.');
expectRuleClean('V04_robot_cond', 'Each ship lost repairs your fleet.');

// V05 fields joined by middle dot or bar: fires on two or more fields (Neon R1 polish).
expectRuleFires('V05_field_dots', 'Shops +20% \u00b7 Repairs -25% \u00b7 Pay +25%');
expectRuleFires('V05_field_dots', 'Shops +20% \u00b7 Repairs -25%', 'two-field joiner');
expectRuleClean('V05_field_dots', 'Shops +20%');

// V06 exclamation in system text.
expectRuleFires('V06_exclaim', 'Surviving this round wins the battle!');
expectRuleClean('V06_exclaim', 'Surviving this round wins the battle.');

// V07 hype and essay. Neon R1 adds quietly/whispers to the single-word list and nothing-happens/echoes-of as phrases.
expectRuleFires('V07_hype', 'Unleash a devastating broadside volley');
expectRuleFires('V07_hype', 'The ancient relic holds its light');
expectRuleFires('V07_hype', 'The ship quietly leaves the run.', 'quietly');
expectRuleClean('V07_hype', 'Fires a heavy volley');
// V07 phrase catches multi-word hype the single-word regex cannot.
expectRuleFires('V07_hype_phrase', 'Nothing happens. The clock keeps.', 'nothing happens phrase');
expectRuleFires('V07_hype_phrase', 'Only echoes of the old ones remain here.', 'echoes of phrase');
expectRuleClean('V07_hype_phrase', 'The clock keeps.');

// V08 every, every, and every.
expectRuleFires('V08_every_three', 'Every credit of renown, every admiral XP point, and every enemy weakness you exposed.');
expectRuleClean('V08_every_three', 'Renown, admiral XP and enemy weaknesses stay.');

// V09 unicode minus.
expectRuleFires('V09_unicode_minus', 'Repairs \u2212 25% this sector.');
expectRuleClean('V09_unicode_minus', 'Repairs -25% this sector.');

// V10 retired or sea words. Single-word UI labels (Nemesis) must fire too (Neon R1 Blocker 3).
expectRuleFires('V10_retired', 'The Nemesis watches from the void.');
expectRuleFires('V10_retired', 'A long broadside roars down the lane.');
expectRuleFires('V10_retired', 'Nemesis', 'single-word retired label');
expectRuleClean('V10_retired', 'The Hunter watches from the void.');

// V11 non-canonical terms. Single-word labels (Squadron, Accuracy, Armour) must fire.
expectRuleFires('V11_noncanon', 'Squadron of fighters tears in on the flank.');
expectRuleFires('V11_noncanon', 'Accuracy of the Mark 3 gun is poor.');
expectRuleFires('V11_noncanon', 'Reinforced armour plating holds.');
expectRuleFires('V11_noncanon', 'Squadron', 'single-word UI label');
expectRuleFires('V11_noncanon', 'Accuracy', 'single-word UI label');
expectRuleFires('V11_noncanon', 'Armour', 'single-word UI label');
expectRuleClean('V11_noncanon', 'A Wing of fighters tears in on the flank.');
expectRuleClean('V11_noncanon', 'Aim of the Mark 3 gun is poor.');
// snake_case internal key is not a player label and must not fire.
expectRuleClean('V11_noncanon', 'squadron', 'lowercase dict key');

// V11_bear: digit, %d / %s, and "guns bear" all count. Matches live strings in battle.gd and target_card.gd.
expectRuleFires('V11_bear', 'Fires on 4 bear this round.');
expectRuleFires('V11_bear', '%d of %d guns bear', 'format-prefixed "guns bear"');
expectRuleFires('V11_bear', '%d more gun bears', 'single gun bears');
expectRuleFires('V11_bear', 'and %d more gun bear', 'live battle.gd:11847 shape');
// Neon R2 Blocker 4: the old `\b%d` / `\b%s` never fired at the start of a string because `%` is a non-word char.
// These cases hold without a preceding word so the lookbehind (?<!\w)%[ds] is the only path.
expectRuleFires('V11_bear', '%d bear', 'bare format at string start');
expectRuleFires('V11_bear', '%s bear', 'bare format at string start');
expectRuleFires('V11_bear', 'gun%s bear%s', 'battle.gd pluralized gun/bear via %s');
expectRuleClean('V11_bear', 'Fires in arc this round.');

// V11_decimal: end-of-string dollar anchor so "Damage +0.4" is caught (Neon R1).
expectRuleFires('V11_decimal', 'Damage dealt is +0.4 this turn.');
expectRuleFires('V11_decimal', 'Base pay is -0.25 next stop.');
expectRuleFires('V11_decimal', 'Damage this turn: +0.4', 'end-of-string decimal');
expectRuleClean('V11_decimal', 'Damage dealt is +40% this turn.');

// V12 ship pronoun she / her, in both orderings (Neon R1 Blocker 3).
expectRuleFires('V12_ship_pronoun', 'She joins at 35% hull as a fresh ship in your fleet.');
expectRuleFires('V12_ship_pronoun', 'The ship took a hit and she limped home.', 'noun-before-pronoun');
expectRuleClean('V12_ship_pronoun', 'It joins at 35% hull as a fresh ship in your fleet.');

// V13 curly quotes.
expectRuleFires('V13_curly', 'The admiral\u2019s banner holds.');
expectRuleFires('V13_curly', 'The admiral said \u201cwe hold\u201d once.');
expectRuleClean('V13_curly', "The admiral's banner holds.");

// --- GLSL exclusions from V02 (Neon R1 Blocker 3) ---------------------------------------------------------------------
// Shader bodies carry semicolons but must not count toward V02_semicolon.
expectRuleClean('V02_semicolon', 'C = min(metal, 0.08); ALBEDO = base;', 'GLSL shader body');
expectRuleClean('V02_semicolon', 'L, VERTEX, ht, 0.35);', 'GLSL VERTEX call');
expectRuleClean('V02_semicolon', 'vec3 n = normalize(NORMAL); float f = dot(n, LIGHT);', 'shader math');

// --- isObviousCode: shader bodies / paths / snake_case keys stay dark --------------------------------------------------
check('isObviousCode rejects GLSL VERTEX body', isObviousCode('L, VERTEX, ht, 0.35);'));
check('isObviousCode rejects shader math', isObviousCode('C = min(metal, 0.08);'));
check('isObviousCode rejects snake_case key', isObviousCode('squadron'));
check('isObviousCode rejects resource path', isObviousCode('res://ui/theme/t3_pill.png'));
check('isObviousCode accepts a UI label', !isObviousCode('Squadron'));
check('isObviousCode accepts a prose line', !isObviousCode('Fires in arc this round.'));

// --- GD escape decoding: stringsFromGd must decode \uXXXX in literals (Neon R1 Blocker 3) ------------------------------
check('decodeGdEscapes decodes \\u2014 to em dash', decodeGdEscapes('A \\u2014 B') === 'A \u2014 B');
check('decodeGdEscapes decodes \\n', decodeGdEscapes('A\\nB') === 'A\nB');
check('decodeGdEscapes keeps unrelated text', decodeGdEscapes('clean text') === 'clean text');
const gdWithUnicode = 'var dash := "A \\u2014 B"\n';
const decodedLiterals = stringsFromGd(gdWithUnicode).map(l => l.text);
check('stringsFromGd decodes \\uXXXX in GD source literals',
  decodedLiterals.some(s => s.includes('\u2014')),
  'literals=' + JSON.stringify(decodedLiterals));

// --- equality operands are internal ids, not player text (issue 4599) --------------------------------------------------
function noncanonCount(source) {
  return withFixture({ 'godot/ui/test_bucket.gd': source + '\n' }).counts.V11_noncanon;
}
function expectNoncanon(source, expected) {
  const count = noncanonCount(source);
  check(`V11_noncanon counts ${expected} in: ${source.replace(/\n/g, '\\n')}`, count === expected, `count=${count}`);
}
expectNoncanon('if str(info["cls"]) == "Squadron":', 0);
expectNoncanon('if "Squadron" != cls:', 0);
expectNoncanon('if cls != "Squadron":', 0);
expectNoncanon('if "Squadron" == cls:', 0);
expectNoncanon('if cls=="Squadron":', 0);
expectNoncanon("if cls == 'Squadron':", 0);
// Assignments and every other operator still carry player text.
expectNoncanon('label.text = "Squadron"', 1);
expectNoncanon('label.text = "Select a squadron"', 1);
// The V11 pattern matches the singular only, so a plural label is checked at the scanner: it must still be read.
check('a plural squadrons label still reaches the scanner',
  stringsFromGd('label.text = "Two squadrons"\n').some(l => l.text === 'Two squadrons'));
expectNoncanon('label.text="Squadron"', 1);
expectNoncanon('var title := "Squadron"', 1);
expectNoncanon('label.text += "Squadron"', 1);
expectNoncanon('if cls <= "Squadron":', 1);
expectNoncanon('if "Squadron" >= cls:', 1);
// Only the compared literal is skipped, not the rest of its line.
expectNoncanon('label.text = "Squadron" if cls == "Accuracy" else "Armour"', 2);
expectNoncanon('if cls == "Squadron": label.text = "Squadron ready"', 1);
// The operator must be on the same line, and a comment is not an operator.
expectNoncanon('label.text = "Squadron"\n== cls', 1);
expectNoncanon('label.text = "Squadron" # == cls', 1);
// == inside a string is text: it neither hides that string nor the literals after it.
const innerEquality = stringsFromGd('var a := "Hull == full"\nvar b := ["==", "Squadron", "!="]\n').map(l => l.text);
check('== inside a string does not break parsing',
  JSON.stringify(innerEquality) === JSON.stringify(['Hull == full', '==', 'Squadron', '!=']),
  'literals=' + JSON.stringify(innerEquality));
const afterCompare = stringsFromGd('if cls == "Squadron":\n\tlabel.text = "Wing ready"\n');
check('a skipped operand keeps later literals and line numbers',
  JSON.stringify(afterCompare) === JSON.stringify([{ text: 'Wing ready', line: 2 }]),
  'literals=' + JSON.stringify(afterCompare));

// --- JSON coverage (both tables must be scanned) ---------------------------------------------------------------------
const jsonFixture = withFixture({
  'godot/rules/data/tables.json': JSON.stringify({
    nested: { card: 'A short pause \u2014 then the fleet moves.' },
  }, null, 2),
});
check('V01 fires inside godot/rules/data/tables.json',
  jsonFixture.counts.V01_em_dash >= 1,
  `count=${jsonFixture.counts.V01_em_dash}`);

const jsonFixture2 = withFixture({
  'godot/campaign/data/campaign_tables.json': JSON.stringify({
    rows: ['Hunter meets you on the route, not at the gate.'],
  }),
});
check('V03 fires inside godot/campaign/data/campaign_tables.json',
  jsonFixture2.counts.V03_contrast >= 1,
  `count=${jsonFixture2.counts.V03_contrast}`);

// --- test folders stay silent ----------------------------------------------------------------------------------------
const testFolderFixture = withFixture({
  'godot/ui/test/some_check.gd': 'var fail := "A short pause \u2014 then the fleet moves."',
});
check('files in a test folder are skipped',
  testFolderFixture.counts.V01_em_dash === 0,
  `count=${testFolderFixture.counts.V01_em_dash}`);

// The real-tree baseline check lives in UI-VOICE (tools/ci/ui_voice_lint.js), which pre_push_lint runs against a
// git tree snapshot. Running it from this fixture file against raw working disk would also pick up untracked
// files under godot/ui, so a dirty em dash left in a scratch file would fail these unit tests even when the
// committed tree is clean (Neon R2 Blocker 3). Keep this file pure fixture unit tests.

// --- baseline resolution: scanned root wins over __dirname (Neon R1 Blocker 2) ---------------------------------------
{
  const snapRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'ui_voice_lint_snap_'));
  try {
    // Snapshot-style layout: fake tools/ci/ui_voice_lint_baseline.json carried with the tree.
    fs.mkdirSync(path.join(snapRoot, 'tools/ci'), { recursive: true });
    fs.writeFileSync(path.join(snapRoot, 'tools/ci/ui_voice_lint_baseline.json'),
      JSON.stringify({ ceilings: { V06_exclaim: 999 } }));
    // A clean (empty) scan tree, so counts are 0 and the only baseline value that matters is the one above.
    const res = run(snapRoot);
    check('loadBaseline reads baseline from scanned root (snapshot mode)',
      res.ok, 'problems=' + JSON.stringify(res.problems));
  } finally {
    fs.rmSync(snapRoot, { recursive: true, force: true });
  }
}

if (fail > 0) {
  console.log(`FAIL: ui_voice_lint_tests, ${pass} pass, ${fail} fail`);
  process.exit(1);
}
console.log(`PASS: ui_voice_lint_tests, ${pass} tests passed`);
