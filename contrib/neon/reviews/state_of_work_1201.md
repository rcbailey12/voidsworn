# Neon State of Work Review (Dec 1 2026)

- **Seat:** Neon (Gemini 4 Neon, issue #2625, run 1)
- **Pinned `main` commit read:** `754dab62c1f42e4518c25eb69c7f2c175c32999e` (Dec 1 2026, ~21:35 UTC; after `#2357`, `#2489`, `#2446`, `#2432`, `#2447`, `#2508`, `#2517`, `#2566`, `#2598`, `#2603`, `#2608`, `#2613`, `#2615`, `#2616`)
- **Checked:** `HANDOFF.md` section 0, `backlog_path.md`, `layered_effects_plan.md`, `ship_exteriors_plan.md`, `FINDINGS.md` R484 to R515, Muse review (`contrib/muse/reviews/roadmap_phases_1to4_1201.md`), Neon roadmap review (`origin/neon/issue-2588`), Astra's Dec 1 prep PRs (`#2618`, `#2619`, `#2620`, `#2623`), every open PR (24 total, tested with `git merge-tree` against `main` and pairwise), and every open/running issue via `gh api` REST.
- **Note on Muse:** Findings Muse already proved (`#2587`) are not repeated here unless `main` moved past them (for example, R515 already solved Muse's Phase 4 playtest-gate blocker, `#2432`/`#2447` just landed, `#2543` baked the missing pilot atlases, and `#2624` is running to update the plan docs) or new evidence changes the fix.

---

## Bottom Line for Ryan

**The core plan is right, and Phase 0 is almost done.** Most of the big Phase 0 pieces (`#2357` frame spikes, `#2489` weapon weight table, `#2446` Sunward detail kit, `#2481`/`#2502`/`#2508` ship sizes, squadrons, and two-hex flagships, `#2432` Corsair slits, `#2447` smooth Glasswright shell) are already on `main`.

**What is slowing you down right now is not the direction, it is queue traffic and stale branches:**
1. Your next big GPU bake (`PR #2582` Contrast Pilots) is sitting 31 commits behind `main` and will bake the **old** lumpy Glasswright shell and broken Hullbreaker slits unless it rebases onto `754dab62` first.
2. Your weapon effects PR (`PR #2461`) has a live cross-layer bug when run together with the death/hit layers (`VS_LAYER_SPLIT=all`) and is 73 commits behind `main` on a temporary stand-in weight table.
3. One unrun PC check (`PR #2494`) is holding up the Damage Foundation (`#2503`), which in turn holds up all six factions' deaths and every single R511 final ship rebake.
4. Five open PRs have real git merge conflicts right now (two-hex ship rings `#2580` vs `#2610`, and a 3-way pile-up on the PC runner `#2482`/`#2614`/`#2617`), two PRs (`#2557`, `#2580`) have CI stopped before running tests because `auto_pr.yml` wipes their `Rules change:` line, and four illegal R499 review PRs plus seven zombie `running` issues are cluttering the board.

---

## Ranked Findings (Meaningful & Significant Only)

### 1. BLOCKER: Contrast Pilots (`PR #2582` / `#2569`) is about to bake on stale paint stacks that drop `#2432` and `#2447`
- **What happened:** `#2432` (Corsair slit glow mark, `78363af4`) and `#2447` (smooth Glasswright pearl shell, `754dab62`) just merged on `main` at 21:28 to 21:29 UTC. `PR #2582` (`99895078`) was branched 31 commits earlier and approved for its PC GPU bake at 20:15 UTC.
- **Why it matters:** GitHub shows `PR #2582` as syntactically mergeable, so nothing warns you. Look at the actual diff against `main` `754dab62`: `PR #2582` still carries the **rejected** rippled Glasswright shell (`tools/blender/kits/ithar/stack.py` `ETCH depth=0.30, groove=0.45` instead of `0.0`), drops `#2432`'s `ps_glow` mark from `tools/blender/kits/hullbreakers/stack.py` and `paint_stack.py`, and drops the stage 5 stack-cover check in `5_paint_bake.bat`. Running `contrast_pilots.bat` from `#2582` as-is wastes a 6-faction RTX 5080 bake and shows you a contrast sheet built on already-rejected Glasswright lumps and broken Hullbreaker slits.
- **Pick:** Rebase `PR #2582` onto `main` `754dab62` (preserving `#2432` and `#2447`) **before** running `contrast_pilots.bat` on the PC.

### 2. BLOCKER: Layered Weapons (`PR #2461` / `#2436`) has a live cross-layer bug under `VS_LAYER_SPLIT=all` and still runs on a dead weight stand-in
- **What happened:** `PR #2461` (`067c6d89`) is 73 commits behind `main`. Its PC run `CLIPS3` (18:23 UTC) passed with layers off and with weapon-only layers on, but **failed `hit_fragments_check` under `VS_LAYER_SPLIT=all`** (plus `#2419`'s known `shared_spark_check` failure).
- **Exact root cause:** In `PR #2461`'s `godot/fx/fx_weapons.gd`, `_throw_debris` calls `impact.gd`'s `debris()` first, then falls through to `#2419`'s `debris.gd` (`hit_debris()`). Because `impact.gd` sets `KEEP_HULL_FRAGMENTS := true` and returns `false` so vanilla hull chunks stay visible, turning on `muzzle,impact,shield` alone falls through cleanly to vanilla chunks. Turning on `all` falls through into `#2419`'s `debris.gd` instead, breaking hull-paint matching and lead-piece sizing.
- **Second gap on the same PR:** `#2489` (`godot/fx/weapon_weight.gd`) is already on `main`, yet `PR #2461` still reads `godot/fx/layers/weight_standin.gd` in `muzzle.gd`, `impact.gd`, and `shield.gd`, still leaves the old `WEIGHT_BY_ID`/`HIT_PX`/`MUZ_PX`/`LADDER_PX`/`GUN_K` ladders alive in `fx_weapons.gd`, and still hard-codes `strength = 1.0` in `shield.gd`.
- **Pick:** Do not merge `PR #2461` or branch more Step 5 weapon waves from it yet. Rebase `#2461` onto `main`, swap `weight_standin.gd` to `weapon_weight.gd`, wire real shield hit severity, and give one layer (`impact.gd` or `debris.gd`, not both) ownership of `_throw_debris` so `VS_LAYER_SPLIT=all` passes `hit_fragments_check`.

### 3. BLOCKER: Phase 1's critical path (`#2494` -> `#2503` -> `D21_23` proof -> deaths & R511 rebakes) is jammed at three seams
- **Seam A (`PR #2494`, `#2466` hitch fix):** Owns `fx_hull.gd` and `fx_ship.gd`. A fix was pushed at 21:30 UTC (`518f6f43`, checks running now) so the cold-load proof must actually sample `I15_11`. Until its single PC run (`CODEX2466_COLD_LOAD.bat`) passes and `#2494` merges, `#2503` cannot start.
- **Seam B (`#2503` Damage Foundation brief & non-Sunward rooms):** `#2503`'s issue body still tells Codex to build Stage 7 `destruct_v2` export (already on `main`) and implies top-level `version == 2`, whereas `tools/recipe/destruct_v2.py:442` writes nested `voidsworn_destruct.v2` (also flagged by Astra `#2590`). Worse, `tools/recipe/destruct_v2.py:35` (`ROOM_ROLE`) maps **Sunward room names only** (`magazine`, `core`, `ecore`, `engroom`, `crew`, `bridge`, `darkdeck`, `hangar`), so Chorus, Directorate, Eclipse, and Glasswright rooms silently export as `'other'` and miss room-driven cook-offs and venting during their one R511 rebake.
- **Seam C (Baked pilot atlases sit unwired behind `.gdignore`):** Muse (`#2587` finding 3) worried nobody authored the pilot atlases for R492. Since then, `PR #2543` (`#2533`, green, Neon MERGE) **did** bake the Mantaflow flipbooks and fractured pieces for Sunward death, Glasswright death, and heavy hit. **However**, they live under `godot/fx/atlases/pilot/` behind a `.gdignore` with **zero game code loading them**, while `PR #2498` (`#2419` Step 1b bat) is still pinned to an old pre-size-law commit (`666b40eb`).
- **Pick:** (1) Queue `CODEX2466_COLD_LOAD.bat` the moment `PR #2494` turns green and merge it; (2) update `#2503`'s brief to read nested `v2` AND add all 6 factions' `ROOM_ROLE` mappings to `destruct_v2.py`, then launch `#2503` immediately; (3) merge `PR #2543`, close stale `PR #2498`, and open one focused job to wire `#2543`'s pilot atlases into `godot/fx/layers/` and fix the `#2419` spark/layer bugs together.

### 4. HIGH: Five open PRs have real merge conflicts right now, and `auto_pr.yml` is breaking CI on saved-result PRs
Tested every open PR against `main` (`754dab62`) and pairwise with `git merge-tree`:
- **Two-hex ship ring conflict (`PR #2580` vs `PR #2610`):** Both edit the exact same function (`_two_hex_marker` in `godot/render/ship_view.gd:989-1014`). `#2580` shifts the marker origin to the two-hex midpoint; `#2610` closes the capsule seam with `LINE_STYLE.mark_closed_band(pts)`. Merging one over the other drops half the fix or shifts the ring by half a hex. In addition, `#2580` (`#2565`) accidentally alters Grax's live first-ram damage (`rules.gd:4628`, caught by Artoo) and failed CI before running any Godot tests.
- **PC runner 3-way pile-up (`PR #2482`, `PR #2614`, `PR #2617` vs merged `#2616`):** Every one of these three PRs now conflicts with `main` after K/L 12-lane support (`#2616`) merged:
  - `PR #2614` (`#2589` janitor) conflicts with `main` in `contrib/opus/tools/janitor_r505_tests.js` (and has an open Artoo finding on missing terminal receipts).
  - `PR #2617` (`#2572` runner follow-up) conflicts with `main` in `tools/pc/codex_issue.ps1` and `tools/pc/work_issue.ps1` (and has an open Artoo finding on review PRs still publishing).
  - `PR #2482` (`#2458` user-folder isolation) conflicts with `main` in `tools/pc/codex_issue.bat` and `tools/pc/runner_selftest.js`, AND conflicts pairwise with `#2617` in 3 files (and has an open Artoo finding on a playing-mode save-guard blind spot).
- **`auto_pr.yml` is wiping `Rules change:` and stopping CI (`PR #2557`, `PR #2580`):** Both PRs failed `What changed` before a single game test ran. On `PR #2557` (`#2484` Admiral Portraits, now a R515 playtest gate), the Board fixed it at `ba0ea09f`, and the very next push (`509241d1`) regenerated the PR body via `auto_pr.yml` and wiped the `Rules change:` line again! Also, `#2621` (5 Glasswright head variations for Ryan) is currently running on Lane B while `#2557` just pushed a Glasswright portrait update; refreshing 30 campaign save files twice for Glasswright portraits is wasted churn.
- **Pick:**
  - Fix `#2580` (confirm Grax ram intent + add `Rules change:` below `<!-- kept on refresh: notes and evidence below -->`), merge `#2580` first, then rebase `#2610` onto it.
  - Serialize the PC runner fixes cleanly: `#2614` -> `#2617` -> `#2482` (each fixing its Artoo finding on rebase).
  - Hold `#2557` until Ryan picks a Glasswright head from `#2621`, put `Rules change:` below the keep-marker so `auto_pr.yml` stops erasing it, and refresh campaign saves once.

### 5. HIGH: Running plan-rewrite `#2624` omits Astra's roadmap review (`PR #2618`), and 4 illegal PRs + 7 zombie `running` issues clutter the board
- **Plan-rewrite gap (`#2624`):** Launched at 21:35 UTC to fold Muse (`#2587`) and Neon (`#2588`) into `backlog_path.md`, `layered_effects_plan.md`, and `ship_exteriors_plan.md`, but **does not include Astra's own roadmap review (`PR #2618`, landed 20:59 UTC)**. Astra caught distinct blockers (such as `OPUS2460_REBAKE.bat` still sitting live on disk, nested `v2` contract wording in `#2503`, and `g2_export.bat` skipping `music_player` during `--bot-runs`). Merging `#2624` without `#2618` guarantees a second rewrite pass immediately.
- **Four illegal R499 review-record PRs still open:** `PR #2571` (130 files, conflicts with `main` on `torpclear.py`/`torpsweep.py`), `PR #2573` (8 files, conflicts with `main` on `HANDOFF.md`/`RULEBOOK.md`/`runner_common.ps1`), `PR #2574` (4 files duplicating merged `#2527`), and `PR #2585` (Muse review files for already-merged `#2508`/`#2502`). Three of these accidentally carry old implementation commits from the PRs they reviewed.
- **Seven zombie `running` issues (plus one wrong `blocked` label):**
  - **Truly stalled blockers:** `#1502` (sky banding, silent since Nov 30 03:49 UTC, **actively blocking Phase 3 R512 sky**) and `#2411` (triangle diet for Hullbreakers/Glasswrights, silent since Nov 30 14:48 UTC, needed before their R511 single rebakes).
  - **Overtaken or already delivered:** `#2408` and `#2409` (Wave 1 stacks, silent since Nov 30 while R489, `#2432`, `#2447`, and `#2569` moved past them), `#2471` (`PR #2481` already merged at `82734147`), `#2588` and `#2606` (Neon reviews already delivered as PRs `#2605` and `#2607`). And `#2251` (Neon review lane) is still labeled `blocked` despite R508 bringing Neon back.
- **Pick:** Close `#2571`, `#2573`, `#2574`, `#2585` now; tell `#2624` (or do one follow-up commit on its branch before merge) to fold in Astra's `PR #2618`; clear the stale `running` labels and un-block `#2251`; reassign or absorb `#1502` and `#2411` immediately.

### 6. HIGH: Windows teardown races (`#2609`) are failing local checks on almost every 12-lane Codex run
- **What happened:** Every recent Codex burn-window PR (`#2608`, `#2613`, `#2618`, `#2619`, `#2620`, `#2623`) hit `Runner checks: FAIL: standing checks (exit 1)` on the PC because `janitor_r505_tests` and `runner_selftest` collide on Windows temp-folder deletion (`rmdir ENOTEMPTY`, `kill EPERM`) under 12 parallel lanes (R514). Hosted CI passes on all of them, so the failures are pure noise, but they force manual log-checking on every PR.
- **Pick:** Issue `#2609` is already running to fix this. Fast-track its review and merge right behind `#2614`/`#2617` so 12-lane runs stop emitting false-red receipts.

### 7. MEDIUM-HIGH: Phase 3 R512 Sky is still parked behind Phases 1 and 2 even though its files are disjoint
- **Adding to Muse finding 7:** Muse rightly proposed putting the R512 sky first *inside* Phase 3. Look one level wider: `world_sky.gd` and `world_bake.gd` share **zero** files with Phase 1 weapon/death effects (`fx_weapons.gd`, `fx_hull.gd`, `fx/layers/`) or Phase 2 ship kits (`tools/blender/kits/`). `PR #2555` (run 3 sky companion & star sheets) is green and waiting for a quick pick from Ryan (Astra recommends `P1` spiral galaxy + `ST-B` stars), and Astra's full technical design (`PR #2620` / `#2595`) just landed today.
- **Why it matters:** If the R512 Hollow Sun sky waits until after Phase 1 and Phase 2 finish, you will judge every contrast pilot (`#2569`), every R511 faction rebake, and every effect clip against the old dark speckled sky, then change the backdrop underneath all of them.
- **Pick:** Fold stalled `#1502` (banding fix) directly into the R512 sky build, get Ryan's quick pick on `PR #2555`, and run the sky build in parallel with Phase 1/2 now (only updating `#2494`'s startup warm-up when the sky lands).

### 8. MEDIUM-HIGH: Two missing owners before R511 rebakes and the R515 Sound gate can finish cleanly
- **Missing articulated turrets:** `V16_37` (Vigil) and `D20_23` still have 0 articulated turrets in the manifest, and `#1685` was closed without filing a replacement. Under R511 ("one comprehensive rebake per faction"), if nobody adds those turret mounts to the build sheets before Sunward and Eclipse rebake, those two ships either ship turretless or break R511 with a second rebake. (Astra's `#2602` R511 recipe merge plan is running now; make sure it names an explicit owner for these before Sunward rebakes.)
- **Sound weight curve & synth deletion (now an R515 playtest gate):** `#2611` (17 Wave H re-rolls) and `#2612` (Wave I Chorus/Glasswright deaths) are already running, which is great. However, as noted in Neon's sound addendum (`PR #2605`) and ear review (`PR #2607`), no code job yet owns (a) fixing `godot/fx/weapon_weight.gd`'s band edges (Band 4 is currently empty while battleship `hbattery`/`hturbo` sit in Band 1 beside frigate `laser`), (b) wiring the final approved Wave H + Wave I takes into `sfx.gd`, and (c) deleting the 137 offline-synthesized OGGs in `godot/audio/synth/` (including `ambient_bed.ogg`, still played on turn 1). File one clean code-only wiring job for right after Wave H/I takes are picked, and adjust `weapon_weight.gd` before Step 5 waves scale every weapon from it.

---

## Answer 1: Are New Deaths for All Factions or Just Chorus, and When?

**Plain answer: All six factions get new authored deaths in Phase 1, not just Chorus.**

Every faction is getting Blender-baked / simulation-authored death layers and its own faction break style. The confusion comes from two things: (1) Chorus (`CH-DEATH-C`, R506) is getting all the attention right now because its old glowing lime balls were the ugliest bug in the Nov 30 playtest, so it goes **first** inside Step 4 (and Astra just finished its design in `PR #2623`); and (2) `layered_effects_plan.md` lists only 4 factions in Step 4 while `backlog_path.md` lists all 6, because Sunward and Glasswright are the two **pilot** factions handled earlier in Steps 1 to 3.

Here is the exact rollout for all six factions:

| Faction (Display Name) | When its new death lands | Current state at `main` `754dab62` | What it is waiting on |
|---|---|---|---|
| **Sunward Crusade** (`voidsworn`) | **First (Pilots, Steps 1 to 3)**, then upgrades to labelled break lines after `#2503` | Pilot Blender smoke/fire/debris atlases are **already baked** in green `PR #2543` (`#2533`). | Merge `#2543`, wire the pilot atlases into `godot/fx/layers/`, pass the PC timing/flash check, then flip on. |
| **The Glasswrights** (`ithar`) | **First (Pilots, Steps 1 to 3)**, then upgrades to labelled break lines after `#2503` | Front grey ring already removed (`#2444` merged). Shattered pearl pane GLBs and pilot atlases **already baked** in green `PR #2543`. | Same wiring + PC timing/flash check as Sunward. |
| **The Chorus** (`chorus`) | **Step 4, faction #1** (immediately after Damage Foundation proof) | Ryan picked `CH-DEATH-C` (R506: crimson-umber torn tissue, bone ribs, yellow-green ichor jets, no glowing balls). Full tech design just landed in `PR #2623`. | `#2494` merge -> `#2503` Damage Foundation -> `D21_23` PC proof -> Chorus Blender bakes & wiring. |
| **Eclipse** (`deathless`) | **Step 4, faction #2 to #4** (one faction per run) | Break style locked (`ship_exteriors_plan.md` 11.2/11.4: band-by-band break, violet-white fire/arcs, no ember/green). `D21_23` is also the Damage Foundation proof hull. | Same `#2503` + `D21_23` proof gate, then one lead + layer-agent run. |
| **Meridian Directorate** (`hegemony`) | **Step 4, faction #2 to #4** (one faction per run) | Break style locked (bulkhead rings between modules, cold blue-white arcs, zero warm light). | Same `#2503` + `D21_23` proof gate, then one lead + layer-agent run. |
| **Ashfall Hullbreakers** (`corsair`) | **Step 4, faction #2 to #4** (one faction per run) | Break style locked (welded-seam breaks after patch plates pop off, no chains). | Same `#2503` + `D21_23` proof gate, then one lead + layer-agent run. |

**Bottom line:** Sunward and Glasswright deaths come online first (their bakes are already done in `#2543` and just need code wiring). Chorus goes next right after the Damage Foundation proof (`#2503` + `D21_23`), followed immediately by Eclipse, Meridian Directorate, and Ashfall Hullbreakers one by one.

---

## Answer 2: How Weapon Effects (`PR #2461`, Step 5) Impact Ship Rebakes, Deaths, and the Damage Foundation: Merge or Keep Separate?

**Plain answer: Keep weapon effects separate from ship rebakes and separate from the Damage Foundation, because they barely touch the same files. Only unify the broken impact/debris seam between `#2461` and `#2419` so all layers can run together.**

Here is how the four tracks actually touch each other in the real codebase at `754dab62`:

| Track pair | Shared files / code? | Real technical dependency | Merge into one job or keep separate? |
|---|---|---|---|
| **Weapon effects (`#2461`, Step 5) vs Ship Rebakes (R511)** | **Zero.** Verified: `PR #2461` edits 0 ship kit (`tools/blender/kits/`) or recipe files. | Only two light links: (1) Step 5's `torp` wave must respect the R504 `1.12x` torpedo size cap already locked in `#2446`/`#2489` so torpedoes do not clip Sunward tubes; (2) both share the RTX 5080 queue for bakes/captures. | **KEEP SEPARATE.** Merging them would lock fast weapon VFX behind slow 6-faction Blender ship rebakes for zero gain. |
| **Weapon effects (`#2461`, Step 5) vs Damage Foundation (`#2494`, `#2503`, 11.6 proof)** | **Zero hot-file overlap.** `#2494`/`#2503` own `fx_hull.gd`, `fx_ship.gd`, `destruct_v2.py`. `#2461`/Step 5 own `fx_weapons.gd` and `fx/layers/{muzzle,body,trail,impact,shield}.gd`. | Two shared contracts only: (1) both read `weapon_weight.gd` (`#2489`) for weapon weight and hit severity (graze/solid/heavy/kill); (2) both share the battle 12.5 ms frame budget and 3-flashes/sec cap during combined GPU timing runs. | **KEEP SEPARATE.** Weapon effects do **not** need to wait for `#2503` or the `D21_23` proof. Let Step 5 weapons switch on per-family as soon as `#2461` is rebased onto `weapon_weight.gd` and passes its checks. |
| **Weapon effects (`#2461`, Step 5) vs Deaths (`#2419`, Step 4)** | **YES: one active seam (`fx_weapons.gd:_throw_debris`) plus `VS_LAYER_SPLIT` and the flash counter.** | (1) Live bug right now: `#2461`'s `impact.gd` and `#2419`'s `debris.gd` both hook `_throw_debris`, causing `hit_fragments_check` to fail when `VS_LAYER_SPLIT=all`; (2) Both spend the same 3-flashes/sec budget; (3) For Chorus, attacker weapon art belongs to Step 5 while victim tissue splash (`CH-DEATH-C`) belongs to Step 4 (cleanly split in Astra's `PR #2623`). | **KEEP BUILDS SEPARATE, FIX THE SHARED SEAM ONCE.** Fix `_throw_debris` ownership and `VS_LAYER_SPLIT=all` in one shared core pass (wiring `#2543` pilot atlases + `#2419` fixes + `#2461` seam), then run Step 4 deaths and Step 5 weapon waves side by side. |
| **Damage Foundation (`#2503`) vs Ship Rebakes (R511)** | **Shared contract (`voidsworn_destruct.v2`).** | Every ship rebaked under R511 carries Stage 7 `v2` segment labels, joint faces, and room boxes. If `destruct_v2.py` is missing non-Sunward room roles or fails the `D21_23` 11.6 proof, R511 rebakes would have to be re-exported. | **KEEP CODE SEPARATE, SEQUENCE STRICTLY.** Finish `#2503` + non-Sunward `ROOM_ROLE`s + `D21_23` proof **before** running any faction's final R511 rebake (contrast pilots `#2569` are review-only and do not wait on it). |

### What SHOULD be brought together (to save runs and prevent rework)
1. **Combine into one "Layer Core & Pilot Switch-On" pass:** Wire `PR #2543`'s baked pilot atlases + fix `#2419`'s `shared_spark_check`/layer bugs + fix `#2461`'s `impact.gd`/`debris.gd` fallthrough so `VS_LAYER_SPLIT=all` actually passes and Sunward/Glasswright pilot deaths can switch on cleanly.
2. **Keep R511's "one rebake per faction" bundle intact:** Contrast pick (`#2569`) + fit fixes (`#2460`/`#2467`) + `destruct_v2` labels (`#2503`) + per-detail kit + triangle diet (`#2411`/`#1684`) + missing turret hardpoints (`V16_37`, `D20_23`) + lossless PNG (`#1908`) all land in one final GPU rebake per faction.
3. **Fold `#1502` (sky banding) into the R512 Battle Sky PR (`#2595`):** Stop waiting on zombie `#1502`; fix banding and ship the 3-stage Hollow Sun sky in one edit to `world_sky.gd` and `world_bake.gd`.

---

## Clean Merge & Action Order for All 24 Open PRs (at `main` `754dab62`)

1. **Close right now (5 stale or illegal PRs):**
   - `PR #2571`, `PR #2573`, `PR #2574`, `PR #2585` (illegal R499 review-record PRs; 2571/2573/2574 carry stale copies of merged PRs and cause fake conflicts).
   - `PR #2498` (stale pre-R492 Step 1b bat pinned to `666b40eb`).
2. **Merge as-is or after quick review (10 clean, non-conflicting PRs):**
   - `PR #2543` (`#2533` pilot atlases, green, Neon MERGE).
   - `PR #2584` (`#2581` `look_bench` fast-fail on parse errors, green; check Artoo's baseline-cache note).
   - `PR #2555` (`#2535` r3 sky concept sheets, green -> put on Ryan's pick sheet for `P1` + `ST-B`).
   - `PR #2522` (`#2483` Bastion/Hearth sheets; keep open if Run 4 build sheets are still appending to it, otherwise merge sheets so Blender builds can start).
   - Doc/prep PRs: `PR #2618` (Astra roadmap review -> fold into `#2624`!), `PR #2619` (Phase 1-2 readiness), `PR #2620` (R512 sky tech design), `PR #2623` (Chorus `CH-DEATH-C` design), `PR #2605` (Neon roadmap review), `PR #2607` (Neon sound ear review).
3. **Critical path merges in strict order (fix conflicts/bugs first):**
   - **Damage & FX track:** `PR #2494` (run `CODEX2466_COLD_LOAD.bat` once green, merge) -> update & launch `#2503` (nested `v2` + all-faction `ROOM_ROLE`s) -> `D21_23` 11.6 proof -> Step 4 deaths (Chorus first, then Eclipse, Directorate, Hullbreakers).
   - **Weapon track (parallel):** Rebase `PR #2461` onto `main`, swap `weight_standin.gd` to `weapon_weight.gd`, fix `impact.gd`/`debris.gd` `all`-split bug and shield severity -> PC clip pass -> merge -> Step 5 weapon waves.
   - **Two-hex & Battle track:** Fix Grax ram & `Rules change:` on `PR #2580`, merge `#2580` -> rebase `PR #2610` onto it to keep both midpoint origin and closed capsule join -> merge `#2610`.
   - **Ship Contrast track:** Rebase `PR #2582` onto `main` `754dab62` (to pick up `#2432` and `#2447`) -> run `contrast_pilots.bat` on RTX 5080 -> Ryan's 6-faction contrast picks.
   - **Portraits track (R515 gate):** Wait for Ryan's Glasswright pick from running `#2621`, put `Rules change:` below the `auto_pr.yml` keep-marker on `PR #2557`, refresh campaign saves once, merge.
   - **PC Runner track (serialize strictly):** Merge `#2609` (teardown races, running now) -> rebase & fix `PR #2614` (janitor) -> rebase & fix `PR #2617` (runner follow-up) -> rebase & fix `PR #2482` (user-folder isolation).
4. **Board label hygiene (stop stalled/duplicate work):**
   - Remove stale `running` labels from `#2471`, `#2588`, `#2606`, `#2408`, `#2409`; remove stale `blocked` from `#2251`; reassign or absorb stalled `#1502` (into R512 sky) and `#2411` (into R511 pre-rebake diet prep).
