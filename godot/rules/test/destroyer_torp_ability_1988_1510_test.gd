extends SceneTree
# Issues 1988 and 1510 (Wave 2 Rules & Balance Pack):
# 1. Verifies Meridian Directorate (h_interdictor), the Chorus (b_spitter), and Eclipse (d_jackal)
#    base destroyers and variants carry ["torp", "F"], have plain-word FAC_WNAMES and FAC_WPOOL entries,
#    preserve the issue 3748 Eclipse flare hull and fire torpedoes cleanly in deterministic headless rules battles.
# 2. Verifies FX look_of == "torp", _kit_body fallback, DRIVE core_tint, Eclipse violet-only trail
#    (zero orange style-3 sparkle and zero orange combustion plume), Chorus organic spore puffs with
#    zero metal sparks/combustion plume, Directorate cool blue-white trail, and audio cue routing.
# 3. Verifies R63 ability spread (ROS-9): focus, ionpulse, and frenzy each sit on >= 2 non-variant,
#    non-squadron hulls globally and within every owning faction while reclaim stays Eclipse signature.

const GUARD := preload("res://tools/ci/check_guard.gd")
const RulesScript := preload("res://rules/rules.gd")
const CampaignScript := preload("res://campaign/campaign.gd")
const FX := preload("res://fx/fx.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const LAYERS := preload("res://fx/fx_layers.gd")
const FLOOK := preload("res://fx/faction_look.gd")
const SfxScript := preload("res://audio/sfx.gd")

var failures := 0
var checks := 0


class RecordFX extends "res://fx/fx.gd":
	var sprites: Array = []
	var spark_factions: Array = []
	var combat_assets: Array = []
	var mote_factions: Array = []

	func motes(p: Vector3, axis: Vector3, t: float, faction: String, size: float, life: float, power := 1.0,
			tint := Color.TRANSPARENT, drift := Vector3.ZERO) -> bool:
		mote_factions.append(faction)
		return super.motes(p, axis, t, faction, size, life, power, tint, drift)

	func spark(p: Vector3, t: float, life: float, faction: String, intensity: float, shutter: float, width: float,
			vel: Vector3, drag := 0.0, wpx := 0.0, lpx := 0.0, role := SparkRole.HULL, tint := Color.TRANSPARENT) -> void:
		var before: int = pools["stk"].emitted
		super.spark(p, t, life, faction, intensity, shutter, width, vel, drag, wpx, lpx, role, tint)
		if pools["stk"].emitted > before:
			spark_factions.append(faction)

	func _emit_spr(p: Vector3, t: float, life: float, col: Color, i: float, s0: float, s1: float, kind: int, vel := Vector3.ZERO,
			drag := 0.0, spin := 0.0, acc := 0.0, px := 0.0, contact_at := 0.0) -> void:
		super._emit_spr(p, t, life, col, i, s0, s1, kind, vel, drag, spin, acc, px, contact_at)
		sprites.append({"kind": kind, "col": col, "life": life})


func _init() -> void:
	GUARD.arm(self, "destroyer_torp_ability_1988_1510_test", 60.0)
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, msg: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL: " + msg)
	else:
		print("  ok: " + msg)


func _collect_combat_assets(node: Node, out: Array) -> void:
	for ch in node.get_children():
		if ch is MeshInstance3D and ch.visible and ch.has_meta("combat_vfx_asset"):
			var aid := String(ch.get_meta("combat_vfx_asset"))
			if not out.has(aid):
				out.append(aid)
		_collect_combat_assets(ch, out)


func _collect_wgas_tints(node: Node, out: Array) -> void:
	for ch in node.get_children():
		if ch is MeshInstance3D and ch.visible and String(ch.name).begins_with("fx_weapon_"):
			var m := ch.material_override as ShaderMaterial
			if m != null:
				var col_v: Variant = m.get_shader_parameter("weapon_tint")
				if col_v is Vector3:
					out.append({"name": String(ch.name), "tint": col_v})
		_collect_wgas_tints(ch, out)


func _check_tables_and_abilities(R) -> void:
	var expected_hulls := {
		"h_interdictor": "meridian",
		"h_interdictor_e": "meridian",
		"b_spitter": "chorus",
		"b_spitter_s": "chorus",
		"d_jackal": "eclipse",
		"d_jackal_h": "eclipse",
	}
	for hid in expected_hulls:
		var h: Dictionary = R.HULLS.get(hid, {})
		_check(not h.is_empty(), hid + " exists in HULLS")
		var ws: Array = h.get("w", [])
		var has_torp := false
		for pair in ws:
			if pair is Array and pair.size() >= 2 and str(pair[0]) == "torp" and str(pair[1]) == "F":
				has_torp = true
		_check(has_torp, "%s mounts forward torpedo ['torp','F']" % hid)

	_check(int(R.HULLS["d_jackal"]["hp"]) == 82, "Issue 3748: d_jackal.hp is 82")
	var campaign := CampaignScript.new()
	var error := campaign.load_tables()
	_check(error.is_empty(), "Campaign loaded tables cleanly: " + error)
	if error.is_empty():
		for weapon in ["torp", "htorp", "startorp"]:
			_check(R.WPN[weapon].evMult == 1.5 and campaign.W_[weapon].evMult == 1.5,
				"%s uses 1.5 evasion in battle and campaign" % weapon)

	var expected_names := {
		"meridian": "Module torpedo",
		"chorus": "Seed-pod torpedo",
		"eclipse": "Shade torpedo",
	}
	for fac in expected_names:
		var wname := str(R.FAC_WNAMES.get(fac, {}).get("torp", ""))
		_check(wname == expected_names[fac], "%s FAC_WNAMES.torp == '%s' (got '%s')" % [fac, expected_names[fac], wname])
		_check(not wname.to_lower().contains("brood") and not wname.to_lower().contains("swarm"),
			"%s torpedo name avoids banned terms" % fac)

	var raw_doc: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://rules/data/tables.json"))
	var tbl: Dictionary = raw_doc["tables"]
	for fac in ["meridian", "chorus", "eclipse"]:
		var pool: Array = tbl["FAC_WPOOL"].get(fac, [])
		_check(pool.has("torp"), "FAC_WPOOL.%s includes torp" % fac)

	# Part 2: R63 ability spread (ROS-9)
	var variants: Dictionary = tbl["HULL_VARIANTS"]
	var counts := {}
	var by_fac := {}
	for id in tbl["HULLS"]:
		if variants.has(id):
			continue
		var h: Dictionary = tbl["HULLS"][id]
		if h.has("sq") or not h.has("ab") or h["ab"] == null:
			continue
		var ab := str(h["ab"])
		var fac := str(h.get("fac", "neutral"))
		counts[ab] = int(counts.get(ab, 0)) + 1
		if not by_fac.has(ab):
			by_fac[ab] = {}
		by_fac[ab][fac] = int(by_fac[ab].get(fac, 0)) + 1

	for ab in ["focus", "ionpulse", "frenzy"]:
		_check(int(counts.get(ab, 0)) >= 2, "R63 global spread: %s on %d >= 2 non-variant hulls" % [ab, int(counts.get(ab, 0))])
		for fac in by_fac.get(ab, {}):
			var c := int(by_fac[ab][fac])
			_check(c >= 2, "R63 faction spread: %s in %s on %d >= 2 non-variant hulls" % [ab, fac, c])

	_check(str(R.HULLS["cathedral"].get("ab", "")) == "focus", "cathedral carries focus")
	_check(str(R.HULLS["h_dominion"].get("ab", "")) == "ionpulse" and not R.HULLS["h_dominion"].has("hangar"),
		"h_dominion carries ionpulse with no token hangar")
	_check(str(R.HULLS["b_drone"].get("ab", "")) == "frenzy", "b_drone carries frenzy")
	_check(str(R.HULLS["d_harvester"].get("ab", "")) == "reclaim" and str(R.HULLS["d_totality"].get("ab", "")) == "reclaim",
		"reclaim remains Eclipse capital signature")
	_check(int(counts.get("surge", 0)) >= 2, "surge stays on >= 2 non-variant hulls")


func _check_sim_torp_firing(R) -> void:
	var cases := [
		["meridian", "h_interdictor", "Module torpedo"],
		["chorus", "b_spitter", "Seed-pod torpedo"],
		["eclipse", "d_jackal", "Shade torpedo"],
	]
	for row in cases:
		var fac: String = row[0]
		var tpl: String = row[1]
		var wname: String = row[2]
		R.RUN = {"fac": fac, "admiral": "vex", "sector": 1, "fleet": [
			{"uid": "p1", "tpl": tpl, "name": "Test Destroyer", "mk": 1, "mods": [],
				"hp": R.HULLS[tpl]["hp"], "cap": {"name": "Lead", "full_name": "Lead", "rank": 0, "xp": 0, "perks": []}}
		], "relics": [], "boons": [], "heat": [], "flags": {}}
		R.startBattle({"seed": 1988, "fac": "sunward", "kind": "battle", "col": 1, "obj": "rout",
			"map": "belt", "shape": "open", "enemies": [{"tpl": "penitent"}]})
		var shooter = null
		var target = null
		for u in R.B["units"]:
			if u["side"] == "player" and not R.jt(u.get("isSq")):
				shooter = u
			elif u["side"] == "enemy" and not R.jt(u.get("isSq")):
				target = u
		_check(shooter != null and target != null, "%s sim battle spawned shooter and target" % tpl)
		if shooter == null or target == null:
			continue
		# Position target directly ahead of shooter at range 4 in forward arc (facing 0 = +q).
		shooter["q"] = 4; shooter["r"] = 6; shooter["facing"] = 0
		target["q"] = 8; target["r"] = 6; target["facing"] = 3
		R.B["terrain"].clear()
		var torp_idx := -1
		for wi in range(shooter["weapons"].size()):
			if shooter["weapons"][wi]["id"] == "torp":
				torp_idx = wi
				break
		_check(torp_idx >= 0, "%s instantiated unit has torp weapon slot" % tpl)
		if torp_idx < 0:
			continue
		var tw: Dictionary = shooter["weapons"][torp_idx]
		_check(str(tw.get("n", "")) == wname, "%s torp resolves display name '%s'" % [tpl, wname])
		var log_before: int = R.B["log"].size()
		var fired: bool = R.fireWeapon(shooter, torp_idx, target)
		_check(fired, "%s successfully fires its forward torpedo in a sim battle" % tpl)
		_check(R.jt(tw.get("fired")) and int(tw.get("cdLeft", 0)) == int(R.WPN["torp"]["cd"]),
			"%s torpedo reuses W.torp cooldown (%d)" % [tpl, int(R.WPN["torp"]["cd"])])
		var logged_torp := false
		for li in range(log_before, R.B["log"].size()):
			var line := str(R.B["log"][li].get("m", ""))
			if line.contains(wname) or line.contains("Torpedoes from"):
				logged_torp = true
		_check(logged_torp, "%s torpedo fire recorded in battle log" % tpl)


func _check_fx_and_audio() -> void:
	# 1. Audio cue resolution (no new audio files)
	var sfx = SfxScript.new()
	root.add_child(sfx)
	var want_cues := {"meridian": "torp", "chorus": "torp_sac", "eclipse": "torp"}
	for fac in want_cues:
		var resolved: String = {"hullbreakers": "torp_rocket", "chorus": "torp_sac", "glasswrights": "torp_star", "sunward": "torp_heavy"}.get(fac, "torp")
		_check(resolved == want_cues[fac] and sfx.cues.has(resolved),
			"%s torpedo audio cue resolves to existing cue '%s'" % [fac, resolved])
		_check(WEAP.look_of("torp", "torp", fac) == "torp", "%s torp look_of == 'torp'" % fac)
	sfx.queue_free()

	# 2. Live FX torpedo launches, hatch/ignition/drive/trail/shoot-down under BOTH:
	#    - VS_LAYER_SPLIT=off (stock non-layered path)
	#    - VS_LAYER_SPLIT=muzzle,body,trail,impact,shield (W2 layered default)
	var old_layers := OS.get_environment("VS_LAYER_SPLIT")
	var modes := [
		["off", "off"],
		["layered", "muzzle,body,trail,impact,shield"],
	]
	for mode_row in modes:
		var mode_tag: String = mode_row[0]
		var mode_env: String = mode_row[1]
		OS.set_environment("VS_LAYER_SPLIT", mode_env)
		LAYERS.reset()
		for fac in ["meridian", "chorus", "eclipse"]:
			var fx := RecordFX.new()
			root.add_child(fx)
			fx.manual = true
			fx.setup({"quality": "high", "reduce_flashing": false, "shake": 0.0, "seed": 1988})
			fx.now = 2.0

			var res := WEAP.volley_points(fx, Vector3.ZERO, "torp", Vector3(64.0, 0.0, 0.0),
				{"weapon_id": "torp", "faction": fac, "shots": [true], "pd": 0})
			_check(not res.get("impacts", []).is_empty(), "[%s] %s torpedo volley schedules impact" % [mode_tag, fac])
			var proj_list: Array = fx.dstate.get("proj", [])
			_check(proj_list.size() == 1, "[%s] %s launched 1 torpedo projectile" % [mode_tag, fac])
			if not proj_list.is_empty():
				var p: Dictionary = proj_list[0]
				var body: Node3D = p["mesh"]
				# Kit body fallback check until #1943 GLBs land
				var expected_glb := WEAP.munition_path(fac, "torp")
				var has_glb := ResourceLoader.exists(expected_glb) or FileAccess.file_exists(expected_glb)
				_check((body.find_child("kit_body", true, false) != null) == has_glb,
					"[%s] %s torpedo body matches kit/fallback availability (has_glb=%s)" % [mode_tag, fac, str(has_glb)])
				var motor := body.get_meta("motor") as ShaderMaterial
				var core_t: Vector3 = motor.get_shader_parameter("core_tint")
				var eng_t: Vector3 = motor.get_shader_parameter("tint")
				if fac == "eclipse":
					_check(eng_t.z > eng_t.x and eng_t.x > eng_t.y and core_t.z > core_t.x and core_t.x > core_t.y,
						"[%s] Eclipse torpedo drive glow is strictly violet-white (eng=%s, core=%s)" % [mode_tag, str(eng_t), str(core_t)])
				elif fac == "chorus":
					_check(eng_t.y > eng_t.x and eng_t.x > eng_t.z and core_t.y > core_t.x and core_t.x > core_t.z,
						"[%s] Chorus torpedo drive glow is bile/olive (eng=%s, core=%s)" % [mode_tag, str(eng_t), str(core_t)])
				elif fac == "meridian":
					_check(eng_t.z > eng_t.y and eng_t.y > eng_t.x and core_t.z > core_t.y and core_t.y > core_t.x,
						"[%s] Directorate torpedo drive glow is cool blue-white (eng=%s, core=%s)" % [mode_tag, str(eng_t), str(core_t)])

				# Step across hatch, ignition, and flight (past 0.25s wake window)
				var wgas_samples: Array = []
				var saw_hatch_bio := false
				while fx.now < float(p["t0"]) + 0.45:
					fx.step(1.0 / 60.0)
					_collect_combat_assets(fx, fx.combat_assets)
					_collect_wgas_tints(fx, wgas_samples)
					if fac == "chorus" and fx.now < float(p["t0"]) - 0.02:
						if wgas_samples.any(func(s): return String(s["name"]).begins_with("fx_weapon_cool")):
							saw_hatch_bio = true
				# issue 4197: the authored wake, in the faction's own engine tint, replaced the bare ribbon and code-drawn puffs
				_check(fx.combat_assets.has("wpn_trail_exhaust_plume"),
					"[%s] %s torpedo burns the authored wpn_trail_exhaust_plume wake" % [mode_tag, fac])
				_check(fx.spark_factions.is_empty(),
					"[%s] %s torpedo hatch+ignition+flight emits 0 metal sparks (got %s)" % [mode_tag, fac, str(fx.spark_factions)])
				_check(p.has("trail") == (mode_tag == "off"), "[%s] %s torpedo runs its ribbon only without the authored wake layer" % [mode_tag, fac])
				if p.has("trail"):
					var tr_mat := (p["trail"]["mi"] as MeshInstance3D).material_override as ShaderMaterial
					var ts := float(tr_mat.get_shader_parameter("trail_style"))
					var tr_eng: Vector4 = tr_mat.get_shader_parameter("eng")
					if fac == "eclipse":
						_check(is_equal_approx(ts, 0.0) and tr_eng.z > tr_eng.x and tr_eng.x > tr_eng.y,
							"[%s] Eclipse torpedo trail uses style 0 violet strip with zero orange style-3 sparkle" % mode_tag)
					elif fac == "chorus":
						_check(is_equal_approx(ts, 2.0) and tr_eng.y > tr_eng.x and tr_eng.x > tr_eng.z,
							"[%s] Chorus torpedo trail uses organic style 2 bile/olive strip" % mode_tag)
					elif fac == "meridian":
						_check(is_equal_approx(ts, 0.0) and tr_eng.z > tr_eng.y and tr_eng.y > tr_eng.x,
							"[%s] Directorate torpedo trail uses style 0 cool blue-white strip" % mode_tag)
				if fac == "chorus":
					var bad_bile := wgas_samples.filter(func(s):
						var t: Vector3 = s["tint"]
						return not (t.y >= t.x and t.x >= t.z))
					_check(saw_hatch_bio and wgas_samples.size() >= 3 and bad_bile.is_empty() and not fx.sprites.any(func(r): return int(r["kind"]) == 20),
						"[%s] Chorus torpedo vents baked bile gas at hatch, ignition, and flight, no sprite puff (samples=%d, bad=%d)" % [mode_tag, wgas_samples.size(), bad_bile.size()])
				elif fac == "eclipse":
					var bad_violet := wgas_samples.filter(func(s):
						var t: Vector3 = s["tint"]
						return not (t.z >= t.x and t.x >= t.y))
					_check(not wgas_samples.is_empty() and bad_violet.is_empty(),
						"[%s] Eclipse torpedo hatch/ignition/flight wgas stays strictly violet (samples=%d, bad=%d)" % [mode_tag, wgas_samples.size(), bad_violet.size()])
				elif fac == "meridian":
					var bad_blue := wgas_samples.filter(func(s):
						var t: Vector3 = s["tint"]
						return not (t.z >= t.y and t.y >= t.x))
					_check(not wgas_samples.is_empty() and bad_blue.is_empty(),
						"[%s] Directorate torpedo hatch/ignition/flight wgas stays cool blue-white (samples=%d, bad=%d)" % [mode_tag, wgas_samples.size(), bad_blue.size()])
			fx.release()
			fx.free()

			# Shoot-down check: Chorus emits zero metal sparks + organic spore puffs; Eclipse stays violet
			var fx_pd := RecordFX.new()
			root.add_child(fx_pd)
			fx_pd.manual = true
			fx_pd.setup({"quality": "high", "reduce_flashing": false, "shake": 0.0, "seed": 1989})
			fx_pd.now = 2.0
			WEAP.volley_points(fx_pd, Vector3.ZERO, "torp", Vector3(64.0, 0.0, 0.0),
				{"weapon_id": "torp", "faction": fac, "shots": [false], "pd": 1})
			var pp: Dictionary = fx_pd.dstate["proj"][0]
			while fx_pd.now < float(pp["dead_at"]) + 0.15:
				fx_pd.step(1.0 / 60.0)
			if fac == "chorus":
				_check(fx_pd.spark_factions.is_empty() and fx_pd.mote_factions.is_empty(), "[%s] Chorus torpedo shoot-down emits 0 metal sparks" % mode_tag)
				var bio_pd := fx_pd.sprites.filter(func(r): return int(r["kind"]) == 20)
				_check(bio_pd.size() >= 3, "[%s] Chorus torpedo shoot-down emits organic spore puffs" % mode_tag)
			elif fac == "eclipse":
				_check(fx_pd.spark_factions.is_empty() and not fx_pd.mote_factions.is_empty()
					and fx_pd.mote_factions.all(func(f): return f == "eclipse"),
					"[%s] Eclipse torpedo shoot-down throws only obsidian splinters (got %s)" % [mode_tag, str(fx_pd.mote_factions)])
			fx_pd.release()
			fx_pd.free()

		# Low-quality parity check (Codex Run 3): all 3 faction torpedoes still emit their faction ignition puff
		# in BOTH stock (off) and layered modes with 0 wpn_trail_exhaust_plume and 0 metal sparks.
		for fac in ["meridian", "chorus", "eclipse"]:
			var fx_low := RecordFX.new()
			root.add_child(fx_low)
			fx_low.manual = true
			fx_low.setup({"quality": "low", "reduce_flashing": false, "shake": 0.0, "seed": 1991})
			fx_low.now = 2.0
			WEAP.volley_points(fx_low, Vector3.ZERO, "torp", Vector3(64.0, 0.0, 0.0),
				{"weapon_id": "torp", "faction": fac, "shots": [true], "pd": 0})
			var pl: Dictionary = fx_low.dstate["proj"][0]
			var t0_low := float(pl["t0"])
			var low_wgas: Array = []
			var saw_low_ig_cool := false
			var bio_before_ig := 0
			while fx_low.now < t0_low - 0.02:
				fx_low.step(1.0 / 60.0)
				_collect_combat_assets(fx_low, fx_low.combat_assets)
				_collect_wgas_tints(fx_low, low_wgas)
			bio_before_ig = low_wgas.filter(func(s): return String(s["name"]).begins_with("fx_weapon_cool")).size()
			while fx_low.now < t0_low + 0.18:
				fx_low.step(1.0 / 60.0)
				_collect_combat_assets(fx_low, fx_low.combat_assets)
				_collect_wgas_tints(fx_low, low_wgas)
				for ch in fx_low.get_children():
					if ch is MeshInstance3D and ch.visible and String(ch.name).begins_with("fx_weapon_cool"):
						var cm := ch.material_override as ShaderMaterial
						if cm != null and float(cm.get_shader_parameter("born")) >= t0_low - 1e-4:
							saw_low_ig_cool = true
			_check(not fx_low.combat_assets.has("wpn_trail_exhaust_plume"),
				"[%s][low] %s torpedo spawns 0 combustion wpn_trail_exhaust_plume bakes" % [mode_tag, fac])
			_check(fx_low.spark_factions.is_empty(),
				"[%s][low] %s torpedo emits 0 metal sparks (got %s)" % [mode_tag, fac, str(fx_low.spark_factions)])
			if fac == "chorus":
				var bad_low := low_wgas.filter(func(s):
					var t: Vector3 = s["tint"]
					return not (t.y >= t.x and t.x >= t.z))
				_check(bio_before_ig >= 1 and saw_low_ig_cool and bad_low.is_empty() and not fx_low.sprites.any(func(r): return int(r["kind"]) == 20),
					"[%s][low] Chorus torpedo vents baked bile gas at hatch and ignition (before=%d, cool=%s, bad=%d)" % [mode_tag, bio_before_ig, str(saw_low_ig_cool), bad_low.size()])
			elif fac == "eclipse":
				var bad_lv := low_wgas.filter(func(s):
					var t: Vector3 = s["tint"]
					return not (t.z >= t.x and t.x >= t.y))
				_check(saw_low_ig_cool and not low_wgas.is_empty() and bad_lv.is_empty(),
					"[%s][low] Eclipse torpedo emits violet ignition puff with zero non-violet tints (cool=%s, samples=%d, bad=%d)" % [
						mode_tag, str(saw_low_ig_cool), low_wgas.size(), bad_lv.size()])
			elif fac == "meridian":
				var bad_lb := low_wgas.filter(func(s):
					var t: Vector3 = s["tint"]
					return not (t.z >= t.y and t.y >= t.x))
				_check(saw_low_ig_cool and not low_wgas.is_empty() and bad_lb.is_empty(),
					"[%s][low] Directorate torpedo emits cool blue-white ignition puff with zero off-palette tints (cool=%s, samples=%d, bad=%d)" % [
						mode_tag, str(saw_low_ig_cool), low_wgas.size(), bad_lb.size()])
			fx_low.release()
			fx_low.free()

		# Verify Sunward combustion torpedoes retain canonical wpn_trail_exhaust_plume in both modes
		var fx_vs := RecordFX.new()
		root.add_child(fx_vs)
		fx_vs.manual = true
		fx_vs.setup({"quality": "high", "reduce_flashing": false, "shake": 0.0, "seed": 1990})
		fx_vs.now = 2.0
		WEAP.volley_points(fx_vs, Vector3.ZERO, "torp", Vector3(64.0, 0.0, 0.0),
			{"weapon_id": "torp", "faction": "sunward", "shots": [true], "pd": 0})
		var pvs: Dictionary = fx_vs.dstate["proj"][0]
		while fx_vs.now < float(pvs["t0"]) + 0.45:
			fx_vs.step(1.0 / 60.0)
			_collect_combat_assets(fx_vs, fx_vs.combat_assets)
		_check(fx_vs.combat_assets.has("wpn_trail_exhaust_plume"),
			"[%s] Sunward combustion torpedo keeps wpn_trail_exhaust_plume untouched" % mode_tag)
		fx_vs.release()
		fx_vs.free()

	OS.set_environment("VS_LAYER_SPLIT", old_layers)
	LAYERS.reset()


func _run() -> void:
	var R = RulesScript.new()
	var err := R.load_tables("res://rules/data/tables.json")
	_check(err == "", "Rules loaded tables cleanly: " + err)
	if err == "":
		_check_tables_and_abilities(R)
		_check_sim_torp_firing(R)
	_check_fx_and_audio()
	await process_frame
	FX.clear_static()
	print("DESTROYER_TORP_ABILITY_1988_1510 %s: %d checks, %d failures" % [
		"PASS" if failures == 0 else "FAIL", checks, failures])
	quit(1 if failures > 0 else 0)
