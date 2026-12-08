# DeepSeek leg, issue 3426
# Model: DeepSeek, DeepThink ON / Search OFF verified before and after.
# Chat: https://chat.deepseek.com/a/chat/s/3f66cd9b-57e2-4361-a2a4-823bb37f70f5
# Brief sent in two parts via "Paste original" (paste converted to .txt);
# the recovery duplicated the text in the composer; the model acknowledged
# the duplication and answered the full brief.

Q1 — Station LOS vs. what is drawn

What blocks, from the evidence: station is in BLOCKING; debris and nebula do not block sight. A station-map centre makes 19 station-terrain hexes (distance ≤2). A station hole is 19–37 station-terrain hexes, and every cell in the hole blocks. Defend encounters use a 3-hex station at the board edge.

Which layout under-draws more?

- Station map's 19-hex disc: rules block 19 hexes; the scene draws one station model for the cluster. The evidence does not give that model's exact hex footprint, so the exact under-draw is not computable. If the model visually occupies only the centre/one hex, the under-draw is up to 18 blocking hexes. If the model is larger, less.
- Station holes: rules block 19–37 hexes; the scene draws one station model sized to the area, with rocks or debris scattered on its other hexes. Since every hole cell is station terrain and blocks, any hole cell drawn as debris (non-blocking) is a blocking hex that looks clear; rocks look blocking, so they are less misleading. Worst case, if the station model covers one hex and the rest are drawn as debris, the under-draw is up to 36 blocking hexes. Exact count depends on the model footprint, which the evidence does not specify.
- Conclusion: by raw area, the 19–37-hex station holes are the bigger problem, especially larger holes. By frequency/predictability, the station-map 19-hex disc is likely the more consistently visible offender — that is an inference, since the brief does not give map frequency. The defend 3-hex station can also under-draw by up to 2 hexes if one outpost model does not cover all three, also an inference.

Recommended display-only fix: do not rely on the 3D station model to communicate blocking. Put a consistent blocking overlay on every BLOCKING terrain hex — station, rock, hulk, planet — regardless of which model is drawn there. For station holes, every station-terrain hex should get the station-blocking overlay even if the scene draws debris or rock on it. Debris and nebula should get a cover indicator, not a blocking indicator. When targeting, draw the LOS line and mark the first blocking intermediate hex with a reason, e.g. "Blocked by station at C4." Since los currently returns only a boolean, add a UI-only helper that reports the blocker hex; do not change LOS rules. For two-hex ships, show that LOS is clear if any footprint hex pair sees, not just a centre-to-centre line.

Things that can make a shot look blocked when it is actually clear:

Debris and nebula do not block sight; they only impose cover penalties. A shot through them can look obstructed but is clear.

A large single station model can visually overhang adjacent non-station hexes, making clear hexes look blocked. This is an inference from "ONE station model for the big cluster."

A station-hole's one station model sized to its area can visually spill onto surrounding non-blocking hexes. Also an inference.

For two-hex ships, a centre-to-centre line may cross a station while another footprint pair is clear; drawing only one line would falsely look blocked.

los never checks endpoints. If the UI visually treats endpoint terrain as a blocker, that would be stricter than the rules; the UI should mark only intermediate blocking hexes as the cause.

Q2 — Hit % before firing: short spec

Placement: Anchor the number to the target hex or the target end of the firing arc. Use a high-contrast neutral pill/plate; do not use the ember-orange accent for hit odds, since that colour is reserved for the next action. On hover/focus, expand a small salvo panel. The number must be visible before firing, not only in a post-shot summary.

Multi-gun salvos: The target-hex pill shows the selected gun's chance plus a compact salvo cue. The expanded panel lists each gun separately: gun name, per-gun hit %, and per-gun expected damage = hit chance × that gun's expected damage on hit. The salvo total is Σ per-gun expected damage for guns with LOS, labelled "Expected total." Never pair one gun's hit chance with all guns' damage. If the summary is hit-only, show expected hits = Σ per-gun hit % and label it as hits, not damage.

Range cost: Include the small range cost inside each gun's percentage. The breakdown line should say the current distance, the gun's best range, and the range penalty, e.g. "Range: 9 hexes, best 6, −X%." If a longAim bonus applies, name it or include it explicitly in the range line; do not let it disappear into "other effects."

Torpedo evasion: For torpedoes, the evasion breakdown must say "Target evasion E ×1.5 (torpedo) = −X%." Do not say "doubled." For non-torpedoes, show the normal multiplier only if it is not 1.0.

Blocked target: In the same slot where the % would appear, show "Blocked" / "No line of sight" plus the reason if known, e.g. "Blocked by station at C4." Show no hit percentage for a fully blocked shot. For multi-gun, list blocked guns as "Blocked" per gun and compute the expected total only from clear guns; show "2 of 3 guns blocked" if relevant.

Readability: Minimum 17 px at 1080p at UI scale 1.0; at UI scale 1.275 the text must scale up, not clip or shrink below the scaled minimum. Use a solid/translucent backing plate for contrast, icon plus text for blocked state, and no colour-only encoding. Test the pill, the per-gun panel, and the blocked-reason text at both scales.

Q3 — Outside check of hitWhy

Mostly aligned, but these are the player-visible issues:

Torpedo wording will be wrong after the owner's ruling. The special "doubled against torpedoes" line is keyed to the evasion multiplier being exactly 2.0. Once torpedoes use 1.5×, torpedoes will lose the special wording entirely — or, worse, any other weapon with a 2.0 multiplier would be mislabelled "against torpedoes." Fix the label to key on weapon type / torpedo flag and the actual multiplier, e.g. "Evasion ×1.5 (torpedo)." Never show "doubled" for 1.5.

The range line is too thin for the "furthest ship is easiest" complaint. "A range line with the gun's best range" names the best range but, from the evidence, does not clearly show current distance, hexes beyond optimum, the falloff amount, or the longAim bonus. A player can see "best range 6" and still not see why a farther shot is easy or hard. Show current distance and the actual range penalty; name longAim if it applies.

"Other effects" can hide large, noticeable modifiers. The header says unnamed lineage skills, commands, riders, called shot, etc. collapse into one line. _hitChance_raw also has "several faction skill terms," and hitWhy names only some (Nemesis, wing on the hunt, marked). If a command/lineage/rider term is large, it can offset range and evasion and directly confuse "the longest, furthest ship is easiest." Split out any unnamed term above a small threshold — at minimum the largest contributors — rather than one opaque bucket.

Screen evasion and rider cut are inside target evasion. If the evasion line does not state "includes screen/rider," it is not wrong, but it is less transparent. Consider "Evasion (incl. screen/rider) E ×1.5."

Special skips can look like missing penalties. The no-falloff case and the skill that skips nebula/debris/ion penalties should be named when active ("Nebula ignored — skill"), or they will read as inconsistent lines.

Keep rakeBonus out of hitWhy. The evidence says it is added in the damage-estimate path, not _hitChance_raw. It should not appear in the hit-chance breakdown; it belongs only in expected-damage math.

"Near miss" should not replace the pre-fire number. If it is a post-shot torpedo label, fine; ensure it is not shown as a hit-odds state before firing.

Single most important fix across all three: make the pre-fire overlay authoritative and transparent — every blocking station hex visibly marked, and a blocked shot showing "Blocked by station at [hex]" instead of a number — while the same overlay shows per-gun hit % with range and torpedo-evasion terms named. That directly addresses the Dec 6 "blocked by station" complaint and prevents the new hit-% display from hiding the same LOS ambiguity.
