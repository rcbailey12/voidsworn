# Grok leg, issue 3426 (ideation seat)
# Model: Grok Fast, verified Fast before and after. Device browser (Ryan's Pixel),
# no sign-in requested, no password used.
# Chat: https://grok.com/c/c62c8e46-b823-46a5-9c66-d77f52c308d2
# Received the pack brief (same text as all legs).

1. Station blocks a shot that looks clear

From the evidence, two layouts expand the blocked area beyond what the scene draws as a coherent station model:

Station maps (rules.gd:999-1033): every hex within distance 2 of the centre is terrain "station" - a solid 19-hex disc. The battle scene draws ONE station model for the big cluster. The model therefore occupies only a fraction of those 19 hexes; the remaining ring (roughly the outer 12-13 hexes of the disc, depending on exact model footprint) is invisible station terrain that still returns true from blocks() / sightBlocked(). Comment R314 explicitly calls out the 19-hex block.

Station holes (rules.gd:962): irregular blobs of 19-37 hexes, every cell station terrain. After issue 2459 the scene draws one station model sized to the hole's area, then scatters rocks/debris on the other hexes of the blob. The model therefore covers only the "core" of the 19-37 cells; the remainder of the blob is still full station terrain and fully blocks LOS, but is drawn as rocks or debris (which do not block).

The 19-37-hex station holes are the larger problem. They are both larger in absolute area and more irregular, so the mismatch between the single sized station model and the true blocking footprint is bigger and more variable than the fixed 19-hex disc. Defend encounters (3-hex edge station) are small enough that model and terrain are closer.

Display-only recommendation (LOS rules stay unchanged)
When any intermediate hex on a prospective LOS is station terrain, treat the entire contiguous station-blob (or the 19-hex disc) as a single visual blocker. Options that stay inside the existing drawing path:

Extend / grow the station model (or add a semi-transparent "station mass" silhouette) to the true bounding hexes of the terrain cluster.
Or, while the player is aiming, overlay a faint station-terrain highlight on every hex that blocks() returns true for, so the invisible ring or the non-model parts of a hole become visible at the moment the shot is blocked.

Either way the player sees "this whole mass is solid" rather than "the model looks clear but the shot dies."

Things that can make a shot look blocked when it is actually clear
Nothing in the evidence produces a false-positive block. Debris and nebula explicitly do not block. The only mismatch is the opposite direction: terrain blocks more than the drawn model shows. (If a past visual bug ever drew rocks/debris on station hexes without updating the model, that would also look clear while still blocking; the 2459 fix description implies this was partially addressed but the underlying terrain size was left alone.)

2. Hit % before firing - short UI spec

Placement: the hit percentage appears on the firing arcs themselves and/or on the target hexes the moment a legal weapon is selected and a potential target is under the cursor / locked. It is visible before the fire confirmation, not only after. Minimum text size 17 px at 1080p; must remain legible at both UI scale 1.0 and 1.275. The single accent colour (ember orange) is reserved for the next action; hit numbers use neutral / readable contrast.

Multi-gun salvos: show per-gun hit chance (e.g. "Gun A 62 % / Gun B 48 %") plus an expected-total damage figure derived from those independent chances and the guns' damage values. Do not collapse to a single mixed percentage that multiplies one gun's chance by the whole salvo's damage.

Range cost: the newly added small range cost is folded into the displayed percentage exactly as the existing range-falloff term is; the hover breakdown (hitWhy) continues to surface it on its own line so the player can see why a longer shot is lower.

Torpedo evasion: torpedoes now use 1.5× target evasion (owner ruling). The number itself already reflects the new multiplier. The breakdown text must stop saying "doubled against torpedoes" and instead say "×1.5 against torpedoes" (or simply "torpedo evasion penalty") so the wording matches the math.

Blocked target: when los() is false, show no percentage. Display a clear "Blocked" (or "No line of sight") label on the arc / target hex instead. Do not show 0 % or a greyed number that could be mistaken for a low but legal shot.

Readability invariant: at both scale 1.0 and 1.275 the percentage (or the "Blocked" label) must stay readable under the 17 px minimum; no other UI chrome may obscure it.

3. Outside check of the breakdown (hitWhy vs _hitChance_raw)

Named lines that correctly track the raw terms: weapon accuracy, crew aim, target lock (+15), full ahead (−15), range line (with optimum), target evasion (with class), dazzled, small-craft (−15), nebula/debris cover, ion-storm firing (−10), crew-loss steps, burning target, motion terms (stationary bonus / fast penalty), synchronized fire, and the three named faction skills (Nemesis close-range, wing on the hunt, marked). Rounding, 5/95 clamps, sure-hit paths and Surge −20 are also reconciled so the parts sum to the shown number.

Issues a player would notice

"Doubled against torpedoes" is hard-coded to the old 2.0 multiplier. Once the owner's 1.5× change lands, the wording becomes factually wrong. This is the clearest label error.

"Other effects" bucket: lineage skills, commands, riders and called-shot modifiers are collapsed into one line. The motion term and the various skill bonuses/penalties already named are not in that bucket, but any remaining un-named skill or rider that systematically favours longer-range or larger ships could still hide inside it. That is the most plausible place for the playtest complaint "the longest and furthest ship is easiest and it's not always clear why." Because the bucket is opaque, a player cannot tell whether a distant target is receiving an un-named accuracy or evasion relief that a nearer target is not.

rakeBonus lives outside _hitChance_raw and is only added on the damage-estimate path. It therefore never appears in hitWhy; that is correct for a pure hit-chance breakdown, but players who see higher expected damage on certain angles may still wonder why the percentage itself did not move.

No evidence of a term that is computed in raw but completely omitted from both the named lines and the "other effects" reconciliation; the sum always matches.

Single most important fix for the next build
Make the blocked area of every station terrain cluster visually match the terrain that actually blocks LOS (extend the model or add an aiming-time highlight of the true station hexes). Everything else - visible per-gun hit percentages, the range-cost and 1.5× torpedo wording, and a tighter "other effects" breakdown - will still feel opaque if the player cannot see why a shot that looks clear is refused.
