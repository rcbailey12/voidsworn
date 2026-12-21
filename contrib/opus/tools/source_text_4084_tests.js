'use strict';
// Issue 4084 (Tech Debt Wave 1B): 40 GDScript checks read another script's source text with
// FileAccess.get_file_as_string("res://...gd") and match words in it. Such a check passes while the behaviour is broken
// and fails on a harmless rename or reformat; a behavioural check (load the script, run it, look at what it does) is
// what belongs there.
// This standing lint keeps those 40 as a reviewed baseline and fails when any script under godot/ reads a .gd file's
// text that the baseline does not list: a new file, or a new target in a listed file. A read is a call to
// get_file_as_string, get_file_as_bytes or FileAccess.open, found with any spacing before its "(" and its arguments read
// to the matching ")" (so nested parentheses never hide one), whose arguments hold either
//   a "res://x.gd" string literal, plain or raw (r"..."), even inside another call or a % format   the 40 use this
//   or the name of a const or var holding one: const SRC := "res://x.gd" ... get_file_as_string(SRC)   none today
// Comments and strings, triple-quoted ones included, are read by one file-level scanner shared with
// has_method_4084_tests.js (gdscript_scan.js), so a read or a constant spelled inside a string is not one.
// It does not follow a path built at run time ("res://fx/" + n + ".gd"), passed through a helper function or looped
// over from a list.
// A baselined target that is no longer read fails as stale, so the baseline only shrinks: when a check moves to
// behaviour, delete its line here in the same pull request. A new entry needs a reviewer's agreement that a behavioural
// check cannot do the job.
//   node contrib/opus/tools/source_text_4084_tests.js
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { scan, callArgs } = require('./gdscript_scan.js');

const ROOT = path.resolve(__dirname, '..', '..', '..');
const SKIP_DIRS = new Set(['.godot', 'gen']);   // the editor cache and built ship files, never in git
// file -> the res:// scripts (without "res://") whose source text it reads, as of main 0e1414b25 (issue 4084)
const BASELINE = {
  'godot/assets/ships/test/station_look_3986_check.gd': ['bench/look_bench.gd'],
  'godot/bench/test/slice_vigil_prism_check.gd': ['render/board.gd', 'world/sky/hollow_sun_shader.gd', 'world/world.gd'],
  'godot/campaign/test/capstone_mastery_iii_test.gd': ['rules/rules.gd'],
  'godot/campaign/test/hunter_read_test.gd': ['scenes/battle/battle.gd', 'story/story.gd', 'ui/battle/hud_model.gd'],
  'godot/fx/test/damage_worker_flicker_2199_check.gd': ['fx/%s.gd'],
  'godot/fx/test/death_cut_disk_3990_check.gd': ['fx/fx.gd', 'fx/fx_death.gd', 'scenes/battle/battle.gd'],
  'godot/fx/test/death_cut_worker_race_3499_check.gd': ['fx/faction_look.gd', 'fx/fx_death.gd', 'fx/fx_death_caps.gd',
    'fx/fx_death_cut_types.gd', 'fx/fx_death_peel.gd', 'fx/fx_death_plan_math.gd', 'fx/fx_death_section.gd',
    'fx/fx_death_tears.gd', 'fx/fx_destruct_labels.gd'],
  'godot/fx/test/effects_2191_check.gd': ['bench/look_bench.gd'],
  'godot/fx/test/fx_audit_1558_check.gd': ['fx/fx_death.gd'],
  'godot/fx/test/fx_director_check.gd': ['fx/fx_director.gd'],
  'godot/fx/test/fx_warmup_rng_3977_check.gd': ['fx/fx.gd'],
  'godot/fx/test/pixel_scale_check.gd': ['world/world.gd'],
  'godot/fx/test/shared_death_sources_check.gd': ['fx/layers/debris.gd', 'fx/layers/impact.gd', 'fx/layers/smoke.gd', 'world/world_living.gd'],
  'godot/fx/test/thruster_nozzle_3140_check.gd': ['bench/look_bench.gd', 'fx/fx.gd'],
  'godot/fx/test/weapon_layer_atlas_check.gd': ['fx/layers/%s.gd'],
  'godot/render/test/camera_shake_check.gd': ['scenes/battle/battle.gd'],
  'godot/render/test/colorblind_1454_check.gd': ['main/main.gd'],
  'godot/render/test/hex_grid_3317_check.gd': ['scenes/battle/battle.gd'],
  'godot/render/test/landmark_light_probe.gd': ['ui/campaign/flagship_podium.gd'],
  'godot/render/test/line_style_check.gd': ['scenes/battle/battle.gd'],
  'godot/render/test/plan_ghost_2464_check.gd': ['render/plan_ghost.gd', 'render/ship_view.gd', 'rules/battle_api.gd', 'rules/rules.gd', 'scenes/battle/battle.gd'],
  'godot/render/test/ship_look_v2_check.gd': ['render/build_assets.gd'],
  'godot/rules/test/rules_1651_test.gd': ['rules/rules.gd'],
  'godot/scenes/battle/test/battle_feedback_1481_check.gd': ['scenes/battle/battle.gd'],
  'godot/scenes/battle/test/first10min_onboarding_check.gd': ['scenes/battle/battle.gd'],
  'godot/scenes/battle/test/miss_on_hit_3111_check.gd': ['scenes/battle/battle.gd'],
  'godot/scenes/battle/test/wreck_hex_check.gd': ['fx/fx_shaders.gd'],
  'godot/ui/battle/test/h5_h6b_hud_check.gd': ['ui/battle/ledger.gd', 'ui/battle/target_card.gd'],
  'godot/ui/battle/test/wave2a_hud_check.gd': ['ui/battle/target_card.gd', 'ui/theme/t3_kit.gd'],
  'godot/ui/campaign/test/campaign_map_3633_check.gd': ['ui/campaign/map3d_shaders.gd'],
  'godot/ui/campaign/test/campaign_map_polish_3614_check.gd': ['ui/campaign/map3d_shaders.gd'],
  'godot/ui/campaign/test/desk_wave2_check.gd': ['ui/campaign/campaign_ui.gd', 'ui/campaign/desk_diagram.gd'],
  'godot/ui/test/campaign_map_sky_check.gd': ['ui/campaign/map3d.gd', 'ui/campaign/map3d_system.gd', 'world/world.gd'],
  'godot/ui/test/rules_reference_1454_check.gd': ['rules/rules.gd'],
  'godot/ui/test/ui_craft_4054_check.gd': ['ui/battle/icons/make_silhouettes.gd'],
  'godot/world/test/backdrop_clip_check.gd': ['world/world_rocks.gd'],
  'godot/world/test/cold_load_pass4_4051_check.gd': ['fx/fx_death_cut_cache.gd'],
  'godot/world/test/debris_scraps_1362_check.gd': ['world/world_living.gd'],
  'godot/world/test/planet_v2_check.gd': ['scenes/battle/battle.gd', 'world/world_planet.gd'],
  'godot/world/test/rock_scan_check.gd': ['world/world_rocks.gd'],
};

const GD = String.raw`res://([^"'\s]*\.gd)`;
const READ = /\b(?:get_file_as_string|get_file_as_bytes|FileAccess\s*\.\s*open)\s*\(/g;
const IN_ARGS = new RegExp(String.raw`(["'])${GD}\1`, 'g');   // r"...", &"..." and """...""" hold the same quoted text
const NAMED = new RegExp(String.raw`\b(?:const|var)\s+([A-Za-z_][A-Za-z_0-9]*)\s*(?::\s*[A-Za-z_][A-Za-z_0-9]*\s*)?:?=\s*r?("""|'''|"|')${GD}\2`, 'g');

// The res:// scripts (without "res://") whose source text one GDScript file reads, sorted and unique. Comments and
// strings, triple-quoted ones included, are read by one file-level scanner shared with has_method_4084_tests.js.
function sourceReads(text) {
  const views = scan(text);
  // a const or var declared in code (its first letter survives masking), not one spelled inside a string
  const named = [...views.code.matchAll(NAMED)].filter(m => views.masked[m.index] === views.code[m.index])
    .map(m => ({ name: m[1], target: m[3] }));
  const found = new Set();
  for (const m of views.masked.matchAll(READ)) {
    const args = callArgs(views, m.index + m[0].length - 1);
    if (args === null) continue;
    for (const lit of args.code.matchAll(IN_ARGS)) found.add(lit[2]);
    for (const { name, target } of named) if (new RegExp(String.raw`\b${name}\b`).test(args.masked)) found.add(target);
  }
  return [...found].sort();
}

// scripts: Map(file -> text). Returns new reads (file and target), stale baseline targets and the totals.
function checkReads(scripts, baseline) {
  const added = [];
  const seen = new Map();
  let reads = 0;
  for (const [file, text] of scripts) {
    const targets = sourceReads(text);
    if (!targets.length) continue;
    seen.set(file, new Set(targets));
    reads += targets.length;
    const allowed = new Set(baseline[file] || []);
    for (const target of targets) if (!allowed.has(target)) added.push({ file, target, newFile: !Object.hasOwn(baseline, file) });
  }
  const stale = [];
  for (const [file, targets] of Object.entries(baseline)) {
    for (const target of targets) if (!seen.get(file)?.has(target)) stale.push({ file, target });
  }
  return { files: seen.size, reads, added, stale };
}

function report(result) {
  const lines = [];
  for (const a of result.added) {
    lines.push(`FAIL ${a.file} reads the source text of res://${a.target}` +
      `${a.newFile ? ' (a new source-text check)' : ' (a new target in a baselined check)'}; ` +
      'test what the script does instead, or get a reviewer to agree and add it to BASELINE');
  }
  for (const s of result.stale) {
    lines.push(`FAIL BASELINE ${s.file} -> ${s.target} is stale: it no longer reads that source, so remove it from BASELINE`);
  }
  return lines;
}

// ---------------------------------------------------------------- synthetic scripts
{
  const old = [
    'extends SceneTree',
    'func _init():',
    '\tvar src := FileAccess.get_file_as_string("res://scenes/battle/battle.gd")',
    '\tvar tables := FileAccess.get_file_as_string("res://rules/data/tables.json")   # data, not source text',
    '\t# FileAccess.get_file_as_string("res://ghost.gd") in a comment is not a read',
    '\tvar s := load("res://rules/rules.gd")   # loading a script is fine',
  ].join('\n');
  assert.deepEqual(sourceReads(old), ['scenes/battle/battle.gd']);
  const base = { 'godot/x/test/old_check.gd': ['scenes/battle/battle.gd'] };
  assert.deepEqual(report(checkReads(new Map([['godot/x/test/old_check.gd', old]]), base)), []);

  // a new check that scrapes source text fails, in each form the lint knows
  const forms = [
    "\tvar t := FileAccess.get_file_as_string('res://fx/fx.gd')",
    '\tvar f := FileAccess.open("res://fx/fx.gd", FileAccess.READ)',
    '\tconst SRC := "res://fx/fx.gd"\n\tvar t = FileAccess.get_file_as_string(SRC)',
    '\tvar src: String = "res://fx/fx.gd"\n\tvar f = FileAccess.open(src, FileAccess.READ)',
  ];
  for (const form of forms) {
    const result = checkReads(new Map([['godot/x/test/old_check.gd', old], ['godot/x/test/new_check.gd', `func _init():\n${form}`]]), base);
    assert.deepEqual(result.added, [{ file: 'godot/x/test/new_check.gd', target: 'fx/fx.gd', newFile: true }], form);
    assert.match(report(result)[0], /new_check\.gd reads the source text of res:\/\/fx\/fx\.gd \(a new source-text check\)/);
  }
  // review round 1 (issue 4084): spacing before "(", raw literals and nested parentheses must not slip past
  const bypasses = [
    '\tvar t := FileAccess.get_file_as_string ("res://fx/fx.gd")',
    '\tvar t := FileAccess.get_file_as_string\t(\n\t\t"res://fx/fx.gd"\n\t)',
    '\tvar f := FileAccess . open ("res://fx/fx.gd", FileAccess.READ)',
    '\tvar t := FileAccess.get_file_as_string(r"res://fx/fx.gd")',
    "\tvar t := FileAccess.get_file_as_string(r'res://fx/fx.gd')",
    '\tvar t := FileAccess.get_file_as_string(str("res://fx/fx.gd"))',
    '\tvar t := FileAccess.get_file_as_string((("res://fx/fx.gd")))',
    '\tvar t := FileAccess.get_file_as_string(String(("res://fx/%s.gd" % "fx").replace("%", "")))',
    '\tconst SRC := r"res://fx/fx.gd"\n\tvar t = FileAccess.get_file_as_string ((SRC))',
    '\tvar t := FileAccess.get_file_as_bytes("res://fx/fx.gd").get_string_from_utf8()',
  ];
  for (const form of bypasses) {
    const got = sourceReads(`func _init():\n${form}`);
    assert.ok(got.length === 1 && got[0].startsWith('fx/'), `${form} -> ${JSON.stringify(got)}`);
    const result = checkReads(new Map([['godot/x/test/old_check.gd', old], ['godot/x/test/new_check.gd', `func _init():\n${form}`]]), base);
    assert.equal(result.added.length, 1, form);
  }
  // a read spelled inside a string is not a read, and a name inside a string argument is not the constant
  assert.deepEqual(sourceReads('func f():\n\tprint("FileAccess.get_file_as_string(\\"res://fx/fx.gd\\")")'), []);
  assert.deepEqual(sourceReads('const SRC := "res://fx/fx.gd"\nfunc f():\n\tvar t = FileAccess.get_file_as_string("SRC.txt")'), []);
  // a path constant that is only loaded, not read as text, is fine
  assert.deepEqual(sourceReads('const SRC := "res://fx/fx.gd"\nfunc f():\n\tvar s = load(SRC)'), []);

  // review round 3 (issue 4084): triple-quoted strings are read file-wide, the same way in both lints
  // (b) a quote of either kind inside a triple-quoted string keeps the rest of the file in step, so the read after it counts
  assert.deepEqual(sourceReads([
    'func _init():',
    '\tvar note := """The 4" gun"""',
    '\tvar src := FileAccess.get_file_as_string("res://rules/rules.gd")',
  ].join('\n')), ['rules/rules.gd']);
  assert.deepEqual(sourceReads([
    'func _init():',
    "\tvar tip := '''don't say \"fire\" twice'''",
    '\tvar hash := """a # here is not a comment"""',
    '\tvar src := FileAccess.get_file_as_string("res://fx/fx.gd")',
  ].join('\n')), ['fx/fx.gd']);
  // (a) a read or a path constant spelled inside a triple-quoted string is not one
  assert.deepEqual(sourceReads('var DOC := """\nFileAccess.get_file_as_string("res://fx/fx.gd")\n"""'), []);
  assert.deepEqual(sourceReads('var DOC := """\nconst SRC := "res://fx/fx.gd"\n"""\nfunc f():\n\tvar t = FileAccess.get_file_as_string(SRC)'), []);
  // a triple-quoted path is still a path, and so is a triple-quoted constant
  assert.deepEqual(sourceReads('func f():\n\tvar t = FileAccess.get_file_as_string("""res://fx/fx.gd""")'), ['fx/fx.gd']);
  assert.deepEqual(sourceReads('const SRC := """res://fx/fx.gd"""\nfunc f():\n\tvar t = FileAccess.get_file_as_string(SRC)'), ['fx/fx.gd']);
  // a plain string left open at the end of its line ends there, so it cannot swallow the next line's read
  assert.deepEqual(sourceReads('func f():\n\tvar bad := "never closed\n\tvar t = FileAccess.get_file_as_string("res://fx/fx.gd")'), ['fx/fx.gd']);

  // a baselined check that starts scraping one more script fails
  const grown = checkReads(new Map([['godot/x/test/old_check.gd', `${old}\n\tvar t := FileAccess.get_file_as_string("res://main/main.gd")`]]), base);
  assert.deepEqual(grown.added, [{ file: 'godot/x/test/old_check.gd', target: 'main/main.gd', newFile: false }]);

  // a check moved to behaviour leaves a stale baseline line, which fails until it is removed
  const moved = checkReads(new Map([['godot/x/test/old_check.gd', 'func _init():\n\tvar s := load("res://rules/rules.gd")']]), base);
  assert.deepEqual(moved.stale, [{ file: 'godot/x/test/old_check.gd', target: 'scenes/battle/battle.gd' }]);
  assert.match(report(moved)[0], /BASELINE .* is stale/);
}

// ---------------------------------------------------------------- the real scripts
function walk(dir, out = []) {
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    if (SKIP_DIRS.has(entry.name)) continue;
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) walk(full, out);
    else if (entry.name.endsWith('.gd')) out.push(full);
  }
  return out;
}
const scripts = new Map();
for (const file of walk(path.join(ROOT, 'godot'))) {
  scripts.set(path.relative(ROOT, file).split(path.sep).join('/'), fs.readFileSync(file, 'utf8'));
}
const result = checkReads(scripts, BASELINE);
const failures = report(result);
for (const line of failures) console.error(line);
if (failures.length) {
  process.exitCode = 1;
} else {
  console.log(`PASS source_text_4084: ${result.files} baselined checks read ${result.reads} scripts' source text ` +
    `(${Object.keys(BASELINE).length} files in BASELINE); no new source-text check among ${scripts.size} scripts`);
}

module.exports = { checkReads, sourceReads };
