extends SceneTree
# R466 / issue 2341 / issue 4096:
# 1. Shipped sound, music and painted portrait load as imported Godot resources.
# 2. Static + dynamic reachability closure from project.godot runtime entrypoints
#    and --main-pack PC-job roots (shipyard_r6_shots.gd, tools/ci/check_guard.gd),
#    including manifest/table-resolved music, audio, portrait, and weapon-atlas assets,
#    has zero missing required files and zero overlap with export_presets.cfg exclude_filter.
# 3. Provably unreachable dev/bench/sim/probe/sheet paths remain excluded from Windows export.
# 4. Negative self-tests verify excluding reachable runtime/pack-job/manifest assets,
#    redirecting a portrait manifest pick to an excluded folder, or deleting a required
#    runtime file (rules/data/tables.json) all fail loudly.

const GUARD := preload("res://tools/ci/check_guard.gd")
const GRAPH := preload("res://main/ship_export_graph.gd")
const PROJECT_CFG := "res://project.godot"
const PRESETS_CFG := "res://export_presets.cfg"
const TEXT_EXTS := ["gd", "tscn", "tres", "cfg", "json"]
const FACTION_STEMS := ["voidsworn", "hegemony", "corsair", "chorus", "ithar", "deathless"]

# Scripts executed directly against Voidsworn.pck via --main-pack with an empty --path:
# - tools/pc/first10min_3878.ps1:395 -> res://ui/campaign/shipyard_r6_shots.gd
# - tools/pc/jobs/size_law_pack_check.bat:25 (size_law_check.gd:23) -> res://tools/ci/check_guard.gd
const PACK_JOB_ROOTS := [
	"res://ui/campaign/shipyard_r6_shots.gd",
	"res://tools/ci/check_guard.gd",
]

# Runtime files generated or copied at export time (absent in a bare git checkout, but must never be excluded).
const EXPORT_TIME_RUNTIME := [
	"res://tools/picture_font.json",
	"res://build_info.json",
]

# Dev-only test fixtures explicitly guarded by FileAccess.file_exists() in runtime code
# (battle.gd:713 falls back to the default battle when --scenario is used in an exported build).
const OPTIONAL_DEV_FIXTURES := [
	"res://rules/test/scenarios.json",
]

# Literal filename prefixes concatenated with dynamic suffixes in reachable code:
# - fx/fx_damage_plume.gd -> res://fx/atlases/death_vfx/damage_vent/damage_vent_<channel>.png
# - portraits/portraits.gd:119 -> res://portraits/crests/faction_<stem>.svg
const FILENAME_PREFIX_EXPANSIONS := {
	"res://fx/atlases/death_vfx/damage_vent/damage_vent_": ".png",
	"res://portraits/crests/faction_": ".svg",
}

# Required runtime, pack-job, and manifest-derived paths that must be in the closure and must never be excluded.
const MUST_INCLUDE := [
	"res://main/main.tscn",
	"res://main/main.gd",
	"res://main/export_ship_check.gd",
	"res://main/player_path.gd",
	"res://rules/data/tables.json",
	"res://rules/tables_loader.gd",
	"res://rules/derive.gd",
	"res://campaign/data/campaign_tables.json",
	"res://tools/picture_provenance.gd",
	"res://tools/picture_font.json",
	"res://build_info.json",
	"res://ui/campaign/shipyard_r6_shots.gd",
	"res://tools/ci/check_guard.gd",
	"res://fx/layers/body.gd",
	"res://fx/layers/impact.gd",
	"res://fx/layers/scorch.gd",
	"res://fx/layers/sparks.gd",
	"res://fx/layers/trail.gd",
	"res://assets/ships/manifest.json",
	"res://portraits/index.json",
	"res://portraits/painted/aelith.webp",
	"res://portraits/crests/vex.svg",
	"res://portraits/crests/faction_voidsworn.svg",
	"res://music/music.json",
	"res://music/stem_pairs.json",
	"res://music/tracks/boss_final.ogg",
	"res://audio/cues.json",
	"res://audio/clips/index.json",
	"res://audio/clips/boom_medium_metal_0.ogg",
	"res://world/gas_hash_lattice.res",
	"res://world/nebula_noise.res",
	"res://render/shaders/board_fill.gdshader",
	"res://render/shaders/board_fill.tres",
	"res://render/shaders/board_ring.gdshader",
	"res://render/shaders/board_ring.tres",
	"res://render/shaders/board_outline.gdshader",
	"res://render/shaders/board_outline.tres",
	"res://render/shaders/line_strip.gdshader",
	"res://render/shaders/line_strip.tres",
	"res://render/shaders/line_quad.gdshader",
	"res://render/shaders/line_quad.tres",
	"res://render/shaders/line_mark.gdshader",
	"res://render/shaders/line_mark.tres",
	"res://render/shaders/line_dot.gdshader",
	"res://render/shaders/line_dot.tres",
	"res://render/shaders/plan_ghost_depth.gdshader",
	"res://render/shaders/plan_ghost_depth.tres",
	"res://render/shaders/plan_ghost_look.gdshader",
	"res://render/shaders/plan_ghost_look.tres",
	"res://render/shaders/squadron_craft_skin.gdshader",
	"res://render/shaders/squadron_craft_skin.tres",
	"res://render/shaders/craft_trail.gdshader",
	"res://render/shaders/craft_trail.tres",
]

# Representative dev/bench/sim/probe/sheet files that must remain unreachable and excluded.
const MUST_EXCLUDE := [
	"res://bench/load_1434.gd",
	"res://rules/sim/balance_sim.gd",
	"res://rules/sim/text_playtest.gd",
	"res://rules/tools/reseal_tables.gd",
	"res://tools/ci/load_all.gd",
	"res://tools/ci/godot_checks.txt",
	"res://tools/ci/run_checks.sh",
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
	"res://ui/campaign/shipyard_bay_shots.gd",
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


static func _read_json(path: String, manifest_overrides: Dictionary) -> Variant:
	if manifest_overrides.has(path):
		return manifest_overrides[path]
	if not FileAccess.file_exists(path):
		return null
	return JSON.parse_string(FileAccess.get_file_as_string(path))


static func _record_ref(ref: String, parent: String, all_files: Dictionary, reached: Dictionary, missing: Dictionary, queue: Array[String]) -> void:
	if all_files.has(ref):
		if not reached.has(ref):
			reached[ref] = parent
			queue.append(ref)
	else:
		if not missing.has(ref):
			missing[ref] = parent


static func _is_generated_or_optional_missing(ref: String) -> bool:
	if ref == "res://gen" or ref.begins_with("res://gen/"):
		return true
	if ref in EXPORT_TIME_RUNTIME:
		return true
	if ref in OPTIONAL_DEV_FIXTURES:
		return true
	return false


static func _resolve_manifest_assets(all_files: Dictionary, reached: Dictionary, missing: Dictionary, queue: Array[String], manifest_overrides: Dictionary) -> void:
	# 1. Music tracks (music/music_player.gd:71-84,155)
	for mpath in ["res://music/music.json", "res://music/stem_pairs.json"]:
		if not reached.has(mpath):
			continue
		var data = _read_json(mpath, manifest_overrides)
		if not (data is Dictionary) or not (data.get("tracks") is Dictionary):
			missing[mpath + "#tracks"] = mpath
			continue
		var tracks: Dictionary = data["tracks"]
		for id in tracks:
			var row = tracks[id]
			if row is Dictionary and row.get("file") is String and not str(row["file"]).is_empty():
				_record_ref("res://music/tracks/" + str(row["file"]), mpath + " (track " + str(id) + ")", all_files, reached, missing, queue)

	# 2. Audio clips (audio/sfx.gd:177,216-218)
	var clips_path := "res://audio/clips/index.json"
	if reached.has(clips_path):
		var clips = _read_json(clips_path, manifest_overrides)
		if not (clips is Dictionary):
			missing[clips_path + "#dict"] = clips_path
		else:
			for k in clips:
				if clips[k] is Array:
					for f in clips[k]:
						if f is String and not str(f).is_empty():
							_record_ref("res://audio/clips/" + str(f), clips_path + " (clip " + str(k) + ")", all_files, reached, missing, queue)

	# 3. Portraits, Hunter skins/scars/frames, and crests (portraits/portraits.gd:18-246)
	var portraits_idx := "res://portraits/index.json"
	if reached.has(portraits_idx):
		var pidx = _read_json(portraits_idx, manifest_overrides)
		if not (pidx is Dictionary):
			missing[portraits_idx + "#dict"] = portraits_idx
		else:
			var painted = pidx.get("painted", {})
			if painted is Dictionary:
				for id in painted:
					var e = painted[id]
					if e is Dictionary and e.get("pick") is String and not str(e["pick"]).is_empty():
						_record_ref("res://portraits/" + str(e["pick"]), portraits_idx + " (painted " + str(id) + ")", all_files, reached, missing, queue)
			var nemesis = pidx.get("nemesis", {})
			if nemesis is Dictionary:
				for id in nemesis:
					var e = nemesis[id]
					if not (e is Dictionary):
						continue
					if e.get("pick") is String and not str(e["pick"]).is_empty():
						_record_ref("res://portraits/" + str(e["pick"]), portraits_idx + " (nemesis " + str(id) + ")", all_files, reached, missing, queue)
					var baked = e.get("baked", {})
					if baked is Dictionary:
						for bk in baked:
							if baked[bk] is String and not str(baked[bk]).is_empty():
								_record_ref("res://portraits/" + str(baked[bk]), portraits_idx + " (baked " + str(id) + ":" + str(bk) + ")", all_files, reached, missing, queue)
					var patch = e.get("patch", {})
					if patch is Dictionary:
						for pk in patch:
							var pe = patch[pk]
							if pe is Dictionary and pe.get("file") is String and not str(pe["file"]).is_empty():
								_record_ref("res://portraits/" + str(pe["file"]), portraits_idx + " (patch " + str(id) + ":" + str(pk) + ")", all_files, reached, missing, queue)

	var crests_idx := "res://portraits/crests/index.json"
	if reached.has(crests_idx):
		var cidx = _read_json(crests_idx, manifest_overrides)
		if cidx is Dictionary:
			for id in cidx:
				var e = cidx[id]
				if e is Dictionary and e.get("file") is String and not str(e["file"]).is_empty():
					_record_ref("res://portraits/" + str(e["file"]), crests_idx + " (crest " + str(id) + ")", all_files, reached, missing, queue)
		for stem in FACTION_STEMS:
			_record_ref("res://portraits/crests/faction_" + stem + ".svg", "res://portraits/portraits.gd (faction_crest)", all_files, reached, missing, queue)

	var scars_idx := "res://portraits/nemesis/scars/scars.json"
	if reached.has(scars_idx):
		var sidx = _read_json(scars_idx, manifest_overrides)
		if sidx is Dictionary and sidx.get("kinds") is Dictionary:
			for k in sidx["kinds"]:
				_record_ref("res://portraits/nemesis/scars/scar_" + str(k) + ".png", scars_idx + " (scar " + str(k) + ")", all_files, reached, missing, queue)
		for stem in FACTION_STEMS:
			_record_ref("res://portraits/nemesis/frame_" + stem + ".png", "res://portraits/portraits.gd (hunter frame)", all_files, reached, missing, queue)

	# 4. Weapon atlas bake manifests (main/main.gd:422-436; skip LW_BOOK.RETIRED_KINDS purged from export_presets.cfg)
	if reached.has("res://main/main.gd"):
		var retired: Dictionary = load("res://fx/layers/book.gd").RETIRED_KINDS
		var weapon_dir := "res://fx/atlases/weapons"
		var kinds := {"impact": true, "muzzle": true}
		for suffix in ["", "_lw_impact", "_lw_muzzle", "_lw_shield", "_lw_trail"]:
			var bpath := weapon_dir.path_join("bake_manifest" + suffix + ".json")
			_record_ref(bpath, "res://main/main.gd (_check_weapons)", all_files, reached, missing, queue)
			var book = _read_json(bpath, manifest_overrides)
			if book is Dictionary:
				for key in book:
					var ks := str(key)
					if ks.begins_with("lw_") and not retired.has(ks):
						kinds[ks] = true
		for kind in kinds:
			for channel in ["color", "flow", "thickness"]:
				_record_ref(weapon_dir.path_join("%s/%s_%s.png" % [kind, kind, channel]), "res://main/main.gd (_check_weapons " + kind + ")", all_files, reached, missing, queue)


static func _compute_reachability_closure(all_files: Dictionary, manifest_overrides := {}) -> Dictionary:
	var reached := {}   # res://path -> parent path that reached it
	var missing := {}   # res://path -> parent path that referenced a missing required file
	var queue: Array[String] = []
	for r in _project_roots():
		_record_ref(r, "<project.godot>", all_files, reached, missing, queue)
	for r in PACK_JOB_ROOTS:
		_record_ref(r, "<--main-pack PC job>", all_files, reached, missing, queue)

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
		if not all_files.has(cur) or not FileAccess.file_exists(cur):
			continue
		var ext := cur.get_extension().to_lower()
		if ext in ["tscn", "tres"]:
			for raw_dep in ResourceLoader.get_dependencies(cur):
				var dep := GRAPH.dep_path(str(raw_dep))
				if dep.begins_with("res://") and not _is_generated_or_optional_missing(dep):
					_record_ref(dep, cur, all_files, reached, missing, queue)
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
			if ref.contains("%"):
				# Format templates like res://fx/layers/%s.gd or res://world/sky/%s_%d.png load siblings in that folder.
				var slash := ref.rfind("/")
				var dir_prefix := ref.substr(0, slash + 1) if slash >= 0 else ""
				var file_pat := ref.substr(slash + 1) if slash >= 0 else ""
				if dir_prefix.begins_with("res://") and not dir_prefix.contains("%") and not file_pat.is_empty():
					if _is_generated_or_optional_missing(dir_prefix):
						continue
					var glob := file_pat.replace("%s", "*").replace("%d", "*")
					if not glob.contains("%") and glob != "*":
						var hits := 0
						for cand in all_files:
							var cp := str(cand)
							if cp.begins_with(dir_prefix):
								var tail := cp.substr(dir_prefix.length())
								if not tail.contains("/") and tail.match(glob):
									hits += 1
									if not reached.has(cp):
										reached[cp] = cur + " (template " + ref + ")"
										queue.append(cp)
						if hits == 0 and not missing.has(ref):
							missing[ref] = cur + " (empty template)"
				continue
			if FILENAME_PREFIX_EXPANSIONS.has(ref):
				var suffix: String = FILENAME_PREFIX_EXPANSIONS[ref]
				var hits := 0
				for cand in all_files:
					var cp := str(cand)
					if cp.begins_with(ref) and cp.ends_with(suffix):
						hits += 1
						if not reached.has(cp):
							reached[cp] = cur + " (prefix " + ref + ")"
							queue.append(cp)
				if hits == 0 and not missing.has(ref):
					missing[ref] = cur + " (empty prefix)"
				continue
			if ref.ends_with("/") or DirAccess.dir_exists_absolute(ref):
				continue
			if ref in OPTIONAL_DEV_FIXTURES:
				continue
			if _is_generated_or_optional_missing(ref):
				continue
			_record_ref(ref, cur, all_files, reached, missing, queue)
		if ext == "gd" and not class_res.is_empty():
			for cname in class_res:
				var cpath: String = class_map[cname]
				if reached.has(cpath):
					continue
				if (class_res[cname] as RegEx).search(txt) != null:
					reached[cpath] = cur + " (class_name " + str(cname) + ")"
					queue.append(cpath)

	_resolve_manifest_assets(all_files, reached, missing, queue, manifest_overrides)

	for p in EXPORT_TIME_RUNTIME:
		if not reached.has(p):
			reached[p] = "<export-time runtime>"
	return {"reached": reached, "missing": missing}


static func _excluded_reachable(closure: Dictionary, patterns: PackedStringArray) -> Array[String]:
	var bad: Array[String] = []
	for p in closure:
		if GRAPH.excluded(str(p), patterns):
			bad.append(str(p))
	bad.sort()
	return bad


func _check_imports() -> int:
	var errors := 0
	for path in ["res://audio/clips/boom_medium_metal_0.ogg", "res://music/tracks/boss_final.ogg", "res://portraits/painted/aelith.webp"]:
		var resource := ResourceLoader.load(path) if ResourceLoader.exists(path) else null
		var valid := resource is AudioStreamOggVorbis if path.ends_with(".ogg") else resource is Texture2D
		if not valid:
			printerr("FAIL: runtime asset did not import and load: ", path)
			errors += 1
	return errors


func _check_negative_exclude(closure: Dictionary, base_patterns: PackedStringArray, add_pattern: String, expect_path: String) -> int:
	var mutated := base_patterns.duplicate()
	mutated.append(add_pattern)
	var caught := _excluded_reachable(closure, mutated)
	if not caught.has(expect_path):
		printerr("FAIL: negative self-test did not catch excluding ", add_pattern, " (expected ", expect_path, "); got ", caught)
		return 1
	return 0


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
	var result := _compute_reachability_closure(all_files)
	var closure: Dictionary = result["reached"]
	var missing: Dictionary = result["missing"]

	if closure.size() < 1000:
		printerr("FAIL: runtime + manifest reachability closure suspiciously small: ", closure.size())
		errors += 1

	# 1. Zero unresolved required res:// references in reachable scripts, scenes, or manifests.
	var missing_keys := missing.keys()
	missing_keys.sort()
	for p in missing_keys:
		printerr("FAIL: missing required runtime file referenced by closure: ", p, " (via ", missing[p], ")")
		errors += 1

	# 2. Zero reachable runtime/pack-job/manifest files may be matched by exclude_filter.
	var blocked := _excluded_reachable(closure, patterns)
	for p in blocked:
		printerr("FAIL: reachable runtime file excluded by export_presets.cfg: ", p, " (via ", closure[p], ")")
		errors += 1

	# 3. Every required runtime, pack-job, and manifest-derived path must be in closure and included.
	for p in MUST_INCLUDE:
		if not closure.has(p):
			printerr("FAIL: required runtime file missing from reachability closure: ", p)
			errors += 1
		elif GRAPH.excluded(p, patterns):
			printerr("FAIL: required runtime file excluded by export_presets.cfg: ", p)
			errors += 1

	# 4. Provably unreachable dev/bench/sim/probe/sheet sentinels must stay unreachable and excluded.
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

	# 4b. Issue 4101: 100%-shadowed gen/hulls/* stays excluded while gen/ships/*, gen/tex/*, gen/rocks/*, gen/damage/*, gen/wreck/* stay packed.
	for excluded_gen in ["res://gen/hulls/V14_23.res", "res://gen/hulls/O1_37.res"]:
		if not GRAPH.excluded(excluded_gen, patterns):
			printerr("FAIL: shadowed gen/hulls path not excluded by export_presets.cfg: ", excluded_gen)
			errors += 1
	for kept_gen in ["res://gen/manifest.json", "res://gen/ships/V14_23.scn", "res://gen/tex/V14_23_base.res",
			"res://gen/rocks/RST_01.res", "res://gen/sky.res", "res://gen/shaders/index.json",
			"res://gen/damage/V14_23_damage.scn", "res://gen/wreck/V14_23_wreck.scn"]:
		if GRAPH.excluded(kept_gen, patterns):
			printerr("FAIL: required gen path excluded by export_presets.cfg: ", kept_gen)
			errors += 1
	var retired_kinds: Dictionary = load("res://fx/layers/book.gd").RETIRED_KINDS
	for rkind in retired_kinds:
		var rpath := "res://fx/atlases/weapons/%s/%s_color.png" % [str(rkind), str(rkind)]
		if not GRAPH.excluded(rpath, patterns):
			printerr("FAIL: retired lw_* atlas not excluded by export_presets.cfg: ", rpath)
			errors += 1

	# 5. Negative self-tests: excluding reachable runtime, pack-job, or manifest-derived assets must fail loudly.
	errors += _check_negative_exclude(closure, patterns, "tools/*", "res://tools/picture_provenance.gd")
	errors += _check_negative_exclude(closure, patterns, "tools/picture_provenance.gd", "res://tools/picture_provenance.gd")
	errors += _check_negative_exclude(closure, patterns, "fx/layers/*", "res://fx/layers/body.gd")
	errors += _check_negative_exclude(closure, patterns, "ui/campaign/shipyard_r6_shots.gd", "res://ui/campaign/shipyard_r6_shots.gd")
	errors += _check_negative_exclude(closure, patterns, "tools/ci/*", "res://tools/ci/check_guard.gd")
	errors += _check_negative_exclude(closure, patterns, "tools/ci/check_guard.gd", "res://tools/ci/check_guard.gd")
	errors += _check_negative_exclude(closure, patterns, "music/tracks/boss_final.ogg", "res://music/tracks/boss_final.ogg")
	errors += _check_negative_exclude(closure, patterns, "audio/clips/boom_medium_metal_0.ogg", "res://audio/clips/boom_medium_metal_0.ogg")
	errors += _check_negative_exclude(closure, patterns, "portraits/painted/aelith.webp", "res://portraits/painted/aelith.webp")

	# 6. Negative self-test: redirecting a portrait manifest pick into excluded portraits/sheets/* must fail loudly.
	var portraits_raw = _read_json("res://portraits/index.json", {})
	if portraits_raw is Dictionary:
		var redirected: Dictionary = portraits_raw.duplicate(true)
		if redirected.get("painted") is Dictionary and redirected["painted"].get("aelith") is Dictionary:
			redirected["painted"]["aelith"]["pick"] = "sheets/crests_all.webp"
		var redir_res := _compute_reachability_closure(all_files, {"res://portraits/index.json": redirected})
		var caught_redir := _excluded_reachable(redir_res["reached"], patterns)
		if not caught_redir.has("res://portraits/sheets/crests_all.webp"):
			printerr("FAIL: negative self-test did not catch portrait redirect to excluded sheets/crests_all.webp; got ", caught_redir)
			errors += 1
	else:
		printerr("FAIL: could not read portraits/index.json for redirect self-test")
		errors += 1

	# 7. Negative self-test: removing a required runtime file (res://rules/data/tables.json) must fail loudly.
	var shrunk := all_files.duplicate()
	shrunk.erase("res://rules/data/tables.json")
	var missing_res := _compute_reachability_closure(shrunk)
	if not (missing_res["missing"] as Dictionary).has("res://rules/data/tables.json"):
		printerr("FAIL: negative self-test did not catch missing required file res://rules/data/tables.json; got ", missing_res["missing"].keys())
		errors += 1

	if errors == 0:
		var excluded_repo := 0
		for p in all_files:
			if GRAPH.excluded(str(p), patterns):
				excluded_repo += 1
		print("PASS: runtime reachability closure (%d reachable files, 0 missing, 0 excluded, %d unreachable repo files excluded, 11 negative self-tests passed)" % [
			closure.size(), excluded_repo
		])
	return errors


func _run() -> void:
	var errors := _check_imports() + _check_export_reachability()
	if errors == 0:
		print("PASS: shipped sound, music and painted portrait load as Godot resources")
	quit(1 if errors else 0)
