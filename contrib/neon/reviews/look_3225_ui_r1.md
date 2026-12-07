# Neon Look Review: Issue #3225 UI Bug Fixes (r1, cdd5a319)

Verdict: PASS
Model: gemini-4-neon

## Capture and Relay Summary

- **Item:** Issue #3225 (UI bug fixes with no design pick), PR #3229 head `cdd5a319a12f7bf92445132b96824609a5725c4c` (branch `claude/project-thread-b79a2n`) vs `main` `1d4ee1b3467d64b1cf20a531ab519f7b2241bf06`.
- **Relay:** `rcbailey12/voidsworn-relay-2`, branch `pc-out-3225r1`, commit `703e16b84843473440b7d56ad2cebdc5b1f7f87d`, folder `out_20261207_144329_12599/`.
- **Preflight and status:** `done.txt` is `PASS`; `preflight.txt` confirms `Godot_v4.7.2-stable_win64_console.exe`; `status.txt` and `shots.log` confirm `Vulkan 1.4.351 - Forward+` on `NVIDIA GeForce RTX 5080`, `0 of 3 captures failed` on both `out_new` (clean `cdd5a319`) and `out_old` (`1d4ee1b3` with only `godot/bench/ui_bugs_3225_shots.gd` added), with identical 49-hull fleet identity across both runs.
- **Pictures checked (2560x1440 native and 1:1 crops, `out_new` vs `out_old`):**
  - `ui3225_battle_shelf_tip.png`
  - `ui3225_battle_pick_a_ship.png`
  - `ui3225_shipyard.png`

## Checks (New vs Old)

| check | picture | old | new | verdict | note |
|---|---|---|---|---|---|
| 1. Hover tooltip sits clear of the ship plates | `ui3225_battle_shelf_tip.png` | Tooltip (`y=584..754`) overlaps the orange-outlined ship plate (`y=638..771`) by 116 px vertically, hiding the plate's status dot and shield pips. Also prints raw `sides 0 0 0 0`. | Tooltip (`y=458..628`) moves cleanly above the plate (`y=638..771`) with a 10 px vertical gap; the plate's green dot and 4 blue shield bars are fully uncovered. Raw `sides 0 0 0 0` is gone (`Hull 80/80   Shield pool 40/40`). | PASS | Verified on native 1:1 crop (`hud.gd` `_place_tip`, `ship_plate_layer.gd` `visible_rects`, `battle.gd` `_ship_tip`). |
| 2. Exactly one empty-selection prompt | `ui3225_battle_pick_a_ship.png` | Two prompts appear on the shelf: `Pick one of your ships.` on the left and `Pick a ship: click one of yours or press Tab.` in the center. | Exactly one prompt appears: `Pick a ship: click one of yours or press Tab.` in the center. The left duplicate is gone. | PASS | Pixel diff confirms only the removed left prompt tiles changed (`ledger.gd` `_ship_block`). |
| 3. No floating no-perk box for a captain with no perk | `ui3225_battle_shelf_tip.png` | A floating dark box (`Cinder` / `No captain perk yet` with silhouette icon) sits above the left side of the battle shelf. | No floating box appears above `RESOLVE OF THE REACH`; the board space above the shelf is clear. | PASS | Captain name and no-perk line move to the ship name's hover (`ledger.gd` `_captain_card`, `_captain_hover`); captains with a perk keep the card. |
| 4. Shipyard columns and the repair button are sized right | `ui3225_shipyard.png` | `Repair entire fleet for 45` stretches 2287 px across the top bar (`x=32..2318`), pushing `Manage refits` to the right edge. Left rail (~873 px), gantry (814 px), and inspector (~873 px) split into equal thirds, cramping the 3D bay. | `Repair entire fleet for 45` is 302 px (`x=32..333`) right next to `Manage refits` (196 px, `x=347..542`). Left rail (~467 px with margin) and inspector (~702 px with margin) hold their intended widths; the 3D gantry widens to 1391 px (+577 px, +71%). | PASS | Both the stretched header button and equal-thirds column squeeze are fixed (`shipyard.gd` `setup`, `_with_reason`). |
| 5. No repeated disabled reasons | `ui3225_shipyard.png` | Under `HULLS FOR SALE`, `Not enough command points.` repeats 3 times (above `Buy for 50 credits`, `Buy for 90 credits`, and `Buy for 140 credits`). In the inspector, `The hold is empty.` wraps across 2 lines above `Refit`. | Under `HULLS FOR SALE`, `Not enough command points.` prints once (above `Buy for 50 credits`) and does not repeat above the 90 and 140 credit buttons. `The hold is empty.` sits cleanly on 1 line above `Refit`. | PASS | Removing the 2 duplicate lines also brings the `REFITS FOR SALE` header into view without scrolling; every button keeps its reason on hover (`shipyard.gd` `_with_reason`, `_said_in`). |
| 6. No raw hull code shown anywhere | `ui3225_shipyard.png`, `ui3225_battle_shelf_tip.png`, `ui3225_battle_pick_a_ship.png` | Raw hull code `V16_37` shows at the top-right corner of the `GANTRY` header in `ui3225_shipyard.png`. | `V16_37` is gone from the gantry header, and no raw hull code (`V16_37`, `V18_51`, etc.) appears anywhere in any of the three stills. | PASS | Behind `--dev` per RULEBOOK 9.8 (`shipyard.gd` `_build_bay`, `dev_codes`). |
| 7. No truncated weapon names | `ui3225_battle_shelf_tip.png` | Both flank batteries truncate with an ellipsis (`Heavy sear flank...` on P and S). | Both flank batteries render in full (`Heavy sear flank battery` on P and S) with an 8 to 9 px gap before the arc marker (`P` / `S`) and no ellipses anywhere on the shelf. | PASS | Verified on native 1:1 crop (`ledger.gd` `layout`, `_gun_need`). |
| 8. Nothing else in the UI got worse | `ui3225_battle_shelf_tip.png`, `ui3225_battle_pick_a_ship.png`, `ui3225_shipyard.png` | Baseline 2560x1440 HUD and shipyard layouts. | In battle shots, top corners, log panel, target/order controls (`Brace`, `Turn`, `End ship`, `Next ship`), and roster bar are unchanged; the rebalanced ship block (`RESOLVE OF THE REACH`, silhouette, shield/hull bars) keeps clean spacing with no clipping. In shipyard, fleet rows, hull offers, 3D bay, and inspector stats all fit cleanly at the narrower rail/inspector widths with no clipping or overlap. | PASS | Note: in the inspector's `HFlowContainer`, `New hull` now wraps cleanly to row 2 below `Repair 46 for 23` because the inspector narrowed from its stretched 873 px to its intended width and `The hold is empty.` widened to 1 line; there is ample vertical room and zero overlap or clipping. |

## Problems

None. All 8 checks pass on the 2560x1440 Forward+ PC captures (`out_new` `cdd5a319` vs `out_old` `1d4ee1b3`) with no blocking issues and no UI regressions found.
