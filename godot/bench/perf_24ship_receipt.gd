extends RefCounted
## Keep serialization and sorting outside all measured frames.
const WORK := preload("res://bench/perf_24ship_workload.gd")
const SIZES := ["1920x1080", "2560x1440"]
const FRAMES := {"intact": 120, "breach": 30, "wounded": 120, "combat": 240}
const SWITCHES := ["gate-5f", "probe-sync", "probe-setup"]   # on alone, or with 1, true, 0 or false after it
const POINTERS := ["parked", "ship"]   # issue 4958: where --pointer rests the pointer; without it the pointer stays where it is
const GATES := ["max-frame-ms", "max-breach-ms", "max-combat-p99-ms"]
# Issue 4944: timers that get their own percentiles per phase (timers_usec), beside the totals every timer has.
const TIMERS := {"fx_usec": ["L:small", "director", "live_mesh", "setup_other", "setup_lights", "setup_freed",
	"later_pop", "later_soft", "later_prune", "opening_cuts", "physics_gate"], "cpu_usec": ["hud.process", "world.living"]}
# Issue 4958: the moments of a frame in order, and the name of the time from each to the next. "bench" comes before them all:
# the bench writing down the frame before. "engine" is input and sound, "deferred" the late calls, timers and freed nodes.
const MOMENTS := {"sampled": "engine", "physics": "physics", "process_frame": "scripts", "last_script": "deferred", "pre_draw": "draw"}
const GATE_5F_GPU_P99_MS := 11.0
const GATE_5F_WALL_P99_MS := 16.6
const GATE_5F_MAX_FRAME_MS := 33.3


static func parse(args: PackedStringArray) -> Dictionary:
	var opts := {}
	var i := 0
	while i < args.size():
		if not args[i].begins_with("--"):
			return {}
		var key := args[i].trim_prefix("--")
		if opts.has(key):
			return {}
		if key in SWITCHES:
			if i + 1 < args.size() and not args[i + 1].begins_with("--"):
				var raw := args[i + 1].to_lower()
				if raw in ["1", "true"]:
					opts[key] = true
				elif raw in ["0", "false"]:
					opts[key] = false
				else:
					return {}
				i += 2
			else:
				opts[key] = true
				i += 1
			continue
		if i + 1 >= args.size():
			return {}
		var value := args[i + 1]
		if value.is_empty() or value.begins_with("--"):
			return {}
		if key in GATES:
			if not value.is_valid_float() or not is_finite(value.to_float()) or value.to_float() <= 0:
				return {}
			opts[key] = value.to_float()
		elif key in ["mode", "resolution", "commit", "out", "pointer"]:
			opts[key] = value
		else:
			return {}
		i += 2
	if not opts.has("gate-5f") and OS.get_environment("VS_PERF_5F_GATE") == "1":
		opts["gate-5f"] = true
	# The queue's job file passes no other options, so these two can come from its caller's environment.
	if not opts.has("probe-setup") and OS.get_environment("VS_PERF_PROBE_SETUP") == "0":
		opts["probe-setup"] = false
	var pointer := OS.get_environment("VS_PERF_POINTER").strip_edges()
	if not opts.has("pointer") and pointer != "":
		opts.pointer = pointer
	if opts.get("pointer", "parked") not in POINTERS:
		return {}
	var sha: String = opts.get("commit", "")
	if sha.length() != 40 or not sha.is_valid_hex_number(false) or not opts.has("out"):
		return {}
	if opts.get("resolution") not in SIZES or opts.get("mode") not in ["historical", "stress"]:
		return {}
	return opts


static func stats(values: Array) -> Dictionary:
	values.sort()
	var result := {"n": values.size(), "max": values.back(), "gt16": 0, "gt33": 0}
	var total := 0.0
	for v in values:
		total += v
		result.gt16 += int(v > 16.67)
		result.gt33 += int(v > 33.33)
	result.mean = total / values.size()
	for p in [50, 95, 99]:
		result["p%d" % p] = values[roundi((values.size() - 1) * p / 100.0)]
	return result


# A frame's whole wall time by name, in microseconds. A moment that never came (no physics tick) takes none, and the time before it runs on.
static func timeline(start: int, stamps: Dictionary, end: int) -> Dictionary:
	var spent := {}
	var to := end
	var order := MOMENTS.keys()
	order.reverse()
	for moment: String in order:
		var from := clampi(int(stamps.get(moment, to)), start, to)
		spent[MOMENTS[moment]] = to - from
		to = from
	spent["bench"] = to - start
	return spent


# The drawn nodes freed in these frames by name: the twelve seen in the most frames.
static func top_freed(samples: Array) -> Array:
	var sums := {}
	for row in samples:
		var gone: Dictionary = row.get("freed_visuals", {})
		for label: String in gone:
			var sum: Dictionary = sums.get_or_add(label, {"name": label, "count": 0, "frames": 0})
			sum.count += gone[label]
			sum.frames += 1
	var top := sums.values()
	top.sort_custom(func(a, b): return a.count > b.count if a.frames == b.frames else a.frames > b.frames)
	return top.slice(0, 12)


static func summarize(rows: Array) -> Dictionary:
	var phases := {}
	for phase in FRAMES.keys() + ["tail"]:
		var samples := rows.filter(func(row): return row.phase == phase)
		if samples.is_empty():
			continue
		var result := {"frames": samples.size(), "elapsed_ms": 0.0, "fx_usec": {}, "cpu_usec": {}, "timers_usec": {}}
		for key in ["wall_ms", "process_ms", "physics_ms", "render_cpu_ms", "frame_setup_ms", "true_setup_ms", "gpu_ms", "marks_and_plates_usec", "light_moves"]:
			result[key] = stats(samples.map(func(row): return row[key]))
		for row in samples:
			result.elapsed_ms += row.wall_ms
			for key in row.fx_usec:
				result.fx_usec[key] = result.fx_usec.get(key, 0) + row.fx_usec[key]
			# The trace keeps each ship's own span ("ship.idle[id/code]"); the totals add one kind together.
			for key: String in row.get("cpu_usec", {}):
				var kind := key.get_slice("[", 0)
				result.cpu_usec[kind] = result.cpu_usec.get(kind, 0) + row.cpu_usec[key]
		for source: String in TIMERS:
			for key: String in TIMERS[source]:
				if result[source].has(key):   # a timer that never ran is left out, so a zero is a measured one
					result.timers_usec[key] = stats(samples.map(func(row): return row.get(source, {}).get(key, 0)))
		result.physics_ticks = stats(samples.map(func(row): return row.get("physics_ticks", 0)))
		result.timeline_usec = {}
		for part: String in ["bench"] + MOMENTS.values():
			result.timeline_usec[part] = stats(samples.map(func(row): return row.get("timeline_usec", {}).get(part, 0)))
		result.freed_visuals = top_freed(samples)
		result.freed_frames = samples.filter(func(row): return not row.get("freed_visuals", {}).is_empty()).size()
		result.pointer_frames = {}
		for key: String in ["hover", "pin", "card"]:
			result.pointer_frames[key] = samples.filter(func(row): return row.get("pointer", {}).get(key, "") != "").size()
		phases[phase] = result
	return phases


static func verdict(report: Dictionary) -> int:
	var errors: Array = report.errors
	var opts: Dictionary = report.options
	var phases: Dictionary = report.phases
	var gate_5f := bool(opts.get("gate-5f", false)) or (not opts.has("gate-5f") and OS.get_environment("VS_PERF_5F_GATE") == "1")
	for phase in FRAMES.keys() + (["tail"] if phases.has("tail") else []):
		var n: int = phases.get(phase, {}).get("frames", 0)
		if n < FRAMES.get(phase, 1) or (phase not in ["breach", "tail"] and n != FRAMES[phase]):
			errors.append("%s sampled %d frames" % [phase, n])
			continue
		var data: Dictionary = phases[phase]
		if data.wall_ms.max > opts.get("max-frame-ms", INF):
			errors.append("%s exceeded max-frame-ms" % phase)
		if phase == "combat" and data.wall_ms.p99 > opts.get("max-combat-p99-ms", INF):
			errors.append("combat exceeded max-combat-p99-ms")
		if phase == "breach" and data.elapsed_ms > opts.get("max-breach-ms", INF):
			errors.append("breach exceeded max-breach-ms")
		if data.gpu_ms.max <= 0 or data.render_cpu_ms.max <= 0:
			errors.append("%s has no render timing" % phase)
		if gate_5f:
			if float(data.gpu_ms.p99) >= GATE_5F_GPU_P99_MS:
				errors.append("%s gpu p99 %.2f >= %.1f ms (5F gate)" % [phase, float(data.gpu_ms.p99), GATE_5F_GPU_P99_MS])
			if float(data.wall_ms.p99) >= GATE_5F_WALL_P99_MS:
				errors.append("%s wall p99 %.2f >= %.1f ms (5F gate)" % [phase, float(data.wall_ms.p99), GATE_5F_WALL_P99_MS])
			if float(data.wall_ms.max) > GATE_5F_MAX_FRAME_MS or int(data.wall_ms.gt33) > 0:
				errors.append("%s frame %.2f > %.1f ms (5F gate)" % [phase, float(data.wall_ms.max), GATE_5F_MAX_FRAME_MS])
	if report.units != 24 or report.rebuilt.size() != 6 or not report.breach_settled:
		errors.append("expected 24 units and six completed rebuilds")
	if report.deaths.size() != 4 or report.splits.size() != 4 or (opts.mode == "stress" and report.capital_deaths != 4):
		errors.append("missing verified deaths")
	for frame in WORK.WAVES:
		if report.waves.get(str(frame), 0) != 6:
			errors.append("incomplete volley wave at %d" % frame)
	if report.late.count != 0 or not report.late.names.is_empty():
		errors.append("unexpected late shaders")
	if gate_5f and (not report.has("bank_misses") or int(report.bank_misses) != 0):
		errors.append("shader bank misses %s (5F gate)" % [report.get("bank_misses", "missing")])
	if report.workers.remaining != 0:
		errors.append("workers outstanding after drain")
	report.exit_code = 0 if errors.is_empty() else 1
	return report.exit_code


static func write_json(path: String, data: Variant) -> bool:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(data))
	f.flush()
	return f.get_error() == OK


static func write_trace(folder: String, rows: Array) -> bool:
	if not write_json(folder.path_join("frames.json"), rows) or rows.is_empty():
		return false
	var f := FileAccess.open(folder.path_join("frames.csv"), FileAccess.WRITE)
	if f == null:
		return false
	var keys: Array = rows.front().keys()
	f.store_csv_line(PackedStringArray(keys))
	for row in rows:
		var cells := PackedStringArray()
		for key in keys:
			var v = row[key]
			cells.append(JSON.stringify(v) if v is Dictionary or v is Array else str(v))
		f.store_csv_line(cells)
	f.flush()
	return f.get_error() == OK
