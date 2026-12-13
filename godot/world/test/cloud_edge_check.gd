extends SceneTree
# Issue 1263: storm and nebula clouds must never end in a straight line. The cloud footprint texture (_mask: r the
# round field, g the edge feather) has to reach zero smoothly inside the texture on all four sides, with room for the
# shader's warp. Scans every texel row and column of a one-hex cloud, a dense storm block and a long nebula strip, in
# the storm and the nebula feather, and fails on any texel-to-texel drop in the faint outer band larger than a soft
# fade allows where it meets zero, or any non-zero edge texel (the shader's warp samples past the edge, where the clamp repeats it).

const GUARD := preload("res://tools/ci/check_guard.gd")
const WL := preload("res://world/world_living.gd")
const API := preload("res://rules/battle_api.gd")
const HIN := 8.660254
const FAINT := 0.0001    # the edge: one side of a texel pair is zero
const MAX_STEP := 0.01   # a soft fade arrives at zero flat; the old cut dropped 0.1 (one hex) to 0.27 (a hex row) to zero

var failures := 0


func _init() -> void:
	GUARD.arm(self, "cloud_edge_check")
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		print("FAIL: ", message)


func _hex(i: int, j: int) -> Vector3:
	# Neighbours sit 2 * HIN apart at multiples of 60 degrees, as in _mask's shared-edge test.
	return Vector3(i * 2.0 * HIN + j * HIN, 0.0, j * 2.0 * HIN * 0.8660254)


func _patches() -> Dictionary:
	var block: Array = []
	for j in 4:
		for i in 5:
			block.append(_hex(i - j / 2, j))
	var strip: Array = []
	for i in 7:
		strip.append(_hex(i, i % 2))
	return {"one hex": [Vector3.ZERO], "dense block": block, "strip": strip}


func _scan(name: String, img: Image) -> void:
	var w := img.get_width()
	var h := img.get_height()
	# Past the texture the shader clamps to its edge texels, so the outer two (the filter texel and its neighbour) are zero.
	var border := 2
	var worst := [0.0, 0.0]
	var border_bad := 0.0
	for channel in 2:
		for z in h:
			for x in w:
				var v := _at(img, x, z, channel)
				if x < border or z < border or x >= w - border or z >= h - border:
					border_bad = maxf(border_bad, v)
				for n in [Vector2i(x + 1, z), Vector2i(x, z + 1)]:
					if n.x >= w or n.y >= h: continue
					var u := _at(img, n.x, n.y, channel)
					if minf(u, v) > FAINT: continue
					worst[channel] = maxf(worst[channel], absf(u - v))
	print("%s: %dx%d texels, worst step onto zero r %.4f, g %.4f, edge texels %.4f" % [name, w, h, worst[0], worst[1], border_bad])
	_check(border_bad == 0.0, "%s: the texture's edge texels are %.4f, not zero (the clamp repeats them)" % [name, border_bad])
	_check(worst[0] <= MAX_STEP, "%s: round field steps %.4f in one texel (straight edge)" % [name, worst[0]])
	_check(worst[1] <= MAX_STEP, "%s: edge feather steps %.4f in one texel (straight edge)" % [name, worst[1]])


func _at(img: Image, x: int, z: int, channel: int) -> float:
	var c := img.get_pixel(x, z)
	return c.r if channel == 0 else c.g


# Issue 3714: check the generated footprint before testing how its edges fade.
func _bank(rules, terrain: Dictionary, kind: String, expected: bool, inset: int, label: String) -> void:
	var cells := {}
	for key in terrain:
		if terrain[key] != kind: continue
		var qr := str(key).split(",")
		var h := Vector2i(int(qr[0]), int(qr[1]))
		var col := h.x + floori(h.y / 2.0)
		_check(rules.onBoard(h.x, h.y) and col >= inset and col < rules.BW - inset
			and h.y >= 1 and h.y < rules.BH - 1, label + " outside bank bounds")
		cells[h] = true
	if not expected:
		_check(cells.is_empty(), label + " unexpected " + kind)
		return
	var minimum := 14 if kind == "neb" else 16
	_check(cells.size() >= minimum and cells.size() <= minimum + 8, "%s %s size %d" % [label, kind, cells.size()])
	if cells.is_empty(): return
	var diameter := 0
	var degree_sum := 0
	var tips := 0
	var thin := 0
	for a: Vector2i in cells:
		var degree := 0
		for d in rules.DIRS:
			if cells.has(a + Vector2i(d[0], d[1])): degree += 1
		degree_sum += degree
		if degree == 1: tips += 1
		if degree <= 2: thin += 1
		for b: Vector2i in cells:
			var delta := a - b
			diameter = maxi(diameter, (absi(delta.x) + absi(delta.y) + absi(delta.x + delta.y)) / 2)
	var mean := float(degree_sum) / cells.size()
	var stats := "%s %s: %d hexes, diameter %d, mean degree %.2f, %d tips, %d thin" % [
		label, kind, cells.size(), diameter, mean, tips, thin]
	_check(diameter <= 6 and mean >= 2.8 and tips <= 2 and thin <= 0.35 * cells.size(), stats)
	var pending := [cells.keys()[0]]
	while not pending.is_empty():
		var h: Vector2i = pending.pop_back()
		if not cells.erase(h): continue
		for d in rules.DIRS:
			var next := h + Vector2i(d[0], d[1])
			if cells.has(next): pending.append(next)
	_check(cells.is_empty(), label + " disconnected " + kind)


func _generated_banks() -> void:
	var api := API.new()
	_check(api.load_rules() == "", "load terrain rules")
	api.new_battle_scenario("s1")
	var rules = api.R
	_check(not rules.blocks("storm") and not rules.blocks("neb"), "both banks allow movement")
	# Five open hexes on one row, split into pockets of two and three by a rock.
	# Even an oversized request must leave the smaller pocket and the rock alone.
	var split := {"8,8": "rock"}
	rules._cloud_blob(split, "neb", 14, 10, 15, 8, 8)
	_check(split == {"8,8": "rock", "9,8": "neb", "10,8": "neb", "11,8": "neb"}, "use one open pocket")
	# The first full bank here used to trail through a one-hex corridor for 14 cells.
	rules.ARENA = rules.ARENAS.strip.duplicate()
	rules.ARENA.kind = "strip"
	rules.rng.rnd_seed(180457)
	_bank(rules, rules.genTerrain("belt", "dense", {}), "neb", true, 5, "strip belt/dense seed 180457")
	var cases := []
	for map in ["station", "planet", "graveyard", "belt", "storm"]:
		for shape in ["open", "dense"]:
			cases.append([map, shape, ""])
	cases.append_array([["storm", "open", "neb"], ["belt", "lanes", "storm"],
		["station", "ring", "storm"], ["storm", "archipelago", "storm"], ["belt", "open", "neb"]])
	for seed in [7, 1001, 1268, 4103]:
		for row in cases:
			var label := "%s/%s/%s seed %d" % [row[0], row[1], row[2], seed]
			var opt := {} if row[2] == "" else {"cond": {"terr": row[2]}}
			rules.rng.rnd_seed(seed)
			var terrain: Dictionary = rules.genTerrain(row[0], row[1], opt)
			var state: int = rules.rng.rng_u32()
			_bank(rules, terrain, "neb", row[0] == "belt" or row[2] == "neb", 7 if row[2] == "neb" else 5, label)
			_bank(rules, terrain, "storm", row[0] == "storm" or row[2] == "storm", 7 if row[2] == "storm" else 5, label)
			_check(rules.terrainConnected(terrain), label + " no crossing")
			rules.rng.rnd_seed(seed)
			_check(terrain == rules.genTerrain(row[0], row[1], opt) and state == rules.rng.rng_u32(), label + " changed on repeat")


func _run() -> void:
	_generated_banks()
	_check(WL.GAS_FIELD_REACH >= WL.GAS_FEATHER_REACH + WL.GAS_WARP * sqrt(2.0),
		"the round field must outreach the feather plus the shader warp")
	_check(WL.GAS_CLOUD_MARGIN >= WL.GAS_FIELD_REACH + 1.0, "the texture margin must hold the field plus a filter texel")
	_check(WL.GAS_SHADER.contains("* %.1f;" % (WL.GAS_WARP * 2.0)), "GAS_SHADER's warp no longer matches GAS_WARP")
	# Run 2 (PC diagnosis): the visible straight edge was the cards' thin floor fade, the same height for every card.
	_check(WL.GAS_CARD_SUPPORT.contains("const float GAS_FLOOR_FADE = 5.0;") and WL.GAS_CARD_SUPPORT.contains("band < 0.5 ? GAS_FLOOR_FADE : 1.5"),
		"the bottom gas band must fade in over GAS_FLOOR_FADE (5), not the old 1.5")
	var gas := WL.new()
	gas.gas_route = "fog"
	var patches := _patches()
	for key in patches:
		for kind in [["storm", 1.5], ["nebula", 2.0]]:
			var mk: Array = gas._mask(patches[key], kind[1])
			_scan("%s %s" % [kind[0], key], mk[2])
	var span: float = gas.cloud_span()
	print("one hex cloud span %.1f units" % span)
	# Issue 3129 N2 tightened GAS_FEATHER_END from 1.6 to 1.35 (~70 u one-hex span) so cover hex footprints read cleanly.
	_check(span > 66.0 and span < 74.0, "the one hex cloud changed size (%.1f, expected ~70 at GAS_FEATHER_END=1.35)" % span)
	gas.free()
	print("cloud_edge_check: ", "PASS" if failures == 0 else "FAIL (%d)" % failures)
	quit(1 if failures > 0 else 0)
