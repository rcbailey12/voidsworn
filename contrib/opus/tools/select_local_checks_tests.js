'use strict';
// Refs #4221, Refs #4206.
// Mandatory historical replay self-test and unit suite for tools/ci/select_local_checks.js.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const {
  ROOT,
  GODOT_DIR,
  DEFAULT_REQUIRED_SINGLE_CAP_SEC,
  walkGodotFiles,
  buildIndex,
  extractDiffSignals,
  getGitChanges,
  parseHeadlessChecks,
  selectLocalChecks,
  formatSummary,
  main,
} = require('../../../tools/ci/select_local_checks');

// Exact production-only file lists and real diff hunks from the 5 late-caught historical PRs
// so the replay runs deterministically even on shallow fetch-depth=1 CI checkouts.
const HISTORICAL_FIXTURES = [
  {
    pr: '#4200',
    sha: '5424b4859',
    files: [
      'godot/fx/fx_damage_plume.gd',
      'godot/fx/fx_hull.gd',
      'godot/fx/fx_shaders.gd',
      'godot/fx/fx_ship.gd',
      'godot/fx/layers/debris.gd',
      'godot/fx/thrust_profile.gd',
      'godot/render/ship_view.gd',
    ],
    diffText: [
      'diff --git a/godot/fx/thrust_profile.gd b/godot/fx/thrust_profile.gd',
      '@@ -25,11 +25,11 @@ const TABLE := {',
      '- "meridian": {"style": "gas", "tint": Color(0.78, 0.9, 1.0), "ign": 0.75, "size": 0.85, "life": 0.6, "spread": 3.0,',
      '+ "meridian": {"style": "gas", "tint": Color(0.78, 0.9, 1.0), "ign": 0.75, "size": 0.85, "life": 0.95, "spread": 3.0,',
      '- "speed": 1.35, "sparks": 3, "jitter": 0.35},',
      '+ "speed": 1.35, "sparks": 0, "jitter": 0.35},',
    ].join('\n'),
    mustSelect: ['godot/scenes/battle/test/movement_stage2_check.gd'],
  },
  {
    pr: '#4203',
    sha: '8f38771b0',
    files: [
      'godot/fx/fx_breach.gd',
      'godot/fx/fx_destruct_proxy.gd',
      'godot/fx/fx_hull.gd',
      'godot/fx/fx_ship.gd',
    ],
    diffText: [
      'diff --git a/godot/fx/fx_breach.gd b/godot/fx/fx_breach.gd',
      '@@ -183,6 +183,8 @@ class Ent:',
      '+ var pending_spec := {}',
      '@@ -1436,10 +1438,38 @@ static func _edge_key(a: Vector3, b: Vector3, q: float) -> Array:',
      '- static func _edge_key(a: Vector3, b: Vector3, q: float) -> Array:',
      '+ static func _filter_surface_lods(out_lods: Array, kept_tris: PackedInt32Array) -> Array:',
      'diff --git a/godot/fx/fx_destruct_proxy.gd b/godot/fx/fx_destruct_proxy.gd',
      '@@ -12,4 +12,4 @@',
      '- const MIN_TRIS := 1024',
      '+ const MIN_TRIS := 4096',
    ].join('\n'),
    mustSelect: ['godot/fx/test/breach_lod_plates_perf_check.gd'],
  },
  {
    pr: '#4213',
    sha: '062b41a1b',
    files: [
      'godot/fx/fx.gd',
      'godot/fx/fx_hull.gd',
      'godot/fx/fx_shaders.gd',
      'godot/fx/fx_ship.gd',
      'godot/render/board.gd',
      'godot/render/look.gd',
      'godot/render/look_disc_key.gd',
      'godot/render/ship_view.gd',
      'godot/render/squadron_wing.gd',
      'godot/render/static_caches.gd',
      'godot/ui/battle/target_card.gd',
    ],
    diffText: [
      'diff --git a/godot/fx/fx_hull.gd b/godot/fx/fx_hull.gd',
      '@@ -758,7 +758,8 @@',
      '+ vec3 fx_hn = fx_hull_n * inversesqrt(max(dot(fx_hull_n, fx_hull_n), 1e-12));',
      '- float fx_ax = dot(normalize(fx_hull_n), fx_axes[i].xyz);',
      '+ float fx_ax = dot(fx_hn, fx_axes[i].xyz);',
      '+ vec3 fx_pd_n = plane_d * inversesqrt(max(dot(plane_d, plane_d), 1e-12));',
      '- && fx_ax < 0.2 && fx_ax > -0.2 && dot(normalize(fx_hull_n), normalize(plane_d)) > 0.75',
      '+ && fx_ax < 0.2 && fx_ax > -0.2 && dot(fx_hn, fx_pd_n) > 0.75',
      '- if (fx_gone && abs(dot(normalize(fx_hull_n), fx_axes[i].xyz)) > 0.35) { discard; }',
      '+ if (fx_gone && abs(dot(fx_hn, fx_axes[i].xyz)) > 0.35) { discard; }',
    ].join('\n'),
    mustSelect: ['godot/fx/test/chorus_rupture_check.gd'],
  },
  {
    pr: '#4214',
    sha: '8ba6c99c1',
    files: [
      'godot/audio/cues.json',
      'godot/audio/sfx.gd',
      'godot/campaign/campaign.gd',
      'godot/campaign/preview_op.gd',
      'godot/fx/fx_combat_vfx.gd',
      'godot/fx/fx_death_vfx.gd',
      'godot/fx/fx_special.gd',
      'godot/fx/fx_weapons.gd',
      'godot/fx/layers/book.gd',
      'godot/fx/layers/debris.gd',
      'godot/fx/layers/pilot.gd',
      'godot/main/campaign_host.gd',
      'godot/music/music_player.gd',
      'godot/scenes/battle/battle.gd',
      'godot/ui/campaign/ship_offer_card.gd',
      'godot/ui/campaign/shipyard.gd',
    ],
    diffText: [
      'diff --git a/godot/fx/fx_weapons.gd b/godot/fx/fx_weapons.gd',
      '@@ -1652,11 +1652,22 @@ static func _harmonics(fx, from: Vector3, dir: Vector3, length: float, fire: float, life: float, col: Color, k: float, beam: Dictionary) -> void:',
      '+ book.draw(fx, "lw_muzzle_ring", from, dir, fire + life * 0.16 * float(j), 5.2 * k, travel, col, 1.25,',
      '@@ -3585,7 +3596,11 @@ static func _shot_down(fx, p: Dictionary) -> void:',
      '- fx.ring(pp, -d if d.length_squared() > 0.01 else Vector3.UP, now, 0.23, down_col, 0.8, 0.4 * k, 3.6 * k, 3, 0.0, 0.0, 22.0)',
      '+ load("res://fx/layers/book.gd").draw(fx, "lw_muzzle_ring", pp, -d, now, 3.6 * k, 0.23, down_col, 0.8)',
      'diff --git a/godot/scenes/battle/battle.gd b/godot/scenes/battle/battle.gd',
      '@@ -12086,7 +12114,8 @@ func _process(dt: float) -> void:',
      '- LOOK.apply_shadow_zoom(key_light, float(cam.r), _shadow_low)',
      '+ LOOK.apply_shadow_zoom(key_light, cam.eased_radius() if cam is CamRig else float(cam.r), _shadow_low)',
    ].join('\n'),
    mustSelect: [
      'godot/fx/test/weapon_layers_check.gd',
      'godot/render/test/phase5eb_perf_check.gd',
    ],
  },
  {
    pr: '#4218',
    sha: 'edcb72c56',
    files: [
      'godot/fx/fx.gd',
      'godot/fx/fx_death.gd',
      'godot/fx/fx_pool.gd',
      'godot/fx/fx_ship.gd',
      'godot/fx/fx_weapons.gd',
      'godot/render/look.gd',
      'godot/scenes/battle/battle.gd',
    ],
    diffText: [
      'diff --git a/godot/fx/fx.gd b/godot/fx/fx.gd',
      '@@ -755,6 +758,8 @@ func track_attached_pic(mi: MeshInstance3D, gen: int, anchor: Node3D) -> void:',
      '+ if s.has_meta("cut_stale_fallback"):',
      '+   keep.append(s.get_meta("cut_stale_fallback"))',
      'diff --git a/godot/fx/fx_death.gd b/godot/fx/fx_death.gd',
      '@@ -2869,7 +2898,7 @@ static func build_pieces(fx, s, job: Dictionary, deadline: int) -> bool:',
      '- static func build_pieces(fx, s, job: Dictionary, deadline: int) -> bool:',
      '+ static func build_pieces(fx, s, job: Dictionary, deadline: int, skip_paint := false) -> bool:',
      '- if job["built"] and s.dead and _keep_wreck_paint(s.faction) and fx.now < _wreck_paint_deadline(s):',
      '+ if job["built"] and not skip_paint and s.dead and _keep_wreck_paint(s.faction) and fx.now < _wreck_paint_deadline(s):',
      '@@ -9804,8 +9833,8 @@ static func _break_up_when_ready(fx, s, cause: String, tint: Color, deadline: float) -> void:',
      '+ var stale: Dictionary = s.get_meta("cut_stale_fallback") if s.has_meta("cut_stale_fallback") else {}',
    ].join('\n'),
    mustSelect: [
      'godot/fx/test/lossless_perf_4037_check.gd',
      'godot/fx/test/weapon_layer_atlas_check.gd',
    ],
  },
];

function hasLocalCommit(sha) {
  try {
    execFileSync('git', ['cat-file', '-e', sha + '^{commit}'], {
      cwd: ROOT,
      env: { ...process.env, GIT_NO_LAZY_FETCH: '1' },
      stdio: 'ignore',
      windowsHide: true,
    });
    return true;
  } catch {
    return false;
  }
}

function countDiskReads(fn) {
  const orig = fs.readFileSync;
  const reads = new Map();
  let total = 0;
  fs.readFileSync = function countedReadFileSync(filePath, ...rest) {
    const key = typeof filePath === 'string' ? path.resolve(filePath) : String(filePath);
    reads.set(key, (reads.get(key) || 0) + 1);
    total++;
    return orig.call(this, filePath, ...rest);
  };
  try {
    return { value: fn(), total, reads };
  } finally {
    fs.readFileSync = orig;
  }
}

function assertSinglePassIndexReads(label, readInfo, walkedCount) {
  assert(readInfo.total <= walkedCount + 3,
    `${label}: expected single-pass index reads <= ${walkedCount + 3}, got ${readInfo.total}`);
  for (const [filePath, count] of readInfo.reads.entries()) {
    if (filePath.endsWith('.gd') || filePath.endsWith('.tscn')) {
      assert.equal(count, 1, `${label}: expected single read of ${filePath}, got ${count}`);
    }
  }
}

function assertIndexBounds(index, label) {
  assert(index.checks.length >= 400, `${label}: expected >= 400 registered checks, got ${index.checks.length}`);
  assert.equal(index.checkByName.size, index.checks.length, `${label}: duplicate check name in index`);
  assert.equal(index.checkByPath.size, index.checks.length, `${label}: duplicate check path in index`);
  for (const rec of index.checks) {
    for (const via of rec.hop2Deps.values()) {
      assert((index.directRefDf.get(via) || 0) <= 25,
        `${label}: hop2 edge via hub ${via} exceeds HUB_FANOUT_LIMIT`);
    }
  }
  for (const [tok, list] of index.tokenToTests.entries()) {
    assert(list.length > 0 && list.length <= 25,
      `${label}: token posting list ${tok} exceeds TOKEN_DF_LIMIT (${list.length})`);
  }
  for (const [lit, list] of index.literalToTests.entries()) {
    assert(list.length > 0 && list.length <= 25,
      `${label}: literal posting list ${lit} exceeds TOKEN_DF_LIMIT (${list.length})`);
  }
}

function assertReplay(label, result, mustSelect) {
  assert(result.totalRegistered >= 400, `${label}: expected >= 400 registered checks, got ${result.totalRegistered}`);
  assert(result.selected.length > 0 && result.selected.length <= 40,
    `${label}: expected 1..40 bounded checks, got ${result.selected.length}`);
  assert(Number.isFinite(result.elapsedMs) && result.elapsedMs >= 0,
    `${label}: expected finite non-negative elapsedMs, got ${result.elapsedMs}`);
  const selectedPaths = new Set(result.selected.map(item => 'godot/' + item.script));
  for (const want of mustSelect) {
    assert(selectedPaths.has(want),
      `${label}: missing required late-caught neighbor check ${want}; selected: ${[...selectedPaths].join(', ')}`);
  }
  for (const item of result.selected) {
    assert(item.reasons.length > 0, `${label}: selected check ${item.name} missing selection reasons`);
  }
  assert.equal(result.skippedCount, result.totalRegistered - result.selected.length,
    `${label}: skippedCount accounting mismatch`);
}

// 1. Deterministic index work bounds & historical fixture replay (runs everywhere, including shallow CI clones).
const walkedFiles = walkGodotFiles(GODOT_DIR, new Set(['.gd', '.tscn']));
const coldStart = Date.now();
const coldIndexRead = countDiskReads(() => buildIndex());
const sharedIndex = coldIndexRead.value;
const coldBuildMs = Date.now() - coldStart;
assertSinglePassIndexReads('cold index', coldIndexRead, walkedFiles.length);
assertIndexBounds(sharedIndex, 'cold index');

let liveCommitsChecked = 0;
for (let i = 0; i < HISTORICAL_FIXTURES.length; i++) {
  const fx = HISTORICAL_FIXTURES[i];
  const warmRead = countDiskReads(() => selectLocalChecks({
    files: fx.files,
    diffText: fx.diffText,
    index: sharedIndex,
  }));
  assert.equal(warmRead.total, 0, `fixture ${fx.pr}: cached index selection must perform zero disk reads`);
  const res = warmRead.value;
  assertReplay(`fixture ${fx.pr} (${fx.sha})`, res, fx.mustSelect);

  // Verify cold end-to-end resolution (fresh index build) matches cached selection with single-pass reads.
  if (i === 0) {
    const coldSelectRead = countDiskReads(() => selectLocalChecks({ files: fx.files, diffText: fx.diffText }));
    assertSinglePassIndexReads(`cold fixture ${fx.pr}`, coldSelectRead, walkedFiles.length);
    assertReplay(`cold fixture ${fx.pr} (${fx.sha})`, coldSelectRead.value, fx.mustSelect);
    assert.deepEqual(coldSelectRead.value.selected, res.selected,
      `fixture ${fx.pr}: cold and cached index selections diverged`);
    assert.equal(coldSelectRead.value.skippedCount, res.skippedCount,
      `fixture ${fx.pr}: cold and cached skippedCount diverged`);
  }

  // Determinism check: identical inputs produce identical ordered list with zero extra disk reads.
  const repeatRead = countDiskReads(() => selectLocalChecks({
    files: fx.files,
    diffText: fx.diffText,
    index: sharedIndex,
  }));
  assert.equal(repeatRead.total, 0, `fixture ${fx.pr}: repeat cached selection must perform zero disk reads`);
  assert.deepEqual(res.selected.map(x => x.name), repeatRead.value.selected.map(x => x.name),
    `fixture ${fx.pr}: non-deterministic selection order`);

  // Also replay against the REAL git commit when present in local git history (production-only subset).
  if (hasLocalCommit(fx.sha)) {
    const gitData = getGitChanges({ diffCommit: fx.sha });
    const prodOnly = gitData.files.filter(f => !f.includes('/test/'));
    const liveRead = countDiskReads(() => selectLocalChecks({
      files: prodOnly,
      diffText: gitData.diffText,
      index: sharedIndex,
    }));
    assert.equal(liveRead.total, 0, `real-git ${fx.pr}: cached selection must perform zero disk reads`);
    assertReplay(`real-git ${fx.pr} (${fx.sha})`, liveRead.value, fx.mustSelect);
    liveCommitsChecked++;
  }
}
console.log(
  `PASS 5 historical PR replays (#4200, #4203, #4213, #4214, #4218) selected all 7 late-caught neighbor checks ` +
  `(bounded <= 40 checks, single-pass index ${coldIndexRead.total} reads in ${coldBuildMs} ms, ${liveCommitsChecked} live git replays)`
);

// 2. Direct edited test files ALWAYS come first.
{
  const direct = selectLocalChecks({
    files: ['godot/fx/fx_breach.gd', 'godot/audio/test/smoke_lifetime_check.gd'],
    index: sharedIndex,
  });
  assert.equal(direct.selected[0].script, 'audio/test/smoke_lifetime_check.gd');
  assert.equal(direct.selected[0].direct, true);
  assert(direct.selected[0].reasons[0].startsWith('direct-test:'));
}

// 3. Cross-cutting shader invariant anchor + non-game skips.
{
  const shaders = selectLocalChecks({ files: ['godot/fx/fx_shaders.gd'], index: sharedIndex });
  const names = new Set(shaders.selected.map(x => x.name));
  assert(names.has('wave6c_1542_perf_check'), 'fx_shaders.gd must select wave6c_1542_perf_check');
  assert(names.has('smoke_lighting_check'), 'fx_shaders.gd must select smoke_lighting_check');
  assert(names.has('explosion_alignment_4183_check'));
  const probe = selectLocalChecks({ files: ['godot/tools/ci/vertex_probe.gd'], index: sharedIndex });
  for (const name of ['wave6c_1542_perf_check', 'smoke_lighting_check', 'explosion_alignment_4183_check']) {
    assert(probe.selected.find(x => x.name === name)?.reasons.some(r => r.startsWith('anchor:fx_shaders_bank')));
  }
  const unrelated = selectLocalChecks({ files: ['godot/unknown.gd'], index: sharedIndex });
  assert.deepEqual(unrelated.selected.map(x => [x.name, x.setup]).sort(),
    [['hunter_read_test', '-'], ['map_readonly_test', '-']]);
  assert(shaders.selected.length <= 40, 'fx_shaders.gd must stay bounded');

  const docs = selectLocalChecks({ files: ['docs/notes.md', 'tools/pc/runner.ps1'], index: sharedIndex });
  assert.equal(docs.selected.length, 0);
  assert.equal(docs.skippedCount, docs.totalRegistered);
}

// 4. CLI flags (--files, --max-checks, --budget-sec, --json) and validation.
{
  const lines = [];
  main(['--files', 'godot/fx/thrust_profile.gd', '--max-checks', '12', '--budget-sec', '60', '--json'],
    ROOT, line => lines.push(line));
  const parsed = JSON.parse(lines.join('\n'));
  assert(parsed.selected.length > 0 && parsed.selected.length <= 12);
  assert(parsed.selected.some(x => x.script === 'scenes/battle/test/movement_stage2_check.gd'));
  assert.throws(() => main(['--files', 'godot/fx/fx_breach.gd', '--max-checks', '0'], ROOT, () => {}),
    /Invalid --max-checks/);
  assert.throws(() => main(['--files', 'godot/fx/fx_breach.gd', '--jobs', '0'], ROOT, () => {}),
    /Invalid --jobs/);
}

// 5. Regression tests for strict --budget-sec / --max-checks, checks found by name, and escaped literals.
{
  // 5a. --budget-sec 1 must NOT silently admit a 12 s check as candidate #1; reports it in skipped and deferredRequired with reason "budget".
  const tightBudget = selectLocalChecks({
    files: ['godot/fx/thrust_profile.gd'],
    budgetSec: 1,
    jobs: 4,
    index: sharedIndex,
  });
  assert(tightBudget.selected.every(x => x.seconds <= 1),
    `--budget-sec 1 admitted a check > 1 s: ${JSON.stringify(tightBudget.selected)}`);
  const skippedMove = tightBudget.skipped.find(x => x.name === 'movement_stage2_check');
  assert(skippedMove, 'movement_stage2_check must appear in skipped under --budget-sec 1');
  assert.equal(skippedMove.reason, 'budget');
  assert(tightBudget.deferredRequired.some(x => x.name === 'movement_stage2_check' && x.reason === 'budget'),
    'movement_stage2_check must be surfaced in deferredRequired under --budget-sec 1');
  assert.match(formatSummary(tightBudget), /Deferred required proof.*movement_stage2_check/);

  // 5b. --max-checks 1 must cap even when two direct test files are edited; 2nd direct test goes to skipped and deferredRequired ("max-checks").
  const twoDirect = selectLocalChecks({
    files: [
      'godot/audio/test/smoke_lifetime_check.gd',
      'godot/fx/test/lossless_perf_4037_check.gd',
    ],
    maxChecks: 1,
    budgetSec: 60,
    index: sharedIndex,
  });
  assert.equal(twoDirect.selected.length, 1, 'two direct checks must still obey --max-checks 1');
  const skippedDirect = twoDirect.skipped.find(x => x.direct);
  assert(skippedDirect, 'second direct check must be reported in skipped');
  assert.equal(skippedDirect.reason, 'max-checks');
  assert(twoDirect.deferredRequired.some(x => x.direct && x.reason === 'max-checks'),
    'second direct check must be surfaced in deferredRequired');

  // 5c. A new *_check.gd or *_test.gd with no row registers itself (issue 4408) and leads the plan as a direct check.
  const tmpGodot = fs.mkdtempSync(path.join(os.tmpdir(), 'select-unreg-'));
  try {
    fs.mkdirSync(path.join(tmpGodot, 'tools/ci'), { recursive: true });
    fs.mkdirSync(path.join(tmpGodot, 'fx/test'), { recursive: true });
    fs.writeFileSync(path.join(tmpGodot, 'tools/ci/godot_checks.txt'),
      'headless|fx/test/existing_check.gd|-|-|fixture\ngpu|fx/test/window_check.gd|-|-|fixture\n');
    fs.writeFileSync(path.join(tmpGodot, 'fx/test/window_check.gd'), 'extends SceneTree\n');
    fs.writeFileSync(path.join(tmpGodot, 'fx/test/existing_check.gd'),
      'extends SceneTree\nconst X := preload("res://fx/fx_breach.gd")\n');
    fs.writeFileSync(path.join(tmpGodot, 'fx/test/brand_new_check.gd'),
      'extends SceneTree\nfunc _init(): quit(0)\n');
    fs.writeFileSync(path.join(tmpGodot, 'fx/test/brand_new_test.gd'),
      'extends SceneTree\nfunc _init(): quit(0)\n');
    // The shared contract: the name, the five fields and their values stay the same for a row and a found check.
    assert.deepEqual(parseHeadlessChecks(tmpGodot), ['existing_check', 'brand_new_check', 'brand_new_test'].map(name => ({
      name, script: `fx/test/${name}.gd`, setup: '-', args: '-', repoPath: `godot/fx/test/${name}.gd` })));

    const foundRes = selectLocalChecks({
      files: ['godot/fx/test/brand_new_check.gd', 'godot/fx/test/window_check.gd', 'godot/fx/fx_breach.gd'],
      godotDir: tmpGodot,
    });
    assert.equal(foundRes.selected[0].path, 'godot/fx/test/brand_new_check.gd');
    assert.equal(foundRes.selected[0].kind, 'headless');
    assert.equal(foundRes.selected[0].direct, true);
    assert.equal(foundRes.skippedCount, foundRes.totalRegistered - foundRes.selected.length);
    assert(!foundRes.selected.some(x => x.name === 'window_check'), 'a gpu row must never be selected as headless');
    assert.equal(foundRes.selected[0].setup, '-');
    assert.equal(foundRes.selected[0].args, '-');
    // A deleted check is not on the list.
    const missingRes = selectLocalChecks({
      files: ['godot/fx/test/does_not_exist_check.gd'],
      godotDir: tmpGodot,
    });
    assert.equal(missingRes.selected.length, 0);
  } finally {
    fs.rmSync(tmpGodot, { recursive: true, force: true });
  }

  // 5d. Escaped quotes inside string literals are parsed cleanly.
  const diffWithEscapes = [
    'diff --git a/godot/fx/fx_hull.gd b/godot/fx/fx_hull.gd',
    '@@ -1,1 +1,1 @@',
    '+ var s := "escaped \\"fx_hn_literal\\" token"',
  ].join('\n');
  const sig = extractDiffSignals(diffWithEscapes, ['godot/fx/fx_hull.gd']);
  assert(sig.changedTokens.has('fx_hn_literal'), 'expected token inside escaped-quote literal');
}
console.log('PASS direct-test priority, strict budget/max-checks, checks found by name, escaped literals, and CLI options');

// 6. Issue 4242: a leaf-only edit to a module split out of battle.gd selects its neighbour checks. battle.gd (the only
// script that preloads them) is a hub, so the anchors are the only route; before them each edit selected 0 checks.
{
  const LEAVES = {
    'godot/scenes/battle/battle_flight.gd': ['movement_flight_check', 'movement_stage2_check', 'nose_first_check',
      'movement_playback_check', 'turn_curve_3066_check', 'm4a_blockers_comets_check'],
    'godot/scenes/battle/battle_arc_fans.gd': ['fan_range_test', 'battle_reads_1446_check', 'wave2a_hud_check', 'hud_polish_4302_check'],
    'godot/scenes/battle/battle_volley_math.gd': ['volley_float_echo_3775_check', 'battle_feedback_1481_check',
      'hit_timing_check', 'shield_overlap_check', 'miss_on_hit_3111_check', 'fire_ux_4073_check'],
  };
  for (const [file, want] of Object.entries(LEAVES)) {
    assert(fs.existsSync(path.join(ROOT, file)), `${file} must exist`);
    // the anchor loop skips an unknown name silently, so every one must be a registered check
    for (const name of want) assert(sharedIndex.checkByName.has(name), `${name} must be a registered check`);
    const res = selectLocalChecks({ files: [file], index: sharedIndex });
    const names = new Set(res.selected.map(x => x.name));
    for (const name of want) assert(names.has(name), `${file} alone must select ${name} (got ${[...names].join(', ')})`);
    assert(res.selected.every(x => x.reasons.some(r => r === 'campaign-read' || r.startsWith('anchor:battle_'))),
      `${file} alone selects only its anchored checks`);
    // the same through the CLI's --files path
    const lines = [];
    main(['--files', file, '--json'], ROOT, line => lines.push(line));
    const cli = new Set(JSON.parse(lines.join('\n')).selected.map(x => x.name));
    for (const name of want) assert(cli.has(name), `--files ${file} must select ${name}`);
  }
}
console.log('PASS issue 4242: leaf-only edits to battle_flight, battle_arc_fans and battle_volley_math select their neighbour checks');

// 7. Issue 4249: a leaf-only edit to a module split out of fx_death.gd selects the checks that drive it. fx_death.gd (the
// only script that preloads them) is a hub, so the anchors are the only route; before them each edit selected 0 checks.
{
  const LEAVES = {
    'godot/fx/fx_death_cut_types.gd': ['death_cut_worker_race_3499_check', 'battle_cut_lanes_2336_check',
      'battle_rebuild_2336_check', 'threaded_placeholder_cut_3250_check'],
    'godot/fx/fx_death_plan_math.gd': ['death_cut_worker_race_3499_check', 'added_joint_tear_2429_check',
      'meridian_death_4103_check', 'authored_interiors_check'],
    'godot/fx/fx_death_section.gd': ['section_fit_3290_check', 'death_interiors_check', 'death_cut_worker_race_3499_check',
      'threaded_placeholder_cut_3250_check', 'death_authored_check'],
    'godot/fx/fx_death_peel.gd': ['death_interiors_check', 'death_cut_worker_race_3499_check'],
  };
  for (const [file, want] of Object.entries(LEAVES)) {
    assert(fs.existsSync(path.join(ROOT, file)), `${file} must exist`);
    // the anchor loop skips an unknown name silently, so every one must be a registered check
    for (const name of want) assert(sharedIndex.checkByName.has(name), `${name} must be a registered check`);
    const res = selectLocalChecks({ files: [file], index: sharedIndex });
    assert(res.selected.length > 0, `${file} alone must select at least one check`);
    const names = new Set(res.selected.map(x => x.name));
    for (const name of want) assert(names.has(name), `${file} alone must select ${name} (got ${[...names].join(', ')})`);
    assert(res.selected.every(x => x.reasons.some(r => r === 'campaign-read' || r.startsWith('anchor:fx_death_'))),
      `${file} alone selects only its anchored checks`);
    assert(res.estimatedWallSec <= res.budgetSec, `${file} alone stays inside the default budget`);
    // the same through the CLI's --files path
    const lines = [];
    main(['--files', file, '--json'], ROOT, line => lines.push(line));
    const cli = new Set(JSON.parse(lines.join('\n')).selected.map(x => x.name));
    for (const name of want) assert(cli.has(name), `--files ${file} must select ${name}`);
  }
}
console.log('PASS issue 4249: leaf-only edits to fx_death_cut_types, fx_death_plan_math, fx_death_section and fx_death_peel select their checks');

// 8. Issue 4253 & Issue 4360: the same for the last three leaves split out of fx_death.gd (Wave B3 of 4239). Each
// leaf-only edit selects the checks that drive it (open bays and end caps, seals and caps, the wreck leash) and nothing
// else. Real measured wreck_contact_check (71s > 60s default) is routed via the bounded required-proof single cap
// (<= DEFAULT_REQUIRED_SINGLE_CAP_SEC, total CPU <= budgetSec * jobs, deferredRequired empty), while explicit tighter
// budgets and checks past the bounded cap stay strictly rejected and surfaced in deferredRequired.
{
  const LEAVES = {
    'godot/fx/fx_death_tears.gd': ['death_interiors_check', 'meridian_death_4103_check', 'death_cut_worker_race_3499_check'],
    'godot/fx/fx_death_caps.gd': ['death_interiors_check', 'death_authored_check', 'authored_interiors_check',
      'destruction_steps_check', 'death_cut_worker_race_3499_check'],
    'godot/fx/fx_death_leash.gd': ['wreck_contact_check', 'wreck_hex_check', 'death_cost_check'],
  };
  for (const [file, want] of Object.entries(LEAVES)) {
    assert(fs.existsSync(path.join(ROOT, file)), `${file} must exist`);
    for (const name of want) assert(sharedIndex.checkByName.has(name), `${name} must be a registered check`);
    const res = selectLocalChecks({ files: [file], index: sharedIndex });
    assert(res.selected.length > 0, `${file} alone must select at least one check`);
    const names = new Set(res.selected.map(x => x.name));
    for (const name of want) assert(names.has(name), `${file} alone must select ${name} (got ${[...names].join(', ')})`);
    assert(res.selected.every(x => x.reasons.some(r => r === 'campaign-read' || r.startsWith('anchor:fx_death_'))),
      `${file} alone selects only its anchored checks`);
    assert.equal(res.deferredRequired.length, 0, `${file} alone must not defer any required proof`);
    assert(res.estimatedCpuSec <= res.budgetSec * res.jobs, `${file} alone stays inside the parallel CPU budget`);
    const needsExtended = res.selected.some(x => x.seconds > res.budgetSec);
    if (needsExtended) {
      assert(res.estimatedWallSec <= res.requiredSingleCapSec,
        `${file} alone stays inside the bounded required single cap (${res.requiredSingleCapSec}s)`);
      assert(res.extendedProof.some(x => x.name === 'wreck_contact_check'),
        `${file} reports wreck_contact_check in extendedProof`);
      assert.match(formatSummary(res), /Extended required proof.*wreck_contact_check/);
    } else {
      assert(res.estimatedWallSec <= res.budgetSec, `${file} alone stays inside the default budget`);
      assert.equal(res.extendedProof.length, 0);
    }
    const lines = [];
    main(['--files', file, '--json'], ROOT, line => lines.push(line));
    const cli = new Set(JSON.parse(lines.join('\n')).selected.map(x => x.name));
    for (const name of want) assert(cli.has(name), `--files ${file} must select ${name}`);
  }

  // Tight explicit budget (< 60s) must NOT use the extended cap: omit > 30s anchors and surface them in deferredRequired.
  const tightLeash = selectLocalChecks({
    files: ['godot/fx/fx_death_leash.gd'],
    budgetSec: 30,
    jobs: 4,
    index: sharedIndex,
  });
  assert(tightLeash.selected.every(x => x.seconds <= 30), 'explicit --budget-sec 30 must strictly cap single checks');
  assert(tightLeash.deferredRequired.some(x => x.name === 'wreck_contact_check' && x.reason === 'budget'),
    'wreck_contact_check must be surfaced in deferredRequired under --budget-sec 30');

  // Even at default budget 60s, a required check exceeding DEFAULT_REQUIRED_SINGLE_CAP_SEC (90s) is rejected and deferred.
  const tmpOver = fs.mkdtempSync(path.join(os.tmpdir(), 'select-overcap-'));
  try {
    fs.mkdirSync(path.join(tmpOver, 'tools/ci'), { recursive: true });
    fs.mkdirSync(path.join(tmpOver, 'fx/test'), { recursive: true });
    fs.writeFileSync(path.join(tmpOver, 'tools/ci/godot_checks.txt'),
      'headless|fx/test/breach_lod_plates_perf_check.gd|-|-|fixture\n');
    fs.writeFileSync(path.join(tmpOver, 'tools/ci/godot_check_times.txt'),
      `breach_lod_plates_perf_check ${DEFAULT_REQUIRED_SINGLE_CAP_SEC + 30}\n`);
    fs.writeFileSync(path.join(tmpOver, 'fx/test/breach_lod_plates_perf_check.gd'),
      'extends SceneTree\nfunc _init(): quit(0)\n');
    const overRes = selectLocalChecks({ files: ['godot/fx/fx_breach.gd'], godotDir: tmpOver });
    assert.equal(overRes.selected.length, 0, 'check past DEFAULT_REQUIRED_SINGLE_CAP_SEC must not be admitted');
    assert(overRes.deferredRequired.some(x => x.name === 'breach_lod_plates_perf_check' && x.reason === 'budget'),
      'check past DEFAULT_REQUIRED_SINGLE_CAP_SEC must be surfaced in deferredRequired');
  } finally {
    fs.rmSync(tmpOver, { recursive: true, force: true });
  }
}
console.log('PASS issue 4253: leaf-only edits to fx_death_tears, fx_death_caps and fx_death_leash select their checks (bounded extended + deferred required proof)');
