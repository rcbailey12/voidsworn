# Neon Look Review: Issue #3212 Death Clips (`3212clips1`, PR #3215)

Verdict: PASS
Model: gemini-4-neon

Item: issue #3212 (layered effects on by default), PR #3215 head `9e768a1982e62ada141b03fa60e98ea61ab9f891` (branch `claude/project-thread-j0vyzx`).
Relay evidence: `rcbailey12/voidsworn-relay-2`, branch `pc-out-3212clips1`, commit `14c164979499586647be75314eb55bd5fd597b99`, folder `clips_20261207_1_9e768a19/out_new/clips/` (matching `out_20261208_230851_544/out_new/clips/`).
Captured pins (verified from `status.txt`, `bench_*.json`, and per-frame `.provenance.json`): `head` = `9e768a19` (`VS_LAYER_SPLIT` unset -> `layer_split` = `["flash", "core", "debris", "smoke", "sparks", "muzzle", "body", "trail", "impact", "shield"]`, 10 layers, `scorch` excluded; `227` pipelines, `0` late shaders) vs `main` = `6844985c` (`VS_LAYER_SPLIT` unset -> `layer_split` = `[]`; `220` pipelines, `0` late shaders). Note: `README_pc.md` still prints the earlier bat note (`PIN_NEW 5fdd5585` / `PIN_OLD 1d171de4`), while the run itself captured the updated PR head `9e768a19` against `main` `6844985c` (identical 24-file `godot/fx/` diff).
Scope: all 6 factions' big cruiser deaths at camera 26 (`960x540` frame area plus `49 px` provenance strip; 105 frames each, `f000.png` to `f104.png`, 1,260 PNGs total). Because all 6 rows in `godot/bench/look_moments_3212.json` use `"clip": true`, `sheets/.../summary.txt` reports `stills compared: 0`; every row was inspected directly from `moments_6844985c_9e768a19_aff40c5b/` and `moments_9e768a19_9e768a19_aff40c5b/`.

## Plain Answer

**PASS.** Turning layered effects on by default with `VS_LAYER_SPLIT` unset delivers the R506 organic Chorus rupture on the shipped default path, completely removing the legacy lime-green orbs (`1,744 px` peak on `main` down to `0 px` on `head`) and hollow yellow-striped interior while keeping `scorch` out of `DEFAULT` (`NEVER_ALL = ["scorch"]` in `godot/fx/fx_layers.gd`). None of the five other factions lose any effect, gain flat/doubled decals, or blow out in glare: Sunward, Hullbreakers, Eclipse, and Meridian are visually identical to `main` (`y < 540` `MAD <= 0.0007`), and Glasswright matches `main` on core, flash, and hull fracture with only benign Jolt trajectory variance on two lower-left glass shards from `f050` onward.

## Per-Faction Cruiser Death Table (Cam 26, Head `9e768a19` vs Main `6844985c`)

| faction | picture | main | head | verdict | note |
|---|---|---|---|---|---|
| Sunward Crusade (`voidsworn`) | `d3212_voidsworn__c26/f042.png`, `f043.png`, `f050.png`, `f064.png`, `f085.png` | Approved layered pilot death (`PILOT.SUNWARD` + `PILOT.HIT`): 1-frame warm-cream flash (`f042`, only `11 px >= 250`), layered orange fire + dark soot + sparks (`f043..f056`), torn interior + scrap (`f064`), secondary burst (`f085`). | Visually identical to `main` across all 105 frames (`y < 540` peak `MAD 0.0007` at `f048`, `0` frames with `>50 px` over `10` diff; `peak white>=230` = `1,000 px` on both). | PASS | Layered fire, soot, sparks, and debris read cleanly on `head`; nothing missing, no doubled effect, no glare increase, no `scorch` patch bleed. |
| Ashfall Hullbreakers (`corsair`) | `d3212_corsair__c26/f030.png`, `f050.png`, `f056.png`, `f064.png`, `f085.png` | Tell chain blast (`f030`), fire core inside hull split (`f050..f056`), torn industrial hull breakup and flying scrap (`f056..f085`). | Visually identical to `main` across all 105 frames (`y < 540` peak `MAD 0.0004` at `f008..f013`, `0` frames with `>50 px` over `10` diff; `peak white>=230` = `2,396 px` on both). | PASS | Fire and breakup debris match `main` cleanly with zero PR #3215 regressions and zero flat orange `scorch` bleed. Pre-existing `main` #3303 items (tether lines `f042..f050`, pale scrap underside `f050`) are unchanged. |
| Glasswrights (`ithar`) | `d3212_ithar__c26/f050.png`, `f056.png`, `f064.png`, `f076.png`, `f080.png` | `PILOT.GLASS` aqua-white-violet stored-light burst (`f050..f064`), twin blown-glass hull shatter, starboard shard spray, and two lower-left/center Jolt shards. | Identical hull break, stored-light burst, and starboard shatter spray (`f000..f049` `MAD 0.000`); two lower-left/center Jolt shards tumble on slightly shifted trajectories from `f050` onward (peak `MAD 0.761` at `f064`, `peak white>=230` = `624 px` vs `625 px` on `main`). | PASS | Layered stored-light core, flash, and crystal debris read clearly; nothing missing, no flat/doubled effect, no glare increase. Lower-left shard offset is benign Jolt rigid-body variance. |
| Eclipse (`deathless`) | `d3212_deathless__c26/f027.png`, `f030.png`, `f056.png`, `f064.png`, `f085.png` | Bright violet-white peel tell (`f027..f030`), curling lavender-violet void tendrils (`core_eclipse`, `f056..f064`), and 3-piece ring hull breakup with debris. | Visually identical to `main` across all 105 frames (`y < 540` peak `MAD 0.0005` at `f015..f018`, `0` frames with `>50 px` over `10` diff; `peak white>=230` = `2,527 px` on both). | PASS | Curling void tendrils and ring debris read cleanly on `head`; nothing missing, no doubled effect, no glare regression, no `scorch` bleed. |
| Chorus (`chorus`) | `d3212_chorus__c26/f030.png`, `f042.png`, `f048.png`, `f056.png`, `f075.png`, `f092.png` | Legacy single-pass organic death (`layer_split = []`): bright lime-green spherical orbs (`fx.spr(..., 20)`, peaking at `1,744 px` at `f050`, `1,477 px` at `f075`, `213 px` at `f092`) over a flat hollow brown interior with yellow-striped tubes. | R506 organic rupture recipe runs by default (`0` lime orb pixels on every death frame `f042..f104`, peak `MAD 10.686` at `f092`): subtle tell leak (`f030`), wet dark torn rupture lip, flying dark organic chunks (`f048..f056`), warm-umber rupture mist (`f056`), and deep dark ribbed fibrous interior with taut sinew strands (`f075..f092`); `peak white>=230` = `23 px` vs `20 px` on `main`. | PASS | Major improvement and the core proof of issue #3212: `RUPTURE.enabled()` (`core` + `debris`) and `RUPTURE.wound_parts()` deliver the full organic rupture with zero lime orbs and zero blown-out glare. |
| Meridian Directorate (`hegemony`) | `d3212_hegemony__c26/f030.png`, `f050.png`, `f056.png`, `f064.png`, `f085.png` | Bright tell blasts (`f030`), cool blue-white plasma core and electrical arcs across the break (`f050..f056`), and clean 3-piece hull split with tumbling metal debris (`f056..f085`). | Visually identical to `main` across all 105 frames (`y < 540` peak `MAD 0.0006` at `f067..f073`, `0` frames with `>50 px` over `10` diff; `peak white>=230` = `4,387 px` on both). | PASS | Plasma core, arcs, and hull debris match `main` cleanly with zero PR #3215 regressions and zero `scorch` patch bleed. |

## Assessment Against Criteria (1) to (3)

1. **Layered fire, debris, and rupture read clearly on `head`:** PASS across all 6 factions. Chorus now triggers its layered organic rupture by default (`godot/fx/layers/rupture.gd:enabled()`, `wound_parts()`, and `godot/fx/fx_death.gd:_rupture_break`), displaying dark wet rupture lips, thrown mahogany/chitin chunks (`d3212_chorus__c26/f048.png` and `f056.png`, `(490..665, 285..390)`), restrained umber rupture mist (`f056.png`, `(590..655, 285..345)`), organic spanning struts, and deep ribbed interior musculature (`f075.png` and `f092.png`, `(235..535, 185..385)`). All five non-Chorus cruisers keep their authored fire/core/stored-light/tendril and debris breakups cleanly.
2. **Nothing missing against `main`, no flat or doubled effect, no blown-out glare:** PASS. Every non-Chorus faction preserves its full `main` death sequence with zero missing layers, zero doubled flashes/cores, and zero glare inflation (`white >= 230` and `sat >= 250` counts match `main` across all 6 rows). Excluding `scorch` from `DEFAULT` (`NEVER_ALL = ["scorch"]` in `godot/fx/fx_layers.gd:26`) while routing only Chorus rupture lips through `RUPTURE.wound_parts()` prevents PR #3051's flat orange scorch-patch regression on every metal and glass hull.
3. **Anything that got worse:** Nothing got worse on PR #3215 (`9e768a19`) relative to `main` (`6844985c`).

## Problems and Notes

### Blocking Problems Introduced by PR #3215

None.

### Non-Blocking Observations (With Picture, Screen Area, and Code Location)

1. **Glasswright lower-left Jolt shard trajectory shift (benign physics variance, not a regression):**
   - Picture: `d3212_ithar__c26/f050.png` through `f104.png` (peak `f064.png`, `MAD 0.761`).
   - Screen area: `(0..460, 410..539)` (lower-left port nacelle tip and lower-center shard zone).
   - Likely cause: `godot/fx/fx_death.gd:_big_core` (line 5787, `_spawn_ship_debris` when `gas_vents == 0` because `ithar` has `dsmoke == 0.0`). Two Jolt rigid-body glass shards bounce along slightly shifted paths between runs while the stored-light core (`godot/fx/layers/core.gd:death_body` line 489), flash (`godot/fx/fx_death.gd:_core_flash_inner` line 6904), hull fracture, and starboard shatter spray stay pixel-identical (`f000..f049` `MAD 0.000`).
2. **Empty `sheets/` PNG output in the clip-only bench run (tooling note, not a game defect):**
   - Picture/file: `out_new/clips/sheets/6844985c_9e768a19_aff40c5b_vs_9e768a19_9e768a19_aff40c5b/summary.txt` (`stills compared: 0`).
   - Screen area: n/a (no sheet PNGs written because every row in `godot/bench/look_moments_3212.json` is `"clip": true`).
   - Likely cause: `godot/bench/look_bench.gd` still-sheet comparison skips `"clip": true` directory rows; all 1,260 frames were present and reviewed directly in `moments_6844985c_9e768a19_aff40c5b/` and `moments_9e768a19_9e768a19_aff40c5b/`.
3. **Pre-existing `main` visual items unchanged by PR #3215 (tracked outside #3212 under issue #3303):**
   - `d3212_corsair__c26/f042.png` to `f050.png`, screen area `(305..820, 130..310)`: two straight code-drawn white tether lines (`godot/fx/fx_death_beats.gd:_cables`, `RIBBON k == 0`), bit-for-bit identical to `main`.
   - `d3212_corsair__c26/f050.png`, screen area `(720..860, 320..380)`: pale untextured underside on the thrown scrap cluster, bit-for-bit identical to `main`.
   - `d3212_hegemony__c26/f050.png` to `f056.png`, screen area `(290..580, 175..375)`: electrical arc ribbons across the break (`godot/fx/fx_death.gd:_arc_strike_inner`), bit-for-bit identical to `main`.

## Ship Hull Check (Board 06:20Z Dec 8 Rule)

- **Scope and reference images:** Issue #3212 and PR #3215 (`9e768a19`) are effects-only (layer switch defaults and Chorus rupture wiring; zero ship mesh, hull texture, or hardpoint changes, so `### Ships` is `n/a` under Ryan's bar). Neither issue #3212 nor PR #3215 names any ship reference images.
- **Cam 26 intact-hull audit (`960x540` `f000.png` native frames across all 6 pre-existing cruisers on `main`, untouched by PR #3215):** zero turret-on-vent mounts, zero stacked/jutting bow plate boxes, and zero short-stopping armour courses observed:
  - **Sunward Crusade (`d3212_voidsworn__c26/f000.png`):** port broadside casemate mounts `(320..470, 195..320)`, starboard sponson mounts `(515..680, 240..395)`, and dorsal turret/ring bosses `(365..565, 210..335)` sit on solid bevelled hull sockets and riveted deck plates (no vent, grate, or louvre field under mounts); tapered bow `(200..465, 360..540)` and longitudinal hull plate courses `(250..745, 70..540)` meet flush with no stacked/jutting bow boxes and no short-stopping courses.
  - **Ashfall Hullbreakers (`d3212_corsair__c26/f000.png`):** forward port rotary turret `(195..345, 205..325)`, forward starboard twin turret `(420..505, 250..360)`, mid-port twin turret `(360..485, 115..185)`, central rocket box launcher `(395..510, 155..250)`, mid-starboard twin turret `(615..690, 155..245)`, and aft dorsal twin turret `(570..670, 25..105)` all sit on solid cylindrical barbettes or raised plated plinths (no vent, grate, or louvre field under mounts); forward prow `(115..445, 305..540)` and riveted patchwork flank/deck plate courses `(160..765, 65..540)` join flush with no stacked/jutting bow boxes and no short-stopping courses.
  - **Glasswrights (`d3212_ithar__c26/f000.png`):** center bridge/emitter dome `(355..510, 235..325)` seats cleanly on its solid arched bridge strut (no vent or grate field); twin blown-glass prow tips `(95..220, 385..515)` and `(350..435, 480..540)` and continuous woven pearl-rib lattice framing the glass panels `(185..795, 60..540)` run cleanly with no stacked bow boxes and no short-stopping courses.
  - **Eclipse (`d3212_deathless__c26/f000.png`):** forward dorsal quad-barrel turret `(295..440, 315..430)`, mid-aft dorsal quad-barrel turret `(470..585, 175..280)`, and stern spine mount `(605..670, 75..150)` sit on raised rounded armored spine plinths (no vent, grate, or louvre field under mounts); prow ring emitter `(220..375, 415..540)` and concentric armored hull ring arcs `(110..765, 70..540)` align flush along their trusses with no stacked/jutting bow boxes and no short-stopping courses.
  - **Chorus (`d3212_chorus__c26/f000.png`):** organic grown carapace with dorsal spine crest `(315..515, 145..325)` and aft organic tendrils `(520..780, 0..205)`; no mechanical turrets, vents, or panel boxes, and continuous fibrous chitin hide `(105..720, 130..540)` with no short-stopping armour courses.
  - **Meridian Directorate (`d3212_hegemony__c26/f000.png`):** forward dorsal heavy gun mount `(265..345, 385..470)`, mid-forward dorsal twin turret `(355..415, 310..365)`, and aft stern twin turret `(590..640, 95..135)` all sit on raised solid armored deck plinths (no vent, grate, or louvre field under mounts; bridge radiator fins `(555..620, 140..195)` carry no weapon mount); tapered fore prow `(185..345, 445..540)` and interlocking hull plate courses `(200..735, 85..540)` meet flush with no stacked/jutting bow boxes and no short-stopping courses.

## Ryan's bar

### All visuals

1. PASS: PR #3215 upgrades Chorus from cartoon lime dots and a flat striped shell to a realistic dark wet organic rupture, while the other 5 factions match `main`.
4. PASS: Chorus now opens onto deep dark ribbed interior musculature and taut sinew strands instead of a hollow brown tube shell, and all other factions expose detailed interior structure.
5. PASS: Chorus tears with organic debris chunks and umber mist, and Sunward, Hullbreakers, Glasswright, Eclipse, and Meridian preserve their full tell, core, and debris breakups.
7. PASS: Chorus rupture lips seat naturally into the torn chitin edge via `RUPTURE.wound_parts()`, and `scorch` stays off so no flat orange decals appear on broken metal hulls.
12. PASS: All 6 cruiser bursts, debris chunks, and Chorus rupture tears scale naturally to their hulls at cam 26.
14. PASS: Verified at cam 26 close-up at 1:1 native pixels across all 6 factions with no detail breakdown or glare washout.

### Ships

n/a

### Effects

2. PASS: On PR #3215's delta, Chorus moves off code-drawn `fx.spr(..., 20)` lime orbs onto authored rupture tissue, lips, chunks, and mist (pre-existing Corsair tether lines and Meridian arcs on `main` are untouched and tracked under #3303).
3. PASS: Zero random straight-line sparks or code-spark regressions introduced by PR #3215 (pre-existing Corsair tether lines unchanged from `main`).
6. PASS: Zero-g wreck separation, crisp tumbling debris, restrained Chorus umber mist, and no blown-out haze.

### Sound and screens

n/a

## Not Checked

- Weapon layers (`muzzle`, `body`, `trail`, `impact`, `shield`) and exported `.exe` packaged smoke runs (covered by the separate `3212r2` smoke job).
- Battle camera (`cam 170`) framing or frame-time budgets (this job captures `cam 26` cruiser deaths only).
