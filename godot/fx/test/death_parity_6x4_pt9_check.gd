extends SceneTree
const GUARD := preload("res://tools/ci/check_guard.gd")
# Issue 4441 (Playtest 9 notes 003, 008 and 012). Six factions by four sizes, headless, on box stand-ins.
#   1. Every faction has its own row in the break-up table and its own death look, and every size parts into real pieces.
#   2. A small hull parts calmly in every faction: damped, close to where it died, and never on the torch or the roll.
#   3. A small Sunward or Glasswright hull throws its own painted scrap, every piece, with no stand-in and no warning.
#   4. Ryan's pick, wrecks: keep. A small wreck is still there after CLEAR_LIFE_S, solid, dark and below the ships. It goes
#      when its ship comes back or the battle ends. A big wreck that blocks its hex holds the battle plane.
#   5. A twin hull (the Prism I15_11's own layout: two spindles, two collars, crosswise seams) blasts and throws glass from
#      both of its hulls, evenly. A hull with one body is not a twin.
#   godot --headless --path godot --script res://fx/test/death_parity_6x4_pt9_check.gd
const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const BEATS := preload("res://fx/fx_death_beats.gd")
const BREAKUP := preload("res://fx/breakup_profile.gd")
const FACTIONS := ["sunward", "hullbreakers", "glasswrights", "eclipse", "chorus", "meridian"]
const BANDS := {"Frigate": 8.0, "Destroyer": 10.0, "Cruiser": 13.0, "Battleship": 17.0}
var failures := 0


func _init() -> void:
	GUARD.arm(self, "death_parity_6x4_pt9_check", 170.0)
	_run.call_deferred()


func _check(ok: bool, why: String) -> void:
	if not ok: failures += 1
	print(("  ok   " if ok else "  FAIL ") + why)


func _run() -> void:
	var world := Node3D.new()
	root.add_child(world)
	for faction: String in FACTIONS: await _faction(world, faction)
	await _twin(world)
	print("DEATH_PARITY_6X4 %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(1 if failures else 0)


func _fx(world: Node3D):
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "shake": 0.0, "seed": 4441, "death_story": "strain"})
	fx.kill_slowmo = false
	return fx


func _paint() -> StandardMaterial3D:
	var img := Image.create_empty(8, 8, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.6, 0.62, 0.66))
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = ImageTexture.create_from_image(img)
	return mat


# boxes: [centre, size] each. joints: where the crosswise seams are. The plating has a thickness, as a real escort's export does.
func _ship(world: Node3D, fx, id: String, faction: String, cls: String, at: Vector3, boxes: Array, joints: Array):
	var holder := Node3D.new()
	world.add_child(holder)
	holder.position = at
	var st := SurfaceTool.new()
	for row: Array in boxes:
		var box := BoxMesh.new()
		box.size = row[1]
		box.subdivide_width = 23
		box.subdivide_height = 2
		box.subdivide_depth = 5
		st.append_from(box, 0, Transform3D(Basis.IDENTITY, row[0]))
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.set_surface_override_material(0, _paint())
	holder.add_child(mi)
	var seams := joints.map(func(x: float) -> Dictionary: return {"p": [x, 0.0, 0.0], "n": [1.0, 0.0, 0.0]})
	holder.set_meta("voidsworn_destruct", {"version": 1, "interior_kit": 2, "wreck_skin_ratio": 0.012, "seams": seams, "interior_materials": [], "machines": []})
	fx.add_ship(id, holder, {"faction": faction, "cls": cls, "size": 1.0, "shielded": false})
	return fx.ship(id)


func _until(fx, ready: Callable, seconds: float) -> bool:
	var end: float = fx.now + seconds
	while not ready.call() and fx.now < end:
		fx.step(1.0 / 60.0)
		await process_frame
	return ready.call()


func _wreck(fx, id: String) -> Dictionary:
	for w: Dictionary in fx.dstate.get("wrecks", []):
		if w["id"] == id: return w
	return {}


func _faction(world: Node3D, faction: String) -> void:
	var fx = _fx(world)
	var row: Dictionary = BREAKUP.of(faction)
	_check(BREAKUP.TABLE.has(faction) and str(row.get("asset", "")) != "" and str(row.get("stagger", "")) != "", "%s: its own break-up row" % faction)
	var ships := {}
	for cls: String in BANDS:
		var l: float = BANDS[cls]
		var at := Vector3(0.0, 0.0, 40.0 * ships.size())
		var joints: Array = [0.6] if cls in ["Frigate", "Destroyer"] else [-0.2 * l, 0.2 * l]
		ships[cls] = _ship(world, fx, cls, faction, cls, at, [[Vector3.ZERO, Vector3(l, l * 0.15, l * 0.25)]], joints)
	var built := func() -> bool:
		return ships.values().all(func(s) -> bool: return (s.get_meta("cut_job", {}) as Dictionary).get("built", false))
	_check(await _until(fx, built, 60.0), "%s: every size has its cut ready" % faction)
	for cls: String in ships:
		var s = ships[cls]
		_check(not DEATH.dstyle(s).is_empty() or faction == "chorus", "%s %s: its own death look" % [faction, cls])
		_check(not DEATH.twin_hull(s), "%s %s: one body, not a twin hull" % [faction, cls])
		if s.death_big: fx.anchor_wreck(cls, s.root.global_position, 8.0)
		fx.death(cls, "blast")
	var scrap := {}
	var stand_ins := 0
	var watched := func() -> bool:
		for part in fx.find_children("*", "MeshInstance3D", true, false):
			if not part.has_meta("pilot_piece"): continue
			var from := ""
			for cls: String in ships:
				if part.global_position.distance_to(ships[cls].root.global_position) < 18.0: from = cls
			if part.has_meta("pilot_piece_fallback"): stand_ins += 1
			(scrap.get_or_add(from, {}) as Dictionary)[part.get_meta("pilot_piece")] = true
		return ships.keys().all(func(id: String) -> bool: return not _wreck(fx, id).is_empty())
	_check(await _until(fx, watched, 8.0), "%s: all four sizes part" % faction)
	for i in 12:   # the scrap leaves on the clock, a step or two after the split
		fx.step(1.0 / 60.0)
		watched.call()
	var smalls: Array = ships.keys().filter(func(id: String) -> bool: return not ships[id].death_big)
	_check(smalls == ["Frigate", "Destroyer"], "%s: the two escort sizes are the small deaths" % faction)
	for cls: String in ships:
		var s = ships[cls]
		var w := _wreck(fx, cls)
		_check(not w.is_empty() and (w["nodes"] as Array).size() >= 2 and w["fate"] == ("hulk" if s.death_big else "clear"),
			"%s %s: a wreck of real pieces, %s" % [faction, cls, "blocking" if s.death_big else "lying low"])
		if s.death_big: continue
		var arch := int(s.get_meta("death_arch", -1))
		_check(DEATH.calm_split(fx, s, faction == "chorus") and arch != BEATS.ARCH_TORCH and arch != BEATS.ARCH_ROLL
			and w["nodes"].all(func(nd) -> bool: return nd.has_meta("story_damp")), "%s %s: a calm, damped split (archetype %d)" % [faction, cls, arch])
		if faction in ["sunward", "glasswrights"]:
			_check((scrap.get(cls, {}) as Dictionary).size() == DEATH.PILOT._scrap_specs(DEATH.PILOT.death_key(s)).size(),
				"%s %s: every piece of its scrap flies (%d kinds)" % [faction, cls, (scrap.get(cls, {}) as Dictionary).size()])
	var warned: Array = Array(fx.notes).filter(func(n) -> bool: return str(n).begins_with("Pilot scrap"))
	_check(stand_ins == 0 and warned.is_empty(), "%s: no stand-in plate and no pilot scrap warning %s" % [faction, str(warned)])
	# long past the old 4.8 s end, and past the sink
	await _until(fx, func() -> bool: return smalls.all(func(id: String) -> bool:
		return fx.now > float(_wreck(fx, id)["t0"]) + BREAKUP.CLEAR_LIFE_S + BREAKUP.CLEAR_SINK_S + 0.5), 20.0)
	var kept: Array = []
	for cls: String in ships:
		var s = ships[cls]
		var w := _wreck(fx, cls)
		if w.is_empty():
			_check(false, "%s %s: its wreck is still on the field" % [faction, cls])
			continue
		var solid := true
		var low := -INF
		var far := 0.0
		for nd: Node3D in w["nodes"]:
			var off: Vector3 = nd.global_position - s.root.global_position
			low = maxf(low, off.y)
			far = maxf(far, Vector2(off.x, off.z).length())
			solid = solid and nd.is_visible_in_tree() and (nd.get_node("WreckHull") as MeshInstance3D).transparency == 0.0
		if s.death_big:
			_check(solid and low > -1.0 and not w.has("shade"), "%s %s: the blocking wreck holds the plane (%.2f)" % [faction, cls, low])
			continue
		kept.append_array(w["nodes"] + w["frags"])
		_check(solid and is_equal_approx(float(w.get("shade", 1.0)), BREAKUP.CLEAR_SHADE) and not (w["paint"] as Dictionary).is_empty()
			and low < -1.0 and w["laid"], "%s %s: still there, solid, dark and below the ships (%.2f)" % [faction, cls, low])
		_check(far < float(s.hull.L), "%s %s: its pieces rest within a hull length (%.2f of %.1f)" % [faction, cls, far, s.hull.L])
	fx.clear_wreck("Frigate")
	_check(_wreck(fx, "Frigate").is_empty() and not _wreck(fx, "Destroyer").is_empty(), "%s: a ship's return takes only its own wreck" % faction)
	for left: Node in fx.encounter_nodes(): left.free()   # the order battle.gd reset_encounter takes them in
	fx.reset_encounter()
	await process_frame
	_check((fx.dstate.get("wrecks", []) as Array).is_empty() and not kept.any(func(nd) -> bool: return is_instance_valid(nd)),
		"%s: the end of the battle takes every piece" % faction)
	fx.release()
	fx.queue_free()
	await process_frame


# The Prism's own measures as shares of its length: spindles 0.19 wide at 0.115 either side, collars at -0.2 and 0.16.
func _twin(world: Node3D) -> void:
	var l := 13.0
	var fx = _fx(world)
	var spindle := Vector3(l, l * 0.15, l * 0.17)
	var collar := Vector3(l * 0.04, l * 0.18, l * 0.12)
	var s = _ship(world, fx, "prism", "glasswrights", "Cruiser", Vector3.ZERO, [[Vector3(0, 0, -l * 0.115), spindle],
		[Vector3(0, 0, l * 0.115), spindle], [Vector3(-l * 0.2, 0, 0), collar], [Vector3(l * 0.16, 0, 0), collar]], [-0.3 * l, 0.28 * l])
	_check(DEATH.twin_hull(s), "the Prism's layout reads as a twin hull")
	await _until(fx, func() -> bool: return (s.get_meta("cut_job", {}) as Dictionary).get("built", false), 60.0)
	fx.surface_origins = []
	fx.death("prism", "blast")
	await _until(fx, func() -> bool: return not _wreck(fx, "prism").is_empty(), 8.0)
	var w := _wreck(fx, "prism")
	var glass := [0, 0]
	for part in fx.find_children("*", "MeshInstance3D", true, false):
		if part.has_meta("pilot_piece"): glass[int(part.get_parent().global_position.z > s.hull.c.z)] += 1
	_check(mini(glass[0], glass[1]) > 0 and absi(glass[0] - glass[1]) <= 1, "its glass leaves both hulls evenly (%d and %d)" % glass)
	var seats := [0, 0]
	for origin: Array in fx.surface_origins:
		if origin[1] == "death debris" and absf(origin[2].z - s.hull.c.z) > l * 0.02: seats[int(origin[2].z > s.hull.c.z)] += 1
	_check(mini(seats[0], seats[1]) > 0, "each spray starts on plating of its own hull (%d and %d)" % seats)
	var tl: DEATH.DeathTimeline = s.get_meta("death_timeline", null)
	var seen := {}
	var core := [0, 0]
	var late := [0, 0]
	var end: float = float(w["t0"]) + float(tl.sec_to) + 0.6
	while fx.now < end:
		fx.step(1.0 / 60.0)
		for card in fx.find_children("*", "MeshInstance3D", true, false):
			if not (card.has_meta("death_core_tier") or card.has_meta("death_vfx_role")): continue
			var born := float((card.material_override as ShaderMaterial).get_shader_parameter("born"))
			if born < float(w["t0"]) - 0.001 or seen.has([card, born]): continue
			seen[[card, born]] = true
			(core if born < float(w["t0"]) + float(tl.core_delay) + 0.05 else late)[int(card.global_position.z > s.hull.c.z)] += 1
		await process_frame
	_check(mini(core[0], core[1]) > 0, "the core blast lights both hulls (%d and %d cards)" % core)
	_check(mini(late[0], late[1]) > 0 and absi(late[0] - late[1]) <= 2, "later blasts are shared between both hulls (%d and %d cards)" % late)
	var most := 0
	for a: float in fx.flash_log:
		var near := 0
		for b: float in fx.flash_log: near += int(b >= a and b < a + 1.0)
		most = maxi(most, near)
	_check(most <= 3, "the second hull's blasts are soft cards: at most three counted flashes a second (%d)" % most)
	fx.release()
	fx.queue_free()
	await process_frame
