extends SceneTree

const FX := preload("res://fx/fx.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const THORN := preload("res://fx/fx_acid_thorn.gd")
const SH := preload("res://fx/fx_shaders.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const POOLS := preload("res://fx/fx_pool.gd")
const GUARD := preload("res://tools/ci/check_guard.gd")
const EPS := 0.002

# kind, weapon id, faction, moving pool layers, solid bodies. Main (Build B, PR 2133) draws plasma, the plasma cannon and
# each prism needle as one bolt sprite or streak, so those counts are one layer per round.
const CASES := {
	"macro": ["battery", "battery", "sunward", 1, 0],
	"auto": ["battery", "autocannon", "hullbreakers", 4, 0],
	"junk": ["battery", "turret", "hullbreakers", 1, 0],
	"las": ["battery", "turret", "meridian", 1, 0],
	"plasma_cannon": ["battery", "laser", "meridian", 1, 0],
	"plasma": ["battery", "turbo", "sunward", 1, 0],
	"scatter": ["battery", "scatter", "hullbreakers", 6, 0],
	"prism": ["battery", "shard", "glasswrights", 3, 0],
	"torp": ["torp", "torp", "sunward", 0, 1],
	"rockets": ["torp", "htorp", "hullbreakers", 0, 4],
	"star": ["torp", "startorp", "glasswrights", 0, 1],
	"flak": ["flak", "flak", "sunward", 3, 0],
	"pflak": ["flak", "flak", "meridian", 4, 0],
	"spores": ["flak", "flak", "chorus", 4, 0],
	"mflak": ["flak", "flak", "glasswrights", 4, 0],
	"gflak": ["flak", "flak", "eclipse", 4, 0],
	"gsentry": ["flak", "gsentry", "eclipse", 2, 0],
	"spine": ["bio", "bioplasma", "chorus", 1, 0],
	"tendril": ["bio", "tendril", "chorus", 0, 1],
	"gauss": ["gauss", "gauss", "eclipse", 1, 0],
	"guns": ["sq", "guns", "meridian", 9, 0],
	"bombs": ["sq", "bombs", "sunward", 3, 0],
	"sporeb": ["sq", "sporeb", "chorus", 3, 0],
}

var failures := 0


func _init() -> void:
	GUARD.arm(self, "projectile_contact_check")
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		push_error("projectile contact: " + label)


func _run() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"quality": "high", "shake": 1.0})
	var hull = _target(world, fx, "hull", false)
	var shield = _target(world, fx, "shield", true)
	fx.step(0.5)
	_check(shield._shield_mat != null and not hull.shielded, "shield and hull fixtures")
	for lk in CASES:
		_case(fx, shield, lk, "shield")
		await process_frame
		_case(fx, hull, lk, "hull")
		await process_frame
	_case(fx, shield, "tendril", "break through")
	await process_frame
	_case(fx, shield, "torp", "break through")
	_check(SH.SPRITE.contains("vPastContact > 0.0") and SH.SPRITE.contains("scene_t >= -a4.x"),
		"the sprite shader clips the billboard and switches it off at the packed contact time")
	_check(SH.STREAK.contains("scene_t >= -a4.x"), "the streak shader switches off at the packed contact time")
	_check(SH.NULL_SLUG.contains("s > 1.0") and SH.NULL_SLUG.contains("scene_t < vShape.z"),
		"the gauss shader clips the wake and switches off only its head at contact")
	_check(WEAP.kit_trail_shader_code().contains("wp -= contact_plane.xyz"), "the kit trail clips its drawn width")
	_check(SH.MARK.contains("pit * 0.12 * exp(-age / 2.5)") and SH.MARK.contains("drip * 0.15 * exp(-age / 2.5)"),
		"the dark acid etch keeps the 2.5 s glow decay from PR 1904")
	world.free()
	FX.clear_static()
	print("PROJECTILE_CONTACT %d weapon looks, %d shield and hull cases, %d failures" % [CASES.size(), CASES.size() * 2 + 2, failures])
	quit(0 if failures == 0 else 1)


func _target(world: Node3D, fx: Node3D, id: String, shielded: bool):
	var ship_root := Node3D.new()
	ship_root.name = id
	ship_root.position = Vector3(3, 4, 19)
	world.add_child(ship_root)
	var model := Node3D.new()
	model.name = "hull_pivot"
	ship_root.add_child(model)
	var mesh := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(14, 3, 4.2)
	mesh.mesh = box
	model.add_child(mesh)
	fx.add_ship(id, ship_root, {"faction": "meridian", "cls": "Cruiser", "size": 1.0, "shielded": shielded})
	return fx.ship(id)


func _case(fx: FX, target, lk: String, route: String) -> void:
	var label := lk + " " + route
	var spec: Array = CASES[lk]
	var shield_only := route == "shield"
	var breaking := route == "break through"
	var from := Vector3(-8, 5, -19)
	var frame: Transform3D = target.xf()
	var origin: float = fx.now
	var marks: int = target._mark_n
	var root_xf: Transform3D = target.root.global_transform
	var plate_count: int = fx.pools["plate"].emitted
	# Read the actual render packet before the pool uploads it, without retaining a parallel flight model.
	for key in ["spr", "smk", "stk", "null", "shd"]:
		var pool: POOLS.Pool = fx.pools[key]
		pool.flush()
		pool.head = 0
	_check(WEAP.look_of(spec[0], spec[1], spec[2]) == lk, label + " fixture selects the right look")
	var volley := WEAP._volley(fx, null, from, spec[0], target, frame * target.hull.c, {
		"weapon_id": spec[1], "faction": spec[2], "shots": [true],
		"hits": [{"shield": 8 if shield_only or breaking else 0, "hull": 0 if shield_only else 12, "section": "mid"}],
		"break_k": 0 if breaking else -1})
	var p: Vector3 = volley["points"][0]
	var impact: float = origin + float(volley["impacts"][0])
	var at := impact + (WEAP.BREAK_HULL_BEAT if breaking else 0.0)
	if shield_only:
		var local: Vector3 = volley["hit_pts"][0]
		_check(p.distance_to(frame * (local + target.hull.shield_centre())) < EPS, label + " aims at the shield ripple")
		if target._shield_tm == null:
			_check(absf((local / target.hull.shield_radii()).length() - 1.0) < EPS, label + " is on the bubble surface")
	else:
		var box: AABB = target.hull.box
		var local := frame.affine_inverse() * p
		_check(box.grow(EPS).has_point(local) and not box.grow(-EPS).has_point(local), label + " is on the hull surface")
	_check(_packets(fx, p, at, label) == int(spec[3]), label + " all moving pooled layers end at contact")
	var solid_key := "thorn_proj" if lk == "tendril" else "proj"
	var bodies: Array = fx.dstate.get(solid_key, []).duplicate()
	_check(bodies.size() == int(spec[4]), label + " number of solid bodies")
	if not bodies.is_empty():
		fx.now = at - 0.10
		fx.step(0.0)
	fx.now = at - 0.02
	fx.step(0.0)
	if lk == "torp" and shield_only:
		fx.hit_pause(fx.now, 4)
		fx.step(0.0)
		fx.step(1.0 / 60.0)
		_check(fx.now < at, label + " remains on approach during the prior hit pause")
	if breaking:
		_check(fx.now > impact and target._mark_n == marks, label + " holds the hull hit until after the shield break")
	var body_nodes: Array[Node3D] = []
	for body in bodies:
		var node: Node3D = body.get("node", body.get("mesh"))
		body_nodes.append(node)
		_check(is_instance_valid(node) and node.is_visible_in_tree(), label + " body still draws on approach")
		if is_instance_valid(node):
			_check(_front(body, node, p, lk) < 0.0, label + " the drawn front is still short of contact on approach")
		if lk == "torp":
			var a: Vector3 = body["a"]
			var middle: Vector3 = body["b"]
			_check(middle.y >= minf(a.y, p.y) - EPS and middle.y <= maxf(a.y, p.y) + EPS, label + " flight does not arc upward")
	fx.now = at
	# Play the arrival without flushing the pop and shards from the pools.
	var landing_frame: Transform3D = target.xf()
	p = landing_frame * (frame.affine_inverse() * p)
	fx._run_later()
	_check(_has_pop(fx, p, at), label + " has a pop at the projectile's exact point and time")
	if lk == "tendril":
		_check(fx.pools["plate"].emitted == plate_count, label + " has no metal plating debris")
		_check_thorn_shards(fx.pools["shd"], label, at, 3 if shield_only else 4)
	fx.step(0.0)
	if shield_only:
		_check(target._mark_n == marks and not target._show_rcs and target._power_dip == 0.0 and target._stutter_until < at,
			label + " ordinary block does not mark, spray thrusters, stutter or brown out")
		_check(absf(target._hits[target._hit_i].w - at) < EPS, label + " ripples at contact")
	else:
		_check(target._mark_n > marks, label + " marks the hull on contact")
		var last_hit: Array = target.get_meta("last_hit", [])
		_check(not last_hit.is_empty() and (landing_frame * (last_hit[0] as Vector3)).distance_to(p) < EPS, label + " uses the same point as the hull hit")
		if lk == "tendril":
			var acid := false
			for mark in target._marks:
				if mark.style == BREACH.S_ACID and mark.look == "thorn" and absf(mark.t0 - at) < EPS:
					acid = true
					break
			_check(acid, label + " leaves the thorn acid etch at contact")
	_check(target.root.global_transform.is_equal_approx(root_xf), label + " keeps the ship marker root flat")
	for i in bodies.size():
		var body: Dictionary = bodies[i]
		var node := body_nodes[i]
		var retired := false
		if is_instance_valid(node):
			var pool: Dictionary = fx.dstate.get("projectile_pool", {})
			retired = node.is_queued_for_deletion() or pool.get(node.get_meta("projectile_key"), []).has(node)
		_check(retired and not node.is_visible_in_tree() and not bool(body.get("light", {}).get("on", false))
			and not body.has("node") and not body.has("mesh"),
			label + " hides the body and its attached drive/light immediately")
		if is_instance_valid(node):
			_check(absf(_front(body, node, p, lk)) < EPS, label + " nose ends on contact")
	_check(fx.dstate.get(solid_key, []).is_empty(), label + " no active solid bodies at impact")
	for trail in fx.dstate.get("ptrails", []):
		var mat: ShaderMaterial = trail["mi"].material_override
		var plane: Vector4 = mat.get_shader_parameter("contact_plane")
		var normal := Vector3(plane.x, plane.y, plane.z)
		_check(absf(normal.length() - 1.0) < EPS and absf(normal.dot(p) - plane.w) < EPS, label + " fading kit trail is clipped at contact")
		for sample in trail["hist"]:
			_check(normal.dot(sample[0]) <= plane.w + EPS, label + " no trail sample beyond contact")
	fx.now = at + 0.9
	fx.step(0.0)
	_check(fx.dstate.get(solid_key, []).is_empty() and fx.dstate.get("ptrails", []).is_empty(), label + " stays gone after impact")


func _front(body: Dictionary, node: Node3D, p: Vector3, lk: String) -> float:
	if lk == "tendril":
		var tip := node.global_transform * (Vector3.RIGHT * THORN.TIP)
		return (tip - p).dot(body["dir"])
	var maximum := -INF
	var bounds: AABB = node.get_meta("solid_bounds")
	for i in 8:
		var offset := node.global_transform * bounds.get_endpoint(i) - p
		maximum = maxf(maximum, offset.dot(body["axis"]))
	return maximum


func _check_thorn_shards(pool: POOLS.Pool, label: String, at: float, count: int) -> void:
	_check(pool.n_pending == count, label + " throws only a few bone and horn chips")
	for j in range(0, pool.pending.size(), pool.vpp * POOLS.STRIDE):
		var tint: float = pool.pending[j + 18]
		_check((tint == 5.0 or tint == 6.0) and pool.pending[j] == 0.0 and absf(pool.pending[j + 7] - at) < EPS,
			label + " each contact shard uses the unheated bone or horn material")


func _packets(fx: FX, contact: Vector3, at: float, label: String) -> int:
	var count := 0
	for key in ["spr", "smk", "stk", "null"]:
		var pool: POOLS.Pool = fx.pools[key]
		for j in range(0, pool.pending.size(), pool.vpp * POOLS.STRIDE):
			var start := Vector3(pool.pending[j + 4], pool.pending[j + 5], pool.pending[j + 6])
			var born: float = pool.pending[j + 7]
			var speed := Vector3(pool.pending[j + 8], pool.pending[j + 9], pool.pending[j + 10])
			var cutoff: float = -pool.pending[j]
			if cutoff <= 0.0:
				continue
			_check(absf(cutoff - at) < EPS and born < cutoff, label + " render packet uses the contact clock")
			if speed.is_zero_approx(): # stationary plasma shimmer, not a body
				continue
			var life: float = pool.pending[j + 11]
			var end := start + speed * life
			if key == "null":
				life = pool.pending[j + 18]
				end = start + speed * pool.pending[j + 16]
			_check(absf(born + life - at) < EPS and end.distance_to(contact) < EPS, label + " moving render packet ends at contact")
			count += 1
	return count


func _has_pop(fx: FX, contact: Vector3, at: float) -> bool:
	for child in fx.get_children():
		if not (child is MeshInstance3D):
			continue
		if str(child.get_meta("pic_key", "")) != "wgas|lw_muzzle_pop" or not bool(child.get_meta("pic_live", false)):
			continue
		var mat := (child as MeshInstance3D).material_override as ShaderMaterial
		if mat == null:
			continue
		var born: Variant = mat.get_shader_parameter("born")
		if born == null:
			continue
		if absf(float(born) - at) < EPS and (child as MeshInstance3D).global_position.distance_to(contact) < EPS:
			return true
	return false
