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


static func _extract_call_args(text: String, open_paren: int) -> String:
	var depth := 1
	var in_str := ""
	var esc := false
	for i in range(open_paren + 1, text.length()):
		var ch := text.substr(i, 1)
		if esc:
			esc = false
			continue
		if not in_str.is_empty():
			if ch == "\\":
				esc = true
			elif ch == in_str:
				in_str = ""
			continue
		if ch == "\"" or ch == "'":
			in_str = ch
		elif ch == "(":
			depth += 1
		elif ch == ")":
			depth -= 1
			if depth == 0:
				return text.substr(open_paren + 1, i - open_paren - 1)
	return ""


static func _expr_refs_keep_svg(expr: String, keep_svgs: Dictionary, keep_names: Dictionary,
		tainted_consts: Dictionary, tainted_vars: Dictionary, dir_re: RegEx, id_re: RegEx) -> bool:
	for kp in keep_svgs:
		if expr.contains(str(kp)):
			return true
	if expr.contains("ui/theme/h5/") or expr.contains("ui/battle/icons/h5/"):
		return true
	if (expr.contains("\"h5/") or expr.contains("'h5/") or expr.contains("/h5/")) and expr.contains(".svg"):
		return true
	if dir_re.search(expr) != null:
		return true
	for fname in keep_names:
		var fn := str(fname)
		if expr.contains("\"" + fn + "\"") or expr.contains("'" + fn + "'") or expr.contains("/" + fn):
			return true
	if not tainted_consts.is_empty() or not tainted_vars.is_empty():
		for im in id_re.search_all(expr):
			var ident := im.get_string(1)
			if tainted_consts.has(ident) or tainted_vars.has(ident):
				return true
	return false


static func _make_scan_regexes() -> Dictionary:
	var dir_re := RegEx.new()
	dir_re.compile("\\b(?:THEME_DIR|ICON_DIR)\\b")
	var id_re := RegEx.new()
	id_re.compile("\\b([A-Za-z_][A-Za-z0-9_]*)\\b")
	var func_re := RegEx.new()
	func_re.compile("^\\s*(?:static\\s+)?func\\s+")
	var assign_re := RegEx.new()
	assign_re.compile("^\\s*(const|var)?\\s*([A-Za-z_][A-Za-z0-9_]*)\\s*(?::\\s*[A-Za-z_][A-Za-z0-9_]*\\s*)?:?=\\s*(.+)$")
	var load_re := RegEx.new()
	load_re.compile("\\b(?:ResourceLoader\\s*\\.\\s*(?:load_threaded_request|load)|(?:pre)?load)\\s*\\(")
	return {"dir": dir_re, "id": id_re, "func": func_re, "assign": assign_re, "load": load_re}


static func _scan_gd_keep_svg_loads(raw_text: String, keep_svgs: Dictionary, keep_names: Dictionary, rx: Dictionary) -> Array[String]:
	var txt := _strip_gd_comments(raw_text)
	var hits: Array[String] = []
	var tainted_consts := {}
	var tainted_vars := {}
	var dir_re: RegEx = rx["dir"]
	var id_re: RegEx = rx["id"]
	var func_re: RegEx = rx["func"]
	var assign_re: RegEx = rx["assign"]
	var load_re: RegEx = rx["load"]

	var lines := txt.split("\n")
	var line_offset := 0
	for i in lines.size():
		var line := lines[i]
		var is_func := func_re.search(line) != null
		if is_func:
			tainted_vars.clear()
		if not is_func:
			var am := assign_re.search(line)
			if am != null:
				var kind := am.get_string(1)
				var var_name := am.get_string(2)
				var rhs := am.get_string(3)
				var is_tainted := _expr_refs_keep_svg(rhs, keep_svgs, keep_names, tainted_consts, tainted_vars, dir_re, id_re)
				if kind == "const":
					if is_tainted:
						tainted_consts[var_name] = true
				elif is_tainted:
					tainted_vars[var_name] = true
				elif tainted_vars.has(var_name):
					tainted_vars.erase(var_name)
		for lm in load_re.search_all(line):
			var abs_open_idx := line_offset + lm.get_end() - 1
			var arg_expr := _extract_call_args(txt, abs_open_idx)
			if arg_expr.is_empty():
				continue
			if _expr_refs_keep_svg(arg_expr, keep_svgs, keep_names, tainted_consts, tainted_vars, dir_re, id_re):
				hits.append(line.strip_edges())
		line_offset += line.length() + 1
	return hits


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
	var keep_names := {}
	for p in all_svgs:
		var info := _parse_import_sidecar(p)
		if bool(info.get("exists", false)) and str(info.get("importer", "")) == "keep":
			keep_svgs[p] = true
			keep_names[p.get_file()] = true
	check(keep_svgs.size() == TOTAL_HUD_SVGS,
		"Exactly the %d HUD SVGs use importer='keep' across res:// (found %d)" % [TOTAL_HUD_SVGS, keep_svgs.size()])

	var code_files: Array[String] = []
	_walk_ext("res://", PackedStringArray(["gd", "tscn", "tres"]), code_files)
	var scan_rx := _make_scan_regexes()
	var bad_loads: Array[String] = []
	for cf in code_files:
		if cf == SELF_PATH:
			continue
		var txt := FileAccess.get_file_as_string(cf)
		var ext := cf.get_extension().to_lower()
		if ext == "gd":
			for hit in _scan_gd_keep_svg_loads(txt, keep_svgs, keep_names, scan_rx):
				bad_loads.append("%s: %s" % [cf, hit])
		else:
			for kp in keep_svgs:
				if txt.contains(str(kp)):
					bad_loads.append("%s references keep SVG %s" % [cf, str(kp)])
	check(bad_loads.is_empty(),
		"Zero keep-imported SVGs are passed to load()/preload()/ResourceLoader.load() or scene ext_resource (found: %s)" % ", ".join(bad_loads))

	# 4b. Negative self-tests proving the scanner rejects direct, dir-constant, local-var,
	# one-line func, multiline call, and load_threaded_request keep SVG loads while allowing
	# non-keep portrait crest SVG loads.
	var neg_cases := [
		["direct H5.THEME_DIR concat", 'var t = load(H5.THEME_DIR + "card_frame.svg")'],
		["direct ICON_DIR concat", 'var t = ResourceLoader.load(ICON_DIR + "brace.svg")'],
		["local var from H5.THEME_DIR", "var p := H5.THEME_DIR + \"card_frame.svg\"\nvar t = load(p)"],
		["local var from Icons.DIR + h5/", "var p := Icons.DIR + \"h5/\" + id + \".svg\"\nvar t = ResourceLoader.load(p)"],
		["chained dir const + local var", "const D := \"res://ui/theme/h5/\"\nvar p := D + \"btn_raised.svg\"\nvar t = load(p)"],
		["preload literal keep SVG", 'const T := preload("res://ui/battle/icons/h5/brace.svg")'],
		["one-line func literal keep SVG", 'static func f() -> Texture2D: return load("res://ui/theme/h5/card_frame.svg")'],
		["one-line func H5.THEME_DIR concat", 'func f(): return load(H5.THEME_DIR + "card_frame.svg")'],
		["multiline load H5.THEME_DIR", "var t = load(\n\tH5.THEME_DIR + \"card_frame.svg\"\n)"],
		["multiline load local var", "var p := H5.THEME_DIR + \"card_frame.svg\"\nvar t = load(\n\tp\n)"],
		["multiline load_threaded_request", "ResourceLoader.load_threaded_request(\n\t\"res://ui/battle/icons/h5/brace.svg\"\n)"],
	]
	var missed_neg: Array[String] = []
	for nc in neg_cases:
		if _scan_gd_keep_svg_loads(str(nc[1]), keep_svgs, keep_names, scan_rx).is_empty():
			missed_neg.append(str(nc[0]))
	var crest_control := "var p := \"res://portraits/crests/faction_voidsworn.svg\"\nvar t = load(p)"
	var crest_false_pos := _scan_gd_keep_svg_loads(crest_control, keep_svgs, keep_names, scan_rx)
	check(missed_neg.is_empty() and crest_false_pos.is_empty(),
		"Keep-SVG load scanner catches all %d negative fixtures and allows portrait crest loads (missed: %s; false pos: %s)" % [
			neg_cases.size(), ", ".join(missed_neg), ", ".join(crest_false_pos)])

	# 5. Runtime crisp 2x rasterization proof across all 48 HUD SVGs.
	# Behavioral check: every H5 texture must be an ImageTexture rasterized directly from SVG bytes (never a CompressedTexture2D).
	var bad_theme_tex: Array[String] = []
	for p in theme_svgs:
		var stem := p.get_file().trim_suffix(".svg")
		var base_sz := _svg_declared_size(p)
		var tex := H5.theme_tex(stem, 2.0, false)
		var img := tex.get_image() if tex != null else null
		if base_sz == Vector2i.ZERO or not (tex is ImageTexture) or img == null or img.is_empty() \
				or tex.get_width() != base_sz.x * 2 or tex.get_height() != base_sz.y * 2 \
				or img.has_mipmaps():
			bad_theme_tex.append("%s (base %s, got %s)" % [stem, str(base_sz), str(tex.get_size()) if tex != null else "null"])
	check(bad_theme_tex.is_empty(),
		"All %d H5 theme SVGs rasterize as ImageTexture at crisp 2x without mipmaps (bad: %s)" % [theme_svgs.size(), ", ".join(bad_theme_tex)])

	var bad_icon_tex: Array[String] = []
	for p in icon_svgs:
		var stem := p.get_file().trim_suffix(".svg")
		var base_sz := _svg_declared_size(p)
		var t1 := H5.icon_tex(stem)
		var t2 := Icons.glyph(stem)
		var i1 := t1.get_image() if t1 != null else null
		var i2 := t2.get_image() if t2 != null else null
		if base_sz == Vector2i.ZERO or not (t1 is ImageTexture) or not (t2 is ImageTexture) or i1 == null or i2 == null \
				or t1.get_width() != base_sz.x * 2 or t1.get_height() != base_sz.y * 2 \
				or t2.get_width() != base_sz.x * 2 or t2.get_height() != base_sz.y * 2 \
				or not i1.has_mipmaps() or not i2.has_mipmaps():
			bad_icon_tex.append(stem)
	check(bad_icon_tex.is_empty(),
		"All %d H5 icon SVGs rasterize as ImageTexture at crisp 2x with mipmaps via both H5.icon_tex and Icons.glyph (bad: %s)" % [icon_svgs.size(), ", ".join(bad_icon_tex)])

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
