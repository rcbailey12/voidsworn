extends SceneTree
## Issue 4446 (Refs 4366, playtest 9 note 007): one font loader. glass_shell.gd, brand.gd and orders_kit.gd hand out the same
## four R436 faces, headings are Big Shoulders Display at weight 800 everywhere, the rename dialog wears them, and
## clear_static() lets every made face go.
## Run: godot --headless --path godot --script res://ui/test/ui_font_parity_pt9_check.gd

const Guard := preload("res://tools/ci/check_guard.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const Brand := preload("res://ui/battle/brand.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")

class FakeStory:
	var C = null
	func flagship_name() -> String:
		return "Long Watch"
	func rename_flagship(_n: String) -> void:
		pass

var fails := 0


func _init() -> void:
	Guard.arm(self, "ui_font_parity_pt9_check", 60.0)
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	print(("PASS " if ok else "FAIL ") + what)
	if not ok:
		fails += 1


func _weight(f: Font) -> int:
	var tag := TextServerManager.get_primary_interface().name_to_tag("wght")
	return int((f as FontVariation).variation_opentype.get(tag, 0)) if f is FontVariation else 0


func _faces() -> void:
	# role: [family, the face from each module]
	var roles := {
		"wordmark": ["Michroma", GS.wordmark(), Brand.wordmark(), Kit.wordmark_font()],
		"heading": ["Big Shoulders", GS.sheet_name(), Brand.display(), Kit.head_font()],
		"body": ["Barlow", GS.body(), Brand.body(), Kit.body_font()],
		"medium": ["Barlow", GS.medium(), GS.semi(), Brand.body_semi(), Kit.medium_font()],
		"number": ["Azeret Mono", GS.num(), Brand.keel_faces()[3], Kit.mono_font()],
		"bold number": ["Azeret Mono", GS.num_bold(), Kit.mono_bold_font()],
	}
	for role: String in roles:
		var faces: Array = roles[role].slice(1)
		var family: String = roles[role][0]
		_check(faces.all(func(f): return f is Font and f == faces[0]) and faces[0].get_font_name().begins_with(family)
			and faces[0].get_string_size("Ember 7").x > 0.0, "%s: every module hands out the one %s face" % [role, family])
	var file := GS.load_font(GS.FONT_DIR + "BigShouldersDisplay-VF.ttf")
	var heads := {"GS.caps": GS.caps(1.0), "Brand.caps": Brand.caps(), "GS.bold": GS.bold(), "GS.display": GS.display(1.0),
		"GS.action_font": GS.action_font(1.0), "GS.ship_name": GS.ship_name(1.0), "GS.sheet_name": GS.sheet_name()}
	for name: String in heads:
		_check(_weight(heads[name]) == 800 and heads[name].base_font == file, "%s is Big Shoulders Display at weight 800" % name)
	_check(heads["Brand.caps"].spacing_glyph == 1, "Brand.caps keeps its 1 px letter spacing")
	_check(Brand.load_font(GS.WORDMARK_PATH) == GS.wordmark() and Brand.load_font("res://ui/theme/fonts/none.ttf") == GS.medium(),
		"Brand.load_font shares the cache and still answers a missing file with Barlow Medium")


func _rename_dialog() -> void:
	var dialog = load("res://ui/career/rename_dialog.gd").new()
	root.add_child(dialog)
	dialog.open(FakeStory.new())
	await process_frame
	await process_frame
	_check(dialog.edit != null and dialog.edit.text == "Long Watch" and dialog.edit.get_theme_font("font") == Kit.medium_font(),
		"the rename dialog opens with the shared Barlow Medium in its name box")
	var title: Array = dialog.find_children("*", "Label", true, false).filter(func(l): return l.text.to_lower() == "name your flagship")
	_check(title.size() == 1 and title[0].get_theme_font("font") == Kit.head_font(), "its title wears the shared heading face")
	dialog.queue_free()
	await process_frame
	await process_frame


func _clearing() -> void:
	for owner in [Brand, GS]:
		var held := [weakref(GS.num()), weakref(GS.caps(1.0)), weakref(Brand.caps()), weakref(GS.display(1.0))]
		_check(held.all(func(w): return w.get_ref() != null), "the made faces are kept until they are cleared")
		owner.clear_static()
		_check(GS._fonts.is_empty() and held.all(func(w): return w.get_ref() == null),
			"%s clear_static() lets every made face go" % owner.resource_path.get_file())
	# clear_all() at quit is the only caller, but a clear while a screen is up must not blank it
	var worn := Brand.caps()
	var width := worn.get_string_size("EMBER").x
	Brand.clear_static()
	_check(width > 0.0 and worn.get_string_size("EMBER").x == width and _weight(worn) == 800,
		"a face a screen already wears draws the same after a clear")
	_check(Brand.body() is Font and _weight(Brand.caps()) == 800, "the faces load again after a clear")


func _run() -> void:
	_faces()
	await _rename_dialog()
	_clearing()
	load("res://render/static_caches.gd").clear_all()
	print("ui_font_parity_pt9_check: %s" % ("PASS" if fails == 0 else "FAIL, %d" % fails))
	quit(1 if fails else 0)
