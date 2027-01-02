extends Node3D
# Issue 5389 (Wave A Motion 6): persistent faction scrap pool drifting from section breaks.
# Reuses authored faction scrap meshes preloaded with the battle (zero mid-fight loads,
# zero shared rng calls, zero dust). Pieces stay small, dark, below Y = 0 and clear of hex centres.

const DEAD := preload("res://render/dead_wreck.gd")
const FactionIds := preload("res://rules/faction_ids.gd")

const CAP_HIGH := 24
const CAP_LOW := 8
const HEX_S := 10.0
const HEX_W := 17.320508
const HEX_CENTER_CLEAR := 5.0
const EJECT_WINDOW_S := 0.30
const SETTLE_S := Vector2(1.5, 2.5)
const FADE_OUT_S := 0.22
const DRIFT_AMP := 0.35
const DRIFT_SPIN_MAX := 0.09

var cap := CAP_HIGH
var _grid_origin := Vector2.ZERO
var _factions := {}
var _slots: Array = []
var _seq := 0
var _breaks := {}
var _calm := false

static func nearest_hex_center(p: Vector3, origin := Vector2.ZERO) -> Vector3:
	var rr := (p.z - origin.y) / (1.5 * HEX_S)
	var qq := (p.x - origin.x) / HEX_W - rr * 0.5
	var c := Vector3(qq, -qq - rr, rr)
	var r := c.round()
	var d := (r - c).abs()
	if d.x > d.y and d.x > d.z: r.x = -r.y - r.z
	elif d.y > d.z: r.y = -r.x - r.z
	else: r.z = -r.x - r.y
	return Vector3(HEX_W * (r.x + r.z * 0.5) + origin.x, 0.0, 1.5 * HEX_S * r.z + origin.y)

func setup(entries_by_faction: Dictionary, quality := "max", grid_origin := Vector2.ZERO) -> void:
	clear()
	cap = CAP_LOW if str(quality) == "low" else CAP_HIGH
	_grid_origin = grid_origin
	for raw_fac in entries_by_faction:
		var fac := FactionIds.canon(str(raw_fac).strip_edges().to_lower())
		if not (entries_by_faction[raw_fac] is Array): continue
		var cooled: Array = []
		for entry in entries_by_faction[raw_fac]:
			var src: Mesh = entry.get("mesh") as Mesh if entry is Dictionary else null
			if src == null: continue
			cooled.append({"mesh": DEAD.cold_mesh(src, fac, DEAD.SCRAP_BAND),
				"name": str(entry.get("name", "scrap")), "radius": maxf(src.get_aabb().size.length() * 0.5, 0.5)})
		if not cooled.is_empty(): _factions[fac] = cooled
	for i in cap:
		var mi := MeshInstance3D.new()
		mi.name = "ScrapSlot_%d" % i
		mi.visible = false
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		DEAD.tag(mi)
		mi.set_meta("wreck_piece", true)
		mi.set_meta("battle_scrap", true)
		add_child(mi)
		_slots.append({"mi": mi, "state": 0, "d": {}, "age": 0.0, "spin_t": 0.0, "fade": 0.0, "pending": {}})

func spawn(faction: String, pos: Vector3, normal: Vector3, ship_seed: int, section_idx: int,
		scale_k := 1.0, calm := false) -> int:
	var fac := FactionIds.canon(faction.strip_edges().to_lower())
	var pieces: Variant = _factions.get(fac)
	if not (pieces is Array) or (pieces as Array).is_empty() or _slots.is_empty(): return 0
	var bkey := "%d|%d" % [ship_seed, section_idx]
	var rep := int(_breaks.get(bkey, 0))
	_breaks[bkey] = rep + 1
	var prng := RandomNumberGenerator.new()
	prng.seed = posmod(ship_seed, 1000000007) * 31 + (section_idx + 1) * 7919 + rep * 104729 + 17
	var count := 2 + (prng.randi() & 1)
	var base_dir := Vector2(normal.x, normal.z)
	base_dir = base_dir.normalized() if base_dir.length() >= 0.05 else Vector2.from_angle(prng.randf() * TAU)
	var is_calm := _calm or calm
	var sk := clampf(0.85 + 0.15 * scale_k, 0.85, 1.15)
	var first_pick := prng.randi() % (pieces as Array).size()
	for k in count:
		var entry: Dictionary = (pieces as Array)[(first_pick + k) % (pieces as Array).size()]
		var sc := clampf(prng.randf_range(0.38, 0.72) * sk, 0.38, 0.78)
		var rad := float(entry["radius"]) * sc
		var dir_xz := base_dir.rotated((float(k) - 0.5 * float(count - 1)) * 0.65 + prng.randf_range(-0.18, 0.18)).normalized()
		var rest := _safe_rest_pos(pos, dir_xz, prng.randf_range(2.6, 5.4) * sk, rad, -rad - prng.randf_range(0.55, 1.45))
		var delay := 0.0 if is_calm or k == 0 else clampf(float(k) * 0.095 + prng.randf_range(0.0, 0.055), 0.0, EJECT_WINDOW_S - 0.02)
		var axis := Vector3(prng.randf_range(-1.0, 1.0), prng.randf_range(-1.0, 1.0), prng.randf_range(-1.0, 1.0))
		axis = axis.normalized() if axis.length() > 0.01 else Vector3.UP
		var d2 := Vector2.from_angle(prng.randf() * TAU)
		_seq += 1
		_install({"seq": _seq, "faction": fac, "name": entry["name"], "mesh": entry["mesh"], "radius": rad, "scale": sc,
			"start": Vector3(pos.x, minf(pos.y, 2.5), pos.z), "rest": rest,
			"rot": Basis.from_euler(Vector3(prng.randf() * TAU, prng.randf() * TAU, prng.randf() * TAU)),
			"axis": axis, "es": prng.randf_range(1.2, 2.2), "ds": prng.randf_range(0.035, DRIFT_SPIN_MAX),
			"daxis": Vector3(d2.x, 0.0, d2.y), "dw": prng.randf_range(0.16, 0.26), "delay": delay,
			"dur": prng.randf_range(SETTLE_S.x, SETTLE_S.y)}, is_calm)
	return count

func _safe_rest_pos(origin_pos: Vector3, dir_xz: Vector2, dist: float, radius: float, rest_y: float) -> Vector3:
	var c := Vector2(origin_pos.x, origin_pos.z) + dir_xz * dist
	var hc := nearest_hex_center(Vector3(c.x, 0.0, c.y), _grid_origin)
	var delta := c - Vector2(hc.x, hc.z)
	var min_clear := minf(HEX_CENTER_CLEAR + radius + DRIFT_AMP, 8.2)
	if delta.length() < min_clear:
		c = Vector2(hc.x, hc.z) + (delta.normalized() if delta.length() > 0.01 else dir_xz) * min_clear
	return Vector3(c.x, rest_y, c.y)

func _install(spec: Dictionary, is_calm: bool) -> void:
	var old_a := {}
	var old_f := {}
	for slot in _slots:
		var st := int(slot["state"])
		if st == 0: _activate(slot, spec, is_calm); return
		var sq := int((slot["d"] as Dictionary)["seq"])
		if st == 1 and (old_a.is_empty() or sq < int((old_a["d"] as Dictionary)["seq"])): old_a = slot
		elif st == 2 and (old_f.is_empty() or sq < int((old_f["d"] as Dictionary)["seq"])): old_f = slot
	if not old_a.is_empty() and float(old_a["age"]) >= float((old_a["d"] as Dictionary)["delay"]):
		old_a["state"] = 2; old_a["fade"] = 0.0; old_a["pending"] = spec
	elif not old_a.is_empty(): _activate(old_a, spec, is_calm)
	elif not old_f.is_empty(): _activate(old_f, spec, is_calm)

func _activate(slot: Dictionary, spec: Dictionary, is_calm: bool, carry := 0.0) -> void:
	if is_calm: spec["delay"] = 0.0
	slot["d"] = spec; slot["state"] = 1; slot["fade"] = 0.0; slot["pending"] = {}
	slot["spin_t"] = 0.0 if is_calm else maxf(carry - float(spec["delay"]), 0.0)
	slot["age"] = float(spec["dur"]) if is_calm else carry
	var mi := slot["mi"] as MeshInstance3D
	mi.mesh = spec["mesh"] as Mesh
	mi.transparency = 0.0
	mi.set_meta("wreck_faction", spec["faction"])
	mi.set_meta("scrap_piece", spec["name"])
	_apply(slot, is_calm)

func step(dt: float, calm := false) -> void:
	var d := maxf(dt, 0.0)
	_calm = calm
	for slot in _slots:
		var st := int(slot["state"])
		if st == 0: continue
		if st == 2:
			slot["fade"] = float(slot["fade"]) + d
			var f := clampf(float(slot["fade"]) / FADE_OUT_S, 0.0, 1.0)
			if f >= 1.0:
				var pend: Dictionary = slot["pending"]
				pend["delay"] = 0.0
				_activate(slot, pend, calm, maxf(float(slot["fade"]) - FADE_OUT_S, 0.0))
				continue
			(slot["mi"] as MeshInstance3D).transparency = f
		var sd: Dictionary = slot["d"]
		if calm:
			if st == 1:
				slot["age"] = maxf(float(slot["age"]), float(sd["delay"]) + float(sd["dur"]))
				_apply(slot, true)
		else:
			var prev_t := maxf(float(slot["age"]) - float(sd["delay"]), 0.0)
			slot["age"] = float(slot["age"]) + d
			slot["spin_t"] = float(slot["spin_t"]) + maxf(maxf(float(slot["age"]) - float(sd["delay"]), 0.0) - prev_t, 0.0)
			_apply(slot, false)

func _apply(slot: Dictionary, calm: bool) -> void:
	var mi := slot["mi"] as MeshInstance3D
	var sd: Dictionary = slot["d"]
	var t := float(slot["age"]) - float(sd["delay"])
	if t < 0.0: mi.visible = false; return
	mi.visible = true
	var dur := maxf(float(sd["dur"]), 0.001)
	var inv := 1.0 - clampf(t / dur, 0.0, 1.0)
	var ease := 1.0 - inv * inv * inv
	var pos: Vector3 = (sd["rest"] as Vector3) if calm else (sd["start"] as Vector3).lerp(sd["rest"] as Vector3, ease)
	if not calm and t > dur:
		pos += (sd["daxis"] as Vector3) * (sin((t - dur) * float(sd["dw"])) * DRIFT_AMP)
	var st := float(slot["spin_t"])
	var sinv := 1.0 - clampf(st / dur, 0.0, 1.0)
	var ang := float(sd["ds"]) * st + (float(sd["es"]) - float(sd["ds"])) * (dur / 3.0) * (1.0 - sinv * sinv * sinv)
	mi.transform = Transform3D((sd["rot"] as Basis).rotated(sd["axis"] as Vector3, ang).scaled(Vector3.ONE * float(sd["scale"])), pos)

func active_count() -> int: return _slots.filter(func(s): return int(s["state"]) != 0).size()
func fading_count() -> int: return _slots.filter(func(s): return int(s["state"]) == 2).size()

func _unbind(free_nodes: bool) -> void:
	for slot in _slots:
		var mi := slot["mi"] as MeshInstance3D
		if is_instance_valid(mi):
			mi.visible = false; mi.mesh = null; mi.material_override = null
			if free_nodes: remove_child(mi); mi.free()
	_slots.clear(); _factions.clear(); _breaks.clear(); _seq = 0

func clear() -> void: _unbind(true)
func _exit_tree() -> void: _unbind(false)
