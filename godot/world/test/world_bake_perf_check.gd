extends SceneTree
# Issue 4107 (Wave 5C): behavioral regression test for world_bake.gd:
#   1. Binary .bake serialization for backdrop planets, moons, RGBA8 skies and packed half_mips height
#      (zero .png files written, bit-exact pixel and mipmap parity).
#   2. Backwards-compatible legacy .png read fallback, stale .png cleanup on .bake overwrite,
#      and safe null fallback on corrupt/truncated .bake files.
#   3. Disk-cached SPIR-V / .rdbin bytecode keying (GLSL + engine version), non-4-aligned blob
#      round-trip, checksum/header corruption rejection + auto-delete, and bounded directory pruning.
#   4. Per-worker local RenderingDevice thread affinity (zero cross-thread RD/RID statics,
#      zero main-thread RD/RID free in clear_static()), worker_count = 2 multi-worker clean
#      shutdown across WorldBakes and custom-named service instances, and zero orphan nodes.

const GUARD := preload("res://tools/ci/check_guard.gd")
const BAKE := preload("res://world/world_bake.gd")
const SMALL := Vector2i(32, 16)

var failures := 0
var _root_dir := OS.get_temp_dir().path_join("world_bake_perf_check_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()])


class ThreadAffinityBake extends BAKE:
	var rec_mutex := Mutex.new()
	var create_tids: Array[int] = []
	var free_tids: Array[int] = []

	func _owner() -> Node:
		return self

	func _display_renderer() -> String:
		return "forward_plus"

	func _create_local_device() -> RenderingDevice:
		rec_mutex.lock()
		create_tids.append(OS.get_thread_caller_id())
		rec_mutex.unlock()
		return null

	func _free_device(worker: Worker) -> void:
		rec_mutex.lock()
		free_tids.append(OS.get_thread_caller_id())
		rec_mutex.unlock()
		super._free_device(worker)

	func _canvas(_code: String, _params: Dictionary, size: Vector2i, _job: Dictionary = {}) -> Image:
		await get_tree().process_frame
		var img := Image.create_empty(size.x, size.y, false, Image.FORMAT_RGBA8)
		img.fill(Color(0.2, 0.3, 0.4, 1.0))
		return img


func _init() -> void:
	GUARD.arm(self, "world_bake_perf_check", 60.0)
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	if ok:
		print("  ok: " + what)
	else:
		failures += 1
		printerr("  FAIL: " + what)


static func _patterned_rgba8(size: Vector2i, salt: int) -> Image:
	var img := Image.create_empty(size.x, size.y, false, Image.FORMAT_RGBA8)
	for y in size.y:
		for x in size.x:
			var r := ((x * 7 + y * 13 + salt * 29) & 255) / 255.0
			var g := ((x * 17 + y * 5 + salt * 41) & 255) / 255.0
			var b := ((x * 3 + y * 19 + salt * 53) & 255) / 255.0
			var a := ((x * 11 + y * 23 + salt * 7 + 31) & 255) / 255.0
			img.set_pixel(x, y, Color(r, g, b, a))
	return img


static func _rm_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	for d in DirAccess.get_directories_at(path):
		_rm_tree(path.path_join(d))
	for f in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(f))
	DirAccess.remove_absolute(path)


func _run() -> void:
	var cache_dir := _root_dir.path_join("bakes")
	var spirv_dir := _root_dir.path_join("spirv")
	DirAccess.make_dir_recursive_absolute(cache_dir)
	DirAccess.make_dir_recursive_absolute(spirv_dir)

	_test_binary_bake_roundtrip(cache_dir)
	_test_half_mips_roundtrip(cache_dir)
	_test_legacy_png_and_corrupt_bake(cache_dir)
	_test_spirv_disk_cache(spirv_dir)
	await _test_per_worker_rd_thread_affinity_contract(cache_dir)
	await _test_headless_fallback_and_clear_static(cache_dir, spirv_dir)

	BAKE._spirv_dir_override = ""
	BAKE.clear_static()
	_rm_tree(_root_dir)
	if failures == 0:
		print("PASS: world_bake binary .bake cache, SPIR-V disk cache, and persistent RD teardown")
	else:
		printerr("FAIL: world_bake_perf_check (%d failures)" % failures)
	quit(0 if failures == 0 else 1)


func _test_binary_bake_roundtrip(cache_dir: String) -> void:
	var labels := [
		["planet|3|101|a", 1],
		["planet|3|101|b", 2],
		["moon|2|202", 3],
		["sky|nebula|303", 4],
	]
	for item in labels:
		var label: String = item[0]
		var salt: int = item[1]
		var key := BAKE.cache_key(label, "shader_body", {"seed": salt}, SMALL)
		var src := _patterned_rgba8(SMALL, salt)
		var res := BAKE._mip_result(src, "baked", {}, false, false, true)
		var to_save: Image = res.get("save") as Image
		_check(to_save != null and to_save.has_mipmaps() and to_save.get_format() == Image.FORMAT_RGBA8,
			"%s _mip_result prepares mipmapped RGBA8 for binary .bake save" % label)
		var stages := {}
		var saved := BAKE._save(key, to_save, {}, stages, cache_dir)
		var bake_path := cache_dir.path_join(key + BAKE.BOARD_SUFFIX)
		var png_path := cache_dir.path_join(key + ".png")
		_check(saved and FileAccess.file_exists(bake_path) and not FileAccess.file_exists(png_path),
			"%s saves as binary .bake and writes zero .png files" % label)
		var hit: Image = BAKE._disk_hit({"folder": cache_dir, "key": key, "size": SMALL}, false, false, false) as Image
		_check(hit != null and hit.has_mipmaps() and hit.get_format() == Image.FORMAT_RGBA8 and hit.get_size() == SMALL,
			"%s warm .bake disk hit loads mipmapped RGBA8 directly" % label)
		_check(hit != null and hit.get_data() == to_save.get_data(),
			"%s warm .bake disk hit matches cold pixels and full mip chain bit-for-bit" % label)


func _test_half_mips_roundtrip(cache_dir: String) -> void:
	var key := BAKE.cache_key("planet|height|404", "height_shader", {"pass_id": 1}, SMALL)
	var src := _patterned_rgba8(SMALL, 9)
	var cold := BAKE._mip_result(src, "baked", {}, true, false, true)
	var cold_rf: Image = cold.get("maps") as Image
	var save_raw: Image = cold.get("save") as Image
	_check(cold_rf != null and cold_rf.get_format() == Image.FORMAT_RF and cold_rf.has_mipmaps(),
		"half_mips cold result converts to mipmapped FORMAT_RF")
	_check(save_raw != null and save_raw.get_format() == Image.FORMAT_RGBA8 and save_raw.has_mipmaps(),
		"half_mips persists unconverted mipmapped RGBA8 for lossless reload")
	var saved := BAKE._save(key, save_raw, {}, {}, cache_dir)
	_check(saved and FileAccess.file_exists(cache_dir.path_join(key + BAKE.BOARD_SUFFIX))
		and not FileAccess.file_exists(cache_dir.path_join(key + ".png")),
		"half_mips writes binary .bake without .png")
	var hit: Image = BAKE._disk_hit({"folder": cache_dir, "key": key, "size": SMALL}, false, false, false) as Image
	var warm := BAKE._mip_result(hit, "loaded", {}, true)
	var warm_rf: Image = warm.get("maps") as Image
	_check(warm_rf != null and warm_rf.get_data() == cold_rf.get_data(),
		"half_mips warm .bake load decodes identical FORMAT_RF height data")


func _test_legacy_png_and_corrupt_bake(cache_dir: String) -> void:
	var legacy_key := BAKE.cache_key("legacy|planet|505", "legacy", {}, SMALL)
	var legacy_img := _patterned_rgba8(SMALL, 12)
	var png_path := cache_dir.path_join(legacy_key + ".png")
	var bake_path := cache_dir.path_join(legacy_key + BAKE.BOARD_SUFFIX)
	var png_bytes: PackedByteArray = legacy_img.save_png_to_buffer()
	var pf := FileAccess.open(png_path, FileAccess.WRITE)
	var seeded_ok := pf != null and not png_bytes.is_empty() and pf.store_buffer(png_bytes)
	if pf != null:
		pf.close()
	_check(seeded_ok, "seeded legacy .png fixture in temp dir")

	var hit: Image = BAKE._disk_hit({"folder": cache_dir, "key": legacy_key, "size": SMALL}, false, false, false) as Image
	var same_pixels := hit != null and hit.get_size() == SMALL
	if same_pixels:
		for y in SMALL.y:
			for x in SMALL.x:
				if hit.get_pixel(x, y) != legacy_img.get_pixel(x, y):
					same_pixels = false
					break
			if not same_pixels:
				break
	_check(same_pixels, "legacy pre-Wave-5C .png cache still loads losslessly via fallback")

	# Corrupt .bake alongside valid .png falls back to .png instead of crashing.
	var cf := FileAccess.open(bake_path, FileAccess.WRITE)
	cf.store_buffer(PackedByteArray([1, 2, 3, 4, 5, 6, 7]))
	cf.close()
	var fallback: Image = BAKE._disk_hit({"folder": cache_dir, "key": legacy_key, "size": SMALL}, false, false, false) as Image
	_check(fallback != null and fallback.get_size() == SMALL,
		"truncated .bake falls back cleanly to valid legacy .png when present")

	# Saving a new .bake for the same key replaces the corrupt .bake and removes the stale .png.
	var replacement := _patterned_rgba8(SMALL, 19)
	replacement.generate_mipmaps()
	_check(BAKE._save(legacy_key, replacement, {}, {}, cache_dir), "saving binary .bake over legacy key succeeds")
	_check(FileAccess.file_exists(bake_path) and not FileAccess.file_exists(png_path),
		"saving binary .bake removes stale legacy .png for the same key")

	# Corrupt .bake alone returns null cleanly (triggers clean re-bake).
	var bad_key := BAKE.cache_key("corrupt|only|606", "bad", {}, SMALL)
	var bad_path := cache_dir.path_join(bad_key + BAKE.BOARD_SUFFIX)
	var bf := FileAccess.open(bad_path, FileAccess.WRITE)
	bf.store_buffer(PackedByteArray([9, 8, 7, 6]))
	bf.close()
	_check(BAKE._disk_hit({"folder": cache_dir, "key": bad_key, "size": SMALL}, false, false, false) == null,
		"corrupt standalone .bake returns null cleanly")


func _test_spirv_disk_cache(spirv_dir: String) -> void:
	BAKE._spirv_dir_override = spirv_dir
	var k_a := BAKE.spirv_cache_key("#version 450\nvoid main(){}", "4.7.2|abc")
	var k_b := BAKE.spirv_cache_key("#version 450\nvoid main(){ int x=1; }", "4.7.2|abc")
	var k_v := BAKE.spirv_cache_key("#version 450\nvoid main(){}", "4.7.3|def")
	_check(k_a.length() == 64 and k_a != k_b and k_a != k_v,
		"SPIR-V cache key changes on both GLSL source edits and Godot engine version changes")

	# 4-byte-aligned .spv payload round-trip.
	var spv_bytes := PackedByteArray()
	spv_bytes.resize(256)
	for i in spv_bytes.size():
		spv_bytes[i] = (i * 37 + 11) & 255
	_check(BAKE.save_spirv_cache(k_a, spv_bytes), "save_spirv_cache writes .spv blob")
	_check(BAKE.load_spirv_cache(k_a) == spv_bytes, "load_spirv_cache returns bit-exact .spv bytecode")

	# Non-4-byte-aligned .rdbin payload round-trip (compressed shader binary).
	var rdbin_bytes := PackedByteArray()
	rdbin_bytes.resize(137)
	for i in rdbin_bytes.size():
		rdbin_bytes[i] = (i * 53 + 7) & 255
	_check(BAKE.save_spirv_cache(k_a, rdbin_bytes, "", ".rdbin"), "save_spirv_cache writes non-4-aligned .rdbin blob")
	_check(BAKE.load_spirv_cache(k_a, "", ".rdbin") == rdbin_bytes,
		"load_spirv_cache returns bit-exact non-4-aligned .rdbin bytecode")

	var leftover_tmp := false
	for fname in DirAccess.get_files_at(spirv_dir):
		if fname.ends_with(".tmp"):
			leftover_tmp = true
	_check(not leftover_tmp, "SPIR-V atomic cache writes leave zero .tmp files")

	# Corruption rejection + automatic deletion for payload bit-flip, truncation, bad magic and bad version.
	var spv_path := spirv_dir.path_join(k_a + ".spv")
	var raw := FileAccess.get_file_as_bytes(spv_path)
	raw[raw.size() - 1] = raw[raw.size() - 1] ^ 0x55
	var f := FileAccess.open(spv_path, FileAccess.WRITE)
	f.store_buffer(raw)
	f.close()
	_check(BAKE.load_spirv_cache(k_a).is_empty() and not FileAccess.file_exists(spv_path),
		"checksum mismatch rejects corrupt SPIR-V cache file and auto-deletes it")

	var bad_magic := BAKE.pack_spirv_blob(spv_bytes)
	bad_magic[0] = "X".unicode_at(0)
	_check(BAKE.unpack_spirv_blob(bad_magic).is_empty(), "bad SPIR-V magic is rejected")

	var bad_ver := BAKE.pack_spirv_blob(spv_bytes)
	bad_ver.encode_u32(4, BAKE.SPIRV_VERSION + 1)
	_check(BAKE.unpack_spirv_blob(bad_ver).is_empty(), "mismatched SPIR-V header version is rejected")

	var trunc := BAKE.pack_spirv_blob(spv_bytes).slice(0, BAKE.SPIRV_HEADER_BYTES + 12)
	_check(BAKE.unpack_spirv_blob(trunc).is_empty(), "truncated SPIR-V blob is rejected")

	# Bounded pruning preserves stranger files and keeps cache entries at or below SPIRV_CACHE_MAX_FILES.
	var stranger := spirv_dir.path_join("keep_stranger.txt")
	var sf := FileAccess.open(stranger, FileAccess.WRITE)
	sf.store_string("hands off")
	sf.close()
	var newest_key := ""
	for i in BAKE.SPIRV_CACHE_MAX_FILES + 5:
		newest_key = BAKE.spirv_cache_key("prune_case_%d" % i, "4.7.2|prune")
		BAKE.save_spirv_cache(newest_key, spv_bytes)
	var spv_count := 0
	for fname in DirAccess.get_files_at(spirv_dir):
		if fname.ends_with(".spv") or fname.ends_with(".rdbin"):
			spv_count += 1
	_check(spv_count <= BAKE.SPIRV_CACHE_MAX_FILES and FileAccess.file_exists(stranger)
		and FileAccess.file_exists(spirv_dir.path_join(newest_key + ".spv")),
		"SPIR-V disk cache prunes to SPIRV_CACHE_MAX_FILES while keeping newest entry and stranger files")


func _test_per_worker_rd_thread_affinity_contract(cache_dir: String) -> void:
	# Inspect BAKE script metadata directly: zero shared RD/pipeline statics, zero RenderingDevice/RID statics.
	var forbidden := {"_shared_rd": true, "_shared_pipelines": true, "_shared_rd_closing": true, "_shared_rd_mutex": true}
	var found_forbidden: Array[String] = []
	var found_gpu_static: Array[String] = []
	var bake_script: Script = BAKE
	for prop in bake_script.get_script_property_list():
		var pname := String(prop.get("name", ""))
		if forbidden.has(pname):
			found_forbidden.append(pname)
		var cname := String(prop.get("class_name", ""))
		if cname == "RenderingDevice" or int(prop.get("type", TYPE_NIL)) == TYPE_RID:
			found_gpu_static.append(pname)
	_check(found_forbidden.is_empty(),
		"world_bake.gd exposes zero cross-thread _shared_rd / _shared_pipelines statics (found=%s)" % str(found_forbidden))
	_check(found_gpu_static.is_empty(),
		"world_bake.gd declares zero RenderingDevice or RID script properties (found=%s)" % str(found_gpu_static))

	# Behavioral proof: with worker_count = 2, device creation and _free_device() run strictly on
	# worker OS threads (never on the main thread), including for non-WorldBakes service teardown.
	var main_tid := OS.get_thread_caller_id()
	var old_cache := OS.get_environment("VS_WORLD_CACHE")
	var had_cache := OS.has_environment("VS_WORLD_CACHE")
	OS.set_environment("VS_WORLD_CACHE", cache_dir)
	var probe := ThreadAffinityBake.new()
	probe.name = "AffinityProbeService"
	probe.worker_count = 2
	root.add_child(probe)
	var shader_src := "shader_type canvas_item;\nuniform float tag;\nvoid fragment() { COLOR = vec4(tag, 0.25, 0.5, 1.0); }\n"
	var ka: String = probe.request_bake("aff_a", shader_src, {"tag": 0.1}, Vector2i(8, 8), 1, false, false, false, false)
	var kb: String = probe.request_bake("aff_b", shader_src, {"tag": 0.9}, Vector2i(8, 8), 1, false, false, false, false)
	var probe_slots: Array = probe._workers.duplicate()
	var create_tids: Array[int] = probe.create_tids
	var free_tids: Array[int] = probe.free_tids
	await probe.result(ka)
	await probe.result(kb)
	probe.queue_free()
	await process_frame
	await process_frame
	if had_cache:
		OS.set_environment("VS_WORLD_CACHE", old_cache)
	else:
		OS.unset_environment("VS_WORLD_CACHE")
	var create_off_main := not create_tids.is_empty() and create_tids.all(func(tid: int) -> bool: return tid != main_tid)
	var unique_free_tids := {}
	for tid in free_tids:
		unique_free_tids[tid] = true
	var free_on_both_workers := free_tids.size() == 2 and unique_free_tids.size() == 2 and not unique_free_tids.has(main_tid)
	_check(probe_slots.size() == 2 and create_off_main and free_on_both_workers,
		"per-worker _create_local_device and _free_device run strictly on both worker threads, never main (creates=%s frees=%s main=%d)" % [
			str(create_tids), str(free_tids), main_tid])


func _test_headless_fallback_and_clear_static(cache_dir: String, spirv_dir: String) -> void:
	BAKE._spirv_dir_override = spirv_dir
	var before_orphans := Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)
	for cycle in 2:
		var svc := BAKE.service(self)
		svc.worker_count = 2
		# Seed a binary .bake in cache_dir and run a real worker lookup + headless compute fallback.
		var k_hit := BAKE.cache_key("cycle|%d|hit" % cycle, "", {}, SMALL)
		var seeded := _patterned_rgba8(SMALL, 30 + cycle)
		seeded.generate_mipmaps()
		BAKE._save(k_hit, seeded, {}, {}, cache_dir)
		var hit_img: Image = BAKE._disk_hit({"folder": cache_dir, "key": k_hit, "size": SMALL}, false, false, false) as Image
		_check(hit_img != null and hit_img.get_data() == seeded.get_data(),
			"cycle %d warm binary .bake lookup works cleanly" % cycle)

		# Queue concurrent compute requests with worker_count = 2. Headless degrades gracefully when
		# create_local_rendering_device() is null; Forward+ owns one local RD per worker thread.
		var shader_src := "shader_type canvas_item;\nuniform float tag;\nvoid fragment() { COLOR = vec4(tag, 0.25, 0.5, 1.0); }\n"
		var req_a: String = svc.request_bake("probe_%d_a" % cycle, shader_src, {"tag": 0.2}, Vector2i(8, 8), 1, false, false, false, false)
		var req_b: String = svc.request_bake("probe_%d_b" % cycle, shader_src, {"tag": 0.8}, Vector2i(8, 8), 1, false, false, false, false)
		var slots: Array = svc._workers.duplicate()
		var res_a: Variant = await svc.result(req_a)
		var res_b: Variant = await svc.result(req_b)
		_check(slots.size() == 2, "cycle %d spawned 2 worker threads (got %d)" % [cycle, slots.size()])
		_check((res_a == null or res_a is Image) and (res_b == null or res_b is Image),
			"cycle %d multi-worker compute requests complete or degrade gracefully without error" % cycle)

		# Populate byte-only in-memory SPIR-V cache and verify clear_static clears it and joins both workers cleanly.
		BAKE._spirv_disk_mutex.lock()
		BAKE._spirv_mem["probe_%d" % cycle] = PackedByteArray([1, 2, 3, 4])
		BAKE._spirv_disk_mutex.unlock()
		BAKE.clear_static()
		if is_instance_valid(svc):
			svc.queue_free()
		await process_frame
		await process_frame
		var workers_clean := slots.all(func(w): return not w.thread.is_started() and w.rd == null and w.pipelines.is_empty())
		_check(workers_clean and BAKE._spirv_mem.is_empty(),
			"cycle %d clear_static joins both workers, releases per-worker RD/pipelines, and clears _spirv_mem" % cycle)

	# Non-WorldBakes service instance must also join its 2 workers and release per-worker devices on _exit_tree().
	var custom := BAKE.new()
	custom.name = "CustomWorldBakeTest"
	custom.worker_count = 2
	root.add_child(custom)
	var custom_req: String = custom._owner().request_bake("custom_probe", "shader_type canvas_item;\nvoid fragment() { COLOR = vec4(1.0); }\n", {}, Vector2i(8, 8), 1, false, false, false, false)
	# Also enqueue directly on custom to start custom's own 2 worker threads.
	custom._enqueue({"key": "custom_direct", "code": "shader_type canvas_item;\nvoid fragment() { COLOR = vec4(1.0); }\n", "params": {}, "size": Vector2i(8, 8), "board": false, "half_float": false, "folder": cache_dir, "canvas": false, "compute": false, "persist": false, "started": Time.get_ticks_msec()}, false)
	var custom_slots: Array = custom._workers.duplicate()
	await BAKE.service(self).result(custom_req)
	custom.queue_free()
	await process_frame
	await process_frame
	_check(custom_slots.size() == 2 and custom_slots.all(func(w): return not w.thread.is_started() and w.rd == null and w.pipelines.is_empty()),
		"custom-named service joins both workers and frees per-worker devices on _exit_tree()")
	BAKE.clear_static()
	var leftover := root.get_node_or_null("WorldBakes")
	if leftover != null:
		leftover.queue_free()
	await process_frame
	await process_frame
	var after_orphans := Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)
	_check(after_orphans <= before_orphans,
		"repeated service + clear_static teardown cycles leak zero orphan nodes (before=%d after=%d)" % [before_orphans, after_orphans])
