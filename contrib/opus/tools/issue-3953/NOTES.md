# Issue 3953: Sunward radiators and vents, dark forged iron over recessed furnace heat

Ryan, Dec 14 2026, on the R547 stills (`fixed_1214_voidsworn8` @ 0ee8cba4): "the color and approach for the radiators and
vents really stands out and looks unfinished across all ships. It looks like single note patches of orange and yellow. Fix
the sunward radiators first."

## Cause

The Sunward stack (`tools/blender/kits/voidsworn/stack.py`) draws a light in one of two ways. Zones named in `ENGINE_GLOW`
bake into the ship's one emission map through `engine_glow_nodes`. Any other glow zone gets `glow_material()`: one emission
colour, no texture. Per spot in Ryan's crops:

| Crop | What it is | Old path |
|---|---|---|
| S9O spire caps, flat tan blocks | `capcrown` (`sun_tip`) under pale `sun_gold` cap bars and band | flat `p3_sun_tip` + gold trim paint |
| S8 Sear bustle, safety-orange stripes | `finglow` slabs (`embar`), wider than the light `sworn` blades and only 0.02 under their tops | on the map, but `glow_vertex` gives every non-radiator piece `ps_kind 2` with R fixed at 0.5: one flat colour |
| V18 "deck vents", butter rectangles | the `CMDP`/`CMDS` command slits (`slit()` glass, zone `glow`); the `GUIDE` slits too | flat `p3_window` |
| S11 flank louvre bed, candy-bar slats | `vent()` back plate (`ember` on a non-engine part) under thin `siron` slats covering about 22 percent | flat `p3_vent` |

Found while proving: the V18/V17 open-fin stack core (`embar`, `ps_kind 1`) is seen side on as one flat orange band,
because `B` (out along the fin) is 1 across a whole side face.

## Fix (only `kits/voidsworn/stack.py` and `kits/voidsworn/parts.py`, R584)

- **Furnace bed, `ps_kind 4`** (`stack.furnace_nodes`, `FURNACE`, `FURNACE_RAMP`). `sun_tip`, `ember` and `glow` on any
  part that is not an engine bell join `ENGINE_GLOW['extra_zones']`, so they bake into the emission map like `sun_window`.
  `glow_vertex` hands them to `_furnace_vertex`. That splits the bed's mesh per face (no visible change on a flat-shaded slab)
  and writes face-local coordinates from each island's principal axes: R across the face's short side, B along its long side,
  G the bed's own random. The shader grades charred black iron at the walls, then cherry-umber, deep cherry, ember orange and
  molten amber-orange to a hot core a little off centre. Each bed has its own heat and a slow mottle. Peak 0.68, under the
  0.8 glow threshold, B < G < R at every stop. Engine throats, plugs and linings are untouched: `bake_engine_glow` routes
  `part_kind == 'engine'` before `glow_vertex`.
- **Spire caps** (`radiator`): the crown bed is sunk 0.022 under the cap's top line beneath dark forged cooling bars (`siron2`,
  0.016 wide, about 0.055 apart). The end blocks are dark forged iron, not `sun_gold`. The band is oil-dark `sun_bronze`. The
  waist vent joins the crown's `sun_tip` bed. The cap's outline from above and the side is unchanged: bar tops are the old
  end-block tops.
- **Spire cores** (`ps_kind 1`): A carries the fore-and-aft place, and the core cools by up to 0.62 toward its posts
  (`SPIRE['ends']`). R347's root-to-tip level is otherwise unchanged.
- **Sear bustle** (`_sear_turret`): blades dark forged `siron`, 0.03 thick (was light `sworn`, 0.024). The slot glow is
  `ember` (furnace bed) with its top 0.07 under the blade tops (was 0.02). Iron cheek plates close the slot ends.
- **Louvres** (`vent`): slats are dark forged `siron2` blades, 0.36 of their pitch thick and pitched 0.26 across, so face on
  the iron covers about 0.6 of the bed.
- The flat `GLOW_FLAT` rows stay (`emissive_audit` and `warm_shell_selftest` read them). No Sunward ship now carries
  `p3_sun_tip`, `p3_vent` or `p3_window`. `godot/` names `p3_window` only on synthetic test materials
  (`idle_motion_check.gd`, asserting it is not a lamp) and in the bench anchor overlay's fixture list.

## Proof

FILLED BELOW AFTER THE RUNS.
