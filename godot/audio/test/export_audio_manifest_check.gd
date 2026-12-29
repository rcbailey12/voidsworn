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
	if key.begins_with("res://") or key.ends_with(".ogg") or key.ends_with(".wav"):
		var p := key if key.begins_with("res://") else CLIPS_DIR + key
		if p.begins_with("res://audio/") and not p.contains(".."): out[p] = true
		else: errs.append("invalid clip path: %s (%s)" % [p, src])
		return
	var files: Variant = idx.get(key, null)
	if not (files is Array) or (files as Array).is_empty(): errs.append("missing/empty clip set '%s' (%s)" % [key, src]); return
	for raw: Variant in (files as Array):
		var fn := str(raw).strip_edges(); var p := fn if fn.begins_with("res://") else CLIPS_DIR + fn
		if fn.is_empty() or fn.contains("..") or not p.begins_with("res://audio/"): errs.append("invalid clip entry '%s' in '%s'" % [fn, key])
		else: out[p] = true
static func _collect_clips(cues: Dictionary, idx: Dictionary, extra_keys: Array[String], errs: Array[String]) -> Array[String]:
	var out := {}
	for cv: Variant in cues:
		var cname := str(cv); var cval: Variant = cues[cv]
		if not (cval is Dictionary): errs.append("cue '%s' is not a Dictionary" % cname); continue
		var cue: Dictionary = cval; var branches: Array = [[cname, cue]]; var vars_v: Variant = cue.get("variants", null)
		if vars_v is Dictionary:
			for vn: Variant in (vars_v as Dictionary): branches.append(["%s:%s" % [cname, str(vn)], (vars_v as Dictionary)[vn]])
		for br: Array in branches:
			var lv: Variant = (br[1] as Dictionary).get("layers", null) if br[1] is Dictionary else null
			if lv is Array:
				for item: Variant in (lv as Array):
					if item is Dictionary and (item as Dictionary).has("s"): _resolve_key(str((item as Dictionary)["s"]), idx, out, errs, str(br[0]))
		var gv_root: Variant = cue.get("take_gain_db", null)
		if gv_root is Dictionary:
			for gv: Variant in (gv_root as Dictionary).values():
				if not (gv is Dictionary): continue
				for bv: Variant in (gv as Dictionary).values():
					if bv is Dictionary:
						for bk: Variant in (bv as Dictionary): _resolve_key(str(bk), idx, out, errs, cname + ":take_gain_db")
	for k in extra_keys: _resolve_key(k, idx, out, errs, "script_const")
	for ik: Variant in idx: _resolve_key(str(ik), idx, out, errs, "clips/index.json")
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
	elif ef == "resources" or ef == "scenes":
		for p in all_req:
			if not listed.has(p) and not _matches(p, inc): errs.append("export_filter=%s omits asset: %s" % [ef, p])
	else: errs.append("unsupported export_filter: " + ef)
	return errs
static func _check_gitignore(text: String) -> Array[String]:
	var errs: Array[String] = []; var has_ignore := false
	for raw_line in text.split("\n"):
		var line := raw_line.strip_edges(); var low := line.to_lower()
		if line.is_empty() or line.begins_with("#"): continue
		if line == "*.import": has_ignore = true
		elif line.begins_with("!") and ((low.contains(".import") and (low.contains("audio") or low.contains(".ogg") or low.contains(".wav"))) or low.begins_with("!audio/")):
			errs.append("gitignore un-ignores audio import: " + line)
	if not has_ignore: errs.append("gitignore missing *.import")
	return errs

func _run_negative_tests(base_preset: Dictionary, sample_clip: String) -> void:
	for row: Array in [["res://audio/clips/missing.ogg", 0, PackedByteArray(), false], ["res://audio/clips/bad.ogg", 16, "FAKE_AUDIO_BYTES".to_utf8_buffer(), false],
		["res://audio/clips/short.ogg", 3, "Ogg".to_utf8_buffer(), false], ["res://audio/clips/bad.wav", 16, "NOPE1234WAVE5678".to_utf8_buffer(), false],
		["res://audio/clips/bad2.wav", 16, "RIFF1234AVI 5678".to_utf8_buffer(), false], ["res://audio/clips/bad.mp3", 16, "OggS000000000000".to_utf8_buffer(), false],
		["res://audio/clips/ok.wav", 44, "RIFF0000WAVE".to_utf8_buffer(), true]]:
		_check(_header_error(str(row[0]), int(row[1]), row[2] as PackedByteArray).is_empty() == bool(row[3]), "header self-test: " + str(row[0]))
	var empty_keys: Array[String] = []; var sc: Array[String] = [sample_clip]; var mf: Array[String] = [CUES_PATH, INDEX_PATH]
	for case: Array in [[{"bad": {"layers": [{"s": "missing"}]}}, {}, "missing clip key"],
		[{"bad": {"layers": [{"s": "e"}]}}, {"e": []}, "empty clip list"], [{"bad": {"layers": [{"s": "k"}]}}, {"k": ["../x.ogg"]}, "traversal"]]:
		var ne: Array[String] = []; var np := _collect_clips(case[0] as Dictionary, case[1] as Dictionary, empty_keys, ne)
		_check(np.is_empty() and not ne.is_empty(), "neg: %s fails" % str(case[2]))
	for pat in ["audio/clips/*", "audio/clips", "*.ogg", sample_clip.trim_prefix("res://")]:
		var m := base_preset.duplicate(true); m["exclude_filter"] = str(m.get("exclude_filter", "")) + ", " + pat
		_check(not _check_preset(m, sc, mf).is_empty(), "neg: exclude '%s' fails" % pat)
	for sp: Array in [["include_filter", "", PackedStringArray(), "empty include_filter"],
		["export_filter", "resources", PackedStringArray(), "uncovered resources"], ["export_filter", "exclude", PackedStringArray([sample_clip]), "export_files exclusion"]]:
		var m := base_preset.duplicate(true); m[str(sp[0])] = sp[1]; m["export_files"] = sp[2]
		_check(not _check_preset(m, sc, mf).is_empty(), "neg: %s fails" % str(sp[3]))
	_check(not _check_gitignore(".godot/\n").is_empty() and not _check_gitignore("*.import\n!audio/clips/*.ogg.import\n").is_empty(), "neg: gitignore checks fail")

func _run() -> void:
	var cues := _read_json(CUES_PATH); var idx := _read_json(INDEX_PATH); var all_cues := cues.duplicate()
	_check(not cues.is_empty() and not idx.is_empty(), "cues.json and clips/index.json parse cleanly")
	all_cues["shot_pass_by"] = Sfx.PASS_BY_CUE; all_cues["acid_sizzle"] = Sfx.ACID_SIZZLE; all_cues["shield_sputter"] = Sfx.SHIELD_SPUTTER
	_check(DeathAudio != null and not DeathAudio.CORE_ONSET.is_empty(), "death_audio.gd loads cleanly")
	for grp: Array in [Sfx.EXPLOSION_CUES, Sfx.CUE_DUCKS.keys(), Sfx.CHARGE_LEAD.keys(), Sfx.TORP_BY_FACTION.values(), Sfx.HIT_BY_WEAPON.values(),
			Sfx.HIT_BY_TARGET.values(), Sfx.BITE_BY_WEAPON.values(), Sfx.LEGACY_TAIL_CUES, Sfx.LEGACY_PITCH_CUES, WeaponMix.BODY_FACTION_BY_CUE.keys(), WeaponMix.REFERENCE.keys(), DEATH_CUES]:
		for cv: Variant in grp: _check(all_cues.has(str(cv)), "script cue missing: " + str(cv))
	var extra_keys: Array[String] = ["ambient", WeaponMix.BODY_SET]; var collect_errs: Array[String] = []
	for kv: Variant in WeaponMix.BODY_BY_FACTION.values() + WeaponMix.BODY_GAIN_DB.keys(): extra_keys.append(str(kv))
	var clip_paths := _collect_clips(all_cues, idx, extra_keys, collect_errs)
	for err in collect_errs: _check(false, err)
	_check(clip_paths.size() >= 300, "collected referenced clips (%d)" % clip_paths.size())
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
	var cfg := ConfigFile.new(); var first_preset := {}; var preset_n := 0; var manifests: Array[String] = [CUES_PATH, INDEX_PATH]
	_check(FileAccess.file_exists("res://export_presets.cfg") and cfg.load("res://export_presets.cfg") == OK, "export_presets.cfg loads")
	for sec: String in cfg.get_sections():
		if not (sec.begins_with("preset.") and not sec.ends_with(".options")): continue
		preset_n += 1
		var pd := {"export_filter": cfg.get_value(sec, "export_filter", ""), "include_filter": cfg.get_value(sec, "include_filter", ""),
			"exclude_filter": cfg.get_value(sec, "exclude_filter", ""), "export_files": cfg.get_value(sec, "export_files", PackedStringArray())}
		if first_preset.is_empty(): first_preset = pd
		for err in _check_preset(pd, clip_paths, manifests): _check(false, "%s: %s" % [sec, err])
	_check(preset_n >= 1 and FileAccess.file_exists("res://.gitignore"), "preset and godot/.gitignore present")
	for err in _check_gitignore(FileAccess.get_file_as_string("res://.gitignore") if FileAccess.file_exists("res://.gitignore") else ""): _check(false, err)
	if not first_preset.is_empty() and not clip_paths.is_empty(): _run_negative_tests(first_preset, clip_paths[0])
	print("export_audio_manifest_check: %s (%d clips, %d imported, %d presets, %d failures)" % ["PASS" if failures == 0 else "FAIL", clip_paths.size(), imported_n, preset_n, failures])
	quit(1 if failures > 0 else 0)
