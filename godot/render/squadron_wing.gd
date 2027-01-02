extends Node3D
const SKEEP := preload("res://render/shader_keep.gd")
# Local flight stays around the wing's anchor. Only ShipView moves the rules unit.
# Each ribbon samples its own craft's stern in world space, including turns.
const CRAFT := preload("res://render/squadron_craft.gd")
const LOOK := preload("res://fx/faction_look.gd")
const FactionIds := preload("res://rules/faction_ids.gd")   # R590: the ship manifest keys its rows by the old stems
const SH := preload("res://fx/fx_shaders.gd")
const SHADER_CACHE := preload("res://render/shader_cache.gd")
const FLOW_TEX_PATH := "res://fx/textures/beam_flow.png"
static var ship_manifest_path := "res://assets/ships/manifest.json"
static var ship_cache_dir := "res://gen/ships"
static var _model_codes: Dictionary = {}   # not GPU: model code strings
static var _indexed_manifest := ""
# Local flight amplitudes, in craft lengths and radians. Formation clearance
# includes the whole weave, bank and (for spores) breathing cycle.
const WEAVE := Vector3(0.12, 0.09, 0.14)
const SPORE_SWAY := 0.24
const BANK := Vector3(0.22, 0.12, 0.065)
const SPORE_BANK := 0.29
const BREATH := 0.025
const CLEARANCE := 0.04 # visible air between swept hull bounds, in craft lengths
# Parked flight: three pockets around the anchor, each with its own pace and turn direction.
# A Chorus swarm uses two staggered tiers of the same three pockets.
# Issue 4256 (Playtest 7 note 019, "squadrons fly way too fast"): each loop takes 1.3 times as long as before (5.2 s was
# the quickest pocket), so a parked wing circles at a craft's weight, not a swarm of flies. Shape and clearance unchanged.
const PATROL_PERIODS := [6.76, -8.19, 5.98, -7.54, 6.37, -8.71]
const PATROL_ASPECT := 0.54
const JINK := 0.26
const ROLL_SLOT := 3.65
const ROLL_TIME := 1.45
const TURN_SAMPLE := 0.06
# Issue 4312: the parked loop is a fixed curve in time, so it is sampled on this grid and read back as a cubic. One turn
# sample is a whole number of steps, so the points before, at and after a craft all share one weight.
const PATH_TURN := 3    # grid steps in one TURN_SAMPLE
const PATH_STEP := TURN_SAMPLE / PATH_TURN
const PATH_POINTS := 2 * PATH_TURN + 4   # from one turn sample back to one ahead, plus the cubic's end points
const WIDE_TURN := 0.7   # a quaternion dot: poses over about 90 degrees apart
var craft: Array = []
var trails: Array = []
var rests: Array = []
var clock := 0.0
var phase := 0.0
var length := 3.84
var faction := "meridian"
var active := true
var patrol_limit := 0.0 # battle wings opt in; strike and intercept effects keep their original weave
var patrol_target := 0.0
var max_span := 0.0 # issue 2499: battle wings opt in (HT.wing_span()); the travel formation's width, craft included
var _patrol_center := 0.0
var _patrol_span := 0.0
var _patrol_tier := 0.0
var _patrol_axes: Array[Vector3] = []
var _attitudes: Array[Quaternion] = []
var _patrol_blend := 0.0
var _paths: Array[PackedVector3Array] = []   # per craft: PATH_POINTS of its loop, the first at grid step _path_k
var _path_k := 0
var _path_ready := false
var _spare_rows: Array = []   # retired trail samples, written again instead of a new one per sample
var _trail_meshes: Array[ImmediateMesh] = []
var _trail_mats: Array[ShaderMaterial] = []
var _trail_hists: Array[Array] = []
var _trail_flags: PackedByteArray = PackedByteArray()   # bit 0 = built, bit 1 = has_surface, bit 2 = told
var _draw_idx := -1
var sample_t := 0.0
var trail_mat: ShaderMaterial
var _trail_col := Color.WHITE   # the faction's engine colour, read once at setup
const TRAIL_LIFE := 0.65
const TRAIL_LIFE_CHORUS := 0.2
var trail_life := TRAIL_LIFE
const P_CLOCK := &"clock_now"
const P_HEAD := &"head_world"
const P_NEWEST := &"newest_birth"
const P_OLDEST := &"oldest_birth"
const P_READY := &"anchor_ready"
const P_TRAIL_LEN := &"trail_len"
const _TRAIL_BUILT := 1
const _TRAIL_HAS_SURFACE := 2
const _TRAIL_TOLD := 4
const _TRAIL_DRAINED_MASK := _TRAIL_BUILT | _TRAIL_HAS_SURFACE | _TRAIL_TOLD
const _TRAIL_DRAINED_IDLE := _TRAIL_BUILT | _TRAIL_TOLD
var _model_scene: PackedScene
var _stern := Vector3(-0.47, 0.0, 0.0)
var _muzzle := Vector3(0.45, 0.0, 0.0)
var calm := false; var _motion_k := 1.0; var _flare := 0.0; var _fade := 1.0; var _trail_k := 1.0
var _reform_rem: PackedFloat32Array = PackedFloat32Array(); var _reform_dur: PackedFloat32Array = PackedFloat32Array()
var _reform_pos: PackedVector3Array = PackedVector3Array(); var _reform_rot: Array[Quaternion] = []; var _reforming := 0
# Issue 2042 item 4 / 3081 / 4101: unified strike craft trail shader backed by a pre-authored .gdshader + .tres
# ShaderMaterial wrapper so Vulkan export bakes .vulkan.cache blobs while matching SH.CRAFT_TRAIL.
const TRAIL := SH.CRAFT_TRAIL
const TRAIL_MAT := preload("res://render/shaders/craft_trail.tres")

# issue 1434 (Artoo on PR 1445): setup's main-thread time by stage in microseconds (load, instance, finish, copies), copied
# into ShipView.stage_us for the load bench
var stage_us := {}


func setup(fac: String, kind: String, size: float, count := 4, seed_value := 0.0) -> void:
	stage_us = {}
	faction = fac
	length = size
	phase = seed_value
	var engine_col: Color = LOOK.of(fac).engine
	_trail_col = Color(engine_col.r, engine_col.g, engine_col.b, 1.0)
	trail_mat = TRAIL_MAT.duplicate() as ShaderMaterial
	trail_mat.render_priority = 1
	if ResourceLoader.exists(FLOW_TEX_PATH):
		trail_mat.set_shader_parameter("kit_flow", ResourceLoader.load(FLOW_TEX_PATH))
	trail_mat.set_shader_parameter(P_TRAIL_LEN, size)
	# Ryan (Nov 20 2026, issue 1373): the long wide Chorus wake made each spore read as a tadpole ("comes off looking like
	# sperm"); a spore now leaves only a short faint shimmer that is gone within a craft length or two
	trail_life = TRAIL_LIFE_CHORUS if fac == "chorus" else TRAIL_LIFE
	trail_mat.set_shader_parameter("width_k", 0.048 if fac == "chorus" else 0.026)
	trail_mat.set_shader_parameter("alpha_k", 0.22 if fac == "chorus" else 0.56)
	trail_mat.set_shader_parameter("life", trail_life)
	trail_mat.set_shader_parameter("trail_style", 1.0 if fac == "chorus" else (2.0 if fac == "glasswrights" else 0.0))
	if count <= 0:
		return
	var t_make := Time.get_ticks_usec()
	var lead := _make_craft(fac, kind)
	var t_fin := Time.get_ticks_usec()
	finish(lead, fac)
	stage_us["wing_finish"] = Time.get_ticks_usec() - t_fin
	stage_us["wing_make"] = t_fin - t_make
	var t_copies := Time.get_ticks_usec()
	for i in count:
		var n: Node3D = lead if i == 0 else lead.duplicate()
		add_child(n)
		n.scale = Vector3.ONE * size * (0.83 if fac == "chorus" and i % 2 else 1.0)
		craft.append(n)
		var ribbon := MeshInstance3D.new()
		ribbon.name = "fx_craft_trail_%d" % i
		ribbon.top_level = true
		var mesh := ImmediateMesh.new()
		ribbon.mesh = mesh
		var mat := trail_mat.duplicate() as ShaderMaterial
		ribbon.material_override = mat
		ribbon.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		ribbon.extra_cull_margin = 20.0
		add_child(ribbon)
		if ribbon.is_inside_tree():
			ribbon.global_transform = Transform3D.IDENTITY
		var hist: Array = []
		trails.append({"node": ribbon, "mat": mat, "hist": hist})
		_trail_meshes.append(mesh)
		_trail_mats.append(mat)
		_trail_hists.append(hist)
		_trail_flags.append(0)
	stage_us["wing_copies"] = Time.get_ticks_usec() - t_copies
	fit_formation()
	fit_span()
	_patrol_blend = patrol_target
	_motion_k = 0.0 if calm else 1.0
	step(0.0)


func clear_trails(only := -1) -> void:
	for i in trails.size():
		if only >= 0 and i != only: continue
		var hist: Array = _trail_hists[i]
		while not hist.is_empty(): _spare_rows.append(hist.pop_back())
		var flags: int = _trail_flags[i] & (0xFF ^ _TRAIL_TOLD)
		var mat: ShaderMaterial = _trail_mats[i]
		if mat != null:
			mat.set_shader_parameter(P_CLOCK, clock); mat.set_shader_parameter(P_READY, 0.0)
			mat.set_shader_parameter(P_NEWEST, 0.0); mat.set_shader_parameter(P_OLDEST, 0.0)
		var rn = trails[i].get("node", null)
		if is_instance_valid(rn):
			if (rn as Node3D).is_inside_tree(): (rn as Node3D).global_transform = Transform3D.IDENTITY
			var mesh: ImmediateMesh = _trail_meshes[i]
			if (flags & _TRAIL_HAS_SURFACE) != 0 or mesh.get_surface_count() > 0:
				mesh.clear_surfaces()
			flags = (flags | _TRAIL_BUILT) & (0xFF ^ _TRAIL_HAS_SURFACE)
		_trail_flags[i] = flags

const _GUN_CLEAR_KEYS := ["jam", "level_at", "level_from", "kicks", "busy"]

func _reset_gun_mount() -> void:
	var gun: Variant = get_meta("craft_gun") if has_meta("craft_gun") else null
	if not (gun is Object): return
	gun.turret_clock = 0.0
	for tt: Dictionary in gun.turrets:
		(tt["segs"] as Array).clear()
		tt["yaw"] = 0.0; tt["aims"] = 0; tt["applied_yaw"] = 0.0; tt["applied_pitch"] = 0.0
		for k in _GUN_CLEAR_KEYS: tt.erase(k)
		if tt.has("rig"):
			if is_instance_valid(tt["rig"]): (tt["rig"] as Skeleton3D).set_bone_pose_rotation(int(tt["bone"]), tt["bind"] as Quaternion)
			for s: Array in tt["mouth_nodes"]:
				if is_instance_valid(s[0]): (s[0] as Node3D).transform = s[1] as Transform3D
		elif is_instance_valid(tt.get("node", null)):
			(tt["node"] as Node3D).transform = tt["rest"] as Transform3D

func rearm(size: float, seed_value := 0.0) -> void:
	clock = 0.0; sample_t = 0.0; phase = seed_value; active = true; visible = false
	transform = Transform3D.IDENTITY
	patrol_limit = 0.0; patrol_target = 0.0; max_span = 0.0; _patrol_blend = 0.0; _path_k = 0; _path_ready = false
	_motion_k = 0.0 if calm else 1.0; _attitudes.clear(); clear_reform()
	if _flare != 0.0 or _fade != 1.0 or _trail_k != 1.0: set_visual_state(0.0, 1.0, 1.0)
	var resized := not is_equal_approx(length, size)
	length = size
	if trail_mat != null:
		trail_mat.set_shader_parameter(P_TRAIL_LEN, size)
	for i in craft.size():
		var n := craft[i] as Node3D
		if is_instance_valid(n):
			n.visible = true
			n.transform = Transform3D(Basis.from_scale(Vector3.ONE * size * (0.83 if faction == "chorus" and i % 2 else 1.0)), Vector3.ZERO)
		if i < _trail_mats.size():
			var mat: ShaderMaterial = _trail_mats[i]
			if mat != null: mat.set_shader_parameter(P_TRAIL_LEN, size)
			if is_instance_valid(trails[i].get("node", null)): (trails[i]["node"] as Node3D).visible = true
	clear_trails(); _reset_gun_mount()
	if craft.size() == 1: rests = [Vector3.ZERO]
	elif resized or rests.size() != craft.size(): fit_formation()
	step(0.0)


# R362 (docs/playbooks/ships.md section 9): strike craft take the hull finish, the same LOOK.hull pass ShipView gives a
# hull (faction brightness band, material rim, and the "look_hull" mark that puts them under the rim light). One material
# copy per source material and faction, shared by every craft of that kind; duplicates of the lead keep the overrides.
static var _finish_cache := {}   # not GPU: weak references to shared materials


static func _disable_craft_shadows(root: Node) -> void:
	if root == null:
		return
	if root is MeshInstance3D:
		(root as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for n in root.find_children("*", "MeshInstance3D", true, false):
		(n as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


static func finish(root: Node, fac: String) -> void:
	if root == null:
		return
	_disable_craft_shadows(root)
	if not ResourceLoader.exists("res://render/look.gd"):
		return
	var LOOK = load("res://render/look.gd")
	for n in root.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh == null or String(mi.name).begins_with("fx_"):
			continue
		for i in mi.mesh.get_surface_count():
			var src: Material = mi.get_active_material(i)
			if src == null or src.has_meta("look_hull"):
				continue
			var k := "%d|%s" % [src.get_instance_id(), fac]
			var done: Material = null
			if _finish_cache.has(k):
				done = _finish_cache[k].get_ref()
			if done == null:
				done = LOOK.hull(src, fac, true)
				if done == src:
					# The code-built fallback skin (a shader) has no brightness band; it still joins the rim light.
					done = src.duplicate()
					done.set_meta("look_hull", fac)
				_finish_cache[k] = weakref(done)
			mi.set_surface_override_material(i, done)


static func _model_code(fac: String, kind: String) -> String:
	if _indexed_manifest != ship_manifest_path:
		_indexed_manifest = ship_manifest_path
		_model_codes.clear()
		if FileAccess.file_exists(ship_manifest_path):
			var manifest = JSON.parse_string(FileAccess.get_file_as_string(ship_manifest_path))
			if manifest is Dictionary and manifest.get("ships") is Dictionary:
				for code in manifest["ships"]:
					var row = manifest["ships"][code]
					if row is Dictionary and row.get("cls") == "Squadron" and row.has("wing_role"):
						var key := "%s|%s" % [FactionIds.stem(row.get("faction", "")), row["wing_role"]]
						# Ambiguous entries fall back to the procedural craft.
						_model_codes[key] = "" if _model_codes.has(key) else code
	return _model_codes.get(FactionIds.stem(fac) + "|" + kind, "")


# Ryan (Nov 21 2026, issue 1373): the Hullbreaker fighter, a deep box of plate, read about twice the size of the other factions'
# slim fighters at the same length; it is drawn at 0.7 of the unit length.
const CRAFT_K := {"corsair_KF1": 0.7}


# the installed model scene for this faction and role, or "" (the procedural craft); issue 1434: the battle preloads it
static func model_res(fac: String, kind: String) -> String:
	var code := _model_code(fac, kind)
	var path := ship_cache_dir.path_join(code + ".scn")
	return path if not code.is_empty() and ResourceLoader.exists(path, "PackedScene") else ""


func set_calm(value: bool, immediate := false) -> void:
	calm = value; if immediate: _motion_k = 0.0 if calm else 1.0; _path_ready = false

func set_visual_state(flare: float, fade_k := 1.0, trail_k := -1.0) -> void:
	var nf := clampf(flare, 0.0, 1.0); var nd := clampf(fade_k, 0.0, 1.0); var nt := clampf(nd if trail_k < 0.0 else trail_k, 0.0, 1.0)
	if is_equal_approx(nf, _flare) and is_equal_approx(nd, _fade) and is_equal_approx(nt, _trail_k): return
	_flare = nf; _fade = nd; _trail_k = nt
	var wb := (0.048 if faction == "chorus" else 0.026) * (1.0 + 0.45 * _flare); var ab := (0.22 if faction == "chorus" else 0.56) * (1.0 + 0.65 * _flare) * _trail_k
	for mat: ShaderMaterial in _trail_mats:
		if mat != null: mat.set_shader_parameter("width_k", wb); mat.set_shader_parameter("alpha_k", ab)

func muzzle_world(i := 0) -> Vector3: return (craft[i] as Node3D).to_global(_muzzle) if i >= 0 and i < craft.size() and is_instance_valid(craft[i]) else global_position
func slot_home_local(i: int, dt_ahead := 0.0) -> Vector3: return (rests[i] if i < rests.size() else Vector3.ZERO).lerp(_patrol_position(i, clock + dt_ahead), _patrol_blend) if _patrol_span > 0.0 and i >= 0 and i < _patrol_axes.size() else (rests[i] if i >= 0 and i < rests.size() else Vector3.ZERO)
func clear_reform() -> void:
	if _reforming > 0: _reform_rem.fill(0.0); _reforming = 0
func begin_reform(slot: int, world_xf: Transform3D, dur := 0.45) -> void:
	var count := craft.size()
	if slot < 0 or slot >= count: return
	if _reform_rem.size() != count: _reform_rem.resize(count); _reform_rem.fill(0.0); _reform_dur.resize(count); _reform_dur.fill(0.45); _reform_pos.resize(count); _reform_rot.resize(count)
	var lxf := (global_transform.affine_inverse() * world_xf) if is_inside_tree() else world_xf
	var q := lxf.basis.orthonormalized().get_rotation_quaternion()
	_reform_pos[slot] = lxf.origin; _reform_rot[slot] = q; _reform_dur[slot] = maxf(dur, 0.05)
	if _reform_rem[slot] <= 0.0: _reforming += 1
	_reform_rem[slot] = _reform_dur[slot]
	if _patrol_span > 0.0:
		while _attitudes.size() <= slot: _attitudes.append(q)
		_attitudes[slot] = q
	if is_instance_valid(craft[slot]): (craft[slot] as Node3D).transform = Transform3D(Basis(q).scaled(Vector3.ONE * length * (0.83 if faction == "chorus" and slot % 2 else 1.0)), lxf.origin)
	clear_trails(slot)

func _make_craft(fac: String, kind: String) -> Node3D:
	_muzzle = Vector3(0.45, 0.0, 0.0) if kind == "fighter" else Vector3(0.18, -0.14, 0.0)
	var code := _model_code(fac, kind)
	var path := ship_cache_dir.path_join(code + ".scn")
	if code.is_empty() or not ResourceLoader.exists(path, "PackedScene"):
		return CRAFT.make(fac, kind)
	var t_load := Time.get_ticks_usec()
	_model_scene = ResourceLoader.load(path, "PackedScene") as PackedScene
	stage_us["wing_load"] = Time.get_ticks_usec() - t_load
	if _model_scene == null:
		return CRAFT.make(fac, kind)
	var t_inst := Time.get_ticks_usec()
	var model := _model_scene.instantiate()
	stage_us["wing_inst"] = Time.get_ticks_usec() - t_inst
	if not model is Node3D:
		model.free()
		return CRAFT.make(fac, kind)
	var body := model as Node3D
	var box := _mesh_bounds(body, body.transform)
	if box.size.x <= 0.0:
		body.free()
		return CRAFT.make(fac, kind)
	# The formation animates a unit-length root. Fit only its model child so
	# all poses, including the shorter effect passes, use the same scale.
	# CRAFT_K: a model drawn smaller than the unit length when its bulk reads too big beside the other factions' craft
	var k: float = CRAFT_K.get(code, 1.0) / box.size.x
	var fit := Transform3D(Basis.from_scale(Vector3.ONE * k), -box.get_center() * k)
	body.transform = fit * body.transform
	_stern = _engine_origin(body)
	_muzzle = _engine_origin(body, "hp_w*", _muzzle)
	var craft_root := Node3D.new()
	craft_root.name = fac + "_" + kind
	craft_root.set_meta("model_code", code)   # issue 1373: acceptance runs assert the installed model, never the code fallback
	craft_root.add_child(body)
	return craft_root


# Only one distressed craft needs the wing's smoke ribbon. Use its real exhaust and moving local frame.
func damage_exhaust() -> Dictionary:
	if craft.is_empty() or not is_instance_valid(craft[0]):
		return {}
	return {"parent": craft[0], "p": _stern}


func _engine_origin(model: Node3D, pattern := "hp_eng_*", fallback := Vector3(-0.5, 0.0, 0.0)) -> Vector3:
	var engines := model.find_children(pattern, "Node3D", true, false)
	if engines.is_empty():
		return fallback
	# One ribbon per craft starts at the centre of its authored exhausts.
	var origin := Vector3.ZERO
	for engine in engines:
		var point: Vector3 = engine.position
		var ancestor := engine.get_parent() as Node3D
		while ancestor != null:
			point = ancestor.transform * point
			ancestor = ancestor.get_parent() as Node3D
		origin += point
	return origin / engines.size()

# Measure in each craft's local frame, including nested mesh transforms and
# off-centre hulls. Never measure the ribbons or the current animated root.
func _mesh_bounds(n: Node3D, xf := Transform3D.IDENTITY) -> AABB:
	var box := AABB()
	if n is MeshInstance3D and n.mesh != null:
		box = xf * n.get_aabb()
	for child in n.get_children():
		if child is Node3D and not String(child.name).begins_with("fx_"):
			var other := _mesh_bounds(child, xf * child.transform)
			if other.size != Vector3.ZERO:
				box = box.merge(other) if box.size != Vector3.ZERO else other
	return box

func _flight_extent(r: Vector3) -> Vector3:
	# Godot's YXZ Euler order applies Z, then X, then Y. Absolute sine
	# bounds cover every rotation in step(), with cosines bounded by one.
	var z := sin(BANK.z)
	var x := sin(SPORE_BANK if faction == "chorus" else BANK.x)
	var y := sin(BANK.y)
	var rz := Vector3(r.x + r.y * z, r.y + r.x * z, r.z)
	var rx := Vector3(rz.x, rz.y + rz.z * x, rz.z + rz.y * x)
	return Vector3(rx.x + rx.z * y, rx.y, rx.z + rx.x * y)

func _side_reach(a: Vector3, b: Vector3, delta: float) -> float:
	var bank_x := SPORE_BANK if faction == "chorus" else BANK.x
	var sway := length * (SPORE_SWAY if faction == "chorus" else WEAVE.z)
	var ca := a.y * bank_x + a.x * BANK.y
	var cb := b.y * bank_x + b.x * BANK.y
	# Bank and sway share t. Maximise their combined sinusoid for each sign
	# of the absolute cosine terms, rather than adding impossible extremes.
	# This keeps slim craft (including SB4) at their original offsets.
	var peak := 0.0
	for sa in [-1.0, 1.0]:
		for sb in [-1.0, 1.0]:
			for sw in [-1.0, 1.0]:
				var c: float = ca * sa + cb * sb * cos(delta) - sway * sw * sin(delta)
				var s: float = -cb * sb * sin(delta) + sway * sw * (1.0 - cos(delta))
				peak = maxf(peak, Vector2(c, s).length())
	# sin(angle) <= abs(angle); cos(angle) <= 1. The two small product
	# terms cover roll feeding into pitch and yaw, at every flight phase.
	return a.z + b.z + peak + ((a.x + b.x) * bank_x + (a.y + b.y) * BANK.y) * BANK.z

# Issue 2499: every offset and craft size is in craft lengths, so the formation's span scales with the length; one
# shrink brings a wider wing (the six-spore Chorus swarm) inside max_span. setup() calls it; a bench that sets max_span
# after setup calls it again.
func fit_span() -> void:
	var span := formation_span()
	if max_span <= 0.0 or span <= max_span:
		return
	length *= max_span / span
	trail_mat.set_shader_parameter(P_TRAIL_LEN, length)
	for i in craft.size():
		craft[i].scale = Vector3.ONE * length * (0.83 if faction == "chorus" and i % 2 else 1.0)
		var mat: ShaderMaterial = _trail_mats[i]
		if mat != null:
			mat.set_shader_parameter(P_TRAIL_LEN, length)
	fit_formation()


# Issue 2499: the travel formation's widest extent on the board, its craft slots plus one craft length.
func formation_span() -> float:
	if rests.is_empty():
		return length
	var lo := Vector2(INF, INF)
	var hi := -lo
	for r: Vector3 in rests:
		lo = lo.min(Vector2(r.x, r.z))
		hi = hi.max(Vector2(r.x, r.z))
	return maxf(hi.x - lo.x, hi.y - lo.y) + length

# Also callable after replacing a preview's craft meshes. Normal play measures
# its actual geometry once at setup, without per-frame mesh walks.
func fit_formation() -> void:
	rests.clear()
	var extents: Array[Vector3] = []
	var radii: Array[Vector3] = []
	var row_length := length
	for i in craft.size():
		var box := _mesh_bounds(craft[i])
		row_length = maxf(row_length, box.size.x * length)
		var scale_k := length * (0.83 if faction == "chorus" and i % 2 else 1.0)
		var r := box.position.abs().max(box.end.abs()) * scale_k * (1.0 + BREATH if faction == "chorus" else 1.0)
		radii.append(r)
		extents.append(_flight_extent(r))
	# A symmetric arrowhead (R280): the leader at the origin, then row 1 holds
	# two craft, row 2 three, and so on, every row centred on the leader's line
	# and spread by the same lateral step. Counts 3 and 6 read as a clean
	# triangle; any other count fills the rows in order (setup accepts any).
	rests.resize(craft.size())
	rests.fill(Vector3.ZERO)
	var idx := 1
	var row := 1
	while idx < craft.size():
		var in_row := row + 1
		for k in in_row:
			if idx >= craft.size():
				break
			var lateral := (float(in_row - 1) * 0.5 - float(k)) * 1.9 * length
			rests[idx] = Vector3(-0.95 * float(row) * row_length,
				(0.12 if idx % 2 else -0.09) * length, lateral)
			idx += 1
		row += 1
	var width_k := 1.0
	var depth_k := 1.0
	for i in craft.size():
		for j in i:
			var apart: Vector3 = (rests[i] - rests[j]).abs()
			var need_x: float = extents[i].x + extents[j].x + (2.0 * WEAVE.x + CLEARANCE) * length
			if is_zero_approx(apart.z):
				# Same lateral line: the leader against an even row's centre
				# craft (R280's wedge). Only more depth can separate them.
				if apart.x > 1e-6:
					depth_k = maxf(depth_k, need_x / apart.x)
			elif apart.x < need_x:
				var reach := _side_reach(radii[i], radii[j], (j - i) * 1.73)
				width_k = maxf(width_k, (reach + CLEARANCE * length) / apart.z)
	for i in rests.size():
		rests[i].z *= width_k
		rests[i].x *= depth_k
	if patrol_limit > 0.0 and not rests.is_empty():
		_fit_patrol(radii)


func _fit_patrol(radii: Array[Vector3]) -> void:
	# A sphere around each measured mesh covers any bank or roll. Every pocket
	# fits inside the hex's incircle, and adjacent pockets on a tier are separated
	# by a plane halfway between their centres.
	var reach := 0.0
	for r in radii:
		reach = maxf(reach, r.length())
	var pad := CLEARANCE * length * 0.5
	var room := maxf(0.0, patrol_limit - reach - pad)
	_patrol_center = room * 0.79
	_patrol_tier = reach + pad
	var half_gap := sqrt(3.0) * 0.5
	var radial_projection := half_gap * PATROL_ASPECT / (1.0 + JINK)
	# Support of the ellipse along the separating plane's normal, plus the jink.
	var toward_neighbor := Vector2(radial_projection, 0.5).length() + radial_projection * JINK
	var hi := clampf((_patrol_center * half_gap - reach - pad) / toward_neighbor, 0.0, 2.9)
	var lo := 0.0
	for attempt in 10:
		var span := (lo + hi) * 0.5
		if Vector2(_patrol_center + span * PATROL_ASPECT, span).length() <= room:
			lo = span
		else:
			hi = span
	_patrol_span = lo
	_path_ready = false
	_patrol_axes.clear()
	for i in rests.size():
		var angle := -TAU * float(i % 3) / 3.0 + (PI / 3.0 if i >= 3 else 0.0)
		_patrol_axes.append(Vector3(cos(angle), 0.0, sin(angle)))


func _roll_progress(i: int, t: float) -> float:
	# Only one craft breaks into a climbing roll at a time, then another takes a turn.
	var count := mini(craft.size(), PATROL_PERIODS.size())
	var beat := fposmod(t + phase, ROLL_SLOT * count)
	return smoothstep(0.0, ROLL_TIME, beat - i * ROLL_SLOT)


func _patrol_position(i: int, t: float) -> Vector3:
	var p := phase + i * 2.41
	var a: float = t * TAU / PATROL_PERIODS[i % PATROL_PERIODS.size()] + p
	# A quicker cut across one part of the loop, with a slower return to the wing.
	a += 0.28 * sin(a + p) + 0.11 * sin(2.0 * a - p)
	var spread := 0.76 + 0.24 * sin(t * 0.58 + phase) * cos(t * 0.22 + p)
	var span := _patrol_span * (1.0 - 0.12 * float(i % 3))
	var minor := (cos(a) + JINK * sin(2.0 * a + p)) / (1.0 + JINK)
	var radial := _patrol_center + span * PATROL_ASPECT * (spread * minor - 0.6 * (1.0 - spread))
	var axis := _patrol_axes[i]
	var rise := sin(a + p) * (0.44 + 0.13 * float(i % 3)) * _motion_k
	var climb := 1.65 * pow(sin(PI * _roll_progress(i, t)), 2.0) * _motion_k
	# Keep the tiers apart even during the dive or climb, without shrinking the spores.
	var y := rise + climb
	if craft.size() > 3:
		y = (_patrol_tier + 0.7 + y) * (-1.0 if i >= 3 else 1.0)
	return axis * radial + axis.cross(Vector3.UP) * (span * spread * sin(a)) + Vector3.UP * y


# Keep each craft's grid of loop points around the clock. A frame usually needs none, or one new point per craft; a jump
# in the clock samples the whole span again.
func _follow_paths(first: int) -> void:
	var moved := first - _path_k
	var keep := maxi(0, PATH_POINTS - moved) if _path_ready and moved >= 0 and _paths.size() == craft.size() else 0
	_paths.resize(craft.size())
	for i in craft.size():
		var path := _paths[i]
		path.resize(PATH_POINTS)
		for j in keep:
			path[j] = path[j + moved]
		for j in range(keep, PATH_POINTS):
			path[j] = _patrol_position(i, float(first + j) * PATH_STEP)
		_paths[i] = path
	_path_k = first
	_path_ready = true


func _patrol_attitude(i: int, before: Vector3, pos: Vector3, after: Vector3) -> Quaternion:
	var enter := (pos - before).normalized()
	var leave := (after - pos).normalized()
	# Bow along the flight path; use signed curvature for the ordinary bank.
	var bow := (enter + leave).normalized()
	var side := bow.cross(Vector3.UP).normalized()
	var bank := clampf(-enter.cross(leave).y * 4.5, -0.68, 0.68) * _motion_k
	var raw_roll := TAU * _roll_progress(i, clock) * (1.0 if i % 2 == 0 else -1.0)
	var roll := raw_roll if _motion_k >= 1.0 else wrapf(raw_roll, -PI, PI) * _motion_k
	return (Basis(bow, side.cross(bow), side) * Basis(Vector3.RIGHT, bank + roll)).get_rotation_quaternion()

func _process(dt: float) -> void:
	step(dt)


# Battle wings are stepped by ShipView and attack runs by FX, both in effect seconds.
func step(dt: float) -> void:
	clock += dt
	sample_t += dt
	var sample := sample_t >= 1.0 / 30.0
	if sample: sample_t = 0.0
	var craft_count := craft.size()
	if not active:
		var all_drained := true
		for i in craft_count:
			if not _trail_hists[i].is_empty() or (_trail_flags[i] & _TRAIL_DRAINED_MASK) != _TRAIL_DRAINED_IDLE:
				all_drained = false
				break
		if all_drained:
			for i in craft_count:
				var dmat: ShaderMaterial = _trail_mats[i]
				if dmat != null:
					dmat.set_shader_parameter(P_CLOCK, clock)
			return
	# Issue 1467: cap the pose correction on a slow frame. Weave and trail age keep the full effect time.
	var pose_dt := minf(dt, 1.0 / 30.0)
	var want_m := 0.0 if calm else 1.0
	if _motion_k != want_m: _motion_k = want_m if dt <= 0.0 else move_toward(_motion_k, want_m, 6.0 * pose_dt); _path_ready = false
	var gain := 0.0
	if active and _patrol_span > 0.0:
		_patrol_blend = maxf(patrol_target, _patrol_blend - 2.0 * dt)
		gain = smoothstep(0.0, 1.0, _patrol_blend)
	var chorus := faction == "chorus"
	var ease := 1.0 - exp(-24.0 * pose_dt) if gain > 0.0 and pose_dt > 0.0 else 0.0
	var path_w := 0.0
	if gain == 1.0 and _motion_k == want_m:
		var at := clock / PATH_STEP
		var first := floori(at) - PATH_TURN - 1
		path_w = at - floorf(at)
		if not _path_ready or first != _path_k or _paths.size() != craft_count:
			_follow_paths(first)
	var far := length * 8.0
	var placed := is_inside_tree()
	var home := global_transform if placed else Transform3D.IDENTITY
	for i in craft_count:
		var hist: Array = _trail_hists[i]
		var flags: int = _trail_flags[i]
		if not active and hist.is_empty() and (flags & _TRAIL_DRAINED_MASK) == _TRAIL_DRAINED_IDLE:
			var dmat: ShaderMaterial = _trail_mats[i]
			if dmat != null:
				dmat.set_shader_parameter(P_CLOCK, clock)
			continue
		var n: Node3D = craft[i]
		var pose: Transform3D
		if active:
			var t := clock * (1.8 if chorus else 1.25) + phase + i * 1.73
			var pos := Vector3.ZERO
			var facing := Basis.IDENTITY
			var attitude := Quaternion.IDENTITY
			# A parked wing flies the loop alone, so the travel weave is only worked out while some of it shows.
			if gain < 1.0:
				var sway := SPORE_SWAY if chorus else WEAVE.z
				pos = rests[i] + length * _motion_k * Vector3(sin(t * 0.77) * WEAVE.x, sin(t * 1.19) * WEAVE.y, sin(t) * sway)
				# Bow follows the weave; roll anticipates the next turn.
				var bank := Vector3(-cos(t) * (SPORE_BANK if chorus else BANK.x), -cos(t) * BANK.y, cos(t * 1.19) * BANK.z) * _motion_k
				facing = Basis.from_euler(bank)
				if _patrol_span > 0.0:
					attitude = facing.get_rotation_quaternion()
			if gain > 0.0:
				var parked := Vector3.ZERO
				var flown := Quaternion.IDENTITY
				var exact := gain < 1.0 or _motion_k != want_m
				if not exact:
					var path := _paths[i]
					var before := path[1].cubic_interpolate(path[2], path[0], path[3], path_w)
					parked = path[PATH_TURN + 1].cubic_interpolate(path[PATH_TURN + 2], path[PATH_TURN], path[PATH_TURN + 3], path_w)
					var after := path[PATH_POINTS - 3].cubic_interpolate(path[PATH_POINTS - 2], path[PATH_POINTS - 4], path[PATH_POINTS - 1], path_w)
					flown = _patrol_attitude(i, before, parked, after)
					exact = pose_dt > 0.0 and absf(_attitudes[i].dot(flown)) < WIDE_TURN
				# The slerps below go the shorter way round. Half a turn apart, the grid's rounding could pick the other way, so a
				# hand-off, and any other wide turn, flies the loop's own points.
				if exact:
					parked = _patrol_position(i, clock)
					flown = _patrol_attitude(i, _patrol_position(i, clock - TURN_SAMPLE), parked, _patrol_position(i, clock + TURN_SAMPLE))
				if gain < 1.0:
					pos = pos.lerp(parked, gain)
					attitude = attitude.slerp(flown, gain)
				else:
					pos = parked
					attitude = flown
				# Filter the hand-off when a craft turns through the travel pose's back side.
				if pose_dt > 0.0:
					var last := _attitudes[i]
					var weight := ease
					if gain < 1.0:
						var turn := 2.0 * acos(clampf(absf(last.dot(attitude)), 0.0, 1.0))
						weight = minf(weight, 12.0 * pose_dt / maxf(turn, 0.001))
					attitude = last.slerp(attitude, weight).normalized()
				facing = Basis(attitude)
			if _reforming > 0 and i < _reform_rem.size() and _reform_rem[i] > 0.0:
				_reform_rem[i] = maxf(_reform_rem[i] - dt, 0.0); var rw := smoothstep(0.0, 1.0, 1.0 - _reform_rem[i] / _reform_dur[i])
				pos = _reform_pos[i].lerp(pos, rw); var q_cur := _reform_rot[i].slerp(attitude if _patrol_span > 0.0 else facing.get_rotation_quaternion(), rw).normalized()
				facing = Basis(q_cur); if _patrol_span > 0.0: attitude = q_cur
				if _reform_rem[i] <= 0.0: _reforming -= 1
			if _patrol_span > 0.0:
				if i == _attitudes.size(): _attitudes.append(attitude)
				else: _attitudes[i] = attitude
			var size := length * ((0.83 if i % 2 else 1.0) * (1.0 + BREATH * sin(t * 2.0) * _motion_k) if chorus else 1.0) * _fade
			pose = Transform3D(facing.scaled(Vector3.ONE * size), pos)
			n.transform = pose
		else:
			pose = n.transform
		var stern := home * (pose * _stern) if placed else Vector3.ZERO
		var changed := false
		if not hist.is_empty() and stern.distance_to(hist[0][0]) > far:
			while not hist.is_empty(): _spare_rows.append(hist.pop_back())
			changed = true
		if active and sample and n.visible:
			var wake := -(home.basis * pose.basis.x).normalized()
			var row: Array
			if _spare_rows.is_empty():
				row = [stern, clock, wake]
			else:
				row = _spare_rows.pop_back()
				row[0] = stern
				row[1] = clock
				row[2] = wake
			hist.push_front(row)
			changed = true
		# issue 1558 item 9: drop old samples on the same 30 Hz step that adds one, so the mesh is rebuilt once per sample,
		# not on the frames between (the oldest sample lingers at most 1/30 s past its life, where the shader has faded it)
		if sample or not active:
			while not hist.is_empty() and (clock - float(hist[-1][1]) > trail_life or hist.size() > 20):
				_spare_rows.append(hist.pop_back())
				changed = true
		var mat: ShaderMaterial = _trail_mats[i]
		if mat != null:
			mat.set_shader_parameter(P_CLOCK, clock)
			mat.set_shader_parameter(P_HEAD, stern)
			# These follow the sample endpoints, so they only move when the samples do.
			if changed or (flags & _TRAIL_TOLD) == 0:
				flags |= _TRAIL_TOLD
				_trail_flags[i] = flags
				if not hist.is_empty():
					mat.set_shader_parameter(P_NEWEST, float(hist[0][1]))
					mat.set_shader_parameter(P_OLDEST, float(hist[-1][1]))
					mat.set_shader_parameter(P_READY, 1.0)
				else:
					mat.set_shader_parameter(P_READY, 0.0)
		# issue 221: the shader ages the ribbon; the mesh only changes with its samples
		if changed or (flags & _TRAIL_BUILT) == 0:
			_draw_trail_at(i)


func _draw_trail_at(i: int) -> void:
	var flags: int = _trail_flags[i]
	if _trail_hists[i].size() < 2:
		if (flags & _TRAIL_HAS_SURFACE) != 0:
			_trail_meshes[i].clear_surfaces()
		_trail_flags[i] = (flags | _TRAIL_BUILT) & (0xFF ^ _TRAIL_HAS_SURFACE)
		return
	_draw_idx = i
	_draw_trail(trails[i])
	_draw_idx = -1


# Each sample is a pair of vertices: the stern point, its wake direction and birth time; the vertex shader drifts, widens
# and fades them. A surface setting holds until it is set again, so vertices that share one set it once (issue 4312).
func _draw_trail(tr: Dictionary) -> void:
	var idx := _draw_idx
	var mesh: ImmediateMesh
	var hist: Array
	if idx >= 0:
		mesh = _trail_meshes[idx]
		hist = _trail_hists[idx]
		var flags: int = _trail_flags[idx]
		if (flags & _TRAIL_HAS_SURFACE) != 0:
			mesh.clear_surfaces()
		_trail_flags[idx] = flags | _TRAIL_BUILT | _TRAIL_HAS_SURFACE
	else:
		tr["built"] = true
		mesh = (tr["node"] as MeshInstance3D).mesh as ImmediateMesh
		hist = tr["hist"]
		mesh.clear_surfaces()
		if hist.size() < 2:
			return
	mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
	mesh.surface_set_color(_trail_col)
	for row: Array in hist:
		var p: Vector3 = row[0]
		mesh.surface_set_normal(row[2])
		mesh.surface_set_uv2(Vector2(row[1], 0.0))
		mesh.surface_set_uv(Vector2(0.0, 0.0))
		mesh.surface_add_vertex(p)
		mesh.surface_set_uv(Vector2(0.0, 1.0))
		mesh.surface_add_vertex(p)
	mesh.surface_end()
