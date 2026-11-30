# Half-done upgrades: consistency audit (Nov 29 2026)

Asked by Ryan, Nov 29 2026 21:38 UTC: "find any other areas like that where we have half fixed the issue and there's not
consistency? Ships, effects, sounds, UI, whatever". The model is the Nov 29 sound audit (issue 2366).

Read-only audit of main at 5057ee6d. Model: Opus 5.5, low effort (a fast sweep of the data files, not a picture review).
Nothing here was checked in game or in pictures; every line names the file it came from. Items marked KNOWN are already
on the board or in the post-playtest plan (R465 deferral list, PR 2328 plan); they are listed so nothing is filed twice.

Effort is in agent runs. "Before" means before the playtest exe; "after" means the post-playtest plan.

## Ranked list

Dispositions updated Nov 29 23:55 UTC against main d32c0433: rows 1 and 5 are no longer jobs to dispatch.

| # | What is mixed | Where (evidence) | Status | Runs | When | Pick |
|---|---|---|---|---|---|---|
| 1 | The per-region battle colour grade Ryan approved is switched off in the game. All six Wave C post effects (colour grade, kill-cam depth of field, reflections, lensing, shockwave, scorch decals) only run when an env switch is set to 1, and nothing sets it. | `godot/render/look.gd:314` `post_fx_enabled` needs `VS_BATTLE_<FLAG>=1`; used at `look.gd:337` (LUT), `battle.gd:487-489`, `world.gd:272`, `board.gd:1317`, `flagship_podium.gd:143`. FINDINGS R462: Ryan "the new version is fine, good to go", "The per-region battle colour grade ... stays". | DONE: PR 2374 (issue 2368) turned the grade on by default in Forward+; test and docs follow-up is issue 2379 | 0 | Before | Turn the colour grade on by default (only what Ryan approved). Leave the other five off until a picture and frame-time pass after the playtest. |
| 2 | Battle music: fights against Sunward, Chorus and Glasswright play the new matched calm-to-full score; fights against the Directorate, Hullbreakers and Eclipse, the map and boss fights still play the old free-library tracks. | `godot/music/stem_pairs.json` pairs only voidsworn, chorus, ithar; `music_player.gd:269-274` falls back to `music.json` tracks; boss skips the pair. | NEW (no issue; Audio V2 1752 closed) | 2 to 3 plus paid generation and Ryan's listening pick | After | Queue one music wave for the other three factions plus boss and map, same pattern as the Glasswright and Chorus tests. Do not hold the exe. |
| 3 | Deaths look different for all six factions (R367, built), but only the Chorus and Glasswrights sound different. Directorate, Hullbreaker and Eclipse deaths play the shared metal sounds for tail, vent, run, debris cool, hulk vent and the small and large booms. Shield hits sound the same for all six; shield break has only a Glasswright variant. | `godot/audio/cues.json` variants: death_tail, death_vent, death_run, chunk_cool, hulk_vent, boom_s, boom_l = chorus and ithar only; `shield` has none although `sfx.gd:991` passes the faction. | NEW (2366 run 1 does not list these) | 0 to 1 (add rows to 2366) | After (staging can start now) | Add Directorate (arc), Hullbreaker (patch) and Eclipse (obsidian) death rows and per-faction shield hit rows to 2366 before it runs. |
| 4 | Admiral portraits are three styles. 12 of 24 admirals have the new Codex paintings Ryan approved Nov 26; Mott and Vesh (Hullbreakers) keep the old R68 paintings; Thorne and Mirelle (Glasswrights) keep the Nov 19 Loom crops; 8 admirals (Hark, Thale, Vorn, Reyes, Red Undertow, Voice of the Deep, Umbra Vessane, Seveth) have no painting and show their crest. | `godot/portraits/index.json` notes; `ADMIRALS` in `godot/rules/data/tables.json`. | NEW (1897 closed) | 1 to 2 Codex image runs plus Ryan's pick | After (unsure which of the 8 a new player can pick early) | One Codex run draws the 8 missing and redraws the 4 older ones in the approved style. |
| 5 | Living-ship idle motion (one small motion per faction, R411 P3c) is built and merged but off by default, "until Ryan picks from the Pick Sheet". He has not been shown it. | `godot/fx/fx_idle.gd:62-67` (`rendering/effects/idle_motion` default false). Merged PR 1959; issue 1685 closed. | DEFERRED by R474 (Ryan Nov 29 22:56 UTC saw the clips: too small to read); off for the playtest, redone in the Ship exteriors plan Wave 4, no fleet timing until then (PR 2377). Earlier note: Artoo, PR 2367: six picture sheets already exist (relay out_20261125_125229_13454), but the paired fleet frame-time test stopped on placeholder carriers, so the cost of turning it on was never measured. | 1 (rerun the off/on fleet comparison on installed hulls) | Before if Ryan likes the saved sheets and the frame time passes, else after | Show Ryan the saved sheets; rerun only the fleet comparison; turn it on if both pass. |
| 6 | The Directorate's battleship and flagship are new builds, but its Picket, Cordon and Vanguard escorts, the ships players meet most, are still old hulls. Vanguard's approved paint has no owner. | `docs/ship_pipeline/FLEET.md` (H7_23, H8_23, H9_23 "old hull in game"); enemy groups in `battle.gd:715`. | KNOWN: 1412, PR 1725 (red, PC out of memory), deferred by R465 | 3 to 5 | After | Keep as planned; give the Vanguard paint an owner in the Ship exteriors tracker. |
| 7 | Two ships lag their own fleet's accepted look: the Glasswright flagship I8_37 still shows "Pending: match the 1415 palette and relief", and the Chorus Spitter B20_11 still shows "Pending: armour almost everywhere (R374)". | `FLEET.md` rows I8_37 and B20_11. | KNOWN-ish: 1682 closed; B20_11 inside deferred 1291. I8_37 may already match after the shared Glasswright fix (PR 1786); unsure. | 1 picture check, then 1 to 2 | After | One in-game picture of each beside a sibling; file a fix only if it still looks off. |
| 8 | Vigil (Sunward cruiser) and Flare (Eclipse destroyer) have fixed guns while their sister ships' turrets turn to aim. | `godot/assets/ships/manifest.json` turrets 0 on V16_37 and D20_23; plan row 57. | KNOWN in plan (PR 2328 row 57), issue not filed | 1 each | After | Board files the issue the plan names. |
| 9 | 19 installed ships still carry lossy JPG normal and ORM maps; only the Chorus and Glasswright paint stacks use the calibrated battle-light look. | Manifest: all six Hullbreaker hulls, H4_11, H7-H9, O1, V17, V18, shared S1/S2 craft and four faction craft. | KNOWN: 1908, 1778 (Ship exteriors plan) | per plan | After | As planned. |
| 10 | Sunward battleship (Bastion) and carrier (Hearth) are old hulls; players who unlock the Cathedral and Reliquary meet them. | `FLEET.md` V17_37, V18_51; `campaign.gd:2344-2345`. | KNOWN: concepts picked Nov 29 (PR 1163), builds post-playtest | per plan | After | As planned. |
| 11 | Older pieces left around new ones: shared old strike-craft hulls and code-shaped torpedoes, graveyard debris still from the old wreck kit, today's sky kept after Sky V2 was rejected. | `FLEET.md` S1_51, S2_23, B23_51; `godot/world/wreckage/kit.json:34`. | KNOWN: 1943, 1362, cinematic sky job | per plan | After | As planned. |
| 12 | Small tidy-ups: (a) two recorded sounds are never played, shield raise (`shd_raise`) and asteroid scrape (`evt_asteroid_scrape`); (b) three fonts no screen uses still ship and sit in Credits (Oxanium, Chakra Petch, Barlow Semi Condensed; `orders_kit.gd:40-48`, `brand.gd:5`); (c) RULEBOOK 6.10 still says the Crusade, Directorate and Hullbreaker deaths "follow", but all five metal deaths are built (`faction_looks.json` death styles drumbeat, arc, patch); (d) only Eclipse's three named variants have their own models, the other 17 reuse the base hull (`hull_table.gd`, manifest). | as listed | NEW | 1 total for a to c | (a) with 2366; (b), (c) any time; (d) after | Fold (a) into 2366; one small docs and cleanup run for (b) and (c); (d) is a design question for the playtest notes, not a fix. |

## Checked and found consistent

- UI fonts and widgets: every screen builds from Brand, orders_kit or glass_shell; no stray default fonts (R436 landed).
- AAA UI picks R453: ship state plates, shipyard, comms, after-action report all merged (2079 to 2082 closed with PRs).
- Faction names in player text: no old display names found in story, campaign or rules data.
- Story arcs: all six factions have a full arc file.
- Wounds V2 and the Ship Look V2 switch are on by default; faction deaths, interiors, wound kinds and damage glow exist for all six.
- AAA effects builds A to G (2042 to 2048) and the nova cannon are on the shared effects path.
- Every faction weapon already fires its own recorded sound (2366 owns the rest).

## Not checked

- Anything that needs the PC: the installed glb files, in-game pictures, frame times.
- Text sizes on each screen at Larger UI scale (needs captures).
