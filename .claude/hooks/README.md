# Claude hooks

Claude Code 2.1.295 or later runs these Node hooks on Windows and Linux. Start a fresh Claude session after settings change
and check `/hooks` for the registered events. Claude Code runs a repo's hooks only in a trusted folder; a cloud thread
with `CLAUDE_CODE_IGNORE_PERSISTED_TRUST=1` may not load them (seen in a nested test session, Nov 22).

## Seats

- **Main seat (default).** No variable to set. The Board and every Opus project thread, and their subagents, are main
  seats. They share the safety checks below. Setting `VOIDSWORN_CLAUDE_SEAT` to `opus`, `board`, `main` or `claude`
  is the same.
- **Fenced seat.** Set `VOIDSWORN_CLAUDE_SEAT` to another seat name, such as `fable`, at launch. File edits stay under
  `contrib/<seat>/`, shell is limited to `pwd` and a small Git list (status, diff, switch -c to an issue branch,
  `git add -- <own files>`, `git commit -m`, push), and it cannot push to main or write through the GitHub API.

The hooks cannot tell the Board from an Opus worker thread (cloud threads get a fresh session id and no launch variables).
Only the Board uses the direct bookkeeping exception in RULEBOOK 2.4 (R102). The hook checks the changed paths and the tip.

## What runs

- **Before a tool call (every seat).** Project read-deny permissions and the credential guard cover named credential
  paths. A non-secret file whose name matches (for example `hotkeys.key`) cannot be read by Claude: rename it so the name
  no longer ends in a credential pattern (`hotkeys_key.txt`), or ask Ryan to open it.
- **Processes.** Use a verified numeric PID (`taskkill /PID` or `Stop-Process -Id`). The hook blocks `taskkill`
  image names and `IMAGENAME` filters. `Stop-Process`, `kill` and `spps` reject names, including abbreviated flags
  and positional names. A piped stop requires an explicit `-Id`.
- **Playtest export.** Inspect `build/export` with read-only commands. File edits, shell removals, moves, copies,
  writes and output redirections there are blocked. Keep parent directories intact too. Limit `git clean` to a
  scratch path, use a dry run or exclude the export with `-e build/export/`. Claude Code uses the `Edit` rule for
  all file edits. The hook also checks `Edit`, `Write`, `MultiEdit` and `NotebookEdit` directly.
- **Git.** Unconditional force pushes (`--force`, `-f`, combined flags and `+` refspecs) are blocked everywhere.
  Use `--force-with-lease` only on named non-main branches. A hard reset needs a non-main checkout and target.
  This includes worktrees selected by `git -C`. Keep branch switches and hard resets in separate commands.
- **Pushes (every seat).** Use plain `git push` with a remote and named refs. A source-only ref must resolve locally
  and have no configured push mapping. Use an explicit destination such as `HEAD:refs/heads/opus/issue-1660` if Git
  would otherwise infer it. Wildcard and matching refspecs, bulk flags, push
  aliases and shell aliases that run push, send-pack, gh api or command substitutions are refused. A push to main must
  be a fast-forward, in a Bash call of its own, whose commits each change only ruling files in `contrib/opus/findings/`,
  LATEST files in `contrib/opus/loop/` or the standing state in `contrib/opus/LOOP.md`. Checked-out tracked files must match
  the tip, and the memory, doc and seat facts lints must pass. Arbitrary scripts are outside the hook's view.
  GitHub ruleset 28588337 requires a pull request with green All checks and one approval on main.
  The Board's admin exemption for bookkeeping pushes and its direct-push rule still apply (RULEBOOK 0.11 and 2.4).
- **Key file names in shell commands.** A bare word ending in `.key`, `.pem`, `.p12` or `.pfx` counts as a credential only
  when it is a path (slash, backslash or colon) or names a file that exists, so code such as `board.key(` can be searched.
- **GitHub API writes (every seat).** `push_files`, `create_or_update_file` and similar MCP calls, and `gh api` writes to
  contents or refs, are refused when they target main or name no branch. The direct branch merges endpoint is refused.
- **After a Claude file edit.** The edited text is checked for em dashes. A warning on the tool result names the fix.
- **At the end of a turn that changed Godot code.** The hook finds changed GDScript, scenes and project settings since
  the prompt. A populated `godot/.godot/imported` directory runs the full headless `load_all.gd`. Otherwise,
  headless `--check-only` checks surviving changed scripts. Scene and project checks wait for import or CI.
  A parse error blocks once. An identical retry, missing engine or timeout ends with a note.

Run `node .claude/hooks/guard.test.cjs` for the planted checks. It uses only a temporary Git repo and local remote, and
runs both headless checks on a small test project when Godot is installed.
