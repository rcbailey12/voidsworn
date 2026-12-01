# Muse review: PR 2494, playtest log errors and first battle hitch (issue 2466)

Reviewed at pin 1d205158 (branch codex/issue-2466, OPEN, unmerged). Issue 2487.
Legs: Rey (blind, first), DeepSeek, Qwen (Qwen4-Max), Grok, Hydrogen (Flash seat). Rey chairs.
Reviewed against R490, R492, R493. Research and review only (R451, R468).

VERDICT: APPROVE WITH CHANGES on 1d205158.

The two fixes this PR attempts are at the source and verified: the finished-Tween replay is closed by construction in map3d.gd, and the hitch work moves real work off the main thread (sliced readbacks, worker sampling with seeded parity) instead of deferring it. What keeps this from a clean approve is that issue 2466's done-when is not met and the PR says so itself: one of its three items (the Forward+ null-material error) is unfixed with no reproduction, and one hull still breaks the 50 ms bar unexplained. The conditions below are evidence and tracking asks, not rework. If the Board would rather hold the PR until 2466's done-when is fully met, findings 1 and 2 are the ones that decide it.

## Findings, blockers first

1. BLOCKER (tracking): the Forward+ null-material error stays open with no reproduction, and the new check does not reproduce it.
godot/render/test/asset_materials_check.gd (new). PR body: "the Forward+ null-material error remains open". OBSERVED.
All five legs converge. The check verifies authored materials at load (125 GLBs, 148 cached assets, no null active material, no null-shader ShaderMaterial), which is the right net for authored gaps. The logged error is a runtime Forward+ burst (material_casts_shadows, material_is_animated, material_get_instance_shader_parameters, material_update_dependency) as the Eclipse battle with a station loaded, and a load-time scan does not exercise that path; Qwen adds that the scan exempts the six WorldLiving-painted wreck shapes, the one class whose materials are assigned at runtime. Condition: before issue 2466 closes, the error gets either a reproduction (which material, which path) and a check that fails on it, or its own follow-up issue. Do not close 2466 as "log errors fixed" while a named error has neither.

2. BLOCKER (evidence): the I15_11 overrun is named but not attributed.
godot/fx/fx_hull.gd; PR body: "one Glasswright cruiser (I15_11) still exceeded 50 ms in the 37-build hull sweep". OBSERVED (the overrun); the sweep itself was not in the pack.
All five legs converge. The distinction decides whether the fix is complete: if the sweep measures worker build time, a >50 ms I15_11 does not hitch a frame (the worker runs off the main thread; the main thread polls and yields), and the open item is miscategorised. If it measures a main-thread stretch, the slicing has a hole for that hull; Qwen's INFERRED candidate is one indivisible surface readback or the main-thread join, since slicing yields only between surfaces. Condition: state which quantity the sweep measures, with per-step timing for I15_11 (readback vs join vs wait), before 2466 closes.

3. MAJOR (reach, R490): the repo-wide tween audit the issue's trace demands is not shown.
godot/ui/campaign/map3d.gd, _new_arrival_tween: "_arrival_tween.finished.connect(_arrival_finished, CONNECT_ONE_SHOT)". OBSERVED.
Hydrogen, DeepSeek and Qwen raise it; the blind leg verified the arrival fix itself and did not inventory other tweens either. Issue 2466's trace says "grep every tween in godot/", and 8 of the 9 logged errors fired in battles while the fix lands in the campaign map. The PR's regression check reproducing the old error supports the arrival tween as the source, but the pack contains no tween inventory and no mapping of the 9 events to call sites. Condition: show the grep audit (other finished-tween replay sites fixed or proven safe) or the done-when log run (headless title, campaign, three battles, zero Tween errors).

4. MAJOR (evidence): the 19.1 ms headline is headless, and its method is not in the pack.
godot/scenes/battle/battle.gd, _sliced / _warmup: "render_warmup = not headless". OBSERVED.
Blind leg finding 3; Hydrogen and Qwen call it a blocker, DeepSeek likewise. Headless skips the sliced path unless --sliced-load is passed, skips render warm-up, and cheapens renderer readbacks, while the 156 ms symptom was measured on a real Forward+ build at quality max. The slicing design itself is sound (readbacks yielded at LOAD_GEOMETRY_SLICE_US 15000, slice budget tightened 40 to 25 ms). Condition: record the real-build first-battle stretch (or the bench and flags that produced 19.1 ms, including whether --sliced-load was passed) before the hitch half of 2466 closes.

5. MINOR: the material CI gate's reach on hosted CI is wrecks-only.
godot/tools/ci/godot_checks.txt; asset_materials_check.gd: "CI_CHECK_SKIPPED" when only the shipped wreck GLBs are present. OBSERVED.
Qwen and DeepSeek. The PR names this honestly. Hosted CI passes the row while skipping the private-asset coverage the issue asked to gate, so private-asset material regressions are ungated there. Record the gate's real reach; a private-asset runner or manifest pin would close it. Non-blocking.

6. MINOR (suggestion): neither new check asserts a frame-stretch budget.
godot/fx/test/hull_geometry_worker_check.gd; godot/main/test/background_work_1437_check.gd. OBSERVED (Qwen).
Both checks assert the fixed behaviour (tween released after finish; worker samples equal the direct build's on tri_count, sp, sn, ssec, bow and RNG state, cancel returns {}). A stretch-budget assertion in the worker check would keep a perf regression from passing CI silently. Non-blocking.

Considered and not upheld: Qwen's stale-finished race in _arrival_finished (INFERRED there). The blind leg checked the mechanism at the pin: replacement always goes through _cancel_arrival_tween (kill and null) before a new tween is stored, a killed tween's finished signal never fires, and a tween that finishes naturally nulls its own reference in that same emission, before any replacement exists. No path in the diff lets a stale finished signal null a live tween.

## Verified holds
- Tween fix at the source: _new_arrival_tween cancels, creates fresh, and nulls on finished (one-shot); _cancel_arrival_tween replaces the bare kill at all three call sites (_build, _arrive, fly_to). No error is suppressed anywhere in the diff. The regression check finishes the tween with custom_step(2.0), processes a frame, and asserts the reference is null and progress is 1.0.
- Worker sampling is exact: _sample_geometry runs the same _samples(900) and _find_bow on a scratch instance with the same bounds and seed; analyse restores the RNG state from the worker result; the check asserts worker equals direct for two seeds, including a cache-hit second build. The cancel path returns {} and the battle aborts that build.
- _sliced() is behaviour-preserving: true exactly when not headless (or --sliced-load), matching the old defer_initial_cuts value in every case except the flag that exists to exercise the path headless.
- stage_in's lazy warm proxy is safe (created on first need, cleanup null-guarded) and reuses the existing warm-up path; the lit split (battle ships lit, title ships unlit) is deliberate. _drop_staged_ship closes a staged-ship leak, and kit ships are now staged and sliced like title ships.
- R492 and R493 are not implicated: no player-visible code-drawn effects are added (the BoxMesh is a test fixture) and no weight-table values change.

Not checked:
- The checks were not run for this review; the 19.1 ms figure, the 125 GLB / 148 asset counts, the 37-build sweep and the 134-pass standing-check line are the PR body's numbers.
- The Forward+ error's original report (which material, which path) is not in the pack; finding 1 rests on the PR's own statement that it remains open.
- The runner_job_tests Windows sparse-checkout failure: no runner files are in this diff (INFERRED unrelated); its pre-existence on base bb7e8ec2 was not confirmed here.
- Whether the warm-up reuse is exactly the layered-effects step 0b / issue 1542 path named in the issue's shared-fix note; the diff reuses stage_in's existing warm-up, and no leg could verify the identity from the pack.
