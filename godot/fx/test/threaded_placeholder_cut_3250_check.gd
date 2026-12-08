extends SceneTree
# Issue 3250: the seed-361 battle crashed while the board debris worker was sealing cuts of placeholder blocks.

const GUARD := preload("res://tools/ci/check_guard.gd")
const DEATH := preload("res://fx/fx_death.gd")
const DEBRIS := preload("res://world/hull_debris.gd")
const VIEW := preload("res://render/ship_view.gd")
const HULLS := [
	["V16_37", "voidsworn", "Cruiser"], ["V15_37", "voidsworn", "Destroyer"], ["V14_23", "voidsworn", "Frigate"],
	["C16s_23", "corsair", "Carrier"], ["C13s_23", "corsair", "Frigate"],
]
const REPEATS := 20


func _init() -> void:
	GUARD.arm(self, "threaded_placeholder_cut_3250_check", 45)
	_run.call_deferred()


func _sources() -> Array:
	# Force the same missing-manifest path even if the real ships are installed on this PC.
	var manifest = VIEW._manifest
	VIEW._manifest = {}
	var sources: Array = []
	for hull: Array in HULLS:
		var view := VIEW.new()
		root.add_child(view)
		view.setup({"id": hull[0], "fac": hull[1], "cls": hull[2], "facing": 0}, Vector3.ZERO)
		# Gather one hull at a time because the board normally keeps only the first of each faction.
		var gathered := DEBRIS.gather([view])
		if view.code == hull[0] and view.hull_source.is_empty() and gathered.size() == 1:
			sources.append(gathered)
		view.free()
	VIEW._manifest = manifest
	return sources


func _cuts(sources: Array) -> Array:
	var cuts: Array = []
	var abort := DEATH.CutAbort.new()
	for hull_sources: Array in sources:
		cuts.append(DEBRIS.cut(hull_sources, abort))
	return cuts


func _has_recess(pieces: Array) -> bool:
	for pc: Dictionary in pieces:
		if not pc.has("cap"): continue
		var tags: PackedColorArray = pc["cap"][Mesh.ARRAY_COLOR]
		for tag: Color in tags:
			# The backing tag is emitted by _section_recess, after SectionFit.point runs.
			if is_equal_approx(tag.r, DEATH.CAP_WALL.r) and is_equal_approx(tag.b, 0.88):
				return true
	return false


func _fail(why: String) -> void:
	printerr("threaded placeholder cut: FAIL: " + why)
	quit(1)


func _run() -> void:
	var sources := _sources()
	if sources.size() != HULLS.size() or DEATH.cut_lanes(4) < 1:
		_fail("need all five placeholder hulls and at least one helper lane")
		return
	var serial: Array = []
	for attempt in REPEATS:
		# The first call must be cold on the worker, before the serial reference warms any operators.
		var result := {"cuts": []}
		var task := WorkerThreadPool.add_task(func() -> void: result["cuts"] = _cuts(sources), false, "board debris cut")
		while not WorkerThreadPool.is_task_completed(task):
			await process_frame
		WorkerThreadPool.wait_for_task_completion(task)
		var helpers: Variant = DEATH.take_cut_helper_ids()
		var helper_count := 0
		if helpers != null:
			helper_count = helpers.size()
			for id: int in helpers:
				while not WorkerThreadPool.is_task_completed(id):
					await process_frame
				WorkerThreadPool.wait_for_task_completion(id)
		# Each hull must have submitted both edge and seal batches.
		if helper_count < 2 * HULLS.size():
			_fail("round %d did not submit both helper batches for each hull" % (attempt + 1))
			return
		var cuts: Array = result["cuts"]
		if cuts.size() != HULLS.size():
			_fail("round %d did not cut all five hulls" % (attempt + 1))
			return
		if attempt == 0:
			serial = _cuts(sources)
		for i in HULLS.size():
			var pieces: Array = cuts[i]
			if not _has_recess(pieces) or pieces != serial[i]:
				_fail("round %d, %s: missing recessed cap or different from the serial cut" % [attempt + 1, HULLS[i][0]])
				return
	print("threaded placeholder cut: PASS (%d rounds, %d hulls each, all seal geometry matches serial)" % [REPEATS, HULLS.size()])
	quit()
