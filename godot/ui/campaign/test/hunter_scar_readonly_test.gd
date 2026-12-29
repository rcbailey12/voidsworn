extends SceneTree
# Refs #5099 (N02): drawing the Hunter portrait copies scarKinds before filling fallback blast marks
# so live RUN state, saved JSON, and RNG never mutate across repeated portrait or Dossier builds.
#   godot --headless --path godot --script res://ui/campaign/test/hunter_scar_readonly_test.gd
const GUARD := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const Portraits := preload("res://portraits/portraits.gd")
const FactionIds := preload("res://rules/faction_ids.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const StaticCaches := preload("res://render/static_caches.gd")

var C := Campaign.new()
var ui: CampaignUI
var fails := 0


func _initialize() -> void:
	GUARD.arm(self, "hunter_scar_readonly_test", 120.0)
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	if ok: print("PASS " + msg)
	else: fails += 1; printerr("FAIL " + msg)


func _fresh(seed_val: int) -> void:
	C.UID = 1; C.rng.rnd_seed(seed_val); C.META = C.defaultMeta()
	C.META["backfilled"] = 1; C.META["wonFix41"] = 1
	C.SAVED_RUN = null; C.RUN = null; C.B = null; C.tel_log = []
	C.picked_admiral = "vex"; C.picked_faction = "sunward"
	C.run_opt = {"alt": false, "cmdAlt": false, "heat": []}
	C.titleScreen(); C.act("newRunScreen"); C.act("startRun")
	C.act("pickAspect", C.W["aspOffer"][0]); C.act("closeModal")


func _snap() -> String:
	return JSON.stringify([C.RUN, C.SAVED_RUN, C.META]) + "|" + str(C.rng.rng_s) + "|" + str(C.UID)


func _portrait_idx(hunter: Dictionary) -> int:
	var pid: String = str(hunter.get("portrait", ""))
	if pid.begins_with("nem_") and pid.get_slice("_", pid.get_slice_count("_") - 1).is_valid_int():
		return int(pid.get_slice("_", pid.get_slice_count("_") - 1))
	var h := 0
	for ch: int in str(hunter.get("name", "")).to_utf8_buffer():
		h = (h * 31 + ch) % 1000003
	return 1 + h % 6


func _expected_scars(fac: String, causes: Array) -> Array:
	var sc: Dictionary = Portraits._scars().get("kinds", {})
	var stem: String = FactionIds.stem(fac)
	var own: Array = []
	for kind: String in ["eye", "cyber", "carapace", "porcelain", "machine"]:
		var allowed = sc.get(kind, [])
		if allowed is Array and (allowed as Array).has(stem):
			own.append(kind)
	var out: Array = []
	var j := 0
	for cs in causes:
		if cs in CampaignUI.SCAR_BURN or own.is_empty():
			out.append("burn")
		else:
			out.append(own[j % own.size()])
			j += 1
	return out


func _draw_twice(tag: String, fac: String, idx: int, expected: Array) -> Texture2D:
	var before: String = _snap()
	var rng_before: int = int(C.rng.rng_s)
	ui._hunter_key = ""
	var t1: Texture2D = ui.hunter_portrait()
	var key1: String = ui._hunter_key
	var t2: Texture2D = ui.hunter_portrait()
	ui._hunter_key = ""
	var t3: Texture2D = ui.hunter_portrait()
	var want_key: String = fac + ":" + str(idx) + ":" + ",".join(PackedStringArray(expected))
	var want_tex: Texture2D = Portraits.hunter(fac, idx, expected)
	_check(t1 != null and t1 == t2 and t1 == t3 and t1 == want_tex, tag + ": portrait texture matches across consecutive builds")
	_check(key1 == want_key and ui._hunter_key == want_key, tag + ": portrait key matches (" + want_key + ")")
	_check(int(C.rng.rng_s) == rng_before and _snap() == before, tag + ": zero RNG or live-run mutation")
	return t1


func _run() -> void:
	var err: String = C.load_tables()
	if not err.is_empty(): printerr(err); quit(1); return
	C.persist_on = false; C.fixed_clock = true
	ui = CampaignUI.new(); root.add_child(ui)
	ui.C = C; ui.use_3d_map = false; ui.set_process(false)
	root.size = Vector2i(1920, 1080); UiScale.set_player(1.0); ui._rescale()

	# (a) 2 scars with empty scarKinds = []: 2 fallback marks rendered, stored array stays [] across builds, Dossier, and save round-trip.
	_fresh(102)
	var hunter: Dictionary = C.hunterRead()
	var fac: String = str(hunter["fac"])
	var idx: int = _portrait_idx(hunter)
	hunter["scars"] = 2; hunter["scarKinds"] = []
	C.saveRun()
	var base_tex: Texture2D = Portraits.hunter(fac, idx, [])
	var snap_a: String = _snap()
	var t_fb: Texture2D = _draw_twice("empty_scarKinds", fac, idx, ["burn", "burn"])
	_check(t_fb != base_tex, "empty_scarKinds: 2 fallback marks differ from unscarred portrait")
	var dos: Control = ui._dossier()
	var trs: Array[Node] = dos.find_children("*", "TextureRect", true, false)
	_check(trs.any(func(n: Node) -> bool: return (n as TextureRect).texture == t_fb), "empty_scarKinds: Dossier shows 2-mark portrait")
	dos.free()
	_check(hunter.get("scarKinds") == [] and _snap() == snap_a, "empty_scarKinds: live scarKinds stays [] after 2 builds and Dossier")
	C.saveRun()
	var raw_json: String = C.save_text()
	var doc = JSON.parse_string(raw_json)
	var saved_run: Dictionary = (doc as Dictionary).get("run", {}) if doc is Dictionary else {}
	var saved_hunters: Dictionary = saved_run.get("hunters", {})
	var saved_h: Dictionary = saved_hunters.get(fac, {})
	_check(int(C.z0(saved_h.get("scars"))) == 2 and saved_h.get("scarKinds") == [], "empty_scarKinds: save JSON keeps scars=2 and scarKinds=[]")
	C.load_save_text(raw_json); C.act("continueRun")
	var reloaded: Dictionary = C.hunterRead()
	_check(int(C.z0(reloaded.get("scars"))) == 2 and reloaded.get("scarKinds") == [], "empty_scarKinds: reload keeps scars=2 and scarKinds=[]")
	var t_reload: Texture2D = _draw_twice("reloaded_empty", fac, idx, ["burn", "burn"])
	_check(t_reload == t_fb and reloaded.get("scarKinds") == [], "empty_scarKinds: reloaded draw matches and scarKinds stays []")

	# (b) Missing scarKinds key with scars = 2.
	_check(reloaded.erase("scarKinds"), "missing_scarKinds: removed scarKinds key")
	reloaded["scars"] = 2
	var t_miss: Texture2D = _draw_twice("missing_scarKinds", fac, idx, ["burn", "burn"])
	_check(t_miss == t_fb and not reloaded.has("scarKinds"), "missing_scarKinds: portrait matches fallback and key stays absent")

	# (c) Populated scarKinds: short ["burn"] with scars = 2, plus ordered multi-scar list.
	reloaded["scars"] = 2; reloaded["scarKinds"] = ["burn"]
	var t_short: Texture2D = _draw_twice("short_burn", fac, idx, _expected_scars(fac, ["burn"]))
	_check(t_short != null and reloaded.get("scarKinds") == ["burn"], "short_burn: stored scarKinds stays ['burn']")
	reloaded["scars"] = 3; reloaded["scarKinds"] = ["cut", "melt", "dark"]
	var t_ord: Texture2D = _draw_twice("ordered_scars", fac, idx, _expected_scars(fac, ["cut", "melt", "dark"]))
	_check(t_ord != null and reloaded.get("scarKinds") == ["cut", "melt", "dark"], "ordered_scars: stored scarKinds order stays untouched")

	# (d) Zero scars on active Hunter and fresh sector-2 successor.
	reloaded["scars"] = 0; reloaded["scarKinds"] = []
	var t_zero: Texture2D = _draw_twice("zero_scars", fac, idx, [])
	_check(t_zero == base_tex and reloaded.get("scarKinds") == [], "zero_scars: unscarred portrait and scarKinds stays []")
	_fresh(102)
	var first_fac: String = str(C.RUN["hunterAssign"][0])
	var _after: Array = C.hunterAfterBattle("win", true)
	C.W["rewardCfg"] = {"kind": "boss"}; C.afterBattle()
	var guard := 0
	while C.modal_d != null and guard < 60:
		guard += 1
		var acts: Array = C.screen_acts().filter(func(x: Array) -> bool: return int(x[2]) == 1)
		if acts.is_empty(): break
		C.act(str(acts[0][0]), acts[0][1])
	var succ: Dictionary = C.hunterRead()
	var sfac: String = str(succ["fac"])
	_check(sfac != first_fac and int(C.z0(succ.get("scars"))) == 0 and succ.get("scarKinds") == [], "successor: sector 2 Hunter starts unscarred")
	var snap_s: String = _snap()
	var t_succ: Texture2D = _draw_twice("successor", sfac, _portrait_idx(succ), [])
	var dos2: Control = ui._dossier()
	dos2.free()
	_check(t_succ != null and succ.get("scarKinds") == [] and _snap() == snap_s, "successor: builds and Dossier leave scarKinds []")

	ui.queue_free(); await process_frame; StaticCaches.clear_all()
	print("Hunter scar read-only: " + ("PASS" if fails == 0 else "FAIL (%d)" % fails))
	quit(0 if fails == 0 else 1)
