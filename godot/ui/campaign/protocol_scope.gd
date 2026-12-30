extends RefCounted
## Issue 5205 (P2-07): passive ordered hull silhouette strip for ordinary protocol cards.

const T3 := preload("res://ui/theme/t3_kit.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const Icons := preload("res://ui/battle/icons/keel_icons.gd")
const DEFAULT_MAX_W := 410.0

static func build(k: float, rec: Dictionary, meta: Dictionary) -> Control:
	var ships_v: Variant = rec.get("ships", [])
	if not (ships_v is Array): return null
	var ships: Array = ships_v
	if ships.size() < 2 or ships.size() > 6: return null
	var seen_uid: Dictionary = {}; var code_fit: Dictionary = {}
	var rows: Array[Dictionary] = []; var texes: Array[Texture2D] = []
	var names := PackedStringArray(); var mask := ""
	for row_v: Variant in ships:
		if not (row_v is Dictionary): return null
		var row: Dictionary = row_v
		var uid: String = str(row.get("uid", "")); var code: String = str(row.get("code", ""))
		var sname: String = str(row.get("name", "")); var ok: bool = bool(row.get("eligible", false))
		if uid == "" or seen_uid.has(uid) or code == "": return null
		var tex: Texture2D = Kit.silhouette(code)
		if tex == null or (code_fit.has(code) and bool(code_fit[code]) != ok): return null
		seen_uid[uid] = true; code_fit[code] = ok
		rows.append({"uid": uid, "tpl": str(row.get("tpl", "")), "code": code, "name": sname, "eligible": ok})
		texes.append(tex); mask += "1" if ok else "0"
		if ok: names.append(sname)
	var hits: int = names.size(); var want: int = int(rec.get("count", -1)); var mc: String = str(meta.get("count", ""))
	if hits <= 0 or hits != want or (mc != "" and (not mc.is_valid_int() or int(mc) != hits)) or (bool(rec.get("all_ships", false)) and hits != rows.size()): return null
	var sil_w: int = T3.px(36.0, k); var sil_h: int = T3.px(18.0, k); var chk_s: int = T3.px(12.0, k)
	var igap: int = T3.px(2.0, k); var sgap: int = T3.px(6.0, k); var px_h: int = T3.px(8.0, k); var px_v: int = T3.px(4.0, k)
	var slot_w: int = sil_w + igap + chk_s
	var strip_w: float = float(rows.size() * slot_w + maxi(0, rows.size() - 1) * sgap + px_h * 2)
	var limit_w: float = float(T3.px(float(rec.get("max_w", DEFAULT_MAX_W)), k))
	if strip_w > limit_w: return null
	var solo: String = names[0] if hits == 1 else ""; var font: Font = GS.sheet_medium(); var fpx: int = Kit.role_px("hint", k)
	var solo_gap: int = T3.px(10.0, k); var name_w: float = font.get_string_size(solo, HORIZONTAL_ALIGNMENT_LEFT, -1, fpx).x if solo != "" else 0.0
	var beside: bool = solo != "" and strip_w + float(solo_gap) + name_w + 2.0 <= limit_w
	if solo != "" and not beside and not Kit.text_issue(solo, "Modals", "fleet fit", font, fpx, limit_w).is_empty(): return null
	var recess: PanelContainer = T3.recess(PanelContainer.new(), k)
	recess.name = "ProtocolRecess"; recess.mouse_filter = Control.MOUSE_FILTER_IGNORE; recess.focus_mode = Control.FOCUS_NONE
	recess.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN; recess.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var sb: StyleBox = recess.get_theme_stylebox("panel")
	sb.content_margin_left = float(px_h); sb.content_margin_right = float(px_h); sb.content_margin_top = float(px_v); sb.content_margin_bottom = float(px_v)
	var slots := HBoxContainer.new()
	slots.name = "ProtocolSlots"; slots.mouse_filter = Control.MOUSE_FILTER_IGNORE; slots.add_theme_constant_override("separation", sgap); recess.add_child(slots)
	for i: int in rows.size():
		var e: Dictionary = rows[i]; var ok: bool = bool(e["eligible"]); var slot := HBoxContainer.new()
		slot.name = "RecipientSlot%d" % i; slot.mouse_filter = Control.MOUSE_FILTER_IGNORE; slot.focus_mode = Control.FOCUS_NONE
		slot.custom_minimum_size = Vector2(float(slot_w), float(T3.px(20.0, k))); slot.add_theme_constant_override("separation", igap)
		slot.set_meta("ship_uid", str(e["uid"])); slot.set_meta("ship_tpl", str(e["tpl"])); slot.set_meta("ship_code", str(e["code"])); slot.set_meta("ship_name", str(e["name"])); slot.set_meta("eligible", ok)
		slot.add_child(_icon("RecipientHull", texes[i], Vector2(float(sil_w), float(sil_h)), T3.colour(&"text") if ok else Color(T3.colour(&"text_dim"), 0.32)))
		if ok: slot.add_child(_icon("RecipientCheck", Icons.glyph("check", true), Vector2(float(chk_s), float(chk_s)), T3.colour(&"good")))
		else:
			var pad := Control.new(); pad.mouse_filter = Control.MOUSE_FILTER_IGNORE; pad.custom_minimum_size = Vector2(float(chk_s), float(chk_s)); slot.add_child(pad)
		slots.add_child(slot)
	var out: Control = recess
	if solo != "":
		var wrap: BoxContainer = HBoxContainer.new() if beside else VBoxContainer.new()
		wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE; wrap.focus_mode = Control.FOCUS_NONE; wrap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		wrap.add_theme_constant_override("separation", solo_gap if beside else T3.px(4.0, k)); wrap.add_child(recess)
		var lbl_name: Label = Kit.role_label(solo, "Modals", "fleet fit", k, T3.colour(&"text_quiet"), font, "hint"); lbl_name.name = "ProtocolSoloName"; lbl_name.focus_mode = Control.FOCUS_NONE
		if beside: lbl_name.autowrap_mode = TextServer.AUTOWRAP_OFF; lbl_name.custom_minimum_size.x = ceilf(name_w) + 2.0; lbl_name.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN; lbl_name.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		else: lbl_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		wrap.add_child(lbl_name); out = wrap
	out.name = "RewardWho"; out.set_meta("protocol_scope", true); out.set_meta("recipient_names", names); out.set_meta("recipient_mask", mask); return out

static func _icon(id: String, tex: Texture2D, sz: Vector2, col: Color) -> TextureRect:
	var t := TextureRect.new(); t.name = id; t.texture = tex; t.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS; t.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	t.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED; t.custom_minimum_size = sz; t.size_flags_vertical = Control.SIZE_SHRINK_CENTER; t.mouse_filter = Control.MOUSE_FILTER_IGNORE; t.modulate = col; return t
