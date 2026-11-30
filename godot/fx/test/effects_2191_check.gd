extends SceneTree
# Issue 2191 (PR 2230): one check per finding of Neon's main review after 2128 and 2133, plus Artoo's headless stills.
#   4  a strict or clip look bench row runs headless without failing on frames a headless display cannot grab
#   A  (Artoo on 2a45fbc8) a headless row is simulation only: its report entry links no picture file
#   5  the bomb bolt (sprite kind 32, premultiplied) is drawn from the smoke pool
#   6  the staged core flash books its floored, bloomed size: render/test/big_moments_check.gd "M1" (already on main)
#   7  streak bolts (kinds 9 to 12) take their axis from the projected screen line, with the motion as fallback
#   8  the reach outline follows the cut-in overlay fade; the volley framing failures go through _fail_moment
# The bench part runs look_bench.tscn in a headless child process (a block-hull cloud run) with one clip row and one
# strict strip row, then reads its bench.json.

const FX := preload("res://fx/fx.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const SH := preload("res://fx/fx_shaders.gd")
const BOARD := preload("res://render/board.gd")
const GUARD := preload("res://tools/ci/check_guard.gd")
var failures := 0


func _initialize() -> void:
	GUARD.arm(self, "effects_2191_check")
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	if ok:
		print("  ok   " + what)
	else:
		failures += 1
		printerr("  FAIL " + what)


func _run() -> void:
	check(FX.SMOKY.has(WEAP.BOLT_BOMB), "5: the bomb bolt (kind %d) is a smoke pool sprite" % WEAP.BOLT_BOMB)
	var sv: String = SH.STREAK_VERTEX
	var at := sv.find("if (k >= 9 && k <= 12)")
	var block := sv.substr(at, 1400) if at >= 0 else ""
	check(block.contains("PROJECTION_MATRIX * vec4(h, 1.0)") and block.contains("screen_motion")
		and not block.contains("vec2 delta = h.xy - t.xy;"), "7: streak bolts use the projected screen axis")
	check(BOARD.OUTLINE_SHADER.contains("uniform float cut_overlay_alpha"), "8: the reach outline shader has the overlay fade")
	var b = BOARD.new()
	b.outline = MeshInstance3D.new()
	var om := ShaderMaterial.new()
	om.shader = Shader.new()
	om.shader.code = BOARD.OUTLINE_SHADER
	b.outline.material_override = om
	b.set_cut_overlay_alpha(0.35)
	check(is_equal_approx(float(om.get_shader_parameter("cut_overlay_alpha")), 0.35), "8: a cut-in fade reaches the reach outline")
	b.outline.free()
	b.free()
	var bench_src := FileAccess.get_file_as_string("res://bench/look_bench.gd")
	check(not bench_src.contains("failed = \"%s at %d: no "), "8: volley framing failures use _fail_moment")
	_bench_child()
	print("EFFECTS_2191 failures=%d" % failures)
	quit(1 if failures else 0)


func _bench_child() -> void:
	var dir := OS.get_user_data_dir().path_join("effects_2191_%d" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(dir)
	var row := {"group": "2191", "att": ["voidsworn", "Cruiser"], "tgt": ["deathless", "Cruiser"], "focus": "target",
		"do": "volley", "kind": "battery", "weapon": "hbattery", "on": "hull", "key": 0}
	var clip := row.duplicate(true)
	clip.merge({"id": "headless_clip", "label": "clip row", "clip": true, "windows": [["impact", -0.05, 6]],
		"tgt_flagship": true, "reduce_motion": true, "reduce_flashing": true})
	var strip := row.duplicate(true)
	strip.merge({"id": "headless_strict", "label": "strict strip row", "strict": true, "windows": [["impact", -0.05, 4]]})
	var moments := {"about": "issue 2191 check fixture", "cameras": [170], "cell": [320, 180], "crop": {"170": [320, 180]},
		"rows": [clip, strip]}
	var mp := dir.path_join("moments.json")
	var f := FileAccess.open(mp, FileAccess.WRITE)
	f.store_string(JSON.stringify(moments))
	f.close()
	var out_dir := dir.path_join("out")
	var args := ["--headless", "--fixed-fps", "60", "--path", ProjectSettings.globalize_path("res://"), "res://bench/look_bench.tscn",
		"--", "--out", out_dir, "--part", "moments", "--moments", mp, "--allow-blocks"]
	var log := []
	var code := OS.execute(OS.get_executable_path(), PackedStringArray(args), log, true)
	var text := str(log[0]) if not log.is_empty() else ""
	for line in text.split("\n"):
		if line.contains("LOOK_BENCH") or line.contains("SCRIPT ERROR"):
			print("  [bench] " + line)
	check(code == 0 and text.contains("LOOK_BENCH_DONE"), "4: the headless clip and strict rows finish (exit %d)" % code)
	var report = JSON.parse_string(FileAccess.get_file_as_string(out_dir.path_join("bench.json")))
	var stills: Array = report.get("stills", []) if report is Dictionary else []
	var ids := {}
	for s in stills:
		if str(s.get("part", "")) == "moments":
			ids[str(s["id"])] = s
	check(ids.has("headless_clip") and ids.has("headless_strict"), "4: both rows are in the report")
	check(ids.get("headless_clip", {}).get("settings") == {"tgt_flagship": true, "reduce_motion": true, "reduce_flashing": true},
		"2337: the actual target and FX use the moment's flagship and comfort flags")
	check(ids.get("headless_strict", {}).get("settings") == {"tgt_flagship": false, "reduce_motion": false, "reduce_flashing": false},
		"2337: the next moment with omitted flags returns to its defaults")
	for id in ids:
		var s: Dictionary = ids[id]
		check(bool(s.get("sim_only", false)) and str(s.get("file", "x")) == "", "A: %s is simulation only and links no file" % id)
	var pngs := 0
	for sub in ["", "moments", "moments/headless_clip__c170"]:
		var d := DirAccess.open(out_dir.path_join(sub))
		if d == null:
			continue
		for fn in d.get_files():
			if fn.ends_with(".png"):
				pngs += 1
	check(pngs == 0, "A: the headless run wrote no pictures (%d found)" % pngs)
