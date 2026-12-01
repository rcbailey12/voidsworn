# Muse review: PR 2473, ghost, markers and terrain words (issue 2464)

Reviewed at pin 3eb4c8ff (branch opus/issue-2464, OPEN, unmerged). Issue 2487.
Legs: Rey (blind, first), DeepSeek, Qwen (Qwen4-Max), Grok, Hydrogen (Flash seat). Rey chairs.
Reviewed against R490, R492, R493. Research and review only (R451, R468).

VERDICT: APPROVE on 3eb4c8ff.

All five legs approve (three with changes, all minor). The shared marker law is real: every board marker is built by the one helper with colours from the one role table, the band middles are preserved exactly so the look does not move, the ghost is the hull's own meshes with no grown shell, and the terrain words now come from the one rules table. The items below are suggestions and confirmations, none of them blocking.

## Suggestions

1. Ghost ring width and radius source (Hydrogen). The ghost ring is drawn at MARK_W 0.5 like the other markers, but its radius comes from the ship's own footprint minus 0.25 rather than from the shared law's radius source the other rings use. Confirm that is deliberate (the blind leg verified the value matches the ship's own footprint, so the ring hugs the hull it ghosts), or route it through the same source for consistency. OBSERVED (values); INFERRED (whether the difference matters).

2. mark_radius comment is off by 0.05 from the visible ring (blind leg; Qwen converges).
godot/render/ship_view.gd:1023: "var radius := _highlight_inner_radius() + 0.6 if highlight else _footprint_radius()". OBSERVED.
The value is unchanged from the old torus outer radius, so nothing regressed, but the visible band's outer edge is now inner + 0.55 (band middle inner + 0.3, visible line MARK_W 0.5 wide). The only caller is the mark-overlap suppression in battle.gd, and overstating errs toward hiding, the safe direction. Fix the comment or the value so the next reader reasons from the right edge.

3. The fade uniform in both new shaders is never set (blind leg; Hydrogen and Qwen converge).
line_style.gd MARK_SHADER and plan_ghost.gd LOOK_SHADER both declare "uniform float fade = 1.0"; nothing sets either, and marker fading runs through the colour alpha instead. OBSERVED. Both default to 1.0 so nothing renders wrong. Wire it to something or drop it, so the next reader does not assume it is the fading path.

4. Mirrored hulls and the ghost look pass (Qwen, new at chair).
plan_ghost.gd LOOK_SHADER uses cull_back; copy_hull preserves the hull's basis, so a mirrored ship (negative scale) flips face winding and the look pass could cull its outward faces. INFERRED from the shader and the copy code; no leg rendered a mirrored ghost. Worth one visual confirm on a mirrored hull before this is forgotten; if it bites, cull_disabled on the look pass is the one-line answer.

5. Dot clamp floor (Hydrogen). _dot_scale clamps to [0.05, 1.0]; at extreme zoom-out the floor keeps the dot larger than its 7 px target. OBSERVED from the code; the blind leg verified it returns 1.0 at the battle camera and shrinks correctly up close. Behaviour at the floor is a look call, not a defect; noted so it is a decision rather than a surprise.

6. Confirm the oracle export no longer emits TERRAIN_INFO into the campaign file (blind leg; DeepSeek's version of this point is answered here).
The PR deletes the TERRAIN_INFO block from godot/campaign/data/campaign_tables.json and its check asserts the file has no such block. The blind leg verified against live main sources that no production code reads the deleted copy (campaign.gd loads the file but never references TERRAIN_INFO; the only readers are the rules table's). INFERRED: the campaign tables are re-exported from the oracle on every parity run, so if the exporter still emits the block, the next re-export restores it and this PR's own check fails loudly. A process confirm, not a code defect.

## Dropped at chair (checked against the pin)
- DeepSeek's claim that the ghost depth pass lacks a blend mode: the pin's DEPTH_SHADER sets blend_mix. Dropped.
- DeepSeek's claim that copy_hull does not recurse into child meshes: _walk recurses. Dropped.
- Hydrogen's key-light finding: an artifact of the condensed paste; the pin's plan_ghost.gd uses the key light in ALBEDO. Dropped.
- DeepSeek's fwidth point stands only as a note: the kink fix (fwidth of UV.x times qw, not fwidth of the abs value) is in the shared QUAD_SHADER, so it applies to every quad line, which is the R490 direction, not a local patch.

## Verified holds
- One law for markers: footprint, selection and ghost rings all come from line_style.gd mark_ring / mark_broken_hex with mark_material, colours from ROLE (footprint_ally, footprint_enemy, ghost_ring carry the exact values the old hardcoded colours used). No TorusMesh and no GHOST_COL remain in ship_view.gd or battle.gd; the old enemy broken-hex segments are preserved verbatim. Band middles preserved exactly in all three markers; the visible line is now uniformly MARK_W 0.5.
- The ghost is the hull itself: copy_hull duplicates the hull (basis preserved, so scale and mirror carry over), strips fx nodes, lights, particles, decals and non-mesh geometry, applies the two-pass material (depth-only pass first, look pass depth_draw_never), and moves no vertex in either shader. Only the nearest surface shows; inner parts never stack into a milky fill.
- Drop-line and dot caps do what D6 asked: max_px DROP_MAX_PX 3.0 on the line; the dot shrinks to DROP_DOT_PX 7.0 screen pixels; the dim uses max(w0, LS_CORE_W) so a capped line does not dim as if it were wide.
- Terrain words from one table: the campaign copy is deleted, the rules table's TERRAIN_INFO is the single source (hulk look "A dead hulk.", fx no longer "burning"), and battle_api, battle.gd's hex tip and legend all read it. The armed_preview_test wording change follows the table's kind name.
- The new check covers what it claims: ghost mesh/light/particle assertions, no-grow and no-VERTEX assertions in both passes, pass order, no TERRAIN_INFO in the campaign file, no "burn"/"burning" in terrain words (except "line of fire"), no hardcoded blocker sentence or TorusMesh in battle.gd, and the drop caps.

Not checked:
- The checks were not run for this review; the ghost, markers and caps were verified by reading the shaders and the check, not by running the game. No leg rendered a mirrored ghost (suggestion 4).
- The two sha256 bumps (campaign_tables.json, tables.json) were not independently recomputed; the repo's table-integrity check is the arbiter.
- The campaign test directory was grepped in part by the blind leg (0 hits everywhere checked); the load-bearing fact, that no production code reads the deleted copy, was verified directly.
