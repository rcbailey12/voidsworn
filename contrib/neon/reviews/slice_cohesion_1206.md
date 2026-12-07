# Graphics Slice, Limit Removals, and Live Work: Cohesion Review (Dec 6 2026)

**Verdict: FIX FIRST**

Checked on `main` (`3326fd8a`), PR 3058 head (`01854b36`, rulings R553 to R556), the Board overlap map (`fx_graphics_overlap_map_1206.md`), the visual and performance moonshots (`neon_visual_moonshot_1206.md`, `neon_perf_moonshot_1206.md`), `quality_limits_1206.md`, issues #3061 to #3069, and the live neighbouring issues/PRs (#3055, #3038/PR 3049, #3010/PR 3015, #3020/PR 3021, #3019/PR 3045, #3047/PR 3051, #2966/PR 2969, #2964/PR 2968, #2851/PR 2881, #3018/PR 3036, #3057/PR 3060, plus overlapping open PRs 2934, 2922, 2978, and 3048).

The overall direction and single-owner split are strong, and the slice can run cleanly once the brief contradictions, hidden file-ownership seams, and merge-order traps below are patched.

---

## 1. Dropped or Missed Items

1. **Built post effects `LENSING` and `DECALS` dropped; `LUT` misdescribed as off**
   - *Issues/PRs:* #3062, PR 3058 (`R554`)
   - *Files:* `godot/render/look.gd` (`post_fx_enabled`, lines 374-379), `godot/scenes/battle/battle.gd` (`_lens_well`, lines 496, 4793), `godot/render/board.gd` (line 1379 `DECALS`), `godot/render/stage_in.gd` (line 235 `DECALS`), `contrib/opus/findings/R554.md`, `docs/RULEBOOK.md` (3.14)
   - *Gap:* `quality_limits_1206.md` item 2 listed five built-but-off effects (`DOF`, `LENSING`, `SHOCKWAVE`, `SSR`, `DECALS`) and noted `LUT` is already default-on (`value != "0"` at `look.gd:377`). R554 and #3062 carry `SHOCKWAVE`, `SSR`, `DOF`, and `LUT` (calling `LUT` "built but off"), but drop `LENSING` (Hollow Sun gravity bend on the exact slice board) and `DECALS` (scorch decals on rocks and station). Neither #3062 nor #3055 owns wiring real user settings in `godot/main/player_settings.gd` (today `post_fx_enabled` only reads `VS_BATTLE_*` env vars).
   - *Proposed fix:* Add `LENSING` and `DECALS` to #3062's on/off look sheet and GPU timing pass, update R554 and `RULEBOOK.md` 3.14 accordingly, note that `LUT` is already on by default, and specify whether #3062 flips defaults in `look.gd` or adds persisted keys in `godot/main/player_settings.gd`.

2. **Stage 7 `export7.py` still silently downsamples cruisers and destroyers to 2048**
   - *Issues/PRs:* #3069 (`R555`)
   - *Files:* `tools/recipe/export7.py` (lines 83-88, 501-504), `tools/blender/kits/shared/hardpoints.py`, `tools/recipe/check_export.py`
   - *Gap:* #3069 stops `check_export.py` from failing maps over band, but omits `tools/recipe/export7.py`. By default `export7.py:86` sets `MAPS = HP_CONTRACT.map_size(...)` (2048 for cruisers/destroyers/frigates) and line 502 runs `if max(im.size) > MAPS: resize_atlas(im, r)`, silently shrinking every 4096 stage-5 cruiser/destroyer bake back to 2048 unless `maps=4096` is passed manually.
   - *Proposed fix:* Add `tools/recipe/export7.py` to #3069 (coordinating with PR 2969 and PR 3036): stop auto-downsampling source maps above the `MAP_BANDS` floor (keep `maps=<N>` as an explicit override only), and write the band floor to `maps_target` so `check_export.py` enforces `min(wh) >= floor`.

3. **Blender-to-Godot parity only half covered (`render.py` 55 deg ortho + PC shipped-hull probe + `cam170` overlay)**
   - *Issues/PRs:* #3057 / PR 3060, #3068
   - *Files:* `tools/blender/r209/render.py` (lines 39-41, 93-98), `godot/render/test/look_extras_3057_check.gd`, `tools/blender/build_sheets/paint_sheet.py`
   - *Gap:* PR 3060 fixed `paint_sheet.py` `cam170` distance and proved material `extras` survive on two cloud fixtures, but: (a) the PC `--ships` probe on real shipped `V16_37` and `I15_11` GLBs has not run yet; (b) `tools/blender/r209/render.py:93-98` still renders the mismatched 55 deg ortho `battle` shot with old studio light; (c) #3068 omits the moonshot's Gate 2 Blender `cam170` vs Godot `c170` silhouette-length overlay (`<= 3%` bar).
   - *Proposed fix:* Run PR 3060's PC `--ships` check on installed `V16_37` and `I15_11` before closing #3057; file or fold a light follow-up to retire or sync `render.py`'s 55 deg ortho `battle` view; add the Blender `cam170` vs Godot `c170` overlay check to #3068 or #3057's PC sign-off.

4. **Removable armor plate pop-off and Perf Moonshot Bet D (destruct proxy) / Bet A (`.gdshader` + `.pck` dedup) have no build issues**
   - *Issues/PRs:* #3064, #3065, #3068, #3069, PR 3058 (`R553`, `R554`, `R556`)
   - *Files:* `godot/fx/fx_breach.gd` (`REFINE_MAX_TRIS`, `lod_bias = 128.0`), `godot/fx/fx_death.gd`, `tools/recipe/destruct_v2.py`, `godot/export_presets.cfg`
   - *Gap:* (a) #3064 intentionally scopes pre-authored armor plate pop-off to "design only" while waiting on #3065, so no execution issue tracks building it, and #3068's beat 4 still assumes the full wound beat while `V16_37`/`I15_11` will still run CPU `BREACH` + `lod_bias = 128.0`. (b) R553 removes triangle budgets explicitly on the premise that dense-hull death/wound costs move onto a capped destruct proxy (Perf Moonshot Bet D), and R556 ties lifting `REFINE_MAX_TRIS`/`MARK_CAP`/`DEBRIS_CAP` to Bet D landing. Only Bet B (#3055) has an issue; Bet D, Bet A (real `.gdshader` files for `shader_baker` + `.pck` duplicate ship PNG/JPG exclusion check), and Bet C have no filed issues.
   - *Proposed fix:* File a follow-up issue for plate pop-off (blocked on #3065) and note in #3068 that run 1 beat 4 measures current Wounds V2; file an issue for Bet D (destruct/cut proxy) so R553's performance safety net is tracked, plus a light verification issue for Bet A's `.pck` ship-image duplication and `.gdshader` export baking.

5. **Battlefield wake reactions (blast/death wake impulse + local dust motes) dropped from #3063**
   - *Issues/PRs:* #3063
   - *Files:* `godot/world/nebula_wake.gd`, `godot/fx/fx.gd`
   - *Gap:* Moonshot section 5.C.4 and beat 2 called for radial 1.5 s impulses into nearby nebula/storm gas from weapon shockwaves and capital deaths, plus a cheap instanced local dust-mote layer around moving ships outside nebulae. #3063 only mentions replacing `nebula_wake.gd`'s segment loop with a 2D texture.
   - *Proposed fix:* Add radial blast/death impulse stamps to #3063's 2D wake texture (cheap once the wake is a 2D field), and explicitly either include a restrained dust-mote layer in #3063 or log it as deferred post-slice.

6. **Opaque capital breakup smoke cut and muzzle/volley light coupling fell between #3062, #3063, and #3064**
   - *Issues/PRs:* #3062, #3063, #3064
   - *Files:* `godot/fx/fx.gd`, `godot/fx/fx_death.gd`, `godot/fx/fx_weapons.gd`
   - *Gap:* (a) Neither #3063 nor #3064 tasks trimming the oversized opaque grey-brown death smoke billboard that buries capital splits (`K521_kill_capital.jpg`, moonshot beat 6). (b) #3062 says "Big weapon flashes and deaths may light nearby ships and rocks", but #3062 is barred from editing `fx.gd`, while #3063 (owner of `fx.gd` light slots) only mentions blast shadows, not muzzle/volley light coupling onto nearby hulls and rocks. (c) Diegetic subsystem damage cues (guttering engines, jammed turrets, sparking shield caps) are unassigned.
   - *Proposed fix:* Move weapon/death world-light coupling from #3062 into #3063; add trimming/re-tuning the opaque capital death smoke card to #3064 (or #3063); explicitly mark diegetic subsystem cues as a post-slice item if deferred.

7. **#3068 proof packet omits `late_shader_count == 0`, OS RSS, and WCAG flash counter checks**
   - *Issues/PRs:* #3068, #3067
   - *Files:* `godot/bench/slice_vigil_prism.gd` (new), `godot/fx/fx.gd` (`FLASH_CAP`), `godot/fx/fx_hull.gd` (late shader watch)
   - *Gap:* Moonshot section 8 Gates 3, 4, and 6 require checking WCAG flash count `<= 3/s` in the 20-ship stress run, `late_shader_count == 0` on warm first-volley/shield-break/wound/death, and OS process RSS alongside GPU texture/buffer memory across 5 battles. #3068 lists p99/worst frame, first-use hitch, and texture/buffer memory, but omits those three checks. Also, `quality_limits_1206.md` item 7 proposed an always-on drop-lines setting for players who prefer it; #3067 keeps the full tactical view key, but omits a setting toggle.
   - *Proposed fix:* Add `late_shader_count`, WCAG flash-count reporting, and OS RSS logging to #3068's Done-when; confirm in #3067 whether the full tactical view key replaces the always-on drop-lines setting.

8. **#3069 omits `tools/recipe/density.py` and misstates how 4.11 parts density works**
   - *Issues/PRs:* #3069 (`R555`)
   - *Files:* `tools/recipe/density.py` (lines 16, 85-94), `tools/recipe/check_export.py`
   - *Gap:* #3069 asks to remove an upper-side 4.11 cap, keep a lower-side fail, and print a WARNING for a planted part more detailed than its hull. In code, 4.11 density lives in `tools/recipe/density.py` (not in #3069's file list), ALREADY only checks `ratio < 0.75` (never an upper cap), and is report-only (`flags` in JSON, never exit 1). Under R555 a more-detailed part needs no warning at all.
   - *Proposed fix:* Point #3069 at `tools/recipe/density.py`, drop the planted "WARNING for more detailed part" requirement, and clarify whether `< 0.75` stays a sheet flag or becomes a real exit-1 fail.

---

## 2. Conflicts (Code, Files, Instructions, Rules)

1. **[Instructions, blocking] All eight slice issues (#3061-#3068) have a stale `## Context` paragraph banning items 1 and 6**
   - *Issues/PRs:* #3061, #3062, #3063, #3064, #3065, #3066, #3067, #3068
   - *Files:* GitHub issue bodies #3061 to #3068 (`## Context (all slice jobs)`)
   - *Conflict:* Every slice issue body still reads: `Ryan's yes, Dec 6 2026 15:07 UTC: "2, 3, 4, 5, 7 8 are all good to go now" ... Shields (item 1) and sweeping turns (item 6) are NOT approved: do not touch fx_ship.gd shield shape or ship_view.gd turn timing.` This directly contradicts R554 (Ryan 15:08:59 UTC: "Okay cool, 1 and 6 are good to add.") and directly contradicts #3061 and #3066's own briefs.
   - *Proposed fix:* Update `## Context (all slice jobs)` across #3061 to #3068 to cite both 15:07 and 15:08:59 UTC (all 8 items approved under R554) and state the owner split ("only #3061 edits shield shape in `fx_ship.gd`; only #3066 edits turn motion in `ship_view.gd`").

2. **[Code / Ownership, blocking] Drop-lines live in `ship_view.gd` and depend on `battle.gd`, contradicting #3067's ownership boundaries**
   - *Issues/PRs:* #3067 vs #3066 vs #3055 (and PR 3015, PR 3049)
   - *Files:* `godot/render/ship_view.gd` (lines 817-945, 1257-1266), `godot/scenes/battle/battle.gd` (lines 1810, 1841, 1853, 7283-7289, 7516-7534, 8698), `godot/render/test/big_moments_check.gd` (line 194), `godot/render/test/ship_warm_2466_check.gd` (line 537), `godot/render/test/thrust_puff_check.gd` (line 100), `godot/scenes/battle/test/movement_stage2_check.gd` (lines 92, 402)
   - *Conflict:* The overlap map and #3067 assign `altitude_band.gd`, `line_style.gd`, and `board.gd` to #3067, capping #3067 at "at most one hook" in `ship_view.gd` (owned by #3066) and banning `battle.gd` edits. In actual source, **all drop-line drawing, `DROP_A`, `_drop_hover`, `_drop_sel`, `_drop_step`, and `_draw_drop` live in `ship_view.gd` (lines 817-945)**; `altitude_band.gd` only computes heights. Moreover, `ship_view.gd` has no move-planning state today: planning visibility is driven from `battle.gd` (`_plan_step`, `_plan_clear`). Changing rest visibility will also break the four existing CI tests listed above that assert `drop.visible == true` at rest.
   - *Proposed fix:* Give #3067 ownership of the drop-line block in `ship_view.gd` (lines 817-945, disjoint from #3066's glide/turn block at lines 1950-2250), allow a narrow move-planning toggle hook in `battle.gd` (landing after PR 3049, coordinated with #3055), and list the four CI tests in #3067's brief to update.

3. **[Code / Ownership, blocking] `world_living.gd` compiles `nebula_wake.gd`'s shader code, coupling #3062 and #3063**
   - *Issues/PRs:* #3062 vs #3063
   - *Files:* `godot/world/world_living.gd` (lines 22, 179, 393, 705-706, 870, 942), `godot/world/nebula_wake.gd` (lines 59-115, 334-337), `godot/world/test/nebula_wake_check.gd` (lines 79, 209-216)
   - *Conflict:* The overlap map splits `world_living.gd` (#3062) and `nebula_wake.gd` (#3063) with no dependency edge. In code, `world_living.gd:870,942` injects `WAKE.into_cards(...)` and `WAKE.into_fog(...)` directly into its shaders, and `nebula_wake.gd:337` sets `wake_d[144]` on `world_living.gd`'s materials. Swapping `wake_d[144]` to a 2D wake texture in #3063 changes the injected GLSL/uniform contract inside `world_living.gd` and breaks `world/test/nebula_wake_check.gd:209-216` (which asserts the literal string `uniform float wake_d[144];`).
   - *Proposed fix:* Keep `// WAKE_SHIFT` and `// WAKE_THIN` markers intact in #3062, sequence #3063 after #3062 on `world_living.gd`, and note `nebula_wake_check.gd` in #3063's brief.

4. **[Code / Ownership, blocking] `BattleLens` and `DOF` wiring lives in `battle.gd`, which both #3062 and #3063 are barred from touching**
   - *Issues/PRs:* #3062, #3063 vs #3055 (and PR 3015, PR 3049)
   - *Files:* `godot/scenes/battle/battle.gd` (lines 495-502, 547-548, 4766-4812, 4853-4854, 5101, 10412-10414), `godot/render/look.gd` (lines 374-413), `godot/fx/battle_lens.gd`, `godot/render/test/battle_post_fx_check.gd` (line 61)
   - *Conflict:* (a) #3062 is told to enable and tune `BattleLens` shockwaves, `SSR`, and `DOF` "behind one setting each" without touching `battle.gd`, yet `SHOCKWAVE_S` and `BattleLens.project_lens` scaling live in `battle.gd:4771-4812`, player-facing settings wire through `main.gd`/`battle.gd`, and flipping defaults in `look.gd::post_fx_enabled()` breaks `battle_post_fx_check.gd:61`. (b) #3063 is told to scale lensing by distance/load and restrict lensing to fatal hits inside `fx.gd` without touching `battle.gd`; however `BattleLens` is driven only in `battle.gd` (not `fx.gd`), and `battle.gd:5101` already triggers shockwaves only on fatal capital deaths.
   - *Proposed fix:* Have #3062 flip `post_fx_enabled` defaults in `look.gd`, update `battle_post_fx_check.gd`, and move shockwave tuning constants into `battle_lens.gd` (or allow a minimal `battle.gd` hook after PR 3049). Remove "lensing only on fatal hits" from #3063 (already true) or expose an `fx.allow_shockwave()` gate wired in #3055.

5. **[Code / Cache] #3061 shield cache fix misses `fx_shield_cache.gd` disk cache and PR 3049's `fkey` mode collision**
   - *Issues/PRs:* #3061 vs #3038 / PR 3049
   - *Files:* `godot/fx/fx_shield_cache.gd` (lines 6-17), `godot/fx/fx_ship.gd` (lines 112-120, 940-943, 1016-1042), `godot/fx/test/shield_ripple_collapse_2048_check.gd` (line 49)
   - *Conflict:* #3061 keeps the old fitted shell reachable via a dev env flag for control vs new sheets while adding clearance/smoothing parameters. However: (a) PR 3049's `_session_shield_keys` in `fx_ship.gd` indexes by `fkey` (mesh instance id + frames) WITHOUT the shield mode/flag, so switching control vs new in one session returns the wrong key; (b) `fx_shield_cache.gd` persists skins to `user://shield_skins` keyed only by `VERSION := "2"`, `box`, and `faces`, so stale fitted shells on disk will be reused unless `VERSION` bumps and shape parameters enter `key_for()`. Also, removing `glow_all` breaks `shield_ripple_collapse_2048_check.gd`.
   - *Proposed fix:* Tell #3061 to include the shield mode/shape flag in `fx_ship.gd`'s `fkey`, bump `VERSION` and pass cage parameters into `SHIELD_CACHE.key_for(...)` in `godot/fx/fx_shield_cache.gd`, and update `shield_ripple_collapse_2048_check.gd`.

6. **[Code / Ownership] #3069 removing `MOSAIC_MAX` breaks `ithar/hull.py` and collides with PR 2968**
   - *Issues/PRs:* #3069 vs #2964 / PR 2968
   - *Files:* `tools/blender/kits/ithar/stack.py` (line 481), `tools/blender/kits/ithar/hull.py` (lines 337, 1088, 1124-1127)
   - *Conflict:* #3069 lists only `kit stack.py files` (not `ithar/hull.py`), yet `tools/blender/kits/ithar/hull.py:1127` (`mosaic_gate`) reads `gw_kit('stack').MOSAIC_MAX` and aborts the build. Removing `MOSAIC_MAX` from `ithar/stack.py` causes `AttributeError`; editing `ithar/hull.py` directly overlaps PR 2968 (`+265/-17` in `ithar/hull.py` and `+89/-2` in `ithar/stack.py`).
   - *Proposed fix:* In #3069, set `MOSAIC_MAX = None` (or `1.0`) in `ithar/stack.py` and change `mosaic_gate()` in `ithar/hull.py` to report-only (never abort), and land #3069 before PR 2968's run 13 rebase.

7. **[Rules / Playbooks] Stale or contradictory rule lines remain on PR 3058 (`01854b36`) and in playbooks**
   - *Issues/PRs:* PR 3058, #3062, #3063, #3067, #3069, #2851, #2964
   - *Files (at `01854b36` unless noted):*
     - `contrib/opus/findings/R555.md`: still says `Code: ... #3062 (blast shadows)` after the overlap map moved blast shadows to `#3063`.
     - `docs/RULEBOOK.md` **10.4**: still says `Hulls stay crisp inside gas; gas dims only the stars and sky` (R82b), directly contradicting #3062 softening `opaque.y > -20.0` into thin foreground wisps over hulls.
     - `.claude/rules/ships.md` (line 105): still phrases `walls at most 0.11` and `wall_max 0.45` as hard caps instead of R555 sheet warnings.
     - `docs/playbooks/ships.md` (lines 117, 631-639, 853): still cites `MOSAIC_MAX` 0.42, failing `WALL_MAX`/`EMISSION_AREA_MAX` caps, and fixed 5.18 map sizes without R555 floors or R554's pilot exception.
     - `docs/playbooks/effects.md` (lines 25, 175): still cites `Rim and Gap` (R246) as the resting shield look, superseded by R554.
     - `docs/playbooks/deaths_and_hits.md` (line 191): still cites the old 2-light fog cap without noting R555's 1-2 shadowed blast lights.
     - `docs/ship_pipeline/build_sheets/deathless_E15/feature_table.md` (line 111): still says `within 25%` right under PR 3058's R553 edit.
     - `#2964` run 13 brief: top Board note allows Glasswright refraction (R555), while item 2 still says `R337 opaque, no transparency` with no reconciliation of how refraction works without transparency.
     - `#2851` run 22 heading: still says `fewer triangles` even though item 4 immediately says `NO budget cut (R553)`.
   - *Proposed fix:* Patch R555 (`#3063`), `RULEBOOK.md` 10.4 (allow thin foreground wisps capped low over hulls for the slice), `.claude/rules/ships.md` line 105, `docs/playbooks/ships.md`, `docs/playbooks/effects.md`, and `deathless_E15/feature_table.md` on PR 3058 before merge; clean up #2851's run 22 heading and clarify R337 vs refraction in #2964 run 13.

8. **[Overlap Map / Briefs] Unmapped file overlaps, wrong file path in #3055, and duplicated trim-baker risk in #3065**
   - *Issues/PRs:* `fx_graphics_overlap_map_1206.md`, #3055, #3062, #3065, #3069, PR 3021, PR 3058, PR 3060, PR 2934, PR 2968, PR 2969, PR 2881, PR 3036, PR 2922, PR 2978
   - *Files:*
     - `godot/world/world.gd`: edited by PR 3021 (`+2/-1`), and required by #3062 (landmark lighting needs `_planet_dir`, `well_position()`, and `sun_dir`/`reflection_sun_dir` at lines 568-570, 779, 962), yet absent from the overlap map and #3062.
     - `godot/scenes/battle/battle.gd` and `godot/fx/fx_hull.gd`: both edited by PR 3021 (`+1/-0`, `+4/-0`), omitted from those rows in the overlap map.
     - `godot/fx/fx_weapons.gd`: edited by both PR 3021 and PR 2968, absent from the overlap map.
     - `tools/blender/kits/shared/paint_stack.py`: overlap map and #3065 list PR 2881 (`2851`) as editing `paint_stack.py`, which it does not (it edits `voidsworn/stack.py`); meanwhile PR 2934 (`2924`) ALREADY adds a `bake_kit_trim()` trim-sheet baker to `paint_stack.py`, creating a risk of two parallel trim bakers if #3065 doesn't inspect it.
     - `tools/blender/kits/chorus/flank_rig.py`: PR 2968 (Glasswright!) carries a stray `-32` edit colliding directly with PR 3036 (`+89/-1`, Chorus satin).
     - `godot/main/main.gd`: #3055 `Deliver to:` cites nonexistent `godot/scenes/main.gd`.
     - `godot/tools/ci/godot_checks.txt` and `godot_check_times.txt`: touched by PR 3060, PR 3015, PR 3049, PR 3021, PR 2968, and every new slice probe.
   - *Proposed fix:* Update `fx_graphics_overlap_map_1206.md` with `world.gd`, `fx_weapons.gd`, PR 3021's `battle.gd`/`fx_hull.gd` rows, and the real `paint_stack.py` owners (pointing #3065 at PR 2934's `bake_kit_trim()`); fix `godot/main/main.gd` in #3055; require PR 2968 to strip its stray `chorus/flank_rig.py` diff before merge.

---

## 3. Order Problems

1. **PR 3058 (rulings) and #3069 (limit removals) are listed as "Anytime, no overlap" but must merge FIRST**
   - *Issues/PRs:* PR 3058, #3069 -> #2964 r13 (PR 2968), #3065, #2851 r22 (PR 2881), #3061-#3068
   - *Files:* `docs/playbooks/ships.md` (PR 3058, 2881, 2968, 3036, 2922), `deathless_E15/feature_table.md` (PR 3058, 2978), `tools/recipe/check_export.py` (#3069, PR 3036, PR 2934), `tools/recipe/export7.py` (#3069, PR 2969, PR 3036), `tools/blender/kits/shared/interior_trim.py` (#3069, PR 2969), `tools/blender/kits/{ithar,voidsworn,chorus,eclipse}/stack.py` (#3069, PR 2968, 2881, 2969, 3036, 2922, 2978)
   - *Problem:* Neither PR 3058 nor #3069 is "no overlap". Worse, if #2964 r13 runs before #3069 lands, `ithar/hull.py::mosaic_gate()`, `export7.py`'s 2048 resize, and `check_export.py`'s map-over-band fail will block or shrink the blown-glass `I15_11` bake; and #3065 cannot pass export checks without #3069's pilot mode. Meanwhile PR 3048 (Muse review #3043) is still open, holding #2964 r13, and both PR 2968 and PR 2969 are already `CONFLICTING` with `main`.
   - *Proposed fix:* Merge PR 3058 (after fixing stale lines), PR 3048 (unblocking #2964 r13), and #3069 as Step 1 before rebasing PR 2968/PR 2969 or starting #3065 and #2964 r13 bakes.

2. **PR 3049 (#3038) already carries all 10 files of PR 3015 (#3010), and #3055 omits PR 3049 from its `Base:` line**
   - *Issues/PRs:* PR 3015 -> PR 3049 -> #3055
   - *Files:* `godot/main/load_clock.gd`, `godot/main/load_clock_drive.gd`, `godot/main/main.gd`, `godot/scenes/battle/battle.gd`, `godot/fx/fx.gd`, `godot/fx/fx_death.gd`, `godot/fx/fx_ship.gd`
   - *Problem:* PR 3049 duplicates PR 3015's exact load-clock files and adds `prepare_battle_hulls`/`cut_hold` changes in `battle.gd` and `fx.gd`. Squash-merging PR 3015 will immediately conflict with PR 3049 across all 10 files. Also #3055's `Base:` line only says "after PR 3015 merges, or carry it unchanged as 3038 did", risking #3055 branching before PR 3049 and colliding on `battle.gd` and `fx.gd`.
   - *Proposed fix:* Either merge PR 3015 with a regular merge commit and merge `main` into PR 3049, or let PR 3049 supersede PR 3015; update #3055's `Base:` line to require PR 3049 first.

3. **Double-rebuild trap: #3065 (trim+mask pilot) vs #2851 r22 (`V16_37`) and #2964 r13 (`I15_11`)**
   - *Issues/PRs:* #3065 vs #2851 (PR 2881) and #2964 (PR 2968)
   - *Files:* `tools/blender/build_sheets/ships/voidsworn_S10.py`, `tools/blender/kits/voidsworn/parts.py`, `tools/blender/kits/ithar/hull.py`, `tools/blender/kits/ithar/blown_body.py` (planned in r13), `tools/blender/kits/shared/trim_mask.py` (new in #3065)
   - *Problem:* #2851 r22 is replacing `V16_37`'s flank geometry with longitudinal clinker strakes, and #2964 r13 is completely rebuilding `I15_11` as a single-manifold blown-glass gather. Authoring hand-mapped trim UVs and running PC masks/beauty bakes on the *old* installed `V16_37` and `I15_11` hulls will produce a pilot judged on rejected geometry and force a full second UV/bake pass immediately after r22 and r13 land.
   - *Proposed fix:* Split #3065 into two stages: Stage A (cloud, right after #3069) builds the trim-sheet generator (aligning with PR 2934's `bake_kit_trim()`), `trim_mask.py`, `trim_mask_material.gd`, and headless VRAM/import probes on current meshes; Stage B (PC beauty bake and Ryan's A/B review) runs after #2851 r22 and #2964 r13 land their updated `V16_37` and `I15_11` geometry.

4. **Missing slice dependency edges: #3062 -> #3063, #3066 -> #3067, and PR 3049 -> #3068**
   - *Issues/PRs:* #3062, #3063, #3066, #3067, #3068, PR 3049, PR 3021
   - *Files:* `godot/world/world_living.gd`, `godot/world/nebula_wake.gd`, `godot/render/ship_view.gd`, `godot/main/load_clock.gd`, `godot/bench/slice_vigil_prism.gd`
   - *Problem:*
     - #3062 and #3063 both affect `world_living.gd` shaders (`opaque.y` wisps vs 2D wake texture injection), so they cannot merge in arbitrary order.
     - #3066 and #3067 both edit `ship_view.gd` and touch `movement_stage2_check.gd`, so racing them creates avoidable conflicts.
     - #3068 is marked "any time", yet its brief instructs reusing PR 3015's `load_clock.gd` and PR 3049's `prep_clock` warm-up logging without editing `battle.gd` or `main.gd`, neither of which exists on `main` yet.
   - *Proposed fix:* Update merge order step 5 to: `3062 (after 3021) -> 3063 (after 3049 and 3062)`, `3066 -> 3067 (after 3021 and 3066)`, and `3068` (visual `look_bench` capture anytime, timing/5-battle memory hooks after PR 3049 and re-run after #3055 + all slice PRs).

5. **Strict serialization on `fx_hull.gd` / `scorch.gd` / `fx_death.gd` / `fx.gd` across live wound and wreck PRs**
   - *Issues/PRs:* PR 3021 -> PR 3045 -> PR 3051 -> PR 2969 (and PR 3049 + PR 2969 on `fx.gd`) -> #3061, #3063, #3064
   - *Files:* `godot/fx/fx_hull.gd` (3021, 3045, 3051, 2969, 2968), `godot/fx/layers/scorch.gd` (3045, 3051), `godot/fx/test/wounds_v2_check.gd` (3051, 2969), `godot/fx/fx.gd` (3049, 2969, 2968, 3063), `godot/fx/fx_death.gd` (3045, 3049, 2969, 3064)
   - *Problem:* PR 3051 changes `HULL_OLD_BLOCK_END` in `scorch.gd` to match its exact comment text in `fx_hull.gd`, so PR 3045 (`+46/-9` in `scorch.gd`, `+114/-1` in `fx_hull.gd`) must strictly precede PR 3051 (already noted in the map, worth locking hard). In addition, PR 2969 (`CONFLICTING`) edits `fx.gd::prepare_battle_hulls()` in the same function PR 3049 heavily rewrites (`+79/-3`), so #3063 should expect PR 2969's `fx.gd` lines too when rebasing.
   - *Proposed fix:* Keep `3021 -> 3045 -> 3051` strictly ordered; rebase PR 2969 after PR 3049 and PR 3051 land; keep #3064 strictly after `3049 + 3045 + 2969`.

---

## 4. Cohesion Note

### One-model rule (nothing faked with paint or overlay shaders)
The live fixes align well with Ryan's Dec 4 one-model rule: PR 3051 removes flat-emissive orange hash blocks from Sunward plating, PR 3045 replaces Chorus alpha-cut paper edges and striped albedo with real chipped plate thickness and stepped layered tissue geometry, PR 2969 replaces flat wreck caps with real rooms and torn frames, #3064 gives Jolt death debris the dying ship's real hull finish, #2851 r22 builds real 3D clinker strakes, and #2964 r13 builds a single continuous blown-glass gather.

Three guardrails are needed so the new slice jobs do not quietly violate it:
- **#3065 (Trim + Mask pilot):** Macro plates, strakes, ribs, recesses, and housings must stay real 3D geometry (per R553, no triangle cuts); the faction trim sheet carries only fine surface micro-structure and wear aligned to real construction seams, never painted-on panel depth.
- **#3061 (Shield cage) and #3062 (Foreground gas wisps):** Neither may paint a standing haze over real geometry. Shields must read 0% at rest, and foreground nebula/storm wisps over hulls must stay strictly capped low (around `<= 0.18` alpha) so hull silhouettes stay crisp.
- **#2964 r13 (Glasswright refraction vs R337 opaque):** Clarify the shader seam before run 13 bakes so Glasswrights neither fake depth with flat paint nor use muddy alpha transparency that breaks silhouette readability at `c170`.

### Six factions still reading differently
Material and structural identities across the six factions remain well separated (Sunward forged clinker iron, Glasswright continuous blown satin pearl and jewel cores, Chorus dry-satin fibrous chitin with zero metal, Eclipse dead-even obsidian-violet monoliths, Meridian flush composite and machined steel, Hullbreaker bolted salvage patchwork). Three shared-system checks are needed so the unified slice does not flatten them back toward recolors:
- **#3062 (Landmark lighting, real sky IBL, SSR):** Verify on all six factions (not only `V16_37` and `I15_11`) that an amber Hollow Sun grazing key and real sky reflections do not turn Eclipse bronze in shadow (keep R421's neutral warm-white reflection guard), do not add Chorus to `SSR_HULLS` (preserving #3018's dry satin), and do not blow out Glasswright satin pearl highlights.
- **#3061 (Shields):** Fix the wording slip in #3061 ("the other four"): only four factions have shields (`voidsworn`, `hegemony`, `corsair`, `ithar`), while Chorus and Eclipse stay unshielded. Ensure Sunward (heavy plate-sheet crack/snap) and Hullbreakers (stuttering patchy collapse) stay visibly distinct from Meridian (hex cells) and Glasswrights (prism cascade), not one shared tinted fade.
- **#3065 (Trim pilot) and #3066 (Sweeping turns):** If #3065 succeeds on Sunward and Glasswrights, keep trim-sheet grammar faction-native (organic pores/chitin for Chorus, drawn cane/bevels for Glasswrights, clinker iron for Sunward, flush composite for Meridian, salvage patches for Hullbreakers, seamless monolith planes for Eclipse) and preserve each faction's weight and propulsion cadence in #3066 while keeping capitals strictly level.
