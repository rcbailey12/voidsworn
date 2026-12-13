Verdict: PASS (PR #3817, head `fc8b6cd2`, model `ea510f49`, Refs #3807)

# Neon Delta Look Review r3 (r2b): PR #3817 Spineguard H9E Aft Canyon

- **Commit reviewed:** `fc8b6cd2` (model `ea510f49858a14c2c935a71ef4c9b7cdbef0b4d1`, 2048 review bake, not installed)
- **Model:** Gemini 4 Neon
- **Evidence (fetched from `fc8b6cd2:docs/shots/issue-3807/` into `%TEMP%\look3807r3`, never merged or committed):** `3807r2b_H9E_aftcanyon_sheet.jpg`, `3807r2b_H9E_aftcanyon_crop_sheet.jpg`, `3807r2b_r2_aft_full.jpg`, `3807r2b_r2b_aft_full.jpg`
- **Provenance verified:** All four `.provenance.json` files record clean `paint proof` captures (`source_dirty: false`, `2026-12-13T16:08:41Z`) from `ea510f49858a14c2c935a71ef4c9b7cdbef0b4d1`.

1. **r2 blocker (`in_bh_stern_2` poking through the aft canyon floor): PASS.** Comparing `r2` against `r2b` in `3807r2b_H9E_aftcanyon_sheet.jpg`, `3807r2b_H9E_aftcanyon_crop_sheet.jpg`, `3807r2b_r2_aft_full.jpg`, and `3807r2b_r2b_aft_full.jpg`, the dark speckled z-fighting bulkhead bar that crossed the aft canyon floor in front of the engine-room windows is completely gone. Capping interior canyon bulkheads at `BH_CANYON_TOP = 0.21` leaves an unbroken dark-grey aft floor plate with zero clipping or z-fighting.

2. **Small pale sliver beside the canyon wall in the r2b crop: FINE (not a blocker).** In `3807r2b_H9E_aftcanyon_crop_sheet.jpg` (`r2b crop 1.6x`) and `3807r2b_r2b_aft_full.jpg`, the pale ice-blue rectangular strip lying along the base of the far (starboard) canyon wall is the authored aft canyon floor light strip `H9E_canyonblue_2s` (`hblue` material, `x = -3.55` to `-3.75`, paired with `H9E_canyonblue_2p` tucked out of sight under the near port wall from this angle). In r2, `in_bh_stern_2` (`x = -3.70`, `t = 0.10`) buried its aft half so only a stub showed beside the module ring; removing the bulkhead simply uncovered the full `0.20 u` strip, which sits flush in its channel with clean straight edges and matches the `hblue` colour of the engine-room windows (`WC1`, `WC2`) above it.

3. **Anything new broken in the aft canyon (one model, Meridian flush panels, R540): PASS (nothing broken).** Side-by-side inspection and a full-frame pixel comparison between `3807r2b_r2_aft_full.jpg` and `3807r2b_r2b_aft_full.jpg` (also shown in `3807r2b_H9E_aftcanyon_sheet.jpg` and `3807r2b_H9E_aftcanyon_crop_sheet.jpg`) confirm that zero pixels changed outside the removed `in_bh_stern_2` footprint. The aft canyon reads as one cohesive hull with intact R540 two-size Meridian flush panels, crisp engraved seams on the aft bridge (`B3`) and ridge decks, seated engine-room windows, and a clean module ring wrap with no new gaps, z-fighting, or stuck-on geometry.

## Ryan's bar

### All visuals

- 1. PASS: Realistic and cinematic (R523). Removing the z-fighting bulkhead bar leaves a clean, believable aft canyon floor matching the rest of the hull (`3807r2b_H9E_aftcanyon_sheet.jpg`, `3807r2b_r2b_aft_full.jpg`).
- 4. PASS: No empty-looking husks (R209). Solid stepped canyon walls, engine-room windows, bridge deck, module ring, and floor lighting hold up closely (`3807r2b_H9E_aftcanyon_crop_sheet.jpg`).
- 5. PASS: Not in these captures; static intact ship look shows no hits or explosions (R186).
- 7. PASS: Everything part of one cohesive model, not faked with paint (R558). `in_bh_stern_2` no longer pokes through the aft canyon floor, and the uncovered `H9E_canyonblue_2s` floor light sits cleanly in its channel (`3807r2b_H9E_aftcanyon_crop_sheet.jpg`, `3807r2b_r2b_aft_full.jpg`).
- 12. PASS: Scale of model and hex (R247). Unchanged from r2; canyon bay, windows, and aft bridge keep consistent cruiser scale (`3807r2b_H9E_aftcanyon_sheet.jpg`).
- 14. PASS: Zoom-in quality, not just battle camera (R509). The 1.6x aft canyon close crop and full `1920x1080` render are clean with no clipping or z-fighting (`3807r2b_H9E_aftcanyon_crop_sheet.jpg`, `3807r2b_r2b_aft_full.jpg`).

### Ships

- 8. PASS: Cut-in seams, fine detail on every part (R549). Aft bridge, ridge decks, and canyon walls keep crisp Meridian flush panels and recessed slots (`3807r2b_r2b_aft_full.jpg`).
- 9. PASS: Factions unique and distinct (R151). Reads cleanly as Meridian Directorate Navy (`3807r2b_H9E_aftcanyon_sheet.jpg`).
- 10. PASS: Warship, not naval (R185). Heavy armoured space-warship spine canyon (`3807r2b_H9E_aftcanyon_sheet.jpg`).
- 11. PASS: Weapons match actual in-game weapons (R241). Unchanged from r2; no weapon regression in this aft canyon delta (`3807r2b_H9E_aftcanyon_sheet.jpg`).

### Effects

- n/a

### Sound and screens

- n/a
