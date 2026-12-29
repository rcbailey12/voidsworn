extends SceneTree
const Teaching = preload("res://ui/campaign/campaign_tips.gd")
const Battle = preload("res://scenes/battle/battle.gd")
const Campaign = preload("res://campaign/campaign.gd")
const API = preload("res://rules/battle_api.gd")
const CampaignUI = preload("res://ui/campaign/campaign_ui.gd")
var fails := 0

class FakeHUD extends CanvasLayer:
	var tipcard: PanelContainer
	var last := ""
	func show_tipcard(id: String, _title: String, _body: String) -> void:
		last = id
		tipcard = PanelContainer.new()
	func hide_tipcard() -> void:
		if tipcard != null: tipcard.free()
		tipcard = null

class FakeAPI extends RefCounted:
	var version := 1
	var phase := "player"
	var n := 1
	var target := false
	var close := false
	var command := false
	var arrived := false
	var event = null
	func teaching_info() -> Dictionary: return {"battle": n, "event": event, "arrived": arrived}
	func can_command() -> bool: return command
	func unit(id: String) -> Dictionary: return {"id": id, "weapons": [{}] if id == "p1" else []}
	func can_fire(_id: String, _wi: int, _target: String) -> bool: return target
	func ui_info(_id: String) -> Dictionary:
		return {"weapons": [{"targets": [{"can": target}]}], "ram": {} if close else null}

func check(ok: bool, label: String) -> void:
	if not ok: fails += 1; printerr("FAIL: " + label)
	else: print("PASS: " + label)

func _init() -> void:
	_run.call_deferred()

func _check_first_battle_gap() -> void:
	var c := Campaign.new()
	var api := API.new()
	var tables_ok := c.load_tables() == "" and api.load_rules() == ""
	check(tables_ok, "C16 campaign and rules tables load")
	if not tables_ok: return
	c.battle_mode = "external"
	c.battle_setup = func(run, cfg):
		api.new_battle(run, cfg)
		return api.R.B
	for seed in [7, 121, 47047]:
		c.RUN = null
		c.SAVED_RUN = null
		c.META = c.defaultMeta()
		c.rng.rnd_seed(seed)
		c.set_teaching_tips(true)
		c.newRun("vex", "sunward")
		c.ACT_enterNode(c.RUN.map.cols[0][0].id)
		var started: bool = c.B != null and api.halted == "" and c.B.cfg.get("teachingBattle") == 1
		check(started, "C16 seed %d starts the first teaching battle" % seed)
		if not started: continue
		var gap := INF
		for player in api.R.caps("player"):
			for enemy in api.R.caps("enemy"):
				gap = minf(gap, api.R.hdist(player, enemy))
		# close_line places capitals in columns mid-5..mid-3 vs mid+2..mid+4 with abs(r - midR) <= 5, so the closest-pair axial hex distance (hdist) reaches as low as 5 and stays near 7 (down from ~17).
		check(gap >= 5.0 and gap <= 9.0, "C16 seed %d starts the fleets about 7 hexes apart (got %s)" % [seed, gap])

func _run() -> void:
	# This test must never touch the player's profile.
	var data := ProjectSettings.globalize_path("user://").replace("\\", "/")
	var workspace := ProjectSettings.globalize_path("res://..").simplify_path().replace("\\", "/").trim_suffix("/")
	var safe := data.begins_with(workspace + "/.onboarding_checks/")
	var args := OS.get_cmdline_user_args()
	if args.size() == 1:
		# The Node runner makes <temp>/voidsworn-onboarding-<id>/profile for each run.
		var profile := args[0].replace("\\", "/").simplify_path().trim_suffix("/")
		var run_dir := profile.get_base_dir()
		var temp := OS.get_temp_dir().replace("\\", "/").simplify_path().trim_suffix("/")
		safe = run_dir.get_base_dir() == temp and run_dir.get_file().begins_with("voidsworn-onboarding-") \
			and profile.get_file() == "profile" and data.begins_with(profile + "/")
	if not safe:
		printerr("Refusing to test outside an isolated onboarding profile: " + data); quit(2); return
	_check_first_battle_gap()
	var opts_fixture := '{ "tips": { "start": true, "turns": true }, "speed": 0.45 }'
	var fixture := FileAccess.open(Teaching.OPTS, FileAccess.WRITE)
	fixture.store_string(opts_fixture)
	fixture.close()
	Teaching.save_opts({})
	check(FileAccess.get_file_as_string(Teaching.OPTS) == opts_fixture, "an unchanged options save leaves the original bytes alone")
	fixture = FileAccess.open(Teaching.OPTS, FileAccess.WRITE)
	fixture.store_string('{"tipsOff":true}')
	fixture.close()
	check(not Teaching.is_off() and Teaching.load_opts().get("speed") == 0.45, "options reads use the in-process snapshot")
	Teaching.save_opts({"speed": 0.45, "tipsOff": false, "extra": "preserved", "tips": {"threat": true}})
	Teaching.set_off(true)
	var o := Teaching.load_opts()
	check(o.speed == 0.45 and o.extra == "preserved" and o.tips.has("threat") and o.tips.has("start") and o.tips.has("turns"), "shared options preserve history, speed and unrelated fields")
	Teaching.set_off(false)
	var b = Battle.new()
	b.hud = FakeHUD.new()
	b.api = FakeAPI.new()
	b.user_speed = 0.45; Teaching.set_off(true); b._sync_teaching_switch()
	check(b.tips_off and b.user_speed == 0.45, "shared switch does not alter the battle speed")
	Teaching.set_off(false); b._sync_teaching_switch()
	b.args["no-tips"] = true; b._sync_teaching_switch()
	check(b.tips_off, "capture and test no-tips override still wins")
	b.args.erase("no-tips"); b._sync_teaching_switch()
	b.V = {"round": 1, "obj": {"type": "rout"}, "units": [
		{"id": "p1", "side": "player", "dead": false, "squadron": false, "activated": false, "active": false},
		{"id": "e1", "side": "enemy", "dead": false, "active": false}]}
	b.VU = {"p1": b.V.units[0], "e1": b.V.units[1]}
	b.sel = "p1"
	b.tips = {"start": true, "turns": true}
	b.api.target = true; b._tutorial()
	check(b.tip_pending == "" and b.hud.tipcard == null, "deployment targets cannot pre-empt the first hand-over card")
	b.api.target = false; b.api.version += 1
	b.tip_handed = true
	b.tip_slot = "1:player:p1"
	b._tutorial()
	check(b.hud.last == "select", "first hand-over shows Moving and facing")
	b._tip_dismiss("got_it")
	check(not b.tips.has("select"), "dismissal alone does not retire an action card")
	b.api.target = true; b.api.version += 1
	b._tutorial()
	check(b.hud.tipcard == null and b.tip_pending == "target", "same activation holds just one pending card")
	b.api.target = false
	b._tutorial()
	check(b.hud.tipcard == null and b.tip_pending == "", "queued firing lesson waits again if no red-ring target remains")
	b.api.target = true
	b.tip_slot = "1:player:p2"
	b._tutorial()
	check(b.hud.last == "target", "pending target card shows on next activation")
	b._tip_completed({"t": "move", "unit": "p1"})
	check(b.tips.has("select"), "completed movement retires select after dismissal")
	b._tip_completed({"t": "fire", "unit": "p1"})
	check(b.tips.has("target") and b.tip_shot, "resolved shot retires target and earns Taking turns")
	# Council item 18 (issue 1403): End ship, Tab and a ship ending itself before the card shows leave it to show
	for why in ["end_ship", "next_ship", "activation_complete"]: b._tip_retire_seen("fired", why)
	check(not b.tips.has("fired"), "C18 End ship before Taking turns has shown does not retire it")
	b._tip_dismiss("got_it")
	b.tip_slot = "1:player:p1"; b._tutorial()
	check(b.hud.tipcard == null, "returning to an earlier activation cannot show another card")
	b.tip_slot = "1:player:p3"; b._tutorial()
	check(b.hud.last == "fired", "Taking turns follows the resolved shot")
	b._tip_dismiss("got_it")
	check(not b.tips.has("fired"), "C18 dismissing Taking turns alone does not retire it")
	b._tip_retire_seen("fired", "end_ship")
	check(b.tips.has("fired"), "C18 End ship after Taking turns has shown retires it")
	b.tip_enemy_done = true; b.tip_slot = "1:player:p4"; b._tutorial()
	check(b.hud.last == "move", "Shields and hull follows completed enemy activation")
	b._tip_dismiss("got_it")
	b.V.round = 2; b.tip_slot = "2:player:p1"; b._tutorial()
	check(b.hud.tipcard == null, "Battle 1 stops at four cards")
	b.V.enemy_start_cp = 12
	b.V.enemy_cp = 7
	check(b._objective().contains("7 CP") and b._objective().contains("4 CP"), "break strength and threshold")
	b.api.n = 2
	b._tutorial()
	check(b.hud.last == "threat", "Battle 2 earns Threat map")
	b.api.n = 1
	b._tip_dismiss("got_it")
	b.api.close = true; b.api.command = true; b.api.version += 1
	b.tip_slot = "2:player:p2"; b._tutorial()
	check(b.hud.tipcard == null, "battle one suppresses close and Command")
	b.api.n = 2; b.api.event = {"k": "reinf_enemy", "warnR": 2, "r": 4}; b._tutorial()
	check(b.hud.last == "reinforce_warn", "warning appears on the rules' warning round even with two rounds to arrival")
	b._tip_dismiss("got_it"); b.tip_slot = "2:player:p3"; b._tutorial()
	check(b.hud.last == "close", "battle two teaches available close action")
	b._tip_dismiss("got_it"); b._tip_completed({"t": "ram", "unit": "p1"})
	check(b.tips.has("close"), "resolved ramming retires Close action")
	b.V.obj.type = "hold"; b.tip_slot = "2:player:p4"; b._tutorial()
	check(b.hud.last == "objective", "Battle 2 teaches its objective before the Command card")
	# issue 4042 (audit 3878): Command is taught in Battle 2 the first time it is ready, not in Battle 3 after use
	b._tip_dismiss("got_it"); b.tip_slot = "2:player:p5"; b._tutorial()
	check(b.hud.last == "resolve", "battle two teaches ready Command after its objective")
	b._tip_dismiss("got_it")
	b._tip_completed({"t": "command", "side": "player", "id": "cmd", "unit": null})
	check(b.tips.has("resolve"), "giving Command retires its card, so no later battle teaches it")
	# Council item 23 (issue 1403): the relay hex and its ring carry the Hold rule in one sentence with both scores
	b.V.obj = {"type": "hold", "hex": {"q": 2, "r": -1}, "score": 1, "escore": 2}
	var on_relay: String = b._relay_line(2, -1)
	var by_relay: String = b._relay_line(3, -1)
	check(on_relay.contains("Relay") and on_relay.contains("you 1/3, them 2/3") and on_relay.contains(Battle.RELAY_RULE), "C23 the relay hex hover names it, both scores and the rule")
	check(by_relay.contains("Next to the relay") and by_relay.contains(Battle.RELAY_RULE), "C23 a hex next to the relay says it counts")
	check(b._relay_line(4, -1) == "" and Battle.RELAY_RULE.count(".") == 2 and not Battle.RELAY_RULE.contains(";"), "C23 two hexes off says nothing, and the rule is two clean sentences")
	b.V.obj = {"type": "rout"}
	check(b._relay_hex() == null and b._relay_line(2, -1) == "", "C23 no relay hover outside a Hold battle")
	var log = b.plog.summary("win", 2, {})
	check(log.tips.any(func(e): return e.k == "show") and log.tips.any(func(e): return e.k == "dismiss") and log.tips.any(func(e): return e.k == "retire"), "F1 play log contains shows, dismissals and retirements")
	b.hud.free(); b.free()
	var c = Campaign.new(); check(c.load_tables() == "", "campaign tables load")
	var doctrine := str(c.TB.FAC_RULES.sunward.d).to_lower()
	check(doctrine.contains("45%") and not doctrine.contains("carrier"), "Sunward doctrine teaches the flank bonus without carrier prices")
	# Ordinary callers, bots and parity never opt in, even on a fresh profile.
	c.META = c.defaultMeta()
	c.newRun("vex", "sunward")
	check(not c.RUN.has("teachingGate"), "default campaign leaves teaching gate off")
	var normal := {"node": "a", "kind": "battle", "fac": "chorus"}
	check(c.teachingBattle(normal) == normal and not c.RUN.has("teachingBattles"), "gate off leaves config and run history unchanged")
	for runs in [0, 1, 2, 3]:
		for tips_on in [false, true]:
			c.RUN = null; c.SAVED_RUN = null; c.META = c.defaultMeta(); c.META.stats.runs = runs
			c.set_teaching_tips(tips_on); c.newRun("vex", "sunward")
			check((c.RUN.get("teachingGate") == true) == (tips_on and runs < 2), "gate before launch: tips %s, prior runs %d" % [tips_on, runs])
			c.set_teaching_tips(tips_on)
			check((c.RUN.get("teachingGate") == true) == (tips_on and runs < 2), "active run excluded from limit: tips %s, prior runs %d" % [tips_on, runs])
	c.RUN = null; c.SAVED_RUN = {"over": false}; c.META = c.defaultMeta(); c.META.stats.runs = 2
	c.set_teaching_tips(true)
	check(c.META.stats.finishedRuns == 1, "old profile migration excludes its saved unfinished run")
	c.newRun("vex", "sunward")
	check(c.RUN.get("teachingGate") == true and c.META.stats.finishedRuns == 1, "launching or replacing a run does not count as finishing it")
	var generated_shape = c.RUN.map.cols[0][0].teachingShape
	c.set_teaching_tips(false)
	check(c.RUN.map.cols[0][0].shape == generated_shape and not c.RUN.map.cols[0][0].has("teachingShape"), "tips off restores the original map shape without rerolling")
	c.set_teaching_tips(true)
	c.endRun(false)
	check(c.META.stats.finishedRuns == 2, "a loss counts as a finished run")
	c.newRun("vex", "sunward")
	check(c.RUN.get("teachingGate") != true, "two finished runs disable teaching despite more launches")
	c.RUN = {"sector": 1, "map": {"fac": "chorus"}, "teachingGate": true}
	check(c.nodeFaction({"id": "a", "type": "battle"}) == "meridian", "map preview names the first teaching enemy")
	var first = c.teachingBattle({"node": "a", "kind": "battle", "fac": "chorus"})
	var retry = c.teachingBattle({"node": "a", "kind": "battle", "fac": "chorus"})
	var second = c.teachingBattle({"node": "b", "kind": "battle", "fac": "chorus"})
	check(c.nodeFaction({"id": "b", "type": "battle"}) == "hullbreakers", "map preview names the second teaching enemy")
	check(second.get("shape") == "open" and second.get("arena") == "strip" and second.get("dep") == "line" and second.get("edgeFeature") == true, "R366: Battle 2 opens on Battle 1's open strip")
	check(first.fac == "meridian" and first.edgeFeature and retry.teachingBattle == 1 and second.fac == "hullbreakers", "campaign pins first two unique fights and preserves reload identity")
	var event = c.rollBattleEvent(second, "flare")
	check(c.rollBattleEvent(first, "reinf_ally") == null and event.k == "reinf_enemy" and event.warnR == 2, "first fight suppresses arrivals, second schedules an enemy arrival with a Round 2 warning")
	check(not c.teachingBattle({"node": "c", "kind": "elite", "fac": "chorus"}).has("teachingBattle"), "later fights keep their generated faction")
	var boss = c.teachingBattle({"node": "boss", "kind": "boss", "fac": "chorus"})
	c.RUN["sector"] = 2
	var later = c.teachingBattle({"node": "a", "kind": "battle", "fac": "chorus"})
	check(boss.runBattle == 4 and later.runBattle == 5 and later.fac == "chorus", "battle count advances through bosses and sectors without re-pinning enemies")
	c.SAVED_RUN = {"pos": "before", "curNode": null}
	c.RUN["pos"] = "battle"
	c.saveTeachingHistory()
	check(c.SAVED_RUN.pos == "before" and c.SAVED_RUN.curNode == null and c.SAVED_RUN.teachingBattles.size() == 5, "saving teaching history preserves the pre-battle reload checkpoint")
	var t = Teaching.new(); root.add_child(t); t.bind(c)
	t.open_screen("map|1", ["c_map", "c_clock"])
	check(t.current == "c_map", "first map opens one card")
	t._action("tip_ok", "c_map")
	check(t.current == "", "map dismissal holds the clock before a win")
	c.RUN.stats = {"battles": 1}
	var before_odds := var_to_str([c.RUN, c.META])
	var ordinary: Dictionary = c.ordinaryRarity("test", 0)
	check(ordinary.rare == 30 and ordinary.epic == 9, "ordinary sector two rarity")
	check(c.ordinaryRarity("test", 1) == {"rare": 91, "epic": 9}, "Rare floor")
	check(c.ordinaryRarity("test", 2) == {"rare": 0, "epic": 100}, "Epic floor")
	check(before_odds == var_to_str([c.RUN, c.META]), "odds leave campaign and profile unchanged")
	t.open_screen("map|won", ["c_map", "c_clock"])
	check(t.current == "c_clock", "first win unlocks the clock card")
	for chorus in [false, true]:
		var words := str(Teaching.cards_for(chorus)[2][2])
		check(words.count(".") == 2 and not words.contains("prize"), "two reward sentences")
	t._action("tip_ok", "c_clock"); t.open_screen("map|won", ["c_reward"])
	check(t.current == "", "ordinary cards cannot stack on one screen opening")
	t.open_screen("reward|1", ["c_reward"])
	check(t.current == "c_reward", "reward screen delivers its own card")
	t._action("tip_off", "")
	check(Teaching.is_off() and t.current == "", "card off link silences all teaching cards")
	t.open_screen("shipyard|1", ["c_shipyard"])
	check(t.current == "", "shared off flag suppresses campaign cards")
	t.toggle(); t.open_screen("shipyard|2", ["c_shipyard"])
	check(t.current == "c_shipyard", "campaign map switch re-enables cards")
	t._dismiss("screen_left", false) # Leave this card eligible for the real shipyard fixture below.
	check(c.tel_log.any(func(e): return e.ev == "teaching_tip" and e.k == "dismiss"), "campaign card events reach existing telemetry")
	t.queue_free(); await process_frame
	Teaching.save_opts({"tipsOff": false, "tips": {"c_tree": true}})
	c.META = c.defaultMeta(); c.newRun("vex", "sunward")
	root.size = Vector2i(1920, 1080)
	var ui := CampaignUI.new(); root.add_child(ui); ui.bind(c); ui.set_process(false); ui.use_3d_map = false
	var node: Dictionary = c.RUN.map.cols[0][0]
	c.RUN.pos = node.id; node.type = "drydock"
	c.repairStopScreen(node); ui._teaching_screen()
	check(ui.teaching.current == "", "the Drydock modal does not show the shipyard card")
	node.type = "field"   # issue 4049 Package 2A: an older map's field stop opens as the one repair stop
	c.repairStopScreen(node); ui._teaching_screen()
	check(ui.teaching.current == "", "an old field stop does not show the shipyard card")
	node.type = "shipyard"
	c.shipyardScreen(node); ui._teaching_screen()
	check(ui.teaching.current == "c_shipyard" and Teaching.load_opts().tips.has("c_tree"),
		"a real shipyard shows its card and an old retired card entry is safe to keep")
	var ship_names := ["Long Watch", "Cold Fury", "Bright Censure", "Iron Dusk", "Edge of Winter"]
	c.RUN["fleet"] = []
	for ship_name in ship_names:
		var ship: Dictionary = c.newShip("penitent")
		ship["name"] = ship_name
		c.RUN["fleet"].append(ship)
	c.ensureFlagship()
	ui.render()
	for i in 5: await process_frame
	var tip := ui.teaching.hud.tipcard as Control
	var tip_rect := tip.get_global_rect()
	var expected_names := ship_names.map(func(ship_name: String) -> String: return ship_name.to_lower())
	var roster_names := []
	var overlaps := []
	for node_label in ui.page_box.find_children("*", "Label", true, false):
		var card_name := node_label as Label
		if not card_name.is_visible_in_tree(): continue
		var shown := card_name.text.to_lower()
		if shown not in expected_names: continue
		if card_name.get_meta("text_screen", "") == "Shipyard list" and card_name.get_meta("text_role", "") == "name":
			roster_names.append(shown)
		if tip_rect.intersects(card_name.get_global_rect()): overlaps.append(card_name.text)
	var all_listed := roster_names.size() == expected_names.size() and expected_names.all(func(n): return n in roster_names)
	check(tip.is_visible_in_tree() and all_listed and overlaps.is_empty(),
		"Y1 the visible repair tip clears the ship names (%d/%d roster names, overlap %s)" % [roster_names.size(), ship_names.size(), str(overlaps)])
	# issue 3763 run 2: the tip docks at the top of the gantry column, clear of the shipyard list
	check(tip.get_parent() == ui._yard_tip_dock and not tip_rect.grow(-1.0).intersects(ui._page_scroll.get_global_rect()),
		"Y1 the repair tip docks clear of the shipyard list")
	ui.queue_free(); await process_frame
	print("ONBOARDING " + ("PASS" if fails == 0 else "FAIL: %d" % fails))
	quit(0 if fails == 0 else 1)
