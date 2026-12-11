extends SceneTree

const CampaignScript = preload("res://campaign/campaign.gd")
const System = preload("res://ui/campaign/map3d_system.gd")
const SECTORS := 3000
const REST_TYPES := ["shipyard", "drydock", "field"]

func _init() -> void:
	var campaign = CampaignScript.new()
	var err: String = campaign.load_tables()
	if not err.is_empty():
		printerr(err)
		quit(1)
		return
	var eligible := 0
	var two_exits := 0
	var same_type := 0
	var row_crossings := 0
	var pos_crossings := 0
	var backward_hops := 0
	var big_leaps := 0
	var mid_edges := 0
	var sum_dy := 0.0
	var max_dy := 0.0
	var mix_14 := {}
	var fights_14 := 0
	var first_repeat := ""
	var first_crossing := ""
	var first_leap := ""
	for seed_value in range(1, SECTORS + 1):
		var sector := 1 + (seed_value - 1) % 3
		campaign.rng.rnd_seed(seed_value)
		var map: Dictionary = campaign.genSector(sector)
		var problem := layout_problem(map)
		if not problem.is_empty():
			printerr("FAIL: seed %d, sector %d: %s" % [seed_value, sector, problem])
			quit(1)
			return
		var cols: Array = map["cols"]
		var by_id := {}
		var pos2d := {}
		var pos3d := {}
		for col in cols:
			for stop in col:
				var sid: String = stop["id"]
				by_id[sid] = stop
				pos2d[sid] = Vector2(float(stop["col"]), float(stop["y"]))
				var p3: Vector3 = System.stop_position(stop, cols.size(), sector)
				pos3d[sid] = Vector2(p3.x, p3.z)
		var next_types := {}
		var edges_by_col := {}
		for c in range(cols.size() - 1): edges_by_col[c] = []
		for edge in map["edges"]:
			var src: Dictionary = by_id[edge[0]]
			var dst: Dictionary = by_id[edge[1]]
			var c_from: int = int(src["col"])
			edges_by_col[c_from].append([src, dst])
			if not next_types.has(edge[0]): next_types[edge[0]] = []
			next_types[edge[0]].append(dst["type"])
			if pos3d[edge[1]].x <= pos3d[edge[0]].x:
				backward_hops += 1
			if c_from >= 1 and c_from <= 4:
				mid_edges += 1
				var dy := absf(float(dst["y"]) - float(src["y"]))
				sum_dy += dy
				if dy > max_dy: max_dy = dy
				if abs(int(dst["row"]) - int(src["row"])) > 1:
					big_leaps += 1
					if first_leap.is_empty():
						first_leap = "seed %d, %s -> %s" % [seed_value, edge[0], edge[1]]
		for c in range(cols.size() - 1):
			var gap_edges: Array = edges_by_col[c]
			for i in range(gap_edges.size()):
				var a1: Dictionary = gap_edges[i][0]
				var b1: Dictionary = gap_edges[i][1]
				var r_a1: int = int(a1["row"])
				var r_b1: int = int(b1["row"])
				var id_a1: String = a1["id"]
				var id_b1: String = b1["id"]
				for j in range(i + 1, gap_edges.size()):
					var a2: Dictionary = gap_edges[j][0]
					var b2: Dictionary = gap_edges[j][1]
					var r_a2: int = int(a2["row"])
					var r_b2: int = int(b2["row"])
					var id_a2: String = a2["id"]
					var id_b2: String = b2["id"]
					if (r_a1 < r_a2 and r_b1 > r_b2) or (r_a1 > r_a2 and r_b1 < r_b2):
						row_crossings += 1
						if first_crossing.is_empty():
							first_crossing = "seed %d, col %d: (%s->%s) x (%s->%s)" % [seed_value, c, id_a1, id_b1, id_a2, id_b2]
					if _segments_cross(pos2d[id_a1], pos2d[id_b1], pos2d[id_a2], pos2d[id_b2]) or _segments_cross(pos3d[id_a1], pos3d[id_b1], pos3d[id_a2], pos3d[id_b2]):
						pos_crossings += 1
						if first_crossing.is_empty():
							first_crossing = "seed %d, col %d (pos): (%s->%s) x (%s->%s)" % [seed_value, c, id_a1, id_b1, id_a2, id_b2]
		for col in range(5):
			for stop in cols[col]:
				var exits: Array = next_types[stop["id"]]
				if col > 0:
					eligible += 1
					var stype: String = str(stop["type"])
					mix_14[stype] = int(mix_14.get(stype, 0)) + 1
					if stype == "battle" or stype == "elite": fights_14 += 1
					if exits.size() == 2: two_exits += 1
				if exits.size() == 2 and exits[0] == exits[1]:
					same_type += 1
					if first_repeat.is_empty():
						first_repeat = "seed %d, stop %s, type %s" % [seed_value, stop["id"], exits[0]]
	var rate := 100.0 * two_exits / eligible
	var fight_rate := 100.0 * fights_14 / eligible
	var avg_dy := sum_dy / float(maxi(1, mid_edges))
	print("Sector routes: %d sectors, %d/%d stops in columns 1 to 4 with two exits (%.2f%%), %d same-type forks, %d row crossings, %d pos crossings, %d big leaps, avg |dy| %.4f, max |dy| %.4f" % [
		SECTORS, two_exits, eligible, rate, same_type, row_crossings, pos_crossings, big_leaps, avg_dy, max_dy])
	print("Encounter mix (cols 1 to 4): fights %d/%d (%.2f%%), mix %s" % [fights_14, eligible, fight_rate, str(mix_14)])
	if same_type > 0: printerr("First same-type fork: " + first_repeat)
	if row_crossings > 0 or pos_crossings > 0: printerr("First crossing: " + first_crossing)
	if backward_hops > 0: printerr("Backward hops: %d" % backward_hops)
	if big_leaps > 0: printerr("First big leap: " + first_leap)
	var passed := rate >= 80.0 and fight_rate >= 58.0 and fight_rate <= 61.5 and same_type == 0 and row_crossings == 0 and pos_crossings == 0 and backward_hops == 0 and big_leaps == 0
	print("PASS: sector route choices" if passed else "FAIL: expected >=80% two-exit stops, fight share 58.0..61.5%, zero same-type forks, zero crossings, zero backward hops, and zero |drow|>1 leaps")
	quit(0 if passed else 1)

func _segments_cross(a: Vector2, b: Vector2, c: Vector2, d: Vector2) -> bool:
	if a.is_equal_approx(c) or a.is_equal_approx(d) or b.is_equal_approx(c) or b.is_equal_approx(d):
		return false
	var d1 := (b - a).cross(c - a)
	var d2 := (b - a).cross(d - a)
	var d3 := (d - c).cross(a - c)
	var d4 := (d - c).cross(b - c)
	return ((d1 > 0.0 and d2 < 0.0) or (d1 < 0.0 and d2 > 0.0)) and ((d3 > 0.0 and d4 < 0.0) or (d3 < 0.0 and d4 > 0.0))

func layout_problem(map: Dictionary) -> String:
	var cols: Array = map["cols"]
	if cols.size() != 7 or cols[0].size() != 1 or cols[6].size() != 1 or cols[6][0]["type"] != "boss":
		return "expected seven columns with a single start and a single boss at column 6"
	for c in range(1, 6):
		var n: int = cols[c].size()
		if n < 2 or n > 4:
			return "column %d has %d stops (expected 2 to 4)" % [c, n]
	if cols[5].is_empty() or not cols[5].all(func(stop): return stop["type"] in REST_TYPES):
		return "expected only rest stops in column 5"
	if not cols[5].any(func(stop): return stop["type"] in ["shipyard", "drydock"]):
		return "expected a shipyard or drydock in column 5"
	if not cols[3].any(func(stop): return stop["type"] == "shipyard"):
		return "expected a shipyard in column 3"
	if not cols[4].any(func(stop): return stop["type"] == "elite"):
		return "expected an elite in column 4"
	for c in range(1, 5):
		if not cols[c].any(func(stop): return stop["type"] in ["battle", "elite"]):
			return "expected at least one fight in column %d" % c
		if cols[c].filter(func(stop): return stop["type"] in ["shipyard", "drydock"]).size() > 1:
			return "expected at most one rest stop in column %d" % c
	var columns := {}
	for c in range(cols.size()):
		var col: Array = cols[c]
		var n: int = col.size()
		for i in range(n):
			var stop: Dictionary = col[i]
			if int(stop["col"]) != c or int(stop["row"]) != i or int(stop["n"]) != n:
				return "stop %s has mismatched col/row/n metadata" % str(stop["id"])
			if str(stop["id"]) != "%d-%d" % [c, i]:
				return "stop %s does not match slot %d-%d" % [str(stop["id"]), c, i]
			if not is_equal_approx(float(stop["y"]), (float(i) + 0.5) / float(n)):
				return "stop %s has mismatched y %.4f" % [str(stop["id"]), float(stop["y"])]
			columns[stop["id"]] = stop["col"]
	var incoming := {}
	var outgoing := {}
	for edge in map["edges"]:
		var source: String = edge[0]
		var target: String = edge[1]
		if not columns.has(source) or not columns.has(target) or columns[target] != columns[source] + 1:
			return "edge %s to %s must join consecutive columns" % [source, target]
		if not outgoing.has(source): outgoing[source] = {}
		if outgoing[source].has(target): return "duplicate edge %s to %s" % [source, target]
		outgoing[source][target] = true
		incoming[target] = true
	for id in columns:
		if columns[id] > 0 and not incoming.has(id): return "unreachable stop " + id
		if columns[id] < 6 and not outgoing.has(id): return "dead end at " + id
	return ""
