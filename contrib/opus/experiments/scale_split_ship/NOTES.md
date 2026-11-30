# Scale-split experiment on Sunward V16_37: result (issue 2418, run 1, Nov 30 2026)

> Board note (Nov 30 2026, Artoo's evidence check on PR 2421): this is one ship's cloud paint experiment, not a fleet result. It changes the hull form, every part family and the art direction against the 2410 stack, so it shows that the extra close-up pass adds close detail, not that a scale split beats one seat with the same brief. Part triangles more than double (41,916 to 91,072) with no in-game frame or memory measurement, and the detail_check wrapper gap Artoo noted is not closed. Ryan's ruling R487 keeps the two-pass split to hero ships and close-up work only.

**Verdict.** Splitting the work by scale paid off close up and at camera 26, and did little at camera 170. Every part family
gained real built detail it lacked (gun mantlets and breeches, worked engine bells, ember between the spire fins, lit window
panes, flat bolt heads and grooved plate seams, readable stencils), and the bake now has 1 R224 part-density flag where the
baseline had 5. At the battle camera the ship looks almost the same: only the orange spires and a slightly sharper bow
change what a player sees there. The far read is set by silhouette and overall value, which one seat holds either way.

Pick for the Board: keep the method for part kits (one agent per part family, each with its own close render loop); do not
expect it to fix how a ship reads at camera 170. Turning any of this into the live Sunward kit is a normal kit job after
Ryan picks (the issue's rule), and it needs the death seam item below fixed first.

## Pictures (stage: paint proof, cloud Cycles bake 2048, game key and fill light, no Godot V2 look; not installed in game)

Before = single-agent 2410 stack (opus/issue-2410 at cc31accc). After = 2418 rev 1 (this folder's kits/ and build_sheets/).

| Picture | What it shows |
|---|---|
| pictures/V16_37_2418_cam170.jpg | camera 170, the ship crop enlarged 2x |
| pictures/V16_37_2418_cam26.jpg | camera 26, true pixels |
| pictures/V16_37_2418_gun_casemate.jpg, gun_lance.jpg | guns seat |
| pictures/V16_37_2418_eng_bells.jpg, eng_spires.jpg | engines seat |
| pictures/V16_37_2418_win_gallery.jpg, win_bridge.jpg | windows seat |
| pictures/V16_37_2418_seam_hatch.jpg, seam_flank.jpg | seams and bolts seat |
| pictures/V16_37_2418_mark_number.jpg, mark_spine.jpg | markings seat |

## Which scale gained

| Scale | Seat | Gain | Rounds |
|---|---|---|---|
| Whole ship, camera 170 | form | Small. Straight spearhead bow from above, deck, facet and broadside read as three planes, taller dorsal ridge, bigger plates on coarser rings (no stripe noise). Hull still reads mid-grey: pick B holds today's brightness. | 3 |
| Guns, close | guns | Large. Casemates got a studded mantlet shield, recoil cylinders, breech ring, strapped jacket, stepped muzzle. The lance's flat orange disc became a deep bore with baffle rings and an ember point. | 4 |
| Engines and spires, close and camera 26 | engines | Largest. Spires show ember between tilted iron fins (visible at camera 26, faintly at 170). Bells got a forged lip with clamp lugs, inner stiffener rings, a stepped plug. Thrusters became real nozzle blocks. | 1 |
| Windows and lamps, close | windows | Medium. Found and fixed a real bug: the slit's brow hood was built under the window, not over it (all Sunward ships). Bigger lit panes, varied pane patterns, lamps rebuilt as caged housed lights. | 4 |
| Seams and bolts, close | seams | Medium. Pyramid rivets became flat bolt heads; plate edges now read as a dark seam groove under a bright chamfer; hatches, the hoist head and louvres got bolts, dogs, hinges, flanges. | 3 |
| Markings, close | markings | Medium. Real stencil digits ("16" no longer reads "i6"), marks no longer cross grooves or boxes, wear sized to the bake. Decal share 0.41 percent (cap 6). | 3 |
| Whole ship, both cameras | art direction | Small and right: one ember colour family (window panes now match the spire and bore hue), a calmer sheen on the bow facet (body roughness 0.33 to 0.40, metal kept at 0.55), lance collar slimmed to the new bow. | 2 |

The five part seats edited separate functions, so their sandboxes merged with no conflicts (git merge-file, base = the
2410 copies). The art pass found the six hands already shared one line style; its work was glow colour and one sheen.

## Checks on the final 2048 bake (rev 1)

- detail_check: PASS, normal relief 1.82 deg (floor 1.44), albedo contrast 0.268 (floor 0.230), roughness spread 0.171
  (floor 0.120). The baseline at 2048: 1.65, 0.296, 0.192. Floors unchanged.
- export7 at 2048, check_export with the lossless gate (src=): PASS; check_export_selftest: PASS. Hard points unchanged:
  gun 9 (4 P, 4 S, lance F), engine 2, rcs 4, board 2, breach 4, core 1.
- R224 density: 1 paint flag (radiator) against the baseline's 4 paint and 1 mesh flag.
- Triangles outside (tools/tris.py): 79,248 to 117,340 (+48 percent). Hull 37,332 to 26,268 (bigger plates); parts 41,916
  to 91,072 (the detail every part seat added). Cheapest cut if needed: plate rivets three to two per quad (about -4k).
- **Death seam (not in the issue's done-when, run anyway): FAILS on the baseline too.** fx/test/death_seam_check.gd reports
  inside triangles outside their own piece's hull: 32 on the 2410 bake, 47 after the form seat, 50 on rev 1 (0 machines
  split in all). So the 2410 Sunward stack already fails this check on V16_37 in the cloud; the form seat's hull changes
  add 15 to 18. Any kit job from this experiment, and the 2410 pilot bake, need that fixed first.

## Cost

Seven agent runs (six seats plus art direction), plus this lead thread. All on the same model as the lead.

| Seat | Tokens | Tool calls | Agent time | Rounds |
|---|---|---|---|---|
| form | 159,894 | 63 | 65 min | 3 |
| guns | 152,858 | 65 | 74 min | 4 |
| engines | 144,607 | 43 | 29 min | 1 |
| windows | 150,532 | 62 | 83 min | 4 |
| seams | 168,882 | 67 | 79 min | 3 |
| markings | 231,216 | 110 | 89 min | 3 |
| art direction | 137,575 | 46 | 20 min | 2 |
| **seats total** | **1,145,564** | **456** | **about 7.3 agent hours** | **20** |

The lead thread (setup, merge, final bake, sheets) is extra and was not metered per call. Wall clock from start to rev 1
was about 2.5 hours, because the five part seats ran at the same time; each bake took 10 to 19 minutes while five baked
together, against 2.5 minutes alone. Against the single-agent 2410 Sunward pass this is several times the tokens for one
ship. Most of the spend is seats re-reading the kit and waiting on bakes, so a kit job that reuses these seats on the next
ships would cost far less per ship.

## Proposals (not applied; each needs a normal kit job after Ryan picks)

Live Sunward kit (tools/blender/kits/voidsworn/), from the diffs in patches/:
1. The windows seat's brow fix in `slit` (the hood was under the window on every Sunward ship). A bug fix, worth taking
   even if Ryan does not take the rest. The same turn is in `vent` (symmetric today, so it does not show).
2. The part rebuilds: `_barrel`, `_broadside`, `spinal` bore (guns); `engine_bell`, `thruster`, `radiator` fin tilt
   (engines); `slit`, `lamp` (windows); `_stud`, `plate_slab`, `hatch`, `hatchbox`, `vent` (seams); the decal code
   (markings). `_barrel` and `_stud` are used by other Sunward ships too (turret and flak faces grow about 40 to 50
   percent); those ships need a look when they rebake.
3. Body iron roughness 0.40 (was 0.33) and the window tint at the spire mid colour (art direction). If kept, write the
   roughness into the Sunward pick B line of docs/playbooks/ships.md.
4. The form seat's build sheet changes (spearhead bow, wider deck share, taller ridge, deeper gun deck lips, bigger plates
   on coarser rings, slimmer lance collar): build_sheets/voidsworn_S10.py here. A design change to an accepted sheet, so
   Ryan's call; and it adds to the death seam count above.

Shared kits (tools/blender/kits/shared/), proposals only:
5. `paint_stack._room` and `place_decals`: a 5 x 5 probe grid with a margin and a clearance check between decals (nine
   probes let a mark sit on a box between probes).
6. Call `stack.frost_share()` in the bake and log the decal share; nothing calls it today.
7. The bell plug and core render pale cream (the throat ramp's top stop); take it toward the spire mid colour, as the
   windows were. It feeds the game's engine-colour match, so Ryan picks.

## How it ran (to repeat it on another ship)

- BRIEF.md: the seats, what each owns, the rules, the render loop. Each seat got a short prompt naming its row.
- tools/run_variant.sh bakes a sandbox copy of the kit in a throwaway repo mirror (links plus a copy of tools/), so no
  live file changes; tools/cams.py renders camera 170, camera 26 and close views per family (extra views by json);
  tools/check_variant.sh runs detail_check, export7, check_export and its self-test; tools/compose.py makes the delivery
  pictures; tools/tris.py counts triangles.
- Order: form, then the five part seats at once (they own separate functions), then a merge, then art direction.
- patches/ holds each seat's own diff against its starting copy (art against the merge).
