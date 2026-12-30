extends RefCounted
# P1-06 Hold fast (Option 1A FOUR HOOKS): four camera-aligned corner hooks (Brace) and two open tabs (Cover) on board.
const LINE_STYLE := preload("res://render/line_style.gd")
const SILHOUETTE := preload("res://render/ship_silhouette.gd")
const FACTION_IDS := preload("res://rules/faction_ids.gd")
const CORNERS := [[Vector2(1.0, -1.0), Vector2(-1.0, 1.0)], [Vector2(-1.0, -1.0), Vector2(1.0, -1.0), Vector2(-1.0, 1.0), Vector2(1.0, 1.0)]]
const NON_SHIP_CLS := ["squadron", "station", "relay", "beacon", "hulk", "asteroid", "planet"]
var _state: Dictionary = {}
var _nodes: Dictionary = {}
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE: _wipe(_nodes, _state, true)
static func _wipe(nodes: Variant, state: Variant, exiting: bool) -> void:
	if nodes is Dictionary:
		for row_v in (nodes as Dictionary).values(): SILHOUETTE._free_proxy((row_v as Dictionary).get("mi") if row_v is Dictionary else null, exiting)
		(nodes as Dictionary).clear()
	if state is Dictionary: (state as Dictionary).clear()
func clear() -> void: _wipe(_nodes, _state, false)
func _hide(id: String) -> void:
	if _nodes.has(id) and is_instance_valid((_nodes[id] as Dictionary).get("mi")): ((_nodes[id] as Dictionary)["mi"] as MeshInstance3D).visible = false
func drop(id: String) -> void:
	if _nodes.has(id): SILHOUETTE._free_proxy((_nodes[id] as Dictionary).get("mi"), false); _nodes.erase(id)
	_state.erase(id)
	for ov in _state:
		var st: Dictionary = _state[ov]; var os := str(ov)
		if str(st["covered"]) == id:
			st["covered"] = ""; st["prot_oid"] = 0
			if _nodes.has(os) and int((_nodes[os] as Dictionary)["mode"]) == 1: _hide(os)
func feed(id: String, ship, u: Dictionary) -> void:
	var oid: int = ship.get_instance_id() if ship != null else 0
	if _state.has(id) and int((_state[id] as Dictionary)["oid"]) != oid: drop(id)
	var st: Dictionary = _state[id] if _state.has(id) else {"oid": oid, "braced": false, "covered": "", "prot_oid": 0, "dead": false, "fled": false, "non_ship": false, "fac": ""}; _state[id] = st
	if u.has("fac") and u["fac"] != null: st["fac"] = str(u["fac"]).to_lower()
	if (u.has("squadron") and u["squadron"] == true) or (u.has("cls") and str(u["cls"]).to_lower() in NON_SHIP_CLS): st["non_ship"] = true
	if u.has("dead"): st["dead"] = u["dead"] == true
	if u.has("fled"): st["fled"] = u["fled"] == true
	if bool(st["dead"]) or bool(st["fled"]): st["braced"] = false; st["covered"] = ""; st["prot_oid"] = 0; return
	if u.has("braced"): st["braced"] = u["braced"] == true
	if u.has("covered"): st["covered"] = str(u["covered"]) if (u["covered"] is String or u["covered"] is StringName) else ""; st["prot_oid"] = 0
static func _is_glass(ship, st: Dictionary) -> bool: return FACTION_IDS.canon(str(st["fac"]) if not str(st["fac"]).is_empty() else str(ship.faction).to_lower()) == "glasswrights"
static func _eligible(fx, ship, st: Dictionary) -> bool:
	if fx == null or fx.passive or ship == null or ship.dead or ship.gone or ship.squadron or ship.hull == null or not is_instance_valid(ship.root) or bool(st["dead"]) or bool(st["fled"]) or bool(st["non_ship"]): return false
	var sv = ship._view
	return (sv == null or (not sv.dead and not sv.wreck and sv.fleeing <= 0.0 and not sv.campaign_map and sv.squad_kind.is_empty())) and not (str(ship.hull.fx_class).to_lower() in NON_SHIP_CLS)
func step(fx) -> void:
	if _state.is_empty() and _nodes.is_empty(): return
	var braced_live: Dictionary = {}
	for id_v in _state.keys():
		var id := str(id_v); var ship = fx.ships.get(id)
		if ship == null or int((_state[id] as Dictionary)["oid"]) != ship.get_instance_id(): drop(id)
		elif _eligible(fx, ship, _state[id]) and not _is_glass(ship, _state[id]) and bool((_state[id] as Dictionary)["braced"]): braced_live[id] = true
	for id_v in _state:
		var id := str(id_v); var ship = fx.ships[id]; var st: Dictionary = _state[id]
		var mode := 2 if braced_live.has(id) else 0
		if mode == 0 and _eligible(fx, ship, st):
			var pid: String = st["covered"]
			if not pid.is_empty() and pid != id:
				var pship = fx.ships.get(pid); var p_oid: int = pship.get_instance_id() if pship != null else 0
				if p_oid == 0 or (int(st["prot_oid"]) != 0 and int(st["prot_oid"]) != p_oid): st["covered"] = ""; st["prot_oid"] = 0
				else: st["prot_oid"] = p_oid; mode = 1 if braced_live.has(pid) else 0
		_draw(fx, id, ship, mode)
func _draw(fx, id: String, ship, mode: int) -> void:
	if mode == 0 or not ship.root.is_inside_tree(): _hide(id); return
	var sv = ship._view; var ring_on: bool = sv != null and is_instance_valid(sv.ring) and sv.ring.visible; var mark_on: bool = sv != null and is_instance_valid(sv.marker) and sv.marker.visible
	if sv != null and (not sv.visible or (not ring_on and not mark_on)): _hide(id); return
	var cells: PackedVector2Array = sv.mark_cells() if sv != null else (ship.root.call("mark_cells") if ship.root.has_method("mark_cells") else PackedVector2Array([Vector2(ship.root.global_position.x, ship.root.global_position.z)]))
	if cells.is_empty(): _hide(id); return
	var mid := cells[0] if cells.size() == 1 else (cells[0] + cells[1]) * 0.5; var win: MeshInstance3D = (sv.ring if ring_on else sv.marker) if sv != null else null
	var origin := Vector3(mid.x, win.global_position.y if win != null and win.is_inside_tree() else ship.root.global_position.y + (-0.25 if sv == null else float(sv.hull_lift) - 0.25), mid.y)
	var cam: Camera3D = fx.camera if fx.camera != null and is_instance_valid(fx.camera) and fx.camera.is_inside_tree() else null; var alpha := clampf(minf(float(sv._cut_overlay_alpha) * float(sv._board_mark_alpha), LINE_STYLE.mark_col(win.material_override).a / (1.0 if ring_on else (0.85 if int(sv.marker_friend) == 1 else 0.90))), 0.0, 1.0) if sv != null and win != null else 1.0
	if cam != null: alpha = minf(alpha, smoothstep(55.0, 75.0, float(cam.get("_cr")) if "_cr" in cam else cam.global_position.distance_to(origin)))
	var fade := alpha * (0.60 if bool(fx.reduce_flashing) else 1.0)
	if fade <= 0.001: _hide(id); return
	var cm: bool = bool(fx.reduce_motion) or bool(ship._reduce_motion()); var r: float = 7.4 if sv == null else ((7.4 if ring_on else 7.15) * (1.0 if cm or not ring_on else maxf(win.global_basis.x.length(), win.global_basis.z.length())) if cells.size() > 1 else float(sv.mark_radius(ring_on)) / (maxf(maxf(win.scale.x, win.scale.z), 0.01) if ring_on and cm else 1.0))
	var cx := Vector3(cam.global_basis.x.x, 0.0, cam.global_basis.x.z) if cam != null else Vector3.RIGHT; var rx := cx.normalized() if cx.length_squared() > 1e-6 else Vector3.RIGHT; var rz := Vector3(-rx.z, 0.0, rx.x)
	var h := Vector2.ZERO if cells.size() <= 1 else (cells[1] - cells[0]) * 0.5; var d_local := Vector2(h.x * rx.x + h.y * rx.z, h.x * rz.x + h.y * rz.z)
	var mi_v: Variant = (_nodes[id] as Dictionary)["mi"] if _nodes.has(id) else null; var mi: MeshInstance3D = mi_v as MeshInstance3D if is_instance_valid(mi_v) else null
	if not is_instance_valid(mi) or mi.is_queued_for_deletion() or mi.get_parent() != ship.root:
		SILHOUETTE._free_proxy(mi, false); mi = MeshInstance3D.new(); mi.name = "fx_brace_stance"; mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF; mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		ship.root.add_child(mi); _nodes[id] = {"mi": mi, "mode": 0, "r": -1.0, "span": Vector2.INF}
	var row: Dictionary = _nodes[id]
	if int(row["mode"]) != mode or absf(float(row["r"]) - r) > 0.01 or (row["span"] as Vector2).distance_squared_to(d_local) > 1e-4:
		mi.mesh = _build_mesh(mode, r, d_local); row["mode"] = mode; row["r"] = r; row["span"] = d_local
	for si in 2: (mi.mesh.surface_get_material(si) as ShaderMaterial).set_shader_parameter("fade", fade)
	mi.visible = true
	if mi.is_inside_tree(): mi.global_transform = Transform3D(Basis(rx, Vector3.UP, rz), origin)
static func _build_mesh(mode: int, r: float, d_local: Vector2) -> ArrayMesh:
	var brace := mode == 2; var deg := 58.0 if brace else 48.0; var base_r := r + 0.55; var apex_k := 1.045 if brace else 1.03
	var a_mid := deg_to_rad(deg); var a0 := deg_to_rad(deg - 11.0); var a1 := deg_to_rad(deg + 11.0)
	var dark := LINE_STYLE.mark_material(Color(0.04, 0.06, 0.09, 0.88)); var core := LINE_STYLE.mark_material(Color(0.75, 0.89, 1.0, 0.94) if brace else Color(0.66, 0.87, 0.96, 0.84)); core.render_priority = 1; var mesh: ArrayMesh = null
	for pi in 2:
		var rr := base_r + (0.5 * LINE_STYLE.MARK_W if pi == 0 else 0.0); var st := SurfaceTool.new(); st.begin(Mesh.PRIMITIVE_TRIANGLES)
		for c_v in CORNERS[mode - 1]:
			var c: Vector2 = c_v; var off := Vector2.ZERO if d_local == Vector2.ZERO else (d_local if d_local.dot(c) >= 0.0 else -d_local)
			var p0 := Vector3(off.x + c.x * cos(a0) * rr, 0.0, off.y + c.y * sin(a0) * rr); var p1 := Vector3(off.x + c.x * cos(a1) * rr, 0.0, off.y + c.y * sin(a1) * rr)
			var pm := Vector3(off.x + c.x * cos(a_mid) * rr * apex_k, 0.0, off.y + c.y * sin(a_mid) * rr * apex_k)
			LINE_STYLE.mark_band_into(st, p0, pm + (pm - p0).normalized() * 0.12); LINE_STYLE.mark_band_into(st, pm + (pm - p1).normalized() * 0.12, p1)
		mesh = st.commit(mesh); mesh.surface_set_material(mesh.get_surface_count() - 1, dark if pi == 0 else core)
	return mesh
