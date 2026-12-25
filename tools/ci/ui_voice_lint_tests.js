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
const { RULES, scanOne, isProse, stringsFromGd, stringsFromJson, run } = require('./ui_voice_lint');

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

// V01 em and en dash: every voice, strings only.
expectRuleFires('V01_em_dash', 'A short pause \u2014 then the fleet moves.');
expectRuleFires('V01_em_dash', 'Range \u2013 close quarters');
expectRuleClean('V01_em_dash', 'A short pause - then the fleet moves.');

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

// V05 fields joined by middle dot or bar (three or more fields).
expectRuleFires('V05_field_dots', 'Shops +20% \u00b7 Repairs -25% \u00b7 Pay +25%');
expectRuleClean('V05_field_dots', 'Shops +20%');
expectRuleClean('V05_field_dots', 'Shops +20% \u00b7 Repairs -25%');

// V06 exclamation in system text.
expectRuleFires('V06_exclaim', 'Surviving this round wins the battle!');
expectRuleClean('V06_exclaim', 'Surviving this round wins the battle.');

// V07 hype and essay.
expectRuleFires('V07_hype', 'Unleash a devastating broadside volley');
expectRuleFires('V07_hype', 'The ancient relic holds its light');
expectRuleClean('V07_hype', 'Fires a heavy volley');

// V08 every, every, and every.
expectRuleFires('V08_every_three', 'Every credit of renown, every admiral XP point, and every enemy weakness you exposed.');
expectRuleClean('V08_every_three', 'Renown, admiral XP and enemy weaknesses stay.');

// V09 unicode minus.
expectRuleFires('V09_unicode_minus', 'Repairs \u2212 25% this sector.');
expectRuleClean('V09_unicode_minus', 'Repairs -25% this sector.');

// V10 retired or sea words.
expectRuleFires('V10_retired', 'The Nemesis watches from the void.');
expectRuleFires('V10_retired', 'A long broadside roars down the lane.');
expectRuleClean('V10_retired', 'The Hunter watches from the void.');

// V11 non-canonical terms.
expectRuleFires('V11_noncanon', 'Squadron of fighters tears in on the flank.');
expectRuleFires('V11_noncanon', 'Accuracy of the Mark 3 gun is poor.');
expectRuleFires('V11_noncanon', 'Reinforced armour plating holds.');
expectRuleClean('V11_noncanon', 'A Wing of fighters tears in on the flank.');
expectRuleClean('V11_noncanon', 'Aim of the Mark 3 gun is poor.');

expectRuleFires('V11_bear', 'Fires on 4 bear this round.');
expectRuleClean('V11_bear', 'Fires in arc this round.');

expectRuleFires('V11_decimal', 'Damage dealt is +0.4 this turn.');
expectRuleFires('V11_decimal', 'Base pay is -0.25 next stop.');
expectRuleClean('V11_decimal', 'Damage dealt is +40% this turn.');

// V12 ship pronoun she / her.
expectRuleFires('V12_ship_pronoun', 'She joins at 35% hull as a fresh ship in your fleet.');
expectRuleClean('V12_ship_pronoun', 'It joins at 35% hull as a fresh ship in your fleet.');

// V13 curly quotes.
expectRuleFires('V13_curly', 'The admiral\u2019s banner holds.');
expectRuleFires('V13_curly', 'The admiral said \u201cwe hold\u201d once.');
expectRuleClean('V13_curly', "The admiral's banner holds.");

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

// --- the real tree must not regress (sanity) -------------------------------------------------------------------------
const liveResult = run(path.resolve(__dirname, '../..'));
check('real tree passes the live baseline', liveResult.ok, (liveResult.problems || []).slice(0, 2).join(' | '));

if (fail > 0) {
  console.log(`FAIL: ui_voice_lint_tests, ${pass} pass, ${fail} fail`);
  process.exit(1);
}
console.log(`PASS: ui_voice_lint_tests, ${pass} tests passed`);
