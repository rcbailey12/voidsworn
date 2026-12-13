# hegemony_HB1 build sheet: the twin-rail carrier, the Meridian Navy bomber wing craft (HB2-B rebuild)

Issue 3910. Meridian bomber, data.js `bomber` (cls Squadron, slot 0 `bombs` T, 2 shots; the Meridian launches bombers,
FACTIONS hegemony sq). Concept of record: **HB2-B, the twin-rail carrier** ([concept_HB2-B.png](concept_HB2-B.png); Neon's
three options on issue 3907, [the compare sheet](concept_HB2_compare_sheet.jpg)). Ryan picked it Dec 13 2026 21:14 UTC because
the old HB1 (HF1D's wedge, 1.5 times deep) read the same as the fighter. HB1 is now its own design file; it no longer imports
`hegemony_HF1D.py`, and HF1D is unchanged. Built in the issue 3910 cloud thread (Blender 4.5 bpy wheel, Cycles CPU).
Stage of every picture here: **sheet built** (the blockout), except `hb1_vs_hf1d.jpg`, which is a **cloud paint proof** (stage 5
4096 x4 bake), not installed in game and not Ryan-accepted.

![hegemony_HB1 sheet preview](preview.jpg)

Start here: [HB1 beside HF1D at true scale and battle-camera size](hb1_vs_hf1d.jpg) (full-size crops:
[three-quarter](hb1_vs_hf1d_threequarter_full.jpg), [top](hb1_vs_hf1d_top_full.jpg)), [the concept beside the build](side_by_side.jpg),
[the weapon review](weapon_review.jpg), then the full [sheet](sheet.jpg), [fit_view.jpg](fit_view.jpg), [cells.jpg](cells.jpg) and
[outline_check.jpg](outline_check.jpg).

Files: design `tools/blender/build_sheets/ships/hegemony_HB1.py`, inventory `hegemony_HB1_inv.py`, beauty camera
`hegemony_HB1_camera.json`, recipe entry `tools/recipe/ships/hegemony_HB1.json` (`"reference": "sheet"`: Colab dumps this
sheet's own outline, never a cached one), the bomb cassette `_bomb_cassette` in the design file itself (built from the
Meridian kit's helpers; the kit file is unchanged, so no other Meridian bake goes stale, R584), the comparison tool
`contrib/opus/tools/issue3910/compare.py`.

## Size (scale.md wins)

LENGTH 1.6, CLS_LEN['Squadron'], the same as the fighter: the game fits every wing craft to one unit length by its x extent
(godot/render/squadron_wing.gd `_make_craft`), so the two are told apart by outline and width, never length. Measured off the
views: **1.61 long, 1.05 wide, 0.20 tall**; each rail 0.35 wide, the dark channel between them 0.34 wide (0.21 of the length).
The concept is 1.75 x 1.51; the Board asked for about 25 percent narrower so it stays a wing craft. At length 1.6 that is 0.65 of
the length wide against the concept's 0.86 (HF1D is 0.41). The narrowing came out of the rails; the channel keeps the concept's
share, and at the battle camera the bomber is told apart from the fighter at 82, 50 and 30 px (blunt and wide against a needle); the open
split itself reads at 82 px and shows as dark lines along the craft at 50 px ([the comparison](hb1_vs_hf1d.jpg)), so the width
was kept narrow.

## The design, in short

1. **Two armoured rails**, split, each a flat inner wall to the channel, a flat deck with a chamfer, an outer flank in steps with
   a recessed dark machinery band, a flat belly; each narrows to a blunt bevelled bow face and widens to its stern third.
2. **The bomb cassette**: two dark octagonal tubes clamped in the channel, a gunmetal spine between them, a steel-blue collar and a
   lit implant-blue arming ring in each, round machined muzzle crowns, the next bomb seated in each bore, a breech block.
   Fixed forward: the craft turns onto its target on a bombing pass.
3. **Four steel-blue clamps** hold the cassette, each a band round both tubes with arms seated in the rails' inner walls.
4. **The cross brace** near the stern joins the rails over the breech; the **pilot module** sits on it, one dark sensor slit in
   its sloped front (no canopy). A dark keel tray joins the bellies aft.
5. **A low ridge** along each rail's deck into the brace; **a dark bomb-aiming slit** in each rail's bow face.
6. **Two drives**, one per rail: a flat rectangular blue-white slit split by a guide vane, in an armoured pod on the stern face.
7. **Paint and light**: pale grey, steel-blue trim, implant-blue light line along each rail's ledge and ridge foot; flush panels
   and engraved seams (R540); no rust, ornament, asymmetry or warm light.
8. **INSIDE** (small, for the build contract only): feed cells, reactors and drive rooms in the rails, the pilot's cell in the
   brace; one seam, B-1, at the midships bands, kinked forward of the cassette across the channel so the cassette (a machine,
   R226) rides whole with the aft piece. The game shows a craft's death as a spark (fx_death.gd `_wing_death`).

## Weapons (R221, R241)

| Weapon | Mount | Built as |
|---|---|---|
| Bombs (bombs T, 2 shots) | BT | two clamped bomb tubes in one cassette, one exit each at the muzzle crown (hp_w0_bombs_T_0 and _1) |

Weapon match: **PASS**, 0 problems ([weapon_match.json](weapon_match.json)).

## Checks (cloud, Dec 13 2026, head named in the PR)

| Check | Result |
|---|---|
| Fit check (clash.py) | 0 of every kind; 82 objects, 6 parts, 39 rays, 2 exhaust cones, 5 apertures, 2 lanes ([fit_report.md](fit_report.md)) |
| Weapon match | PASS, 0 problems |
| Inventory (R218, R221) | 0 failing; every built part has a job ([inventory.md](inventory.md)) |
| Layout | PASS; length 1.608 (game 1.6), beam 1.045, height 0.203, widest at 87 percent |
| Outline overlap at the camera fitted to HB2-B | 88.4 percent, mass outline 88.5 (reported, not a bar) |
| Stage 4 audit (`audit.py` on the sheet_hull build) | PASS: 29 parts, no machine across the seam, the cassette counted as a machine |
| Build contract (`sheet_contract_selftest.py`) | PASS |
| Stage 5 detail (4096 x4 cloud pre-flight at fe375b9c, `contrib/opus/tools/issue3794/preflight.sh`) | PASS: normal relief 1.44 deg (floor 1.00), albedo contrast 0.179 (floor 0.130), roughness spread 0.163 (floor 0.140), 607,454 texels |
| export7 + check_export + its self-test (baked, same run) | PASS; six 4096 maps; both bomb exits prove an open tube (rim, choke, clear exit) |

## Budget (the stage 7 export, unbaked)

75,270 triangles, 2 surfaces; HF1D on the same path 50,054. Most of it is the panel grid on two rails and the cassette.
Reported, not capped (R553).

## Changed from the picture

Every change, with its reason, is in [feature_table.md](feature_table.md), "Changed from the picture", and on the sheet.

## Open

- Board: one Colab review bake from main after merge, a Neon look, then Ryan's R547 OK at cams 26 and 170.
- In the cloud comparison, sloped faces in the Meridian brushed-titanium bevel finish (issue 2916) flash bright and speckled where
  they face the key light: the brace front here, the stern block and ridge front on HF1D, so it is the shared finish (or this
  cloud light), not new to HB1. Worth an eye at Neon's cam 26 pass.
- The game's hull footprint fixture (godot/render/test/fixtures/hull_footprints.json, hegemony_HB1) refreshes only when the new
  craft is installed.
