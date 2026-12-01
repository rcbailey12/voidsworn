# Muse review: PR 2508, top-tier ships take two hexes (issue 2501, R497)

Commit read: 8a61e730 (final merged head; merge commit 397eb53e). Post-merge review: the changes below are follow-up work, not merge gates.
Legs: Rey (blind), DeepSeek, Qwen (Qwen4-Max), Grok (Fast), Hydrogen (Flash seat). Chair: Rey. Chair verification ran against the pin files for every disputed claim; verdicts from that pass are marked (chair-checked).

## Verdict: APPROVE WITH CHANGES

The footprint lands as one rule in one place, every named reader goes through it, and the post-pin sol rounds closed the real holes they found, each with a test. What remains is one shared-outcome gap in the placement fix, one untested skill case, and small change requests. Grok approved clean; the other four legs and the chair land here.

## Findings, ranked

1. **settleFoot's no-fit outcome is invisible to most of its callers.** (DeepSeek, Hydrogen, Qwen; chair-checked CONFIRMED.) settleFoot returns the same false for "already fits" and for "no fit anywhere on the board". At the final head only reserve entry checks the outcome and reverts (531856d5). The other callers ignore it: settleAllFeet's internal loop (rules.gd:306), _finishBattleSetup (:1769), _deploy_move (:6119), _deploy_swap (:6179) and battle_api's _i_restore_round (:1250). A crowded snapshot restore or a swap into a pocket can leave a two-hex ship resting on a blocked or occupied hex with no message. Follow-up, per R490: give the placement fix one shared failure outcome (an event in the turn_blocked style) and have those callers refuse or revert out loud, plus a crowded-board test for deploy, swap and restore. Not a blocker: settleFoot searches every hex and facing before giving up, and footFits excludes the ship itself (chair-checked; the "sees itself" worry does not hold).

2. **The Total Interdiction reseed is innocent on the count, and still untested on a two-hex target.** (Blind Rey, Qwen, DeepSeek.) Chair-checked CONFIRMED: registration (rules.gd:4343-4347) is a per-target set of attacker ids filled on hit, and the damage-side read (:3482-3483) only checks the set's size; nothing in the count reads a hex, a footprint or a facing, so the reseed cannot be hiding a footprint bug inside the skill. The divergence under seed 33217 sits in which ships land hits, upstream of the count. What is missing is a case in two_hex_2501_test.gd where three ships shoot a two-hex target and the skill fires. Follow-up: add that case, or record the divergence cause in changes.txt, so the reseed rests on evidence.

3. **Chair correction: the changed-battle count at the final head is 20, not 22.** (Qwen; chair-checked CONFIRMED from the saved-results manifests.) Step 1 changed 20 distinct battles; steps 2 and 3 re-changed battles already in that 20 (t_heg_totalinterdiction; s24 and t7a_flightcast). Each step counts against the previous manifest, so summing the steps double counts. The blind leg's finding and the pack's gloss said 22; both are corrected in the job record. Any follow-up quoting a blast radius should quote 20.

4. **The bot's fallback turn only ever tries one direction.** (DeepSeek, OBSERVED in the diff.) battle_api.gd _ai_activate: `if not canAny and R.canRotate(u) and R.turnRoom(u, 1): rotate(u["id"], 1)`. With turnRoom now footprint-aware, a two-hex ship boxed on the right but free on the left ends its activation unturned. Follow-up: try -1 as well before giving up.

5. **_bowOpen is a deliberate asymmetry that should be confirmed as intended.** (DeepSeek.) A two-hex ship's bow may cross a friendly ship mid-move (rules.gd _bowOpen), but may not end there and may not swing there on a turn (turnRoom and the end-state gate use full footFits). Wings were removed from the crossable set post-pin (2c3a643e). If the bow is a real hex, the pass-through is a movement rule no other path allows. Confirm the intent or tighten _bowOpen to the end-state rule.

6. **A settle that moves a ship is silent.** (DeepSeek.) settleFoot draws no dice, which is right, but emits nothing when it relocates a ship at setup, deploy or restore; the player picks one hex and gets another, with a different facing. Follow-up: a float or toast on any settle that actually moved a ship, matching the out-loud turn_blocked convention.

7. **Ram reads the bow only; contact on the stern side never rams.** (DeepSeek, design question.) ramInfo and ramSetup both take the bow lead (2c3a643e closed the pin-era mismatch between them), and the test pins "no ram score with the target already against the bow". A target sitting against the stern hex is touching a ship that covers that hex under R497. Recorded for the Board: confirm the bow-only reading is intended, or scan both ends.

8. **The fan rim's outline caches are keyed on range only.** (DeepSeek; drawing only.) battle.gd's _reach_edges, _reach_memo and _reach_ckeys survive across battles in one session, and the playback check clears them by hand before measuring, which would mask a stale outline after a board change. Follow-up: clear them on battle setup, or key them on board identity.

9. **Minor.** (Blind Rey, DeepSeek.) A dead line in two_hex_2501_test.gd `_targeting()`: an `R.los(...)` call under rock terrain whose result is discarded; assert it or delete it. And deploy's placed scan compares hex coordinates by exact float equality where the placed-bow map beside it uses hkey; use hkey for both.

## Checked and cleared at the chair

- Qwen's aim_key aliasing claim: REFUTED. The pin's w is literally 1 (line evade) or 0; the repin adds an even 2*(1+facing), two-hex targets only. Parity keeps the bases apart and every facing is unique.
- Qwen's ram terrain claim: REFUTED. ramInfo (rules.gd:4570-4588) tests the led hex itself every step and returns null on blocking terrain before the unitAt test.
- Qwen's hull_table two_hex isSq claim: latent only. Squadron units carry class "Squadron" and take the craft_length branch before drawn_length is reached, so no caller feeds a squadron to the two_hex path. A one-line defence is optional, not a finding.
- DeepSeek's shooter-side cache question: the named caches are covered. los and hitChance bypass their memos for two-hex pairs, and the AI threat and offense cells key on facing post-pin (2c3a643e). A general grep for any other cache keyed on a shooter's position without facing is a reasonable one-line follow-up, not a blocker.

## Verified holds

- One footprint rule, nothing stored: TWO_HEX_CLS is the six top-tier classes, _fp2 excludes squadrons, and the bow is derived from pivot plus facing wherever it is read. hull_table.gd reads the rules' own list, so the drawing cannot drift from the rules (R490's one shared place).
- Every reader named in the brief goes through the footprint: hdist (nearest hex), angTo (footprint centres), los (any hex pair, per the Board's ruling that ships never block sight), guardMul, ramInfo and ramSetup, treeStepToward, treeDrillMove, treeRotSwap via _swapFits (both footprints, every unit order, tested), computeReach end states, turnRoom and faceOk, deploy's placed-bow map, gravity pull, blinkHexes, legionRiseHex, settleFoot, snapshot restore, battle_api line_blockers, overlay rings, picking and the ghost.
- No two-hex ship ends on a blocked or enemy hex through turn, planned pivot, blink, pull or swap; those paths all gate on footFits. The one gap is finding 1.
- Drawn length matches the footprint exactly: TWO_HEX_LEN = HEX_ACROSS * 2.0 (34.64), foot_shift half a hex, swinging around the stern.
- The tests assert the fixed behaviour, not the pin: two_hex_2501_test.gd is new in this PR, and the _sol_review and _sol_review_2 cases (planned turn versus enemy wing, threat cache equality across facings, reserve revert, bow ram, swap in every order, launch beside either hex, planned-route pivots) would fail on pin-era code.

Not checked by any leg: nothing was run (no Godot, no replay); PASS claims are the PR body's and the commits'. The JS twin's footprint parity is outside the pack. The fan cold-build timing is printed by the playback check but no figure appears in the pack.
