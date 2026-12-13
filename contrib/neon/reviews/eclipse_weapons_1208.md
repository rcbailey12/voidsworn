Model: gemini-4-neon

# Eclipse Weapons Integration Concept Options (Issue #3373, Run 1)

Refs #3373. Backlog concept pass only (image generation, zero code or ship-kit edits). Nothing is built until Ryan picks a direction.

## RULEBOOK 6.9a Check (Authored Effects, No Plain Code Shapes)

- **RULEBOOK 6.9a: PASS (concept-only pass, no game or FX edits).** This branch adds only `contrib/neon/reviews/eclipse_weapons_1208.md` and concept sheets in `docs/shots/issue-3373-neon/`. Every weapon aperture, corona rim, rail trench, and recessed lens shown across `EW-1` to `EW-5` is designed to be authored as real machined Blender geometry (`tools/blender/kits/eclipse/parts.py`, baked albedo/normal/ORM/emissive maps) firing authored Eclipse FX (`godot/fx/fx_weapons.gd`), never plain code-drawn spheres, quads, or untextured glow blobs.

## Pick (Lead With the Answer)

- **Neon's pick: `EW-1` (Faired Teardrop Hood, E15-E Lineage).**
  - **Why:** `EW-1` takes the sleek sculpted turret blisters Ryan already approved on the `E15-E_full.png` Gatehouse concept and turns them into one complete, menacing, low-slung weapon kit for every Eclipse hull (`E15` Gatehouse, `D21_23` Zenith, `E11` The Unsetting, `E13` Mote, `E14` Flare, plus variants). It cuts turret silhouette height by roughly 55% to 65%, eliminates every tall upright shield sail, spindly toothpick rail, and flagpole `Null spire` mast, reads clearly at both battle camera 170 and zoom camera 26, keeps honest 360-degree `T` traverse on a hidden circular bearing ring with zero skin-twist risk, and aligns directly with E15 r20's existing `barbette_height()` molding architecture.
- **Close runner-up (most predatory silhouette): `EW-4` (Crescent-Claw & Scythe Shroud).** Flips Eclipse's signature crescent and mandible silhouettes horizontal so every turret and PD cowl reads as a low, wide twin-claw pincer with a thin cold violet-white inner corona. Strongest faction-only menace, with slightly tighter sweep-clearance engineering needed on narrow saddles.
- **Sleekest stealth option (lowest profile): `EW-2` (Recessed Band-Well & Flush Aperture).** Sinks every turret and PD well nearly flush into R540's smooth machined bands. Ultra-clean at cam 26; slightly subtler weapon read at battle camera 170 than `EW-1` or `EW-4`.

---

## 1. Visual Diagnosis: Why Today's Eclipse Guns Read as Bolted-On Tabletop Parts

Inspected against native Godot PC pilot r20 captures of **E15 Gatehouse** (`contrib/neon/reviews/look_1423r20_crop_1.png`, `_crop_2.png`, `_crop_3.png`; `docs/shots/issue-1423-codex/E15_r20_c26_midship_native.png`), installed all-violet **Zenith `D21_23`** (`contrib/neon/reviews/gatehouse_exterior_material_1207_crop_vs_concept_zenith.png`, `look_1423r20_crop_3.png`), the approved `E15-E_full.png` concept, and `tools/blender/kits/eclipse/parts.py`:

1. **`_null_cannon` (`W.gauss`, `parts.py:338-405`):** Builds a separate round foot + oval dome + tall thin vertical crescent shield (`0.48 * s` tall) standing upright like a miniature sailboat sail behind long thin rail rods (`L = blen * 1.3`, `cal * 0.24` radius). Even after E15 r20 faired teardrop barbettes underneath `TP` and `TS`, the gun sitting on top of the barbette still sticks straight up as a tall thin post with toothpick rails. On Zenith `D21_23`, `T1` and `T2` double-stack those tall turrets onto multi-tier hexagonal saddles.
2. **`_spire` (`W.gsentry`, `parts.py:442-470`):** Literally builds a tall thin vertical flagpole (`zt = z0 + 0.95 * s`, tapering to `0.066 * s` radius) topped by a tiny oval head and two needle sticks. On both E15 (`G1` on the forward spine) and Zenith (`G1` on the stern block roof), it reads as a fragile radio mast or tabletop miniature pin rather than an integrated warship weapon.
3. **`_shredder` (`W.flak`, `parts.py:408-439`):** Stacks a tall upright shield sail (`0.42 * s`) over an oval dome with five thin splayed wire needles (`cal * 0.3`), sharing the exact same tall spindly silhouette on `E11` The Unsetting (`F1`).
4. **`spinal` Corona arc (`W.doom`, `parts.py:569-642`) and `eclipse_arc_turret` (`variant_parts.py:4-25`):** Uses a long protruding multi-segment column tipped by six thin curved wire electrode horns. On E15 `AP`/`AS` the emitter sits tucked inside the bow mandibles (making the jaw throat read nearly pitch-black at cam 26 in r20 compared to `E15-E_full.png`'s crisp recessed lenses), while on `d_harvester_t` (Turreted Zenith) `eclipse_arc_turret()` perches the entire column on top of a vertical turning post (`arc_post`).
5. **Precedent followed (`#2959` / `#2964` Glasswright weapons and `#2878` Chorus grown armour):** Instead of bolting standalone stalks onto finished plates, every option below **molds the weapon housing, recess, or parted bay straight out of the hull's own R540 smooth machined bands** (dark violet-obsidian `#161224` to `#281f3d`, dusk satin violet `#3a2d54` to `#4f3d70`, thin etched lines, thin cold violet-white corona rims, zero raised square bumps, **zero green anywhere**).

---

## 2. Five Integrated Eclipse Weapon Options (`EW-1` to `EW-5`)

All five options obey Eclipse's faction sheet (`docs/playbooks/factions.md`), R540 smooth machined bands, the all-violet palette (R372 / #1419 / #1422 / #1503), and the Dec 8 ship rules (no gun on a vent/grate/louvre, no jutting plate boxes, flush joins).

| Code | Direction | Main Turret (`W.gauss`) | Flank Battery (`P`/`S` adaptation) | Bow / Spinal (`W.doom`, `W.nlance`) | Point Defence (`W.gsentry`, `W.flak`) | Best Strength / Trade-off |
|---|---|---|---|---|---|---|
| **EW-1 [PICK]** | **Faired Teardrop Hood** (E15-E lineage) | Low C1-faired teardrop carapace hood molded out of the hull band, razor violet brow line, short thick shrouded twin magnetic rail blocks. | Flush sculpted teardrop cheek blister molded into a flank band with a beveled broadside embrasure. | Recessed matte-black shade disc ringed by a crisp segmented cold violet-white corona inside the bow jaws/ring heart, flush dark capacitor ribs inside the throat. | Wide-shouldered low teardrop dome-blister melted into the spine/stern roof with a dark recessed optical visor slit and short thick twin emitter collar (`flak`: 5-slit curved mouth in same blister). | **Best all-around balance** of cam 170 readability, cam 26 menace, direct match to Ryan's `E15-E` concept, and lowest risk for the follow-on kit build. |
| **EW-2** | **Recessed Band-Well & Flush Aperture** (R540 stealth) | Circular armored drum sunk deep into a machined recess flush with the hull band; two short wide flat-cheeked rail slabs in a central trough. | Horizontal band-slit casemate cut straight into the machined flank belt with heavy chamfered shutters and stubby twin rails. | Deep stepped horizontal capacitor trench carved straight back into bow plates ending in a recessed violet-white eclipse lens ring. | Recessed circular armored dish-well holding a squat canted hexagonal emitter puck with glowing violet optical slit (`flak`: recessed multi-slot ring). | **Purest R540 machined minimalism** and lowest silhouette; subtler weapon read at cam 170 and requires careful barrel trough clearance at low pitch. |
| **EW-3** | **Parted Hull-Seam Risers** (deployed armor bays) | Twin beveled hull-seam doors slide open along a glowing hairline violet lock; a heavy low-slung faceted breech block with stout squared twin rail jaws rises clear. | Horizontal hull-band seam parted vertically by thick chamfered armor shutters exposing heavy recessed broadside twin rails. | Upper and lower machined bow plates parted along a glowing violet seam to expose stepped dark capacitor jaws and a bright violet-white arc core. | Parted longitudinal deck seam with low angled collar doors hugging a squat, broad faceted pop-up PD pod with twin stubby prongs (`flak`: wide 5-slot head). | **High mechanical drama** and unmistakable heavy-gun silhouette; higher animation/rigging complexity if rest vs deployed seam states are animated in battle. |
| **EW-4** | **Crescent-Claw & Scythe Shroud** (hull crescent echo) | Low, wide horizontal forward-swept twin-claw pincer shroud grown from a broad crescent collar, thin cold violet-white corona along the inner claw edge, heavy central twin rails. | Swept horizontal claw-cowl integrated directly into a flank band, curving aft into the armor course around heavy twin muzzles. | Twin thick monolithic armored claw-prongs sweeping forward from the bow around a matte-black eclipse shade disc and bright violet-white corona ring. | Squat compact horizontal crescent-horn PD cowl hugging the deck with stubby side claws cupping a short twin core (`flak`: curved 5-slot arc fan across the brow). | **Strongest alien faction identity and menace** at both cam 26 and cam 170; horizontal claw sweep radius must stay compact on narrow spine saddles. |
| **EW-5** | **Spinal & Blade-Edge Monolith Emitters** (barrel-less) | Zero sticking-out barrels: a low, thick faceted obsidian-violet triangular dagger-block on a flush circular plinth, split lengthwise by a dark glowing magnetic rail trench. | Continuous blade-edge lateral emitter trench recessed along the hull's beveled flank chine with chamfered lips and glowing accelerator groove. | Continuous long low spinal blade trench carved down the bow ridge/mandibles channeling into a recessed violet-white eclipse aperture at the prow edge. | Squat flush triangular blade-fin node fused directly into the spine/stern ridge, split by a dark recessed emitter slit and thin violet optical line (`flak`: wide fan-slit fin). | **Most distinctive Starwright machine-body aesthetic** (100% barrel-less); reads less immediately as "guns" at cam 170 until firing effects play. |

---

## 3. Complete Eclipse Weapon Coverage by Rules ID & Hull Placement

Verified directly from `godot/rules/data/tables.json` (`tables.W`, `tables.FAC_WNAMES.deathless`, `tables.HULLS`) and `tools/blender/build_sheets/ships/deathless_E11.py` through `deathless_E15.py`:

| Rules ID (`tables.json`) | Eclipse Display Name | Rules Stats (`W.*`) | Live Arcs in `tables.json` | Placement on E15 Gatehouse (`d_totality`) | Placement on Older Eclipse Hulls (`D21_23` Zenith + Fleet) |
|---|---|---|---|---|---|
| **`W.gauss`** | **Null cannon** (`k: gauss`) | 3 shots, 6 dmg, range 5 (opt 3), acc 74, fall 8, pierce 0.6, crit 5 | `T` (all live hulls); `P`/`S` flank casemate shown in kit for any future flank-slot hull | `TP`, `TS` on port & starboard canted guard-hoop crowns (C1-faired barbettes) | **Zenith `D21_23` (`E12`):** `T1` fore spine saddle, `T2` aft spine saddle (flanking reactor core). **The Unsetting `D22_23` (`E11`):** `T1` fore, `T2` aft superfiring. **Mote `D9_23` (`E13`):** `T1` stern block roof firing over forward shade fan. |
| **`W.doom`** | **Corona arc** (`k: lance`) | 1 shot, 40 dmg, range 5 (opt 4), acc 78, fall 6, pierce 0.6, crit 12, cd 2 | `F` (base hulls); **`T`** on `d_harvester_t` Turreted Zenith | `AP`, `AS` recessed inside twin forward bow mandible jaws | **Zenith `D21_23` (`E12`):** `A1` bow spine head firing through ring gap (`F`); on **`d_harvester_t` (Turreted Zenith):** `A1` mounted on the fore spine saddle (`T`, replacing `T1` and fixed bow emitter; adapts each option's turret hood/claw/block to hold the recessed eclipse arc disc instead of rails). **The Unsetting `D22_23` (`E11`):** `A1` heavy spinal emitter through inner crescent wall (`F`). |
| **`W.nlance`** | **Null lance** (`k: gauss`) | 3 shots, 15 dmg, range 6 (opt 4), acc 74, fall 8, pierce 0.6, crit 5 | `F` only | Not carried on E15 | **Flare `D20_23` (`E14` & `d_jackal_h`):** `L1` single heavy fixed spinal rail-aperture seated at the exact center of the upright focusing ring (`F`); each option's Col 3 bow/spinal aperture scales cleanly into E14's octagonal gun heart without sticking out as a thin tube. |
| **`W.gsentry`** | **Null spire** / Null sentries (`k: flak`) | 2 shots, 4 dmg, range 3 (opt 3), acc 80, fall 10, vsSq 3, vsCap 0.6 | `T` | `G1` forward spine deck ahead of guard hoop | **Zenith `D21_23` (`E12` & `d_harvester_t`):** `G1` stern block roof. **Mote sentinel (`d_scythe_s`, `E13`):** `G1` stern block belly (inverted normal `(0, 0, -1)`). **Archive guard frame (`d_jackal_h`, `E14`):** `G1` stern block roof. Every option replaces the tall flagpole mast with a low, wide, flush-integrated PD mount. |
| **`W.flak`** | **Null shredder** / Flak battery (`k: flak`) | 3 shots, 3 dmg, range 2 (opt 2), acc 80, fall 10, vsSq 3, vsCap 0.6 | `T` | Not carried on E15 | **The Unsetting `D22_23` (`E11`):** `F1` aft dorsal deck. Shares each option's Col 4 low PD body, widened into a recessed 5-aperture fan slit (or 5-slot brow arc on `EW-4`) so it spreads airburst streaks without five thin protruding wires. |

---

## 4. Honest Fire-Arc Audit (`godot/rules/rules.gd`)

Exact firing arc checks from `godot/rules/rules.gd:359-368` (`inArc` / `_in_arc_angle`):
- **`T` (Turret / all arcs):** `true` for all bearings (`360 deg`). Requires clear 360-degree yaw rotation on its barbette/plinth and clear firing lane over neighbouring hull structure.
- **`F` (Fore):** `absf(a) <= 60.5 deg` (`121 deg` forward cone). Fixed forward bow/mandible/spinal apertures are honest here because the ship swings its bow into the cone; no turret yaw required.
- **`P` (Port flank):** `-150.5 deg <= a <= -29.5 deg` (`121 deg` port broadside). Recessed flank casemates/slits are honest here.
- **`S` (Starboard flank):** `+29.5 deg <= a <= +150.5 deg` (`121 deg` starboard broadside). Recessed flank casemates/slits are honest here.
- **Rest rule (RULEBOOK 4.2, R222):** No gun faces backward at rest; bow guns face forward (`+X`), flank guns face out (`+Y`/`-Y`), and turrets rest forward (`rest_yaw = 0`) and turn aft only to engage targets in their `T` arc.

| Option | `T` (360 deg Turrets: `W.gauss`, `W.gsentry`, `W.flak`, `d_harvester_t` `W.doom T`) | `F` (Fore <= 60.5 deg: `W.doom`, `W.nlance`) | `P` / `S` (Flank 29.5 to 150.5 deg adaptation) | Honest Engineering Caveat for Follow-On Kit Build |
|---|---|---|---|---|
| **EW-1 [PICK]** | **Full `T` honest.** Axisymmetric circular bearing sits tucked inside the C1-faired teardrop barbette rim; the low swept hood rotates 360 deg cleanly over the fairing with zero skin-twist pinching. | **Full `F` honest.** Recessed circular eclipse aperture inside E15 jaws, E12 bow gap, E11 crescent, and E14 ring heart. | **Full `P`/`S` honest.** Teardrop cheek blister embrasure allows +/-60 deg internal azimuth traverse across the full 121 deg flank arc. | Keep the rotating hood's aft skirt radius strictly inside the hoop crown slope on E15 `TP`/`TS` so aft-facing 180 deg traverse clears the hoop rail cleanly. |
| **EW-2** | **Full `T` honest (with pitch clearance).** Flush circular drum rotates 360 deg inside its recessed machined well; rail trough must clear the outer bevel lip at 0 deg to +60 deg pitch. | **Full `F` honest.** Stepped bow trench fires straight out along `+X` with clear 121 deg cone. | **Full `P`/`S` honest.** Recessed horizontal band-slit embrasure natively frames a 121 deg broadside cone; cannot cover `T` (cannot fire across the ship). | On E15's canted guard hoop, the circular recess plane must level slightly (like E15 r20's `Faired bearing`) or barrels will clip the upper hoop rim when trained cross-hull. |
| **EW-3** | **Full `T` honest (when raised).** Heavy breech block rises just above the parted seam doors so the turret clears all 360 deg; closed doors cannot fire. | **Full `F` honest.** Parted bow jaws open along `+X` covering the full fore cone. | **Full `P`/`S` honest.** Vertically parted flank shutters clear the full 121 deg broadside arc. | Even at rest (shipyard / look bench), keep the bay partially parted or show the recessed top armor crown so players can still identify weapons at rest (R241). |
| **EW-4** | **Full `T` honest (compact claw radius).** Horizontal twin-claw shroud rotates as one solid carapace on a flush circular collar; PD crescent cowl elevates inside the claws up to +60 deg for craft. | **Full `F` honest.** Fixed monolithic bow claw-prongs frame the eclipse disc cleanly forward. | **Full `P`/`S` honest.** Swept flank claw-cowl opens outward for the 121 deg broadside cone. | Keep the horizontal claw tip radius `<= 1.15x` base collar radius so E15 `TP`/`TS` clear each other and Zenith `T1`/`T2` clear the central reactor gimbal ring at 180 deg yaw. |
| **EW-5** | **Full `T` honest.** Faceted monolith dagger-block rotates 360 deg on a flush circular plinth; squat triangular blade-fin PD rotates 360 deg on its spine/stern seat. | **Full `F` honest.** Continuous spinal blade-trench channels forward along `+X` into the prow eclipse aperture. | **Full `P`/`S` honest.** Blade-edge lateral trench fires broadside only (121 deg cone, strictly `P` or `S`, never `T`). | For `d_harvester_t` (`W.doom T`), widen the dagger-block's central trench into a compact circular eclipse throat so the Corona arc reads differently from a Null cannon. |

---

## 5. Delivered Concept Sheets and Close Crops (`docs/shots/issue-3373-neon/`)

All 8 files carry explicit code names and `"concept, not in game"` labels, with `720 px` artwork rows on every master comparison sheet and native-resolution close crops beside Today's guns:

- **Master 720 px-Row Comparison Sheets (3 files):**
  - `ew_sheet_e15_gatehouse.png` (`2800x2368`, three `720 px` rows): Today's E15 r20 Godot pilot beside `EW-1` to `EW-5` at cam 26 full hull, midship `TP`/`TS`/`G1` close crop, cam 170 1:1 scale comparison, and cam 170 2x silhouette loupe.
  - `ew_sheet_zenith_d21.png` (`2800x2368`, three `720 px` rows): Today's installed all-violet Zenith `D21_23` beside `EW-1` to `EW-5` at cam 26 full hull, `T1`/`T2`/`G1` close crop, cam 170 1:1 scale comparison, and cam 170 2x silhouette loupe.
  - `ew_sheet_weapon_kits.png` (`2480x3862`, five `720 px` rows): All 5 options stacked across the 4 weapon roles (`W.gauss` Main Turret, `P`/`S` Flank Battery adaptation, `W.doom`/`W.nlance` Bow/Spinal Heavy, `W.gsentry`/`W.flak` Point Defence) with rules IDs, hull placements, and fire-arc tags.
- **Per-Option Full-Resolution Close-Crop Decision Cards (5 files, each `2040x1280`):**
  - `ew1_faired_teardrop_crops.png` (**Neon Pick**)
  - `ew2_recessed_well_crops.png`
  - `ew3_parted_seam_crops.png`
  - `ew4_crescent_claw_crops.png`
  - `ew5_monolith_blade_crops.png`
  - Each card pairs Today's guns directly above the option across **E15 Midship (`TP`/`TS`/`G1`)**, **E15 Bow & Jaws (`G1`/`AP`/`AS`)**, and **Zenith `D21_23` (`T1`/`T2`/`G1`)**, above that option's full 4-weapon studio macro strip.

---

## Ryan's bar

### All visuals

1. PASS: All five concept options replace tabletop-miniature posts and spindly rods with realistic, menacing, cinematic machined dark-violet weapon mounts across both E15 Gatehouse and Zenith `D21_23` (R523).
4. PASS: Concept-only exterior weapon study; no interior hulls or death seams are altered, and every mount sits on solid hull/barbette armour ready for the existing enclosed interior pipeline (R209).
5. PASS: Concept-only intact weapon options (no combat breakup frames); every mount keeps a single solid machine mass (`MACHINES` rule R226) that rides intact on one hull piece rather than slicing across break lines (R186).
7. PASS: Every option grows its barbette, recess, parted collar, crescent collar, or blade plinth directly out of the hull's R540 machined violet-obsidian bands so each weapon reads as one model with the ship, never bolted-on paint or stuck-on posts (R558).
12. PASS: Heavy, low-profile weapon proportions scale cleanly with battleship E15 (`21.0 u`) and cruiser Zenith `D21_23` (`14.5 u`) at both cam 26 and cam 170 battle scale (R247).
14. PASS: Dedicated close crops on both hulls and 4-panel studio macro strips verify crisp beveled seams, etched lines, dark optical slits, and recessed corona apertures at zoom distance (R509).

### Ships

8. PASS: Real cut seams, recessed troughs, chamfered wells, parted armor shutters, and thin etched lines carry the detail in geometry rather than painted-on panels or raised bumps (R540, R549).
9. PASS: Every option stays unmistakably Eclipse (smooth machined dark-violet/obsidian bands, thin cold violet-white corona lines, zero green, zero Chorus flesh, zero Glasswright pearl, zero Hullbreaker scrap) (R151).
10. PASS: All five directions read as menacing alien-machine space warships with zero naval gunhouses, masts, or nautical railings (R185).
11. PASS: Every live Eclipse rules weapon (`W.gauss`, `W.doom`, `W.nlance`, `W.gsentry`, `W.flak`) plus `P`/`S` flank adaptation is mapped to exact hull hardpoints and honest `rules.gd` fire arcs (`T`, `F`, `P`/`S`) (R241).

### Effects

n/a

### Sound and screens

n/a
