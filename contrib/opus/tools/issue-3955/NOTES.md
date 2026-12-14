# Issue 3955: Meridian sheet-only fixes (H9E prow and ion trench, H10/O2 bow-cheek windows)

## H9E Spineguard (H9_23): one hull round one ion cannon

Cause on main: the hull loft stopped at `CANYON_FWD = 6.20` (its KEYS narrowed to 0.99 half-beam at 6.63, too thin for the
canyon section), and a separate octagonal `H9E_bow_block` (6.05 to the bow face, 1.10 half-beam, top at `RIDGE + 0.05`) was
bolted on, its aft face a blank wall closing the canyon. Ryan: "a blue block at the front and then you have the canyon behind
it".

Fix (`hegemony_H9E.py` only):

- KEYS' prow stations widen (1.42 at 6.29, 1.32 at 6.63, 1.22 at the bow face), and the canyon loft runs to `BOW_FACE` at
  the one `RIDGE` datum: the ridges, flanks and belly reach the blunt bow face (IM5's bowframe, `hegemony_IM5.py` 310 to 363).
- `notch(x)`: between `FUNNEL_AFT` 5.95 and `BORE_ROOT` 6.30 the canyon's stepped walls close in to the trench's straight
  walls at `TRENCH['w'] / 2`, where the kit liners sit (`spinal()`: liners from `hw - 0.05` to `hw + 0.01`). Floor stays 0.40.
- The same `ion_trench(K, (BORE_ROOT, 0, 0.72), BOW_FACE - BORE_ROOT, 1.30, 0.70, coils=4, r=0.29, open_roof=True)` call:
  I1 slot F, ion, spinal, fixed, lens origin, lane all as before. A lintel (top flush with `RIDGE`) bridges the mouth at the
  face, so the bow trim frames it as on H8 and H10.
- The trench's back is open to the canyon: the emitter seats on a feed manifold (`MANIFOLD` 6.00 to 6.29). CB1 moves to 5.42;
  its bus bars run on from its fore terminal into the manifold; PT0 trunks dive in at the manifold's aft face.
- Prow dressing: deck, flank and chine rails run to the face; seamed flush cheek plates on the face; a `bow` slit gallery on
  each prow flank; the forward blue line runs to 6.95.

## H10 Dominion (H10_23) and O2 Convoy (O2_37): flush bow-cheek windows

Cause on main: `W1..W3` (and H10's `dress_window_cluster` surrounds) faced `(0, side, 0)` at `h[5][0] + 0.035` (H10) and
`+ 0.05` (O2) on a flank band that tapers in plan (H10 about 0.2, O2 about 0.29 per unit), so each box turned its fore corner
out of the hull: a sawtooth from above. The slit's frame runs from -0.02 to +0.06 on its normal, so at +0.035 it also floated.

Fix: IM5's `surf()` added to both sheets (in H10 after `ion_trench`, so that function keeps its lines 194 to 286 byte for
byte), and each window seated at `p + nrm * 0.01` with the band's tapered normal, at the same height under the band's top.
H10's surrounds follow their window (`bow_window()`), same frame_proud and sink.

Audit: H8's W1..W4 sit on the constant-beam block (1.6 half-beam from 3.7 aft), so +Y is the true normal there; H7 has no
slits; IM5 already uses `surf()`. No change to H7, H8 or IM5.

## Proof

- `3955_<ship>_<view>_before_after.jpg`: native 720 x 720 CPU Cycles renders (`shots.py`, the sheets' blockout materials),
  main 253e4d7b4 left, branch right, composed by `compose.py`. H9E: bow34, topclose, bowon, canyon, q34. H10 and O2:
  cheek, cheektop (looking down the flank, where the sawtooth showed), q34.
- Weapon match PASS and fit check all zero on main and branch for all three (`build_blend.py`).
- `ion_trench()`: `sed -n 194,286p hegemony_H10.py | md5sum` = 0e8c18987c8d3c3d7067c9ae23468fa2 on main and branch.
- `geo_hash.py`: H8 and IM5 built from main and from the branch give the same geometry hash (H8 518 meshes f3862424...,
  IM5 1037 meshes 8dbe72a4...). `stale_bakes.py` lists them only through the file-level `from ships.hegemony_H10 import
  ion_trench`.
- `git diff origin/main -- tools/blender/kits/` is empty.
- Preflight (`preflight.sh SHIP 4096 OUT REPO`, Blender 4.5.14, Cycles CPU, 4 samples) at 5439de2e, 0 uncommitted tool
  files. Each ship: build, sheet_contract, audit (0 problems), audit_selftest, bake_sheet 4096, detail_check, export7,
  check_export, check_export_selftest all exit 0.

| ship | skin mods | bake s | normal relief (floor 1.00) | albedo contrast (floor 0.130) | roughness spread (floor 0.140) | texels |
|---|---|---|---|---|---|---|
| hegemony_H9E (H9_23) | 2 | 1137 | 1.38 deg | 0.218 | 0.158 | 515793 |
| hegemony_H10 (H10_23) | 1 | 944 | 1.21 deg | 0.209 | 0.157 | 429331 |
| hegemony_O2 (O2_37) | 1 | 1260 | 1.96 deg | 0.141 | 0.180 | 763213 |

  The three ran in parallel inside one 90 minute background window, which stopped H10 during its last step; H10's
  check_export_selftest was rerun alone on the same export folder: 52 cases ok, 0 bad, `PASS the export check fails when it
  should` (H9E 52 ok, O2 45 ok, same line). The self-test takes 26 to 41 minutes a ship on this PC's CPU.
