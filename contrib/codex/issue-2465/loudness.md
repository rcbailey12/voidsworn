# Issue 2465 weapon loudness

Corona arc reads as the heavier shot on the meter. Every nominal arc take is at least **4.0 LU** above every nominal Lance array take. Run 1 gave both the same -26.5 LUFS target. The arc now adds a stronger and longer low body from a recorded keeper.

| Shot | Target LUFS | Measured LUFS | Low layer relative to strongest source layer | Low layer window |
| --- | ---: | --- | ---: | ---: |
| Corona arc | -23.0 | -23.0 to -23.0 | 44% | 0.56 s |
| Lance array | -27.0 | -27.0 to -27.0 | 14% | 0.22 s |
| Flak battery | -30.0 | -30.0 to -30.0 | 0% | 0 s |
| Scatter gun (per shot) | -30.0 | -30.0 to -30.0 | 0% | 0 s |

Weapon loudness PASS. 299 takes across 73 cue routes, 769 take/profile pairs across 188 profiles. 0 failures, worst error 2.6 LU, highest peak -1.0 dBTP.

Per-shot weight reads kind, damage and role from Godot's weapon data. Contact weight also uses graze, solid, heavy or kill. Rated shot count only adds weight to the shared salvo tail. The heaviest rated salvo among the first four shots that actually start sets the tail weight and gain. Ties keep the higher tail gain. Different weapons still share the overlap count and thinning when they are in the same cue group. Six mix bands keep the lightest fire target at -30 LUFS and let the top tier reach -23 LUFS. Shields and follow-through sit lower. Named fire routes use the actual weapon band. Shared fire and contact routes are checked at each supported band. The wider visual weight change is deferred to PR 2461 after PR 2357.

Dry mono renders use the runtime cue profiles, per-take trims, layer delays, pitch rates and low body, at Volume 0.8 and Effects 1.0. The meter pads clips shorter than 400 ms to one integration window. FFmpeg EBU R128 checks nominal pitch and both jitter extremes against 3 LU and -1 dBTP limits. Reverb, camera distance, twin-barrel gains, grazes, salvo thinning and deliberately quiet companion hits still apply in battle. Charges, interceptions, death, UI and ambience are outside the fire and contact pass. Four choices stay, with pitch reprises for short sets and no immediate repeat.

Main-drive burns use a dedicated engines bus and a separate 24-voice allowance. Hit ducking and one-shot voice limits do not reach the loops. Turns in place and one-hex slides play one thruster puff with no drive loop, as before. The recorded Gate 3 drive alternates with existing licensed engine takes for every faction. Hull size, faction pitch and camera distance still shape the drive loop. Faction-specific new recordings are staged for Wave H only.

## Run 5 verification

- A standalone hull hit with no weapon ID keeps the target's material cue. Heavy uses 16.5 force (1.50 times fallback) and kill uses 23.1 (2.10 times fallback). Before the fix both used 16.5. A heavy shield block now passes 16.5 into the mix instead of omitting its weight. Both land in band 2 today, so the check asserts the force itself. Grazes and shield breaks still use their own cues.
- Torpedo accents went from 1.60 to at most 1.12 times the base drawn size for the small S11 tubes (R504). Plain rounds, sound weight and hit weight are unchanged.
- The headless standalone-hit and torpedo flight checks passed. The latter checked 27 rounds across all three torpedo looks. The audio check passed and verified playing drive loops across 36 faction and ship-class combinations in cinematic mode, plus brisk and segments for the Sunward frigate. No GPU capture or real-hull fit check ran on this code-only lane.
- The loudness rerun reproduced every row below. No cue mix data changed.
- `node contrib/opus/tools/run_all_checks.js` finished with 134 pass rows, one known findings row, five platform skips and one failure. Windows denied a temporary checkout rename in `runner_job_tests`. An isolated retry passed all 84 groups.

## Reproduce

`node godot/audio/test/weapon_loudness.js`. Add `--report <path>` to save a fresh measurement table. FFmpeg must be on PATH or in `FFMPEG_EXE`. Set `GODOT_EXE` if the console executable is not in the PC bundle or on PATH. `--write-mix` rebuilds trims after cue or rules changes.

| Cue | Weight band | Target LUFS | Nominal LUFS per take | Worst error LU | Highest dBTP |
| --- | ---: | ---: | --- | ---: | ---: |
| gun_flak | 0 | -30.0 | -30.0, -30.0, -30.0, -30.0 | 0.7 | -4.4 |
| gun_flak / voidsworn.flak | 0 | -30.0 | -30.0, -30.0, -30.0, -30.0 | 1.7 | -12.5 |
| gun_flak / corsair.flak | 0 | -30.0 | -30.0, -30.0, -30.0, -30.0 | 1.7 | -12.5 |
| gun_flak / hegemony.flak | 0 | -30.0 | -30.0, -30.0, -30.0, -30.0 | 2.4 | -9.8 |
| gun_flak / chorus.spores | 0 | -30.0 | -30.0, -30.0, -30.0, -30.0 | 0.4 | -11.3 |
| gun_flak / deathless.gsentry | 0 | -30.0 | -30.4, -30.5, -30.9, -30.4 | 1.2 | -1.2 |
| gun_flak / deathless.flak | 0 | -30.0 | -30.0, -30.0, -30.0, -30.0 | 1.0 | -10.5 |
| gun_flak / ithar.flak | 0 | -30.0 | -30.0, -30.0, -30.0, -30.0 | 2.4 | -13.2 |
| gun_glob | 2 | -28.0 | -29.3, -28.0, -28.0, -28.0 | 2.0 | -1.2 |
| gun_las | 0 | -30.0 | -30.0, -30.0, -30.0, -30.0, -30.0 | 1.1 | -9.9 |
| gun_las | 1 | -29.0 | -29.0, -29.0, -29.0, -29.0, -29.0 | 1.1 | -8.9 |
| gun_las / voidsworn.autocannon | 0 | -30.0 | -30.0, -30.0, -30.0, -30.0 | 2.0 | -11.3 |
| gun_las / voidsworn.turret | 1 | -29.0 | -29.0, -29.0, -29.0, -29.0 | 2.5 | -7.6 |
| gun_needle | 0 | -30.0 | -30.0, -30.0, -30.0, -30.0, -30.0 | 0.2 | -8.9 |
| gun_needle | 1 | -29.0 | -29.0, -29.0, -29.0, -29.0, -29.0 | 0.2 | -7.9 |
| gun_needle / ithar.shard | 1 | -29.0 | -29.0, -29.0, -29.0, -29.0 | 0.8 | -10.7 |
| gun_needle / ithar.turret | 1 | -29.0 | -29.0, -29.0, -29.0, -29.0 | 0.9 | -10.2 |
| gun_plasma | 0 | -30.0 | -30.0, -30.0, -30.0, -30.0, -30.0 | 1.1 | -14.0 |
| gun_plasma | 1 | -29.0 | -29.0, -29.0, -29.0, -29.0, -29.0 | 1.1 | -13.0 |
| gun_plasma / hegemony.laser | 1 | -29.0 | -29.0, -29.0, -29.0, -29.0 | 0.8 | -9.2 |
| gun_plasma / hegemony.turbo | 1 | -29.0 | -29.0, -29.0, -29.0, -29.0 | 0.4 | -13.4 |
| gun_plasma / hegemony.hturbo | 1 | -29.0 | -29.0, -29.0, -29.0, -29.0 | 0.5 | -13.4 |
| gun_rail | 1 | -29.0 | -29.0, -29.0, -29.7, -29.0 | 0.7 | -7.6 |
| gun_rail | 3 | -27.0 | -27.0, -27.0, -27.6, -27.0 | 0.6 | -5.7 |
| gun_rail / deathless.gauss | 1 | -29.0 | -29.0, -29.0, -29.0, -29.0 | 0.8 | -12.1 |
| gun_shell | 0 | -30.0 | -30.0, -30.0, -30.0, -30.0 | 0.9 | -8.2 |
| gun_shell | 1 | -29.0 | -29.0, -29.0, -29.0, -29.0 | 0.9 | -7.2 |
| gun_shell / voidsworn.hbattery | 1 | -29.0 | -29.0, -29.0, -29.0, -29.0 | 0.9 | -12.9 |
| gun_shell / voidsworn.battery | 1 | -29.0 | -29.0, -29.0, -29.0, -29.0 | 0.6 | -13.0 |
| gun_spine | 2 | -28.0 | -28.0, -28.0, -28.0, -28.0 | 2.1 | -3.6 |
| gun_spine / chorus.bioplasma | 2 | -28.0 | -28.0, -28.0, -28.0, -28.0 | 0.7 | -5.8 |
| gun_spine / chorus.tendril | 2 | -28.0 | -28.0, -28.0, -28.0, -28.0 | 1.5 | -4.8 |
| gun_sq | 0 | -30.0 | -30.0, -30.0, -30.0, -30.0, -30.0 | 0.4 | -8.7 |
| gun_sq | 2 | -28.0 | -28.0, -28.0, -28.0, -28.1, -28.0 | 0.4 | -6.7 |
| gun_sq / guns | 0 | -30.0 | -30.0, -30.0, -30.0, -30.0 | 1.1 | -13.5 |
| gun_sq / bombs | 2 | -28.0 | -28.0, -28.0, -28.0, -28.0 | 2.6 | -11.3 |
| gun_sq / chorus.sporeb | 2 | -28.0 | -28.0, -28.0, -28.0, -28.0 | 1.3 | -3.8 |
| gun_tracer | 0 | -30.0 | -30.0, -30.0, -30.0, -30.0 | 0.8 | -1.8 |
| gun_tracer | 1 | -29.0 | -29.0, -29.4, -29.0, -29.0 | 1.0 | -1.1 |
| gun_tracer / corsair.autocannon | 0 | -30.0 | -30.0, -30.0, -30.0, -30.0 | 2.6 | -7.0 |
| gun_tracer / corsair.turret | 1 | -29.0 | -29.0, -29.0, -29.0, -29.0 | 2.6 | -6.0 |
| gun_tracer / corsair.scatter | 0 | -30.0 | -30.0, -30.0, -30.0, -30.0 | 0.8 | -16.0 |
| hit | 0 | -30.0 | -30.0, -30.0, -30.0, -30.0 | 0.5 | -10.7 |
| hit | 1 | -29.0 | -29.0, -29.0, -29.0, -29.0 | 0.5 | -9.7 |
| hit | 2 | -28.0 | -28.0, -28.0, -28.0, -28.0 | 0.5 | -8.7 |
| hit | 3 | -27.0 | -27.0, -27.0, -27.0, -27.0 | 0.6 | -7.7 |
| hit | 4 | -25.0 | -25.0, -25.0, -25.0, -25.0 | 1.6 | -6.0 |
| hit | 5 | -23.0 | -23.0, -23.0, -23.0, -23.0 | 1.2 | -4.0 |
| hit_acid | 0 | -30.0 | -30.0, -30.0, -30.0, -30.0 | 0.8 | -11.2 |
| hit_acid | 1 | -29.0 | -29.0, -29.0, -29.0, -29.0 | 0.8 | -10.2 |
| hit_acid | 2 | -28.0 | -28.0, -28.0, -28.0, -28.0 | 0.8 | -9.2 |
| hit_acid | 3 | -27.0 | -27.0, -27.0, -27.0, -27.0 | 0.9 | -8.3 |
| hit_acid | 4 | -25.0 | -25.0, -25.0, -25.0, -25.0 | 0.9 | -6.8 |
| hit_acid | 5 | -23.0 | -23.0, -23.0, -23.0, -23.0 | 0.3 | -4.2 |
| hit_acid / chorus.tendril | 0 | -30.0 | -30.0, -30.0, -30.0, -30.0 | 0.7 | -10.1 |
| hit_acid / chorus.tendril | 1 | -29.0 | -29.0, -29.0, -29.0, -29.0 | 0.7 | -9.1 |
| hit_acid / chorus.tendril | 2 | -28.0 | -28.0, -28.0, -28.0, -28.0 | 0.7 | -8.1 |
| hit_acid / chorus.tendril | 3 | -27.0 | -27.0, -27.0, -27.0, -27.0 | 0.6 | -7.2 |
| hit_acid / chorus.tendril | 4 | -25.0 | -25.0, -25.0, -25.0, -25.0 | 0.6 | -5.4 |
| hit_acid / chorus.tendril | 5 | -23.0 | -23.0, -23.0, -23.0, -23.0 | 0.6 | -3.0 |
| hit_glass | 0 | -30.0 | -30.0, -30.0, -30.0, -30.0 | 0.4 | -6.3 |
| hit_glass | 1 | -29.0 | -29.0, -29.0, -29.0, -29.0 | 0.4 | -5.3 |
| hit_glass | 2 | -28.0 | -28.0, -28.0, -28.0, -28.0 | 0.4 | -4.3 |
| hit_glass | 3 | -27.0 | -27.0, -27.0, -27.0, -27.0 | 0.5 | -3.4 |
| hit_glass | 4 | -25.0 | -25.0, -25.0, -25.0, -25.0 | 0.5 | -1.6 |
| hit_glass | 5 | -23.0 | -23.0, -23.0, -23.0, -23.0 | 1.1 | -1.3 |
| hit_heavy | 0 | -30.0 | -30.0, -30.0, -30.0, -30.0 | 0.4 | -8.7 |
| hit_heavy | 1 | -29.0 | -29.0, -29.0, -29.0, -29.0 | 0.4 | -7.7 |
| hit_heavy | 2 | -28.0 | -28.0, -28.0, -28.0, -28.0 | 0.4 | -6.7 |
| hit_heavy | 3 | -27.0 | -27.0, -27.0, -27.0, -27.0 | 0.4 | -5.7 |
| hit_heavy | 4 | -25.0 | -25.5, -25.0, -25.5, -25.5 | 0.9 | -3.3 |
| hit_heavy | 5 | -23.0 | -23.0, -23.0, -23.0, -23.0 | 0.5 | -1.6 |
| hit_heavy / chorus | 0 | -30.0 | -30.7, -30.0, -30.0, -30.7 | 0.7 | -5.9 |
| hit_heavy / chorus | 1 | -29.0 | -29.7, -29.0, -29.0, -29.7 | 0.7 | -4.9 |
| hit_heavy / chorus | 2 | -28.0 | -28.7, -28.0, -28.0, -28.7 | 0.7 | -3.9 |
| hit_heavy / chorus | 3 | -27.0 | -27.6, -27.0, -27.0, -27.8 | 0.8 | -2.8 |
| hit_heavy / chorus | 4 | -25.0 | -25.6, -25.0, -25.0, -25.7 | 0.7 | -1.0 |
| hit_heavy / chorus | 5 | -23.0 | -24.2, -23.0, -23.0, -23.0 | 1.7 | -1.1 |
| hit_heavy / ithar | 0 | -30.0 | -30.0, -30.0, -30.0, -30.0 | 0.5 | -8.5 |
| hit_heavy / ithar | 1 | -29.0 | -29.0, -29.0, -29.0, -29.0 | 0.5 | -7.5 |
| hit_heavy / ithar | 2 | -28.0 | -28.0, -28.0, -28.0, -28.0 | 0.5 | -6.4 |
| hit_heavy / ithar | 3 | -27.0 | -27.0, -27.0, -27.0, -27.0 | 0.4 | -5.5 |
| hit_heavy / ithar | 4 | -25.0 | -25.0, -25.0, -25.0, -25.0 | 0.4 | -3.6 |
| hit_heavy / ithar | 5 | -23.0 | -23.0, -23.0, -23.0, -23.0 | 0.8 | -2.4 |
| hit_ion | 0 | -30.0 | -30.0, -30.0, -30.0, -30.0 | 0.9 | -12.3 |
| hit_ion | 1 | -29.0 | -29.0, -29.0, -29.0, -29.0 | 0.9 | -11.3 |
| hit_ion | 2 | -28.0 | -28.0, -28.0, -28.0, -28.0 | 0.9 | -10.0 |
| hit_ion | 3 | -27.0 | -27.0, -27.0, -27.0, -27.0 | 1.0 | -8.8 |
| hit_ion | 4 | -25.0 | -25.0, -25.0, -25.0, -25.0 | 1.1 | -6.8 |
| hit_ion | 5 | -23.0 | -23.0, -23.0, -23.0, -23.0 | 1.3 | -3.8 |
| hit_las | 0 | -30.0 | -30.0, -30.0, -30.0, -30.0 | 2.1 | -10.1 |
| hit_las | 1 | -29.0 | -29.0, -29.0, -29.0, -29.0 | 2.1 | -9.1 |
| hit_las | 2 | -28.0 | -28.0, -28.0, -28.0, -28.0 | 2.0 | -8.2 |
| hit_las | 3 | -27.0 | -27.0, -27.0, -27.0, -27.0 | 1.9 | -7.3 |
| hit_las | 4 | -25.0 | -25.0, -25.0, -25.0, -25.0 | 1.7 | -5.9 |
| hit_las | 5 | -23.0 | -23.0, -23.0, -23.0, -23.0 | 0.4 | -5.6 |
| hit_obsidian | 0 | -30.0 | -30.0, -30.0, -30.0, -30.0 | 0.4 | -6.5 |
| hit_obsidian | 1 | -29.0 | -29.0, -29.0, -29.0, -29.0 | 0.4 | -5.5 |
| hit_obsidian | 2 | -28.0 | -28.0, -28.0, -28.0, -28.0 | 0.4 | -4.5 |
| hit_obsidian | 3 | -27.0 | -27.0, -27.0, -27.0, -27.0 | 0.5 | -3.8 |
| hit_obsidian | 4 | -25.0 | -25.0, -25.0, -25.0, -25.0 | 0.6 | -1.2 |
| hit_obsidian | 5 | -23.0 | -23.0, -23.5, -23.0, -23.4 | 0.9 | -1.0 |
| hit_plasma | 0 | -30.0 | -30.0, -30.0, -30.0, -30.0 | 1.6 | -9.8 |
| hit_plasma | 1 | -29.0 | -29.0, -29.0, -29.0, -29.0 | 1.6 | -8.8 |
| hit_plasma | 2 | -28.0 | -28.0, -28.0, -28.0, -28.0 | 1.6 | -7.9 |
| hit_plasma | 3 | -27.0 | -27.0, -27.0, -27.0, -27.0 | 1.7 | -7.0 |
| hit_plasma | 4 | -25.0 | -25.0, -25.0, -25.0, -25.0 | 0.9 | -5.6 |
| hit_plasma | 5 | -23.0 | -23.0, -23.0, -23.0, -23.0 | 1.1 | -3.2 |
| hit_rail | 0 | -30.0 | -30.0, -30.0, -30.0, -30.0 | 0.8 | -14.4 |
| hit_rail | 1 | -29.0 | -29.0, -29.0, -29.0, -29.0 | 0.8 | -13.4 |
| hit_rail | 2 | -28.0 | -28.0, -28.0, -28.0, -28.0 | 0.8 | -12.1 |
| hit_rail | 3 | -27.0 | -27.0, -27.0, -27.0, -27.0 | 0.6 | -10.0 |
| hit_rail | 4 | -25.0 | -25.0, -25.0, -25.0, -25.0 | 0.7 | -7.2 |
| hit_rail | 5 | -23.0 | -23.0, -23.0, -23.0, -23.0 | 1.1 | -4.3 |
| hit_thorn_crumble | 0 | -36.0 | -36.0, -36.0, -36.0, -36.0 | 0.4 | -11.2 |
| hit_thorn_crumble | 1 | -35.0 | -35.0, -35.0, -35.0, -35.0 | 0.4 | -10.2 |
| hit_thorn_crumble | 2 | -34.0 | -34.0, -34.0, -34.0, -34.0 | 0.4 | -9.2 |
| hit_thorn_crumble | 3 | -33.0 | -33.0, -33.0, -33.0, -33.0 | 0.4 | -8.2 |
| hit_thorn_crumble | 4 | -31.0 | -31.0, -31.0, -31.0, -31.0 | 0.4 | -6.2 |
| hit_thorn_crumble | 5 | -29.0 | -29.0, -29.0, -29.0, -29.0 | 0.4 | -4.2 |
| hit_wet | 0 | -30.0 | -30.0, -30.0, -30.0, -30.0 | 1.3 | -5.9 |
| hit_wet | 1 | -29.0 | -29.0, -29.0, -29.0, -29.0 | 1.3 | -4.9 |
| hit_wet | 2 | -28.0 | -28.0, -28.0, -28.0, -28.0 | 1.3 | -3.9 |
| hit_wet | 3 | -27.0 | -27.0, -27.0, -27.0, -27.0 | 1.2 | -3.1 |
| hit_wet | 4 | -25.0 | -25.0, -25.0, -25.0, -25.0 | 0.9 | -2.1 |
| hit_wet | 5 | -23.0 | -23.0, -23.0, -23.0, -23.0 | 0.5 | -2.2 |
| lance | 2 | -28.0 | -28.0, -28.0, -28.0, -28.0, -28.8 | 0.8 | -7.0 |
| lance | 3 | -27.0 | -27.0, -27.0, -27.0, -27.0, -27.8 | 0.8 | -5.9 |
| lance | 5 | -23.0 | -23.0, -23.0, -23.0, -23.0, -23.0 | 1.0 | -2.7 |
| lance / voidsworn.lance | 3 | -27.0 | -27.0, -27.0, -27.0, -27.0 | 0.5 | -12.7 |
| lance_choir | 2 | -28.0 | -28.0, -27.9, -28.0, -28.0, -28.0 | 2.5 | -3.1 |
| lance_choir | 3 | -27.0 | -27.0, -27.0, -27.0, -27.0, -27.0 | 0.4 | -2.3 |
| lance_choir | 5 | -23.0 | -24.5, -24.7, -23.9, -24.4, -24.7 | 2.5 | -1.1 |
| lance_choir / ithar.pulsar | 2 | -28.0 | -28.0, -28.0, -28.0, -28.0 | 0.7 | -13.3 |
| lance_dark | 2 | -28.0 | -28.0, -28.0, -28.6, -28.3, -28.3 | 0.6 | -6.2 |
| lance_dark | 3 | -27.0 | -27.0, -27.0, -27.5, -27.3, -27.0 | 0.5 | -5.3 |
| lance_dark | 5 | -23.0 | -23.3, -23.3, -23.5, -23.0, -23.0 | 0.7 | -2.4 |
| lance_dark / deathless.nlance | 3 | -27.0 | -27.0, -27.0, -27.0, -27.0 | 0.3 | -14.9 |
| lance_dark / deathless.doom | 5 | -23.0 | -23.0, -23.0, -23.0, -23.0 | 0.4 | -8.8 |
| lance_ion | 2 | -28.0 | -28.0, -28.0, -28.0, -28.0 | 0.8 | -11.0 |
| lance_ion | 3 | -27.0 | -27.0, -27.0, -27.0, -27.0 | 0.8 | -9.9 |
| lance_ion | 5 | -23.0 | -23.0, -23.0, -23.0, -23.0 | 0.6 | -5.5 |
| lance_ion / hegemony.ion | 2 | -28.0 | -28.0, -28.0, -28.0, -28.0 | 0.3 | -10.8 |
| patter_hull | 0 | -36.0 | -36.0, -36.0, -36.0, -36.0 | 0.3 | -22.5 |
| patter_hull | 1 | -35.0 | -35.0, -35.0, -35.0, -35.0 | 0.3 | -21.5 |
| patter_hull | 2 | -34.0 | -34.0, -34.0, -34.0, -34.0 | 0.3 | -20.5 |
| patter_hull | 3 | -33.0 | -33.0, -33.0, -33.0, -33.0 | 0.3 | -19.5 |
| patter_hull | 4 | -31.0 | -31.0, -31.0, -31.0, -31.0 | 0.3 | -17.5 |
| patter_hull | 5 | -29.0 | -29.0, -29.0, -29.0, -29.0 | 0.3 | -15.5 |
| patter_shield | 0 | -36.0 | -37.1, -37.1, -36.0, -37.1 | 1.4 | -16.6 |
| patter_shield | 1 | -35.0 | -36.1, -36.1, -35.0, -36.1 | 1.4 | -15.6 |
| patter_shield | 2 | -34.0 | -35.1, -35.1, -34.0, -35.1 | 1.4 | -14.6 |
| patter_shield | 3 | -33.0 | -34.1, -34.1, -33.0, -34.1 | 1.4 | -13.6 |
| patter_shield | 4 | -31.0 | -32.1, -32.1, -31.0, -32.1 | 1.4 | -11.6 |
| patter_shield | 5 | -29.0 | -30.1, -30.1, -29.0, -30.1 | 1.4 | -9.6 |
| salvo_tail | 0 | -36.0 | -36.0, -36.0, -36.0, -36.0 | 0.9 | -16.0 |
| salvo_tail | 1 | -35.0 | -35.0, -35.0, -35.0, -35.0 | 0.9 | -15.0 |
| salvo_tail | 2 | -34.0 | -34.0, -34.0, -34.0, -34.0 | 0.9 | -14.0 |
| salvo_tail | 3 | -33.0 | -33.0, -33.0, -33.0, -33.0 | 0.9 | -13.0 |
| salvo_tail | 4 | -31.0 | -31.0, -31.0, -31.0, -31.0 | 0.9 | -11.0 |
| salvo_tail | 5 | -29.0 | -29.0, -29.0, -29.0, -29.0 | 0.9 | -9.0 |
| shield | 0 | -33.0 | -33.0, -33.0, -33.0, -33.0 | 1.1 | -16.6 |
| shield | 1 | -32.0 | -32.0, -32.0, -32.0, -32.0 | 1.1 | -15.6 |
| shield | 2 | -31.0 | -31.0, -31.0, -31.0, -31.0 | 1.1 | -14.6 |
| shield | 3 | -30.0 | -30.0, -30.0, -30.0, -30.0 | 1.0 | -13.0 |
| shield | 4 | -28.0 | -28.0, -28.0, -28.0, -28.0 | 1.0 | -10.7 |
| shield | 5 | -26.0 | -26.0, -26.0, -26.0, -26.0 | 1.0 | -8.5 |
| shield_break | 0 | -30.0 | -30.0, -30.0, -30.0, -30.0 | 0.3 | -13.3 |
| shield_break | 1 | -29.0 | -29.0, -29.0, -29.0, -29.0 | 0.3 | -12.3 |
| shield_break | 2 | -28.0 | -28.0, -28.0, -28.0, -28.0 | 0.3 | -11.2 |
| shield_break | 3 | -27.0 | -27.0, -27.0, -27.0, -27.0 | 0.3 | -10.1 |
| shield_break | 4 | -25.0 | -25.0, -25.0, -25.0, -25.0 | 0.3 | -7.8 |
| shield_break | 5 | -23.0 | -23.0, -23.0, -23.0, -23.0 | 0.4 | -5.6 |
| shield_break / ithar | 0 | -30.0 | -30.0, -30.0, -30.0, -30.0 | 0.6 | -15.1 |
| shield_break / ithar | 1 | -29.0 | -29.0, -29.0, -29.0, -29.0 | 0.6 | -14.1 |
| shield_break / ithar | 2 | -28.0 | -28.0, -28.0, -28.0, -28.0 | 0.6 | -13.1 |
| shield_break / ithar | 3 | -27.0 | -27.0, -27.0, -27.0, -27.0 | 0.5 | -12.0 |
| shield_break / ithar | 4 | -25.0 | -25.0, -25.0, -25.0, -25.0 | 0.5 | -9.7 |
| shield_break / ithar | 5 | -23.0 | -23.0, -23.0, -23.0, -23.0 | 0.6 | -7.5 |
| torp | 5 | -23.0 | -23.0, -23.0, -23.0, -23.0 | 0.2 | -4.9 |
| torp_heavy | 5 | -23.0 | -23.0, -23.0, -23.0, -23.0 | 0.2 | -4.9 |
| torp_heavy / voidsworn.torp | 5 | -23.0 | -23.0, -23.0, -23.0, -23.0 | 0.3 | -7.5 |
| torp_rocket | 5 | -23.0 | -23.0, -23.0, -23.0, -23.0 | 0.4 | -1.4 |
| torp_rocket / corsair.torp | 5 | -23.0 | -23.0, -23.0, -23.0, -23.0 | 0.4 | -1.4 |
| torp_rocket / corsair.htorp | 5 | -23.0 | -23.0, -23.0, -23.0, -23.0 | 0.4 | -1.4 |
| torp_sac | 5 | -23.0 | -23.0, -23.9, -25.1, -23.0 | 2.4 | -1.1 |
| torp_star | 5 | -23.0 | -23.0, -23.0, -23.0, -23.0 | 0.4 | -7.1 |
| torp_star / ithar.startorp | 5 | -23.0 | -23.0, -23.0, -23.0, -23.5 | 0.5 | -10.2 |
