extends RefCounted
# P1-07 Phase Fold (Option 3B): violet board slashes at rest (no hull veil or close wash light) and a 0.40 s spend release.
const LINE_STYLE := preload("res://render/line_style.gd")
const SILHOUETTE := preload("res://render/ship_silhouette.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const LOOK := preload("res://render/shaders/plan_ghost_look.tres")
const INNER_R := 7.15
const SLASHES := [[Vector2(0.790, 0.210), Vector2(0.720, 0.480)], [Vector2(0.685, 0.250), Vector2(0.615, 0.520)]]
var _armed := false
var _rel_t0 := -1.0
var _rel_pearl := false
var _pairs: Array[MeshInstance3D] = []
var _proxy: MeshInstance3D = null
var _proxy_mat: ShaderMaterial = null
var _zero_mat: ShaderMaterial = null

func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE: _drop(_pairs, _proxy, true)
static func _cam(fx) -> Camera3D:
	return fx.camera if fx.camera != null and is_instance_valid(fx.camera) and fx.camera.is_inside_tree() else null
static func _drop(pairs: Array, proxy: Variant, exiting: bool) -> void:
	SILHOUETTE._free_proxy(proxy, exiting)
	for m in pairs: SILHOUETTE._free_proxy(m, exiting)
	pairs.clear()
static func _new_mi(nm: String, parent: Node3D, mesh: Mesh = null) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = nm
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	parent.add_child(mi)
	return mi
func _clear_proxy() -> void:
	SILHOUETTE._free_proxy(_proxy, false)
	_proxy = null
func retire() -> void:
	_armed = false
	_rel_t0 = -1.0
	_rel_pearl = false
	_drop(_pairs, _proxy, false)
	_proxy = null
func _guard(fx, ship) -> bool:
	var sv = ship._view if ship != null else null
	if fx != null and not fx.passive and ship != null and not ship.dead and not ship.gone and not ship.squadron and ship.hull != null and is_instance_valid(ship.root) and (sv == null or (not sv.dead and not sv.wreck and sv.fleeing <= 0.0 and not sv.campaign_map)): return true
	retire()
	return false
func sync(fx, ship, u: Dictionary) -> void:
	if u.get("dead") == true or u.get("fled") == true: retire()
	elif u.has("fold"):
		_armed = u["fold"] == true
		if _armed: _rel_t0 = -1.0
		step(fx, ship)
func spend(fx, ship) -> void:
	_armed = false
	if not _guard(fx, ship) or (_rel_t0 >= 0.0 and float(fx.now) - _rel_t0 >= 0.0 and float(fx.now) - _rel_t0 < 0.40): return
	_rel_t0 = float(fx.now)
	_rel_pearl = _cam(fx) != null and not bool(fx.reduce_flashing) and not (bool(fx.reduce_motion) or ship._reduce_motion()) and fx.flash_at(ship.to_world(ship.hull.c), _rel_t0, maxf(float(ship.hull.L), maxf(float(ship.hull.W), float(ship.hull.H))) / maxf(float(fx.unit), 1e-4), 0.0, 0.40, true)
	step(fx, ship)
func step(fx, ship) -> void:
	if (not _armed and _rel_t0 < 0.0 and _pairs.is_empty() and _proxy == null) or not _guard(fx, ship): return
	var age := float(fx.now) - _rel_t0
	var rel := _rel_t0 >= 0.0 and age >= 0.0 and age < 0.40
	if not rel: _rel_t0 = -1.0
	var cf := bool(fx.reduce_flashing)
	var cm: bool = bool(fx.reduce_motion) or bool(ship._reduce_motion())
	var wave := smoothstep(0.0, 0.12, age) if age < 0.12 else 1.0 - smoothstep(0.12, 0.40, age)
	var hidden: bool = ship._view != null and not ship._view.visible
	var pearl: bool = not hidden and rel and _rel_pearl and _cam(fx) != null and not cf and not cm
	if pearl and not _sync_proxy(ship, wave): pearl = false
	if not pearl:
		if not hidden: _rel_pearl = false
		_clear_proxy()
	_update_marks(fx, ship, 0.0 if hidden or pearl else ((0.65 if cm else wave) if rel else (1.0 if _armed else 0.0)), 0.60 if rel and cf else 1.0)
func _update_marks(fx, ship, env: float, light_k: float) -> void:
	var sv = ship._view
	var won: bool = sv == null or (is_instance_valid(sv.marker) and sv.marker.visible) or (is_instance_valid(sv.ring) and sv.ring.visible)
	var fade: float = 0.0 if env <= 0.0 or not won else clampf((1.0 if sv == null else float(sv._cut_overlay_alpha) * float(sv._board_mark_alpha)) * env * light_k, 0.0, 1.0)
	if fade <= 0.001:
		for m in _pairs:
			if is_instance_valid(m): m.visible = false
		return
	if _pairs.size() != 2 or not is_instance_valid(_pairs[0]) or not is_instance_valid(_pairs[1]): _build_marks(ship.root)
	for si in 2: (_pairs[0].mesh.surface_get_material(si) as ShaderMaterial).set_shader_parameter("fade", fade)
	for m in _pairs: m.visible = true
	if not _pairs[0].is_inside_tree(): return
	var cam := _cam(fx)
	var cx := Vector3(cam.global_basis.x.x, 0.0, cam.global_basis.x.z) if cam != null else Vector3.RIGHT
	var rx := cx.normalized() if cx.length_squared() > 1e-6 else Vector3.RIGHT
	var basis := Basis(rx, Vector3.UP, Vector3(-rx.z, 0.0, rx.x))
	var c0: Vector3 = ship.root.global_position + Vector3(0.0, -0.25 if sv == null else float(sv.hull_lift) - 0.25, 0.0)
	var cs: Array[Vector3] = [c0, c0]
	if sv != null and float(sv.foot_shift.x) > 0.0:
		var b: Vector3 = ship.root.to_global(sv.foot_shift * 2.0)
		cs[0 if (b - c0).dot(rx * 0.7025 + basis.z * 0.365) >= 0.0 else 1] = Vector3(b.x, c0.y, b.z)
	var top_y: float = ship.root.global_position.y + maxf(float(ship.hull.box.end.y), float(ship.hull.H) * 0.5) + 0.4
	var lift_on: bool = cam != null and maxf(float(ship.hull.W), float(ship.hull.L)) * 0.5 > INNER_R * 0.55
	for i in 2:
		var v: Vector3 = cam.global_position - cs[i] if lift_on else Vector3.ZERO
		var t := clampf(maxf(top_y - cs[i].y, 0.0) / v.y, 0.0, 0.45) if lift_on and v.y > 0.5 else 0.0
		_pairs[i].global_transform = Transform3D(basis.scaled(Vector3.ONE * (1.0 - t if t > 0.0 and cam.projection == Camera3D.PROJECTION_PERSPECTIVE else 1.0)), cs[i] + v * t)
func _build_marks(parent: Node3D) -> void:
	_drop(_pairs, null, false)
	var stroke := LINE_STYLE.mark_material(Color("#e2cfff"))
	stroke.render_priority = 1
	var dark := LINE_STYLE.mark_material(Color(0.05, 0.03, 0.09, 0.88))
	for s in [1.0, -1.0]:
		var mesh: ArrayMesh = null
		for spec in [[-0.5 * LINE_STYLE.MARK_W, dark], [0.0, stroke]]:
			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			for seg in SLASHES: LINE_STYLE.mark_band_into(st, Vector3(seg[0].x * s * INNER_R + float(spec[0]), 0.0, seg[0].y * s * INNER_R), Vector3(seg[1].x * s * INNER_R + float(spec[0]), 0.0, seg[1].y * s * INNER_R))
			mesh = st.commit(mesh)
			mesh.surface_set_material(mesh.get_surface_count() - 1, spec[1])
		_pairs.append(_new_mi("fx_phase_fold_a" if s > 0.0 else "fx_phase_fold_b", parent, mesh))
static func _non_armor(mat: Material) -> bool:
	if mat == null: return false
	var src: Material = mat.get_meta("fx_hull_source", mat) if mat.get_meta("fx_hull_source", mat) is Material else mat
	var nm := src.resource_name.to_lower()
	return bool(src.get_meta("fx_authored_interior", false)) or bool(src.get_meta("fx_open_bay_trim", false)) or (src.get_meta("extras", {}) is Dictionary and (src.get_meta("extras", {}) as Dictionary).has("ps_glow")) or nm.contains("_inside_") or nm.begins_with("in_") or nm.contains("interior") or nm.ends_with("_glow") or nm.begins_with("p3_glow") or (src is BaseMaterial3D and (src as BaseMaterial3D).transparency != BaseMaterial3D.TRANSPARENCY_DISABLED)
func _sync_proxy(ship, env: float) -> bool:
	var src: MeshInstance3D = null
	for raw in ship.meshes:
		if not SILHOUETTE.is_exterior_mesh(raw): continue
		var mi := raw as MeshInstance3D
		if mi.skin != null or BREACH.is_moving_damage_mesh(ship, mi) or String(mi.name).begins_with("hp_") or (mi.get_meta("extras", {}) is Dictionary and str((mi.get_meta("extras", {}) as Dictionary).get("kind", "")) in ["joint_face", "mount", "hardpoint"]): continue
		if src == null or mi.mesh.get_aabb().size.length_squared() > src.mesh.get_aabb().size.length_squared(): src = mi
	if src == null: _clear_proxy()
	else:
		if _proxy_mat == null:
			_proxy_mat = LOOK.duplicate() as ShaderMaterial
			for kv in [["tint", Vector3(1.0, 0.85, 1.55)], ["body", 0.048], ["rim", 1.0]]: _proxy_mat.set_shader_parameter(kv[0], kv[1])
			_zero_mat = LOOK.duplicate() as ShaderMaterial
			_zero_mat.set_shader_parameter("fade", 0.0)
		_proxy_mat.set_shader_parameter("fade", clampf(env, 0.0, 1.0))
		var fresh: bool = not is_instance_valid(_proxy) or _proxy.is_queued_for_deletion() or _proxy.get_parent() != src
		if fresh:
			_clear_proxy()
			_proxy = _new_mi("fx_phase_fold", src)
		if fresh or _proxy.mesh != src.mesh:
			_proxy.mesh = src.mesh
			var keep := 0
			for si in src.mesh.get_surface_count():
				var skip := _non_armor(src.mesh.surface_get_material(si) if src.mesh.surface_get_material(si) != null else src.get_active_material(si))
				if not skip: keep += 1
				_proxy.set_surface_override_material(si, _zero_mat if skip else _proxy_mat)
			if keep == 0: _clear_proxy()
		if _proxy != null: _proxy.visible = src.visible
	return _proxy != null
