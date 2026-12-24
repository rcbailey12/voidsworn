extends SceneTree
const GUARD = preload("res://tools/ci/check_guard.gd")
# Issue 4175 (LD-12): running lamps and Directorate windows keep one size on every hull, so a big ship reads big.
# 1. the nine hulls that showed no running lights find their own lit fixtures; the five Eclipse hulls stay lampless
# 2. every lamp is 0.24 units, two on an escort, three on a cruiser, four on a capital; no red and green navigation lights;
#    the Directorate's lamps breathe slowly, port and starboard together, and never step round the hull one by one
# 3. a lamp whose fixture sits inside the plating is seated on the face outside it, clear of the hull
# 4. Directorate window cells are 0.16 by 0.055 units on every class, dark bars between them, some rooms dark or dimmed,
#    under the glow threshold, the same on every build and drawn with the pane's own material (no new shader); splitting
#    a hull twice, or splitting a copy of a split hull, adds nothing
# 5. a dying Directorate capital keeps lamps and windows to the breaker and loses both on one frame; others go dark as they die
# 6. the same facts on the built ship files, when this checkout has them
const FX := preload("res://fx/fx.gd")
const IDLE := preload("res://fx/fx_idle.gd")
const SV := preload("res://render/ship_view.gd")
const HULL := preload("res://fx/fx_hull.gd")
const HT := preload("res://render/hull_table.gd")
# the lit fixtures each once-dark hull exports (read from the built scenes); none carries a kit lamp surface
const ONCE_DARK := {
	"C13s_23": ["p3_slit_b"], "C14s_23": ["p3_slit_a"], "C15s_23": ["p3_slit_b"], "C16s_23": ["p3_lamp"], "C19_51": ["p3_slit_b"],
	"B21_11": ["chorus_light_maw_amber", "chorus_light_membrane"],
	"I15_11": ["ithar_glow_gw_crystal"], "I16_11": ["ithar_glow_gw_prism_lens"], "I8_37": ["ithar_glow_gw_crystal"],
}
const ECLIPSE := ["D9_23", "D20_23", "D21_23", "D22_23", "E15"]
const BAND := {"Frigate": 2, "Destroyer": 2, "Cruiser": 3, "Carrier": 4, "Battleship": 4, "Dreadnought": 4, "Super-dreadnought": 4,
	"Battle-barge": 4, "Bio-titan": 4, "Ark": 4, "Tomb-ark": 4}
const SIZE := 0.24
const CELL := Vector2(0.16, 0.055)
const PEAK := 0.74
var failures := 0
var fx
var world: Node3D


func _init() -> void:
	GUARD.arm(self, "scale_lights_4175_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func check(ok: bool, why: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + why)
	if not ok:
		failures += 1
		push_error(why)


func _run() -> void:
	OS.set_environment("VS_IDLE_MOTION", "1")
	world = Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.position = Vector3(0, 60, 80)
	fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "camera": cam, "shake": 0.0})
	fx.reduce_flashing = false
	_fixtures()
	_counts()
	_meridian_rhythm()
	_seats()
	_cells()
	_view_wiring()
	await _blackout("meridian", "Cruiser", true)
	await _blackout("meridian", "Frigate", false)
	await _blackout("sunward", "Cruiser", false)
	_built_hulls()
	fx.release()
	world.queue_free()
	await process_frame
	SV.clear_static()
	FX.clear_static()
	OS.unset_environment("VS_IDLE_MOTION")
	print("scale_lights_4175_check: ", "PASS" if failures == 0 else "FAIL (%d)" % failures)
	quit(1 if failures > 0 else 0)


func _box(size: Vector3, mat_name: String) -> MeshInstance3D:
	var box := BoxMesh.new()
	box.size = size
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	var mat := StandardMaterial3D.new()
	mat.resource_name = mat_name
	mat.set_meta("extras", {"ps_glow": 1, "rim_soft": 1})
	mat.emission_enabled = true
	mat.emission = Color(0.8, 0.82, 0.8)
	mat.emission_energy_multiplier = 1.35
	mesh.surface_set_material(0, mat)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	return mi


# A box hull with small fixtures on its ends, flanks and deck, their materials taken in turn from `mats`.
func _ship(sid: String, faction: String, cls: String, mats: Array, panes := false):
	var body := Node3D.new()
	world.add_child(body)
	var meshes: Array = [_box(Vector3(24, 5, 8), "hull")]
	var spots := [Vector3(12, 0, 0), Vector3(-12, 0, 0), Vector3(1, 2.5, 0), Vector3(7, 0, -4), Vector3(7, 0, 4),
		Vector3(-7, 0, -4), Vector3(-7, 0, 4)]
	for i in spots.size() if not mats.is_empty() else 0:
		var f := _box(Vector3(0.3, 0.3, 0.3), str(mats[i % mats.size()]))
		f.position = spots[i]
		meshes.append(f)
	if panes:
		var pane := _box(Vector3(2.0, 0.12, 0.02), "p3_hwin")
		pane.position = Vector3(0, 1, 4.02)
		meshes.append(pane)
	for mi in meshes:
		body.add_child(mi)
	if panes:
		meshes.append_array(IDLE.split_windows(meshes, func(_mi) -> float: return 1.0))
	fx.add_ship(sid, body, {"faction": faction, "cls": cls, "size": 0.8, "meshes": meshes, "shielded": false})
	fx._later.clear()
	fx.step(0.05)
	return fx.ship(sid)


func _hull_of(code: String) -> PackedStringArray:
	for key in HT.AI_HULLS:
		if HT.AI_HULLS[key] == code:
			return PackedStringArray(str(key).split("|"))
	return PackedStringArray()


# 1. the selectors
func _fixtures() -> void:
	check(ONCE_DARK.size() == 9, "nine once-dark hulls are covered")
	for code in ONCE_DARK:
		var who := _hull_of(code)
		check(who.size() == 2, "%s is an installed hull" % code)
		if who.size() != 2:
			continue
		for nm in ONCE_DARK[code]:
			var mat := StandardMaterial3D.new()
			mat.resource_name = nm
			check(not IDLE.is_lamp_material(mat, who[0]) and IDLE.lamp_tier(mat, who[0]) == 1 and IDLE.lamp_tier(mat, "eclipse") == -1,
				"%s: %s is a fixture of its own faction only" % [code, nm])
		var s = _ship(code, who[0], who[1], ONCE_DARK[code])
		var rows: Array = s._idle.get("rows", [])
		check(rows.size() == BAND[who[1]], "%s (%s): %d running lamps" % [code, who[1], rows.size()])
		fx.remove_ship(code)
	# the engine map glow and the drive glass are never lamps
	for row in [["C15s_23_glow", "hullbreakers"], ["ithar_glow_gw_drive", "glasswrights"], ["ithar_glow_gw_reflector", "glasswrights"], ["p3_slit_b", "sunward"]]:
		var mat := StandardMaterial3D.new()
		mat.resource_name = row[0]
		check(IDLE.lamp_tier(mat, row[1]) == -1, "%s is no lamp on the %s" % row)
	var seen := 0
	for key in HT.AI_HULLS:
		if not str(key).begins_with("eclipse|"):
			continue
		var code: String = HT.AI_HULLS[key]
		seen += int(code in ECLIPSE)
		var s = _ship(code, "eclipse", str(key).get_slice("|", 1), ["p3_glow", code + "_glow"])
		check(s._idle.is_empty() and s._idle_lamps.is_empty(), "%s: an Eclipse hull stays lampless" % code)
		fx.remove_ship(code)
	check(seen == ECLIPSE.size(), "all five Eclipse hulls are covered")


# 2. size, count and colour
func _counts() -> void:
	check(is_equal_approx(IDLE.LAMP_SIZE, SIZE), "the lamp size is %.2f units" % SIZE)
	for faction in IDLE.MOTIONS:
		var m: Dictionary = IDLE.motion_of(faction)
		check(not str(m["name"]).contains("strobe") and not str(m["name"]).contains("nav"), "%s: no navigation strobe (%s)" % [faction, m["name"]])
		if faction in IDLE.LAMPLESS:
			continue
		for cls in BAND:
			var s = _ship("n", faction, cls, ["lamp"])
			s._idle_lamps = [Vector3(12, 0, 0), Vector3(-12, 0, 0), Vector3(1, 2.5, 0), Vector3(7, 0, -4), Vector3(7, 0, 4),
				Vector3(-7, 0, -4), Vector3(-7, 0, 4)].map(func(p: Vector3) -> Dictionary: return {"p": p, "n": Vector3.ZERO, "tier": 0})
			s._idle_key = -1
			fx.step(0.05)
			var rows: Array = s._idle.get("rows", [])
			var same := not rows.is_empty()
			var red := false
			var green := false
			for r in rows:
				same = same and is_equal_approx(float(r["s0"]), SIZE) and is_equal_approx(float(r["s1"]), SIZE)
				var c: Color = r["col"]
				red = red or (c.r > 0.5 and c.g < c.r * 0.35 and c.b < c.r * 0.35)
				green = green or (c.g > 0.5 and c.r < c.g * 0.5 and c.b < c.g * 0.6)
			if rows.size() != BAND[cls] or not same or (red and green):
				check(false, "%s %s: %d lamps of %d, one size %s, red and green %s" % [faction, cls, rows.size(), BAND[cls], same, red and green])
			fx.remove_ship("n")
		check(true, "%s: 2, 3 or 4 lamps by class, each %.2f units, no red and green pair" % [faction, SIZE])


# 2, the Directorate's rhythm, read from the rows its ships build (issue 4175 review: a renamed strobe is still a strobe)
func _meridian_rhythm() -> void:
	for cls in ["Frigate", "Cruiser", "Battleship"]:
		var s = _ship("r", "meridian", cls, ["p3_hwin"])
		var rows: Array = s._idle.get("rows", [])
		check(rows.size() == BAND[cls], "meridian %s: %d lamps to time" % [cls, rows.size()])
		if rows.size() != BAND[cls]:
			fx.remove_ship("r")
			continue
		var slow := true
		var starts := {}
		for r in rows:
			slow = slow and float(r["life"]) >= 3.0 and float(r["life"]) >= float(r["period"]) * 0.5
			starts[snappedf(float(r["t"]), 0.001)] = int(starts.get(snappedf(float(r["t"]), 0.001), 0)) + 1
		check(slow, "meridian %s: each lamp swells for %.1f s of every %.1f, not a flash" % [cls, rows[0]["life"], rows[0]["period"]])
		check(starts.size() < rows.size() and starts.size() <= 2, "meridian %s: %d lamps start at %d moments, so no light runs round the hull" % [cls, rows.size(), starts.size()])
		var gap := 0
		for k in 200:
			var t := float(rows[0]["period"]) * float(k) / 200.0
			var lit := rows.any(func(r) -> bool: return fposmod(t - float(r["t"]), float(r["period"])) < float(r["life"]))
			gap += int(not lit)
		if cls != "Frigate":   # an escort has one pair, which rests between swells
			check(gap == 0, "meridian %s: one swell overlaps the next, the ship never blinks dark" % cls)
			var sides := rows.filter(func(r) -> bool: return absf(float(r["p"].z)) > 2.0)
			check(sides.size() == 2 and float(sides[0]["p"].z) * float(sides[1]["p"].z) < 0.0 and is_equal_approx(float(sides[0]["t"]), float(sides[1]["t"])),
				"meridian %s: port and starboard swell together" % cls)
		fx.reduce_flashing = true
		fx.step(0.05)
		var soft: Array = s._idle.get("rows", [])
		check(soft.size() == rows.size() and float(soft[0]["period"]) > float(rows[0]["period"]) * 1.2 and float(soft[0]["life"]) > float(rows[0]["life"]) * 1.2
			and float(soft[0]["i"]) < float(rows[0]["i"]), "meridian %s: Reduce flashing slows and dims the swell" % cls)
		fx.reduce_flashing = false
		fx.step(0.05)
		fx.remove_ship("r")


# 3. a fixture buried in the hull still gives a lamp the battle camera can see
func _seats() -> void:
	var s = _ship("seat", "sunward", "Cruiser", [])
	for p in [Vector3(4, 1.5, 0), Vector3(-6, 0, 3.2), Vector3(11, -0.5, 0)]:
		var seat: Dictionary = IDLE._seat(s.hull, p, Vector3.RIGHT, Vector3.RIGHT)
		var at: Vector3 = (seat["p"] as Vector3) + (seat["n"] as Vector3) * IDLE.LAMP_SIZE * IDLE.LAMP_LIFT
		check(not AABB(Vector3(-12, -2.5, -4), Vector3(24, 5, 8)).has_point(at) and IDLE._seen(s.hull, seat) >= IDLE.VIEWS / 2,
			"a fixture inside the hull at %s seats its lamp outside at %s" % [p, at.snapped(Vector3.ONE * 0.01)])
	fx.remove_ship("seat")


# What one window mesh holds: {lit, dim, dark, marks}. A mesh without its counts fails the check.
func _rooms(node: MeshInstance3D) -> Dictionary:
	if node.mesh.has_meta(IDLE.WINDOW_META):
		return node.mesh.get_meta(IDLE.WINDOW_META)
	check(false, "window mesh %s carries its room counts" % node.name)
	return {"lit": 0, "dim": 0, "dark": 0, "marks": 0}


# Every window cell mesh under a node.
func _window_nodes(under: Node) -> int:
	return under.find_children("*", "MeshInstance3D", true, false).filter(func(n: Node) -> bool: return n.has_meta(IDLE.WINDOW_META)).size()


# The drawn size of every cell of one window mesh (the hairline marks after the lit cells left out).
func _cell_sizes(node: MeshInstance3D, k: float) -> Array:
	var out: Array = []
	var made := _rooms(node)
	for si in node.mesh.get_surface_count():
		var vs: PackedVector3Array = node.mesh.surface_get_arrays(si)[Mesh.ARRAY_VERTEX]
		var n: int = int(made["lit"]) if (node.mesh as ArrayMesh).surface_get_name(si) == "lit" else vs.size() / 4
		for q in n:
			out.append(Vector2(vs[q * 4].distance_to(vs[q * 4 + 1]), vs[q * 4 + 1].distance_to(vs[q * 4 + 2])) * k)
	return out


func _peak(mat: Material) -> float:
	var b := mat as BaseMaterial3D
	var c := b.emission.srgb_to_linear()
	return maxf(c.r, maxf(c.g, c.b)) * b.emission_energy_multiplier


# The stored settings a material compiles and draws with, its glow strength and name left out.
func _settings(mat: Material) -> String:
	var out := PackedStringArray()
	for p in mat.get_property_list():
		if int(p["usage"]) & PROPERTY_USAGE_STORAGE and not str(p["name"]) in ["emission_energy_multiplier", "resource_name", "resource_path", "script"] \
				and not str(p["name"]).begins_with("metadata/"):
			out.append("%s=%s" % [p["name"], mat.get(p["name"])])
	return "|".join(out)


# 4. the windows, on panes as long as each class draws them
func _cells() -> void:
	check(IDLE.CELL_SIZE.is_equal_approx(CELL), "the cell is %.3f by %.3f units" % [CELL.x, CELL.y])
	var lo := Vector2.INF
	var hi := -Vector2.INF
	for row in [["Frigate", 6.4, 0.9], ["Destroyer", 9.0, 1.2], ["Cruiser", 13.0, 1.6], ["Battleship", 21.0, 2.4], ["Super-dreadnought", 33.0, 3.6]]:
		var k: float = row[1]
		var holder := Node3D.new()
		world.add_child(holder)
		holder.scale = Vector3.ONE * k
		var panes: Array = []
		for i in 6:
			var pane := _box(Vector3(float(row[2]), 0.1, 0.02) / k, "p3_hwin" if i % 2 == 0 else "p3_hwin_hull.001")
			pane.position = Vector3(0, i * 0.5, 2) / k
			holder.add_child(pane)
			panes.append(pane)
		var before := _settings(panes[0].get_active_material(0))
		var cells: Array = IDLE.split_windows(panes, func(_mi) -> float: return k)
		check(cells.size() == panes.size(), "%s: every pane gets its cells" % row[0])
		var sizes: Array = []
		var made := {"lit": 0, "dim": 0, "dark": 0}
		var peak := 0.0
		var plain := true
		var sig := PackedStringArray()
		for node: MeshInstance3D in cells:
			sizes.append_array(_cell_sizes(node, k))
			for kind in made:
				made[kind] += int(_rooms(node)[kind])
			sig.append(str(_rooms(node)))
			for si in node.mesh.get_surface_count():
				peak = maxf(peak, _peak(node.get_active_material(si)))
				plain = plain and node.get_active_material(si) is BaseMaterial3D and _settings(node.get_active_material(si)) == before
		for v: Vector2 in sizes:
			lo = lo.min(v)
			hi = hi.max(v)
		var rooms: int = made["lit"] + made["dim"] + made["dark"]
		var glass := _peak(panes[0].get_active_material(0))
		check(peak > 0.5 and peak <= PEAK and glass < 0.05, "%s: lit rooms peak at %.2f linear (at most %.2f), the glass between at %.3f" % [row[0], peak, PEAK, glass])
		check(plain, "%s: the cells draw with the pane's own material, only its glow strength differs (no new shader)" % row[0])
		check(made["lit"] > made["dim"] and made["dim"] + made["dark"] > 0, "%s: %d rooms, %d lit, %d dim, %d dark" % [row[0], rooms, made["lit"], made["dim"], made["dark"]])
		check(float(row[2]) - float(rooms / 12) * CELL.x >= float(rooms / 12 - 1) * IDLE.MULLION, "%s: a dark bar stands between two cells" % row[0])
		# a second call adds nothing, and neither does splitting a copy of the split hull
		var twice: Array = IDLE.split_windows(panes, func(_mi) -> float: return k)
		check(twice.is_empty() and _window_nodes(holder) == panes.size(), "%s: a second split adds no window mesh (%d for %d panes)" % [row[0], _window_nodes(holder), panes.size()])
		var copy := holder.duplicate()
		world.add_child(copy)
		var copied: Array = IDLE.split_windows(copy.find_children("*", "MeshInstance3D", true, false), func(_mi) -> float: return k)
		check(copied.is_empty() and _window_nodes(copy) == panes.size(), "%s: splitting a copied hull adds no window mesh (%d for %d panes)" % [row[0], _window_nodes(copy), panes.size()])
		copy.free()
		# the same hull lights the same rooms on a fresh build
		for node in cells:
			node.free()
		for pane in panes:
			pane.set_surface_override_material(0, null)
		IDLE.clear_static()
		var again := PackedStringArray()
		for node in IDLE.split_windows(panes, func(_mi) -> float: return k):
			again.append(str(_rooms(node)))
		check(again == sig, "%s: a rebuild lights the same rooms" % row[0])
		holder.free()
	_same_size(lo, hi, "stand-in classes")
	var other := _box(Vector3(2, 0.1, 0.02), "p3_window")
	check(IDLE.split_windows([other], func(_mi) -> float: return 1.0).is_empty(), "another faction's window is left alone")
	other.free()


func _same_size(lo: Vector2, hi: Vector2, who: String) -> void:
	check(hi.x <= lo.x * 1.1 and hi.y <= lo.y * 1.1 and absf(hi.x - CELL.x) <= CELL.x * 0.1 and absf(hi.y - CELL.y) <= CELL.y * 0.1,
		"%s: cells measure %.4f to %.4f by %.4f to %.4f units (within 10 percent)" % [who, lo.x, hi.x, lo.y, hi.y])


# ShipView hands the cells to everything that treats its meshes as hull, for the Directorate only.
func _view_wiring() -> void:
	for fac in ["meridian", "sunward"]:
		var view = SV.new()
		world.add_child(view)
		view.set_process(false)
		view.fac = fac
		view.a4 = true
		view.hull = Node3D.new()
		view.add_child(view.hull)
		view.hull.scale = Vector3.ONE * 4.0
		var pane := _box(Vector3(0.5, 0.025, 0.005), "p3_hwin")
		view.hull.add_child(pane)
		view.meshes = [pane]
		view._split_windows()
		if fac == "meridian":
			check(view.meshes.size() == 2 and view.meshes[1].has_meta(IDLE.WINDOW_META), "ShipView adds the window cells to the hull's meshes")
			if view.meshes.size() == 2:
				var sizes := _cell_sizes(view.meshes[1], 4.0)
				check(not sizes.is_empty() and absf(sizes[0].x - CELL.x) < 0.002, "ShipView passes the fitted scale")
		else:
			check(view.meshes.size() == 1, "ShipView splits no other faction's panes")
		view.free()


# 5. lamps and windows on the death timeline
func _blackout(faction: String, cls: String, breaker: bool) -> void:
	var s = _ship("k", faction, cls, ["p3_hwin" if faction == "meridian" else "p3_frost"], faction == "meridian")
	var node: Node3D = s._idle["node"]
	check(node.visible, "%s %s: the lamps are on before the death" % [faction, cls])
	var t0 := Time.get_ticks_msec()
	while s.death_big and Time.get_ticks_msec() - t0 < 30000:
		if s.has_meta("cut_job") and (s.get_meta("cut_job") as Dictionary).get("built", false):
			break
		fx.step(1.0 / 60.0)
		await process_frame
	fx.death("k", "blast")
	if not breaker:
		fx.step(1.0 / 60.0)
		check(not s.has_meta("death_blackout_at") and not node.visible, "%s %s: no breaker, the lamps go out as it dies" % [faction, cls])
		fx.remove_ship("k")
		return
	check(s.has_meta("death_blackout_at"), "%s %s: the death books its breaker" % [faction, cls])
	var at := float(s.get_meta("death_blackout_at")) if s.has_meta("death_blackout_at") else 0.0
	var start: float = fx.now
	var early := 0
	var late := 0
	var split := 0
	var lit_frames := 0
	while fx.now < at + 0.5:
		fx.step(1.0 / 60.0)
		await process_frame
		if not is_instance_valid(node):
			break
		var on: bool = node.visible
		lit_frames += int(on)
		early += int(not on and fx.now < at)
		late += int(on and fx.now >= at)
		if s.has_meta("death_power_sent"):
			var sent: PackedFloat64Array = s.get_meta("death_power_sent")
			for i in sent.size() / 3:
				split += int((sent[i * 3] > 0.5) != on)
	check(at > start + 0.1 and lit_frames > 5, "%s %s: the breaker trips %.2f s into the death, lamps lit for %d frames" % [faction, cls, at - start, lit_frames])
	check(early == 0 and late == 0, "%s %s: the lamps never go early (%d) or stay on after the breaker (%d)" % [faction, cls, early, late])
	check(split == 0, "%s %s: the hull's windows and the lamps change on the same frame (%d apart)" % [faction, cls, split])
	fx.remove_ship("k")


# 6. the built ship files
func _built_hulls() -> void:
	var lo := Vector2.INF
	var hi := -Vector2.INF
	var seen := 0
	for key in HT.AI_HULLS:
		var fac := str(key).get_slice("|", 0)
		var cls := str(key).get_slice("|", 1)
		if fac in ["craft", "obj"] or not ResourceLoader.exists("res://gen/ships/%s.scn" % HT.AI_HULLS[key]):
			continue
		seen += 1
		var view = SV.new()
		world.add_child(view)
		view.setup({"id": "b" + str(key), "fac": fac, "cls": cls, "size": 1.0, "squadron": false, "facing": 0}, Vector3.ZERO)
		var h = HULL.new()
		h.code = view.code
		h.fx_class = cls
		h.analyse(view, view.meshes, 7)
		var got: Array = IDLE.spots(h, IDLE.motion_of(fac), false, IDLE.lamp_points(view, view.meshes, h.L, fac))
		check(got.size() == (0 if fac in IDLE.LAMPLESS else BAND[cls]), "%s (%s): %d running lamps on the built hull" % [view.code, cls, got.size()])
		for mi in view.meshes:
			if mi.has_meta(IDLE.WINDOW_META):
				for v: Vector2 in _cell_sizes(mi, (view.global_transform.affine_inverse() * mi.global_transform).basis.get_scale().x):
					lo = lo.min(v)
					hi = hi.max(v)
		if fac == "meridian":
			var cells := _window_nodes(view)
			var listed: int = view.meshes.size()
			view._split_windows()
			var copy: Node3D = view.hull.duplicate()
			world.add_child(copy)
			IDLE.split_windows(copy.find_children("*", "MeshInstance3D", true, false), func(_mi) -> float: return 1.0)
			check(cells > 0 and _window_nodes(view) == cells and view.meshes.size() == listed and _window_nodes(copy) == cells,
				"%s: splitting again, or splitting a copy, keeps %d window meshes" % [view.code, cells])
			copy.free()
		view.free()
	if seen == 0:
		print("  note: no built ship files in this checkout, section 6 not run")
	elif lo.x < INF:
		_same_size(lo, hi, "the built Directorate hulls")
