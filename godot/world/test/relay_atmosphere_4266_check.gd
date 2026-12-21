extends SceneTree
# Issue 4266 (Wave 2B-1A, Refs #4255): regression check for R591 Hold Relay (M2A) and uneven cumulus
# vertical ceilings on BOTH Ion Storm and Nebula (M3A).
#   - M2A Hold Relay: centered upright (+Y) O3_11 with BEACON_TOP <= -3.5 (-4.0), zero home_eye horizontal offset,
#     depth-softened vertical amber-gold signal column (y = -4.0..+13.5), rotating overhead segmented capture crown
#     clear of WING = 10 (y = +13.2..+15.8, steady under Reduce Motion, zero collision box), unshadowed warm
#     OmniLight3D (range ~20, y = -2.5), excluded from solid/rest-pose obstacle inventories, and all 4 Hold state colors
#     (Neutral, Player-held, Enemy-held, Contested with slow WCAG 2.3.1 breathing pulse).
#   - M3A Cumulus Ceilings: shared deterministic 64x64 R8 ceiling map on BOTH Storm (10..36) and Nebula (8..26),
#     >= 8 units peak-to-edge height variation, FogVolume.size.y raised to 54.0 (zero flat box-roof clip), zero flat
#     smoothstep(22.0, 31.5, WORLD_POSITION.y) in ION.FOG or FOG_SHADER, cards and FogVolume share the same ceil_tex,
#     and clean shader compilation across Max, High, Low and Nebula Wake modes.

const GUARD := preload("res://tools/ci/check_guard.gd")
const BOARD := preload("res://render/board.gd")
const ALT := preload("res://render/altitude_band.gd")
const A4P := preload("res://assets/ships/a4_props.gd")
const BV := preload("res://world/blocker_visuals.gd")
const WORLD := preload("res://world/world.gd")
const LIVING := preload("res://world/world_living.gd")
const ION := preload("res://world/ion_storm.gd")
const WAKE := preload("res://world/nebula_wake.gd")
const BL := preload("res://world/board_look.gd")
const API := preload("res://rules/battle_api.gd")
const STUB := "res://render/test/fixtures/beacon/beacon_stub.tscn"

class StubRules extends RefCounted:
	var v := {}
	var version := 0
	func view() -> Dictionary:
		return v

class StubBattleHost extends Node3D:
	var V := {}
	var _v_rev := 0
	var reduce_motion := false
	var reduce_flashing := false

class _ShaderErrorLogger extends Logger:
	var count := 0
	var lines: Array[String] = []
	func _log_error(_fn: String, _file: String, _line: int, code: String, why: String, _notify: bool,
			kind: int, _backtraces: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_SHADER or (code + why).contains("Shader compilation failed"):
			count += 1
			lines.append(code + " " + why)

var failures := 0
var _shader_log := _ShaderErrorLogger.new()


func _init() -> void:
	GUARD.arm(self, "relay_atmosphere_4266_check", 120.0)
	OS.set_environment("VS_NEBULA_ROUTE", "fog")
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	if ok:
		print("  ok: ", msg)
	else:
		failures += 1
		printerr("  FAIL: ", msg)


func _compiles(label: String, code: String) -> void:
	var before := _shader_log.count
	var sh := Shader.new()
	sh.code = code
	sh.get_shader_uniform_list()
	_check(_shader_log.count == before, "%s compiles cleanly" % label)


func _box(n: Node3D) -> AABB:
	if n is MeshInstance3D:
		return (n as MeshInstance3D).global_transform * (n as MeshInstance3D).get_aabb()
	var box := AABB()
	var first := true
	for mi in n.find_children("*", "MeshInstance3D", true, false):
		var bb: AABB = (mi as MeshInstance3D).global_transform * (mi as MeshInstance3D).get_aabb()
		box = bb if first else box.merge(bb)
		first = false
	return box


func _check_hold_relay() -> void:
	_check(BOARD.BEACON_TOP <= -3.5 and is_equal_approx(BOARD.BEACON_TOP, -4.0),
		"M2A: BEACON_TOP is %.2f (<= -3.5, safely below warship keels)" % BOARD.BEACON_TOP)
	_check(BOARD.RELAY_CONTESTED_HZ > 0.1 and BOARD.RELAY_CONTESTED_HZ < 1.5,
		"M2A: Contested breathing rate %.2f Hz is WCAG 2.3.1 compliant (< 3 Hz)" % BOARD.RELAY_CONTESTED_HZ)
	_compiles("BOARD.RELAY_BEAM_SHADER", BOARD.RELAY_BEAM_SHADER)
	_compiles("BOARD.RELAY_CROWN_SHADER", BOARD.RELAY_CROWN_SHADER)

	var hexes := []
	for q in range(-4, 5):
		for r in range(-4, 5):
			if absi(q + r) <= 4:
				hexes.append({"q": q, "r": r})

	A4P._man = {"ships": {"O3_11": {"res": STUB}}}
	for hx: Vector2i in [Vector2i(0, 0), Vector2i(-3, 2)]:
		var rules := StubRules.new()
		rules.v = {
			"hexes": hexes,
			"terrain": {},
			"obj": {"type": "hold", "hex": {"q": hx.x, "r": hx.y}, "score": 0, "escore": 0},
			"units": [
				{"id": "p1", "side": "player", "q": 0, "r": 4, "cls": "Cruiser"},
				{"id": "e1", "side": "enemy", "q": 0, "r": -4, "cls": "Cruiser"},
			],
		}
		var board: Node3D = BOARD.new()
		root.add_child(board)
		_check(not board.has_method("home_eye"), "M2A: retired home_eye perspective offset hack removed from board.gd")
		board.build(rules)
		var hex_pos: Vector3 = board.hex_world(float(hx.x), float(hx.y), 0.0)

		# 1. Centered upright sub-keel O3_11
		_check(board.beacon_node != null, "M2A (%s): O3_11 beacon_node built" % str(hx))
		if board.beacon_node != null:
			var b_box := _box(board.beacon_node)
			var h_err := Vector2(b_box.get_center().x - hex_pos.x, b_box.get_center().z - hex_pos.z).length()
			_check(h_err < 0.005, "M2A (%s): O3_11 strictly centred at (h.x, h.z) (err=%.4f)" % [str(hx), h_err])
			_check(b_box.end.y <= -3.5 and is_equal_approx(b_box.end.y, BOARD.BEACON_TOP),
				"M2A (%s): O3_11 top at %.2f (below warship keels at y=0)" % [str(hx), b_box.end.y])
			var up_axis: Vector3 = board.beacon_node.global_transform.basis * Vector3.RIGHT
			_check(up_axis.y > 0.99, "M2A (%s): O3_11 lens points upright +Y (%s)" % [str(hx), str(up_axis)])

		# 2. Signal column, overhead capture crown, and local bounce light
		_check(board.relay_fx != null and board.relay_beam != null and board.relay_crown != null and board.relay_light != null,
			"M2A (%s): signal column, capture crown and local bounce light built" % str(hx))
		if board.relay_beam != null and board.relay_crown != null and board.relay_light != null:
			var col_box := _box(board.relay_beam)
			_check(col_box.position.y <= -3.8 and col_box.end.y >= 13.3,
				"M2A (%s): signal column spans y=%.1f..%.1f (-4.0..+13.5)" % [str(hx), col_box.position.y, col_box.end.y])
			var beam_mat := board.relay_beam.material_override as ShaderMaterial
			var beam_tex: Variant = beam_mat.get_shader_parameter("flow_tex")
			_check(beam_tex is Texture2D and (beam_tex as Texture2D).resource_path.ends_with("w2_weapon_flow.png"),
				"M2A (%s): signal column uses authored w2_weapon_flow.png" % str(hx))
			_check(beam_mat.shader.code.contains("hint_depth_texture"),
				"M2A (%s): signal column depth-softens against occupying/passing hulls" % str(hx))

			var crown_box := _box(board.relay_crown)
			var crown_mat := board.relay_crown.material_override as ShaderMaterial
			_check(is_equal_approx(crown_box.position.y, 13.2) and is_equal_approx(crown_box.end.y, 15.8) and crown_box.position.y > ALT.WING + 2.5,
				"M2A (%s): overhead crown spans y=%.2f..%.2f (exact 13.2..15.8, clear of WING=%.1f)" % [str(hx), crown_box.position.y, crown_box.end.y, ALT.WING])
			# CylinderMesh local VERTEX.y spans [-height/2, +height/2] -> normalized beam_h / crown_h spans 0.0..1.0
			for pair in [["beam", board.relay_beam, beam_mat, "beam_h"], ["crown", board.relay_crown, crown_mat, "crown_h"]]:
				var label_p: String = pair[0]
				var mi_p: MeshInstance3D = pair[1]
				var mat_p: ShaderMaterial = pair[2]
				var var_p: String = pair[3]
				var mh: float = float(mat_p.get_shader_parameter("mesh_height"))
				var verts: PackedVector3Array = mi_p.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
				var h_lo := INF
				var h_hi := -INF
				for v3 in verts:
					var nh := clampf(v3.y / maxf(mh, 0.001) + 0.5, 0.0, 1.0)
					h_lo = minf(h_lo, nh)
					h_hi = maxf(h_hi, nh)
				_check(h_lo <= 0.001 and h_hi >= 0.999 and mat_p.shader.code.contains("varying float %s;" % var_p)
					and mat_p.shader.code.contains("VERTEX.y / max(mesh_height"),
					"M2A (%s): %s normalizes local VERTEX.y to %.2f..%.2f via %s (no CylinderMesh UV.y 0..0.5 bug)" % [str(hx), label_p, h_lo, h_hi, var_p])
			_check(beam_mat.shader.code.contains("CURRENT_RENDERER == RENDERER_COMPATIBILITY")
				and beam_mat.shader.code.contains("dz * 2.0 - 1.0"),
				"M2A (%s): signal column remaps depth Z for Compatibility/GLES3 renderer" % str(hx))
			_check(beam_mat.shader.code.contains("beam_h * 1.35 - flow_time * 0.26 * flow_dir")
				and crown_mat.shader.code.contains("smoothstep(0.78, 0.92, crown_h)")
				and crown_mat.shader.code.contains("smoothstep(0.08, 0.22, crown_h)"),
				"M2A (%s): Player-held flow scrolls +Y upward and both crown rails sit on 0..1 crown_h" % str(hx))
			var crown_off := Vector2(crown_box.get_center().x - hex_pos.x, crown_box.get_center().z - hex_pos.z).length()
			_check(crown_off < 0.01, "M2A (%s): overhead crown centred on hex (err=%.4f)" % [str(hx), crown_off])
			var crown_tex: Variant = crown_mat.get_shader_parameter("flow_tex")
			_check(crown_tex is Texture2D and (crown_tex as Texture2D).resource_path.ends_with("w2_weapon_flow.png"),
				"M2A (%s): capture crown uses authored w2_weapon_flow.png" % str(hx))
			_check(board.relay_fx.find_children("*", "CollisionObject3D", true, false).is_empty()
				and board.relay_fx.find_children("*", "CollisionShape3D", true, false).is_empty(),
				"M2A (%s): relay rig carries zero collision shapes" % str(hx))

			var light: OmniLight3D = board.relay_light
			_check(not light.shadow_enabled and light.omni_range >= 16.0 and light.omni_range <= 22.0
				and light.position.y < -1.0 and light.position.y > -4.0,
				"M2A (%s): unshadowed low-range warm OmniLight3D (range=%.1f, y=%.1f)" % [str(hx), light.omni_range, light.position.y])

			# 3. Excluded from solid/rest-pose obstacle inventories
			var solids: Array = BV.solid_cells(board.VW, {"rock": 1, "hulk": 1, "planet": 1, "station": 1})
			_check(not solids.has(hx), "M2A (%s): Hold hex excluded from solid/rest-pose obstacle inventory" % str(hx))

			# 4. Reduce Motion holds crown rotation steady; normal motion rotates smoothly
			board.relay_reduce_motion = false
			var rot0: float = board.relay_crown.rotation.y
			board._process(0.5)
			var rot1: float = board.relay_crown.rotation.y
			_check(absf(rot1 - rot0) > 0.05, "M2A (%s): capture crown rotates in normal motion (delta=%.3f)" % [str(hx), absf(rot1 - rot0)])
			board.relay_reduce_motion = true
			board._process(0.5)
			var rot2: float = board.relay_crown.rotation.y
			_check(is_equal_approx(rot2, rot1), "M2A (%s): capture crown stays steady under Reduce Motion" % str(hx))
			board.relay_reduce_motion = false

			# 5. Live 4 Hold states (Neutral, Player-held, Enemy-held, Contested) + 2-hex footprint + squadron exclusion
			if hx == Vector2i(0, 0):
				# Delayed-batch anti-spoiler check: advancing api ahead of displayed host sync must NOT flip the crown early.
				var host_sync := StubBattleHost.new()
				root.add_child(host_sync)
				host_sync.V = rules.v.duplicate(true)
				host_sync._v_rev = 1
				var delayed_board: Node3D = BOARD.new()
				host_sync.add_child(delayed_board)
				delayed_board.build(rules)
				_check(delayed_board.relay_state == "neutral", "M2A delayed-sync: starts neutral")
				# Rules engine advances immediately (as during _play_batch before _sync)
				rules.v["units"] = [{"id": "e_cap", "side": "enemy", "q": 0, "r": 0, "cls": "Cruiser"}]
				rules.version += 1
				delayed_board._process(0.1)
				_check(delayed_board.relay_state == "neutral",
					"M2A delayed-sync: api advancing ahead of displayed _sync() does NOT flip crown early (state='%s')" % delayed_board.relay_state)
				# Now battle.gd finishes playback and calls _sync(bt["view"]) -> V + _v_rev update
				host_sync.V = rules.v.duplicate(true)
				host_sync._v_rev += 1
				delayed_board._process(0.05)
				_check(delayed_board.relay_state == "enemy",
					"M2A delayed-sync: crown flips to 'enemy' once displayed _sync() updates host V and _v_rev (got '%s')" % delayed_board.relay_state)
				# Repeated _beacon() call cleans up old nodes without leaking
				delayed_board._beacon()
				_check(delayed_board.props.find_children("relay_signal_rig", "", false, false).size() == 1
					and delayed_board.props.find_children("relay_beacon", "", false, false).size() == 1,
					"M2A teardown: repeated _beacon() frees prior relay nodes cleanly without leaks")
				host_sync.free()

				var state_cols := {}
				var cases := [
					["neutral", [{"id": "sq", "side": "player", "q": 0, "r": 0, "isSq": true}, {"id": "deadp", "side": "player", "q": 0, "r": 0, "dead": true}]],
					["player", [{"id": "p_big", "side": "player", "q": 2, "r": 0, "cls": "Dreadnought", "foot": [{"q": 2, "r": 0}, {"q": 1, "r": 0}]}]],
					["enemy", [{"id": "e_cap", "side": "enemy", "q": 0, "r": -1, "cls": "Cruiser"}]],
					["contested", [{"id": "p1", "side": "player", "q": 0, "r": 0, "cls": "Frigate"}, {"id": "e1", "side": "enemy", "q": 1, "r": 0, "cls": "Frigate"}]],
				]
				for row in cases:
					var expect_state: String = row[0]
					var next_v: Dictionary = rules.v.duplicate(true)
					next_v["units"] = row[1]
					board.update_relay_state(next_v)
					_check(board.relay_state == expect_state,
						"M2A hold state: expected '%s', got '%s'" % [expect_state, board.relay_state])
					var c_col: Vector3 = crown_mat.get_shader_parameter("state_col")
					var b_col: Vector3 = beam_mat.get_shader_parameter("state_col")
					_check(c_col.is_equal_approx(b_col), "M2A hold state '%s': crown and beam share state_col" % expect_state)
					state_cols[expect_state] = c_col
					var fdir: float = float(beam_mat.get_shader_parameter("flow_dir"))
					if expect_state == "enemy":
						_check(fdir < 0.0, "M2A enemy state uses inward flow_dir (%.1f)" % fdir)
					else:
						_check(fdir > 0.0, "M2A %s state uses upward flow_dir (%.1f)" % [expect_state, fdir])
				# All 4 states produce distinct colors
				var keys := ["neutral", "player", "enemy", "contested"]
				var distinct := true
				for i in keys.size():
					for j in range(i + 1, keys.size()):
						if (state_cols[keys[i]] as Vector3).distance_to(state_cols[keys[j]] as Vector3) < 0.15:
							distinct = false
				_check(distinct, "M2A: all 4 Hold states (Neutral/Player/Enemy/Contested) have distinct colors")
				# Contested breathing pulse varies smoothly and softens under Reduce Flashing
				board.relay_reduce_flashing = false
				var lo_std := INF
				var hi_std := -INF
				for _k in 40:
					board._process(0.05)
					var g := float(crown_mat.get_shader_parameter("pulse_gain"))
					lo_std = minf(lo_std, g)
					hi_std = maxf(hi_std, g)
				board.relay_reduce_flashing = true
				var lo_calm := INF
				var hi_calm := -INF
				for _k in 40:
					board._process(0.05)
					var g := float(crown_mat.get_shader_parameter("pulse_gain"))
					lo_calm = minf(lo_calm, g)
					hi_calm = maxf(hi_calm, g)
				_check(hi_std - lo_std > 0.35 and hi_calm - lo_calm > 0.12 and (hi_calm - lo_calm) < (hi_std - lo_std) * 0.65,
					"M2A contested breathing pulse active (std span=%.3f, calm span=%.3f)" % [hi_std - lo_std, hi_calm - lo_calm])
		board.free()
	A4P._man = null


func _check_cumulus_ceilings() -> void:
	# 1. Zero flat smoothstep(22.0, 31.5, WORLD_POSITION.y) cut in BOTH fog shaders; all variants compile cleanly
	_check(not ION.FOG.contains("smoothstep(22.0, 31.5"), "M3A: ION.FOG removed flat smoothstep(22.0, 31.5) ceiling cut")
	_check(not LIVING.FOG_SHADER.contains("smoothstep(22.0, 31.5"), "M3A: FOG_SHADER removed flat smoothstep(22.0, 31.5) ceiling cut")
	_check(ION.FOG.contains("ceil_tex") and LIVING.FOG_SHADER.contains("ceil_tex")
		and ION.CARDS.contains("ceil_tex") and LIVING.GAS_SHADER.contains("ceil_tex"),
		"M3A: both fog and card shaders sample shared ceil_tex")
	_check(is_equal_approx(LIVING.FOG_BOX_HEIGHT, 54.0), "M3A: FOG_BOX_HEIGHT raised to 54.0")
	# High/Max wide-card conservative crop check: a 102-unit card centred over a valley (10.0) spanning a tall
	# storm crest (36.0) + max alpha erosion (+2.7) must NEVER crop below the crest pixel ceiling or raise band-3's floor.
	for cfg in [["Storm", LIVING.STORM_CEIL_MIN, LIVING.STORM_CEIL_MAX], ["Nebula", LIVING.NEBULA_CEIL_MIN, LIVING.NEBULA_CEIL_MAX]]:
		var cname: String = cfg[0]
		var c_lo: float = float(cfg[1])
		var c_hi: float = float(cfg[2])
		var crop_ok := true
		for band in [0.0, 1.0, 2.0, 3.0]:
			for phase in [0.0, 0.45, 0.9]:
				var crop: Vector2 = LIVING.gas_band_crop_cpu(band, LIVING.GAS_HEIGHT, c_lo, c_hi, phase)
				for sample_ceil in [c_lo - 2.5, c_lo, (c_lo + c_hi) * 0.5, c_hi, c_hi + 2.7]:
					var actual: Vector2 = LIVING.gas_band_world_cpu(band, LIVING.GAS_HEIGHT, sample_ceil, phase)
					if crop.x > actual.x + 1e-4 or crop.y < actual.y - 1e-4:
						crop_ok = false
		_check(crop_ok, "M3A (%s): wide High/Max card vertex crop strictly encloses every valley-to-crest pixel envelope and band-3 floor" % cname)
	_check(LIVING.GAS_CARD_OFFSET.contains("gas_band_crop(") and LIVING.GAS_CARD_SUPPORT.contains("float gas_layer_bound(")
		and not LIVING.GAS_SHADER.contains("textureLod(ceil_tex") and not ION.CARDS.contains("textureLod(ceil_tex"),
		"M3A: High/Max card vertex crop uses patch ceiling bounds instead of valley-centre sampling")
	for pair in [
		["GAS_SHADER high", LIVING._gas_card_shader(false, true, true)],
		["GAS_SHADER low", LIVING._gas_card_shader(false, false, false)],
		["GAS_SHADER wake", WAKE.into_cards(LIVING._gas_card_shader(false, true, true), WAKE.HIGH_POINTS)],
		["FOG_SHADER nebula", LIVING._fog_shader(false)],
		["FOG_SHADER wake", WAKE.into_fog(LIVING._fog_shader(false), WAKE.HIGH_POINTS)],
		["ION.CARDS high", LIVING._gas_card_shader(true, true, false)],
		["ION.CARDS low", LIVING._gas_card_shader(true, false, false)],
		["ION.FOG storm", LIVING._fog_shader(true)],
	]:
		_compiles(pair[0], pair[1])

	# 2. Build real Storm + Nebula patches across Max, High, and Low quality tiers
	for quality in ["max", "high", "low"]:
		var api := API.new()
		_check(api.load_rules() == "", "M3A (%s): rules load" % quality)
		api.new_battle_scenario({"seed": 4266, "sector": 1, "admiral": "vex", "fleet": ["warden"], "fac": "sunward",
			"obj": "rout", "shape": "open", "map": "storm", "dep": "line", "kind": "battle"}, 4266)
		var terrain: Dictionary = api.R.B["terrain"]
		terrain.clear()
		# Build substantial 12-hex Nebula patch on the left and 12-hex Ion Storm patch on the right
		for r in range(-1, 2):
			for q in range(-7, -3):
				terrain["%d,%d" % [q, r]] = "neb"
			for q in range(3, 7):
				terrain["%d,%d" % [q, r]] = "storm"
		var host := Node3D.new()
		root.add_child(host)
		var world = WORLD.new()
		host.add_child(world)
		var hw := func(q: int, r: int, _y := 0.0) -> Vector3:
			return Vector3(q * 17.320508 + r * 8.660254, 0.0, r * 15.0)
		BL.set_look("cine", false)
		await world.build(api.view(), {"hex_world": hw, "quality": quality, "seed": 4266, "fac": "sunward"})
		world.set_look()
		var living = world._living
		_check(living != null, "M3A (%s): world_living built" % quality)
		if living == null:
			host.free()
			continue

		var storm_peak := 0.0
		var neb_peak := 0.0
		for patch in living._gas_patches:
			var is_storm: bool = bool(patch.storm)
			var tag := "%s/%s" % [quality, "Storm" if is_storm else "Nebula"]
			var c_img: Image = patch.get("ceil_img")
			var c_min: float = float(patch.get("ceil_min", 0.0))
			var c_max: float = float(patch.get("ceil_max", 0.0))
			_check(c_img != null and c_img.get_width() == 64 and c_img.get_height() == 64 and c_img.get_format() == Image.FORMAT_R8,
				"M3A (%s): 64x64 R8 ceiling map baked on CPU" % tag)
			if is_storm:
				_check(is_equal_approx(c_min, 10.0) and is_equal_approx(c_max, 36.0),
					"M3A (%s): Storm ceiling range 10..36 (got %.1f..%.1f)" % [tag, c_min, c_max])
			else:
				_check(is_equal_approx(c_min, 8.0) and is_equal_approx(c_max, 26.0),
					"M3A (%s): Nebula ceiling range 8..26 (got %.1f..%.1f)" % [tag, c_min, c_max])
			# Measure peak vs edge height relief and interior non-flatness
			var h_min := INF
			var h_max := -INF
			var edge_sum := 0.0
			var edge_n := 0
			var core_sum := 0.0
			var core_n := 0
			for tz in 64:
				for tx in 64:
					var h := lerpf(c_min, c_max, c_img.get_pixel(tx, tz).r)
					h_min = minf(h_min, h)
					h_max = maxf(h_max, h)
					if tx < 6 or tz < 6 or tx >= 58 or tz >= 58:
						edge_sum += h
						edge_n += 1
					elif tx >= 20 and tx < 44 and tz >= 20 and tz < 44:
						core_sum += h
						core_n += 1
			var relief := h_max - h_min
			var edge_mean := edge_sum / float(maxi(edge_n, 1))
			var core_mean := core_sum / float(maxi(core_n, 1))
			_check(relief >= 8.0, "M3A (%s): ceiling relief %.1f units >= 8.0 (min=%.1f max=%.1f)" % [tag, relief, h_min, h_max])
			_check(core_mean > edge_mean + 3.0, "M3A (%s): interior core (%.1f) rises above perimeter skirt (%.1f)" % [tag, core_mean, edge_mean])
			if is_storm:
				storm_peak = maxf(storm_peak, h_max)
			else:
				neb_peak = maxf(neb_peak, h_max)
			# Card material receives ceil_tex / ceil_min / ceil_max
			var cmat: ShaderMaterial = patch.mat
			var card_ctex: Variant = cmat.get_shader_parameter("ceil_tex")
			_check(card_ctex is Texture2D, "M3A (%s): card ShaderMaterial binds ceil_tex" % tag)
			if quality == "max":
				var fmat: ShaderMaterial = patch.fog_mat
				_check(fmat != null and fmat.get_shader_parameter("ceil_tex") == card_ctex,
					"M3A (%s): FogVolume and gas cards share the exact same baked ceil_tex" % tag)
		_check(storm_peak > neb_peak + 4.0,
			"M3A (%s): Storm thunderhead peak (%.1f) towers above Nebula billows (%.1f)" % [quality, storm_peak, neb_peak])

		if quality == "max":
			for fog_name in ["StormFog368", "NebulaFog368"]:
				var fogs: Array = living.find_children(fog_name, "FogVolume", false, false)
				_check(fogs.size() == 1, "M3A (max): %s FogVolume exists" % fog_name)
				if fogs.size() == 1:
					var fv := fogs[0] as FogVolume
					var top_y := fv.position.y + fv.size.y * 0.5
					var bot_y := fv.position.y - fv.size.y * 0.5
					_check(is_equal_approx(fv.size.y, 54.0) and is_equal_approx(bot_y, -7.0) and top_y >= 46.5,
						"M3A (max): %s size.y=%.1f (y=%.1f..%.1f, zero box-roof clipping)" % [fog_name, fv.size.y, bot_y, top_y])
		host.free()


func _run() -> void:
	OS.add_logger(_shader_log)
	_check_hold_relay()
	await _check_cumulus_ceilings()
	OS.remove_logger(_shader_log)
	_check(_shader_log.count == 0, "zero shader compilation errors (%d: %s)" % [_shader_log.count, "; ".join(_shader_log.lines)])
	print("relay_atmosphere_4266_check: ", "PASS" if failures == 0 else "FAIL (%d)" % failures)
	quit(0 if failures == 0 else 1)
