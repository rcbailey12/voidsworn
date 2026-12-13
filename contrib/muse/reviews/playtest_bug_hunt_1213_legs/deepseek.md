# DeepSeek leg, issue 3769 (DeepThink ON and Search OFF verified before and after; signed in via persisted session; pack.md read as document upload; chat https://chat.deepseek.com/a/chat/s/cf4e5af8-6a4b-45e0-ba81-6ad25119bcc2)

Ranked candidate list:

1. godot/campaign/campaign.gd:4905-5010 (ACT_prizeConfirm) - var sh = newShip(p["tpl"]); sh["name"] = p["name"]; var mx = float(derive(sh)["maxHp"]); sh["hp"] = clampv(jsround(mx * float(or_(p.get("hpf"), 1))), 1, mx)
Trigger: win a boarding capture, keep the prize with “add”. The prize object carries "fac": u.get("fac") from the post-battle capture loop, but this add path never copies p["fac"] onto the new ship record. If newShip() defaults to the run faction, the kept hull is drawn/named/counted as the wrong faction. Severity: wrong result. OBSERVED that the line omits faction assignment; INFERRED that this matters because newShip() does not receive the prize faction. Confidence: medium-high, especially given the sibling captured-model bug.

2. godot/campaign/campaign.gd:5011-5120 (victoryCard / ACT_rewardNext) - var ws = or_(W.get("wrecks"), []) and var rw = or_(W.get("rw"), {})
Trigger: save and reload while the reward screen is open, or after prize confirmation before salvage/boon. RUN["reward"] stores wrecks and rw, but the UI reads transient W. On resume, if W is not rebuilt, the salvage list appears empty and the boon/mod branch is skipped. Severity: softlock or wrong result depending on rebuild path. INFERRED. Confidence: medium.

3. godot/campaign/campaign.gd:4772-4860 (rewardFlow) - var confirmed: Array = summary.get("nem", []).filter(func(line): return line.begins_with("Weakness confirmed: "))
Trigger: a battle summary that has "nem": null rather than a missing key. Other code in the same pack defensively uses or_(summary.get("nem"), []), so null is plausible. Then .filter() is called on null. Severity: crash. INFERRED. Confidence: medium.

4. godot/campaign/campaign.gd:4905-5010 (prizePlan) - var hf = HULLS[p["tpl"]]["fac"] if HULLS.has(p["tpl"]) else null
Trigger: a Voidsworn prize where the captured ship’s actual p["fac"] differs from the hull template’s HULLS[tpl]["fac"] (or a legacy/restored prize lacking reliable template faction). The rip/cinder decision uses the template faction, not the captured prize faction. Severity: wrong result - a Hegemony/Eclipse prize can be kept when it should be cinder-locked, or marked ripped incorrectly. INFERRED. Confidence: low-medium.

5. godot/campaign/campaign.gd:4905-5010 (ACT_prizeSet) - if _is_chorus(): if k == "ransom": return; if k == "add": ...
Trigger: a non-Chorus prizeSet i:add action for a row whose room is false, via a stale saved selection or a UI path that does not honor the disabled flag. The non-Chorus branch does not re-check rows[i]["room"] before writing R["prizeSel"][i] = "add"; prizePlan() will later fallback if room is false, but the selection can persist inconsistently. Severity: wrong result. INFERRED. Confidence: low.

6. godot/main/player_settings.gd (full, _valid) - if typeof(value) == typeof(option[0]) and value == option[0]:
Trigger: a settings choice saved from JSON as a float while the corresponding SETTINGS_CHOICES option value is an int. _valid() rejects it, read_file() returns null, and the setting falls back to backup/partial/default instead of carrying into the run. Severity: wrong result - chosen setting does not carry. INFERRED. Confidence: low-medium.

Seams checked and found clean: read_file/read_saved unknown-key filtering and salvage fallback; saneRun column/duplicate-id/edge-direction/reachability checks; captureChance/boardOdds boss zero-chance and boarding math; prizePlan Chorus ransom suppression and fallback from “add” when no room; ACT_takeSalvage over-cap tow scrap path; rewardFlow final Sector 3 boss skip of prizes/wrecks; debrief headline/outcome text selection.
