# Deep audit: graphics and effects work in flight (issue 2813)

Chaired audit, Dec 2 2026. Heads audited: main at 09485e30; PR 2703 at b928dc36 (open, base 14446020); PR 2749 at e1fdfb80 (merged, merge commit 09485e30); PR 2807 at 2b5709d4 (open, stacked on 2749's head); PR 2754 at 55968c20 (merged at 14446020); PR 2746 at 367dc1dc (open); PR 2784 at 332f012c (open).

Seats: blind Rey leg (written first, from the pack alone), DeepSeek (full pack), Hydrogen in the Flash seat (full pack), Qwen (partial: it produced the audit below's Qwen findings from parts 1 to 10 only, PR 2703 material, before its Qwen4-Max daily limit stopped staging at part 16). Grok seat empty: free-tier limit, pack staged through part 24 with part 25 delivered unacknowledged, no audit produced. Ryan ruled Dec 2 2026: ship with the three full legs.

Method note: the pack was a condensed faithful form of the six PR bodies and diffs, so line citations are as given in the pack. Evidence gaps recorded at pull stand: the pc-out-2503 proof relay (eb83c3e9) is not reachable (no such branch, commit read 422), PR 2749 states no GPU capture or visual sign-off, PR 2703's vent r4 sheet has not relayed, PR 2746 run 8 has no pictures, the only picture in the set is PR 2784's contact sheet labelled ATLAS BAKED, NOT INSTALLED, and fx/layers/core.gd and scorch.gd internals are in none of the six PRs.

## Verdict

The pieces do not yet form one system and cannot be assessed as one look, because they have never been one build and none of them has a picture. Two BLOCKERs gate everything else: the three-way fx_death.gd landing conflict (A1 in section C), and the complete absence of the layered plan's Step 1 paired evidence (section E). Until both clear, the playtest position is VS_LAYER_SPLIT off, and even the merged v2 label path on Eclipse D21_23 is visually unproven.

## A. Look coherence

A1. HIGH. The cruiser death core flash has three numbers in flight. PR 2703 sets CORE_FLASH_PX cruiser to 140 and CORE_READ_PX cruiser to 104 (fx_death.gd constants, PR 2703 patch). The playbook in the same PR still says 302 px (docs/playbooks/deaths_and_hits.md, cruiser table). Merged PR 2754 sets the cruiser read value to 157. At 140 px the death flash sits 10 px above PR 2754's cruiser hit flash (130 px), so a cruiser kill can read as a hit. Legs: DeepSeek, Qwen, blind Rey, Hydrogen (flash accounting angle).

A2. HIGH. PR 2746's landmark placement does not use the battle seed it claims. place_landmarks seeds a local RNG with seed_val and never draws from it; hs_dir, gal_dir and bank_dir are functions of yaw only (PR 2746 patch extract, world_sky.gd). The PR body claims seeded bearings and Ryan's run 8 note 2 asks for per-battle variation within safe bands. Neighbouring battles at the same yaw repeat the same hero layout. Legs: DeepSeek. Chair note: the blind Rey leg credited the body's claim; the extract contradicts it, and the extract wins.

A3. HIGH. The pilot factions read two ways by hull size. PR 2807's pilot branch sits in _big_core, the capital path; the non-capital path calls _core_flash directly in _break_up_inner. A Sunward or Glasswright cruiser therefore gets the legacy core flash while its vent comes from the layer (LY.vent). Legs: DeepSeek; blind Rey raised the two-treatment problem for Glasswright in general.

A4. MEDIUM. Mixed v1 and v2 fracture languages in the same battle. Eclipse D21_23 is the only v2 hull; every other hull falls back to v1 procedural caps while D21_23 breaks on authored joint strips with rim-sampled scorch (PR 2749 body; fx_death.gd _split_labels fallback). Legs: Hydrogen.

A5. MEDIUM. PR 2703 sets part of the Chorus death look before the plan's Chorus step. Layered plan Step 4 owns the Chorus death under R506 (CH-DEATH-C, Ryan's pick per faction). PR 2703 already changes the Chorus picture on the default path: vents for organic hulls capped at two, umber sheath Color(0.39, 0.22, 0.13), ichor wisp at damage_glow * 0.82 un-muted, warm core, flash at 0.36 scale. The combined Chorus death has never been judged together, and the wisp tint cannot be checked against R506's "never a lime ball" from the pack because the damage_glow value is not in it. Legs: blind Rey, Qwen, DeepSeek (partial).

A6. MEDIUM. Glasswright stored light is authored several times over with no shared look: PR 2749's glitter sparks, PR 2703's prismatic vent sheath and ember sprites, PR 2807's authored core flash, PR 2784's star flipbook. No piece states which is the faction's stored-light look and no picture shows them together. Legs: Qwen, DeepSeek, blind Rey.

A7. MEDIUM. Playbook and code drift inside PR 2703: wisp life is 1.85 s in the playbook text, 1.62 s (thick) and 1.30 s (thin) in code (SPLIT_GAS_MAX_LIFE); the cruiser bound is quoted as 0.498 in one part of the PR body and 0.493 in another. Legs: blind Rey, DeepSeek, Qwen.

A8. MEDIUM. The run 8 sky cannot be judged alongside the ship work. PR 2746 is look-dev only behind SKY_LOOKDEV, production sky unchanged, zero run 8 pictures; the new vents and pilot deaths therefore have no backdrop to be judged against, and R512/R517 remain unfulfilled on main. Legs: Hydrogen, blind Rey, DeepSeek.

## B. Same-frame conflicts and double-ups

B1. HIGH. Double vents on pilot hulls. PR 2807's pilot suppression touches core_smoke only; PR 2703's _queue_split_gas is not gated by it, so a Sunward or Glasswright death under VS_LAYER_SPLIT=all can draw both the split_stream vent cards and the authored pilot vent on the same torn face. In the other direction, the pilot LY.vent call is shown without any wreck["gas_vents"] write, so PR 2703's cooldown and body-puff paths can also fire on top of the pilot vent. Legs: Hydrogen, DeepSeek.

B2. HIGH. A capital can receive both label vents and split gas vents, and the count is overwritten. PR 2749's _queue_label_vents sets wreck["gas_vents"] = placed; PR 2703's _break_up_inner also writes gas_vents from _queue_split_gas. The later writer wins the count while both sets of cards are in the frame, and _big_core then reads the wrong count. Legs: DeepSeek.

B3. HIGH. The vent core flash is not booked, so the flash budget cannot be verified. PR 2703's _split_flash_power returns up to 0.60 and writes it straight into the split_gas material's core_power; it does not pass through the flash booking the plan's Step 1 run counts (three big flashes per rolling second, summed across layers). A vent flash, the booked core flash and a chain blast can share a frame with only the booked ones counted. Legs: blind Rey, Qwen, DeepSeek.

B4. MEDIUM. Eclipse scene dim against a darker sky. PR 2703's _big_core dims the scene on every big Eclipse death (R367, R389 path), while run 8 makes the sky darker; the only brightness evidence is a comparison between two unshipped looks. Legs: Qwen (partial pack, brief-level on the sky half; weighted accordingly).

B5. MEDIUM. PR 2749's _core_gas_veil gate change widens the veil. The old gate returned for everything except high-quality capitals with smoke at 0.30 or more; the new gate lets any hull with smoke at 0.30 or more draw the veil, which can double with PR 2703's body puff on non-capitals. Legs: DeepSeek.

B6. MEDIUM. The picture-pool return path is inconsistent across the three versions: PR 2703's _free_wreck can return the same card twice (direct-child loop plus _split_gas_cards), while Qwen notes the return was narrowed to the mount, so cards parented the old way are freed without returning to the pool. Either way the pool bookkeeping differs by landing order. Legs: DeepSeek, Qwen.

B7. MEDIUM. Capital smoke ownership is stated two ways. PR 2749's comment says capital smoke is the core layer's job (LY.core_gas); PR 2807's pilot calls LY.core_flash and LY.vent for the same deaths and states the pilot vent replaces core smoke and gas. A pilot capital may end up with no core gas body. Legs: DeepSeek.

## C. Landing-order breakage

C1. BLOCKER. fx_death.gd exists in three divergent versions and no landing order is clean. PR 2749 (merged) rewrote _queue_split_gas, _split_gas_lip, _big_core, _vent_split_face, _split_vent, _release_section and _free_wreck for v2 labels. PR 2703 is based on 14446020, before that merge, and rewrites the same functions with different signatures (DeepSeek's count: _split_vent, _vent_split_face and _queue_split_gas all differ; PR 2749's _queue_label_vents calls _queue_split_gas with seven arguments against PR 2703's eight-parameter definition) and zero destruct_v2 handling. PR 2807 is stacked on 2749's head and inserts pilot branches into 2749's bodies, one extending 2749's exact core_smoke expression. Any order needs a hand reconciliation, and a careless resolution silently drops the v2 smoke guards, the label_lips vent sites, or the pilot-vent suppression. Legs: all four (blind Rey rated this HIGH; chaired up to BLOCKER on the signature evidence from DeepSeek and Hydrogen).

C2. BLOCKER. The rebase silently reverts PR 2754. PR 2703's CORE_READ_PX context line carries the pre-2754 cruiser value (178 in its base context, per DeepSeek's read of the patch) while merged PR 2754 set 157; PR 2703 then writes 104. A mechanical rebase drops 2754's ladder value without a conflict marker. Legs: DeepSeek.

C3. HIGH. PR 2703's lip search cannot see the v2 label sites. PR 2749's _split_gas_lip reads pc["label_lips"] for labelled joints with gap tolerance 0; PR 2703's version never reads label_lips and searches lip, cap and edge geometry within L * 0.07 (L * 0.12 for edge). On D21_23 it can pick a neighbouring joint's rim point or find nothing, in which case PR 2703's fallback fires the broad body puff PR 2749 removed for labelled hulls. Legs: blind Rey, Hydrogen, Qwen.

C4. HIGH. PR 2807 and PR 2703 share no common base. PR 2807 sits on e1fdfb80 (2749's head); PR 2703 sits on 14446020. Whichever lands first, the other's hunks lose their context in exactly the functions C1 names. Legs: DeepSeek, Hydrogen.

C5. MEDIUM. PR 2746 flips the sky shader's define in the file itself (#define SKY_PROD to #define SKY_LOOKDEV), and the preview veil hunk in the extract is not visibly wrapped in the define. The PR body says production is unchanged; the blind leg read the SKY_PREVIEW construction as keeping production untouched. The extract does not settle it either way, so this must be verified at landing, not assumed. Legs: DeepSeek (raised), blind Rey (counter-read); chaired as an open verification item.

C6. MEDIUM. The A16 fixture is stale in both PR 2749 and PR 2807, and PR 2749 merged with its own follow-ups open (standing suite still running at handoff, battle_deaths_2336_check at its 30 s startup limit, the merge note's rerun of the v2 seam fixture and first-battle trace still owed). Automated seam and death verification is blind until the fixture is re-struck. Legs: Hydrogen, blind Rey.

C7. MEDIUM. Wave 2's sizing contract must not fork at wiring time. PR 2784's placement note carries size from weapon_weight into the shared ladder; PR 2754 just unified sizing on HT.fx_band. A per-family size table added during integration would quietly fork it, and wave 2 has no fx_band mapping in the pack. Legs: blind Rey, DeepSeek.

## D. Ruling conflicts

D1. BLOCKER. R529 is violated on the non-split vent path. In fx_shaders.gd's DAMAGE_PLUME branch with split_stream false (damage vents, wounds, hulks), the core heat loops: t = mod(age + phase * period, period), with core_clip defaulting to 0.62 s, so heat repeats every period (2.7 s) and runs past the 0.20 s ceiling indefinitely. Only the split_stream death path obeys the 0.20 s single-shot rule. The Reduced Flashing guard likewise exists only inside _vent_split_face; other DAMAGE_PLUME callers do not share it. Legs: Hydrogen (sole raiser; the shader text in the pack supports it).

D2. HIGH. A random straight-line tear spark survives on main. PR 2749's _break_up_inner keeps fx.spark at the tear site (SparkRole.DEATH), and PR 2703's spark removal does not cover that line, so main plus 2703 still draws it, against R518's vents-only direction and Ryan's Nov 29 no-random-straight-line-sparks rule. Legs: DeepSeek.

D3. HIGH. Acid kills draw vapour in PR 2703's changed paths. _big_core drops the not-melting guard from the core_smoke condition and _release_section drops it from the cooldown path, so a melt death with gas_vents == 0 and dsmoke at 0.02 or more schedules core gas and a veil, while the playbook text the same PR ships says acid kills stay dry. Legs: Qwen.

D4. HIGH. The plan's order is not the order being built. Step 2 fixes the layer order (core, gas, sparks, smoke, debris, veil) proved on one faction before the next; Step 3 sets defaults per faction and per effect; Step 4 does Chorus first under R506. PR 2807 wires core, vent (gas) and scorch together for Sunward and Glasswright behind one global VS_LAYER_SPLIT=all switch, skipping Chorus, the middle layers, and the per-faction default mechanism. Legs: DeepSeek, Hydrogen.

D5. HIGH. R517's pairing needs Ryan's reading against run 8's separation. PR 2746 reports hero centers at least 106.8 degrees apart across 300 seeds; the battle frame is about 45 degrees (RULEBOOK 10.11). If R517's "paired" means the Sun and the P1 galaxy read together in frame, run 8 cannot satisfy it; if it means paired per map, it can. No run 8 picture exists to settle the reading. Legs: Qwen (partial pack; the separation figure is from the PR body in the brief).

D6. MEDIUM. R492 tension: PR 2703's split vent is a procedural shader composite (sin-driven curl and flow, atlas cells scrubbed by oscillation rather than played as a flipbook; frames 4 to 9 of the sheet are never sampled, per Qwen) on top of baked atlas cells. R492 asks for authored baked flipbooks per layer with code-drawn shapes retiring. Chaired as a tension to rule on, not a proven breach: the atlas is baked, the motion is code. Legs: Qwen, DeepSeek, blind Rey (noted the shape without the objection).

D7. MEDIUM. The body-puff exception to R518 is authorized only by PR 2703's own playbook edit. R518 says vents only; PR 2703 adds _queue_body_puff when gas_vents == 0 and writes the permitting line into the playbook in the same PR, with no ruling or issue reference, unlike R518 and R529 which carry dates. Legs: Qwen, blind Rey.

D8. MEDIUM. R529's weapon-weight ordering exists only at the death vent. _split_flash_power scales the vent flash by weapon band, but hit flashes (PR 2754's fx_weapons.gd) key off target size, and PR 2807's layer calls show no weapon-weight or Reduced Flashing handling, with the layer internals absent from the pack. A heavy torpedo and a light gun produce the same hit flash on the same hull. Legs: Qwen, DeepSeek.

D9. LOW. Reduced Flashing zeroes the vent flash but leaves PR 2703's animated prism spectrum running for the card's full life (sheath_prism gated on neither fx_calm nor reduce_flashing). No capture shows whether it reads as motion. Legs: Qwen.

## E. Performance and flash budget

E1. BLOCKER. Step 1 of the layered plan has no evidence of any kind. The gate requires one paired PC run (switch off versus on, same build): 4K GPU median at or under 12.5 ms, no new spike over 33 ms, and a combat-fixture flash run at three big flashes per rolling second or fewer. Every piece's own body reports its capture pending, absent, or with the Board. Headless numbers do not count for this gate. Legs: all four.

E2. HIGH. The only timing evidence in the set already exceeds the spike ceiling. PR 2749's body reports D21_23 headless CPU kill frames of 45.08 ms (one kill) and 70.42 ms (three kills). These are CPU headless figures, not the gate's GPU numbers, but they are the baseline the paired run starts from, and PR 2703's after numbers (19.8 to 24.3 ms, 24.8 ms kill frame) are on a different hull and check. The combined head is unmeasured. Legs: blind Rey, DeepSeek, Hydrogen, Qwen.

E3. MEDIUM. A single cruiser death may exceed the flash ceiling on its own schedule: three chain blasts inside 0.6 s, the core flash, and ten secondaries at 75 px or more, with no rolling-second count supplied by any piece. Legs: DeepSeek.

E4. MEDIUM. Live plume count rises with no card budget. PR 2703's gate change means Chorus and Glasswright, which previously queued zero vents, now queue cards (Chorus up to two per rupture); low quality scales card length but not count, and no piece states a count for a 20-ship scene. The split_stream branch is also more expensive per pixel than the old loop (two atlas samples, spectrum, filament mix) with no 4K measurement. Legs: Qwen, DeepSeek.

E5. MEDIUM. PR 2746's sky additions (geodesic Hollow Sun evaluation, galaxy sampling, two-octave gas noise per visible pixel at max quality) carry no 4K GPU timing, and per C5 their cost lands in production if the define does not hold. Legs: Hydrogen, DeepSeek.

## F. What is missing for the playtest

F1. BLOCKER. The switch-on candidate has no paired proof, so the playtest runs with VS_LAYER_SPLIT off, and any claim that the layered path is playtest-ready is unsupported. Legs: DeepSeek, Hydrogen.

F2. BLOCKER. The merged v2 label path on the game's only v2 hull has never been exercised visually: PR 2749 states no GPU capture or visual sign-off, its named proof relay is unreadable (422), and two legs note the Eclipse hull asset was missing from the checkouts that tried to build it. Legs: Qwen, DeepSeek, Hydrogen.

F3. HIGH. Steps 3 and 4 cannot start: no faction is proved, no player default is set, and no Ryan pick exists for any faction. The only faction evidence is headless. Legs: Qwen, DeepSeek, Hydrogen.

F4. HIGH. Wave 2 is not playable: PR 2784 is assets only (eight flipbooks, 24 atlas maps, contact sheet labelled ATLAS BAKED, NOT INSTALLED), with no runtime wiring and no shared shield response, which Step 5 requires before the wave is playable. Legs: Qwen, DeepSeek, blind Rey, Hydrogen.

F5. HIGH. The playbook a playtester reads describes a different cruiser death than the code ships (302 px in text, 140 px in code; 1.85 s wisps in text, 1.62/1.30 s in code). Legs: Qwen, blind Rey, DeepSeek.

F6. MEDIUM. The evidence record is not strong enough to gate merges on: bodies carry head SHAs and merge commits while stating nothing was committed, PR 2749's standing suite was still running at handoff, PR 2746's standing-check launcher could not start in its sandbox, and hosted All checks are pending on PR 2703 and PR 2754. Legs: Qwen.

F7. MEDIUM. The playtest sky is the old sky: run 8 is look-dev only with no pictures, so Hollow Sun staging, the galaxy and the ST-B finish cannot be judged in the playtest build at all. Legs: blind Rey, DeepSeek, Hydrogen.

## Bottom line

Do not land PR 2703 or PR 2807 until the fx_death.gd reconciliation is planned as one job that preserves the v2 label path (label_pairs, label_lips, the destruct_v2 smoke guards), the pilot-vent suppression, and PR 2754's size ladder. Fix the R529 loop on the non-split vent path (D1) in whichever PR owns the shader. Then run the Step 1 paired gate on the combined head, extended to count vent cores in the flash run (B3), and capture all six pieces in game. The Chorus and Glasswright looks need a ruling on which in-flight treatment is the base Step 4 builds on (A5, A6), and R517's pairing needs Ryan's reading (D5). The pieces are individually plausible; as a set they are not yet one frame, and the evidence that would prove otherwise does not exist in this pack.
