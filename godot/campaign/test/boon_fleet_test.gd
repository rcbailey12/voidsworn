extends SceneTree
# Headless by default. With a renderer, --shots DIR captures the real modal at 1080p and 4K.
# --base-ref REV compares the fixed-seed run with the actual campaign and UI sources at REV.

const Campaign = preload("res://campaign/campaign.gd")
const CampaignUI = preload("res://ui/campaign/campaign_ui.gd")
const RewardFace = preload("res://ui/campaign/reward_face.gd")
const RewardCard = preload("res://ui/campaign/reward_card.gd")
const Kit = preload("res://ui/theme/orders_kit.gd")
const JSM = Campaign.JSM
var fails := 0
var viewport: SubViewport


func _initialize() -> void:
	_run.call_deferred()


func _ok(ok: bool, what: String) -> void:
	print(("PASS: " if ok else "FAIL: ") + what)
	if not ok: fails += 1


func _base_script(rev: String, path: String) -> GDScript:
	var repo := ProjectSettings.globalize_path("res://../")
	var child := OS.execute_with_pipe("git", ["-C", repo, "show", rev + ":godot/" + path], true)
	if child.is_empty(): return null
	var stream: FileAccess = child["stdio"]
	var bytes := PackedByteArray()
	while true:
		var chunk := stream.get_buffer(16384)
		if chunk.is_empty(): break
		bytes.append_array(chunk)
	if bytes.is_empty(): return null
	var script := GDScript.new()
	script.source_code = bytes.get_string_from_utf8()
	return script if script.reload() == OK else null


func _campaign(script: GDScript = Campaign):
	var c = script.new()
	var err: String = c.load_tables()
	if err != "":
		_ok(false, err)
		return null
	c.fixed_clock = true
	c.playtest_default = true
	return c


func _attach_ui(c, script: GDScript = CampaignUI):
	var ui = script.new()
	ui.use_3d_map = false
	viewport.add_child(ui)
	ui.bind(c)
	return ui


func _settle() -> void:
	for i in 5: await process_frame


func _labels(n: Node) -> Array[Label]:
	var result: Array[Label] = []
	for child in n.get_children():
		if child is Label: result.append(child)
		result.append_array(_labels(child))
	return result


func _card(ui, index: int) -> Control:
	for card: Control in ui.modal_box.find_children("*", "Control", true, false):
		if card.get_meta("press_act", "") == "takeBoon" and card.get_meta("press_arg", "") == str(index): return card
	return null


func _card_labels(ui, index: int) -> Array[Label]:
	var card := _card(ui, index)
	if card == null: return []
	return _labels(card).filter(func(label: Label): return label.is_visible_in_tree())


# The words on a card's pills, one string each (issue 4595).
func _pills(card: Control) -> Array:
	var rail := card.find_child("RewardRail", true, false)
	return [] if rail == null else rail.get_children().map(func(p): return " ".join(_labels(p).filter(func(l): return l.is_visible_in_tree() and l.text != "").map(func(l): return l.text)))


# What each card says: its short line when it has one, then who it helps. A card that lacks its line, its pills or the whole
# rule on its hover says nothing here.
func _details(ui, c) -> Array[String]:
	var result: Array[String] = []
	var offer: Array = c.modal_d["data"]["offer"]
	for i in offer.size():
		var entry: Dictionary = offer[i]
		var face := RewardFace.of(c, "boon", entry.id, int(entry.r))
		var effect := ""
		var fits := PackedStringArray()
		for label in _card_labels(ui, i):
			if label.text != "" and label.text == face["short"]:
				effect = label.text
			elif label.get_meta("text_role", "") == "fleet fit":
				fits.append(label.text)
		var card: Control = _card(ui, i); var scope: Control = card.find_child("RewardWho", true, false) as Control if card != null else null
		var hide_plate: bool = scope != null and bool(scope.get_meta("protocol_scope", false)) and str(entry.id) == "i_plate" and face["short"] == "All ships"
		var eff_ok: bool = (effect == "" and card.find_child("RewardEffect", true, false) == null and card.accessibility_description.contains(c.BOON_D[entry.id][int(entry.r)])) if hide_plate else (effect == face["short"])
		if eff_ok and _pills(card) == face["pills"].map(func(p): return p["text"]) and card.tooltip_text.replace("\n", " ") == c.BOON_D[entry.id][int(entry.r)]:
			result.append(_says(effect, "\n".join(fits)))
	return result

func _scope_ok(card: Control, mask: String, codes: Array, names: Array) -> bool:
	var scope: Control = card.find_child("RewardWho", true, false) as Control if card != null else null
	var slots: Control = scope.find_child("ProtocolSlots", true, false) as Control if scope != null else null
	if scope == null or slots == null or not bool(scope.get_meta("protocol_scope", false)) or scope.mouse_filter != Control.MOUSE_FILTER_IGNORE or scope.focus_mode != Control.FOCUS_NONE or str(scope.get_meta("recipient_mask", "")) != mask or slots.get_child_count() != codes.size(): return false
	for i: int in codes.size():
		var slot: Control = slots.get_child(i) as Control; var ok: bool = mask[i] == "1"
		var hull: TextureRect = slot.find_child("RecipientHull", true, false) as TextureRect; var chk: Control = slot.find_child("RecipientCheck", true, false) as Control
		if str(slot.get_meta("ship_code", "")) != str(codes[i]) or bool(slot.get_meta("eligible", false)) != ok or hull == null or hull.texture == null or (chk != null) != ok or (ok and hull.modulate.a < 0.9) or (not ok and hull.modulate.a > 0.5): return false
	var desc: String = card.accessibility_description
	return names.all(func(n: String) -> bool: return desc.contains(n)) and desc.contains(card.tooltip_text.replace("\n", " "))


# A card's line and its fleet line, one under the other. Either may be blank.
func _says(line: String, fits: String) -> String:
	return "\n".join([line, fits].filter(func(part): return part != ""))


func _set_fleet(c, rows: Array) -> void:
	c.RUN["fleet"] = []
	for row in rows:
		var ship: Dictionary = c.newShip(row[0])
		ship["name"] = row[1]
		c.RUN["fleet"].append(ship)
	c.ensureFlagship()


func _seeded_reward(seed: int, campaign_script: GDScript, ui_script: GDScript) -> Dictionary:
	var c = _campaign(campaign_script)
	if c == null: return {}
	c.rng.rnd_seed(seed)
	c.newRun("vex", "sunward")
	_set_fleet(c, [["penitent", "Oath"], ["harrow", "Spark"], ["reliquary", "Hearth"]])
	c.RUN["patrons"] = ["star", "storm", "iron", "ember"]
	c.RUN["boons"] = [{"id": "a_aim", "r": 0}, {"id": "a_crit", "r": 1}, {"id": "s_ion", "r": 0}]
	c.mapScreen() # Prepare the map and its rewards as on the way to a battle.
	c.RUN["reward"] = {"kind": "elite", "stage": "pick", "rw": {"k": "boon", "p": "star", "min": 1}}
	c.show_page("battle", {}, [])
	var ui = _attach_ui(c, ui_script) if ui_script != null else null
	var pool := JSON.stringify([c.boonOfferPool("star"), c.boonOfferDuos("star"), c.boonOfferCan("star", 1)])
	c.resumeReward()
	var save: String = c.save_text()
	var offer: String = JSON.stringify(c.modal_d)
	var run: String = JSON.stringify(c._enc(c.RUN))
	if ui != null: await _settle()
	var read_only: bool = (c.save_text() == save and JSON.stringify(c.modal_d) == offer and JSON.stringify(c._enc(c.RUN)) == run)
	var first_pick_count: int = c.modal_d["data"]["offer"].size()
	var has_details := ui == null or _details(ui, c).size() == first_pick_count
	c.act("boonReroll", "star:1")
	if ui != null:
		await _settle()
		ui.free()
	return {"pool": pool, "offer": offer, "save": save, "reroll": JSON.stringify(c.modal_d),
		"rerolled_save": c.save_text(), "next_random": c.rng.rnd(), "read_only": read_only,
		"first_pick_count": first_pick_count, "has_details": has_details}


func _reopen(save: String) -> void:
	var c = _campaign()
	if c == null: return
	c.load_save_text(save)
	var before: String = c.save_text()
	var saved_offers: Array = JSON.parse_string(save)["run"]["reward"]["boonOffer"]
	c.rng.rnd_seed(78)
	c.act("continueRun")
	# Exercise the real Continue path but draw just its offer over the same blank
	# battle backdrop as the other checks, so there are no ship assets to load.
	c.page["kind"] = "battle"
	var ui = _attach_ui(c)
	await _settle()
	_ok(saved_offers.size() == 3 and c.modal_d["kind"] == "boon" and c.modal_d["data"]["offer"] == saved_offers
		and c.rng.rng_u32() == 78 and c.save_text() == before,
		"Continue restores all three saved cards without drawing again or rewriting the save")
	_ok(_details(ui, c).size() == 3, "Continue shows all three restored card descriptions")
	ui.free()


func _capture(shots: String, name: String, size: Vector2i) -> void:
	viewport.gui_release_focus()
	await RenderingServer.frame_post_draw
	var image := viewport.get_texture().get_image()
	if image == null or image.get_size() != size:
		_ok(false, name + ": wrong capture size")
		return
	# Keep room below the modal for the provenance strip even when a hint wraps.
	var crop := size * 3 / 4
	image = image.get_region(Rect2i((size - crop) / 2, crop))
	image.resize(1280, 720, Image.INTERPOLATE_LANCZOS)
	_ok(preload("res://tools/picture_provenance.gd").save_jpg(image, shots.path_join(name), 0.9, preload("res://tools/picture_provenance.gd").capture_stage()) == OK, "captured " + name)


func _show_cases(shots: String, base: String, before_ui: GDScript) -> void:
	var c = _campaign()
	if c == null: return
	var ui = _attach_ui(c)
	c.rng.rnd_seed(1075)
	c.newRun("malek", "sunward")
	# Include a weapon cap, a stacked effect cap, an aspect wing and a hold-only fit.
	# No shipped refit grants a squadron to a hull without a hangar: use a local trial
	# refit to exercise the forward-compatible hold path without changing shipped tables.
	c.MODULES["test_deck"] = {"n": "Auxiliary flight deck", "fx": {"hive": 1}}
	var cases := [
		["RE-NONE", [["warden", "Oath"]], "a_lance", 0, "No ship with lances now. Could use later on a fitting hull."],
		["RE-ONE", [["penitent", "Oath"], ["harrow", "Spark"]], "a_lance", 1, "Oath"],
		["RE-MANY", [["penitent", "Oath"], ["cathedral", "Sear"], ["penitent", "Vow"], ["penitent", "Brand"], ["penitent", "Flame"]], "a_lance", 2, ""],
		["RE-CAPPED", [["harrow", "Spark"]], "e_reload", 0, "No added benefit: ships with torpedoes are already at the limit."],
		["RE-HOLD", [["warden", "Oath"]], "h_wings", 0, "No ship with squadrons now. Could use later with the Auxiliary flight deck refit in your hold."],
	]
	for s in [Vector2i(1920, 1080), Vector2i(3840, 2160)]:
		viewport.size = s
		for entry in cases:
			var code: String = entry[0]
			_set_fleet(c, entry[1])
			c.RUN["inventory"] = ["test_deck"] if code == "RE-HOLD" else []
			var picks := [{"id": entry[2], "r": entry[3]}, {"id": "a_aim", "r": 0}, {"id": "s_ion", "r": 1}]
			# Load already selected cards to stage also the no-match cases the normal pool filters.
			c.RUN["reward"] = {"kind": "elite", "stage": "pick", "rw": {"k": "boon", "p": c.BOONS[entry[2]]["p"]}, "boonOffer": picks}
			c.show_page("battle", {}, [])
			c.resumeReward()
			c.toasts.clear()
			var before: String = JSON.stringify(c._enc(c.RUN))
			await _settle()
			var detail: Array[String] = _details(ui, c)
			var short := func(id: String, r: int) -> String: return RewardFace.of(c, "boon", id, r)["short"]
			var first: String = short.call(entry[2], entry[3])
			var fitted := 0
			for label in _card_labels(ui, 0):
				if label.text == "" or (label.text != first and label.text != entry[4]): continue
				var role := "short" if label.text == first else "fleet fit"
				var font_size := label.get_theme_font_size("font_size")
				if label.get_meta("text_role", "") == role and font_size >= 17 * s.y / 1080 \
					and label.get_visible_line_count() == label.get_line_count() \
					and Kit.text_issue(label.text, "Modals", role, label.get_theme_font("font"), font_size, label.size.x).is_empty():
					fitted += 1
			var c0: Control = _card(ui, 0); var sc0: Control = c0.find_child("RewardWho", true, false) as Control if c0 != null else null
			var strip_ok: bool = _scope_ok(c0, "10", ["V16_37", "V15_37"], ["Oath"]) if code == "RE-ONE" else (_scope_ok(c0, "11111", ["V16_37", "V17_37", "V16_37", "V16_37", "V16_37"], ["Oath", "Sear", "Vow", "Brand", "Flame"]) if code == "RE-MANY" else (sc0 == null or not bool(sc0.get_meta("protocol_scope", false))))
			_ok(detail == [_says(first, entry[4]), short.call("a_aim", 0), short.call("s_ion", 1)] and fitted == (int(first != "") + int(str(entry[4]) != "")) and strip_ok and JSON.stringify(c._enc(c.RUN)) == before,
				"%s at %dp: relevance fits the real card; fleet-wide cards have no new line" % [code, s.y])
			if not shots.is_empty():
				await _capture(shots, "%s-%dp.jpg" % [code, s.y], s)
				if before_ui != null and code == "RE-ONE" and s.y == 1080:
					ui.hide()
					var old_ui = _attach_ui(c, before_ui)
					await _settle()
					_ok(_details(old_ui, c).size() == 3, "base screen shows all three cards")
					await _capture(shots, "RE-ONE-BASE-%s-1080p.jpg" % base.left(8), s)
					old_ui.free()
					ui.show()
	_ok(ui._boon_fleet_line("not_in_BOON_NEED", 0) == "", "unknown need makes no claim")
	_set_fleet(c, [["warden", "Oath"], ["harrow", "Spark"]])
	_ok(ui._boon_fleet_line("i_still", 0) == "Affects 2 ships with flank guns or batteries that have not moved: Oath, Spark", "Anchored Volley names its hold-position condition")
	c.RUN["aspect"] = "hive"
	var flagship: String = c.flagshipOf()["name"]
	_ok(ui._boon_fleet_line("h_wings", 0).ends_with(": " + flagship) and not ui._boon_fleet_line("h_hatch", 0).begins_with("Affects"),
		"an aspect wing counts for squadron effects but does not make its ship a carrier")
	c.RUN["boons"] = [{"id": "L_storm", "r": 3}]
	_ok(ui._boon_fleet_line("s_regen", 0).contains("already at the limit") and ui._boon_fleet_line("e_reload", 2).ends_with(": Spark"),
		"a stacked cap can erase an effect; the reload floor does not erase Epic torpedo damage")
	c.RUN["aspect"] = null
	_set_fleet(c, [["warden", "Oath"]])
	c.RUN["fleet"][0]["mods"] = ["prow"]
	_ok(not ui._boon_fleet_line("h_wings", 0).contains("in your hold"), "a refit cannot qualify a ship without a free slot")
	c.RUN["fac"] = "hullbreakers"
	_ok(ui._boon_fleet_line("a_lance", 0) == "No current ship with lances.", "a future hull must pass the faction's equipment gate")
	c.newRun("aelith", "glasswrights")
	c.RUN["patrons"] = ["iron", "storm"]
	c.RUN["boons"] = [{"id": "s_cap", "r": 0}]
	_set_fleet(c, [["i_wisp", "Still Light"], ["i_blade", "Far Focus"]])
	var brace_offers := [{"id": "d_bastion", "r": 0}, {"id": "i_brace", "r": 0}, {"id": "i_wall", "r": 0}]
	c.RUN["reward"] = {"kind": "elite", "stage": "pick", "rw": {"k": "boon", "p": "iron"}, "boonOffer": brace_offers}
	c.show_page("battle", {}, [])
	var pool: Array = c.boonOfferPool("iron")
	var duos: Array = c.boonOfferDuos("iron")
	c.rng.rnd_seed(75)
	c.resumeReward()
	var saved: String = c.save_text()
	await _settle()
	var lines := _details(ui, c)
	_ok(lines.size() == 3 and lines.all(func(line): return line.ends_with("No effect on this fleet: none of its ships can Brace.")),
		"all three Brace offers show no effect on the real Glasswright reward screen")
	_ok(not pool.has("i_brace") and not pool.has("i_wall") and not duos.has("d_bastion") and c.modal_d["data"]["offer"] == brace_offers
		and c.rng.rng_u32() == 75 and c.save_text() == saved, "New offers exclude Brace boons without changing an open saved offer or spending RNG")
	var captured: Dictionary = c.newShip("warden"); captured["name"] = "Added Escort"; c.RUN["fleet"].append(captured)
	_ok(brace_offers.all(func(entry): return ui._boon_fleet_line(entry.id, 0) == "Affects 1 ship that can Brace: Added Escort"),
		"a captured ship can benefit from Brace protocols in a Glasswright fleet")
	_check_bastion_mixed_fleet(c, ui)
	await _check_p207_and_3hover(c, ui)
	ui.free()


func _check_bastion_mixed_fleet(c, ui) -> void:
	# Issue 5226 (BUG-07): Fortress (d_bastion) requires one ship with both Brace and shields.
	var cases: Array = [
		["aelith", "glasswrights", [["i_wisp", "Still Light"], ["d_scythe", "Pale Scythe"]], "Pale Scythe", true, true],
		["aelith", "glasswrights", [["i_wisp", "Still Light"], ["b_drone", "Bud Drone"]], "Bud Drone", true, true],
		["nekhet", "eclipse", [["d_scythe", "Pale Scythe"], ["i_wisp", "Still Light"]], "Pale Scythe", true, true],
		["matriarch", "chorus", [["b_drone", "Bud Drone"], ["i_wisp", "Still Light"]], "Bud Drone", false, false],
	]
	for row: Array in cases:
		c.newRun(str(row[0]), str(row[1])); c.RUN["patrons"] = ["iron", "storm"]; c.RUN["boons"] = [{"id": "s_cap", "r": 0}]; c.RUN["inventory"] = ["prow"]
		_set_fleet(c, row[2] as Array)
		var kit: Dictionary = c.fleetKit(); var rel: Dictionary = c.boonFleetRelevance("d_bastion", 0); var brace_name: String = str(row[3])
		_ok(kit.has("brace") and kit.has("shields") and not c.boonUseful("d_bastion", kit) and not c.boonOfferDuos("iron").has("d_bastion")
			and not rel.get("brace_blocked", false) and str(rel.get("need", "")) == "brace" and (rel.get("ships", PackedStringArray()) as PackedStringArray).is_empty()
			and not bool(rel.get("capped", true)) and not rel.has("refit") and bool(rel.get("hull", false)) == bool(row[4]),
			"BUG-07: %s/%s excludes d_bastion across boonUseful, duos, fleet, hold and hull" % [str(row[1]), brace_name])
		_ok(c.boonUseful("i_brace", kit) and c.boonUseful("i_wall", kit)
			and ui._boon_fleet_line("i_brace", 0) == "Affects 1 ship that can Brace: " + brace_name
			and ui._boon_fleet_line("i_wall", 0) == "Affects 1 ship that can Brace: " + brace_name,
			"BUG-07: i_brace and i_wall still fit %s in %s fleet" % [brace_name, str(row[1])])
		if bool(row[5]):
			var escort: Dictionary = c.newShip("warden"); escort["name"] = "Added Escort"; c.RUN["fleet"].append(escort)
			var rel2: Dictionary = c.boonFleetRelevance("d_bastion", 0)
			_ok(c.boonUseful("d_bastion", c.fleetKit()) and c.boonOfferDuos("iron").has("d_bastion")
				and (rel2.get("ships", PackedStringArray()) as PackedStringArray) == PackedStringArray(["Added Escort"])
				and ui._boon_fleet_line("d_bastion", 0) == "Affects 1 ship that can Brace: Added Escort"
				and ui._boon_fleet_line("i_brace", 0) == "Affects 2 ships that can Brace: %s, Added Escort" % brace_name,
				"BUG-07: adding warden restores d_bastion for warden only alongside %s" % brace_name)


func _check_p207_and_3hover(c, ui) -> void:
	viewport.size = Vector2i(1920, 1080); c.newRun("malek", "sunward"); c.RUN["credits"] = 999; c.MODULES["test_cap"] = {"n": "Test cap", "fx": {"armor": 1.0}}
	var open := func(fleet: Array, picks: Array, p: String = "iron", hunter: bool = false, mods: Dictionary = {}) -> void:
		_set_fleet(c, fleet)
		for idx: Variant in mods: c.RUN["fleet"][int(idx)]["mods"] = mods[idx]
		c.RUN["reward"] = {"kind": "elite", "stage": "pick", "rw": {"k": "boon", "p": p, "hunter": hunter}, "boonOffer": picks}; c.show_page("battle", {}, []); c.resumeReward(); c.toasts.clear()
	var has_strip := func(card: Control) -> bool: return card != null and card.find_child("RewardWho", true, false) != null and bool(card.find_child("RewardWho", true, false).get_meta("protocol_scope", false))
	var eff_text := func(card: Control) -> String: return (card.find_child("RewardEffect", true, false) as Label).text if card != null and card.find_child("RewardEffect", true, false) is Label else ""
	var offer3 := [{"id": "i_broad", "r": 0}, {"id": "i_plate", "r": 0}, {"id": "e_war", "r": 0}]
	c.META["favour"]["iron"] = 4.0; c.META["stats"]["finishedRuns"] = 1
	open.call([["penitent", "Resolve of the Reach"], ["harrow", "Bright Censure"], ["warden", "Vigil"]], offer3); await _settle()
	var odds: String = "Kovar ordinary draws: Rare 36%, Epic 9%"; var vis: Array = _labels(ui.modal_box).filter(func(l: Label) -> bool: return l.is_visible_in_tree())
	var sync_ls: Array = vis.filter(func(l: Label) -> bool: return l.text.begins_with("Core sync:"))
	var rbtns: Array = (ui.modal_box as Control).find_children("*", "Button", true, false).filter(func(b: Node) -> bool: return b.get_meta("press_act", "") == "boonReroll")
	_ok(not vis.any(func(l: Label) -> bool: return l.text.contains("ordinary draws")) and sync_ls.size() == 1 and (sync_ls[0] as Label).mouse_filter == Control.MOUSE_FILTER_PASS and (sync_ls[0] as Label).tooltip_text.contains(odds) and rbtns.size() == 1 and (rbtns[0] as Button).tooltip_text.contains(odds) and (rbtns[0] as Button).tooltip_text.ends_with("(R)"), "3-HOVER odds on Core sync and Reroll hovers only")
	_ok(_scope_ok(_card(ui, 0), "100", ["V16_37", "V15_37", "V14_23"], ["Resolve of the Reach"]) and _scope_ok(_card(ui, 1), "111", ["V16_37", "V15_37", "V14_23"], ["Resolve of the Reach", "Bright Censure", "Vigil"]) and _scope_ok(_card(ui, 2), "010", ["V16_37", "V15_37", "V14_23"], ["Bright Censure"]) and eff_text.call(_card(ui, 1)) == "" and _details(ui, c).size() == 3, "P2-07 masks 100/111/010 and i_plate All ships suppression")
	c.META["favour"]["iron"] = 0.0; c.META["stats"]["finishedRuns"] = 0
	open.call([["warden", "Vigil"], ["penitent", "Resolve of the Reach"], ["harrow", "Bright Censure"]], offer3); await _settle()
	var fresh_ls: Array = _labels(ui.modal_box).filter(func(l: Label) -> bool: return l.is_visible_in_tree()); var sub_ls: Array = fresh_ls.filter(func(l: Label) -> bool: return l.text == str(c.PATRONS["iron"]["theme"]))
	_ok(not fresh_ls.any(func(l: Label) -> bool: return l.text.begins_with("Core sync:") or l.text.contains("ordinary draws")) and sub_ls.size() == 1 and (sub_ls[0] as Label).mouse_filter == Control.MOUSE_FILTER_PASS and (sub_ls[0] as Label).tooltip_text.contains("Kovar ordinary draws: Rare 24%, Epic 6%"), "fresh run 3-HOVER odds on core subtitle")
	_ok(_scope_ok(_card(ui, 0), "010", ["V14_23", "V16_37", "V15_37"], ["Resolve of the Reach"]) and _scope_ok(_card(ui, 2), "001", ["V14_23", "V16_37", "V15_37"], ["Bright Censure"]), "fleet reorder updates recipient positions")
	open.call([["penitent", "Oath"], ["harrow", "Oath"]], [{"id": "a_lance", "r": 0}, {"id": "i_plate", "r": 0}, {"id": "h_wings", "r": 0}], "star", false, {1: ["test_cap", "test_deck"]}); await _settle()
	_ok(_scope_ok(_card(ui, 0), "10", ["V16_37", "V15_37"], ["Oath"]) and _scope_ok(_card(ui, 2), "01", ["V16_37", "V15_37"], ["Oath"]) and not has_strip.call(_card(ui, 1)) and eff_text.call(_card(ui, 1)) == "All ships", "duplicate names, refit kit, and partial-cap i_plate fallback")
	open.call([["warden", "A"], ["warden", "B"]], [{"id": "h_wings", "r": 0}, {"id": "a_lance", "r": 0}, {"id": "i_plate", "r": 0}], "hunger", false, {0: ["test_deck"]}); await _settle()
	_ok(not has_strip.call(_card(ui, 0)) and not has_strip.call(_card(ui, 1)), "conflicting identical silhouettes and zero-recipient fallback")
	open.call([["penitent", "S1"], ["harrow", "S2"], ["warden", "S3"], ["reliquary", "S4"], ["cathedral", "S5"], ["penitent", "S6"], ["harrow", "S7"]], [{"id": "a_lance", "r": 0}, {"id": "i_plate", "r": 0}, {"id": "e_war", "r": 0}]); await _settle()
	_ok(not has_strip.call(_card(ui, 0)) and eff_text.call(_card(ui, 1)) == "All ships", "7-ship overflow fallback keeps 7th ship and restores i_plate All ships")
	open.call([["penitent", "A"], ["harrow", "B"]], offer3, "iron", true); await _settle()
	_ok(not has_strip.call(_card(ui, 0)) and _labels(ui.modal_box).any(func(l: Label) -> bool: return l.is_visible_in_tree() and l.text.contains("Hunter weakness exploited")), "Hunter bonus keeps intact text cards and notice")
	var bad_plate: PanelContainer = RewardCard.make(1.0, RewardCard.dress(RewardFace.of(c, "boon", "i_plate", 0), 1.0, Color.WHITE).merged({"name": "Plate", "who": "", "tag": "Common  ·  Fleet-wide (2)", "recipients": {"ships": [{"uid": "u1", "tpl": "penitent", "code": "NO_SUCH", "name": "A", "eligible": true}, {"uid": "u2", "tpl": "harrow", "code": "V15_37", "name": "B", "eligible": true}], "count": 2, "all_ships": true}}))
	_ok(eff_text.call(bad_plate) == "All ships" and bad_plate.find_child("RewardWho", true, false) == null, "missing silhouette restores i_plate All ships fallback"); bad_plate.free()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var shots := args[args.find("--shots") + 1] if args.has("--shots") else ""
	var base := args[args.find("--base-ref") + 1] if args.has("--base-ref") else ""
	if shots != "" and DisplayServer.get_name() == "headless":
		_ok(false, "--shots needs a renderer")
		quit(1)
		return
	var before_campaign := Campaign if base == "" else _base_script(base, "campaign/campaign.gd")
	var before_ui := null if base == "" else _base_script(base, "ui/campaign/campaign_ui.gd")
	if before_campaign == null or (base != "" and before_ui == null):
		_ok(false, "cannot load sources at " + base)
		quit(1)
		return
	viewport = SubViewport.new()
	viewport.size = Vector2i(1920, 1080)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var saved := ""
	for seed in [1075, 2075, 3075]:
		var before := await _seeded_reward(seed, before_campaign, before_ui)
		var after := await _seeded_reward(seed, Campaign, CampaignUI)
		_ok(before.get("has_details", false) and after.get("has_details", false), "seed %d: all three offer descriptions are visible" % seed)
		before.erase("has_details")
		after.erase("has_details")
		_ok(not before.is_empty() and before == after and after.first_pick_count == 3 and after.read_only
			and after.offer != after.reroll, "seed %d: pool, draws, reroll, next RNG and save bytes match%s" % [seed, " base" if base != "" else " without the UI"])
		if saved.is_empty(): saved = before.get("save", "")
	if not saved.is_empty(): await _reopen(saved)
	await _show_cases(shots, base, before_ui)
	quit(1 if fails > 0 else 0)
