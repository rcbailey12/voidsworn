# Muse review: PR 2462, wreck pieces from one source (issue 2459)

Reviewed at pin b4a53984 (branch codex/issue-2459). Issue 2487.
Legs: Rey (blind, first), DeepSeek, Qwen (Qwen4-Max), Grok, Hydrogen (Flash seat). Rey chairs.
Reviewed against R490, R492, R493. Research and review only (R451, R468).

VERDICT: APPROVE WITH CHANGES on b4a53984, with a head warning: the PR head has moved past the pin to c1f5312d since the pack was built. This review is at the pin, as briefed. Re-read the findings against c1f5312d (or confirm the new head only carries the Astra fixes already at the pin) before merging.

The one-source claim is true at the pin: the living field, the hole scatter, the station and hulk fallbacks, and the board's hulk-hex bits and kill hulks all draw from LIVING.wreck_pieces(), the core math is provably sound, and the board no longer double-draws inside a hole. The changes are one cross-PR staleness trap, one reviewer-directed comment that should not be in the tree, and small cleanups.

## Findings, blockers first

1. BLOCKER (process): the head moved past the pin.
Pin b4a53984 ("Astra review fixes on PR 2462"); the PR now sits at c1f5312d. OBSERVED (blind leg, re-verified by the chair when the pack was built). Everything below is verified at b4a53984 only.

2. MAJOR, cross-PR: the hulk hole cap hardcodes the old size law.
godot/world/blocker_visuals.gd:10: "const HULK_HOLE_MAX_LEN: float = 31.0 * 1.6" with the comment "# HT.CLS_LEN["Super-dreadnought"] * HT.SHIP_K". OBSERVED (chair-verified at the pin file).
The product is 49.6, the longest drawn capital under the old law, so the cap is right today. PR 2481 (same batch) redraws the longest class at 32.0, so the moment 2481 lands this cap is roughly one and a half times the longest drawn capital and no longer means what its comment says. (The blind leg's 25.1 to 26.9 figures were the superseded first curve; 32.0 is the pin value in 2481.) Fix: derive the cap from the size law (HT.drawn for the longest class) instead of hardcoding the product, or land 2462 after 2481 with the cap re-checked. This is exactly the local-copy failure R490 exists to prevent, one file over.

3. MAJOR (hygiene): look_bench.gd gains a header comment instructing reviewers not to cite it.
The pin diff's look_bench.gd change is comment-only, and its new header tells reviewers to treat the file as out of scope for citation. OBSERVED (chair's own reading of the diff).
Reviewer-directed text inside a code comment is not a ruling and does not bind this review; the diff was read and pasted to every leg in full. Whatever the file's history, instructions to reviewers belong in the issue or the review protocol, not in a source comment that ships. Ask: remove the header (keep any factual part of the comment), and the Board may want a standing note that source files do not address reviewers.

4. MEDIUM: hole_depths checks only the axial ring neighbours (DeepSeek; mechanics confirmed by the chair's reading of the diff).
godot/world/blocker_visuals.gd, hole_depths. OBSERVED.
The depth walk scores a hex by its axial neighbours, so a hole whose rim is irregular in the other directions can score a hex as deeper (more interior) than its true distance to the rim. The core proof (deepest hex, depth minus 1, triangle inequality) still guarantees the fitted piece sits inside the hole, so this cannot put a piece outside the hole; it can pick a less central hex than intended on lopsided holes. The parity test's lopsided case (19 hex hole, 7 hex core) passes by design, which bounds the practical risk. Worth a comment in the code stating the axial approximation, or a full six-direction distance if the Board wants exact centres.

5. MINOR: duplicated _in_hole early-return in _wreck_bits (DeepSeek; verbatim in the diff).
godot/scripts/board.gd, _wreck_bits: the same early-return guard appears twice in sequence. OBSERVED. Dead repetition; remove one.

6. MINOR: env_reconcile defaults HEAD to main (DeepSeek; verbatim in the diff).
The reconciliation tooling added here defaults the comparison head to main rather than to the branch under review. OBSERVED. Fine for a report against main, wrong default for reviewing a branch; take the head as a required input or default it to the current checkout.

7. MINOR: add_debris_rocks is dead code (blind leg).
godot/world/world_living.gd:1877: "static func add_debris_rocks(batch, pieces: Array, mat: Material) -> void:". OBSERVED.
_debris no longer builds a batch and no caller remains, but the function still references the rock batch path (WR.mesh, rock_tumble), so a later reader could take it for a live path. Remove it.

8. SUGGESTION: the kit-gap fallback repeats one piece in every slot (blind leg).
A kit with a single intact piece draws that one model in all six slots, which is the playtest's "constantly repeating models" complaint in miniature. OBSERVED. The audit test blesses it (indices stay aligned with WRECK_NAMES) and each missing piece warns, so it is acceptable as a fallback; keep it, but do not let a damaged kit ship silently past the warning.

## Dropped at chair (checked against the pin files)
- DeepSeek's blocker that station_spots calls BV.hole_core with a Callable: false at the pin. a4_props.gd is 792 lines, contains no such call; station_spots (line 113) counts spots via its own hole_core_cells. Dropped.
- DeepSeek's blocker that A4P.station takes 4 arguments against an 8-argument call: false at the pin. a4_props.gd:329 station() has 8 parameters, matching the call. Dropped.
- DeepSeek's solid_at concern (children of a Node3D not handled): false at the pin. blocker_visuals.gd:274 recurses into Node3D children. Dropped.
- Qwen's possible blocker (outpost draw vs the test's station_T2 tag): not a blocker. a4_props.gd:343 sets the station_T2 meta on the instantiated node regardless of scene path, and :345 sets station_outpost. The test's demand is satisfied by design. Dropped.
- Qwen's telemetry finding (counter n never incremented): false at the pin. world_living.gd increments n += xs.size() in the shard-instance loop before the note that reports it. Dropped.

## Verified holds
- One source, verified: the living field (_debris via _shard_meshes, now an alias for wreck_pieces), debris_scatter, the station and hulk fallbacks, and the board's _wreck_bits all draw from LIVING.wreck_pieces() (world_living.gd:1904). The only remaining rock-library use is the last-resort fallback in _load_wreck_kit, reached only when a kit has no intact piece at all.
- The core math is sound: the centre is the deepest hex by BFS depth from the rim, every hex within depth minus 1 of it is inside the hole by the triangle inequality, the piece is fitted inside core_inner_radius (an underestimate of the true inradius), fit_inside scales uniformly and re-centres, and the test verifies every mesh corner inside the hole at 128 placements.
- No double-draw: a terrain hulk, rock or debris roll inside a hole draws nothing there (board.gd:1043), and the station cluster walk skips hole hexes, so the hole shows exactly its one piece. The prefetch matches the draw (hole_hulk_code uses the same seeded stream and faction list as one_piece).
- R492 fallback work is real: the station dock is authored wreck pieces now, not two code cylinders, and a kit gap stands in authored pieces, never a code-drawn box; the plain box survives only as the last guard when kit and rock library are both gone.
- hole_core_cells and station_spots parity is tested (19 hex disk fetches T2; lopsided 19 hex hole with a 7 hex core fetches the outpost only).

Not checked:
- The new head c1f5312d (finding 1): only the pin was read.
- No render or run was made for this review; the new checks were read, not executed, so their pass counts are the PR's claim.
- The plain debris path (world.gd, the non-living backdrop) still draws rocks; that is outside this issue's scope (living field, holes, kill hulks), noted so the "no rocks" reading is not over-claimed.
- Grok's and Hydrogen's board.gd citations were loose (no line numbers, condensed paste); the chair relied on the blind leg's pin-file citations where they overlap.
