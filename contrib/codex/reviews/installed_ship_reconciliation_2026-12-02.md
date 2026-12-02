# Installed roster reconciliation | December 2, 2026

**OBSERVED.** All 48 manifest GLBs and their 48 ship scenes are present in the shared PC build. Godot loaded every selected scene. The ten replacement-list rows are **five legacy builds still awaiting their replacements and five published Chorus builds**. H9E's recipe has merged but is not installed. Warden is already S9O. The published hulls are today's baseline, not proof that the new finish has shipped. [Dated ledger](installed_ship_asset_ledger_2026-12-02.md)

## What the game actually loads

**OBSERVED.** SHA-256 prefixes below are from separate reads of the repo manifest, installed ship manifest, on-disk GLB, source hash listed in the installed scene index and the scene itself as loaded by Godot. A GLB hash and a scene hash describe different files. Battle ships render the generated PackedScene, not the manifest hash or a direct GLB load.

| Game code | Repo GLB | PC manifest GLB | Disk GLB / scene index source | Scene loaded / SHA-256 prefix |
|---|---|---|---|---|
| Vigil V16_37 | `dd2b04cc` | `dd2b04cc` | `c1024fb5` / `c1024fb5` | `res://gen/ships/V16_37.scn` / `0aecacc5` |
| Dominion H10_23 | `7b04efd4` | `00920e29` | `00920e29` / `00920e29` | `res://gen/ships/H10_23.scn` / `d66d8092` |
| Warden V14_23 (S9O) | `0ceef908` | `0ceef908` | `0ceef908` / `0ceef908` | `res://gen/ships/V14_23.scn` / `984d444d` |

- **OBSERVED, Vigil.** PC receipt `publish/V16_37_20261130_082323/receipt.json` ties S10 and `c1024fb5` to pin `6f39412549eb28c8a158d9e2947581cd5c69f84c`. The install, initial readback and cache refresh completed. The follow-up GPU readback then timed out waiting for admission, exited 126 and never launched. The publish stopped before the manifest patch. Both ship manifests therefore still describe the older GLB, but the newer cache is live. For packaging, compare to `c1024fb5` or update metadata from a reviewed receipt. Do not roll the file back or republish it on the strength of this audit.
- **OBSERVED, Dominion.** PC receipt `publish/H10_23_20261130_224204/receipt.json` ties the live H10 to pin `05f0ebc27f520dccce36b12712ea3eda554f4e6c`. Publish and readback passed, and the run produced a manifest patch. The installed manifest has the new hash. The checked-in manifest does not. Use that patch as the reconciliation source when the package owner updates metadata.
- **OBSERVED, Warden.** PUB3c receipt `publish/V14_23_20261129_061431/receipt.json` names `voidsworn_S9O` at `c73ca1a780866c8c5fbbc753cd987df279c9e09f`. Publish and readback passed, and commit `4e71d04f` recorded it in the repo manifest. The old S9 receipt `publish/V14_23_20261120_121928/receipt.json` reads `6fcf5384`. That is the predecessor, not the current GLB. There is no current S9O hash mismatch. Ryan's in-game look remains a separate approval before repaint.

## How the 48 add up

**OBSERVED.** There are no missing or extra codes between the pinned and installed ship manifests. The resolved uses add six high-detail cache rows and six station branch rows beyond the 48. The beacon and the eight reused hulks do not add GLBs. The [recipe roster](../plans/rebake_per_faction_r511_1201.md) and [rollout](../plans/finish_rollout_1202.md#fleet-coverage-and-order) count the 48 as **34 planned recipes + 10 replacement-list entries + O1_37 + 3 legacy craft**.

| Faction | 34 planned recipes, in the ledger | Replacement-list entries | #2460 fit in the same pass |
|---|---|---|---|
| Sunward | 6 | 2 legacy hulls live | 4 |
| Eclipse | 7, including 3 named variants | 0. Totality is outside these 48 and stays with #1423. | 7 |
| Directorate | 6, including the transport and beacon | 3 legacy hulls live | 4 |
| Glasswrights | 7 | 0 | 0 |
| Hullbreakers | 7 | 0 | 6 |
| Chorus | 1 spore wing | 5 already published shapes live | 0 |

### Ten replacement-list entries

**OBSERVED** installed baseline and source receipts. **INFERRED** next work. The first five in the table are the only missing replacement installs in this list.

| Code | Live asset | Credit and remaining work |
|---|---|---|
| V17_37 | Old Bastion `17b02771` | Hammer sheet merged in [PR #2522](https://github.com/rcbailey12/voidsworn/pull/2522). #2483 has the sheets, and Opus owns first build and fit/new finish. |
| V18_51 | Old Hearth `cccad873` | Hearth G sheet merged in the same PR. First build and fit/new finish under the same handoff. |
| H7_23 | Old Picket `4fb79a97` | `hegemony_H7` recipe/sheet on the checkout. #1412 owns current-kit first build, fit and install. |
| H8_23 | Old Cordon `6f5b376d` | `hegemony_H8` recipe/sheet on the checkout. #1412 owns first build, fit and install. The legacy hulk uses the same scene, so switch that use with the family. |
| H9_23 | Old Vanguard `a6c4ad0f` | **Credit H9E.** Ryan's approved Spineguard recipe and Stage 5 setup fix landed via [#2124](https://github.com/rcbailey12/voidsworn/pull/2124) and [#2272](https://github.com/rcbailey12/voidsworn/pull/2272). #2094 is closed. #1412 owns the full paint bake, family fit/proof and publish. Do not reopen design or report H9E as installed. |
| B16_23 | C10 `abf178af`, pin `d2a9acd2` | Matching Nov 21 publish and runtime source. No new shape build. Check fit on this export, carry new finish and 4096 atlases. |
| B21_11 | C11 `56c9f6be`, pin `d2a9acd2` | Matching Nov 21 publish and runtime source. No new shape build. Carry new finish. |
| B19_11 | C12 `11da0fb7`, pin `d2a9acd2` | Matching Nov 21 publish and runtime source. No new shape build. Carry new finish. |
| B20_11 | C13 `f69ae2f5`, pin `d2a9acd2` | Matching Nov 21 publish and runtime source. Carry new finish, and check Stage 5 source on the chosen build. The local preview GLB is not the published shape's source receipt. Do not book an extra pilot bake here. |
| B22_11 | C14 `aa516019`, pin `4a73ba3a` | Matching Nov 21 publish and runtime source. Credit #1155/#1172 as well as the Chorus family handoff. Carry new finish. |

The five Chorus baseline matches are not a queue under #1291. That issue documents the previous rebuilds. #1778 owns the new finish on the installed recipes. [Fleet history](../../../docs/ship_pipeline/FLEET.md) · [Chorus rebuild](https://github.com/rcbailey12/voidsworn/issues/1291) · [Directorate family](https://github.com/rcbailey12/voidsworn/issues/1412)

### Fit obligations by installed code

**OBSERVED.** The 21 recipe/code pairs match the old launcher exactly, with no extras or duplicate counts. [#2467](https://github.com/rcbailey12/voidsworn/pull/2467) merged the source fix and checks. No matching, complete installed #2460 fit and camera-26 receipt was found for these rows. An installed asset, old standard export check, hard-point marker or a passing source fixture does not close fit.

| Group | Rows still to prove on that faction's one reviewed pin |
|---|---|
| Sunward (4) | S8 / V1b_r_23, S9O / V14_23, S10 / V16_37, S11 / V15_37 |
| Eclipse (7) | E12 / D21_23, E12_turreted / d_harvester_t, E11 / D22_23, E13 / D9_23, E13_sentinel / d_scythe_s, E14 / D20_23, E14_guard / d_jackal_h |
| Directorate (4) | H10 / H10_23, IM5 / H4_11, O2 / O2_37, O3 / O3_11 |
| Hullbreakers (6) | A16 / C19_51, A17 / C15s_23, A18 / C13s_23, A19 / C14s_23, A20 / C16s_23, KB1CC / corsair_KB1CC |

**INFERRED.** Run STRUT (both ends touch metal), DRESS (all islands reach the hull), CROSS (no unintended mesh crossings), weapon-slot and clearance checks on those row sources, then prove camera 26 per row. Check Harrow tube clearance at the agreed cap. Carry the old C10 CROSS findings into the published C10 fit check to see which still reproduce, without charging C10 to the 21. Never run the pinned old batch separately. [Old launcher checklist](../../opus/pc/2460/OPUS2460_REBAKE.bat) · [R511 merge](https://github.com/rcbailey12/voidsworn/pull/2578)

## Only the remaining work

- **Mounts. OBSERVED.** The loaded Vigil has four port battery points, four starboard battery points and a bow lance point, with no turret turn nodes. The gun-cruiser and lancer variants reuse this scene but have different weapon slots. D20_23 has its forward null-lance point, with no turn node. Its guard variant has a separate sentinel mount and turn node. H10_23 has four turn nodes. **INFERRED.** The Sunward guns lead must check Vigil articulation against the parent and both reused variant loadouts. The Eclipse guns lead must resolve the D20_23 Flare mount against its own loadout, not copy the guard turret. A point count alone is not an arc or motion pass. Keep #1681's Iron Mandate fit, bow and relief proof under its existing owner. [Godot loadouts](../../../godot/rules/data/tables.json)
- **Source normal/ORM and map bands. OBSERVED.** Nineteen manifest rows use JPEG normal or ORM bytes. Ten are staying production rows: H4_11, C13s_23, C14s_23, C15s_23, C16s_23, C19_51, voidsworn_SF3, voidsworn_SB4, hegemony_HF1D and corsair_KB1CC. Five are the outgoing Sunward/Directorate builds, three are retained legacy craft, and O1_37 is the explicit exception. The nine active wings have 2048 main maps today, not the 1024 target. V1b_r_23, H4_11, C19_51 and B16_23 have 2048 instead of 4096. The outgoing V17_37 and V18_51 mix 2048/4096. For 39 planned or published recipe rows, 23 have four local Stage 5 PNGs beside an exact matching export, three have only three there, and 13 have no matching local export tying their source bytes to today. The ledger lists each. **INFERRED.** #1908 gets the lossless bytes and correct bands in each owning build. Save the four source maps or their validation receipt before export, check the GLB after export, and credit the same job once. Leave the teaching exception alone. If a legacy helper actually draws for a release, align it or replace its binding before that faction's promotion.
- **New finish. INFERRED.** #1778 owns integrated production, following the pilot decision and the #2651 successor to #2668. R526 keeps each faction on today's finish until its complete load set passes. The installed 8K scenes are shadowed, not six production jobs. Keep them in package readback so an accidental binding switch cannot bring their old finish back. Keep the T2 and debris caches while #2486 owns the neutral station, and record shared hulk, beacon and O1 fallback uses with the package owner. Do not infer authoring approval from a hash or add otherwise unused station kinds as fleet jobs. [Finish pilot handoff](https://github.com/rcbailey12/voidsworn/issues/2651)

## Handoff

#1362 gets the same scene list for shared hulk and prop inputs. #1908 gets the source-byte and band columns. The #2714 rollout and package owner get the entire dated ledger, including the live versus manifest comparison, retained fallbacks, and the five missing replacement installs. No shared-build file, publish metadata, queue entry or GitHub state was changed by this audit.

Refs #2733, #1778, #2714.

