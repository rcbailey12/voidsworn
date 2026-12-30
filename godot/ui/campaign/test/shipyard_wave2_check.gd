extends SceneTree
## Issue 4000 (Tier 3 UI Wave 2B): the Shipyard's spatial consequences and the R177 Say Less trim, headless.
## Proves the arc delta ghost against rules.gd cell by cell, the anchored hull-to-hull compare (selected ship, not zero,
## and the same commit either way), C Compare by key and key hint, the four tracks (only changed stats move), the CP and
## refit-slot cells, the funds and limit warnings in the kit's shape (no BLOOD), the wedge and row link, the fitted
## slot strip and the inspected rim, the moved R177 words on their hovers, 17 px and 4.5:1, no overlaps at 90 to 130 percent,
## and that every hover leaves the run, the save, the RNG and the UID counter alone (RULEBOOK 9.9).

const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const Tips := preload("res://ui/campaign/campaign_tips.gd")
const Yard := preload("res://ui/campaign/shipyard.gd")
const PreviewOp := preload("res://campaign/preview_op.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const UiF2 := preload("res://ui/theme/ui_f2_theme.gd")
const RulesScript := preload("res://rules/rules.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const SYTheme := preload("res://ui/theme/shipyard_theme.gd")
const Diagram := preload("res://ui/theme/shipyard_diagram.gd")
const WeaponCard := preload("res://ui/theme/t3/t3_weapon_card.gd")

# The bench's brightest stop and the yard's darkest ground (RULEBOOK 9.4: 4.5:1 over both).
const BENCH_BRIGHT := Color("#2d3740")
const SCALES := [0.9, 1.0, 1.1, 1.2, 1.3]

var C := Campaign.new()
var ui: CampaignUI
var rules = RulesScript.new()
var fails := 0
var stop := {}
var flag_uid := ""
var dread_uid := ""


func _initialize() -> void: _run.call_deferred()


func _run() -> void:
	var err := C.load_tables()
	if not err.is_empty(): printerr(err); quit(1); return
	C.fixed_clock = true
	C.seed_rng(4000)
	C.newRun("vex", "sunward")
	C.RUN["credits"] = 650
	C.RUN["cpCap"] = 40
	C.RUN["inventory"] = ["chaser", "prow"]
	C.RUN["cores"] = ["warden"]
	C.RUN["fleet"].append(C.newShip("ascendant"))
	var s: Dictionary = C.flagshipOf()
	s["hp"] = 94.0
	s["yard_sections"] = {"prow": {"hp": 0.0, "max": 40.0, "broken": true}}
	flag_uid = str(s["uid"])
	dread_uid = str(C.RUN["fleet"].back()["uid"])
	C.modal_d = null
	stop = {"id": "SY-W2", "type": "shipyard", "stock": {"hulls": ["warden"], "cap": ["warden"], "mods": [], "sold": []}}
	C.shipyardScreen(stop)
	ui = CampaignUI.new()
	root.add_child(ui)
	ui.C = C
	ui.use_3d_map = false
	ui.set_process(false)
	ui.teaching = Tips.new()
	ui.teaching.disabled = true
	ui.add_child(ui.teaching)
	await _resize(Vector2i(1920, 1080), 1.0)
	var first := _snapshot()
	await _view_3d(true)   # issue 4805: the gantry, the bench's schematic and the gun rows stand behind this button
	_check_rest()
	_check_r177()
	await _check_hull_compare()
	await _check_compare_toggle()
	_check_links()
	await _check_refit_arc()
	await _check_two_page_workspace()
	await _check_read_only_sweep()
	check(_snapshot() == first, "every hover, toggle and wedge above left the run, the save, the RNG and the UID counter alone")
	await _check_warnings()
	await _check_scales()
	await _check_equipped()
	await _check_sale_preview()
	print("Shipyard Wave 2B: " + ("PASS" if fails == 0 else "FAIL (%d)" % fails))
	quit(1 if fails > 0 else 0)


# ---------------------------------------------------------------- at rest
func _check_rest() -> void:
	var yard := _yard()
	var side: Control = yard.find_child("CompareTracks", true, false)
	check(side != null, "the bench carries the compare tracks")
	if side == null: return
	var keys := side.get_children().filter(func(c): return c.has_meta("yard_track")).map(func(c): return str(c.get_meta("yard_track")))
	check(keys == ["hull", "shield", "volley", "speed"], "four aligned tracks: Hull, Shield, Volley, Speed: " + str(keys))
	check(yard._tracks.keys().all(func(k): return yard._tracks[k]["col"].get_meta("track_state") == "rest"), "every track rests with no preview")
	check(side.find_children("*", "Panel", true, false).is_empty() and side.find_children("*", "PanelContainer", true, false).is_empty(),
		"the tracks are unboxed (the engraved groove is the bar)")
	check(_meter_keys(yard) == ["hull", "shield_pool"], "the hull and shield pool meters keep their keys")
	var ro: Dictionary = yard._cp_view.get_meta("readout")
	var cp_words := "%s / %s" % [C.numstr(C.fleetCP()), C.numstr(C.commandCap())]
	check(is_equal_approx(float(yard._cp_view.get_meta("used", -1.0)), C.fleetCP()) and is_equal_approx(float(yard._cp_view.get_meta("cap", -1.0)), C.commandCap()),
		"the CP cells read the fleet's points against the limit")
	var purse: Control = yard.find_child("PursePlate", true, false)
	for fact in [cp_words, C.numstr(C.RUN["credits"])]:   # issue 4269: one fact, one place
		var said: Array = _labels(yard).filter(func(l): return l.is_visible_in_tree() and l.text == fact and l != ro["now"])
		check(said.size() == 1 and purse.is_ancestor_of(said[0]), "at rest %s reads once, in the page head (%d)" % [fact, said.size()])
	check(ro["now"].visible and ro["now"].text == cp_words, "the CP bar stands beside its own figure (issue 4299: %s)" % ro["now"].text)
	check(yard._cp_view.find_children("*", "HBoxContainer", true, false).size() >= 1, "the CP cells are the kit's level gauge")
	check(not yard._funds_row.visible and yard._funds_row.get_meta("funds_state", "rest") == "rest" and not yard._funds["mark"].visible
		and not yard._strip_warn.visible, "at rest the bench keeps the room for what an order leaves, with no figure and no warning")
	var slot: Control = yard.find_child("ConsequenceSlot", true, false)
	check(slot != null and slot.get_parent() == yard.find_child("CompareTracks", true, false), "the funds and warning share one kept slot under the tracks")


# ---------------------------------------------------------------- R177: moved words live on hovers, nothing deleted
func _check_r177() -> void:
	var yard := _yard()
	var labels := _labels(yard)
	var texts := labels.map(func(l): return l.text)
	for gone in [Yard.CAPTURED_WORDS, Yard.CORE_WORDS, "VOLLEY · RANGE · HIT AT RANGE"]:
		check(not texts.has(gone), "R177: the long words no longer sit on the screen: " + gone)
	check(not texts.any(func(t): return t.begins_with("Last battle damage")), "R177: the damage note is trimmed")
	# Issue 4030 R3 (Option 2B): the lost sections are a compact warning pill inside the arc bench's bottom-left corner
	# ("Prow lost" with the kit's warning shape), never a stray line above ARMAMENT; the full sentence is its hover.
	var pill: Control = yard.find_child("DamagePill", true, false)
	var words: Label = yard.find_child("DamageWords", true, false)
	var bench: Control = yard.find_child("ShipyardArcDiagram", true, false)
	var corner_ok := pill != null and bench != null and pill.get_parent() == bench
	if corner_ok:
		var pr: Rect2 = pill.get_global_rect()
		var br: Rect2 = bench.get_global_rect()
		corner_ok = br.grow(1.0).encloses(pr) and pr.position.x - br.position.x <= 12.0 * yard.k and br.end.y - pr.end.y <= 12.0 * yard.k
	check(corner_ok and words != null and words.has_meta("yard_warn") and words.text.ends_with(" lost") and not words.text.begins_with("Damage")
		and words.autowrap_mode == TextServer.AUTOWRAP_OFF and words.get_line_count() == 1 and pill.size.x > 65.0 * yard.k
		and bench.corner_note_h >= pill.size.y + 10.0 * yard.k
		and pill.tooltip_text.begins_with("Last battle damage") and pill.mouse_filter == Control.MOUSE_FILTER_PASS
		and not labels.any(func(l): return l.text.begins_with("Damage · ")),
		"R177 / R3: the damage pill sits single-line at natural width in the arc bench's bottom-left corner, updates corner_note_h, and keeps the full sentence on hover (w=%.1f, note_h=%.1f)" % [
			pill.size.x if pill != null else 0.0, bench.corner_note_h if bench != null else 0.0])
	var tips := yard.find_children("*", "Control", true, false).map(func(c): return c.tooltip_text)
	check(tips.any(func(t): return t.begins_with("Each row: volley damage")), "R177: the ARMAMENT legend moved to the title's hover")
	check(tips.has(Yard.CAPTURED_WORDS), "R177: the captured-hull sentence is the Captured hulls heading's hover")
	check(tips.has(Yard.CORE_WORDS), "R177: the mind-stamp sentence is the Recovered mind-stamps heading's hover")
	var buys: Array = yard.find_children("*", "Button", true, false).filter(func(b): return b.get_meta("press_act", "") == "buyHull")
	check(buys.size() == 2 and buys[1].tooltip_text.ends_with(Yard.CAPTURED_WORDS), "R177: the captured offer's Buy hover keeps the sentence")
	var rebuild: Array = yard.find_children("*", "Button", true, false).filter(func(b): return b.get_meta("press_act", "") == "restoreCore")
	check(rebuild.size() == 1 and rebuild[0].tooltip_text.ends_with(Yard.CORE_WORDS), "R177: Rebuild's hover keeps the mind-stamp sentence")
	# Issue 4597: the command points and the price are framed pills, and the line under the name keeps the class and slots.
	var cp_pills: Array = yard.find_children("CpPill", "PanelContainer", true, false)
	check(cp_pills.size() == 3 and cp_pills.all(func(p): return p.has_meta("t3_e3_pill") and p.tooltip_text.contains("command point")),
		"R177: each hull offer frames its command points, with the full words on hover (%d)" % cp_pills.size())
	check(yard._hull_cards.all(func(card): return not card.line.text.contains("CP")), "an offer never repeats its command points in its line")
	for t in ["HULL", "SHIELD", "VOLLEY", "SPEED"]:
		var col: Control = yard.find_child("Track_" + t.to_lower(), true, false)
		check(col != null and not col.tooltip_text.is_empty(), "R177: the " + t + " track explains itself on hover")


# ---------------------------------------------------------------- anchored hull-to-hull compare
func _check_hull_compare() -> void:
	await _resize(Vector2i(1920, 1080), 1.0)
	var yard := _yard()
	check(yard.selected["uid"] == flag_uid and yard.compare_baseline("buyHull") == flag_uid, "an offer compares against the selected ship by default")
	var buy := _button("buyHull", "warden")
	var before := _snapshot()
	_hover(buy)
	var anchored := PreviewOp.plan(C, "buyHull", "warden", -1, flag_uid)
	var alone := PreviewOp.plan(C, "buyHull", "warden", -1)
	check(anchored["baseline_uid"] == flag_uid and alone["baseline_uid"] == "", "the plan names its baseline")
	for field in ["ship", "entries", "price", "purse", "reason", "key", "captured"]:
		check(str(anchored.get(field)) == str(alone.get(field)), "the baseline re-anchors rows only; the commit is the same: " + field)
	var was := PreviewOp.compare_stats(C, yard.selected)
	var now := PreviewOp.compare_stats(C, anchored["ship"])
	var anchored_ok := true
	for row: Dictionary in anchored["rows"]:
		var key: String = row["stat_key"]
		anchored_ok = anchored_ok and is_equal_approx(float(row["old"]), float(was[key])) and is_equal_approx(float(row["new"]), float(now[key]))
	check(anchored_ok and anchored["rows"].any(func(r): return r["stat_key"] == "hull" and is_equal_approx(float(r["old"]), 94.0)),
		"every compare row runs from the selected ship's own figure to the offer's (hull from 94, not from zero)")
	check(anchored["rows"].any(func(r): return r["stat_key"] == "volley") and anchored["rows"].any(func(r): return r["stat_key"] == "reach"),
		"the compare carries the whole volley and the reach")
	var shown := _preview_rows(yard)
	check(shown == anchored["rows"].filter(func(r): return not is_zero_approx(float(r["delta"]))), "the preview's change list carries the anchored rows exactly")
	# Issue 4030: each armament row reads "dmg · Range · hit" plus plain tags; the nominal range and falloff are its hover.
	var arm_rows: Array = yard._live_stats.find_children("*", "Control", true, false).filter(func(n): return n.has_meta("yard_weapon_row"))
	var row_re := RegEx.create_from_string("^[0-9.]+ dmg · Range [0-9]+ · [0-9]+% hit( · [A-Z][A-Za-z -]*[0-9]*)*$")
	check(not arm_rows.is_empty() and arm_rows.all(func(r): return row_re.search(str(r.get_meta("row_line"))) != null)
		and arm_rows.all(func(r): return str(r.get_meta("weapon_summary")["tooltip"]).contains("nominal"))
		and not arm_rows.any(func(r): return str(r.get_meta("row_line")).contains("Pierces") or str(r.get_meta("row_line")).contains("Strips")),
		"armament rows read dmg, range, hit and tags; the range detail lives in the hover: " + str(arm_rows.map(func(r): return r.get_meta("row_line"))))
	# Issue 4030: no PREVIEW list repeating the chips and tracks; the armament rows stay; other trade-offs are at most
	# three tags on the ARMAMENT line; the stat chips carry their own deltas.
	check(not _labels(yard).any(func(l): return l.is_visible_in_tree() and l.text.to_upper() == "PREVIEW") and yard._live_stats.is_visible_in_tree(),
		"the preview shows no PREVIEW list and keeps the armament rows in place")
	# Issue 4269: the tags sit on one line of their own under the stat chips (never in the chips' row, never on the ARMAMENT
	# line), whole.
	var tags: Label = yard._delta_stats
	var chips: Control = yard._tiles["ARMOR"]["tile"].get_parent()
	var arm_well: Control = yard.find_child("ArmamentWell", true, false)
	var action_well: Control = yard.find_child("ActionWell", true, false)
	var rail_title: Label = yard.find_child("ActionRailTitle", true, false)
	var arm_title: Label = yard.find_child("ArmamentTitle", true, false)
	check(not tags.text.is_empty() and not tags.text.contains("\n") and not chips.is_ancestor_of(tags) and tags.get_parent() == chips.get_parent()
		and tags.global_position.y >= chips.get_global_rect().end.y - 0.5 and not arm_well.is_ancestor_of(tags),
		"the other trade-offs read on their own line under the stat chips: " + tags.text)
	check(tags.get_theme_font("font").get_string_size(tags.text, HORIZONTAL_ALIGNMENT_LEFT, -1, tags.get_theme_font_size("font_size")).x <= tags.size.x,
		"and no tag is cut")
	# Issue 4030 R3 (Option 2B): the Ship Orders sit in a well framed like ARMAMENT, with the same header and divider.
	check(arm_well != null and action_well != null and rail_title != null and arm_title != null and rail_title.text == "SHIP ORDERS"
		and arm_well.get_global_rect().end.x <= action_well.get_global_rect().position.x + 1.0
		and action_well.is_ancestor_of(rail_title) and yard.find_child("ActionRailDivider", true, false) == null
		and rail_title.get_theme_font_size("font_size") == arm_title.get_theme_font_size("font_size")
		and rail_title.get_theme_font("font") == arm_title.get_theme_font("font")
		and rail_title.get_theme_color("font_color") == arm_title.get_theme_color("font_color")
		and (action_well as PanelContainer).get_theme_stylebox("panel").get_meta("t3_style", &"") == (arm_well as PanelContainer).get_theme_stylebox("panel").get_meta("t3_style", &"-"),
		"ArmamentWell sits left of a matching SHIP ORDERS well (same frame, header size, weight and colour)")
	check(not yard._tiles.has("SPEED") and yard._tiles.keys() == ["ARMOR", "TURNS", "COMMAND"], "SPEED reads once, on its track; the chips are Armor, Turns, Command")
	check(yard._tiles.values().any(func(t): return t["tile"].get_meta("tile_state", "rest") in ["gain", "loss"] and t["mark"].visible),
		"the stat chips show the compare inline with a signed change")
	# The tracks: the warden is lighter than the flagship on hull, so Hull falls: the new figure and a red minus change.
	var hull: Dictionary = yard._tracks["hull"]
	check(hull["col"].get_meta("track_state") == "loss" and hull["mark"].visible and str(hull["mark"].text).begins_with("\u2212")
		and not hull["mark"].get_meta("delta_up") and not hull["mark"].get_meta("delta_better")
		and hull["mark"].get_theme_color("font_color").is_equal_approx(SYTheme.HULL_LOW_BENCH), "the Hull track shows its new figure and a red minus change")
	for key in yard._tracks:
		var t: Dictionary = yard._tracks[key]
		var moved: bool = t["col"].get_meta("track_state") != "rest"
		var mark_ok: bool = not moved or (t["mark"].get_meta("delta_up") == (t["col"].get_meta("track_state") == "gain")
			and str(t["mark"].text).begins_with("+" if t["mark"].get_meta("delta_up") else "\u2212"))
		check(mark_ok, "the %s change's sign follows its number" % key)
	check(yard._inspector.find_children("*", "Control", true, false).all(func(c): return not (c is Yard.DeltaMark) or c is Label),
		"no triangle arrows: every change is a signed figure")
	# The arc delta ghost: exactly the cells rules.gd says changed, with the offer's own guns.
	var geo: Dictionary = yard.diagram.get_delta_geometry()
	var want := _expected_delta(C.derive(yard.selected), C.derive(anchored["ship"]))
	check(geo.get("compare", false) and _same(geo["gained_cells"], want["gained"]) and _same(geo["lost_cells"], want["lost"])
		and _same(geo["reduced_cells"], want["reduced"]), "the hull compare's arc delta matches rules.gd cell by cell")
	check(not want["paired"] and not geo["paired"] and not want["lost"].is_empty(), "another hull reads as the union of its guns and shows lost reach (hatched)")
	# The strip: one more hull's CP lit, the funds left, no warning (affordable, inside the limit).
	var cp_after := C.fleetCP() + float(C.HULLS["warden"]["cp"])
	check(is_equal_approx(float(yard._cp_view.get_meta("after", -1.0)), cp_after), "the CP cells project the new hull's points")
	check(yard._funds_row.visible and yard._funds["mark"].visible and yard._funds["mark"].text == "\u2212" + C.numstr(float(anchored["price"]))
		and yard._funds["now"].text == C.numstr(float(C.RUN["credits"]) - float(anchored["price"])), "the funds line reads what is left and the price spent")
	check(not yard._strip_warn.visible, "no warning for an affordable hull inside the CP limit")
	check(yard._inspected == buy, "the inspected offer wears the bright steel rim")
	check(_snapshot() == before, "the hull compare preview is read-only")
	_unhover(buy)
	check(yard._inspected == null and not yard.diagram.has_proposal() and not yard._funds["mark"].visible
		and yard._funds_row.get_meta("funds_state") == "rest", "leaving the offer puts the bench back")


# ---------------------------------------------------------------- C Compare: key and key hint
func _check_compare_toggle() -> void:
	var yard := _yard()
	var buy := _button("buyHull", "warden")
	var before := _snapshot()
	_hover(buy)
	var key := InputEventKey.new()
	key.keycode = KEY_C
	key.pressed = true
	yard._unhandled_key_input(key)
	check(not yard._compare and yard.compare_baseline("buyHull") == "", "C turns the compare off")
	check(yard._compare_words.text == "Offers stand alone" and yard._compare_pill.text == "Compare: Off", "the toggle and its words say the offer stands alone")
	check(yard._tracks.keys().all(func(k): return yard._tracks[k]["col"].get_meta("track_state") == "alone"), "with compare off each track shows the offer alone")
	var geo: Dictionary = yard.diagram.get_delta_geometry()
	check(not geo.get("compare", true) and geo["gained_cells"].is_empty() and geo["lost_cells"].is_empty(), "with compare off the bench drops the ghost")
	var alone := PreviewOp.plan(C, "buyHull", "warden", -1)
	var shown := _preview_rows(yard)
	check(shown == alone["rows"].filter(func(r): return not is_zero_approx(float(r["delta"]))), "with compare off the change list is the offer's own rows")
	var hint: Button = yard.find_child("CompareToggle", true, false)
	check(hint != null and hint.get_child_count() == 0 and hint.tooltip_text.ends_with("(C)"), "the Hull Broker's Compare toggle wears no key and names C on its hover")
	if hint != null:
		hint.pressed.emit()
	check(yard._compare and yard.compare_baseline("buyHull") == flag_uid and yard._compare_words.text.begins_with("Comparing ") and yard._compare_words.text.ends_with(" with " + str(yard.selected["name"])),   # issue 4054 B3
		"the toggle turns the compare back on against the selected ship")
	var shift := InputEventKey.new()
	shift.keycode = KEY_C
	shift.pressed = true
	shift.shift_pressed = true
	yard._unhandled_key_input(shift)
	check(yard._compare, "Shift+C is not the compare key")
	_unhover(buy)
	check(_snapshot() == before, "C Compare is UI state only")


# ---------------------------------------------------------------- the wedge and row link
func _check_links() -> void:
	var yard := _yard()
	var rows: Dictionary = yard._row_by_weapon
	check(rows.size() == C.derive(yard.selected)["weapons"].size() and rows.size() > 1, "every gun has an armament row on the link")
	for i in rows:
		yard.diagram.weapon_hovered.emit(i)
		check(rows.keys().all(func(j): return bool(rows[j].get_meta("lit", false)) == (j == i)) and yard.diagram._highlight_idx == i,
			"a cone under the pointer lights its row %d (brackets) and only that one" % i)
	yard.diagram.weapon_hovered.emit(-1)
	check(rows.keys().all(func(j): return not rows[j].get_meta("lit", false)), "off every cone no row is lit")
	for i in rows:
		rows[i].mouse_entered.emit()
		check(yard.diagram._highlight_idx == i and rows[i].get_meta("lit", false), "hovering row %d lights its cone" % i)
		rows[i].mouse_exited.emit()
	# weapon_at: a point inside a gun's own cone at its own reach resolves to a gun that truly covers it, never further out.
	var d = yard.diagram
	var lay: Dictionary = d._compute_layout()
	var pxh: float = lay["px_per_hex"]
	var box: Vector2 = d._compute_ship_box(pxh, lay["max_radius"])
	check(d.weapon_at(lay["center"]) == -1, "the hull itself is no cone")
	for w: Dictionary in d._weapons:
		var deg := _inner_degree(w["mask"])
		var ring := int(w["max_range"])
		var p: Vector2 = lay["center"] + Vector2.from_angle(Diagram.BOW_SCREEN_RAD + deg_to_rad(float(deg))) * (float(ring) - 0.5) * pxh
		if absf((p - lay["center"]).x) <= box.x * 0.5 and absf((p - lay["center"]).y) <= box.y * 0.5:
			continue
		var got: int = d.weapon_at(p)
		var hit: Dictionary = d._weapons[got] if got >= 0 else {}
		check(got >= 0 and (hit["mask"] as PackedByteArray)[deg + 180] > 0 and int(hit["max_range"]) >= ring and int(hit["max_range"]) <= ring,
			"weapon_at finds the gun covering %s at %d deg, ring %d" % [w["name"], deg, ring])


# ---------------------------------------------------------------- a refit's arc delta (Swivel Arc Mounts)
func _check_refit_arc() -> void:
	_pick(dread_uid)
	await _frames()
	var yard := _yard()
	check(yard.selected["uid"] == dread_uid, "the dreadnought is selected")
	var fit := yard._offers.hexes[yard.stock.mods.size()]
	check(fit.get_meta("offer_hex", {}).get("mod") == "chaser" and not fit.disabled, "Swivel Arc Mounts are in the hold")
	var before := _snapshot()
	_hover(fit)
	var plan := PreviewOp.plan(C, "refit", dread_uid, 0)
	var geo: Dictionary = yard.diagram.get_delta_geometry()
	var want := _expected_delta(C.derive(yard.selected), C.derive(plan["ship"]))
	check(geo.get("compare", false) and _same(geo["gained_cells"], want["gained"]) and _same(geo["lost_cells"], want["lost"])
		and _same(geo["reduced_cells"], want["reduced"]), "Swivel Arc Mounts' arc delta matches rules.gd cell by cell")
	check(want["paired"] and geo["paired"] and not want["gained"].is_empty() and want["lost"].is_empty(),
		"each gun reads against itself: the widening gains reach (even under the turret's ring) and loses none")
	var reduced := {}
	for c in want["reduced"]:
		reduced[c] = true
	check(Array(want["gained"]).all(func(c): return reduced.has(c)), "every gained cell is the widened arc, so it wears the reduced mark")
	check(not geo["gained"].is_empty() and not geo["reduced"].is_empty(), "the bench has bands to draw for gained and reduced reach")
	check(yard._tracks.keys().all(func(k): return yard._tracks[k]["col"].get_meta("track_state") == "rest"),
		"a refit that changes no headline figure moves no track")
	var slots: Control = yard._slot_view
	check(slots != null and is_equal_approx(float(slots.get_meta("after", -1.0)), 1.0)
		and slots.get_meta("readout")["now"].text == "1 / %d" % int(C.HULLS["ascendant"]["slots"]), "the refit-slot cells project the slot it takes")
	check(not yard._funds["mark"].visible and not yard._strip_warn.visible, "a free fit from the hold spends nothing, so the funds stay at rest")
	check(_snapshot() == before, "the refit preview is read-only")
	_unhover(fit)


# ---------------------------------------------------------------- two-tab workspace transitions & live ArmamentWell deltas (issue 4383)
func _check_two_page_workspace() -> void:
	await _resize(Vector2i(1920, 1080), 1.0)
	var yard := _yard()
	var before := _snapshot()
	var kept_uid := str(yard.selected["uid"])
	# Tab count badge on Hull Broker reflects stock + captured + cores (1 + 1 + 1 = 3).
	check(str(yard._tab_buttons["broker"].text).contains("(3)"), "Hull Broker tab carries count badge (got %s)" % yard._tab_buttons["broker"].text)
	check(yard._stage.visible and yard._action_well.visible and not yard._tab_drawer.visible and not yard._backdrop.visible,
		"Dry Dock shows 3D bay and ActionWell, hides drawer and backdrop")
	await _view_3d(false)
	check(yard._row_by_weapon.size() == C.derive(yard.selected)["weapons"].size() and yard._row_by_weapon.values().all(func(r): return r is WeaponCard and r.is_visible_in_tree()),
		"with the 3D view closed the guns are the plan bay's pin cards")
	# Hover a drydock order then switch tabs: stale preview must clear, selected uid must stay.
	var mk_btn := _button("upgradeMk", kept_uid)
	check(mk_btn != null, "upgradeMk button exists on Dry Dock")
	if mk_btn != null:
		_hover(mk_btn)
		check(yard._row_by_weapon.values().any(func(r): return r.has_meta("row_line_preview")),
			"hovering Mark upgrade projects live ArmamentWell weapon damage delta")
		check(yard._row_by_weapon.values().all(func(r): return not r.has_meta("row_line_preview") or r.get_meta("row_line_preview", "") != r.get_meta("row_line", "")),
			"and only the pin cards whose line moves carry it")
	yard._set_tab("broker")
	await _frames()
	check(yard._preview_key.is_empty() and not yard._row_by_weapon.values().any(func(r): return r.has_meta("row_line_preview")),
		"switching tabs clears stale hover previews and restores ArmamentWell")
	check(str(yard.selected["uid"]) == kept_uid and yard.market_scroll.scroll_vertical == 0,
		"Broker preserves selected ship and opens at top of scroll")
	check(not yard._stage.visible and not yard._action_well.visible and yard._tab_drawer.visible and yard._backdrop.visible,
		"Broker closes 3D bay and ActionWell and opens the expanded drawer")
	var fleet := yard._fleet_scroll.get_global_rect()
	check(yard._fleet_scroll is Yard.YardFleetColumn and fleet.end.x <= yard._tab_drawer.global_position.x,
		"wide Broker keeps the fleet to the left of its drawer")
	yard._set_tab("drydock")
	await _frames()
	check(yard._offers.is_visible_in_tree() and yard._ship_name_lbl.text == yard.selected.name.to_upper()
		and yard._plan_on and yard.selected.uid == kept_uid, "Dry Dock shows the picked ship and its offers")
	_pick(dread_uid)
	await _frames()
	check(yard._ship_name_lbl.text == C._ship(dread_uid).name.to_upper() and yard._plan_on
		and yard._offers.hexes[0].get_meta("yard_preview_args", ["", "", ""])[2] == dread_uid, "the picked ship fills the bay and owns the offers")
	check(yard._stage.visible and yard._action_well.visible and not yard._tab_drawer.visible
		and fleet.is_equal_approx(yard._fleet_scroll.get_global_rect()) and fleet.end.x <= yard._stage.global_position.x,
		"returning to Dry Dock restores the bay and ActionWell beside the same column")
	_pick(flag_uid)
	await _frames()
	await _resize(Vector2i(1600, 1080), 1.0)
	yard = _yard()
	yard._set_tab("broker")
	await _frames()
	var broker_dock := yard._fleet_dock.get_global_rect()
	check(yard._bottom_dock_host.visible and broker_dock.position.y >= yard._tab_drawer.get_global_rect().end.y - 1.0
		and broker_dock.position.y >= yard._inspector_panel.get_global_rect().end.y - 1.0,
		"Broker bottom FleetDock sits cleanly below the 2-column workspace")
	yard._set_tab("drydock")
	await _frames()
	check(not yard._bottom_dock_host.visible and yard._stage.get_global_rect().encloses(yard._fleet_dock.get_global_rect()),
		"the strip returns to the bay")
	await _resize(Vector2i(1920, 1080), 1.0)
	check(_snapshot() == before, "two-tab workspace transitions leave run, save, RNG and UID alone")


# ---------------------------------------------------------------- RULEBOOK 9.9: every hover on both ships
func _check_read_only_sweep() -> void:
	for uid in [flag_uid, dread_uid]:
		_pick(uid)
		await _frames()
		var yard := _yard()
		var before := _snapshot()
		var n := 0
		for b: Button in yard.find_children("*", "Button", true, false):
			if not b.has_meta("yard_preview"):
				continue
			_hover(b)
			b.focus_entered.emit()
			b.focus_exited.emit()
			_unhover(b)
			n += 1
		for i in yard._row_by_weapon:
			yard._row_by_weapon[i].mouse_entered.emit()
			yard._row_by_weapon[i].mouse_exited.emit()
			yard.diagram.weapon_hovered.emit(i)
		yard.diagram.weapon_hovered.emit(-1)
		yard.toggle_compare()
		yard.toggle_compare()
		check(n >= 4, "the sweep reached the yard's orders on " + uid)
		check(_snapshot() == before, "hovering every repair, upgrade, refit, buy, rebuild and slot on %s changes nothing" % uid)
	_pick(flag_uid)
	await _frames()


# ---------------------------------------------------------------- the warning shape: over the CP limit, short of funds
func _check_warnings() -> void:
	var cap_was: float = C.RUN["cpCap"]
	C.RUN["cpCap"] = C.fleetCP() - (C.commandCap() - float(C.RUN["cpCap"]))
	C.shipyardScreen(stop)
	await _resize(Vector2i(1920, 1080), 1.0)
	var yard := _yard()
	var buy := _button("buyHull", "warden")
	_hover(buy)
	var over := C.fleetCP() + float(C.HULLS["warden"]["cp"]) - C.commandCap()
	check(yard._strip_warn.visible and yard._strip_warn.text == "Over the CP limit by " + C.numstr(over)
		and yard._strip_warn.has_meta("yard_warn") and not yard._funds_row.visible, "one crisp line with the warn shape when the hull would pass the CP limit")
	check(not yard._cp_view.get_meta("readout", {})["mark"].visible and yard._tiles["COMMAND"]["value"].text == "%s / %s" % [C.numstr(C.fleetCP()
		+ float(C.HULLS["warden"]["cp"])), C.numstr(C.commandCap())] and not yard._cp_view.get_meta("readout", {})["mark"].get_meta("delta_better", true),
		"past the limit the COMMAND chip says the total and the change, once")
	_unhover(buy)
	C.RUN["cpCap"] = cap_was
	C.RUN["credits"] = 0
	C.shipyardScreen(stop)
	await _resize(Vector2i(1920, 1080), 1.0)
	yard = _yard()
	buy = _button("buyHull", "warden")
	_hover(buy)
	var price := float(PreviewOp.plan(C, "buyHull", "warden", -1)["price"])
	check(yard._strip_warn.visible and yard._strip_warn.text == "Short %s cr" % C.numstr(price) and not yard._funds_row.visible,
		"one crisp line, in the funds' room, when the hull cannot be afforded")
	check(yard._funds["now"].text == C.numstr(-price), "the funds line shows the shortfall")
	var reason: Label = buy.get_parent().get_child(buy.get_index() - 1) if buy.get_index() > 0 else null
	check(reason != null and reason.text == "Not enough credits." and reason.has_meta("yard_warn"), "the disabled reason keeps its words and gains the warn shape")
	var blood := GS.BLOOD
	var tinted := _labels(yard).filter(func(l): return l.visible and l.get_theme_color("font_color").is_equal_approx(blood))
	check(tinted.is_empty(), "no Shipyard words use the retired BLOOD delta tint")
	check(not buy.get_theme_color("font_disabled_color").is_equal_approx(blood), "a disabled order is not painted BLOOD")
	_unhover(buy)
	C.RUN["credits"] = 650
	C.shipyardScreen(stop)
	await _resize(Vector2i(1920, 1080), 1.0)


# ---------------------------------------------------------------- 17 px, 4.5:1 and no overlaps at 90 to 130 percent
func _check_scales() -> void:
	for at: Array in SCALES.map(func(s): return [s, true]) + [[1.0, false], [1.3, false]]:   # the bench at every scale, then the plan bay
		var scale: float = at[0]
		await _resize(Vector2i(1920, 1080), scale)
		await _view_3d(at[1])
		var yard := _yard()
		var tag := "%d%%%s" % [int(round(scale * 100.0)), "" if at[1] else " with the plan bay"]
		var buy := _button("buyHull", "warden")
		var body: Control = yard._strip.get_parent()
		var rest_min := body.get_combined_minimum_size()
		_hover(buy)
		await _frames()
		check(body.get_combined_minimum_size() == rest_min, tag + ": inspecting an order never changes the inspector's size (no jump, no new scroll bar)")
		var floor_px := ui.px(17)
		var panel: Control = yard._inspector_panel
		var bounds: Rect2 = panel.get_global_rect().grow(1.0)
		var watched: Array = []
		watched.append_array(yard.find_child("CompareTracks", true, false).find_children("*", "Label", true, false))
		watched.append_array(yard._strip.find_children("*", "Label", true, false))
		watched.append_array(yard._tiles.values().map(func(t): return t["value"]))
		watched.append(yard._delta_stats)
		watched = watched.filter(func(l): return l.is_visible_in_tree() and not l.text.is_empty())
		check(watched.size() >= 10, tag + ": the tracks, the strip, the stat chips and the preview tags have words to check")
		var small := watched.filter(func(l): return l.get_theme_font_size("font_size") < floor_px)
		check(small.is_empty(), tag + ": nothing below 17 px: " + str(small.map(func(l): return l.text)))
		var dim := watched.filter(_low_contrast)
		check(dim.is_empty(), tag + ": 4.5:1 over the bench's brightest stop and the darkest ground: " + str(dim.map(func(l): return l.text)))
		var marks: Array = yard._inspector.find_children("*", "Control", true, false).filter(func(c): return c is Yard.DeltaMark and c.is_visible_in_tree())
		check(not marks.is_empty() and marks.all(func(m): return m.size.x >= float(T3.px(T3.MARK_SIZE, yard.k)) - 0.5),
			tag + ": the delta shapes keep the 17 px mark floor")
		# Across: always inside the inspector. Down: inside, or the inspector shows its scroll bar (issue 3763's rule).
		var scrolls: bool = yard.inspector_scroll.get_v_scroll_bar().visible
		var outside := watched.filter(func(l): return not _inside(l.get_global_rect(), bounds, scrolls))
		check(outside.is_empty(), tag + ": every track, strip, chip and tag word sits inside the inspector: " + str(outside.map(func(l): return l.text)))
		# Overlaps: inside each track head, across the tracks, track column against the arc schematic, and across the strip.
		var heads: Array = []
		for key in yard._tracks:
			var t: Dictionary = yard._tracks[key]
			var parts := [t["mark"], t["now"]].filter(func(c): return c.visible).map(func(c): return c.get_global_rect())
			parts.append(t["col"].get_child(0).get_child(0).get_global_rect())
			check(_overlaps(parts) == 0, tag + ": the %s track's caption, old, shape and new do not overlap" % key)
			heads.append(t["col"].get_global_rect())
		heads.append(yard.find_child("ConsequenceSlot", true, false).get_global_rect())
		check(_overlaps(heads) == 0, tag + ": the four tracks and the funds slot do not overlap")
		var side: Control = yard.find_child("CompareTracks", true, false)
		check(_overlaps([side.get_global_rect(), yard.diagram.get_global_rect()]) == 0, tag + ": the tracks keep clear of the arc schematic")
		var strip_parts: Array = yard._strip.find_child("StripRow", true, false).get_children().filter(func(c): return c.visible).map(func(c): return c.get_global_rect())
		check(_overlaps(strip_parts) == 0, tag + ": the CP, refit and funds groups do not overlap")
		var strip_bits: Array = []
		for grp in yard._strip.find_child("StripRow", true, false).get_children():
			if not grp.visible: continue
			strip_bits = grp.get_children().filter(func(c): return c.visible).map(func(c): return c.get_global_rect())
			check(_overlaps(strip_bits) == 0, tag + ": inside " + str(grp.name) + " nothing overlaps")
		for t in yard._tiles.values():
			var bits: Array = [t["value"], t["mark"]].filter(func(c): return c.is_visible_in_tree()).map(func(c): return c.get_global_rect())
			check(_overlaps(bits) == 0, tag + ": a stat chip's figure and delta shape do not overlap")
		_unhover(buy)
		await _frames()
		var weapon: Control = yard._row_by_weapon[0]
		weapon.grab_focus()
		await _frames()
		check(weapon.has_focus() and yard._hover_row == weapon and yard._hover_card.visible and yard._hover_weapon_idx == 0,
			tag + ": keyboard focus opens the weapon forecast and lights its arc")
		var tile: Control = yard._inspector.find_children("*", "Control", true, false).filter(func(n): return n.has_meta("yard_stat_tile"))[0]
		tile.grab_focus()
		await _frames()
		check(tile.has_focus() and yard._hover_row == tile and yard._hover_card.visible and yard._hover_weapon_idx == -1,
			tag + ": the same card follows focus to a stat tile")
		tile.release_focus()
		check(not yard._hover_card.visible, tag + ": leaving the inspector closes its card")
	await _resize(Vector2i(1920, 1080), 1.0)


# ---------------------------------------------------------------- the fitted slot strip (after a real fit)
func _check_equipped() -> void:
	_pick(dread_uid)
	await _frames()
	_yard()._set_tab("drydock")
	_yard()._offers.show_hold(0)
	var fit := _button("equip", "0:" + dread_uid)
	check(fit != null and not fit.disabled, "the fit is still there to commit")
	if fit == null: return
	var plan := PreviewOp.plan(C, "refit", dread_uid, 0)
	fit.pressed.emit()
	var dread: Dictionary = C._ship(dread_uid)
	check(dread["mods"] == plan["ship"]["mods"] and dread["mods"] == ["chaser"], "the committed fit is the previewed one")
	await _resize(Vector2i(1920, 1080), 1.0)
	_pick(dread_uid)
	await _frames()
	var yard := _yard()
	var seat := yard._slot_view.get_parent() as Control
	check(seat.is_visible_in_tree() and seat.tooltip_text.to_lower().contains(C.modName("chaser").to_lower())
		and seat.tooltip_text.contains(C.MODULES.chaser.d), "the fitted refit's name and rule stay on its slot")
	var holds := yard._offers.hexes.filter(func(b): return b.get_meta("offer_hex", {}).get("held", false))
	check(holds.size() == C.RUN.inventory.size() and not seat.is_ancestor_of(yard._offers), "held candidates stay apart from fitted slots")
	check(yard._slot_view.get_meta("readout")["now"].text == "1 / %d" % int(C.HULLS["ascendant"]["slots"]), "the refit-slot cells count the fitted refit")


func _check_sale_preview() -> void:
	C.newRun("vex", "sunward"); C.RUN["cpCap"] = 10; C.RUN["aspect"] = "bulwark"; C.modal_d = null
	var f0: Dictionary = C.newShip("penitent"); var f1: Dictionary = C.newShip("warden"); var f2: Dictionary = C.newShip("warden"); var f3: Dictionary = C.newShip("warden")
	f1["name"] = "First Watch"; f2["name"] = "Bright Censure"; f2["mods"] = ["prow"]; f3["name"] = "Last Watch"
	C.RUN["fleet"] = [f0, f1, f2, f3]; C.RUN["flagUid"] = f0["uid"]; C.shipyardScreen(stop); await _resize(Vector2i(1920, 1080), 1.0)
	var yard := _yard(); var before := _snapshot(); var sell := _button("sellShip", str(f0["uid"]))
	var row: Control = yard.find_child("StripRow", true, false) as Control; var ro: Dictionary = yard._cp_view.get_meta("readout", {})
	var rest_h: float = row.size.y; var sell_r: Rect2 = sell.get_global_rect()
	var sa: Label = yard.find_child("SaleCpAfter", true, false) as Label; var sc: Label = yard.find_child("SaleCpCap", true, false) as Label
	var sf: Control = yard.find_child("SaleFlagship", true, false) as Control; var fn: Label = yard.find_child("SaleFlagName", true, false) as Label
	check(ro["now"].visible and ro["now"].text == "6 / 10" and not sa.is_visible_in_tree() and not sf.is_visible_in_tree(), "sale preview starts at rest 6 / 10")
	sell.mouse_entered.emit(); await _frames()
	var cp_txt := " ".join((yard.find_child("Strip_CP", true, false) as Control).find_children("*", "Label", true, false).filter(func(l): return l.is_visible_in_tree()).map(func(l): return l.text))
	check(is_equal_approx(float(yard._cp_view.get_meta("after", -1.0)), 3.0) and sa.is_visible_in_tree() and sa.text == "3" and sa.get_theme_color("font_color").is_equal_approx(GS.VERD) and sc.text == "/10" and not ro["now"].visible and not ro["mark"].visible, "sale hover shows green 3/10 readout")
	check(not cp_txt.contains("->") and not cp_txt.contains("free") and not cp_txt.contains("-"), "sale CP readout omits arrows and extra tags: " + cp_txt)
	check(sf.is_visible_in_tree() and fn.text == "Bright Censure" and not fn.clip_text and fn.get_line_count() == 1 and fn.get_theme_font_size("font_size") >= ui.px(17), "CP tie breaks by derived maxHp before transfer")
	check(sell.tooltip_text.contains("Bright Censure") and sell.tooltip_text.contains("Bulwark Frame"), "sale tooltip names successor and active Aspect")
	check(absf(row.size.y - rest_h) <= 1.0 and sell.get_global_rect().position.distance_to(sell_r.position) <= 1.0 and sell.get_global_rect().size.distance_to(sell_r.size) <= 1.0, "sale preview keeps single-line StripRow height and hold button rect")
	check(_overlaps(row.get_children().filter(func(c): return c.visible).map(func(c): return c.get_global_rect())) == 0 and _overlaps(sf.get_children().filter(func(c): return c.visible).map(func(c): return c.get_global_rect())) == 0, "sale strip has zero overlaps")
	sell.focus_entered.emit(); sell.mouse_exited.emit()
	check(is_equal_approx(float(yard._cp_view.get_meta("after", -1.0)), 3.0) and sf.is_visible_in_tree(), "pointer leave keeps preview while button holds focus")
	sell.focus_exited.emit()
	check(not yard._cp_view.has_meta("after") and ro["now"].visible and ro["now"].text == "6 / 10" and not sf.is_visible_in_tree() and (yard._slot_view.get_parent() as Control).visible, "blur restores rest strip")
	sell.focus_entered.emit(); sell.mouse_entered.emit(); sell.focus_exited.emit()
	check(is_equal_approx(float(yard._cp_view.get_meta("after", -1.0)), 3.0), "blur keeps preview while pointer hovers")
	var esc := InputEventKey.new(); esc.keycode = KEY_ESCAPE; esc.pressed = true; yard._unhandled_key_input(esc)
	check(not yard._cp_view.has_meta("after") and ro["now"].visible, "Esc clears active sale preview")
	sell.mouse_entered.emit(); C.show_modal("sell", {}, []); check(not yard._cp_view.has_meta("after") and not sf.is_visible_in_tree(), "modal open clears sale preview"); C.modal_d = null
	check(_snapshot() == before, "flagship sale preview is strictly read-only")
	_pick(str(f1["uid"])); await _frames(); yard = _yard(); before = _snapshot()
	var non_sell := _button("sellShip", str(f1["uid"])); non_sell.mouse_entered.emit()
	check(is_equal_approx(float(yard._cp_view.get_meta("after", -1.0)), 5.0) and (yard.find_child("SaleCpAfter", true, false) as Label).text == "5" and not (yard.find_child("SaleFlagship", true, false) as Control).is_visible_in_tree(), "non-flagship sale previews CP without SaleFlagship")
	non_sell.mouse_exited.emit(); check(_snapshot() == before, "non-flagship sale preview is read-only")
	f2["mods"] = []; check(str(yard._sale_successor(f0).get("uid", "")) == str(f1["uid"]), "equal CP and maxHp tie breaks by stable fleet order")
	f2["mods"] = ["prow"]; f2["name"] = "Sunward Martyr of the Ninth Pyre Watch"
	_pick(str(f0["uid"])); await _frames(); await _resize(Vector2i(1280, 1024), 1.0); yard = _yard(); sell = _button("sellShip", str(f0["uid"]))
	sell.mouse_entered.emit(); await _frames()
	check(not (yard.find_child("SaleFlagship", true, false) as Control).is_visible_in_tree() and sell.tooltip_text.contains(str(f2["name"])) and sell.tooltip_text.contains("Bulwark Frame"), "tight width hides SaleFlagship while keeping full tooltip")
	sell.mouse_exited.emit(); await _resize(Vector2i(1920, 1080), 0.8); yard = _yard(); sell = _button("sellShip", str(f0["uid"]))
	sell.mouse_entered.emit(); await _frames()
	check((yard.find_child("SaleFlagship", true, false) as Control).is_visible_in_tree() and (yard.find_child("SaleFlagName", true, false) as Label).text == str(f2["name"]), "wider width restores full SaleFlagship cleanly")
	sell.mouse_exited.emit(); C.RUN["cpCap"] = 24; C.shipyardScreen(stop); await _resize(Vector2i(1920, 1080), 1.0); yard = _yard(); sell = _button("sellShip", str(f0["uid"])); sell.focus_entered.emit()
	check((yard._cp_view.find_child("T3LevelGauge", true, false) as Control).get_child_count() == 1 and is_equal_approx(float(yard._cp_view.get_meta("after", -1.0)), 3.0) and (yard.find_child("SaleCpCap", true, false) as Label).text == "/24", "cap > 12 continuous gauge previews freed CP")
	sell.focus_exited.emit(); C.META["admirals"]["matriarch"] = true; C.newRun("matriarch", "chorus"); C.modal_d = null; C.shipyardScreen(stop); await _resize(Vector2i(1920, 1080), 1.0)
	yard = _yard(); before = _snapshot(); var ch_flag: Dictionary = C.flagshipOf(); var ch_sell := _button("sellShip", str(ch_flag["uid"]))
	ch_sell.mouse_entered.emit(); var ch_after: float = C.fleetCP() - float(C.HULLS[ch_flag["tpl"]]["cp"])
	check(ch_sell.text.to_lower().contains("reabsorb") and is_equal_approx(float(yard._cp_view.get_meta("after", -1.0)), ch_after) and (yard.find_child("SaleCpAfter", true, false) as Label).get_theme_color("font_color").is_equal_approx(GS.VERD), "Chorus Reabsorb previews green CP")
	ch_sell.mouse_exited.emit(); check(_snapshot() == before, "Chorus Reabsorb preview is read-only")
	C.RUN["fleet"] = [ch_flag]; C.shipyardScreen(stop); await _resize(Vector2i(1920, 1080), 1.0); yard = _yard(); ch_sell = _button("sellShip", str(ch_flag["uid"]))
	ch_sell.mouse_entered.emit(); ch_sell.focus_entered.emit()
	check(ch_sell.disabled and not yard._cp_view.has_meta("after") and not (yard.find_child("SaleCpReadout", true, false) as Control).is_visible_in_tree(), "disabled last ship shows no sale preview")


# ---------------------------------------------------------------- independent arc arithmetic (rules.gd only)
func _expected_delta(before: Dictionary, after: Dictionary) -> Dictionary:
	var m := 2
	for d in [before, after]:
		for w: Dictionary in d["weapons"]:
			m = maxi(m, maxi(1, int(round(float(w["r"])))))
	# Same guns before and after (a refit, a Mark): each gun against itself. Another hull: the union of every gun.
	var bw: Array = before["weapons"]
	var aw: Array = after["weapons"]
	var paired := bw.size() == aw.size()
	for i in bw.size() if paired else 0:
		paired = paired and str(bw[i].get("id", "")) == str(aw[i].get("id", "")) and str(bw[i]["arc"]) == str(aw[i]["arc"])
	var pairs := []
	if paired:
		for i in bw.size():
			pairs.append([_coverage(before, [bw[i]], m), _coverage(after, [aw[i]], m)])
	else:
		pairs.append([_coverage(before, bw, m), _coverage(after, aw, m)])
	var sets := {"gained": {}, "lost": {}, "reduced": {}}
	for pair: Array in pairs:
		for ring in range(1, m + 1):
			for deg in range(-180, 180):
				var key := ring * 1000 + deg + 180
				var a: int = pair[0].get(key, 0)
				var b: int = pair[1].get(key, 0)
				if b > 0 and a == 0: sets["gained"][key] = true
				elif a > 0 and b == 0: sets["lost"][key] = true
				if b == 1: sets["reduced"][key] = true
	return {"gained": PackedInt32Array(sets["gained"].keys()), "lost": PackedInt32Array(sets["lost"].keys()),
		"reduced": PackedInt32Array(sets["reduced"].keys()), "paired": paired}


func _coverage(d: Dictionary, guns: Array, m: int) -> Dictionary:
	var fx = d.get("fx")
	var swivel: bool = fx is Dictionary and C.jt(fx.get("chaser"))
	var cov := {}
	for w: Dictionary in guns:
		var arc := str(w["arc"])
		var reach := mini(m, maxi(1, int(round(float(w["r"])))))
		for deg in range(-180, 180):
			var v := 0
			if arc == "T" or rules._in_arc_angle(float(deg), arc): v = 2
			elif swivel and str(w.get("k", "")) != "turret" and arc != "T" and rules._wide_fixed_arc(float(deg), arc): v = 1
			if v == 0: continue
			for ring in range(1, reach + 1):
				var key := ring * 1000 + deg + 180
				cov[key] = maxi(int(cov.get(key, 0)), v)
	return cov


# A whole degree well inside a gun's full arc (5 degrees clear of either edge where the arc allows), off the bow.
static func _inner_degree(mask: PackedByteArray) -> int:
	var first := -1
	for i in 360:
		if mask[i] != 2: continue
		if first < 0: first = i
		if mask[(i + 355) % 360] == 2 and mask[(i + 5) % 360] == 2 and i != 0: return i - 180
	return first - 180


func _same(a, b) -> bool:
	var x := Array(a)
	var y := Array(b)
	x.sort()
	y.sort()
	return x == y


# ---------------------------------------------------------------- helpers
static func _lum(c: Color) -> float:
	var f := func(v: float) -> float: return v / 12.92 if v <= 0.03928 else pow((v + 0.055) / 1.055, 2.4)
	return 0.2126 * f.call(c.r) + 0.7152 * f.call(c.g) + 0.0722 * f.call(c.b)


static func _contrast(a: Color, b: Color) -> float:
	var la := _lum(a)
	var lb := _lum(b)
	return (maxf(la, lb) + 0.05) / (minf(la, lb) + 0.05)


static func _inside(r: Rect2, bounds: Rect2, scrolls: bool) -> bool:
	if r.position.x < bounds.position.x or r.end.x > bounds.end.x:
		return false
	return scrolls or (r.position.y >= bounds.position.y and r.end.y <= bounds.end.y)


static func _low_contrast(l: Label) -> bool:
	var ink := l.get_theme_color("font_color")
	return _contrast(ink, BENCH_BRIGHT) < 4.5 or _contrast(ink, UiF2.TROUGH_BG) < 4.5


static func _overlaps(rects: Array) -> int:
	var n := 0
	for i in rects.size():
		for j in range(i + 1, rects.size()):
			if (rects[i] as Rect2).grow(-1.0).intersects((rects[j] as Rect2).grow(-1.0)):
				n += 1
	return n


func _pick(uid: String) -> void:
	var matches: Array = _yard().find_children("*", "Button", true, false).filter(func(b): return b.get_meta("yard_ship", "") == uid)
	check(matches.size() == 1, "one fleet row for " + uid)
	if not matches.is_empty(): matches[0].pressed.emit()


# A hull offer's whole row reads on the bench (issue 4269); any other order reads from its own item.
func _item(button: Button) -> Control: return button.get_meta("offer_card") if button.has_meta("offer_card") else button.get_parent()
func _hover(button: Button) -> void: _item(button).mouse_entered.emit()
func _unhover(button: Button) -> void: _item(button).mouse_exited.emit()
func _labels(n: Node) -> Array: return n.find_children("*", "Label", true, false)
# Issue 4030: the full change list is the preview tags' hover (the chips and tracks show the moved figures).
func _preview_rows(yard: Yard) -> Array: return yard._delta_stats.get_meta("preview_rows", [])
func _meter_keys(yard: Yard) -> Array: return yard._meters.keys()
func _snapshot() -> String: return C.save_text() + "|" + str(C.rng.rng_s) + "|" + str(C.UID)


func _yard() -> Yard:
	for child in ui.page_box.get_children():
		if child is Yard and not child.is_queued_for_deletion(): return child
	return null


func _view_3d(on: bool) -> void:
	if _yard()._plan_on == on: _yard()._bay3d.pressed.emit()
	check(_yard()._plan_on != on, "the 3D view button turns the gantry %s" % ("on" if on else "off"))
	await _frames()


func _button(action: String, arg: String) -> Button:
	for b in _yard().find_children("*", "Button", true, false):
		if b.get_meta("press_act", "") == action and b.get_meta("press_arg", "") == arg: return b
	return null


func _resize(res: Vector2i, scale: float) -> void:
	root.size = res
	UiScale.set_player(scale)
	ui._rescale()
	ui.render()
	await _frames()


func _frames() -> void:
	for i in 5: await process_frame


func check(ok: bool, message: String) -> void:
	if not ok:
		fails += 1
		printerr("FAIL: " + message)
