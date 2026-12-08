# Voidsworn: start page (the only required startup read)

## 0. Start here (true at main 5912901c, Dec 8 2026 00:35 UTC; Board thread "Run the board Dec 7 evening", handing off)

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

**Who builds (Ryan Dec 7 23:21 UTC, newest):** Opus weekly about 27% left (resets Sat 6 PM CT), Codex low: "be smart about
usage, offload what we can to Neon". No new Opus workers unless Neon can't; Codex only for small needed tool fixes; keep
Board turns lean; existing owner threads finish their PRs. Neon reviews every visual and sound result before Ryan.

**Dec 7 additions:**
- PC results relay to private voidsworn-relay-2 (R561). The PC's old relay-1 mirror (relay-mirror.git, 135 GB) was deleted
  Dec 8 00:20 UTC on Ryan's typed yes after all 691 refs matched GitHub: the janitor's relay-1 proof
  (janitor.ps1 Get-RelayReceipts) needs a GitHub ls-remote fallback (small Codex job, not filed yet).
- PC job modes: look and pilot jobs queue "staged". PR 3283 fixed the 3254 regression where staged jobs got a queue token and
  look_bench/sky bats quit (PILOT2916R4 was the one casualty). PR 3281: only the first waiting solo holds a warm slot; an
  explicit bench flag always takes solo.
- UI (not a playtest gate, R564): Ryan picked HUD H1 base, map D2, shipyard R3A then R4 (real silhouette and arcs from game
  data, all info accurate, real depth never flat). Neon 3282 (PR 3284) H5/R5 spec delivered to Ryan 00:30 UTC; panels follow
  on neon/issue-3282. Codex 3278 (R4) and 3275 (PR 3279) done.
- Ryan: playtest build "not yet" (Dec 7 23:31 UTC). Glasswright balance on hold for one big balance pass later.
- Ryan wants deletes and janitor runs without typed "@PC" lines. The PC session and the cloud classifier both refuse to write
  an allow note that widens their own permissions; Ryan was given Notepad steps (00:20 UTC) to paste one note into
  C:\Users\rcbai\.claude\settings.json autoMode.allow. When he says done, have the PC verify it.

**PC (Remote Control session in the Board thread; a new Board starts its own).** C: about 166 GB free at 00:25 UTC and
rising (26 GB of proven Nov 29-30 pictures deleting; 2,203 unproven kept). tools_live 4cbd3ac7 (main 5912901c). Watcher
restart armed (board\watcher_restart_1207b.ps1) once old-tools jobs drain. Armed: DEATH3139R4 (PR 3204 a70d7bb0, Neon r4),
LIGHT3062R6B (PR 3166, round 4: Neon diagnoses by file and function), LOOK3102R2 (PR 3105 448e34fe), LOOK3136R2B (f97d92e4),
PILOT2966R13 (cee4dce0), LOOK2964R13B (b8f02b22), FINAL3018R8 (aa622f3a), PILOTD2 r2 (4e3e835d), SMOKE3212R2/CLIPS3212.
PILOT2916R4B held: D21_23 failed death_seam (34 interiors beyond the hull) at 9fbd0f54; owner "Build the faction identity
hull details" asked for one fix commit. Slot 4 keeps a failed-attempt hold from the stopped LIGHT3062 r6.

**In flight (each PR's newest Board comment and issue body win):** owner threads stay open until merge.
- 3204 Meridian deaths (3139 r4): Neon r3 FIX FIRST on split mist pillows and kind-20 puffs, fixed at a70d7bb0.
- 3166 lighting (3062): round 4 capture LIGHT3062R6B; per R566 a diagnose comes before any further capture.
- 3036 Chorus battleship (3018): FINAL3018R8 at aa622f3a; tear stays 0.022 (Ryan approved).
- 2969 wreck insides (2966 r13), 2968 Glasswright weapons (2964 r13b, Ryan's run 12 jewel colour), 3159 forged scale (3155 D2).
- 3158 idle motion: Codex 3157 run 7 turns it on by default (Ryan "Turn it on" 20:33); merge on green after delivery.
- 3153 weapon layers waits FT3123 + Neon; 3215 (3212) stacks on it. 3131 shield breaks waits Ryan's sound picks.
- 3272 janitor relay proof (3267 r2, Codex queued). 2978 Gatehouse idle (clashes 3235 on eclipse/stack.py: 3235 first).
- Clash order (Duet 22:30 audit): 3204 before 3215 and 2969; 3079 or 3088 first; 3149 vs 3227; 2934 vs 3143; regenerate
  C19_51_unbaked.sheet.txt after each of 2968, 2969, 3036, 3159.
- Open Duet items not acted on (save usage): per-job warm-wait notes and hold-log rate limit, .gpu-reserve release on finish,
  hard round-3 stop in look bats, queue order by file time.

**Waiting on Ryan:** acid sizzle blend A/B/C or r6 (listening page https://claude.ai/artifact/4gXpiiLXZcie2wogFq1o1X, Board
pick C); redo takes for shield breaks, asteroid scrape, hulk vent (https://claude.ai/artifact/TqH4NLKY1CNnNgo6MyPPyH);
the settings.json allow note.

**Anchor overlay (Ryan Dec 3 17:56 UTC liked it as the shared tracker):** contrib/opus/pc/2861/anchor_overlay.bat shows every
fitted anchor at cameras 26, 60 and 170 with off-hull marks ringed; jobs that move anchors show it for their ships.
