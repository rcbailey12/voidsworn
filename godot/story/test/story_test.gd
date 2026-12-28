# Story stream checks, headless (no window):
#   godot --headless --path godot --script res://story/test/story_test.gd [-- runs]
# 1. data: every admiral in the campaign tables has every moment; every title names all six factions; no em or en
#    dashes or empty lines in story text. Faction hull descriptions and retired terms stay current.
# 2. titles: hand-made run records earn the expected title.
# 3. career: battles and run ends update records and medals; the profile survives a save and load round trip.
# 4. battle voice: a real rules battle (scenario s1, both sides on the game's AI) played event by event through the voice.
# 5. the story layer attached to a real campaign (stub battles) for whole runs: no errors, every battle and run recorded,
#    and the campaign's own state never touched (the run and profile hash the same with and without the story attached).
# 6. issue 4857: the build kept with every finished run, the Threat seals per faction and admiral, and the 18 faction feats.
# Prints PASS or FAIL per check; exit code 0 only when all pass.
extends SceneTree

const Career = preload("res://story/career.gd")
const Voice = preload("res://story/battle_voice.gd")
const StoryScript = preload("res://story/story.gd")
const CampaignScript = preload("res://campaign/campaign.gd")
const API = preload("res://rules/battle_api.gd")
const SaveTest = preload("res://campaign/test/save_test.gd")
const FactionIds = preload("res://rules/faction_ids.gd")   # R590: voices.json keeps the old stems

var fails := 0
var MOMENTS := ["pick", "sector", "start", "boss", "hunter", "kill_flag", "lost", "flag_hurt", "command", "win", "loss"]


func ok(cond: bool, what: String) -> void:
	print(("PASS  " if cond else "FAIL  ") + what)
	if not cond:
		fails += 1


func _initialize() -> void:
	var runs := 6
	var a := OS.get_cmdline_user_args()
	if a.size() > 0:
		runs = int(a[0])
	t_data()
	t_sector_line()
	t_titles()
	t_career()
	t_allies()
	t_builds()
	t_old_profile()
	t_seals()
	t_level()
	t_feats()
	t_voice()
	t_campaign(runs)
	t_finale_new_run()
	t_arc()
	await t_ui()
	print("story_test: %s (%d failed)" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(0 if fails == 0 else 1)


func _read(p: String) -> String:
	var f := FileAccess.open(p, FileAccess.READ)
	return f.get_as_text() if f != null else ""


func _strings(x, out: Array) -> void:
	if x is String:
		out.append(x)
	elif x is Array:
		for y in x:
			_strings(y, out)
	elif x is Dictionary:
		for y in x.values():
			_strings(y, out)


# ---------------------------------------------------------------- 1. data

func t_data() -> void:
	for p in ["res://story/data/voices.json", "res://story/data/situations.json", "res://story/data/titles.json", "res://story/data/medals.json", "res://story/outlines.md"]:
		var t := _read(p)
		ok(t != "", "data: %s loads" % p)
		ok(not t.contains("\u2014") and not t.contains("\u2013"), "data: %s has no em or en dashes" % p)
	var V = JSON.parse_string(_read("res://story/data/voices.json"))
	var S = StoryScript.new()
	var other := StoryScript.new()
	ok(is_same(S.V, other.V) and S.V.admirals.is_read_only() and is_same(S.SIT, other.SIT)
		and S.SIT.by_enemy.sunward.meridian.is_read_only() and S.FACS.is_read_only(),
		"story: shared catalogs are read-only down to the nested voice pools")
	var original_name: String = S.admiral_name("vex")
	other.ADM.vex.n = "Test Admiral"
	other.ADM.erase("kassar")
	ok(other.admiral_name("vex") == "Test Admiral" and not other.ADM.has("kassar")
		and S.admiral_name("vex") == original_name and S.ADM.has("kassar"),
		"story: editing an admiral name and trimming the roster affect only that Story instance")
	other.career.P.history.append({"fac": "chorus"})
	other.career.threat_rows.clear()
	ok(S.career.P.history.is_empty() and not S.career.threat_rows.is_empty(), "story: profile and threat state are private")
	other.free()
	var missing: Array = []
	for id in S.ADM:
		var A: Dictionary = V["admirals"].get(id, {})
		for m in MOMENTS:
			var v = A.get(m)
			if v == null or (v is String and v.strip_edges() == "") or (v is Array and v.is_empty()):
				missing.append("%s.%s" % [id, m])
	ok(S.ADM.size() == 24, "data: 24 admirals in the campaign tables (got %d)" % S.ADM.size())
	ok(missing.is_empty(), "data: every admiral has every moment %s" % str(missing.slice(0, 8)))
	var facs: Array = S.FACS
	var fac_ok := true
	for f in facs:
		for k in ["boss_hail", "boss_down"]:
			fac_ok = fac_ok and str(V["factions"].get(FactionIds.stem(f), {}).get(k, "")) != ""
	ok(fac_ok, "data: every faction has flagship lines")
	# issue 1990: three or four hails per sector flagship, each naming that ship as the tables name it
	var TT: Dictionary = JSON.parse_string(_read("res://rules/data/tables.json"))["tables"]
	var hail_bad: Array = []
	for f in facs:
		var fd: Dictionary = V["factions"].get(FactionIds.stem(f), {})
		var ship := str(fd.get("boss_ship", ""))
		var hull := str(TT["HULLS"].get(str(TT["FACTIONS"][f].get("boss", "")), {}).get("n", ""))
		var pool: Array = fd.get("boss_hail_pool", [])
		if ship == "" or not hull.contains(ship) or pool.size() < 3 or pool.size() > 4:
			hail_bad.append("%s: %s / %s, %d hails" % [f, ship, hull, pool.size()])
		for line in pool:
			if not str(line).contains(ship) or str(line).split(" ", false).size() > 22 or str(line).contains("\u2014") or str(line).contains("\u2013"):
				hail_bad.append("%s: %s" % [f, line])
	ok(hail_bad.is_empty(), "data: every sector flagship has three or four short hails naming it %s" % str(hail_bad.slice(0, 4)))
	var RL = JSON.parse_string(_read("res://story/data/rival_lines.json"))
	var rl_missing: Array = []
	var n_lines := 0
	for f in facs:
		var F: Dictionary = RL.get(f, {})
		for k in ["hail", "again", "final", "beaten", "death", "gloat", "kill", "signature", "scar"]:
			if not (F.get(k) is Array) or F[k].size() < 2:
				rl_missing.append("%s.%s" % [f, k])
			else:
				n_lines += F[k].size()
		for k in ["lance", "torp", "sq", "ram", "battery", "evasive"]:
			if str(F.get("memory", {}).get(k, "")) == "":
				rl_missing.append("%s.memory.%s" % [f, k])
			n_lines += 1
		var vsf: Dictionary = F.get("vs_faction", {})
		for pf in facs:
			if str(vsf.get(pf, "")) == "":
				rl_missing.append("%s.vs_faction.%s" % [f, pf])
			n_lines += 1
		var pp: Dictionary = F.get("personality", {})
		var dd: Dictionary = F.get("deed", {})
		if pp.size() != 4 or dd.size() != 4 or pp.keys() != dd.keys():
			rl_missing.append("%s: personas %s, deeds %s" % [f, str(pp.keys()), str(dd.keys())])
		for p in pp:
			if not RL["personalities"].has(p):
				rl_missing.append("%s.%s not a stream B persona" % [f, p])
			for k in ["hail", "beaten"]:
				if str(pp[p].get(k, "")) == "":
					rl_missing.append("%s.%s.%s" % [f, p, k])
				n_lines += 1
	ok(rl_missing.is_empty(), "data: Hunter pools complete for all six factions (%d lines) %s" % [n_lines, str(rl_missing.slice(0, 6))])
	ok(not _read("res://story/data/rival_lines.json").contains("\u2014"), "data: rival_lines.json has no em dashes")
	var SIT = JSON.parse_string(_read("res://story/data/situations.json"))
	var sit_ok: bool = SIT is Dictionary
	var sit_strs: Array = []
	for cat in ["by_enemy", "by_objective", "outcome", "events", "by_cond"]:
		var cd: Dictionary = SIT.get(cat, {}) if SIT is Dictionary else {}
		for f in facs:
			sit_ok = sit_ok and cd.has(f) and cd[f] is Dictionary and not cd[f].is_empty()
		_strings(cd, sit_strs)
	var sit_longest := 0
	for s in sit_strs:
		sit_longest = maxi(sit_longest, s.split(" ", false).size())
	ok(sit_ok and sit_longest <= 22, "data: situations.json covers all six factions and stays short (longest %d words)" % sit_longest)
	var T = JSON.parse_string(_read("res://story/data/titles.json"))
	var n_ok := true
	for t in T["titles"] + [T["fallback"]]:
		for f in facs:
			n_ok = n_ok and str(t["n"].get(f, "")) != ""
	ok(n_ok and T["titles"].size() >= 8 and T["titles"].size() <= 12, "data: %d titles (8 to 12), each named for all six factions" % T["titles"].size())
	var strs: Array = []
	_strings(V["admirals"], strs)
	var longest := 0
	for s in strs:
		longest = maxi(longest, s.split(" ", false).size())
	ok(longest <= 22, "data: admiral lines are short (longest %d words)" % longest)
	t_lore_text(SIT, RL, facs)
	S.free()


func t_lore_text(situations: Dictionary, rivals: Dictionary, factions: Array) -> void:
	var eclipse_hulls: Array = situations["events"]["hullbreakers"]["enemy_risen"] + situations["events"]["chorus"]["enemy_risen"]
	for fac in factions:
		eclipse_hulls.append_array(situations["by_enemy"][fac]["eclipse"])
		eclipse_hulls.append(rivals[fac]["vs_faction"]["eclipse"])
	var silver := RegEx.create_from_string("(?i)\\bsilver\\b")
	var miscolored := eclipse_hulls.filter(func(line): return silver.search(line) != null)
	ok(miscolored.is_empty(), "lore: Eclipse hull descriptions avoid silver %s" % str(miscolored))

	var retired := RegEx.create_from_string("\\b(?i:lifeboats?|prayers?|burning glass protocol|lock covenant)\\b|\\bHouse\\b")
	var files := ["res://story/data/arcs.json", "res://story/data/medals.json", "res://story/data/rival_lines.json",
		"res://story/data/situations.json", "res://story/data/titles.json", "res://story/data/voices.json",
		"res://campaign/data/campaign_tables.json", "res://rules/data/tables.json"]
	for path in files:
		var raw := _read(path)
		var match_term := retired.search(raw)
		ok(not raw.is_empty() and match_term == null,
			"lore: %s has no retired terms%s" % [path.get_file(), " (%s)" % match_term.get_string() if match_term else ""])
	var rtables: Dictionary = JSON.parse_string(_read("res://rules/data/tables.json"))["tables"]
	var ctables: Dictionary = JSON.parse_string(_read("res://campaign/data/campaign_tables.json"))["tables"]
	ok(not ctables.has("FACTIONS") and not ctables.has("HUNTER_FAC"),
		"lore: campaign_tables.json keeps no duplicate FACTIONS or HUNTER_FAC")
	var hulls: String = rtables["FACTIONS"]["glasswrights"]["blurb"].to_lower()
	ok(hulls.contains("pearl") and hulls.contains("glass") and not hulls.contains("faceted crystal"),
		"lore: tables.json describes Glasswright hulls as pearl and glass")
	var names: Dictionary = rtables["HUNTER_FAC"]["meridian"]
	var retired_name: bool = (names["pre"] + names["post"] + names["fem"]).has("Maren")
	ok(not retired_name, "lore: tables.json leaves Maren out of the Directorate Hunter pool")
	for part in ["pre", "post"]:
		var pool: Array = rtables["HUNTER_FAC"]["chorus"][part]
		ok(pool.size() == 10 and pool.all(func(word): return pool.count(word) == 1),
			"lore: tables.json has ten unique Chorus hunter names in %s" % part)


func t_sector_line() -> void:
	# Issue 4388 (note_006): sector_line() returns one concise voice beat (by_enemy alone, never by_enemy + by_cond);
	# by_cond is used only as fallback when by_enemy is missing.
	var S = StoryScript.new()
	var run := {"fac": "sunward", "admiral": "vex", "sector": 1, "flags": {}, "map": {"fac": "meridian", "cond": "ion"}}
	var enemy_beat := str(S.SIT["by_enemy"]["sunward"]["meridian"][0])
	var cond_beat := str(S.SIT["by_cond"]["sunward"]["ion"])
	var got: String = S.sector_line(run)
	ok(got.contains(enemy_beat) and not got.contains(cond_beat),
		"sector_line: returns single concise by_enemy beat without concatenating by_cond (%s)" % got)
	var fallback_run := {"fac": "sunward", "admiral": "vex", "sector": 1, "flags": {}, "map": {"fac": "unknown_fac", "cond": "ion"}}
	var fb: String = S.sector_line(fallback_run)
	ok(fb.contains(cond_beat), "sector_line: falls back to by_cond when by_enemy is missing (%s)" % fb)
	S.free()


# ---------------------------------------------------------------- 2. titles

func _L(over: Dictionary) -> Dictionary:
	var L := {"battles": 6, "kills": 12, "lost": 3, "unscarred": 2, "captures": 0, "kind": {"battery": 30, "lance": 10, "torp": 5, "sq": 5}, "fire": {"Prow": 25, "Port flank": 10, "Starboard flank": 10},
		"aim": 0, "ram": 0, "ord": {}, "ab": {}, "cmd": 2}
	for k in over:
		L[k] = over[k]
	return L


func t_titles() -> void:
	var c = Career.new()
	var cases := [
		[_L({}), "gunline"],
		[_L({"ram": 4, "kind": {}}), "brawler"],
		[_L({"kind": {"lance": 30, "gauss": 5, "battery": 20}}), "lancer"],
		[_L({"kind": {"torp": 20, "battery": 30, "lance": 10}}), "torpedoer"],
		[_L({"kind": {"sq": 40, "battery": 30, "lance": 20}}), "carrier"],
		[_L({"kind": {"battery": 20, "lance": 10, "torp": 6, "sq": 6, "flak": 8}, "fire": {"Prow": 5, "Port flank": 20, "Starboard flank": 20}}), "broadside"],
		[_L({"kind": {"battery": 20, "lance": 10, "torp": 6, "sq": 6, "flak": 8}, "fire": {"Prow": 5, "Port broadside": 20, "Starboard flank": 20}}), "broadside"],
		[_L({"kind": {"battery": 20, "lance": 10, "torp": 6, "sq": 6, "flak": 8}, "aim": 12}), "marksman"],
		[_L({"kind": {"battery": 20, "lance": 10, "torp": 6, "sq": 6, "flak": 8}, "ord": {"brace": 9}}), "anvil"],
		[_L({"kind": {"battery": 20, "lance": 10, "torp": 6, "sq": 6, "flak": 8}, "unscarred": 7, "battles": 7}), "unscarred"],
		[_L({"kind": {"battery": 20, "lance": 10, "torp": 6, "sq": 6, "flak": 8}, "kills": 30}), "butcher"],
		[_L({"kind": {"battery": 20, "lance": 10, "torp": 6, "sq": 6, "flak": 8}, "ab": {"evasive": 10, "reload": 8}}), "tactician"],
		[_L({"kind": {"battery": 20, "lance": 10, "torp": 6, "sq": 6, "flak": 8}}), "steadfast"],
		[_L({"battles": 2, "ram": 9}), "steadfast"],
	]
	var bad: Array = []
	for cs in cases:
		var t: Dictionary = c.title_for(cs[0], "hullbreakers")
		if str(t["id"]) != str(cs[1]):
			bad.append("%s got %s" % [cs[1], t["id"]])
	ok(bad.is_empty(), "titles: %d hand-made runs earn the expected title %s" % [cases.size(), str(bad)])
	ok(c.title_for(_L({"kind": {"sq": 40, "battery": 30}}), "hullbreakers")["name"] == "the Pack-Boss", "titles: faction wording (Hullbreaker carriers are the Pack-Boss)")


# ---------------------------------------------------------------- 3. career

func _B(kind: String, win: bool, player_dead: int, enemy_dead: int, usage: Dictionary, rounds := 6) -> Dictionary:
	var units: Array = []
	for i in 4:
		units.append({"id": "p%d" % i, "side": "player", "dead": i < player_dead, "flagship": i == 3})
	for i in 5:
		units.append({"id": "e%d" % i, "side": "enemy", "dead": i < enemy_dead, "boss": kind == "boss" and i == 0})
	units.append({"id": "w1", "side": "enemy", "dead": true, "isSq": true})
	return {"cfg": {"kind": kind}, "units": units, "usage": usage, "round": rounds, "over": "win" if win else "loss", "finished": true}


func t_allies() -> void:
	var c = Career.new()
	c.persist = false
	var run := {"t0": 3730, "admiral": "vex", "fac": "sunward", "sector": 1}
	var battle := {"units": [
		{"side": "player", "name": "Survivor"},
		{"side": "player", "name": "Garrison", "reinf": true},
		{"side": "player", "name": "Lost ally", "reinf": true, "dead": true}]}
	var summary = c.record_battle(run, battle, "win")
	ok(summary.alive == 1 and c.P.medals.has("last_stand"), "allied survivors do not block Last Stand")
	run.sector = 2
	c.note_sector(run)
	ok(summary.lost == 0 and c.P.totals.lost == 0 and c.P.admirals.vex.lost == 0 and c.P.medals.has("unbroken")
		and c.P.live.get("first_lost", "") == "", "Garrison losses leave fleet records, Chronicle and Unbroken intact")


func t_career() -> void:
	var dir := OS.get_temp_dir().path_join("story_test_career_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	if DirAccess.make_dir_absolute(dir) != OK:
		ok(false, "career: create an isolated profile folder")
		return
	var c = Career.new()
	c.save_path = dir.path_join("career.json")
	c.persist = true
	var run := {"t0": 1000, "admiral": "grax", "fac": "hullbreakers", "sector": 1, "heat": ["x"], "flagUid": "u1", "fleet": [{"uid": "u1", "name": "Rust Bucket"}]}
	var us := {"kind": {"battery": 10, "torp": 2}, "fire": {"Prow": 12}, "ram": 2, "ord": {"brace": 1}, "ab": {"surge": 1}, "aim": 0, "cmd": 1}
	c.record_battle(run, _B("battle", true, 0, 5, us, 3), "win")
	c.record_battle(run, _B("elite", true, 3, 5, us), "win")
	ok(c.P["medals"].has("first_blood") and c.P["medals"].has("lightning") and c.P["medals"].has("last_stand"), "career: first blood, lightning and last stand medals")
	run["sector"] = 2
	c.record_battle(run, _B("boss", true, 0, 5, us), "win")
	ok(not c.P["medals"].has("unbroken"), "career: no Unbroken for a sector with a loss")
	ok(c.P["medals"].has("flag_breaker") and int(c.P["totals"]["flag_kills"]) == 1, "career: flagship breaker")
	run["sector"] = 3
	c.record_battle(run, _B("battle", true, 0, 2, us), "win")
	ok(c.P["medals"].has("unbroken"), "career: Unbroken for sector II cleared without a loss")
	var row: Dictionary = c.record_run_end(run, true, "First Claw Dorrin Nine-Weld")
	ok(int(row.get("mins", -1)) == 0, "career: legacy >6h wall-clock t0 records 0 mins instead of inflated wall time")
	var c_act = Career.new()
	c_act.persist = false
	var active_run := {"t0": 1001, "admiral": "grax", "fac": "hullbreakers", "sector": 1}
	var active_row: Dictionary = c_act.record_run_end(active_run, false, "First Claw Dorrin Nine-Weld", false, 18.0)
	ok(int(active_row.get("mins", -1)) == 18, "career: record_run_end stores active_mins when provided (got %s)" % str(active_row.get("mins")))
	var zero_run := {"t0": Time.get_unix_time_from_system() * 1000.0 - 1800000.0, "admiral": "grax", "fac": "hullbreakers", "sector": 1}
	var zero_row: Dictionary = c_act.record_run_end(zero_run, false, "First Claw Dorrin Nine-Weld", false, 0.0)
	ok(int(zero_row.get("mins", -1)) == 0, "career: tracked 0m active_mins stays 0 without forcing 1m or t0 fallback (got %s)" % str(zero_row.get("mins")))
	var recent_unknown := {"t0": Time.get_unix_time_from_system() * 1000.0 - 600000.0, "admiral": "grax", "fac": "hullbreakers", "sector": 1}
	var unk_row: Dictionary = c_act.record_run_end(recent_unknown, false, "First Claw Dorrin Nine-Weld", false, -1)
	ok(int(unk_row.get("mins", -1)) == 0, "career: explicit unknown active_mins (-1) stores 0 without t0 fallback (got %s)" % str(unk_row.get("mins")))
	ok(str(row.get("title", "")) == "brawler" and str(row.get("title_name", "")) == "the Hull-Ripper", "career: run title (got %s %s)" % [row.get("title"), row.get("title_name")])
	ok(c.P["medals"].has("victor") and c.P["medals"].has("heat_victor"), "career: victor and threat medals")
	ok(int(c.P["admirals"]["grax"]["runs"]) == 1 and int(c.P["admirals"]["grax"]["wins"]) == 1 and c.P["admirals"]["grax"]["flagships"] == ["Rust Bucket"], "career: admiral record")
	ok(int(c.P["totals"]["kills"]) == 17 and int(c.P["totals"]["lost"]) == 3 and int(c.P["totals"]["battles"]) == 4, "career: totals (kills %s, lost %s)" % [c.P["totals"]["kills"], c.P["totals"]["lost"]])
	c.record_run_end(run, true)
	ok(int(c.P["totals"]["runs"]) == 1, "career: a run end is recorded once")
	var c2 = Career.new()
	c2.save_path = c.save_path
	c2.load_profile()
	ok(JSON.stringify(JSON.parse_string(JSON.stringify(c2.P))) == JSON.stringify(JSON.parse_string(JSON.stringify(c.P))), "career: save and load round trip")
	c.take_new_medals()
	c2.persist = false
	var story = StoryScript.new()
	story.career = c2
	var earned := " ".join(story.distinctions(run))
	ok(earned.contains("First Blood. Win a battle.") and earned.contains("the Hull-Ripper") and earned.count("First Blood") == 1,
		"career: first awards survive reload after the signal queue drains")
	var later := run.duplicate(true)
	later.t0 = 2000
	c2.record_battle(later, _B("battle", true, 0, 5, us, 3), "win")
	ok(not " ".join(story.distinctions(later)).contains("First Blood") and story.distinctions(run).is_empty(),
		"career: a repeat medal and a prior run's title stay off the next ledger")
	story.free()
	var f := FileAccess.open(c.save_path, FileAccess.WRITE)
	f.store_string("{broken")
	f = null
	var c3 = Career.new()
	c3.save_path = c.save_path
	c3.load_profile()
	ok(int(c3.P["totals"]["battles"]) == 4, "career: a damaged file falls back to the backup (one save behind)")
	# A syntactically valid bad row must not displace the last readable profile on the next save.
	var backup := FileAccess.get_file_as_string(c.save_path + ".bak")
	for broken in [null, [], {}, {"fac": "chorus", "kills": []}, {"fac": "chorus", "victory": 1},
			{"fac": "chorus", "t": -1}, {"fac": "chorus", "admiral_name": {}}]:
		f = FileAccess.open(c.save_path, FileAccess.WRITE)
		f.store_string(JSON.stringify({"v": 1, "history": [broken]}))
		f.close()
		c3.load_profile()
		ok(int(c3.P.totals.battles) == 4, "career: backup recovered for bad history row " + str(broken))
		c3.persist = true
		c3.save_profile()
		ok(FileAccess.get_file_as_string(c.save_path + ".bak") == backup, "career: bad row never rotates into backup")
		c3.persist = false
	# arc rewards (cosmetic side)
	c3.record_arc_end("chorus", "matriarch", "Rear admiral Petra Lindqvist", {"1": "ate"}, false)
	ok(not c3.P["medals"].has("arc_chorus") and c3.flagship_paint("chorus").is_empty(), "arcs: a lost arc pays nothing but is in the Chronicle")
	c3.record_arc_end("glasswrights", "aelith", "Apex Krag Tooth", {"1": "song", "2": "lament", "3": "archive"}, true)
	ok(c3.P["medals"].has("arc_ithar") and c3.arc_title("glasswrights") == "Keeper of the Last Lens", "arcs: arc medal and title")
	ok(str(c3.flagship_paint("glasswrights").get("id", "")) == "mourning_pearl" and c3.arc_unlocks() == ["i_carrier_a"], "arcs: paint switched on and unlock reported")
	c3.set_paint("glasswrights", false)
	ok(c3.flagship_paint("glasswrights").is_empty() and c3.P["chronicle"].size() == 2, "arcs: paint switched off; two Chronicle rows")
	ok(c3.all_medals().size() == 35, "arcs: 11 medals, 18 faction feats and 6 arc medals")
	t_recovery(dir)
	for file in DirAccess.get_files_at(dir):
		ok(not file.ends_with(".tmp"), "career: no temporary file left at " + file)
		DirAccess.remove_absolute(dir.path_join(file))
	ok(DirAccess.remove_absolute(dir) == OK, "career: removed isolated fixtures")


func _put(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		ok(false, "career: write fixture " + path)
		return
	file.store_string(text)
	file.close()


func t_recovery(dir: String) -> void:
	var c := Career.new()
	c.persist = true
	var rows := [{"fac": "sunward", "flagship": "First"}, {"fac": "chorus", "flagship": "Last"}]
	var backup := JSON.stringify({"v": 3, "totals": {"runs": 8}, "history": [rows[0]]})
	var damaged := JSON.stringify({"v": 3, "totals": {"runs": 8}, "history": [rows[0], null], "medals": {"lightning": {"count": 1}}})
	# Moving the bad row through every position must leave all other rows in their original order.
	for i in range(rows.size() + 1):
		var mixed := rows.duplicate()
		mixed.insert(i, {"fac": "chorus", "kills": null})
		var primary := JSON.stringify({"v": 3, "history": mixed, "totals": {"runs": 9}, "medals": {"victor": {"count": 2}}})
		var path := dir.path_join("rows%d.json" % i)
		c.save_path = path
		var aside := path.get_basename() + ".corrupt.json"
		_put(aside, backup)
		_put(path, primary)
		_put(path + ".bak", backup)
		c.load_profile()
		ok(c.P.history == [rows[0]] and c.P.totals.runs == 8, "career: strict backup beats a salvageable primary")
		ok(_read(aside) == backup and _read(path.get_basename() + ".corrupt.1.json") == primary,
			"career: keep the original without clobbering an earlier recovery copy")
		_put(path + ".bak", damaged)
		c.load_profile()
		ok(c.P.history == rows and c.P.totals.runs == 9 and c.P.medals.victor.count == 2 and not c.P.medals.has("lightning"),
			"career: two bad snapshots keep primary progress and ordered rows at offset %d" % i)
		ok(_read(path) == primary and _read(path + ".bak.corrupt.json") == damaged
			and not FileAccess.file_exists(path.get_basename() + ".corrupt.2.json"), "career: preserve both sources once")
		var recovered := JSON.stringify(c.P)
		c.save_profile()
		c.load_profile()
		ok(JSON.stringify(c.P) == recovered and _read(path + ".bak") == damaged and not Career._read_profile(_read(path)).is_empty(),
			"career: repaired primary reloads strictly without rotating the rejected file")
		_put(path, '{"v":999,"history":[null,{"fac":"chorus"}]}')
		c.load_profile()
		ok(c.P.history == [rows[0]] and c.P.totals.runs == 8, "career: only supported snapshots supply salvage")
	c.save_path = dir.path_join("future.json")
	var future := '{"v":999,"unrecognized":{"progress":42},"history":[{"fac":"chorus"}]}'
	_put(c.save_path, future)
	_put(c.save_path + ".bak", backup)
	c.load_profile()
	c.save_profile()
	ok(c.P.totals.runs == 8 and _read(dir.path_join("future.corrupt.json")) == future and _read(c.save_path + ".bak") == backup,
		"career: a newer version stays intact beside the restored supported backup")
	c.save_path = dir.path_join("legacy.json")
	var legacy := JSON.stringify({"v": 2, "history": [null, {"fac": FactionIds.stem("hullbreakers")}], "totals": {"battles": 4},
		"admirals": {"grax": {"titles": null, "flagships": null, "best": null, "runs": 2}},
		"live": {"key": "9:grax", "kind": null, "kills": null, "new_medals": null}})
	_put(c.save_path, legacy)
	c.load_profile()
	ok(c.P.history == [{"fac": "hullbreakers"}] and _read(dir.path_join("legacy.pre_wave3.json")) == legacy,
		"career: a lone damaged save migrates after salvage and keeps its original bytes")
	var run := {"fac": "hullbreakers", "admiral": "grax", "t0": 9, "sector": 1}
	c.record_battle(run, _fight(), "win")
	c.record_run_end(run, true)
	c.load_profile()
	ok(c.P.admirals.grax.runs == 3 and c.P.totals.battles == 5 and c.P.history.size() == 2,
		"career: a recovered admiral and live run accept new results after nested nulls")
	c.save_path = dir.path_join("no_rows.json")
	_put(c.save_path, '{"v":3,"history":[null,{}],"totals":{"runs":11}}')
	c.load_profile()
	ok(c.P.totals.runs == 11 and c.P.history.is_empty(), "career: all rows lost still keeps lifetime figures")
	var blocked := dir.path_join("blocked.corrupt.json")
	c.save_path = dir.path_join("blocked.json")
	_put(c.save_path, "{bad")
	ok(DirAccess.make_dir_absolute(blocked) == OK, "career: block preservation")
	c.load_profile()
	c.save_profile()
	ok(_read(c.save_path) == "{bad" and DirAccess.dir_exists_absolute(blocked), "career: failed preservation blocks a blank save")
	DirAccess.remove_absolute(blocked)
	c.save_profile()
	ok(_read(blocked) == "{bad" and not Career._read_profile(_read(c.save_path)).is_empty(), "career: retry preservation before saving")
	var bak := c.save_path + ".bak"
	var before := _read(c.save_path)
	ok(DirAccess.make_dir_absolute(bak) == OK, "career: block backup replacement")
	c.P.totals.runs = 5
	c.save_profile()
	ok(_read(c.save_path) == before and not FileAccess.file_exists(bak + ".tmp") and not FileAccess.file_exists(c.save_path + ".tmp"),
		"career: failed backup replacement cleans both staged files and leaves the primary alone")
	DirAccess.remove_absolute(bak)
	c.save_path = dir.path_join("directory.json")
	ok(DirAccess.make_dir_absolute(c.save_path) == OK, "career: block primary replacement")
	c.save_profile()
	ok(DirAccess.dir_exists_absolute(c.save_path) and not FileAccess.file_exists(c.save_path + ".tmp"),
		"career: failed primary replacement leaves no temp and keeps the blocking directory")
	DirAccess.remove_absolute(c.save_path)
	for bad in [null, [], "1", -1, INF, NAN]:
		var facts := Career.battle_facts(_fight({"combat_events": [{"target_ship_id": "p0", "hull_applied": bad}]}))
		ok(facts.untouched == 0, "career: unknown or invalid hull loss cannot earn an untouched medal")


# ---------------------------------------------------------------- 6. builds, Threat seals and faction feats (issue 4857)

func _career() -> RefCounted:
	var c = Career.new()
	c.persist = false
	return c


func _ship(uid: String, over := {}) -> Dictionary:
	var s := {"uid": uid, "tpl": "warden", "name": "Ship " + uid, "mk": 1, "hp": 30, "mods": [], "cap": {"full_name": "Captain " + uid, "rank": 0, "perks": []}}
	s.merge(over, true)
	return s


# A won battle with the fields a real one has. mine and foes are merged over each unit in turn.
func _fight(over := {}, mine := [{}, {}], foes := [{}]) -> Dictionary:
	var units := []
	for i in mine.size(): units.append({"id": "p%d" % i, "side": "player", "name": "P%d" % i, "dead": false}.merged(mine[i], true))
	for i in foes.size(): units.append({"id": "e%d" % i, "side": "enemy", "name": "E%d" % i, "dead": true}.merged(foes[i], true))
	units.append({"id": "w0", "side": "player", "isSq": true, "parent": "p0"})
	return {"cfg": {"kind": "battle"}, "units": units, "usage": {}, "round": 5, "over": "win", "finished": true}.merged(over, true)


func _hit(source: String, target: String, weapon := "battery", kill := true, hull := 10.0) -> Dictionary:
	return {"attacker_ship_id": "p0" if source == "w0" else source, "source_unit_id": source, "target_ship_id": target, "weapon_id": weapon,
		"hull_applied": hull, "is_killing_blow": kill}


func _wipe(path: String) -> void:
	for p in [path, path + ".bak"]:
		if FileAccess.file_exists(p): DirAccess.remove_absolute(ProjectSettings.globalize_path(p))


func t_builds() -> void:
	var c = Career.new()
	c.save_path = "user://story_test_builds.json"
	c.persist = true
	_wipe(c.save_path)
	var lead := _ship("a", {"tpl": "cathedral", "name": "Cold Watch", "mk": 3, "mods": ["prow", "hangar"], "cap": {"full_name": "Osric Rennick", "rank": 4, "perks": ["hunter"]}})
	var lost := _ship("b")
	var run := {"t0": 4857, "admiral": "vex", "fac": "sunward", "sector": 3, "flagUid": "a", "aspect": "storm", "relics": ["compass"], "heat": ["h_flag", "h_hunted"],
		"boons": [{"id": "s_arc", "r": 2}, {"id": "i_brace", "r": 0}], "fleet": [lead, lost]}
	c.note_level(run, "veteran")
	c.record_battle(run, _fight({"boonStats": {"s_arc": 3, "i_brace": 4, "gone": 90}}, [{"ship": lead}, {"ship": lost}, {"ship": _ship("early"), "dead": true}]), "win")
	c.load_profile()   # a quit and a Continue between the two battles
	run["fleet"] = [lead]   # the campaign strikes a lost ship before the story layer hears of the battle
	c.note_level(run, "veteran")
	c.record_battle(run, _fight({"boonStats": {"s_arc": 2.0}}, [{"ship": lead}, {"ship": lost, "dead": true}, {"dead": true, "reinf": true, "ship": _ship("ally")}]), "win")
	c.record_run_end(run, true, "", false, 30.0, true)
	var want := {"v": 1, "aspect": "storm", "boons": [{"id": "s_arc", "tier": 2}, {"id": "i_brace", "tier": 0}], "relics": ["compass"],
		"heat": {"score": 3, "mods": ["h_flag", "h_hunted"]}, "difficulty": "veteran", "playtest_all": true,
		"fleet": [{"hull": "cathedral", "name": "Cold Watch", "mk": 3, "refits": ["prow", "hangar"], "captain": "Osric Rennick", "rank": 4, "perks": ["hunter"], "survived": true},
			{"hull": "warden", "name": "Ship early", "mk": 1, "refits": [], "captain": "Captain early", "rank": 0, "perks": [], "survived": false},
			{"hull": "warden", "name": "Ship b", "mk": 1, "refits": [], "captain": "Captain b", "rank": 0, "perks": [], "survived": false}],
		"top_boon": {"id": "s_arc", "count": 5}}
	var kept: Dictionary = c.P["history"][0]["build"]
	ok(kept == want, "builds: a won run keeps its whole build %s" % str(kept))
	lead["mods"].append("late"); run["relics"].append("late"); run["heat"].append("h_cmd")
	ok(kept == want, "builds: later changes to the run never reach the kept build")
	var c2 = Career.new()
	c2.save_path = c.save_path
	c2.load_profile()
	var back: Dictionary = Career.build_of(c2.P["history"][0])
	ok(back == want, "builds: the build survives a save and a load, whole numbers and all")
	back["relics"].append("x"); back["fleet"][0]["name"] = "x"
	ok(Career.build_of(c2.P["history"][0]) == want, "builds: a screen that changes its copy never changes the history")
	var before := JSON.stringify([c2.P["history"], c2.P["seals"], c2.P["medals"]])
	c2.record_run_end(run, true, "", false, 30.0, true)
	ok(JSON.stringify([c2.P["history"], c2.P["seals"], c2.P["medals"]]) == before, "builds: the same run end after a reload records nothing twice")
	_wipe(c.save_path)
	# a defeat: the campaign has emptied the fleet, and the build still says who fought
	var d = _career()
	var fall := {"t0": 1, "admiral": "vex", "fac": "sunward", "sector": 2, "fleet": [], "boons": [{"id": "s_arc", "r": 0}]}
	d.record_battle(fall, _fight({}, [{"ship": lead, "dead": true}, {"ship": lost, "dead": true}, {"ship": _ship("c"), "dead": true, "fled": true}]), "loss")
	var fb: Dictionary = d.record_run_end(fall, false)["build"]
	ok(fb["fleet"].map(func(x): return [x["name"], x["survived"]]) == [["Cold Watch", false], ["Ship b", false]] and fb["top_boon"] == {} and fb["aspect"] == "" and fb["difficulty"] == "",
		"builds: a defeat shows the ships that fell and invents nothing else %s" % str(fb))
	# a crash can put the run back before a fight the career has already seen: that ship is flying, not lost
	var again := {"t0": 2, "admiral": "vex", "fac": "sunward", "sector": 1, "fleet": [lost]}
	for how in ["loss", "loss"]: d.record_battle(again, _fight({}, [{"ship": lost, "dead": true}, {"ship": _ship("c"), "dead": true}]), how)
	ok(d.record_run_end(again, false)["build"]["fleet"].map(func(x): return [x["name"], x["survived"]]) == [["Ship b", true], ["Ship c", false]], "builds: no ship is listed twice")
	# a Chorus fleet eats the core of its busiest protocol after the fight
	var feast := {"t0": 3, "admiral": "nyxa", "fac": "chorus", "sector": 2, "fleet": [_ship("z")], "boons": [{"id": "h_feast", "r": 1}, {"id": "s_arc", "r": 0}]}
	d.record_battle(feast, _fight({"boonStats": {"h_feast": 6, "s_arc": 2, "gone": 9}}), "win")
	feast["boons"] = [{"id": "s_arc", "r": 0}]
	d.record_battle(feast, _fight({"boonStats": {"s_arc": 3}}), "win")
	var eaten: Dictionary = d.record_run_end(feast, true)["build"]
	ok(eaten["top_boon"] == {"id": "h_feast", "count": 6} and eaten["boons"] == [{"id": "s_arc", "tier": 0}], "builds: an eaten core keeps its place as the busiest protocol, and leaves the list of those held")
	# the 40 run cap drops the row, never the seal or the feat
	var e = _career()
	var best := {"t0": 100, "admiral": "nekhet", "fac": "eclipse", "sector": 3, "heat": e_all_mods(), "fleet": [_ship("z")]}
	e.record_run_end(best, true)
	for i in 45: e.record_run_end({"t0": 200 + i, "admiral": "nekhet", "fac": "eclipse", "sector": 1}, false)
	ok(e.P["history"].size() == 40 and e.P["history"].all(func(r): return not r["victory"] and r["build"]["v"] == 1) and e.P["medals"].has("feat_eclipse_siphon")
		and e.best_threat("facs", "eclipse", "standard") == 9 and e.best_threat("admirals", "nekhet", "standard") == 9,
		"builds: the history cap drops an old win but keeps its Threat seal and its feat")


func e_all_mods() -> Array:
	return ["h_flag", "h_hunted", "h_elite", "h_undying", "h_coffers", "h_repair", "h_cmd"]


# A profile from before builds and seals, with a run still under way.
func t_old_profile() -> void:
	var c = Career.new()
	c.save_path = "user://story_test_old_profile.json"
	_wipe(c.save_path)
	var old := {"v": 3, "admirals": {"vex": {"runs": 2, "wins": 1, "best": 3, "battles": 9, "kills": 20, "lost": 1, "titles": {}, "last_title": "", "flagships": []}},
		"medals": {"victor": {"count": 1, "first": 5, "note": ""}}, "won_facs": ["sunward"], "totals": {"runs": 2, "wins": 1, "battles": 9, "kills": 20, "lost": 1, "flag_kills": 1},
		"history": [{"t": 5, "fac": "sunward", "admiral": "vex", "victory": true, "sector": 3, "battles": 9}, {"t": 6, "fac": "sunward", "admiral": "vex", "victory": false, "sector": 1, "build": "broken"}],
		"live": {"key": "77:vex", "fac": "sunward", "admiral": "vex", "sector": 1, "sector_lost": 0, "sector_battles": 1, "battles": 1, "kills": 1, "lost": 0, "unscarred": 1,
			"kind": {}, "fire": {}, "aim": 0, "ram": 0, "ord": {}, "ab": {}, "cmd": 0, "down": 7, "boons": []}, "chronicle": [], "arc_rewards": {}, "paint_on": {}}
	var f := FileAccess.open(c.save_path, FileAccess.WRITE)
	f.store_string(JSON.stringify(old))
	f.close()
	c.load_profile()
	ok(c.P["history"].size() == 2 and int(c.P["totals"]["runs"]) == 2 and not c.P["history"][0].has("build"), "old profile: loads whole, and an old row gains no build")
	var blank := {"v": 0, "aspect": "", "boons": [], "relics": [], "heat": {"score": 0, "mods": []}, "difficulty": "", "playtest_all": false, "fleet": [], "top_boon": {}}
	ok(c.P["history"].all(func(r): return Career.build_of(r) == blank), "old profile: a missing or damaged build reads as blank")
	ok(Career.build_of({"build": {"v": 1.0, "aspect": 7, "relics": ["compass"], "fleet": null}}) == blank.merged({"v": 1, "relics": ["compass"]}, true),
		"old profile: a half damaged build keeps its good parts")
	var bent: Dictionary = Career.build_of({"build": {"v": 1.0, "heat": {"score": 6.0}, "boons": [null, {"id": "s_arc", "tier": 0}], "fleet": ["x"]}})
	ok(bent == blank.merged({"v": 1, "heat": {"score": 6, "mods": []}, "boons": [{"id": "s_arc", "tier": 0}]}, true) and bent["heat"]["score"] is int, "old profile: damage inside a part of the build is mended too")
	bent["heat"]["mods"].append("x")
	ok(Career.build_of({}) == blank, "old profile: a blank build is a fresh copy each time")
	ok(c.best_threat("facs", "sunward", "standard") == -1 and c.P["medals"].size() == 1, "old profile: an old win gains no made-up seal or feat")
	var run := {"t0": 77, "admiral": "vex", "fac": "sunward", "sector": 3, "fleet": [_ship("a")], "boons": [{"id": "s_arc", "r": 0}]}
	c.note_level(run, "veteran")
	c.record_battle(run, _fight({"boonStats": {"s_arc": 2}}), "win")
	var row: Dictionary = c.record_run_end(run, true)
	ok(int(row["battles"]) == 2 and row["build"]["top_boon"] == {"id": "s_arc", "count": 2} and row["build"]["difficulty"] == "", "old profile: a run already under way finishes with only what was seen")
	ok(c.best_threat("facs", "sunward", "veteran") == -1 and c.best_threat("facs", "sunward", "standard") == 0, "old profile: that run cannot claim Veteran for battles nobody saw")
	for bad in [{}, {"facs": [], "admirals": null}, {"facs": {"sunward": "x"}}, {"facs": {"sunward": {"standard": "9"}}}]:
		var p: Dictionary = old.duplicate(true)
		p["seals"] = bad
		c.P = c._migrate(p)
		var none: bool = c.best_threat("facs", "sunward", "standard") == -1
		c.record_run_end({"t0": 78, "admiral": "vex", "fac": "sunward", "sector": 3}, true)
		ok(none and c.best_threat("facs", "sunward", "standard") == 0 and c.best_threat("admirals", "vex", "standard") == 0, "old profile: damaged seals read as none and mend on the next win %s" % str(bad))
	_wipe(c.save_path)


func t_seals() -> void:
	var steps := {-1: "none", 0: "bronze", 2: "bronze", 3: "silver", 5: "silver", 6: "gold", 8: "gold", 9: "crown", 12: "crown"}
	ok(steps.keys().all(func(n): return Career.threat_seal(n) == steps[n]), "seals: none, then Bronze at 0, Silver at 3, Gold at 6 and Crown at 9")
	var C = CampaignScript.new()
	C.load_tables()
	var c0 = _career()
	ok(C.HEAT.keys().all(func(id): return c0.threat_score([id]) == int(C.heatLevel([id])) and c0.threat_score([id]) > 0) and C.HEAT.size() == e_all_mods().size()
		and c0.threat_score(e_all_mods()) == 9 and C.heatLevel(e_all_mods()) == 9.0 and c0.threat_score(["gone"]) == 0, "seals: the Threat score is the campaign's own, 9 with every modifier on")
	var heats := [[[], 0, "bronze"], [["h_hunted", "h_flag"], 3, "silver"], [["h_hunted", "h_undying", "h_flag", "h_cmd"], 6, "gold"], [e_all_mods(), 9, "crown"], [["h_flag"], 9, "crown"]]
	var bad := []
	var t := [0]   # in a list, because a lambda copies a plain number and every run needs a start time of its own
	for fac in C.RUN_FACTIONS:
		var ids: Array = C.ADMIRALS.keys().filter(func(id): return C.ADMIRALS[id].get("fac", "sunward") == fac)
		for level in ["standard", "veteran"]:
			var other := "veteran" if level == "standard" else "standard"
			var c = _career()
			var end := func(admiral: String, heat: Array, won: bool, quit := false) -> void:
				t[0] += 1
				var run := {"t0": t[0], "admiral": admiral, "fac": fac, "sector": 3, "heat": heat, "fleet": []}
				c.note_level(run, level)
				c.record_battle(run, _fight(), "win")
				c.record_run_end(run, won, "", quit)
			end.call(ids[0], e_all_mods(), false)
			end.call(ids[0], e_all_mods(), false, true)
			for kind in [["facs", fac], ["admirals", ids[0]]]:
				if Career.threat_seal(c.best_threat(kind[0], kind[1], level)) != "none": bad.append([fac, level, "a defeat or a stand-down paid a seal"])
			for h in heats:
				end.call(ids[0], h[0], true)
				for kind in [["facs", fac], ["admirals", ids[0]]]:
					var n: int = c.best_threat(kind[0], kind[1], level)
					if n != h[1] or Career.threat_seal(n) != h[2]: bad.append([kind, level, h, n])
			end.call(ids[1], ["h_hunted", "h_flag"], true)
			if c.best_threat("admirals", ids[1], level) != 3 or c.best_threat("facs", fac, level) != 9: bad.append([fac, level, "a second admiral has a seal of their own"])
			if c.best_threat("facs", fac, other) != -1 or c.P["seals"]["facs"].keys() != [fac]: bad.append([fac, level, "another level or faction was paid"])
	ok(bad.is_empty() and t[0] == 96, "seals: every faction and admiral climbs 0, 3, 6, 9 on its own level, and only by winning %s" % str(bad.slice(0, 4)))


# A host as campaign_host.gd is one: the setting, the live rules, and the campaign's two battle hooks.
class LevelHost extends Node:
	var level := "veteran"
	var api_now = null
	var C = null
	var S = null
	func ai_level() -> String: return level
	func set_up(run: Dictionary, cfg: Dictionary) -> Dictionary:
		api_now = API.new()
		api_now.load_rules()
		api_now.set_ai_level(level)
		api_now.round_saves = true
		api_now.new_battle(run, cfg)
		return api_now.R.B
	func restore(sb: Dictionary) -> Dictionary:
		api_now = API.new()
		api_now.load_rules()
		api_now.round_saves = true
		var why: String = api_now.restore_round(Marshalls.base64_to_raw(sb["data"]), int(sb["size"]), str(sb["fp"]))
		return {"error": why} if why != "" else {"B": api_now.R.B, "run": api_now.R.RUN}


# One launch of the game. No text: a new run, straight into its first fight. Else the save's text, and Continue.
func _launch(level: String, text := "") -> LevelHost:
	var host := LevelHost.new()
	host.level = level
	host.C = CampaignScript.new()
	host.C.load_tables()
	host.C.fixed_clock = true
	host.C.battle_mode = "external"
	host.C.battle_setup = host.set_up
	host.C.battle_restore = host.restore
	host.S = StoryScript.new()
	host.S.career.save_path = "user://story_test_level.json"
	host.add_child(host.S)
	host.S.attach(host.C, true)
	if text != "":
		host.C.load_save_text(text)
		host.C.titleScreen()
		host.C.act("continueRun")
		return host
	host.C.rng.rnd_seed(1091)
	host.C.newRun("vex", "sunward")
	host.C.mapScreen()
	host.C.saveRun()
	host.C.act("enterNode", host.C.availableNodes().filter(func(id): return host.C.findNode(id)["type"] == "battle")[0])
	return host


# Through the campaign's own save and Continue. A fight started on Standard stays Standard when the setting moves to Veteran on
# the title: at the first Continue, at a second one (its round save already says Veteran), and when only the result was saved.
func t_level() -> void:
	var seen := {}
	for start in ["standard", "veteran"]:
		_wipe("user://story_test_level.json")
		var log := []
		var h := _launch(start)
		var text := ""
		for step in 3:
			var api = h.api_now
			log.append([api.R.AI_LEVEL, h.S.career.P["live"]["fight_ai"]])
			api.set_ai_level(h.level)   # battle.gd: the rest of the fight is played at the setting
			api.R.B["round"] = step + 1
			api._round_capture()
			if step == 2: api.R.B["over"] = "win"
			log.append(h.C.save_battle_round(api.take_round_snapshot()) and h.C.saved_battle.has("outcome") == (step == 2))
			text = h.C.save_text()
			h.free()
			h = _launch("veteran", text)
		log.append([h.S.career.P["live"]["difficulty"], int(h.S.career.P["live"]["battles"])])
		seen[start] = log
		h.free()
	ok(seen["standard"] == [["standard", "standard"], true, ["standard", "standard"], true, ["veteran", "standard"], true, ["standard", 1]], "level: a Standard fight stays Standard through two Continues and a saved result %s" % str(seen["standard"]))
	ok(seen["veteran"] == [["veteran", "veteran"], true, ["veteran", "veteran"], true, ["veteran", "veteran"], true, ["veteran", 1]], "level: the same steps on Veteran throughout stay Veteran %s" % str(seen["veteran"]))
	_wipe("user://story_test_level.json")
	var first := _launch("standard")
	first.C.save_battle_round(first.api_now.take_round_snapshot())
	var saved: String = first.C.save_text()
	first.free()
	_wipe("user://story_test_level.json")   # the career file is gone, so only the restored rules can tell
	first = _launch("veteran", saved)
	ok(first.api_now != null and first.S.career.P["live"]["fight_ai"] == "standard", "level: a Continue with no career record reads the restored battle, not the setting")
	first.free()
	_wipe("user://story_test_level.json")
	var card := _launch("veteran")
	card.level = "standard"
	card.C.finish_battle("win", card.api_now.R.B)
	ok(card.S.career.P["live"]["difficulty"] == "veteran" and int(card.S.career.P["live"]["battles"]) == 1, "level: a change on the result card does not count")
	card.free()
	_wipe("user://story_test_level.json")
	var c = _career()
	var run := {"t0": 9, "admiral": "vex", "fac": "sunward"}
	var bad := []
	# [round, seed, level at this set-up or Continue, what the career holds after it]
	for x in [[1, 5, "veteran", "veteran"], [3, 5, "standard", "standard"], [4, 5, "veteran", "standard"], [1, 6, "veteran", "veteran"], [1, 6, "", ""], [2, 7, "veteran", ""], [2, 8, "standard", "standard"]]:
		var B := _fight({"cfg": {"kind": "battle", "seed": x[1]}, "round": x[0]})
		c.note_fight(run, B, x[2])
		if c.fight_level(run, B) != x[3] or c.fight_level(run, _fight()) != "": bad.append(x)
	ok(bad.is_empty(), "level: Standard once is Standard for that fight, a new fight starts clean, and a fight met part way is unknown %s" % str(bad))
	var runs := []
	for level in ["veteran", "veteran", "", "veteran", "standard", "veteran"]:
		c.note_level(run, level)
		c.record_battle(run, _fight(), "win")
		runs.append(c.P["live"]["difficulty"])
	ok(runs == ["veteran", "veteran", "", "", "standard", "standard"], "level: one unknown battle ends a Veteran run, and one Standard battle settles it %s" % str(runs))


# Each feat: the least that earns it, then runs or battles that fall one short.
func t_feats() -> void:
	var boss := {"cfg": {"kind": "boss"}}
	var king := [{"boss": true}]
	var vault := {"cfg": {"kind": "elite", "fightGrade": "boss"}, "round": 3}   # Vault 3: a flagship hull in an elite fight
	var fire := func(p: int, s: int) -> Dictionary: return {"usage": {"fire": {"Port flank": p, "Starboard flank": s, "Prow": 40}}}
	var ab := func(id: String, n: int) -> Dictionary: return {"usage": {"ab": {id: n}}}
	var foes := func(n: int) -> Array: return range(n).map(func(_i): return {})
	var fleet := func(marks: Array) -> Dictionary: return {"fleet": marks.map(func(mk): return _ship("m", {"mk": mk}))}
	var linked := func(ids: Array) -> Dictionary: return {"boons": ids.map(func(id): return {"id": id, "r": 0})}
	var down := {"dead": true, "ship": _ship("x", {"mk": 3})}
	var B := {
		"feat_sunward_flank": [[_fight(fire.call(7, 5))], [_fight(fire.call(7, 4))]],
		"feat_sunward_names": [[_fight(boss, [{}, {}], king)], [_fight(boss, [{}, {"dead": true}], king), _fight(), _fight(vault, [{}, {}], king)]],
		"feat_meridian_ion": [[_fight({"usage": {"ion": 10}})], [_fight({"usage": {"ion": 9}})]],
		"feat_meridian_formation": [[_fight({}, [{}, {}], foes.call(6))], [_fight({}, [{}, {}], foes.call(5)), _fight({}, [{}, {"dead": true}], foes.call(6))]],
		"feat_hullbreakers_bow": [[_fight({"usage": {"ram": 3}})], [_fight({"usage": {"ram": 2}})]],
		"feat_hullbreakers_toll": [[_fight({"combat_events": [_hit("p0", "e0", "ram"), _hit("p1", "e1", "ram")]}, [{}, {}], foes.call(2)),
			_fight({"combat_events": [_hit("p0", "e0", "ram"), _hit("p0", "e1", "ram_overflow")]}, [{}, {}], foes.call(2)),
			_fight({"combat_events": [_hit("p0", "e0", "ram", false), _hit("p0", "e1", "ram_splash"), _hit("p0", "e2", "ram_splash")]}, [{}, {}], [{}, {"reinf": true}, {"reinf": true, "pursuit": true}])],
			[_fight({"combat_events": [_hit("p0", "e0", "ram"), _hit("p1", "e1", "ram", false), _hit("p1", "e1"), _hit("e1", "p0", "ram")]}, [{}, {}], foes.call(2)),
			_fight({"combat_events": [_hit("p0", "e0", "ram"), _hit("p1", "e1", "ram")]}, [{}, {"reinf": true}], foes.call(2)),
			_fight({"combat_events": [_hit("p0", "e0", "ram"), _hit("p0", "e1", "ram_recoil"), _hit("p0", "p1", "ram_splash")]}, [{}, {}], foes.call(2))]],
		"feat_hullbreakers_claim": [[_fight(boss.merged({"round": 3}), [{}, {}], king)], [_fight(boss.merged({"round": 4}), [{}, {}], king), _fight({"round": 3}), _fight(vault, [{}, {}], king)]],
		"feat_chorus_swarm": [[_fight({"combat_events": [_hit("w0", "e0"), _hit("w0", "e1"), _hit("w0", "e2")]}, [{}, {}], foes.call(3)),
			_fight({"combat_events": [_hit("w0", "e0"), _hit("w0", "e1"), _hit("w0", "e2")]}, [{}, {}], [{}, {}, {"reinf": true}])],
			[_fight({"combat_events": [_hit("w0", "e0"), _hit("w0", "e1"), _hit("p0", "e2")]}, [{}, {}], foes.call(3)),
			_fight({"combat_events": [_hit("w0", "e0"), _hit("w0", "e1"), _hit("w0", "e2")]}, [{}, {}], [{}, {}, {"isSq": true}])]],
		"feat_chorus_harvest": [[_fight({}, [{}, {}], foes.call(8))], [_fight({}, [{}, {}], foes.call(7)), _fight({}, [{}, {}], foes.call(7) + [{"isSq": true}, {"fled": true}])]],
		"feat_glasswrights_whole": [[_fight({"combat_events": [_hit("p0", "e0"), _hit("e0", "p0", "battery", false, 0.0), _hit("e0", "w0")]})],
			[_fight(), _fight({"combat_events": [_hit("p0", "e0"), _hit("e0", "p0", "battery", false, 1.0)]})]],
		"feat_glasswrights_jump": [[_fight(ab.call("blink", 3))], [_fight(ab.call("blink", 2)), _fight(ab.call("phase", 3))]],
		"feat_eclipse_return": [[_fight({}, [{}, {"risen": 2}])], [_fight({}, [{}, {"risen": 2, "dead": true}]), _fight({}, [{}, {}], [{"risen": 2, "dead": false}])]],
		"feat_eclipse_fold": [[_fight(ab.call("phase", 3))], [_fight(ab.call("phase", 2))]]}
	var R := {
		"feat_sunward_muster": [[fleet.call([1, 1, 1, 1, 1])], [fleet.call([1, 1, 1, 1])]],
		"feat_meridian_grade": [[fleet.call([2, 3, 2, 1])], [fleet.call([2, 2, 1, 1])]],
		"feat_chorus_strain": [[linked.call(["d_jugg", "s_arc", "d_hunter"])], [linked.call(["d_jugg", "s_arc", "L_ember"])]],
		"feat_glasswrights_polish": [[fleet.call([1, 3])], [fleet.call([2, 2])]],
		"feat_eclipse_siphon": [[{"heat": ["h_hunted", "h_cmd"]}], [{"heat": ["h_hunted"]}, {}]]}
	var rows: Array = Career.new().medals_data["medals"].filter(func(m): return m.has("fac"))
	var tables: Dictionary = JSON.parse_string(_read("res://rules/data/tables.json"))["tables"]
	var texts := {}
	for m in rows:
		texts[m["n"]] = true
		texts[m["d"]] = true
	ok(rows.size() == 18 and texts.size() == 36 and tables["RUN_FACTIONS"].all(func(f): return rows.filter(func(m): return m["fac"] == f).size() == 3)
		and rows.all(func(m): return m["id"].begins_with("feat_" + m["fac"]) and m["glyph"].length() == 1 and m["d"].split(" ").size() <= 16 and (B if m["on"] == "battle" else R).has(m["id"])),
		"feats: three for each of the six factions, each with its own name, short rule and test")
	ok(B.size() + R.size() == 18, "feats: every test case is a feat in medals.json")
	ok(tables["BOONS"].keys().all(func(id): return tables["BOONS"][id].has("duo") == id.begins_with("d_")), "feats: every linked protocol id starts with d_")
	var bad := []
	var t := 0
	for m in rows:
		var id: String = m["id"]
		var cases: Array = (B if m["on"] == "battle" else R)[id]
		for i in 2:
			for case in cases[i]:
				for how in ["plain", "lost", "other"]:   # "lost": the battle or the run is not won. "other": another faction flies it.
					t += 1
					var c = _career()
					var run := {"t0": t, "admiral": "vex", "fac": m["fac"] if how != "other" else ("chorus" if m["fac"] != "chorus" else "eclipse"), "sector": 3, "fleet": []}
					if m["on"] == "battle": c.record_battle(run, case.duplicate(true), "win" if how != "lost" else "retreat")
					else:
						run.merge(case.duplicate(true), true)
						c.record_battle(run, _fight({}, [{}, down]), "win")   # a ship the last battle cost never counts as flying
						c.record_run_end(run, how != "lost")
						if how == "lost":
							run["t0"] = -t
							c.record_run_end(run, false, "", true)
					if c.P["medals"].has(id) != (i == 0 and how == "plain"): bad.append([id, "earned" if i == 0 else "one short", how])
	ok(bad.is_empty() and t > 100, "feats: %d battles and runs award each feat only when it is truly earned %s" % [t, str(bad.slice(0, 6))])


# ---------------------------------------------------------------- 4. battle voice

func t_voice() -> void:
	var v = Voice.new()
	var view := {"units": [{"id": "a", "side": "player", "flagship": true, "hp": 100, "maxHp": 100, "name": "Cold Watch"}, {"id": "b", "side": "player", "hp": 50, "maxHp": 50, "name": "Vigil"},
		{"id": "x", "side": "enemy", "flagship": true, "hp": 200, "maxHp": 200, "name": "Dominion Prime"}, {"id": "y", "side": "enemy", "hp": 40, "maxHp": 40, "name": "Picket"}]}
	v.setup(view, {"admiral": "vex", "admiral_name": "Admiral Roderic Vex", "fac": "sunward", "kind": "boss", "enemy_fac": "meridian", "sector": 1, "seed": 3, "hunter": null})
	var op: Array = v.opening()
	ok(op.size() == 2 and str(op[0]["text"]).begins_with("Dominion Prime:") and str(op[1]["text"]).begins_with("Admiral Roderic Vex:"), "voice: boss opening is the enemy hail then your admiral")
	var lines: Array = []
	lines += v.on_event({"t": "hit", "target": "a", "hull": 65})
	lines += v.on_event({"t": "hit", "target": "a", "hull": 5})
	lines += v.on_event({"t": "death", "unit": "b"})
	lines += v.on_event({"t": "command", "side": "player", "id": "barrage"})
	lines += v.on_event({"t": "death", "unit": "x"})
	var ms: Array = lines.map(func(l): return l["moment"])
	ok(ms == ["flag_hurt", "lost", "command", "boss_down", "kill_flag"], "voice: big moments speak once each, in order %s" % str(ms))
	ok(str(lines[0]["text"]).contains("Cold Watch"), "voice: {flagship} filled in")
	var Vjson = JSON.parse_string(_read("res://story/data/voices.json"))
	var vex_wins = Vjson["admirals"]["vex"]["win"]
	var close_txt: String = v.closing(true)
	var win_ok := false
	for w in (vex_wins if vex_wins is Array else [vex_wins]):
		win_ok = win_ok or close_txt.ends_with("\"" + str(w) + "\"")
	ok(win_ok, "voice: closing line")
	# anti-repeat shuffle bag: 4 consecutive start calls under one run_key return 4 distinct lines
	var bag_seen := {}
	var mem := {}
	for bi in 4:
		var bv = Voice.new()
		bv.bind_memory(mem)
		bv.setup(view, {"admiral": "vex", "admiral_name": "Admiral Roderic Vex", "fac": "sunward", "kind": "battle", "enemy_fac": "", "sector": 1, "seed": 100 + bi, "run_key": "test_bag", "hunter": null})
		bag_seen[bv.adm_text("start")] = true
	ok(bag_seen.size() == 4, "voice: anti-repeat shuffle bag cycles all 4 start lines before repeating (got %d)" % bag_seen.size())
	var vn = Voice.new()
	vn.setup(view, {"admiral": "kassar", "admiral_name": "First Admiral Ilsa Kassar", "fac": "meridian", "kind": "elite", "enemy_fac": "eclipse", "sector": 3, "seed": 1,
		"hunter": {"name": "Halvane", "title": "High Nadir", "epithet": "of the Late Copy", "fac": "eclipse"}})
	var op2: Array = vn.opening()
	var RL = JSON.parse_string(_read("res://story/data/rival_lines.json"))
	var said_final := false
	for l in RL["eclipse"]["final"]:
		said_final = said_final or str(op2[0]["text"]).contains(str(l))
	ok(op2.size() == 2 and said_final and str(op2[1]["text"]).contains("High Nadir Halvane of the Late Copy"), "voice: Hunter opening in sector III uses his final line and his full name with epithet")
	ok(vn.closing(false).begins_with("High Nadir Halvane of the Late Copy:"), "voice: Hunter gloats on a loss")
	# variety: the same moment across many generated Hunters and seeds
	var R = load("res://story/rival.gd").new()
	var seen := {}
	for i in 60:
		var hunter := {"name": "Name%d" % i, "title": "Warlord", "fac": "hullbreakers", "persona": ["cunning", "greedy", "proud", "cruel"][i % 4], "beaten": 0, "scars": 0}
		seen[R.opening(hunter, 1, i)] = true
	ok(seen.size() >= 6, "rival: first-meeting hails vary across Hunters (%d different lines from 60)" % seen.size())
	var again := {"name": "Krag Tooth", "title": "Warlord", "fac": "hullbreakers", "beaten": 1, "scars": 2, "adapt": ["armor"]}
	var kinds := {}
	for sd in 40:
		var l: String = R.opening(again, 2, sd)
		if l == str(RL["hullbreakers"]["memory"]["ram"]):
			kinds["memory"] = true
		elif l.contains("twice"):
			kinds["scar"] = true
		else:
			kinds["again"] = true
	ok(kinds.size() == 3, "rival: a later meeting mixes memory (rammed him last time), scar ({scars} filled: twice) and rematch lines %s" % str(kinds.keys()))
	ok(R.memory_key({"seen": {"torp": 3, "lance": 9}}) == "lance" and R.memory_key({"beat": "ram"}) == "ram" and R.memory_key({"beat": "broad"}) == "battery" and R.memory_key({"beat": "evaded"}) == "evasive", "rival: memory key from stream B's hunter.beat (broad to battery, evaded to evasive) or from seen counts")
	var vs = Voice.new()
	vs.setup(view, {"admiral": "grax", "admiral_name": "First Claw Dorrin Nine-Weld", "kind": "elite", "enemy_fac": "glasswrights", "sector": 2, "seed": 4, "hunter": {"name": "Korek", "title": "Lens-keeper", "fac": "glasswrights"}})
	var sl: Array = vs.on_event({"t": "hunter_signature"})
	sl += vs.on_event({"t": "hunter_signature"})
	ok(sl.size() == 1 and str(sl[0]["text"]).begins_with("Lens-keeper Korek:"), "voice: his faction signature speaks once")
	# a real rules battle, both sides on the game's AI, every event through the voice
	var api = API.new()
	var e: String = api.load_rules()
	ok(e == "", "voice: rules load (%s)" % e)
	if e != "":
		return
	api.new_battle_scenario("s1")
	var rv = Voice.new()
	rv.setup_from_rules(api.R, api.view())
	var got: Array = rv.opening()
	var n_ev := 0
	var guard := 0
	while api.phase != "over" and guard < 4000:
		guard += 1
		for ev in api.take_events():
			n_ev += 1
			got += rv.on_event(ev)
		if api.phase == "player":
			var acted := false
			for u in api.view()["units"]:
				if u["side"] == "player" and not u["dead"] and not u["squadron"] and not u["activated"]:
					api.ai_activate(u["id"])
					acted = true
					break
			if not acted:
				api.end_activation()
		elif api.phase == "enemy":
			for ev in api.step():
				n_ev += 1
				got += rv.on_event(ev)
	for ev in api.take_events():
		got += rv.on_event(ev)
	var win := str(api.view().get("over", "")) == "win"
	var close: String = rv.closing(win)
	print("      s1: %d events, %d voice lines, result %s: %s" % [n_ev, got.size(), str(api.view().get("over")), str(got.map(func(l): return l["moment"]))])
	ok(api.phase == "over" and got.size() >= 1 and close != "", "voice: a real battle plays through with admiral lines (%d)" % got.size())
	# issue 4857: the feats read these fields, so a real battle must still write them
	var RB: Dictionary = api.R.B
	var hits: Array = RB["combat_events"]
	var wings: Array = RB["units"].filter(func(u): return u["isSq"]).map(func(u): return u["id"])
	var hurt: bool = hits.any(func(h): return h["target_side"] == "player" and h["hull_applied"] > 0 and not wings.has(h["target_ship_id"]))
	var real: Dictionary = Career.battle_facts(RB)
	ok(not hits.is_empty() and hits.all(func(h): return h.has_all(["target_ship_id", "attacker_ship_id", "source_unit_id", "weapon_id", "hull_applied", "is_killing_blow"])),
		"feats: a real battle's %d hit records carry every field the feats read" % hits.size())
	ok(hurt and real["untouched"] == 0 and real["ab_evasive"] == float(RB["usage"]["ab"]["evasive"]) and real["rounds"] == int(RB["round"])
		and api.R.ARC_USAGE_KEY["P"] == "Port flank" and api.R.ARC_USAGE_KEY["S"] == "Starboard flank", "feats: a real battle gives real facts %s" % str(real))
	t_voice_live()


# Issue 1551: the voice reads the real player flagship (pflag), live roster state, and treats an Intercept exit as no retreat.
func t_voice_live() -> void:
	var B := {"cfg": {"fac": "meridian", "kind": "", "obj": "intercept"}, "seed": 5, "units": [
		{"id": "p1", "side": "player", "pflag": true, "hp": 80, "maxHp": 100, "name": "Cold Watch"},
		{"id": "p2", "side": "player", "hp": 50, "maxHp": 50, "name": "Vigil"},
		{"id": "e1", "side": "enemy", "flagship": true, "hp": 200, "maxHp": 200, "name": "Dominion Prime"},
		{"id": "e2", "side": "enemy", "transport": true, "hp": 40, "maxHp": 40, "name": "Hauler"},
		{"id": "e3", "side": "enemy", "hp": 0, "maxHp": 100, "dead": true, "name": "Bonewright"}]}
	var R := {"RUN": {"admiral": "vex", "fac": "sunward", "sector": 1, "t0": 7, "flagUid": "s1", "fleet": [{"uid": "s1", "name": "Cold Watch"}]}, "B": B, "ADMIRALS": {}, "FACTIONS": {}}
	var view := {"units": [{"id": "p1", "side": "player", "flagship": false, "hp": 80, "maxHp": 100, "name": "Cold Watch"},
		{"id": "p2", "side": "player", "hp": 50, "maxHp": 50, "name": "Vigil"}, {"id": "e1", "side": "enemy", "flagship": true, "hp": 200, "maxHp": 200, "name": "Dominion Prime"},
		{"id": "e2", "side": "enemy", "hp": 40, "maxHp": 40, "name": "Hauler"}, {"id": "e3", "side": "enemy", "hp": 0, "maxHp": 100, "name": "Bonewright"}]}
	var v = Voice.new()
	v.setup_from_rules(R, view)
	ok(v.flag_id == "p1" and str(v.info.get("flagship_name")) == "Cold Watch", "voice live: player flagship read from pflag (%s, %s)" % [v.flag_id, str(v.info.get("flagship_name"))])
	ok(v._fill("Cover {flagship}!") == "Cover Cold Watch!", "voice live: {flagship} fills with the run flagship name")
	var v0 = Voice.new()
	v0.setup({"units": []}, {"admiral": "vex", "fac": "sunward", "flagship_name": ""})
	ok(v0._fill("Cover {flagship}!") == "", "voice live: a line with an empty {flagship} slot is skipped")
	# roster drift: a reinforcement joins, a risen hull comes back at the rules hp, a ram reads the real outcome
	B["units"].append({"id": "g1", "side": "player", "reinf": true, "hp": 30, "maxHp": 30, "name": "Garrison Picket"})
	v.on_event({"t": "log", "text": "A friendly ship jumps in."})
	ok(v.units.has("g1") and v._player_alive_count() == 3, "voice live: a mid-battle reinforcement joins the roster (alive %d)" % v._player_alive_count())
	B["units"][4]["dead"] = false; B["units"][4]["hp"] = 35
	v.on_event({"t": "risen", "unit": "e3"})
	ok(is_equal_approx(float(v.units["e3"]["hp"]), 35.0), "voice live: risen hull takes the rules hp (%s)" % str(v.units["e3"]["hp"]))
	v.on_event({"t": "ram", "unit": "p1", "target": "e1", "dmg": 999})
	ok(float(v.units["e1"]["hp"]) == 200.0, "voice live: ram reads the real outcome, not the estimate (%s)" % str(v.units["e1"]["hp"]))
	B["units"][1]["hp"] = 12   # a player revival or repair shows up too
	v.on_event({"t": "round", "round": 2})
	ok(float(v.units["p2"]["hp"]) == 12.0, "voice live: player hp follows the rules")
	# Intercept transport getting through: no coward taunt. Fresh voices for both cases (issue 1575 review): the voice
	# above has spent part of its taunt budget, so an empty answer there would not prove the exit rule.
	B["units"][3]["dead"] = true
	var vx = Voice.new()
	vx.setup_from_rules(R, view)
	ok(vx.sit_spoken == 0, "voice live: the exit check starts with an unspent taunt budget")
	var fl: Array = vx.on_event({"t": "fled", "unit": "e2", "why": "exit"})
	ok(fl.is_empty() and not vx.said.has("sit_enemy_flee"), "voice live: an Intercept exit speaks no retreat taunt")
	var vr = Voice.new()
	vr.setup_from_rules(R, view)
	var rt: Array = vr.on_event({"t": "fled", "unit": "e2", "why": "escape"})
	ok(rt.size() == 1 and vr.said.has("sit_enemy_flee"), "voice live: a real retreat from a fresh voice does speak the taunt (%d lines)" % rt.size())
	# The battle copy omits the revival flag. The run records whether Eclipse already rebuilt.
	var pools = JSON.parse_string(_read("res://story/data/rival_lines.json"))
	B.units[2]["hunterFlag"] = true
	for row in [[1, "meridian", false, "death"], [2, "hullbreakers", false, "death"],
			[1, "eclipse", false, "beaten"], [2, "eclipse", true, "death"],
			[3, "eclipse", false, "beaten"], [3, "eclipse", true, "death"]]:
		R.RUN.sector = row[0]
		B["hunter"] = {"fac": row[1], "name": "Test"}
		R.RUN["hunter"] = {"fac": row[1], "revived": row[2]}
		if row[0] == 3:
			R.RUN["hunters"] = {"eclipse": R.RUN.hunter}
			R.RUN.hunter = null
		var voice = Voice.new()
		voice.setup_from_rules(R, view)
		var down: Array = voice.on_event({"t": "death", "unit": "e1"})
		ok(not down.is_empty() and down[0].moment == "hunter_down" and pools[row[1]][row[3]].any(func(line): return down[0].text.contains(line)),
			"voice live: sector %d %s revived=%s speaks %s on flagship loss" % row)


# ---------------------------------------------------------------- 7. arc plumbing (tokens, conditions, variants)

# Issue 4477: New run on a won finale records a victory in the career, never an abandoned run.
func t_finale_new_run() -> void:
	var C = CampaignScript.new()
	C.load_tables()
	C.fixed_clock = true
	var S = StoryScript.new()
	S.prompt_rename = false
	S.attach(C, false)
	C.load_save_text(SaveTest.finale_checkpoint())
	C.titleScreen()
	C.act("newRunScreen")
	if C.modal_d != null and C.modal_d.get("kind") == "abandon": C.act("abandonRun")
	else: C.act("rewardNext", C.VICTORY_REWARD_ID)
	var history: Array = S.career.P["history"]
	ok(history.size() == 1 and history[0]["victory"] and not history[0]["abandoned"] and S.career.P["medals"].has("victor"),
		"career: New run on a won finale records the victory and the victor medal %s" % str(history))
	S.free()


func t_arc() -> void:
	var T = load("res://story/tokens.gd")
	var she := {"name": "Petra Lindqvist", "title": "Rear admiral", "fac": "meridian", "persona": "methodical", "scars": 2}
	var it := {"name": "Hollow Gut", "title": "Spawn-mother", "fac": "chorus"}
	var he := {"name": "Grul Hook", "title": "Warlord", "fac": "hullbreakers", "g": "m"}
	ok(T.fill("{He} lost {his} fleet; {he} blames {him}self. Scarred {scars}.", {"hunter": she}) == "She lost her fleet; she blames herself. Scarred twice.", "tokens: she/her from the name pool")
	ok(T.fill("{He} ate {his} fill.", {"hunter": it}) == "It ate its fill.", "tokens: a Chorus rival is it")
	ok(T.fill("{rival} meets {best_captain} near {first_lost}.", {"hunter": he}) == "Warlord Grul Hook meets your senior captain near a ship of the line.", "tokens: missing run facts fall back to plain words")
	var a = load("res://story/arc.gd").new()
	ok(a.load_arc("sunward", "res://story/test/fixture_arc.json"), "arc: fixture loads")
	var ctx := {"hunter": she, "flags": {}, "seed": 3, "seen": {"arc_voidsworn_1B": 1}, "first_lost": "", "arcs_finished": 0}
	var b1: Dictionary = a.render(1, ctx)
	var RL_arc = JSON.parse_string(_read("res://story/data/rival_lines.json"))
	var exp_deed: String = T.fill(str(RL_arc["meridian"]["deed"]["methodical"]), {"hunter": she})
	ok(str(b1["b"]).contains("Rear admiral Petra Lindqvist did this. " + exp_deed) and str(b1["b"]).contains("herself"), "arc: beat 1 fills the deed by faction and personality, with pronouns")
	ok(b1["o"][0]["fl"].get("fx_keep") == 1 and b1["o"][1]["fl"].get("greed") == 1 and b1["o"][1]["fl"].get("fx_sell") == 1, "arc: an option's story flag rides in fl (the event system stores it)")
	var seen := {"arc_voidsworn_1A": 2, "arc_voidsworn_1B": 0}
	ctx["seen"] = seen
	ok(str(a.render(1, ctx)["variant"]) == "B", "arc: the less-seen version is picked")
	ctx["prior_loss"] = true
	ok(str(a.render(1, ctx)["b"]).contains("PRIOR-LOSS"), "arc: prior-loss line on beat 1")
	ctx["flags"] = {"fx_keep": 1}
	ctx["first_lost"] = "Cold Watch"
	var b2: Dictionary = a.render(2, ctx)
	var txt := str(b2["b"])
	ok(txt.contains("KEEP-LINE") and txt.contains("LOST-LINE Cold Watch") and not txt.contains("SELL-LINE") and not txt.contains("THIRD-COND"), "arc: conditional lines, at most two per card: %s" % txt)
	ok(txt.contains("Rear admiral Petra Lindqvist: \""), "arc: beat 2 carries his line")
	var ks: Array = b2["o"].map(func(o): return o["k"])
	ok(ks == ["x", "blue"] and b2["o"][1].has("need"), "arc: hidden option stays hidden, blue keeps its need %s" % str(ks))
	ctx["flags"] = {"fx_sell": 1, "greed": 2}
	ks = a.render(2, ctx)["o"].map(func(o): return o["k"])
	ok(ks.has("hidden"), "arc: an option shows when its condition holds")
	ctx["hunter"] = {"name": "Petra Lindqvist", "title": "Rear admiral", "fac": "meridian"}
	var b3: Dictionary = a.render(3, ctx)
	ok(str(b3["b"]).contains("Even the Registry considers your record excessive"), "arc: beat 3 hail follows the run's lean (ruthless)")
	ctx["hunter"] = {"name": "Grul Hook", "title": "Warlord", "fac": "hullbreakers", "beaten": 1}
	ok(str(a.render(3, ctx)["b"]).contains("come add another trophy to my bow"), "arc: beat 3 hail when he remembers you")
	ok(a.cond("flag:fx_keep|flag:fx_sell", {"flags": {"fx_sell": 1}}) and not a.cond("flag:fx_keep|flag:zz", {"flags": {"fx_sell": 1}}) and a.cond("!flag:zz&flag:fx_sell|flag:q", {"flags": {"fx_sell": 1}}), "arc: conditions with & and |")
	ok(a.ending(true, ctx) == "WIN. WIN-SELL" and a.ending(false, {"flags": {"fx_keep": 1}}) == "LOSS. LOSS-KEEP", "arc: endings follow the choices")
	ctx["arcs_finished"] = 2
	ok(bool(a.render(1, ctx)["skim_first"]), "arc: skim card first after two finished arcs")


# ---------------------------------------------------------------- 6. screens build (headless: layout only)

func t_ui() -> void:
	for p in ["res://ui/career/career_screen.gd", "res://ui/career/rename_dialog.gd", "res://ui/career/crest.gd"]:
		var scr_res = load(p)
		ok(scr_res != null and scr_res.can_instantiate(), "ui: %s compiles" % p)
	var S = StoryScript.new()
	root.add_child(S)
	await process_frame
	S.career.P = Career.default_profile()
	var run := {"t0": 5, "admiral": "aelith", "fac": "glasswrights", "sector": 3, "flagUid": "u", "fleet": [{"uid": "u", "name": "Glasswing"}]}
	S.career.record_battle(run, _B("boss", true, 0, 5, {"kind": {"sq": 9, "lance": 2}}), "win")
	S.career.record_run_end(run, true, "Tamsa of the Clear Aperture")
	S.career.record_arc_end("glasswrights", "aelith", "Apex Krag Tooth", {}, true)
	var campaign = CampaignScript.new()
	assert(campaign.load_tables() == "")
	S.attach(campaign, false)
	S.career.P.totals.runs = 9
	campaign.newRun("vex", "sunward")
	campaign.endRun(false, true)
	var profile = S.career.P
	ok(profile.history.back().get("abandoned", false) and profile.totals.runs == 9 and profile.admirals.vex.runs == 0
		and not profile.medals.has("long_service"), "standing down is recorded without a completion or Long Service")
	var ctx_after_standdown: Dictionary = S.arc_context({"fac": "sunward", "admiral": "vex", "fleet": []})
	ok(S.career.last_run_of("sunward").is_empty() and not bool(ctx_after_standdown["prior_loss"]) and not bool(ctx_after_standdown["prior_win"]),
		"standing down with no finished faction run does not set prior_loss")
	S.career.record_run_end({"t0": 6, "admiral": "vex", "fac": "sunward", "sector": 2, "flagUid": "u1", "fleet": [{"uid": "u1", "name": "Ash Lance"}]}, false)
	ok(profile.totals.runs == 10 and profile.medals.has("long_service"), "a real defeat counts for Long Service")
	S.career.record_run_end({"t0": 7, "admiral": "vex", "fac": "sunward", "sector": 1}, false, "", true)
	var ctx_after_defeat_standdown: Dictionary = S.arc_context({"fac": "sunward", "admiral": "vex", "fleet": []})
	ok(bool(ctx_after_defeat_standdown["prior_loss"]) and str(ctx_after_defeat_standdown["prior_flagship"]) == "Ash Lance",
		"standing down after a real defeat preserves that defeat for arc memory")
	S.career.record_run_end({"t0": 8, "admiral": "vex", "fac": "sunward", "sector": 3}, true)
	S.career.record_run_end({"t0": 9, "admiral": "vex", "fac": "sunward", "sector": 1}, false, "", true)
	var ctx_after_win_standdown: Dictionary = S.arc_context({"fac": "sunward", "admiral": "vex", "fleet": []})
	ok(bool(ctx_after_win_standdown["prior_win"]) and not bool(ctx_after_win_standdown["prior_loss"]),
		"standing down after a victory preserves prior_win instead of triggering defeat dialogue")
	var scr = S.open_career()
	ok(scr != null, "ui: career screen opens")
	if scr != null:
		var n0 := 0
		for t in ["records", "medals", "titles", "history", "chronicle"]:
			scr.set_tab(t)
			if t == "history":
				var labels = scr.body.find_children("*", "Label", true, false)
				ok(labels.any(func(label): return label.text.contains("Stood down in sector I"))
					and labels.any(func(label): return label.text.contains("Fell in sector II")), "Career distinguishes stand-downs from defeats")
			n0 += scr.body.get_child_count()
		ok(n0 > 10, "ui: every career tab builds (%d blocks)" % n0)
		profile.admirals = {"vex": {"runs": 1, "best": null, "titles": null, "flagships": null},
			"grax": {"battles": 2, "titles": {"brawler": null}, "flagships": [null, "Rust Bucket"]}, "kassar": null}
		profile.history = [{"fac": "chorus"}, null]
		profile.arc_rewards = {"sunward": null, "hullbreakers": {"admirals": null, "title": null, "unlock": null}}
		profile.chronicle = [null, {"fac": "sunward", "said": null, "won": null, "rival_fac": null, "first_lost": null}]
		var before := var_to_bytes(profile)
		for t in ["records", "titles", "history", "chronicle"]:
			scr.set_tab(t)
			var words: Array = scr.body.find_children("*", "Label", true, false).map(func(l): return l.text)
			ok(not words.is_empty() and not " ".join(PackedStringArray(words)).contains("<null>"), "ui: null fields on " + t)
			if t == "records": ok("Rust Bucket" in words, "ui: valid flagship survives a null sibling")
		ok(before == var_to_bytes(profile), "ui: browsing a damaged profile is read-only")
		S.career.P = {"history": null, "admirals": null, "chronicle": null, "arc_rewards": null}
		for t in ["records", "titles", "history", "chronicle"]:
			scr.set_tab(t)
			ok(scr.body.get_child_count() > 0, "ui: missing and null containers on " + t)
	for f in ["sunward", "meridian", "hullbreakers", "chorus", "glasswrights", "eclipse", ""]:
		var c = load("res://ui/career/crest.gd").new()
		c.fac = f
		c.glyph = "V"
		root.add_child(c)
	S.queue_free()


# ---------------------------------------------------------------- 5. attached to a real campaign

# The whole page and modal, not only their kinds: at the end of a run C.RUN is empty and the finished run is page data.
func _canon(C) -> String:
	return JSON.stringify([C.RUN, C.META, C.page, C.modal_d])


func _play(C, rng: RandomNumberGenerator, max_steps: int) -> int:
	var steps := 0
	while not C.ended and steps < max_steps:
		steps += 1
		var acts: Array = C.screen_acts().filter(func(x): return int(x[2]) == 1 and x[0] not in ["abandonRun", "title", "saveQuit", "legacy", "help", "c3retreat", "progTab", "discardBrokenRun", "lineage"])   # lineage: the skill tree menu, whose only way out is progTab
		if acts.is_empty():
			return -steps
		var battle: Array = acts.filter(func(x): return x[0] == "battle")
		var pick: Array
		if not battle.is_empty():
			var r := rng.randi() % 10
			pick = ["battle", "win" if r < 8 else ("partial" if r < 9 else "loss")]
		else:
			var en: Array = acts.filter(func(x): return x[0] == "enterNode")
			pick = en[rng.randi() % en.size()] if (not en.is_empty() and rng.randi() % 3 > 0) else acts[rng.randi() % acts.size()]
		C.act(pick[0], pick[1])
	return steps


func t_campaign(runs: int) -> void:
	var bad := 0
	var recorded_runs := 0
	var same := true
	var battles_seen := 0
	var builds := []
	for i in runs:
		var seed := 1000 + i
		var hashes: Array = []
		var S = null
		for with_story in [false, true]:
			var C = CampaignScript.new()
			var err: String = C.load_tables()
			if err != "":
				ok(false, "campaign: tables load (%s)" % err)
				return
			C.fixed_clock = true
			C.META = C.defaultMeta()
			C.playtest_default = i % 2 == 0   # the game plays with it on, the saved results with it off
			C.META["admirals"] = {}
			for id in C.ADMIRALS:
				C.META["admirals"][id] = true
			var JSM = load("res://rules/jsm.gd")
			C.rng.rnd_seed(seed)
			if with_story:
				S = StoryScript.new()
				S.prompt_rename = false
				S.attach(C, false)
			var rng := RandomNumberGenerator.new()
			rng.seed = seed
			C.titleScreen()
			C.act("newRunScreen")
			var steps := _play(C, rng, 3000)
			if steps <= 0 or not C.ended:
				bad += 1
			hashes.append(_canon(C))
			if with_story:
				recorded_runs += int(S.career.P["totals"]["runs"])
				battles_seen += int(S.career.P["totals"]["battles"])
				if int(S.career.P["totals"]["runs"]) != 1 or S.career.P["history"].size() != 1:
					bad += 1
				var ended: Dictionary = C.page["data"]["run"]
				var row: Dictionary = S.career.P["history"][0]
				var b: Dictionary = row["build"]
				var flying: Array = b["fleet"].filter(func(x): return x["survived"])
				if b["fleet"].is_empty() or flying.map(func(x): return x["name"]) != ended["fleet"].map(func(x): return x["name"]) \
						or b["aspect"] != str(ended["aspect"]) or b["boons"].size() != ended["boons"].size() or b["relics"] != ended["relics"] or b["playtest_all"] != C.playtestAll():
					builds.append([i, b])
				S.free()
		same = same and hashes[0] == hashes[1]
	ok(bad == 0, "campaign: %d whole runs with the story attached end cleanly and each records one run (%d battles recorded)" % [runs, battles_seen])
	ok(builds.is_empty(), "campaign: every whole run keeps its real build and the ships that fought it %s" % str(builds.slice(0, 1)))
	ok(same, "campaign: the campaign's run, profile and screens are identical with and without the story attached")
	ok(battles_seen > 0 and recorded_runs == runs, "campaign: battles and run ends reach the career profile")
