extends SceneTree
## Issue 4297 (Refs #4255, Audit Layer 6 P1-1): verifies that all 48 HUD SVGs under godot/ui/
## carry tracked importer="keep" sidecars so exported .pck builds pack raw SVG bytes and execute
## the exact same crisp 2x FileAccess rasterization path as a checkout, while zero keep-imported
## SVGs are passed to load()/preload()/ResourceLoader.load() and portrait crests stay imported.
## Run: godot --headless --path godot --script res://ui/test/hud_svg_keep_4297_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const H5 := preload("res://ui/theme/h5_theme.gd")
const Icons := preload("res://ui/battle/icons/keel_icons.gd")
const Portraits := preload("res://portraits/portraits.gd")
const StaticCaches := preload("res://render/static_caches.gd")

const SELF_PATH := "res://ui/test/hud_svg_keep_4297_check.gd"
const THEME_COUNT := 29
const ICON_COUNT := 19
const TOTAL_HUD_SVGS := 48

var fails := 0


func _initialize() -> void:
	GUARD.arm(self, "hud_svg_keep_4297_check")
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	print(("PASS: " if ok else "FAIL: ") + what)
	if not ok:
		fails += 1


static func _walk_ext(dir: String, exts: PackedStringArray, out: Array[String]) -> void:
	var da := DirAccess.open(dir)
	if da == null or FileAccess.file_exists(dir.path_join(".gdignore")):
		return
	da.include_hidden = false
	for fn in da.get_files():
		var ext := fn.get_extension().to_lower()
		if exts.has(ext):
			out.append(dir.path_join(fn))
	for sub in da.get_directories():
		if sub.begins_with(".") or sub == "gen":
			continue
		_walk_ext(dir.path_join(sub), exts, out)


static func _strip_gd_comments(text: String) -> String:
	var out := PackedStringArray()
	for line in text.split("\n"):
		var in_str := ""
		var esc := false
		var cut := line.length()
		for i in line.length():
			var ch := line.substr(i, 1)
			if esc:
				esc = false
				continue
			if not in_str.is_empty():
				if ch == "\\":
					esc = true
				elif ch == in_str:
					in_str = ""
			else:
				if ch == "\"" or ch == "'":
					in_str = ch
				elif ch == "#":
					cut = i
					break
		out.append(line.substr(0, cut))
	return "\n".join(out)


static func _parse_import_sidecar(svg_path: String) -> Dictionary:
	var imp_path := svg_path + ".import"
	if not FileAccess.file_exists(imp_path):
		return {"exists": false}
	var cfg := ConfigFile.new()
	if cfg.load(imp_path) != OK:
		return {"exists": true, "parse_ok": false}
	return {
		"exists": true,
		"parse_ok": true,
		"importer": str(cfg.get_value("remap", "importer", "")),
		"has_path": cfg.has_section_key("remap", "path"),
		"has_dest": cfg.has_section_key("deps", "dest_files"),
	}


static func _svg_declared_size(svg_path: String) -> Vector2i:
	var raw := FileAccess.get_file_as_string(svg_path)
	var tag_end := raw.find(">")
	var head := raw.substr(0, tag_end + 1) if tag_end > 0 else raw.substr(0, 256)
	var wre := RegEx.new()
	wre.compile("\\bwidth\\s*=\\s*\"([0-9]+)\"")
	var hre := RegEx.new()
	hre.compile("\\bheight\\s*=\\s*\"([0-9]+)\"")
	var wm := wre.search(head)
	var hm := hre.search(head)
	if wm == null or hm == null:
		return Vector2i.ZERO
	return Vector2i(int(wm.get_string(1)), int(hm.get_string(1)))


func _run() -> void:
	# 1. Complete inventory of every .svg under res://ui/.
	var ui_svgs: Array[String] = []
	_walk_ext("res://ui", PackedStringArray(["svg"]), ui_svgs)
	ui_svgs.sort()

	var theme_svgs: Array[String] = []
	var icon_svgs: Array[String] = []
	var unexpected_ui_svgs: Array[String] = []
	for p in ui_svgs:
		if p.begins_with(H5.THEME_DIR):
			theme_svgs.append(p)
		elif p.begins_with(H5.ICON_DIR):
			icon_svgs.append(p)
		else:
			unexpected_ui_svgs.append(p)

	check(unexpected_ui_svgs.is_empty(),
		"All SVGs under res://ui/ live in h5 theme or h5 icons (unexpected: %s)" % ", ".join(unexpected_ui_svgs))
	check(theme_svgs.size() == THEME_COUNT and icon_svgs.size() == ICON_COUNT and ui_svgs.size() == TOTAL_HUD_SVGS,
		"HUD SVG inventory matches 29 theme + 19 icon = 48 total (%d + %d = %d)" % [theme_svgs.size(), icon_svgs.size(), ui_svgs.size()])

	# 2. Every HUD SVG has a clean importer="keep" sidecar with zero dest_files or remap path.
	var bad_sidecars: Array[String] = []
	for p in ui_svgs:
		var info := _parse_import_sidecar(p)
		if not bool(info.get("exists", false)) or not bool(info.get("parse_ok", false)) \
				or str(info.get("importer", "")) != "keep" \
				or bool(info.get("has_path", false)) or bool(info.get("has_dest", false)):
			bad_sidecars.append(p)
	check(bad_sidecars.is_empty(),
		"All %d HUD SVGs have valid importer='keep' sidecars with zero dest_files (bad: %s)" % [ui_svgs.size(), ", ".join(bad_sidecars)])

	# 3. Narrow godot/.gitignore negation check (tracks only the two H5 HUD SVG folders).
	var gi_path := ProjectSettings.globalize_path("res://.gitignore")
	var gi_raw := FileAccess.get_file_as_string(gi_path) if FileAccess.file_exists(gi_path) else ""
	var gi_lines := PackedStringArray()
	for ln in gi_raw.replace("\r\n", "\n").split("\n"):
		gi_lines.append(ln.strip_edges())
	var has_theme_neg := gi_lines.has("!ui/theme/h5/*.svg.import")
	var has_icon_neg := gi_lines.has("!ui/battle/icons/h5/*.svg.import")
	var has_broad_neg := gi_lines.has("!*.import") or gi_lines.has("!*.svg.import") or gi_lines.has("!ui/**/*.svg.import")
	check(has_theme_neg and has_icon_neg and not has_broad_neg,
		"godot/.gitignore narrows tracking strictly to !ui/theme/h5/*.svg.import and !ui/battle/icons/h5/*.svg.import")

	# 4. Collect every keep-imported SVG in the entire repo and verify zero load()/preload()/ext_resource calls touch them.
	var all_svgs: Array[String] = []
	_walk_ext("res://", PackedStringArray(["svg"]), all_svgs)
	all_svgs.sort()
	var keep_svgs := {}
	for p in all_svgs:
		var info := _parse_import_sidecar(p)
		if bool(info.get("exists", false)) and str(info.get("importer", "")) == "keep":
			keep_svgs[p] = true
	check(keep_svgs.size() == TOTAL_HUD_SVGS,
		"Exactly the %d HUD SVGs use importer='keep' across res:// (found %d)" % [TOTAL_HUD_SVGS, keep_svgs.size()])

	var code_files: Array[String] = []
	_walk_ext("res://", PackedStringArray(["gd", "tscn", "tres"]), code_files)
	var load_re := RegEx.new()
	load_re.compile("(?:ResourceLoader\\.)?(?:pre)?load\\s*\\([^\\n\\)]*\\.svg")
	var bad_loads: Array[String] = []
	for cf in code_files:
		if cf == SELF_PATH:
			continue
		var txt := FileAccess.get_file_as_string(cf)
		var ext := cf.get_extension().to_lower()
		if ext == "gd":
			txt = _strip_gd_comments(txt)
			for m in load_re.search_all(txt):
				var snippet := m.get_string(0)
				for kp in keep_svgs:
					if snippet.contains(str(kp)) or snippet.contains("ui/theme/h5/") or snippet.contains("ui/battle/icons/h5/"):
						bad_loads.append("%s: %s" % [cf, snippet])
						break
		else:
			for kp in keep_svgs:
				if txt.contains(str(kp)):
					bad_loads.append("%s references keep SVG %s" % [cf, str(kp)])
	check(bad_loads.is_empty(),
		"Zero keep-imported SVGs are passed to load()/preload()/ResourceLoader.load() or scene ext_resource (found: %s)" % ", ".join(bad_loads))

	# Verify h5_theme.gd and keel_icons.gd execute the raw SVG path directly with no Texture2D load() fallback on SVGs.
	var h5_src := _strip_gd_comments(FileAccess.get_file_as_string("res://ui/theme/h5_theme.gd"))
	var ki_src := _strip_gd_comments(FileAccess.get_file_as_string("res://ui/battle/icons/keel_icons.gd"))
	var h5_svg_fn := h5_src.substr(h5_src.find("static func _load_svg"), h5_src.find("static func _box") - h5_src.find("static func _load_svg"))
	var h5_hatch_fn := h5_src.substr(h5_src.find("static func _load_hatch_image"), h5_src.find("static func _hatch") - h5_src.find("static func _load_hatch_image"))
	var ki_glyph_fn := ki_src.substr(ki_src.find("static func _load_authored_glyph"), ki_src.find("static func glyph(") - ki_src.find("static func _load_authored_glyph"))
	check(not h5_svg_fn.contains("ResourceLoader") and not h5_svg_fn.contains("load(")
			and not h5_hatch_fn.contains("ResourceLoader") and not h5_hatch_fn.contains("load(")
			and not ki_glyph_fn.contains("ResourceLoader") and not ki_glyph_fn.contains("load("),
		"h5_theme.gd and keel_icons.gd read raw H5 SVGs directly without silent low-res Texture2D fallback")

	# 5. Runtime crisp 2x rasterization proof across all 48 HUD SVGs.
	var bad_theme_tex: Array[String] = []
	for p in theme_svgs:
		var stem := p.get_file().trim_suffix(".svg")
		var base_sz := _svg_declared_size(p)
		var tex := H5.theme_tex(stem, 2.0, false)
		var img := tex.get_image() if tex != null else null
		if base_sz == Vector2i.ZERO or tex == null or img == null or img.is_empty() \
				or tex.get_width() != base_sz.x * 2 or tex.get_height() != base_sz.y * 2 \
				or img.has_mipmaps():
			bad_theme_tex.append("%s (base %s, got %s)" % [stem, str(base_sz), str(tex.get_size()) if tex != null else "null"])
	check(bad_theme_tex.is_empty(),
		"All %d H5 theme SVGs rasterize at crisp 2x without mipmaps (bad: %s)" % [theme_svgs.size(), ", ".join(bad_theme_tex)])

	var bad_icon_tex: Array[String] = []
	for p in icon_svgs:
		var stem := p.get_file().trim_suffix(".svg")
		var base_sz := _svg_declared_size(p)
		var t1 := H5.icon_tex(stem)
		var t2 := Icons.glyph(stem)
		var i1 := t1.get_image() if t1 != null else null
		var i2 := t2.get_image() if t2 != null else null
		if base_sz == Vector2i.ZERO or t1 == null or t2 == null or i1 == null or i2 == null \
				or t1.get_width() != base_sz.x * 2 or t1.get_height() != base_sz.y * 2 \
				or t2.get_width() != base_sz.x * 2 or t2.get_height() != base_sz.y * 2 \
				or not i1.has_mipmaps() or not i2.has_mipmaps():
			bad_icon_tex.append(stem)
	check(bad_icon_tex.is_empty(),
		"All %d H5 icon SVGs rasterize at crisp 2x with mipmaps via both H5.icon_tex and Icons.glyph (bad: %s)" % [icon_svgs.size(), ", ".join(bad_icon_tex)])

	# Spot-check key StyleBoxTexture frames and hatch image dimensions.
	var card_t := H5.card_box().texture
	var btn_t := H5.btn_box().texture
	var br_t := H5.target_brackets_box(false).texture
	var brf_t := H5.target_brackets_box(true).texture
	var hatch := H5._hatch()
	check(card_t != null and card_t.get_width() == 192 and card_t.get_height() == 192 \
			and btn_t != null and btn_t.get_width() == 128 and btn_t.get_height() == 96 \
			and br_t != null and br_t.get_width() == 48 and br_t.get_height() == 48 \
			and brf_t != null and brf_t.get_width() == 48 and brf_t.get_height() == 48 \
			and hatch != null and hatch.get_width() == 64 and hatch.get_height() == 64 and hatch.get_format() == Image.FORMAT_RGBA8,
		"Key H5 boxes (card_frame 192x192, btn_raised 128x96, brackets 48x48, breach_hatch 64x64) load at exact crisp scale")

	# 6. Non-HUD portrait crests stay on standard texture import (not keep) and load cleanly.
	var crest_ok := true
	for cp in ["res://portraits/crests/faction_voidsworn.svg", "res://portraits/crests/vex.svg"]:
		var ci := _parse_import_sidecar(cp)
		if bool(ci.get("exists", false)) and str(ci.get("importer", "")) == "keep":
			crest_ok = false
	var fc := Portraits.faction_crest("sunward")
	var vc := Portraits.crest("vex")
	check(crest_ok and fc != null and fc.get_width() > 0 and vc != null and vc.get_width() > 0,
		"Non-HUD portrait crests remain standard imported textures and load cleanly")

	StaticCaches.clear_all()
	print("%s: HUD SVG keep-import parity check (%d failed)" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(1 if fails > 0 else 0)
