extends SceneTree
## Issue 4546 (Refs 4366), headless:
##   1. A defeat or an abandoned run offers "Play Again as <faction>" and "Pick a Faction"; a win still offers the next faction.
##      The saved action list of a defeat keeps no nextFac, because the saved campaign records hold that list.
##   2. "Affordable now" has a Spend Renown button right beside it, with the P key's own action.
##   3. The victory card shows the hull the free field patch really restored, one figure with the stop's own repair, and
##      nothing on RUN, in the save or on a victory resumed from a save.
##   4. The Chorus action names the graft it eats and asks first. Nothing is spent until the answer.
##   5. Enter, the number pad's Enter and Space each press the highlighted answer or Spend Renown, by real key events, never
##      the page's own Done or go button (RULEBOOK 9.3a).
##   6. The graft question keeps the keyboard through a resize, a scale change and a redraw, and with nothing highlighted those
##      keys go to Keep It, never out of the page. No engine ERROR line in the whole run.
##   7. All of it fits four windows at three UI scales, and the fit test catches a clipped and an off-screen control.
## Run: godot --headless --path godot --script res://ui/test/onboarding_ux2a_burn5_check.gd

const Guard := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const Manifest := preload("res://ui/campaign/fleet_manifest.gd")
const MapIntel := preload("res://ui/campaign/map_intel.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const StaticCaches := preload("res://render/static_caches.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const UiF2 := preload("res://ui/theme/ui_f2_theme.gd")

const SIZES := [Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(2560, 1440)]
const SCALES := [1.0, 1.15, 1.3]
const NARROW := Vector2i(1024, 768)   # under 1200 wide: the debrief's compact page

const CONFIRMS := [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE]

# The engine's own errors do not change the exit code, so the check counts them.
class ErrorLog extends Logger:
	var seen: Array[String] = []

	func _log_error(function: String, _file: String, _line: int, code: String, rationale: String, _editor_notify: bool, error_type: int, _script_backtraces: Array) -> void:
		var words := rationale if rationale != "" else code
		if error_type != Logger.ERROR_TYPE_WARNING: seen.append("%s: %s" % [function, words])


var errors := ErrorLog.new()
var C: Campaign
var ui: CampaignUI
var checks := 0
var fails := 0


func _init() -> void:
	OS.add_logger(errors)
	Guard.arm(self, "onboarding_ux2a_burn5_check", 180.0)
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		fails += 1
		print("FAIL: " + what)


func _frames(n := 4) -> void:
	for _i in n: await process_frame


func _resize(size: Vector2i, scale: float) -> void:
	root.size = size
	UiScale.set_player(scale)
	ui._dirty = true
	await _frames()


func _key(code: Key) -> void:
	var e := InputEventKey.new()
	e.keycode = code
	e.pressed = true
	ui._unhandled_input(e)


# A real key through the viewport: down, then up, so the highlighted button and the page both get their turn.
func _tap(code: Key) -> void:
	for down: bool in [true, false]:
		var e := InputEventKey.new()
		e.keycode = code
		e.physical_keycode = code
		e.pressed = down
		root.push_input(e)
		await process_frame
	await _frames()


func _run() -> void:
	root.size = SIZES[1]
	root.content_scale_size = Vector2i.ZERO
	C = Campaign.new()
	check(C.load_tables() == "", "the campaign tables load")
	C.persist_on = false
	C.fixed_clock = true
	C.teaching_tips = false
	ui = CampaignUI.new()
	ui.use_3d_map = false
	root.add_child(ui)
	ui.bind(C)
	ui.map3d.intel = MapIntel.new(C)   # Returning to the map needs its data, not the 3D hulls.
	ui.teaching.disabled = true
	await _frames()
	await _play_again()
	await _spend_renown()
	await _field_patch()
	await _graft()
	await _confirm_keys()
	await _graft_redraws()
	await _grid()
	UiScale.set_player(1.0)
	ui.queue_free()
	await _frames()
	StaticCaches.clear_all()
	check(errors.seen.is_empty(), "%d engine errors, first: %s" % [errors.seen.size(), errors.seen.slice(0, 1)])
	OS.remove_logger(errors)
	print("onboarding_ux2a_burn5_check: %d checks, %d failed" % [checks, fails])
	quit(1 if fails > 0 else 0)


func _new_run(fac: String) -> void:
	C.RUN = null
	C.SAVED_RUN = null
	C.modal_d = null
	C.META = C.migrateMeta(C.defaultMeta())
	C.META["opts"]["playtestAll"] = false
	C.rng.rnd_seed(4546)
	var admiral: String = C.ADMIRALS.keys().filter(func(id: String) -> bool: return C.ADMIRALS[id].get("fac", "sunward") == fac)[0]
	C.META["admirals"][admiral] = true
	C.newRun(admiral, fac)
	C.modal_d = null


# renown is the vault before the run ends; the cheapest reward decides whether anything is affordable.
func _end(fac: String, how: String, renown := 0.0) -> Control:
	_new_run(fac)
	C.META["renown"] = renown
	C.RUN["stats"] = {"battles": 3, "elites": 1, "bosses": 0, "kills": 9, "lost": 1}
	C.endRun(how == "win", how == "abandon")
	await _frames(6)
	return ui.debrief


func _shown(b: Button) -> String:
	return b.atr(b.text)


# ---------------------------------------------------------------- 1: play again

func _play_again() -> void:
	for size: Vector2i in [SIZES[1], NARROW]:
		await _resize(size, 1.0)
		for fac: String in C.RUN_FACTIONS:
			for how: String in ["loss", "abandon"]:
				var tag := "%s %s at %d wide" % [fac, how, size.x]
				var page := await _end(fac, how)
				var fac_name := str(C.FACTIONS[fac]["n"])
				check(page.primary.text == "Play Again as " + fac_name, tag + ": the main button replays the faction, reads " + page.primary.text)
				check(page.exits.map(_shown) == ["Pick a Faction", "Title Screen"] and page.exits[0].text == "Pick a faction",
					tag + ": Pick a Faction stays second: %s" % [page.exits.map(_shown)])
				check(not C.page["acts"].any(func(a: Array) -> bool: return a[0] == "nextFac"),
					tag + ": the action list saved in campaign records is unchanged")
				page.primary.pressed.emit()
				await _frames()
				check(C.page["kind"] == "admiral" and C.picked_faction == fac, tag + ": the button opens the same faction's desk")
				page = await _end(fac, how)
				page.exits[0].pressed.emit()
				await _frames()
				check(C.page["kind"] != "end" and C.page["kind"] != "title", tag + ": Pick a Faction opens the new run screen (%s)" % C.page["kind"])
		var won := await _end("sunward", "win")
		var next: String = C.page["data"]["next"]
		check(next != "sunward" and won.primary.text.to_lower() == ("Play as " + str(C.FACTIONS[next]["n"])).to_lower(),
			"a win at %d wide still offers the next faction: %s" % [size.x, won.primary.text])
		check(C.page["acts"].has(["nextFac", next, 1]), "a win still lists the next faction's action")


# ---------------------------------------------------------------- 2: spend renown

func _spend_renown() -> void:
	for size: Vector2i in [SIZES[1], NARROW]:
		await _resize(size, 1.0)
		var tag := "at %d wide" % size.x
		var poor := await _end("sunward", "loss", 0.0)
		check(poor.find_child("AffordableNow", true, false) == null and poor.find_child("SpendRenown", true, false) == null,
			tag + ": nothing affordable, no line and no button")
		var page := await _end("sunward", "loss", 500.0)
		var line := page.find_child("AffordableNow", true, false) as Label
		var b := page.find_child("SpendRenown", true, false) as Button
		check(line != null and b != null and line.text.begins_with("Affordable now: "), tag + ": the affordable line has its button")
		if line == null or b == null: continue
		check(_shown(b) == "Spend Renown" and b.is_visible_in_tree() and not b.disabled, tag + ": it reads Spend Renown and is live")
		var gap: float = b.get_global_rect().position.x - line.get_global_rect().end.x
		check(gap >= 0.0 and gap <= 20.0 * page.k and line.get_line_count() == 1 and _same_row(line, b), tag + ": it sits right beside the line (gap %.1f)" % gap)
		b.pressed.emit()
		await _frames()
		var by_button := [C.page["kind"], C.prog_tab, ui._end_return]
		await _end("sunward", "loss", 500.0)
		_key(KEY_P)
		await _frames()
		check(by_button == [C.page["kind"], C.prog_tab, ui._end_return] and by_button[0] != "end", tag + ": it does what P does: %s" % [by_button])
	# An unsaved result holds this way off the page like the others.
	C.persist_on = true
	C.save_path = "user://ux2a_4546_%d.json/no_such_folder/save.json" % OS.get_process_id()
	var held := await _end("sunward", "loss", 500.0)
	check(C.save_failure_open() and held.spend != null and held.spend.disabled, "a failed save holds Spend Renown")
	C.persist_on = false
	ui._campaign_action("quitWithoutSaving")
	await _frames()


func _same_row(a: Control, b: Control) -> bool:
	var ra := a.get_global_rect()
	var rb := b.get_global_rect()
	return ra.get_center().y > rb.position.y and ra.get_center().y < rb.end.y


# ---------------------------------------------------------------- 3: the field patch

# A real settled win (the stub battle's own path): every ship left the fight with short hull points missing.
func _win(fac: String, reward: Dictionary, short: float) -> Dictionary:
	_new_run(fac)
	var node: Dictionary = C.RUN["map"]["cols"][0][0]
	node["rw"] = reward
	C.RUN["pos"] = node["id"]
	C.RUN["curNode"] = node["id"]
	C.stub_start({"kind": "battle", "node": node["id"], "seed": 7, "campaign": true, "fac": "meridian", "obj": "rout", "enemies": [{"tpl": "h_picket"}]})
	var left := {}
	for u: Dictionary in C.B["units"]:
		if u["side"] != "player" or u.get("ship") == null: continue
		u["hp"] = maxf(1.0, float(C.derive(u["ship"])["maxHp"]) - short)
		left[u["ship"]["uid"]] = u["hp"]
	C.finishBattle("win")
	await _frames()
	var gained := 0.0
	for ship: Dictionary in C.RUN["fleet"]:
		if left.has(ship["uid"]): gained += float(ship["hp"]) - float(left[ship["uid"]])
	return {"gained": gained, "ships": left.size()}


func _patch_lines() -> Array:
	return ui.modal_box.find_children("*", "Label", true, false).filter(func(l: Label) -> bool: return l.text.begins_with("Field patch:"))


func _card_says(words: String) -> bool:
	return ui.modal_box.find_children("*", "Label", true, false).any(func(l: Label) -> bool: return l.text.contains(words))


func _field_patch() -> void:
	await _resize(SIZES[1], 1.0)
	for fac: String in ["sunward", "chorus"]:
		var material := "carapace" if fac == "chorus" else "hull"
		var won := await _win(fac, {"k": "cred"}, 1000.0)
		var lines := _patch_lines()
		var want := "Field patch: +%s %s across the fleet." % [C.numstr(won["gained"]), material]
		check(won["ships"] > 0 and won["gained"] > 0.0 and lines.size() == 1 and lines[0].text == want,
			"%s: the card gives the hull really restored: want \"%s\", got %s" % [fac, want, lines.map(func(l: Label) -> String: return l.text)])
		if not lines.is_empty():
			var tally := ui.modal_box.find_child("VictoryTally", true, false) as Control
			check(lines[0].get_theme_color("font_color") == preload("res://ui/theme/glass_shell.gd").VERD, fac + ": the line is green")
			check(tally != null and lines[0].get_index() == tally.get_index() + 1, fac + ": it is the line under the pay")
		check(not C.save_text().contains("fieldPatch") and not C.save_text().contains("patchHull")
			and not JSON.stringify(C.RUN).contains("fieldPatch"), fac + ": the figure is on no save and not on the run")
		C.resumeReward()
		await _frames()
		check(C.modal_d["kind"] == "victory" and _patch_lines().is_empty(), fac + ": a victory resumed from a save shows no figure")
		# A capped patch: one point missing on each ship is one point restored.
		won = await _win(fac, {"k": "cred"}, 1.0)
		lines = _patch_lines()
		check(won["gained"] == float(won["ships"]) and lines.size() == 1 and lines[0].text.contains("+%d " % won["ships"]), fac + ": the figure stops at full hull")
		won = await _win(fac, {"k": "cred"}, 0.0)
		check(_patch_lines().is_empty(), fac + ": an unhurt fleet has no line")
		# The stop's own repair joins the one figure.
		won = await _win(fac, {"k": "repair"}, 1000.0)
		lines = _patch_lines()
		check(lines.size() == 1 and lines[0].text == "Field patch: +%s %s across the fleet." % [C.numstr(won["gained"]), material]
			and not _card_says("Field repairs") and not _card_says("Regrowth"), "%s: patch and repair are one figure: %s" % [fac, lines.map(func(l: Label) -> String: return l.text)])
		C.resumeReward()
		await _frames()
		check(_patch_lines().is_empty() and _card_says("Regrowth: up to" if fac == "chorus" else "Field repairs: up to"), fac + ": a resumed repair stop keeps its own words")
	C.modal_d = null


# ---------------------------------------------------------------- 4: the graft

func _hold_page(grafts: Array) -> Manifest:
	_new_run("chorus")
	C.RUN["inventory"] = grafts.duplicate()
	for ship: Dictionary in C.RUN["fleet"]: ship["hp"] = 1.0
	C.fleetScreen("map")
	await _frames()
	ui.fleet_manifest.mode("doctrine")
	await _frames()
	return ui.fleet_manifest


func _with_meta(page: Manifest, meta: String) -> Button:
	var found := page.workspace.find_children("*", "Button", true, false).filter(func(b: Button) -> bool: return b.has_meta(meta))
	return found[0] if found.size() == 1 else null


func _ask(page: Manifest) -> void:
	_with_meta(page, "faction_action").pressed.emit()
	await _frames()


func _graft() -> void:
	var grafts := ["loaders", "gyro"]
	var page := await _hold_page(grafts)
	var graft_name: String = T3.title_case(C.modName(grafts[1]))
	check(page.workspace.find_children("*", "Label", true, false).any(
		func(l: Label) -> bool: return l.text == "Costs %s from the hold" % C.modName(grafts[1])), "Gorge names the cheaper graft before the first press")
	var before := C.save_text()
	await _ask(page)
	check(C.RUN["inventory"] == grafts and C.save_text() == before and C.page["kind"] == "fleet", "the first press spends nothing")
	var keep := _with_meta(page, "keep_graft")
	var spend := _with_meta(page, "spend_graft")
	check(keep != null and spend != null and _with_meta(page, "faction_action") == null, "the page asks, with two answers")
	if keep == null or spend == null: return
	check(spend.text == "Consume " + graft_name and page.workspace.find_children("*", "Label", true, false).any(
		func(l: Label) -> bool: return l.text == "Consume %s from the hold?" % graft_name), "the question and the button name the graft: " + spend.text)
	check(keep.has_focus() and keep.get_index() < spend.get_index(), "the safe answer is first and has the keyboard")
	keep.pressed.emit()
	await _frames()
	check(C.save_text() == before and _with_meta(page, "faction_action") != null, "Keep It goes back with nothing spent")
	await _ask(page)
	_key(KEY_ESCAPE)
	await _frames()
	check(C.save_text() == before and C.page["kind"] == "fleet" and _with_meta(page, "faction_action") != null, "Esc takes back the question, not the page")
	await _ask(page)
	page.select_ship(str(C.RUN["fleet"][1]["uid"]))
	await _frames()
	_key(KEY_ESCAPE)
	await _frames()
	check(C.RUN["inventory"] == grafts and C.page["kind"] == "map", "picking a ship drops the question, so Esc leaves the page")
	page = await _hold_page(grafts)
	# A question left open never spends another graft than the one it named.
	await _ask(page)
	spend = _with_meta(page, "spend_graft")
	C.RUN["inventory"] = [grafts[0], "flakplus"]
	spend.pressed.emit()
	await _frames()
	check(C.RUN["inventory"] == [grafts[0], "flakplus"] and C.page["kind"] == "fleet", "a new cheapest graft cancels confirmation even when the first slot stays the same")
	C.RUN["inventory"] = grafts.duplicate()
	page.mode("doctrine")
	await _frames()
	await _ask(page)
	_with_meta(page, "spend_graft").pressed.emit()
	await _frames()
	check(C.RUN["inventory"] == [grafts[0]] and C.page["kind"] == "map" and C.RUN["fleet"].all(func(s: Dictionary) -> bool: return float(s["hp"]) > 1.0),
		"the yes eats the named graft and regrows the fleet")
	page = await _hold_page([])
	check(_with_meta(page, "faction_action").disabled, "an empty hold offers nothing to press")


# ---------------------------------------------------------------- 5: the highlighted button takes its own key

func _confirm_keys() -> void:
	await _resize(SIZES[1], 1.0)
	var grafts := ["prow", "regen"]   # equal cost, first one wins
	for code: Key in CONFIRMS:
		var tag := OS.get_keycode_string(code)
		var page := await _hold_page(grafts)
		await _ask(page)
		check(_with_meta(page, "keep_graft").has_focus(), tag + ": the question opens on Keep It")
		await _tap(code)
		check(C.page["kind"] == "fleet" and C.RUN["inventory"] == grafts and is_instance_valid(page) and _with_meta(page, "faction_action") != null,
			tag + " on Keep It goes back to the action with nothing spent (%s)" % C.page["kind"])
		page = await _hold_page(grafts)
		await _ask(page)
		await _tap(KEY_TAB)
		check(_with_meta(page, "spend_graft").has_focus(), tag + ": Tab moves to the graft's button")
		await _tap(code)
		check(C.RUN["inventory"] == [grafts[1]] and C.RUN["fleet"].all(func(s: Dictionary) -> bool: return float(s["hp"]) > 1.0),
			tag + " on Consume eats the named graft and regrows the fleet (hold %s)" % [C.RUN["inventory"]])
		page = await _hold_page(grafts)
		page.mode("")
		await _frames()
		root.gui_release_focus()
		await _tap(code)
		check(C.page["kind"] == "map", tag + " with nothing highlighted is still Done (%s)" % C.page["kind"])
		# The question can outlive its graft: a redraw drops it.
		page = await _hold_page(grafts)
		await _ask(page)
		C.RUN["inventory"] = [grafts[1]]
		page.refresh()
		check(not page.state.has("spend_graft") and _with_meta(page, "faction_action") != null, "a redraw drops the question when its graft is gone")
		var debrief := await _end("sunward", "loss", 500.0)
		debrief.spend.grab_focus()
		await _tap(code)
		check([C.page["kind"], C.prog_tab, ui._end_return] == ["legacy", "legacy", true], tag + " on Spend Renown opens Progression (%s)" % C.page["kind"])
		debrief = await _end("sunward", "loss", 500.0)
		debrief.primary.grab_focus()
		await _tap(code)
		check(C.page["kind"] == "admiral" and C.picked_faction == "sunward", tag + " on the go button plays again (%s)" % C.page["kind"])


# ---------------------------------------------------------------- 6: the question lives through a rebuilt page

func _holds(meta: String, tag: String) -> void:
	var b: Button = _with_meta(ui.fleet_manifest, meta) if is_instance_valid(ui.fleet_manifest) else null
	check(b != null and b.has_focus(), "%s: %s keeps the keyboard (%s has it)" % [tag, meta, root.gui_get_focus_owner()])


func _graft_redraws() -> void:
	var grafts := ["gyro", "loaders"]
	var rebuilds := {
		"resize": func() -> void: await _resize(SIZES[0], 1.0),
		"scale": func() -> void: await _resize(SIZES[1], 1.3),
		"redraws": func() -> void:
			ui.render()
			ui.render()
			await _frames(),
	}
	for code: Key in CONFIRMS:
		for how: String in rebuilds:
			var tag := "%s after %s" % [OS.get_keycode_string(code), how]
			await _resize(SIZES[1], 1.0)
			var page := await _hold_page(grafts)
			await _ask(page)
			await rebuilds[how].call()
			check(ui.fleet_manifest != page, tag + ": the page was built again")
			_holds("keep_graft", tag)
			await _tap(code)
			check(C.page["kind"] == "fleet" and C.RUN["inventory"] == grafts and _with_meta(ui.fleet_manifest, "faction_action") != null,
				tag + " on Keep It goes back to the action with nothing spent (%s)" % C.page["kind"])
			await _resize(SIZES[1], 1.0)
			page = await _hold_page(grafts)
			await _ask(page)
			await _tap(KEY_TAB)
			await rebuilds[how].call()
			_holds("spend_graft", tag)
			await _tap(code)
			check(C.RUN["inventory"] == [grafts[1]] and C.page["kind"] == "map", tag + " on Consume eats the named graft (hold %s)" % [C.RUN["inventory"]])
		# Nothing highlighted: the first press goes to Keep It, the second answers.
		var name := OS.get_keycode_string(code)
		var open := await _hold_page(grafts)
		await _ask(open)
		root.gui_release_focus()
		await _tap(code)
		check(C.page["kind"] == "fleet" and C.RUN["inventory"] == grafts and open.state.has("spend_graft"), name + " with nothing highlighted leaves the question open (%s)" % C.page["kind"])
		_holds("keep_graft", name + " with nothing highlighted")
		await _tap(code)
		check(C.page["kind"] == "fleet" and C.RUN["inventory"] == grafts and not open.state.has("spend_graft"), name + " again answers it")
	await _resize(SIZES[1], 1.0)
	var last := await _hold_page(grafts)
	await _ask(last)
	var kept := last.state   # Done frees the page
	last.primary.pressed.emit()
	await _frames()
	check(C.page["kind"] == "map" and C.RUN["inventory"] == grafts and not kept.has("spend_graft"), "Done drops an open question")


# ---------------------------------------------------------------- 7: the window and scale pairs

# "" when the control is whole: on the screen, as big as its words need, and inside its scroll's width.
func _fault(n: Control) -> String:
	if not n.is_visible_in_tree(): return "hidden"
	var r := n.get_global_rect()
	if not Rect2(Vector2.ZERO, root.get_visible_rect().size).grow(1.0).encloses(r): return "off screen %s" % r
	var need := n.get_combined_minimum_size()
	if n.size.x + 1.0 < need.x or n.size.y + 1.0 < need.y: return "smaller than its words %s < %s" % [n.size, need]
	if n is Label and n.get_visible_line_count() < n.get_line_count(): return "%d of %d lines" % [n.get_visible_line_count(), n.get_line_count()]
	var up := n.get_parent()
	while up is Control:
		if up is ScrollContainer and not up.get_global_rect().grow(1.0).encloses(r): return "cut by its scroll box %s" % r
		up = up.get_parent()
	return ""


func _scroll_to(n: Control) -> void:
	var up := n.get_parent()
	while up != null:
		if up is ScrollContainer: up.ensure_control_visible(n)
		up = up.get_parent()
	await _frames(2)


func _fits(n: Control, tag: String) -> void:
	check(n != null, tag + " is there")
	if n == null: return
	await _scroll_to(n)
	var fault := _fault(n)
	check(fault == "", "%s fits: %s" % [tag, fault])


func _grid() -> void:
	# The longest graft name is the widest question; the longest faction names make the widest go button.
	var longest: String = C.MODULES.keys().reduce(func(a: String, b: String) -> String: return a if C.modName(a).length() >= C.modName(b).length() else b)
	var pairs: Array = []
	for size: Vector2i in SIZES + [NARROW]:
		for scale: float in SCALES: pairs.append([size, scale])
	for pair: Array in pairs:
		var tag := "%dx%d at %.2f" % [pair[0].x, pair[0].y, pair[1]]
		await _resize(pair[0], pair[1])
		var page := await _end("hullbreakers", "loss", 500.0)
		var row: Array = [page.primary] + page.exits
		for b: Button in row: await _fits(b, tag + ": " + b.text)
		for i in row.size():
			for j in range(i + 1, row.size()):
				check(not row[i].get_global_rect().grow(-1.0).intersects(row[j].get_global_rect().grow(-1.0)), "%s: %s and %s do not overlap" % [tag, row[i].text, row[j].text])
		var line := page.find_child("AffordableNow", true, false) as Label
		await _fits(line, tag + ": Affordable now")
		await _fits(page.spend, tag + ": Spend Renown")
		if line != null and page.spend != null:
			check(_same_row(line, page.spend) and not line.get_global_rect().grow(-1.0).intersects(page.spend.get_global_rect().grow(-1.0)), tag + ": Spend Renown is beside its line")
		await _win("chorus", {"k": "repair"}, 1000.0)
		var lines := _patch_lines()
		await _fits(lines[0] if lines.size() == 1 else null, tag + ": the field patch line")
		var fleet := await _hold_page([longest])
		await _ask(fleet)
		for n: Control in fleet.workspace.find_children("*", "Label", true, false): await _fits(n, "%s: \"%s\"" % [tag, n.text.left(30)])
		for meta: String in ["keep_graft", "spend_graft"]: await _fits(_with_meta(fleet, meta), tag + ": " + meta)
	# The planted faults: the fit test must see a button cut short, one pushed off the window, and a clipped label.
	await _resize(SIZES[0], 1.3)
	var bad := await _end("hullbreakers", "loss", 500.0)
	await _scroll_to(bad.spend)
	check(_fault(bad.spend) == "" and _fault(bad.primary) == "", "the plants start whole")
	bad.spend.size.x *= 0.5
	bad.spend.text = "Spend Renown on this"
	check(_fault(bad.spend) != "", "planted: a button narrower than its words is caught")
	bad.primary.global_position.x = root.size.x - 20.0
	check(_fault(bad.primary) != "", "planted: a button off the window is caught")
	var line := bad.find_child("AffordableNow", true, false) as Label
	line.max_lines_visible = 1
	line.custom_minimum_size.x = 0.0
	line.size = Vector2(60.0, line.size.y)
	check(_fault(line) != "", "planted: a label that loses lines is caught")
