# Muse review: PR 2502, smaller strike craft, wings fly with their hex (issue 2499)

Commit read: e2b4f865 (final merged head; merge commit 1511ffd8). Post-merge review: the changes below are follow-up work, not merge gates.
Legs: Rey (blind), DeepSeek, Qwen (Qwen4-Max), Grok (Fast), Hydrogen (Flash seat). Chair: Rey. Chair verification ran against the pin files for every disputed claim; verdicts from that pass are marked (chair-checked).

## Verdict: APPROVE WITH CHANGES

The rubber-band is fixed at the source: the guard orbit now runs only while the wing's hex is next to its carrier's, judged on settled and current positions alike, and leaving is instant. All five legs land at APPROVE WITH CHANGES. The live items are the guard geometry against a two-hex carrier (which PR 2508 has now made possible), the still-open 2499 visibility item, and evidence still owed.

## Findings, ranked

1. **The guard gate under-reads a two-hex carrier.** (Hydrogen, Grok, Qwen, DeepSeek; chair-checked CONFIRMED.) guarding_carrier() (ship_view.gd:684-692) measures to the carrier view's settled position only, with GUARD_REACH 25.98. That position is the carrier's node position, which sits at its stern hex centre; foot_shift offsets only the drawn hull, never the node. A wing beside the carrier's bow hex sits 30 or more units from the stern and never orbits, even though it is drawn right against the hull. And a two-hex ship can be a guard carrier: the only assignment (battle.gd, in _sync) tests just same-side and not-dead, and wing parents are chosen by ability, not class. Follow-up: measure guarding_carrier() to the nearest of the carrier's occupied hex centres.

2. **Issue 2499's visibility item is not closed by this PR.** (Hydrogen, Qwen; chair-checked CONFIRMED.) The item ("only 1 squadron/bomber shows up, the rest are invisible") has no production fix at the pin: wing craft creation is unchanged base code (one lead from _make_craft, then lead.duplicate() per copy in squadron_wing.gd setup), and this PR's squadron_wing.gd diff is max_span and formation_span only. The only artefact for the symptom is a regression check in installed_ship_check.gd:81-91 (every copy draws a visible mesh, in distinct spots, in the right count). Follow-up: do not close the visibility item on PR 2502 alone; cite that check's evidence, or run it against the reported case.

3. **The PC camera 170 capture is still owed.** (All five legs.) The headless evidence (218 samples, 0 drawn more than 1 unit off hex) proves position, not the look at playing distance, and this PR exists because of a look complaint. Follow-up: run the capture on the PC and put it on the record before the squadron size question is called closed.

4. **SQUADRON_K 0.9 against R500's text of 1.0 is a Board/Ryan call.** (All five legs.) hull_table.gd ships SQUADRON_K 0.9 (craft 2.27); the PR body records that 1.0 failed Hullbreaker and Glasswright wings once PR 2481's wing-span row landed. The code and the size check agree with each other; they disagree with the ruling text. Not counted as a defect in this PR. Follow-up for the Board: amend R500's text to 0.9, or record the exception next to it.

5. **Carrier death mid-orbit does not snap the wing back; it eases home.** (Qwen, DeepSeek; chair-checked PARTLY.) The snap-back branch requires carrier_ok, so it does not fire when the carrier dies, is freed or is hidden mid-orbit. The function's final else decays _guard_mix to 0 at dt*2.5 and rescales the offset, so the wing eases home in about 0.4 seconds: not stuck, and not the instant return the departure case asserts. The real gap is coverage: no playback case covers carrier death. Follow-up: add the death case to _guard_transitions() and decide whether instant snap is required there too.

6. **formation_span() measures the local formation, not the board span at every heading.** (Qwen; chair-checked PARTLY.) formation_span() (squadron_wing.gd:284-293) is a local, unrotated max-axis measure. The wing applies no yaw itself, but its parent ShipView sets rotation.y = cur_yaw, so the formation does yaw in the world and the local bound does not strictly bound the world axis extent at diagonal facings. The size-law wing rows mirror the same local measurement. The understatement is bounded by the arrowhead layout, so this is a measurement note, not a size breach. Follow-up: measure the board span at the worst heading, or record the bound as local.

7. **Smaller items.** (DeepSeek, Qwen.) A wing that is itself flying skips the snap-back for that frame (the branch also requires not flying); whether the guard offset is applied during the wing's own glide is untested. Effect and launch craft draw at the base HT.craft_length() (2.27), larger than a fit-shrunk Chorus wing's own craft (1.34 fallback, 1.92 installed); have fx craft read the owning wing's fitted length. size_law_check.gd duplicates the size constants (WING_OVER_FRIGATE, CRAFT_OVER_FRIGATE) instead of reading HT.wing_span() and HT.craft_length(), so a regression in the HT constants would not fail the check. A departing wing's own glide is not frame-sampled in the playback check, and the guard evidence is not per-faction; station-launched wings are untraced.

8. **Recorded, not counted against the PR:** Ryan's open pick. A wing still circles its carrier while it sits next to it (the Nov 26 look he kept); the PR body records that always drawing over the wing's own hex is a one-line change. No action unless he reverses it.

## Verified holds

- The fix is at the source (R490): one gate, guarding_carrier(), on settled (playback) hexes and current positions together; a brisk or segment move returns INF and short-circuits to no guard. Every faction's wing goes through this one path.
- Leaving is instant when the carrier is alive and visible: _guard_mix and _guard_world_offset zero in the same frame, and _guard_transitions() asserts exactly that.
- The carrier-arrival wait holds at the final head: post-pin 1d7c2d0b delays a fresh orbit while the carrier is busy, and the playback check now samples every frame while the carrier is burning (the pin-era version sampled only the far frames).
- The bench gap is closed post-pin: the look bench wing gets max_span and fit_span(), and its view length follows the shrunk hull, matching battle.
- fit_span() is behaviour-identical to the pin's inline shrink (chair-checked CONFIRMED): setup() assigns the member faction from its fac parameter before the shrink, and the pin already mixed both spellings safely.
- Battle wings opt in at one place (patrol_limit = HT.wing_reach(), max_span = HT.wing_span(), then L = hull.length, so the view follows a shrunk wing); strike and intercept effect wings keep their original weave, the documented split.
- The size law holds every faction's wing, Chorus included: size_law_check _wings() builds a wing per faction (all six) and rows formation-inside-hex and below-a-frigate with no Chorus exception; the shrink measures the real mesh (spores 1.34 fallback, 1.92 installed).
- The 2471 rest pose never reaches a wing: _solve_rest returns the identity pose for squadrons, and ShipView skips squadrons in the rest paths, so a wing's drawn size comes only from craft_length and the max_span shrink.

Not checked by any leg: nothing was run; the 218-sample result and the movement_playback_check and movement_stage2_check PASS lines are the PR body's reports. formation_check's "patrol pockets apart" claim behind WING_REACH_K 0.6 was not independently verified. The attack-dive exception's body was elided in the condensed pack, so its off-hex behaviour is taken on the brief's word.
