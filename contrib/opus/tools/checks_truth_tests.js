'use strict';
// Self-test for the checks runner's result words (issue 358).
// It never runs a real check: it calls the runner's exported classifiers with
// small synthetic outputs and proves the gating rules. The runner picks this
// file up automatically because its name ends in _tests.js.
const {
  classifyFindings,
  classifyPack,
  classifyNaming,
  classifyGeneric,
  verdictLine,
  exitCodeFor,
} = require('./run_all_checks.js');

const baseline = {
  knownFindingsFailures: ['BF-1', 'NEM-3'],
  checksCeiling: 14,
};

let pass = 0, fail = 0;
function check(name, ok, detail) {
  if (ok) { pass++; console.log('PASS ' + name); }
  else { fail++; console.log('FAIL ' + name + (detail ? ': ' + detail : '')); }
}
function findsOutput(passIds, failIds) {
  const lines = [];
  for (const id of passIds) lines.push('PASS ' + id + ' some test sentence');
  for (const id of failIds) lines.push('FAIL ' + id + ' some test sentence: a detail');
  lines.push('---');
  lines.push((passIds.length + failIds.length) + ' tests, ' + passIds.length + ' pass, ' + failIds.length + ' fail');
  return lines.join('\n') + '\n';
}

// Case 1 (required): a listed id made to pass gives FAIL.
{
  const r = classifyFindings({ code: 0, output: findsOutput(['BF-1', 'NEM-3'], []) }, baseline);
  check('a listed id made to pass gives FAIL', r.result === 'FAIL' && /take them off the list/.test(r.detail) && /BF-1/.test(r.detail), r.result + ' / ' + r.detail);
}

// Case 2 (required): a new failure gives FAIL.
{
  const r = classifyFindings({ code: 1, output: findsOutput([], ['BF-1', 'NEW-9']) }, baseline);
  check('a new failure gives FAIL', r.result === 'FAIL' && /NEW-9/.test(r.detail), r.result + ' / ' + r.detail);
}

// Case 3 (required): a CHECK count of 15 gives FAIL.
{
  const r = classifyPack({ code: 0, output: 'VOIDSWORN MECHANICAL CHECKS\nSUMMARY: 0 FAIL, 15 CHECK\n' }, baseline);
  check('a CHECK count of 15 gives FAIL', r.result === 'FAIL' && /15 CHECK/.test(r.detail), r.result + ' / ' + r.detail);
}

// The four words in their normal states.
{
  const known = classifyFindings({ code: 1, output: findsOutput([], ['BF-1', 'NEM-3']) }, baseline);
  check('only listed failures is KNOWN with the count', known.result === 'KNOWN' && /^KNOWN: 2 /.test(known.detail), known.result + ' / ' + known.detail);
  const clean = classifyFindings({ code: 0, output: findsOutput(['EVT-2'], []) }, { ...baseline, knownFindingsFailures: [] });
  check('zero findings failures with an empty list is PASS', clean.result === 'PASS' && /^PASS\b/.test(clean.detail), clean.result + ' / ' + clean.detail);
  const gone = classifyFindings({ code: 0, output: findsOutput([], ['NEM-3']) }, baseline);
  check('a listed id that no longer runs is FAIL', gone.result === 'FAIL' && /BF-1/.test(gone.detail), gone.result + ' / ' + gone.detail);
  const mismatch = classifyFindings({ code: 1, output: 'FAIL BF-1 x: y\n---\n2 tests, 1 pass, 1 fail\n' }, baseline);
  check('parsed lines that disagree with the summary is FAIL', mismatch.result === 'FAIL', mismatch.result + ' / ' + mismatch.detail);
}

// Refs #4083. Reproduce the browser runner's output, including its out-of-gate notices.
{
  const sticky = 'FAIL UI-5 cancel paths clear the sticky wing selection: wingSel survives selectUnit, rosterPick, ' +
    'Escape through the full cancelAction chain: with a wing selected, switching ships or cancelling leaves the wing ' +
    'order armed, so the next board tap assigns a wing order the player no longer means to give';
  const summary = '2 tests, 1 pass, 1 fail';
  const output = ['SKIP UI-8 optional (out of the gate)', 'PASS UI-6 hint line', sticky, '---', summary].join('\r\n');
  const classify = (text, code = 1) => classifyFindings({ output: text, code }, { knownFindingsFailures: ['UI-5'] });
  check('only the historical UI-5 sticky wing failure is KNOWN', classify(output).result === 'KNOWN');
  for (const [label, text, code] of [
    ['exit zero', output, 0], ['abnormal exit', output, 2], ['signal exit', output, null],
    ['thrown exception', output.replace(/wingSel survives[^\r\n]+/, 'threw: TypeError')],
    ['exception after results', output + '\nError: fixture died'],
    ['fixture failure', output.replace(/wingSel survives[^\r\n]+/, 'scenario did not construct')],
    ['changed symptom', output.replace('rosterPick, ', '')],
    ['extra detail', output.replace(sticky, sticky + ' and another failure')],
    ['missing UI-5', output.replace(sticky, '').replace(summary, '1 tests, 1 pass, 0 fail')],
    ['no passing gated tests', [sticky, '---', '1 tests, 0 pass, 1 fail'].join('\n')],
    ['missing pass ID', output.replace('UI-6 ', '')],
    ['missing failure ID', output.replace('UI-5 ', '')],
    ['skipped ID reused', output.replace('UI-8', 'UI-5')],
    ['duplicate across pass and fail', output.replace('UI-6', 'UI-5')],
    ['duplicate failures', output.replace('PASS UI-6 hint line', sticky).replace(summary, '2 tests, 0 pass, 2 fail')],
    ['duplicate passes', output.replace('PASS UI-6', 'PASS UI-6\nPASS UI-6').replace(summary, '3 tests, 2 pass, 1 fail')],
    ['missing summary', output.replace(summary, '')], ['duplicate summary', output + '\n' + summary],
    ['invalid total', output.replace('2 tests', '3 tests')], ['bad counts', output.replace('1 pass, 1 fail', '0 pass, 2 fail')],
    ['trailing summary text', output + ' extra'],
  ]) {
    const result = classify(text, code);
    check('UI-5 rejects ' + label, result.result === 'FAIL', result.detail);
  }
}

// Pack: ceiling holds at the pin, FAIL lines fail even with exit 0, and multiple summaries or engine errors fail (Refs #4225).
{
  const atCeiling = classifyPack({ code: 0, output: 'SUMMARY: 0 FAIL, 14 CHECK\n' }, baseline);
  check('a pack at its CHECK ceiling is PASS', atCeiling.result === 'PASS', atCeiling.result + ' / ' + atCeiling.detail);
  const hidden = classifyPack({ code: 0, output: 'FAIL  a real problem\nSUMMARY: 0 FAIL, 2 CHECK\n' }, baseline);
  check('a pack that prints FAIL and exits 0 is FAIL', hidden.result === 'FAIL', hidden.result + ' / ' + hidden.detail);
  const noSummary = classifyPack({ code: 0, output: 'nothing useful\n' }, baseline);
  check('a pack with no summary is FAIL', noSummary.result === 'FAIL', noSummary.result + ' / ' + noSummary.detail);
  const secondFail = classifyPack({ code: 0, output: 'SUMMARY: 0 FAIL, 2 CHECK\nSUMMARY: 1 FAIL, 2 CHECK\n' }, baseline);
  check('a clean pack summary followed by a failing summary is FAIL', secondFail.result === 'FAIL', secondFail.result + ' / ' + secondFail.detail);
  const secondHigh = classifyPack({ code: 0, output: 'SUMMARY: 0 FAIL, 2 CHECK\nSUMMARY: 0 FAIL, 15 CHECK\n' }, baseline);
  check('a clean pack summary followed by an over-ceiling summary is FAIL', secondHigh.result === 'FAIL', secondHigh.result + ' / ' + secondHigh.detail);
  const duplicateClean = classifyPack({ code: 0, output: 'SUMMARY: 0 FAIL, 2 CHECK\nSUMMARY: 0 FAIL, 2 CHECK\n' }, baseline);
  check('duplicate pack summaries are FAIL', duplicateClean.result === 'FAIL', duplicateClean.result + ' / ' + duplicateClean.detail);
  const packErr = classifyPack({ code: 0, output: 'SCRIPT ERROR: broken check\nSUMMARY: 0 FAIL, 2 CHECK\n' }, baseline);
  check('a pack with SCRIPT ERROR is FAIL', packErr.result === 'FAIL', packErr.result + ' / ' + packErr.detail);
  const namingDup = classifyNaming({ code: 0, output: 'naming_lint_game: 0 hard, 1 word\nnaming_lint_game: 2 hard, 1 word\n' }, { namingHardHits: 0 });
  check('duplicate naming summaries are FAIL', namingDup.result === 'FAIL', namingDup.result + ' / ' + namingDup.detail);
  const namingErr = classifyNaming({ code: 0, output: 'Parse Error: bad token\nnaming_lint_game: 0 hard, 0 word\n' }, { namingHardHits: 0 });
  check('naming output with Parse Error is FAIL', namingErr.result === 'FAIL', namingErr.result + ' / ' + namingErr.detail);
}

// A PASS detail comes from the check's own verdict line, never a data line.
{
  const out = 'PASS: real campaign picks reach the battle for all six factions:\n  deathless nekhet: restoreNinth, iterationSwap\n';
  check('the verdict line beats the last data line', verdictLine(out) === 'PASS: real campaign picks reach the battle for all six factions:', verdictLine(out));
  const g = classifyGeneric({ code: 0, output: out });
  check('a generic PASS detail is its own PASS line', g.result === 'PASS' && /^PASS\b/.test(g.detail), g.result + ' / ' + g.detail);
  const gf = classifyGeneric({ code: 1, output: 'FAIL: two hand-off checks failed\n' });
  check('a generic FAIL detail is its own FAIL line', gf.result === 'FAIL' && /^FAIL\b/.test(gf.detail), gf.result + ' / ' + gf.detail);
  const gh = classifyGeneric({ code: 0, output: 'FAIL a case failed\nPASS: everything else\n' });
  check('a generic check that prints FAIL and exits 0 is FAIL', gh.result === 'FAIL' && /^FAIL\b/.test(gh.detail), gh.result + ' / ' + gh.detail);

  // Refs #4225: empty exit-0 output and engine errors before PASS must fail.
  const empty = classifyGeneric({ code: 0, output: '' });
  check('exit 0 with empty output is FAIL', empty.result === 'FAIL' && /empty output/.test(empty.detail), empty.result + ' / ' + empty.detail);
  const blank = classifyGeneric({ code: 0, output: '   \r\n\t \n' });
  check('exit 0 with whitespace-only output is FAIL', blank.result === 'FAIL' && /empty output/.test(blank.detail), blank.result + ' / ' + blank.detail);
  const silent = classifyGeneric({ code: 0, output: '' }, { allowEmpty: true });
  check('declared silent-success command with empty output is PASS', silent.result === 'PASS', silent.result + ' / ' + silent.detail);
  const scriptErr = classifyGeneric({ code: 0, output: 'SCRIPT ERROR: Invalid call on Nil\nPASS: all checks passed\n' });
  check('exit 0 with SCRIPT ERROR followed by PASS is FAIL', scriptErr.result === 'FAIL' && /SCRIPT ERROR/.test(scriptErr.detail), scriptErr.result + ' / ' + scriptErr.detail);
  const parseErr = classifyGeneric({ code: 0, output: 'Parse Error: Unexpected token\nPASS: all checks passed\n' });
  check('exit 0 with Parse Error followed by PASS is FAIL', parseErr.result === 'FAIL' && /Parse Error/.test(parseErr.detail), parseErr.result + ' / ' + parseErr.detail);
  const prefixedParseErr = classifyGeneric({ code: 0, output: 'ERROR: Parse Error: broken preload\nPASS: all checks passed\n' });
  check('exit 0 with ERROR: Parse Error followed by PASS is FAIL', prefixedParseErr.result === 'FAIL' && /Parse Error/.test(prefixedParseErr.detail), prefixedParseErr.result + ' / ' + prefixedParseErr.detail);
  const resParseErr = classifyGeneric({ code: 0, output: 'res://godot/foo.gd:12 - Parse Error: expected colon\nPASS: ok\n' });
  check('exit 0 with res:// Parse Error followed by PASS is FAIL', resParseErr.result === 'FAIL' && /Parse Error/.test(resParseErr.detail), resParseErr.result + ' / ' + resParseErr.detail);
  const ansiScriptErr = classifyGeneric({ code: 0, output: '\x1b[31mSCRIPT ERROR: bad method\x1b[0m\nPASS: ok\n' });
  check('exit 0 with ANSI-colored SCRIPT ERROR followed by PASS is FAIL', ansiScriptErr.result === 'FAIL', ansiScriptErr.result + ' / ' + ansiScriptErr.detail);
  const errWithSkip = classifyGeneric({ code: 0, output: 'SCRIPT ERROR: crashed probe\nSKIP: skipped\n' });
  check('exit 0 with SCRIPT ERROR followed by SKIP is FAIL', errWithSkip.result === 'FAIL', errWithSkip.result + ' / ' + errWithSkip.detail);
  const mentionInPass = classifyGeneric({ code: 0, output: 'PASS hasGodotFailure detects SCRIPT ERROR, Parse Error without false positives\n' });
  check('a PASS line describing SCRIPT ERROR or Parse Error stays PASS', mentionInPass.result === 'PASS', mentionInPass.result + ' / ' + mentionInPass.detail);
}

// The real baseline carries no opinion or stale id on the gate list.
{
  const real = require('./checks_baseline.json');
  const bad = real.knownFindingsFailures.filter(id => {
    const t = real.knownFindingsTriage && real.knownFindingsTriage[id];
    return t && (t.tag === 'opinion' || t.tag === 'stale');
  });
  check('no opinion or stale id sits on the real known list', bad.length === 0, bad.join(', '));
}

// Exit code: 0 for PASS, KNOWN and SKIP; 1 for FAIL.
{
  const rows = [{ result: 'PASS' }, { result: 'KNOWN' }, { result: 'SKIP' }];
  const withFail = rows.concat([{ result: 'FAIL' }]);
  check('exit code is 0 for PASS, KNOWN and SKIP', exitCodeFor(rows) === 0, String(exitCodeFor(rows)));
  check('exit code is 1 for FAIL', exitCodeFor(withFail) === 1, String(exitCodeFor(withFail)));
}

console.log('---');
console.log((pass + fail) + ' self-tests, ' + pass + ' pass, ' + fail + ' fail');
console.log(fail ? 'FAIL: the checks runner self-test found a broken rule' : 'PASS: the checks runner result words behave as issue 358 requires');
process.exit(fail ? 1 : 0);
