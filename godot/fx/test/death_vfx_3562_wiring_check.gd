extends SceneTree
# Issue 3562 Stage 2 wiring regression check.
# Verifies:
# 1. All 7 RTX 5080 assets (4096x4096 color, 2048x2048 flow/thickness/normal) exist, load cleanly via ResourceLoader,
#    have valid RULEBOOK 3.14 .import sidecars
#    (BPTC + mipmaps for color; lossless + no mipmaps for flow/thickness/normal), and match bake_manifest.json SHA-256s.
# 2. Every faction (voidsworn, corsair, deathless, ithar, chorus, hegemony) + both station fall styles trigger their
#    exact Stage 2 RTX 5080 flipbook(s) during a live headless death sequence with ZERO duplicate legacy stub draws,
#    ZERO script/engine errors, and ZERO leaked nodes/orphans after teardown.
# 3. Sunward multi-seam breakup anchors death_sunward_core break blasts to EVERY active break seam (not seam 0 only,
#    including late snap seams) and spawns seam-anchored crisp secondaries with ZERO off-seam hazy smoke/vapour.
# 4. fx.quality == "low" and fx.reduce_flashing == true paths pass cleanly across all factions.

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const LOOK := preload("res://render/look.gd")
const CORE := preload("res://fx/layers/core.gd")
const MERIDIAN := preload("res://fx/layers/meridian.gd")
const DEATH_VFX := preload("res://fx/fx_death_vfx.gd")
const BREAKUP := preload("res://fx/breakup_profile.gd")

const COLOR_ATLAS_PX := 4096 # 4x4 grid of 1024px tiles.
const AUX_ATLAS_PX := 2048 # 4x4 grid of 512px tiles: flow, thickness and normal.

const EXPECTED_ASSETS := [
	"death_sunward_core",
	"death_hullbreaker_core",
	"death_eclipse_void",
	"death_glasswright_shatter",
	"death_chorus_rupture",
	"death_chorus_ichor",
	"death_meridian_arc_blast",
]

class EngineErrorSink extends Logger:
	var errors: Array[String] = []
	func _log_error(function: String, file: String, line: int, code: String, rationale: String,
			_editor_notify: bool, error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
		if error_type == ERROR_TYPE_WARNING:
			return
		errors.append("%s:%d %s: %s (%s)" % [file, line, function, rationale, code])

var failures := 0
var sink := EngineErrorSink.new()


func _init() -> void:
	GUARD.arm(self, "death_vfx_3562_wiring_check", 120)
	OS.add_logger(sink)
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, msg: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + msg)
	if not ok:
		failures += 1
		push_error("DEATH_VFX_3562: " + msg)


func _verify_manifest_and_atlases() -> void:
	_check(FileAccess.file_exists(DEATH_VFX.MANIFEST_PATH), "bake_manifest.json exists")
	var raw := FileAccess.get_file_as_string(DEATH_VFX.MANIFEST_PATH)
	var parsed: Variant = JSON.parse_string(raw)
	_check(parsed is Dictionary, "bake_manifest.json parses as Dictionary")
	if not (parsed is Dictionary):
		return
	var doc: Dictionary = parsed
	_check(str(doc.get("mode", "")) == "rtx-5080-cycles"
		and str(doc.get("render_backend", "")) == "OPTIX"
		and "NVIDIA GeForce RTX 5080" in (doc.get("device", []) as Array),
		"bake_manifest.json records RTX 5080 Cycles OPTIX provenance")
	_check(int(doc.get("grid", 0)) == 4 and int(doc.get("frames", 0)) == 16
		and int(doc.get("tile", 0)) == 1024 and int(doc.get("atlas_size", 0)) == COLOR_ATLAS_PX
		and int(doc.get("aux_tile", 0)) == 512 and int(doc.get("aux_atlas_size", 0)) == AUX_ATLAS_PX,
		"bake_manifest.json records 4x4 16-frame 1024px color tile 4096px atlas and 512px aux tile 2048px atlas")

	var assets: Dictionary = doc.get("assets", {}) as Dictionary
	_check(assets.size() == 7, "bake_manifest.json lists all 7 Stage 1 assets (%d)" % assets.size())

	for asset_name in EXPECTED_ASSETS:
		_check(assets.has(asset_name), "manifest contains " + asset_name)
		if not assets.has(asset_name):
			continue
		var entry: Dictionary = assets[asset_name] as Dictionary
		_check(int(entry.get("border_max_alpha", -1)) == 0 and int(entry.get("nonempty_frames", 0)) == 16
			and float(entry.get("peak_bbox_fill", 0.0)) > 0.5,
			"%s passes manifest framing/border metadata (bbox=%.4f, borderA=%d)" % [
				asset_name, float(entry.get("peak_bbox_fill", 0.0)), int(entry.get("border_max_alpha", -1))])
		_check(int(entry.get("tile", 0)) == 1024 and int(entry.get("atlas_size", 0)) == COLOR_ATLAS_PX
			and int(entry.get("aux_tile", 0)) == 512 and int(entry.get("aux_atlas_size", 0)) == AUX_ATLAS_PX,
			"%s manifest entry records 1024px color and 512px aux tiles" % asset_name)
		var channels: Array = entry.get("channels", []) as Array
		var files: Dictionary = entry.get("files", {}) as Dictionary
		for ch_v in channels:
			var ch := str(ch_v)
			var png_path := DEATH_VFX.tex_path(asset_name, ch)
			var imp_path := png_path + ".import"
			_check(FileAccess.file_exists(png_path), "%s exists" % png_path)
			_check(FileAccess.file_exists(imp_path), "%s sidecar exists" % imp_path)
			if FileAccess.file_exists(png_path):
				var sha := FileAccess.get_sha256(png_path)
				var fmeta: Dictionary = files.get(ch, {}) as Dictionary
				_check(sha == str(fmeta.get("sha256", "")),
					"%s SHA-256 matches bake_manifest.json" % png_path.get_file())
			if FileAccess.file_exists(imp_path):
				var imp_txt := FileAccess.get_file_as_string(imp_path)
				var has_uid := imp_txt.contains("uid=\"uid://")
				if ch == "color":
					_check(has_uid and imp_txt.contains("compress/mode=2") and imp_txt.contains("mipmaps/generate=true"),
						"%s .import uses BPTC + mipmaps + valid UID" % png_path.get_file())
				else:
					_check(has_uid and imp_txt.contains("compress/mode=0") and imp_txt.contains("mipmaps/generate=false"),
						"%s .import uses lossless + no mipmaps + valid UID" % png_path.get_file())
			var tex := ResourceLoader.load(png_path) as Texture2D
			var want_px := COLOR_ATLAS_PX if ch == "color" else AUX_ATLAS_PX
			_check(tex != null and tex.get_width() == want_px and tex.get_height() == want_px,
				"%s loads via ResourceLoader as %dx%d Texture2D" % [png_path.get_file(), want_px, want_px])


func _make_ship(fx: FX, world: Node3D, id: String, faction: String, seams: Array = [-4.0, 4.0]):
	var holder := Node3D.new()
	world.add_child(holder)
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(20.0, 3.0, 5.0)
	box.subdivide_width = 39
	box.subdivide_height = 3
	box.subdivide_depth = 7
	mi.mesh = box
	mi.set_surface_override_material(0, StandardMaterial3D.new())
	holder.add_child(mi)
	if not seams.is_empty():
		var seam_dicts: Array = []
		for sx in seams:
			seam_dicts.append({"p": [float(sx), 0.0, 0.0], "n": [1.0, 0.0, 0.0]})
		holder.set_meta("voidsworn_destruct", {
			"version": 1,
			"seams": seam_dicts,
			"interior_materials": [],
			"machines": [],
		})
	fx.add_ship(id, holder, {"faction": faction, "cls": "Cruiser", "size": 1.0, "meshes": [mi]})
	return fx.ship(id)


func _wait_cut(fx: FX, s) -> void:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 60000:
		fx.step(1.0 / 60.0)
		await process_frame
		var job_v: Variant = s.get_meta("cut_job", {})
		if job_v is Dictionary and bool((job_v as Dictionary).get("built", false)):
			break


func _collect_nodes(node: Node, out: Array[MeshInstance3D]) -> void:
	if not is_instance_valid(node) or node.is_queued_for_deletion():
		return
	if node is MeshInstance3D:
		out.append(node as MeshInstance3D)
	for child in node.get_children():
		_collect_nodes(child, out)


func _run_faction_death(faction: String, quality := "high", reduce_flashing := false,
		breakup_force := "", seams: Array = [-4.0, 4.0], sim_seconds := 4.0) -> Dictionary:
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.position = Vector3(0.0, 60.0, 60.0)
	cam.look_at(Vector3.ZERO, Vector3.UP)
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": quality, "camera": cam, "shake": 0.0, "reduce_flashing": reduce_flashing})
	fx.dstate["physics_on"] = quality != "low"

	var s = _make_ship(fx, world, "ship_" + faction, faction, seams)
	if not breakup_force.is_empty():
		s.set_meta("breakup_force", breakup_force)
	fx.anchor_wreck(s.id, Vector3.ZERO, 12.0)
	await _wait_cut(fx, s)

	var cut_job: Dictionary = s.get_meta("cut_job", {}) as Dictionary
	var plan: Dictionary = cut_job.get("plan", {}) as Dictionary
	var hull_L := float(s.hull.L)

	fx.death(s.id, "blast")
	var split_time := -1.0

	var seen_ids := {}
	var vfx_assets := {}
	var legacy_draws: Array[String] = []
	var sunward_break_seams := {}
	var sunward_secondary_seams := {}
	var sunward_off_seam_count := 0
	var sunward_hazy_secondaries := 0
	var sunward_secondary_count := 0
	var chorus_vents := {}
	var chorus_gas_count := 0
	var calm_violations := 0
	# Issue 4135, every faction: the lead core cards, each follow-on seam card, and the Chorus ruptures by torn piece.
	var lead_cards: Array = []
	var seam_cards: Array = []
	var rupture_pieces := {}
	var rupture_count := 0
	var cut_events: Array = []
	var atlas_binding_errors: Array[String] = []

	var steps := int(sim_seconds * 60.0)
	for _f in steps:
		fx.step(1.0 / 60.0)
		await process_frame
		if split_time < 0.0 and not (fx.dstate.get("wrecks", []) as Array).is_empty():
			split_time = fx.now
		var all_meshes: Array[MeshInstance3D] = []
		_collect_nodes(fx, all_meshes)
		var wrecks: Array = fx.dstate.get("wrecks", []) as Array
		var wreck_nodes: Array = wrecks[0].get("nodes", []) as Array if not wrecks.is_empty() else []
		if not wrecks.is_empty(): cut_events = wrecks[0].get("cut_events", [])

		for mi in all_meshes:
			if not mi.visible:
				continue
			var key := "%d|%d" % [mi.get_instance_id(), int(mi.get_meta("pic_gen", 0))]
			if seen_ids.has(key):
				continue
			var mat := mi.material_override as ShaderMaterial
			var vfx_asset := str(mi.get_meta("death_vfx_asset", ""))
			var pilot_kind := str(mi.get_meta("pilot_kind", ""))
			var pic_kind := str(mi.get_meta("fx_picture_kind", ""))
			var rupture_asset := str(mi.get_meta("rupture_asset", ""))

			# Track Stage 2 RTX 5080 death_vfx draws.
			if not vfx_asset.is_empty():
				seen_ids[key] = true
				vfx_assets[vfx_asset] = int(vfx_assets.get(vfx_asset, 0)) + 1
				if mat == null or not CORE.is_core_mat(mat) or not bool(mat.get_shader_parameter("baked_palette")):
					atlas_binding_errors.append(vfx_asset + " missing baked_palette CORE_FLIPBOOK material")
				else:
					var atex := mat.get_shader_parameter("atlas") as Texture2D
					var mtex := mat.get_shader_parameter("motion") as Texture2D
					var ttex := mat.get_shader_parameter("thickness") as Texture2D
					var expected_dir := DEATH_VFX.DIR + vfx_asset + "/"
					if atex == null or mtex == null or ttex == null \
							or not atex.resource_path.begins_with(expected_dir) \
							or atex.get_width() != COLOR_ATLAS_PX or atex.get_height() != COLOR_ATLAS_PX \
							or mtex.get_width() != AUX_ATLAS_PX or mtex.get_height() != AUX_ATLAS_PX \
							or ttex.get_width() != AUX_ATLAS_PX or ttex.get_height() != AUX_ATLAS_PX:
						atlas_binding_errors.append(vfx_asset + " missing 4096x4096 color or 2048x2048 flow/thickness bindings")
					var spec: Dictionary = DEATH_VFX.spec(vfx_asset)
					if bool(spec.get("has_normal", false)):
						var ntex := mat.get_shader_parameter("normal_map") as Texture2D
						if not bool(mat.get_shader_parameter("use_normal_map")) or ntex == null \
								or not ntex.resource_path.begins_with(expected_dir):
							atlas_binding_errors.append(vfx_asset + " missing normal_map binding")
					if bool(spec.get("organic", false)):
						if float(mat.get_shader_parameter("organic_mode")) < 0.5:
							atlas_binding_errors.append(vfx_asset + " missing organic_mode preservation")
						# Headless cannot sample pixels. Check the live shader's organic branch
						# for one RGB gain and an independent alpha envelope.
						var organic := mat.shader.code.get_slice("if (organic_mode > 0.5) {", 1).get_slice("}", 0)
						if organic.count("fx_gain") != 1 or not organic.get_slice(";", 0).contains("* fx_gain"):
							atlas_binding_errors.append(vfx_asset + " must apply fx_gain once to organic RGB")
					if reduce_flashing:
						var sf := float(mat.get_shader_parameter("soft_flash"))
						var inten := float(mat.get_shader_parameter("intensity"))
						var calm_i := float(mat.get_shader_parameter("calm_intensity"))
						if sf < 0.5 or (calm_i > 0.0 and inten > calm_i + 0.05):
							calm_violations += 1

				var card_role := str(mi.get_meta("death_vfx_role", ""))
				# The lead blast is the full-size core card; the tell pops and late secondaries share its role at a smaller beat.
				if card_role == "meridian_split" or (card_role == "death_core" and float(mi.get_meta("death_core_beat", 0.0)) >= 0.99):
					lead_cards.append(fx.now)
				elif card_role in ["seam_break_blast", "seam_snap_blast"]:
					seam_cards.append({"seam": int(mi.get_meta("death_vfx_seam_index", -1)), "role": card_role, "t": fx.now,
						"asset": vfx_asset, "soft": mat != null and float(mat.get_shader_parameter("soft_flash")) >= 0.99,
						"on_piece": mi.get_parent() in wreck_nodes})
				elif card_role == "chorus_rupture":
					rupture_count += 1
					rupture_pieces[mi.get_parent().get_instance_id()] = mi.get_parent() in wreck_nodes

				if faction == "chorus" and vfx_asset == "death_chorus_ichor":
					chorus_vents[int(mi.get_meta("death_vfx_vent_index", -1))] = true

				if faction == "sunward":
					var role := str(mi.get_meta("death_vfx_role", ""))
					var sidx := int(mi.get_meta("death_vfx_seam_index", -1))
					if role in ["seam_break_blast", "seam_snap_blast"]:
						sunward_break_seams[sidx] = true
						var parent_nd := mi.get_parent() as Node3D
						if parent_nd != null and parent_nd in wreck_nodes and sidx >= 0 and not plan.is_empty():
							var brs: Array = plan.get("breaks", []) as Array
							if sidx < brs.size():
								var piece_cen := Vector3.ZERO
								var cv: Variant = parent_nd.get_meta("piece_cen", Vector3.ZERO)
								if cv is Vector3: piece_cen = cv
								var ship_p: Vector3 = parent_nd.to_local(mi.global_position) + piece_cen
								var dist_seam := absf(DEATH._break_f(brs[sidx], ship_p))
								if dist_seam > hull_L * 0.055:
									sunward_off_seam_count += 1
					elif role == "seam_secondary":
						sunward_secondary_count += 1
						sunward_secondary_seams[sidx] = true
						var parent_nd := mi.get_parent() as Node3D
						var anchored_ok := parent_nd != null and parent_nd in wreck_nodes
						if not anchored_ok:
							sunward_off_seam_count += 1
						elif sidx >= 0 and not plan.is_empty():
							var brs: Array = plan.get("breaks", []) as Array
							if sidx < brs.size():
								var piece_cen := Vector3.ZERO
								var cv: Variant = parent_nd.get_meta("piece_cen", Vector3.ZERO)
								if cv is Vector3: piece_cen = cv
								var ship_p: Vector3 = parent_nd.to_local(mi.global_position) + piece_cen
								var dist_seam := absf(DEATH._break_f(brs[sidx], ship_p))
								if dist_seam > hull_L * 0.055:
									sunward_off_seam_count += 1
				continue

			# Detect forbidden duplicate legacy stub draws.
			if faction == "sunward":
				if pilot_kind in ["lw_core_sunward_heavy_hit", "lw_flash_sunward_heavy_hit", "lw_smoke_sunward_heavy_hit"]:
					seen_ids[key] = true
					legacy_draws.append("voidsworn:" + pilot_kind)
				if split_time >= 0.0 and fx.now > split_time + 0.65 and pic_kind == "gas":
					seen_ids[key] = true
					sunward_hazy_secondaries += 1
			elif faction == "hullbreakers":
				if mat != null and CORE.is_core_mat(mat):
					var atex := mat.get_shader_parameter("atlas") as Texture2D
					if atex != null and atex.resource_path.contains("cores/core_hullbreaker"):
						seen_ids[key] = true
						legacy_draws.append("corsair:cores/core_hullbreaker")
			elif faction == "eclipse":
				if mat != null and CORE.is_core_mat(mat):
					var atex := mat.get_shader_parameter("atlas") as Texture2D
					if atex != null and atex.resource_path.contains("cores/core_eclipse"):
						seen_ids[key] = true
						legacy_draws.append("deathless:cores/core_eclipse")
			elif faction == "glasswrights":
				if pilot_kind in ["lw_core_glasswright_death", "lw_flash_glasswright_death"]:
					seen_ids[key] = true
					legacy_draws.append("ithar:" + pilot_kind)
				elif mat != null and CORE.is_core_mat(mat):
					var atex := mat.get_shader_parameter("atlas") as Texture2D
					if atex != null and atex.resource_path.contains("lw_core_glasswright_death"):
						seen_ids[key] = true
						legacy_draws.append("ithar:core_glasswright_legacy")
			elif faction == "chorus":
				var rupture_part := str(mi.get_meta("rupture_part", ""))
				if rupture_asset == "tissue_tear" or (rupture_asset == "ichor_jet" and rupture_part not in ["tell", "twitch"]):
					seen_ids[key] = true
					legacy_draws.append("chorus:" + rupture_asset + ":" + rupture_part)
				if pic_kind == "gas":
					seen_ids[key] = true
					chorus_gas_count += 1
			elif faction == "meridian":
				if pilot_kind in ["lw_flash_meridian_death", "lw_pop_meridian_death", "lw_smoke_meridian_death"]:
					seen_ids[key] = true
					legacy_draws.append("hegemony:" + pilot_kind)
				elif pilot_kind == "lw_arc_meridian_death" and split_time >= 0.0 and fx.now < split_time + 0.45:
					seen_ids[key] = true
					legacy_draws.append("hegemony:split_window_hairline_arc")
				elif mat != null and CORE.is_core_mat(mat):
					var atex := mat.get_shader_parameter("atlas") as Texture2D
					if atex != null and atex.resource_path.contains("death/") and atex.resource_path.contains("/cool_"):
						seen_ids[key] = true
						legacy_draws.append("hegemony:legacy_cool_gutter")

	fx.release()
	world.queue_free()
	await process_frame
	await process_frame

	return {
		"vfx_assets": vfx_assets,
		"legacy_draws": legacy_draws,
		"sunward_break_seams": sunward_break_seams,
		"sunward_secondary_seams": sunward_secondary_seams,
		"sunward_off_seam_count": sunward_off_seam_count,
		"sunward_hazy_secondaries": sunward_hazy_secondaries,
		"sunward_secondary_count": sunward_secondary_count,
		"chorus_vents": chorus_vents,
		"chorus_gas_count": chorus_gas_count,
		"calm_violations": calm_violations,
		"atlas_binding_errors": atlas_binding_errors,
		"lead_cards": lead_cards,
		"seam_cards": seam_cards,
		"rupture_pieces": rupture_pieces,
		"rupture_count": rupture_count,
		"cut_events": cut_events,
		"opened_seams": (plan.get("breaks", []) as Array).size(),
	}


# Issue 4135: one blast for every seam that opened, in the faction's own baked picture. The lead one is the death's counted
# flash; the rest are soft, ride a torn piece and follow as a quick ripple (Glasswrights: as each pane lets go).
func _check_seam_blasts(faction: String, tag: String, res: Dictionary) -> void:
	var opened := int(res["opened_seams"])
	var lead: Array = res["lead_cards"]
	var cards: Array = res["seam_cards"]
	var profile: Dictionary = BREAKUP.of(faction)
	if bool(profile["organic"]):
		# Torn faces rupture on their own pieces and nothing chains along the hull.
		var ruptures := int(res["rupture_count"])
		var seated: bool = not (res["rupture_pieces"] as Dictionary).values().has(false)
		_check(opened >= 1 and ruptures >= opened + 1 and (res["rupture_pieces"] as Dictionary).size() == ruptures and seated,
			"%s %s: every torn piece ruptures on its own face (%d ruptures on %d pieces, %d seams)" % [
				faction, tag, ruptures, (res["rupture_pieces"] as Dictionary).size(), opened])
		_check((res["chorus_vents"] as Dictionary).size() == ruptures and cards.is_empty() and lead.is_empty(),
			"%s %s: one ichor vent per torn face (%d) and no chain blasts (%d)" % [
				faction, tag, (res["chorus_vents"] as Dictionary).size(), cards.size()])
		return
	var lead_at := float(lead[0]) if not lead.is_empty() else INF
	var follow: Array = []
	var seams := {}
	for card: Dictionary in cards:
		seams[int(card["seam"])] = true
		if lead.is_empty() and float(card["t"]) < lead_at: lead_at = float(card["t"])
	for card: Dictionary in cards:
		if not lead.is_empty() or float(card["t"]) > lead_at + 0.001: follow.append(card)
	_check(opened >= 2 and follow.size() == opened - 1 and cards.size() + lead.size() == opened and seams.size() == cards.size(),
		"%s %s: %d blasts for %d opened seams, one each (follow-on %d): %s" % [
			faction, tag, cards.size() + lead.size(), opened, follow.size(), str(cards)])
	var own := true
	var timed := true
	var gaps: PackedStringArray = []
	for i in follow.size():
		var card: Dictionary = follow[i]
		own = own and str(card["asset"]) == str(profile["asset"]) and bool(card["soft"]) and bool(card["on_piece"])
		var after := float(card["t"]) - lead_at
		gaps.append("%.2f s" % after)
		if str(card["role"]) == "seam_snap_blast": continue
		if str(profile["stagger"]) == "panes":
			# on the frame a pane let go, and not with the lead blast
			var on_pane := false
			for ev: Dictionary in res["cut_events"]:
				on_pane = on_pane or absf(float(ev["t"]) - float(card["t"])) < 0.035
			timed = timed and on_pane
		else:
			timed = timed and absf(after - BREAKUP.RIPPLE_S * float(i + 1)) < 0.035
	_check(own, "%s %s: follow-on seams draw %s, soft, riding a torn piece" % [faction, tag, str(profile["asset"])])
	_check(timed, "%s %s: follow-on seams go off %s (%s after the lead)" % [faction, tag,
		"with their panes" if str(profile["stagger"]) == "panes" else "about 0.1 s apart", ", ".join(gaps)])


func _verify_flash_budget_saturation() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.position = Vector3(0.0, 60.0, 60.0)
	cam.look_at(Vector3.ZERO, Vector3.UP)
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "camera": cam, "shake": 0.0, "reduce_flashing": false})
	fx.dstate["physics_on"] = false
	fx.step(1.0)
	await process_frame

	var s_sun = _make_ship(fx, world, "budget_sunward", "sunward")
	var s_mer = _make_ship(fx, world, "budget_meridian", "meridian")
	var tl := DEATH.DeathTimeline.new(true, 2, "cruiser", "blast")

	# 1. Sunward _extra_seam_blast with all 3 flash slots filled -> soft card + unbooked soft light.
	var piece_nd := Node3D.new()
	piece_nd.set_meta("piece_i", 1)
	piece_nd.set_meta("piece_cen", Vector3(4.0, 0.0, 0.0))
	fx.phys_root.add_child(piece_nd)
	piece_nd.global_position = Vector3(4.0, 0.0, 0.0)
	fx._flashes = PackedFloat64Array([fx.now - 0.70, fx.now - 0.45, fx.now - 0.20])
	var ref_before := fx._refused.size()
	var lev_before := fx._lev.size()
	DEATH._extra_seam_blast(fx, s_sun, weakref(piece_nd), Vector3(0.0, 1.5, 0.0),
		Vector3.RIGHT, Color(1.0, 0.55, 0.15), tl, 1)
	var break_card: MeshInstance3D = null
	for ch in piece_nd.get_children():
		if ch is MeshInstance3D and str(ch.get_meta("death_vfx_role", "")) == "seam_break_blast":
			break_card = ch as MeshInstance3D
	var break_mat := break_card.material_override as ShaderMaterial if break_card != null else null
	var break_soft_ok := break_mat != null \
		and float(break_mat.get_shader_parameter("soft_flash")) >= 0.99 \
		and float(break_mat.get_shader_parameter("intensity")) <= float(break_mat.get_shader_parameter("calm_intensity")) + 0.01
	var break_light_ok := fx._lev.size() == lev_before + 1 \
		and bool(fx._lev[lev_before][7]) == false and int(fx._lev[lev_before][5]) == 3
	_check(fx._refused.size() == ref_before and break_soft_ok and break_light_ok,
		"flash budget saturated (3 slots): a follow-on seam blast never asks for a slot, soft card + unbooked shape=3 light")

	# 2. Sunward late _snap with all 3 flash slots filled -> soft seam_snap_blast card.
	var parent_nd := Node3D.new()
	parent_nd.set_meta("piece_i", 1)
	parent_nd.set_meta("piece_cen", Vector3.ZERO)
	fx.phys_root.add_child(parent_nd)
	var child_nd := Node3D.new()
	child_nd.set_meta("piece_i", 2)
	child_nd.set_meta("piece_cen", Vector3(6.0, 0.0, 0.0))
	child_nd.set_meta("glued", true)
	child_nd.set_meta("snap_site", Vector3(-2.0, 1.5, 0.0))
	parent_nd.add_child(child_nd)
	child_nd.global_position = Vector3(6.0, 0.0, 0.0)
	s_sun.set_meta("death_glued_break", 1)
	s_sun.set_meta("cut_job", {
		"plan": {"breaks": [
			{"at": Vector3(-4.0, 0.0, 0.0), "n": Vector3.RIGHT},
			{"at": Vector3(4.0, 0.0, 0.0), "n": Vector3.RIGHT},
		]},
		"out": [{}, {}, {}],
	})
	var snap_wreck := {"id": s_sun.id, "nodes": [parent_nd, child_nd], "mats": [], "lights": [], "frags": [], "fires": [], "held_chips": [], "cut_events": []}
	fx.dstate["wrecks"].append(snap_wreck)
	var snap_bu := {"child": 2, "snap_disp": Vector3(2.0, 0.0, 0.0), "snap_yaw": 0.25, "child_mats": [], "snap_gas": []}
	fx._flashes = PackedFloat64Array([fx.now - 0.70, fx.now - 0.45, fx.now - 0.20])
	ref_before = fx._refused.size()
	DEATH._snap(fx, s_sun, snap_wreck, child_nd, snap_bu)
	var snap_card: MeshInstance3D = null
	for ch in child_nd.get_children():
		if ch is MeshInstance3D and str(ch.get_meta("death_vfx_role", "")) == "seam_snap_blast":
			snap_card = ch as MeshInstance3D
	var snap_mat := snap_card.material_override as ShaderMaterial if snap_card != null else null
	var snap_soft_ok := snap_mat != null \
		and float(snap_mat.get_shader_parameter("soft_flash")) >= 0.99 \
		and float(snap_mat.get_shader_parameter("intensity")) <= float(snap_mat.get_shader_parameter("calm_intensity")) + 0.01
	_check(fx._refused.size() == ref_before and snap_soft_ok,
		"flash budget saturated (3 slots): a late snap never asks for a slot, soft card")

	# 3. Meridian tell_beat with all 3 flash slots filled -> soft meridian_pop card + unbooked soft light.
	var prior_ids := {}
	for ch in fx.get_children():
		if ch is MeshInstance3D:
			prior_ids["%d|%d" % [ch.get_instance_id(), int(ch.get_meta("pic_gen", 0))]] = true
	fx._flashes = PackedFloat64Array([fx.now - 0.70, fx.now - 0.45, fx.now - 0.20])
	ref_before = fx._refused.size()
	lev_before = fx._lev.size()
	MERIDIAN.tell_beat(fx, s_mer, Vector3(0.0, 1.5, 0.0), Vector3.UP, s_mer.xf(), 2)
	var tell_card: MeshInstance3D = null
	for ch in fx.get_children():
		if ch is MeshInstance3D:
			var k := "%d|%d" % [ch.get_instance_id(), int(ch.get_meta("pic_gen", 0))]
			if not prior_ids.has(k) and str(ch.get_meta("death_vfx_role", "")) == "meridian_pop":
				tell_card = ch as MeshInstance3D
				prior_ids[k] = true
	var tell_mat := tell_card.material_override as ShaderMaterial if tell_card != null else null
	var tell_soft_ok := tell_mat != null \
		and float(tell_mat.get_shader_parameter("soft_flash")) >= 0.99 \
		and float(tell_mat.get_shader_parameter("intensity")) <= float(tell_mat.get_shader_parameter("calm_intensity")) + 0.01
	var tell_light_ok := fx._lev.size() == lev_before + 1 \
		and bool(fx._lev[lev_before][7]) == false and int(fx._lev[lev_before][5]) == 3
	_check(fx._refused.size() == ref_before + 1 and tell_soft_ok and tell_light_ok,
		"flash budget saturated (3 slots): Meridian tell_beat falls back to soft card + unbooked shape=3 light")

	# 4. Meridian split (called with soft=false) with all 3 flash slots filled -> soft meridian_split + unbooked lights.
	fx._flashes = PackedFloat64Array([fx.now - 0.70, fx.now - 0.45, fx.now - 0.20])
	ref_before = fx._refused.size()
	lev_before = fx._lev.size()
	MERIDIAN.split(fx, s_mer, Vector3(0.0, 1.5, 0.0), Vector3.UP, false, s_mer.xf(), 35.0, Vector3.ZERO, true)
	var split_card: MeshInstance3D = null
	for ch in fx.get_children():
		if ch is MeshInstance3D:
			var k := "%d|%d" % [ch.get_instance_id(), int(ch.get_meta("pic_gen", 0))]
			if not prior_ids.has(k) and str(ch.get_meta("death_vfx_role", "")) == "meridian_split":
				split_card = ch as MeshInstance3D
				prior_ids[k] = true
	var split_mat := split_card.material_override as ShaderMaterial if split_card != null else null
	var split_soft_ok := split_mat != null \
		and float(split_mat.get_shader_parameter("soft_flash")) >= 0.99 \
		and float(split_mat.get_shader_parameter("intensity")) <= float(split_mat.get_shader_parameter("calm_intensity")) + 0.01
	var split_lights_ok := fx._lev.size() > lev_before
	for li in range(lev_before, fx._lev.size()):
		if bool(fx._lev[li][7]) != false or int(fx._lev[li][5]) != 3:
			split_lights_ok = false
	_check(fx._refused.size() == ref_before + 1 and split_soft_ok and split_lights_ok,
		"flash budget saturated (3 slots): Meridian split falls back to soft card + unbooked shape=3 lights")

	fx.release()
	world.queue_free()
	await process_frame
	await process_frame


func _verify_meridian_split_single_booking() -> void:
	# 1. High quality via live _core_flash entry point at cam radius 170 in a 1080p viewport:
	#    exactly 1 slot, 1 remembered overlap area, matching lifetime, booked diameter capped by max_extent (~49 px,
	#    NOT uncapped 273 px), and a nearby gun flash at +0.25s is NOT falsely muted.
	var vp_hi := SubViewport.new()
	vp_hi.size = Vector2i(1920, 1080)
	vp_hi.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp_hi)
	var world_hi := Node3D.new()
	vp_hi.add_child(world_hi)
	var cam_hi := Camera3D.new()
	world_hi.add_child(cam_hi)
	cam_hi.position = Vector3(0.0, 0.0, 170.0)
	cam_hi.look_at(Vector3.ZERO, Vector3.UP)
	cam_hi.current = true
	var fx_hi := FX.new()
	world_hi.add_child(fx_hi)
	fx_hi.manual = true
	fx_hi.setup({"quality": "high", "camera": cam_hi, "shake": 0.0, "reduce_flashing": false})
	fx_hi.dstate["physics_on"] = false
	fx_hi.flash_area_logging = true
	fx_hi.step(1.0)
	await process_frame

	var s_hi = _make_ship(fx_hi, world_hi, "meridian_book_hi", "meridian")
	fx_hi._flashes.clear()
	fx_hi.flash_cands.clear()
	fx_hi.flash_area_log.clear()
	fx_hi.flash_log.clear()
	fx_hi._refused.clear()
	var t_split_hi: float = fx_hi.now

	DEATH._core_flash(fx_hi, Vector3(0.0, 1.5, 0.0), 8.0, 70.0, Color(0.4, 0.8, 1.0),
		null, Vector3.ZERO, s_hi, "cruiser", s_hi.xf(), null, Vector3.UP, Vector3.ZERO)
	var hi_card: MeshInstance3D = null
	for ch in fx_hi.get_children():
		if ch is MeshInstance3D and str(ch.get_meta("death_vfx_role", "")) == "meridian_split":
			hi_card = ch as MeshInstance3D
	var hi_mat := hi_card.material_override as ShaderMaterial if hi_card != null else null
	var hi_life := float(hi_mat.get_shader_parameter("lifetime")) if hi_mat != null else 0.0
	var hi_max_ext := float(hi_mat.get_shader_parameter("max_extent")) if hi_mat != null else 0.0
	var hi_cand_life := float(fx_hi.flash_cands[0][1]) if fx_hi.flash_cands.size() == 1 else -1.0
	var hi_cand_diam := float(fx_hi.flash_cands[0][4]) if fx_hi.flash_cands.size() == 1 else -1.0
	var cap_disc: PackedFloat64Array = fx_hi._flash_disc(hi_card.global_position, hi_max_ext, 0.0) if hi_card != null else PackedFloat64Array()
	var want_cap_diam := float(cap_disc[2]) if cap_disc.size() >= 3 else -1.0
	_check(fx_hi._flashes.size() == 1 and fx_hi.flash_cands.size() == 1 and fx_hi.flash_area_log.size() == 1
		and hi_mat != null and float(hi_mat.get_shader_parameter("soft_flash")) < 0.01
		and is_equal_approx(hi_cand_life, hi_life) and is_equal_approx(hi_life, MERIDIAN.SPLIT_BLAST_LIFE)
		and hi_cand_diam >= 45.0 and hi_cand_diam <= 55.0 and absf(hi_cand_diam - want_cap_diam) <= 1.0
		and not bool(s_hi.get_meta("ls_core_refused", true)),
		"Meridian split High (_core_flash, cam 170, 1080p): 1 slot, 1 area (life=%.2f == card %.2f), capped diam=%.0f px (want %.0f px, <=55 px)" % [
			hi_cand_life, hi_life, hi_cand_diam, want_cap_diam])

	# A nearby moderate gun flash (120 px) at +0.25s stays bright because the split booked its capped ~49 px disc, not 273 px.
	var limit_1080: float = fx_hi.flash_limit_px2()
	var gun_ok: bool = fx_hi.flash_at(Vector3(14.0, 1.5, 0.0), t_split_hi + 0.25, 0.0, 120.0, 0.14, true, false)
	var gun_row: Array = fx_hi.flash_area_log[fx_hi.flash_area_log.size() - 1] if not fx_hi.flash_area_log.is_empty() else []
	var gun_lit := float(gun_row[4]) if gun_row.size() >= 5 else INF
	_check(gun_ok and gun_lit <= limit_1080,
		"Meridian split High (cam 170, 1080p): nearby gun flash at +0.25s stays bright (ok=%s, lit=%.0f <= limit=%.0f)" % [
			str(gun_ok), gun_lit, limit_1080])

	fx_hi.release()
	vp_hi.queue_free()
	await process_frame
	await process_frame

	# 2. Low quality via live _core_flash entry point: 0 bright slots, 0 remembered areas, soft card + unbooked lights.
	var vp_lo := SubViewport.new()
	vp_lo.size = Vector2i(1920, 1080)
	vp_lo.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp_lo)
	var world_lo := Node3D.new()
	vp_lo.add_child(world_lo)
	var cam_lo := Camera3D.new()
	world_lo.add_child(cam_lo)
	cam_lo.position = Vector3(0.0, 0.0, 170.0)
	cam_lo.look_at(Vector3.ZERO, Vector3.UP)
	cam_lo.current = true
	var fx_lo := FX.new()
	world_lo.add_child(fx_lo)
	fx_lo.manual = true
	fx_lo.setup({"quality": "low", "camera": cam_lo, "shake": 0.0, "reduce_flashing": false})
	fx_lo.dstate["physics_on"] = false
	fx_lo.flash_area_logging = true
	fx_lo.step(1.0)
	await process_frame

	var s_lo = _make_ship(fx_lo, world_lo, "meridian_book_lo", "meridian")
	fx_lo._flashes.clear()
	fx_lo.flash_cands.clear()
	fx_lo.flash_area_log.clear()
	fx_lo.flash_log.clear()
	fx_lo._refused.clear()
	var lev_before := fx_lo._lev.size()

	DEATH._core_flash(fx_lo, Vector3(0.0, 1.5, 0.0), 8.0, 70.0, Color(0.4, 0.8, 1.0),
		null, Vector3.ZERO, s_lo, "cruiser", s_lo.xf(), null, Vector3.UP, Vector3.ZERO)
	var lo_card: MeshInstance3D = null
	for ch in fx_lo.get_children():
		if ch is MeshInstance3D and str(ch.get_meta("death_vfx_role", "")) == "meridian_split":
			lo_card = ch as MeshInstance3D
	var lo_mat := lo_card.material_override as ShaderMaterial if lo_card != null else null
	var lo_soft_ok := lo_mat != null \
		and float(lo_mat.get_shader_parameter("soft_flash")) >= 0.99 \
		and float(lo_mat.get_shader_parameter("intensity")) <= float(lo_mat.get_shader_parameter("calm_intensity")) + 0.01
	var lo_lights_ok := fx_lo._lev.size() > lev_before
	for li in range(lev_before, fx_lo._lev.size()):
		if bool(fx_lo._lev[li][7]) != false or int(fx_lo._lev[li][5]) != 3:
			lo_lights_ok = false
	_check(fx_lo._flashes.is_empty() and fx_lo.flash_cands.is_empty() and fx_lo.flash_area_log.is_empty()
		and lo_soft_ok and lo_lights_ok and bool(s_lo.get_meta("ls_core_refused", false)),
		"Meridian split Low (_core_flash): books 0 bright slots/areas for soft card (slots=%d cands=%d log=%d)" % [
			fx_lo._flashes.size(), fx_lo.flash_cands.size(), fx_lo.flash_area_log.size()])

	fx_lo.release()
	vp_lo.queue_free()
	await process_frame
	await process_frame


func _verify_flash_window_overlap_accounting() -> void:
	# Verify Meridian tell_beat/split remember their capped footprint across their full bright lifetime at 1080p so a later
	# overlapping near-limit flash at t + 0.25s is accounted cleanly. The follow-on seam blasts (the break ripple and the
	# late snap) are soft for every faction since issue 4135: they draw, and they spend no slot and no area.
	var cases := ["meridian_tell", "meridian_split", "sunward_break", "sunward_snap"]
	for case_name in cases:
		var vp := SubViewport.new()
		vp.size = Vector2i(1920, 1080)
		vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		root.add_child(vp)
		var world := Node3D.new()
		vp.add_child(world)
		var cam := Camera3D.new()
		world.add_child(cam)
		cam.position = Vector3(0.0, 60.0, 60.0)
		cam.look_at(Vector3.ZERO, Vector3.UP)
		cam.current = true
		var fx := FX.new()
		world.add_child(fx)
		fx.manual = true
		fx.setup({"quality": "high", "camera": cam, "shake": 0.0, "reduce_flashing": false})
		fx.dstate["physics_on"] = false
		fx.flash_area_logging = true
		fx.step(1.0)
		await process_frame

		fx._flashes.clear()
		fx.flash_cands.clear()
		fx.flash_area_log.clear()
		fx.flash_log.clear()
		fx._refused.clear()

		var probe_p := Vector3(0.0, 1.5, 0.0)
		var card: MeshInstance3D = null
		var t0: float = fx.now
		if case_name == "meridian_tell":
			var s_m = _make_ship(fx, world, "ov_" + case_name, "meridian")
			MERIDIAN.tell_beat(fx, s_m, probe_p, Vector3.UP, s_m.xf(), 2)
			for ch in fx.get_children():
				if ch is MeshInstance3D and str(ch.get_meta("death_vfx_role", "")) == "meridian_pop":
					card = ch as MeshInstance3D
		elif case_name == "meridian_split":
			var s_ms = _make_ship(fx, world, "ov_" + case_name, "meridian")
			DEATH._core_flash(fx, probe_p, 8.0, 70.0, Color(0.4, 0.8, 1.0),
				null, Vector3.ZERO, s_ms, "cruiser", s_ms.xf(), null, Vector3.UP, Vector3.ZERO)
			for ch in fx.get_children():
				if ch is MeshInstance3D and str(ch.get_meta("death_vfx_role", "")) == "meridian_split":
					card = ch as MeshInstance3D
		elif case_name == "sunward_break":
			var s_sb = _make_ship(fx, world, "ov_" + case_name, "sunward")
			var tl := DEATH.DeathTimeline.new(true, 2, "cruiser", "blast")
			var piece_nd := Node3D.new()
			piece_nd.set_meta("piece_i", 1)
			piece_nd.set_meta("piece_cen", Vector3.ZERO)
			fx.phys_root.add_child(piece_nd)
			piece_nd.global_position = Vector3.ZERO
			DEATH._extra_seam_blast(fx, s_sb, weakref(piece_nd), probe_p,
				Vector3.RIGHT, Color(1.0, 0.55, 0.15), tl, 1)
			for ch in piece_nd.get_children():
				if ch is MeshInstance3D and str(ch.get_meta("death_vfx_role", "")) == "seam_break_blast":
					card = ch as MeshInstance3D
		elif case_name == "sunward_snap":
			var s_ss = _make_ship(fx, world, "ov_" + case_name, "sunward")
			var parent_nd := Node3D.new()
			parent_nd.set_meta("piece_i", 1)
			parent_nd.set_meta("piece_cen", Vector3.ZERO)
			fx.phys_root.add_child(parent_nd)
			var child_nd := Node3D.new()
			child_nd.set_meta("piece_i", 2)
			child_nd.set_meta("piece_cen", Vector3.ZERO)
			child_nd.set_meta("glued", true)
			child_nd.set_meta("snap_site", probe_p)
			parent_nd.add_child(child_nd)
			child_nd.global_position = Vector3.ZERO
			s_ss.set_meta("death_glued_break", 0)
			s_ss.set_meta("cut_job", {
				"plan": {"breaks": [{"at": Vector3.ZERO, "n": Vector3.RIGHT}]},
				"out": [{}, {}, {}],
			})
			var snap_wreck := {"id": s_ss.id, "nodes": [parent_nd, child_nd], "mats": [], "lights": [],
				"frags": [], "fires": [], "held_chips": [], "cut_events": []}
			fx.dstate["wrecks"].append(snap_wreck)
			var snap_bu := {"child": 2, "snap_disp": Vector3(1.0, 0.0, 0.0), "snap_yaw": 0.1, "child_mats": [], "snap_gas": []}
			DEATH._snap(fx, s_ss, snap_wreck, child_nd, snap_bu)
			for ch in child_nd.get_children():
				if ch is MeshInstance3D and str(ch.get_meta("death_vfx_role", "")) == "seam_snap_blast":
					card = ch as MeshInstance3D

		var mat := card.material_override as ShaderMaterial if card != null else null
		if case_name.begins_with("sunward_"):
			_check(mat != null and float(mat.get_shader_parameter("soft_flash")) >= 0.99 and fx._flashes.is_empty()
				and fx.flash_cands.is_empty() and fx.flash_area_log.is_empty() and fx._refused.is_empty(),
				"overlap accounting [%s]: soft card, no slot, no area, no refusal (slots=%d areas=%d)" % [
					case_name, fx._flashes.size(), fx.flash_cands.size()])
			fx.release()
			vp.queue_free()
			await process_frame
			await process_frame
			continue
		var card_life := float(mat.get_shader_parameter("lifetime")) if mat != null else 0.0
		var card_cap := float(mat.get_shader_parameter("max_extent")) if mat != null else 0.0
		var cand_life := float(fx.flash_cands[0][1]) if fx.flash_cands.size() == 1 else -1.0
		var cand_diam := float(fx.flash_cands[0][4]) if fx.flash_cands.size() == 1 else -1.0
		var cap_disc: PackedFloat64Array = fx._flash_disc(card.global_position, card_cap, 0.0) if (card != null and card_cap > 0.0) else PackedFloat64Array()
		var cap_diam := float(cap_disc[2]) if cap_disc.size() >= 3 else INF
		var cover_ok := fx._flashes.size() == 1 and fx.flash_cands.size() == 1 and card_life >= 0.40 \
			and cand_life >= card_life - 0.001 and cand_diam <= cap_diam + 1.0 and cand_diam < 120.0

		# Choose a sub-limit probe disc (lone area ~94% of flash_limit_px2, so alone it would NOT cross the limit).
		var limit_px2: float = fx.flash_limit_px2()
		var vh: float = fx._flash_vh()
		var probe_px := floorf(sqrt(limit_px2 * 0.94 * 4.0 / PI) * (1080.0 / vh))
		var probe_disc: PackedFloat64Array = fx._flash_disc(probe_p, 0.0, probe_px)
		var lone_area := PI * 0.25 * float(probe_disc[2]) * float(probe_disc[2]) if probe_disc.size() >= 3 else INF
		var t_overlap := t0 + 0.25

		# 1) Yielding gun hit at t0 + 0.25s MUST yield because the first card is still bright inside its lifetime.
		var yield_ok: bool = fx.flash_at(probe_p, t_overlap, 0.0, probe_px, 0.14, true, false)
		var yield_row: Array = fx.flash_area_log[fx.flash_area_log.size() - 1] if not fx.flash_area_log.is_empty() else []
		var yield_lit := float(yield_row[4]) if yield_row.size() >= 5 else 0.0

		# 2) Non-yielding flash at t0 + 0.25s with slots still available MUST see the overlap and count a budget slot.
		var count_ok: bool = fx.flash_at(probe_p, t_overlap, 0.0, probe_px, 0.14, false, false)
		var count_row: Array = fx.flash_area_log[fx.flash_area_log.size() - 1] if not fx.flash_area_log.is_empty() else []
		var count_lit := float(count_row[4]) if count_row.size() >= 5 else 0.0
		var count_flag := int(count_row[5]) if count_row.size() >= 6 else 0

		_check(cover_ok and lone_area < limit_px2 and not yield_ok and yield_lit > limit_px2
			and count_ok and count_lit > limit_px2 and count_flag == 1 and fx._flashes.size() == 2,
			"overlap accounting [%s] at t+0.25s (1080p): cand_life=%.2f >= card=%.2f, diam=%.0f <= cap=%.0f, lone=%.0f < limit=%.0f, overlap_lit=%.0f > limit, yield=false, counted=%d (slots=%d)" % [
				case_name, cand_life, card_life, cand_diam, cap_diam, lone_area, limit_px2, count_lit, count_flag, fx._flashes.size()])

		fx.release()
		vp.queue_free()
		await process_frame
		await process_frame


func _verify_behind_camera_no_slot_spend() -> void:
	# Codex Run 4 regression: camera at radius 26 in a 1080p SubViewport, 1 routine slot already used.
	# A primary Sunward split (and Meridian split / extra seam / late snap) BEHIND the camera has an empty
	# screen disc and MUST NOT spend a flash slot or add a remembered overlap area, so a visible 160 px
	# routine flash at +0.25s stays bright.
	var vp := SubViewport.new()
	vp.size = Vector2i(1920, 1080)
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp)
	var world := Node3D.new()
	vp.add_child(world)
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.position = Vector3(0.0, 0.0, 26.0)
	cam.look_at(Vector3.ZERO, Vector3.UP)
	cam.current = true
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "camera": cam, "shake": 0.0, "reduce_flashing": false})
	fx.dstate["physics_on"] = false
	fx.flash_area_logging = true
	fx.step(1.0)
	await process_frame

	var s_sun = _make_ship(fx, world, "behind_sunward", "sunward")
	var s_mer = _make_ship(fx, world, "behind_meridian", "meridian")
	var behind_p := Vector3(0.0, 0.0, 60.0)
	s_sun.root.global_position = behind_p
	s_mer.root.global_position = behind_p
	var t0: float = fx.now

	# Spend 1 routine slot before the behind-camera splits.
	fx._flashes.clear()
	fx.flash_cands.clear()
	fx.flash_area_log.clear()
	fx.flash_log.clear()
	fx._refused.clear()
	var pre_ok: bool = fx.flash_ok(t0 - 0.30)
	var slots_before := fx._flashes.size()
	var cands_before := fx.flash_cands.size()

	# Fire primary Sunward split behind the camera via live _core_flash entry point.
	DEATH._core_flash(fx, behind_p, 8.0, 70.0, Color(1.0, 0.55, 0.15),
		null, Vector3.ZERO, s_sun, "cruiser", s_sun.xf(), null, Vector3.UP, behind_p)
	var slots_after_sun := fx._flashes.size()
	var cands_after_sun := fx.flash_cands.size()

	# Also verify behind-camera Meridian split and Sunward extra seam blast spend 0 slots.
	DEATH._core_flash(fx, behind_p, 8.0, 70.0, Color(0.4, 0.8, 1.0),
		null, Vector3.ZERO, s_mer, "cruiser", s_mer.xf(), null, Vector3.UP, behind_p)
	var tl := DEATH.DeathTimeline.new(true, 2, "cruiser", "blast")
	var piece_nd := Node3D.new()
	piece_nd.set_meta("piece_i", 1)
	piece_nd.set_meta("piece_cen", Vector3.ZERO)
	fx.phys_root.add_child(piece_nd)
	piece_nd.global_position = behind_p
	DEATH._extra_seam_blast(fx, s_sun, weakref(piece_nd), Vector3.ZERO,
		Vector3.RIGHT, Color(1.0, 0.55, 0.15), tl, 1)
	var slots_after_all := fx._flashes.size()
	var cands_after_all := fx.flash_cands.size()

	# A visible 160 px routine flash in front of the camera at +0.25s MUST still stay bright (slot 2 of 2).
	var vis_ok: bool = fx.flash_at(Vector3.ZERO, t0 + 0.25, 0.0, 160.0, 0.14, false, false)
	_check(pre_ok and slots_before == 1 and slots_after_sun == 1 and cands_after_sun == cands_before
		and slots_after_all == 1 and cands_after_all == cands_before and vis_ok and fx._flashes.size() == 2,
		"behind-camera splits (cam 26, 1080p): spend 0 slots/areas (slots %d->%d->%d, cands %d->%d->%d) and visible 160 px flash at +0.25s stays bright (ok=%s, final_slots=%d)" % [
			slots_before, slots_after_sun, slots_after_all, cands_before, cands_after_sun, cands_after_all,
			str(vis_ok), fx._flashes.size()])

	fx.release()
	vp.queue_free()
	await process_frame
	await process_frame


func _verify_sunward_primary_split_area_gate() -> void:
	# Primary Sunward split uses fx.flash_at_capped(..., SUNWARD_SPLIT_LIFE):
	# 1. At cam 170 (1080p), its capped disc (~54 px) is under flash_limit_px2(), so it remembers its 0.66 s area
	#    WITHOUT consuming a flash slot and draws bright.
	# 2. A later near-limit overlapping flash at +0.25 s sees the active 0.66 s disc (yields / counts).
	# 3. When overlapping past flash_limit_px2() (at cam 170 with another active flash, or close-up at cam 26 alone),
	#    primary Sunward split counts when a slot is free and falls back to soft when 3 slots are saturated.
	var vp := SubViewport.new()
	vp.size = Vector2i(1920, 1080)
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp)
	var world := Node3D.new()
	vp.add_child(world)
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.position = Vector3(0.0, 0.0, 170.0)
	cam.look_at(Vector3.ZERO, Vector3.UP)
	cam.current = true
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "camera": cam, "shake": 0.0, "reduce_flashing": false})
	fx.dstate["physics_on"] = false
	fx.flash_area_logging = true
	fx.step(1.0)
	await process_frame

	var s_sun = _make_ship(fx, world, "sunward_area_gate", "sunward")
	var probe_p := Vector3(0.0, 1.5, 0.0)
	var limit_px2: float = fx.flash_limit_px2()
	var vh: float = fx._flash_vh()
	var probe_px := floorf(sqrt(limit_px2 * 0.94 * 4.0 / PI) * (1080.0 / vh))
	var probe_disc: PackedFloat64Array = fx._flash_disc(probe_p, 0.0, probe_px)
	var lone_area := PI * 0.25 * float(probe_disc[2]) * float(probe_disc[2]) if probe_disc.size() >= 3 else INF

	var prior_ids := {}
	var _collect_new_sunward_card := func() -> MeshInstance3D:
		var found: MeshInstance3D = null
		for ch in fx.get_children():
			if ch is MeshInstance3D:
				var k := "%d|%d" % [ch.get_instance_id(), int(ch.get_meta("pic_gen", 0))]
				if not prior_ids.has(k) and str(ch.get_meta("death_vfx_role", "")) == "seam_break_blast":
					found = ch as MeshInstance3D
					prior_ids[k] = true
		return found

	# 1. Cam 170 solo primary Sunward split: lit <= limit_px2 -> 0 slots spent, 1 remembered 0.66 s capped disc, bright.
	fx._flashes.clear()
	fx.flash_cands.clear()
	fx.flash_area_log.clear()
	fx.flash_log.clear()
	fx._refused.clear()
	var t0: float = fx.now
	DEATH._core_flash(fx, probe_p, 8.0, 70.0, Color(1.0, 0.55, 0.15),
		null, Vector3.ZERO, s_sun, "cruiser", s_sun.xf(), null, Vector3.UP, probe_p)
	var card1: MeshInstance3D = _collect_new_sunward_card.call()
	var mat1 := card1.material_override as ShaderMaterial if card1 != null else null
	var card1_life := float(mat1.get_shader_parameter("lifetime")) if mat1 != null else 0.0
	var card1_cap := float(mat1.get_shader_parameter("max_extent")) if mat1 != null else 0.0
	var cap_disc1: PackedFloat64Array = fx._flash_disc(probe_p, card1_cap, 0.0) if card1_cap > 0.0 else PackedFloat64Array()
	var cap_diam1 := float(cap_disc1[2]) if cap_disc1.size() >= 3 else INF
	var cand1_life := float(fx.flash_cands[0][1]) if fx.flash_cands.size() == 1 else -1.0
	var cand1_diam := float(fx.flash_cands[0][4]) if fx.flash_cands.size() == 1 else -1.0
	var row1: Array = fx.flash_area_log[0] if not fx.flash_area_log.is_empty() else []
	var lit1 := float(row1[4]) if row1.size() >= 5 else INF
	var counted1 := int(row1[5]) if row1.size() >= 6 else -1
	var bright1 := mat1 != null and float(mat1.get_shader_parameter("soft_flash")) == 0.0 \
		and float(mat1.get_shader_parameter("intensity")) > float(mat1.get_shader_parameter("calm_intensity"))
	_check(fx._flashes.is_empty() and fx.flash_cands.size() == 1 and lit1 <= limit_px2 and counted1 == 0
		and cand1_life >= DEATH.SUNWARD_SPLIT_LIFE - 0.001 and cand1_life >= card1_life - 0.001
		and cand1_diam > 0.0 and cand1_diam <= cap_diam1 + 1.0 and cand1_diam <= 60.0
		and bright1 and not bool(s_sun.get_meta("ls_core_refused", true)),
		"Sunward primary split cam 170 (1080p): remembers capped 0.66 s disc without spending slot (slots=%d cands=%d diam=%.0f cap=%.0f life=%.2f lit=%.0f<=%.0f)" % [
			fx._flashes.size(), fx.flash_cands.size(), cand1_diam, cap_diam1, cand1_life, lit1, limit_px2])

	# 2. Overlapping flash at t0 + 0.25 s sees the remembered 0.66 s primary Sunward disc (yields, then counts slot 1).
	var yield_ok: bool = fx.flash_at(probe_p, t0 + 0.25, 0.0, probe_px, 0.14, true, false)
	var yrow: Array = fx.flash_area_log[fx.flash_area_log.size() - 1] if not fx.flash_area_log.is_empty() else []
	var ylit := float(yrow[4]) if yrow.size() >= 5 else 0.0
	var count_ok: bool = fx.flash_at(probe_p, t0 + 0.25, 0.0, probe_px, 0.14, false, false)
	var crow: Array = fx.flash_area_log[fx.flash_area_log.size() - 1] if not fx.flash_area_log.is_empty() else []
	var clit := float(crow[4]) if crow.size() >= 5 else 0.0
	var cflag := int(crow[5]) if crow.size() >= 6 else 0
	_check(lone_area < limit_px2 and not yield_ok and ylit > limit_px2
		and count_ok and clit > limit_px2 and cflag == 1 and fx._flashes.size() == 1,
		"Sunward primary split cam 170 overlap at +0.25 s: later flash sees active disc (lone=%.0f overlap=%.0f>%.0f yield=%s counted=%d slots=%d)" % [
			lone_area, clit, limit_px2, str(yield_ok), cflag, fx._flashes.size()])

	# 3a. Primary Sunward split at cam 170 overlapping an active near-limit flash past flash_limit_px2(): counts slot 1 when free.
	fx._flashes.clear()
	fx.flash_cands.clear()
	fx.flash_area_log.clear()
	fx.flash_log.clear()
	fx._refused.clear()
	var seed_ok: bool = fx.flash_at(probe_p, fx.now - 0.15, 0.0, probe_px, 0.40, false, false)
	DEATH._core_flash(fx, probe_p, 8.0, 70.0, Color(1.0, 0.55, 0.15),
		null, Vector3.ZERO, s_sun, "cruiser", s_sun.xf(), null, Vector3.UP, probe_p)
	var card2: MeshInstance3D = _collect_new_sunward_card.call()
	var mat2 := card2.material_override as ShaderMaterial if card2 != null else null
	var row2: Array = fx.flash_area_log[fx.flash_area_log.size() - 1] if not fx.flash_area_log.is_empty() else []
	var lit2 := float(row2[4]) if row2.size() >= 5 else 0.0
	var counted2 := int(row2[5]) if row2.size() >= 6 else 0
	var bright2 := mat2 != null and float(mat2.get_shader_parameter("soft_flash")) == 0.0
	_check(seed_ok and lit2 > limit_px2 and counted2 == 1 and fx._flashes.size() == 1
		and bright2 and not bool(s_sun.get_meta("ls_core_refused", true)),
		"Sunward primary split cam 170 overlapping past limit (free budget): counts slot 1 and draws bright (lit=%.0f>%.0f counted=%d slots=%d)" % [
			lit2, limit_px2, counted2, fx._flashes.size()])

	# 3b. Same overlap at cam 170 with 3 slots saturated: refused -> soft card + shape=3 light.
	fx._flashes.clear()
	fx.flash_cands.clear()
	fx.flash_area_log.clear()
	fx.flash_log.clear()
	fx._refused.clear()
	fx.flash_at(probe_p, fx.now - 0.15, 0.0, probe_px, 0.40, false, false)
	fx._flashes = PackedFloat64Array([fx.now - 0.70, fx.now - 0.45, fx.now - 0.20])
	var ref_before := fx._refused.size()
	var lev_before := fx._lev.size()
	DEATH._core_flash(fx, probe_p, 8.0, 70.0, Color(1.0, 0.55, 0.15),
		null, Vector3.ZERO, s_sun, "cruiser", s_sun.xf(), null, Vector3.UP, probe_p)
	var card3: MeshInstance3D = _collect_new_sunward_card.call()
	var mat3 := card3.material_override as ShaderMaterial if card3 != null else null
	var soft3 := mat3 != null and float(mat3.get_shader_parameter("soft_flash")) >= 0.99 \
		and float(mat3.get_shader_parameter("intensity")) <= float(mat3.get_shader_parameter("calm_intensity")) + 0.01
	var light3_ok := fx._lev.size() > lev_before
	for li in range(lev_before, fx._lev.size()):
		if bool(fx._lev[li][7]) != false or int(fx._lev[li][5]) != 3:
			light3_ok = false
	_check(fx._refused.size() == ref_before + 1 and bool(s_sun.get_meta("ls_core_refused", false))
		and soft3 and light3_ok,
		"Sunward primary split cam 170 overlapping past limit (3 slots full): refused -> soft card + unbooked shape=3 light")

	# 3c. Close-up cam 26 solo primary Sunward split with 3 slots saturated: lone capped disc > limit -> refused -> soft.
	cam.position = Vector3(0.0, 0.0, 26.0)
	cam.look_at(Vector3.ZERO, Vector3.UP)
	await process_frame
	fx.flash_cands.clear()
	fx.flash_area_log.clear()
	fx._refused.clear()
	fx._flashes = PackedFloat64Array([fx.now - 0.70, fx.now - 0.45, fx.now - 0.20])
	ref_before = fx._refused.size()
	DEATH._core_flash(fx, probe_p, 8.0, 70.0, Color(1.0, 0.55, 0.15),
		null, Vector3.ZERO, s_sun, "cruiser", s_sun.xf(), null, Vector3.UP, probe_p)
	var card4: MeshInstance3D = _collect_new_sunward_card.call()
	var mat4 := card4.material_override as ShaderMaterial if card4 != null else null
	var row4: Array = fx.flash_area_log[fx.flash_area_log.size() - 1] if not fx.flash_area_log.is_empty() else []
	var lit4 := float(row4[4]) if row4.size() >= 5 else 0.0
	var soft4 := mat4 != null and float(mat4.get_shader_parameter("soft_flash")) >= 0.99 \
		and float(mat4.get_shader_parameter("intensity")) <= float(mat4.get_shader_parameter("calm_intensity")) + 0.01
	_check(lit4 > limit_px2 and fx._refused.size() == ref_before + 1
		and bool(s_sun.get_meta("ls_core_refused", false)) and soft4,
		"Sunward primary split cam 26 solo (3 slots full): lone capped disc > limit refused -> soft (lit=%.0f>%.0f)" % [
			lit4, limit_px2])

	fx.release()
	vp.queue_free()
	await process_frame
	await process_frame


func _closest_rim_dist(p: Vector3, rim: PackedVector3Array) -> float:
	var best := INF
	for rv in rim:
		best = minf(best, p.distance_to(rv))
	return best


func _verify_labelled_non_adjacent_seams() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "shake": 0.0})
	fx.dstate["physics_on"] = false
	var s = _make_ship(fx, world, "labelled_sunward", "sunward")
	var L := float(s.hull.L)

	# 3-piece wreck: piece 0 at x=-6, piece 1 at x=0, piece 2 at x=+6.
	var nd0 := Node3D.new()
	nd0.set_meta("piece_i", 0)
	nd0.set_meta("piece_cen", Vector3(-6.0, 0.0, 0.0))
	nd0.set_meta("tear_site", Vector3(1.0, 0.0, 0.0))
	var nd1 := Node3D.new()
	nd1.set_meta("piece_i", 1)
	nd1.set_meta("piece_cen", Vector3(0.0, 0.0, 0.0))
	nd1.set_meta("tear_site", Vector3(0.0, 0.0, 0.0))
	var nd2 := Node3D.new()
	nd2.set_meta("piece_i", 2)
	nd2.set_meta("piece_cen", Vector3(6.0, 0.0, 0.0))
	nd2.set_meta("tear_site", Vector3(-1.0, 0.0, 0.0))
	for nd in [nd0, nd1, nd2]:
		fx.phys_root.add_child(nd)
		var cv: Variant = nd.get_meta("piece_cen", Vector3.ZERO)
		if cv is Vector3:
			nd.global_position = cv

	# Seam 0: label_joint 10 between pieces (1, 2) -- NOT touching piece 0!
	# br["at"] is deliberately placed near piece 0 (-5.0) so naive pi == bi / closest-center would mis-pick piece 0.
	# Seam 1: label_joint 11 between non-adjacent pieces (0, 2) -- NOT touching piece 1!
	# br["at"] is deliberately placed on top of piece 1 (0.2) so naive pi == bi + 1 would mis-pick piece 1.
	var rim_1_to_2 := PackedVector3Array([Vector3(3.0, 1.5, -1.5), Vector3(3.0, 1.5, 0.0), Vector3(3.0, 1.5, 1.5)])
	var rim_2_to_1 := PackedVector3Array([Vector3(3.1, 1.5, -1.5), Vector3(3.1, 1.5, 0.0), Vector3(3.1, 1.5, 1.5)])
	var rim_0_to_2 := PackedVector3Array([Vector3(-2.4, 1.5, 2.2), Vector3(-2.0, 1.5, 2.2), Vector3(-1.6, 1.5, 2.2)])
	var rim_2_to_0 := PackedVector3Array([Vector3(1.6, 1.5, 2.2), Vector3(2.0, 1.5, 2.2), Vector3(2.4, 1.5, 2.2)])
	var pieces: Array = [
		{"label_lips": {Vector2i(11, 2): rim_0_to_2}},
		{"label_lips": {Vector2i(10, 2): rim_1_to_2}},
		{"label_lips": {Vector2i(10, 1): rim_2_to_1, Vector2i(11, 0): rim_2_to_0}},
	]
	var br0 := {"at": Vector3(-5.0, 0.0, 0.0), "n": Vector3.RIGHT, "label_joint": 10, "label_pairs": [Vector2i(1, 2)]}
	var br1 := {"at": Vector3(0.2, 0.0, 0.0), "n": Vector3.FORWARD, "label_joint": 11, "label_pairs": [Vector2i(0, 2)]}
	var plan := {"breaks": [br0, br1], "L": L}
	var wreck := {"id": s.id, "nodes": [nd0, nd1, nd2], "mats": [], "lights": [], "frags": [], "fires": [], "held_chips": [], "cut_events": []}

	# 1. Seam 0 (1, 2): must pick piece 1 (never piece 0) and land on piece 1's label_lips[10, 2] cut rim.
	var a0 := DEATH._sunward_seam_anchor(wreck, plan, 0, pieces)
	var p0_node := DEATH._sunward_seam_node(wreck, plan, 0, pieces)
	var a0_pi := int(a0.get("piece", -1))
	var a0_peer := int(a0.get("peer", -1))
	_check(a0_pi == 1 and a0_peer == 2 and p0_node == nd1,
		"labelled seam (1,2): blast parent resolves to piece 1 (peer 2), never unrelated piece 0 (got piece=%d peer=%d)" % [a0_pi, a0_peer])
	var s0_pt := DEATH._sunward_seam_surface_point(s, pieces[a0_pi], br0, a0_peer)
	var d0 := _closest_rim_dist(s0_pt, rim_1_to_2)
	_check(d0 <= L * 0.04 and absf(s0_pt.x - 3.0) <= L * 0.04,
		"labelled seam (1,2): surface point lands on piece 1's real label_lips cut rim (p=%s, dist=%.3f)" % [str(s0_pt), d0])

	# 2. Non-adjacent seam 1 (0, 2): must pick piece 0 or 2 (never piece 1) and land on its label_lips[11, peer] cut rim.
	var a1 := DEATH._sunward_seam_anchor(wreck, plan, 1, pieces)
	var p1_node := DEATH._sunward_seam_node(wreck, plan, 1, pieces)
	var a1_pi := int(a1.get("piece", -1))
	var a1_peer := int(a1.get("peer", -1))
	_check((a1_pi == 0 and a1_peer == 2 and p1_node == nd0) or (a1_pi == 2 and a1_peer == 0 and p1_node == nd2),
		"labelled non-adjacent seam (0,2): blast parent resolves to piece 0 or 2, never unrelated piece 1 (got piece=%d peer=%d)" % [a1_pi, a1_peer])
	var s1_pt := DEATH._sunward_seam_surface_point(s, pieces[a1_pi], br1, a1_peer)
	var want_rim1: PackedVector3Array = rim_0_to_2 if a1_pi == 0 else rim_2_to_0
	var d1 := _closest_rim_dist(s1_pt, want_rim1)
	_check(d1 <= L * 0.04,
		"labelled non-adjacent seam (0,2): surface point lands on piece %d's real label_lips cut rim (p=%s, dist=%.3f)" % [a1_pi, str(s1_pt), d1])

	# 3. Secondary selector with both seams active: each piece gets ONLY its own touching seam(s) and exact label_lips!
	DEATH._assign_sunward_seam_sites(s, wreck, pieces, plan, {})
	var p0_sites: PackedVector3Array = nd0.get_meta("sec_sites", PackedVector3Array())
	var p0_seams: PackedInt32Array = nd0.get_meta("sec_seam_indices", PackedInt32Array())
	var p1_sites: PackedVector3Array = nd1.get_meta("sec_sites", PackedVector3Array())
	var p1_seams: PackedInt32Array = nd1.get_meta("sec_seam_indices", PackedInt32Array())
	var p2_sites: PackedVector3Array = nd2.get_meta("sec_sites", PackedVector3Array())
	var p2_seams: PackedInt32Array = nd2.get_meta("sec_seam_indices", PackedInt32Array())
	var p0_ok := not p0_sites.is_empty() and p0_seams.has(1) and not p0_seams.has(0) \
		and _closest_rim_dist(p0_sites[0], rim_0_to_2) < 0.001
	var p1_ok := not p1_sites.is_empty() and p1_seams.has(0) and not p1_seams.has(1) \
		and _closest_rim_dist(p1_sites[0], rim_1_to_2) < 0.001
	var p2_ok := p2_sites.size() >= 2 and p2_seams.has(0) and p2_seams.has(1)
	_check(p0_ok and p1_ok and p2_ok,
		"labelled secondaries: piece 0->seam 1 only (%s), piece 1->seam 0 only (%s), piece 2->seams 0+1 (%s)" % [
			str(p0_seams), str(p1_seams), str(p2_seams)])

	# 4. Single active labelled seam (1, 2): unrelated piece 0 must get EMPTY sec_sites (no bogus off-seam fallback!).
	var single_plan := {"breaks": [br0], "L": L}
	DEATH._assign_sunward_seam_sites(s, wreck, pieces, single_plan, {})
	var solo0_sites: PackedVector3Array = nd0.get_meta("sec_sites", PackedVector3Array())
	var solo1_sites: PackedVector3Array = nd1.get_meta("sec_sites", PackedVector3Array())
	var solo2_sites: PackedVector3Array = nd2.get_meta("sec_sites", PackedVector3Array())
	_check(solo0_sites.is_empty() and not solo1_sites.is_empty() and not solo2_sites.is_empty(),
		"single labelled seam (1,2): unrelated piece 0 gets 0 secondary sites (%d), touching pieces 1 (%d) & 2 (%d) get rim sites" % [
			solo0_sites.size(), solo1_sites.size(), solo2_sites.size()])

	# 5. Late _snap on labelled seam 0 (1, 2) releasing glued piece 2 -> blast lands on piece 2's label_lips[10, 1] cut rim.
	nd2.reparent(nd1, true)
	nd2.set_meta("glued", true)
	s.set_meta("death_glued_break", 0)
	s.set_meta("cut_job", {"plan": single_plan, "out": pieces})
	fx.dstate["wrecks"].append(wreck)
	var bu_lbl := {"child": 2, "snap_disp": Vector3(1.0, 0.0, 0.0), "snap_yaw": 0.1, "child_mats": [], "snap_gas": []}
	DEATH._snap(fx, s, wreck, nd2, bu_lbl)
	var lbl_snap_card: MeshInstance3D = null
	for ch in nd2.get_children():
		if ch is MeshInstance3D and str(ch.get_meta("death_vfx_role", "")) == "seam_snap_blast":
			lbl_snap_card = ch as MeshInstance3D
	var snap_ship_p := (nd2.to_local(lbl_snap_card.global_position) + Vector3(6.0, 0.0, 0.0)) if lbl_snap_card != null else Vector3.INF
	var snap_d := _closest_rim_dist(snap_ship_p, rim_2_to_1) if snap_ship_p.is_finite() else INF
	_check(lbl_snap_card != null and snap_d <= L * 0.04,
		"labelled late snap (1,2): piece 2 snap blast lands on its real label_lips[10,1] cut rim (p=%s, dist=%.3f)" % [str(snap_ship_p), snap_d])

	fx.release()
	world.queue_free()
	await process_frame
	await process_frame


func _verify_stations() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "shake": 0.0})

	for row in [["sunward", "death_sunward_core"], ["hullbreakers", "death_hullbreaker_core"]]:
		var fac: String = row[0]
		var want: String = row[1]
		var station := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(24.0, 10.0, 24.0)
		var geo := ArrayMesh.new()
		geo.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
		geo.surface_set_material(0, StandardMaterial3D.new())
		station.mesh = geo
		world.add_child(station)
		fx.station_fall(station, fac)
		fx.step(0.05)
		await process_frame
		var found := false
		for child in fx.get_children():
			if child is MeshInstance3D and str(child.get_meta("death_vfx_asset", "")) == want:
				found = true
				break
		_check(found, "station_fall %s triggers canonical %s" % [fac, want])
		for _k in 40:
			fx.step(1.0 / 30.0)
		station.queue_free()
		await process_frame

	fx.release()
	world.queue_free()
	await process_frame
	await process_frame


func _run() -> void:
	print("=== Death VFX 3562 Stage 2 Wiring Check ===")
	_verify_manifest_and_atlases()

	var orphans_before := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))

	# Exercise both Chorus cards with ACES, then restore AgX for the full matrix.
	var env := Environment.new()
	LOOK.apply(env, null, null, {"tonemap": "aces"})
	var aces := await _run_faction_death("chorus", "high")
	for asset in ["death_chorus_rupture", "death_chorus_ichor"]:
		_check(int(aces["vfx_assets"].get(asset, 0)) > 0 and aces["atlas_binding_errors"].is_empty(),
			"ACES %s uses the organic shader with a single RGB gain" % asset)
	LOOK.apply(env, null, null, {"tonemap": "agx"})

	# 1. All 6 factions under default high quality.
	var expected_by_faction := {
		"sunward": ["death_sunward_core"],
		"hullbreakers": ["death_hullbreaker_core"],
		"eclipse": ["death_eclipse_void"],
		"glasswrights": ["death_glasswright_shatter"],
		"chorus": ["death_chorus_rupture", "death_chorus_ichor"],
		"meridian": ["death_meridian_arc_blast"],
	}
	for fac in expected_by_faction:
		var res := await _run_faction_death(fac, "high", false, "three")
		_check_seam_blasts(fac, "high", res)
		var vfx: Dictionary = res["vfx_assets"]
		for want_asset in expected_by_faction[fac]:
			_check(int(vfx.get(want_asset, 0)) >= 1,
				"%s high: triggers Stage 2 %s (count=%d)" % [fac, want_asset, int(vfx.get(want_asset, 0))])
		_check((res["legacy_draws"] as Array).is_empty(),
			"%s high: zero duplicate legacy stub draws (%s)" % [fac, str(res["legacy_draws"])])
		_check((res["atlas_binding_errors"] as Array).is_empty(),
			"%s high: all Stage 2 shader bindings valid (%s)" % [fac, str(res["atlas_binding_errors"])])
		if fac == "chorus":
			_check((res["chorus_vents"] as Dictionary).size() >= 2 and int(res["chorus_gas_count"]) == 0,
				"chorus high: twin-vent frozen bile spray fires both vents (%d) with zero gas cards (%d)" % [
					(res["chorus_vents"] as Dictionary).size(), int(res["chorus_gas_count"])])
		if fac == "sunward":
			var bseams: Dictionary = res["sunward_break_seams"]
			_check(bseams.has(0) and bseams.has(1),
				"voidsworn multi-seam (three): break blasts anchored on EVERY active seam (seams=%s)" % str(bseams.keys()))
			_check(int(res["sunward_secondary_count"]) >= 1 and int(res["sunward_off_seam_count"]) == 0
				and int(res["sunward_hazy_secondaries"]) == 0,
				"voidsworn multi-seam (three): crisp seam-anchored secondaries (%d) with zero off-seam (%d) or hazy puffs (%d)" % [
					int(res["sunward_secondary_count"]), int(res["sunward_off_seam_count"]), int(res["sunward_hazy_secondaries"])])

	# 1b. A joint that holds through the split still goes off when it lets go, for a faction that never did before 4135.
	var hull_late := await _run_faction_death("hullbreakers", "high", false, "late", [-4.0, 4.0], 4.5)
	_check_seam_blasts("hullbreakers", "late snap", hull_late)
	_check((hull_late["seam_cards"] as Array).size() == 1 and str(hull_late["seam_cards"][0]["role"]) == "seam_snap_blast",
		"hullbreakers late: the held joint's blast waits for its snap (%s)" % str(hull_late["seam_cards"]))

	# 2. Sunward late breakup: seam 0 opens at split, seam 1 opens at late snap (both get seam-anchored blasts!).
	var sun_late := await _run_faction_death("sunward", "high", false, "late", [-4.0, 4.0], 4.5)
	var late_seams: Dictionary = sun_late["sunward_break_seams"]
	_check(late_seams.has(0) and late_seams.has(1),
		"voidsworn multi-seam (late): both initial seam and late snap seam receive seam-anchored blasts (%s)" % str(late_seams.keys()))
	_check((sun_late["legacy_draws"] as Array).is_empty() and int(sun_late["sunward_off_seam_count"]) == 0,
		"voidsworn multi-seam (late): zero legacy stubs and zero off-seam blasts")

	# 3. Stations (voidsworn + corsair).
	await _verify_stations()

	# 4. Deterministic RULEBOOK 6.2 flash-budget saturation (3 slots filled -> soft fallback on all Stage 2 emitters).
	await _verify_flash_budget_saturation()

	# 5. Deterministic Meridian split single-booking (High=1 slot/1 area, Low=0 slots/0 areas) via live _core_flash.
	await _verify_meridian_split_single_booking()

	# 6. Deterministic RULEBOOK 6.2 bright-window overlap accounting at t + 0.25s across Meridian + Sunward emitters.
	await _verify_flash_window_overlap_accounting()

	# 7. Deterministic behind-the-camera flash guard at cam 26 / 1080p (0 slots spent, visible 160 px flash stays bright).
	await _verify_behind_camera_no_slot_spend()

	# 8. Deterministic primary Sunward split flash_at_capped area gate (cam 170 uncounted + 0.66 s overlap + refusal).
	await _verify_sunward_primary_split_area_gate()

	# 9. Deterministic labelled & non-adjacent Sunward seam-piece / cut-rim resolution.
	await _verify_labelled_non_adjacent_seams()

	# 9. Quality == "low" and reduce_flashing == true across all 6 factions.
	for fac in expected_by_faction:
		var low_res := await _run_faction_death(fac, "low", false, "three" if fac == "sunward" else "", [-4.0, 4.0], 3.2)
		var low_vfx: Dictionary = low_res["vfx_assets"]
		for want_asset in expected_by_faction[fac]:
			_check(int(low_vfx.get(want_asset, 0)) >= 1,
				"%s quality=low: triggers %s cleanly" % [fac, want_asset])
		_check((low_res["legacy_draws"] as Array).is_empty(),
			"%s quality=low: zero duplicate legacy stub draws (%s)" % [fac, str(low_res["legacy_draws"])])
		if fac == "chorus":
			_check((low_res["chorus_vents"] as Dictionary).size() == 1,
				"chorus quality=low: caps twin-vent ichor to 1 lightweight vent (%d)" % (low_res["chorus_vents"] as Dictionary).size())
		if fac == "sunward":
			_check(int(low_res["sunward_secondary_count"]) <= 2,
				"voidsworn quality=low: caps late secondaries <= 2 (%d)" % int(low_res["sunward_secondary_count"]))

		var calm_res := await _run_faction_death(fac, "high", true, "three" if fac == "sunward" else "", [-4.0, 4.0], 3.2)
		var calm_vfx: Dictionary = calm_res["vfx_assets"]
		for want_asset in expected_by_faction[fac]:
			_check(int(calm_vfx.get(want_asset, 0)) >= 1,
				"%s reduce_flashing: triggers %s cleanly" % [fac, want_asset])
		_check(int(calm_res["calm_violations"]) == 0 and (calm_res["legacy_draws"] as Array).is_empty(),
			"%s reduce_flashing: dampens peak intensity cleanly (violations=%d, legacy=%s)" % [
				fac, int(calm_res["calm_violations"]), str(calm_res["legacy_draws"])])

	FX.clear_static()
	await process_frame
	await process_frame
	var orphans_after := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	_check(orphans_after <= orphans_before,
		"zero leaked orphan nodes after teardown (before=%d, after=%d)" % [orphans_before, orphans_after])

	OS.remove_logger(sink)
	_check(sink.errors.is_empty(), "zero script/engine errors during full Stage 2 wiring suite (%s)" % str(sink.errors))

	print("DEATH_VFX_3562_WIRING failures=%d" % failures)
	quit(1 if failures > 0 else 0)
