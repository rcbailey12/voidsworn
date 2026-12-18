'use strict';
// R589 (issue 4069, Wave 3 Sub-PR 3.1): the Hunter's internal keys are hunter and HUNTER, never nem, NEM or nemesis.
// This guard reads the live game code (every tracked non-test GDScript file under godot/) and the code-tier JSON
// (the two rules tables and the other non-test, non-portrait data files) and fails on an old Hunter identifier outside
// the short list of kept names below. It also pins the save bridge: SaveRename runs first on every load, the career and
// text playtest versions moved to 2, and the kept asset boundary (portrait ids nem_<fac>_<n>, godot/portraits/nemesis/)
// is still in place.
// R590 (issue 4070, Wave 3 Sub-PR 3.2): the same files name factions by game id (sunward, hullbreakers, glasswrights,
// eclipse, meridian, chorus). Section 5 fails on a quoted old id (voidsworn, corsair, ithar, deathless, hegemony) outside
// the bridge (godot/rules/faction_ids.gd), the save shim and the short list of stem-keyed asset tables below, and pins the
// asset boundary: asset files and asset-pipeline data keep the old stems. Node: `node contrib/opus/tools/wave3_rename_guard_tests.js`.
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
  { file: 'godot/campaign/campaign.gd', text: /"nem_" \+ FactionIds\.stem\(fac\) \+ "_"/, why: 'portrait id builder' },
  { file: 'godot/ui/campaign/campaign_ui.gd', text: /pid\.begins_with\("nem_"\)/, why: 'portrait id reader' },
  { file: 'godot/scenes/campaign/campaign_scene.gd', text: /"03b_nemesis_stop_hover"/, why: 'bench shot file name' },
  { file: 'godot/portraits/portraits.gd', text: /_index\(\)(?:\.get\("nemesis"|\["nemesis"\])|"nem_" \+ stem \+ "_"|"nem_%s_(?:%d)?"|res:\/\/portraits\/nemesis\//,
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
  // R590: the faction rename runs first, then the Hunter rename, before any default or repair can touch an old id.
  check(/func migrateRun\(r, renamed: Array = \[\]\) -> Variant:\n\tif r is Dictionary: SaveRename\.faction_run\(r, renamed\)[^\n]*\n\tif r is Dictionary: SaveRename\.hunter_run\(r, renamed\)/.test(camp),
    'migrateRun renames the faction ids, then the Hunter keys, before anything else');
  check(/func migrateMeta\(m: Dictionary, log: Array = \[\], renamed: Array = \[\]\) -> Dictionary:\n\tSaveRename\.faction_meta\(m, renamed\)[^\n]*\n\tSaveRename\.hunter_meta\(m, renamed\)/.test(camp),
    'migrateMeta runs the META faction and Hunter hooks first');
  check(/META = migrateMeta\(m, tel_log, last_load_renamed\)/.test(camp), 'a renamed META counts toward the one-time backup');
  check(/var bak := SaveRename\.backup_path\(save_path\)/.test(camp) && /SaveRename\.backup_once\(bak, text\)/.test(camp),
    'persist_load backs up a renamed save once');
  // PR 4072 round 2 (Astra 6.3 R1): a backup that failed stays pending, and both campaign writers (_write_save and the
  // round writer) and the career save wait on it, so a temporary failure can never let the original file rotate away.
  // Round 3 (Astra 6.3 R2): the pending backups are one dictionary entry per save file (_pre_wave3_backups).
  const gate = /SaveRename\.pending_backup_ready\(_pre_wave3_backups, save_path\)/g;
  check((camp.match(gate) || []).length === 2, 'campaign saves and round saves wait on a pending pre-Wave-3 backup');
  const career = read('godot/story/career.gd');
  check(/const VERSION := 3\b/.test(career) && /SaveRename\.hunter_career\(d, renamed\)/.test(career), 'career version 2 renames the medal');
  check(/if float\(d\.get\("v", 0\)\) < 3: SaveRename\.faction_career\(d, renamed\)/.test(career), 'career version 3 renames the faction ids (R590)');
  check(/SaveRename\.backup_once\(bak, text\)/.test(career) && (career.match(gate) || []).length === 1,
    'career backs up a renamed profile once and its save waits on a pending backup');
  const tp = read('godot/rules/sim/text_playtest.gd');
  check(/const BRIDGE_VERSION := 3\b/.test(tp) && tp.includes('"state file from an older build; start a new playtest"'),
    'text playtest bridge version 3 refuses an old battle state');
  check(/_wave3_factions\(cs, _meta\)/.test(tp) && /SaveRename\.faction_tree\(cs, notes, "state"\)/.test(tp),
    'text playtest renames the faction ids of an older state (R590)');
  const medals = JSON.parse(read('godot/story/data/medals.json'));
  const ids = (medals.medals || []).map(m => m.id);
  check(ids.includes('hunter_slain') && !ids.includes('nemesis_slain'), 'the medal table names hunter_slain');
  // Kept assets: the portrait folder, its index section and the saved portrait ids.
  check(fs.existsSync(rel('godot/portraits/nemesis')), 'godot/portraits/nemesis/ stays');
  check(Object.hasOwn(JSON.parse(read('godot/portraits/index.json')), 'nemesis'), 'portraits/index.json keeps its "nemesis" section');
  check(/"nem_" \+ FactionIds\.stem\(fac\) \+ "_"/.test(camp), 'a new Hunter still gets a nem_<stem>_<n> portrait id');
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

// 5. R590: faction ids. Live code and code-tier data use the game ids; asset files and pipeline data keep the stems.
const STEMS = ['voidsworn', 'corsair', 'ithar', 'deathless', 'hegemony'];
const GAME = { voidsworn: 'sunward', corsair: 'hullbreakers', ithar: 'glasswrights', deathless: 'eclipse', hegemony: 'meridian' };
const OLD_FAC = /"(?:voidsworn|corsair|ithar|deathless|hegemony)"/g;
// Asset files and asset-pipeline data: they keep the old stems (R590, A2). Code reads them through FactionIds.stem.
const ASSET_DATA = /^godot\/(?:assets\/ships\/manifest\.json|audio\/cues\.json|fx\/faction_looks\.json|music\/music\.json|music\/stem_pairs\.json|story\/data\/voices\.json|portraits\/|world\/wreckage\/|fx\/atlases\/|bench\/look_moments[^/]*\.json|bench\/moments_2908\.json|rules\/data\/faction_ids\.json)/;
// Code that keeps a stem-keyed table on purpose. Each rule names its file and why; `text` allows only matching lines.
const FAC_KEPT = [
  { file: 'godot/rules/faction_ids.gd', all: true, why: 'the bridge names both tiers' },
  { file: 'godot/campaign/save_rename.gd', all: true, why: 'the shim names the old ids it renames' },
  { file: 'godot/render/look.gd', all: true, why: 'READ, V2 and the detail lists are keyed by stems (battle_view.py reads them); every entry stems first' },
  { file: 'godot/audio/weapon_mix.gd', all: true, why: 'BODY_BY_FACTION and BODY_FACTION_BY_CUE are keyed like cues.json; body_set stems first' },
  { file: 'godot/audio/sfx.gd', text: /^const ENGINE_RATES := /, why: 'keyed like the cues.json craft variants; move_engine stems first' },
  { file: 'godot/fx/faction_look.gd', text: /^const FALLBACK := "voidsworn"/, why: 'a key of faction_looks.json' },
];

function facHits(file, text) {
  const out = [];
  const gd = file.endsWith('.gd');
  const kept = FAC_KEPT.filter(k => k.file === file && k.text);
  text.split('\n').forEach((raw, i) => {
    const line = gd ? code(raw) : raw;
    if (kept.some(k => k.text.test(line.trim()))) return;
    const found = line.match(OLD_FAC);
    if (found) out.push(`${file}:${i + 1}: ${found.join(', ')}`);
  });
  return out;
}

function facSelfTest() {
  for (const s of ['var f := "voidsworn"', 'if fac == "hegemony":', '{"corsair": 1}', 'D["ithar"]', 'x in ["deathless"]'])
    check(facHits('godot/x.gd', s).length === 1, 'the faction guard flags ' + s);
  for (const s of ['var f := "sunward"', '"voidsworn.v1"', 'var p := "nem_corsair_3"', '"res://x/voidsworn_torp.glb"',
    '# the old "voidsworn" id', 'var s := "Voidsworn"'])
    check(facHits('godot/x.gd', s).length === 0, 'the faction guard allows ' + s);
  check(facHits('godot/audio/sfx.gd', 'const ENGINE_RATES := {"voidsworn": 0.9}').length === 0, 'the engine rate table is kept');
  check(facHits('godot/audio/other.gd', 'const ENGINE_RATES := {"voidsworn": 0.9}').length === 1, 'the engine rate table is kept only in sfx.gd');
}

function factions() {
  const map = JSON.parse(read('godot/rules/data/faction_ids.json')).legacy_to_new || {};
  check(JSON.stringify(map) === JSON.stringify(GAME), 'faction_ids.json maps exactly the five old ids (chorus kept)');
  const fid = read('godot/rules/faction_ids.gd');
  check(!/^class_name\b/m.test(fid), 'FactionIds is preloaded, not a global class');
  check(/static func canon\(id\)/.test(fid) && /static func stem\(id\)/.test(fid) && /static func migrate_tree\(/.test(fid),
    'FactionIds offers canon, stem and migrate_tree');
  const fp = read('godot/rules/battle_api.gd').split('static func snapshot_fingerprint()')[1] || '';
  check(fp !== '' && !fp.split('\nfunc ')[0].includes('faction_ids'), 'snapshot_fingerprint does not hash the bridge');
  // Live code and code-tier data.
  const files = liveFiles().filter(f => !ASSET_DATA.test(f));
  const found = [];
  for (const f of files) if (!FAC_KEPT.some(k => k.file === f && k.all)) found.push(...facHits(f, read(f)));
  check(found.length === 0, 'old faction ids in live game code or code-tier data (R590):\n  ' + found.slice(0, 40).join('\n  '));
  // Both rules tables use game ids, keys and values.
  for (const t of ['godot/rules/data/tables.json', 'godot/campaign/data/campaign_tables.json']) {
    const text = read(t);
    check(!OLD_FAC.test(text) && text.includes('"sunward"') && text.includes('"meridian"'), t + ' names factions by game id');
    OLD_FAC.lastIndex = 0;
  }
  // The arc files moved to game id names; their saved flag prefixes stay on the stem.
  for (const old of STEMS) {
    check(!fs.existsSync(rel(`godot/story/data/arcs/${old}.json`)) && fs.existsSync(rel(`godot/story/data/arcs/${GAME[old]}.json`)),
      `the ${old} arc file is now arcs/${GAME[old]}.json`);
  }
  check(/"arc_%s_%d" % \[FactionIds\.stem\(/.test(read('godot/story/arc.gd')), 'arc flag prefixes keep the stem (saved flags)');
  // The asset boundary (A2): asset data keeps the stems, the ship cache version is unchanged.
  const looks = JSON.parse(read('godot/fx/faction_looks.json'));
  const lk = looks.factions && typeof looks.factions === 'object' ? looks.factions : looks;
  check(STEMS.every(s => Object.hasOwn(lk, s)) && !Object.hasOwn(lk, 'sunward'), 'faction_looks.json stays keyed by the stems');
  const man = JSON.parse(read('godot/assets/ships/manifest.json')).ships || {};
  const manFacs = new Set(Object.values(man).map(r => r && r.faction).filter(Boolean));
  check(manFacs.has('voidsworn') && !manFacs.has('sunward'), 'the ship manifest keeps the stems');
  check(/const GEN_VERSION := 3\b/.test(read('godot/render/build_assets.gd')), 'GEN_VERSION stays 3 (no ship cache rebuild)');
  check(fs.existsSync(rel('godot/fx/munition_bodies/voidsworn_torp.glb')), 'munition body files keep their stem names');
  // Each asset reader maps a game id to its stem.
  for (const [f, re] of [
    ['godot/fx/faction_look.gd', /FactionIds\.stem\(faction\.to_lower\(\)\)/],
    ['godot/render/look.gd', /static func hull\(mat: Material, faction: String, copy := false\) -> Material:\n\tfaction = FactionIds\.stem\(faction\)/],
    ['godot/audio/weapon_mix.gd', /BODY_BY_FACTION\.get\(FactionIds\.stem\(faction\)/],
    ['godot/audio/sfx.gd', /FactionIds\.stem\(o\.get\("variant", ""\)\)/],
    ['godot/music/music_player.gd', /_flavour[\s\S]*FactionIds\.stem\(fac\)/],
    ['godot/portraits/portraits.gd', /crests\/faction_" \+ FactionIds\.stem\(id\) \+ "\.svg"/],
    ['godot/world/world_living.gd', /WRECK_DIR\.path_join\(FactionIds\.stem\(fac\)\)/],
    ['godot/fx/fx_weapons.gd', /MUNITIONS_DIR \+ "%s_%s\.glb" % \[FactionIds\.stem\(faction\), lk\]/],
    ['godot/fx/fx_death.gd', /key\["faction"\] = FactionIds\.stem\(key\["faction"\]\)/],
    ['godot/render/squadron_wing.gd', /_model_codes\.get\(FactionIds\.stem\(fac\)/],
  ]) check(re.test(read(f)), `${f} reads its stem-keyed asset data through FactionIds.stem`);
  const gamedata = fs.readFileSync(rel('tools/recipe/gamedata.py'), 'utf8');
  check(/return faction_stem\(value\) if key == 'fac' else value/.test(gamedata), "gamedata.ship_attr(..., 'fac') returns the asset stem");
  // The old-save fixtures stay as written: they are the migration's inputs.
  check(read('godot/campaign/test/fixtures/issue_1125/boss_1.json').includes('"ithar"'), 'the issue 1125 fixtures keep their old faction ids');
  // The Godot bridge check runs in the headless list: every asset reader by both spellings, seeds and salts on the stem.
  check(/^headless\|render\/test\/faction_bridge_check\.gd\|/m.test(read('godot/tools/ci/godot_checks.txt')), 'faction_bridge_check.gd is a headless Godot check');
  check(/code = FactionIds\.stem\(fac\) \+ "\|" \+ squad_kind/.test(read('godot/render/ship_view.gd')), 'a strike wing code (an asset and cache key) keeps the stem');
}

selfTest();
liveScan();
bridge();
playlog();
facSelfTest();
factions();
if (failures) { console.log(`wave3_rename_guard: ${failures} of ${checks} checks failed`); process.exit(1); }
console.log(`wave3_rename_guard: PASS (${checks} checks)`);
