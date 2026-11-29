# Ship exteriors: the post-playtest build plan

Plan only. No building starts until the playtest is done and its findings are folded into the one post-playtest plan (R465).
Written Nov 29 2026 from main 0faca2b3. Thread: "Plan the ship exteriors overhaul". Refs #1778, #1681, #1684, #1943, #1908, #1362.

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
- **Size.** About 32 ship repaints plus 3 torpedo bodies and the debris set. Roughly 6 stack runs (one per faction),
  32 PC ship jobs, 6 pilot sheets for you, and 2 to 3 review rounds per faction. Ships already being replaced by new builds
  (Chorus rebuild 1291, Navy escorts 1412, Sunward Hearth and Bastion) are not repainted; their new builds use the new stacks.
- **Taste calls only you can make** (section 8): (1) scale cues: small lit window clusters or none, since the rulebook bans
  porthole rows; (2) whether to build the three new torpedo bodies now, when no Directorate, Chorus or Eclipse ship fires a
  torpedo yet (that is the parked issue 1988); (3) how far to push metal on the Sunward iron, which already reads darker than
  its concepts. My picks are in section 8.

## 2. What is true today (checked on main 0faca2b3)

| Fact | Evidence |
|---|---|
| Ship Exteriors V2 Godot side (issue 1777) is merged and on by default: lower ambient, crisp contact shadows, reflection lobes, per-faction micro-detail maps, clearcoat on Chorus, Glasswrights, Eclipse | PR 1786 and 1861 merged (2fa55ac3, 7c542ab8); R426; `godot/render/look.gd` |
| Left over from 1777: anisotropy is wired but set to 0 (the atlas tangents gave blotches; it needs a flow map from Blender); Glasswright refraction was dropped for good | contrib/opus/tools/issue1777/README.md; memory note on PR 1786 |
| Issue 1778 has never run: no branch, no PR | `git ls-remote` shows no `*1778*` branch |
| Stacks still sit in the "painted clay" middle: base `metal` 0.48 (Sunward, Directorate), 0.40 (Hullbreakers, Eclipse) | `tools/blender/kits/*/stack.py` line ~114 and 83 |
| Only Chorus and Glasswright stacks set `AUTHORED_LOOK = True`; the other four still lean on look.gd READ lifts (Navy 0.4x, Eclipse 2.2x) | `grep AUTHORED_LOOK tools/blender/kits/*/stack.py`; RULEBOOK 5.18 item 3 |
| The exporter already writes normal and ORM maps as lossless PNG | `tools/recipe/export7.py` around line 622 (`lossless = slot in ('normal', 'orm')`) |
| 18 of 45 installed ships still carry JPG normal or ORM maps from before that fix; check_export does not fail them | manifest: all 5 Hullbreaker hulls and KB1CC, all 4 Eclipse, H4_11, H7 to H9, O1_37, S1, S2, HF1D, V17_37, V18_51, SF3, SB4, B23_51 |
| Map bands by ship length (4096 / 2048 / 1024) are in the exporter (PR 1724), but most hulls were exported before it | issue 1908 body and its Nov 24 note (GV2, GW4 published at 2048) |
| Hullbreaker escort glbs are 20 to 25 MB (C13s 20.0, C14s 23.6, C16s 24.8) against 4 to 12 MB for most others | manifest |
| Strike craft for every carrier faction already exist as kit models (SF3, SB4, HF1D, KB1CC, KF1, HB1, GV2, GW4, CS1BA2); 1943 items 1 to 4 are done | contrib/opus/concepts/craft_1124/sheets/status_1943_items1to4_strike_craft.png |
| 1943's remaining scope is three torpedo bodies Ryan picked Nov 24 (HT-C Directorate, CT-A Chorus, ET-A Eclipse); no hull of those factions fires a torpedo today (issue 1988, parked) | issue 1943 comments; tables.json HULLS |
| Debris hex scraps are still the generic wreck kit (`tools/blender/wreck_kit.py`), flat grey trusses; the station debris (`kits/hegemony_station/debris.py`) is the only kit-made debris | issue 1362 and its Nov 22 note |
| In flight before the playtest and touching the same files: Eclipse all-violet repaint (PR 2316, 1422, Eclipse stack), Picket H7 v2 (PR 1725, Navy kit), Sunward concepts (PR 1163) | open PRs |

The manifest in git can lag the PC. Wave 0 reads the PC `build\godot` once (read only) so every count above is confirmed
against what the game actually loads before any job is briefed.

## 3. Rulings this plan must keep

| Ruling | What it means here |
|---|---|
| R362 (ships.md 9) | Torpedoes, craft and debris are built from the faction part kits with the hull finish. |
| R411 (RULEBOOK 5.18, ships.md 10) | Maps by length band; calibrated AO light; Godot import LODs; `authored_look = 1` per faction at its next bake, retiring its READ lift; destroyers and up carry `hp_rcs` and `hp_board`. |
| R416 (RULEBOOK 5.4, 6.14) | Rebakes keep Interior Kit V2 insides and lift `INSIDE_TINT` toward 0.55 for Navy and Hullbreakers (1681 and 1684 comments). |
| R426 | The 1786 Godot look and the darker Hullbreaker red are approved and stay. |
| R431, R441 | Every Glasswright is a pearl shell with one deep glass colour per leaf only in seams and openings, as on I8_37. **This overrides 1778's Glasswright line** ("smoked seafoam and amber glass, dark internal depth"), which predates it. |
| RULEBOOK 4.1, factions.md Never lists | No porthole rows (naval). Sunward never rust, never blue light. Chorus never round lit windows or glowing slits. Eclipse violet only, never orange or green. 1778's "micro-porthole rows" cannot ship as written. |
| 1517 detail floors | A rebake must pass its faction floor; a fail is fixed in the stack, never by lowering the floor. Floors must still pass every ship Ryan accepted. |
| Nov 19 cohesion rule, R333 | Fix the look in the shared stack or kit, never ship by ship. |
| R407, RULEBOOK 3.12 | No GPU capture on a PR before green checks and a passed review. |
| RULEBOOK 3.9 | Frame time judged by the scene gate (12.5 ms); triangles and memory are reported, not capped. |
| R465 | Nothing here starts before the playtest and the one post-playtest plan. |

## 4. The waves

Each wave lists who does it, what it delivers, how we know it is done and what Ryan sees. Estimates are in agent runs, PC
jobs and review rounds.

### Wave 0. Groundwork (cloud only, no PC GPU)

1. **PC inventory, read only.** One small queued PC job lists every glb and map in the shared `build\godot`, with sizes and
   sha256, and diffs it against `godot/assets/ships/manifest.json`. Output: a table in this plan's folder. Owner: Board queue,
   DeepSeek or a bat. 1 PC job, no GPU.
2. **Lossless gate (1778 item 3).** `check_export.py` fails any `.jpg` normal or ORM map; one selftest case; the manifest
   lint flags installed ships that still carry them (a report, not a block, until each is rebaked). Owner: sonnet arm.
   1 run. Done when: selftest green and the 18 ships are listed.
3. **Pilot sheet tool.** One comparison sheet per faction: before and after at camera 170 (true pixel size) and camera 26,
   V2 Godot look on, label with code name, revision and stage (sheet built, paint proof, installed, accepted). Reuse
   `tools/recipe/offer_sheet.py` and the look bench `--fleet-cams`; no new tool if those do it. Owner: sonnet arm. 1 run.
4. **Flow map hook (optional, from 1777).** Stage 5 writes a tangent-space flow map for Sunward and Directorate plates so
   Godot anisotropy can switch on. Only if the pilot shows the brushed highlight is worth it; otherwise it stays 0. Owner:
   decided in Wave 1.
5. **Shadow proxy and pre-cut break pieces, exported once per ship (from the review package).** Neon's Nov 28 VFX, motion and
   performance review (rank 6, section 5.5 items 3 and 4; Duet's copy agrees) measured the close-up shadow pass at 12 to 21
   million triangles, about 8x what is visible, and the runtime mesh cut at 2.8 to 5.4 s of CPU with a blown-out white slag cap.
   Codex and Astra's battle review asks for "hero hull authored break joints" too. Fix in the export, so the fleet rebake
   carries it once: stage 7 writes a low-poly shadow-only mesh per ship (the game sets the hull to no shadow, the proxy to
   shadow only), and, if Ryan says yes (section 8 item 4), the break pieces pre-cut along the existing seam paths (RULEBOOK
   5.17) with authored inside caps from Interior Kit V2. The game side (load the proxy, use the pieces instead of the runtime
   cut) is its own code job for Codex, landed before Wave 1's pilots so the pilots prove it. Owner: opus arm (export) and
   Codex (game). 2 to 3 runs, 1 solo GPU frame-time run.
6. **Chorus fallback colour.** `#57364c` (plum) in FACTIONS and hull_table FINISH clashes with factions.md "never red or
   magenta flesh" (Muse faction lore audit; probably only used as a fallback, unverified). One DeepSeek fix or a note that it
   is never drawn.

### Wave 1. The V2 paint stacks (issue 1778)

**Who.** One Opus helper thread per two factions (stacks are Blender work, R205), cloud Blender for stack edits and quick
bakes, the PC ship_job for the pilot bake. The Board queues PC jobs.

**Per faction, in this order:** Sunward (players see it first), Directorate, Hullbreakers, Glasswrights, Eclipse (after PR 2316
merges), Chorus (stack only; its ships are rebuilt in 1291).

For each faction:
1. Rewrite the stack's material table into a two-sided PBR split: bare metal parts genuinely metallic, coated and sooty parts
   genuinely not, instead of everything near 0.4 to 0.48. Starting targets from 1778 (Sunward forged iron 0.80 to 0.92 metal
   with matte soot recesses; Directorate satin coat 0.10 to 0.20 with bare titanium edges 0.90; Hullbreakers oily salvage
   iron with matte rust crusts; Eclipse satin violet composite 0.15 to 0.35 with dark metal bus channels; Chorus non-metal
   with wet crevices against dry horn). Glasswrights follow R431 and R441, not 1778. These are starting points; the pilot
   picture decides.
2. Add faction scale cues inside each Never list: vent louvres and grilles, small stencils and hull numbers on the three
   human factions under the existing decal caps (Sunward frost markings 6 percent), sharper seam relief, Chorus pores and
   keratin ridges, Glasswright fine prism etching on the pearl shell, Eclipse hairline monolith seams. Ryan picked cues 1 to
   6 of section 8 item 1 plus the alien versions (Nov 29 2026).
   **Acceptance bar (Ryan, Nov 29 2026 14:39 UTC: "let's make sure they're well detailed and not just lego pieces").** Every
   cue is modelled or baked at the hull's own detail level (RULEBOOK 5.6, 5.16): windows have frames and recess depth, lights
   sit in housings, domes and antennas have bases, collars and fine parts, stencils follow the plate they are painted on,
   panels have bevels and seam relief. No plain boxes, cylinders or flat colour squares stuck on. Checked on every pilot at
   camera 26 (close, does it look built?) and camera 170 (does the hull read huge, with no noise or sparkle?); a cue that
   reads as a toy block at either camera is reworked in the kit before the faction rolls out.
3. Set `AUTHORED_LOOK = True`, calibrate to the one battle light rig with the V2 Godot look on, and retire that faction's READ
   lift in look.gd in the same PR (R411 item 3).
4. Fold in standing notes: `INSIDE_TINT` toward 0.55 (Navy, Hullbreakers), Interior Kit V2 insides unchanged, R431 kit fix
   unchanged.
5. Pilot ship rebake on the PC (pilots: Sunward V16_37 Vigil, Directorate H10_23, Hullbreakers C14s_23, Glasswrights I15_11,
   Eclipse D21_23, Chorus B20_11 as a stack proof only). Detail floor PASS (1517). check_export PASS, lossless maps.
   The Vigil pilot also gets its articulated turrets (manifest shows 0 turrets on V16_37; R411 item 4; Muse council digest).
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

### Wave 3. Torpedo bodies (1943)

Build the three picked bodies (HT-C, CT-A, ET-A) in `munitions.py` from the V2 kits, each with its `.glb.import` and a build
sheet. No rules change: no faction gains a torpedo here. **Taste call (section 8):** build now, or wait until Ryan decides
issue 1988 (destroyer torpedoes, parked) so the bodies are only built if something fires them. 1 sonnet or opus arm run,
shared GPU slot for the sheets, 1 review round.

### Wave 4. Sharpness and VRAM pass for every faction (1908, widened)

1908 was "re-export only". Under this plan, every ship not already rebaked in Waves 1 and 2 is rebaked on its faction's
accepted V2 stack and exported at its band, which covers 1908's re-export and also clears every JPG map. Then one VRAM proof.

- **Repaint list (about 21 ships after the pilots and Wave 2).** Sunward V14_23, V15_37, V1b_r_23, SF3, SB4. Directorate O2_37, O3_11,
  HB1, HF1D. Hullbreakers KF1, KB1CC. Glasswrights I8_37, I11_37, I14_23, I16_11, GV2, GW4. Eclipse D9_23, D20_23, D22_23.
  Chorus CS1BA2 only. Strike craft at 1024.
- **Not repainted, because a new build replaces them:** Chorus hulls (1291 rebuild uses the V2 Chorus stack), H7 to H9 (1412,
  built on the V2 Directorate stack), V17_37 and V18_51 (Bastion and Hearth, 1145), O1_37 (retired by 1767), legacy craft S1_51,
  S2_23, B23_51 (replaced by HF1D and HB1, 1373). Wave 0's inventory confirms which of these the game still loads.
- **Order.** Most-seen first: the Sunward starters, then the first sector enemies (Directorate), then the rest by faction.
- **Publish.** `publish_ship.bat` with readback per ship (a ship is not "in" until `build\godot` holds its glb).
- **VRAM proof.** Scene gate at 1080p and 4K (`--modes res_2160`) on the #207 scene and the heaviest real mixed battle:
  frame time, GPU ms and texture memory before and after, per faction, in `contrib/opus/reviews/r411_rollout.md`.
- **Strike craft triangles.** The package (Codex and Astra independent backlog review) found strike craft over their triangle
  target; the craft rebakes at 1024 cut them back, with the count reported.
- **4K memory and first launch.** Fold the package's fresh 4K memory and first-launch measurement (issue 1439) into the same
  scene gate run, so the before/after table shows load time and memory at 4K too.
- **Sharpness check.** At camera 170 true pixel size, no shimmer from the 4096 maps or the Godot micro-detail layer, and the
  Blender scale cues and the Godot grain do not double up into noise at camera 26.

**Size.** About 21 PC ship jobs (GPU line, sized to the 5080, R293), 2 to 3 Board review batches, 1 scene gate run.
Estimated texture memory if every capital loads at 4096: roughly 130 MB per capital (six 4096 BC7 maps with mips), about
1 GB for the eight capitals at once; well inside 16 GB, measured, not assumed.

### Wave 5. Debris from the new ship parts (1362)

Rebuild the debris-hex scraps from the V2 faction kits: torn plates, ribs and machine pieces with the V2 finish, scorch and
torn edges, R416 insides on the cut faces (Glasswright pearl glass, Chorus bone and tissue, never universal black soot), and
matched to the factions in the fight (1767's `board.gd _hulk()` list). Follow the station debris route that already works
(`kits/hegemony_station/debris.py`). Done when: c100 and c170 before/after pictures, Godot game checks green, triangle count
reported. Also check the debris plate cap: Muse's wider audit says it is one global 360, so a third death starves the first
(unverified); size it per death or by distance if true. 1 to 2 Opus runs, 1 PC job, 1 review round.

## 5. What runs where

- **Cloud (Opus helper threads, sonnet arm):** stack edits, quick cloud Blender bakes for numbers, check_export and lint,
  plan updates. No PC needed.
- **PC, through the Board's queue only:** ship_job rebakes and publishes (GPU line), sheets on a shared GPU slot, one solo GPU
  frame-time run (1684) and the scene gate (1908). Lanes C to F stay code only. Nothing deletes on the PC beyond the standing
  janitor rules.
- **Reviews:** each wave's PR gets Artoo (technical) plus Neon's review lane; Ryan sees pictures only.

## 6. Risks and how the plan handles them

1. **High metal can read black in space.** A metal surface only shows what it reflects. With dark space around it, 0.9 metal
   iron can go darker and flatter, not richer. The pilot is judged with the 1777 reflection lobes on; if it reads black, the
   stack moves the metal down or the plates take more coat, not the Godot light.
2. **Sunward already reads darker than its concepts** (Nov 21 note on S11). Pushing "dark forged iron" further risks a black
   blob at camera 170. Pilot V16_37 is shown beside the accepted S9 concept and the current game picture.
3. **Glasswright drift.** 1778's Glasswright text contradicts R431 and R441. The plan follows Ryan's newer rulings.
4. **Detail floors move.** New PBR values change measured colour contrast; floors are recalibrated only upward and must still
   pass every accepted ship.
5. **Double work with in-flight PRs.** Eclipse (2316) and Picket (1725) land before the playtest on today's stacks. Eclipse is
   rebaked once more in Wave 4; that is one cheap PC job per hull and is accepted.
6. **Chorus timing.** The Chorus V2 stack is written in Wave 1 but only proves itself on the rebuilt Chorus ships (1291), which
   is its own post-playtest rebuild. If 1291 is not in the post-playtest plan, the old Chorus hulls go into Wave 4 instead.
7. **PC time.** About 32 GPU ship jobs. The queue runs them one faction at a time so a bad stack is caught after one pilot,
   not after the whole fleet.
8. **Godot grain plus Blender cues = noise.** Checked at camera 26 on every pilot; if both read, the Godot detail strength for
   that faction is lowered in look.gd's V2 table.

## 7. Issue and branch housekeeping (for the Board, after the playtest)

- 1778 body gets a run 2 brief from this plan (Wave 1), keeping Ryan's Nov 22 text as history, with the Glasswright and
  porthole lines corrected to R431, R441 and RULEBOOK 4.1.
- 1681 and 1684 briefs gain "on the accepted V2 stack" and "Base: opus/issue-1778" until 1778 merges.
- 1943 waits on the section 8 pick. 1908's done-when widens to Wave 4. 1362 keeps its body plus the V2 note.
- No new issues needed except the Wave 0 inventory and pilot sheet tool if the Board prefers them separate.

## 8. Taste calls for Ryan (with my pick)

**Decided Nov 29 2026:** item 1, Ryan took cues 1 to 6 plus the alien versions, "well detailed and not just lego pieces"
(acceptance bar in Wave 1 step 2). Item 2, Ryan agreed: torpedo bodies wait for the 1988 decision. Item 3, Ryan asked to see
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
   - A. Yes: every ship's break pieces are cut once in Blender with built inside faces, in the same rebake. Deaths stop
     costing 3 to 5 s of CPU and lose the white slag cap. The breaks then repeat per ship unless we cut a few variants.
   - B. No: keep today's runtime cut (more variety per death, slower, the white cap stays until fixed in code).
   - **Pick: A, as a joint set per ship rather than 3 fixed variants (section 11).** Doing it inside the rebake means each ship goes through the PC once, and it
     matches your "blown apart, never sliced" rule better than a runtime slice.

## 9. Outside reviews

Pinned to this file's commit. Each reviewer gets the same brief: is the order right, is anything missing or wrong against
the rulebook and live code, what would you change. Findings are folded in below with Accept, Partly or Reject and why.

| Reviewer | Issue | Commit read | Verdict | Folded in |
|---|---|---|---|---|
| Neon (T3 on the PC, Board queue) | pending | pending | pending | pending |
| Muse (Rey chairs, legs) | pending | pending | pending | pending |
| Astra (Codex) | pending | pending | pending | pending |

### Where reviewers disagree with the plan or each other

(Filled in after the reviews land.)

**Review package folded in (Nov 29 2026, before any review runs).** Ryan: "any reviews from astra/neon/muse should wait until
everything from that folder is included ... so we dont repeat work". The Board checked the whole Nov 28 package (Drive folder
1xIWoKLcDaBhY70Q9IiJ07itE6X0zliAM); its exterior findings are in /mnt/project-files/board/closeout_1129/package_check/
exteriors_for_2328.md. Folded in: shadow proxy and pre-cut pieces (Wave 0 item 5, section 8 item 4), Chorus fallback colour
(Wave 0 item 6), Vigil turrets, greeble carpets, Hullbreaker lilac and smoke, bow and scale anchors (Wave 1), IM5 notes
(Wave 2), strike craft triangles (Wave 4), debris cap (Wave 5). Already covered: JPG maps (the package counts 23 of 46
ships, the git manifest 18 of 45; Wave 0's PC inventory settles it), H4_11 at 2048, escort glb size, Eclipse near-black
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
R405). This section is the single design; the Board's battle-effects job (hit readability, flagship death staging) builds
on it rather than a second design.

**Approved.** Ryan, Nov 29 2026 15:11 UTC: "yes, i agree with all of those unified design plan. let's ensure that and the new
vfx/ship exterior work is all reviewed by astra, neon and muse + free LLMs." The Board records it in FINDINGS.

**Also settles the package's "battery kill lottery"** (review package SUMMARY group 5: the same gun on the same class randomly
breaks the ship up or leaves a cold hulk). Under 11.3 the killing weapon, the hit point and the damage history decide the
breakup, so the same kill reads the same way, with variety coming from which joints open, not from a coin flip.

### 11.1 The idea in one line

Every ship is built once in three layers (skin, structure, contents) with a set of authored break joints; every hit, breach,
death and piece of debris shows those same layers; the killing weapon only decides which joints open and how they look.

### 11.2 What the ship build carries (rides the Wave 1 to 4 rebakes)

1. **Three layers from the kit.** Skin (the painted plates), structure (decks, ribs, frames, bulkheads) and contents (machines,
   rooms, tanks, magazines, reactor or core). Interior Kit V2 already builds structure and contents; the export tags each
   machine with what it is (magazine, reactor, engine, gun), so a death knows what is inside each piece.
2. **A joint set, not fixed pieces.** Instead of "3 pre-cut variants", each hull exports candidate break joints by class:
   frigate 2, destroyer 3, cruiser 4, carrier and battleship 5, flagship 6 to 7. Each joint follows RULEBOOK 5.17 (machines
   ride whole, the joint kinks round them). The pieces are the segments between joints. A death opens one to three joints,
   so a cruiser alone has 10 or more different breakups from one export, with no runtime mesh cut.
3. **Each joint face is authored, not capped.** Plates peel back in bent flaps (idea 1), deck and rib ends stick out ragged,
   the inside face is the Interior Kit V2 room or tissue cut, anchor points for spars, pipes and cables that stretch across
   the gap (idea 3). Every joint face carries a mask the game can drive: torn (default), molten (beams), corroded (acid),
   frozen (venting). One build, four looks.
4. **Bite pieces.** Each segment also exports one or two "bite" holes (a crater with ragged plates and exposed decks) for
   blasts that take a chunk out rather than splitting the ship.
5. **Same materials as the hull.** The pieces use the hull's own maps, so every scorch, hole and Wounds V2 mark the ship took
   during the fight stays on its wreck (idea 2) at no extra cost.

### 11.3 What the killing weapon decides

The game reads the killing hit (weapon kind from the rules tables, where it struck, the ship's damaged sections) and picks:

| Killing weapon (rules kinds) | Where it breaks | Joint look | How pieces move | What it adds |
|---|---|---|---|---|
| Guns and shells (battery: autocannon, battery, turret, laser, turbo, scatter, shard) | the joint nearest the damage the ship took most, usually one | torn flaps, ragged decks | part along the shot line with a slow turn, then settle where the ship broke | sparks, shrapnel, venting from the torn face |
| Gauss and needle (gauss, nlance) | a punch-through: a bite on both sides, then the nearest joint | torn, the exit side worse | a hard parting kick along the line, small pieces tumble, all settle where the ship broke | exit spray of shrapnel |
| Lance and beams (lance, ion, pulsar, doom) | the joint nearest the beam's line (today's lance re-cut, now on an authored joint) | molten: glowing cut faces about 3 s, then a dark scar; flaps melted back | parts slowly, little spin | ion: blue-white arcs across the gap, lights die first, no molten metal (deaths_and_hits.md) |
| Torpedoes and rockets (torp, htorp, startorp, rockets) | a bite at the impact plus one or two joints | torn and scorched | strongest parting push and spin, mass-scaled (idea 7), then settle where the ship broke | secondary blasts most likely here (idea 5) |
| Acid and bio (tendril, bioplasma, Acid Thorns) | a sag first, then the weakened joint snaps late (the existing "late" breakup) | corroded: the etched acid patch Ryan picked, spreading into the joint | parts slowly, then settles where the ship broke | dripping, eaten edges; faction colours only |
| Flak, bombs and strike craft (flak, bombs, guns, sporeb) | the most-holed joint, late snap | torn, peppered | small pieces, many | a cloud of small debris |
| Core or reactor kill (any weapon that ends on the core) | a core bite plus most joints | torn and scorched, hottest at the core | the hardest burst | the big flash (kept inside the hero flash reserve the effects job sets) |
| Boarding capture or scuttle (if the rules ever end a ship that way) | none at first: sections go dark one by one, then a scuttle blast opens one joint | torn from inside | barely moves | interior lights die room by room |

The breach rule ties hits to deaths: a section that was breached open during the fight (Wounds V2 cutout) is the first
choice for a joint, so the wreck breaks where the player watched it get hurt.

### 11.4 What every death adds on top (ideas 4 to 7)

- **Pieces still dying (4).** Inside lights flicker out over seconds, air vents in frosty puffs from open rooms, cut conduits
  spark, then everything cools to dark scars. Driven by the contents tags, so only pieces with rooms vent.
- **Secondary blasts from real systems (5).** A piece holding a magazine or reactor may cook off a beat later; torpedoes and
  core kills raise the odds. Builds on the open cook-off PR 2326, and stays inside the three-flashes-a-second comfort rule
  (RULEBOOK 6.2).
- **Faction break style (6).** Same joints, faction matter: Glasswrights shatter the joint faces into real pearl panes with
  colour only at the seams (R431), no fire; Chorus tears flesh with stretching tissue strands and snapping bone, no metal;
  Hullbreakers pop patch plates off rivet by rivet and snap chains; Eclipse peels in violet bands; Sunward spires snap with
  ember; Directorate arcs blue-white across the gap. Matches the faction deaths Ryan picked (R367).
- **Weight (7).** Spin and push come from each piece's mass and the blast point: heavy pieces barely turn, light ones tumble;
  every piece still settles in its hex (Ryan cut wreck drift Nov 26; big pieces never shrink or slide, issue 1236).

### 11.5 Debris (1362) from the same pieces

The debris-hex scraps are cut from the same kit joints and bites: torn flaps, rib and deck ends, machine fragments, in the
V2 finish with the faction's joint look. One look from hit to wreck to the old wreckage on the board.

### 11.6 Where it lands in the waves, and cost

- **Wave 0 item 5 grows** into the damage language foundation: export layers, contents tags, joint set, joint face masks
  and bites (opus arm, 3 to 4 runs), and the game side that loads them and picks joints by weapon (Codex, 3 to 4 runs),
  with the shadow proxy. Proved on one cloud ship before any pilot, then the pilots carry it.
- **Waves 1 to 4** export it on every rebake at no extra PC cost per ship.
- **Wave 5 grows** into the death and debris pass: weapon table above, ideas 4 to 7, faction break styles, debris from the
  same pieces (Opus and Codex, about 8 to 12 runs, 2 to 3 review rounds, clips at camera 170 and close for each weapon and
  faction).
- **Total added** about 15 to 20 runs and one solo GPU frame-time run. The runtime cut's 2.8 to 5.4 s of CPU per death goes
  away, so this should be faster than today, measured by the scene gate.

### 11.7 Merged with the Board's break-up list and the near-term flagship fix (2337)

The Board posted its own break-up ideas the same morning. One design, merged here:

| Board idea | How it lands |
|---|---|
| Breaks follow where damage piled up | Kept and widened: the joint picker weights each joint by the damage its sections took over the fight, breached sections first (11.3). |
| Slow heavy 2 to 3 s capital death with chain blasts down the spine | Kept for cruisers and up: before the break, blasts walk along the spine through the pieces whose contents tags say magazine or reactor, then the chosen joints open. It runs inside 2337's pre-break heel, cant and groan, and the hero flash reserve. |
| Glowing torn edges cooling over turns | Kept: joint faces cool from 2337's clamped peak (about 0.55) to charred decks within the death, then keep a faint ember on the cut for a few turns before the dark scar. Never a cream slab. |
| Escape pods | Kept as a small extra on human factions only: a few pods leave from crew sections during the pre-break, built from the faction kit (R362). Chorus, Glasswrights and Eclipse get none unless Ryan wants a faction version. |
| Big hulks as cover or salvage | Held with idea 8: it changes rules (R405) and waits for Ryan after the playtest. |
| Momentum drift | Not taken: Ryan cut wreck drift on Nov 26. Pieces get a short mass-scaled push and spin, then settle in their hex (11.4). |

**Near-term vs this plan.** Issue 2337 (R466, Codex, before the playtest) fixes today's runtime death: pre-break heel and
groan, a clamped and charred cut face, the reactor flash size, a hero slot in the flash budget and the kill camera hold.
Section 11 keeps all of that and replaces only the runtime cut with authored joints after the playtest. Whatever 2337 lands
for the cut-face shader becomes the "torn" and "molten" masks' starting values, so the look carries over rather than
changing twice.
