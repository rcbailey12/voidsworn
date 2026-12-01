# Muse review: PR 2623, Chorus death recipe design (R506, issue 2596)

Review of PR 2623 at head 75ef0a0bf861, design contrib/codex/plans/chorus_death_r506_design_1201.md, design pinned to main 89afc1c123f3. Chaired Dec 1 2026 under issue 2632. Legs: blind Rey, DeepSeek (DeepThink on, Search off), Qwen (Qwen4-Max, Thinking on), Grok (Fast), Hydrogen standing in for the Flash seat per Ryan's Nov 29 2026 ruling. All five legs read the same pack. Verdicts: Rey APPROVE WITH CHANGES, DeepSeek REQUEST CHANGES, Qwen APPROVE WITH CHANGES, Grok APPROVE WITH CHANGES, Hydrogen APPROVE WITH CHANGES.

## Verdict: APPROVE WITH CHANGES

The recipe itself is settled and faithful. Every leg confirms the design implements R506 CH-DEATH-C as ruled (torn crimson-umber tissue, yellow-green ichor jets, bone showing, no glowing balls), routes every visible layer through authored atlases per R492 (the per-layer binding check answers the atlas gap the 2587 review flagged for Chorus), removes the debris bypass inside layers/debris.gd before the plate pool setup, moves the palette into a death entry in faction_looks.json, and sequences its gates in the right order (2503 foundation, 11.6 D21_23 proof, layered steps 1 to 3, baseline after 2481 and 2501). No leg found a conflict with R503, R504, R509, R511 or R512. What is missing is not design, it is contract: the shared-file boundary with step 5, two one-line gate statements, and a handful of evidence details. Those are below.

## Blockers

1. BLOCKER, the step 4 and step 5 boundary in fx_weapons.gd is named as coordination but never drawn (Hydrogen blocker; Qwen fix 7; blind Rey fix 3; Qwen fix 6). The design assigns step 4 the hull-contact puff at fx_weapons.gd:2765 and _bio_splat at fx_weapons.gd:3188 on Chorus victims, while step 5 (issue 2628) owns weapon waves in the same file, and Acid Thorn residue routing crosses both. Before either build is queued, the design or the two build briefs together must state: the function boundary between victim hull response and attacker weapon residue in fx_weapons.gd, the merge order for the four shared edit sites (2395, 2537, 2765, 3188), which owner delivers the shared impact file, and what an Acid Thorn hit on a Chorus victim shows (thorn acid, victim rupture, or both, given the shared yellow-green hue). Two parallel builds editing the same sites without that contract is the exact failure the backlog order exists to prevent.

2. BLOCKER, the v1 fallback path has no span or orientation rule (Hydrogen blocker). The design permits building against v1 fallback cuts before the v2 joint-face rollout, with late binding when pieces arrive. On v1 hulls there are no voidsworn_destruct joint faces and no sac anchors, and the design never says how tissue_tear spans two separating v1 cut halves or how ichor_jet orients without a sac normal. Either specify the v1 span and orientation rules, or close the v1 path in the brief and gate step 4 on v2 hulls only. This gates only the v1 and mixed-battle path, not the v2 path.

## Fixes

1. FIX, state the R515 relationship in one line (DeepSeek blocker; Hydrogen fix). Step 4 is Phase 1 work, inside the scope of the R515 playtest gate (phases 0 to 3 plus sound and portraits), and its switch-on already sits behind VS_LAYER_SPLIT. The build brief should say so plainly: step 4 lands as part of the gated phases and does not ship to players outside the R515 exe. The chair records this as a required fix, not a blocker: the gating machinery is already in the design, only the sentence is missing. DeepSeek dissented and would hold the design until the line lands; its dissent is recorded here.

2. FIX, reconcile the death atlas with R511 in one line (Qwen fix 3; DeepSeek fix; Grok fix). State that the Chorus death atlas is baked against the same proved hull version as the Chorus ship rebake (one rebake, not two), or declare it exempt, and add Grok's sentence: this design changes no hull geometry, joint faces or segment labels, so it creates no additional rebake demand.

3. FIX, name the R509 contrast pilot in the evidence (Qwen fix 2; DeepSeek fix; Hydrogen idea). The camera 170 and 26 captures exist; label them as the R509 pilot receipt and record the weakest contrast for wound lip, exposed bone and ichor jets against hull and background, in normal and reduced flashing. Dark tissue on a dark hull is the failure R509 exists to catch.

4. FIX, harden the build brief's gate wording (Qwen fix 1). The brief's Done when should name the blocking receipts: no Chorus layer work starts until 2503 has landed and the Section 11.6 proof has passed on Ryan's PC. "Prerequisites have receipts" is too soft to stop an early start.

5. FIX, make the retired emitters hard fails in the evidence (Grok fix; blind Rey fix; Hydrogen fix). The assertions should name kinds 15, 29 and the old kind 20 central spray as hard fails on an organic victim, assert that the fire layer itself contributes nothing for Chorus victims (the picker still maps fire to ichor as colour), and assert that rupture rows in death_table.json never feed the spark or light keys into additive shaders, point lights or flash counters after their remapping to bone and ichor RGB.

6. FIX, state the wound plume's tint source (blind Rey fix). The design retires the lime family everywhere except fx_ship.gd:3089, where the wound plume is left as "preserve existing wound-plume rules." One line stating what tints the plume closes the last lime path.

7. FIX, settle the kill cue flash (DeepSeek fix). The recipe leaves flash empty, while the Rupture row keeps the large-ship kill cue landing 0.10 s after the break. State whether that cue's flash is preserved as a separate cue or suppressed for Chorus.

8. FIX, relax the bake schedule to match the backlog (DeepSeek fix). Backlog section 1 says bakes do not wait. State that the tissue_tear, ichor_jet and wound lip bakes can start before PRs 2481 and 2501 merge, and only the final baseline and look evidence wait for those merges.

9. FIX, verify the living-hit capture fixture (Hydrogen fix). The evidence table names w_gsentry_deat_hull for the Chorus living-hit capture; the gsentry prefix reads as a Sentry fixture, not a Chorus hull. The chair could not verify the fixture name from the pack. Confirm or replace it before the build's PC capture queue is written.

10. FIX, state the scaling numbers (Hydrogen fix; Qwen fix 5). Give tissue strip counts, ichor emitter counts and debris piece counts per class (small craft, cruiser, multi-hex Bio-Titan, severed boarding umbilical), including the low-quality floor, so "fewer pieces at low quality" is testable.

11. FIX, state the scorch fallback (Qwen fix 4). If the wound-edge atlas is not baked, the scorch layer stays empty for Chorus hits. No code-drawn fallback mark.

12. FIX, mark the tell timings provisional or re-measure them (Qwen fix 8). The 0.35 s, 1.38 s and 2.0 s times to rupture were measured against the v1 cut; the v2 joint-face cut in 2503 changes how the hull splits. Add re-measurement to the 11.6 proof or label the times provisional until then.

13. FIX, verify the palette against column C before acceptance (Grok fix; blind Rey idea; Qwen idea). The ichor tint [0.35, 0.43, 0.055] and the tissue and bone values are first-pass. Require a bake verification pass against the approved CH-DEATH-C column under battle lighting at cameras 170 and 26 before the assets are accepted, and mark the tint provisional in the design text until that pass, with the confirmed pick recorded as a dated Ryan pick.

## Ideas

1. IDEA, note the sound cues (DeepSeek). R492 covers sound as well as visuals. One note that the Chorus hit and death cues are authored and mastered under the sound milestone 2366, with no code-generated wet pop remaining.
2. IDEA, derive tissue and bone from chorus.wound at runtime (Hydrogen), so a later Chorus rebake keeps hit, death and wound interiors colour-locked without duplicated literals.
3. IDEA, name the three layer builders (core, debris, scorch) in the build brief (Grok), and add one low-quality versus default rupture still at camera 170 to the evidence (Grok).
4. IDEA, add a camera 26 readability line for the bone cue (Qwen): at camera 26 the torn gap and bone must still read as a death, not an ordinary scorch mark.
5. IDEA, unit-test the material-resolution helper's unknown-target fallback (Grok), so the established material path cannot regress silently.

## Chair notes

No leg reported a ruling conflict. The two blockers are both build-contract gaps, not recipe problems; the design can be approved once the Board carries them into the step 4 and step 5 build briefs. Issue 2628 (step 5) has no PR yet; blocker 1 should be settled jointly with that plan when it lands.
