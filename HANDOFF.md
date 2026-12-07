# Voidsworn: start page (the only required startup read)

## 0. Start here (true at main 5d04903a, Dec 7 2026 16:30 UTC; Board thread "Run the board Dec 7", handing off)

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

**Who builds:** while Opus usage is high (R563, Ryan Dec 7 17:46 UTC), NEW jobs go to Neon (visual and audio) or Codex (pure code, image gen) where possible; running Opus workers finish. Otherwise Opus worker threads build and fix (R557); Codex only for PC-lane jobs; DeepSeek keeps small exact fixes
until its credit runs out (Ryan Dec 6 20:14 UTC). Neon reviews every visual and sound result before Ryan.

**Dec 7 day additions:**
- PC results relay to the private repo voidsworn-relay-2 (old voidsworn-relay is over GitHub's quota, read-only; R561, PR 3196).
  Relay-2 retention prune is LIVE on Ryan's 13:58 UTC card yes (closed issue, 14+ days, keep list; backups at refs/relay2-deleted/).
  A cloud thread reads relay-2 after add_repo.
- PC job modes: look and pilot jobs queue "staged" (never "shared": look_bench refuses it and timing steps fail). One pin is the
  bat source, the head argument and the label; the waiter checks the checkout receipt equals the pin before relaying.
- A failed check that ran while main was broken does not clear on "re-run failed jobs" (it reuses the old merged tree):
  dispatch checks.yml on the branch instead.
- Neon runs on gemini-4-neon (Ryan upgraded Gemini Dec 7 15:34 UTC); Ryan's fallback when Gemini is out is claude-opus-5-5.
- Layered effects were OFF for players (only benches set VS_LAYER_SPLIT): issue 3212 flips the default, stacked on PR 3153
  (3153 owns fx_layers.gd and merges first; scorch stays out per NEVER_ALL).

**PC (Remote Control session in the Board thread; a new Board starts its own and re-arms the event watcher).** C: ~155 GB free,
tools_live 7eeb7a5c (PR 3196). Waiters armed on branch tips (first green head): LIGHT3062R6 (PR 3166), DEATH3139R2 (3204),
IDLE3157R6 (3158, running), CAGE3061R6 (3091, running shared; staged rerun CAGE3061R6S on failure), BAKES3096R2 (3099, running),
TRIM3065R4 (3092), PILOT2966R12B (2969, codex/issue-2966 4d2db884), SLICE3068R3 (3087), EXPORT3081R2 (3088), PILOT3122 r2.
Dec 6 solo jobs PROXY3080, FT3123, FXDIR3063, EXE3055 sit on stale pins; 3093 and 3085 conflict with main.
Each has a Neon waiter (PASS only). PC deletes and paid runs need Ryan's own "@pc" line.

**In flight (each PR's newest Board comment and issue body win):** worker threads stay open until merge.
- 3036 Chorus battleship (3018 r8, 380d2ce8): tear depth back to 0.012 after PR 3045 lands, then FINAL3018R8 (layer split on).
- 3045 Chorus wound (3019 r11): checks re-dispatched; owns the fx_death.gd tear hunk; merges before 3036.
- 3166 lighting (3062 r4, da58dba4): derelict scorch floor fix; LIGHT3062R6 then Neon; close 3089 when 3166 merges.
- 3091 shield cage (3061 r6, 8deca5c0), 3092 trim relief (3065 r4, 27d80173), 3099 planet bakes (3096 r2, a1c6e704),
  3158 idle lamps (3157 r6, eb80c2b0; Eclipse stays lamp-free R233), 3204 Meridian deaths (3139, a5929e54),
  2969 wreck insides (2966 r12b, 4d2db884), 3087 slice (Board fixed c170 sheet crop; main merged 4787fc08).
- 3126 galaxy: Ryan picked MEDIUM size (12-14 deg) Dec 7 15:49 UTC; worker "Size the galaxy to medium" (3120 r2).
- New workers asked: 3212 layered default, 2964 r13 Glasswright drawn cane (hold lifted), 3217 Hollow Sun lens borders.
- Neon: 3137 UI/UX direction report running (Ryan's screens on relay-2 pc-in-3137); then Codex concept sheet, Muse review,
  Ryan picks. Audit 3214 (contrib/neon/reviews/board_audit_1207.md, neon/issue-3214 36a7ad47): still to act on are
  re-owning 2916/2910/2924 to Opus before final fleet rebakes, HDR sky gate 1502, its follow-up issues, FLEET refresh,
  FINDINGS rows for the RULEBOOK 3.3 janitor changes, 3111 capture false-PASS, 3171.
- PR 3134 restores the H9E nozzle 0.74 after PR 3143 merges. pilot.gd is shared by 3204 and 3092: second to land takes main.

**Waiting on Ryan:** sound picks on the listening page https://claude.ai/artifact/EjhuKo79GH7iCAgprpJUXv (stings, PR 3131
shield breaks merge, asteroid scrape take); whether to run a Glasswright balance job (sims ~14 points under Standard).
Hourly no-LLM sweep script (coordinator's worker "Catch waiting work with an hourly sweep"): review and merge, then clear its
list each hour. Board shifts are now about 8 h (coordinator suggestion Dec 7).

**Anchor overlay (Ryan Dec 3 17:56 UTC liked it as the shared tracker):** contrib/opus/pc/2861/anchor_overlay.bat shows every
fitted anchor at cameras 26, 60 and 170 with off-hull marks ringed; jobs that move anchors show it for their ships.
