# Muse review: PR 2470, turn-end check and dialog focus trap (issue 2463)

Reviewed at pin bdbc1f5b (branch codex/issue-2463, OPEN, unmerged). Issue 2487.
Legs: Rey (blind, first), DeepSeek, Qwen (Qwen4-Max), Grok, Hydrogen (Flash seat). Rey chairs.
Reviewed against R490, R492, R493. Research and review only (R451, R468).

VERDICT: APPROVE WITH CHANGES on bdbc1f5b.

Both halves fix their cause at the source. The turn-end question now has one shared answer (canStillAct over reach states, bearing guns, abilities, boarding, ram and orders), and the focus trap's cause (the wrong overlay owning the trap) is fixed in ModalFocus itself, not in the dialog that suffered it. The changes are one integration proof, one inventory, and one robustness fix.

## Findings, blockers first

1. MAJOR (integration): the _auto_end path is not shown wired to the new check.
Qwen and DeepSeek converge: the PR adds canStillAct and the human_handoff gate, but the pack does not show the auto-end caller invoking canStillAct for every unit it ends. OBSERVED (the new functions and their tests); INFERRED (that a caller path exists which ends a unit without asking).
The blind leg verified the pieces: canStillAct is one shared answer, the aiAfterFire early return is behaviour-preserving, and _done_raw is unchanged for bots and the saved-results driver while a person's ship never ends under them. What is missing is the seam: name the _auto_end call site and show it consults canStillAct (or the walk that proves a turn cannot auto-end while a unit can still act), the same standard finding 2 asks of the overlay side.

2. MAJOR (reach): the overlay inventory is walked, not enumerated.
godot/ui/modal_focus.gd:80: "The top trap is the one drawn on top". OBSERVED (the fix); INFERRED (the uncovered set).
Blind leg finding 1, Hydrogen converges. The walks prove the named overlays, but nothing enumerates every overlay in the game, so "no other modal can trap focus" holds for the walked set only. The battle HUD files are not in the PR, so the Esc menu, tip card and end card attach path is unverified from the diff: if any overlay never calls ModalFocus.attach, top_panel() ignores it and a lower overlay's trap can steal its keys exactly the way the intro stole the dialog's. Fix: list every attach site in the PR or the issue, or add one check that greps every overlay open for an attach.

3. MAJOR (robustness): _overburnOpens mutates live unit state to answer a query, with no error guard.
godot/rules/rules.gd:8147: "var keep := {"mp": u.get("mp"), "postMp": u.get("postMp"), "ramBoost": u.get("ramBoost")}", then the query sets u["mp"] = u["mp"] + 3 and u["ramBoost"] = 1.5 and restores by hand after ramInfo and computeReach. OBSERVED.
Blind leg and DeepSeek converge. If either query errors mid-way there is no guard, and the ship keeps +3 movement and a 1.5 ram boost. The test asserts the restore on the happy path only. Fix: compute the reach from a copy of the unit, or snapshot and restore in a way that runs on error too.

4. MINOR: canAbility's fallthrough for an ability with no explicit case (Qwen, Hydrogen).
godot/rules/rules.gd, canAbility. OBSERVED (the case structure as pasted).
Every ability in R.ABILITIES has a useful and a useless case in the test's verdict table, and the table asserts it covers R.ABILITIES.keys(); the question is what an ability added tomorrow, with no case, gets by default. If the fallthrough answers "can", a new ability silently passes the turn-end check until someone writes its case. State the default deliberately (and let the coverage assertion fail loudly when a new ability has no case), rather than inheriting it.

5. MINOR: the load cover swallows every key before its own filters (DeepSeek; chair-checked at the pin).
godot/main/load_screen.gd, _input: get_viewport().set_input_as_handled() runs for every InputEventKey, before the pressed/keycode filter and before the ModalFocus.open_count() == 1 gate on on_confirm. OBSERVED (chair-verified in the pin file).
That part is by design while the cover owns the keyboard, and cover_confirm only fires with no modal and no slide-over open. DeepSeek's stronger claim, that an overlay above the cover's CanvasLayer would never see a key, is INFERRED and depends on _input propagation order rather than layer alone; the chair carries the observation, not the stronger claim. Worth one line in the code saying the swallow is unconditional and why.

## Dropped at chair
- Qwen finding 8 and DeepSeek finding 10 (apparent duplicated check rows): both are artifacts of the pack's chunked paste, checked against the chunks on disk; the pin files do not contain the duplicates. Dropped.

## Verified holds
- abilityUseful covers every ability in R.ABILITIES (surge, focus/frenzy, nova with the bot's novaHex refusal, overburn), canAbility checks the rest (reload, regrow, reclaim, ionpulse, blink, launch), and the verdict table asserts coverage of R.ABILITIES.keys() (rules.gd:8125).
- canStillAct's boxed-in case is right (movement left with no reachable hex is no move), and canStillAct trusts computeReach for pivots correctly: computeReach emits stationary pivot states for every turn step up to turnsLeft (rules.gd:2145), so multi-step pivots reach the facings loop. Recorded so a later reader does not "fix" the pivot check by widening it.
- The D2 cause is fixed at the source: top is the highest CanvasLayer with newest breaking ties, _restore falls back to the overlay still open below when the previous focus owner is gone (modal_focus.gd:139), _on_focus does not pull back a control drawn above the trap, and the rename dialog reads Esc in _input only while it is the top overlay.
- The human_handoff split is clean: a person's ship never ends under them by _done_raw; bots and the saved-results driver keep the old path; ai_activate clears the handoff while the AI plays the ship.

Not checked:
- No render or run was made for this review; the three new tests were read, not executed, so their pass counts are the PR's claim.
- The full overlay inventory (finding 2) and the _auto_end call site (finding 1): neither is in the PR's files, which is the point of both findings.
- Saved-result parity beyond the code path: no saved battle was replayed; the driver path is unchanged by reading.
