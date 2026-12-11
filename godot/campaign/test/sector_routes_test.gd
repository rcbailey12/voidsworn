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
	var single_exits := 0
	var mid_stops := 0
	var mid_single := 0
	var mid_upper_only := 0
	var mid_lower_only := 0
	var same_type := 0
	var row_crossings := 0
	var pos_crossings := 0
	var backward_hops := 0
	var big_leaps := 0
	var boss_funnel_edges := 0
	var boss_funnel_errors := 0
	var mid_edges := 0
	var sum_dy := 0.0
	var max_dy := 0.0
	var mix_14 := {}
	var fights_14 := 0
	var gap_masks := {1: {}, 2: {}, 3: {}, 4: {}}
	var sector_masks := {}
	var split_gaps := {1: 0, 2: 0, 3: 0, 4: 0}
	var merged_gaps := {1: 0, 2: 0, 3: 0, 4: 0}
	var sectors_with_mid_split := 0
	var sectors_with_mid_merge := 0
	var sectors_with_disjoint_corridors := 0
	var first_repeat := ""
	var first_crossing := ""
	var first_leap := ""
	var first_boss_funnel_err := ""
	var deterministic_ok := true
	for seed_value in range(1, SECTORS + 1):
		var sector := 1 + (seed_value - 1) % 3
		campaign.rng.rnd_seed(seed_value)
		var map: Dictionary = campaign.genSector(sector)
		if seed_value <= 10:
			campaign.rng.rnd_seed(seed_value)
			var replay_map: Dictionary = campaign.genSector(sector)
			if replay_map["edges"] != map["edges"]:
				deterministic_ok = false
		var problem := layout_problem(map)
		if not problem.is_empty():
			printerr("FAIL: seed %d, sector %d: %s" % [seed_value, sector, problem])
			quit(1)
			return
		var cols: Array = map["cols"]
		var by_id := {}
		var pos2d := {}
		var pos3d := {}
		var adj_rows := {}
		for col in cols:
			for stop in col:
				var sid: String = stop["id"]
				by_id[sid] = stop
				adj_rows[sid] = []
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
			adj_rows[edge[0]].append(int(dst["row"]))
			if not next_types.has(edge[0]): next_types[edge[0]] = []
			next_types[edge[0]].append(dst["type"])
			if pos3d[edge[1]].x <= pos3d[edge[0]].x:
				backward_hops += 1
			# Enforce |drow| <= 1 across every non-boss gap (cols 0..4 -> 1..5).
			# Col 5 -> Col 6 is an explicit four-to-one boss funnel exception where 5-0..5-3 all target 6-0.
			if c_from >= 0 and c_from <= 4:
				if absi(int(dst["row"]) - int(src["row"])) > 1:
					big_leaps += 1
					if first_leap.is_empty():
						first_leap = "seed %d, %s -> %s" % [seed_value, edge[0], edge[1]]
				if c_from >= 1:
					mid_edges += 1
					var dy := absf(float(dst["y"]) - float(src["y"]))
					sum_dy += dy
					if dy > max_dy: max_dy = dy
			elif c_from == 5:
				boss_funnel_edges += 1
				if int(dst["col"]) != 6 or int(dst["row"]) != 0 or str(dst["id"]) != "6-0" or str(dst["type"]) != "boss":
					boss_funnel_errors += 1
					if first_boss_funnel_err.is_empty():
						first_boss_funnel_err = "seed %d, col 5 edge %s -> %s did not target boss 6-0" % [seed_value, edge[0], edge[1]]
			else:
				boss_funnel_errors += 1
				if first_boss_funnel_err.is_empty():
					first_boss_funnel_err = "seed %d, unexpected source col %d on edge %s -> %s" % [seed_value, c_from, edge[0], edge[1]]
		for sid in adj_rows:
			adj_rows[sid].sort()
		# Explicit four-to-one boss funnel contract on Col 5 -> Col 6: all four stops 5-0..5-3 connect directly to 6-0 (to_row == 0).
		if edges_by_col[5].size() != 4:
			boss_funnel_errors += 1
			if first_boss_funnel_err.is_empty():
				first_boss_funnel_err = "seed %d, expected 4 Col 5 -> Col 6 boss funnel edges, got %d" % [seed_value, edges_by_col[5].size()]
		for r5 in range(4):
			var sid5 := "5-%d" % r5
			if adj_rows.get(sid5, []) != [0]:
				boss_funnel_errors += 1
				if first_boss_funnel_err.is_empty():
					first_boss_funnel_err = "seed %d, stop %s boss exits were %s (expected [0])" % [seed_value, sid5, str(adj_rows.get(sid5, []))]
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
		var sec_sig_parts: Array = []
		var has_mid_split := false
		var has_mid_merge := false
		for c in range(1, 5):
			var m: int = cols[c].size()
			var n: int = cols[c + 1].size()
			var parts: Array = []
			var gap_has_split := false
			for i in range(m):
				var sid := "%d-%d" % [c, i]
				var outs: Array = adj_rows[sid]
				parts.append(str(outs))
				if i > 0 and i < m - 1:
					mid_stops += 1
					if outs.size() == 1:
						mid_single += 1
						var ay := float(cols[c][i]["y"])
						var by := float(cols[c + 1][int(outs[0])]["y"])
						if by < ay - 0.01: mid_upper_only += 1
						elif by > ay + 0.01: mid_lower_only += 1
				if i + 1 < m:
					var next_outs: Array = adj_rows["%d-%d" % [c, i + 1]]
					if int(next_outs[0]) > int(outs[outs.size() - 1]):
						gap_has_split = true
			var mask := "%d->%d:%s" % [m, n, "|".join(parts)]
			gap_masks[c][mask] = int(gap_masks[c].get(mask, 0)) + 1
			sec_sig_parts.append(mask)
			if gap_has_split:
				split_gaps[c] += 1
				if c == 2 or c == 3: has_mid_split = true
			else:
				merged_gaps[c] += 1
				if c == 2 or c == 3: has_mid_merge = true
		sector_masks[";".join(sec_sig_parts)] = true
		if has_mid_split: sectors_with_mid_split += 1
		if has_mid_merge: sectors_with_mid_merge += 1
		var reach0 := {"1-0": true}
		var reach1 := {"1-1": true}
		for c in range(1, 5):
			for i in range(cols[c].size()):
				var sid := "%d-%d" % [c, i]
				for r in adj_rows[sid]:
					var dst := "%d-%d" % [c + 1, int(r)]
					if reach0.has(sid): reach0[dst] = true
					if reach1.has(sid): reach1[dst] = true
		var disjoint := true
		for col_idx in range(2, 6):
			for stop in cols[col_idx]:
				if reach0.has(stop["id"]) and reach1.has(stop["id"]):
					disjoint = false
					break
			if not disjoint: break
		if disjoint: sectors_with_disjoint_corridors += 1
		for col in range(5):
			for stop in cols[col]:
				var exits: Array = next_types[stop["id"]]
				if col > 0:
					eligible += 1
					var stype: String = str(stop["type"])
					mix_14[stype] = int(mix_14.get(stype, 0)) + 1
					if stype == "battle" or stype == "elite": fights_14 += 1
					if exits.size() == 2: two_exits += 1
					elif exits.size() == 1: single_exits += 1
				if exits.size() == 2 and exits[0] == exits[1]:
					same_type += 1
					if first_repeat.is_empty():
						first_repeat = "seed %d, stop %s, type %s" % [seed_value, stop["id"], exits[0]]
	var rate := 100.0 * two_exits / eligible
	var single_rate := 100.0 * single_exits / eligible
	var fight_rate := 100.0 * fights_14 / eligible
	var avg_dy := sum_dy / float(maxi(1, mid_edges))
	var mid_single_rate := 100.0 * mid_single / maxi(1, mid_stops)
	var mid_split_rate := 100.0 * sectors_with_mid_split / SECTORS
	var mid_merge_rate := 100.0 * sectors_with_mid_merge / SECTORS
	var disjoint_rate := 100.0 * sectors_with_disjoint_corridors / SECTORS
	print("Sector routes: %d sectors, %d/%d stops in columns 1 to 4 with two exits (%.2f%%), %d/%d single-exit (%.2f%%), %d same-type forks, %d row crossings, %d pos crossings, %d non-boss |drow|>1 leaps (cols 0..4 -> 1..5), %d Col 5->6 boss funnel edges (%d errors), avg |dy| %.4f, max |dy| %.4f" % [
		SECTORS, two_exits, eligible, rate, single_exits, eligible, single_rate, same_type, row_crossings, pos_crossings, big_leaps, boss_funnel_edges, boss_funnel_errors, avg_dy, max_dy])
	print("Pathing variation: distinct gap masks g1=%d g2=%d g3=%d g4=%d, distinct sectors=%d/%d, mid-stop single-exit=%.2f%% (upper=%d, lower=%d), mid-gap split=%.1f%%, mid-gap merge=%.1f%%, disjoint corridors=%.1f%%" % [
		gap_masks[1].size(), gap_masks[2].size(), gap_masks[3].size(), gap_masks[4].size(),
		sector_masks.size(), SECTORS, mid_single_rate, mid_upper_only, mid_lower_only,
		mid_split_rate, mid_merge_rate, disjoint_rate])
	print("Encounter mix (cols 1 to 4): fights %d/%d (%.2f%%), mix %s" % [fights_14, eligible, fight_rate, str(mix_14)])
	if same_type > 0: printerr("First same-type fork: " + first_repeat)
	if row_crossings > 0 or pos_crossings > 0: printerr("First crossing: " + first_crossing)
	if backward_hops > 0: printerr("Backward hops: %d" % backward_hops)
	if big_leaps > 0: printerr("First non-boss |drow|>1 leap: " + first_leap)
	if boss_funnel_errors > 0 or boss_funnel_edges != SECTORS * 4: printerr("First boss funnel error: " + first_boss_funnel_err)
	if not deterministic_ok: printerr("FAIL: sector route generation was not deterministic for repeated seeds")
	var topology_diverse: bool = gap_masks[1].size() >= 3 and gap_masks[2].size() >= 10 and gap_masks[3].size() >= 25 and gap_masks[4].size() >= 20 and sector_masks.size() >= 1500
	var corridors_varied: bool = mid_single_rate >= 30.0 and mid_upper_only >= 500 and mid_lower_only >= 500 and mid_split_rate >= 60.0 and mid_merge_rate >= 15.0 and disjoint_rate >= 5.0
	var boss_funnel_ok: bool = boss_funnel_errors == 0 and boss_funnel_edges == SECTORS * 4
	var passed := deterministic_ok and rate >= 45.0 and rate <= 65.0 and single_rate >= 35.0 and single_rate <= 55.0 and topology_diverse and corridors_varied and fight_rate >= 58.0 and fight_rate <= 61.5 and same_type == 0 and row_crossings == 0 and pos_crossings == 0 and backward_hops == 0 and big_leaps == 0 and boss_funnel_ok
	print("PASS: sector route choices" if passed else "FAIL: expected 45..65% two-exit (35..55% single-exit), varied gap/corridor topologies, fight share 58.0..61.5%, zero same-type forks, zero crossings, zero backward hops, zero |drow|>1 leaps on all non-boss gaps (cols 0..4 -> 1..5), and exact 4-to-1 Col 5 -> Col 6 boss funnel")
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
	if cols[1].size() != 2:
		return "column 1 has %d stops (expected 2)" % cols[1].size()
	if cols[5].size() != 4:
		return "column 5 has %d stops (expected 4)" % cols[5].size()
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
	var from_start := {str(cols[0][0]["id"]): true}
	var queue: Array = [str(cols[0][0]["id"])]
	while not queue.is_empty():
		var cur: String = queue.pop_front()
		for nxt in outgoing.get(cur, {}).keys():
			if not from_start.has(nxt):
				from_start[nxt] = true
				queue.append(nxt)
	if from_start.size() != columns.size():
		return "only %d/%d stops reachable from start" % [from_start.size(), columns.size()]
	var rev_adj := {}
	for edge in map["edges"]:
		var dst_id: String = edge[1]
		if not rev_adj.has(dst_id): rev_adj[dst_id] = []
		rev_adj[dst_id].append(edge[0])
	var to_boss := {str(cols[6][0]["id"]): true}
	var bq: Array = [str(cols[6][0]["id"])]
	while not bq.is_empty():
		var cur: String = bq.pop_front()
		for prev in rev_adj.get(cur, []):
			if not to_boss.has(prev):
				to_boss[prev] = true
				bq.append(prev)
	if to_boss.size() != columns.size():
		return "only %d/%d stops reach the boss" % [to_boss.size(), columns.size()]
	return ""
