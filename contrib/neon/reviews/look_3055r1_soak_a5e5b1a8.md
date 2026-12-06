# Neon Look Review: Kept Battle Stage Soak (Issue #3055, Run 1)

**Verdict: PASS**

Battle 4 on the kept battle stage looks the same as Battle 1 at both cam 26 and cam 170. No stale effects, debris, wrecks, extra lights, hull wounds, scorch marks, sky drift, or missing or doubled effects or UI appear on the reused stage. Every pixel difference between Battle 1 and Battle 4 comes from live animation phase or per-battle hail text.

## Source Checked

- Relay repo and branch: `rcbailey12/voidsworn-relay`, branch `pc-out-3055r1`, commit `a5e5b1a8e32e70d1a1d725f340e65edb0855e3e3`
- Folder: `stageclock_20261206_r1_c0531b32` (PR 3079, game commit `c0531b3219da861ddd9715d15e1e15ab258b4b75`)
- Context read: `README_pc.md`, `loadclock_stage/soak.md`, `loadclock_stage/soak_console.txt`, provenance JSON files
- Pictures inspected at native 2560x1440:
  - `loadclock_stage/soak_b1_c26.png` vs `loadclock_stage/soak_b4_c26.png`
  - `loadclock_stage/soak_b1_c170.png` vs `loadclock_stage/soak_b4_c170.png`
- Side-by-side native 1:1 proof crops saved beside this review:
  - `contrib/neon/reviews/look_3055r1_soak_a5e5b1a8_crop_1.png` (cam 26 Destroyer 3 hull, turrets, nameplate, and engine plume)
  - `contrib/neon/reviews/look_3055r1_soak_a5e5b1a8_crop_2.png` (cam 170 player fleet, selection ring, footprint rings, stems, pip cards, and hex grid)
  - `contrib/neon/reviews/look_3055r1_soak_a5e5b1a8_crop_3.png` (cam 170 ion storm clouds and active lightning moment)

## Problems Found

None. Zero kept-stage defects at cam 26 or cam 170.

## Expected Per-Battle and Moment-Captured Differences (Harmless)

Every pixel cluster with `max |B4 - B1| >= 20` (excluding the bottom-left provenance stamp `(0, 1342)-(504, 1440)`) was inspected at native size and mapped to normal live animation or per-battle setup:

1. **Ship idle station-keeping bob and sway phase (`soak_b1_c26.png` vs `soak_b4_c26.png`; `crop_1.png`):**
   - Center `Destroyer 3` `(768, 688)-(1936, 1008)`, upper-right Corsair hull `(2112, 128)-(2560, 320)`, and top-center Corsair hull edge `(1312, 0)-(1520, 48)` sit slightly shifted relative to Battle 1 (about 8 to 20 px at cam 26), while the camera, stars, UI, and purple elevation stems stay locked to the exact same pixels.
   - Cause: each ship runs `ship_view.gd` idle bob and wander with a random `bob_seed`, and Battle 1 and Battle 4 are captured at different elapsed phases. The same minor bob phase difference appears on `Long Watch`, `Pale Sentinel`, and `Oath Flame` at cam 170 `(180, 490)-(920, 910)`.
2. **Engine plume animation instant (`crop_1.png`, `(1680, 750)-(1940, 910)`):**
   - `Destroyer 3`'s twin exhaust ribbon is caught at a different scroll phase in Battle 4, with the same warm amber-orange brightness, length, and transparency. All three player ships at cam 170 also show normal live stern plumes.
3. **Ion storm drift and active lightning flash (`soak_b1_c170.png` vs `soak_b4_c170.png`; `crop_3.png`, `(1480, 310)-(2380, 820)`):**
   - Battle 4 catches three active lightning arcs inside the right-hand ion storm along with the local cyan cloud-scatter glow around them (`ion_storm.gd` `flashes[i]` scatter), and the storm strata and rose/orange nebula wisps have drifted to a different `gas_time` phase. No doubled cloud layers or stale flashes appear outside the storm footprint.
4. **Breathing selection ring on `Long Watch` (`crop_2.png`, `(520, 620)-(710, 730)`):**
   - The ember selection ring breathes in radius (`battle.gd` `_breathe_ring`: `1.0 + 0.07 * sin(game_t * 4.0)`), caught near its wider phase in Battle 1 (85.5 px vertical span) and tighter phase in Battle 4 (75 px vertical span). Where the tighter ring crosses the bright blue hex border, alpha blending over the blue line makes it look slightly paler; over dark space the RGB values match Battle 1.
5. **Move-area hex border scan wave (`soak_b1_c170.png` vs `soak_b4_c170.png`, `(0, 360)-(1500, 1120)`):**
   - The diagonal bright pulse along the reachable-hex boundary (`board.gd` `sin(dot(wp.xz, vec2(0.018, 0.03)) - TIME * 0.9)`) sits across the lower-right edge in Battle 1 and the upper-left edge in Battle 4.
6. **Backdrop asteroid spin and planet cloud rotation (both cams):**
   - Every asteroid stays at the same screen center and scale, rotated to a different tumble angle. The top-left blue planet `(0, 0)-(660, 440)` keeps the exact same position, size, limb glow, and lighting, with its cloud bands rotated slightly.
7. **Random Admiral Roderic Vex hail line (both cams):**
   - Top-left Hail card `(144, 288)-(592, 320)` and lower-right Log box `(2016, 976)-(2496, 1008)` show a different random opening line in Battle 4 ("Keep moving, keep angled, and don't giv...") than in Battle 1 ("Hullbreaker raiders prowling the lane! W...").

## What Matches

- **Global lighting, exposure, and backdrop parity:** Quiet background pixels (`|B4 - B1| < 5`) cover 91.91% of the cam 26 frame (signed mean `-0.006` RGB levels) and 83.91% of the cam 170 frame (signed mean `+0.003` RGB levels). Star positions and brightness match pixel-for-pixel. No doubled sun or fill light, no exposure shift, and no lingering bloom or screen tint.
- **Hull surfaces, paint, and damage state (`crop_1.png`, `crop_2.png`):** `Destroyer 3` and the upper-right Corsair ship at cam 26, and `Long Watch`, `Pale Sentinel`, and `Oath Flame` at cam 170, have clean intact hulls with identical paint patches, metallic/specular shading, turrets, radar dishes, and orange nav lights or radiator glows. Aligning `Destroyer 3`'s hull patch between Battle 1 and Battle 4 gives matching RGB means (`B1 [85.5, 56.3, 48.3]` vs `B4 [86.1, 56.7, 48.7]`). Zero leftover scorch, breaches, wounds, fire, or smoke.
- **No leftover battle objects:** Zero stray wrecks, drifting hull fragments, muzzle flashes, projectiles, or stuck shield bubbles anywhere in either frame.
- **Effects, glows, and shields:** Engine plumes are single and intact on every visible ship (`Destroyer 3` at cam 26; all three Sunward ships at cam 170). Shield and hull bars read full (`15 / 15` on `Destroyer 3`; `40 / 40` shield and `135 / 135` hull on `Long Watch`) with no stuck hit-shield flashes.
- **Board markers and UI:** Hex grid lines, weapon firing-arc overlays, terrain-outline hex borders, mint ally footprint rings, ally and enemy elevation drop-lines and anchor dots, ship pip cards, floating nameplates (`Destroyer 3`, `Long Watch`), offscreen edge arrows (`^` and `>` at cam 26; `>`, `>`, `2 >` at cam 170), `Terrain key`, `Flint` card, `Round 1` header, and the entire bottom command HUD match cleanly with nothing missing or doubled.
