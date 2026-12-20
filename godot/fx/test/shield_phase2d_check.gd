extends SceneTree
# Issue 4149 (Phase 2D; parts of 3978 and 4125): the crisp shield cage and its refraction pass.
#  1. Maps: all four shielded factions bind their own field, detail and wave bakes, with mipmaps, and the cage decodes the
#     distance field with the range it was packed with.
#  2. Shader: no wrapped angle and no code-drawn cells; light adds up by the strongest hit; the cage never reads the screen.
#  3. Wave: the front only ever moves outward, and once the contact splash is over it crosses at most 1.5 pixels a frame at
#     the battle camera (170 units, 1080 lines, 60 frames a second).
#  4. Far side and rest: nothing past the struck half, nothing drawn at rest.
#  5. Refraction: top quality only, its own mesh on the cage's shape, hidden until a booked heavy hit lands, gone within
#     0.6 s, four ships at once, none under Reduce Motion or on a busy frame, and it follows the cage through its life.
#     A macro shell at exactly the threshold bends the view; a booked hit holds no turn while it waits and each burst asks
#     the director afresh; a hull that is gone never bends the view again while its shield collapse plays out.
#  6. Cells: every cell of the full-size bake has one ID and one centre, and both shaders read them there, unfiltered. On a
#     real renderer (not headless) the cage's own cell code is drawn flat at four sizes and compared pixel by pixel with the
#     bake: each cell lets go at one time, with no neighbour's ID in it, and cells too small to draw fade to one even sheet.
#  7. Shatter: the break's patch lies on the skin the ship draws, on a waist (a saddle) as well as on a flank.
const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const SH := preload("res://fx/fx_shaders.gd")
const CAGE := preload("res://fx/fx_shield_cage.gd")
const COMBAT_VFX := preload("res://fx/fx_combat_vfx.gd")
const SHIELD_LAYER := preload("res://fx/layers/shield.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const MANIFEST := "res://fx/atlases/shields/bake_manifest_phase2d.json"
const FRAME := 1.0 / 60.0
const CAM := 170.0
const FRONT_PX := 1.5       # pixels a frame
const CORNER_OFF := 0.15    # hull units
const PROBE_PX := 128                              # the drawn cells' picture, pixels a side
const PROBE_Z := 5.0                               # and where it lies in the hull, hull units
const PROBE_RAD := 20.0
const PROBE_DIR := Vector3(0.6, 0.48, 0.64)        # the killing blow's side
const SWEEP_MS := 1145.0                           # the collapse crosses the whole cage in this time (brk_close less 0.08 s)
const SPREAD := 0.001                              # a half float's step and a bit: a cell's pixels all agree
const PROBE_SHARE := 0.002                         # pixels on a cell's very edge may round to the cell next door

var failures := 0


func _init() -> void:
	GUARD.arm(self, "shield_phase2d_check")
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: " + msg)
	else:
		print("  ok: " + msg)


func _new_fx(world: Node3D, cam: Camera3D, quality: String) -> FX:
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"camera": cam, "quality": quality, "shake": 0.0})
	return fx


# A cruiser-sized hull: one box, or (waist) two blocks joined by a thin neck, so the skin has a saddle between them.
func _hull(world: Node3D, fx: FX, sid: String, faction: String, pos: Vector3, waist := false):
	var body := Node3D.new()
	world.add_child(body)
	body.position = pos
	var parts := [[Vector3.ZERO, Vector3(18.0, 4.0, 6.0)]]
	if waist:
		parts = [[Vector3(-7.0, 0.0, 0.0), Vector3(8.0, 5.0, 7.0)], [Vector3(7.0, 0.0, 0.0), Vector3(8.0, 5.0, 7.0)], [Vector3.ZERO, Vector3(7.0, 1.2, 1.2)]]
	var made: Array = []
	for part in parts:
		var mi := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = part[1]
		mi.mesh = box
		mi.position = part[0]
		body.add_child(mi)
		made.append(mi)
	fx.add_ship(sid, body, {"faction": faction, "cls": "Cruiser", "size": 0.85, "meshes": made, "shielded": true})
	return fx.ship(sid)


func _maps(world: Node3D, fx: FX) -> Array:
	print("1. maps")
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(MANIFEST))
	var rows: Dictionary = parsed.get("surfaces", {}) if parsed is Dictionary else {}
	_check(rows.size() == CAGE.FACTIONS.size() * CAGE.MAPS.size(), "the bake manifest lists %d maps" % rows.size())
	var ships: Array = []
	for i in CAGE.FACTIONS.size():
		var fac: String = CAGE.FACTIONS[i]
		var s = _hull(world, fx, "p2d_" + fac, fac, Vector3((i - 1.5) * 40.0, 0.0, 0.0))
		ships.append(s)
		for map: String in CAGE.MAPS:
			var tex := s._shield_mat.get_shader_parameter("shield_" + map) as Texture2D
			var image: Image = tex.get_image() if tex != null else null
			_check(tex != null and tex.resource_path == CAGE.map_path(i, map) and tex.resource_path.contains(fac),
				"%s binds its own %s map" % [fac, map])
			_check(image != null and image.has_mipmaps(), "%s %s map carries mipmaps" % [fac, map])
		var field: Dictionary = rows.get("shield_%s_field" % fac, {})
		_check(is_equal_approx(float(field.get("dist_range_tile", -1.0)), CAGE.FIELD_RANGE[i]),
			"%s field decodes with the range it was packed with (%.3f)" % [fac, CAGE.FIELD_RANGE[i]])
		_check(int(s._shield_mat.get_shader_parameter("style")) == i, "%s draws with its own cell style" % fac)
	var scoped: Dictionary = CAGE.warm_paths_for(["meridian"], true)
	_check(scoped.size() == 4 and scoped.has(CAGE.map_path(1, "field")) and not scoped.has(CAGE.map_path(0, "field")),
		"a battle prefetches only the maps of the factions in it")
	_check(CAGE.warm_paths_for(["eclipse", "chorus"], true).is_empty(), "a battle without shields prefetches none")
	return ships


func _shader_text() -> void:
	print("2. shader")
	for row in [["cage", CAGE.SHADER], ["refraction", CAGE.REFRACT]]:
		var code: String = row[1]
		for word in ["atan(", "hex2", "vor3", "glow_all", "fwidth(de"]:
			_check(not code.contains(word), "the %s shader has no %s" % [row[0], word])
		_check(code.contains("texelFetch(shield_field") and code.contains("blend_add"), "the %s shader reads a cell's own texel and adds light" % row[0])
		_check(code.contains(CAGE.WAVE_LIB), "the %s shader shares the one wave" % row[0])
	var reader := CAGE.SHADER.substr(CAGE.SHADER.find("Cell read_cells("))
	reader = reader.left(reader.find("return c;"))
	_check(reader.contains("textureGrad(shield_field, uv, gx, gy)") and reader.contains("f.r * range") and reader.contains("cell_at(uv)")
		and not reader.contains("f.g") and not reader.contains("f.b"), "only the distance to a cell's edge is ever filtered, never its ID or centre")
	_check(not CAGE.REFRACT.contains("textureGrad(shield_field") and CAGE.REFRACT.contains("cell_at(plane_uv(top, lp)).yz / S_FREQ[style]) * cell_lod(fp)"),
		"the bend steps by the same centre, faded alike")
	_check(not CAGE.SHADER.contains("fract(cell.id") and CAGE.SHADER.count("cell.key") == CAGE.SHADER.count("cell.lod"),
		"what hashes an ID fades its result, so cells too small to draw never blink as one")
	_check(CAGE.SHADER.contains("hemi = max(hemi,") and CAGE.SHADER.contains("contact = max(contact,")
		and not CAGE.SHADER.contains("hemi +=") and not CAGE.SHADER.contains("contact +="),
		"six hits on one face glow as much as the strongest, never the sum")
	_check(CAGE.SHADER.contains("sum += flip4(shield_heat,") and CAGE.SHADER.count("shield_heat") == 2,
		"the contact splash is only ever read turned eight ways, so the bake's Meridian hexes show on no faction")
	_check(not CAGE.SHADER.contains("hint_screen_texture") and CAGE.REFRACT.contains("hint_screen_texture"),
		"only the refraction pass reads the screen")
	_check(CAGE.SHADER.contains("float face = dot(un, hn);") and CAGE.SHADER.contains("hemi = max(hemi, smoothstep(0.0, 0.85, face) * fade"),
		"the struck half's glow follows the curve mirrored in part 4")
	var gate := CAGE.SHADER.find("if (face <= 0.0) { continue; }")
	_check(gate > 0 and gate < CAGE.SHADER.find("hemi = max(hemi,") and gate < CAGE.SHADER.find("I += (ring")
		and gate < CAGE.SHADER.find("contact = max(contact,"), "the far half leaves each hit before any of its light")


func _wave() -> void:
	print("3. wave")
	var unit_px := 2.0 * CAM * tan(deg_to_rad(22.5)) / 1080.0
	var worst_row := ""
	var worst := 0.0
	var steady := true
	# [name, spread, life]: the shipped hit bodies, held to the cage's cap of 0.6 of a capital's shield radius (9.6 units)
	for row in [["torpedo", 9.6, 1.15], ["macro shell", 9.6, 0.66], ["gauss", 6.75, 0.45], ["light", 5.0, 0.6], ["break", 4.0, 0.5]]:
		var last := -1.0
		var fastest := 0.0
		var fastest_all := 0.0
		for k in int(float(row[2]) / FRAME) + 2:
			var at := CAGE.wave_front(k * FRAME, row[2], row[1])
			steady = steady and at >= last
			if last >= 0.0:
				var px := (at - last) / unit_px
				fastest_all = maxf(fastest_all, px)
				if k * FRAME > CAGE.SPLASH_T:
					fastest = maxf(fastest, px)
			last = at
		print("   %s: %.2f px a frame after the splash, %.2f px on its first frame" % [row[0], fastest, fastest_all])
		if fastest > worst:
			worst = fastest
			worst_row = row[0]
	_check(steady, "every wave front only moves outward")
	_check(worst <= FRONT_PX, "the fastest front (%s) crosses %.2f px a frame at the battle camera (at most %.1f)" % [worst_row, worst, FRONT_PX])


func _rest_and_far_side(fx: FX, ships: Array) -> void:
	print("4. far side and rest")
	for k in 3:
		fx.step(0.1)
	for s in ships:
		_check(not s._shield_mi.visible and (s._shield_refract_mi == null or not s._shield_refract_mi.visible), "%s: nothing drawn at rest" % s.faction)
		var pt: Dictionary = s.shield_point(s.root.global_position + Vector3(0.0, 2.0, 60.0))
		var lp: Vector3 = pt["local"]
		for i in 6:
			s.shield_hit(fx, lp, fx.now, 2.2, 16.0, 0.66, 0.8)
		fx.step(0.05)
		_check(s._shield_mi.visible, "%s: a hit shows the cage" % s.faction)
		var rad: Vector3 = s.hull.shield_radii()
		var hn := (lp / rad).normalized()
		var verts: PackedVector3Array = s._shield_mi.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		var near := 0
		var far := 0
		var far_light := 0.0
		var edge_light := 0.0
		for v in verts:
			var face := (v / rad).normalized().dot(hn)
			var glow := smoothstep(0.0, 0.85, face)   # without the shader's gate: the curve alone is zero past the edge
			if face <= 0.0:
				far += 1
				far_light = maxf(far_light, glow)
			else:
				near += int(glow > 0.0)
				if face < 0.05:
					edge_light = maxf(edge_light, glow)
		_check(near > 0 and far > 0 and far_light == 0.0 and edge_light < 0.02,
			"%s: %d points of the struck half glow, %d of the far half stay at zero, and the edge between is soft" % [s.faction, near, far])
	for k in 12:
		fx.step(0.1)
	for s in ships:
		_check(not s._shield_mi.visible, "%s: clear again after the hits" % s.faction)


func _refraction(world: Node3D, cam: Camera3D, plain: Array) -> void:
	print("5. refraction")
	for s in plain:
		if s._shield_refract_mi != null:
			_check(false, "%s builds no refraction pass below the top quality" % s.faction)
	var fx := _new_fx(world, cam, "max")
	var ships: Array = []
	for i in 6:
		ships.append(_hull(world, fx, "rf_%d" % i, CAGE.FACTIONS[i % 4], Vector3((i % 3) * 30.0, 0.0, 60.0 + (i / 3) * 30.0)))
	var s = ships[0]
	var mi: MeshInstance3D = s._shield_refract_mi
	_check(mi != null and mi.get_parent() == s._shield_mi and mi.mesh == s._shield_mi.mesh and mi.transform.is_equal_approx(Transform3D.IDENTITY),
		"the pass is its own node on the cage's mesh and place")
	if mi == null:
		return
	var mat := mi.material_override as ShaderMaterial
	_check(mat.render_priority == -20 and mat.shader.code.contains("blend_add") and mat.shader.code.contains("cull_back"),
		"it adds light before every other effect (priority %d)" % mat.render_priority)
	_check(s._shield_mat.next_pass == null and mat.next_pass == null, "nothing hangs on a next pass")
	var lp: Vector3 = s.shield_point(s.root.global_position + Vector3(0.0, 2.0, 60.0))["local"]
	fx.step(0.05)
	_check(not mi.visible, "hidden at rest")
	s.shield_hit(fx, lp, fx.now, 1.0, 12.0, 0.6, 0.8)
	fx.step(0.02)
	_check(s._shield_mi.visible and not mi.visible, "a light hit draws the cage and bends nothing")
	for k in 8:
		fx.step(0.1)
	# the smallest macro shell, fired down the battle's own path: its strength is 1.0 * 1.3, exactly the threshold
	_check(Vector4(1.0 * 1.3, 0.0, 0.0, 0.0).x < 1.3, "1.3 kept in 32 bits reads back a hair under 1.3")
	WEAP._shield_impact(fx, "macro", 2, s, s.shield_point(s.root.global_position + Vector3(0.0, 2.0, 60.0)), fx.now, Vector3.FORWARD,
		1.0, 0.0, false, false, false, false, Color.WHITE, 0.8)
	var stored := 0.0
	for w: Vector4 in s._hitw:
		stored = maxf(stored, w.x)
	fx.step(0.02)
	_check(absf(stored - 1.3) < 1e-6 and mi.visible, "a macro shell at exactly the threshold (%.9f) bends the view" % stored)
	for k in 8:
		fx.step(0.1)
	# a heavy hit booked half a second ahead
	var due: float = fx.now + 0.5
	s.shield_hit(fx, lp, due, 2.2, 16.0, 1.15, 0.8)
	var early := false
	while fx.now + FRAME < due - 1e-6:   # the frame that lands on it is not early
		fx.step(FRAME)
		early = early or mi.visible
	_check(not early, "a hit booked 0.5 s ahead stays hidden until it lands")
	var shown := 0
	var last_seen := -1.0
	for k in 60:
		fx.step(FRAME)
		if mi.visible:
			shown += 1
			last_seen = fx.now - due
	_check(shown > 20 and last_seen > 0.4 and last_seen <= 0.6, "it bends the view for %.2f s and hides itself" % last_seen)
	_check((fx.dstate["shield_refract"] as Dictionary).is_empty(), "its turn is handed back")
	# six ships struck in one frame
	for t in ships:
		t.shield_hit(fx, t.shield_point(t.root.global_position + Vector3(0.0, 2.0, 60.0))["local"], fx.now, 2.2, 16.0, 1.15, 0.8)
	fx.step(0.02)
	var first := ships.filter(func(t) -> bool: return t._shield_refract_mi.visible)
	fx.step(0.2)
	var later := ships.filter(func(t) -> bool: return t._shield_refract_mi.visible)
	_check(first.size() == CAGE.REFRACT_SHIPS and later == first, "six ships struck at once: %d bend the view, the same ones throughout" % first.size())
	for k in 12:
		fx.step(0.1)
	_bursts(fx, ships)
	# a busy frame, and Reduce Motion
	fx.director.note_volley(fx.now, "rf_5", "rf_4")   # the key shot is elsewhere
	fx.director.strain = 1.0
	s.shield_hit(fx, lp, fx.now, 2.2, 16.0, 1.15, 0.8)
	s._shield_mi.visible = true
	s._refract_step(fx)
	_check(not mi.visible, "a frame with no room to spare bends nothing away from the key shot")
	fx.director.reset()
	fx.step(FRAME)
	_check(not mi.visible, "and the bend never starts part way through that hit")
	for k in 12:
		fx.step(0.1)
	fx.reduce_motion = true
	s.shield_hit(fx, lp, fx.now, 2.2, 16.0, 1.15, 0.8)
	fx.step(0.02)
	_check(s._shield_mi.visible and not mi.visible, "Reduce Motion bends nothing")
	fx.reduce_motion = false
	fx.step(0.02)
	_check(mi.visible, "and it comes back with the setting")
	# the cage's life: a late skin, a hidden hull, a ship that leaves
	var arrays: Array = s._shield_mi.mesh.surface_get_arrays(0)
	s.install_shield_skin(arrays, Vector3.ZERO)
	_check(mi.mesh == s._shield_mi.mesh and bool(mat.get_shader_parameter("fitted_shape")), "a skin that arrives late reaches both")
	s._hide_attachments()
	_check(not mi.visible and not s._shield_mi.visible, "hiding the ship's attachments hides both")
	var claims: Dictionary = fx.dstate["shield_refract"]
	s.dead = true
	s.shield_hit(fx, lp, fx.now, 2.2, 16.0, 1.15, 0.8)
	fx.step(0.02)
	_check(mi.visible and claims.has(s.id), "a dying ship still on screen bends the view")
	s.set_meta("death_hidden", true)   # as fx_death does when the hull's last frame is over
	s.hide_live_hull()
	_check(not mi.visible and mi.get_parent() == s._shield_mi, "a dead hull takes both with it")
	var collapsing := true
	var came_back := false
	for k in 12:
		fx.step(0.02)
		collapsing = collapsing and s._shield_mi.visible
		came_back = came_back or mi.visible or claims.has(s.id)
	_check(collapsing and not came_back, "and 0.24 s on its shield is still collapsing, with no bend and no turn held")
	s.teardown(fx)
	_check(s._shield_refract_mi == null, "a ship that leaves drops its pass")
	_heavy(fx, ships[1], fx.now)
	fx.step(0.02)
	var had: bool = claims.has(ships[1].id)
	ships[1].teardown(fx)
	_check(had and not claims.has(ships[1].id), "and its turn, part way through a hit")
	await process_frame
	_check(not is_instance_valid(mi), "and its node is freed")
	_check(FX.ENCOUNTER_STATE.has("shield_refract"), "the turns reset with the encounter")
	fx.release()
	fx.queue_free()


static func _heavy(fx: FX, t, at: float) -> void:
	t.shield_hit(fx, t.shield_point(t.root.global_position + Vector3(0.0, 2.0, 60.0))["local"], at, 2.2, 16.0, 1.15, 0.8)


# Four ships, each with three heavy hits booked 1.6 s apart in one go, and a fifth struck while the four wait.
func _bursts(fx: FX, ships: Array) -> void:
	var four := ships.slice(0, 4)
	var bending := func() -> int: return four.filter(func(t) -> bool: return t._shield_refract_mi.visible).size()
	var claims: Dictionary = fx.dstate["shield_refract"]
	var start: float = fx.now
	for t in four:
		for k in 3:
			_heavy(fx, t, start + 1.6 * k)
	fx.step(FRAME)
	_check(bending.call() == 4 and claims.size() == 4, "four ships struck at once take the four turns")
	while fx.now < start + 0.8:
		fx.step(FRAME)
	_check(bending.call() == 0 and claims.is_empty(), "between their hits none of them holds a turn, with more hits booked")
	_heavy(fx, ships[4], fx.now)
	fx.step(FRAME)
	_check(ships[4]._shield_refract_mi.visible and claims.keys() == [ships[4].id], "so a fifth ship struck then bends the view")
	while fx.now < start + 1.55:
		fx.step(FRAME)
	# the second hits land on a busy frame, the third on a quiet one: the director is asked each time
	fx.director.note_volley(fx.now, "rf_5", "rf_4")
	fx.director.frame_ms = 60.0
	fx.director.strain = 1.0
	var refused: int = fx.director.counts.get("lens", [0, 0, 0])[1]
	var most := 0
	while fx.now < start + 1.8:
		fx.step(FRAME)
		most = maxi(most, bending.call())
	refused = fx.director.counts.get("lens", [0, 0, 0])[1] - refused
	_check(most == 0 and refused == 4 and claims.is_empty(), "their next hits, on a busy frame, are each refused once (%d)" % refused)
	fx.director.frame_ms = 0.0
	fx.director.strain = 0.0
	fx.director.reset()
	while fx.now < start + 3.15:
		fx.step(FRAME)
		most = maxi(most, bending.call())
	_check(most == 0, "a refused burst stays out to its end")
	while fx.now < start + 3.25:
		fx.step(FRAME)
	_check(bending.call() == 4, "and the hits after that, on a quiet frame, bend the view again")
	for k in 12:
		fx.step(0.1)
	_check(claims.is_empty(), "every turn is handed back")


static func _tri_distance(p: Vector3, a: Vector3, b: Vector3, c: Vector3) -> float:
	var n := (b - a).cross(c - a)
	if n.length_squared() > 1e-12:
		n = n.normalized()
		var q := p - n * n.dot(p - a)
		if (b - a).cross(q - a).dot(n) >= 0.0 and (c - b).cross(q - b).dot(n) >= 0.0 and (a - c).cross(q - c).dot(n) >= 0.0:
			return absf(n.dot(p - a))
	var best := INF
	for e in [[a, b], [b, c], [c, a]]:
		best = minf(best, Geometry3D.get_closest_point_to_segment(p, e[0], e[1]).distance_to(p))
	return best


# What the bake says about one point of a plane, read as the shaders' cell_at reads it: [ID, the way to the cell's centre in
# tiles, the texel corner that centre is].
static func _cell_at(field: Image, uv: Vector2) -> Array:
	var size := field.get_size()
	var at := (uv - uv.floor()) * Vector2(size)
	var px := Vector2i(at).min(size - Vector2i.ONE)
	var c := field.get_pixelv(px)
	px += Vector2i((Vector2(c.b - 0.5, c.a - 0.5) * 0.5 * Vector2(size)).round())
	c = field.get_pixelv((px + size) % size)
	px += Vector2i(1 if c.b >= 0.5 else -1, 1 if c.a >= 0.5 else -1)
	c = field.get_pixelv((px + size) % size)
	px += Vector2i(int(c.b >= 0.5), int(c.a >= 0.5))
	return [c.g, (Vector2(px) - at) / Vector2(size), (px + size) % size]


func _cells_baked() -> Array:
	print("6. cells")
	var rows: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(MANIFEST))["surfaces"]
	var fields: Array = []
	for i in CAGE.FACTIONS.size():
		var field: Image = (load(CAGE.map_path(i, "field")) as Texture2D).get_image()
		fields.append(field)
		var size := field.get_size()
		var seen := 0
		var found := {}   # centre -> how many points lead to it
		for y in range(3, size.y, 8):
			for x in range(3, size.x, 8):
				var corner: Vector2i = _cell_at(field, (Vector2(x, y) + Vector2(0.5, 0.5)) / Vector2(size))[2]
				found[corner] = int(found.get(corner, 0)) + 1
				seen += 1
		var cells := int(rows["shield_%s_field" % CAGE.FACTIONS[i]]["cells"])
		var counts := found.values()
		counts.sort()
		counts.reverse()
		var astray := 0   # points that lead anywhere but to one of the baked cells' centres
		for k in range(cells, counts.size()):
			astray += int(counts[k])
		_check(counts.size() >= cells and int(counts[cells - 1]) > 50 and astray <= seen * 0.001,
			"%s: from every point of the full-size bake's %d cells the same centre is found (%d of %d points astray)" % [CAGE.FACTIONS[i], cells, astray, seen])
	return fields


# The shader's own text up to the line that has read the cells, then a picture of what it read: the ID, the moment the cell
# lets go (as a Meridian hex times it) and the fade.
static func _probe_code(code: String, last: String, centre: String, id: String, lod: String) -> String:
	var at := code.find(last)
	return code.left(at + last.length()) + "\n\tALBEDO = vec3(%s, (1.0 - dot(snorm(%s / rad), vec3(%.6f, %.6f, %.6f))) * 0.5 + (%s - 0.5) * 0.08, %s);\n}\n" % [
		id, centre, PROBE_DIR.normalized().x, PROBE_DIR.normalized().y, PROBE_DIR.normalized().z, id, lod]


# Draws the cells flat with a cell px pixels wide and compares every pixel with the bake.
# Returns [share of pixels that are not their own cell's, mean fade, the widest spread of let-go moments inside one cell].
func _draw_cells(view: SubViewport, code: String, style: int, field: Image, px: float, normal: Vector3, with_id: bool) -> Array:
	var sf: float = CAGE.S_FREQ[style]
	var cell: float = CAGE.CELL_TILE[style] / sf
	var cam: Camera3D = view.get_node("cam")
	var half := tan(deg_to_rad(cam.fov * 0.5))
	var away := cell / px * PROBE_PX * 0.5 / half
	cam.position = Vector3(0.0, 0.0, PROBE_Z + away)
	cam.far = away * 2.0
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE * away * half * 2.2
	quad.center_offset = Vector3(0.0, 0.0, PROBE_Z)
	var arrays := quad.get_mesh_arrays()
	var normals := PackedVector3Array()
	for k in 4:
		normals.append(normal.normalized())
	arrays[Mesh.ARRAY_NORMAL] = normals
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var mat := ShaderMaterial.new()
	mat.shader = Shader.new()
	mat.shader.code = code
	mat.set_shader_parameter("shield_field", load(CAGE.map_path(style, "field")))
	mat.set_shader_parameter("style", style)
	mat.set_shader_parameter("rad", Vector3.ONE * PROBE_RAD)
	mat.set_shader_parameter("fitted_shape", true)
	var mi: MeshInstance3D = view.get_node("cells")
	mi.mesh = mesh
	mi.material_override = mat
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	for k in 3:
		await RenderingServer.frame_post_draw
	var drawn := view.get_texture().get_image()
	var wrong := 0
	var fade := 0.0
	var first := {}
	var spread := 0.0
	var side := absf(normal.x) > absf(normal.z)
	for y in PROBE_PX:
		for x in PROBE_PX:
			var p := drawn.get_pixel(x, y)
			var lp := Vector3(((x + 0.5) / PROBE_PX * 2.0 - 1.0) * away * half, (1.0 - (y + 0.5) / PROBE_PX * 2.0) * away * half, PROBE_Z)
			var uv := Vector2(lp.y, lp.z) * sf if side else Vector2(lp.x, lp.y) * sf + Vector2(0.53, 0.29)
			var own := _cell_at(field, uv)
			var to: Vector2 = (own[1] as Vector2) / sf
			var centre := lp + (Vector3(0.0, to.x, to.y) if side else Vector3(to.x, to.y, 0.0))
			var id := lerpf(0.5, own[0], p.b)
			var when := (1.0 - lp.lerp(centre, p.b).normalized().dot(PROBE_DIR.normalized())) * 0.5
			if with_id:
				when += (id - 0.5) * 0.08
			fade += p.b
			if absf(p.g - when) > 0.0015 or (with_id and absf(p.r - id) > 0.006):
				wrong += 1
				continue
			var key := Vector2i(((uv + (own[1] as Vector2)) * Vector2(field.get_size())).round())   # the one centre it leads to
			var seen: Vector2 = first.get(key, Vector2(p.g, p.g))
			seen = Vector2(minf(seen.x, p.g), maxf(seen.y, p.g))
			first[key] = seen
			spread = maxf(spread, seen.y - seen.x)
	return [float(wrong) / (PROBE_PX * PROBE_PX), fade / (PROBE_PX * PROBE_PX), spread]


func _cells_drawn(world: Node3D, fields: Array) -> void:
	if DisplayServer.get_name() == "headless":
		print("   headless: the drawn cells need a real renderer, skipped")
		return
	var view := SubViewport.new()
	view.size = Vector2i(PROBE_PX, PROBE_PX)
	view.own_world_3d = true
	view.use_hdr_2d = true   # plain numbers: no sRGB curve, and half floats instead of 8 bits
	world.add_child(view)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color.BLACK
	view.add_child(env)
	var cam := Camera3D.new()
	cam.name = "cam"
	cam.fov = 10.0
	view.add_child(cam)
	cam.current = true
	var mi := MeshInstance3D.new()
	mi.name = "cells"
	view.add_child(mi)
	var code := _probe_code(CAGE.SHADER, "Cell cell = read_cells(lp, nl, lpx, lpy, fp);", "cell.centre", "cell.id", "cell.lod")
	var bend := _probe_code(CAGE.REFRACT, "* cell_lod(fp);", "centre", "0.5", "cell_lod(fp)")
	var own := code.substr(code.find("	ivec2 size = textureSize(shield_field, 0);"))
	own = own.left(own.find("\n}\n"))
	var smeared := code.replace(own, "	return vec3(texture(shield_field, uv).g, (texture(shield_field, uv).ba - 0.5) * 0.5);")
	var rough := code.replace(own, "	vec4 f = texelFetch(shield_field, ivec2(fract(uv) * 1024.0), 0);\n	return vec3(f.g, (f.ba - 0.5) * 0.5);")
	for i in CAGE.FACTIONS.size():
		var fac: String = CAGE.FACTIONS[i]
		var near: Array = await _draw_cells(view, code, i, fields[i], 24.0, Vector3.BACK, true)
		var far: Array = await _draw_cells(view, code, i, fields[i], 9.0, Vector3.BACK, true)
		var old: Array = await _draw_cells(view, smeared, i, fields[i], 9.0, Vector3.BACK, true)
		var stripes: Array = await _draw_cells(view, rough, i, fields[i], 24.0, Vector3.BACK, true)
		_check(near[0] <= PROBE_SHARE and far[0] <= PROBE_SHARE and near[1] > 0.99 and far[1] > 0.99 and maxf(near[2], far[2]) <= SPREAD,
			"%s: cells 24 and 9 pixels wide each keep their own ID and let go within %.1f ms (%.2f%% and %.2f%% of pixels astray)" % [
				fac, maxf(near[2], far[2]) * SWEEP_MS, near[0] * 100.0, far[0] * 100.0])
		_check(old[0] > 0.05, "%s: read through the mips, %.0f%% of those pixels would stray from their own cell" % [fac, old[0] * 100.0])
		_check(stripes[2] > SPREAD * 2.0, "%s: read once, with its 8-bit centre, a cell would let go in stripes over %.1f ms" % [fac, stripes[2] * SWEEP_MS])
		var seam: Array = await _draw_cells(view, code, i, fields[i], 24.0, Vector3(1.02, 0.0, 1.0), true)
		_check(seam[0] <= PROBE_SHARE and seam[1] > 0.99, "%s: where two planes meet a cell follows the stronger one alone (%.2f%% astray)" % [fac, seam[0] * 100.0])
		var half_way: Array = await _draw_cells(view, code, i, fields[i], 6.0, Vector3.BACK, true)
		var tiny: Array = await _draw_cells(view, code, i, fields[i], 3.0, Vector3.BACK, true)
		_check(half_way[0] <= PROBE_SHARE and absf(half_way[1] - 0.5) < 0.05 and tiny[0] == 0.0 and tiny[1] == 0.0,
			"%s: at 6 pixels the cells are %.0f%% on their own, at 3 pixels the sheet lets go evenly" % [fac, half_way[1] * 100.0])
		var bent: Array = await _draw_cells(view, bend, i, fields[i], 9.0, Vector3.BACK, false)
		_check(bent[0] <= PROBE_SHARE and bent[1] > 0.99, "%s: the bend steps by the same centres (%.2f%% astray)" % [fac, bent[0] * 100.0])
	view.queue_free()


func _shatter(world: Node3D, fx: FX) -> void:
	print("7. shatter")
	_check(COMBAT_VFX.SHADER_EMISSIVE.contains("in_uv = 1.0 - smoothstep(") and COMBAT_VFX.SHADER_VOLUMETRIC.contains("in_uv = 1.0 - smoothstep(")
		and SHIELD_LAYER.emissive_shader_code(load("res://fx/fx_weapons.gd")._weapon_shader_code(fx)).contains("in_uv = 1.0 - smoothstep("),
		"every surface patch fades to a round edge")
	var has_ripple := false
	for m in (COMBAT_VFX as GDScript).get_script_method_list():
		has_ripple = has_ripple or String(m["name"]) == "shield_ripple"
	_check(not has_ripple, "the floating ripple picture is gone")
	var saddles := 0
	for i in CAGE.FACTIONS.size():
		for waist in [false, true]:
			var s = _hull(world, fx, "sk_%d_%s" % [i, waist], CAGE.FACTIONS[i], Vector3((i - 1.5) * 40.0, 0.0, -80.0 if waist else -40.0), waist)
			var inv: Transform3D = s.xf().affine_inverse()
			var centre: Vector3 = s.hull.shield_centre()
			var faces: PackedVector3Array = s._shield_tm.get_faces()
			var worst := 0.0
			var least := INF
			for from in [Vector3(0.0, 2.0, 60.0), Vector3(6.0, 30.0, 40.0), Vector3(-60.0, 8.0, 12.0), Vector3(50.0, 20.0, -30.0), Vector3(0.0, 60.0, 4.0)]:
				var pt: Dictionary = s.shield_point(s.root.global_position + from)
				var frame: Dictionary = COMBAT_VFX.shield_surface_frame(s, pt["p"], pt["n"])
				var curve: Vector2 = frame["curve"]
				var half: float = minf(3.2, float(frame["max_extent"])) * 0.5
				least = minf(least, float(frame["max_extent"]))
				saddles += int(curve.x < -0.01 or curve.y < -0.01)
				for corner in COMBAT_VFX.SKIN_CORNERS:
					var sag := clampf(0.5 * half * half * (curve.x + curve.y), half * -0.9, half * 0.9)
					var at: Vector3 = inv * ((frame["pos"] as Vector3) + (frame["basis"] as Basis) * Vector3(corner.x * half, corner.y * half, -sag))
					at -= centre + s._shield_contact_offset
					var off := INF
					for f in range(0, faces.size(), 3):
						off = minf(off, _tri_distance(at, faces[f], faces[f + 1], faces[f + 2]))
					worst = maxf(worst, off)
			_check(worst <= CORNER_OFF, "%s %s: the shatter's corners lie within %.3f units of the skin (smallest patch %.2f across)" % [
				s.faction, "waist" if waist else "box", worst, least])
	_check(saddles > 0, "the patch bends inward where the skin does (%d contacts)" % saddles)
	var bare = _hull(world, fx, "sk_bare", "meridian", Vector3(0.0, 0.0, -120.0))
	bare._shield_tm = null
	var rad: Vector3 = bare.hull.shield_radii()
	var top: Dictionary = COMBAT_VFX.shield_surface_frame(bare, bare.to_world(bare.hull.shield_centre() + Vector3(0.0, rad.y, 0.0)), Vector3.UP)
	_check((top["curve"] as Vector2).x > 0.0 and (top["curve"] as Vector2).y > 0.0, "a ship without a fitted skin keeps the egg's curve")


func _run() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	cam.fov = 45.0
	world.add_child(cam)
	cam.look_at_from_position(Vector3(0, 130, 110), Vector3.ZERO)
	cam.current = true
	var fx := _new_fx(world, cam, "high")
	var ships := _maps(world, fx)
	_shader_text()
	_wave()
	_rest_and_far_side(fx, ships)
	await _refraction(world, cam, ships)
	await _cells_drawn(world, _cells_baked())
	_shatter(world, fx)
	fx.release()
	world.queue_free()
	await process_frame
	FX.clear_static()
	print("shield_phase2d_check: " + ("PASS" if failures == 0 else "FAIL (%d)" % failures))
	quit(1 if failures > 0 else 0)
