# Pre-playtest bug hunt (issue 3769)

Read at main 52db0375ed9c2fd3bffceb0ac47b5ddb21f927dd. Report only, no code changed. Scope: godot/campaign/, godot/scenes/battle/, godot/rules/, godot/ui/campaign/, godot/ui/battle/, plus the settings path in godot/main/.

Panel: blind Rey first (full-tree read), then DeepSeek, Grok and Hydrogen legs on an excerpt pack. The Qwen seat did not run: its sign-in needs Ryan's Google tap and was not chased overnight. Every candidate from every leg was re-verified by the chair against the full pinned tree before inclusion; most did not survive, and the rejections are summarized at the end so the Board can see the hunt's coverage. No headless Godot checks were run (no Godot binary on the review machine); each finding names the check that would confirm it.

## Findings, ranked

### 1. The battle end card counts captured hulls by their final side, so its destroyed/lost sentence can be wrong
- Severity: wrong result. OBSERVED code path, INFERRED occurrence. Confidence: medium-high.
- godot/scenes/battle/battle.gd:5719, `static func end_tally(view: Dictionary) -> Array:` counts a dead, non-fled, non-squadron unit as lost when `u["side"] == "player"` and as killed otherwise (lines 5719-5728). The sentence is built at battle.gd:5844: `"%d enemy ship%s destroyed, %d of yours lost, in %d round%s."`
- Why it miscounts: boarding capture flips the unit's side in place (godot/rules/rules.gd:5028, `t["side"] = u["side"]; ... t["captured"] = true`) and the battle view reports the current side (godot/rules/battle_api.gd:315, `"side": u["side"]`). An enemy prize you capture and later lose counts as yours lost, which is defensible. One of your ships captured by the enemy and then destroyed by you counts as an enemy ship destroyed, which is wrong: it was your hull. The campaign's own ship records are computed separately, so the damage is confined to the end card sentence.
- Trigger: any battle where a captured ship is later destroyed, sharpest when the enemy boards and takes a player ship that the player then kills.
- Confirming check: a headless battle fixture with a scripted capture of a player ship followed by its destruction, asserting end_tally's pair (a new check beside godot/scenes/battle/test/, run with `godot --headless --path godot --script res://scenes/battle/test/<check>.gd`). Not run here.

### 2. A boss killed in the same resolution that wipes the player's last capital reads as a loss
- Severity: wrong result. Code order OBSERVED, occurrence INFERRED. Confidence: medium. Flagged for a Board ruling on intent.
- godot/rules/rules.gd:5465-5466 runs first: `if caps("player").size() == 0 and risers("player") == 0 and not _has_reserve("player"): _set_battle_end("loss", "fleet_lost"); return`. The boss win sits below it at 5467-5470: `if bossBattle: if bossDown: _set_battle_end("win", "boss")`. The earlier shortcut at 5455 only fires when no enemy escorts remain.
- So when the boss dies in the same resolution that kills the player's last capital (cleanest path: a ram, whose recoil lands in the same action; also boss death side effects), checkEnd runs once with bossDown true but escorts alive, and fleet_lost wins. The stated boss rule nearby (rules.gd:5433, issue 1885) is that the boss must die. If a mutual kill should be a loss, this is correct as written; if killing the boss should win outright, the boss block needs to move above the fleet_lost check.
- Confirming check: a headless rules fixture staging a boss at lethal ram range with the player's last capital as the rammer, asserting the battle end reason. Not run here.

### 3. The debrief renown breakdown does not foot to the headline figure when the loss participation floor applies
- Severity: wrong result (displayed numbers disagree on the same sheet). OBSERVED. Confidence: high on the code facts, moderate on player impact.
- godot/ui/campaign/debrief_ledger.gd:588 builds the earned figure's hover from the five base components only: battles x2, elites x4, bosses x15, floor(kills/4), (sector-1) x5. The headline it explains is cy["ren"] (line 575).
- The awarded figure is computed in godot/campaign/campaign.gd endRun (lines 2554-2561): `ren = jsround(runRenown() * (1.0 + 0.1 * hl))`, and for a settled combat loss a participation floor applies, `participation = maxi(0, 8 - int(ren))` then `ren = maxi(8, int(ren))`. The Threat multiplier is reconciled on the sheet (a "renown paid at x1.N" note at debrief_ledger.gd:597 reaches the same hover), but the floor is not mentioned anywhere on the debrief sheet; the "+N Renown for combat participation" line exists only on the separate Full receipt page.
- Trigger: lose a run early with a battle report, base renown under 8. The headline shows 8 while its own breakdown sums to the unfloored base.
- Confirming check: render the debrief for a synthetic settled loss with base renown 3 and compare the hover sum against the headline (a UI check beside godot/ui/campaign/test/debrief_ledger_test.gd). Not run here.

### 4. The shipyard help text names the run faction's starting rank, which is wrong for captured hull purchases
- Severity: cosmetic (a wrong label in a help disclosure; it hides no information the player acts on, but it is wrong on the same screen that sells the hulls). OBSERVED. Confidence: high.
- godot/ui/campaign/shipyard.gd:154: `var rank: String = str(C.CAPTAINS[C.RUN["fac"]]["ranks"][0]).to_lower()`, printed in "New hulls come with a fresh %s." (lines 154-161).
- A bought hull's captain belongs to the hull's own faction (godot/campaign/campaign.gd incoming_ship builds the captain with factionOfTpl(tpl)), and rank 0 titles differ by faction in the tables (Lieutenant for voidsworn and hegemony, Claw for corsair, Spawn-mind for chorus, Glimmer for ithar, Shade for deathless). A voidsworn run buying a deathless prize at the Cinder Line yards gets a Shade captain while the text promises a fresh lieutenant.
- Trigger: open the shipyard details disclosure at any yard that stocks captured hulls and buy one whose faction's rank 0 title differs from the run faction's.

### 5. The promotion modals have no exit if a captain's perk offer is ever empty (guard missing; unreachable at current tables)
- Severity: crash or softlock class. INFERRED. Confidence: high on the code facts, low on present-day reachability.
- godot/campaign/campaign.gd:2980-2983 (_offer_perks): when the saved offer is empty or stale it is replaced with `shuffle(pool).slice(0, 2)`; if the pool itself is empty the offer becomes an empty array with no fallback. The sibling _roll_captain_perk (lines 2976-2978) does guard with `if not pool.is_empty()`. promoteModal and promotionsStep (lines 5196-5209) build the modal's only actions from the offer, with no close or skip action, and Esc is no escape: godot/ui/campaign/campaign_ui.gd (lines 3677-3681) answers Esc only for acts named closeModal, c3retreatNo, eventBack or keepBoughtRefit. A resume lands back in the same stage, so the run would be stuck until abandoned.
- Why it cannot fire today: the tables hold 14 perks (godot/campaign/data/campaign_tables.json PERKS), godot/rules/captain_data.gd perk_pool (line 22) erases at most 6 of them for any hull, so at least 8 are always eligible, and a captain can earn at most 4 promotions in a run (RANKS has 5 ranks). It becomes a hard softlock the day perks are cut, conditions widen, or ranks are added. Worth a one-line guard while the Board is in this code.

### 6. A warlord boarding spends the whole action before the board hook resolves, and a hook kill refunds nothing
- Severity: wrong result. Code order OBSERVED, occurrence and intent INFERRED. Confidence: low-medium. Flagged for a Board ruling on intent.
- godot/rules/rules.gd boardUnit (lines 4991-5000): the warlord branch records warlordBoard, then for every boarder sets `u["mp"] = 0`, `u["boarded"] = true; u["repel"] = true` and marks every weapon fired, and only then calls `hook("board", u)`; the next line is `if not live.call() or jt(t.get("dead")): return false`. If a board hook kills the target (or the attacker) in that window, the boarding fails with the action, the weapons and the warlordBoard state all spent, and no board event is emitted to explain it. If commitment-on-attempt is the intent, this is correct; if a hook kill should refund or reroute the action, it is wrong.

## Checked and found clean (the short list)

- The 3755 bug class has no siblings in scope: every ship render or label keys off the ship's own tpl/faction (map3d flagship and escorts, flagship_podium gantry, fleet_portrait, ledger_ship, fleet_manifest, shipyard roster and inspector, battle ShipViews).
- Capture and prize chain end to end (boarding flip, prize record, prizePlan display/toggle/confirm recomputation, over-cap auto-scrap, tow recheck at pick time, Cinder Line rip and gate rules, Chorus ransom suppression).
- Reward math against the victory card and the receipts (credits computed once in rewardFlow, granted through factionWinEcon; Chorus bio routing via hullKey/shopKey; the short-offer 60 cannot double-pay across a reload).
- Save, load and resume (saneRun/saneSave gating, atomic writes with a one-behind backup, resumeReward rehydrating every reward transient, the save-failure recovery modal).
- Battle turn machinery (generation-guarded awaits, the softlock watchdog with its recovery menu, the rules halt path, end conditions across all objective types, retreat gating, deployment skill picker always offering Skip).
- Settings end to end (player_settings validation and salvage, title/battle/campaign scale and AI-level application, battle log preferences persisting).
- Boarding odds preview (the rules-side loss figure is clamped at the display layer in battle.gd _board_odds_text).

## Panel candidates that did not survive verification

Recorded so the Board does not re-chase them. From the campaign pass: a claim that availableNodes dead-ends sector starts misread jt (JS truthiness makes an empty pos falsy, and a passing sector-transition check at campaign_ui.gd covers it), and a sector-condition index claim quoted a weighted-pick function that does not exist at this pin (the pick is a dictionary-key draw with a full-pool fallback, campaign.gd:1740-1743). From Grok: the two direct RUN["credits"] writes cannot misfire (the only bio faction cannot ransom and is never Corsair), the salvage and prize action guards are structural (payloads are UI-generated), and the escape-toast fallback line is a deliberate default. From Hydrogen: salvage is a pick-one-wreck design (campaign_ui.gd:3229, wreck_ledger.gd), the salvage stage reloads correctly through resumeReward, the beat-3 debrief string is preserved on the reward and rendered from storage, and the boarding odds clamp lives in the display layer. From DeepSeek: ship records carry no faction field by design (faction is tpl-derived everywhere), summary["nem"] is always an Array when present (nemAfterBattle is Array-typed), and no hull template is shared across factions (all 52 hulls checked against all six rosters).

Legs filed alongside this report in contrib/muse/reviews/playtest_bug_hunt_1213_legs/: blind Rey, DeepSeek, Grok, Hydrogen. Qwen seat not run (sign-in needs Ryan's tap; not chased overnight).
