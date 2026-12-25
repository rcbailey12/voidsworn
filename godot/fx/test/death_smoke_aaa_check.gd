extends SceneTree
# Issue 4579 (DEATH-SMOKE-LAYER-AUDIT Track D1): guard the three AAA death-core fixes landed in opus/issue-4579.
#   1. Meridian warships emit zero death smoke through DEATH.dsmoke() while LOOK.smoke("meridian") stays non-zero
#      so hits (heavy_hit_breach_plume, plasma hit gas) and strike-craft corkscrew puffs still fire; a real
#      Meridian cruiser blast death spawns zero split_gas cards while still firing its baked meridian_death arcs
#      and arc_blast, and a Meridian cruiser dark/hulk burn-out runs DEATH._hulk() without spawning fx_hulk_vent
#      (with a Sunward dark positive control proving the vent path otherwise executes).
#   2. DEATH_VFX.ASSETS carries a per-asset flow_range_uv (0.0 for arc blast, shatter, void; 0.030 for Sunward
#      and Hullbreaker fireballs; 0.045 for Chorus rupture and ichor) and bind_asset forwards it to the shader.
#   3. CORE_FLIPBOOK has the discrete-nearest-frame guard for flow_range_uv <= 0.001 and no longer applies the
#      soft_hi triple-tonemap greying crush in the non-calm baked_palette fireball branch.
# Refs #4579, Refs #4366. CPU-only headless; no GPU captures in this check.

const FX := preload("res://fx/fx.gd")
const CORE := preload("res://fx/layers/core.gd")
const DEATH_VFX := preload("res://fx/fx_death_vfx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const BEATS := preload("res://fx/fx_death_beats.gd")
const LOOK := preload("res://fx/faction_look.gd")
const PICS := preload("res://tools/ci/fx_pictures.gd")
const GUARD := preload("res://tools/ci/check_guard.gd")

const EXPECTED_FLOW := {
	"death_meridian_arc_blast": 0.0,
	"death_glasswright_shatter": 0.0,
	"death_eclipse_void": 0.0,
	"death_sunward_core": 0.030,
	"death_hullbreaker_core": 0.030,
	"death_chorus_rupture": 0.045,
	"death_chorus_ichor": 0.045,
}

var failures := 0


func _init() -> void:
	GUARD.arm(self, "death_smoke_aaa_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, msg: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + msg)
	if not ok:
		failures += 1
		push_error(msg)


# Build one warship test rig. Returns {"world": Node3D, "fx": FX, "ship": <ship>}.
func _warship_rig(faction: String, sid: String, cls := "Cruiser") -> Dictionary:
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	cam.position = Vector3(0, 30, 40).normalized() * 170.0
	world.add_child(cam)
	var holder := Node3D.new()
	world.add_child(holder)
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(20, 4, 6)
	box.subdivide_width = 19
	box.subdivide_height = 3
	box.subdivide_depth = 5
	mi.mesh = box
	mi.set_surface_override_material(0, StandardMaterial3D.new())
	holder.add_child(mi)
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "camera": cam, "shake": 0.0})
	fx.dstate["physics_on"] = true
	fx.add_ship(sid, holder, {"faction": faction, "cls": cls, "size": 1.0})
	return {"world": world, "fx": fx, "ship": fx.ship(sid)}


func _teardown(rig: Dictionary) -> void:
	var fx: FX = rig["fx"]
	fx.release()
	rig["world"].queue_free()
	await process_frame


# (A1) DEATH.dsmoke gates: Meridian warship zero, Meridian squadron positive, Sunward warship positive.
#      LOOK.smoke stays non-zero globally so hits (heavy_hit_breach_plume, plasma hit gas) still fire.
func _check_dsmoke_gates() -> void:
	# The faction share stays >0 so non-death consumers (heavy_hit_breach_plume, weapon plasma hit gas,
	# squadron corkscrew puff) keep working; only the warship death path routes through DEATH.dsmoke's zero gate.
	_check(LOOK.smoke("meridian") > 0.0,
		"LOOK.smoke(\"meridian\") stays > 0.0 so hits and strike-craft puffs are intact (got %.4f)" % LOOK.smoke("meridian"))
	_check(LOOK.smoke("hegemony") > 0.0,
		"LOOK.smoke(\"hegemony\") stays > 0.0 (got %.4f)" % LOOK.smoke("hegemony"))

	var heg_warship := _warship_rig("meridian", "heg_cruiser")
	var s = heg_warship["ship"]
	_check(is_equal_approx(DEATH.dsmoke(s), 0.0),
		"DEATH.dsmoke(meridian cruiser) == 0.0 (got %.4f): the warship-arc gate fires" % DEATH.dsmoke(s))
	await _teardown(heg_warship)

	var sun_warship := _warship_rig("sunward", "sun_cruiser")
	var sun_s = sun_warship["ship"]
	_check(DEATH.dsmoke(sun_s) > 0.0,
		"DEATH.dsmoke(sunward cruiser) > 0.0 (got %.4f): non-arc warships still vent" % DEATH.dsmoke(sun_s))
	await _teardown(sun_warship)

	# Issue 4579 Neon R1: a Meridian squadron (strike-craft wing) must still have positive dsmoke so the
	# corkscrew puff path in fx_death_beats fires. This exercises the "not squadron" branch at fx_death.gd:558.
	var heg_wing_rig := _warship_rig("meridian", "heg_wing", "Squadron")
	var wing = heg_wing_rig["ship"]
	_check(bool(wing.squadron),
		"meridian squadron ship sets squadron == true (got %s)" % str(wing.squadron))
	_check(DEATH.dsmoke(wing) > 0.0,
		"DEATH.dsmoke(meridian squadron) > 0.0 (got %.4f): the strike-craft branch at fx_death.gd:558 bypasses the gate" % DEATH.dsmoke(wing))
	await _teardown(heg_wing_rig)


# (A2) Meridian warship blast kill: no split_gas cards, arcs and arc_blast still fire.
func _check_meridian_blast_no_split_gas() -> void:
	var rig := _warship_rig("meridian", "heg_blast")
	var fx: FX = rig["fx"]
	var s = rig["ship"]
	fx.dstate["wreck_fate_force"] = "hulk"
	DEATH.precompute(fx, s)
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 60000:
		fx.step(1.0 / 60.0)
		await process_frame
		if (s.get_meta("cut_job", {}) as Dictionary).get("built", false):
			break
	fx.death("heg_blast", "blast")

	var split_gas_seen := {}
	var arc_blast_seen := {}
	var arc_seen := {}
	for i in 420:
		fx.step(1.0 / 60.0)
		await process_frame
		for w in fx.dstate.get("wrecks", []):
			if w["id"] != "heg_blast": continue
			for nd in w["nodes"]:
				if not is_instance_valid(nd): continue
				for child in DEATH._split_gas_cards(nd):
					if not (child is MeshInstance3D): continue
					if str(child.get_meta("fx_picture_kind", "")) != "split_gas": continue
					split_gas_seen[child.get_instance_id()] = true
		for n in PICS.all(fx):
			if not (n is MeshInstance3D): continue
			if str(n.get_meta("death_vfx_asset", "")) == "death_meridian_arc_blast":
				arc_blast_seen[n.get_instance_id()] = true
			if str(n.get_meta("meridian_layer", "")) == "arc":
				arc_seen[n.get_instance_id()] = true

	_check(split_gas_seen.is_empty(),
		"Meridian cruiser blast death emits 0 split_gas cards (saw %d)" % split_gas_seen.size())
	_check(arc_blast_seen.size() >= 2,
		"Meridian cruiser blast death still fires its baked arc blast (saw %d death_meridian_arc_blast cards)" % arc_blast_seen.size())
	_check(arc_seen.size() >= 1,
		"Meridian cruiser blast death still fires its baked meridian_death arcs (saw %d arc cards)" % arc_seen.size())

	await _teardown(rig)


# (A3) Meridian warship dark/hulk burn-out: DEATH._hulk() runs (unlike "blast") and must not spawn fx_hulk_vent.
#      Sunward dark is the positive control: _hulk() DOES spawn fx_hulk_vent there.
func _check_dark_hulk_vent_gate() -> void:
	var heg_rig := _warship_rig("meridian", "heg_dark")
	var heg_fx: FX = heg_rig["fx"]
	heg_fx.death("heg_dark", "dark")
	heg_fx.step(0.80)
	var heg_vent := heg_fx.phys_root.find_child("fx_hulk_vent", true, false) if heg_fx.phys_root != null else null
	_check(heg_vent == null,
		"Meridian cruiser dark/hulk burn-out: DEATH._hulk() runs but spawns 0 fx_hulk_vent (found %s)" % str(heg_vent))
	await _teardown(heg_rig)

	# Sunward dark positive control: proves _hulk() actually executes and spawns fx_hulk_vent for venting
	# factions. Without this, the Meridian zero assertion above would be vacuous.
	var sun_rig := _warship_rig("sunward", "sun_dark")
	var sun_fx: FX = sun_rig["fx"]
	sun_fx.death("sun_dark", "dark")
	sun_fx.step(0.80)
	var sun_vent := sun_fx.phys_root.find_child("fx_hulk_vent", true, false) if sun_fx.phys_root != null else null
	_check(sun_vent != null and is_instance_valid(sun_vent),
		"Sunward cruiser dark control: DEATH._hulk() spawns fx_hulk_vent (positive control, got %s)" % str(sun_vent))
	await _teardown(sun_rig)


# (B) Per-asset flow_range_uv declared in DEATH_VFX.ASSETS and forwarded by bind_asset to the ShaderMaterial.
func _check_per_asset_flow_range() -> void:
	for asset_name: String in EXPECTED_FLOW:
		var expected: float = EXPECTED_FLOW[asset_name]
		_check(DEATH_VFX.has_asset(asset_name),
			"DEATH_VFX.ASSETS has %s" % asset_name)
		if not DEATH_VFX.has_asset(asset_name):
			continue
		var row: Dictionary = DEATH_VFX.spec(asset_name)
		_check(row.has("flow_range_uv"),
			"DEATH_VFX.ASSETS[%s] declares flow_range_uv" % asset_name)
		var declared := float(row.get("flow_range_uv", -1.0))
		_check(is_equal_approx(declared, expected),
			"DEATH_VFX.ASSETS[%s].flow_range_uv == %.3f (got %.4f)" % [asset_name, expected, declared])

		var fx := FX.new()
		root.add_child(fx)
		fx.manual = true
		fx.setup({"quality": "high"})
		# CORE._material routes through _bind_atlas -> DEATH_VFX.bind_asset for a Stage 2 asset,
		# so the per-asset flow_range_uv should already be on the ShaderMaterial after construction.
		var m := CORE._material(fx, asset_name)
		_check(m != null and m is ShaderMaterial,
			"%s: CORE._material builds a ShaderMaterial" % asset_name)
		if m != null:
			var on_mat := float(m.get_shader_parameter("flow_range_uv"))
			_check(is_equal_approx(on_mat, expected),
				"%s: ShaderMaterial.flow_range_uv == %.3f after bind_asset (got %.4f)" %
				[asset_name, expected, on_mat])
		# Release the FX instance's static caches before queue_free so the per-material shader
		# compile cache does not leak into the next asset's rig (Neon R1 nit).
		fx.release()
		fx.queue_free()
		await process_frame


# (C) CORE_FLIPBOOK carries the discrete-frame guard and no longer applies the soft_hi triple-tonemap greying crush.
func _check_core_flipbook_shader() -> void:
	var code: String = CORE.CORE_FLIPBOOK
	_check(code.contains("if (flow_range_uv <= 0.001)"),
		"CORE_FLIPBOOK has the discrete-nearest-frame guard (flow_range_uv <= 0.001)")
	_check(code.contains("floor(frame + 0.5)"),
		"CORE_FLIPBOOK samples the nearest baked cell in the discrete branch (floor(frame + 0.5))")
	_check(code.contains("blend = 0.0") or code.contains("blend=0.0"),
		"CORE_FLIPBOOK zeros inter-frame blending in the discrete branch (blend = 0.0)")
	_check(not code.contains("vec3 soft_hi ="),
		"CORE_FLIPBOOK no longer applies the soft_hi triple-tonemap greying crush")
	_check(not code.contains("soft_hi * knee"),
		"CORE_FLIPBOOK no longer mixes the soft_hi * knee greying result into baked_palette fireballs")


func _run() -> void:
	_check_core_flipbook_shader()
	await _check_per_asset_flow_range()
	await _check_dsmoke_gates()
	await _check_meridian_blast_no_split_gas()
	await _check_dark_hulk_vent_gate()
	FX.clear_static()
	print("DEATH_SMOKE_AAA %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(1 if failures else 0)
