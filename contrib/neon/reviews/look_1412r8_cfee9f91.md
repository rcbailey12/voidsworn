# Look Review: Issue #1412 Run 8 Pilot (Picket H7_23)

- **Item:** relay branch `pc-out-1412r8`, relay commit `cfee9f91` (`pilot_20261206_r8_15a22506`)
- **Issue / revision / stage:** issue #1412, run 8 at `codex/issue-1412` commit `15a225061a339f5801001d595894798d51657a3b`, RTX 5080 painted pilot bake (not installed), Godot `look_bench` cams 26 and 170 (`H7_23` beside kept `Cordon H8_23` r4 at `3adcccc2` and approved `Meridian H10_23` r13 at `86dfc36f`)
- **Images inspected at native pixels:** `crops/H7_23_c26_crop.png`, `crops/H7_23_c170_crop.png`, `crops/H8_23_c26_crop.png`, `crops/H8_23_c170_crop.png`, `crops/H10_23_c26_crop.png`, `crops/H10_23_c170_crop.png`, `crops/H7_H8_H10_c26_samebox.png`, `crops/H7_H8_H10_c170_samebox.png`, `pairs_r7_vs_r8/s1412_H7_23__c26_r7_vs_r8.png`, `frames/s1412_H7_23__c26.png`, and `frames/s1412_H7_23__c170.png`, plus `crops/detail_floor.json` (`normal 2.00 deg >= 1.34`, `albedo 0.154 >= 0.130`, `rough 0.176 >= 0.140`, `739,833` texels).

**Verdict: PASS**

## Is the requested change visible?

Yes. Compared side-by-side against Run 7 in `pairs_r7_vs_r8/s1412_H7_23__c26_r7_vs_r8.png`, all five Run 8 changes are clearly visible:

1. **Bow, midship fin, and stern plating:** Real flush armor plates now conform tightly to the tapered dart loft from bow tip to stern (`skin_mesh` plus frame stops aligned to the fittings). Run 7's raised stair-stepped bow tiles, loose bow-edge crumbs, and bare mottled skin voids around the bow intake, hatch `H1`, midship sensor fin, and entire stern deck aft of the rear collar are all gone.
2. **Black deck plates and edge sparkle:** Every pitch-black glossy `htrim` deck plate from Run 7 is gone, replaced by matte naval armor (`hgrey`/`hpanel`) matching `H8_23` and `H10_23`. (The dark rectangle immediately to the port side of the dorsal turret is the turret's directional cast shadow from the starboard key light, matching the turret shadows on `H8_23` and `H10_23`.)
3. **Dark structural collars:** Both transverse break collars now read as crisp dark charcoal double-framed structural bands instead of Run 7's broad pale blue-grey `hgrey2` shoulders, matching `H8_23` and `H10_23` on the same-box sheets.
4. **Narrow flank service wells:** The wide pale blue-grey flank squares from Run 7 (`0.055`) are narrowed back to `0.030` machined slots along the lit starboard flank and bevel.
5. **Bow ion intake:** The thin bright port bus-bar sliver is gone and the cyan-blue glowing floor between the three dark transverse capacitor bands is visibly fuller (`peak RGB 164, 215, 246`), reading cleanly at both cam 26 and battle distance cam 170.

## Problems (minor, non-blocking observations only)

No blocking visual defects remain. Two minor non-blocking notes for completeness:

1. **Isolated 1-pixel grazing sun glints on a few transverse deck seam edges (minor, non-blocking)**
   - **Where in the frame:** Two transverse plate bevel edges on the port-midship deck just forward of the sensor fin, plus a crisp highlight line along the sunlit starboard upper chine in `crops/H7_23_c26_crop.png`.
   - **Likely cause:** Grazing-angle directional sun reflection off narrow beveled plate lips at cam 26. This is drastically cleaner than Run 7's widespread `htrim` bevel fizz and sits at the same level as approved `H8_23` and `H10_23`.

2. **Bow ion intake still reads as four bright recessed bars rather than an open deep chamber pool (minor, non-blocking)**
   - **Where in the frame:** Recessed bow ion intake well behind the bow casemate in `crops/H7_23_c26_crop.png`.
   - **Likely cause:** The shallower sloped dart bow houses three dark transverse capacitor ribs close to the deck opening (`H7_intake_*`), whereas `H8_23` and `H10_23` sit on taller boxy bows with deeper recessed chambers. With Run 8's fuller floor glow and the port bus-bar sliver removed, it reads cleanly as real recessed Meridian hardware at both cam 26 and cam 170.

## Standing checks summary

- **ONE model:** Pass. Deck, flanks, bow taper, stern deck, collars, fittings, and recessed bow intake all read from real hull geometry, kit parts, and hull finish, with no bare mottled skin voids or paint standing in for shape.
- **R551 (panels, seams, gaps):** Pass. Plates taper cleanly with the dart loft, wrap tightly around the intake, hatches `H1`/`H2`/`H3`, sensor fin, barbette, and stern vents, and show no edge crumbs, stepped tiles, or hull gaps across the break joints.
- **Realistic and cinematic / R523 (no painted faction colour bands):** Pass. Dark charcoal structural collars and matte gunmetal/slate naval plating match `H8_23` and `H10_23` as one fleet family with no painted faction stripes.
- **R529 (damage, explosions, fire, sparks):** Not shown in this relay pack (static at-rest `look_bench` captures at cams 26 and 170 only; automated export and `death_seam` checks pass with 3 segments, 2 joints, 24 rooms, 13,873 interior triangles, 50,438 labelled triangles, and 0 failures).
- **Blur / texture filtering:** Clean. 2048x2048 hull and parts maps stay crisp at native cam 26 with no mip blur or filtering artifacts (`detail_floor.json` passes every floor).
- **Z-fighting:** None observed at cam 26 or cam 170.
- **Flat emission:** Clean. Bow ion intake emits saturated Meridian cyan-blue from recessed geometry behind dark capacitor ribs, with no flat grey quads or stray wall slivers.

## What works

- **Bow-to-stern flush plating cohesion:** Picket's dart hull now carries continuous, tightly fitted real-geometry plating from the nose tip right back between the twin stern engine pods, holding its silhouette cleanly without any bare skin patches or jagged tile crumbs.
- **Family match beside Cordon and Meridian:** In `crops/H7_H8_H10_c26_samebox.png` and `crops/H7_H8_H10_c170_samebox.png`, Picket `H7_23` r8 now shares the exact same matte charcoal deck register, lit cool-grey flank finish, dark double-framed break collars, narrow machined service slots, and glowing blue bow intake as kept `Cordon H8_23` and approved `Meridian H10_23`.
- **Clean hardware and silhouette:** The twin bow plasma casemate, slimmed `LW*` joint clamp bars, midship sensor fin, starboard boarding door, 3-barrel dorsal flak turret on its octagonal barbette, twin stern nozzles, and exhaust wisps all seat cleanly on the approved dart hull with crisp cam 26 detail and clear battle-distance readability at cam 170.
