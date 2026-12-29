extends RefCounted
# GPU particle storage for the effects library.
#
# Every particle is static data on the GPU (start time, motion, colour, size, kind); the shaders work out its age from
# the effect clock, so the CPU never animates particles. Two containers share one vertex format:
#   Pool  : a fixed-size ring buffer in world space for one-shot particles. Emitting writes the particle's 20 floats into
#           the next slot (all of its vertices) and marks the range dirty; flush() uploads only the dirty range once a
#           frame (RenderingServer.mesh_surface_update_attribute_region). The oldest particle is overwritten when the
#           ring wraps, so capacity is sized for several seconds of the heaviest fighting.
#   Batch : built once, then static, usually attached to a ship (looping particles: engine cores, breach fires).
# Attribute layout per vertex (checked on Godot 4.7.2): uv(2) uv2(2) custom0(4) custom1(4) custom2(4) custom3(4), 80 bytes.

const STRIDE := 20
const BIG := AABB(Vector3(-4000, -4000, -4000), Vector3(8000, 8000, 8000))
const QUAD := [Vector2(-0.5, -0.5), Vector2(0.5, -0.5), Vector2(0.5, 0.5), Vector2(-0.5, 0.5)]
const STREAK := [Vector2(0, -0.5), Vector2(1, -0.5), Vector2(1, 0.5), Vector2(0, 0.5)]
const FMT := (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT) | (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT) \
	| (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM2_SHIFT) | (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM3_SHIFT)


# Fixed strip for shader-driven trails: VERTEX.x is the history index, UV.y is the side.
static func trail_strip(fx, points: int) -> ArrayMesh:
	var key := "trail_strip_%d" % points
	if fx.dstate.has(key):
		return fx.dstate[key]
	var verts := PackedVector3Array()
	var uv := PackedVector2Array()
	var idx := PackedInt32Array()
	for i in points:
		for side in [-0.5, 0.5]:
			verts.append(Vector3(float(i), 0.0, 0.0))
			uv.append(Vector2(0.0, side))
	for i in points - 1:
		var q := i * 2
		idx.append_array(PackedInt32Array([q, q + 1, q + 3, q, q + 3, q + 2]))
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_TEX_UV] = uv
	arr[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	mesh.custom_aabb = BIG
	fx.dstate[key] = mesh
	return mesh


# Pack a particle: a0..a3 are the four vec4s, a4 = (period, accel, drag, spin). Returns the 20 floats in GPU order.
static func pack(a0: Vector4, a1: Vector4, a2: Vector4, a3: Vector4, a4: Vector4) -> PackedFloat32Array:
	return PackedFloat32Array([a4.x, a4.y, a4.z, a4.w, a0.x, a0.y, a0.z, a0.w, a1.x, a1.y, a1.z, a1.w, a2.x, a2.y, a2.z, a2.w,
		a3.x, a3.y, a3.z, a3.w])


static func _surface(verts: PackedVector3Array, normals: PackedVector3Array, idx: PackedInt32Array, data: PackedFloat32Array) -> Array:
	var n = verts.size()
	var uv = PackedVector2Array()
	var uv2 = PackedVector2Array()
	var c = [PackedFloat32Array(), PackedFloat32Array(), PackedFloat32Array(), PackedFloat32Array()]
	uv.resize(n)
	uv2.resize(n)
	for k in 4:
		c[k].resize(n * 4)
	for i in n:
		var o = i * STRIDE
		uv[i] = Vector2(data[o], data[o + 1])
		uv2[i] = Vector2(data[o + 2], data[o + 3])
		for k in 4:
			for j in 4:
				c[k][i * 4 + j] = data[o + 4 + k * 4 + j]
	var arr = []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	if not normals.is_empty():
		arr[Mesh.ARRAY_NORMAL] = normals
	arr[Mesh.ARRAY_TEX_UV] = uv
	arr[Mesh.ARRAY_TEX_UV2] = uv2
	arr[Mesh.ARRAY_CUSTOM0] = c[0]
	arr[Mesh.ARRAY_CUSTOM1] = c[1]
	arr[Mesh.ARRAY_CUSTOM2] = c[2]
	arr[Mesh.ARRAY_CUSTOM3] = c[3]
	arr[Mesh.ARRAY_INDEX] = idx
	return arr


static func _instance(arr: Array, mat: Material, parent: Node, name: String) -> MeshInstance3D:
	var am = ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], {}, FMT)
	am.custom_aabb = BIG
	var mi = MeshInstance3D.new()
	mi.name = name
	mi.mesh = am
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.extra_cull_margin = 16384.0
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	parent.add_child(mi)
	return mi


# ---------------------------------------------------------------- Pool (dynamic ring)

# n copies of a pattern, by doubling (native copies, no per-element script loop)
static func repeat_f(pattern: PackedFloat32Array, n: int) -> PackedFloat32Array:
	var out = pattern.duplicate()
	var have = 1
	while have * 2 <= n:
		out.append_array(out)
		have *= 2
	if have < n:
		out.append_array(out.slice(0, (n - have) * pattern.size()))
	return out


static func repeat_v3(pattern: PackedVector3Array, n: int) -> PackedVector3Array:
	var out = pattern.duplicate()
	var have = 1
	while have * 2 <= n:
		out.append_array(out)
		have *= 2
	if have < n:
		out.append_array(out.slice(0, (n - have) * pattern.size()))
	return out


class Pool:
	var cap = 0
	var vpp = 4            # vertices per particle
	var head = 0
	var start = 0
	var pending = PackedFloat32Array()
	var n_pending = 0
	var mi: MeshInstance3D
	var rid: RID
	var emitted = 0
	var uploads := 0       # attribute regions sent so far (the checks count them)
	# Issue 4171: slots a live beam moved since the last flush, slot -> the beam's particle entry. flush() sends neighbours
	# as one region, so a beam made of many particles costs a few uploads a frame instead of one per particle.
	var _moved := {}
	var _still := {}   # issue 4313: a live beam's slots nobody sees this frame, left as they were sent

	# shape: [verts, normals (or empty), idx] for one particle; shape_fn (optional) gives each slot its own shape
	func _init(capacity: int, mat: Material, parent: Node, name: String, shape: Array, shape_fn: Callable = Callable()) -> void:
		var P = load("res://fx/fx_pool.gd")
		cap = capacity
		vpp = (shape[0] as PackedVector3Array).size()
		var verts = PackedVector3Array()
		var nrm = PackedVector3Array()
		var idx = PackedInt32Array()
		if shape_fn.is_valid():
			for s in cap:
				var one: Array = shape_fn.call()
				var b = verts.size()
				verts.append_array(one[0])
				nrm.append_array(one[1])
				for i in (one[2] as PackedInt32Array):
					idx.append(b + i)
		else:
			verts = P.repeat_v3(shape[0], cap)
			if not (shape[1] as PackedVector3Array).is_empty():
				nrm = P.repeat_v3(shape[1], cap)
			var one_idx: PackedInt32Array = shape[2]
			idx.resize(cap * one_idx.size())
			var k = 0
			for s in cap:
				var b = s * vpp
				for i in one_idx:
					idx[k] = b + i
					k += 1
		var n = cap * vpp
		var arr = []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = verts
		if not nrm.is_empty():
			arr[Mesh.ARRAY_NORMAL] = nrm
		var z2 = PackedVector2Array()
		z2.resize(n)
		arr[Mesh.ARRAY_TEX_UV] = z2
		arr[Mesh.ARRAY_TEX_UV2] = z2
		# dead on arrival: start time far in the future
		arr[Mesh.ARRAY_CUSTOM0] = P.repeat_f(PackedFloat32Array([0.0, 0.0, 0.0, 1e9]), n)
		var z4 = PackedFloat32Array()
		z4.resize(n * 4)
		arr[Mesh.ARRAY_CUSTOM1] = z4
		arr[Mesh.ARRAY_CUSTOM2] = z4
		arr[Mesh.ARRAY_CUSTOM3] = z4
		arr[Mesh.ARRAY_INDEX] = idx
		mi = P._instance(arr, mat, parent, name)
		rid = mi.mesh.get_rid()

	const SEEN_SLACK := 0.05   # seconds

	# A beam can bind the just-emitted slot without changing the sprite and ring APIs.
	var last_packet := PackedFloat32Array()

	func bind_beam(beam: Dictionary, role: String, fraction := -1.0, span_floor := 0.0, span_scale := 0.0) -> void:
		if beam.is_empty():
			return
		var p := last_packet
		var offset := (Vector3(p[4], p[5], p[6]) - Vector3(beam["from"])).dot(beam["dir"])
		# Issue 4313: the shader draws nothing before the birth or after the life, so only a particle in between needs the
		# beam's live pose (fx_weapons.gd _update_beam_poses). A ribbon keeps its clock in uv; every other one in custom0.w
		# and custom1.w. The slack covers the shader's 32 bit clock.
		var birth: float = p[0] if role == "ribbon" else p[7]
		var life: float = p[1] if role == "ribbon" else p[11]
		beam["particles"].append({"pool": self, "slot": posmod(head - 1, cap), "serial": emitted - 1,
			"data": p, "role": role, "offset": offset, "seen_from": birth - SEEN_SLACK, "seen_to": birth + life + SEEN_SLACK})
		if role == "lens":
			beam["particles"].back().merge({"fraction": fraction, "floor": span_floor, "scale": span_scale})

	func emit(p: PackedFloat32Array) -> void:
		last_packet = p
		if n_pending == 0:
			start = head
		for v in vpp:
			pending.append_array(p)
		n_pending += 1
		head += 1
		emitted += 1
		if head >= cap:
			flush()
			head = 0

	# Keep the original birth, lifetime and seed. Never overwrite a slot reused by a later shot.
	func move_beam(part: Dictionary, origin: Vector3, axis: Vector3, length: float) -> void:
		if emitted - int(part["serial"]) > cap:
			return
		var p: PackedFloat32Array = part["data"]
		var directed: bool = part["role"] in ["ribbon", "ring", "lens", "harmonic"]
		var resized := false
		if part["role"] == "harmonic":
			var speed := length / p[11]
			resized = not is_equal_approx(p[1], speed)
			p[1] = speed
		elif part["role"] == "lens" and part["scale"] > 0.0:
			var span := maxf(part["floor"], length * float(part["scale"]))
			resized = not is_equal_approx(p[16], span * 0.9)
			p[16] = span * 0.9
			p[17] = span * 1.15
		if not resized and Vector3(p[4], p[5], p[6]) == origin and (not directed or Vector3(p[8], p[9], p[10]) == axis) \
				and (part["role"] != "ribbon" or is_equal_approx(p[11], length)):
			return
		p[4] = origin.x
		p[5] = origin.y
		p[6] = origin.z
		if directed:
			p[8] = axis.x
			p[9] = axis.y
			p[10] = axis.z
		if part["role"] == "ribbon":
			p[11] = length
		_moved[int(part["slot"])] = part

	# Issue 4313: this particle is not on screen, so it keeps its pose. Its slot is noted only so flush() can still send its
	# moved neighbours as one region: what it would send for this one is what the card already holds.
	func hold_beam(part: Dictionary) -> void:
		_still[int(part["slot"])] = part

	# Issue 4183: a live round keeps its birth, stop time and seed while its path turns to the target's live contact.
	# `along` is its velocity, or the unit axis of a trace or a ribbon, whose `length` goes with it. Same slot guard as a beam.
	func steer(part: Dictionary, at: Vector3, along: Vector3, length := -1.0) -> void:
		if emitted - int(part["serial"]) > cap:
			return
		var p: PackedFloat32Array = part["data"]
		p[4] = at.x
		p[5] = at.y
		p[6] = at.z
		p[8] = along.x
		p[9] = along.y
		p[10] = along.z
		if length >= 0.0:
			p[16 if part["role"] == "trace" else 11] = length
		_moved[int(part["slot"])] = part

	# New particles first, then the moved ones, so a beam born and moved in one frame ends on its moved pose.
	func flush() -> void:
		if n_pending > 0:
			_upload(start, pending)
			pending.clear()
			n_pending = 0
		if not _moved.is_empty():
			_flush_moved()
		if not _still.is_empty():
			_still.clear()

	# The particles a moved beam still owns, in slot order, adjacent slots joined into one region. The serial is tested
	# again here: a later shot may have taken the slot since the move was queued, and it must not inherit the beam's pose.
	func _flush_moved() -> void:
		var slots := _moved.keys()
		slots.sort()
		var run := PackedFloat32Array()
		var first := -1
		var next := -1
		for slot: int in slots:
			var part: Dictionary = _moved[slot]
			if emitted - int(part["serial"]) > cap:
				continue
			if slot != next and first >= 0 and not _bridge(run, next, slot):
				_upload(first, run)
				run.clear()
				first = -1
			if first < 0:
				first = slot
			var p: PackedFloat32Array = part["data"]
			for v in vpp:
				run.append_array(p)
			next = slot + 1
		if first >= 0:
			_upload(first, run)
		_moved.clear()

	# True when every slot from `from` up to `to` is an unseen particle of a live beam: their data joins the run as it is.
	func _bridge(run: PackedFloat32Array, from: int, to: int) -> bool:
		for slot in range(from, to):
			var part: Dictionary = _still.get(slot, {})
			if part.is_empty() or emitted - int(part["serial"]) > cap:
				return false
		for slot in range(from, to):
			var p: PackedFloat32Array = _still[slot]["data"]
			for v in vpp:
				run.append_array(p)
		return true

	func _upload(slot: int, data: PackedFloat32Array) -> void:
		uploads += 1
		RenderingServer.mesh_surface_update_attribute_region(rid, 0, slot * vpp * STRIDE * 4, data.to_byte_array())

	# A kept stage's next battle: no beam of the last one may still write into a slot.
	func drop_moves() -> void:
		_moved.clear()
		_still.clear()


# Optional traces may be booked well before launch. Only the current effect clock
# can release the next slot, never the birth time of the incoming shot.
class WakePool extends Pool:
	var _expires := PackedFloat64Array()

	func _init(slots: int, mat: Material, parent: Node, shape: Array) -> void:
		super(slots, mat, parent, "fx_laser_wakes", shape)
		_expires.resize(slots)
		_expires.fill(-INF)

	func try_emit(p: PackedFloat32Array, now: float) -> bool:
		if _expires[head] > Vector2(now, 0.0).x:   # scene_t is a 32-bit shader clock
			return false
		_expires[head] = p[7] + p[11]
		emit(p)
		return true

	func drop_moves() -> void:
		super.drop_moves()
		_expires.fill(-INF)


# ---------------------------------------------------------------- Batch (static, built once)

class Batch:
	var particle_count := 0
	var verts = PackedVector3Array()
	var nrm = PackedVector3Array()
	var idx = PackedInt32Array()
	var data = PackedFloat32Array()

	func add(shape: Array, p: PackedFloat32Array) -> void:
		particle_count += 1
		var b = verts.size()
		verts.append_array(shape[0])
		if not (shape[1] as PackedVector3Array).is_empty():
			nrm.append_array(shape[1])
		for i in (shape[2] as PackedInt32Array):
			idx.append(b + i)
		for v in (shape[0] as PackedVector3Array).size():
			data.append_array(p)

	func count() -> int:
		return verts.size()

	func build(mat: Material, parent: Node, name: String) -> MeshInstance3D:
		if verts.is_empty():
			return null
		var arr: Array = load("res://fx/fx_pool.gd")._surface(verts, nrm, idx, data)
		return load("res://fx/fx_pool.gd")._instance(arr, mat, parent, name)


# ---------------------------------------------------------------- particle shapes

static func quad_shape() -> Array:
	var v = PackedVector3Array()
	for c in QUAD:
		v.append(Vector3(c.x, c.y, 0))
	return [v, PackedVector3Array(), PackedInt32Array([0, 1, 2, 0, 2, 3])]


static func streak_shape() -> Array:
	var v = PackedVector3Array()
	for c in STREAK:
		v.append(Vector3(c.x, c.y, 0))
	return [v, PackedVector3Array(), PackedInt32Array([0, 1, 2, 0, 2, 3])]


static func ribbon_shape(segs: int) -> Array:
	var v = PackedVector3Array()
	var idx = PackedInt32Array()
	for j in segs + 1:
		v.append(Vector3(float(j) / segs, -0.5, 0))
		v.append(Vector3(float(j) / segs, 0.5, 0))
	for j in segs:
		var q = j * 2
		idx.append_array(PackedInt32Array([q, q + 1, q + 3, q, q + 3, q + 2]))
	return [v, PackedVector3Array(), idx]


# a jittered octahedron, flat shaded (24 vertices), for debris chips
static func shard_shape(rng: RandomNumberGenerator) -> Array:
	var P: Array = []
	for q in [Vector3(1, 0, 0), Vector3(-1, 0, 0), Vector3(0, 1, 0), Vector3(0, -1, 0), Vector3(0, 0, 1), Vector3(0, 0, -1)]:
		var j = 0.5 + rng.randf() * 0.5
		P.append(Vector3(q.x * j * (0.5 + rng.randf() * 0.6), q.y * j * 0.65, q.z * j * (0.5 + rng.randf() * 0.6)))
	var F = [[0, 2, 4], [4, 2, 1], [1, 2, 5], [5, 2, 0], [4, 3, 0], [1, 3, 4], [5, 3, 1], [0, 3, 5]]
	var v = PackedVector3Array()
	var n = PackedVector3Array()
	var idx = PackedInt32Array()
	for f in F:
		var pa: Vector3 = P[f[0]]
		var pb: Vector3 = P[f[1]]
		var pc: Vector3 = P[f[2]]
		var nn = (pb - pa).cross(pc - pa).normalized()
		var b = v.size()
		v.append_array(PackedVector3Array([pa, pb, pc]))
		n.append_array(PackedVector3Array([nn, nn, nn]))
		idx.append_array(PackedInt32Array([b, b + 2, b + 1]))
	return [v, n, idx]


# ---------------------------------------------------------------- Pictures (reused quads, issue 1237)

# Issue 1237 (Neon audit F7.2): a capital death made about 60 one-shot pictures (baked flipbooks, staged flashes and
# smoke), each with its own MeshInstance3D, QuadMesh and ShaderMaterial, freed again a second or two later; three
# capitals dying together made close to 200 of each. The pictures now come from one pool per fx node, keyed by the
# material they draw with (shader and baked textures), and go back to it when their life ends. A returned picture is
# hidden, renamed, stripped of its metas and has every non-texture shader value put back to the shader's default, so
# the next user starts from the same state a new material would have. Nothing here is static: the pool lives in
# fx.dstate and its nodes are fx's children, so both go with the fx node (no entry for render/static_caches.gd).
class Pictures:
	const KEEP := 64        # free pictures kept per key; more than that are freed
	const NAME := "fx_pooled_picture"
	const KEEP_METAS := {&"pic_key": true, &"pic_bank": true, &"pic_gen": true, &"pic_live": true}
	# Banks whose callers always write every dynamic uniform on take(), keeping static atlas/spec uniforms intact.
	const SELF_RESET_KEYS := {"core_body": true, "split_gas": true}
	const SELF_RESET_PREFIXES := ["combat_vfx|", "wgas|", "wburst|", "impact|"]
	var quad: QuadMesh
	var free_by_key := {}   # key -> Array of hidden MeshInstance3D
	var uniforms := {}      # Shader -> PackedStringArray of its non-texture uniform names
	var _self_reset_cache := {}
	var _live_gens := {}    # instance_id -> pic_gen for every currently checked-out picture
	var made := 0           # pictures built (new nodes and materials)
	var reused := 0         # pictures taken back out of the pool
	var live := 0
	# Issue 4326: a returned picture's own name instead of the shared one. A name that is taken makes Godot count up through
	# its siblings for a free one: 20 us a picture beside 300 others.
	var own_names := false

	func _init() -> void:
		quad = QuadMesh.new()
		quad.size = Vector2.ONE

	func clear_live() -> void:
		_live_gens.clear()
		live = 0

	func drop_live(mi: MeshInstance3D, gen := -1) -> void:
		if not is_instance_valid(mi):
			prune_dead()
			return
		var iid := mi.get_instance_id()
		if not _live_gens.has(iid):
			return
		if gen >= 0 and int(_live_gens[iid]) != gen:
			return
		_live_gens.erase(iid)
		mi.set_meta("pic_live", false)
		live = _live_gens.size()

	func prune_dead() -> void:
		if _live_gens.is_empty():
			live = 0
			return
		for iid in _live_gens.keys():
			if not is_instance_id_valid(iid):
				_live_gens.erase(iid)
		live = _live_gens.size()

	func _is_self_reset(key: String) -> bool:
		if _self_reset_cache.has(key):
			return bool(_self_reset_cache[key])
		var ok := SELF_RESET_KEYS.has(key)
		if not ok:
			for prefix in SELF_RESET_PREFIXES:
				if key.begins_with(prefix):
					ok = true
					break
		_self_reset_cache[key] = ok
		return ok

	# Pre-populate a bank under `parent` during warmup so the first combat volley reuses warm nodes instead of allocating.
	func prewarm(parent: Node, key: String, make: Callable, count: int, variant := "") -> int:
		if count <= 0 or not is_instance_valid(parent):
			return 0
		var bank := key if variant.is_empty() else key + "|" + variant
		var free: Array = free_by_key.get(bank, [])
		var target := mini(count, KEEP)
		var added := 0
		while free.size() < target:
			made += 1
			var mi := MeshInstance3D.new()
			mi.name = _free_name(mi)
			mi.mesh = quad
			mi.visible = false
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mi.material_override = make.call()
			mi.set_meta("pic_key", key)
			if bank != key:
				mi.set_meta("pic_bank", bank)
			mi.set_meta("pic_gen", 0)
			mi.set_meta("pic_live", false)
			parent.add_child(mi)
			free.append(mi)
			added += 1
		free_by_key[bank] = free
		return added

	# A picture for `key`. `make` builds its material the first time (it is called only when the pool has none free).
	func take(parent: Node, key: String, make: Callable, node_name: String, variant := "") -> MeshInstance3D:
		var mi: MeshInstance3D = null
		var bank := key if variant.is_empty() else key + "|" + variant
		var free: Array = free_by_key.get(bank, [])
		while not free.is_empty() and mi == null:
			var c = free.pop_back()
			if is_instance_valid(c) and not c.is_queued_for_deletion():
				mi = c
		if mi != null:
			reused += 1
			if mi.get_parent() != parent and is_instance_valid(parent):
				var cur := mi.get_parent()
				if cur != null:
					cur.remove_child(mi)
				parent.add_child(mi)
			mi.name = node_name
			mi.visible = true
			var next_gen := (int(mi.get_meta("pic_gen")) if mi.has_meta("pic_gen") else 0) + 1
			mi.set_meta("pic_gen", next_gen)
			mi.set_meta("pic_live", true)
			_live_gens[mi.get_instance_id()] = next_gen
			live = _live_gens.size()
			return mi
		made += 1
		mi = MeshInstance3D.new()
		mi.name = node_name
		mi.mesh = quad
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.material_override = make.call()
		mi.set_meta("pic_key", key)
		if bank != key: mi.set_meta("pic_bank", bank)
		mi.set_meta("pic_gen", 1)
		mi.set_meta("pic_live", true)
		parent.add_child(mi)
		_live_gens[mi.get_instance_id()] = 1
		live = _live_gens.size()
		return mi

	# Back to the pool. `gen` is the use the caller's timer belongs to: a stale timer from an earlier use does nothing.
	func give(mi: MeshInstance3D, gen := -1, home_parent: Node = null) -> void:
		if not is_instance_valid(mi):
			prune_dead()
			return
		if mi.is_queued_for_deletion():
			drop_live(mi, gen)
			return
		if not mi.has_meta("pic_live") or not bool(mi.get_meta("pic_live")):
			return
		var cur_gen := int(mi.get_meta("pic_gen")) if mi.has_meta("pic_gen") else 0
		if gen >= 0 and cur_gen != gen:
			return
		_live_gens.erase(mi.get_instance_id())
		live = _live_gens.size()
		mi.set_meta("pic_live", false)
		var base_key: String = str(mi.get_meta("pic_key")) if mi.has_meta("pic_key") else ""
		var key: String = str(mi.get_meta("pic_bank")) if mi.has_meta("pic_bank") else base_key
		var free: Array = free_by_key[key] if free_by_key.has(key) else []
		if free.size() >= KEEP:
			mi.queue_free()
			return
		if home_parent != null and is_instance_valid(home_parent) and not home_parent.is_queued_for_deletion():
			var cur_parent := mi.get_parent()
			if cur_parent != home_parent:
				if cur_parent != null:
					cur_parent.remove_child(mi)
				home_parent.add_child(mi)
		mi.visible = false
		mi.name = _free_name(mi)
		if mi.mesh != quad:
			mi.mesh = quad
		for m in mi.get_meta_list():
			if not KEEP_METAS.has(m):
				mi.remove_meta(m)
		if mi.transform != Transform3D.IDENTITY:
			mi.transform = Transform3D.IDENTITY
		if not _is_self_reset(base_key):
			var mat := mi.material_override as ShaderMaterial
			if mat != null and mat.shader != null:
				for u in _names(mat.shader):
					mat.set_shader_parameter(u, null)
				# One bank serves all death sheets. Only some of them bind a relief map on take.
				if base_key == "death_vfx":
					mat.set_shader_parameter("normal_map", null)
		free.append(mi)
		if not free_by_key.has(key):
			free_by_key[key] = free

	func _free_name(mi: MeshInstance3D) -> String:
		return NAME + "_%d" % mi.get_instance_id() if own_names else NAME

	func _names(sh: Shader) -> PackedStringArray:
		if not uniforms.has(sh):
			var out := PackedStringArray()
			for u in sh.get_shader_uniform_list():
				if int(u.get("type", TYPE_NIL)) not in [TYPE_NIL, TYPE_OBJECT]:
					out.append(String(u["name"]))
			uniforms[sh] = out
		return uniforms[sh]

	func free_count() -> int:
		var n := 0
		for k in free_by_key:
			n += (free_by_key[k] as Array).size()
		return n
