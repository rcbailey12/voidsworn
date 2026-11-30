extends SceneTree
# Issue 2464 (playtest Nov 30, D3, D4, D6): the move-planning ghost keeps the ship's own hull (no grown shell that scales
# with the hull and swallows it), the wreck's tooltip no longer says it burns, and the off-plane drop-line and its anchor
# dot stay thin on screen when the camera is close (they read as a tall violet pillar on a raised Chorus hull).
const GUARD := preload("res://tools/ci/check_guard.gd")
const PG := preload("res://render/plan_ghost.gd")
const LS := preload("res://render/line_style.gd")
const SV := preload("res://render/ship_view.gd")
var fails := 0
var checks := 0


func _init() -> void:
	GUARD.arm(self, "plan_ghost_2464_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		fails += 1
		push_error("GHOST2464 FAIL: " + message)


# a hull like the game's: meshes about 1 unit long, scaled up by the class length and mirrored in z, with an fx node,
# a light and a particle emitter the ghost must drop
func _hull() -> Node3D:
	var h := Node3D.new()
	h.transform = Transform3D(Basis.from_scale(Vector3(10, 10, -10)), Vector3.ZERO)
	for i in 3:
		var mi := MeshInstance3D.new()
		var b := BoxMesh.new()
		b.size = Vector3(1.0, 0.2, 0.3)
		mi.mesh = b
		mi.position = Vector3(0.1 * i, 0, 0)
		h.add_child(mi)
	var fx := MeshInstance3D.new()
	fx.name = "fx_glow"
	fx.mesh = SphereMesh.new()
	h.add_child(fx)
	h.add_child(OmniLight3D.new())
	h.add_child(GPUParticles3D.new())
	return h


func _ghost() -> void:
	var hull := _hull()
	root.add_child(hull)
	var mat := PG.material()
	var g := PG.copy_hull(hull, mat)
	root.add_child(g)
	check(PG.mesh_count(g) == 3, "the ghost keeps the hull's own meshes and drops its effect nodes (%d)" % PG.mesh_count(g))
	var lights := 0
	for n in g.find_children("*", "", true, false):
		if (n is Light3D or n is GPUParticles3D) and not n.is_queued_for_deletion():
			lights += 1
	check(lights == 0, "no lights or particles ride along on the ghost")
	check(g.transform.basis.is_equal_approx(hull.transform.basis), "the ghost takes the hull's own fit (scale and mirror)")
	for m in g.find_children("*", "MeshInstance3D", true, false):
		if not m.is_queued_for_deletion():
			check((m as MeshInstance3D).material_override == mat, "every ghost mesh draws with the ghost material")
	# the blob: a StandardMaterial3D grow shell is in mesh units, so it grew with the hull's scale
	var p: Material = mat
	while p != null:
		check(not (p is BaseMaterial3D and (p as BaseMaterial3D).grow), "no pass of the ghost grows the mesh")
		if p is ShaderMaterial:
			var code := (p as ShaderMaterial).shader.code
			check(code.find("VERTEX") < 0, "no ghost pass moves vertices")
		p = p.next_pass
	check(mat.next_pass != null and mat.render_priority < (mat.next_pass as ShaderMaterial).render_priority, "the depth pass draws before the look")
	var bsrc := FileAccess.get_file_as_string("res://scenes/battle/battle.gd")
	check(bsrc.find("PLAN_GHOST.copy_hull(") >= 0 and bsrc.find("grow_amount") < 0, "the battle draws its ghost through plan_ghost.gd, with no grow shell")
	g.free()
	hull.free()


func _words() -> void:
	# RC10: one terrain words table, the rules one; the campaign file carries no copy
	var camp: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://campaign/data/campaign_tables.json"))
	check(not camp["tables"].has("TERRAIN_INFO"), "the campaign table file has no second copy of the terrain words")
	var doc: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://rules/data/tables.json"))
	var info: Dictionary = doc["tables"]["TERRAIN_INFO"]
	check(str(info["hulk"].get("look", "")) != "", "the wreck says what it looks like")
	for k in info:
		var words := (str(info[k].get("look", "")) + " " + str(info[k]["fx"])).to_lower()
		check(words.find("burn") < 0 and words.find("fire.") < 0 or words.find("line of fire") >= 0, str(k) + " claims no fire")
		check(words.find("burning") < 0, str(k) + " never says burning")
	var bsrc := FileAccess.get_file_as_string("res://scenes/battle/battle.gd")
	check(bsrc.find('"Blocks movement and line of fire."]') < 0, "the terrain key takes the blockers' words from the table")
	var asrc := FileAccess.get_file_as_string("res://rules/battle_api.gd")
	check(asrc.find('"hulk": "wreck"') < 0 and asrc.find("TERRAIN_INFO") >= 0, "the blocked line names the blocker from the table")


func _marks() -> void:
	# RC9: the footprint, the selection ring and the ghost ring are bands on the shared marker law
	for m in [LS.mark_ring(8.0), LS.mark_broken_hex(8.0)]:
		check(m is ArrayMesh and (m as ArrayMesh).get_surface_count() == 1, "the marker builders make one band mesh")
	var mat := LS.mark_material(LS.col("ghost_ring"))
	check(mat.shader.code.find("LS_CORE_PX") >= 0 and mat.shader.code.find("MARK_MAX_PX") >= 0, "a marker keeps the pixel floor and ceiling")
	check(LS.mark_col(mat).is_equal_approx(LS.col("ghost_ring")), "a marker shows its role colour")
	var ssrc := FileAccess.get_file_as_string("res://render/ship_view.gd")
	check(ssrc.find("TorusMesh") < 0 and ssrc.find('LINE_STYLE.col("footprint_ally"') >= 0, "the ship's rings use the marker law and roles, not their own torus and colours")
	var bsrc := FileAccess.get_file_as_string("res://scenes/battle/battle.gd")
	check(bsrc.find("TorusMesh") < 0 and bsrc.find('LS.col("ghost_ring")') >= 0 and bsrc.find("GHOST_COL") < 0, "the ghost ring uses the marker law and its role")
	check(bsrc.find("sv._footprint_radius()") >= 0, "the ghost ring takes the ship's own footprint size")
	var gsrc := FileAccess.get_file_as_string("res://render/plan_ghost.gd")
	check(gsrc.find('LINE_STYLE.col("ghost")') >= 0, "the ghost hull's colour is the ghost role")


func _drop() -> void:
	check(LS.QUAD_SHADER.find("max_px") >= 0, "the line quad has a screen-width ceiling")
	check(SV.DROP_MAX_PX > 0.0 and SV.DROP_MAX_PX <= 4.0, "the drop-line is capped at a few pixels")
	var cam := Camera3D.new()
	cam.fov = 45.0
	root.add_child(cam)
	cam.make_current()
	var sv = SV.new()
	sv.process_mode = Node.PROCESS_MODE_DISABLED
	root.add_child(sv)
	root.size = Vector2i(1920, 1080)
	var vh := float(root.get_visible_rect().size.y)
	# far: the battle camera; near: zoomed in beside a raised hull
	cam.position = Vector3(0, 90, 140)
	var far: float = sv._dot_scale(cam, Vector3.ZERO)
	cam.position = Vector3(0, 4, 8)
	var near: float = sv._dot_scale(cam, Vector3.ZERO)
	var wpp := 2.0 * Vector3(0, 4, 8).length() * tan(deg_to_rad(45.0) * 0.5) / vh
	check(vh > 0.0, "the check has a viewport (%d px tall)" % int(vh))
	check(is_equal_approx(far, 1.0), "the anchor dot keeps its size at the battle camera (%.2f)" % far)
	check(near < 1.0 and absf(near * 0.55 / wpp - SV.DROP_DOT_PX) < 0.5, "up close the dot shrinks to its pixel size (%.2f, %.1f px)" % [near, near * 0.55 / wpp])
	sv.free()
	cam.free()


func _run() -> void:
	_ghost()
	_words()
	_marks()
	_drop()
	if fails == 0:
		print("plan ghost 2464: PASS (%d checks)" % checks)
	else:
		print("plan ghost 2464: FAIL (%d of %d)" % [fails, checks])
	quit(1 if fails > 0 else 0)
