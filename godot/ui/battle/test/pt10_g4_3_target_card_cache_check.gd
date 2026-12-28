extends SceneTree
## Issue 4957 (PT10 G4-3): Target card anchor layout cache verification.
## Proves exact rectangle parity with uncached placement across a seeded walk of hover,
## pin, pan/ship move, ghost keepout, hull boxes, UI scale, viewport resize, card text/size,
## pointer-over-card, and panel open/close transitions, with 0 searches at rest (including
## repeat _layout calls), <= 1 search when an input changes, and clean leak-free teardown.
## Run: godot --headless --path godot --script res://ui/battle/test/pt10_g4_3_target_card_cache_check.gd

const Guard := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const HUD := preload("res://ui/battle/hud.gd")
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


func _sync_both(h_cached: HUD, h_ref: HUD, pin_at: Vector2, hov_at: Vector2, pin_box: Rect2, hov_box: Rect2,
		tag: String, expect_max_searches := 1) -> void:
	var s0 := h_cached.target_card_anchor_searches
	h_cached._layout()
	h_cached.update_target_card_anchors(pin_at, hov_at, pin_box, hov_box)
	h_cached._layout()
	var d_searches := h_cached.target_card_anchor_searches - s0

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
	_check(d_searches <= expect_max_searches,
		"%s: search budget <= %d (got %d)" % [tag, expect_max_searches, d_searches])

	# Resting frame check: repeat _layout and repeat anchor updates must run 0 searches and 0 recomputes.
	var rest_s0 := h_cached.target_card_anchor_searches
	var rest_r0 := h_cached.target_card_anchor_recomputes
	var rest_c0 := h_cached.target_card.anchor_search_count
	for _rep in 3:
		h_cached._layout()
		h_cached.update_target_card_anchors(pin_at, hov_at, pin_box, hov_box)
	_check(h_cached.target_card_anchor_searches == rest_s0
		and h_cached.target_card_anchor_recomputes == rest_r0
		and h_cached.target_card.anchor_search_count == rest_c0,
		"%s: 0 searches and 0 recomputes at rest (searches=%d recomputes=%d card=%d)" % [
			tag,
			h_cached.target_card_anchor_searches - rest_s0,
			h_cached.target_card_anchor_recomputes - rest_r0,
			h_cached.target_card.anchor_search_count - rest_c0])


func _set_plate_box(h: HUD, id: String, r: Rect2) -> void:
	if r.has_area():
		h.plates_root.set_ship(id, r.get_center(), {"odds": -1, "spent": false, "disabled": false, "crippled": false}, false, 100.0, h.k, 0, r)
	else:
		h.plates_root.set_ship(id, Vector2.ZERO, {}, false, 100.0, h.k, 0)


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
	var pin_at := Vector2(1080.0, 390.0)
	var pin_box := Rect2(1030.0, 350.0, 100.0, 80.0)
	var hov_at := Vector2(1460.0, 290.0)
	var hov_box := Rect2(1410.0, 255.0, 100.0, 70.0)
	var pinned := false
	var hovered := false
	var pin_var := 0
	var hov_var := 0
	var log_on := false
	var legend_on := false
	var tip_on := false
	var watch_on := false
	var plan_on := false
	var deck_folded := false
	var range_mode := true
	var ghost_on := false
	var hull_on := false
	var playing_on := false
	var bars_on := false
	var cur_scale := 1.0
	var cur_win := Vector2i(1920, 1080)
	var total_steps := 80

	for step in total_steps:
		var kind := step if step < 16 else rng.randi_range(0, 15)
		var tag := "walk[%d kind=%d]" % [step, kind]
		var step_s0 := h_cached.target_card_anchor_searches
		var is_rebuild_with_panels := false
		match kind:
			0:
				# Hover on / switch hover text & size (including same-width HP text change)
				hovered = true
				hov_var += 1
				var hid := "e0" if (pinned and (hov_var % 5) == 3) else "e1"
				var hinfo := _hover_info(hov_var, hid)
				h_cached.set_hover_ship(hinfo, hov_at, hov_box)
				h_ref.set_hover_ship(hinfo, hov_at, hov_box)
			1:
				# Pin on / switch pinned text, forecast, called shot, regen tag
				pinned = true
				hovered = false
				pin_var += 1
				var pinfo := _pin_info(pin_var, "e0")
				h_cached.pin_target(pinfo, pin_at, pin_box)
				h_ref.pin_target(pinfo, pin_at, pin_box)
			2:
				# Hover while pinned (different ship)
				if not pinned:
					pinned = true
					var p0 := _pin_info(pin_var, "e0")
					h_cached.pin_target(p0, pin_at, pin_box)
					h_ref.pin_target(p0, pin_at, pin_box)
					step_s0 = h_cached.target_card_anchor_searches
				hovered = true
				hov_var += 1
				var hinfo2 := _hover_info(hov_var % 3, "e1")
				h_cached.set_hover_ship(hinfo2, hov_at, hov_box)
				h_ref.set_hover_ship(hinfo2, hov_at, hov_box)
			3:
				# Pan / move ships by whole pixels (>= 1 px)
				var dx := float(rng.randi_range(-90, 90))
				var dy := float(rng.randi_range(-60, 60))
				if dx == 0.0 and dy == 0.0:
					dx = 7.0
				hov_at = Vector2(clampf(hov_at.x + dx, 120.0, float(cur_win.x) - 120.0), clampf(hov_at.y + dy, 90.0, float(cur_win.y) - 180.0))
				hov_box = Rect2(hov_at - Vector2(50.0, 35.0), Vector2(100.0, 70.0))
				pin_at = Vector2(clampf(pin_at.x - dx * 0.5, 140.0, float(cur_win.x) - 140.0), clampf(pin_at.y + dy * 0.5, 100.0, float(cur_win.y) - 200.0))
				pin_box = Rect2(pin_at - Vector2(50.0, 40.0), Vector2(100.0, 80.0))
			4:
				# Ghost box (planned move) on/move/off
				ghost_on = not ghost_on
				var gm := {}
				if ghost_on:
					var g := Vector2(clampf(hov_at.x - 40.0, 200.0, float(cur_win.x) - 200.0), clampf(hov_at.y + 30.0, 140.0, float(cur_win.y) - 220.0))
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
					obs = Rect2(hov_at + Vector2(60.0, -40.0), Vector2(44.0, 32.0))
				_set_plate_box(h_cached, "hull_obs", obs)
				_set_plate_box(h_ref, "hull_obs", obs)
			6:
				# Toggle full battle log
				log_on = not log_on
				h_cached.toggle_log()
				h_ref.toggle_log()
				await _frames(1)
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
				var leg_f1 := h_cached.target_card_anchor_searches
				await _frames(1)
				_check(h_cached.target_card_anchor_searches - leg_f1 <= 1, "%s: legend frame 1 <= 1 search" % tag)
				step_s0 = h_cached.target_card_anchor_searches
				await _frames(1)
			8:
				# Toggle teaching tipcard
				tip_on = not tip_on
				if tip_on:
					h_cached.show_tipcard("t1", "Flanking", "Rear hits gain damage.")
					h_ref.show_tipcard("t1", "Flanking", "Rear hits gain damage.")
				else:
					h_cached.hide_tipcard()
					h_ref.hide_tipcard()
				var tip_f1 := h_cached.target_card_anchor_searches
				await _frames(1)
				_check(h_cached.target_card_anchor_searches - tip_f1 <= 1, "%s: tipcard frame 1 <= 1 search" % tag)
				step_s0 = h_cached.target_card_anchor_searches
				await _frames(1)
			9:
				# Toggle threat watch pill
				watch_on = not watch_on
				var w := watch_info if watch_on else {}
				h_cached.set_watch(w)
				h_ref.set_watch(w)
				await _frames(1)
			10:
				# Toggle battle plan card
				plan_on = not plan_on
				if plan_on:
					if not h_cached.plan_card.visible:
						h_cached._toggle_plan()
					if not h_ref.plan_card.visible:
						h_ref._toggle_plan()
				else:
					h_cached._close_plan()
					h_ref._close_plan()
				await _frames(1)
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
				# UI scale change
				cur_scale = SCALES[(step + rng.randi_range(1, SCALES.size() - 1)) % SCALES.size()]
				UiScale.set_player(cur_scale)
				is_rebuild_with_panels = h_cached.log_open or is_instance_valid(h_cached.tipcard) or h_cached.legend_open or h_cached.plan_card.visible
				h_cached._rebuild()
				h_ref._rebuild()
				h_cached._resize_t = -1.0
				h_ref._resize_t = -1.0
				await _frames(2)
				step_s0 = h_cached.target_card_anchor_searches
			13:
				# Viewport resize (including same-height width-only resize)
				cur_win = WINDOWS[(step + rng.randi_range(1, WINDOWS.size() - 1)) % WINDOWS.size()]
				root.size = cur_win
				is_rebuild_with_panels = h_cached.log_open or is_instance_valid(h_cached.tipcard) or h_cached.legend_open or h_cached.plan_card.visible
				h_cached._rebuild()
				h_ref._rebuild()
				h_cached._resize_t = -1.0
				h_ref._resize_t = -1.0
				hov_at = Vector2(clampf(hov_at.x, 120.0, float(cur_win.x) - 120.0), clampf(hov_at.y, 90.0, float(cur_win.y) - 180.0))
				hov_box = Rect2(hov_at - Vector2(50.0, 35.0), Vector2(100.0, 70.0))
				await _frames(2)
				step_s0 = h_cached.target_card_anchor_searches
			14:
				# Toggle playing / letterbox or clear hover/unpin
				if step % 3 == 0:
					playing_on = not playing_on
					h_cached.set_playing(playing_on)
					h_ref.set_playing(playing_on)
					if playing_on:
						hovered = false
				elif step % 3 == 1:
					bars_on = not bars_on
					h_cached.letterbox(bars_on)
					h_ref.letterbox(bars_on)
					if bars_on:
						hovered = false
				else:
					h_cached.clear_hover_ship()
					h_ref.clear_hover_ship()
					hovered = false
					if step % 2 == 0:
						h_cached.unpin_target()
						h_ref.unpin_target()
						pinned = false
			15:
				# Update pinned ship via set_target (re-layout pinned card with updated text/sections)
				if pinned:
					pin_var += 1
					var upd := _pin_info(pin_var, "e0")
					h_cached.set_target(upd)
					h_ref.set_target(upd)
					hovered = false
				else:
					# Pointer off-screen anchor Vector2.ZERO and back
					hov_at = Vector2.ZERO if hov_at != Vector2.ZERO else Vector2(640.0, 360.0)
					hov_box = Rect2() if hov_at == Vector2.ZERO else Rect2(hov_at - Vector2(50.0, 35.0), Vector2(100.0, 70.0))

		# Check per-frame transition + repeat _layout budget and exact parity.
		var max_allowed := 2 if is_rebuild_with_panels else 1
		var budget_s0 := step_s0
		h_cached._layout()
		h_cached.update_target_card_anchors(pin_at, hov_at, pin_box, hov_box)
		h_cached._layout()
		var trans_searches := h_cached.target_card_anchor_searches - budget_s0

		h_ref.invalidate_target_card_anchor_cache()
		h_ref._layout()
		h_ref.invalidate_target_card_anchor_cache()
		h_ref.update_target_card_anchors(pin_at, hov_at, pin_box, hov_box)

		var indep := _independent_uncached_rects(h_ref, pin_at, hov_at, pin_box, hov_box)
		_check(h_cached.target_card.pinned_rect() == h_ref.target_card.pinned_rect()
			and h_cached.target_card.pinned_rect() == indep[0],
			"%s: pinned parity (cached=%s ref=%s indep=%s)" % [
				tag, str(h_cached.target_card.pinned_rect()), str(h_ref.target_card.pinned_rect()), str(indep[0])])
		_check(h_cached.target_card.hover_rect() == h_ref.target_card.hover_rect()
			and h_cached.target_card.hover_rect() == indep[1],
			"%s: hover parity (cached=%s ref=%s indep=%s)" % [
				tag, str(h_cached.target_card.hover_rect()), str(h_ref.target_card.hover_rect()), str(indep[1])])
		_check(trans_searches <= max_allowed,
			"%s: transition searches <= %d (got %d)" % [tag, max_allowed, trans_searches])

		# Resting frame: 0 searches and 0 recomputes across repeat _layout and anchor updates.
		var r_s0 := h_cached.target_card_anchor_searches
		var r_r0 := h_cached.target_card_anchor_recomputes
		var r_c0 := h_cached.target_card.anchor_search_count
		for _rep in 3:
			h_cached._layout()
			h_cached.update_target_card_anchors(pin_at, hov_at, pin_box, hov_box)
		_check(h_cached.target_card_anchor_searches == r_s0
			and h_cached.target_card_anchor_recomputes == r_r0
			and h_cached.target_card.anchor_search_count == r_c0,
			"%s: 0 searches/recomputes at rest (s=%d r=%d c=%d)" % [
				tag,
				h_cached.target_card_anchor_searches - r_s0,
				h_cached.target_card_anchor_recomputes - r_r0,
				h_cached.target_card.anchor_search_count - r_c0])

	# ---------------------------------------------------------------- 2. Clean single-search scale & width-resize checks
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
	for h: HUD in [h_cached, h_ref]:
		h.pin_target(_pin_info(0, "e0"), p_base, pb_base)
		h.set_hover_ship(_hover_info(0, "e1"), h_base, hb_base)
	_sync_both(h_cached, h_ref, p_base, h_base, pb_base, hb_base, "clean_base", 0)

	# Clean UI scale change: <= 1 search across _rebuild + _layout + update_target_card_anchors.
	var sc_s0 := h_cached.target_card_anchor_searches
	UiScale.set_player(1.2)
	h_cached._rebuild()
	h_ref._rebuild()
	h_cached._resize_t = -1.0
	h_ref._resize_t = -1.0
	h_cached._layout()
	h_cached.update_target_card_anchors(p_base, h_base, pb_base, hb_base)
	var sc_delta := h_cached.target_card_anchor_searches - sc_s0
	_check(sc_delta == 1, "clean scale rebuild runs exactly 1 search (got %d)" % sc_delta)
	_sync_both(h_cached, h_ref, p_base, h_base, pb_base, hb_base, "clean_scale_1.2", 0)

	# Same-height width-only viewport resize (k unchanged, no root rebuild): <= 1 search.
	var wr_s0 := h_cached.target_card_anchor_searches
	root.size = Vector2i(2560, 1080)
	h_cached._rebuild()
	h_ref._rebuild()
	h_cached._resize_t = -1.0
	h_ref._resize_t = -1.0
	h_cached._layout()
	h_cached.update_target_card_anchors(p_base, h_base, pb_base, hb_base)
	var wr_delta := h_cached.target_card_anchor_searches - wr_s0
	_check(wr_delta == 1, "width-only resize runs exactly 1 search (got %d)" % wr_delta)
	_sync_both(h_cached, h_ref, p_base, h_base, pb_base, hb_base, "width_only_resize", 0)
	await _frames(2)
	_sync_both(h_cached, h_ref, p_base, h_base, pb_base, hb_base, "width_only_resize_settled", 0)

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

	# ---------------------------------------------------------------- 3. Whole-pixel precision & hull edge safety
	root.size = Vector2i(1920, 1080)
	UiScale.set_player(1.0)
	for h: HUD in [h_cached, h_ref]:
		h.reset_encounter()
		_feed(h)
		h._rebuild()
		h._resize_t = -1.0
	await _frames(2)

	var frac_at := Vector2(960.2, 420.2)
	var frac_box := Rect2(910.2, 385.2, 100.2, 70.2)
	for h: HUD in [h_cached, h_ref]:
		h.set_hover_ship(_hover_info(0, "e1"), frac_at, frac_box)
	_sync_both(h_cached, h_ref, Vector2.INF, frac_at, Rect2(), frac_box, "frac_init", 0)

	# Tiny sway inside the same whole-pixel cell: 0 searches, still clear of real unrounded ship_box.
	var sway_at := Vector2(960.35, 420.35)
	var sway_box := Rect2(910.35, 385.35, 100.2, 70.2)
	var sw_s0 := h_cached.target_card_anchor_searches
	h_cached.update_target_card_anchors(Vector2.INF, sway_at, Rect2(), sway_box)
	h_cached._layout()
	_check(h_cached.target_card_anchor_searches == sw_s0, "sub-pixel sway within same whole pixel runs 0 searches")
	_check(not h_cached.target_card.hover_rect().intersects(sway_box), "cached pill stays clear of real ship_box during sub-pixel sway")

	# Exact 1-pixel move MUST invalidate and match uncached parity (never loosen pixel rounding).
	var move1_at := Vector2(961.2, 420.2)
	var move1_box := Rect2(911.2, 385.2, 100.2, 70.2)
	var m1_s0 := h_cached.target_card_anchor_searches
	h_cached.update_target_card_anchors(Vector2.INF, move1_at, Rect2(), move1_box)
	_check(h_cached.target_card_anchor_searches == m1_s0 + 1, "1 px ship move triggers exactly 1 search")
	_sync_both(h_cached, h_ref, Vector2.INF, move1_at, Rect2(), move1_box, "move_1px", 0)

	# Hull box crossing an integer edge right next to the pill MUST invalidate and shift pill off hull.
	var base_pill := h_cached.target_card.hover_rect()
	var room := float(h_cached.s(4))
	var near_clear := Rect2(base_pill.end.x + room + 0.2, base_pill.position.y, 40.0, base_pill.size.y)
	_set_plate_box(h_cached, "edge_hull", near_clear)
	_set_plate_box(h_ref, "edge_hull", near_clear)
	_sync_both(h_cached, h_ref, Vector2.INF, move1_at, Rect2(), move1_box, "hull_just_clear", 0)
	_check(h_cached.target_card.hover_rect() == base_pill, "hull just outside room leaves pill at base seat")

	var nudged_in := Rect2(base_pill.end.x + room - 0.2, base_pill.position.y, 40.0, base_pill.size.y)
	var card_s0 := h_cached.target_card.anchor_search_count
	_set_plate_box(h_cached, "edge_hull", nudged_in)
	_set_plate_box(h_ref, "edge_hull", nudged_in)
	_sync_both(h_cached, h_ref, Vector2.INF, move1_at, Rect2(), move1_box, "hull_nudged_in", 1)
	var shifted_pill := h_cached.target_card.hover_rect()
	_check(shifted_pill.has_area() and not shifted_pill.grow(room).intersects(nudged_in),
		"hull crossing integer edge invalidates cache and clears pill (%s vs %s)" % [str(shifted_pill), str(nudged_in)])
	_check(h_cached.target_card.anchor_search_count == card_s0,
		"hull-only move reuses TargetCard base placement with 0 _place_rect searches")

	# Removing hull restores exact base seat with 0 searches.
	var clear_s0 := h_cached.target_card_anchor_searches
	_set_plate_box(h_cached, "edge_hull", Rect2())
	_set_plate_box(h_ref, "edge_hull", Rect2())
	_sync_both(h_cached, h_ref, Vector2.INF, move1_at, Rect2(), move1_box, "hull_removed", 0)
	_check(h_cached.target_card.hover_rect() == base_pill and h_cached.target_card_anchor_searches == clear_s0,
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
