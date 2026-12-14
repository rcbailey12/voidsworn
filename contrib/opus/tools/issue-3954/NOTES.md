# Issue 3954: Hullbreaker running lamps and the A17 neck turrets

Branch `opus/issue-3954`, from main 253e4d7b4. The R547 bake `fixed_1213_corsair5` @ 86c761ac is BEFORE.

## What changed

1. **Flat orange running-light discs retired** (`tools/blender/kits/hullbreakers/stack.py`).
   Neon (comment 7689567007) measured flat traffic-cone stickers on every ship: A16 3,184 px, A17 738, A18 346, A19 744,
   A20 756. The cause was `RUNNING_LIGHTS`, which made the shared paint stack lay a flat iron disc and a flat `light` lens
   on every lamp. It is now `None`, the pattern the Eclipse, Meridian and Sunward stacks already use.
   - Each lamp's lens dome bakes through the engine emission map (`SHIP_GLOW`, `glow_vertex`, `engine_glow_nodes`). It
     has a radial ramp (`LENS`): a small amber-hot core falling to deep red and near-black at the rim, with a per-lamp
     gain spread. The peak is 0.44 x 1.15 x 1.10 x 1.3 (look.gd corsair emit) = 0.72, under the 0.8 glow threshold.
   - Craft (KF1, KB1CC) keep the flat `p3_light`. `fx_weapons.gd _dark_nozzle` darkens their engine map until
     ignition, so a lens there would stay dark.
   - Lens tune, measured on the A17 lens (centre / outer, sRGB):
     - BEFORE: [206,73,54] / [172,51,33];
     - run 1: [182,111,69] / [101,43,21], read amber-orange;
     - run 2 (kept): [177,89,52] / [79,30,16].
2. **Guard cage over every lens** (`tools/blender/kits/hullbreakers/identity.py`, `recessed_running_lamp`).
   - Ryan approved Astra 6.3's suggestion on Dec 14: two upright dark-iron bars and one cross rib (`<fid>_body_iron`).
     They sit in front of the lens dome at 0.90r to 1.00r. Their ends bury in the collar's front lip, clear of the brow
     hood.
   - The Board's brief said `kits/corsair/`. No such folder exists: the Hullbreaker kit is `kits/hullbreakers/`, and the
     cage lives there.
   - `identity_selftest.py` now lets a lens ray stop only on its own cage, at most 40 percent of that lens's rays.
     Measured: 10 of 50 per lamp (20 percent). Every other ray must still be clear, and `body_iron` is now a required
     lamp part.
3. **A17 neck turrets P1/S1 seated** (`tools/blender/build_sheets/ships/corsair_A17.py`).
   - The bare 0.70 x 0.70 x 1.22 stilts are gone. Each turret now sits in a broad plated soot shoulder housing out of
     the neck deck, its roof level with the fore block spine at 1.56, on a squat stepped iron barbette (a base plate and
     a chamfered collar).
   - The turret keeps its seat (3.25, ±1.3, 1.92; R240 ring height). Its hardpoint, arcs, contract and the B-1 seam are
     unchanged: the selftest reports hardpoint_parity EXACT and seam parity with origin/main on all five ships.
   - An earlier run moved the turret 0.15 aft to open a gap to the dish. The selftest caught the hardpoint drift, and
     the move was undone (commit 126db08).

## Checks (head 126db08b, Blender 4.5.14, bakes on the RTX 5080 through OptiX, one at a time)

`preflight.sh` covers stage 4 (sheet_hull, sheet_contract_selftest, audit, audit_selftest), a stage 5 bake (4096, 4
samples), detail_check and stage 7 (export7, check_export, check_export_selftest).

| ship | preflight | relief | albedo | roughness | production 86c761ac / 0490f5c8 |
|---|---|---|---|---|---|
| A16 C19_51 | PASS (bake 212 s) | 5.02 | 0.283 | 0.201 | 4.59 / 0.284 / 0.202 |
| A17 C15s_23 | PASS (bake 151 s) | 4.80 | 0.274 | 0.197 | 4.42 / 0.276 / 0.198 |
| A18 C13s_23 | PASS (bake 176 s) | 4.30 | 0.284 | 0.194 | 3.93 / 0.285 / 0.194 |
| A19 C14s_23 | PASS (bake 173 s) | 4.45 | 0.286 | 0.204 | 4.08 / 0.288 / 0.204 |
| A20 C16s_23 | PASS (bake 178 s) | 4.08 | 0.314 | 0.203 | 3.72 / 0.316 / 0.204 |
| KF1 | PASS (bake 76 s) | 4.69 | 0.207 | 0.175 | 4.39 / 0.208 / 0.175 |
| KB1CC | PASS (bake 72 s) | 3.64 | 0.172 | 0.147 | 3.15 / 0.173 / 0.148 |

Floors: relief 1.26, albedo 0.160, roughness 0.070.

- **identity_selftest** (all five ships): PASS for every ship. Each reports clash 0, weapon_match PASS, audit PASS,
  break_crosses 0 and hardpoint_parity EXACT. The run then stops on `sheet_fixture_hash.check()`: see "Open" below.
- **Fit check A17** (`fit_check.py`): WEAPON_MATCH PASS 0, and every FIT_COUNTS entry is 0.
- **stale_bakes `--pin HEAD`**:
  - `fixed_1213_eclipse`, `fixed_1214_station`, `fixed_1214_meridian7`, `fixed_1214_ithar7c`: REBAKE (0). Eclipse and
    Meridian show CHECKS for tools/recipe/audit.py, which comes from main, not this branch.
  - `fixed_1213_corsair5` A16 to A20, and craft4 KF1 and KB1CC: REBAKE (expected).
  - craft4 `hegemony_HB1` shows REBAKE from Meridian files changed on main since that run.
- **Isolation**: `git diff origin/main HEAD -- tools/blender/kits/shared/ tools/recipe/ tools/colab/ godot/` is empty.

## Open: the A16 seam fixture record

`tools/recipe/sheet_fixture_hash.py` hashes `kits/hullbreakers/identity.py`. The cage changes the A16 model, so the
committed pair `godot/fx/test/fixtures/C19_51_unbaked.{sheet.txt,glb.gz}` is now stale. CI (`require_fresh_a16`) fails
the PR until the pair is refreshed with `python tools/recipe/sheet_fixture_hash.py --bake <blender>` and both files are
committed. This job's brief forbids edits under `godot/`, so the refresh is left to the Board.
A local `--bake --out` at 126db08b gives MODEL CHANGED, as expected (committed glb sha256 44ff6e7a..., 14,311,512 bytes;
fresh 1da4bc09..., 14,370,872 bytes; the difference is the cage geometry). `--compare` exits 4.

## Look notes for the review

- No running lamps face up from a deck any more. The old flat discs on roofs and decks were stack stickers, not lamps.
- KF1 lost its tiny stack discs and now shows no running lights. KB1CC keeps its flat bore lights.
- AgX shifts deep red toward orange at high exposure. The lens ramp is tuned under the battle rig, not the raw value.
- `check_stack.py` fails on unmodified main as well (`new.CONCEPT == old.CONCEPT`; its baseline 1a536dcd predates the
  CONCEPT edits). It is not in the preflight chain.

## Files here

- `preflight.sh`: the stage 4, 5 and 7 chain for one ship, on the GPU.
- `fit_check.py`: the weapon-match and clash counts for one sheet.
- `shots.py`: sheet blend renders.
- `glb_shots.py`: GLB renders on one fixed sun rig.
- `lamps.py`: prints lamp lens centres.
- `compose.py`: builds a labelled BEFORE | AFTER sheet, at most 720 px tall.
- `*_before_after.jpg`: the proof sheets.
