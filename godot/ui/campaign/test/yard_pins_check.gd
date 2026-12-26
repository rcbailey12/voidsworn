extends SceneTree
## Issue 4760 (Pack 2 F1a): where the Shipyard plan bay puts each gun's pins, leader and card. Nothing on screen uses it yet.
##   1. Mounts: a hand-built hull gives exact places, port above starboard, through a turned turret and a scaled hull.
##   2. Gun ids: a point named for another gun is not used. That gun gets an outline pin on its own side.
##   3. Cache: a fresh, a cached and a still-drawing picture carry the same pins, and nobody can edit the kept ones.
##   4. Layout: all 52 hulls at three bay sizes and two text sizes. No card meets a card, the ship's name, the ship or the edge,
##      and no leader touches another leader or another gun's card. The hardest hulls run again with their real mounts.
##   5. Bay off: the arc diagram's geometry is main's (8788f6507c) for every hull, and turning the bay on and off leaves it so.
##   6. None of it changes the run or the save.

const CheckGuard := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const Yard := preload("res://ui/campaign/shipyard_portrait.gd")
const Diagram := preload("res://ui/theme/shipyard_diagram.gd")
const ShipView := preload("res://render/ship_view.gd")
const StaticCaches := preload("res://render/static_caches.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")

const PIXELS := Vector2i(1024, 512)
const BAYS := [Vector2(1148, 972), Vector2(1021, 760), Vector2(705, 900)]
const SCALES := [1.0, 1.3]
## Real mounts read from the installed hull files on Dec 26 2026, for the hulls whose guns sit among each other.
const REAL := {
	"cathedral": {0: [[0.65, 0.15], [0.58, 0.14], [0.51, 0.13], [0.44, 0.13], [0.37, 0.12]], 1: [[0.65, 0.85], [0.58, 0.86], [0.51, 0.87], [0.44, 0.87], [0.37, 0.88]],
		2: [[0.92, 0.5]], 3: [[0.55, 0.38], [0.55, 0.37], [0.55, 0.63], [0.55, 0.62]]},
	"h_interdictor": {0: [[0.94, 0.5]], 1: [[0.87, 0.53], [0.87, 0.47]], 2: [[0.98, 0.3], [0.98, 0.7]]},
	"h_dominion": {0: [[0.65, 0.11], [0.64, 0.09]], 1: [[0.64, 0.91], [0.65, 0.89]], 2: [[0.96, 0.5]], 3: [[0.71, 0.34], [0.72, 0.35], [0.72, 0.65], [0.71, 0.66]]},
	"h_boss": {0: [[0.43, 0.14], [0.41, 0.13]], 1: [[0.41, 0.87], [0.43, 0.86]], 2: [[0.44, 0.51], [0.44, 0.49]], 3: [[0.95, 0.5]], 4: [[0.24, 0.51], [0.24, 0.49]]},
	"c_boss": {0: [[0.83, 0.21], [0.82, 0.18], [0.69, 0.2], [0.68, 0.16], [0.56, 0.18], [0.54, 0.15]], 1: [[0.82, 0.82], [0.83, 0.79], [0.68, 0.84], [0.54, 0.85]],
		2: [[0.62, 0.57], [0.62, 0.54], [0.62, 0.5], [0.62, 0.46], [0.62, 0.43]], 3: [[0.73, 0.48], [0.73, 0.52], [0.32, 0.52], [0.32, 0.48]]},
	"b_razor": {0: [[0.66, 0.06], [0.66, 0.94], [0.47, 0.13], [0.47, 0.9], [0.3, 0.22], [0.3, 0.8]], 1: [[0.92, 0.34]], 2: [[0.92, 0.67]]},
	"i_boss": {0: [[1.01, 0.32]], 1: [[1.01, 0.67]], 2: [[0.29, 0.5]], 3: [[0.52, 0.5]], 4: [[0.75, 0.5]]},
	"d_harvester": {0: [[0.76, 0.51], [0.76, 0.49]], 1: [[0.46, 0.51], [0.46, 0.49]], 2: [[0.91, 0.5]], 3: [[0.18, 0.51], [0.18, 0.49]]},
	"d_totality": {0: [[0.43, 0.32]], 1: [[0.43, 0.67]], 2: [[0.87, 0.4]], 3: [[0.87, 0.59]], 4: [[0.66, 0.5], [0.66, 0.49]]},
}

var C := Campaign.new()
var fails := 0
var done := []   # sections that ran to their end


## Counts the word pass, which the bay must skip.
class WordSpy extends Diagram:
	var words := 0

	func _draw_callouts(_lay: Dictionary, _stroke: float, _guns: Array) -> void:
		words += 1


func _init() -> void:
	CheckGuard.arm(self, "yard_pins_check")


func _initialize() -> void: _run.call_deferred()


func _run() -> void:
	var err := C.load_tables()
	if not err.is_empty(): printerr("FAIL " + err); quit(1); return
	C.fixed_clock = true
	C.seed_rng(4760)
	C.newRun("vex", "sunward")
	var ships := {}
	for tpl: String in C.HULLS: ships[tpl] = C.newShip(tpl)
	var before := JSON.stringify(C.RUN) + JSON.stringify(C.META)

	_check_mounts()
	_check_gun_ids(ships)
	_check_ship_view(C.derive(ships["h_dominion"])["weapons"])
	_check_cache(ships)
	_check_layouts(ships)
	_check_many_guns()
	await _check_bay_off(ships)

	check(JSON.stringify(C.RUN) + JSON.stringify(C.META) == before, "the run and the save are as they were")
	check(done == ["mounts", "ids", "view", "cache", "layouts", "many", "off"], "every section ran to its end %s" % [done])
	StaticCaches.clear_all()
	print("Yard pins 4760: " + ("PASS" if fails == 0 else "FAIL (%d)" % fails))
	quit(1 if fails > 0 else 0)


## A hull at twice its size and one unit forward, as ShipView fits one. Two muzzles hang under a turret turned a quarter left.
func _hand_hull() -> Node3D:
	var world := Node3D.new()
	var hull := Node3D.new()
	hull.scale = Vector3.ONE * 2.0
	hull.position = Vector3(1, 0, 0)
	world.add_child(hull)
	var turret := _point(hull, "turret_0", Vector3(-2, 1, -1))
	turret.rotation.y = PI / 2.0
	_point(turret, "hp_w3_turret_T_0", Vector3(0, 0, -1))
	_point(turret, "hp_w3_turret_T_1", Vector3(0.5, 0, -1))
	_point(hull, "hp_w0_battery_P_0", Vector3(1.5, 0.5, -2))
	_point(hull, "hp_w1_battery_S_0", Vector3(1.5, 0.5, 1))
	_point(hull, "hp_w2_lance_F_0", Vector3(5, 0, -0.5))
	_point(hull, "hp_eng_0", Vector3(-5, 0, 0))
	_point(hull, "hp_w2_lance_F", Vector3(3, 0, 0))   # no number: not a mount
	return world


func _point(parent: Node3D, label: String, at: Vector3) -> Node3D:
	var node := Node3D.new()
	node.name = label
	node.position = at
	parent.add_child(node)
	return node


## The places are worked out by hand from the tree above: center (2, 5, -1), 20 wide and 10 tall.
func _check_mounts() -> void:
	var want := {0: [Vector2(0.6, 0.2)], 1: [Vector2(0.6, 0.8)], 2: [Vector2(0.95, 0.5)], 3: [Vector2(0.15, 0.4), Vector2(0.15, 0.3)]}
	var world := _hand_hull()
	var hull := world.get_child(0) as Node3D
	for where in ["out of the tree", "in the tree"]:
		if where == "in the tree": root.add_child(world)
		var got := Yard.pins_of(hull, Vector3(2, 5, -1), 20.0, 0.5)
		check(got.size() == 4, "%s: four guns have mounts (%s)" % [where, got])
		for slot: int in want:
			check(_same(got.get(slot, []), want[slot]), "%s: slot %d is at %s (%s)" % [where, slot, want[slot], got.get(slot)])
	var square := Yard.pins_of(hull, Vector3(2, 5, -1), 20.0, 1.0)
	check(_same(square[0], [Vector2(0.6, 0.35)]), "a square picture is as tall as it is wide (%s)" % [square[0]])
	world.free()
	done.append("mounts")


func _check_gun_ids(ships: Dictionary) -> void:
	var world := _hand_hull()
	var hull := world.get_child(0) as Node3D
	var guns := [{"id": "battery", "arc": "P"}, {"id": "scatter", "arc": "S"}, {"id": "lance", "arc": "F"}, {"id": "turret", "arc": "T"}, {"id": "flak", "arc": "T"}]
	var got := Yard.pins_of(hull, Vector3(2, 5, -1), 20.0, 0.5, guns)
	var outline := Yard.pins_of(null, Vector3.ZERO, 1.0, 0.5, guns)
	check(_same(got[0], [Vector2(0.6, 0.2)]) and got[3].size() == 2, "guns that match keep their mounts")
	check(not _same(got[1], [Vector2(0.6, 0.8)]) and got[1] == outline[1] and got[1][0].y > 0.5, "a scatter gun does not take a battery's mount (%s)" % [got[1]])
	check(got.size() == 5 and got[4].size() == 1, "a gun added after the hull was built still has a pin")
	# The Hulk variant wears the plain Hulk, whose first two mounts are turrets. It carries scatter guns there.
	var variant: Array = C.derive(ships["c_hulk_g"])["weapons"]
	var plain: Array = C.derive(ships["c_hulk"])["weapons"]
	var hulk := Node3D.new()
	for i in 2: _point(hulk, "hp_w%d_%s_T_0" % [i, plain[i]["id"]], Vector3(3 - i * 5, 0, 0))
	check(Yard.pins_of(hulk, Vector3.ZERO, 20.0, 0.5, plain)[0][0].is_equal_approx(Vector2(0.65, 0.5)), "the plain hull keeps its mounts")
	var pins := Yard.pins_of(hulk, Vector3.ZERO, 20.0, 0.5, variant)
	check(pins[0][0].y < 0.5 and pins[1][0].y > 0.5 and pins.size() == 3, "the variant's port gun is above its starboard gun (%s)" % [pins])
	hulk.free()
	world.free()
	done.append("ids")


## The same reading on a real ShipView, which scales, centers and lifts the hull it loads.
func _check_ship_view(guns: Array) -> void:
	var model := Node3D.new()
	var shape := BoxMesh.new()
	shape.size = Vector3(10.0, 2.0, 3.0)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, shape.get_mesh_arrays())
	var part := MeshInstance3D.new()
	part.mesh = mesh
	part.position = Vector3(4, 1, 2)   # off its own origin, so the centering counts
	model.add_child(part)
	_point(model, "hp_w0_hturbo_P_0", Vector3(6, 1, 0.5))
	_point(model, "hp_w1_hturbo_S_0", Vector3(6, 1, 3.5))
	_point(model, "hp_w2_ion_F_0", Vector3(9, 1, 2))
	for node in model.get_children(): node.owner = model
	var packed := PackedScene.new()
	var path := "user://yard_pins_4760.scn"
	check(packed.pack(model) == OK and ResourceSaver.save(packed, path) == OK, "hull fixture")
	model.free()
	var manifest := ShipView.manifest()
	var saved := manifest.duplicate(true)
	manifest.clear()
	manifest["ships"] = {"h_dominion": {"res": path, "src": "yard pins fixture"}}
	var view := ShipView.new()
	root.add_child(view)
	view.setup({"id": "pins", "fac": "meridian", "cls": "Battleship", "tpl": "h_dominion", "facing": 0}, Vector3.ZERO)
	var got := Yard.pins_of(view.hull, view.visual_position(), view.L * 1.03, 0.5, guns)
	check(view.hull_res == path, "ShipView shows the fixture")
	for row in [[0, Vector2(0.69417, 0.20874)], [1, Vector2(0.69417, 0.79126)], [2, Vector2(0.98544, 0.5)]]:
		check(got[row[0]].size() == 1 and got[row[0]][0].distance_to(row[1]) < 0.001, "ShipView slot %d is at %s (%s)" % [row[0], row[1], got[row[0]]])
	view.free()
	manifest.clear()
	manifest.merge(saved)
	DirAccess.remove_absolute(path)
	done.append("view")


func _check_cache(ships: Dictionary) -> void:
	Yard.clear_static()
	var bare := 0
	for tpl: String in ships:
		var guns: Array = C.derive(ships[tpl])["weapons"]
		var pins: Dictionary = Yard.make_topdown(root, C, ships[tpl], PIXELS)["pins"]
		for i in guns.size():
			var at: Vector2 = pins[i][0] if pins.has(i) else Vector2(-1, -1)
			var arc := str(guns[i]["arc"])
			if not Rect2(0, 0, 1, 1).has_point(at) or (arc == "P" and at.y >= 0.5) or (arc == "S" and at.y <= 0.5) or (arc == "F" and at.x <= 0.5): bare += 1
	check(ships.size() == 52 and bare == 0, "every gun of all 52 hulls has a pin on its own side with no picture (%d do not)" % bare)

	var ship: Dictionary = ships["penitent"]
	var code := str(Yard._resolve_code(C, ship)["code"])
	var key := Yard.cache_key("topdown", "penitent", code, PIXELS)
	var world := _hand_hull()
	var guns: Array = C.derive(ship)["weapons"]
	var mounts := Yard.pins_of(world.get_child(0) as Node3D, Vector3(2, 5, -1), 20.0, 0.5, guns)
	world.free()
	for stage in ["outline", "mounts"]:
		Yard.clear_static()
		if stage == "mounts": Yard._pins[key] = mounts.duplicate(true)
		var fresh: Dictionary = Yard.make_topdown(root, C, ship, PIXELS)
		var want: Dictionary = fresh["pins"].duplicate(true)
		check(fresh["texture"] == null and want.size() == 3 and (stage == "outline" or want == mounts), stage + ": the first visit has every pin")
		var vp := SubViewport.new()
		root.add_child(vp)
		Yard._schedule_snapshot(key, vp, {"code": code, "installed": true, "texture": vp.get_texture(), "viewport": vp, "cached": false, "pins": fresh["pins"]})
		var drawing: Dictionary = Yard.make_topdown(root, C, ship, PIXELS)
		check(drawing["viewport"] == vp and drawing.get("pins") == want, stage + ": a picture still being drawn has the same pins")
		Yard._pending_snapshots.clear()
		vp.free()
		Yard.put_cached(key, ImageTexture.create_from_image(Image.create_empty(4, 4, false, Image.FORMAT_RGBA8)))
		var again: Dictionary = Yard.make_topdown(root, C, ship, PIXELS)
		check(bool(again.get("cached", false)) and again.get("pins") == want, stage + ": the second visit has the same pins")
		check(Yard._reuse_cached_or_pending(key, code).get("pins") == want, stage + ": so does the cache itself")
		again.get("pins", {}).clear()
		check(Yard.make_topdown(root, C, ship, PIXELS).get("pins") == want, stage + ": clearing one visit's pins leaves the kept ones")
	var other := ImageTexture.create_from_image(Image.create_empty(4, 4, false, Image.FORMAT_RGBA8))
	Yard.put_cached("another", other, 1)
	check(not Yard._pins.has(key), "a picture dropped from the cache takes its pins with it")
	Yard.make_topdown(root, C, ship, PIXELS)
	Yard.clear_static()
	check(Yard._pins.is_empty(), "closing clears the pins")
	done.append("cache")


func _check_layouts(ships: Dictionary) -> void:
	var bad := {}
	var n := 0
	for tpl: String in ships:
		var guns: Array = C.derive(ships[tpl])["weapons"]
		var sets := [{}]
		if REAL.has(tpl):
			var mounts := {}
			for slot: int in REAL[tpl]: mounts[slot] = REAL[tpl][slot].map(func(p: Array) -> Vector2: return Vector2(p[0], p[1]))
			sets.append(mounts)
		for size: Vector2 in BAYS:
			for k: float in SCALES:
				for pins: Dictionary in sets:
					n += 1
					var box := Rect2(Vector2(345, 93), size)
					var ship := Diagram.bay_ship(size, guns.any(func(g: Dictionary) -> bool: return not str(g["arc"]) in ["P", "S"]), k)
					ship.position += box.position
					var fault := _fault(guns, pins, box, ship, k)
					if not fault.is_empty(): bad["%s %s @%.1f%s" % [tpl, size, k, "" if pins.is_empty() else " real"]] = fault
	check(n == (52 + REAL.size()) * 6 and bad.is_empty(), "%d layouts are clear (%d are not: %s)" % [n, bad.size(), str(bad).left(600)])
	done.append("layouts")


## The first thing wrong with one layout, or "".
func _fault(guns: Array, pins: Dictionary, box: Rect2, ship: Rect2, k: float) -> String:
	var rows := Diagram.pin_layout(guns, pins, box, ship, k)
	if rows.size() != guns.size() or rows != Diagram.pin_layout(guns, pins, box, ship, k): return "not one steady row a gun"
	var title := Diagram.title_rect(box, k)
	for i in rows.size():
		var card: Rect2 = rows[i]["card"]
		var line: PackedVector2Array = rows[i]["leader"]
		var short: bool = rows[i]["short"]
		if rows[i]["slot"] != i or card.size != Vector2(Kit.px(296.0, k), Kit.px(52.0 if short else 112.0, k)): return "gun %d has the wrong card %s" % [i, card]
		if not box.encloses(card): return "card %d leaves the bay" % i
		if card.intersects(title): return "card %d meets the ship's name" % i
		if card.intersects(ship): return "card %d meets the ship" % i
		var arc := str(guns[i]["arc"])
		if (arc == "P" and card.end.y > ship.position.y) or (arc == "S" and card.position.y < ship.end.y): return "card %d is not on its own edge" % i
		if not arc in ["P", "S"] and card.get_center().x <= ship.get_center().x: return "card %d is not on the right" % i
		if not card.grow(0.5).has_point(line[0]): return "leader %d does not start on its card" % i
		if rows[i]["pins"].size() != (pins[i].size() if pins.has(i) else 1): return "gun %d lost a pin" % i
		for p: Vector2 in rows[i]["pins"]:
			if not p in line: return "leader %d misses the mount at %s" % [i, p]
			if rows.any(func(o: Dictionary) -> bool: return o["card"].has_point(p)): return "mount %s is under a card" % p
		for part in _parts(line):
			if not box.encloses(part) or part.intersects(title): return "leader %d leaves the bay or meets the ship's name" % i
			for j in rows.size():
				if j == i: continue
				if part.intersects(rows[j]["card"]): return "leader %d runs under card %d" % [i, j]
				if _parts(rows[j]["leader"]).any(func(o: Rect2) -> bool: return part.intersects(o)): return "leaders %d and %d cross" % [i, j]
	for i in rows.size():
		for j in i:
			if rows[i]["card"].intersects(rows[j]["card"]): return "cards %d and %d meet" % [j, i]
	return ""


## Leaders run level or upright, so each part is a thin box, and two boxes that meet are a crossing or a touch.
func _parts(line: PackedVector2Array) -> Array:
	var out := []
	for i in line.size() - 1:
		out.append(Rect2(line[i], line[i + 1] - line[i]).abs().grow(0.4))
		if line[i].x != line[i + 1].x and line[i].y != line[i + 1].y: check(false, "a leader runs at a slant %s" % [line])
	return out


## No hull has two port guns today. Two stand full beside the name, and a third turns them all short.
func _check_many_guns() -> void:
	var box := Rect2(Vector2.ZERO, BAYS[0])
	var ship := Diagram.bay_ship(box.size, true, 1.0)
	for n in [2, 3]:
		for arc in ["P", "S"]:
			var guns := range(n).map(func(_i: int) -> Dictionary: return {"id": "battery", "arc": arc}) + [{"id": "lance", "arc": "F"}]
			var rows := Diagram.pin_layout(guns, {}, box, ship, 1.0)
			var fault := _fault(guns, {}, box, ship, 1.0)
			check(fault.is_empty(), "%d %s guns are clear (%s)" % [n, arc, fault])
			check(rows.slice(0, n).all(func(g: Dictionary) -> bool: return g["short"] == (n == 3)) and not rows[n]["short"], "%d %s guns: cards are %s" % [n, arc, "short" if n == 3 else "full"])
	check(Diagram.pin_layout([], {}, box, ship, 1.0).is_empty(), "no guns, no cards")
	done.append("many")


func _check_bay_off(ships: Dictionary) -> void:
	var same := 0
	var bay_ok := 0
	var spy := WordSpy.new()
	check(not spy.bay, "the bay is off until a screen turns it on")
	root.add_child(spy)
	for tpl: String in ships:
		var d := C.derive(ships[tpl])
		for size: Vector2 in BAYS + [Vector2(440, 250)]:
			for k: float in SCALES:
				spy.size = size
				spy.configure(C, ships[tpl], d, k)
				var off := spy.get_diagram_geometry()
				spy.bay = true
				var on := spy.get_diagram_geometry()
				spy.bay = false
				if _is_mains(off, spy, size, k) and spy.get_diagram_geometry() == off: same += 1
				var wide: Vector2 = on["ship_draw_size"]
				if absf(on["center"].x - size.x * 0.36) < 0.01 and wide.x <= minf(size.x * 0.66, Kit.px(760.0, k)) + 0.01 and is_equal_approx(wide.y * 2.0, wide.x) and wide.x > off["ship_draw_size"].x * 2.0: bay_ok += 1
	check(same == 52 * 8, "bay off: main's geometry for every hull and size (%d of %d)" % [same, 52 * 8])
	check(bay_ok == 52 * 8, "bay on: the ship is big and stands at 0.36 of the width (%d of %d)" % [bay_ok, 52 * 8])
	await process_frame
	await process_frame
	var words := spy.words
	spy.bay = true
	await process_frame
	await process_frame
	check(words > 0 and spy.words == words, "bay off draws the words, bay on does not (%d, then %d)" % [words, spy.words])
	spy.queue_free()
	done.append("off")


## The sums of _compute_layout and _compute_ship_box as they stand on main at 8788f6507c. Change them only with the bench's look.
func _is_mains(got: Dictionary, diagram: Diagram, size: Vector2, k: float) -> bool:
	var left := float(Kit.px(28.0, k))
	var wide := maxf(60.0, size.x - left - minf(size.x * 0.34, float(Kit.px(154.0, k))))
	var tall := maxf(60.0, size.y - float(Kit.px(12.0, k)) - float(Kit.px(14.0, k)))
	var reach := minf(tall * 0.49, wide * 0.49)
	var hexes := 2
	for w: Dictionary in diagram._weapons: hexes = maxi(hexes, int(w["max_range"]))
	var hex := reach / float(hexes)
	var ship := clampf(reach * (0.58 if diagram._is_two_hex else 0.54), float(Kit.px(54.0, k)), float(Kit.px(70.0, k)))
	for w: Dictionary in diagram._weapons:
		if w["all_round"]: ship = minf(ship, maxf(float(Kit.px(48.0, k)), float(w["max_range"]) * hex * 1.88))
	var rings: Array = got["rings"]
	return got.keys() == ["center", "max_hex", "px_per_hex", "key_ranges", "rings", "weapons", "overlaps", "ship_draw_size", "nominal_two_hex", "shield_ring_authored"] \
		and got["center"].is_equal_approx(Vector2(left + wide * 0.52, float(Kit.px(12.0, k)) + tall * 0.5)) and got["max_hex"] == hexes \
		and is_equal_approx(got["px_per_hex"], hex) and got["ship_draw_size"].is_equal_approx(Vector2(ship, ship * 0.5)) \
		and rings.size() == hexes and is_equal_approx(rings[-1]["radius_px"], reach) \
		and got["weapons"].all(func(w: Dictionary) -> bool: return is_equal_approx(w["radius_px"], float(w["max_range"]) * hex))


func _same(got: Array, want: Array) -> bool:
	return got.size() == want.size() and range(want.size()).all(func(i: int) -> bool: return got[i].is_equal_approx(want[i]))


func check(ok: bool, what: String) -> void:
	if ok:
		print("  ok " + what)
	else:
		fails += 1
		printerr("FAIL " + what)
