extends SceneTree

const LOOK := preload("res://fx/faction_look.gd")
const GUARD = preload("res://tools/ci/check_guard.gd")
# R398 (issue 1394). Ryan picked option B for the acid (melt) death on Nov 21 2026: "B but why is there smoke and haze?",
# then "No vapour. The whole hull shouldn't glow green either. Just specific affected areas". A box cruiser and a box
# frigate (Hegemony, and an Eclipse cruiser, whose own death is the violet peel) are hit by acid at one recorded spot and
# killed with cause "melt". Each must:
#   - die in the acid's look whatever its faction (death style "melt", no Eclipse peel, no strain crack, no tear overlay);
#   - glow only where the acid hit: every mesh carries the MELT_GLOW overlay, its first spot is the acid hit, and its
#     radius is a small part of the hull (not the whole hull);
#   - draw no smoke, haze or vapour (no "cool", "vent" or "impact" picture);
#   - still play the faction's own cook-off flash as it breaks, in the faction's colours, never a green one (Ryan, Nov 22
#     5:39 AM CT: "it might still be good to have the faction specific explosion when it breaks off").
# One Navy cruiser killed by a plain blast is the control for them all: it must draw smoke and a flash, so the probe can
# see them.
const FX := preload("res://fx/fx.gd")
const SH := preload("res://fx/fx_shaders.gd")
const DEATH := preload("res://fx/fx_death.gd")
const HAZE := ["cool", "vent", "impact", "split_gas"]
const POOLS := preload("res://fx/fx_pool.gd")
const ACID_SPARK := Vector3(0.55, 0.65, 0.12)


# Neon on PR 1646: records every streak's colour as the pool flushes it, so a green cook-off spark is seen.
class SpyPool extends POOLS.Pool:
	var cols: Array = []
	func flush() -> void:
		var rec: int = POOLS.STRIDE * vpp
		for r in n_pending:
			cols.append(Vector3(pending[r * rec + 12], pending[r * rec + 13], pending[r * rec + 14]))
		super.flush()
var failures := 0


func _init() -> void:
	GUARD.arm(self, "melt_death_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func check(ok: bool, why: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + why)
	if not ok:
		failures += 1
		push_error(why)


func _run() -> void:
	# Issue 4579: Meridian warships now gate death smoke to zero through DEATH.dsmoke (arc discharge in vacuum).
	# The non-melt smoke control switches to Hullbreakers so the "plain blast still draws faction smoke" claim
	# stays provable; LOOK.smoke("meridian") stays >0.0 for hits and strike craft, just not for warship deaths.
	var b := await _kill("hullbreakers", "Cruiser", "blast")
	print("MELT control blast %s" % JSON.stringify(b))
	check(LOOK.smoke("hullbreakers") > 0.0 and int(b["haze"]) > 0, "control: a plain blast death draws its faction's smoke (%d)" % b["haze"])
	check(int(b["flash"]) > 0, "control: a plain blast death draws its flash (%d)" % b["flash"])
	check(b["style"] != "melt" and b["overlay"] != "melt", "control: a blast death keeps its own look")
	for c in [["meridian", "Cruiser"], ["eclipse", "Cruiser"], ["meridian", "Frigate"], ["hullbreakers", "Frigate"], ["sunward", "Cruiser"]]:
		var tag := "%s %s" % c
		var m := await _kill(c[0], c[1], "melt")
		print("MELT %s melt %s" % [tag, JSON.stringify(m)])
		check(m["style"] == "melt", "%s: dies in the acid's look (style %s)" % [tag, m["style"]])
		check(not m["strain"], "%s: no strain crack" % tag)
		check(m["overlay"] == "melt" and m["overlay_all"], "%s: every mesh glows with the melt overlay, no tear (%s)" % [tag, m["overlay"]])
		check(m["spot_err"] < 0.01, "%s: the glow sits on the acid hit (off by %.3f)" % [tag, m["spot_err"]])
		check(m["radius_L"] > 0.0 and m["radius_L"] <= 0.3, "%s: only the hit area glows (radius %.2f of the length)" % [tag, m["radius_L"]])
		if c[0] == "eclipse":
			check(m["violet_overlay"] and m["violet_rim"], "%s: acid spots and wreck heat use the Eclipse palette" % tag)
		check(int(m["haze"]) == 0, "%s: no smoke, haze or vapour (%d pictures; the control drew %d)" % [tag, m["haze"], b["haze"]])
		check(int(m["flash"]) > 0, "%s: the faction's own cook-off flash still plays as it breaks (%d; the control drew %d)" % [tag, m["flash"], b["flash"]])
		check(int(m["sooty_flash"]) == 0, "%s: the cook-off flashes carry no soot of their own (%d sooty; the control drew %d)" % [tag, m["sooty_flash"], b["sooty_flash"]])
		check(int(m["green_spark"]) == 0, "%s: no acid-green cook-off sparks (%d)" % [tag, m["green_spark"]])
		check(int(m["green_light"]) == 0, "%s: the cook-off lights the hulls in the faction's colours, never acid green (%d green light frames)" % [tag, m["green_light"]])
		check(int(m["green_flash"]) == 0, "%s: the cook-off is in the faction's colours, never the acid green (%d green)" % [tag, m["green_flash"]])
	var navy := await _kill("meridian", "Cruiser", "melt")
	check(int(navy["arcs"]) >= 2, "a Navy cruiser killed by acid still throws its blue-white arcs across the break as it parts (%d bolts drawn)" % navy["arcs"])
	var late := await _kill("meridian", "Cruiser", "melt", 20.0)
	check(late["spot_err"] < 0.01, "an acid burn tick kill 20 s after the volley still glows on the acid hit, not the later hit (off by %.3f)" % late["spot_err"])
	var capital_acid := await _kill("eclipse", "Dreadnought", "melt")
	check(capital_acid["haze"] == 0 and capital_acid["flash"] > 0 and capital_acid["sooty_flash"] == 0,
		"an acid-killed Eclipse capital keeps its flash but has no split gas or soot")
	var capital_blast := await _kill("eclipse", "Dreadnought", "blast")
	check(capital_blast["split_gas"] == 0 and capital_blast["flash"] > 0,
		"a blast-killed Eclipse capital gives its brief core flash without gas")
	var glass := await _kill("glasswrights", "Dreadnought", "blast")
	check(glass["haze"] == 0 and glass["split_gas"] == 0 and glass["flash"] > 0,
		"a Glasswright capital flashes its stored light without smoke")
	var flesh := await _kill("chorus", "Dreadnought", "melt")
	check(flesh["haze"] == 0 and flesh["flash"] == 0, "a Chorus acid death keeps its rupture, with no split gas or metal core")
	var spots := await _acid_volley()
	check(spots >= 1, "a spine volley's hull hits are kept as the target's acid spots (%d)" % spots)
	print("MELT_DEATH %s, %d failures" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(1 if failures else 0)


func _kill(faction: String, cls: String, cause: String, acid_age := 0.0) -> Dictionary:
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.position = Vector3(0, 30, 40)
	cam.look_at(Vector3.ZERO)
	var holder := Node3D.new()
	world.add_child(holder)
	for k in 2:
		var mi := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(10, 4, 6)
		box.subdivide_width = 9
		box.subdivide_height = 3
		box.subdivide_depth = 5
		mi.mesh = box
		mi.position = Vector3(-5.0 + 10.0 * k, 0, 0)
		mi.set_surface_override_material(0, StandardMaterial3D.new())
		holder.add_child(mi)
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "camera": cam, "shake": 0.0})
	var quad := PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3.UP, Vector3.ONE])
	var spy := SpyPool.new(4096, StandardMaterial3D.new(), world, "spy_stk", [quad, PackedVector3Array(), PackedInt32Array([0, 1, 2, 2, 1, 3])])
	fx.pools["stk"] = spy
	fx.add_ship("k", holder, {"faction": faction, "cls": cls, "size": 1.0})
	var s = fx.ship("k")
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 60000:
		fx.step(1.0 / 60.0)
		await process_frame
		if (s.get_meta("cut_job", {}) as Dictionary).get("built", false): break
	# the acid hit, recorded the way fx_weapons records one, on the bow's flank
	var spot := Vector3(s.hull.box.position.x + s.hull.L * 0.8, s.hull.c.y, s.hull.box.end.z)
	if cause == "melt": s.set_meta("acid_spots", [[spot, fx.now - acid_age]])
	# a later non-acid hit on the other flank: a fresh acid hit wins over it, and so does a stale one (an acid tick kill)
	s.set_meta("last_hit", [Vector3(s.hull.box.position.x + s.hull.L * 0.2, s.hull.c.y, s.hull.box.position.z), Vector3.FORWARD, fx.now])
	var before := {}
	for n in _pics(world): before[n.get_instance_id()] = float((n as MeshInstance3D).material_override.get_shader_parameter("born")) if (n as MeshInstance3D).material_override is ShaderMaterial else 0.0
	fx.death("k", cause)
	var style := DEATH.dstyle(s)
	var rim: Color = style.get("rim", Color.BLACK)
	var res := {"style": str(style.get("style", "")), "strain": s.has_meta("death_strain"), "overlay": "none", "overlay_all": true,
		"spot_err": INF, "radius_L": 0.0, "haze": 0, "hard": 0, "flash": 0, "green_flash": 0, "green_light": 0, "green_spark": 0,
		"sooty_flash": 0, "split_gas": 0, "violet_gas": true, "violet_overlay": true, "violet_rim": rim.b > maxf(rim.r, rim.g)}
	var first := true
	for mm in s.meshes:
		var ov = (mm as MeshInstance3D).material_overlay
		var kind := "none"
		if ov is ShaderMaterial and (ov as ShaderMaterial).shader != null:
			var code: String = (ov as ShaderMaterial).shader.code
			kind = "melt" if code.contains("uniform vec4 spots[6]") else ("tear" if code.contains("uniform vec2 open_a") else "other")
			if kind == "melt":
				for param in ["hot", "deep"]:
					var rgb = ov.get_shader_parameter(param)
					res["violet_overlay"] = res["violet_overlay"] and rgb is Vector3 and rgb.z > maxf(rgb.x, rgb.y)
			if kind == "melt" and first:
				var sp: PackedVector4Array = ov.get_shader_parameter("spots")
				if sp.size() > 0 and int(ov.get_shader_parameter("n_spots")) > 0:
					res["spot_err"] = Vector3(sp[0].x, sp[0].y, sp[0].z).distance_to(spot)
					res["radius_L"] = sp[0].w / s.hull.L
				first = false
		if res["overlay"] == "none": res["overlay"] = kind
		elif res["overlay"] != kind: res["overlay_all"] = false
		if kind != "melt": res["overlay_all"] = false
	var seen := {}
	for i in 5 * 60:
		fx.step(1.0 / 60.0)
		await process_frame
		for e in fx._lev:
			var lc: Color = e[4]
			for g in [Vector3(0.55, 0.65, 0.12), Vector3(0.70, 0.85, 0.45), Vector3(0.45, 0.62, 0.10)]:
				if Vector3(lc.r, lc.g, lc.b).distance_to(g) < 0.03: res["green_light"] += 1
		for n in _pics(world):
			var mi := n as MeshInstance3D
			if not mi.visible or not (mi.material_override is ShaderMaterial): continue
			var born := float(mi.material_override.get_shader_parameter("born"))
			var key := "%d|%.4f" % [mi.get_instance_id(), born]
			if seen.has(key) or (before.has(mi.get_instance_id()) and is_equal_approx(float(before[mi.get_instance_id()]), born)): continue
			seen[key] = true
			var kind := str(mi.get_meta("fx_picture_kind", ""))
			if kind in HAZE or kind == "gas":
				res["haze"] += 1
			if kind == "split_gas":
				res["split_gas"] += 1
				var col: Vector3 = mi.material_override.get_shader_parameter("colour_sheath")
				res["violet_gas"] = res["violet_gas"] and col.z > maxf(col.x, col.y)
			if kind == "flash" or mi.has_meta("death_core_tier"):
				res["flash"] += 1
				# The heavy-hit core (R546) has no fac_smoke uniform: no faction soot of its own.
				var fs = mi.material_override.get_shader_parameter("soot" if kind == "core" else "fac_smoke")
				if fs != null and float(fs) > 0.02: res["sooty_flash"] += 1
				var ff = mi.material_override.get_shader_parameter("fac_fire")
				if ff is Color and (ff as Color).a > 0.5 and Vector3(ff.r, ff.g, ff.b).distance_to(Vector3(0.80, 0.95, 0.55)) < 0.05: res["green_flash"] += 1
			var sf = mi.material_override.get_shader_parameter("soft_flash") if kind == "flash" or mi.has_meta("death_core_tier") else null
			if sf != null and float(sf) < 0.5: res["hard"] += 1
	res["arcs"] = (s.get_meta("death_arcs", []) as Array).size()  # bolts actually drawn, not just the empty list _arcs sets up
	for c in spy.cols:
		if (c as Vector3).distance_to(ACID_SPARK) < 0.03: res["green_spark"] += 1
	world.queue_free()
	await process_frame
	return res


# fx_weapons keeps each bio hull hit (spine, tendril, spore bomb) on its target as "acid_spots", in the hull's frame.
func _acid_volley() -> int:
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.position = Vector3(0, 40, 60)
	cam.look_at(Vector3.ZERO)
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "camera": cam, "shake": 0.0})
	for id in ["A", "T"]:
		var holder := Node3D.new()
		world.add_child(holder)
		holder.position = Vector3(-30 if id == "A" else 30, 0, 0)
		var mi := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(12, 4, 6)
		mi.mesh = box
		mi.set_surface_override_material(0, StandardMaterial3D.new())
		holder.add_child(mi)
		fx.add_ship(id, holder, {"faction": "chorus" if id == "A" else "meridian", "cls": "Cruiser", "size": 1.0})
	fx.volley("A", "bio", "T", {"weapon_id": "bioplasma", "shots": [true, true], "hits": [{"shield": 0, "hull": 1}, {"shield": 0, "hull": 1}]})
	for i in 4 * 60:
		fx.step(1.0 / 60.0)
		await process_frame
	var t = fx.ship("T")
	var n: int = (t.get_meta("acid_spots", []) as Array).size()
	for sp in t.get_meta("acid_spots", []):
		var box: AABB = t.hull.box.grow(t.hull.L * 0.2)
		check(box.has_point(sp[0]), "an acid spot lies on the target's hull (%s)" % str(sp[0]))
	world.queue_free()
	await process_frame
	return n


func _pics(n: Node) -> Array:
	var out := []
	for c in n.find_children("*", "MeshInstance3D", true, false):
		if c.has_meta("fx_picture_kind"): out.append(c)
	return out
