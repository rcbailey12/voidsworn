# Voidsworn: start page (the only required startup read)

## 0. Start here (main bee3db9bca, Dec 11 2026)

**Board and lanes**
Neon (Gemini 4) runs the Board. Codex workers and independent auditors use only `gpt-6.3-astra`.
Use medium effort by default, high for complex builds and audits. Give each review and recheck to a fresh
auditor via `delegate_task`. Nobody reviews their own work. Check the latest head, approval and green All checks
before merging. Clear #3222 hourly and take items over two hours to Ryan in chat.
Read only the relevant sections of docs/RULEBOOK.md and the playbook. See contrib/opus/LOOP.md for seats
and docs/RYANS_BAR.md for visual, sound and feel checks. Check live issues and PRs before dispatch.

**PC at the 15:30 CT checkpoint**
C: had 80 GB free. Both slot_gpu_1 and slot_gpu_2 were warm and idle. Recheck before starting work.
Leave at least 42 GB free on C: and 8 GB of RAM after each start. Outside janitor rules, deletion needs Ryan's
typed @PC approval. Keep the slots warm. Run each timing test alone on the RTX 5080 with a quiet CPU.
Stop Blender CPU work for timing. Staged look_bench captures can overlap CPU work.

**First priority: 48-hour audit**
Review all 72 merged PRs in `3e454e1b15..bee3db9bca` across battle effects, rules and UI, ship kits,
world art, and PC tools and CI. Combine findings, separate blockers from minor notes and fix confirmed bugs.

**Open PRs to follow**
- #3670 destruction proxy needs combined proof with the merged wreck interiors. Run OPUS3080_PROXY.bat solo.
- #3674 Meridian trim and H8 mounts have Ryan's visual approval. Check parity, independent review and fresh CI.
- #3663 weapon fire W2 needs a green Godot shard 3 and review before new clips for Ryan. Run
  OPUS3123_FRAMETIME4.bat solo before merge, then retire draft #3153.
- #3675 ion storm streaks and #3676 cold debris scraps need before and after pictures for Ryan.
- #3506 persistent battle stage needs a refresh against main, independent review and solo EXE3055R10.

**Approved work**
- #2916 roll out Glasswrights, Chorus and Ashfall Hullbreakers trim one faction PR at a time. Keep #1988
  open until both H8 and Chorus C13 (B20_11) mounts merge. Keep the station dark, recess the white squares
  into framed windows and show Ryan a close view.
- #2966 Vigil passed. Open Bastion's dorsal crater to show lit decks and recapture for Ryan. Extend Vigil's
  bays to Meridian, Ashfall, Glasswrights and Eclipse (#3156). Use B21_11's hollow ribs for B16_23 and Chorus.

**Ryan's sign-offs and hard holds**
- R547 views at cameras 26 and 170 still due for H9E (#3219), H4_11 (#1681), B20_11 and B23_51.
  Hold #3245 until trim, interiors and station land and Ryan signs off. Only then do one final bake and
  publish per faction to `build\godot`. Export the Windows playtest for Ryan's audio and feel pass (#3549).
- Leave #1941, #3065, #3077, #1454, #1508, #1940, #3350, #3352, #3370, PR #3381 and tools_live (#3517)
  until after playtest. Do not build, merge or delete them.
