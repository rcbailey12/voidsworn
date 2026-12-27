extends SceneTree
## Issue 4742 (Ryan's UI-MOCKUPS-LOCK-1 pick TC-A): the impact picture, the target card of an enemy under a planned volley.
##   1. Fit: every slot from 345 to 1280 design px, four windows, UI scale 0.9 to 1.3, one to six real guns in every form of the card,
##      with and without a shield, a tag row and return fire. No two words touch, no word lies on a mark, the bow clears the hull
##      and answers for the shield, and a raised card fits its room or gives up all it can. A card with no guns on it always has the
##      best hit chance. A gun alone says its whole name, for every gun in the rules' tables and its Port or Stbd twin.
##   2. Sums: on 500 seeded cards the plates add up to the drop in hull, and none takes more than its section has.
##   3. Struck section: a called section loses first, else the one the volley faces, and the rest spills over.
##   4. Firm: wide stripes only when the best gun hits more often than not, thin ones over all that can go.
##   5. Odds: 60 real volleys fired 2,000 times each. The percent on the card is never above what really happens.
##   6. No arrows: no meter and no word carries one, and the card has nothing to draw one with.
##   7. Clicks: a standing section and its plate call the shot, a lost one does not, and each gun's row toggles that gun.
##   8. Other states: a ship no gun can reach and your own ship stand as they did on main 7133a0b18c.
##   9. Clean log: sections from 1 to 300 px wide draw with no engine error.
##   10. The attack list of the read-only pass (RULEBOOK R600).
##   11. Live: a gun taken out of a real volley, off the battle's own card data, keeps its figures beside OFF.
## Run: godot --headless --path godot --script res://ui/battle/test/target_card_volley_check.gd

const Guard := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const HudModel := preload("res://ui/battle/hud_model.gd")
const Ledger := preload("res://ui/battle/ledger.gd")
const Campaign := preload("res://campaign/campaign.gd")
const Kit := preload("res://ui/theme/t3_kit.gd")
const TargetCard := preload("res://ui/battle/target_card.gd")
const ShipSections := preload("res://ui/battle/ship_section_state.gd")
const KEYS := ["prow", "mid", "eng"]
const HULLS := ["I8_37", "C14s_23", "V17_37", "S1_51", "C15s_23", "B22_11", "voidsworn_SF3", "corsair_KB1CC", "D20_23"]   # slim, plain, spined, square, blunt, stubby, longest, and two with a sliver of a MID
const NAMES := ["Oath lance", "Heavy sear flank battery", "Heavy sear flank battery", "Spark flak", "Caustic filament", "Heavy pulse laser"]
const KINDS := ["lance", "battery", "battery", "flak", "torp", "auto"]
const TRIALS := 2000

# Section 8, read off main 7133a0b18c at UI scale 1 in a 720 px slot: the card's size, each word as [role, text, x, y], each hover as
# [act, its first words].
const BEFORE := {
	"Out of reach": [[478, 224],
		[["name", "OUT OF REACH", 12, 5], ["figure", "12/18", 142, 50], ["figure", "26/30", 142, 168], ["section", "PROW", 50, 115], ["section_hp", "8", 101, 116], ["section", "MID", 134, 115], ["section_hp", "10", 167, 116], ["section", "ENG", 230, 115], ["section_hp", "8", 268, 116], ["los", "No shot", 362, 94], ["returns", "9", 362, 141], ["returns", "return fire", 381, 142]],
		[["close", "Close the card and clear"], ["", "This Frigate has armor 2"], ["", "Called shots are optiona"], ["", "26 of 30 hull left, with"], ["", "26 of 30 hull left, with"], ["", "26 of 30 hull left, with"], ["", "12 of 18 shield left, an"], ["", "12 of 18 shield left, an"], ["", "12 of 18 shield left, an"], ["called", "Prow: 8 of 10 hull. Clic"], ["called", "Midship: 10 of 11 hull. "], ["called", "Engines: 8 of 9 hull. Cl"], ["called", "Prow: 8 of 10 hull. Clic"], ["called", "Midship: 10 of 11 hull. "], ["called", "Engines: 8 of 9 hull. Cl"], ["", "Out of range. Oath lance"], ["", "Its Ion lance reaches yo"]]],
	"Your own ship": [[324, 224],
		[["name", "YOUR OWN SHIP", 12, 5], ["figure", "12/18", 142, 50], ["figure", "26/30", 142, 168], ["section", "PROW", 50, 115], ["section_hp", "8", 101, 116], ["section", "MID", 134, 115], ["section_hp", "10", 167, 116], ["section", "ENG", 230, 115], ["section_hp", "8", 268, 116]],
		[["close", "Close the card (Esc, qui"], ["", "This Frigate has armor 2"], ["", "26 of 30 hull left, with"], ["", "26 of 30 hull left, with"], ["", "26 of 30 hull left, with"], ["", "12 of 18 shield left, an"], ["", "12 of 18 shield left, an"], ["", "12 of 18 shield left, an"], ["", "Prow: 8 of 10 hull."], ["", "Midship: 10 of 11 hull."], ["", "Engines: 8 of 9 hull."], ["", "Prow: 8 of 10 hull."], ["", "Midship: 10 of 11 hull."], ["", "Engines: 8 of 9 hull."]]],
}

var fails := 0
var passed := 0
var tc: TargetCard
var real_names := {}   # every gun name in the rules' tables
var log_errors := Errors.new()


# Every plain engine error, which leaves the exit code at 0 (a polygon Godot cannot fill says so here and draws nothing).
class Errors extends Logger:
	var lines := PackedStringArray()

	func _log_error(_function: String, file: String, line: int, code: String, rationale: String, _notify: bool, type: int, _traces: Array[ScriptBacktrace]) -> void:
		if type == ERROR_TYPE_ERROR and not (code + rationale).contains("resource") and not (code + rationale).contains(".godot/imported"):
			lines.append("%s at %s:%d" % [rationale if rationale != "" else code, file, line])


func _init() -> void:
	Guard.arm(self, "target_card_volley_check")
	OS.add_logger(log_errors)
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	if ok:
		passed += 1
	else:
		fails += 1
		print("FAIL: " + what)


func _run() -> void:
	root.size = Vector2i(3840, 2160)
	tc = TargetCard.new()
	root.add_child(tc)
	await process_frame
	var api := API.new()
	check(api.load_rules() == "", "the rules load")
	for table: Dictionary in api.R.FAC_WNAMES.values():
		for words: String in table.values():
			real_names[words] = true
	for gun: Dictionary in api.R.WPN.values():
		real_names[str(gun.n)] = true
	var done := 0
	for part: Callable in [_fit, _alone, _sums, _struck, _firm, _odds, _arrows, _clicks, _others, _clean_log, _attacks, _live]:
		var from := Time.get_ticks_msec()
		await part.call()
		done += 1
		print("  %s: %.1f s" % [part.get_method(), (Time.get_ticks_msec() - from) / 1000.0])
	check(done == 12 and log_errors.lines.is_empty(), "twelve parts ran and Godot logged no error (%d, %s)" % [done, log_errors.lines.slice(0, 3)])
	OS.remove_logger(log_errors)
	tc.queue_free()
	await process_frame
	print("target_card_volley_check: %d passed, %d failed" % [passed, fails])
	quit(1 if fails > 0 else 0)


# ---------------------------------------------------------------- the fixtures

static func _secs(rows: Array) -> Array:
	return range(3).map(func(i): return {"label": KEYS[i].to_upper(), "fraction": float(rows[i][0]) / rows[i][1], "lost": rows[i][0] == 0, "hp": rows[i][0], "max": rows[i][1]})


# One gun of a volley: its hit chance, shots, damage a shot, and what it takes from the shield and the hull on average.
static func _gun(i: int, hit: int, shots: int, dmg: int, sh: float, hl: float, more := {}) -> Dictionary:
	return {"i": i, "name": NAMES[i % 6], "kind": KINDS[i % 6], "arc": "S" if i == 2 else "P", "ready_fire": true, "hit": hit, "dmg": roundi(sh + hl), "shots": shots, "dmg_mult": dmg,
		"why": "range 88, evasion -6 = %d%%" % hit, "equation": "DMG %d = %d +4 rear" % [dmg, dmg - 4], "best": i == 0, "sh_take": sh, "hl_take": hl}.merged(more, true)


static func _foe(more := {}) -> Dictionary:
	return {"id": "e0", "name": "Aegis Frigate", "side": "enemy", "cls": "Frigate", "code": "I8_37", "hp": 26.0, "maxHp": 30.0, "sh": [9, 4, 2, 4], "shp": 12.0, "shMax": 18.0,
		"arm": 20, "ev": 10, "defenses": "Armor 20%, evasion 10", "sections": _secs([[8, 10], [10, 11], [8, 9]]), "quad": 0, "section_names": {}, "trait": "",
		"called": {"sec": "", "crit": 15, "aim": 10, "secs": KEYS.map(func(zk): return {"id": zk, "ok": true})}, "can_call": true,
		"weapon_odds": [_gun(0, 90, 1, 20, 12.0, 8.0)], "bearing": 1, "hit": 90, "exp_shields": 12, "exp_hull": 8, "los_blocked": false, "los_text": "", "line": "",
		"returns": {}, "fire": {"verb": "Fire"}}.merged(more, true)


func _called(sec: String) -> Dictionary:
	var out: Dictionary = _foe().called
	out.sec = sec
	return {"called": out, "called_sec": sec}


# The card in a slot `slot` design px wide, on a baseline or (`room` design px high) raised over the Ship Card.
func _pin(d: Dictionary, k := 1.0, slot := 720.0, room := 0.0) -> void:
	tc.k = k
	tc.dock_slot = Rect2(40, 40, roundf(slot * k), 1000)
	tc.dock_raised = room > 0.0
	tc.dock_room = room * k if room > 0.0 else INF
	tc.set_pinned_ship(d, Vector2(900, 200), Rect2())


func _rect(it: Dictionary) -> Rect2:
	return Rect2(it.x, it.y, it.w, it.h)


func _words(role: String) -> Array:
	return tc.items.filter(func(it): return it.role == role).map(func(it): return str(it.t))


# The loss plates as a player reads them: section -> the figure printed on it.
func _plates() -> Dictionary:
	var out := {}
	for tag: Dictionary in tc.impact.tags:
		var on: Array = tc.items.filter(func(it): return it.role == "loss" and tag.r.encloses(_rect(it)))
		out[tag.k] = -int(on[0].t) if on.size() == 1 else -999
	return out


func _press(at: Vector2) -> void:
	for down: bool in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.pressed = down
		ev.position = at
		tc._on_pinned_gui_input(ev)


# ---------------------------------------------------------------- 1. fit

# All that is wrong with the picture as it stands, in words. Empty when nothing is.
func _faults() -> Array:
	var bad := []
	var card := Rect2(Vector2.ZERO, tc.pinned_card.size).grow(-2.0)
	var well: Rect2 = tc._well_rect
	var ship: Rect2 = tc.paper_doll_hull_rect
	var words: Array = tc.items.map(_rect)
	var loose: Array = tc.items.filter(func(it): return not it.get("pill", false)).map(_rect)   # a pill's own words lie on it
	var marks: Array = tc.impact.marks.map(func(m): return m.r) + tc.gun_icons.map(func(g): return g.r) + tc.trait_icons.map(func(t): return t.r) + [tc.close_rect] + tc.pills.map(func(p): return p.r)
	for i in words.size():
		if not card.encloses(words[i]) or float(tc.items[i].size) < 17.0 or str(tc.items[i].t).ends_with("..."):
			bad.append("%s is cut, small or off the card" % tc.items[i].t)
		if Kit.contrast(tc.items[i].col, tc.items[i].bg) < 4.5:
			bad.append("%s is too faint" % tc.items[i].t)
		for j in range(i + 1, words.size()):
			if words[i].grow(-0.5).intersects(words[j].grow(-0.5)):
				bad.append("%s touches %s" % [tc.items[i].t, tc.items[j].t])
	for i in marks.size():
		if not card.encloses(marks[i]) or loose.any(func(w): return w.grow(-0.5).intersects(marks[i].grow(-0.5))):
			bad.append("mark %d %s lies on a word or off the card" % [i, marks[i]])
		for j in range(i + 1, marks.size()):
			if marks[i].grow(-0.5).intersects(marks[j].grow(-0.5)):
				bad.append("mark %s touches %s" % [marks[i], marks[j]])
	# No mark is left out, however low the well. The result wears one, the hull or a skull, and a skull stands in a ring filled by its odds.
	for m: Dictionary in tc.impact.marks:
		if minf(m.r.size.x, m.r.size.y) < 15.0 * tc.k:
			bad.append("the %s mark is missing or tiny (%s)" % [m.id, m.r])
	var signs: Array = tc.impact.marks.filter(func(m): return m.id in ["hull", "skull"])
	var kill_rings: Array = tc.impact.rings.filter(func(r): return not r.has("sight"))
	if signs.size() != 1 or signs[0].id != ("skull" if tc.impact.kill else "hull") or kill_rings.size() != (1 if tc.impact.kill else 0):
		bad.append("the result wears %s and %d rings" % [signs, kill_rings.size()])
	elif tc.impact.kill and (absf(kill_rings[0].part - int(" ".join(_words("kill_odds"))) / 100.0) > 0.001 or not kill_rings[0].c.is_equal_approx(signs[0].r.get_center()) or kill_rings[0].r - kill_rings[0].w * 0.5 < signs[0].r.size.x * 0.5):
		bad.append("the ring %s does not stand round the skull %s with its odds" % [kill_rings[0], signs[0].r])
	for ring: Dictionary in tc.impact.rings:
		var box := Rect2(ring.c, Vector2.ZERO).grow(ring.r + ring.w * 0.5)
		if not well.grow(1.0).encloses(box) or box.grow(-0.5).intersects(ship) or loose.any(func(w): return w.grow(-0.5).intersects(box.grow(-1.0))):
			bad.append("ring %s lies on a word or the hull, or off the well" % box)
	for r: Rect2 in [ship] + tc.section_plates + [tc.crit_badge] + tc.pills.map(func(p): return p.r):
		if r.has_area() and not well.encloses(r):
			bad.append("%s is off the well" % r)
	# A click on the middle of a slice, a plate or the crit line aims at its own section, whatever stands beside it.
	for zk: String in tc.section_rects:
		if str(tc.hits[tc._hit_at(tc.section_rects[zk].get_center())].arg) != zk:
			bad.append("the middle of %s aims at %s" % [zk, tc.hits[tc._hit_at(tc.section_rects[zk].get_center())].arg])
	for tag: Dictionary in tc.impact.tags:
		if str(tc.hits[tc._hit_at(tag.r.get_center())].arg) != tag.k:
			bad.append("the plate on %s aims at %s" % [tag.k, tc.hits[tc._hit_at(tag.r.get_center())].arg])
	# The guns, the hull and the result stand side by side. (The rows over the well are the burn and the fold note.)
	var guns: Array = tc.gun_icons.map(func(g): return g.r) + tc.items.filter(func(it): return it.role in ["weapon", "weapon_off", "weapon_pct", "gun_side", "gun_name"] and it.y > well.position.y).map(_rect)
	var result: Array = tc.items.filter(func(it): return it.role in ["hull_left", "hull_max", "kill_odds", "kill_word"]).map(_rect)
	var bow: Array = [ship.position.x]
	for m: Dictionary in tc.meters:
		bow.append_array(Array(m.get("curve", PackedVector2Array())).map(func(p: Vector2): return p.x - 3.3 * tc.k))
	if guns.any(func(r): return r.end.x > bow.min()) or result.any(func(r): return r.position.x < ship.end.x):
		bad.append("the guns, the bow, the hull and the result overlap (%s, %.0f, %s)" % [guns.map(func(r): return r.end.x).max() if not guns.is_empty() else 0.0, bow.min(), ship])
	for m: Dictionary in tc.meters:
		for p: Vector2 in m.get("curve", PackedVector2Array()):
			var dot := Rect2(p, Vector2.ZERO).grow(3.0 * tc.k)
			if not well.encloses(dot) or dot.intersects(ship) or loose.any(func(w): return w.intersects(dot)) or tc.pills.any(func(q): return q.r.intersects(dot)):
				bad.append("the bow at %s lies on the hull %s, a word or a pill" % [p, ship])
				break
	# The whole bow is the shield's or the hull's to answer for, never a gun's, and its middle says what the shield has.
		for i: int in m.get("curve", PackedVector2Array()).size():
			var on: Dictionary = tc.hits[tc._hit_at(m.curve[i])] if tc._hit_at(m.curve[i]) >= 0 else {}
			if on.has("wrow") or on.has("part") or (i == 20 and (on.get("act", "") != "" or not str(on.get("tip", "")).contains(" shield left"))):
				bad.append("point %d of the bow answers \"%s\"" % [i, on.get("tip", "")])
				break
	# No row is blank between its gun's icon and its hit chance.
	for g: Dictionary in tc.gun_icons:
		if not tc.items.any(func(it): return it.role in ["weapon", "weapon_off"] and it.t != "OFF" and it.x > g.r.end.x and absf(_rect(it).get_center().y - g.r.get_center().y) < 4.0 * tc.k):
			bad.append("the row of the gun at %s is blank" % g.r)
	for line: PackedVector2Array in tc.impact.tracers:
		if line[1].x <= line[0].x or loose.any(func(w): return w.grow_individual(0.0, -4.0 * tc.k, 0.0, -4.0 * tc.k).intersects(Rect2(line[0] - Vector2(0, 1), line[1] - line[0] + Vector2(0, 2)))):
			bad.append("tracer %s runs through a word" % line)
	return bad


static func _scales() -> Array:
	var out := []
	for height: float in [720.0, 1080.0, 1440.0, 2160.0]:
		for player: float in [0.9, 1.0, 1.15, 1.3]:
			out.append(clampf(height / 1080.0, 0.6, 2.2) * player)
	return out


# `n` guns that bear, with real names, now and then a twin on the other side, and past the first some taken out or folded away.
func _some_guns(rng: RandomNumberGenerator, n: int, burn: bool) -> Array:
	var guns := []
	for i in n:
		# Only a gun alone draws its shots, and long bursts in every row make the odds slow to work out.
		var g := _gun(i, [95, 82, 68, 55, 40, 7][rng.randi() % 6], [1, 2, 3, 5][rng.randi() % (4 if i < 1 else 2)], [42, 8, 11, 12, 7, 9][rng.randi() % 6], 2.0, [1.0, 3.0, 5.0][rng.randi() % 3],
			{"name": real_names.keys()[rng.randi() % real_names.size()], "arc": ["F", "P", "S"][rng.randi() % 3]})
		if i > 0 and rng.randf() < 0.4:
			g.merge({"name": guns[-1].name, "arc": "S" if guns[-1].arc == "P" else "P"}, true)
		for mark: String in ["sh_mark", "arm_mark"]:
			if rng.randf() < 0.3:
				g[mark] = Kit.MARK_FULL
		var fate := rng.randf() if i > 0 else 1.0
		if fate < 0.25 and not burn:
			g.merge({"ready_fire": false, "excluded": true, "hit": -1}, true)
			if fate < 0.1:   # as a card shows it before any battle has written its figures
				g.erase("shots")
				g.erase("dmg_mult")
		elif fate < 0.4:
			g.merge({"folded": true, "hit": 0, "sh_take": 0.0, "hl_take": 0.0}, true)
		guns.append(g)
	if n == 1 and rng.randf() < 0.5:   # its twin on the far side does not bear, so the one that does says which it is
		guns.append(_gun(1, -1, 1, 1, 0.0, 0.0, {"name": guns[0].name, "arc": "S" if guns[0].arc == "P" else "P", "ready_fire": false, "reason": "Out of arc"}))
	return guns


func _fit() -> void:
	# Each choice is drawn apart from the others. A single counter for all of them once kept odd numbers of guns off the wide card.
	var rng := RandomNumberGenerator.new()
	rng.seed = 4742
	var bad := {}
	var seen := {}   # the form of the card and its guns -> how many
	var cards := 0
	var squeezed := 0
	var kills := 0
	for k: float in _scales():
		for slot: int in range(345 + 8 * (_scales().find(k) % 3), 1281, 24) + [575, 576]:   # three scales in turn meet every 8 px
			for room: float in [0.0, [168.0, 190.0, 224.0, 300.0][rng.randi() % 4]]:
				var n := rng.randi_range(1, 6)
				var burn := rng.randf() < 0.15
				var guns := _some_guns(rng, n, burn)
				var more := {"code": HULLS[rng.randi() % HULLS.size()], "weapon_odds": guns, "bearing": n}
				if burn:
					more["burn_line"] = "2-hex burn: %d of %d guns" % [n, n]
				if rng.randf() < 0.4:
					more.merge({"shp": 0.0} if rng.randf() < 0.5 else {"shp": 0.0, "shMax": 0.0})
				if rng.randf() < 0.4:
					more.merge({"regen_tag": "+3/rd · RISES", "name": "Resolve of the Shattered Reliquary"})
				if rng.randf() < 0.5:
					more["returns"] = {"wi": 0, "gun": "Prism lance", "hit": 62, "dmg": 118, "guns": 2}
				if rng.randf() < 0.6:
					more.merge(_called(KEYS[rng.randi() % 3]))
				var size := rng.randf()
				if size < 0.1:
					more.merge({"hp": 1206.0, "maxHp": 1771.0, "shp": 700.0, "shMax": 1100.0, "sections": _secs([[300, 700], [500, 600], [406, 471]])}, true)
					guns[0].merge({"sh_take": 640.0, "hl_take": 412.0}, true)
				elif size < 0.35:
					more.merge({"hp": 5.0, "sections": _secs([[1, 10], [2, 11], [2, 9]])}, true)
				_pin(_foe(more), k, slot, room)
				cards += 1
				squeezed += 1 if tc.squeeze == 1 else 0
				kills += 1 if tc.impact.kill else 0
				var form := "in the well" if tc.wide else ("on the slot" if room == 0.0 else "in %d px" % int(room))
				for key: String in ["%d %s" % [n, form], "%d %s, shield %s" % [n, form, "up" if float(tc.pinned_data.shp) > 0.0 else "down"]]:
					seen[key] = int(seen.get(key, 0)) + 1
				var here := _faults()
				if tc.wide != (slot >= 576 and room == 0.0) and (not slot in [575, 576] or k == 1.0):   # at other scales the edge is rounded by a pixel
					here.append("the guns stand in the well from 576 up, and never on a raised card")
				if tc.wide and tc.gun_icons.size() != n:
					here.append("%d of %d guns" % [tc.gun_icons.size(), n])
				if not tc.wide and _words("best") != ["%d%%" % guns.map(func(g): return g.hit).max(), "to hit"]:
					here.append("the best hit chance is lost (%s)" % [_words("best")])
				if room > 0.0 and tc.pinned_card.size.y > tc.dock_room and not (tc.squeeze == 1 and tc._well_rect.size.y <= tc._volley_low(tc._well_rect.size.x) + 1.0):
					here.append("%.0f px in a room of %.0f" % [tc.pinned_card.size.y, tc.dock_room])
				if tc.pinned_card.size.x > slot * k + 1.0:
					here.append("wider than its slot")
				for words: String in here:
					bad[words] = "k %.2f, slot %d, %d guns %s, squeeze %d, %s" % [k, slot, n, form, tc.squeeze, more.code]
	check(bad.is_empty(), "%d pictures fit (%d faults, such as %s)" % [cards, bad.size(), str(bad).left(600)])
	var least := {}
	for n in range(1, 7):
		for form: String in ["in the well", "in the well, shield up", "in the well, shield down", "on the slot", "in 168 px", "in 190 px", "in 224 px", "in 300 px"]:
			least["%d %s" % [n, form]] = int(seen.get("%d %s" % [n, form], 0))
	check(least.size() == 48 and least.values().min() >= 8, "one to six guns were seen in every form of the card, %d times or more (%s)" % [least.values().min(), least.keys().filter(func(key): return least[key] < 8)])
	check(squeezed > 100 and kills > 200, "%d cards were squeezed and %d may kill" % [squeezed, kills])


# Rows of several guns with figures wider than any the rules write today beside each side's word. Then one gun in the well, for every
# name the rules have, as it is and as the Port or the Stbd one of two, beside a hull seated high or low.
func _alone() -> void:
	var bad := {}
	var rows := 0
	for k: float in _scales():
		for arc: String in ["F", "P", "S"]:
			for figure: Array in [[1, 8], [5, 42], [1, 126], [11, 42]]:
				for hit: int in [7, 68, 100]:
					var guns := range(3).map(func(i): return _gun(i, hit, figure[0], figure[1], 2.0, 1.0, {"name": "Prism lance", "arc": arc if i < 2 else "A", "sh_mark": Kit.MARK_FULL}))
					guns[1].merge({"ready_fire": false, "excluded": true, "hit": -1}, true)
					_pin(_foe({"weapon_odds": guns, "bearing": 3}), k)
					rows += 1
					if _words("weapon") + _words("weapon_off") != ["%dx%d" % figure, "%dx%d" % figure, "%dx%d" % figure, "OFF"] or _words("gun_side").size() != 3:
						bad["the rows say %s %s %s" % [_words("weapon"), _words("weapon_off"), _words("gun_side")]] = k
					for fault: String in _faults():
						bad[fault] = "k %.2f, %s x %s at %d%%" % [k, arc, figure, hit]
	check(rows == 576 and bad.is_empty(), "%d rows of wide figures keep off the words beside them (%d faults, such as %s)" % [rows, bad.size(), str(bad).left(600)])
	bad.clear()
	var rng := RandomNumberGenerator.new()
	rng.seed = 4742
	var cards := 0
	var two_lines := 0
	var beside := 0   # bursts that have a name at their height, and start past it
	for k: float in _scales():
		for words: String in real_names:
			for side: String in ["", "PORT", "STBD"]:
				var guns := [_gun(0, 80, [1, 3, 5, 11][rng.randi() % 4], 42, 3.0, 4.0, {"name": words, "arc": "S" if side == "STBD" else "P", "sh_mark": Kit.MARK_FULL, "arm_mark": Kit.MARK_FULL})]
				if side != "":
					guns.append(_gun(1, -1, 1, 1, 0.0, 0.0, {"name": words, "arc": "P" if side == "STBD" else "S", "ready_fire": false, "reason": "Out of arc"}))
				_pin(_foe({"code": HULLS[rng.randi() % HULLS.size()], "shp": [0.0, 12.0][rng.randi() % 2], "returns": [{}, {"gun": "Prism lance", "hit": 62, "dmg": 118, "guns": 2}][rng.randi() % 2], "weapon_odds": guns}), k)
				cards += 1
				two_lines += 1 if _words("gun_name").size() == 2 else 0
				var here := _faults()
				if " ".join(_words("gun_name")) != ("%s %s" % [words.to_upper(), side]).strip_edges() or _words("weapon") != ["%dx42" % guns[0].shots]:
					here.append("it says %s" % [_words("gun_name")])
				for fault: String in here:
					bad[fault] = "k %.2f, %s %s" % [k, words, side]
				for line: PackedVector2Array in tc.impact.tracers.slice(0, 1):
					beside += 1 if tc.items.any(func(it): return it.role == "gun_name" and line[0].y > it.y and line[0].y < it.y + it.h) else 0
	check(bad.is_empty(), "%d guns alone in the well say their whole name (%d faults, such as %s)" % [cards, bad.size(), str(bad).left(600)])
	check(real_names.size() > 40 and two_lines > 200 and two_lines < cards / 2 and beside > 100, "%d real names, %d cards with the name on two lines and %d with a burst beside it" % [real_names.size(), two_lines, beside])


# ---------------------------------------------------------------- 2 to 4. what each part claims

func _sums() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4742
	var bad := []
	var spills := 0
	var fractions := 0
	for n in 500:
		var top := range(3).map(func(_i): return rng.randi_range(1, 140))
		var left := range(3).map(func(i): return rng.randi_range(0, top[i]))
		var hp: float = maxf(0.4, left[0] + left[1] + left[2] - (rng.randf() if n % 2 else 0.0))
		var take := rng.randf_range(0.0, hp * 1.3)
		var hit := rng.randi_range(5, 100)
		_pin(_foe({"hp": hp, "maxHp": float(top[0] + top[1] + top[2]), "sections": _secs(range(3).map(func(i): return [left[i], top[i]])), "quad": rng.randi_range(0, 3), "shp": 0.0,
			"weapon_odds": [_gun(0, hit, 1, 20, 0.0, take)]}.merged(_called(KEYS[n % 3]) if n % 4 == 0 else {})), 1.0, [720.0, 420.0][n % 2])
		var now := int(Campaign.hull_text(hp))
		var drop := now - int(tc.forecast.hull.after)
		var plates := _plates()
		var most := {}
		for part: Dictionary in tc.pinned_data.sections:
			most[part.label.to_lower()] = int(part.hp)
		var sum: int = plates.values().reduce(func(a, b): return a + b, 0)
		var kept: bool = plates.keys().all(func(zk): return plates[zk] > 0 and plates[zk] <= int(most.get(zk, now)))
		var figure := _words("hull_left")
		if sum != (drop if take > 0.0 else 0) or not kept or (not figure.is_empty() and int(figure[0]) != now - sum):
			bad.append([hp, take, plates, most, figure])
		spills += 1 if plates.size() > 1 else 0
		fractions += 1 if hp != floorf(hp) else 0
	check(bad.is_empty(), "500 seeded cards: the plates add up to the drop in hull (%s)" % [bad.slice(0, 3)])
	check(spills > 100 and fractions > 150, "%d of them spill past one section and %d stand on part of a point" % [spills, fractions])
	# Issue 4742, review round 1: Edge of Winter's Oath lance on a Hullbreaker wrecker the battery had already hit.
	_pin(_foe({"shp": 6.7392, "shMax": 20.0, "exp_shields": 4, "weapon_odds": [_gun(0, 90, 1, 20, 3.8, 8.0)]}))
	check(_words("sh_loss") == ["-4"], "3.8 off a shield of 6.7392 is 4, as both hovers say (%s)" % [_words("sh_loss")])
	var apart := _shield_sums()
	check(apart > 60, "%d of those would differ by the pools' whole points" % apart)


# The shield's figure is the one its own hover and the volley's say, on any part of a point.
func _shield_sums() -> int:
	var rng := RandomNumberGenerator.new()
	rng.seed = 47
	var bad := []
	var apart := 0   # where the difference of two rounded pools would say something else
	for _n in 300:
		var pool := rng.randf_range(4.0, 60.0)
		var take := rng.randf_range(0.6, pool * 0.6)
		_pin(_foe({"shp": pool, "shMax": 60.0, "exp_shields": roundi(take), "weapon_odds": [_gun(0, 90, 1, 20, take, 3.0)]}))
		var said := _words("sh_loss")
		apart += 1 if int(pool) - roundi(pool - take) != roundi(take) else 0
		if said != ["-%d" % roundi(take)] or tc.hits.filter(func(x): return str(x.tip).ends_with("shield, about %d less than now." % roundi(take))).size() != 1 or not tc.hits.any(func(x): return str(x.tip).contains(": %d to shields, " % roundi(take))):
			bad.append([pool, take, said, tc.hits.map(func(x): return x.tip).filter(func(tip): return tip.contains("shield"))])
	check(bad.is_empty(), "300 shields on part of a point: the card and both hovers name one loss (%s)" % [bad.slice(0, 2)])
	return apart


func _struck() -> void:
	# [what the card knows, the volley's hull damage, the plates]: 8 hull in PROW, 10 in MID and 8 in ENG.
	for case: Array in [
			[{"quad": 0}, 6.0, {"prow": 6}], [{"quad": 1}, 6.0, {"mid": 6}], [{"quad": 2}, 6.0, {"eng": 6}], [{"quad": 3}, 6.0, {"mid": 6}],
			[{"quad": 0, "face_sec": "eng"}, 6.0, {"eng": 6}], [{"quad": 0, "face_sec": "prow", "called_sec": ""}, 6.0, {"prow": 6}],
			[_called("eng").merged({"quad": 0, "face_sec": "prow"}), 6.0, {"eng": 6}], [{"quad": 0, "called": _called("eng").called}, 6.0, {"eng": 6}], [_called("mid").merged({"quad": 0, "face_sec": "prow"}), 6.0, {"mid": 6}],
			# 17 on ENG: its own 8, and the 9 over in the proportions of the 8 and 10 that still stand.
			[_called("eng").merged({"quad": 0, "face_sec": "prow"}), 17.0, {"prow": 4, "mid": 5, "eng": 8}],
			[{"quad": 0}, 17.0, {"prow": 8, "mid": 5, "eng": 4}]]:
		_pin(_foe({"weapon_odds": [_gun(0, 90, 1, 20, 12.0, case[1])]}.merged(case[0], true)))
		check(_plates() == case[2], "%s taking %d loses %s (%s)" % [case[0], int(case[1]), case[2], _plates()])
	# In a part the hull already lost comes first, then what goes, then what may, then what stays, from the guns' side on.
	for part: Dictionary in tc.impact.parts:
		var runs: Array = ["gone", "dense", "sparse", "stays"].map(func(run): return part[run])
		check(range(3).all(func(i): return absf(runs[i].end.x - runs[i + 1].position.x) < 0.01) and absf(runs[0].position.x - part.zone.position.x) < 0.01 and absf(runs[3].end.x - part.zone.end.x) < 0.01
			and absf(runs[0].size.x / part.zone.size.x - 1.0 + float(part.hp) / part.max) < 0.01 and absf(runs[1].size.x / part.zone.size.x - float(part.loss) / part.max) < 0.01,
			"%s is hollow, striped and whole in the shares of its hull (%s)" % [part.k, runs])


func _firm() -> void:
	# [hit chance, shots, average hull damage] a gun, on 26 hull with the shield down, and: may the stripes be wide?
	var wide := 0
	for case: Array in [
			[[[90, 1, 8.0]], true], [[[51, 1, 8.0]], true], [[[50, 1, 8.0]], false], [[[40, 1, 8.0]], false],
			[[[90, 1, 36.0]], true], [[[40, 1, 36.0]], false], [[[62, 2, 26.0]], false],   # both of two at 62% must land: 38%
			[[[40, 1, 14.0], [40, 1, 14.0]], false], [[[80, 1, 2.0], [40, 1, 2.0]], true]]:
		var guns: Array = range(case[0].size()).map(func(i): return _gun(i, case[0][i][0], case[0][i][1], 20, 0.0, case[0][i][2]))
		_pin(_foe({"shp": 0.0, "weapon_odds": guns, "bearing": guns.size()}))
		var dense: float = tc.impact.parts.reduce(func(sum, part): return sum + part.dense.size.x, 0.0)
		check((dense > 0.5) == case[1] and (tc.impact.tags.size() > 0), "%s: wide stripes %s (%.1f px, %s)" % [case[0], case[1], dense, tc.forecast.hull])
	# Over a grid of volleys: never wide for a gun that misses as often as it hits, the wide part is the plate's own figure, and both together are
	# all that can go if every shot hits.
	var bad := []
	for hit in range(5, 101, 5):
		for average: float in [0.3, 2.0, 7.4, 12.0, 25.0, 31.0]:
			for shots: int in [1, 3]:
				_pin(_foe({"shp": 0.0, "weapon_odds": [_gun(0, hit, shots, 9, 0.0, average)]}))
				var dense := 0.0
				var both := 0.0
				for part: Dictionary in tc.impact.parts:
					dense += part.dense.size.x / part.zone.size.x * part.max
					both += (part.dense.size.x + part.sparse.size.x) / part.zone.size.x * part.max
				var lost: int = _plates().values().reduce(func(a, b): return a + b, 0)
				var every := clampi(roundi(average * 100.0 / hit), lost, 26)
				var likely: bool = hit > 50 and tc.forecast.hull.word != "POSSIBLE"
				wide += 1 if likely else 0
				if absf(dense - (lost if likely else 0)) > 0.01 or absf(both - every) > 1.01 or both < lost - 0.01:
					bad.append([hit, average, shots, dense, both, lost, every, tc.forecast.hull.word])
	check(bad.is_empty() and wide > 40, "240 volleys stripe what they may claim, %d of them wide (%s)" % [wide, bad.slice(0, 4)])


# ---------------------------------------------------------------- 5. the odds, against the rules' own shots

func _odds() -> void:
	# Six battles, each with rules of its own: the duels are set up here, then every battle's volleys are fired on a thread.
	var rng := RandomNumberGenerator.new()
	rng.seed = 4742
	var duels := []
	var battles := []
	for n in 6:
		var api := API.new()
		check(api.load_rules() == "", "the rules load")
		api.new_battle_scenario(["s1", "s5", "s12"][n % 3], 4742 + n)
		battles.append([api, []])
		for me: Dictionary in api.R.alive("player"):
			for foe: Dictionary in api.R.alive("enemy"):
				if battles[n][1].size() < 12 and duels.size() < 60 and not api.R.jt(foe.get("isSq")) and not api.R.jt(me.get("isSq")):
					var duel := _duel(api.R, me, foe, duels.size(), rng)
					if not duel.is_empty():
						duels.append(duel)
						battles[n][1].append(duel)
	var threads := []
	for battle: Array in battles:
		threads.append(Thread.new())
		threads[-1].start(_fire_all.bind(battle[0].R, battle[1]))
	while threads.any(func(t: Thread) -> bool: return t.is_alive()):
		await process_frame
	for t: Thread in threads:
		t.wait_to_finish()
	var shown := 0
	var up := 0
	var over := []
	for duel: Dictionary in duels:
		_pin(duel.plan)
		var said := " ".join(_words("kill_odds"))
		var truth: float = duel.get("truth", -1.0)
		var shield := float(duel.plan.shp) > 0.0
		if said != "":
			shown += 1
			up += 1 if shield else 0
		if truth < 0.0 or int(said) / 100.0 > truth + 3.0 * sqrt(maxf(truth * (1.0 - truth), 1.0 / TRIALS) / TRIALS) or tc.impact.kill != (tc.forecast.hull.word != "") \
				or (_words("kill_word") == ["KILLS"] and truth < 1.0) or (said != "" and shield and not said.ends_with("+") and said != "100%"):
			over.append([duel.plan.name, _words("kill_word"), said, truth])
	check(duels.size() == 60 and shown >= 25 and up >= 5, "%d real volleys: %d show odds, %d of them through a shield" % [duels.size(), shown, up])
	check(over.is_empty(), "no card promises more than 2,000 real volleys do (%s)" % [over.slice(0, 4)])
	# The percent is the bound rounded down, never up, and 100 is for a certain kill alone.
	var bad := []
	for hit in range(1, 101):
		for shots: int in [1, 2]:
			for shield: float in [0.0, 3.0]:
				_pin(_foe({"shp": shield, "hp": 5.0, "weapon_odds": [_gun(0, hit, shots, 20, minf(shield, 1.0), 40.0 * hit / 100.0)]}))
				var fk: Dictionary = tc.forecast.hull
				var said := " ".join(_words("kill_odds"))
				var ring: Dictionary = tc.impact.rings.filter(func(r): return not r.has("sight"))[0]
				var sure: bool = fk.word == "DESTROYED"
				if int(said) > float(fk.odds) * 100.0 + 0.001 or int(said) < float(fk.odds) * 100.0 - 1.001 or (int(said) == 100) != sure or said.begins_with("0") or absf(ring.part - int(said) / 100.0) > 0.001:
					bad.append([hit, shots, shield, said, fk])
				if said != "" and said.ends_with("+") != (shield > 0.0 and not sure):
					bad.append([hit, shots, shield, said])
	check(bad.is_empty(), "the percent and its ring are the least the odds can be, with a + behind a shield (%s)" % [bad.slice(0, 3)])


# One ship two hexes from another with a gun that bears, or {}: both as they stand, the guns, and the card's data. Leaves them unchanged.
func _duel(R, me: Dictionary, foe: Dictionary, n: int, rng: RandomNumberGenerator) -> Dictionary:
	var kept := [me.duplicate(true), foe.duplicate(true)]
	var everyone: Array = R.B["units"]
	R.B["units"] = [me, foe]   # a duel, so 2,000 volleys put back two ships and not twelve
	me.merge({"q": foe["q"] - 2, "r": foe["r"]}, true)
	var guns := []
	for face in 6:
		if guns.is_empty():
			me["facing"] = face
			guns = range(me["weapons"].size()).filter(func(i): return me["weapons"][i]["k"] != "flak" and R.canFire(me, me["weapons"][i], foe))
	var out := {}
	if not guns.is_empty():
		foe["shp"] = roundf(float(R.z0(foe["shMax"])) * [0.0, 0.0, 0.25, 0.5][n % 4])
		R.syncShields(foe)
		# Hull near what the volley does on average, so the odds are open.
		foe["hp"] = clampf(roundf(float(_plan(R, me, foe, guns).exp_hull) * rng.randf_range(0.5, 1.15)), 1.0, float(foe["maxHp"]))
		out = {"me": me, "foe": foe, "stand": [me.duplicate(true), foe.duplicate(true)], "guns": guns, "plan": _plan(R, me, foe, guns).merged({"code": "C14s_23", "name": str(foe["name"])}, true)}
	R.B["units"] = everyone
	_put_back([me, foe], kept)
	return out


func _put_back(ships: Array, as_they_were: Array) -> void:
	for i in 2:
		ships[i].clear()
		ships[i].merge(as_they_were[i].duplicate(true))


# The card's data for this volley, as the battle writes it (hud_model.gd target_info, then target_card.gd volley_of).
func _plan(R, me: Dictionary, foe: Dictionary, guns: Array) -> Dictionary:
	var shots: Dictionary = R.previewVolley(me, guns, foe, null, [])
	var rows := guns.map(func(i): return {"i": i, "name": "Gun %d" % i, "kind": str(me.weapons[i]["k"]), "arc": "F", "ready_fire": true, "hit": int(shots[i].hit), "dmg": 1, "why": "", "best": false,
		"shots": int(me.weapons[i]["shots"]), "dmg_mult": roundi(shots[i].dmgMult), "sh_take": float(shots[i].shield), "hl_take": float(shots[i].hull)})
	return TargetCard.volley_of(_foe({"id": str(foe["id"]), "hp": float(foe["hp"]), "maxHp": float(foe["maxHp"]), "shp": float(R.z0(foe.get("shp"))), "shMax": float(R.z0(foe["shMax"])), "sh": foe["sh"],
		"sections": [], "quad": int(shots[guns[0]].quad), "bearing": guns.size(), "weapon_odds": rows}), R, me, foe)


# Fires every duel of one battle 2,000 times and notes how often the target dies ("truth"). Runs on a thread, on rules of its own.
func _fire_all(R, duels: Array) -> void:
	for duel: Dictionary in duels:
		var ships := [duel.me, duel.foe]
		R.B["units"] = ships
		var marks: Variant = R.B["tr"].duplicate(true) if R.B.get("tr") is Dictionary else null
		var dead := 0
		for _n in TRIALS:
			_put_back(ships, duel.stand)
			if marks != null:
				R.B["tr"] = marks.duplicate(true)
			R.B["over"] = null
			R.events.clear()
			for i: int in duel.guns:
				if not R.jt(duel.foe.get("dead")):
					R.fireWeapon(duel.me, i, duel.foe, {})
			dead += 1 if R.jt(duel.foe.get("dead")) or float(duel.foe["hp"]) <= 0.0 else 0
		duel["truth"] = float(dead) / TRIALS


# ---------------------------------------------------------------- 6 and 7. no arrows, and clicks

func _arrows() -> void:
	check(not tc.has_method("_draw_arrow"), "the card has nothing to draw an arrow with")
	for d: Dictionary in [_foe(), _foe({"shp": 0.0}), _foe({"returns": {"gun": "Ion lance", "hit": 52, "dmg": 9, "guns": 1}}), _foe(_called("mid")), _reachless(), _own()]:
		for slot: float in [720.0, 400.0]:
			_pin(d, 1.0, slot)
			check(not tc.meters.any(func(m): return m.has("arrow")) and not tc.items.any(func(it): return it.role == "post" or str(it.t).contains("->") or str(it.t).contains("→")) and tc.meters.size() > 0,
				"%s in %d px: no arrow on the card" % [d.name, int(slot)])


func _clicks() -> void:
	var aims := []
	var toggles := []
	tc.called_selected.connect(func(sec: String) -> void: aims.append(sec))
	tc.weapon_toggled.connect(func(wi: int) -> void: toggles.append(wi))
	var three := range(3).map(func(i): return _gun(i, 82 - i * 9, 3, 8, 1.0, 2.0))
	for slot: float in [720.0, 400.0]:
		for code: String in HULLS:
			for lost in range(-1, 3):
				var rows := [[8, 10], [10, 11], [8, 9]]
				if lost >= 0:
					rows[lost][0] = 0
				_pin(_foe({"code": code, "weapon_odds": three, "bearing": 3, "sections": _secs(rows), "hp": float(rows[0][0] + rows[1][0] + rows[2][0])}), 1.0, slot)
				for i in 3:
					aims.clear()
					_press(tc.section_rects[KEYS[i]].get_center())
					check(aims == ([] if i == lost else [KEYS[i]]), "%s, %d px: the middle of %s %s (%s)" % [code, int(slot), KEYS[i], "is lost and calls nothing" if i == lost else "calls it", aims])
				for tag: Dictionary in tc.impact.tags:
					aims.clear()
					_press(tag.r.get_center())
					check(aims == [tag.k], "%s, %d px: the plate on %s calls it (%s)" % [code, int(slot), tag.k, aims])
				check(not tc.hits.filter(func(x): return x.act == "" and str(x.tip).begins_with("Called shots are optional")).is_empty(), "%s: the hint that a called shot is optional is on the well" % code)
	_pin(_foe({"weapon_odds": three, "bearing": 3}))
	for g: int in 3:
		var row: Dictionary = tc.hits.filter(func(x): return x.get("wrow", -1) == g)[0]
		for at: Vector2 in [tc.gun_icons[g].r.get_center(), row.r.get_center(), Vector2(row.r.end.x - 8.0, row.r.get_center().y)]:
			toggles.clear()
			_press(at)
			check(toggles == [g], "a click at %s on gun %d's row toggles it once (%s)" % [at, g, toggles])
	# The middle of the bow is the shield's: the pointer comes off a gun onto it, reads the shield, and a click there toggles nothing.
	var said := []
	tc.hover_tip.connect(func(words: String, _at: Vector2) -> void: said.append(words))
	for k: float in [0.9, 1.0, 1.15, 1.3]:
		for n in range(1, 7):
			_pin(_foe({"weapon_odds": range(n).map(func(i): return _gun(i, 80, 3, 8, 3.0, 4.0)), "bearing": n}), k)
			var bow: Vector2 = tc.meters.filter(func(m): return m.has("curve"))[0].curve[20]
			aims.clear()
			toggles.clear()
			said.clear()
			for at: Vector2 in [tc.gun_icons[0].r.get_center(), bow]:
				var move := InputEventMouseMotion.new()
				move.position = at
				tc._on_pinned_gui_input(move)
			_press(bow)
			check(said.size() == 2 and said[1].begins_with("12 of 18 shield left") and aims.is_empty() and toggles.is_empty(), "scale %.2f, %d guns: the bow at %s is the shield's (%s, %s, %s)" % [k, n, bow, said, aims, toggles])
	_pin(_foe({"weapon_odds": three, "bearing": 3}))
	# The hovers the picture leans on.
	var tips := " ".join(tc.hits.map(func(x): return x.tip))
	for words: String in ["This volley leaves about 20 of 30 hull.", "Prow loses about 6 of 8 hull. Click to aim here.", "26 of 30 hull left, with armor 20% and evasion 10.", "of 18 shield left, and your shot meets the prow side."]:
		check(tips.contains(words), "a hover says \"%s\" (%s)" % [words, tips])
	three.append(_gun(3, 0, 4, 3, 0.0, 0.0, {"ready_fire": false, "hit": -1, "reason": "Point defense"}))
	for slot: float in [720.0, 400.0]:
		for more: Dictionary in [{}, {"hp": 6.0}]:
			_pin(_foe({"weapon_odds": three, "bearing": 3}.merged(more)), 1.0, slot)
			check(tc.hits.filter(func(x): return str(x.tip).contains("Spark flak is point defense.")).size() == 1 and tc.hits.all(func(x): return str(x.tip).count(". ") <= 1), "%d px, %s: a gun that stays out says why, once" % [int(slot), more])
	check(tc.hits.all(func(x): return str(x.tip).count(". ") <= 1 and str(x.tip) != "" and not str(x.tip).contains("  ")), "every hover is one or two sentences")


# ---------------------------------------------------------------- 8. the cards with no volley

static func _reachless() -> Dictionary:
	return _foe({"name": "Out of reach", "bearing": 0, "exp_shields": 0, "exp_hull": 0, "line": "Out of range", "returns": {"gun": "Ion lance", "hit": 52, "dmg": 9, "guns": 1},
		"weapon_odds": [_gun(0, 0, 1, 20, 0.0, 0.0, {"ready_fire": false, "hit": -1, "reason": "Out of range (16 hexes, range 5)"})]})


static func _own() -> Dictionary:
	return _foe({"name": "Your own ship", "side": "player", "bearing": 0, "weapon_odds": [], "called": {}, "can_call": false})


func _others() -> void:
	for d: Dictionary in [_reachless(), _own()]:
		_pin(d)
		check(tc.impact.is_empty() and tc.forecast.is_empty() and not tc.wide, "%s: no picture and no forecast" % d.name)
		var was: Array = BEFORE.get(d.name, [[0, 0], [], []])
		var items: Array = tc.items.map(func(it): return [it.role, it.t, roundi(it.x), roundi(it.y)])
		var near: bool = items.size() == was[1].size() and range(items.size()).all(func(i): return items[i].slice(0, 2) == was[1][i].slice(0, 2) and absi(items[i][2] - was[1][i][2]) <= 2 and absi(items[i][3] - was[1][i][3]) <= 2)
		check(near, "%s: every word is where it was (%s)" % [d.name, items])
		var hits: Array = tc.hits.map(func(x): return [x.act, str(x.tip).left(24)])
		check(hits == was[2], "%s: every hover and click is what it was (%s)" % [d.name, hits])
		check(absf(tc.pinned_card.size.x - was[0][0]) <= 2.0 and absf(tc.pinned_card.size.y - was[0][1]) <= 2.0, "%s: the card is as big as it was (%s)" % [d.name, tc.pinned_card.size])


# ---------------------------------------------------------------- 9 and 10. a clean log, and the attack list

func _clean_log() -> void:
	_pin(_foe())
	var part: Dictionary = tc.impact.parts[0]
	var from := log_errors.lines.size()
	var draws := [0]
	tc.pinned_card.draw.connect(func() -> void: draws[0] += 1)
	for width in range(1, 301):
		# The same section at this width, split where slivers come from: next to nothing lost, next to nothing left, and odd points.
		var parts := []
		for split: Array in [[135, 135, 1, 1], [135, 1, 1, 1], [135, 134, 60, 61], [9, 5, 2, 3], [135, 135, 134, 135], [26, 13, 0, 13]]:
			tc.impact["firm"] = split[2] > 0
			parts.append(tc._hull_part("mid", Rect2(part.zone.position, Vector2(width, part.zone.size.y * (1.0 if width % 2 else 0.03))), part.mask, split[1], split[0], split[2], split[3]))
		tc.impact["parts"] = parts
		tc.pinned_card.queue_redraw()
		await process_frame
	check(draws[0] >= 290, "the card drew %d times" % draws[0])
	check(log_errors.lines.size() == from, "sections from 1 to 300 px draw with no engine error (%d, %s)" % [log_errors.lines.size() - from, log_errors.lines.slice(from, from + 2)])


func _attacks() -> void:
	# A torpedo on 5 hull behind a shield: nothing sure can be said, so the ring is empty and no figure stands in it.
	for shield: float in [6.0, 0.0]:
		_pin(_foe({"hp": 5.0, "shp": shield, "weapon_odds": [_gun(4, 90, 1, 20, 0.0, 18.0)]}))
		var ring: Dictionary = tc.impact.rings.filter(func(r): return not r.has("sight"))[0]
		check(_words("kill_odds").is_empty() and _words("kill_word") == ["MAY KILL"] and ring.part == 0.0 and not tc.items.any(func(it): return str(it.t).begins_with("0")), "a lone torpedo shows a skull in an empty ring and no 0%% (%s)" % [_words("kill_odds")])
	# A burn's rehearsal of that torpedo on a raised card too low for it, where only this pill says how well the shot is aimed.
	for returns: Dictionary in [{}, {"gun": "Ion lance", "hit": 50, "dmg": 9, "guns": 1}]:
		_pin(_foe({"hp": 5.0, "shp": 6.0, "burn_line": "2-hex burn: 1 of 1 guns", "returns": returns, "weapon_odds": [_gun(4, 90, 1, 20, 2.0, 18.0)]}), 1.3, 345.0, 190.0)
		check(tc.squeeze == 1 and _words("best") == ["90%", "to hit"] and _words("kill_word") == ["MAY KILL"] and _faults().is_empty(), "a squeezed burn card keeps its hit chance (%s, %s)" % [tc.items.map(func(it): return it.t), _faults()])
	# The same rehearsal on a ship with no shield, which has odds to show: the skull and its ring stand in the lowest well, with both pills.
	for k: float in [0.9, 1.0, 1.15, 1.3]:
		for room: float in [190.0, 100.0]:   # the second is less than any card needs, so this is as low as the picture goes
			for more: Dictionary in [{}, {"regen_tag": "+3/rd · RISES", "name": "Silent Procession", "hp": 5.0, "sections": _secs([[2, 10], [0, 11], [3, 9]])}]:
				_pin(_foe({"hp": 5.0, "shp": 0.0, "shMax": 0.0, "burn_line": "2-hex burn: 1 of 1 guns", "returns": {"gun": "Ion lance", "hit": 50, "dmg": 18, "guns": 1}, "weapon_odds": [_gun(0, 90, 1, 20, 0.0, 18.0)]}.merged(more, true)), k, 345.0, room)
				var skull: Array = tc.impact.marks.filter(func(m): return m.id == "skull" and m.r.has_area())
				var ring: Array = tc.impact.rings.filter(func(r): return is_equal_approx(r.part, 0.9))
				check(tc.squeeze == 1 and skull.size() == 1 and ring.size() == 1 and _words("kill_odds") == ["90%"] and _words("kill_word") == ["MAY KILL"] and _words("best") == ["90%", "to hit"] and _words("returns") == ["18", "return fire"] and _faults().is_empty(),
					"scale %.2f, room %d, %s: a squeezed kill keeps its skull, its ring and both pills (%s, %s, %s)" % [k, int(room), tc.pinned_data.name, skull, ring, _faults()])
	# With no guns in the well, the skull and its words fill the column, and what the hull has and the volley's total are still in it.
	for case: Array in [[0.0, 190.0], [6.0, 190.0], [0.0, 0.0]]:
		_pin(_foe({"hp": 5.0, "shp": case[0], "weapon_odds": [_gun(0, 90, 1, 20, 2.0, 18.0)]}), 1.3, 345.0, case[1])
		var column: Rect2 = tc.meters.filter(func(m): return m.key == "hull")[0].pill
		var tips := {}
		for x in range(int(column.position.x) + 1, int(column.end.x), 3):
			for y in range(int(column.position.y) + 1, int(column.end.y), 3):
				tips[str(tc.hits[tc._hit_at(Vector2(x, y))].tip)] = true
		check(tc.impact.kill and tips.keys().any(func(tip): return tip.begins_with("5 of 30 hull left") and tip.contains(" damage on average")) and tips.size() >= 2, "shield %d, room %d: the pointer finds the hull and the total by the skull (%s)" % [int(case[0]), int(case[1]), tips.keys()])
	# A hull with no picture: no slice to click where there is nothing to see, and a plate that says its loss still calls its section.
	for slot: float in [720.0, 400.0]:
		_pin(_foe({"code": "no_such_hull", "weapon_odds": [_gun(0, 90, 1, 20, 8.0, 0.0)]}), 1.0, slot)
		check(tc.impact.base == null and not tc.hits.any(func(x): return x.act == "called") and not tc.hits.any(func(x): return str(x.tip).contains("Called shots")), "%d px: no picture, nothing to click (%s)" % [int(slot), tc.hits.map(func(x): return x.act)])
		_pin(_foe({"code": "no_such_hull", "weapon_odds": [_gun(0, 90, 1, 20, 0.0, 6.0)]}), 1.0, slot)
		check(_plates() == {"prow": 6} and tc.hits.filter(func(x): return x.act == "called").map(func(x): return x.arg) == ["prow"], "%d px: and its plate calls the prow (%s)" % [int(slot), _plates()])
	# A gun taken out before any battle has written its figures says its name.
	var bare := _gun(1, -1, 1, 1, 0.0, 0.0, {"ready_fire": false, "excluded": true})
	bare.erase("shots")
	bare.erase("dmg_mult")
	_pin(_foe({"weapon_odds": [_gun(0, 90, 1, 20, 12.0, 8.0), bare]}))
	check(_words("weapon_off") == ["Heavy sear", "OFF"] and _faults().is_empty(), "a gun with no figures says its name (%s, %s)" % [_words("weapon_off"), _faults()])
	# A 40% shot of 20 on 5 hull averages it to nothing, and leaves it alive six times in ten.
	_pin(_foe({"hp": 5.0, "shp": 0.0, "weapon_odds": [_gun(0, 40, 1, 20, 0.0, 8.0)]}))
	check(tc.forecast.hull.after == 0.0 and _words("kill_odds") == ["40%"] and _words("kill_word") == ["MAY KILL"] and tc.impact.parts.all(func(part): return part.dense.size.x == 0.0), "an even worse than even kill is never striped wide")
	# The bow is gone, and the volley comes in over it.
	_pin(_foe({"hp": 18.0, "sections": _secs([[0, 10], [10, 11], [8, 9]]), "quad": 0}))
	check(_plates() == {"mid": 4, "eng": 4} or _plates() == {"mid": 5, "eng": 3}, "a shot over a lost bow takes hull that is still there (%s)" % _plates())
	# One point left of 135, and a hull damage under a point.
	_pin(_foe({"hp": 1.0, "maxHp": 135.0, "shp": 0.0, "sections": _secs([[40, 45], [40, 45], [40, 45]]), "weapon_odds": [_gun(0, 90, 1, 20, 0.0, 18.0)]}))
	check(_plates().values() == [1] and _words("kill_word") == ["MAY KILL"], "the last point of 135 is on one plate (%s)" % _plates())
	_pin(_foe({"weapon_odds": [_gun(0, 90, 1, 20, 0.0, 0.0)]}))
	check(_plates().is_empty() and _words("hull_left") == ["26"], "a volley that does no hull damage has no plate and no -0")
	# A ship that may rise again is never sure to die.
	_pin(_foe({"hp": 5.0, "shp": 0.0, "weapon_odds": [_gun(0, 100, 1, 20, 0.0, 40.0)], "rebuilds": TargetCard.REBUILDS}))
	check(_words("kill_word") == ["MAY KILL"] and _words("kill_odds") == ["65%"], "a sure hit on a ship that may rise again: %s %s" % [_words("kill_word"), _words("kill_odds")])
	_pin(_foe({"hp": 5.0, "shp": 0.0, "weapon_odds": [_gun(0, 100, 1, 20, 0.0, 40.0)]}))
	check(_words("kill_word") == ["KILLS"] and _words("kill_odds") == ["100%"], "and on one that cannot: %s" % [_words("kill_word")])
	# A bow is whole for a shield that may hold, and broken for one that likely falls.
	for case: Array in [[90, 11.9, "EXPECTED", 0.0], [40, 5.4, "POSSIBLE", 12.0 / 18.0], [90, 3.0, "", 9.0 / 18.0]]:
		_pin(_foe({"weapon_odds": [_gun(1, case[0], 1, 14, case[1], 0.0)], "sh": [12, 12, 12, 12]}))
		var m: Dictionary = tc.meters.filter(func(x): return x.key == "sh")[0]
		check(m.word == case[2] and is_equal_approx(m.shown, case[3]), "a volley that %s the shield keeps %.2f of the bow whole (%s)" % [case[2], case[3], m.shown])
	_pin(_foe({"shp": 0.0}))
	check(not tc.meters.any(func(m): return m.has("curve")) and _words("sh_loss").is_empty(), "a shield that is down has no bow and no figure")
	# A wing: one shape, one plate, nothing to call.
	_pin(_foe({"code": "d_scythe_s", "sections": [], "called": {}, "can_call": false, "shp": 0.0, "shMax": 0.0}))
	check(tc.impact.parts.size() == 1 and _plates() == {"": 8} and tc.section_rects.is_empty() and not tc.hits.any(func(x): return str(x.tip).contains("Called shots")) and _faults().is_empty(), "a wing is one shape with one plate (%s)" % [_faults()])
	# The pointer rests while the slot grows by a pixel and the guns move into the well, and while a gun is clicked out.
	var three := range(3).map(func(i): return _gun(i, 82 - i * 9, 3, 8, 1.0, 2.0))
	_pin(_foe({"weapon_odds": three, "bearing": 3}), 1.0, 575.0)
	check(not tc.wide, "575 px is the narrow form")
	var move := InputEventMouseMotion.new()
	move.position = tc.section_rects.eng.get_center()
	tc._on_pinned_gui_input(move)
	_pin(_foe({"weapon_odds": three, "bearing": 3}), 1.0, 576.0)
	tc._sync_hover()
	check(tc.wide and tc._hover_hit == tc._hit_at(tc._hover_at - tc.pinned_card.position), "at 576 px the guns move in and the hover asks again")
	move.position = tc.gun_icons[1].r.get_center()
	tc._on_pinned_gui_input(move)
	three[1].merge({"ready_fire": false, "excluded": true, "hit": -1}, true)
	var said := []
	tc.hover_tip.connect(func(words: String, _at: Vector2) -> void: said.append(words))
	_pin(_foe({"weapon_odds": three, "bearing": 2}), 1.0, 576.0)
	tc._sync_hover()
	check(not said.is_empty() and said[-1] == "Heavy sear flank battery is out of this volley. Click to add it back." and _words("weapon_off") == ["3x8", "OFF"], "a gun clicked out under a still pointer says how to add it back (%s, %s)" % [said, _words("weapon_off")])
	tc.unpin()
	check(tc.impact.is_empty() and tc.items.is_empty(), "closing the card drops the picture")


# ---------------------------------------------------------------- 11. a gun taken out of a real volley

# The card as battle_forecast.gd builds it: this ship's `kept` guns on that foe from `stand`, with every other gun that bears taken out.
func _live_card(R, units: Dictionary, me: Dictionary, foe: Dictionary, stand: Dictionary, kept: Array) -> void:
	var from: Dictionary = R.stateView(me, stand)
	var tu: Dictionary = units[str(foe["id"])]
	var d := HudModel.target_info(R, R.TB, {"id": str(foe["id"]), "su": units[str(me["id"])], "u": tu, "ru": me, "foe": foe, "d": {"hp": tu["hp"], "sh": tu["sh"]}, "code": "C14s_23", "guns": kept, "shot": stand,
		"volley": R.previewVolley(from, kept, foe, null, []), "armed": -1, "aimed": [], "planned": true, "burn_line": "", "blocked": {"any": false, "reason": "", "text": ""}, "parts": ShipSections.read(tu),
		"fire": {"verb": "Fire"}, "burning": false, "called": HudModel.called_info(R, foe, "")})
	_pin(TargetCard.volley_of(d, R, from, foe))


func _live() -> void:
	var api := API.new()
	check(api.load_rules() == "", "the rules load")
	var bad := []
	var seen := 0
	for scenario: String in ["s1", "s5", "s12"]:
		api.new_battle_scenario(scenario, 1)
		var R = api.R
		var units := {}
		for u: Dictionary in api.view()["units"]:
			units[str(u["id"])] = u
		for me: Dictionary in R.alive("player"):
			for foe: Dictionary in R.alive("enemy").slice(0, 3):
				for face in 6:
					var stand := {"q": foe["q"] - 2, "r": foe["r"], "f": face, "cost": 0, "path": []}
					var from = R.stateView(me, stand)
					var guns: Array = range(me["weapons"].size()).filter(func(i): return me["weapons"][i]["k"] != "flak" and R.canFire(from, me["weapons"][i], foe))
					if guns.size() < 2:
						continue
					_live_card(R, units, me, foe, stand, guns)
					var before := _words("weapon")
					_live_card(R, units, me, foe, stand, guns.slice(1))
					seen += 1
					var out: Array = tc.pinned_data.weapon_odds.filter(func(wo): return wo.get("excluded", false)).map(func(wo): return int(wo.i))
					if out != [guns[0]] or before.size() != guns.size() or _words("weapon_off") != [before[0], "OFF"] or not _faults().is_empty():
						bad.append([me["name"], foe["name"], out, before, _words("weapon_off"), _faults()])
	check(seen >= 12 and bad.is_empty(), "%d live volleys: the gun taken out keeps its shots and damage beside OFF (%s)" % [seen, bad.slice(0, 3)])
