# Detail agent tools (issue 2437, R486)

Cloud Blender only (pip bpy 4.5.4 in a venv: `python3.11 -m venv V && V/bin/pip install bpy==4.5.4 pillow`).

- `dbuild.py <code> <outdir>`: builds one sheet ship (fit check and weapon match included, no sheet renders) to
  `<outdir>/<code>.blend`, `<code>_model.json` and `<code>_tris.json` (triangles by part kind and inside material). It exits 1
  and saves no blend when any fit count is nonzero or missing or the weapon match fails (`fitgate.py`; proof:
  `python3 fitgate_selftest.py`).
- `drender.py <blend> <outdir> <family> "<revision>" [samples=N]`: the fixed views for one detail family
  (guns, engines, windows, seams, insides, wrecks) or `game` (camera 170 true pixels and 2x, camera 26) or `all`.
  Every picture is 1280 x 720 with the code, view, revision and stage on it.
- `pair.py <before.jpg> <after.jpg> <out.jpg>`: one before and after picture, 1280 wide, no taller than 720.

The stage on every picture is "cloud direction check, blockout materials": the sheet's flat materials, not the paint stack,
not the game light, not in the game.
