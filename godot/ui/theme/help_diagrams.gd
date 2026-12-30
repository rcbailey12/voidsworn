extends RefCounted
# Issue 5170 (P2-04 Slice A, Visual Field Manual 2A): offline run-free upper Field Manual diagrams.
const RR := preload("res://ui/theme/rules_reference.gd")
const DeckParts := preload("res://ui/battle/deck_parts.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const UiF2 := preload("res://ui/theme/ui_f2_theme.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const Icons := preload("res://ui/battle/icons/keel_icons.gd")
const Crest := preload("res://ui/campaign/crest.gd")
const Hazards := preload("res://ui/theme/help_hazards.gd")
const TOPIC := "Field manual"
const CAPTION_A1 := "Guns fire within the shaded arcs."
const CAPTION_A2 := "Moving 2+ hexes boosts flank guns."
const CAPTION_B1 := Hazards.CAPTION_B1
const CAPTION_B2 := Hazards.CAPTION_B2
const CAPTIONS := {"A1": CAPTION_A1, "A2": CAPTION_A2, "B1": CAPTION_B1, "B2": CAPTION_B2}
const HULL_CODE := "V16_37"
const ARC_SPECS := [["F", "FORE", 0.0], ["P", "PORT", -90.0], ["S", "STBD", 90.0], ["T", "TURRET", 180.0]]
static func rules() -> RefCounted: return RR.rules()
static func in_arc(r: RefCounted, deg: float, code: String) -> bool: return bool(r._in_arc_angle(deg, code))
static func is_stern(r: RefCounted, deg: float) -> bool: return int(r._quad_at(deg)) == 2
static func flank_bonus(r: RefCounted, fac: String, arc: String, hex_moved: int, is_wing := false, still_pct := false) -> float:
	return float(r.rakeBonus({"fac": fac, "hexMoved": hex_moved, "isSq": is_wing, "fx": {"stillPct": 0.1} if still_pct else {}}, {"arc": arc}))
static func layout_mode(width_px: float, k: float) -> Dictionary:
	var dw: float = width_px / maxf(k, 0.1); return {"dial_cols": 4 if dw >= 736.0 else 2, "damage_cols": 2 if dw >= 736.0 else 1, "stack_facts": dw < 384.0, "tight": dw < 384.0}
static func manual_model(r: RefCounted = null) -> Dictionary:
	var rr: RefCounted = r if r != null else rules(); var m: Dictionary = upper_model(rr); var lo: Dictionary = Hazards.lower_model(rr)
	return {} if m.is_empty() or lo.is_empty() else m.merged(lo, false).merged({"tiles": [{"id": "A1", "caption": CAPTION_A1}, {"id": "A2", "caption": CAPTION_A2}, {"id": "B1", "caption": CAPTION_B1}, {"id": "B2", "caption": CAPTION_B2}]}, true)
static func upper_model(r: RefCounted = null) -> Dictionary:
	if r == null: r = rules()
	if r == null: return {}
	var arcs: Array = []; var min_hexes: int = 2; var edge_deg: float = 130.0
	for spec: Array in ARC_SPECS:
		var code: String = str(spec[0]); var lo: float = 180.0; var hi: float = -180.0
		for i in 721:
			var a: float = -180.0 + float(i) * 0.5
			if in_arc(r, a, code): lo = minf(lo, a); hi = maxf(hi, a)
		var span: float = maxf(0.0, hi - lo); var nom: int = int(roundf(span / 60.0)) * 60
		arcs.append({"code": code, "label": str(spec[1]), "bearing": float(spec[2]), "lo": lo, "hi": hi, "nominal": nom, "tol": maxf(0.0, (span - float(nom)) * 0.5)})
	for h in range(1, 5):
		if flank_bonus(r, "meridian", "P", h) > 0.0: min_hexes = h; break
	for deg in range(90, 180):
		if is_stern(r, float(deg) + 0.1) and not is_stern(r, float(deg)): edge_deg = float(deg); break
	var side_h: float = float(r._expected_hull(100.0, 0.0, 0.4, false, 1.0, 1.0)); var rear_h: float = float(r._expected_hull(100.0, 0.0, 0.4, true, 1.0, 1.0))
	return {"topic": TOPIC, "captions": CAPTIONS.duplicate(), "arcs": arcs, "flank": {"min_hexes": min_hexes, "base_pct": int(roundf(flank_bonus(r, "meridian", "P", min_hexes) * 100.0)), "sunward_pct": int(roundf(flank_bonus(r, "sunward", "P", min_hexes) * 100.0)), "crest_fac": "sunward", "mounts": ["P", "S"], "still_exception": flank_bonus(r, "meridian", "P", 0, false, true) > 0.0},
		"stern": {"edge_deg": edge_deg, "sector_deg": int(roundf((180.0 - edge_deg) * 2.0)), "armor_mult": (100.0 - rear_h) / maxf(1.0, 100.0 - side_h), "crit_pp": 15}}
static func _top_hull(code: String) -> Texture2D:
	var p: String = Icons.DIR + "ships_top/" + code + ".png"; var loaded: Variant = ResourceLoader.load(p) if ResourceLoader.exists(p, "Texture2D") else null
	if loaded is Texture2D: return loaded as Texture2D
	var img := Image.new(); return ImageTexture.create_from_image(img) if FileAccess.file_exists(p) and img.load_png_from_buffer(FileAccess.get_file_as_bytes(p)) == OK and not img.is_empty() else null
static func _draw_hull(ci: Control, tex: Texture2D, ctr: Vector2, w_px: float, col: Color, k: float) -> void:
	if tex == null or tex.get_width() <= 0: T3.draw_hull_pip(ci, ctr, Vector2.RIGHT, w_px / maxf(k, 0.1), col, k); return
	var ext: Vector2 = tex.get_size() * (w_px / float(tex.get_width())); ci.draw_texture_rect(tex, Rect2((ctr - ext * 0.5).round(), ext.round()), false, col)
static func _draw_dial(ci: Control, spec: Dictionary, k: float) -> void:
	if ci.size.x < 4.0 or ci.size.y < 4.0: return
	var ctr: Vector2 = ci.size * 0.5; var r: float = minf(ci.size.x, ci.size.y) * 0.37; var rr: float = r + 5.0 * k; var lo: float = float(spec["lo"]); var hi: float = float(spec["hi"]); ci.draw_arc(ctr, rr, 0.0, TAU, 48, Color(T3.colour(&"edge"), 0.55), maxf(1.0, k), true)
	for i in 12:
		var deg: float = -180.0 + float(i) * 30.0; var d: Vector2 = Vector2.from_angle(deg_to_rad(deg)); var tk: float = (5.0 if i % 2 == 0 else 3.0) * k
		ci.draw_line(ctr + d * (rr - tk * 0.5), ctr + d * (rr + tk * 0.5), T3.colour(&"act") if (deg >= lo - 0.6 and deg <= hi + 0.6) else T3.colour(&"edge_lit"), maxf(1.0, 1.3 * k), true)
	DeckParts.dial(ci, ctr, r, HULL_CODE, str(spec["code"]), float(spec["bearing"]), &"aim", k)
static func _draw_flank(ci: Control, tex: Texture2D, k: float) -> void:
	if ci.size.x < 4.0 or ci.size.y < 4.0: return
	var w: float = ci.size.x; var h: float = ci.size.y; var hr: float = minf(w * 0.13, h * 0.24); var p0: Vector2 = Vector2(w * 0.18, h * 0.70); var p2: Vector2 = Vector2(w * 0.72, h * 0.70); var foe: Vector2 = Vector2(p2.x, h * 0.22)
	for i in 3:
		var hex: PackedVector2Array = DeckParts.hexagon(p0.lerp(p2, float(i) * 0.5), hr)
		if i == 2: ci.draw_colored_polygon(hex, UiF2.TROUGH_BG)
		ci.draw_polyline(hex + PackedVector2Array([hex[0]]), T3.colour(&"edge_lit") if i == 2 else T3.colour(&"edge"), maxf(1.0, 1.3 * k), true)
	var _mv: Vector2 = T3.draw_vector(ci, p0, p2 - Vector2(hr * 0.9, 0.0), T3.colour(&"edge_lit"), k, 0.0, 1.0, true, true); _draw_hull(ci, tex, p2, hr * 1.45, T3.colour(&"hull"), k); T3.draw_hull_pip(ci, foe, Vector2.LEFT, minf(w * 0.16, h * 0.28) / maxf(k, 0.1), T3.colour(&"edge_lit"), k)
	var _sh: Vector2 = T3.draw_vector(ci, p2 - Vector2(0.0, hr * 0.55), foe + Vector2(0.0, hr * 0.45), T3.colour(&"act"), k, 0.0, 1.0, false, true); T3.draw_impact_spark(ci, foe, 4.5 * k, T3.colour(&"act"), k)
static func _draw_stern(ci: Control, tex: Texture2D, edge_deg: float, k: float) -> void:
	if ci.size.x < 4.0 or ci.size.y < 4.0: return
	var w: float = ci.size.x; var h: float = ci.size.y; var tgt: Vector2 = Vector2(w * 0.68, h * 0.52); var att: Vector2 = Vector2(w * 0.16, h * 0.52); var cone_r: float = minf(w * 0.44, h * 0.46); var wedge := PackedVector2Array([tgt]); var hit: Vector2 = tgt - Vector2(minf(w * 0.13, h * 0.20), 0.0)
	for i in 13: wedge.append(tgt + Vector2.from_angle(deg_to_rad(lerpf(edge_deg, 360.0 - edge_deg, float(i) / 12.0))) * cone_r)
	ci.draw_colored_polygon(wedge, Color(T3.colour(&"danger"), 0.24)); ci.draw_polyline(PackedVector2Array([wedge[1], tgt, wedge[wedge.size() - 1]]), T3.colour(&"danger"), maxf(1.0, 1.3 * k), true)
	_draw_hull(ci, tex, tgt, minf(w * 0.26, h * 0.42), T3.colour(&"edge_lit"), k); T3.draw_hull_pip(ci, att, Vector2.RIGHT, minf(w * 0.18, h * 0.28) / maxf(k, 0.1), T3.colour(&"hull"), k)
	var _sh: Vector2 = T3.draw_vector(ci, att + Vector2(12.0 * k, 0.0), hit, T3.colour(&"act"), k, 0.0, 1.0, false, true); T3.draw_impact_spark(ci, hit, 4.5 * k, T3.colour(&"act"), k)
static func _quiet(node: Node) -> void:
	if node is Control: (node as Control).focus_mode = Control.FOCUS_NONE; (node as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	for child: Node in node.get_children(): _quiet(child)
static func _box(vert: bool, sep: float, k: float, expand := true) -> BoxContainer:
	var b := BoxContainer.new(); b.vertical = vert; b.add_theme_constant_override("separation", Kit.px(sep, k)); b.size_flags_horizontal = Control.SIZE_EXPAND_FILL if expand else Control.SIZE_SHRINK_BEGIN; return b
static func _trough(parent: Control, title: String, cols: int, k: float) -> Array:
	parent.add_child(T3.section_head(title, k)); var p := PanelContainer.new(); p.size_flags_horizontal = Control.SIZE_EXPAND_FILL; UiF2.recess(p, k, 12.0, 10.0)
	var v: BoxContainer = _box(true, 8.0, k); var g := GridContainer.new(); g.columns = cols; g.size_flags_horizontal = Control.SIZE_EXPAND_FILL; g.add_theme_constant_override("h_separation", Kit.px(10.0, k)); g.add_theme_constant_override("v_separation", Kit.px(8.0, k)); v.add_child(g); p.add_child(v); parent.add_child(p); return [v, g]
static func _caption(parent: Control, text: String, key: String, k: float) -> Label:
	var l: Label = Kit.role_label(text, "Help", "label", k, GS.TEXT, Kit.medium_font()); l.custom_minimum_size = Vector2(0.0, float(Kit.px(26.0, k)))
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL; l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER; l.clip_text = false; l.set_meta("help_caption", key); parent.add_child(l); return l
static func apply_layout(root: Control, width_px: float, k: float) -> Dictionary:
	var mode: Dictionary = layout_mode(width_px, k); var dials: GridContainer = (root.get_meta("help_dials") if root.has_meta("help_dials") else null) as GridContainer; var dmg: GridContainer = (root.get_meta("help_damage") if root.has_meta("help_damage") else null) as GridContainer; var low: GridContainer = (root.get_meta("help_lower") if root.has_meta("help_lower") else null) as GridContainer
	if dials != null: dials.columns = int(mode["dial_cols"])
	if dmg != null: dmg.columns = int(mode["damage_cols"])
	if low != null: low.columns = int(mode["damage_cols"])
	for item in (root.get_meta("help_fact_boxes", []) as Array):
		if item is BoxContainer: (item as BoxContainer).vertical = bool(mode["stack_facts"])
	for item in (root.get_meta("help_captions", []) as Array):
		if item is Label: Kit.set_text_role(item as Label, "Help", "hint" if bool(mode["tight"]) else "label", k)
	root.set_meta("help_layout", mode); return mode
static func _on_resize(root: Control, k: float) -> void:
	if root.size.x > 1.0: root.set_meta("help_layout", apply_layout(root, root.size.x, k))
static func build_upper(parent: Control, k: float, r: RefCounted = null) -> VBoxContainer:
	var m: Dictionary = upper_model(r); var root := VBoxContainer.new(); root.name = "FieldManualUpper"; root.size_flags_horizontal = Control.SIZE_EXPAND_FILL; root.add_theme_constant_override("separation", Kit.px(10.0, k)); parent.add_child(root)
	if m.is_empty(): return root
	var hull_tex: Texture2D = _top_hull(HULL_CODE); var t1: Array = _trough(root, "Firing arcs", 4, k); var dials: GridContainer = t1[1] as GridContainer
	for spec: Dictionary in (m["arcs"] as Array):
		var cell: BoxContainer = _box(true, 4.0, k); cell.alignment = BoxContainer.ALIGNMENT_CENTER; var dc := Control.new(); dc.custom_minimum_size = Vector2(float(Kit.px(116.0, k)), float(Kit.px(116.0, k)))
		dc.size_flags_horizontal = Control.SIZE_SHRINK_CENTER; dc.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS; dc.set_meta("help_dial", str(spec["code"])); dc.draw.connect(_draw_dial.bind(dc, spec, k)); cell.add_child(dc)
		var row: BoxContainer = _box(false, 6.0, k, false); row.alignment = BoxContainer.ALIGNMENT_CENTER; var nm: Label = Kit.role_label(str(spec["label"]), "Help", "label", k, GS.TEXT, Kit.medium_font()); var dg: Label = Kit.role_label("%d°" % int(spec["nominal"]), "Help", "key", k, GS.TEXT2, Kit.mono_font())
		nm.autowrap_mode = TextServer.AUTOWRAP_OFF; dg.autowrap_mode = TextServer.AUTOWRAP_OFF; row.add_child(nm); row.add_child(dg); cell.add_child(row); dials.add_child(cell)
	var cap_a1: Label = _caption(t1[0] as Control, CAPTION_A1, "A1", k); var t2: Array = _trough(root, "Flank and rear", 2, k); var dmg: GridContainer = t2[1] as GridContainer; var fl: Dictionary = m["flank"]; var st: Dictionary = m["stern"]; var boxes: Array = []
	for tag: String in ["flank", "stern"]:
		var card: BoxContainer = _box(true, 6.0, k); card.add_child(Kit.role_label("Flank move" if tag == "flank" else "Rear stern", "Help", "label", k, GS.TEXT2, Kit.medium_font()))
		var body: BoxContainer = _box(false, 10.0, k); var art := Control.new(); art.custom_minimum_size = Vector2(float(Kit.px(164.0, k)), float(Kit.px(96.0, k))); art.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		art.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS; art.set_meta("help_diagram", tag); art.draw.connect(_draw_flank.bind(art, hull_tex, k) if tag == "flank" else _draw_stern.bind(art, hull_tex, float(st["edge_deg"]), k)); body.add_child(art)
		var facts: BoxContainer = _box(true, 6.0, k, false); facts.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		if tag == "flank":
			facts.add_child(T3.stat_pill("%d+" % int(fl["min_hexes"]), "Hexes", &"neutral", "move", k)); facts.add_child(T3.stat_pill("+%d%%" % int(fl["base_pct"]), "Flank", &"good", "flank", k))
			var sun: BoxContainer = _box(false, 6.0, k, false); var cr := TextureRect.new(); cr.texture = Crest.faction_texture(str(fl["crest_fac"])); cr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE; cr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			cr.custom_minimum_size = Vector2(float(Kit.px(24.0, k)), float(Kit.px(24.0, k))); cr.size_flags_vertical = Control.SIZE_SHRINK_CENTER; cr.set_meta("help_crest", str(fl["crest_fac"])); sun.add_child(cr); sun.add_child(T3.stat_pill("+%d%%" % int(fl["sunward_pct"]), "Sunward", &"good", "", k)); facts.add_child(sun)
		else:
			facts.add_child(T3.stat_pill("1/2" if is_equal_approx(float(st["armor_mult"]), 0.5) else "%d%%" % int(roundf(float(st["armor_mult"]) * 100.0)), "Armor", &"good", "stat_armor", k)); facts.add_child(T3.stat_pill("+%d%%" % int(st["crit_pp"]), "Crit", &"good", "crit", k))
		body.add_child(facts); card.add_child(body); dmg.add_child(card); boxes.append(body)
	var cap_a2: Label = _caption(t2[0] as Control, CAPTION_A2, "A2", k); root.set_meta("help_dials", dials); root.set_meta("help_damage", dmg); root.set_meta("help_fact_boxes", boxes); root.set_meta("help_captions", [cap_a1, cap_a2])
	var _lm: Dictionary = apply_layout(root, parent.size.x if parent.size.x > 1.0 else 736.0 * k, k); root.resized.connect(_on_resize.bind(root, k)); _quiet(root); return root
static func build_topic(parent: Control, k: float, lower_builder := Callable(), r: RefCounted = null) -> VBoxContainer:
	var rr: RefCounted = r if r != null else rules(); var root: VBoxContainer = build_upper(parent, k, rr)
	if rr != null:
		if lower_builder.is_valid(): lower_builder.call(root, k, rr)
		else: Hazards.build_lower(root, k, rr)
	var _lm: Dictionary = apply_layout(root, parent.size.x if parent.size.x > 1.0 else 736.0 * k, k); _quiet(root); return root
