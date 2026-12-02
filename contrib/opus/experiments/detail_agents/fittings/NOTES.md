# Fittings detail agent (issue 2437, R486): the radiator spires

Base: 2d2ba747 (main 8b036779 plus the guns, engines and windows agents' kit changes). Only `radiator` in
tools/blender/kits/voidsworn/parts.py changed (plus one module switch above it, `_SPIRE_TOP_UNDER_CAP`), and a `fittings()`
view set in the shared drender.py. `craft_spire` is unchanged (see below).

## What changed, piece by piece

- **Column (core and posts).** The core and both posts were lofted through nine rings although they are straight between
  kinks; they now loft only through the rings where the outline bends (two rings, four on the stepped profile). Same
  outline, far fewer triangles, which pays for the detail below. The posts went from plain boxes to an eight-sided
  chamfered forged section (crisp lit edges at the close view).
- **Forged straps.** Two iron bands clamp each post at a third and two thirds of its height; the rivet lines skip the band
  heights.
- **Fins.** Thinner, and each tapers to a crisp outer edge, chamfered top and bottom. The ember slats between them read as
  dark-edged gaps. Same count, pitch, reach and footprint from above.
- **Tie rods.** Two iron rods each side run down through the fin tips fore and aft, as a real heat sink stack is tied (the
  stepped profile gets a pair per tier). Ends sit inside the end fins, so they need no end caps.
- **Root socket.** A chamfered cheek plate on each face grips the column's foot between the posts, with three bolts. Each
  gusset now stands on a forged foot pad on the root block, bolted down on both sides.
- **Forged cap.** It used to be one plain wedge, and the core and the fore post stood up through it on the swept (blade and
  raked) caps: an ember wedge and an iron stub poked out of the cap. The cap is now built in three courses inside the old
  cap's outline: a riveted skirt, a recessed waist with an ember heat vent and two louvre bars on each face, a thin iron
  crown band, and on top an ember grille between two forged end blocks. The grille's sloped sides follow the old cap's own
  slope. On the swept caps (blade, raked) the whole sloped top is lit end to end; the flat caps (stepped, twin) keep one
  cross bar over the middle. The column now ends inside the cap.
- **Crown grille: why.** Before, the cap tops glowed only because the core poked through the cap. That glow was the
  brightest ember signal on the spire line at the battle camera. My first pass removed it, and the camera 26 crop showed
  the spires going dull. The crown grille puts the glow back on purpose (see `voidsworn_S10_fittings_cam26_spires_pair.jpg`).
- **Crown revision (lead review, R360 brighter ember).** The first crown grille read smaller and dimmer than before at
  camera 26, so the grille was widened to the old cap's slope and the middle bar dropped on the swept caps. Lit ember pixels
  in the camera 26 spire crop: before 155, now 191, and brighter in total.
- **craft_spire: unchanged.** It is 0.035 units tall on SF3, well below a pixel at any game camera, so detail added there
  would be triangles nobody sees. SF3 builds clean.

## The one outline change (accepted by the lead: keep `_SPIRE_TOP_UNDER_CAP = True`)

- **From above: unchanged, exactly.** Checked with a silhouette raster of every radiator triangle on S10: 0 pixels added
  or removed.
- **Spire boxes: unchanged.** All five S10 spires have identical bounding boxes to the millimetre.
- **From the side: one difference.** On the blade and raked profiles (S10's R1, R2, R4 and R5), the old side outline was
  flat-topped because the core and fore post stood up to full height through the swept cap. With the column ending inside
  the cap, the side outline now follows the cap's designed sweep: 29,404 of 754,727 side-view pixels (3.9 percent) are
  gone, all in the fore-top corner above the swept caps.
- **No sizes moved.** No height, width, count or position changed.
- **To undo it,** set `_SPIRE_TOP_UNDER_CAP = False` in parts.py. The cap detail stays, but the ember wedge and stub come
  back through it.
- **My pick: keep it True.** The sweep is what profile 0 "blade (the cap swept back)" and profile 3 were drawn to be (R232:
  neighbours never match). The poke-through read as a modelling error at the close view.

## Triangles (radiator, outside)

| sheet | before (2d2ba747) | after | change |
|---|---|---|---|
| voidsworn_S10 | 3900 | 5072 | +30.1% |
| voidsworn_S11 | 2612 | 3656 | +40.0% |
| voidsworn_S8 | 4896 | 6508 | +32.9% |
| voidsworn_S9 | 1756 | 2408 | +37.1% |
| voidsworn_S9O | no before build in merged3 | 3696 | |
| voidsworn_SF3 | 276 | 276 | 0 (craft_spire unchanged) |
| voidsworn_SB4 | no spires | | |

S10 is within the +35 percent ceiling. S11 and S9 are a little over. Their spires are short and narrow (S11's L is half of
S10's), so the fixed cap, root and strap detail is a larger share of a smaller spire. Further trims if the Board wants them:
drop the waist louvre bars (24 triangles a cap) or one strap per post.

## Rounds

- **Builds:** 4 S10 builds while iterating, then 2 final builds of all seven sheets (the second after the crown
  end-block fix that restored the exact boxes), then one more S10 round and a third rebuild of all seven for the crown
  revision.
- **Renders:** 4 rounds of the fittings views at samples=12 and 2 game-view rounds, then the finals at samples=16, and the
  crown revision's S10 (fittings and game) and S11 (fittings) finals at samples=16.

## Final check (all seven sheets, final parts.py)

Fit check all zeros and weapon match PASS on voidsworn_S10, S11, S8, S9, S9O, SF3 and SB4.

## Pictures

- **Close views (S10 and S11):** `<code>_fittings_<view>.jpg` and `<code>_fittings_<view>_pair.jpg` (before left, after
  right). Views: spires_row, spire_close, root_close, cap_close, top34.
- **Battle camera (S10):** `voidsworn_S10_game_cam170.jpg`, `voidsworn_S10_game_cam26.jpg` and their pairs, plus
  `voidsworn_S10_fittings_cam26_spires_pair.jpg` (the spire line cropped 2.25x from the camera 26 frame).
- **At camera 170** the spires are a few pixels, and the crown glow shows as before. At camera 26 they read as ember-slatted
  towers with lit crowns.

## Still weak, and for the combined pass

- **Root socket.** The cheek plates and gusset pads sit low under the lowest fin, so they show only from a low angle (the
  root_close view is low for that reason). At the battle camera the root is iron mass, as before.
- **S11 cap close.** The view frames S11's small spire very tight; S10's view is the one to judge the cap by.
- **The fittings views in drender.py** (new): the spire line from port above, the middle spire close, its root from low
  port, its cap, and a top three-quarter of the whole ship.
- **The crown grille is lit ember on top of each spire.** If the combined pass adds the game light or the paint stack and
  the crowns read as a whole lit tower top (R331 says ember in the slats, never as a whole lit tower), narrow `cy` in
  radiator's crown course.
