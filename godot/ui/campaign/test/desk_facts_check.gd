# Issue 4784. Compare the desk with the campaign's own tables, weapon builder and number formatting.
extends SceneTree

const Guard := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const Facts := preload("res://ui/campaign/desk_facts.gd")
const KeelIcons := preload("res://ui/battle/icons/keel_icons.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const UiScale := preload("res://ui/ui_scale.gd")

# The choice of perk and the copy are fixed. A balance change can move any figure.
const PERKS := {
	"vex": ["Vex", "flank", "Broadsides", "broadPct"],
	"malek": ["Hark", "rear", "Rear hits", "rearPct"],
	"ashgrove": ["Ashgrove", "wings", "Wing damage", "sqPct"],
	"thale": ["Thale", "hull", "Hull & shields", "hpPct"],
	"kassar": ["Kassar", "battery", "Battery shots", "battShots"],
	"vorn": ["Vorn", "focus", "Aim", "aim"],
	"reyes": ["Reyes", "wings", "Wing damage", "sqPct"],
	"maren": ["Maren", "formation", "Line evasion", "lineEv"],
	"grax": ["Nine-Weld", "move", "Ship speed", "speed"],
	"sable": ["Sable", "rear", "Rear hits", "rearPct"],
	"mott": ["Old Mott", "flame", "Wings ignite", "sqIgnite"],
	"vesh": ["Vesh", "repair", "Hull per round", "hullRegenPct"],
	"matriarch": ["", "swarm", "Spore wings", "sqPct"],
	"razormaw": ["Red Wake", "rear", "Rear hits", "rearPct"],
	"mending": ["Mending Throng", "repair", "Regrowth", "hullRegen"],
	"voice": ["The Voice", "bio", "All damage", "dmgPct"],
	"aelith": ["Tamsa", "wings", "Carrier wings", "hangar"],
	"vaelen": ["Saro", "lance", "Lance damage", "lancePct"],
	"thorne": ["Vell", "evade", "Evasion", "ev"],
	"mirelle": ["Brin", "shield", "Shields", "shPct"],
	"nekhet": ["Nadir", "repair", "Hull per round", "hullRegenPct"],
	"sekhmar": ["Umbra", "lance", "Corona arcs", "lancePct"],
	"anuket": ["Ostrel", "rear", "Rear hits", "rearPct"],
	"khepra": ["Seveth", "reflect", "Counterfire", "riposte"],
}

var C := Campaign.new()
var failures := 0
var checks := 0


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		print("FAIL  ", label)


func state() -> Array:
	return [C.RUN.duplicate(true), C.META.duplicate(true), C.picked_admiral, C.picked_faction,
		C.map_trial_choice, C.rng.rng_u32(), C.UID, C.ADMIRALS.duplicate(true), C.TB.FAC_PRICE.duplicate(true),
		C.HULLS.duplicate(true), C.W_.duplicate(true)]


func _init() -> void:
	Guard.arm(self, "desk_facts_check")
	var error := C.load_tables()
	if error != "":
		print("FAIL  ", error)
		quit(1)
		return
	C.persist_on = false
	C.fixed_clock = true
	C.playtest_default = true
	C.newRun("vex", "sunward", {}, false)
	var before := state()
	check_traits()
	check_widths()
	check_reach()
	check_prices()
	check(state() == before, "reading the desk leaves the run, picks, RNG and tables alone")
	print("desk_facts_check: %d checks, %d failures" % [checks, failures])
	quit(0 if failures == 0 else 1)


func expected_figure(key: String, value: float) -> String:
	if key == "sqIgnite": return C.pct(value)
	if key == "riposte": return C.numstr(value)
	return "+" + (C.pct(value) if key.ends_with("Pct") else C.numstr(value))


func check_traits() -> void:
	check(C.ADMIRALS.size() == 24 and C.ADMIRALS.has_all(PERKS.keys()), "all 24 admirals")
	var copy := Campaign.new()
	copy.ADMIRALS = C.ADMIRALS.duplicate(true)
	for id: String in PERKS:
		var a: Dictionary = C.ADMIRALS[id]
		var perk: Array = PERKS[id]
		var key: String = perk[3]
		check(a.fx.has(key), id + " has " + key)
		var row := Facts.trait_of(C, id)
		var expected_name: String = str(a.n).get_slice(" ", 1) if id == "matriarch" else perk[0]
		check([row.short, row.icon, row.words] == [expected_name, perk[1], perk[2]], id + " name, icon and words")
		check(a.n.contains("Voice" if id == "voice" else row.short), id + " short name belongs to " + a.n)
		check(KeelIcons.has_glyph(row.icon), id + " has a real glyph")
		var expected := expected_figure(key, a.fx[key])
		check(row.figure == expected, "%s expected %s, got %s" % [id, expected, row.figure])
		var changed := 0.125 if key.ends_with("Pct") or key == "sqIgnite" else 37.0
		copy.ADMIRALS[id].fx[key] = changed
		var updated := Facts.trait_of(copy, id)
		check(updated.figure == expected_figure(key, changed) and updated.figure != row.figure,
			"%s follows a copied %s, got %s" % [id, key, updated.figure])
	check(C.ADMIRALS.thale.fx.hpPct == C.ADMIRALS.thale.fx.shPct, "Thale grants the same hull and shield bonus")
	check(Facts.trait_of(copy, "vex").figure == "+13%", "half a percentage point rounds up")
	copy.ADMIRALS.matriarch.n = "The First Voice of Nine Throats"
	check(Facts.trait_of(copy, "matriarch").short == "First Voice", "short title follows the full name in the table")
	copy.ADMIRALS["future"] = {"n": "New Captain", "doc": "Hold the gate"}
	var future := Facts.trait_of(copy, "future")
	check(future.words == "Hold the gate" and future.figure == "" and KeelIcons.has_glyph(future.icon),
		"an unmapped admiral keeps the doctrine without a made-up figure")
	check(Facts.trait_of(copy, "absent").words != "", "missing id still has a label")


func check_widths() -> void:
	var font := Kit.medium_font()
	var mono := Kit.mono_font()
	var saved := UiScale.player
	for window: Vector2 in [Vector2(1920, 1080), Vector2(2560, 1440), Vector2(1280, 1024)]:
		for scale: float in [0.9, 1.0, 1.15, 1.3]:
			UiScale.set_player(scale)
			var k := UiScale.k_for(window)
			var size := Kit.px(Facts.ROW_SIZE, k)
			var widest := 0.0
			for id: String in C.ADMIRALS:
				var row := Facts.trait_of(C, id)
				var words := font.get_string_size(row.words, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
				var figure := mono.get_string_size(row.figure, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
				widest = maxf(widest, ceilf(words) + Kit.px(6, k) + ceilf(figure))
			var plain := Facts.row_width(font, k, false)
			check(plain == widest, "widest row at k=%s, expected %s, got %s" % [k, widest, plain])
			check(Facts.row_width(font, k, true) == widest + Kit.px(20, k) + Kit.px(6, k), "icon and gap at k=%s" % k)
	UiScale.set_player(saved)


func check_reach() -> void:
	var hulls := {}
	for admiral: Dictionary in C.ADMIRALS.values():
		for hid: String in admiral.start: hulls[hid] = true
	check(hulls.size() == 23, "23 distinct starting hulls")
	var farthest := 0
	for hid: String in hulls:
		var hull: Dictionary = C.HULLS[hid]
		var weapons := []
		for mount: Array in hull.w: weapons.append(C.mkWeapon(mount[0], mount[1], {}))
		var guns := []
		var distances := []
		for weapon: Dictionary in C.nameWeapons(hull.fac, weapons):
			if weapon.k != "flak":
				guns.append([weapon.n, int(weapon.r)])
				distances.append(int(weapon.r))
		var longest := int(distances.max()) if not distances.is_empty() else 0
		var result := Facts.reach(C, hid)
		check(result.max is int and result.max == longest and result.guns == guns, hid + " named guns and longest reach")
		farthest = maxi(farthest, longest)
	check(Facts.STRIP_HEXES == 7 and farthest == Facts.STRIP_HEXES, "seven hexes cover the longest starting gun")
	check(Facts.RANGE_LABEL == "RANGE" and KeelIcons.has_glyph(Facts.RANGE_ICON) and Facts.RANGE_LABEL_WIDTH == 92
		and Facts.RANGE_HOVER == "How far the ship's longest gun reaches, in hexes.", "one shared range key")
	for k: float in [1.0, 1.3]:
		var full := Kit.px(147, k)
		var small := Kit.px(112, k)
		check(Facts.strip_mode(full, k) == &"numbered" and Facts.strip_mode(full - 1, k) == &"compact"
			and Facts.strip_mode(small, k) == &"compact" and Facts.strip_mode(small - 1, k) == &"single",
			"strip thresholds at k=%s" % k)
	var vigil := "Sear battery 5\nSear battery 5\nOath lance 7"
	check(Facts.reach_hover(C, "penitent") == vigil, "Vigil lists both shorter batteries and the lance")
	var copy := Campaign.new()
	copy.HULLS = C.HULLS.duplicate(true)
	copy.W_ = C.W_.duplicate(true)
	copy.FAC_WNAMES = C.FAC_WNAMES
	copy.map_trial_choice = true
	check(Facts.reach_hover(copy, "penitent") == vigil + "\nLonger on the large map.", "trial adds a note to base ranges")
	copy.HULLS.warden.w = [["flak", "T"]]
	check(Facts.reach(copy, "warden") == {"max": 0, "guns": []} and Facts.reach_hover(copy, "warden") == "",
		"flak alone gives no reach or large-map promise")


func check_prices() -> void:
	check(C.RUN_FACTIONS.size() == 6, "six factions")
	for fac: String in C.RUN_FACTIONS:
		var factors: Dictionary = C.TB.FAC_PRICE.get(fac, {})
		var note := Facts.prices(C, fac)
		var changes := 0
		for cls: String in factors:
			var factor: float = factors[cls]
			if factor == 1.0:
				check(not note.contains(cls), fac + " omits neutral " + cls)
				continue
			var phrase := "%ss %s %s" % [cls, C.pct(absf(1.0 - factor)), "less" if factor < 1.0 else "more"]
			check(note.replace(" cost ", " ").contains(phrase), fac + " price for " + cls + " in " + note)
			changes += 1
		check(note.count("%") == changes, fac + " exactly one figure per changed class")
	check(Facts.prices(C, "meridian") == "", "Meridian has no price note")
	check(Facts.prices(C, "sunward") == "Carriers cost 10% more here.", "Crusade carrier surcharge")
	check(Facts.prices(C, "chorus") == "Frigates cost 35% less, Destroyers 25% less, Carriers 20% more.", "Chorus prices")
	var copy := Campaign.new()
	copy.TB = {"FAC_PRICE": C.TB.FAC_PRICE.duplicate(true)}
	copy.TB.FAC_PRICE.sunward.Carrier = 0.88
	check(Facts.prices(copy, "sunward") == "Carriers cost 12% less here.", "prices follow the copied factor")
