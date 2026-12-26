extends SceneTree
# Issue 4745 (Burn 6, sprint E2, F4): a whole run as a state machine. Six factions by three seeds, up to 250 presses each, from the first
# stop to the debrief. Battles are the campaign's stand-ins (stub_start, stub_resolve): 70% won, 15% left, 10% won in part, 5% lost.
# After a retreat the fleet enters the same stop again four times in five. Every press is judged by the save's own keys, the tables
# and a small model of what the run owes, kept here. Only R9 asks the game itself. A press that must be refused is a press like any
# other: it has a step of its own, so it counts against the 250 and the 60 of R12.
#   S1   no script or engine error
#   R1   every screen has something to press, and the title offers the run it left
#   R2   curNode is empty or equals pos. Each finished stop is in the first column or follows a finished one, and with no stop open
#        the fleet stands on a finished stop, or before the first column with none finished
#   R3   a stop the fleet fled is still open and offered, and its fight has the same kind, faction, seed, objective, shape, map,
#        modifier and salvage. Only an armed Hunter strike may change it, and then only kind, faction and salvage. A follow-up fight
#        met on another stop keeps its kind, faction and seed
#   R4   an ambush is a debt: it stays set until an elite ambush ends in a win or a loss, and no ordinary patrol gets by it
#   R5   no ship id twice, none both alive and fallen, no captain both flying and fallen. The flag is on a living ship
#   R6   the fleet is never empty on the map, in the yard or on the fleet screen
#   R7   the run's stats and its sector only rise. A sector rises by one, after its boss, with three more command points
#   R8   a reward pressed again once it is no longer offered changes nothing, at once or many presses later, and after the end as well:
#        no variable of the campaign, so not the run, the profile, what the save holds, the run log, the battle, the dice or the screen
#   R9   each refit offered is in modulePool() at that moment, and never Impact Bracing beside the Iron Ram Charter
#   R10  one end, one Renown rise, nothing to Continue, and ending the finished run again pays nothing
#   R11  a promised follow-up is in the queue once or open on this stop until it is played. A due one opens the next stop. What a card
#        promises for a won fight is read off the card before the press, kept through every retreat, and owed from the win on
#   R12  the run is over, or finished a new stop in the last 60 presses. This is asked after every press
# Now and then the window closes, and the run goes on from the save. Cases from 1000 on have a scripted start: two armed ambushes, the
# Iron Ram Charter, a Hunter whose clock one retreat fills, a follow-up fight met with one ship left, and one for each follow-up that
# can end in a fight, fled once to another stop and once to the same one.
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "return_value_discarded")
const GUARD := preload("res://tools/ci/check_guard.gd")
const KIT := preload("res://tools/ci/campaign_fuzz_kit.gd")
const NAME := "fuzz_run_state_machine"
const CASES := 18
const STEPS := 250
const STALE := 60
const SCRIPTED := 1000
const SCRIPT_STEPS := 60
const SCRIPTS := ["ambush", "ambush", "Iron Ram Charter", "strike", "last ship"]   # then the follow-ups
const FIGHT := ["kind", "fac", "seed", "obj", "shape", "map", "mod", "salvage"]
const STRUCK := ["kind", "fac", "salvage"]   # what the Hunter changes when he takes over a stop
const CARRIED := ["kind", "fac", "seed"]   # what a follow-up fight takes along to another stop
const STATS := ["battles", "elites", "bosses", "kills", "lost"]
const REWARDS := ["takeSalvage", "fitWreckRefit", "takeMod", "fitRewardRefit", "takeBoon", "takeRelic", "takePerk", "repairStop", "eventChoice"]
# How often each kind of button is pressed. Ten when it is not listed.
const WEIGHT := {"enterNode": 100, "saveQuit": 8, "fleetScreen": 14, "factionVerb": 20, "leaveYard": 45, "yardFleet": 6, "backMap": 45, "backShipyard": 45,
	"sellShip": 2, "unequip": 4, "setFlagship": 4, "boonReroll": 4}

var kit: KIT
var cam: Variant
var model := {}   # what this run owes and has done, kept apart from the run
var plan: Array = []   # a scripted case: how its next battles end
var detour: Array = []   # and where it goes after each retreat, "same" or "other"
var print_hash := 0
var _scripted := false
var _bare := false   # the enemies of the next win carry nothing that names a refit
var _replaying := false
var _longest := 0   # the most presses in one case since the last report

func _init() -> void:
	GUARD.arm(self, NAME + "_test", maxf(120.0, KIT.options(CASES)["cases"] * 6.0))
	kit = KIT.new(NAME, "res://campaign/test/%s_test.gd" % NAME)
	_run.call_deferred()

func _run() -> void:
	var opts := KIT.options(CASES)
	var at := Time.get_ticks_msec()
	if opts["case"] >= 0:
		_replaying = true
		_case(opts["case"], opts["step"])
		quit(kit.finish({}, print_hash))
		return
	for i in opts["cases"]: _case(i, STEPS)
	var random := _report("%d runs" % opts["cases"], STEPS, {})
	var scripted: int = SCRIPTS.size() + _fighting_follow_ups().size()
	for i in scripted: _case(SCRIPTED + i, SCRIPT_STEPS)
	_report("%d scripted openings" % scripted, SCRIPT_STEPS, random)
	var ms := Time.get_ticks_msec() - at
	print("%s: %d presses in all, %d ms, %.2f ms a press" % [NAME, kit.seen["press"], ms, float(ms) / kit.seen["press"]])
	quit(kit.finish(_floors() if opts["cases"] >= CASES else {}, print_hash))

# What these cases did, without what was seen before them.
func _report(what: String, cap: int, before: Dictionary) -> Dictionary:
	var did := {}
	for k in kit.seen: if kit.seen[k] != before.get(k, 0): did[k] = kit.seen[k] - before.get(k, 0)
	print("%s: %s, %d presses, the longest %d of at most %d. %s" % [NAME, what, did.get("press", 0), _longest, cap, did])
	_longest = 0
	return kit.seen.duplicate()

func _floors() -> Dictionary:
	var out := {"fight entered again": 12, "ambush": 2, "ambush fled": 2, "Hunter fight": 6, "sector jump": 3, "victory": 1, "defeat": 2, "follow-up played": 5,
		"follow-up fight fled": 3, "follow-up promised by a won fight": 1, "fight taken over by a strike": 1, "bare wreck under the Charter": 1,
		"refits offered under the Charter": 1, "reward pressed again": 100, "old reward pressed": 50, "refused in a battle": 5, "window closed": 20, "window closed in a fight": 1}
	for fac in KIT.FACTIONS: out["stops of " + fac] = 6
	return out

# ---------------- set-ups ----------------
func _open(case_n: int) -> void:
	plan = []
	detour = []
	_bare = false
	cam = KIT.fresh()
	var n := case_n - SCRIPTED
	_scripted = n >= 0
	var k := case_n / KIT.FACTIONS.size() % 3
	var fac: String = KIT.FACTIONS[case_n % KIT.FACTIONS.size()]
	if n >= 0: fac = "meridian" if n == 1 else "sunward"   # an ambush on the Directorate has another enemy
	KIT.start(cam, fac, 4745 + case_n, 1, cam.LEGACY.keys() if n < 0 and k == 1 else [])
	model = {"renown": float(cam.META["renown"]), "settled": _settled(), "ambush": false, "wins": 0, "bosses": 0, "owed": {}, "prize": {}, "played": {}, "fights": {}, "fled": "", "battle": null,
		"dead": {}, "ever": {}, "taken": [], "again": [], "stocked": {}, "step": 0, "finished_at": 0, "last": {}}
	var first: Dictionary = cam.RUN["map"]["cols"][0][0]
	if n < 0:
		# Every third run has seen all the other cards, so its event stops open the chains and arm the ambushes.
		if k == 2: cam.RUN["seenEvents"] = cam.EVENTS.filter(func(e): return not e.get("queuedOnly") and not _can(e, "queue") and not _can(e, "ambush")).map(func(e): return e["id"])
	elif n < 2:
		cam.RUN["ambush"] = true
		model["ambush"] = true
		plan = ["retreat", "partial" if n == 1 else "win"]
		detour = ["same"]
	elif n == 2:
		cam.RUN["relics"] = ["ram"]
		first["rw"] = {"k": "mod"}
		plan = ["win", "win", "win"]
		_bare = true
	elif n == 3:
		cam.RUN["hunterClock"] = float(cam.HUNTER_CLOCK) - 0.5
		plan = ["retreat", "win"]
		detour = ["same"]
	else:
		var id: String = _fighting_follow_ups()[maxi(0, n - SCRIPTS.size())]
		first["done"] = true
		cam.RUN["pos"] = first["id"]
		cam._queue_event({"evId": id, "afterStops": 1})
		model["owed"][id] = {"left": 1, "at": ""}
		plan = ["retreat", "retreat", "win"]
		detour = ["other", "same"]
		# A relief ship joins a last ship on its way into the first fight, and the second must be the same fight without one. On an
		# event stop the objective is kept with the stop, so these are ordinary ones.
		if n < SCRIPTS.size():
			for stop in cam.RUN["map"]["cols"][1]: stop["type"] = "battle"
			cam.RUN["fleet"] = cam.RUN["fleet"].slice(0, 1)
			cam.RUN["flagUid"] = cam.RUN["fleet"][0]["uid"]
			plan = ["retreat", "win"]
			detour = ["same"]
	cam.mapScreen()
	kit.trail = ["%s, %s" % [fac, "seed %d" % (4745 + case_n) if n < 0 else (SCRIPTS[n] if n < SCRIPTS.size() else "follow-up")]]

func _can(e: Dictionary, what: String) -> bool: return e["o"].any(func(o): return o.get("r") is Dictionary and o["r"].has(what))
func _fighting_follow_ups() -> Array: return KIT.fresh().EVENTS.filter(func(e): return e.get("queuedOnly") and _can(e, "fight")).map(func(e): return e["id"])

# ---------------- one case ----------------
func _case(case_n: int, last: int) -> void:
	kit.deal(case_n)
	_open(case_n)
	var said := _or_error(_laws("start", ""))
	if said != "":
		kit.fail(case_n, 0, said)
		return
	for step in range(1, last + 1):   # one turn is one press
		var before := KIT.canon(cam.RUN) if _replaying and step == last else ""
		kit.count("press")
		_longest = maxi(_longest, step)
		model["step"] = step
		said = _or_error(_press(_choose()))
		if said == "" and not _ended() and step - model["finished_at"] > STALE:
			said = "R12: the run is not over, and the last press that finished a stop was %d" % model["finished_at"]
		if _replaying and step == last: kit.replayed(before, KIT.canon(cam.RUN))
		if said != "":
			kit.fail(case_n, step, said)
			break
		if _ended() and model["again"].is_empty(): break   # the payoff that ends a run is pressed again as well
	print_hash = hash([print_hash, KIT.canon(cam.RUN if cam.RUN != null else cam.META)])

func _ended() -> bool: return cam.page["kind"] == "end"
func _settled() -> float: return float(cam.META["stats"]["wins"]) + float(cam.z0(cam.META["stats"].get("losses")))

func _or_error(said: String) -> String:   # an engine error comes first: what follows it is noise
	var errs := kit.sink.take()
	return said if errs.is_empty() else "S1: " + errs[0]

# ---------------- what to press ----------------
func _choose() -> Array:
	if not model["again"].is_empty(): return ["again", model["again"]]
	var acts := KIT.enabled(cam)
	var free: bool = cam.RUN != null and plan.is_empty()   # nothing comes between the presses of a scripted opening
	if free and kit.rand(100) < 3: return ["window closes", ""]
	if free and not model["taken"].is_empty() and kit.rand(12) == 0:
		var old: Array = kit.pick(model["taken"])
		# A new wreck that cannot be towed or stripped is scrapped for its one payment, so it is no old reward.
		var new_wreck: bool = old[0] == "takeSalvage" and _offered("takeSalvage", old[1].get_slice(":", 0) + ":cred")
		if not new_wreck and not _offered(old[0], old[1]): return ["old reward", old]
	match KIT.screen(cam):
		"title": return ["continueRun", ""]
		"battle": return _outcome(acts)
		"battle/retreat": return ["c3retreatNo" if plan.is_empty() and kit.rand(10) == 0 else "c3retreatYes", ""]
		"map/event": return _option_pick(acts)
	var on_the_way := not plan.is_empty() and KIT.screen(cam) == "map"
	var act := ["enterNode", ""] if on_the_way else _weighed(acts)
	if act[0] == "enterNode": return _route(acts.filter(func(a): return a[0] == "enterNode"))
	# The screens add these buttons themselves, one for each ship the refit fits.
	var refit = null
	if act[0] == "takeMod": refit = act[1]
	elif act[0] == "takeSalvage" and act[1].ends_with(":mod"): refit = cam.W["wrecks"][int(act[1])]["yield"]["mod"]
	if refit != null and kit.rand(2) == 0:
		var ships: Array = cam.RUN["fleet"].filter(func(s): return cam.canFitModule(s, refit))
		if not ships.is_empty():
			var uid: String = kit.pick(ships)["uid"]
			return ["fitRewardRefit", refit + ":" + uid] if act[0] == "takeMod" else ["fitWreckRefit", act[1].get_slice(":", 0) + ":" + uid]
	return act

func _weighed(acts: Array) -> Array:   # a kind of button first, then one of them
	var names := []
	for a in acts:
		if not names.has(a[0]): names.append(a[0])
	var roll := kit.rand(names.reduce(func(sum, n): return sum + int(WEIGHT.get(n, 10)), 0))
	for n in names:
		roll -= int(WEIGHT.get(n, 10))
		if roll < 0: return kit.pick(acts.filter(func(a): return a[0] == n))
	return []

func _outcome(acts: Array) -> Array:
	var roll := kit.rand(100)
	var how: String = "win" if roll < 70 else ("retreat" if roll < 85 else ("partial" if roll < 95 else "loss"))
	if not plan.is_empty(): how = plan.pop_front()
	if how != "retreat": return ["battle", how]
	return ["c3retreat", ""] if acts.any(func(a): return a[0] == "c3retreat") else ["battle", "win"]   # nobody leaves a boss

func _route(stops: Array) -> Array:
	var same := stops.filter(func(a): return a[1] == model["fled"])
	var others := stops.filter(func(a): return a[1] != model["fled"])
	if not same.is_empty():
		var back := kit.rand(100) < 80
		if not detour.is_empty(): back = detour.pop_front() == "same"
		return same[0] if back or others.is_empty() else kit.pick(others)
	var cards := stops.filter(func(a): return _stop(a[1])["type"] == "event")
	return kit.pick(stops if cards.is_empty() or kit.rand(2) == 0 else cards)

func _option_pick(acts: Array) -> Array:   # one in two takes a chain, a fight or an ambush, if the card has one
	var bold := acts.filter(func(a):
		var r = cam.cur_event["o"][int(a[1])].get("r")
		return r is Dictionary and (r.has("queue") or r.has("fight") or r.has("ambush")))
	if not plan.is_empty(): bold = bold.filter(func(a): return cam.cur_event["o"][int(a[1])]["r"].has("fight"))
	return kit.pick(acts if bold.is_empty() or (plan.is_empty() and kit.rand(2) == 0) else bold)

func _offered(name: String, arg: String) -> bool:
	if name == "fitRewardRefit": return _offered("takeMod", arg.get_slice(":", 0))
	if name == "fitWreckRefit": return _offered("takeSalvage", arg.get_slice(":", 0) + ":mod")
	return KIT.enabled(cam).any(func(a): return a[0] == name and a[1] == arg)

# ---------------- one press, and what it owes ----------------
func _press(act: Array) -> String:
	var name: String = act[0]
	if name in ["again", "old reward"]:
		model["again"] = []
		kit.trail.append(("%s %s %s" % [name.get_slice(" ", 0), act[1][0], act[1][1]]).strip_edges())
		kit.count("reward pressed again" if name == "again" else "old reward pressed")
		if cam.B != null: kit.count("refused in a battle")   # only then can R8 see a battle move
		return _refused(act[1][0], act[1][1])
	var arg := str(act[1])
	kit.trail.append(("%s %s" % [name, arg]).strip_edges())
	if name == "window closes":
		kit.count("window closed in a fight" if cam.B != null else "window closed")
		var open := _here()
		cam = KIT.relaunch(cam)
		model["battle"] = null
		if open != "" and _here() != open: model["owed"] = model["owed_outside"]   # the save is from before the fleet went in
		return _laws(name, "")
	var fight := _fight()
	var units: Array = cam.B["units"] if cam.B != null else []
	var taken := _taken(name, arg)
	var at := _here()
	if _bare and name == "battle": _strip(units)
	cam.act(name, arg)
	var said := ""
	if not taken.is_empty(): _chosen(taken, at)
	if name in ["battle", "c3retreatYes"]: said = _fought(fight, units, name, arg, at)
	if name == "enterNode": said = _entered(arg)
	if said == "": said = _laws(name, arg)
	if said == "": _press_again(name, arg)
	return said

func _here() -> String:
	return "" if cam.RUN == null or cam.RUN.get("curNode") == null else "%d:%s" % [int(cam.RUN["sector"]), cam.RUN["curNode"]]

func _stop(id) -> Variant:
	for col in cam.RUN["map"]["cols"]:
		for n in col: if n["id"] == id: return n
	return null

# The option of the card on the screen that this press takes, {} when it takes none.
func _taken(name: String, arg: String) -> Dictionary:
	if name != "eventChoice" or not _offered(name, arg): return {}
	var r = cam.cur_event["o"][int(arg.get_slice(":", 0))].get("r")
	r = r.duplicate(true) if r is Dictionary else {}
	if r.get("payRelic") and cam.RUN["relics"].size() > 1 and not ":" in arg: return {}   # it only asks which piece
	return {"id": cam.cur_event["id"], "r": r, "fights": r.has("fight") and not cam.cur_event.get("arc")}

func _chosen(taken: Dictionary, at: String) -> void:
	if taken["r"].get("ambush"):
		model["ambush"] = true
		kit.count("ambush armed by a card")
	if taken["r"].get("queue") is Dictionary: _promise(taken["r"]["queue"], at)
	if taken["fights"]: model["prize"][taken["id"]] = taken["r"].get("winQueue")   # after a retreat the fight comes back without its card
	else: _played(taken["id"])

func _promise(spec: Dictionary, at: String) -> void:
	var id: String = spec["evId"]
	if not model["played"].has(id) and not model["owed"].has(id): model["owed"][id] = {"left": maxi(1, int(spec.get("afterStops", 1))), "at": at}

func _played(id: String) -> void:
	if not model["owed"].erase(id): return
	model["played"][id] = true
	kit.count("scripted follow-up played" if _scripted else "follow-up played")

# The fleet entered a stop: each promise is one stop nearer, and a due one must be what the stop opens with.
func _entered(id: String) -> String:
	if _here() != "%d:%s" % [int(cam.RUN["sector"]), id]: return ""   # Sector 3 asks its own question first
	var due := []
	model["owed_outside"] = model["owed"].duplicate(true)
	for ev in model["owed"]:
		var p: Dictionary = model["owed"][ev]
		if p["at"] != _here(): p["left"] -= 1
		p["at"] = _here()
		if p["left"] <= 0: due.append(ev)
	var card: String = _fight()["event"] if cam.B != null else (str(cam.cur_event["id"]) if KIT.screen(cam) == "map/event" else "")
	return "" if due.is_empty() or due.has(card) else "R11: %s is due, and stop %s opened with %s" % [due, id, card if card != "" else KIT.screen(cam)]

# The battle on the screen, from what was really set up. "event" is the card it came from, "at" the stop it is on.
func _fight() -> Dictionary:
	if cam.B == null: return {}
	var cfg: Dictionary = cam.B["cfg"]
	var stop: Dictionary = _stop(cfg["node"])
	var event := ""
	if cfg.get("queuedFollowup"): event = stop["queuedEv"]["evId"]
	elif cfg.get("eventRelic"): event = stop["evId"]
	var what := "patrol"
	if event != "": what = "event"
	elif cfg.get("hunter"): what = "Hunter"
	elif cfg["kind"] == "boss": what = "boss"
	elif cfg["kind"] == "elite" and stop["type"] == "battle": what = "ambush"
	elif stop["type"] == "elite": what = "elite"
	return {"at": _here(), "stop": stop["id"], "what": what, "event": event, "kind": cfg["kind"], "fac": cfg["fac"], "seed": cam.B["seed"], "obj": cam.B["obj"]["type"],
		"shape": cam.B["shape"], "map": cam.B["map"]["map"], "mod": cfg.get("mod"), "salvage": cam.or_(stop.get("relicOffer"), []).duplicate(), "record": _record(stop)}

func _record(stop: Dictionary) -> Array: return ["type", "seed", "enc", "shape", "map", "mod", "relicOffer"].map(func(k): return cam.clone(stop.get(k)))

func _fought(fight: Dictionary, units: Array, name: String, arg: String, at: String) -> String:
	for u in units:
		if u["side"] == "player" and u["dead"]: model["dead"][u["ship"]["uid"]] = true
	if name == "c3retreatYes":
		model["fled"] = fight["stop"]
		if fight["what"] == "ambush": kit.count("ambush fled")
		if model["owed"].has(fight["event"]): kit.count("follow-up fight fled")
		var stop: Dictionary = _stop(fight["stop"])
		if stop.get("done"): return "R3: the fleet fled stop %s, and it is finished" % fight["stop"]
		if not _offered("enterNode", fight["stop"]): return "R3: the fleet fled stop %s, and the map does not offer it" % fight["stop"]
		if KIT.canon(_record(stop)) != KIT.canon(fight["record"]): return "R3: the stop was %s and is %s" % [fight["record"], _record(stop)]
		return ""
	if arg == "loss": return ""
	model["wins"] += 1
	model["fled"] = ""
	if fight["kind"] == "boss": model["bosses"] += 1
	if fight["what"] == "ambush": model["ambush"] = false
	if fight["what"] == "Hunter": kit.count("Hunter fight")
	if model["prize"].get(fight["event"]) is Dictionary:
		_promise(model["prize"][fight["event"]], at)
		kit.count("follow-up promised by a won fight")
	_played(fight["event"])
	return ""

# With no refit of its own, a wreck falls back to Impact Bracing. Beside the Charter that would do nothing.
func _strip(units: Array) -> void:
	_bare = false
	for u in units: if u["side"] == "enemy": u.merge({"weapons": [], "ab": null, "regen": 0.0, "shMax": 0.0}, true)
	var wreck := {"cp": 1.0, "wk": [], "ab": null, "regen": false, "sh": 0.0, "tpl": units.back()["tpl"]}
	var held: Array = cam.RUN["relics"]
	var with = cam.salvageYield(wreck)["mod"]
	cam.RUN["relics"] = []
	if with == null and cam.salvageYield(wreck)["mod"] == "impact_bracing": kit.count("bare wreck under the Charter")
	cam.RUN["relics"] = held

# ---------------- the laws ----------------
func _laws(name: String, arg: String) -> String:
	if KIT.enabled(cam).is_empty(): return "R1: nothing to press on %s" % KIT.screen(cam)
	if _ended(): return _end_law(name, arg)
	if float(cam.META["renown"]) != model["renown"] or _settled() != model["settled"]: return "R10: the run was paid before its end"
	if cam.RUN == null:
		return "" if cam.page["kind"] == "title" and _offered("continueRun", "") else "R1: the run is gone, and %s has no way back to it" % KIT.screen(cam)
	var said := ""
	if cam.B != null and not is_same(cam.B, model["battle"]): said = _same_fight_law(_fight(), name)
	model["battle"] = cam.B
	for law in [_path_law, _ambush_law, _id_law, _forward_law.bind(name, arg), _refit_law, _queue_law]:
		if said == "": said = law.call()
	if said == "" and cam.RUN["fleet"].is_empty() and cam.page["kind"] in ["map", "shipyard", "fleet"]: said = "R6: no ship left on %s" % KIT.screen(cam)
	return said

func _path_law() -> String:
	var run: Dictionary = cam.RUN
	var cur = run.get("curNode")
	if cur != null and cur != run["pos"]: return "R2: stop %s is open, and the fleet stands on %s" % [cur, run["pos"]]
	var done := []
	for col in run["map"]["cols"]:
		for n in col: if n["done"]: done.append(n["id"])
	var first: Array = run["map"]["cols"][0].map(func(n): return n["id"])
	for id in done:
		if not first.has(id) and not run["map"]["edges"].any(func(e): return e[1] == id and done.has(e[0])): return "R2: stop %s is finished, and none before it" % id
	if cur == null and (not done.is_empty() if run["pos"] == null else not done.has(run["pos"])): return "R2: no stop is open, the fleet stands on %s, and the finished stops are %s" % [run["pos"], done]
	var was: Dictionary = model["last"]   # a new sector starts from none, and coming there finishes nothing
	if not was.is_empty() and done.size() > (was["done"] if was["sector"] == float(run["sector"]) else 0):
		model["finished_at"] = model["step"]
		kit.count("stops of " + run["fac"])
	return ""

func _same_fight_law(now: Dictionary, name: String) -> String:
	var key: String = now["event"] if now["event"] != "" else now["at"]
	var was = model["fights"].get(key)
	model["fights"][key] = now
	if now["what"] == "ambush" and was == null: kit.count("ambush")
	if model["ambush"] and now["what"] == "patrol": return "R4: a patrol at %s, and the ambush let it by" % now["at"]
	if was == null: return ""
	if name == "enterNode" and was["at"] == now["at"]: kit.count("fight entered again")
	var struck: bool = now["what"] == "Hunter" and was["what"] != "Hunter" and cam.RUN["hunterStrike"]
	if struck: kit.count("fight taken over by a strike")
	for k in FIGHT if was["at"] == now["at"] else CARRIED:
		if struck and k in STRUCK: continue
		if KIT.canon([was[k]]) != KIT.canon([now[k]]): return "R3: the fight at %s had %s %s, and now %s" % [now["at"], k, was[k], now[k]]
	return ""

func _ambush_law() -> String:
	var fought: bool = cam.B != null and _fight()["what"] == "ambush"
	if model["ambush"]: return "" if cam.RUN["ambush"] or fought else "R4: the ambush is gone, and nobody fought it"
	return "" if not cam.RUN["ambush"] and not fought else "R4: an ambush nobody owes"

func _id_law() -> String:
	var run: Dictionary = cam.RUN
	var uids: Array = run["fleet"].map(func(s): return s["uid"])
	var before: Array = model["last"].get("uids", [])
	for i in uids.size():
		if uids.find(uids[i]) != i: return "R5: two ships are both %s" % uids[i]
		if model["dead"].has(uids[i]): return "R5: ship %s fell and flies again" % uids[i]
		if model["ever"].has(uids[i]) and not before.has(uids[i]) and not model["last"]["held"].has(uids[i]): return "R5: a new ship took the old id %s" % uids[i]
	for id in uids: model["ever"][id] = true
	var captains: Array = run["fleet"].map(func(s): return s["cap"]["captain_id"]) + cam.or_(run.get("reserve"), []).map(func(r): return r["cap"]["captain_id"])
	var fallen: Array = run["fallen"].map(func(f): return f["cap"]["captain_id"])
	for i in captains.size():
		if captains.find(captains[i]) != i: return "R5: two captains are both %s" % captains[i]
		if fallen.has(captains[i]): return "R5: %s fell and is still in service" % captains[i]
	return "" if uids.is_empty() or uids.has(run["flagUid"]) else "R5: the flag is on %s, and the fleet is %s" % [run["flagUid"], uids]

func _forward_law(name: String, arg: String) -> String:
	var run: Dictionary = cam.RUN
	var was: Dictionary = model["last"]
	var now := {"sector": float(run["sector"]), "cap": float(run["cpCap"]), "stats": run["stats"].duplicate(), "uids": run["fleet"].map(func(s): return s["uid"]),
		"held": run["hunters"].values().filter(func(h): return h.get("held") != null).map(func(h): return h["held"]["uid"]),
		"done": run["map"]["cols"].reduce(func(sum, col): return sum + col.filter(func(n): return n["done"]).size(), 0)}
	model["last"] = now
	if was.is_empty(): return ""
	for k in STATS:
		if float(now["stats"][k]) < float(was["stats"][k]): return "R7: %s went from %s to %s" % [k, was["stats"][k], now["stats"][k]]
	if now["sector"] == was["sector"]:
		if now["done"] < was["done"]: return "R7: %d stops were finished, and now %d" % [was["done"], now["done"]]
		var bought := 1.0 if name == "lateBuy" and arg == "cp" and now["cap"] != was["cap"] else 0.0
		return "" if now["cap"] == was["cap"] + bought else "R7: the command limit went from %s to %s" % [was["cap"], now["cap"]]
	kit.count("sector jump")
	if now["sector"] != was["sector"] + 1.0 or model["bosses"] != int(was["sector"]): return "R7: from sector %s to %s with %d bosses beaten" % [was["sector"], now["sector"], model["bosses"]]
	return "" if now["cap"] == was["cap"] + 3.0 else "R7: the new sector took the command limit from %s to %s" % [was["cap"], now["cap"]]

func _refit_law() -> String:
	var offers := []
	if KIT.screen(cam) == "map/mod" or KIT.screen(cam) == "battle/mod": offers = cam.modal_d["data"]["opts"]
	elif cam.modal_d != null and cam.modal_d["kind"] == "victory": offers = cam.modal_d["data"]["wrecks"].map(func(w): return w["yield"].get("mod")).filter(func(m): return m != null)
	elif cam.page["kind"] == "shipyard" and not model["stocked"].has(_here()):   # dealt as the yard opens, and then it stays
		model["stocked"][_here()] = true
		offers = cam.yard_node["stock"]["mods"]
	if offers.is_empty(): return ""
	var pool: Array = cam.modulePool()
	kit.count("refits offered")
	if cam.RUN["relics"].has("ram"): kit.count("refits offered under the Charter")
	for m in offers:
		if not pool.has(m): return "R9: %s is offered on %s and is not in the pool" % [m, KIT.screen(cam)]
		if m == "impact_bracing" and cam.RUN["relics"].has("ram"): return "R9: Impact Bracing is offered on %s beside the Iron Ram Charter" % KIT.screen(cam)
	return ""

func _queue_law() -> String:
	var queue: Array = cam.RUN["eventQueue"].map(func(e): return e["evId"])
	for id in model["played"]:
		if queue.has(id): return "R11: %s was played and is in the queue" % id
	if model["owed"].is_empty(): return ""
	var stop = _stop(cam.RUN["curNode"]) if cam.RUN.get("curNode") != null else null
	for id in model["owed"]:
		var open: bool = stop != null and not stop["done"] and (stop.get("evId") == id or (stop.get("queuedEv") is Dictionary and stop["queuedEv"].get("evId") == id))
		if queue.count(id) != (0 if open else 1): return "R11: %s is owed, %s, and %d times in the queue" % [id, "open here" if open else "not open here", queue.count(id)]
	return ""

# ---------------- rewards pressed again ----------------
# The next step presses it once more.
func _press_again(name: String, arg: String) -> void:
	var claim := name == "rewardNext" and arg != ""   # the victory payoff. A plain Continue pays nothing
	if not (name in REWARDS or claim) or _offered(name, arg): return
	if not model["taken"].has([name, arg]): model["taken"].append([name, arg])
	model["again"] = [name, arg]

# All that a refused press must leave alone: every variable the campaign has, so that a new one cannot be forgotten here. The kit shares the
# tables between campaigns, and finish() watches those.
func _state() -> Dictionary:
	var out := {"dice": cam.rng.rng_s}
	for p in cam.get_property_list():
		if p["usage"] & PROPERTY_USAGE_SCRIPT_VARIABLE and not KIT._tables.has(p["name"]): out[p["name"]] = cam.get(p["name"])
	out["page"] = cam.page.duplicate()
	out["page"].erase("confirmLateCp")   # a late command point asks twice, and any other press takes the first one back by design
	return out

# The game changes its battle and its run in place, so what they held is kept as bytes, which share nothing with it. Every Callable has the
# same bytes, so one is kept as it is. Godot calls two of them equal when only their bound arguments differ, so those are kept as well.
func _copy(v) -> Array: return [v, var_to_bytes(v.get_bound_arguments())] if v is Callable else [var_to_bytes(v)]
func _told(v) -> Variant: return "%s%s" % [v, v.get_bound_arguments()] if v is Callable else v   # for the failure line

func _refused(name: String, arg: String) -> String:
	var was := _state()
	var copies := {}
	for k in was: copies[k] = _copy(was[k])
	var on := KIT.screen(cam)
	cam.act(name, arg)
	var now := _state()
	for k in now:
		var part := ""
		if _copy(now[k]) != copies[k]: part = KIT.parting(_told(was[k]) if was[k] is Callable else bytes_to_var(copies[k][0]), _told(now[k]), k)
		elif k != "page" and not is_same(now[k], was[k]): part = "%s is another object" % k   # the ships in a battle are the run's own
		if part != "": return "R8: %s %s is not offered on %s, and it still worked, %s" % [name, arg, on, part]
	return ""

# ---------------- the end ----------------
func _end_law(name: String, arg: String) -> String:
	var run: Dictionary = cam.page["data"]["run"]
	var won: bool = cam.page["data"]["victory"]
	kit.count("victory" if won else "defeat")
	if [name, arg] != (["rewardNext", "victory"] if won else ["battle", "loss"]) or cam.RUN != null: return "R10: %s %s ended the run, victory %s" % [name, arg, won]
	var rise := float(cam.META["renown"]) - float(model["renown"])
	if rise != float(run["carry"]["ren"]) or (rise <= 0.0 and model["wins"] > 0): return "R10: %d fights won, the debrief says %s Renown, and it rose by %s" % [model["wins"], run["carry"]["ren"], rise]
	if _settled() != model["settled"] + 1.0: return "R10: the record of wins and losses rose by %s" % (_settled() - model["settled"])
	if cam.SAVED_RUN != null or cam.saved_battle != null: return "R10: the finished run is still saved"
	# The debrief opens while the run is still in hand, so whoever listens there can end it again.
	var profile := KIT.canon(cam.META)
	for again in [false, true]:
		cam.RUN = run
		cam.endRun(again)
	cam.RUN = null
	if KIT.canon(cam.META) != profile: return "R10: the finished run was paid again, Renown from %s to %s" % [model["renown"] + rise, cam.META["renown"]]
	var ends: int = cam.tel_log.filter(func(e): return e["ev"] == "run_end").size()
	if ends != 1: return "R10: the run ended %d times" % ends
	var next = KIT.fresh()
	next.load_save_text(cam.save_text())
	next.titleScreen()
	if KIT.enabled(next).any(func(a): return a[0] == "continueRun"): return "R10: the title offers to continue the finished run"
	return "" if float(next.META["renown"]) == float(cam.META["renown"]) else "R10: the save holds %s Renown, not %s" % [next.META["renown"], cam.META["renown"]]
