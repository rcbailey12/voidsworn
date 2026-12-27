---
name: voidsworn-ui-craft
description: Game-UI craft and anti-slop pass for Voidsworn's Godot screens. Use when building or reviewing a screen, HUD, modal, button label or UI tween, and before opening a UI pull request.
---

# Voidsworn UI craft

## North star: the human eye first (HUMAN-EYE-FIRST-1, R602)

Ryan, Dec 26 2026, permanent: "Humans process visuals, icons, bars, and spatial hierarchy completely differently from LLMs:
more text actively hurts user experience." You read words first. A player does not.

**The Zero-Sentence Test** comes before every other test on this page: "if you blur out every sentence, can a human still
immediately know what happens and what to do from icons, numbers, bars, and color alone?"

1. Take the mockup or capture at the size the player sees and blur or cover every sentence. Leave icons, numbers, bars, colour
   and one or two word labels.
2. Say what happens and what to do from what is left. If you cannot, the picture has failed. Fix the picture. Do not
   add a sentence.
3. Then put back only the words a player would miss. Keep the rest for hover.
4. When you show Ryan a mockup, put its blurred picture beside it.

It holds for the Target Card, every tooltip and every future UI mockup and screen.

The craft lens on top of the Tier 3 kit (`godot/ui/theme/t3_kit.gd`, preloaded as `Kit`). The rules it serves win over
it: RULEBOOK section 9 (`.claude/rules/godot-ui.md`), `docs/playbooks/screens.md` and `docs/RYANS_BAR.md` items 15 to 19. It
polishes inside a picked design: a new layout, frame or look goes to Ryan as two or three options first (9.10).

**The decision test** (Ryan, issue 4030): "Does the information presented give the user a meaningful ability to change or
update their decision, or is it just there for the sake of being there?" Name the screen's decision in one sentence
(screens.md step 1) and hold every element to it. What fails the test is **slop**: the machine-made look Ryan named in
9.2 and screens.md section 1 (too many colours and glows, everything in a box, uneven type and spacing).

## Verbs and affordance

- **The label is the verb.** A button names what the press does to what, in the game's own figures: `Fire 3 guns`,
  `Move and fire`, `Repair +165 hull (83 cr)`, `Buy & fit on <ship>`, a price button that names the purse paying. The
  label follows the plan as it changes. A dialog's buttons repeat the verbs its head offers (`Strip wreck`, `Keep in
  hold`), so the choice reads from the buttons alone. screens.md's `Kit.go` (Confirm plan) names the commit button's role;
  its words can still say what the commit plays. Relabel only screens inside your job's Deliver to.
- **The primary sits where the eye already is**: at the foot of the card or deck that holds the decision (issue 4030 put
  the plan's commit at the bottom of the orders deck), and Back left, primary right on start pages and action bars
  (9.15). One primary per screen: `Kit.primary`, or `Kit.go` for the filled go action; every other order is `Kit.button`.
- **A control looks pressable; a readout never does.** Every control wears kit command art with its hover, pressed, focus
  and disabled states (`Kit.button`, `primary`, `go`, `value`, `wire_pick`; a drawn control uses
  `Kit.cmd_box`). A list row that acts is clickable across its full width and looks it at rest, before any hover.
  A list-row readout (plain figures and prose on a row background) stays bare type or in a `Kit.recess` trough,
  with no rim, chevron or hover change. An E3 stat pill or icon chip (9.20) is the exception: it wears the authored
  `t3_pill` 9-patch with its 1 px steel rim because the frame is the figure's own plate, not a control. An order that
  cannot be given now stays in place, muted, with its cooldown where it applies.
- **One gesture, one meaning, on every screen.** A second click on what you just picked commits it (the planned hex or a
  picked enemy, 9.17a); a double-click on a map stop flies there (R424); on menus and dialogs Enter or Space presses the
  focused control (9.16, `front_end_test.gd`), and both play the primary only on a screen that binds it, as battle does for
  the commit (9.3a); Esc steps back one layer (the pinned card closes before the plan clears, issue 4054). An order's key and its
  click do the same thing, and the button's hover names the key. Only a number shows on a button (9.3a, R593). The game
  is mouse and keyboard only (9.16).
- **One modal at a time.** Opening a drawer from a modal hides the parent, and closing it brings the parent back, through a
  rebuild or resize too (as `KeyBindingsDrawer` stands in for Settings on both the Pause menu and Title).

## Picture, line, hover (UI-BIBLE-LOCK-1)

Ryan locked the Wave 1 answer on Dec 25 2026 (picks 1A 2A 3A 4A 5A, issue 4581, Refs 4366). Every choice, stat and
condition reads in three steps, in this order:

1. **The icon and the framed figure first.** What it is and how much, in under a second. Use `Kit.stat_pill(value, caption,
   tone, icon_id, k)` on the Vault, reward cards and the fleet strip, or `Kit.icon_chip(icon_id, value, label, tone, k)`
   on the Sector Briefing economy row and compact fleet pills. The shell is one authored 9-patch (`t3_pill`), tagged with
   `set_meta("t3_e3_pill", true)` so invariant tests find it.
2. **A short line second.** Six words or fewer, only what the figure cannot say (who, when, or what sets it off). If
   nothing is missing, there is no line.
3. **The full rule on hover third.** Exact, complete, with every limit.

**The cover test.** Cover the figure with your thumb. The line must still be a true, whole thought, or a plain label.
Then cover the line. If the figure still says everything, delete the line.

### Elevation tiers (E0..E4)

A frame marks a control. A tint marks a fact. Words need neither.

| Tier | What | Look | Holds |
| --- | --- | --- | --- |
| E0 | **Words** (names, labels, sentences) | Bare type | Nothing drawn round them |
| E1 | **Dialog frame** | One Tier 3 identity frame | A whole decision screen |
| E2 | **Control** (card you pick, button) | Kit command art with hover, press, focus, off | Icon, name, line, pills, key |
| E3 | **Stat pill** (a fact you compare) | `t3_pill` 9-patch, tinted by tone, 1 px rim, no bevel, no hover | One figure and its unit |
| E4 | **Readout trough** (a scoreboard, a group of pills) | `Kit.recess` or a bare container | Many pills, read as a set |

- A pill never holds a pill, a card never holds a card, and a pill never sits in a well of its own.
- A pill never looks like a button: no bevel, no hover change, no press. The card or row under it does.
- At most three pills in a row and two on a card. A fourth fact goes to the hover.
- Six tones live in `Kit.MEANING`: `good`, `bad`, `warn`, `money`, `shield`, `neutral`. Each reads at 5.0 : 1 WCAG or
  better on the pill's baked face (`#141920`). `money` is the warm brass gold `UiF2.MONEY` (`#e8cf6a`) for credits,
  biomass, Renown and pay. Ember stays reserved for the next action (RULEBOOK 9.1); it is never a pill.

### The 10-question human check (before a UI PR lands)

A reviewer who did not build the screen answers these from a 2560x1440 picture at scale 1.00, before reading the code.
Any "no" sends it back.

1. Look for two seconds, then look away. Can you say what the screen asks you to choose?
2. Can you rank the choices from the pills alone?
3. Does each figure have a clear edge, a unit and space apart from the key?
4. Do panels and cards fit their contents without half-empty fixed widths or spare dividers?
5. Do nested rounded corners share a centre and kit frames keep their straight 60-degree cuts?
6. Cover the figures and read aloud. Does each line make sense and sound natural?
7. Does each fact appear once across pictures, bars, numbers and words?
8. In greyscale, can you still tell good from bad?
9. Is orange only on the next action, and red only on the Hunter?
10. Could this state happen in play?

## Unified fonts and icons (locked under UI-BIBLE-LOCK-1)

- **One font loader is the only one.** Figures route through `GS.num()` (tabular mono). Captions, labels and body copy
  route through `GS.sheet_body()` / `GS.sheet_medium()` / `GS.sheet_name()`. Never add a fresh `FontFile.new(` and never
  override a theme font on an inner Label. `tools/ci/ui_font_lint.js` caps the number of font overrides in the whole UI
  tree; the number may only go down.
- **KEEL icons sit on one 32 x 32 grid.** Every new glyph in `godot/ui/battle/icons/keel_icons.gd` keeps a 4 px safe
  inner margin (contents in `[4..28]`), a 2.0 px stroke with `stroke-linejoin="miter"` and `stroke-linecap="square"`,
  and is optically centred. A small icon (18 px or less) wears the heavy stroke (`keel_icons.glyph(id, true)`).

## Voice Style Bible (locked under UI-BIBLE-LOCK-1)

One voice for the whole system: **a calm fleet officer giving a report**. Short, exact, plain. The officer states facts
and figures, never comforts, never shows off, and never says the same thing twice. Characters talk like people (their
own lines keep their own voice). The system reports.

**Write a label or a whole sentence; nothing between.** A label is 1 to 4 words with no full stop ("All ships",
"Round 1 only"). A sentence has a subject and a verb and ends in a full stop ("Wing hits expose targets this round.")

**Use the canonical term every time.** Non-canonical words below fail `tools/ci/ui_voice_lint.js`:

| Thing | Write | Never |
| --- | --- | --- |
| Fighter group | `Wing` | squadron, strike craft |
| Chance to hit | `Aim` for the stat, `to hit` for a final percent | accuracy |
| Hull plating | `Armor` | armour |
| Weapon arc | `In arc` | "4 bear", "N bear" |
| Multiplier | `+40%`, `-25%` | raw decimal (`+0.4`, `-0.25`) |
| Hunter timer | `Hunter clock` | Nemesis clock, Hunt timer |
| Ship pronoun | `it` | she, her |

**The `ui_voice_lint.js` gate** runs on every push. It catches em / en dashes, semicolons, contrast frames ("X, not Y"),
robot conditionals ("When X, the rest Y"), fields joined by `\u00b7` or `|`, exclamation marks in system text, hype and
essay words, "Every X, every Y, and every Z" lists, Unicode minus, retired and sea words, curly quotes, and the
non-canonical terms above. The ceilings in `tools/ci/ui_voice_lint_baseline.json` may only go down: when Wave 1 PR B
and PR C drive the Vault, Reward Cards and Sector Briefing buckets to clean copy, drop each ceiling to the new count
in the same PR.

## Say less, show more

- **One fact in one place per screen.** If the ship silhouette shows shields, hull or section damage, never repeat
  that state beside it in bars, figures or text. Keep extra detail one hover or key away. List each moved item
  and its route in the PR (9.3).
- **A section shows only when it applies.** With nothing to report, the whole block hides, heading included.
- **Reserve status badges and chips for exceptions** (`JumpWarn`, `HunterMark`, `DAMAGED`, `Lost`). Never dress
  `Up`, `Ready` or plain metadata in a badge, pill, chip or glow. E3 plates carry figures for comparison.
- **Use the fewest borders possible.** Group by proximity and alignment before adding boxes or dividers. Shrink
  panels and cards to fit their contents. Never leave a fixed-width container half empty. Use the kit's bevels
  and wells for depth (R570). Add no borders, shadows or glows of your own.
- **Keep rounded corners concentric.** For nested rounded edges such as `StyleBoxFlat` corners, use
  `outer_radius = inner_radius + padding`. Keep the kit's baked 60-degree chamfers unchanged.
- **Separate fields with space or columns.** Never join fields with `|` or a middle dot (V05).
- **An icon carries meaning a word cannot fit** (an arc glyph, the Brace shield glyph, a section on the silhouette), drawn
  at `Kit.ICON_STROKE`. A heading stands on its type alone.
- **Copy is plain game words.** A live action panel holds the status line and the action; teaching lives in How to play,
  Help and hovers. Write short sentences in sentence case, every figure read from its authoritative source
  (`godot/rules` for game figures, the saved profile for Career totals), never recomputed in the UI. Cut hype and
  filler (`unleash`, `seamless`, `epic`, `Let's`), exclamation marks, and a second sentence that restates the first.
  Big Shoulders Display is for names in capitals only, never a sentence (screens.md section 2).
- **Colour by meaning, through `Kit.colour` and `Kit.MEANING`.** For prose and controls: `act` (ember) marks the next action
  and what it acts on, with one ember primary per screen; `danger` is low hull and losses; `hunter` is the Hunter only;
  `shield` is shields only; `progress` is unlock progress. Everything else is the three text strengths (`text`,
  `text_quiet`, `text_dim`) on the kit's gunmetal. For an E3 stat pill or icon chip (9.20), pass one of the six
  `Kit.MEANING` tones instead: `good`, `bad`, `warn`, `money` (warm brass gold `#e8cf6a` for credits, biomass, Renown
  and pay), `shield` (glacier `#92b8e8`) and `neutral`. Each reads 5.0 : 1 on the `#141920` pill face. Ember is the
  primary action only and is never a pill tone. In battle, faction colour stays off names, plates, bars and panels (9.6).
- **Edges line up at every scale.** Equal outer margins, one left edge per column, figures right-aligned in the figure
  face (`GS.num()`, Azeret Mono), sizes from the screen's one type scale, nothing read under 17 px or 4.5 to 1 (9.4). At
  every size in the step 5 matrix nothing clips, overflows the window, overlaps or ends in dots: a
  label uses its container's full width before it wraps and never widens it (`orders_kit.gd` `wrap_safe`, whose cap limits
  the minimum width, not the maximum), a name in a narrow tile steps down a size before it breaks mid-word (`fit_words`),
  and a layout fits 831 design px tall (9.15). Prose-heavy story modals alone keep a 65 to 75 character measure.

## Motion: a mechanical detent

- **Use the kit's motion, one call each**: `Kit.enter`, `Kit.leave`, `Kit.wire_press`, `Kit.readout`, `Kit.scar_bar`,
  `Kit.calibrate`. Timings live in the kit's motion table (the top of `t3_kit.gd`), never in a screen, and every call is
  instant under Reduce Motion (Tier 3 check 1, 9.8). A screen that needs new motion adds it to the kit and to
  `godot/ui/theme/test/t3_kit_check.gd` in the same PR.
- **The feel the table holds** (judge any motion by it): an enter drops into a detent in about 0.125 s, ease in to the
  stop and ease out on a 1 px settle, with one 0.18 s ember scan; a leave is a 0.09 s shutter, ease in so it snaps shut,
  quicker than the enter; a press holds its recessed well for 0.07 s so a quick tap still reads. Hover, press and focus
  change on the input's own frame through the theme states. The node is opaque and takes input from its first frame.
- **Zero layout shift on load, hover, press or selection.** Visual motion goes through Godot 4.7's `offset_transform_*`
  with `offset_transform_visual_only = true` (`Kit.enter_offset`, `wire_hover_offset`, `press_detent`), so rects and hitboxes
  hold still. A selection changes colour, never font weight. A `_pressed` box's top and bottom padding sum to its `_normal`
  box's after rounding, at every fractional scale.
- **Every tween is interruptible.** Keep its handle (a member, or a meta key as `t3_kit.gd` `_kill` does) and kill the
  old tween before starting the next on that node, so a fast second click or hover restarts cleanly from where it is.
- **A tween dies with its node.** Create it from the node it animates (`node.create_tween()` binds it there); a tween made
  from the tree gets `.bind_node(node)`. A freed node then leaves no running tween and no warning.
- **Motion answers an input or a state change, then stops.** A resting screen is still. No idle bob, pulse or loop.
  Never enter with a soft slide-and-fade or leave with a lingering fade-out (Tier 3 check 1). Never delay input.

### Hover, focus and feedback

- **Instant tooltips.** Wait about 250 ms on first hover. Show neighbouring tips in 0 ms as the pointer sweeps
  across them. Restore the delay after about 400 ms idle outside the group.
- **Safe triangle.** Trace a triangle from the pointer's exit point on the trigger to both near corners of the
  popup or submenu. Keep it open and ignore sibling triggers while the pointer moves diagonally through it.
- **Stage the focus.** While Vault, Shipyard, Settings or Pause is open as a modal, gently dim and subtly blur
  the 3D battle or map behind it. Keep modal controls sharp.
- **Roll changed figures.** Interpolate credits, hull, CP and Renown over about 0.25 s with one light scale pulse.
  Use `GS.num()` tabular mono so digits stay aligned. Under Reduce Motion show the final value at once.
  Call `T3.roll(label, seen, key, value, say)` and keep `seen` on the page that outlives a redraw.
- **Slide the tab indicator** in about 120 ms. In Shipyard and Career, collapse and expand rows smoothly.
  Keep hit targets aligned with visible rows on every frame. Only the indicator moves on tab selection.
  Under Reduce Motion the indicator and rows snap to their final positions instantly.
  Call `T3.tab_slide(strip, k)` then `.to(tab)`, and `T3.fold(parent, block)` with `T3.set_fold(block, open)`.
- **Signal a blocked or unaffordable click** with one horizontal shake of 3 to 4 px over about 150 ms.
  Under Reduce Motion show the blocked state without the shake.
  Call `T3.wire_refuse(button)` on an order that can be blocked. It answers clicks. A page that did not use an Enter
  or Space hands it to `T3.refused(button, event)`.
- **Hold to confirm.** For Abandon Run, Decommission and Reabsorb, connect the order only to `T3.hold(button, k).filled`.
  Hold the button or its key for 1 second. Early release cancels and drains the fill in 0.2 s.
  Reduce Motion keeps the hold time and shows progress directly, with an instant reset.
- **Stagger Vault and reward card reveals** with `T3.deal(host, cards, k)` once per offer, 50 ms apart.
  A click lands all the cards. Only a click on a card already shown can pick it. A skip never spends or confirms.
  Under Reduce Motion show all cards at once.

## Pre-PR audit and polish

Run these steps on every UI change, in order. Done when every touched state is graded at every matrix size, no in-scope P0
or P1 is open, the checks pass with no `SCRIPT ERROR`, and the pictures you graded are linked in the PR.

1. **Decision.** Write the screen's decision in one sentence and rank every finding against it.
2. **Walk.** Grade every state the change touches (plain, busy, hover, pinned, disabled, damaged, the longest name, the
   largest fleet, an overlay turned off then on with the camera still, a menu closed and reopened) at every matrix size:
   - **P0, blocking**: the next action hidden, unlabelled or unreachable; an order whose key and click differ; clipping,
     overflow, dots, or an overlap of panels, tips or the picked target; text under 17 px or 4.5 to 1; a readout that
     looks pressable or a control that looks inert; motion that runs under Reduce Motion or holds input.
   - **P1, high**: a vague verb; one fact in two places; ember off the next action, or two primaries; a colour outside
     its meaning; a frame inside a frame; a modal over a modal; a layout that shifts; a transition that fights a second
     click or keeps the player waiting.
   - **P2, medium**: uneven margins or edges; figures not right-aligned in the figure face; a size off the screen's
     scale or a stray weight; a decorative icon; a badge on a default state; a noisy secondary label.
   - **P3, polish**: hover and press clarity; a crisp focus ring on every focusable control (`UiF2.focus_box`, built
     into the kit buttons); number pills on one line; balanced space.
3. **Critique and cut.** Judge your own screen as a stranger's: delete more copy and chrome, then the zombie plumbing
   earlier waves left behind (zero-caller theme boxes, permanently hidden widget trees, dead compat switches).
4. **Fix** inside your job's Deliver to only; a read-only brief fixes nothing (RULEBOOK 2.12). Fix every in-scope P0 and
   P1 in this PR, fix the in-scope P2 and P3 items, and list the rest in the PR body. Give every sibling screen with the
   same fault the same fix. A P0 or P1 outside your scope goes to the Board as a blocker, not into your diff.
5. **Checks.** Run the screen's rows below and `ui/test/ui_redesign_4269_check.gd` (briefing, salvage, Lineage, refit
   bench, battle card). The matrix is 1920x1080 and 2560x1440 at 1.0, 1.15 and 1.3 UI scale. The battle HUD adds that
   check's `NARROW` windows. Add a missing size when the check file is inside your Deliver to, or report the gap to the
   Board. Measure everything drawn (pins, halos, overhang), not the layout box. On the PC run each check with
   `tools/ci/run_local_godot_check.ps1 -Worktree . -Checks res://<path>`, never on Ryan's own profile, and read the log
   for `SCRIPT ERROR`: exit code 0 proves nothing (godot-verify). Also run
   `contrib/opus/tools/ui_spec_tests.js` (the 17 px floor on every size literal).

   | Screen | Check: `godot --headless --path godot --script res://<path>` |
   | --- | --- |
   | Title, Settings, start pages | `ui/test/front_end_test.gd` |
   | Battle HUD | `ui/battle/test/h5_h6b_hud_check.gd`, `wave2a_hud_check.gd`, `ledger_readability_test.gd`, `hud_polish_4302_check.gd`, `fire_ux_4073_check.gd` |
   | Battle keys, clicks and queued orders | `scenes/battle/test/threat_input_2170_check.gd` |
   | Admiral desk | `ui/campaign/test/desk_ad4_3891_check.gd`, `desk_wave2_check.gd` |
   | Campaign map | `ui/campaign/test/map_wave2_check.gd`, `campaign_map_d2_3809_check.gd` |
   | Shipyard | `ui/campaign/test/shipyard_wave2_check.gd` |
   | Debrief, Progression, Lineage, Career, Help | `ui/campaign/test/debrief_ledger_test.gd`, `ui_overflow_3005_check.gd` |
   | Event modals | `ui/campaign/test/event_modal_readability_3597_test.gd` |
   | The kit, and craft across screens | `ui/theme/test/t3_kit_check.gd`, `ui/test/ui_craft_4054_check.gd` |

6. **Pictures.** Capture before and after of every touched state at 1080 (screens.md step 6 adds 1440) with the screen's
   shots script (`front_end_shots.gd`, `map_d2_shots.gd`, a check's `--shots DIR`) or the look bench. Quick captures wait
   for green checks on the pushed head (RULEBOOK 3.12, the screenshot-verdict skill). Open every frame at full size and
   grade it with the step 2 list: a headless pass alone never clears a UI change.
7. **PR body.** The decision sentence, what each P level found and fixed, every moved item with its route (9.3), the
   checks run with their scales, the pictures (one per item with its code name, no taller than 720 px, plus full-size
   crops, R556), and a PASS or FAIL line for each `docs/RYANS_BAR.md` item that applies (item 15 on every screen).
   Check visual clarity (16), sentence flow (17), word choice (18) and icon and font consistency (19) against
   rules 9.20 and 9.21 and [Ryan's picks in issue 4581](https://github.com/rcbailey12/voidsworn/issues/4581).
