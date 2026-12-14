# Sound wiring follow-up for #3549

Godot 4.7.2 headless on Windows, from main `29b55ef575`. The existing Gate 3 and Wave H/I checks are registered in CI. This run extends the latter.

## Playback

- All 91 Wave H files are indexed. The 63 Dec 1 picks and 25 Dec 2 picks are joined by Eclipse wreck cooling take 4, Hullbreaker shutdown take 3 and Chorus shield take 4 reassigned to the Glasswrights. The opening loop is `battle_ambient_bed_waveh_t4.ogg`. No cue or variant falls back to synth.
- All 27 final Wave I/J1 files resolve at positive gain across 23 routes. The keeper list reserves two older debris takes for fallback only. The live heavy hit uses round 4 take 2. No missing pick needed a new recording or a route change.
- All six factions have distinct ship and craft loops. The four body families are metal, organic, crystal and obsidian. All seven calm/full music pairs, three map loops and three end stings decode.
- All 85 calibrated combat routes have four or more playback variations. Some reuse recorded layers at different rates. Of 24 UI and order base cues, 16 have one source recording and eight have two. They remain below the four-recording target. No unapproved takes were added.

## Regression and mix

Before the fix, a cancelled press consumed a take on all eight two-recording cues, so the next audible press repeated. Only admitted voices now choose a take. A replacement also needs playable layers before it can evict another voice.

The check exercises cancelled and cooldown-blocked presses, a late alert in a full 34-voice pool, twelve simultaneous engine loops, alert priority, explosion ducking, core flash and capital quiet. The click replacement test now checks the pool is full before the next click, without waiting for a frame that could outlast the clip.

The post-import run decoded 466 takes in 279 sets. A half-second combat sample peaked at -17.62 dBFS on engines, -16.40 on weapons, -15.18 on UI, -2.08 on music and +3.37 on the floating-point death bus during four breaks. Master peaked at -1.00 dBFS after limiting. These are individual peaks, not perceived loudness.

Ryan's bar 2 passes for recorded sources and 13 passes for measured gain variation. Line 6 and perceived balance still need the listening pass on the exact Windows playtest export. No level changes were made.

## Headless verification

After import, all ten audio scripts, music, volley voice and `res://tools/ci/load_all.gd` exited 0 with no script errors. The loader counted 755 scripts and 21 scenes, zero failures. The source checkout logged placeholder hulls in the audio and volley fixtures and shared debris in the faction death fixture.
