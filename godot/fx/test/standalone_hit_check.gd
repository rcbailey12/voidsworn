extends SceneTree
## Issue 1974: standalone battle hits use the same shield and hull reactions as volleys.

const PICS := preload("res://tools/ci/fx_pictures.gd")
const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const FLOOK := preload("res://fx/faction_look.gd")
const LAYERS := preload("res://fx/fx_layers.gd")
const BOOK := preload("res://fx/layers/book.gd")
const SV := preload("res://render/ship_view.gd")
const Weight := preload("res://fx/weapon_weight.gd")
const MATERIAL_CUES := {"glasswrights": "hit_glass", "chorus": "hit_wet", "eclipse": "hit_obsidian"}

var failures := 0

class BattleFixture extends "res://scenes/battle/battle.gd":
	var generic_pops := 0

	func _ready() -> void:
		set_process(false)

	func _flash(_p: Vector3, _size: float, _col: Color, _dur := 0.35, _delay := 0.0, _light := true) -> void:
		generic_pops += 1

	func _float(_id, _text: String, _col: Color, _dy := 0.0) -> void:
		pass

	func _tip_completed(_e: Dictionary) -> void:
		pass

class RecordingSfx extends "res://audio/sfx.gd":
	var played: Array = []
	var impact_weapons: Array[String] = []

	func impact(fam: String, target_fac: String, pos, tier: Weight.Severity, sched: Callable, shooter := "", wid := "", shield_only := false, left := -1.0) -> void:
		impact_weapons.append(wid)
		super.impact(fam, target_fac, pos, tier, sched, shooter, wid, shield_only, left)

	func play(name: String, o := {}) -> void:
		played.append([name, str(o.get("variant", "")), float(o.get("weight", 0.0))])


func _init() -> void:
	GUARD.arm(self, "standalone_hit_check")
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)


func _run() -> void:
	for faction in ["glasswrights", "chorus", "eclipse"]:
		await _check_faction(faction)
	print("standalone_hit_check: %d failures" % failures)
	quit(1 if failures else 0)


func _check_faction(faction: String) -> void:
	var battle := BattleFixture.new()
	root.add_child(battle)
	battle.user_speed = 0.01
	var sfx := RecordingSfx.new()
	sfx.silent = true
	battle.sfx = sfx
	battle.add_child(sfx)
	var fx := FX.new()
	battle.gfx = fx
	battle.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "low"})
	fx.dstate["hit_logging"] = true
	var sv := SV.new()
	battle.add_child(sv)
	sv.set_process(false)
	var mesh := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(24, 4, 6)
	mesh.mesh = box
	sv.add_child(mesh)
	fx.add_ship("target", sv, {"faction": faction, "cls": "Cruiser", "size": 1.0, "meshes": [mesh]})
	var ship := fx.ship("target")
	battle.views["target"] = sv
	battle.VU["target"] = {"fac": faction}
	battle.disp["target"] = {"hp": 40.0, "sh": [8.0, 8.0, 8.0, 8.0]}

	var hit := {"t": "hit", "unit": null, "target": "target", "quad": 1, "section": "mid",
		"shield": 3.0, "hull": 0.0, "crit": true, "regenLock": true}
	await battle._play_batch({"events": [hit], "view": {}})
	fx.step(0.02)
	var reactions: Array = fx.dstate.get("hit_log", [])
	_check(reactions.any(func(note): return note.what == "ripple" and note.fam == "shield")
		and battle.disp["target"]["sh"][1] == 5.0, faction + " shield ripples and takes the hit")
	_check(battle.generic_pops == 0 and PICS.named(fx, "fx_staged_flash") == null and ship._marks.is_empty(),
		faction + " shield block makes no hull pop")
	_check(ship._stutter_until < fx.now and ship._dip_peak == 0.0, faction + " shield blocks crit and ion reactions")
	var heavy_force := Weight.FALLBACK_FORCE * 1.50
	var shield_cue := ["shield", faction, heavy_force]
	# Heavy and the shield reference are in the same band today. Check the force passed to play,
	# since an omitted force (0.0) would otherwise produce the same band via the reference fallback.
	_check(sfx.impact_weapons == [""] and sfx.played == [shield_cue],
		faction + " no-id shield block plays only the shield cue with its heavy tier, not the reference fallback")

	await battle._play_batch({"events": [hit, {"t": "shield_down", "unit": "target", "quad": 1}], "view": {}})
	fx.step(0.02)
	_check(ship._stutter_until > fx.now and ship._dip_peak > 0.0, faction + " shield break lets the ion crit reaction through")
	_check(battle.generic_pops == 0 and PICS.named(fx, "fx_staged_flash") == null and ship._marks.is_empty(),
		faction + " shield break with zero hull damage makes no hull pop")

	var hull_hit := {"t": "hit", "unit": null, "target": "target", "quad": 1, "section": null,
		"shield": 0.0, "hull": 5.0, "crit": false, "float": false}
	await battle._play_batch({"events": [hull_hit], "view": {}})
	fx.step(0.02)
	var flash := PICS.named(fx, "fx_staged_flash") as MeshInstance3D
	var wet := not FX.DEATH.rupture_palette(ship).is_empty()
	_check(battle.generic_pops == 0 and (flash == null if wet else flash != null),
		faction + " hull impact uses the right contact path")
	if wet and LAYERS.on("debris"):
		var notes: Array = fx.dstate.get("hit_log", [])
		_check(notes.any(func(row): return row.what == "drop"), "Chorus standalone reaches the debris layer")
	_check(not ship._marks.is_empty(), faction + " hull impact leaves a mark")
	if flash != null:
		var tint: Color = FLOOK.of(faction).damage_glow
		if faction == "chorus":
			tint = FLOOK.ichor(faction)
		var mat := flash.material_override as ShaderMaterial
		var actual: Vector3 = mat.get_shader_parameter("impact_tint")
		_check(actual.is_equal_approx(Vector3(tint.r, tint.g, tint.b)), faction + " hull flash carries its own tint")
	_check(battle.disp["target"]["hp"] == 35.0 and battle.music_hits == 3, faction + " hull damage and hit count still apply")
	var hull_cue: String = MATERIAL_CUES[faction]
	var expected_cues := [shield_cue, shield_cue, ["shield_break", faction, 0.0], [hull_cue, "", Weight.FALLBACK_FORCE]]
	_check(sfx.played == expected_cues, faction + " shield break keeps its cue and hull hit uses the target material")

	var marks_before: int = ship._marks.size()
	var notes_before := reactions.size()
	var stutter_before: float = ship._stutter_until
	var dip_before: float = ship._dip_start
	var no_damage := {"t": "hit", "unit": null, "target": "target", "quad": 1, "section": "mid",
		"shield": 0.0, "hull": 0.0, "crit": true, "float": false}
	await battle._play_batch({"events": [no_damage], "view": {}})
	fx.step(0.02)
	_check(ship._marks.size() == marks_before, faction + " zero-damage crit leaves no hull mark")
	_check(reactions.size() == notes_before and ship._stutter_until == stutter_before and ship._dip_start == dip_before,
		faction + " zero-damage crit makes no impact reaction")
	_check(sfx.played == expected_cues, faction + " zero-damage crit plays no impact cue")

	no_damage["crit"] = false
	no_damage["regenLock"] = true
	notes_before = reactions.size()
	await battle._play_batch({"events": [no_damage], "view": {}})
	fx.step(0.02)
	_check(ship._marks.size() == marks_before, faction + " zero-damage ion hit leaves no hull mark")
	var ion_reactions := reactions.slice(notes_before)
	_check(ion_reactions.size() == 1 and ion_reactions[0].what == "flash" and ion_reactions[0].fam == "lance",
		faction + " zero-damage ion hit makes only its flash")
	_check(ship._stutter_until == stutter_before and ship._dip_start == dip_before,
		faction + " zero-damage ion hit leaves drive and power alone")

	sfx.played.clear()
	sfx.impact_weapons.clear()
	var heavy_hit := hull_hit.merged({"crit": true}, true)
	var kill_hit := hull_hit.merged({"hull": 35.0, "killed": true}, true)
	var kill_force := Weight.FALLBACK_FORCE * 2.10
	await battle._play_batch({"events": [heavy_hit, kill_hit], "view": {}})
	_check(sfx.impact_weapons == ["", ""], faction + " no-id heavy and kill use the impact route")
	_check(sfx.played == [[hull_cue, "", heavy_force], [hull_cue, "", kill_force]],
		faction + " no-id heavy and kill keep their material and distinct 1.50 and 2.10 weights (got %s)" % [sfx.played])
	_check_kill_weight(battle, fx, sfx, hull_hit, faction)
	fx.release()
	battle.queue_free()
	await process_frame


func _check_kill_weight(battle: BattleFixture, fx, sfx: RecordingSfx, hull_hit: Dictionary, faction: String) -> void:
	var old_layers := OS.get_environment("VS_LAYER_SPLIT")
	OS.set_environment("VS_LAYER_SPLIT", "impact")
	LAYERS.reset()
	# A small stamped kill still takes the kill tier, and an ion look is not a weapon ID.
	battle._fatal_hit_stamps[2695] = true
	for hit in [hull_hit.merged({"killed": true, "regenLock": true}),
			hull_hit.merged({"weapon": "gauss", "hit_stamp": 2695})]:
		var wid := str(hit.get("weapon", ""))
		var label := "%s %s killing hit" % [faction, wid if not wid.is_empty() else "no-id ion"]
		sfx.played.clear()
		fx.dstate.erase("impact_layer_ctx")
		battle._standalone_hit_impact(hit, false)
		var context: Dictionary = fx.dstate.get("impact_layer_ctx", {})
		var sound := float(sfx.played[0][2]) if not sfx.played.is_empty() else 0.0
		_check(is_equal_approx(sound, Weight.hit(Weight.fire(wid), Weight.Severity.KILL)), label + " uses the kill sound weight")
		var picture := BOOK.size(fx, context.get("hd", {}))
		var expected := clampf(pow(sound / BOOK.REF, 0.3), 0.5, 2.4)
		_check(not context.is_empty() and is_equal_approx(picture, expected),
			"%s shares one weight for picture and sound (picture size %.3f, expected %.3f from sound weight %.3f)" % [label, picture, expected, sound])
	OS.set_environment("VS_LAYER_SPLIT", old_layers)
	LAYERS.reset()
