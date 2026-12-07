# Voidsworn: start page (the only required startup read)

## 0. Start here (true at main 34317085, Dec 7 2026 04:05 UTC; Board thread "Run the board Dec 6", handing off)

**Read next, only what your job needs.** docs/RULEBOOK.md wins on rules (.claude/rules/ holds 3.5 to 9). LOOP.md "The
seats". Rulings: open the R-numbered file in contrib/opus/findings/. Nothing under docs/archive/ is followed. **Order of
all open work and who owns what: contrib/opus/plans/backlog_path.md sections 0 and 0a (R498).**
**Board:** one Opus thread merges (2.1), swaps at milestones or about 12 h (R480). One reviewer per PR, two rounds at most
(R532). Ruleset 28588337 needs All checks and one approval; the Board merges with `gh api -X PUT .../pulls/N/merge -f
merge_method=squash -f sha=<head>` (admin bypass). Small fixes go on the branch, not a new run (R534). A Board PR must not
say "Refs #N" for an issue with a queued Codex job (it blocks the run, exit 14).

**Ryan's standing test (Dec 4 20:12 UTC): everything is one model.** Damage, material, exterior, fine detail and weapons
come from the ship's own geometry, kit and hull finish, never a separate shader or paint standing in for shape.
R547: Ryan sees final cam 26/170 views of every ship before its final rebake. R551: plates and seams fit the hull.
**Dec 6 rulings (RULEBOOK 0.4, 0.12, 2.6, 2.7a, 3.14, 3.15):** R553 no per-ship triangle budget or target, detail scales up.
R554 graphics moonshot slice (Vigil vs Prism). R555 limits loosened: map sizes are minimums, look numbers warn and never fail,
Glasswright glass may refract. R556 every cap names a real reason or goes; pictures attach full-size close crops. R557 builds
and fixes go to Opus workers, Codex only for PC-lane jobs, DeepSeek keeps small exact fixes until its API credit runs out. R558 everything is one model. R559 no fast
mode for new Codex jobs.

**Dec 7 rulings and Board practice (Ryan's 02:45 and 03:45 UTC blocker audits, BLOCKER_AUDIT_1206 in project files):**
- PC GPU jobs are admitted by tools/pc/gpu_slots.js on RAM, VRAM and C: space (RULEBOOK 3.4, no job-count ceiling), not by
  hand-made lines or lock chains. Ryan Dec 7 01:51-01:53 UTC: run picture and render jobs in parallel when the PC allows.
  Only PROXY3080, FT3123, FXDIR3063 and EXE3055 claim solo for a whole run; BAKES and SLICE claim solo around timing only.
  A re-run that checks a fix goes first on the next free slot. Disk floor: Ryan set min_free_gb=30 (Dec 7 00:26 UTC).
- Keep every owner worker thread open until its PR merges ("push only when the Board asks"); the cloud safety check
  refuses Board pushes to other threads' branches, so fixes go through the owner thread, never a Ryan card.
- Merge docs-only and tool PRs on green; don't hold them behind visual looks.
- Every Neon PASS on a visual or sound result goes to Ryan the same hour with its picture or clip (Dec 7 03:45: two
  passes sat unseen). Never re-run a job on a commit Neon already marked FIX FIRST.
- Only "Depends on" cells in /mnt/project-files/audits/1206/IMPLEMENTATION_BLOCK_1206.md are binding (Rev 6).
- Muse has no Godot: sims go to an Opus cloud thread (issue 3164).

**Who builds:** Opus worker threads build and fix (R557); Codex only for PC-lane jobs; DeepSeek keeps small exact fixes
until its credit runs out (Ryan Dec 6 20:14 UTC). Neon reviews every visual and sound result before Ryan.

**PC (Remote Control session in the Board thread; a new Board starts its own).** Dec 7 03:58 UTC: C: 77 GB free,
RAM 12 GB free, tools_live 533290c9 (has the PR 3167 pool-lock wait). Running: PILOT2966R11, LOOK3019R8 (11a5623f),
CAGE3061R3, LIGHT3062R3 (d2aae16b), TRIM3065, PILOT3124. Queued in order: LOOK3136, TURNS3066R3, EXPORT3081, BAKES3096,
SLICE3068, PILOT3122, PILOTD2, LOOK3120, DROPLINES3067R2, UI3111R2 (d446a953), then solo PROXY3080, FT3123, FXDIR3063,
EXE3055. IDLE3157R3 on 980654cb (capitals no longer roll) asked at the queue front. Neon looks are armed for every one
of these; ear chain 3125, 3115, 3118 (PR 3144 clips), 3147. PC deletes need Ryan's own "@PC" line.

**In flight (each PR's newest Board comment and its issue body win over this list):**
- 3083 debris (3064 r3, 4f76ddb6): fixed Neon r2's death-core wedge and size; CI red (shared_death_sources_check and
  big_moments_check expect the old core size). Owner thread "Give death debris the ship's own hull" is fixing it.
  Then DEBRIS3064R3 (OPUS3064_DEBRIS.bat <head> 22d54397) and Neon r3.
- 3036 Chorus satin (3018 r5, 27460239): CI A16 death seam red on the fresh bake; FINAL3018R5 can't run. Needs a run 6
  worker. Neon also judges tear depth 0.022 vs 0.012; then Ryan sees B21_11 final (R547).
- 3166 = PR 3089 lighting + 3062 run 3 (d2aae16b, base main). After LIGHT3062R3 and Neon r3 pass, merge 3166 to main and
  close 3089; then 3126 and 3136 (depend on 3089), 3085 shares the cube-shadow cap of 2.
- 3161 hit odds (3111 run 2, d446a953): UI3111R2 shots, balance check thread (3164, cloud), Neon, then Ryan.
- 3045 Chorus wound r8 (11a5623f): LOOK3019R8 running; then Ryan's r5/r7/r8 card. 3045 and 3153 both edit look_bench.gd;
  second to land takes main.
- 3158 idle motion (980654cb): IDLE3157R3, Neon; Ryan sees clips (roll stays off per RULEBOOK 7.5 unless he asks).
- 2969 wreck insides: take main after PILOT2966R11 finishes (conflict on fx_hull.gd, wounds_v2_check.gd); 3156 waits on it.
- Gatehouse 1423 run 17 delivered (thread "Finish the Gatehouse exterior", review ready): bring it to a PC pilot.
- Waiting on Neon ear review then Ryan: 3117 stings (README conflict fixed, c6cff683), 3144 mix.
- Fixture rule: the last of 2968, 2969, 3036, 3159, 2922 to land regenerates C19_51_unbaked.sheet.txt.
- When 3092 merges: tell the 3083 owner (paint_of cast in fx_fragments inner_finish). When 3143 merges: 3134 restores the
  H9E nozzle 0.74.

**Anchor overlay (Ryan Dec 3 17:56 UTC liked it as the shared tracker):** contrib/opus/pc/2861/anchor_overlay.bat (scene godot/bench/anchor_overlay.gd) shows
every fitted hit, gun, engine, RCS and light anchor on a ship at cameras 26, 60 and 170 with off-hull marks ringed. Effects, damage,
interior and exterior jobs that move anchors show it for their ships; rebuilt ships show 0 off the hull. It checks fitted anchors, not every live effect spawn: live
placement is 2863's play-time check.
**Waiting on Ryan now:** his OK to merge the torpedo launch (PR 3135, Neon PASS, pictures in project files
board/1207/3112r1_*) and the battle mix (PR 3144, Neon PASS, before/after mp3 in board/1207/). Both were sent Dec 7 ~03:55 UTC.
