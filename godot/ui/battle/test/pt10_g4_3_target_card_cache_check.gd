extends SceneTree
## Issue 4957 (PT10 G4-3): Target card anchor layout cache verification.
## Proves exact rectangle parity with uncached placement across a seeded walk of hover,
## pin, pan/ship move, ghost keepout, hull boxes, UI scale, viewport resize, connected
## rescaled refresh, subpixel ranking/rounding boundaries, card text/size, pointer-over-card,
## and panel open/close transitions, with 0 searches at rest (including repeat _layout calls),
## <= 1 search per frame when an input changes, and clean leak-free teardown.
## Run: godot --headless --path godot --script res://ui/battle/test/pt10_g4_3_target_card_cache_check.gd

const Guard := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const HUD := preload("res://ui/battle/hud.gd")
const CommsBanner := preload("res://ui/battle/comms_banner.gd")
const HudModel := preload("res://ui/battle/hud_model.gd")
const TargetCard := preload("res://ui/battle/target_card.gd")
const ThreatWatch := preload("res://ui/battle/threat_watch.gd")
const BattlePlanCard := preload("res://ui/battle/battle_plan_card.gd")
const Deck := preload("res://ui/battle/test/deck_fleet_check.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const StaticCaches := preload("res://render/static_caches.gd")

const WINDOWS: Array[Vector2i] = [
	Vector2i(1920, 1080),
	Vector2i(2560, 1440),
	Vector2i(1280, 720),
	Vector2i(2560, 1080),
	Vector2i(3440, 1440),
]
const SCALES: Array[float] = [0.85, 1.0, 1.15, 1.3]
const LEGEND_ROWS := [
	["Nebula", "#b07cff", "Ships inside are harder to hit."],
	["Ion storm", "#2e8ff5", "Shields refill at half rate here."],
	["Asteroids", "#f28f3d", "Blocks line of fire."],
]

var passed := 0
var fails := 0


func _init() -> void:
	Guard.arm(self, "pt10_g4_3_target_card_cache_check")
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	if ok:
		passed += 1
	else:
		fails += 1
		print("FAIL: " + what)


func _frames(n := 2) -> void:
	for _i in n:
		await process_frame


func _secs(hp_mid := 25, lost_eng := false) -> Array:
	return [
		{"label": "PROW", "fraction": 1.0, "lost": false, "hp": 17, "max": 17},
		{"label": "MID", "fraction": clampf(float(hp_mid) / 40.0, 0.0, 1.0), "lost": hp_mid <= 0, "hp": hp_mid, "max": 40},
		{"label": "ENG", "fraction": 0.0 if lost_eng else 1.0, "lost": lost_eng, "hp": 0 if lost_eng else 14, "max": 14},
	]


func _feed(h: HUD) -> void:
	h.comms_still = true
	h.set_info({"foe_name": "Ashfall Hullbreakers", "foe_ships": 4, "heat": 2})
	h.set_command("Fire for effect", true)
	h.set_top(2, "Your turn (3 ready)", "Objective: break their fleet", "End ship (Space)", true, false, false, "Win: break fleet")
	var fleet: Array = []
	for i in 4:
		fleet.append({
			"id": "p%d" % i, "name": "Noon Kept %d" % i, "cls": "Cruiser", "code": "C14s_23",
			"hp": 56.0, "maxHp": 56.0, "shMax": 55.0, "shp": 43.0, "status": "Up",
			"sel": i == 0, "done": false, "flag": i == 0, "new": false, "danger": 1,
		})
	h.set_roster(fleet)
	var guns: Array = Deck.with_specs([
		{"i": 0, "name": "Oath lance", "arc": "F", "hit": 72, "kind": "lance", "range": 5, "distance": 4, "why": "", "ready": true, "dmg": 12, "cost": "free", "desc": "Lance"},
		{"i": 1, "name": "Flank battery", "arc": "P", "hit": 58, "kind": "battery", "range": 5, "distance": 4, "why": "", "ready": true, "dmg": 8, "cost": "free", "desc": "Battery"},
	])
	h.set_panel({
		"id": "p0", "name": "Noon Kept", "cls": "Cruiser", "side": "player", "flag": true,
		"hp": 56.0, "maxHp": 56.0, "sh": [12, 15, 20, 11], "shMax": 80.0, "shp": 73.0,
		"code": "C14s_23", "sections": _secs(), "stats": "", "captain": "Captain Ilsa Marr",
		"move": [3, 4], "arm": 20, "turns": 1, "tag": "ACTING", "danger": 1, "weapons": guns,
		"orders": [
			{"text": "Brace", "act": "brace", "on": true, "tip": "Brace."},
			{"text": "Turn left", "act": "rotl", "on": true},
			{"text": "Turn right", "act": "rotr", "on": true},
		],
	})
	h.set_target({})
	h.set_card({
		"name": "Noon Kept", "cls": "Cruiser", "flag": true, "tag": "ACTING", "more": "", "steps": [],
		"hint": "Pick a target.", "say": "", "planned": false, "cue": "", "aim": false, "teach": false,
		"buttons": [
			{"text": "End ship", "act": "end", "on": true, "big": true},
			{"text": "Next ship", "act": "next", "on": true, "big": true},
		],
	})
	h.set_phase("player", "", -1.0, {})
	h.add_log("Contact: Ashfall Hullbreakers on scanners.", "e")
	h.ledger.ensure_layout()


func _hover_info(variant: int, id := "e1") -> Dictionary:
	match variant % 5:
		0:
			return {"id": id, "name": "Ashfall Raider", "side": "enemy", "hunter": false,
				"hp": 40.0, "maxHp": 40.0, "shp": 12.0, "shMax": 20.0, "best_hit": 78, "no_shot": "", "verb": "Pin"}
		1:
			return {"id": id, "name": "Ashfall Raider", "side": "enemy", "hunter": false,
				"hp": 39.0, "maxHp": 40.0, "shp": 12.0, "shMax": 20.0, "best_hit": 78, "no_shot": "", "verb": "Pin"}
		2:
			return {"id": id, "name": "Meridian Sovereign Dreadnought", "side": "enemy", "hunter": true,
				"hp": 112.0, "maxHp": 240.0, "shp": 0.0, "shMax": 40.0, "best_hit": -1, "no_shot": "Out of range", "verb": "Pin"}
		3:
			return {"id": id, "verb": "Fire"}
		_:
			return {"id": id, "name": "Vigil", "side": "player", "hunter": false,
				"hp": 56.0, "maxHp": 56.0, "shp": 43.0, "shMax": 55.0, "best_hit": -1, "no_shot": "", "verb": "Inspect"}


func _pin_info(variant: int, id := "e0") -> Dictionary:
	var aimed := (variant % 3) != 1
	var called_sec := "mid" if (variant % 3) == 2 else ""
	var d := {
		"id": id,
		"name": "Glasswright Prism" if variant % 2 == 0 else "Ashfall Siege Breaker",
		"side": "enemy",
		"cls": "Cruiser",
		"code": "I8_37",
		"hunter": variant % 4 == 3,
		"hp": 37.0 - float((variant % 3) * 5),
		"maxHp": 71.0,
		"sh": [9, 4, 2, 4],
		"shp": 13.0,
		"shMax": 20.0,
		"arm": 20,
		"ev": 10,
		"sections": _secs(25 - (variant % 3) * 6, variant % 4 == 3),
		"quad": 0,
		"trait": "Hit each turn to prevent refill",
		"regen_tag": "+3/rd" if variant % 2 == 1 else "",
		"regen_tip": "Repairs 3 hull each round.",
		"hull_regen": 3 if variant % 2 == 1 else 0,
		"section_names": HudModel.section_names({"weapons": [{"arc": "F"}, {"arc": "P"}], "shMax": 20}),
		"called": {"sec": called_sec, "crit": 15, "aim": 10, "secs": [
			{"id": "prow", "ok": true}, {"id": "mid", "ok": true}, {"id": "eng", "ok": variant % 4 != 3}]},
		"can_call": true,
		"weapon_odds": [
			{"i": 0, "name": "Oath lance", "kind": "lance", "arc": "F", "ready_fire": true, "hit": 82, "dmg": 18, "shots": 1,
				"dmg_mult": 22, "why": "range 88, evasion -6 = 82%", "equation": "", "best": true, "sh_take": 5.0, "hl_take": 13.0,
				"sh_mark": &"full", "arm_mark": &"full", "sh_tip": "60% passes shield", "arm_tip": "armor cuts 5%"},
			{"i": 1, "name": "Flank battery", "kind": "battery", "arc": "P", "ready_fire": aimed, "hit": 68 if aimed else -1,
				"dmg": 16, "shots": 3, "dmg_mult": 8, "why": "range 74, evasion -6 = 68%", "equation": "", "best": false,
				"sh_take": 1.0, "hl_take": 15.0, "sh_mark": &"part", "arm_mark": &"stop", "sh_tip": "30% passes shield", "arm_tip": "armor cuts 28%"},
		],
		"bearing": 2,
		"hit": 82 if aimed else -1,
		"exp_shields": 6,
		"exp_hull": 28 if aimed else 0,
		"los_blocked": false,
		"los_text": "",
		"line": "",
		"defenses": "Armor 20%, evasion 10",
		"returns": {"wi": 0, "gun": "Prism lance", "hit": 62, "dmg": 18, "guns": 2} if aimed else {},
		"fire": {"verb": "Fire 2 guns"} if aimed else {},
	}
	return d


func _make_threat_specs() -> Dictionary:
	var api := API.new()
	var err := api.load_rules()
	_check(err == "", "loaded rules for threat pill and plan specs (%s)" % err)
	api.new_battle_scenario({
		"seed": 4957, "sector": 1, "admiral": "vex",
		"fleet": ["penitent", "harrow", "cathedral"],
		"fac": "eclipse", "enemies": ["d_boss", "d_jackal"],
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "boss",
	})
	var R = api.R
	R.B["cmdENext"] = null
	R.B["cmdEUsed"] = false
	R.B["round"] = 3
	R.bossCmdTick()
	var sel_id := str(R.caps("player")[0]["id"])
	return {
		"watch": ThreatWatch.read(R, sel_id, true),
		"plan": BattlePlanCard.spec_for(R, sel_id),
	}


# Independent pre-G4-3 uncached anchor calculation on a reference HUD (never touches h_cached).
func _independent_uncached_rects(h: HUD, pin_at: Vector2, hov_at: Vector2, pin_box: Rect2, hov_box: Rect2) -> Array[Rect2]:
	var tc: TargetCard = h.target_card
	if not tc.is_pinned() and tc.hover_data.is_empty():
		return [tc.pinned_rect(), tc.hover_rect()]
	h._sync_target_card_dock()
	var keep := h.wave_ghost_box()
	tc.keep_spot = keep
	var eff_hov_at := hov_at if (not tc.hover_data.is_empty() and hov_at.is_finite()) else tc.hover_anchor
	var eff_hov_box := hov_box if (not tc.hover_data.is_empty() and hov_at.is_finite() and hov_box.has_area()) else tc.hovered_ship_rect
	var panels := h._target_card_blockers()
	var vs := h.root.get_viewport_rect().size
	var margin := tc.px(10)
	var gap := tc.px(14)
	var area := Rect2(Vector2(margin, margin), vs - Vector2(margin * 2.0, margin * 2.0))
	var taken: Array = panels.duplicate()
	var pin_r := Rect2()
	if tc.pinned_card != null and tc.pinned_card.visible:
		var seat := tc._dock_position(tc.pinned_card.size)
		pin_r = Rect2(seat, tc.pinned_card.size)
		taken.append(pin_r)
	var hov_r := Rect2()
	if tc.hover_pill != null and tc.hover_pill.visible:
		var hr := tc._place_rect(tc.hover_pill.size, eff_hov_at, eff_hov_box, area, taken, gap)
		hov_r = Rect2(hr.position.round(), tc.hover_pill.size)
		if is_instance_valid(h.plates_root) and hov_r.has_area():
			var avoid := panels.duplicate()
			h.plates_root.append_hulls(avoid)
			if keep.has_area():
				avoid.append(keep)
			var bounds := Rect2(Vector2.ZERO, vs).grow(-h.s(10))
			var room := float(h.s(4))
			if pin_r.has_area():
				avoid.append(pin_r)
			if HUD._tip_cover(hov_r.grow(room), avoid) > 0.0:
				var at := HUD.clear_tip_position(hov_r.position, hov_r.size, bounds, avoid, room)
				if at.is_finite():
					hov_r = Rect2(at, tc.hover_pill.size)
	return [pin_r, hov_r]


func _check_budget(h: HUD, tc_before: TargetCard, s0: int, c0: int, u0: int, max_s: int, tag: String) -> void:
	var ds := h.target_card_anchor_searches - s0
	var dc := h.target_card.anchor_search_count if h.target_card != tc_before else h.target_card.anchor_search_count - c0
	var du := h.target_card_hull_searches - u0
	_check(ds <= max_s and dc <= max_s and du <= max_s,
		"%s: search budget <= %d (hud=%d card=%d hull=%d)" % [tag, max_s, ds, dc, du])


func _check_rest(h: HUD, pin_at: Vector2, hov_at: Vector2, pin_box: Rect2, hov_box: Rect2, tag: String) -> bool:
	var r_s0 := h.target_card_anchor_searches
	var r_r0 := h.target_card_anchor_recomputes
	var r_c0 := h.target_card.anchor_search_count
	var r_u0 := h.target_card_hull_searches
	for _rep in 3:
		h.update_target_card_anchors(pin_at, hov_at, pin_box, hov_box)
		h._layout()
	var ok := h.target_card_anchor_searches == r_s0 \
		and h.target_card_anchor_recomputes == r_r0 \
		and h.target_card.anchor_search_count == r_c0 \
		and h.target_card_hull_searches == r_u0
	_check(ok, "%s: 0 searches/recomputes at rest (s=%d r=%d c=%d u=%d)" % [
		tag,
		h.target_card_anchor_searches - r_s0,
		h.target_card_anchor_recomputes - r_r0,
		h.target_card.anchor_search_count - r_c0,
		h.target_card_hull_searches - r_u0])
	return ok


func _check_parity(h_cached: HUD, h_ref: HUD, pin_at: Vector2, hov_at: Vector2, pin_box: Rect2, hov_box: Rect2, tag: String) -> void:
	h_ref.invalidate_target_card_anchor_cache()
	h_ref._layout()
	h_ref.invalidate_target_card_anchor_cache()
	h_ref.update_target_card_anchors(pin_at, hov_at, pin_box, hov_box)
	var indep := _independent_uncached_rects(h_ref, pin_at, hov_at, pin_box, hov_box)
	var c_pin := h_cached.target_card.pinned_rect()
	var c_hov := h_cached.target_card.hover_rect()
	var r_pin := h_ref.target_card.pinned_rect()
	var r_hov := h_ref.target_card.hover_rect()
	_check(c_pin == r_pin and c_pin == indep[0],
		"%s: pinned rect parity (cached=%s ref=%s indep=%s)" % [tag, str(c_pin), str(r_pin), str(indep[0])])
	_check(c_hov == r_hov and c_hov == indep[1],
		"%s: hover rect parity (cached=%s ref=%s indep=%s)" % [tag, str(c_hov), str(r_hov), str(indep[1])])


func _sync_both(h_cached: HUD, h_ref: HUD, pin_at: Vector2, hov_at: Vector2, pin_box: Rect2, hov_box: Rect2,
		tag: String, expect_max_searches := 1) -> void:
	var tc0 := h_cached.target_card
	var s0 := h_cached.target_card_anchor_searches
	var c0 := tc0.anchor_search_count
	var u0 := h_cached.target_card_hull_searches
	h_cached.update_target_card_anchors(pin_at, hov_at, pin_box, hov_box)
	h_cached._layout()
	h_cached.update_target_card_anchors(pin_at, hov_at, pin_box, hov_box)
	_check_budget(h_cached, tc0, s0, c0, u0, expect_max_searches, tag)
	_check_parity(h_cached, h_ref, pin_at, hov_at, pin_box, hov_box, tag)
	_check_rest(h_cached, pin_at, hov_at, pin_box, hov_box, tag)


func _set_plate_box(h: HUD, id: String, r: Rect2) -> void:
	if r.has_area():
		h.plates_root.set_ship(id, r.get_center(), {"odds": -1, "spent": false, "disabled": false, "crippled": false}, false, 100.0, h.k, 0, r)
	else:
		h.plates_root.set_ship(id, Vector2.ZERO, {}, false, 100.0, h.k, 0)


func _standalone_uncached(tc: TargetCard, a: Vector2, box: Rect2, blockers: Array, vs: Vector2) -> Vector2:
	var margin := tc.px(10)
	var gap := tc.px(14)
	var area := Rect2(Vector2(margin, margin), vs - Vector2(margin * 2.0, margin * 2.0))
	return tc._place_rect(tc.hover_pill.size, a, box, area, blockers.duplicate(), gap).position.round()


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	root.content_scale_size = Vector2i.ZERO
	UiScale.set_player(1.0)
	await _frames(2)
	var orphans_before := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))

	var specs := _make_threat_specs()
	var watch_info: Dictionary = specs["watch"]
	var plan_spec: Dictionary = specs["plan"]

	var h_cached := HUD.new()
	var h_ref := HUD.new()
	root.add_child(h_cached)
	root.add_child(h_ref)
	await _frames(2)
	_feed(h_cached)
	_feed(h_ref)
	h_cached.set_plan(plan_spec)
	h_ref.set_plan(plan_spec)
	await _frames(1)

	# ---------------------------------------------------------------- 1. Seeded differential walk (80 steps)
	var rng := RandomNumberGenerator.new()
	rng.seed = 4957
	var st := {
		"use_rescaled": true,
		"pin_at": Vector2(1080.0, 390.0),
		"pin_box": Rect2(1030.0, 350.0, 100.0, 80.0),
		"hov_at": Vector2(1460.0, 290.0),
		"hov_box": Rect2(1410.0, 255.0, 100.0, 70.0),
		"pinned": false,
		"hovered": false,
		"pin_var": 0,
		"hov_var": 0,
		"pin_info": _pin_info(0, "e0"),
		"hov_info": _hover_info(0, "e1"),
		"playing_on": false,
		"bars_on": false,
	}
	var walk_rescaled := func(h: HUD) -> void:
		if not bool(st["use_rescaled"]):
			return
		var card: TargetCard = h.target_card
		var had_hov: bool = card != null and not card.hover_data.is_empty()
		if bool(st["pinned"]):
			var pinfo := st["pin_info"] as Dictionary
			h.set_target(pinfo)
			h.pin_target(pinfo, st["pin_at"] as Vector2, st["pin_box"] as Rect2)
		else:
			h.set_target({})
			h.unpin_target()
		h.set_playing(bool(st["playing_on"]))
		if had_hov and bool(st["hovered"]) and not bool(st["playing_on"]) and not bool(st["bars_on"]):
			h.set_hover_ship(st["hov_info"] as Dictionary, st["hov_at"] as Vector2, st["hov_box"] as Rect2)
	var cached_cb := walk_rescaled.bind(h_cached)
	var ref_cb := walk_rescaled.bind(h_ref)
	h_cached.rescaled.connect(cached_cb)
	h_ref.rescaled.connect(ref_cb)

	var log_on := false
	var legend_on := false
	var tip_on := false
	var watch_on := false
	var plan_on := false
	var deck_folded := false
	var range_mode := true
	var ghost_on := false
	var hull_on := false
	var restore_hover_next := false
	var hide_mode := 0
	var scale_idx := 1
	var win_idx := 0
	var cur_scale := SCALES[scale_idx]
	var cur_win := WINDOWS[win_idx]
	var total_steps := 80
	# Seeded shuffled bags guarantee every transition kind runs >= 3 times in random order.
	var rand_bag: Array[int] = []
	for _b in 4:
		var chunk: Array[int] = []
		for k_i in 16:
			chunk.append(k_i)
		for i in range(chunk.size() - 1, 0, -1):
			var j := rng.randi_range(0, i)
			var tmp := chunk[i]
			chunk[i] = chunk[j]
			chunk[j] = tmp
		rand_bag.append_array(chunk)
	var bag_pos := 0

	# Non-vacuous coverage counters across the 64 random steps (step >= 16) and full walk.
	var rand_vis_steps := 0
	var rand_hidden_steps := 0
	var rand_vis_recomputes := 0
	var rand_vis_rest_hits := 0
	var rand_vis_pan := 0
	var rand_vis_ghost := 0
	var rand_vis_hull := 0
	var rand_vis_panel := 0
	var rand_vis_scale_resize := 0
	var rand_vis_text_hover := 0
	var walk_ghost_moved := 0
	var walk_hull_moved := 0
	var walk_vis_moved := 0

	for step in total_steps:
		var kind := -1
		if step >= 16 and restore_hover_next:
			kind = -1
			restore_hover_next = false
		elif step < 16:
			kind = step
		else:
			kind = rand_bag[bag_pos % rand_bag.size()]
			bag_pos += 1
		var tag := "walk[%d kind=%d]" % [step, kind]
		var tc_before := h_cached.target_card
		var f0_s := h_cached.target_card_anchor_searches
		var f0_c := tc_before.anchor_search_count
		var f0_u := h_cached.target_card_hull_searches
		var f0_rec := h_cached.target_card_anchor_recomputes
		var prev_hov_r := tc_before.hover_rect()
		var settle_frames := 0

		match kind:
			-1:
				# Clear transient letterbox/playing and restore visible hover immediately.
				if bool(st["playing_on"]):
					st["playing_on"] = false
					h_cached.set_playing(false)
					h_ref.set_playing(false)
				if bool(st["bars_on"]):
					st["bars_on"] = false
					h_cached.letterbox(false)
					h_ref.letterbox(false)
				st["hovered"] = true
				st["hov_var"] = int(st["hov_var"]) + 1
				var hid_r := "e0" if (bool(st["pinned"]) and (int(st["hov_var"]) % 5) == 3) else "e1"
				var hinfo_r := _hover_info(int(st["hov_var"]), hid_r)
				st["hov_info"] = hinfo_r
				h_cached.set_hover_ship(hinfo_r, st["hov_at"] as Vector2, st["hov_box"] as Rect2)
				h_ref.set_hover_ship(hinfo_r, st["hov_at"] as Vector2, st["hov_box"] as Rect2)
			0:
				# Hover on / switch hover text & size (including same-width HP text change)
				st["hovered"] = true
				st["hov_var"] = int(st["hov_var"]) + 1
				var hid := "e0" if (bool(st["pinned"]) and (int(st["hov_var"]) % 5) == 3) else "e1"
				var hinfo := _hover_info(int(st["hov_var"]), hid)
				st["hov_info"] = hinfo
				h_cached.set_hover_ship(hinfo, st["hov_at"] as Vector2, st["hov_box"] as Rect2)
				h_ref.set_hover_ship(hinfo, st["hov_at"] as Vector2, st["hov_box"] as Rect2)
			1:
				# Pin on / switch pinned text, forecast, called shot, regen tag
				st["pinned"] = true
				st["hovered"] = false
				if step >= 16:
					restore_hover_next = true
				st["pin_var"] = int(st["pin_var"]) + 1
				var pinfo := _pin_info(int(st["pin_var"]), "e0")
				st["pin_info"] = pinfo
				h_cached.pin_target(pinfo, st["pin_at"] as Vector2, st["pin_box"] as Rect2)
				h_ref.pin_target(pinfo, st["pin_at"] as Vector2, st["pin_box"] as Rect2)
			2:
				# Hover while pinned (different ship)
				if not bool(st["pinned"]):
					st["pinned"] = true
					var p0 := _pin_info(int(st["pin_var"]), "e0")
					st["pin_info"] = p0
					h_cached.pin_target(p0, st["pin_at"] as Vector2, st["pin_box"] as Rect2)
					h_ref.pin_target(p0, st["pin_at"] as Vector2, st["pin_box"] as Rect2)
				st["hovered"] = true
				st["hov_var"] = int(st["hov_var"]) + 1
				var hinfo2 := _hover_info(int(st["hov_var"]) % 3, "e1")
				st["hov_info"] = hinfo2
				h_cached.set_hover_ship(hinfo2, st["hov_at"] as Vector2, st["hov_box"] as Rect2)
				h_ref.set_hover_ship(hinfo2, st["hov_at"] as Vector2, st["hov_box"] as Rect2)
			3:
				# Pan / move ships by whole pixels (>= 1 px)
				var dx := float(rng.randi_range(-90, 90))
				var dy := float(rng.randi_range(-60, 60))
				if dx == 0.0 and dy == 0.0:
					dx = 7.0
				var ha := st["hov_at"] as Vector2
				var pa := st["pin_at"] as Vector2
				ha = Vector2(clampf(ha.x + dx, 140.0, float(cur_win.x) - 140.0), clampf(ha.y + dy, 90.0, float(cur_win.y) - 180.0))
				pa = Vector2(clampf(pa.x - dx * 0.5, 140.0, float(cur_win.x) - 140.0), clampf(pa.y + dy * 0.5, 100.0, float(cur_win.y) - 200.0))
				st["hov_at"] = ha
				st["hov_box"] = Rect2(ha - Vector2(50.0, 35.0), Vector2(100.0, 70.0))
				st["pin_at"] = pa
				st["pin_box"] = Rect2(pa - Vector2(50.0, 40.0), Vector2(100.0, 80.0))
			4:
				# Ghost box placed directly over current hover pill so it forces movement
				ghost_on = not ghost_on
				var gm := {}
				if ghost_on:
					var pill := h_cached.target_card.hover_rect()
					var ha4 := st["hov_at"] as Vector2
					var g := pill.get_center() if pill.has_area() else Vector2(clampf(ha4.x - 40.0, 200.0, float(cur_win.x) - 200.0), clampf(ha4.y + 30.0, 140.0, float(cur_win.y) - 220.0))
					var half := Vector2(46.0, 34.0) * cur_scale
					gm = {"ghost": g, "ghost_box": Rect2(g - half, half * 2.0), "tag": "2 enemies bear", "lethal": false, "arcs": []}
				h_cached.set_wave_marks(gm)
				h_ref.set_wave_marks(gm)
			5:
				# Neighboring ship hull box directly over current hover pill (or cleared)
				hull_on = not hull_on
				var obs := Rect2()
				if hull_on and h_cached.target_card.hover_rect().has_area():
					var pill := h_cached.target_card.hover_rect()
					obs = Rect2(pill.get_center() - Vector2(18.0, 14.0), Vector2(36.0, 28.0))
				elif hull_on:
					var ha5 := st["hov_at"] as Vector2
					obs = Rect2(ha5 + Vector2(60.0, -40.0), Vector2(44.0, 32.0))
				_set_plate_box(h_cached, "hull_obs", obs)
				_set_plate_box(h_ref, "hull_obs", obs)
			6:
				# Toggle full battle log
				log_on = not log_on
				h_cached.toggle_log()
				h_ref.toggle_log()
				settle_frames = 1
			7:
				# Toggle terrain legend
				legend_on = not legend_on
				h_cached.legend_open = legend_on
				h_ref.legend_open = legend_on
				if legend_on:
					h_cached.set_legend("Relay", "Hold the relay.", LEGEND_ROWS)
					h_ref.set_legend("Relay", "Hold the relay.", LEGEND_ROWS)
				else:
					h_cached.set_legend("", "", [])
					h_ref.set_legend("", "", [])
				settle_frames = 2
			8:
				# Toggle teaching tipcard
				tip_on = not tip_on
				if tip_on:
					h_cached.show_tipcard("t1", "Flanking", "Rear hits gain damage.")
					h_ref.show_tipcard("t1", "Flanking", "Rear hits gain damage.")
				else:
					h_cached.hide_tipcard()
					h_ref.hide_tipcard()
				settle_frames = 2
			9:
				# Toggle threat watch pill
				watch_on = not watch_on
				var w := watch_info if watch_on else {}
				h_cached.set_watch(w)
				h_ref.set_watch(w)
				settle_frames = 1
			10:
				# Toggle battle plan card
				plan_on = not plan_on
				if plan_on:
					if not h_cached.plan_card.visible:
						h_cached._toggle_plan()
					if not h_ref.plan_card.visible:
						h_ref._toggle_plan()
					log_on = h_cached.log_open
				else:
					h_cached._close_plan()
					h_ref._close_plan()
				settle_frames = 1
			11:
				# Toggle deck collapse & range_deck mode
				deck_folded = not deck_folded
				range_mode = not range_mode if (step % 2 == 0) else range_mode
				h_cached.ledger.range_deck = range_mode
				h_ref.ledger.range_deck = range_mode
				h_cached.ledger.mark()
				h_ref.ledger.mark()
				h_cached.set_deck_collapsed(deck_folded)
				h_ref.set_deck_collapsed(deck_folded)
			12:
				# UI scale change (exercises _rebuild + connected rescaled refresh)
				scale_idx = (scale_idx + rng.randi_range(1, SCALES.size() - 1)) % SCALES.size()
				cur_scale = SCALES[scale_idx]
				UiScale.set_player(cur_scale)
				h_cached._rebuild()
				h_ref._rebuild()
				h_cached._resize_t = -1.0
				h_ref._resize_t = -1.0
				settle_frames = 2
			13:
				# Viewport resize (both scale-changing rebuild + rescaled and width-only resize)
				win_idx = (win_idx + rng.randi_range(1, WINDOWS.size() - 1)) % WINDOWS.size()
				cur_win = WINDOWS[win_idx]
				root.size = cur_win
				if absf(HUD.scale_for(Vector2(cur_win)) - h_cached.k) >= 0.004:
					var ha13 := st["hov_at"] as Vector2
					ha13 = Vector2(clampf(ha13.x, 140.0, float(cur_win.x) - 140.0), clampf(ha13.y, 90.0, float(cur_win.y) - 180.0))
					st["hov_at"] = ha13
					st["hov_box"] = Rect2(ha13 - Vector2(50.0, 35.0), Vector2(100.0, 70.0))
				h_cached._rebuild()
				h_ref._rebuild()
				h_cached._resize_t = -1.0
				h_ref._resize_t = -1.0
				settle_frames = 2
			14:
				# Transient playing / letterbox or clear hover/unpin (restored next step)
				var mode := hide_mode % 3
				hide_mode += 1
				if mode == 0:
					st["playing_on"] = true
					st["hovered"] = false
					restore_hover_next = true
					h_cached.set_playing(true)
					h_ref.set_playing(true)
				elif mode == 1:
					st["bars_on"] = true
					st["hovered"] = false
					restore_hover_next = true
					h_cached.letterbox(true)
					h_ref.letterbox(true)
				else:
					h_cached.clear_hover_ship()
					h_ref.clear_hover_ship()
					st["hovered"] = false
					restore_hover_next = true
					if step >= 16:
						h_cached.unpin_target()
						h_ref.unpin_target()
						st["pinned"] = false
			15:
				# Update pinned ship via set_target (re-layout pinned card with updated text/sections)
				if bool(st["pinned"]):
					st["pin_var"] = int(st["pin_var"]) + 1
					var upd := _pin_info(int(st["pin_var"]), "e0")
					st["pin_info"] = upd
					h_cached.set_target(upd)
					h_ref.set_target(upd)
					st["hovered"] = false
					restore_hover_next = true
				else:
					var ha15 := st["hov_at"] as Vector2
					ha15 = Vector2.ZERO if ha15 != Vector2.ZERO else Vector2(640.0, 360.0)
					st["hov_at"] = ha15
					st["hov_box"] = Rect2() if ha15 == Vector2.ZERO else Rect2(ha15 - Vector2(50.0, 35.0), Vector2(100.0, 70.0))

		var pin_at := st["pin_at"] as Vector2
		var hov_at := st["hov_at"] as Vector2
		var pin_box := st["pin_box"] as Rect2
		var hov_box := st["hov_box"] as Rect2

		# Frame 0: live battle -> hud order (projection first, then _layout, then repeat projection) must stay <= 1 across ALL counters.
		h_cached.update_target_card_anchors(pin_at, hov_at, pin_box, hov_box)
		h_cached._layout()
		h_cached.update_target_card_anchors(pin_at, hov_at, pin_box, hov_box)
		_check_budget(h_cached, tc_before, f0_s, f0_c, f0_u, 1, "%s f0" % tag)

		# Let Godot container layout settle on panel/rebuild steps, checking <= 1 on EACH frame.
		for sf in settle_frames:
			var sf_tc := h_cached.target_card
			var sf_s := h_cached.target_card_anchor_searches
			var sf_c := sf_tc.anchor_search_count
			var sf_u := h_cached.target_card_hull_searches
			await _frames(1)
			_check_budget(h_cached, sf_tc, sf_s, sf_c, sf_u, 1, "%s settle[%d]" % [tag, sf])

		_check_parity(h_cached, h_ref, pin_at, hov_at, pin_box, hov_box, tag)
		var rest_ok := _check_rest(h_cached, pin_at, hov_at, pin_box, hov_box, tag)

		var cur_hov_r := h_cached.target_card.hover_rect()
		var hov_vis := cur_hov_r.has_area()
		if hov_vis and prev_hov_r.has_area() and cur_hov_r != prev_hov_r:
			walk_vis_moved += 1
			if kind == 4:
				walk_ghost_moved += 1
			elif kind == 5:
				walk_hull_moved += 1
		if step >= 16:
			if hov_vis:
				rand_vis_steps += 1
				if h_cached.target_card_anchor_recomputes > f0_rec:
					rand_vis_recomputes += 1
				if rest_ok:
					rand_vis_rest_hits += 1
				if kind == 3: rand_vis_pan += 1
				elif kind == 4: rand_vis_ghost += 1
				elif kind == 5: rand_vis_hull += 1
				elif kind >= 6 and kind <= 11: rand_vis_panel += 1
				elif kind == 12 or kind == 13: rand_vis_scale_resize += 1
				elif kind == 0 or kind == 2 or kind == -1: rand_vis_text_hover += 1
			else:
				rand_hidden_steps += 1

	# Non-vacuous random-walk floors (guards against hidden-pill regressions).
	_check(rand_vis_steps >= 40, "random walk exercised visible hover pill >= 40/64 steps (got %d)" % rand_vis_steps)
	_check(rand_vis_recomputes >= 20, "random walk ran >= 20 visible-pill cache-miss recomputes (got %d)" % rand_vis_recomputes)
	_check(rand_vis_rest_hits >= 40, "random walk proved >= 40 visible-pill 0-search rest hits (got %d)" % rand_vis_rest_hits)
	_check(rand_vis_pan >= 3, "random walk exercised >= 3 visible-pill pan steps (got %d)" % rand_vis_pan)
	_check(rand_vis_ghost >= 3 and walk_ghost_moved >= 1,
		"walk exercised visible-pill ghost steps (%d) and forced ghost movement (%d)" % [rand_vis_ghost, walk_ghost_moved])
	_check(rand_vis_hull >= 3 and walk_hull_moved >= 1,
		"walk exercised visible-pill hull steps (%d) and forced hull movement (%d)" % [rand_vis_hull, walk_hull_moved])
	_check(rand_vis_panel >= 14, "random walk exercised >= 14 visible-pill panel/deck steps (got %d)" % rand_vis_panel)
	_check(rand_vis_scale_resize >= 5, "random walk exercised >= 5 visible-pill scale/resize steps (got %d)" % rand_vis_scale_resize)
	_check(rand_vis_text_hover >= 8, "random walk exercised >= 8 visible-pill hover/restore steps (got %d)" % rand_vis_text_hover)
	_check(rand_hidden_steps >= 4, "random walk also exercised >= 4 hidden-hover transitions (got %d)" % rand_hidden_steps)
	_check(walk_vis_moved >= 14, "walk genuinely moved visible hover pill >= 14 times (got %d)" % walk_vis_moved)

	h_cached.rescaled.disconnect(cached_cb)
	h_ref.rescaled.disconnect(ref_cb)

	# ---------------------------------------------------------------- 2. Connected rescaled -> _refresh_ui resize checks
	root.size = Vector2i(1920, 1080)
	UiScale.set_player(1.0)
	for h: HUD in [h_cached, h_ref]:
		h.reset_encounter()
		_feed(h)
		h._rebuild()
		h._resize_t = -1.0
	await _frames(2)

	# 2A: Live continuous scale-changing resize (8 frames of +80x45 at 60 fps, 1920x1080 -> 2560x1440)
	# calling update_target_card_anchors() BEFORE HUD._process(1.0 / 60.0) on each frame, with connected
	# battle._refresh_ui mirror (Astra R3 case: 0.12 s resize debounce expiring on frame 8 must stay <= 1 search).
	while Engine.get_process_frames() < 35:
		await _frames(1)
	var r2_hov_info := _hover_info(0, "e1")
	var r2_at_old := Vector2(1240.0, 360.0)
	var r2_box_old := Rect2(1190.0, 325.0, 100.0, 70.0)
	var r2_at_new := Vector2(1650.0, 480.0)
	var r2_box_new := Rect2(1600.0, 445.0, 100.0, 70.0)
	for h: HUD in [h_cached, h_ref]:
		h.set_hover_ship(r2_hov_info, r2_at_old, r2_box_old)
	_sync_both(h_cached, h_ref, Vector2.INF, r2_at_old, Rect2(), r2_box_old, "rescaled_hover_init", 0)

	var seen_live := {"cached": false, "ref": false}
	var live_at := {"at": r2_at_new, "box": r2_box_new}
	var refresh_hover_only := func(h: HUD, label: String) -> void:
		var card: TargetCard = h.target_card
		var live_hover: bool = card != null and str(card.hover_data.get("id", "")) == "e1"
		seen_live[label] = live_hover
		h.set_target({})
		h.unpin_target()
		h.set_playing(false)
		if live_hover:
			h.set_hover_ship(r2_hov_info, live_at["at"] as Vector2, live_at["box"] as Rect2)
	var cb_h_c := refresh_hover_only.bind(h_cached, "cached")
	var cb_h_r := refresh_hover_only.bind(h_ref, "ref")
	h_cached.rescaled.connect(cb_h_c)
	h_ref.rescaled.connect(cb_h_r)

	var tc_drag0 := h_cached.target_card
	var rebuilt_frames := 0
	for step_i in range(1, 9):
		var cur_vs := Vector2i(1920 + 80 * step_i, 1080 + 45 * step_i)
		var frac := float(step_i) / 8.0
		var at_i := r2_at_old.lerp(r2_at_new, frac)
		var box_i := Rect2(at_i - Vector2(50.0, 35.0), Vector2(100.0, 70.0))
		live_at["at"] = at_i
		live_at["box"] = box_i
		var f_s0 := h_cached.target_card_anchor_searches
		var f_u0 := h_cached.target_card_hull_searches
		var f_tc0 := h_cached.target_card
		var f_c0 := f_tc0.anchor_search_count
		root.size = cur_vs
		h_cached.update_target_card_anchors(Vector2.INF, at_i, Rect2(), box_i)
		h_cached._process(1.0 / 60.0)
		h_ref.update_target_card_anchors(Vector2.INF, at_i, Rect2(), box_i)
		h_ref._process(1.0 / 60.0)
		_check_budget(h_cached, f_tc0, f_s0, f_c0, f_u0, 1, "live_drag_resize[%d]" % step_i)
		if h_cached.target_card != f_tc0:
			rebuilt_frames += 1
	var settle_drag := 0
	while h_cached._built_vs != Vector2(2560, 1440) and settle_drag < 10:
		settle_drag += 1
		var f_s0 := h_cached.target_card_anchor_searches
		var f_u0 := h_cached.target_card_hull_searches
		var f_tc0 := h_cached.target_card
		var f_c0 := f_tc0.anchor_search_count
		h_cached.update_target_card_anchors(Vector2.INF, r2_at_new, Rect2(), r2_box_new)
		h_cached._process(1.0 / 60.0)
		_check_budget(h_cached, f_tc0, f_s0, f_c0, f_u0, 1, "live_drag_settle[%d]" % settle_drag)
		if h_cached.target_card != f_tc0:
			rebuilt_frames += 1
	if h_ref._built_vs != Vector2(2560, 1440):
		h_ref._rebuild()
		h_ref._resize_t = -1.0
	_check(h_cached.target_card != tc_drag0 and rebuilt_frames >= 1,
		"live continuous 8-frame resize triggered scale rebuild (%d)" % rebuilt_frames)
	_check(absf(h_cached.k - HUD.scale_for(Vector2(2560, 1440))) < 0.004,
		"live continuous resize settled HUD at 2560x1440 scale (k=%.3f)" % h_cached.k)
	_check(bool(seen_live["cached"]) and bool(seen_live["ref"]), "rescaled _refresh_ui sees live hover before unpin/restore")
	_check(h_cached.target_card.anchor_search_count == 1,
		"rebuilt target card ran exactly 1 search after live continuous resize (got %d)" % h_cached.target_card.anchor_search_count)
	_check_parity(h_cached, h_ref, Vector2.INF, r2_at_new, Rect2(), r2_box_new, "rescaled_hover_2560x1440")
	_check_rest(h_cached, Vector2.INF, r2_at_new, Rect2(), r2_box_new, "rescaled_hover_2560x1440")

	# Large-dt live order fallback (2560x1440 -> 1920x1080 with _process(0.20) right after projection): <= 1 search per frame.
	live_at["at"] = r2_at_old
	live_at["box"] = r2_box_old
	var dt_tc0 := h_cached.target_card
	var dt_s0 := h_cached.target_card_anchor_searches
	var dt_c0 := dt_tc0.anchor_search_count
	var dt_u0 := h_cached.target_card_hull_searches
	root.size = Vector2i(1920, 1080)
	h_cached.update_target_card_anchors(Vector2.INF, r2_at_old, Rect2(), r2_box_old)
	h_cached._process(0.20)
	_check_budget(h_cached, dt_tc0, dt_s0, dt_c0, dt_u0, 1, "live_large_dt_resize_f1")
	var dt_tc1 := h_cached.target_card
	var dt_s1 := h_cached.target_card_anchor_searches
	var dt_c1 := dt_tc1.anchor_search_count
	var dt_u1 := h_cached.target_card_hull_searches
	h_cached.update_target_card_anchors(Vector2.INF, r2_at_old, Rect2(), r2_box_old)
	h_cached._process(1.0 / 60.0)
	_check_budget(h_cached, dt_tc1, dt_s1, dt_c1, dt_u1, 1, "live_large_dt_resize_f2")
	_check(h_cached._built_vs == Vector2(1920, 1080) and h_cached.target_card != dt_tc0,
		"large-dt live resize finishes rebuild cleanly on next frame with <= 1 search per frame")
	h_ref._rebuild()
	h_ref._resize_t = -1.0
	_check_parity(h_cached, h_ref, Vector2.INF, r2_at_old, Rect2(), r2_box_old, "live_large_dt_resize")
	_check_rest(h_cached, Vector2.INF, r2_at_old, Rect2(), r2_box_old, "live_large_dt_resize")
	h_cached.rescaled.disconnect(cb_h_c)
	h_ref.rescaled.disconnect(cb_h_r)

	# 2B: Pinned + hovered + panels open, scale 1.0 -> 1.2 with connected rescaled refresh + _frame_planning pinned_rect check.
	root.size = Vector2i(1920, 1080)
	UiScale.set_player(1.0)
	for h: HUD in [h_cached, h_ref]:
		h.reset_encounter()
		_feed(h)
		h._rebuild()
		h._resize_t = -1.0
	await _frames(2)

	var p_base := Vector2(1100.0, 400.0)
	var pb_base := Rect2(1050.0, 360.0, 100.0, 80.0)
	var h_base := Vector2(1480.0, 280.0)
	var hb_base := Rect2(1430.0, 245.0, 100.0, 70.0)
	var p_info0 := _pin_info(0, "e0")
	var h_info0 := _hover_info(0, "e1")
	for h: HUD in [h_cached, h_ref]:
		h.toggle_log()
		h.legend_open = true
		h.set_legend("Relay", "Hold the relay.", LEGEND_ROWS)
		h.show_tipcard("t2", "Focus fire", "Concentrate guns on one target.")
		h.pin_target(p_info0, p_base, pb_base)
		h.set_hover_ship(h_info0, h_base, hb_base)
	await _frames(2)
	_sync_both(h_cached, h_ref, p_base, h_base, pb_base, hb_base, "rescaled_panels_base", 0)

	var pin_ready_in_rescaled := {"cached": false}
	var refresh_pin_hov := func(h: HUD, is_cached: bool) -> void:
		var card: TargetCard = h.target_card
		var live_hover: bool = card != null and str(card.hover_data.get("id", "")) == "e1"
		h.set_target(p_info0)
		h.pin_target(p_info0, p_base, pb_base)
		if live_hover:
			h.set_hover_ship(h_info0, h_base, hb_base)
		if is_cached:
			pin_ready_in_rescaled["cached"] = h.target_card.pinned_rect().has_area()
	var cb_p_c := refresh_pin_hov.bind(h_cached, true)
	var cb_p_r := refresh_pin_hov.bind(h_ref, false)
	h_cached.rescaled.connect(cb_p_c)
	h_ref.rescaled.connect(cb_p_r)

	var sc_s0 := h_cached.target_card_anchor_searches
	var sc_u0 := h_cached.target_card_hull_searches
	UiScale.set_player(1.2)
	h_cached._rebuild()
	h_ref._rebuild()
	h_cached._resize_t = -1.0
	h_ref._resize_t = -1.0
	h_cached.update_target_card_anchors(p_base, h_base, pb_base, hb_base)
	h_cached._layout()
	h_cached.update_target_card_anchors(p_base, h_base, pb_base, hb_base)
	_check(bool(pin_ready_in_rescaled["cached"]), "pinned_rect is seated inside rescaled for battle._frame_planning")
	_check(h_cached.target_card_anchor_searches - sc_s0 == 1
		and h_cached.target_card.anchor_search_count == 1
		and h_cached.target_card_hull_searches - sc_u0 <= 1,
		"scale rebuild with panels + rescaled refresh runs exactly 1 search (hud=%d card=%d hull=%d)" % [
			h_cached.target_card_anchor_searches - sc_s0,
			h_cached.target_card.anchor_search_count,
			h_cached.target_card_hull_searches - sc_u0])
	for sf in 2:
		var sf_tc := h_cached.target_card
		var sf_s := h_cached.target_card_anchor_searches
		var sf_c := sf_tc.anchor_search_count
		var sf_u := h_cached.target_card_hull_searches
		await _frames(1)
		_check_budget(h_cached, sf_tc, sf_s, sf_c, sf_u, 1, "rescaled_panels_settle[%d]" % sf)
	_check_parity(h_cached, h_ref, p_base, h_base, pb_base, hb_base, "rescaled_panels_1.2")
	_check_rest(h_cached, p_base, h_base, pb_base, hb_base, "rescaled_panels_1.2")
	h_cached.rescaled.disconnect(cb_p_c)
	h_ref.rescaled.disconnect(cb_p_r)

	# 2C: Same-height width-only viewport resize (k unchanged, live battle -> hud order): <= 1 search.
	var wr_tc := h_cached.target_card
	var wr_s0 := h_cached.target_card_anchor_searches
	var wr_c0 := wr_tc.anchor_search_count
	var wr_u0 := h_cached.target_card_hull_searches
	root.size = Vector2i(2560, 1080)
	h_cached.update_target_card_anchors(p_base, h_base, pb_base, hb_base)
	h_cached._rebuild()
	h_ref._rebuild()
	h_cached._resize_t = -1.0
	h_ref._resize_t = -1.0
	h_cached._layout()
	h_cached.update_target_card_anchors(p_base, h_base, pb_base, hb_base)
	_check_budget(h_cached, wr_tc, wr_s0, wr_c0, wr_u0, 1, "width_only_resize")
	_check(h_cached.target_card_anchor_searches - wr_s0 == 1,
		"width-only resize runs exactly 1 search (got %d)" % (h_cached.target_card_anchor_searches - wr_s0))
	_check_parity(h_cached, h_ref, p_base, h_base, pb_base, hb_base, "width_only_resize")
	_check_rest(h_cached, p_base, h_base, pb_base, hb_base, "width_only_resize")

	# 2D: Identical set_hover_ship restore runs 0 searches; same-width HP text edit invalidates once.
	var id_s0 := h_cached.target_card_anchor_searches
	var id_r0 := h_cached.target_card_anchor_recomputes
	h_cached.set_hover_ship(_hover_info(0, "e1"), h_base, hb_base)
	h_ref.set_hover_ship(_hover_info(0, "e1"), h_base, hb_base)
	_check(h_cached.target_card_anchor_searches == id_s0 and h_cached.target_card_anchor_recomputes == id_r0,
		"identical set_hover_ship restore runs 0 searches and 0 recomputes")
	h_cached.set_hover_ship(_hover_info(1, "e1"), h_base, hb_base)
	h_ref.set_hover_ship(_hover_info(1, "e1"), h_base, hb_base)
	_check(h_cached.target_card_anchor_recomputes == id_r0 + 1,
		"same-width HP text edit invalidates and recomputes once")
	_sync_both(h_cached, h_ref, p_base, h_base, pb_base, hb_base, "hp_text_edit", 0)

	# Pointer entering and exiting pinned_card toggles hover_pill visibility and invalidates cleanly.
	h_cached.target_card.pinned_card.mouse_entered.emit()
	h_ref.target_card.pinned_card.mouse_entered.emit()
	_sync_both(h_cached, h_ref, p_base, h_base, pb_base, hb_base, "pointer_enter_card", 0)
	_check(not h_cached.target_card.hover_rect().has_area(), "pointer over pinned card hides hover pill")
	h_cached.target_card.pinned_card.mouse_exited.emit()
	h_ref.target_card.pinned_card.mouse_exited.emit()
	_sync_both(h_cached, h_ref, p_base, h_base, pb_base, hb_base, "pointer_exit_card", 1)
	_check(h_cached.target_card.hover_rect().has_area(), "pointer leaving pinned card restores hover pill")

	# Direct target_card.set_scale_k invalidates HUD cache too.
	h_cached.target_card.set_scale_k(1.0)
	h_ref.target_card.set_scale_k(1.0)
	_sync_both(h_cached, h_ref, p_base, h_base, pb_base, hb_base, "direct_card_scale", 1)

	# 2E: Single-search idempotency with plan_card + watch + legend + tipcard across rebuild, deck toggle, and playing/letterbox exit.
	root.size = Vector2i(1920, 1080)
	UiScale.set_player(1.0)
	for h: HUD in [h_cached, h_ref]:
		h.reset_encounter()
		_feed(h)
		h.set_deck_collapsed(false)
		h.set_plan(plan_spec)
		h.set_watch(watch_info)
		h.legend_open = true
		h.set_legend("Relay", "Hold the relay.", LEGEND_ROWS)
		h.show_tipcard("t3", "Focus fire", "Concentrate guns on one target.")
		h._toggle_plan()
		h.pin_target(p_info0, p_base, pb_base)
		h.set_hover_ship(h_info0, h_base, hb_base)
		h._rebuild()
		h._resize_t = -1.0
	await _frames(2)
	_sync_both(h_cached, h_ref, p_base, h_base, pb_base, hb_base, "plan_watch_base", 0)

	# Scale rebuild (1.0 -> 1.3) with plan_card + watch + legend + tipcard + pinned + hovered stays <= 1 on frame 0.
	var pw_tc := h_cached.target_card
	var pw_s0 := h_cached.target_card_anchor_searches
	var pw_c0 := pw_tc.anchor_search_count
	var pw_u0 := h_cached.target_card_hull_searches
	UiScale.set_player(1.3)
	h_cached._rebuild()
	h_ref._rebuild()
	h_cached._resize_t = -1.0
	h_ref._resize_t = -1.0
	h_cached.update_target_card_anchors(p_base, h_base, pb_base, hb_base)
	h_cached._layout()
	h_cached.update_target_card_anchors(p_base, h_base, pb_base, hb_base)
	_check_budget(h_cached, pw_tc, pw_s0, pw_c0, pw_u0, 1, "plan_watch_rebuild_1.3")
	for sf in 2:
		var sf_tc := h_cached.target_card
		var sf_s := h_cached.target_card_anchor_searches
		var sf_c := sf_tc.anchor_search_count
		var sf_u := h_cached.target_card_hull_searches
		await _frames(1)
		_check_budget(h_cached, sf_tc, sf_s, sf_c, sf_u, 1, "plan_watch_rebuild_settle[%d]" % sf)
	_check_parity(h_cached, h_ref, p_base, h_base, pb_base, hb_base, "plan_watch_rebuild_1.3")
	_check_rest(h_cached, p_base, h_base, pb_base, hb_base, "plan_watch_rebuild_1.3")

	# Deck collapse + range_deck toggle with plan_card + pinned + hovered stays <= 1 across set_deck_collapsed + _layout.
	var dk_tc := h_cached.target_card
	var dk_s0 := h_cached.target_card_anchor_searches
	var dk_c0 := dk_tc.anchor_search_count
	var dk_u0 := h_cached.target_card_hull_searches
	for h: HUD in [h_cached, h_ref]:
		h.ledger.range_deck = false
		h.ledger.mark()
		h.set_deck_collapsed(true)
	h_cached.update_target_card_anchors(p_base, h_base, pb_base, hb_base)
	h_cached._layout()
	h_cached.update_target_card_anchors(p_base, h_base, pb_base, hb_base)
	_check_budget(h_cached, dk_tc, dk_s0, dk_c0, dk_u0, 1, "deck_range_toggle_plan")
	_check_parity(h_cached, h_ref, p_base, h_base, pb_base, hb_base, "deck_range_toggle_plan")
	_check_rest(h_cached, p_base, h_base, pb_base, hb_base, "deck_range_toggle_plan")

	# Exiting playing or letterbox then immediately restoring hover + live order stays <= 1 search.
	for mode_name: String in ["playing_exit_hover", "letterbox_exit_hover"]:
		for h: HUD in [h_cached, h_ref]:
			if mode_name == "playing_exit_hover":
				h.set_playing(true)
			else:
				h.letterbox(true)
		h_cached._layout()
		h_ref._layout()
		var ex_tc := h_cached.target_card
		var ex_s0 := h_cached.target_card_anchor_searches
		var ex_c0 := ex_tc.anchor_search_count
		var ex_u0 := h_cached.target_card_hull_searches
		for h: HUD in [h_cached, h_ref]:
			if mode_name == "playing_exit_hover":
				h.set_playing(false)
			else:
				h.letterbox(false)
			h.set_hover_ship(h_info0, h_base, hb_base)
		h_cached.update_target_card_anchors(p_base, h_base, pb_base, hb_base)
		h_cached._layout()
		h_cached.update_target_card_anchors(p_base, h_base, pb_base, hb_base)
		_check_budget(h_cached, ex_tc, ex_s0, ex_c0, ex_u0, 1, mode_name)
		_check_parity(h_cached, h_ref, p_base, h_base, pb_base, hb_base, mode_name)
		_check_rest(h_cached, p_base, h_base, pb_base, hb_base, mode_name)
	for h: HUD in [h_cached, h_ref]:
		h.set_deck_collapsed(false)

	# 2F: Real live battle -> hud order regressions (Astra R2 cases: fresh projection FIRST, then _layout).
	# 2F-a: Open and close Log while a comms message is fully visible (hovering a ship away from Log).
	root.size = Vector2i(1920, 1080)
	UiScale.set_player(1.0)
	var h_away := Vector2(540.0, 420.0)
	var hb_away := Rect2(490.0, 385.0, 100.0, 70.0)
	for h: HUD in [h_cached, h_ref]:
		h.reset_encounter()
		_feed(h)
		h.comms_still = true
		h._rebuild()
		h._resize_t = -1.0
	await _frames(2)
	for h: HUD in [h_cached, h_ref]:
		h.comms.clear()
		h.comms.enqueue(CommsBanner.Kind.HAIL, {"id": "adm", "name": "Admiral Roderic Vex"},
			"Hold formation and stay close now.")
		h._layout()
		h.comms._process(0.0)
		h.set_hover_ship(h_info0, h_away, hb_away)
	_sync_both(h_cached, h_ref, Vector2.INF, h_away, Rect2(), hb_away, "live_comms_base", 0)
	_check(h_cached.comms.is_visible_in_tree() and h_cached.comms.modulate.a > 0.5
		and h_cached.comms.get_global_rect().has_area(),
		"comms banner is fully visible before Log toggle")

	var lc_tc := h_cached.target_card
	var lc_s0 := h_cached.target_card_anchor_searches
	var lc_c0 := lc_tc.anchor_search_count
	var lc_u0 := h_cached.target_card_hull_searches
	h_cached.toggle_log()
	h_ref.toggle_log()
	_check(h_cached.log_panel.visible and h_cached.comms.visible,
		"before projection, toggle_log leaves both Log and comms visible")
	h_cached.update_target_card_anchors(Vector2.INF, h_away, Rect2(), hb_away)
	_check(not h_cached.comms.visible,
		"projection settles HUD panels and hides comms before first anchor search")
	h_cached._layout()
	h_cached.update_target_card_anchors(Vector2.INF, h_away, Rect2(), hb_away)
	_check_budget(h_cached, lc_tc, lc_s0, lc_c0, lc_u0, 1, "live_log_open_with_comms")
	_check(h_cached.target_card_anchor_searches - lc_s0 == 1
		and h_cached.target_card.anchor_search_count - lc_c0 == 1,
		"live Log-open with visible comms runs exactly 1 search (hud=%d card=%d)" % [
			h_cached.target_card_anchor_searches - lc_s0,
			h_cached.target_card.anchor_search_count - lc_c0])
	_check_parity(h_cached, h_ref, Vector2.INF, h_away, Rect2(), hb_away, "live_log_open_with_comms")
	_check_rest(h_cached, Vector2.INF, h_away, Rect2(), hb_away, "live_log_open_with_comms")

	var lo_tc := h_cached.target_card
	var lo_s0 := h_cached.target_card_anchor_searches
	var lo_c0 := lo_tc.anchor_search_count
	var lo_u0 := h_cached.target_card_hull_searches
	h_cached.toggle_log()
	h_ref.toggle_log()
	_check(not h_cached.log_panel.visible and not h_cached.comms.visible,
		"before projection, closing Log has not yet restored comms")
	h_cached.update_target_card_anchors(Vector2.INF, h_away, Rect2(), hb_away)
	_check(h_cached.comms.visible,
		"projection restores comms visibility before first anchor search")
	h_cached._layout()
	h_cached.update_target_card_anchors(Vector2.INF, h_away, Rect2(), hb_away)
	_check_budget(h_cached, lo_tc, lo_s0, lo_c0, lo_u0, 1, "live_log_close_with_comms")
	_check(h_cached.target_card_anchor_searches - lo_s0 == 1
		and h_cached.target_card.anchor_search_count - lo_c0 == 1,
		"live Log-close with comms runs exactly 1 search (hud=%d card=%d)" % [
			h_cached.target_card_anchor_searches - lo_s0,
			h_cached.target_card.anchor_search_count - lo_c0])
	_check_parity(h_cached, h_ref, Vector2.INF, h_away, Rect2(), hb_away, "live_log_close_with_comms")
	_check_rest(h_cached, Vector2.INF, h_away, Rect2(), hb_away, "live_log_close_with_comms")
	for h: HUD in [h_cached, h_ref]:
		h.comms.clear()

	# 2F-b: Width-only viewport resize with centered threat pill (live projection FIRST, then _rebuild/_layout).
	for h: HUD in [h_cached, h_ref]:
		h.set_watch(watch_info)
	_sync_both(h_cached, h_ref, Vector2.INF, h_away, Rect2(), hb_away, "live_watch_resize_base", 1)
	var w_before := h_cached.watch_rect()
	_check(w_before.has_area(), "centered threat pill is visible before width-only resize")
	var wt_tc := h_cached.target_card
	var wt_s0 := h_cached.target_card_anchor_searches
	var wt_c0 := wt_tc.anchor_search_count
	var wt_u0 := h_cached.target_card_hull_searches
	root.size = Vector2i(2560, 1080)
	_check(h_cached.watch_rect() == w_before,
		"before projection, threat pill still sits at its old width-centered rect")
	h_cached.update_target_card_anchors(Vector2.INF, h_away, Rect2(), hb_away)
	var w_after := h_cached.watch_rect()
	_check(w_after.has_area() and w_after.position.x > w_before.position.x,
		"projection re-centers threat pill before first anchor search (%s -> %s)" % [str(w_before), str(w_after)])
	h_cached._rebuild()
	h_ref._rebuild()
	h_cached._resize_t = -1.0
	h_ref._resize_t = -1.0
	h_cached._layout()
	h_cached.update_target_card_anchors(Vector2.INF, h_away, Rect2(), hb_away)
	_check(h_cached.watch_rect() == w_after,
		"threat pill stays put during _layout after projection settled it")
	_check_budget(h_cached, wt_tc, wt_s0, wt_c0, wt_u0, 1, "live_width_resize_threat_pill")
	_check(h_cached.target_card_anchor_searches - wt_s0 == 1
		and h_cached.target_card.anchor_search_count - wt_c0 == 1,
		"live width-only resize with threat pill runs exactly 1 search (hud=%d card=%d)" % [
			h_cached.target_card_anchor_searches - wt_s0,
			h_cached.target_card.anchor_search_count - wt_c0])
	_check_parity(h_cached, h_ref, Vector2.INF, h_away, Rect2(), hb_away, "live_width_resize_threat_pill")
	_check_rest(h_cached, Vector2.INF, h_away, Rect2(), hb_away, "live_width_resize_threat_pill")
	root.size = Vector2i(1920, 1080)
	for h: HUD in [h_cached, h_ref]:
		h.set_watch({})
		h._rebuild()
		h._resize_t = -1.0

	# ---------------------------------------------------------------- 3. Subpixel ranking/rounding & hull edge safety
	# 3A: Astra exact subpixel ranking-flip case (x=800, y=419.9 -> 420.1, centered 100x70.5 box, 320x38 pill, no blockers).
	var tc_sub := TargetCard.new()
	var tc_ref := TargetCard.new()
	root.add_child(tc_sub)
	root.add_child(tc_ref)
	await _frames(1)
	tc_sub.k = 1.0
	tc_ref.k = 1.0
	tc_sub.set_hover_ship(_hover_info(0, "e1"), Vector2(800.0, 419.9), Rect2(750.0, 384.65, 100.0, 70.5), false)
	tc_ref.set_hover_ship(_hover_info(0, "e1"), Vector2(800.0, 419.9), Rect2(750.0, 384.65, 100.0, 70.5), false)
	tc_sub.hover_pill.size = Vector2(320.0, 38.0)
	tc_ref.hover_pill.size = Vector2(320.0, 38.0)
	var astra_vs := Vector2(1920.0, 1080.0)
	var astra_a1 := Vector2(800.0, 419.9)
	var astra_b1 := Rect2(750.0, 384.65, 100.0, 70.5)
	var astra_a2 := Vector2(800.0, 420.1)
	var astra_b2 := Rect2(750.0, 384.85, 100.0, 70.5)
	tc_sub.update_anchors(Vector2.INF, astra_a1, [], astra_vs, Rect2(), astra_b1)
	_check(tc_sub.hover_pill.position == Vector2(640.0, 323.0),
		"Astra case y=419.9 seats at (640,323) (got %s)" % str(tc_sub.hover_pill.position))
	var as_c0 := tc_sub.anchor_search_count
	for _i in 3:
		tc_sub.update_anchors(Vector2.INF, astra_a1, [], astra_vs, Rect2(), astra_b1)
	_check(tc_sub.anchor_search_count == as_c0, "Astra case y=419.9 runs 0 searches when stationary")
	tc_sub.update_anchors(Vector2.INF, astra_a2, [], astra_vs, Rect2(), astra_b2)
	_check(tc_sub.anchor_search_count == as_c0 + 1, "Astra case y=419.9->420.1 revalidates once")
	_check(tc_sub.hover_pill.position == Vector2(640.0, 479.0),
		"Astra case y=420.1 flips to (640,479) matching uncached (got %s)" % str(tc_sub.hover_pill.position))
	var as_c1 := tc_sub.anchor_search_count
	for _i in 3:
		tc_sub.update_anchors(Vector2.INF, astra_a2, [], astra_vs, Rect2(), astra_b2)
	_check(tc_sub.anchor_search_count == as_c1, "Astra case y=420.1 runs 0 searches when stationary")

	# 3B: Artoo tall-keepout subpixel flip (vs=800x800, sz=100x50, box=350,200,100,400, a=(399.8,400)->(400.2,400)).
	tc_sub.hover_pill.size = Vector2(100.0, 50.0)
	var art_vs := Vector2(800.0, 800.0)
	var art_box := Rect2(350.0, 200.0, 100.0, 400.0)
	var art_a1 := Vector2(399.8, 400.0)
	var art_a2 := Vector2(400.2, 400.0)
	tc_sub.update_anchors(Vector2.INF, art_a1, [], art_vs, Rect2(), art_box)
	_check(tc_sub.hover_pill.position == Vector2(226.0, 375.0),
		"Artoo case x=399.8 seats left at (226,375) (got %s)" % str(tc_sub.hover_pill.position))
	var ar_c0 := tc_sub.anchor_search_count
	tc_sub.update_anchors(Vector2.INF, art_a1, [], art_vs, Rect2(), art_box)
	_check(tc_sub.anchor_search_count == ar_c0, "Artoo case x=399.8 runs 0 searches when stationary")
	tc_sub.update_anchors(Vector2.INF, art_a2, [], art_vs, Rect2(), art_box)
	_check(tc_sub.hover_pill.position == Vector2(474.0, 375.0),
		"Artoo case x=400.2 flips right to (474,375) matching uncached (got %s)" % str(tc_sub.hover_pill.position))
	var ar_c1 := tc_sub.anchor_search_count
	tc_sub.update_anchors(Vector2.INF, art_a2, [], art_vs, Rect2(), art_box)
	_check(tc_sub.anchor_search_count == ar_c1, "Artoo case x=400.2 runs 0 searches when stationary")

	# 3C: Odd-width pill rounding (sz=201x38, a.x=959.9->960.2 crosses half-pixel in a.x - sz.x*0.5).
	tc_sub.hover_pill.size = Vector2(201.0, 38.0)
	tc_ref.hover_pill.size = Vector2(201.0, 38.0)
	var odd_box := Rect2(910.0, 385.0, 100.0, 70.0)
	tc_sub.update_anchors(Vector2.INF, Vector2(959.9, 420.0), [], astra_vs, Rect2(), odd_box)
	var odd_p1 := tc_sub.hover_pill.position
	_check(odd_p1 == _standalone_uncached(tc_ref, Vector2(959.9, 420.0), odd_box, [], astra_vs),
		"odd-width pill x=959.9 matches uncached (%s)" % str(odd_p1))
	tc_sub.update_anchors(Vector2.INF, Vector2(960.2, 420.0), [], astra_vs, Rect2(), odd_box)
	var odd_p2 := tc_sub.hover_pill.position
	var odd_ref2 := _standalone_uncached(tc_ref, Vector2(960.2, 420.0), odd_box, [], astra_vs)
	_check(odd_p2 == odd_ref2 and odd_p2.x == odd_p1.x + 1.0,
		"odd-width pill x=960.2 shifts +1 px matching uncached (p1=%s p2=%s ref=%s)" % [str(odd_p1), str(odd_p2), str(odd_ref2)])

	# 3D: Crowded flush-grid fallback (0 searches stationary, exact uncached parity on subpixel shift).
	tc_sub.hover_pill.size = Vector2(180.0, 40.0)
	tc_ref.hover_pill.size = Vector2(180.0, 40.0)
	var crowd_vs := Vector2(400.0, 260.0)
	var crowd_blocks: Array = [Rect2(0.0, 0.0, 400.0, 82.0), Rect2(0.0, 178.0, 400.0, 82.0)]
	var crowd_box := Rect2(150.0, 95.0, 100.0, 70.0)
	tc_sub.update_anchors(Vector2.INF, Vector2(200.0, 130.0), crowd_blocks, crowd_vs, Rect2(), crowd_box)
	var cr_c0 := tc_sub.anchor_search_count
	for _i in 3:
		tc_sub.update_anchors(Vector2.INF, Vector2(200.0, 130.0), crowd_blocks, crowd_vs, Rect2(), crowd_box)
	_check(tc_sub.anchor_search_count == cr_c0, "crowded grid fallback runs 0 searches when stationary")
	tc_sub.update_anchors(Vector2.INF, Vector2(200.2, 130.2), crowd_blocks, crowd_vs, Rect2(), crowd_box)
	var crowd_got := tc_sub.hover_pill.position
	var crowd_ref := _standalone_uncached(tc_ref, Vector2(200.2, 130.2), crowd_box, crowd_blocks, crowd_vs)
	_check(crowd_got == crowd_ref, "crowded grid fallback subpixel shift matches uncached (%s vs %s)" % [str(crowd_got), str(crowd_ref)])
	tc_sub.free()
	tc_ref.free()

	# 3E: Full-HUD Astra flip, safe subpixel sway (0 searches + exact parity), 1 px move, and hull edge safety.
	root.size = Vector2i(1920, 1080)
	UiScale.set_player(1.0)
	for h: HUD in [h_cached, h_ref]:
		h.reset_encounter()
		_feed(h)
		h._rebuild()
		h._resize_t = -1.0
	await _frames(2)

	for h: HUD in [h_cached, h_ref]:
		h.set_hover_ship(_hover_info(0, "e1"), astra_a1, astra_b1)
	_sync_both(h_cached, h_ref, Vector2.INF, astra_a1, Rect2(), astra_b1, "hud_astra_419.9", 0)
	_check(h_cached.target_card.hover_rect().position.y < astra_a1.y, "full HUD Astra y=419.9 seats above ship")
	_sync_both(h_cached, h_ref, Vector2.INF, astra_a2, Rect2(), astra_b2, "hud_astra_420.1", 1)
	_check(h_cached.target_card.hover_rect().position.y > astra_a2.y, "full HUD Astra y=420.1 flips below ship")

	# Off-screen Vector2.ZERO anchor parity and 0-search rest.
	for h: HUD in [h_cached, h_ref]:
		h.set_hover_ship(_hover_info(0, "e1"), Vector2.ZERO, Rect2())
	_sync_both(h_cached, h_ref, Vector2.INF, Vector2.ZERO, Rect2(), Rect2(), "offscreen_zero_anchor", 0)

	# Safe subpixel sway away from a tie (asymmetric ship_box gives > 9 px rank margin): 0 searches + exact parity.
	var frac_at := Vector2(960.1, 420.1)
	var frac_box := Rect2(910.1, 395.1, 100.1, 70.1)
	for h: HUD in [h_cached, h_ref]:
		h.set_hover_ship(_hover_info(0, "e1"), frac_at, frac_box)
	_sync_both(h_cached, h_ref, Vector2.INF, frac_at, Rect2(), frac_box, "frac_init", 0)

	var sway_at := Vector2(960.22, 420.22)
	var sway_box := Rect2(910.22, 395.22, 100.1, 70.1)
	var sw_s0 := h_cached.target_card_anchor_searches
	var sw_c0 := h_cached.target_card.anchor_search_count
	h_cached.update_target_card_anchors(Vector2.INF, sway_at, Rect2(), sway_box)
	h_cached._layout()
	_check(h_cached.target_card_anchor_searches == sw_s0 and h_cached.target_card.anchor_search_count == sw_c0,
		"safe subpixel sway away from tie runs 0 searches")
	_check_parity(h_cached, h_ref, Vector2.INF, sway_at, Rect2(), sway_box, "safe_subpixel_sway")
	_check(not h_cached.target_card.hover_rect().intersects(sway_box),
		"cached pill stays clear of real ship_box during subpixel sway")

	# Exact 1-pixel move MUST invalidate and match uncached parity (never loosen pixel rounding).
	var move1_at := Vector2(961.1, 420.1)
	var move1_box := Rect2(911.1, 395.1, 100.1, 70.1)
	var m1_s0 := h_cached.target_card_anchor_searches
	h_cached.update_target_card_anchors(Vector2.INF, move1_at, Rect2(), move1_box)
	_check(h_cached.target_card_anchor_searches == m1_s0 + 1, "1 px ship move triggers exactly 1 search")
	_sync_both(h_cached, h_ref, Vector2.INF, move1_at, Rect2(), move1_box, "move_1px", 0)

	# 3F: Hull box crossing an integer edge invalidates and runs clear_tip_position without re-running _place_rect.
	var base_pill := h_cached.target_card.hover_rect()
	var room := float(h_cached.s(4))
	var near_clear := Rect2(base_pill.end.x + room + 0.2, base_pill.position.y, 40.0, base_pill.size.y)
	_set_plate_box(h_cached, "edge_hull", near_clear)
	_set_plate_box(h_ref, "edge_hull", near_clear)
	_sync_both(h_cached, h_ref, Vector2.INF, move1_at, Rect2(), move1_box, "hull_just_clear", 0)
	_check(h_cached.target_card.hover_rect() == base_pill, "hull just outside room leaves pill at base seat")

	var nudged_in := Rect2(base_pill.end.x + room - 0.2, base_pill.position.y, 40.0, base_pill.size.y)
	var card_s0 := h_cached.target_card.anchor_search_count
	var hull_u0 := h_cached.target_card_hull_searches
	_set_plate_box(h_cached, "edge_hull", nudged_in)
	_set_plate_box(h_ref, "edge_hull", nudged_in)
	_sync_both(h_cached, h_ref, Vector2.INF, move1_at, Rect2(), move1_box, "hull_nudged_in", 1)
	var shifted_pill := h_cached.target_card.hover_rect()
	_check(shifted_pill.has_area() and not shifted_pill.grow(room).intersects(nudged_in),
		"hull crossing integer edge invalidates cache and clears pill (%s vs %s)" % [str(shifted_pill), str(nudged_in)])
	_check(h_cached.target_card.anchor_search_count == card_s0
		and h_cached.target_card_hull_searches == hull_u0 + 1,
		"hull-only move reuses base placement (0 _place_rect, 1 hull search)")

	# Removing hull restores exact base seat with 0 searches across all counters.
	var clear_s0 := h_cached.target_card_anchor_searches
	var clear_u0 := h_cached.target_card_hull_searches
	_set_plate_box(h_cached, "edge_hull", Rect2())
	_set_plate_box(h_ref, "edge_hull", Rect2())
	_sync_both(h_cached, h_ref, Vector2.INF, move1_at, Rect2(), move1_box, "hull_removed", 0)
	_check(h_cached.target_card.hover_rect() == base_pill
		and h_cached.target_card_anchor_searches == clear_s0
		and h_cached.target_card_hull_searches == clear_u0,
		"removing hull restores base seat with 0 searches")

	# ---------------------------------------------------------------- 4. Reset encounter invalidation
	h_cached.reset_encounter()
	h_ref.reset_encounter()
	_feed(h_cached)
	_feed(h_ref)
	var re_s0 := h_cached.target_card_anchor_searches
	h_cached.set_hover_ship(_hover_info(0, "e1"), move1_at, move1_box)
	h_ref.set_hover_ship(_hover_info(0, "e1"), move1_at, move1_box)
	_check(h_cached.target_card_anchor_searches == re_s0 + 1, "re-hovering after reset_encounter recomputes once")
	_sync_both(h_cached, h_ref, Vector2.INF, move1_at, Rect2(), move1_box, "after_reset_encounter", 0)

	# ---------------------------------------------------------------- 5. Standalone TargetCard.update_anchors cache
	var tc := TargetCard.new()
	root.add_child(tc)
	await _frames(1)
	var tc_vs := Vector2(1920.0, 1080.0)
	var tc_blocks: Array = [Rect2(0.0, 0.0, 300.0, 180.0), Rect2(0.0, 880.0, 1920.0, 200.0)]
	tc.set_hover_ship(_hover_info(0, "e1"), Vector2(800.0, 400.0), Rect2(760.0, 365.0, 80.0, 70.0))
	tc.update_anchors(Vector2.INF, Vector2(800.0, 400.0), tc_blocks, tc_vs, Rect2(), Rect2(760.0, 365.0, 80.0, 70.0))
	var tc_s0 := tc.anchor_search_count
	for _i in 4:
		tc.update_anchors(Vector2.INF, Vector2(800.0, 400.0), tc_blocks, tc_vs, Rect2(), Rect2(760.0, 365.0, 80.0, 70.0))
	_check(tc.anchor_search_count == tc_s0, "standalone TargetCard.update_anchors runs 0 searches at rest")
	tc.update_anchors(Vector2.INF, Vector2(801.0, 400.0), tc_blocks, tc_vs, Rect2(), Rect2(761.0, 365.0, 80.0, 70.0))
	_check(tc.anchor_search_count == tc_s0 + 1, "standalone TargetCard.update_anchors runs 1 search on 1 px move")
	tc.free()

	# ---------------------------------------------------------------- 6. Clean teardown (zero ObjectDB leaks)
	UiScale.set_player(1.0)
	root.size = Vector2i(1920, 1080)
	await _frames(3)
	h_cached.free()
	h_ref.free()
	await _frames(2)
	StaticCaches.clear_all()
	var orphans_after := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	_check(orphans_after <= orphans_before,
		"clean node teardown leaves no orphan nodes (before=%d after=%d)" % [orphans_before, orphans_after])

	print("pt10_g4_3_target_card_cache_check: %d passed, %d failed" % [passed, fails])
	quit(1 if fails > 0 else 0)
