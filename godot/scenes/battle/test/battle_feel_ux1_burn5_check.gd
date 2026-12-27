extends SceneTree
# Issue 4554: nine battle-feel and first-15-minute faults.
#   1  a ship that catches fire shows the fire once, whichever of the rules' two names the event uses
#   2  an area blast goes off before the ships it caught take their hits
#   3a a cruiser or bigger that dies with no kill cut-in holds the turn until it has come apart; a small hull does not
#   3b the end banner and the top bar wait for a lost station's last blast and a settle beat, with or without ships left
#   4  one press plays one sound: none for a refused order, none for the result strip that moves on by itself
#   5  an area blast is heard in its own faction's explosion
#   6  a card goes when its action is done, and one nobody clicked gives way when the turn passes to another ship: after an
#      enemy, straight from one of your ships to the next, and in Classic. Looking round the fleet leaves it up
#   7  a Chorus or Eclipse fleet is told about regrowth or RISES, never about a shield bar it does not have
#   8  the first sector flagship fight says what wins it and that there is no retreat
#   9  the retreat prompt names exactly what the Hunter clock will gain, and H, C and X say why when they refuse
#   10 every changed card and the longest retreat prompt fit at four window sizes and three UI scales
#   11 issue 4568: the objective hover says which losses only force a retreat, and that a flagship fight has no retreat
#   12 issue 4568: an Eclipse hull's card says the highest-CP ship to fall is the one that comes back
#   13 issues 4568 and 4799: the boss warning pill names the Command and what it does, its hover says the whole effect, and no
#      banner or toast repeats it, at every window size and UI scale
# Items 2, 4, 5, 6 and 9 run on a bare battle with the real rules. Prints one PASS or FAIL line for each item.
# Run: godot --headless --path godot --script res://scenes/battle/test/battle_feel_ux1_burn5_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const Battle := preload("res://scenes/battle/battle.gd")
const Hud := preload("res://ui/battle/hud.gd")
const Sfx := preload("res://audio/sfx.gd")
const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const SV := preload("res://render/ship_view.gd")
const STATUS := preload("res://fx/fx_status_tick.gd")
const LOOK := preload("res://world/board_look.gd")
const PlayLog := preload("res://scenes/battle/play_log.gd")
const Campaign := preload("res://campaign/campaign.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const FactionIds := preload("res://rules/faction_ids.gd")
const FAST := 4.0            # the timed items play at four times speed
const LAST_STATION_BLAST := 0.44   # fx_death.gd station_fall: 0.22 s between its three blasts
const SETTLE := 1.15         # written out here, so shortening the game's own beat fails


# Every sound the battle asks for, before the mixer's own gaps and voice limits can hide a double.
class Heard extends Sfx:
	var asked: Array = []

	func play(cue: String, o := {}) -> void:
		asked.append([cue, o])


# The real battle, rules and orders with no board, hulls or effects.
class Bare extends Battle:
	var live := false   # plays each batch's events as the game does
	var taping := false
	var tape: Array = []

	func _ready() -> void:
		set_process(false)

	func _refresh_ui() -> void:
		pass

	func _overlay() -> void:
		pass

	func _clear_overlay() -> void:
		pass

	func _frame_planning() -> void:
		pass

	func _save_opts() -> void:
		pass   # the real save writes the player's profile

	func _flash(_p: Vector3, _size: float, _col: Color, _dur := 0.35, _delay := 0.0, _light := true) -> void:
		pass   # no light layer here

	func _sync(view: Dictionary) -> void:
		V = view
		_index_view()

	func _play_batch(bt: Dictionary) -> void:
		if taping or live or (bt["events"] as Array).is_empty():
			await super._play_batch(bt)
		else:
			await get_tree().process_frame

	func _play_event(e: Dictionary, batch_view := {}, breaking_hit := false) -> void:
		if taping:
			tape.append(e)
		else:
			await super._play_event(e, batch_view, breaking_hit)

	func _play_fire(e: Dictionary, grp: Array) -> void:
		if taping:
			tape.append(e)
			tape.append_array(grp)
		else:
			await super._play_fire(e, grp)


# The bare battle with the tip cards on. The game asks for a card each time it redraws the HUD.
class Lesson extends Bare:
	func _refresh_ui() -> void:
		if not thinking:
			_tutorial()


class LitFx extends FX:
	var lights: Array = []
	var lit_at: Array = []   # [life, effect time]

	func light(p: Vector3, t: float, life: float, peak: float, col: Color, shape := 0, reach := 0.0, booked := false,
			blast_shadow := false, specular := -1.0, ssil_blast := false) -> Array:
		lights.append([life, shape, peak])
		lit_at.append([life, t])
		return super(p, t, life, peak, col, shape, reach, booked, blast_shadow, specular, ssil_blast)


# The real battle over real effects and box hulls.
class Staged extends Battle:
	func _ready() -> void:
		set_process(false)

	func _refresh_ui() -> void:
		pass

	func _save_opts() -> void:
		pass

	func _float(_id, _text: String, _col: Color, _dy := 0.0) -> void:
		pass


class StageHud extends CanvasLayer:
	var banners: Array = []   # [text, effect time]
	var fx
	var tipcard

	func letterbox(_on: bool) -> void:
		pass

	func remove_plate(_id: String) -> void:
		pass

	func set_panel(_info: Dictionary) -> void:
		pass

	func set_target(_info: Dictionary) -> void:
		pass

	func toggle_log() -> void:
		pass

	func banner(text: String, _col := Color.WHITE, _dur := 0.9) -> void:
		if text != "":
			banners.append([text, float(fx.now)])


class StageDeathAudio extends Node:
	var deaths: Array = []
	var fx

	func watch(_id: String, _pos: Vector3) -> void:
		pass


class EndApi:
	var phase := "over"
	var version := 1
	var outcome := "loss"

	func battle_result() -> String:
		return outcome


class Stepper extends Node:
	var fx
	var worst := 0.0   # the longest frame: a busy PC may overshoot an upper limit by this much and no more

	func _process(delta: float) -> void:
		worst = maxf(worst, delta)
		fx.step(delta)


class TipHud extends CanvasLayer:
	var tipcard: PanelContainer
	var shown: Array = []   # [id, title, body]

	func show_tipcard(id: String, title: String, body: String) -> void:
		shown.append([id, title, body])
		tipcard = PanelContainer.new()

	func hide_tipcard() -> void:
		if tipcard != null:
			tipcard.free()
		tipcard = null


class TipApi:
	var version := 1
	var phase := "player"
	var n := 1

	func teaching_info() -> Dictionary:
		return {"battle": n, "event": null, "arrived": false}

	func can_command() -> bool:
		return false

	func unit(id: String) -> Dictionary:
		return {"id": id, "weapons": []}

	func can_fire(_id: String, _wi: int, _target: String) -> bool:
		return false

	func ui_info(_id: String) -> Dictionary:
		return {"weapons": [], "ram": null}

	func reach(_id: String) -> Array:
		return []


class Teach extends Battle:
	var red := 1

	func _ready() -> void:
		set_process(false)

	func _refresh_ui() -> void:
		_tutorial()

	func _clear_overlay() -> void:
		pass

	func _frame_planning() -> void:
		pass

	func _save_opts() -> void:
		pass

	func _red_ring_guns() -> int:
		return red


class Host extends Node:   # stands where main.gd stands: it holds the run's campaign
	var campaign: Node


class RunHost extends Node:   # campaign_host.gd's place
	var C


var failures := 0
var faults: Array[String] = []
var tables := API.TableCache.new()
var item_ms := Time.get_ticks_msec()
var cards := {}   # tip id -> [title, body], as items 7 and 8 saw them
var retreat_line := ""


func _init() -> void:
	GUARD.arm(self, "battle_feel_ux1_burn5_check")
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	if not ok:
		faults.append(what)


func _item(id: String, what: String) -> void:
	var secs := (Time.get_ticks_msec() - item_ms) / 1000.0
	if faults.is_empty():
		print("PASS %s: %s [%.1f s]" % [id, what, secs])
	else:
		failures += 1
		printerr("FAIL %s: %s (%d faults; first: %s)" % [id, what, faults.size(), "; ".join(faults.slice(0, 3))])
	faults.clear()
	item_ms = Time.get_ticks_msec()


func _run() -> void:
	LOOK.set_look("cine", false)
	await _fire_catch()
	await _big_death_hold()
	await _station_hold()
	var b := _bare("s1")
	await _blast_order(b)
	_blast_voice(b)
	await _one_press_one_sound(b)
	await _taught_cards()
	_no_shield_fleets()
	_flagship_card()
	_retreat_price(b)
	_refused_keys(b)
	await _fits(b)
	_objective_costs(b)
	_archive_words()
	await _boss_warning(b)
	b.sfx.free()
	b.get_parent().free()
	print("battle feel ux1 burn5 check: ", "PASS" if failures == 0 else "FAIL (%d)" % failures)
	quit(1 if failures else 0)


# ---------------------------------------------------------------- the battle over real effects

func _stage(fx: Node = null, quality := "low") -> Staged:
	var b := Staged.new()
	root.add_child(b)
	b.cine = "off"
	b.cam = Battle.CamRig.new()
	b.board = Battle.Board.new()
	b.hud = StageHud.new()
	b.death_audio = StageDeathAudio.new()
	b.sfx = Heard.new()
	b.gfx = fx if fx != null else FX.new()
	b.hud.fx = b.gfx
	for part: Node in [b.cam, b.board, b.hud, b.death_audio, b.sfx, b.gfx]:
		b.add_child(part)
	b.gfx.manual = true
	b.gfx.setup({"quality": quality})
	b.gfx.defer_initial_cuts = true   # the hulls that die ask for their own cuts below
	return b


func _hull(b: Staged, id: String, faction: String, cls: String, dims: Vector3) -> Object:
	var sv := SV.new()
	b.add_child(sv)
	sv.set_process(false)
	sv.ring = MeshInstance3D.new()
	sv.add_child(sv.ring)
	sv.L = dims.x
	var box := BoxMesh.new()
	box.size = dims
	box.subdivide_width = 11
	box.subdivide_height = 2
	box.subdivide_depth = 3
	var mi := MeshInstance3D.new()
	mi.mesh = box
	sv.add_child(mi)
	b.gfx.add_ship(id, sv, {"faction": faction, "cls": cls, "size": 0.76, "meshes": [mi]})
	b.views[id] = sv
	b.VU[id] = {"id": id, "name": id, "side": "enemy", "fac": faction, "size": 0.76, "cls": cls, "flagship": false, "dead": false}
	b.disp[id] = {"hp": 20.0, "shp": 0.0}
	return b.gfx.ship(id)


# ---------------------------------------------------------------- 1

func _plumes(b: Staged) -> int:
	return b.find_children("*", "MeshInstance3D", true, false).filter(func(m: Node) -> bool:
		return m.visible and ["combat_vfx_asset", "pic_key", "lw_kind"].any(func(k: String) -> bool:
			return str(m.get_meta(k, "")).contains("heavy_hit_breach_plume"))).size()


func _fire_catch() -> void:
	var fx := LitFx.new()
	var b := _stage(fx, "high")   # Low draws no smoke cards
	var hull = _hull(b, "a", "sunward", "Cruiser", Vector3(12, 3, 4))
	fx.dstate["hit_logging"] = true
	# the rules' own order for a ship that catches fire: the callout, then the status
	fx.dstate["hit_log"] = []
	await b._play_batch({"events": [{"t": "burning", "unit": "a"}, {"t": "status_apply", "unit": "a", "kind": "fire", "turns": 2, "value": 6.0}],
		"view": {"units": []}})
	var lit: Array = fx.dstate["hit_log"].filter(func(x): return x.get("what") == "status_apply")
	_check(lit.size() == 1 and str(lit[0]["fam"]) in ["fire", "burning"], "a ship that catches fire shows it once (%s)" % [lit])
	# each name on its own shows the same fire
	var looks := []
	for named: String in ["burning", "fire"]:
		fx.step(3.0)
		fx.lights.clear()
		var plumes := _plumes(b)
		STATUS.status_apply_cue(fx, hull, named)
		fx.step(0.1)
		looks.append([fx.lights.duplicate(true), _plumes(b) - plumes])
	_check(looks[0] == looks[1] and not looks[0][0].is_empty() and looks[0][1] > 0, "'fire' and 'burning' look the same (%s)" % [looks])
	var glass = _hull(b, "g", "glasswrights", "Cruiser", Vector3(12, 3, 4))
	fx.step(3.0)
	var before := _plumes(b)
	STATUS.status_apply_cue(fx, glass, "burning")
	fx.step(0.1)
	_check(_plumes(b) == before, "a Glasswright hull burns with no smoke plume")
	b._gen += 1
	b.free()
	_item("1", "a ship that catches fire shows the fire")


# ---------------------------------------------------------------- 3a

func _death(id: String) -> Dictionary:
	return {"events": [{"t": "death", "unit": id, "cause": "blast", "by": null, "weapon": ""}], "view": {"units": []}}


func _big_death_hold() -> void:
	Engine.time_scale = FAST
	var b := _stage()
	b.PACE = {"aiEnd": 0.0}
	var fx = b.gfx
	var stepper := Stepper.new()
	stepper.fx = fx
	b.add_child(stepper)
	var fleet := [["capital", "Battleship", Vector3(24, 5, 6)], ["cruiser", "Cruiser", Vector3(12, 3, 4)],
		["escort", "Frigate", Vector3(4, 1.2, 1.4)], ["hurried", "Battleship", Vector3(24, 5, 6)]]
	for case: Array in fleet:   # every cut is made at once, on the workers
		DEATH.precompute(fx, _hull(b, case[0], "sunward", case[1], case[2]))
		b.views[case[0]].position.x = 200.0 * b.views.size()
	for case: Array in fleet:
		while not DEATH.finish_precompute(fx, fx.ship(case[0])):
			await process_frame
		fx.finish_death_pieces_now(fx.ship(case[0]), fx.ship(case[0]).get_meta("cut_job", {}))
	for case: Array in fleet:
		var id := str(case[0])
		var s = fx.ship(id)
		var start: float = fx.now
		stepper.worst = 0.0
		var done := [-1.0, false]   # effect time the turn went on, and whether the hull was still whole
		var play := func() -> void:
			await b._play_batch(_death(id))
			done[0] = fx.now
			done[1] = bool(s.death_core_pending)
		play.call()
		var limit := Time.get_ticks_msec() + 20000
		while float(done[0]) < 0.0 and Time.get_ticks_msec() < limit:
			if case[0] == "hurried" and fx.now > start + 0.3:
				b.skip = true
			await process_frame
		var held: float = float(done[0]) - start
		var broke: float = float(fx.death_core_at(id)) - start
		var late: float = 0.1 + 2.0 * stepper.worst
		match id:
			"escort":
				var story = s.get_meta("death_timeline", null)
				_check(story != null, "the small hull plays its death")
				var brisk: float = 0.6 * float(story.end) if story != null else 0.0   # its old beat
				_check(done[0] > 0.0 and held < brisk + late, "a small hull stays brisk (%.2f s, wanted %.2f)" % [held, brisk])
			"hurried": _check(done[0] > 0.0 and held < broke - 0.5 + late, "a hurry ends the hold (%.2f s, breaks at %.2f s)" % [held, broke])
			_: _check(done[0] > 0.0 and not bool(done[1]) and held >= broke and held < broke + 0.3 + late,
				"a %s holds until it breaks up (%.2f s, breaks at %.2f s)" % [case[0], held, broke])
	b._gen += 1
	b.free()
	Engine.time_scale = 1.0
	_item("3a", "a big ship's death holds the turn through its breakup")


# ---------------------------------------------------------------- 3b

func _station_hold() -> void:
	Engine.time_scale = FAST
	for case: Array in [["loss", "Defeat"], ["retreat", "Withdrawal"]]:
		var b := _stage(LitFx.new())
		var station := MeshInstance3D.new()
		station.mesh = BoxMesh.new()
		station.mesh.material = StandardMaterial3D.new()   # a surface with no finish throws no blast
		station.set_meta("board_station", true)
		if b.board.props == null:
			b.board.props = Node3D.new()
			b.board.add_child(b.board.props)
		b.board.props.add_child(station)
		var stepper := Stepper.new()
		stepper.fx = b.gfx
		b.add_child(stepper)
		b.api = EndApi.new()
		b.api.outcome = case[0]
		b.V = {"round": 4, "units": [{"id": "p", "side": "player", "fac": "sunward", "dead": case[0] == "loss"}], "endCause": "station_lost",
			"obj": {"type": "defend", "hex": {"q": 0, "r": 0}, "hp": 0, "hpMax": 60, "rounds": 6}}
		var start: float = b.gfx.now
		b._end_flow()
		# the blasts as fx_death.gd station_fall staged them: each lights its own site for 0.20 s
		var blasts: Array = b.gfx.lit_at.filter(func(x): return is_equal_approx(x[0], 0.20)).map(func(x): return float(x[1]) - start)
		var last_blast: float = blasts.max() if blasts.size() == 3 else -1.0
		var bar_waits := true
		var limit := Time.get_ticks_msec() + 20000
		while b.hud.banners.is_empty() and Time.get_ticks_msec() < limit:
			bar_waits = bar_waits and b._last_beat_playing()
			await process_frame
		var at: float = float(b.hud.banners[0][1]) - start if not b.hud.banners.is_empty() else -1.0
		_check(station.has_meta("fx_station_fallen") and not b.hud.banners.is_empty() and b.hud.banners[0][0] == case[1]
			and at >= last_blast + SETTLE and at < last_blast + SETTLE + 0.1 + 2.0 * stepper.worst and is_equal_approx(last_blast, LAST_STATION_BLAST),
			"the %s banner comes %.2f s after the station falls, its last blast at %.2f s (wanted %.2f)" % [case[1], at, last_blast, LAST_STATION_BLAST + SETTLE])
		_check(bar_waits and not b._last_beat_playing(), "the top bar says Battle over with the %s banner, never before" % case[1])
		b._gen += 1   # leaves the battle, so its end stops here
		await create_timer(1.3, false).timeout
		b.free()
	Engine.time_scale = 1.0
	_item("3b", "the end banner waits for the station's last blast")


# ---------------------------------------------------------------- the bare battle

func _bare(scenario: Variant, kind: GDScript = Bare) -> Bare:
	var host := Host.new()
	root.add_child(host)
	var b: Bare = kind.new()
	b.api = API.new()
	var err: String = b.api.load_rules(API.TABLES_PATH, tables)
	if err != "":
		printerr("FAIL: ", err)
		quit(1)
	b.api.structured_events = true
	b.TBL = b._api_tables()
	b.PACE = b.TBL["PACE"]
	b.danger_on = false
	b.hud = Hud.new()
	b.sfx = Heard.new()
	b.board = Battle.Board.new()
	b.cam = Battle.CamRig.new()
	for part: Node in [b.hud, b.board, b.cam]:
		b.add_child(part)
	host.add_child(b)
	b.opening = true   # skips only the camera glide
	_deal(b, scenario)
	return b


# A new fight on the same battle, at its first ship.
func _deal(b: Bare, scenario: Variant) -> void:
	b.api.new_battle_scenario(scenario)
	b.api.R.B["terrain"].clear()
	b.api.take_events()   # the battle's own start is over: the first command has only its own events to play
	b._sync(b.api.view())
	b.plog = PlayLog.new()
	b.sel = ""
	b.up_idx = -1
	b.busy = false
	b._hand_over()
	b.handed_t = -1.0


func _settle(b: Battle) -> void:
	var limit := Time.get_ticks_msec() + 20000
	while Time.get_ticks_msec() < limit and (b.busy or b.thinking or b._threat_busy or not b.batches.is_empty() or not b._threat_inputs.is_empty()):
		await process_frame


# ---------------------------------------------------------------- 2

# Puts `units` round (q, r), one on each neighbouring hex.
func _ring(R, q: int, r: int, units: Array) -> void:
	for i in units.size():
		var d: Array = R.DIRS[i]
		units[i]["q"] = q + int(d[0])
		units[i]["r"] = r + int(d[1])


# The events the real rules send for one area blast.
func _stream(b: Bare, kind: String) -> Array:
	_deal(b, {"station_fire": "s11", "arcs_warm": "s28"}.get(kind, "s1"))
	var R = b.api.R
	var by: Dictionary = R.alive("player")[0]
	var foes: Array = R.caps("enemy")
	var t: Dictionary = foes[0]
	var near: Array = foes.slice(1, 4)
	for u in foes:
		u["hp"] = 400.0
		u["maxHp"] = 400.0
	for i in foes.size():   # out of the way, so only `near` is caught
		foes[i]["q"] = 40 + i * 4
		foes[i]["r"] = 40
	t["q"] = int(by["q"]) + 2 * int(R.DIRS[int(by["facing"])][0])
	t["r"] = int(by["r"]) + 2 * int(R.DIRS[int(by["facing"])][1])
	_ring(R, int(t["q"]), int(t["r"]), near)
	match kind:
		"chain_boom", "pyre_nova":
			by["fx"].merge({"chainBoom": 5, "chainFire": 1, "pyreNova": kind == "pyre_nova"}, true)
			R.killUnit(t, by, false, {})
		"ram_splash":
			by["fx"]["ramSplash"] = 0.5
			# the run in must be clear: the neighbours stand behind the target
			var ahead := int(by["facing"])
			for i in near.size():
				var d: Array = R.DIRS[(ahead + [5, 0, 1][i]) % 6]
				near[i]["q"] = int(t["q"]) + int(d[0])
				near[i]["r"] = int(t["r"]) + int(d[1])
			_check(R.ramUnit(by), "the test ram runs")
		"station_fire":
			_ring(R, int(R.B["obj"]["hex"]["q"]), int(R.B["obj"]["hex"]["r"]), [t] + near)
			R.stationFire([])
		"arcs_warm":
			R.B["tree"] = [{"k": "arcsWarm", "n": 0.5, "key": "test:a"}]
			R.B["volleyMul"] = {"side": "player", "m": 1.0}
			for w in by["weapons"]:
				if str(w["id"]) == "doom":
					w["acc"] = 500
			for wi in by["weapons"].size():
				if str(by["weapons"][wi]["id"]) == "doom" and R.canFire(by, by["weapons"][wi], t):
					R.fireWeapon(by, wi, t)
					break
		"e_spread":   # rules.gd's Spread Pattern lines: a torpedo burst that missed catches the ships beside its target
			var caught := []
			for x in near:
				var w: Dictionary = by["weapons"][0]
				var got: Dictionary = R.applyHit(by, w, x, 14.0, 0, {})
				R.boonFx(x, "e_spread", "", -20)
				caught.append({"unit": x["id"], "hull": got.hull, "shield": got.shield, "absorbed": got.hull <= 0 and got.shield > 0})
			R.emit_structured({"t": "aoe_blast", "kind": "e_spread", "origin": {"q": int(t["q"]), "r": int(t["r"])}, "faction": str(by["fac"]), "targets": caught})
	return b.api.take_events()


func _blast_order(b: Bare) -> void:
	for kind: String in ["chain_boom", "pyre_nova", "ram_splash", "station_fire", "arcs_warm", "e_spread"]:
		var evs := _stream(b, kind)
		var blasts := evs.filter(func(e): return e["t"] == "aoe_blast" and e["kind"] == kind)
		if blasts.size() != 1:
			_check(false, "%s: the rules send one blast (%s)" % [kind, evs.map(func(e): return e["t"])])
			continue
		var blast: Dictionary = blasts[0]
		var caught: Array = blast["targets"].map(func(v): return str(v["unit"]))
		b.tape.clear()
		b.taping = true
		await b._play_batch({"events": evs, "view": b.api.view()})
		b.taping = false
		var at := b.tape.find(blast)
		var played := b.tape.filter(func(e): return e["t"] == "aoe_blast").size()
		# each victim's hit from this blast: its last one in the batch
		var hits_at: Array = caught.map(func(id): return b.tape.rfind(b.tape.filter(func(e): return e["t"] == "hit" and str(e["target"]) == id).back()))
		_check(at >= 0 and played == 1 and not hits_at.is_empty() and hits_at.all(func(i): return i > at),
			"%s goes off at %d (%d times), its hits land at %s" % [kind, at, played, hits_at])
		if kind == "arcs_warm":
			_check(b.tape.slice(0, at).any(func(e): return e["t"] == "hit"), "arcs_warm still waits for the shot that set it off")
		_check(b.tape.filter(func(e): return e["t"] == "hit").size() == evs.filter(func(e): return e["t"] == "hit").size(), "%s: no hit is lost or doubled" % kind)
	_item("2", "an area blast goes off before its victims are hit")


# ---------------------------------------------------------------- 5

func _blast_voice(b: Bare) -> void:
	var catalogue: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://audio/cues.json"))
	var cues: Dictionary = catalogue.get("cues", catalogue)
	for fac: String in ["sunward", "hullbreakers", "glasswrights", "eclipse", "chorus", "meridian"]:
		for kind: String in ["chain_boom", "pyre_nova", "ram_splash", "e_spread", "station_fire"]:
			b.sfx.asked.clear()
			b._event_sfx({"t": "aoe_blast", "kind": kind, "faction": fac})
			var got: Array = b.sfx.asked[0] if b.sfx.asked.size() == 1 else ["", {}]
			_check(str(got[1].get("variant", "")) == fac and cues.get(got[0], {}).get("variants", {}).has(FactionIds.stem(fac)),
				"%s by %s plays its own explosion (%s)" % [kind, fac, b.sfx.asked])
	for plain: Dictionary in [{"t": "aoe_blast", "kind": "ionpulse", "faction": "meridian"}, {"t": "aoe_blast", "kind": "chain_boom"},
			{"t": "aoe_blast", "kind": "chain_boom", "faction": null}]:
		b.sfx.asked.clear()
		b._event_sfx(plain)
		_check(b.sfx.asked.size() == 1 and not b.sfx.asked[0][1].has("variant"), "%s keeps the plain cue (%s)" % [plain, b.sfx.asked])
	_item("5", "a blast is heard in its own faction's explosion")


# ---------------------------------------------------------------- 4

# An ability that acts at once is heard in the ship's own sound. Only one that asks for a hex clicks.
func _ability_voices(b: Bare) -> void:
	b.live = true
	Engine.time_scale = FAST
	for ab: String in b.TBL["ABILITIES"]:
		if ab == "launch":   # wings launch by themselves
			continue
		_deal(b, "s1")
		var R = b.api.R
		var u: Dictionary = b.api.unit(b.sel)
		var foe: Dictionary = R.caps("enemy")[0]
		foe["q"] = int(u["q"]) + 2 * int(R.DIRS[int(u["facing"])][0])
		foe["r"] = int(u["r"]) + 2 * int(R.DIRS[int(u["facing"])][1])
		foe["shMax"] = 40.0
		foe["shp"] = 40.0
		u["ab"] = ab
		u["abCd"] = 0
		u["hp"] = float(u["maxHp"]) * 0.5
		u["weapons"][0]["k"] = "torp"
		u["weapons"][0]["cdLeft"] = 2
		b._sync(b.api.view())
		b.api.version += 1   # the ship was changed behind the rules' back
		var clicks := _press(b, "ability")
		if ab in ["nova", "blink"]:
			_check(clicks == ["ui_click"] and b.mode == ab, "%s asks for a hex with one click (%s)" % [ab, clicks])
			continue
		await _settle(b)
		var heard: Array = b.sfx.asked.map(func(x): return str(x[0]))
		_check(int(_z(b.api.unit(b.sel).get("abCd"))) > 0, "%s was used" % ab)
		_check(heard.size() > 0 and not heard.any(func(c): return c.begins_with("ui_")), "%s is heard in its own sound alone (%s)" % [ab, heard])
	Engine.time_scale = 1.0
	b.live = false
	b._exit_targeting_mode()


static func _z(v: Variant) -> float:
	return float(v) if v != null else 0.0


# The interface sounds one press asks for.
func _press(b: Bare, name: String, arg = null) -> Array:
	b.sfx.asked.clear()
	b._on_action(name, arg)
	return b.sfx.asked.map(func(x): return x[0]).filter(func(c): return str(c).begins_with("ui_"))


func _one_press_one_sound(b: Bare) -> void:
	_deal(b, "s1")
	var other: String = b._ready_ships()[1]
	for step: Array in [["pick", other, "ui_select"], ["next", null, "ui_select"], ["arm", 0, "ui_click"], ["arm", 0, "ui_click"],
			["rotr", null, ""], ["undo", null, "ui_cancel"], ["rotr", null, ""], ["cancel", null, "ui_cancel"], ["threat", null, "ui_click"]]:
		var got := _press(b, step[0], step[1])
		_check(got.size() == 1 and (step[2] == "" or got[0] == step[2]), "%s plays one sound (%s)" % [step[0], got])
	# orders that sound where they act
	_check(_press(b, "command") == ["ui_click"], "the first Command press clicks once")
	_check(_press(b, "command").is_empty(), "the given Command has only its own call")
	await _settle(b)
	_check(_press(b, "brace").is_empty(), "Brace has only its own lock")
	await _settle(b)
	await _ability_voices(b)
	# refused: a word on screen, no click
	_deal(b, "s1")
	b.can_retreat = false
	for refused: String in ["ram", "ability", "undo", "retreat", "role"]:
		var got := _press(b, refused)
		_check(got.is_empty(), "a refused %s does not click (%s)" % [refused, got])
	b.busy = true
	for refused: String in ["rotl", "rotr", "confirm", "brace", "ram", "ability"]:
		var got := _press(b, refused)
		_check(got.is_empty(), "%s while a turn plays does not click (%s)" % [refused, got])
	b.busy = false
	# the result strip moves on by itself, and a pressed Continue still clicks
	b.hud.show_end("Victory", "The line holds.", true, true, "Continue to battle rewards")
	b.sfx.asked.clear()
	await b._continue_when_read(b._gen, 0.001)
	_check(not b.sfx.asked.any(func(x): return x[0] == "ui_click"), "the strip that moves on by itself does not click (%s)" % [b.sfx.asked])
	b.hud.hide_end()
	_check(_press(b, "continue") == ["ui_click"], "a pressed Continue clicks once")
	_item("4", "one press plays one sound")


# ---------------------------------------------------------------- 6, 7 and 8

func _teach(fac: String, shields: float, n := 1) -> Teach:
	var b := Teach.new()
	b.hud = TipHud.new()
	b.sfx = Heard.new()
	b.plog = PlayLog.new()
	b.api = TipApi.new()
	b.api.n = n
	b.TBL = {"FAC_GATES": tables_json()["FAC_GATES"]}
	b.tips_off = false
	b.V = {"round": 1, "obj": {"type": "rout"}, "units": []}
	for id: String in ["p1", "p2", "p3", "p4", "e1"]:
		b.V.units.append({"id": id, "side": "enemy" if id == "e1" else "player", "fac": "meridian" if id == "e1" else fac, "dead": false,
			"squadron": false, "activated": false, "active": false, "shMax": shields, "weapons": []})
	for u in b.V.units:
		b.VU[u["id"]] = u
	return b


var _json := {}


func tables_json() -> Dictionary:
	if _json.is_empty():
		_json = JSON.parse_string(FileAccess.get_file_as_string("res://rules/data/tables.json"))["tables"]
	return _json


# The turn passes to `id` as it does in the game: an enemy's own event, or the hand-over of your next ship, which has none.
func _turn(b: Teach, id: String) -> void:
	if id == "e1":
		b._tip_completed({"t": "activation", "side": "enemy", "unit": id})
	else:
		b.select(id, "auto")
	b._tutorial()


func _drop(b: Teach) -> void:
	b.hud.hide_tipcard()
	b.hud.free()
	b.sfx.free()
	b.free()


func _taught_cards() -> void:
	# the player does what each card says and never clicks Got it
	var b := _teach("sunward", 20.0)
	_turn(b, "p1")
	_check(b.tip_current == "select", "Battle 1 opens on the move card (%s)" % b.tip_current)
	b._tip_completed({"t": "move", "unit": "p1"})
	_check(b.hud.tipcard == null and b.tip_current == "" and b.tips.has("select"), "a finished move closes the move card and learns it")
	_turn(b, "p2")
	_check(b.tip_current == "target", "Firing comes next (%s)" % b.tip_current)
	b._tip_completed({"t": "fire", "unit": "p2"})
	_check(b.hud.tipcard == null and b.tips.has("target"), "the shot closes the Firing card and learns it")
	_drop(b)
	# the player does none of it and never clicks: every Battle 1 card still gets its turn
	b = _teach("sunward", 20.0)
	_turn(b, "p1")
	b._tutorial()
	_turn(b, "e1")
	b.tip_shot = true
	b.tip_enemy_done = true
	for id: String in ["p2", "p3", "p4"]:
		_turn(b, id)
		var up := b.tip_current
		b._tutorial()
		_check(b.tip_current == up, "a card stays for the whole of its own turn (%s, %s)" % [up, b.tip_current])
	var ids: Array = b.hud.shown.map(func(x): return x[0])
	for want: String in ["select", "target", "fired", "move"]:
		_check(ids.count(want) == 1, "the %s card shows once with nothing clicked (%s)" % [want, ids])
	_check(not b.tips.has("select"), "a card nobody clicked or acted on is not marked learned")
	_drop(b)
	await _turns_with_no_enemy()
	_item("6", "a taught card closes itself and never blocks the next")


# Three of your ships and no enemy left to act, on the real rules. Three cards are due: Flagship fight, Moving and facing,
# Shields and hull. None of them is ever clicked.
func _lesson(classic := false) -> Lesson:
	var sc: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://rules/test/scenarios.json"))["s1"]
	sc["alt"] = not classic
	var b: Lesson = _bare(sc, Lesson)
	b.live = true
	b.tips_off = false
	b.tips = {"target": true, "fired": true}
	b.tip_enemy_done = true
	b.boss_fight = true
	b.opening = false
	b.hud.hide_tipcard()
	b.tip_pending = ""
	b.tip_current = ""
	b.tip_shown_slots.clear()
	b.tip_dismissed.clear()
	_deal(b, sc)
	for u in b.api.R.alive("enemy"):
		u["activated"] = true
	b._sync(b.api.view())
	return b


func _done_with(b: Bare) -> void:
	b.sfx.free()
	b.get_parent().free()


func _turns_with_no_enemy() -> void:
	Engine.time_scale = FAST
	# two ships in a row pass, then the third turns
	var b := _lesson()
	var ships: Array = b._ready_ships()
	_check(ships.size() == 3 and b.sel == ships[0] and b.tip_current == "flagship", "the first ship opens on the Flagship card (%s, %s)" % [ships, b.tip_current])
	for up: Array in [[ships[1], "select"], [ships[2], "move"]]:
		b._on_action("end", null)
		await _settle(b)
		_check(b.sel == up[0] and b.tip_current == up[1] and b.hud.tipcard != null, "the next ship in a row gets the next card (wanted %s, %s is up with %s)" % [up, b.sel, b.tip_current])
	b._cmd(func(): return b.api.rotate(ships[2], 1))
	await _settle(b)
	_check(b._active_id() == ships[2] and b.tip_current == "move", "a card stays while its own ship acts (%s)" % b.tip_current)
	_done_with(b)
	# looking round the fleet passes no turn
	b = _lesson()
	for look: Array in [["next", null], ["pick", ships[2]], ["pick", ships[0]], ["pick", ships[1]]]:
		b._on_action(look[0], look[1])
		_check(b.tip_current == "flagship", "a look at another ship leaves the card up (%s, %s)" % [look, b.tip_current])
	_check(b._cmd(func(): return b.api.command()), "the test Command is given")
	await _settle(b)
	_check(b.sel == ships[1] and b.tip_current == "flagship", "nor does a Command given from there (%s up, %s)" % [b.sel, b.tip_current])
	b._cmd(func(): return b.api.rotate(ships[1], 1))   # a turn is also what Moving and facing teaches, so that card is done
	await _settle(b)
	_check(b.tip_current == "move", "the card gives way once that other ship acts (%s)" % b.tip_current)
	_done_with(b)
	# the next ship is picked in the fleet list while the last one's Brace still plays, so nothing hands it over
	b = _lesson()
	b._order("brace")
	b._on_action("pick", ships[1])
	_check(b.busy and b.tip_current == "flagship", "the card stays while the Brace plays (%s)" % b.tip_current)
	await _settle(b)
	_check(b.sel == ships[1] and b.tip_current == "move", "a ship picked early gets its card too (%s up, %s)" % [b.sel, b.tip_current])
	_done_with(b)
	# the same while the round's last order plays: the ship picked opens the next round with a new card
	b = _lesson()
	for id: String in ships.slice(1):
		b.api.unit(id)["activated"] = true
	b._sync(b.api.view())
	b._order("brace")
	b._on_action("pick", ships[1])
	await _settle(b)
	_check(int(b.V["round"]) == 2 and b.sel == ships[1] and b.tip_current == "move" and b.tip_slot == "2:player:" + ships[1],
		"a ship picked early for the next round gets its card (round %s, %s up, %s in %s)" % [b.V["round"], b.sel, b.tip_current, b.tip_slot])
	_done_with(b)
	# Classic: your ships act in any order and the rules name no turns, so the turn is the ship you pick
	b = _lesson(true)
	_check(b._classic() and b.tip_current == "flagship", "Classic opens on the Flagship card (%s)" % b.tip_current)
	for step: Array in [[ships[1], "select"], [ships[0], "select"], [ships[2], "move"]]:   # the first ship has had its card this round
		b._on_action("pick", step[0])
		_check(b.tip_current == step[1], "Classic: picking %s shows %s (%s)" % [step[0], step[1], b.tip_current])
	b._cmd(func(): return b.api.rotate(ships[2], 1))
	await _settle(b)
	_check(b.tip_current == "move", "Classic: a card stays while its own ship acts (%s)" % b.tip_current)
	_done_with(b)
	Engine.time_scale = 1.0


# The card a fleet gets where the shield card stands, after an enemy has fired.
func _shield_card(fac: String, shields: float) -> Array:
	var b := _teach(fac, shields)
	b.tips = {"select": true, "target": true, "fired": true}
	b.tip_enemy_done = true
	_turn(b, "p1")
	var got: Array = b.hud.shown.back() if not b.hud.shown.is_empty() else ["", "", ""]
	_drop(b)
	return got


func _no_shield_fleets() -> void:
	for id in tables_json()["HULLS"]:
		var h: Dictionary = tables_json()["HULLS"][id]
		if h.get("fac") in ["chorus", "eclipse"]:
			_check(int(h.get("sh", 0)) == 0, "%s has no shields in the rules, as its card says" % id)
	for case: Array in [["chorus", "Regrowth", "regrows"], ["eclipse", "Rising hulls", "RISES"]]:
		var got := _shield_card(case[0], 0.0)
		cards[case[0]] = got
		_check(got[1] == case[1] and str(got[2]).contains("no shields") and str(got[2]).contains(case[2]) and not str(got[2]).contains("bar"),
			"a %s fleet reads the truth (%s)" % [case[0], got])
	for case: Array in [["sunward", 20.0], ["glasswrights", 18.0], ["eclipse", 12.0]]:   # the last: a fleet with one shielded hull in it
		var got := _shield_card(case[0], case[1])
		_check(got[1] == "Shields and hull" and str(got[2]).contains("blue bar"), "a %s fleet with shields reads the shield card (%s)" % [case[0], got])
	_item("7", "fleets with no shields are told what they have")


func _flagship_card() -> void:
	var b := _teach("sunward", 20.0, 6)
	b.tips = {"select": true, "target": true, "fired": true, "move": true, "threat": true, "objective": true}   # a Relay taught this already
	b.boss_fight = true
	_turn(b, "p1")
	var got: Array = b.hud.shown.back() if not b.hud.shown.is_empty() else ["", "", ""]
	cards["flagship"] = got
	var said := str(got[2])
	_check(got[0] == "flagship" and said.contains("enemy flagship") and said.contains("escorts break") and said.contains("cannot retreat"),
		"the first flagship fight says what wins it (%s)" % [got])
	b._tip_dismiss("got_it")
	_turn(b, "p2")
	_check(b.hud.shown.filter(func(x): return x[0] == "flagship").size() == 1, "it is said once")
	_drop(b)
	b = _teach("sunward", 20.0, 6)
	b.boss_fight = true
	_turn(b, "p1")
	_check(b.tip_current == "flagship", "it comes before any other card still waiting (%s)" % b.tip_current)
	_drop(b)
	b = _teach("sunward", 20.0, 2)
	b.tips = {"select": true, "target": true, "fired": true, "move": true, "threat": true}
	b.V["obj"] = {"type": "hold"}
	_turn(b, "p1")
	_check(b.tip_current == "objective", "an ordinary Relay keeps the Objectives card (%s)" % b.tip_current)
	_drop(b)
	_item("8", "the first flagship fight has its own card")


# ---------------------------------------------------------------- 9

func _retreat_price(b: Bare) -> void:
	_deal(b, "s1")
	var C = Campaign.new()
	_check(C.load_tables() == "", "the campaign tables load")
	C.seed_rng(4554)
	C.newRun("vex", "sunward", {}, false)
	var run_host := RunHost.new()
	run_host.C = C
	b.add_child(run_host)
	(b.get_parent() as Host).campaign = run_host
	b.can_retreat = true
	b.in_campaign = true
	var N: Dictionary = C.hunterActive()
	var seen := {}
	for case: Array in [["a quiet clock", 0.0, 0, false], ["a clock about to fill", float(C.HUNTER_CLOCK) - 1.0, 0, false],
			["a full clock, already met", float(C.HUNTER_CLOCK), 1, false], ["a full clock after a sector jump", float(C.HUNTER_CLOCK), 0, false],
			["a dead Hunter", 2.0, 0, true]]:
		C.RUN["hunterClock"] = case[1]
		C.RUN["hunterStrike"] = false
		N["met"] = case[2]
		N["dead"] = case[3]
		b.hud.hide_menu()
		b._on_action("retreat", null)
		var said := _menu_body(b)
		# what a retreat really does (campaign.gd finishBattle)
		var before: float = C.hunterClockGet()
		C.hunterClockAdd(1)
		var gain: float = C.hunterClockGet() - before
		var strike := bool(C.RUN.get("hunterStrike", false))
		var words := "clock moves +%s" % [str(int(gain)) if is_equal_approx(gain, roundf(gain)) else str(gain)]
		_check(said.contains("10% of its maximum hull") and said.contains(words) == (gain > 0.0) and said.contains("Hunter clock") == (gain > 0.0)
			and said.contains("Hunter strike") == strike, "%s: the prompt says what happens (gain %s, strike %s: '%s')" % [case[0], gain, strike, said])
		seen["%s %s" % [gain > 0.0, strike]] = true
		if said.length() > retreat_line.length():
			retreat_line = said
	_check(seen.size() == 4, "the cases cover a gain, a strike, both and neither (%s)" % [seen.keys()])
	(b.get_parent() as Host).campaign = null
	b.hud.hide_menu()
	b._on_action("retreat", null)
	_check(b.hud.menu != null and not _menu_body(b).contains("Hunter"), "a fight outside a run names no Hunter")
	b.hud.hide_menu()
	(b.get_parent() as Host).campaign = run_host
	N["dead"] = false
	N["met"] = 0
	C.RUN["hunterStrike"] = false
	C.RUN["hunterClock"] = float(C.HUNTER_CLOCK) - 1.0


func _menu_body(b: Bare) -> String:
	if b.hud.menu == null:
		return ""
	var body: Array = b.hud.menu.find_children("*", "RichTextLabel", true, false)
	return (body[0] as RichTextLabel).get_parsed_text() if not body.is_empty() else ""


func _toast_of(b: Bare, key: int) -> String:
	b.hud.toast("")
	b._on_key(key)
	return b.hud.toast_lbl.text


func _refused_keys(b: Bare) -> void:
	_deal(b, "s1")
	var own: Dictionary = b.VU[b.sel]
	var R = b.api.R
	_check(_toast_of(b, KEY_X).contains("enemy dead ahead") and b.mode == "", "X with nobody ahead says so (%s)" % b.hud.toast_lbl.text)
	own["fired"] = true
	own["moveLeft"] = 0
	_check(_toast_of(b, KEY_X).contains("after firing"), "X after firing says so (%s)" % b.hud.toast_lbl.text)
	own["fired"] = false
	_check(_toast_of(b, KEY_X).contains("No movement"), "X with no movement left says so (%s)" % b.hud.toast_lbl.text)
	own["ab"] = null
	_check(_toast_of(b, KEY_H).contains("no ability"), "H on a ship with no ability says so (%s)" % b.hud.toast_lbl.text)
	own["ab"] = "focus"
	own["abCd"] = 2
	_check(_toast_of(b, KEY_H).contains("in 2 rounds"), "H on cooldown says how long (%s)" % b.hud.toast_lbl.text)
	R.B["cmdUsed"] = true
	var spent: bool = not b.api.can_command()
	_check(spent and _toast_of(b, KEY_C).contains("Command"), "C with the Command spent says so (%s)" % b.hud.toast_lbl.text)
	b.busy = true
	for key: int in [KEY_X, KEY_H, KEY_C]:
		_check(_toast_of(b, key) == "", "%s stays quiet while a turn plays (%s)" % [OS.get_keycode_string(key), b.hud.toast_lbl.text])
	b.busy = false
	_item("9", "the retreat prompt is honest and refused keys say why")


# ---------------------------------------------------------------- 10

func _spill(box: Control, screen: Vector2) -> String:
	if not Rect2(Vector2.ZERO, screen).grow(1.0).encloses(box.get_global_rect()):
		return "%s leaves the screen %s" % [box.get_global_rect(), screen]
	var inside := box.get_global_rect().grow(1.0)
	var parts: Array = box.find_children("*", "Control", true, false).filter(func(c: Node) -> bool:
		return c.is_visible_in_tree() and (c is Label or c is RichTextLabel or c is Button))
	if parts.size() < 4:   # a title, the words and two buttons
		return "only %d parts drawn" % parts.size()
	for c: Control in parts:
		var r := c.get_global_rect()
		if not inside.encloses(r):
			return "%s leaves its box" % c
		if c is Label and (c.get_visible_line_count() < c.get_line_count() or c.get_minimum_size().x > c.size.x + 1.0):
			return "'%s' is clipped" % c.text
		if c is RichTextLabel and (c.get_content_height() > c.size.y + 1.0 or c.get_content_width() > c.size.x + 1.0):
			return "'%s' is clipped" % c.get_parsed_text()
		if c is Button and (c.get_combined_minimum_size().x > c.size.x + 1.0 or c.get_theme_font("font").get_string_size(c.text, HORIZONTAL_ALIGNMENT_LEFT, -1, c.get_theme_font_size("font_size")).x > c.size.x):
			return "'%s' is clipped" % c.text
		var words: String = c.get_parsed_text() if c is RichTextLabel else c.text
		if words.contains("...") or words.contains(String.chr(0x2026)) or words.contains(String.chr(0x2014)) or words.contains(String.chr(0x2013)):
			return "'%s' holds an ellipsis or a dash" % words
		for d: Control in parts:
			if d != c and d.get_global_rect().grow(-1.0).intersects(r.grow(-1.0)):
				return "%s overlaps %s" % [c, d]
	return ""


func _fits(b: Bare) -> void:
	_check(cards.keys() == ["chorus", "eclipse", "flagship"] and cards.values().map(func(c): return c[1]) == ["Regrowth", "Rising hulls", "Flagship fight"],
		"the three new cards are the ones measured (%s)" % [cards.values().map(func(c): return c[1])])
	for id: String in cards:
		_check(RegEx.create_from_string("[.!?](\\s|$)").search_all(str(cards[id][2])).size() <= 2, "the %s card is at most two sentences" % id)
	_check(retreat_line.contains("Hunter clock") and retreat_line.contains("Hunter strike"), "the longest prompt is the one measured ('%s')" % retreat_line)
	_deal(b, "s1")
	b.V["obj"] = {"type": "defend", "rounds": 1, "hp": 40, "hpMax": 60}   # its last round puts one more sentence in front
	var was := root.size
	root.content_scale_size = Vector2i.ZERO
	for size: Vector2i in [Vector2i(1024, 768), Vector2i(1280, 1024), Vector2i(1920, 1080), Vector2i(2560, 1440)]:
		root.size = size
		for sc: float in [1.0, 1.15, 1.3]:
			UiScale.set_player(sc)
			b.hud._rebuild()
			var at := "%dx%d at %.2f" % [size.x, size.y, sc]
			for id: String in cards:
				b.hud.show_tipcard(cards[id][0], cards[id][1], cards[id][2])
				b.hud.tipcard.show()
				await process_frame
				var bad := _spill(b.hud.tipcard, Vector2(size))
				_check(bad == "", "%s card, %s: %s" % [id, at, bad])
				b.hud.hide_tipcard()
			b._on_action("retreat", null)
			await process_frame
			await process_frame
			if b.hud.menu == null:
				_check(false, "retreat prompt, %s: it opens" % at)
				continue
			var bad := _spill(b.hud.menu, Vector2(size))
			_check(bad == "" and _menu_body(b).begins_with("Final round"), "retreat prompt, %s: %s" % [at, bad])
			_check((b.hud.menu.find_child("menu_scroll", true, false) as ScrollContainer).vertical_scroll_mode == ScrollContainer.SCROLL_MODE_DISABLED,
				"retreat prompt, %s: it needs no scrolling" % at)
			b.hud.hide_menu()
	UiScale.set_player(1.0)
	root.size = was
	_item("10", "the new words fit every window size and UI scale")


# ---------------------------------------------------------------- 11, 12 and 13 (issue 4568)

func _objective_costs(b: Bare) -> void:
	_deal(b, "s1")
	b.boss_fight = false
	for case: Array in [[{"type": "defend", "rounds": 6}, " If it falls: forced retreat."],
			[{"type": "hold"}, " If they hold it 3 rounds: forced retreat."],
			[{"type": "break", "need": 2}, " If too few escape: forced retreat."]]:
		b.V["obj"] = case[0]
		for last_hull: bool in [false, true]:   # a Hunter who never routs has the longer win rule
			b.V["no_rout"] = last_hull
			var said: String = b._objective_rule()
			_check(said.begins_with("Win: ") and said.ends_with("." + case[1]) and said.count("retreat") == 1, "%s says what losing it costs ('%s')" % [case[0]["type"], said])
	b.V["no_rout"] = false
	for plain: Dictionary in [{"type": "rout"}, {"type": "flagship"}, {"type": "hunt", "rounds": 6}, {"type": "intercept", "need": 2, "total": 3}]:
		b.V["obj"] = plain
		_check(not b._objective_rule().contains("retreat"), "%s forces no retreat, so it names none ('%s')" % [plain["type"], b._objective_rule()])
	b.boss_fight = true
	_check(b._objective_rule() == "Win: destroy the enemy command ship. You cannot retreat.", "a flagship fight says there is no retreat ('%s')" % b._objective_rule())
	b.boss_fight = false
	_item("11", "the objective hover says what losing costs")


func _archive_words() -> void:
	var sc: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://rules/test/scenarios.json"))["s28"]
	var b := _bare(sc)
	var R = b.api.R
	var hull := {}
	for u in R.B["units"]:
		if u["fac"] == "eclipse" and R.jt(u["t"].get("reanimate")) and not (R.jt(u.get("pflag")) or R.jt(u.get("flagship")) or R.jt(u.get("boss"))):
			hull = u
			break
	if hull.is_empty():
		_check(false, "the test battle has an Eclipse hull that can rise")
	else:
		var legion: Dictionary = R.B["legion"][hull["side"]]
		for case: Array in [["a rise is free", 0, null, "Archive restore: the highest-CP ship to fall reassembles next round."],
				["the rise is used", 1, null, "Archive restore spent."], ["it rose already", 0, 1, "Reassembled this battle."]]:
			legion["max"] = 1
			legion["used"] = case[1]
			hull["risen"] = case[2]
			b._sync(b.api.view())
			b.sel = hull["id"]
			var said := str(b._panel_info())
			_check(said.contains(case[3]) and not said.contains("first to fall"), "%s: the card says '%s'" % [case[0], case[3]])
	_done_with(b)
	_item("12", "the Archive restore line names the ship that rises")


func _boss_warning(b: Bare) -> void:
	var was := root.size
	root.content_scale_size = Vector2i.ZERO
	# each faction's boss, the pill's two lines about its Command, and the effect the hover says first
	var rows := {"meridian": ["h_boss", "REGISTRY VOLLEY", "ALL SHIPS FIRE", "Every enemy ship fires a free extra volley at the best target in range, with +25% damage."],
		"hullbreakers": ["c_boss", "BURN AND RAM", "RAM AND CLOSE IN", "Every enemy ship gains +3 movement and +1 turn, and your fire loses 20 accuracy against them."],
		"chorus": ["b_boss", "BIO-FLEET REGROWTH", "EVERY SHIP REPAIRS", "Every enemy ship repairs 35% of its hull."],
		"eclipse": ["d_boss", "RESTORE FROM THE ARCHIVE", "EVERY SHIP REPAIRS", "Every enemy ship repairs 35% of its hull."],
		"glasswrights": ["i_boss", "PRISM WARD", "SHIELDS REFILL", "All enemy shields refill and enemy ships take 50% less hull damage."],
		"sunward": ["ascendant", "SUNWARD WRATH", "TORPEDOES RELOAD", "Torpedoes reload at once and every enemy ship deals +45% damage."]}
	_check(b.TBL["BOSS_CMD"].size() == rows.size(), "every boss Command is read")
	var shown := 0
	for fac: String in rows:
		_deal(b, {"seed": 4568, "kind": "boss", "fac": fac, "enemies": [rows[fac][0]], "admiral": "vex", "fleet": ["penitent"], "obj": "rout",
			"shape": "open", "map": "open", "dep": "line", "sector": 1})
		var R = b.api.R
		R.B["cmdENext"] = null
		R.B["cmdEUsed"] = false
		R.B["round"] = 3
		R.events.clear()
		R.bossCmdTick()   # the rules' own warning
		var warning: Array = R.events.filter(func(e): return e["t"] == "command_warning")
		_check(warning.size() == 1, "%s: the rules warn once" % fac)
		if warning.is_empty():
			continue
		for size: Vector2i in [Vector2i(1024, 768), Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(2560, 1440)]:
			root.size = size
			for sc: float in [1.0, 1.15, 1.3]:
				UiScale.set_player(sc)
				b.hud._rebuild()
				b.hud.set_watch({})
				b.hud.banner("", Color.WHITE, 0.0)
				b.hud.toast("")
				b.sfx.asked.clear()
				var at := "%s at %dx%d, %.2f" % [fac, size.x, size.y, sc]
				b._play_event(warning[0])
				await process_frame
				await process_frame
				var pill = b.hud.threat_pill
				var place: Rect2 = b.hud.watch_rect()
				var screen := Rect2(Vector2.ZERO, Vector2(size))
				_check(place.has_area() and screen.encloses(place), "%s: the pill is on the screen (%s)" % [at, place])
				var lines: Array = pill.spec.get("segments", [{"lines": []}])[0]["lines"]
				_check(lines.map(func(line): return line["text"]) == rows[fac].slice(1, 3), "%s: it names the Command and the fact (%s)" % [at, lines])
				for line: Dictionary in lines:
					var wide: float = pill.GS.sheet_name().get_string_size(line["text"], HORIZONTAL_ALIGNMENT_LEFT, -1, line["px"]).x
					_check(wide <= line["rect"].size.x and pill.spec["segments"][0]["box"].encloses(line["rect"]), "%s: '%s' is whole" % [at, line["text"]])
				pill.mouse_entered.emit()
				var hover: String = b.hud.dtip_text.get_parsed_text()
				_check(b.hud.dtip.visible and hover.get_slice("\n", 0) == rows[fac][3] and screen.encloses(b.hud.dtip.get_global_rect()), "%s: the hover says '%s'" % [at, hover])
				pill.mouse_exited.emit()
				_check(not b.hud.dtip.visible, "%s: the hover goes with the pointer" % at)
				_check(b.hud.banner_lbl.text == "" and b.hud.toast_lbl.text == "", "%s: nothing repeats it ('%s', '%s')" % [at, b.hud.banner_lbl.text, b.hud.toast_lbl.text])
				_check(b.sfx.asked.map(func(cue): return cue[0]) == ["ui_alert"], "%s: one alert (%s)" % [at, b.sfx.asked])
				shown += 1
	_check(shown == 72, "72 warnings shown, not %d" % shown)
	await create_timer(1.0, false).timeout   # the last warnings' own beats end before the battle goes
	_check(b.hud.watch_rect().has_area(), "the pill stays after the warning's beat")
	UiScale.set_player(1.0)
	root.size = was
	_item("13", "the boss warning says what is coming")
