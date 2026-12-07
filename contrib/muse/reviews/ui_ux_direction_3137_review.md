# Outside review of Neon's UI/UX direction report (issue 3137)

Verdict: **Named mix. Build U2's information architecture on the 9.1 orders-sheet ground; do not build U2's panel system as specified.** Keep from U2: the 18/56/26 gantry-first shipyard, the tabbed dockyard console, the rebalanced KEEL shelf, the shrunken world plates, the five-tier type discipline, the text cuts as amended below, the four visual ship diagrams, and the motion and sound spec. Drop from U2: the E2/E3 raised slate slabs with cast shadows, the ember detent vocabulary, the 2 px micro-chamfers, and the cool slate palette. The report's claim that its depth system is "100% compliant with RULEBOOK 9.1 and 9.2" is false and must be withdrawn. Whether to amend 9.1 to legalize a disciplined matte panel layer is Ryan's decision, presented in section 2; the mix is buildable today without it. Neon's diagnosis is upheld in full; Neon's pick is upheld as gated.

Review basis: the report (contrib/neon/reviews/ui_ux_direction_1206.md, branch neon/issue-3137 at 715b465d), RULEBOOK 9.1 to 9.19 (.claude/rules/godot-ui.md), Ryan's Dec 6 playtest words in the issue 3223 brief, one blind Rey leg written before the report was read, and four gated outside legs (DeepSeek, Qwen on Qwen4-Max, Grok, Hydrogen in the Flash seat), all on the same brief. Leg positions are summarized in section 7. Design and player feel only; no code was reviewed beyond what the report itself cites.

## 1. The pick

Unanimous across all five legs: the diagnosis is right. The "no panels, hairline boxes" overcorrection landed the game on dark-mode admin-dashboard grammar, and the 13 measured tells (the 2,287 px repair button, the three identical 814 px columns, the mega-scroll under a stuck "SHIPS IN YOUR FLEET" header, the tooltip physically overlapping a ship plate) are the correct evidence for Ryan's "browser game" verdict. U3 is rejected by every leg on 9.4 contrast grounds and because its detached pods break KEEL's settled geometry (9.5). U1 is rejected as a costume change toward retro-military that breaks the square-corner law louder than U2 does. The disagreement is only about U2's skin:

- Hydrogen and Grok: adopt U2, contingent on amending 9.1 and on rationing ember.
- Qwen: a named mix ("U2 Orders-Sheet"), amend 9.1 narrowly, keep the one-accent clause untouched.
- DeepSeek (dissent on the amendment): a named mix that keeps 9.1 as written and drops the panel system entirely; amending 9.1 for U2 reopens the door Ryan closed after a real failure.

The chair rules with the mix, for this reason: everything that fixes Ryan's three complaints (browser read, crowding, shipyard text) lives in U2's layout, spacing, hierarchy, cuts and diagrams, none of which needs a panel. The panel system is a separate visual skin that imports its own dashboard grammar (section 5) and is the only part that collides with 9.1 and 9.2. Accepting the mix loses nothing the playtest asked for; accepting U2 whole spends a rule Ryan set after a named failure on the one element the fix does not need.

## 2. The compliance claim, and the 9.1 decision Ryan owns

The claim fails on three counts, each tied to a screen and a rule:

1. **Panels.** The E2 "structural slate" layer (Shipyard drawer, Battle HUD shelf zones, Campaign Map briefing card) is a bounded fill with borders, a gradient and a 10 to 14 px cast shadow. 9.1 says the interface is words on a smooth darkening of the scene, no panels. Calling a panel an "elevation" does not change what it is. All three directions are panel systems, so none of them can be certified compliant, and the report should never have tried.
2. **The banned composition.** 9.2 bans "neon accent on dark slate" by name. Ember is warm, not neon, so the palette alone is defensible; but U2's named material is slate (#101318, a cool blue-leaning grey) carrying a specular catchline, a cast shadow and ember accents, which is the banned composition's close relative. At minimum the palette must warm to charcoal (the game's own fills are warm: #0a0d10, #48443c) so the ground reads as the ember fleet's iron, not a SaaS theme.
3. **The accent.** 9.1 reserves ember for the next action only. The spec puts 3 px ember detent bars on hover, focus, selection and active tabs across the Shipyard and the Battle HUD. On a shipyard screen that is hover-ember plus selection-ember plus tab-ember plus primary-ember at once: the accent stops meaning "do this next" and becomes a general highlight system, which is the dashboard tell in its purest form. This is the report's second-worst call, and no leg defends it.

The decision for Ryan, per 9.10 (options first, he picks): **Option A (the chair's recommendation)** is the mix in section 1, buildable under 9.1 as written, with recessed wells (E1) as the only depth device and separation by value and edge rather than float-shadow. **Option B** is U2's E2 layer legalized by a narrow 9.1 amendment, in the form three legs converged on: one sheet; the scene darkens smoothly beneath it; recessed wells plus at most one matte structural layer; 95% or more opaque; square corners; no glass, blur, pills, identical cards or glow; one ember primary per screen; separation by value, not shadow. If Ryan picks B, the amendment text above is ready to adopt as written. What he should not be offered is the report's framing, in which the amendment already happened silently inside a compliance claim.

## 3. Misses and wrong calls, each tied to a screen and a rule

1. **Start screens never designed (Title, Settings, Credits, faction and admiral select, flagship aspect, Progression, Lineage, Help; 9.15).** The largest miss, flagged by every leg. Ryan's own standing complaints are that the title screen is "SUPER basic" and faction/admiral selection formatting "looks odd and not lined up", and the report designs neither. Its type scale also tops out at 52 px, a HUD scale with no display tier for a title or a debrief headline; the title will stay basic under any of the three directions until a T0 exists and the select screens get a shared baseline grid.
2. **Debrief order given no layout (After-Action Report; 9.12).** The report ranks this screen fifth and touches only the MVP footer. The fixed order (headline, first loss, what this run bought, the heir, the recap, the next run, exits) is a rule, and no direction shows it.
3. **Prize screen never mentioned (post-battle prize screen; 9.13).** One prize screen, one confirm. The new offer-card grammar must be guarded from leaking extra confirms into it.
4. **Mid-battle comfort access not designed (Battle HUD; 9.8).** The motion spec gates on reduce_motion but never places a mid-battle path to UI scale, reduce motion or reduce flashing, and the flash candidates in its own spec (hotkey echo flashes, target-lock snap-in) are never gated on reduce_flashing.
5. **Campaign Map diagnosed, ranked fourth, never treated (Campaign Map Panel; 9.1, 9.3).** The report calls the rail a web sidebar with naked text links and then ships three concept sheets whose map panels mostly restyle it. The same de-webbing the Shipyard gets is owed here.
6. **No moved-item manifest (Shipyard and Battle HUD text cuts; 9.3).** 9.3 requires that nothing is deleted and every moved item is listed. The report moves dozens of items and lists none in a manifest. Nothing counts as moved until it is itemized; the table is owed before build.
7. **No max-fleet overlap proof (Battle HUD world plates; 9.4).** One 195x95 px collision is measured at one fleet size. 9.4 says no overlaps at any fleet size. Shrinking plates to 220 to 248 px plus leader ticks is asserted, not stress-shown; leader lines can cross plates on dense boards. Related: the report leaves "tooltip avoids plates OR telemetry pins to a fixed dock" undecided. The chair rules for the fixed dock inside KEEL's structure (9.5), with world-space hover reduced to a one-line name and hit tag; avoidance behaviour on a crowded hex board is itself a web pattern and will jitter.
8. **Bone text on the ember primary fails contrast (primary action buttons, all screens; 9.4).** The spec's full ember fill implies light text; bone on #ff8a3a is roughly 2.3 to 1, well under the 4.5 to 1 floor. The primary action takes dark ink on ember. The same error sits inside the claim that "95% opaque guarantees 9.4": contrast is text against its own fill, not panel against scene.
9. **Diagrams hide two rule risks (ship schematic in the Shipyard inspector and Battle HUD; 9.1, 9.6).** "Coloured by integrity" must encode by fill amount and value, not by hue: traffic-light hues spend the one accent and put red on screen that is not the Nemesis. Arc wedges, range lines and blocked tags must stay neutral, never faction-coloured in battle. And the new system reserves no slot for Nemesis red anywhere; it will drown in ember and bone unless one is designed.
10. **"Future-proof for gamepad" sold as a benefit (Shipyard and Map navigation; 9.16).** Ryan scoped the game to mouse and keyboard. Arrow navigation and Q/E tab cycling are worth having as keyboard comfort on menu-type screens; framing them as gamepad preparation spends design weight on a platform he ruled out, and Q/E cycling stays off the battle screen.
11. **"Cleanest build in Godot" asserted as a reason for the pick (all screens; 9.10).** Plausible, unverified. It is a hypothesis for the concept-sheet stage, not evidence, and it cannot carry weight in a pick the owner has to ratify.

## 4. Text cuts: the audit

The cuts are directionally right and mostly safe. Safe as specified: the raw hull code behind the dev flag; the debug string; the duplicate empty-selection prompts (one survives, in the shelf); the "No captain perk yet" box (with Qwen's rider: keep an empty perk socket in the captain block, so the absence is still visible where the player looks); tutorial hex prose after the first battle (with DeepSeek's rider: it must stay recallable from Help, or 9.3 is breached in spirit); the MVP formula to a hover on the badge; armament and core stats pulled up onto the main ship view (required, not merely safe).

Conditional, with the fix that makes each one safe:

- **Error sentences to state badges (Shipyard offers).** Safe only if the badge carries the numeric shortfall at full size ("NEEDS 2 CP"), stamped into the offer itself with the price greyed, not floating above it as a web tag. A generic badge with the sentence on hover loses the why at the moment of buying.
- **Class-refit paragraph to a one-line subhead (Shipyard MARKET tab).** The bonus is not the decision; the price and the catch are. Bonus, cost and any cap or reset stay on the surface next to the subhead; the formula prose goes to hover. The report's own 140 ms live delta preview must show the next tier's full delta and cost before confirm.
- **Pricing prose behind a "?" icon (Shipyard header).** The "?" icon is itself a web-form tell (two legs). Kill the icon: hover on the Credits readout itself carries the breakdown, a one-line pricing key stays visible wherever money changes hands, and the full prose lives in Help.
- **Weapon name shortening (Battle HUD shelf).** "Flank" in "Heavy sear flank battery" is a bearing, not flavour. Keep the bearing word or a bracketed tag ("Heavy Sear Battery [FLANK]") beside the arc glyph; the full name on hover is redundancy, not the only home. DeepSeek's check stands first: if "flank" is a weapon type or targeting property in the data, the word does not move at all.
- **Enemy-hover weapon dedup (Battle HUD).** Safe only after HUD parity is verified: the shelf must show the full, untruncated weapon list for the active target, and the target panel must be pinned for the whole battle. If the HUD abbreviates, the hover is the only full source and the cut is unsafe.
- **Terrain key to a one-line strip (Battle HUD).** Show only the terrain types present on the current map, as glyph plus word pairs (not icons only), expanding to full modifiers on hover.
- **Tab split (Shipyard).** Captured hulls must not vanish into BUY HULLS: a persistent count or signpost. Credits and CP persist across every tab, or every purchase becomes a tab-flip.
- **Offer cards (Shipyard BUY HULLS and MARKET).** Price, CP cost and role at full size on the card; "compact" must not starve the figures. And the grid must not become a wall of identical cards, which 9.2 bans by name: vary the rack or feature one hull.
- **Hover parity (all moved items; 9.16).** Every item moved to hover gets the same content on keyboard focus. The report never says this; without it, the cuts strand keyboard players.

## 5. Type scale

The skeleton is right: the 17 px floor holds, the rejection of 14 to 15 px micro-labels is correct, and tabular Azeret Mono right-aligned is exactly right for a tactics game. Five amendments, each leg-sourced:

1. Add a T0 display tier (roughly 96 to 140 px Big Shoulders) for the title and the debrief headline (Qwen). Without it the scale cannot fix the screen Ryan called super basic.
2. Cap in-game screen titles at T2 (28 to 34 px); T1's 44 to 52 px plus padding eats about 8% of a 1080p screen's height (Hydrogen).
3. T3 is one size, not a range: a single 18 px micro-header for one or two word structural labels only, never for anything parsed quickly and never beside T4 figures (Hydrogen, DeepSeek, Grok converge here; Qwen would push it to 20 to 22 px with near-normal tracking instead. The chair takes the single-size version and flags the tracking: wide-tracked condensed caps are the admin section-label pattern, so tracking stays modest).
4. T5 wraps to three or four lines inside hover and drawer contexts; the one to two line cap governs the surface only (DeepSeek). Default body is 18 px Barlow; 17 is the floor, not the target (Qwen).
5. State the floor as an effective size after the 9.7 scale law, and test T3 and T5 at k = 0.8 and k = 1.5 (DeepSeek). The report mixes 1440p measurements with design widths; every number in the build spec gets restated at 1080p design px through the single k (Qwen).

## 6. What stays web-like even if U2 is built exactly as specified

- The soft cast shadow itself: a blurred drop shadow under a dark rectangle is the web's card primitive, and it will read as one at any fill colour (Hydrogen, Qwen).
- The shipyard's bones: left rail plus tabbed console plus persistent header is the IDE and SaaS shell. The gantry has to dominate as a 3D diorama and the rails have to carry silhouettes and physical styling, or the layout keeps the read no matter the skin (Hydrogen, Grok, Qwen).
- Chips, badges and the "?" icon as floating tags rather than parts of the plate (Qwen, Hydrogen).
- Hover as the only home for rules: a web help layer. Decision-critical information needs a visible home; hover is redundancy (Qwen).
- Scrolling lists that read as feeds in the rail and the market tab; page the rack instead (Qwen).
- Registration ticks and hairlines on every container can tip into wireframe density if overused (Grok).

## 7. Conditions and leg record

Conditions for the build that follows this review:

1. The "100% compliant" claim is withdrawn in the report's next revision; the 9.1 question goes to Ryan as Option A versus Option B in section 2, with concept sheets for both, per 9.10.
2. Ember is rationed to the single next action per screen, full fill, dark ink. Hover, focus, selection and active tabs use a bone and ash vocabulary (value lift, bone detent, weight change). Ember in the scene (gantry work-lights) is free; ember in the sheet is rationed.
3. The palette warms: cool slate #101318 is replaced by warm charcoal in the family of the game's existing fills.
4. Separation is by value and hard edge; no soft cast shadows, no specular catchline as a system. Recessed wells are the depth device. The 2 px micro-chamfers are cut; the 6 px registration ticks on square silhouettes stay.
5. The text cuts ship only with the section 4 fixes, and the itemized moved-item manifest required by 9.3 is delivered before build.
6. The type scale ships with the section 5 amendments (T0 added, T1 capped in-game, T3 single-sized, T5 hover wrap, floor stated after k).
7. Follow-on design work is commissioned, not assumed: the start screens including a title composition (9.15), the debrief layout in its fixed order (9.12), the prize screen guard (9.13), mid-battle comfort access with reduce_flashing gating (9.8), and a real treatment for the Campaign Map Panel.
8. Target telemetry pins to the fixed dock inside KEEL; world hover is a one-line name and hit tag. The max-fleet collision case is stress-shown before build (9.4).
9. Two fits are proven at 1080p before build: the 26% drawer holding a full offer card, and a 220 px plate holding the longest ship name plus three hull sections plus the shield arc at the 17 px floor. Both are currently asserted at 1440p only.
10. "Future-proof for gamepad" is struck from the direction's stated benefits. Navigation work is justified as keyboard comfort under 9.16.

Leg record: blind Rey (written before the report was read) converged with the council on the card grid, DOM spacing, layered disclosure and the shipyard as the test case. DeepSeek: named mix, keep 9.1, dissent recorded in section 1. Qwen (Qwen4-Max): named mix "U2 Orders-Sheet", narrow amendment. Grok: U2 contingent on amendment and ember rationing. Hydrogen (Flash seat): U2 with two mandatory modifications (warm palette, ember rationing). No leg defended U2 as specified, and no leg defended the compliance claim.

Refs #3223. Report only: no code, no rule changes, no concept pictures. The 9.1 amendment, if Ryan wants it, is his ruling to make.
