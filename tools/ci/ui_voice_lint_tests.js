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
const { RULES, scanOne, isProse, isObviousCode, stringsFromGd, stringsFromJson, decodeGdEscapes, run, visibleText } = require('./ui_voice_lint');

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
    return scanOne(root);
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
expectRuleFires('V10_retired', 'Broadsides', 'plural retired label');
expectRuleFires('V10_retired', 'Both broadsides converge on the target.', 'plural broadsides in prose');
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
// Plurals count once each (issue 4611). A compared plural and a bare lowercase key are still ids.
expectNoncanon('label.text = "Two squadrons"', 1);
expectNoncanon('label.text = "Squadrons"', 1);
expectNoncanon('label.text = "Two armours"', 1);
expectNoncanon('label.text = "Two Wings"', 0);
expectNoncanon('if cls == "Squadrons":', 0);
expectNoncanon('if "Squadrons" != cls:', 0);
expectNoncanon('var key := "squadrons"', 0);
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

// --- BBCode tags and {key} slots are player text, serialized data is not (issue 4611) ----------------------------------
// The exact count matters: it proves the string was read once, with its tags gone, by the rule that should read it.
function expectCount(ruleId, prose, expected, note = '') {
  const { counts } = withFixture({ 'godot/ui/test_bucket.gd': 'label.text = ' + JSON.stringify(prose) + '\n' });
  check(`${ruleId} counts ${expected} in: ${prose.slice(0, 60)}${note ? ' (' + note + ')' : ''}`,
    counts[ruleId] === expected, `count=${counts[ruleId]}`);
}
expectCount('V11_noncanon', '[b]Accuracy[/b]', 1);
expectCount('V11_noncanon', '[color=#ff8a3a]Accuracy[/color]', 1);
expectCount('V11_noncanon', ' [color=%s][b]Accuracy[/b][/color]', 1, 'nested, format color');
expectCount('V11_noncanon', 'Press {confirm} for Accuracy', 1);
expectCount('V11_noncanon', '{confirm} for Accuracy', 1, 'slot first');
expectCount('V11_noncanon', '[b]{confirm}[/b] sends two squadrons', 1, 'tag and slot');
expectCount('V11_noncanon', '[color=#7c8674]squadrons[/color]', 1, 'one lowercase word in tags is a label');
expectCount('V11_noncanon', '[Space] Accuracy', 1, 'a key hint is not JSON');
expectCount('V11_noncanon', '[%s] Accuracy', 1, 'a key hint is not JSON');
expectCount('V11_noncanon', '[cell]Two squadrons[/cell][cell]Ready[/cell]', 1, 'cells do not run together');
expectCount('V11_noncanon', '[hint=Accuracy falls]Range[/hint]', 1, 'hover words are read');
expectCount('V11_noncanon', '[img=32x32]res://ui/aim.png[/img]Accuracy', 1, 'picture path is dropped');
expectCount('V11_noncanon', '[b]Aim[/b]', 0);
expectCount('V11_noncanon', 'Press {confirm} for Aim', 0);
expectCount('V01_em_dash', '[b]Range \u2014 close[/b]', 1);
expectCount('V01_em_dash', 'Press {confirm} \u2014 now', 1);
expectCount('V01_em_dash', '{a} \u2014 {b}', 1, 'slots only');
expectCount('V01_em_dash', '[b]\u2014[/b]', 1, 'a dash in tags is drawn on screen');
expectCount('V01_em_dash', '[b]Range - close[/b]', 0);
expectCount('V02_semicolon', '[b]Shields[/b]: pool %d of %d; sides catch %d', 1);
expectCount('V05_field_dots', '[b]YOUR TURN[/b] \u00b7 [color=#a7b09d]Round 2[/color]', 1, 'tags do not hide the joiner');
expectCount('V11_bear', '{n} bear this round', 1);
// Whole JSON, a piece of JSON, a console line, a shader and a regular expression all stay out of both tiers.
for (const [note, text] of [
  ['JSON object', '{"n":"Accuracy","d":"Two squadrons; ready \u2014 now"}'],
  ['JSON array', '["Accuracy","Two squadrons; ready \u2014 now"]'],
  ['indented JSON', '\n  [{"n": "Accuracy"}, {"n": "[b]Squadrons[/b]"}]\n'],
  ['piece of JSON', '{"n":"Accuracy","d":'],
  ['console line', '[load] Squadron ready in %d ms; Accuracy \u2014 done'],
  ['console line', '[f1-trace] Squadron ready in %d ms; Accuracy \u2014 done'],
  ['shader', 'void fragment() { float Accuracy = 1.0; }'],
  ['regular expression', '[Aa]rmour{2}; Accuracy'],
]) {
  const { counts } = withFixture({ 'godot/ui/test_bucket.gd': 'var x := ' + JSON.stringify(text) + '\n' });
  check(`${note} is not player text: ${JSON.stringify(text.slice(0, 40))}`,
    Object.values(counts).every(n => n === 0), JSON.stringify(counts));
}
expectNoncanon('if text == "[b]Squadron[/b]":', 0);
check('visibleText drops tags and fills slots',
  visibleText('[b][color=#ff8a3a]Aim[/color][/b] with {confirm}') === 'Aim with %s');
check('visibleText turns an escaped bracket back into a bracket', visibleText('[lb]b]') === '[b]');
check('visibleText leaves unknown tags and plain braces alone', visibleText('[Space] { x }') === '[Space] { x }');
check('a prose line keeps its tier inside tags', isProse('[b]Each ship lost repairs your fleet.[/b]'));

// --- Burn 6 words Ryan locked: 1A, 2A, 3A (issue 4611) ----------------------------------------------------------------
// Allowed: no rule at all may count these, in a script or in a table. A ban list that grows into one of them fails here.
// Faulty: the same words beside a real fault count exactly that fault, so an allowed word never excuses its line.
function decisionCounts(text) {
  return ['godot/ui/test_bucket.gd', 'godot/rules/data/tables.json'].map(file => {
    const body = file.endsWith('.gd') ? 'label.text = ' + JSON.stringify(text) + '\n'
      : JSON.stringify({ EVENTS: [{ o: [{ k: 'leave', l: 'Leave it', s: text }] }] });
    return Object.fromEntries(Object.entries(withFixture({ [file]: body }).counts).filter(([, n]) => n > 0));
  });
}
for (const [id, text] of [
  ['1A', 'Blood frenzy'],
  ['1A', 'Blood frenzy adds 20% damage this turn.'],
  ['1A', 'Thermal rush'],
  ['1A', 'Red Wake opens the round with Thermal rush.'],
  ['2A', ''],
  ['2A', ' '],
  ['2A', '[i][/i]'],
  ['3A', 'Each bio-ship regrows 8% carapace.'],
  ['3A', 'Carapace damage carries over.'],
  ['3A', 'HULL'],
  ['3A', '[b]HULL[/b]'],
  ['3A', 'The Eclipse drains a star every week.'],
  ['3A', 'Break the Eclipse guard and take the vault.'],
  ['3A', 'Eclipse'],
]) {
  const got = decisionCounts(text);
  check(`${id} allows: ${JSON.stringify(text)}`, got.every(c => Object.keys(c).length === 0), JSON.stringify(got));
  if (/ .*\.$/.test(text)) check(`${id} is read as prose: ${JSON.stringify(text)}`, isProse(text));
}
for (const [id, text, rule] of [
  ['1A', 'Blood frenzy raises Accuracy this turn.', 'V11_noncanon'],
  ['1A', 'Thermal rush \u2014 every bio-ship gains 2 movement.', 'V01_em_dash'],
  ['2A', 'Nothing happens.', 'V07_hype_phrase'],
  ['2A', '[i]Nothing happens.[/i]', 'V07_hype_phrase'],
  ['3A', 'Each bio-ship regrows its carapace and armour.', 'V11_noncanon'],
  ['3A', 'The Eclipse launches two squadrons.', 'V11_noncanon'],
]) {
  const got = decisionCounts(text);
  check(`${id} still counts only ${rule} in: ${JSON.stringify(text)}`,
    got.every(c => JSON.stringify(c) === JSON.stringify({ [rule]: 1 })), JSON.stringify(got));
}

expectRuleFires('V14_number_word', 'Two [b]hexes[/b] from the station.');
expectRuleFires('V14_number_word', 'Ten slots');
expectRuleClean('V14_number_word', 'One ship and two pilots have 3 guns.');
expectRuleFires('V15_vague_amount', 'Gain a further 5 credits.');
expectRuleFires('V15_vague_amount', 'Repair some hull.');
expectRuleClean('V15_vague_amount', 'Some captains prefer a light hull.');
expectRuleFires('V16_hunt_timer', 'Hunt timer');
expectRuleClean('V16_hunt_timer', 'Strike craft');

// The Shipyard builds its full-list line with two slots, including the hull noun.
for (const text of ['All %d released %s %s are in stock', 'All 7 released Eclipse hulls are in stock',
  'Every released hull of this faction', 'Released {faction} bio-ships', 'Released Ashfall Hullbreakers hulls',
  'All 7 Eclipse hulls are in stock', 'All {count} released {faction} {type} are in stock',
  'This hull has not been released.', 'These bio-ships have not yet been released.',
  '[b]Unreleased[/b]', 'An unreleased ship.', 'unreleased', 'UNRELEASED']) {
  expectRuleFires('V17_release_status', text);
}
for (const text of ['This yard offers all 7 Eclipse hulls.', 'Release to fire.', 'The crew released the prisoners.',
  'The dock released the captured hull.', 'The tug released a damaged bio-ship.',
  'The ship released %s from duty.', 'Variants appear when the base hull is in stock.',
  'unreleased_hulls', 'res://ships/unreleased/ship.tres']) expectRuleClean('V17_release_status', text);
// A catalog line must get the same verdict through a GDScript label and a table, with or without formatting.
for (const faction of ['Sunward Crusade', 'Ashfall Hullbreakers', 'Glasswrights', 'Eclipse', 'Chorus', 'Meridian Directorate', '%s', '{faction}']) {
  for (const noun of ['hull', 'hulls', 'bio-ships']) {
    const subject = faction + ' ' + noun;
    for (const [label, expected] of [[subject, 0], ['[b]Released[/b] ' + subject, 1], ['Unreleased ' + subject, 1]]) {
      const got = decisionCounts(label);
      check('catalog status in both sources: ' + label, got.every(c => (c.V17_release_status ?? 0) === expected));
    }
  }
}
expectRuleFires('V18_filler', 'A promotion lets a captain with enough experience pick a perk.');
expectRuleFires('V18_filler', 'It is worth noting that perks transfer.');
expectRuleFires('V18_filler', 'Move in order to fire.');
expectRuleFires('V18_filler', 'This gives you the ability to fire twice.');
expectRuleClean('V18_filler', 'Captains keep their perks when they change ships.');
expectRuleClean('V18_filler', 'This wreck is worth 30 credits.');
expectRuleFires('V19_fragment', 'Shields you break');
expectRuleFires('V19_fragment', 'Targets you hit.');
expectRuleClean('V19_fragment', 'On enemy shield break');
expectRuleClean('V19_fragment', 'Ships you destroy explode.');
{
  const { counts } = withFixture({
    'godot/ui/yard.gd': '# "Unreleased hull"\nvar hull = {"unreleased": true}\nvar held = hull["unreleased"]\n' +
      'if hull.get("unreleased", false): label.text = "Unavailable"',
    'godot/campaign/data/campaign_tables.json': JSON.stringify({ tables: {
      REWARD_FACE: { 'boon:s_chain': { short: 'Shields you break' } },
      REWARD_DEF: { promotion: 'A promotion lets a captain pick a perk.' }
    } })
  });
  check('catalog keys and comments are code, reward text is visible',
    counts.V17_release_status === 0 && counts.V18_filler === 1 && counts.V19_fragment === 1);
}
{
  const { counts, samples, warnings } = withFixture({
    'godot/main/title.gd': 'var t = d.get("Accuracy", "Three wings")\nvar s = t.replace("Two guns", "Two perks")',
    'godot/main/test/title.gd': 'var s = "Three guns"',
    'godot/main/f1_trace.gd': 'var t = "Hunt timer"',
    'godot/rules/rules.gd': 'log_line("Four ships! Accuracy")\nif t.contains("Five hexes"): pass',
    'godot/rules/sim/trace.gd': 'var t = "Six guns"',
    'godot/rules/data/tables.json': JSON.stringify({ prompt: 'Stop here. Hold fire.' }),
  });
  check('main counts fallback and replacement, skips keys, needles and tests',
    counts['main.V14_number_word'] === 2 && counts['main.V11_noncanon'] === 0 && counts['main.V16_hunt_timer'] === 0);
  check('battle log has separate counts, simulator stays out', counts['rules.V14_number_word'] === 1 &&
    counts['rules.V11_noncanon'] === 1 && counts.V14_number_word === 0 &&
    samples['rules.V06_exclaim'][0].file === 'godot/rules/rules.gd');
  check('short runs in tables are advisory', warnings.length === 1 && warnings[0].includes('prompt'));
}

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

// --- Hunter speech may shout, system text may not (issue 4611, review round 1) ----------------------------------------
check('stringsFromJson gives each leaf its field path',
  JSON.stringify(stringsFromJson(js).map(l => l.path)) === JSON.stringify(['a', 'b.0', 'b.1.c']));
function tableFixture(tables) {
  return withFixture({ 'godot/rules/data/tables.json': JSON.stringify({ sha256: 'x', tables }) });
}
{
  const taunt = 'Thought {beat} would drop me a second time?';
  const prompt = 'Press {key} to hold the station';
  const both = (tauntText, promptText) => tableFixture({
    HUNTER_VOICE: { hullbreakers: { proud: { again: tauntText } } }, HELP: { hold: promptText } });
  const shout = both(taunt + ' Bolted on more iron!', prompt + '!');
  check('V06 counts the {key} prompt and not the {beat} taunt beside it',
    shout.counts.V06_exclaim === 1 && /hold the station!/.test(shout.samples.V06_exclaim[0].snippet),
    JSON.stringify([shout.counts.V06_exclaim, shout.samples.V06_exclaim]));
  for (const [where, a, b] of [['the taunt', ' \u2014 not now!', '!'], ['the prompt', '!', ' \u2014 now!']]) {
    const { counts } = both(taunt + a, prompt + b);
    check(`V01 still catches a dash in ${where}`, counts.V01_em_dash === 1 && counts.V06_exclaim === 1,
      JSON.stringify(counts));
  }
  // V06 is the only rule that lets speech go.
  const { counts } = both('Your armour cracks; our squadrons feed!', prompt + '.');
  check('V02 and V11 still read a taunt',
    counts.V02_semicolon === 1 && counts.V11_noncanon === 2 && counts.V06_exclaim === 0, JSON.stringify(counts));
}
// The exemption is the Hunter's own words by their full path, not anything that looks like them.
for (const [note, tables, expected] of [
  ['a list of voice lines', { HUNTER_VOICE: { chorus: { cruel: { meet: ['We feed on you now!', 'Hot cores burn ahead!'] } } } }, 0],
  ['an adapt line', { HUNTER_VOICE: { chorus: { adapt: { aim: 'We track every evasive burn!' } } } }, 0],
  ['the fallback lines', { HUNTER_LINES: { again: 'You relied on {beat} last time!', meet: { cruel: 'Your fleet comes apart!' } } }, 0],
  ['a lesson is a system tip', { HUNTER_VOICE: { chorus: { lessons: { flank: 'Hammer their rear arcs!' } } } }, 1],
  ['another Hunter table', { HUNTER_WEAK: { flank: { d: 'Hammer their rear arcs!' } } }, 1],
  ['a deeper HUNTER_VOICE key', { HELP: { HUNTER_VOICE: { chorus: { cruel: { again: 'We feed on you now!' } } } } }, 1],
]) {
  const n = tableFixture(tables).counts.V06_exclaim;
  check(`V06 counts ${expected} in ${note}`, n === expected, `count=${n}`);
}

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
    fs.mkdirSync(path.join(snapRoot, 'godot/main'), { recursive: true });
    fs.writeFileSync(path.join(snapRoot, 'godot/main/title.gd'), 'var t = "Hold the station!"');
    const raised = run(snapRoot);
    check('unused UI slack cannot cover a new main finding',
      !raised.ok && raised.problems[0].startsWith('main.V06_exclaim'));
  } finally {
    fs.rmSync(snapRoot, { recursive: true, force: true });
  }
}

if (fail > 0) {
  console.log(`FAIL: ui_voice_lint_tests, ${pass} pass, ${fail} fail`);
  process.exit(1);
}
console.log(`PASS: ui_voice_lint_tests, ${pass} tests passed`);
