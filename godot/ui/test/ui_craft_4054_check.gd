# Issue 4054 (Wave 2 UI craft polish, blind arm A): the pure, read-only pieces of the polish pass, checked through the
# real code without a campaign save or a battle:
#   godot --headless --path godot --script res://ui/test/ui_craft_4054_check.gd
#   A4  the wreck ledger's CP gauge has one cell per command point while the cap is whole and small;
#   A8  off-screen markers never sit on the pinned target card and keep their spacing;
#   B1  arc words carry the degree sign and a true minus; penalties use the true minus; spaced "a / b" readouts;
#   B4  the battle menu's 50% scrim and quiet dividers (never focused), the ship ability's H key (never F), the
#       Brace glyph is a shield, not the collapse chevron;
#   B5  the quiet link cue (underline, and a chevron that a second call may add); the parked fleet's rim light;
#   B6  the refit's one-line summary on the wreck ledger;
#   B7  the desk's table words (no "before rounding", no orphaned last word).
# The flows that need a live battle or campaign (layered Esc, the target card, the shipyard, the debrief) are in their
# own checks (h5_h6b_hud_check, shipyard_wave2_check, debrief_wreck_wave2_check, desk_wave2_check).
extends SceneTree
@warning_ignore_start("untyped_declaration", "unsafe_method_access", "unsafe_call_argument", "inference_on_variant", "unsafe_property_access")
const Wreck = preload("res://ui/campaign/wreck_ledger.gd")
const CampaignUI = preload("res://ui/campaign/campaign_ui.gd")
const SYTheme = preload("res://ui/theme/shipyard_theme.gd")
const GS = preload("res://ui/theme/glass_shell.gd")
const HUD = preload("res://ui/battle/hud.gd")
const Ledger = preload("res://ui/battle/ledger.gd")
const Map3D = preload("res://ui/campaign/map3d.gd")
const Manifest = preload("res://ui/campaign/fleet_manifest.gd")

var fails := 0


func _initialize() -> void:
	run.call_deferred()


func check(ok: bool, message: String) -> void:
	print(("PASS  " if ok else "FAIL  ") + message)
	if not ok: fails += 1


func frames(n := 3) -> void:
	for i in n: await process_frame


func run() -> void:
	root.size = Vector2i(1920, 1080)
	_wreck_words()
	_grammar()
	_desk_words()
	_order_keys()
	await _link_cue()
	await _battle_menu()
	print("UI_CRAFT_4054 fails=%d" % fails)
	quit(1 if fails else 0)


func _wreck_words() -> void:
	check(Wreck.cp_cells(7.0) == 7 and Wreck.cp_cells(12.0) == 12 and Wreck.cp_cells(1.0) == 1,
		"A4: a whole cap of 12 or less draws one CP cell per point (7 -> 7, 12 -> 12, 1 -> 1)")
	check(Wreck.cp_cells(13.0) == Wreck.CP_CELLS and Wreck.cp_cells(7.5) == Wreck.CP_CELLS,
		"A4: a large or fractional cap keeps the fixed cell count")
	var gist := Wreck.gist_of("Squadrons deal +25% damage, and launch ships hold +1 wing. Squadron hull +25%.")
	check(gist == "Squadrons deal +25% damage", "B6: the refit summary is its first clause (%s)" % gist)
	var long := Wreck.gist_of("Every weapon aboard reaches one hex further against targets that are already braced for impact")
	check(long.length() <= Wreck.REFIT_GIST_MAX and not long.ends_with(" ") and long != "",
		"B6: a long first clause is cut on a word, at most %d letters (%s)" % [Wreck.REFIT_GIST_MAX, long])


func _grammar() -> void:
	var fore := SYTheme.arc_words({"all_round": false, "start_deg": -60.0, "end_deg": 60.0})
	check(fore == "−60 to +60° off bow", "B1: arc words use the degree sign and a true minus (%s)" % fore)
	check(SYTheme.arc_words({"all_round": true}) == "all round, 360°", "B1: the all-round arc reads 360 with the degree sign")
	check(SYTheme._minus(-25.0) == "−25" and SYTheme._minus(4.5) == "4.5", "B1: a penalty uses U+2212, never a hyphen")
	check(not fore.contains("deg") and not fore.contains("-"), "B1: no 'deg' and no ASCII hyphen in the arc words")
	check(Manifest.SHEET_GUTTER == 12.0, "A10: the specification sheet keeps a 12 px gutter for its scroll bar")
	check(Map3D.GHOST_DIAMOND_R >= 9.0, "B5: the hollow Hunter diamond is about 1.5x its old 6 px radius (%s)" % Map3D.GHOST_DIAMOND_R)
	check(Map3D.TOKEN_RIM_ENERGY > 0.0, "B5: the parked fleet keeps a rim and fill light")


func _desk_words() -> void:
	var rule := CampaignUI.desk_words("Side guns hit harder. Carrier base prices have a 10% premium before rounding.")
	check(not rule.contains("before rounding") and rule.ends_with("10% premium."),
		"B7: the desk drops 'before rounding' and holds the last word to the one before (%s)" % rule)
	var tamsa := CampaignUI.desk_words("Squadrons deal +25% damage and launch ships hold +1 wing. Squadron hull +25%.")
	check(tamsa.ends_with("hull +25%."), "B7: Tamsa's '+25%.' never wraps onto a line of its own")


func _order_keys() -> void:
	check(Ledger.ORDER_KEYS.get("ability") == "H" and not Ledger.ORDER_KEYS.values().has("F"),
		"B4: the ship ability's keycap is H; no order takes F (the camera focus key)")
	var brace := FileAccess.get_file_as_string("res://ui/battle/icons/h5/brace.svg")
	var collapse := FileAccess.get_file_as_string("res://ui/battle/icons/h5/deck_collapse.svg")
	check(brace != "" and brace != collapse and brace.contains("Z") and not brace.contains("L16 17 L26 8"),
		"B4: the Brace glyph is a closed shield, not the deck's double chevron")


func _link_cue() -> void:
	var b := Button.new()
	b.text = "Route details"
	GS.plain_button(b, 1.0)
	root.add_child(b)
	var hooks := b.draw.get_connections().size()
	GS.link_cue(b, 1.0)
	check(b.has_meta("link_cue") and b.get_meta("link_cue") == false and b.draw.get_connections().size() == hooks + 1,
		"B5: a quiet link gets the underline cue once")
	GS.link_cue(b, 1.0, true)
	check(b.get_meta("link_cue") == true and b.draw.get_connections().size() == hooks + 1,
		"B5: a second call adds the chevron without a second draw hook")
	await frames()
	b.queue_free()


func _battle_menu() -> void:
	var h = HUD.new()
	root.add_child(h)
	await frames()
	check(h.keys_text(false).contains("[b]H[/b] ship ability"), "B4: the Controls page lists H for the ship ability")
	h.show_menu("Menu", [["Resume", "menu_close"], ["", "---"], ["Sound: on", "opt", "sound"], ["", "---"], ["Quit the game", "quit"]])
	await frames()
	var scrim: ColorRect = h.menu_block.find_child("menu_scrim", true, false) if h.menu_block != null else null
	check(scrim != null and is_equal_approx(scrim.color.a, HUD.MENU_SCRIM_A) and is_equal_approx(HUD.MENU_SCRIM_A, 0.5)
		and scrim.mouse_filter == Control.MOUSE_FILTER_IGNORE, "B4: the menu lays a 50% scrim over the battle")
	var dividers: Array = h.menu.find_children("*", "Control", true, false).filter(func(n): return n.has_meta("menu_divider")) if h.menu != null else []
	check(dividers.size() == 2 and dividers.all(func(d): return d.focus_mode == Control.FOCUS_NONE and not (d is Button)),
		"B4: each '---' row is a quiet divider that never takes focus (%d)" % dividers.size())
	var fo := root.gui_get_focus_owner()
	check(fo is Button and (fo as Button).text == "Resume", "B4: the keyboard lands on Resume, not on a divider")
	h.hide_menu()
	h.queue_free()
	await frames()
	# A8: the off-screen markers keep clear of the pinned card and of each other
	var h2 = HUD.new()
	root.add_child(h2)
	await frames()
	var view := Rect2(0, 0, 1920, 1080)
	var card := Rect2(1500, 300, 400, 500)
	var guides: Array[Dictionary] = []
	for y in [520.0, 540.0, 560.0, 900.0]:
		guides.append({"at": Vector2(1890, y), "dir": Vector2.RIGHT, "count": 2})
	var spots: Array[Vector2] = h2.edge_guide_layout(guides, card, view)
	var r := float(h2.s(HUD.EDGE_R))
	var clear := true
	var apart := true
	for i in spots.size():
		if not spots[i].is_finite(): continue
		if card.grow(float(h2.s(6))).intersects(Rect2(spots[i] - Vector2(r, r), Vector2(r, r) * 2.0)): clear = false
		for j in i:
			if spots[j].is_finite() and spots[j].distance_to(spots[i]) < float(h2.s(HUD.EDGE_GAP)) - 0.5: apart = false
	check(spots.size() == guides.size() and clear, "A8: no off-screen marker sits on the pinned target card")
	check(apart, "A8: the off-screen markers keep their spacing")
	h2.queue_free()
	await frames()
