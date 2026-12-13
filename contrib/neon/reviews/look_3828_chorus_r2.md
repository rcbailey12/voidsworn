# Neon Look r2 (Delta): Issue 3828 Chorus Review-Bake Fixes (PR 3841)

Commit reviewed: 4c6b090a (code 1307cf36, branch `claude/project-thread-7n26kh`)

RULEBOOK 6.9a check: Static Blender ship-bake paint-proof stills only; no battle effects, weapon fire, trails, explosions, or code-drawn space shapes are in scope. Every visible hull surface and baked map comes from authored Blender build sheets and Chorus kit parts.

Evidence: 6 delta before/after rows fetched at native size from `4c6b090a:contrib/opus/tools/issue3828/` (main `79b18d49` 512, r1 `52443263` 512, r2 `1307cf36` 512, and r2 `1307cf36` 4096 at the same camera, studio light, paint proof, not installed): `3828r2_C13_w1_before_after.jpg` (2880x760), `3828r2_C13_w2_before_after.jpg` (2880x760), `3828r2_C13_w3_before_after.jpg` (2880x760), `3828r2_CS1BA2_bow_before_after.jpg` (2160x760), `3828r2_CS1BA2_keel_before_after.jpg` (2880x760), `3828r2_CS1BA2_top_before_after.jpg` (5760x760); plus the 9 r1 512 px sheets (`3828_C10_side_s_before_after.jpg` through `3828_CS1BA2_top_before_after.jpg`) and r1 look [look_3828_chorus_r1.md](look_3828_chorus_r1.md). Failure crops: [c13_glands_w1_w2_w3_fail.png](look_3828_chorus_r2/c13_glands_w1_w2_w3_fail.png), [cs1ba2_bow_fork_gap_fail.png](look_3828_chorus_r2/cs1ba2_bow_fork_gap_fail.png).

Verdict: FIX FIRST (head 4c6b090a, code 1307cf36)

| Item | Sheet | What to check | Value read | Verdict |
|---|---|---|---|---|
| 1a. C13 gland W1 | `3828r2_C13_w1_before_after.jpg` | Folded tissue lining to floor; no bare wall, shadow crescent, cap, or spokes | Center `r=75 px` circle at r2 4096: `42.7%` tan nose hull carapace (avg RGB `89, 77, 64`), `28.9%` pitch-black (`<20` RGB) upper-right shadow crescent, only `16.4%` pink tissue rim; cap/spokes absent | Not fixed (FAIL) |
| 1b. C13 gland W2 | `3828r2_C13_w2_before_after.jpg` | Folded tissue lining to floor; no bare wall, shadow crescent, cap, or spokes | Bright cap and 7 spokes gone; lit upper-left half (`55.9%`) shows wet folded tissue to rim; lower-right `36.9%` (`<20` RGB; `40.4%` `<35` RGB) remains a wide pitch-black shadow crescent with a small pale funnel lip at the shadow edge | Partly fixed (FAIL) |
| 1c. C13 gland W3 | `3828r2_C13_w3_before_after.jpg` | Folded tissue lining to floor; no bare wall, shadow crescent, cap, or spokes | Spokes gone; `65.2%` (`<20` RGB; `66.5%` `<35` RGB) remains a pitch-black void, only `20.8%` folded tissue sliver on the left, plus flat tan polygon wedges clipping at 2, 5, 7-8, and 10 o'clock and a stray pale pore rim at 1 o'clock | Partly fixed (FAIL) |
| 2a. CS1BA2 keel vertebrae and grain seams | `3828r2_CS1BA2_top_before_after.jpg`, `3828r2_CS1BA2_keel_before_after.jpg` | Uneven vertebrae with cut-in grain seams (no uniform sine beading) | Uniform sine beading gone; uneven organic swells along a gently meandering keel with dark longitudinal shoulder grain seams (`CS_spine_grain`); crown center stays slightly smoother than the flank carapace | Fixed (PASS) |
| 2b. CS1BA2 bow fork join | `3828r2_CS1BA2_keel_before_after.jpg`, `3828r2_CS1BA2_top_before_after.jpg`, `3828r2_CS1BA2_bow_before_after.jpg` | Fork grown continuously from the keel tip (no butt join or gap) | Keel envelope drops to zero early while sunk `-U(0.003)`, submerging beneath the skin before `n=0.37`; a clear gap of bare brown carapace and a dark stripe separates the submerged keel tip from the detached V-tip of `CS_fork_p/s` | Not fixed (FAIL) |
| 2c. CS1BA2 keel crossbars | `3828r2_CS1BA2_top_before_after.jpg`, `3828r2_CS1BA2_keel_before_after.jpg` | Six transverse staples replaced by low ridges | All six cross-staples gone; replaced by six low tapered lengthwise bone ridges along the keel's flanks (`CS_spine_growth`) | Fixed (PASS) |
| 3. No white bone, no bright green-yellow ichor (Ryan, Dec 3) | All 6 r2 sheets (`r2 512` and `r2 4096`) and 6 r1 AFTER sheets | Zero bright green-yellow ichor pixels; warm weathered bone, never white | `0` bright yellow and `0` green-yellow ichor pixels across all r2 panels (down from `10` yellow in `C13_w1 main`). Bone avg RGB: CS1BA2 keel `(138, 122, 103)`, fork `(84, 73, 62)`, C13 W2 lip `(152, 139, 119)`; overhead `CS1BA2_top` r2 4096 has only `8/318,888` pixels `>205` (wet specular glints only) | Fixed (PASS) |
| 4a. Albedo numbers vs pictures (C13, CS1BA2) | `3828r2_CS1BA2_top/keel/bow_before_after.jpg`, `3828r2_C13_w1/w2/w3_before_after.jpg` | PR body `detail_check` local albedo contrast (`CS1BA2` `0.043` -> `0.067`, `C13` `0.067`) matches rendered detail | Matches pictures. Rendered local contrast (`locC`, `r=3` box) on `CS1BA2_top` rises `+59%` (`0.069` r1 512 -> `0.097` r2 512 -> `0.110` r2 4096), `keel` `+53%` (`0.076` -> `0.116`), `bow` `+47%` (`0.090` -> `0.132`), matching the PR's `+56%` lift from gill lamellae/slits, pores, and veins. `C13` r2 4096 `locC` (`0.078` to `0.103`, mean `0.091`) matches its `0.067` parity with CS1BA2 | Match (PASS) |
| 4b. Albedo numbers vs pictures (C10, C11, C12, C14) | r1 512 sheets (`3828_C10/C11/C12/C14_*_before_after.jpg`) | PR body 4096 numbers (`C10` `0.069`, `C11` `0.073`, `C12` `0.069`, `C14` `0.070`) vs linked shots | No mismatch observed; these four ships did not change after `4830b96a` and their r1 512 sheets show consistent Chorus surface grain with no flat clay regression, though no 4096 sheets are linked for them in the PR body | No mismatch (512 only) |

### Detailed delta notes

1. **C13 glands W1, W2, and W3 (Partly fixed, FAIL):** Removing the bright flat pore cap and seven radial spokes fixed the r1 star-button defect, and W2's lit upper-left half now reads as wet folded tissue meeting the inner wall at 4096. However, all three glands still fail the full lining bar ([c13_glands_w1_w2_w3_fail.png](look_3828_chorus_r2/c13_glands_w1_w2_w3_fail.png)). In W1, the nose bulb's tan dimpled hull carapace cuts straight across the crater floor (`42.7%` tan skin) and leaves a `28.9%` black shadow crescent along the upper-right wall, hiding the new tissue floor and throat entirely. In W2, sinking `craterf` down to `L - r * 1.00` (and `craterp` to `L - r * 1.26`) inside the tall lip still leaves a wide pitch-black shadow crescent covering `36.9%` of the crater opening on the lower right. In W3, `65.2%` of the crater interior is still pitch-black shadow, with flat tan hull/part wedges clipping through the inner bowl at 2, 5, 7-8, and 10 o'clock and a stray pale hollow pore rim protruding at 1 o'clock inside the hole. Raise the folded tissue floor shallower inside the cup so light reaches across the bowl without a heavy black crescent, and clear the hull and pore intersections inside W1 and W3 before rebake.

2. **CS1BA2 keel, grain seams, bow fork, and crossbars (Partly fixed, FAIL):** Uneven vertebrae, longitudinal shoulder grain seams, and the conversion of the six cross-staples into low lengthwise flank ridges are all fixed, and the new gill lamellae and dark wet slits in the bladder valleys read well at 4096. The bow fork join is not fixed ([cs1ba2_bow_fork_gap_fail.png](look_3828_chorus_r2/cs1ba2_bow_fork_gap_fail.png)): because `CS_spine` is sunk `-U(0.003)` and its width envelope hits zero early around 93% of keel length, the keel dives beneath the hull skin ahead of `n=0.37`, leaving a clear gap of bare brown carapace before the detached V-tip of `CS_fork_p/s` starts on top of the nose. Extend and keep the keel's bow taper proud of the skin until it merges smoothly into the fork's root so keel and fork read as one continuous bone. Non-blocking polish note: on the forward flanks (`3828r2_CS1BA2_keel_before_after.jpg`), some clusters of the 840 new `n=6` sense pores bunch tightly into raised hexagonal rings that read slightly like mini hex-nuts/barnacles at close zoom; spacing or softening their rims would further improve the close-up read.

3. **No white bone and no bright green-yellow ichor (Fixed, PASS):** Zero bright yellow or green-yellow ichor pixels remain on any r2 panel or r1 AFTER panel, and all bone surfaces stay in warm weathered tan-ochre rather than white.

4. **Albedo numbers against pictures (Match):** CS1BA2's `+56%` atlas albedo lift (`0.043` -> `0.067`) is visually and numerically backed by the `+47%` to `+59%` jump in rendered local luminance contrast across `top`, `keel`, and `bow`, driven by the real 3D gill lamellae/slits, sense pores, and branching veins. C13's `0.067` matches its crisp 4096 scute and tissue grain. C10 (`0.069`), C11 (`0.073`), C12 (`0.069`), and C14 (`0.070`) have no 4096 stills linked in the PR body, only r1 512 proxy shots, which show no contradiction.

5. **Other r1 defects remaining:** None. Every r1 PASS item holds: all yellow crosshair lines, stern veil spokes, flank seam flecks, and belly rings stay gone across C10 to C14; C12's seven asymmetric maw flesh lobes stay intact; CS1BA2's closed puckered sphincter knots and dark hide gill valleys hold (and improved with lamellae); and C11's recessed twin-throat amber discs remain non-blocking as called in r1.

## Ryan's bar

### All visuals

- 1. FAIL: C13 W1's hull-cut crater floor, W2/W3's remaining black shadow crescents (`36.9%` and `65.2%` `<20` RGB) with flat polygon wedges and a stray pore clipping inside W3, and CS1BA2's bare-skin gap ahead of its detached bow fork still break realistic organic fidelity; uneven keel vertebrae, shoulder grain seams, flank ridges, gill lamellae, and zero yellow/white-bone are strong gains (R523).
- 4. FAIL: C13 W2 (`36.9%` `<20` RGB) and W3 (`65.2%` `<20` RGB) still leave large pitch-black shadow crescents inside the crater bowls, and W1's crater floor is blocked by outer nose carapace instead of living gland tissue (`3828r2_C13_w1/w2/w3_before_after.jpg`) (R209).
- 5. PASS: Static rest-pose stage 5 cloud bake paint-proof stills only; no hit or explosion frames are in scope here (R186).
- 7. FAIL: CS1BA2's dorsal keel submerges under the hull skin ahead of `CS_fork_p/s`, leaving a bare-skin gap before the detached V-shaped fork starts (`3828r2_CS1BA2_keel_before_after.jpg`, `3828r2_CS1BA2_top_before_after.jpg`), and flat tan wedges plus a stray pale pore clip inside C13 W3's crater bowl (`3828r2_C13_w3_before_after.jpg`) (R558).
- 12. PASS: Ship proportions, weapon slots, and silhouettes remain unchanged across all six Chorus hulls (R247).
- 14. FAIL: Zooming in at 1:1 on the 4096 r2 renders immediately exposes W1's nose-carapace floor cut, W2's lower-right black crescent, W3's black void with clipping wedges and stray pore, and CS1BA2's bare-skin gap between keel tip and bow fork (R509).

### Ships

- 8. PASS: At 4096, CS1BA2's cut-in gill lamellae and dark slits, longitudinal shoulder bone-grain seams, sense pores, and vein net (`0.067` albedo contrast) plus C13's sculpted outer carapace scutes and W2's lit folded gland tissue (`0.067` albedo contrast) deliver genuine cut-in detail without flat clay paint (R549).
- 9. PASS: Chorus grown-armour faction identity holds cleanly across C10 to C14 and CS1BA2, with warm weathered tan-ochre bone and zero neon yellow ichor (R151).
- 10. PASS: All six hulls read as organic void bio-warships, not wet-navy hulls (R185).
- 11. FAIL: C13 prow and dorsal spine glands (W1 to W3) still do not read cleanly as living weapon muzzles from above: W1 is cut across by the nose hull, W2 keeps a `36.9%` black shadow crescent, and W3 keeps a `65.2%` black void with clipping polygons and a stray pore inside the opening (`3828r2_C13_w1/w2/w3_before_after.jpg`) (R241).

### Effects

- n/a

### Sound and screens

- n/a
