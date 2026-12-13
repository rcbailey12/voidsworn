# Neon Look r3 (Delta): Issue 3828 Chorus Review-Bake Fixes (PR 3841)

Commit reviewed: b654e5a0 (code e652805d, branch `claude/project-thread-7n26kh`)

RULEBOOK 6.9a check: Static Blender ship-bake paint-proof stills only; no battle effects, weapon fire, trails, explosions, or code-drawn space shapes are in scope. Every visible hull surface and baked map comes from authored Blender build sheets and Chorus kit parts.

Evidence: 5 delta before/after rows fetched at native size from `b654e5a0:contrib/opus/tools/issue3828/` (main `79b18d49` 512, r2 `1307cf36` 4096, r3 `e652805d` 512, and r3 `e652805d` 4096 at the same camera, studio light, paint proof, not installed; each 2880x760 with four 720x720 panels), inspected with 1:1 native crops: `3828r3_C13_w1_before_after.jpg`, `3828r3_C13_w2_before_after.jpg`, `3828r3_C13_w3_before_after.jpg`, `3828r3_CS1BA2_bow_before_after.jpg`, and `3828r3_CS1BA2_nose_before_after.jpg`; compared against r2 look [look_3828_chorus_r2.md](https://github.com/rcbailey12/voidsworn/blob/neon/issue-3828-look-r2/contrib/neon/reviews/look_3828_chorus_r2.md). Failure crops: [c13_w1_w3_glands_fail.png](look_3828_chorus_r3/c13_w1_w3_glands_fail.png), [cs1ba2_keel_fork_stub_fail.png](look_3828_chorus_r3/cs1ba2_keel_fork_stub_fail.png).

Verdict: FIX FIRST (head b654e5a0, code e652805d)

| Item | Sheet | What to check | Value read | Verdict |
|---|---|---|---|---|
| 1a. C13 gland W1 | `3828r3_C13_w1_before_after.jpg` | Shallow folded tissue bowl with small off-axis throat; no hull clipping or pitch-black void | Inside crater `r=72 px` at r3 4096: lit pink tissue rose `18.2%` -> `43.0%`, but `26.9%` tan dimpled outer nose carapace (avg RGB `91, 81, 67`) still slices cleanly across the upper-right bowl floor, completely hiding the off-axis throat, with `25.4%` (`<20` RGB; `26.9%` `<35` RGB) upper-right dark crescent remaining | Partly fixed (FAIL) |
| 1b. C13 gland W2 | `3828r3_C13_w2_before_after.jpg` | Shallow folded tissue bowl with small off-axis throat; no hull clipping or pitch-black void | Inside crater `r=75 px` at r3 4096: lit folded pink tissue rose `56.6%` -> `75.6%` with crisp organic folds and a clean small off-axis dark throat pore; `<20` RGB dropped `38.0%` -> `20.1%` (`21.4%` `<35` RGB), reading cleanly as modest natural lower-right lip cast shadow; zero clipping | Fixed (PASS) |
| 1c. C13 gland W3 (incl. worker soft spot) | `3828r3_C13_w3_before_after.jpg` | Shallow folded tissue bowl with small off-axis throat; upper-right rim shadow reads as tissue not void; r2 clipping pore/wedges cleared | Inside crater `r=75 px` at r3 4096: lit pink tissue rose `24.4%` -> `47.1%` (lower-right now lit), but upper-right rim shadow still crushes `39.9%` (`<20` RGB; `42.2%` `<35` RGB, median RGB `14, 8, 7`, p90 max `16`) to a featureless black crescent reading as a void; foreign geometry from r2 is still clipping inside the opening (stray pale pore rim at 1 o'clock, straight flat tan strip 1:30-3:00, sharp tan ridge at 7-8 o'clock, tan wedge at 9:30, dark notch at 11 o'clock) | Partly fixed (FAIL) |
| 2. CS1BA2 keel-to-fork join | `3828r3_CS1BA2_nose_before_after.jpg`, `3828r3_CS1BA2_bow_before_after.jpg` | Keel rises into fork roots as one continuous bone (no butt join, stub, or gap) | Bare-skin gap from r2 is closed, but `CS_spine` runs to `n=0.40` at half width while `CS_fork_p/s` already diverge from `n=0.36`, leaving a blunt flat-capped keel stub protruding inside the V-crotch (visible at both 1:1 close-up and bow scale) plus sharp mesh-overlap creases where the two fork roots emerge | Partly fixed (FAIL) |
| 3. CS1BA2 pore rims | `3828r3_CS1BA2_nose_before_after.jpg`, `3828r3_CS1BA2_bow_before_after.jpg` | Sense pores read with round rims, not hex nuts | All 840 new flank/belly sense pores (and 240 bladder pores) changed from `n=6` hex nuts to smooth round `n=11` rings and read cleanly at 1:1; only the 12 larger pre-existing `main` bow-ridge pores (`n=7`) still show flat 7-sided rims beside the round ones | Partly fixed (non-blocking) |
| 4. Yellow/ichor and white-bone regression check | All 5 r3 4096 panels | Zero bright yellow or green-yellow ichor; warm weathered bone, never white | `0` bright yellow and `0` green-yellow ichor pixels across all 5 r3 4096 panels; `>220` pixels are `0.014%` to `0.122%` (wet specular glints only); CS1BA2 keel/fork bone stays warm weathered tan-ochre | Fixed (PASS) |

### Detailed delta notes

1. **C13 gland W2 is Fixed (PASS), but W1 and W3 remain Partly fixed (FAIL)** ([c13_w1_w3_glands_fail.png](look_3828_chorus_r3/c13_w1_w3_glands_fail.png)):
   - **W2:** Raising the folded bowl worked cleanly. At 4096, `75.6%` of the opening shows detailed wet folded tissue drawing into a small off-axis dark throat pore, with only a modest natural lip shadow (`20.1%` `<20` RGB) tucked under the lower-right rim.
   - **W1:** Raising the bowl increased visible pink tissue from `18.2%` to `43.0%`, but the dimpled tan outer nose carapace still pokes straight through `26.9%` of the upper-right bowl floor along a hard diagonal clipping seam, hiding the off-axis throat completely and leaving a `25.4%` `<20` RGB upper-right dark crescent. Clear the nose hull intrusion (or raise/recess W1's mount relative to the nose bulb) so the full bowl floor and throat are unobstructed living tissue.
   - **W3 (including worker's soft spot):** Two blockers remain. First, the worker's soft spot holds as a real defect: under studio key light, `39.9%` of the opening (`<20` RGB; `42.2%` `<35` RGB, median RGB `14, 8, 7`, 90th-percentile max `16`) crushes to pitch black with zero readable tissue folds, so it still reads as a dark void crescent (slightly larger than r2's failing W2 void). Second, the r2-flagged foreign geometry clipping inside W3 was not removed: the stray pale tubular pore rim at 1 o'clock, the straight flat tan strip running from 1:30 to 3:00, the sharp tan ridge cutting across the lower-left tissue at 7 to 8 o'clock, the small tan wedge at 9:30, and the dark polygonal pit at 11 o'clock all still intrude inside the crater mouth. Clear those intersecting hull/pore/scute meshes from W3's opening and shallow/tilt the upper-right bowl wall so it catches readable light instead of crushing to black.

2. **CS1BA2 keel-to-fork join is Partly fixed (FAIL)** ([cs1ba2_keel_fork_stub_fail.png](look_3828_chorus_r3/cs1ba2_keel_fork_stub_fail.png)):
   - Keeping the keel proud of the skin closed r2's bare-carapace gap. However, because `CS_spine` continues out to `n=0.40` keeping half its width (`env >= 0.5`) after `CS_fork_p/s` already split apart at `n=0.36`, the keel's blunt flat end cap pokes past the fork roots right into the middle of the V-crotch like a chopped-off tongue. At 1:1 close-up, the two smooth fork tubes also form sharp overlapping mesh-intersection creases where they emerge from the grooved keel flanks. Taper and terminate `CS_spine` cleanly inside the fork bifurcation around `n=0.36` to `0.37` (or blend the keel width smoothly into the two diverging fork roots) so keel and fork read as one continuous grown bone with no protruding blunt cap.

3. **CS1BA2 pore rims (Partly fixed, non-blocking):**
   - All 840 new flank/belly sense pores and 240 bladder pores are now smooth round `n=11` rings, fully resolving r2's dense hex-nut cluster nit. Only the 12 larger pre-existing `main` bow-ridge pores (`chorus_CS1BA2.py`, `n=7`) still show flat 7-sided rims; because they are roughly twice the diameter of the new round pores, consider bumping those 12 from `n=7` to `n=11` in the same `chorus_CS1BA2.py` pass for the keel stub.

## Ryan's bar

### All visuals

- 1. FAIL: C13 W1's tan nose carapace slicing straight across the gland floor (`26.9%`) and hiding the throat, C13 W3's `39.9%` pitch-black upper-right crescent plus clipping stray pore and tan wedges, and CS1BA2's blunt keel end-stub protruding inside the bow fork V still break realistic organic fidelity; C13 W2's shallow folded bowl and CS1BA2's round `n=11` flank pores are solid wins (R523).
- 4. FAIL: C13 W3 still leaves a `39.9%` pitch-black (`<20` RGB, median `14, 8, 7`) upper-right void crescent with no readable tissue folds, and W1's bowl floor is cut across by outer nose carapace instead of continuous living gland tissue (`3828r3_C13_w1_before_after.jpg`, `3828r3_C13_w3_before_after.jpg`) (R209).
- 5. PASS: Static rest-pose stage 5 cloud bake paint-proof stills only; no hit or explosion frames are in scope here (R186).
- 7. FAIL: CS1BA2's keel overshoots the fork split as a blunt flat-capped stub poking into the V-crotch with sharp fork-root overlap seams (`3828r3_CS1BA2_nose_before_after.jpg`), outer nose skin slices through C13 W1's floor (`3828r3_C13_w1_before_after.jpg`), and a stray pale pore plus flat tan strips/wedges still clip inside C13 W3 (`3828r3_C13_w3_before_after.jpg`) (R558).
- 12. PASS: Ship proportions, weapon slots, and silhouettes remain unchanged across the Chorus hulls (R247).
- 14. FAIL: Zooming in at 1:1 on the r3 4096 renders immediately exposes W1's nose-hull floor clip, W3's dark upper-right crescent and clipping stray pore/wedges, and CS1BA2's blunt keel cap poking between the bow fork arms (R509).

### Ships

- 8. PASS: At 4096, C13 W2's folded wet gland bowl, C13's outer carapace scutes, and CS1BA2's gill lamellae, shoulder grain seams, round `n=11` sense pores, and veins deliver genuine cut-in detail (`C13` `0.067` and `CS1BA2` `0.068` albedo contrast) (R549).
- 9. PASS: Chorus grown-armour identity holds cleanly across C13 and CS1BA2 with warm weathered tan-ochre bone and zero yellow/green-yellow ichor (R151).
- 10. PASS: Both hulls read as organic void bio-warships, not wet-navy hulls (R185).
- 11. FAIL: While C13 W2 now reads cleanly as a living spine-gland muzzle, W1 is still cut across by the nose hull (hiding its throat) and W3 still reads as a `39.9%` black crescent with a stray pore and tan wedges clipping inside the muzzle (`3828r3_C13_w1_before_after.jpg`, `3828r3_C13_w3_before_after.jpg`) (R241).

### Effects

- n/a

### Sound and screens

- n/a
