# Issue 4811 (BURN7-LOCK-1, Q5b). The Gun-hulk's Overburn, the Daybreak's second dorsal turret and the Glasswright move
# from hull to shields. Every expected number is written out here, never read back from the tables under test.
#   godot --headless --path godot --script res://rules/test/burn7_q5b_identity_test.gd
extends SceneTree
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "return_value_discarded")
const API := preload("res://rules/battle_api.gd")
const KIT := preload("res://tools/ci/campaign_fuzz_kit.gd")
const Guard := preload("res://tools/ci/check_guard.gd")

const DAYBREAK := [["hbattery", "P"], ["hbattery", "S"], ["turret", "T"], ["flak", "T"], ["turret", "T"]]
# hull, shields, hull before, shields before, price, value
const GLASS := {
	"i_wisp": [45, 21, 48, 18, 85, 90],
	"i_wisp_l": [34, 14, 36, 12, 85, 90],
	"i_blade": [76, 24, 80, 20, 160, 170],
	"i_song": [114, 34, 120, 28, 275, 290],
	"i_song_w": [114, 42, 120, 36, 275, 290],
	"i_carrier": [176, 38, 184, 30, 325, 340],
	"i_carrier_a": [176, 32, 184, 24, 325, 340],
}
const SECTIONS := ["_gun_hulk_row", "_gun_hulk_burn", "_gun_hulk_ram", "_daybreak_row", "_daybreak_bearings", "_daybreak_fires",
	"_daybreak_old_save", "_glass_rows", "_glass_words", "_glass_snap", "_glass_random"]

var api := API.new()
var R
var u: Dictionary
var t: Dictionary
var checks := 0
var failed := 0
var done := 0


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failed += 1
		printerr("FAIL ", label)


func _init() -> void:
	Guard.arm(self, "burn7_q5b_identity_test")
	var error := api.load_rules()
	if error != "":
		printerr("FAIL rules tables: ", error)
		quit(2)
		return
	R = api.R
	for section in SECTIONS:
		call(section)
	check(done == SECTIONS.size(), "%d of %d sections finished" % [done, SECTIONS.size()])
	print("Burn-7 Q5b: %d checks, %d failed" % [checks, failed])
	quit(1 if failed else 0)


# One ship a side on open space, the first at (8, 8) facing east.
func _board(mine: String, theirs: String, seed_n := 7, admiral := "vex") -> void:
	api.new_battle_scenario({"seed": seed_n, "admiral": admiral, "fac_player": R.HULLS[mine].fac, "fleet": [mine],
		"fac": R.HULLS[theirs].fac, "enemies": [theirs], "obj": "rout", "shape": "open", "map": "open", "dep": "line",
		"kind": "battle", "sector": 1})
	R.B.terrain = {}
	R._tc = {}
	u = R.caps("player")[0]
	t = R.caps("enemy")[0]
	u.merge({"q": 8, "r": 8, "facing": 0}, true)
	t.merge({"q": 14, "r": 8, "facing": 3}, true)


func _slots(ship: Dictionary) -> Array:
	return ship.weapons.map(func(w): return [w.id, w.arc])


# ---------------- Gun-hulk ----------------
func _gun_hulk_row() -> void:
	var hull: Dictionary = R.HULLS.c_hulk_g
	var row: Dictionary = R.TB.HULL_VARIANTS.c_hulk_g
	check(hull.get("ab") == "overburn" and row.mod.get("ab") == "overburn", "Gun-hulk ability: hull %s, row %s" % [hull.get("ab"), row.mod.get("ab")])
	check(hull.hp == 190 and hull.hp == R.HULLS.c_hulk.hp + 20 and hull.hangar == 0, "Gun-hulk hull %s, hangar %s" % [hull.hp, hull.hangar])
	for key in row.mod:
		check(hull.get(key) == row.mod[key], "Gun-hulk %s: hull %s, row %s" % [key, hull.get(key), row.mod[key]])
	check(hull.w == [["scatter", "P"], ["scatter", "S"], ["turret", "T"]] and row.w == hull.w, "Gun-hulk guns %s" % [hull.w])
	check(hull.cost == 260 and hull.val == 290, "Gun-hulk price and value")
	check(row.d == "No hangar or automatic wings. Scatter flank mounts, a turret, 20 more hull and Overburn: a hulk that rams.", "Gun-hulk text: " + row.d)
	done += 1


func _gun_hulk_burn() -> void:
	_board("c_hulk_g", "h_dominion")
	var before: float = u.mp
	check(before == 3 and R.canAbility(u), "a fresh Gun-hulk has %s movement and may use Overburn" % before)
	check(api.ability(u.id), "Overburn fires")
	check(u.mp == before + 3 and u.ramBoost == 1.5, "after Overburn: movement %s, ram weight %s" % [u.mp, u.ramBoost])
	check(u.abCd > 0 and not api.ability(u.id) and u.mp == before + 3, "a second Overburn is refused and adds nothing")
	done += 1


# The hulk is 0.86 of a hex long, so its ram is (14 + 46 x 0.86) x 1.2 for Hullbreakers = 64.27 after two open hexes.
func _gun_hulk_ram() -> void:
	for boosted in [false, true]:
		_board("c_hulk_g", "h_dominion")
		t.merge({"q": 11, "hp": 1000, "maxHp": 1000, "armor": 0.0, "shp": 0}, true)
		R.syncShields(t)
		if boosted:
			check(api.ability(u.id), "Overburn before the ram")
		var due := 96 if boosted else 64
		var info = R.ramInfo(u)
		if info == null:
			check(false, "fixture: no ram, boosted %s" % boosted)
			continue
		check(info.path.size() == 2 and R.ramRunEstimate(u, info).dmg == due, "ram forecast %s, expected %d" % [R.ramRunEstimate(u, info).dmg, due])
		check(api.ram(u.id) and 1000 - t.hp == due, "ram dealt %s, expected %d" % [1000 - t.hp, due])
	done += 1


# ---------------- Daybreak ----------------
func _daybreak_row() -> void:
	var hull: Dictionary = R.HULLS.ascendant
	check(hull.w == DAYBREAK, "Daybreak guns: %s" % [hull.w])
	check(hull.hp == 370 and hull.sh == 32 and hull.cost == 365 and hull.val == 520, "Daybreak hull, shields, price and value stay")
	_board("ascendant", "h_dominion")
	check(_slots(u) == DAYBREAK, "the player's Daybreak carries %s" % [_slots(u)])
	_board("penitent", "ascendant")
	check(_slots(t) == DAYBREAK, "the enemy Daybreak carries %s" % [_slots(t)])
	done += 1


func _daybreak_bearings() -> void:
	_board("ascendant", "h_picket")
	var hexes := 0
	var dead: Array[String] = []
	for facing in 6:
		u.facing = facing
		for hex in api.R.boardHexes():
			t.merge({"q": hex.q, "r": hex.r}, true)
			var gap: float = R.hdist(u, t)
			if gap < 1 or gap > 5 or R.footOf(u).any(func(h): return h.q == hex.q and h.r == hex.r):
				continue
			hexes += 1
			var turrets := [_bears(2), _bears(4)]
			if turrets != [true, true]:
				dead.append("facing %d, target %s hexes off at (%s, %s): %s" % [facing, gap, hex.q, hex.r, turrets])
	check(dead.is_empty(), "%d dead bearings, first: %s" % [dead.size(), dead.slice(0, 1)])
	check(hexes >= 400, "%d target hexes tried" % hexes)
	done += 1


func _bears(slot: int) -> bool:
	return slot < u.weapons.size() and u.weapons[slot].id == "turret" and R.canFire(u, u.weapons[slot], t)


func _daybreak_fires() -> void:
	for spot in [["ahead", 12], ["astern", 5]]:
		_board("ascendant", "h_dominion")
		t.merge({"q": spot[1], "hp": 5000, "maxHp": 5000, "armor": 0.0, "shp": 0}, true)
		R.syncShields(t)
		for slot in [2, 4]:
			if slot >= u.weapons.size():
				check(false, "no gun in slot %d" % slot)
				continue
			u.weapons[slot].acc = 999
			var hull: float = t.hp
			var fired: bool = api.fire(u.id, slot, t.id)
			check(fired and t.hp < hull and u.weapons[slot].fired, "turret in slot %d fires %s for %s" % [slot, spot[0], hull - t.hp])
		check(not u.weapons[0].fired and not u.weapons[1].fired and not u.weapons[3].fired, "the other three guns are still loaded")
	done += 1


# A campaign save keeps no gun list, so an old flagship takes the new guns on load. "fit" is the reserved weapon pod field (FIT_SLOTS.pod).
# No rule reads it, and a save that carries one must come through whole.
func _daybreak_old_save() -> void:
	var old = KIT.fresh()
	KIT.start(old, "sunward", 4811)
	var ship: Dictionary = old.newShip("ascendant")
	ship.mods = ["prow"]
	ship.fit = {"pod": "turret"}
	ship.hp = 301.0
	check(not ship.has("weapons") and not ship.has("w"), "a saved ship holds no gun list")
	old.RUN.fleet = [ship, old.newShip("warden")]
	old.RUN.flagUid = ship.uid
	old.SAVED_RUN = old.RUN
	var text: String = old.save_text()
	var c = KIT.fresh()
	c.load_save_text(text)
	if c.SAVED_RUN == null:
		check(false, "the old save did not load")
		return
	var back: Dictionary = c.SAVED_RUN.fleet[0]
	check(back.tpl == "ascendant" and back.uid == ship.uid and back.hp == 301 and c.SAVED_RUN.flagUid == back.uid, "the flagship comes back as it was")
	check(back.mods == ["prow"] and back.get("fit") == ship.fit, "its refit and its pod come back: %s, %s" % [back.mods, back.get("fit")])
	c.RUN = c.SAVED_RUN
	check(_slots(c.derive(back)) == DAYBREAK, "the campaign's guns: %s" % [_slots(c.derive(back))])
	api.new_battle(c.RUN, {"kind": "battle", "fac": "meridian", "col": 1, "seed": 4811, "obj": "rout", "shape": "open", "map": "open", "dep": "line", "campaign": true})
	check(api.halted == "", "the old save's battle starts: " + api.halted)
	var flag: Dictionary = R.caps("player").filter(func(x): return x.tpl == "ascendant")[0]
	check(_slots(flag) == DAYBREAK and flag.hp == 301, "in battle: %s at %s hull" % [_slots(flag), flag.hp])
	for slot in flag.weapons.size():
		var gun: Dictionary = flag.weapons[slot]
		check(not gun.fired and gun.cdLeft == 0 and gun.off == 0, "slot %d starts loaded" % slot)
	done += 1


# ---------------- Glasswrights ----------------
func _glass_rows() -> void:
	for id in GLASS:
		var hull: Dictionary = R.HULLS[id]
		var row: Array = GLASS[id]
		check(hull.hp == row[0] and hull.sh == row[1], "%s: hull %s, shields %s, expected %s and %s" % [id, hull.hp, hull.sh, row[0], row[1]])
		check(hull.cost == row[4] and hull.val == row[5], "%s: price %s, value %s" % [id, hull.cost, hull.val])
		var now: float = hull.sh + hull.hp / (1.0 - 0.05)
		var before: float = row[3] + row[2] / (1.0 - 0.05)
		check(hull.ar == 0.05 and absf(now - before) <= 0.5, "%s: one full pool and the hull soak %.2f, it was %.2f" % [id, now, before])
		_board(id, "c_raider")
		check(u.maxHp == row[0] and u.shMax == row[1] and u.shp == row[1], "%s in battle: %s hull, %s of %s shields" % [id, u.maxHp, u.shp, u.shMax])
	for id in ["i_song_w", "i_carrier_a"]:
		check(R.HULLS[id].hp == R.HULLS[R.HULLS[id].base].hp, id + " has its base ship's hull")
	done += 1


func _glass_words() -> void:
	var variants: Dictionary = R.TB.HULL_VARIANTS
	for id in ["i_wisp_l", "i_song_w", "i_carrier_a"]:
		var mod: Dictionary = variants[id].get("mod", {})
		for key in mod:
			check(R.HULLS[id].get(key) == mod[key], "%s %s: hull %s, row %s" % [id, key, R.HULLS[id].get(key), mod[key]])
	var ringing: Dictionary = variants.i_carrier_a.mod
	check(variants.i_song_w.mod.sh == 42 and ringing.hangar == 3 and ringing.sh == 32 and ringing.sp == 4, "variant rows: %s, %s" % [variants.i_song_w.mod, ringing])
	check(variants.i_song_w.d == "One prism lance on a turret in place of the two prow lances, and +8 shields.", "Warded prism text: " + variants.i_song_w.d)
	check(R.HULLS.i_song_w.sh - R.HULLS.i_song.sh == 8, "the Warded prism has %s more shields" % (R.HULLS.i_song_w.sh - R.HULLS.i_song.sh))
	check(variants.i_carrier_a.d == "A third wing, paid for with lighter shields (32) and one hex of speed.", "Ringing aperture text: " + variants.i_carrier_a.d)
	done += 1


func _glass_snap() -> void:
	for id in GLASS:
		var full: int = GLASS[id][1]
		_board(id, "c_raider")
		R.applyHit(t, t.weapons[0], u, 5.0, 0)
		check(u.shp == full - 5, "%s: a 5 point hit leaves %s of %d" % [id, u.shp, full])
		u.regen = 2
		R.startSideTurn("player")
		check(u.shp == full - 3, "%s: struck, so it only recharges 2, to %s" % [id, u.shp])
		R.startSideTurn("player")
		check(u.shp == full, "%s: untouched for a turn, so it snaps to %s of %d" % [id, u.shp, full])
		var sides: Array = u.cov.map(func(part): return floorf(full * part + 0.5))
		check(u.sh.map(func(x): return float(x)) == sides, "%s: full sides %s, expected %s" % [id, u.sh, sides])
	done += 1


# Random hits and turns against a plain model of the pool: a hit drains it, a struck ship recharges, an untouched one refills.
func _glass_random() -> void:
	var dice := RandomNumberGenerator.new()
	var seen := {"snap": 0, "recharge": 0, "empty": 0}
	for n in 70:
		dice.seed = 4811 + n
		var id: String = GLASS.keys()[n % GLASS.size()]
		var full: float = GLASS[id][1]
		_board(id, "c_raider", n + 1)
		u.merge({"hp": 5000, "maxHp": 5000, "sec": null}, true)   # no sections, so no blow can knock the generator out
		var regen: float = u.regen
		var pool := full
		var struck := false
		for step in 24:
			if dice.randf() < 0.55:
				var side := dice.randi_range(0, 3)
				var blow := float(dice.randi_range(1, 9))
				var held := minf(blow, floorf(pool * u.cov[side] + 0.5))
				R.applyHit(t, t.weapons[0], u, blow, side)
				pool -= held
				struck = struck or held > 0
				if pool <= 0:
					seen.empty += 1
			else:
				seen["recharge" if struck else "snap"] += 1
				pool = minf(full, pool + regen) if struck else full
				struck = false
				R.startSideTurn("player")
			if not is_equal_approx(u.shp, pool):
				check(false, "%s, case %d, step %d: %s shields, expected %s" % [id, n, step, u.shp, pool])
				break
	check(seen.snap >= 100 and seen.recharge >= 100 and seen.empty >= 1, "random cases reached %s" % seen)
	done += 1
