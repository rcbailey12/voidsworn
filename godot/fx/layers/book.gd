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
const ATLAS_STOCK := preload("res://fx/fx_atlas_stock.gd")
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


# Retired Stage 2 aliases and unused fragment-spray kinds (never drawn at runtime).
const RETIRED_KINDS := {
	"lw_impact_debris": true,          # impact.gd KEEP_HULL_FRAGMENTS := true
	"lw_impact_shards": true,          # impact.gd KEEP_HULL_FRAGMENTS := true
	"lw_muzzle_tongue_macro": true,    # replaced by fx_combat_vfx.heavy_muzzle (issue 3563)
	"lw_muzzle_puff_torp": true,       # replaced by fx_combat_vfx.trail_exhaust (issue 3563)
	"lw_muzzle_backblast_torp": true,  # replaced by fx_combat_vfx.trail_exhaust (issue 3563)
	"lw_muzzle_kick_torp": true,       # replaced by fx_combat_vfx.trail_exhaust (issue 3563)
	"lw_muzzle_kick_rockets": true,    # replaced by fx_combat_vfx.trail_exhaust (issue 3563)
	"lw_shield_break_hex": true,       # replaced by fx_combat_vfx.shield_break (issue 3563)
	"lw_trail_exhaust_torp": true,     # replaced by fx_combat_vfx.trail_exhaust (issue 3563)
	"lw_trail_exhaust_rockets": true,  # replaced by fx_combat_vfx.trail_exhaust (issue 3563)
}

# Every active baked weapon layer kind under res://fx/atlases/weapons/lw_*.
# Any unknown future lw_* kind on disk not in RETIRED_KINDS or KNOWN_ACTIVE_KINDS is preloaded as a fail-safe.
const KNOWN_ACTIVE_KINDS := {
	"lw_body_core_star": true,
	"lw_body_glints_star": true,
	"lw_impact_embers": true,
	"lw_impact_fracture_star": true,
	"lw_impact_gauss_jet": true,
	"lw_impact_glints": true,
	"lw_impact_threads_gauss": true,
	"lw_impact_threads_lance": true,
	"lw_impact_threads_macro": true,
	"lw_impact_threads_rockets": true,
	"lw_impact_threads_torp": true,
	"lw_impact_wound": true,
	"lw_muzzle_coil_gauss": true,
	"lw_muzzle_core_lance": true,
	"lw_muzzle_embers_macro": true,
	"lw_muzzle_flash_gauss": true,
	"lw_muzzle_gather_lance": true,
	"lw_muzzle_heat": true,
	"lw_muzzle_pop": true,
	"lw_muzzle_release_star": true,
	"lw_muzzle_ring": true,
	"lw_shield_arc_gauss": true,
	"lw_shield_arc_shell": true,
	"lw_shield_arc_star": true,
	"lw_shield_arc_torp": true,
	"lw_shield_break_ring": true,
	"lw_trail_wake_star": true,
}

# Canonical weapon looks each faction's fleet (and reinforcements) can fire (rules/data/tables.json + fx_weapons.look_of).
const FACTION_LOOKS := {
	"sunward": ["macro", "las", "flak", "lance", "torp"],
	"hullbreakers": ["auto", "junk", "scatter", "flak", "rockets"],
	"meridian": ["plasma_cannon", "plasma", "pflak", "ion", "torp"],
	"chorus": ["spine", "tendril", "spores", "sporeb", "torp"],
	"glasswrights": ["prism", "needle", "mflak", "pulsar", "star"],
	"eclipse": ["gauss", "nlance", "doom", "gflak", "gsentry", "torp"],
}
const SHIELDED_FACTIONS := ["sunward", "hullbreakers", "meridian", "glasswrights"]


static func _add_faction(factions: Dictionary, looks: Dictionary, raw: String) -> bool:
	var fac := raw if FACTION_LOOKS.has(raw) else "sunward"
	factions[fac] = true
	for lk in FACTION_LOOKS[fac]:
		looks[lk] = true
	return fac in SHIELDED_FACTIONS


static func _add_loadout(factions: Dictionary, looks: Dictionary, loadout: Variant) -> void:
	if not (loadout is Array):
		return
	for w in loadout:
		if not (w is Array) or (w as Array).size() < 3:
			continue
		var wf := str(w[0])
		if not wf.is_empty():
			factions[wf if FACTION_LOOKS.has(wf) else "sunward"] = true
		var lk: String = FXW.look_of(str(w[1]), str(w[2]), wf)
		if not lk.is_empty():
			looks[lk] = true


static func _wanted_kinds(factions: Dictionary, looks: Dictionary, has_shield: bool) -> Dictionary:
	var want := {
		"lw_muzzle_pop": true,
		"lw_muzzle_heat": true,
		"lw_muzzle_ring": true,
		"lw_impact_embers": true,
	}
	var has_voidsworn := factions.has("sunward")
	var has_corsair := factions.has("hullbreakers")
	var has_hegemony := factions.has("meridian")
	var has_chorus := factions.has("chorus")
	var has_ithar := factions.has("glasswrights")
	var has_deathless := factions.has("eclipse")
	var has_metal := has_voidsworn or has_corsair or has_hegemony
	var has_non_chorus := has_metal or has_ithar or has_deathless

	var has_beam := false
	for lk in ["lance", "ion", "pulsar", "needle", "nlance", "doom"]:
		if looks.has(lk):
			has_beam = true
			break
	var has_ballistic := false
	for lk in ["macro", "auto", "junk", "scatter", "flak", "guns"]:
		if looks.has(lk):
			has_ballistic = true
			break
	var has_gauss := has_deathless or looks.has("gauss")
	var has_star := has_ithar or looks.has("star")
	var has_rockets := has_corsair or looks.has("rockets")
	var has_torp := looks.has("torp")
	var has_prism := has_ithar or looks.has("prism") or looks.has("pulsar") or looks.has("needle") or looks.has("star")
	# Spore hits are bio, but their misses use the same airburst as the flak guns.
	var has_flak := looks.has("spores")
	for lk: String in looks:
		if FXW.family_of(lk) == "flak":
			has_flak = true
			break

	if has_non_chorus:
		want["lw_impact_wound"] = true
	if has_metal and has_ballistic:
		want["lw_muzzle_embers_macro"] = true
	if has_metal or has_deathless or has_ballistic:
		want["lw_impact_threads_macro"] = true
	if has_rockets:
		want["lw_impact_threads_rockets"] = true
	if has_torp or has_star or has_non_chorus:
		want["lw_impact_threads_torp"] = true

	if has_beam or has_gauss:
		want["lw_muzzle_gather_lance"] = true
	if has_beam:
		want["lw_muzzle_core_lance"] = true
	if has_beam or has_deathless or has_chorus:
		want["lw_impact_threads_lance"] = true

	if has_gauss:
		want["lw_muzzle_coil_gauss"] = true
		want["lw_muzzle_flash_gauss"] = true
		want["lw_impact_gauss_jet"] = true
	if has_gauss or has_hegemony:
		want["lw_impact_threads_gauss"] = true

	if has_star:
		want["lw_body_core_star"] = true
		want["lw_body_glints_star"] = true
		want["lw_trail_wake_star"] = true
		want["lw_muzzle_release_star"] = true
		want["lw_impact_fracture_star"] = true
		want["lw_shield_arc_star"] = true
	if has_prism or has_flak:
		want["lw_impact_glints"] = true

	if has_shield:
		want["lw_shield_break_ring"] = true
	if has_shield or has_voidsworn:
		want["lw_shield_arc_shell"] = true
	if has_corsair or (has_shield and (has_torp or has_rockets or has_star)):
		want["lw_shield_arc_torp"] = true
	if has_shield or has_hegemony or has_deathless or has_gauss:
		want["lw_shield_arc_gauss"] = true
	return want


# Issue 3123 / 3130 / 4041: warm weapon layer atlases in the background during battle warm-up so no piece stalls mid-fight.
# Bench ships can fire arbitrary weapons. Only scope a battle with a known loadout or an explicit arrival/delta.
static func warm_paths(fx = null, only_factions: Array = [], only_loadout: Array = []) -> Array:
	var scoped := false
	var want := {}
	if FXW.lossless_perf3():
		scoped = not only_factions.is_empty() or not only_loadout.is_empty()
		var factions := {}
		var looks := {}
		var has_shield := false
		if fx != null and "ships" in fx:
			for s in (fx.ships as Dictionary).values():
				var loadout: Variant
				if s is Dictionary:
					loadout = s.get("warm_weapons", [])
				elif s is Object and is_instance_valid(s):
					loadout = s.get_meta("warm_weapons", [])
				else:
					continue
				if loadout is Array and not loadout.is_empty():
					scoped = true
					_add_loadout(factions, looks, loadout)
				var raw_fac: String = str(s.get("faction", "")) if s is Dictionary else (str(s.faction) if "faction" in s else "")
				if _add_faction(factions, looks, raw_fac):
					has_shield = true
				var is_shielded: bool = bool(s.get("shielded", false)) if s is Dictionary else ("shielded" in s and bool(s.shielded))
				if is_shielded:
					has_shield = true
		if scoped:
			for raw_fac in only_factions:
				if _add_faction(factions, looks, str(raw_fac)):
					has_shield = true
			_add_loadout(factions, looks, only_loadout)
			want = _wanted_kinds(factions, looks, has_shield)
	var out: Array = []
	for kind in DirAccess.get_directories_at(DIR):
		var parts: PackedStringArray = kind.split("_")
		if parts.size() < 3 or parts[0] != "lw" or not FX_LAYERS.on(parts[1]) or not has(kind):
			continue
		if scoped:
			if RETIRED_KINDS.has(kind):
				continue
			if KNOWN_ACTIVE_KINDS.has(kind) and not want.has(kind):
				continue
		for ch in ["color", "flow", "thickness"]:
			var path: String = FXW.WATLAS_DIR + kind + "/" + kind + "_" + ch + ".png"
			if ResourceLoader.exists(path):
				out.append(path)
	return out


static var _pending: Array = []   # threaded atlas loads requested, cleared in clear_static (static_caches.gd)


static func _bucket_for_path(path: String) -> String:
	if path.contains("_star/"):
		return "glasswrights"
	if path.contains("lw_muzzle_coil_gauss/") or path.contains("lw_muzzle_flash_gauss/") or path.contains("lw_impact_gauss_jet/"):
		return "eclipse"
	if path.contains("_rockets/"):
		return "hullbreakers"
	return ATLAS_STOCK.COMMON_BUCKET


# Start one threaded request per uncached atlas path via FxAtlasStock. On Godot's headless dummy renderer
# (issue 3212, non-thread-safe DummyTextureStorage RID_Owner), FxAtlasStock queues paths without spawning
# worker texture loads and resolves them synchronously on the main thread during warm_collect().
static func warm_request(fx, only_factions: Array = [], only_loadout: Array = []) -> int:
	var textures: Dictionary = fx.dstate.get("weapon_atlases", {}) if fx != null else {}
	var asked := 0
	for path in warm_paths(fx, only_factions, only_loadout):
		if textures.get(path) is Texture2D or path in _pending:
			continue
		var p := str(path)
		var bucket := _bucket_for_path(p)
		if ATLAS_STOCK.has_cached(p):
			ATLAS_STOCK.prefetch_paths([p], bucket)
			_pending.append(path)
			asked += 1
		elif ATLAS_STOCK.is_pending(p) or ATLAS_STOCK.prefetch_paths([p], bucket) > 0:
			_pending.append(path)
			asked += 1
	return asked


# Blocking: under the load cover. Returns how many atlases this call took into fx's cache.
static func warm_collect(fx) -> int:
	return _take(fx, true)


# Frame-budgeted collect for sliced battle warmup. Returns true once all pending weapon atlases are collected.
# Keeps yielding across frames while threaded requests are still in progress unless allow_blocking is set
# after a generous overall timeout.
static func warm_collect_slice(fx, budget_usec: int, allow_blocking := false) -> bool:
	_take(fx, true, budget_usec, allow_blocking)
	return _pending.is_empty()


# Not blocking: the finished loads only (an fx leaving mid warm-up).
static func warm_settle(fx) -> int:
	return _take(fx, false)


static func _take(fx, wait: bool, budget_usec := -1, allow_blocking := false) -> int:
	var textures: Dictionary = fx.dstate.get("weapon_atlases", {}) if fx != null else {}
	var took := 0
	var headless := not ATLAS_STOCK._threaded_allowed()
	var t0 := Time.get_ticks_usec()
	var deferred: Array = []
	var progressed := false
	for path in _pending.duplicate():
		var p := str(path)
		var bucket := _bucket_for_path(p)
		if ATLAS_STOCK.has_cached(p):
			if headless and not wait:
				continue
			var ctex := ATLAS_STOCK.fetch(p, bucket)
			_pending.erase(path)
			if fx != null and ctex is Texture2D and not (textures.get(path) is Texture2D):
				textures[path] = ctex
				took += 1
			continue
		if headless:
			if not wait:
				continue
			_pending.erase(path)
			if fx != null and not (textures.get(path) is Texture2D):
				var htex := ATLAS_STOCK.fetch(p, bucket)
				progressed = true
				if htex is Texture2D:
					textures[path] = htex
					took += 1
		else:
			var in_prog := ATLAS_STOCK.is_pending(p) and ResourceLoader.load_threaded_get_status(p) == ResourceLoader.THREAD_LOAD_IN_PROGRESS
			if not wait and in_prog:
				continue
			if wait and budget_usec > 0 and in_prog:
				deferred.append(path)
				continue
			var tex := ATLAS_STOCK.fetch(p, bucket)
			_pending.erase(path)
			progressed = true
			if fx != null and tex is Texture2D and not (textures.get(path) is Texture2D):
				textures[path] = tex
				took += 1
		if budget_usec > 0 and Time.get_ticks_usec() - t0 >= budget_usec:
			break
	if wait and budget_usec > 0 and not deferred.is_empty() and not progressed and allow_blocking:
		var first = deferred[0]
		var fp := str(first)
		var ftex := ATLAS_STOCK.fetch(fp, _bucket_for_path(fp))
		_pending.erase(first)
		if fx != null and ftex is Texture2D and not (textures.get(first) is Texture2D):
			textures[first] = ftex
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
		strength := 1.0, velocity := Vector3.ZERO, opacity := 1.0, directional := 1.0, px := 0.0, src = null, flash := -1.0, beam := {}, tip_lift := -1.0) -> bool:
	if not has(kind):
		var miss: Dictionary = fx.dstate.get("lw_missing", {})
		if not miss.has(kind):
			push_warning("weapon layer atlas missing: " + kind)
		miss[kind] = int(miss.get(kind, 0)) + 1
		fx.dstate["lw_missing"] = miss
		return false
	FXW._weapon_gas(fx, p, axis, T, size, kind, life, col, strength, velocity, opacity, directional, px, src, flash, beam, tip_lift)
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
	# the flash pieces are baked about their middle, so the point asked for is the quad's own centre
	var floor_px: float = SH.flash_sprite_floor(floor_kind, px if book_px < 0.0 else book_px)
	var booked: bool = fx.flash_at(p, T, size / FXW.BURST_PX_K, floor_px, life, gun, hero)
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
# Issue 3123 (issue 1558 item 10, fx_audit_1558_check): reuse a bounded ring of wound nodes per hull and kind.
const ATTACHED_RING := 16


static func _attached_node(fx, src, kind: String) -> MeshInstance3D:
	var rings: Dictionary = fx.dstate.get("lw_attached", {})
	var key := "%s|%s" % [str(src.id), kind]
	var ring: Array = []
	if fx.get("perf6") != false:
		var wounds: Node3D = src._dmg_root
		if rings.has(key):
			for n in rings[key]:
				if is_instance_valid(n) and n.get_parent() == wounds:
					ring.append(n)
	else:
		ring = (rings.get(key, []) as Array).filter(func(n): return is_instance_valid(n) and n.get_parent() == src._dmg_root)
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
		mi.name = "fx_weapon_" + kind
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
	var lp: Vector3 = inv * p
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
		m.set_shader_parameter("root_shift", FXW.card_shift(kind))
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
		fx.lit_smoke(mi)   # issue 4212: a ship-riding card is lit like a pooled one (a no-op unless it is lit smoke)
		var ref := weakref(mi)
		fx.later(T + life + 0.1, func l_wgas_attached_end() -> void:
			var node = ref.get_ref()
			if is_instance_valid(node) and float(node.get_meta("lw_born", -1.0)) == T:
				node.visible = false
		)
	)
	return true
