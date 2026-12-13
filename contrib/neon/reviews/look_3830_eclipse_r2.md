RULEBOOK 6.9a check: Static Blender paint-proof ship renders only (no battle VFX, explosions, or space effect layers in scope). RULEBOOK 6.9a does not apply to static hull bakes.

# Neon Look Review: Issue 3830 Eclipse Fixes (r2 delta)

Commit reviewed: 3987ffc0db0b0c3324156ccc4497d7e455e8560c (PR #3838, branch `claude/project-thread-dlyjdg`; pictures at `e85445f6b0d8926c77533a7b58cece07f4206afd`)

Evidence: Native-size inspection of `contrib/opus/reviews/issue3830/neon_r1_3830.jpg` (`5546x2930`, same fixed `render.py` cameras before `6a8f8cba` and after `3987ffc0`, cloud 512 paint proof) and `contrib/opus/reviews/issue3830/S8_contact_3830.jpg` (`2888x2880`, old `main` vs new PR `render.py` across `top`, `side_s`, `below`, and `hero`), read from `e85445f6`, compared against [look_3830_eclipse_r1.md](look_3830_eclipse_r1.md), `docs/RYANS_BAR.md`, and Eclipse surface-detail floors in `tools/recipe/detail_check.py` and `docs/ship_pipeline/detail_floors.md`. Scope is strictly the r1 model FIX FIRST items (E15 hoop poke-through, E11 barbette detail), the S8 contact regression check, and the cloud 4096 detail floor numbers.

Verdict: PASS (model `3987ffc0`, pictures `e85445f6`)

## Summary

1. **`deathless_E15` (`E15` Gatehouse):** PASS. The protruding triangular beak below the lower guard hoop in `side_s` and both mirrored port/starboard bumps on the hoop underside in `below` are completely gone, leaving a crisp, unobstructed hoop profile and flush underside skin.
2. **`deathless_E11` (`D22_23`):** PASS. Both dorsal teardrop barbettes (`E11_barb1`, `E11_barb2`) now carry 3 cut-in machined course grooves and 8 vertical etched seams visible in both silhouette and shading, matching the ribbed Eclipse dorsal deck with zero smooth clay look left.
3. **`voidsworn_S8` contact regression (`S8_contact_3830.jpg`):** PASS. Nothing unintended changed between old `main` and new PR `render.py` across `top`, `side_s`, `below`, and `hero` (0 px silhouette shift on `side_s` and `below`, <= 1 px JPEG/edge variance on `top` and `hero`, sub-pixel centroid agreement).
4. **Cloud 4096 surface-detail floors:** PASS. Both `E15` (`1.13 / 0.348 / 0.157`) and `E11` (`1.40 / 0.346 / 0.153`) clear all three Eclipse floors (`0.88 deg / 0.230 / 0.110`) with wide margins.

No failure crops are added because every scoped item passed.

---

## Item 1: `deathless_E15` (Gatehouse) root webs inside guard hoop

| Picture | What to check | Value read | Verdict |
|---|---|---|---|
| `neon_r1_3830.jpg` (`5546x2930`, Row 1: `E15 side_s close BEFORE 6a8f8cba` vs `AFTER 3987ffc0`) | Fore root web tip beak removed from lower guard hoop edge | In BEFORE, a dark triangular web tip juts down past the lower guard hoop edge. In AFTER (checked at native size and 2.0x brightness boost), the beak is completely gone; the underside hoop edge is straight, crisp, and unbroken with zero stray vertices or shadow slivers. | PASS |
| `neon_r1_3830.jpg` (`5546x2930`, Row 2: `E15 below BEFORE` vs `AFTER`) | Mirrored port/starboard web bumps removed from curved hoop underside | In BEFORE, two mirrored dark wedge bumps protrude through the curved outer belly of the lower guard hoop along both longitudinal seam lines. In AFTER (checked at native size and 2.5x brightness boost), both bumps are completely gone; the hoop belly and seam rails read flush and continuous. | PASS |
| `deathless_E15.py` at `3987ffc0` (context for aft shoes) | Aft root shoes clamped inside hoop with zero poke-through | Aft dorsal root web already passed visually in r1 (no dorsal view repeated on `neon_r1_3830.jpg`); `3987ffc0` applies the same `bury_in_host` raycast clamp (`host=hoop_ob`) to both `Fore root web P/S` and `Aft root shoe P/S`, reporting 0 vertices outside the hoop and fit 0. | PASS |

## Item 2: `deathless_E11` (`D22_23`) machined barbettes

| Picture | What to check | Value read | Verdict |
|---|---|---|---|
| `neon_r1_3830.jpg` (`5546x2930`, Row 3: `E11 hero_s BEFORE 6a8f8cba` vs `AFTER 3987ffc0`) | Both dorsal barbettes read machined, not smooth clay, matching the ribbed deck | In BEFORE, both teardrop barbettes (`E11_barb1` fore, `E11_barb2` aft) are smooth featureless clay cones. In AFTER, both barbettes show 3 concentric recessed course grooves and radial vertical etched seams catching light and shadow across their flanks, integrating visually with the plated deck beneath them. | PASS |
| `neon_r1_3830.jpg` (`5546x2930`, Row 4: `E11 side_s BEFORE 6a8f8cba` vs `AFTER 3987ffc0`) | Grooves and seams are real cut-in geometry (not painted), seating stays solid | In AFTER, all 3 horizontal course grooves notch physically into the side silhouette edge of the aft barbette with shadowed troughs and specular step lips; vertical seams divide the courses cleanly down to the deck line. Forward barbette steps cleanly into the sloping bow spine. Both upper lips remain clean under the collar trims and turrets with zero gaps or floating. | PASS |

## Item 3: `voidsworn_S8` contact regression (`S8_contact_3830.jpg`)

| Picture | What to check | Value read | Verdict |
|---|---|---|---|
| `S8_contact_3830.jpg` (`2888x2880`, Row 1: `S8 top`) | Framing, scale, geometry, and paint unchanged between old and new `render.py` | Silhouette bbox `(120, 150, 1320, 469)` old vs `(120, 150, 1320, 468)` new; centroid delta `(0.14, 0.04) px`; `MAD 0.27/255` (JPEG/render noise only). No framing widen or shift. | PASS |
| `S8_contact_3830.jpg` (`2888x2880`, Row 2: `S8 side_s`) | Framing, scale, geometry, and paint unchanged between old and new `render.py` | Silhouette bbox `(119, 134, 1319, 381)` old vs `(119, 134, 1319, 381)` new (exact 0 px edge delta); centroid delta `(-0.04, 0.01) px`; `MAD 0.19/255`. Nothing unintended changed. | PASS |
| `S8_contact_3830.jpg` (`2888x2880`, Row 3: `S8 below`) | Framing, scale, geometry, and paint unchanged between old and new `render.py` | Silhouette bbox `(120, 150, 1319, 469)` old vs `(120, 150, 1319, 469)` new (exact 0 px edge delta); centroid delta `(-0.01, 0.00) px`; `MAD 0.11/255`. Nothing unintended changed. | PASS |
| `S8_contact_3830.jpg` (`2888x2880`, Row 4: `S8 hero`) | Framing, scale, geometry, and paint unchanged between old and new `render.py` | Silhouette bbox `(266, 158, 973, 417)` old vs `(266, 158, 973, 416)` new; centroid delta `(-0.17, 0.01) px`; `MAD 0.14/255`. Only the expected bottom-left render stamp differs (`79b18d496c61 + working 815482dd` old vs `7d93325f4420 + working 82dae0aa` new from swapping `render.py` on the test blend); zero visual regression on the ship. | PASS |

## Item 4: Cloud 4096 surface-detail floors (`3987ffc0`)

Eclipse floors (`tools/recipe/detail_check.py`, `docs/ship_pipeline/detail_floors.md`): normal relief `>= 0.88 deg`, albedo contrast `>= 0.230`, roughness spread `>= 0.110`.

| Picture / source | What to check | Value read | Verdict |
|---|---|---|---|
| Cloud 4096 x4 detail check (`E15` at `3987ffc0`) | Relief deg / albedo contrast / roughness spread clear Eclipse floors | `1.13 deg` (+0.25 over `0.88`) / `0.348` (+0.118 over `0.230`) / `0.157` (+0.047 over `0.110`). All three channels clear the floors cleanly. | PASS |
| Cloud 4096 x4 detail check (`E11` at `3987ffc0`) | Relief deg / albedo contrast / roughness spread clear Eclipse floors | `1.40 deg` (+0.52 over `0.88`) / `0.346` (+0.116 over `0.230`) / `0.153` (+0.043 over `0.110`). All three channels clear the floors cleanly. | PASS |

---

## Ryan's bar

### All visuals

- 1. PASS: E15's lower guard hoop edge and belly now read crisp and unobstructed with zero protruding web beak, and E11's two dorsal barbettes carry real cut-in machined courses and seams that match the Eclipse hull finish (R523).
- 4. PASS: No hollow cavities or empty husks appear on E15, E11, or S8 in the r2 delta views (R209).
- 5. PASS: Static rest-pose Blender paint-proof renders only; no hits or explosions are in scope of this static ship look (R186).
- 7. PASS: E15's fore root webs stay buried inside the guard hoop with zero skin poke-through in `side_s` and `below` (aft shoes use the same `bury_in_host` clamp in `3987ffc0`), and E11's barbettes carry cut-in geometry courses and seams that read as one model with the ribbed dorsal deck (R558).
- 12. PASS: Relative silhouettes and framing hold across E15, E11, and S8 (`S8_contact_3830.jpg` confirms zero unintended framing change under the updated `render.py`); in-hex scale waits on the Godot bench (R247).
- 14. PASS: Native-size close crops (`neon_r1_3830.jpg`, `5546x2930`) hold up under zoom, showing a clean E15 hoop underside and real shadowed geometry steps and seams on both E11 barbettes (R509).

### Ships

- 8. PASS: Both E11 dorsal barbettes (`E11_barb1`, `E11_barb2`) now have 3 real cut-in course grooves and 8 etched seams visible directly in silhouette and shadow rather than painted lines, and cloud 4096 detail checks on both E15 (`1.13 / 0.348 / 0.157`) and E11 (`1.40 / 0.346 / 0.153`) clear all Eclipse floors (`0.88 / 0.230 / 0.110`) (R549).
- 9. PASS: Eclipse E15 and E11 retain their distinct dark-violet machined finish and detail language, clearly separate from Sunward S8 in `S8_contact_3830.jpg` (R151).
- 10. PASS: E15, E11, and S8 read as space warships with no naval water-ship cues (R185).
- 11. PASS: E11's twin dorsal turrets remain cleanly seated on their machined barbettes with uncluttered upper lips, and S8's turrets stay unchanged across all four contact views; firing alignment stays with the Godot bench (R241).

### Effects

- n/a

### Sound and screens

- n/a
