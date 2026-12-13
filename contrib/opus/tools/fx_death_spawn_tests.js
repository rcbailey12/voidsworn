'use strict';
// Issue 354: every picture fx_death spawns records its spawn with fx.record_spawn, and the death vent is rooted
// on the real plating by the hull ray used since PR 327.
//
// This is the always-runnable guard: it checks the wiring in godot/fx/fx_death.gd so a later edit cannot silently drop
// the record calls again. When a Godot binary is available it also runs the behaviour check
// godot/fx/test/death_spawn_check.gd on the PC-built hulls (a real Eclipse cruiser, a hull that does not fill its box).
// On CI this row checks wiring only. The GPU check list owns the separate behaviour check.
const fs = require('fs');
const path = require('path');
const { spawnSync } = require('child_process');
const { runHeadlessCheck } = require('../../../tools/pc/godot_check_profile');
const ROOT = path.resolve(__dirname, '../../..');

const fails = [];
const ok = (cond, msg) => { if (!cond) fails.push(msg); };

const deathPath = path.join(ROOT, 'godot/fx/fx_death.gd');
const deathVfxPath = path.join(ROOT, 'godot/fx/fx_death_vfx.gd');
const corePath = path.join(ROOT, 'godot/fx/layers/core.gd');
const meridianPath = path.join(ROOT, 'godot/fx/layers/meridian.gd');
const checkPath = path.join(ROOT, 'godot/fx/test/death_spawn_check.gd');
ok(fs.existsSync(deathPath), 'missing godot/fx/fx_death.gd');
ok(fs.existsSync(deathVfxPath), 'missing godot/fx/fx_death_vfx.gd');
ok(fs.existsSync(corePath), 'missing godot/fx/layers/core.gd');
ok(fs.existsSync(meridianPath), 'missing godot/fx/layers/meridian.gd');
ok(fs.existsSync(checkPath), 'missing godot/fx/test/death_spawn_check.gd');
const src = fs.existsSync(deathPath) ? fs.readFileSync(deathPath, 'utf8') : '';
const deathVfx = fs.existsSync(deathVfxPath) ? fs.readFileSync(deathVfxPath, 'utf8') : '';
const core = fs.existsSync(corePath) ? fs.readFileSync(corePath, 'utf8') : '';
const meridian = fs.existsSync(meridianPath) ? fs.readFileSync(meridianPath, 'utf8') : '';

function body(script, name) {
  return (script.split(`\nstatic func ${name}(`)[1] || '').split(/\r?\n\S/)[0];
}

const flash = body(src, '_core_flash_inner');
ok(/DEATH_VFX\.emit_sunward_seam_blast\(fx, src,[^\r\n]*band, 1\.0, soft, frame/.test(flash),
   'the authored Sunward flash does not pass its ship and frame');
ok(/MERIDIAN\.split\(fx, src,[^\r\n]*soft, frame/.test(flash)
   && /DEATH_VFX\.emit_meridian_blast\(fx, s,[^\r\n]*soft, frame/.test(body(meridian, 'split')),
   'the authored Meridian split blast does not pass its ship and frame');
ok(/core\.death_body\(fx, src,[^\r\n]*band, soft, frame/.test(flash), 'the shared death flash does not pass its ship and frame');
ok(/_spawn_card\(fx, src,[\s\S]*frame,/.test(body(deathVfx, 'emit_sunward_seam_blast'))
   && /_spawn_card\(fx, src,[\s\S]*frame,/.test(body(deathVfx, 'emit_meridian_blast'))
   && /_spawn_card\(fx, src,[\s\S]*frame,/.test(body(deathVfx, 'emit_chorus_rupture'))
   && /_spawn_card\(fx, src,[\s\S]*frame,/.test(body(deathVfx, 'emit_chorus_ichor'))
   && /if is_instance_valid\(src\):\s*\r?\n\s*fx\.record_spawn\(src, p, false, frame\)/.test(body(deathVfx, '_spawn_card')),
   'Stage 2 death VFX emitters do not record their picture and source frame');
const flipbook = body(src, 'flipbook');
ok(/const VENT_ROOT_FRAC := 0\.40/.test(src), 'the remaining flipbook vent no longer uses its measured root');
ok(/fx\.record_spawn\(src, mi\.get_meta\("gas_root"\), false, frame\)/.test(flipbook)
   && /fx\.record_spawn\(src, mi\.get_meta\("gas_root"\)\)/.test(flipbook),
   'flipbook does not record the picture root with and without a source frame');
ok(/hit_body\(fx, src,[\s\S]*false, 0\.0, frame/.test(body(core, 'death_body'))
   && /_body\(fx, src,[^\r\n]*power, frame/.test(body(core, 'hit_body'))
   && /if is_instance_valid\(src\): fx\.record_spawn\(src, p, false, frame\)/.test(body(core, '_body')),
   'the shared core does not record its picture and source frame');

const vent = body(src, '_split_vent');
ok(/s\.hull\.ray\(lp \+ ln \* s\.hull\.L, -ln\)/.test(vent)
   && /p: Vector3 = pose \* \(hit\["p"\] as Vector3\)/.test(vent)
   && /gas_puff\(fx, s, p,[^\r\n]*inherited, pose\)/.test(vent),
   'the death vent does not pass the real hull ray root and pose to the shared gas');
ok(/gas_puff\(fx, src, node\.to_global\(node\.get_meta\("tear_site"[^\r\n]*, frame\)/.test(body(src, '_section_cooldown')),
   'a released section does not pass the moving tear and source frame to the shared gas');
ok(/DAMAGE_PLUME\.puff\(fx, faction, p,/.test(body(src, 'gas_puff'))
   && /fx\.record_spawn\(src, p, false, frame\)/.test(body(src, 'gas_puff')),
   'shared gas puffs do not record their root in the source frame');
ok(/fx\.record_spawn\(s, plume\.global_position, false, frame\)/.test(body(src, '_vent_split_face')),
   'the attached split gas does not record its root and moving wreck frame');
ok(/fx\.record_spawn\(s, vent\.global_position, false, node\.global_transform\)/.test(body(src, '_hulk')),
   'the cold hulk plume does not record its root and wreck frame');

// Any remaining flipbook call in the death code must still carry the source ship.
const flipbooks = src.split(/\r?\n/).filter(l => /flipbook\(/.test(l) && !/static func flipbook\(/.test(l));
for (const line of flipbooks) {
  ok(/,\s*(src|s)\b/.test(line), 'a death flipbook does not pass its source ship: ' + line.trim());
}

function findGodot() {
  const candidates = [process.env.GODOT,
    'C:/Users/rcbai/Downloads/voidsworn_test/godot/Godot_v4.7.2-stable_win64_console.exe'];
  for (const c of candidates) if (c && fs.existsSync(c)) return c;
  const onPath = spawnSync('godot', ['--version'], { encoding: 'utf8', windowsHide: true });
  return onPath.status === 0 ? 'godot' : null;
}

if (fails.length) {
  for (const f of fails) console.log('FAIL ' + f);
  console.log('FAIL: ' + fails.length + ' death spawn wiring check(s) failed');
  process.exit(1);
}
console.log('PASS: every fx_death picture records its spawn and the vent uses the hull ray');

const godot = process.argv.includes('--wiring-only') ? null : findGodot();
if (!godot) {
  console.log('NOTE: wiring only here. Run godot/fx/test/death_spawn_check.gd with Godot on the PC for behaviour.');
  process.exit(0);
}
const run = runHeadlessCheck(godot, ['--path', 'godot', '--script', 'res://fx/test/death_spawn_check.gd'],
  { cwd: ROOT, encoding: 'utf8', windowsHide: true, timeout: 300000, maxBuffer: 16 * 1024 * 1024 });
const out = (run.stdout || '') + (run.stderr || '');
for (const line of out.trim().split(/\r?\n/)) {
  const t = line.trim();
  if (/DEATH_SPAWN|^PASS|^FAIL|vent atlas root|^WARN|placeholder/.test(t)) console.log('  ' + t);
}
if (/placeholder hull/.test(out)) {
  console.log('NOTE: wiring only here. The behaviour check requires PC-built hulls in godot/gen.');
  process.exit(0);
}
if (run.status !== 0) {
  console.log('FAIL: the death spawn behaviour check failed');
  process.exit(1);
}
console.log('PASS: the death spawn behaviour check passed on the real hull');
