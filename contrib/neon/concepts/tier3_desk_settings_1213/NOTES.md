# Tier 3 UI Concepts: Admiral Desk (AD-1 to AD-4) and Settings (ST-1 to ST-4)

Issue #3857. All eight mocks drawn on Nano Banana 3 (R581) at 1920x1080 mock size over the shared Tier 3 kit grammar (`godot/ui/theme/t3_kit.gd`, PR #3815) and matte obsidian bevel palette (`godot/ui/theme/ui_f2_theme.gd`). No game or tool code touched.

## Run 2 combined picks (AD-4 and ST-4, from Ryan's Dec 13 19:18 UTC notes)

Ryan combined parts of the run 1 options: top of AD-1, admiral layout of AD-2, Command and Starting Fleet presentation of AD-3; overall clean layout of ST-1 with ST-3's control formatting.

### AD-4: Combined Admiral Desk (AD-1 Top + AD-2 Admiral Area + AD-3 Command & Starting Fleet Wells)

- **Files:** `AD-4_sheet.png` (1920x656), `AD-4_1920x1080.png`, `AD-4_crop.png` (1760x576, 1:1 native pixels)
- **What came from where:**
  - **From AD-1 (top section):** `FACTION` label, the six standalone 60-degree chamfered steel faction tabs floating directly over the dark backdrop (no outer tray bar behind them), the clean unboxed `SUNWARD CRUSADE` title and two-line faction blurb on the left, `BATTLE RULE: LINE OF BATTLE` on the right, and the full-width engraved hex-tick divider underneath.
  - **From AD-2 (admiral area):** `ADMIRAL` header, the left 2x2 grid of four 60-degree chamfered square-portrait commander tiles (selected admiral lit with ember rim and top-left accent, `Lineage` link directly under each tile), and the wide right-hand Identity dossier panel with its large 1:1 square hero portrait well, passive bonus, Mastery 0/8 bar (`0/6: next alternate fleet`), and `Shadow: 25% XP while benched`.
  - **From AD-3 (Command and Starting Fleet presentation):** Inside the dossier, `COMMAND: FIRE FOR EFFECT` sits in its own chamfered dark recessed well with a warm ember heading, and `STARTING FLEET 3 SHIPS` sits in a single continuous chamfered recessed well (no three-box drydock divider) showing the three shaded warship silhouettes over a subtle dark hex floor with fine vertical Hollow Sun calibration ticks on the inner edges.
  - **Unchanged from today / run 1:** The admiral quote line and the fixed bottom bar (`Back`, `Run options`, `LAUNCH THE CRUSADE`). All five portrait apertures (all four tiles plus the hero dossier) are exact 1:1 squares with the literal, unaltered, uncropped Ryan-approved portraits from `godot/portraits/painted/` (`vex.webp`, `malek.webp`, `ashgrove.webp`, `thale.webp`) composited verbatim.

### ST-4: Combined Settings Drawer (ST-1 Clean Layout + ST-3 Control Formatting)

- **Files:** `ST-4_sheet.png` (1920x656), `ST-4_1920x1080.png`, `ST-4_crop.png` (1086x672, 1:1 native pixels)
- **What came from where:**
  - **From ST-1 (overall layout and cleanness):** The dimmed Title screen on the left and the clean right-edge two-column `t3_frame_utility` drawer with 60-degree hex corner chamfers and minimal framing (no left navigation rail, no inner boxed tray around the columns), keeping the exact four groups (`SOUND AND MUSIC`, `BATTLE`, `DISPLAY`, `COMFORT`) in today's order with `Key bindings` (`Configure >`) at the bottom of `BATTLE`.
  - **From ST-3 (controls, sliders, spacing, and headers):** Compact recessed slide-switch toggles (`On` / `Off` beside the switch with no boxy outer toggle button shell, replacing ST-1's wide boxed toggle buttons), recessed volume sliders with vertical calibration tick marks along the ember fill and machined steel thumbs, sleek chamfered choice value boxes with thin right-aligned `>` chevrons, dimmed disabled `World texture compression` row, subtle horizontal row hairlines and even row spacing, engraved vertical-tick dividers under `SETTINGS` and every section header, and the `Esc Back` keycap + ember-edged `Done` button in the footer.

## Run 1 recommended picks (historical reference)

- **Admiral Desk: AD-1 (Command Dossier)** or **AD-3 (Unboxed Orders Sheet)**.
  - Pick **AD-1** if you want the Admiral Desk to feel immediately anchored to Battle HUD (H8-1) and Shipyard (R6): one clear chamfered dossier on the right and a clean four-row commander list on the left, zero wall-of-text columns.
  - Pick **AD-3** if you want the cleanest "Remove Every Card" pass (Tier 3 check 4) with maximum breathing room around the portraits and the Hollow Sun backdrop while keeping recessed depth only on the Command and Starting Fleet wells.
  - **AD-2** is the closest direct upgrade to the 2x2 portrait grid already in `campaign_ui.gd` (PR #3745), adding a three-bay drydock strip for the starting fleet.
- **Settings: ST-1 (Tier 3 Utility Drawer)** or **ST-3 (Indexed Rail & Recessed Well)**.
  - Pick **ST-1** for zero muscle-memory change: same right-edge two-column drawer as today, upgraded with 60-degree hex chamfers, recessed switches, ember-filled slider tracks, and a direct `Key bindings` entry at the foot of Battle.
  - Pick **ST-3** if you want Settings to share the fixed left rail and single recessed well just approved on the Rules Reference screen (PR #3824), giving `Key bindings` its own dedicated rail entry and adding tick-marked volume tracks.
  - Pick **ST-2** if you want every long label (such as `Nebula wakes (ships stir the clouds)`) on a single line with zero wrapping, plus top `GENERAL` / `KEY BINDINGS` tabs.

## Before screenshots used

- **Admiral Desk before:** Live PC capture of main `F3_desk_voidsworn.png` (`C:\Users\rcbai\Downloads\voidsworn_test\ui_tier12_shots\out_20261212_204948_20536\front_end\F3_desk_voidsworn.png`, 1920x1080 Normal scale, captured `2026-12-13T04:06:35Z` on `d7110691` + working `bc2fca83`), which shows today's live 2x2 portrait + dossier layout (PR #3745) and all four installed Ryan-approved Nano Banana 3 Sunward portraits from `godot/portraits/painted/` (commit `d31f92f2`, Dec 9). Note: the newest committed Admiral Desk file under `docs/shots/` (`docs/shots/issue-2228-codex/F3_desk_voidsworn.png`, Nov 26) predates both PR #3559 and PR #3745, so the Dec 13 PC capture of main is used on `AD-1_sheet.png` to `AD-3_sheet.png`.
- **Settings before:** `docs/shots/issue-1454/F2_settings_normal.png` (1280x720 capture of 1920x1080 Normal scale, commit `ebafa7d96`, Dec 13 2026, PR #3824; newest Settings picture under `docs/shots/`).

## Real portrait verification (Board follow-up, Dec 13 18:15 UTC)

In the first pass, Nano Banana 3 redrew approximations of the four Sunward portraits inside `AD-1` to `AD-3`. All three Admiral Desk mocks (`AD-1`, `AD-2`, `AD-3`) were redone so that Nano Banana 3 draws only the Tier 3 frames and layout around exact 1:1 square apertures, and the literal, unaltered, uncropped Ryan-approved portrait files from `godot/portraits/painted/` (`vex.webp`, `malek.webp`, `ashgrove.webp`, `thale.webp`, installed Dec 9 in #3559 / `d31f92f2`) are composited verbatim into every portrait aperture with zero redrawing, restyling, or cropping. `ST-1` to `ST-3` contain no portraits and are unchanged.

## Deliverables in this folder

For each of the eight codes (`AD-1` to `AD-4`, `ST-1` to `ST-4`):
- `<CODE>_sheet.png`: side-by-side Before vs Option comparison sheet with the code name stamped in the header, sized `1920x656` (under 720 px tall per R556).
- `<CODE>_1920x1080.png`: full-size 1920x1080 mock.
- `<CODE>_crop.png`: 1:1 native-pixel close crop straight from the 1920x1080 mock showing bevel lips, 60-degree hex chamfers, tick dividers, typography, and controls up close.

## Admiral Desk options (Identity screen, Tier 3 check 5)

Every Admiral Desk option keeps all real fields on screen today and invents zero stats: six faction crest tabs, faction name and blurb, Battle Rule, four admirals with their verbatim installed portraits from `godot/portraits/painted/` and doctrines, Lineage link, passive bonus, Command ability, Mastery 0/8 bar (`0/6: next alternate fleet`) and Shadow XP note (`Shadow: 25% XP while benched` shown on AD-2 and AD-3; preserved under Mastery in live Godot build for AD-1 as well), Starting Fleet count and ship silhouettes, admiral quote line, and fixed bottom bar (`Back`, `Run options`, `LAUNCH THE CRUSADE`). Every option uses matte obsidian bevels and recesses (no frosted blur, no neon glow, no faction UI chaos).

### AD-1: Command Dossier (Split Roster Rail + Hero Identity Dossier)

- **Files:** `AD-1_sheet.png`, `AD-1_1920x1080.png`, `AD-1_crop.png`
- **What changes:** Replaces the four tall identical text columns with a clean left vertical roster of four horizontal commander rows (portrait, name, doctrine, Lineage link) and one commanding right-hand Identity dossier panel for the chosen admiral. Faction blurb and Battle Rule sit unboxed across the top above a full-width engraved hex-tick divider. Inside the dossier, Command sits in a recessed dark trough and the three Starting Fleet silhouettes sit in a recessed bay beneath an 8-cell Mastery gauge.
- **Tier 3 rules served:**
  - **Check 2 (Shared world motifs):** `t3_frame_identity` 60-degree hex corner chamfers, ember top-left corner hairline, engraved hex-tick dividers, GLB-style ship silhouettes, and subtle Hollow Sun calibration ticks beside the portrait frame.
  - **Check 3 (5-screen grammar):** Matches Battle HUD H8-1, Campaign Map D2, and Shipyard R6 frame weight, bevel depth, and single ember accent.
  - **Check 4 (Remove every card):** Strips four repetitive boxed admiral columns down to one focal dossier and open header typography.
  - **Check 5 (Identity craft):** Puts bespoke bevel depth, recessed portrait well, and calibration detail on the hero Admiral dossier while keeping switching effortless.

### AD-2: Fleet Command Table (2x2 Square-Portrait Matrix + Drydock Fleet Bay)

- **Files:** `AD-2_sheet.png`, `AD-2_1920x1080.png`, `AD-2_crop.png`
- **What changes:** Evolves the live PR #3745 2x2 portrait grid + dossier layout directly into Tier 3 hardware, keeping exact 1:1 square portrait bays on every tile so the verbatim `godot/portraits/painted/*.webp` files fit uncropped. The left 44% holds four bevelled commander tiles with 60-degree hex chamfers (ember top-left and full rim highlight on the selected admiral) and `Lineage` directly beneath each tile. The right 56% holds a wide Identity dossier with a large 1:1 hero portrait well, recessed Command trough, Mastery bar with `Shadow: 25% XP while benched`, and a lower drydock bay framing the three Starting Fleet silhouettes in individual bracketed slots echoing Shipyard R6.
- **Tier 3 rules served:**
  - **Check 2 (Shared world motifs):** 60-degree hex chamfers on every selectable tile and the dossier, engraved hex-tick divider above Mastery, and ticked drydock silhouette slots matching Shipyard R6.
  - **Check 3 (5-screen grammar):** Closest structural sibling to Shipyard R6's ship-slot strip and Battle HUD H8-1's recessed bays, so all five Tier 3 screens read as one unified system with logos removed.
  - **Check 5 (Identity craft):** Tactile bevelled depth on every portrait tile, Command well, and primary CTA button.

### AD-3: Unboxed Orders Sheet (Horizontal 1:1 Portraits + Recessed Wells Only)

- **Files:** `AD-3_sheet.png`, `AD-3_1920x1080.png`, `AD-3_crop.png`
- **What changes:** Pushes the "Remove Every Card" pass the furthest. Strips outer card boxes from the faction header, the four admirals, and the selected admiral's bio/mastery column. Places the four admirals in a single clean horizontal strip of exact 1:1 square 60-degree chamfered steel portrait bezels holding the verbatim `godot/portraits/painted/*.webp` files uncropped, separated by a full-width engraved tick rule from an open lower briefing stage (including `Shadow: 25% XP while benched`). Only the two discrete tactical blocks on the right (Command ability and Starting Fleet silhouettes with subtle hex floor and vertical calibration ticks) sit in machined recessed wells.
- **Tier 3 rules served:**
  - **Check 4 (Remove every card):** Strictly follows the rule to strip bordered boxes first and bring frames back only where a discrete control or tactical bay needs one.
  - **Check 2 (Shared world motifs):** 60-degree hex chamfers on portrait bezels and recessed wells, full-width engraved hex-tick divider, ship silhouettes over faint hex texture, and restrained Hollow Sun calibration ticks on the fleet bay edge.
  - **Check 5 (Identity craft):** Leaves open space for the dark Hollow Sun orbital backdrop so the screen feels calm, deliberate, and human-designed rather than boxed-in.

## Settings options (Utility screen, Tier 3 check 5)

Every Settings option stays familiar and friction-free: all four real groups (`SOUND AND MUSIC`, `BATTLE`, `DISPLAY`, `COMFORT`), every live toggle, slider, and choice row readable at 1080p, `Colorblind mode` and `UI scale` where they sit today, and a clear entry for `Key bindings` (issue #1454 KEY-1). Craft stays strictly in the quiet steel `t3_frame_utility` frame, recessed tracks, and engraved grammar, with zero decorative tricks.

### ST-1: Tier 3 Utility Drawer (Right-Edge 2-Column Upgrade)

- **Files:** `ST-1_sheet.png`, `ST-1_1920x1080.png`, `ST-1_crop.png`
- **What changes:** Preserves today's exact right-edge drawer over the dimmed Title screen and exact two-column four-group flow so existing muscle memory never breaks. Upgrades the shell to `t3_frame_utility` with 60-degree hex corner chamfers and a machined steel bezel, replaces faint lines with engraved tick headers, adds recessed depth to every switch and choice key, adds ember-filled recessed slider tracks with machined steel thumbs, places `Key bindings` (`Configure >`) right below `Colorblind mode` at the foot of Battle, and adds an `Esc Back` utility key hint beside `Done`.
- **Tier 3 rules served:**
  - **Check 3 (5-screen grammar):** Shares exact 60-degree chamfer angle, matte steel border, engraved divider grammar, and single ember accent with the four Identity screens.
  - **Check 5 (Utility vs Identity):** Restraint first: zero layout churn, instant scan, craft concentrated strictly in the hardware frame and tactile controls.

### ST-2: Centered Machined Console (Top Tabs + Segmented Detent Keys)

- **Files:** `ST-2_sheet.png`, `ST-2_1920x1080.png`, `ST-2_crop.png`
- **What changes:** Moves Settings into a centered four-corner 60-degree chamfered Utility console with top `GENERAL` and `KEY BINDINGS` tabs so key rebinding is a first-class one-click destination without crowding the Battle column. The wider columns let every long label (`Nebula wakes (ships stir the clouds)`, `Follow enemy activations`, `Tactical cues volume`) sit on one clean line with zero wrapping. Adopts the segmented `On | Off` machined detent buttons from the `t3_kit.gd` Utility demo and subtle alternating ledger rows for fast left-to-right scanning.
- **Build note for Godot implementation:** In the mock, selected `Off` buttons carry an ember edge alongside selected `On` buttons. In the live Godot build, keep warm ember only on active `On` detents and use bright neutral steel on selected `Off` detents so ember remains reserved for active states.
- **Tier 3 rules served:**
  - **Check 3 (5-screen grammar):** Directly matches the `t3_kit.gd` Utility demo (`t3kit_r1_4k_crop_utility.png`) with segmented detent keys, key-cap hints (`Esc Close`, `Tab Switch section`), and quiet 60-degree chamfered steel corners.
  - **Check 4 (Remove every card):** No boxes around the four sections; open engraved dividers and alternating ledger rows carry alignment.
  - **Check 5 (Utility vs Identity):** High readability at 1080p and Larger scale with zero label wrapping.

### ST-3: Indexed Rail & Recessed Well (Fixed Left Rail + Tick Sliders)

- **Files:** `ST-3_sheet.png`, `ST-3_1920x1080.png`, `ST-3_crop.png`
- **What changes:** Unifies Settings with the fixed left rail plus single recessed obsidian well pattern just approved on the Rules Reference screen (PR #3824). Keeps the dimmed Title menu visible on the left, adds a slim fixed left rail (`All settings`, `Sound & music`, `Battle`, `Display`, `Comfort`, tick divider, and a dedicated `Key bindings >` button), and places all four live groups inside one deep recessed obsidian trough with faint horizontal row hairlines and tick-marked recessed volume sliders.
- **Tier 3 rules served:**
  - **Check 2 & Check 3 (Motifs & 5-screen grammar):** 60-degree hex chamfers on the outer utility shell, engraved hex-tick headers, tick-marked slider tracks echoing the kit's calibration marks, and exact layout consistency with `How to play` / Rules Reference.
  - **Check 5 (Utility vs Identity):** Fast section jumping and a dedicated `Key bindings >` rail button while keeping all settings visible at once under `All settings`.
