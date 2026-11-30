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
