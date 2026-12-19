extends RefCounted
## Unified battle camera arbitrator (issue 4129, #028).
## Mediates every automated camera takeover in battle.gd under a single priority ladder:
##   USER_MANUAL > KILL_BOSS > ARRIVAL > SHOT_CUT > FOLLOW
## Enforces manual-input respect cooldowns, per-activation and per-turn routine cut-in
## budgets, minimum cooldowns between routine shot cuts, outcome gating against all-miss
## or 100%-PD-intercepted volleys, and shot-chain coalescing across multi-weapon salvos.

enum Priority {
	NONE = 0,
	FOLLOW = 10,
	SHOT_CUT = 20,
	ARRIVAL = 30,
	KILL_BOSS = 40,
	USER_MANUAL = 50,
}

const USER_COOLDOWN_S := 3.0
const SHOT_CUT_COOLDOWN_S := 4.0
const MAX_SHOT_CUTS_PER_ACTIVATION := 1
const MAX_SHOT_CUTS_PER_TURN := 2

var active_priority: Priority = Priority.NONE
var active_owner := ""
var manual_until := -INF
var last_shot_cut_end := -INF
var activation_shot_cuts := 0
var turn_shot_cuts := 0
var current_round := -1
var current_activation := ""

# Active shot-chain state so multi-weapon volleys from one ship hold or smoothly reframe
# instead of bouncing through return_from_cut() and recomputing azimuth +/- 180 deg.
var chain_attacker := ""
var chain_target := ""
var chain_kind := ""
var chain_active := false


func reset() -> void:
	active_priority = Priority.NONE
	active_owner = ""
	manual_until = -INF
	last_shot_cut_end = -INF
	activation_shot_cuts = 0
	turn_shot_cuts = 0
	current_round = -1
	current_activation = ""
	_clear_chain()


func _clear_chain() -> void:
	chain_attacker = ""
	chain_target = ""
	chain_kind = ""
	chain_active = false


func begin_round(round_num: int) -> void:
	if round_num != current_round:
		current_round = round_num
		turn_shot_cuts = 0
		activation_shot_cuts = 0
		current_activation = ""
		_clear_chain()


func begin_turn(round_num := -1) -> void:
	if round_num >= 0 and round_num != current_round:
		begin_round(round_num)
		return
	activation_shot_cuts = 0
	current_activation = ""
	_clear_chain()


func begin_activation(unit_id: String, _side := "") -> void:
	current_activation = unit_id
	activation_shot_cuts = 0
	if chain_active and chain_attacker != unit_id:
		_clear_chain()


func notify_manual(now: float, cooldown := USER_COOLDOWN_S) -> void:
	manual_until = maxf(manual_until, now + maxf(cooldown, 0.0))
	active_priority = Priority.USER_MANUAL
	active_owner = "manual"
	_clear_chain()


func manual_active(now: float) -> bool:
	return now < manual_until


func effective_priority(now: float) -> Priority:
	if manual_active(now):
		return Priority.USER_MANUAL
	if active_priority == Priority.USER_MANUAL:
		active_priority = Priority.NONE
		active_owner = ""
	return active_priority


func can_acquire(priority: Priority, now: float, allow_same := false) -> bool:
	var cur := effective_priority(now)
	if priority == Priority.USER_MANUAL:
		return true
	if cur == Priority.USER_MANUAL:
		return false
	if allow_same:
		return int(priority) >= int(cur)
	return int(priority) > int(cur) or cur == Priority.NONE


func request_follow(owner: String, now: float) -> bool:
	if not can_acquire(Priority.FOLLOW, now, true):
		return false
	active_priority = Priority.FOLLOW
	active_owner = owner
	return true


func can_follow(now: float) -> bool:
	return can_acquire(Priority.FOLLOW, now, true)


func release_follow(owner := "") -> void:
	if active_priority == Priority.FOLLOW and (owner == "" or active_owner == owner):
		active_priority = Priority.NONE
		active_owner = ""


func request_arrival(now: float, owner := "arrival") -> bool:
	if not can_acquire(Priority.ARRIVAL, now, true):
		return false
	_clear_chain()
	active_priority = Priority.ARRIVAL
	active_owner = owner
	return true


func release_arrival() -> void:
	if active_priority == Priority.ARRIVAL:
		active_priority = Priority.NONE
		active_owner = ""


func request_kill_boss(now: float, owner := "kill") -> bool:
	if not can_acquire(Priority.KILL_BOSS, now, true):
		return false
	_clear_chain()
	active_priority = Priority.KILL_BOSS
	active_owner = owner
	return true


func release_kill_boss() -> void:
	if active_priority == Priority.KILL_BOSS:
		active_priority = Priority.NONE
		active_owner = ""


func release_cut(now: float, count_cooldown := true) -> void:
	var was_shot := active_priority == Priority.SHOT_CUT or chain_active
	if was_shot and count_cooldown:
		last_shot_cut_end = now
	if active_priority in [Priority.SHOT_CUT, Priority.KILL_BOSS]:
		active_priority = Priority.NONE
		active_owner = ""
	_clear_chain()


# Outcome gating (#028): never hijack the camera for torpedoes 100% intercepted by point defense
# or all-miss routine volleys. Allows meaningful hits, kills, or burst splashes that deal damage.
static func shot_outcome_allows_cut(kind: String, shots: Array, pd_count: int, hits: Array,
		kills_target := false, burst := false) -> bool:
	if kind in ["kill", "nova"]:
		return true
	var landed := 0
	for s in shots:
		if bool(s):
			landed += 1
	var total_dmg := 0.0
	var any_crit := false
	var any_lock := false
	for h in hits:
		if not (h is Dictionary):
			continue
		var sh_v: Variant = h.get("shield", 0.0)
		var hl_v: Variant = h.get("hull", 0.0)
		total_dmg += (float(sh_v) if sh_v != null else 0.0) + (float(hl_v) if hl_v != null else 0.0)
		if bool(h.get("crit", false)):
			any_crit = true
		if bool(h.get("regenLock", false)):
			any_lock = true
	var effective_hits := maxi(landed, hits.size())
	# Torpedoes or rockets 100% intercepted by point defense never get a chase cut-in.
	if kind == "torp" and effective_hits == 0 and pd_count > 0:
		return false
	# All-miss routine volleys (unless a Spread Pattern burst actually damaged something) never cut in.
	if effective_hits == 0:
		return burst and (total_dmg > 0.0 or not hits.is_empty())
	if kills_target:
		return true
	# A zero-damage, non-crit, non-lock routine battery volley is not worth hijacking the camera.
	if kind == "volley" and total_dmg <= 0.0 and not any_crit and not any_lock and not shots.is_empty() and not hits.is_empty():
		return false
	return true


# Decide how a shot cut request should proceed:
#   "deny"   - do not cut in (lower priority, manual cooldown, outcome gated, or over budget/cooldown)
#   "enter"  - start a fresh shot cut-in (spends activation/turn budget)
#   "hold"   - same ship firing another weapon at the same target: keep current cut pose
#   "reframe"- same ship firing another weapon at a new target: smoothly reframe without azimuth flip
func request_shot_cut(kind: String, attacker_id: String, target_id: String, now: float,
		shots: Array, pd_count: int, hits: Array, kills_target := false,
		burst := false, routine := true) -> String:
	var priority := Priority.KILL_BOSS if kind in ["kill", "nova"] else Priority.SHOT_CUT
	if not can_acquire(priority, now, true):
		return "deny"
	# Active shot-chain continuation for the same firing ship: hold or gently reframe instead of
	# cancelling return_from_cut() mid-spin and recomputing azimuth +/- 180 deg.
	if chain_active and chain_attacker == attacker_id and active_priority == Priority.SHOT_CUT:
		if not shot_outcome_allows_cut(kind, shots, pd_count, hits, kills_target, burst):
			return "hold"
		var mode := "hold" if chain_target == target_id else "reframe"
		chain_target = target_id
		chain_kind = kind
		return mode
	if not shot_outcome_allows_cut(kind, shots, pd_count, hits, kills_target, burst):
		return "deny"
	if routine and priority == Priority.SHOT_CUT and not kills_target:
		if activation_shot_cuts >= MAX_SHOT_CUTS_PER_ACTIVATION:
			return "deny"
		if turn_shot_cuts >= MAX_SHOT_CUTS_PER_TURN:
			return "deny"
		if now - last_shot_cut_end < SHOT_CUT_COOLDOWN_S:
			return "deny"
		activation_shot_cuts += 1
		turn_shot_cuts += 1
	active_priority = priority
	active_owner = attacker_id
	if priority == Priority.SHOT_CUT:
		chain_active = true
		chain_attacker = attacker_id
		chain_target = target_id
		chain_kind = kind
	else:
		_clear_chain()
	return "enter"


func is_chain_active_for(attacker_id: String) -> bool:
	return chain_active and chain_attacker == attacker_id and active_priority == Priority.SHOT_CUT
