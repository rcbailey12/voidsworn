extends SceneTree
# Issue 4534 (audit B5 T3-04, findings 1 and 2): no silence between a won battle and the map, or on the run-end page.
#   the reward screens after a win ask for the sector's map bed once, under the victory sting, and never for battle music;
#   the picks lead back to the map, the next sector or the run's end with that music still going and the sting uncut;
#   a reward resumed from a save asks for the same bed;
#   the run-end page plays a bed whose file is there.
# The real campaign, campaign_host.gd page handler and battle return, and the real player; only the fight is a stand-in.

const GUARD := preload("res://tools/ci/check_guard.gd")
const HOST := preload("res://main/campaign_host.gd")
const CAMPAIGN := preload("res://campaign/campaign.gd")
const PLAYER := preload("res://music/music_player.gd")

# The real player, noting what was asked of it.
class Music extends PLAYER:
	var calls: Array = []
	func play_map(sector := 1) -> void:
		calls.append("map:%d" % sector)
		super(sector)
	func play_yard(sector := 0) -> void:
		calls.append("yard:%d" % sector)
		super(sector)
	func play_end() -> void:
		calls.append("end")
		super()
	func play_battle(player_fac := "", enemy_fac := "", boss := false) -> void:
		calls.append("battle")
		super(player_fac, enemy_fac, boss)

# main.play_api as the battle scene leaves the music: battle layers, the sting, then its hand-off on Continue.
class Main extends Node:
	var args := {"no-tips": true}
	var music := Music.new()
	var camp
	var outcome := "win"
	func hulks_ahead(_factions: Array) -> void: pass
	func play_api(_a, _po) -> Dictionary:
		var cfg: Dictionary = camp.B["cfg"]
		music.play_battle("sunward", str(cfg["fac"]), cfg["kind"] == "boss")
		await get_tree().process_frame
		camp.stub_resolve(outcome)
		if outcome == "win":
			music.victory(cfg["kind"] == "boss")
		else:
			music.defeat()
		music.carry_sting_on_continue()
		music.calls.clear()
		return {"result": outcome, "errors": []}

class Api extends RefCounted:
	var round_saves := false
	var camp
	func battle_state() -> Dictionary: return camp.B

var failures := 0


func _init() -> void:
	GUARD.arm(self, "music_reward_burn5_check")
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", message)
	else:
		print("ok    ", message)


func _campaign(sector: int):
	var c := CAMPAIGN.new()
	var err := c.load_tables()
	if err != "":
		_check(false, "campaign tables load: " + err)
	c.rng.rnd_seed(4534)
	c.fixed_clock = true
	c.newRun("vex", "sunward")
	if sector > 1:
		c.RUN["sector"] = sector
		c.RUN["map"] = c.genSector(sector)
		c.saveRun()
	c.mapScreen()
	return c


func _host(c) -> Dictionary:
	var m := Main.new()
	m.camp = c
	root.add_child(m)
	m.add_child(m.music)
	m.music.set_process(false)   # _step moves the fades, so the frame rate does not
	var h := HOST.new()
	h.main = m
	h.C = c
	h.api_now = Api.new()
	h.api_now.camp = c
	m.add_child(h)
	c.changed.connect(h._on_changed)
	h._on_changed()
	return {"main": m, "host": h, "music": m.music, "c": c}


# Opens a fight of this kind and plays it to `outcome` through the host's own battle return.
func _fight(g: Dictionary, kind: String, outcome := "win") -> void:
	var c = g.c
	var node: Dictionary = c.RUN["map"]["cols"].back()[0] if kind == "boss" else c.findNode(c.availableNodes()[0])
	c.RUN["pos"] = node["id"]
	c.RUN["curNode"] = node["id"]
	c.battleScreen({"kind": kind, "fac": c.RUN["map"]["fac"], "col": node["col"], "node": node["id"], "seed": 4534})
	_check(c.page["kind"] == "battle" and HOST.music_key("battle", c.RUN) == "battle",
		"%s in sector %d: an open battle asks for no page music" % [kind, int(c.RUN["sector"])])
	g.main.outcome = outcome
	await g.host._play_battle()


func _step(music: Node, secs: float) -> void:
	for i in ceili(secs / 0.05):
		music._process(0.05)


func _battle_silent(music: Node) -> bool:
	return [music._calm, music._hot, music._bed].all(func(p): return not p.playing)


# Takes the first open pick on every reward screen. Returns the screens seen, or [] when one asked for other music.
func _pick_all(g: Dictionary, want: Array) -> Array:
	var c = g.c
	var seen: Array = []
	for i in 30:
		if c.RUN == null or not c.RUN.get("reward") is Dictionary:
			return seen
		seen.append(str(c.modal_d["kind"]) if c.modal_d != null else "none")
		if g.music.calls != want:
			printerr("  on %s the music calls were %s" % [seen.back(), str(g.music.calls)])
			return []
		var acts: Array = c.screen_acts().filter(func(a): return a[2] == 1)
		c.act(acts[0][0], acts[0][1])
	printerr("  the rewards did not end: ", seen)
	return []


func _close(g: Dictionary) -> void:
	g.c.changed.disconnect(g.host._on_changed)
	g.music.release()
	g.main.free()


func _run() -> void:
	await _win_to_map()
	await _boss_to_next_sector()
	await _finale_to_end()
	await _loss_to_end()
	_end_bed()
	for i in 10:   # the audio thread lets go of the stopped tracks a moment later
		await process_frame
		OS.delay_msec(20)
	print("music_reward_burn5_check: %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(1 if failures > 0 else 0)


func _win_to_map() -> void:
	var c = _campaign(1)
	var g := _host(c)
	var music: Node = g.music
	var bed := str(music._map_loops["1"])
	await _fight(g, "elite")
	_check(c.page["kind"] == "battle" and c.RUN.get("reward") is Dictionary, "win: the rewards are up while the page is still the battle")
	_check(music.calls == ["map:1"], "win: the rewards ask for the sector's map bed, once (calls %s)" % str(music.calls))
	_check(music._sting.playing, "win: the victory sting plays on over the bed")
	_step(music, 4.0)
	music._stop_sting()   # the sting has run out: this is where the screens used to be silent
	var bed_player: Node = music._single
	_check(bed_player != null and bed_player.playing and music.state()["single"] == bed
		and is_equal_approx(bed_player.volume_db, music._gain(bed)), "win: %s is up to its full level after the sting (got %s)" % [bed, music.state()["single"]])
	_check(_battle_silent(music), "win: no battle layer plays under the rewards")

	# A save resumed at these rewards goes through the map page. It must end on the same music.
	var d = _campaign(1)
	d.titleScreen()
	d.load_save_text(c.save_text())
	var r := _host(d)
	d.act("continueRun")
	_check(d.RUN.get("reward") is Dictionary and r.music.calls == ["map:1"] and r.music.state()["single"] == bed,
		"resume: the same rewards from a save play the same bed (calls %s)" % str(r.music.calls))
	_close(r)

	var seen := _pick_all(g, ["map:1"])
	_check(seen.size() >= 2 and seen.has("relic"), "win: every reward screen keeps the bed (%s)" % str(seen))
	_check(c.page["kind"] == "map" and music.calls == ["map:1"], "win: the map does not ask again (calls %s)" % str(music.calls))
	_check(bed_player != null and music._single == bed_player and bed_player.playing, "win: the same bed plays on into the map")
	_close(g)


func _boss_to_next_sector() -> void:
	var g := _host(_campaign(1))
	var music: Node = g.music
	await _fight(g, "boss")
	_check(music.calls == ["map:1"], "boss: the rewards play the sector just won (calls %s)" % str(music.calls))
	var seen := _pick_all(g, ["map:1"])
	_check(not seen.is_empty() and music.calls == ["map:1", "map:2"] and music.state()["single"] == str(music._map_loops["2"]),
		"boss: the next sector's bed follows the last pick (calls %s)" % str(music.calls))
	_check(music._sting.playing, "boss: quick picks do not cut the sting at the next sector")
	_close(g)


func _finale_to_end() -> void:
	var g := _host(_campaign(3))
	var music: Node = g.music
	await _fight(g, "boss")
	_check(music.calls == ["map:3"], "finale: the victory payoff plays the sector's bed (calls %s)" % str(music.calls))
	_pick_all(g, ["map:3"])
	_check(g.c.page["kind"] == "end" and music.calls == ["map:3", "end"], "finale: the run-end page asks for its bed (calls %s)" % str(music.calls))
	_check(music._sting.playing, "finale: claiming at once does not cut the sting")
	_check_end_plays(music, "finale")
	_close(g)


func _loss_to_end() -> void:
	var g := _host(_campaign(1))
	var music: Node = g.music
	await _fight(g, "battle", "loss")
	_check(g.c.page["kind"] == "end" and music.calls == ["end"], "loss: only the run-end bed is asked for (calls %s)" % str(music.calls))
	_check(music._sting.playing, "loss: the defeat sting plays on")
	_check_end_plays(music, "loss")
	_close(g)


func _check_end_plays(music: Node, label: String) -> void:
	_step(music, 4.0)
	music._stop_sting()
	var id := str(music.state()["single"])
	_check(music.state()["mode"] == "end" and id != "" and music._single.playing
		and is_equal_approx(music._single.volume_db, music._gain(id)) and _battle_silent(music),
		"%s: the summary has music after the sting (%s)" % [label, id])


# The shipped slot itself: a listed track, its file there, looping, and no louder than the campaign map.
func _end_bed() -> void:
	var stems: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://music/stem_pairs.json"))
	var id := str(stems.get("end_loop", ""))
	var row: Dictionary = stems["tracks"].get(id, {})
	_check(not row.is_empty() and FileAccess.file_exists("res://music/tracks/" + str(row.get("file", ""))),
		"end_loop names a listed track whose file is there (%s)" % id)
	var music := Music.new()
	root.add_child(music)
	music.set_process(false)
	var stream = music._stream(id, true)
	_check(id != "" and music._resolve_end_id() == id and stream is AudioStreamOggVorbis and stream.loop, "the run-end bed loads and loops")
	_check((id in stems["map_loops"].values() or id.ends_with("_calm")) and music._gain(id) <= 0.0,
		"the run-end bed is a map or calm bed with no boost")
	music.release()
	music.free()
