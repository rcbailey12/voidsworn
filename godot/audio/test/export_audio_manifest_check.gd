extends SceneTree
# Stage 2 #4 (Refs #5011): headless check for audio clips, container headers, cues.json,
# audio script references, export_presets.cfg coverage, and zero .ogg.import dependency.

const GUARD := preload("res://tools/ci/check_guard.gd")
const Sfx := preload("res://audio/sfx.gd")
const DeathAudio := preload("res://audio/death_audio.gd")
const WeaponMix := preload("res://audio/weapon_mix.gd")
const GSRes := preload("res://ui/theme/glass_shell.gd")
const CUES_PATH := "res://audio/cues.json"
const INDEX_PATH := "res://audio/clips/index.json"
const CLIPS_DIR := "res://audio/clips/"
const SFX_LITERAL_CUES := ["ambient_bed", "dmg_breach_vent", "engine", "gauss_charge", "hit", "hit_acid",
	"hit_debris_settle", "hit_glance", "patter_hull", "patter_shield", "puff", "salvo_tail",
	"shd_raise", "shield", "sting_loss", "sting_win", "ui_enemy", "ui_round", "ui_your"]
const DEATH_CUES := ["hulk_vent", "pop", "death_powerdown", "death_bed", "death_run", "death_vent",
	"death_crack", "boom_s", "boom_m", "boom_l", "chunk_cool", "death_tail", "bass_drop", "wreck"]

var failures := 0

class _ErrTap extends Logger:
	var _lock := Mutex.new()
	var _errors: Array[String] = []
	func _log_error(_fn: String, file: String, line: int, code: String, why: String, _n: bool, kind: int, _bt: Array[ScriptBacktrace]) -> void:
		var msg := why if not why.is_empty() else code
		if kind == Logger.ERROR_TYPE_WARNING or msg.contains("root certificate"): return
		_lock.lock(); _errors.append("%s (%s:%d)" % [msg, file, line]); _lock.unlock()
	func _log_message(_m: String, _e: bool) -> void: pass
	func snapshot() -> Array[String]:
		_lock.lock(); var out: Array[String] = _errors.duplicate(); _lock.unlock(); return out

func _init() -> void:
	GUARD.arm(self, "export_audio_manifest_check"); _run.call_deferred()
func _check(ok: bool, msg: String) -> void:
	if not ok: failures += 1; printerr("FAIL: ", msg)
static func _read_text(path: String) -> String:
	return FileAccess.get_file_as_string(path) if FileAccess.file_exists(path) else ""
static func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path): return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed as Dictionary if parsed is Dictionary else {}
static func _header_error(path: String, size: int, hdr: PackedByteArray) -> String:
	if size <= 0 or hdr.is_empty(): return "empty or missing clip: " + path
	var ext := path.get_extension().to_lower()
	if ext == "ogg": return "" if hdr.size() >= 4 and hdr.slice(0, 4) == "OggS".to_utf8_buffer() else "bad OggS magic: " + path
	if ext == "wav": return "" if size >= 12 and hdr.size() >= 12 and hdr.slice(0, 4) == "RIFF".to_utf8_buffer() and hdr.slice(8, 12) == "WAVE".to_utf8_buffer() else "bad RIFF/WAVE magic: " + path
	return "unsupported audio extension: " + path

static func _resolve_key(key: String, idx: Dictionary, out: Dictionary, errs: Array[String], src: String) -> void:
	if key.is_empty(): errs.append("empty clip key in " + src); return
	if not idx.has(key): errs.append("clip set '%s' missing from clips/index.json (%s)" % [key, src]); return
	var files: Variant = idx[key]
	if not (files is Array) or (files as Array).is_empty(): errs.append("clip set '%s' empty (%s)" % [key, src]); return
	for raw: Variant in (files as Array):
		if not (raw is String): errs.append("non-string clip entry in '%s'" % key); continue
		var fn: String = raw
		if fn.is_empty() or fn != fn.strip_edges() or fn.begins_with("res://") or fn.begins_with("/") or fn.contains("..") or fn.contains("\\"):
			errs.append("invalid relative clip filename '%s' in '%s'" % [fn, key]); continue
		out[CLIPS_DIR + fn] = true
static func _collect_clips(cues: Dictionary, idx: Dictionary, req_cues: Array[String], extra_keys: Array[String], errs: Array[String]) -> Array[String]:
	var out := {}
	for req in req_cues:
		if not cues.has(req): errs.append("required script cue missing from cues: " + req)
	for cv: Variant in cues:
		var cname := str(cv); var cval: Variant = cues[cv]
		if not (cval is Dictionary): errs.append("cue '%s' is not a Dictionary" % cname); continue
		var cue: Dictionary = cval; var branches: Array = [[cname, cue]]; var vars_v: Variant = cue.get("variants", null)
		if vars_v is Dictionary:
			for vn: Variant in (vars_v as Dictionary): branches.append(["%s:%s" % [cname, str(vn)], (vars_v as Dictionary)[vn]])
		for br: Array in branches:
			var bname := str(br[0])
			if not (br[1] is Dictionary): errs.append("branch '%s' is not a Dictionary" % bname); continue
			var lv: Variant = (br[1] as Dictionary).get("layers", null)
			if not (lv is Array) or (lv as Array).is_empty(): errs.append("branch '%s' missing layers" % bname); continue
			for item: Variant in (lv as Array):
				var sval: Variant = (item as Dictionary).get("s", null) if item is Dictionary else null
				if not (sval is String) or (sval as String).is_empty(): errs.append("layer missing string 's' in " + bname); continue
				_resolve_key(sval as String, idx, out, errs, bname)
		var gv_root: Variant = cue.get("take_gain_db", null)
		if gv_root is Dictionary:
			for gv: Variant in (gv_root as Dictionary).values():
				if not (gv is Dictionary): continue
				for bv: Variant in (gv as Dictionary).values():
					if bv is Dictionary:
						for bk: Variant in (bv as Dictionary): _resolve_key(str(bk), idx, out, errs, cname + ":take_gain_db")
	for k in extra_keys: _resolve_key(k, idx, out, errs, "script_const")
	var paths: Array[String] = []
	for pv: Variant in out: paths.append(str(pv))
	paths.sort(); return paths

static func _split_filters(raw: String) -> Array[String]:
	var out: Array[String] = []
	for part in raw.split(",", false):
		var s := part.strip_edges()
		if not s.is_empty(): out.append(s)
	return out
static func _matches(path: String, pats: Array[String]) -> bool:
	var bare := path.trim_prefix("res://")
	for pat in pats:
		if path.matchn(pat) or bare.matchn(pat): return true
	return false
static func _excluded(path: String, pats: Array[String]) -> bool:
	var cur := path
	while cur != "res://" and not cur.is_empty():
		if _matches(cur, pats) or (cur != path and _matches(cur + "/", pats)): return true
		var up := cur.get_base_dir()
		if up == cur: break
		cur = up
	return false
static func _check_preset(preset: Dictionary, clips: Array[String], manifests: Array[String]) -> Array[String]:
	var errs: Array[String] = []; var ef := str(preset.get("export_filter", "")).strip_edges()
	var inc := _split_filters(str(preset.get("include_filter", ""))); var exc := _split_filters(str(preset.get("exclude_filter", "")))
	var listed := {}; var ef_raw: Variant = preset.get("export_files", PackedStringArray())
	if ef_raw is PackedStringArray:
		for raw_p: String in (ef_raw as PackedStringArray):
			var np := raw_p.strip_edges()
			if not np.is_empty(): listed[np if np.begins_with("res://") else "res://" + np] = true
	if _excluded("res://audio/clips/_probe.ogg", exc): errs.append("exclude_filter blocks audio/clips directory")
	var all_req: Array[String] = []; all_req.append_array(clips); all_req.append_array(manifests)
	for p in all_req:
		if _excluded(p, exc): errs.append("exclude_filter excludes audio asset: " + p)
	if ef == "all_resources" or ef == "exclude":
		for p in all_req:
			if ef == "exclude" and listed.has(p): errs.append("export_files excludes asset: " + p)
		for m in manifests:
			if not _matches(m, inc): errs.append("include_filter omits manifest: " + m)
	elif ef == "resources":
		for p in all_req:
			if not listed.has(p) and not _matches(p, inc): errs.append("export_filter=resources omits asset: " + p)
	elif ef == "scenes":
		# Godot skips non-scene export_files in scenes mode; dynamically loaded audio needs include_filter coverage.
		for p in all_req:
			if not _matches(p, inc): errs.append("export_filter=scenes omits dynamic audio from include_filter: " + p)
	else: errs.append("unsupported export_filter: " + ef)
	return errs

static func _seg_match(rel: String, pat: String) -> bool:
	if pat.contains("**"): return rel.match(pat) or rel.match(pat.replace("**/", ""))
	var ps := pat.split("/"); var rs := rel.split("/")
	if ps.size() != rs.size(): return false
	for i in ps.size():
		if not rs[i].match(ps[i]): return false
	return true
static func _apply_gitignore(rel: String, text: String, state: Array[bool]) -> void:
	for raw_line in text.split("\n"):
		var line := raw_line.strip_edges()
		if line.is_empty() or line.begins_with("#"): continue
		var neg := line.begins_with("!"); var raw_p := (line.substr(1) if neg else line).strip_edges()
		var rooted := raw_p.begins_with("/"); var p := raw_p.trim_prefix("/")
		if p.is_empty(): continue
		if p.ends_with("/"):
			var d := p.trim_suffix("/")
			if rel.match(d + "/*") or (not rooted and not d.contains("/") and rel.match("*/" + d + "/*")): state[0] = not neg
		else:
			var hit := _seg_match(rel, p) if (rooted or p.contains("/")) else rel.get_file().match(p)
			if hit: state[1] = not neg
static func _check_gitignore(root_text: String, audio_text := "", clips_text := "") -> Array[String]:
	var errs: Array[String] = []
	for probe in ["audio/clips/sample.ogg.import", "audio/clips/sample.wav.import", "audio/sample.ogg.import"]:
		var state: Array[bool] = [false, false]
		_apply_gitignore(probe, root_text, state)
		if not audio_text.is_empty(): _apply_gitignore(probe.trim_prefix("audio/"), audio_text, state)
		if not clips_text.is_empty() and probe.begins_with("audio/clips/"): _apply_gitignore(probe.trim_prefix("audio/clips/"), clips_text, state)
		if not (state[0] or state[1]): errs.append("gitignore does not ignore audio sidecar: " + probe)
	return errs

func _run_negative_tests(all_cues: Dictionary, idx: Dictionary, req_cues: Array[String], extra_keys: Array[String], sample_clip: String) -> void:
	for row: Array in [["res://audio/clips/missing.ogg", 0, PackedByteArray(), false], ["res://audio/clips/bad.ogg", 16, "FAKE_AUDIO_BYTES".to_utf8_buffer(), false],
		["res://audio/clips/short.ogg", 3, "Ogg".to_utf8_buffer(), false], ["res://audio/clips/bad.wav", 16, "NOPE1234WAVE5678".to_utf8_buffer(), false],
		["res://audio/clips/bad2.wav", 16, "RIFF1234AVI 5678".to_utf8_buffer(), false], ["res://audio/clips/bad.mp3", 16, "OggS000000000000".to_utf8_buffer(), false],
		["res://audio/clips/ok.wav", 44, "RIFF0000WAVE".to_utf8_buffer(), true]]:
		_check(_header_error(str(row[0]), int(row[1]), row[2] as PackedByteArray).is_empty() == bool(row[3]), "header self-test: " + str(row[0]))
	var bad_layer := all_cues.duplicate(true); var ne1: Array[String] = []
	if bad_layer.has("shd_raise"): (((bad_layer["shd_raise"] as Dictionary)["layers"] as Array)[0] as Dictionary)["s"] = "shd_raise_0.ogg"
	var np1 := _collect_clips(bad_layer, idx, req_cues, extra_keys, ne1)
	_check(not ne1.is_empty() and not np1.has("res://audio/clips/shd_raise_0.ogg"), "neg: layer filename s=shd_raise_0.ogg fails")
	var renamed := all_cues.duplicate(true); var erased := false; var ne2: Array[String] = []
	if renamed.has("shd_raise"): renamed["shd_raise_renamed"] = renamed["shd_raise"]; erased = renamed.erase("shd_raise")
	var _np2 := _collect_clips(renamed, idx, req_cues, extra_keys, ne2)
	_check(erased and not ne2.is_empty(), "neg: renamed required cue shd_raise fails")
	var no_req: Array[String] = []; var no_extra: Array[String] = []
	for case: Array in [[{"c": {"layers": [{"s": "missing"}]}}, {}, "missing clip key"], [{"c": {"layers": [{"s": "e"}]}}, {"e": []}, "empty clip list"],
		[{"c": {"layers": [{"s": "k"}]}}, {"k": ["../x.ogg"]}, "traversal"], [{"c": {"layers": [{"s": "k"}]}}, {"k": ["res://audio/clips/x.ogg"]}, "res:// in index"],
		[{"c": {"layers": []}}, {}, "empty layers"], [{"c": {"layers": [{}]}}, {}, "layer missing s"]]:
		var ne: Array[String] = []; var np := _collect_clips(case[0] as Dictionary, case[1] as Dictionary, no_req, no_extra, ne)
		_check(np.is_empty() and not ne.is_empty(), "neg: %s fails" % str(case[2]))
	var sc: Array[String] = [sample_clip]; var mf: Array[String] = [CUES_PATH, INDEX_PATH]
	var fixed := {"export_filter": "all_resources", "include_filter": "*.json", "exclude_filter": "*/test/*, audio/build/*", "export_files": PackedStringArray()}
	_check(_check_preset(fixed, sc, mf).is_empty(), "pos: fixed baseline preset passes")
	for pat in ["audio/clips/*", "audio/clips", "*.ogg", sample_clip.trim_prefix("res://")]:
		var m := fixed.duplicate(true); m["exclude_filter"] = str(m["exclude_filter"]) + ", " + pat
		_check(not _check_preset(m, sc, mf).is_empty(), "neg: exclude '%s' fails" % pat)
	for sp: Array in [["include_filter", "", PackedStringArray(), "empty include_filter"], ["export_filter", "resources", PackedStringArray(), "uncovered resources"],
		["export_filter", "scenes", PackedStringArray([sample_clip, CUES_PATH, INDEX_PATH]), "scenes skips non-scene export_files"],
		["export_filter", "exclude", PackedStringArray([sample_clip]), "export_files exclusion"]]:
		var m := fixed.duplicate(true); m[str(sp[0])] = sp[1]; m["export_files"] = sp[2]
		_check(not _check_preset(m, sc, mf).is_empty(), "neg: %s fails" % str(sp[3]))
	var scenes_ok := fixed.duplicate(true); scenes_ok["export_filter"] = "scenes"; scenes_ok["include_filter"] = "*.json, *.ogg, *.wav"
	_check(_check_preset(scenes_ok, sc, mf).is_empty(), "pos: scenes with *.json, *.ogg, *.wav include_filter passes")
	for gi_bad in [".godot/\n", "/*.import\n", "*.import\n!*.import\n", "*.import\n!audio/clips/*.ogg.import\n", "*.import\n!audio/**/*.import\n", "*.import\n!*.import\naudio/*.import\n"]:
		_check(not _check_gitignore(gi_bad).is_empty(), "neg: gitignore rejects un-ignored audio import")
	_check(not _check_gitignore("*.import\n", "!*.import\n").is_empty(), "neg: nested audio/.gitignore !*.import fails")
	_check(_check_gitignore("*.import\n!*.import\naudio/**/*.import\n").is_empty(), "pos: later re-ignore rule restores ignore")

func _run() -> void:
	var cues := _read_json(CUES_PATH); var idx := _read_json(INDEX_PATH); var all_cues := cues.duplicate()
	_check(not cues.is_empty() and not idx.is_empty(), "cues.json and clips/index.json parse cleanly")
	all_cues["shot_pass_by"] = Sfx.PASS_BY_CUE; all_cues["acid_sizzle"] = Sfx.ACID_SIZZLE; all_cues["shield_sputter"] = Sfx.SHIELD_SPUTTER
	_check(DeathAudio != null and not DeathAudio.CORE_ONSET.is_empty(), "death_audio.gd loads cleanly")
	var req_cues: Array[String] = []
	for grp: Array in [Sfx.EXPLOSION_CUES, Sfx.CUE_DUCKS.keys(), Sfx.CHARGE_LEAD.keys(), Sfx.TORP_BY_FACTION.values(), Sfx.HIT_BY_WEAPON.values(),
			Sfx.HIT_BY_TARGET.values(), Sfx.BITE_BY_WEAPON.values(), Sfx.LEGACY_TAIL_CUES, Sfx.LEGACY_PITCH_CUES,
			WeaponMix.BODY_FACTION_BY_CUE.keys(), WeaponMix.REFERENCE.keys(), SFX_LITERAL_CUES, DEATH_CUES]:
		for cv: Variant in grp: req_cues.append(str(cv))
	var extra_keys: Array[String] = ["ambient", WeaponMix.BODY_SET]; var collect_errs: Array[String] = []
	for kv: Variant in WeaponMix.BODY_BY_FACTION.values() + WeaponMix.BODY_GAIN_DB.keys(): extra_keys.append(str(kv))
	var clip_paths := _collect_clips(all_cues, idx, req_cues, extra_keys, collect_errs)
	for err in collect_errs: _check(false, err)
	_check(collect_errs.is_empty() and clip_paths.size() >= 300, "zero cue/layer errors and collected clips (%d)" % clip_paths.size())
	var tap := _ErrTap.new(); OS.add_logger(tap); var imported_n := 0; var sample_ogg := ""
	for p in clip_paths:
		if not FileAccess.file_exists(p): _check(false, "missing clip file: " + p); continue
		var f := FileAccess.open(p, FileAccess.READ)
		if f == null: _check(false, "cannot open clip: " + p); continue
		var herr := _header_error(p, f.get_length(), f.get_buffer(12)); f.close()
		if not herr.is_empty(): _check(false, herr); continue
		var ext := p.get_extension().to_lower()
		var raw: AudioStream = AudioStreamOggVorbis.load_from_file(p) if ext == "ogg" else AudioStreamWAV.load_from_file(p)
		_check(raw != null and raw.get_length() > 0.0, "raw headless load failed without .import: " + p)
		if sample_ogg.is_empty() and ext == "ogg": sample_ogg = p
		if GSRes._imported_ok(p):
			var loaded: Resource = ResourceLoader.load(p); imported_n += 1
			_check(loaded is AudioStream and (loaded as AudioStream).get_length() > 0.0, "ResourceLoader load failed: " + p)
	if not sample_ogg.is_empty():
		var mem_st := AudioStreamOggVorbis.load_from_buffer(FileAccess.get_file_as_bytes(sample_ogg))
		_check(mem_st != null and mem_st.get_length() > 0.0, "buffer decode works with zero .ogg.import sidecar")
	OS.remove_logger(tap); _check(tap.snapshot().is_empty(), "zero engine ERROR lines during audio load (%s)" % str(tap.snapshot()))
	var cfg := ConfigFile.new(); var preset_n := 0; var manifests: Array[String] = [CUES_PATH, INDEX_PATH]
	_check(FileAccess.file_exists("res://export_presets.cfg") and cfg.load("res://export_presets.cfg") == OK, "export_presets.cfg loads")
	for sec: String in cfg.get_sections():
		if not (sec.begins_with("preset.") and not sec.ends_with(".options")): continue
		preset_n += 1
		var pd := {"export_filter": cfg.get_value(sec, "export_filter", ""), "include_filter": cfg.get_value(sec, "include_filter", ""),
			"exclude_filter": cfg.get_value(sec, "exclude_filter", ""), "export_files": cfg.get_value(sec, "export_files", PackedStringArray())}
		for err in _check_preset(pd, clip_paths, manifests): _check(false, "%s: %s" % [sec, err])
	_check(preset_n >= 1 and FileAccess.file_exists("res://.gitignore"), "preset and godot/.gitignore present")
	for err in _check_gitignore(_read_text("res://.gitignore"), _read_text("res://audio/.gitignore"), _read_text("res://audio/clips/.gitignore")): _check(false, err)
	if not clip_paths.is_empty(): _run_negative_tests(all_cues, idx, req_cues, extra_keys, clip_paths[0])
	print("export_audio_manifest_check: %s (%d clips, %d imported, %d presets, %d failures)" % ["PASS" if failures == 0 else "FAIL", clip_paths.size(), imported_n, preset_n, failures])
	quit(1 if failures > 0 else 0)
