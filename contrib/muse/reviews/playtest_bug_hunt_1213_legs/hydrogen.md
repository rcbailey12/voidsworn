# Hydrogen leg, issue 3769 (Gemini, Hydrogen picker verified before and after; signed in as Ryan Bailey, Ultra; pack.md read as document upload; chat https://gemini.google.com/app/fad4a46cdb0b8ccb)

RANKED CANDIDATE BUGS

1. godot/campaign/campaign.gd:5552
Quoted line: RUN["inventory"].append(m0); RUN["credits"] = float(RUN["credits"]) + 20; summary["corsairBonus"] = m0
Trigger: Playing as the Corsair faction and winning a non-finale battle with at least one captured prize that fits under commandCap().
Severity: Wrong result
Status: OBSERVED (High confidence)
Note: When RUN["fac"] == "corsair", RUN["credits"] is incremented directly (RUN["credits"] = float(RUN["credits"]) + 20) instead of calling _add_currency(20). While Corsair normally uses "credits", this bypasses _add_currency (and compare line 4985 in ACT_prizeConfirm(), which has the exact same direct RUN["credits"] mutation when ransoming - though Chorus cannot ransom). More importantly, check candidate #2 below where RUN["credits"] actually breaks.

2. godot/campaign/campaign.gd:5034
Quoted line: W["wrecks"] = []
Trigger: Winning a battle that produces 2 or 3 salvageable enemy wrecks (dead.slice(0, 3) at line 5560), then claiming salvage (takeSalvage) on any single wreck on the victory card.
Severity: Wrong result
Status: OBSERVED (High confidence)
Note: victoryCard() builds takeSalvage actions for every wreck in W["wrecks"] (up to 3 wrecks), implying the player can salvage each wreck. However, ACT_takeSalvage() unconditionally wipes the entire W["wrecks"] = [] and R["wrecks"] = [], advances R["stage"] = "pick", and immediately calls ACT_rewardNext(), discarding all remaining wrecks after the first pick.

3. godot/campaign/campaign.gd:5034
Quoted line: RUN["reward"]["stage"] = "pick" (via ACT_takeSalvage line 5035: R["wrecks"] = []; R["stage"] = "pick" / ACT_rewardNext line 5044)
Trigger: Saving/quitting while in the "salvage" stage (after confirming prizes when wrecks exist, or winning a battle with wrecks and no prizes) or reloading a saved run mid-reward.
Severity: Crash or softlock
Status: INFERRED (Medium confidence)
Note: In rewardFlow() (line 4831), W["wrecks"] is populated from summary.get("wrecks") and stored in RUN["reward"]["wrecks"]. When reloading a save in "salvage" stage, W["wrecks"] is an in-memory transient dictionary (W) rather than RUN["reward"]["wrecks"]. Unless W["wrecks"] is rehydrated from RUN["reward"]["wrecks"] on load, victoryCard() reads or_(W.get("wrecks"), []) as empty and offers rewardNext instead of takeSalvage, while ACT_rewardNext() only transitions stage == "victory" to "pick" - leaving RUN["reward"]["stage"] stuck at "salvage".

4. godot/campaign/campaign.gd:4943
Quoted line: A(acts, "prizeSet", str(i) + ":add", rows[i]["room"]); A(acts, "prizeSet", str(i) + ":strip")
Trigger: Winning a battle as Chorus (_is_chorus() == true) with at least one captured prize, opening the prize modal, and leaving or setting prizeSel[i] to "add" (default when room is true and hpf >= 0.4, or via ACT_prizeSet), then clicking prizeConfirm.
Severity: Wrong result
Status: OBSERVED (High confidence)
Note: In prizePlan(), Chorus is allowed k = "add" (allow_ransom only blocks "ransom"). In ACT_prizeConfirm() (line 4969), if r["k"] == "add": runs before elif r["k"] == "strip" or _is_chorus():, so Chorus keeps the enemy hull in RUN["fleet"] (whereas if k == "strip", Chorus gets the special "is harvested (+X biomass)" message). However, if Chorus has room == false (over command cap or faction-gated), ACT_prizeStep() still emits A(acts, "prizeSet", str(i) + ":add", false) and A(acts, "prizeSet", str(i) + ":strip") (which says "Strip" in UI even though Chorus harvests for biomass). Additionally, if a non-Chorus player has two prizes where prize 0 defaults to "add" (consuming CP) leaving no room for prize 1, toggling prize 0 to "strip" recalculates prizePlan and flips prize 1's dk to "add" automatically (mine is false), silently changing an untouched row's selection.

5. godot/campaign/campaign.gd:4836
Quoted line: var debrief := beat3Debrief()
Trigger: Winning a non-finale battle on Beat 3 when beat3Debrief() returns a non-empty string, and then reloading the save or inspecting victoryCard() before clicking rewardNext.
Severity: Wrong result / Cosmetic (hides information)
Status: INFERRED (Low confidence)
Note: RUN["beat3DebriefSeen"] = true is set immediately in rewardFlow() before the player sees victoryCard() (e.g., if prizes.size() > 0, ACT_prizeStep() opens first). If the game closes or reloads during prizeStep before victoryCard() is shown, beat3DebriefSeen is already marked true in the saved run, though RUN["reward"]["victory"]["beat3Debrief"] preserves the string.

6. godot/campaign/campaign.gd:5539
Quoted line: var H = HULLS.get(u["tpl"])
Trigger: Capturing an enemy ship in battle (u["captured"] == true, u["side"] == "player") when the player's fleet is at or above commandCap(), AND the player is Chorus (_is_chorus() == true).
Severity: Wrong result
Status: INFERRED (Medium confidence)
Note: At lines 5541-5542, when fleetCP() + cp > commandCap(), the prize is auto-scrapped via var v = prizeScrap(u["tpl"]); _add_currency(v) and added to summary["scrapped"]. Unlike prizeOffer()/prizePlan() (which uses shipValue * 0.15 for strip), auto-scrap uses prizeScrap(u["tpl"]), and the toast at line 5599 prints "Over command cap for <name>: harvested for <tot> biomass." - which is consistent if prizeScrap matches harvest value, but if prizeScrap differs from strip cred, Chorus gets a different biomass payout for exceeding cap before the modal vs. stripping inside the modal.

7. godot/rules/rules.gd:4997
Quoted line: var kill = JSM.jsround(a * 0.38); var loss = min(u["crew"] - 1, JSM.jsround(d * 0.3)); t["crew"] = max(0, t["crew"] - kill); u["crew"] = max(1, u["crew"] - loss)
Trigger: Previewing boarding odds (boardOdds) vs. executing boardUnit when the attacker u has low crew or t has high repel defense.
Severity: Wrong result
Status: OBSERVED (High confidence)
Note: boardOdds() (line 4979) computes "loss": JSM.jsround(d * 0.3) without clamping to u["crew"] - 1, whereas boardUnit() clamps attacker crew loss to min(u["crew"] - 1, ...) so boarding can never reduce the attacker below 1 crew. The UI odds preview can therefore display predicted crew losses equal to or exceeding the attacker's total crew (implying self-wipe) when the attacker cannot actually lose its last crew member.

8. godot/rules/rules.gd:4987
Quoted line: if warlord and not jt(u.get("boarded")):
Trigger: A unit with treeWarlord == 2 and active "surge" command boards a target (boardUnit), triggering a hook("board", u) at line 4992 that kills the target (jt(t.get("dead")) == true) or kills the attacker (not live.call()).
Severity: Wrong result
Status: OBSERVED (High confidence)
Note: u["warlordBoard"] = {"id": t["id"], "moved": z0(u.get("hexMoved")), "spent": false}, u["boarded"] = true, u["repel"] = true, and w["fired"] = true are all mutated before hook("board", u) and the early exit if not live.call() or jt(t.get("dead")): return false on line 4993. If the "board" hook kills the target before boarding resolves, the unit still consumes its boarding action, weapons, and warlordBoard state despite boardUnit returning false.

SEAMS CHECKED AND FOUND CLEAN

- godot/main/player_settings.gd (lines 1-51): read_file safely validates JSON.parse return status and j.data is Dictionary, checks key membership in SWITCHES, VOLUMES, or CHOICES before indexing CHOICES[key] in _valid(), and read_saved() cleanly falls back from PATH to PATH + ".bak" to salvage := true partial recovery. nebula_wake() handles legacy "nebula_wake" vs "nebula_wake_on" cleanly.
- godot/campaign/campaign.gd saneRun / saneSave (lines 515-560): Validates dictionary/array types, empty cols[0], duplicate/empty node IDs, pos/curNode existence in columns, forward-only edges (columns[e[0]] < columns[e[1]]), backward reachability to a "boss" node, and boss stop resumability (done, curNode == pos, or reward.kind == "boss"). No null dereferences or out-of-bounds indexing observed.
- godot/campaign/campaign.gd rewardFlow Sector 3 boss finale path (lines 4778-4787): Sets RUN["reward"] with "kind": "boss", calls completeNode(), and exits early into _victory_reward() without running normal post-battle loot/salvage, matching saneRun boss checkpoint validation and line 5494 loot exclusion.
- godot/campaign/campaign.gd boonStep (lines 5094-5119): Properly remaps eatenCore patron, guards !PATRONS.has(p), persists boonOffer and shortPaid on RUN["reward"] so reloading cannot double-pay the 60-currency short-offer compensation, and uses _add_currency(60.0) so Chorus receives biomass.
- godot/ui/campaign/debrief_ledger.gd (lines 168-190): Uses safe .get() fallbacks for WIN_TITLE, R.get("fac"), META["stats"].get("losses", 0), s.get("lost", 0), and d.get("mins"); correctly branches Chorus vs. non-Chorus strings.
