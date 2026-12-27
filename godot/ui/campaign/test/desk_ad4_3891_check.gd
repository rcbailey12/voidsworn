# Issue 3891, the Admiral Desk on the Tier 3 kit, on the New Run page NRA-2 replaced AD-4 with (issue 4829), headless:
#   godot --headless --path godot --script res://ui/campaign/test/desk_ad4_3891_check.gd
# For every faction and every one of its admirals, at 1920x1080 Normal and at 130% UI scale:
#   - six faction tabs and four admiral tiles are kit command buttons; only the picked tab and the picked tile rest on
#     the active (ember rim) art;
#   - the right half is the kit's identity frame with the picked admiral's painted portrait at 1:1 and uncropped, its passive, its
#     Command in a recess, Mastery on the kit's level gauge (one recessed steel-rimmed cell per level, earned levels filled) with
#     the bench line on its hover, and the starting fleet in a recess over the hex floor with one real silhouette per ship;
#   - keyboard focus rests on the picked tab (a ring on another tab would read as a second pick), its ring hidden until a
#     key is pressed;
#   - the desk fits the window with no scroll, the right half and the fleet stay on screen, and the tabs clear the top margin;
#   - Back and Run options are kit command buttons; Launch is the one filled go button.
# Then the right half's enter: instant under Reduce Motion, a lock-in once per new pick otherwise, never replayed by a redraw.
extends SceneTree
@warning_ignore_start("untyped_declaration", "unsafe_method_access", "unsafe_call_argument", "inference_on_variant", "unsafe_property_access")
const Campaign = preload("res://campaign/campaign.gd")
const CampaignUI = preload("res://ui/campaign/campaign_ui.gd")
const T3 = preload("res://ui/theme/t3_kit.gd")
var C
var ui
var fails := 0

class DeskUI extends CampaignUI:
	func _map() -> Control: return Control.new()

class Prefs extends Node:
	var settings := {"reduce_motion": true}

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, message: String) -> void:
	print(("PASS  " if ok else "FAIL  ") + message)
	if not ok: fails += 1

func frames(n := 5) -> void:
	for i in n: await process_frame

func _picked_well(b: Button) -> bool:
	var box = b.get_theme_stylebox("normal")
	var lit: bool = box is StyleBoxTexture and box.texture == T3.art_texture("t3_cmd_active", ui.k)
	return b.has_meta("t3_picked") and bool(b.get_meta("t3_picked")) and lit

func _desk_state(tag: String) -> void:
	var page: Control = ui.page_box
	var tabs: Array = page.find_child("FactionTabs", true, false).get_children()
	var lit_tabs := tabs.filter(func(t): return _picked_well(t))
	check(tabs.size() == C.RUN_FACTIONS.size() and tabs.all(func(t): return t.has_meta("t3_boxes")) and lit_tabs.size() == 1
		and lit_tabs[0].get_meta("press_arg", "") == str(C.picked_faction), tag + " six kit tabs, only the picked faction lit")
	var fo := root.gui_get_focus_owner()
	check(fo != null and fo in lit_tabs, tag + " keyboard focus sits on the picked tab, so no second tab looks picked (%s)" % (str(fo.get_meta("press_arg", fo.name)) if fo != null else "none"))
	check(fo != null and not fo.has_focus(true), tag + " with no key pressed the focus ring stays hidden (the pick shows only its ember edge)")
	var tiles: Array = page.find_children("AdmiralPortrait", "Button", true, false)
	var lit := tiles.filter(func(t): return _picked_well(t))
	check(tiles.size() == 4 and ui._desk_cards.size() == 4 and lit.size() == 1 and lit[0].get_meta("press_arg", "") == str(C.picked_admiral),
		tag + " four admiral tiles, only the picked one lit (%d tiles, %d lit)" % [tiles.size(), lit.size()])
	check(page.find_child("AdmiralDossier", true, false) == null, tag + " the old dossier is gone")
	var right: PanelContainer = page.find_child("DeskHero", true, false)
	check(right != null and right.get_meta("t3_style", &"") == T3.IDENTITY, tag + " the right half is the kit's identity frame")
	if right == null: return
	var a: Dictionary = C.ADMIRALS[C.picked_admiral]
	var hero: TextureRect = right.find_child("SelectedAdmiral", true, false)
	var face: Texture2D = ui._face(C.picked_admiral)
	check(hero != null and hero.texture == face and hero.stretch_mode == TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		and is_equal_approx(hero.size.x, hero.size.y) and (face == null or absf(face.get_width() - face.get_height()) <= 1),
		tag + " the hero portrait is the painted file, 1:1 and uncropped")
	var texts := []
	for l in right.find_children("*", "Label", true, false): texts.append(l.text)
	# issue 4054 B7: the passive reads in the desk's words (desk_words: no shop aside, a closing "+25%." held to the word before)
	check(texts.has(ui._admiral_title(C.picked_admiral).to_upper()) and texts.has(ui.desk_words(str(a.d))), tag + " the name and the passive are on the right half")
	var cmd_well: PanelContainer = right.find_child("CommandWell", true, false)
	check(cmd_well != null and cmd_well.get_meta("t3_style", &"") == &"recess" and texts.has("Command") and texts.has(str(a.cmd.n).to_upper()) and texts.has(ui._cmd_text(a.cmd, C.picked_faction)),
		tag + " Command sits in its own recess under its heading")
	var mastery: Control = page.find_child("Mastery", true, false)
	var m: Dictionary = ui._mastery_state(C.picked_admiral)
	var to_go: Label = mastery.find_child("MasteryToGo", true, false) if mastery != null else null
	check(mastery != null and mastery.find_children("*", "Label", true, false)[0].text == str(m.label) and to_go.text != ""
		and mastery.tooltip_text.begins_with(ui._bench_line(C.picked_admiral)),
		tag + " Mastery shows its level and the next unlock, with the bench line on its hover")
	# run 2 (Neon FIX FIRST): Mastery is the kit's level gauge, one recessed steel-rimmed cell per level, not a flat bar
	var gauge: Control = mastery.find_child("T3LevelGauge", true, false) if mastery != null else null
	var gcells: Array = gauge.get_children() if gauge != null else []
	var slot_art := true
	for cl in gcells:
		var bx = cl.get_theme_stylebox("panel")
		slot_art = slot_art and bx is StyleBoxTexture and bx.texture == T3.art_texture("t3_gauge_slot", ui.k)
	check(gauge != null and gcells.size() == maxi(1, int(m.cells)) and slot_art and gcells.all(func(cl): return cl.size.x > 4.0 and cl.size.y >= ui.px(11)),
		tag + " Mastery is a level gauge: %d recessed cells on the kit's slot art (%d)" % [maxi(1, int(m.cells)), gcells.size()])
	var want := int(m.done) if int(m.done) < int(m.cells) else int(m.cells)
	var full := gcells.filter(func(cl): return float(cl.get_meta("t3_fill", 0.0)) >= 0.999).size()
	check(full == want, tag + " the earned levels fill whole cells (%d of %d)" % [full, want])
	# run 2: at 130% the top row clears the window edge (it sat at 18 px, under the capture caption)
	var top: float = page.find_child("FactionTabs", true, false).global_position.y
	check(top >= ui.px(30) - 1, tag + " the tabs sit below the top margin (y %d)" % int(top))
	var fleet: PanelContainer = right.find_child("StartingFleet", true, false)
	var ships: Array = fleet.find_children("Ship*", "TextureRect", true, false) if fleet != null else []
	var floor_: TextureRect = fleet.find_child("T3HexFloor", true, false) if fleet != null else null
	check(fleet != null and fleet.get_meta("t3_style", &"") == &"recess" and floor_ != null and floor_.texture != null
		and ships.size() == a["start"].size(), tag + " the starting fleet: one recess, a hex floor, %d silhouettes (%d)" % [a["start"].size(), ships.size()])
	var fr := fleet.get_global_rect() if fleet != null else Rect2()
	var inside := ships.all(func(s): return fr.grow(1).encloses(s.get_global_rect()))
	var vs: Vector2 = root.get_visible_rect().size
	check(inside and Rect2(Vector2.ZERO, vs).grow(1).encloses(right.get_global_rect()), tag + " silhouettes inside the well, the right half on screen")
	var sc: ScrollContainer = page.find_children("*", "ScrollContainer", true, false)[0]
	var over: float = sc.get_v_scroll_bar().max_value - sc.size.y
	check(over <= 1.0, tag + " the desk fits with no scroll (over by %d px)" % int(over))
	var ro: Button = page.find_child("RunOptionsButton", true, false)
	var back = page.find_children("*", "Button", true, false).filter(func(b): return b.get_meta("press_act", "") == "title")
	var go = page.find_children("*", "Button", true, false).filter(func(b): return b.has_meta("finish"))
	var art := func(b: Button, name: String) -> bool:
		var box = b.get_theme_stylebox("normal") if b != null else null
		return box is StyleBoxTexture and box.texture == T3.art_texture(name, ui.k)
	check(ro != null and back.size() == 1 and go.size() == 1 and art.call(ro, "t3_cmd_normal") and art.call(back[0], "t3_cmd_normal")
		and art.call(go[0], "t3_cmd_ember_normal") and go[0].name == "LaunchButton" and go[0].get_meta("t3_style", &"") == &"command",
		tag + " Back and Run options are kit command buttons; Launch is the one filled go button")

func run() -> void:
	root.size = Vector2i(1920, 1080)
	root.content_scale_size = Vector2i.ZERO
	var prefs := Prefs.new(); prefs.name = "Main"; root.add_child(prefs)
	C = Campaign.new(); C.load_tables(); C.fixed_clock = true; C.teaching_tips = false; C.persist_on = false
	C.playtest_default = true   # the playtest build owns every admiral (HANDOFF holds), the AD-4 mock's state
	C.META["stats"]["runs"] = 1   # returning commander so AD-4's Mastery level gauge renders (fresh Run 1 hides it per R2)
	var host := Node.new(); host.name = "Host"; root.add_child(host)
	var story = load("res://story/story.gd").new(); story.name = "Story"; host.add_child(story)
	story.attach(C, false)
	ui = DeskUI.new(); ui.use_3d_map = false; host.add_child(ui); ui.bind(C)
	await frames()
	C.act("newRunScreen"); await frames()
	check(str(C.page["kind"]) == "admiral", "the setup desk opens")
	# Issue 4388 (note_003): all 24 ADMIRALS[*].doc labels are uniform 2-3 word tactical doctrine labels (no % or + stat dumps, <= 24 chars).
	var bad_docs: Array = []
	for id in C.ADMIRALS:
		var doc := str(C.ADMIRALS[id].get("doc", "")).strip_edges()
		var wc := doc.split(" ", false).size()
		if doc.is_empty() or wc < 2 or wc > 3 or doc.contains("%") or doc.contains("+") or doc.length() > 24:
			bad_docs.append("%s='%s'" % [id, doc])
	check(C.ADMIRALS.size() == 24 and bad_docs.is_empty(),
		"all 24 admiral doctrine labels are 2-3 word tactical labels without stat dumps (%s)" % str(bad_docs))
	for scale in [1.0, 1.3]:
		CampaignUI.UiScale.set_player(scale); ui._rescale(); ui._dirty = true; await frames()
		for f in C.RUN_FACTIONS:
			C.act("pickFaction", str(f)); await frames(4)
			for id in C.page["data"]["mine"]:
				if C.page["acts"].filter(func(x): return x[0] == "pickAdmiral" and str(x[1]) == str(id) and x[2] == 1).is_empty(): continue
				C.act("pickAdmiral", str(id)); await frames(4)
				await _desk_state("%s/%s at %.1f" % [f, id, scale])
	CampaignUI.UiScale.set_player(1.0); ui._rescale(); ui._dirty = true; await frames()
	# the enter: instant under Reduce Motion; once per new pick otherwise; a redraw never replays it
	prefs.settings.reduce_motion = true
	C.act("pickFaction", "sunward"); await frames(4)
	var d: Control = ui.page_box.find_child("DeskHero", true, false)
	check(d != null and d.get_meta("t3_state", &"") == &"entered" and not d.has_meta("t3_motion"), "Reduce Motion: the right half is simply there")
	prefs.settings.reduce_motion = false
	C.act("pickFaction", "meridian"); await frames(2)
	d = ui.page_box.find_child("DeskHero", true, false)
	check(d != null and d.get_meta("t3_state", &"") in [&"entering", &"entered"] and d.has_meta("t3_state"), "a new pick locks the right half in (%s)" % str(d.get_meta("t3_state", &"") if d != null else "none"))
	await frames(30)
	ui._dirty = true; await frames(2)
	d = ui.page_box.find_child("DeskHero", true, false)
	check(d != null and not d.has_meta("t3_state"), "a redraw with the same pick does not replay the lock-in")
	print("desk_ad4_3891_check: %s" % ("PASS" if fails == 0 else "FAIL (%d)" % fails))
	quit(0 if fails == 0 else 1)
