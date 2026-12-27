extends SceneTree
# Issue 4776: the cost shown before Gorge must match the graft lost from the saved hold.
const Campaign := preload("res://campaign/campaign.gd")
var C := Campaign.new()
var start: Dictionary
var fails := 0
var cases := 0

func check(ok: bool, message: String) -> void:
	if not ok:
		fails += 1
		if fails <= 8: printerr("FAIL: " + message)

func _try_hold(hold: Array, index: int) -> void:
	cases += 1
	C.RUN = start.duplicate(true)
	C.RUN["inventory"] = hold.duplicate()
	C.act("fleetScreen")
	var before: Dictionary = C.SAVED_RUN.duplicate(true)
	var price := C.verbCostText(C.verbFor())
	check(C.verbCanUse() == (index >= 0), "availability for %s" % [hold])
	check(C.RUN == before and C.SAVED_RUN == before, "preview leaves the run and save alone")
	if index < 0:
		check(price == "Costs a graft from the hold", "no graft named for %s" % [hold])
		C.act("factionVerb")
		check(C.RUN == before and C.SAVED_RUN == before, "no usable graft, no action")
		return
	var remaining := hold.duplicate()
	var graft := C.modName(remaining.pop_at(index))
	check(price == "Costs %s from the hold" % graft, "preview for %s should name %s, got %s" % [hold, graft, price])
	C.act("factionVerb")
	check(C.RUN["inventory"] == remaining, "Gorge should eat %s from %s" % [graft, hold])
	check(not C.verbCanUse() and C.RUN == C.SAVED_RUN, "Gorge saves the spend and the sector limit for %s" % [hold])

func _initialize() -> void:
	var error := C.load_tables()
	if error != "":
		printerr(error)
		quit(1)
		return
	C.persist_on = false
	C.fixed_clock = true
	C.rng.rnd_seed(4776)
	C.META = C.migrateMeta(C.defaultMeta())
	C.newRun("matriarch", "chorus")
	C.mapScreen()
	start = C.RUN.duplicate(true)

	_try_hold(["loaders", "gyro"], 1)
	var save := C.save_text()
	C.titleScreen()
	C.load_save_text(save)
	C.act("continueRun")
	check(C.RUN == C.SAVED_RUN and C.RUN["inventory"] == ["loaders"] and not C.verbCanUse(), "Continue keeps the same hold and used action")
	_try_hold(["prow", "regen"], 0)
	_try_hold(["loaders", "regen", "prow", "hangar"], 1)
	_try_hold([], -1)
	_try_hold(["gyro"], 0)
	_try_hold(["unknown"], -1)
	_try_hold(["unknown", "gyro"], 1)

	# Every ordered pair in the live table, including reversed ties and duplicates.
	for a in C.MODULES:
		for b in C.MODULES:
			_try_hold([a, b], 0 if C.MODULES[a]["cost"] <= C.MODULES[b]["cost"] else 1)
	print("Gorge: %d holds, %d failures" % [cases, fails])
	quit(1 if fails else 0)
