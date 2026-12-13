# Grok leg, issue 3769 (Fast mode verified before and after; signed in via persisted session; pack.md read as document upload; chat https://grok.com/c/900e530b-53cc-4e7c-86b5-7178b46e6c1f)

1. godot/campaign/campaign.gd:4994
Exact: RUN["credits"] = float(RUN["credits"]) + float(o["ransom"]); RUN["ransoms"] = float(z0(RUN.get("ransoms"))) + 1; got.append("the " + str(p["name"]) + " is ransomed (+" + numstr(o["ransom"]) + ")")
Trigger: Win a battle that yields at least one prize ship; on the prize modal choose (or default to) ransom for a ship while playing as Chorus (or any faction whose currency key is not "credits"). Confirm.
Severity: wrong result
OBSERVED
Confidence: high

Ransom always mutates RUN["credits"] directly. _add_currency (and the rest of the reward path) routes through the faction key ("bio" for Chorus). The toast and ledger therefore show the expected currency while the actual ledger balance is wrong (or the wrong key is incremented).

2. godot/campaign/campaign.gd:5548
Exact: RUN["inventory"].append(m0); RUN["credits"] = float(RUN["credits"]) + 20; summary["corsairBonus"] = m0
Trigger: Play as Corsair, win a battle that produces at least one prize, reach post-battle resolution.
Severity: wrong result
OBSERVED
Confidence: high

Corsair prize-money bonus hard-codes +20 to RUN["credits"]. Same mismatch as the ransom path if the faction's live currency key ever diverges, and it is inconsistent with every other credit grant in the reward flow.

3. godot/campaign/campaign.gd:5034
Exact: var w = ws[i] if i >= 0 and i < ws.size() else null
(and the subsequent if w == null ... return)
Trigger: Victory modal with wrecks present; player selects a salvage action whose index is out of range (stale UI, rapid clicks, or a concurrent stage change that empties W["wrecks"] before the action fires).
Severity: crash or softlock (silent no-op / modal stuck)
OBSERVED
Confidence: medium

Index is range-checked, but the stage is still "salvage" and the modal remains open; the action is dropped with no feedback or advance. A player can be left staring at a non-responsive salvage card.

4. godot/campaign/campaign.gd:4967
Exact: var p = a.split(":"); var i = int(p[0]); var k = p[1] if p.size() > 1 else ""
Trigger: Prize modal; any prizeSet action whose payload is malformed (missing colon, non-int index, or unexpected k).
Severity: crash or softlock (silent return, modal never advances)
OBSERVED
Confidence: medium

No validation that p[0] is a valid integer string before int(); a bad payload leaves the prize stage open with no way forward except force-quit.

5. godot/campaign/campaign.gd:5579
Exact: var esc_tail: String = {"chorus": " survived in a warm, detached spore-node. It bonds to your next bio-ship.", "deathless": " streamed its backup clear before hull loss and awaits a fresh frame."}.get(str(RUN["fac"]), " escaped in a life pod and will take command of your next hull.")
Trigger: Any ship loss that rolls the 0.6 escape chance while the run faction is neither chorus nor deathless (or a typo in RUN["fac"]).
Severity: wrong result (cosmetic text only, but visible)
OBSERVED
Confidence: high

Dictionary lookup falls back to the generic life-pod line; the toast therefore claims the wrong escape fiction for the player's faction.

Seams checked and found clean

boardScuttles / capture path (R383): correctly destroys flagships/transports/nemesis instead of capturing; captured hulls receive the capturer's side and the "Captured" flag.
prizePlan / ACT_prizeConfirm room/gate/cinder logic: correctly forces strip/ransom when CP or faction gate blocks add; Chorus correctly disables ransom.
rewardFlow stage machine (prize → salvage → victory → pick): prizes and wrecks are filtered, stage is advanced, and victoryCard is only entered after prizes/wrecks are resolved.
saneRun / saneSave: rejects malformed maps, unreachable positions, and incomplete boss checkpoints.
nebula_wake / settings validation: unknown keys dropped, type checks present, salvage path only used for partial recovery.
Post-battle prize assembly: only non-boss captured player-side units without a ship reference are offered; CP over-cap path scraps instead.
Corsair bonus and short-boon pay both go through inventory/_add_currency except for the two hard-coded RUN["credits"] sites already flagged.
