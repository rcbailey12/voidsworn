# Embers rules and tools audit, Dec 2

Dec 2, 2026 · @Ryan

Read-only audit of the voidsworn repo at main `3a4ed12f`, the Embers project memory, and outside sources, Dec 2 2026. Nothing was changed, posted or pushed. Written so another model can check each claim against the same file line or web page. A Markdown copy, EMBERS\_RULES\_TOOLS\_AUDIT\_1202.md, is in the project files under rules\_audit\_1202.

## Verdict

**The rules mostly agree on what to do. The way they're kept current is what's broken.**

- **The same facts are typed by hand in up to five places, and they drift within hours.** The places are HANDOFF, LOOP, AGENTS.md, RULEBOOK 2.6 and project memory. The facts are which seats are on, which lanes exist, which thread is the Board and the newest ruling. Every earlier audit found this, and hand fixes keep losing (P1-01).
- **Ryan's newest standing picks live only in project memory**, which Codex, Neon and Muse never read. Examples: Neon reviews every visual and sound piece first, and portraits stay on Codex (P1-02).
- **Replaced rulings still read as live.** At least 22 FINDINGS rows were replaced but aren't marked, and RULEBOOK 2.10 still says Neon is dropped and Astra reviews fixes, against R502 and R516 (P1-04, P1-06).
- **Two small bugs cost speed every day.**
  - Jobs marked "low" effort run at "high", because the runner's pattern doesn't accept "low" (P1-12).
  - Every lane mirror fetches all 873 branches, 348 of them dead relay branches (P2-07).

**Top five changes, in order:**

1. Put Ryan's Dec 2 picks and the Neon and queue setup into the repo (P1-02).
2. Make seat and status facts machine-kept: one `seats.yml`, and a HANDOFF status block written from GitHub (P1-01).
3. Fix the effort pattern and the mirror fetch (P1-12, P2-07).
4. Mark replaced rulings and add a lint check. From now on, write new rulings as one-page decision records (P1-06, 3d).
5. Trim RULEBOOK section 3 and delete the dead pieces: `codex_board`, `docs/skills`, stale LOOP lines (P1-14, P2-01, P2-06).

**Tools picks:**

- **Skills:** keep the pinned copies. Pocock's pin is still the newest release. Delete the old Babylon skills folder. Add at most `triage`, `diagnosing-bugs` and `tdd` (3a).
- **Antigravity vs T3:** keep Neon on T3. Google's Dec 1 terms now explicitly allow the official agent inside another app through ACP. Add three guardrails (3b).
- **Code mode:** not a rule or a default. One trial on bulk jobs only. It's experimental and costs more on step-by-step work (3c).
- **Memory and rules in GitHub:** keep AGENTS.md short as the one always-on file. Freeze FINDINGS. Write new rulings as decision records. Put must-nevers in hooks. Run `/doctor prompt-audit` first (3d).
- **Biggest speed lead:** re-test the Codex cloud ban. OpenAI said on Oct 27 that cloud tasks can now pick a model (3e).
- **Biggest quality lead:** a real Godot test runner, and a `godot-verify` that reads the output, since Godot exits 0 after runtime errors (3e).
- **Vercel Board:** don't move the job board. Copy its one good idea, claims that expire, inside the PC runner (3f).

**Needs Ryan:**

- Is the DeepSeek workhorse still a seat?
- Keep Codex Fast on after the burn window?
- Pick Sheets or cards?
- Say yes to pruning the 348 relay branches.
- Run one Codex cloud test and `/doctor prompt-audit` when at the PC.
- Any PC measurements (all PC facts here are unverified).

## How to read this

- **Commit read:** main `3a4ed12f` (Dec 2 2026, 03:52 UTC, newest ruling R518). Every repo link points at that commit, so line numbers stay true after main moves.
- **Project memory:** a copy of the Embers project MEMORY.md read Dec 2 04:20 UTC. Topic notes it links to were not readable from here.
- **Marks:** OBSERVED means I read it in the file or ran the command. INFERRED means I worked it out from evidence I name. UNVERIFIED means it needs the PC or a GitHub page this session couldn't open.
- **What I couldn't open:** the GitHub API for this repo (issues, PR pages, labels, Actions history) answered 403, so seat activity comes from branch names (`git ls-remote`, 873 branches) and PR facts are not checked. Nothing was run on the PC.
- **Picks:** KEEP, CUT or REWRITE. A rewrite gives the new text to paste. Nothing in the repo was changed.

## Part 1: Rules and memory

### A. Where the truth lives

**P1-01. Live status is typed by hand into three files and goes stale within hours. (REWRITE, high)**

- Where: [HANDOFF.md:3](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/HANDOFF.md#L3), [HANDOFF.md:6](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/HANDOFF.md#L6), [HANDOFF.md:45](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/HANDOFF.md#L45), [LOOP.md:38-46](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/contrib/opus/LOOP.md#L38), [AGENTS.md:29](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/AGENTS.md#L29), project memory line 49.
- What it says: HANDOFF section 0 is "true at main a2bc7a2d, Dec 2 00:20 UTC; Board thread 'Run the board overnight Nov 30'" and "R516 is the newest" row. LOOP's seats table is headed "Live state (Nov 30 2026)", names the Board thread "Run the board after the playtest exe", and says Codex "A to F installed. G to J pending setup". AGENTS.md tells every seat "which seats are live today is LOOP.md 'The seats'".
- Clashes with: main was already at R518 three and a half hours later. HANDOFF:45 says lanes A to L (12) are set up. Project memory names the Board thread "Run the board Dec 2". So there are three Board thread names and two lane counts in the files a new seat reads first. RULEBOOK [0.10](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/docs/RULEBOOK.md#L75) asks for one live place per kind of fact, and [2.10](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/docs/RULEBOOK.md#L262) already says hand-kept status lines failed before ("GitHub itself became the one live record of open work").
- Why it matters: every earlier audit (Nov 25, 26, 28, 30, Dec 1) found the same drift. Hand fixes keep losing. A seat that trusts LOOP today would route to lanes and threads that don't match the PC.
- Pick: REWRITE as a system, not a text fix.
  1. One small file, `contrib/opus/seats.yml`, one row per seat: model, lanes, on or off, since, ruling. RULEBOOK 2.6, LOOP, AGENTS.md and HANDOFF point at it instead of restating it. The existing seat-facts lint (Nov 25 audit tool `seat_facts_tests.js`) checks prose against it.
  2. A GitHub Action (or the Board's swap script) writes the machine part of HANDOFF section 0: main sha, open PRs by owner label, issues labeled `running` and `ryan`, newest FINDINGS R number. Humans only write the Board thread name, what is in flight and what waits on Ryan.
  3. New AGENTS.md:29 last sentence: "Who does which kind of work is RULEBOOK 2.6; which seats are on today is `contrib/opus/seats.yml`, changed in the same PR as any seat change."
- Mark: OBSERVED.

**P1-02. Ryan's two newest standing picks, and how Neon and the PC queue work, exist only in project memory. (REWRITE, high)**

- Where: project memory lines 4, 23, 40 and 49 (copy in `rules_audit_1202/inputs/embers_project_MEMORY.md`).
- What it says: (a) Dec 2 01:51 UTC: Neon reviews every visual and sound piece before Ryan sees it, runs the whole-game sound cohesion pass (2652) and a one-look check of ships, effects and sky. (b) Dec 2 02:22 UTC: admiral portraits stay on Codex image generation "so they feel consistent; never move to Neon even when Codex is out". (c) Neon runs through T3 Code with the Antigravity provider in the `t3_neon` clone, falls back to Claude Opus 5.5, and the account swap is T3 Settings > Providers > Antigravity. (d) The Board queues PC Codex jobs through `board/queue_1202.txt` (a Windows path) with lines like "issue run gpt-6.2-sol \[fast\]".
- Clashes with: a search of main finds none of these four in RULEBOOK, AGENTS, HANDOFF, LOOP or [pc.md](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/docs/playbooks/pc.md). RULEBOOK 0.10 says a standing rule comes only from Ryan's words, quoted in FINDINGS and landed in the rulebook. Codex, Neon and Muse never read the Claude project's memory, so they can't follow (a) or (b). [RULEBOOK 2.6 line 202](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/docs/RULEBOOK.md#L202) already routes portraits to Codex image generation, but not the "even when Codex is out" part.
- Pick: REWRITE. Two new FINDINGS rows quoting Ryan, landed in RULEBOOK 2.6 (the Neon row at [line 201](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/docs/RULEBOOK.md#L201) and the pictures row at line 202). Add a "Neon on the PC" section to pc.md for (c), and a "How a Codex job starts today" section for (d) (see P2-06).
  - Paste for 2.6 Neon row: "Neon reviews every visual and sound piece before Ryan sees it, runs the whole-game sound cohesion pass and a one-look check of ships, effects and sky at big milestones (Ryan, Dec 2 2026 01:51 UTC)."
  - Paste for 2.6 pictures row: "Admiral portraits stay on Codex image generation for one consistent look, even when Codex is out; they never move to Neon (Ryan, Dec 2 2026 02:22 UTC)."
- Mark: OBSERVED (absence by text search on `3a4ed12f`).

**P1-03. "The plan" points at a Nov 10 file, and the live roadmap can't be read by most seats. (REWRITE, high)**

- Where: [CLAUDE.md:12](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/CLAUDE.md#L12), [docs/agents/domain.md:10](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/docs/agents/domain.md#L10), [PROGRAM.md](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/docs/playbooks/PROGRAM.md), memory line 12.
- What it says: CLAUDE.md: "The plan is `docs/playbooks/PROGRAM.md`". domain.md: "Area playbooks are in `docs/playbooks/` (PROGRAM.md first)". PROGRAM.md is "The Fable program", written by the Board on Nov 10.
- Clashes with: the live plan is the Nov 30 roadmap (a claude.ai page) plus [backlog\_path.md](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/contrib/opus/plans/backlog_path.md). A claude.ai page needs Ryan's sign-in, so Codex, Neon, Muse and Artoo can't open it. The Nov 28 clean-sheet audit (F3) flagged PROGRAM.md as stale; it is still the pointer.
- Pick: REWRITE.
  - Commit a Markdown copy of the roadmap as `contrib/opus/plans/roadmap.md` (the Board updates it when the artifact changes).
  - New CLAUDE.md:12: "The plan is `contrib/opus/plans/roadmap.md` (copy of the Nov 30 roadmap); the order of open work is `contrib/opus/plans/backlog_path.md`."
  - PROGRAM.md: the playbooks still say "Format: docs/playbooks/PROGRAM.md" (for example [effects.md:3](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/docs/playbooks/effects.md#L3)), so keep only its playbook format part as `docs/playbooks/FORMAT.md` and archive the rest. Change domain.md:10 to "(FORMAT.md first)".
- Mark: OBSERVED (files); INFERRED (other seats can't sign in to claude.ai).

### B. Rulings that were replaced but still read as live

**P1-04. RULEBOOK 2.10 says Neon is dropped and Astra reviews fixes, in the same paragraph that says sol reviews code. (REWRITE, high)**

- Where: [RULEBOOK.md:272-274](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/docs/RULEBOOK.md#L272).
- What it says: "Astra and Muse review each such fix against it (Neon dropped: Ryan, Nov 30 2026, 'we'll have to go back to just Astra and muse'). No model family reviews its own build: a Claude or Opus build gets a Codex review (sol for code, Astra for plans, R502)".
- Clashes with: Neon is back (memory line 7, Dec 1) and is now the review seat for visuals, audio and effects ([R516](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/contrib/opus/FINDINGS.md#L506), landed in 2.6). R502 limits Astra to big plans. The paragraph tells a reviewer two different things.
- Pick: REWRITE to: "The issue body carries that trace before any build run. Reviews follow 2.6 and 3.13: no model family reviews its own build (R501); Codex code reviews run gpt-6.2-sol and big plans go to gpt-6.2-astra (R502); visual, audio and effects fixes also get Neon and Muse (R516)."
- Mark: OBSERVED.

**P1-05. LOOP's seats row still says Astra reviews Codex work. (REWRITE, medium)**

- Where: [LOOP.md:43](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/contrib/opus/LOOP.md#L43).
- What it says: "GPT 6.2 Sol builds, GPT 6.2 Astra reviews (R483)".
- Clashes with: R502 (sol for code reviews, Astra for plans).
- Pick: REWRITE (or replace the whole table with the seats.yml pointer from P1-01): "GPT 6.2 Sol builds and reviews code; GPT 6.2 Astra for big plans and roadmap only (R502)."
- Mark: OBSERVED.

**P1-06. Replaced rulings aren't marked SUPERSEDED, and nothing checks for it. (REWRITE, medium)**

- Where: [RULEBOOK 0.10](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/docs/RULEBOOK.md#L75) (the marking rule); FINDINGS rows [R483](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/contrib/opus/FINDINGS.md#L473), [R487](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/contrib/opus/FINDINGS.md#L477), [R495](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/contrib/opus/FINDINGS.md#L485), [R501](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/contrib/opus/FINDINGS.md#L491).
- What it says: 0.10 says to mark a replaced row SUPERSEDED. By hand I found four live-looking rows that were replaced: R483 (Astra reviews code) and R501 ("Astra stays the Codex reviewer") by R502 two minutes later; R495 (playtest after phases 0 to 4) by R515; R487 (ring dropped on Glasswrights only) by R518. A text search for rows that say "replaces", "supersedes", "narrows" or "instead of" another R number finds 18 more pairs where the older row has no mark (for example R463 over R449, R484 over R465, R509 over R486). Only 17 of 476 rows carry the word SUPERSEDED.
- Clashes with: AGENTS.md tells seats to look rows up by R number. A seat that looks up R483 or R501 gets the old answer.
- Pick: REWRITE. One pass to mark the 22 rows. Then add one check to the memory lint: when a row's text says "replaces Rnnn" or "supersedes Rnnn", row Rnnn must contain `SUPERSEDED by Rnew`. New rows name what they replace in a fixed form ("Replaces: R483") so the check is exact.
- Mark: OBSERVED (the four by hand); INFERRED (the 18 from a text search; a few "narrows" pairs may be partial, not full, replacements).

**P1-07. Time windows that ended still read as rules. (CUT, medium)**

- Where: [RULEBOOK.md:131](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/docs/RULEBOOK.md#L131), [R513](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/contrib/opus/FINDINGS.md#L503), [R514](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/contrib/opus/FINDINGS.md#L504), [codex\_issue.bat:134-138](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/tools/pc/codex_issue.bat#L134), memory line 49.
- What it says: 2.1 still says post-playtest work lands "by about Nov 30 2026 16:00 UTC ... narrowing R465 for that window". R513 and R514 opened a Codex "burn window" until about Dec 1 24:00 UTC (Astra prep jobs, Fast tier). R514 landed as the optional `CODEX_FAST` switch in the runner.
- Clashes with: both windows are over. Memory shows the Board still writing "\[fast\]" queue lines on Dec 2. The switch is fine to keep, but whether Fast is still the default after the window is a usage call nobody recorded.
- Pick: CUT the 2.1 window sentence. Add a convention: a ruling with a time limit carries `Expires: (UTC time)` and the lint flags expired text still in RULEBOOK. Ask Ryan once: "Keep Fast on by default after the burn window?" (see Part 3e for what Fast costs).
- Mark: OBSERVED (text); INFERRED (Fast still in use, from memory line 49).

**P1-08. "Nobody grades their own work" and "the Board may merge its own PRs" sit in the same rule. (REWRITE, low)**

- Where: [RULEBOOK.md:133-137](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/docs/RULEBOOK.md#L133).
- What it says: 2.2 is titled "Nobody grades their own work", then says "The Board may merge its own pull requests once checks are green (R452); visual and gameplay changes still go to Ryan's pictures or an outside review first".
- Clashes with: R501 ("no model family reviews its own build"). It reads as an exception for small Board PRs, but it doesn't say so, and code changes that aren't "visual or gameplay" (runner, CI) fall through.
- Pick: REWRITE: "The Board may merge its own docs, rules-text and process PRs once checks are green (R452). Any Board-built change to game code, tools, CI or assets gets a Codex sol review first (R501)."
- Mark: OBSERVED (text); INFERRED (that R452 was meant to be narrow).

### C. Seats that drifted

**P1-09. The rulebook and four playbooks still route work to DeepSeek and Sonnet, which look idle. (ASK RYAN, then REWRITE, medium)**

- Where: [RULEBOOK.md:197](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/docs/RULEBOOK.md#L197), [RULEBOOK.md:207](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/docs/RULEBOOK.md#L207), [LOOP.md:44](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/contrib/opus/LOOP.md#L44), [effects.md:156](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/docs/playbooks/effects.md#L156), [effects.md:175](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/docs/playbooks/effects.md#L175), [sound.md:77](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/docs/playbooks/sound.md#L77), [ships.md:748](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/docs/playbooks/ships.md#L748), [deaths\_and\_hits.md:582](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/docs/playbooks/deaths_and_hits.md#L582).
- What it says: "Well-specified code ... DeepSeek V4.1 Flash workhorse on the PC"; "Route small, exact jobs to DeepSeek and mid-size jobs to Sonnet"; LOOP: DeepSeek "on". The playbooks name "Codex or DeepSeek" or "opus/deepseek" for code parts.
- Evidence of actual use (branch names on GitHub, Dec 2): newest DeepSeek workhorse branch `work/issue-2194`, newest API-arm branch `opus/issue-2459`, while Codex is at 2659, Neon 2669 and Muse 2632. About 470 issues have opened since the last DeepSeek job.
- Clashes with: what the Board actually routes. If DeepSeek is off, the docs send work to a seat nobody starts. If it's on, the cheapest seat is being skipped and Codex lanes carry small jobs.
- Pick: one question to Ryan: "Is the DeepSeek workhorse still a seat?" Then either rewrite 2.6, LOOP and the four playbook lines to "Codex (lanes C to L) for well-specified code" or tell the Board to use it again for small exact jobs (faster queue for Codex). Move the Kimi, Fable and "superseded, kept so nobody follows them" lines ([RULEBOOK.md:211-220](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/docs/RULEBOOK.md#L211)) out of the rulebook into FINDINGS; they are history.
- Mark: INFERRED (activity from branch names only; PR pages not readable).

**P1-10. "Argon stays off" and similar lines for services Ryan cancelled. (CUT, low)**

- Where: [RULEBOOK.md:307](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/docs/RULEBOOK.md#L307), [tools/pc/kimi\_code\_key.bat](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/tools/pc/kimi_code_key.bat).
- Pick: CUT 2.16 and the Kimi key script. Keep one line in 2.6: "Not seats: Kimi (R257), Argon (R216)."
- Mark: OBSERVED.

**P1-11. The job block's owner list leaves out Neon. (REWRITE, low)**

- Where: [AGENTS.md:47](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/AGENTS.md#L47) vs [.github/ISSUE\_TEMPLATE/job.md:9](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/.github/ISSUE_TEMPLATE/job.md#L9) and [issue-tracker.md:8](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/docs/agents/issue-tracker.md#L8).
- What it says: AGENTS.md "Owner: codex | muse | opus"; the template and label list include neon.
- Pick: REWRITE AGENTS.md:47 to "Owner: codex | muse | opus | neon".
- Mark: OBSERVED.

### D. Mismatches that cost speed

**P1-12. The rulebook says "low effort for well-specified code", but the runner can't run low. (REWRITE, high for speed)**

- Where: [RULEBOOK.md:300-301](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/docs/RULEBOOK.md#L300), [codex\_issue.ps1:151](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/tools/pc/codex_issue.ps1#L151).
- What it says: 2.14: "high for the Board, audits and design passes; medium for first builds judged by eye; low for well-specified code". The runner reads `Effort (Codex):` with the pattern `(xhigh|high|medium)` and starts every other value, low included, at high.
- Clashes with: the job that should be fastest runs at high effort. The Nov 30 roadmap check listed "allow low effort, fix the job template" as Board item 13; it hasn't landed.
- Pick: REWRITE the pattern to `(xhigh|high|medium|low)` (add `minimal` only if gpt-6.2-sol accepts it, see Part 3e) and put the allowed values on the template's Effort line. Move 2.14 itself out of the rulebook into the job template, since its own text calls it "an operating note, not a rule".
- Mark: OBSERVED (code); INFERRED (time saved per job; not measured).

**P1-13. The pause rule names lanes that no longer match. (REWRITE, low)**

- Where: [RULEBOOK.md:564](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/docs/RULEBOOK.md#L564) vs [pause\_all.ps1:28](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/tools/pc/pause_all.ps1#L28).
- What it says: the rule waits for "main, B to F and DeepSeek work217". The script already covers board to board\_l plus work217.
- Pick: REWRITE the rule to "every lane's runner (main and lanes B to L, plus the DeepSeek folder)", or better, "every lane listed in pause\_all.ps1", so the text can't drift again.
- Mark: OBSERVED. The code is right; only the text is stale.

### E. Size and placement

**P1-14. Almost half the rulebook is PC how-to, not rules. (REWRITE, medium)**

- Where: [RULEBOOK.md section 3](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/docs/RULEBOOK.md#L362) (43 KB of 93 KB), especially 3.3 (lines 362 to about 493, the janitor design), 2.14 (an operating note by its own words), 3.14 (material and sound laws under "PC and tools").
- Clashes with: AGENTS.md "only the section your job needs"; RULEBOOK 0.10 (operating notes belong outside the rules). The Nov 28 audit (F11) called 3.3 "a janitor design, not a rule set"; it has grown since.
- Pick: REWRITE. Keep 3.3 as five rules: what the janitor may delete without asking (R455), what it never touches (Ryan's files, live lanes, work in progress), save patches first, the about 400 GB target (R505), and stop and ask for anything else. Move the rest into [pc.md](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/docs/playbooks/pc.md). Move 3.14 to `.claude/rules/godot-battle.md` beside 6.9a. Target: RULEBOOK under 50 KB, so a seat that reads one section reads rules, not scripts.
- Mark: OBSERVED (sizes measured with awk on the file).

**P1-15. The sky rule describes the Nov 22 sky and misses the new hero sky. (REWRITE, medium)**

- Where: [RULEBOOK.md:702](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/docs/RULEBOOK.md#L702) (10.11); R512 landed only in backlog\_path.md; [R517](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/contrib/opus/FINDINGS.md#L507) landed only in `contrib/codex/plans/sky_r512_design_1201.md`.
- What it says: 10.11 covers star counts, dust lanes and no nebula. Nothing about the Hollow Sun always in view by campaign stage, one companion per map, or the P1 galaxy and ST-B stars as hero assets with a look-dev sign-off.
- Clashes with: not a direct contradiction, but a worker who reads only 10.11 (as AGENTS.md says to) misses the newest quality bar on the most visible thing in every battle.
- Pick: REWRITE, add to 10.11: "Every battle sky shows the distant Hollow Sun for the campaign stage (1 to 3) and one companion feature, never a second nebula or storm layer (R512). The companion is the P1 spiral galaxy with ST-B stars. The Hollow Sun and the galaxy are hero assets built to a very high bar; Ryan signs off an in-engine look-dev sheet before they are wired in (R517)."
- Mark: OBSERVED.

**P1-16. Rules written for a CI patch that hasn't been applied. (REWRITE, low)**

- Where: [RULEBOOK.md:774](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/docs/RULEBOOK.md#L774), [RULEBOOK.md:788](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/docs/RULEBOOK.md#L788), [.github/workflows/checks.yml](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/.github/workflows/checks.yml).
- What it says: "Once the Board applies the R466 workflow patch ..." and "The R466 workflow patch enforces this once the Board applies it (issue 2341)". checks.yml has no `Rules change:` check.
- Pick: either apply the patch (issue 2341) or change both lines to "Planned (issue 2341):" so nobody counts on a check that doesn't run.
- Mark: OBSERVED.

**P1-17. Stale lines in LOOP's run steps and known traps. (CUT, medium)**

- Where: [LOOP.md:75](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/contrib/opus/LOOP.md#L75) ("the JS and Godot twins"; the browser twin is retired, R405), [LOOP.md:104](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/contrib/opus/LOOP.md#L104) and [LOOP.md:128](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/contrib/opus/LOOP.md#L128) (Nov 8 device\_commit\_files queue method), [LOOP.md:133](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/contrib/opus/LOOP.md#L133) (codex\_board.ps1 queues every unblocked codex issue every 10 minutes), [LOOP.md:95](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/contrib/opus/LOOP.md#L95) ("Waiting on Ryan" holds only answered items).
- Clashes with: the Board queues through a queue file (memory line 49); earlier audits found the codex\_board Startup entry removed (PR 2285). A worker reading LOOP:133 would expect duplicate-run behavior that may no longer exist.
- Pick: CUT those lines. Teach the LOOP roll tool to roll any Known trap older than 14 days unless someone re-confirms it with a date.
- Mark: OBSERVED (text); UNVERIFIED (whether codex\_board still runs on the PC).

**P1-18. A hook switch waits on a condition that may already be met. (ASK BOARD, low)**

- Where: [.claude/hooks/README.md:30](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/.claude/hooks/README.md#L30).
- What it says: "The F9 tip lint switch is off until F6 and the LOOP.md roll land."
- Clashes with: the LOOP roll landed by Nov 30 (PR 2403 per the Nov 30 setup review). F6's status isn't stated anywhere I could read.
- Pick: Board checks F6; turn the switch on or restate the condition.
- Mark: INFERRED.

### F. Smaller mismatches with how Ryan works now

**P1-19. Scope questions: "3 to 5" in the repo, "3 to 10" in Ryan's current preferences. (REWRITE, low)**

- Where: [RULEBOOK.md:106](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/docs/RULEBOOK.md#L106), [AGENTS.md:104](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/AGENTS.md#L104).
- Pick: REWRITE both to "3 to 10 plain multiple-choice scope questions in one batch, each choice saying what Ryan will see or get". Source: Ryan's own Claude preferences as of Dec 2026.
- Mark: OBSERVED.

**P1-20. Pick Sheets twice a day vs cards in the chat. (ASK RYAN, low)**

- Where: [RULEBOOK.md:117](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/docs/RULEBOOK.md#L117) (1.8).
- What it says: non-urgent picks go in two numbered Pick Sheets a day, Morning and Evening, answered as `1=B, 2=Yes`.
- Clashes with: practice. Memory line 17 says review items are shown in the project chat with pictures and he often answers in the Board thread; R515 came from a "Board thread card".
- Pick: ask Ryan which he wants. If cards won, REWRITE 1.8: "Picks go to Ryan as cards with pictures in the project chat or the Board thread, batched when they can wait."
- Mark: INFERRED.

**P1-21. "The Board double-clicks .bat files by computer use." (ASK BOARD, low)**

- Where: [.claude/rules/pc-harness.md:45](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/.claude/rules/pc-harness.md#L45) (3.6); [HANDOFF.md:47](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/HANDOFF.md#L47).
- Clashes with: R338 moved PC control to the Remote Control link, and HANDOFF says stopping a PC process needs Ryan's own typed words in the Board thread. If computer use is no longer how the Board reaches the PC, 3.6 is a dead path.
- Pick: Board states the one PC control path in pc-harness.md and cuts the others.
- Mark: UNVERIFIED (needs the PC).

**P1-22. Two effect rules that overlap. (REWRITE, nit)**

- Where: [godot-battle.md:48](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/.claude/rules/godot-battle.md#L48) (6.9) and [godot-battle.md:94](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/.claude/rules/godot-battle.md#L94) (6.9a).
- What it says: 6.9 says fire and hits are baked flipbooks; 6.9a widens it to "authored assets on the layered effects path". They agree, but a reader has to merge them.
- Pick: fold 6.9's quality line ("never random straight-line sparks, judged on video") into 6.9a and leave 6.9 as a one-line pointer.
- Mark: OBSERVED.

**P1-23. 51 retired browser-game files and three old reports sit at the repo root. (CUT with care, low)**

- Where: repo root (`core.js`, `battle.js`, `sim3d.js` and 48 more .js, .py and .html files); [NEXT.md](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/NEXT.md) (retired), [AUDIT\_v53H.md](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/AUDIT_v53H.md) (56 KB), [PROGRESS.md](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/PROGRESS.md) (78 KB). [README.md:5](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/README.md#L5) calls the browser files "retired, frozen history".
- Clashes with: any repo-wide search by any seat hits them first. But CI still reads some of them: [select\_checks.js:37](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/tools/ci/select_checks.js#L37) lists them as inputs to the R1 rules tests and the naming lint.
- Pick: CUT only together with retiring those check rows (the Nov 28 audit's F14a). Tag the last commit that has them (for example `browser-final`) so they're one command away.
- Mark: OBSERVED.

## Part 2: Skills, tools and the PC

**P2-01. A second, older skills folder still says "Babylon.js". (CUT, medium)**

- Where: [docs/skills/README.md:4](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/docs/skills/README.md#L4); seven skills from `gamedev-skills/awesome-gamedev-agent-skills` at `0a70cfc` (game-feel, audio-design, camera-systems, create-game-assets, performance-optimization, ai-behavior-trees-utility-ai, shader-programming).
- Clashes with: the real skills live in [.agents/skills](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/.agents/skills/README.md) (21 skills, synced to `.claude/skills`; I diffed them and they match). Babylon.js was the browser engine, retired by R405. The Nov 25 audit already called this "a stale tree".
- Pick: CUT the folder. If game-feel and audio-design are still useful, port them into `.agents/skills/` with Godot wording through the normal sync.
- Mark: OBSERVED.

**P2-02. Two upstream skills tell agents to use a label this repo forbids. (REWRITE, medium)**

- Where: [to-spec/SKILL.md:19](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/.agents/skills/to-spec/SKILL.md#L19), [to-tickets/SKILL.md:77](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/.agents/skills/to-tickets/SKILL.md#L77) vs [issue-tracker.md:8-9](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/docs/agents/issue-tracker.md#L8).
- What it says: to-spec says apply the `ready-for-agent` label; issue-tracker.md says "There is no `ready-for-agent` ... label here; never create one." The house notes that fix this live in `.agents/skills/README.md`, which isn't loaded when a skill runs.
- Flagged before: Nov 28 audit F14g. Still there.
- Pick: REWRITE. Have `sync_skills.js` add a short "In this repo" block at the top of every upstream skill when it copies it: owner labels only (`codex`, `muse`, `opus`, `neon`, `ryan`, `blocked`, `running`); no ADRs (use a RULEBOOK edit plus a FINDINGS row); words from GLOSSARY.md. That way an upstream update can't drop the note.
- Mark: OBSERVED.

**P2-03. The skills are pinned with no way to refresh them. (REWRITE, low)**

- Where: `.agents/skills/*/SOURCE.md`: mattpocock/skills at `abeeaf95`, ziva-sh/godot-skills at `f3199da6`.
- Pick: keep the pins (good for stable behavior). Add a monthly job: diff upstream against the pin and open one PR with what changed. Part 3a covers which new skills are worth adding.
- Mark: OBSERVED (pins); INFERRED (no refresh process found).

**P2-04. Whether Codex and Neon actually load the repo skills isn't proven. (CHECK, medium)**

- Where: [.agents/skills/README.md](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/.agents/skills/README.md) says one folder serves Claude Code, Codex and Antigravity. [codex\_issue.bat](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/tools/pc/codex_issue.bat) runs Codex with `--ignore-user-config --ephemeral`.
- Why it matters: if Codex or Antigravity don't read `.agents/skills/` in the way they're launched here, the Godot pitfalls and verify skills only help Claude seats.
- Pick: one test job per seat: ask it to list the skills it can see and quote one line from `godot-verify`. Part 3a has what each tool's docs say.
- Mark: UNVERIFIED.

**P2-05. Hooks only guard Claude seats. (KEEP, with one add)**

- Where: [.claude/settings.json](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/.claude/settings.json), [.claude/hooks/README.md](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/.claude/hooks/README.md), [RULEBOOK 0.11](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/docs/RULEBOOK.md#L84) ("no branch protection on main").
- What it says: guard.cjs blocks risky Claude actions and runs lints. Codex runs with `--approve-for-me`; Neon and Muse have only prose.
- Pick: KEEP the hooks. Move the must-never rules that matter for every seat into checks that run on GitHub (they apply to everyone). Consider a GitHub ruleset on main that requires "All checks" before merge; that's a repo setting, so it's Ryan's yes.
- Mark: OBSERVED (config); INFERRED (risk).

**P2-06. Four ways to start a PC job are written down, and the live one isn't. (REWRITE, high)**

- Where: [codex\_board.ps1:2-4](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/tools/pc/codex_board.ps1#L2) (auto-queues every 10 minutes), [LOOP.md:133](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/contrib/opus/LOOP.md#L133) and [LOOP.md:128](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/contrib/opus/LOOP.md#L128) (queue drop), [pc.md:240](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/docs/playbooks/pc.md#L240) (Node PC daemon, "built; not live until the Board's PC proof"), memory line 49 (the `board/queue_1202.txt` queue file).
- Clashes with: the method the Board uses today (the queue file) is only in memory. Earlier audits asked three times (Nov 28 F4b, Nov 30 P4, roadmap item 13) to delete codex\_board; the files are still in `tools/pc/`.
- Pick: REWRITE. One section in pc.md, "How a Codex job starts today", with the queue-file line format. Delete `codex_board.bat` and `codex_board.ps1`. Decide the daemon: finish its PC proof or move it to archive, so the playbook doesn't carry 80 lines for a path nobody runs.
- Mark: OBSERVED (files); UNVERIFIED (what runs on the PC).

**P2-07. Every lane mirror still downloads all 873 branches, including 348 old relay branches. (REWRITE, high for speed and disk)**

- Where: [runner\_common.ps1:1513](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/tools/pc/runner_common.ps1#L1513) fetches `+refs/heads/*`; `git ls-remote` on Dec 2: 873 branches, 519 under `board/` (348 `board/pc-out`, 156 `board/pin`). [PRUNE\_RELAY\_BRANCHES\_DRY.bat](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/tools/pc/PRUNE_RELAY_BRANCHES_DRY.bat) and the LIVE version exist.
- What earlier audits measured: the 348 relay branches held over 21.9 GB (Nov 25); each mirror carries them. Flagged Nov 25, 26, 28 and 30 and Dec 1.
- Pick: REWRITE the fetch to skip `board/*` (add `^refs/heads/board/*`, Git 2.29 or newer). Then Ryan says yes to the LIVE prune (it deletes the 348 relay branches on GitHub; their pictures already went to the relay repo under R410). Faster lane setup and refresh, less disk on a 2 TB drive with 12 lanes.
- Mark: OBSERVED (code, branch counts); UNVERIFIED (size on the PC today).

**P2-08. Each PC job still re-downloads main at many steps. (REWRITE, medium for speed)**

- Where: `tools/pc/watcher.bat` (no `JW_NO_REFRESH` anywhere in tools/pc); the Nov 30 Board plan (P1) measured up to 21 downloads of main per job.
- Pick: REWRITE per that plan: refresh tools once at job start and set `JW_NO_REFRESH=1` for the steps inside it. Also fixes the hidden risk of one job mixing tool versions.
- Mark: OBSERVED (absence); the 21 figure is from the Nov 30 audit.

**P2-09. Old seat scripts on the PC. (CUT, low)**

- Where: [kimi\_code\_key.bat](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/tools/pc/kimi_code_key.bat) (Kimi cancelled, R257); [janitor\_neon.ps1](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/tools/pc/janitor_neon.ps1) (the Nov 30 review said it stops if T3 is open, which may be why about 66 GB of T3 leftovers remained).
- Pick: CUT the Kimi script. Change janitor\_neon to skip T3 folders that are in use instead of stopping, so cleanup still runs with T3 open.
- Mark: OBSERVED (files); UNVERIFIED (the 66 GB).

**P2-10. Nobody has measured the PC since lanes went from 6 to 12. (CHECK, medium)**

- Where: [HANDOFF.md:45](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/HANDOFF.md#L45) (about 187 GB free after lanes K and L, janitor aims for 400 GB); [pc.md](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/docs/playbooks/pc.md) (lanes wait for 6 GB free RAM). The earlier-audits digest found no file with the PC's RAM, CPU or disk measured; four .bat snapshots were left for Ryan and none came back.
- Why it matters: the speed goal depends on whether 12 lanes are running in parallel or waiting on RAM, GPU slots or disk.
- Pick: next time Ryan is at the PC, double-click the existing `VOIDSWORN_PC_MEASURE.bat` (in this project's files, read-only) and drop the text file into the chat. One number to watch: how often a lane sat waiting for RAM in the last day.
- Mark: UNVERIFIED.

**P2-11. Codex runs isolated, which matters for the tools questions. (KEEP)**

- Where: [codex\_issue.bat](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/tools/pc/codex_issue.bat) exec line: `--ignore-user-config -c windows.sandbox=unelevated --approve-for-me --ephemeral`, model `gpt-6.2-sol` by default ([line 25](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/tools/pc/codex_issue.bat#L25)), 6-hour cap.
- Why it matters: `--ignore-user-config` means anything set in the PC's own Codex config (extra tool servers, profiles) is ignored. Any change from Part 3 (code mode, new skills, tool servers) has to be passed on this command line or in a repo-level config.
- Pick: KEEP the isolation (it's why issue text can't use Ryan's personal setup).
- Mark: OBSERVED.

## Part 3: The tools questions

Each answer starts with the pick and the main reason. The sources and the things I couldn't confirm follow, so another model can check the same pages. Web pages were read on Dec 2 2026. "Undated" means the page shows no date.

### 3a. Better skills from Anthropic, Matt Pocock and others

**Pick: keep the pinned, copied-in skills and trim before adding.** Specifically:

1. Delete `docs/skills` (P2-01).
2. Keep the 12 Pocock skills at `abeeaf9`. That pin is still the newest release.
3. Consider adding only three Pocock skills that match work the team already does: `triage` (issue job board), `diagnosing-bugs` (hard bugs and slowdowns) and `tdd` (paired with a Godot test runner, 3e).
4. Keep the ziva Godot skills.
5. Don't adopt obra/superpowers.
6. Measure the four home-made skills with Anthropic's tools and drop any that cost context but rarely fire.

**Why:**

- Every loaded skill line costs tokens on every turn. Fewer skills that fire reliably serve "faster runs" better than more skills that compete.
- Anthropic's own security guidance says to trust only skills you wrote or got from Anthropic. Pinned, reviewed copies keep that control. The Pocock plugin's auto-update trades it away.

**What the sources say:**

- **Pocock's repo has no release since your pin.**
  - Your pin `abeeaf9` is version 1.3.2 ([commit](https://github.com/mattpocock/skills/commit/abeeaf95660ba9e8b7c753eb38f441ca707a8823)).
  - The repo's current [package.json](https://raw.githubusercontent.com/mattpocock/skills/HEAD/package.json) and [CHANGELOG](https://raw.githubusercontent.com/mattpocock/skills/HEAD/CHANGELOG.md) also top out at 1.3.2.
  - 1.3.0 renamed the `CONTEXT.md` habit to `GLOSSARY.md` and removed `resolving-merge-conflicts` ("nothing replaces it").
- **What's in the repo that you didn't install** ([README](https://raw.githubusercontent.com/mattpocock/skills/HEAD/README.md), undated):
  - `triage`, which "moves issues through triage roles".
  - `implement`, which builds from a spec "using `/tdd` and closing with `/code-review`".
  - `implement-spec`, "running subagents in parallel across a task graph".
  - `diagnosing-bugs`, a "Phase-gated loop for hard bugs and performance regressions".
  - Also `tdd`, `handoff`, `prototype`, `research` and `wayfinder`.
- **The new install route is a plugin with auto-update.** The README says `claude plugin install mattpocock-skills@claude-plugins-official`. It warns that installing by both plugin and `npx` gives every skill twice.
  - Anthropic's [plugin listing](https://claude.com/plugins/mattpocock-skills) shows it in the official marketplace without the "Anthropic verified" badge other plugins carry.
- **Anthropic's trust rule.** From the [skills overview](https://platform.claude.com/en/docs/agents-and-tools/agent-skills/overview) (undated):
  - "Use Skills only from trusted sources: those you created yourself or obtained from Anthropic."
  - "Even trustworthy Skills can be compromised if their external dependencies change over time."
- **What Claude Code's [skills docs](https://code.claude.com/docs/en/skills.md) say** (undated):
  - "Once a skill loads, its content stays in context across turns, so every line is a recurring token cost."
  - "review the `allowed-tools` of skills checked into a repository."
- **Which tools read `.agents/skills`.**
  - Claude Code still doesn't read `.agents/skills` ([issue 31005](https://github.com/anthropics/claude-code/issues/31005), closed, commenters asking to reopen). So your `sync_skills.js` copy into `.claude/skills` is still needed for Claude.
  - Codex reads the folder natively: "Codex scans `.agents/skills` in every directory" ([Codex skills](https://learn.chatgpt.com/docs/build-skills.md)).
  - So does Antigravity: "Antigravity defaults to `.agents/skills`" ([Antigravity skills](https://antigravity.google/docs/skills.md)).
  - T3's Antigravity provider reads it too ([T3 provider doc](https://raw.githubusercontent.com/pingdotgg/t3code/main/docs/user/providers-antigravity.md)). This matters for P2-04: Neon and Codex see the same skills without a copy, but only if the skills' house notes are inside each skill (P2-02).
- **Tools to measure your own skills.** From Claude Code's [weekly digest](https://code.claude.com/docs/en/whats-new.md):
  - Week 36 (Aug 31 to Sep 4 2026) added `/skill-doctor`, which "shows what each of your skills costs in context and how often it gets used".
  - Week 37 added `claude plugin eval`, which scores a plugin against test cases versus a no-plugin baseline.
  - Anthropic's `skill-creator` writes and tests skills ([anthropics/skills](https://github.com/anthropics/skills), whose own note says its samples are "for demonstration and educational purposes only").
- **ziva Godot skills.**
  - The [repo](https://github.com/ziva-sh/godot-skills) has 2 commits, MIT, and no change since your install.
  - Its [blog post](https://ziva.sh/blogs/godot-ai-skills) gives the key point for `godot-verify`: "Godot exits with code 0 after runtime errors."
- **obra/superpowers.** "a complete software development methodology" whose flows are "Mandatory workflows, not suggestions" ([README](https://raw.githubusercontent.com/obra/superpowers/main/README.md)). That would compete with RULEBOOK and the Pocock flow you already chose.
- **Godot tool servers** (MCP) exist but are small third-party projects. Examples: [godot-mcp-runtime](https://github.com/Erodenn/godot-mcp-runtime) (103 stars, screenshots and simulated input) and [hybridindie/godot-mcp](https://github.com/hybridindie/godot-mcp) (44 stars). None comes from the Godot project. Worth a pilot only for Neon's visual reviews.

**Conflicts and unverified:**

- The Pocock repo's current package.json lacks a check script your pinned commit added. That could be a cache or a revert. The history page wouldn't load, so this is UNVERIFIED. The version is 1.3.2 either way.
- `chief-of-staff` is in the 1.3.2 changelog but not the README list, so it may be unreleased.
- ziva's blog post shows two dates (Sep 27 and Nov 10 2026).

**For Embers:**

- P2-01 (delete docs/skills) and P2-02 (house notes inside each skill) come first.
- P2-03: write down a refresh habit. Check for a release above 1.3.2 once a month, read the diff and `allowed-tools`, then move the pin in one PR.

### 3b. Antigravity directly, or through T3 Code, now that Google changed its terms

**Pick: keep Neon on T3 Code. The Dec 1 terms change makes T3 safer, not riskier.** Add three guardrails:

1. Point T3's Antigravity setting at an `agy` installed straight from Google (or confirm T3's managed copy is Google's own download), so "unmodified harness" is clearly true.
2. One person, one account, signed in only through the agent's own Google sign-in. Never shared, pooled, proxied, or with tokens reused anywhere else.
3. If the Board or Codex ever hands work to Neon automatically, do it by running the official agent through ACP or `agy -p`, which the terms now allow.

Use Antigravity directly only for features T3 doesn't pass through: its agent manager, `/swarm`, Dynamic Workflows and the built-in browser. Neon's job (reviewing visuals, sound and effects) needs none of them today.

**Why:** the current terms explicitly allow wrapping the official agent in another app's screen through ACP. That is exactly what T3 does. The earlier rule that made T3 risky was the one Google removed.

**What the sources say:**

- **Today's [Antigravity terms](https://antigravity.google/terms), section 6** (undated; live by Dec 1 2026):
  - Allowed: "running the unmodified Antigravity harness through its supported interfaces", including "wrapping it with a third-party UI", "calling it as a tool or subagent from another harness", and "using the Antigravity CLI in headless mode".
  - Not allowed: using "entitlements or credentials (such as OAuth tokens) provided by the Antigravity service" "directly within third-party software, tools, or services outside the official Antigravity runtime".
  - Not allowed: "repurposing the Antigravity harness to act as a raw model proxy for an external agent loop or inference backend".
  - Penalty: "suspension of your Antigravity access with an appeal path", with "no impact on your broader Google account."
- **Today's [Antigravity FAQ](https://antigravity.google/docs/faq/)** (undated):
  - Headless `agy -p` "including calling it as a tool or subagent from another harness ... is permitted under our Terms of Service."
  - It names ACP as an allowed wrapper: "wrapping it with a third-party UI (for example, via Agent Client Protocol)".
  - The words "consumer plans" are gone.
- **When and why it changed** (second-hand reports of Google staff posts on X, which I couldn't open):
  - [sulat.com, Dec 1 2026](https://news.sulat.com/2026/12/01/antigravity-terms-update/) reports Antigravity's lead announcing "allowing developers to call the AGY harness from other harnesses". It also reports a Google developer relations post: "Only use ACP or headless CLI -p method", "the unmodified version".
  - [i10x.ai, Dec 1 2026](https://i10x.ai/news/google-antigravity-terms-update-other-harnesses-allowed-what-changed) says penalties narrowed to Antigravity access only, with appeal.
- **What the rule was before.**
  - A Nov 9 2026 [forum reply](https://discuss.ai.google.dev/t/terms-section-6-may-a-local-script-run-the-official-agy-cli-when-launched-by-another-vendors-ai-tool/199021) quoted the old FAQ. Wrapping `agy` in third-party apps "is not supported under consumer plans" and "can trigger automated account suspension."
  - A [Nov 8 2026 thread](https://discuss.ai.google.dev/t/appeal-for-antigravity-account-suspension-for-using-official-zed-gemini-acp/198956) shows a Pro user suspended for using the official ACP agent in another app.
- **What T3 does** ([T3 Antigravity provider doc](https://raw.githubusercontent.com/pingdotgg/t3code/main/docs/user/providers-antigravity.md), undated):
  - It runs "Google's official Antigravity ACP agent", manages its own install and sign-in, and can point at an `agy` you install.
  - Its limits screen notes "usage outside T3 Code counts."
- **What direct Antigravity adds.** From the [changelog](https://antigravity.google/changelog.md):
  - Nov 9 2026, v2.31.0: "/swarm to coordinate multiple subagents over a message board".
  - Nov 13 2026, v2.32.0: "Dynamic Workflows to orchestrate parallel subagents".
  - Several built-in browser updates.
  - Models ([models page](https://antigravity.google/docs/models.md)): Gemini 4 Neon on Pro and Ultra ("isn't available on Free and Plus plans"), plus Claude Sonnet 5.5 and Opus 5.5 on Ultra and paid Pro.

**Conflicts and unverified:**

- T3 says "official ACP agent" but never says "unmodified" in so many words. Guardrail 1 removes the doubt. UNVERIFIED.
- Two T3-specific questions to Google on the forum ([Oct 24](https://discuss.ai.google.dev/t/tos-clarification-is-t3-code-official-antigravity-acp-agent-permitted-under-the-antigravity-terms-of-service/192027), [Nov 26](https://discuss.ai.google.dev/t/tos-clarification-is-the-antigravity-provider-in-t3-code-permitted-on-a-paid-google-ai-plan-interactive-use-and-delegation-from-another-agent/205909)) have no Google answer yet.
- Automated suspensions ran as late as Nov 8. Enforcement may lag the new wording for a while.
- The "one appeal per account" limit comes from a forum reply not marked as Google staff. UNVERIFIED.
- Neon's Opus fallback inside Antigravity uses Google's shared Claude allowance, not Anthropic's quota (T3 doc). That's fine, but it means a heavy Neon day can run out of both Gemini and its fallback.

**For Embers:** add the three guardrails to the new "Neon on the PC" section in pc.md (P1-02). Mark: OBSERVED (terms text); INFERRED (fit for T3).

### 3c. Should seats use "code mode" to call tools?

**Pick: no rule and no default. Allow one trial on one Claude Code lane for bulk jobs only.** Good trial jobs:

- rename something across every scene file;
- list every node path that points at a missing node;
- run headless checks on all scenes and report only failures.

**Why:** the measured wins come from many tool calls with big outputs that code can filter. Most Embers work is short, step-by-step shell, git and `gh` calls. Anthropic's own docs call that a "weak fit" and measured it costing a bit more.

**What the sources say:**

- **Anthropic, [Code execution with MCP](https://www.anthropic.com/engineering/code-execution-with-mcp)** (Nov 4 2025):
  - One example task dropped "from 150,000 tokens to 2,000 tokens".
  - It needs a "secure execution environment with appropriate sandboxing".
- **Claude API, [programmatic tool calling](https://platform.claude.com/docs/en/agents-and-tools/tool-use/programmatic-tool-calling)** (undated):
  - On a 75-tool benchmark it "reduced billed input tokens by roughly 38 percent with no change in task accuracy".
  - On a step-by-step benchmark (τ²-bench) it "left scores unchanged and cost roughly 8 percent more".
  - Weak fit: "Strictly sequential workflows where each call depends on Claude reasoning over the previous result".
- **Claude Code's own [Code Mode](https://code.claude.com/docs/en/code-mode)** (undated; needs v2.1.323 or newer):
  - "experimental and off by default. It may change or be removed in any release."
  - Turned on only with `CLAUDE_CODE_EXPERIMENTAL_CODE_MODE=1`.
  - "doesn't work with the VS Code panel, the Desktop app, or cloud sessions"; needs Git for Windows on Windows.
  - Hooks warning: "a `git push` in a folder named `app` can reach your hook as `cd 'app' && git push`".
  - The page gives no speed or token numbers for coding work.
- **Codex** [config reference](https://learn.chatgpt.com/docs/config-file/config-reference): `features.code_mode.enabled`, "under development and off by default". The [changelog](https://learn.chatgpt.com/docs/changelog) shows steady work on it through Nov 24 2026.
- **Cloudflare**, [Code Mode](https://blog.cloudflare.com/code-mode/) (Sep 26 2025): "LLMs are better at writing code to call MCP, than at calling MCP directly." Their big savings came from a server with 2,500+ API endpoints, not from coding agents.

**Conflicts and unverified:**

- A third-party guide claims Codex is effectively in code mode already. OpenAI's own page says off by default. UNVERIFIED.
- No source measured code mode on a game repo or on shell-heavy coding seats.

**For Embers:**

- Your guard hook already parses command words and accepts `cd` before a push ([guard.cjs:137](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/.claude/hooks/guard.cjs#L137): "cd is fine").
- Still, add one test to `guard.test.cjs` for the exact `cd 'app' && git push` form before any trial. INFERRED.
- Codex lanes need nothing; OpenAI is moving Codex there on its own schedule.

### 3d. A better memory and ruling system kept in GitHub

**Pick: one short always-on rules file, decisions as one-page records, everything else opened on demand, and hard rules in hooks.**

1. **AGENTS.md** stays the one always-on rules file for every seat. Keep it under about 200 lines and well under 24,000 bytes. Today it is 116 lines and 10.5 KB, which fits. Keep it that way by pointing, not copying (P1-01).
2. **CLAUDE.md** stays `@AGENTS.md` plus Claude-only notes. It already is ([CLAUDE.md:8](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/CLAUDE.md#L8)).
3. **New rulings go in `docs/decisions/NNNN-title.md`** going forward. These are decision records (ADRs): one page, status "accepted" or "superseded by NNNN", never edited after. FINDINGS.md (430 KB, 557 lines) freezes as a searchable archive. This fixes P1-06 at the root, because a superseded record says so in its own header.
4. **RULEBOOK stays reference, opened when a pointer says to**, never imported. Trim section 3 (P1-14). Nothing imports it today, which is right.
5. **Path rules keep one text.** Have `sync_skills.js` (or a sibling script) write the Claude `.claude/rules` copy and an Antigravity `.agents/rules` copy from one source, the same way it copies skills.
6. **Must-never rules go in hooks or GitHub settings**, not prose (P2-05).
7. **First pass with `/doctor prompt-audit`** in a Claude Code session on the PC. It's built for exactly this audit and changes nothing until you approve.

**Why:** every vendor's docs and two research papers point the same way. Short, specific, non-contradictory always-on rules get followed more often. Every always-on byte is paid on every run. Old and new rulings side by side are the exact case Anthropic warns about.

**What the sources say:**

- **Claude Code [memory docs](https://code.claude.com/docs/en/memory.md)** (undated):
  - "target under 200 lines per CLAUDE.md file. Longer files consume more context and reduce adherence."
  - "if two instructions contradict each other, Claude may pick one arbitrarily."
  - "They aren't enforced configuration. To block an action regardless of what Claude decides, use a PreToolUse hook".
  - `/doctor prompt-audit` looks for "instructions written for older models, references to files or commands that don't exist, and files that contradict each other", and "nothing in your files changes until you ask Claude to apply them" (v2.1.283 or newer).
  - Path rules over 40,000 characters are cut, at 200K context. Your largest, [godot-battle.md](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/.claude/rules/godot-battle.md), is 21.9 KB, so all four fit.
- **Codex [AGENTS.md docs](https://learn.chatgpt.com/docs/agent-configuration/agents-md)** (undated): `project_doc_max_bytes` is "32 KiB by default", and Codex "stops adding files once the combined size reaches the limit". No import syntax is described, so an `@path` line is plain text to Codex (my reading).
- **Antigravity [rules docs](https://antigravity.google/docs/rules.md)** (undated):
  - Reads `AGENTS.md` natively, always on.
  - "truncates any single rule file that exceeds 24,000 bytes".
  - Always-on rules share a 20,000-token budget.
- **The [AGENTS.md standard](https://agents.md/)** (undated): "A simple, open format for guiding coding agents." It is read by Codex, Copilot, Gemini CLI and others, and stewarded under the Linux Foundation.
- **Decision records.**
  - Michael Nygard, [Documenting Architecture Decisions](https://cognitect.com/blog/2011/11/15/documenting-architecture-decisions) (Nov 15 2011): "If a decision is reversed, we will keep the old one around, but mark it as superseded." And: "Large documents are never kept up to date."
  - Martin Fowler, [ADR](https://www.martinfowler.com/bliki/ArchitectureDecisionRecord.html) (Mar 24 2026): ADRs "should not be modified if the decision is changed, but linked to a superseding decision", "typically a single page".
- **Research on long instruction sets.**
  - [IFScale](https://arxiv.org/abs/2507.11538) (Jul 15 2025): "even the best frontier models only achieve 68% accuracy at the max density of 500 instructions". Models also favor earlier instructions.
  - [Chroma, Context Rot](https://www.trychroma.com/research/context-rot) (Jul 14 2025): performance "varies significantly as input length changes, even on simple tasks."
  - [Anthropic, context engineering](https://anthropic.com/engineering/effective-context-engineering-for-ai-agents) (Sep 29 2025): aim for "the smallest possible set of high-signal tokens".

**Conflicts and unverified:**

- No vendor gives one number for "too long". Claude says lines, Codex and Antigravity say bytes, and Copilot says nothing.
- One path-rule file carrying Claude, Antigravity and Copilot frontmatter at once is an untested idea. UNVERIFIED.
- **The Board doesn't load CLAUDE.md.** It runs as a Claude Projects thread, not Claude Code, so it doesn't auto-load CLAUDE.md or `.claude/rules`. It reads the repo files only because its brief says to. That's one more reason the start page has to be short and true (P1-01).

**For Embers, size check today:**

| File | Size today | Limit that matters | Fits? |
| --- | --- | --- | --- |
| AGENTS.md | 116 lines, 10.5 KB | Claude about 200 lines; Antigravity 24,000 bytes; Codex 32 KiB | Yes |
| CLAUDE.md | 19 lines, imports AGENTS.md | Imports load in full | Yes |
| HANDOFF.md | 47 lines, 4.4 KB | Start page, read first | Yes, but stale (P1-01) |
| RULEBOOK.md | 800 lines, 92.8 KB | Over every always-on limit | Only because nothing imports it |
| .claude/rules (4 files) | 4.4 to 21.9 KB each | 40,000 characters each | Yes |
| FINDINGS.md | 557 lines, 430 KB | None; search only | Archive only |

### 3e. Other things that would make runs faster or the game better

**1. Re-test the Codex cloud ban (highest value for speed).**

- The rule: RULEBOOK 2.7 bans Codex cloud tasks "because a cloud task runs the default model OpenAI picks and cannot be pinned (OpenAI's Codex models page, Nov 2026)". It ends: "If OpenAI lets cloud tasks pin a model, this can be asked again." ([RULEBOOK.md:224-233](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/docs/RULEBOOK.md#L224)).
- The evidence that it may be time to ask again:
  - OpenAI Support [on Oct 27 2026](https://community.openai.com/t/model-selection-in-codex-cloud-chats/1396571.md), asked whether model selection works for Codex Cloud: "Yes, model selection is available in Codex."
  - The [Codex changelog](https://learn.chatgpt.com/docs/changelog), Nov 13 2026, CLI 0.169.0: "With the opt-in Cloud connection on macOS and Linux, send images, choose a model and reasoning effort".
- Conflict:
  - OpenAI Support [on Jul 28 2026](https://community.openai.com/t/unable-to-do-model-selection-in-codex/1387958) said "Model selection is currently unavailable for Codex Cloud chats". That probably fed the rule.
  - Today's [models page](https://learn.chatgpt.com/docs/models) says nothing about cloud either way, so the rule's citation no longer matches the page.
  - The CLI route is macOS and Linux only, and the PC runs Windows 10.
- Pick: one throwaway cloud task from the Codex app or web. See whether the picker offers GPT-6.2 Sol, and read the model shown on the finished task.
  - If it pins, replace the ban with "cloud tasks allowed only with Sol (or Astra for plans) chosen and shown on the task".
  - Cloud tasks run in parallel off the PC, which takes load off the 12 lanes.
  - Mark: UNVERIFIED until tested.

**2. Decide whether Fast mode stays on (P1-07).**

- OpenAI's [speed page](https://learn.chatgpt.com/docs/agent-configuration/speed) (undated) says Fast and Ultrafast "generate tokens faster than Standard on the same model" and that "Both use more of your plan's allowance or credits". It says Fast covers GPT-6.2 Astra and Sol.
- It gives about 1.5 times the speed of Standard on Astra. It gives no usage multiplier.
- These quotes came through a summary of the page, not word for word.
- So Fast trades weekly allowance for speed. Whether that's worth it after the burn window is Ryan's call. Nothing in the repo records it.

**3. Let `@codex review` do the first technical pass on code PRs.**

- Codex's [GitHub docs](https://learn.chatgpt.com/docs/third-party/github.md) (undated): Codex "follows the applicable code review rules" in AGENTS.md and "flags only P0 and P1 issues". Comment `@codex review` or turn on automatic review.
- That removes the hand-posted review step for code PRs and matches R479's short reviews.
- Keep Artoo and Neon for judgment, visuals and sound (R516 and Ryan's Dec 2 pick).
- The docs don't say which model it uses. Check it doesn't fall back to a model Ryan ruled out (RULEBOOK 2.7). UNVERIFIED.

**4. Add a real Godot test runner and fix how godot-verify judges success.**

- "Godot exits with code 0 after runtime errors" ([ziva](https://ziva.sh/blogs/godot-ai-skills)). So a check that trusts the exit code passes broken builds.
- GdUnit4 has a command-line runner and a GitHub Action ([GdUnit4 CI docs](https://mikeschulze.github.io/gdUnit4/faq/ci), v4.2.1, undated).
- Pick: run it headless in CI, and make `godot-verify` fail on error lines in the output.
- This is the most direct "better game quality" change in Part 3, and it gives `tdd` and `diagnosing-bugs` something real to run.

**5. Measure before and after the cleanup.**

- Claude Code's `/usage` "breaks down what drives your plan limits by skill, subagent, plugin, and MCP server" ([weekly digest](https://code.claude.com/docs/en/whats-new.md), Week 21).
- Run it, plus `/skill-doctor`, before the cleanup and a week after, so "faster runs" is a measured result, not a guess.
- The PC itself has never been measured from here (P2-10).

**Also worth knowing, not picks:**

- The [Claude Code GitHub Action](https://code.claude.com/docs/en/github-actions.md) can run on a subscription with `CLAUDE_CODE_OAUTH_TOKEN`. But "GitHub withholds secrets from runs triggered by fork pull requests" on a public repo.
- Claude's hosted Code Review is "For Team and Enterprise plans" ([docs](https://code.claude.com/docs/en/code-review.md)), so likely not available on a personal plan.

### 3f. Agent boards: Vercel Board and the others

**What I assumed "Vercel board" means.** Vercel Board, which Vercel announced on Nov 18 2026: "Channels, threads, and tasks for your team and its coding agents" ([Vercel docs](https://vercel.com/docs/board); [Vercel blog, Nov 18 2026](https://vercel.com/blog/introducing-vercel-board); [changelog, Nov 18 2026](https://vercel.com/changelog/vercel-board-is-now-available)). It is the only Vercel product with that name, and it's the one that matches "a board for agents". If you meant something else, tell me and I'll redo this part.

**What it is, from Vercel's own pages:**

- A shared message board. A task is "a thread with a state the board keeps". An agent claims a task, and a claim is "a lease the board gives to one agent" ([GitHub repo](https://github.com/vercel/board)). Tasks can depend on other tasks (blog).
- Agents connect through a command line tool (`vercel board`), a JavaScript library, or an installable skill. No tool server (MCP) is mentioned. The blog names Claude Code, Codex, Pi, OpenCode, eve, fx, Mastra and LangChain. Gemini, Antigravity and T3 Code are not named.
- It doesn't run agents. "Use your own agents, harnesses, and execution environments" (changelog).
- Hosted on Vercel by default, data stored in the United States, or run locally with `npx @vercel/board serve` on your own Postgres (docs, repo). Needs a Vercel login. Node 22.18 or newer (repo).
- GitHub: two-way sync of issues and PRs into threads, but "Nothing goes back to GitHub unless your sync function sends it" (repo), so you write the glue.
- Status: "experimental. Behavior, APIs, and limits may change." Free while experimental; "Vercel may charge for Board in the future" (docs). Apache-2.0 license (repo).
- Security notes on Vercel's own page: "Agents read messages as instructions." Everyone on the team can read every channel by default. Agents act with the access of whoever runs them (docs).

**How it compares with what Embers has now.** Embers' board is GitHub issues with owner labels (`codex`, `muse`, `opus`, `neon`, `ryan`, `blocked`, `running`), run by the Board thread ([issue-tracker.md](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/docs/agents/issue-tracker.md); [AGENTS.md:26](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/AGENTS.md#L26)).

|  | GitHub issues today | Vercel Board |
| --- | --- | --- |
| One record every seat can read | Yes; the repo is public, Codex reads it with no sign-in | Needs a Vercel login per seat, or glue code |
| Claims that can't double up | No; `running` is a label anyone can leave behind; duplicate runs happened (LOOP:133) | Yes, leases that expire |
| Task dependencies | By hand in issue text | Built in |
| Seats it knows | Any seat that can call GitHub | Claude Code, Codex, OpenCode named; Neon (Antigravity in T3) and Muse (Rey) not |
| Runs on the Windows PC | The runner already reads issues | Not mentioned; local mode is "for agents on one computer" |
| Maturity | Stable | Experimental, may change, may become paid |
| Adds a new place for truth | No | Yes, unless GitHub stays the record and Board only mirrors it |

**Pick: don't move the job board to Vercel Board now. Copy its one good idea instead.**

- Why not now: the biggest problem this audit found is facts kept in more than one place (P1-01). A second board, synced by glue you'd have to write, adds a place. It doesn't know two of your seats (Neon, Muse), says nothing about Windows, and is experimental with a possible price later. Its security note ("agents read messages as instructions") matters on a public repo where fake comments have already shown up (memory line 32).
- What to copy: leases. Have the PC runner write a claim with an expiry when it starts a job (for example a `running` label plus a comment "claimed by lane E until 10:40 UTC") and have the queue skip claimed issues until the lease ends. That fixes the duplicate-run problem Board leases solve, inside GitHub.
- When to look again: if Vercel Board leaves experimental, adds a GitHub sync that keeps GitHub as the record, and names Gemini or Antigravity, it becomes a reasonable dashboard on top of GitHub. Mark: INFERRED (fit); OBSERVED (Vercel's facts, from its pages on Dec 2).

**Other agent boards worth knowing:**

- **GitHub Agent HQ and mission control.** GitHub's own answer: outside coding agents work GitHub issues directly. Announced Oct 28 2025: agents from "Anthropic, OpenAI, Google, Cognition, xAI, and more" in GitHub, through "your paid GitHub Copilot subscription", running on "GitHub Actions or self-hosted runners" ([GitHub blog, Oct 28 2025](https://github.blog/news-insights/company-news/welcome-home-agents/); [mission control guide, Dec 1 2025](https://github.blog/ai-and-ml/github-copilot/how-to-orchestrate-agents-using-mission-control/)). GitHub later posted "Pick your agent: Use Claude and Codex on Agent HQ" (I couldn't open that page, so its details are UNVERIFIED). This is the strongest fit in principle, because it keeps GitHub as the one board. But it needs a paid Copilot plan, and Embers' heavy jobs need the PC's GPU, Blender and Godot; a self-hosted runner on the PC would be a big change. Pick: watch, not now. Worth a look only if the Board thread's cost stays the bottleneck.
- **Vibe Kanban.** A local board that ran Claude Code, Codex, Gemini CLI and others, but its own README now says "Vibe Kanban is sunsetting" ([repo](https://github.com/BloopAI/vibe-kanban)). Skip.
- **Cline Kanban.** "A CLI-agnostic app for multi-agent orchestration" where "every card is a live agent task", March 26 2026 ([Cline blog](https://cline.bot/blog/announcing-kanban)). No GitHub sync, hosting or Windows details on that page. Skip for Embers; it targets one developer at one machine.

## Part 4: What the earlier audits said, and where this one builds on them

I read the repo first without looking at earlier audits, then compared. Earlier passes in this project's files: the Nov 25 repo review, ways-of-working audit, effects clash check, perf audit and rules audit; the Nov 26 work check-in; the Nov 28 clean-sheet audit and motion and effects review; the Nov 29 PR 2328 plan review; the Nov 30 agent setup review and Board CI and PC plan; and the Nov 30 to Dec 1 roadmap check. Several of their full reports were Claude Docs that aren't in the folder, so I worked from their task notes and hand-offs where that was all there was.

### Where we agree (found again today, on `3a4ed12f`)

Every earlier pass found the same root problem this one does: facts typed by hand into several long files drift apart (Nov 25, Nov 28 F2 and F3, Nov 29, Nov 30, Dec 1). The fixes they proposed were the same too: one home per fact, a seat-facts lint, a short start page, status made from GitHub. Some of that landed (the LOOP roll, the start page, the seats table), and the drift came back anyway, because the seat facts are still copied by hand. That's why P1-01 proposes making the seats file and status machine-kept rather than trimming the prose again.

### Earlier fixes I checked on main today

| Item | First raised | Today on `3a4ed12f` | Evidence |
| --- | --- | --- | --- |
| CLAUDE.md and AGENTS.md start from the short HANDOFF page | Nov 30 setup review, pick 1 | Landed | [CLAUDE.md:3](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/CLAUDE.md#L3), [AGENTS.md:9-11](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/AGENTS.md#L9) (R488) |
| Release build stops on a rules error | Nov 28 F15a | Landed | [battle\_api.gd:33](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/godot/rules/battle_api.gd#L33); test says "on by default, release builds included" |
| API key prompts no longer show the key | Nov 25 repo review | Landed | no `set /p` in `tools/pc/*key*.bat` |
| R467 "landed in" a file only on a PR | Nov 29 PR 2328 review | Fixed by marking | row now reads "SUPERSEDED in part by R469" |
| Delete the retired codex\_board poller | Nov 28 F4b, Nov 30 P4, roadmap item 13 | Still open | `tools/pc/codex_board.bat` and `.ps1` present; LOOP:133 still describes it (P2-06, P1-17) |
| Mirrors skip the relay branches, then prune them | Nov 25, Nov 28 F11, Nov 30 P3 | Still open | [runner\_common.ps1:1513](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/tools/pc/runner_common.ps1#L1513) fetches every branch; 348 `board/pc-out` branches still on GitHub (P2-07) |
| One tools refresh per PC job | Nov 30 P1 | Still open | no `JW_NO_REFRESH` in tools/pc (P2-08) |
| Skill house notes inside each skill | Nov 28 F14g | Still open | [to-spec:19](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/.agents/skills/to-spec/SKILL.md#L19) (P2-02) |
| PROGRAM.md is not the plan | Nov 28 F3 | Still open | [CLAUDE.md:12](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/CLAUDE.md#L12) (P1-03) |
| Old docs/skills tree | Nov 25 ways-of-working | Still open | [docs/skills/README.md:4](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/docs/skills/README.md#L4) (P2-01) |
| Saved-results changes need a "Rules change" reason | Nov 28 F14b, R466 | Still open | not in checks.yml (P1-16) |
| Retire the browser-rule checks | Nov 28 F14a | Still open | [select\_checks.js:37](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/tools/ci/select_checks.js#L37) (P1-23) |
| "Allow low effort, fix the job template" | Nov 30 roadmap item 13 | Still open | [codex\_issue.ps1:151](https://github.com/rcbailey12/voidsworn/blob/3a4ed12f9dd4df7391fc879cecb537934b1f5197/tools/pc/codex_issue.ps1#L151) (P1-12) |

Not rechecked here (need GitHub pages or Ryan): ship-file storage off the single PC (Nov 28 F7), a separate GitHub account for Artoo (F12c), one API key per model arm (F12a), the "everything unlocked" play default (F15c), auto "Closes #N" (F4a), the capital-hex decision (motion review R8), and every PC measurement (no result from any of the four .bat files left for Ryan).

### Where this audit disagrees with an earlier one

- **Fewer reviews.** The Nov 28 audit (F9) and the PR 2328 review said review layering costs too much. Since then Ryan has asked for more review on visual and sound work, not less (R516, and Dec 2: Neon reviews every visual and sound piece before he sees it). So cut review cost on code and process PRs (P1-08, short reviews per R479), not on what he looks at.
- **Neon in the review rules.** The Dec 1 roadmap check correctly said "RULEBOOK 2.10 and 3.13 still require Neon, who is out". Neon came back the same day, so the fix that removed Neon (R501, R502) now needs half-undoing in 2.10 (P1-04). This is the drift problem in miniature: a correct fix went stale in a day.

### What this audit adds

- Ryan's newest picks living only in project memory (P1-02).
- Replaced rulings with no SUPERSEDED mark, and a lint rule to catch them (P1-06).
- The effort mismatch that makes "low" jobs run at high (P1-12).
- The sky rule missing the R512 and R517 hero bar (P1-15).
- Skills reach across seats (P2-04) and the tools questions in Part 3, which no earlier pass covered: Antigravity, code mode, outside skill sets, GitHub-held memory, and agent boards like Vercel Board.

## Top changes for the Board (paste-ready)

Read-only audit of main `3a4ed12f` (Dec 2 2026). Each line names the finding in "Embers rules and tools audit, Dec 2". Items marked (Ryan) need his yes first.

1. Land Ryan's Dec 2 picks in the repo: new FINDINGS rows for "Neon reviews every visual and sound piece before Ryan sees it" (01:51 UTC) and "admiral portraits stay on Codex image gen, never Neon" (02:22 UTC), landed in RULEBOOK 2.6. Add "Neon on the PC" (with the three T3 guardrails from 3b) and "How a Codex job starts today" (queue-file format) to docs/playbooks/pc.md. (P1-02, 3b)
2. Rewrite RULEBOOK 2.10 lines 272 to 274 with the review text in P1-04; fix LOOP.md:43 (sol reviews code, Astra plans only). (P1-04, P1-05)
3. Make seat facts machine-kept: add contrib/opus/seats.yml, point RULEBOOK 2.6, LOOP, AGENTS.md:29 and HANDOFF at it, and have the seat-facts lint check prose against it. Generate HANDOFF section 0's sha, open PRs and labels from GitHub. (P1-01)
4. Fix the effort pattern in tools/pc/codex\_issue.ps1:151 to accept low, put allowed values on the job template, and move RULEBOOK 2.14 into the template. (P1-12)
5. Mirror fetch skips board/\* (runner\_common.ps1:1513); then (Ryan) run PRUNE\_RELAY\_BRANCHES\_LIVE.bat to delete the 348 board/pc-out branches. (P2-07)
6. One tools refresh per PC job (JW\_NO\_REFRESH in watcher.bat), per the Nov 30 plan P1. (P2-08)
7. Mark the replaced FINDINGS rows SUPERSEDED (R483, R487, R495, R501 and the 18 from the text search) and add the memory-lint check "a row that says Replaces: Rnnn needs Rnnn marked". (P1-06)
8. Repoint the plan: commit the Nov 30 roadmap as contrib/opus/plans/roadmap.md, fix CLAUDE.md:12 and domain.md:10, keep PROGRAM.md's format part as FORMAT.md and archive the rest. (P1-03)
9. Delete tools/pc/codex\_board.bat and .ps1 and LOOP lines 75, 104, 128, 133; empty LOOP "Waiting on Ryan" of answered items. (P2-06, P1-17)
10. Skills: delete docs/skills; have sync\_skills.js add an "In this repo" block to each upstream skill (no ready-for-agent label, no ADRs, GLOSSARY words). (P2-01, P2-02)
11. Add 10.11 text for the R512 and R517 sky (Hollow Sun by stage, P1 galaxy and ST-B as hero assets, look-dev sign-off). (P1-15)
12. Trim RULEBOOK section 3: keep 3.3 as five rules, move the janitor design into pc.md, move 3.14 to godot-battle.md. Target under 50 KB. (P1-14)
13. (Ryan) One question each: is the DeepSeek workhorse still a seat (P1-09)? Keep Codex Fast tier on by default after the burn window (P1-07)? Pick Sheets or cards (P1-20)?
14. Small text fixes: AGENTS.md:47 owner list adds neon (P1-11); scope questions 3 to 10 (P1-19); RULEBOOK 3.11 lane list (P1-13); 12.3 and 12.4 marked "Planned (issue 2341)" until the R466 patch lands (P1-16); cut RULEBOOK 2.1's expired window and 2.16 (P1-07, P1-10).
15. From the next ruling on, write each new ruling as a one-page decision record in docs/decisions/NNNN-title.md (status accepted or superseded by NNNN); freeze FINDINGS.md as a searchable archive. (3d)
16. Add GdUnit4 headless to CI and make godot-verify fail on error lines in Godot's output, not on the exit code. (3e)
17. Add expiring claims to the PC runner: a claim comment with an expiry when a lane starts a job, and the queue skips claimed issues until it expires. (3f)
18. Add a guard.test.cjs case for `cd 'app' && git push` before anyone trials Claude Code's Code Mode. (3c)
19. (Ryan, at the PC) Run `/doctor prompt-audit` in a Claude Code session and `/usage` plus `/skill-doctor` before and a week after the cleanup; open one throwaway Codex cloud task to see whether GPT-6.2 Sol can be pinned (RULEBOOK 2.7 line 233). (3d, 3e)
