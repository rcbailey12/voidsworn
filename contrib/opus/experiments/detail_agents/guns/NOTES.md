# Guns detail agent (issue 2437, R486): notes

Family: guns. File touched: `tools/blender/kits/voidsworn/parts.py` only. Functions changed: `_barrel`, `_broadside`,
`_sear_turret`, `_spark_flak`, `spinal`, and the WEAPONS design text for hbattery, turret, lance and flak. One new helper,
`_cband`, sits right above `_barrel` (the guns and the lance use it). Not touched: `gun`, `_sear_repeater`, `torpedo_tube`,
`_torpedo_cowl`, `torpedo_pair` (no visible problem in the views; tube tris unchanged).

Base: main 8b036779 (merged in before the final builds and renders). The "before" pictures for S10 and S11 are from
/home/user/work/before_main/views (main 8b036779). The S8 "before" pictures were rendered by this agent from c25c3ede: its gun
code is the same as main's. The only difference is the window slit change from main, which shows in the background.

## What changed and why

- `_cband` (new): a forged band with chamfered edges (two chamfers and a crown, open underneath). It replaces the square
  `ring_band` on every gun cooling ring, barrel band, port band, turret ring band and housing band. It reads as forged at the
  close view and costs fewer triangles than the square band (3 faces, not 4). It has an optional `sink`, so a ring can sit down
  into grooves.
- `_barrel` (shared by the casemate, the Sear turret and the flak):
  - Heat jacket: with `slots`, real grooves are cut along the jacket (a lofted section of lands and square-walled grooves),
    clamped by the cooling rings and stopped by a solid front collar. A dark material strip did not read in blockout (dark
    0.012 against siron2 0.026), but a groove does, because it casts shadow.
  - Stepped barrel: a reinforce, a chamfered step, then the chase, with two chamfered bands.
  - Muzzle crown: a swell, a flared rolled lip and a counterbored face stepping in to the bore. The bore is now up to 3.2
    calibres deep, dark, and the ember lens sits at its back only.
  - Flak brake: two baffles round a core, dark side ports, and an open square mouth with the bore at its back. Before, a solid
    cap block hid the bore completely.
  - The muzzle point it returns is unchanged.
- `_broadside` (hbattery and battery casemates):
  - Port collar: 24 sides (was 20), a chamfered rolled lip and a counterbored mouth.
  - Port band: chamfered.
  - Rivets: 12, seated on the collar's flat face middles and sunk a little.
  - Ball mantlet: given a chamfered, bolted face flange (8 seated bolts). The ball dropped from 10 to 8 latitude rings to pay for
    it.
  - Barrel: uses the grooved jacket (8 grooves).
- `_sear_turret`:
  - Chamfered ring band and housing band.
  - The block mantlet has a chamfered face plate with 4 corner bolts.
  - The emitter uses the new barrel, with the lens collar moved to the root of the crown.
- `_spark_flak`: a chamfered housing band, 6 seated bolts on each ammunition drum face, grooved sleeves (6), the new brake.
- `spinal` (the Oath lance):
  - Floating parts fixed. With a point, the octagonal capacitor housing ran past the start of the diamond collar. It and its
    square bands broke out through the collar's facets as stray ribs, and the band rivets floated in the air: the band was
    unphased and the rivets sat on its vertices, off its faces. Now the housing stops where the collar starts. The bands become
    two forged straps that follow the diamond collar, with rivets seated on their flat faces.
  - The muzzle ring has 32 sides, a chamfered rolled lip, a counterbored face and 12 face bolts.
  - The bore runs deeper (1.7 times the old depth) with three dark iron focusing rings stepping in. The ember is only a thin hot
    ring and the small lens at the back. Before, an ember ring near the mouth lit the whole bore orange.
  - The fit muzzle point (`tip`) is unchanged, so the lane, the fire point and the checks read the same point.
  - Without a point (no sheet uses it today), the bands are chamfered, phased with the housing, and their rivets are seated on
    the face middles.

Every placement, size, count and arc is unchanged. The features' pos, aim, muzzles, arc, reach and points, and weapon_match,
are identical to the base build on S10, S8, S11 and S9 (compared in the model json).

## Triangles (outside, by part kind)

| sheet | kind | before | after | change |
|---|---|---|---|---|
| S10 | gun (10 casemates) | 15776 | 20288 | +28.6% |
| S10 | spinal | 1656 | 2224 | +34.3% |
| S10 | guns family total | 17432 | 22512 | +29.1% |
| S10 | whole outside | 80668 | 85838 | +6.4% |
| S8 | gun (10 casemates, 2 Sear turrets, 2 flak) | 27728 | 34192 | +23.3% |
| S11 | gun (2 Sear turrets) | 4168 | 4664 | +11.9% |
| S11 | bow_launcher | 3800 | 3800 | 0 |
| S9 | gun (repeater, flak) | 6312 | 6640 | +5.2% |
| SF3 | gun | 1048 | 1048 | 0 |
| SB4 | launcher | 1268 | 1268 | 0 |

All are under the +35 percent ceiling. The first try was +62 percent. The trims that brought it back were the open chamfered
band, a groove loft in place of slot boxes, and the lighter ball.

## Rounds

- 5 S10 builds and iterations, 4 render rounds at samples 12: S10 battery_close and lance, and the S8 turret and flak once each.
- Final: all six sheets built, the after pictures at samples 16 for S10, S11 and S8 (S8 rendered once).

## Fit and weapon match (final, after the merge of main 8b036779)

S10, S11, S8, S9, SF3 and SB4: CLASH, MOUNT, ARC, SENSOR, SWEEP, EXHAUST, EXIT and LANE are all 0, and weapon match is PASS on
all six.

## Views

- The S10 and S11 pictures use the shared `drender.py guns` unchanged.
- The shared guns view has no Sear turret or flak shot, and on S8 its "battery" frame would include turrets. So the S8 pictures
  come from a private copy of drender.py, kept outside the repo. In that copy, casemates are framed by their 'port' sub-part, and
  two views are added: turret_close (sub-part 'bustle') and flak_close (sub-part 'drum').
- Editing the shared drender.py was refused by the session's permission check, so it is unchanged. If the lead wants these views
  for everyone, the change is about 10 lines in `guns()`.
- On S11 the shared "battery_close" view shows a Sear turret (S11 has no casemates).

## Battle camera

At game camera 26 (S10, voidsworn_S10_guns_game_cam26_pair.jpg) the four port casemates still read as guns with barrels standing
out of round ports; the lance muzzle ring reads at the bow. The change does not alter the silhouette at that distance.

## What still reads weak

- The casemate is still a stack of round forms from the port bow quarter. The grooves show on the jacket edge more than on its
  face, and the bolted flange is mostly hidden inside the port collar at this angle.
- In blockout materials, dark bores and the flak mouth read grey under the key light. The paint stack's recess masks should
  darken them.
- The flak barrels are hidden behind the brakes in flak_close (a near head-on view). The grooved sleeves show only from the side.
- No breech block: behind the mantlet it would sit inside the hull or the turret, so it would never show.

## For the combined pass

- `kits/voidsworn/README.md` still describes the old details ("a heat jacket with three cooling rings"; the lance's "octagonal
  collar"). It was not edited because it is outside this family's files. Update its gun and lance rows to match the new WEAPONS
  text.
- The new `_cband` helper sits above `_barrel`. Merge it together with `_barrel`.
- `spinal` now reads `point[0]` before the point branch, so take the whole function in one piece.
- Check the lance straps against the seams agent's bow plating. They follow the lance's own diamond collar, but a change to the
  bow panels near the point could cover them or clash with them.
- No game export, no PC jobs.

## Round 2: torpedo tubes

Ryan's playtest of the Harrow destroyer (voidsworn_S11, V15_37): "Sunward torpedo tubes comical". The two round deck cowls swelled
out to the mouths and read as megaphones bolted onto the deck. Base: 37e8e158.

**What changed** (in `tools/blender/kits/voidsworn/parts.py` only; the S11 sheet's arguments, TUBE_R and s are unchanged):
- New `_torpedo_casemate(R, depth, gap, s)`: both tubes share one low armoured casemate set into the deck armour.
  - The housing is a wedge sunk into the deck (role mount):
    - a short lip under the mouths;
    - a steep glacis up to a ridge just over the bores (1.2 R above the bore centres);
    - then one long back slope running down into the deck, narrowing aft;
    - its sides fall away in steep cheeks to a short wall in the deck, so it never stands up as a box.
  - On the housing:
    - a riveted brow strap along the ridge;
    - a riveted spine rib up the glacis between the mouths and down the back slope;
    - one forged band round the back slope.
  - Each mouth:
    - a heavy round boss let into the glacis, with 12 rivets on its face;
    - a forged collar with a chamfered lip and a chamfered band, rivets seated on it;
    - the bore sleeve with two loading rings and a dark back;
    - the next torpedo's armoured nose seated in the bore with its ember fuse band.
- `torpedo_pair(cowl=True)` now returns that casemate. `cowl=False` (the bow-cheek sponsons) is unchanged.
- `_torpedo_cowl` (the single-tube deck version, which no sheet uses today) now builds the same casemate round one mouth. The
  Bastion and Hearth rebuilds never get the old megaphone cowl.
- WEAPONS['torp'] text: a sentence added for the deck casemate.

**What stayed the same:**
- The mouths' positions: the muzzles are still (2.68, plus or minus 0.36, 0.47), identical to the before build.
- The reach (0.4 R), the bore radius (0.86 R) and the nose position (the muzzle point sits on it).
- The forward aim, and one launcher (torp F).

**Triangles (S11 bow_launcher):** 3800 before, 3398 after (minus 10.6 percent). S11 outside total: 55202 before, 54458 after.

**Rounds:**
- 4 S11 builds.
- 3 render rounds at samples 12:
  - r1: a tall box with full bands, with a brow strap poking past the housing;
  - r2: the low wedge with cheeks;
  - r3: the glacis rib and a wider frame.
- Then a last boss trim (radius 1.46 R to 1.38 R, so the bosses sit lower against the ridge), and the finals at samples 16 for
  before and after.

**Views:**
- drender.py guns() gains `torpedo_close` (the launcher from the port bow, 35 degrees, from 30 degrees above, frame pad 1.7) and
  `torpedo_cam26` (the battle camera at 26: the game's 45 degree field and 34 degree pitch, port beam, 1920x1080, cropped round
  the launcher and enlarged).
- drender.py also gains an `only=<view,...>` option, so one view can be rendered alone.
- Pictures:
  - voidsworn_S11_guns_torpedo_close.jpg and voidsworn_S11_guns_torpedo_cam26.jpg (after);
  - the same names with _pair (before at 37e8e158, then after).

**Fit check (all seven Sunward sheets after round 2):** S10, S11, S8, S9, S9O, SF3 and SB4 all have CLASH, MOUNT, STRUT, DRESS,
CROSS, ARC, SENSOR, SWEEP, EXHAUST, EXIT and LANE at 0, and weapon match PASS.

**Still weak, and for the combined pass:**
- At the close view the two bosses still read as round cans standing slightly proud of the ridge. That is the "deep riveted
  mouth" read, but a lower TUBE_Z on the sheet would let the housing drop further. I left it, because the mouth position was to
  stay.
- The S11 sheet's feature text still says "deck cowls" (in torpedo_tubes and its change note). The sheet is not this agent's
  file, so it needs a wording fix to say "deck casemate".

## Round 3: smaller, seamless torpedo casemate

Ryan on round 2: "Can we make it a bit more seamless and not quite as large? I don't think our torpedoes are that large." The game
draws the torp round at half size (godot/fx/fx_weapons.gd ROUND_SIZE torp 0.5).

**Sheet changes** (`tools/blender/build_sheets/ships/voidsworn_S11.py`, as the coordinator allowed):
- TUBE_R: 0.15 to 0.095 (63 percent).
- TUBE_Z: 0.47 to 0.34. The bores now sit just clear of the deck.
- TUBE_X: 2.62 to 2.642, so the muzzles stay at x 2.68 (the smaller collar stands out 0.4 TUBE_R). The muzzles are now
  (2.68, plus or minus 0.36, 0.34): the same x and y, z 0.13 lower.
- The "deck cowls" wording now says "deck casemate". This covers the comment lines, the feature text, the armour and break
  notes, and the change note. The internal mark id `tube_cowls` is kept.

**Kit change:** `_torpedo_casemate` is rewritten, with a new helper `_holeplate`.
- **Mouths:** the bores are cut flush through a vertical armour face (a real hole: the face is a rectangle joined radially to
  the bore circle, and the bore sleeve runs back from it). Each mouth has only a thin forged collar standing 0.14 R proud and a
  ring of 8 small rivets in the face. No round bosses.
- **Housing height and length:** the top is flat and no higher than the bores need (1.1 R over their centres, about 0.1 world
  units). The flat roof over the bores is short (1.9 R). Behind it, one long shallow back slope runs into the deck, tapering
  in plan to 70 percent width.
- **Sides:** sloped cheeks fall from the top edges into the deck, so the housing is a low swelling of the deck armour, not a
  part set on top.
- **Ridge and ribs:** the ridge strap is gone. Only a flush spine rib (0.035 R proud) with three rivets runs down the back slope.
- **Bores and footprint:** each bore is dark, with two loading rings and the next torpedo's nose seated inside with its ember
  fuse band. The footprint follows TUBE_R, so the whole launcher shrank with the bore.

**Triangles:**

| S11 | before (cones, 37e8e158) | round 2 (e713b558) | round 3 |
|---|---|---|---|
| bow_launcher | 3800 | 3398 | 2282 |
| outside total | 55202 | 54458 | 53774 |

**Rounds:**
- 4 S11 builds and 3 render rounds at samples 12:
  - r1 was flat and too wide, with a deep face block.
  - r2 was narrower, with a tapered back and a shorter face block.
  - r3 tried leaning the face back above the bores as a glacis. The collars then stood out as hoods, and the sleeves showed
    shading stripes, so it was reverted to r2.
- Final: a small trim of the face block (1.25 R by 1.1 R round each bore), then the finals at samples 16.

**Pictures:**
- voidsworn_S11_guns_torpedo_close.jpg and voidsworn_S11_guns_torpedo_cam26.jpg (after round 3).
- The `_pair` files compare 37e8e158 (the original cones) with round 3.
- The `_round2_vs_round3_pair` files compare e713b558 with round 3.

**Fit (all seven sheets, final):** S10, S11, S8, S9, S9O, SF3 and SB4 all have CLASH, MOUNT, STRUT, DRESS, CROSS, ARC, SENSOR,
SWEEP, EXHAUST, EXIT and LANE at 0, and weapon match PASS.

**Still weak:**
- At camera 26 the launcher now reads as a low step in the deck armour. The two mouths are nearly invisible at that distance, so
  it no longer says "torpedo tubes" from the battle camera. A paint cue (a dark mouth recess or a frost-white rim) would bring the
  mouths back without adding size.
- Close up, the face is still a plain vertical rectangle with sharp edges.
- The cheeks are flat planes; they do not follow the hull's curved upper facets exactly, so the sides read as added planes
  rather than truly grown out of the deck.
- The mouths sit at y 0.36, past the flat deck (half-width 0.33 there), so the casemate has to span the deck edge. Moving the
  bores in toward the centreline (TUBE_Y about 0.26) would let it sit wholly on the flat deck. That is the one change that would
  make it truly seamless, and it moves the muzzles' y, so it is Ryan's call.

## Round 4: the housing as a swelling of the deck armour

The coordinator's note on round 3: the mouths are the right size, but the housing read as a wide, sharp-edged box (a grey slab
across the bow at camera 26, a plain rectangle close up). The lead approved moving the bores inboard.

**Sheet changes** (`voidsworn_S11.py`):
- TUBE_Y: 0.36 to 0.22. The coordinator suggested about 0.26. At 0.22 the collars plus a small margin (half-width 0.33) fit the
  flat deck there (half-width 0.326 at x 2.64). At 0.26 the housing would still bridge the deck edge.
- TUBE_Z: 0.34 to 0.355. With the bores on the deck's crown, the bright rim would otherwise dip into the deck.
- The muzzles are now (2.68, plus or minus 0.22, 0.355): the same x, y moved in by the approved amount, z within 0.015 of round 3.
- The change note now says 0.22 and describes the swelling.

**Kit:** `_torpedo_casemate` is rewritten, and two new helpers replace `_holeplate`:
- `_holeface`: a face shaped to any convex outline round a hole.
- `_ray_poly`: the ray and polygon helper `_holeface` uses.

The new casemate:
- **Width and section:** no wider than the two collars plus 0.12 R. Its section is chamfered all round: a low flat crown, two
  chamfers each side, then a short wall down into the deck. The face uses that same outline, split on the centre line so each
  bore sits in a convex half. The front corners are therefore chamfered, not square.
- **Rake:** above the bores' centre line everything leans back 0.35 (face, crown and rims together). The face is a raked glacis,
  and nothing protrudes into the firing lane below the bores.
- **Back:** the crown fades into the deck over the whole 0.95 run. It is a convex curve through four stations, narrowing to 62
  percent and ending below the deck, so there is no step line. A flush spine rib with six rivets runs down it.
- **Mouths:** each has a dark sleeve (now the 'dark' material), a thin bright forged rim (sworn, outer 1.07 R) standing just
  proud, two loading rings, the next torpedo's nose with its ember fuse band, and a dark back.
- **Roles:** the rim is a mount piece now, because its lower edge meets the deck crown.

**Triangles:**

| S11 | cones (37e8e158) | round 2 | round 3 | round 4 |
|---|---|---|---|---|
| bow_launcher | 3800 | 3398 | 2282 | 2216 |
| outside total | 55202 | 54458 | 53774 | 53738 |

**Rounds:** 3 S11 builds and 1 render round at samples 12.
- The first build failed CLASH: the rim dipped into the deck crown. Raising TUBE_Z to 0.355 and making the rim a mount piece
  fixed it.
- The second build passed.
- Finals at samples 16.

**Pictures:**
- voidsworn_S11_guns_torpedo_close.jpg and voidsworn_S11_guns_torpedo_cam26.jpg were round 4 here; round 5 replaced them.
- The `_pair` files compared 37e8e158 (the original cones) with round 4; they now show round 5.
- The `_round3_vs_round4_pair` files were removed in round 5 (see `_round4_vs_round5_pair`).

**Fit (all seven sheets, final):** S10, S11, S8, S9, S9O, SF3 and SB4 all have CLASH, MOUNT, STRUT, DRESS, CROSS, ARC, SENSOR,
SWEEP, EXHAUST, EXIT and LANE at 0, and weapon match PASS.

**Still weak:**
- At camera 26 (port beam, 34 degree pitch) the casemate is now a soft raised wedge on the bow with no slab. The mouths face
  forward, though, so from the beam they are seen edge-on and do not read as tubes. Only the rims' bright edge shows. From ahead
  or the bow quarter they read clearly.
- If the tubes must read from the beam, the options are paint (a dark mouth recess on the face) or a small dark slot or ember
  fuse showing on the crown. Either is a design call.
- Close up there is a thin dark sliver where the housing's foot wall meets the deck crown on the outer side. It is minor, and
  the paint stack's AO should soften it.

## Round 5: the bore holds the torpedo the game draws (Codex on PR 2446)

Round 5b below supersedes this section's bore sizes and look, which were sized for the uncapped accent pulse (1.6). The
analysis and the test still stand.

Codex placed the checked-in Sunward torpedo at both launch points at battle scale: the accent round (pulse 1.6) cut both rims.
The sweep here finds more than that: at round 4's bore (0.082) even the plain 1.0 round touched the rim, sleeve, loading
rings, bore floor, seated nose, casemate and deck.

**The drawn round** (model units of the sheet; world = model x 1.602):
- The hull is drawn 9.5 x 1.6 = 15.2 long, and the model is 9.488 long, so S is 1.602.
- ka = max(15.2 / 24, VIS_K_FIRE 0.75) = 0.75. The round is drawn at rk = 0.75 x pulse x ROUND_SIZE 0.5 (0.375 world at 1.0,
  0.6 at 1.6). It starts with its origin on the muzzle and slides 3.5 x 0.75 x pulse world straight out along the tube.
- voidsworn_torp.glb: body radius about 0.30, the stern fins' tips at 0.417, and the tail 1.187 behind its origin.
- Fin-tip radius: 0.098 at pulse 1.0, 0.109 at 1.12 (the largest plain pulse) and 0.156 at the 1.6 accent.
- The tail at release sits 0.278 behind the muzzle at 1.0 and 0.444 at 1.6. Half the round starts inside the tube.
- For a level tube, LAUNCH_MAX_RISE never applies. `_launch_dir` keeps the tube's own axis and lowers only a tube that
  points more than 20 degrees up. The sweep still reports a slide tipped 20 degrees up as a worst case. It touches the sleeve
  at 1.12 and 1.6: the round pivots about the muzzle, so its tail drops 0.15 inside the bore. Clearing that would take a bore
  about 0.3, twice this one again.

**Changes:**
- Kit: `_torpedo_casemate` takes R as the bore radius, plus a `tail` (how far behind the muzzle the released round's tail
  sits).
- Rim: inner radius 1.025 R and outer 1.12 R, standing 0.1 R proud of the face.
- Rings, nose and floor: the loading rings, the seated nose and the bore floor start 0.12 R behind that tail.
- Crown and section: the crown runs flat over the bore, then fades over the rest of the run. The section's chamfers are
  scaled to the larger R.
- `torpedo_pair` passes `tail` through.
- Sheet: TUBE_R 0.095 (bore 0.082) to 0.165, so the bore grew 2.0 times. TUBE_TAIL is 0.45 and TUBE_Y is 0.22 to 0.195 (the
  rims sit a thin web apart). TUBE_Z is 0.355 to 0.45, so the round's fins clear the deck ahead of the muzzle. TUBE_X is 2.642
  to 2.664, keeping the muzzles at x 2.68. The run is 0.95 to 1.3.

**Clearances:** the closest approach to the round's envelope over the whole slide. The envelope is the fins swept all round,
so it is conservative.

| piece | pulse 1.0 | pulse 1.12 | pulse 1.6 |
|---|---|---|---|
| rim | 0.070 | 0.058 | 0.012 |
| sleeve | 0.066 | 0.054 | 0.0075 |
| loading rings | 0.204 | 0.170 | 0.042 |
| bore floor | 0.437 | 0.403 | 0.270 |
| seated nose | 0.225 | 0.192 | 0.058 |
| casemate | 0.066 | 0.054 | 0.0075 |
| hull | 0.076 | 0.062 | 0.006 |

The sleeve is the bore wall, so the sleeve and casemate rows are the same surface.

**The test** (the Board: so this cannot come back):
- tools/torpsweep.py runs inside dbuild.py on every sheet with a torp launcher. It sweeps the real glb at pulse 1.0, 1.12 and
  1.6 from each launch point.
- Any touch counts in fit_counts as TORP_SWEEP. fitgate.py lists TORP_SWEEP as required, so a missing count fails too.
- torpsweep_selftest.py: a planted round 4 bore fails (12 touching poses), and so do fittings at the mouth. The sheet's bore
  passes. A sheet with no torp launcher scores 0.
- Planted in a real build (TUBE_R 0.082), dbuild fails with "fit count TORP_SWEEP = 6".
- tools/torpclear.py prints the same sweep piece by piece.

**Triangles:**
- bow_launcher: 2,216 to 2,504.
- S11 outside: 53,714 to 52,602. The hull kind drops 19,548 to 18,148, the plating where the larger casemate now sits.

**Look:** visibly larger at camera 26. The casemate is now a tall chamfered block on the bow, about twice round 4's height
above the deck (about 0.39 against 0.2), and wider. It is no longer the low swelling Ryan saw. Pictures:
- `_round4_vs_round5_pair` and the updated `_pair` files.
- voidsworn_S11_guns_torpedo_close.jpg and voidsworn_S11_guns_torpedo_cam26.jpg.

The bore cannot stay small while the game draws the accent torpedo 0.156 across its fins. A game-side cap would keep the small
casemate, for example the torpedo's accent pulse held to the plain range (1.12), or a smaller ROUND_SIZE for the torp. With
the cap at 1.12, the bore would be about 0.115 (1.4 times round 4) with the tail at 0.31. That is a godot/ change, outside this
job: a call for the Board and Ryan.

**Fit (all seven sheets, final):**
- S10, S11, S8, S9, S9O, SF3 and SB4 all have the 11 counts plus TORP_SWEEP at 0, and weapon match PASS.
- Outside totals: S10 93,308, S11 52,602.

## Round 5b: the small casemate again, with the game's torpedo pulse capped at 1.12

This is the variant the coordinator recommended to Ryan. The game will cap a torpedo's drawn pulse at the plain range,
min(pulse, 1.12), so an accented torpedo is drawn at 1.12, never 1.6.
- The cap is a godot/ change. It lands in issue 2465 (PR 2489); this branch does not touch godot/.
- Until PR 2489 merges, an accented torpedo is still drawn larger than this bore.

**Sweep:**
- torpsweep.py now sweeps pulse 1.0 and 1.12 only, and its header says why (the cap, issue 2465). **Superseded at the next commit:** the game applies the size twice (volley size x pulse size, up to 1.6 x 1.6), so the sweep now tests the product and only trusts a TORP_PULSE_CAP that the game uses in a min() on the drawn scale; the slide always runs the full raw travel.
- The selftest uses the same sizes. The planted round 4 bore (0.082) still fails, because the 1.0 round's fins (0.098) are
  larger than it.

**Sheet:** the smallest bore that holds the 1.12 round with its tail inside the tube, keeping round 4's place and proportions:
- TUBE_R: the bore is 0.116, 1.41 times round 4's 0.082 (round 5 had 0.165). The 1.12 round's fin tips reach 0.109.
- TUBE_TAIL 0.32: the 1.12 round's tail sits 0.311 behind the muzzle at release. The bore floor is 0.505 behind the muzzle.
- TUBE_Y 0.2 (round 4: 0.22). TUBE_Z 0.392 (round 4: 0.355). TUBE_X 2.668, so the muzzles stay at x 2.68. The run is 1.0
  (round 4: 0.95).
- TUBE_Z 0.38 failed the sweep: at release, the 1.12 round's fins touched the deck inside the bore (gap -0.007).
- The kit is unchanged from round 5: R is the bore, the rim's inner radius is 1.025 R and its outer 1.12 R, and the fittings
  sit behind the tail.

**Clearances:** the closest approach to the round's envelope over the whole slide, in model units. The envelope is the fins
swept all round, so it is conservative.

| piece | pulse 1.0 | pulse 1.12 |
|---|---|---|
| rim | 0.020 | 0.0086 |
| sleeve and casemate | 0.017 | 0.0057 |
| loading rings | 0.064 | 0.033 |
| bore floor | 0.227 | 0.194 |
| seated nose | 0.079 | 0.046 |
| hull | 0.019 | 0.0050 |

The worst case, a slide tipped 20 degrees up, still touches the sleeve and the deck. The game never tips this level tube.

**Triangles:**
- bow_launcher: 2,504 (round 4: 2,216).
- hull: 19,308.
- S11 outside: 53,762 (53,714 at 256d57b6).

**Look at camera 26:** close to round 4. It is the same low casemate in the same place, with slightly larger mouths. Two
differences:
- The front is about 0.07 taller than round 4's (crown at 0.534 against 0.461).
- The flat crown runs a little further back before it fades, so from the beam it reads as a slightly firmer raised block,
  where round 4 was a softer wedge.

**Look close up:** two thin bright rims sit flush in a chamfered, raked face. The mouths are 1.4 times round 4's.

**Pictures:**
- voidsworn_S11_guns_torpedo_close.jpg and voidsworn_S11_guns_torpedo_cam26.jpg (round 5b).
- The `_round4_vs_round5_pair` files compare round 4 with round 5b.
- The `_pair` files compare the original cones with round 5b.

**Fit (all seven sheets, final):**
- S10, S11, S8, S9, S9O, SF3 and SB4 all have the 11 counts and TORP_SWEEP at 0, and weapon match PASS. **S11's TORP_SWEEP 0 is with the game cap (TORP_PULSE_CAP 1.12 on the drawn scale) simulated;** on the pinned game without it, S11 fails TORP_SWEEP on purpose until issue 2465 (PR 2489) lands.
- Outside totals: S10 93,308, S11 53,762.
