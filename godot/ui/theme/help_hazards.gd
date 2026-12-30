extends RefCounted
# Issue 5181 (P2-04 Slice B, Visual Field Manual 2A): offline lower Field Manual diagrams (Daybreak blast and terrain).
const Rules := preload("res://rules/rules.gd")
const RR := preload("res://ui/theme/rules_reference.gd")
const Watch := preload("res://ui/battle/threat_watch.gd")
const DeckParts := preload("res://ui/battle/deck_parts.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const UiF2 := preload("res://ui/theme/ui_f2_theme.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const Icons := preload("res://ui/battle/icons/keel_icons.gd")
const CAPTION_B1 := "The blue outline clears this blast."
const CAPTION_B2 := "Storms drain up to 10 shield."
const CFG := {"foe": "V1b_r_23", "ship": "H10_23", "shooter": "daybreak_ex", "center": Vector2i(6, 6), "ship_pos": Vector2i(7, 6), "clear": Vector2i(8, 6)}
const EDGE_DIRS := [Vector2i(1, -1), Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 1), Vector2i(-1, 0), Vector2i(0, -1)]
const COLORS := {"blast": Color(1.0, 0.82, 0.45, 0.9), "blast_fill": Color(1.0, 0.7, 0.3, 0.24), "direct": Color(0.85, 0.32, 0.14, 0.38), "ghost": Color(0.6, 0.85, 1.0, 1.0), "neb": Color(0.93, 0.55, 0.65, 0.85), "storm": Color(0.18, 0.56, 0.96, 1.0), "foe": Color(0.75, 0.58, 1.0, 1.0)}
static func example_lock() -> Dictionary: return {"shooter": str(CFG["shooter"]), "due_round": 2, "center": {"q": 6, "r": 6}}
static func example_shooter(r: RefCounted) -> Dictionary: return {"id": str(CFG["shooter"]), "side": "enemy", "q": 12.0, "r": 6.0, "facing": 3, "cls": str(r.HULLS["ascendant"]["cls"]), "fac": str(r.HULLS["ascendant"]["fac"]), "ab": str(r.HULLS["ascendant"]["ab"]), "boss": true, "dead": false, "fled": false}
static func example_ship(r: RefCounted, q := 7, r_ax := 6, f := 0) -> Dictionary: return {"id": "meridian_ex", "side": "player", "q": float(q), "r": float(r_ax), "facing": f, "cls": str(r.HULLS["h_dominion"]["cls"]), "fac": str(r.HULLS["h_dominion"]["fac"])}
static func blast_zone(r: RefCounted, pose: Dictionary, shot: Dictionary, shooter: Dictionary) -> String:
	if r == null or not Watch.valid_blast(shot): return ""
	if str(shooter.get("id", "")) != str(shot.get("shooter", "")) or bool(shooter.get("dead", false)) or bool(shooter.get("fled", false)): return ""
	return Watch.blast_zone(r, pose, shot)
static func cluster_cells(r: RefCounted, center: Vector2i = Vector2i(6, 6)) -> Array:
	if r == null: return []
	var out: Array = [center]
	for d: Array in (r.DIRS as Array): out.append(center + Vector2i(int(d[0]), int(d[1])))
	return out
static func outer_edges(cells: Array) -> Array:
	var out: Array = []
	for cell: Vector2i in cells:
		for i in 6:
			if not cells.has(cell + (EDGE_DIRS[i] as Vector2i)): out.append({"cell": cell, "edge": i})
	return out
static func probe_unit(id: String, side: String, q: int, r_ax: int, f: int, cls: String, fac: String, shp := 20.0, sh_max := 34.0, regen := 0.0, fx: Dictionary = {}, is_sq := false, dead := false, tree_off := false) -> Dictionary: return {"id": id, "name": id, "side": side, "q": float(q), "r": float(r_ax), "facing": f, "cls": cls, "fac": fac, "hp": 240.0, "maxHp": 240.0, "shp": shp, "shMax": sh_max, "regen": regen, "speed": 3, "turns": 1, "ev": 0, "aim": 0, "hexMoved": 1, "abCd": 0, "weapons": [], "st": {"engine": 0, "shieldOff": 0, "fire": 0}, "fx": fx.duplicate(true), "isSq": is_sq, "dead": dead, "treeOff": tree_off}
static func _probe(r: RefCounted, terrain: Dictionary, units: Array, extra: Dictionary = {}) -> RefCounted:
	var p: RefCounted = Rules.new(); p._bind_tables(r.TB); p.events_on = true; p.B = {"terrain": terrain, "round": 1, "units": units, "over": false}.merged(extra, true); return p
static func hit_delta(r: RefCounted, terrain: Dictionary, u: Dictionary, t: Dictionary, extra: Dictionary = {}) -> int:
	if r == null: return 0
	var w: Dictionary = {"k": "battery", "acc": 65.0, "opt": 6.0, "fall": 0.0}; var p0: RefCounted = _probe(r, {}, [u, t], extra); var p1: RefCounted = _probe(r, terrain, [u, t], extra); return int(roundf(float(p1.hitChance(u, w, t)) - float(p0.hitChance(u, w, t))))
static func storm_tick(r: RefCounted, terrain: Dictionary, u: Dictionary, side := "player", extra: Dictionary = {}) -> Dictionary:
	if r == null: return {}
	var pu: Dictionary = u.duplicate(true); var p: RefCounted = _probe(r, terrain, [pu], extra); var before: float = float(pu["shp"]); p.startSideTurn(side); var ticks: int = 0; var drained: float = 0.0
	for ev in (p.events as Array):
		if ev is Dictionary and str((ev as Dictionary).get("t", "")) == "tick" and str((ev as Dictionary).get("kind", "")) == "storm": ticks += 1
	for ce in ((p.B as Dictionary).get("combat_events", []) as Array):
		if ce is Dictionary and str((ce as Dictionary).get("hazard_name", "")) == "Ion storm": drained += float((ce as Dictionary).get("shield_applied", 0.0))
	return {"before": before, "after": float(pu["shp"]), "drained": drained, "ticks": ticks}
static func lower_model(r: RefCounted = null) -> Dictionary:
	var rr: RefCounted = r if r != null else RR.rules()
	if rr == null: return {}
	var ctr: Vector2i = CFG["center"] as Vector2i; var sp: Vector2i = CFG["ship_pos"] as Vector2i; var cp: Vector2i = CFG["clear"] as Vector2i; var shot: Dictionary = example_lock(); var shooter: Dictionary = example_shooter(rr); var ship: Dictionary = example_ship(rr, sp.x, sp.y, 0); var clr: Dictionary = example_ship(rr, cp.x, cp.y, 0); var cells: Array = cluster_cells(rr, ctr); var edges: Array = outer_edges(cells); var zones: Dictionary = {}
	for c: Vector2i in cells: zones[c] = blast_zone(rr, {"q": float(c.x), "r": float(c.y)}, shot, shooter)
	var foe_u: Dictionary = probe_unit("foe", "enemy", 2, 6, 0, str(shooter["cls"]), str(shooter["fac"])); var ship_u: Dictionary = probe_unit("ship", "player", 7, 6, 0, str(ship["cls"]), str(ship["fac"])); var neb_pp: int = absi(hit_delta(rr, {rr.hkey(7, 6): "neb"}, foe_u, ship_u)); var st_pp: int = absi(hit_delta(rr, {rr.hkey(7, 6): "storm"}, ship_u, foe_u)); var st_res: Dictionary = storm_tick(rr, {rr.hkey(7, 6): "storm"}, ship_u)
	return {"captions": {"B1": CAPTION_B1, "B2": CAPTION_B2}, "blast": {"lock": shot, "shooter": shooter, "ship_code": str(CFG["ship"]), "shooter_code": str(CFG["foe"]), "ship_zone": blast_zone(rr, ship, shot, shooter), "clear_zone": blast_zone(rr, clr, shot, shooter), "cells": cells, "zones": zones, "outer_edges": edges}, "terrain": {"nebula_pp": neb_pp, "storm_pp": st_pp, "storm_drain": int(roundf(float(st_res["drained"]))), "icons": ["nebula", "storm_eye", "reticle", "hunter_clock", "shield"]}}
static func _top_hull(code: String) -> Texture2D:
	var p: String = Icons.DIR + "ships_top/" + code + ".png"; var loaded: Variant = ResourceLoader.load(p) if ResourceLoader.exists(p, "Texture2D") else null
	if loaded is Texture2D: return loaded as Texture2D
	var img := Image.new(); return ImageTexture.create_from_image(img) if FileAccess.file_exists(p) and img.load_png_from_buffer(FileAccess.get_file_as_bytes(p)) == OK and not img.is_empty() else null
static func _draw_hull(ci: Control, tex: Texture2D, ctr: Vector2, w_px: float, col: Color, k: float, flip := false) -> void:
	if tex == null or tex.get_width() <= 0: T3.draw_hull_pip(ci, ctr, Vector2.LEFT if flip else Vector2.RIGHT, w_px / maxf(k, 0.1), col, k); return
	var ext: Vector2 = tex.get_size() * (w_px / float(tex.get_width()))
	if flip: ci.draw_set_transform(ctr, PI); ci.draw_texture_rect(tex, Rect2((-ext * 0.5).round(), ext.round()), false, col); ci.draw_set_transform(Vector2.ZERO)
	else: ci.draw_texture_rect(tex, Rect2((ctr - ext * 0.5).round(), ext.round()), false, col)
static func draw_blast_mark(ci: CanvasItem, center: Vector2, r: float, zone: String, col: Color, w: float) -> void:
	var c: Vector2 = center - (Vector2.ZERO if zone == "DIRECT" else Vector2(r * 0.78, 0.0))
	if zone == "DIRECT":
		ci.draw_arc(c, r * 0.69, 0.0, TAU, 32, col, w, true)
		for d: Vector2 in [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]: ci.draw_line(c + d * r * 0.52, c + d * r, col, w, true)
	else:
		for rad: float in [0.64, 1.13, 1.62]: ci.draw_arc(c, r * rad, -0.66, 0.66, 16, col, w, true)
	ci.draw_circle(c, r * 0.22, col, true, -1.0, true)
static func _hex_pos(o: Vector2, c: Vector2i, r: float) -> Vector2: return o + Vector2(sqrt(3.0) * r * (float(c.x - 6) + float(c.y - 6) * 0.5), 1.5 * r * float(c.y - 6))
static func _draw_blast(ci: Control, bm: Dictionary, ship_tex: Texture2D, k: float) -> void:
	if ci.size.x < 4.0 or ci.size.y < 4.0: return
	var ctr: Vector2i = CFG["center"] as Vector2i; var sp: Vector2i = CFG["ship_pos"] as Vector2i; var cp: Vector2i = CFG["clear"] as Vector2i; var hr: float = minf((ci.size.x - 10.0 * k) / 7.1, (ci.size.y - 10.0 * k) / 5.2); var hw: float = sqrt(3.0) * hr; var o: Vector2 = Vector2(ci.size.x * 0.5 - 0.5 * hw, ci.size.y * 0.5); var bc: Color = COLORS["blast"] as Color; var gc: Color = COLORS["ghost"] as Color; var brt: Color = bc.lightened(0.45); var mw: float = maxf(1.2, 1.5 * k)
	for cell: Vector2i in (bm["cells"] as Array):
		var hx: PackedVector2Array = DeckParts.hexagon(_hex_pos(o, cell, hr), hr * 0.96); ci.draw_colored_polygon(hx, (COLORS["direct"] if cell == ctr else COLORS["blast_fill"]) as Color); ci.draw_polyline(hx + PackedVector2Array([hx[0]]), bc, maxf(1.0, 1.3 * k), true)
	var p_ctr: Vector2 = _hex_pos(o, ctr, hr); var p_sh: Vector2 = _hex_pos(o, sp, hr); var p_cl: Vector2 = _hex_pos(o, cp, hr); var cin: PackedVector2Array = DeckParts.hexagon(p_ctr, hr * 0.80); ci.draw_polyline(cin + PackedVector2Array([cin[0]]), brt, maxf(1.0, 1.4 * k), true)
	for ed: Dictionary in (bm["outer_edges"] as Array):
		var hi: PackedVector2Array = DeckParts.hexagon(_hex_pos(o, ed["cell"] as Vector2i, hr), hr * 0.82); var ei: int = int(ed["edge"]); var a: Vector2 = hi[ei]; var b: Vector2 = hi[(ei + 1) % 6]; ci.draw_line(a.lerp(b, 0.07), a.lerp(b, 0.39), brt, maxf(1.0, 1.3 * k), true); ci.draw_line(a.lerp(b, 0.61), a.lerp(b, 0.93), brt, maxf(1.0, 1.3 * k), true)
	T3.draw_hatch_poly(ci, DeckParts.hexagon(p_sh, hr * 0.94), Color(bc, 0.55), k, 5.5, 1.3); var hcl: PackedVector2Array = DeckParts.hexagon(p_cl, hr * 0.96); ci.draw_colored_polygon(hcl, Color(gc, 0.16)); ci.draw_polyline(hcl + PackedVector2Array([hcl[0]]), gc, maxf(1.0, 1.5 * k), true); T3.draw_hull_pip(ci, p_cl, Vector2.RIGHT, (hw * 0.72) / maxf(k, 0.1), gc, k, true); var _mv: Vector2 = T3.draw_vector(ci, Vector2(p_sh.x, p_sh.y - hr * 1.12), Vector2(p_cl.x, p_cl.y - hr * 1.12), gc, k, 0.0, 1.0, false, true); draw_blast_mark(ci, p_ctr, hr * 0.42, "DIRECT", brt, mw)
	for cell: Vector2i in (bm["cells"] as Array):
		if cell != ctr and cell != sp: draw_blast_mark(ci, _hex_pos(o, cell, hr), hr * 0.36, "SPLASH", bc, mw)
	_draw_hull(ci, ship_tex, p_sh, hw * 0.76, T3.colour(&"hull"), k, false); var lpts := PackedVector2Array([p_sh + Vector2(0.0, hr * 0.42), p_sh + Vector2(0.0, hr * 1.16), p_sh + Vector2(hr * 0.52, hr * 1.62), p_sh + Vector2(hr * 1.08, hr * 1.62)]); ci.draw_circle(lpts[0], 2.2 * k, bc, true, -1.0, true); ci.draw_polyline(lpts, bc, maxf(1.0, 1.2 * k), true); draw_blast_mark(ci, lpts[3] + Vector2(hr * 0.42, 0.0), hr * 0.36, "SPLASH", bc, mw)
static func _draw_terrain(ci: Control, is_storm: bool, foe_tex: Texture2D, ship_tex: Texture2D, k: float) -> void:
	if ci.size.x < 4.0 or ci.size.y < 4.0: return
	var w: float = ci.size.x; var h: float = ci.size.y; var pf: Vector2 = Vector2(w * 0.20, h * 0.55); var ph: Vector2 = Vector2(w * 0.72, h * 0.52); var hr: float = minf(w * 0.25, h * 0.45); var tc: Color = (COLORS["storm"] if is_storm else COLORS["neb"]) as Color; var fc: Color = COLORS["foe"] as Color; var hx: PackedVector2Array = DeckParts.hexagon(ph, hr); ci.draw_colored_polygon(hx, Color(tc, 0.24)); ci.draw_polyline(hx + PackedVector2Array([hx[0]]), tc, maxf(1.2, 1.7 * k), true)
	if is_storm:
		var gc: Color = Color(COLORS["ghost"] as Color, 0.85); ci.draw_polyline(PackedVector2Array([ph + Vector2(-hr * 0.55, -hr * 0.42), ph + Vector2(-hr * 0.12, -hr * 0.26), ph + Vector2(hr * 0.15, -hr * 0.50), ph + Vector2(hr * 0.55, -hr * 0.30)]), gc, maxf(1.0, 1.3 * k), true); ci.draw_polyline(PackedVector2Array([ph + Vector2(-hr * 0.48, hr * 0.34), ph + Vector2(0.0, hr * 0.48), ph + Vector2(hr * 0.48, hr * 0.26)]), gc, maxf(1.0, 1.3 * k), true)
	else: T3.draw_brackets(ci, Rect2(ph - Vector2(hr * 0.62, hr * 0.44), Vector2(hr * 1.24, hr * 0.88)), T3.colour(&"text"), k, 6.0)
	T3.draw_diamond(ci, pf + Vector2(0.0, -h * 0.28), 3.0 * k, fc, k, true); _draw_hull(ci, foe_tex, pf, minf(w * 0.26, h * 0.58), fc, k, false); _draw_hull(ci, ship_tex, ph, hr * 1.32, T3.colour(&"hull"), k, true); var a: Vector2 = pf + Vector2(hr * 0.64, 0.0); var b: Vector2 = ph - Vector2(hr * 0.78, 0.0); var _sh: Vector2 = T3.draw_vector(ci, b if is_storm else a, a if is_storm else b, T3.colour(&"warn") if is_storm else T3.colour(&"danger"), k, 0.0, 1.0, false, true)
static func _box(vert: bool, sep: float, k: float, expand := true) -> BoxContainer:
	var b := BoxContainer.new(); b.vertical = vert; b.add_theme_constant_override("separation", Kit.px(sep, k)); b.size_flags_horizontal = Control.SIZE_EXPAND_FILL if expand else Control.SIZE_SHRINK_BEGIN; return b
static func _icon(id: String, col: Color, k: float) -> TextureRect:
	var ir := TextureRect.new(); ir.texture = Icons.glyph(id, true); ir.expand_mode = TextureRect.EXPAND_IGNORE_SIZE; ir.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED; ir.custom_minimum_size = Vector2(float(Kit.px(20.0, k)), float(Kit.px(20.0, k))); ir.self_modulate = col; ir.size_flags_vertical = Control.SIZE_SHRINK_CENTER; ir.set_meta("help_icon", id); return ir
static func _caption(parent: Control, text: String, key: String, k: float) -> Label:
	var l: Label = Kit.role_label(text, "Help", "label", k, GS.TEXT, Kit.medium_font()); l.custom_minimum_size = Vector2(0.0, float(Kit.px(26.0, k))); l.size_flags_horizontal = Control.SIZE_EXPAND_FILL; l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER; l.clip_text = false; l.set_meta("help_caption", key); parent.add_child(l); return l
static func _draw_legend(ci: Control, zone: String, k: float) -> void: draw_blast_mark(ci, ci.size * 0.5, minf(ci.size.x, ci.size.y) * 0.44, zone, COLORS["blast"] as Color, maxf(1.2, 1.5 * k))
static func build_lower(root: Control, k: float, r: RefCounted = null) -> GridContainer:
	var m: Dictionary = lower_model(r)
	if m.is_empty(): return null
	var foe_tex: Texture2D = _top_hull(str(CFG["foe"])); var ship_tex: Texture2D = _top_hull(str(CFG["ship"])); var tr: Dictionary = m["terrain"] as Dictionary; root.add_child(T3.section_head("Blast and terrain", k)); var p := PanelContainer.new(); p.size_flags_horizontal = Control.SIZE_EXPAND_FILL; UiF2.recess(p, k, 12.0, 10.0)
	var g := GridContainer.new(); g.columns = 2; g.size_flags_horizontal = Control.SIZE_EXPAND_FILL; g.add_theme_constant_override("h_separation", Kit.px(10.0, k)); g.add_theme_constant_override("v_separation", Kit.px(8.0, k)); p.add_child(g); root.add_child(p)
	var b1: BoxContainer = _box(true, 6.0, k); b1.add_child(Kit.role_label("Spinal cannon", "Help", "label", k, GS.TEXT2, Kit.medium_font())); var art1 := Control.new(); art1.custom_minimum_size = Vector2(float(Kit.px(210.0, k)), float(Kit.px(146.0, k))); art1.size_flags_horizontal = Control.SIZE_EXPAND_FILL; art1.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS; art1.set_meta("help_diagram", "blast"); art1.draw.connect(_draw_blast.bind(art1, m["blast"], ship_tex, k)); b1.add_child(art1); var leg: BoxContainer = _box(false, 12.0, k, false); leg.alignment = BoxContainer.ALIGNMENT_CENTER
	for z: String in ["DIRECT", "SPLASH"]:
		var item: BoxContainer = _box(false, 6.0, k, false); var mk := Control.new(); mk.custom_minimum_size = Vector2(float(Kit.px(18.0, k)), float(Kit.px(18.0, k))); mk.size_flags_vertical = Control.SIZE_SHRINK_CENTER; mk.draw.connect(_draw_legend.bind(mk, z, k)); var zl: Label = Kit.role_label(z, "Help", "key", k, GS.TEXT, Kit.mono_font()); zl.autowrap_mode = TextServer.AUTOWRAP_OFF; item.add_child(mk); item.add_child(zl); leg.add_child(item)
	b1.add_child(leg); var cap_b1: Label = _caption(b1, CAPTION_B1, "B1", k); g.add_child(b1); var b2: BoxContainer = _box(true, 6.0, k); var fbs: Array = (root.get_meta("help_fact_boxes", []) as Array).duplicate()
	for is_st: bool in [false, true]:
		var hd: BoxContainer = _box(false, 6.0, k, false); var hl: Label = Kit.role_label("Ion storm" if is_st else "Nebula", "Help", "label", k, GS.TEXT2, Kit.medium_font()); hl.autowrap_mode = TextServer.AUTOWRAP_OFF; hd.add_child(_icon("storm_eye" if is_st else "nebula", (COLORS["ghost"] if is_st else COLORS["neb"]) as Color, k)); hd.add_child(hl); b2.add_child(hd)
		var bd: BoxContainer = _box(false, 10.0, k); var ta := Control.new(); ta.custom_minimum_size = Vector2(float(Kit.px(136.0, k)), float(Kit.px(72.0 if is_st else 64.0, k))); ta.size_flags_horizontal = Control.SIZE_EXPAND_FILL; ta.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS; ta.set_meta("help_diagram", "storm" if is_st else "nebula"); ta.draw.connect(_draw_terrain.bind(ta, is_st, foe_tex, ship_tex, k)); bd.add_child(ta)
		var fc: BoxContainer = _box(true, 6.0, k, false); fc.size_flags_vertical = Control.SIZE_SHRINK_CENTER; fc.add_child(T3.stat_pill("-%d%%" % int(tr["storm_pp" if is_st else "nebula_pp"]), "HIT", &"bad", "reticle", k))
		if is_st:
			var sr: BoxContainer = _box(false, 6.0, k, false); sr.set_meta("help_storm_shield_row", true); sr.add_child(_icon("hunter_clock", T3.colour(&"shield"), k)); sr.add_child(T3.stat_pill("-%d" % int(tr["storm_drain"]), "SHIELD", &"shield", "shield", k)); fc.add_child(sr)
		bd.add_child(fc); b2.add_child(bd); fbs.append(bd)
	var cap_b2: Label = _caption(b2, CAPTION_B2, "B2", k); g.add_child(b2); var caps: Array = (root.get_meta("help_captions", []) as Array).duplicate(); caps.append_array([cap_b1, cap_b2]); root.set_meta("help_fact_boxes", fbs); root.set_meta("help_captions", caps); root.set_meta("help_lower", g); return g
