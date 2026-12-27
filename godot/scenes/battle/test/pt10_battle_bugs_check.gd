extends SceneTree
# Refs #4849. The F9 formation, a stationary to moving enemy turn, and the
# dead star's displaced source pixel. No save, installed ship or GPU required.
const GUARD := preload("res://tools/ci/check_guard.gd")
const SV := preload("res://render/ship_view.gd")
const WS := preload("res://world/world_shaders.gd")
const DEATH := preload("res://fx/fx_death.gd")
var failures := 0


class PhaseFixture extends RefCounted:
	var phase := "enemy"
	var version := 1


class BattleFixture extends "res://scenes/battle/battle.gd":
	func _ready() -> void:
		set_process(false)
		cine = "off"
		cam = CamRig.new()
		add_child(cam)
		cam.set_process(false)
		cam.position = Vector3(0, 60, 110)
		cam.look_at(Vector3.ZERO)
		cam._cr = 170.0
		board = Board.new()
		add_child(board)
		hud = HUD.new()
		add_child(hud)
		api = PhaseFixture.new()


func _initialize() -> void:
	GUARD.arm(self, "pt10_battle_bugs_check")
	_run.call_deferred()


func _check(ok: bool, detail: String) -> void:
	if not ok:
		failures += 1
		push_error(detail)


func _ship(b: BattleFixture, id: String, cls: String, cell: int, friend := true) -> SV:
	var sv := SV.new()
	b.add_child(sv)
	sv.hull_pivot = Node3D.new()
	sv.add_child(sv.hull_pivot)
	sv.hull = Node3D.new()
	sv.hull_pivot.add_child(sv.hull)
	sv.L = SV.HT.drawn_length("", cls)
	sv.position = Vector3.RIGHT * SV.HT.HEX_ACROSS * cell
	sv.u = {"id": id, "side": "player" if friend else "enemy", "cls": cls,
		"hp": 10, "maxHp": 10, "dead": false, "q": 12 + cell, "r": 10}
	sv._ring()
	sv.set_marker(friend)
	b.views[id] = sv
	b.VU[id] = sv.u
	return sv


func _all_marked(fleet: Array[SV]) -> bool:
	for sv in fleet:
		if sv.ring.visible == sv.marker.visible or sv.ring.visible != sv.has_highlight():
			return false
		for other in fleet:
			if sv == other: continue
			var reach := sv.mark_radius(sv.ring.visible) + other.mark_radius(other.ring.visible)
			if reach > sv.position.distance_to(other.position): return false
	return true


func _formation(b: BattleFixture) -> void:
	var fleet: Array[SV] = [_ship(b, "x01", "Cruiser", -1), _ship(b, "x02", "Battleship", 0),
		_ship(b, "x03", "Battleship", 1)]
	# The map stop for seed 104 includes a cruiser's hidden ring in its bounds.
	var cruiser := SV.new()
	cruiser.campaign_map = true
	cruiser.L = fleet[0].L
	cruiser._ring()
	var map_width := cruiser.ring.mesh.get_aabb().size.x
	_check(not cruiser.ring.visible and map_width > fleet[0].ring.mesh.get_aabb().size.x,
		"031: fitting battle rings leaves the hidden campaign cruiser ring at hull scale")
	cruiser.free()
	for pick in ["x01", "x02", "x03", ""]:
		b.sel = pick
		for sv in fleet: sv.set_selected(sv.u.id == pick)
		for t in [PI / 8.0, 3.0 * PI / 8.0, 0.0]:
			b.game_t = t
			b._board_marks(true)
			_check(_all_marked(fleet), "031: all three adjacent hulls keep exactly one mark, selection " + pick)
	# Plant the old, hull-sized footprints. Force a fresh layout through movement.
	var fit := fleet[1].marker.scale
	fleet[1].marker.scale = Vector3.ONE
	fleet[1].position.z += 0.01
	b._board_marks(true)
	_check(not _all_marked(fleet) and not fleet[1].marker.visible, "031: planted oversized footprint lost its ring")
	fleet[1].marker.scale = fit
	fleet[1].position.z = 0.0
	b._board_marks(true)
	_check(_all_marked(fleet), "031: restoring the fit recovers every marker")


func _movement(b: BattleFixture) -> void:
	var e := _ship(b, "foe", "Cruiser", 0, false)
	e.position.z = 24.0
	b.hud.set_phase("enemy", "Enemy turn", 0.5, {"id": "foe", "name": "Cruiser"})
	e.set_selected(true, Color.WHITE)
	for moving in [false, true, true, false]:
		# No transform change at either endpoint: exercise the cached layout too.
		e.path_dur = 1.0 if moving else 0.0
		b._board_marks(false)
		b._wave_marks(root.get_visible_rect().size)
		var marks: Dictionary = b.hud.wave_marks()
		_check(e.marker.visible == moving and e.ring.visible != moving,
			"032: only the ordinary enemy footprint travels with the actor")
		_check(marks.has("bracket") != moving and marks.has("actor") != moving,
			"032: bracket only while stationary")
		if moving:
			e.set_selected(true, Color.WHITE)
			_check(not e.ring.visible, "032: an activation refresh during a move cannot flash the ring")
			e.ring.visible = true
			b.hud.set_wave_marks({"actor": "foe", "bracket": Rect2(0, 0, 10, 10)})
			b._board_marks(false)
			b._wave_marks(root.get_visible_rect().size)
			_check(not e.ring.visible and not b.hud.wave_marks().has("bracket"),
				"032: the next pass clears a planted stale ring and bracket")


# The headless renderer does not shade pixels. Tie the numerical oracle to the
# actual shader's sampling, depth rejection and replacement of missing weight.
func _lens_contract(code: String) -> bool:
	return code.contains("tap_z < z_cut || tap_depth > 0.0") \
		and code.contains("cur_z < hole_z + disc_reach || dcur > 0.0") \
		and code.contains("texelFetch(depth_tex, p, 0).r == 0.0") \
		and code.contains("texelFetch(screen_tex, p, 0).rgb, 1.0) / float(dist)") \
		and code.count("lens_sky_side(src,") == 4 \
		and code.contains("dot(step(vec4(1.0), vec4(tw00, tw10, tw01, tw11)), vec4(w00, w10, w01, w11))") \
		and code.contains("bent += (sky.rgb / sky.a - plain) * missing;") \
		and code.contains("vec3 col = mix(bent, plain, plain_w);")


func _lens() -> void:
	_check(_lens_contract(WS.LENS), "018/019: only unobstructed sky fills a rejected source")
	for fault in ["tap_depth > 0.0", "texelFetch(depth_tex, p, 0).r == 0.0", " * missing;"]:
		_check(not _lens_contract(WS.LENS.replace(fault, "")), "018/019: catches planted omission " + fault)
	# A bright sloping nebula behind an asymmetric hull, dark destination.
	# Each opposed pair must cancel the slope even if one side is farther.
	var source := 0.62
	var plain := 0.07
	var total := 0.0
	var weight := 0.0
	for offset in [Vector2(18, 0), Vector2(-6, 0), Vector2(0, 54), Vector2(0, -2)]:
		total += (source + Vector2(0.01, 0.002).dot(offset)) / offset.length()
		weight += 1.0 / offset.length()
	for rejected in [0.0, 0.25, 0.75, 1.0]:
		var old := lerpf(source, plain, rejected)
		var recovered: float = old + (total / weight - plain) * rejected
		_check(is_equal_approx(recovered, source) and (is_equal_approx(old, source) == (rejected == 0.0)),
			"018/019: no displaced hole with fractional or full occlusion")


class GlassHull extends RefCounted:
	var box := AABB(Vector3(-10, -3, -6), Vector3(20, 6, 12))
	var L := 20.0
	var W := 12.0
	var c := Vector3.ZERO
	var destruct_v2 := {}
	var rays := 0

	func ray(p: Vector3, _dir: Vector3) -> Dictionary:
		rays += 1
		return {} if is_zero_approx(p.z) else {"p": Vector3(p.x, 2.0, p.z)}


class GlassShip extends RefCounted:
	var hull := GlassHull.new()
	var root := Node3D.new()
	var weight := 1
	var dead := false
	var gone := false
	var squadron := false
	var death_big := true
	var faction := "glasswrights"
	var fac := {"death": {"style": DEATH.PILOT.event(DEATH.PILOT.GLASS).death_style}}

	func damage_pending() -> bool:
		return true # stop before queueing real cut work


func _breakup() -> void:
	var fx := {"closed": false, "passive": false, "dstate": {}}
	var ship := GlassShip.new()
	root.add_child(ship.root)
	DEATH.precompute(fx, ship, "blast", true)
	_check(ship.hull.rays == 27 and fx.dstate.get("glass_crack_tex") is Texture2D,
		"010: opening cut prepares the twin hull and crack texture under cover")
	ship.hull.rays = 0
	_check(DEATH.twin_hull(ship) and ship.hull.rays == 0,
		"010: glass breakup reuses the result without touching the ray mesh")
	ship.hull.rays = 0
	ship.remove_meta("twin_hull")
	_check(DEATH.twin_hull(ship) and ship.hull.rays == 27, "010: planted cache miss forces all 27 split-frame rays")
	ship.root.free()
	# Differential against the original greedy selection for a dense torn edge.
	var lip := PackedVector3Array()
	for i in 183:
		lip.append(Vector3(sin(i * 0.37), cos(i * 0.3), i * 0.037))
	for view: Vector3 in [Vector3.UP, Vector3(1, 1, 1).normalized(), Vector3.BACK]:
		var expected := PackedVector3Array()
		for j in 8:
			var score := -INF
			var best := Vector3.ZERO
			for p in lip:
				var nearest := INF
				for other in expected: nearest = minf(nearest, p.distance_to(other))
				var rank := p.dot(view) if j == 0 else p.dot(view) * 0.35 + nearest
				if rank > score:
					score = rank
					best = p
			expected.append(best)
		for count in [1, 2, 6, 8]:
			var actual := DEATH._edge_sites({"lip": lip}, Vector3.ZERO, view, count, false)
			_check(actual == expected.slice(0, count), "010: tear, rupture and arc sites match the full distance scan")
	_check(DEATH._edge_sites({}, Vector3.ZERO, Vector3.UP, 6, false).is_empty(),
		"010: a missing cut edge cannot create a spark in empty space")


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	var b := BattleFixture.new()
	root.add_child(b)
	_formation(b)
	_movement(b)
	b.free()
	_lens()
	_breakup()
	print("pt10_battle_bugs_check: %d failures" % failures)
	quit(1 if failures else 0)
