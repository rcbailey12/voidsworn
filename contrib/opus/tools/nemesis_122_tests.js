// Issue #122 (Nemesis redesign 3): live Godot structure checks for Hunter scars, scenario coverage,
// run_end telemetry, and the Dossier read-only separation. Behaviour is proven by godot/campaign/test/hunter_scenarios.gd
// against its reviewed saved results in CI.
//   node contrib/opus/tools/nemesis_122_tests.js
'use strict';
const fs = require('fs'), path = require('path');
const ROOT = path.resolve(__dirname, '..', '..', '..');
let pass = 0, fail = 0;
const tests = [];
function check(name, fn) { tests.push([name, fn]); }

check('the Crusade Nemesis can have an eye scar but no implant scar', () => {
  const { kinds } = JSON.parse(fs.readFileSync(path.join(ROOT, 'godot/portraits/nemesis/scars/scars.json'), 'utf8'));
  return !kinds.cyber.includes('voidsworn') && kinds.cyber.includes('hegemony') && kinds.eye.includes('voidsworn');
});

// 122-6: the promised scenario blocks exist in hunter_scenarios.gd (Godot output is checked against saved results, issue 1654)
check('122-6 the once-per-sector and telemetry scenario blocks exist in hunter_scenarios.gd', () => {
  const gd = fs.readFileSync(path.join(ROOT, 'godot/campaign/test/hunter_scenarios.gd'), 'utf8'); // R589: Godot names it hunter
  const marks = ['(121-1, 121-2)', '(122-1)', '(122-2)', '(122-3)', '(122-9)', '(122-4, 122-5)'];
  const miss = marks.filter(m => !gd.includes(m));
  if (miss.length) throw new Error('missing ' + miss.join(', '));
  return gd.includes('func run_122()');
});

// telemetry at the run's end
check('run_end carries the run Hunter record (hunterTelSummary in campaign.gd)', () => {
  const gd = fs.readFileSync(path.join(ROOT, 'godot/campaign/campaign.gd'), 'utf8');
  return /tel\("run_end", \{[^\n]*"hunter": hunterTelSummary\(\)/.test(gd); // R589: the Godot field is hunter
});

// the drawing is separate from the logic (R137: the panel's look will be redone)
// issue #344 (the Briefing layout): the long Nemesis block is the Dossier; campaign_view.gd hunter_dossier builds its lines and
// asks C.hunterPanelData(N) with the commander it read (C.hunterRead), so drawing never resolves one. The screen only draws lines.
check('the Godot Dossier draws the return, lessons and earlier hunters from C.hunterPanelData and does not rebuild them', () => {
  const view = fs.readFileSync(path.join(ROOT, 'godot/campaign/campaign_view.gd'), 'utf8');
  const ui = fs.readFileSync(path.join(ROOT, 'godot/ui/campaign/campaign_ui.gd'), 'utf8');
  const i = view.indexOf('static func hunter_dossier(');
  const j = view.indexOf('\n# -', view.indexOf('static func hunter_panel('));
  const body = view.slice(i, j);
  const k = ui.indexOf('func _dossier(');
  const l = ui.indexOf('\nfunc _bb_safe(');
  const draw = ui.slice(k, l);
  return i > 0 && j > i && k > 0 && l > k && body.includes('C.hunterPanelData(N)') && draw.includes('View.hunter_dossier(C)')
    && !/hunterAssign|\.lessons\b|\["lessons"\]\[/.test((body + draw).replace(/D\["lessons"\]|E\["lessons"\]|E\.get\("lessons"\)|D\.get\("lessons"\)/g, ''));
});

(async () => {
  for (const [name, fn] of tests) {
    try {
      const r = await fn();
      if (r === true) pass++;
      else { fail++; console.log('FAIL  ' + name + ': returned ' + r); }
    } catch (e) {
      fail++;
      console.log('FAIL  ' + name + ': ' + (e && e.stack || e));
    }
  }
  console.log(`\n#122 Nemesis tests: ${pass} ok, ${fail} FAIL`);
  process.exit(fail ? 1 : 0);
})();
