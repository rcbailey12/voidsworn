'use strict';
// Self-test for the checks runner's result words (issue 358).
// It never runs a real check: it calls the runner's exported classifiers with
// small synthetic outputs and proves the gating rules. The runner picks this
// file up automatically because its name ends in _tests.js.
const {
  classifyNaming,
  classifyGeneric,
  verdictLine,
  exitCodeFor,
} = require('./run_all_checks.js');

let pass = 0, fail = 0;
function check(name, ok, detail) {
  if (ok) { pass++; console.log('PASS ' + name); }
  else { fail++; console.log('FAIL ' + name + (detail ? ': ' + detail : '')); }
}

// Naming lint classifier: ceiling holds at the pin, over-ceiling fails, and multiple summaries or engine errors fail (Refs #4225).
{
  const namingOk = classifyNaming({ code: 0, output: 'naming_lint_game: 0 hard, 1 word\n' }, { namingHardHits: 0 });
  check('naming lint within baseline is PASS', namingOk.result === 'PASS', namingOk.result + ' / ' + namingOk.detail);
  const namingOver = classifyNaming({ code: 1, output: 'naming_lint_game: 1 hard, 0 word\n' }, { namingHardHits: 0 });
  check('naming lint above baseline is FAIL', namingOver.result === 'FAIL', namingOver.result + ' / ' + namingOver.detail);
  const namingMissing = classifyNaming({ code: 0, output: 'nothing useful\n' }, { namingHardHits: 0 });
  check('naming output with no summary is FAIL', namingMissing.result === 'FAIL', namingMissing.result + ' / ' + namingMissing.detail);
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

// The real baseline keeps namingHardHits at zero and has dropped retired browser findings fields.
{
  const real = require('./checks_baseline.json');
  check('real baseline keeps namingHardHits at 0 and drops retired findings keys',
    real.namingHardHits === 0 && !('checksCeiling' in real) && !('knownFindingsFailures' in real),
    JSON.stringify(real));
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
