extends SceneTree
# Issue 4744 (Burn 6, sprint E2, F2): close the game anywhere and Continue. Six factions by three start sectors, up to 70 presses each and
# at most 450 relaunches. A relaunch happens whenever this case shows a screen at a kind of stop for the first time, and one step in six
# otherwise. Only the save text survives it.
#   S1  no script or engine error
#   P1  shown means saved: after every press and every Continue outside a battle, the run and its checkpoint are the same. There are no
#       exceptions
#   P2  Continue opens the screen in _lands(), on the same run, with the same offer and the same buttons
#   P3  the next press does the same on both copies: the run, the purse, the dice and the profile
# By design some screens come back one press away (a closed card, the map under a fleet screen). _meet() walks both copies to the same
# screen with the buttons a player has, so P3 holds for those too.
# The first Continue of a case is judged against the run as it was played. Two loaded copies would both lack what every load loses.
# The checkpoint does not hold the campaign's dice, so a relaunch hands them over, but never into a saved round: that save has its own.
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "return_value_discarded")
const GUARD := preload("res://tools/ci/check_guard.gd")
const KIT := preload("res://tools/ci/campaign_fuzz_kit.gd")
const Arc := preload("res://story/arc.gd")
const Snap := KIT.API.Snap
const NAME := "fuzz_resume_boundary"
const CASES := 18
const STEPS := 70
const RELOADS := 25   # a case, and _relaunch() is the only door to Continue
const MOST := 450   # in 18 cases, by the plan
const KEPT := 8   # of those, for screens this case has not shown yet, and the last three for LAST
const LATE := 45   # a fight may be lost from this step on, or most cases would end early
const LAST := ["event fight", "eatCore", "finale", "defeat_report", "end"]   # what is rare or late: a final choice, the core, how a run ends
const LEAVES := ["saveQuit", "title", "backToSetup", "continueRun"]
const CORE := ["eatCore", "refuseCoreEat"]   # a Chorus run is asked once, in Sector 3: the runs take turns, and none is lost before that
# How often, in a hundred, the button that leads on is pressed. The rest of the screen shares the other presses.
const ON := {"enterNode": 75, "leaveYard": 25, "backMap": 40, "backShipyard": 40, "c3retreatYes": 70}
# Queued for a later stop, so the runs that start further in meet a card in front of a stop, a fight out of an event and a relic trade.
const QUEUED := ["chain_factor_2", "chain_chart_2", "lament", "chain_vault_2", "auction", "chain_factor_2"]
# Every screen of the plan's table by name. "stop waiting" is a card with its stop still behind it. "card before a stop" is the Sector 3 story
# card, which like eatCore is not saved: Continue opens the map and the next jump asks again.
const ROWS := ["aspect", "map", "intro", "sector", "story card", "event", "relic_pick", "event_result", "event_result, stop waiting", "shipyard", "sell",
	"fleet at the yard", "bought_refit", "fleet on the map", "repair_stop", "promotions in a prize", "promotions elsewhere", "victory", "mod", "boon", "relic",
	"eatCore", "card before a stop", "battle", "event fight", "retreat", "saved round", "finale", "defeat_report", "end"]
# How a fight was opened, and where Continue must lead while it is unfinished. _door() tells it from the press and the live run just before
# that press, never from the checkpoint: a save too many or too few would then change what is expected along with it.
const DOORS := {
	"entered from the map": "map",
	"chosen on an event card": "map/event",   # to choose again. The next two are final
	"chosen on a queued card": "battle",
	"chosen behind a beaten Hunter": "battle",
	"retried after a retreat": "battle",   # with the choice made before it
	"that waited behind a card": "battle",
	"opened by Continue": "battle"}
# These cards offer a fight, the first choice, to most factions. The runs that start in Sector 2 find them in the Hunter's column, behind
# him, and those that start in Sector 3 at the first event stops.
const FIGHTS := ["moon", "tomb", "haven"]

var kit: KIT
var print_hash := 0
var _replaying := false
var _host: Variant   # the campaign a button is being pressed on, for the stand-ins below
var _arcs := {}
var _fp: String = KIT.API.snapshot_fingerprint()
# This case only, or a replay of one case would take other turns.
var _tried := {}
var _met := {}
var _left := 0
var _played := true   # no load has touched this case's run yet. The first Continue is judged against it, and then it makes way for the loaded copy
var _core := ""   # this case's answer
var _fight := {}   # for each copy, how its fight was opened and the live run just before that
var _choice := ""   # the last event choice
var _uid := 1   # the next ship number before the fight, as the checkpoint has it: a fight can bring a relief ship

func _init() -> void:
	GUARD.arm(self, NAME + "_test", maxf(120.0, KIT.options(CASES)["cases"] * 10.0))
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
	_codec()
	for i in opts["cases"]: _case(i, STEPS)
	var ms := Time.get_ticks_msec() - at
	var most: int = MOST * opts["cases"] / CASES
	if kit.seen.get("relaunch", 0) > most:
		kit.fails += 1
		print("FAIL  %s: %d relaunches, and %d is the most" % [NAME, kit.seen["relaunch"], most])
	print("%s: %d cases, %d presses, %d relaunches, %d ms. %s" % [NAME, opts["cases"], kit.seen.get("press", 0), kit.seen.get("relaunch", 0), ms, kit.seen])
	quit(kit.finish(_floors() if opts["cases"] >= CASES else {}, print_hash))

func _floors() -> Dictionary:
	var out := {"relaunch": 300, "same next press": 270, "Continue from a Hunter fight": 1, "sector jump": 1, "Continue from a run as it was played": CASES}
	for row in ROWS: out["Continue from " + row] = 1
	for door in DOORS: out["Continue from a fight " + door] = 1
	for answer in CORE: out["pressed " + answer] = 1
	out["Continue from saved round"] = 6
	return out

# ---------------- damaged round saves ----------------
# Issue 4987: a size or a graph that pack() never writes gets the codec's normal error. The engine reports nothing, and no link finds
# another container.
func _codec() -> void:
	var shared := {"n": [1.5, INF, null]}
	var ints: Array[int] = [3, 4]
	var maps: Array[Dictionary] = [shared]
	var good := Snap.pack({"a": shared, "b": shared, "ints": ints, "maps": maps})
	var bytes: PackedByteArray = good["bytes"]
	var size: int = good["size"]
	var back: Dictionary = Snap.unpack(bytes, size).get("root", {})
	var whole: bool = back.size() == 4 and back["a"] == shared and is_same(back["a"], back["b"]) and is_same(back["a"], back["maps"][0]) \
			and back["ints"] == ints and back["ints"].get_typed_builtin() == TYPE_INT and back["maps"].get_typed_builtin() == TYPE_DICTIONARY
	_codec_row("a whole save comes back as it was", whole)
	var bad := {"no bytes": [PackedByteArray(), size], "half the bytes": [bytes.slice(0, bytes.size() >> 1), size], "an endless size": [bytes, int(INF)]}
	for n: int in [0, -1, -(1 << 62), Snap.MAX_SIZE + 1, 1 << 40, size - 1, size + 1]: bad["size %d" % n] = [bytes, n]
	var graphs := {   # each is [root, containers]
		"a root before the list": [_link(-1), [{}]],
		"a root past the list": [_link(1), [{}]],
		"a negative link in a Dictionary": [_link(0), [{"x": _link(-1)}]],
		"a link past the list in an Array": [_link(0), [[_link(1)]]],
		"a mark of another kind": [_link(0), [{"x": _link(0, Snap.K_MARK)}]],
		"a mark of no kind": [_link(0), [[_link(0, 0)]]],
		"a mark for a key": [_link(0), [{_link(0): 1}]],
		"a container inside another": [_link(0), [{"x": {}}]],
		"a number for a container": [_link(0), [{}, 5]],
		"a String in an Array of int": [_link(0), [[_link(TYPE_INT, Snap.K_TYPED), "x"]]],
		"a link to a Dictionary in an Array of Array": [_link(0), [[_link(TYPE_ARRAY, Snap.K_TYPED), _link(1)], {}]]}
	for tag: int in [-1, TYPE_NIL, TYPE_OBJECT, TYPE_MAX, 4096]: graphs["an Array of type %d" % tag] = [_link(0), [[_link(tag, Snap.K_TYPED)]]]
	for what: String in graphs:
		var raw := var_to_bytes(graphs[what])
		bad[what] = [raw.compress(FileAccess.COMPRESSION_ZSTD), raw.size()]
	for what: String in bad:
		var u := Snap.unpack(bad[what][0], bad[what][1])
		_codec_row(what + " is refused", u.has("error") and not u.has("root"))

func _link(at: int, kind: int = Snap.K_REF) -> Vector4i: return Vector4i(Snap.MAGIC, at, kind, 0)

func _codec_row(what: String, ok: bool) -> void:
	var errs := kit.sink.take()
	if ok and errs.is_empty(): return
	kit.fails += 1
	print("FAIL  %s: a damaged round save: %s %s" % [NAME, what, errs.slice(0, 2)])

# ---------------- stand-ins for the game around the campaign ----------------
func _bind(c) -> Variant:
	c.battle_mode = "external"
	c.battle_setup = _setup
	c.battle_restore = _restore
	c.bind_story_arcs(self)
	return c

func _setup(_run_now: Dictionary, cfg: Dictionary) -> Dictionary:
	_host.stub_start(cfg)
	return _host.B

func _restore(sb: Dictionary) -> Dictionary:
	var u := Snap.unpack(Marshalls.base64_to_raw(sb["data"]), int(sb["size"]))
	return u["root"] if u.has("root") else u

# The real story cards, without the career they are counted in.
func arc_beat(beat: int) -> Dictionary:
	var run: Dictionary = _host.RUN
	if not _arcs.has(run["fac"]):
		_arcs[run["fac"]] = Arc.new()
		_arcs[run["fac"]].load_arc(run["fac"])
	var pending = run.get("pendingArc")
	return _arcs[run["fac"]].render(beat, {"hunter": _host.hunterRead(run), "flags": run["flags"], "variant": pending["variant"] if pending is Dictionary else ""})

func arc_chose(_card: Dictionary, _key: String) -> void: pass
func arc_end(_won: bool) -> void: pass

func _act(c, act: String, arg: String) -> void:
	_host = c
	if c.B == null: _uid = c.UID
	if act == "eventChoice": _choice = arg
	var was = null if c.B != null or not act in ["enterNode", "eventChoice"] else c.RUN.duplicate(true)
	var fighting: bool = c.B != null
	if act == "buyMod" and arg.ends_with("?"): c.ACT_buyMod(arg.trim_suffix("?"), true)   # as the yard screen buys: the card asks where it goes
	else: c.act(act, arg)
	if c.B != null and not fighting: _fight[c] = {"door": _door(c, act, was), "run": was}

func _door(c, act: String, was) -> String:
	if act == "enterNode": return "retried after a retreat" if c.B["cfg"].has("eventRelic") else "entered from the map"
	if act != "eventChoice": return "that waited behind a card"
	var n: Dictionary = _stop(was)
	if n.has("queuedEv"): return "chosen on a queued card"
	return "chosen behind a beaten Hunter" if n.has("hunterCleared") else "chosen on an event card"

func _relaunch(c) -> Variant:
	_left -= 1
	kit.count("relaunch")
	var uid: int = c.UID
	if c.B != null and c.saved_battle == null: c.UID = _uid   # what is on disk is older than the fight
	var text: String = c.save_text()
	c.UID = uid
	var t = _bind(KIT.fresh())
	_host = t
	t.load_save_text(text)
	t.titleScreen()
	t.rng.rnd_seed(4744)   # every launch has dice of its own
	if c.saved_battle == null: t.rng.rng_s = c.rng.rng_s
	t.act("continueRun")
	_fight[t] = _fight[c] if c.B != null else {"door": "opened by Continue"}
	return t

# ---------------- the start of a case ----------------
func _open(case_n: int) -> Variant:
	var fac: String = KIT.FACTIONS[case_n % KIT.FACTIONS.size()]
	var sector := 1 + case_n / KIT.FACTIONS.size() % 3
	var c = _bind(KIT.fresh())
	_host = c
	KIT.start(c, fac, 4744 + case_n, maxi(1, sector - 1))
	if sector == 1:   # the front door: the title, the desk, Launch and the flagship choice
		c.RUN = null
		c.titleScreen()
		for press in [["newRunScreen", ""], ["pickFaction", fac], ["pickAdmiral", KIT.ADMIRAL[fac]], ["startRun", ""]]: c.act(press[0], press[1])
		return c
	c.RUN["aspect"] = "bulwark"   # a run some way in, on the jump into its sector
	c.RUN["inventory"] = ["prow", "spill"]
	c.RUN[KIT.purse_key(c.RUN)] = 200.0 + kit.rand(600)
	c.changeFleet(func():
		for r in c.relicPool().slice(0, 2): c.addRelic(r))
	c._queue_event({"evId": QUEUED[case_n % QUEUED.size()], "afterStops": 2, "state": {"tier": "low"}})
	for s in c.RUN["fleet"]: c.addXp(s, 80.0 if s == c.RUN["fleet"][0] else 62.0 + kit.rand(15))   # one perk waits (80 is its rank), the others are near one
	c.mapScreen()
	c._advance_sector()
	var cols: Array = c.RUN["map"]["cols"]
	var stops: Array = cols[-3] if sector == 2 else []
	if sector == 3:
		for col in cols: stops.append_array(col.filter(func(n): return n["type"] == "event"))
	for i in mini(stops.size(), FIGHTS.size()):
		stops[i].merge({"type": "event", "evId": FIGHTS[i]}, true)
		for key in ["enc", "shape", "rw", "arch", "mod", "relicOffer"]: stops[i].erase(key)
		c.RUN["seenEvents"].append(FIGHTS[i])
	c.saveRun()
	return c

# ---------------- one case ----------------
func _case(case_n: int, last: int) -> void:
	kit.deal(case_n)
	_tried = {}
	_met = {}
	_left = RELOADS
	_played = true
	_fight = {}
	_core = CORE[case_n / KIT.FACTIONS.size() % 2]
	_choice = ""
	var c = _open(case_n)
	kit.trail = ["%s from sector %d" % [c.RUN["fac"], int(c.RUN["sector"])]]
	var said := _or_error(_saved(c))
	if said != "":
		kit.fail(case_n, 0, said)
		return
	for step in range(1, last + 1):
		var before := KIT.canon(c.RUN) if _replaying else ""
		if c.B != null and c.modal_d == null and c.saved_battle == null and kit.rand(2) == 0 and not _rare(c): said = _save_round(c)
		var row := _row(c)
		var again := kit.rand(6) == 0 and _left > KEPT
		var t: Variant = null
		var on := false   # a card that _meet() closed was this step's press
		if said == "" and (again or (_is_new(c) and _left > (0 if row in LAST else 3))):
			_met[_pair(c)] = true
			kit.trail.append("relaunch on " + row)
			kit.count("Continue from " + row)
			if _played: kit.count("Continue from a run as it was played")
			if c.B != null and c.B["cfg"].has("hunter"): kit.count("Continue from a Hunter fight")
			if c.B != null and c.saved_battle == null: kit.count("Continue from a fight " + _fight[c]["door"])
			t = _relaunch(c)
			said = _saved(t)   # before either copy presses anything, or that press could write over what Continue spoiled
			if said == "" and row == "aspect": said = _offer(c, t)
			if said == "": said = _lands_law(c, t, row)
			if c.RUN == null: t = null   # the run is over, and the other copy is on the title
			elif said == "":
				said = _meet(c, t, row)
				on = said == "" and _row(c) != row and _is_new(c)
				if said == "apart":
					kit.count("apart")
					said = ""
					t = null
			if said != "" and not said.begins_with("P"): said = "P2: %s: %s" % [row, said]
		if said == "" and row != "end" and not on: said = _press(c, t, step)
		said = _or_error(said)
		if step == last and _replaying: kit.replayed(before, KIT.canon(c.RUN))
		if said != "": kit.fail(case_n, step, said)
		if said != "" or row == "end": break
		if t != null and (_played or (t.B != null and _rare(t)) or kit.rand(2) == 0):   # play on from the closed copy, or from the other one
			c = t
			_played = false
	print_hash = hash([print_hash, KIT.canon(c.RUN), KIT.canon(c.META)])

func _pair(c) -> String: return "%s at %s%s" % [_row(c), _stop_type(c), " " + _fight[c]["door"] if c.B != null and c.saved_battle == null else ""]
func _is_new(c) -> bool: return not _met.has(_pair(c))
# A fight opened in one of the ways that few fights are, and not closed yet in this case. A saved round would hide where it leads.
func _rare(c) -> bool: return _is_new(c) and _fight[c]["door"] != "entered from the map"

func _or_error(said: String) -> String:   # an engine error comes first: what follows it is noise
	var errs := kit.sink.take()
	return said if errs.is_empty() else "S1: " + errs[0]

func _press(c, t, step: int) -> String:
	var act := _choose(c, step)
	if act.is_empty(): return "P2: nothing to press on %s" % KIT.screen(c)
	var sector: float = c.RUN["sector"] if c.RUN != null else 0.0
	_tried[act[0]] = int(_tried.get(act[0], 0)) + 1
	kit.trail.append("%s %s" % [act[0], act[1]])
	kit.count("press")
	if act[0] in CORE: kit.count("pressed " + act[0])
	_act(c, act[0], act[1])
	if c.RUN != null and float(c.RUN["sector"]) > sector: kit.count("sector jump")
	var said := _saved(c)
	if said != "" or t == null: return said
	_act(t, act[0], act[1])
	kit.count("same next press")
	said = _same(c, t, "P3: after %s %s" % [act[0], act[1]])
	return said if said != "" else _saved(t)

# P1.
func _saved(c) -> String:
	if c.B != null or _equal(c.RUN, c.SAVED_RUN): return ""
	return "P1: %s shows what the checkpoint does not hold, %s" % [_row(c), KIT.parting(c.SAVED_RUN, c.RUN)]

func _equal(a, b) -> bool: return a == b or KIT.canon(a) == KIT.canon(b)   # a save writes 1 as 1.0, which only canon() takes as one number

# P1 for the flagship choice. The save holds its offer beside the run, so what was shown is compared with what comes back.
func _offer(c, t) -> String:
	if t.page["kind"] != "aspect" or (c.page["data"]["opts"] == t.page["data"]["opts"] and c.screen_acts() == t.screen_acts()): return ""
	return "P1: aspect showed %s, and Continue brings back %s" % [c.page["data"]["opts"], t.page["data"]["opts"]]

# Where the copy that came back parts from the one that was closed, or "". A run that was played and never loaded has not got every default
# yet, so its first Continue may add keys, but only empty ones and the save's version. It may not lose or change one.
func _parting(was, now, at := "run") -> String:
	if _equal(was, now): return ""
	return _first_parting(was, now, at) if _played else KIT.parting(was, now, at)

func _first_parting(was, now, at: String) -> String:
	if was is Dictionary and now is Dictionary:
		for k in now:
			if not was.has(k) and now[k] and k != "v": return "%s.%s is new, %s" % [at, k, str(now[k]).left(80)]
	elif not (was is Array and now is Array and was.size() == now.size()):
		return "" if KIT.canon([was]) == KIT.canon([now]) else KIT.parting(was, now, at)
	for k in (was if was is Dictionary else was.size()):
		var said := _first_parting(was[k], now.get(k), "%s.%s" % [at, k])
		if said != "": return said
	return ""

func _same(c, t, what: String) -> String:
	var said := _parting(c.RUN, t.RUN)
	if said != "": return "%s the run differs, %s" % [what, said]
	if c.RUN != null and KIT.purse(c.RUN) != KIT.purse(t.RUN): return "%s the purse is %s, not %s" % [what, KIT.purse(t.RUN), KIT.purse(c.RUN)]
	if c.rng.rng_s != t.rng.rng_s: return "%s the dice stand at %d, not %d" % [what, t.rng.rng_s, c.rng.rng_s]
	said = _parting(c.META, t.META, "profile")
	return "" if said == "" else "%s the profile differs, %s" % [what, said]

# ---------------- which row of the table a screen is ----------------
func _row(c) -> String:
	var modal: String = "" if c.modal_d == null else c.modal_d["kind"]
	var page: String = c.page["kind"]
	if c.B != null:
		if modal == "retreat": return "retreat"
		if c.saved_battle != null: return "saved round"
		return "event fight" if _way_back(c) == "battle" else "battle"
	match modal:
		"":
			if page == "fleet": return "fleet at the yard" if c.page["data"]["back"] == "shipyard" else "fleet on the map"
			return page
		"event", "relic_pick":
			var ev: Dictionary = c.modal_d["data"]["ev"]
			if ev.get("beat") == 3: return "card before a stop"
			return modal if modal == "relic_pick" or not ev.has("arc") else "story card"
		"event_result": return "event_result, stop waiting" if c.modal_d["data"].has("resumeStop") else "event_result"
		"promotions": return "promotions elsewhere" if c.RUN.get("reward") == null else "promotions in a prize"
		"victory": return "finale" if c.modal_d["data"].has("finale") else "victory"
	return modal

func _stop(run) -> Variant:
	if run == null or run.get("pos") == null: return null
	for col in run["map"]["cols"]:
		for n in col: if n["id"] == run["pos"]: return n
	return null

func _stop_type(c) -> String:
	var n = _stop(c.RUN)
	return "no stop" if n == null else n["type"]

func _way_back(c) -> String: return DOORS[_fight[c]["door"]]

# The table: where Continue must land. "" is the stop that waits behind a card, which _meet() compares with the one the card gives way to.
func _lands(c, row: String) -> String:
	match row:
		"aspect": return "aspect"
		"map", "fleet on the map", "eatCore", "card before a stop": return "map"
		"intro", "sector": return "map/event" if c.RUN.has("pendingArc") else "map"
		"story card", "event": return "map/event"
		"relic_pick": return "map" if c.modal_d["data"]["ev"].get("beat") == 3 else "map/event"
		"event_result": return "map/boon" if c.RUN.get("reward") != null else "map"   # a story card can pay a protocol
		"shipyard", "sell", "fleet at the yard": return "shipyard"
		"bought_refit": return "shipyard/bought_refit"
		"promotions in a prize": return "map/promotions"
		"promotions elsewhere":
			if c.page["kind"] == "shipyard" or c.page["data"].get("back") == "shipyard": return "shipyard"
			var n = _stop(c.RUN)
			return "" if n != null and n.has("queuedPendingStop") else "map"
		"repair_stop", "victory", "mod", "boon", "relic": return "map/" + row
		"finale": return "map/victory"
		"battle", "event fight": return _way_back(c)
		"retreat": return _way_back(c) if c.saved_battle == null else "battle"
		"saved round": return "battle"
		"defeat_report", "end": return "title"
	return ""

func _lands_law(c, t, row: String) -> String:
	var want := _lands(c, row)
	var got := KIT.screen(t)
	if want != "" and got != want: return "Continue opened %s, not %s" % [got, want]
	if want == "title":
		if KIT.enabled(t).any(func(a): return a[0] == "continueRun"): return "the title still offers Continue"
		return "" if _equal(t.META, c.META) else "the profile differs, %s" % KIT.parting(c.META, t.META, "profile")
	if want == "":   # its own screen, or his fight or a second queued card in front of it
		var own: String = {"shipyard": "shipyard", "drydock": "map/repair_stop"}.get(_stop_type(c), "battle")
		return "" if got in [own, "battle", "map/event"] else "Continue opened %s, not the waiting %s" % [got, _stop_type(c)]
	var run = _fight[c]["run"] if c.B != null and got != "battle" else c.RUN
	var said := _parting(run, t.RUN)
	if said != "": return "Continue changed the run, %s" % said
	if t.B == null or _equal(t.SAVED_RUN, c.SAVED_RUN): return ""
	return "Continue changed the checkpoint under the fight, %s" % KIT.parting(c.SAVED_RUN, t.SAVED_RUN)   # P1 does not look into a fight

# ---------------- from Continue to the same screen ----------------
# Both copies press what leads to the screen they share, then everything on it must match. "apart" when a captain's promotion came between
# a card and its stop: Continue is at the stop already, and the pick waits for a yard.
func _meet(c, t, row: String) -> String:
	match row:
		"intro", "sector", "event_result", "event_result, stop waiting": _act(c, c.modal_d["acts"][0][0], c.modal_d["acts"][0][1])
		"sell": _act(c, "closeModal", "")
		"fleet on the map": _act(c, "backMap", "")
		"fleet at the yard": _act(c, "backShipyard", "")
		"battle", "event fight", "retreat":
			if t.B == null and t.modal_d == null: _act(t, "enterNode", c.RUN["pos"])
			if t.B == null and t.modal_d != null: _act(t, "eventChoice", _choice)
			if row == "retreat": _act(t, "c3retreat", "")
	var said := _saved(c)
	if said != "": return said
	var now := _row(c)
	if now in ["eatCore", "card before a stop"] or (now == "relic_pick" and c.modal_d["data"]["ev"].get("beat") == 3): _act(t, "enterNode", t.availableNodes()[0])
	if now == "relic_pick": _act(t, "eventChoice", str(c.modal_d["data"]["i"]))
	if now == "promotions elsewhere":
		if t.page["kind"] != "shipyard" and (t.page["kind"] != "map" or t.modal_d != null): return "apart"
		_act(t, "promote", c.modal_d["data"]["ships"][0]["uid"])
	said = _same(c, t, "on the same screen")
	if said != "": return said
	said = _parting(_card(c), _card(t), "screen")
	return _saved(t) if said == "" else "Continue shows other things on %s: %s" % [now, said]

# What a screen offers. The hull a field patch gave back is only told once, on the first showing of the victory card (issue 4546).
func _card(c) -> Dictionary:
	var data: Dictionary = {"battle": c.B} if c.B != null else (c.page if c.modal_d == null else c.modal_d)["data"].duplicate()
	data.erase("fieldPatch")
	data.erase("extra")
	if c.page["kind"] == "aspect": data["launch"] = c._launch_rng   # Back from here gives the next Launch these dice
	return {"kind": "page" if c.modal_d == null else c.modal_d["kind"], "data": data, "buttons": c.screen_acts()}

# A round of a fight goes by and is saved, as the battle scene does it. The dice have moved on from the ones the fight began with.
func _save_round(c) -> String:
	c.B["round"] = 2 + kit.rand(3)
	for i in 1 + kit.rand(4): c.rnd()
	for u in c.B["units"]: u["hp"] = ceilf(float(u["hp"]) * 0.9)
	var snap := Snap.pack({"B": c.B, "run": c.RUN})
	snap.merge({"round": c.B["round"], "fp": _fp})
	kit.trail.append("round %d is saved" % c.B["round"])
	return "" if c.save_battle_round(snap) else "P2: the round save was refused"

# ---------------- a random button ----------------
func _choose(c, step: int) -> Array:
	var acts := KIT.enabled(c).filter(func(a): return not a[0] in LEAVES)
	if acts.is_empty(): return []
	if c.B != null and c.modal_d == null:
		var roll := kit.rand(20)
		if roll < 3 and acts.any(func(a): return a[0] == "c3retreat"): return ["c3retreat", ""]
		if roll < 7 and step >= LATE and (c.RUN["fac"] != "chorus" or c.RUN["eatCoreSeen"]): return ["battle", "loss"]
		if roll < 10 and c.B["cfg"].has("eventRelic"): return ["c3retreat", ""]   # more often, for the retry it leaves behind
		return ["battle", "partial" if roll > 17 else "win"]
	var ships: Array = [] if c.RUN == null else c.RUN["fleet"]
	if c.modal_d != null:   # the ship cards on these three are the screen's own, not in the list of buttons
		match c.modal_d["kind"]:
			"bought_refit":
				for s in ships: if c.canFitModule(s, c.modal_d["data"]["module"]): acts.append(["fitBoughtRefit", s["uid"], 1])
			"mod":
				for m in c.modal_d["data"]["opts"]:
					for s in ships: if c.canFitModule(s, m): acts.append(["fitRewardRefit", "%s:%s" % [m, s["uid"]], 1])
			"victory":
				for i in c.modal_d["data"]["wrecks"].size():
					var m = c.modal_d["data"]["wrecks"][i]["yield"].get("mod")
					for s in ships: if c.jt(m) and c.canFitModule(s, m): acts.append(["fitWreckRefit", "%d:%s" % [i, s["uid"]], 1])
	var names := []   # a kind of button first, then one of them, so six repair buttons do not drown the one core
	for a in acts: if not names.has(a[0]): names.append(a[0])
	if names.has(_core): names = [_core]
	for on in ON:
		if names.has(on) and names.size() > 1:
			if kit.rand(100) < ON[on]: names = [on]
			else: names.erase(on)
	var name: String = _rarest(names) if kit.rand(2) == 0 else kit.pick(names)
	acts = acts.filter(func(a): return a[0] == name)
	if name == "eventChoice":   # few cards offer a fight or a relic trade, so those mostly get one
		var rare := acts.filter(func(a):
			var r = c.modal_d["data"]["ev"]["o"][int(str(a[1]).get_slice(":", 0))].get("r")
			return r is Dictionary and (r.has("fight") or r.has("payRelic")))
		if not rare.is_empty() and kit.rand(3) > 0: acts = rare
	if name == "enterNode":   # the kind of stop and prize this case has seen least
		var kind := func(a):
			var n: Dictionary = c.findNode(a[1])
			return "%s %s" % [n["type"], n["rw"]["k"] if n.has("rw") else ""]
		var least := _rarest(acts.map(kind))
		_tried[least] = int(_tried.get(least, 0)) + 1
		acts = acts.filter(func(a): return kind.call(a) == least)
	var act: Array = kit.pick(acts)
	return [name, str(act[1]) + ("?" if name == "buyMod" and kit.rand(3) > 0 else "")]

func _rarest(names: Array) -> String:   # one of those this case has tried least
	var least: int = names.map(func(n): return int(_tried.get(n, 0))).min()
	return kit.pick(names.filter(func(n): return int(_tried.get(n, 0)) == least))
