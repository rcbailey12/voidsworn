extends SceneTree
const PICS := preload("res://tools/ci/fx_pictures.gd")
const RUPTURE := preload("res://fx/layers/rupture.gd")

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const PLUME := preload("res://fx/fx_damage_plume.gd")
const DEATH := preload("res://fx/fx_death.gd")
const PILOT := preload("res://fx/layers/pilot.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const LOOK := preload("res://fx/faction_look.gd")
const LAYERS := preload("res://fx/fx_layers.gd")
const VIEW := preload("res://render/ship_view.gd")
const SHADERS := preload("res://fx/fx_shaders.gd")
const FACTIONS := ["sunward", "hullbreakers", "meridian", "eclipse", "chorus", "glasswrights"]

var failures := 0
var world: Node3D
var fx


func _init() -> void:
	GUARD.arm(self, "damage_plume_check")
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)


func _setup() -> void:
	world = Node3D.new()
	root.add_child(world)
	fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "death_story": "off", "shake": 0.0})
	fx.dstate["wreck_fate_force"] = "hulk"   # issue 4135: no battle here to anchor the hex, and this reads the late wreck


func _ship(faction: String):
	var body := Node3D.new()
	world.add_child(body)
	var core := Marker3D.new()
	core.name = "hp_core"
	body.add_child(core)
	var part := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(24, 5, 8)
	part.mesh = box
	body.add_child(part)
	fx.add_ship("T", body, {"faction": faction, "cls": "Battleship", "size": 1.0, "meshes": [part], "shielded": false})
	var s = fx.ship("T")
	for i in 3:
		s._anchors["a%d" % i] = {"p": Vector3(7 * (i - 1), 2.5, 0), "n": Vector3.UP, "t": {}}
	return s


func _check_shared_quad(node: MeshInstance3D, label: String) -> void:
	var shared: QuadMesh = fx.pictures().quad
	var quad := node.mesh as QuadMesh
	_check(quad != null and quad == shared and quad.size == Vector2.ONE,
		label + " shares fx.pictures().quad at unit size")


func _material(e: Dictionary) -> ShaderMaterial:
	var m: ShaderMaterial = e.mat
	_check(m.get_shader_parameter("colour_atlas") is Texture2D, "live emitter samples the baked vent colour atlas")
	_check(m.get_shader_parameter("heat_atlas") is Texture2D, "live emitter samples baked vent heat separately")
	_check(e.node is MeshInstance3D and e.node.mesh is QuadMesh and e.particles == 1, "one plume card, no loose sprite batch")
	if e.node is MeshInstance3D:
		_check_shared_quad(e.node as MeshInstance3D, "damage emitter")
	return m


func _check_wounds(faction: String) -> void:
	_setup()
	var s = _ship(faction)
	# Allocator entry is the same one sync_ship reaches, independent of geometry rebuild timing.
	s.stage = [0, 1, 0]
	s._refresh_damage_emitters(fx)
	var scorch: Dictionary = s._damage_emitters[0]
	var m := _material(scorch)
	_check(scorch.form == PLUME.Form.SCORCH and m.get_shader_parameter("core_power") == 0.0, "stage 1 is cold")
	fx.step(PLUME.SCORCH_LIFE + 0.01)
	await process_frame
	_check(not is_instance_valid(scorch.node), "stage 1 has no permanent emitter")
	s.stage = [2, 1, 0]
	s._refresh_damage_emitters(fx)
	_check(not is_instance_valid(scorch.node) and s.damage_counts().particles == 1, "unrelated damage does not replay stage 1")
	s.stage = [0, 2, 0]
	s._refresh_damage_emitters(fx)
	var dent: Dictionary = s._damage_emitters[0]
	m = _material(dent)
	_check(dent.form == PLUME.Form.DENT and m.get_shader_parameter("core_power") == 0.0, "stage 2 has a sheath, no flame")
	var glow: Color = s.fac.damage_glow
	var accent: Color = RUPTURE.light_colour(s.fac.interior)
	var core_tint := accent if faction in ["meridian", "eclipse", "chorus"] else glow
	for st in [3, 4]:
		s.stage = [0, st, 0]
		s._refresh_damage_emitters(fx)
		var wound: Dictionary = s._damage_emitters[0]
		m = _material(wound)
		var core: Vector3 = m.get_shader_parameter("colour_core")
		var sheath: Vector3 = m.get_shader_parameter("colour_sheath")
		var power: float = m.get_shader_parameter("core_power")
		_check(core.is_equal_approx(Vector3(core_tint.r, core_tint.g, core_tint.b)), faction + " uses its existing wound colour")
		_check(power == 0.0 if faction in ["glasswrights", "eclipse"] else power > 0.0, faction + " only has its permitted core")
		_check(faction != "glasswrights" or sheath.x > 0.20 and sheath.z >= sheath.x, "glass sheath is pale, not soot")
		_check(faction != "eclipse" or (core.z > core.x and sheath.z > sheath.x), "Eclipse core and sheath stay violet")
		_check(faction != "meridian" or (core.z > core.y and core.y > core.x and sheath.z > sheath.x),
			"Meridian wounds use cold blue ionisation and vapour, not gold fire or soot")
		_check(faction != "chorus" or (core.x > core.y and sheath.x > sheath.y and sheath.y > sheath.z and power < 0.6),
			"Chorus keeps ochre wound gas and a faint organic pulse")
		_check(m.get_shader_parameter("core_clip") <= 0.70 and m.get_shader_parameter("period") > 0.70,
			"hot core goes out before 0.70 seconds with cold time between pulses")
		_check(wound.form == PLUME.Form.WOUND and s.damage_counts().fire == 1 and s.damage_counts().smoke == 0,
			"stages 3 and 4 combine core and sheath instead of duplicating smoke")
		var anchor: Dictionary = s._anchor(1, "a")
		var offset: Vector3 = wound.source - anchor.p
		_check(offset.dot(anchor.n) < 0.0 if st == 4 else offset.is_zero_approx(), "previous wound placement is preserved")
		_check(wound.light.col == core_tint and wound.light.local_only and is_equal_approx(wound.light.reach * fx.unit, s.hull.L * 0.13),
			"wound light is local, follows the hull, and uses its existing colour")
		var vent: Dictionary = s._damage_emitters[1]
		_check(vent.form == PLUME.Form.VENT and _material(vent).get_shader_parameter("core_power") == 0.0, "heavy vent stays cold")
	# A dead mount/nozzle and jammed turret go through the same plume builder with their own points.
	var mount := Vector3(2, 3, 1)
	var e := {"id": "mount", "mp": mount}
	s._build_wisp(fx, e)
	var wisp := _material(e)
	_check(e.form == PLUME.Form.WISP and e.source == mount, "wisp starts at its own hard point")
	var wisp_sheath: Vector3 = wisp.get_shader_parameter("colour_sheath")
	_check(faction != "chorus" or (wisp_sheath.x > wisp_sheath.y and wisp_sheath.y > wisp_sheath.z), "Chorus mount wisp stays ochre")
	_check(faction != "meridian" or (wisp_sheath.z > wisp_sheath.y and wisp_sheath.y > wisp_sheath.x), "Meridian mount wisp stays cold blue")
	await process_frame
	fx.step(0.1)
	var lamp: OmniLight3D = fx._lpool[0]
	_check(lamp.visible and lamp.omni_range < s.hull.L * 0.14 and lamp.light_volumetric_fog_energy == 0.0,
		"wound light uses the bounded pool, with no fog scattering")
	var cavity: Dictionary = fx.light_source(s.root, Vector3.LEFT * 2.0, Color.WHITE, 0.12, 0.0, 1.7)
	fx.light(Vector3.RIGHT * 2.0, fx.now, 0.5, 0.12, Color.WHITE, 1)
	fx.step(0.1)
	var found_cavity := false
	for i in [1, 2]:
		var other: OmniLight3D = fx._lpool[i]
		_check(other.light_volumetric_fog_energy == 1.0, "local wound light does not use either fog slot")
		if other.global_position.is_equal_approx(Vector3.LEFT * 2.0):
			found_cavity = is_equal_approx(other.omni_range, 1.7 * fx.unit) and is_equal_approx(other.omni_attenuation, fx.REACH_ATTEN)
	_check(found_cavity, "the cavity light keeps main's range, reach falloff and fog with the six-argument call")
	cavity.on = false
	fx._lev.clear()
	fx.reduce_flashing = true
	fx.step(0.1)
	_check(fx.flash_log.is_empty() and fx.flash_area_log.is_empty(), "persistent plumes never spend a counted flash")
	# Death flashes can reuse the pool slot. Track the wound's own source.
	var source: Node3D = s._damage_emitters[0].light.node
	fx.death("T", "dark")
	fx.step(0.1)
	_check(not s.has_meta("death_hidden") and source.is_visible_in_tree(), "the wound still lights the hull during the death tell")
	# Break timing varies by hull. Advance to the actual split, including delayed cuts.
	for tick in 60:
		fx.step(0.05)
		if s.has_meta("death_hidden"): break
	_check(s.has_meta("death_hidden") and (not is_instance_valid(source) or not source.is_visible_in_tree()), "the wound light goes out at the break")
	await _end()


func _check_scorch_fire_clear() -> void:
	_setup()
	var s = _ship("sunward")
	_check(DEATH.rupture_palette(s).is_empty(), "scorch fire-clear check uses a generic non-rupture hull")
	var mid_unit := func(eng_hp: float, mid_hp: float, burning: bool) -> Dictionary:
		return {
			"hp": 100.0, "maxHp": 100.0, "burning": burning,
			"sec": {
				"eng": {"hp": eng_hp, "max": 100.0, "broken": false},
				"mid": {"hp": mid_hp, "max": 100.0, "broken": false},
				"prow": {"hp": 100.0, "max": 100.0, "broken": false},
			},
		}
	# Grade 1 (~70% mid HP) on a generic non-rupture hull spawns one cold scorch puff.
	s.sync(fx, mid_unit.call(100.0, 70.0, false))
	_check(s.stage == [0, 1, 0] and s._damage_emitters.size() == 1
		and s._damage_emitters[0].id == "smoke1" and s._damage_emitters[0].form == PLUME.Form.SCORCH,
		"70% mid HP enters grade 1 with one stage-1 scorch puff")
	var first_scorch: Dictionary = s._damage_emitters[0]
	fx.step(PLUME.SCORCH_LIFE + 0.01)
	await process_frame
	_check(not is_instance_valid(first_scorch.node) and s.damage_counts().smoke == 0,
		"stage-1 scorch expires cleanly before fire toggles")
	# Fire off -> on -> off with no new wound must not replay the spent scorch puff.
	s.sync(fx, mid_unit.call(100.0, 70.0, true))
	_check(s.stage == [0, 1, 0] and s._damage_emitters.size() == 1
		and s._damage_emitters[0].id == "fire1" and s._damage_emitters[0].form == PLUME.Form.WOUND,
		"fire ignition swaps mid to fire1 while real damage grade stays 1")
	s.sync(fx, mid_unit.call(100.0, 70.0, false))
	var replayed: Array = s._damage_emitters.filter(func(e: Dictionary) -> bool:
		return e.id == "smoke1" or e.get("form") == PLUME.Form.SCORCH)
	_check(s.stage == [0, 1, 0] and replayed.is_empty() and s.damage_counts().smoke == 0
		and s._dmg_root.get_node_or_null("fx_damage_smoke1") == null,
		"clearing fire at grade 1 does not replay a spent stage-1 scorch puff")
	fx.step(0.81)
	await process_frame
	_check(s._fading_emitters.is_empty() and s.damage_counts().particles == 0,
		"cleared fire finishes fading with zero lingering damage emitters")
	# Healing back to grade 0 and wounding 0 -> 1 must still spawn one fresh scorch puff.
	s.sync(fx, mid_unit.call(100.0, 100.0, false))
	_check(s.stage == [0, 0, 0] and s._damage_emitters.is_empty(),
		"healing mid to 100% returns real section grade to 0")
	s.sync(fx, mid_unit.call(100.0, 70.0, false))
	_check(s.stage == [0, 1, 0] and s._damage_emitters.size() == 1
		and s._damage_emitters[0].id == "smoke1" and s._damage_emitters[0].form == PLUME.Form.SCORCH
		and is_instance_valid(s._damage_emitters[0].node) and s.damage_counts().smoke == 1,
		"genuine 0 -> 1 crossing after healing spawns one fresh stage-1 scorch puff")
	var fresh_node: Node = s._damage_emitters[0].node
	# Unrelated section damage while the fresh scorch is still live must keep it alive.
	s.sync(fx, mid_unit.call(50.0, 70.0, false))
	_check(is_instance_valid(fresh_node) and not fresh_node.is_queued_for_deletion(),
		"unrelated section damage preserves a live stage-1 scorch puff")
	s.flush_damage(fx)
	await _end()


func _check_wing() -> void:
	_setup()
	var view := VIEW.new()
	world.add_child(view)
	view.setup({"id": "wing", "fac": "chorus", "cls": "Squadron", "hp": 100, "maxHp": 100}, Vector3.ZERO, true)
	view.set_process(false)
	fx.add_ship("wing", view, {"faction": "chorus", "cls": "Squadron", "meshes": view.meshes, "shielded": false})
	var wing = fx.ship("wing")
	var emitted: int = fx.pools.smk.emitted
	wing.sync(fx, {"hp": 49, "maxHp": 100})
	fx.step(0.2)
	var plume: MeshInstance3D = wing._wing_smoke
	var exhaust: Dictionary = view.hull.damage_exhaust()
	_check(is_instance_valid(plume) and plume.get_parent() == exhaust.parent and plume.position == exhaust.p,
		"damaged wing ribbon follows a real moving craft exhaust")
	if is_instance_valid(plume):
		_check_shared_quad(plume, "wing smoke")
	fx.step(0.2)
	_check(wing._wing_smoke == plume and fx.pools.smk.emitted == emitted, "wing does not emit the old pooled smoke dots")
	wing.sync(fx, {"hp": 50, "maxHp": 100})
	fx.step(0.2)
	_check(wing._wing_smoke == null and plume.is_queued_for_deletion(), "repair stops the wing ribbon at half HP")
	await _end()


func _check_hulk(faction: String) -> void:
	_setup()
	var s = _ship(faction)
	fx.death("T", "dark")
	fx.step(0.80)
	if fx.dstate.wrecks.is_empty():
		_check(false, faction + " did not leave a hulk")
		await _end()
		return
	var wreck: Dictionary = fx.dstate.wrecks[0]
	var hulk: Node3D = wreck.nodes[0]
	var vent := hulk.get_node_or_null("fx_hulk_vent") as MeshInstance3D
	# Issue 4579: Meridian warships break by electric arc discharge (no grey soot in vacuum). The faction's shared
	# LOOK.smoke stays non-zero for hits and strike-craft puffs, but DEATH.dsmoke gates the warship death/hulk
	# path to zero, matching what _hulk actually spawns.
	var smoke_share := DEATH.dsmoke(s)
	if smoke_share == 0.0:
		_check(vent == null and wreck.lights.is_empty() and fx.flash_log.is_empty(), faction + " hulk stays dry and cold")
		await _end()
		return
	_check(vent != null, faction + " hulk emits its shared gas")
	if vent == null:
		await _end()
		return
	var m := vent.material_override as ShaderMaterial
	_check(vent.mesh is QuadMesh and m.get_shader_parameter("colour_atlas") is Texture2D, "hulk owns one baked vent")
	_check_shared_quad(vent, faction + " hulk vent")
	_check(m.get_shader_parameter("core_power") == 0.0 and wreck.lights.is_empty() and fx.flash_log.is_empty(), "hulk is cold and unlit")
	var start: float = m.get_shader_parameter("density")
	_check(is_equal_approx(start, PLUME.HULK_DENSITY * smoke_share), "hulk starts at full density")
	var stem: Vector3 = vent.position
	fx.remove_ship("T")
	s.root.queue_free()
	fx.step(2.0)
	_check(is_instance_valid(vent) and vent.position == stem, "vent follows the drifting wreck after live ship removal")
	fx.step(28.0)
	await process_frame
	var middle: float = m.get_shader_parameter("density")
	_check(is_instance_valid(vent) and middle < start and middle > PLUME.HULK_WISP_DENSITY * smoke_share,
		"cold vent is still attached and thinning at 30 seconds")
	fx.step(31.0)
	var settled: float = m.get_shader_parameter("density")
	fx.step(60.0)
	await process_frame
	_check(is_instance_valid(vent) and vent.is_visible_in_tree() and vent.get_parent() == hulk
		and fx.now - float(wreck.t0) >= 120.0, "hulk still emits after 120 seconds")
	_check(settled == PLUME.HULK_WISP_DENSITY * smoke_share and m.get_shader_parameter("density") == settled
		and m.get_shader_parameter("life_s") == 0.0,
		"the thin lasting wisp settles after a minute without an expiry or further density updates")
	fx.clear_wreck("T")
	await process_frame
	_check(not is_instance_valid(vent), "clearing the wreck also clears its vent")
	await _end()


func _check_crits(faction: String, calm: bool) -> void:
	_setup()
	fx.reduce_flashing = calm
	var s = _ship(faction)
	var hit := {"p": Vector3(0, 2.5, 0), "n": Vector3.UP}
	var before: int = fx.pools.stk.emitted
	WEAP._crit(fx, s, hit, fx.now + 0.08, 1.0, Color(1, 0.3, 0.02))
	fx.step(0.16)
	var flash := PICS.named(fx, "fx_staged_flash") as MeshInstance3D
	_check(flash != null and PICS.named(fx, "fx_staged_body") == null and fx.get_node_or_null("fx_weapon_vent") == null,
		faction + " crit draws a clean flash only, with no thermal body or warm vent")
	if flash != null:
		var m := flash.material_override as ShaderMaterial
		var glow: Color = LOOK.ichor(faction) if faction == "chorus" else s.fac.damage_glow
		var tint: Vector3 = m.get_shader_parameter("impact_tint")
		_check(m.get_shader_parameter("impact_tinted") == 1.0 and m.get_shader_parameter("impact_clean") == 1.0
			and tint.is_equal_approx(Vector3(glow.r, glow.g, glow.b)), faction + " crit takes the target palette, not orange or cream")
		if faction == "chorus":
			_check(maxf(tint.x, tint.y) < 0.55 and minf(tint.x, tint.y) > tint.z, "Chorus crit uses muted olive instead of lime")
		_check((not calm or m.get_shader_parameter("soft_flash") == 1.0) and m.get_shader_parameter("lifetime") <= 0.70,
			"the crit respects the flash controls")
	if faction == "chorus":
		_check(fx.pools.stk.emitted == before, "Chorus crit adds no metal sparks")
	_check(not calm or fx.flash_log.is_empty() and fx.flash_area_log.is_empty(), "Reduce Flashing books no crit flashes")
	await _end()


func _check_ordnance(weapon: String) -> void:
	_setup()
	var target = _ship("sunward")
	var point := Vector3(0, 2.5, 0)
	var at: float = fx.now + 0.05
	WEAP._impact(fx, WEAP.look_of("torp", weapon, "glasswrights"), 3, target,
		{"p": point, "n": Vector3.UP}, at, Color.WHITE, Vector3.DOWN, {"hull": 18.0}, 1.0, 0.0, weapon != "torp")
	fx.step(0.14)
	var cards := world.find_children("*", "MeshInstance3D", true, false)
	var flashes := cards.filter(func(n: MeshInstance3D) -> bool: return n.get_meta("fx_picture_kind", "") == "flash")
	var bodies := cards.filter(func(n: MeshInstance3D) -> bool: return n.get_meta("fx_picture_kind", "") == "core")
	var gas := cards.filter(func(n: MeshInstance3D) -> bool: return n.get_meta("fx_picture_kind", "") == "gas")
	_check(flashes.size() == 1 and bodies.size() == 1 and gas.size() == 1
		and fx.dstate.get("impact_layer_log", []).all(func(beat: Array) -> bool: return beat[0] != "impact"),
		"%s draws one flash, one shared core and one smoke card (found %d/%d/%d)" % [weapon, flashes.size(), bodies.size(), gas.size()])
	if bodies.size() == 1:
		var mat: ShaderMaterial = bodies[0].material_override
		var glow := LOOK.core(target.faction)
		_check(mat.get_shader_parameter("mid_col") == Vector3(glow.r, glow.g, glow.b), weapon + " uses the target hit core")
	if gas.size() == 1:
		var mat: ShaderMaterial = gas[0].material_override
		var scorch := LOOK.scorch(target.faction)
		_check(gas[0].get_meta("gas_root").is_equal_approx(point)
			and mat.get_shader_parameter("colour_sheath") == Vector3(scorch.r, scorch.g, scorch.b)
			and mat.get_shader_parameter("core_power") == 0.0, weapon + " uses rooted, unlit shared gas")
	await _end()


# Issue 2908 run 7 (Artoo on PR 2979): an unattached split puff goes back to the shared_gas pool with its wider curl
# and short tip. The next ordinary vent from that pool must get the loop's own curl and tip back. (The pool's give()
# also clears every uniform to the shader default; an unset value here counts as that default.)
func _check_pool_reuse() -> void:
	_setup()
	var p := Vector3(1.0, 0.0, 2.0)
	var split = PLUME.puff(fx, "sunward", p, Vector3.UP, fx.now, 1.2, 0.5, 1.0)
	_check(split != null, "pool reuse: the split puff draws")
	if split != null:
		var sm := split.material_override as ShaderMaterial
		sm.set_shader_parameter("loop_curl", PILOT.SPLIT_GAS_CURL)
		sm.set_shader_parameter("loop_tip", PILOT.SPLIT_GAS_TIP)
		sm.set_shader_parameter("loop_tip_end", PILOT.SPLIT_GAS_TIP_END)
		fx.free_picture(weakref(split), int(split.get_meta("pic_gen")))
		var vent = PLUME.puff(fx, "sunward", p, Vector3.UP, fx.now, 1.2, 0.5, 1.0)
		_check(vent == split, "pool reuse: the vent takes the split puff's pooled card")
		if vent != null:
			var vm := vent.material_override as ShaderMaterial
			var tip = vm.get_shader_parameter("loop_tip")
			var curl = vm.get_shader_parameter("loop_curl")
			var tip_end = vm.get_shader_parameter("loop_tip_end")
			_check(is_equal_approx(PLUME.LOOP_TIP if tip == null else float(tip), PLUME.LOOP_TIP)
				and is_equal_approx(PLUME.LOOP_TIP_END if tip_end == null else float(tip_end), PLUME.LOOP_TIP_END)
				and is_equal_approx(PLUME.LOOP_CURL if curl == null else float(curl), PLUME.LOOP_CURL),
				"pool reuse: a vent after a split puff gets the loop's own tip %.2f and curl %.2f back (tip %s, curl %s)"
				% [PLUME.LOOP_TIP, PLUME.LOOP_CURL, str(vm.get_shader_parameter("loop_tip")), str(vm.get_shader_parameter("loop_curl"))])
	await _end()


func _end() -> void:
	fx.release()
	world.queue_free()
	await process_frame


func _check_damage_plume_uv_span() -> void:
	# Issue 4580 Neon R1: the non-split_stream else-branch must sample the full damage_vent cell
	# width. 0.26 cropped to a 26% interior slice (uv.x in [0.37, 0.63]) while the baked plume spans
	# ~[0.23, 0.77], chopping off left and right billows. 0.48 covers the full silhouette cleanly.
	var src: String = SHADERS.DAMAGE_PLUME
	_check(src.find("* 0.48") >= 0, "DAMAGE_PLUME widens non-split_stream UV to * 0.48")
	_check(src.find("(x - curl) * 0.26") < 0, "DAMAGE_PLUME does not keep the old cropped * 0.26 UV multiplier")
	# split_stream branch still uses its own wider sampling, keep those alive as evidence.
	_check(src.find("edge_x * 0.54") >= 0, "DAMAGE_PLUME split_stream root UV sampler intact (0.54)")
	_check(src.find("wisp_x * 0.61") >= 0, "DAMAGE_PLUME split_stream wisp UV sampler intact (0.61)")


func _check_shared_quad_isolation() -> void:
	_setup()
	var shared: QuadMesh = fx.pictures().quad
	var sun_fac: Dictionary = fx.faction_info("sunward")
	var glass_fac: Dictionary = fx.faction_info("glasswrights")
	var retiring := PLUME.build(fx, world, Vector3(-2.0, 0.0, 0.0), Vector3.UP, 3.0,
		PLUME.Form.SCORCH, sun_fac, 0.15, "fx_quad_retire")
	var survivor := PLUME.build(fx, world, Vector3(2.0, 0.0, 0.0), Vector3.RIGHT, 5.0,
		PLUME.Form.WOUND, glass_fac, 0.65, "fx_quad_survive")
	_check_shared_quad(retiring, "retiring plume")
	_check_shared_quad(survivor, "surviving plume")
	var rm := retiring.material_override as ShaderMaterial
	var sm := survivor.material_override as ShaderMaterial
	var orig_core: Vector3 = sm.get_shader_parameter("colour_core")
	var orig_sheath: Vector3 = sm.get_shader_parameter("colour_sheath")
	var orig_density: float = float(sm.get_shader_parameter("density"))
	var orig_dims: Vector2 = sm.get_shader_parameter("dimensions")
	var orig_prism: float = float(sm.get_shader_parameter("sheath_prism"))
	var orig_axis: Vector3 = sm.get_shader_parameter("axis_local")
	var orig_phase: float = float(sm.get_shader_parameter("phase"))
	rm.set_shader_parameter("density", 0.91)
	_check(retiring != survivor and retiring.mesh == survivor.mesh and rm != null and sm != null and rm != sm,
		"simultaneous plumes share one quad mesh with distinct ShaderMaterials")
	_check(rm.get_shader_parameter("colour_sheath") != orig_sheath
		and rm.get_shader_parameter("dimensions") != orig_dims
		and is_equal_approx(float(sm.get_shader_parameter("density")), orig_density),
		"simultaneous plumes keep independent material_override shader parameters")
	fx.step(PLUME.SCORCH_LIFE + 0.05)
	await process_frame
	_check(not is_instance_valid(retiring) and is_instance_valid(survivor),
		"retiring one shared-quad plume leaves the other alive")
	if is_instance_valid(survivor):
		_check_shared_quad(survivor, "surviving plume after retirement")
		var post_m := survivor.material_override as ShaderMaterial
		_check(survivor.visible and survivor.position == Vector3(2.0, 0.0, 0.0)
			and is_equal_approx(survivor.extra_cull_margin, 10.0)
			and post_m == sm
			and post_m.get_shader_parameter("colour_core") == orig_core
			and post_m.get_shader_parameter("colour_sheath") == orig_sheath
			and is_equal_approx(float(post_m.get_shader_parameter("density")), orig_density)
			and post_m.get_shader_parameter("dimensions") == orig_dims
			and is_equal_approx(float(post_m.get_shader_parameter("sheath_prism")), orig_prism)
			and post_m.get_shader_parameter("axis_local") == orig_axis
			and is_equal_approx(float(post_m.get_shader_parameter("phase")), orig_phase),
			"surviving plume retains exact shared mesh, transform, culling, material, and appearance parameters after peer retires")
	var pics = fx.pictures()
	pics.quad = null
	var fallback := PLUME.build(fx, world, Vector3.ZERO, Vector3.UP, 2.0,
		PLUME.Form.DENT, sun_fac, 0.25, "fx_quad_fallback")
	var fb_quad := fallback.mesh as QuadMesh
	_check(fb_quad != null and fb_quad != shared and fb_quad.size == Vector2.ONE,
		"build() falls back to a local unit QuadMesh when pictures().quad is unavailable")
	pics.quad = shared
	await _end()


func _run() -> void:
	OS.set_environment("VS_WOUNDS_V2", "1")
	_check_damage_plume_uv_span()
	for faction in FACTIONS:
		await _check_wounds(faction)
	await _check_scorch_fire_clear()
	await _check_wing()
	await _check_pool_reuse()
	await _check_shared_quad_isolation()
	# Issue 4579 Neon R1: include a venting faction (Sunward) so the positive hulk-vent lifecycle assertions
	# (baked atlas, HULK_DENSITY * smoke_share, 30 s thinning, 60 s settle, 120 s persistence, clear_wreck)
	# stay live now that Meridian warship dsmoke is zero.
	for faction in ["sunward", "meridian", "eclipse", "glasswrights"]:
		await _check_hulk(faction)
	for faction in ["eclipse", "chorus", "glasswrights"]:
		for calm in [false, true]:
			await _check_crits(faction, calm)
	var saved_layers := OS.get_environment("VS_LAYER_SPLIT")
	OS.set_environment("VS_LAYER_SPLIT", "impact")
	LAYERS.reset()
	for weapon in ["startorp", "torp", "htorp"]:
		await _check_ordnance(weapon)
	OS.set_environment("VS_LAYER_SPLIT", saved_layers)
	LAYERS.reset()
	FX.clear_static()
	print("DAMAGE_PLUME failures=%d" % failures)
	quit(1 if failures else 0)
