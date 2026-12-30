extends SceneTree
## Ready-to-drop headless Godot 4.7.2 check: Eclipse Phase Fold rules and interactions.
## Drop-in target: res://rules/test/phase_fold_interactions_ready_check.gd
## Covers:
##   1. Rules + BattleAPI Phase Fold activation, +1 MP grant, cooldown, double-fold guard (#5051),
##      move/rotate preservation, pinned ship protection, postFire gating, braced gating,
##      read-only previewFold/preview_fire/previewVolley, direct + torpedo foldMiss, natural miss spend,
##      intercept exemption, turn-boundary expiry, and Unsetting Fold Anchor (b_unsetting).
##   2. Eclipse Legion reassembly with spent Fold (and unspent Fold at non-weapon death):
##      rise-round disarm + ability lock, cooldown countdown, post-rise Phase Fold reuse,
##      stale Fold clearing on rise, and one-time reanimation cap.
##   3. Reduce Flashing and Reduce Motion comfort flags across live Battle scene, FxSpecial._calm / fold,
##      STATUS_FX status_apply_cue("fold"), ShipPlate.FOLDED status bit, and consolidated revival playback.
##   4. Deterministic seeded multi-round Phase Fold sequences and round-start snapshot restore parity.
## Run (once dropped into godot/rules/test/):
##   godot --headless --path godot --script res://rules/test/phase_fold_interactions_ready_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const BattleAPI := preload("res://rules/battle_api.gd")
const BATTLE_SCENE := preload("res://scenes/battle/battle.tscn")
const BattleScript := preload("res://scenes/battle/battle.gd")
const ShipPlate := preload("res://ui/battle/ship_plate.gd")
const FxSpecial := preload("res://fx/fx_special.gd")
const StaticCaches := preload("res://render/static_caches.gd")

var fails: int = 0
var passed: int = 0


func _init() -> void:
	GUARD.arm(self, "phase_fold_interactions_ready_check", 120.0)
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	if ok:
		passed += 1
		print("PASS: " + msg)
	else:
		fails += 1
		print("FAIL: " + msg)


func _new_api() -> BattleAPI:
	var api := BattleAPI.new()
	var err: String = api.load_rules()
	_check(err == "", "BattleAPI.load_rules() succeeds (%s)" % err)
	return api


func _place(R: Variant, u: Dictionary, q: int, r: int, facing: int, extra: Dictionary = {}) -> void:
	u.merge({"q": q, "r": r, "facing": facing}, true)
	if not extra.is_empty():
		u.merge(extra, true)
	R.syncShields(u)


func _make_gun(R: Variant, id: String, extra: Dictionary = {}) -> Dictionary:
	var g: Dictionary = R.mkWeapon(id, "T", {}) as Dictionary
	g.merge({"acc": 999, "r": 9, "opt": 9, "off": 0, "fired": false, "cdLeft": 0}, true)
	if not extra.is_empty():
		g.merge(extra, true)
	return g


func _fire_ready(R: Variant, attacker: Dictionary, target: Dictionary, wi: int = 0, opts: Dictionary = {}) -> bool:
	var ws: Array = attacker["weapons"] as Array
	var w: Dictionary = ws[wi] as Dictionary
	w.merge({"fired": false, "cdLeft": 0, "off": 0}, true)
	return bool(R.fireWeapon(attacker, wi, target, opts))


func _setup_arena(api: BattleAPI, fleet: Array, enemies: Array, extra: Dictionary = {}) -> Dictionary:
	var sc: Dictionary = {
		"seed": 5161,
		"sector": 1,
		"admiral": "anuket",
		"fac_player": "eclipse",
		"fleet": fleet,
		"fac": "meridian",
		"enemies": enemies,
		"obj": "rout",
		"shape": "open",
		"map": "open",
		"dep": "line",
		"kind": "battle",
		"boons": [],
		"relics": [],
	}
	sc.merge(extra, true)
	api.structured_events = true
	api.new_battle_scenario(sc)
	var R: Variant = api.R
	var B: Dictionary = R.B as Dictionary
	B["terrain"] = {}
	B["log"] = []
	var p_units: Array = []
	var e_units: Array = []
	for u_v: Variant in (B["units"] as Array):
		var u: Dictionary = u_v as Dictionary
		if R.jt(u.get("isSq")):
			u["dead"] = true
		elif str(u.get("side", "")) == "player":
			p_units.append(u)
		else:
			e_units.append(u)
	for i: int in range(p_units.size()):
		_place(R, p_units[i] as Dictionary, 5 - i, 8 + 2 * i, 0)
	for j: int in range(e_units.size()):
		_place(R, e_units[j] as Dictionary, 8 + j, 8 + 2 * j, 3, {
			"maxHp": 400.0,
			"hp": 400.0,
			"armor": 0.0,
			"ev": 0.0,
			"shMax": 0.0,
			"shp": 0.0,
		})
	var _drop_ev: Array = api.take_events()
	var _drop_se: Array = api.take_structured_events()
	return {"R": R, "B": B, "P": p_units, "E": e_units}


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	_check_fold_activation_move_ability_gating()
	_check_fold_fire_torp_preview_and_expiry()
	_check_eclipse_reassembly_with_fold()
	await _check_battle_scene_comfort_and_plate()
	_check_deterministic_multi_round_and_snapshot()
	StaticCaches.clear_all()
	print("phase_fold_interactions_ready_check: %s (%d passed, %d failed)" % [
		"PASS" if fails == 0 else "FAIL", passed, fails
	])
	quit(0 if fails == 0 else 1)


# ---------------------------------------------------------------- 1. Activation, move, rotate, pin, postFire, brace
func _check_fold_activation_move_ability_gating() -> void:
	var api: BattleAPI = _new_api()
	api.human_handoff = true
	var ctx: Dictionary = _setup_arena(api, ["d_jackal"], ["h_picket"])
	var R: Variant = ctx["R"]
	var P: Array = ctx["P"] as Array
	var E: Array = ctx["E"] as Array
	var u: Dictionary = P[0] as Dictionary
	var foe: Dictionary = E[0] as Dictionary
	var uid: String = str(u["id"])
	var fid: String = str(foe["id"])

	# 1a. Pre-fire activation sets fold=true, +1 MP, abCd=4, emits ability event and Fold skip float.
	var info0: Dictionary = api.ui_info(uid)
	var ab0: Dictionary = info0.get("ability", {}) as Dictionary
	var mp0: float = float(u["mp"])
	_check(
		str(ab0.get("id", "")) == "phase" and bool(ab0.get("ready", false)) and bool(ab0.get("useful", false)),
		"fold pre-fire: d_jackal reports phase ability ready and useful via BattleAPI.ui_info"
	)
	var ok_ab: bool = api.ability(uid)
	var evs_ab: Array = api.take_events()
	var saw_ab_ev: bool = evs_ab.any(func(ev_v: Variant) -> bool:
		var ev: Dictionary = ev_v as Dictionary
		return str(ev.get("t", "")) == "ability" and str(ev.get("unit", "")) == uid and str(ev.get("ab", "")) == "phase"
	)
	var saw_float: bool = evs_ab.any(func(ev_v: Variant) -> bool:
		var ev: Dictionary = ev_v as Dictionary
		return str(ev.get("t", "")) == "float" and str(ev.get("text", "")) == "Fold skip"
	)
	_check(
		ok_ab and R.jt(u.get("fold"))
		and is_equal_approx(float(u["mp"]), mp0 + 1.0)
		and is_equal_approx(float(u["abCd"]), 4.0)
		and saw_ab_ev and saw_float,
		"fold activation: sets fold=true, adds +1 MP, sets abCd=4, emits ability and Fold skip float"
	)

	# 1b. Issue 5051: second Phase Fold while already folded is blocked even when abCd == 0.
	u["abCd"] = 0
	var ok_dup: bool = api.ability(uid)
	_check(
		not ok_dup and not bool(R.canAbility(u)) and R.jt(u.get("fold")),
		"fold double-use guard: refuses second phase activation while fold is already active"
	)

	# 1c. Moving (cost=1, 0 turns) and rotating with active Fold do NOT spend Fold.
	var reach_states: Array = api.reach(uid)
	var move_target: Dictionary = {}
	for st_v: Variant in reach_states:
		var st: Dictionary = st_v as Dictionary
		if (int(st.get("q", -999)) != int(u["q"]) or int(st.get("r", -999)) != int(u["r"])) \
				and int(st.get("cost", 99)) == 1 and int(st.get("t", 99)) == 0:
			move_target = st
			break
	if move_target.is_empty():
		for st_v: Variant in reach_states:
			var st: Dictionary = st_v as Dictionary
			if int(st.get("q", -999)) != int(u["q"]) or int(st.get("r", -999)) != int(u["r"]):
				move_target = st
				break
	_check(not move_target.is_empty(), "fold move: reachable 1-hex destination exists after activation")
	if not move_target.is_empty():
		var moved: bool = api.move(uid, move_target)
		_check(moved and R.jt(u.get("fold")), "fold move: moving ship preserves active fold")
	var rot_ok: bool = api.rotate(uid, 1)
	_check(rot_ok and R.jt(u.get("fold")), "fold rotate: turning in place preserves active fold")

	# 1d. Firing own weapon while folded does NOT spend own Fold.
	u["weapons"] = [_make_gun(R, "gauss", {"dmg": 5, "shots": 2})]
	var fired_own: bool = api.fire(uid, 0, fid)
	_check(fired_own and R.jt(u.get("fold")), "fold self-fire: folded ship firing out keeps its own fold")
	api.human_handoff = false

	# 1d2. 0-MP ship before firing gains +1 MP from Phase Fold and can move 1 hex while keeping Fold.
	var ctx_mp0: Dictionary = _setup_arena(api, ["d_jackal"], ["h_picket"])
	var R0: Variant = ctx_mp0["R"]
	var u0: Dictionary = (ctx_mp0["P"] as Array)[0] as Dictionary
	var u0_id: String = str(u0["id"])
	u0["mp"] = 0
	var zero_ab_ok: bool = api.ability(u0_id)
	var zero_reach: Array = api.reach(u0_id)
	var zero_step: Dictionary = {}
	for st_v: Variant in zero_reach:
		var st: Dictionary = st_v as Dictionary
		if int(st.get("q", -999)) != int(u0["q"]) or int(st.get("r", -999)) != int(u0["r"]):
			zero_step = st
			break
	var zero_moved: bool = (not zero_step.is_empty()) and api.move(u0_id, zero_step)
	_check(
		zero_ab_ok and zero_moved and R0.jt(u0.get("fold")),
		"fold 0-MP boost: +1 MP from phase unlocks 1-hex move and keeps fold active"
	)

	# 1e. Post-fire Phase Fold gating: blocked when postFire && postFireMp <= 0; allowed when postFireMp > 0.
	var ctx2: Dictionary = _setup_arena(api, ["d_jackal"], ["h_picket"])
	var R2: Variant = ctx2["R"]
	var u2: Dictionary = (ctx2["P"] as Array)[0] as Dictionary
	var foe2: Dictionary = (ctx2["E"] as Array)[0] as Dictionary
	u2["weapons"] = [_make_gun(R2, "gauss", {"dmg": 5, "shots": 1})]
	var _f2: bool = _fire_ready(R2, u2, foe2, 0)
	var blocked_post: bool = bool(R2.canAbility(u2))
	u2["postMp"] = 2
	u2["mp"] = 2
	var allowed_post: bool = bool(R2.canAbility(u2))
	var used_post: bool = bool(R2.useAbility(u2))
	_check(
		not blocked_post and allowed_post and used_post
		and R2.jt(u2.get("fold")) and float(u2["postMp"]) >= 3.0,
		"fold postFire gating: blocked at postMp=0, allowed at postMp>0 and grants +1 postMp"
	)

	# 1f. Braced ship cannot activate Phase Fold; pinned ship CAN activate Phase Fold (with 0 extra MP).
	var ctx3: Dictionary = _setup_arena(api, ["d_jackal"], ["h_picket"])
	var R3: Variant = ctx3["R"]
	var u3: Dictionary = (ctx3["P"] as Array)[0] as Dictionary
	u3["braced"] = true
	var braced_can: bool = bool(R3.canAbility(u3))
	u3["braced"] = false
	u3["m3Pin"] = (R3.B as Dictionary)["round"]
	u3["mp"] = 0
	var pin_can: bool = bool(R3.canAbility(u3))
	var pin_used: bool = bool(R3.useAbility(u3))
	_check(
		not braced_can and pin_can and pin_used
		and R3.jt(u3.get("fold")) and is_zero_approx(float(u3["mp"])),
		"fold brace/pin gating: braced blocks phase; pinned allows protective fold with 0 MP added"
	)


# ---------------------------------------------------------------- 2. Fire, torpedoes, previews, expiry, b_unsetting
func _check_fold_fire_torp_preview_and_expiry() -> void:
	var api: BattleAPI = _new_api()
	var ctx: Dictionary = _setup_arena(api, ["d_jackal"], ["h_picket"])
	var R: Variant = ctx["R"]
	var u: Dictionary = (ctx["P"] as Array)[0] as Dictionary
	var foe: Dictionary = (ctx["E"] as Array)[0] as Dictionary
	var uid: String = str(u["id"])
	var fid: String = str(foe["id"])

	# 2a. Read-only previews (previewFold, preview_fire, previewVolley) see fold without spending it.
	u["fold"] = true
	foe["weapons"] = [_make_gun(R, "gauss", {"dmg": 12, "shots": 3}), _make_gun(R, "gauss", {"dmg": 12, "shots": 2})]
	var pf_bool: bool = bool(R.previewFold(foe, u))
	var pf_one: Dictionary = api.preview_fire(fid, 0, uid)
	var pv: Dictionary = R.previewVolley(foe, [0, 1], u) as Dictionary
	var pv0: Dictionary = pv[0] as Dictionary
	var pv1: Dictionary = pv[1] as Dictionary
	_check(
		pf_bool
		and bool(pf_one.get("folded", false))
		and is_zero_approx(float(pf_one.get("hit", -1.0)))
		and is_zero_approx(float(pf_one.get("hull", -1.0)))
		and bool(pv0.get("folded", false)) and is_zero_approx(float(pv0.get("hit", -1.0)))
		and not bool(pv1.get("folded", true)) and float(pv1.get("hit", 0.0)) > 0.0
		and R.jt(u.get("fold")),
		"fold previews: gun 0 folded (0% hit), gun 1 un-folded, live fold unspent"
	)

	# 2b. Intercept shot does NOT consume Fold; direct weapon attack DOES consume Fold and emits fold_miss.
	var hp_before: float = float(u["hp"])
	var _drop0: Array = api.take_events()
	var _drop0s: Array = api.take_structured_events()
	var _int_ok: bool = _fire_ready(R, foe, u, 0, {"intercept": true})
	var kept_after_intercept: bool = R.jt(u.get("fold"))
	u["hp"] = hp_before
	var _drop1: Array = api.take_events()
	var _drop1s: Array = api.take_structured_events()
	var direct_ok: bool = _fire_ready(R, foe, u, 0)
	var evs_direct: Array = api.take_events()
	var se_direct: Array = api.take_structured_events()
	var saw_fold_miss: bool = se_direct.any(func(ev_v: Variant) -> bool:
		var ev: Dictionary = ev_v as Dictionary
		return str(ev.get("t", "")) == "death_save" and str(ev.get("kind", "")) == "fold_miss" and str(ev.get("unit", "")) == uid
	)
	var saw_inline_fm: bool = evs_direct.any(func(ev_v: Variant) -> bool:
		var ev: Dictionary = ev_v as Dictionary
		return str(ev.get("t", "")) == "death_save" and str(ev.get("kind", "")) == "fold_miss"
	)
	_check(
		kept_after_intercept and direct_ok and not R.jt(u.get("fold"))
		and is_equal_approx(float(u["hp"]), hp_before)
		and saw_fold_miss and saw_inline_fm,
		"fold direct attack: intercept keeps fold; first enemy gun spends fold, 0 damage, emits death_save(fold_miss)"
	)

	# Second direct weapon attack lands normally once Fold is spent.
	var _drop2: Array = api.take_structured_events()
	var second_ok: bool = _fire_ready(R, foe, u, 1)
	var se_second: Array = api.take_structured_events()
	var saw_second_fm: bool = se_second.any(func(ev_v: Variant) -> bool:
		var ev: Dictionary = ev_v as Dictionary
		return str(ev.get("kind", "")) == "fold_miss"
	)
	_check(
		second_ok and float(u["hp"]) < hp_before and not saw_second_fm,
		"fold second attack: lands damage normally with zero second fold_miss"
	)

	# 2c. Natural miss still consumes Fold (R404).
	u["hp"] = hp_before
	u["fold"] = true
	foe["weapons"] = [_make_gun(R, "gauss", {"acc": -9999, "shots": 1, "dmg": 10})]
	var _miss_fire: bool = _fire_ready(R, foe, u, 0)
	_check(
		not R.jt(u.get("fold")) and is_equal_approx(float(u["hp"]), hp_before),
		"fold R404: natural miss still consumes active fold"
	)

	# 2d. Incoming torpedo salvo also triggers foldMiss and deals 0 direct torpedo hits.
	u["hp"] = hp_before
	u["fold"] = true
	foe["weapons"] = [_make_gun(R, "torp", {"acc": 999, "shots": 1, "dmg": 40})]
	var _drop_t: Array = api.take_structured_events()
	var torp_ok: bool = _fire_ready(R, foe, u, 0)
	var se_torp: Array = api.take_structured_events()
	var torp_fm: bool = se_torp.any(func(ev_v: Variant) -> bool:
		var ev: Dictionary = ev_v as Dictionary
		return str(ev.get("t", "")) == "death_save" and str(ev.get("kind", "")) == "fold_miss"
	)
	_check(
		torp_ok and not R.jt(u.get("fold")) and is_equal_approx(float(u["hp"]), hp_before) and torp_fm,
		"fold torpedo salvo: spends fold, 0 hull damage, emits death_save(fold_miss)"
	)

	# 2e. Turn-boundary expiry (player survives enemy turn, ends on player turn; enemy crosses round boundary).
	u["fold"] = true
	var _d1: int = int(R.startSideTurn("enemy"))
	var p_kept_enemy_turn: bool = R.jt(u.get("fold"))
	(R.B as Dictionary)["round"] = int((R.B as Dictionary)["round"]) + 1
	var _d2: int = int(R.startSideTurn("player"))
	var p_cleared_own_turn: bool = not R.jt(u.get("fold"))

	foe["fold"] = true
	(R.B as Dictionary)["round"] = int((R.B as Dictionary)["round"]) + 1
	var _d3: int = int(R.startSideTurn("player"))
	var e_kept_new_round: bool = R.jt(foe.get("fold"))
	var _d4: int = int(R.startSideTurn("enemy"))
	var e_cleared_own_turn: bool = not R.jt(foe.get("fold"))
	_check(
		p_kept_enemy_turn and p_cleared_own_turn and e_kept_new_round and e_cleared_own_turn,
		"fold turn expiry: player survives enemy turn, enemy crosses round boundary, both clear on own next turn"
	)

	# 2f. Unsetting Fold Anchor (b_unsetting): round-1 opening fold + cdMod -1 (phase cd=3).
	var ctx_u: Dictionary = _setup_arena(api, ["d_jackal"], ["h_picket"], {"relics": ["b_unsetting"]})
	var Ru: Variant = ctx_u["R"]
	var pu: Dictionary = (ctx_u["P"] as Array)[0] as Dictionary
	var eu: Dictionary = (ctx_u["E"] as Array)[0] as Dictionary
	var opened_folded: bool = Ru.jt(pu.get("fold")) and not Ru.jt(eu.get("fold"))
	var blocked_while_open: bool = not bool(Ru.canAbility(pu))
	eu["weapons"] = [_make_gun(Ru, "gauss", {"dmg": 5, "shots": 1})]
	var _spend_u: bool = _fire_ready(Ru, eu, pu, 0)
	var ready_after_spend: bool = bool(Ru.canAbility(pu))
	var re_used: bool = bool(Ru.useAbility(pu))
	_check(
		opened_folded and blocked_while_open and ready_after_spend and re_used
		and Ru.jt(pu.get("fold")) and is_equal_approx(float(pu["abCd"]), 3.0),
		"b_unsetting Fold Anchor: opens folded, blocks redundant phase, then re-enables with cd=3"
	)


# ---------------------------------------------------------------- 3. Eclipse reassembly with spent / unspent Fold
func _check_eclipse_reassembly_with_fold() -> void:
	var api: BattleAPI = _new_api()
	# Flagship is d_harvester (index 0 = pflag); non-flagship d_jackal (index 1) is Legion-eligible with ab="phase".
	var ctx: Dictionary = _setup_arena(api, ["d_harvester", "d_jackal"], ["h_picket"])
	var R: Variant = ctx["R"]
	var B: Dictionary = ctx["B"] as Dictionary
	var P: Array = ctx["P"] as Array
	var E: Array = ctx["E"] as Array
	var jackal: Dictionary = P[1] as Dictionary
	var foe: Dictionary = E[0] as Dictionary
	var jid: String = str(jackal["id"])
	foe["weapons"] = [_make_gun(R, "gauss", {"dmg": 60, "shots": 3})]

	var leg_p: Dictionary = (B["legion"] as Dictionary)["player"] as Dictionary
	_check(
		int(leg_p["max"]) == 1 and int(leg_p["used"]) == 0 and bool(R.legionCan(jackal)),
		"eclipse legion setup: non-flagship d_jackal has legionCan()=true (max=1, used=0)"
	)

	# Case A: Activate Phase Fold -> spend Fold via weapon attack -> kill d_jackal -> rise next round.
	var ab_ok: bool = bool(R.useAbility(jackal))
	var _dodge: bool = _fire_ready(R, foe, jackal, 0)
	_check(
		ab_ok and not R.jt(jackal.get("fold")) and is_equal_approx(float(jackal["abCd"]), 4.0)
		and not R.jt(jackal.get("dead")),
		"reassembly case A: d_jackal spent fold on first attack (abCd=4, still alive)"
	)
	var _kill_shot: bool = _fire_ready(R, foe, jackal, 0)
	_check(
		_kill_shot and R.jt(jackal.get("dead")) and R.jt(jackal.get("reanimated"))
		and int(jackal["riseAt"]) == 2
		and int(leg_p["used"]) == 1
		and int(R.risers("player")) == 1
		and is_equal_approx(float(jackal["abCd"]), 4.0),
		"reassembly case A death: schedules riseAt=2, increments legion.used=1, keeps abCd=4"
	)

	# Round 2 start: d_jackal reassembles with LEGION_HP, emits risen + death_save(reanimate), disarmed + ability locked.
	var _drop_r2: Array = api.take_events()
	var _drop_r2s: Array = api.take_structured_events()
	B["round"] = 2
	var _t2: int = int(R.startSideTurn("player"))
	var evs_r2: Array = api.take_events()
	var se_r2: Array = api.take_structured_events()
	var saw_risen: bool = evs_r2.any(func(ev_v: Variant) -> bool:
		var ev: Dictionary = ev_v as Dictionary
		return str(ev.get("t", "")) == "risen" and str(ev.get("unit", "")) == jid
	)
	var want_rise_hp: float = float(maxi(1, int(R.JSM.jsround(float(jackal["maxHp"]) * float(R.TB.LEGION_HP)))))
	var want_turn_regen: float = minf(float(jackal["maxHp"]) - want_rise_hp, float(R.z0(jackal.get("hullRegen"))))
	var want_post_turn_hp: float = want_rise_hp + want_turn_regen
	var saw_rean: bool = se_r2.any(func(ev_v: Variant) -> bool:
		var ev: Dictionary = ev_v as Dictionary
		return str(ev.get("t", "")) == "death_save" and str(ev.get("kind", "")) == "reanimate" \
			and str(ev.get("unit", "")) == jid and is_equal_approx(float(ev.get("hp", -1.0)), want_rise_hp)
	)
	var all_fired: bool = (jackal["weapons"] as Array).all(func(w_v: Variant) -> bool:
		return R.jt((w_v as Dictionary).get("fired"))
	)
	_check(
		not R.jt(jackal.get("dead")) and jackal.get("riseAt") == null
		and int(jackal["risen"]) == 2
		and is_equal_approx(float(jackal["hp"]), want_post_turn_hp)
		and not R.jt(jackal.get("fold"))
		and is_equal_approx(float(jackal["abCd"]), 3.0)
		and bool(R.unitDisarmed(jackal)) and all_fired and not bool(R.canAbility(jackal))
		and saw_risen and saw_rean,
		"reassembly case A rise (R2): rises at %.0f + %.0f regen = %.0f HP (got %.0f), abCd=%.0f, disarmed=%s/%s, phase_locked=%s, ev=%s/%s" % [
			want_rise_hp, want_turn_regen, want_post_turn_hp, float(jackal["hp"]), float(jackal["abCd"]),
			str(bool(R.unitDisarmed(jackal))), str(all_fired), str(not bool(R.canAbility(jackal))),
			str(saw_risen), str(saw_rean)
		]
	)

	# Even if abCd were manually 0 on the rise round, risen == round still blocks Phase Fold.
	jackal["abCd"] = 0
	var blocked_rise_round: bool = not bool(R.canAbility(jackal))
	jackal["abCd"] = 3

	# Advance rounds 3 -> 4 -> 5: weapons unlock in R3, abCd hits 0 in R5, Phase Fold works again.
	B["round"] = 3
	var _t3: int = int(R.startSideTurn("player"))
	var unlocked_r3: bool = (not bool(R.unitDisarmed(jackal))) and is_equal_approx(float(jackal["abCd"]), 2.0)
	B["round"] = 4
	var _t4: int = int(R.startSideTurn("player"))
	B["round"] = 5
	var _t5: int = int(R.startSideTurn("player"))
	var can_r5: bool = bool(R.canAbility(jackal)) and is_zero_approx(float(jackal["abCd"]))
	var refold_ok: bool = bool(R.useAbility(jackal))
	var hp_r5: float = float(jackal["hp"])
	var _dodge_r5: bool = _fire_ready(R, foe, jackal, 0)
	_check(
		blocked_rise_round and unlocked_r3 and can_r5 and refold_ok
		and not R.jt(jackal.get("fold")) and is_equal_approx(float(jackal["hp"]), hp_r5),
		"reassembly case A post-rise: rise-round phase blocked, weapons open R3, phase reused & dodges in R5"
	)

	# Second lethal kill does NOT reanimate again (reanimated == true).
	var _kill2: bool = _fire_ready(R, foe, jackal, 0)
	_check(
		_kill2 and R.jt(jackal.get("dead")) and jackal.get("riseAt") == null and not bool(R.legionCan(jackal)),
		"reassembly case A second death: stays dark permanently (no double reassembly)"
	)

	# Case B: Unspent Fold when killed by non-weapon source clears stale fold on next-round reassembly.
	var ctx_b: Dictionary = _setup_arena(api, ["d_harvester", "d_jackal"], ["h_picket"])
	var Rb: Variant = ctx_b["R"]
	var Bb: Dictionary = ctx_b["B"] as Dictionary
	var jb: Dictionary = (ctx_b["P"] as Array)[1] as Dictionary
	var fb: Dictionary = (ctx_b["E"] as Array)[0] as Dictionary
	var _use_b: bool = bool(Rb.useAbility(jb))
	jb["hp"] = 0.0
	Rb.killUnit(jb, fb)
	var rise_sched: bool = Rb.jt(jb.get("dead")) and int(jb["riseAt"]) == 2
	Bb["round"] = 2
	var _tb2: int = int(Rb.startSideTurn("player"))
	_check(
		rise_sched and not Rb.jt(jb.get("dead")) and not Rb.jt(jb.get("fold")),
		"reassembly case B (unspent fold at non-weapon death): clears stale fold on reassembly turn"
	)


# ---------------------------------------------------------------- 4. Reduce Flashing / Reduce Motion + Battle FX/Plate
func _check_battle_scene_comfort_and_plate() -> void:
	var b: Variant = BATTLE_SCENE.instantiate()
	b.external = true
	b.args.merge({"quality": "low", "noworld": true, "no-tips": true})
	root.add_child(b)
	b.busy = true
	var sc: Dictionary = {
		"seed": 5162,
		"sector": 1,
		"admiral": "anuket",
		"fac_player": "eclipse",
		"fleet": ["d_harvester", "d_jackal"],
		"fac": "meridian",
		"enemies": ["h_picket"],
		"obj": "rout",
		"shape": "open",
		"map": "open",
		"dep": "line",
		"kind": "battle",
	}
	b.start_scenario(sc)
	while bool(b.warming):
		await process_frame
	b.busy = false
	(b.batches as Array).clear()
	b._end_opening()
	b.speed = 0.02

	var j_id: String = ""
	for u_v: Variant in (b.V["units"] as Array):
		var u_d: Dictionary = u_v as Dictionary
		if str(u_d.get("side", "")) == "player" and str(u_d.get("tpl", "")) == "d_jackal":
			j_id = str(u_d.get("id", ""))
			break
	_check(j_id != "", "battle scene instantiated with Eclipse d_jackal unit (%s)" % j_id)
	if j_id == "":
		b.queue_free()
		await process_frame
		return

	# Plate.FOLDED status bit tracks rules unit["fold"] live.
	var j_rule: Dictionary = b.api.unit(j_id) as Dictionary
	j_rule["fold"] = true
	var flags_on: int = BattleScript.plate_status(b.api.R, j_rule)
	j_rule["fold"] = false
	var flags_off: int = BattleScript.plate_status(b.api.R, j_rule)
	_check(
		(flags_on & ShipPlate.FOLDED) != 0 and (flags_off & ShipPlate.FOLDED) == 0,
		"BattleScript.plate_status toggles ShipPlate.FOLDED bit accurately with unit.fold"
	)

	var combos: Array = [
		[false, false],
		[true, false],
		[false, true],
		[true, true],
	]
	for pair_v: Variant in combos:
		var pair: Array = pair_v as Array
		var motion: bool = bool(pair[0])
		var flashing: bool = bool(pair[1])
		b.set_comfort(motion, flashing, 0.0)
		var tag: String = "comfort(motion=%s,flashing=%s)" % [str(motion), str(flashing)]
		var all_calm_ok: bool = true
		for sv_v: Variant in (b.views as Dictionary).values():
			if is_instance_valid(sv_v) and bool(sv_v.calm) != motion:
				all_calm_ok = false
				break
		var gfx_ok: bool = true
		if b.gfx != null:
			b.gfx.dstate["hit_logging"] = true
			b.gfx.dstate["hit_log"] = []
			var want_calm: float = 0.6 if flashing else 1.0
			gfx_ok = bool(b.gfx.reduce_motion) == motion \
				and bool(b.gfx.reduce_flashing) == flashing \
				and is_equal_approx(FxSpecial._calm(b.gfx), want_calm)
		_check(
			bool(b.reduce_motion) == motion and bool(b.reduce_flashing) == flashing
			and bool(b.hud.comms_still) == motion and all_calm_ok and gfx_ok,
			tag + ": propagates Reduce Motion and Reduce Flashing to battle, HUD, ShipViews, and FxSpecial._calm"
		)

		b._reset_batch_callouts()
		(b.floats as Array).clear()
		await b._play_event({"t": "ability", "unit": j_id, "ab": "phase", "hex": null})
		var ghost_nodes: Array = b.gfx.find_children("fx_warp_echo*", "", true, false) if b.gfx != null else []
		_check(
			(not motion) or ghost_nodes.is_empty(),
			tag + ": phase ability playback respects reduce_motion ghost suppression (ghosts=%d)" % ghost_nodes.size()
		)

		b._reset_batch_callouts()
		(b.floats as Array).clear()
		var hp_now: float = float((b.VU[j_id] as Dictionary).get("hp", 50.0))
		await b._play_event({"t": "death_save", "unit": j_id, "kind": "fold_miss", "hp": hp_now})
		var saw_folded_float: bool = (b.floats as Array).any(func(f_v: Variant) -> bool:
			var f: Dictionary = f_v as Dictionary
			return str((f["lbl"] as Label).text) == "Folded!"
		)
		var saw_fold_cue: bool = true
		if b.gfx != null:
			var hlog: Array = b.gfx.dstate.get("hit_log", []) as Array
			saw_fold_cue = hlog.any(func(r_v: Variant) -> bool:
				var r: Dictionary = r_v as Dictionary
				return str(r.get("what", "")) == "status_apply" and str(r.get("status", "")) == "fold"
			)
		_check(
			saw_folded_float and saw_fold_cue,
			tag + ": fold_miss emits Folded! float and logs status_apply(fold) FX cue"
		)

		# Consolidated Eclipse revival batch produces 1 float under every comfort setting.
		b._reset_batch_callouts()
		(b.floats as Array).clear()
		var vu_j: Dictionary = b.VU[j_id] as Dictionary
		var rev_batch: Array = [
			{"t": "risen", "unit": j_id, "q": int(vu_j["q"]), "r": int(vu_j["r"])},
			{"t": "death_save", "unit": j_id, "kind": "reanimate", "hp": 32.0},
			{"t": "float", "unit": j_id, "text": "Reassembled", "color": "#ddc4ff", "dy": -30.0},
		]
		await b._play_batch({"events": rev_batch, "view": b.V})
		_check(
			(b.floats as Array).size() == 1,
			tag + ": Eclipse revival consolidates risen + death_save(reanimate) + float to 1 callout"
		)

	var unknown: Dictionary = b.get_meta("unknown_events", {}) as Dictionary
	_check(unknown.is_empty(), "battle scene Phase Fold playback produced zero unknown_events (%s)" % str(unknown))

	b.queue_free()
	await process_frame


# ---------------------------------------------------------------- 5. Deterministic seeded multi-round & snapshot parity
func _drive_seeded_rounds(api: BattleAPI, target_round: int) -> Dictionary:
	var events: Array = []
	var safety: int = 0
	var fold_actions: int = 0
	var fold_dodges: int = 0
	while api.phase != "over" and api.phase != "halted" and safety < 240:
		safety += 1
		var v: Dictionary = api.view()
		if int(v.get("round", 1)) >= target_round and api.phase == "player":
			break
		if api.phase == "player":
			var acted: bool = false
			for u_v: Variant in (v.get("units", []) as Array):
				var u: Dictionary = u_v as Dictionary
				if str(u.get("side", "")) != "player" or bool(u.get("dead", false)) or bool(u.get("squadron", false)):
					continue
				if bool(u.get("activated", false)):
					continue
				var uid: String = str(u.get("id", ""))
				if str(u.get("ab", "")) == "phase" and bool(u.get("abReady", false)):
					if api.ability(uid):
						fold_actions += 1
				api.ai_activate(uid)
				acted = true
				break
			if not acted:
				api.end_activation()
			var evs_p: Array = api.take_events()
			for ev_v: Variant in evs_p:
				var ev: Dictionary = ev_v as Dictionary
				if str(ev.get("t", "")) == "death_save" and str(ev.get("kind", "")) == "fold_miss":
					fold_dodges += 1
			events.append_array(evs_p)
		elif api.phase == "enemy":
			var evs_e: Array = api.step()
			for ev_v: Variant in evs_e:
				var ev: Dictionary = ev_v as Dictionary
				if str(ev.get("t", "")) == "death_save" and str(ev.get("kind", "")) == "fold_miss":
					fold_dodges += 1
			events.append_array(evs_e)
		else:
			break
	return {
		"events": events,
		"fold_actions": fold_actions,
		"fold_dodges": fold_dodges,
		"steps": safety,
	}


func _multi_round_cfg() -> Dictionary:
	return {
		"seed": 5163,
		"sector": 2,
		"admiral": "anuket",
		"fac_player": "eclipse",
		"fleet": ["d_harvester", "d_jackal", "d_scythe"],
		"fac": "eclipse",
		"enemies": ["d_harvester", "d_jackal", "d_scythe"],
		"obj": "rout",
		"shape": "open",
		"map": "open",
		"dep": "line",
		"kind": "battle",
		"relics": ["b_unsetting"],
	}


func _check_deterministic_multi_round_and_snapshot() -> void:
	var api_a: BattleAPI = _new_api()
	var api_b: BattleAPI = _new_api()
	api_a.structured_events = true
	api_b.structured_events = true
	api_a.round_saves = true
	api_b.round_saves = true
	api_a.new_battle_scenario(_multi_round_cfg())
	api_b.new_battle_scenario(_multi_round_cfg())
	var _da0: Array = api_a.take_events()
	var _db0: Array = api_b.take_events()

	# Drive to start of Round 2 and capture round-start snapshot.
	var r2_a: Dictionary = _drive_seeded_rounds(api_a, 2)
	var r2_b: Dictionary = _drive_seeded_rounds(api_b, 2)
	var snap: Dictionary = api_a.take_round_snapshot()
	_check(
		api_a.halted == "" and api_b.halted == ""
		and JSON.stringify(r2_a["events"]) == JSON.stringify(r2_b["events"])
		and JSON.stringify(api_a.view()) == JSON.stringify(api_b.view())
		and int(api_a.R.rng.rng_s) == int(api_b.R.rng.rng_s),
		"seeded multi-round R1->R2: two runs match byte-for-byte (rng=%d)" % int(api_a.R.rng.rng_s)
	)

	# Restore snapshot into api_c and continue through Round 5 alongside api_a and api_b.
	var api_c: BattleAPI = _new_api()
	api_c.structured_events = true
	var snap_ok: bool = not snap.is_empty()
	if snap_ok:
		var rest_err: String = api_c.restore_round(
			snap["bytes"] as PackedByteArray,
			int(snap["size"]),
			str(snap["fp"])
		)
		snap_ok = rest_err == ""
		var _dc0: Array = api_c.take_events()
	_check(snap_ok, "round snapshot capture and restore_round() succeed cleanly at R2")

	var r5_a: Dictionary = _drive_seeded_rounds(api_a, 5)
	var r5_b: Dictionary = _drive_seeded_rounds(api_b, 5)
	var r5_c: Dictionary = _drive_seeded_rounds(api_c, 5) if snap_ok else {}
	var total_fold_activity: int = int(r2_a["fold_actions"]) + int(r5_a["fold_actions"]) \
		+ int(r2_a["fold_dodges"]) + int(r5_a["fold_dodges"])
	_check(
		api_a.halted == "" and api_b.halted == ""
		and JSON.stringify(r5_a["events"]) == JSON.stringify(r5_b["events"])
		and JSON.stringify(api_a.view()) == JSON.stringify(api_b.view())
		and int(api_a.R.rng.rng_s) == int(api_b.R.rng.rng_s)
		and total_fold_activity > 0,
		"seeded multi-round R2->R5: byte-identical event streams, views, RNG, and fold activity (%d)" % total_fold_activity
	)
	if snap_ok:
		_check(
			api_c.halted == ""
			and JSON.stringify(r5_c["events"]) == JSON.stringify(r5_a["events"])
			and JSON.stringify(api_c.view()) == JSON.stringify(api_a.view())
			and int(api_c.R.rng.rng_s) == int(api_a.R.rng.rng_s),
			"round snapshot parity: restored battle reproduces R2->R5 events, final view, and RNG identically"
		)
