# Voidsworn sound effect credits

Hand-filed at the issue 101 audio intake (Nov 3, 2026). Every recorded clip in
`godot/audio/clips/` comes from a free, open licence: CC0, or CC BY with the
attribution line filed below (owner ruling, FINDINGS R82; house licence rule
R40: no NC, ND or SA). Per-set licence lines for sets added at intake are in
the table at the bottom of this file.

## CC BY sources (attribution required)

### Little Robot Sound Factory, Sci-Fi Sound Effects Library (CC BY 3.0)

Source: OpenGameArt, "Sci-Fi Sound Effects Library" by Little Robot Sound
Factory. Downloaded Nov 3, 2026 (zip 42,262,851 bytes).

Required attribution line, as specified by the author:

"Attribute Little Robot Sound Factory, and provide this link where possible:
www.littlerobotsoundfactory.com"

The author also asks that they be contacted if the library is used in a
project, and names the licence as Creative Commons Attribution 3.0.

## CC0 sources (no attribution required; credited as a courtesy)

Rubberduck packs, OpenGameArt, all CC0, downloaded Nov 3, 2026:

- 75 CC0 Breaking / Falling / Hit SFX (zip 1,624,406 bytes)
- 100 CC0 SFX (zip 2,921,904 bytes)
- 100 CC0 SFX 2 (zip 2,367,871 bytes)
- 100 CC0 Metal and Wood SFX (zip 1,990,361 bytes)
- 25 CC0 Bang / Firework SFX (zip 1,390,498 bytes)
- 40 CC0 Water / Splash / Slime SFX (zip 2,259,262 bytes)
- 60 CC0 Sci-Fi SFX (zip 9,180,009 bytes)

Kenney packs, kenney.nl, all CC0, downloaded Nov 3, 2026:

- Impact Sounds (zip 800,850 bytes)
- Sci-Fi Sounds (zip 5,875,104 bytes)
- Interface Sounds (zip 834,536 bytes)

## Clips that predate the intake

The 52 clips in 27 sets that shipped before this intake are Kenney CC0 and
Sonniss GDC bundle material, royalty free with no attribution required, as
recorded at the top of `sfx_data.js`. The Sonniss clips stay under the
owner's Oct 25, 2026 ruling (FINDINGS D22): existing clips only, no new
Sonniss material was pulled at this intake.

## Intake set licences

Sets added or extended by the issue 101 intake, with the licence of every
take in the set. Conversion at intake: mono Ogg Vorbis, from the source
files above, unmodified apart from channel mixdown, format, and one noted
two noted edits (torpLaunch: the 5.0 s thruster takes are cut to 1.4 s
with fades, the only way a launch one-shot can use them; deathRun: the
5.0 s engine loops carry a fade out over their second half so the cue
falls away instead of cutting off).

| Set | Source | Licence |
|---|---|---|
| shellBang | Rubberduck 25 Bang / Firework | CC0 |
| gunFlak | Rubberduck 25 Bang / Firework | CC0 |
| laserLR | Little Robot Sound Factory, Sci-Fi Sound Effects Library | CC BY 3.0 |
| plasmaShot | Rubberduck 60 Sci-Fi | CC0 |
| gunTracer | Rubberduck 100 CC0 SFX | CC0 |
| gunSpine | Rubberduck 60 Sci-Fi | CC0 |
| needleTick | Kenney Impact Sounds | CC0 |
| railStrike | Kenney Impact Sounds | CC0 |
| gunGlob | Rubberduck 40 Water / Splash / Slime | CC0 |
| salvoBoom | Rubberduck 25 Bang / Firework | CC0 |
| lanceLR | Little Robot Sound Factory, Sci-Fi Sound Effects Library | CC BY 3.0 |
| ionField | Kenney Sci-Fi Sounds | CC0 |
| darkLance | Rubberduck 60 Sci-Fi | CC0 |
| choirBell | Kenney Impact Sounds | CC0 |
| torpLaunch | Kenney Sci-Fi Sounds | CC0 |
| torpRocket | Rubberduck 25 Bang / Firework | CC0 |
| torpSac | Rubberduck 40 Water / Splash / Slime | CC0 |
| starShimmer | Kenney Impact Sounds | CC0 |
| heavyPlate | Kenney Impact Sounds | CC0 |
| hullTick | Kenney Impact Sounds | CC0 |
| lasSear | Kenney Sci-Fi Sounds | CC0 |
| plasmaHit | Rubberduck 75 Breaking / Falling / Hit | CC0 |
| railHit | Kenney Impact Sounds | CC0 |
| hitWet | Rubberduck 40 Water / Splash / Slime | CC0 |
| hitGlass | Kenney Impact Sounds | CC0 |
| ionZap | Rubberduck 60 Sci-Fi | CC0 |
| shieldShimmer | Kenney Sci-Fi Sounds | CC0 |
| shieldShatter | Rubberduck 75 Breaking / Falling / Hit | CC0 |
| patterHull | Kenney Impact Sounds | CC0 |
| patterShield | Kenney Impact Sounds | CC0 |
| engineLoop | Little Robot Sound Factory, Sci-Fi Sound Effects Library; Kenney Sci-Fi Sounds | CC BY 3.0; CC0 |
| cough | Rubberduck 100 CC0 SFX | CC0 |
| puff | Rubberduck 100 CC0 SFX 2 | CC0 |
| grappleWet | Rubberduck 40 Water / Splash / Slime | CC0 |
| boomCrunch | Kenney Sci-Fi Sounds | CC0 |
| wreckSettle | Rubberduck 75 Breaking / Falling / Hit | CC0 |
| crackSettle | Rubberduck 75 Breaking / Falling / Hit | CC0 |
| crackGlass | Rubberduck 75 Breaking / Falling / Hit | CC0 |
| deathRun | Kenney Sci-Fi Sounds | CC0 |
| uiRound | Kenney Impact Sounds; Kenney Interface Sounds | CC0 |

## Generated sounds (issue 1752, Nov 24 2026)

The Gate 2 clip sets named after their sound ids (`wep_*`, `imp_*`, `shd_*`, `death_*`, `ui_*`, `evt_*`, `amb_bridge_bed`)
were generated for this game with ElevenLabs sound effects on the owner's paid account, then mastered in
`contrib/opus/tools/sound/master_keepers.py`. They are not from a public library, so they carry no attribution line.
Prompts: `contrib/opus/sound/elevenlabs_pilot_v2.json`; picks: `contrib/opus/plans/cohesive_audio_v2.md` sections 8.3 to 8.6.

Gate 3 (Nov 24 to 25 2026 UTC) uses the same paid-account commercial SFX terms. The Wave F, F2 and F3 takes and two Wave A extras are listed
in `contrib/opus/sound/keepers_gate3.json`. The routing and any moments held for review are in `wiring_gate3.json` there.

Acid Thorns (issue 1877, picks Nov 29 2026):

| Clip set | Source | Beat |
| --- | --- | --- |
| wep_chorus_thorn | ElevenLabs wave T, take 3 | Fire |
| imp_chorus_thorn | ElevenLabs wave T, take 3 | Bite |
| imp_chorus_thorn_crumble | ElevenLabs wave T, take 3 | Crumble |

Sound J1 (issue 3147, Ryan's picks Dec 7 2026): the 20 clip sets ending `_j1` were generated with ElevenLabs on the owner's
paid account (same terms). Takes and mastering: `contrib/opus/sound/keepers_j1.json`; prompts: `elevenlabs_wavei.json`,
`elevenlabs_j1_reroll.json`, `elevenlabs_j1_reroll3.json` there.

Wave 4B (issues 3549, 4255, 4211; Ryan's picks Dec 21 2026): 36 mastered ElevenLabs takes (`*_w4b_t*.ogg`) across 34
approved rows were generated on the owner's paid account under the same commercial SFX terms (no attribution required)
and mastered to 44.1 kHz mono Ogg Vorbis (`<= -1.0 dBFS`, `<= -1.0 dBTP`). Three new dedicated sets (`boom_m_ithar_w4b`,
`boom_m_chorus_w4b`, `wep_hullbreaker_turret_w4b`), two replacement shield sets (`shield_hit_sunward_waveh` and
`shield_hit_glasswright_waveh`, removing the misplaced `shield_hit_chorus_waveh_t1/t4.ogg` takes), and 29 multi-take
variety top-ups across weapon bodies, faction deaths, weapons, impacts, shield hits, torpedo charges, glancing hits, and
subsystem damage cues. The remaining 13 audited rows stayed on their existing keepers untouched.

Weapon bites on stone, glass and flesh (issue 4399, playtest 8 note_028, Dec 23 2026): eight clips cut from approved clips
already in the game (ElevenLabs, same paid-account terms). No new sound was generated. Each cut drops the steel strike at
the front, fades in over 4 ms and is levelled to -14 dB in its loudest 50 ms, the house level for impacts. Two clips ring
like steel for their whole length, so those lines are notched out as well.

| Clip | Cut from | Start | Notches |
|---|---|---|---|
| bite_las_0 | imp_las_more_0 | 0.20 s | |
| bite_las_1 | imp_las_0 | 0.165 s | |
| bite_plasma_0 | imp_energy_sear_0 | 0.07 s | |
| bite_plasma_1 | imp_energy_sear_more_f2_0 | 0.06 s | 3425, 4485 and 7450 Hz |
| bite_rail_0 | imp_gauss_slug_waveh_more_t4 | 0.10 s | 1098, 1367, 2368 and 2670 Hz |
| bite_rail_1 | imp_gauss_slug_0 | 0.11 s | |
| bite_ion_0 | imp_ion_disrupt_1 | 0.06 s | |
| bite_ion_1 | imp_ion_disrupt_0 | 0.06 s | |

Glasswright lance charge (issue 4399): `lance_charge_glasswright_waveh_t2` to `t4` join t1. They come from the same Wave H
batch (ElevenLabs, same terms). Ryan picked t1 on Dec 1 2026 and noted "agree with rest usable too". They are folded to
mono, high-passed at 40 Hz, faded at both ends and levelled to t1 over the 0.32 s the game plays.

Sunward passive escort point-defense (issue 5329, P5-03, Dec 31 2026): `wep_sunward_pd` (`wep_sunward_pd_0.ogg` to
`wep_sunward_pd_3.ogg`, rotating 4-take pool for `pd_spark_release`) was generated with ElevenLabs
(`eleven_text_to_sound_v3`, paid-account commercial SFX terms, no attribution required), batch `sun_pd_r2_t1` to
`sun_pd_r2_t4` (28 credits charged), approved by Ryan (`P503-1A-AND-ELEVENLABS-SFX-ALL-IN-2C-LOCKED`). The 4 takes are
mastered to 44.1 kHz mono Ogg Vorbis (`<= -1.0 dBTP`). `evt_torp_intercept_f2_0.ogg` and `wep_flak_airburst` remain
untouched.

Five-faction passive escort point-defense parity (issue 5336, SFX-2C-SLICE3B, Dec 31 2026): 19 takes across 5 rotating
clip sets wired as `replace: true` variants on `pd_spark_release` (`pd_release_directorate_2c` from `mer_pd_2c_t1.ogg` to
`t4.ogg` for `hegemony`, `pd_release_hullbreaker_2c` from `ash_pd_2c_t1.ogg` to `t4.ogg` for `corsair`,
`pd_release_chorus_2c` from `cho_pd_2c_t1.ogg` to `t4.ogg` for `chorus`, `pd_release_glasswright_2c` from
`gla_pd_2c_t1.ogg` to `t4.ogg` for `ithar`, and `pd_release_eclipse_2c` from `ecl_pd_2c_t1.ogg` to `t3.ogg` for
`deathless`) were generated with ElevenLabs (`eleven_text_to_sound_v3`, paid-account commercial SFX terms, no attribution
required) and approved by Ryan (`RYAN_DECISION: ELEVENLABS-85-ROLES-1A-APPROVED-AND-LYRIA4-SHORT-PROMPTS`). All 19 takes
are mastered to 44.1 kHz mono Ogg Vorbis (`<= -1.0 dBTP`, onset `<= 0.07 ms`). Base `wep_sunward_pd_0.ogg` to
`wep_sunward_pd_3.ogg`, `evt_torp_intercept_f2_0.ogg`, and `wep_flak_airburst` remain untouched.

Stage 2C Slice 1 additive SFX variety and combat mono fixes (issue 5331; Ryan decision
`ELEVENLABS-85-ROLES-1A-APPROVED-AND-LYRIA4-SHORT-PROMPTS`): 104 new mastered ElevenLabs takes (`*_2c_t*.ogg`) across
45 approved additive roles (Pack B 24 roles and Pack C 21 additive roles, including the `#3125` Sunward and Meridian
shield-break siblings `shield_break_sunward` and `shield_break_meridian`) were generated on the owner's paid account
with `eleven_text_to_sound_v3` under the same commercial SFX terms (no attribution required), mastered to 44.1 kHz
mono Ogg Vorbis (`<= -1.45 dBTP`, `<= 2.00 ms` onset, level-matched to locked Take-0 keepers), and appended after all
existing takes in `godot/audio/clips/index.json`. In the same slice, all 22 legacy Gate-3 dual-mono stereo combat
clips (`*_more_*.ogg`, formerly pinned in `tools/ci/audio_lint.js`) were converted to true 1-channel mono via
equal-amplitude `0.5*(L+R)` downmix (`<= -1.20 dBTP`, within `0.37 dB` of original loudness), clearing combat stereo
debt to zero.

Stage 2C Slice 2 Pack A identity and gap SFX roles (issue 5333; Ryan decision
`ELEVENLABS-85-ROLES-1A-APPROVED-AND-LYRIA4-SHORT-PROMPTS`): 40 new mastered ElevenLabs takes (`*_2c_t*.ogg`) across
11 approved Pack A roles (`hull_mend_chorus_2c`, `hull_mend_eclipse_2c`, `dmg_fire_tick_2c`, `nova_release_sunward_2c`,
`boss_lock_sunward_2c`, `ui_refuse_2c`, `lance_charge_sunward_2c`, `wep_directorate_torp_2c`, `wep_eclipse_torp_2c`,
`wep_chorus_torp_sac_2c`, `wep_hullbreaker_htorp_2c`) were generated on the owner's paid account with
`eleven_text_to_sound_v3` under the same commercial SFX terms (no attribution required) and mastered to 44.1 kHz mono
Ogg Vorbis (`<= -1.59 dBTP`, `<= 1.95 ms` onset). The replaced legacy `torpSac` Rubberduck CC0 takes (`torpSac_0.ogg`
to `torpSac_3.ogg`) were retired from `godot/audio/clips/index.json` and `godot/audio/clips/` to keep unused sets and
unindexed clip counts at zero.

Stage 2C Slice 3A Pack C 6-faction parity SFX roles (issue 5335; Ryan decision
`ELEVENLABS-85-ROLES-1A-APPROVED-AND-LYRIA4-SHORT-PROMPTS`): 58 new mastered ElevenLabs takes (`*_2c_t*.ogg`) across
24 approved non-PD Pack C parity roles (`nova_release_directorate_2c`, `nova_release_eclipse_2c`,
`boss_lock_directorate_2c`, `boss_lock_eclipse_2c`, `boss_charge_sunward_2c`, `boss_charge_directorate_2c`,
`boss_charge_eclipse_2c`, `dmg_turret_knockout_glasswright_2c`, `dmg_turret_knockout_eclipse_2c`,
`dmg_turret_knockout_chorus_2c`, `dmg_breach_shear_glasswright_2c`, `dmg_breach_shear_eclipse_2c`,
`dmg_breach_shear_chorus_2c`, `dmg_engine_fail_chorus_2c`, `ship_craft_launch_chorus_2c`,
`ship_craft_launch_glasswright_2c`, `ship_craft_launch_eclipse_2c`, `wep_craft_guns_chorus_2c`,
`wep_craft_guns_glasswright_2c`, `wep_craft_guns_eclipse_2c`, `boom_m_sunward_2c`, `boom_m_directorate_2c`,
`boom_m_hullbreaker_2c`, `boom_m_eclipse_2c`) were generated on the owner's paid account with
`eleven_text_to_sound_v3` under the same commercial SFX terms (no attribution required) and mastered to 44.1 kHz mono
Ogg Vorbis (`<= -1.98 dBTP`, `<= 1.50 ms` onset). Zero locked Take-0 keepers were overwritten; `boom_l_*_waveh` stays
on `boom_l`, and `boom_m_chorus_w4b` and `boom_m_ithar_w4b` stay untouched on `boom_m`.
