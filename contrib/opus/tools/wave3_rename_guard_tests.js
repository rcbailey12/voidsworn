'use strict';
// R589 (issue 4069, Wave 3 Sub-PR 3.1): the Hunter's internal keys are hunter and HUNTER, never nem, NEM or nemesis.
// This guard reads the live game code (every tracked non-test GDScript file under godot/) and the code-tier JSON
// (the two rules tables and the other non-test, non-portrait data files) and fails on an old Hunter identifier outside
// the short list of kept names below. It also pins the save bridge: SaveRename runs first on every load, the career and
// text playtest versions moved to 2, and the kept asset boundary (portrait ids nem_<fac>_<n>, godot/portraits/nemesis/)
// is still in place. Node: `node contrib/opus/tools/wave3_rename_guard_tests.js`.
const fs = require('node:fs');
const path = require('node:path');
const { execFileSync } = require('node:child_process');

const ROOT = path.resolve(__dirname, '../../..');
const rel = p => path.join(ROOT, p);
const read = p => fs.readFileSync(rel(p), 'utf8').replace(/\r\n/g, '\n');
let failures = 0, checks = 0;
function check(ok, message) {
  checks++;
  if (!ok) { failures++; console.log('FAIL: ' + message); }
}

// Old Hunter identifiers: camel keys (nemClock), bare keys or locals (nem, nems), constants (NEM, NEM_FAC), the long
// key (nemesis), camel tails (ensureNem, hunterNemX) and snake parts (_nem, nem_x). Player text is pkg1a's job.
const OLD = /(?<![A-Za-z0-9])(?:nem[A-Z0-9][A-Za-z0-9]*|nems?|NEM(?:_[A-Z0-9_]+)?|nemesis\w*|NEMESIS\w*)(?![A-Za-z0-9])|[a-z0-9]Nem(?:esis)?(?=[A-Z0-9_(]|\b)|_nem(?![a-z])/g;
// Kept on purpose (R589): portrait asset ids and paths, the rival's saved memory id, the admiral pool's pick salt and
// one bench shot name. Each rule names its file and the exact text it allows.
const KEPT = [
  { file: 'godot/campaign/save_rename.gd', all: true, why: 'the shim names the old keys it renames' },
  { file: 'godot/story/battle_voice.gd', text: /PICK_SALT := \{"hunter": "nemesis"\}/, why: 'pick salt bridge, same line plays' },
  { file: 'godot/story/rival.gd', text: /"nem:%s:%s"/, why: 'saved anti-repeat memory id' },
  { file: 'godot/campaign/campaign.gd', text: /"nem_" \+ str\(fac\) \+ "_"/, why: 'portrait id builder' },
  { file: 'godot/ui/campaign/campaign_ui.gd', text: /pid\.begins_with\("nem_"\)/, why: 'portrait id reader' },
  { file: 'godot/scenes/campaign/campaign_scene.gd', text: /"03b_nemesis_stop_hover"/, why: 'bench shot file name' },
  { file: 'godot/portraits/portraits.gd', text: /_index\(\)(?:\.get\("nemesis"|\["nemesis"\])|"nem_" \+ fac \+ "_"|"nem_%s_(?:%d)?"|res:\/\/portraits\/nemesis\//,
    why: 'portrait index section, ids and asset folder' },
];
// Any text: portrait ids such as nem_corsair_3 (values in data and saves) and their documented form nem_<fac>_<n>.
const PORTRAIT_ID = /(?<![A-Za-z0-9])nem_(?:[a-z]+_\d+|<fac>(?:_<n>)?)(?![A-Za-z0-9])/g;

// Strip a GDScript comment: the text after a # that is outside a string.
function code(line) {
  let quote = '';
  for (let i = 0; i < line.length; i++) {
    const c = line[i];
    if (quote) {
      if (c === '\\') i++;
      else if (c === quote) quote = '';
    } else if (c === '"' || c === "'") quote = c;
    else if (c === '#') return line.slice(0, i);
  }
  return line;
}

function hits(file, text) {
  const out = [];
  const gd = file.endsWith('.gd');
  text.split('\n').forEach((raw, i) => {
    let line = (gd ? code(raw) : raw).replace(PORTRAIT_ID, 'PORTRAIT_ID');
    for (const k of KEPT) if (k.file === file && k.text) line = line.replace(new RegExp(k.text.source, 'g'), 'KEPT');
    const found = line.match(OLD);
    if (found) out.push(`${file}:${i + 1}: ${found.join(', ')}`);
  });
  return out;
}

function liveFiles() {
  const all = execFileSync('git', ['ls-files', '-z', '--cached', '--others', '--exclude-standard', 'godot'], { cwd: ROOT, encoding: 'utf8' })
    .split('\0').filter(Boolean);
  return all.filter(f => /\.(gd|json)$/.test(f) && !/\/test\//.test(f) && !f.startsWith('godot/portraits/nemesis/') &&
    f !== 'godot/portraits/index.json' && !f.startsWith('godot/.godot/') && fs.existsSync(rel(f)));
}

// 1. The scanner finds what it should and allows only the kept names.
function selfTest() {
  const bad = ['var nemClock := 0', 'C.NEM_FAC[fac]', 'RUN["nem"] = N', 'cfg.get("nemesis")', 'func ensureNem() -> void:',
    'var x = _nem_name()', 'R.nems', 'NEM.fac'];
  for (const s of bad) check(hits('godot/x.gd', s).length === 1, 'the guard flags ' + s);
  const ok = ['var hunterClock := 0', 'C.HUNTER_FAC[fac]', '# the old nem key', 'var s := "nem_corsair_3"', 'var hunters = []',
    'enemy', 'nemo', 'Nemo', 'phenomenal', 'var x := 1  # nemClock in old saves', '"nem_<fac>_<n>"'];
  for (const s of ok) check(hits('godot/x.gd', s).length === 0, 'the guard allows ' + s);
  check(hits('godot/story/rival.gd', 'var pid := "nem:%s:%s" % [a, b]').length === 0, 'the rival memory id is kept');
  check(hits('godot/story/other.gd', 'var pid := "nem:%s:%s" % [a, b]').length === 1, 'the rival memory id is kept only in rival.gd');
  check(hits('godot/x.json', '{"r":{"nemIntel":1}}').length === 1, 'a JSON key is flagged');
}

// 2. The live code and data hold no old Hunter identifier.
function liveScan() {
  const files = liveFiles();
  check(files.length > 300, `the guard reads the live game files (${files.length})`);
  const found = [];
  for (const f of files) {
    const kept = KEPT.find(k => k.file === f && k.all);
    if (!kept) found.push(...hits(f, read(f)));
  }
  check(found.length === 0, 'old Hunter identifiers in live game code or data (R589):\n  ' + found.slice(0, 40).join('\n  '));
}

// 3. The save bridge and the kept asset boundary.
function bridge() {
  const shim = read('godot/campaign/save_rename.gd');
  for (const pair of ['"nem": "hunter"', '"nems": "hunters"', '"nemAssign": "hunterAssign"', '"nemClock": "hunterClock"',
    '"nemStrike": "hunterStrike"', '"nemEscapes": "hunterEscapes"', '"nemEvent": "hunterEvent"', '"nemCleared": "hunterCleared"',
    '"nemIntel": "hunterIntel"', '"nemesis": "hunter"', '"nemesis_slain": "hunter_slain"']) {
    check(shim.includes(pair), 'SaveRename maps ' + pair);
  }
  check(!/\bclass_name\b/.test(shim.split('\n').filter(l => !l.trim().startsWith('#')).join('\n')), 'SaveRename is preloaded, not a global class');
  const camp = read('godot/campaign/campaign.gd');
  check(/func migrateRun\(r, renamed: Array = \[\]\) -> Variant:\n\tif r is Dictionary: SaveRename\.hunter_run\(r, renamed\)/.test(camp),
    'migrateRun renames the Hunter keys before anything else');
  check(/func migrateMeta\([^)]*\) -> Dictionary:\n\tSaveRename\.hunter_meta\(m, \[\]\)/.test(camp), 'migrateMeta runs the META hook first');
  check(/var bak := SaveRename\.backup_path\(save_path\)/.test(camp) && /SaveRename\.backup_once\(bak, text\)/.test(camp),
    'persist_load backs up a renamed save once');
  // PR 4072 round 2 (Astra 6.3 R1): a backup that failed stays pending, and both campaign writers (_write_save and the
  // round writer) and the career save wait on it, so a temporary failure can never let the original file rotate away.
  // Round 3 (Astra 6.3 R2): the pending backups are one dictionary entry per save file (_pre_wave3_backups).
  const gate = /SaveRename\.pending_backup_ready\(_pre_wave3_backups, save_path\)/g;
  check((camp.match(gate) || []).length === 2, 'campaign saves and round saves wait on a pending pre-Wave-3 backup');
  const career = read('godot/story/career.gd');
  check(/const VERSION := 2\b/.test(career) && /SaveRename\.hunter_career\(d, renamed\)/.test(career), 'career version 2 renames the medal');
  check(/SaveRename\.backup_once\(bak, text\)/.test(career) && (career.match(gate) || []).length === 1,
    'career backs up a renamed profile once and its save waits on a pending backup');
  const tp = read('godot/rules/sim/text_playtest.gd');
  check(/const BRIDGE_VERSION := 2\b/.test(tp) && tp.includes('"state file from an older build; start a new playtest"'),
    'text playtest bridge version 2 refuses an old battle state');
  const medals = JSON.parse(read('godot/story/data/medals.json'));
  const ids = (medals.medals || []).map(m => m.id);
  check(ids.includes('hunter_slain') && !ids.includes('nemesis_slain'), 'the medal table names hunter_slain');
  // Kept assets: the portrait folder, its index section and the saved portrait ids.
  check(fs.existsSync(rel('godot/portraits/nemesis')), 'godot/portraits/nemesis/ stays');
  check(Object.hasOwn(JSON.parse(read('godot/portraits/index.json')), 'nemesis'), 'portraits/index.json keeps its "nemesis" section');
  check(/"nem_" \+ str\(fac\) \+ "_"/.test(camp), 'a new Hunter still gets a nem_<fac>_<n> portrait id');
  // The old-save fixtures are shim inputs and stay as written.
  const boss = read('godot/campaign/test/fixtures/issue_1125/boss_1.json');
  check(boss.includes('"nemAssign"') && boss.includes('"nem_ithar_4"'), 'the issue 1125 fixtures keep their pre-Wave-3 keys');
}

// 4. The play log report counts Hunter results from old and new telemetry.
function playlog() {
  const src = read('contrib/opus/tools/playlog_report.js');
  check(/e\.hunter && typeof e\.hunter === 'object'\) \? e\.hunter : \(e\.nem && typeof e\.nem === 'object'\) \? e\.nem/.test(src),
    'playlog_report reads run_end hunter, then the old nem field');
}

selfTest();
liveScan();
bridge();
playlog();
if (failures) { console.log(`wave3_rename_guard: ${failures} of ${checks} checks failed`); process.exit(1); }
console.log(`wave3_rename_guard: PASS (${checks} checks)`);
