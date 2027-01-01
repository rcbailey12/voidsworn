extends SceneTree
# Pack F Axis 3 + Issue 5164: Save, round-snapshot, ledger cpCap, career live stats and settings corruption recovery.
# Run: godot --headless --path godot --script res://campaign/test/chaos_snapshot_corrupt_check.gd
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "return_value_discarded")

const GUARD := preload("res://tools/ci/check_guard.gd")
const KIT := preload("res://tools/ci/campaign_fuzz_kit.gd")
const API := preload("res://rules/battle_api.gd")
const Snap := preload("res://rules/battle_snapshot.gd")
const Career := preload("res://story/career.gd")
const PlayerSettings := preload("res://main/player_settings.gd")
const TMP := ["user://chaos_corrupt_camp.json", "user://chaos_corrupt_career.json", "user://chaos_corrupt_settings.json"]
const FUZZ_CASES := 24

class ErrorSink extends Logger:
	var lock := Mutex.new()
	var rows: Array[String] = []
	func _log_error(fn: String, file: String, line: int, code: String, why: String, _ed: bool, kind: int, _bt: Array[ScriptBacktrace]) -> void:
		if kind == Logger.ERROR_TYPE_WARNING: return
		lock.lock(); rows.append("%s:%d %s: %s" % [file.get_file(), line, fn, why if why != "" else code]); lock.unlock()
	func _log_message(_m: String, _err: bool) -> void: pass

var sink := ErrorSink.new()
var fails := 0
var checks := 0
var rng_s := 5164
var _tcache := API.TableCache.new()

func _init() -> void: GUARD.arm(self, "chaos_snapshot_corrupt_check", 60.0); OS.add_logger(sink); _run.call_deferred()
func _check(ok: bool, what: String) -> void:
	checks += 1
	if not ok: fails += 1; printerr("FAIL: " + what)
func _rand(n: int) -> int: rng_s = (rng_s * 1103515245 + 12345) & 0x7fffffff; return (rng_s >> 8) % n
func _write_str(path: String, text: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null: f.store_string(text); f.flush(); f.close()
func _cleanup() -> void:
	for base: String in TMP:
		for suf: String in ["", ".bak", ".tmp", ".bak.tmp", ".bak.corrupt.json", ".corrupt.json", ".corrupt.1.json", ".pre_wave3.json"]:
			var p: String = (base.trim_suffix(".json") + suf) if (suf.begins_with(".corrupt") or suf == ".pre_wave3.json") else (base + suf)
			if FileAccess.file_exists(p): DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
func _stats_ok(st: Dictionary) -> bool: return not st.is_empty() and st.values().all(func(v): return (v is int or v is float) and is_finite(float(v)) and float(v) >= 0.0)
func _load_career(text: String, bak: String = "") -> Career:
	_write_str(TMP[1], text); _write_str(TMP[1] + ".bak", bak); var cr := Career.new(); cr.save_path = TMP[1]; cr.persist = false; cr.load_profile(); return cr
func _refuse_snap(api: API, cp: Dictionary, fp: String, p0: String, why: String) -> void:
	var pk := Snap.pack(cp); var err := api.restore_round(pk["bytes"] as PackedByteArray, int(pk["size"]), fp); _check(err != "" and api.halted == "" and api.phase == p0, why)
func _block_all(r: Dictionary, api: API) -> void:
	if not (r.get("cut") is Dictionary): r["cut"] = {}
	for h in r["hexes"]: r["cut"][api.R.hkey(h["q"], h["r"])] = true
func _repack_battle(save_txt: String, edit: Callable) -> String:
	var enc: Dictionary = JSON.parse_string(save_txt); var sb: Dictionary = enc["battle"]; var root: Dictionary = Snap.unpack(Marshalls.base64_to_raw(str(sb["data"])), int(sb["size"]))["root"]
	edit.call(root); var pk := Snap.pack(root); sb["data"] = Marshalls.raw_to_base64(pk["bytes"] as PackedByteArray); sb["size"] = int(pk["size"]); return JSON.stringify(enc)
func _restore_cb(sb: Dictionary) -> Dictionary:
	var a := API.new(); a.load_rules(API.TABLES_PATH, _tcache); var err := a.restore_round(Marshalls.base64_to_raw(str(sb["data"])), int(sb["size"]), str(sb["fp"])); return {"error": err} if err != "" else {"B": a.R.B, "run": a.R.RUN}

func _test_regressions() -> void:
	# BUG-A3-02: direct _migrate_ledger guard + current-fingerprint round and decided snapshot cpCap boundary.
	var c = KIT.fresh(); var miss: Dictionary = {"relics": ["ledger2"]}; c._migrate_ledger(miss); _check(not miss.has("cpCap") and not miss.get("ledgerBaseCap", false), "BUG-A3-02: missing cpCap unmigrated")
	for bad_cap: Variant in [null, "bad", [], {}, NAN, INF]:
		var run: Dictionary = {"relics": ["ledger2"], "cpCap": bad_cap}; c._migrate_ledger(run)
		var same_nan: bool = bad_cap is float and is_nan(float(bad_cap)) and run["cpCap"] is float and is_nan(float(run["cpCap"]))
		_check((same_nan or (typeof(run["cpCap"]) == typeof(bad_cap) and run["cpCap"] == bad_cap)) and not run.get("ledgerBaseCap", false), "BUG-A3-02: bad cpCap %s" % str(bad_cap))
	var ok_run: Dictionary = {"relics": ["ledger2"], "cpCap": 12}; c._migrate_ledger(ok_run); c._migrate_ledger(ok_run); _check(is_equal_approx(float(ok_run["cpCap"]), 11.0) and ok_run.get("ledgerBaseCap") == true, "BUG-A3-02: valid cpCap decrements once")
	var c0 = KIT.fresh(); KIT.start(c0, "sunward", 5164, 2); c0.RUN["relics"] = ["ledger2"]; c0.RUN["ledgerBaseCap"] = true
	var cap_ok: float = float(c0.RUN["cpCap"]); var st0: Dictionary = KIT.stand_on(c0, "battle"); c0.RUN["curNode"] = null; c0.mapScreen(); c0.saveRun(); c0.RUN["curNode"] = st0["id"]
	var rapi := API.new(); _check(rapi.load_rules(API.TABLES_PATH, _tcache) == "", "BUG-A3-02: api rules"); rapi.round_saves = true
	rapi.new_battle(c0.RUN, {"kind": "battle", "fac": "meridian", "col": int(st0["col"]), "seed": 5164, "obj": "rout", "shape": "open", "map": "open", "dep": "line", "node": st0["id"], "campaign": true})
	c0.B = rapi.R.B; _check(c0.save_battle_round(rapi.take_round_snapshot()), "BUG-A3-02: round save staged"); var rnd_txt: String = c0.save_text()
	for u in c0.B["units"]:
		if u["side"] == "enemy": u["dead"] = true; u["killCause"] = "blast"
	c0.B["over"] = "win"; _check(c0.save_battle_round({}), "BUG-A3-02: decided save staged"); var dec_txt: String = c0.save_text()
	for bad_c: Variant in ["bad", [], NAN, "__drop__"]:
		var spoil := func(r: Dictionary) -> void:
			r["run"]["ledgerBaseCap"] = true
			if bad_c is String and bad_c == "__drop__": r["run"].erase("cpCap")
			else: r["run"]["cpCap"] = bad_c
		for pair: Array in [["round", rnd_txt, true], ["decided", dec_txt, false]]:
			var cr_b = KIT.fresh()
			if bool(pair[2]): cr_b.battle_mode = "external"; cr_b.battle_restore = _restore_cb
			cr_b.load_save_text(_repack_battle(str(pair[1]), spoil)); cr_b.titleScreen(); cr_b.act("continueRun")
			_check(cr_b.page["kind"] == "map" and cr_b.saved_battle == null and cr_b.pending_battle == null and int(cr_b.RUN["stats"].get("battles", 0)) == 0 and is_equal_approx(float(cr_b.RUN["cpCap"]), cap_ok) and is_equal_approx(cr_b.commandCap(), cap_ok + 1.0), "BUG-A3-02: %s bad cpCap (%s)" % [pair[0], str(bad_c)])
	var unmig := func(r: Dictionary) -> void: r["run"].erase("ledgerBaseCap"); r["run"]["cpCap"] = cap_ok + 1.0
	var r_ok = KIT.fresh(); r_ok.battle_mode = "external"; r_ok.battle_restore = _restore_cb; r_ok.load_save_text(_repack_battle(rnd_txt, unmig)); r_ok.titleScreen(); r_ok.act("continueRun")
	_check(r_ok.pending_battle != null and r_ok.B != null and is_equal_approx(float(r_ok.RUN["cpCap"]), cap_ok) and r_ok.RUN.get("ledgerBaseCap") == true and is_equal_approx(r_ok.commandCap(), cap_ok + 1.0), "BUG-A3-02: valid round ledger parity")
	var d_ok = KIT.fresh(); d_ok.load_save_text(_repack_battle(dec_txt, unmig)); d_ok.titleScreen(); d_ok.act("continueRun")
	_check(d_ok.saved_battle == null and int(d_ok.RUN["stats"].get("battles", 0)) == 1 and is_equal_approx(float(d_ok.RUN["cpCap"]), cap_ok) and d_ok.RUN.get("ledgerBaseCap") == true and is_equal_approx(d_ok.commandCap(), cap_ok + 1.0), "BUG-A3-02: valid decided ledger parity")
	d_ok._advance_sector(); _check(is_equal_approx(float(d_ok.RUN["cpCap"]), cap_ok + 3.0), "BUG-A3-02: sector advance finite cpCap"); d_ok.RUN["cpCap"] = []; _check(is_finite(d_ok.commandCap()), "BUG-A3-02: commandCap corrupt guard")
	# BUG-A3-03: Career._migrate sanitizes live without dropping valid metadata; _sum/title_stats/title_for guard corrupt payloads.
	for bad_live: Dictionary in [{"kind": "corrupt", "first_lost": "hegemony"}, {"key": 99, "kind": "corrupt", "battles": "bad"}, {"key": "", "kind": "corrupt"}]:
		var cr := _load_career(JSON.stringify({"v": Career.VERSION, "live": bad_live}))
		_check(not cr.P["live"].has("key") and cr.P["live"].get("kind") is Dictionary and (not bad_live.has("first_lost") or str(cr.P["live"].get("first_lost", "")) == "hegemony") and _stats_ok(Career.title_stats(cr.P["live"])) and str(cr.title_for(cr.P["live"], "sunward")["id"]) == "steadfast", "BUG-A3-03: sanitized %s" % JSON.stringify(bad_live))
	var cr_ok := _load_career(JSON.stringify({"v": Career.VERSION, "live": {"key": "7:vex", "battles": 6, "kills": 12, "kind": {"lance": 30, "gauss": 5, "battery": 20}, "fire": {"Prow": 25}}}))
	_check(str(cr_ok.P["live"].get("key", "")) == "7:vex" and str(cr_ok.title_for(cr_ok.P["live"], "sunward")["id"]) == "lancer", "BUG-A3-03: valid live earns lancer")
	for raw_live: Dictionary in [{"kind": "corrupt", "fire": null, "ord": 7, "ab": ["x"], "battles": "bad", "ram": [], "aim": {}, "unscarred": NAN, "kills": INF}, {"kind": {"lance": "bad", "gauss": null, "torp": [], "sq": {}, "battery": NAN}, "fire": {"Port flank": INF}, "ord": {"brace": "x"}, "ab": {"evasive": []}, "battles": 4}, {"kind": {"lance": 1e308, "gauss": 1e308}, "fire": {"Port flank": 1e308, "Starboard flank": 1e308}, "ab": {"a": 1e308, "b": 1e308}, "battles": 4}]:
		_check(_stats_ok(Career.title_stats(raw_live)) and is_finite(Career._sum(raw_live.get("kind"))) and str(cr_ok.title_for(raw_live, "sunward")["id"]) == "steadfast", "BUG-A3-03: direct title_stats/_sum")

func _test_campaign_and_snapshot_corrupt() -> Dictionary:
	var good = KIT.fresh(); KIT.start(good, "sunward", 5143, 2); KIT.stand_on(good, "battle")["done"] = true; good.RUN["curNode"] = null; good.mapScreen(); good.saveRun(); var good_txt: String = good.save_text()
	for cut: int in [0, 1, good_txt.length() >> 1, good_txt.length() - 1]:
		_write_str(TMP[0], good_txt.left(cut)); _write_str(TMP[0] + ".bak", good_txt); var c = KIT.fresh(); c.save_path = TMP[0]; c.persist_load(); _check(c.SAVED_RUN != null and not c._needs_run_recovery(), "campaign cut=%d .bak" % cut)
	_write_str(TMP[0], "{\"run\":{"); _write_str(TMP[0] + ".bak", "[]"); var broken = KIT.fresh(); broken.save_path = TMP[0]; broken.persist_load(); _check(broken._needs_run_recovery() and broken.SAVED_RUN == null, "double-corrupt campaign brokenRun")
	var enc: Dictionary = JSON.parse_string(good_txt); enc["run"]["fleet"][0]["hp"] = "not_a_number"; enc["run"]["fleet"].append({"uid": "bad99", "tpl": "ghost_hull_999", "mk": "three", "hp": -50, "mods": ["ghost_mod"]})
	enc["run"]["boons"] = [{"id": "ghost_boon", "r": 2}]; enc["run"]["relics"] = ["ghost_relic"]; enc["run"]["cpCap"] = "twenty"; enc["run"]["credits"] = {"oops": true}; enc["run"].erase("stats")
	var m = KIT.fresh(); m.load_save_text(JSON.stringify(enc)); m.titleScreen(); m.act("continueRun"); _check(m.RUN != null and m.RUN["boons"].is_empty() and m.RUN["relics"].is_empty() and is_finite(float(m.RUN["cpCap"])) and is_finite(float(m.RUN["credits"])) and m.RUN["fleet"].all(func(s): return m.HULLS.has(s["tpl"]) and is_finite(float(s["hp"])) and float(s["hp"]) >= 1.0), "campaign sanitizer repaired IDs and stats")
	var api := API.new(); _check(api.load_rules(API.TABLES_PATH, _tcache) == "", "battle rules load"); api.round_saves = true
	api.new_battle_scenario({"seed": 5143, "sector": 1, "admiral": "vex", "fleet": ["warden", "penitent"], "fac": "sunward", "enemies": ["ascendant", "harrow"], "kind": "boss", "obj": "rout", "shape": "open", "map": "open", "dep": "line"})
	var snap := api.take_round_snapshot(); var fp: String = str(snap["fp"]); var sb: PackedByteArray = snap["bytes"]; var sz: int = int(snap["size"]); var raw_ok := Snap.unpack(sb, sz); _check(raw_ok.has("root"), "baseline round snapshot unpacks")
	var r0: int = int(api.R.B["round"]); var p0: String = api.phase; var boss_id := ""; var u0_id: String = str(raw_ok["root"]["B"]["units"][0]["id"])
	for u in raw_ok["root"]["B"]["units"]:
		if api.R.daybreakBoss(u, raw_ok["root"]["B"]["cfg"]): boss_id = str(u["id"])
	_check(boss_id != "", "Daybreak boss found in snapshot")
	for row: Array in [["empty", PackedByteArray(), sz, fp], ["wrong fp", sb, sz, fp + ":x"], ["truncated", sb.slice(0, sb.size() >> 1), sz, fp], ["oversize", sb, Snap.MAX_SIZE + 1, fp]]:
		var err := api.restore_round(row[1] as PackedByteArray, int(row[2]), str(row[3])); _check(err != "" and api.halted == "" and api.phase == p0 and int(api.R.B["round"]) == r0, "snapshot refused (%s)" % row[0])
	for b_val: Variant in ["bad", {"shooter": "ghost", "due_round": 2, "center": {"q": 5, "r": 5}}, {"shooter": u0_id, "due_round": 2, "center": {"q": 5, "r": 5}}, {"shooter": boss_id, "due_round": "2", "center": {"q": 5, "r": 5}}, {"shooter": boss_id, "due_round": 2, "center": {"q": NAN, "r": 5}}, {"shooter": boss_id, "due_round": 2, "center": {"q": 9999, "r": 9999}}]:
		var cp: Dictionary = Snap.unpack(sb, sz)["root"]; cp["B"]["locked_blast"] = b_val; _refuse_snap(api, cp, fp, p0, "locked_blast refused (%s)" % str(b_val).left(32))
	for mut: Array in [["missing B", func(r: Dictionary) -> void: r.erase("B")], ["bad queue", func(r: Dictionary) -> void: r["queue"] = "bad"], ["bad unit q", func(r: Dictionary) -> void: r["B"]["units"][0]["q"] = "far"], ["2-hex bad facing", func(r: Dictionary) -> void: r["B"]["units"].filter(func(u): return u["id"] == boss_id)[0]["facing"] = NAN], ["2-hex blocked", func(r: Dictionary) -> void: _block_all(r, api)]]:
		var cp2: Dictionary = Snap.unpack(sb, sz)["root"]; (mut[1] as Callable).call(cp2); _refuse_snap(api, cp2, fp, p0, "mutated snapshot refused (%s)" % mut[0])
	return {"good_txt": good_txt, "api": api, "sb": sb, "sz": sz, "fp": fp, "p0": p0}

func _test_career_settings_and_fuzz(ctx: Dictionary) -> void:
	var good_txt: String = str(ctx["good_txt"]); var cr := Career.new(); cr.save_path = TMP[1]; cr.persist = true; cr.P["totals"]["runs"] = 4; cr.P["history"].append({"fac": "sunward", "t": 1700000000, "sector": 2, "victory": true}); cr.save_profile()
	var good_c := FileAccess.get_file_as_string(TMP[1]); var cr2 := _load_career(good_c.left(good_c.length() >> 1), good_c); _check(int(cr2.P["totals"]["runs"]) == 4 and cr2.P["history"].size() == 1, "career recovered from .bak")
	var cr3 := _load_career(JSON.stringify({"v": Career.VERSION, "totals": {"runs": "bad"}, "history": [{"fac": "sunward", "t": 1700000000, "sector": 1, "victory": true}, {"fac": 123, "t": -5}]}), "{broken"); _check(cr3.P["history"].size() == 1 and int(cr3.P["totals"]["runs"]) == 0, "career salvaged valid history row")
	_check(PlayerSettings.save_file(TMP[2], {"volume": 0.5, "ui_scale": 1.15, "sound": true}), "settings saved")
	var good_set := FileAccess.get_file_as_string(TMP[2]); _write_str(TMP[2] + ".bak", good_set); _write_str(TMP[2], "{\"volume\": 99, \"ui_scale\": \"huge\"")
	var got := PlayerSettings.read_saved(TMP[2]); _check(is_equal_approx(float(got.get("volume", -1.0)), 0.5) and is_equal_approx(float(got.get("ui_scale", -1.0)), 1.15), "settings recovered from .bak")
	rng_s = (5164 + int(KIT.options(FUZZ_CASES)["seed_offset"])) & 0x7fffffff; var bad_json: Array = [null, "bad", [], {}, -5, true]; var bad_all: Array = bad_json + [NAN, INF]
	var api: API = ctx["api"]; var sb: PackedByteArray = ctx["sb"]; var sz: int = int(ctx["sz"]); var fp: String = str(ctx["fp"]); var camp = KIT.fresh()
	for i: int in range(FUZZ_CASES):
		var v: Variant = bad_all[_rand(bad_all.size())]; var vj: Variant = bad_json[_rand(bad_json.size())]
		var lrun: Dictionary = {"relics": ["ledger2"], "cpCap": v}; camp._migrate_ledger(lrun); _check(lrun.get("ledgerBaseCap", false) == (v is int), "fuzz[%d] ledger" % i)
		var mut_txt: String = good_txt.left(_rand(good_txt.length())) if i % 3 == 0 else good_txt
		if i % 3 == 1:
			var raw: PackedByteArray = good_txt.to_utf8_buffer(); var at: int = _rand(raw.size())
			while at > 0 and (raw[at] < 32 or raw[at] >= 128): at -= 1
			raw[at] ^= 1 << _rand(4); mut_txt = raw.get_string_from_utf8()
		elif i % 3 == 2:
			var enc: Dictionary = JSON.parse_string(good_txt); enc["run"][["cpCap", "credits", "relics", "boons", "stats"][_rand(5)]] = vj; mut_txt = JSON.stringify(enc)
		camp.load_save_text(mut_txt, good_txt if i % 2 == 0 else "{bad"); _check(camp.SAVED_RUN == null or (is_finite(float(camp.SAVED_RUN["cpCap"])) and is_finite(float(camp.SAVED_RUN["credits"]))), "fuzz[%d] campaign" % i)
		var lm: Dictionary = {"kind": v, "fire": vj, "ord": v, "ab": vj, "battles": v, "ram": v, "kills": v}; var lj: Dictionary = {"kind": {"lance": vj} if i % 3 == 2 else vj, "fire": vj, "ord": vj, "ab": vj, "battles": vj}
		if i % 3 > 0: lm["key"] = vj if i % 3 == 1 else "9:vex"; lj["key"] = lm["key"]
		_check(_stats_ok(Career.title_stats(lm)) and str(cr2.title_for(lm, "sunward")["id"]) != "", "fuzz[%d] title_stats" % i)
		var pl: Dictionary = _load_career(JSON.stringify({"v": Career.VERSION, "live": lj})).P["live"]; _check((not pl.has("key") or (pl["key"] is String and not (pl["key"] as String).is_empty())) and pl.get("kind") is Dictionary and _stats_ok(Career.title_stats(pl)), "fuzz[%d] career" % i)
		if i % 2 == 0: _check(api.restore_round(sb.slice(0, _rand(maxi(1, sb.size() - 1))), sz, fp) != "" and api.halted == "" and api.phase == str(ctx["p0"]), "fuzz[%d] snap cut" % i)
		else:
			var cp: Dictionary = Snap.unpack(sb, sz)["root"]; cp["B"]["round"] = vj; _refuse_snap(api, cp, fp, str(ctx["p0"]), "fuzz[%d] snap mut" % i)
		_write_str(TMP[2], good_set.left(_rand(maxi(1, good_set.length())))); _write_str(TMP[2] + ".bak", good_set)
		var sg := PlayerSettings.read_saved(TMP[2]); _check(is_finite(float(sg.get("volume", -1.0))) and float(sg.get("volume", -1.0)) >= 0.0, "fuzz[%d] settings" % i)

func _run() -> void:
	_cleanup(); _test_regressions(); _test_career_settings_and_fuzz(_test_campaign_and_snapshot_corrupt()); _cleanup(); OS.remove_logger(sink)
	_check(sink.rows.is_empty(), "zero engine errors (%d: %s)" % [sink.rows.size(), sink.rows.slice(0, 3)])
	print("chaos_snapshot_corrupt_check: %d checks, %d failed" % [checks, fails]); quit(1 if fails > 0 else 0)
