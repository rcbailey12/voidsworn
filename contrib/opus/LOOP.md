# Board loop state (LOOP.md)

**Board owner (Nov 8 2026, R119): the Board thread in the Claude Code Project "Embers of the Hollow Sun"; Ryan, Nov 8 06:39 CST: "you're the owner now" (merge calls are the Board thread's; worker threads never merge their own PRs).** Earlier: (Nov 7 2026, 19:20 CST, R114) Opus in the project (pilot). The Nov 7 lead chat has handed over and only reads.** If the pilot fails, the board goes back to a lead chat. Any other Claude chat on this repo works one named area or only reads.



## Timers (every scheduled reminder; a fired reminder re-reads this file and the newest rulings before acting)

- None open. None recurring. Earlier one-off reminders of Nov 14 and 15 have all fired; the 07:30 CST one (end the GPU window) was void because Ryan extended the GPU go at 06:51 (the F2 case in contrib/opus/reviews/repo_memory_788.md).

## The Board's standing duties (Ryan, Nov 11 2026, FINDINGS R194)

Ryan: "there's a ton still open so I don't want to lose that context and track as we go through. Can we ensure the new board has the required instruction and responsibilities to look through everything and merge, clean, audit, review as needed? The station is a good example of something we already aligned on but is still sitting there. I don't want to lose prior work because of everything else going on."

What went wrong before: each new push of work (an audit, a new look, a concept round) took the whole Board, and things already agreed with Ryan were left open behind it. The station (issue 373) has a full brief, Ryan's rulings behind it and a "blocked" label whose reason (wait for the ship recipe to be proven) lapsed when the recipe was proven. Nobody looked.

The Board owns the WHOLE board. These duties hold for every Board thread, whatever model runs it.

0. **Act, then report (R202).** Ryan: "you own the codebase and github. you are my orchestrator and control the building... act autonomously and engage me as needed for design, key decisions and reviews... when decisions or context conflict or are unclear, come to me with questions." Start agreed work without asking; pick the seat; ask him only for design, key decisions, reviews of what he will see, and conflicts or unclear context.

1. **Keep the open work ledger.** The ledger is GitHub itself: every open issue and every parked pull request (issue 788). The Board's judgment per item lives in the issue body, rewritten, never appended (the old generated ledger file and its nightly workflow were retired Nov 24, issue 1506). Each issue body carries: the track; what Ryan has already decided about it, with the ruling ids and his words; what is already built; what it waits on, AND WHETHER THAT IS STILL TRUE; the next step; and a verdict: START NOW, WAITING ON (the named thing), FOLD INTO (another issue), or CLOSE (done, or superseded by what). Read each issue and the rulings it cites before writing its verdict: never judge from the title. Send Ryan the summary, "agreed and waiting" first.
2. **Look through everything, every board check.** Merge what is green and reviewed. Review every pull request by its diff and, for anything visual, by its pictures. **Cohesion check (Ryan, Nov 19, R333):** a fix or look change lands in the shared place every ship or system of that kind reads (the faction kit or paint stack, the shared parts library, the shared pipeline helper, the Godot rule files and their tables), never in one sheet or one script alone; the PR says which other ships or systems pick it up and how they get it (rebake, rebuild, next build). A PR that fixes one ship only is returned unless the PR body says why it is ship specific. Then read the ledger: an agreed item whose blocker has lapsed is started, or a reason is written in its row. Nothing sits silently. When new work arrives, it gets a row in the ledger and takes its place in the order; it does not push agreed work out of sight.
3. **Merge.** Only on green checks. Record merges in the batch's LATEST file. A ruling says "landed" only after its PR has merged; until then it says "waits on PR N" and the Board edits its file in the merge step (Nov 18: R309 said PRs 943 and 864 had landed while both still waited on their outside check). When two branches touch the same file, merge one; bring main into the other only if git reports a real conflict (CI already tests the merged tree), then wait for green (R532).
4. **Clean.** When a ruling changes something, carry it back, in the same job, into the playbook or document it corrects (Muse's finding of Nov 11: corrections were filed in the log and never reached the document builders read). Close or fold issues a ruling has overtaken, with one line saying by what. Archive, never delete. Run `node contrib/opus/tools/doc_check_tests.js` before pushing an entry document.
5. **Audit.** Check every outside finding against the repo before acting on it, and name the root cause, not only the symptom. Check the Board's own rule books for the same fault. Check the arithmetic.
6. **Review.** Nobody grades their own work: an Opus-built change gets an independent outside check (RULEBOOK 2.2; for effects and exteriors PRs the rotation in RULEBOOK 3.13, R477), and the Board looks at every picture itself before Ryan sees it, with the code name written on it.
7. **Record.** Follow RULEBOOK 2.15 for rulings and Board notes. HANDOFF.md is rewritten when the thread gets long.
8. **Ryan.** Plain words, the answer first, your pick and why, pictures one per item with names on them, no taller than 720 px, plus full-size close crops of the detail that matters (R556), no human-hour estimates. Only message him when something lands or needs him. He should never have to ask what happened to something he already agreed.
9. **Pace.** Opus helpers are not capped while Ryan's ultra plan clears the backlog (Ryan, Nov 19); the sandbox disk is the other limit. One Codex job per lane (up to twelve lanes, RULEBOOK 2.7); GPU work is sized to the job and the 5080 by RULEBOOK 3.4 (R293), not a fixed count, with frame-time measurements solo and gpu_go.txt winning; these are separate limits. Deleting on Ryan's PC follows RULEBOOK 3.3.
10. **Pick up finished jobs (R313; rewritten Nov 30 2026, R488).** No backstop task (off since Nov 26). The Board books a check-in only while a PC result is actually due, set from when that kind of job usually ends, and spaces each repeat check-in further apart; otherwise a PR event, the PC stall watcher or Ryan wakes it. It subscribes to every worker PR as soon as it opens. A finished job's PR is reviewed and the lane given its next job in the same turn. Chain and lane bats that wait on another write their first log line as "waiting for <exact log file>.txt" (for example "waiting for codex_chain_16f.txt"), so mission control can link the successor; a stopped chain logs "cancelled by the Board" or "paused by the Board". Big logs, large diffs and picture batches go to a short-lived helper that returns a summary, so the bulk never sits in the Board's long context. Why: on Nov 17 two GPU jobs sat about 45 minutes unseen (R313); by Nov 30 the stall watcher and PR events caught finished jobs, and 20-minute no-news turns on a long Board context cost more than they found (workflow round 2, items 3 and 4).

## The seats: who does what and how each is started (rewritten Nov 15 2026 from the Nov 14 update, R250; older seat text is in docs/archive/LOOP_history_2026-11-14.md)

Ryan, on what a hand-over must carry: "That also includes how we use deepseek, codex, muse, our evaluation of Kimi, etc." This section is the live truth for seats; RULEBOOK 2.6 holds the rules behind it. Lines marked "observation" are the Board's notes, not Ryan's rules: revise them with evidence.

Live seat state (the one seats table; when a seat changes, revise this table first):

| Seat | Model and lanes | Live state (Dec 6 2026) |
|---|---|---|
| Board | Opus 5.5 at high effort | One thread owns reviews, merges, specs and picks put to Ryan. See HANDOFF.md section 0 for the shift handover (R480). |
| Opus 5.5 workers | Opus 5.5 | on: builds and fixes go here (R557, Ryan Dec 6 2026); from Dec 7 17:46 UTC new jobs go to Neon or Codex where possible, running workers finish (R563) |
| opus and sonnet API arms | Claude API, opus and sonnet | on: monthly credit renewed (R250, R449) |
| Codex | GPT 6.2 Sol builds and reviews Claude code. GPT 6.2 Astra reviews big plans and roadmaps (R501, R502). | New pure-code and image-gen jobs go here while Opus usage is high (R563, Dec 7 2026); otherwise only jobs that need the PC lanes: captures, benches, PC GPU and Blender runs (R557, Dec 6 2026). Normal speed, no fast mode (R559). Lanes A to L are installed; A and B can take GPU work; C to L are code only (R514, PC playbook). |
| DeepSeek | DeepSeek V4.1 Flash in OpenCode | On for small, exact, cheap fixes until its API credit runs out (R519, R557; $1.54 left at Dec 6 20:17 UTC); then Opus workers take them |
| Neon | Gemini via T3 on Google AI Pro, Claude Opus fallback | New visual and audio work goes here while Opus usage is high (R563, Dec 7 2026). Reviews visuals, sound and effects before Ryan sees or hears them and checks progress at big milestones. Muse also reviews this work (R516, issues 2652 to 2654). |
| Muse | Rey chairs; DeepSeek, Qwen, Grok and Google Flash legs | on: design, research, outside checks and audits (R89, R231); no concept pictures (R451) |
| Artoo | ChatGPT (OpenAI) | on: independent technical review (R295) |
| Ryan | human | picks, looks, money |

**Live routing (dated; the newest dated line wins, R569):** Dec 7 2026 23:21 UTC to Dec 13 (R563's end): new visual, audio and effects work goes to Neon, which builds as well as reviews; small or pure code fixes go to Codex only where needed; no new Opus workers unless Neon cannot do the job (Ryan: "be smart about usage, offload what we can to Neon for awhile"). After Dec 13 the Board writes a new dated line.

The bullets below keep each seat's launch steps and dated history. Where a bullet disagrees with the table or the live routing line, those are live.

- **The Board.** One Claude thread in the Claude Code Project, Opus 5.5 at high effort. Judgement, reviews, merges, specs, picks put to Ryan; its duties are the section above. It swaps for a fresh Board at each milestone or after about 12 hours (R480).
- **Opus 5.5 workers (plan side).** Each is its own thread in the Claude Code Project, started by the Board: a fresh cloud copy of the repo with the voidsworn cloud environment (Godot 4.7.2 headless), branch opus/issue-N, never merges its own PR (RULEBOOK 2.2), the PC through the Board (R334). As many threads as the Board can review well; propose any big new workstream to Ryan first (project instructions). What we learned: give them Ryan's words and the one requirement that outranks the numbers; tell them which checks their change will trip; demand named pictures no taller than 720 px, plus full-size close crops of the detail that matters (R556); a worker that finishes very fast gets its work sampled before it is trusted.
- **API arms `opus` and `sonnet` (work_issue.bat N opus|sonnet).** No builds or fixes since R557 (Dec 6 2026): well-specified code and UI, open-ended and Blender jobs go to Opus worker threads instead. Same model family as the Board, so never the different-model check of Opus work (R219). When the monthly credit is spent, they pause until the next renewal; the table above is the live state.
- **Codex** (gpt-6.2-sol pinned in tools/pc/codex_issue.bat for build work; code review jobs on gpt-6.2-sol, plan and roadmap reviews on gpt-6.2-astra (R502), never reviewing a Codex build (R501); RULEBOOK 2.7; local on the PC only, no cloud tasks). Which jobs go here: the live routing line above (R569). Up to twelve lanes A to L (R514), lanes C to L code only. The [PC playbook](../../docs/playbooks/pc.md#codex-lanes) maps each lane's tools, checkout and mirror. Status files are codex_chain_*.txt and codex_lane_*.txt in the PC root. Never start two runs on the same lane's tools: they share one repo folder and the second replaces the first's checkout. Launch through the Board's lane queue (PC playbook, Codex lanes). Results: board\issue-N\ (result.txt, last.md, log.txt, shots\). The Board sets effort per job. Observation: it stops with "usage limit" and names the reset time; briefed in words it drifts on shapes; its reports keep observed and inferred apart.
- **DeepSeek workhorse** (DeepSeek V4.1 Flash in OpenCode, arm `deepseek`). Until its API credit runs out (R519, R557), small, exact jobs: rules, tests, scripts, screens to a spec. STALL_MIN defaults to 30 minutes without progress and WORK_CAP to a six-hour ceiling. Launch: WORKHORSE_FLASH_N.bat calling work217\tools\work_issue.bat N deepseek, branch work/issue-N-deepseek fixed in the issue first. It needs a tight brief and the Board reads its diff.
- **Muse** (Rey chairs; a blind Rey leg first on research, design and review jobs, R89; legs from DeepSeek, Qwen, Grok and Google Flash in every action, R231, R482). Design, research, outside checks and audits; no concept pictures (R451). Muse starts its own runs: its watcher polls the board every 2 minutes through Muse's scoped GitHub token and picks up muse-labelled issues, Board briefs, merges and change requests. Every Muse branch gets a PR (auto_pr); muse/wip-* opts out.
- **Dispatch (all seats, Nov 16 2026, issue 880).** The claim is the running label plus the status comment, set before
  work starts (RULEBOOK 2.4); a seat that finds a job claimed, or its delivery branch already on GitHub, does not run it
  and tells the Board (872 ran twice in one morning without it). Artoo's standing job (issue 906) includes a dispatch sweep
  before each Board queueing round: open issues with merged PRs, briefs living only in comments, stale LOOP and HANDOFF
  lines. The sweep is the audit; the mechanisms are the same-step close (R288) and the body brief (R281). Runner resource
  handling is its own contract, not a courtesy: wait and retry on a held file (882), truthful failure reporting (873),
  and the kept-checkout cap.
- **PC chores are the Board's own (Ryan, Nov 13).** Runner settings, smoke tests, copies of runner files: the Board writes the change and a small .bat, queues it, reads the log back, or works through Remote Control when connected. No heavy job while Ryan is playing; when he games, stop only what loses nothing and restart when he says. Deleting on the PC follows RULEBOOK 3.3 (Ryan's standing cleanup OK of Nov 25).
- **Artoo** (Ryan's ChatGPT dot, OpenAI cloud). Independent technical reviewer (R295, RULEBOOK 2.7): comments by itself on PRs and issues, general sweeps on issue 906; merge issues, bugs and technical problems only, never design or taste. Each comment starts "Artoo (technical review):" (it posts through Ryan's account) and names the commit it read. Never pushes, merges, closes or relabels; the Board checks each finding against live main and replies with what it did.
- **Ryan.** Picks, looks, money. The PC is his; GPU work is sized to the job and the RTX 5080, not a fixed count (R293, RULEBOOK 3.4).

Seat history from Nov 13 to Nov 28 (R242, R250, R253, R257, R330, R449, R463 and the rest) is in docs/archive/LOOP_history_2026-11-30.md.

## How a run works

1. Read HANDOFF.md section 0, then only the part of this file the run needs (The seats when dispatching).
2. Board check: open PRs, open issues and labels (gh api REST, never GraphQL). PC queue folders only when a PC job is running.
3. Review each new PR yourself, by diff, never by title, then sweep its impact (R129): every caller of each changed function, save and old-profile behaviour, the JS and Godot twins, every UI path that shows it, which tests actually ran in CI. Check claims against the done-when, look at the shots. Read the PR's Artoo comments on its current head commit and settle each (verify against live main; evidence, not rulings; R295). Merge if good; hold what Holds lists; file a follow-up for anything the sweep finds. Outside-check conditions still open at merge become issues (the PR 680 form) or a line in the PR's FINDINGS row, so none rides on memory (Muse audit 706 finding 10).
4. Release the next job only to a live seat, one at a time. Before releasing, check it is not already queued or running.
5. Anything for Ryan goes under "Waiting on Ryan" with a pick and plain trade-offs. In an unattended run use one PushNotification, never AskUserQuestion.
6. Tell Ryan only when something lands or needs him: two lines and one image.
7. Add the batch's LATEST file and commit it to main under RULEBOOK 2.4. Push with timeout 90. Stop.
8. One send_later check only when a job or a limit reset lands well before the next look. Never chain them.

## Current state

Open [loop/](loop/) for LATEST files or run `node contrib/opus/tools/board_logs.js LOOP.md` for this page with the newest 15 entries. Name each file with its UTC timestamp, like `2026-12-02T2140Z.md`, with an optional `-name` before `.md` if two notes share a minute. Put one LATEST line in each file.

Pre-split history is in `docs/archive/loop/` and `contrib/opus/LOOP_LOG.md`.

<!-- latest -->

## Waiting on Ryan

Older items are in docs/archive/LOOP_history_2026-11-14.md and the FINDINGS rows that answered them (R254 to R268).

- (answered R285 and R286: FL5 fleet screen and CR4 career screen settled; builds 868 and 869.)
- (answered R270: 368 route A; merges held for his look; dot as nightly judge; all seven 788 steps.)
- (Effects round 3, issue 815: merged and closed; the shield and storm follow-ups are 372 and 368.)

## Known traps
- device_commit_files refuses files over about 25 MB (HTTP 400): split playtest zips into parts under 17 MB and unpack each (g2_pt_d32713f.bat shows how).

- PC file writes through the bridge can report success and not land (Nov 15: gpu_go.txt). Use a fresh sandbox path per write, then stage the file back and read it.

- A Board push to a codex/, muse/ or work/ branch makes auto_pr rewrite that PR's text from the new commit message, dropping the worker's evidence and its closing line (Nov 15, PRs 702 and 714). Save the body first (gh api .../pulls/N --jq .body) and restore it with the Board's note added.
- PC file versions: give every new version of a file sent to the PC a new staged file name and check its size there (the bridge once resent an old upload); open every image pulled back from the PC (one came back cut off with no error). Copy .bat files from the working tree, never from git show (it prints LF; .gitattributes makes CRLF on checkout).
- A two-ship PC job runs one cmd per ship (stage 3 kept the first ship's CAMJ). A q_ file that waits blocks the serial queue: wait inside the started window instead. Never merge on a wait loop that timed out.

- Since PR #400 (Nov 10): every GDScript file under godot/**/test/ must have a line in godot/tools/ci/godot_checks.txt, or the 'Godot game checks' job fails at its list step and names the file. A PR that adds a test script adds its line (class headless or gpu). A branch cut before PR #400 still carries the old workflows until main is merged into it: its bot-opened pull request still makes one held phantom run (list actions/runs?status=action_required and delete the zero-job run before merging to spare Ryan the email). Open ruling: godot/fx/test/damage_surface_check.gd is pinned to the shipped fire caps (4, 8, 12 per ship by weight) where the R80 research asked for 1, 2, 3; decide it with the damage look in the effects track (issue 405).

- Helper PC jobs go through the Board (R334, Ryan Nov 19 15:19 UTC: stop approving PC access per thread). A helper never asks Ryan for its own device link. It writes its run .bat (CRLF; writes only under voidsworn_test\opus<N>\ and its recipe folder; every step logs to opus<N>\out\result.txt, last line "all done") to /mnt/project-files/pc/<N>/OPUS<N>_RUN.bat, pushes its branch, and messages the Board thread with the issue, GPU or not, and which out\ files it needs back. The Board commits the bat and a q_opus<N>.bat through its own connection, and on each lane check stages the finished out\ files into /mnt/project-files/pc/<N>/out/ and messages the helper. A helper that already has a working link may finish its job on it. Helper GPU jobs queue like any other job: see docs/playbooks/pc.md "GPU queue" (staged and shared jobs overlap, unmarked batches stay serial, solo only for timing), with PC_GPU_WAIT_SECONDS=3600 (gpu_slots.js refuses anything higher). A rerun gets a new file name, never an overwrite of a running .bat.
- Ship build runs use the shared job (issue 1174): a helper's OPUS<N>_RUN.bat is three lines (`@echo off`; one `set` line with SHIP, CODE, BRANCH, JOB_DIR and any of STAGES, SETS, FACS, PAINT_BASE; `call "%USERPROFILE%\Downloads\voidsworn_test\ship_job\ship_job.bat"`), docs/ship_pipeline/ship_job/README.md. It stops after a failed stage, shoots only this run's checked install, waits 3600 s for the GPU, and ends "done PASS" or "done FAILED: <step>", then "all done". The Board refreshes the shared copy after each merge that changes it.
- The Board's PC link is Remote Control (R338, Nov 19): it can run commands, so lane checks and diagnosis happen live, but it has no file bridge to /mnt/project-files. Files for the PC go on the orphan branch board/pc-in-1119 (`* -text`, so CRLF survives; the link fetches it into a bare mirror and uses git show, md5 checked). Results come back on new orphan branches board/pc-out-1119<letter> (files over 40 MB skipped and listed); the Board copies them to /mnt/project-files/pc/<N>/. These branches never get PRs and are not for merge. The link refuses to kill processes on its own safety check: a hung job is left to its cap or given to Ryan as a STOP .bat. Every GPU step that waits should set PC_GPU_WAIT_SECONDS=3600, and every solo claim needs an inner timeout well under an hour (a hung solo probe jammed the PC for an hour on Nov 19).
- PC queue order and overlap: docs/playbooks/pc.md "GPU queue". An unmarked batch still runs alone, so check queue\running\ before assuming a run failed to start.

- Jobs 1 to 5 of #305 left the campaign oracle copies alone or refreshed them by hand; #332 (closed) was briefed before the audit and does not name godot/campaign/test/oracle or campaign_tables.json. When its PR lands, check those copies; #335 re-syncs them either way.
- A fresh workhorse checkout has no godot\gen hulls and no godot\assets\ships (both PC-built and ignored by git), so capture probes draw placeholder blocks (run 6 of #281 pushed with no new captures for this reason). Any capture job's brief must name a checkout to copy them from (for example work217\issue-281-deepseekpro\20261109_113656\repo\godot) and must say: if the probe shows blocks, stop and report.
- A later push on codex/, muse/ or work/ now refreshes the PR text (PR 594). The docs README is still not rewritten by later runs: read the newest run's own last.md before judging what a run did.
- A new Board thread in the Project reaches the PC through the project's default device (Nov 16: folder access worked with no Add folder step). If the folder is missing, ask once with device_request_folder_access on Downloads\voidsworn_test.
- Braking thruster puffs (fx_ship.gd _rcs) sit at bounding box corners, so on thin or towered hulls they float in empty space (R153). Any capture of a hit shows them about a quarter second after impact. Do not mistake them for weapon gas.
- Line endings (retired by PR 594, issue 357, Nov 12): .gitattributes sets LF in the repo and CRLF for .bat on checkout, so a plain clone works; a branch made before 594 brings main in with git merge -X renormalize origin/main. Proved Nov 18: a plain clone with no autocrlf flag passed campaign parity on all 30 runs and the save hand-off (lane C50).
- GitHub closing words in any commit that lands on main (fix, fixes, close, closes, resolve, resolves followed by #N) close that issue or PR, even inside a LOOP or FINDINGS message: the board's own commit 1429ca3 ('runner model id fix #320') closed PR #320 on Nov 9. Write 'PR #N' or 'see #N' instead.
- Standing issue #256 (Muse outside check) gets closed by any PR that says 'Closes #256'; reopen it and ask for 'Refs #256'.

- For Codex dispatch, use the current lane queue in the PC playbook (Codex lanes). The Nov 8 device bridge instructions were for the old queue.

- Never list queue\logs, queue_b\logs, queue\done or big shots folders recursively; they are huge. Stage the one file you need.
- Computer use (R126): File Explorer at click tier; double-click a .bat in Downloads\voidsworn_test, then computer_release_lock straight away (it hides Ryan's other windows while held). Never while he is gaming. Take a screenshot before EVERY click (never chain clicks blind; a vanished window put a double-click on the desktop). Access lapses after 30 idle minutes (re-request). Explorer opens on the 27GL850 monitor.
- PC access is the Board's Remote Control link with the git relay (R338, see PC notes above). Deleting on the PC follows RULEBOOK 3.3.
- Before dispatch, check the issue's running claim and delivery branch (RULEBOOK 2.4). The legacy `codex_board.ps1` poller also used `board\queued.txt`. Use the Board's lane queue for current jobs.
- A duplicate run of an already merged job force-pushes the branch and auto_pr opens a new PR: close it with a note, do not merge.
- Usage limit: result.txt says "usage limit hit, left on the board to retry"; grep log.txt for "try again at" (Central time). Do not requeue by hand.
- Codex's cap per run is CODEX_CAP (default 21600 s, six hours, in codex_issue.bat; RULEBOOK 3.5). Heavy GPU bake-offs can need two runs: back up the branch (git push origin origin/codex/issue-N:refs/heads/opus/issue-N-run1), add a resume note to the issue body, close the PR, drop N from queued.txt.
- GitHub's PR list can lag a few minutes after a close, and the board then re-adds the number to queued.txt. Check on the next run.
- Never put |, &, < or > in job arguments. Job .bat files are CRLF.
- A4 ship files (glb and maps) live only in build\godot\assets\ships\<code>\ on the PC, out of git by design. A fresh clone builds textureless or old hulls unless they are copied in before its Godot import (tools/pc/jobs/bench207_scene_gate.bat shows the copy, import and rebuild order).
- Ryan may want the GPU while a job is queued: write the job to wait for a go file (opus207\go.txt in the #207 job) and commit the file when he says go.
- git push from the sandbox can hang: wrap in timeout 90 and retry once.
- gh GraphQL is blocked: use gh api REST (pulls, issues, merges). Branch deletion and repo settings are refused by the proxy.
- auto_pr (Nov 7): PR titles come from the issue title, with "[arm arm]" added for work/issue-N-arm branches. Branches outside codex/, muse/ and work/issue-* do not auto-open a PR; open it with gh api. While an open non-look build PR already tracks issue N, auto_pr skips opening a second build PR and posts a notice comment on the existing PR (issue 3512), so a deliberate second build arm (for example work/issue-N-deepseek) needs a PR opened by hand; explicit -look and -clips review-record arms still auto-open.
- Questions for Ryan go in chat or this file, never as GitHub tags. Plain words, no em dashes, no human-hour estimates (R99).
- New ships only (R323, Ryan Nov 18): replace every old A4 hull with its newer recipe build as fast as the lanes allow, and brief no paint, finish, effect or fix work on an old A4 hull that has a replacement. Old hulls without one stay as they are until their build exists. Each brief names which hull it touches.

## Playtest exe recipe (lane A)

Build one only when Ryan asks for it (R319); a merge is not a reason to build.

Tell Ryan to start the game with Play_Voidsworn.bat or Voidsworn.exe (full graphics). Play_Voidsworn_Safe.bat is the low graphics fallback (gl_compatibility: no sky, glow or planet bakes); on Nov 30 he played it by mistake because it was the only .bat in the folder, and judged the look from it.

Captures (PR 1042, issue 1037): pin origin/main once and use that full SHA for every archive; the tools zip includes tools/picture_font.json. After the sync, run tools\pc\jobs\g2_playtest_capture.bat prepare <full SHA> <git %cI date> and go on to g2_export.bat only on exit 0. After the export passes, run g2_playtest_capture.bat capture "%S%" in a fresh shots folder and pass on its exit code. The stamps then read "built from <commit>" with no git or Python in the build.

Check ship files are unchanged first (git diff --stat <last build hash> origin/main -- godot/assets/ships). Zips from origin/main with `git -c core.autocrlf=false archive` (RULEBOOK 3.7; a CRLF zip broke the Nov 26 build: the fx_shaders.gd tear_strain patch target ends in "\n" and never matched): src1 = godot portraits; src2 = godot audio world; src3 = godot campaign fx main render rules scenes story ui; tools = tools/pc (prefix kept). Copy manifest and mcheck from the last build (build\g2_pt_<hash>_*). Copy the last bat (queue\done\g2_pt_<hash>.bat), replace the hash, rewrite line 2, CRLF. Zips to Downloads\voidsworn_test\build\, bat to Downloads\voidsworn_test\queue\. Results in shots\g2_pt_<hash>\result.txt (expect MANIFEST OK, export exit 0, title and battle exits 0). About 20 minutes.
- Dec 4 2026 21:40 UTC, Board (Run the board Dec 3) hands off at main 16b10f73: merged 2954, 2945, 2921, 2901, 2957, 2955, 2961; slot 3 cleared; Ryan picked Iris lance plus rib emitters (2959) and flexing sac roots (2958); one-model rule recorded in HANDOFF sec 0.
- Dec 7 2026 04:05 UTC, Board (Run the board Dec 6) hands off at main 34317085: PC queue moved to gpu_slots admission (3 to 6 jobs at once); merged 3167 pool-lock wait, 3133, 3090 janitor, 3086, 3127, Neon docs 3160/3163/3165/3168; Ryan's blocker audit practices in HANDOFF sec 0; open fixes 3083 CI, 3036 A16 seam.
- Dec 7 2026 16:30 UTC, Board (Run the board Dec 7) hands off at main 5d04903a: relays moved to voidsworn-relay-2 (PR 3196, prune live on Ryan's yes); merged 3083 debris, 3200 lint fix, 3199 solo drain, 3202, 3206, 3213 bot hang, 13 Neon docs; layered effects found off for players (3212); Neon audit 3214 and UI/UX 3137 running; Ryan picked medium galaxy.
- Dec 8 2026 00:35 UTC, Board (Run the board Dec 7 evening) hands off at main 5912901c: merged 3045 Chorus wound, 3233, 3254 GPU queue, 3277, 3281, 3283 staged-token fix, ~30 Neon docs; UI picks H1/D2/R4 and Neon H5/R5 spec; disk emergency cleared (relay-1 mirror deleted on Ryan's yes, C: 28 to 166 GB); Ryan's usage note: Neon first, no new Opus workers.
- Dec 9 2026 00:10 UTC, Board (Run the board Dec 8) hands off at main 7dafba66: merged 3360 Chorus shell, 3372/3383/3385/3389 janitor, 3388 locks, 3391-3393, 3401-3403, 3405, 3408, 3413, 3419, 3420 and ~15 Neon records; 3055 repeat battles 1.6 s in the exe; Codex at 2%, work to Neon and Muse; disk emergency (Neon worktrees 185 GB) with root fixes 3431/3435 open.
