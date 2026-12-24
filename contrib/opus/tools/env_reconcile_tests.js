'use strict';
// Standing checks for the environment reconciliation (#230, FINDINGS R139): contrib/opus/briefs/environment_reconciliation.md
// and nebula_motion_spec.md. Node 18+, no dependencies. Run by run_all_checks.js (every *_tests.js in this folder).
// The audit's finding was silent disagreement between documents and code; these checks fail when the shipped value
// and the document of record part ways, so whoever changes one changes the other in the same PR.
const fs = require('fs');
const path = require('path');
const ROOT = path.resolve(__dirname, '../../..');
const read = f => fs.readFileSync(path.join(ROOT, f), 'utf8');
let pass = 0, fail = 0;
function check(ok, what) { if (ok) pass++; else { fail++; console.log('FAIL ' + what); } }
const has = (t, s) => t.includes(s);

const liv = read('godot/world/world_living.gd');
const ion = read('godot/world/ion_storm.gd');
const rocks = read('godot/world/world_rocks.gd');
const world = read('godot/world/world.gd');
const board = read('godot/render/board.gd');
const spec = read('contrib/opus/briefs/nebula_motion_spec.md');
const rec = read('contrib/opus/briefs/environment_reconciliation.md');
const kit = read('tools/blender/hs/station_kit.py');

// 1. NB8: the base drift and the layer rates (nebula_motion_spec.md sections 1 and 2)
check(has(liv, 'vec3 drift = vec3(0.012, 0.004, 0.007) * gas_time * rate;'), 'GAS_SHADER base drift is (0.012, 0.004, 0.007); change nebula_motion_spec.md section 1 with it');
check(has(liv, 'vec3 p = vW * 0.075 + drift;'), 'GAS_SHADER samples the field at 0.075 a unit (nebula_motion_spec.md section 0)');
const d = [0.012, 0.004, 0.007].map(v => v / 0.075);
const base = Math.hypot(...d);
check(Math.abs(base - 0.193) < 0.0005 && has(spec, '0.193 units a second'), `base drift rate is 0.193 u/s in code (${base.toFixed(4)}) and in the spec`);
check(has(liv, 'float rate = band < 0.5 ? 0.6 : (band < 1.5 ? 1.0 : (band < 2.5 ? 1.6 : 0.4));'), 'layer multipliers 0.6, 1.0, 1.6, 0.4 (nebula_motion_spec.md section 2)');
check(has(liv, 'sin(gas_time * 0.785398 + phase) * 0.025'), 'body breathing: period 8 s, amplitude 0.025 (section 3)');
check(has(liv, 'uniform float flat_rates = 0.0;'), 'the flattened-rate capture variant defaults off (section 2)');
// 2. NB11: the storm flash radius, in hexes (section 4)
check(/const STORM_TICK_LIFE := 0\.45\b/.test(liv) && has(liv, 'clock - float(flares.front().start) >= STORM_TICK_LIFE'), 'shield-tick flare is 0.45 s (section 4)');
// R289 / RULEBOOK 12.1: check active shaders and the new ruling, never dead storm code in calm gas.
const calm = liv.split('const GAS_SHADER :=')[1].split('const DUST_SHADER :=')[0];
check(has(liv, 'ION.CARDS if storm else GAS_SHADER') && has(liv, 'ION.FOG if storm else FOG_SHADER'), 'both storm tiers use the separate ion module');
check(!/float (?:fine|vein)\b/.test(calm) && !has(calm, 'flashes['), 'calm gas has no fine electrical contours or lightning response');
function driftRate(source, position) {
  const pattern = new RegExp(String.raw`vec3 p = ${position} \* (?:vec3\(([^)]+)\)|([\d.]+)) \+ vec3\(([^)]+)\) \* gas_time`);
  const match = pattern.exec(source);
  if (!match) return NaN;
  const scale = match[1] ? match[1].split(',').map(Number) : Array(3).fill(Number(match[2]));
  const drift = match[3].split(',').map(Number);
  return Math.hypot(...drift.map((value, i) => value / scale[i]));
}
const stormCards = driftRate(ion, 'world'), stormFog = driftRate(ion, 'WORLD_POSITION');
const calmFog = driftRate(liv.split('const FOG_SHADER :=')[1], 'WORLD_POSITION');
check(stormCards > base && stormFog > calmFog, 'storm motion is faster than calm gas in cards and fog');
check(has(spec, stormCards.toFixed(3) + ' u/s') && has(spec, stormFog.toFixed(3) + ' u/s'), 'motion spec states drift rates derived from the active storm shader');
const veil = /float rate =[^;\n]*: ([-\d.]+)\)+;/.exec(ion);
check(veil && Number(veil[1]) < 0 && has(spec, 'veil ' + Math.abs(Number(veil[1]) * stormCards).toFixed(3) + ' u/s backward'), 'storm veil retains its counter-drift at the documented live rate');
const pulse = /sin\(gas_time \* ([\d.]+)/.exec(ion);
check(pulse && has(spec, (Math.PI * 2 / Number(pulse[1])).toFixed(3) + ' s'), 'documented charge period comes from the active storm shader');
const spreads = [...ion.matchAll(/exp\(-dot\(delta, delta\) \/ ([\d.]+)\)/g)].map(row => Number(row[1]));
check(spreads.length === 2 && spreads[0] > 0 && spreads[0] === spreads[1], 'cards and volume use the same finite local lightning falloff');
const spread = spreads[0];
check(has(spec, 'exp(-d^2 / ' + spread + ')') && has(spec, Math.sqrt(spread).toFixed(1) + ' u') && has(spec, Math.sqrt(spread * Math.log(10)).toFixed(1) + ' u'), 'storm flash distances are derived from the live Gaussian, not a retired shader');
// 3. AS14: one tumble figure of record (environment_reconciliation.md section 1)
check(/const TUMBLE_K := 0\.10\b/.test(liv) && has(liv, 'return TUMBLE_K / maxf(1.0, scale_v)'), 'TUMBLE_K is 0.10 and tumble_rate uses it (reconciliation section 1)');
check(has(liv, 'uniform float tumble_k = 0.10;') && has(liv, 'min(rate, tumble_k / max(1.0, scale_v))'), 'the wreck shader caps tumble with the same figure');
check(!/0\.10 \/ max\(1\.0, scale_v\)/.test(liv), 'no second hard-coded 0.10 tumble cap in world_living.gd');
check(has(liv, 'OS.get_environment("VS_TUMBLE") == "periods" else "cap"'), 'the terrain-periods tumble is a capture variant, off by default');
check((rocks.match(/uniform float tumble_k = 0\.0;/g) || []).length === 1 && has(rocks, 'static var rock_tumble_k: float = 0.0 if OS.get_environment("VS_ROCK_TUMBLE") == "0" else 1.0'), 'rocks turn at the slow law by default (the rock shader; the crystal shader went with the clusters, issue 1361; VS_ROCK_TUMBLE=0 holds the pose)');
check(has(rec, '0.10 / max(1, scale)'), 'environment_reconciliation.md states the figure of record');
// 3b. The documents of record state the values the code side pins (contrib/muse/reviews/opus_check_286.md conditions 1 and 3)
for (const row of [
	'| Ground haze (0) | -4 to 2 | 0.6 | 0.116 u/s (0.0067 hex/s) |',
	'| Main body (1) | 1 to 8 | 1.0 | 0.193 u/s (0.011 hex/s) |',
	'| Wisps (2) | 6 to 14 | 1.6 | 0.308 u/s (0.018 hex/s) |',
	'| Tying veil (3) | 12 to 18 | 0.4 | 0.077 u/s (0.0045 hex/s) |'])
	check(has(spec, row), `nebula_motion_spec.md section 2 states the layer row: ${row}`);
check(has(spec, 'sampled at 0.075 cycles per unit'), 'nebula_motion_spec.md section 0 states the 0.075 sample rate');
check(has(spec, 'plus or minus 0.025') && has(spec, '`sin(gas_time * 0.785398 + phase)`'), 'nebula_motion_spec.md section 3 states the body breathing');
check(has(spec, 'Shipped play never sets it.'), 'nebula_motion_spec.md section 2 states the flat-rate variant is off in play');
const gap = /const STRIKE_GAP := \[([\d.]+), ([\d.]+)\]/.exec(liv);
const spacing = /var spacing := _strike_rng\.randf_range\(([\d.]+), ([\d.]+)\)/.exec(liv);
const strike = /var dur := _strike_rng\.randf_range\(([\d.]+), ([\d.]+)\)/.exec(liv);
check(gap && has(liv, 'fp.next = now + lerpf(STRIKE_GAP[0], STRIKE_GAP[1], ') && has(spec, `a storm patch waits ${gap[1]} to ${gap[2]} s between cascades`), 'nebula_motion_spec.md section 4 states the live gap between strike cascades');
check(spacing && has(spec, `its strikes start ${spacing[1]} to ${spacing[2]} s apart`), 'nebula_motion_spec.md section 4 states the live spacing inside a cascade');
check(strike && has(spec, `each strike lasts ${strike[1]} to ${strike[2]} s`), 'nebula_motion_spec.md section 4 states the live strike length');
check(has(spec, 'fades linearly over 0.45 s (`tick` decays by dt / 0.45)'), 'nebula_motion_spec.md section 4 states the shield-tick flare');
check(has(rec, 'wreck bits 2.8 (issue 2459') && has(rec, 'wrecks 7.6, plain path 3.9'), 'environment_reconciliation.md section 2 states the AS18 piece sizes');
check(has(rec, 'VS_TUMBLE=periods'), 'environment_reconciliation.md states the periods capture variant');
check(has(rec, '| Debris rocks, both paths | yes, in ROCK_SHADER |'), 'environment_reconciliation.md section 1 states rocks turn by default');
check(has(rec, 'reports the largest measured backdrop rock angle'), 'environment_reconciliation.md section 7 states R191 reporting');
check(has(rec, '`r94_shape` and `r94_heights` with `matches_r94`') && has(rec, 'the triangle ceiling is a printed value'), 'environment_reconciliation.md section 6 states the ST3 and ST5 outcomes');
check(has(rec, 'piece longer than 8.66 units'), 'environment_reconciliation.md section 3 states the AS18 cap 8.66');
check(has(rec, 'at most 8.66'), 'environment_reconciliation.md section 2 states the hero cap 8.66');
check(has(rec, '**Figures of record: nebula alpha 0.075, debris 0.065, ion storm 0.065**'), 'environment_reconciliation.md section 4 states the BD16 alphas 0.075, 0.065, 0.065');
// 4. AS18: no debris piece over 8.66 units (section 3)
const CAP = 8.66;
// Issue 710 gave both debris formulas named constants (docs/playbooks/scale.md); the largest piece is the scale range's
// top at the library's 2.0-unit rock length. Read the constants, so the two paths cannot drift from this check.
// issue 2459: the living field's small scatter is wreck kit pieces (WRECK_BIT_MAX times the kit's largest radius, doubled)
const livingMax = parseFloat((/const WRECK_BIT_MAX := ([\d.]+)/.exec(liv) || [])[1]);
const plainMax = parseFloat((/const DEBRIS_FIELD_SCALE_MAX := ([\d.]+)/.exec(world) || [])[1]);
const kitRadius = Math.max(...JSON.parse(read('godot/world/wreckage/kit.json')).pieces.map(p => p.radius));
const living = Number.isFinite(livingMax) ? livingMax * 2.0 * kitRadius : NaN;
const plain = Number.isFinite(plainMax) ? plainMax * 2.0 : NaN;
const hero = /rng\.randf_range\(1\.3, 2\.6\) if i > 0 else rng\.randf_range\(2\.6, 3\.8\)/.test(liv) ? 3.8 * 2.0 * Math.max(...JSON.parse(read('godot/world/wreckage/kit.json')).pieces.map(p => p.radius)) : NaN;
const ext = Math.max(...JSON.parse(read('godot/world/rocks/rocks.json')).rocks.map(r => Math.max(...r.ext)));
check(ext === 2.0, `library rocks are 2.0 units long at scale 1 (got ${ext}); the AS16 table assumes it`);
for (const [name, v] of [['living debris wreck bit', living], ['plain debris rock', plain], ['hero wreck piece', hero]])
  check(v <= CAP, `${name} largest length ${v} is within the AS18 cap ${CAP} (reconciliation section 3; if the formula changed, update this check and section 2)`);
// 5. BD16: zone tints of record (section 4)
const zt = /const ZONE_TINT := \{"neb": Color\(LS\.ROLE\["edge_neb"\], ([\d.]+)\), "debris": Color\(0\.83, 0\.75, 0\.53, ([\d.]+)\), "storm": Color\(1\.0, 0\.91, 0\.4, ([\d.]+)\)\}/.exec(board);
check(zt && zt[1] === '0.075' && zt[2] === '0.065' && zt[3] === '0.065', 'ZONE_TINT alphas are 0.075, 0.065, 0.065; change reconciliation section 4 with them');
// 6. R191 (4): visual tuning reports must never stop a map build (section 7).
check(!/assert\([^\n]*(?:BACKDROP_ROCK_ANGLE|_planet_ang)/.test(world) && has(world, 'AS1 largest backdrop rock') && has(world, 'PL8 planet/rock diameter'), 'AS1 and PL8 report measured values and targets instead of asserting (R191)');
// 7. ST3 and ST5: reported, not asserted (section 6)
check(!/assert abs\(hi\[0\] - lo\[0\] - 46\)/.test(kit) && !/assert hi\[2\] >= 15/.test(kit), 'ST3: station length and skyline are reported, not asserted');
check(!/assert tops ==/.test(kit) && !/assert max\(v\.co\.z for v in bpy\.data\.objects\['gantry_crossbeam'\]/.test(kit) && !/assert max\(v\.co\.z for v in bpy\.data\.objects\['secondary_process_column'\]/.test(kit), 'ST3: R94 detail heights are reported, not asserted');
check(!/assert[^\n]*triangles_roundtrip[^\n]*<=/.test(kit), 'ST5: no station triangle ceiling assert (R113)');
check(has(kit, "'Disconnected parts: '") && has(kit, "'Backward gun'") && has(kit, "'R94 primitive changed'"), 'the correctness asserts and the R100 additions-only hash check stay');
// 7b. ST3 reporting presence (opus_check_286 condition 2a)
check(has(kit, "'r94_shape': shape") && has(kit, "result['r94_heights'] = heights"), 'ST3 writes r94_shape and r94_heights into the audit');
check(has(kit, "shape['matches_r94'] =") && has(kit, "heights['matches_r94'] ="), 'ST3 sets matches_r94 for the shape and the heights');
check(has(kit, 'REPORT: shape differs from the R94 default') && has(kit, 'REPORT: heights differ from the R94 default'), 'ST3 prints a REPORT: line when the R94 default differs');
// 8. The capture setters and the two tumble law bodies (opus_check_286 condition 2b and 2c)
check(/if OS\.get_environment\("VS_GAS_FLAT"\) == "1":\s*\n\s*m\.set_shader_parameter\("flat_rates", 1\.0\)/.test(liv), 'the flat_rates setter is guarded by VS_GAS_FLAT=1');
check(has(liv, 'return minf(raw_rate, tumble_rate(scale_v))') && has(liv, 'var period := lerpf(60.0, 90.0, seed_v) if scale_v >= 1.5 else lerpf(20.0, 40.0, seed_v)') && has(liv, 'return TAU / period'), 'rock_tumble keeps the cap and periods law bodies');
check(has(liv, 'return tumble_rate(scale_v)') && has(liv, 'return TAU / lerpf(80.0, 120.0, u)'), 'wreck_tumble keeps the cap and periods law bodies');

console.log(`env_reconcile_tests: ${pass + fail} checks, ${pass} pass, ${fail} fail`);
process.exit(fail ? 1 : 0);
