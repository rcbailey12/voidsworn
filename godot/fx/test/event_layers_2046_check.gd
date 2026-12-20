extends SceneTree

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const STATUS := preload("res://fx/fx_status_tick.gd")
const SH := preload("res://fx/fx_shaders.gd")
const SUBSTANCE := preload("res://fx/fx_substance.gd")
const FACTIONS := {"sunward": "assault", "meridian": "precision", "hullbreakers": "salvage",
	"eclipse": "phase", "glasswrights": "prism", "chorus": "umbilical"}

var fails := 0
var fx: FX
var stage: Node3D


func _init() -> void:
	GUARD.arm(self, "event_layers_2046_check")
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		fails += 1
		printerr("FAIL: ", message)


func _reset(reduced := false) -> void:
	if is_instance_valid(stage):
		stage.free()
	stage = Node3D.new()
	root.add_child(stage)
	fx = FX.new()
	stage.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "low", "shake": 0.0, "reduce_flashing": reduced, "seed": 2046})
	fx.spr_kinds = {}


func _ship(id: String, faction: String, p := Vector3.ZERO):
	var body := Node3D.new()
	stage.add_child(body)
	body.position = p
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(20, 4, 8)
	mi.mesh = box
	body.add_child(mi)
	fx.add_ship(id, body, {"faction": faction, "cls": "Cruiser", "meshes": [mi]})
	return fx.ship(id)


# Issue 4197: the baked pieces these beats draw now, by kind, once their callbacks have run. The low setting has no combat
# cards, so a row that reads one asks for "max".
func _baked(kind: String) -> Array:
	fx._run_later()
	return stage.find_children("*", "MeshInstance3D", true, false).filter(func(m: MeshInstance3D) -> bool:
		return m.visible and (str(m.get_meta("lw_kind", "")) == kind or str(m.get_meta("combat_vfx_asset", "")) == kind
			or str(m.get_meta("pic_key", "")) in ["wgas|" + kind, "wburst|" + kind]))


# Sunward iron throws the shared droplet bake, told apart by its tint.
func _droplets(tint: Color) -> Array:
	return stage.find_children("*", "MeshInstance3D", true, false).filter(func(m: MeshInstance3D) -> bool:
		return m.visible and m.material_override is ShaderMaterial and m.material_override.get_shader_parameter("metal_mote_tint") == tint)


func _no_drawn_shapes() -> bool:
	return fx.spr_kinds.is_empty() and fx.pools.rng.emitted == 0 and fx.pools.stk.emitted == 0


func _rows(tag: String) -> Array[Dictionary]:
	return fx.event_paths.live.filter(func(row: Dictionary) -> bool: return row.tag == tag)


func _statuses() -> void:
	for faction in FACTIONS:
		_reset()
		fx.quality = "max"
		var ship = _ship("T", faction)
		var sooty: bool = faction in ["sunward", "hullbreakers"]
		fx.tick("T", "fire")
		var flame := fx.get_node_or_null("fx_tick_flame") as MeshInstance3D
		_check(flame != null, "%s: the fire tick takes a baked picture" % faction)
		if flame != null:
			var m := flame.material_override as ShaderMaterial
			var root_at: Vector3 = ship.xf().affine_inverse() * flame.get_meta("gas_root")
			_check(m.get_shader_parameter("atlas") != null and float(m.get_shader_parameter("lifetime")) <= 0.70
				and absf(root_at.y) <= 2.01 and ship.hull.box.grow(0.05).has_point(root_at),
				"%s: the flame is baked, capped and attached" % faction)
			var tint: Color = m.get_shader_parameter("fac_mid")
			_check(tint == ship.fac.damage_glow,
				"%s: fire takes its faction colour" % faction)
			_check((float(m.get_shader_parameter("fac_smoke")) > 0.0) == sooty,
				"%s: baked plume keeps only its allowed soot" % faction)
			_check(float(m.get_shader_parameter("fac_prism")) == (1.0 if faction == "glasswrights" else 0.0),
				"%s: only the Glasswright plume has a prismatic edge" % faction)
			if faction == "glasswrights":
				var fragment := m.shader.code.get_slice("void fragment()", 1)
				var legacy := fragment.get_slice("#ifndef ROUTE_BAKED", 1).get_slice("#endif", 0)
				_check(not m.shader.code.contains("#define ROUTE_BAKED") and legacy.contains("if (fac_prism > 0.0)")
					and legacy.contains("core = prism_edge(core,") and fragment.contains("ALBEDO += core *"),
					"H4: the default Glasswright fire shader applies the prism to its live hot pass")
		fx.step(0.08)
		var motes := _baked(SUBSTANCE.card(faction)) if faction != "sunward" else _droplets(ship.fac.damage_glow)
		_check((_baked("heavy_hit_breach_plume").size() == 1) == sooty and not motes.is_empty() and not fx._lev.is_empty() and _no_drawn_shapes(),
			"%s: the plume has faction-appropriate baked smoke, colour-locked splinters and light, and no drawn sprite" % faction)
		if faction != "sunward" and not motes.is_empty():
			var glow: Color = ship.fac.damage_glow
			_check((motes[0].material_override.get_shader_parameter("tint") as Vector3).is_equal_approx(Vector3(glow.r, glow.g, glow.b)),
				"%s: the splinters take the damage glow" % faction)

	_reset()
	fx.quality = "max"
	var ship = _ship("T", "eclipse")
	ship.set_meta("acid_spots", [[Vector3(0, 2, 0), 0.0, Vector3.UP]])
	fx.tick("T", "acid")
	var etch := _baked("lw_muzzle_heat").size()
	fx.step(0.14)
	_check(_baked("motes_tissue").size() == 1 and _baked("cool").size() == 1 and etch == 1 and _no_drawn_shapes(),
		"acid has baked wet spatter, vapour and a separate plating etch")
	_check(ship._acid_mist == null and not ship._acid_active
		and fx._lev.back()[0].is_equal_approx(Vector3(0, 2.0 + 0.9 * ship.scale_k(), 0)),
		"acid uses recorded plating without waking the persistent mist")
	_check(fx._lev.back()[4] == ship.fac.damage_glow, "Eclipse acid keeps its violet tint")

	_reset()
	fx.quality = "max"
	ship = _ship("T", "chorus")
	fx.well = Vector3(60, -4, 30)
	fx.tick("T", "tidal")
	var streams := _rows("tidal_stream")
	_check(streams.size() == 3 and _baked("motes_tissue").size() == 1 and _baked("lw_muzzle_heat").size() == 1
		and _no_drawn_shapes(), "tidal has three streams, rim stress and biological motes on Chorus")
	for row in streams:
		var points: PackedVector3Array = row.path
		_check(points[-1].distance_to(fx.well) < points[0].distance_to(fx.well) and points[0].x > 0.0,
			"tidal stream pulls from the well-facing plating toward the actual well")
	fx.step(0.90)
	_check(fx.event_paths.live.is_empty(), "the tidal stream clears on the effect clock")
	for faction in ["glasswrights", "eclipse", "meridian"]:
		_reset()
		fx.quality = "max"   # the low setting has no cards
		ship = _ship("T", faction)
		fx.well = Vector3(60, -4, 30)
		fx.tick("T", "tidal")
		# issue 4154: the metal hulls shed their own baked splinters here, and nobody sheds streaks
		var cards := fx.get_children().filter(func(n): return n.has_meta("combat_vfx_asset") and n.get_meta("combat_vfx_asset") == SUBSTANCE.card(faction))
		_check(_rows("tidal_stream").size() == 3 and fx.pools.stk.n_pending == 0 and cards.size() == (0 if faction == "glasswrights" else 1),
			"M2: %s keeps its tidal streams without adding forbidden metal sparks" % faction)
		if faction == "eclipse":
			var colour: Color = ship.fac.damage_glow
			var tint := Vector3(colour.r, colour.g, colour.b)
			var violet := not cards.is_empty() and tint.z > tint.x and tint.x > tint.y
			for card in cards:
				violet = violet and (card.material_override.get_shader_parameter("tint") as Vector3).is_equal_approx(tint)
			_check(violet, "M2: the Eclipse tidal splinters take the hull's violet tint")


func _storm() -> void:
	for spec in [["meridian", 30.0, 60.0], ["meridian", null, null], ["meridian", 0.0, 60.0],
		["eclipse", 0.0, 0.0], ["chorus", 0.0, 0.0]]:
		var unsynced: bool = spec[1] == null
		var live_shield: bool = unsynced or float(spec[1]) > 0.0
		_reset(not live_shield)
		var ship = _ship("T", spec[0])
		if not unsynced:
			fx.sync_ship("T", {"shp": spec[1], "shMax": spec[2], "sh": [0, 0, 0, 0]})
		else:
			_check(ship.shielded and ship._shield_fraction < 0.0, "unsynced fixture has a shield but no pool snapshot")
		fx.tick("T", "storm")
		var arcs := _rows("storm_arc")
		_check(arcs.size() == 1 and _rows("storm_fork").size() == 2 and _baked("lw_shield_arc_gauss").size() >= 1 and not fx.spr_kinds.has(18),
			"%s at %s: arc, two forks and soft contact" % [spec[0], "unsynced" if unsynced else str(spec[1])])
		if not arcs.is_empty():
			var row: Dictionary = arcs[0]
			var pts: PackedVector3Array = row.path
			_check(pts[0].y >= 12.0 and pts[-1].y < 6.0 and pts[0].distance_to(pts[-1]) > 7.0,
				"the bolt spans the upper cloud bank to the ship")
			if not live_shield:
				_check(ship.hull.box.grow(0.05).has_point(ship.xf().affine_inverse() * pts[-1]),
					"zero shield reaches true plating")
			else:
				_check(pts[-1].distance_to(ship.shield_point(pts[0]).p) < 0.01 and ship._shield_until > fx.now,
					"live shield catches the arc and ripples, even before pool sync")
			fx.step(0.08)
			_check(row.node.visible and fx._flashes.is_empty(), "arc is live and doesn't book an extra flash")
		fx.step(STATUS.STORM_LIFE)
		_check(fx.event_paths.live.is_empty(), "cloud-to-ship arc and forks expire")
		if not live_shield and ship._shield_mi != null:
			_check(ship._shield_until <= 0.0 and not ship._shield_mi.visible, "zero pool never brings the shield back")


func _run() -> void:
	_check(SH.TICK_EMBER == 38 and SH.TICK_DROPLET == 39, "status sprites use the shared 38 and 39 slots")
	var vertex := SH.SPRITE.get_slice("void vertex()", 1).get_slice("void fragment()", 0)
	_check(vertex.contains("glob = k == 15 || k == 39") and vertex.contains("boost = (glob || k == 23) ? 1.0"),
		"M4: acid droplets keep the bio glob's full brightness when enlarged by their floor")
	_check(vertex.contains("if (k == 14 || glob || k == 23") and vertex.contains("else if (k >= 30 && k <= 37)"),
		"M4: acid droplets use the bio glob's velocity stretch, not spin or fixed bolt stretch")
	_statuses()
	_storm()
	stage.free()
	print("event_layers_2046_check: %d failures" % fails)
	quit(1 if fails else 0)
