extends SceneTree
# R466 / issue 2341 / issue 4096:
# 1. Shipped sound, music and painted portrait load as imported Godot resources.
# 2. Static + dynamic reachability closure from project.godot runtime entrypoints
#    (main.tscn, main.gd, --check-export, bot smoke, tools/picture_provenance.gd,
#    fx/layers/*.gd, export-time JSONs) has zero overlap with export_presets.cfg exclude_filter.
# 3. Provably unreachable dev/bench/sim/probe/sheet paths are excluded from Windows export.
# 4. Negative self-tests verify excluding a reachable runtime file fails loudly.

const GUARD := preload("res://tools/ci/check_guard.gd")
const GRAPH := preload("res://main/ship_export_graph.gd")
const PROJECT_CFG := "res://project.godot"
const PRESETS_CFG := "res://export_presets.cfg"
const TEXT_EXTS := ["gd", "tscn", "tres", "cfg", "json"]

# Runtime files generated or copied at export time, or loaded via format templates in reachable code.
const EXPORT_TIME_RUNTIME := [
	"res://tools/picture_font.json",
	"res://build_info.json",
]

# Dev-only test fixtures explicitly guarded by FileAccess.file_exists() in runtime code
# (battle.gd:713 falls back to the default battle when --scenario is used in an exported build).
const OPTIONAL_DEV_FIXTURES := [
	"res://rules/test/scenarios.json",
]

# Required runtime paths that must be in the closure and must never be excluded.
const MUST_INCLUDE := [
	"res://main/main.tscn",
	"res://main/main.gd",
	"res://main/export_ship_check.gd",
	"res://main/player_path.gd",
	"res://tools/picture_provenance.gd",
	"res://tools/picture_font.json",
	"res://build_info.json",
	"res://fx/layers/body.gd",
	"res://fx/layers/impact.gd",
	"res://fx/layers/scorch.gd",
	"res://fx/layers/sparks.gd",
	"res://fx/layers/trail.gd",
	"res://assets/ships/manifest.json",
	"res://portraits/index.json",
	"res://audio/cues.json",
	"res://audio/clips/index.json",
	"res://world/gas_hash_lattice.res",
	"res://world/nebula_noise.res",
]

# Representative dev/bench/sim/probe/sheet files that must remain unreachable and excluded.
const MUST_EXCLUDE := [
	"res://bench/load_1434.gd",
	"res://rules/sim/balance_sim.gd",
	"res://rules/sim/text_playtest.gd",
	"res://rules/tools/reseal_tables.gd",
	"res://tools/ci/load_all.gd",
	"res://tools/probes/rim_soft_probe.gd",
	"res://tools/front_end_sheet.gd",
	"res://tools/throwaway_profile.gd",
	"res://fx/gallery/gallery.gd",
	"res://fx/gallery/gallery.tscn",
	"res://world/tools/rockgen.py",
	"res://portraits/sheets/crests_all.webp",
	"res://main/test_loading.gd",
	"res://rules/threat_preview.gd",
	"res://render/build_assets.gd",
	"res://render/colorblind_capture.gd",
	"res://scenes/battle/lineup.tscn",
	"res://scenes/campaign/campaign.tscn",
	"res://scenes/campaign/map3d_probe.tscn",
	"res://scenes/campaign/stops_probe.tscn",
	"res://ui/battle/icons/make_silhouettes.gd",
	"res://ui/campaign/shipyard_r6_shots.gd",
	"res://ui/theme/t3/bake_t3_art.gd",
	"res://world/nebula_bench.gd",
	"res://world/nebula_noise_bake.gd",
	"res://world/stop_sky_timing.gd",
	"res://world/test_blockers.gd",
	"res://world/world_shots.gd",
	"res://world/storm_capture.gd",
]


func _initialize() -> void:
	GUARD.arm(self, "runtime_imports_check")
	_run.call_deferred()


static func _walk_repo_files(dir: String, out: Dictionary) -> void:
	var da := DirAccess.open(dir)
	if da == null or FileAccess.file_exists(dir.path_join(".gdignore")):
		return
	da.include_hidden = false
	for f in da.get_files():
		if f.ends_with(".import") or f.ends_with(".uid"):
			continue
		var p := dir.path_join(f)
		out[p] = true
	for d in da.get_directories():
		if d.begins_with(".") or d == "gen":
			continue
		_walk_repo_files(dir.path_join(d), out)


static func _strip_gd_comments(text: String) -> String:
	var out := PackedStringArray()
	for line in text.split("\n"):
		var in_str := ""
		var esc := false
		var cut := line.length()
		for i in line.length():
			var ch := line.substr(i, 1)
			if esc:
				esc = false
				continue
			if not in_str.is_empty():
				if ch == "\\":
					esc = true
				elif ch == in_str:
					in_str = ""
			else:
				if ch == "\"" or ch == "'":
					in_str = ch
				elif ch == "#":
					cut = i
					break
		out.append(line.substr(0, cut))
	return "\n".join(out)


static func _project_roots() -> Array[String]:
	var roots: Array[String] = []
	var cfg := ConfigFile.new()
	if cfg.load(PROJECT_CFG) != OK:
		return roots
	for pair in [["application", "run/main_scene"], ["application", "boot_splash/image"], ["application", "config/icon"]]:
		var val := str(cfg.get_value(pair[0], pair[1], ""))
		if val.begins_with("res://") and not roots.has(val):
			roots.append(val)
	if cfg.has_section("autoload"):
		for key in cfg.get_section_keys("autoload"):
			var raw := str(cfg.get_value("autoload", key, "")).trim_prefix("*")
			if raw.begins_with("res://") and not roots.has(raw):
				roots.append(raw)
	return roots


static func _build_class_map(all_files: Dictionary) -> Dictionary:
	var re := RegEx.new()
	re.compile("(?m)^\\s*class_name\\s+([A-Za-z_][A-Za-z0-9_]*)")
	var out := {}
	for p in all_files:
		if not str(p).ends_with(".gd"):
			continue
		var txt := FileAccess.get_file_as_string(p)
		var m := re.search(txt)
		if m != null:
			out[m.get_string(1)] = p
	return out


static func _compute_reachability_closure(all_files: Dictionary) -> Dictionary:
	var reached := {}   # res://path -> parent path that reached it
	var queue: Array[String] = []
	for r in _project_roots():
		reached[r] = "<project.godot>"
		queue.append(r)

	var class_map := _build_class_map(all_files)
	var class_res := {}
	for cname in class_map:
		var cre := RegEx.new()
		cre.compile("\\b" + str(cname) + "\\b")
		class_res[cname] = cre

	var res_re := RegEx.new()
	res_re.compile("res://[A-Za-z0-9_./\\-%]+")

	while not queue.is_empty():
		var cur: String = queue.pop_front()
		if not FileAccess.file_exists(cur):
			continue
		var ext := cur.get_extension().to_lower()
		if ext in ["tscn", "tres"]:
			for raw_dep in ResourceLoader.get_dependencies(cur):
				var dep := GRAPH.dep_path(str(raw_dep))
				if dep.begins_with("res://") and all_files.has(dep) and not reached.has(dep):
					reached[dep] = cur
					queue.append(dep)
		if not (ext in TEXT_EXTS):
			continue
		var txt := FileAccess.get_file_as_string(cur)
		if ext == "gd":
			txt = _strip_gd_comments(txt)
		for m in res_re.search_all(txt):
			var ref := m.get_string(0)
			while ref.ends_with(".") or ref.ends_with(",") or ref.ends_with(";") or ref.ends_with(":") or ref.ends_with(")"):
				ref = ref.substr(0, ref.length() - 1)
			if ref == "res://":
				continue
			if ref.contains("%s"):
				# Format templates like res://fx/layers/%s.gd dynamically load siblings in that folder.
				var prefix := ref.get_slice("%s", 0)
				var suffix := ref.get_slice("%s", 1)
				if prefix.ends_with("/") and not suffix.is_empty():
					for cand in all_files:
						var cp := str(cand)
						if cp.begins_with(prefix) and cp.ends_with(suffix) and not cp.substr(prefix.length()).contains("/"):
							if not reached.has(cp):
								reached[cp] = cur + " (template " + ref + ")"
								queue.append(cp)
				continue
			if ref in OPTIONAL_DEV_FIXTURES:
				continue
			if all_files.has(ref) and not reached.has(ref):
				reached[ref] = cur
				queue.append(ref)
		if ext == "gd" and not class_res.is_empty():
			for cname in class_res:
				var cpath: String = class_map[cname]
				if reached.has(cpath):
					continue
				if (class_res[cname] as RegEx).search(txt) != null:
					reached[cpath] = cur + " (class_name " + str(cname) + ")"
					queue.append(cpath)

	for p in EXPORT_TIME_RUNTIME:
		if not reached.has(p):
			reached[p] = "<export-time runtime>"
	return reached


static func _excluded_reachable(closure: Dictionary, patterns: PackedStringArray) -> Array[String]:
	var bad: Array[String] = []
	for p in closure:
		if GRAPH.excluded(str(p), patterns):
			bad.append(str(p))
	bad.sort()
	return bad


func _check_imports() -> int:
	var errors := 0
	for path in ["res://audio/clips/boomBig_0.ogg", "res://music/tracks/boss_final.ogg", "res://portraits/painted/aelith.webp"]:
		var resource := ResourceLoader.load(path) if ResourceLoader.exists(path) else null
		var valid := resource is AudioStreamOggVorbis if path.ends_with(".ogg") else resource is Texture2D
		if not valid:
			printerr("FAIL: runtime asset did not import and load: ", path)
			errors += 1
	return errors


func _check_export_reachability() -> int:
	var errors := 0
	var preset := ConfigFile.new()
	if preset.load(PRESETS_CFG) != OK:
		printerr("FAIL: could not load ", PRESETS_CFG)
		return 1
	var raw_filter := str(preset.get_value("preset.0", "exclude_filter", ""))
	var patterns := raw_filter.split(",", false)
	if patterns.is_empty():
		printerr("FAIL: preset.0 exclude_filter is empty in ", PRESETS_CFG)
		return 1

	var all_files := {}
	_walk_repo_files("res://", all_files)
	var closure := _compute_reachability_closure(all_files)
	if closure.size() < 150:
		printerr("FAIL: runtime reachability closure suspiciously small: ", closure.size())
		errors += 1

	# 1. Zero reachable runtime files may be matched by exclude_filter.
	var blocked := _excluded_reachable(closure, patterns)
	for p in blocked:
		printerr("FAIL: reachable runtime file excluded by export_presets.cfg: ", p, " (via ", closure[p], ")")
		errors += 1

	# 2. Every required runtime path (including picture_provenance.gd and dynamic fx/layers/*.gd) must be in closure and included.
	for p in MUST_INCLUDE:
		if not closure.has(p):
			printerr("FAIL: required runtime file missing from reachability closure: ", p)
			errors += 1
		elif GRAPH.excluded(p, patterns):
			printerr("FAIL: required runtime file excluded by export_presets.cfg: ", p)
			errors += 1

	# 3. Provably unreachable dev/bench/sim/probe/sheet sentinels must stay unreachable and excluded.
	for p in MUST_EXCLUDE:
		if not all_files.has(p):
			printerr("FAIL: expected repo sentinel missing: ", p)
			errors += 1
			continue
		if closure.has(p):
			printerr("FAIL: dev/bench/sim sentinel became reachable from runtime: ", p, " (via ", closure[p], ")")
			errors += 1
		if not GRAPH.excluded(p, patterns):
			printerr("FAIL: unreachable dev/bench/sim sentinel not excluded by export_presets.cfg: ", p)
			errors += 1

	# 4. Negative self-tests: excluding a reachable runtime file must fail loudly.
	var bad_tools := patterns.duplicate()
	bad_tools.append("tools/*")
	var caught_tools := _excluded_reachable(closure, bad_tools)
	if not caught_tools.has("res://tools/picture_provenance.gd"):
		printerr("FAIL: negative self-test did not catch excluding tools/* (res://tools/picture_provenance.gd); got ", caught_tools)
		errors += 1

	var bad_prov := patterns.duplicate()
	bad_prov.append("tools/picture_provenance.gd")
	var caught_prov := _excluded_reachable(closure, bad_prov)
	if not caught_prov.has("res://tools/picture_provenance.gd"):
		printerr("FAIL: negative self-test did not catch excluding tools/picture_provenance.gd; got ", caught_prov)
		errors += 1

	var bad_layers := patterns.duplicate()
	bad_layers.append("fx/layers/*")
	var caught_layers := _excluded_reachable(closure, bad_layers)
	if not caught_layers.has("res://fx/layers/body.gd"):
		printerr("FAIL: negative self-test did not catch excluding fx/layers/* (res://fx/layers/body.gd); got ", caught_layers)
		errors += 1

	if errors == 0:
		var excluded_repo := 0
		for p in all_files:
			if GRAPH.excluded(str(p), patterns):
				excluded_repo += 1
		print("PASS: runtime reachability closure (%d reachable files, 0 excluded, %d unreachable repo files excluded, negative self-tests caught tools/picture_provenance.gd and fx/layers/body.gd)" % [
			closure.size(), excluded_repo
		])
	return errors


func _run() -> void:
	var errors := _check_imports() + _check_export_reachability()
	if errors == 0:
		print("PASS: shipped sound, music and painted portrait load as Godot resources")
	quit(1 if errors else 0)
