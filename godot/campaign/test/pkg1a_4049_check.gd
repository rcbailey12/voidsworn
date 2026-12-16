# Issue #4049 Package 1A (Blind Arm C - Neon):
# Covers all 6 live playtest bugs, dead-offer filters, Option A player-facing name guard,
# dead-state cleanup, Chorus role persistence, objective win-rule text, enemy heal logging,
# Fire for effect target preview, 0% boarding suppression, torpedo auto-reload,
# shipyard buyable hull specs + 1-click buy & fit, Core Sync / wing honors, and no ellipsis truncation.
# Headless:
#   godot --headless --path godot --script res://campaign/test/pkg1a_4049_check.gd
extends SceneTree
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "return_value_discarded")

const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const Campaign := preload("res://campaign/campaign.gd")
const View := preload("res://campaign/campaign_view.gd")
const Battle := preload("res://scenes/battle/battle.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const CampaignTips := preload("res://ui/campaign/campaign_tips.gd")
const MapIntel := preload("res://ui/campaign/map_intel.gd")
const Yard := preload("res://ui/campaign/shipyard.gd")

const SKIP_DIRS := ["test", "tests", "bench", "gallery", "gen", ".godot", "addons", "tools"]
const JSON_ROOTS := ["res://rules/data", "res://campaign/data", "res://story/data"]
const FORBIDDEN_PLAYER_WORDS := ["Nemesis", "Hegemony", "Deathless", "Ithar", "Corsair", "Voidsworn"]

var fails := 0
var passed := 0


func _initialize() -> void:
	GUARD.arm(self, "pkg1a_4049_check", 90.0)
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	if ok:
		passed += 1
		print("PASS  " + what)
	else:
		fails += 1
		printerr("FAIL  " + what)


func _fresh_api(cfg: Dictionary) -> API:
	var api := API.new()
	var err := api.load_rules()
	check(err == "", "rules load cleanly (%s)" % err)
	api.hard_stop = true
	api.new_battle_scenario(cfg)
	api.R.B["terrain"] = {}
	return api


func _fresh_campaign(seed_val := 4049) -> Campaign:
	var c := Campaign.new()
	var err := c.load_tables()
	check(err == "", "campaign tables load cleanly (%s)" % err)
	c.persist_on = false
	c.fixed_clock = true
	c.rng.rnd_seed(seed_val)
	c.META = c.migrateMeta(c.defaultMeta())
	for id in c.ADMIRALS.keys():
		c.META["admirals"][id] = true
	return c


func _cap_units(R, side: String) -> Array:
	var out := []
	for u in R.B["units"]:
		if not R.jt(u.get("isSq")) and u["side"] == side:
			out.append(u)
	return out


func _test_bug1_reserve_command() -> void:
	var api := _fresh_api({
		"seed": 40491, "admiral": "grax", "fac_player": "corsair",
		"fleet": ["c_marauder", "c_reaver"], "fac": "hegemony", "enemies": ["h_picket", "h_picket"],
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "sector": 1,
		"relics": ["spare"],
	})
	var R = api.R
	var P := _cap_units(R, "player")
	R.B["round"] = 1
	var first_ok: bool = R.useCommand("player")
	check(first_ok, "Bug 1: first surge Command fires on round 1")
	var info1: Dictionary = api.command_info()
	check(bool(info1.get("reserve_pending", false)) and int(info1.get("power", 0)) == 1 and str(info1.get("effect", "")).contains("+2 movement"),
		"Bug 1: same-round pending Reserve Command shows Power 1 (+2 movement)")
	var tip1: String = Battle._command_tip(info1)
	check(tip1.contains("Reserve Signal Key ready next round") and tip1.contains("+2 movement"),
		"Bug 1: pending Reserve Command tooltip promises +2 movement next round")

	# Round 3: normal tier would be 2 (+4 movement), but Reserve Signal Key fires at tier 0 (+2 movement) with no rider.
	R.B["round"] = 3
	R.B["rider"] = {"k": "grax", "r": 1}
	var mp0: float = float(P[0]["mp"])
	var info3: Dictionary = api.command_info()
	check(int(R.cmdTier()) == 0, "Bug 1: cmdTier returns 0 for Reserve Signal Key on round 3")
	check(not bool(info3.get("used", true)) and bool(info3.get("reserve", false)) and int(info3.get("power", 0)) == 1,
		"Bug 1: command_info marks Reserve Command ready at Power 1")
	check(str(info3.get("effect", "")).contains("+2 movement") and not str(info3.get("effect", "")).contains("+4 movement"),
		"Bug 1: Reserve Command effect matches tier 0 (+2 movement, not +4)")
	check(str(info3.get("rider", "x")) == "" and str(info3.get("next", "x")) == "",
		"Bug 1: Reserve Command promises no second rider and no power growth")
	var tip3: String = Battle._command_tip(info3)
	check(tip3.contains("+2 movement") and not tip3.contains("Already used") and not tip3.contains("+4 movement"),
		"Bug 1: Reserve Command hover tip matches actual +2 movement")
	var second_ok: bool = R.useCommand("player")
	var gained: float = float(P[0]["mp"]) - mp0
	check(second_ok and is_equal_approx(gained, 2.0) and int(R.B["cmd"]["tier"]) == 0,
		"Bug 1: Reserve Command grants exact +2 movement matching preview (got +%s)" % str(gained))
	check(int(R.B["rider"]["r"]) == 1, "Bug 1: Reserve Command does not apply a second rider")


func _test_bug2_rapid_regrowth_sections() -> void:
	var api := _fresh_api({
		"seed": 40492, "admiral": "matriarch", "fac_player": "chorus",
		"fleet": ["b_razor"], "fac": "hegemony", "enemies": ["h_picket"],
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "sector": 1,
	})
	var R = api.R
	var u: Dictionary = _cap_units(R, "player")[0]
	u["ab"] = "regrow"
	u["abCd"] = 0
	# Case A: unbroken damaged sections
	var pmax := float(u["sec"]["prow"]["max"])
	var mmax := float(u["sec"]["mid"]["max"])
	var emax := float(u["sec"]["eng"]["max"])
	u["sec"]["prow"]["hp"] = max(1.0, pmax - 15.0)
	u["sec"]["mid"]["hp"] = max(1.0, mmax - 20.0)
	u["sec"]["eng"]["hp"] = emax
	u["hp"] = float(u["sec"]["prow"]["hp"]) + float(u["sec"]["mid"]["hp"]) + float(u["sec"]["eng"]["hp"])
	u["maxHp"] = pmax + mmax + emax
	R.B["log"] = []
	var hp_before := float(u["hp"])
	var ok: bool = R.useAbility(u)
	var sec_sum := float(u["sec"]["prow"]["hp"]) + float(u["sec"]["mid"]["hp"]) + float(u["sec"]["eng"]["hp"])
	check(ok and float(u["hp"]) > hp_before and is_equal_approx(sec_sum, float(u["hp"])),
		"Bug 2 (unbroken): Rapid regrowth syncs section HP sum (%s) with ship HP (%s)" % [str(sec_sum), str(u["hp"])])
	check(R.B["log"].any(func(e): return str(e.get("m", "")).contains("Rapid regrowth")),
		"Bug 2: Rapid regrowth logs heal in battle log")

	# Case B: broken prow section restored when healing exceeds unbroken deficits
	u["abCd"] = 0
	u["sec"]["prow"]["hp"] = 0.0
	u["sec"]["prow"]["broken"] = true
	u["sec"]["mid"]["hp"] = mmax
	u["sec"]["eng"]["hp"] = emax
	u["hp"] = mmax + emax
	var ok2: bool = R.useAbility(u)
	var sec_sum2 := float(u["sec"]["prow"]["hp"]) + float(u["sec"]["mid"]["hp"]) + float(u["sec"]["eng"]["hp"])
	check(ok2 and not R.jt(u["sec"]["prow"].get("broken")) and is_equal_approx(sec_sum2, float(u["hp"])),
		"Bug 2 (broken): Rapid regrowth mends broken section and keeps section sum (%s) synced with hull (%s)" % [str(sec_sum2), str(u["hp"])])


func _test_bug3_dreadnought_boarding_loop() -> void:
	var api := _fresh_api({
		"seed": 40493, "admiral": "vex", "fac_player": "voidsworn",
		"fleet": ["warden"], "fac": "hegemony", "enemies": ["h_dominion"],
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "boss", "sector": 3,
	})
	var R = api.R
	var p: Dictionary = _cap_units(R, "player")[0]
	var boss: Dictionary = _cap_units(R, "enemy")[0]
	boss["boss"] = true
	boss["crewMax"] = 120
	boss["crew"] = 120
	p["crewMax"] = 10
	p["crew"] = 4
	p["captured"] = false
	boss["q"] = 10; boss["r"] = 10; boss["facing"] = 3
	p["q"] = 9; p["r"] = 10; p["facing"] = 0
	R.settleFoot(boss); R.settleFoot(p)

	check(not R.boardCanCaptureOrScuttle(boss, p), "Bug 3: enemy cannot capture player's own hull")
	check(R.captureChance(boss, p) == 0.0, "Bug 3: captureChance is 0% for enemy boarding non-captured player hull")
	check(not R._aiHasBoardTarget(boss) and not R.tacticBoard(boss),
		"Bug 3: Dreadnought boss AI refuses infinite-overrun boarding on player frigate")

	# Run AI activation: boss must NOT overrun-board the player frigate.
	R.B["log"] = []
	R.startSideTurn("enemy")
	boss["q"] = 10; boss["r"] = 10; boss["facing"] = 3
	p["q"] = 9; p["r"] = 10; p["facing"] = 0
	R.aiUnit(boss)
	var boarded_log: bool = R.B["log"].any(func(e): return str(e.get("m", "")).contains("overrun") or str(e.get("m", "")).contains("boards"))
	check(not boarded_log, "Bug 3: Dreadnought boss AI does not repeatedly overrun-board player frigate")

	# Enemy CAN still recapture a player-captured prize.
	p["captured"] = true
	check(R.boardCanCaptureOrScuttle(boss, p) and R.captureChance(boss, p) >= 70.0,
		"Bug 3: enemy can still recapture a player-captured prize hull")


func _test_bug4_carrier_ring2_spawn() -> void:
	var api := _fresh_api({
		"seed": 40494, "admiral": "matriarch", "fac_player": "chorus",
		"fleet": ["b_brood", "b_drone", "b_drone", "b_drone"], "fac": "hegemony", "enemies": ["h_picket"],
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "sector": 1,
	})
	var R = api.R
	# Clear existing wings so we can test fresh deployWings with ring-1 completely blocked by map edges + allies/rocks.
	for u in R.B["units"]:
		if R.jt(u.get("isSq")): u["dead"] = true
	var ps := _cap_units(R, "player")
	var carrier: Dictionary = ps[0]
	# Pick an actual on-board map-edge hex so we test both map-edge and ally blocking simultaneously.
	var edge_hex: Dictionary = R.boardHexes()[0]
	for bh in R.boardHexes():
		var off := 0
		for d in R.DIRS:
			if not R.onBoard(int(bh.q) + int(d[0]), int(bh.r) + int(d[1])): off += 1
		if off >= 2:
			edge_hex = bh
			break
	carrier["q"] = int(edge_hex.q); carrier["r"] = int(edge_hex.r); carrier["facing"] = 0
	R.settleFoot(carrier)
	# Block every on-board ring-1 hex around the carrier with allies and rocks.
	var r1_hexes := []
	var centers := [{"q": int(carrier["q"]), "r": int(carrier["r"])}] + ([R.bowOf(carrier)] if R._fp2(carrier) else [])
	var seen := {}
	for c in centers: seen[R.hkey(c.q, c.r)] = 1
	for c in centers:
		for d in R.DIRS:
			var hq: int = int(c.q) + int(d[0])
			var hr: int = int(c.r) + int(d[1])
			var k: String = R.hkey(hq, hr)
			if seen.has(k): continue
			seen[k] = 1
			if R.onBoard(hq, hr): r1_hexes.append({"q": hq, "r": hr})
	for i in range(r1_hexes.size()):
		if i + 1 < ps.size():
			ps[i + 1]["q"] = r1_hexes[i]["q"]
			ps[i + 1]["r"] = r1_hexes[i]["r"]
		else:
			R.B["terrain"][R.hkey(r1_hexes[i]["q"], r1_hexes[i]["r"])] = "rock"
	var hs: Array = R.launchHexes(carrier)
	check(not hs.is_empty(), "Bug 4: launchHexes overflows to ring-2 free hexes when ring-1 is completely blocked")
	var want_wings := int(R.z0(carrier.get("hangar")))
	R.deployWings()
	var spawned: int = R.squadronsOf(carrier).size()
	check(spawned == want_wings and want_wings > 0,
		"Bug 4: carrier deploys all %d paid-for wings via ring-2 overflow (spawned %d)" % [want_wings, spawned])


func _test_bug5_chorus_eat_core_filter() -> void:
	var c := _fresh_campaign(40495)
	c.newRun("matriarch", "chorus")
	c.RUN["sector"] = 3
	c.RUN["map"] = c.genSector(3)
	c.META["favour"] = {"iron": 0.0, "rook": 3.0, "storm": 4.0, "hunger": 8.0, "star": 12.0, "ember": 25.0}
	var elig: Array = c.coreEatEligible()
	check(elig.has("iron") and elig.has("rook"), "Bug 5: unsynced (Listening) cores remain eligible for Eat a Core")
	check(not elig.has("storm") and not elig.has("hunger") and not elig.has("star") and not elig.has("ember"),
		"Bug 5: Partial sync, Synced, and Full sync cores are filtered out of Eat a Core (%s)" % str(elig))
	check(not c.applyEatCore("storm") and not c.applyEatCore("star"),
		"Bug 5: applyEatCore rejects already-synced cores")


func _test_bug6_hold_station_round6_retreat() -> void:
	var api := _fresh_api({
		"seed": 40496, "admiral": "vex", "fac_player": "voidsworn",
		"fleet": ["warden"], "fac": "hegemony", "enemies": ["h_picket", "h_picket", "h_picket", "h_picket"],
		"obj": "defend", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "sector": 1,
	})
	var R = api.R
	var p: Dictionary = _cap_units(R, "player")[0]
	p["hp"] = max(1.0, floor(float(p["maxHp"]) * 0.15))
	R.B["round"] = 6
	R.B["obj"]["rounds"] = 6
	R.B["obj"]["hp"] = 2
	check(R.isFinalHoldRound(), "Bug 6: round 6 of Hold the station with integrity > 0 is detected as final hold round")
	check(not R.botShouldRetreat() and not api.should_auto_retreat(),
		"Bug 6: auto-battle does not retreat on final round (round 6) of Hold the station")

	# Control: same battered 1v4 fleet in a normal rout battle DOES trigger botShouldRetreat.
	R.B["obj"] = {"type": "rout"}
	R.B["round"] = 2
	check(R.botShouldRetreat() and api.should_auto_retreat(),
		"Bug 6 control: critically outmatched 1v4 rout fleet still triggers auto-retreat")


func _test_group2_filters_leaks_and_medals() -> void:
	# 1. Storm Array filtered for zero-shield factions (Chorus & Eclipse)
	var cs := _fresh_campaign(5000)
	for zfac in [["matriarch", "chorus"], ["nekhet", "deathless"]]:
		var saw_storm := false
		for s in range(40):
			cs.rng.rnd_seed(5000 + s)
			cs.newRun(zfac[0], zfac[1])
			cs.RUN["mastery"] = 2
			var offer: Array = cs._roll_aspect_offer()
			if offer.has("storm"): saw_storm = true
		check(not saw_storm, "Group 2: Storm Array never offered to zero-shield faction %s across 40 rolls" % zfac[1])
	var saw_sunward_storm := false
	for s in range(40):
		cs.rng.rnd_seed(5100 + s)
		cs.newRun("vex", "voidsworn")
		cs.RUN["mastery"] = 2
		if cs._roll_aspect_offer().has("storm"): saw_sunward_storm = true
	check(saw_sunward_storm, "Group 2: Storm Array remains offered to shielded factions")

	# 2. Pure +XP relic (logbook) filtered out in late Sector 3 (Jump 6-7 / right before Final Boss)
	var cx := _fresh_campaign(40497)
	cx.newRun("vex", "voidsworn")
	cx.RUN["sector"] = 1
	cx.RUN["curNode"] = cx.RUN["map"]["cols"][2][0]["id"]
	check(cx.relicUseful("logbook"), "Group 2: logbook (+XP relic) is useful in Sector 1")
	cx.RUN["sector"] = 3
	cx.RUN["map"] = cx.genSector(3)
	for col_idx in [5, 6]:
		cx.RUN["curNode"] = cx.RUN["map"]["cols"][col_idx][0]["id"]
		check(not cx.relicUseful("logbook"), "Group 2: logbook (+XP relic) filtered out in Sector 3 col %d (Jump %d)" % [col_idx, col_idx + 1])

	# 3. Chorus credits leaks fixed across relics, Scarcity, Repair dock, Bounty
	var ch := _fresh_campaign(40498)
	ch.newRun("matriarch", "chorus")
	var ledger_d := ch.relicDesc("ledger")
	var salvage_d := ch.relicDesc("salvage")
	var ledger2_d := ch.relicDesc("ledger2")
	check(ledger_d.contains("biomass") and not ledger_d.to_lower().contains("credit"),
		"Group 2: Chorus Cold-space hoard uses biomass (%s)" % ledger_d)
	check(salvage_d.contains("biomass") and not salvage_d.to_lower().contains("credit"),
		"Group 2: Chorus Scavenger gut uses biomass (%s)" % salvage_d)
	check(ledger2_d.contains("biomass") and not ledger2_d.to_lower().contains("credit"),
		"Group 2: Chorus Black Fleet Ledger uses biomass (%s)" % ledger2_d)
	var scarce_d := View.condition_detail(ch, ch.SECTOR_CONDS["scarce"])
	check(scarce_d.contains("biomass") and not scarce_d.to_lower().contains("credit"),
		"Group 2: Chorus Scarcity condition uses biomass (%s)" % scarce_d)
	var dry_stop: Dictionary = View.stop(ch, {"id": "1-0", "col": 1, "type": "drydock", "done": false})
	check(str(dry_stop["name"]) == "Regrowth pool" and not str(dry_stop["objective"]).to_lower().contains("credit") and str(dry_stop["objective"]).contains("biomass"),
		"Group 2: Chorus drydock stop uses Regrowth pool and biomass")
	var bty_stop: Dictionary = View.stop(ch, {"id": "2-0", "col": 2, "type": "battle", "enc": "rout", "mod": "bounty", "done": false})
	check(str(bty_stop["mod_d"]).contains("biomass") and not str(bty_stop["mod_d"]).to_lower().contains("credit"),
		"Group 2: Chorus Bounty modifier uses biomass (%s)" % str(bty_stop["mod_d"]))

	# 4. Wider counsel mastery description in both tables
	for p in ["res://rules/data/tables.json", "res://campaign/data/campaign_tables.json"]:
		var doc = JSON.parse_string(FileAccess.get_file_as_string(p))
		var wc := str(doc["tables"]["MASTERY_PERKS"][2]["d"])
		check(wc.contains("Flagship Aspect") and not wc.to_lower().contains("refit"),
			"Group 2: %s Wider counsel describes 4 Flagship Aspects (%s)" % [p.get_file(), wc])

	# 5. Medals glyph: Hunter Slain N -> H
	var med_doc = JSON.parse_string(FileAccess.get_file_as_string("res://story/data/medals.json"))
	var hs_glyph := ""
	for m in med_doc["medals"]:
		if m.get("id") == "nemesis_slain":
			hs_glyph = str(m.get("glyph", ""))
	check(hs_glyph == "H", "Group 2: medals.json Hunter Slain glyph is H (got '%s')" % hs_glyph)


# Option A Automated Player-Facing Name Guard
static func _has_leaked_word(text: String, word: String) -> bool:
	var low := text.to_lower()
	var wlow := word.to_lower()
	if not low.contains(wlow):
		return false
	# Skip internal resource/file paths and single lower-case identifier tokens.
	if text.begins_with("res://") or text.begins_with("user://"):
		return false
	if text == wlow:
		return false
	var re := RegEx.create_from_string("(?i)\\b" + wlow + "\\b")
	if re.search(text) == null:
		return false
	# Capitalized or appears inside multi-word player-facing text (not a code/asset path).
	var has_cap := text.contains(word)
	var is_prose := text.contains(" ") and not text.contains("/") and not text.contains(".gd") and not text.contains(".json") and not text.contains(".png") and not text.contains(".glb")
	return has_cap or is_prose


static func _gd_literals(src: String) -> Array:
	var out := []
	var i := 0
	var n := src.length()
	while i < n:
		var c := src[i]
		if c == "#":
			while i < n and src[i] != "\n": i += 1
		elif c == "\"" or c == "'":
			if src.substr(i, 3) == c.repeat(3):
				var j := src.find(c.repeat(3), i + 3)
				i = n if j < 0 else j + 3
				continue
			var j := i + 1
			while j < n and src[j] != c and src[j] != "\n":
				if src[j] == "\\": j += 1
				j += 1
			out.append(src.substr(i + 1, j - i - 1))
			i = j + 1
		else:
			i += 1
	return out


func _walk_files(dir: String, exts: Array, out: Array) -> void:
	for d in DirAccess.get_directories_at(dir):
		if d in SKIP_DIRS: continue
		_walk_files(dir.path_join(d), exts, out)
	for f in DirAccess.get_files_at(dir):
		if f.get_extension() in exts:
			out.append(dir.path_join(f))


func _collect_json_strings(v, out: Array) -> void:
	if v is String:
		out.append(v)
	elif v is Array:
		for x in v: _collect_json_strings(x, out)
	elif v is Dictionary:
		for k in v: _collect_json_strings(v[k], out)


func _test_option_a_player_name_guard() -> void:
	# Self-check the scanner so regressions in the guard itself are caught.
	check(_has_leaked_word("Hunter vs Nemesis", "Nemesis") and not _has_leaked_word("nemesis", "Nemesis"),
		"Option A guard: catches player-facing Nemesis and ignores internal id")
	check(_has_leaked_word("The Voidsworn fleet attacks", "Voidsworn") and not _has_leaked_word("voidsworn", "Voidsworn"),
		"Option A guard: catches player-facing raw faction name and ignores internal id")

	var hits := []
	var gd_files := []
	for root_dir in ["res://ui", "res://story", "res://scenes", "res://campaign", "res://rules"]:
		_walk_files(root_dir, ["gd"], gd_files)
	for path in gd_files:
		if path.contains("_shots.gd") or path.contains("capture"): continue
		var src := FileAccess.get_file_as_string(path)
		for lit in _gd_literals(src):
			for w in FORBIDDEN_PLAYER_WORDS:
				if _has_leaked_word(lit, w):
					hits.append("%s (%s): %s" % [path, w, lit.left(80)])
	var json_files := []
	for jr in JSON_ROOTS:
		_walk_files(jr, ["json"], json_files)
	for path in json_files:
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
		var strs := []
		_collect_json_strings(parsed, strs)
		for s in strs:
			for w in FORBIDDEN_PLAYER_WORDS:
				if _has_leaked_word(s, w):
					hits.append("%s (%s): %s" % [path, w, s.left(80)])
	check(hits.is_empty(), "Option A player-facing name guard: 0 leaks of Nemesis or raw faction IDs (%s)" % str(hits.slice(0, 5)))


func _test_group3_dead_state_and_chorus_roles() -> void:
	# 1. Dead state removed from tables.json and battle state
	var tdoc = JSON.parse_string(FileAccess.get_file_as_string("res://rules/data/tables.json"))
	check(not tdoc["tables"].has("MASTERY_XP"), "Group 3: dead MASTERY_XP removed from tables.json")
	check(not tdoc["tables"].has("COMMANDS") and not (tdoc["required"] as Array).has("COMMANDS"),
		"Group 3: dead COMMANDS fallback removed from tables.json")
	var api := _fresh_api({
		"seed": 40499, "admiral": "vex", "fac_player": "voidsworn",
		"fleet": ["harrow"], "fac": "hegemony", "enemies": ["h_picket"],
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "sector": 1,
	})
	var R = api.R
	var u0: Dictionary = _cap_units(R, "player")[0]
	check(not R.B.has("resolve"), "Group 3: dead B.resolve removed from battle state")
	check(not u0.has("lockOn") and not u0.has("fullAhead"), "Group 3: dead lockOn and fullAhead removed from unit state")

	# 2. Chorus ship roles persist across battles; only new ships are prompted
	var c := _fresh_campaign(40500)
	c.META["mastery"]["matriarch"] = 100
	c.META["lineage"] = {"matriarch": {"picks": ["B:0:0"], "capstone": null, "respecs": 0}}
	c.newRun("matriarch", "chorus")
	var fleet: Array = c.RUN["fleet"]
	check(fleet.size() >= 2, "Group 3: Chorus starting fleet has at least 2 ships")
	var api1 := API.new()
	api1.load_rules()
	api1.R.META = c.META
	api1.new_battle(c.RUN, {"seed": 40501, "fac": "hegemony", "enemies": [{"tpl": "h_picket"}], "obj": "rout", "shape": "open", "map": "open", "kind": "battle"})
	var ships1 := _cap_units(api1.R, "player")
	check(api1.roles_open() and api1.ask().get("id") == ships1[0]["id"],
		"Group 3: Battle 1 prompts first Chorus ship without a role")
	check(api1.answer("screen"), "Group 3: Battle 1 assigns screen to ship 0")
	check(api1.answer("mend"), "Group 3: Battle 1 assigns mend to ship 1")
	while not api1.ask().is_empty():
		api1.answer("strike")
	check(fleet[0].get("treeRole") == "screen" and fleet[1].get("treeRole") == "mend",
		"Group 3: chosen Chorus roles persist directly onto campaign fleet ships")

	# Add a brand new 3rd ship and start Battle 2: existing ships keep roles and are NOT re-prompted; only the new ship is prompted!
	var new_ship: Dictionary = c.newShip("b_drone")
	fleet.append(new_ship)
	var api2 := API.new()
	api2.load_rules()
	api2.R.META = c.META
	api2.new_battle(c.RUN, {"seed": 40502, "fac": "hegemony", "enemies": [{"tpl": "h_picket"}], "obj": "rout", "shape": "open", "map": "open", "kind": "battle"})
	var ships2 := _cap_units(api2.R, "player")
	check(ships2[0].get("treeRole") == "screen" and ships2[1].get("treeRole") == "mend",
		"Group 3: Battle 2 restores persisted Chorus roles for existing ships")
	check(api2.roles_open() and api2.ask().get("id") == ships2[ships2.size() - 1]["id"],
		"Group 3: Battle 2 prompts ONLY the new ship without a chosen role")
	check(api2.answer("screen") and api2.ask().is_empty(), "Group 3: Battle 2 finishes prompting after new ship chooses")


func _test_group4_combat_clarity() -> void:
	# 1. Clear 1-line objective win rules (Intercept, Relay, Breakthrough east edge, Rout CP threshold)
	var b := Battle.new()
	var api := _fresh_api({
		"seed": 40503, "admiral": "vex", "fac_player": "voidsworn",
		"fleet": ["penitent", "harrow"], "fac": "hegemony", "enemies": ["h_vanguard", "h_picket"],
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "sector": 1,
	})
	b.api = api
	b.boss_fight = false
	b.V = {"round": 1, "units": [], "obj": {"type": "rout"}}
	check(b._objective() == "Objective: break their fleet" and b._objective_rule().contains("35%"),
		"Group 4: Rout objective keeps headline and exposes 35%% CP win rule (%s)" % b._objective_rule())
	b.V["obj"] = {"type": "break", "need": 2, "out": 0}
	check(b._objective().contains("east edge") and b._objective().ends_with("or break their fleet") and b._objective_rule().contains("east edge"),
		"Group 4: Breakthrough objective uses east edge and keeps rout clause")
	b.V["obj"] = {"type": "intercept", "need": 2, "total": 3, "kill": 0}
	check(b._objective().contains("before they escape") and b._objective_rule().contains("east edge"),
		"Group 4: Intercept objective has 1-line win rule")
	b.V["obj"] = {"type": "hold", "score": 1, "escore": 0}
	check(b._objective().contains("unopposed") and b._objective().ends_with("or break their fleet") and b._objective_rule().contains("3 rounds"),
		"Group 4: Relay objective has 1-line win rule")
	b.free()

	# 2. Enemy heal/transfer logging (Spare frame link + hull regen + Chorus feed)
	var api_h := _fresh_api({
		"seed": 40504, "admiral": "vex", "fac_player": "voidsworn",
		"fleet": ["harrow"], "fac": "deathless", "enemies": ["d_harvester", "d_scythe"],
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "sector": 1,
	})
	var Rh = api_h.R
	var es := _cap_units(Rh, "enemy")
	es[0]["ab"] = "reclaim"; es[0]["abCd"] = 0
	es[0]["q"] = 12; es[0]["r"] = 10
	es[1]["q"] = 13; es[1]["r"] = 10
	es[1]["hp"] = floor(float(es[1]["maxHp"]) * 0.5)
	Rh.B["log"] = []
	check(Rh.useAbility(es[0]), "Group 4: enemy Spare frame link fires")
	check(Rh.B["log"].any(func(e): return str(e.get("m", "")).contains("Spare frame link: +") and str(e.get("m", "")).contains("hull")),
		"Group 4: enemy Spare frame link logs exact heal in battle log (%s)" % str(Rh.B["log"]))
	es[1]["hullRegen"] = 6
	es[1]["hp"] = floor(float(es[1]["maxHp"]) * 0.5)
	Rh.B["log"] = []
	Rh.startSideTurn("enemy")
	check(Rh.B["log"].any(func(e): return str(e.get("m", "")).contains("Hull regen: +6 hull")),
		"Group 4: enemy passive hull regen logs heal in battle log")

	# 3. Fire for effect target preview (read-only)
	var api_b := _fresh_api({
		"seed": 40505, "admiral": "vex", "fac_player": "voidsworn",
		"fleet": ["penitent"], "fac": "hegemony", "enemies": ["h_picket"],
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "sector": 1,
	})
	var Rb = api_b.R
	var pb: Dictionary = _cap_units(Rb, "player")[0]
	var eb: Dictionary = _cap_units(Rb, "enemy")[0]
	pb["q"] = 8; pb["r"] = 8; pb["facing"] = 0
	eb["q"] = 11; eb["r"] = 8; eb["facing"] = 3
	var rng_before: int = Rb.rng.rng_s
	var cinfo: Dictionary = api_b.command_info()
	check(Rb.rng.rng_s == rng_before, "Group 4: Fire for effect preview does not touch RNG")
	var ttext := str(cinfo.get("targets_text", ""))
	check(ttext.contains(str(pb["name"])) and ttext.contains(str(eb["name"])),
		"Group 4: Fire for effect command_info previews exact target (%s)" % ttext)
	var ctip: String = Battle._command_tip(cinfo)
	check(ctip.contains("Will fire on:") and ctip.contains(str(eb["name"])),
		"Group 4: Fire for effect hover tip shows who it will shoot")

	# 4. 0% boarding suppression
	var api_bd := _fresh_api({
		"seed": 40506, "admiral": "vex", "fac_player": "voidsworn",
		"fleet": ["warden"], "fac": "hegemony", "enemies": ["h_dominion"],
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "boss", "sector": 3,
	})
	var Rbd = api_bd.R
	var pbd: Dictionary = _cap_units(Rbd, "player")[0]
	var ebd: Dictionary = _cap_units(Rbd, "enemy")[0]
	ebd["boss"] = true
	pbd["q"] = 8; pbd["r"] = 8; ebd["q"] = 9; ebd["r"] = 8
	Rbd.settleFoot(pbd); Rbd.settleFoot(ebd)
	api_bd.version += 1
	check((api_bd.ui_info(pbd["id"])["board"] as Array).is_empty(),
		"Group 4: 0% boarding target (boss) is omitted from ui_info board menu")
	ebd["boss"] = false
	ebd["crew"] = 2
	api_bd.version += 1
	check(not (api_bd.ui_info(pbd["id"])["board"] as Array).is_empty(),
		"Group 4: >0% boarding target still appears in ui_info board menu")

	# 5. Free Reload torpedoes auto-resolve (and manual when Cracked Coolant Manifold is equipped)
	var api_r := _fresh_api({
		"seed": 40507, "admiral": "vex", "fac_player": "voidsworn",
		"fleet": ["harrow"], "fac": "hegemony", "enemies": ["h_picket"],
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "sector": 1,
	})
	var Rr = api_r.R
	var pr: Dictionary = _cap_units(Rr, "player")[0]
	var er: Dictionary = _cap_units(Rr, "enemy")[0]
	pr["ab"] = "reload"; pr["abCd"] = 0
	pr["q"] = 8; pr["r"] = 8; pr["facing"] = 0
	er["q"] = 11; er["r"] = 8; er["facing"] = 3
	var ti := -1
	for i in range(pr["weapons"].size()):
		if pr["weapons"][i]["k"] == "torp": ti = i; break
	check(ti >= 0, "Group 4: harrow fixture has torpedoes")
	if ti >= 0:
		Rr.fireWeapon(pr, ti, er)
		check(not Rr.jt(pr["weapons"][ti].get("fired")) and int(Rr.z0(pr["weapons"][ti].get("cdLeft"))) == 0 and int(pr["abCd"]) > 0,
			"Group 4: free Reload torpedoes auto-resolves right after firing (cdLeft=0, abCd=%d)" % int(pr["abCd"]))
		# Also test turn-start auto-reload when tubes are still on cooldown and abCd reaches 0.
		pr["weapons"][ti]["cdLeft"] = 3
		pr["abCd"] = 1
		Rr.startSideTurn("player")
		check(int(Rr.z0(pr["weapons"][ti].get("cdLeft"))) == 0 and int(pr["abCd"]) > 0,
			"Group 4: free Reload torpedoes auto-resolves at turn start when tubes are empty and reload comes off cooldown")

	# With Cracked Coolant Manifold (3% hull cost), auto-reload MUST stay manual!
	var api_rc := _fresh_api({
		"seed": 40508, "admiral": "vex", "fac_player": "voidsworn",
		"fleet": ["harrow"], "fac": "hegemony", "enemies": ["h_picket"],
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "sector": 1,
		"relics": ["coolant"],
	})
	var Rrc = api_rc.R
	var prc: Dictionary = _cap_units(Rrc, "player")[0]
	var erc: Dictionary = _cap_units(Rrc, "enemy")[0]
	prc["ab"] = "reload"; prc["abCd"] = 0
	prc["q"] = 8; prc["r"] = 8; prc["facing"] = 0
	erc["q"] = 11; erc["r"] = 8; erc["facing"] = 3
	var hp_c0 := float(prc["hp"])
	var tic := -1
	for i in range(prc["weapons"].size()):
		if prc["weapons"][i]["k"] == "torp": tic = i; break
	if tic >= 0:
		Rrc.fireWeapon(prc, tic, erc)
		check(int(Rrc.z0(prc["weapons"][tic].get("cdLeft"))) > 0 and int(prc["abCd"]) == 0 and float(prc["hp"]) == hp_c0,
			"Group 4: Reload torpedoes stays manual when Cracked Coolant Manifold would cost hull")


func _test_group4_shipyard_and_tooltips() -> void:
	var c := _fresh_campaign(40509)
	c.newRun("ashgrove", "voidsworn")
	c.RUN["credits"] = 1000.0
	c.RUN["cpCap"] = 20.0
	c.META["favour"]["iron"] = 6.0
	c.RUN["patrons"] = ["iron", "storm", "hunger", "rook"]
	var carrier: Dictionary = c.RUN["fleet"][0]
	carrier["wingXp"] = 5.0
	carrier["wingPerks"] = ["aces"]

	# 1. Core Sync progress + Wing honors exposed in campaign_view
	var sn: Dictionary = View.sector_notes(c)
	var iron_row := {}
	for row in sn["cores"]:
		if row.get("id") == "iron": iron_row = row
	check(iron_row.get("tier_name") == "Partial sync" and float(iron_row.get("sync", 0)) == 6.0 and int(iron_row.get("next_at", 0)) == 12,
		"Group 4: Core Sync progress exposed in sector_notes (%s)" % str(iron_row))
	var frows: Array = View.fleet_rows(c)
	check(frows[0].get("has_wings") == true and int(frows[0].get("wing_xp", 0)) == 5 and int(frows[0].get("wing_next", 0)) == 8 and (frows[0].get("wing_perks", []) as Array).size() == 1,
		"Group 4: Wing honors and kill progress exposed in fleet_rows")

	# 2. Shipyard buyable hulls show weapons, ability, and refit slots BEFORE purchase + 1-click buy & fit
	var stop := {"id": "y_4049", "type": "shipyard", "col": 1, "stock": {"hulls": ["harrow"], "cap": [], "mods": ["prow"], "sold": []}}
	c.shipyardScreen(stop)
	var ui := CampaignUI.new()
	root.add_child(ui)
	ui.C = c
	ui.use_3d_map = false
	ui.set_process(false)
	ui.teaching = CampaignTips.new()
	ui.teaching.disabled = true
	ui.add_child(ui.teaching)
	ui.map3d.intel = MapIntel.new(c)
	ui.render()
	await process_frame
	await process_frame
	var yard: Yard = null
	for ch in ui.page_box.get_children():
		if ch is Yard: yard = ch; break
	check(yard != null, "Group 4: Shipyard built cleanly")
	if yard != null:
		yard._tab_buttons["broker"].pressed.emit()
		await process_frame
		var vis_txt := PackedStringArray()
		for l in yard._broker_box.find_children("*", "Label", true, false):
			if (l as Label).is_visible_in_tree(): vis_txt.append((l as Label).text)
		var joined := "\n".join(vis_txt)
		check(joined.contains("Weapons:") and joined.contains("Ability:") and joined.contains("refit slot"),
			"Group 4: Buyable hull shows weapons, ability, and refit slot count before opening Offer details")

		# Direct 1-click buy & fit refit onto a compatible ship
		var target_ship: Dictionary = c.RUN["fleet"][0]
		var mods_before: int = target_ship["mods"].size()
		var inv_before: int = c.RUN["inventory"].size()
		c.act("buyFitMod", "0:" + str(target_ship["uid"]))
		check(target_ship["mods"].size() == mods_before + 1 and target_ship["mods"].has("prow") and c.RUN["inventory"].size() == inv_before and c.modal_d == null,
			"Group 4: 1-click buyFitMod buys and fits refit directly onto ship without modal or hold detour")

		# Verify Fleet Manifest row hover card has full ship ability + wing honors and NO ellipsis truncation
		c.fleetScreen("map")
		ui.render()
		await process_frame
		var fm = ui.fleet_manifest
		var long_tip := ""
		for r in fm.rows:
			r["button"].mouse_entered.emit()
			var tip: String = str(fm.row_hover._label.text)
			if tip.contains(":"): long_tip = tip; break
		check(long_tip != "" and long_tip.contains("Wing honors:") and not long_tip.contains("...") and not long_tip.contains("\u2026"),
			"Group 4: Fleet Manifest hover card shows full ship ability and wing honors without ellipsis truncation")
	ui.queue_free()
	await process_frame


func _run() -> void:
	_test_bug1_reserve_command()
	_test_bug2_rapid_regrowth_sections()
	_test_bug3_dreadnought_boarding_loop()
	_test_bug4_carrier_ring2_spawn()
	_test_bug5_chorus_eat_core_filter()
	_test_bug6_hold_station_round6_retreat()
	_test_group2_filters_leaks_and_medals()
	_test_option_a_player_name_guard()
	_test_group3_dead_state_and_chorus_roles()
	_test_group4_combat_clarity()
	await _test_group4_shipyard_and_tooltips()
	print("pkg1a_4049_check: %s (%d passed, %d failed)" % ["PASS" if fails == 0 else "FAIL", passed, fails])
	quit(0 if fails == 0 else 1)
