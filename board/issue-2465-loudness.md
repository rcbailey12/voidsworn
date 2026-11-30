# Issue 2465 weapon loudness

Weapon loudness PASS. 299 takes across 73 cue routes. 289 takes outside 3 LU before, 0 failed after. Worst after 2.8 LU, highest peak -1.1 dBTP.

Dry mono cue renders at Volume 0.8 and Effects 1.0, before spatial falloff, reverb, master dynamics and other sources. The renderer uses each cue's layer delays, relative gains and playback rates, with silence padding to 400 ms only when needed. FFmpeg EBU R128 reports integrated loudness in LUFS and oversampled true peak in dBTP. Positional gain, salvo thinning and deliberately soft follow-up hits still apply in battle.

Before and after are paired by take number at nominal pitch. Each after take and both ends of its existing pitch jitter must land within 3 LU of target and at or below -1 dBTP. All numbered source takes referenced by a route are retained. If that route had fewer than four choices, the short sets repeat with small fixed pitch offsets so there are four distinct mixes. Charges, miss pass-bys, craft deployment, death and ambience are outside the fire/contact pass.

| Cue | Group | Target LUFS | Before per take | After per take | Worst error LU | Highest dBTP |
| --- | --- | ---: | --- | --- | ---: | ---: |
| gun_shell | Heavy gun fire | -27.0 | -36.9, -37.0, -36.3, -37.8 | -27.0, -27.0, -27.0, -27.0 | 0.9 | -5.2 |
| gun_shell / voidsworn.hbattery | Heavy gun fire | -27.0 | -37.2, -35.4, -37.2, -35.4 | -27.0, -27.0, -27.0, -27.0 | 0.9 | -10.9 |
| gun_shell / voidsworn.battery | Heavy gun fire | -27.0 | -37.6, -37.6, -37.6, -37.6 | -27.0, -27.0, -27.0, -27.0 | 0.6 | -11.0 |
| gun_flak | Light fire | -29.0 | -49.9, -50.3, -53.3, -49.9 | -29.0, -29.0, -29.0, -29.0 | 0.7 | -3.4 |
| gun_flak / voidsworn.flak | Light fire | -29.0 | -38.2, -37.1, -38.2, -37.1 | -29.0, -29.0, -29.0, -29.0 | 1.7 | -11.5 |
| gun_flak / corsair.flak | Light fire | -29.0 | -38.2, -37.1, -38.2, -37.1 | -29.0, -29.0, -29.0, -29.0 | 1.7 | -11.5 |
| gun_flak / hegemony.flak | Light fire | -29.0 | -36.5, -34.2, -36.5, -34.2 | -29.0, -29.0, -29.0, -29.0 | 2.4 | -8.8 |
| gun_flak / chorus.spores | Light fire | -29.0 | -40.9, -38.7, -40.9, -38.7 | -29.0, -29.0, -29.0, -29.0 | 0.4 | -10.3 |
| gun_flak / deathless.gsentry | Light fire | -29.0 | -40.0, -40.0, -40.0, -40.0 | -30.3, -30.4, -30.8, -30.3 | 2.1 | -1.1 |
| gun_flak / deathless.flak | Light fire | -29.0 | -38.3, -38.3, -38.3, -38.3 | -29.0, -29.0, -29.0, -29.0 | 1.0 | -9.5 |
| gun_flak / ithar.flak | Light fire | -29.0 | -32.2, -30.6, -32.2, -30.6 | -29.0, -29.0, -29.0, -29.0 | 2.4 | -12.2 |
| gun_sq | Light fire | -29.0 | -37.6, -43.8, -38.7, -38.2, -43.3 | -29.0, -29.0, -29.0, -29.0, -29.0 | 0.4 | -7.7 |
| gun_sq / guns | Light fire | -29.0 | -38.3, -36.1, -36.8, -38.3 | -29.0, -29.0, -29.0, -29.0 | 1.1 | -12.5 |
| gun_sq / bombs | Light fire | -29.0 | -34.8, -34.8, -34.8, -34.8 | -29.0, -29.0, -29.0, -29.0 | 2.6 | -12.3 |
| gun_sq / chorus.sporeb | Light fire | -29.0 | -39.1, -41.2, -39.1, -41.2 | -29.0, -29.0, -29.0, -29.0 | 1.3 | -4.8 |
| gun_las | Gun fire | -28.0 | -36.6, -34.3, -35.5, -36.2, -35.2 | -28.0, -28.0, -28.0, -28.0, -28.0 | 1.1 | -7.9 |
| gun_las / voidsworn.autocannon | Gun fire | -28.0 | -39.3, -41.0, -42.1, -39.3 | -28.0, -28.0, -28.0, -28.0 | 2.0 | -9.3 |
| gun_las / voidsworn.turret | Gun fire | -28.0 | -40.7, -39.5, -40.7, -39.5 | -28.0, -28.0, -28.0, -28.0 | 2.6 | -6.6 |
| gun_plasma | Gun fire | -28.0 | -40.7, -38.9, -39.6, -40.5, -39.0 | -28.0, -28.0, -28.0, -28.0, -28.0 | 1.1 | -12.0 |
| gun_plasma / hegemony.laser | Gun fire | -28.0 | -38.9, -32.9, -38.9, -32.9 | -28.0, -28.0, -28.0, -28.0 | 0.8 | -8.2 |
| gun_plasma / hegemony.turbo | Gun fire | -28.0 | -36.8, -37.6, -34.5, -36.8 | -28.0, -28.0, -28.0, -28.0 | 0.4 | -12.4 |
| gun_plasma / hegemony.hturbo | Gun fire | -28.0 | -37.7, -35.2, -37.7, -35.2 | -28.0, -28.0, -28.0, -28.0 | 0.5 | -12.4 |
| gun_tracer | Gun fire | -28.0 | -49.2, -56.6, -49.2, -56.6 | -28.0, -29.3, -28.0, -29.0 | 1.9 | -1.1 |
| gun_tracer / corsair.autocannon | Gun fire | -28.0 | -36.2, -42.4, -36.2, -42.4 | -28.0, -28.0, -28.0, -28.0 | 2.6 | -5.0 |
| gun_tracer / corsair.turret | Gun fire | -28.0 | -36.2, -42.4, -36.2, -42.4 | -28.0, -28.0, -28.0, -28.0 | 2.6 | -5.0 |
| gun_tracer / corsair.scatter | Gun fire | -28.0 | -35.0, -33.6, -35.0, -33.6 | -28.0, -28.0, -28.0, -28.0 | 0.8 | -14.0 |
| gun_spine | Gun fire | -28.0 | -51.0, -52.3, -51.0, -52.3 | -28.0, -28.0, -28.0, -28.0 | 2.0 | -3.6 |
| gun_spine / chorus.bioplasma | Gun fire | -28.0 | -41.6, -36.8, -41.6, -36.8 | -28.0, -28.0, -28.0, -28.0 | 0.7 | -5.8 |
| gun_spine / chorus.tendril | Gun fire | -28.0 | -38.1, -38.1, -38.1, -38.1 | -28.0, -28.0, -28.0, -28.0 | 1.5 | -4.8 |
| gun_needle | Gun fire | -28.0 | -34.0, -39.2, -34.8, -34.4, -37.8 | -28.0, -28.0, -28.0, -28.0, -28.0 | 0.2 | -6.9 |
| gun_needle / ithar.shard | Gun fire | -28.0 | -38.2, -38.8, -38.2, -38.8 | -28.0, -28.0, -28.0, -28.0 | 0.8 | -9.7 |
| gun_needle / ithar.turret | Gun fire | -28.0 | -39.6, -38.3, -37.5, -39.6 | -28.0, -28.0, -28.0, -28.0 | 0.9 | -9.2 |
| gun_rail | Heavy gun fire | -27.0 | -40.3, -39.7, -40.2, -39.7 | -27.0, -27.0, -27.7, -27.0 | 0.7 | -5.6 |
| gun_rail / deathless.gauss | Heavy gun fire | -27.0 | -38.1, -35.0, -38.1, -35.0 | -27.0, -27.0, -27.0, -27.0 | 0.8 | -10.1 |
| gun_glob | Gun fire | -28.0 | -52.4, -49.5, -51.7, -49.9 | -29.3, -28.0, -28.0, -28.0 | 1.9 | -1.1 |
| salvo_tail | Follow-through | -34.0 | -38.5, -38.9, -37.8, -38.2 | -34.0, -34.0, -34.0, -34.0 | 0.9 | -14.0 |
| lance | Lance fire | -26.5 | -41.5, -39.2, -38.1, -40.7, -39.2 | -26.5, -26.5, -26.5, -26.5, -27.3 | 0.8 | -5.4 |
| lance / voidsworn.lance | Lance fire | -26.5 | -34.2, -34.2, -34.2, -34.2 | -26.5, -26.5, -26.5, -26.5 | 0.6 | -12.6 |
| lance_ion | Lance fire | -26.5 | -38.5, -38.6, -38.6, -38.5 | -26.5, -26.5, -26.5, -26.5 | 0.8 | -9.5 |
| lance_ion / hegemony.ion | Lance fire | -26.5 | -34.9, -34.9, -34.9, -34.9 | -26.5, -26.5, -26.5, -26.5 | 0.3 | -9.3 |
| lance_dark | Lance fire | -26.5 | -49.0, -47.7, -45.9, -48.0, -47.5 | -26.5, -26.5, -27.1, -26.8, -26.8 | 0.6 | -4.7 |
| lance_dark / deathless.nlance | Lance fire | -26.5 | -34.6, -34.6, -34.6, -34.6 | -26.5, -26.5, -26.5, -26.5 | 0.3 | -14.5 |
| lance_dark / deathless.doom | Lance fire | -26.5 | -31.8, -31.8, -31.8, -31.8 | -26.5, -26.5, -26.5, -26.5 | 0.6 | -13.4 |
| lance_choir | Lance fire | -26.5 | -47.3, -48.2, -46.0, -47.6, -50.1 | -26.5, -26.4, -26.5, -26.5, -26.5 | 0.4 | -1.6 |
| lance_choir / ithar.pulsar | Lance fire | -26.5 | -34.3, -34.3, -34.3, -34.3 | -26.5, -26.5, -26.5, -26.5 | 0.7 | -11.8 |
| torp | Torpedo fire | -26.0 | -37.7, -37.6, -37.7, -37.6 | -26.0, -26.0, -26.0, -26.0 | 0.2 | -7.5 |
| torp_rocket | Torpedo fire | -26.0 | -45.9, -48.3, -51.7, -46.4 | -26.0, -26.0, -28.0, -27.2 | 2.0 | -1.1 |
| torp_rocket / corsair.torp | Torpedo fire | -26.0 | -42.7, -42.7, -42.7, -42.7 | -26.0, -26.0, -26.0, -26.0 | 0.3 | -2.9 |
| torp_rocket / corsair.htorp | Torpedo fire | -26.0 | -42.7, -42.7, -42.7, -42.7 | -26.0, -26.0, -26.0, -26.0 | 0.3 | -2.9 |
| torp_sac | Torpedo fire | -26.0 | -44.5, -48.4, -50.0, -43.9 | -26.0, -26.4, -28.2, -26.0 | 2.8 | -1.1 |
| torp_star | Torpedo fire | -26.0 | -42.7, -42.7, -42.8, -42.7 | -26.0, -26.0, -26.0, -26.0 | 0.3 | -9.3 |
| torp_star / ithar.startorp | Torpedo fire | -26.0 | -32.4, -32.4, -32.4, -32.4 | -26.0, -26.0, -26.0, -26.5 | 0.5 | -15.6 |
| torp_heavy | Torpedo fire | -26.0 | -36.3, -36.3, -36.2, -36.3 | -26.0, -26.0, -26.0, -26.0 | 0.1 | -9.1 |
| torp_heavy / voidsworn.torp | Torpedo fire | -26.0 | -36.2, -36.2, -36.2, -36.2 | -26.0, -26.0, -26.0, -26.0 | 0.4 | -12.4 |
| hit | Hull hits | -28.0 | -32.8, -31.4, -32.8, -31.4 | -28.0, -28.0, -28.0, -28.0 | 0.5 | -8.7 |
| hit_heavy | Heavy hits and breaks | -25.0 | -36.8, -37.7, -34.3, -35.1 | -25.0, -25.0, -25.0, -25.0 | 0.4 | -3.7 |
| hit_heavy / chorus | Heavy hits and breaks | -25.0 | -37.4, -39.1, -38.4, -33.6 | -25.9, -25.0, -25.0, -25.7 | 0.9 | -1.1 |
| hit_heavy / ithar | Heavy hits and breaks | -25.0 | -34.7, -35.8, -38.4, -32.5 | -25.0, -25.0, -25.0, -25.0 | 0.5 | -3.5 |
| hit_las | Hull hits | -28.0 | -34.4, -31.5, -34.4, -31.5 | -28.0, -28.0, -28.0, -28.0 | 2.1 | -8.1 |
| hit_plasma | Hull hits | -28.0 | -33.8, -36.1, -33.8, -36.1 | -28.0, -28.0, -28.0, -28.0 | 1.6 | -7.8 |
| hit_rail | Hull hits | -28.0 | -33.5, -33.5, -33.5, -33.5 | -28.0, -28.0, -28.0, -28.0 | 0.8 | -12.4 |
| hit_wet | Hull hits | -28.0 | -36.9, -38.5, -34.0, -33.6 | -28.0, -28.0, -28.0, -28.0 | 1.3 | -3.9 |
| hit_glass | Hull hits | -28.0 | -36.8, -34.4, -34.1, -36.8 | -28.0, -28.0, -28.0, -28.0 | 0.4 | -4.3 |
| hit_ion | Hull hits | -28.0 | -33.7, -33.1, -33.7, -33.1 | -28.0, -28.0, -28.0, -28.0 | 0.9 | -10.3 |
| shield | Shield blocks | -31.0 | -39.9, -35.3, -39.9, -35.3 | -31.0, -31.0, -31.0, -31.0 | 1.1 | -14.6 |
| patter_hull | Follow-through | -34.0 | -53.4, -53.4, -53.4, -53.4 | -34.0, -34.0, -34.0, -34.0 | 0.3 | -20.5 |
| patter_shield | Follow-through | -34.0 | -62.2, -62.2, -62.2, -62.2 | -35.1, -35.1, -34.0, -35.1 | 1.4 | -14.6 |
| shield_break | Heavy hits and breaks | -25.0 | -25.3, -25.3, -25.3, -25.3 | -25.0, -25.0, -25.0, -25.0 | 0.3 | -8.3 |
| shield_break / ithar | Heavy hits and breaks | -25.0 | -24.9, -24.9, -24.9, -24.9 | -25.0, -25.0, -25.0, -25.0 | 0.6 | -10.1 |
| hit_obsidian | Hull hits | -28.0 | -35.0, -36.8, -35.0, -36.8 | -28.0, -28.0, -28.0, -28.0 | 0.4 | -4.5 |
| hit_acid | Hull hits | -28.0 | -34.0, -34.0, -34.0, -34.0 | -28.0, -28.0, -28.0, -28.0 | 0.8 | -9.2 |
| hit_acid / chorus.tendril | Hull hits | -28.0 | -33.5, -33.5, -33.5, -33.5 | -28.0, -28.0, -28.0, -28.0 | 0.7 | -8.1 |
| hit_thorn_crumble | Follow-through | -34.0 | -43.3, -43.3, -43.3, -43.3 | -34.0, -34.0, -34.0, -34.0 | 0.4 | -9.2 |

## Movement audio

The old move hook skipped very small hulls and used only a quiet puff on slides and turns. A full drive voice was around -46 LUFS before position loss at the reported volume. The new loop uses the same checked-in low hum with steady faction pitch, lower thrust for jets-only moves, and a short jet puff on those moves. It follows the ship and fades out when movement ends. Godot's audio check exercises starts, tracking and stops through the battle move hook for 36 faction/class pairs.

## Reproduce

`node godot/audio/test/weapon_loudness.js --report board/issue-2465-loudness.md` with FFmpeg on PATH or set in FFMPEG_EXE. Omit `--report` to print the table without writing any files.
