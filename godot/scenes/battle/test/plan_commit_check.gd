extends SceneTree
# Issue 1589 (Ryan, Nov 22 2026): plan the whole turn on the ghost, then commit, and it plays out as one event. Test battle
# s1 in the real battle scene (headless). Checks: a click on a blue hex plans (the ghost, with its outline) and the rules do
# not change; an enemy clicked while the move is planned is aimed from the ghost; a second enemy takes the guns still free;
# Backspace takes back one step at a time (the second pick, the first pick, then the move); Esc clears the plan; the commit
# sends the move and every planned volley as one batch (move first, then fire), and afterwards the ship stands on the
# planned hex. Prints PASS or FAIL lines; exit 0 when all pass.
# Run: godot --headless --path godot --script res://scenes/battle/test/plan_commit_check.gd
const BattleScene = preload("res://scenes/battle/battle.tscn")
var b
var fails := 0


func _init() -> void:
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	print(("PASS " if ok else "FAIL ") + what)
	if not ok:
		fails += 1


func _idle() -> bool:
	return b.api != null and not b.warming and not b.busy and not b.thinking and b.batches.is_empty() and b.api.phase == "player" \
		and not b._threat_busy


func _wait_idle(ms: int) -> void:
	var t0 := Time.get_ticks_msec()
	# A terrain threat refresh can start during the settling frames after selection.
	var idle_frames := 0
	while idle_frames < 10 and Time.get_ticks_msec() - t0 < ms:
		await process_frame
		idle_frames = idle_frames + 1 if _idle() else 0


func _rules() -> String:
	return JSON.stringify(b.api.view())


func _enemies() -> Array:
	var out: Array = []
	for u in b.V["units"]:
		if u["side"] == "enemy" and not u["dead"]:
			out.append(str(u["id"]))
	return out


func _click_unit(id: String) -> void:
	var u: Dictionary = b.VU[id]
	_click_hex(int(u["q"]), int(u["r"]))


func _click_hex(q: int, r: int) -> void:
	b.hover = Vector2i(q, r)
	b._on_click()


# Find a move that takes a selected gun off a target it can hit from the ship's real hex.
func _click_then_enter(ship: String) -> void:
	for tid in _enemies():
		for gun in b._firing_set(tid):
			for key in b.reach_map:
				var st: Dictionary = b._hover_state(key)
				if not b._unit_at(st.q, st.r).is_empty() or b.api.in_reach(ship, gun, tid, st):
					continue
				b._arm(gun)
				_click_hex(st.q, st.r)
				_click_unit(tid)
				_check(b.plan_k == key and b.target == "" and b.aims.is_empty(), "the refused shot keeps the ghost on its planned hex")
				_check(b._pinned_uid == tid and not b.hud.target_card.fire_rect.has_area() and b._click_verb(tid) == "Unpin",
					"an inspected enemy out of reach offers no Fire button")
				_click_unit(tid)
				_check(b._pinned_uid == "" and not b.hud.is_target_pinned() and b.batches.is_empty() and b.plan_k == key,
					"a second click on the un-aimed enemy unpins without committing even the move")
				b.hold = true
				b._on_key(KEY_ENTER)
				var events: Array = b.batches[0]["events"] if b.batches.size() == 1 else []
				_check(events.any(func(e): return e.t == "move" and e.unit == ship)
					and not events.any(func(e): return e.t == "fire"), "Enter commits the displayed move after the refused shot")
				b.hold = false
				await _wait_idle(30000)
				return
	_check(false, "fixture has a gun that loses its target on the planned hex")


func _last_enemy(distance := 2) -> String:
	b.start_default()
	await _wait_idle(30000)
	var rules = b.api.R
	var ship = rules.caps("player")[0]
	var foes: Array = rules.caps("enemy")
	var last = foes[0]
	for foe in foes.slice(1):
		foe["dead"] = true
	rules.B["terrain"].clear()
	var dir: Array = rules.DIRS[int(ship.facing)]
	last.q = ship.q + distance * dir[0]
	last.r = ship.r + distance * dir[1]
	last.hp = 1
	last.shp = 0
	rules.syncShields(last)
	b.V = b.api.view()
	b._index_view()
	b.select(ship.id, "roster")
	await _wait_idle(30000)
	return last.id


func _burn_hotkey() -> void:
	# Six hexes ahead of the destroyer, its torpedo can fire from here and its battery needs to move.
	var tid := await _last_enemy(6)
	_check(b._firing_set(tid) == [0], "the torpedo alone can fire from the destroyer's hex")
	_click_unit(tid)
	var single := "Fire " + str(b.VU[b.sel].weapons[0].name)
	_check(b.hud.ledger._action().label == single and b.hud.target_card.pinned_data.fire.verb == single
		and not b.hud.target_card.fire_rect.has_area(),
		"with one gun in reach, the Orders deck names the torpedo with no duplicate card Fire button")
	b._on_key(KEY_ESCAPE)
	b._on_key(KEY_2)
	_click_unit(tid)
	var planned: bool = b.atk != null and b.atk.weapons == [1] and b.target == tid and b.plan_steps.size() == 1
	_check(planned, "the battery plans one Burn and fire step")
	if not planned:
		return
	var attack: Dictionary = b.atk.duplicate(true)
	_check(not b.hud.target_card.fire_rect.has_area() and b._click_verb(tid) == "Fire"
		and b.hud.ledger._action().label == "Burn and fire" and b.hud.target_card.pinned_data.fire.verb == "Burn and fire",
		"Burn and fire uses the single Orders deck Fire action without a duplicate card Fire button")
	b._on_key(KEY_1)
	_check(b.atk == attack and b.target == tid and b.aims.is_empty() and b.plan_steps.size() == 1,
		"a weapon hotkey preserves the Burn and fire stop, target and shot")
	_check(b.armed == 0, "the pressed weapon stays armed during Burn and fire")
	b._on_key(KEY_BACKSPACE)
	_check(b.plan_steps.is_empty() and b.atk == null and b.target == "" and b.aims.is_empty() and b.armed == 1,
		"one Backspace undoes only the Burn and fire step")
	_check(b._pinned_uid == "" and not b.hud.target_card.fire_rect.has_area(),
		"undoing the aim unpins the card and leaves no Fire button")
	_click_unit(tid)
	b.hold = true
	_click_unit(tid)
	var events: Array = b.batches[0].events if b.batches.size() == 1 else []
	_check(events.any(func(e): return e.t == "move") and events.any(func(e): return e.t == "fire" and e.target == tid),
		"clicking the pinned Burn and fire target commits the move and shot once")
	b.hold = false
	await _wait_idle(30000)


func _called_volley() -> void:
	var tid := await _last_enemy()
	var foe: Dictionary = b.api.unit(tid)
	var shooter: Dictionary = b.api.unit(b.sel)
	foe["hp"] = foe["maxHp"]
	# Keep Engines intact for this routing check. The rules test covers the fallback after a break.
	foe["sec"]["eng"]["hp"] = foe["maxHp"]
	foe["sec"]["eng"]["max"] = foe["maxHp"]
	shooter["aim"] = 45
	b.V = b.api.view()
	b._index_view()
	_click_unit(tid)
	var before := _rules()
	var plain: int = b._target_info().hit
	var wi: int = b.aims[0].guns[0]
	var still := {"q": shooter.q, "r": shooter.r, "f": shooter.facing}
	var plain_gun: float = b._fire_preview(b.sel, wi, tid).hit
	_check(plain > 15 and b._aim_sec(tid) == "", "a planned volley starts on Any")
	var count: int = b.aims[0].guns.size()
	_check(count > 1 and b.hud.ledger._action().label == "Fire %d guns" % count
		and b.hud.target_card.pinned_data.fire.verb == "Fire %d guns" % count,
		"both actions count the guns aimed at the hull")
	b.hud.action.emit("called", "eng")
	_check(b._aim_sec(tid) == "eng" and b._target_info().hit == plain - 10 and _rules() == before,
		"Engines changes the preview without changing the battle")
	# Artoo on 36d02219: read the weapon list the player sees (the panel's own rows), not a helper the test feeds a section,
	# so this fails if the list path stops forwarding the called section again.
	var row := {}
	for r in b._panel_info().get("weapons", []):
		if int(r["i"]) == wi:
			row = r
	var hovered: Dictionary = b._fire_preview_at(b.sel, wi, tid, still)
	var called_hit := int(plain_gun - b.api.R.calledAim())
	_check(plain_gun > 15.0 and not row.is_empty() and int(row.get("hit", -1)) == called_hit
		and int(row.get("hit", -1)) == int(hovered.get("hit", -1.0)),
		"with Engines selected the weapon list and the hovered current hex show the same called-shot odds (%s, %s, want %d)"
		% [str(row.get("hit", "none")), str(hovered.get("hit", "none")), called_hit])
	b._on_key(KEY_BACKSPACE)
	_check(b._aim_sec(tid) == "" and b._target_info().hit == plain, "Backspace restores the plain volley")
	b.hud.action.emit("called", "eng")
	b.hold = true
	b._on_key(KEY_ENTER)
	var hits := []
	for batch in b.batches:
		for e in batch.events:
			if e.get("t") == "hit" and e.get("target") == tid and e.get("hull", 0) > 0:
				hits.append(e.get("section"))
	_check(not hits.is_empty() and hits.all(func(sec): return sec == "eng"), "Enter sends hull hits to Engines")
	b.hold = false
	await _wait_idle(30000)


func _winning_volley() -> void:
	var last := await _last_enemy()
	# Pin a hit so this tests the ledger through a won volley, not the miss roll.
	b.api.R.rng.rnd_seed(7)
	_click_unit(last)
	b.hold = true
	b._on_key(KEY_ENTER)
	var events: Array = b.batches[0].events if b.batches.size() == 1 else []
	_check(b.busy and b.api.phase == "over" and events.any(func(e): return e.t == "fire")
		and events.any(func(e): return e.t == "end" and e.result == "win"), "the final volley won and is waiting for playback")
	var ledger = b.hud.ledger
	ledger.layout()
	var hidden: bool = ledger.playing and not ledger.blockers.has(ledger.sheet_r)
	b.hold = false
	var started := Time.get_ticks_msec()
	while b.busy and Time.get_ticks_msec() - started < 30000:
		hidden = hidden and ledger.playing
		await process_frame
	_check(hidden and b.ended, "the ship sheet stays hidden and releases its click area through the winning volley")


func _run() -> void:
	b = BattleScene.instantiate()
	b.tips_off = true
	b.external = true
	root.add_child(b)
	b.args["scenario"] = "s1"
	b.args["seed"] = 1001
	b.start_default()
	await _wait_idle(120000)
	if not _idle():
		_check(false, "the battle reached the player's turn")
		quit(1)
		return
	# bring two enemies a few hexes ahead of the first ready ship and clear the terrain, so a short planned move puts both
	# under its guns (s1 opens with the fleets far apart). Rules fixture only; the scene reads it back from the view.
	var R = b.api.R
	var me = null
	for u in R.alive("player"):
		if not R.jt(u.get("isSq")) and not R.jt(u.get("activated")):
			me = u
			break
	R.B["terrain"].clear()
	var foes: Array = R.alive("enemy")
	var f := int(me["facing"])
	var d0: Array = R.DIRS[f]
	var d1: Array = R.DIRS[(f + 1) % 6]
	var spots := [Vector2i(int(me["q"]) + d0[0] * 4, int(me["r"]) + d0[1] * 4),
		Vector2i(int(me["q"]) + d0[0] * 4 + d1[0] * 2, int(me["r"]) + d0[1] * 4 + d1[1] * 2)]
	spots.append(Vector2i(int(me["q"]) + d0[0] * 9, int(me["r"]) + d0[1] * 9))   # a third, out of reach (Burn and fire)
	for i in mini(3, foes.size()):
		if b.api.R.onBoard(spots[i].x, spots[i].y):
			foes[i]["q"] = spots[i].x
			foes[i]["r"] = spots[i].y
	b.V = b.api.view()
	b._index_view()
	# the ship and planned hex where the most enemies come under the guns, so two picks can be made
	var ship := ""
	var best = null
	var best_n := 0
	for u in b.V["units"]:
		if u["side"] != "player" or u["dead"] or u["activated"] or u["squadron"]:
			continue
		b.select(str(u["id"]), "roster")
		await _wait_idle(5000)
		for k in b.reach_map:
			var st = b.reach_map[k]
			if int(st.q) == int(u["q"]) and int(st.r) == int(u["r"]):
				continue
			if b._unit_at(int(st.q), int(st.r)).size() > 0:
				continue
			b.plan = st
			var n := 0
			var used := {}
			for e in _enemies():
				var g: Array = b._firing_set(e)
				var fresh := false
				for i in g:
					if not used.has(int(i)):
						fresh = true
				if fresh:
					n += 1
					for i in g:
						used[int(i)] = true
			b.plan = null
			if n > best_n:
				best_n = n
				best = st
				ship = str(u["id"])
		if best_n >= 2:
			break
	_check(best != null, "a planned hex with an enemy under the guns exists (%d enemies)" % best_n)
	if best == null:
		quit(1)
		return
	b.select(ship, "roster")
	# Let the selected ship's deferred threat refresh start before waiting for Q/E to be available.
	for k in 10:
		await process_frame
	var ready_at := Time.get_ticks_msec() + 30000
	while not _idle() and Time.get_ticks_msec() < ready_at:
		await process_frame
	if not _idle():
		_check(false, "the selected ship is ready to plan a turn")
		quit(1)
		return
	# a turn in place is planned too, a skill's free turn included (Codex on PR 1643): E turns the ghost and nothing reaches
	# the rules; Backspace takes it back; a click on the ghost on the ship's own hex commits it through the rules' rotate,
	# which spends the free turn and no movement and leaves the move counter alone
	var ru = b.api.unit(ship)
	var mp0 = ru["mp"]
	var f0 := int(ru["facing"])
	ru["treeFreeTurn"] = 1
	var moves0 := int(b.api.R.B.get("usage", {}).get("moves", 0))
	var r0 := _rules()
	b.hover = Vector2i(99999, 99999)
	b._rotate(1)
	ru = b.api.unit(ship)
	_check(b.plan != null and b.plan.has("rot") and int(b.plan.f) == posmod(f0 + 1, 6) and _rules() == r0 and int(ru["facing"]) == f0
		and float(b._z0(ru.get("treeFreeTurn"))) == 1.0, "E turns the ghost in place; the rules and the free turn are untouched")
	b._on_key(KEY_BACKSPACE)
	_check(b.plan == null and _rules() == r0, "Backspace takes the planned turn back")
	b._rotate(1)
	_click_hex(int(ru["q"]), int(ru["r"]))
	await _wait_idle(30000)
	ru = b.api.unit(ship)
	_check(b.plan == null and int(ru["facing"]) == posmod(f0 + 1, 6) and ru["mp"] == mp0 and float(b._z0(ru.get("treeFreeTurn"))) == 0.0
		and int(b.api.R.B.get("usage", {}).get("moves", 0)) == moves0,
		"a click on the turned ghost commits it: the rules' rotate spends the free turn, no movement, and no move is counted")
	var tw := Time.get_ticks_msec()
	while not _idle() and Time.get_ticks_msec() - tw < 30000:   # the threat map restarts after the turn; undo waits for it
		await process_frame
	b._on_key(KEY_BACKSPACE)
	await _wait_idle(30000)
	ru = b.api.unit(ship)
	_check(int(ru["facing"]) == f0, "with no plan open, Backspace takes the played turn back (R376)")
	ru["treeFreeTurn"] = 0
	# A two-step turn through a heading with nothing left to do is refused before commit, even when both turns are free.
	var keep := {"mp": ru["mp"], "turnsLeft": ru["turnsLeft"], "pivotUsed": ru.get("pivotUsed"), "fac": ru["fac"]}
	var fired_keep: Array = []
	var cd_keep: Array = []
	for w in ru["weapons"]:
		fired_keep.append(w.get("fired"))
		cd_keep.append(w.get("cdLeft"))
		w["fired"] = true
		if w["k"] == "torp":
			w["cdLeft"] = 2
	ru["mp"] = 0
	ru["turnsLeft"] = 2
	ru["treeFreeTurn"] = 1
	ru["fac"] = "chorus"   # the Chorus' free pivot makes the second step legal on its own, as in Codex's fixture
	ru["pivotUsed"] = false
	# Marking the torpedo fired makes Reload useful. First check that a live ability keeps the plan open, then put it
	# on cooldown so the fixture really has nothing left to do under the human handoff rule.
	var ab_cd = ru["abCd"]
	_check(R.abilityUseful(ru) and b._turns_ok(2), "ready Reload keeps a two-step free turn plan open with no movement or gun")
	ru["abCd"] = 1
	_check(not R.canStillAct(ru), "dead-heading fixture has no useful action at any reachable heading")
	var one: bool = b._turns_ok(1)
	var two: bool = b._turns_ok(2)
	_check(one and not two, "a free first turn is allowed, a second step through a dead middle heading is refused (%s, %s)" % [one, two])
	ru["abCd"] = ab_cd
	# issue 1651 (Artoo on PR 1876): Thorne's rider makes every turn in place free this round, so a two-step Q/E plan at one
	# movement point with no shot at the middle heading is allowed; the same plan without the rider is refused
	ru["treeFreeTurn"] = 0
	ru["fac"] = keep["fac"] if keep["fac"] != "chorus" else "sunward"
	ru["mp"] = 1
	ru["turnsLeft"] = 1
	var rf_keep = ru.get("riderFace")
	ru.erase("riderFace")
	var plain_two: bool = b._turns_ok(2)
	ru["riderFace"] = b.api.R.B["round"]
	var thorne_two: bool = b._turns_ok(2)
	var mp_after: int = int(ru["mp"])
	_check(not plain_two and thorne_two and mp_after == 1,
		"Thorne's rider: a two-step turn at one movement point is planned free, the same plan without the rider is refused (%s, %s)" % [plain_two, thorne_two])
	if rf_keep == null:
		ru.erase("riderFace")
	else:
		ru["riderFace"] = rf_keep
	for i in ru["weapons"].size():
		ru["weapons"][i]["fired"] = fired_keep[i]
		ru["weapons"][i]["cdLeft"] = cd_keep[i]
	ru["mp"] = keep["mp"]
	ru["turnsLeft"] = keep["turnsLeft"]
	ru["pivotUsed"] = keep["pivotUsed"]
	ru["fac"] = keep["fac"]
	ru["treeFreeTurn"] = 0
	b.select(ship, "roster")
	await _wait_idle(5000)
	var before := _rules()
	_click_hex(int(best.q), int(best.r))
	var bk: String = b.board.key(int(best.q), int(best.r))
	_check(b.plan != null and b.plan_k == bk, "one click on a blue hex plans the move")
	b._overlay()
	var g = b.ghost
	_check(g != null and is_instance_valid(g) and g.visible, "the ghost stands on the planned hex")
	var edged := false
	if g != null:
		for n in g.find_children("*", "MeshInstance3D", true, false):
			var m = (n as MeshInstance3D).material_override
			# issue 2464: the outline is the look pass's bright silhouette (render/plan_ghost.gd), not a grown shell
			if m is ShaderMaterial and m.next_pass is ShaderMaterial and float((m.next_pass as ShaderMaterial).get_shader_parameter("rim")) >= 0.5:
				edged = true
				break
	_check(edged, "the ghost has its bright outline (pick 3b)")
	# aim from the ghost
	var picks: Array = []
	for e in _enemies():
		if not b._firing_set(e).is_empty():
			_click_unit(e)
			picks.append(e)
			if picks.size() == 2:
				break
	_check(b.aims.size() == 2 and picks.size() == 2, "two enemies clicked become two picks from the ghost (%d)" % b.aims.size())
	if b.aims.size() == 2:
		var a0: Array = b.aims[0]["guns"]
		var a1: Array = b.aims[1]["guns"]
		var overlap := false
		for i in a1:
			if i in a0:
				overlap = true
		_check(not overlap, "the second pick takes only the guns still free")
		# Issue 4128: closing pinned target A with X records _plan_step(), so Backspace restores A without dropping B.
		b._on_action("close_target", picks[0])
		_check(b.aims.size() == 1 and not b._aimed(picks[0]) and b._aimed(picks[1]),
			"closing pinned target A with X drops only A and keeps B aimed")
		b._on_key(KEY_BACKSPACE)
		_check(b.aims.size() == 2 and b._aimed(picks[0]) and b._aimed(picks[1]),
			"Backspace after closing target A with X restores A without dropping B")
	_check(_rules() == before, "planning and aiming changed nothing in the rules")
	var c: Dictionary = b._card_info()
	var go := ""
	for x in c.get("buttons", []):
		if x.get("primary", false):
			go = str(x.get("text", ""))
	_check(go.begins_with("Move and fire"), "the card's button commits the move and the fire together (%s)" % go)
	# step back, one at a time
	var n0: int = b.aims.size()
	b._on_key(KEY_BACKSPACE)
	_check(b.aims.size() == n0 - 1 and b.plan != null, "Backspace takes the last pick back and keeps the move")
	while b.aims.size() > 0:
		b._on_key(KEY_BACKSPACE)
	b._on_key(KEY_BACKSPACE)
	_check(b.plan == null and b.aims.is_empty(), "Backspace then takes the planned move back")
	_check(_rules() == before, "stepping back changed nothing in the rules")
	# Issue 4128: first Esc cleanly clears the pinned card, armed target/aims, and whole plan together.
	_click_hex(int(best.q), int(best.r))
	_click_unit(picks[0])
	b._on_key(KEY_ESCAPE)
	_check(b._pinned_uid == "" and b.plan == null and b.target == "" and b.aims.is_empty() and b.plan_steps.is_empty(),
		"first Esc clears the pinned card, armed aims, and whole plan")
	# plan again and commit: one batch, the move then the fire
	# a Burn and fire replaced by a planned move (Codex on PR 1643): its target is no pick, so the next enemy click aims
	var far := ""
	for e in _enemies():
		if e not in picks and b._firing_set(e).is_empty() and b._attack_move(e) != null:
			far = e
			break
	_check(far != "", "an enemy out of reach that a Burn and fire can reach exists")
	if far != "":
		_click_unit(far)
		_check(b.atk != null and b.target == far, "a click on it plans a Burn and fire")
		# Q/E with the Burn and fire planned (pointer on the target, then off the board): nothing reaches the rules
		var fu: Dictionary = b.VU[far]
		b.api.unit(ship)["treeFreeTurn"] = 1
		var rf := _rules()
		b.hover = Vector2i(int(fu["q"]), int(fu["r"]))
		b._rotate(1)
		b.hover = Vector2i(99999, 99999)
		b._rotate(-1)
		_check(b.atk != null and b.batches.is_empty() and _rules() == rf and float(b._z0(b.api.unit(ship).get("treeFreeTurn"))) == 1.0,
			"Q/E with a Burn and fire planned change nothing in the rules and keep the free turn")
		b.api.unit(ship)["treeFreeTurn"] = 0
		_click_hex(int(best.q), int(best.r))
		_check(b.atk == null and b.target == "" and b.plan != null, "a click on a blue hex replaces it with the planned move")
		_click_unit(far)
		_check(b.batches.is_empty() and _rules() == before, "a click on the old Burn and fire target commits nothing")
		while b.atk != null:
			b._on_key(KEY_BACKSPACE)
		_click_unit(picks[0])
		_check(b.aims.size() >= 1 and b.batches.is_empty() and _rules() == before, "the next enemy click aims from the ghost; nothing is committed")
		# Issue 4128: one Esc clears both the pinned card and the open plan.
		b._on_key(KEY_ESCAPE)
	_click_hex(int(best.q), int(best.r))
	for e in picks:
		_click_unit(e)
	var want_picks: int = b.aims.size()
	b._refresh_ui()
	var card_plan = b.hud._last.get("set_card", [{}])[0]
	var keys_say := str((card_plan as Dictionary).get("keys", "")) if card_plan is Dictionary else ""
	_check("Enter" in keys_say and "Backspace" in keys_say and "Esc" in keys_say, "the open plan's card names its keys on screen (%s)" % keys_say)
	# Artoo on PR 1643: the keys must be drawn, whole and on the sheet, at the compact and the full width
	var L = b.hud.ledger
	var keep_size: Vector2 = L.size
	var keep_teach = L.card.get("teach", false)
	for sz in [Vector2(1280, 720), Vector2(1920, 1080)]:
		L.size = sz
		# Issue 3370 run 5: with Teaching tips on the key row is drawn whole under the action...
		L.card["teach"] = true
		L.layout()
		var shown := false
		for it in L.items:
			if str(it.get("role", "")) == "keys" and str(it["t"]) == keys_say and float(it["y"]) + float(it["h"]) <= sz.y:
				shown = true
		_check(shown, "at %dx%d the plan's keys are drawn whole under the action (Teaching tips on)" % [int(sz.x), int(sz.y)])
		# ...and with them off the same keys are keycaps on the plan's buttons, on the sheet.
		L.card["teach"] = false
		L.layout()
		var caps := {}
		for it in L.items:
			if str(it.get("role", "")) == "key" and float(it["y"]) + float(it["h"]) <= sz.y:
				caps[str(it["t"])] = true
		_check(caps.has("Enter") and caps.has("Bksp") and caps.has("Esc") and not L.items.any(func(it): return str(it.get("role", "")) == "keys"),
			"at %dx%d the plan's keys are keycaps on its buttons with Teaching tips off (%s)" % [int(sz.x), int(sz.y), str(caps.keys())])
	L.card["teach"] = keep_teach
	L.size = keep_size
	L.layout()
	b.hold = true
	_check(b._pinned_uid == picks[-1] and b._click_verb(picks[-1]) == "Fire" and b.hud.ledger._action().label == "Move and fire"
		and b.hud.target_card.pinned_data.fire.verb == "Move and fire",
		"the last pinned enemy offers to fire the whole split volley")
	_click_unit(picks[-1])
	_check(b.batches.size() == 1, "the second click on the pinned target makes one batch (%d)" % b.batches.size())
	var kinds: Array = []
	var hit_ids := {}
	if b.batches.size() >= 1:
		for ev in b.batches[0]["events"]:
			var t := str(ev.get("t", ""))
			if t == "fire" and str(ev.get("unit", "")) == ship:
				hit_ids[str(ev.get("target", ""))] = true
			if t in ["move", "fire"] and str(ev.get("unit", ev.get("by", ev.get("src", ship)))) == ship:
				if kinds.is_empty() or kinds[-1] != t:
					kinds.append(t)
	_check(kinds.size() >= 2 and kinds[0] == "move" and kinds[1] == "fire", "in that batch the move plays first, then the fire (%s)" % str(kinds))
	var all_fired := want_picks == picks.size()
	for e in picks:
		if not hit_ids.has(e):
			all_fired = false
	_check(picks.size() == 2 and all_fired, "every planned target is fired on in that batch (%s)" % str(hit_ids.keys()))
	_check(b.plan == null and b.aims.is_empty(), "the plan is cleared once it is sent")
	var card_now = b.hud._last.get("set_card", [{"open": true}])[0]
	_check(card_now is Dictionary and (card_now as Dictionary).is_empty(), "the card leaves as soon as the event starts (Ryan, Nov 22)")
	# issue 1708 (Ryan, Nov 22): the whole bottom ship sheet steps aside while the scene plays
	var Lp = b.hud.ledger
	Lp.layout()
	var ship_name: String = str(b._name(ship))
	var sheet_drawn := false
	for it in Lp.items:
		if str(it["t"]).to_upper() == ship_name.to_upper() and float(it["y"]) >= Lp.sheet_r.position.y:
			sheet_drawn = true
	_check(bool(Lp.playing) and not sheet_drawn, "the bottom ship sheet is hidden while the event plays (playing %s)" % str(Lp.playing))
	_check(not Lp.blockers.has(Lp.sheet_r), "the hidden sheet blocks no clicks or camera drags (Neon on PR 1709)")
	b.hold = false
	await _wait_idle(90000)
	var u1: Dictionary = b.VU.get(ship, {})
	Lp.layout()
	var back := false
	for it in Lp.items:
		if float(it["y"]) >= Lp.sheet_r.position.y and str(it["t"]).strip_edges() != "":
			back = true
	_check(not bool(Lp.playing) and back, "the bottom sheet pops back once the event has played")
	_check(not u1.is_empty() and int(u1["q"]) == int(best.q) and int(u1["r"]) == int(best.r), "the ship stands on the planned hex")
	_check(want_picks >= 1 and bool(u1.get("fired", false)), "the ship fired")
	var unknown: Dictionary = b.get_meta("unknown_events", {})
	_check(unknown.is_empty(), "no unknown event kind warning (%s)" % str(unknown.keys()))
	# Ryan (Nov 22): a ship on the arc's line looked outside the drawn cone. The rules count it (inArc, 60.5 degrees), so
	# each side of the drawn fan runs half a hex outside that line: the hexes on it sit wholly inside the drawing.
	var HW: float = b.board.HW
	var fan = b._fan_edge(-60.5, 60.5, 4.0 * HW + 0.5, Color.WHITE)
	var vs: PackedVector3Array = fan.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var fan_ok := vs.size() >= 12
	for side in 2:
		if not fan_ok:
			break
		var o := vs.size() - 12 + side * 6
		var p0 := Vector2((vs[o].x + vs[o + 5].x) * 0.5, (vs[o].z + vs[o + 5].z) * 0.5)
		var p1 := Vector2((vs[o + 1].x + vs[o + 2].x) * 0.5, (vs[o + 1].z + vs[o + 2].z) * 0.5)
		var ang := deg_to_rad(-60.0 if side == 0 else 60.0)
		for k in range(1, 5):
			var hc := Vector2(cos(ang), sin(ang)) * HW * k   # the centre of the k-th hex on the arc's line
			var dir := (p1 - p0).normalized()
			var dist := absf(dir.cross(hc - p0))
			if dist < HW * 0.5 - 0.05 or dist > HW * 0.6:
				fan_ok = false
				print("  fan side %d hex %d: %.2f from the line (want about %.2f)" % [side, k, dist, HW * 0.5])
	fan.free()
	_check(fan_ok, "the drawn cone's sides run along the far edge of the hexes on the arc's line, not through them")
	await _last_enemy()
	await _click_then_enter(b.sel)
	await _burn_hotkey()
	await _called_volley()
	await _winning_volley()
	print("plan commit check: ", "PASS" if fails == 0 else "FAIL (%d)" % fails)
	quit(0 if fails == 0 else 1)
