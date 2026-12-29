extends RefCounted
# Bet D (issue 3080, Ryan Dec 6 2026): a light stand-in for the wound and death-cut math, so dense hulls stay fast.
#
# The stand-in is the hull's triangles grouped into small spatial patches (leaves of LEAF triangles, sorted along a
# Morton curve) and groups of leaves. Each patch keeps only its bounds (centre and radius), its longest edge and the
# spread of its normals. The math asks the stand-in first, per patch: which marks can reach it at all, which may move
# its vertices, which may cut it, which overlays cover it whole and which miss it. Only the patches the answer leaves
# open run the exact per-triangle tests on the visible mesh; the rest take the patch's answer. The visible mesh, its
# detail and its LODs are never simplified or replaced: the stand-in only says where the work is.
#
# Built once per mesh surface and pose, on the worker that first needs it, and kept for the session in memory (no disk
# cache, Neon). Small surfaces (under MIN_TRIS) keep the old cell grid.

const LEAF := 64            # triangles per patch
const GROUP := 32           # patches per group
const MIN_TRIS := 4096      # surfaces at least this dense use the stand-in (Phase 5E-C: lowered from 20000)
const CACHE_MAX := 128      # wound stand-ins kept for the session (one per hull surface), least recently used goes first
const CUT_MAX := 8          # death-cut stand-ins kept apart from them (a wounded hull's cut rarely repeats; Duet, PR 3093)
const LOD_CACHE_MAX := 256  # decoded surface LOD maps kept for the session (weak-ref keyed to source ArrayMesh)
const SOUP_MAX := 1500000   # lifted overlay vertices kept across every stand-in (about 36 MB), least recently used out

# patch flags
const F_NEAR := 1           # a mark's influence reaches it (its vertices may dent, buckle or peel)
const F_CUT := 2            # a cutting mark reaches it (triangles may be removed, lips and backs built)
const F_REFINE := 4         # its longest edge is longer than a mark asks for, inside that mark's reach
# overlay relation of one mark to one patch
const O_OUT := 0
const O_PART := 1
const O_IN := 2

static var enabled_override := -1   # probes and checks: 1 on, 0 off, -1 the default (on unless VS_DESTRUCT_PROXY=0)
static var _cache := {}
static var _surface_boxes := {}     # immutable mesh ID and surface -> local AABB, no mesh references
static var _surface_lods := {}      # [mesh ID, surface] -> [{float: PackedInt32Array}, WeakRef(mesh)]
static var _surface_lod_order: Array = []
static var _order: Array = []       # _cache keys, least recently used first
static var _cut_cache := {}
static var _cut_order: Array = []
# Issue 4952: what the cuts and the load warm built, keyed as _cache is, and what a wound's own entry is copied from.
static var _stock := {}             # not GPU: patch bounds and triangle ids
static var _stock_order: Array = []
static var _mutex := Mutex.new()     # guards the maps below, never held through a build
static var _building := {}          # key -> Mutex its builder holds until the stand-in is in _cache
static var _gen := 0                # a clear retires both builders and waiters of the previous session
static var _spread := PackedInt64Array()
static var builds := 0              # stand-ins built this session (checks read it)
static var _soup_verts := 0
static var soup_cap := SOUP_MAX     # checks lower it
static var _soup_clock := 0         # use stamp for kept overlay copies
static var serial := false          # checks: run the wound pass's slices one after another on the calling thread
# The wound pass's slices go to free lanes only when asked (VS_DESTRUCT_LANES=1, or lanes_override 1): on a 4-core cloud
# box the lanes made the pass slower (GDScript on helper threads), so the PC job measures them before they become the default.
static var lanes_override := -1
const SLICE := 16384                # candidate triangles per slice of the wound pass


static func enabled() -> bool:
	if enabled_override >= 0:
		return enabled_override == 1
	return OS.get_environment("VS_DESTRUCT_PROXY") != "0"


static func wants(tris: int) -> bool:
	return enabled() and tris >= MIN_TRIS


# Quit path (render/static_caches.gd): the cached stand-ins hold the hulls' meshes by weak reference only, but they
# and the kept overlay copies go before the RenderingServer does.
static func clear_static() -> void:
	_mutex.lock()
	_gen += 1
	var caches: Array[Dictionary] = [_cache, _cut_cache]
	for c: Dictionary in caches:
		for entry: Array in c.values():
			_drop(entry)
	_cache.clear()
	_surface_boxes.clear()
	_surface_lods.clear()
	_surface_lod_order.clear()
	_order.clear()
	_cut_cache.clear()
	_cut_order.clear()
	_stock.clear()
	_stock_order.clear()
	_building.clear()
	_soup_verts = 0
	_mutex.unlock()


# A fresh session (probes and checks): the same as the quit path.
static func clear_session() -> void:
	clear_static()


# The coarse mesh box remains the LOD bound and the fallback. Scan only multi-surface
# meshes on the worker, once per immutable source. Poses never enter the shared cache.
static func surface_box(sd: Dictionary) -> AABB:
	var fallback: AABB = sd["aabb"]
	var mesh: Variant = sd.get("mesh")
	if int(sd.get("n", 1)) <= 1 or not mesh is ArrayMesh:
		return fallback
	var arrays: Array = sd["arrays"]
	if not arrays[Mesh.ARRAY_VERTEX] is PackedVector3Array:
		return fallback
	var v: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	if v.is_empty():
		return fallback
	var key := [(mesh as ArrayMesh).get_instance_id(), int(sd["si"]), v.size()]
	var xf: Transform3D = sd["xf"]
	_mutex.lock()
	var generation := _gen
	var cached: Variant = _surface_boxes.get(key)
	_mutex.unlock()
	if cached is AABB:
		return _surface_bounds(xf, cached as AABB)
	var box := AABB(v[0], Vector3.ZERO)
	for p: Vector3 in v:
		if not p.is_finite():
			return fallback
		box = box.expand(p)
	_mutex.lock()
	if generation == _gen:
		_surface_boxes[key] = box
	_mutex.unlock()
	return _surface_bounds(xf, box)


# Decode and cache each imported surface's LOD index buffers once per source ArrayMesh and surface index.
# Must be called on the main thread (gather); returns an immutable {edge_length: PackedInt32Array} map.
static func surface_lods(am: ArrayMesh, si: int) -> Dictionary:
	if am == null or si < 0 or si >= am.get_surface_count():
		return {}
	var rid := am.get_rid()
	if not rid.is_valid():
		return {}
	var key: Array = [am.get_instance_id(), si, am.surface_get_array_len(si), am.surface_get_array_index_len(si)]
	_mutex.lock()
	var generation := _gen
	var got: Variant = _surface_lods.get(key)
	if got is Array:
		var got_arr: Array = got
		var wr: WeakRef = got_arr[1] as WeakRef
		if not is_same(wr, null) and not is_same(wr.get_ref(), null):
			if _surface_lod_order.is_empty() or _surface_lod_order[_surface_lod_order.size() - 1] != key:
				_surface_lod_order.erase(key)
				_surface_lod_order.append(key)
			var hit: Dictionary = got_arr[0] as Dictionary
			_mutex.unlock()
			return hit
	_mutex.unlock()
	var surf: Dictionary = RenderingServer.mesh_get_surface(rid, si)
	var lods := _decode_surface_lods(surf)
	_mutex.lock()
	if generation == _gen:
		_surface_lods[key] = [lods, weakref(am)]
		_surface_lod_order.erase(key)
		_surface_lod_order.append(key)
		while _surface_lod_order.size() > LOD_CACHE_MAX:
			var old_key: Variant = _surface_lod_order.pop_front()
			_surface_lods.erase(old_key)
	_mutex.unlock()
	return lods


static func _decode_surface_lods(surf: Dictionary) -> Dictionary:
	var out := {}
	if surf.is_empty():
		return out
	var raw_lods: Variant = surf.get("lods")
	if raw_lods is Dictionary:
		for k: Variant in (raw_lods as Dictionary):
			var edge := float(k)
			var v: Variant = (raw_lods as Dictionary)[k]
			if is_finite(edge) and edge > 0.0 and v is PackedInt32Array:
				var ia: PackedInt32Array = v
				if ia.size() >= 3 and ia.size() % 3 == 0:
					out[edge] = ia
		return out
	if not (raw_lods is Array):
		return out
	var lod_list: Array = raw_lods
	if lod_list.is_empty():
		return out
	var idata: Variant = surf.get("index_data")
	var icnt: int = int(surf.get("index_count", 0))
	var vcnt: int = int(surf.get("vertex_count", 0))
	var use_32 := vcnt > 65536
	if icnt > 0 and idata is PackedByteArray:
		var ibytes: int = (idata as PackedByteArray).size()
		if ibytes == icnt * 4:
			use_32 = true
		elif ibytes == icnt * 2:
			use_32 = false
	for item: Variant in lod_list:
		if not (item is Dictionary):
			continue
		var entry: Dictionary = item
		var edge := float(entry.get("edge_length", 0.0))
		if not is_finite(edge) or edge <= 0.0:
			continue
		var raw_idx: Variant = entry.get("index_data")
		var ia := PackedInt32Array()
		if raw_idx is PackedInt32Array:
			ia = raw_idx
		elif raw_idx is PackedByteArray:
			var bytes: PackedByteArray = raw_idx
			if use_32:
				if bytes.size() < 12 or (bytes.size() & 3) != 0:
					continue
				ia = bytes.to_int32_array()
			else:
				if bytes.size() < 6 or (bytes.size() & 1) != 0:
					continue
				var cnt: int = bytes.size() >> 1
				ia.resize(cnt)
				for i in cnt:
					ia[i] = bytes.decode_u16(i << 1)
		if ia.size() >= 3 and ia.size() % 3 == 0:
			out[edge] = ia
	return out


# Float32 centre plus half-diagonal bounds the magnitude of every vertex.
# Leave room for rounding the endpoints, distances and packed radii too.
static func _spatial_pad(c: Vector3, r: float) -> float:
	return maxf(1.0, c.length() + r) * 1e-5


static func _surface_bounds(xf: Transform3D, box: AABB) -> AABB:
	var world := xf * box
	# Include the operands even if translation cancels most of the transformed position.
	var scale := xf.basis.x.length() + xf.basis.y.length() + xf.basis.z.length()
	return world.grow(_spatial_pad(xf.origin, scale * (box.position.length() + box.size.length())))


# Add the time since t_us (microseconds) to prof[key] in milliseconds; returns now.
static func lap(prof: Dictionary, key: String, t_us: int) -> int:
	var now := Time.get_ticks_usec()
	prof[key] = float(prof.get(key, 0.0)) + float(now - t_us) / 1000.0
	return now


# How many slices the wound pass cuts n candidate triangles into, and slice k's [start, end).
static func chunks(n: int) -> int:
	return clampi(n / SLICE, 1, 64)


static func slice_of(n: int, count: int, k: int) -> Vector2i:
	return Vector2i(n * k / count, n * (k + 1) / count)


static func lanes_on() -> bool:
	if lanes_override >= 0:
		return lanes_override == 1
	return OS.get_environment("VS_DESTRUCT_LANES") == "1"


# Run work(0 .. count - 1), on the death cut's free lanes when called from a worker (fx_death's lane budget, so Jolt and
# the cuts keep theirs), else one after another here. Each call writes only its own slot, so the order of the lanes
# never changes the result. always: on free lanes whatever VS_DESTRUCT_LANES says (issue 4952: a stand-in's own build).
static func run_chunks(work: Callable, count: int, label: String, always := false) -> void:
	if count <= 1 or serial or not (always or lanes_on()) or WorkerThreadPool.get_caller_task_id() < 0:
		for k in count:
			work.call(k)
		return
	var death: Script = load("res://fx/fx_death.gd") as Script   # not preloaded: fx_death preloads this file
	if is_same(death, null):
		for k in count:
			work.call(k)
		return
	var lanes: int = int(death.call("_reserve_cut_lanes", count - 1, true))
	if lanes <= 0:
		for k in count:
			work.call(k)
		return
	death.call("_run_cut_batch", work, count, lanes, label)


# Statically typed view of one wound mark (issue 3250: zero dynamic Variant operators on worker threads).
class Mark extends RefCounted:
	var c := Vector3.ZERO
	var n := Vector3.UP
	var t1 := Vector3.RIGHT
	var t2 := Vector3.FORWARD
	var R := 0.0
	var inf2 := 0.0
	var cutr2 := 0.0
	var ov := 0.0
	var hl := 0.0
	var depth := 0.0
	var th := 0.0
	var tess := 0.0
	var treach := 0.0
	var dx := 0.0
	var dy := 0.0
	var kind := 0
	var v2 := -1
	var has_cut := false


static func _mark_of(e: Object) -> Mark:
	var m := Mark.new()
	m.c = e.get("c") as Vector3
	m.n = e.get("n") as Vector3
	m.t1 = e.get("t1") as Vector3
	m.t2 = e.get("t2") as Vector3
	m.R = float(e.get("R"))
	m.inf2 = float(e.get("inf2"))
	m.cutr2 = float(e.get("cutr2"))
	m.ov = float(e.get("ov"))
	m.hl = float(e.get("hl"))
	m.depth = float(e.get("depth"))
	m.th = float(e.get("th"))
	m.tess = float(e.get("tess"))
	m.treach = float(e.get("treach"))
	m.dx = float(e.get("dx"))
	m.dy = float(e.get("dy"))
	m.kind = int(e.get("kind"))
	m.v2 = int(e.get("v2"))
	m.has_cut = bool(e.call("has_cut"))
	return m


class Stand extends RefCounted:
	var tris := 0
	var order := PackedInt32Array()          # triangle ids, patch after patch
	var nleaf := 0
	var leaf_cen := PackedVector3Array()
	var leaf_rad := PackedFloat32Array()
	var leaf_e2 := PackedFloat32Array()      # longest edge, squared
	var leaf_axis := PackedVector3Array()    # mean of the triangles' normals (summed vertex normals)
	var leaf_cos := PackedFloat32Array()     # the least cosine between a triangle's normal and the axis
	var ngroup := 0
	var group_cen := PackedVector3Array()
	var group_rad := PackedFloat32Array()
	var build_ms := 0
	var soup := {}                           # [patch, lift, pose] -> [lifted positions, normals] (immutable after insert)
	var soup_at := {}                        # [patch, lift, pose] -> int LRU stamp (guarded by _mutex)
	var xf := Transform3D()                  # the pose it was built in (ship frame from the mesh's own frame)
	var rmax := 0.0                          # the farthest vertex from the mesh's own origin
	var span := 0.0                          # the surface's size (bounding box diagonal)
	var live := true                         # still in a cache: false once evicted, so late copies are not kept (lifted())

	# The same patches for another cache (the arrays are shared), with overlay copies and a life of its own.
	func twin() -> Stand:
		var st := Stand.new()
		for part: StringName in [&"tris", &"order", &"nleaf", &"leaf_cen", &"leaf_rad", &"leaf_e2", &"leaf_axis", &"leaf_cos",
				&"ngroup", &"group_cen", &"group_rad", &"build_ms", &"xf", &"rmax", &"span"]:
			st.set(part, get(part))
		return st


# The stand-in for one prepared surface (positions P in the ship's frame, indices idx, the surface's own normals). Keyed
# by the source mesh and surface, so every ship of a hull shares one (Duet, PR 3093: the pose differs between ships by
# float rounding). sd["stand_slack"] is how far this ship's positions can sit from the stand-in's: gather() widens every
# bound by it, so the answer stays exact. A pose further off than a rounding error gets a stand-in of its own.
# Null when the build failed: the caller takes the plain path. lanes: a missing stand-in is built on the cut's free lanes.
static func stand_for(sd: Dictionary, P: PackedVector3Array, idx: PackedInt32Array, lanes := true) -> Stand:
	var st := _kept(false, sd, P, idx, false, lanes)
	sd["stand_slack"] = slack_for(st, sd.get("xf", Transform3D()) as Transform3D) if not is_same(st, null) else 0.0
	return st


# Issue 4952: the stock's stand-in for a surface (its mesh, si, arrays and the pose xf its first wound reads it in). exact:
# at that very pose. Else any pose stand_for would share will do: a cut's pieces never follow the order of the patches.
static func stocked(sd: Dictionary, idx: PackedInt32Array, exact: bool, lanes := true) -> Stand:
	var xf: Transform3D = sd["xf"]
	var arr: Array = sd["arrays"]
	return _kept(true, sd, xf * (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array), idx, exact, lanes)


# A wound's overlay follows the order of its stand-in's patches, so a wound builds or shares just as it did before the stock
# (a shared one only ever comes from an earlier wound), and what it would build it takes from the stock at that very pose.
static func _kept(stock: bool, sd: Dictionary, P: PackedVector3Array, idx: PackedInt32Array, exact: bool, lanes: bool) -> Stand:
	var mesh: Variant = sd.get("mesh")
	var xf: Transform3D = sd.get("xf", Transform3D())
	var mesh_id: int = (mesh as Object).get_instance_id() if mesh is Object else 0
	var key: Array = ["stock" if stock else "wound", mesh_id, int(sd.get("si", 0)), P.size(), idx.size()]   # _building holds both
	var cache: Dictionary = _stock if stock else _cache
	var order: Array = _stock_order if stock else _order
	var make: Callable = Callable() if stock else _kept.bind(true, sd, P, idx, true, lanes)
	var arr: Array = sd["arrays"]
	var N := PackedVector3Array()
	var n_raw: Variant = arr[Mesh.ARRAY_NORMAL]
	if n_raw is PackedVector3Array:
		N = n_raw
	var nb := xf.basis.inverse().transposed()
	var st := _get_or_build(cache, order, CACHE_MAX, key, P, idx, N, nb, mesh, xf, Callable(), lanes, make)
	if not is_same(st, null) and (xf != st.xf if exact else slack_for(st, xf) > st.span * 1e-3):
		key = key.duplicate()   # the cache's order list may hold the first key itself: never change it in place
		key.append(xf)   # a real second pose of the same mesh (a moving part): its own stand-in, exact
		st = _get_or_build(cache, order, CACHE_MAX, key, P, idx, N, nb, mesh, xf, Callable(), lanes, make)
	return st


# How far a vertex placed by pose xf can sit from where the stand-in's own pose put it: the origin's move plus the farthest
# vertex times each basis column's change, and a float rounding margin. 0 for the very pose it was built in.
static func slack_for(st: Stand, xf: Transform3D) -> float:
	if xf == st.xf:
		return 0.0
	var db: float = (xf.basis.x - st.xf.basis.x).length() + (xf.basis.y - st.xf.basis.y).length() + (xf.basis.z - st.xf.basis.z).length()
	return (xf.origin - st.xf.origin).length() + st.rmax * db + st.span * 1e-5


# The stand-in for key in one cache, built from (P, idx, N, nb) when missing, and moved to the cache's recent end when used.
# Only builds of the same key wait for each other (two ships of one hull wounded together share the first build); a
# different hull's build never waits on this one (Artoo, PR 3093). holder: the object whose life the entry follows (the
# source mesh), or null to keep it for the session. Null when the build failed (no waiter hangs on it).
# Issue 4952: waiting on another builder cannot deadlock. A builder holds its own key's mutex and joins no pool task: its
# helpers lock nothing here, and with every pool thread waiting on it, it runs all the work. Only a wound's builder asks for
# another key, the stock's (make: that stand-in, to copy instead of building one), and the stock's builder asks for none.
static func _get_or_build(cache: Dictionary, order: Array, cap: int, key: Array, P: PackedVector3Array, idx: PackedInt32Array,
		N: PackedVector3Array, nb: Basis, holder: Variant, xf := Transform3D(), on_reserved := Callable(), lanes := false,
		make := Callable()) -> Stand:
	_mutex.lock()
	var generation := _gen
	while true:
		var got: Variant = cache.get(key)
		if got is Array:
			var got_arr: Array = got
			var wr: WeakRef = got_arr[1] as WeakRef
			if not is_same(wr, null) and not is_same(wr.get_ref(), null):
				if order.is_empty() or order[order.size() - 1] != key:
					order.erase(key)
					order.append(key)
				var hit: Stand = got_arr[0] as Stand
				_mutex.unlock()
				return hit
		var busy: Variant = _building.get(key)
		if is_same(busy, null):
			var mine := Mutex.new()
			mine.lock()
			_building[key] = mine
			_mutex.unlock()
			if on_reserved.is_valid():
				on_reserved.call()
			var st: Stand = make.call() if make.is_valid() else build(P, idx, N, nb, xf, lanes)
			if make.is_valid() and not is_same(st, null):
				st = st.twin()
			_mutex.lock()
			if generation != _gen or not is_same(_building.get(key), mine):
				_mutex.unlock()
				mine.unlock()
				return null
			_building.erase(key)
			if not is_same(st, null):
				if cache.has(key):
					var prev: Array = cache[key]
					_drop(prev)   # its mesh was freed: the old one's kept overlays leave the budget
				cache[key] = [st, weakref(holder) if holder is Object else weakref(st)]
				order.erase(key)
				order.append(key)
				builds += int(not make.is_valid())
				while order.size() > cap:
					var old_key: Variant = order.pop_front()
					var old: Variant = cache.get(old_key)
					cache.erase(old_key)
					if old is Array:
						_drop(old as Array)
			_mutex.unlock()
			mine.unlock()
			return st
		_mutex.unlock()
		# another thread is building this same stand-in: wait for it, then read it from the cache (or build it, if that failed)
		var busy_m: Mutex = busy as Mutex
		busy_m.lock()
		busy_m.unlock()
		_mutex.lock()
		if generation != _gen:
			_mutex.unlock()
			return null
	return null


# A cache entry leaves: its kept overlay copies leave the session's budget, and it keeps no new ones (under the lock).
static func _drop(entry: Array) -> void:
	var st: Stand = entry[0] as Stand
	if is_same(st, null):
		return
	st.live = false   # a worker still holding it gets its copies but keeps and charges none (Artoo, PR 3093)
	for soup: Array in st.soup.values():
		var sv: PackedVector3Array = soup[0]
		_soup_verts -= sv.size()
	st.soup.clear()
	st.soup_at.clear()


static func _morton_table() -> PackedInt64Array:
	_mutex.lock()   # built once, by whichever build comes first (Duet, PR 3093: two workers could both write it)
	if _spread.size() == 1024:
		var have := _spread
		_mutex.unlock()
		return have
	var t := PackedInt64Array()
	t.resize(1024)
	for v in 1024:
		var o := 0
		for b in 10:
			if v & (1 << b):
				o |= 1 << (b * 3)
		t[v] = o
	_spread = t
	_mutex.unlock()
	return t


# One slice of build()'s vertex pass: [least corner, greatest corner, farthest squared length in the mesh's own frame,
# turned normals (none without N)].
static func _vert_block(P: PackedVector3Array, N: PackedVector3Array, nb: Basis, xf: Transform3D, at: Vector2i) -> Array:
	var part := P.slice(at.x, at.y)
	var own: PackedVector3Array = part if xf == Transform3D.IDENTITY else xf.affine_inverse() * part
	var lo := part[0]
	var hi := part[0]
	var far := 0.0
	for i in part.size():
		var p := part[i]
		lo = lo.min(p)
		hi = hi.max(p)
		far = maxf(far, own[i].length_squared())
	var NR := PackedVector3Array()
	if not N.is_empty():
		NR.resize(part.size())
		for i in part.size():
			NR[i] = (nb * N[at.x + i]).normalized()
	return [lo, hi, far, NR]


# One slice of its triangles: each one's Morton code above its id.
static func _code_block(P: PackedVector3Array, idx: PackedInt32Array, spread: PackedInt64Array, lo: Vector3, sc: Vector3,
		at: Vector2i) -> PackedInt64Array:
	var lox := lo.x
	var loy := lo.y
	var loz := lo.z
	var scx := sc.x
	var scy := sc.y
	var scz := sc.z
	var codes := PackedInt64Array()
	codes.resize(at.y - at.x)
	for t in range(at.x, at.y):
		var t3 := t * 3
		var a := P[idx[t3]]
		var b := P[idx[t3 + 1]]
		var c := P[idx[t3 + 2]]
		var qx := clampi(int(((a.x + b.x + c.x) * (1.0 / 3.0) - lox) * scx), 0, 1023)
		var qy := clampi(int(((a.y + b.y + c.y) * (1.0 / 3.0) - loy) * scy), 0, 1023)
		var qz := clampi(int(((a.z + b.z + c.z) * (1.0 / 3.0) - loz) * scz), 0, 1023)
		var mcode: int = spread[qx] | (spread[qy] << 1) | (spread[qz] << 2)
		codes[t - at.x] = (mcode << 32) | t
	return codes


# One slice of its patches, in a stand-in that holds only their bounds. NR: every vertex's turned normal, or none.
static func _leaf_block(P: PackedVector3Array, idx: PackedInt32Array, order: PackedInt32Array, NR: PackedVector3Array,
		at: Vector2i) -> Stand:
	var st := Stand.new()
	var nt := order.size()
	var has_n := not NR.is_empty()
	st.leaf_cen.resize(at.y - at.x)
	st.leaf_rad.resize(at.y - at.x)
	st.leaf_e2.resize(at.y - at.x)
	st.leaf_axis.resize(at.y - at.x)
	st.leaf_cos.resize(at.y - at.x)
	var tn := PackedVector3Array()
	tn.resize(LEAF)
	for l in at.y - at.x:
		var s := (at.x + l) * LEAF
		var e := mini(s + LEAF, nt)
		var a0 := P[idx[order[s] * 3]]
		var blo := a0
		var bhi := a0
		var e2 := 0.0
		var axis := Vector3.ZERO
		for k in range(s, e):
			var t: int = order[k]
			var i0 := idx[t * 3]
			var i1 := idx[t * 3 + 1]
			var i2 := idx[t * 3 + 2]
			var a := P[i0]
			var b := P[i1]
			var c := P[i2]
			blo = blo.min(a).min(b).min(c)
			bhi = bhi.max(a).max(b).max(c)
			e2 = maxf(e2, maxf(a.distance_squared_to(b), maxf(b.distance_squared_to(c), c.distance_squared_to(a))))
			var n := (NR[i0] + NR[i1] + NR[i2]) if has_n else Vector3.ZERO
			n = n.normalized() if n.length_squared() > 1e-20 else Vector3.ZERO
			tn[k - s] = n
			axis += n
		var cen := (blo + bhi) * 0.5
		st.leaf_cen[l] = cen
		st.leaf_rad[l] = (bhi - blo).length() * 0.5
		st.leaf_e2[l] = e2
		var ax := axis.normalized() if axis.length_squared() > 1e-20 else Vector3.ZERO
		var cmin := 1.0 if ax != Vector3.ZERO else -2.0
		for k in e - s:
			if tn[k] == Vector3.ZERO:
				cmin = -2.0   # a triangle with no usable normal: never take the whole-patch overlay answer
				break
			cmin = minf(cmin, tn[k].dot(ax))
		st.leaf_axis[l] = ax
		st.leaf_cos[l] = cmin
	return st


# Issue 4952: the vertices, triangles and patches go in slices, on the cut's free lanes when asked (lanes), and are joined
# in slice order, so the stand-in is the one a single pass makes, to the bit. The sort and the groups stay in one piece.
static func build(P: PackedVector3Array, idx: PackedInt32Array, N: PackedVector3Array, nb: Basis, xf := Transform3D(), lanes := false) -> Stand:
	var t_ms := Time.get_ticks_msec()
	var st := Stand.new()
	var nt := idx.size() / 3
	st.tris = nt
	st.xf = xf
	if nt == 0:
		return st
	var spread := _morton_table()
	var nv := P.size()
	var normals := N if N.size() == nv else PackedVector3Array()
	var nb_v := chunks(nv) if lanes else 1
	var verts: Array[Array] = []
	verts.resize(nb_v)
	run_chunks(func(k: int) -> void: verts[k] = _vert_block(P, normals, nb, xf, slice_of(nv, nb_v, k)), nb_v, "stand vertices", true)
	var lo := P[0]
	var hi := P[0]
	var rmax2 := 0.0
	var NR := PackedVector3Array()
	for row: Array in verts:
		var row_lo: Vector3 = row[0]
		var row_hi: Vector3 = row[1]
		var row_far: float = row[2]
		var row_n: PackedVector3Array = row[3]
		lo = lo.min(row_lo)
		hi = hi.max(row_hi)
		rmax2 = maxf(rmax2, row_far)
		NR.append_array(row_n)
	var span := (hi - lo).max(Vector3.ONE * 1e-6)
	st.span = span.length()
	st.rmax = sqrt(rmax2)
	var sc := Vector3(1023.0, 1023.0, 1023.0) / span
	var nb_t := chunks(nt) if lanes else 1
	var code_rows: Array[PackedInt64Array] = []
	code_rows.resize(nb_t)
	run_chunks(func(k: int) -> void: code_rows[k] = _code_block(P, idx, spread, lo, sc, slice_of(nt, nb_t, k)), nb_t, "stand codes", true)
	var codes := PackedInt64Array()
	for row: PackedInt64Array in code_rows:
		codes.append_array(row)
	codes.sort()
	var order := PackedInt32Array()
	order.resize(nt)
	for i in nt:
		order[i] = int(codes[i] & 0xFFFFFFFF)
	st.order = order
	var nleaf := (nt + LEAF - 1) / LEAF
	st.nleaf = nleaf
	var leaves: Array[Stand] = []
	leaves.resize(nb_t)
	run_chunks(func(k: int) -> void: leaves[k] = _leaf_block(P, idx, order, NR, slice_of(nleaf, nb_t, k)), nb_t, "stand leaves", true)
	for row: Stand in leaves:
		st.leaf_cen.append_array(row.leaf_cen)
		st.leaf_rad.append_array(row.leaf_rad)
		st.leaf_e2.append_array(row.leaf_e2)
		st.leaf_axis.append_array(row.leaf_axis)
		st.leaf_cos.append_array(row.leaf_cos)
	var ngroup := (nleaf + GROUP - 1) / GROUP
	st.ngroup = ngroup
	st.group_cen.resize(ngroup)
	st.group_rad.resize(ngroup)
	for g in ngroup:
		var s := g * GROUP
		var e := mini(s + GROUP, nleaf)
		var blo := st.leaf_cen[s]
		var bhi := blo
		for l in range(s, e):
			var r := Vector3.ONE * st.leaf_rad[l]
			blo = blo.min(st.leaf_cen[l] - r)
			bhi = bhi.max(st.leaf_cen[l] + r)
		var cen := (blo + bhi) * 0.5
		var rad := 0.0
		for l in range(s, e):
			rad = maxf(rad, cen.distance_to(st.leaf_cen[l]) + st.leaf_rad[l])
		st.group_cen[g] = cen
		st.group_rad[g] = rad
	st.build_ms = Time.get_ticks_msec() - t_ms
	return st


# How far each mark can reach any point it changes, by kind of change (the same bounds the exact tests use):
# [any, influence (vertices move), cut, overlay, refine, mark rounding allowance]
static func _reach(E: Mark) -> PackedFloat32Array:
	var r_inf := sqrt(E.inf2) if E.kind != 5 else 0.0
	var r_cut := sqrt(maxf(E.cutr2, 0.0)) if E.has_cut else 0.0
	var r_ovl := 0.0
	if E.ov > 0.0:
		# the overlay disc (and a slot's length) across, the overlay slab along the normal
		r_ovl = Vector2(E.ov + E.hl, E.ov * 0.6 + absf(E.depth)).length()
	var r_ref: float = (E.treach + E.hl) if E.tess > 0.0 else 0.0
	# peel_at reaches as far as the cut radius, buckle_at as far as the influence
	r_inf = maxf(r_inf, r_cut)
	# The mark can be much larger than the patch. Budget its rounding once
	# per mark, outside both spatial loops, before packing the reach values.
	var reach := maxf(maxf(r_inf, r_cut), maxf(r_ovl, r_ref))
	var pad := _spatial_pad(E.c, reach)
	return PackedFloat32Array([reach + pad, r_inf + pad, r_cut + pad, r_ovl + pad, r_ref + pad, pad])


# Is every point within rad of cen inside E's overlay (the exact _in_overlay test), and does every triangle of the
# patch face the hit when E gates by normal? Then each of its triangles is under E's overlay without testing it.
static func _overlay_whole(E: Mark, cen: Vector3, rad: float, axis: Vector3, cmin: float) -> bool:
	if E.ov <= rad:
		return false
	if E.v2 >= 0:
		# the gate is tn.dot(E.n) >= 0.35 for each triangle; the patch's normals lie within acos(cmin) of its axis
		if cmin < -1.5:
			return false
		var a_axis := acos(clampf(axis.dot(E.n), -1.0, 1.0))
		var a_cone := acos(clampf(cmin, -1.0, 1.0))
		if cos(minf(a_axis + a_cone, PI)) < 0.36:
			return false
	var d: Vector3 = cen - E.c
	var h: float = d.dot(E.n)
	var slab: float = E.ov * 0.6 + E.depth
	if E.v2 >= 0:
		slab = minf(slab, maxf(maxf(E.R * 0.35, E.depth + E.th * 3.0), E.ov * 0.22))
	if absf(h) + rad >= slab:
		return false
	var lx: float = d.dot(E.t1)
	var ly: float = d.dot(E.t2)
	if E.kind == 2:
		var al := clampf(lx * E.dx + ly * E.dy, -E.hl, E.hl)
		lx -= E.dx * al
		ly -= E.dy * al
	return sqrt(lx * lx + ly * ly) + rad < E.ov


# The stand-in's answer for one rebuild: the candidate triangles (patch by patch), for each the index of its patch's
# mark list (tl) and its flags (tf), and per list the marks (lists), their indices in ents (maps) and the overlay
# relation of each (lin). List 0 is every mark, for triangles the refinement adds.
# slack: how far this ship's positions can sit from the stand-in's (stand_for); every bound widens by it, and the
# whole-patch overlay answer for marks that gate by normal is not taken (the normals may have turned a hair).
static func gather(st: Stand, ents: Array, tess_min: float, slack := 0.0, pmarks: Array[Mark] = []) -> Dictionary:
	var ne := ents.size()
	var marks: Array[Mark] = pmarks
	if marks.size() != ne:
		marks = []
		marks.resize(ne)
		for ei in ne:
			marks[ei] = _mark_of(ents[ei] as Object)
	# the shortest edge any mark asks for (as in fx_breach._refine): a patch with no longer edge never splits
	var lmin := 1e9
	for M: Mark in marks:
		if M.tess > 0.0:
			lmin = minf(lmin, maxf(M.tess, tess_min))
	var lmin2 := lmin * lmin
	var reach: Array[PackedFloat32Array] = []
	var cs := PackedVector3Array()
	for M: Mark in marks:
		reach.append(_reach(M))
		cs.append(M.c)
	var lists: Array = [ents]
	var maps: Array = [PackedInt32Array(range(ne))]
	var all_part := PackedByteArray()
	all_part.resize(ne)
	all_part.fill(O_PART)
	var lin: Array = [all_part]
	var lflags := PackedByteArray([F_NEAR | F_CUT | F_REFINE])
	var cand := PackedInt32Array()
	var tl := PackedInt32Array()
	tl.resize(st.tris)
	var tf := PackedByteArray()
	tf.resize(st.tris)
	var gents := PackedInt32Array()
	var still := PackedInt32Array()   # pairs: patch, list
	var leaves_on := 0
	for g in st.ngroup:
		gents.clear()
		var gc := st.group_cen[g]
		var gr := st.group_rad[g] + slack
		gr += _spatial_pad(gc, gr)
		for ei in ne:
			var rr0: PackedFloat32Array = reach[ei]
			var r: float = rr0[0] + gr
			if gc.distance_squared_to(cs[ei]) <= r * r:
				gents.append(ei)
		if gents.is_empty():
			continue
		var l1 := mini((g + 1) * GROUP, st.nleaf)
		for l in range(g * GROUP, l1):
			var lc := st.leaf_cen[l]
			var lr := st.leaf_rad[l] + slack
			var allowance := _spatial_pad(lc, lr)
			lr += allowance
			var le := sqrt(st.leaf_e2[l]) + 2.0 * (slack + allowance)
			var lcos: float = st.leaf_cos[l] if slack == 0.0 else -2.0
			var sub: Array = []
			var sub_m: Array[Mark] = []
			var map := PackedInt32Array()
			var rel := PackedByteArray()
			var fl := 0
			for ei: int in gents:
				var rr: PackedFloat32Array = reach[ei]
				var r0: float = rr[0] + lr
				var d2 := lc.distance_squared_to(cs[ei])
				if d2 > r0 * r0:
					continue
				var d := sqrt(d2)
				var M: Mark = marks[ei]
				sub.append(ents[ei])
				sub_m.append(M)
				map.append(ei)
				if d <= rr[1] + lr:
					fl |= F_NEAR
				if M.has_cut and d <= rr[2] + lr:
					fl |= F_CUT
				if M.tess > 0.0 and d <= rr[4] + lr and le * le > lmin2:
					fl |= F_REFINE
				var o := O_OUT
				if M.ov > 0.0 and d <= rr[3] + lr:
					o = O_PART
					# the whole-patch answer only where nothing moves the skin (the gate reads the moved normals there)
					# Expand the leaf by the mark allowance too. Leave room for float32
					# rounding in the exact squared distance and the slab and disc projections.
					var whole_rad := lr + rr[5]
					if d + whole_rad <= M.ov + M.hl and _overlay_whole(M, lc, whole_rad, st.leaf_axis[l], lcos):
						o = O_IN
				rel.append(o)
			if sub.is_empty():
				continue
			if (fl & F_NEAR) != 0:
				# where the skin moves, a mark that gates its overlay by normal reads the moved normals: test each triangle
				for k in rel.size():
					if rel[k] == O_IN and sub_m[k].v2 >= 0:
						rel[k] = O_PART
			leaves_on += 1
			var li := lists.size()
			lists.append(sub)
			maps.append(map)
			lin.append(rel)
			lflags.append(fl)
			var s := l * LEAF
			var e := mini(s + LEAF, st.tris)
			var tris := st.order.slice(s, e)
			if fl == 0:
				# a still patch: only overlays reach it, so the wound pass copies it patch by patch (still_leaves)
				still.append(l)
				still.append(li)
				continue
			cand.append_array(tris)
			for t: int in tris:
				tl[t] = li
				tf[t] = fl
	return {"cand": cand, "tl": tl, "tf": tf, "lists": lists, "maps": maps, "lin": lin,
		"leaves": leaves_on, "still": still}


# A still patch's overlay copy for one lift: every triangle lifted ovl along its vertex normals (ship frame) and wound
# the way fx_breach._otri winds it. Kept on the stand-in for the session (the same patches sit under every rebuild's
# halos), so a whole-patch overlay is two array appends.
static func lifted(st: Stand, l: int, P: PackedVector3Array, idx: PackedInt32Array, N: PackedVector3Array, nb: Basis,
		ovl: float, pose := Transform3D()) -> Array:
	var key := [l, int(round(ovl * 1e7)), pose]   # per exact pose: ships sharing a stand-in keep their own copies
	_mutex.lock()
	var got: Variant = st.soup.get(key)
	if got is Array:
		_soup_clock += 1
		st.soup_at[key] = _soup_clock
		var hit: Array = got
		_mutex.unlock()
		return hit
	_mutex.unlock()
	var s := l * LEAF
	var e := mini(s + LEAF, st.tris)
	var pos := PackedVector3Array()
	var nrm := PackedVector3Array()
	pos.resize((e - s) * 3)
	nrm.resize((e - s) * 3)
	var has_n := N.size() == P.size()
	var w := 0
	for k in range(s, e):
		var t: int = st.order[k]
		var i0 := idx[t * 3]
		var i1 := idx[t * 3 + 1]
		var i2 := idx[t * 3 + 2]
		var n0 := (nb * N[i0]).normalized() if has_n else Vector3.UP
		var n1 := (nb * N[i1]).normalized() if has_n else Vector3.UP
		var n2 := (nb * N[i2]).normalized() if has_n else Vector3.UP
		var a := P[i0] + n0 * ovl
		var b := P[i1] + n1 * ovl
		var c := P[i2] + n2 * ovl
		if (b - a).cross(c - a).dot(n0 + n1 + n2) > 0.0:
			var tv := b
			b = c
			c = tv
			var tn := n1
			n1 = n2
			n2 = tn
		pos[w] = a
		pos[w + 1] = b
		pos[w + 2] = c
		nrm[w] = n0
		nrm[w + 1] = n1
		nrm[w + 2] = n2
		w += 3
	var out: Array = [pos, nrm]
	_mutex.lock()
	# past the session's budget a patch's copy is made each time instead of kept (the same result, a little slower)
	# a copy is kept per ship pose, so over a long session the least recently used ones make room (reviewer, PR 3093)
	# an evicted stand-in (st.live == false) never stores copies or charges _soup_verts (Artoo, PR 3093)
	if st.live and not st.soup.has(key) and pos.size() <= soup_cap:
		if _soup_verts + pos.size() > soup_cap:
			_soup_evict(maxi(0, soup_cap * 3 / 4 - pos.size()))
		_soup_clock += 1
		st.soup[key] = out
		st.soup_at[key] = _soup_clock
		_soup_verts += pos.size()
	_mutex.unlock()
	return out


# Drop the least recently used kept overlay copies, across every cached stand-in, until at most target vertices stay
# (under the lock). Runs in a batch down to three quarters of the cap, so it is rare.
static func _soup_evict(target: int) -> void:
	var all: Array = []
	for entry: Array in _cache.values():
		var st: Stand = entry[0] as Stand
		if is_same(st, null):
			continue
		for k in st.soup:
			all.append([int(st.soup_at.get(k, 0)), st, k])
	all.sort_custom(func(a: Array, b: Array) -> bool: return int(a[0]) < int(b[0]))
	for e: Array in all:
		if _soup_verts <= target:
			break
		var st: Stand = e[1] as Stand
		var ek: Variant = e[2]
		if not st.soup.has(ek):
			continue
		var item: Array = st.soup[ek]
		var sv: PackedVector3Array = item[0]
		_soup_verts -= sv.size()
		st.soup.erase(ek)
		st.soup_at.erase(ek)


# ---------------------------------------------------------------- the death cut

# The stand-in for a cut's own arrays (positions already in the ship's frame), keyed by their content: an unwounded hull
# shares one stand-in across every cut of the session (PR 3049 keeps the cuts themselves). A wounded hull's cut builds its
# own (still cheaper than the per-triangle plan on a dense hull), kept in a small cache of its own so it never pushes the
# wound stand-ins out (Duet, PR 3093). No normals: the cut needs none.
static func stand_for_arrays(vl: PackedVector3Array, idx: PackedInt32Array, lanes := false) -> Stand:
	var key := ["cut", hash(vl), hash(idx), vl.size(), idx.size()]
	return _get_or_build(_cut_cache, _cut_order, CUT_MAX, key, vl, idx, PackedVector3Array(), Basis(), null,
		Transform3D(), Callable(), lanes)


# Each triangle's piece where the plan cannot change across its whole patch (the piece at the patch's centre), else -1:
# those triangles still ask piece_at themselves. piece_at is fx_death._piece_at. Optional margin inflates leaf radii
# when a caller welds vertices before testing (fx_death._whole_quads). pts: the plan laid out flat (issue 4326, the plan
# math's Points; not named as a type, so this script needs no link to that leaf), or null. shared (issue 4952): a pristine
# surface as stocked() takes it, plus the cut's own pose (at), so the cut and the first wound use one stand-in; or empty.
static func plan_pieces(vl: PackedVector3Array, idx: PackedInt32Array, plan: Dictionary, piece_at: Callable, margin: float = 0.0,
		pts: RefCounted = null, shared := {}, lanes := false) -> PackedInt32Array:
	var out := PackedInt32Array()
	if plan.is_empty() or not wants(idx.size() / 3):
		return out
	var st := stand_for_arrays(vl, idx, lanes) if shared.is_empty() else stocked(shared, idx, false, lanes)
	if is_same(st, null):
		return out
	out.resize(st.tris)
	out.fill(-1)
	var pad := maxf(margin, 0.0) + slack_for(st, shared.get("at", st.xf) as Transform3D)
	var fast := not is_same(pts, null)
	for l in st.nleaf:
		var c := st.leaf_cen[l]
		var r := st.leaf_rad[l] + pad
		if not plan_decided(plan, c, r):
			continue
		var p := int(pts.piece_at(c) if fast else piece_at.call(plan, c))
		for k in range(l * LEAF, mini((l + 1) * LEAF, st.tris)):
			out[st.order[k]] = p
	return out


static func _wave_amp(waves: Variant) -> float:
	var a := 0.0
	if waves is Array:
		var wlist: Array = waves
		for w: Variant in wlist:
			var wa: Array = w as Array
			a += absf(float(wa[2]))
	return a


# Can no break, chip band, bite or machine box of the plan change the piece anywhere within r of c? Bounds only (the
# waves add at most the sum of their amplitudes), so a patch near any of them says no and its triangles are asked one
# by one, exactly as before.
static func plan_decided(plan: Dictionary, c: Vector3, r: float) -> bool:
	# Widen before any rejection, including path, bite and machine tests.
	r += _spatial_pad(c, r)
	var mach: Dictionary = plan.get("mach", {})
	if not mach.is_empty():
		var mach_all: AABB = mach["all"]
		# The exact lookup gates all individual boxes on this union. Cover both
		# rounded endpoints even when position and size nearly cancel.
		var extent := Vector3.ONE * (r + _spatial_pad(mach_all.position, mach_all.size.length()))
		if mach_all.intersects(AABB(c - extent, extent * 2.0)):
			return false
	var bite: Dictionary = plan.get("bite", {})
	if not bite.is_empty():
		var rb := maxf(float(bite["rx"]), float(bite["ry"])) * 1.17
		var bite_c: Vector3 = bite["c"]
		var d: Vector3 = c - bite_c
		var distance := d.length()
		var bite_r := r + distance * 1e-5
		if bite.has("drill"):
			# a shaft from the hit side: open along the outward axis, closed drill deep inward
			var bite_out: Vector3 = bite["out"]
			var o: Vector3 = bite_out.normalized()
			var t := d.dot(o)
			var side := (d - o * t).length()
			if side - bite_r <= rb * 1.2 and t + bite_r >= -float(bite["drill"]) * 1.05:
				return false
		elif distance - bite_r <= rb:
			return false
	var chips: Dictionary = plan.get("chips", {})
	var band := float(chips["band"]) if not chips.is_empty() else 0.0
	var breaks: Array = plan.get("breaks", [])
	for b: Dictionary in breaks:
		var lo: float
		var hi: float
		if b.has("path"):
			var near := float(b["near"])
			var xmin := float(b["xmin"])
			var xmax := float(b["xmax"])
			if c.x + r < xmin - near:
				lo = c.x - r - xmin
				hi = c.x + r - xmin
			elif c.x - r > xmax + near:
				lo = c.x - r - xmax
				hi = c.x + r - xmax
			else:
				return false
		else:
			var b_at: Vector3 = b["at"]
			var d: Vector3 = c - b_at
			var n: Vector3 = b["n"]
			var sd: Vector3 = b["side"]
			var k := float(b["k"])
			var zk := float(b["zk"])
			var cn := d.dot(n)
			var m := absf(d.dot(sd) - zk)
			# Float32 leaf bounds and dot products can round a touching vertex onto
			# the strict positive side. Expand both projections before bounding the kink.
			var padded_r := r + d.length() * 1e-5
			var rn := padded_r * n.length()
			var rs := padded_r * sd.length()
			var w := _wave_amp(b.get("waves", []))
			# the kink term -k |m| over the patch, for either sign of k (the plan bends breaks both ways)
			var mlo := maxf(0.0, m - rs)
			var mhi := m + rs
			var t_lo := -k * mhi if k >= 0.0 else -k * mlo
			var t_hi := -k * mlo if k >= 0.0 else -k * mhi
			lo = cn - rn + t_lo - w
			hi = cn + rn + t_hi + w
		if not (lo > band or hi < -band) or (lo <= 0.0 and hi > 0.0):
			return false
	return true
