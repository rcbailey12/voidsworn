# Hullbreaker triangle diet and relief (issue 2411)

C14s_23 went from **208,670 to 151,948 triangles** and **14,531,104 to 10,400,028 bytes** in matching unbaked GLBs. That is 27.2% fewer triangles and 28.4% fewer bytes. The cloud paint and picture proof is still open.

## What changed

- The shared geometry kit makes one closed weld along each existing ripple path, with shared rings and only the end caps. A five-sided weld with three spans goes from 60 to 36 triangles. The count now lists welds separately from plates, where they were previously bundled.
- The Hullbreaker patchwork kit uses the same closed geometry for its six-sided rivets, with a tapered, slightly taller crown and flat caps. Each head goes from 24 to 20 triangles. C13s_23, C14s_23 and C16s_23 use this plater. C15s_23 and C19_51 use the older plater and were measured without changing it.
- The Hullbreaker paint stack adds relief and corresponding roughness from the baked edge and short occlusion masks. Raised edges polish slightly and recessed joins retain grit. No added tiled bump, no colour or light changes, and no new finish on KF1, legacy coats, part atlases or other factions.
- No blanket cut to plates, interiors, moving parts or liners. The shared buried-face pass and its opt-in settings are unchanged. The welds and rivets retain closed geometry, the hull group and Hullbreaker iron assignment. The C14s_23 slit picker seats seven slits rather than six with the changed mesh. The painted views still need to confirm that result.

## Camera 170 survey

Blender 4.5.14, stage 4 geometry, not installed. Baseline `f864012894491ffefb02ecfd82ff90eec59e8bee`. After is the working patch on that commit. Used the first hit at pixel centres for 33 orbit poses with a 45-degree vertical lens at 1080p, at the sheet's game length. A triangle is visible if any sampled pixel reaches it. Unseen only means no sampled pixel reached it, not that the triangle is safe to cut.

| Hull | Sheet | Total | Visible | Unseen | Protected interiors |
|---|---|---:|---:|---:|---:|
| C13s_23 | corsair_A18 | 130,930 | 5,087 | 125,843 | 8,704 |
| C14s_23 | corsair_A19 | 151,948 | 7,130 | 144,818 | 11,216 |
| C15s_23 | corsair_A17 | 93,332 | 15,044 | 78,288 | 7,996 |
| C16s_23 | corsair_A20 | 169,706 | 16,052 | 153,654 | 12,620 |
| C19_51 | corsair_A16 | 161,980 | 29,025 | 132,955 | 13,216 |
| I15_11 | ithar_GP1 | 883,186 | 51,080 | 832,106 | 45,080 |
| I16_11 | ithar_GA1 | 502,572 | 42,731 | 459,841 | 22,792 |

Welds are the heaviest group on the three patchwork ships, with only about 1% to 4% of their triangles hit at camera 170. C19_51 still spends 74,304 triangles on rivets, but its separate plater and seam fixture are outside this cut. The Glasswrights spend most of their mesh on leaves, ribbons, silver tubes and panes. They were measured only.

The [earlier Wave 2 report](../../opus/reviews/triangle_diet_2411.md) has the per-kind fine survey for hidden laps, tiny bevels, wall faces, belly faces and duplicate candidates. It found few duplicates or visible slivers, and identified the hidden plate and weld geometry as the larger target. Those counts use older source and finer rays. Do not subtract them from the new camera 170 counts.

Reproduce the camera survey with `blender -b JOB/CELL.blend -P tools/recipe/tri_report.py -- OUT_DIR cam170_only=1`. Omit `cam170_only=1` to add the finer diagnostic. Read the full per-kind camera 170 results below.

## C14s_23 export and acceptance

| Check | Before | After |
|---|---:|---:|
| Unbaked GLB triangles, including turrets | 208,670 | 151,948 |
| Unbaked GLB bytes | 14,531,104 | 10,400,028 |
| Camera 170 visible triangles | 7,146 | 7,130 |
| Protected interior triangles in the sheet | 11,216 | 11,216 |
| Hard-point and seam export check | Pass | Pass |
| Normal relief, albedo contrast, roughness spread | Not measured in this run | Not measured in this run |

Method and budget are from the [C14s_23 build sheet](../../../docs/ship_pipeline/build_sheets/corsair_A19/README.md), its [sheet manifest](../../../docs/ship_pipeline/build_sheets/corsair_A19/manifest.json) and [recipe manifest](../../../tools/recipe/ships/corsair_A19.json). No build-sheet edits. Both exports kept two authored seams, two articulated turrets, the same hard-point node names and 11,308 exported interior triangles. Both used stage 7's unbaked path with no maps and no installation. The normal 2048 map band is unchanged.

The [older camera 170 pair](../../opus/reviews/triangle_diet_2411/C14s_23_c170_painted_pair.jpg) and [older camera 26 pair](../../opus/reviews/triangle_diet_2411/C14s_23_c26_painted_pair.jpg) show the previous buried-face trial, not this patch. Its 1024 map test scored 1.62 deg / 0.304 / 0.146 before and 1.90 deg / 0.289 / 0.140 after. Current Hullbreaker floors remain 1.26 deg / 0.160 / 0.070. A fresh cloud build is still needed for the current patch's scores and commit-labelled camera 170 and 26 pairs. Camera hit counts do not establish visual parity. No paint bake, new review pictures, publish or install was run.

## Checks

- Passed the camera report tests, the shared diet guard tests, the closed-weld and rivet mesh tests, the material graph and craft exclusions, the pre-diet palette and stack reset check, and all six faction stack cover checks.
- A19 weapon match and fit comparison passed with STRUT, DRESS and CROSS all zero before and after. The standalone patchwork check still rejects six existing SENSOR findings on the S4 and S5 arcs. Each finding and bearing matched the baseline. No weapon or sensor fit was changed to clear them.
- Passed R540 shared material and geometry checks, the fit fixtures, the detail-check test fixtures, the A16 seam fixture hash and both unbaked C14s_23 exports.

## Run 3: C14s_23 chin scoop seat

The stage 4 audit found a real gap of 0.11 game units on both main and the diet branch. The [A19 build sheet](../../../tools/blender/build_sheets/ships/corsair_A19.py) raises I1 from z -0.58 to -0.50 in sheet units. Its rear now intersects the structural chin, and the sheet fit check reports no blocked exit. Its six existing sensor findings match main. The kit and the audit are unchanged.

- C14s_23 passed the full stage 4 run, including the sheet contract and audit self-test. The audit found no floating parts among the 137 checked. Fresh audits also passed for C13s_23, C15s_23 (sheet A17), C16s_23 and C19_51. Their intakes already touched structural hull meshes.
- The stage 4 blend is still 8,003,451 bytes, down from 11,320,686 bytes at main. The new unbaked export passed `check_export`, keeping 151,948 triangles including turrets, two seams and 11,308 interior triangles. The GLB is 10,401,536 bytes.
- The Hullbreaker diet, relief and stack tests passed. `detail_check` passed on the existing A19 bake at 1.27 degrees normal relief against a 1.26 floor. That result does not measure a new bake of this sheet. The pilot bake and fresh camera 26 and 170 pictures are still pending. No rebake, publish or install was run.

## Per-kind camera 170 counts

### C13s_23

| Part kind | Total | Visible | Unseen | Protected interior |
|---|---:|---:|---:|---:|
| hull:welds | 71,182 | 625 | 70,557 | 0 |
| hull:rivets | 17,536 | 86 | 17,450 | 0 |
| hull:plates | 12,060 | 1,464 | 10,596 | 0 |
| part:engine | 10,060 | 1,300 | 8,760 | 0 |
| inside:deck_main | 3,136 | 0 | 3,136 | 3,136 |
| part:claw_arm | 2,856 | 229 | 2,627 | 0 |
| part:gun | 1,752 | 340 | 1,412 | 0 |
| part:dish | 1,540 | 125 | 1,415 | 0 |
| part:thruster | 1,392 | 74 | 1,318 | 0 |
| inside:core | 1,364 | 0 | 1,364 | 1,364 |
| inside:engine_room | 1,136 | 0 | 1,136 | 1,136 |
| part:vent | 788 | 73 | 715 | 0 |
| inside:grabber_rams | 576 | 0 | 576 | 576 |
| part:lamp | 540 | 95 | 445 | 0 |
| hull:hull | 516 | 227 | 289 | 0 |
| part:hatchbox | 504 | 100 | 404 | 0 |
| inside:crew_space | 372 | 0 | 372 | 372 |
| inside:kennel_nook | 372 | 0 | 372 | 372 |
| inside:sensor_room | 372 | 0 | 372 | 372 |
| inside:ready_magazine | 368 | 0 | 368 | 368 |
| part:pipe | 240 | 1 | 239 | 0 |
| inside:loot_hold | 216 | 0 | 216 | 216 |
| part:antenna | 192 | 50 | 142 | 0 |
| hull:slit | 180 | 11 | 169 | 0 |
| part:hatch | 148 | 32 | 116 | 0 |
| inside:bh_F0 | 144 | 0 | 144 | 144 |
| inside:bh | 140 | 0 | 140 | 140 |
| part:slit | 112 | 29 | 83 | 0 |
| inside:bh_F4 | 96 | 0 | 96 | 96 |
| hull:slab | 72 | 42 | 30 | 0 |
| hull:lowband | 60 | 28 | 32 | 0 |
| hull:slits | 60 | 2 | 58 | 0 |
| hull:sponson | 60 | 36 | 24 | 0 |
| hull:pylon | 56 | 7 | 49 | 0 |
| inside:bh_F1 | 48 | 0 | 48 | 48 |
| inside:bh_F2 | 48 | 0 | 48 | 48 |
| inside:bh_F3 | 48 | 0 | 48 | 48 |
| inside:deck | 44 | 0 | 44 | 44 |
| hull:0p | 28 | 13 | 15 | 0 |
| hull:0s | 28 | 9 | 19 | 0 |
| hull:1p | 28 | 11 | 17 | 0 |
| hull:1s | 28 | 10 | 18 | 0 |
| hull:2s | 28 | 10 | 18 | 0 |
| hull:barbette | 28 | 18 | 10 | 0 |
| hull:brow | 28 | 7 | 21 | 0 |
| hull:cheek0 | 28 | 5 | 23 | 0 |
| hull:cheek1 | 28 | 6 | 22 | 0 |
| hull:engblock | 28 | 18 | 10 | 0 |
| hull:lip | 28 | 3 | 25 | 0 |
| inside:engine | 28 | 0 | 28 | 28 |
| inside:grabber | 28 | 0 | 28 | 28 |
| inside:kennel | 28 | 0 | 28 | 28 |
| inside:loot | 28 | 0 | 28 | 28 |
| inside:other | 28 | 0 | 28 | 28 |
| inside:ready | 28 | 0 | 28 | 28 |
| inside:sensor | 28 | 0 | 28 | 28 |
| inside:space | 28 | 0 | 28 | 28 |
| hull:a | 12 | 1 | 11 | 0 |

### C14s_23

| Part kind | Total | Visible | Unseen | Protected interior |
|---|---:|---:|---:|---:|
| hull:welds | 76,778 | 968 | 75,810 | 0 |
| hull:rivets | 18,496 | 81 | 18,415 | 0 |
| hull:plates | 12,972 | 2,145 | 10,827 | 0 |
| part:engine | 9,060 | 1,056 | 8,004 | 0 |
| part:claw_arm | 5,712 | 472 | 5,240 | 0 |
| part:gun | 3,532 | 743 | 2,789 | 0 |
| part:bow_launcher | 3,398 | 88 | 3,310 | 0 |
| part:dish | 3,080 | 423 | 2,657 | 0 |
| part:tube | 2,500 | 45 | 2,455 | 0 |
| inside:engine_room | 1,992 | 0 | 1,992 | 1,992 |
| inside:deck_upper | 1,840 | 0 | 1,840 | 1,840 |
| part:thruster | 1,392 | 132 | 1,260 | 0 |
| inside:core | 1,364 | 0 | 1,364 | 1,364 |
| inside:gun_gallery | 1,212 | 0 | 1,212 | 1,212 |
| inside:kennel_deck | 1,128 | 0 | 1,128 | 1,128 |
| inside:loot_hold | 876 | 0 | 876 | 876 |
| inside:grabber_rams | 840 | 0 | 840 | 840 |
| inside:crew_decks | 792 | 0 | 792 | 792 |
| part:lamp | 756 | 177 | 579 | 0 |
| part:hatchbox | 504 | 119 | 385 | 0 |
| hull:slit | 420 | 29 | 391 | 0 |
| part:vent | 376 | 52 | 324 | 0 |
| inside:rocket_magazine | 372 | 0 | 372 | 372 |
| hull:hull | 364 | 133 | 231 | 0 |
| inside:shell_magazine | 336 | 0 | 336 | 336 |
| part:hatch | 296 | 78 | 218 | 0 |
| part:pipe | 240 | 0 | 240 | 0 |
| part:antenna | 192 | 81 | 111 | 0 |
| inside:bh | 140 | 0 | 140 | 140 |
| hull:brick | 112 | 48 | 64 | 0 |
| hull:spade | 108 | 86 | 22 | 0 |
| hull:slits | 96 | 4 | 92 | 0 |
| hull:slab | 72 | 54 | 18 | 0 |
| inside:deck | 72 | 0 | 72 | 72 |
| hull:sideblock | 60 | 31 | 29 | 0 |
| hull:sternblock | 60 | 49 | 11 | 0 |
| part:slit | 56 | 17 | 39 | 0 |
| hull:b | 36 | 2 | 34 | 0 |
| hull:lowband | 28 | 13 | 15 | 0 |
| inside:decks | 28 | 0 | 28 | 28 |
| inside:engine | 28 | 0 | 28 | 28 |
| inside:grabber | 28 | 0 | 28 | 28 |
| inside:gun | 28 | 0 | 28 | 28 |
| inside:kennel | 28 | 0 | 28 | 28 |
| inside:loot | 28 | 0 | 28 | 28 |
| inside:other | 28 | 0 | 28 | 28 |
| inside:rocket | 28 | 0 | 28 | 28 |
| inside:shell | 28 | 3 | 25 | 28 |
| hull:c | 24 | 0 | 24 | 0 |
| hull:a | 12 | 1 | 11 | 0 |

### C15s_23

| Part kind | Total | Visible | Unseen | Protected interior |
|---|---:|---:|---:|---:|
| hull:rivets | 26,496 | 1,272 | 25,224 | 0 |
| part:engine | 18,344 | 4,191 | 14,153 | 0 |
| part:gun | 10,568 | 2,472 | 8,096 | 0 |
| part:tube | 6,536 | 741 | 5,795 | 0 |
| part:claw_arm | 5,712 | 1,041 | 4,671 | 0 |
| hull:plates | 4,524 | 1,216 | 3,308 | 0 |
| part:dish | 3,080 | 1,488 | 1,592 | 0 |
| part:rack | 1,680 | 279 | 1,401 | 0 |
| part:hatchbox | 1,512 | 406 | 1,106 | 0 |
| part:thruster | 1,392 | 338 | 1,054 | 0 |
| inside:core | 1,364 | 0 | 1,364 | 1,364 |
| part:lamp | 1,296 | 215 | 1,081 | 0 |
| inside:shell_magazine | 1,232 | 0 | 1,232 | 1,232 |
| part:pipe | 1,080 | 2 | 1,078 | 0 |
| inside:flak_magazine | 912 | 0 | 912 | 912 |
| inside:deck_top | 840 | 0 | 840 | 840 |
| hull:hull | 768 | 437 | 331 | 0 |
| inside:engine_room | 552 | 0 | 552 | 552 |
| inside:deck_head | 416 | 0 | 416 | 416 |
| part:vent | 400 | 77 | 323 | 0 |
| inside:listening_bridge | 372 | 0 | 372 | 372 |
| part:antenna | 360 | 137 | 223 | 0 |
| inside:jaw_machinery | 312 | 0 | 312 | 312 |
| inside:rocket_magazine | 312 | 0 | 312 | 312 |
| part:hatch | 296 | 73 | 223 | 0 |
| inside:boarding_kennels | 288 | 0 | 288 | 288 |
| inside:loot_hold | 216 | 0 | 216 | 216 |
| hull:slab | 204 | 142 | 62 | 0 |
| inside:crew_decks | 204 | 0 | 204 | 204 |
| inside:bh | 168 | 0 | 168 | 168 |
| inside:bh_F0 | 144 | 0 | 144 | 144 |
| inside:deck | 144 | 0 | 144 | 144 |
| part:slit | 112 | 26 | 86 | 0 |
| hull:barbette | 84 | 53 | 31 | 0 |
| hull:brow | 72 | 34 | 38 | 0 |
| hull:belt | 60 | 48 | 12 | 0 |
| hull:bracket | 56 | 35 | 21 | 0 |
| hull:saddle | 56 | 19 | 37 | 0 |
| inside:bh_F1 | 48 | 0 | 48 | 48 |
| inside:bh_F2 | 48 | 0 | 48 | 48 |
| inside:bh_F3 | 48 | 0 | 48 | 48 |
| inside:bh_F4 | 48 | 0 | 48 | 48 |
| inside:bh_F5 | 48 | 0 | 48 | 48 |
| hull:crown | 44 | 27 | 17 | 0 |
| hull:roof | 44 | 10 | 34 | 0 |
| hull:0p | 28 | 16 | 12 | 0 |
| hull:0s | 28 | 17 | 11 | 0 |
| hull:1p | 28 | 16 | 12 | 0 |
| hull:1s | 28 | 14 | 14 | 0 |
| hull:2p | 28 | 13 | 15 | 0 |
| hull:2s | 28 | 17 | 11 | 0 |
| hull:3p | 28 | 15 | 13 | 0 |
| hull:3s | 28 | 16 | 12 | 0 |
| hull:4p | 28 | 17 | 11 | 0 |
| hull:4s | 28 | 17 | 11 | 0 |
| hull:crest | 28 | 6 | 22 | 0 |
| hull:engblock | 28 | 24 | 4 | 0 |
| hull:lip | 28 | 8 | 20 | 0 |
| hull:lowband | 28 | 11 | 17 | 0 |
| hull:lower | 28 | 8 | 20 | 0 |
| hull:plinth | 28 | 16 | 12 | 0 |
| hull:strap0 | 28 | 6 | 22 | 0 |
| hull:strap1 | 28 | 8 | 20 | 0 |
| hull:strap2 | 28 | 7 | 21 | 0 |
| hull:upper | 28 | 13 | 15 | 0 |
| inside:boarding | 28 | 0 | 28 | 28 |
| inside:decks | 28 | 0 | 28 | 28 |
| inside:engine | 28 | 0 | 28 | 28 |
| inside:flak | 28 | 0 | 28 | 28 |
| inside:jaw | 28 | 0 | 28 | 28 |
| inside:listening | 28 | 0 | 28 | 28 |
| inside:loot | 28 | 0 | 28 | 28 |
| inside:other | 28 | 0 | 28 | 28 |
| inside:rocket | 28 | 0 | 28 | 28 |
| inside:shell | 28 | 0 | 28 | 28 |

### C16s_23

| Part kind | Total | Visible | Unseen | Protected interior |
|---|---:|---:|---:|---:|
| hull:welds | 76,400 | 3,063 | 73,337 | 0 |
| hull:rivets | 19,552 | 303 | 19,249 | 0 |
| part:engine | 18,568 | 3,613 | 14,955 | 0 |
| hull:plates | 11,496 | 3,280 | 8,216 | 0 |
| part:tube | 7,892 | 557 | 7,335 | 0 |
| part:claw_arm | 5,712 | 583 | 5,129 | 0 |
| part:gun | 3,532 | 1,172 | 2,360 | 0 |
| part:dish | 3,080 | 1,012 | 2,068 | 0 |
| inside:deck_upper | 2,860 | 0 | 2,860 | 2,860 |
| inside:deck_lower | 2,296 | 0 | 2,296 | 2,296 |
| part:hatchbox | 1,512 | 493 | 1,019 | 0 |
| part:hangar | 1,404 | 212 | 1,192 | 0 |
| part:thruster | 1,392 | 264 | 1,128 | 0 |
| inside:core | 1,268 | 0 | 1,268 | 1,268 |
| part:craft | 1,000 | 64 | 936 | 0 |
| part:lamp | 864 | 162 | 702 | 0 |
| hull:slit | 840 | 67 | 773 | 0 |
| part:hatch | 644 | 185 | 459 | 0 |
| inside:deck_lower_fore | 516 | 0 | 516 | 516 |
| hull:hull | 508 | 210 | 298 | 0 |
| inside:deck_upper_fore | 492 | 0 | 492 | 492 |
| inside:engine_room | 488 | 0 | 488 | 488 |
| inside:crew_decks | 456 | 0 | 456 | 456 |
| inside:kennel_deck | 456 | 0 | 456 | 456 |
| hull:bowblock | 434 | 115 | 319 | 0 |
| part:vent | 400 | 83 | 317 | 0 |
| inside:loot_hold_body | 396 | 0 | 396 | 396 |
| inside:turret_magazine_aft | 312 | 0 | 312 | 312 |
| inside:turret_magazine_fore | 296 | 0 | 296 | 296 |
| inside:H1_hangar_upper | 284 | 0 | 284 | 284 |
| inside:H2_hangar_upper | 284 | 0 | 284 | 284 |
| inside:H1_hangar_lower | 248 | 0 | 248 | 248 |
| inside:H2_hangar_lower | 248 | 0 | 248 | 248 |
| hull:slits | 204 | 13 | 191 | 0 |
| part:antenna | 192 | 93 | 99 | 0 |
| inside:deck | 176 | 0 | 176 | 176 |
| inside:bh | 168 | 0 | 168 | 168 |
| hull:lilac | 156 | 9 | 147 | 0 |
| inside:loot_hold_fore | 156 | 0 | 156 | 156 |
| hull:slab | 144 | 89 | 55 | 0 |
| inside:bh_F1 | 144 | 0 | 144 | 144 |
| inside:bh_F2 | 144 | 0 | 144 | 144 |
| inside:bh_F3 | 144 | 0 | 144 | 144 |
| inside:bh_F4 | 144 | 0 | 144 | 144 |
| inside:bh_F5 | 144 | 0 | 144 | 144 |
| inside:machinery | 136 | 0 | 136 | 136 |
| hull:brick | 112 | 55 | 57 | 0 |
| hull:cheek | 104 | 67 | 37 | 0 |
| hull:lintel | 88 | 24 | 64 | 0 |
| hull:sill | 88 | 9 | 79 | 0 |
| hull:wrap0 | 72 | 54 | 18 | 0 |
| hull:wrap1 | 72 | 39 | 33 | 0 |
| hull:wrap2 | 72 | 40 | 32 | 0 |
| hull:back | 56 | 7 | 49 | 0 |
| hull:barbette | 56 | 40 | 16 | 0 |
| hull:floor | 56 | 4 | 52 | 0 |
| hull:roof | 56 | 0 | 56 | 0 |
| hull:wall0 | 56 | 8 | 48 | 0 |
| hull:wall1 | 56 | 8 | 48 | 0 |
| inside:h1 | 56 | 0 | 56 | 56 |
| inside:h2 | 56 | 0 | 56 | 56 |
| inside:loot | 56 | 0 | 56 | 56 |
| inside:other | 56 | 0 | 56 | 56 |
| inside:turret | 56 | 0 | 56 | 56 |
| hull:a | 48 | 1 | 47 | 0 |
| hull:b | 48 | 4 | 44 | 0 |
| hull:c | 36 | 3 | 33 | 0 |
| hull:cradle | 28 | 17 | 11 | 0 |
| hull:housing | 28 | 12 | 16 | 0 |
| hull:sternframe | 28 | 18 | 10 | 0 |
| inside:decks | 28 | 0 | 28 | 28 |
| inside:engine | 28 | 0 | 28 | 28 |
| inside:kennel | 28 | 0 | 28 | 28 |

### C19_51

| Part kind | Total | Visible | Unseen | Protected interior |
|---|---:|---:|---:|---:|
| hull:rivets | 74,304 | 3,870 | 70,434 | 0 |
| part:engine | 20,696 | 7,674 | 13,022 | 0 |
| part:gun | 14,156 | 5,140 | 9,016 | 0 |
| hull:plates | 12,312 | 4,491 | 7,821 | 0 |
| part:tube | 5,392 | 1,037 | 4,355 | 0 |
| part:bay | 3,664 | 109 | 3,555 | 0 |
| inside:deck_main | 3,332 | 0 | 3,332 | 3,332 |
| part:dish | 3,080 | 1,729 | 1,351 | 0 |
| part:rack | 2,552 | 514 | 2,038 | 0 |
| part:claw | 2,432 | 938 | 1,494 | 0 |
| inside:deck_lower | 1,844 | 0 | 1,844 | 1,844 |
| part:lamp | 1,512 | 314 | 1,198 | 0 |
| part:vent | 1,424 | 291 | 1,133 | 0 |
| part:thruster | 1,392 | 432 | 960 | 0 |
| inside:core | 1,268 | 0 | 1,268 | 1,268 |
| inside:warlord_hall | 1,212 | 0 | 1,212 | 1,212 |
| inside:engine_room | 1,200 | 0 | 1,200 | 1,200 |
| hull:hull | 1,144 | 388 | 756 | 0 |
| part:hatch | 792 | 260 | 532 | 0 |
| hull:blood | 780 | 316 | 464 | 0 |
| part:hatchbox | 780 | 278 | 502 | 0 |
| inside:loot_hold | 696 | 0 | 696 | 696 |
| inside:rocket_magazine | 688 | 0 | 688 | 688 |
| part:pipe | 480 | 156 | 324 | 0 |
| inside:claw_machinery | 400 | 0 | 400 | 400 |
| part:antenna | 360 | 172 | 188 | 0 |
| inside:hangar | 340 | 0 | 340 | 340 |
| part:slit | 336 | 116 | 220 | 0 |
| inside:kennel_decks | 288 | 0 | 288 | 288 |
| inside:shell_magazine_p | 260 | 0 | 260 | 260 |
| inside:shell_magazine_s | 260 | 0 | 260 | 260 |
| inside:deck_castle | 232 | 0 | 232 | 232 |
| inside:bh | 196 | 0 | 196 | 196 |
| hull:lower | 176 | 153 | 23 | 0 |
| hull:upper | 176 | 137 | 39 | 0 |
| inside:bh_F6 | 144 | 0 | 144 | 144 |
| inside:deck | 144 | 0 | 144 | 144 |
| inside:tube_ducts | 136 | 0 | 136 | 136 |
| inside:bh_F5 | 120 | 0 | 120 | 120 |
| hull:slab | 96 | 54 | 42 | 0 |
| hull:barbette | 84 | 64 | 20 | 0 |
| hull:plinth | 72 | 48 | 24 | 0 |
| hull:castle | 60 | 24 | 36 | 0 |
| hull:tier2 | 60 | 38 | 22 | 0 |
| hull:flank | 56 | 17 | 39 | 0 |
| hull:pylon | 56 | 38 | 18 | 0 |
| hull:sponson | 56 | 42 | 14 | 0 |
| inside:shell | 56 | 0 | 56 | 56 |
| hull:bridge | 44 | 28 | 16 | 0 |
| hull:brow | 44 | 39 | 5 | 0 |
| hull:aftdeck | 28 | 20 | 8 | 0 |
| hull:block | 28 | 13 | 15 | 0 |
| hull:chin | 28 | 26 | 2 | 0 |
| hull:fd | 28 | 9 | 19 | 0 |
| hull:redband | 28 | 14 | 14 | 0 |
| hull:saddle | 28 | 18 | 10 | 0 |
| hull:step | 28 | 18 | 10 | 0 |
| inside:bridge | 28 | 0 | 28 | 28 |
| inside:claw | 28 | 0 | 28 | 28 |
| inside:engine | 28 | 0 | 28 | 28 |
| inside:gun | 28 | 0 | 28 | 28 |
| inside:kennel | 28 | 0 | 28 | 28 |
| inside:loot | 28 | 0 | 28 | 28 |
| inside:other | 28 | 0 | 28 | 28 |
| inside:rocket | 28 | 0 | 28 | 28 |
| inside:tube | 28 | 0 | 28 | 28 |
| inside:warlord | 28 | 0 | 28 | 28 |
| inside:bh_F0 | 24 | 0 | 24 | 24 |
| inside:bh_F1 | 24 | 0 | 24 | 24 |
| inside:bh_F2 | 24 | 0 | 24 | 24 |
| inside:bh_F3 | 24 | 0 | 24 | 24 |
| inside:bh_F4 | 24 | 0 | 24 | 24 |

### I15_11

| Part kind | Total | Visible | Unseen | Protected interior |
|---|---:|---:|---:|---:|
| hull:leaf | 200,832 | 17,001 | 183,831 | 0 |
| hull:ribbon | 200,832 | 8,618 | 192,214 | 0 |
| hull:silver | 185,088 | 3,038 | 182,050 | 0 |
| hull:pane | 173,760 | 18,103 | 155,657 | 0 |
| part:gun | 35,122 | 2,146 | 32,976 | 0 |
| inside:port | 12,732 | 0 | 12,732 | 12,732 |
| inside:stbd | 12,732 | 0 | 12,732 | 12,732 |
| mount:flow | 10,076 | 9 | 10,067 | 0 |
| mount:bloom | 8,192 | 0 | 8,192 | 0 |
| mount:lens | 8,192 | 716 | 7,476 | 0 |
| part:engine | 8,192 | 18 | 8,174 | 0 |
| hull:aft | 2,240 | 622 | 1,618 | 0 |
| hull:fwd | 2,240 | 539 | 1,701 | 0 |
| inside:gw_crew_port_12 | 1,676 | 0 | 1,676 | 1,676 |
| inside:gw_crew_stbd_12 | 1,676 | 0 | 1,676 | 1,676 |
| inside:gw_machinery_port_11 | 1,640 | 0 | 1,640 | 1,640 |
| inside:gw_machinery_stbd_11 | 1,640 | 0 | 1,640 | 1,640 |
| inside:gw_machinery_stbd_12 | 1,640 | 0 | 1,640 | 1,640 |
| inside:gw_crew_port_11 | 1,512 | 0 | 1,512 | 1,512 |
| inside:gw_crew_stbd_11 | 1,512 | 0 | 1,512 | 1,512 |
| hull:light | 1,312 | 22 | 1,290 | 0 |
| hull:a | 976 | 97 | 879 | 0 |
| hull:f | 976 | 108 | 868 | 0 |
| inside:gw_crew_port_00 | 856 | 0 | 856 | 856 |
| inside:gw_crew_stbd_00 | 856 | 0 | 856 | 856 |
| inside:gw_machinery_port_10 | 800 | 0 | 800 | 800 |
| inside:gw_machinery_port_13 | 800 | 0 | 800 | 800 |
| inside:gw_machinery_stbd_10 | 800 | 0 | 800 | 800 |
| inside:gw_machinery_stbd_13 | 800 | 0 | 800 | 800 |
| inside:gw_core_port_12 | 736 | 0 | 736 | 736 |
| inside:gw | 560 | 0 | 560 | 560 |
| inside:gw_crew_port_10 | 528 | 0 | 528 | 528 |
| inside:gw_crew_port_13 | 528 | 0 | 528 | 528 |
| inside:gw_crew_stbd_10 | 528 | 0 | 528 | 528 |
| inside:gw_crew_stbd_13 | 528 | 0 | 528 | 528 |
| mount:face | 76 | 43 | 33 | 0 |

### I16_11

| Part kind | Total | Visible | Unseen | Protected interior |
|---|---:|---:|---:|---:|
| hull:mosaic | 154,240 | 16,344 | 137,896 | 0 |
| hull:ribbon | 100,416 | 8,766 | 91,650 | 0 |
| hull:silver | 84,832 | 2,800 | 82,032 | 0 |
| hull:leaf | 83,680 | 9,562 | 74,118 | 0 |
| part:gun | 18,732 | 881 | 17,851 | 0 |
| inside:light | 5,568 | 0 | 5,568 | 5,568 |
| mount:silver | 5,248 | 429 | 4,819 | 0 |
| mount:flow | 5,038 | 216 | 4,822 | 0 |
| mount:bloom | 4,096 | 0 | 4,096 | 0 |
| mount:lens | 4,096 | 1,235 | 2,861 | 0 |
| part:engine | 4,096 | 660 | 3,436 | 0 |
| mount:lip | 3,496 | 1,259 | 2,237 | 0 |
| mount:starling | 3,072 | 323 | 2,749 | 0 |
| inside:deck | 2,696 | 0 | 2,696 | 2,696 |
| mount:ring0 | 2,344 | 109 | 2,235 | 0 |
| mount:ring1 | 2,344 | 50 | 2,294 | 0 |
| mount:ring2 | 2,344 | 52 | 2,292 | 0 |
| inside:gw_machinery_10 | 1,640 | 0 | 1,640 | 1,640 |
| inside:gw_machinery_12 | 1,640 | 0 | 1,640 | 1,640 |
| inside:gw_machineryp_12 | 1,640 | 0 | 1,640 | 1,640 |
| inside:gw_machinerys_12 | 1,640 | 0 | 1,640 | 1,640 |
| mount:throat | 1,536 | 19 | 1,517 | 0 |
| inside:gw_crew_10 | 1,512 | 0 | 1,512 | 1,512 |
| inside:gw_crew_11 | 1,184 | 0 | 1,184 | 1,184 |
| inside:gw_crew_12 | 1,184 | 0 | 1,184 | 1,184 |
| inside:gw_engroom_00 | 976 | 0 | 976 | 976 |
| inside:gw_holdp_11 | 876 | 0 | 876 | 876 |
| inside:gw_holds_11 | 876 | 0 | 876 | 876 |
| inside:gw_core_11 | 660 | 0 | 660 | 660 |
| inside:gw_crew_00 | 364 | 0 | 364 | 364 |
| inside:gw | 336 | 0 | 336 | 336 |
| mount:eye | 132 | 0 | 132 | 0 |
| mount:face | 38 | 26 | 12 | 0 |

Refs #2411 and Refs #1684.

