# Glasswright weapons, run 1

Refs #2964. Private pilots only. No installed hulls change in this run.

| Hull | Bow Iris | Rolled flutes | Folded buds |
| --- | --- | --- | --- |
| I8_37 Ark | L1, L2 | O1 | O2, O3 |
| I15_11 Prism | L1, L2 | | O1 |
| I16_11 Aperture | L1 | | O1 |
| GV2 Starling | | | G1 |

The three Needle domes are removed. Lancet shards and Star torpedo, Sliver shards and the bomber tube stay as fitted.
The Ark's drive lenses and the Aperture's hangar lenses are not weapon parts.

## Method

Use the [Prism sheet](../../ship_pipeline/build_sheets/ithar_GP1/README.md),
[Ark sheet](../../ship_pipeline/build_sheets/ithar_CD5/README.md) and
[Aperture sheet](../../ship_pipeline/build_sheets/ithar_GA1/README.md) as the starting hulls. The issue 2959 hard-point
table replaces only their weapon geometry. The existing sheets and their historical renders are unchanged.

The new rims seat on the original pearl surface, the blades retract into the bow, and the flash uses the in-skin exit.
The old socket frames and ship fit envelope stay fixed. The tracking mounts use the stock pearl and silver paint,
one aim joint and a fixed root. Their FX muzzle follows the joint without moving the authoring marker.
The pilot's stage 7 `manifest_entry.json` and export report beside each GLB record the costs and point counts.
The stage 5 detail floors stay at 0.47 degrees normal relief, 0.020 colour contrast and 0.010 roughness spread.

| Private pilot | Triangles including mounts | GLB and maps | Normal relief | Colour contrast | Roughness spread |
| --- | ---: | ---: | ---: | ---: | ---: |
| I15_11 | 572,324 | 45.27 MiB | 2.33 degrees | 0.089 | 0.067 |
| I8_37 | 460,328 | 81.39 MiB | 2.88 degrees | 0.098 | 0.065 |
| I16_11 | 491,080 | 42.89 MiB | 2.70 degrees | 0.069 | 0.067 |

The gun paint-density advisory still reads below the hull average. It does not waive a detail floor. The cam review
should check that the folds and flutes carry the same striation and sheen as their neighbours.

## Review gate

The checked exports and receipts are in the PC Board folder `board/issue-2964/pilots`. The four weapon exports retained
all 53 fitted frames. The mount sweeps found no gaps at rest, at mid-travel, or at either arc limit. The stock comparison
accounts for one inherited Ark ribbon join and eight inherited Aperture joins around its hangar trim and parked craft.

Check the private GLBs with `check_export.py`, `weapon_hardpoints_selftest.py`,
`contact_check.py --weapon-sweep`, and `res://fx/test/glasswright_weapon_check.gd`. For the Ark or Aperture, pass
the corresponding untouched stage 7 GLB to `contact_check.py --baseline` to distinguish existing joins from new ones.
The comparison retains any failure where the contact geometry changed or new faces became fringed.

After the checks and review, the Board loads these exact GLBs and their sibling maps into a private game cache
and captures cam 26 and 170. The pictures must identify I15_11, I8_37 and I16_11 and retain capture provenance.
Ryan's OK goes in the issue before any final rebake or install (R547).
