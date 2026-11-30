# Ship exteriors: the post-playtest build plan

Plan only. No building starts until the playtest is done and its findings are folded into the one post-playtest plan (R465), except work that lands before the exe in the R484 window (Nov 30 2026, about 12 hours).
Written Nov 29 2026 from main 0faca2b3; facts refreshed against main ff391a0f after the Artoo and Duet reviews (section 12). Thread: "Plan the ship exteriors overhaul". Refs #1778, #1681, #1684, #1943, #1908, #1362.

Ryan's order (Nov 29 2026, project chat): Ship Exteriors V2 look (1778) first; then the Iron Mandate rebake (1681) and the
Hullbreaker relief and diet (1684) in that look; then the torpedo and fighter bodies (1943); then the sharpness and VRAM pass
for every faction (1908); then debris from the new ship parts (1362). This plan keeps that order.

Outside reviews (Neon, Muse, Astra) are pinned to this file's commit and folded in at section 9. Where a reviewer disagrees
with the plan, both views stay in the file.

## 1. Plain summary for Ryan

- **What changes on screen.** Every ship gets real metal where it should be metal, matte soot and paint where it should not,
  and small faction-matched details (vents, stencils, seams, ridges) that make an 800 m hull read big instead of like a model
  on a table. The Godot half of this (lighting, reflections, fine grain) is already on since PR 1786. This is the Blender half:
  the paint itself.
- **Why it is one job, not six.** The look lives in one paint file per faction (its "stack"). Changing a stack does nothing
  until each ship is re-painted (rebaked) with it on the PC. So the five issues are really one fleet repaint with a few extras:
  the Iron Mandate, a lighter Hullbreaker mesh, the missing torpedoes, a memory check and the debris.
- **How it runs.** One pilot ship per faction first, shown to you before/after at the battle camera and close up. You pick
  each faction's look once. Then the rest of that faction is repainted on the PC queue, faction by faction, the most-seen
  ships first.
- **Size.** About 32 ships repainted in 33 rebakes (C14s_23 is the Hullbreaker pilot and again in the 1684 diet), plus the
  debris job; the 3 torpedo bodies are held for issue 1988. Roughly 6 stack runs (one per faction), plus publish, capture
  and proof runs counted separately, 6 pilot sheets for you, and 2 to 3 review rounds per faction. Ships already being replaced by new builds
  (Chorus rebuild 1291, Navy escorts 1412 and 2094, Sunward Hearth and Bastion) are repainted only if their replacement is not
  installed when their faction rolls out (section 12, rollout by installed hull).
- **Your calls are all made** (section 8 and section 12): scale cues 1 to 6 plus alien versions, "not lego pieces";
  torpedo bodies wait for 1988; Sunward look B; the damage design with picks A, B and C.

## 2. What is true today (checked on main 0faca2b3, refreshed to ff391a0f)

| Fact | Evidence |
|---|---|
| Ship Exteriors V2 Godot side (issue 1777) is merged and on by default: lower ambient, crisp contact shadows, reflection lobes, per-faction micro-detail maps, clearcoat on Chorus, Glasswrights, Eclipse | PR 1786 and 1861 merged (2fa55ac3, 7c542ab8); R426; `godot/render/look.gd` |
| Left over from 1777: anisotropy is wired but set to 0 (the atlas tangents gave blotches; it needs a flow map from Blender); Glasswright refraction was dropped for good | contrib/opus/tools/issue1777/README.md; memory note on PR 1786 |
| Issue 1778 has never run: no build branch or delivery | the only 1778-named branch is this plan's `opus/issue-1778-plan` (PR 2328) |
| Stacks still sit in the "painted clay" middle: base `metal` 0.48 (Sunward, Directorate), 0.40 (Hullbreakers, Eclipse) | `tools/blender/kits/*/stack.py` line ~114 and 83 |
| Only Chorus and Glasswright stacks set `AUTHORED_LOOK = True`; the other four still lean on look.gd READ lifts (Navy 0.4x, Eclipse 2.2x) | `grep AUTHORED_LOOK tools/blender/kits/*/stack.py`; RULEBOOK 5.18 item 3 |
| The exporter already writes normal and ORM maps as lossless PNG | `tools/recipe/export7.py` around line 622 (`lossless = slot in ('normal', 'orm')`) |
| 19 of the 48 ships in the manifest (39 flagged installed) still carry JPG normal or ORM maps (main ff391a0f; it was 23 of 45 at 0faca2b3, and the first draft of this plan miscounted it as 18); check_export does not fail them | manifest: all 5 Hullbreaker hulls and KB1CC, H4_11, H7 to H9, O1_37, S1, S2, HF1D, V17_37, V18_51, SF3, SB4, B23_51; the 4 Eclipse hulls moved to PNG with PR 2316 |
| Map bands by ship length (4096 / 2048 / 1024) are in the exporter (PR 1724), but most hulls were exported before it | issue 1908 body and its Nov 24 note (GV2, GW4 published at 2048) |
| Hullbreaker escort glbs are 20 to 25 MB (C13s 20.0, C14s 23.6, C16s 24.8) against 4 to 12 MB for most others | manifest |
| Strike craft for every carrier faction already exist as kit models (SF3, SB4, HF1D, KB1CC, KF1, HB1, GV2, GW4, CS1BA2); 1943 items 1 to 4 are done | contrib/opus/concepts/craft_1124/sheets/status_1943_items1to4_strike_craft.png |
| 1943's remaining scope is three torpedo bodies Ryan picked Nov 24 (HT-C Directorate, CT-A Chorus, ET-A Eclipse); no hull of those factions fires a torpedo today (issue 1988, parked) | issue 1943 comments; tables.json HULLS |
| Debris hex scraps are still the generic wreck kit (`tools/blender/wreck_kit.py`), flat grey trusses; the station debris (`kits/hegemony_station/debris.py`) is the only kit-made debris | issue 1362 and its Nov 22 note |
| Since 0faca2b3: Eclipse all-violet repaint (PR 2316) and Sunward concepts (PR 1163) merged; three Eclipse variants installed (d_scythe_s, d_jackal_h, d_harvester_t); Picket H7 v2 (PR 1725) still open; Warden V14_23 is the new S9O build (PR 1910), not yet seen by Ryan in game | git log, FLEET.md |
| The game already has authored break seams on every sheet (`K.break_line`, kinking round machines, `voidsworn_destruct` v1), lance kills snapping to the nearest joint, the first crack nearest the last hit, a hit-side bite, decks and ribs on cut faces, faction death styles, strain and groans, and a replay that breaks the same way, each with its own check | deaths_and_hits.md; fx_death.gd; breakup_check, wreck_hex_check, wreck_contact_check, death_seam_check |
| The runtime cut reads the wounded mesh (`current_arrays`) and runs on worker threads, mostly under the loading cover (1.8 to 2.2 s spread over workers since issue 1232); the old 2.8 to 5.4 s figure is pre-1232 | fx_death.gd about 1650 to 1684; contrib/opus/cold_kill_1232/EVIDENCE.md |
| The rules decide "dark" (a cold hulk) for 3 in 10 battery kills, by a hash of round and target, and the campaign pays salvage and allows the Hullbreaker tow by that cause | rules.gd killCauseOf about 4462; campaign.gd about 3794 and 3843 |
| The death effect gets only the ship and a broad cause (`death(id, cause)`), not the killing weapon | battle.gd _play_death and view_cause about 4150 to 4195 |
| The export writes outside machine boxes only; rooms (magazine, reactor, crew) are built by Interior Kit V2 but not exported by kind; stage 7 writes no wreck or damage meshes | export7.py machine boxes and `not_written` |

The manifest in git can lag the PC. Wave 0 reads the PC `build\godot` once (read only) so every count above is confirmed
against what the game actually loads before any job is briefed.

## 3. Rulings this plan must keep

| Ruling | What it means here |
|---|---|
| R362 (ships.md 9) | Torpedoes, craft and debris are built from the faction part kits with the hull finish. |
| R411 (RULEBOOK 5.18, ships.md 10) | Maps by length band; calibrated AO light; Godot import LODs; `authored_look = 1` per faction at its next bake, retiring its READ lift; destroyers and up carry `hp_rcs` and `hp_board`. |
| R416 (RULEBOOK 5.4, 6.14) | Rebakes keep Interior Kit V2 insides. V2 insides take their colours from the interior role table (R420, faction_looks.json); a legacy paint keeps its old `INSIDE_TINT`; the old 1681 and 1684 comments asking for 0.55 predate R420 and are not followed (DeepSeek). |
| R426 | The 1786 Godot look and the darker Hullbreaker red are approved and stay. |
| R431, R441 | Every Glasswright is a pearl shell with one deep glass colour per leaf only in seams and openings, as on I8_37. **This overrides 1778's Glasswright line** ("smoked seafoam and amber glass, dark internal depth"), which predates it. |
| RULEBOOK 4.1, factions.md Never lists | No porthole rows (naval). Sunward never rust, never blue light. Chorus never round lit windows or glowing slits. Eclipse violet only, never orange or green. 1778's "micro-porthole rows" cannot ship as written. |
| 1517 detail floors | A rebake must pass its faction floor; a fail is fixed in the stack, never by lowering the floor. Floors must still pass every ship Ryan accepted. |
| Nov 19 cohesion rule, R333 | Fix the look in the shared stack or kit, never ship by ship. |
| R407, RULEBOOK 3.12 | No GPU capture on a PR before green checks and a passed review. |
| RULEBOOK 3.9 | Frame time judged by the scene gate (12.5 ms); triangles and memory are reported, not capped. |
| R465, R484 | Nothing here starts before the playtest and the one post-playtest plan, except what lands before the exe in the R484 window (Wave 0, the Wave 1 stacks and pilots, data and tools); half-done work waits. |

## 4. The waves

Each wave lists who does it, what it delivers, how we know it is done and what Ryan sees. Estimates are in agent runs, PC
jobs and review rounds.

### Wave 0. Groundwork (code, cloud and read-only PC jobs; no GPU)

1. **PC inventory, read only.** One small queued PC job lists every glb and map in the shared `build\godot`, with sizes and
   sha256, and diffs it against `godot/assets/ships/manifest.json`. Output: the **active-asset ledger** (Astra): one row per
   primary hull, variant, craft and fallback the game resolves (hull_table.gd, a4_props.gd), with source pin, glb and cache
   hash, map roles, format and size, and its fate (repaint, re-export, replaced, or kept on purpose). It replaces the static
   Wave 4 list and drives the lossless gate. Owner: Board queue, DeepSeek or a bat. 1 PC job, no GPU.
2. **Lossless gate (1778 item 3).** `check_export.py` fails any `.jpg` normal or ORM map; one selftest case; the manifest
   lint flags installed ships that still carry them (a report, not a block, until each is rebaked). The check reads the
   glTF's actual image roles and bytes (parts, interior and embedded maps too), not file names (that catches a renamed JPG); a lossy source
   re-encoded as PNG is caught only by also checking the stage 5 source maps, so the gate checks both; selftest with a real PNG and a renamed JPG (Astra). Owner: sonnet arm.
   1 run. Done when: selftest green and the ships still on JPG maps are listed (19 on main ff391a0f). O1_37 is kept as it is
   on purpose, so it is a named, checked exception in the gate, not a failure (Muse).
3. **Pilot sheet tool.** One comparison sheet per faction: before and after at camera 170 (true pixel size) and camera 26,
   V2 Godot look on, label with code name, revision and stage (sheet built, paint proof, installed, accepted). Reuse
   `tools/recipe/offer_sheet.py` and the look bench `--fleet-cams`; no new tool if those do it. Owner: sonnet arm. 1 run.
4. **Flow map hook (optional, from 1777).** Stage 5 writes a tangent-space flow map for Sunward and Directorate plates so
   Godot anisotropy can switch on. Only if the pilot shows the brushed highlight is worth it; otherwise it stays 0. Owner:
   decided in Wave 1.
5. **Damage language foundation (section 11.6), proved on Ryan's PC before Wave 1.** Pre-labelled, not pre-cut: stage 7
   writes segment labels, joint faces and room boxes into `voidsworn_destruct` v2; the game splits the wounded mesh by label
   at death, keeps today's cut as the fallback, and learns the killing weapon from the battle view. Code and export changes
   only here; the proof itself rides the Sunward pilot in Wave 1 (11.6), so 1778 still goes first. The shadow proxy from the
   first draft is dropped (section 12 row 6): it would lose the R426 contact shadows; interiors in a no-shadow child and wreck
   LODs or merging go to the effects work instead, then get measured.
6. **Chorus fallback colour.** `#57364c` (plum) in FACTIONS and hull_table FINISH clashes with factions.md "never red or
   magenta flesh" (Muse faction lore audit; probably only used as a fallback, unverified). Replace it with a Chorus bone or
   chitin neutral in both places (one DeepSeek fix), drawn or not (Muse).

### Wave 1. The V2 paint stacks (issue 1778)

**Who.** One Opus helper thread per two factions (stacks are Blender work, R205), cloud Blender for stack edits and quick
bakes, the PC ship_job for the pilot bake. The Board queues PC jobs.

**Per faction, in this order (Ryan, Nov 29 2026 19:42 UTC, call E, R472):** the standing R411 order
(ships.md section 10 item 3) with Sunward last: Eclipse (PR 2316 has merged, its stack is furthest along), Directorate,
Glasswrights, Hullbreakers, Chorus (stack only; its ships are rebuilt in 1291), then Sunward once the Vigil turret job is done.
The first draft's Sunward-first order replaced R411 without a call (Muse).

For each faction:
1. Rewrite the stack's material table into a two-sided PBR split: bare metal parts genuinely metallic, coated and sooty parts
   genuinely not, instead of everything near 0.4 to 0.48. Starting targets (Sunward follows Ryan's pick B and the section 10
   cloud proof: today's brightness, body iron metal about 0.55, worked iron, edges, bolts and brass about 0.90; 1778's 0.80 to
   0.92 all-over forged iron is the rejected option, kept only as a reference, Muse; Directorate satin coat 0.10 to 0.20 with bare titanium edges 0.90; Hullbreakers oily salvage
   iron with matte rust crusts; Eclipse satin violet composite 0.15 to 0.35 with dark metal bus channels, recalibrating base
   albedo before the 2.2 READ lift retires so PR 2316's brightness fix is not undone (Muse); Chorus non-metal
   with wet crevices against dry horn). Glasswrights follow R431 and R441, not 1778. These are starting points; the pilot
   picture decides.
2. Add faction scale cues inside each Never list: small stencils and hull numbers on Sunward, Directorate and Hullbreakers
   under the existing decal caps (Sunward frost markings 6 percent), sharper seam relief, Chorus pores and
   keratin ridges, Glasswright fine prism etching on the pearl shell, Eclipse hairline monolith seams. Ryan picked cues 1 to
   6 of section 8 item 1 plus the alien versions (Nov 29 2026); vents and radiator fins (cue 7) were not picked and are out.
   Lit window clusters go on Sunward and Directorate. Hullbreakers are alien and their Never list bans bright light, so they
   get dim, mismatched salvaged slits with a brightness cap in the kit, never a clean cluster (Ryan, Nov 29 2026 19:42 UTC,
   call F, R472; Muse).
   **Acceptance bar (Ryan, Nov 29 2026 14:39 UTC: "let's make sure they're well detailed and not just lego pieces").** Every
   cue is modelled or baked at the hull's own detail level (RULEBOOK 5.6, 5.16): windows have frames and recess depth, lights
   sit in housings, domes and antennas have bases, collars and fine parts, stencils follow the plate they are painted on,
   panels have bevels and seam relief. No plain boxes, cylinders or flat colour squares stuck on. Checked on every pilot at
   camera 26 (close, does it look built?) and camera 170 (does the hull read huge, with no noise or sparkle?); a cue that
   reads as a toy block at either camera is reworked in the kit before the faction rolls out.
3. Set `AUTHORED_LOOK = True` and calibrate to the one battle light rig with the V2 Godot look on. look.gd already skips the
   READ lift for authored materials, so the new hulls bypass it at once; the faction's READ row stays for every installed
   hull of that faction not yet rebaked, and is removed only when the ledger shows no unmarked consumer left, craft and
   fallback materials included (R411 item 3, rollout by installed hull).
4. Fold in standing notes: V2 insides from the R420 interior role table (no `INSIDE_TINT` 0.55 lift, DeepSeek), Interior Kit
   V2 insides unchanged, R431 kit fix unchanged.
5. Pilot ship rebake on the PC (pilots: Sunward V16_37 Vigil, Directorate H10_23, Hullbreakers C14s_23, Glasswrights I15_11,
   Eclipse D21_23, Chorus B20_11 as a stack proof only). Detail floor PASS (1517) at today's floors, never relaxed to pass.
   check_export PASS, lossless maps. The floor scores the painted blend, so the pilot is also judged on the published asset:
   camera 170 in motion and camera 26 still and cutaway, at the shipped map band and LOD (Astra). Directorate and Sunward
   pilots also carry the package's E11/S8 uniform-detail notes.
   The Vigil's missing articulated turrets (manifest shows 0 on V16_37; R411 item 4) are a small build job of their own before
   its pilot bake, not part of the paint run (Neon). Its old home, issue 1685, is closed with the gap still open: the Board
   files or reopens one before the Sunward pilot is briefed. D20_23 also has 0 turrets (1422 did not cover it); its Wave 4
   rebake adds them or they get their own job (Muse).
   Directorate and Hullbreaker pilots check the package's notes: no uniform greeble carpets (cues placed where the ship's
   machines are), Hullbreaker pastel lilac patches and smoky engines (Neon audit council, Nov 18 rank 8).
6. **Bow and scale read at camera 170.** On every pilot, the bow is obvious at camera 170 and something on the hull gives the
   eye a size (the ship detail cinematic audit rank 3: IM5's blunt bow, S8's dark ports). Fixed in the kit or stack, not by
   lighting.
7. Pilot sheet to Ryan's Pick Sheet. Ryan picks per faction. That pick is the faction's look for every later ship.

**Done when** (1778's done-when, kept): six stacks out of the 0.48 middle into distinct profiles, scale cues baked in,
lossless gate live, six-faction camera 170 and camera 26 sheets accepted by Ryan.
**Size.** About 6 to 9 Opus runs (1 to 1.5 per faction), 6 pilot PC jobs, 1 to 2 review rounds per faction.

### Wave 2. Iron Mandate and Hullbreaker diet in the new look (1681, 1684)

- **1681 H4_11 Iron Mandate.** Rebake on the accepted Directorate V2 stack, export at 4096, `authored_look = 1`, add `hp_rcs` and
  `hp_board` if missing, Interior Kit V2 insides. Fix the package's IM5 notes in the same rebake: turret albedo 0.69 (too
  pale), 14 stray interior triangles, the blunt bow at camera 170 (ship detail cinematic audit ranks 2 and 3; chair handoff
  F13). Done when: Navy detail floor at or near H10_23, before/after sheet accepted.
  1 Opus run, 1 PC job, 1 review round.
- **1684 Hullbreakers.** Find where the triangles go per part kind and cut what camera 170 cannot see (hidden insides beyond
  RULEBOOK 5.4, over-divided bevels, duplicate plates) in the shared kit; rebake C13s, C14s, C16s, C19_51 (and C15s, which
  1684 did not list but carries JPG maps) on the accepted V2 stack. Done when: escort glbs well under 20 MB with no visible
  loss, detail floor PASS, and a solo GPU frame-time run of the 1645 layout before and after. 1 to 2 Opus runs, 5 PC jobs,
  1 solo GPU run, 1 to 2 review rounds.

- **Glasswright mesh weight (Neon).** I15_11 is already 36.7 MB and I16_11 20.4 MB; the Glasswright rebakes in Wave 4 get the
  same triangle diet method as 1684 before they are exported, with sizes reported. The diet runs before the pilot bakes for
  I15_11 and C14s_23, so neither pilot is baked twice (Muse).

### Wave 3. Torpedo bodies (1943): on hold

**Held, not ready work** (Ryan's pick, section 8 item 2; Astra and DeepSeek). The three picked bodies (HT-C, CT-A, ET-A) wait
for the parked issue 1988; nothing in the fleet fires them. The picks and the kit route (`munitions.py` from the V2 kits,
512 atlas, docs/playbooks/ships.md) are kept for later. When 1988 is decided: 1 sonnet or opus arm run, a shared GPU slot for
the sheets, 1 review round. No other wave depends on it.

### Wave 4. Repaint, sharpness and VRAM pass for every faction (1778; 1908 split out)

**1908 stays re-export only (Ryan, Nov 29 2026 19:42 UTC, call D, R472).** A small separate job re-exports the 19 JPG ships'
maps as lossless PNG at their bands, with no look change, and 1908 closes on it; the Board times it. Wave 4 is 1778's repaint:
every ship not already rebaked in Waves 1 and 2 is rebaked on its faction's accepted V2 stack, then the VRAM proof.

- **One roster, keyed by installed hull and revision.** Wave 0's PC inventory and `godot/render/hull_table.gd` decide what the
  game actually loads; the list below is a starting point, not the record.
- **Repaint list (about 23 ships after the pilots and Wave 2).** Sunward V15_37, V1b_r_23, SF3, SB4 (V14_23 waits until Ryan has
  seen the S9O build in game). Directorate O2_37, O3_11, HB1, HF1D. Hullbreakers KF1, KB1CC. Glasswrights I8_37, I11_37, I14_23,
  I16_11, GV2, GW4. Eclipse D9_23, D20_23, D22_23 and the three variants d_scythe_s, d_jackal_h, d_harvester_t. Chorus CS1BA2
  only. Strike craft at 1024.
- **Repainted only if the replacement is not installed by then:** Chorus hulls (1291), H7 and H8 (1412), H9 (2094, H9E),
  V17_37 and V18_51 (Bastion and Hearth: PR 1163 delivered concepts, not builds). The game still selects all of these today.
- **Not repainted:** O1_37 (kept as it is on purpose, FLEET.md: the teaching station); legacy craft S1_51, S2_23, B23_51 if the
  inventory confirms nothing loads them (replaced by HF1D and HB1, 1373).
- **Order.** Most-seen first: the Sunward starters, then the first sector enemies (Directorate), then the rest by faction.
- **Publish.** `publish_ship.bat` with readback per ship (a ship is not "in" until `build\godot` holds its glb).
- **VRAM proof.** Paired pinned #207 scene gate runs (base, 1440p and `res_2160`) once on the first installed pilot and again
  after Wave 4: 1080p frame median, 4K GPU median against 12.5 ms, p99, and cold death and first-activation cost reported
  apart; plus a named worst mixed battle with normal LOD and repeat deaths. Peak, not just sampled, memory. Results in
  `contrib/opus/reviews/r411_rollout.md` (Astra).
- **Strike craft triangles.** The package (Codex and Astra independent backlog review) found strike craft over their triangle
  target; the craft rebakes at 1024 cut them back, with the count reported.
- **4K memory and first launch.** Fold the package's fresh 4K memory and first-launch measurement (issue 1439) into the same
  scene gate run, so the before/after table shows load time and memory at 4K too; that needs its own fresh-cache, native 4K
  first launch, since `res_2160` is scaled 3D (Astra).
- **Idle motion redo (R474).** Ryan, Nov 29 2026 22:56 UTC, on the six idle clips (board/review_1129/idle): "It's honestly hard
  to tell what I'm looking at. A couple of lights?" `fx_idle.gd` (VS_IDLE_MOTION) stays off for the playtest. Redo it on the V2
  hulls in this wave so each faction's motion reads at camera 170 (larger, hull-shaped motion, not small point lights), then
  show Ryan clips again and run the off/on fleet frame-time check before turning it on.
- **Sharpness check.** At camera 170 true pixel size, no shimmer from the 4096 maps or the Godot micro-detail layer, and the
  Blender scale cues and the Godot grain do not double up into noise at camera 26.

**Size.** About 23 PC ship jobs plus any not-yet-replaced hulls (GPU line, sized to the 5080, R293), 2 to 3 Board review
batches, the paired scene gate runs (pilot and after Wave 4) plus the native 4K first-launch sample. PC time per ship comes from one timed real export in Wave 0, not from RECIPE.md's old figures
(bake 30 to 40 min, stage 7 about 1 min).
Estimated texture memory if every capital loads at 4096: roughly 134 MB per capital (six 4096 BC7 maps with mips, about 22 MB
each), about 1.1 GB for eight capitals at once. That is textures only; meshes, wreck pieces and the cut cache add to it, so the
scene gate reports peak dedicated and shared memory in a 4K multi-kill scene, measured, not assumed.

### Wave 5. Debris from the new ship parts (1362)

Rebuild the debris-hex scraps from the V2 faction kits: torn plates, ribs and machine pieces with the V2 finish, scorch and
torn edges, R416 insides on the cut faces (Glasswright pearl glass, Chorus bone and tissue, never universal black soot), and
matched to the factions in the fight (1767's `board.gd _hulk()` list). Follow the station debris route that already works
(`kits/hegemony_station/debris.py`). Done when: c100 and c170 before/after pictures, Godot game checks green, triangle count
reported. Two scenery paths exist and both are covered: world_living.gd's painted fleet chunks (about lines 1985 and 2036 to
2043) and board.gd's generic shapes; keep 1359's placement and readability, add matching kit chips with a cheap fallback, and
never change blockers or settling (Astra). The 360 cap Muse's audit named (fx_death.gd DEBRIS_CAP) is the death debris plates, not the 1362 hex scraps; it
belongs to the effects work, not this wave (Neon). 1 to 2 Opus runs, 1 PC job, 1 review round.

## 5. What runs where

- **Cloud (Opus helper threads, sonnet arm):** stack edits, quick cloud Blender bakes for numbers, check_export and lint,
  plan updates. No PC needed.
- **PC, through the Board's queue only:** ship_job rebakes and publishes (GPU line), sheets on a shared GPU slot, one solo GPU
  frame-time run (1684) and the scene gate (1908). Lanes C to F stay code only. Nothing deletes on the PC beyond the standing
  janitor rules.
- **Reviews:** Astra, Neon, Muse (with its free-model legs) and DeepSeek on this plan and on the first PR of each kind; Neon
  plus Artoo on the rest (R469, which narrowed R467: Ryan, Nov 29 15:57 UTC). Ryan sees pictures only.

## 6. Risks and how the plan handles them

1. **High metal can read black in space.** A metal surface only shows what it reflects. With dark space around it, 0.9 metal
   iron can go darker and flatter, not richer. The pilot is judged with the 1777 reflection lobes on; if it reads black, the
   stack moves the metal down or the plates take more coat, not the Godot light.
2. **Sunward already reads darker than its concepts** (Nov 21 note on S11). Pushing "dark forged iron" further risks a black
   blob at camera 170. Pilot V16_37 is shown beside the accepted S10 Vigil concept and the current game picture (Astra, DeepSeek).
3. **Glasswright drift.** 1778's Glasswright text contradicts R431 and R441. The plan follows Ryan's newer rulings.
4. **Detail floors move.** New PBR values change measured colour contrast; floors are recalibrated only upward and must still
   pass every accepted ship.
5. **Double work with in-flight PRs.** Eclipse (2316, merged) and Picket (1725) land on today's stacks. Eclipse is rebaked once
   more in Wave 4; that is one PC job per hull and is accepted. PR 1725 (still open) changes the H7 and H8 sheets and H7's
   recipe, not the shared Navy stack; if it lands after Wave 1, H7 is rebaked on the new stack in Wave 4.
6. **Chorus timing.** The Chorus V2 stack is written in Wave 1 but only proves itself on the rebuilt Chorus ships (1291), which
   is its own post-playtest rebuild. The Chorus stack is written once: if 1291 runs, it owns `kits/chorus/` and this wave only
   hands it the V2 material split, never a second stack (DeepSeek). If 1291 is not in the post-playtest plan, the old Chorus
   hulls go into Wave 4 instead.
7. **PC time.** 33 GPU ship rebakes over 32 ships, plus the debris job, publishes, captures and proof runs. The queue runs them one faction at a time so a bad stack is caught after one pilot,
   not after the whole fleet.
8. **Godot grain plus Blender cues = noise.** Checked at camera 26 on every pilot; if both read, the Godot detail strength for
   that faction is lowered in look.gd's V2 table.

## 7. Issue and branch housekeeping (for the Board, after the playtest)

- 1778 body gets a run 2 brief from this plan (Wave 1), keeping Ryan's Nov 22 text as history, with the Glasswright and
  porthole lines corrected to R431, R441 and RULEBOOK 4.1.
- 1681 and 1684 briefs gain "on the accepted V2 stack" and "Base: opus/issue-1778" until 1778 merges.
- 1943 waits on the section 8 pick. 1908 stays re-export only (call D, R472) and closes on its own small job. 1362 keeps its body plus the V2 note.
- No new issues needed except the Wave 0 inventory and pilot sheet tool if the Board prefers them separate.

## 8. Taste calls for Ryan (with my pick)

**Decided Nov 29 2026:** item 1, Ryan took cues 1 to 6 plus the alien versions, "well detailed and not just lego pieces"
(acceptance bar in Wave 1 step 2); then, after Muse's review (call F, R472), lit window clusters on Sunward and Directorate
only, Hullbreakers get dim mismatched salvaged slits with a kit brightness cap, and cue 7 (vents) is out. Item 2, Ryan agreed: torpedo bodies wait for the 1988 decision. Item 3, Ryan asked to see
the options side by side in pictures first (cloud paint proof of the Sunward Vigil, section 10), then picked B (Nov 29 2026
8:52 AM CT: "yeah i agree with b for now"); the Wave 1 pilot in the game light confirms it.

1. **Scale cues: tiny lit windows or not?** 1778 asked for porthole rows; the rulebook bans them as naval.
   - A. No windows at all; scale comes from vents, stencils, seams and running lights.
   - B. A few small lit window clusters on human ships, grouped at the bridge and crew blocks, never a row along the side.
   - **Pick: B.** Lit windows are the strongest "this is huge" cue in space art, and clusters avoid the naval row look. Not on
     Chorus, Glasswrights or Eclipse.
   - The full cue list offered to Ryan: (1) lit window clusters, (2) running lights at bow, stern and tips in faction colour,
     (3) hull numbers and stencils, (4) bay, airlock and dock lights, (5) a smaller panel size tier between the big plates,
     (6) small working parts (sensor domes, antennas, hatches, RCS blocks), (7) vents and radiator fins (hot ships only),
     (8) shuttles or drones near capitals (new game work, parked). Alien versions: Chorus pores and scale ridges,
     Glasswright etched rings, Eclipse hairline seams.
2. **Torpedo bodies (1943): now or after 1988?**
   - A. Build the three now so they are ready.
   - B. Wait until you decide whether those factions get torpedoes (1988, parked).
   - **Pick: B.** Today nothing fires them, so you would never see them; spend the run on ships you do see.
3. **How dark and metallic should Sunward iron go?**
   - A. Follow 1778: dark raw forged iron, high metal.
   - B. Keep today's brightness, add the metal only on edges, bolts and brass, so the hull still reads at camera 170.
   - **Pick: B,** then judge on the pilot. Sunward already reads darker than its concepts.
4. **Pre-cut break pieces from Blender instead of the runtime cut?** Decided: yes, as the joint set of section 11 (Ryan approved
   the whole design, Nov 29 2026 15:11 UTC). (Wave 0 item 5, from the review package.)
   - A. Yes: every ship's break pieces are decided once in Blender, in the same rebake. (The first draft claimed deaths stop
     costing 3 to 5 s of CPU; that figure is old and mostly off the frame, section 12 row 2.)
   - B. No: keep today's runtime cut (more variety per death, slower, the white cap stays until fixed in code).
   - **Pick: A, as revised after the reviews: pre-labelled, not pre-cut (section 11.2).** Each ship goes through the PC once,
     the wounds stay on the wreck, and today's cut stays as the fallback.

## 9. Outside reviews

Pinned to this file's commit. Each reviewer gets the same brief: is the order right, is anything missing or wrong against
the rulebook and live code, what would you change. Findings are folded in below with Accept, Partly or Reject and why.

| Reviewer | Issue | Commit read | Verdict | Folded in |
|---|---|---|---|---|
| Neon (T3 on the PC, Board queue) | 2329 | 9af52847 | Revise (proof first, counts, colours) | Section 12 |
| Astra (Codex) | 2331 | 9af52847 (c50b2742); delta 839a4a81 (1236165f) | Revise before dispatch; delta: keep the trial, small fixes | Section 12.2 rows 32 to 51 |
| DeepSeek | 2343 | 9af52847 (b77c74d4); delta 839a4a81 (b720cb2f) | Order right; delta: small text fixes | Section 12.2 rows 32 to 51 |
| Muse (Rey chairs, five legs) | 2330 | 1e9b4a49 (PR 2358, a7b38011) | Go with conditions, 10 findings | Section 12.3 |
| Artoo, Claude Duet | Ryan's paste | 5e852e7d | Go with conditions | Section 12 |

### Where reviewers disagree with the plan or each other

- **Where the killing weapon comes from.** DeepSeek: add a weapon field to the rules' death event. Astra: view-only, from the
  combat record's fatal attribution, rules untouched. Plan: Astra's way (no rules or parity change, RULEBOOK 7.4).
- **The battery cold-hulk roll.** DeepSeek: remove it now. Plan: Ryan's call A, decided after the playtest.
- **Joint counts.** DeepSeek read the breach-anchor column (2 to 8). Plan: the break-line column of the same table (1 to 4),
  as the revised 11.2 already says.
- **Bites in the first proof.** Astra: yes. Neon: no. Plan: Neon's slice first, bite as the second step.
- **Cost of section 11.** Neon 30 to 50+ runs; mine 12 to 18; redone from the proof slice.

**Review package folded in (Nov 29 2026, before any review runs).** Ryan: "any reviews from astra/neon/muse should wait until
everything from that folder is included ... so we dont repeat work". The Board checked the whole Nov 28 package (Drive folder
1xIWoKLcDaBhY70Q9IiJ07itE6X0zliAM); its exterior findings are in /mnt/project-files/board/closeout_1129/package_check/
exteriors_for_2328.md. Folded in: shadow proxy and pre-cut pieces (Wave 0 item 5, section 8 item 4), Chorus fallback colour
(Wave 0 item 6), Vigil turrets, greeble carpets, Hullbreaker lilac and smoke, bow and scale anchors (Wave 1), IM5 notes
(Wave 2), strike craft triangles (Wave 4), debris cap (Wave 5). Already covered: JPG maps (the package counts 23 of 46
ships, the git manifest 23 of 45 at 0faca2b3 and 19 of 48 on main; Wave 0's PC inventory settles it), H4_11 at 2048, escort glb size, Eclipse near-black
(1422, PR 2316). Left to the Board's battle-effects jobs 2337 and 2338, which run before the playtest exe (Ryan, "1-4 now", R466): hit readability (glance tier, soot blotch,
Hullbreaker shield contrast, casemate glint, vent afterbeat) and flagship death staging (heel and cant, slag clamp, hero
flash reserve, the reactor flash at fx_death.gd:4544 whiting out 26 to 50 percent of the frame).

Astra 2331 started on lane E at 14:34 UTC on 76a52a6a before the hold and could not be stopped safely; its output is an early
read only. The real reviews run on the re-pinned commit.

Changes after the pinned commit 76a52a6a: Ryan's Nov 29 answers on section 8 and the scale cue acceptance bar. Reviewers who
read 76a52a6a saw the open questions, not the answers.

## 10. Sunward metal options (cloud paint proof, Nov 29 2026)

Ryan asked to see section 8 item 3 side by side. Vigil (sheet S10, V16_37) baked three times at 1024 in cloud Blender from
main 0faca2b3, rendered in Cycles with one fixed light (not the game rig): A today's stack; B today's albedo with worked iron
(`sworn`) at metal .90 rough .22, body iron metal .55, bare edges rough .16; C the 1778 numbers (body iron metal .86 rough .38,
recesses metal 0 rough .88, worked iron .92). Sheet: /mnt/project-files/board/ship_exteriors_1129/SUN_V16_37_metal_options_cloudproof.jpg.
Reading: B brightens the bands and rails a little; C goes duller and darker, as risk 1 predicted. The differences are small at
camera 170, so the real call is made on the Wave 1 pilot in the game light.

## 11. One damage language: builds, hits, deaths and debris (Nov 29 2026)

Ryan, Nov 29 2026 15:04 and 15:08 UTC: "are there any other ways to improve the ship's break up pieces? be ambitious" and "i
like all of those ideas ... how do we wrap that into the pre-cut versions? and how do we think about it for different death
types like lance, missile/torpedo, etc? i want it to be comprehensive and consistent across ship builds, damage effects, ship
deaths, etc." Ideas 1 to 7 of the list sent him are in scope (8, wrecks chipped apart as terrain, waits: it changes rules,
RULEBOOK 7.4). This section is the single design; the Board's battle-effects job (hit readability, flagship death staging) builds
on it rather than a second design.

**Approved.** Ryan, Nov 29 2026 15:11 UTC: "yes, i agree with all of those unified design plan. let's ensure that and the new
vfx/ship exterior work is all reviewed by astra, neon and muse + free LLMs." The Board records it in FINDINGS.

**The "battery kill lottery" is not settled by this section alone** (corrected after the Artoo and Duet reviews; the first draft
and R467 said it was). Three rolls decide how a ship ends today: the rules pick "dark" (a cold hulk) for 3 in 10 battery kills
by a hash of round and target, and the campaign pays salvage and allows the Hullbreaker tow by that cause (rules.gd
killCauseOf, campaign.gd); the effects pick a two, three or late breakup by seed (fx_death.gd _pick_breakup); PR 2326 adds a
seeded cook-off. Section 11 makes the effects side deterministic from what the player saw (weapon, hit point, wounds). Whether
a battery kill is a hulk or a breakup is a rules and salvage change (RULEBOOK 7.4: a rule change needs Ryan's own ruling): Ryan's call after the playtest (section 12, call A).

### 11.1 The idea in one line

Every ship is built once in three layers (skin, structure, contents) with labelled break joints placed by its faction's rule;
every hit, breach, death and piece of debris shows those same layers; the killing weapon only decides which joints open and
how their faces look. This extends what is on main (section 2's table lists what is already built), it does not replace it.

### 11.2 What the ship build carries (stage 7 data, so a change is a re-export, not a rebake)

1. **Three layers from the kit.** Skin (the painted plates), structure (decks, ribs, frames, bulkheads) and contents (rooms
   and machines). Interior Kit V2 already builds rooms by kind; stage 7 now exports **room boxes with their kind** (magazine,
   reactor or core, engine room, crew, hangar) beside today's outside machine boxes, so a death knows what is inside each piece.
2. **Pre-labelled, not pre-cut.** The ship stays one mesh. Stage 7 splits the triangles cleanly at the joints in Blender and
   stores each triangle's segment as a vertex attribute plus index ranges in `voidsworn_destruct` **v2**. Wounds V2 rebuilds
   the index list (fx_breach.gd), so on a wounded mesh the split reads the per-vertex label carried through the rebuild, new
   wound-edge triangles included, never the original index ranges (Astra). Nothing is stored
   twice and draws do not multiply. At death the game splits the **wounded** mesh (Wounds V2 holes included) by label: no
   geometric cut, no 6 s refresh, no lance re-cut, no wait for the cut, and the holes stay on the pieces. The hit-mark and
   cavity overlays split by the same labels, which also fixes today's loss of overlays on wrecks. The old A4 `_wreck.glb`
   route stored fixed copies (55 to 59 percent of the ship file) and was dropped for that reason; labels are metadata; the cost is the seam
   split itself (the first draft's 1.3k triangles per joint is unmeasured and the proof slice measures it, Muse) and no copy.
   v2 joints reuse the existing seam paths, so RULEBOOK 5.17 still holds: a machine never crosses a seam, the seam kinks round
   machines, and the stage 4 audit fails one that does. The v2 record is versioned and hull-local: segment ids, which joint combinations are
   legal (neither, one or both open), section and side ids, rough mass, and which segment owns each whole machine and live
   turret, so a machine never crosses a seam (Astra). Segments across a closed joint stay one body: no exposed face and no
   duplicate collision. Joint counts are the table's starting points, not fixed requirements.
   **Scars move with the pieces:** hit marks, vent lifetimes and open breach shapes are handed to the piece they sit on, a
   wound straddling a joint is split with it, and the wreck never restamps fresh scorch over them (Astra).
3. **Joints by faction rule and today's counts.** Count from the authored break-line column of the factions.md table (RULEBOOK 5.5; check_export keeps checking the
   breach-anchor column separately, DeepSeek)
   (frigate 1, destroyer 2, cruiser 2, capital 3, flagship 3 or 4 break lines), placed by each faction's "how it breaks":
   Sunward lengthwise between the casemate runs with the spire snapping whole, Directorate at bulkhead rings between modules,
   Hullbreakers at welded seams after patch plates tear, Glasswrights shed panes or rings then snap at a lens bay, Eclipse
   band by band, Chorus sacs burst then tear. At most three main pieces stays (Ryan's "break up a bit more into 3 pieces").
   Variety comes from which line opens, the bites, the wounds and the faction style; every piece stays above BREAKUP_MIN
   (0.15 of the length, fx_death.gd). The first draft's 2 to 7 joints by
   class matched the breach anchor column by mistake.
4. **Joint faces with no painting.** Drawn with the interior shader's existing triplanar mapping and the Interior Kit V2
   trims, in a hidden child object with shadows off until a joint opens (zero bare pixels on the intact ship). Torn plate
   flaps and ragged deck ends are geometry at the joint; torn, molten, corroded and frozen are one shader value set at death.
   No extra bake time; one shader warm-up per faction so the first death does not stutter. The hidden child and any piece
   not yet released stay **out of the live hull traversal** (fx_hull.gd walks every MeshInstance3D below the ship), so they
   never become a hit or wound surface and never cast the whole-ship shadow after the break; mount and turret shadows stay
   (Astra).
5. **Bites.** The hit-side bite exists today; v2 adds an authored crater mask per segment for blasts that take a chunk out.
6. **Fallback.** `voidsworn_destruct` v2 when present, today's runtime cut (`_cut`, which hull_debris.gd also calls) for everything else (hulls not yet rebaked, soon-
   replaced hulls, the campaign map's old `_wreck.glb` chunks, and any wound the label split cannot keep). check_export and
   the surface check learn v2; death_seam_check keeps its v1 fixture and gains a v2 one. The joint and room data also go in a
   committed sidecar per ship, so they do not live only in glbs on one PC.

### 11.3 What the killing hit decides (presentation only; combat results never change, RULEBOOK 7.4)

The battle view passes the killing weapon id and struck section with the death, the same way `view_cause` passes rams and
scuttles today, plus the rules' own section state (prow, mid, eng), so saves and replays decide the same way (view-only damage history would
not survive a save or replay). The rules' cause stays the outer key, so today's looks stay where they are set.
The weapon comes from the fatal entry in `battle["combat_events"]` (`weapon_id`, `is_killing_blow`, combat_records.gd), not
the per-loss record (player fleet losses only) and not a new rules field,
so rules, saves and parity do not change (Astra; DeepSeek asked for an additive rules field, not taken, section 12.2). Playback
pairs that fatal entry with the exact hull strike it names, not the last rendered hit. The struck section (the hit event's
`section` and `quad`; there is no 3D point) is used only when it is a matching hull strike; a shield hit, status tick, splash, hazard, scuttle, script or
legacy kill has none and uses the cause row alone. **Which line opens, in order:** a breach opened during the fight on a legal
nearby joint, then weapon fit, then the most damaged rules section, then a stable joint-id tie-break, so a replay always picks
the same line. Nothing overrides the three-piece limit (Ryan's call C).
One small death picker reads this table, seeded only from replay data so a replay breaks the same way, with a test per row.

| Rules cause (weapon ids) | Where it breaks | Joint face | How pieces part | Adds |
|---|---|---|---|---|
| blast (autocannon, battery, hbattery, turret, laser, scatter, shard; flak, spores, gsentry; guns) | the joint line nearest the most damaged rules section | torn | part along the shot line, slow turn, settle within R393's limits | sparks, shrapnel; flak and guns add peppered small debris |
| dark (3 in 10 battery kills by today's rules; fire burn-out; scuttle via view_cause "board") | no break: a cold hulk | none | barely moves (deaths_and_hits.md: lights and engines die, one vent of gas, no fire) | room lights die room by room |
| cut (lance, ion, pulsar; turbo and hturbo by id) | the joint line nearest the beam (today's lance snap) | Sunward, Hullbreakers and Eclipse: a hot glow about 3 s in the victim's own death colours, then dark scar; Directorate: cold blue-white edge, no warm light (its Never);  ion: lights die first, no molten metal | part slowly, little spin | flaps melted back on metal hulls only |
| flay (gauss, nlance; Eclipse `doom`, which carries the gauss trait) | bites both sides, then the nearest line | torn, exit side worse | more, smaller pieces, no single big half (today's flay row) | exit spray, thin gas jets |
| big (torp, htorp, startorp, bombs; ram via view_cause) | impact bite plus one line | torn and scorched | strongest parting push, mass-scaled, inside R393 | chain blasts walk away from the impact; magazine rooms may cook off; ram crush at the prow |
| melt (acid, spines traits; tendril, bioplasma, sporeb by today's tables) | **R398 overrides:** no tear, no strain crack, no faction break; the acid patch spreads until the hull parts | corroded, green only where the acid hit | part slowly | no fire, no smoke, no vapour; faction-coloured cook-off bursts allowed; Chorus keeps its own rupture |
| tidal (the dead star) | the line nearest the well | torn, stretched | pieces stream toward the star in a curve (today's row) | none |
| reactor room in the piece that opens (presentation overlay only, never on dark or melt deaths, there is no core-kill rule) | only lines already legal for the cause row (still at most three main pieces, R469) | torn, hottest at the reactor room | the hardest burst, inside R393 and the hex leash | the big flash, with priority inside the existing three-a-second limit and a softer fallback when it is full (not an exemption) |

**Colour rule for every row:** joint faces, glows and arcs take the victim faction's own death colours (faction_looks.json);
the weapon changes shape and timing, never paints a faction's Never colour. So no blue on Sunward or Eclipse, no ember or
molten metal on Chorus (seared tissue) or Glasswrights. Glasswright joint faces and debris are an inside, so they use the
RULEBOOK 5.4 interior: pale pearl glass with glowing amber, violet and green cores inside the area-light budget (Ryan's Nov 24
"pearl glass with glowing colour"); "colour only at the seams" (R431) is for the intact shell only (Muse), and an ion kill never
copies the Directorate's own arc death on another faction.

Small hulls (frigates, destroyers) keep today's four seeded archetypes (torch, magazine snap, rolling burnout, pop), now picked
from the cause and rooms instead of a seed where the table says so. The breach rule ties hits to deaths: a section breached
open during the fight is the first choice for the line that opens.

### 11.4 What every death adds on top (ideas 4 to 7)

- **Pieces still dying (4).** Inside lights flicker out, air vents from open rooms, cut conduits spark, then everything cools
  to dark scars. Driven by the exported room boxes, so only pieces with rooms vent. Not on melt deaths (R398: no vapour).
- **Secondary blasts from real systems (5).** A piece holding a magazine or reactor room may cook off a beat later; big and
  core kills raise the odds. **The cook-off redo lives here now** (Ryan, Nov 29 2026 17:54 UTC: "Drop since cook offs are
  being redone, just wrap it into that"). The standalone cook-off tuning is dropped; 2337 run 2 keeps only a small pose fix so
  today's blasts stay on a tilting ship. Cook-off sites come from the exported room boxes, not hit rays, one cook-off per
  tagged source, on the same staged schedule as the pre-break chain so no magazine blows twice (Astra), proved in the
  11.6 three-kill overlap.
  Every blast stays inside RULEBOOK 6.2's three big flashes a second, counted across simultaneous deaths. 2338's ricochet
  fan, macro glint, gauss exit spray and afterbeat spend the same cap and never take the hero slot (DeepSeek).
- **Faction break style (6).** Where it breaks follows the faction rule (11.2 item 3); the faction matter follows R367:
  Glasswright pearl panes with colour only at the seams (R431), no fire; Chorus flesh strands and snapping bone, no metal;
  Hullbreaker patch plates popping off along welded seams (no chains, R221); Eclipse violet bands; Sunward spire snapping with ember; Directorate
  blue-white arcs across the gap.
- **Weight (7).** Spin and push come from each piece's mass and the blast point, inside the 1236 hex leash and R393 (pieces settle about 0.5 L apart
  and stop spinning within about 5 s) and 1236 (big pieces never shrink or slide). No drift (Ryan, Nov 26; the Board records
  it as a ruling and fixes the drift wording in deaths_and_hits.md in 2339).
- **Sound.** Each joint look and cook-off gets its matching sound through the cohesive audio plan (cohesive_audio_v2.md).
- **Settle into one.** Once a wreck is cold and still, its pieces merge into one mesh (with pre-baked wreck LODs, since the
  runtime has no import LOD chain for a merged mesh), keeping interior and hull materials as separate surfaces so the
  triplanar interior never bleeds onto outer plates (Muse), so 24 wrecks cost about 24 meshes; blocking wrecks keep blocking (2333).

### 11.5 Debris (1362) from the same pieces

The debris-hex scraps are cut from the same kit joint faces and bites: torn flaps, rib and deck ends, machine fragments, in
the V2 finish with the faction's joint look. One look from hit to wreck to the old wreckage on the board.

### 11.6 Where it lands, proof first, and cost

1. **Proof on one real, already-wounded cruiser on Ryan's PC, riding the first pilot** (Eclipse D21_23, since Sunward goes
   last under call E) (RULEBOOK 0.9(a); Artoo, Duet and
   Neon all asked; keeps Ryan's 1778-first order). Neon's slice: a cruiser (V16_37 Vigil or D21_23 Zenith, so 2 break lines by the table),
   torn and molten looks only, no bites, measured. On the installed hull, a clean kill and a wounded kill: the wound stays
   open, the right interior shows, the wreck settles in its hex; causes blast, cut and big. Every legal joint combination
   (neither, one, both open), death_seam_check on the v2 payload, one old hull dying unchanged through the fallback in the same
   battle, and a three-kill overlap in normal and reduced-flash modes (Astra). Time the real PC export. A bite and an
   asymmetric or organic hull are the second step, once the slice passes, and both must pass before any fleet rollout
   carries v2 (Astra; Neon's slice leaves them out of the first step, section 12.2). No other pilot or rollout ship carries v2 until this passes.
2. **Measure as separate bets, then together.** Breakup-only, then the shadow and wreck fixes (interiors in a no-shadow child,
   wreck LODs or merge, from the effects work), then combined: cold launch, first playable battle, worst kill frame, and peak
   dedicated and shared memory in a 4K multi-kill scene with 24 wrecks. The claim is "frees worker time and removes the
   arrival-kill and no-pieces hitches", not "faster than today", until the numbers say otherwise.
3. **Wave 0 item 5 (code only, no rebake):** the weapon id through the battle view and the death picker table (Codex, 1 to 2 runs; after the playtest: 2337
   and 2338 stay on today's effects under R466 and do not wait for it), destruct v2 export with labels, joint faces and room boxes, plus check_export v2 (opus arm, 2 to 3 runs), and
   the game-side label split with the fallback (Codex, 2 to 3 runs).
4. **Waves 1 to 4** carry v2 in every rebake; it is stage 7 data, so a later joint change is a re-export per ship, not a rebake.
5. **Wave 5** grows into the death and debris pass: the table above, ideas 4 to 7, faction styles, debris from the same pieces
   (Opus and Codex, about 6 to 10 runs, 2 to 3 review rounds, clips at camera 170 and close for each cause and faction).
6. **Total added:** my estimate about 12 to 18 runs, one PC proof job and one solo GPU measurement run. Neon estimates 30 to
   50 or more runs (section 12). The proof slice is sized first and the estimate is redone from it before Wave 5 is briefed.

### 11.7 Merged with the Board's break-up list and the near-term flagship fix (2337)

The Board posted its own break-up ideas the same morning. One design, merged here:

| Board idea | How it lands |
|---|---|
| Breaks follow where damage piled up | Kept and widened: the joint picker weights each joint by the damage its sections took over the fight, breached sections first (11.3). |
| Slow heavy 2 to 3 s capital death with chain blasts down the spine | Kept for cruisers and up: before the break, blasts walk along the spine through the pieces whose contents tags say magazine or reactor, then the chosen line opens. Today's strain and chain blasts are the base (deaths_and_hits.md). It runs inside 2337's pre-break heel, cant and groan, and gets hero priority inside the flash limit, never an exemption. |
| Glowing torn edges cooling over turns | Kept (not on melt deaths, R398): joint faces cool from 2337's clamped peak (about 0.55) to charred decks within the death, then keep a faint ember on the cut for a few turns before the dark scar. Never a cream slab. |
| Escape pods | Kept as a small extra on human factions only: a few pods leave from crew sections during the pre-break, built from the faction kit (R362). Chorus, Glasswrights and Eclipse get none unless Ryan wants a faction version. |
| Big hulks as cover or salvage | Held with idea 8: it changes rules (RULEBOOK 7.4) and waits for Ryan after the playtest. |
| Momentum drift | Not taken: Ryan cut wreck drift on Nov 26. Pieces get a short mass-scaled push and spin, then settle in their hex (11.4). |

**Near-term vs this plan.** Issue 2337 (R466, Codex, before the playtest) fixes today's runtime death: pre-break heel and
groan, a clamped and charred cut face, the reactor flash size, a hero slot in the flash budget and the kill camera hold.
Section 11 keeps all of that and, after the playtest, adds labelled joints with today's cut as the fallback. Whatever 2337 lands
for the cut-face shader becomes the "torn" and "molten" masks' starting values, so the look carries over rather than
changing twice.

### 11.8 High-quality damage and explosion effects, no straight-line sparks (required, after the playtest)

Ryan, Nov 29 2026, on the PR 2346 death sheets: "I don't love the sparks, they look cheesy and we've brought that up before"
(20:51 UTC), then "Not sure about that earlier call, don't focus on that. I just want high quality effects around damage and
explosions, not random straight line sparks." (20:56 UTC). Today's death and pre-break sparks read as white streak lines
(board/review_1129/2346/moments_overview_prebreak.jpg, Directorate row). Recorded as R473.

- **The goal is Ryan's, not a shape.** Every effect around damage and explosions (hits, armour glances from 2338, pre-break and
  chain blasts, cut conduits in 11.4, debris in the blast row) is judged on one bar: does it read as a high-quality effect?
  Random straight-line sparks are out. How it gets there (sims, flipbooks, particles, glints) is a build choice, shown to Ryan.
- **Faction fit.** Effects follow the 11.3 colour rule and each faction's Never list (no fire or vapour on melt deaths, R398).
- **Proof on video.** In the 11.6 proof slice and the Wave 5 clips, at camera 170 and close, beside today's effects. Ryan
  asked to see it moving, so a still sheet is not the sign-off.
- **When.** After the playtest, with section 11. Not a fix before the playtest exe.

## 12. Artoo, Duet and Neon reviews: what is true, what is not, what changed (Nov 29 2026)

Artoo (Ryan's message, "GO WITH CONDITIONS", read 5e852e7d against main ff391a0f), Claude Duet (PR2328_PLAN_REVIEW.md, same
commits) and Neon (issue 2329, read 9af52847; full file on the PC at Downloads\voidsworn_test\neon_reviews\2329_9af52847.md,
summarised by the Board). Each claim was checked against main ff391a0f by the plan thread where marked "checked"; the rest
are taken as the reviewer's evidence. Evidence, not rulings.

| # | Claim | Who | Verdict | Evidence | Revised |
|---|---|---|---|---|---|
| 1 | Pre-cut pieces would lose the Wounds V2 holes; "at no extra cost" is wrong | Artoo, Duet | **True** (checked) | the cut reads the wounded `current_arrays` (fx_death.gd about 1650); holes are geometry and overlays | Yes: pre-labelled, wounded mesh split by label, today's cut as fallback (11.2) |
| 2 | "Faster than today" and the 2.8 to 5.4 s figure do not hold | Artoo, Duet | **True** (checked) | the cut runs on worker threads (about 1666 to 1684); the figure is pre-1232 | Yes: claim narrowed; measured as separate bets (11.6) |
| 3 | The kill lottery lives in the rules and salvage, so section 11 cannot settle it | Artoo, Duet | **True** (checked) | rules.gd killCauseOf about 4462 (3 in 10 battery kills "dark"); campaign salvage and tow | Yes: section 11 intro; Ryan's call A below |
| 4 | The effects never learn the killing weapon | Artoo, Duet | **True** (checked) | battle.gd passes `death(id, cause)`; view_cause covers only ram and scuttle | Yes: weapon id through the view (11.3, Wave 0) |
| 5 | Joint counts and one joint set for every faction contradict factions.md and RULEBOOK 5.5 | Duet, Neon | **True** (checked) | factions.md table 1, 2, 2, 3, 3 or 4 break lines; per-faction "how it breaks"; the 3-piece cap | Yes: table counts, faction placement, at most 3 main pieces (11.2 item 3) |
| 6 | The shadow proxy would lose the R426 contact shadows | Duet | **True** (inferred from look.gd and 1777's brief) | V2 tightened the key light for contact shadows; Godot shadows are per object | Yes: proxy dropped; interiors in a no-shadow child and wreck LODs go to the effects work, then measured |
| 7 | Prove on one real, already-wounded ship on the PC first; a cloud proof is not a pass | Artoo, Duet, Neon | **True** | RULEBOOK 0.9(a) | Yes: proof rides the first pilot, Eclipse D21_23 (11.6) |
| 8 | Putting the foundation in Wave 0 flips Ryan's 1778-first order | Neon | **True** | Ryan's order, Nov 29 | Yes: Wave 0 keeps only code and export work; the proof rides Wave 1's first pilot |
| 9 | Retiring the READ lift with the first pilot would hit old hulls; roll out by installed hull and revision | Artoo | **Partly true** (checked) | look.gd already skips the lift for authored materials, so new hulls bypass it; the plan's "retire in the same PR" would have broken old ones | Yes: lift stays until no unrebaked hull of that faction is installed (Wave 1 step 3); one roster by installed hull (Wave 4) |
| 10 | Hearth, Bastion and H7 to H9 are still loaded; 1163 delivered concepts, not builds | Artoo | **True** | hull_table.gd; PR 1163 | Yes: repainted if their replacement is not installed by then (Wave 4) |
| 11 | The weapon table used ids as "kinds", listed Acid Thorns twice, called nlance a needle, invented a core-kill and missed ram, tidal, burn-out and small hulls | Duet, Neon | **True** (checked against tables.json and deaths_and_hits.md) | W kinds: battery, flak, lance, torp, bio, gauss, sq; causes blast, dark, cut, flay, big, melt, tidal | Yes: table keyed by rules cause with weapon ids inside; no core-kill rule, a reactor room instead (11.3) |
| 12 | The acid row was the opposite of R398 | Artoo, Neon | **True** | R398: no tear, crack, faction break, fire, smoke or vapour | Yes: R398 overrides the melt row; no venting on melt |
| 13 | Molten, ember and blue ion arcs break Never lists; Hullbreaker chains break R221 | Neon | **True** | factions.md Never lists; R221 | Yes: colour rule (victim's death colours only), chains removed |
| 14 | Weapon push clashes with the 1236 hex leash | Neon | **True** | 1236, R393 | Yes: every push inside the hex leash and R393 |
| 15 | Damage history is view-only and breaks save and replay determinism | Neon | **True** (inferred) | rules keep section state prow, mid, eng | Yes: picker reads the rules' sections (11.3) |
| 16 | Contents tags do not exist; rooms are not exported | Duet | **True** (checked) | export7.py exports outside machine boxes only | Yes: room boxes in destruct v2 (11.2 item 1) |
| 17 | Most of 11.3 is already built: say extend, not replace | Duet | **True** | deaths_and_hits.md; breakup, wreck and seam checks | Yes: section 2 row and 11.1 |
| 18 | Joint faces do not fit the three shader paths (hull, interior_material_v2, textureless SLAG on COLOR.rg) | Neon | **Partly true** | the first draft painted joint faces in the hull maps | Yes: joint faces use the interior shader path in a hidden child (11.2 item 4); the SLAG path stays for the fallback cut. Proof slice checks it |
| 19 | BREAKUP_MIN 0.15 and glb budgets (I15_11 about 36 MB) clash with many joints | Neon | **True** (checked BREAKUP_MIN) | fx_death.gd `BREAKUP_MIN := 0.15` | Yes: table counts; Glasswright mesh diet added (Wave 2) |
| 20 | Realistic cost is 30 to 50 or more runs, not 15 to 20 | Neon | **Open** | my revised estimate is 12 to 18 for the narrower pre-labelled design | Both shown (11.6); re-estimated from the proof slice |
| 21 | R467 says "landed" in a file only on this PR, so main's memory lint fails | Artoo, Duet | **True** | the lint fails on FINDINGS R467 | Done on main (FINDINGS R467, R469) |
| 22 | R405 was mis-cited for "rules changes need Ryan" | Neon | **True** (checked) | R405 is the Godot-only rules source | Yes: now RULEBOOK 7.4 |
| 23 | Stale facts: JPG count, O1_37 "retired", H9's job, Eclipse variants missing, V14_23 too early | Duet | **True** (checked) | 19 of 48 on main; FLEET.md keeps O1_37; H9 is 2094 | Yes: section 2 and Wave 4 |
| 24 | Vigil turrets belong in their own job, not the paint run | Neon | **True** | turrets are build work, not paint | Yes: own small job before the Sunward pilot |
| 25 | The 360 debris cap is death plates, not the 1362 scraps; hull_debris.gd also calls `_cut` | Neon | **True** (checked DEBRIS_CAP) | fx_death.gd `DEBRIS_CAP := 360` | Yes: Wave 5 note moved; the fallback keeps `_cut` |
| 26 | Hero flash should get priority inside the limit with a softer fallback, not an exemption | Artoo | **True** | RULEBOOK 6.2 | Yes in 11.3 and 11.7; passed to the Board for 2337's brief |
| 27 | Test 2333 to 2338 together on final main, plus the runner and exact commit before the Windows package | Artoo | **True** (Board's lane) | overlapping files and timelines | Passed to the Board |
| 28 | The no-drift ruling is not recorded where workers read | Duet | **True** | no FINDINGS row; deaths_and_hits.md still says drift | Ruling recorded on main (FINDINGS R470); the deaths_and_hits.md drift wording is still open (2339) |
| 29 | Hullbreakers are alien, so "three human factions" is wrong | Neon | **True** (Muse checked: factions.md:159 Never "bright light"; issue 1990) | Superseded by row 52 and call F; was: wording "Sunward, Directorate and Hullbreakers"; Ryan's window-cluster pick stands for those three |
| 30 | Several of Ryan's calls were presented as settled | Neon | **Partly true** | his explicit picks are quoted in section 8; joint counts, escape pods and reactor-room cook-offs were plan defaults | Yes: open calls listed below |
| 31 | Four reviewers on every effects and exterior PR is a real cost before the playtest | Duet | **True** (a cost, not a fault) | R467 route | Ryan's call B below |

### 12.2 Astra and DeepSeek (both read 9af52847, before section 12's revisions)

Astra (issue 2331, `contrib/codex/reviews/astra_ship_exteriors_plan.md` at c50b2742) and DeepSeek (issue 2343,
`contrib/deepseek/reviews/ship_exteriors_plan.md` at b77c74d4). Many of their points were already fixed by the section 12
revision; those are marked "covered". A delta check of sections 11 and 12 is asked of both.

| # | Claim | Who | Verdict | Revised |
|---|---|---|---|---|
| 32 | `INSIDE_TINT` 0.55 is superseded by R420's role tables and caused the neon Chorus insides | DeepSeek | **True** (checked FINDINGS R420, ships.md) | Yes: section 3 row and Wave 1 step 4 |
| 33 | Risk 2 names S9; the Vigil is S10 | Both | **True** | Yes |
| 34 | 33 rebakes over 32 ships plus debris, not 32; publish, capture and proof runs count apart | Both | **True** | Yes: section 1 and risk 7 |
| 35 | Wave 3 should be an explicit hold, not ready work | Both | **True** | Yes: Wave 3 and section 1 |
| 36 | Wave 0 is called cloud only but has PC jobs | DeepSeek | **True** | Yes: heading; the GPU proof already moved to Wave 1 |
| 37 | Death event lacks weapon and hit; battery "dark" roll unnamed; weapon table wrong; joint counts wrong; READ lift; JPG count; 2316 and 1163 merged; legacy cut fallback; flash budget for 2338 | Both | **Covered** by section 12 rows 3 to 5, 9, 11, 19, 23, 25, 26 | Weapon source chosen (section 9 disagreements) |
| 38 | A versioned joint record with legal combinations and machine and turret ownership | Astra | **True** | Yes: 11.2 item 2 |
| 39 | Scars, vents and breaches must move to the pieces; the wreck restamps scorch today | Astra | **True** (reviewer's evidence, fx_death.gd) | Yes: 11.2 item 2 |
| 40 | Fatal context needs fallbacks (shield hit, no contact) and a fixed priority with a tie-break | Astra | **True** | Yes: 11.3 |
| 41 | Hidden or unreleased pieces must stay out of the hull traversal, or they become hit surfaces | Astra | **True** (reviewer's evidence, fx_hull.gd) | Yes: 11.2 item 4 |
| 42 | One active-asset ledger; the map check must read real image bytes, not names | Astra | **True** | Yes: Wave 0 items 1 and 2 |
| 43 | Paired pinned #207 receipts at pilot and after Wave 4; cold activation and native 4K first launch apart | Astra | **True** | Yes: Wave 4 |
| 44 | The detail floor scores the blend, not the shipped asset; never relax floors | Astra | **True** | Yes: Wave 1 step 5 |
| 45 | Two scenery debris paths, not one | Astra | **True** (reviewer's evidence, world_living.gd) | Yes: Wave 5 |
| 46 | The proof should cover every joint combination, the seam check, an unchanged old hull and a three-kill overlap | Astra | **True** | Yes: 11.6 item 1 |
| 47 | 1725 only touches H7 and H8 sheets; the Chorus stack belongs to 1291 | Both | **True** | Yes: risks 5 and 6 |
| 48 | 2338 should pass the real armour share through volley and standalone playback; a hit with hull damage is never a no-wound glance | Astra | **True** (Board's lane) | Passed to the Board for 2338 |
| 49 | Glasswright glbs are the biggest, not Hullbreakers | DeepSeek | **True** | Covered: Glasswright diet (Wave 2) |
| 50 | Delta checks (read 839a4a81): `doom` is flay on Eclipse; weapon from `combat_events`, struck section not a point; check_export reads the anchor column; labels must survive the Wounds V2 index rebuild; reactor overlay must not override dark or melt; READ lift waits for craft and fallbacks too; 2338 flash budget only half covered; stale branch and count lines | Astra, DeepSeek | **True** (DeepSeek's code lines cited; Astra's inferred) | Yes: sections 2, 9, 11.2, 11.3, 11.4, Wave 0, 1, 4 |
| 51 | Bite and asymmetric or organic hull should gate the fleet rollout, not follow it | Astra | **Accepted** | Yes: 11.6 item 1 |

### 12.3 Muse (read 1e9b4a49, before the Astra and DeepSeek fold-in)

Muse issue 2330, PR 2358: `contrib/muse/reviews/ship_exteriors_plan.md` and `ship_exteriors_plan_calls_for_claude.md` at
a7b38011. Rey's blind leg plus DeepSeek, Qwen, Gemini (Hydrogen for the Flash seat) and Grok. Each finding checked against
8e1a2842; several were already fixed after its pin.

| # | Claim | Verdict | Revised |
|---|---|---|---|
| 52 | Hullbreakers are not human and their Never bans bright light; no clean lit clusters | **True** (factions.md:159) | Yes: Wave 1 step 2, call F |
| 53 | Sunward step 1 still starts from the rejected 0.80 to 0.92 metal | **True** | Yes: pick B numbers from section 10 |
| 54 | The Wave 1 faction order replaced R411's Sunward-last without a call | **True** | Call E; recommended order written in |
| 55 | Widening 1908 to full rebakes was filed as housekeeping, not a call | **True** | Call D |
| 56 | Glasswright joint faces took the shell's seam-only rule; insides are 5.4 pearl with glowing cores | **True** | Yes: colour rule |
| 57 | V16_37 and D20_23 turret gaps have no live issue (1685 closed) | **True** (manifest 0 turrets) | Yes: Wave 1 step 5; Board files the issue |
| 58 | Cut-row "molten" breaks the Directorate's no-warm-light Never | **True** | Yes: cold edge for Directorate |
| 59 | Lossless gate would fail O1_37, kept on purpose | **True** | Yes: named exception |
| 60 | Eclipse could crush to black when its 2.2 lift retires | **Plausible** | Yes: recalibrate base albedo first |
| 61 | I15_11 and C14s_23 baked as pilots then again for the diet | **True** | Yes: diet before the pilot |
| 62 | 1.3k triangles per joint is unmeasured; labels are metadata | **True** | Yes: proof measures the seam cost |
| 63 | Settle-into-one needs a material seam guard and pre-baked LODs | **True** | Yes: 11.4 |
| 64 | Restate 5.17: v2 joints reuse seam paths, no machine across a seam | **True** | Yes: 11.2 item 2 |
| 65 | Chorus plum fix should be mandatory | **True** | Yes: Wave 0 item 6 |
| 66 | Unpicked cue 7 (vents) in step 2 | **True** | Yes: removed |
| 67 | 2338: Eclipse shield core stays violet-white, never amber; vent and soot faction-gated | **True** (Board's lane) | Passed to the Board |
| 68 | Already fixed after the pin: doom is flay, R469 route, DeepSeek row, Wave 3 hold, INSIDE_TINT lift gone (so Law 2 decoupling is moot), stale branch line, wound-label inheritance, reactor row and piece cap, proof as a hard gate, 1725 by revision, 1359 placement | **Covered** | rows 32 to 51 |

**Calls D, E and F (decided by Ryan, Nov 29 2026 19:42 UTC: "Plan picks okay"; recorded as R472):**

- **D. 1908: re-export only, or full rebakes?** Re-export the 19 JPG ships' maps as PNG now (a minute of PC export each, no
  look change), and let the V2 look reach them through the normal waves. **Pick: re-export only.** It closes 1908 fast and
  cheaply, and Wave 4 stays 1778's repaint, not a second scope hidden inside 1908.
- **E. Wave 1 faction order.** **Pick: the standing R411 order, Sunward last.** The pipeline is proven on other factions
  before the ships you see most, and the Vigil's missing turrets get built meanwhile. The damage proof (11.6) then rides the
  first pilot, Eclipse D21_23 (a cruiser, 2 break lines), instead of the Vigil.
- **F. Hullbreaker windows.** **Pick: dim, mismatched salvaged slits with a brightness cap enforced in the kit**, not clean
  clusters and not none. They keep a size cue without breaking "never bright light"; Sunward and Directorate keep the clusters.

### Calls for Ryan (decided Nov 29 2026 15:57 UTC: "Agree on picks")

All three picks below are Ryan's decisions now: A, the cold-hulk rule waits for the playtest, leaning to the readable overkill
rule; B, all four reviewers on this plan and on the first PR of each kind, then Neon plus Artoo on the rest (this narrows
R467's review route); C, at most three main pieces, today's break line table.

- **A. Cold hulks (the "kill lottery").** Today 3 in 10 battery kills end as a cold, dark hulk by a hidden roll, and that also
  changes salvage and the Hullbreaker tow. Options: keep it; or a readable rule after the playtest (a small last hit leaves a
  cold hulk, a big overkill blows it apart). **Pick: decide after the playtest; my lean is the readable overkill rule.**
- **B. Review load.** Four outside reviewers on every effects and exterior PR adds a round to each before the playtest. Options:
  keep all four on everything; or all four on the plan and the first PR of each kind, then Neon plus Artoo on the rest.
  **Pick: the second.**
- **C. More than three main pieces.** The plan now keeps today's table (at most three main pieces, 1 to 4 break lines by class).
  **Pick: keep it;** variety comes from which line opens, wounds, bites and faction style.

## 13. The agent approach: one agent per detail, layer or material (R485 to R487, Nov 30 2026)

Ryan, Nov 30 2026: layered effects (issue 2419) were "significantly better", and he asked for "dedicated agents for specific
details in the big exterior and effects pass". This section changes how every wave above is staffed. The order of the waves,
the picks in sections 8 and 12 and the damage design in section 11 do not change.

**The pattern.** One lead thread per job. It starts one subagent per detail family, material layer or effect layer. Each
subagent owns one part, works in the shared faction kit (never one hull; Ryan, Nov 19), and judges its part in its own close
render until it reads well. The lead then runs one combined pass at cameras 170 and 26 and keeps the whole ship cohesive.
The two-pass scale split (issue 2418: a kit-scale pass plus a close-up pass) is used only for hero ships and close-up work
(R486).

**Wave 1, the V2 paint stacks (materials).** Each faction's stack is one coupled stack.py, so it gets at most two material
agents, editing in turn, never at once: (1) the base surface (metal, roughness, coating, wear, the surface-detail floor of
ships.md section 0 rule 16 (issue 1517) and the Interior Kit V2 trims); (2) the faction cues (scale cues 1 to 6, decals, and
the glow values: colour and brightness of windows, running lights and engine glow, inside the faction's caps). Splitting the
stack in two is the Board's staffing call inside Wave 1's approved work, not a ruling of Ryan's (Muse 2442). Each agent drops any layer the
faction's Never list forbids (no metal, windows or decals where factions.md bans them). Stacks Ryan already took are not
re-split. The pilot bake and the pilot sheet stay as they are. Result so far: Sunward V16_37, Directorate H10_23 and Eclipse D21_23 were
taken (V16_37 by R487; H10_23 and D21_23 by Ryan's 14:22 UTC line in board/closeout_1129/morning_sheet_1130.md). Glasswright I15_11 was kept at today's look while the pearl shell ripple is smoothed (issue 2440).
Corsair waits on the slit paint fix (2431, PR 2432). Chorus is next on the PC.

**Waves 2 and 4, the repaint and the diet (exteriors).** Per faction kit, detail agents (issue 2437 is the Sunward pilot):
1. guns and turrets (recoil parts and hard points, sections 11.2 and 11.3);
2. engines and exhaust bells;
3. windows and running lights;
4. seams and panel lines (these also carry the break lines of section 11.2);
5. the insides shown at breaks (R209: never a hollow shell);
6. wreck pieces (Wave 5, issue 1362);
7. hull fittings and silhouette (domes, antennas, thrusters, bays, and each faction's signature shapes, cue 6).
One owner per part: detail agents own geometry (window bands, light housings, bells and glow plug shapes, using the kit's
existing glow slots); the Wave 1 material agent owns the glow values. A hull's main form (plates, keel, spine, towers) stays
with its build sheet (ships.md step D) and is not a kit agent's job. A faction gets only the families it has. Agents 4 to 6 wait for Wave 0 item 5 (the destruct v2 tool) and the 11.6 proof
slice, and for RULEBOOK 5.17 machine clearance. They share one joint map (authored joints and segment ids, agreed before
any of them starts) and run in sequence: seams, then insides, then wreck pieces; the wounded pilot of section 11.6 runs on the
combined kit before rollout (Muse 2442, Astra 2441). Most kits keep one parts.py, so detail agents take turns on it (or the lead
splits the file first); they never edit it at the same time. Each agent changes its part of the kit, so every hull of the faction picks it up at its rebake. The Hullbreaker diet (1684)
keeps its own budget agent beside the detail agents. Order: the same faction order as Wave 1 (R411 standing order, Sunward
last), except that Sunward is the detail pilot (2437, PR 2446: no visible change at camera 170, a small gain at 26, clear
gains close up). Detail agents go to the other factions only after Ryan has seen that pilot.

**Section 11, one damage language.** The damage design is split the same way. Stage 7 data (break lines, wreck pieces,
insides) comes from the detail agents above. Hits and deaths come from the effect layers in
contrib/opus/plans/layered_effects_plan.md.

**Costs, from the board's history.** The 2419 run used 6 layer agent runs plus one lead run for three effects. The 2418 split
used several times the runs of one pass for little change at camera 170. Expect per faction: up to 2 material agent runs, up
to 7 detail agent runs and one lead run per wave, plus 1 to 2 review rounds. Per wave: Wave 1 is up to 2 material runs and a
lead per faction; Waves 2 and 4 are up to 6 detail runs (agents 1 to 5 and 7) and a lead; wreck pieces (agent 6) are Wave 5.
Fleet total: about 6 factions x 10 = 60 agent runs; with the layered effects plan (about 115) the program is about 175. PC
rebakes are unchanged (about 33) because a faction rebakes once, after the last agent of its wave, never once per agent; a
detail change after a taken bake waits for that faction's next rebake. Each faction's combined look check adds a short PC
look-bench job (about 40 in all).

**What runs where (changes section 5).** Material and detail agents run in the cloud with cloud Blender and do close renders
of their part (fixed views, as in 2446; a cloud render that runs past its timeout moves to the PC queue). Those are direction
checks. The combined pass that accepts a faction (cameras 170 and 26, installed look bench), PC rebakes, pilot sheets and
frame-time checks stay on the Board's queue. Codex lanes take the code pieces (stage 7 export
fields, Godot readers) as separate jobs.

**Reviews.** Neon, Muse and Astra review this section and the layered effects plan before it is final (Ryan, Nov 30 2026 14:26
UTC). Their notes are folded in here.
- Neon (2443, at bf99afe1, request changes): folded in. At most 2 material agents per stack, Never lists filter layers,
  accepted stacks not re-split, a seventh hull fittings agent, agents 4 to 6 gated on Wave 0 item 5, no parallel edits to one
  file, and fleet totals stated.
- Muse (2442, PR 2450, at bf99afe1, request changes): checked against main c010a3e8 and folded in; one line per finding in
  layered_effects_plan.md section 6.
