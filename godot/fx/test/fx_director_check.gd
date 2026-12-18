extends SceneTree
const GUARD = preload("res://tools/ci/check_guard.gd")
# Issue 3063 (R554 item 3, R555): the effects director and the batched background gas.
# A headless stress run, played twice from the same seed: once with the director off (today's look, everything drawn)
# and once on. 20 box hulls of six factions on a 4 x 5 grid, the battle camera (radius 170, pitch 0.98, fov 45), four
# waves of nine volleys each (the key pair, Sunward on Glasswright in the middle, plus eight background pairs, so more
# than six are in flight), and two background capitals killed mid-fight. Prints one [director] line per run with the
# effect nodes that draw (each visible MeshInstance3D or MultiMeshInstance3D is one draw; the GPU pools count once),
# live pictures, gas puffs, sparks, lights and blast shadows, and the director's kept and thinned counts.
# Checks: the batched gas shader is made; nothing on the key shot is ever thinned (and the key shot spawns the same with
# the director on as off); only measured overload thins the background down to its floor; fewer draws with it on; at
# most two blast shadows at once, and at least one claimed by a capital's core flash; the director is idle before the
# first volley and with the setting off.
# Headless: frame times are the PC capture's job (scene_gate, 1080p and 4K, GPU solo).
const FX := preload("res://fx/fx.gd")
const DIRECTOR := preload("res://fx/fx_director.gd")
const GAS := preload("res://fx/fx_gas_batch.gd")
const SH := preload("res://fx/fx_shaders.gd")
const FLIPS := preload("res://fx/fx_flipbook_batch.gd")
const INST := preload("res://fx/fx_instance_shader.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const SPECIAL := preload("res://fx/fx_special.gd")
const LAYERS := preload("res://fx/fx_layers.gd")
const FACTIONS := ["sunward", "glasswrights", "hullbreakers", "meridian", "eclipse", "chorus"]
const DT := 1.0 / 60.0
var failures := 0


class _WorkSleeper extends Node:
	var proc_usec := 0
	var phys_usec := 0

	func _physics_process(_delta: float) -> void:
		if phys_usec > 0:
			OS.delay_usec(phys_usec)

	func _process(_delta: float) -> void:
		if proc_usec > 0:
			OS.delay_usec(proc_usec)


func _init() -> void:
	GUARD.arm(self, "fx_director_check", 400.0)
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error("fx director check: FAIL " + message)


func _hull(world: Node3D, fx, id: String, faction: String, cls: String, at: Vector3, length: float) -> void:
	var r := Node3D.new()
	world.add_child(r)
	r.position = at
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(length, length * 0.14, length * 0.22)
	box.subdivide_width = 11; box.subdivide_height = 2; box.subdivide_depth = 3
	mi.mesh = box
	r.add_child(mi)
	fx.add_ship(id, r, {"faction": faction, "cls": cls, "size": 1.0, "meshes": [mi]})


func _draws(fx: Node) -> Dictionary:
	var meshes := 0
	var batches := 0
	var pictures := 0
	for n in fx.find_children("*", "GeometryInstance3D", true, false):
		if not (n as Node3D).is_visible_in_tree():
			continue
		if n is MultiMeshInstance3D:
			batches += 1
		elif n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
			meshes += 1
			if n.has_meta("pic_key") or String(n.name).begins_with("fx_"):
				pictures += 1
	return {"draws": meshes + batches, "pictures": pictures}


func _stress(director_on: bool, frame_ms := 0.0) -> Dictionary:
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.fov = 45.0
	cam.position = Vector3(0.0, 170.0 * sin(0.98), 170.0 * cos(0.98))
	cam.look_at(Vector3.ZERO)
	cam.current = true
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "max", "shake": 0.0, "camera": cam, "seed": 3063, "director": director_on})
	# Manual clocks skip measurement. Supply the same frame cost to both W2 runs.
	fx.director.frame_ms = frame_ms
	check(fx.director.idle(), "%s: the director is idle before the first volley" % ("on" if director_on else "off"))
	var ids: Array = []
	for row in 4:
		for col in 5:
			var i := row * 5 + col
			var id := "s%02d" % i
			var capital := i == 3 or i == 16
			var cls: String = "Battleship" if capital else ["Cruiser", "Destroyer", "Frigate"][i % 3]
			var length: float = 40.0 if capital else [22.0, 16.0, 11.0][i % 3]
			_hull(world, fx, id, FACTIONS[i % FACTIONS.size()], cls, Vector3(-120.0 + col * 60.0, 0.0, -75.0 + row * 50.0), length)
			ids.append(id)
	# the key pair stands in the middle of the view: Sunward (s12 is voidsworn) on a Glasswright (s07 is ithar)
	var key_a := "s12"
	var key_t := "s07"
	var background := [["s00", "s05"], ["s01", "s02"], ["s04", "s09"], ["s10", "s15"], ["s11", "s06"], ["s13", "s14"],
		["s17", "s18"], ["s19", "s08"]]
	var hits := [{"shield": 0, "hull": 6, "section": "mid", "crit": false}, {"shield": 0, "hull": 6, "section": "fore", "crit": false},
		{"shield": 0, "hull": 6, "section": "aft", "crit": false}]
	var shots := [true, true, true]
	for i in 30:
		fx.step(DT)
		await process_frame
	var peak := {"draws": 0, "pictures": 0, "lights": 0, "shadows": 0, "gas_batched": 0}
	var sum_draws := 0
	var frames := 0
	var t0: float = fx.now
	var wave := 0
	var killed := false
	while fx.now - t0 < 8.0:
		var t: float = fx.now - t0
		if wave < 4 and t >= 0.2 + wave * 1.0:
			fx.volley(key_a, "battery", key_t, {"weapon_id": "battery", "shots": shots, "hits": hits})
			for p in background:
				fx.volley(p[0], "battery", p[1], {"weapon_id": "battery", "shots": shots, "hits": hits})
			# a background volley fired last on the same beat does not take the key from the pair in the middle
			fx.volley("s16", "battery", "s17", {"weapon_id": "battery", "shots": [true], "hits": [hits[0]]})
			check(fx.director.pair == [key_a, key_t], "a same-beat salvo leaves the key with the pair in the middle of the view")
			wave += 1
		if not killed and t >= 1.6:
			fx.death("s03", "blast")
			fx.death("s16", "blast")
			killed = true
		fx.step(DT)
		await process_frame
		var d := _draws(fx)
		peak["draws"] = maxi(int(peak["draws"]), int(d["draws"]))
		peak["pictures"] = maxi(int(peak["pictures"]), int(d["pictures"]))
		peak["lights"] = maxi(int(peak["lights"]), fx.active_lights())
		peak["shadows"] = maxi(int(peak["shadows"]), fx.shadowed_lights())
		peak["gas_batched"] = maxi(int(peak["gas_batched"]), fx.gas_batch.live(fx.now) if fx.gas_batch != null and fx.gas_batch.ok else 0)
		sum_draws += int(d["draws"])
		frames += 1
	var rep: Dictionary = fx.director.report()
	var out := {"peak": peak, "mean_draws": float(sum_draws) / maxf(frames, 1.0), "sparks_and_streaks": (fx.pools["stk"]).emitted,
		"sprites": (fx.pools["spr"]).emitted, "pictures_made": fx.pictures().made, "pictures_taken": fx.pictures().made + fx.pictures().reused,
		"gas_batched": fx.gas_batch.emitted if fx.gas_batch != null else 0, "flipbooks_batched": _flips(fx), "director": rep}
	print("[director] %s %s" % ["ON " if director_on else "OFF", JSON.stringify(out)])
	fx.release()
	world.queue_free()
	for i in 4:
		await process_frame
	return out


func _flips(fx) -> int:
	var n := 0
	for k in fx.flip_batches:
		n += int(fx.flip_batches[k].emitted)
	return n


func _units() -> void:
	# the batched gas shader is made from today's DAMAGE_PLUME, with every per-puff value read from the instance
	var code := GAS.batched_code(SH.DAMAGE_PLUME)
	check(not code.is_empty(), "the gas batch shader is made from DAMAGE_PLUME")
	for u in GAS.PER_INSTANCE:
		check(not RegEx.create_from_string("uniform\\s+\\w+\\s+" + u + "\\b").search(code), "the batch reads %s per instance" % u)
	check(code.contains("INSTANCE_CUSTOM") and code.contains("varying flat vec4 b_clock;"), "the batch shader reads its instances")
	# Neon (Dec 6 review): exact lines, not a pattern search; a missing line turns the batch off and is named
	var broken := SH.DAMAGE_PLUME.replace("uniform float density = 0.0;", "uniform float density = 0.5;")
	check(GAS.batched_code(broken, false).is_empty(), "a changed per-puff line turns the gas batch off instead of matching loosely")
	check(INST.make("void vertex() {}\nuniform float a = 1.0;", "probe", ["uniform float a = 1.0;"], "missing anchor", "", "", false).is_empty(),
		"a missing anchor turns a batch off")
	# the key shot is never thinned, whatever the pressure; the background keeps its floor share, spread evenly
	var d = DIRECTOR.new()
	d.note_volley(0.0, "a", "t")
	d.busy = 1.0
	d._spheres = [[Vector3.ZERO, 20.0]]
	d._lines = [[Vector3.ZERO, Vector3(100, 0, 0)]]
	d._cam = Vector3.ZERO
	var far := Vector3(0, 0, 250)
	var near := Vector3(60, 0, 60)
	for channel in ["spark", "flipbook", "gas"]:
		var kept := 0
		for i in 100:
			if d.keep(channel, far): kept += 1
		check(kept == 100, "fast frame keeps every distant %s in a busy volley" % channel)
	check(d.thin_at(far) == 0.0 and d.light_k(far) == 1.0 and d.lens_ok(far),
		"fast frame keeps distant lights and lensing at full volley load")
	for i in range(1, 11):
		d.strain = i / 10.0
		d.busy = 0.0
		check(is_equal_approx(d.thin_at(near), 0.65 * d.strain) and is_equal_approx(d.thin_at(far), d.strain),
			"thinning rises smoothly with strain, distant background first")
		d.busy = 1.0
		check(is_equal_approx(d.thin_at(near), d.strain), "busy background tracks strain at any distance")
	for channel in ["spark", "flipbook", "gas"]:
		var key_kept := 0
		var bg_kept := 0
		for i in 100:
			if d.keep(channel, Vector3(5, 0, 0)): key_kept += 1
			if d.keep(channel, Vector3(60, 0, 2)): key_kept += 1   # on the line of fire
			if d.keep(channel, far): bg_kept += 1
		check(key_kept == 200, "the key hull and its line of fire keep every %s" % channel)
		check(bg_kept == 40, "full pressure keeps 40 of 100 background %s spawns" % channel)
	check(d.light_k(far) == 0.0 and d.light_k(Vector3(5, 0, 0)) == 1.0, "background cavity light fades out, key stays lit")
	check(not d.lens_ok(far) and d.lens_ok(Vector3(5, 0, 0)), "no background lensing at full pressure, key keeps it")
	d.busy = 0.0
	d.strain = 0.0
	check(d.thin_at(near) == 0.0, "calm and near: nothing thins")
	check(d.shadow_slots() == 2, "two blast shadows with room in the frame")
	d.frame_ms = 11.0
	check(d.shadow_slots() == 1, "one blast shadow between 10 ms and the 12.5 ms gate")
	d.frame_ms = 13.0
	check(d.shadow_slots() == 0, "no blast shadow over the frame gate")
	d.frame_ms = 0.0
	d.blast_shadows = false
	check(d.shadow_slots() == 0, "VS_FX_BLAST_SHADOWS=off: no blast shadow, for the cost run")
	d.blast_shadows = true
	check(DIRECTOR.shadow_score(9.0, 52.0, 0, true) > 0.0
		and DIRECTOR.shadow_score(7.9, 36.0, 0, false) == 0.0
		and DIRECTOR.shadow_score(7.9, 36.0, 0) == 0.0
		and DIRECTOR.shadow_score(7.9, 0.0, 0, true) == 0.0
		and DIRECTOR.shadow_score(9.0, 52.0, 1, true) == 0.0,
		"opted-in big blast casts a shadow; ordinary torpedo hit, short reach or sustained glow never does")
	# Issue 3063 finish run 2: real wall-clock _measure() gates shadow_slots on actual frame time (12.5 ms budget)
	var mt = DIRECTOR.new()
	var live_fx := {"manual": false}
	var manual_fx := {"manual": true}
	var us := 1_000_000
	mt._measure(live_fx, us)
	for i in 12:
		us += 8_000
		mt._measure(live_fx, us)
	check(mt.frame_ms > 7.5 and mt.frame_ms < 8.5 and mt.shadow_slots() == 2,
		"real frame time ~8 ms grants 2 shadow slots (frame_ms=%.2f)" % mt.frame_ms)
	for i in 40:
		us += 11_000
		mt._measure(live_fx, us)
	check(mt.frame_ms >= 10.0 and mt.frame_ms < 12.5 and mt.shadow_slots() == 1,
		"real frame time ~11 ms grants 1 shadow slot (frame_ms=%.2f)" % mt.frame_ms)
	for i in 40:
		us += 19_000
		mt._measure(live_fx, us)
	check(mt.frame_ms >= 12.5 and mt.shadow_slots() == 0,
		"real frame time ~19 ms (20-ship gate) grants 0 shadow slots (frame_ms=%.2f)" % mt.frame_ms)
	var before_pause: float = mt.frame_ms
	us += 3_000_000   # 3 s pause / alt-tab gap ignored
	mt._measure(live_fx, us)
	check(is_equal_approx(mt.frame_ms, before_pause), "a multi-second pause gap does not poison frame_ms")
	mt.reset()
	check(mt._last_frame_usec == 0 and mt._last_physics_frames == -1,
		"reset clears _last_frame_usec and _last_physics_frames so a between-battle gap is not counted as one frame")
	# Issue 3063 finish run 3: separate frame work time from display wait when paced (VSync or Engine.max_fps > 0)
	var step_fx := {"manual": false, "now": 0.0, "unit": 1.0, "camera": null, "ships": {}}
	# 1) Paced 60 Hz VSync with low work (16.7 ms intervals, ~4 ms work): 2 shadow slots, strain near 0, no calm thinning
	var p60 = DIRECTOR.new()
	p60.note_volley(0.0, "a", "t")
	p60._spheres = [[Vector3.ZERO, 20.0]]
	var p_us := 1_000_000
	var calm_vsync := {"vsync": true, "refresh_hz": 60.0, "max_fps": 0, "proc_ms": 1.5, "phys_ms": 0.5, "phys_ran": true,
		"render_cpu_ms": 1.0, "gpu_ms": 4.0}
	for i in 45:
		step_fx["now"] = float(i) * DT
		p60.step(step_fx, DT, p_us, calm_vsync)
		p_us += 16_667
	check(p60.frame_ms > 3.5 and p60.frame_ms < 4.5 and p60.shadow_slots() == 2 and p60.strain < 0.01
		and p60.thin_at(Vector3(60, 0, 60)) == 0.0,
		"paced 60 Hz VSync with ~4 ms work keeps 2 shadow slots and 0 strain (frame_ms=%.2f, strain=%.3f)" % [p60.frame_ms, p60.strain])
	# 2) Paced via Engine.max_fps = 60 (VSync off) with low work: also 2 shadow slots and 0 strain
	var pcap = DIRECTOR.new()
	var cap_us := 1_000_000
	var calm_cap := {"vsync": false, "max_fps": 60, "proc_ms": 2.0, "phys_ms": 0.5, "phys_ran": true,
		"render_cpu_ms": 1.5, "gpu_ms": 3.5}
	for i in 45:
		step_fx["now"] = float(i) * DT
		pcap.step(step_fx, DT, cap_us, calm_cap)
		cap_us += 16_667
	check(pcap.frame_ms > 3.5 and pcap.frame_ms < 4.5 and pcap.shadow_slots() == 2 and pcap.strain < 0.01,
		"paced 60 fps cap with ~4 ms work keeps 2 shadow slots and 0 strain (frame_ms=%.2f, strain=%.3f)" % [pcap.frame_ms, pcap.strain])
	# 3) Paced 144 Hz VSync + 60 fps cap uses the slower target (16.67 ms), so 16.7 ms intervals are not missed slots
	var pboth = DIRECTOR.new()
	var both_us := 1_000_000
	var calm_both := {"vsync": true, "refresh_hz": 144.0, "max_fps": 60, "proc_ms": 1.5, "phys_ms": 0.5, "phys_ran": true,
		"render_cpu_ms": 1.0, "gpu_ms": 4.0}
	for i in 30:
		step_fx["now"] = float(i) * DT
		pboth.step(step_fx, DT, both_us, calm_both)
		both_us += 16_667
	check(pboth.frame_ms > 3.5 and pboth.frame_ms < 4.5 and pboth.shadow_slots() == 2 and pboth.strain < 0.01,
		"144 Hz VSync with 60 fps cap paces to 16.7 ms and keeps 2 slots (frame_ms=%.2f, strain=%.3f)" % [pboth.frame_ms, pboth.strain])
	# 4) Paced 60 Hz with GPU work over the 12.5 ms gate (still hitting 16.7 ms intervals): 0 slots and strain rises
	var pgpu = DIRECTOR.new()
	var gpu_us := 1_000_000
	var heavy_gpu := {"vsync": true, "refresh_hz": 60.0, "max_fps": 0, "proc_ms": 1.5, "phys_ms": 0.5, "phys_ran": true,
		"render_cpu_ms": 1.0, "gpu_ms": 15.0}
	for i in 45:
		step_fx["now"] = float(i) * DT
		pgpu.step(step_fx, DT, gpu_us, heavy_gpu)
		gpu_us += 16_667
	check(pgpu.frame_ms >= 12.5 and pgpu.shadow_slots() == 0 and pgpu.strain > 0.2,
		"paced 60 Hz with 15 ms GPU work gives 0 slots and strain up (frame_ms=%.2f, strain=%.3f)" % [pgpu.frame_ms, pgpu.strain])
	# 5) Paced 60 Hz with main-thread work over the gate, and physics only counted when physics_frames advances
	var pphys = DIRECTOR.new()
	var ph_us := 1_000_000
	var phys_tick := 100
	for i in 30:
		step_fx["now"] = float(i) * DT
		pphys.step(step_fx, DT, ph_us, {"vsync": true, "refresh_hz": 60.0, "max_fps": 0,
			"proc_ms": 6.0, "phys_ms": 6.0, "physics_frames": phys_tick, "render_cpu_ms": 3.0, "gpu_ms": 5.0})
		ph_us += 16_667
	check(pphys.frame_ms > 8.5 and pphys.frame_ms < 9.5 and pphys.shadow_slots() == 2 and pphys.strain < 0.01,
		"paced frame without a physics tick excludes stale TIME_PHYSICS_PROCESS (frame_ms=%.2f, strain=%.3f)" % [pphys.frame_ms, pphys.strain])
	for i in 60:
		phys_tick += 1
		step_fx["now"] = float(30 + i) * DT
		pphys.step(step_fx, DT, ph_us, {"vsync": true, "refresh_hz": 60.0, "max_fps": 0,
			"proc_ms": 6.0, "phys_ms": 6.0, "physics_frames": phys_tick, "render_cpu_ms": 3.0, "gpu_ms": 5.0})
		ph_us += 16_667
	check(pphys.frame_ms >= 12.5 and pphys.shadow_slots() == 0 and pphys.strain > 0.3,
		"paced frame with physics tick adds TIME_PHYSICS_PROCESS and gates over 12.5 ms (frame_ms=%.2f, strain=%.3f)" % [pphys.frame_ms, pphys.strain])
	# 6) Paced 60 Hz missing its slots (33.3 ms dropped vblank and 22 ms cap overrun even with low 4 ms work): 0 slots and strain up
	var pmiss = DIRECTOR.new()
	var miss_us := 1_000_000
	for i in 15:
		step_fx["now"] = float(i) * DT
		pmiss.step(step_fx, DT, miss_us, calm_vsync)
		miss_us += 16_667
	check(pmiss.shadow_slots() == 2 and pmiss.strain < 0.01, "calm 60 Hz before missed slots has 2 slots and 0 strain")
	for i in 30:
		step_fx["now"] = float(15 + i) * (1.0 / 30.0)
		pmiss.step(step_fx, 1.0 / 30.0, miss_us, calm_vsync)
		miss_us += 33_333
	check(pmiss.frame_ms >= 12.5 and pmiss.shadow_slots() == 0 and pmiss.strain > 0.5,
		"paced 60 Hz missing slots (33.3 ms intervals) gives 0 slots and strain up (frame_ms=%.2f, strain=%.3f)" % [pmiss.frame_ms, pmiss.strain])
	var pcap_miss = DIRECTOR.new()
	var cm_us := 1_000_000
	for i in 45:
		step_fx["now"] = float(i) * 0.022
		pcap_miss.step(step_fx, 0.022, cm_us, calm_cap)
		cm_us += 22_000
	check(pcap_miss.frame_ms >= 12.5 and pcap_miss.shadow_slots() == 0 and pcap_miss.strain > 0.5,
		"paced 60 fps cap overrunning slots (22 ms intervals) gives 0 slots and strain up (frame_ms=%.2f, strain=%.3f)" % [pcap_miss.frame_ms, pcap_miss.strain])
	# Paced pause gap (>2 s) is still ignored and does not trigger missed-slot overload
	var before_paced_pause: float = p60.frame_ms
	p_us += 3_000_000
	p60.step(step_fx, DT, p_us, calm_vsync)
	check(is_equal_approx(p60.frame_ms, before_paced_pause) and p60.shadow_slots() == 2,
		"a >2 s pause gap on a paced screen does not trigger missed-slot overload")
	# 7) Unpaced (bench: vsync=false, max_fps=0) keeps run 2 wall-clock behaviour even if render timers read low
	var unp = DIRECTOR.new()
	var unp_us := 1_000_000
	var unp_sample := {"vsync": false, "max_fps": 0, "proc_ms": 1.0, "phys_ms": 0.5, "phys_ran": true,
		"render_cpu_ms": 2.0, "gpu_ms": 4.0}
	for i in 20:
		step_fx["now"] = float(i) * 0.008
		unp.step(step_fx, 0.008, unp_us, unp_sample)
		unp_us += 8_000
	check(unp.frame_ms > 7.5 and unp.frame_ms < 8.5 and unp.shadow_slots() == 2 and unp.strain < 0.01,
		"unpaced 8 ms intervals grant 2 shadow slots and 0 strain (frame_ms=%.2f)" % unp.frame_ms)
	for i in 45:
		step_fx["now"] = 0.2 + float(i) * 0.019
		unp.step(step_fx, 0.019, unp_us, unp_sample)
		unp_us += 19_000
	check(unp.frame_ms >= 12.5 and unp.shadow_slots() == 0 and unp.strain > 0.5,
		"unpaced 19 ms intervals still gate to 0 slots and raise strain even with 4 ms GPU time (frame_ms=%.2f, strain=%.3f)" % [unp.frame_ms, unp.strain])
	# 8) Manual-clock shots still skip measurement even with paced/overloaded samples
	var mm = DIRECTOR.new()
	mm._measure(manual_fx, 1_000_000, heavy_gpu)
	mm._measure(manual_fx, 1_033_333, heavy_gpu)
	check(mm.frame_ms == 0.0 and mm.shadow_slots() == 2 and mm.strain == 0.0,
		"manual-clock stills (look_bench) skip _measure so blast shadows remain deterministic")
	# Issue 3063 finish run 2 item 4: look_moments_3063.json fx3063_death samples inside the core flash window
	var moments_raw := FileAccess.get_file_as_string("res://bench/look_moments_3063.json")
	var moments: Variant = JSON.parse_string(moments_raw)
	var has_core_window := false
	if moments is Dictionary:
		for row in moments.get("rows", []):
			if str(row.get("id", "")) == "fx3063_death":
				for wv in row.get("windows", []):
					if wv is Array and wv.size() >= 2 and str(wv[0]) == "core" and float(wv[1]) >= 0.0 and float(wv[1]) <= 0.14:
						has_core_window = true
	check(has_core_window, "look_moments_3063.json fx3063_death samples inside the core flash window")
	var seq = DIRECTOR.new()
	seq.note_volley(0.0, "a", "t")
	seq.note_volley(1.0, "b", "u")
	check(seq.pair == ["b", "u"] and seq._old_pair == ["a", "t"], "a later volley takes the key; the last pair hands over")
	var off = DIRECTOR.new()
	off.enabled = false
	off.note_volley(0.0, "a", "t")
	check(off.idle() and off.keep("spark", Vector3(900, 0, 900)), "with the setting off nothing thins")


# Artoo on PR 3085: two blasts born on the same frame, the smaller queued first, one shadow slot: the bigger one wins
# and keeps it. Then a kept stage's next battle starts idle after battle A fired.
func _rank_and_reset() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.position = Vector3(0.0, 120.0, 120.0)
	cam.look_at(Vector3.ZERO)
	cam.current = true
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "max", "shake": 0.0, "camera": cam, "seed": 3063, "director": true})
	WEAP._weapon_shader(fx)
	var flip_code := FLIPS.batched_code(fx.dstate["weapon_flipbook_code"])
	check(not flip_code.is_empty() and flip_code.contains("f_clock = INSTANCE_CUSTOM;"), "the weapon flipbook batch shader is made from the weapon flipbook")
	for d in FLIPS.DECLS:
		check(not flip_code.contains(d), "the flipbook batch reads per instance: " + d)
	var fb = WEAP._flip_batch(fx, "muzzle")
	check(fb != null and fb.ok and not fb.node.visible, "the muzzle flipbook batch is made, hidden while idle")
	if fb != null:
		fb.emit(Vector3.ZERO, fx.now, 0.4, 1.0, 0.0, 1.0, 0.0, Vector3.UP, Vector3.ZERO, Color.WHITE, 1.0, 0.0)
		check(fb.node.visible and fb.live(fx.now) == 1, "a live flipbook shows its batch")
		fb.flush(fx.now + 1.0)
		check(not fb.node.visible and fb.live(fx.now + 1.0) == 0, "an ended flipbook parks and the idle batch hides (no draw call)")
	if fx.compat:
		check(true, "compat renderer: blast shadows are off, rank check skipped")
	else:
		fx.light(Vector3(-10, 0, 0), fx.now, 1.2, 6.0, Color.WHITE, 0, 30.0, true, true)   # smaller, queued first
		fx.light(Vector3(10, 0, 0), fx.now, 1.2, 9.0, Color.WHITE, 0, 52.0, true, true)    # bigger, same frame
		fx.director.frame_ms = 11.0
		check(fx.director.shadow_slots() == 1, "one shadow slot between 10 ms and the gate")
		fx._update_lights()
		var won: Array = []
		for e in fx._lev:
			won.append(float(e[3]) if e.size() > 8 and bool(e[8]) else 0.0)
		check(won.count(0.0) == 1 and won.has(9.0), "the bigger of two same-frame blasts takes the one shadow (%s)" % str(won))
		fx.director.frame_ms = 0.0
		fx._update_lights()
		var still := 0
		for e in fx._lev:
			if e.size() > 8 and bool(e[8]):
				still += 1
		check(still == 1, "a blast keeps or never gets its shadow for its whole life, even when a slot frees (%d)" % still)
		var grouped := 0
		for l in fx.get_tree().get_nodes_in_group(DIRECTOR.CUBE_GROUP):
			grouped += 1
		check(grouped >= 1 and grouped == fx.shadowed_lights() and DIRECTOR.board_cube_shadows(fx.get_tree(), fx._lpool) == 0,
			"a casting blast light is in the shared cube-shadow group, and the cap does not count it twice (%d)" % grouped)
		# Neon blocker 2: a board cube-shadow light (the dead-star Hollow Sun) takes one of the two shared slots
		fx.now += 3.0
		fx._update_lights()
		var sun := OmniLight3D.new()
		sun.omni_shadow_mode = OmniLight3D.SHADOW_CUBE
		sun.shadow_enabled = true
		sun.add_to_group(DIRECTOR.CUBE_GROUP)
		world.add_child(sun)
		check(DIRECTOR.board_cube_shadows(fx.get_tree()) == 1, "the board's cube-shadow light is counted")
		fx.light(Vector3(-10, 0, 0), fx.now, 1.2, 9.0, Color.WHITE, 0, 52.0, true, true)
		fx.light(Vector3(10, 0, 0), fx.now, 1.2, 9.0, Color.WHITE, 0, 35.0, true, true)
		fx._update_lights()
		var with_sun := 0
		for e in fx._lev:
			if e.size() > 8 and bool(e[8]):
				with_sun += 1
		check(with_sun == 1, "with the Hollow Sun casting a cube shadow, one blast shadow at most (%d): two cube omnis in all" % with_sun)
		sun.free()
		check(fx.shadowed_lights() == 1 and fx.get_tree().get_nodes_in_group(DIRECTOR.CUBE_GROUP).size() == 1,
			"one blast shadow is live in the cube-shadow group before reset_encounter")
	# battle A fires and a ship dies; the kept-stage reset (issue 3055/3079 reset_encounter) leaves battle B idle until
	# its own first volley and keeps the persistent MultiMesh batches alive out of encounter_nodes()
	fx.director.note_volley(fx.now, "a1", "a2")
	fx.director.note_death(fx.now, "a2")
	fx.director.busy = 1.0
	fx.director.keep("spark", Vector3(500, 0, 500))
	if fx.gas_batch != null and fx.gas_batch.ok:
		fx.gas_batch.emit("sunward", Vector3(50, 0, 0), Vector3.UP, fx.now, 4.0, 2.0, 1.0, Vector3.ZERO, 0.8, 0.5, false)
	if fb != null:
		fb.emit(Vector3(50, 0, 0), fx.now, 2.0, 1.0, 0.0, 1.0, 0.0, Vector3.UP, Vector3.ZERO, Color.WHITE, 1.0, 0.0)
	var enc: Array = fx.encounter_nodes()
	check(fx.gas_batch == null or not enc.has(fx.gas_batch.node), "the gas batch stays with the kept stage across encounter_nodes()")
	check(fb == null or not enc.has(fb.node), "a flipbook batch made after setup stays with the kept stage across encounter_nodes()")
	check(is_instance_valid(fx.director._start_mark) and is_instance_valid(fx.director._end_mark)
		and not enc.has(fx.director._start_mark) and not enc.has(fx.director._end_mark),
		"the director frame marks stay with the kept stage across encounter_nodes()")
	fx.reset_encounter()
	check(is_instance_valid(fx.director._start_mark) and fx.director._start_mark.get_parent() == fx
		and is_instance_valid(fx.director._end_mark) and fx.director._end_mark.get_parent() == fx
		and fx.director._start_mark.process_priority == DIRECTOR.PRIORITY_FIRST
		and fx.director._start_mark.process_physics_priority == DIRECTOR.PRIORITY_FIRST
		and fx.director._end_mark.process_priority == DIRECTOR.PRIORITY_LAST,
		"after reset_encounter the director marks stay attached to fx with first/last priorities")
	var rep: Dictionary = fx.director.report()
	check(fx.director.idle() and (rep["dying"] as Array).is_empty() and int(rep["volleys_in_flight"]) == 0 and float(rep["busy"]) == 0.0
		and (rep["counts"] as Dictionary).is_empty(), "after reset_encounter battle B starts idle (%s)" % JSON.stringify(rep))
	check(fx.shadowed_lights() == 0 and fx.get_tree().get_nodes_in_group(DIRECTOR.CUBE_GROUP).is_empty(),
		"reset_encounter clears any blast shadow and its cube-shadow group membership")
	check(fx.director.keep("spark", Vector3(500, 0, 500)), "battle B's first spark far from anything is kept before its first volley")
	check(fx.gas_batch == null or not fx.gas_batch.ok or (is_instance_valid(fx.gas_batch.node) and not fx.gas_batch.node.visible and fx.gas_batch.live(fx.now) == 0),
		"the reset parks every batched puff and hides the idle batch node")
	check(fb == null or (is_instance_valid(fb.node) and not fb.node.visible and fb.live(fx.now) == 0),
		"the reset parks every batched flipbook and keeps the batch node")
	fx.release()
	world.queue_free()
	for i in 4:
		await process_frame


# Issue 3063 finish run 2: routine torpedo hits and small ship deaths never cast blast shadows; a big death core
# (I15_11 Glasswright Cruiser, as in look_moments_3063.json fx3063_death) casts a shadow at core + 0.04 s under the
# gate and 0 shadows when real frame time is over the 12.5 ms gate; a Nova blast also casts a shadow under the gate.
func _blast_shadow_filter() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.fov = 45.0
	cam.position = Vector3(0.0, 120.0, 120.0)
	cam.look_at(Vector3.ZERO)
	cam.current = true
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "max", "shake": 0.0, "camera": cam, "seed": 3063, "director": true})
	_hull(world, fx, "att", "sunward", "Cruiser", Vector3(-35.0, 0.0, 0.0), 22.0)
	_hull(world, fx, "tgt", "glasswrights", "Cruiser", Vector3(0.0, 0.0, 0.0), 22.0)
	_hull(world, fx, "frig", "hullbreakers", "Frigate", Vector3(25.0, 0.0, 0.0), 11.0)
	_hull(world, fx, "dest", "meridian", "Destroyer", Vector3(-25.0, 0.0, 20.0), 16.0)
	_hull(world, fx, "gated", "glasswrights", "Cruiser", Vector3(15.0, 0.0, -15.0), 22.0)
	for i in 10:
		fx.step(DT)
		await process_frame
	# 1. Ordinary torpedo hull and shield hits (even with TORP_LIGHT_REACH=36 and HULL_LIGHT=7.9) cast 0 blast shadows.
	fx.volley("att", "torp", "tgt", {"weapon_id": "torp", "shots": [true, true],
		"hits": [{"shield": 0, "hull": 12, "section": "mid", "crit": false}, {"shield": 12, "hull": 0, "section": "fore", "crit": false}]})
	fx.volley("tgt", "torp", "att", {"weapon_id": "startorp", "shots": [true],
		"hits": [{"shield": 0, "hull": 12, "section": "mid", "crit": false}]})
	var torp_max_sh := 0
	for i in 180:
		fx.step(DT)
		torp_max_sh = maxi(torp_max_sh, fx.shadowed_lights())
	check(fx.director.shadows_cast == 0 and torp_max_sh == 0,
		"ordinary torpedo and startorp hits cast 0 blast shadows (cast=%d, peak=%d)" % [fx.director.shadows_cast, torp_max_sh])
	# 2. Small ship deaths (Frigate, Destroyer) cast 0 blast shadows.
	fx.death("frig", "blast")
	fx.death("dest", "blast")
	var small_max_sh := 0
	for i in 180:
		fx.step(DT)
		small_max_sh = maxi(small_max_sh, fx.shadowed_lights())
	check(fx.director.shadows_cast == 0 and small_max_sh == 0,
		"frigate and destroyer deaths cast 0 blast shadows (cast=%d, peak=%d)" % [fx.director.shadows_cast, small_max_sh])
	if not fx.compat:
		# 3. Glasswright Cruiser death (matching look_moments_3063.json fx3063_death) casts a shadow at core + 0.04 s.
		fx.death("tgt", "big")
		var sh_at_core_04 := 0
		var saw_core := false
		for i in 240:
			fx.step(DT)
			var core_t: float = fx.death_core_at("tgt")
			if core_t >= 0.0 and fx.now >= core_t + 0.04 and not saw_core:
				saw_core = true
				sh_at_core_04 = fx.shadowed_lights()
		check(saw_core and sh_at_core_04 >= 1 and fx.director.shadows_cast >= 1,
			"I15_11 cruiser death core flash casts a blast shadow at core+0.04s (saw=%s, sh=%d, cast=%d)" % [str(saw_core), sh_at_core_04, fx.director.shadows_cast])
		# 4. Over the 12.5 ms real frame gate, even a cruiser death core casts 0 blast shadows.
		var cast_before_gated: int = fx.director.shadows_cast
		fx.director.frame_ms = 18.7
		fx.death("gated", "big")
		var gated_max_sh := 0
		for i in 240:
			fx.step(DT)
			gated_max_sh = maxi(gated_max_sh, fx.shadowed_lights())
		check(fx.director.shadows_cast == cast_before_gated and gated_max_sh == 0,
			"over the 12.5 ms gate (18.7 ms), a cruiser death casts 0 blast shadows (cast_delta=%d, peak=%d)" % [fx.director.shadows_cast - cast_before_gated, gated_max_sh])
		# 5. Nova blast claims a blast shadow when under the gate.
		fx.director.frame_ms = 0.0
		var cast_before_nova: int = fx.director.shadows_cast
		SPECIAL.nova(fx, fx.ships["att"], Vector3(0.0, 0.0, 0.0), 1.0, "ember_hammer")
		var nova_max_sh := 0
		for i in 120:
			fx.step(DT)
			nova_max_sh = maxi(nova_max_sh, fx.shadowed_lights())
		check(fx.director.shadows_cast == cast_before_nova + 1 and nova_max_sh >= 1,
			"a Nova Cannon blast casts a blast shadow under the gate (cast_delta=%d, peak=%d)" % [fx.director.shadows_cast - cast_before_nova, nova_max_sh])
	fx.release()
	world.queue_free()
	for i in 4:
		await process_frame


# Issue 3063 finish run 4: real per-frame start/end marks measure main-thread work (~3 ms OS.delay_usec) without
# counting display pacing (Engine.max_fps = 30 -> ~33.3 ms frame interval), bracket nodes added both before and after
# fx across the SceneTree, include _physics_process when physics runs, and still start on _process when physics skips.
func _frame_marks() -> void:
	var dir_src := FileAccess.get_file_as_string("res://fx/fx_director.gd")
	check(not dir_src.contains("Performance.TIME_PROCESS") and not dir_src.contains("Performance.TIME_PHYSICS_PROCESS")
		and not dir_src.contains("Performance.get_monitor"),
		"fx_director.gd does not use Performance TIME_PROCESS or TIME_PHYSICS_PROCESS")
	var early := _WorkSleeper.new()
	early.name = "probe_early_sleeper"
	early.proc_usec = 3000
	root.add_child(early)
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.position = Vector3(0.0, 120.0, 120.0)
	cam.look_at(Vector3.ZERO)
	cam.current = true
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = false
	fx.setup({"quality": "low", "shake": 0.0, "camera": cam, "seed": 3063, "director": true})
	var late := _WorkSleeper.new()
	late.name = "probe_late_sleeper"
	root.add_child(late)
	# Let setup finish before arming the 30 fps cap so setup time cannot count as a missed slot on slow CI runners
	await process_frame
	fx.director.reset()
	fx.director.frame_ms = 0.0
	fx.director.strain = 0.0
	var prev_max_fps := Engine.max_fps
	Engine.max_fps = 30   # ~33.3 ms paced frame interval (> 12.5 ms gate) while main work is ~3 ms
	# Warm up two frames so marks and _last_frame_usec are both primed under the 30 fps cap
	for i in 3:
		await process_frame
	var main_samples: Array = []
	var interval_samples: Array = []
	var prev_t := Time.get_ticks_usec()
	for i in 10:
		await process_frame
		var now_t := Time.get_ticks_usec()
		interval_samples.append(float(now_t - prev_t) / 1000.0)
		prev_t = now_t
		main_samples.append(float(fx.director.main_ms))
	main_samples.sort()
	interval_samples.sort()
	var med_main := float(main_samples[main_samples.size() / 2])
	var med_interval := float(interval_samples[interval_samples.size() / 2])
	check(med_interval >= 24.0,
		"marks fixture ran paced at ~33.3 ms frame interval (median=%.2f ms)" % med_interval)
	check(med_main >= 2.0 and med_main <= 10.0 and med_main < med_interval * 0.5,
		"3 ms _process sleeper gives main_ms ~3 ms, not the frame interval (main_ms=%.2f ms, interval=%.2f ms)" % [med_main, med_interval])
	var paced_frame_ms: float = fx.director.frame_ms
	var paced_strain: float = fx.director.strain
	var paced_slots: int = fx.director.shadow_slots()
	check(paced_frame_ms >= 2.0 and paced_frame_ms < DIRECTOR.FRAME_GATE_MS
		and paced_slots == DIRECTOR.SHADOW_MAX and paced_strain < 0.05,
		"paced 30 fps frame with 3 ms main work stays under gate with 2 slots and ~0 strain (frame_ms=%.2f, strain=%.3f, slots=%d)" % [
			paced_frame_ms, paced_strain, paced_slots])
	# Now sleep in _physics_process (2 ms) + _process (3 ms) on the late sibling: start mark covers physics too
	early.proc_usec = 0
	late.phys_usec = 2000
	late.proc_usec = 3000
	await process_frame
	var phys_main_samples: Array = []
	var saw_phys_start := false
	for i in 6:
		await process_frame
		phys_main_samples.append(float(fx.director.main_ms))
		if int(fx.director._marks[4]) == 1:
			saw_phys_start = true
	phys_main_samples.sort()
	var med_phys_main := float(phys_main_samples[phys_main_samples.size() / 2])
	check(saw_phys_start and med_phys_main >= 4.5 and med_phys_main < med_interval * 0.75,
		"physics + process work is bracketed from first _physics_process to last _process (phys_start=%s, main_ms=%.2f ms, interval=%.2f ms)" % [str(saw_phys_start), med_phys_main, med_interval])
	# Uncapped with 3 ms _process only: verify iterations with 0 physics ticks still arm on first _process
	Engine.max_fps = 0
	late.phys_usec = 0
	late.proc_usec = 3000
	await process_frame
	var no_phys_samples: Array = []
	for i in 20:
		await process_frame
		if int(fx.director._marks[4]) == 2:
			no_phys_samples.append(float(fx.director.main_ms))
	no_phys_samples.sort()
	var med_no_phys := float(no_phys_samples[no_phys_samples.size() / 2]) if not no_phys_samples.is_empty() else 0.0
	check(no_phys_samples.size() >= 3 and med_no_phys >= 2.0 and med_no_phys <= 10.0,
		"iterations with 0 physics ticks still start on first _process and measure ~3 ms (n=%d, main_ms=%.2f ms)" % [no_phys_samples.size(), med_no_phys])
	print("[director] marks paced_interval=%.2f ms, proc3_main=%.2f ms, paced_frame_ms=%.2f ms, paced_strain=%.3f, paced_slots=%d, phys_proc_main=%.2f ms, no_phys_main=%.2f ms (n=%d)" % [
		med_interval, med_main, paced_frame_ms, paced_strain, paced_slots, med_phys_main, med_no_phys, no_phys_samples.size()])
	Engine.max_fps = prev_max_fps
	fx.release()
	early.queue_free()
	late.queue_free()
	world.queue_free()
	for i in 4:
		await process_frame


func _run() -> void:
	_units()
	await _frame_marks()
	await _rank_and_reset()
	await _blast_shadow_filter()
	var old_split := OS.get_environment("VS_LAYER_SPLIT")
	OS.set_environment("VS_LAYER_SPLIT", "off")
	LAYERS.reset()
	var a: Dictionary = await _stress(false)
	var b: Dictionary = await _stress(true)
	OS.set_environment("VS_LAYER_SPLIT", "")
	LAYERS.reset()
	var la: Dictionary = await _stress(false, DIRECTOR.FRAME_FULL_MS)
	var lb: Dictionary = await _stress(true, DIRECTOR.FRAME_FULL_MS)
	OS.set_environment("VS_LAYER_SPLIT", old_split)
	LAYERS.reset()
	var lrow: Array = (lb["director"]["counts"] as Dictionary).get("flipbook", [0, 0, 0])
	check(int(lrow[1]) > 0, "layered default, director on: background weapon pieces thin under load (%s)" % str(lrow))
	check(int(lrow[2]) > 0, "layered default, director on: the key shot keeps its weapon pieces (%s)" % str(lrow))
	check(int(lb["peak"]["draws"]) < int(la["peak"]["draws"]), "layered default: fewer effect draws with the director on (%d vs %d)" % [lb["peak"]["draws"], la["peak"]["draws"]])
	var ca: Dictionary = a["director"]["counts"]
	var cb: Dictionary = b["director"]["counts"]
	check(int(a["gas_batched"]) == 0, "director off: every puff is today's picture")
	check(bool(a["director"]["idle"]), "director off: idle all battle")
	for ch in ["spark", "flipbook", "gas"]:
		var row: Array = cb.get(ch, [0, 0, 0])
		var bg_kept := int(row[0]) - int(row[2])
		check(bg_kept > 0 and int(row[1]) == 0, "manual clock keeps every background %s during salvos (%s)" % [ch, str(row)])
		if ch == "gas":
			continue   # only background puffs ask the director; key gas is today's picture, never counted
		# the same battle asks for the same spawns: off counts every one of them as kept
		var total_off := int((ca.get(ch, [0, 0, 0]) as Array)[0])
		check(int(row[0]) + int(row[1]) == total_off, "director on asks for the same %s as off (%d + %d vs %d)" % [ch, row[0], row[1], total_off])
		check(int(row[2]) > 0, "director on: the key shot spawned %s and kept every one" % ch)
	check(int(b["gas_batched"]) > 0, "director on: background gas goes to the batch")
	check(int(a["flipbooks_batched"]) == 0, "director off: every weapon flipbook is today's picture")
	check(int(b["flipbooks_batched"]) > 0, "director on: background weapon flipbooks go to their batch (%d)" % b["flipbooks_batched"])
	check(int(b["peak"]["draws"]) < int(a["peak"]["draws"]), "fewer effect draws with the director on (%d vs %d)" % [b["peak"]["draws"], a["peak"]["draws"]])
	check(int(b["peak"]["shadows"]) <= DIRECTOR.SHADOW_MAX, "at most two blast shadows at once (%d)" % b["peak"]["shadows"])
	check(int(b["director"]["shadows_cast"]) >= 1, "a capital core flash on screen cast a shadow")
	check(int(a["director"]["shadows_cast"]) == 0, "director off: no blast shadows (today's lights)")
	if failures == 0:
		print("fx director check: PASS")
	quit(1 if failures > 0 else 0)
