# Issue 4759 (EDA-3, slice E1): the facts behind the boss warning pill and the battle plan card. They say what the enemy flagship
# or the Hunter is about to do, what answers it, and which side of that ship is safe. Every figure is asked of the rules when it is
# read. Everything here is static and changes nothing: not the battle, the run or the random stream (RULEBOOK 9.9).
#
# read() gives {} or the announced Command with its independent cannon, or the cannon alone:
#   kind          &"command" or &"cannon"
#   unit, name    the ship's id, and the Command's or the cannon's name
#   icon, fact    a keel_icons id, and the few words beside it
#   raw           the cannon's damage before shields and armor, 0 for a Command
#   when, rounds  &"in" or &"now" for a Command, &"ready_in", &"ready", &"seeking" or &"locked" for the cannon
#   counter, counter_icon, cut   what to do, and the percent of hull damage Brace stops (0 when the answer is not Brace)
#   say, when_tip the hover: what it does, and when to Brace ("" when Brace is not the answer or this ship cannot do it now)
#
# plan() gives {} or the card for the living boss, else for the Hunter's own ship:
#   kind &"boss" or &"hunter", unit, name, hp, mhp, sh, msh, armor (a share, as it stands now), hunt_clock and hunt_clock_full (only
#   when the run keeps one), form &"front" or &"broadside", kill_zone and side_guns (one gun each, or {}), rear_line, rear_title,
#   rear_turrets (a list of guns), you_deal_pct, and threat: read()'s answer, or a Hunter's best gun. A Hunter's threat has a trait.
#   A gun is {name, icon, fig "2x34", arc, raw}. Only the cannon has a raw figure.
extends RefCounted

const HUD := preload("res://ui/battle/hud_model.gd")
const KEEL := preload("res://ui/battle/icons/keel_icons.gd")

# Command id: icon, fact, counter, counter icon. With no counter the answer is the ship's own Brace.
const COMMANDS := {
	"barrage": ["volley", "ALL SHIPS FIRE", "", ""],
	"hunt": ["torpedo", "TORPEDOES RELOAD", "", ""],
	"surge": ["ram", "RAM AND CLOSE IN", "FIRE NOW", "fire_effect"],
	"iron": ["shield", "SHIELDS REFILL", "FIRE NOW", "fire_effect"],
	"restore": ["repair", "EVERY SHIP REPAIRS", "FINISH HURT SHIPS", "focus"],
}
# The same trims as battle.gd _read_boss_effects, so the hover is the sentence of today's toast. The check compares the two.
const SAY_TRIMS := [[" right now", ""], [" for the rest of this round", ""], [" this round", ""], ["All shields refill", "All enemy shields refill"],
	["and every ship ", "and every enemy ship "], ["its ships", "enemy ships"], ["enemy fire loses", "your fire loses"]]
const CANNON_SAY := "Before shields and armor. Ships next to the target take half."
const LANE := "3-9 HEXES FORWARD"
const BRACE_NEXT_ALTERNATING := "Brace the first ship you move next round. Later ships act after it fires."
const BRACE_NEXT_CLASSIC := "Brace next round. Brace now ends when the round does."
const BRACE_NOW := "Brace this ship now."


static func read(R, picked_id: String, alternating: bool) -> Dictionary:
	var foe = _foe(R)
	if foe == null: return {}
	var ship = _ship(R, picked_id)
	var command := _command(R, foe, ship, alternating)
	var cannon := _cannon(R, foe, ship, alternating)
	if command.is_empty(): return cannon
	if not cannon.is_empty(): command["cannon"] = cannon
	return command


# Both displays use the announced shot ahead of the ordinary availability clock.
static func timing(t: Dictionary) -> Array:
	if t.when == &"locked": return ["BOSS'S", "NEXT TURN"]
	if t.when == &"seeking": return ["NO TARGET", "YET"]
	if t.when == &"ready": return ["CAN FIRE", "ON ACTIVATION"]
	if t.when == &"now": return ["FIRES", "THIS ROUND"]
	return ["READY IN" if t.kind == &"cannon" else "FIRES IN", "%d ROUND%s" % [t.rounds, "" if t.rounds == 1 else "S"]]


static func cannon_tip(cannon: Dictionary) -> String:
	return "%s   %s\n%s" % [cannon.name, " ".join(timing(cannon)), LANE.to_lower()]


# The displayed lock survives a skipped activation. Neither the cooldown nor a possible firing lane is a lock.
static func valid_blast(shot: Dictionary) -> bool:
	if not shot.get("shooter") is String or shot.shooter.is_empty() or not shot.get("due_round") is int or shot.due_round < 1: return false
	if not shot.get("center") is Dictionary: return false
	for axis in ["q", "r"]:
		var n = shot.center.get(axis)
		if not (n is int or n is float) or not is_finite(n) or floorf(n) != n: return false
	return true


static func blast_zone(R, projected: Dictionary, shot: Dictionary) -> String:
	if not valid_blast(shot): return ""
	var d: float = R.hdist(projected, shot.center)   # nearest occupied hex, even when the bow swings over the center
	return "DIRECT" if d == 0 else ("SPLASH" if d == 1 else "")


# Same ceiling as the gun arcs: current armor, shields potentially spent. One shell for the whole footprint.
static func blast_exposure(R, ship: Dictionary, st: Dictionary, shot: Dictionary, shooter: Dictionary, guns: float, cut: float) -> Dictionary:
	if shot.is_empty() or shooter.get("id") != shot.get("shooter") or shooter.get("dead", false): return {}
	var projected: Dictionary = R.posView(ship, st.q, st.r, st.f)
	projected["isSq"] = ship.get("isSq")
	var zone := blast_zone(R, projected, shot)
	if zone.is_empty(): return {}
	# If the view arrived before its damage inputs, the mark still rules out a clearance message.
	if not shooter.has("dmg"): return {"zone": zone, "lethal": false}
	var shell: float = R.novaDamage(shooter, projected, shot.center)
	return {"zone": zone, "lethal": ship.hp > 0 and (shell + guns) * cut >= ship.hp}


static func plan(R, picked_id: String) -> Dictionary:
	var foe = _foe(R)
	if foe == null: return {}
	var ship = _ship(R, picked_id)
	var boss := _is_boss(R, foe)
	# Only the weaknesses this run has found. B.hunter.weak also holds the hidden ones, so nothing here may read it.
	var known: Dictionary = HUD.hunter_info(R, R.TB)
	var cannon: bool = foe.get("ab") == "nova"
	var shell := _shell(R, foe, ship) if cannon else 0.0
	var bow := _guns(R, foe, 0.0)
	var side := _guns(R, foe, 90.0)
	var port := _guns(R, foe, -90.0)
	if _power(foe, port) > _power(foe, side): side = port
	var stern := _guns(R, foe, 180.0)
	var broadside := _power(foe, side) > _power(foe, bow) + shell   # the cannon fires over the bow. Turrets count on both sides
	var zone := _gun(foe, _best(side if broadside else bow))
	if cannon and not broadside:
		zone = {"name": str(R.ABILITIES["nova"]["n"]), "icon": "nova", "fig": str(roundi(shell)), "arc": "F", "raw": roundi(shell)}
	var rear_line := "NO CANNON FIRE" if cannon else ("NO GUNS" if stern.is_empty() else "TURRETS ONLY")
	var threat := read(R, picked_id, R.B.get("alt") != false)
	if not boss:
		if threat.is_empty(): threat = _best_gun_threat(foe, zone)
		threat.merge(_trait(R), threat["kind"] == &"gun")   # a cannon keeps its own sentence, the same as on the pill
	var out := {
		"kind": &"boss" if boss else &"hunter", "unit": str(foe["id"]),
		"name": str(foe["name"]) if boss or str(known.get("name", "")) == "" else str(known["name"]),
		"hp": foe["hp"], "mhp": foe["maxHp"], "sh": foe["shp"], "msh": foe["shMax"], "armor": float(R.effectiveDefenses(foe)["armor"]),
		"form": &"broadside" if broadside else &"front", "kill_zone": zone, "side_guns": _gun(foe, _best(side)),
		"rear_line": rear_line, "rear_title": "SAFE FLANK" if rear_line == "NO GUNS" else "WEAKSPOT",
		"rear_turrets": stern.map(func(w): return _gun(foe, w)),
		"you_deal_pct": _stern_gain(R, foe, ship, known), "threat": threat,
	}
	var clock = R.RUN.get("hunterClock") if R.RUN is Dictionary else null
	if clock is float or clock is int:   # an Eclipse Hunter's clock moves in halves
		out["hunt_clock"] = float(clock)
		out["hunt_clock_full"] = int(R.TB["HUNTER_CLOCK"])
	return out


# ---------------- who ----------------

static func _is_boss(R, u: Dictionary) -> bool:
	return R.jt(R.g(u.get("t"), "boss"))


# The first living boss hull, as the rules pick the ship that gives the Command, else the Hunter's own ship.
static func _foe(R) -> Variant:
	if not R.B is Dictionary or R.jt(R.B.get("over")): return null
	var hunter = null
	for u: Dictionary in R.B["units"]:
		if u["side"] != "enemy" or R.jt(u.get("dead")): continue
		if _is_boss(R, u): return u
		if hunter == null and R.jt(u.get("hunterFlag")): hunter = u
	return hunter


# The ship the advice is for: the picked one, else your first ship still standing. A wing cannot Brace, so it never counts.
static func _ship(R, picked_id: String) -> Variant:
	var ships: Array = R.caps("player")
	for u: Dictionary in ships:
		if str(u["id"]) == picked_id: return u
	return null if ships.is_empty() else ships[0]


# ---------------- the two threats ----------------

static func _command(R, foe: Dictionary, ship, alternating: bool) -> Dictionary:
	var order = R.BOSS_CMD.get(foe["fac"])
	if R.B.get("cmdENext") == null or R.jt(R.B.get("cmdEUsed")) or order == null or not _is_boss(R, foe): return {}
	var look: Array = COMMANDS[str(order["id"])]
	# The First Throat Opens can skip the enemy's turn that would have fired it. It then fires at the next one, so 0 is the floor.
	var rounds := maxi(0, int(R.B["cmdENext"]) - int(R.B["round"]))
	var say := str(R.bossCmdText(order, foe["fac"])).get_slice(". ", 0).trim_suffix(".")
	for trim: Array in SAY_TRIMS: say = say.replace(trim[0], trim[1])
	var out := {"kind": &"command", "unit": str(foe["id"]), "name": str(order["n"]), "icon": look[0], "fact": look[1], "raw": 0,
		"when": &"in" if rounds > 0 else &"now", "rounds": rounds, "counter": look[2], "cut": 0, "counter_icon": look[3],
		"say": say + ".", "when_tip": ""}
	if str(order["id"]) == "hunt" and not _enemy_has_torp(R):
		out["icon"] = "focus"
		out["fact"] = "WEAPONS +%d%%" % _percent(float(R.cmdPow("hunt", 1)))
	if look[2] == "": out.merge(_brace(R, ship, rounds, alternating), true)
	return out


static func _enemy_has_torp(R) -> bool:
	for u_v: Variant in R.alive("enemy"):
		var ws_v: Variant = (u_v as Dictionary).get("weapons") if u_v is Dictionary else null
		if ws_v is Array:
			for w_v: Variant in (ws_v as Array):
				if w_v is Dictionary and str((w_v as Dictionary).get("k", "")) == "torp": return true
	return false


static func _brace(R, ship, rounds: int, alternating: bool) -> Dictionary:
	if ship != null and R.jt(R.g(R.TB.FAC_GATES.get(ship["fac"]), "noBrace")):
		return {"counter": "BREAK RANGE", "counter_icon": "range"}
	var stops: float = 1.0 - R._braceMul0({"braced": true, "fx": ship.get("fx") if ship != null else {}})
	var tip := ""
	if rounds > 0: tip = BRACE_NEXT_ALTERNATING if alternating else BRACE_NEXT_CLASSIC
	elif ship != null and R.canOrder(ship, "brace"): tip = BRACE_NOW
	return {"counter": "BRACE", "counter_icon": "brace", "cut": _percent(stops), "when_tip": tip}


static func _cannon(R, foe: Dictionary, ship, alternating: bool) -> Dictionary:
	if foe.get("ab") != "nova": return {}
	# The cooldown ticks when the enemy's turn starts. In Alternating that is the start of the round. In Classic it comes after your
	# turn, so while you are moving, one more tick is still to come before the enemy fires in this same round.
	var ticks_first: bool = not alternating and R.B.get("side") == "player"
	var rounds := maxi(0, ceili(float(foe["abCd"])) - (1 if ticks_first else 0))
	if rounds == 0 and not ticks_first and not R.canAbility(foe): rounds = 1   # it braced, or it rose this round
	var raw := roundi(_shell(R, foe, ship))
	var out := {"kind": &"cannon", "unit": str(foe["id"]), "name": str(R.ABILITIES["nova"]["n"]), "icon": "nova", "fact": "%d DMG" % raw, "raw": raw,
		"when": &"ready_in" if rounds > 0 else &"ready", "rounds": rounds, "counter": "FLANK REAR", "cut": 0, "counter_icon": "rear",
		"say": CANNON_SAY, "when_tip": ""}
	var shot = R.B.get("locked_blast")
	if shot is Dictionary and valid_blast(shot) and shot.shooter == foe.id and not R.jt(foe.get("fled")) and R._onBoard_raw(shot.center.q, shot.center.r):
		out.when = &"locked"
		out.rounds = maxi(0, int(shot.due_round) - int(R.B.round))
		out.counter = "MOVE CLEAR"
		out.counter_icon = "move"
	elif rounds == 0 and R.daybreakBoss(foe):
		out.when = &"seeking"
	return out


static func _shell(R, foe: Dictionary, ship) -> float:   # a direct hit on that ship
	var target: Dictionary = ship if ship != null else foe
	return R.novaDamage(foe, target, target)


static func _best_gun_threat(foe: Dictionary, gun: Dictionary) -> Dictionary:
	return {"kind": &"gun", "unit": str(foe["id"]), "name": str(gun.get("name", "")), "icon": str(gun.get("icon", "")),
		"fact": "%s DMG" % gun["fig"] if not gun.is_empty() else "", "raw": 0, "when": &"", "rounds": 0, "counter": "HIT REAR", "cut": 0,
		"counter_icon": "rear", "say": "", "when_tip": ""}


# The Hunter's first strength. The map's dossier shows all of them from the first sector, so this tells no secret.
static func _trait(R) -> Dictionary:
	var hunter = HUD.active_hunter(R)
	if hunter is Dictionary and hunter.get("traits") is Array:
		for key in hunter["traits"]:
			var row = R.hunter_entry(R.TB["HUNTER_TRAITS"], key, hunter.get("fac"))
			if row is Dictionary: return {"trait": str(row["n"]), "say": str(row["d"])}
	return {"trait": ""}


# ---------------- guns ----------------

# The ship guns that reach this bearing off the bow. Point defense never fires at a ship, and a gun lost with its section is out.
static func _guns(R, u: Dictionary, bearing: float) -> Array:
	return u["weapons"].filter(func(w): return w["k"] != "flak" and not R.ge(w.get("off"), 99) and R.ARC_BIT.get(w["arc"], 0) & R._arc_bits(bearing) != 0)


static func _power(u: Dictionary, guns: Array) -> float:
	var sum := 0.0
	for w: Dictionary in guns: sum += float(w["shots"]) * float(w["dmg"]) * float(u["dmg"])
	return sum


static func _best(guns: Array) -> Dictionary:   # the heaviest. On a tie a fixed gun goes before a turret
	var best := {}
	var most := 0.0
	for w: Dictionary in guns:
		var power := float(w["shots"]) * float(w["dmg"])
		if power > most or (power == most and best.get("arc") == "T"):
			best = w
			most = power
	return best


static func _gun(u: Dictionary, w: Dictionary) -> Dictionary:
	if w.is_empty(): return {}
	return {"name": str(w["n"]), "icon": KEEL.weapon(str(w["k"])), "fig": "%dx%d" % [int(w["shots"]), roundi(float(w["dmg"]) * float(u["dmg"]))],
		"arc": str(w["arc"]), "raw": 0}


# The percent more hull damage a stern hit does than a bow hit, at the armor it has now, for the ship's gun that gains the least.
static func _stern_gain(R, foe: Dictionary, ship, known: Dictionary) -> int:
	if ship == null: return 0
	# The rules are asked about the ship as you know it. Of the six weaknesses two reach this figure: a thin stern is added to every hit
	# on a ship with the Hunter's mark, and worn engines came off its speed when it was made, which Run Down the Slowest reads.
	var target := foe.duplicate()
	if not _found(R, known, "flank"): target["hunter"] = null
	if R.jt(foe.get("hunter")) and not _found(R, known, "slow"): target["speed"] = _open_speed(R, foe)
	var least := INF
	for w: Dictionary in ship["weapons"]:
		if w["k"] == "flak" or R.jt(w.get("off")): continue
		var armor := float(R.hitArmor(ship, w, foe))
		var on_bow: float = R.dmgMult(ship, w, target, false) * (1.0 - armor)
		var on_stern: float = R.dmgMult(ship, w, target, true, false) * (1.0 - armor / 2.0)
		if on_bow > 0.0: least = minf(least, on_stern / on_bow)
	return 0 if least == INF else _percent(least - 1.0)


static func _found(R, known: Dictionary, key: String) -> bool:   # has this run found that weakness of the Hunter
	var hunter = HUD.active_hunter(R)
	var row = R.hunter_entry(R.TB["HUNTER_WEAK"], key, hunter.get("fac") if hunter is Dictionary else null)
	return known.get("weak", []).any(func(found): return found[0] == str(row["n"]))


# The speed a ship of the Hunter's shows the world: its hull's own, the Hot engines strength, and the larger board's scale over both.
static func _open_speed(R, foe: Dictionary) -> float:
	var strengths = R.B["hunter"].get("traits")
	var speed := float(foe["t"]["sp"]) + (1.0 if strengths is Array and strengths.has("swift") else 0.0)
	return R._map_trial_scale(speed) if R.B.get("mapTrialReady") == true else speed


static func _percent(share: float) -> int:   # rounded down, so it never promises more than the rules give. The sliver undoes 14.999999
	return int(floor(share * 100.0 + 0.000001))
