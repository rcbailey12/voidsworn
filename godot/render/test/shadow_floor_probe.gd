extends SceneTree
# Issue 3020: a cloud direction probe for the battle shadow floor. Not a CI check (it needs a renderer).
# Draws simple stand-ins lit by the real LOOK.apply lights and LOOK.hull materials: a broad grey sphere (the O1_37
# station's shadow hemisphere), a Meridian slab with a turret well, a Corsair block with a nozzle and slots, and a pale
# Glasswright pearl capsule. Renders twice, under R545's first numbers ("before") and today's look.gd ("after"), plus a
# mask pass, and prints per object: the share of its pixels at pure black (max channel <= 2) and the mean luminance of
# its darkest third. The pictures are a direction check only; the PC look bench decides.
# Issue 3020 r3: two real meshes with their own baked AO maps join the stand-ins (hulls_hi/O1_37 and hulls_hi/C14s_23, the
# repo's mesh-and-map hulls, drawn as render/build_assets.gd draws them: vertex cavity as albedo, AO map in red, normal
# map), because both maps bake AO 0 in their deepest pockets and the stand-ins carried no AO at all. Views 3 to 6 look at them.
# Issue 3020 r4: they take LOOK.fitted() after LOOK.hull(), the way ShipView draws every hull, and the probe exits 1 when the
# fitted copy lacks the AO floor mask (rows with ao_floor 0 are skipped).
# Issue 3020 r5: a dark metal ball wholly in the cast shadow of a block on its sun side, seen from the look bench's camera
# pitch (polar 0.98, from +z). A ball reflects every direction of the sky cubemap, so its top rim shows the zenith and its
# middle the band at right angles to the sun, where run 2 to 4's sky floor was gated to zero (Neon, look_3020r4). View 7.
# The "run4" row puts world_sky.gd's fleet_shade_min back to 0 (run 4's sky); "after" leaves the shader default.
#   VK_ICD_FILENAMES=/opt/lavapipe/lvp_icd.json xvfb-run -a -s "-screen 0 1280x720x24" godot --path godot
#     --rendering-driver vulkan --resolution 1280x720 --script res://render/test/shadow_floor_probe.gd -- OUT_DIR

const LOOK := preload("res://render/look.gd")
const BEFORE := {"ambient": 0.00362, "fill": 0.00681, "shadow_blur": 1.0, "normal_bias": 0.22, "bias": 0.06,
	"ssao": [1.6, 0.5], "shade_spec": [0.0, 0.0, 0.0], "ao_floor": 0.0}
# issue 3020 r2: run 1's numbers, the row run 2 is judged against
const RUN1 := {"normal_bias": 0.22, "bias": 0.06, "ssao": [1.6, 0.5], "shade_spec": [0.0, 0.0, 0.0], "ao_floor": 0.0}
# issue 3020 r3: run 2's numbers (no AO floor), the row run 3 is judged against
const RUN2 := {"ao_floor": 0.0, "shade_min": 0.0}
# issue 3020 r5: run 4's numbers (AO floor 0.3, no minimum share of the sky floor), the row run 5 is judged against
const RUN4 := {"ao_floor": 0.3, "shade_min": 0.0}
const BALL := Vector3(20, 0, -6)
const SKY := preload("res://world/world_sky.gd")
# about the battle camera 26 pitch: view 0 from the sunlit quarter, view 1 from the shadow quarter
const VIEWS := [Vector3(4, 13, 20), Vector3(-10, 13, -14), Vector3(6.2, 2.4, 7.0),
	Vector3(-12, 9, -28), Vector3(12, 9, -52), Vector3(-11, 2.5, 44.5), Vector3(-11, 2.5, 35.5),
	BALL + Vector3(0, cos(0.98), sin(0.98)) * 7.0]   # r5: the bench's pitch onto the shadowed ball
const AIMS := [Vector3(0, 0, 2), Vector3(0, 0, 2), Vector3(7.0, 0, 2.2),   # view 2 (run 2): into the Corsair nozzle bell
	Vector3(0, 0, -40), Vector3(0, 0, -40), Vector3(-4, 0, 40), Vector3(-4, 0, 40),   # r3: O1_37 both quarters, C14s_23 stern
	BALL]
const REAL := [["O1_37 real mesh + baked AO (hulls_hi)", "O1_37", "meridian", Vector3(0, 0, -40), 14.0],
	["C14s_23 real mesh + baked AO (hulls_hi)", "C14s_23", "hullbreakers", Vector3(0, 0, 40), 10.0]]

var out := "user://shadow_floor_probe"
var key: DirectionalLight3D
var fill: DirectionalLight3D
var env: Environment
var parts: Array = []   # [name, [MeshInstance3D...], [Material...]]
var cam: Camera3D
var sky_mat: ShaderMaterial
var fitted_fail: Array = []   # issue 3020 r4: real meshes whose fitted material lost the AO floor mask


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out = args[0]
	DirAccess.make_dir_recursive_absolute(out)
	LOOK.v2_force = 1
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _mat(faction: String, c: Color, metal: float, rough: float) -> Material:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.metallic = metal
	m.roughness = rough
	return LOOK.hull(m, faction) if faction != "" else m


func _box(parent: Node3D, size: Vector3, pos: Vector3, m: Material, list: Array) -> void:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.position = pos
	mi.material_override = m
	parent.add_child(mi)
	list.append(mi)


func _part(name: String, origin: Vector3, faction: String, c: Color, metal: float, rough: float) -> Array:
	var n := Node3D.new()
	n.position = origin
	get_root().get_node("Stage").add_child(n)
	var entry := [name, [], _mat(faction, c, metal, rough), n]
	parts.append(entry)
	return entry


func _build() -> void:
	var stage := Node3D.new()
	stage.name = "Stage"
	get_root().add_child(stage)
	var we := WorldEnvironment.new()
	env = Environment.new()
	# issue 3020 r2: the game's sky reflections (the 1679/1777 lobes plus the run 2 shade floor) over a black panorama,
	# so shadowed metal sees the same specular the battle gives it
	sky_mat = ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = SKY.PANORAMA_SKY
	sky_mat.shader = sh
	var black := Image.create(8, 4, false, Image.FORMAT_RGB8)
	sky_mat.set_shader_parameter("pano", ImageTexture.create_from_image(black))
	sky_mat.set_shader_parameter("fleet_reflections", true)
	sky_mat.set_shader_parameter("fleet_reflections_v2", true)
	var sky := Sky.new()
	sky.sky_material = sky_mat
	sky.radiance_size = Sky.RADIANCE_SIZE_256
	sky.process_mode = Sky.PROCESS_MODE_REALTIME
	env.sky = sky
	env.background_mode = Environment.BG_SKY
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	we.environment = env
	stage.add_child(we)
	key = DirectionalLight3D.new()
	fill = DirectionalLight3D.new()
	stage.add_child(key)
	stage.add_child(fill)
	# station: a broad sphere, its far side turned away from the grazing key
	var st := _part("O1_37 station (sphere stand-in)", Vector3(-7.5, 0, 0), "", Color(0.42, 0.42, 0.44), 0.35, 0.55)
	var mi := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 3.0
	sm.height = 6.0
	sm.radial_segments = 96
	sm.rings = 48
	mi.mesh = sm
	mi.material_override = st[2]
	st[3].add_child(mi)
	st[1].append(mi)
	# Meridian slab with a square turret well (four walls and a floor around a hole)
	var h := _part("H10 Meridian turret well", Vector3(0.5, 0, 0), "meridian", Color(0.62, 0.64, 0.66), 0.5, 0.45)
	_box(h[3], Vector3(5, 0.5, 4), Vector3(0, -0.6, 0), h[2], h[1])              # floor of the well
	_box(h[3], Vector3(1.6, 1.0, 4), Vector3(-1.7, 0.15, 0), h[2], h[1])
	_box(h[3], Vector3(1.6, 1.0, 4), Vector3(1.7, 0.15, 0), h[2], h[1])
	_box(h[3], Vector3(1.8, 1.0, 1.3), Vector3(0, 0.15, -1.35), h[2], h[1])
	_box(h[3], Vector3(1.8, 1.0, 1.3), Vector3(0, 0.15, 1.35), h[2], h[1])
	# Corsair stern: a block with three deep slots and a nozzle box
	var c := _part("C14s Corsair stern slots", Vector3(7.0, 0, 0), "hullbreakers", Color(0.36, 0.22, 0.16), 0.55, 0.6)
	_box(c[3], Vector3(4, 2, 0.6), Vector3(0, 0, -1.7), c[2], c[1])
	for i in 4:
		_box(c[3], Vector3(0.55, 2, 3.0), Vector3(-1.72 + i * 1.147, 0, 0), c[2], c[1])
	_box(c[3], Vector3(4, 0.4, 3.0), Vector3(0, -0.8, 0), c[2], c[1])
	# issue 3020 r2: an engine bell (open cone) out of the stern, the C14s_23 middle nozzle that stayed 24 percent black
	var bell := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.45
	cyl.bottom_radius = 0.85
	cyl.height = 1.4
	cyl.cap_top = false
	cyl.cap_bottom = false
	cyl.radial_segments = 48
	bell.mesh = cyl
	bell.rotation = Vector3(-PI / 2, 0, 0)
	bell.position = Vector3(0, 0.0, 2.2)
	var nb := _part("C14s nozzle bell (inside)", Vector3(7.0, 0, 0), "hullbreakers", Color(0.30, 0.28, 0.27), 0.85, 0.45)
	if nb[2] is BaseMaterial3D:
		(nb[2] as BaseMaterial3D).cull_mode = BaseMaterial3D.CULL_DISABLED   # the inside of the open cone faces away
	bell.material_override = nb[2]
	nb[3].add_child(bell)
	nb[1].append(bell)
	# Glasswright pearl: a capsule lying along x, half of it turned away from the key
	var g := _part("I15 Glasswright pearl", Vector3(0.5, 0.2, 5.5), "glasswrights", Color(0.88, 0.88, 0.9), 0.3, 0.35)
	var gm := MeshInstance3D.new()
	var cm := CapsuleMesh.new()
	cm.radius = 1.4
	cm.height = 6.0
	cm.radial_segments = 64
	cm.rings = 16
	gm.mesh = cm
	gm.rotation = Vector3(0, 0, PI / 2)
	gm.material_override = g[2]
	g[3].add_child(gm)
	g[1].append(gm)
	# issue 3020 r5: the shadowed metal ball and the block that shades it (the block is not measured)
	var mb := _part("metal ball in cast shadow (sky floor, every direction)", BALL, "hullbreakers", Color(0.30, 0.28, 0.27), 0.85, 0.45)
	var bmi := MeshInstance3D.new()
	var bsm := SphereMesh.new()
	bsm.radius = 1.2
	bsm.height = 2.4
	bsm.radial_segments = 96
	bsm.rings = 48
	bmi.mesh = bsm
	bmi.material_override = mb[2]
	mb[3].add_child(bmi)
	mb[1].append(bmi)
	var blk := MeshInstance3D.new()
	var bbm := BoxMesh.new()
	bbm.size = Vector3(3.6, 3.2, 1.0)
	blk.mesh = bbm
	var sun := -LOOK.V2_KEY_DIR.normalized()
	var sun_flat := Vector3(sun.x, 0, sun.z).normalized()
	blk.position = BALL + sun_flat * 4.5 + Vector3(0, 0.4, 0)
	blk.rotation = Vector3(0, atan2(sun_flat.x, sun_flat.z), 0)   # its broad face square to the sun
	blk.material_override = _mat("", Color(0.4, 0.4, 0.4), 0.0, 0.8)
	stage.add_child(blk)
	for r in REAL:
		_real(r[0], r[1], r[2], r[3], r[4])
	cam = Camera3D.new()
	cam.fov = 45
	stage.add_child(cam)


# issue 3020 r3: a hulls_hi mesh with its AO and normal maps, the way render/build_assets.gd builds gen/hulls (decode copied
# from its _decode: int16 positions over ext, int8 normals, uint16 UVs with v flipped, one cavity byte per vertex)
func _real(label: String, code: String, faction: String, origin: Vector3, scale: float) -> void:
	var dir := ProjectSettings.globalize_path("res://").path_join("../hulls_hi")
	var jp := dir.path_join(code + ".json")
	if not FileAccess.file_exists(jp):
		push_warning("shadow floor probe: no " + jp)
		return
	var j: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(jp))
	var ext: Array = j["ext"]
	var p := Marshalls.base64_to_raw(j["p"])
	var q := Marshalls.base64_to_raw(j["q"])
	var ib := Marshalls.base64_to_raw(j["i"])
	var u := Marshalls.base64_to_raw(j["u"])
	var a := Marshalls.base64_to_raw(j["a"])
	var n := p.size() / 6
	var pos := PackedVector3Array()
	var nor := PackedVector3Array()
	var uv := PackedVector2Array()
	var col := PackedColorArray()
	pos.resize(n)
	nor.resize(n)
	uv.resize(n)
	col.resize(n)
	for v in n:
		pos[v] = Vector3(p.decode_s16(v * 6) * float(ext[0]), p.decode_s16(v * 6 + 2) * float(ext[1]), p.decode_s16(v * 6 + 4) * float(ext[2])) / 32767.0
		nor[v] = Vector3(q.decode_s8(v * 3), q.decode_s8(v * 3 + 1), q.decode_s8(v * 3 + 2)).normalized()
		uv[v] = Vector2(u.decode_u16(v * 4) / 65535.0, 1.0 - u.decode_u16(v * 4 + 2) / 65535.0)
		var k := a[v] / 255.0
		col[v] = Color(k, k, k, 1.0)
	var idx := PackedInt32Array()
	if bool(j.get("i32", false)):
		idx = ib.to_int32_array()
	else:
		idx.resize(ib.size() / 2)
		for k in idx.size():
			idx[k] = ib.decode_u16(k * 2)
	for k in range(0, idx.size() - 2, 3):
		var t := idx[k + 1]
		idx[k + 1] = idx[k + 2]
		idx[k + 2] = t
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = pos
	arr[Mesh.ARRAY_NORMAL] = nor
	arr[Mesh.ARRAY_TEX_UV] = uv
	arr[Mesh.ARRAY_COLOR] = col
	arr[Mesh.ARRAY_INDEX] = idx
	var st := SurfaceTool.new()
	st.create_from_arrays(arr)
	st.generate_tangents()
	var mesh := st.commit()
	var fin := preload("res://render/hull_table.gd").finish(faction)
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(fin[0])
	m.metallic = fin[1]
	m.roughness = fin[2]
	m.vertex_color_use_as_albedo = true
	var ni := Image.load_from_file(dir.path_join(code + "_n.webp"))
	if ni != null and not ni.is_empty():
		ni.generate_mipmaps(true)
		m.normal_enabled = true
		m.normal_texture = ImageTexture.create_from_image(ni)
	var ai := Image.load_from_file(dir.path_join(code + "_m.webp"))
	if ai != null and not ai.is_empty():
		ai.generate_mipmaps()
		m.ao_enabled = true
		m.ao_texture = ImageTexture.create_from_image(ai)
		m.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
		m.ao_light_affect = 0.9
	var entry := _part(label, origin, "", Color.WHITE, 0.0, 1.0)
	entry[2] = m   # LOOK.hull runs per row in _light (it reads the row's tune)
	entry.append(faction)
	entry.append(scale)   # issue 3020 r4: the fitted scale LOOK.fitted takes (ShipView's k)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.scale = Vector3.ONE * scale
	mi.material_override = m
	entry[3].add_child(mi)
	entry[1].append(mi)


func _light(tune: Dictionary) -> void:
	LOOK.tune = {"v2": tune}
	LOOK.apply(env, key, fill, {"quality": "max", "rim": false})
	# issue 3020 r3: the real meshes take this row's hull pass (the AO floor is a material setting, not a light)
	# issue 3020 r4: and then LOOK.fitted(), as ShipView._detail_fit does: run 3's probe drew hull()'s material, so it showed
	# a floor the PC never drew (fitted()'s copy dropped the mask). The probe fails (exit 1) when a fitted copy lacks the mask.
	for e in parts:
		if e.size() > 4:
			var hm: Material = LOOK.fitted(LOOK.hull(e[2], String(e[4]), true), float(e[5]))
			var aof := clampf(float(LOOK.v2_of("ao_floor")), 0.0, 1.0)
			if aof > 0.0 and hm is BaseMaterial3D and (hm as BaseMaterial3D).ao_enabled:
				var p = RenderingServer.material_get_param(hm.get_rid(), "ao_texture_channel")
				var want := LOOK.ao_floor_mask(BaseMaterial3D.TEXTURE_CHANNEL_RED, aof)
				if p == null or Vector4(p.x, p.y, p.z, p.w if p is Vector4 else p.d) != want:
					fitted_fail.append("%s: fitted material mask %s, want %s" % [e[0], str(p), str(want)])
			for mi in e[1]:
				(mi as MeshInstance3D).material_override = hm
	sky_mat.set_shader_parameter("sun_dir", LOOK.sun_direction())
	sky_mat.set_shader_parameter("fleet_shade_floor", LOOK.shade_spec_floor())
	# issue 3020 r5: a row may set the sky floor's minimum share; null takes world_sky.gd's own default
	sky_mat.set_shader_parameter("fleet_shade_min", tune.get("shade_min", null))
	LOOK.tune = {}


func _grab() -> Image:
	for i in 8:
		await process_frame
	await RenderingServer.frame_post_draw
	return get_root().get_texture().get_image()


func _mask(on: bool) -> void:
	var white := StandardMaterial3D.new()
	white.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	for p in parts.size():
		var tint := StandardMaterial3D.new()
		tint.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		tint.albedo_color = Color8(30 + 28 * p, 255, 255)   # r5: 28 apart, so eight parts stay under 255
		for m in parts[p][1]:
			(m as MeshInstance3D).material_override = tint if on else parts[p][2]
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	env.glow_enabled = not on and env.glow_enabled


func _stats(img: Image, mask: Image, label: String) -> String:
	var s := ""
	for p in parts.size():
		var want := 30 + 28 * p
		var lum: Array = []
		var black := 0
		for y in range(0, img.get_height(), 2):
			for x in range(0, img.get_width(), 2):
				var mc := mask.get_pixel(x, y)
				if mc.g < 0.9 or absi(roundi(mc.r * 255.0) - want) > 12:
					continue
				var c := img.get_pixel(x, y)
				var l := 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b
				lum.append(l * 255.0)
				if maxf(c.r, maxf(c.g, c.b)) * 255.0 <= 2.0:
					black += 1
		lum.sort()
		var third: Array = lum.slice(0, maxi(lum.size() / 3, 1))
		var dark := 0.0
		for v in third:
			dark += float(v)
		var all := 0.0
		for v in lum:
			all += float(v)
		s += "%s | %s | pixels %d | pure black %.1f%% | darkest third mean %.1f | top tenth mean %.1f | whole mean %.1f\n" % [
			label, parts[p][0], lum.size(), 100.0 * black / maxf(lum.size(), 1), dark / maxf(third.size(), 1),
			_top(lum), all / maxf(lum.size(), 1)]
	return s


func _top(lum: Array) -> float:
	var top: Array = lum.slice(lum.size() * 9 / 10)
	var t := 0.0
	for v in top:
		t += float(v)
	return t / maxf(top.size(), 1)


func _run() -> void:
	_build()
	var mask: Image
	var report := "SHADOW FLOOR PROBE (issue 3020, cloud direction check, lavapipe Forward+)\n"
	var rows := [["before", BEFORE], ["run1", RUN1], ["run2", RUN2], ["run4", RUN4], ["after", {}]]
	# extra candidates for tuning: VS_PROBE_ROWS='[["name", {"ambient": 0.03, "fill": 0.035}], ...]'
	var extra = JSON.parse_string(OS.get_environment("VS_PROBE_ROWS"))
	if extra is Array:
		rows.append_array(extra)
	for view in VIEWS.size():
		cam.look_at_from_position(VIEWS[view], AIMS[view], Vector3.UP)
		_light({})
		_mask(true)
		mask = await _grab()
		preload("res://tools/picture_provenance.gd").save_png(mask, out.path_join("mask_v%d.png" % view), preload("res://tools/picture_provenance.gd").capture_stage())
		_mask(false)
		for row in rows:
			_light(row[1])
			var img := await _grab()
			preload("res://tools/picture_provenance.gd").save_png(img, out.path_join("%s_v%d.png" % [row[0], view]), preload("res://tools/picture_provenance.gd").capture_stage())
			report += "%s view %d: ambient %.4f fill %.4f key %.2f blur %.2f nbias %.2f ssao %.2f/%.2f shade %s ao_floor %.2f\n" % [row[0],
				view, env.ambient_light_energy, fill.light_energy, key.light_energy, key.shadow_blur, key.shadow_normal_bias,
				env.ssao_intensity, env.ssao_detail, str(sky_mat.get_shader_parameter("fleet_shade_floor")),
				float((row[1] as Dictionary).get("ao_floor", LOOK.V2["ao_floor"]))]
			report += _stats(img, mask, "%s v%d" % [row[0], view])
	print(report)
	var f := FileAccess.open(out.path_join("stats.txt"), FileAccess.WRITE)
	f.store_string(report)
	f.close()
	if not fitted_fail.is_empty():
		print("SHADOW FLOOR PROBE FAIL: the fitted hull lost the AO floor\n  " + "\n  ".join(fitted_fail))
		quit(1)
		return
	print("SHADOW FLOOR PROBE DONE")
	quit(0)
