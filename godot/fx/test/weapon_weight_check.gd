extends SceneTree

const Weight := preload("res://fx/weapon_weight.gd")
const Mix := preload("res://audio/weapon_mix.gd")
const GUARD := preload("res://tools/ci/check_guard.gd")
var failures := 0


func _init() -> void:
	GUARD.arm(self, "weapon_weight_check", 10.0)
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(Weight.TABLES))
	var weapons: Dictionary = data["tables"]["W"]
	var bands := {}
	_check(Weight.BAND_STARTS.size() + 1 == Weight.BAND_COUNT and Mix.FIRE_RMS_DB.size() == Weight.BAND_COUNT
		and Mix.BODY_GAIN.size() == Weight.BAND_COUNT and Mix.BODY_TIME.size() == Weight.BAND_COUNT, "bands and mix curve agree")
	for id in weapons:
		var row: Dictionary = weapons[id]
		var force := Weight.fire(id)
		_check(Weight.TYPE_FORCE.has(row.k) and force == Weight.for_weapon(row) and force > 0.0, id + " reads live rules data")
		_check(force == Weight.for_weapon(row.merged({"shots": int(row.shots) + 4}, true)), id + " per-shot weight ignores salvo size")
		_check(is_equal_approx(Weight.salvo(id), force + Weight.SALVO_STEP * (int(row.shots) - 1)), id + " salvo envelope uses rated shot count")
		var previous := 0.0
		for tier in Weight.Severity.values():
			var contact := Weight.hit(force, tier)
			_check(contact > previous, id + " increases from graze through kill")
			previous = contact
		bands[id] = Weight.band(force)
	_check(not bands.is_empty(), "weapon data is present")
	var occupied := {}
	for band in bands.values():
		occupied[band] = true
	_check(occupied.size() == Weight.BAND_COUNT, "live weapons occupy every band")
	_check(bands.laser == 1 and bands.turbo == 1 and bands.hbattery == 2 and bands.hturbo == 2
		and bands.lance == 4 and bands.doom == 5, "heavy batteries have their own band below the Lance and Corona arc")
	_check(Weight.salvo("hbattery") > Weight.salvo("battery") and Weight.salvo("hturbo") > Weight.salvo("turbo"),
		"the rated heavy battery salvos carry a heavier tail")
	_check(Weight.role(weapons.flak) == "defense" and Weight.role(weapons.guns) == "interceptor"
		and Weight.role(weapons.bombs) == "bomber" and Weight.role(weapons.ion) == "disruptor"
		and Weight.role(weapons.doom) == "signature", "roles come from weapon data")
	_check(bands.doom > bands.lance and bands.lance > bands.autocannon and bands.flak == 0,
		"Corona arc outweighs Lance array, which outweighs Autocannon and Flak")
	_check(bands.scatter == 0 and Weight.band(Weight.salvo("scatter")) > bands.scatter,
		"five-shot Scatter stays light per shot and adds weight only to the envelope")
	_check(bands.htorp == 4 and bands.doom == 5, "heavy torpedoes fill Band 4 below the signature capital weapons")
	_check(Weight.severity({}, true) == Weight.Severity.GRAZE, "armor skip is a graze")
	_check(Weight.severity({"hull": 9}) == Weight.Severity.SOLID, "ordinary hull contact is solid")
	_check(Weight.severity({"crit": true}, true) == Weight.Severity.HEAVY, "crit stays heavy even with armor")
	_check(Weight.severity({"hull": 30}) == Weight.Severity.HEAVY, "a big hit needs no crit to be heavy")
	_check(Weight.severity({"killed": true, "crit": true}, true) == Weight.Severity.KILL, "kill outranks crit and glance")
	_check(Weight.severity({"hull": 1}, false, true) == Weight.Severity.KILL, "an exact fatal hit remains a kill even at low damage")
	_check(not Weight.has_heavy_contact(Weight.Severity.SOLID) and Weight.has_heavy_contact(Weight.Severity.KILL),
		"only heavy and kill use a heavy contact")
	var arc := Mix.profile("lance_dark", bands.doom)
	var lance := Mix.profile("lance", bands.lance)
	_check(arc.target - lance.target >= 4.0 and arc.body > lance.body and arc.duration > lance.duration,
		"Corona arc is louder, deeper and longer than Lance array")
	_check(Mix.profile("gun_flak", bands.flak).target >= -30.0, "point defense stays audible")
	if failures == 0:
		var args := OS.get_cmdline_user_args()
		if args.size() == 2 and args[0] == "--mix-plan":
			_write_mix_plan(args[1])
	print("WEAPON WEIGHT CHECK %s (%d weapons)" % ["PASS" if failures == 0 else "FAIL", weapons.size()])
	quit(0 if failures == 0 else 1)


func _check(ok: bool, reason: String) -> void:
	if not ok:
		failures += 1
		push_error(reason)


func _write_mix_plan(path: String) -> void:
	# The external meter uses the actual runtime route policy and profile.
	var cues: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://audio/cues.json"))
	var routes := {}
	for cue in cues:
		var group := Mix.group(cue)
		if group.is_empty():
			continue
		var variants: Array = [""] + cues[cue].get("variants", {}).keys()
		var plan := {"group": group, "variants": {}}
		for variant in variants:
			var profiles := {}
			for band in Mix.bands(cue, variant):
				profiles[str(band)] = Mix.profile(cue, band)
			plan.variants[variant] = {"reference": Mix.reference_band(cue, variant), "profiles": profiles,
				"body_sets": Mix.body_sets(cue, variant)}
		routes[cue] = plan
	var file := FileAccess.open(path, FileAccess.WRITE)
	_check(file != null, "can write meter plan")
	if file != null:
		file.store_string(JSON.stringify({"routes": routes, "body_rate": Mix.BODY_RATE,
			"body_delay": Mix.BODY_DELAY, "body_fade": Mix.BODY_FADE}))
