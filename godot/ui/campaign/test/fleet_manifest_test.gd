extends SceneTree
# Real Fleet page and real campaign actions. Optional GPU captures: --shots DIR.
const Campaign = preload("res://campaign/campaign.gd")
const UI = preload("res://ui/campaign/campaign_ui.gd")
const FleetManifest = preload("res://ui/campaign/fleet_manifest.gd")
const GS = preload("res://ui/theme/glass_shell.gd")
const JSM = preload("res://rules/jsm.gd")
var C
var ui
var failures := 0
var shots := ""

func _initialize() -> void: run.call_deferred()
func check(ok: bool, message: String) -> void:
	if not ok: failures += 1; printerr("FAIL: " + message)
func frames(n := 5) -> void:
	for i in n: await process_frame
func snap() -> String: return C.save_text() + "|" + str(C.rng.rng_s) + "|" + str(C.UID)
func key(code: int) -> void:
	var e = InputEventKey.new(); e.keycode = code; e.pressed = true; ui._unhandled_input(e)
func page(): return ui.fleet_manifest
func text(n: Node) -> String:
	var t = str(n.text) + "\n" if n is Label or n is Button else ""
	for ch in n.get_children(): t += text(ch)
	return t
func buttons(n: Node, meta: String, value) -> Array:
	return n.find_children("*", "Button", true, false).filter(func(b): return b.has_meta(meta) and b.get_meta(meta) == value)
func _shield_labels(n: Node) -> Array:
	return n.find_children("*", "Label", true, false).filter(func(l: Node) -> bool: return str(l.get_meta("text_role", "")) == "shield")
func check_shield_rows() -> void:
	for fac: String in ["chorus", "eclipse"]:
		fixture(fac, 3); await frames()
		var detail_node: Control = page().detail
		for raw_ship: Variant in C.RUN["fleet"]:
			var ship: Dictionary = raw_ship
			page().select_ship(str(ship["uid"])); await frames()
			var d: Dictionary = C.derive(ship)
			var w_rows: Array = detail_node.find_children("*", "HBoxContainer", true, false).filter(func(r: Node) -> bool: return r.has_meta("weapon_row"))
			var weapons: Array = d["weapons"]
			var lines: Array = FleetManifest.spec_lines(C, ship)
			check(float(d["shMax"]) <= 0.0 and float(d["hullRegen"]) > 0.0, fac + ": unshielded hull keeps hullRegen")
			check(_shield_labels(detail_node).is_empty() and not text(detail_node).contains("Shields ")
				and not lines.any(func(l: Dictionary) -> bool: return str(l["k"]) == "shield"),
				fac + ": unshielded active ship omits shield row")
			check(w_rows.size() == weapons.size() + 1, fac + ": unshielded active ship keeps weapon rows")
	fixture("sunward", 3); await frames()
	var sun_detail: Control = page().detail
	var full_ship: Dictionary = C.RUN["fleet"][0]
	var dep_ship: Dictionary = C.RUN["fleet"][1]
	dep_ship["shp"] = 0.0
	dep_ship["sh"] = [0.0, 0.0, 0.0, 0.0]
	for pair: Array in [[full_ship, "full shields"], [dep_ship, "depleted 0/shMax shields"]]:
		var ship: Dictionary = pair[0]
		var tag: String = pair[1]
		page().select_ship(str(ship["uid"])); await frames()
		var d: Dictionary = C.derive(ship)
		var want: String = "Shields " + str(C.numstr(d["shMax"])) + "  +" + str(C.numstr(d["regen"])) + "/turn"
		var labels: Array = _shield_labels(sun_detail)
		check(float(d["shMax"]) > 0.0 and labels.size() == 1 and (labels[0] as Label).text == want,
			"sunward " + tag + " keeps shield row")
	for tpl: String in ["b_drone", "d_scythe", "penitent"]:
		var preview: Dictionary = FleetManifest.preview_ship(C, tpl)
		var pd: Dictionary = C.derive(preview)
		var has_sh: bool = float(pd["shMax"]) > 0.0
		var want_in: String = "Shields " + str(C.numstr(pd["shMax"])) + "  +" + str(C.numstr(pd["regen"])) + "/turn"
		check(has_sh == (tpl == "penitent"), "incoming " + tpl + " expected shield capability")
		for narrow: bool in [true, false]:
			var box: VBoxContainer = VBoxContainer.new()
			root.add_child(box)
			FleetManifest.append_specs(box, C, preview, 1.0, narrow)
			await frames(1)
			var labels: Array = _shield_labels(box)
			var stat_rows: Array = box.get_children().filter(func(ch: Node) -> bool: return ch.has_meta("stat_row"))
			if has_sh:
				check(stat_rows.size() == 2 and labels.size() == 1 and (labels[0] as Label).text == want_in, "incoming " + tpl + " keeps shield row")
			else:
				check(stat_rows.size() == 2 and labels.is_empty() and not text(box).contains("Shields "), "incoming " + tpl + " omits shield row")
			box.queue_free(); await frames(1)
func press_slot(slot: int) -> void:
	var bs = buttons(page().workspace, "slot", slot); check(bs.size() == 1, "selected slot reachable")
	if not bs.is_empty(): bs[0].pressed.emit()
func fixture(fac := "sunward", count := 12) -> void:
	C.RUN = null; C.META = C.migrateMeta(C.defaultMeta()); C.SAVED_RUN = null; C.modal_d = null
	var adm = "vex"
	for id in C.ADMIRALS:
		if C.ADMIRALS[id].get("fac", "sunward") == fac: adm = str(id); break
	C.rng.rnd_seed(868); C.newRun(adm, fac)
	C.modal_d = null; C.RUN["fleet"] = []; C.RUN["inventory"] = ["prow"]; C.RUN["credits"] = 500
	var names = ["Wrath of Vesper", "Vigilant Ash", "Cold Fury", "Oath Flame", "Resolve of the Reach", "Cinder Vow", "Burning Spire", "Unyielding Oath", "Last Light", "Dawn's Promise", "Silent Ember", "Ashen Wake"]
	for i in count:
		var tpl = C.equivHull(["penitent", "harrow", "warden"][i % 3], fac)
		var ship = C.newShip(tpl); ship["name"] = names[i % names.size()] if i < 12 else "Sunward Martyr of the Ninth Pyre " + str(i)
		if i in [1, 2]: ship["hp"] = round(float(C.derive(ship)["maxHp"]) * 0.3)   # whole hull, as real play stores it (issue 894)
		C.RUN["fleet"].append(ship)
	C.RUN["flagUid"] = C.RUN["fleet"][0]["uid"] if count > 0 else ""
	C.fleetScreen("")

func readability(tag: String) -> void:
	var screen = Rect2(Vector2.ZERO, root.size)
	var labels = page().find_children("*", "Label", true, false)
	for l in labels:
		check(l.get_theme_font_size("font_size") / ui.k >= 16.99, tag + ": 17 px floor: " + l.text)
		if l.get_theme_font("font") == GS.sheet_name(): check(l.get_theme_font_size("font_size") >= ui.px(28), tag + ": name floor")
		# Scrollable areas intentionally retain content outside the visible screen.
		var ancestor = l.get_parent(); var scroll = false
		while ancestor != page():
			if ancestor is ScrollContainer: scroll = true; break
			ancestor = ancestor.get_parent()
		if not scroll: check(screen.grow(1).encloses(l.get_global_rect()), tag + ": on screen: " + l.text)
	check(page().sheet_w / page().width <= 0.25, tag + ": narrow detail sheet")
	var boxed = 0
	for b in page().find_children("*", "Button", true, false):
		var sb = b.get_theme_stylebox("normal")
		if b.theme_type_variation == &"UiF2BtnCta" and sb is StyleBoxTexture: boxed += 1
	check(boxed == 1, tag + ": only Done has an ember box")
	for n in page().find_children("*", "Control", true, false):
		if not (n is Label or n is Button): continue
		var col = n.get_theme_color("font_disabled_color" if n is Button and n.disabled else "font_color")
		for bg in [Color.WHITE, Color.BLACK]:
			var backing = bg.blend(Color(0, 0, 0, GS.LEDGER_VEIL_MIN))
			check((maxf(lum(col), lum(backing)) + 0.05) / (minf(lum(col), lum(backing)) + 0.05) >= 4.5, tag + ": contrast: " + n.text)
	var boxes = []
	for row in page().rows:
		var row_labels = row["button"].find_children("*", "Label", true, false)
		for l in row_labels:
			var p = TextParagraph.new(); p.width = l.size.x
			p.break_flags = TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE
			p.add_string(l.text, l.get_theme_font("font"), l.get_theme_font_size("font_size"))
			check(p.get_size().y <= l.size.y + 1, tag + ": row text fits: " + l.text)
			var y = l.global_position.y + (l.size.y - p.get_size().y) * 0.5
			for line in p.get_line_count():
				var sz = p.get_line_size(line); boxes.append({"rect": Rect2(l.global_position.x, y, sz.x, sz.y), "text": l.text}); y += sz.y
	for i in boxes.size():
		for j in range(i + 1, boxes.size()):
			check(not boxes[i]["rect"].grow(-1).intersects(boxes[j]["rect"].grow(-1)), tag + ": row overlap: " + boxes[i]["text"] + " / " + boxes[j]["text"])

func lum(col: Color) -> float:
	var f = func(x): return x / 12.92 if x <= 0.04045 else pow((x + 0.055) / 1.055, 2.4)
	return 0.2126 * f.call(col.r) + 0.7152 * f.call(col.g) + 0.0722 * f.call(col.b)

func capture(code: String) -> void:
	if shots == "": return
	await frames(12); await RenderingServer.frame_post_draw
	if preload("res://render/placeholder_guard.gd").stop_if_any(): failures += 1; return
	for art in page().portraits.values(): check(art["installed"], "capture has installed hull " + art["code"])
	check(preload("res://tools/picture_provenance.gd").save_png(root.get_texture().get_image(), shots.path_join("FL5_" + code + ".png"), preload("res://tools/picture_provenance.gd").capture_stage()) == OK, "capture " + code)
	print("shot FL5_" + code)

func capture_states() -> void:
	fixture(); await frames(); await capture("1080")
	page().select_ship(C.RUN["fleet"][1]["uid"]); await frames(); await capture("damaged")
	page().select_ship(C.RUN["fleet"][0]["uid"]); key(KEY_H); await frames(); await capture("hold"); key(KEY_ESCAPE)
	key(KEY_C); await frames(); await capture("doctrine"); key(KEY_ESCAPE)
	Input.warp_mouse(Vector2(350, 270))
	var motion = InputEventMouseMotion.new(); motion.position = Vector2(350, 270); motion.global_position = motion.position; Input.parse_input_event(motion)
	await create_timer(0.8).timeout; await capture("hover"); Input.warp_mouse(Vector2(10, 10))
	DisplayServer.window_set_size(Vector2i(3840, 2160)); root.size = Vector2i(3840, 2160); await frames()
	fixture(); await frames(); await capture("2160")
	DisplayServer.window_set_size(Vector2i(1920, 1080)); root.size = Vector2i(1920, 1080); await frames()
	fixture("sunward", 20); await frames(); page().manifest_scroll.scroll_vertical = 100000
	page().select_ship(C.RUN["fleet"][-1]["uid"]); await frames(); await capture("busy")

func run() -> void:
	var args = OS.get_cmdline_user_args()
	if args.size() == 2 and args[0] == "--shots":
		shots = args[1]; DirAccess.make_dir_recursive_absolute(shots)
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED); DisplayServer.window_set_size(Vector2i(1920, 1080))
	root.size = Vector2i(1920, 1080); root.content_scale_size = Vector2i.ZERO
	C = Campaign.new(); var err = C.load_tables()
	if err != "": printerr(err); quit(1); return
	C.persist_on = false; C.fixed_clock = true; C.teaching_tips = false
	check(C.MODULES.has("prow"), "fixture uses real refit")
	ui = UI.new(); root.add_child(ui); ui.bind(C); ui.use_3d_map = false
	await frames()
	if shots != "":
		await capture_states()
		print("FL5 captures: " + ("PASS" if failures == 0 else "FAIL"))
		ui.queue_free(); await frames(); preload("res://render/ship_view.gd").clear_static(); quit(0 if failures == 0 else 1); return
	fixture(); await frames()
	var before = snap(); ui.render(); await frames()
	check(snap() == before, "drawing is read only, including save and campaign random stream")
	check(page().rows.size() == 12 and page().rows[0]["damaged"] and page().rows[1]["damaged"] and not page().rows[2]["damaged"], "damage groups contain real ships")
	var first_row: Button = page().rows[0]["button"]
	check(first_row.get_theme_stylebox("hover") is StyleBoxFlat and first_row.get_theme_stylebox("pressed") is StyleBoxFlat,
		"fleet row shows hover and pressed states")
	check(page().manifest_scroll.get_v_scroll_bar().max_value <= page().manifest_scroll.size.y + 1, "twelve ships fit with no scroll at 1080")
	readability("1080"); await capture("1080")
	var source = C.RUN["fleet"][0]; var target = C.RUN["fleet"][3]
	page().select_ship(str(target["uid"])); page().select_ship(str(source["uid"])); key(KEY_C); key(KEY_ESCAPE); key(KEY_H); key(KEY_ESCAPE)
	check(snap() == before, "selection, doctrine inspection and hold inspection do not write")
	press_slot(0); await frames()
	var fit = buttons(page().workspace, "inventory_index", 0); check(fit.size() == 1 and not fit[0].disabled, "empty slot opens compatible hold refit")
	if not fit.is_empty(): fit[0].pressed.emit()
	await frames()
	check(source["mods"] == ["prow"] and C.RUN["inventory"].is_empty(), "real Fleet screen performs a refit")
	press_slot(0); await frames()
	check(not page().state["held"].is_empty(), "filled slot starts a local move")
	var held_slot: Button = buttons(page().workspace, "slot", 0)[0]
	for st in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color"]:
		check(held_slot.get_theme_color(st) == GS.MAP_EMBER, "held refit keeps ember text in " + st)
	check(held_slot.get_theme_stylebox("focus").get_margin(SIDE_LEFT) == ui.px(38), "held refit focus keeps the icon inset")
	# A full target does not silently strip the source or write a partial transfer.
	var filled_target = C.RUN["fleet"][4]
	for i in int(C.HULLS[filled_target["tpl"]]["slots"]): filled_target["mods"].append("prow")
	before = snap(); page().select_ship(filled_target["uid"])
	check(snap() == before and not page().state["held"].is_empty(), "full target leaves source and held refit intact")
	check(page().state["uid"] == source["uid"] and text(page().workspace).contains(str(filled_target["name"]) + ": Slot") and text(page().workspace).contains("taken by " + ui.T3.title_case(C.modName("prow"))), "failed move names the item that fills the slot, without changing ships")
	var cancel = page().workspace.find_children("*", "Button", true, false).filter(func(b): return b.text == "Cancel Move")
	check(cancel.size() == 1, "failed move offers a mouse Cancel")
	if cancel.size() == 1: cancel[0].pressed.emit()
	else: page().select_ship(source["uid"]); key(KEY_ESCAPE)
	check(snap() == before and page().state["held"].is_empty(), "cancel move is read only")
	press_slot(0); page().select_ship(str(target["uid"])); await frames()
	check(source["mods"].is_empty() and target["mods"] == ["prow"], "clicking another ship transfers through real campaign actions")
	var remove = buttons(page().workspace, "remove_slot", 0)
	if not remove.is_empty(): remove[0].pressed.emit()
	await frames(); check(target["mods"].is_empty() and C.RUN["inventory"] == ["prow"], "remove returns refit to the hold")
	# An incompatible carrier refit stays visible but cannot fit to this cruiser.
	var carrier_mod = ""
	for id in C.MODULES:
		if C.MOD_NEED.get(id) == "carrier": carrier_mod = str(id); break
	check(carrier_mod != "", "real carrier-only refit exists")
	if carrier_mod != "":
		C.RUN["inventory"].append(carrier_mod); C.fleetScreen(""); await frames(); key(KEY_H)
		var incompatible = buttons(page().workspace, "inventory_index", 1)
		check(incompatible.size() == 1 and incompatible[0].disabled, "incompatible refit remains disabled")
		if incompatible.size() == 1:
			check(incompatible[0].get_theme_color("font_disabled_color") == GS.TEXT3
				and incompatible[0].mouse_default_cursor_shape == Control.CURSOR_ARROW, "disabled refit shows dim ink and an arrow")
	await capture("hold"); key(KEY_ESCAPE)
	# Pending promotions stay on the selected ship's sheet; issue 4049 Package 2A opens them on the one batched card, this ship first.
	target["cap"]["pending"] = 1; C.fleetScreen(""); await frames()
	var promotion = page().detail.find_children("*", "Button", true, false).filter(func(b): return b.text == "Choose Promotion Perk")
	check(not promotion.is_empty(), "promotion remains reachable")
	if not promotion.is_empty():
		promotion[0].pressed.emit(); await frames(); check(C.modal_d != null and C.modal_d["kind"] == "promotions" and C.modal_d["data"]["ships"][0]["uid"] == target["uid"], "real promotion card opens with this ship first")
		if C.modal_d != null:
			var action = C.modal_d["acts"][0]; C.act(action[0], action[1]); await frames()
			check(int(target["cap"]["pending"]) == 0 and target["cap"]["perks"].size() == 1, "promotion applies and returns to Fleet")
	key(KEY_C); await frames(); await capture("doctrine")
	var credit = C.RUN["credits"]; var action = buttons(page().workspace, "faction_action", true)
	check(action.size() == 1 and not action[0].disabled, "faction action remains reachable")
	if not action.is_empty(): action[0].pressed.emit()
	await frames(); check(C.RUN["credits"] == credit - 40 and C.page["kind"] == "map", "doctrine uses original cost and original return route")
	C.fleetScreen(""); await frames(); page().primary.pressed.emit(); await frames(); check(C.page["kind"] == "map", "Done returns to map")
	# issue 1559 item 9: a mouse click on a ship row picks it without keeping the keyboard, so Enter (through the engine's
	# input path) is the screen's Done, not a second press of the row
	C.fleetScreen(""); await frames()
	var row_b: Button = page().rows[1]["button"]; var at = row_b.get_global_rect().get_center()
	for pressed in [true, false]:
		var mb = InputEventMouseButton.new(); mb.button_index = MOUSE_BUTTON_LEFT; mb.position = at; mb.global_position = at; mb.pressed = pressed
		root.push_input(mb); await process_frame
	await frames()
	var fo = root.gui_get_focus_owner()
	check(fo == null or not (fo in page().rows.map(func(r): return r["button"])), "item 9: a clicked ship row does not keep the keyboard")
	for pressed in [true, false]:
		var ke = InputEventKey.new(); ke.keycode = KEY_ENTER; ke.physical_keycode = KEY_ENTER; ke.pressed = pressed
		root.push_input(ke); await process_frame
	await frames(); check(C.page["kind"] == "map", "item 9: Enter after a row click is Done")
	var yard = {"stock": {"hulls": [], "mods": [], "sold": [], "cap": []}}
	C.yard_node = yard; C.fleetScreen("shipyard"); await frames(); key(KEY_ENTER); await frames()
	check(C.page["kind"] == "shipyard", "Done returns to originating shipyard")
	for sz in [Vector2i(1920, 1080), Vector2i(2560, 1440), Vector2i(3840, 2160)]:
		if shots != "": DisplayServer.window_set_size(sz)
		root.size = sz; await frames(); fixture(); await frames(); readability(str(sz))
		check(page().manifest_scroll.get_v_scroll_bar().max_value <= page().manifest_scroll.size.y + 1, "twelve ships fit at " + str(sz))
		if sz.y == 2160: await capture("2160")
	root.size = Vector2i(1920, 1080)
	if shots != "": DisplayServer.window_set_size(root.size)
	await frames()
	for fac in C.RUN_FACTIONS:
		fixture(fac, 20); await frames(); readability(fac + " long fleet")
		check(page().rows.size() == 20, "all ships remain reachable for " + fac)
		page().manifest_scroll.scroll_vertical = 100000; page().select_ship(C.RUN["fleet"][-1]["uid"]); await frames()
		check(text(page().detail).contains(C.RUN["fleet"][-1]["name"].to_upper()), "last ship's full name remains reachable")
		if fac == "sunward": await capture("busy")
	for scale in [0.8, 1.4]:
		UI.UiScale.player = scale; ui._rescale(); fixture("glasswrights", 20); await frames(); readability("player scale " + str(scale))
		var change = page().find_children("*", "Button", true, false).filter(func(b): return b.text.begins_with("Change"))
		var manifest_edge: float = (72 + page().manifest_w) * page().k
		var change_edge: float = change[0].get_global_rect().end.x if change.size() == 1 else -1
		check(change_edge > 0 and change_edge <= manifest_edge + 1,
			"Change stays inside the manifest at scale %s (ends at %.1f against %.1f)" % [scale, change_edge, manifest_edge])
		var primary_words: Array = page().primary.find_children("*", "Label", true, false)
		check(primary_words.size() == 1 and primary_words[0].text == "DONE" and page().primary.get_global_rect().encloses(primary_words[0].get_global_rect()),
			"Done fits without a repeat key hint at scale " + str(scale))
	for size in [Vector2i(1280, 720), Vector2i(1920, 1080)]:
		root.size = size
		for scale in [0.9, 1.0, 1.1, 1.2, 1.3]:
			UI.UiScale.set_player(scale)
			ui._rescale()
			fixture("sunward", 3)
			await frames()
			var p = page()
			var usable: float = p.manifest_w + p.middle_w + p.sheet_w
			check(is_equal_approx(p.manifest_w / usable, 0.32) and is_equal_approx(p.middle_w / usable, 0.42) and is_equal_approx(p.sheet_w / usable, 0.26), "32/42/26 at %s x %s" % [size, scale])
			check(not text(p.workspace).contains("WRATH OF VESPER") and text(p.detail).contains("WRATH OF VESPER"), "one selected ship heading")
			var rows: Array = p.detail.find_children("*", "HBoxContainer", true, false).filter(func(row): return row.has_meta("weapon_row"))
			check(rows.size() == C.derive(C.flagshipOf()).weapons.size() + 1, "one row per derived weapon and header")
			for row: HBoxContainer in rows:
				check(row.get_child_count() == 4 and row.get_global_rect().end.x <= p.detail.get_global_rect().end.x + 1, "weapon row fits")
				for i in row.get_child_count():
					check(row.get_child(i).global_position.x == rows[0].get_child(i).global_position.x, "weapon columns align")
		# Longest faction action title ("Shake down the lanes") must not overflow price or cross the separator at 130%.
		UI.UiScale.set_player(1.3)
		ui._rescale()
		fixture("hullbreakers", 3)
		await frames()
		var cp = page()
		var fa_titles: Array = cp.find_children("*", "Label", true, false).filter(func(l): return l.has_meta("fa_title"))
		var fa_prices: Array = cp.find_children("*", "Label", true, false).filter(func(l): return l.has_meta("fa_price"))
		var fa_rules: Array = cp.find_children("*", "ColorRect", true, false).filter(func(r): return r.has_meta("fa_rule"))
		check(fa_titles.size() == 1 and fa_prices.size() == 1 and fa_rules.size() == 1, "corsair action header nodes exist at %s" % [size])
		if fa_titles.size() == 1 and fa_prices.size() == 1 and fa_rules.size() == 1:
			var t_lbl: Label = fa_titles[0]
			var p_lbl: Label = fa_prices[0]
			var r_rect: ColorRect = fa_rules[0]
			var t_r := t_lbl.get_global_rect()
			var p_r := p_lbl.get_global_rect()
			var r_r := r_rect.get_global_rect()
			check(t_r.end.x <= p_r.position.x + 1.0 and t_r.end.y <= r_r.position.y + 1.0
				and p_r.end.y <= r_r.position.y + 1.0 and t_lbl.get_visible_line_count() >= t_lbl.get_line_count(),
				"corsair Shake down the lanes heading stays clear of price and separator at %s 130%% (title=%s price=%s rule=%s)" % [size, t_r, p_r, r_r])
		fixture("hullbreakers", 0)
		await frames()
		var ep = page()
		var e_rules: Array = ep.find_children("*", "ColorRect", true, false).filter(func(r): return r.has_meta("fa_rule"))
		var e_lbls: Array = ep.find_children("*", "Label", true, false).filter(func(l): return l.has_meta("fa_empty"))
		check(e_rules.size() == 1 and e_lbls.size() == 1 and e_lbls[0].get_global_rect().position.y >= e_rules[0].get_global_rect().end.y,
			"empty corsair fleet label stays below the separator at %s 130%%" % [size])
	UI.UiScale.player = 1.0; ui._rescale()
	await check_shield_rows()
	fixture("sunward", 0); await frames(); check(text(page()).contains("No ships"), "empty fleet stays usable")
	print("FL5: " + ("PASS" if failures == 0 else "FAIL " + str(failures)))
	ui.queue_free(); await frames(); preload("res://render/ship_view.gd").clear_static(); quit(0 if failures == 0 else 1)
