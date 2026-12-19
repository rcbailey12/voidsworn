extends SceneTree
# Issue 2464 (playtest Nov 30, D3, D4, D6): the move-planning ghost keeps the ship's own hull (no grown shell that scales
# with the hull and swallows it), the wreck's tooltip no longer says it burns, and the off-plane drop-line and its anchor
# dot stay thin on screen when the camera is close (they read as a tall violet pillar on a raised Chorus hull).
const GUARD := preload("res://tools/ci/check_guard.gd")
const PG := preload("res://render/plan_ghost.gd")
const LS := preload("res://render/line_style.gd")
const SV := preload("res://render/ship_view.gd")
const TW := preload("res://rules/terrain_words.gd")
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
	# Artoo on PR 2473: the depth the ghost writes must not cut holes in see-through things behind it, so both passes
	# draw after every default-priority transparent draw
	check(mat.render_priority > 0 and (mat.next_pass as ShaderMaterial).render_priority <= 127, "the ghost draws after the other see-through things (%d)" % mat.render_priority)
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
	check(bsrc.find('"hulk": "wreck"') < 0 and bsrc.find("blocking movement and line of fire") < 0, "the firing tooltip and the wreck log carry no copy of the words")
	var asrc := FileAccess.get_file_as_string("res://rules/battle_api.gd")
	check(asrc.find('"hulk": "wreck"') < 0 and asrc.find("TERRAIN_WORDS.noun(") >= 0, "the blocked line names the blocker through the lookup")
	# singular and plural from the one table; a solid hole's "asteroid" resolves to the rock entry
	var tb: Dictionary = doc["tables"]
	check(TW.noun(tb, "rock", 1) == "asteroid" and TW.noun(tb, "rock", 2) == "asteroids", "one rock hex is an asteroid, two are asteroids")
	check(TW.noun(tb, "asteroid", 1) == "asteroid" and TW.noun(tb, "hulk", 3) == "wrecks", "a solid hole and a wreck take the table's nouns")
	check(TW.noun(tb, "comet", 1) == "comet" and TW.noun(tb, "comet", 2) == "comets", "a kind the table lacks keeps its own word")
	check(TW.does(tb, "hulk") == str(info["hulk"]["fx"]), "the log reads what a wreck does from the table")
	# Codex sol round 2: a rock hex and an asteroid hole are the same thing on screen, so they count together
	check(" and ".join(TW.marked(tb, ["rock", "asteroid"])) == "2 marked asteroids", "a rock hex and an asteroid hole read as 2 marked asteroids")
	check(" and ".join(TW.marked(tb, ["rock"])) == "the marked asteroid", "one rock hex reads as the marked asteroid")
	check(TW.marked(tb, ["hulk", "asteroid", "hulk"]) == PackedStringArray(["2 marked wrecks", "the marked asteroid"]), "mixed kinds keep their first-seen order")
	check(TW.wreck_line(tb, "Vigil").find("blocking movement") < 0 and TW.wreck_line(tb, "Vigil").ends_with(str(info["hulk"]["fx"])), "the wreck line takes the table's words")
	var rsrc := FileAccess.get_file_as_string("res://rules/rules.gd")
	check(rsrc.find('"x", null, TERRAIN_WORDS.wreck_line(TB,') >= 0, "the rules wreck log shows the table's words and keeps its recorded text")


func _marks() -> void:
	# RC9: the footprint, the selection ring and the ghost ring are bands on the shared marker law
	for m in [LS.mark_ring(8.0), LS.mark_broken_hex(8.0)]:
		check(m is ArrayMesh and (m as ArrayMesh).get_surface_count() == 1, "the marker builders make one band mesh")
	var mat := LS.mark_material(LS.col("ghost_ring"))
	check(mat.shader.code.find("LS_CORE_PX") >= 0 and mat.shader.code.find("LS_CORE_MAX_PX") >= 0, "a marker keeps the pixel floor and the shared ceiling")
	check(LS.mark_col(mat).is_equal_approx(LS.col("ghost_ring")), "a marker shows its role colour")
	var ssrc := FileAccess.get_file_as_string("res://render/ship_view.gd")
	check(ssrc.find("TorusMesh") < 0 and ssrc.find('LINE_STYLE.col("footprint_ally"') >= 0, "the ship's rings use the marker law and roles, not their own torus and colours")
	var bsrc := FileAccess.get_file_as_string("res://scenes/battle/battle.gd")
	check(bsrc.find("TorusMesh") < 0 and bsrc.find('LS.col("ghost_ring")') >= 0 and bsrc.find("GHOST_COL") < 0, "the ghost ring uses the marker law and its role")
	check(bsrc.find("sv._footprint_radius()") >= 0, "the ghost ring takes the ship's own footprint size")
	var gsrc := FileAccess.get_file_as_string("res://render/plan_ghost.gd")
	check(gsrc.find('LINE_STYLE.col("ghost")') >= 0, "the ghost hull's colour is the ghost role")
	# Codex sol review: selection and aim rings are roles; the hex rings (targets, move hexes, grid) take the ceiling
	check(SV.EMBER == LS.col("select") and BATTLE_AIM() == LS.col("aim"), "the selection and aim ring colours are line style roles")
	check(bsrc.find('LS.col("select_enemy")') >= 0 and bsrc.find("Color(0.79, 0.64, 1.0)") < 0, "an enemy's activation ring is a role")
	var board_script := preload("res://render/board.gd")
	# Codex sol round 2: the ceiling is in the shared stroke itself, so the move rim, paths and terrain edges (ls_line), the
	# hex rings and the grid all keep it
	check(LS.GLSL.find("float ls_core_w(float fw) { return min(max(LS_CORE_W, LS_CORE_PX * fw), max(LS_CORE_MAX_PX, LS_CORE_PX) * fw); }") >= 0, "the shared stroke width carries the pixel ceiling")
	var ls_line_body := LS.GLSL.substr(LS.GLSL.find("float ls_line("), 200)
	check(LS.GLSL.substr(LS.GLSL.find("float ls_line2("), 200).find("ls_core_w(px)") >= 0, "ls_line2 (move rims, paths, terrain edges) draws with the capped width")
	# Codex sol round 3: widths come from the true screen gradient (fwidth is about 1.41x too wide on a diagonal); fwidth
	# only softens edges
	check(LS.GLSL.find("float ls_px(float v) { return max(length(vec2(dFdx(v), dFdy(v))), 0.0001); }") >= 0, "the shared width measures the Euclidean screen gradient")
	check(LS.SHADER.find("ls_core_w(px)") >= 0 and LS.SHADER.find("ls_line2(d, px, fw, vg)") >= 0, "strip lines size their core from the true gradient")
	check(LS.QUAD_SHADER.find("ls_core_w(px)") >= 0 and LS.QUAD_SHADER.find("ls_core_w(fw)") < 0, "the drop-line sizes its core from the true gradient")
	check(LS.MARK_SHADER.find("float w = min(max(MARK_W, LS_CORE_PX * px), max(LS_CORE_MAX_PX, LS_CORE_PX) * px);") >= 0, "band markers size from the true gradient")
	_seam()
	check(board_script.FILL_SHADER.find("ls_line2(e, ls_px(e),") >= 0 and board_script.RING_SHADER.find("float w = ls_core_w(px);") >= 0, "the move rim and the hex rings draw through the shared stroke")


func _ss(a: float, b: float, x: float) -> float:
	var t := clampf((x - a) / (b - a), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


# a CPU copy of the shared stroke (ls_line2), in pixels across the line
func _stroke(d: float, px: float, fw: float) -> float:
	var w := minf(maxf(LS.CORE_W, LS.CORE_PX * px), maxf(LS.CORE_MAX_PX, LS.CORE_PX) * px)
	var aa := minf(fw, LS.AA_K * px)
	var core := _ss(-aa, 0.0, d) * (1.0 - _ss(w - 0.5 * aa, w + 0.5 * aa, d))
	var gl := LS.GLOW_K * clampf(1.0 - (d - w) / LS.GLOW_W, 0.0, 1.0) * (1.0 if d >= w else 0.0)
	return maxf(core, gl)


# Issue 2545: probe just to either side of each join, inside and outside the centreline. The old butt-ended bands
# leave a wedge with no coverage on one side of the bend and a wedge with double coverage on the other.
func _join_probes(center: Vector2, r: float, start: float, step: float, count: int) -> PackedVector2Array:
	var probes := PackedVector2Array()
	for i in count:
		var normal := Vector2.from_angle(start + i * step)
		var tangent := normal.orthogonal()
		for offset in [-0.18, 0.07, 0.18]:
			for along in [-0.002, 0.002]:
				probes.append(center + normal * (r + offset) + tangent * along)
	return probes


func _core_count(p: Vector2, verts: PackedVector2Array, uvs: PackedVector2Array) -> int:
	var count := 0
	for i in range(0, verts.size(), 3):
		var ab := verts[i + 1] - verts[i]
		var ac := verts[i + 2] - verts[i]
		var ap := p - verts[i]
		var area := ab.cross(ac)
		if is_zero_approx(area):
			continue
		var b := ap.cross(ac) / area
		var c := ab.cross(ap) / area
		var a := 1.0 - b - c
		if minf(a, minf(b, c)) >= 0.0:
			var u := a * uvs[i].x + b * uvs[i + 1].x + c * uvs[i + 2].x
			if absf(u - 0.5) * LS.MARK_QW < LS.MARK_W * 0.5:
				count += 1
	return count


func _check_join_coverage(label: String, mesh: Mesh, probes: PackedVector2Array) -> void:
	if mesh == null or mesh.get_surface_count() != 1:
		check(false, label + " has no single band surface")
		return
	var arrays := mesh.surface_get_arrays(0)
	var verts := PackedVector2Array()
	for v: Vector3 in arrays[Mesh.ARRAY_VERTEX]:
		verts.append(Vector2(v.x, v.z))
	var gaps := 0
	var overlaps := 0
	for p in probes:
		var count := _core_count(p, verts, arrays[Mesh.ARRAY_TEX_UV])
		gaps += int(count == 0)
		overlaps += int(count > 1)
	check(gaps == 0 and overlaps == 0, "%s: each of %d join probes hits one core triangle (%d gaps, %d overlaps)" % [
		label, probes.size(), gaps, overlaps])


func _capsule_joins() -> void:
	const RADIUS := 7.15
	var regular := _join_probes(Vector2.ZERO, RADIUS, 0.0, TAU / 48.0, 48)
	_check_join_coverage("regular ring", LS.mark_ring(RADIUS, 48), regular)
	# Include both arc ends, so the four joins with the straight runs are tested too.
	var across: float = SV.HT.HEX_ACROSS
	# The two-hex marker is centred between its two hexes (stern at -half, bow at +half), as on main since R497.
	var capsule := _join_probes(Vector2(-across * 0.5, 0), RADIUS, PI * 0.5, PI / 24.0, 25)
	capsule.append_array(_join_probes(Vector2(across * 0.5, 0), RADIUS, -PI * 0.5, PI / 24.0, 25))
	# Drive the real marker and ghost builders without starting a battle or loading any hulls.
	var battle: Node3D = load("res://scenes/battle/battle.gd").new()
	battle.board = battle.Board.new()
	battle.add_child(battle.board)
	var ship := SV.new()
	battle.add_child(ship)
	ship.foot_shift.x = across * 0.5
	ship.set_marker(true)
	_check_join_coverage("ally capsule", ship.marker.mesh, capsule)
	battle.views["ally"] = ship
	battle._ghost_show({"id": "ally"}, {"q": 1, "r": 0, "f": 0}, {})
	var ring := battle.ghost.get_node_or_null("fx_ghost_ring") as MeshInstance3D
	_check_join_coverage("plan ghost capsule", ring.mesh if ring != null else null, capsule)
	battle.free()


# Codex sol round 4: at the pixel floor the core keeps full strength at its centre, straight or diagonal, and fades into
# the glow without a dark seam between them
func _seam() -> void:
	check(LS.GLSL.find("float aa = min(fw, LS_AA_K * px);") >= 0 and LS.GLSL.find("float core = smoothstep(-aa, 0.0, d) * (1.0 - smoothstep(w - 0.5 * aa, w + 0.5 * aa, d));") >= 0, "the core's outer fade is centred on the width (the copy below matches the shader)")
	var px := 1.0   # a floor-width line: a world unit is far less than a pixel, so width is CORE_PX pixels
	for fw in [px, px * sqrt(2.0)]:   # straight, then 45 degrees (fwidth overstates the diagonal)
		var w := LS.CORE_PX * px
		check(_stroke(0.5 * w, px, fw) >= 0.95, "a floor-width line keeps its centre strength (fw %.2f: %.2f)" % [fw, _stroke(0.5 * w, px, fw)])
		# outward from the centre the stroke only ever fades: a core that hits zero before the glow starts would dip and
		# jump back (the seam)
		var rise := 0.0
		var prev := _stroke(0.5 * w, px, fw)
		var d := 0.5 * w
		while d < w + 2.0 * fw:
			d += 0.01
			var v := _stroke(d, px, fw)
			rise = maxf(rise, v - prev)
			prev = v
		check(rise <= 0.0001 and _stroke(w, px, fw) >= LS.GLOW_K, "no dark seam between the core and the glow (fw %.2f: rise %.3f)" % [fw, rise])


func BATTLE_AIM() -> Color:
	return load("res://scenes/battle/battle.gd").AIM_RING


# the caps hold after hover: the shaders apply the hover widening or growth first, then the pixel ceiling
func _drop() -> void:
	check(LS.QUAD_SHADER.find("max_px") >= 0, "the line quad has a screen-width ceiling")
	check(LS.DROP_MAX_PX > 0.0 and LS.DROP_MAX_PX <= 4.0 and LS.DOT_MAX_PX <= 8.0, "the drop-line and its dot are capped at a few pixels")
	var q := LS.QUAD_SHADER
	check(q.find("float w = w0 * wide;") >= 0 and q.find("float w = w0 * wide;") < q.find("w = min(w, max(max_px, LS_CORE_PX) * px)"), "the drop-line's ceiling applies after the hover widening")
	var d := LS.DOT_SHADER
	# Codex sol round 3: DOT_MAX_PX is the whole disc across, so the radius cap is half of it and the soft edge sits inside
	check(d.find("min(DOT_R * grow, 0.5 * DOT_MAX_PX * smin)") >= 0, "the dot's diameter ceiling applies after the hover growth")
	check(d.find("smoothstep(r - fw, r, length(p))") >= 0, "the dot's soft edge sits inside the capped radius")
	check(d.find("dFdx(p)") >= 0 and d.find("dFdy(p)") >= 0, "the dot's ceiling measures both screen axes (any orbit tilt)")
	var ssrc := FileAccess.get_file_as_string("res://render/ship_view.gd")
	var mk := ssrc.substr(ssrc.find("func _make_drop"), ssrc.find("func _drop_col") - ssrc.find("func _make_drop"))
	check(mk.find("LINE_STYLE.dot_material(") >= 0 and mk.find("StandardMaterial3D") < 0, "the dot is the line style's, with no material of its own")
	check(ssrc.find('set_shader_parameter("grow"') >= 0 and ssrc.find("drop_hot * 0.5) *") < 0, "hover grows the dot inside the shader, not by scaling the node past its cap")


func _run() -> void:
	_ghost()
	_words()
	_marks()
	_drop()
	_capsule_joins()
	if fails == 0:
		print("plan ghost 2464: PASS (%d checks)" % checks)
	else:
		print("plan ghost 2464: FAIL (%d of %d)" % [fails, checks])
	quit(1 if fails > 0 else 0)
