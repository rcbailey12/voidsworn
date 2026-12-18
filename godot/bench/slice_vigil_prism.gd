extends "res://bench/scene_gate.gd"
# Issue 3068 (R554, Neon graphics moonshot section 8): the graphics slice's test bed. One scripted exchange in the real
# battle scene, so every slice job (and main, the control) is judged on the same moments, cameras and numbers.
#
# The board: the dead-star (Hollow Sun) map of seed 3068. The Sunward Vigil (penitent, V16_37) starts on the player side
# and the Glasswright Prism (i_song, I15_11) holds near the dead star. place_slice() picks both hexes and facings so that
# a three-hex move with one 60 degree bend brings the Vigil's broadside (a Sear battery) to bear on the Prism's starboard
# shield (the rules' own reach, preview_fire_at and shield quadrant), then puts one rock beside the bend and a nebula
# edge along the last two hexes. Every hex the Vigil and the Prism use keeps clear of the Hollow Sun's tilted disc (it
# passes under them; Neon on run 1 saw it slice the Vigil). Use the same kept stage as Quick Battle, with scene_gate's
# volley mix, fixed effect steps, watchdog and real battle commands.
#
# The script (seven beats, Neon section 8):
#   1 plan          the Vigil selected at round start (the battle's own reach floor), HUD hidden
#   2 mid-turn      the rules move, caught when the hull has turned half of its bend
#   3 fire          a Sear battery volley into the Prism's starboard shield, taken as its third gun fires (camera 26
#                   a few units toward the Prism, so the muzzles and outgoing shells share the frame)
#   4 shield hit    0.09 s after the first shell lands
#   5 shield break  a second volley; at its first impact the shield breaks on the starboard quadrant (fx.shield_break)
#   6 hull wound    the bow Oath lance on the unshielded midship, then the hull set to 55% (mid section 35%)
#   7a breakup      a last Sear volley, then the battle's own death (cause big, asked to break in two, after the
#                   hull's damage rebuild has finished with the clock held): the core flash
#   7b wreck        2.0 s after the split: the cooling wreck
# The battle's own weapons, effects and death code draw every beat; the bench only says when.
#
#   godot --path godot --rendering-method forward_plus --fixed-fps 60 --disable-vsync --windowed --resolution 1920x1080 ^
#         res://bench/slice_vigil_prism.tscn -- --out DIR [--part beats|timing|play|compare|setup|dry-run|silhouette] [--crowd]
#
# Parts:
#   beats    (default) the seven beats on a fixed effect clock (fx.manual, 1/60 s a step, as scene_gate --still): each
#            beat at the battle camera (r 170, b 0.98, fov 45, centred between the two ships) and the closest camera
#            (r 26, aimed at the hull's own height, on the Vigil for beats 1 to 3, on the Prism after), HUD hidden. DIR/beats/<n>_<beat>__c<cam>.png
#            (full 1920x1080 frames), DIR/sheet_c170.png and DIR/sheet_c26.png (one full frame per cell). Plus DIR/beats/1_plan_hud__c170.png,
#            the plan with the HUD up. --crowd adds the 18 background ships (below), firing once the plan stills are
#            taken, and the two capital deaths.
#   timing   the 20-ship stress run on the wall clock (no --fixed-fps, vsync off, no pictures while measuring):
#            --sessions N (default 5) battles in one launch, on one kept stage, warmed (2.5 s plus 120 frames), then
#            --seconds S (default 30) measured while the exchange plays at its real pace, the background ships fire
#            (scene_gate's volley mix, 2.9 a second) and the two capitals die at 65% and 85% of the window. Session 1 is
#            cold (the first battle of a launch on the watchdog's throwaway profile: no shader cache on disk); sessions
#            2 on are warm. Per session: frame, GPU and CPU p50, p99 and worst; the worst frame in the second after each
#            first use (first volley, first shield break, first wound, first death); late shaders; the battle load
#            (build time and its worst frame); the flash counter's busiest second; texture, buffer and video memory,
#            Godot's own static allocations, the process RAM (working set, asked of the OS) and the two slice
#            ships' texture payloads, after each battle and after the encounter is retired on the parked stage. The 3D scale is set before each build,
#            so the load is timed at the size it reports. The first-use window is one second by the clock; a warm
#            session missing any of the four first uses leaves that measure unmeasured (first_use_missing).
#            --res 2160 draws the 3D scene at 3840x2160 (scaling_3d_scale 2.0, HUD at 1080p: scene_gate's res_2160).
#            --solo measures the two ships alone. Writes DIR/slice_timing_<res>.json and DIR/slice_timing_<res>.md (each
#            measure next to Neon's bar from bench/slice_vigil_prism_targets.json: targets to measure, not claims).
#            The load clock (main/load_clock.gd, issue 3010) and the warm-up clock (fx.prep_clock, issue 3038) are read
#            on each load. Set VS_LOAD_CLOCK to a file before the launch and each battle adds its line.
#   play     builds the slice board (with --crowd, all 20 ships) and hands it to the player: input on, sound on, no
#            script. The same battle a player could fight.
#   compare  --before DIR --after DIR (two beats runs): DIR/compare/<n>_<beat>__c<cam>.png, control left, slice right,
#            each 960x540 (both full frames at half size), with the two commits in the footer.
#   silhouette  each slice hull broadside at camera 170, white on black, as the battle draws it: DIR/silhouette/
#            <CODE>_godot_c170.mask (the middle 640x360, raw bytes: what is measured), a stamped picture of it and
#            silhouette_godot.json. Then tools/pc/jobs/slice_cam170_silhouette.py renders the installed glb
#            with paint_sheet.py's cam170 in Blender into raw masks, and --part silhouette_overlay (headless) measures
#            both and writes the stamped overlays and silhouette_c170.json / .md (Neon gate 2: within 3 percent, a
#            target; a silhouette cut by the crop's edge is not measured).
#   dry-run  headless only, --fixed-fps 60: rehearse the exchange and reload the parked stage without pictures or timing.
#   setup    builds nothing: places the slice on the rules board (solo and crowd) and writes DIR/slice_setup.json; the
#            headless check (bench/test/slice_vigil_prism_check.gd) runs the same placement.
# The background (--crowd and timing): your side Ascendant (capital), Cathedral, Reliquary, two Harrows, four Wardens; the
# enemy two Hullbreakers (the Pyre-Barge capital and a Raider), two Directorate, two Chorus, a Glasswright Blade and two
# Eclipse ships, each in its own faction (scene_gate's rule), plus the carriers' strike craft. The capital deaths are
# Ascendant and the Pyre-Barge. Every crowd ship keeps clear of the slice's hexes, path, rock and nebula; the crowd
# board uses the solo board's terrain, so the two ships stand on the same hexes in front of the same rocks either way.

const FX := preload("res://fx/fx.gd")
const LoadClock := preload("res://main/load_clock.gd")
const ClockDrive := preload("res://main/load_clock_drive.gd")

# Use main's stage lifecycle without starting the title or changing player settings.
class StageHost extends "res://main/main.gd":
	func _ready() -> void:
		set_process(false)
		args["stage"] = true


var host: StageHost
var _test_mesh: ArrayMesh
var _write_failed := false
var _flash_start := 0
const PICTURE := preload("res://tools/picture_provenance.gd")
const TEXINV := preload("res://bench/perf_texture_inventory.gd")
const TARGETS_PATH := "res://bench/slice_vigil_prism_targets.json"
const SLICE_SEED := 3068
const ATT_TPL := "penitent"   # Sunward Vigil, V16_37
const TGT_TPL := "i_song"     # Glasswright Prism, I15_11
const ATT_CODE := "V16_37"
const TGT_CODE := "I15_11"
const CROWD_PLAYER := ["ascendant", "cathedral", "reliquary", "harrow", "harrow", "warden", "warden", "warden", "warden"]
const CROWD_ENEMY := ["c_boss", "c_raider", "h_interdictor", "h_picket", "b_spitter", "b_drone", "i_blade", "d_harvester",
	"d_jackal"]
const CAPITAL_TPLS := ["ascendant", "c_boss"]
const STEP := 1.0 / 60.0
const CAMS := [170, 26]
const CAM_B := 0.98
const CAM_FOV := 45.0
const STARBOARD := 1   # battle.gd QUAD_NAME: prow, starboard, rear, port
# id, label, camera 26 centre (attacker or target)
const BEATS := [["plan", "1 plan", "att"], ["mid_turn", "2 mid-turn", "att"], ["fire", "3 fire: muzzle and transit", "att"],
	["shield_hit", "4 shield hit", "tgt"], ["shield_break", "5 shield break", "tgt"], ["hull_wound", "6 hull wound", "tgt"],
	["breakup", "7a breakup", "tgt"], ["wreck", "7b wreck +2.0 s", "tgt"]]
const SHEET_CELL := Vector2i(640, 300)
const COMPARE_CELL := Vector2i(960, 540)
const FIRST_USE := ["first_volley", "first_shield_break", "first_wound", "first_death"]

var crowd := false
var att_id := ""
var tgt_id := ""
var capital_ids: Array = []
var layout := {}          # what place_slice() put where (hexes, facings, the move, terrain)
var sl_report := {}
var _load_on := false
var _load_last := 0
var _load_frames: Array = []
var _beat_idx := 0
var R_ds := {}                   # the dead star's hex while place_slice() searches
var _cells_missing: Array = []   # source frames _cell() could not read (each still drawn as a red placeholder)


func _run() -> void:
	build_wait_usec = int(float(args.get("build-wait-s", 300)) * 1000000.0)
	crowd = args.has("crowd")
	var part := str(args.get("part", "beats"))
	var ok := false
	match part:
		"setup":
			ok = _setup_part()
		"dry-run":
			if DisplayServer.get_name() != "headless":
				get_tree().quit(1)
				return
			_install_dry_fixture()
			ok = await _beats_part()
			if ok and await _park():
				ok = await _slice_build("repeat") and b.stage_battles == 2
			else:
				ok = false
		"beats":
			ok = await _beats_part()
		"timing":
			crowd = not args.has("solo")
			ok = await _timing_part()
		"play":
			await _play_part()
			return
		"compare":
			ok = _compare_part()
		"silhouette":
			ok = await _silhouette_part()
		"silhouette_overlay":
			ok = _silhouette_overlay_part()
		_:
			_sl_fail("unknown --part " + part)
	if b != null and is_instance_valid(b):
		b.queue_free()
		b = null
		for k in 4:
			await get_tree().process_frame
	ok = ok and not _write_failed
	print("[slice] %s" % ("DONE" if ok else "FAILED"))
	PG.finish(0 if ok else 1)


# Resource cache only. A dry run rehearses commands on simple meshes without installing hulls,
# touching the player's files, or allowing placeholder guards to be skipped for real pictures.
func _install_dry_fixture() -> void:
	var box := BoxMesh.new()
	box.size = Vector3(1, 0.25, 0.35)
	_test_mesh = ArrayMesh.new()
	_test_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	_test_mesh.take_over_path("user://slice_3068_dry_mesh.res")
	var man := SV.manifest()
	var hulls: Dictionary = man.get_or_add("hulls", {})
	for code in HT.AI_HULLS.values():
		if not man.get("ships", {}).has(code) and not man.get("hi", {}).has(code) and not hulls.has(code):
			hulls[code] = {"res": _test_mesh.resource_path, "src": "structural fixture"}


func _process(delta: float) -> void:
	super._process(delta)
	if _load_on:
		var now := Time.get_ticks_usec()
		if _load_last > 0:
			_load_frames.append((now - _load_last) / 1000.0)
		_load_last = now


func _sl_log(s: String) -> void:
	print("[slice] " + s)


func _sl_fail(why: String) -> bool:
	print("[slice] FAILED: " + why)
	printerr("[slice] FAILED: " + why)
	sl_report["failed"] = why
	return false


func _write_json(name: String, data: Variant) -> void:
	var f := FileAccess.open(out.path_join(name), FileAccess.WRITE)
	if f == null:
		_write_failed = true
		_sl_log("could not write " + name)
		return
	f.store_string(JSON.stringify(data, "  ") + "\n")
	f.close()


# ------------------------------------------------------------------------------------------------ the board

func scenario(with_crowd: bool) -> Dictionary:
	var fleet: Array = [ATT_TPL]
	var enemies: Array = [TGT_TPL]
	if with_crowd:
		fleet.append_array(CROWD_PLAYER)
		enemies.append_array(CROWD_ENEMY)
	return {"seed": SLICE_SEED, "sector": 3, "admiral": "vex", "fleet": fleet, "enemies": enemies, "fac": "glasswrights",
		"obj": "rout", "shape": "deadstar", "map": "open", "dep": "line", "kind": "battle"}


static func _hex_dist(aq: float, ar: float, bq: float, br: float) -> int:
	var dq := aq - bq
	var dr := ar - br
	return int((absf(dq) + absf(dr) + absf(dq + dr)) / 2.0)


static func _key(q, r) -> String:
	return "%d,%d" % [int(q), int(r)]


# Places the slice on a freshly set up rules board (api.new_battle_scenario(scenario(..))). Deterministic: the same seed
# gives the same hexes, facings and path on every commit whose rules agree. Returns what it placed; "ok" false and
# "error" when no layout fits. Also sets att_id, tgt_id and capital_ids.
func place_slice(api, with_crowd: bool) -> Dictionary:
	var R = api.R
	var out_l := {"ok": false, "warnings": []}
	# every enemy hull keeps its own faction (scene_gate's rule; the rules give a battle one enemy faction)
	for u in R.B["units"]:
		if str(u["side"]) == "enemy" and R.HULLS.has(str(u["tpl"])) and R.HULLS[str(u["tpl"])].get("fac") != null:
			u["fac"] = str(R.HULLS[str(u["tpl"])]["fac"])
	var A = null
	var T = null
	capital_ids = []
	for u in R.B["units"]:
		if str(u["tpl"]) == ATT_TPL and str(u["side"]) == "player" and A == null:
			A = u
		elif str(u["tpl"]) == TGT_TPL and str(u["side"]) == "enemy" and T == null:
			T = u
		elif str(u["tpl"]) in CAPITAL_TPLS:
			capital_ids.append(str(u["id"]))
	if A == null or T == null:
		out_l["error"] = "the scenario lost the Vigil or the Prism"
		return out_l
	att_id = str(A["id"])
	tgt_id = str(T["id"])
	var ds = R.B["map"].get("deadstar")
	if not (ds is Dictionary):
		out_l["error"] = "the board has no dead star"
		return out_l
	# the crowd board takes the solo board's terrain, so both runs put the slice in front of the same rocks
	if with_crowd:
		var solo = api.get_script().new()
		solo.load_rules()
		solo.new_battle_scenario(scenario(false), SLICE_SEED)
		R.B["terrain"] = solo.R.B["terrain"].duplicate(true)
	var playable := {}
	for h in api.view()["hexes"]:
		playable[_key(h["q"], h["r"])] = true
	# the search sees only the two slice ships: the crowd is set aside (dead) and moved out of the way afterwards
	var parked: Array = []
	for u in R.B["units"]:
		if u != A and u != T and not R.jt(u.get("dead")):
			u["dead"] = true
			parked.append(u)
	R_ds = ds
	var found := _search(api, A, T, ds, playable)
	if found.is_empty():
		for u in parked:
			u["dead"] = false
		out_l["error"] = "no target hex, start hex and three-hex bend brings the broadside onto the starboard shield"
		return out_l
	# terrain: one rock beside the bend, the nebula edge along the last two hexes (off the path, off both ships)
	var path: Array = found["state"]["path"]
	var path_keys := {}
	for st in path:
		path_keys[_key(st["q"], st["r"])] = true
	var keep := path_keys.duplicate()
	keep[_key(A["q"], A["r"])] = true
	keep[_key(T["q"], T["r"])] = true
	for f in R.footOf(T):
		keep[_key(f["q"], f["r"])] = true
	var moved_hexes: Array = _move_hexes(path)
	var tpos := {"q": float(T["q"]), "r": float(T["r"])}
	# the rock beside the bend (the hex where the path turns), else beside any hex of the move, on the side away from the Prism
	var rock := ""
	var bend_first: Array = []
	for st in path:
		if bool(st.get("rot", false)):
			bend_first.append({"q": float(st["q"]), "r": float(st["r"])})
	bend_first.append_array(moved_hexes)
	for c in bend_first:
		rock = _side_hex(R, c, keep, playable, tpos)
		if not rock.is_empty():
			break
	var neb: Array = []
	if not rock.is_empty():
		R.B["terrain"][rock] = "rock"
		keep[rock] = true
	for mh in moved_hexes.slice(maxi(0, moved_hexes.size() - 2)):
		var nk := _side_hex(R, mh, keep, playable, tpos)
		if not nk.is_empty():
			R.B["terrain"][nk] = "neb"
			keep[nk] = true
			neb.append(nk)
			var nk2 := _side_hex(R, _qr(nk), keep, playable, tpos)
			if not nk2.is_empty():
				R.B["terrain"][nk2] = "neb"
				keep[nk2] = true
				neb.append(nk2)
	if rock.is_empty():
		out_l["warnings"].append("no free hex for the rock beside the move")
	# the terrain can change move costs: find the same end state again from the new board
	var again: Dictionary = {}
	for st in api.reach(att_id):
		if int(st["q"]) == int(found["state"]["q"]) and int(st["r"]) == int(found["state"]["r"]) and int(st["f"]) == int(found["state"]["f"]) and _bend_ok(st, int(A["facing"])):
			var p: Dictionary = api.preview_fire_at(att_id, int(found["weapon"]), tgt_id, st)
			if bool(p.get("bears", false)) and int(p.get("quad", -1)) == STARBOARD:
				again = st
			break
	if again.is_empty():
		out_l["warnings"].append("the rock and nebula changed the chosen path; the move falls back to the first bend that still bears")
		var redo := _search_from(api, A, T, playable)
		if redo.is_empty():
			for u in parked:
				u["dead"] = false
			out_l["error"] = "after the terrain went in, no three-hex bend brings the broadside onto the starboard shield"
			return out_l
		again = redo["state"]
		found["weapon"] = redo["weapon"]
	# the crowd back on the board, clear of everything the slice uses (and of each other)
	var zone := keep.duplicate()
	for k in keep:
		var c := _qr(k)
		for d in R.DIRS:
			zone[_key(float(c["q"]) + float(d[0]), float(c["r"]) + float(d[1]))] = true
	var moved_units: Array = []
	for u in parked:
		u["dead"] = false
	for u in parked:
		if _foot_clear(R, u, zone, playable, u):
			continue
		var home := {"q": u["q"], "r": u["r"]}
		var spot := _nearest_clear(R, u, zone, playable)
		if spot.is_empty():
			out_l["error"] = "no free hex for crowd ship %s (%s)" % [str(u["id"]), str(u["tpl"])]
			return out_l
		moved_units.append({"id": str(u["id"]), "tpl": str(u["tpl"]), "from": home, "to": spot})
	out_l.merge({"ok": true, "att": att_id, "tgt": tgt_id, "att_code": ATT_CODE, "tgt_code": TGT_CODE,
		"deadstar": {"q": int(ds["q"]), "r": int(ds["r"])},
		"att_start": {"q": int(A["q"]), "r": int(A["r"]), "f": int(A["facing"])},
		"tgt_at": {"q": int(T["q"]), "r": int(T["r"]), "f": int(T["facing"])},
		"move": again, "move_hexes": _move_hexes(again["path"]).size(), "turns": _turns(again["path"], int(A["facing"])),
		"broadside": found["weapon"], "rock": rock, "nebula": neb, "capitals": capital_ids,
		"crowd": with_crowd, "units": R.B["units"].filter(func(u): return not R.jt(u.get("dead"))).size(),
		"crowd_moved": moved_units}, true)
	return out_l


static func _qr(k: String) -> Dictionary:
	var p := k.split(",")
	return {"q": float(p[0]), "r": float(p[1])}


# the hexes a path enters (turns in place, rot steps, do not count)
static func _move_hexes(path: Array) -> Array:
	var outh: Array = []
	var last := ""
	for i in path.size():
		var st: Dictionary = path[i]
		var k := _key(st["q"], st["r"])
		if i == 0 and bool(st.get("rot", false)):
			last = k
			continue
		if k != last:
			outh.append({"q": float(st["q"]), "r": float(st["r"])})
		last = k
	return outh


static func _turns(path: Array, f0: int) -> int:
	var n := 0
	var f := f0
	for st in path:
		if int(st["f"]) != f:
			n += 1
			f = int(st["f"])
	return n


# Neon section 8: a three-hex move with one 60 degree bend (no slips, reverses or climbs)
static func _bend_ok(st: Dictionary, f0: int) -> bool:
	if int(st.get("slips", 0)) > 0 or int(st.get("revs", 0)) > 0 or int(st.get("overs", 0)) > 0 or int(st.get("dived", 0)) > 0:
		return false
	var path: Array = st["path"]
	if _move_hexes(path).size() != 3 or _turns(path, f0) != 1:
		return false
	var df := posmod(int(st["f"]) - f0, 6)
	if df != 1 and df != 5:
		return false
	# the bend is inside the move, not a turn in place before or after it
	var last: Dictionary = path[path.size() - 1]
	return not bool(last.get("rot", false)) and not bool((path[0] as Dictionary).get("rot", false))


# The Hollow Sun's accretion disc, as world.gd dead_star() builds it on a dead-star board (read, the check holds the two
# in step): centre 10 below the dead star's hex, Rsh = 15 * HS_SKY.DEFAULT_SIZE_SCALE, the disc and its haze from 1.15 to
# 4.2 Rsh, tilted disc_tilt about x and 6 degrees about z. Board hexes: board.gd hex_world (HS 10, HW = HS * sqrt 3).
const DISC_DROP := 10.0
const DISC_RSH := 30.0
const DISC_R := Vector2(1.15, 4.2)
const DISC_TILT_DEG := Vector2(-25.0, 6.0)
const HEX_S := 10.0
const DISC_BELOW := -4.0      # the disc must pass at least this far under the board plane (hulls fly at y 0 and up)
const DISC_SAMPLE_R := 12.0   # a cruiser's drawn half length and some: the hull, not only its hex centre, stays clear


# true when the disc passes under (or misses) every point of a hull parked on the hex dq, dr away from the dead star
static func disc_clear(dq: float, dr: float) -> bool:
	var hw := HEX_S * sqrt(3.0)
	var c := Vector3(hw * (dq + dr / 2.0), 0.0, 1.5 * HEX_S * dr)
	var bas := Basis.from_euler(Vector3(deg_to_rad(DISC_TILT_DEG.x), 0.0, deg_to_rad(DISC_TILT_DEG.y)))
	var n := bas.y
	var inv := bas.inverse()
	for k in 7:
		var p := c
		if k > 0:
			var a := TAU * float(k - 1) / 6.0
			p += Vector3(cos(a), 0.0, sin(a)) * DISC_SAMPLE_R
		var rel := p - Vector3(0.0, -DISC_DROP, 0.0)
		var lp := inv * rel
		var rad := Vector2(lp.x, lp.z).length()
		if rad < DISC_R.x * DISC_RSH * 0.9 or rad > DISC_R.y * DISC_RSH * 1.05:
			continue
		var y_disc := -DISC_DROP - (n.x * p.x + n.z * p.z) / n.y
		if y_disc > DISC_BELOW:
			return false
	return true


func _path_disc_clear(path: Array) -> bool:
	var ds = R_ds
	for st in path:
		if not disc_clear(float(st["q"]) - float(ds["q"]), float(st["r"]) - float(ds["r"])):
			return false
	return true


static func _foot_disc_clear(R, u, ds) -> bool:
	for f in R.footOf(u):
		if not disc_clear(float(f["q"]) - float(ds["q"]), float(f["r"]) - float(ds["r"])):
			return false
	return true


func _search(api, A, T, ds: Dictionary, playable: Dictionary) -> Dictionary:
	var R = api.R
	var cands: Array = []
	for k in playable:
		var c := _qr(k)
		var d := _hex_dist(c["q"], c["r"], float(ds["q"]), float(ds["r"]))
		if d >= 5 and d <= 6 and R.terr(c["q"], c["r"]) == null and disc_clear(c["q"] - float(ds["q"]), c["r"] - float(ds["r"])):
			cands.append([d, int(c["q"]), int(c["r"])])
	cands.sort()
	var a0 := {"q": A["q"], "r": A["r"], "facing": A["facing"]}
	for c in cands:
		T["q"] = float(c[1])
		T["r"] = float(c[2])
		for tf in 6:
			T["facing"] = float(tf)
			if not _foot_free(R, T, playable) or not _foot_disc_clear(R, T, ds):
				continue
			var starts: Array = []
			for k in playable:
				var s := _qr(k)
				var sd := _hex_dist(s["q"], s["r"], T["q"], T["r"])
				if sd >= 5 and sd <= 7 and R.terr(s["q"], s["r"]) == null and disc_clear(s["q"] - float(ds["q"]), s["r"] - float(ds["r"])):
					# nearest the dead star first, so the battle camera between the two ships keeps the Hollow Sun in frame
					starts.append([_hex_dist(s["q"], s["r"], float(ds["q"]), float(ds["r"])), sd, int(s["q"]), int(s["r"])])
			starts.sort()
			for s in starts:
				A["q"] = float(s[2])
				A["r"] = float(s[3])
				A["facing"] = float(_facing_toward(R, A, T))
				if not _foot_free(R, A, playable) or _overlap(R, A, T):
					continue
				var hit := _search_from(api, A, T, playable)
				if not hit.is_empty():
					return hit
	A["q"] = a0["q"]
	A["r"] = a0["r"]
	A["facing"] = a0["facing"]
	return {}


# the first (cheapest, then q, r, f) reach state of the Vigil that is a three-hex bend and lets a Sear battery hit the
# Prism's starboard shield
func _search_from(api, A, T, _playable: Dictionary) -> Dictionary:
	var states: Array = api.reach(att_id)
	states.sort_custom(func(x, y):
		return [int(x["cost"]), int(x["q"]), int(x["r"]), int(x["f"])] < [int(y["cost"]), int(y["q"]), int(y["r"]), int(y["f"])])
	var weapons: Array = A["weapons"]
	for st in states:
		if not _bend_ok(st, int(A["facing"])):
			continue
		# a broadside across open space: at least three hexes between the two ships at the end of the move
		if _hex_dist(float(st["q"]), float(st["r"]), float(T["q"]), float(T["r"])) < 3:
			continue
		# Neon on run 1: the Hollow Sun's tilted disc sliced the Vigil at the end of the move; every hex it flies through
		# stays clear of the disc (the disc passes below the ships there, so the close camera sees it behind them)
		if not _path_disc_clear(st["path"]):
			continue
		for wi in weapons.size():
			if str(weapons[wi].get("k", weapons[wi].get("kind", ""))) != "battery":
				continue
			var p: Dictionary = api.preview_fire_at(att_id, wi, tgt_id, st)
			if bool(p.get("bears", false)) and int(p.get("quad", -1)) == STARBOARD:
				return {"state": st, "weapon": wi}
	return {}


static func _facing_toward(R, A, T) -> int:
	var best := 0
	var bd := INF
	for f in 6:
		var d: Array = R.DIRS[f]
		var nq := float(A["q"]) + float(d[0]) * 3.0
		var nr := float(A["r"]) + float(d[1]) * 3.0
		var dist := float(_hex_dist(nq, nr, float(T["q"]), float(T["r"])))
		if dist < bd:
			bd = dist
			best = f
	return best


static func _foot_free(R, u, playable: Dictionary) -> bool:
	for f in R.footOf(u):
		if not playable.has(_key(f["q"], f["r"])) or R.terr(f["q"], f["r"]) != null:
			return false
	return true


static func _overlap(R, u, v) -> bool:
	var vk := {}
	for f in R.footOf(v):
		vk[_key(f["q"], f["r"])] = true
	for f in R.footOf(u):
		if vk.has(_key(f["q"], f["r"])) or _hex_dist(f["q"], f["r"], v["q"], v["r"]) < 2:
			return true
	return false


# a free hex next to c, off the kept hexes, the one farthest from `away` (ties: the first in DIRS order)
static func _side_hex(R, c: Dictionary, keep: Dictionary, playable: Dictionary, away: Dictionary) -> String:
	var best := ""
	var bd := -1
	for d in R.DIRS:
		var q := float(c["q"]) + float(d[0])
		var r := float(c["r"]) + float(d[1])
		var k := _key(q, r)
		if keep.has(k) or not playable.has(k) or R.terr(q, r) != null:
			continue
		var dd := _hex_dist(q, r, float(away["q"]), float(away["r"]))
		if dd > bd:
			bd = dd
			best = k
	return best


func _foot_clear(R, u, zone: Dictionary, playable: Dictionary, me) -> bool:
	var occ: Dictionary = R.occMap()
	for f in R.footOf(u):
		var k := _key(f["q"], f["r"])
		if zone.has(k) or not playable.has(k) or R.blocks(R.terr(f["q"], f["r"])):
			return false
		if occ.has(k) and occ[k] != me:
			return false
	return true


# the nearest hex (rings out from where the rules deployed it) where the whole ship fits clear of the zone
func _nearest_clear(R, u, zone: Dictionary, playable: Dictionary) -> Dictionary:
	var q0 := float(u["q"])
	var r0 := float(u["r"])
	for ring in range(1, 30):
		var ring_hexes: Array = []
		for k in playable:
			var c := _qr(k)
			if _hex_dist(c["q"], c["r"], q0, r0) == ring:
				ring_hexes.append([int(c["q"]), int(c["r"])])
		ring_hexes.sort()
		for h in ring_hexes:
			u["q"] = float(h[0])
			u["r"] = float(h[1])
			if _foot_clear(R, u, zone, playable, u):
				return {"q": h[0], "r": h[1]}
	u["q"] = q0
	u["r"] = r0
	return {}


func _setup_part() -> bool:
	var API_S = load("res://rules/battle_api.gd")
	var rows := {}
	for with_crowd in [false, true]:
		var api = API_S.new()
		var e: String = api.load_rules()
		if e != "":
			return _sl_fail(e)
		api.new_battle_scenario(scenario(with_crowd), SLICE_SEED)
		var l := place_slice(api, with_crowd)
		rows["crowd" if with_crowd else "solo"] = l
		if not bool(l.get("ok", false)):
			_write_json("slice_setup.json", rows)
			return _sl_fail(str(l.get("error", "placement failed")))
	_write_json("slice_setup.json", rows)
	_sl_log("setup: solo and crowd placed; move %s" % str(rows["solo"]["move"]["path"]).left(240))
	return true


# ------------------------------------------------------------------------------------------------ building

func _slice_build(name: String) -> bool:
	if host == null:
		host = StageHost.new()
		add_child(host)
	# Fixture search uses rules previews. Keep that cost outside the game's load clock.
	var api = API.new()
	var error: String = api.load_rules()
	if error != "":
		return _sl_fail(error)
	var sc := scenario(crowd)
	api.new_battle_scenario(sc, SLICE_SEED)
	layout = place_slice(api, crowd)
	if not bool(layout.get("ok", false)):
		return _sl_fail("placement: " + str(layout.get("error", "")))
	await get_tree().process_frame
	HULL.reset_late()
	_load_frames = []
	_load_last = Time.get_ticks_usec()
	_load_on = true
	stage = "building " + name
	LoadClock.click("slice " + name)
	var started := _load_last
	var keys := {"quality": str(args.get("env-quality", "max")), "no-tips": true, "nebula_wake": "false"}
	var previous = b
	b = host._battle_node(keys)
	if b == null or b != host.stage_battle or (previous != null and previous != b):
		return _sl_fail("the same battle stage is required for every session")
	b.external = true
	b.battle_cfg = sc
	host._enter_battle(b)
	b.tips_off = true
	b.begin_with(api)
	while not b._ready_for_input() or LoadClock.active:
		if not b.errors.is_empty() or Time.get_ticks_usec() - started > build_wait_usec:
			return _sl_fail("%s did not reach first order (%s, %s)" % [name, b.load_phase, b.errors])
		await get_tree().process_frame
	_load_on = false
	build_ms = (Time.get_ticks_usec() - started) / 1000.0
	if not b.views.has(att_id) or not b.views.has(tgt_id):
		return _sl_fail("the battle has no view for the Vigil or the Prism")
	b.cam.input_enabled = false
	b.cam.keyboard_enabled = false
	b.set_process_unhandled_input(false)
	b.set_process_input(false)
	b.cine = "off"
	side_ids = {"player": [], "enemy": []}
	fac_of.clear()
	for u in b.V.get("units", []):
		var id := str(u["id"])
		if id in [att_id, tgt_id] or u.get("squadron", false) or not b.views.has(id):
			continue
		side_ids[u["side"]].append(id)
		fac_of[id] = str(u["fac"])
	if crowd and (fac_of.size() != 18 or capital_ids.size() != 2):
		return _sl_fail("expected 18 background ships including two capitals, got " + str(fac_of))
	stage = "playing " + name
	_sl_log("%s ready on stage battle %d" % [name, b.stage_battles])
	return true


func _park() -> bool:
	host._park_stage(b, {})
	var deadline := Time.get_ticks_usec() + build_wait_usec
	while host.retire_pending():
		if Time.get_ticks_usec() >= deadline:
			return _sl_fail("stage retirement timed out")
		await get_tree().process_frame
	if not is_instance_valid(b) or host.stage_battle != b or not b.stage_parked:
		return _sl_fail("the battle stage was dropped during retirement")
	for k in 10:
		await get_tree().process_frame
	return true


func _codes() -> Dictionary:
	return {"att": str(b.views[att_id].code) if b.views.has(att_id) else "", "tgt": str(b.views[tgt_id].code) if b.views.has(tgt_id) else ""}


func _unit_view(id: String) -> Dictionary:
	for u in b.V.get("units", []):
		if str(u["id"]) == id:
			return u
	return {}


func _weapon(id: String, wi: int) -> Dictionary:
	var w: Array = _unit_view(id).get("weapons", [])
	return w[wi] if wi >= 0 and wi < w.size() else {}


func _lance_index() -> int:
	var w: Array = _unit_view(att_id).get("weapons", [])
	for i in w.size():
		if str(w[i].get("kind", "")) == "lance":
			return i
	return -1


# a volley the battle's own way (battle.gd passes the rules weapon's kind, id and index)
func _fire(wi: int, hits: Array, quad := -1) -> Dictionary:
	var w := _weapon(att_id, wi)
	var shots := []
	for h in hits:
		shots.append(true)
	var opts := {"weapon_id": str(w.get("id", "")), "slot": wi, "shots": shots, "hits": hits}
	if quad >= 0:
		opts["quad"] = quad
	return b.gfx.volley(att_id, str(w.get("kind", "battery")), tgt_id, opts)


static func _shield_hits(n: int) -> Array:
	var h := []
	for i in n:
		h.append({"shield": 8, "hull": 0, "section": "mid", "crit": false})
	return h


static func _hull_hits(n: int) -> Array:
	var h := []
	var secs := ["mid", "prow", "mid", "eng"]
	for i in n:
		h.append({"shield": 0, "hull": 9, "section": secs[i % 4], "crit": false})
	return h


# the rules view of the Prism, with its shields down (and, for the wound, its hull at 55%, mid section at 35%)
func _tgt_state(wounded: bool) -> Dictionary:
	var u: Dictionary = _unit_view(tgt_id).duplicate(true)
	if u.is_empty():
		return {}
	u["sh"] = [0, 0, 0, 0]
	u["shp"] = 0
	if u.get("sec") == null:
		u["sec"] = {}
	if wounded:
		u["hp"] = float(u["maxHp"]) * 0.55
		var fr := {"prow": 0.65, "mid": 0.35, "eng": 0.65}
		for s in fr:
			if u["sec"].has(s):
				u["sec"][s]["hp"] = float(u["sec"][s]["max"]) * fr[s]
	return u


# ------------------------------------------------------------------------------------------------ beats

func _beats_part() -> bool:
	if DisplayServer.get_name() != "headless" and RenderingServer.get_current_rendering_method() != "forward_plus":
		_sl_log("WARNING not Forward+: pictures are a direction check only")
	if not await _slice_build("beats"):
		_write_json("slice_beats.json", sl_report)
		return false
	if PG.stop_if_any():
		return _sl_fail("a ship drew as a placeholder block (no built hull)")
	var fx = b.gfx
	if fx == null:
		return _sl_fail("the battle has no effects system")
	if args.has("env-quality"):
		fx.quality = "max"
	b.hud.visible = false
	_start_flashes(fx)
	fx.manual = true
	fx.rng.seed = 11
	seed(2070)
	rng.seed = 2070
	DirAccess.make_dir_recursive_absolute(out.path_join("beats"))
	sl_report = {"commit": str(args.get("commit", "")), "godot": Engine.get_version_info().get("string", ""),
		"adapter": RenderingServer.get_video_adapter_name(), "renderer": RenderingServer.get_current_rendering_method(),
		"crowd": crowd, "layout": layout, "codes": _codes(), "cameras": CAMS, "camera_b": CAM_B, "fov": CAM_FOV,
		"stills": [], "events": [], "warnings": [],
		"bench_sha256": FileAccess.get_sha256("res://bench/slice_vigil_prism.gd")}
	if _codes()["att"] != ATT_CODE or _codes()["tgt"] != TGT_CODE:
		return _sl_fail("unexpected hull codes: " + str(_codes()))
	var cap_deaths: Array = []
	for i in capital_ids.size():
		cap_deaths.append({"id": capital_ids[i], "step": 520 + 260 * i, "done": false})
	# Neon on run 1: the background fleet holds fire until the plan stills are taken (a beam crossed the plan frame)
	var clock := {"step": 0, "caps": cap_deaths, "crowd_fire": false}
	await _ticks(clock, 60)
	# 1 plan: the Vigil picked, the battle's own reach floor shown
	b.select(att_id)
	await _ticks(clock, 30)
	await _capture(0, clock)
	b.hud.visible = true
	await _still_one("1_plan_hud__c170.png", _pair_focus(), 170.0)
	b.hud.visible = false
	clock["crowd_fire"] = true
	# 2 the move, through the battle's command path
	var mv: Dictionary = layout.get("move", {})
	var sv = b.views[att_id]
	var y0: float = sv.global_rotation.y
	var y_end: float = SV.yaw_of(int(mv.get("f", 0)))
	var turn: float = absf(angle_difference(y0, y_end))
	var moved: bool = b._cmd(func(): return b.api.move(att_id, mv))
	if not moved:
		return _sl_fail("the rules refused the slice move")
	_event(clock, "move")
	var caught := false
	var frames := 0
	while (b.busy or sv.burning()) and frames < 900:
		await _ticks(clock, 1)
		frames += 1
		if not caught and turn > 0.01 and absf(angle_difference(y0, sv.global_rotation.y)) >= turn * 0.5:
			caught = true
			await _capture(1, clock)
	if not caught:
		sl_report["warnings"].append("the bend was never half turned while the move played; mid-turn taken at its end")
		await _capture(1, clock)
	sl_report["move_frames"] = frames
	await _ticks(clock, 45)
	var bw := int(layout.get("broadside", 1))
	# 3 and 4: the broadside into the starboard shield
	var t0: float = fx.now
	var v1: Dictionary = _fire(bw, _shield_hits(5), STARBOARD)
	_event(clock, "first_volley")
	var imp: Array = v1.get("impacts", [])
	var first: float = float(imp[0]) if not imp.is_empty() else 0.6
	if imp.is_empty():
		sl_report["warnings"].append("the first volley reported no impact time; 0.6 s used")
	# Neon on run 1: half way to the first impact the bolts had left the close frame. Take the fire beat as the third
	# gun of the broadside goes off (muzzles lit, the first bolts just clear of the hull), always before the first impact.
	var fires: Array = (v1.get("fires", []) as Array).duplicate()
	fires.sort()
	var t_fire: float = float(fires[mini(2, fires.size() - 1)]) + 0.05 if not fires.is_empty() else first * 0.25
	t_fire = clampf(t_fire, 0.03, maxf(0.03, first - 0.05))
	sl_report["fire_beat_after_s"] = snappedf(t_fire, 0.001)
	await _until(clock, t0 + t_fire)
	await _capture(2, clock)
	await _until(clock, t0 + first + 0.09)
	await _capture(3, clock)
	await _until(clock, t0 + (float(imp[-1]) if not imp.is_empty() else first) + 0.8)
	# 5: the second volley breaks the shield on its first impact
	var t1: float = fx.now
	var v2: Dictionary = _fire(bw, _shield_hits(5), STARBOARD)
	var imp2: Array = v2.get("impacts", [])
	await _until(clock, t1 + (float(imp2[0]) if not imp2.is_empty() else 0.6))
	fx.sync_ship(tgt_id, _tgt_state(false))
	fx.shield_break(tgt_id, STARBOARD)
	_event(clock, "first_shield_break")
	var tb: float = fx.now
	await _until(clock, tb + 0.25)
	await _capture(4, clock)
	await _until(clock, tb + 1.2)
	# 6: the bow lance on the midship, then the wound
	var li := _lance_index()
	if li < 0:
		return _sl_fail("the Vigil has no lance")
	var t2: float = fx.now
	var v3: Dictionary = _fire(li, _hull_hits(1))
	var imp3: Array = v3.get("impacts", [])
	var hit3: float = t2 + (float(imp3[0]) if not imp3.is_empty() else 0.6)
	await _until(clock, hit3 + 0.6)
	fx.sync_ship(tgt_id, _tgt_state(true))
	_event(clock, "first_wound")
	var ts = fx.ship(tgt_id)
	var guard := 0
	while ts != null and fx.now <= float(ts.busy_until) + 0.1 and guard < 480:
		await _ticks(clock, 1)
		guard += 1
	await _damage_done(tgt_id, "wound")
	await _until(clock, hit3 + 1.5)
	await _capture(5, clock)
	# 7: a last broadside, then the battle's own death
	var t3: float = fx.now
	var v4: Dictionary = _fire(bw, _hull_hits(5))
	var imp4: Array = v4.get("impacts", [])
	await _until(clock, t3 + (float(imp4[0]) if not imp4.is_empty() else 0.6) + 0.3)
	# Neon on run 1: solo broke in two and crowd in three. The death read a hull whose damage rebuild was still on a
	# worker thread (its labelled layout then decides) in one run and not the other. Finish the rebuild with the effect
	# clock held, then ask for the two-piece break the look bench and breakup_check force (fx_death.gd _pick_breakup).
	await _damage_done(tgt_id, "death")
	var tsd = fx.ship(tgt_id)
	if tsd != null:
		tsd.set_meta("breakup_force", "two")
	b._play_death({"unit": tgt_id, "cause": "big"})
	_event(clock, "first_death")
	var core := -1.0
	guard = 0
	while guard < 600:
		var sh = fx.ship(tgt_id)
		if sh != null and not bool(sh.get("death_core_pending")):
			core = float(fx.death_core_at(tgt_id))
			if core >= 0.0 and fx.now >= core + 0.1:
				break
		await _ticks(clock, 1)
		guard += 1
	if core < 0.0:
		sl_report["warnings"].append("the death core time never came; breakup taken %d frames after the kill" % guard)
	await _capture(6, clock)
	var sh2 = fx.ship(tgt_id)
	var split_t: float = float(sh2.get_meta("death_split", maxf(core, fx.now))) if sh2 != null else fx.now
	sl_report["death"] = {"core": core, "split": split_t, "breakup": str(sh2.get_meta("death_breakup", "")) if sh2 != null else "", "breakup_asked": "two"}
	await _until(clock, maxf(split_t, core) + 2.0)
	await _capture(7, clock)
	sl_report["flash"] = _flash_busiest(fx)
	sl_report["late_shaders"] = HULL.late_shader_count()
	sl_report["late_shader_names"] = HULL.late_shader_names()
	sl_report["hollow_sun"] = _sun_on_screen()
	sl_report["structural_only"] = DisplayServer.get_name() == "headless"
	if not sl_report["structural_only"]:
		_sheets()
	_write_json("slice_beats.json", sl_report)
	if not _cells_missing.is_empty() or not cap_deaths.all(func(c): return c["done"]):
		return _sl_fail("incomplete beat frames or missing capital deaths")
	if not caught or core < 0.0 or sl_report.death.breakup != "two" or not sl_report.hollow_sun.on_screen:
		return _sl_fail("missed mid-turn, two-piece breakup or Hollow Sun framing")
	_sl_log("beats done: %d camera samples, %d warnings" % [sl_report["stills"].size(), sl_report["warnings"].size()])
	return true


# The target's damage rebuild runs on a worker thread. Wait for it on drawn frames with the effect clock held (nothing
# moves), then apply it (flush_damage), so a beat never reads a half-built hull and the flush never hits its deadline.
func _damage_done(id: String, why: String) -> void:
	var fx = b.gfx
	var s = fx.ship(id)
	var t0 := Time.get_ticks_msec()
	var rounds := 0
	while s != null and is_instance_valid(s) and s.damage_pending() and Time.get_ticks_msec() - t0 < 60000:
		if WorkerThreadPool.is_task_completed(int(s._dmg_task)):
			s.flush_damage(fx)
			rounds += 1
		await get_tree().process_frame
	var waited := Time.get_ticks_msec() - t0
	if s != null and is_instance_valid(s) and s.damage_pending():
		sl_report["warnings"].append("%s: the damage rebuild of %s was still running after %d ms" % [why, id, waited])
	sl_report.get_or_add("damage_waits", []).append({"at": why, "ms": waited, "applied": rounds})


func _event(clock: Dictionary, what: String) -> void:
	sl_report["events"].append({"what": what, "step": int(clock["step"]), "fx_time": snappedf(float(b.gfx.now), 0.0001),
		"late_shaders": HULL.late_shader_count()})


# one fixed effect step a drawn frame; the crowd fires every 21 steps and the capitals die on their steps
func _ticks(clock: Dictionary, n: int) -> void:
	var fx = b.gfx
	for k in n:
		_settle(fx)
		var st := int(clock["step"])
		if crowd and st % 21 == 0 and bool(clock.get("crowd_fire", true)):
			_volley()
		for c in clock["caps"]:
			if not bool(c["done"]) and st >= int(c["step"]) and fx.ships.has(str(c["id"])):
				c["done"] = true
				b._play_death({"unit": str(c["id"]), "cause": "big"})
				side_ids["player"].erase(str(c["id"]))
				side_ids["enemy"].erase(str(c["id"]))
				_event(clock, "capital_death " + str(c["id"]))
		fx.step(STEP)
		clock["step"] = st + 1
		await get_tree().process_frame


func _until(clock: Dictionary, t: float) -> void:
	var guard := 0
	while b.gfx.now + 1e-4 < t and guard < 1200:
		await _ticks(clock, 1)
		guard += 1


func _pair_focus() -> Vector3:
	var p: Vector3 = (b._pos(att_id) + b._pos(tgt_id)) * 0.5
	return Vector3(p.x, 0, p.z)


func _ship_focus(id: String) -> Vector3:
	var s = b.gfx.ship(id) if b.gfx != null else null
	if s != null and s.hull != null:
		return s.to_world(s.hull.c)
	return b._pos(id)


func _set_cam(focus: Vector3, r: float) -> void:
	b.cam.a = -PI / 2.0
	b.cam.b = CAM_B
	b.cam.r = r
	b.cam.fov = CAM_FOV
	# Neon on run 1: the close camera aims at the hull's own height (a lifted hull sat above the frame when y went to 0);
	# the pair focus at camera 170 already sits on the board plane
	b.cam.t = focus
	b.cam.snap()


# both cameras on the same effect time (camera 26 is one drawn frame later: the effect clock does not move between them)
func _capture(i: int, clock: Dictionary) -> void:
	var beat: Array = BEATS[i]
	for c in CAMS:
		var focus: Vector3 = _pair_focus() if int(c) == 170 else _ship_focus(att_id if beat[2] == "att" else tgt_id)
		if int(c) != 170 and beat[0] == "fire":
			# the broadside's side of the Vigil: a few units toward the Prism, so the muzzles and the outgoing bolts share the frame
			var to_t: Vector3 = _ship_focus(tgt_id) - focus
			to_t.y = 0.0
			if to_t.length() > 0.01:
				focus += to_t.normalized() * 6.0
		var name := "%d_%s__c%d.png" % [i + 1, beat[0], int(c)]
		await _still_one(name, focus, float(c))
		sl_report["stills"].append({"beat": beat[0], "label": beat[1], "camera": int(c), "file": "beats/" + name,
			"step": int(clock["step"]), "fx_time": snappedf(float(b.gfx.now), 0.0001), "focus": [focus.x, focus.y, focus.z]})


func _still_one(name: String, focus: Vector3, r: float) -> void:
	_set_cam(focus, r)
	await get_tree().process_frame
	await _post()
	if DisplayServer.get_name() == "headless":
		return
	var img := get_viewport().get_texture().get_image()
	if img == null or img.is_empty() or preload("res://tools/picture_provenance.gd").save_png(img, out.path_join("beats").path_join(name), PICTURE.capture_stage()) != OK:
		_cells_missing.append(name)


# where the Hollow Sun's well lands in the battle camera's frame, centred between the two ships
func _sun_on_screen() -> Dictionary:
	if b.world == null or not b.world.has_method("well_position"):
		return {"on_screen": false, "why": "no well"}
	_set_cam(_pair_focus(), 170.0)
	var w: Vector3 = b.world.well_position()
	var px: Vector2 = b.cam.unproject_position(w)
	var vs: Vector2 = get_viewport().get_visible_rect().size
	var on: bool = not b.cam.is_position_behind(w) and px.x >= 0.0 and px.y >= 0.0 and px.x <= vs.x and px.y <= vs.y
	return {"on_screen": on, "pixel": [snappedf(px.x, 0.1), snappedf(px.y, 0.1)], "viewport": [vs.x, vs.y]}


func _label(img: Image, text: String) -> void:
	PICTURE._context()
	if PICTURE._glyphs.is_empty():
		return
	var strip: Image = PICTURE._strip_lines([text] as Array[String], img.get_width())
	strip.convert(img.get_format())
	img.blit_rect(strip, Rect2i(Vector2i.ZERO, strip.get_size()), Vector2i(8, 8))


# one cell a beat: the whole frame fitted into the cell at every camera
func _cell(path: String, _cam_r: int, size: Vector2i, label: String) -> Image:
	var img := Image.load_from_file(path)
	var cell := Image.create_empty(size.x, size.y, false, Image.FORMAT_RGB8)
	if img == null or img.is_empty():
		_cells_missing.append(path)
		cell.fill(Color(0.3, 0, 0))
		_label(cell, label + " (missing)")
		return cell
	img.convert(Image.FORMAT_RGB8)
	# Neon look_3068r2: a fixed 1 to 1 centre crop at camera 170 cut both ships off once the pair moved apart. Every
	# camera now fits the whole frame into the cell (letterboxed); the native frames keep the full-size detail.
	var k := minf(float(size.x) / float(img.get_width()), float(size.y) / float(img.get_height()))
	var w := maxi(1, int(round(float(img.get_width()) * k)))
	var h := maxi(1, int(round(float(img.get_height()) * k)))
	img.resize(w, h, Image.INTERPOLATE_LANCZOS)
	cell.blit_rect(img, Rect2i(Vector2i.ZERO, Vector2i(w, h)), Vector2i((size.x - w) / 2, (size.y - h) / 2))
	_label(cell, label)
	return cell


func _sheets() -> void:
	for c in CAMS:
		var sheet := Image.create_empty(SHEET_CELL.x * 4, SHEET_CELL.y * 2, false, Image.FORMAT_RGB8)
		for i in BEATS.size():
			var beat: Array = BEATS[i]
			var path := out.path_join("beats").path_join("%d_%s__c%d.png" % [i + 1, beat[0], int(c)])
			var cell := _cell(path, int(c), SHEET_CELL, "V16_37 / I15_11  %s  cam %d  %s" % [beat[1], int(c), "crowd" if crowd else "solo"])
			sheet.blit_rect(cell, Rect2i(Vector2i.ZERO, SHEET_CELL), Vector2i((i % 4) * SHEET_CELL.x, (i / 4) * SHEET_CELL.y))
		if preload("res://tools/picture_provenance.gd").save_png(sheet, out.path_join("sheet_c%d.png" % int(c)), PICTURE.capture_stage(), true) != OK:
			_write_failed = true


# ------------------------------------------------------------------------------------------------ compare

func _compare_part() -> bool:
	var before := str(args.get("before", ""))
	var after := str(args.get("after", ""))
	if before == "" or after == "":
		return _sl_fail("compare needs --before DIR and --after DIR")
	var rb := _read_json(before.path_join("slice_beats.json"))
	var ra := _read_json(after.path_join("slice_beats.json"))
	var d := out.path_join("compare")
	DirAccess.make_dir_recursive_absolute(d)
	var made := 0
	_cells_missing.clear()
	for i in BEATS.size():
		var beat: Array = BEATS[i]
		for c in CAMS:
			var name := "%d_%s__c%d.png" % [i + 1, beat[0], int(c)]
			var pair := Image.create_empty(COMPARE_CELL.x * 2, COMPARE_CELL.y, false, Image.FORMAT_RGB8)
			var left := _cell(before.path_join("beats").path_join(name), int(c), COMPARE_CELL, "control %s  %s  cam %d" % [str(rb.get("commit", "")).left(8), beat[1], int(c)])
			var right := _cell(after.path_join("beats").path_join(name), int(c), COMPARE_CELL, "slice %s  %s  cam %d" % [str(ra.get("commit", "")).left(8), beat[1], int(c)])
			pair.blit_rect(left, Rect2i(Vector2i.ZERO, COMPARE_CELL), Vector2i.ZERO)
			pair.blit_rect(right, Rect2i(Vector2i.ZERO, COMPARE_CELL), Vector2i(COMPARE_CELL.x, 0))
			if preload("res://tools/picture_provenance.gd").save_png(pair, d.path_join(name), PICTURE.capture_stage(), true) == OK:
				made += 1
	_sl_log("compare: %d pairs in %s" % [made, d])
	# Artoo 18:04: a pair with a placeholder side is not a comparison. Keep the pictures for diagnosis, but the part fails
	# (exit 1) and INCOMPLETE.txt names every source frame that was missing or unreadable.
	var gone := d.path_join("INCOMPLETE.txt")
	if not _cells_missing.is_empty():
		var f := FileAccess.open(gone, FileAccess.WRITE)
		if f != null:
			f.store_string("\n".join(PackedStringArray(_cells_missing)) + "\n")
			f.close()
		_sl_log("compare INCOMPLETE: %d source frames missing or unreadable: %s" % [_cells_missing.size(), ", ".join(PackedStringArray(_cells_missing))])
		return false
	if FileAccess.file_exists(gone):
		DirAccess.remove_absolute(gone)
	return made == BEATS.size() * CAMS.size()


# ------------------------------------------------------------------------------------------------ silhouette (Neon gate 2)

const HT := preload("res://render/hull_table.gd")
const SIL_FRAME := Vector2i(1920, 1080)
const SIL_CROP := Vector2i(640, 360)   # the middle of the frame, never scaled: paint_sheet.py cam170's own 640 x 360

# Neon gate 2: each slice hull as the battle draws it (the built ship view's meshes, with every scale the game applies),
# broadside at camera 170 (pitch 0.98, fov 45) on black, white and unlit. tools/pc/jobs/slice_cam170_silhouette.py
# then renders the same installed glb with paint_sheet.py's cam170 camera in Blender and writes the overlay and lengths.
func _silhouette_part() -> bool:
	if DisplayServer.get_name() == "headless":
		return _sl_fail("the silhouette part draws: run it windowed")
	if not await _slice_build("silhouette"):
		return false
	var d := out.path_join("silhouette")
	DirAccess.make_dir_recursive_absolute(d)
	var rep := {"commit": str(args.get("commit", "")), "godot": Engine.get_version_info().get("string", ""),
		"mask_format": "raw bytes, one a pixel (255 lit, 0 empty), rows top first, crop size", "camera": {"r": 170.0, "b": CAM_B, "fov": CAM_FOV, "frame": [SIL_FRAME.x, SIL_FRAME.y], "crop": [SIL_CROP.x, SIL_CROP.y]},
		"ships": []}
	for id in [att_id, tgt_id]:
		var sv = b.views.get(id)
		if sv == null:
			return _sl_fail("no ship view for " + str(id))
		var u := _unit_view(id)
		var code := str(sv.code)
		var cls := str(u.get("cls", ""))
		var row: Dictionary = await godot_silhouette(self, sv, d.path_join("%s_godot_c170.mask" % code), d.path_join("%s_godot_c170.png" % code))
		if row.is_empty():
			return _sl_fail("could not draw the silhouette of " + code)
		row.merge({"code": code, "cls": cls, "class_length": HT.length_for(code, cls), "drawn_length": HT.drawn_length(code, cls),
			"view_L": float(sv.L), "mask": "%s_godot_c170.mask" % code, "picture": "%s_godot_c170.png" % code})
		rep["ships"].append(row)
		_sl_log("silhouette %s: %d px long, %d px tall at camera 170 (drawn length %.2f)" % [code, int(row["length_px"]), int(row["height_px"]), float(row["drawn_length"])])
	var f := FileAccess.open(d.path_join("silhouette_godot.json"), FileAccess.WRITE)
	if f == null:
		return _sl_fail("could not write silhouette_godot.json")
	f.store_string(JSON.stringify(rep, "  ") + "\n")
	f.close()
	return true


static func godot_silhouette(host: Node, sv: Node3D, mask_path: String, picture_path: String) -> Dictionary:
	var vp := SubViewport.new()
	vp.size = SIL_FRAME
	vp.own_world_3d = true
	vp.transparent_bg = false
	vp.msaa_3d = Viewport.MSAA_DISABLED
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	host.add_child(vp)
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color.BLACK
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	we.environment = env
	vp.add_child(we)
	var root := Node3D.new()
	vp.add_child(root)
	var white := StandardMaterial3D.new()
	white.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	white.albedo_color = Color.WHITE
	white.cull_mode = BaseMaterial3D.CULL_DISABLED
	# the hull's meshes about the view's own origin, its yaw taken out: every scale the battle draws it with is kept
	var unyaw := Transform3D(Basis(Vector3.UP, -sv.global_rotation.y), Vector3.ZERO) * Transform3D(Basis(), -sv.global_position)
	var src: Node = sv.hull if sv.hull != null else sv
	var box := AABB()
	var first := true
	var n := 0
	for mi in src.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		if m == null or m.mesh == null or not m.is_visible_in_tree():
			continue
		var c := MeshInstance3D.new()
		c.mesh = m.mesh
		c.transform = unyaw * m.global_transform
		c.material_override = white
		c.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(c)
		var wb: AABB = c.transform * m.mesh.get_aabb()
		box = wb if first else box.merge(wb)
		first = false
		n += 1
	if n == 0:
		vp.queue_free()
		return {}
	# broadside: the long axis across the screen, its middle on the camera's target
	var yaw := 0.0 if box.size.x >= box.size.z else PI / 2.0
	root.transform = Transform3D(Basis(Vector3.UP, yaw), Vector3.ZERO) * Transform3D(Basis(), -box.get_center())
	var cam := Camera3D.new()
	cam.fov = CAM_FOV
	cam.near = 1.0
	cam.far = 2000.0
	vp.add_child(cam)
	var a := -PI / 2.0
	cam.look_at_from_position(Vector3(cos(a) * sin(CAM_B), cos(CAM_B), -sin(a) * sin(CAM_B)) * 170.0, Vector3.ZERO, Vector3.UP)
	cam.current = true
	for k in 4:
		await RenderingServer.frame_post_draw
	var img := vp.get_texture().get_image()
	vp.queue_free()
	if img == null or img.is_empty():
		return {}
	img.convert(Image.FORMAT_RGB8)
	var crop := img.get_region(Rect2i((SIL_FRAME - SIL_CROP) / 2, SIL_CROP))
	# Artoo on dd96ca70: the stamp strip lies over a picture's bottom rows, so the measured mask is a raw file, never
	# a stamped picture; the shareable copy carries its stamp below the frame (footer)
	var ext := silhouette_extent(crop)
	if write_mask(crop, mask_path) != OK:
		return {}
	if preload("res://tools/picture_provenance.gd").save_png(crop, picture_path, PICTURE.capture_stage(), true) != OK:
		return {}
	return {"meshes": n, "length_px": ext["w"], "height_px": ext["h"], "box": [ext["x0"], ext["y0"], ext["x1"], ext["y1"]],
		"clipped": clipped(ext, crop.get_size())}


# a silhouette that touches the crop's edge (or is empty) is cut off: its length is not measured
static func clipped(ext: Dictionary, size: Vector2i) -> bool:
	return int(ext["w"]) == 0 or int(ext["x0"]) <= 0 or int(ext["y0"]) <= 0 or int(ext["x1"]) >= size.x - 1 or int(ext["y1"]) >= size.y - 1


# the measured mask: one byte a pixel (255 where over half white), rows top first, no header (the size is SIL_CROP)
static func write_mask(img: Image, path: String) -> Error:
	var g := img.duplicate() as Image
	g.convert(Image.FORMAT_L8)
	var data := g.get_data()
	for i in data.size():
		data[i] = 255 if data[i] > 127 else 0
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_buffer(data)
	f.close()
	return OK


static func read_mask(path: String, size: Vector2i) -> Image:
	if not FileAccess.file_exists(path):
		return null
	var data := FileAccess.get_file_as_bytes(path)
	if data.size() != size.x * size.y:
		return null
	return Image.create_from_data(size.x, size.y, false, Image.FORMAT_L8, data)


# Blender's mask against Godot's for one hull: lengths, the difference, and the overlay (Blender red, Godot cyan, white
# where they agree, a thin line at each end of each length). A clipped or empty silhouette leaves the length unmeasured.
static func silhouette_compare(godot_mask: Image, blender_mask: Image, bar_pct: float) -> Dictionary:
	var size := godot_mask.get_size()
	var eg := silhouette_extent(godot_mask)
	var eb := silhouette_extent(blender_mask)
	var over := Image.create_empty(size.x, size.y, false, Image.FORMAT_RGB8)
	for y in size.y:
		for x in size.x:
			var bl := blender_mask.get_pixel(x, y).r > 0.5
			var gl := godot_mask.get_pixel(x, y).r > 0.5
			if bl or gl:
				over.set_pixel(x, y, Color(1.0 if bl else 0.0, 0.9 if gl else 0.0, 0.9 if gl else 0.0))
	for e in [[eb, Color(1.0, 0.25, 0.25)], [eg, Color(0.25, 0.95, 0.95)]]:
		var ex: Dictionary = e[0]
		if int(ex["w"]) > 0:
			for x in [int(ex["x0"]), int(ex["x1"])]:
				for y in size.y:
					over.set_pixel(x, y, over.get_pixel(x, y).lerp(e[1], 0.6))
	var cut_g := clipped(eg, size)
	var cut_b := clipped(eb, size)
	var row := {"godot_px": eg["w"], "blender_px": eb["w"], "godot_h_px": eg["h"], "blender_h_px": eb["h"],
		"godot_clipped": cut_g, "blender_clipped": cut_b, "measured": not cut_g and not cut_b, "diff_pct": null, "within_bar": null}
	if row["measured"]:
		var pct := (float(eb["w"]) - float(eg["w"])) / float(eg["w"]) * 100.0
		row["diff_pct"] = snappedf(pct, 0.01)
		row["within_bar"] = absf(pct) <= bar_pct
	row["overlay"] = over
	return row


# headless: silhouette_godot.json and silhouette_blender.json (with their raw masks) in DIR/silhouette, into
# DIR/silhouette/<CODE>_cam170_overlay.png (stamped below the frame), silhouette_c170.json and silhouette_c170.md
func _silhouette_overlay_part() -> bool:
	var d := out.path_join("silhouette")
	var gj := _read_json(d.path_join("silhouette_godot.json"))
	var bj := _read_json(d.path_join("silhouette_blender.json"))
	if gj.is_empty() or bj.is_empty():
		return _sl_fail("silhouette_overlay needs silhouette_godot.json and silhouette_blender.json in " + d)
	var bar := float(bj.get("bar_pct", 3.0))
	var bships := {}
	for s in bj.get("ships", []):
		bships[str(s["code"])] = s
	var rows: Array = []
	var problems: Array = (bj.get("problems", []) as Array).duplicate()
	for g in gj.get("ships", []):
		var code := str(g["code"])
		var bs: Dictionary = bships.get(code, {})
		var gm := read_mask(d.path_join(str(g.get("mask", ""))), SIL_CROP)
		var bm := read_mask(d.path_join(str(bs.get("mask", ""))), SIL_CROP) if not bs.is_empty() else null
		if gm == null or bm == null:
			problems.append("%s: no %s mask" % [code, "Godot" if gm == null else "Blender"])
			continue
		var c := silhouette_compare(gm, bm, bar)
		var over: Image = c["overlay"]
		c.erase("overlay")
		var name := "%s_cam170_overlay.png" % code
		if preload("res://tools/picture_provenance.gd").save_png(over, d.path_join(name), PICTURE.capture_stage(), true) != OK:
			problems.append("%s: could not save the overlay" % code)
			continue
		c.merge({"code": code, "cls": g.get("cls"), "class_length": g.get("class_length"), "drawn_godot": g.get("drawn_length"),
			"drawn_blender": bs.get("drawn_length"), "overlay": name})
		rows.append(c)
		_sl_log("cam170 %s: Blender %d px, Godot %d px%s" % [code, int(c["blender_px"]), int(c["godot_px"]),
			(" (%+.2f%%)" % float(c["diff_pct"])) if c["measured"] else " (clipped: not measured)"])
	var rep := {"commit": str(gj.get("commit", "")), "blender": bj.get("blender"), "godot": gj.get("godot"), "bar_pct": bar,
		"ships": rows, "problems": problems}
	var f := FileAccess.open(d.path_join("silhouette_c170.json"), FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(rep, "  ") + "\n")
		f.close()
	var md: Array = ["# Camera 170 silhouette length, Blender vs Godot (issue 3068), commit %s" % str(rep["commit"]).left(12), "",
		"Blender %s renders the installed glb with paint_sheet.py cam170; Godot %s draws the built ship view at camera 170. Both are the middle 640 x 360 of a 1920 x 1080 frame, never scaled. Bar: within %.0f%% (Neon gate 2), a target to measure. A silhouette that touches the crop's edge is not measured." % [str(rep["blender"]), str(rep["godot"]), bar], "",
		"| Hull | Class | Drawn length (Blender rule / Godot) | Blender px | Godot px | Difference | Within %.0f%% |" % bar, "|---|---|---|---|---|---|---|"]
	for r in rows:
		md.append("| %s | %s | %s / %s | %d | %d | %s | %s |" % [r["code"], str(r["cls"]), str(r["drawn_blender"]), str(r["drawn_godot"]),
			int(r["blender_px"]), int(r["godot_px"]), ("%+.2f%%" % float(r["diff_pct"])) if r["measured"] else "not measured (clipped)",
			("yes" if r["within_bar"] else "no") if r["measured"] else "not measured"])
	if not problems.is_empty():
		md.append_array(["", "Not measured: " + "; ".join(PackedStringArray(problems))])
	md.append_array(["", "Overlays: <CODE>_cam170_overlay.png (red Blender, cyan Godot, white both; a line at each end of each length)."])
	f = FileAccess.open(d.path_join("silhouette_c170.md"), FileAccess.WRITE)
	if f == null:
		return _sl_fail("could not write silhouette_c170.md")
	f.store_string("\n".join(PackedStringArray(md)) + "\n")
	f.close()
	return not rows.is_empty() and rows.size() == (gj.get("ships", []) as Array).size()


# the columns and rows that hold any lit pixel (over half white); w and h are 0 for an empty mask
static func silhouette_extent(img: Image) -> Dictionary:
	var x0 := img.get_width()
	var y0 := img.get_height()
	var x1 := -1
	var y1 := -1
	for y in img.get_height():
		for x in img.get_width():
			if img.get_pixel(x, y).get_luminance() > 0.5:
				x0 = mini(x0, x)
				x1 = maxi(x1, x)
				y0 = mini(y0, y)
				y1 = maxi(y1, y)
	if x1 < 0:
		return {"x0": 0, "y0": 0, "x1": -1, "y1": -1, "w": 0, "h": 0}
	return {"x0": x0, "y0": y0, "x1": x1, "y1": y1, "w": x1 - x0 + 1, "h": y1 - y0 + 1}


func _read_json(path: String) -> Dictionary:
	var v = JSON.parse_string(FileAccess.get_file_as_string(path))
	return v if v is Dictionary else {}


# ------------------------------------------------------------------------------------------------ play

func _play_part() -> void:
	AudioServer.set_bus_mute(0, false)
	if not await _slice_build("play"):
		PG.finish(1)
		return
	b.cine = str(args.get("cine", "key"))
	b.tips_off = false
	b.cam.input_enabled = true
	b.cam.keyboard_enabled = true
	b.set_process_unhandled_input(true)
	b.set_process_input(true)
	_stall_s = 0.0
	_watch_stop = true
	_sl_log("play: the slice board is yours (Vigil %s, Prism %s)" % [att_id, tgt_id])


# ------------------------------------------------------------------------------------------------ timing

func _timing_part() -> bool:
	if DisplayServer.get_name() == "headless":
		return _sl_fail("timing needs a window and the GPU")
	var res := str(args.get("res", "1080"))
	var sessions := int(args.get("sessions", 5))
	var secs := float(args.get("seconds", 30))
	if sessions <= 0 or secs <= 0 or res not in ["1080", "2160"]:
		return _sl_fail("timing needs positive sessions and seconds at 1080 or 2160")
	if not LoadClock.on:
		LoadClock.path = out.path_join("load_clock_%s.jsonl" % res)
		LoadClock.on = true
	sl_report = {"commit": str(args.get("commit", "")), "adapter": RenderingServer.get_video_adapter_name(),
		"driver": OS.get_video_adapter_driver_info(), "godot": Engine.get_version_info().get("string", ""),
		"renderer": RenderingServer.get_current_rendering_method(), "res": res, "window": [RES.x, RES.y],
		"scaling_3d": 2.0 if res == "2160" else 1.0, "vsync": "disabled", "seconds": secs, "crowd": crowd,
		"load_clock": LoadClock.on, "sessions": [], "targets": _read_json(TARGETS_PATH),
		"bench_sha256": FileAccess.get_sha256("res://bench/slice_vigil_prism.gd")}
	for s in sessions:
		var row: Dictionary = await _timing_session(s, res, secs)
		if row.is_empty():
			_write_json("slice_timing_%s.json" % res, sl_report)
			return false
		sl_report["sessions"].append(row)
		_write_json("slice_timing_%s.json" % res, sl_report)
	sl_report["summary"] = _timing_summary(sl_report["sessions"])
	_write_json("slice_timing_%s.json" % res, sl_report)
	_write_md("slice_timing_%s.md" % res, sl_report)
	for row in sl_report["sessions"]:
		if not row["missing_events"].is_empty() or not row["late_watch"] or row["memory_parked"]["process_rss_mb"] == null:
			return _sl_fail("incomplete timing session %d, see timing JSON" % row["session"])
	return true


func _mem() -> Dictionary:
	return {"texture_mb": snappedf(Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1048576.0, 0.01),
		"buffer_mb": snappedf(Performance.get_monitor(Performance.RENDER_BUFFER_MEM_USED) / 1048576.0, 0.01),
		"video_mb": snappedf(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0, 0.01),
		# Godot's own static allocations, and the operating system's view of this process (working set / RSS and its peak)
		"godot_static_mb": snappedf(Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0, 0.01)}.merged(
		_process_rss()).merged({"objects": int(Performance.get_monitor(Performance.OBJECT_COUNT))})


# Sample outside the measured frames. The load clock's fallback is Godot allocations, never label it RSS.
static func _process_rss() -> Dictionary:
	var out := {"process_rss_mb": null}
	if OS.get_name() == "Windows":
		var sample := ClockDrive.process_ram_sample()
		if sample.ram_source == "windows_working_set":
			out["process_rss_mb"] = sample.ram_mb
	elif FileAccess.file_exists("/proc/self/status"):
		# a /proc file reports no length, so read it line by line (get_file_as_string reads nothing)
		var pf := FileAccess.open("/proc/self/status", FileAccess.READ)
		var lines: Array = []
		while pf != null and not pf.eof_reached() and lines.size() < 200:
			lines.append(pf.get_line())
		for line in lines:
			var kv := (line as String).split(":", false, 1)
			if kv.size() == 2 and kv[0] == "VmRSS":
				var kb := kv[1].strip_edges().split(" ", false)[0]
				if kb.is_valid_int():
					out["process_rss_mb"] = snappedf(float(kb) / 1024.0, 0.1)
	if out["process_rss_mb"] == null:
		out["process_rss_unread"] = "no process memory reader on " + OS.get_name()
	return out


func _ship_textures(id: String) -> Dictionary:
	if not b.views.has(id):
		return {}
	var rows := {}
	TEXINV.add_scene(rows, b.views[id], id)
	var d: Dictionary = TEXINV.describe(rows)
	return {"textures": rows.size(), "payload_mb": snappedf(float(d["estimated_known_payload_bytes"]) / 1048576.0, 0.01),
		"unknown": int(d["textures_with_unknown_bytes"])}


static func _stats(v: Array) -> Dictionary:
	if v.is_empty():
		return {"n": 0}
	var s := v.duplicate()
	s.sort()
	return {"n": s.size(), "p50": snappedf(float(s[s.size() / 2]), 0.001), "p99": snappedf(float(s[int(s.size() * 0.99)]), 0.001),
		"worst": snappedf(float(s[-1]), 0.001)}


func _timing_session(s: int, res: String, secs: float) -> Dictionary:
	rng.seed = 2070 + s
	volleys_on = false
	volley_t = 0.0
	stage = "slice timing session %d (%s)" % [s + 1, res]
	# the resolution is set before the build, so the load (and its worst frame) is timed at the size it reports
	var vp := get_viewport()
	vp.scaling_3d_scale = 2.0 if res == "2160" else 1.0
	if not await _slice_build("timing_%s_s%d" % [res, s + 1]):
		return {}
	if PG.stop_if_any():
		_sl_fail("a ship drew as a placeholder block")
		return {}
	var row := {"session": s + 1, "warmth": "cold" if s == 0 else "warm", "codes": _codes(),
		"load": {"build_ms": snappedf(build_ms, 0.1), "frames": _load_frames.size(), "worst_frame_ms": snappedf(_max(_load_frames), 0.1),
			"viewport": [vp.get_visible_rect().size.x, vp.get_visible_rect().size.y], "scaling_3d": vp.scaling_3d_scale,
			"render_3d": [int(vp.get_visible_rect().size.x * vp.scaling_3d_scale), int(vp.get_visible_rect().size.y * vp.scaling_3d_scale)]}}
	if absf(vp.scaling_3d_scale - (2.0 if res == "2160" else 1.0)) > 0.001:
		_sl_fail("the battle build changed the 3D scale to %.2f (asked %s)" % [vp.scaling_3d_scale, res])
		return {}
	row["load"]["stage_battle"] = b.stage_battles
	row["load"]["stage_warm_skipped"] = b.stage_warm_skipped
	row["load"]["prep_clock"] = b.prep_clock.duplicate()
	vol_looks.clear()
	_set_cam(_pair_focus(), 170.0)
	var w0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - w0 < int(args.get("settle_ms", 2500)):
		await get_tree().process_frame
	for k in int(args.get("warmup", 120)):
		await get_tree().process_frame
	var fx = b.gfx
	_start_flashes(fx)
	row["late_watch"] = HULL.late_watch
	var rid := vp.get_viewport_rid()
	var cols := {"frame": [], "gpu": [], "cpu": []}
	var ends: Array = []   # each measured frame's end, seconds since the window opened
	var events := {}
	var plan := {"move": 2.0}
	var mv: Dictionary = layout.get("move", {})
	var bw := int(layout.get("broadside", 1))
	var caps: Array = capital_ids.duplicate()
	var cap_at := [secs * 0.65, secs * 0.85]
	var t_start := Time.get_ticks_usec()
	var last := t_start
	var phase := "wait_move"
	var phase_at := 0.0
	var pend := {}
	while true:
		var el := (Time.get_ticks_usec() - t_start) / 1000000.0
		if el >= secs:
			break
		var i: int = cols["frame"].size()
		# the exchange at its real pace (the effect clock runs on its own)
		match phase:
			"wait_move":
				if el >= float(plan["move"]):
					if not b._cmd(func(): return b.api.move(att_id, mv)):
						_sl_fail("the rules refused the timed move")
						return {}
					events["move"] = {"frame": i, "t": el}
					phase = "moving"
			"moving":
				if not b.busy and not b.views[att_id].burning():
					phase = "volley"
					phase_at = el + 0.5
			"volley":
				if el >= phase_at:
					_fire(bw, _shield_hits(5), STARBOARD)
					events["first_volley"] = {"frame": i, "t": el, "late_shader_count": HULL.late_shader_count()}
					volleys_on = crowd   # no off-clock shots to warm the first volley
					phase = "break"
					phase_at = el + 1.6
			"break":
				if el >= phase_at:
					var v2: Dictionary = _fire(bw, _shield_hits(5), STARBOARD)
					var im: Array = v2.get("impacts", [])
					pend["break"] = fx.now + (float(im[0]) if not im.is_empty() else 0.6)
					phase = "breaking"
			"breaking":
				if fx.now >= float(pend["break"]):
					fx.sync_ship(tgt_id, _tgt_state(false))
					fx.shield_break(tgt_id, STARBOARD)
					events["first_shield_break"] = {"frame": i, "t": el, "late_shader_count": HULL.late_shader_count()}
					phase = "lance"
					phase_at = el + 1.2
			"lance":
				if el >= phase_at and _lance_index() >= 0:
					var v3: Dictionary = _fire(_lance_index(), _hull_hits(1))
					var im3: Array = v3.get("impacts", [])
					pend["wound"] = fx.now + (float(im3[0]) if not im3.is_empty() else 0.6) + 0.6
					phase = "wounding"
			"wounding":
				if fx.now >= float(pend["wound"]):
					fx.sync_ship(tgt_id, _tgt_state(true))
					events["first_wound"] = {"frame": i, "t": el, "late_shader_count": HULL.late_shader_count()}
					phase = "kill"
					phase_at = el + 1.5
			"kill":
				if el >= phase_at:
					_fire(bw, _hull_hits(5))
					phase = "dying"
					phase_at = el + 0.8
			"dying":
				if el >= phase_at:
					fx.ship(tgt_id).set_meta("breakup_force", "two")
					b._play_death({"unit": tgt_id, "cause": "big"})
					events["first_death"] = {"frame": i, "t": el, "late_shader_count": HULL.late_shader_count()}
					phase = "done"
		for c in range(caps.size()):
			if phase == "done" and el >= float(cap_at[mini(c, cap_at.size() - 1)]) and not events.has("capital_death_%d" % (c + 1)) and fx.ships.has(str(caps[c])):
				b._play_death({"unit": str(caps[c]), "cause": "big"})
				side_ids["player"].erase(str(caps[c]))
				side_ids["enemy"].erase(str(caps[c]))
				events["capital_death_%d" % (c + 1)] = {"frame": i, "t": el, "id": str(caps[c]), "late_shader_count": HULL.late_shader_count()}
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		cols["frame"].append((now - last) / 1000.0)
		ends.append((now - t_start) / 1000000.0)
		last = now
		cols["gpu"].append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
		cols["cpu"].append(RenderingServer.viewport_get_measured_render_time_cpu(rid))
	volleys_on = false
	row["frames"] = cols["frame"].size()
	for k in cols:
		row[k + "_ms"] = _stats(cols[k])
	# the worst frame that ends within one second (by the clock, not a frame count) after each first use
	var first_use := {}
	for k in events:
		first_use[k] = window_worst(events[k], cols["frame"], ends, 1.0)
	row["events"] = first_use
	row["missing_events"] = FIRST_USE.filter(func(k): return not first_use.has(k))
	if crowd:
		for k in ["capital_death_1", "capital_death_2"]:
			if not first_use.has(k):
				row["missing_events"].append(k)
	row["script_reached"] = phase
	row["late_shaders"] = HULL.late_shader_count()
	row["late_shader_names"] = HULL.late_shader_names()
	row["flash"] = _flash_busiest(fx)
	row["memory_live"] = _mem()
	row["ship_textures"] = {ATT_CODE: _ship_textures(att_id), TGT_CODE: _ship_textures(tgt_id)}
	if not await _park():
		return {}
	row["memory_parked"] = _mem()
	_sl_log("session %d (%s, %s): frame p50 %.2f p99 %.2f worst %.2f ms; gpu p99 %.2f; load worst %.0f ms; late %d; texture %.0f MB" % [
		s + 1, row["warmth"], res, float(row["frame_ms"].get("p50", 0)), float(row["frame_ms"].get("p99", 0)),
		float(row["frame_ms"].get("worst", 0)), float(row["gpu_ms"].get("p99", 0)), float(row["load"]["worst_frame_ms"]),
		int(row["late_shaders"]), float(row["memory_live"]["texture_mb"])])
	return row


# the event's receipt plus the worst frame among the frames from the event's own frame to the last that ends inside
# `secs` of the event; "frames" says how many that was
static func window_worst(ev: Dictionary, frames: Array, ends: Array, secs: float) -> Dictionary:
	var e: Dictionary = ev.duplicate()
	var fi := int(ev["frame"])
	var t0 := float(ev["t"])
	var win: Array = []
	for j in range(fi, mini(frames.size(), ends.size())):
		if j > fi and float(ends[j]) > t0 + secs:
			break
		win.append(frames[j])
	e["window_s"] = secs
	e["window_frames"] = win.size()
	e["worst_frame_ms"] = snappedf(_max(win), 0.001) if not win.is_empty() else null
	return e


static func _max(v: Array) -> float:
	var m := 0.0
	for x in v:
		m = maxf(m, float(x))
	return m


func _start_flashes(fx) -> void:
	_flash_start = fx.flash_log.size()
	fx.flash_area_log.clear()
	fx.flash_area_logging = true


func _flash_busiest(fx) -> Dictionary:
	fx.flash_area_logging = false
	# Area requests may share one flash. Only flash_log records actual admissions against FLASH_CAP.
	var times: PackedFloat64Array = fx.flash_log.slice(_flash_start)
	var best := busiest_second(times)
	return {"requests": fx.flash_area_log.size(), "counted": times.size(), "busiest_second": best,
		"cap": FX.FLASH_CAP, "within_cap": best <= FX.FLASH_CAP}


static func busiest_second(times: PackedFloat64Array) -> int:
	times.sort()
	var best := 0
	var j := 0
	for i in times.size():
		while times[j] <= times[i] - 1.0:   # fx._flash_count uses (T - 1, T]
			j += 1
		best = maxi(best, i - j + 1)
	return best


func _timing_summary(rows: Array) -> Dictionary:
	var sm := {}
	if rows.is_empty():
		return sm
	var cold: Dictionary = rows[0]
	var warm: Array = rows.slice(1)
	sm["cold_load_worst_frame_ms"] = cold["load"]["worst_frame_ms"]
	var cold_worst := float(cold["load"]["worst_frame_ms"])
	cold_worst = maxf(cold_worst, float(cold["frame_ms"].get("worst", 0.0)))
	sm["cold_worst_frame_ms"] = snappedf(cold_worst, 0.1)
	var wl := 0.0
	var wf := 0.0
	var missing: Array = []
	var wp99 := 0.0
	var ww := 0.0
	var late := 0
	var flash := 0
	for r in warm:
		wl = maxf(wl, float(r["load"]["worst_frame_ms"]))
		wp99 = maxf(wp99, float(r["frame_ms"].get("p99", 0.0)))
		ww = maxf(ww, float(r["frame_ms"].get("worst", 0.0)))
		late = maxi(late, int(r["late_shaders"]))
		for k in FIRST_USE:
			var ev: Dictionary = r["events"].get(k, {})
			if ev.is_empty() or ev.get("worst_frame_ms") == null:
				missing.append("session %d: %s" % [int(r.get("session", 0)), k])
			else:
				wf = maxf(wf, float(ev["worst_frame_ms"]))
	for r in rows:
		flash = maxi(flash, int(r["flash"].get("busiest_second", 0)))
	sm["warm_load_worst_frame_ms"] = snappedf(wl, 0.1) if not warm.is_empty() else null
	# a warm run without all four first-use receipts leaves the measure unmeasured, never green on what it did reach
	sm["warm_first_use_worst_frame_ms"] = snappedf(wf, 0.1) if missing.is_empty() and not warm.is_empty() else null
	sm["first_use_missing"] = missing
	sm["warm_p99_frame_ms"] = snappedf(wp99, 0.01) if not warm.is_empty() else null
	sm["warm_worst_frame_ms"] = snappedf(ww, 0.01) if not warm.is_empty() else null
	sm["warm_late_shaders_max"] = late if not warm.is_empty() and missing.is_empty() and warm.all(func(r): return r["late_watch"]) else null
	sm["flash_busiest_second_max"] = flash
	# memory drift after battle 2 (Neon: under 5%)
	for key in ["texture", "buffer", "process_rss"]:
		var measure: String = ("rss" if key == "process_rss" else key) + "_drift_after_battle2_pct"
		sm[measure] = _memory_drift(rows, key + "_mb")
	sm["ship_texture_mb"] = {ATT_CODE: rows[-1]["ship_textures"].get(ATT_CODE, {}).get("payload_mb"),
		TGT_CODE: rows[-1]["ship_textures"].get(TGT_CODE, {}).get("payload_mb")}
	return sm


static func _memory_drift(rows: Array, key: String) -> Variant:
	if rows.size() < 5:
		return null
	var values: Array = []
	for row in rows.slice(1):
		var v = row["memory_parked"].get(key)
		if v == null or float(v) <= 0.0:
			return null
		values.append(float(v))
	var base := float(values[0])
	return snappedf((float(values.max()) - base) / base * 100.0, 0.01)


static func _or_na(v) -> String:
	return "not measured" if v == null else str(v)


# Neon's bars next to what was measured. A bar is a target to measure, not a claim: "meets" only compares two numbers.
func _write_md(name: String, rep: Dictionary) -> void:
	var lines: Array = ["# Slice timing (issue 3068), %s, commit %s" % [str(rep["res"]), str(rep["commit"]).left(12)], "",
		"GPU %s, Godot %s, %s, 3D scale %.1f, %s ships, %d s a session, %d sessions (1 cold, then warm)." % [
		str(rep["adapter"]), str(rep["godot"]), str(rep["renderer"]), float(rep["scaling_3d"]), "20" if rep["crowd"] else "2",
		int(rep["seconds"]), rep["sessions"].size()], "",
		"| Measure | Target (Neon section 8) | Measured | Meets |", "|---|---|---|---|"]
	var sm: Dictionary = rep.get("summary", {})
	var tg: Array = rep.get("targets", {}).get("numeric", [])
	for t in tg:
		if str(t.get("res", rep["res"])) != str(rep["res"]):
			continue
		var key := str(t["measure"])
		var got = sm.get(key)
		var meets := "not measured"
		if got != null:
			var strict := key.ends_with("_drift_after_battle2_pct") or key == "warm_load_worst_frame_ms"
			var pass_bar := float(got) < float(t["max"]) if strict else float(got) <= float(t["max"])
			meets = "yes" if pass_bar else "no"
		lines.append("| %s | %s | %s | %s |" % [key, str(t["bar"]), _or_na(got), meets])
	lines.append("")
	if not (sm.get("first_use_missing", []) as Array).is_empty():
		lines.append("First use not measured: missing %s." % ", ".join(PackedStringArray(sm["first_use_missing"])))
		lines.append("")
	lines.append("| Battle | Warmth | Live texture MB | Live buffer MB | Live RSS MB | Parked texture MB | Parked buffer MB | Parked RSS MB |")
	lines.append("|---|---|---|---|---|---|---|---|")
	for r in rep["sessions"]:
		var ml: Dictionary = r["memory_live"]
		var mf: Dictionary = r["memory_parked"]
		lines.append("| %d | %s | %s | %s | %s | %s | %s | %s |" % [r["session"], r["warmth"],
			ml.texture_mb, ml.buffer_mb, _or_na(ml.process_rss_mb), mf.texture_mb, mf.buffer_mb, _or_na(mf.process_rss_mb)])
	lines.append("")
	lines.append("Peak RSS growth since battle 2 (parked, percent) = %s." % _or_na(sm.rss_drift_after_battle2_pct))
	lines.append("")
	lines.append("Per session: see %s.json (frame, GPU and CPU p50/p99/worst, first-use windows, load, memory)." % name.get_basename())
	var f := FileAccess.open(out.path_join(name), FileAccess.WRITE)
	if f != null:
		f.store_string("\n".join(PackedStringArray(lines)) + "\n")
		f.close()
