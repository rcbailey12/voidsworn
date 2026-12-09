extends RefCounted
# Issue 2436, R492 (RULEBOOK 6.9a): every visible weapon layer piece is an authored Blender bake (a gas sim, a spray of
# curved threads, a mesh shell, a branching arc) packed into a flipbook under fx/atlases/weapons/<kind>/ by
# tools/blender/vfx/bake_weapons.py --recipe tools/blender/vfx/weapon_layers/<layer>.py and pack_weapons.py. The layers
# draw them only through this helper, which shades them exactly like today's weapon gas (fx_weapons._weapon_gas: the
# death flipbook shader, tinted by the colour the caller passes from faction_looks.json).
# A missing atlas is not silent: the piece is skipped, the kind is listed in fx.dstate["lw_missing"], and
# fx/test/weapon_layer_atlas_check.gd fails while any recipe kind has no packed atlas.

const FXW := preload("res://fx/fx_weapons.gd")
const FX_LAYERS := preload("res://fx/fx_layers.gd")
const SH := preload("res://fx/fx_shaders.gd")
const DIR := "res://fx/atlases/weapons/"
const WW := preload("res://fx/weapon_weight.gd")
const REF := 8.0


# R493 (RULEBOOK 6.9b): one weight sizes every layer piece. The force is the shared weapon force
# (weapon_weight.fire) the volley or standalone hit noted this frame (fx_weapons.note_force); a hit scales it by its
# severity (weapon_weight.hit and severity). One curve: the Gauss force (8) is 1.0, a light glance about 0.65, a torpedo
# kill about 2.1 (cap 2.4, so the heaviest guns still grow from solid to heavy to kill). REF and the 0.3 power are tuning
# values for the PC clips.
# force: a piece drawn later than its shot (a round's ignition) passes the force it carried; -1 reads this frame's.
static func size(fx, hd := {}, force := -1.0) -> float:
	var f: float = force if force >= 0.0 else FXW.noted_force(fx)
	if not hd.is_empty():
		# "fatal": battle.gd's stamped killing contact, the tier the sound plays (Codex on PR 2461)
		f = WW.hit(f, WW.severity(hd, FXW.armor_glance(hd), bool(hd.get("killed", false)) or bool(hd.get("fatal", false))))
	return clampf(pow(f / REF, 0.3), 0.5, 2.4)


# The round carries its shot's force and visual pulse through to the pictures drawn later in flight.
static func flight_size(fx, shot: Dictionary) -> float:
	return size(fx, {}, float(shot["force"])) * float(shot["layer_pulse"])


# Issue 3123 (PC frame-time run R3, Artoo on PR 3153): the first piece of each kind loaded its three atlas textures on
# the main thread mid-fight (10 to 47 ms a kind in the cloud, the 1080p hitches in l_wgas). warm_request starts a
# background load of every kind whose layer is on (lw_<layer>_...) when the battle warm-up starts; warm_collect takes
# them, under the load cover, into the cache fx_weapons._weapon_gas_material reads, so no piece loads in a fight.
static func warm_paths() -> Array:
	var out: Array = []
	for kind in DirAccess.get_directories_at(DIR):
		var parts: PackedStringArray = kind.split("_")
		if parts.size() < 3 or parts[0] != "lw" or not FX_LAYERS.on(parts[1]) or not has(kind):
			continue
		for ch in ["color", "flow", "thickness"]:
			var path: String = FXW.WATLAS_DIR + kind + "/" + kind + "_" + ch + ".png"
			if ResourceLoader.exists(path):
				out.append(path)
	return out


# Every threaded request is taken back exactly once (Godot counts each request and drops one in each get; Artoo on PR
# 3153): only paths not in this fx's cache and not already asked for are requested, and they wait in _pending until a
# get. warm_collect gets them all under the load cover; a warm-up left before its collect (release, warm_settle) gets
# the finished ones without waiting and leaves the rest for the next warm-up's collect or the quit drain (clear_static).
static var _pending: Array = []


static func warm_request(fx) -> int:
	var textures: Dictionary = fx.dstate.get("weapon_atlases", {})
	var asked := 0
	for path in warm_paths():
		if textures.get(path) is Texture2D or path in _pending:
			continue
		if ResourceLoader.load_threaded_request(path) == OK:
			_pending.append(path)
			asked += 1
	return asked


# Blocking: under the load cover. Returns how many atlases this call took into fx's cache.
static func warm_collect(fx) -> int:
	return _take(fx, true)


# Not blocking: the finished loads only (an fx leaving mid warm-up).
static func warm_settle(fx) -> int:
	return _take(fx, false)


static func _take(fx, wait: bool) -> int:
	var textures: Dictionary = fx.dstate.get("weapon_atlases", {}) if fx != null else {}
	var took := 0
	for path in _pending.duplicate():
		if not wait and ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			continue
		var tex = ResourceLoader.load_threaded_get(path)   # the one get for this request, also when it failed
		_pending.erase(path)
		if fx != null and tex is Texture2D and not (textures.get(path) is Texture2D):
			textures[path] = tex
			took += 1
	if fx != null:
		fx.dstate["weapon_atlases"] = textures
	return took


# Quit: every request still out is taken back (blocking), so no texture stays pinned in the loader.
static func clear_static() -> void:
	_take(null, true)
	_pending.clear()


static func has(kind: String) -> bool:
	return ResourceLoader.exists(DIR + kind + "/" + kind + "_color.png")


# One baked piece. axis: +Y of the bake (the shot axis or the surface normal). size in battle units before fx.unit.
static func draw(fx, kind: String, p: Vector3, axis: Vector3, T: float, size: float, life: float, col: Color,
		strength := 1.0, velocity := Vector3.ZERO, opacity := 1.0, directional := 1.0, px := 0.0, src = null, flash := -1.0) -> bool:
	if not has(kind):
		var miss: Dictionary = fx.dstate.get("lw_missing", {})
		if not miss.has(kind):
			push_warning("weapon layer atlas missing: " + kind)
		miss[kind] = int(miss.get(kind, 0)) + 1
		fx.dstate["lw_missing"] = miss
		return false
	FXW._weapon_gas(fx, p, axis, T, size, kind, life, col, strength, velocity, opacity, directional, px, src, flash)
	return true


# A baked piece that replaces a bright, short, flash-like picture (today's booked sprites): it goes through the same
# flash budget first (fx.flash_at with the piece's own centre and life, RULEBOOK 6.2). It books the drawn width over
# FXW.BURST_PX_K, as fx_weapons' booked flipbooks do, so the booked disc covers the lit bake and its bloom. When the booking
# is refused it draws as fx_weapons' refused flipbooks do: the lift or soft power, at least 0.4 s (1.2 s for a lift), with
# the shader's slow rise and fall (soft_flash); Reduce Flashing, on now or turned on before it starts, softens it the same
# way (calm_intensity). floor_kind is the sprite kind whose pixel floor the piece stands in for (SH.flash_sprite_floor);
# book_px, when set, is the pixel floor of the picture it replaces (px is the piece's own drawing floor).
static func draw_flash(fx, kind: String, p: Vector3, axis: Vector3, T: float, size: float, life: float, col: Color,
		strength: float, floor_kind: int, px := 0.0, src = null, gun := false, hero := false, book_px := -1.0) -> bool:
	# book the quad's own centre: draw() puts it size * 0.42 down the axis from p (fx_weapons._weapon_gas)
	var floor_px: float = SH.flash_sprite_floor(floor_kind, px if book_px < 0.0 else book_px)
	var booked: bool = fx.flash_at(p + axis * size * 0.42, T, size / FXW.BURST_PX_K, floor_px, life, gun, hero)
	if not booked:
		strength = FXW.FLASH_LIFT_POWER if fx.flash_lift else minf(strength, FXW.SOFT_FLASH_POWER)
		life = maxf(life, 1.2 if fx.flash_lift else 0.4)
	var soft: bool = not booked or fx.reduce_flashing
	draw(fx, kind, p, axis, T, size, life, col, strength, Vector3.ZERO, 1.0, 1.0, px, src, 1.0 if soft else 0.0)
	return booked


# A piece that stands in for a ladder row's picture (row_px, which already carries the gun and the target) is never
# drawn wider than that row: the largest size whose booked width (size / FXW.BURST_PX_K, bake and bloom) fits the row's
# pixel floor at p, from the camera the flash counter uses. Unchanged when there is no camera.
static func fit_row(fx, p: Vector3, size: float, floor_kind: int, row_px: float) -> float:
	var per: PackedFloat64Array = fx._flash_disc(p, 100.0, 0.0)
	var row: PackedFloat64Array = fx._flash_disc(p, 0.0, SH.flash_sprite_floor(floor_kind, row_px))
	if per.size() < 3 or row.size() < 3 or per[2] <= 0.0:
		return size
	return minf(size, (row[2] - 1.0) / (per[2] / 100.0) * FXW.BURST_PX_K)


# A baked piece that rides its ship (Codex on PR 2461): a wound glow that outlives a recoil or a turn stays on the plate,
# as today's heat ring does (fx_weapons._heat_spot, parented to the ship's damage root). Its own quad, not a pooled
# picture (a pooled node must stay under fx), shaded exactly as fx_weapons._weapon_gas shades a piece. Skipped when the
# ship is dead or gone by the time it starts, like today's guard; freed with the ship if the ship goes first.
# Issue 3123 (issue 1558 item 10, fx_audit_1558_check): with the impact layer on by default, every metal hit drew its
# wound on a new MeshInstance3D and material. Attached pieces now take a node from a small ring per hull and kind: a
# finished (hidden) one first, else a new one up to ATTACHED_RING, else the oldest, as today's heat ring reuses its spots.
const ATTACHED_RING := 16


static func _attached_node(fx, src, kind: String) -> MeshInstance3D:
	var rings: Dictionary = fx.dstate.get("lw_attached", {})
	var key := "%s|%s" % [str(src.id), kind]
	var ring: Array = (rings.get(key, []) as Array).filter(func(n): return is_instance_valid(n) and n.get_parent() == src._dmg_root)
	var mi: MeshInstance3D = null
	for n in ring:
		if not n.visible:
			mi = n
			break
	if mi == null and ring.size() >= ATTACHED_RING:
		mi = ring[0]
	if mi != null:
		ring.erase(mi)
	else:
		mi = MeshInstance3D.new()
		mi.name = "fx_weapon_" + kind   # siblings past the first get Godot's @ names: find them by the lw_kind meta
		mi.set_meta("lw_kind", kind)
		mi.mesh = fx.pictures().quad
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.material_override = FXW._weapon_gas_material(fx, kind)
		src._dmg_root.add_child(mi)
	ring.append(mi)
	rings[key] = ring
	fx.dstate["lw_attached"] = rings
	return mi


static func draw_attached(fx, kind: String, src, p: Vector3, axis: Vector3, T: float, size: float, life: float, col: Color,
		strength := 1.0, opacity := 1.0, directional := 1.0, px := 0.0) -> bool:
	if src == null or src.get("_dmg_root") == null:
		return draw(fx, kind, p, axis, T, size, life, col, strength, Vector3.ZERO, opacity, directional, px, src)
	if not has(kind):
		return draw(fx, kind, p, axis, T, size, life, col, strength, Vector3.ZERO, opacity, directional, px, src)
	var seed: float = fx.rng.randf()
	fx.record_spawn(src, p, true)
	# Artoo and Neon on PR 2461: take the hit point and axis into the ship's frame now, as today's heat ring does
	# (fx_weapons._heat_spot), so a ship that recoils or turns before the piece starts still gets it on the struck plate
	var root_xf: Transform3D = src._dmg_root.global_transform if src._dmg_root.is_inside_tree() else src.xf()
	var inv: Transform3D = root_xf.affine_inverse()
	var lp: Vector3 = inv * (p + axis * size * 0.42 * directional)
	var la: Vector3 = (inv.basis * axis).normalized()
	fx.later(T, func l_wgas_attached() -> void:
		if src.dead or src.gone or not is_instance_valid(src._dmg_root):
			return
		var now_axis: Vector3 = (src._dmg_root.global_transform.basis * la).normalized() if src._dmg_root.is_inside_tree() else axis
		var mi := _attached_node(fx, src, kind)
		mi.extra_cull_margin = size * 3.0
		mi.set_meta("lw_born", T)
		var m := mi.material_override as ShaderMaterial
		m.set_shader_parameter("born", T)
		m.set_shader_parameter("lifetime", life)
		m.set_shader_parameter("extent", size * fx.unit)
		m.set_shader_parameter("intensity", strength)
		m.set_shader_parameter("plasma", 1.0)
		m.set_shader_parameter("hot", 1.0)
		m.set_shader_parameter("directional", directional)
		m.set_shader_parameter("tear_normal", now_axis)
		m.set_shader_parameter("velocity", Vector3.ZERO)
		m.set_shader_parameter("min_pixels", px)
		m.set_shader_parameter("weapon_tint", Vector3(col.r, col.g, col.b))
		m.set_shader_parameter("opacity", opacity)
		m.set_shader_parameter("spin", seed * TAU)
		m.set_shader_parameter("soft_flash", 0.0)
		m.set_shader_parameter("calm_intensity", 0.0)
		m.set_shader_parameter("fade_soft_opacity", false)
		mi.position = lp
		mi.visible = true
		var ref := weakref(mi)
		fx.later(T + life + 0.1, func l_wgas_attached_end() -> void:
			var node = ref.get_ref()
			# a node the ring handed to a later piece keeps drawing that piece
			if is_instance_valid(node) and float(node.get_meta("lw_born", -1.0)) == T:
				node.visible = false
		)
	)
	return true
