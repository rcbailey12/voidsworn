RULEBOOK 6.9a check: Static Blender paint-proof ship renders only (no battle VFX, explosions, or space effect layers in scope). RULEBOOK 6.9a does not apply to static hull bakes.

# Neon Look Review: Issue 3830 Eclipse Fixes (r1)

Commit reviewed: 6a8f8cba14f7269566a6509add58426e96a35c6f (PR #3838, branch `claude/project-thread-dlyjdg`; geometry sheets stamped `7d93325f`, `E14_guard` blink panels stamped `79b18d496c61 + working ecb2ca32`)

Evidence: Native-size inspection of all 8 review sheets in `contrib/opus/reviews/issue3830/` at `6a8f8cba` (`E11_3830.jpg`, `E13_3830.jpg`, `E13_sentinel_3830.jpg`, `E14_3830.jpg`, `E14_guard_3830.jpg`, `E15_3830.jpg`, `E15_top_vs_concept_3830.jpg`, `blink_3830.jpg`), checked against approved concepts (`docs/shots/issue-1423-codex/E15-E_full.png`, `contrib/muse/design/concept_round8c_2026_11/deathless_E11_beauty.jpg`, `contrib/muse/design/class_family_deathless_2026_11/deathless_E13_mote.jpg`, `contrib/muse/design/class_family_deathless_2026_11/deathless_E14_flare.jpg`, `contrib/codex/design/concept_round5_2026_11/voidsworn_S8_beauty.jpg`) and `docs/RYANS_BAR.md`. No standalone S8 contact sheet exists in `contrib/opus/reviews/issue3830/` or in PR #3838 / issue #3830 (S8 appears only in `blink_3830.jpg`).

Verdict: FIX FIRST (head `6a8f8cba`)

## Summary of required fixes

1. **`deathless_E15` (`E15`):** Cowl centering, fore-aft cant, aft root web, and nose-cone / belly cut-in relief all PASS, but the new `Fore root web P/S` tips poke straight through the underside skin of the lower guard hoop (visible as a dark triangular beak below the hoop edge in `side_s` and mirrored port/starboard bumps on the hoop belly in `below`). Pull the fore root web endpoints deeper inside the band so zero geometry pokes through the outer hoop face.
2. **`deathless_E11` (`D22_23`):** Seating is solid with zero floating or gaps (stalks are gone), but both new teardrop barbettes (`E11_barb1`, `E11_barb2`) are completely smooth, featureless clay cones (`use_smooth = True`, zero panel lines) sitting directly on a crisply ribbed, plated dorsal deck. Add real cut-in Eclipse panel/seam relief matching the hull and concept (`deathless_E11_beauty.jpg`).
3. **`deathless_E14`, `deathless_E14_guard`, and `voidsworn_S8` framing / `blink_3830.jpg`:** Contact framing for `E14` and `E14_guard` and model-side concept cameras for `E14_guard` and `S8` PASS, but `E14_guard`'s `bow_blink` frame 1 concept cutout is still broken (only 4 upper-left wheel petals plus a cyan sky smear; ~80% of the ship including the bow, spine, stern halo, and 6 wheel petals is blacked out), base `E14` (`D20_23`) has no concept-camera row in `blink_3830.jpg`, `E14_guard` blink panels carry a dirty working-tree stamp (`79b18d496c61 + working ecb2ca32`) instead of `7d93325f`, and S8 contact views are not shown.

---

## Item 1: `deathless_E15` (Gatehouse)

| Sheet | What to check | Value read | Verdict |
|---|---|---|---|
| `E15_top_vs_concept_3830.jpg` (`2100x2207`) | Cowl centred on spine in top view vs `E15-E_full.png` | 24 deg roll removed; AFTER guard hoop midpoint is `1854.5 px` vs bow `1856.5 px` and stern `1856.0 px` (`-2.0 px` on a `503 px` span, < 0.4%). Both hoop barbettes mirror symmetrically port and starboard matching the concept top view. | PASS |
| `E15_3830.jpg` (`2892x4548`, `side_s` AFTER) | Fore-aft cant kept while centred | Fore-aft cant is preserved (rises aft over dorsal spine, sweeps forward and down under the belly). | PASS |
| `E15_3830.jpg` (`below` + close crop AFTER) | Twin nose cones and central belly have real cut-in detail (R549) | Smooth bare matte clay from BEFORE is gone; twin forward cones carry three transverse armor breaks, recessed rectangular covers, and alternating keel cap ledges; central belly carries four cut-in rectangular panels and etched longitudinal grooves. | PASS |
| `E15_3830.jpg` (`side_s`, `below`, `hero_s` + close crops AFTER) | Ribbon and stern ring grown into hull as one model with no poke-through (R558) | Aft dorsal root web cleanly replaces the old peg strut, and stern collar height dropped to hug the drive pods in `side_s` (lateral rim still overhangs the slimmer drive pods slightly in `below`). However, `Fore root web P/S` tips poke straight through the outer underside skin of the lower guard hoop: a dark triangular beak juts below the hoop silhouette in `side_s` close AFTER, and mirrored port/starboard bumps stick out of the curved underside hoop face in `below` close AFTER. | FAIL |

Failure crop (`<= 720 px` tall): [e15_root_poke_through.png](look_3830_eclipse_r1/e15_root_poke_through.png) (`1528x468`)

## Item 2: `deathless_E11` (`D22_23`)

| Sheet | What to check | Value read | Verdict |
|---|---|---|---|
| `E11_3830.jpg` (`2892x1912`, `side_s`, `hero_s` + close crop AFTER) | Barbettes seated on the hull, no floating or gaps | Both dorsal twin turrets (`T1`, `T2`) sit cleanly on wide flared teardrop barbettes (`E11_barb1`, `E11_barb2`) buried into the dorsal deck and tier 1, with satin lip collars directly beneath the turret feet. Zero floating and zero gaps; narrow stalks from BEFORE are gone. | PASS |
| `E11_3830.jpg` (`side_s` close crop + `hero_s` AFTER vs `deathless_E11_beauty.jpg`) | Barbette surface finish and cut-in detail match hull and concept (R549, R558, R509) | Both new teardrop barbettes are completely smooth, featureless Gouraud-shaded cones with broad clay-like specular gradients and zero cut-in panel seams or relief (plus faceted collar rings), clashing sharply with the crisply ribbed, finely plated dorsal hull directly underneath them and the paneled turret bases in `deathless_E11_beauty.jpg`. | FAIL |

Failure crop (`<= 720 px` tall): [e11_smooth_clay_barbettes.png](look_3830_eclipse_r1/e11_smooth_clay_barbettes.png) (`1568x402`)

## Item 3: `deathless_E13` (`D9_23`) and `deathless_E13_sentinel` (`d_scythe_s`)

| Sheet | What to check | Value read | Verdict |
|---|---|---|---|
| `E13_3830.jpg` (`2892x1288`, `below` + close crop AFTER) | Wing undersides read finished and match Eclipse / `deathless_E13_mote.jpg` | Repeating brick/cross-hatch tile from BEFORE is completely replaced by crisp longitudinal machined band courses and bevelled channel seams along all four swept blades, matching Eclipse R540 machined finish and the layered blade language of `deathless_E13_mote.jpg`. | PASS |
| `E13_sentinel_3830.jpg` (`2892x1238`, `below` + close crop AFTER) | Sentinel variant undersides match base fix with ventral turret intact | Identical longitudinal machined band courses across all four swept blade undersides; ventral stern turret remains seated and intact with no regressions. | PASS |

## Item 4: `deathless_E14` (`D20_23`), `deathless_E14_guard` (`d_jackal_h`), and `voidsworn_S8` (`V1b_r_23`)

| Sheet | What to check | Value read | Verdict |
|---|---|---|---|
| `E14_3830.jpg` (`2892x2262`, `top`, `side_s`, `below` AFTER) | Whole-ship contact framing fits forward wheel with margin | BEFORE clipped at `0 px` in all three views. AFTER frames the entire forward wheel with margin: `top` `13 px` top / `23 px` wheel bottom; `side_s` `12 px` top / `34 px` bottom; `below` `13 px` top / `13 px` bottom. | PASS |
| `E14_guard_3830.jpg` (`2892x1508`, `top`, `side_s` AFTER) | Whole-ship contact framing fits forward wheel with margin | BEFORE clipped at `0 px`. AFTER fits the whole wheel: `top` `13 px` top / `23 px` wheel bottom; `side_s` `13 px` top / `34 px` bottom. (`below` is not included on `E14_guard_3830.jpg`, though it shares the base hull and `render.py` framing proven on `E14_3830.jpg`.) | PASS |
| `blink_3830.jpg` (`2928x1508`, Row 1: `E14_guard`) | Concept camera matches `deathless_E14_flare.jpg` framing and `bow_blink` works cleanly | Panel 3 (model at sheet camera) fixes the BEFORE front-half clipping and frames the full `E14_guard` model inside 1024x1024 at the concept's 3/4 bow-front perspective. However, Panel 1 (`bow_blink` frame 1 concept) still uses the broken stage-3 cutout: only 4 upper-left wheel petals plus a cyan nebula sky corner appear while ~80% of the ship (bow nozzle, fuselage spine, lower/right 6 wheel petals, stern halo) is blacked out. Panel 4 overlay cannot verify bow/spine/stern alignment and smears cyan sky onto the model. Base `E14` (`D20_23`) is not separately pictured. | FAIL |
| `blink_3830.jpg` (`2928x1508`, Row 2: `S8`) | Concept camera matches `voidsworn_S8_beauty.jpg` framing | Panel 2 frames the full S8 model cleanly inside 1024x1024 at the concept's aft-3/4 angle, and Panel 3 overlay lines up engine bells, hull axis, dorsal gun bank, and bow closely (the concept's thin bow prongs run slightly past the existing blunter model prow). Note: no BEFORE S8 blink panel is included. | PASS |
| S8 contact sheet | Unchanged S8 contact views (`top`, `side_s`, `below`) | S8 contact sheet is not shown (no S8 sheet in `contrib/opus/reviews/issue3830/` or linked in PR #3838 or issue #3830; only asserted in text). | FAIL (not shown) |

Failure crop (`<= 720 px` tall): [e14_guard_blink_frame1_broken.png](look_3830_eclipse_r1/e14_guard_blink_frame1_broken.png) (`1368x697`)

## Extra check: `blink_3830.jpg` for unintended changes

| Sheet | What to check | Value read | Verdict |
|---|---|---|---|
| `blink_3830.jpg` (Rows 1 and 2) | Any geometry, material, or sheet change that should not be there | No unintended model or paint changes appear on `E14_guard` or `S8`. However, two unwanted sheet/pipeline defects are present: (1) `E14_guard` frame 1 still carries the broken 4-petal + cyan sky cutout that hides ~80% of the concept and leaks into Panel 4's overlay, and (2) `E14_guard` Panels 3 and 4 carry a dirty working-tree stamp (`79b18d496c61 + working ecb2ca32`) instead of the committed `7d93325f` named in the row caption. (`S8` frame 1 retains a minor top-left grey sky corner that does not obscure the ship.) | FAIL |

---

## Ryan's bar

### All visuals

- 1. FAIL: E11's two new dorsal barbettes read as smooth untextured clay cones next to a crisply plated hull (`e11_smooth_clay_barbettes.png`), and E15's new fore root webs poke through the underside of the lower guard hoop (`e15_root_poke_through.png`), breaking realistic cinematic fidelity (R523).
- 4. PASS: No hollow cavities or empty husks appear on E15, E11, E13, E13_sentinel, E14, E14_guard, or S8 in the rendered views (R209).
- 5. PASS: Static rest-pose Blender paint-proof renders only; no hits or explosions are in scope of this ship-fix job (R186).
- 7. FAIL: E15's new fore root webs poke straight through the underside skin of the guard hoop (`e15_root_poke_through.png`), and E11's smooth featureless teardrop barbettes break one-model surface cohesion against the finely ribbed deck beneath them (`e11_smooth_clay_barbettes.png`) (R558).
- 12. PASS: Relative silhouettes and proportions hold across E15, E11, E13, E13_sentinel, E14, E14_guard, and S8, and E14 / E14_guard now fit inside their contact views without clipping; in-hex scale waits on the Godot bench (R247).
- 14. FAIL: Native-size close crops immediately expose E15's fore root web poke-through (`e15_root_poke_through.png`) and E11's smooth featureless clay barbettes (`e11_smooth_clay_barbettes.png`), while `E14_guard` `bow_blink` frame 1 drops ~80% of the concept ship including the bow (`e14_guard_blink_frame1_broken.png`) (R509).

### Ships

- 8. FAIL: E15's nose cones / belly and E13 / E13_sentinel's wing undersides now have real cut-in relief, but E11's two new dorsal barbettes (`E11_barb1`, `E11_barb2`) lost all panel seams and read as smooth featureless clay cones (`e11_smooth_clay_barbettes.png`) (R549).
- 9. PASS: Eclipse ships (E15, E11, E13, E13_sentinel, E14, E14_guard) keep distinct dark-violet machined silhouettes and parts separate from Sunward S8 in `blink_3830.jpg` (R151).
- 10. PASS: All reviewed hulls read as space warships with no naval water-ship cues (R185).
- 11. PASS: Visible turret and weapon placements stay seated and intact across E15 (mirrored hoop barbettes), E11 (seated dorsal twin turrets), E13_sentinel (ventral stern turret), E14 / E14_guard, and S8; firing alignment stays with the Godot bench (R241).

### Effects

- n/a

### Sound and screens

- n/a
