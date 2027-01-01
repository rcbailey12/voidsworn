extends Node
# Hosts the G3 campaign (res://campaign/campaign.gd: the run's rules and screen flow as data, every choice an act()) inside
# the game: draws its screens (G3's res://ui/campaign/campaign_ui.gd), plays its
# battles in the battle scene (external battle mode), and for --bot-runs makes every choice itself so whole runs play
# headless, title to end screen. README.md in this folder is the contract.

signal run_over(summary: Dictionary)

const API := preload("res://rules/battle_api.gd")
const Campaign := preload("res://campaign/campaign.gd")
const UI_G3 := "res://ui/campaign/campaign_ui.gd"
const STORY := "res://story/story.gd"
const READ_AHEAD := [STORY, UI_G3]   # issue 4614: what start() loads by path; main.gd has workers read these first
const Teaching := preload("res://ui/campaign/campaign_tips.gd")
const MESH_RETIRE := preload("res://render/mesh_retire.gd")   # issue 3102
const Kit := preload("res://ui/theme/orders_kit.gd")   # issue 1448: ui_boss when a boss or Hunter fight is entered
const FactionIds := preload("res://rules/faction_ids.gd")   # R590: --bot-fac takes a game id or an old id

# the G3 parity bot's weights (campaign/test/parity_campaign.gd), minus the stub battle buttons: real battles decide fights
const STAY := {"closeModal": 1, "buyHull": 1, "buyMod": 1, "repair": 1, "repairAll": 1, "upgradeMk": 1, "sellShip": 1, "sellConfirm": 1, "setFlagship": 1, "yardFleet": 1, "equip": 1, "unequip": 1, "promote": 1,
	"fleetScreen": 1, "pickFaction": 1, "pickAdmiral": 1, "optAlt": 1, "optCmd": 1, "optHeat": 1, "progTab": 1, "buyVariant": 1}
const WT := {"enterNode": 10, "salvageStep": 1, "rewardNext": 1, "takeSalvage": 1,
	"takeBoon": 1, "takeMod": 1, "takeRelic": 1, "takePerk": 1, "eventChoice": 1, "pickAspect": 1, "closeModal": 1, "fleetFromModal": 1, "buyHull": 3, "buyMod": 3, "repair": 2, "repairAll": 3,
	"upgradeMk": 3, "sellShip": 1, "sellConfirm": 1, "yardFleet": 1, "leaveYard": 2, "equip": 4, "unequip": 1, "promote": 4, "backMap": 3, "backShipyard": 3, "fleetScreen": 1,
	"newRunScreen": 2, "pickAdmiral": 2, "startRun": 3, "c3retreatNo": 1}

var main: Node
var C                       # the campaign (RefCounted)
var ui: Node
var bot := false
var opts := {}
var api_now = null          # the rules API of the battle being set up or played
var errors: Array = []
var battles := 0
var log_b: Array = []        # one line per battle for bot runs: sector, kind, result, rounds, ships
var cfg_now := {}
var acts_n := {}            # bot runs: how often each button was pressed
var seen_n := {}            # bot runs: how often each button was offered and enabled
var rng := RandomNumberGenerator.new()
var streak := 0
var in_battle := false
var story = null            # story hook: res://story/story.gd (null when the story folder is missing)
var t0 := 0.0
var _launch_failed := false
var _rules_cache := API.TableCache.new()
var _bot_capture := 0
var _bot_checkpoint: String
var _window_focused := true


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_IN:
		_window_focused = true
	elif what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_window_focused = false


func _pause_menu_open() -> bool:
	if main == null or not is_instance_valid(main):
		return false
	var pm: Variant = main.get("pause_menu")
	return is_instance_valid(pm) and pm is Node and not (pm as Node).is_queued_for_deletion()


func _process(delta: float) -> void:
	if bot or not (C is Campaign) or C.RUN == null or not _window_focused:
		return
	if is_inside_tree():
		var tree := get_tree()
		if tree != null and tree.paused:
			return
	if _pause_menu_open():
		return
	C.tick_active_play(delta)


# Issue 3102 (Neon on pc-out-3055r1): a quit from a campaign battle logged 200 "Parameter material is null" lines. The
# hidden map keeps its fleets' hulls with their own rim override copies (map3d.gd _map_ship_rim), and freeing the host
# let those copies go before their instances (Godot #85817). Unbind them first, as the battle does with its own tree.
func _exit_tree() -> void:
	_rank_chime_gen += 1
	if C is Campaign: C.flush_async_saves()
	MESH_RETIRE.detach_tree(self)


func start(m: Node, o: Dictionary) -> void:
	main = m
	opts = o
	bot = bool(o.get("bot", false))
	policy = str(o.get("policy", "smart"))
	t0 = Time.get_ticks_msec() / 1000.0
	C = Campaign.new()
	var err := _load_campaign_tables()
	if err != "":
		_stop_launch("Campaign data could not load", err)
		return
	# Refuse a broken installation before Continue or the first screen can touch the profile.
	# Warm the verified tables only. Even the first encounter checks for a file
	# change since launch and starts with a fresh API, just like a restored round.
	var rules_error := _load_battle_rules(API.new())
	if rules_error != "":
		_stop_launch("Battle rules could not load", rules_error)
		return
	C.battle_mode = "external"
	C.battle_setup = _setup_battle
	C.battle_restore = _restore_battle   # issue 1451: Continue into the saved round
	C.battle_requested.connect(_on_battle)
	if not bot:
		C.fleet_results.connect(_on_fleet_results)
	# the campaign's random stream: the browser seeds it at random on every load (core.js RNG_S, nothing saved), so a new
	# or continued run gets fresh draws each launch; bot runs seed it from --seed so each run differs and repeats exactly
	if o.has("player_path_seed"):
		_seed_campaign(int(o["player_path_seed"]))
	else:
		_seed_campaign(int(o.get("seed", 1)) if bot else randi())
	if bot:
		rng.seed = int(o.get("seed", 1))
		C.persist_on = false
		C.META = C.defaultMeta()
	else:
		C.persist_on = true
		C.persist_load()
	# story hook (story stream, godot/story/README.md): admiral lines, flagship name, titles, career records. Attached before
	# the first screen and before the UI binds, so it sees every change first; bot runs keep the career in memory only.
	if ResourceLoader.exists(STORY):
		story = load(STORY).new()
		story.name = "Story"
		add_child(story)
		story.attach(C, not bot)
	if not bot: C.initFinishedRuns()
	# issue 1217: the screens' playtest default (campaign_ui.gd bind, R1) must hold before the first page is built, or the
	# first faction and admiral page offers Select only for each faction's free admiral until something re-renders it
	if not bot and "playtest_default" in C: C.playtest_default = true
	C.set_teaching_tips(not bot and not Teaching.is_off() and not main.args.has("no-tips"))
	C.titleScreen()
	if o.get("continue", false):
		C.act("continueRun")
	elif o.has("screen"):
		C.act(str(o["screen"]))
	else:
		C.act("newRunScreen")
	C.set_teaching_tips(not bot and not Teaching.is_off() and not main.args.has("no-tips"))
	if bot:
		_start_bot()
		return
	# Issue 4084: campaign_ui.gd ships in every build (the export preset keeps every non-test resource), so the old
	# text fallback screen and its ResourceLoader.exists guard are retired; a missing file now fails loudly here
	ui = load(UI_G3).new()
	if "hide_on_battle" in ui:
		ui.hide_on_battle = true
	if "ai_level" in ui:
		ui.ai_level = ai_level()   # issue 1336: the map's danger bands follow the setting
	if o.has("help_topic") and "_help_topic" in ui:
		ui._help_topic = str(o["help_topic"])   # issue 3892: Settings' Key bindings opens How to play on its Keys topic
	add_child(ui)
	ui.bind(C)
	C.changed.connect(_on_changed)
	_on_changed()


func _load_campaign_tables() -> String:
	return C.load_tables()


func _load_battle_rules(a: API) -> String:
	return a.load_rules(API.TABLES_PATH, _rules_cache)


func _stop_launch(message: String, detail: String) -> void:
	if _launch_failed: return
	_launch_failed = true
	var reason := "%s. Verify or reinstall the game. Your last save was kept.\n%s" % [message, detail]
	errors.append(reason)
	printerr(reason)
	# Bot callers start us before awaiting the signal. Campaign setup must also unwind before the host leaves.
	run_over.emit.call_deferred({"result": "load_error", "errors": errors.duplicate(), "message": reason})


func _seed_campaign(s: int) -> void:
	C.seed_rng(s & 0xFFFFFFFF)


func _start_bot() -> void:
	var capture: bool = main.args.has("bot-capture-battle")
	var replay: bool = main.args.has("bot-replay-battle")
	if (capture or replay) and (int(main.args["bot-runs"]) != 1 or (capture and replay)):
		_stop_launch("Choose either capture or replay with --bot-runs 1", "bot battle checkpoint")
		return
	if capture:
		var number := str(main.args["bot-capture-battle"])
		var path = main.args.get("battle-checkpoint")
		if not number.is_valid_int() or int(number) < 1 or not path is String or path.is_empty():
			_stop_launch("Expected --bot-capture-battle N --battle-checkpoint FILE", "bot battle checkpoint")
			return
		if FileAccess.file_exists(path):
			_stop_launch("Bot battle capture needs a new output file", path)
			return
		_bot_capture = int(number)
		_bot_checkpoint = path
	if replay:
		var path = main.args["bot-replay-battle"]
		if not path is String or path.is_empty():
			_stop_launch("Expected --bot-replay-battle FILE", "bot battle checkpoint")
			return
		_replay_bot_battle.call_deferred(path)
	else:
		_bot_loop.call_deferred()


static func has_save(path: String = Campaign.SAVE_PATH) -> bool:
	return Campaign.has_saved_run(path)


var _music_page := ""   # the music key last played (music_key); "" after a battle, so the page plays again
var _music_rewards := false   # issue 4534: that music was asked for by the rewards of a won battle
var _rank_chime_gen := 0   # issue 5152: invalidates pending delayed rank chimes on screen, battle or teardown transitions


# Issue 1482 / 3525: which music a campaign page asks for. "title", "map:<sector>", "yard:<sector>" (shipyard page or
# drydock repair_stop modal, falling back to the map bed if no shipyard track is wired), "end" (run-end bed or silent
# fade-out), or the page kind itself for pages that keep whatever plays (battle briefing, setup pages, fleet screen).
# Issue 4534: a won battle's rewards ask for the map bed too, as they do when a save is resumed at them.
const MAP_MUSIC_PAGES := ["map"]
const YARD_MUSIC_PAGES := ["shipyard", "drydock"]
const FX_DEATH_SCRIPT := "res://fx/fx_death.gd"
const SESSION_CUT_PRUNE_BYTES := 768 * 1024 * 1024
const SESSION_CUT_PRUNE_COUNT := 24
static func _prune_session_cuts(factions: Array) -> void:
	if ResourceLoader.has_cached(FX_DEATH_SCRIPT): load(FX_DEATH_SCRIPT).prune_session_cuts(factions, SESSION_CUT_PRUNE_BYTES, SESSION_CUT_PRUNE_COUNT)
static func music_key(kind: String, run, modal = null) -> String:
	if kind == "title":
		return "title"
	if kind == "end":
		return "end"
	var in_drydock := modal is Dictionary and str((modal as Dictionary).get("kind", "")) == "repair_stop"
	if kind in YARD_MUSIC_PAGES or in_drydock:
		return "yard:%d" % int((run as Dictionary).get("sector", 1)) if run is Dictionary else "yard"
	if run is Dictionary and (kind in MAP_MUSIC_PAGES or on_rewards(kind, run)):
		return "map:%d" % int((run as Dictionary).get("sector", 1))
	return kind


# Issue 4534: the page stays "battle" from the briefing to the last prize. The run holds a reward only once the fight is
# settled, so that is what tells the two apart.
static func on_rewards(kind: String, run) -> bool:
	return kind == "battle" and run is Dictionary and (run as Dictionary).get("reward") is Dictionary


func _on_changed() -> void:
	C.set_teaching_tips(not bot and not Teaching.is_off() and not main.args.has("no-tips"))
	# the map, shipyard/drydock, title and run-end music (the music helper's player)
	var kind := str(C.page.get("kind", ""))
	if not on_rewards(kind, C.RUN):
		_rank_chime_gen += 1
	var key := music_key(kind, C.RUN, C.modal_d)
	if main.music != null and key != _music_page:
		# The battle carries its sting over one track change, and the rewards' map bed used it. Carry what is left of the
		# sting once more, so quick picks do not cut it off at the next sector or the run's end.
		if _music_rewards and main.music.has_method("carry_sting_on_continue"):
			main.music.carry_sting_on_continue()
		_music_rewards = on_rewards(kind, C.RUN)
		_music_page = key
		if key.begins_with("map:"):
			main.music.play_map(int(key.substr(4)))
			var map_run: Variant = C.get("RUN") if C != null else null
			if map_run is Dictionary and map_run.get("map") is Dictionary:
				var facs := [str(map_run.get("fac", "")), str((map_run["map"] as Dictionary).get("fac", ""))]
				main.hulks_ahead(facs); _prune_session_cuts(facs)   # issue 4325: this sector's wrecks
		elif key.begins_with("yard"):
			var sector := int(key.substr(5)) if key.begins_with("yard:") else 1
			if main.music.has_method("play_yard"):
				main.music.play_yard(sector)
			else:
				main.music.play_map(sector)
		elif key == "end":
			if main.music.has_method("play_end"):
				main.music.play_end()
		elif key == "title":
			main.music.play_title()
	# back on the title page (the player left the run, or the run ended and they pressed Title): hand back to main's title
	if not bot and C.page.get("kind", "") == "title" and C.modal_d == null:
		run_over.emit({"result": "title"})


func _on_fleet_results(lost: bool, ranked_up: bool) -> void:
	_rank_chime_gen += 1
	if lost:
		Kit.play("ui_ship_lost")
	if ranked_up:
		if lost:
			if is_inside_tree() and not is_queued_for_deletion():
				var tree := get_tree()
				if tree != null:
					tree.create_timer(1.8, false).timeout.connect(_play_rank_up.bind(_rank_chime_gen))
		else:
			_play_rank_up()


# Issue 5152: delayed rank chimes (gen >= 0) only fire while this host stays inside the tree on the same rewards page.
# Immediate rank-up (gen < 0) runs from campaign.gd right before rewardFlow() populates C.RUN["reward"].
func _play_rank_up(gen := -1) -> void:
	if not is_inside_tree() or is_queued_for_deletion() or C == null:
		return
	if gen >= 0:
		var tree := get_tree()
		if tree == null or tree.paused or gen != _rank_chime_gen:
			return
		if not (C.page is Dictionary) or not on_rewards(str(C.page.get("kind", "")), C.RUN):
			return
	Kit.play("ui_rank_up")


# The enemy AI level from the settings ("standard" or "veteran"; bot runs default to Veteran in main.gd), issue 1336.
# A missing setting falls back to Standard, the new-player default (R49, issue 1504); a bare host with no main keeps the
# API default, Veteran.
func ai_level() -> String:
	if main != null and "settings" in main:
		return str(main.settings.get("ai", "standard"))
	return "veteran"


# external battle mode: build the real battle (G1 rules through the API) and give the campaign its B
func _setup_battle(run: Dictionary, cfg: Dictionary) -> Dictionary:
	if _launch_failed: return {}
	if bot and _bot_capture == battles + 1:
		var f := FileAccess.open(_bot_checkpoint, FileAccess.WRITE)
		if f == null:
			_stop_launch("Could not write the bot battle checkpoint", _bot_checkpoint)
			return {}
		f.store_var({"campaign_seed": int(opts.get("seed", 1)), "battle": _bot_capture,
			"run": run, "cfg": cfg, "ai": ai_level(), "finale_runs": int(C.META.get("stats", {}).get("runs", 0))})
		var write_error := f.get_error()
		f.close()
		if write_error != OK:
			_stop_launch("Could not write the bot battle checkpoint", error_string(write_error))
			return {}
		_launch_failed = true   # stop the campaign before it calls the real battle scene
		print("[bot-checkpoint] captured campaign seed %d battle %d, battle seed %d, faction %s" % [
			int(opts.get("seed", 1)), _bot_capture, int(cfg.get("seed", 0)), str(cfg.get("fac"))])
		run_over.emit.call_deferred({"result": "checkpoint", "battles": battles, "errors": errors, "log": log_b})
		return {}
	api_now = API.new()
	var e := _load_battle_rules(api_now)
	if e != "":
		_stop_launch("Battle rules could not load", e)
		api_now = null
		return {}
	api_now.set_ai_level(ai_level())   # issue 1336: before new_battle, which rolls the enemy fleet at the level
	api_now.round_saves = round_saves_on()   # issue 1451: pack the rules state at each round start (round 1 included)
	api_now.interactive_deployment = not bot
	api_now.new_battle(run, cfg)
	if api_now.phase == "halted":
		_stop_launch("Battle setup stopped", str(api_now.halted))
		api_now = null
		return {}
	cfg_now = cfg
	if bot:
		var fl: Array = run.get("fleet", [])
		var hp := 0.0; var mh := 0.0
		for sh in fl:
			if sh is Dictionary:
				hp += float(sh.get("hp", 0)); mh += float(sh.get("maxHp", sh.get("hp", 0)))
		cfg_now = cfg.duplicate()
		cfg_now["_fleet"] = "%d ships %s, hull %d%%, credits %s" % [fl.size(), str(fl.map(func(x): return str(x.get("tpl", x.get("t", "?"))) if x is Dictionary else "?")), int(100.0 * hp / max(1.0, mh)), str(run.get("credits", "?"))]
	return _bstate(api_now)


func _replay_bot_battle(path: String) -> void:
	var f := FileAccess.open(path, FileAccess.READ)
	# A capture is one length-prefixed Variant. Reject truncated files before asking Godot to decode them.
	var saved: Variant = null
	if f != null and f.get_length() >= 8 and f.get_32() == f.get_length() - 4:
		f.seek(0)
		saved = f.get_var(false)
	if not _valid_bot_checkpoint(saved):
		_stop_launch("Invalid bot battle checkpoint (including campaign seed or AI)", path)
		return
	C.RUN = saved["run"]
	C.META["stats"]["runs"] = int(saved.get("finale_runs", 0))
	C.B = _setup_battle(C.RUN, saved["cfg"])
	if _launch_failed:
		return
	print("[bot-checkpoint] replaying campaign seed %d battle %d, battle seed %d, faction %s" % [
		int(saved["campaign_seed"]), int(saved.get("battle", 0)), int(cfg_now.get("seed", 0)), str(cfg_now.get("fac"))])
	in_battle = true
	var r: Dictionary = await main.play_api(api_now, {"bot": true, "can_retreat": C.can_retreat()})
	in_battle = false
	var result := str(r.get("result", "load_error"))
	errors.append_array(r.get("errors", []))
	if not result in ["win", "loss", "retreat", "softlock"]:
		errors.append("the replay did not complete: " + result)
	if result == "softlock":
		errors.append("the replay softlocked")
	run_over.emit({"result": result, "battles": 1, "errors": errors, "log": [_battle_line(api_now, result, r)]})


func _valid_bot_checkpoint(saved: Variant) -> bool:
	if not saved is Dictionary or not saved.get("run") is Dictionary or not saved.get("cfg") is Dictionary:
		return false
	if not saved.get("campaign_seed") is int or saved["campaign_seed"] != int(opts.get("seed", 1)) \
			or not saved.get("ai") is String or saved["ai"] != ai_level() \
			or not saved.get("battle") is int or saved["battle"] < 1 \
			or not saved.get("finale_runs") is int or saved["finale_runs"] < 0:
		return false
	var fleet: Variant = saved["run"].get("fleet")
	var cfg: Dictionary = saved["cfg"]
	return fleet is Array and not fleet.is_empty() and fleet.all(func(ship): return ship is Dictionary) \
			and (cfg.get("seed") is int or cfg.get("seed") is float) and cfg.get("fac") is String


# Issue 1451: round saves are on for the player's runs; bot runs keep them off (no disk) unless --round-saves asks for them.
func round_saves_on() -> bool:
	return not bot or (main != null and main.args.has("round-saves") and not main.args.has("bot-replay-battle") and _bot_capture == 0)


# Issue 1451: the battle saved at a round start, rebuilt on a fresh rules API (the campaign's Continue)
func _restore_battle(sb: Dictionary) -> Dictionary:
	var a := API.new()
	var e := _load_battle_rules(a)
	if e != "":
		_stop_launch("Battle rules could not load", e)
		return {"launch_error": "rules: " + e}
	var bytes := Marshalls.base64_to_raw(str(sb.get("data", "")))
	var why: String = a.restore_round(bytes, int(sb.get("size", 0)), str(sb.get("fp", "")))
	if why != "":
		return {"error": why}
	a.set_undo(true)   # issue 2718: start fresh Undo history at the restored round
	a.round_saves = round_saves_on()
	api_now = a
	cfg_now = a.R.B.get("cfg", {})
	return {"B": a.R.B, "run": a.R.RUN}


# Issue 1451: the battle scene's round start has settled (no animation playing, the player to act): write that round's save.
# This reports acceptance. The menu reads durable_round separately.
func _save_round() -> bool:
	if api_now == null or C == null:
		return false
	return C.save_battle_round(api_now.take_round_snapshot())


func _on_battle() -> void:
	if in_battle or _launch_failed:
		return
	_rank_chime_gen += 1
	in_battle = true
	if not bot and is_boss_fight(C.pending_battle):
		Kit.play("ui_boss")
	_play_battle.call_deferred()


# A sector flagship, the finale, a boss-grade vault fight, or a Hunter battle (issue 1448): the fights that open on the boss chord.
static func is_boss_fight(cfg) -> bool:
	if not (cfg is Dictionary):
		return false
	var nm = cfg.get("hunter")
	return API.RulesScript.is_boss_battle(cfg) or (nm is Dictionary and not nm.is_empty())


func _play_battle() -> void:
	var a = api_now
	if ui != null:
		ui.visible = false
	var po := {"bot": bot, "can_retreat": C.can_retreat()}
	if a.round_saves:
		po["on_round"] = _save_round
		po["durable_round"] = C.durable_round
	var map3d = ui.get("map3d") if ui != null else null
	if map3d != null and is_instance_valid(map3d) and map3d.has_method("release_for_battle"):
		map3d.release_for_battle()   # issue 3055: the hidden map's full-screen buffers go for the battle
	var run_d: Variant = C.get("RUN") if C != null else null
	if run_d is Dictionary:
		var bfac := str(cfg_now.get("fac", "")) if cfg_now is Dictionary else ""
		if bfac.is_empty() and run_d.get("map") is Dictionary: bfac = str((run_d["map"] as Dictionary).get("fac", ""))
		_prune_session_cuts([str(run_d.get("fac", "")), bfac])
	var r: Dictionary = await main.play_api(a, po)
	if a.round_saves: C.flush_async_saves()
	if map3d != null and is_instance_valid(map3d) and map3d.has_method("restore_after_battle"):
		map3d.restore_after_battle()
	if str(r.get("result", "")) == "recovery_quit":
		# Do not settle the fight, save the live state or rewrite the last on-disk checkpoint.
		in_battle = false
		if bot:
			var errs: Array = errors.duplicate()
			for x in r.get("errors", []):
				errs.append(str(x))
			if errs.is_empty():
				errs.append("battle aborted with recovery_quit")
			run_over.emit({"result": "recovery_quit", "battles": battles, "errors": errs})
		else:
			run_over.emit({"result": "title"})
		return
	if str(r.get("result", "")) == "closing":
		# issue 1518 (Artoo on PR 1445): the game closed while the battle was still waiting to begin. No battle was
		# played, so nothing is settled, counted or saved: the run stays at its checkpoint, as if the battle never opened
		return
	if str(r.get("result", "")) == "save_quit":
		# issue 1451 (and Artoo on the issue): Save and quit is not a result. Nothing is settled; the run stays saved at the round
		if ui != null:
			ui.visible = true
		in_battle = false
		_music_page = ""   # issue 1482
		# Leave the advertised checkpoint intact, including after a rejected round.
		C.leave_battle_saved()
		return
	battles += 1
	for x in r.get("errors", []):
		errors.append("battle %d: %s" % [battles, str(x)])
	var res := str(r.get("result", "loss"))
	if res == "softlock":
		res = "loss"
	if ui != null:
		ui.visible = true
	in_battle = false
	if bot:
		log_b.append(_battle_line(a, res, r))
	C.set_teaching_tips(not bot and not Teaching.is_off() and not main.args.has("no-tips"))
	_music_page = ""   # issue 1482: the battle played its own music; whatever page follows (even the same one) plays its track
	C.finish_battle(res if res in ["win", "loss", "retreat"] else "loss", _bstate(a))


# the battle's rules state for the campaign's after-battle rules, through battle_api.gd (fallback until battle_state() lands)
static func _bstate(a) -> Dictionary:
	return a.battle_state() if a.has_method("battle_state") else a.R.B


static func _jt(x) -> bool:  # JS truthiness, as the rules' jt
	if x == null:
		return false
	match typeof(x):
		TYPE_BOOL: return x
		TYPE_INT: return x != 0
		TYPE_FLOAT: return x != 0.0 and not is_nan(x)
		TYPE_STRING: return x != ""
	return true


# one battle's outcome for the bot-run report (to compare with sim3d campaign: contrib/opus/compute/balance_reference.md section 2)
func _battle_line(a, res: String, r: Dictionary) -> Dictionary:
	var B: Dictionary = _bstate(a)
	var ps := 0; var pa := 0; var es := 0; var ea := 0; var hp := 0.0; var mh := 0.0
	for u in B.get("units", []):
		if _jt(u.get("isSq")) or not _jt(u.get("ship")) and u.get("side") == "player":
			continue
		var dead: bool = _jt(u.get("dead")) or _jt(u.get("fled"))
		if u.get("side") == "player":
			var alive := API.RulesScript.player_ship_survives(u)
			ps += 1; pa += 1 if alive else 0
			mh += float(u.get("maxHp", 0)); hp += max(0.0, float(u.get("hp", 0))) if alive else 0.0
		elif u.get("side") == "enemy":
			es += 1; ea += 0 if dead else 1
	var o = B.get("obj")
	return {"sector": int(C.RUN.get("sector", 0)) if C.RUN != null else 0, "kind": str(cfg_now.get("kind", "?")), "fac": str(cfg_now.get("fac", "?")),
		"obj": str(o.get("type")) if o is Dictionary else "?", "result": res, "raw": str(r.get("result", "")), "rounds": int(B.get("round", 0)),
		"fleet_in": str(cfg_now.get("_fleet", "")), "player": "%d/%d" % [pa, ps], "enemy": "%d/%d" % [ea, es], "hull": snappedf(hp / max(1.0, mh), 0.01),
		"pace": r.get("pace", {}), "pfac": str(C.RUN.get("fac", "")) if C.RUN != null else ""}


# ---------------------------------------------------------------- the full-run bot

# The default bot spends like a sensible player, so bot runs say something about balance: at a shipyard it repairs,
# replaces and adds hulls, then upgrades, then fits modules; on the map it heads for a yard when the fleet is short
# or the purse is full; it tows ships home. "--bot-policy random" keeps
# the old G3 parity weights (every enabled button picked by weight).
var policy := "smart"
var yard_steps := 0
var pressed := {}           # salvage rows already set on the current screen (so a set row is not set again)
var last_kind := ""

func _pick(on: Array, k: String, pref := ""):
	var best = null
	for x in on:
		if x[0] == k and (pref == "" or str(x[1]).ends_with(pref)):
			best = x
	return best


func _hull_cost(x) -> float:
	var h = C.HULLS.get(str(x[1]))
	return float(h.get("cost", 0)) if h is Dictionary else 0.0


var bot_fac := ""            # --bot-fac <faction|random>: the player faction for bot runs (default: the game's first, the Sunward Crusade, id sunward)
var bot_fac_error := ""      # set when --bot-fac names no faction the admiral screen offers: the bot run stops with it


# --bot-fac on the admiral screen (R590, PR 4080 round 2). `facs` are the pickFaction buttons (game ids). An old id
# (deathless) and its game id (eclipse) name the same faction; "random" picks one by `seed_val`, so a run can be
# replayed. Returns {"fac": <game id>} or {"error": <why>} for an id no button offers, never a silent fallback to the
# first faction.
static func resolve_bot_fac(raw: String, facs: Array, seed_val: int) -> Dictionary:
	var want := raw.strip_edges().to_lower()
	if facs.is_empty():
		return {"error": "--bot-fac %s: the admiral screen offers no faction" % raw}
	if want == "random":
		return {"fac": str(facs[absi(seed_val) % facs.size()])}
	var g := FactionIds.canon(want)
	if facs.has(g):
		return {"fac": g}
	return {"error": "--bot-fac %s names no faction (use one of %s, an old faction id, or random)" % [raw, ", ".join(PackedStringArray(facs))]}


func _smart(list: Array):
	var on: Array = list.filter(func(x): return int(x[2]) == 1 and x[0] != "battle" and x[0] != "c3retreat")
	var kind := str(C.page.get("kind", "")) if C.modal_d == null else str(C.modal_d.get("kind", "modal"))
	if kind == "admiral" and main.args.has("bot-fac"):
		if bot_fac_error != "":
			return null
		if bot_fac == "":
			var facs: Array = on.filter(func(x): return x[0] == "pickFaction").map(func(x): return str(x[1]))
			var res := resolve_bot_fac(str(main.args["bot-fac"]), facs, int(main.args.get("seed", randi())))   # random follows --seed
			if res.has("error"):
				bot_fac_error = str(res["error"])
				errors.append(bot_fac_error)
				printerr(bot_fac_error)
				return null   # the bot loop stops on it: an unknown faction never plays as Sunward
			bot_fac = str(res["fac"])
		if str(C.picked_faction) != bot_fac:
			for x in on:
				if x[0] == "pickFaction" and str(x[1]) == bot_fac:
					return x
	if kind != last_kind:
		pressed.clear()
		last_kind = kind
	if kind != "shipyard":
		yard_steps = 0
	if kind == "shipyard":
		yard_steps += 1
		if yard_steps > 40:
			return _pick(on, "leaveYard")
		for k in ["repairAll"]:
			var x = _pick(on, k)
			if x != null: return x
		var hulls: Array = on.filter(func(x): return x[0] == "buyHull")
		if hulls.size() > 0:
			hulls.sort_custom(func(a, b): return _hull_cost(a) > _hull_cost(b))
			return hulls[0]
		for k in ["upgradeMk", "buyMod", "equip", "promote"]:
			var x = _pick(on, k)
			if x != null: return x
		return _pick(on, "leaveYard")
	if C.modal_d == null and kind == "map":
		var nodes: Array = on.filter(func(x): return x[0] == "enterNode")
		if nodes.size() > 1 and C.RUN != null:
			# issue 4212: what buys a hull (biomass for the Chorus, credits for the rest), not always credits
			var short: bool = C.RUN.get("fleet", []).size() < 4 or float(C.hullFunds()) >= 300
			var ws: Array = []
			var tot := 0.0
			for x in nodes:
				var n = C.findNode(x[1])
				var t := str(n.get("type", "")) if n is Dictionary else ""
				var w := 1.0
				if t == "shipyard": w = 6.0 if short else 1.0
				elif t == "drydock": w = 2.0
				elif t == "elite": w = 0.6 if short else 1.0
				ws.append(w); tot += w
			var r := rng.randf() * tot
			for i in nodes.size():
				if r < ws[i]: return nodes[i]
				r -= ws[i]
			return nodes[nodes.size() - 1]
	var rows := {}
	for x in on:
		if x[0] == "takeSalvage":
			var row := str(x[1]).get_slice(":", 0)
			if not pressed.has(x[0] + row):
				rows[x[0] + row] = rows.get(x[0] + row, []) + [x]
	for key in rows:
		for pref in [":tow", ":mod", ":cred"]:
			for x in rows[key]:
				if str(x[1]).ends_with(pref):
					pressed[key] = true
					return x
	return _weighted(on)


func _choose(list: Array):
	if policy != "random":
		return _smart(list)
	var on0: Array = list.filter(func(x): return int(x[2]) == 1 and x[0] != "battle" and x[0] != "c3retreat")
	return _weighted(on0)


func _weighted(on: Array):
	var ws: Array = []
	var tot := 0
	for x in on:
		var k: String = x[0]
		var w := 0
		if not (STAY.has(k) and streak >= 8):
			w = int(WT.get(k, 0))
		ws.append(w)
		tot += w
	if tot == 0:
		for p in ["closeModal", "leaveYard", "backMap", "backShipyard", "c3retreatNo", "rewardNext", "c3continue"]:
			for x in on:
				if x[0] == p:
					return x
		return on[0] if on.size() > 0 else null
	var r := rng.randi() % tot
	for i in on.size():
		if r < ws[i]:
			return on[i]
		r -= ws[i]
	return on[on.size() - 1]


func _bot_loop() -> void:
	var steps := 0
	var sector := 1
	while not _launch_failed and not C.ended and steps < 6000:
		if C.RUN != null:
			sector = int(C.RUN.get("sector", sector))
		if in_battle or C.pending_battle != null:
			# waiting on a battle is not a click
			if not in_battle:
				_on_battle()
			await get_tree().process_frame
			continue
		steps += 1
		var sa: Array = C.screen_acts()
		for x in sa:
			if int(x[2]) == 1:
				seen_n[x[0]] = int(seen_n.get(x[0], 0)) + 1
		var a = _choose(sa)
		if a != null:
			acts_n[a[0]] = int(acts_n.get(a[0], 0)) + 1
		if a == null:
			if bot_fac_error == "":   # an unknown --bot-fac already says why the run stopped
				errors.append("stuck on page %s (modal %s) with no button to press" % [str(C.page.get("kind")), str(C.modal_d.get("kind") if C.modal_d != null else "none")])
			break
		streak = streak + 1 if STAY.has(a[0]) else 0
		C.act(a[0], a[1])
		if steps % 40 == 0:
			await get_tree().process_frame
	if _launch_failed:
		return   # the setup or capture already scheduled run_over
	if _bot_capture > 0:
		errors.append("run ended before battle %d could be captured" % _bot_capture)
	if not C.ended and steps >= 6000:
		errors.append("no end after 6000 clicks (page %s)" % str(C.page.get("kind")))
	var won := false
	var pd: Dictionary = C.page.get("data", {}) if C.page.get("data") is Dictionary else {}
	if pd.has("victory"):
		won = bool(pd["victory"])
	run_over.emit({"result": "win" if won else ("loss" if C.ended else "unfinished"), "sector": sector, "battles": battles, "clicks": steps, "errors": errors, "log": log_b, "pressed": acts_n, "offered": seen_n, "game_s": Time.get_ticks_msec() / 1000.0 - t0})
