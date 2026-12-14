extends SceneTree
# Refs #3887. Move sockets while the pictures are still alive, then sample the
# material on each cooling beat. A log of intended positions alone can lie.
const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const BEATS := preload("res://fx/fx_death_beats.gd")
const MERIDIAN := preload("res://fx/layers/meridian.gd")
var failures := 0


func _init() -> void:
	GUARD.arm(self, "death_aftermath_3887_check")
	_run.call_deferred()


func _check(ok: bool, why: String) -> void:
	if ok: return
	failures += 1
	printerr("FAIL ", why)


func _run() -> void:
	var primitive := RegEx.create_from_string("\\bfx\\s*\\.\\s*(rib|spr|spark|stk|shd)\\s*\\(")
	for path in ["fx_death.gd", "fx_death_beats.gd"]:
		for line in FileAccess.get_file_as_string("res://fx/" + path).split("\n"):
			_check(primitive.search(line.get_slice("#", 0)) == null, path + " legacy draw " + line)
	for faction in ["voidsworn", "corsair", "ithar", "deathless", "chorus", "hegemony"]:
		await _exercise(faction)
	print("DEATH_AFTERMATH_3887 failures=%d" % failures)
	quit(1 if failures else 0)


func _exercise(faction: String) -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "shake": 0.0})
	var hull := Node3D.new()
	world.add_child(hull)
	var mesh := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(20, 4, 6)
	mesh.mesh = box
	hull.add_child(mesh)
	fx.add_ship("wreck", hull, {"faction": faction, "cls": "Cruiser", "size": 1.0})
	var s = fx.ship("wreck")
	s.death_tier = "cruiser"
	s.death_big = true
	s.set_meta("death_arcs", [])
	var a := Node3D.new()
	var b := Node3D.new()
	var sites := PackedVector3Array([Vector3(0, 2, -1), Vector3(0, 2, 0), Vector3(0, 2, 1)])
	for node in [a, b]:
		world.add_child(node)
		node.set_meta("arc_sites", sites)
		node.set_meta("piece_cen", Vector3.ZERO)
	var width: float = s.hull.W
	b.position.x = width * 0.2
	var tether := {"sockets": [], "snapped": false}
	if faction == "corsair":
		BEATS._cables(fx, s, {}, weakref(a), weakref(b), tether, 0.4)
		_check(tether.sockets.size() == 2, "two Ashfall looms")
	if faction == "deathless":
		BEATS._implode(fx, s, Vector3.ZERO, fx.now)
		var motes := 0
		for pic in fx.get_children():
			if pic.get_meta("pic_key", "") != "death_detail": continue
			var mat: ShaderMaterial = pic.material_override
			var v: Vector3 = mat.get_shader_parameter("velocity")
			var art: Texture2D = mat.get_shader_parameter("artwork")
			_check(art == BEATS.SPLINTER and (pic.global_position + v * 0.28).length() < 0.001,
				"Eclipse painted splinter converges on the core")
			motes += 1
		_check(motes == 10, "ten Eclipse splinters")
	for wide in [false, true]:
		# Meridian split is deliberately single-owner. Exercise its real late bolt.
		if faction == "hegemony":
			MERIDIAN._tick_bolt(fx, s, weakref(a), weakref(b), 0, 0, 4)
		else:
			DEATH._arc_strike_inner(fx, s, weakref(a), weakref(b))
		var links: Array = fx.dstate.get("death_links", [])
		_check(not links.is_empty(), faction + " missing authored link")
		b.position.x += 0.12
		MERIDIAN.update_links(fx)
		for link in links:
			var na: Node3D = link.a.get_ref()
			var nb: Node3D = link.b.get_ref()
			var p := na.to_global(link.p)
			var q := nb.to_global(link.q)
			var card: MeshInstance3D = link.pic.get_ref()
			var mat := card.material_override as ShaderMaterial
			_check((na == nb) == wide and sites.has(link.p) and sites.has(link.q), faction + " real sockets and face")
			_check(p.distance_to(q) <= width * (0.55 if link.cable else 0.82)
				and card.global_position.is_equal_approx((p + q) * 0.5), faction + " moving span")
			if link.cable:
				_check(mat.get_shader_parameter("artwork") == BEATS.LOOM
					and mat.get_shader_parameter("span").is_equal_approx(q - p), "braid follows both sockets")
			else:
				_check(mat.get_shader_parameter("atlas") is Texture2D and is_equal_approx(
					float(mat.get_shader_parameter("extent")) * MERIDIAN.ARC_REACH, p.distance_to(q)), faction + " baked arc")
				_check(mat.get_shader_parameter("meridian_electric") == (faction == "hegemony"), faction + " arc grade")
				if faction != "hegemony":
					_check(mat.get_shader_parameter("metal_mote_tint").a > 0.0, faction + " missing filament tint")
		if not wide:
			b.position.x = width * 1.6
			MERIDIAN.update_links(fx)
			_check(not fx.dstate.has("death_links"), faction + " live bridge retired over cap")
	if faction == "corsair":
		BEATS._cables(fx, s, {}, weakref(a), weakref(b), tether, fx.now)
		for node in [a, b]:
			_check(node.get_child_count() == 2, "both cables spit at each end")
			for card in node.get_children():
				_check(sites.has(card.position) and card.get_meta("fx_picture_kind", "") == "sparks", "anchored snap droplets")
		var fast := {"sockets": [], "snapped": false}
		BEATS._cables(fx, s, {}, weakref(a), weakref(b), fast, 0.4)
		_check(fast.sockets.is_empty(), "wide break cannot start a new braid")
		BEATS._cables(fx, s, {}, weakref(a), weakref(b), fast, fx.now)
		for node in [a, b]:
			_check(node.get_child_count() == 3 and sites.has(node.get_child(-1).position), "fast break spits only at a lip")
	if faction == "hegemony":
		var thickness := INF
		var power := INF
		for tick in MERIDIAN.TICKS.size():
			MERIDIAN._tick_bolt(fx, s, weakref(a), weakref(b), tick, 0, 4 - tick)
			var latest: Dictionary = fx.dstate.death_links.back()
			var mat: ShaderMaterial = latest.pic.get_ref().material_override
			var shape: Vector2 = mat.get_shader_parameter("pic_shape")
			var gain: float = mat.get_shader_parameter("intensity")
			_check(absf(shape.y) < thickness and gain < power, "Meridian bolt gets thinner and dimmer")
			thickness = absf(shape.y)
			power = gain
	_check(MERIDIAN._same_face_pair(PackedVector3Array([sites[0], sites[2]]), 0.5, 0.01, Vector3.ZERO, 1, 0).is_empty(),
		"sparse faces omit overlong bolts")
	_check_cooling(fx, s, a, sites[0])
	fx.release()
	world.queue_free()
	await process_frame
	print("  exercised ", faction)


func _check_cooling(fx, s, node: Node3D, site: Vector3) -> void:
	var power := INF
	var size := INF
	var count := 4
	for age in [0.75, 2.0, 3.5, 4.0]:
		var heat := BEATS.heat(age)
		var n := BEATS.release_count(3, age)
		_check(n <= count and heat < power, s.faction + " release count and heat")
		count = n
		var before := node.get_child_count()
		if s.faction == "chorus":
			node.set_meta("rupture_face", [site, Vector3.RIGHT])
			s.set_meta("death_rupture", {"ichor": Color.WHITE})
			BEATS._twitch_jet(fx, s, node, heat)
		else:
			DEATH._secondary_on(fx, s, weakref(node), site, 0, fx.now - age)
		_check(node.get_child_count() > before, s.faction + " attached secondary")
		if node.get_child_count() <= before: continue
		var card := node.get_child(-1) as MeshInstance3D
		var mat := card.material_override as ShaderMaterial
		var gain: float
		var extent: float
		if s.faction == "chorus":
			gain = 1.0 - card.transparency
			extent = (card.mesh as QuadMesh).size.x
		else:
			gain = float(mat.get_shader_parameter("afterglow"))
			extent = float(mat.get_shader_parameter("extent"))
		_check(gain < power and extent < size and card.position.is_equal_approx(site)
			and mat.get_shader_parameter("velocity") == Vector3.ZERO, s.faction + " actual cooling card stays seated")
		power = gain
		size = extent
	_check(count == 1 and power < 0.21, s.faction + " quiet at four seconds")
