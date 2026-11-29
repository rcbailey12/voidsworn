## Summary for Ryan

Keep the one-ship trial and the repaint order. Before the fleet rollout, prove that a wound crossing a seam stays open on the wreck, and make sure a reactor flash cannot turn a cold hulk or an acid melt into a different death.

Astra | #2331, run 2 | PR #2328 plan delta `9af52847..839a4a81` against `main` at `2856227f`. Line numbers below are in `contrib/opus/plans/ship_exteriors_plan.md` at `839a4a81` unless named otherwise.

### Section 12.2 landing check

Rows 33 to 35, 39, 41, 44, 46 and 47 land as stated. Row 48 is a handoff, not a fix. Keep #2338's volley and standalone playback checks and the positive hull damage rule in that brief.

- **37 and 40, partly.** The weapon source, fallback and tie-break are named. At 412-420, specify how playback pairs the fatal record with the exact hull strike, not the last rendered hit. At 134-135, keep the READ lift until the ledger shows no unmarked consumer, including craft and fallback materials. Row 26 covers #2337's hero flash, not #2338's use of the same budget.
- **38, partly.** At 384-386, legal combinations and ownership are there, but say that segments on a closed joint stay one body with no exposed face or duplicate collision.
- **42 and 43, partly.** At 89-90, glTF bytes catch a renamed JPG, not a lossy source re-encoded as PNG. Verify the Stage 5 source too. The paired and separate native-4K receipts are there at 196-204, but the count at 209 still says "1 scene gate run".
- **45, partly.** Both paths are named at 221-224. Specify authored-payload reuse for supported painted chunks and prove one hex with and without the painted slot.

### Section 9 choices

Accept view-only fatal attribution, with the exact-strike match above and a cause-only fallback. Accept the straight two-joint Vigil as the first proof. Make the bite and asymmetric or organic follow-up a gate before fleet rollout, not optional coverage after it.

### New in sections 11 and 12

| Status | Line and exact quote | Smallest change |
| --- | --- | --- |
| INFERRED | 379, "a vertex attribute plus index ranges" | Wounds V2 rebuilds indices (`godot/fx/fx_breach.gd:1273`, `na[Mesh.ARRAY_INDEX] = nidx`). Specify how discrete segment IDs survive the rebuild, including new wound-edge triangles. Use rebuilt labels, not the original ranges, on wounded meshes. |
| OBSERVED | 432, "any cause" and "every authored line" | Make reactor cook-off a visual overlay on legal openings only. Preserve the dark and R398 melt rows and the three-piece cap in R469. At 447-448 and 496, share one schedule so the same room cannot fire twice. |
| INFERRED | 480-481, "useful to 2337 and 2338 now" | This reads like a dependency on post-playtest work. Keep #2337 and #2338 on today's effects under R466 and the Wave 0 picker after the playtest. |
| OBSERVED | 537, "Board is fixing it" and 544, "no FINDINGS row" | Mark the registry work done on main (`contrib/opus/FINDINGS.md:495-498`, R467/R469/R470). Leave only the drift wording follow-up open. |

Not checked: later plan revisions, #2338's implementation, installed assets, captures, or runtime behavior.
