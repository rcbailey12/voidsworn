extends SceneTree
## R497 (Ryan, Nov 30 2026, issue 2501): top-tier ships take two hexes. One footprint rule for every ship: the stern hex is
## the pivot (u.q, u.r), the bow hex is one step ahead along the facing. This test drives the rules through battle_api and
## checks every place the brief names: footprint and picking, moving, turning (refused out loud), range and targeting from
## and at either hex, sight lines, ramming with the bow, deployment and the shared placement fix.
##   godot --headless --path godot --script res://rules/test/two_hex_2501_test.gd
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "return_value_discarded")

const API := preload("res://rules/battle_api.gd")
const Battle := preload("res://scenes/battle/battle.gd")
const SNAP := preload("res://rules/battle_snapshot.gd")
const FIXTURE := {"seed": 2501, "fac": "meridian", "enemies": ["h_boss", "h_picket"],
	"kind": "boss", "obj": "rout", "shape": "open", "map": "open", "dep": "line", "sector": 1}
const TOP := ["ascendant", "h_boss", "c_boss", "b_boss", "i_boss", "d_boss"]
var api := API.new()
var R
var failures := 0


func _init() -> void:
	var error := api.load_rules()
	if error != "":
		printerr(error)
		quit(2)
		return
	R = api.R
	_classes()
	_deploy_every_top()
	_footprint()
	_reach()
	_turn()
	_targeting()
	_danger_attackers()
	_breakthrough_footprint()
	_terrain_footprint()
	_terrain_threat_cache()
	_ram_and_contact()
	_grax_ram_damage()
	_settle()
	_sol_review()
	_sol_review_2()
	_nearest_foot_line()
	_footprint_tree_moves()
	_drill_limit()
	_interactive_deploy()
	_overburn_pivot_shot()
	_pivot_swap()
	_restore_footprint()
	_restore_malformed_round()
	print("two_hex_2501 failures: ", failures)
	quit(int(failures > 0))


func _check(ok: bool, message: String) -> void:
	print(("PASS " if ok else "FAIL ") + message)
	if not ok: failures += 1


func _nearest_foot_line() -> void:
	var a := {"q": 5, "r": 8, "facing": 0, "cls": "Dreadnought"}
	var b := {"q": 10, "r": 8, "facing": 3, "cls": "Dreadnought"}
	var expected := ["6,8", "7,8", "8,8", "9,8"]
	var line := func(x, y): return R.hexLine(x, y).map(func(h): return R.hkey(h.q, h.r))
	_check(line.call(a, b) == expected, "2565: the line joins the nearest bow hexes without skipping a cell (%s)" % [line.call(a, b)])
	expected.reverse()
	_check(line.call(b, a) == expected, "2565: the nearest bow line also works in reverse (%s)" % [line.call(b, a)])


func _footprint_tree_moves() -> void:
	_start(["harrow", "ascendant"], {"admiral": "maren", "lineage": {"id": "maren", "picks": ["maren:C:0:1"]}})
	_clear_board()
	var ships: Array = R.caps("player")
	var flag: Dictionary = ships[0]
	var big: Dictionary = ships[1]
	flag.merge({"q": 16, "r": 8}, true)
	big.merge({"q": 12, "r": 8, "facing": 0, "mp": 1, "turnsLeft": 0}, true)
	var step := {"q": 12, "r": 9, "f": 0}
	_check(R.treeSkill("standardForward") != null, "2565: fixture has Standard Forward")
	_check(R.treePathTowardFlag(big, {"path": [step]}), "2565: the Standard Forward test follows the moving bow, not its stern")
	_check(R.computeReach(big, true).states.any(func(st): return st.q == step.q and st.r == step.r and st.f == step.f),
		"2565: Standard Forward grants the extra movement for the slip")
	_start(["ascendant"], {"admiral": "razormaw", "lineage": {"id": "razormaw", "picks": ["razormaw:A:1:0"]}})
	_clear_board()
	big = R.caps("player")[0]
	var prey := _boss()
	big.merge({"q": 12, "r": 8, "facing": 0, "mp": 0, "turnsLeft": 0}, true)
	prey.merge({"q": 16, "r": 8, "facing": 3}, true)
	R.B["treeRazorPrey"] = {"id": prey["id"], "r": R.B["round"]}
	_check(R.treeMoveBonus(big) > 0 and R.computeReach(big, true).states.any(func(st): return st.q == 13 and st.r == 8 and st.f == 0),
		"2565: Razor Prey grants the advance whose bow gets closer")


func _drill_limit() -> void:
	for hull in ["ascendant", "harrow"]:
		_start([hull], {"admiral": "maren", "lineage": {"id": "maren", "picks": ["maren:B:0:1"]}, "enemies": ["h_boss"]})
		_clear_board()
		var ship: Dictionary = R.caps("player")[0]
		var foe := _boss()
		ship.merge({"q": 10, "r": 8, "facing": 0}, true)
		foe.merge({"q": 6, "r": 8, "facing": 0}, true)
		var start := {"q": ship.q, "r": ship.r}
		_check(R.treeHas("drillRevision"), "2694: fixture has Drill Revision One")
		R.treeAfterMove(foe)
		var moved: float = R.hdist(start, {"q": ship.q, "r": ship.r})
		_check(moved == 2 and ship.facing == 0, "2694: Drill moves %s exactly two pivot hexes without turning (moved %.0f)" % [hull, moved])


func _interactive_deploy() -> void:
	api.interactive_deployment = true
	_start(["ascendant"], {"lineage": {"id": "vex", "picks": ["vex:B:0:0"]}})
	api.interactive_deployment = false
	_clear_board()
	var big: Dictionary = R.caps("player")[0]
	var id := str(big["id"])
	big.merge({"q": 5, "r": 8, "facing": 0}, true)
	R.B["skillDeployZone"] = [{"q": 7, "r": 8}, {"q": 7, "r": 9}]
	R.B["terrain"]["8,8"] = "rock"
	_check(api.pick_skill_target(id), "2565: the real redeploy skill picks the two-hex ship")
	var choices: Array = api.view()["skill_target"].get("hexes", [])
	var lit: Array = choices.filter(func(h): return h.open).map(func(h): return R.hkey(h.q, h.r))
	_check(lit == ["7,9"], "2565: only a pivot with a clear bow is lit (%s)" % [lit])
	_check(not api.pick_skill_hex(7, 8) and api.phase == "deployment", "2565: a click on the blocked placement is rejected")
	_check(api.pick_skill_hex(7, 9) and big["q"] == 7 and big["r"] == 9 and R.footFits(big, 7, 9, 0),
		"2565: an open placement keeps the chosen pivot and orientation")


func _overburn_pivot_shot() -> void:
	_start(["harrow"], {"enemies": ["h_picket"]})
	_clear_board()
	var u: Dictionary = R.caps("player")[0]
	var t: Dictionary = R.caps("enemy")[0]
	u.merge({"q": 12, "r": 8, "facing": 0, "ab": "overburn", "abCd": 0, "mp": 0, "turnsLeft": 1, "postFire": false}, true)
	t.merge({"q": 11, "r": 9}, true)
	for h in R.boardHexes():
		var k: String = R.hkey(h.q, h.r)
		if k not in ["12,8", "11,9"]: R.B["terrain"][k] = "rock"
	var gun: Dictionary = u["weapons"][0]
	gun.merge({"arc": "F", "fired": false, "off": 0, "cdLeft": 0}, true)
	_check(not R.canFire(u, gun, t) and not R.canRotate(u) and R.abilityUseful(u),
		"2565: Overburn is useful in a rock box when it pays for a pivot to fire")
	R.useAbility(u)
	R.rotateUnit(u, 1)
	_check(R.canFire(u, gun, t) and R.ramInfo(u) == null and R.computeReach(u, true).states.all(func(st): return st.q == u.q and st.r == u.r),
		"2565: the real burn and turn open the shot but no ram or destination")


func _pivot_swap() -> void:
	api.new_battle_scenario("t_heg_rotation")
	_clear_board()
	var ships: Array = R.caps("player")
	var u: Dictionary = ships[0]
	var ally: Dictionary = ships[1]
	var id := str(u["id"])
	var rotation = R.treeSkill("rotation")
	_check(rotation != null and api.command(), "2565: fixture opens the real Standard Rotation Command")
	if rotation == null: return
	R.B["tree"] = [rotation]
	u.merge({"q": 12, "r": 8, "postFire": true, "postMp": 0, "mp": 0, "treeFreeTurn": 1, "turnsLeft": 0,
		"braced": false, "ab": null}, true)
	ally.merge({"q": 13, "r": 8, "activated": false}, true)
	for w in u["weapons"]: w["fired"] = true
	for t in R.caps("enemy"): t.merge({"q": 19, "r": 8}, true)
	R.caps("enemy").back()["q"] = 7   # Moving to 12 brings the Vector's two range-five turrets into reach.
	api.human_handoff = true
	R.B["activeUnit"] = u
	_check(R.canStillAct(u), "2565: a free turn that swaps positions is itself a useful move")
	_check(api.rotate(id, 1) and u.q == 13 and ally.q == 12, "2565: the real turn plays the swap with no movement budget")


func _start(fleet: Array, extra: Dictionary = {}) -> void:
	var sc := FIXTURE.duplicate()
	sc.merge({"fac_player": "sunward", "admiral": "vex", "fleet": fleet})
	sc.merge(extra, true)
	api.new_battle_scenario(sc)


func _clear_board() -> void:   # an empty open field with only these units on it
	R.B["terrain"] = {}
	R._ob.clear()


func _boss() -> Dictionary:
	for u in R.caps("enemy"):
		if R.hx2(u): return u
	return {}


func _classes() -> void:
	var tops := []
	for id in R.HULLS:
		if R.TWO_HEX_CLS.has(R.HULLS[id].get("cls")): tops.append(id)
	tops.sort()
	var want := TOP.duplicate(); want.sort()
	_check(tops == want, "two-hex hulls are exactly the top tier: %s" % [tops])
	_check(not R.hx2({"cls": "Battleship", "q": 0, "r": 0, "facing": 0}) and not R.hx2({"q": 0, "r": 0}), "a battleship and a plain hex stay one hex")


func _deploy_every_top() -> void:
	# every top-tier hull, on either side, deploys with both hexes on open board and no ship on its bow
	var bad := []
	for id in TOP:
		for side in ["player", "enemy"]:
			var extra := {"enemies": [id, "h_picket", "h_picket"]} if side == "enemy" else {"enemies": ["h_picket", "h_picket"]}
			_start([id, "harrow", "harrow"] if side == "player" else ["harrow", "harrow"], extra)
			for u in R.caps(side):
				if R.hx2(u) and not R.footFits(u, u["q"], u["r"], u["facing"]): bad.append("%s/%s" % [id, side])
	_check(bad.is_empty(), "every top-tier hull deploys on two open hexes, both sides %s" % [bad])


func _footprint() -> void:
	_start(["harrow"])
	_clear_board()
	var b := _boss()
	b["q"] = 10; b["r"] = 8; b["facing"] = 3
	var bow = R.bowOf(b)
	_check(int(bow.q) == 9 and int(bow.r) == 8, "facing 3 puts the bow one hex west of the stern")
	_check(R.unitAt(9, 8) == b and R.unitAt(10, 8) == b, "either hex picks the ship")
	var occ = R.occMap()
	_check(occ.get("9,8") == b and occ.get("10,8") == b, "both hexes are occupied")
	var v: Dictionary = api.view()["units"].filter(func(x): return x["id"] == b["id"])[0]
	_check(v["two_hex"] and v["foot"].size() == 2, "the view lists both hexes for the screen")
	var p = R.caps("player")[0]
	p["q"] = 7; p["r"] = 8
	_check(R.hdist(p, b) == 2.0 and R.hdist(b, p) == 2.0, "distance is to the nearest hex (bow at 9,8 is 2 from 7,8)")


func _reach() -> void:
	_start(["harrow"])
	_clear_board()
	var b := _boss()
	b["q"] = 12; b["r"] = 8; b["facing"] = 3; b["mp"] = 3; b["turnsLeft"] = 2; b["postFire"] = false
	var p = R.caps("player")[0]
	p["q"] = 10; p["r"] = 9   # sits beside the hex the bow would swing into
	for x in R.caps("enemy"):
		if not is_same(x, b): x["q"] = 2; x["r"] = 2
	var states: Array = R.computeReach(b, true).states
	var bad := 0
	for st in states:
		if not R.footFits(b, st.q, st.r, st.f): bad += 1
	_check(states.size() > 1 and bad == 0, "every reachable end state fits both hexes (%d states)" % states.size())
	# a straight run west: the bow leads, so the pivot can go no closer than one hex short of a blocker
	p["q"] = 8; p["r"] = 8
	var ends := {}
	for st in R.computeReach(b, true).states: ends[R.hkey(st.q, st.r) + "," + str(int(st.f))] = 1
	_check(not ends.has("9,8,3") and ends.has("10,8,3"), "the bow stops short of a ship in its path")


func _turn() -> void:
	_start(["harrow"])
	_clear_board()
	var b := _boss()
	b["q"] = 12; b["r"] = 8; b["facing"] = 3; b["mp"] = 3; b["turnsLeft"] = 2; b["postFire"] = false; b["braced"] = false
	var p = R.caps("player")[0]
	for x in R.caps("enemy"):
		if not is_same(x, b): x["q"] = 2; x["r"] = 2
	# facing 3 -> 2 swings the bow into DIRS[2] = (-1, 1) from 12,8: hex 11,9
	p["q"] = 11; p["r"] = 9
	_check(not R.turnRoom(b, -1), "no room when a ship sits where the bow would swing")
	_check(R.turnRoom(b, 1), "room the other way")
	R.events.clear()
	R.rotateUnit(b, -1)
	var told = R.events.any(func(e): return e.get("t") == "turn_blocked") and R.events.any(func(e): return e.get("t") == "float" and e.get("text") == "No room to turn")
	_check(int(b["facing"]) == 3 and b["mp"] == 3 and told, "a refused turn spends nothing and says so")
	R.rotateUnit(b, 1)
	_check(int(b["facing"]) == 4 and int(R.bowOf(b).q) == 12 and int(R.bowOf(b).r) == 7, "a turn swings the bow around the stern")
	var one = R.caps("player")[0]
	_check(R.turnRoom(one, 1) and R.turnRoom(one, -1), "a one-hex ship always has room to turn")
	# Artoo on PR 2508: the auto end's run of turns (_pivotStates, PR 2470) checks the bow at every step. Back at facing 3
	# with two turns: the swing to 2 is blocked by the ship at 11,9, so neither 2 nor 1 (through 2) is a legal facing.
	b["facing"] = 3; b["mp"] = 3; b["turnsLeft"] = 2; b["pivotUsed"] = false; b.erase("treeFreeTurn")
	var fs: Array = []
	R._pivotStates(b, func(x) -> bool:
		if not fs.has(int(x["facing"])): fs.append(int(x["facing"]))
		return false)
	fs.sort()
	_check(fs == [3, 4, 5] and int(b["facing"]) == 3 and b["mp"] == 3, "a blocked middle swing makes the two-turn facings past it illegal %s" % [fs])


func _targeting() -> void:
	_start(["harrow"])
	_clear_board()
	var b := _boss()
	b["q"] = 12; b["r"] = 8; b["facing"] = 3
	var p = R.caps("player")[0]
	p["q"] = 6; p["r"] = 8; p["facing"] = 0
	for x in R.caps("enemy"):
		if not is_same(x, b): x["q"] = 2; x["r"] = 2
	var w = null
	for x in p["weapons"]:
		if x["arc"] == "F" or x["arc"] == "T": w = x; break
	_check(w != null, "the harrow has a forward or turret gun")
	if w == null: return
	w["r"] = 5
	_check(R.inReach(p, w, b), "a gun with range 5 reaches the bow at 11,8 from 6,8 (stern is 6 away)")
	# rocks that cut the line to the bow but not the line to the stern: either line is enough
	R.B["terrain"] = {"9,8": "rock", "10,8": "rock"}
	_check(not R.los({"q": 6, "r": 8}, {"q": 11, "r": 8}), "fixture: the rocks cut the straight line to the bow")
	R.B["terrain"] = {"9,8": "rock"}
	R.los({"q": 6, "r": 8}, {"q": 12, "r": 8})
	R.B["terrain"] = {"8,9": "rock"}
	_check(R.los(p, b), "a sight line to either hex is enough")
	_clear_board()
	# the shooter side: a two-hex shooter measures range from its nearest hex
	var target = p
	b["facing"] = 3; target["q"] = 6; target["r"] = 8
	var bw = null
	for x in b["weapons"]:
		if x["k"] != "flak" and (x["arc"] == "F" or x["arc"] == "T"): bw = x; break
	if bw != null:
		bw["r"] = 5
		_check(R.hdist(b, target) == 5.0 and R.inReach(b, bw, target), "a two-hex shooter fires from its bow hex")


func _danger_attackers() -> void:
	var b := Battle.new()
	b.api = api
	b.board = Battle.Board.new()
	b.add_child(b.board)
	# First split the fire across bow and stern. Then one gun covers both, with or without the stern-only gun.
	for layout in [
		{"second": Vector2i(12, 8), "stern_gun": true, "counts": Vector3i(1, 1, 2)},
		{"second": Vector2i(10, 9), "stern_gun": true, "counts": Vector3i(2, 1, 2)},
		{"second": Vector2i(10, 9), "stern_gun": false, "counts": Vector3i(1, 1, 1)},
	]:
		_start(["ascendant"], {"enemies": ["h_picket", "h_picket"], "kind": "battle"})
		_clear_board()
		var ship: Dictionary = R.caps("player")[0]
		ship.merge({"q": 10, "r": 8, "facing": 0}, true)
		var foes: Array = R.caps("enemy")
		foes[0].merge({"q": 9, "r": 8, "mp": 0, "turnsLeft": 0}, true)
		foes[1].merge({"q": layout.second.x, "r": layout.second.y, "mp": 0, "turnsLeft": 0}, true)
		for foe in foes:
			for w in foe.weapons: w["off"] = 99
			foe.weapons[0].merge({"off": 0, "cdLeft": 0, "arc": "T", "r": 1}, true)
		if not layout.stern_gun: foes[0].weapons[0]["off"] = 99
		b.V = api.view()
		b._index_view()
		b._threat_request()
		b._api_join()
		var view: Dictionary = b.VU[str(ship.id)]
		var n: int = b._danger_at(view)
		var counts: Vector3i = layout.counts
		_check(b._danger.get("10,8") == counts.x and b._danger.get("11,8") == counts.y,
			"2694: fixture shows %d stern and %d bow attackers" % [counts.x, counts.y])
		var preview: int = b._foot_danger(b._pose_foot(view, {"q": 11, "r": 8, "f": 3}))
		_check(n == counts.z and preview == counts.z,
			"2694: badge and move preview show %d distinct attackers (badge %d, preview %d)" % [counts.z, n, preview])
	b.free()


func _breakthrough_footprint() -> void:
	for row in [
		["bow only", "ascendant", 12, 0, true],
		["stern only", "ascendant", 13, 3, true],
		["both", "ascendant", 13, 0, true],
		["neither after turning away", "ascendant", 12, 3, false],
		["one hex outside", "harrow", 12, 0, false],
		["one hex inside", "harrow", 13, 0, true],
	]:
		_start([row[1]], {"obj": "break", "enemies": ["h_picket"]})
		_clear_board()
		R.B.obj["exitC"] = 17
		var u: Dictionary = R.caps("player")[0]
		var f: int = row[3]
		var d: Array = R.DIRS[f]
		u.merge({"q": row[2] - d[0], "r": 8 - d[1], "facing": f, "mp": 2}, true)
		R.caps("enemy")[0].merge({"q": 3, "r": 8}, true)
		var route = api.reach(str(u.id)).filter(func(s): return s.q == row[2] and s.r == 8 and s.f == f)
		_check(not route.is_empty(), "R525 exit fixture has a legal route: " + row[0])
		if route.is_empty(): continue
		api.take_events()
		api.human_handoff = true
		var moved := api.move(str(u.id), route[0])
		api.human_handoff = false
		var exits := api.take_events().filter(func(e): return e.get("t") == "fled" and e.get("why") == "exit" and e.get("unit") == u.id)
		_check(moved and R.jt(u.get("exited")) == row[4] and exits.size() == int(row[4]), "R525 Breakthrough: " + row[0])
	_start(["ascendant"], {"obj": "break", "enemies": ["h_picket"]})
	_clear_board()
	R.B.obj["exitC"] = 17
	var ship: Dictionary = R.caps("player")[0]
	ship.merge({"q": 12, "r": 8, "facing": 5, "mp": 2, "turnsLeft": 2}, true)
	R.caps("enemy")[0].merge({"q": 3, "r": 8}, true)
	_check(R.objZone(12, 8) == null and R.objZone(13, 7) == null, "R525 turn fixture starts outside the band")
	api.take_events()
	api.human_handoff = true
	var turned := api.rotate(str(ship.id), 1)
	api.human_handoff = false
	var exits := api.take_events().filter(func(e): return e.get("t") == "fled" and e.get("why") == "exit" and e.get("unit") == ship.id)
	_check(turned and ship.facing == 0 and R.jt(ship.get("exited")) and exits.size() == 1, "R525 Breakthrough: turn moves only the bow into the band")


func _terrain_footprint() -> void:
	# Terrain under stern/bow of shooter and target. The second cell is just an adjacent hex in the control rows.
	for row in [
		["bow only", "", "storm", "", "neb", 0, true, 15, true],
		["stern only", "storm", "", "debris", "", 0, true, 10, true],
		["both", "storm", "storm", "debris", "debris", 0, true, 10, true],
		["mixed", "", "", "debris", "neb", 0, true, 15, false],
		["mixed reversed", "", "", "neb", "debris", 0, true, 15, false],
		["neither", "", "", "", "", 0, true, 0, false],
		["rotated bow", "", "storm", "", "debris", 4, true, 10, true],
		["one hex, adjacent terrain", "", "storm", "", "neb", 0, false, 0, false],
		["one hex in terrain", "storm", "storm", "debris", "neb", 0, false, 10, true],
	]:
		var two: bool = row[6]
		_start(["ascendant" if two else "harrow"], {"enemies": ["h_boss" if two else "h_picket"]})
		_clear_board()
		var u: Dictionary = R.caps("player")[0]
		var t: Dictionary = R.caps("enemy")[0]
		var f: int = row[5]
		u.merge({"q": 6, "r": 8, "facing": f, "aim": 0}, true)
		t.merge({"q": 11, "r": 8, "facing": f, "hexMoved": 1}, true)
		var w: Dictionary = u.weapons[0]
		w.merge({"k": "battery", "arc": "T", "acc": 75, "r": 8, "opt": 8, "shots": 1}, true)
		var clear: float = api.preview_fire(str(u.id), 0, str(t.id)).hit
		var expected: float = clear - row[7] - (10 if row[8] else 0)
		for i in 2:
			var unit: Dictionary = u if i == 0 else t
			var cells: Array = R.footAt(unit.q, unit.r, f)
			for j in 2:
				var kind: String = row[1 + 2 * i + j]
				if not kind.is_empty(): R.B.terrain[R.hkey(cells[j].q, cells[j].r)] = kind
		u["facing"] = (f + 3) % 6
		var pose := {"q": u.q, "r": u.r, "f": f}
		var proposed := api.preview_fire_at(str(u.id), 0, str(t.id), pose)
		u["facing"] = f
		var actual := api.preview_fire(str(u.id), 0, str(t.id))
		_check(actual.can and proposed.bears and actual.hit == expected and proposed.hit == expected,
			"R525 aim %s: live %.0f, proposed %.0f, expected %.0f" % [row[0], actual.hit, proposed.hit, expected])
		# Select a roll near the threshold that distinguishes the expected chance from a missed penalty.
		var threshold: float = expected + (2 if expected < clear else -4)
		var seed: int = R.rng.rng_s
		var found := false
		for attempt in 1024:
			seed = R.rng.rng_s
			var roll: float = R.rnd() * 100
			if roll >= threshold and roll < threshold + 1:
				found = true
				break
		_check(found, "R525 fixture finds the threshold roll: " + row[0])
		if not found: continue
		R.rng.rng_s = seed
		api.take_events()
		api.human_handoff = true
		api.fire(str(u.id), 0, str(t.id))
		api.human_handoff = false
		var shots := api.take_events().filter(func(e): return e.get("t") == "fire" and e.get("unit") == u.id)
		_check(shots.size() == 1 and shots[0].shots == [expected == clear], "R525 actual fire: " + row[0])
		var shield: float = u.shp
		var cost: float = minf(10, shield) * 0.2 if row[8] else 0.0
		var candidate: Dictionary = R.stateView(u, pose)
		var guns = R._ai_threat_guns([], candidate)
		var mr: Dictionary = R.moveRules(u)
		R.eval_begin()
		var cache := {}
		var vet: float = R.evalThreatVet(candidate, guns, cache, mr, false, false)
		var cached: float = R.evalThreatVet(candidate, guns, cache, mr, false, false)
		R.eval_end()
		_check(shield >= 10 and R.evalThreat(candidate, []) == cost and vet == cost and cached == cost, "R525 AI storm cost: " + row[0])
		R.startSideTurn("player")
		var ticks := api.take_events().filter(func(e): return e.get("t") == "tick" and e.get("kind") == "storm" and e.get("unit") == u.id)
		_check(u.shp == shield - (10 if row[8] else 0) and ticks.size() == int(row[8]), "R525 storm tick: " + row[0])


func _terrain_threat_cache() -> void:
	_start(["harrow"], {"enemies": ["h_boss"]})
	_clear_board()
	var shooter: Dictionary = R.caps("player")[0]
	var target: Dictionary = _boss()
	shooter.merge({"q": 6, "r": 8, "facing": 0, "aim": 0}, true)
	target.merge({"q": 12, "r": 8, "facing": 0, "hexMoved": 1, "shp": 0, "sh": [0, 0, 0, 0]}, true)
	var w: Dictionary = shooter.weapons[0]
	shooter["weapons"] = [w]
	w.merge({"k": "battery", "arc": "T", "acc": 75, "r": 8, "opt": 8, "shots": 1}, true)
	# Clear and covered poses have the same range, movement and facing but differ at the bow.
	R.B.terrain = {"13,8": "neb"}
	var clear: Dictionary = R.stateView(target, {"q": 12, "r": 7, "f": 0})
	var covered: Dictionary = R.stateView(target, {"q": 12, "r": 8, "f": 0})
	var rotated: Dictionary = R.stateView(target, {"q": 12, "r": 8, "f": 4})
	var mr: Dictionary = R.moveRules(target)
	var expected := [R.evalThreat(clear, [shooter]), R.evalThreat(covered, [shooter]), R.evalThreat(rotated, [shooter])]
	_check(R.hdist(shooter, clear) == R.hdist(shooter, covered) and expected[0] > expected[1] and expected[2] > expected[1],
		"R525 bow cover lowers threat until the bow turns out of cover")
	R.eval_begin()
	var guns = R._ai_threat_guns([shooter], target)
	var cache := {}
	for poses in [[clear, covered, rotated], [clear, covered, rotated]]:
		for i in poses.size():
			_check(is_equal_approx(R.evalThreatVet(poses[i], guns, cache, mr, false, false), expected[i]),
				"R525 cached threat matches direct threat for pose %d" % i)
	R.eval_end()


func _ram_and_contact() -> void:
	_start(["harrow"])
	_clear_board()
	var b := _boss()
	b["q"] = 12; b["r"] = 8; b["facing"] = 3; b["mp"] = 4; b["postFire"] = false; b["braced"] = false; b["rammed"] = false
	b["st"]["engine"] = 0; b["speed"] = 4
	var p = R.caps("player")[0]
	p["q"] = 8; p["r"] = 8
	for x in R.caps("enemy"):
		if not is_same(x, b): x["q"] = 2; x["r"] = 2
	var info = R.ramInfo(b)
	_check(info != null and info.t == p and info.path.size() == 2 and int(info.path[-1].q) == 10, "the bow rams: pivot ends at 10,8 with the bow at 9,8 against the target")
	p["q"] = 10; p["r"] = 9
	_check(R.hdist(b, p) == 1.0, "a ship beside the bow is adjacent")


func _grax_ram_damage() -> void:
	api.new_battle_scenario("t_hb_mawopens")
	_clear_board()
	var u: Dictionary = R.caps("player")[0]
	var foes: Array = R.caps("enemy")
	var t: Dictionary = foes[0]
	foes[1].merge({"q": 4, "r": 4}, true)
	var surge: bool = api.command() and R.cmdActive("player", "surge") and R.treeSkill("mawOpens") != null
	_check(surge, "2565: Grax has The Maw Opens and a real active Surge")
	if not surge: return
	# A size-one Hullbreaker on a two-step run has 72 base damage against an unarmoured, unshielded prow.
	u.merge({"q": 8, "r": 8, "facing": 0, "mp": 2, "speed": 2, "size": 1.0}, true)
	t.merge({"q": 11, "r": 8, "facing": 3, "hp": 1000, "maxHp": 1000, "armor": 0, "sh": [0, 0, 0, 0], "shp": 0}, true)
	var id := str(u["id"])
	var damage: Array = []
	for i in 2:
		# Re-arm the same run to isolate the first-ram flag while Surge stays active.
		u.merge({"q": 8, "mp": 2, "rammed": false}, true)
		var forecast = api.ui_info(id).get("ram")
		_check(R.jt(u.get("treeMawUsed")) == (i == 1), "2565: ram forecast does not spend The Maw Opens")
		api.take_events()
		api.human_handoff = true
		var ok := api.ram(id)
		api.human_handoff = false
		var rams := api.take_events().filter(func(e): return e.get("t") == "ram")
		_check(ok and rams.size() == 1, "2565: the real ram resolves during Surge")
		if not ok or rams.size() != 1: return
		damage.append(rams[0].dmg)
		_check(forecast is Dictionary and forecast.dmg == rams[0].dmg, "2565: Grax's ram forecast matches the collision")
	_check(damage[0] == 94 and damage[1] == 72, "R531: Grax's first ram deals 94 damage (+30%%), then 72 (%s)" % [damage])
	_check(R.B.get("treeStats", {}).get("grax:A:2:1") == 1, "2565: The Maw Opens still fires its cue once")


func _settle() -> void:
	_start(["harrow"])
	_clear_board()
	var b := _boss()
	var p = R.caps("player")[0]
	b["q"] = 12; b["r"] = 8; b["facing"] = 3
	p["q"] = 11; p["r"] = 8   # sits on the bow hex, as an older state could have it
	for x in R.caps("enemy"):
		if not is_same(x, b): x["q"] = 2; x["r"] = 2
	_check(not R.footFits(b, 12, 8, 3), "the old state does not fit")
	R.settleAllFeet()
	_check(R.footFits(b, b["q"], b["r"], b["facing"]) and int(b["facing"]) == 3, "the shared fix finds the nearest fit and keeps the facing")


func _restore_footprint() -> void:
	api.round_saves = true
	_start(["harrow"])
	var ordinary := api.take_round_snapshot()
	var resumed := API.new()
	_check(resumed.load_rules() == "", "2664: the restore API loads rules")
	_check(resumed.restore_round(ordinary["bytes"], ordinary["size"], ordinary["fp"]) == ""
		and resumed.phase == "player" and int(resumed.R.B.round) == int(ordinary.round)
		and resumed.take_round_snapshot().get("bytes") == ordinary.bytes, "2664: an ordinary round restores")

	var state: Dictionary = SNAP.unpack(ordinary["bytes"], ordinary["size"])["root"]
	state.B.round = 7
	state.B.terrain = {}
	state.run.credits = 2664
	state.rng = 2664
	var boss_id := ""
	var next_q := 10
	for u in state.B.units:
		u.r = 8
		u.facing = 3
		if R.hx2(u):
			u.q = 12
			boss_id = str(u.id)
		else:
			u.q = next_q
			next_q += 1
	_check(boss_id != "" and next_q == 12, "2664: the fixture has a two-hex ship and two one-hex blockers")

	var repairable := SNAP.pack(state)
	_check(resumed.restore_round(repairable["bytes"], repairable["size"], ordinary["fp"]) == "", "2664: a blocked ship still restores if it can move")
	var boss := {}
	for u in resumed.R.B.units:
		if str(u.id) == boss_id: boss = u
	_check(not boss.is_empty() and int(boss.facing) == 3 and resumed.R.footFits(boss, boss.q, boss.r, boss.facing),
		"2664: restore finds a legal footprint and keeps facing")

	# Leave only the three occupied stern hexes. The ship's bow overlaps a blocker and there is nowhere to settle it.
	state.cut = {}
	state.hexes = []
	for r in range(R.BH):
		for c in range(R.BW):
			var h: Dictionary = R.offToAx(c, r)
			if r == 8 and int(h.q) in [10, 11, 12]: state.hexes.append(h)
			else: state.cut[R.hkey(h.q, h.r)] = true
	var crowded := SNAP.pack(state)
	var live_battle: Dictionary = R.B
	var live_run: Dictionary = R.RUN
	var live_rng: int = R.rng.rng_s
	var live_events: Array = R.events.duplicate()
	var live_version := api.version
	var live_origin_open: bool = R.onBoard(0, 0)
	var why := api.restore_round(crowded["bytes"], crowded["size"], ordinary["fp"])
	_check(why.contains(boss_id) and why.contains("no legal position"), "2664: the crowded round is refused with the ship and reason")
	_check(is_same(R.B, live_battle) and is_same(R.RUN, live_run) and R.rng.rng_s == live_rng
		and R.events == live_events and R.onBoard(0, 0) == live_origin_open and api.phase == "player" and api.version == live_version
		and api.take_round_snapshot() == ordinary, "2664: refusal leaves the live battle, round save and events untouched")


func _restore_malformed_round() -> void:
	api.round_saves = true
	_start(["harrow"])
	var ordinary := api.take_round_snapshot()
	var cases := {
		"missing B.units": func(s): s.B.erase("units"),
		"missing cut": func(s): s.erase("cut"),
		"wrong cut type": func(s): s.cut = true,
		"missing B.terrain": func(s): s.B.erase("terrain"),
		"missing unit coordinate": func(s): s.B.units[0].erase("q"),
		"missing B.round": func(s): s.B.erase("round"),
		"short Classic turn state": func(s): s.c = [[], 0, 0],
	}
	for label in cases:
		var state: Dictionary = SNAP.unpack(ordinary.bytes, ordinary.size)["root"]
		cases[label].call(state)
		var malformed := SNAP.pack(state)
		_start(["harrow"])
		api.end_activation(R.caps("player")[0]["id"])
		var queue := api._queue.duplicate()
		_check(api.phase == "enemy" and not queue.is_empty(), "2664: live enemy queue before " + label)
		var version := api.version
		var board: Dictionary = R.B
		var run: Dictionary = R.RUN
		var why := api.restore_round(malformed.bytes, malformed.size, ordinary.fp)
		_check(why.contains("wrong shape"), "2664: refuses " + label + " as malformed")
		_check(api.phase == "enemy" and api.version == version and api._queue == queue and api.halted.is_empty()
			and is_same(R.B, board) and is_same(R.RUN, run), "2664: " + label + " leaves the live battle running")


# Codex sol review on PR 2508 (452ca4a4): one check per finding.
func _sol_review() -> void:
	# 1. a planned turn may not swing the bow through an enemy wing: reach agrees with a direct turn
	_start(["harrow"])
	_clear_board()
	var b := _boss()
	b["q"] = 12; b["r"] = 8; b["facing"] = 3; b["mp"] = 2; b["turnsLeft"] = 2; b["postFire"] = false; b["braced"] = false
	var p = R.caps("player")[0]
	for x in R.caps("enemy"):
		if not is_same(x, b): x["q"] = 2; x["r"] = 2
	p["q"] = 2; p["r"] = 12
	var free := _ends(b)
	p["q"] = 11; p["r"] = 9; p["isSq"] = true   # an enemy wing on the hex the bow passes turning 3 to 2 to 1
	var walled := _ends(b)
	_check(free.has("12,8,1") and not walled.has("12,8,1") and not R.turnRoom(b, -1),
		"a planned turn never swings the bow through an enemy wing, as a direct turn refuses")
	p["isSq"] = false
	# 2. the veteran threat score is the same with the scoring caches on and off when a two-hex ship turns in place
	p["q"] = 7; p["r"] = 8; p["facing"] = 0
	p["fx"] = p.get("fx", {}) if p.get("fx") is Dictionary else {}
	p["fx"]["chaser"] = true
	b["hexMoved"] = 0
	var mr = R.moveRules(b)
	p["q"] = 6; p["r"] = 8; p["facing"] = 1
	var sw := _threat_turn(b, p, mr, false, 1, 4)   # Swivel only: the damage key (a shooter whose damage reads the bearing)
	_check(absf(sw[0] - sw[1]) < 1e-6, "Swivel: turning in place scores the same threat cached and uncached (%.2f, %.2f)" % sw)
	p["fx"].erase("chaser")
	p["q"] = 7; p["r"] = 8; p["facing"] = 0
	var le := _threat_turn(b, p, mr, true, 3, 0)    # line evasion only: the aim key
	_check(absf(le[0] - le[1]) < 1e-6, "line evasion: turning in place scores the same threat cached and uncached (%.2f, %.2f)" % le)
	# 4. the AI's ram score starts at the bow, as the ram itself does: a target already at the bow has no run-up
	b["facing"] = 3; p["q"] = 10; p["r"] = 8
	_check(R.ramInfo(b) == null and R.ramSetup(b, b, 4) == 0.0, "no ram score with the target already against the bow")
	# 5. Rotation swaps a two-hex ship when both footprints fit, and refuses when they would overlap
	var s = {"q": 13, "r": 7, "facing": 0, "cls": "Battleship", "id": "swap_test", "side": "enemy"}
	R.B["units"].append(s)
	_check(R._swapFits(b, s) and int(b["q"]) == 12 and int(s["q"]) == 13, "Rotation: a swap that leaves both footprints clear is allowed")
	s["q"] = 13; s["r"] = 8
	_check(not R._swapFits(b, s), "Rotation: a swap that puts the small ship on the new bow is refused")
	R.B["units"].erase(s)
	# Artoo on 2c3a643e: a third two-hex ship whose bow is where the swapped bow would go refuses the swap, whatever the unit order
	s["q"] = 13; s["r"] = 7
	var third = {"q": 14, "r": 7, "facing": 4, "cls": "Super-dreadnought", "id": "bow_test", "side": "enemy"}
	var orders := []
	for order in [[s, third], [third, s]]:
		R.B["units"].append_array(order)
		b["facing"] = 5   # after the swap the pivot is 13,7 and the bow is 14,6
		third["q"] = 14; third["r"] = 7; third["facing"] = 4   # third's bow at 14,6
		orders.append(R._swapFits(b, s))
		R.B["units"].erase(s); R.B["units"].erase(third)
	R.B["units"].insert(0, third); R.B["units"].append(s)   # Artoo on d4306c15: the third ship listed before the swapping two-hex ship too
	orders.append(R._swapFits(b, s))
	R.B["units"].erase(s); R.B["units"].erase(third)
	_check(orders == [false, false, false], "Rotation: a swapped bow onto a third ship's bow is refused in every unit order %s" % [orders])
	b["facing"] = 3
	# 6. a two-hex carrier launches beside either hex: rocks round the stern, open water beside the bow
	p["q"] = 2; p["r"] = 12
	var t := {}
	for d in R.DIRS: t[R.hkey(12 + d[0], 8 + d[1])] = "rock"
	t.erase("11,8")
	R.B["terrain"] = t
	R._ob.clear()
	var hs: Array = R.launchHexes(b)
	_check(hs.any(func(h): return int(h.q) == 10 and int(h.r) == 8), "a boxed-in stern still launches from beside the bow (%d hexes)" % hs.size())
	_clear_board()
	# shot guidance: the outlined blockers follow combat's sight (either hex), so a clear bow line shows none
	p["q"] = 6; p["r"] = 8; b["facing"] = 4   # bow at 12,7; a rock at 11,8 cuts only the line to the stern
	R.B["terrain"] = {"11,8": "rock"}
	R._ob.clear()
	_check(not R._los_raw({"q": 6, "r": 8}, {"q": 12, "r": 8}) and R.los(p, b) and api.line_blockers(p, b).is_empty(),
		"shot guidance outlines no rock when the bow has a clear line")
	b["facing"] = 3
	_clear_board()
	# 3. a reserve two-hex ship stays queued when its entry hex has no room for the bow
	_start(["ascendant", "harrow"], {"lineage": {"id": "vex", "picks": ["vex:B:0:1"], "capstone": null}})   # Debts in Reserve
	var a = null
	for x in R.B["units"]:
		if x["side"] == "player" and R.hx2(x): a = x
	_clear_board()
	var h = R.edgeHex("player")
	var rocks := {}
	for c in R.boardHexes():
		if int(c.q) != int(h.q) or int(c.r) != int(h.r): rocks[R.hkey(c.q, c.r)] = "rock"
	a["treeOff"] = 1; a["treeReserve"] = 1
	R.B["treeReserve"] = [a["id"]]
	R.B["round"] = 2
	R.B["terrain"] = rocks
	R._ob.clear()
	R.treeRoundStart()
	var kept: bool = R.jt(a.get("treeOff")) and R.B["treeReserve"].has(a["id"])
	_clear_board()
	R.treeRoundStart()   # control: with the rocks gone it joins the line on two open hexes
	_check(kept and not R.jt(a.get("treeOff")) and R.footFits(a, a["q"], a["r"], a["facing"]),
		"a reserve with no room for both hexes stays in reserve, and joins once there is room")


# The veteran threat to a two-hex ship after it turns in place from f0 to f1, with the scoring caches warmed at f0,
# against the same score with no caches.
func _threat_turn(b, p, mr, line_evade: bool, f0: int, f1: int) -> Array:
	b["facing"] = f0
	R.eval_begin()
	var cells := {}
	var guns = R._ai_threat_guns([p], b)
	var v = R.dup(b)
	R.evalThreatVet(v, guns, cells, mr, false, line_evade)
	v["facing"] = f1
	var cached: float = R.evalThreatVet(v, guns, cells, mr, false, line_evade)
	R.eval_end()
	var uncached: float = R.evalThreatVet(v, R._ai_threat_guns([p], b), {}, mr, false, line_evade)
	return [cached, uncached]


# Sol review round 2 on PR 2508 (2769acbd).
func _sol_review_2() -> void:
	# a pivot inside a planned route needs the room a direct turn needs: never pivots with the stern over a rock
	_start(["harrow"])
	_clear_board()
	var b := _boss()
	b["q"] = 12; b["r"] = 8; b["facing"] = 3; b["mp"] = 5; b["turnsLeft"] = 2; b["postFire"] = false; b["braced"] = false
	for x in R.B["units"]:
		if not is_same(x, b): x["q"] = 2; x["r"] = 2
	R.B["terrain"] = {"13,8": "rock"}   # behind the stern: the stern can back over it, but may not pivot on it
	R._ob.clear()
	var reach: Dictionary = R.computeReach(b)
	var bad := 0
	var pivots := 0
	for st in reach.states:
		R.resolveReachRoute(reach, st)
		for step in st.get("path", []):
			if step.get("rot"):
				pivots += 1
				if not R.footFits(b, step.q, step.r, step.f): bad += 1
	_check(pivots > 0 and bad == 0, "every pivot in a planned route has the room a direct turn needs (%d pivots, %d without room)" % [pivots, bad])
	_clear_board()
	# a reserve entering on two hexes never shares another ship's bow, whatever the unit order
	_start(["ascendant", "harrow"], {"lineage": {"id": "vex", "picks": ["vex:B:0:1"], "capstone": null}})
	var a = null
	for x in R.B["units"]:
		if x["side"] == "player" and R.hx2(x): a = x
	var boss := _boss()
	_clear_board()
	a["treeOff"] = 1; a["treeReserve"] = 1
	R.B["treeReserve"] = [a["id"]]
	R.B["round"] = 2
	var h = R.edgeHex("player")
	var bow = R.footAt(h.q, h.r, a["facing"])[1]
	boss["facing"] = 0; boss["q"] = bow.q - 1; boss["r"] = bow.r   # the boss's bow sits where the reserve's bow would enter
	if boss["q"] == h.q and boss["r"] == h.r:
		boss["facing"] = 3; boss["q"] = bow.q + 1
	R.B["units"].erase(a); R.B["units"].insert(0, a)   # listed first, as in the review's repro
	R.treeRoundStart()
	var clash := false
	for x in R.footOf(a):
		for y in R.footOf(boss):
			if int(x.q) == int(y.q) and int(x.r) == int(y.r): clash = true
	_check(not R.jt(a.get("treeOff")) and not clash, "a reserve listed first never enters on another ship's bow")
	_clear_board()


func _ends(u) -> Dictionary:
	var out := {}
	for st in R.computeReach(u, true).states: out[R.hkey(st.q, st.r) + "," + str(int(st.f))] = 1
	return out
