extends VBoxContainer
## Issue 5206 (P2-06 Slice 2): passive battle move and ground hover mini-card beside hud.gd tip_text.
const Kit := preload("res://ui/theme/t3_kit.gd")
const Ord := preload("res://ui/theme/orders_kit.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const WIDTH := 340.0
const NARROW := 260.0
var spec: Dictionary = {}; var _sig := ""; var _k := 0.0; var _max_w := 0.0
func _init() -> void: name = "HoverMiniCard"; mouse_filter = Control.MOUSE_FILTER_IGNORE; focus_mode = Control.FOCUS_NONE
func clear() -> void:
	spec = {}; _sig = ""; custom_minimum_size = Vector2.ZERO; accessibility_description = ""
	for c: Node in get_children(): remove_child(c); c.queue_free()
func setup(card: Dictionary, k: float, max_w: float, host: Object = null) -> bool:
	var kind: String = str(card.get("kind", "")); var tk: String = str(card.get("terrain_kind", ""))
	if card.is_empty() or not (kind == "move" or (kind == "ground" and (bool(card.get("solid", false)) or tk in ["neb", "debris", "storm", "rock", "hulk"]))): clear(); return false
	var sig: String = JSON.stringify(card)
	if sig == _sig and is_equal_approx(k, _k) and is_equal_approx(max_w, _max_w) and get_child_count() > 0: return true
	clear(); spec = card.duplicate(true); _sig = sig; _k = k; _max_w = max_w; add_theme_constant_override("separation", Kit.px(6, k))
	var q: Color = Kit.colour(&"text_quiet")
	if kind == "move":
		add_child(_lbl("Planned move" if bool(card.get("planned", false)) else "Move here", 18, Kit.colour(&"text"), k, GS.sheet_medium()))
		var strip: Container = _box(k, 8, true); var turns: int = int(card.get("turns", 0)); var gof: int = int(card.get("guns_of", 0))
		strip.add_child(Kit.stat_pill(str(int(card.get("cost", 0))), "move", &"neutral", "move", k)); add_child(strip)
		if turns > 0: strip.add_child(Kit.stat_pill(str(turns), "turn" if turns == 1 else "turns", &"neutral", "turn", k))
		if gof > 0:
			var gn: int = int(card.get("guns", 0)); var gc: Color = Kit.colour(&"text" if gn > 0 else &"text_quiet"); var br: Container = _box(k, 5)
			br.set_meta("hover_role", "battery"); br.add_child(host.call("_legend_icon", "battery", gc) as Control if host != null and host.has_method("_legend_icon") else Control.new()); br.add_child(_lbl("%d/%d" % [gn, gof], 18, gc, k, GS.num())); br.add_child(_lbl("Can hit", 17, q, k)); add_child(br)
	else:
		var solid: bool = bool(card.get("solid", false)); var t0: String = str(card.get("title", "")); var hdr: Container = _box(k, 8); var strip: Container = _box(k, 6, true)
		var sw_s: String = "solid" if solid else ("dashed" if tk in ["rock", "hulk"] else ""); var col_s: String = str(card.get("swatch", "#9a948a"))
		hdr.add_child(host.call("_legend_swatch", col_s, sw_s) as Control if host != null and host.has_method("_legend_swatch") else ColorRect.new()); hdr.add_child(_lbl(t0 if t0 != "" else tk.capitalize(), 18, Kit.colour(&"text"), k, GS.sheet_medium())); add_child(hdr); add_child(strip)
		if solid: strip.add_child(_pair(host, "no_move", q, _lbl("Move", 17, q, k), k)); strip.add_child(_pair(host, "no_fire", q, _lbl("Line of fire", 17, q, k), k))
		elif tk == "neb": strip.add_child(_pair(host, "reticle", q, Kit.stat_pill("-15%", "hit into cover", &"neutral", "nebula", k), k))
		elif tk == "debris": strip.add_child(_pair(host, "reticle", q, Kit.stat_pill("-10%", "hit into cover", &"neutral", "breach", k), k))
		elif tk == "storm": strip.add_child(_pair(host, "storm_eye", Kit.colour(&"warn"), Kit.stat_pill("-10%", "aim", &"warn", "reticle", k), k)); strip.add_child(_pair(host, "hunter_clock", q, Kit.stat_pill("-10", "shield", &"shield", "shield", k), k))
		else:
			if bool(card.get("can_cross", false)) and int(card.get("over_cost", 0)) > 0: strip.add_child(Kit.stat_pill("+%d" % int(card.get("over_cost", 0)), "to cross", &"neutral", "move", k))
			strip.add_child(_pair(host, "no_move", q, _lbl("End move", 17, q, k), k)); strip.add_child(_pair(host, "no_fire", q, _lbl("Line of fire", 17, q, k), k))
	for n: Variant in (card.get("notes", []) as Array if card.get("notes") is Array else []):
		var txt: String = str(n).strip_edges()
		if txt == "": continue
		var nl: Label = Ord.label(txt, 17, k, q, GS.sheet_body(), true, maxf(1.0, max_w - 2.0) / maxf(k, 0.1)); nl.size_flags_horizontal = Control.SIZE_EXPAND_FILL; add_child(nl)
	if kind == "move" and card.get("prompts") is Array and not (card["prompts"] as Array).is_empty():
		var pf: Container = _box(k, 10, true); add_child(pf)
		for p: Variant in (card["prompts"] as Array):
			if not (p is Array) or (p as Array).size() < 2: continue
			var g: Container = _box(k, 4); var cap: PanelContainer = Kit.keycap(str((p as Array)[0]), k); var vl: Label = _lbl(str((p as Array)[1]), 17, q, k)
			cap.size_flags_vertical = Control.SIZE_SHRINK_CENTER; vl.size_flags_vertical = Control.SIZE_SHRINK_CENTER; g.add_child(cap); g.add_child(vl); pf.add_child(g)
	var want_w := 0.0
	for r: Node in get_children():
		if r is HFlowContainer: want_w = maxf(want_w, float(r.get_children().reduce(func(acc: float, c: Node) -> float: return acc + ((c as Control).get_combined_minimum_size().x + float((r as Control).get_theme_constant("h_separation")) if c is Control and (c as Control).visible else 0.0), -float((r as Control).get_theme_constant("h_separation")))))
		elif r is Control: want_w = maxf(want_w, (r as Control).get_combined_minimum_size().x)
	var w_px: float = ceilf(minf(max_w, want_w))
	for r: Node in get_children():
		if r is Control: (r as Control).size.x = w_px
		if r is Label and (r as Label).autowrap_mode != TextServer.AUTOWRAP_OFF: (r as Label).custom_minimum_size.y = ceilf(float(maxi(1, (r as Label).get_line_count()) * (r as Label).get_line_height() + maxi(0, (r as Label).get_line_count() - 1) * (r as Label).get_theme_constant("line_spacing")))
	custom_minimum_size = Vector2(w_px, 0.0); size = Vector2(w_px, 0.0); reset_size(); accessibility_description = " ".join(PackedStringArray(find_children("*", "Label", true, false).map(func(l: Node) -> String: return (l as Label).text))); return true
static func _lbl(t: String, sz: float, col: Color, k: float, f: Font = null) -> Label: return Ord.label(t, sz, k, col, f if f != null else GS.sheet_body(), false)
static func _box(k: float, sep: float, flow := false) -> Container:
	var b: Container = HFlowContainer.new() if flow else HBoxContainer.new(); b.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if flow: b.add_theme_constant_override("h_separation", Kit.px(sep, k)); b.add_theme_constant_override("v_separation", Kit.px(4, k)); b.size_flags_horizontal = Control.SIZE_EXPAND_FILL; return b
	b.add_theme_constant_override("separation", Kit.px(sep, k)); b.size_flags_vertical = Control.SIZE_SHRINK_CENTER; return b
static func _pair(host: Object, id: String, col: Color, right: Control, k: float) -> Container:
	if host != null and host.has_method("_legend_pair"): return host.call("_legend_pair", id, col, right) as Container
	var g: Container = _box(k, 4); g.add_child(right); return g
