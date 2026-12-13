# Battle HUD round 4

H4 is a concept, not in game. Refs #3275.

[Compare H1 and H4](battle_hud_H1_H4_sheet.png) or open [full-size H4](battle_hud_H4.png). The original [H1](../battle_hud_H1.png) is unchanged.

H4 keeps H1's left fleet rail, low command deck, recessed ship art, L / R weapon markers and raised order buttons. The warm iron-charcoal finish, bone lettering, pale shield blue and single ember action carry through. Pick H4 if the combat readouts are easy to scan without losing the board.

- [Weapon rows](battle_hud_H4_weapons.png) show hit percentages and short bars, plus plain range and arc labels. The numbers illustrate the readout. The odds are previews if the lane clears, not shots through the station.
- [Ship sections and called shots](battle_hud_H4_sections.png) put section condition under the ship and the section selector under the target. MID shows the called-shot example and its accuracy and crit tradeoff.
- [Target detail](battle_hud_H4_target.png) puts hull, armour and evasion on one line, with the facing shield and station warning directly below.

The comparison contains one 720 px artwork row with matched framing. The full panel is 1920 × 1080. The close crops use the generated picture's native pixels. The round 2 B2/B3 concepts and live relay-2 `pc-in-3137` shots 5 to 7 are visual references, not the source of H4's illustrative battle state. Weapon ranges and called-shot modifiers were checked against `godot/rules/data/tables.json` and `godot/rules/rules.gd`.

## Image prompts

Both passes used built-in image generation. The first used H1 as the edit target. The second used the first H4 output for a small readout correction. Layout and art are generated. Packaging only adds labels, frames, crops and provenance.

### H1 to H4

```text
Edit this exact H1 Battle HUD screenshot to make H4 for Embers of the Hollow Sun. This is a precise UI mockup revision, not a design reset. Render one crisp 16:9, preferably 1920x1080, PC screen. Retain the exact H1 battlefield composition above the deck: steely orange-lit orbital station on right, three bronzed player ships by picked hex, distant enemy raider, dark sky, fine hex grid, ROUND 2 / YOUR TURN, Ashfall Hullbreakers and the YOUR FLEET rail with precisely the same three ships, states and selection. Keep H1's unified low deck of four bays, open battlefield, detailed bronze Resolve of the Reach rendering wholly within its recessed bay, left/right markers, all six original icon order buttons, and the orange END SHIP as the only saturated orange UI action. Iron-charcoal matte metal, distinct physical edge-lit bevels, inset wells, cast shadow beneath buttons, bone lettering and pale shield blue. No flat web controls, glass blur, neon, pill shapes, extra floating panels, or large new boxes. Make the deck just tall enough for type; widen the center two bays by reclaiming some unused order-bay width. Use a sharp condensed heading face and highly legible sans-serif data. Keep the H1 outer wide landscape aspect; do not reproduce the old footer, caption or provenance stamp or the black pillarboxes.
Only the four-bay combat deck changes. Ship bay keeps its name, portrait, Hull 220 / 220, Shield 60 / 60, Move 0 / 3. Tuck a single slim section-health row directly below the portrait and within the same deck, in three evenly aligned columns with clear state under each label: "PROW" above "Intact", "MID" above "Damaged", "ENG" above "Broken". Use muted indicators and words, no new panel. Ship points right; place these three groups in reading order as a legend, not as labels physically attached to the render.
Weapon bay: Four honest, roomy two-line rows separated by fine shallow grooves. The first column displays the L marker, R marker, lance arrow icon, flak burst icon. Top line uses weapon name left, scan-aligned readout right. Second line uses range and best range left, a short recessed pale segmented hit-chance bar right where eligible. Use exactly this content, do not invent abbreviations: (1) "L" and "Heavy Sear Battery" with "72% to hit" and "Up to 5 hexes · Best at 3"; (2) "R" and "Heavy Sear Battery" with "Out of arc" and "Up to 5 hexes · Best at 3"; (3) "Oath Lance" with "64% to hit" and "Up to 7 hexes · Best at 6"; (4) "Spark Flak" with "Out of range" and "Up to 2 hexes". Bars at 72% and 64% respectively only, neither bright orange. Set the words exactly and leave unavailable bars empty or absent.
Target bay: keep heading "HULLBREAKER RAIDER". Immediate second line "Hull 26 / 26   Armour 5%   Evasion 28". Next line keeps the pale blue shield wedge, with "Prow shield 9 / 9 · catches 7". Below that, muted terracotta line "Blocked by station". Hit chances shown in Weapon bay are previews, not a promise to fire through the station. Then true selector with three distinct low square beveled click targets in a single line, "PROW", "MID", "ENG", with MID softly outlined in bone, not orange. Include a tiny but legible line "Called shot · −10 accuracy · +15 crit chance". Selector is inside target bay only.
Orders bay: keep "END SHIP", "Brace", "Surge", "Turn left", "Turn right", "Fire for Effect", "Undo", with each H1 icon. Preserve the visual weight and shadow of the real physical controls. No new copy. The image must read as the same H1 scene and same warm, deep H1 interface, with faster-scanning combat information and no text glitches.
```

### Readout precision pass

```text
Make a high-fidelity micro-edit of this H4 Battle HUD concept, one 16:9 output. Preserve the entire scene, exact H4 layout and dimensions, ship art, left fleet rail, target readouts, all buttons, their inset warm iron-charcoal material and depth, pale blue shield, ember End Ship, headings and all other text. Edit only the following for gameplay clarity. In the two L/R weapon rows, spell the real gun name exactly "Heavy sear flank battery" on each row, using a slightly narrower face so it fits. Keep "72% to hit" for L and "Out of arc" for R and the existing "Up to 5 hexes · Best at 3" below each. Keep "64% to hit" and "Up to 7 hexes · Best at 6" for Oath Lance, and "Out of range" and "Up to 2 hexes" for Spark Flak. Keep the two hit bars, fill 72% and 64%. In the existing warning line in the target bay, keep "Blocked by station" and append a small muted "Odds if clear" to make clear the percentage bars are previews. In the player ship bay, change Hull "220 / 220" to "136 / 220" with a roughly 62% filled bone bar, and change Move "0 / 3" to "0 / 1" with empty bar. This shows a wounded ship consistent with the existing PROW Intact, MID Damaged, ENG Broken readouts. All other existing pixels and lettering stay as close as possible to the input. Text must remain exact and easily readable, do not add a footer or a caption.
```

