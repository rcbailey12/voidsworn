> Chair note: Grok leg for issue 2414, filed by Rey. Chat: https://grok.com/c/1f504fda-038c-47b7-a669-ca5115582269
> Gate: Fast verified before submitting (composer "Model: Fast", menu Fast checked, Expert unchecked) and after generation (composer still Fast, menu Fast checked). Free Fast mode throughout.
> Route: cloud browser bot-walled on grok.com (blank "Your request was blocked"); leg ran on Ryan's mobile browser per the Nov 29 route ruling. No sign-in was needed there; no Google prompt, no password card.
> Files: all 15 pack files attached in three messages of the same chat (1-5 with the brief pasted verbatim, 6-10, 11-15). Grok confirmed files 1-5 by name in its first reply and 6-10 by name in its second, and said it would wait for 11-15 before writing the leg. Its final reply does not re-list all 15 by name.
> Dashes: the model's text used en dashes in two places ("0.004-0.04"); normalized to hyphens here. Wording otherwise verbatim.
> Browser receipt for the run noted a connection_lost with unknown state; the leg text itself arrived complete in the task report.

Verdict: CHANGE WITH CONDITIONS.
The death picker table is tightly aligned to the faction Never lists, cause rows, and death styles in factions.md, faction_looks.json and deaths_and_hits.md; its validator already blocks the obvious Never breaches and combat fields. Destruct v2 supplies the labelled segments, paired joint faces, room boxes and legal joint sets that the 11.6 proof slice needs, while leaving v1 untouched as the fallback. The conditions are narrow: confirm that the most common battery kills (blast and the dark roll) still read as distinct and high-quality under R473 once the spark rebuild lands, and that the joint-face geometry is deep enough for the interior read at camera 170 on the Eclipse D21_23 pilot. No blockers that should stop the branches; the gaps transcribe into the numbered findings below.

1. Weapon kind x hull size x faction against death looks and Never lists
Verdict: KEEP.

OBSERVED: resolve() takes the rules cause as the outer key, applies weapon adds/drops only when the weapon cause matches, then faction style_tags (skipped for dark/melt), extras, overlays, swaps and hue rules. The validator walks every weapon x size x faction (plus dark for dark_roll weapons) and fails on any tag in a Never list or any colour that fails hueBreach.

INFERRED: the checks cover the cases the pack can test. Concrete matches:

hegemony never list (hot_glow, ember, molten, fire, melted_flaps) + cut override to cold_blue_white_edge + cold_edge swaps matches factions.md "Never: rust, asymmetry, ornament, warm light" and damage_effects_quality.md Directorate cold blue-white edge.
ithar never (fire, smoke, ember, molten, melted_flaps) + pane_shards / cold_edge swaps matches "Never: smoke, soot, fire, ember".
deathless hue require [250,300] + never fire/ember/molten matches "all violet".
chorus swaps (shrapnel→bone_shards, glints→flesh_strands, hot_glow→seared_tissue) + melt override to chorus_own_rupture matches the organic rupture description.
melt never list (fire, smoke, vapour, vent_gas, gas_jets, big_flash) matches R398.
ion drops hot_glow/melted_flaps and sets cold_scar_lights_first; turbo keeps cut by weapon id.

No resolved entry in the pack lands on a Never list that the validator would miss. Squadron forces wing_pop; escape_pods are gated to the three metal factions and excluded from melt/tidal. The table is presentation-only and does not touch combat fields.

2. Reachability of plan 11.3 / 11.4 causes and variety of common kills
Verdict: KEEP with one thin case to watch.

OBSERVED: every cause in death_table.causes is produced by at least one weapon, trait or view_cause:

blast - batteries, flak, empty weapon id;
cut - lance, pulsar, ion, turbo/hturbo (plasma trait);
flay - gauss, nlance, doom (gauss trait);
big - torp, htorp, startorp, bombs, ram;
melt - tendril, bioplasma, sporeb (acid/spines);
dark - battery dark_roll or board;
tidal - explicit cause or empty-weapon path.

11.4 extras (pieces_still_dying, secondary_blasts, chain_blasts_down_spine, faction_break_style, weight, edge_cooling, escape_pods, matching_sound, settle_into_one) are size- and cause-gated and therefore reachable on the hulls that need them.

INFERRED: the most common kill is a battery (blast or the 3-in-10 dark roll). Dark is intentionally the cold-hulk path (no break, lights_die + vent_gas). Blast on a small hull collapses to the "pop" archetype with few extras; that is the thinnest case. Larger hulls gain chain_blasts, reactor overlay, edge_cooling and faction style_tags, so the same cause does not look identical. R473 variety is therefore carried by size, faction swaps, weapon adds (peppered_debris on flak) and the later spark/mesh-debris rebuild, not by inventing new causes. No cause is unreachable.

3. Destruct v2 labels, joint faces and room boxes vs 11.6 proof slice
Verdict: KEEP; supplies the data the proof needs.

OBSERVED from destruct_v2.py, ships_destruct_v2_section.md and the selftest:

segment labels (TEXCOORD_2 / CUSTOM0) on every triangle, machines riding whole with their box centre, ranges sorted by segment → death_seam_check can verify the v2 payload and the wound can stay open on the wounded mesh;
joint faces (hidden child nodes, paired, opposite-facing, material _joint, depth clamped) → the torn wall between outer skin and liner is present for the interior read;
room boxes with role (magazine/core/engine/crew/hangar) and owning segment → cook-off and secondary sources can be driven from the correct piece;
legal joint combinations (at most 3 pieces, each ≥ 0.15 length) → wreck settles inside the hex leash with the R469 piece cap;
v1 seams record left untouched and switch off by default → old-hull fallback works in the same battle;
selftest proves good_v2, missing/mixed labels, unpaired faces, rooms outside or under holes, split machines, dropped joints and illegal legal sets all fail as required.

INFERRED: the payload therefore gives the proof slice the geometry and ownership data it needs for "wound stays open, right interior shows, every legal joint combination, death_seam_check on the payload, old-hull fallback". The three-kill overlap and reduced-flash modes are runtime concerns outside the export; the payload does not impede them. The only soft spot is that joint faces are wall strips only (decks and rooms tear by label); depth is clamped to 0.004-0.04 of length. That is enough for the plan's "coarse, high-contrast cut faces" once the interior triplanar and cavity lights are applied, but it must be judged on the D21_23 pilot at camera 170.

4. Board picks in the death-picker-table section
There are seven.

Hull-class mapping (carrier/battleship → capital; battle-barge/bio-titan/ark/tomb-ark/dreadnought/super-dreadnought → flagship; squadron → wing_pop).
Adopt as written. Matches the sizes table and the R469 three-piece cap; keeps flagship staging distinct.

Small-hull archetypes by cause (blast/flay → pop; dark → roll; cut → torch; big → snap; melt/tidal → none).
Adopt as written. Gives the frequent small kills a readable one-beat read without cluttering the board.

Chorus palette from damage_glow + the four tag swaps (shrapnel/glints/hot_glow/melted_flaps → bone/flesh/seared/torn).
Adopt as written. Required by the organic Never list and the absence of a death block for Chorus in faction_looks.json.

"sparks" written as "glints" (R473).
Adopt as written. Direct implementation of the straight-line ban.

Melt acid-green is a weapon mark, exempt from faction hue rules (R398).
Adopt as written. Matches the hard-rimmed yellow-green patch rule and keeps cook-off colours in the victim's own palette.

ram / board mirror the view causes (big / dark); empty weapon id uses the cause row alone.
Adopt as written. Keeps presentation in step with the battle view without inventing new causes.

Escape pods only on voidsworn / hegemony / corsair, never on melt or tidal.
Adopt as written. Matches the 11.7 human-faction gate and the Never lists of the three non-metal factions.

Numbered findings

KEEP. No Never-list contradiction survives the validator.
Evidence: death_table.json factions.never / swap / hue / cause_overrides; death_table_check.js never_breach and hueBreach walks; death_table_tests.js cases for eclipse colour, glasswright fire, melt smoke, chorus unswapped shrapnel. OBSERVED.

KEEP. All seven plan causes are reachable from weapons, traits or view_causes.
Evidence: death_table.json weapons and view_causes; tables_excerpt.json W / FAC_WTRAIT / KILL_CAUSES; resolve() logic. OBSERVED.

CHANGE (watch only). The thinnest common kill is a battery blast (or dark) on a frigate/destroyer.
Evidence: sizes.small = true, break_lines 1-2, main_pieces_max 2, few extras; R473 variety bar in damage_effects_quality.md. INFERRED: once the curved-mote + mesh-debris rebuild lands, re-check the small-hull blast row on video; if it still reads as a single shared pop, add a weapon-fit or size-gated extra. No table change required now.

KEEP. Destruct v2 supplies segment labels, paired joint faces, room boxes with roles, owners and the legal joint set required by the 11.6 proof.
Evidence: destruct_v2.py apply() and validate(); ships_destruct_v2_section.md; destruct_v2_selftest.py good_v2 and failure cases; plan 11.2 / 11.6. OBSERVED.

KEEP. v1 remains the runtime fallback; the switch is off until the proof slice.
Evidence: destruct_v2.py "v1 stays exactly as it is"; export7 wiring "switch is off for every ship until the 11.6 proof slice"; check_export only runs the v2 half when present or switched. OBSERVED.

CHANGE (measurement only). Joint-face depth is clamped 0.004-0.04 of length and is a wall strip only.
Evidence: destruct_v2.py WALL_MIN/MAX/DEFAULT; ships_destruct_v2_section.md "joint face is the wall strip only". INFERRED: sufficient for the plan's coarse high-contrast faces once the interior triplanar is applied, but must be confirmed on the Eclipse D21_23 pilot at camera 170; if the interior read is still thin, raise the default depth in a follow-up, not in this PR.

KEEP. Reactor overlay and chain_blasts are correctly gated away from dark and melt.
Evidence: death_table.json overlays.reactor.not_causes and extras.chain_blasts_down_spine.not_causes. OBSERVED; matches R398 and the dark-hulk path.

KEEP. Escape-pod and style-tag gating match the three metal factions and the non-metal Never lists.
Evidence: death_table.json extras.escape_pods.factions and the per-faction never / style_tags blocks; factions.md Never lines. OBSERVED.

Not checked

- Actual GPU timing, flash-counter refusals or memory of any death effect (all figures in the pack are estimates).
- Runtime behaviour of the still-unwritten game-side reader of death_table.json.
- Visual contrast of the joint-face strips or the acid-green melt patch on real pixels; the pack contains no capture frames.
- Whether the Chorus Bio-Titan (capital-tier) receives the metal heel/dip/sag and still reads organically (noted as an open visual check in damage_effects_quality.md).
- Any ship json or GLB outside the selftest fixture; the legal sets and room ownership are proved only on the C15s_23-derived fixture.
