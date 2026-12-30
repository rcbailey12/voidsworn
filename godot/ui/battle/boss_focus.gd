# Issue 5190 (P6-03, Slice M2): hover/focus-only Ninefold Maw regrowth badges.
extends Control
const Plate := preload("res://ui/battle/ship_plate.gd")
const Icons := preload("res://ui/battle/icons/keel_icons.gd")
const BADGE_R := 14.0
const ICON_PX := 18.0
const PEACH := Plate.REGEN_COL
const INK := Color(Plate.GS.INK, 0.94)
var badges: Array[Dictionary] = []
var _k := 1.0
func _init() -> void:
	name = &"BossFocus"; set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT); mouse_filter = Control.MOUSE_FILTER_IGNORE; focus_mode = Control.FOCUS_NONE; texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS; visible = false
func clear() -> void:
	if not badges.is_empty() or visible: badges.clear(); visible = false; queue_redraw()
static func active_recipients(watch: Dictionary, plan: Dictionary, host: Node) -> Array:
	if watch.is_empty() or plan.is_empty() or watch.get("kind") != &"command" or str(watch.get("icon", "")) != "repair": return []
	var bid := str(watch.get("unit", "")); var pt: Variant = plan.get("threat"); var kv: Variant = plan.get("kit")
	if bid.is_empty() or plan.get("kind") != &"boss" or str(plan.get("unit", "")) != bid or not (pt is Dictionary) or (pt as Dictionary) != watch or not (kv is Dictionary): return []
	var kit: Dictionary = kv; var rv: Variant = kit.get("recipients")
	if str(kit.get("unit", "")) != bid or str(kit.get("fac", "")) != "chorus" or str(kit.get("tpl", "")) != "b_boss" or kit.get("order") != &"restore" or not (rv is Array) or (rv as Array).is_empty(): return []
	if host != null:
		var bt: Variant = host.get(&"batches"); var cs: Variant = host.get(&"cine_saved"); var av: Variant = host.get(&"api")
		if bool(host.get(&"busy")) or bool(host.get(&"thinking")) or bool(host.get(&"_watch_hold")) or bool(host.get(&"ended")) or bool(host.get(&"bot")) or bool(host.get(&"showcase")) or (bt is Array and not (bt as Array).is_empty()) or (cs is Dictionary and not (cs as Dictionary).is_empty()) or (av is Object and str((av as Object).get(&"phase")) != "player"): return []
	return rv as Array
static func _anchor(rec: Dictionary, host: Node, plates: Dictionary) -> Vector2:
	var uid := str(rec.get("id", "")); if uid.is_empty(): return Vector2.INF
	var vv: Variant = host.get(&"views") if host != null else null; var bv: Variant = host.get(&"board") if host != null else null; var cv: Variant = host.get(&"cam") if host != null else null
	if not (vv is Dictionary or bv != null or cv != null or (host != null and host.get(&"api") != null)):
		var pv: Variant = plates.get(uid); var pt: Variant = (pv as Object).get(&"anchor") if pv is Object and is_instance_valid(pv) and bool((pv as Object).get(&"wanted")) else null
		return pt as Vector2 if pt is Vector2 and (pt as Vector2).is_finite() else Vector2.INF
	if not (bv is Object) or not is_instance_valid(bv) or not (bv as Object).has_method(&"hex_world") or not (cv is Camera3D) or not is_instance_valid(cv) or not (cv as Camera3D).is_inside_tree(): return Vector2.INF
	var sv_v: Variant = (vv as Dictionary).get(uid) if vv is Dictionary else null
	if vv is Dictionary and (not (sv_v is Object) or not is_instance_valid(sv_v) or bool((sv_v as Object).get(&"dead")) or not bool((sv_v as Object).get(&"visible"))): return Vector2.INF
	var vuv: Variant = host.get(&"VU"); var vr: Variant = (vuv as Dictionary).get(uid) if vuv is Dictionary and not (vuv as Dictionary).is_empty() else null
	if vuv is Dictionary and not (vuv as Dictionary).is_empty() and (not (vr is Dictionary) or bool((vr as Dictionary).get("dead", false)) or bool((vr as Dictionary).get("fled", false)) or bool((vr as Dictionary).get("squadron", false)) or str((vr as Dictionary).get("side", "")) != "enemy"): return Vector2.INF
	var sv_obj: Object = sv_v as Object if sv_v is Object else null; var wp: Variant = sv_obj.call(&"visual_position") if sv_obj != null and sv_obj.has_method(&"visual_position") and sv_obj.get(&"u") is Dictionary and not (sv_obj.get(&"u") as Dictionary).is_empty() else null
	if wp == null:
		var fv: Variant = rec.get("foot"); if not (fv is Array) or (fv as Array).is_empty(): return Vector2.INF
		var sum := Vector3.ZERO
		for c2: Variant in fv as Array:
			if not (c2 is Dictionary) or not (c2 as Dictionary).has("q") or not (c2 as Dictionary).has("r"): return Vector2.INF
			var hv: Variant = (bv as Object).call(&"hex_world", float((c2 as Dictionary)["q"]), float((c2 as Dictionary)["r"])); if not (hv is Vector3): return Vector2.INF
			sum += hv as Vector3
		wp = sum / float((fv as Array).size())
	if not (wp is Vector3): return Vector2.INF
	var sp: Variant = host.call(&"_screen_at", wp as Vector3) if host.has_method(&"_screen_at") else (Vector2.INF if (cv as Camera3D).is_position_behind(wp as Vector3) else (cv as Camera3D).unproject_position(wp as Vector3)); return sp as Vector2 if sp is Vector2 else Vector2.INF
func sync(watch: Dictionary, plan: Dictionary, host: Node, plates_root: Control, blockers: Array, view_size: Vector2, ui_scale: float) -> void:
	var recs: Array = active_recipients(watch, plan, host); if recs.is_empty(): clear(); return
	var pmap: Dictionary = {}; var plate_r: Dictionary = {}; var hull_r: Dictionary = {}; var avoid: Array[Rect2] = []
	for bv: Variant in blockers:
		if bv is Rect2 and (bv as Rect2).has_area(): avoid.append(bv as Rect2)
	if plates_root != null and is_instance_valid(plates_root) and plates_root.get(&"plates") is Dictionary:
		pmap = plates_root.get(&"plates") as Dictionary
		for key: Variant in pmap:
			var pv: Variant = pmap[key]; if not (pv is Control) or not is_instance_valid(pv): continue
			var pc := pv as Control; var hr: Variant = pc.get(&"avoid")
			if pc.visible and pc.is_visible_in_tree(): avoid.append(pc.get_global_rect()); plate_r[key] = pc.get_global_rect()
			if bool(pc.get(&"wanted")) and hr is Rect2 and (hr as Rect2).has_area(): avoid.append(hr as Rect2); hull_r[key] = hr as Rect2
	var r := roundf(BADGE_R * ui_scale); var sz := Vector2(r * 2.0, r * 2.0); var gap := maxf(4.0, roundf(4.0 * ui_scale)); var pad := maxf(1.5, floorf(2.0 * ui_scale))
	var bounds := Rect2(Vector2.ONE * gap, view_size - Vector2.ONE * gap * 2.0); if not bounds.has_area(): clear(); return
	var next: Array[Dictionary] = []
	for rv: Variant in recs:
		if not (rv is Dictionary): clear(); return
		var rec: Dictionary = rv; var uid := str(rec.get("id", "")); var anchor := _anchor(rec, host, pmap); if not anchor.is_finite(): clear(); return
		var pr: Rect2 = plate_r.get(uid, Rect2()) as Rect2; var hr2: Rect2 = hull_r.get(uid, Rect2()) as Rect2; if not pr.has_area() and not Rect2(Vector2.ZERO, view_size).has_point(anchor): clear(); return
		var ys := (pr.get_center().y - r if pr.size.y >= sz.y else (pr.end.y - sz.y if pr.get_center().y <= anchor.y else pr.position.y)) if pr.has_area() else 0.0; var kp := hr2 if hr2.has_area() else Rect2(anchor, Vector2.ZERO); var box := pr if pr.has_area() else kp; var seat := Rect2()
		for pos: Vector2 in ([Vector2(pr.end.x + gap, ys), Vector2(pr.get_center().x - r, pr.end.y + gap), Vector2(pr.get_center().x - r, pr.position.y - sz.y - gap), Vector2(pr.position.x - sz.x - gap, ys)] if pr.has_area() else [Vector2(anchor.x - r, kp.position.y - sz.y - gap), Vector2(anchor.x - r, kp.end.y + gap), Vector2(kp.end.x + gap, anchor.y - r), Vector2(kp.position.x - sz.x - gap, anchor.y - r)]) + [Vector2(box.end.x + gap, box.position.y - sz.y - gap), Vector2(box.position.x - sz.x - gap, box.position.y - sz.y - gap), Vector2(box.end.x + gap, box.end.y + gap), Vector2(box.position.x - sz.x - gap, box.end.y + gap)]:
			var cand := Rect2(pos.round(), sz); var probe := cand.grow(pad)
			if bounds.encloses(cand) and not avoid.any(func(o: Rect2) -> bool: return probe.intersects(o)): seat = cand; break
		if not seat.has_area(): clear(); return
		avoid.append(seat); next.append({"id": uid, "rect": seat, "center": seat.get_center(), "heal": int(rec.get("heal", 0)), "kind": rec.get("kind", &"capital")})
	var dirty := next != badges or not is_equal_approx(_k, ui_scale) or not visible; badges = next; _k = ui_scale; visible = true; if dirty: queue_redraw()
func _draw() -> void:
	if badges.is_empty(): return
	var r := roundf(BADGE_R * _k); var rim := maxf(1.5, 2.0 * _k); var isz := roundf(ICON_PX * _k); var half := Vector2(isz, isz) * 0.5; var cross: Texture2D = Icons.glyph("repair", true)
	for b: Dictionary in badges:
		var c := b["center"] as Vector2; draw_circle(c, r, INK, true, -1.0, true); draw_arc(c, r - rim * 0.5, 0.0, TAU, 36, PEACH, rim, true); draw_texture_rect(cross, Rect2((c - half).round(), Vector2(isz, isz)), false, PEACH)
