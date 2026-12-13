# Neon Look r1: Issue 3828 Chorus Review-Bake Fixes (PR 3841)

Commit reviewed: 52443263 (tools final 4830b96a, branch `claude/project-thread-7n26kh`)

Evidence: 9 before/after 512 px proxy paint-proof sheets fetched from `52443263:contrib/opus/tools/issue3828/` (`3828_C10_side_s_before_after.jpg`, `3828_C11_side_s_before_after.jpg`, `3828_C12_maw_before_after.jpg`, `3828_C12_side_s_before_after.jpg`, `3828_C13_side_s_before_after.jpg`, `3828_C13_w2_before_after.jpg`, `3828_C14_below_before_after.jpg`, `3828_CS1BA2_bow_before_after.jpg`, `3828_CS1BA2_top_before_after.jpg`), studio light, not installed; plus existing C11 (`B21_11`) bow reference (`fleet_review_1213_chorus/chorus_C11/contact.png`, `bow_blink.gif`, `docs/shots/issue-3018/3018r1_B21_11_whole_bow_before_after.png`). Failure crops: [c13_w2_crater_floor_fail.png](look_3828_chorus_r1/c13_w2_crater_floor_fail.png), [cs1ba2_keel_nubs_fail.png](look_3828_chorus_r1/cs1ba2_keel_nubs_fail.png).

Verdict: FIX FIRST (commit 52443263, tools 4830b96a)

1. **Yellow crosshair, flecks and rings (C10 to C14): PASS.** Every bright yellow crosshair line, stern veil spoke, flank seam fleck, and belly ring is completely gone across all five ships (`3828_C10_side_s_before_after.jpg`, `3828_C11_side_s_before_after.jpg`, `3828_C12_maw_before_after.jpg`, `3828_C12_side_s_before_after.jpg`, `3828_C13_side_s_before_after.jpg`, `3828_C13_w2_before_after.jpg`, `3828_C14_below_before_after.jpg`). Pixel checks on the AFTER halves show zero residual yellow pixels on C10, C11, C12, C13, and C14; none remain on any ship, and the stern veil ribs and belly sac sockets now read cleanly as dark sinew and hide.

2. **C12 maw flesh lobes: PASS.** In `3828_C12_maw_before_after.jpg`, removing the glowing yellow ring and drawing the mouth inward with seven uneven reddish-brown flesh lobes (`mawlobe0..6`) solves Ryan's ask: it no longer reads as a comical perfect circle mouth. The inner opening is now asymmetric and visibly narrowed while keeping the firing lane clear; as a non-blocking polish note, the seven lobes still sit slightly as discrete smooth pads inside the outer rim with a couple of inner tooth tips clipping the lower-left lobes, which could be fused tighter if the worker is already editing `parts.py`.

3. **C13 W1 to W3 crater floors: FAIL.** In `3828_C13_w2_before_after.jpg` (only W2 is shown from above; W1 and W3 share the same `style='gland'` builder), the crater floor still does not read as wet folded tissue with a dark pore. The new `craterf` mound (`0.40 r`) is too small and too deep inside the `0.64` to `0.88 r` crater cup, leaving a wide smooth clay pit wall and a large pitch-black shadow crescent around it; dead center, the seven straight radial `craterw` tubes converge on a flat `pore` cap that catches overhead specular as a bright pale dot, reading as a tiny 7-spoke star-button dropped into a dark hole ([c13_w2_crater_floor_fail.png](look_3828_chorus_r1/c13_w2_crater_floor_fail.png)). Widen and raise the folded tissue floor to meet the crater wall organically and replace the bright flat cap and 7 symmetrical spokes with an uneven sunken dark funnel pore before the 4096 rebake.

4. **CS1BA2 sphincter knot and keel: MIXED (knot and gill hide PASS, keel FAIL).** In `3828_CS1BA2_bow_before_after.jpg` and `3828_CS1BA2_top_before_after.jpg`, the mechanical spoked wagon-wheels are gone and replaced by closed, organic reddish-brown puckered sphincter knots, and the flat amber gill stripes are gone and replaced by dark wet hide matching the bladder skin. The dorsal keel is lower and wider than the old dowel in `bow`, but in `top` it still reads as a smooth, untextured tan sine-beaded strip laid on top of the patterned carapace, with six short horizontal `CS_spine_growth` bars perched across the crown like little rectangular staples and a blunt butt join into the straight bow fork tubes ([cs1ba2_keel_nubs_fail.png](look_3828_chorus_r1/cs1ba2_keel_nubs_fail.png)). Drop the six transverse staple-ticks (or blend them lengthwise into organic irregular bone ridges), break up the uniform sine beading, and give the keel cut-in bone grain/sculpted seams before the 4096 rebake.

5. **C11 flat orange discs deep in its twin throats: FINE (not a blocker).** Checked against `3828_C11_side_s_before_after.jpg`, `fleet_review_1213_chorus/chorus_C11/contact.png` (`hero`, `hero_s`, `battle`), `bow_blink.gif`, and `docs/shots/issue-3018/3018r1_B21_11_whole_bow_before_after.png`. Because PR 3841 already stripped the glowing bore-wrinkle spokes (`borew` to `tissue`) from shared `spinal()`, and the `maw_amber` glands (`0.45 r` at `0.42 L`) were already shrunk and recessed deep inside C11's dark twin throats under the locked `B21_11` look, they read at battle and 3/4 hero cameras as a muted deep internal throat glow matching the approved concept art rather than a flat sign at the mouth. Leave them as-is; do not reopen `B21_11` or block PR 3841 over them.

## Ryan's bar

### All visuals

- 1. FAIL: C13 W2's small bright-centered 7-spoke star-button inside a smooth pit (`3828_C13_w2_before_after.jpg`) and CS1BA2's smooth uniform sine-beaded keel with cross-staples (`3828_CS1BA2_top_before_after.jpg`) break realistic organic fidelity; yellow removal on C10 to C14, C12 maw lobes, and CS1BA2 sphincter/hide valleys are strong gains (R523).
- 4. FAIL: C13 W2's `0.40 r` crater mound leaves a wide pitch-black crescent void and smooth empty pit wall around it instead of filling the crater floor with living tissue (`3828_C13_w2_before_after.jpg`) (R209).
- 5. PASS: Static rest-pose 512 px proxy paint-proof renders only; no hit or explosion frames are in scope here (R186).
- 7. FAIL: C13 W2's tiny 7-spoke button sits like a separate plug inside a smooth clay bowl (`3828_C13_w2_before_after.jpg`), and CS1BA2's six horizontal `CS_spine_growth` ticks and blunt bow-fork seam read as tacked-on parts over the smooth tan keel (`3828_CS1BA2_top_before_after.jpg`, `3828_CS1BA2_bow_before_after.jpg`) (R558).
- 12. PASS: Ship proportions, slots, and silhouettes remain unchanged across all six Chorus hulls (R247).
- 14. FAIL: Zooming in immediately exposes C13 W2's bright pale center dot, 7 radial spokes, and remaining black crescent void (`3828_C13_w2_before_after.jpg`), plus CS1BA2's smooth beaded keel and transverse staple bars (`3828_CS1BA2_top_before_after.jpg`) (R509).

### Ships

- 8. FAIL: Even allowing for 512 px proxy maps, C13 W2's inner pit wall and CS1BA2's dorsal keel lack organic cut-in relief compared to the sculpted carapace around them (`3828_C13_w2_before_after.jpg`, `3828_CS1BA2_top_before_after.jpg`) (R549).
- 9. PASS: Removing the mechanical wagon wheels, amber paint stripes, and neon-yellow lines/flecks strengthens Chorus grown-armour faction identity across C10 to C14 and CS1BA2 (R151).
- 10. PASS: All six hulls read as organic void bio-warships, not wet-navy hulls (R185).
- 11. FAIL: C13 dorsal spine glands (W1 to W3 via shared `style='gland'`) still read as a tiny bright-centered star-button inside a dark cavity rather than cohesive living weapon tissue (`3828_C13_w2_before_after.jpg`); C12 bow maw and C11 twin throats pass (R241).

### Effects

- n/a

### Sound and screens

- n/a
