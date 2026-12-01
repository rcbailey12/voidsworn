# Detail agent tools (issue 2437, R486)

Cloud Blender only (pip bpy 4.5.4 in a venv: `python3.11 -m venv V && V/bin/pip install bpy==4.5.4 pillow`).

- `dbuild.py <code> <outdir>`: builds one sheet ship (fit check and weapon match included, no sheet renders) to
  `<outdir>/<code>.blend`, `<code>_model.json` and `<code>_tris.json` (triangles by part kind and inside material). It exits 1
  and saves no blend when any fit count is nonzero or missing or the weapon match fails (`fitgate.py`; proof:
  `python3 fitgate_selftest.py`). On a sheet with a torp launcher it also runs the torpedo sweep (`torpsweep.py`, Codex on
  PR 2446): the round the game draws (`godot/fx/munition_bodies/<faction>_torp.glb`) at battle scale, at pulse 1.0, the plain
  maximum 1.12 and the accent the pinned game draws (1.6 until the game declares `const TORP_PULSE_CAP`, issue 2465, PR 2489,
  R504; then that cap), slid out of every launch point along the game's launch direction; any touch of the launcher or
  the hull is counted in `fit_counts` as `TORP_SWEEP` and fails the gate. Proof: `V/bin/python torpsweep_selftest.py` (a
  planted round 4 bore fails, the sheet's bore passes capped and fails at 1.6). Until the cap lands, dbuild of S11 fails
  TORP_SWEEP on purpose: the Harrow is not rebaked before it.
- `torpclear.py <voidsworn_S11.blend>`: the same sweep for the Harrow, printed piece by piece (rim, sleeve, loading rings, bore
  floor, seated nose, casemate, hull) with the closest approach of each, plus the worst case of a slide tipped 20 degrees up.
- `drender.py <blend> <outdir> <family> "<revision>" [samples=N]`: the fixed views for one detail family
  (guns, engines, windows, seams, insides, wrecks) or `game` (camera 170 true pixels and 2x, camera 26) or `all`.
  Every picture is 1280 x 720 with the code, view, revision and stage on it.
- `pair.py <before.jpg> <after.jpg> <out.jpg>`: one before and after picture, 1280 wide, no taller than 720.

The stage on every picture is "cloud direction check, blockout materials": the sheet's flat materials, not the paint stack,
not the game light, not in the game.
