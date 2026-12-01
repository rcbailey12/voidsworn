# Issue 2463 D1 (playtest Nov 30): "turn doesnt end when you have an open weapon to fire but you can't turn or do anything
# with it". Shot b2_12: no move left, two guns fired, one gun Ready with no enemy in its arc, Focus fire still offered.
#   godot --headless --path godot --script res://scenes/battle/test/nothing_left_2463_test.gd
# The acting ship has fired (so no brace, no move, no turn: 7.9) and every enemy is out of reach:
#   1. Focus fire or Blood frenzy ready: nothing left, and the ship ends on its own after the toast;
#   2. a gun that can still hit someone keeps it open, Focus fire or not;
#   3. every ability in the game, with a useful and a useless case where it has one, against the shared rules answer
#      (rules.gd abilityUseful and canStillAct): the auto end and the End ship step agree with it;
#   4. Brace keeps an unfired ship open; botAbility reads the same answer;
#   5. an admiral tree move bonus keeps a spent ship open; 6. a ship boxed in by rock with movement left has no move;
#   6 also: Overburn in that box is no use; a legal pivot that brings a ready gun to bear keeps a ship open; the bot taking
#      over mid-battle turns the person's handoff off;
#   7. through the public fire(): a person's last shot leaves Shield surge on offer; spent, the toast then the end.
extends SceneTree
@warning_ignore_start("untyped_declaration", "unsafe_method_access", "unsafe_call_argument", "inference_on_variant", "unsafe_property_access")

const Battle := preload("res://scenes/battle/battle.gd")
const API := preload("res://rules/battle_api.gd")
const Sfx := preload("res://audio/sfx.gd")

class TestHud extends "res://ui/battle/hud.gd":
	var toasts := []
	func _ready() -> void:
		pass
	func toast(text: String) -> void:
		toasts.append(text)

class TestBattle extends Battle:
	var ended_how := ""
	var act_id := ""
	func _ready() -> void:
		pass
	func _process(_dt: float) -> void:
		pass
	func _refresh_ui() -> void:
		pass
	func _can_act() -> bool:
		return true
	func _active_id() -> String:
		return act_id
	func _end_ship(how: String) -> void:
		ended_how = how

var fails := 0
var api
var b
var ship: Dictionary


func check(ok: bool, message: String) -> void:
	print(("PASS  " if ok else "FAIL  ") + message)
	if not ok: fails += 1


func _initialize() -> void:
	_run.call_deferred()


# s1 with the first player ship acting, out of moves, one gun fired, every enemy far off its bow
var cmd_ok := false
func _setup(ab: String, scen := "s1", cmd := false) -> void:
	api.new_battle_scenario(scen)
	cmd_ok = api.command() if cmd else false   # the admiral's Command, played through the real action (RULEBOOK 12.2)
	ship = api.R.alive("player")[0]
	ship["ab"] = ab
	ship["abCd"] = 0
	ship["mp"] = 0
	ship["turnsLeft"] = 0
	ship["postFire"] = true
	var fired := false
	for w in ship["weapons"]:
		if w["k"] != "flak" and not fired:
			w["fired"] = true
			fired = true
	var q := 30
	for e in api.R.alive("enemy"):
		e["q"] = q; e["r"] = -20
		q += 2
	api.R.B["activeUnit"] = ship
	api.version += 1
	b.V = api.view()
	b._index_view()
	b.act_id = str(ship["id"])
	b.sel = b.act_id


func R0():
	return api.R


func _any_gun_can() -> bool:
	for w in b._ui(b.act_id).get("weapons", []):
		for t in w.get("targets", []):
			if t.get("can", false): return true
	return false


# A spent ship with Overburn ready, boxed in by rock except an open lane off its bow+dd side with a foe at the lane's end.
# scen "" is s1 with no admiral tree; a tree scenario (its lineage as the scenario sets it) plays its admiral's Command
# first through api.command(). t_heg_rotation (Maren's Standard Rotation, Iron) also puts an ally at the stern for the
# swap. Returns the foe's id.
func _lane_fixture(mpv: int, dd: int, block_t, scen := "") -> String:
	_setup("overburn", "s1" if scen == "" else scen, scen != "")
	var R = api.R
	ship["mp"] = mpv; ship["postMp"] = mpv; ship["turnsLeft"] = 1
	for k2 in range(-3, 4):
		for j2 in range(-3, 4):
			var cq := int(ship["q"]) + k2; var cr := int(ship["r"]) + j2
			if (k2 != 0 or j2 != 0) and R.hdist(ship, {"q": cq, "r": cr}) <= 2: R.B["terrain"][R.hkey(cq, cr)] = block_t
	var dv = R.DIRS[(int(ship["facing"]) + dd) % 6]
	var nq := int(ship["q"]) + int(dv[0]); var nr := int(ship["r"]) + int(dv[1])
	R.B["terrain"].erase(R.hkey(nq, nr)); R.B["terrain"].erase(R.hkey(nq + int(dv[0]), nr + int(dv[1])))
	var foe: Dictionary = R.alive("enemy")[0]
	for e in R.alive("enemy"):   # every other foe well away
		if not is_same(e, foe): e["q"] = int(ship["q"]) + 30; e["r"] = -20
	foe["q"] = nq + int(dv[0]); foe["r"] = nr + int(dv[1])
	var allies := []
	for a in R.alive("player"):
		if not is_same(a, ship) and not R.jt(a.get("isSq")): allies.append(a)
	for a in allies: a["q"] = int(ship["q"]) - 30; a["r"] = 20   # allies away, unless the swap fixture wants one beside it
	if scen == "t_heg_rotation" and allies.size() > 0:
		var bv = R.DIRS[(int(ship["facing"]) + 3) % 6]   # the stern side, away from the lane
		var aq := int(ship["q"]) + int(bv[0]); var ar := int(ship["r"]) + int(bv[1])
		R.B["terrain"].erase(R.hkey(aq, ar))
		allies[0]["q"] = aq; allies[0]["r"] = ar
	return str(foe["id"])


# What the ship can really reach, played with the real actions on fresh fixtures: the hexes it can end on, plus every ram
# target after each run of up to three turns in place (rotateUnit), with Overburn used first (useAbility) when ob is set.
# The oracle the query (abilityUseful, _moveOptions) is held to (Codex round 7).
var mirror_seen := false
var swap_seen := false
func _real_options(mpv: int, dd: int, block_t, scen: String, ob: bool) -> Dictionary:
	var R = api.R
	var opts := {}
	var seqs: Array = [[]]
	var frontier: Array = [[]]
	for depth in 3:
		var nxt: Array = []
		for sq in frontier:
			for d in [1, 5]: nxt.append(sq + [d])
		seqs.append_array(nxt); frontier = nxt
	for sq in seqs:
		_lane_fixture(mpv, dd, block_t, scen)
		if ob and not R.useAbility(ship): return {"overburn refused": true}
		if sq.is_empty():
			for k in _dest_keys(): opts[k] = true
		var at := [int(ship["q"]), int(ship["r"])]
		for d in sq: R.rotateUnit(ship, d)
		if R.jt(ship.get("treeMirrorUsed")): mirror_seen = true
		if at != [int(ship["q"]), int(ship["r"])]: swap_seen = true
		var ri = R.ramInfo(ship)
		if ri != null: opts["ram:" + str(ri.t["id"])] = true
	return opts


# The mirror replay: t_mirrorturns with its Command played, a ship that has not fired with one ready bow gun bearing on a
# foe dead ahead, rock all round except a lane off bow+2 with a second foe at its end, no movement until Overburn. Returns
# the lane foe's id, or "" if the scenario does not fit.
func _mirror_fixture(block_t) -> String:
	_setup("overburn", "t_mirrorturns", true)
	var R = api.R
	ship["postFire"] = false; ship["mp"] = 0; ship["postMp"] = 0; ship["turnsLeft"] = 2
	var gun := -1
	for i in ship["weapons"].size():
		var w: Dictionary = ship["weapons"][i]
		w["fired"] = true
		if gun < 0 and w["k"] not in ["flak", "torp"]: gun = i
	if gun < 0: return ""
	var mid := false   # a hex with the whole box and lane on the board
	for cq in range(-12, 13):
		for cr in range(0, 24):
			var ok := true
			for k2 in range(-3, 4):
				for j2 in range(-3, 4):
					if R.hdist({"q": cq, "r": cr}, {"q": cq + k2, "r": cr + j2}) <= 3 and not R.onBoard(cq + k2, cr + j2): ok = false
			if ok and R.unitAt(cq, cr) == null:
				ship["q"] = cq; ship["r"] = cr; mid = true; break
		if mid: break
	if not mid: return ""
	ship["weapons"][gun]["fired"] = false; ship["weapons"][gun]["cdLeft"] = 0; ship["weapons"][gun]["arc"] = "F"
	ship["weapons"][gun]["r"] = 1   # a short bow gun: only the foe dead ahead, so the mirror sends either first turn back to it
	for k2 in range(-3, 4):
		for j2 in range(-3, 4):
			var cq := int(ship["q"]) + k2; var cr := int(ship["r"]) + j2
			if (k2 != 0 or j2 != 0) and R.hdist(ship, {"q": cq, "r": cr}) <= 2: R.B["terrain"][R.hkey(cq, cr)] = block_t
	var foes: Array = R.alive("enemy")
	if foes.is_empty(): return ""
	if foes.size() < 2:   # the scenario fields one foe; a copy of it is the one dead ahead
		var twin: Dictionary = foes[0].duplicate(true)
		twin["id"] = str(foes[0]["id"]) + "_twin" if foes[0]["id"] is String else 9901
		R.B["units"].append(twin)
		foes = R.alive("enemy")
	for e in foes: e["q"] = int(ship["q"]) + 30; e["r"] = -20
	for a in R.alive("player"):
		if not is_same(a, ship) and not R.jt(a.get("isSq")): a["q"] = int(ship["q"]) - 30; a["r"] = 20
	var av = R.DIRS[int(ship["facing"]) % 6]
	var aq := int(ship["q"]) + int(av[0]); var ar := int(ship["r"]) + int(av[1])
	R.B["terrain"].erase(R.hkey(aq, ar)); foes[0]["q"] = aq; foes[0]["r"] = ar
	var dv = R.DIRS[(int(ship["facing"]) + 2) % 6]
	var nq := int(ship["q"]) + int(dv[0]); var nr := int(ship["r"]) + int(dv[1])
	R.B["terrain"].erase(R.hkey(nq, nr)); R.B["terrain"].erase(R.hkey(nq + int(dv[0]), nr + int(dv[1])))
	foes[1]["q"] = nq + int(dv[0]); foes[1]["r"] = nr + int(dv[1])
	return str(foes[1]["id"])


# the hexes the acting ship can end on now, sorted
func _dest_keys() -> Array:
	var out := []
	for st in api.R.computeReach(ship, true).states:
		var k: String = api.R.hkey(st.q, st.r)
		if (int(st.q) != int(ship["q"]) or int(st.r) != int(ship["r"])) and not out.has(k): out.append(k)
	out.sort()
	return out


func _run() -> void:
	api = API.new()
	var error: String = api.load_rules()
	if error != "":
		printerr("FAIL: ", error)
		quit(1)
		return
	b = TestBattle.new()
	b.hud = TestHud.new()
	b.sfx = Sfx.new()
	b.api = api
	root.add_child(b)
	# 1. Focus fire and Blood frenzy with nothing to shoot
	for ab in ["focus", "frenzy"]:
		_setup(ab)
		var ui: Dictionary = b._ui(b.act_id)
		check(bool(ui.get("ability", {}).get("ready", false)), "%s: the rules still call the ability ready" % ab)
		check(not _any_gun_can() and not bool(ui.get("orders", {}).get("brace", false)) and int(b.VU[b.act_id].get("moveLeft", 0)) == 0,
			"%s: no gun can hit anyone, no brace, no move (the b2_12 state)" % ab)
		check(b._nothing_left(b.act_id), "%s: the ship has nothing left to do" % ab)
		b.ended_how = ""
		b.hud.toasts.clear()
		await b._auto_end(b.act_id)
		check(b.hud.toasts.size() == 1 and b.ended_how == "nothing_left", "%s: it ends on its own after the toast (%s)" % [ab, b.ended_how])
	# 2. a gun that bears keeps the ship open
	_setup("focus")
	var e0: Dictionary = api.R.alive("enemy")[0]
	var bears := false
	for dq in range(-8, 9):
		for dr in range(-8, 9):
			e0["q"] = int(ship["q"]) + dq; e0["r"] = int(ship["r"]) + dr
			api.version += 1
			b.V = api.view(); b._index_view()
			if _any_gun_can():
				bears = true
				break
		if bears: break
	check(bears and not b._nothing_left(b.act_id), "a gun that can still hit an enemy keeps the ship open")
	# Focus fire and Blood frenzy are useful once a gun can hit (Astra on PR 2470)
	check(bears and R0().abilityUseful(ship), "focus: useful while a gun can hit an enemy")
	ship["ab"] = "frenzy"
	check(bears and R0().abilityUseful(ship), "frenzy: useful while a gun can hit an enemy")
	# 3. every ability in the game (rules ABILITIES), in the spent state, against the shared rules answer
	#    (rules.gd abilityUseful / canStillAct, issue 2463 R490). [ability, setup, expected useful, why]
	var R = api.R
	var cases := [
		["evasive", "", false, "after firing with no move left the rules refuse it (canAbility)"],
		["phase", "", false, "after firing with no move left the rules refuse it"],
		["overburn", "", false, "after firing with no move left the rules refuse it"],
		["focus", "", false, "only boosts guns, and no gun can hit"],
		["frenzy", "", false, "only boosts guns, and no gun can hit"],
		["launch", "", false, "wings come back at turn start, never by hand"],
		["ionpulse", "", false, "no shielded enemy within 4"],
		["ionpulse", "near_shielded", true, "a shielded enemy within 4"],
		["nova", "", false, "no enemy inside any blast"],
		["nova", "enemy_on_hex", true, "an enemy on a marked hex"],
		["nova", "mixed_blast", true, "the only blast with an enemy also takes an ally: legal, the player's call"],
		["evasive", "post_moves", true, "a post-fire move budget left (Glasswright)"],
		["phase", "post_moves", true, "a post-fire move budget left (Glasswright)"],
		["overburn", "post_moves", true, "a post-fire move budget left (Glasswright)"],
		["reload", "", false, "every tube loaded"],
		["blink", "cooldown", false, "on cooldown"],
		["surge", "", false, "shields already full and online (Artoo on PR 2470)"],
		["surge", "hurt_shield", true, "shields below full"],
		["surge", "shield_offline", true, "shields knocked offline"],
		["regrow", "", false, "hull already full"],
		["regrow", "hurt_hull", true, "hull below full"],
		["reclaim", "", false, "no hurt ship within 3"],
		["reclaim", "hurt_hull", true, "its own hull is hurt"],
		["reload", "torp_fired", true, "a tube is empty: Reload cuts its wait"],
		["blink", "", true, "a hex to jump to"],
	]
	var seen := {}
	for c in cases:
		var ab: String = c[0]
		seen[ab] = true
		_setup(ab)
		match str(c[1]):
			"near_shielded":
				var e: Dictionary = R.alive("enemy")[0]
				e["q"] = int(ship["q"]) + 3; e["r"] = int(ship["r"])
				if float(R.z0(e.get("shMax"))) <= 0.0: e["shMax"] = 30
				e["shp"] = e["shMax"]
			"enemy_on_hex":
				var hx: Array = R.novaTargets(ship)
				var e: Dictionary = R.alive("enemy")[0]
				for h in hx:
					if not R.alive("player").any(func(t): return R.hdist(t, h) <= 1):
						e["q"] = int(h.q); e["r"] = int(h.r)
						break
			"mixed_blast":
				var hx2: Array = R.novaTargets(ship)
				var foes2: Array = R.alive("enemy")
				var ally: Dictionary = R.alive("player")[1] if R.alive("player").size() > 1 else {}
				if hx2.size() > 0 and not ally.is_empty():
					var h0 = hx2[hx2.size() - 1]
					foes2[0]["q"] = int(h0.q); foes2[0]["r"] = int(h0.r)
					ally["q"] = int(h0.q); ally["r"] = int(h0.r)   # stacked for the test: every blast that takes the enemy takes the ally
			"post_moves":
				ship["mp"] = 2; ship["postMp"] = 2
			"cooldown":
				ship["abCd"] = 2
			"hurt_shield":
				ship["shMax"] = max(float(R.z0(ship.get("shMax"))), 40.0); ship["shp"] = float(ship["shMax"]) - 10.0
			"shield_offline":
				ship["shMax"] = max(float(R.z0(ship.get("shMax"))), 40.0); ship["shp"] = ship["shMax"]; ship["st"]["shieldOff"] = 2
			"hurt_hull":
				ship["hp"] = int(ship["maxHp"]) - 20
			"torp_fired":
				var has_torp := false
				for w in ship["weapons"]:
					if w["k"] == "torp":
						w["fired"] = true; has_torp = true
				if not has_torp:
					ship["weapons"].append({"k": "torp", "fired": true, "cdLeft": 2, "r": 8, "arc": "F", "n": 1, "dmg": 30, "off": 0})
			_:
				if ab == "reload":
					for w in ship["weapons"]:
						if w["k"] == "torp": w["fired"] = false; w["cdLeft"] = 0
					for w in ship["weapons"]:   # a gun other than a tube has fired, so Brace is gone as in the b2_12 state
						if w["k"] not in ["torp", "flak"]:
							w["fired"] = true
							break
				if ab == "surge":
					ship["shMax"] = max(float(R.z0(ship.get("shMax"))), 40.0); ship["shp"] = ship["shMax"]; ship["st"]["shieldOff"] = 0
		api.version += 1
		b.V = api.view(); b._index_view()
		var useful: bool = R.abilityUseful(ship)
		var ui: Dictionary = b._ui(b.act_id)
		check(useful == bool(c[2]) and bool(ui.get("ability", {}).get("useful", not useful)) == useful,
			"%s %s: useful now %s (%s)" % [ab, str(c[1]) if str(c[1]) != "" else "spent", str(useful), c[3]])
		var moves: bool = R.postFireMp(ship) > 0
		check(b._nothing_left(b.act_id) == (not useful and not moves), "%s %s: the auto end agrees (nothing left %s)" % [ab, str(c[1]), str(not useful and not moves)])
		var card: Dictionary = b._card_info()
		var steps: Array = card.get("steps", [])
		check(steps.size() == 3 and str(steps[2].get("st", "")) == ("now" if not useful and not moves else "todo"),
			"%s %s: the End ship step lights from the same answer (%s)" % [ab, str(c[1]), str(steps[2].get("st", "")) if steps.size() == 3 else "no card"])
		if str(c[1]) == "mixed_blast":
			check(R.botAbility(ship, true) == null, "nova mixed_blast: the bot declines (it never hits its own ships)")
	for ab in R.ABILITIES.keys():
		check(seen.has(ab), "the verdict table covers %s" % ab)
	# 4. brace: a ship that has not fired still has Brace, so it stays open; the AI reads the same answer
	_setup("focus")
	for w in ship["weapons"]: w["fired"] = false
	ship["postFire"] = false
	api.version += 1
	b.V = api.view(); b._index_view()
	check(R.canOrder(ship, "brace") and not b._nothing_left(b.act_id), "unfired with Brace on offer: the ship stays open")
	_setup("focus")
	check(R.botAbility(ship, true) == null, "the player test policy (botAbility) skips a useless Focus fire")
	# 5. an admiral tree move bonus (Hullbreakers Loose Pack, +1 movement) still moves a ship with 0 post-fire movement
	_setup("focus")
	var had_tree = R.B.get("tree")
	R.B["tree"] = [{"k": "loosePack"}]
	api.version += 1
	b.V = api.view(); b._index_view()
	check(R.postFireMp(ship) == 0 and R.canStillAct(ship) and not b._nothing_left(b.act_id), "Loose Pack's extra hex keeps a spent ship open (computeReach counts it)")
	R.B["tree"] = had_tree
	# 6. boxed in: movement left but no other hex to reach is no move (Astra on PR 2470)
	_setup("focus")
	ship["mp"] = 2; ship["postMp"] = 2
	var block_t = null
	for k in R.BLOCKING.keys():
		if R.jt(R.BLOCKING[k]): block_t = k; break
	var had_terrain: Dictionary = R.B["terrain"].duplicate()
	for dq in range(-3, 4):
		for dr in range(-3, 4):
			var hq := int(ship["q"]) + dq; var hr := int(ship["r"]) + dr
			if (dq != 0 or dr != 0) and R.hdist(ship, {"q": hq, "r": hr}) <= 2: R.B["terrain"][R.hkey(hq, hr)] = block_t
	api.version += 1
	b.V = api.view(); b._index_view()
	check(block_t != null and R.postFireMp(ship) > 0 and not R.canStillAct(ship) and b._nothing_left(b.act_id),
		"boxed in by rock with movement left: nothing left (postFireMp %d)" % R.postFireMp(ship))
	# Overburn in the same box: three more points still reach nowhere, so it is no use (Astra round 3)
	ship["ab"] = "overburn"
	check(R.canAbility(ship) and not R.abilityUseful(ship) and int(ship["mp"]) == 2 and int(ship["postMp"]) == 2,
		"boxed in: Overburn opens no hex and no ram, so it is not useful (and the query leaves movement at 2)")
	# one pocket hex opened beside it: the ship can move there already, and three more points reach nothing new, so
	# Overburn would spend its cooldown for nothing (Astra round 4)
	var pocket = null
	for k in R.B["terrain"].keys():
		var hp: Array = Array(str(k).split(","))
		if hp.size() == 2 and R.hdist(ship, {"q": int(hp[0]), "r": int(hp[1])}) == 1: pocket = k; break
	if pocket != null: R.B["terrain"].erase(pocket)
	check(pocket != null and R.canStillAct(ship) and not R.abilityUseful(ship), "a one-hex pocket the ship can already reach: Overburn opens nothing new, so it is not useful (pocket %s)" % str(pocket))
	# a ram that only a turn plus Overburn's extra points reach (Codex round 5): an open lane off one bow side, the foe at
	# its end; before Overburn the turn eats the last point, after it the ship turns and still has the run. Proved by
	# playing the real actions (useAbility, rotateUnit, ramInfo) on fresh fixtures (Codex round 6, RULEBOOK 12.2).
	var lane := []
	for mpv in [1, 2, 3]:
		for dd in [1, 5]:
			if not lane.is_empty(): break
			var fid := _lane_fixture(mpv, dd, block_t)
			R.rotateUnit(ship, dd)   # no Overburn: the turn eats the last point
			var no_ob = R.ramInfo(ship)
			fid = _lane_fixture(mpv, dd, block_t)
			var hexes_b := _dest_keys()
			check(R.useAbility(ship), "lane mp%d bow+%d: Overburn is used for real" % [mpv, dd])
			var hexes_a := _dest_keys()
			R.rotateUnit(ship, dd)
			var with_ob = R.ramInfo(ship)
			if no_ob == null and with_ob != null and str(with_ob.t["id"]) == fid and hexes_b == hexes_a: lane = [mpv, dd]
	check(not lane.is_empty(), "a ram only a turn plus Overburn reaches, played for real: no ram without it, the ram with it, the same hexes to end on")
	if not lane.is_empty():
		_lane_fixture(lane[0], lane[1], block_t)
		check(R.abilityUseful(ship) and R.ramInfo(ship) == null, "that ram counts: Overburn is useful, though no ram lies on the starting heading (movement %d, lane at bow+%d)" % lane)
		# Standard Rotation (Maren's lineage from the scenario, Iron played through the real Command): the real turn swaps
		# the ship with the ally beside it, so that ram never happens; the query plays the turn on a copy and agrees
		_lane_fixture(lane[0], lane[1], block_t, "t_heg_rotation")
		check(cmd_ok and R.treeSkill("rotation") != null and R.cmdActive("player", "iron"), "Maren's scenario: Standard Rotation in the tree and Iron given through the Command")
		var useful_swap: bool = R.abilityUseful(ship)
		var at := [int(ship["q"]), int(ship["r"])]
		check(R.useAbility(ship), "Standard Rotation: Overburn is used for real")
		R.rotateUnit(ship, lane[1])
		var swapped: bool = at != [int(ship["q"]), int(ship["r"])]
		check(swapped and R.ramInfo(ship) == null, "Standard Rotation: the real turn swaps the ship with its ally and no ram follows")
		check(not useful_swap, "so Overburn is not counted useful there (the query plays the turn on a copy)")
		_lane_fixture(lane[0], lane[1], block_t, "t_heg_rotation")
		var snap := str(R.B)
		var seed: int = R.rng.rng_s
		R.abilityUseful(ship); R.canStillAct(ship)
		check(str(R.B) == snap and R.rng.rng_s == seed, "the played query leaves the live battle and the dice unchanged")
	# the query against the real actions (Codex round 7): for s1, Maren's Standard Rotation and the mirror turn (each
	# lineage from its scenario, the Command played for real), every lane side and movement, Overburn counts exactly when
	# the real turns after it reach something they do not reach without it
	mirror_seen = false; swap_seen = false
	var agree := 0; var total := 0; var gains := 0
	var misses := []
	for scen in ["", "t_heg_rotation", "t_mirrorturns"]:
		for mpv in [1, 2]:
			for dd in [1, 2, 4, 5]:
				var before := _real_options(mpv, dd, block_t, scen, false)
				var after := _real_options(mpv, dd, block_t, scen, true)
				var gain := false
				for k in after:
					if not before.has(k): gain = true
				_lane_fixture(mpv, dd, block_t, scen)
				var said: bool = R.abilityUseful(ship)
				total += 1
				if after.has("overburn refused"): misses.append("%s mp%d bow+%d: Overburn refused" % [scen, mpv, dd]); continue
				if gain: gains += 1
				if said == gain: agree += 1
				else: misses.append("%s mp%d bow+%d: query %s, real %s" % [scen if scen != "" else "s1", mpv, dd, str(said), str(gain)])
	check(misses.is_empty(), "Overburn's verdict matches the real actions in all %d fixtures (%d with a gain) %s" % [total, gains, str(misses)])
	check(gains > 0 and gains < total, "the oracle sees both answers (%d of %d gain)" % [gains, total])
	# the replay Codex round 7 found: the mirror turn (Thorne's lineage from its scenario, the Command played for real, which
	# also gives the rider's free turns) sends the first turn straight back to the start heading, a gun bearing there; only
	# the mirror flag differs from the start, so a search keyed on position, heading and movement stopped there and never
	# tried the turns after it (0, 0, 1, 2) that bring the lane, and the ram, round
	var rams_q := []
	var rams_r := []
	var mirror_case := _mirror_fixture(block_t)
	check(mirror_case != "" and cmd_ok and R.riderFace(ship) and R.treeSkill("mirrorTurns") != null, "mirror replay: the scenario's lineage, the Command and its free turns are in play (%s)" % mirror_case)
	if mirror_case != "":
		check(R.useAbility(ship), "mirror replay: Overburn is used for real")
		for k in R._moveOptions(ship):
			if str(k).begins_with("ram:"): rams_q.append(str(k))
		var seqs: Array = [[]]
		var frontier: Array = [[]]
		for depth in 3:
			var nxt: Array = []
			for sq in frontier:
				for d in [1, 5]: nxt.append(sq + [d])
			seqs.append_array(nxt); frontier = nxt
		var first_back := false
		for sq in seqs:
			_mirror_fixture(block_t)
			check(R.useAbility(ship), "mirror replay %s: Overburn is used for real" % str(sq))
			var f0 := int(ship["facing"])
			for i in sq.size():
				R.rotateUnit(ship, sq[i])
				if i == 0 and int(ship["facing"]) == f0 and R.jt(ship.get("treeMirrorUsed")): first_back = true
			var ri = R.ramInfo(ship)
			if ri != null and not rams_r.has("ram:" + str(ri.t["id"])): rams_r.append("ram:" + str(ri.t["id"]))
		rams_q.sort(); rams_r.sort()
		check(first_back, "mirror replay: a real first turn ends back on the start heading with the mirror spent")
		check(rams_r.has("ram:" + mirror_case), "mirror replay: the real turns that follow reach the ram")
		check(rams_q == rams_r, "mirror replay: the query lists the same ram targets as the real turns (%s vs %s)" % [str(rams_q), str(rams_r)])
	check(mirror_seen, "the mirror turn fired on a real turn in that walk")
	check(swap_seen, "Standard Rotation swapped on a real turn in that walk")
	# out in the open, from a fresh fixture: Overburn reaches new hexes, so it is useful
	_setup("overburn")
	ship["mp"] = 2; ship["postMp"] = 2
	check(R.abilityUseful(ship), "out of the box: Overburn reaches new hexes, so it is useful again")
	# 6b. a legal pivot that brings a ready gun to bear counts (Astra round 3), and so does a run of turns: a skill's free
	#     turn then an ordinary one (Astra round 4). [name, steps the foe needs, steps that must not reach it, free turn]
	for pc in [["one turn", [1, 5], [], 0], ["two turns (skill's free turn, then an ordinary one)", [2, 4], [1, 5], 1]]:
		_setup("focus")
		ship["mp"] = 1; ship["postMp"] = 1; ship["turnsLeft"] = 1; ship["treeFreeTurn"] = pc[3]
		var gi := -1
		var foe: Dictionary = R.alive("enemy")[0]
		var found := false
		var f0 = ship["facing"]
		for i in ship["weapons"].size():
			var w: Dictionary = ship["weapons"][i]
			if w["k"] in ["flak", "torp"]: continue
			var was_fired = w.get("fired", false)
			var was_arc = w["arc"]
			w["fired"] = false
			if w["arc"] == "T": w["arc"] = "F"   # a fixed bow gun for the test: an all-round turret never needs a pivot
			for dq in range(-8, 9):
				for dr in range(-8, 9):
					foe["q"] = int(ship["q"]) + dq; foe["r"] = int(ship["r"]) + dr
					if R.hdist(ship, foe) < 2 or R.canFire(ship, w, foe): continue
					var near := false
					for d in pc[2]:
						ship["facing"] = (int(f0) + d) % 6
						if R.canFire(ship, w, foe): near = true
						ship["facing"] = f0
					if near: continue
					for d in pc[1]:
						ship["facing"] = (int(f0) + d) % 6
						if R.canFire(ship, w, foe): found = true
						ship["facing"] = f0
						if found: break
					if found: break
				if found: break
			if found: gi = i; break
			w["fired"] = was_fired; w["arc"] = was_arc
		for i in ship["weapons"].size():   # only that gun is ready
			if i != gi: ship["weapons"][i]["fired"] = true
		for k in range(-2, 3):
			for j in range(-2, 3):
				var hq := int(ship["q"]) + k; var hr := int(ship["r"]) + j
				if R.hdist(ship, {"q": hq, "r": hr}) == 1 and not (hq == int(foe["q"]) and hr == int(foe["r"])):
					R.B["terrain"][R.hkey(hq, hr)] = block_t
					if not R.los(ship, foe):   # rock on the line of fire: an ally holds that hex instead (a ship cannot end there)
						R.B["terrain"].erase(R.hkey(hq, hr))
						for a2 in R.alive("player"):
							if not is_same(a2, ship) and R.hdist(a2, ship) > 1: a2["q"] = hq; a2["r"] = hr; break
		var moved_somewhere := false
		for st in R.computeReach(ship, true).states:
			if int(st.q) != int(ship["q"]) or int(st.r) != int(ship["r"]): moved_somewhere = true
		check(not moved_somewhere, "%s: the box leaves no other hex to move to" % pc[0])
		var keep_mp := [ship["mp"], ship["postMp"], ship["turnsLeft"], ship["treeFreeTurn"], ship["facing"]]
		check(found and R.canStillAct(ship), "%s: a pivot that brings a ready gun to bear keeps the ship open (gun %d)" % [pc[0], gi])
		check([ship["mp"], ship["postMp"], ship["turnsLeft"], ship["treeFreeTurn"], ship["facing"]] == keep_mp, "%s: the pivot search leaves the ship as it was" % pc[0])
		if int(pc[3]) > 0:
			ship["treeFreeTurn"] = 0
			check(not R.canStillAct(ship), "%s: without the free turn, one turn does not reach the shot: nothing left" % pc[0])
			ship["treeFreeTurn"] = pc[3]
		ship["turnsLeft"] = 0; ship["mp"] = 0; ship["postMp"] = 0; ship["treeFreeTurn"] = 0
		check(not R.canRotate(ship) and not R.canStillAct(ship), "%s: with no turn left the same ship has nothing left" % pc[0])
		R.B["terrain"] = had_terrain.duplicate()
	# 6c. the battle follows its current controller: a capture that hands play to the bot turns the person's handoff off
	b.bot = false
	check(api.human_handoff, "a person playing: the scene hands over a spent ship")
	b.bot = true
	check(not api.human_handoff, "the bot takes over mid-battle: the rules' own end applies")
	b.bot = false
	# 7. through the public fire(): a person's last shot never ends the ship under them while Shield surge is useful; once
	#    it is spent, the scene hands it over with its toast (Astra on PR 2470: battle_api _after_act)
	for useful_surge in [true, false]:
		for handoff in [false, true]:
			_setup("surge")
			ship["shMax"] = max(float(R.z0(ship.get("shMax"))), 40.0); ship["st"]["shieldOff"] = 0
			ship["shp"] = float(ship["shMax"]) - 10.0 if useful_surge else float(ship["shMax"])
			var wi := -1
			for i in ship["weapons"].size():
				var w: Dictionary = ship["weapons"][i]
				w["fired"] = true
				if wi < 0 and w["k"] not in ["flak", "torp"]: wi = i
			ship["weapons"][wi]["fired"] = false; ship["weapons"][wi]["cdLeft"] = 0
			var tgt: Dictionary = R.alive("enemy")[0]
			var can := false
			for dq in range(-8, 9):
				for dr in range(-8, 9):
					tgt["q"] = int(ship["q"]) + dq; tgt["r"] = int(ship["r"]) + dr
					if R.canFire(ship, ship["weapons"][wi], tgt): can = true; break
				if can: break
			tgt["hp"] = 100000; tgt["maxHp"] = 100000
			api.human_handoff = handoff
			var tag := "%s, %s" % ["surge useful" if useful_surge else "spent", "person" if handoff else "bot"]
			var shot: bool = can and api.fire(str(ship["id"]), wi, str(tgt["id"]))
			check(shot, "fire() %s: the last gun fires" % tag)
			var still: bool = is_same(R.B.get("activeUnit"), ship) and not R.jt(ship.get("activated"))
			if not handoff:
				check(not still, "fire() %s: the bot path still ends on the rules' own test (saved results unchanged)" % tag)
				continue
			check(still, "fire() %s: the rules leave a person's ship to the scene" % tag)
			api.version += 1
			b.V = api.view(); b._index_view()
			if useful_surge:
				check(not b._nothing_left(b.act_id), "fire() %s: Shield surge is still useful, so the ship stays open" % tag)
			else:
				check(b._nothing_left(b.act_id), "fire() %s: nothing left" % tag)
				b.ended_how = ""
				b.hud.toasts.clear()
				await b._auto_end(b.act_id)
				check(b.hud.toasts.size() == 1 and b.ended_how == "nothing_left", "fire() %s: the toast, then the ship ends (%s)" % [tag, b.ended_how])
			api.human_handoff = false
	# 8. Codex rounds 9 and 10: a turn is played for real only when the tree holds an after-move effect. treeAfterMove
	#    dispatches from AFTER_MOVE_FX and the turn search reads the same table, so a new effect is one row, seen by both.
	var src := FileAccess.get_file_as_string("res://rules/rules.gd")
	var at := src.find("func treeAfterMove(")
	var body := src.substr(at, src.find("\nfunc ", at + 10) - at)
	check(body.count("treeSkill(") == 1 and body.count("treeHas(") == 0 and body.contains("AFTER_MOVE_FX"), "treeAfterMove only dispatches from AFTER_MOVE_FX")
	# sol's First Light case: a facing effect registered as one row turns the played search on and the search follows it
	api.new_battle_scenario("t_firstlight")
	var fl = null
	for y in R.alive("player"):
		if not R.jt(y.get("isSq")): fl = y; break
	fl["turnsLeft"] = 1; fl["mp"] = 1; fl["postFire"] = false; fl["braced"] = false; fl["treeFreeTurn"] = 0
	var f0 := int(fl["facing"])
	var heads := func() -> Array:
		var hs := {}
		R._pivotStates(fl, func(x) -> bool:
			hs[int(x["facing"])] = true
			return false)
		var ks := hs.keys(); ks.sort(); return ks
	var plain: Array = heads.call()
	var want_plain := [f0, (f0 + 1) % 6, (f0 + 5) % 6]; want_plain.sort()
	check(plain == want_plain, "First Light: one legal turn reaches %s with no after-move effect (%s)" % [str(want_plain), str(plain)])
	R.B["tree"].append({"k": "firstLightTest", "n": 1})
	R.AFTER_MOVE_FX.append(["firstLightTest", func(u, _s) -> void: u["facing"] = (int(u["facing"]) + 1) % 6])
	check(R._turnsPlayTree(), "First Light: a registered facing effect turns the played search on")
	var lit: Array = heads.call()
	var want_lit := [f0, (f0 + 2) % 6]; want_lit.sort()
	check(lit == want_lit, "First Light: the search sees the effect's headings %s (%s)" % [str(want_lit), str(lit)])
	R.AFTER_MOVE_FX.pop_back()
	R.B["tree"].pop_back()
	for scen in ["t_hb_everyknife", "t_heg_widenet", "s1"]:
		api.new_battle_scenario(scen)
		check(not R._turnsPlayTree(), "%s: no after-move skill, so the field search runs" % scen)
		for x0 in R.alive("player") + R.alive("enemy"):
			if R.jt(x0.get("isSq")): continue
			var pick := func(into: Dictionary) -> Callable:
				return func(x) -> bool:
					var ri = R.ramInfo(x)
					var bear := []
					var foes = R.alive("enemy" if x["side"] == "player" else "player")
					for w in x["weapons"]:
						for t in foes:
							if R.canFire(x, w, t): bear.append(str(t["id"]))
					into[str([x["facing"], x.get("mp"), x.get("turnsLeft"), R.z0(x.get("treeFreeTurn")), R.jt(x.get("pivotUsed")), R.z0(x.get("postMp")), null if ri == null else str(ri.t["id"]), bear])] = true
					return false
			var fld := {}; var ply := {}
			R._pivotStates(x0, pick.call(fld))
			R._pivotStatesPlayed(x0, pick.call(ply))
			var fk := fld.keys(); fk.sort(); var pk := ply.keys(); pk.sort()
			check(fk == pk, "%s %s: the field search sees the same turns as the played one (%d vs %d)" % [scen, str(x0["id"]), fk.size(), pk.size()])
	b.queue_free()
	print("NOTHING_LEFT_2463 fails=%d" % fails)
	quit(1 if fails else 0)
