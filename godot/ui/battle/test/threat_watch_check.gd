# Issue 4759 (EDA-3, slice E1): the boss warning pill and battle plan facts (ui/battle/threat_watch.gd) against the live rules.
# The answers come from what the rules then do: the Command event, the cannon's own shots, real volleys and real gun hits. Every
# read() and plan() below goes through facts(), which asks twice and compares the battle, the run and the random stream.
#   godot --headless --path godot --script res://ui/battle/test/threat_watch_check.gd
extends SceneTree
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "return_value_discarded")
const GUARD := preload("res://tools/ci/check_guard.gd")
const KIT := preload("res://tools/ci/fuzz_kit.gd")
const Watch := preload("res://ui/battle/threat_watch.gd")
const HUD := preload("res://ui/battle/hud_model.gd")
const Keel := preload("res://ui/battle/icons/keel_icons.gd")
const BATTLES := 200
const HUNTERS := 40
const ICONS_FROM_D1 := ["volley", "rear"]   # the deck parts slice draws these two
const FLEETS := {"sunward": ["penitent", "harrow"], "hullbreakers": ["c_marauder", "c_raider"], "glasswrights": ["i_song", "i_blade"],
	"eclipse": ["d_harvester", "d_jackal"], "chorus": ["b_razor", "b_spitter"], "meridian": ["h_vanguard", "h_interdictor"]}

var K
var R:
	get: return K.R
var api:
	get: return K.api
var bad := 0
var said := {}
# what the pill has promised in the battle being played
var owed := false       # it says THIS ROUND, so the next enemy ship to act gives the Command
var strike := 0         # the round the Command was promised for
var loads := 0          # the first round the cannon may fire in
var fired := []         # the rounds the Command was given in
var pill := {}
var at := 1             # the round being played, by the events: one step can end a round after the last enemy ship acts


func _init() -> void:
	GUARD.arm(self, "threat_watch_check")
	K = KIT.new("threat_watch", "res://ui/battle/test/threat_watch_check.gd")
	var err: String = K.load_rules()
	if err != "":
		printerr("FAIL  ", err); quit(2); return
	var sections := [["only static functions, no state, and every word and icon it can say", c_words], ["6 bosses against 6 factions in both modes, opening to round 6", c_walks],
		["%d seeded battles: the pill against what then happens" % BATTLES, c_battles], ["Brace cuts the real volley by the figure on the pill", c_brace],
		["edges: no boss, a dead boss, a wreck that rises, a save, a lost pick", c_edges], ["the plan for 6 bosses", c_bosses], ["the plan for %d seeded Hunters" % HUNTERS, c_hunters],
		["a weakness you have not found changes nothing on the card", c_secrets], ["Sunward wrath fact follows living enemy torpedoes", c_wrath_torp]]
	var only: String = KIT.options().get("only", ""); var done := 0   # -- --only=4,5 plays those sections alone
	for i in sections.size():
		if only != "" and not str(i + 1) in only.split(","): continue
		var was := bad; sections[i][1].call(); done += 1
		var error: String = K._faults.take()
		check(error == "", "the engine reported an error: " + error)
		print("%s  %s" % ["ok  " if bad == was else "BAD ", sections[i][0]])
	K.close()
	print("threat watch 4759: %s, %d of %d sections" % ["PASS" if bad == 0 else "FAIL (%d)" % bad, done, sections.size()])
	quit(0 if bad == 0 and (done == sections.size() or only != "") else 1)


func check(ok: bool, what: String) -> bool:
	if not ok:
		bad += 1
		if bad <= 25: printerr("FAIL  " + what)
	return ok


func floors(rows: Dictionary) -> void:   # a run that never did something has proved nothing about it
	var short: String = K.floors(rows)
	check(short == "", "too few: " + short)


func state() -> String: return var_to_str([R.B, R.RUN, R.META, R.UID, R.rng.rng_s, R.events, api.version, api.phase])


# The one way this file asks. exact compares every byte, otherwise a hash of the same things. The long runs use the hash.
func facts(what: String, picked := "", exact := true) -> Dictionary:
	var before = state() if exact else hash([R.B, R.RUN, R.rng.rng_s])
	var alt: bool = api._alt
	var one: Dictionary = Watch.read(R, picked, alt) if what == "read" else Watch.plan(R, picked)
	var two: Dictionary = Watch.read(R, picked, alt) if what == "read" else Watch.plan(R, picked)
	check(one == two, "%s gives the same answer twice: %s, then %s" % [what, one, two])
	check((state() if exact else hash([R.B, R.RUN, R.rng.rng_s])) == before, "%s leaves the battle, the run and the random stream alone" % what)
	return one


# ---------------------------------------------------------------- battles

func boss_of(fac: String) -> String:
	return R.HULLS.keys().filter(func(id): return R.HULLS[id].get("fac") == fac and R.jt(R.HULLS[id].get("boss")))[0]


func admiral_of(fac: String) -> String: return R.ADMIRALS.keys().filter(func(id): return R.ADMIRALS[id]["fac"] == fac)[0]


func deal(foe: String, mine: String, seed_n: int, more := {}) -> void:   # a boss and one escort against two ships
	var spec := {"seed": seed_n, "kind": "boss", "fac": foe, "enemies": [boss_of(foe), FLEETS[foe][1]], "admiral": admiral_of(mine), "fleet": FLEETS[mine]}
	spec.merge(more, true); K.deal(spec)
	owed = false; strike = 0; loads = 0; fired = []; pill = {}; at = int(R.B["round"])


func toughen(k: float) -> void:   # so a battle lasts long enough to hear the Command and the cannon
	for u in K.P + K.E:
		u["maxHp"] *= k; u["hp"] *= k
		for part in u["sec"].values():
			part["max"] *= k; part["hp"] *= k


func warn() -> void:   # the rules' own warning, in a round when every Command is ready
	R.B["cmdENext"] = null; R.B["cmdEUsed"] = false; R.B["round"] = 3; R.bossCmdTick()


# Files what the call just made did, then what the pill says now.
func note(where: String, events := []) -> void:
	var acted := false; var gave := false
	var boss = K.boss() if K.boss() != null else {}
	for e in events + api.take_events():   # step() hands over its own
		if e["t"] == "round": at = int(e["round"])
		if e["t"] == "activation" and e["side"] == "enemy": acted = acted or not R.jt(api.unit(e["unit"]).get("isSq"))
		if e["t"] == "command" and e["side"] == "enemy":
			gave = true; fired.append(at); K.count("Commands")
			check(owed, "%s: the pill said THIS ROUND before the Command, not %s" % [where, pill])
		if e["t"] == "ability" and e["ab"] == "nova" and e["unit"] == boss.get("id"):
			K.count("cannon shots")
			check(at >= loads, "%s: the cannon fired in round %d, but the pill had said round %d" % [where, at, loads])
	if owed and acted: check(gave, "%s: the pill said THIS ROUND and the next enemy ship to act gave no Command" % where)
	check(fired.size() <= 1, "%s: the Command is given once, not in rounds %s" % [where, fired])
	pill = facts("read", "", false); owed = pill.get("when") == &"now"
	K.count("said " + str(pill.get("when", "nothing")))
	if pill.is_empty(): return
	var now := int(R.B["round"])
	at = now
	if pill["kind"] == &"command":
		check(fired.is_empty(), "%s: the Command is used, but the pill still shows it" % where)
		check(strike == 0 or strike == now + pill["rounds"], "%s: the Command moved from round %d to %d" % [where, strike, now + pill["rounds"]])
		strike = now + pill["rounds"]
		check(pill.has("cannon") == (boss.get("ab") == "nova"), where + ": a Command keeps the cannon clock")
		if not pill.has("cannon"): return
	else:
		check(R.B.get("cmdENext") == null or R.jt(R.B.get("cmdEUsed")), where + ": the announced Command stays visible")
	var cannon: Dictionary = pill.get("cannon", pill)
	check(now + cannon.rounds >= loads, "%s: the cannon moved from round %d to %d" % [where, loads, now + cannon.rounds])
	loads = now + cannon.rounds


# The pill must not be late either: once the enemy's turn has begun in the promised round, the cannon can fire.
func loaded(where: String) -> void:
	var boss = K.boss()
	if boss == null or loads == 0 or int(R.B["round"]) != loads or boss["activated"] or JSON.stringify(boss.get("order")) != "null": return
	if not api._alt and (api.phase != "enemy" or api._c_done.any(func(u): return is_same(u, boss))): return
	if int(boss.get("abCd", 0)) == 0 or pill.get("kind") == &"cannon":
		check(R.canAbility(boss), "%s: the pill said the cannon loads by round %d, but it is not ready" % [where, loads]); K.count("cannon loaded on time")


func play(where: String, rounds: int, dice: RandomNumberGenerator) -> void:   # with no dice your ships only end their turns
	note(where)
	for _i in 200:
		if api.phase not in ["player", "enemy"] or int(R.B["round"]) > rounds: break
		if api.phase == "enemy":
			loaded(where); note(where, api.step()); continue
		var waiting: Array = api._pendingP() if api._alt else R.caps("player")
		for u in waiting.slice(0, 1) if api._alt else waiting:
			if dice != null: order(u, dice, where)
			if api._alt and api.phase == "player" and not R.jt(u.get("activated")):
				api.end_activation(u["id"]); note(where)
		if not api._alt and api.phase == "player":
			api.end_turn(); note(where)
	if K.boss() != null and strike > 0 and int(R.B["round"]) > strike and not R.jt(R.B.get("over")):
		check(fired == [strike], "%s: the Command was promised for round %d and came in %s" % [where, strike, fired])


func order(u, dice: RandomNumberGenerator, where: String) -> void:
	var what := dice.randi_range(0, 5)
	if what == 0:
		if api.order(u["id"], "brace"): K.count("braces")
		note(where); return
	if what < 3: return
	if what == 5:
		var ways: Array = api.reach(u["id"])
		if not ways.is_empty(): api.move(u["id"], ways[dice.randi_range(0, ways.size() - 1)]); note(where)
	for i in u["weapons"].size():
		if api.phase != "player" or R.jt(u.get("dead")) or R.jt(u.get("activated")): return
		for t in R.caps("enemy"):
			if api.can_fire(u["id"], i, t["id"]):
				api.fire(u["id"], i, t["id"]); note(where); break


# ---------------------------------------------------------------- 1. the words

func c_words() -> void:
	for m in (Watch as GDScript).get_script_method_list(): check(int(m["flags"]) & METHOD_FLAG_STATIC != 0, "%s is static" % m["name"])
	check((Watch as GDScript).get_script_property_list().filter(func(p): return int(p["usage"]) & PROPERTY_USAGE_SCRIPT_VARIABLE != 0).is_empty(), "it keeps no state")
	var toast := toast_lines()
	var want := {"barrage": ["ALL SHIPS FIRE", "BRACE"], "hunt": ["TORPEDOES RELOAD", "BRACE"], "surge": ["RAM AND CLOSE IN", "FIRE NOW"], "iron": ["SHIELDS REFILL", "FIRE NOW"], "restore": ["EVERY SHIP REPAIRS", "FINISH HURT SHIPS"]}
	for fac in K.FACTIONS:
		deal(fac, "sunward", 1); warn()
		var o: Dictionary = facts("read"); var c: Dictionary = R.BOSS_CMD[fac]
		check([o["fact"], o["counter"]] == want[c["id"]] and o["name"] == c["n"] and o["unit"] == K.boss()["id"] and o["raw"] == 0, "the %s Command: %s" % [fac, o])
		check(o["say"] == toast[fac] and o["say"].length() > 20, "its sentence is the one in battle.gd: %s, not %s" % [o["say"], toast[fac]])
		check((o["cut"] == 40) == (o["counter"] == "BRACE") and (o["when_tip"] != "") == (o["counter"] == "BRACE"), "only Brace has a figure and a when: %s" % o)
		var cannon: bool = R.HULLS[boss_of(fac)]["ab"] == "nova"
		R.B["cmdEUsed"] = true
		var after: Dictionary = facts("read")
		check(o.get("cannon", {}) == after, fac + ": spending the Command leaves the same cannon")
		check(after.is_empty() != cannon, "after the Command only a ship with a cannon is a threat: %s" % after)
		if cannon:
			check(after["fact"] == "%d DMG" % after["raw"] and after["counter"] == "FLANK REAR" and after["cut"] == 0 and after["say"] == "Before shields and armor. Ships next to the target take half.", "the cannon: %s" % after)
			check(after["raw"] == real_shell(K.boss(), K.P[0]), "%d DMG is what a direct hit does to a ship with no shields or armor: %d" % [after["raw"], real_shell(K.boss(), K.P[0])])
		for id in [o["icon"], o["counter_icon"], after.get("icon", "nova"), after.get("counter_icon", "rear"), facts("plan")["kill_zone"]["icon"]]:
			check(Keel.has_glyph(id) or id in ICONS_FROM_D1, "the icon %s exists" % id)


# The sentences the battle screen itself makes. It stays out of the tree, so no scene is built.
func toast_lines() -> Dictionary:
	var screen = load("res://scenes/battle/battle.gd").new(); screen.api = api; screen.TBL = R.TB
	var lines: Dictionary = screen._read_boss_effects().duplicate(); screen.free()
	return lines


func real_shell(foe: Dictionary, ship: Dictionary) -> int:
	var was: Dictionary = R.B.duplicate(true); var hull := 0
	bare(ship); ship["armor"] = 0.0; foe["crit"] = -1000; foe["abCd"] = 0; ship["fx"] = {}
	K.put(foe, 14, 8, 3); K.put(ship, 8, 8, 0); K.put(K.P[1], 2, 2, 0); R.events.clear()
	check(R.useAbility(foe, {"hex": {"q": 8, "r": 8}}), "the cannon fires")
	for e in R.events:
		if e["t"] == "hit" and e["target"] == ship["id"]: hull += int(e["hull"])
	back(was)
	return hull


func bare(u: Dictionary) -> void: u.merge({"shp": 0, "shMax": 0, "sh": [0, 0, 0, 0], "hp": 1e9, "maxHp": 1e9}, true)


func back(was: Dictionary) -> void:   # the battle as it was, in the same ship dictionaries
	for old in was["units"]:
		for u in R.B["units"]:
			if u["id"] == old["id"]: u.clear(); u.merge(old)
	R.events.clear()


# ---------------------------------------------------------------- 2 and 3. what the pill says and what then happens

func c_walks() -> void:
	K.seen = {}
	for foe in K.FACTIONS:
		for mine in K.FACTIONS:
			for alt in [true, false]:
				deal(foe, mine, 7, {"alt": alt}); toughen(40.0); play("%s boss, %s, %s" % [foe, mine, "Alternating" if alt else "Classic"], 6, null)
				check(fired.size() == 1, "%s boss against %s: the Command came once by round 6: %s" % [foe, mine, fired])
	floors({"Commands": 72, "said in": 72, "said now": 72, "said ready_in": 60, "said ready": 60, "said nothing": 60, "cannon shots": 12, "cannon loaded on time": 20})


func c_battles() -> void:
	K.seen = {}
	for seed_n in BATTLES:
		var dice := RandomNumberGenerator.new(); dice.seed = seed_n
		var foe: String = K.FACTIONS[seed_n % 6]; var mine: String = K.FACTIONS[(seed_n / 6 + seed_n) % 6]
		deal(foe, mine, seed_n + 100, {"alt": seed_n % 4 < 2, "fleet": K.hulls(mine, 2, dice), "enemies": [boss_of(foe)] + K.hulls(foe, 1, dice)})
		toughen(1.0 if seed_n % 5 == 0 else 20.0)
		if seed_n % 10 == 0: K.E[0]["hp"] = 30   # this boss falls early, some of them between the warning and the strike
		play("seed %d" % seed_n, 4, dice)   # both are settled by then
		if R.jt(R.B.get("over")): K.count("battles that ended")
		if strike > 0 and fired.is_empty() and K.boss() == null: K.count("bosses that fell before the strike")
	floors({"Commands": 120, "said in": 200, "said now": 400, "said ready_in": 200, "said ready": 400, "cannon shots": 30, "cannon loaded on time": 40, "braces": 60, "battles that ended": 15, "bosses that fell before the strike": 3})


# ---------------------------------------------------------------- 4. Brace

# One ship under the Meridian volley, with the enemy guns held back until the strike. brace is "", "warned" or "strike".
func volley(admiral: String, hull: String, alt: bool, brace: String, fx := {}) -> Dictionary:
	deal("meridian", R.ADMIRALS[admiral]["fac"], 5, {"admiral": admiral, "fleet": [hull], "enemies": ["h_boss"], "alt": alt})
	var ship: Dictionary = K.P[0]; var boss: Dictionary = K.E[0]; var guns: Array = boss["weapons"]
	bare(ship); ship["fx"].merge(fx, true); boss["weapons"] = []; boss["ab"] = null; boss["speed"] = 0; boss["turns"] = 0; boss["mp"] = 0
	K.put(boss, 12, 8, 3); K.put(ship, 8, 8, 0); warn()
	var out := {"warned": facts("read", ship["id"])}
	if brace == "warned": check(api.order(ship["id"], "brace"), "it braces in the warning round")
	next_round(ship)
	out["strike"] = facts("read", ship["id"])
	if brace == "strike": out["took"] = api.order(ship["id"], "brace")
	elif alt: api.end_activation(ship["id"])
	if not alt: api.end_turn()
	out["after"] = facts("read", ship["id"])
	for w in guns: w["dmg"] *= 1000.0; w["acc"] = 1000
	boss["weapons"] = guns; boss["crit"] = -1000; ship["hexMoved"] = 1   # neither still nor evading, braced or not
	R.rng.rnd_seed(11); R.events.clear(); R.bossCmdFire()   # what the first enemy ship to act does first
	out["hull"] = 0.0; out["hits"] = 0
	for e in R.events:
		if e["t"] == "hit" and e["target"] == ship["id"]: out["hull"] += float(e["hull"]); out["hits"] += 1
	return out


func next_round(ship: Dictionary) -> void:
	var at: int = R.B["round"]
	if api.phase == "player":
		if api._alt: api.end_activation(ship["id"])
		else: api.end_turn()
	for _i in 9:
		if int(R.B["round"]) == at: api.step()
	check(int(R.B["round"]) == at + 1 and api.phase == "player", "the next round begins")


func c_brace() -> void:
	for row in [[admiral_of("sunward"), "penitent", {}, 40], ["khepra", "d_harvester", {}, 55], [admiral_of("chorus"), "b_razor", {"bracePlus": 0.25}, 65], [admiral_of("hullbreakers"), "c_marauder", {"bracePlus": 0.3, "wallPlus": 0.4}, 85]]:
		for alt in [true, false]:
			var who := "%s in %s" % [row[1], "Alternating" if alt else "Classic"]
			var open := volley(row[0], row[1], alt, "", row[2]); var held := volley(row[0], row[1], alt, "strike", row[2]); var early := volley(row[0], row[1], alt, "warned", row[2])
			check(open["hits"] > 1 and open["hits"] == held["hits"] and open["hits"] == early["hits"], "%s: the same volley lands three times: %s" % [who, [open["hits"], held["hits"], early["hits"]]])
			check(held["took"] and held["strike"]["cut"] == row[3] and held["warned"]["cut"] == row[3], "%s: the pill says %d%%: %s" % [who, row[3], held["strike"]])
			check(absf(100.0 * (1.0 - held["hull"] / open["hull"]) - row[3]) < 0.05, "%s: Brace in the strike round saves %.2f%%, the pill says %d%%" % [who, 100.0 * (1.0 - held["hull"] / open["hull"]), row[3]])
			check(early["hull"] == open["hull"], "%s: Brace in the warning round saves nothing: %.0f of %.0f" % [who, early["hull"], open["hull"]])
			check([open["warned"]["when"], open["warned"]["rounds"], open["strike"]["when"], open["strike"]["rounds"]] == [&"in", 1, &"now", 0], "%s: in 1 round, then this round" % who)
			check(open["warned"]["when_tip"] == ("Brace the first ship you move next round. Later ships act after it fires." if alt else "Brace next round. Brace now ends when the round does."), "%s: the warning says when to Brace: %s" % [who, open["warned"]["when_tip"]])
			check(open["strike"]["when_tip"] == "Brace this ship now." and held["after"]["when_tip"] == "", "%s: the strike says now, and nothing once it has braced" % who)
	deal("meridian", "glasswrights", 5, {"fleet": ["i_song", "warden"]}); warn()
	var glass: Dictionary = facts("read", K.P[0]["id"]); var escort: Dictionary = facts("read", K.P[1]["id"])
	check([glass["counter"], glass["cut"], glass["when_tip"]] == ["BREAK RANGE", 0, ""] and not api.order(K.P[0]["id"], "brace"), "a Glasswright cannot Brace, so it is never told to: %s" % glass)
	check([escort["counter"], escort["cut"]] == ["BRACE", 40], "the ship beside it can: %s" % escort)


# ---------------------------------------------------------------- 5. edges

func check_blast(foe: Dictionary) -> void:
	var shot: Dictionary = api.view().locked_blast
	var before := state()
	var ship: Dictionary = K.P[0].duplicate()
	var pose := {"q": 12, "r": 8, "f": 0}
	# Independent oracle: enumerate both occupied hexes and compare the ceiling with one real shell.
	for cls in ["Frigate", "Dreadnought"]:
		ship.cls = cls
		for facing in 6:
			for q in range(9, 16):
				pose.merge({"q": q, "f": facing}, true)
				var projected: Dictionary = R.stateView(ship, pose)
				var d := 99.0
				for h in R.footOf(projected): d = minf(d, R.hdist(h, shot.center))
				var zone := "DIRECT" if d == 0 else ("SPLASH" if d == 1 else "")
				var raw: float = R.novaDamage(foe, projected, shot.center)
				for extra in [0, 1]:
					ship.hp = raw * 0.75 + extra
					for guns in [0.0, 2.0]:
						var hit := Watch.blast_exposure(R, ship, pose, shot, foe, guns, 0.75)
						check(hit.get("zone", "") == zone and hit.get("lethal", false) == (d <= 1 and (extra == 0 or guns > 0)),
							"one shell, armor and gun ceiling at %s facing %d, %s" % [cls, facing, pose])
	pose.q = 12
	for invalid in [{}, {"shooter": foe.id, "center": shot.center}, {"shooter": foe.id, "center": {}, "due_round": 1}]:
		check(Watch.blast_exposure(R, ship, pose, invalid, foe, 0, 1).is_empty(), "no substitute for an announced shot")
	check(state() == before, "reading the lock leaves the battle, run, RNG, events and API version alone")


func c_edges() -> void:
	for alt in [true, false]:
		deal("sunward", "sunward", 3, {"alt": alt})
		var opening := facts("read")
		check(Watch.timing(opening.get("cannon", opening)) == ["NO TARGET", "YET"], "a loaded Daybreak cannot fire an opening shell")
		warn()
		var foe: Dictionary = K.boss()
		var cd1_want := ["READY IN", "1 ROUND"] if alt else ["NO TARGET", "YET"]
		foe.abCd = 1
		var both := facts("read")
		check(both.rounds == 1 and both.cannon.rounds == int(alt) and Watch.timing(both.cannon) == cd1_want and facts("plan").threat == both, "only Classic ticks before the next activation")
		foe.abCd = 0
		var both0 := facts("read")
		check(Watch.timing(both0) == Watch.timing(both) and both0.counter == both.counter and Watch.timing(both0.cannon) == ["NO TARGET", "YET"] and facts("plan").threat == both0, "loaded Daybreak seeks under warning")
		foe.abCd = 1
		for due in [3, 4]:
			R.B.locked_blast = {"shooter": foe.id, "center": {"q": 12, "r": 8}, "due_round": due}
			var locked := facts("read")
			check(Watch.timing(locked) == Watch.timing(both) and locked.counter == both.counter, "the Command keeps its own clock and counter")
			check(Watch.timing(locked.cannon) == ["BOSS'S", "NEXT TURN"] and locked.cannon.rounds == due - 3 and locked.cannon.counter == "MOVE CLEAR", "the marked shell has its own clock even before ready")
			check(facts("plan").threat == locked, "the plan and pill agree on both threats")
		check_blast(foe)
		for bad_shot in ["bad", 7, {}, {"shooter": foe.id, "center": {"q": 12.5, "r": 8}, "due_round": 4}, {"shooter": foe.id, "center": {"q": 99, "r": 8}, "due_round": 4}, {"shooter": K.E[1].id, "center": {"q": 12, "r": 8}, "due_round": 4}]:
			R.B.locked_blast = bad_shot
			var rej := facts("read")
			check(Watch.timing(rej) == Watch.timing(both) and rej.counter == both.counter and Watch.timing(rej.cannon) == cd1_want and rej.cannon.counter == "FLANK REAR" and facts("plan").threat == rej, "invalid lock ignored: %s" % [bad_shot])
		R.B.locked_blast = {"shooter": foe.id, "center": {"q": 12, "r": 8}, "due_round": 4}; foe.fled = true
		var fled_r := facts("read")
		check(Watch.timing(fled_r.cannon) == cd1_want and fled_r.cannon.counter == "FLANK REAR", "fled Daybreak ignores lock")
		foe.erase("fled"); R.B.erase("locked_blast")
		foe.abCd = 0
		R.giveOrder(foe, "brace")
		R.B.side = "enemy"
		check(facts("read").cannon.rounds == 1 and facts("read").when == &"in", "Brace delays only the cannon")
		if alt:
			foe.braced = false
			R.B.tree = [{"k": "firstThroat", "key": "matriarch:C:0:0"}]
			K.P[0].activated = true
		R.aiUnit(foe)
		R.startSideTurn("enemy")
		check(R.canAbility(foe) and Watch.timing(facts("read").cannon) == ["NO TARGET", "YET"], "after a skip or Brace a loaded Daybreak has no announced shot")
		foe.dead = true
		check(facts("read").is_empty(), "death clears both clocks")
		deal("sunward", "sunward", 3, {"alt": alt}); foe = K.boss()
		R.B.cmdENext = null; R.B.cmdEUsed = true; R.B.round = 4; R.B.side = "player"; R.B.erase("locked_blast"); foe.erase("noNovaTarget")
		for row in [[1, cd1_want], [0, ["NO TARGET", "YET"]]]:
			foe.abCd = row[0]; var solo := facts("read")
			check(solo.kind == &"cannon" and Watch.timing(solo) == row[1] and facts("plan").threat == solo, "round 4 unlocked Daybreak cd=%d" % row[0])
		for due in [4, 5]:
			R.B.locked_blast = {"shooter": foe.id, "center": {"q": 12, "r": 8}, "due_round": due}; var solo_lk := facts("read")
			check(Watch.timing(solo_lk) == ["BOSS'S", "NEXT TURN"] and solo_lk.rounds == due - 4 and solo_lk.counter == "MOVE CLEAR" and facts("plan").threat == solo_lk, "round 4 valid lock due %d" % due)
	K.deal({"seed": 3, "admiral": admiral_of("sunward"), "fleet": FLEETS["sunward"], "fac": "meridian", "enemies": FLEETS["meridian"]}); uncrown()
	check(facts("read").is_empty() and facts("plan").is_empty(), "no boss and no Hunter, no threat")
	var held = R.B; R.B = null
	check(Watch.read(R, "", true).is_empty() and Watch.plan(R, "").is_empty(), "no battle, no threat")
	R.B = held
	deal("meridian", "sunward", 3); warn()
	var boss: Dictionary = K.boss(); var first: Dictionary = facts("read", K.P[0]["id"])
	for picked in ["", "no such ship", K.E[1]["id"]]: check(facts("read", picked) == first, "with the pick %s the advice is for your first ship" % picked)
	K.P[0]["dead"] = true
	check(facts("read", K.P[0]["id"]) == facts("read", K.P[1]["id"]), "a picked ship that died hands over to the next")
	K.P[1]["dead"] = true
	var none: Dictionary = facts("read"); var card: Dictionary = facts("plan")
	check([none["counter"], none["cut"], none["when"]] == ["BRACE", 40, &"in"] and card["you_deal_pct"] == 0 and card["kill_zone"]["raw"] > 0, "with no ship left it still answers: %s" % none)
	for u in K.P: u["dead"] = false
	# the boss falls between the warning and the strike, and as a wreck that is due to rise
	boss["dead"] = true; boss["riseAt"] = 4
	check(facts("read").is_empty() and facts("plan").is_empty(), "a dead boss threatens nothing, rising or not")
	boss["dead"] = false; boss["risen"] = 3; R.B["cmdEUsed"] = true
	check(not R.canAbility(boss) and [facts("read")["when"], facts("read")["rounds"]] == [&"ready_in", 1], "a ship that rose this round fires no cannon until the next: %s" % facts("read"))
	boss.erase("risen"); boss["braced"] = true
	check(not R.canAbility(boss) and [facts("read")["when"], facts("read")["rounds"]] == [&"ready_in", 1], "a braced boss loads next round: %s" % facts("read"))
	boss["braced"] = false; boss["abCd"] = 2
	check([facts("read")["when"], facts("read")["rounds"]] == [&"ready_in", 2], "2 rounds to load")
	R.B["cmdEUsed"] = false; R.B["round"] = 6
	check([facts("read")["kind"], facts("read")["when"], facts("read")["rounds"]] == [&"command", &"now", 0], "a skipped strike is still due: %s" % facts("read"))
	R.B["over"] = true
	check(facts("read").is_empty() and facts("plan").is_empty(), "nothing after the battle")
	# Classic: the cooldown ticks after your turn, so 1 left means the cannon can fire in this round
	deal("meridian", "sunward", 3, {"alt": false}); R.B["cmdEUsed"] = true; boss = K.boss(); boss["abCd"] = 1
	check(facts("read")["when"] == &"ready", "Classic, your turn, 1 left: %s" % facts("read"))
	check(facts("plan")["threat"] == facts("read"), "Classic: the card and the pill give one threat")
	api.end_turn()
	check(R.canAbility(boss), "and the cannon can fire in that same round")
	boss["abCd"] = 1
	check([facts("read")["when"], facts("read")["rounds"]] == [&"ready_in", 1], "Classic, their turn, 1 left: %s" % facts("read"))
	# a save from the warning round, opened by fresh rules
	api.round_saves = true
	deal("meridian", "eclipse", 9, {"admiral": "khepra"}); warn(); api.round_saves = true; api._round_capture()
	var id: String = K.P[0]["id"]; var before := [facts("read", id), facts("plan", id)]; var save: Dictionary = api.take_round_snapshot()
	var fresh = KIT.API.new(); fresh.load_rules()
	check(not save.is_empty() and fresh.restore_round(save["bytes"], save["size"], save["fp"]) == "", "the save opens")
	check([Watch.read(fresh.R, id, true), Watch.plan(fresh.R, id)] == before and before[0]["when"] == &"in" and before[0]["cut"] == 55, "a loaded battle says the same: %s" % before[0])
	api.round_saves = false


func uncrown() -> void: K.E[0]["t"]["boss"] = false; K.E[0]["boss"] = false   # the kit marks the first enemy as a boss


# ---------------------------------------------------------------- 6. the plan

# Which guns can hit a ship at this bearing off the bow. The board says where that is and the rules say who can fire. No hex next to a
# ship lies straight off its side, so a gun with a range of 1 is asked at 2: this is about the arc.
func reaches(foe: Dictionary, ship: Dictionary, bearing: float) -> Array:
	var was := [ship["q"], ship["r"], ship.get("dead")]; var out := []
	for w in foe["weapons"]:
		w["fired"] = false; w["cdLeft"] = 0; w["r"] = maxf(w["r"], 2)
		for h in R.boardHexes():
			ship["q"] = int(h["q"]); ship["r"] = int(h["r"])
			if absf(absf(R.relAng(foe, ship)) - absf(bearing)) < 0.5 and (absf(bearing) in [0.0, 180.0] or signf(R.relAng(foe, ship)) == signf(bearing)) and R.canFire(foe, w, ship):
				out.append(w); break
	ship["q"] = was[0]; ship["r"] = was[1]
	return out


func total(foe: Dictionary, guns: Array) -> float: return guns.reduce(func(sum, w): return sum + w["shots"] * w["dmg"] * foe["dmg"], 0.0)
func figure(foe: Dictionary, w: Dictionary) -> String: return "%dx%d" % [w["shots"], roundi(w["dmg"] * foe["dmg"])]


func heaviest(foe: Dictionary, guns: Array) -> Array:   # the figures that may stand for these guns: more than one on a tie
	var most := 0.0
	for w in guns: most = maxf(most, w["shots"] * w["dmg"])
	return guns.filter(func(w): return w["shots"] * w["dmg"] == most).map(func(w): return figure(foe, w))


# The percent more a real stern shot does than a real bow shot, for the gun that gains the least. No shields, no crits, every shot the
# same dice, and the guns a million times as strong so that whole hull points hide nothing. The card is about the armor as it stands,
# so acid that strips armor hit by hit is held back.
func real_gain(foe_id: String, ship_id: String) -> float:
	var was: Dictionary = R.B; var least := INF
	var count: int = api.unit(ship_id)["weapons"].size()
	for i in count:
		var hull := []
		for stern in [false, true]:
			R.B = was.duplicate(true)
			var foe: Dictionary = api.unit(foe_id); var ship: Dictionary = api.unit(ship_id); var w: Dictionary = ship["weapons"][i]
			if w["k"] == "flak": break
			for u in R.B["units"]:
				if not is_same(u, foe) and not is_same(u, ship): u["dead"] = true
			var full: float = foe["hp"] / foe["maxHp"]; bare(foe); foe["maxHp"] = 1e12; foe["hp"] = 1e12 * full; foe["fold"] = null; foe["intercepts"] = 0
			foe["q"] = 12; foe["r"] = 8; foe["facing"] = 0 if stern else 3
			var gap := int(mini(3, w["r"])); ship["crit"] = -1000; w["acc"] = 1000; w["dmg"] *= 1e6; w["shred"] = 0; w["fired"] = false; w["cdLeft"] = 0
			ship["r"] = 8; ship["q"] = 12 - gap - (0 if stern or not R.TWO_HEX_CLS.has(foe["cls"]) else 1)
			for f in 6:
				ship["facing"] = f
				if R.canFire(ship, w, foe): break
			var sum := 0.0; R.rng.rnd_seed(21); R.events.clear()
			check(R.shieldQuad(foe, ship) == (2 if stern else 0) and R.fireWeapon(ship, i, foe), "%s fires at the %s" % [w["n"], "stern" if stern else "bow"])
			for e in R.events:
				if e["t"] == "hit" and e["target"] == foe_id: sum += float(e["hull"])
			hull.append(sum)
		if hull.size() == 2 and check(hull[0] > 100.0, "the shot at the bow lands: %s" % [hull]): least = minf(least, hull[1] / hull[0])
	R.B = was; R.events.clear()
	return 100.0 * (least - 1.0)


# Everything on the card against the rules. Returns the card.
func card(where: String, foe: Dictionary, ship: Dictionary) -> Dictionary:
	var o: Dictionary = facts("plan", ship["id"])
	if not check(not o.is_empty() and o["unit"] == foe["id"], "%s: a card for the right ship" % where): return {}
	check([o["hp"], o["mhp"], o["sh"], o["msh"]] == [foe["hp"], foe["maxHp"], foe["shp"], foe["shMax"]] and is_equal_approx(o["armor"], R.effectiveDefenses(foe)["armor"]), "%s: hull, shield and armor as they stand" % where)
	var was: Dictionary = R.B.duplicate(true)
	foe.merge({"braced": false}, true); foe.erase("risen"); R.B["terrain"] = {}; R._tc = {}; K.put(foe, 11, 8, 3)
	var fore := reaches(foe, ship, 0.0); var left := reaches(foe, ship, -90.0); var right := reaches(foe, ship, 90.0); var aft := reaches(foe, ship, 180.0)
	var side := left if total(foe, left) > total(foe, right) else right
	var shell := 0.0
	if foe.get("ab") == "nova":
		shell = R.novaDamage(foe, ship, ship)
		check(R.novaTargets(foe).size() > 5 and R.novaTargets(foe).all(func(h): return absf(R.relAng(foe, h)) < 61.0), "%s: the cannon reaches over the bow only" % where)
	back(was)
	var broadside := total(foe, side) > total(foe, fore) + shell
	check(o["form"] == (&"broadside" if broadside else &"front"), "%s: %s, side %.1f and front %.1f" % [where, o["form"], total(foe, side), total(foe, fore) + shell])
	if shell > 0.0 and not broadside: check(o["kill_zone"]["raw"] == roundi(shell) and o["kill_zone"]["name"] == "Spinal cannon", "%s: the kill zone is the cannon: %s" % [where, o["kill_zone"]])
	else: check(o["kill_zone"].get("fig") in heaviest(foe, side if broadside else fore) or (side if broadside else fore).is_empty(), "%s: the kill zone is its heaviest gun there: %s" % [where, o["kill_zone"]])
	check(o["side_guns"].is_empty() if side.is_empty() else o["side_guns"]["fig"] in heaviest(foe, side), "%s: the side guns: %s" % [where, o["side_guns"]])
	check(o["rear_turrets"].map(func(g): return g["name"] + g["fig"]) == aft.map(func(w): return w["n"] + figure(foe, w)), "%s: the guns that reach the stern: %s" % [where, o["rear_turrets"]])
	check(o["rear_line"] == ("NO CANNON FIRE" if shell > 0.0 else ("NO GUNS" if aft.is_empty() else "TURRETS ONLY")), "%s: %s" % [where, o["rear_line"]])
	check((o["rear_title"] == "SAFE FLANK") == (aft.is_empty() and shell == 0.0) and o["rear_title"] in ["SAFE FLANK", "WEAKSPOT"], "%s: %s with %d guns on the stern" % [where, o["rear_title"], aft.size()])
	K.count("form " + str(o["form"])); K.count("line " + o["rear_line"])
	return o


func deals(where: String, o: Dictionary, foe: Dictionary, ship: Dictionary) -> void:
	var gain := real_gain(foe["id"], ship["id"])
	check(o["you_deal_pct"] <= gain + 0.001 and gain < o["you_deal_pct"] + 1.001, "%s: the card says +%d%% and real shots give +%.2f%%" % [where, o["you_deal_pct"], gain])
	K.count("real stern and bow pairs")


func c_bosses() -> void:
	K.seen = {}
	var admirals := {"sunward": "malek", "hullbreakers": "sable", "chorus": "razormaw", "eclipse": "anuket"}   # four with a rear bonus
	for foe_fac in K.FACTIONS:
		for mine in K.FACTIONS:
			deal(foe_fac, mine, 13, {"admiral": admirals.get(mine, admiral_of(mine))})
			var foe: Dictionary = K.boss(); var where := "%s boss, %s" % [foe_fac, mine]
			var o := card(where, foe, K.P[0]); deals(where, o, foe, K.P[0])
			check(o["kind"] == &"boss" and o["name"] == foe["name"] and o["threat"] == facts("read", K.P[0]["id"]), "%s: the card and the pill give one threat" % where)
			check((o["rear_title"] == "SAFE FLANK") == (foe_fac == "hullbreakers") and o["form"] == &"front" and not o.has("hunt_clock"), "%s: only the Battle-barge has a bare stern: %s" % [where, o["rear_title"]])
			if mine != foe_fac: continue
			for armor in [0.0, 0.5, 0.8]:
				foe["armor"] = armor; deals("%s at armor %.2f" % [where, armor], facts("plan", K.P[0]["id"]), foe, K.P[0])
			var high: int = facts("plan", K.P[0]["id"])["you_deal_pct"]; foe["shredded"] = 0.15
			check(facts("plan", K.P[0]["id"])["you_deal_pct"] < high, "%s: armor lost to a hit is off the card" % where); deals(where + ", shredded", facts("plan", K.P[0]["id"]), foe, K.P[0])
			foe["sec"]["prow"]["hp"] = 1.0; foe["sec"]["mid"]["hp"] = 1.0; R.damageSection(foe, "prow", 9, null); R.damageSection(foe, "mid", 9, null)
			var hurt: Dictionary = facts("plan", K.P[0]["id"])
			check(hurt["side_guns"].get("arc", "T") == "T" and hurt["kill_zone"].get("arc", "T") == ("F" if foe.get("ab") == "nova" else "T"), "%s: guns lost with their section are off the card: %s" % [where, hurt["kill_zone"]])
	R.RUN["hunterClock"] = 2.5
	check(facts("plan")["hunt_clock"] == 2.5 and facts("plan")["hunt_clock_full"] == 4, "the run's Hunter clock, half steps and all")
	floors({"real stern and bow pairs": 60, "line NO GUNS": 6, "line TURRETS ONLY": 12, "line NO CANNON FIRE": 18})


func c_hunters() -> void:
	K.seen = {}
	for n in HUNTERS:
		var dice := RandomNumberGenerator.new(); dice.seed = 900 + n
		var foe_fac: String = K.FACTIONS[n % 6]; var mine: String = K.FACTIONS[(n / 6 + n + 1) % 6]; var weak: Array = R.TB["HUNTER_WEAK"].keys()
		var hidden: Array = weak.filter(func(_k): return dice.randf() < 0.5); var found: Array = hidden.filter(func(_k): return dice.randf() < 0.4)
		var traits: Array = R.TB["HUNTER_FAC"][foe_fac]["traits"]
		var hunter := {"fac": foe_fac, "name": "Valk", "title": "Marshal", "epithet": "the Late", "persona": "proud", "traits": [traits[n % traits.size()], traits[(n + 1) % traits.size()]], "weak": hidden, "revealed": found, "adapt": ["armor"] if n % 3 == 0 else [], "scars": n % 4}
		var mine_ids: Array = K.hulls(mine, 2, dice)
		K.deal({"seed": n + 300, "admiral": R.ADMIRALS.keys().filter(func(id): return R.ADMIRALS[id]["fac"] == mine)[n % 4], "fleet": mine_ids, "fac": foe_fac, "enemies": K.hulls(foe_fac, 3, dice), "hunter": hunter}); uncrown()
		var foe: Dictionary = K.E.filter(func(u): return R.jt(u.get("hunterFlag")))[0]; var ship: Dictionary = K.P[0]; var where := "Hunter %d, %s in %s against %s" % [n, foe_fac, foe["tpl"], ship["tpl"]]
		var o := card(where, foe, ship); if o.is_empty(): continue
		var tip: Dictionary = o["threat"]; var strength = R.TB["HUNTER_TRAITS"][hunter["traits"][0]]
		check(o["kind"] == &"hunter" and o["name"] == "Marshal Valk the Late", "%s: his name: %s" % [where, o["name"]])
		check([tip["kind"], tip["counter"], tip["name"], tip["fact"], tip["trait"], tip["say"]] == [&"gun", "HIT REAR", o["kill_zone"]["name"], o["kill_zone"]["fig"] + " DMG", strength["n"], strength["d"]], "%s: his best gun and strength: %s" % [where, tip])
		# with a hidden thin stern the real hit is harder than the card says. Once found, the card says it all
		if not "flank" in hidden: R.B["hunter"]["weak"].append("flank")
		if not "flank" in found:
			check(real_gain(foe["id"], ship["id"]) > o["you_deal_pct"] + 5.0, "%s: the thin stern is real" % where)
			R.hunterTrip("flank"); check(facts("plan", ship["id"])["you_deal_pct"] > o["you_deal_pct"] + 5, "%s: and it counts once found" % where); K.count("thin sterns found")
		deals(where, facts("plan", ship["id"]), foe, ship)
		foe["ab"] = "nova"; var armed: Dictionary = facts("plan", ship["id"])["threat"]   # no Hunter flies a cannon today. One that did would match the pill
		check(armed.erase("trait") and armed == facts("read", ship["id"]) and armed["kind"] == &"cannon", "%s: with a cannon the card and the pill still agree: %s" % [where, armed])
		foe["dead"] = true; foe["fled"] = n % 2 == 0
		check(facts("plan").is_empty() and facts("read").is_empty(), "%s: gone when he %s" % [where, "flees" if n % 2 == 0 else "dies"])
	for hull in ["cathedral", "penitent", "h_dominion"]:
		var fac: String = R.HULLS[hull]["fac"]
		K.deal({"seed": 4, "admiral": admiral_of("chorus"), "fleet": FLEETS["chorus"], "fac": fac, "enemies": [hull, FLEETS[fac][1]], "hunter": {"fac": fac, "name": "Valk", "title": "Marshal", "persona": "proud", "traits": [], "weak": [], "revealed": [], "adapt": [], "scars": 0}}); uncrown()
		var plan := card(hull, K.E[0], K.P[0])
		if plan.is_empty(): continue
		check(plan["threat"]["trait"] == "", "%s has no Hunter trait" % hull)
		if hull == "h_dominion":
			check(plan["form"] == &"front" and plan["kill_zone"]["arc"] == "F", "Dominion fights bow first: %s" % plan)
		else:
			check(plan["form"] == &"broadside" and plan["kill_zone"]["arc"] in ["P", "S"], "%s fights broadside: %s" % [hull, plan])
	floors({"thin sterns found": 10, "form broadside": 3, "form front": 15, "line NO GUNS": 3, "line TURRETS ONLY": 10, "real stern and bow pairs": 40})


# ---------------------------------------------------------------- 8. what you have not found

# Every ship's card and pill, at the opening and once your Command is given. The weaknesses go into the Hunter's list before his fleet is
# built, because worn engines come off each ship as it is made. The fleets stand out of reach: a Command that fires would show you the
# truth in real damage, and that is no secret.
func cards(where: String, spec: Dictionary, weak: Array) -> Array:
	var own: Dictionary = spec.duplicate(true); own["hunter"]["weak"] = weak; K.deal(own)
	if spec["kind"] != "boss": uncrown()
	if spec.has("larger map"):   # what startBattle does for one, after the Hunter's own changes
		for u in R.B["units"]: R._map_trial_scale_unit(u)
		R.B["mapTrialReady"] = true
	for i in K.P.size(): K.settle(K.P[i], 0, 3 + 3 * i, 0)
	for i in K.E.size(): K.settle(K.E[i], 18, 3 + 3 * i, 3)
	var out := []
	for given in [false, true]:
		if given: check(api.command(), "%s: your Command is given" % where)
		for u in K.P: out.append([facts("plan", u["id"], false), facts("read", u["id"], false)])
	return out


func marked() -> Dictionary: return K.boss() if K.boss() != null else K.E.filter(func(u): return R.jt(u.get("hunterFlag")))[0]


# A Hunter with one more weakness, not found, has to look just like the Hunter without it. Once found, the card is what real shots do.
func secret(where: String, spec: Dictionary) -> void:
	var base: Array = spec["hunter"]["revealed"] + spec.get("also hidden", []); var plain := cards(where, spec, base)
	check(not plain[0][0].is_empty() and plain[0][0]["unit"] == marked()["id"], "%s: a card for his ship" % where)
	# Nothing is hidden here, so the card has to be right. Not asked with every skill: some hand out a bonus as the shot leaves.
	var one_skill: bool = spec["lineage"]["picks"].size() == 1
	for u in K.P if one_skill else []: deals(where, facts("plan", u["id"], false), marked(), u)
	for key in R.TB["HUNTER_WEAK"]:
		if key in base: continue
		var with := cards(where, spec, base + [key]); K.count("hidden " + key)
		for i in with.size(): check(with[i] == plain[i], "%s: the hidden weakness %s shows on the card %s your Command: %s, without it %s" % [where, key, "before" if i < K.P.size() else "after", with[i], plain[i]])
		check(not JSON.stringify(with).contains(str(R.hunter_entry(R.TB["HUNTER_WEAK"], key, spec["fac"])["n"])), "%s: %s is named" % [where, key])
		if key != "slow": continue
		var faster: Dictionary = marked().duplicate(); faster["speed"] += 1   # how often the rules themselves can tell
		for u in K.P:
			if R.dmgMult(u, u["weapons"][0], marked(), false) != R.dmgMult(u, u["weapons"][0], faster, false): K.count("guns that feel the worn engines")
		R.hunterTrip("slow")
		for u in K.P if one_skill else []: deals(where + ", worn engines found", facts("plan", u["id"], false), marked(), u)


func c_secrets() -> void:
	K.seen = {}
	var hunter := {"name": "Valk", "title": "Marshal", "persona": "proud", "adapt": [], "scars": 0}
	for alt in [true, false]:   # from the review of PR 4763. The drone is as fast as his ship, and faster than its worn engines
		secret("the reaver swarm, " + ("Alternating" if alt else "Classic"), {"seed": 300, "alt": alt, "kind": "elite", "arch": "swarm", "fac": "hullbreakers", "admiral": "razormaw", "fleet": ["b_drone", "b_razor", "b_spitter"],
			"lineage": {"id": "razormaw", "picks": ["A:0:0"], "capstone": null}, "hunter": hunter.merged({"fac": "hullbreakers", "traits": ["deadeye", "gunnery"], "revealed": []}), "also hidden": ["brawl"]})
	# The skill that reads speed, with a ship of yours at each speed from 3 to 6. No carrier: a Chorus swarm strikes before the first turn,
	# and what that did to him is there for all to see.
	for i in 24:
		var fac: String = K.FACTIONS[i % 6]; var dice := RandomNumberGenerator.new(); dice.seed = 70 + i; var boss := i / 6 % 2 == 1
		var spec := {"seed": i + 500, "alt": i % 4 < 2, "kind": "boss" if boss else "battle", "fac": fac, "enemies": [boss_of(fac)] if boss else K.hulls(fac, 2, dice), "admiral": "razormaw", "fleet": ["cathedral", "b_razor_e", "b_razor", "b_drone"],
			"lineage": {"id": "razormaw", "picks": ["A:0:0"], "capstone": null}, "hunter": hunter.merged({"fac": fac, "traits": ["swift"] if i >= 12 else ["gunnery"], "revealed": [[], ["flank"], ["slow"]][(i + i / 6) % 3]})}
		if i % 5 == 4: spec["larger map"] = true
		secret("Razormaw %d against the %s of %s" % [i, "boss" if boss else "Hunter", fac], spec)
	var n := 0
	for id in R.ADMIRALS:   # every other skill and Command
		var fac: String = K.FACTIONS[n % 6]; var dice := RandomNumberGenerator.new(); dice.seed = n; var traits: Array = R.TB["HUNTER_FAC"][fac]["traits"]
		secret("%s with every skill" % id, {"seed": n + 700, "alt": n % 2 == 0, "kind": "battle", "fac": fac, "enemies": K.hulls(fac, 2, dice), "admiral": id, "fleet": FLEETS[R.ADMIRALS[id]["fac"]],
			"lineage": {"id": id, "picks": ["A:0:0", "A:0:1", "A:1:0", "A:1:1", "A:2:0", "A:2:1", "B:0:0", "B:0:1", "C:0:0", "C:0:1"], "capstone": null},
			"hunter": hunter.merged({"fac": fac, "traits": [traits[n % traits.size()]], "revealed": [], "adapt": ["armor", "shields"] if n % 3 == 0 else [], "scars": n % 4}, true)})
		n += 1
	floors({"hidden flank": 30, "hidden ion": 40, "hidden torp": 40, "hidden brawl": 40, "hidden anchor": 40, "hidden slow": 35, "guns that feel the worn engines": 12, "real stern and bow pairs": 120})


# ---------------------------------------------------------------- 9. Sunward wrath torpedoes (issue 5209)
func _wrath_eq(where: String, icon: String, fact: String, alt: bool, ctr: String = "BRACE") -> Dictionary:
	var before: String = state()
	var got: Dictionary = facts("read")
	var pl: Dictionary = facts("plan")
	var tip: String = (Watch.BRACE_NEXT_ALTERNATING if alt else Watch.BRACE_NEXT_CLASSIC) if ctr == "BRACE" else ""
	check(state() == before and pl.get("threat") == got and got.get("kind") == &"command" and got.get("icon") == icon and got.get("fact") == fact, "%s: wanted %s/%s, got %s" % [where, icon, fact, got])
	check(got.get("say") == "Torpedoes reload at once and every enemy ship deals +45% damage." and got.get("when") == &"in" and int(got.get("rounds", -1)) == 1 and got.get("counter") == ctr and int(got.get("cut", -1)) == (40 if ctr == "BRACE" else 0) and got.get("counter_icon") == ("brace" if ctr == "BRACE" else "range") and got.get("when_tip") == tip, "%s: hover/timing/counter" % where)
	return got


func c_wrath_torp() -> void:
	for alt: bool in [true, false]:
		var m: String = "Alt" if alt else "Classic"
		deal("sunward", "sunward", 26, {"alt": alt, "enemies": ["ascendant"]}); warn()
		check((K.P[1]["weapons"] as Array).any(func(w: Dictionary) -> bool: return str(w.get("k", "")) == "torp"), m + " player Harrow")
		var boss: Dictionary = K.boss(); boss["abCd"] = 0
		var lone: Dictionary = _wrath_eq(m + " (a) lone", "focus", "WEAPONS +45%", alt)
		check(Watch.timing(lone["cannon"] as Dictionary) == ["NO TARGET", "YET"], m + " seeking cannon")
		R.B["locked_blast"] = {"shooter": boss["id"], "center": {"q": 12, "r": 8}, "due_round": 4}
		var locked: Dictionary = _wrath_eq(m + " (a) locked", "focus", "WEAPONS +45%", alt)
		check(Watch.timing(locked["cannon"] as Dictionary) == ["BOSS'S", "NEXT TURN"] and (locked["cannon"] as Dictionary).get("counter") == "MOVE CLEAR", m + " locked cannon")
		R.B["cmdEUsed"] = true; var spent: Dictionary = facts("read")
		check(spent == locked["cannon"] and spent.get("kind") == &"cannon" and facts("plan").get("threat") == spent, m + " spent leaves cannon")
		deal("sunward", "glasswrights", 26, {"alt": alt, "enemies": ["ascendant"]}); warn()
		_wrath_eq(m + " (a) glasswright", "focus", "WEAPONS +45%", alt, "BREAK RANGE")
		deal("sunward", "sunward", 26, {"alt": alt, "enemies": ["ascendant", "penitent"]}); warn()
		_wrath_eq(m + " (b) vigil", "focus", "WEAPONS +45%", alt)
		deal("sunward", "sunward", 26, {"alt": alt, "enemies": ["ascendant", "harrow"]}); warn()
		var torp: Dictionary = (K.E[1]["weapons"] as Array).filter(func(w: Dictionary) -> bool: return str(w.get("k", "")) == "torp")[0]
		for st: Array in [["cdLeft", 2], ["fired", true], ["off", 999]]:
			torp["cdLeft"] = 0; torp["fired"] = false; torp["off"] = 0; torp[st[0]] = st[1]
			_wrath_eq("%s (c) %s" % [m, st[0]], "torpedo", "TORPEDOES RELOAD", alt)
		K.E[1]["treeOff"] = 1; _wrath_eq(m + " (d) off-field", "focus", "WEAPONS +45%", alt)
		K.E[1].erase("treeOff"); K.E[1]["dead"] = true; _wrath_eq(m + " (d) last dead", "focus", "WEAPONS +45%", alt)
		deal("sunward", "sunward", 26, {"alt": alt, "enemies": ["ascendant", "harrow", "vs_harrow_t"]}); warn()
		K.E[1]["dead"] = true; _wrath_eq(m + " (e) second torp", "torpedo", "TORPEDOES RELOAD", alt)
		deal("sunward", "sunward", 26, {"alt": alt, "enemies": ["ascendant"]}); warn()
		_wrath_eq(m + " (f) lone", "focus", "WEAPONS +45%", alt)
		deal("sunward", "sunward", 26, {"alt": alt, "enemies": ["ascendant", "harrow"]}); warn()
		_wrath_eq(m + " (f) escorted", "torpedo", "TORPEDOES RELOAD", alt)
		check(Watch.COMMANDS["hunt"] == ["torpedo", "TORPEDOES RELOAD", "", ""], m + " COMMANDS untouched")
		deal("meridian", "sunward", 26, {"alt": alt, "enemies": ["h_boss"]}); warn(); var bar: Dictionary = facts("read")
		check(bar.get("icon") == "volley" and bar.get("fact") == "ALL SHIPS FIRE" and facts("plan").get("threat") == bar, m + " unrelated Command")
		K.deal({"seed": 26, "alt": alt, "admiral": "vex", "fleet": ["penitent", "harrow"], "fac": "sunward", "enemies": ["penitent"],
			"hunter": {"fac": "sunward", "name": "Valk", "title": "Marshal", "persona": "proud", "traits": ["gunnery"], "weak": [], "revealed": [], "adapt": [], "scars": 0}}); uncrown()
		check(facts("read").is_empty() and (facts("plan").get("threat") as Dictionary).get("kind") == &"gun", m + " Hunter-only")
