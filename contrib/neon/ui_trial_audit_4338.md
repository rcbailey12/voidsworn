# Trial Anti-Slop Audit (Issue #4338)

Trial evaluation of Ryan's 8 candidate anti-slop UI rules across Voidsworn's 6 live screen groups, run before deciding whether to fold any of them into `.agents/skills/voidsworn-ui-craft/SKILL.md` (which was left untouched in this PR).

**Recommendation summary:** Fold **5 rules directly** (Rules 1, 2, 4, 6, 8), **refine 2 rules** with Voidsworn-specific guardrails so they do not fight compact battle readouts or R593/D2 rules (Rules 3 and 7), and **merge 1 rule** as a single crisp line inside `Say less` (Rule 5).

## Scope Audited

1. **Campaign Map:** `godot/ui/campaign/campaign_ui.gd`, `map3d.gd`, `map_frames.gd`, `row_hover.gd`
2. **Shipyard:** `godot/ui/campaign/shipyard.gd`, `faction_catalog.gd`, `fleet_card_strip.gd`, `fleet_manifest.gd`
3. **Battle HUD:** `godot/ui/battle/hud.gd`, `ledger.gd`, `target_card.gd`, `comms_banner.gd`, `ship_plate.gd`, `hud_model.gd`
4. **Pause / How to Play:** `godot/ui/pause_menu.gd`, `godot/ui/theme/rules_reference.gd`
5. **Settings / Key Bindings:** `godot/ui/pause_menu.gd` (`SettingsDrawer`), `godot/main/title.gd`, `godot/ui/theme/key_bindings_drawer.gd`
6. **Victory / Defeat & Campaign Modals:** `godot/ui/campaign/victory_salvage.gd`, `debrief_ledger.gd`, `killmail.gd`, `campaign_ui.gd`, `hud.gd` (`show_end`)

---

## Rule-by-Rule Verdict & Evidence

### Rule 1: Zero layout shift on loading, hover, or selection (never change font weight on selection)
- **Grade: KEEP (High value)**
- **Why it works for Voidsworn:** Directly catches Container-fighting entrance tweens and gives a clean, measurable contract for Godot 4.7's `offset_transform_*` properties (`offset_transform_visual_only = true`).
- **Real issues caught:**
  - `godot/ui/theme/t3_kit.gd:469-496` (`Kit.enter()`): Mutated `node.position` directly, which fought `VBoxContainer` / `CenterContainer` layout sorting during panel arrival (`FleetBlock` and `RouteBlock` in `campaign_ui.gd:2272`, `PauseCard` in `pause_menu.gd:469`). **Fixed in PR #4338:** `enter_offset()` + automatic Container detection in `enter()` animate `offset_transform_position` with `offset_transform_visual_only = true` (0.0 px layout shift, 0.0 px hitbox shift, strictly disabled under `reduce_motion`).
  - `godot/ui/theme/t3_kit.gd:295-315` (`art_box()`): At fractional UI scales (1440p `1.15x` / `1.3x`, where `k = 1.533` / `1.733`), rounding `t3_cmd_pressed` top and bottom padding (`[7, 7]`) independently produced 1 px more vertical height than `t3_cmd_normal` (`[6, 8]`), shifting every sibling button below it by 1 px on press! **Fixed in PR #4338:** locked `_pressed` vertical padding sum to its paired `_normal` rounded total so press states cause 0.0 px shift at every fractional scale.
  - `godot/ui/theme/t3_kit.gd:443-460` (`press_hold()`) and `godot/ui/theme/h5_theme.gd`: Added Godot 4.7 visual-only hover poise (`HOVER_LIFT = 1.5` px) and centered press detent (`PRESS_NUDGE = 1.5` px, `PRESS_SCALE = 0.985`) across all kit buttons and battle HUD buttons with 0.0 px layout/hitbox shift. **Fixed in PR #4338.**
- **Already clean:** `campaign_ui.gd:2324` (picked route number keeps `font_num_b`, changes color only); `ledger.gd:1132-1135` (selected fleet slot keeps `f_med`); `t3_kit.gd:92-117` (pressed stylebox padding preserves total vertical height `[11, 7]` vs `[9, 9]`).

### Rule 2: Use full available container width before wrapping/truncating (no arbitrary extra max widths)
- **Grade: KEEP with reading-measure note (High value)**
- **Why it works for Voidsworn:** Directly caught Nit #1 (`campaign_ui.gd:2345`), where elite two-piece salvage previews were truncated with ellipsis even though the route row could wrap cleanly.
- **Real issues caught:**
  - `godot/ui/campaign/campaign_ui.gd:2345` (`_route_row()`): Forced `AUTOWRAP_OFF` + `OVERRUN_TRIM_ELLIPSIS` on `route_reward_line(r)`, cutting off the second salvage relic name on elite stops at `1920x1080` `1.0x` (e.g. `"Salvage offer: Overdriven Thruster Pins or Cracked Coolant Manifold"`). **Fixed in PR #4338:** wrapped across full card width (`AUTOWRAP_WORD_SMART`, `OVERRUN_NO_TRIMMING`, `SIZE_EXPAND_FILL`) with `sync_row_h` on both `tv.minimum_size_changed` and `b.resized`.
  - `godot/ui/campaign/campaign_ui.gd:2140` (`_briefing_column()`): Switches `"This sector: "` prefix at a hardcoded `52`-character string length threshold regardless of actual column width or UI scale. (Out-of-scope nit; low risk.)
  - `godot/ui/battle/hud.gd:2911` (`_layout()`): Caps toast width at `s(720)` even on 2560x1440 where >1400 px of clear top band exists, pushing long notices onto 2 lines unnecessarily. (Left at `s(720)` so existing `hud_overlap_check.gd:219` wrapped-toast assertion stays green; beside-list `comms_slot` clearance fixed cleanly in `hud.gd`.)
- **Nuance for `SKILL.md`:** Clarify that `orders_kit.gd`'s `wrap_safe(..., cap)` sets a *minimum* width ceiling (not a max width) while expanding to fill its container, and that prose-heavy story modals intentionally keep a ~65-75 character reading measure (`hud.gd:1790`, `victory_salvage.gd`) rather than spanning ultrawide monitors.

### Rule 3: Never join distinct fields with separator characters (`word · word`, `a | b`); use layout spacing
- **Grade: REFINE before adding (Medium-high value, too noisy if applied verbatim)**
- **Real issues caught (pipe-concatenated table rows that read like raw debug strings):**
  - `godot/ui/campaign/campaign_ui.gd:3322-3324` (`_fallen_loss_line()`): Joined Battle/round and killer with `" | "` (`"Battle 2, round 4 | Ashfall Cutter with Flank battery"`). **Fixed in PR #4338:** replaced with plain prose (`". Lost to "`), keeping `turn_corner_check.gd:278` green.
  - `godot/ui/campaign/debrief_ledger.gd:1194`: `"Battle %d  |  %s  |  %s"` in the fallen-captain timeline (out of `Deliver to` scope).
  - `godot/ui/campaign/killmail.gd:87`: `"Round %d  |  Battle %d"` in the Killmail modal (out of `Deliver to` scope).
  - `godot/ui/campaign/fleet_manifest.gd:434-435`: `"Armor 20% · Speed 4"` and `"Turns 1 · Evasion 10"` instead of aligned stat columns (out of `Deliver to` scope).
- **Where a blanket ban is too noisy:**
  - Compact battle plates, inline chips, and tooltips intentionally use middots for scan density and have locked test assertions: `hud_model.gd:313` & `ship_plate.gd:230` (`"+3/rd · RISES"`, asserted by `hud_polish_4302_check.gd:230`), `target_card.gd:1430` (`"52% · -18"`), `campaign_ui.gd:2295-2297` (`"Elite · Hard"`, asserted as one label by `campaign_map_d2_3809_check.gd:199`), and `victory_salvage.gd:69` (hover tooltip breakdown).
  - Note: `victory_salvage.gd:127-136` (`_summary_row`) is already a great model for Rule 3, using `h_separation = 28` between `MVP` and `LOSSES` instead of separators.
- **Suggested skill wording:** "Never join distinct fields with `|` pipes or middots in tables, cards, or detail rows; use aligned columns or layout spacing. Reserve `·` only for ultra-compact inline chips or tooltips."

### Rule 4: Badges ONLY for exceptions the user must notice, never default state or plain metadata
- **Grade: KEEP (High value)**
- **Real issues caught:**
  - `godot/ui/battle/ledger.gd:1135` (`_fleet_slot`): Prints `"Up"` in ember on every unacted ship in the fleet rail and `"Acting"` on the active ship, even though the active ship already has the ember left stripe + `fleet_active` frame and acted ships already dim to `TEXT2`. `"Lost"` and low-hull danger are real exceptions; `"Up"` is default state noise (out of `Deliver to` scope).
  - `godot/ui/battle/hud.gd` (`tag: "ACTING"`): Passed on the active ship card even though the bottom-left ship card is always the active ship during your turn.
- **Already strong examples in Voidsworn:** `campaign_ui.gd:2199` (`JumpWarn` shows only when a hurt fleet has no repair before the boss), `campaign_ui.gd:2330` (`HunterMark` shows only on Hunter stops), `target_card.gd` (`regen_badge` shows only on regenerating/reassembling enemies), `fleet_card_strip.gd:276` (`PROMOTE` / `DAMAGED` exception tags).

### Rule 5: Hide sections that do not apply (no dead/empty filler blocks)
- **Grade: MERGE into `Say less, show more` as one line (Medium value, partially covered)**
- **Real issues caught:**
  - `godot/ui/campaign/victory_salvage.gd:104-105`: Renders a dead filler line `"No protocol triggered this battle."` inside the Battle Report fold when no protocol triggered (out of `Deliver to` scope).
  - `godot/ui/campaign/victory_salvage.gd:131`: Shows `"LOSSES  None"` on zero-loss wins (minor; compact inline beside `MVP`, arguable whether zero losses is reassuring vs filler).
  - `godot/ui/campaign/campaign_ui.gd:2226` (`LookAheadHost`): Always built and added to the scene tree with `look.visible = false` (also flagged under Rule 8 as zombie plumbing).
- **Already clean:** `campaign_ui.gd:2112` (`_hunter_matters()` hides `HunterStrip` completely when dead/irrelevant), `pause_menu.gd:459` (hides exit divider when `exits` is empty), `victory_salvage.gd:110` (hides wreck ledger when `wrecks` is empty).

### Rule 6: Never nest modals, and apply fixes consistently across all sibling screens
- **Grade: KEEP (Very high value)**
- **Real issues caught (all P1/P2, out of `Deliver to` scope for follow-up ticket):**
  - **Modal-on-modal stacking in Pause Menu (`godot/ui/pause_menu.gd:571-574`):** Clicking `Settings` opens `settings_panel` (hiding `PauseCard`), then clicking `Key bindings: Configure` calls `open_key_bindings()` which opens `KeyBindingsDrawer` **on top of** `settings_panel` without hiding `settings_panel`. `rebuild()` at `pause_menu.gd:424-427` even restores both stacked drawers simultaneously.
  - **Same sibling stacking bug on Title Screen (`godot/main/title.gd:662-667`):** `Title` -> `Settings` -> `Configure` opens `KeyBindingsDrawer` on top of `settings_panel` without hiding `settings_panel`.
  - **Sibling drift in Battle HUD (`godot/ui/battle/hud.gd:2417` & `2492-2532`):** `hud.gd` still styles its own `_modal()` with `UiF2.style_panel(p, UiF2.VAR_MODAL)` while `pause_menu.gd:364` and campaign dialogs moved to `T3.frame_box(T3.UTILITY)` / `T3.IDENTITY`. Meanwhile `hud.gd:2502` DOES call `hide_menu()` before opening `KeyBindingsDrawer`, proving the fix is clean and should be applied consistently to `pause_menu.gd` and `title.gd`!

### Rule 7: Make full rows clickable with a pre-hover affordance cue
- **Grade: REFINE and pair with "a readout never looks pressable" (Medium-high value)**
- **Real issues caught:**
  - `godot/ui/campaign/campaign_ui.gd:2718-2765` (`_fleet_line()` in `YOUR FLEET`): Each ship row captures mouse events (`MOUSE_FILTER_STOP`) for tooltips and sits right above clickable Route rows, yet clicking a ship row does nothing (players must click the small `Refits` button in the header). Left read-only in this PR to preserve Ryan's D2 design and `ui_craft_4054_check.gd`, flagged here for Ryan's call: either make ship rows open that ship in Fleet/Refits with a subtle hover well, or keep them clearly read-only.
  - `godot/ui/theme/t3_kit.gd:954-985` (`setting_row`) & `godot/ui/theme/key_bindings_drawer.gd:248-288`: Clicking a setting's label on the left does not toggle the switch or step the value box on the right (though the right-hand controls do have strong pre-hover affordance cues: slide switch, chamfered value box with chevron, and raised command button).
- **Already clean:** `campaign_ui.gd:2315` (`_route_row` is a full-row `Button` with raised well art and hover highlight), `ledger.gd:1120` (`_fleet_slot` is full-row clickable with hover highlight), `faction_catalog.gd:117` (explicitly unframed read-only rows).
- **Suggested skill wording:** Pair with "A control looks pressable; a readout never does" so interactive list rows are always full-row clickable with a pre-hover cue while read-only summaries never look clickable.

### Rule 8: Critique your own screen, then delete more copy/chrome, and remove obsolete zombie plumbing
- **Grade: KEEP (High value, fills a real gap in current `SKILL.md`)**
- **Why it works for Voidsworn:** Current `voidsworn-ui-craft/SKILL.md` trims *copy* (`Say less`), but never asks agents to hunt and delete *obsolete UI plumbing* left behind by earlier redesign waves.
- **Real zombie plumbing caught:**
  - `godot/ui/campaign/campaign_ui.gd:2226,2389-2485`: `LookAheadHost` (`_lookahead_strip()`, `_look_hunt_line()`, ~100 lines of `HBoxContainer`/`Label` widget building) is permanently `visible = false` since Issue #4030 R3, kept alive solely as a hidden widget tree for `map_wave2_check.gd` and tooltip composition.
  - `godot/ui/campaign/campaign_ui.gd:68,555,559,632`: `var use_3d_map := true` carries comment `"always true: the flat map (map_view.gd) is retired"` and is only flipped to `false` by headless UI checks (`ui_polish_4299_check.gd:116`) to skip 3D map setup.
  - `godot/ui/theme/h5_theme.gd:131-170`: Pre-4302 warm-SVG helpers `well_box()` and `chip_box()` have zero callers anywhere, and `deck_box()`, `card_box()`, `btn_box()`, `ember_box()` are now called only by legacy tests (`h5_h6b_hud_check.gd`, `hud_svg_keep_4297_check.gd`) while live panels use `console_box()`, `recess_box()`, and `T3.cmd_box()`.
  - `godot/ui/battle/hud.gd:2492-2532` & `_build_menu()`: Legacy in-HUD pause menu and `KeyBindingsDrawer` launcher duplicated alongside `pause_menu.gd` (kept only for standalone skirmish/tests without `main.gd`).

---

## Summary Table for Ryan

| Trial Rule | Caught Real Voidsworn Issues? | Verdict for `voidsworn-ui-craft/SKILL.md` |
| --- | --- | --- |
| 1. Zero layout shift (load/hover/select) | Yes (`t3_kit.gd` Container `enter()` position fight, fixed via 4.7 `offset_transform_*`) | **KEEP** |
| 2. Use full container width before wrap/clip | Yes (`campaign_ui.gd:2345` salvage clip fixed; `campaign_ui.gd:2140` 52-char cap) | **KEEP** (note prose reading measure) |
| 3. No `·` or `|` separators between fields | Yes (`campaign_ui.gd:3322` fixed; `killmail.gd:87`, `debrief_ledger.gd:1194`, `fleet_manifest.gd:434`) | **REFINE** (ban `|` and table middots; allow `·` on compact chips/tooltips) |
| 4. Badges only for exceptions | Yes (`ledger.gd:1135` default `"Up"` / `"Acting"` labels) | **KEEP** |
| 5. Hide non-applicable sections | Yes (`victory_salvage.gd:105` empty protocol line; hidden `LookAheadHost`) | **MERGE** (1 line in `Say less`) |
| 6. Never nest modals + fix siblings | Yes (**P1**: `pause_menu.gd:571` & `title.gd:662` stack `KeyBindingsDrawer` over `SettingsDrawer`) | **KEEP** |
| 7. Full rows clickable + pre-hover cue | Yes (`campaign_ui.gd:2718` `_fleet_line`, `t3_kit.gd:954` `setting_row`) | **REFINE** (pair with "readout never looks pressable") |
| 8. Delete more copy/chrome + zombie plumbing | Yes (`LookAheadHost`, `h5_theme.gd` unused boxes, `use_3d_map`, duplicate HUD menu) | **KEEP** |

## Fixes Landed in This PR vs Recommended Follow-Ups

- **Landed in PR #4338 (`Deliver to` scope):**
  1. `godot/ui/campaign/campaign_ui.gd:2345` (Nit #1 + Rule 2): Full-width word-wrap on route salvage lines, zero ellipsis clipping, dynamic height sync with zero sibling collision.
  2. `godot/scenes/battle/battle.gd:9518,9538` (Nit #2): Mouse-only `_confirm()` clears `cmd_armed_t = -9.0` on attack-move and planned commits.
  3. `godot/ui/battle/hud.gd:2911-2946` (Nit #3): Round Banner sits at `s(48)` (or clear of `aichip`), and multi-line toasts avoid beside-list `comms_slot` alongside `tipcard` and `ledger.blockers`.
  4. `godot/ui/theme/t3_kit.gd` & `godot/ui/theme/h5_theme.gd` & `godot/ui/battle/hud.gd` (Rule 1 + Godot 4.7): Visual-only `offset_transform_*` arrival, hover poise, and press detent with `offset_transform_visual_only = true`, zero Container/hitbox shift, and strict `reduce_motion` disable.
  5. `godot/ui/campaign/campaign_ui.gd:3322-3324` (Rule 3): Replaced `" | "` pipe in Hall of the Fallen loss line with plain prose.
- **Recommended Follow-Up Ticket (outside `Deliver to`):**
  1. **P1 (Rule 6):** Hide `settings_panel` while `KeyBindingsDrawer` is open in BOTH `godot/ui/pause_menu.gd:571` and `godot/main/title.gd:662` (matching `hud.gd:2502`), and restore it when `KeyBindingsDrawer` closes.
  2. **P2 (Rule 3):** Replace `" | "` pipes in `godot/ui/campaign/killmail.gd:87` and `godot/ui/campaign/debrief_ledger.gd:1194`, and replace middot-joined stat strings in `godot/ui/campaign/fleet_manifest.gd:434-435` with layout spacing.
  3. **P2 (Rule 4 & 5):** Trim default `"Up"` status text in `godot/ui/battle/ledger.gd:1135` (keep `"Lost"` / exception states) and drop `"No protocol triggered this battle."` in `godot/ui/campaign/victory_salvage.gd:105`.
  4. **P3 (Rule 8):** Retire hidden `LookAheadHost` widget tree in `campaign_ui.gd` once `map_wave2_check.gd` reads look-ahead data directly instead of hidden labels, and prune unused `h5_theme.gd` legacy boxes.
