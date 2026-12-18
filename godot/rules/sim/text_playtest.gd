extends SceneTree
## Headless Text-Mode Playtest Bridge (#4049 Track C).
## Runs real Campaign + BattleAPI decisions turn-by-turn across separate CLI invocations,
## persisting exact live state via BattleSnapshot and logging every decision + rating to JSONL.
##
## Usage:
##   godot --headless --path godot --script res://rules/sim/text_playtest.gd -- <cmd> [options]
## Commands:
##   start   --state <path> --seed <int> [--faction voidsworn] [--admiral vex]
##           [--difficulty standard|veteran] [--persona <label>] [--mode interactive|auto-battle]
##           [--setup] [--no-teaching] [--balance-pack pkg3a|1|0]
##   step    --state <path> --pick <idx> [--why "..."] [--alts "..."] [--confusion "..."]
##           [--mode interactive|auto-battle]
##   show    --state <path>
##   rate    --state <path> --checkpoint <sector1|sector2|sector3|end>
##           --hook <1..5> --worthwhile <1..5> [--notes "..."]
##   summary --state <path>
## Legacy --balance-pack and BALANCE_PACK values all use the tuned defaults.

@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "shadowed_variable", "shadowed_variable_base_class", "shadowed_global_identifier", "unused_variable", "unused_parameter", "integer_division", "narrowing_conversion", "confusable_local_declaration", "confusable_local_usage", "return_value_discarded", "incompatible_ternary")

const View = preload("res://campaign/campaign_view.gd")
const CampaignScript = preload("res://campaign/campaign.gd")
const BattleAPIScript = preload("res://rules/battle_api.gd")
const BattleSnap = preload("res://rules/battle_snapshot.gd")
const MapIntelScript = preload("res://ui/campaign/map_intel.gd")
const PreviewOp = preload("res://campaign/preview_op.gd")
const ThreatPreview = preload("res://rules/threat_preview.gd")
const StoryScript = preload("res://story/story.gd")
const SaveRename = preload("res://campaign/save_rename.gd")   # R589: the Wave 3 Hunter key rename for old bridge states

const FactionIds = preload("res://rules/faction_ids.gd")   # R590: old faction ids in states and on the command line
# 2: R589 (Wave 3) renamed the Hunter keys; a version 1 state loads through _wave3_rename.
# 3: R590 (Wave 3.2) renamed the faction ids; a version 1 or 2 state loads through _wave3_factions.
const BRIDGE_VERSION := 3
const OLD_BATTLE_STATE := "state file from an older build; start a new playtest"
const MAX_ENEMY_STEPS := 160
const MAX_AUTO_ADVANCE := 24
const MAX_AUTO_BATTLE_STEPS := 900
const MAX_RECAP_LINES := 10
const VALID_CHECKPOINTS := ["sector1", "sector2", "sector3", "end"]
const DIR_NAMES := ["E", "SE", "SW", "W", "NW", "NE"]
const QUAD_NAMES := ["prow", "stbd", "rear", "port"]
const SEC_LABELS := {"prow": "Prow/weapons", "mid": "Mid/shields", "eng": "Engines"}

var C = null
var api = null
var story = null
var _rules_cache = BattleAPIScript.TableCache.new()
var _meta: Dictionary = {}
var _recap: Array = []


func _init() -> void:
	var code := _main()
	_cleanup()
	quit(code)


func _cleanup() -> void:
	if C != null:
		C.flush_async_saves()
	if story != null and is_instance_valid(story):
		story.free()
		story = null


func _main() -> int:
	var raw_args := OS.get_cmdline_user_args()
	if raw_args.is_empty():
		_print_usage()
		return 1
	var cmd := str(raw_args[0]).to_lower()
	var parsed := _parse_args(raw_args.slice(1))
	if parsed.has("_error"):
		printerr("Argument error: " + str(parsed["_error"]))
		return 1
	match cmd:
		"start":
			return _cmd_start(parsed)
		"step":
			return _cmd_step(parsed)
		"show":
			return _cmd_show(parsed)
		"rate":
			return _cmd_rate(parsed)
		"summary":
			return _cmd_summary(parsed)
		"help", "-h", "--help":
			_print_usage()
			return 0
		_:
			printerr("Unknown command: " + cmd)
			_print_usage()
			return 1


func _print_usage() -> void:
	print("Usage: text_playtest.gd -- <start|step|show|rate|summary> [flags]")
	print("  start   --state <path> --seed <int> [--faction voidsworn] [--admiral vex]")
	print("          [--difficulty standard|veteran] [--persona <label>]")
	print("          [--mode interactive|auto-battle] [--setup] [--no-teaching]")
	print("  step    --state <path> --pick <idx> [--why \"...\"] [--alts \"...\"] [--confusion \"...\"]")
	print("          [--mode interactive|auto-battle]")
	print("  show    --state <path>")
	print("  rate    --state <path> --checkpoint <sector1|sector2|sector3|end>")
	print("          --hook <1..5> --worthwhile <1..5> [--notes \"...\"]")
	print("  summary --state <path>")


# Issue 4049 Package 3A: a retreat moves the Hunter's clock at his own rate (read only).
func _retreat_clock_note() -> String:
	if not (C.hunterRead() is Dictionary): return ""
	var step := float(C.hunterClockProjection(1)["delta"])
	return (" | Hunter clock +" + C.numstr(step)) if step > 0.0 else ""


func _parse_args(args: PackedStringArray) -> Dictionary:
	var out := {}
	var i := 0
	var bool_flags := {"setup": true, "no-teaching": true, "help": true}
	while i < args.size():
		var tok := str(args[i])
		if not tok.begins_with("--"):
			return {"_error": "Unexpected positional argument: " + tok}
		var key := tok.substr(2)
		var eq := key.find("=")
		if eq >= 0:
			out[key.substr(0, eq)] = key.substr(eq + 1)
			i += 1
			continue
		if bool_flags.has(key):
			out[key] = true
			i += 1
			continue
		if i + 1 >= args.size():
			return {"_error": "Missing value for flag --" + key}
		out[key] = str(args[i + 1])
		i += 2
	return out


func _norm_path(p: String) -> String:
	return p.replace("\\", "/")


func _log_path_for(state_path: String) -> String:
	return _norm_path(state_path) + ".log.jsonl"


# ======================= campaign & battle initialization =======================

func _new_campaign() -> String:
	C = CampaignScript.new()
	var err: String = C.load_tables()
	if err != "":
		return err
	C.persist_on = false
	C.fixed_clock = true
	C.playtest_default = false
	C.battle_mode = "external"
	C.battle_setup = _on_battle_setup
	return ""


func _attach_story(bind_arcs_now: bool) -> void:
	if story != null and is_instance_valid(story):
		story.free()
	story = StoryScript.new()
	story.prompt_rename = false
	story.career.persist = false
	story.attach(C, false)
	if bind_arcs_now:
		C.bind_story_arcs(story)
	else:
		C.arc_source = story.arc_beat
		C.arc_chose_cb = story.arc_chose
		C.arc_end_cb = story.arc_end


func _on_battle_setup(run: Dictionary, cfg: Dictionary) -> Dictionary:
	api = BattleAPIScript.new()
	var err: String = api.load_rules(BattleAPIScript.TABLES_PATH, _rules_cache)
	if err != "":
		printerr("Battle rules load failed: " + err)
		return {}
	api.hard_stop = true
	api.human_handoff = true
	api.interactive_deployment = false
	api.round_saves = false
	api.set_ai_level(str(_meta.get("difficulty", "standard")))
	api.R.META = C.META
	api.new_battle(run, cfg)
	if api.phase == "halted":
		printerr("Battle setup halted: " + str(api.halted))
		return {}
	# Drain initial setup events into recap context
	var evs: Array = api.take_events()
	_append_battle_recap(evs)
	return api.R.B


func _default_admiral_for(fac: String) -> String:
	for id in C.ADMIRALS.keys():
		var a: Dictionary = C.ADMIRALS[id]
		if str(a.get("fac", "sunward")) == fac and float(C.z0(a.get("cost"))) <= 0.0:
			return str(id)
	for id in C.ADMIRALS.keys():
		if str(C.ADMIRALS[id].get("fac", "sunward")) == fac:
			return str(id)
	return "vex"


# ======================= CLI command handlers =======================

func _cmd_start(args: Dictionary) -> int:
	if not args.has("state") or str(args["state"]).strip_edges().is_empty():
		printerr("start requires --state <path>")
		return 1
	var state_path := _norm_path(str(args["state"]).strip_edges())
	var seed_val := 1
	if args.has("seed"):
		if not str(args["seed"]).is_valid_int():
			printerr("--seed must be an integer, got: " + str(args["seed"]))
			return 1
		seed_val = int(args["seed"])

	var err := _new_campaign()
	if err != "":
		printerr("Campaign init failed: " + err)
		return 1

	var fac := FactionIds.canon(str(args.get("faction", "sunward")).strip_edges().to_lower())   # R590: old ids still accepted
	if not C.RUN_FACTIONS.has(fac):
		printerr("Unknown --faction '%s'. Valid: %s" % [fac, ", ".join(PackedStringArray(C.RUN_FACTIONS))])
		return 1

	var adm := str(args.get("admiral", "")).strip_edges().to_lower()
	if adm.is_empty():
		adm = _default_admiral_for(fac)
	elif not C.ADMIRALS.has(adm):
		printerr("Unknown --admiral '%s'" % adm)
		return 1

	var diff := str(args.get("difficulty", "standard")).strip_edges().to_lower()
	if diff not in ["standard", "veteran"]:
		printerr("--difficulty must be standard or veteran, got: " + diff)
		return 1

	var mode := str(args.get("mode", "interactive")).strip_edges().to_lower()
	if mode not in ["interactive", "auto-battle"]:
		printerr("--mode must be interactive or auto-battle, got: " + mode)
		return 1

	var persona := str(args.get("persona", "")).strip_edges()
	var teaching := not bool(args.get("no-teaching", false))
	var start_at_setup := bool(args.get("setup", false))
	var raw_pack := str(args.get("balance-pack", OS.get_environment("BALANCE_PACK")))
	if not preload("res://rules/sim/sim_run.gd").valid_balance_pack(raw_pack):
		printerr("--balance-pack (or BALANCE_PACK) must be pkg3a, 1 or 0, got: " + raw_pack)
		return 1

	# Fresh zero-meta profile
	C.META = C.defaultMeta()
	C.META["backfilled"] = 1
	C.META["wonFix41"] = 1
	if not C.admiralOwned(adm):
		C.META["admirals"][adm] = true
	C.seed_rng(seed_val & 0xFFFFFFFF)
	C.picked_faction = fac
	C.picked_admiral = adm
	_attach_story(true)
	C.set_teaching_tips(teaching)

	_meta = {
		"version": BRIDGE_VERSION,
		"seed": seed_val,
		"faction": fac,
		"admiral": adm,
		"difficulty": diff,
		"persona": persona,
		"mode": mode,
		"teaching": teaching,
		"step_num": 0,
		"focus_ship_id": "",
		"run_ended": false,
		"run_result": "",
		"last_recap": [],
		"saved_options": [],
		"state_path": state_path,
		"log_path": _log_path_for(state_path),
	}
	_recap = []

	if start_at_setup:
		C.admiralScreen()
	else:
		C.act("startRun")
		if C.RUN == null:
			printerr("Failed to start campaign run for faction=%s admiral=%s" % [fac, adm])
			return 1

	_drain_toasts()
	_advance_non_interactive(mode)

	# Initialize JSONL log cleanly
	var log_path := _log_path_for(state_path)
	var mk_err := _ensure_parent_dir(log_path)
	if mk_err != "":
		printerr(mk_err)
		return 1
	var lf := FileAccess.open(log_path, FileAccess.WRITE)
	if lf == null:
		printerr("Cannot initialize log file: " + log_path)
		return 1
	var start_rec := {
		"record_type": "start",
		"seed": seed_val,
		"faction": fac,
		"admiral": adm,
		"difficulty": diff,
		"persona": persona,
		"mode": mode,
		"teaching": teaching,
	}
	lf.store_line(JSON.stringify(start_rec))
	lf.flush()
	lf.close()

	var frame := _build_current_frame()
	_meta["saved_options"] = frame["options"]
	_meta["last_recap"] = _recap.duplicate()
	var save_err := _save_state(state_path)
	if save_err != "":
		printerr(save_err)
		return 1

	_print_frame(frame, _recap, state_path)
	return 0


func _cmd_show(args: Dictionary) -> int:
	if not args.has("state"):
		printerr("show requires --state <path>")
		return 1
	var state_path := _norm_path(str(args["state"]).strip_edges())
	var load_err := _load_state(state_path)
	if load_err != "":
		printerr(load_err)
		return 1
	var frame := _build_current_frame()
	var recap: Array = _meta.get("last_recap", [])
	_print_frame(frame, recap, state_path)
	return 0


func _cmd_step(args: Dictionary) -> int:
	if not args.has("state"):
		printerr("step requires --state <path>")
		return 1
	if not args.has("pick") or not str(args["pick"]).is_valid_int():
		printerr("step requires integer --pick <idx>")
		return 1
	var state_path := _norm_path(str(args["state"]).strip_edges())
	var pick_idx := int(args["pick"])
	var why_txt := str(args.get("why", ""))
	var alts_txt := str(args.get("alts", ""))
	var confusion_txt := str(args.get("confusion", ""))
	var mode_override := str(args.get("mode", "")).strip_edges().to_lower()
	if mode_override != "" and mode_override not in ["interactive", "auto-battle"]:
		printerr("--mode must be interactive or auto-battle, got: " + mode_override)
		return 1

	var load_err := _load_state(state_path)
	if load_err != "":
		printerr(load_err)
		return 1

	if bool(_meta.get("run_ended", false)):
		printerr("Run has already ended (%s). Use 'rate' or 'summary'." % str(_meta.get("run_result", "ended")))
		return 1

	var opts: Array = _meta.get("saved_options", [])
	if opts.is_empty():
		var rebuilt := _build_current_frame()
		opts = rebuilt["options"]
	if pick_idx < 0 or pick_idx >= opts.size():
		printerr("Invalid --pick %d (legal range: 0..%d)" % [pick_idx, maxi(0, opts.size() - 1)])
		return 1

	var chosen: Dictionary = opts[pick_idx]
	var step_num := int(_meta.get("step_num", 0)) + 1
	var phase_before := _current_phase_tag()
	var screen_before := _current_screen_kind()
	var opt_labels: Array = []
	for o in opts:
		opt_labels.append(str(o.get("label", "")))

	var decision_rec := {
		"record_type": "decision",
		"step_num": step_num,
		"phase": phase_before,
		"screen_kind": screen_before,
		"options_count": opts.size(),
		"option_labels": opt_labels,
		"picked_idx": pick_idx,
		"picked_label": str(chosen.get("label", "")),
		"why": why_txt,
		"alts": alts_txt,
		"confusion": confusion_txt,
		"sector": _current_sector(),
		"jump": _current_jump(),
		"credits": _current_funds_int(),
		"fleet_hp_pct": _current_fleet_hp_pct(),
		"battle_round": int(api.R.B.get("round", 0)) if (api != null and api.R != null and api.R.B is Dictionary) else 0,
		"persona": str(_meta.get("persona", "")),
	}

	_recap = []
	var exec_mode := mode_override if mode_override != "" else str(_meta.get("mode", "interactive"))
	if mode_override == "interactive":
		_meta["mode"] = "interactive"

	var exec_err := ""
	if chosen.get("domain") == "battle":
		exec_err = _execute_battle_option(chosen, exec_mode)
	else:
		exec_err = _execute_campaign_option(chosen)
	if exec_err != "":
		printerr("Action failed: " + exec_err)
		return 1

	_drain_toasts()
	_advance_non_interactive(exec_mode)

	# Keep faction/admiral metadata synced if player switched at setup screen
	if C.RUN is Dictionary:
		_meta["faction"] = str(C.RUN.get("fac", _meta["faction"]))
		_meta["admiral"] = str(C.RUN.get("admiral", _meta["admiral"]))
	else:
		_meta["faction"] = str(C.picked_faction)
		_meta["admiral"] = str(C.picked_admiral)
	_meta["step_num"] = step_num

	var log_err := _append_jsonl(_log_path_for(state_path), decision_rec)
	if log_err != "":
		printerr(log_err)
		return 1

	var next_frame := _build_current_frame()
	_meta["saved_options"] = next_frame["options"]
	_meta["last_recap"] = _recap.duplicate()
	var save_err := _save_state(state_path)
	if save_err != "":
		printerr(save_err)
		return 1

	_print_frame(next_frame, _recap, state_path)
	return 0


func _cmd_rate(args: Dictionary) -> int:
	if not args.has("state"):
		printerr("rate requires --state <path>")
		return 1
	var checkpoint := str(args.get("checkpoint", "")).strip_edges().to_lower()
	if checkpoint not in VALID_CHECKPOINTS:
		printerr("--checkpoint must be one of: %s" % ", ".join(PackedStringArray(VALID_CHECKPOINTS)))
		return 1
	if not args.has("hook") or not str(args["hook"]).is_valid_int():
		printerr("rate requires integer --hook <1..5>")
		return 1
	if not args.has("worthwhile") or not str(args["worthwhile"]).is_valid_int():
		printerr("rate requires integer --worthwhile <1..5>")
		return 1
	var hook_val := int(args["hook"])
	var worth_val := int(args["worthwhile"])
	if hook_val < 1 or hook_val > 5 or worth_val < 1 or worth_val > 5:
		printerr("--hook and --worthwhile must be between 1 and 5")
		return 1
	var notes := str(args.get("notes", ""))

	var state_path := _norm_path(str(args["state"]).strip_edges())
	var load_err := _load_state(state_path)
	if load_err != "":
		printerr(load_err)
		return 1

	var rating_rec := {
		"record_type": "rating",
		"checkpoint": checkpoint,
		"hook": hook_val,
		"worthwhile": worth_val,
		"notes": notes,
		"step_num": int(_meta.get("step_num", 0)),
		"sector": _current_sector(),
		"jump": _current_jump(),
		"credits": _current_funds_int(),
		"fleet_hp_pct": _current_fleet_hp_pct(),
		"persona": str(_meta.get("persona", "")),
	}
	var log_err := _append_jsonl(_log_path_for(state_path), rating_rec)
	if log_err != "":
		printerr(log_err)
		return 1

	print("RATING_SAVED: checkpoint=%s hook=%d/5 worthwhile=%d/5 step=%d" % [
		checkpoint, hook_val, worth_val, int(_meta.get("step_num", 0))
	])
	if not notes.is_empty():
		print("  Notes: " + notes)
	return 0


func _cmd_summary(args: Dictionary) -> int:
	if not args.has("state"):
		printerr("summary requires --state <path>")
		return 1
	var state_path := _norm_path(str(args["state"]).strip_edges())
	var load_err := _load_state(state_path)
	if load_err != "":
		printerr(load_err)
		return 1
	var records := _read_jsonl(_log_path_for(state_path))
	_print_summary(records, state_path)
	return 0


# ======================= persistence (live BattleSnapshot + campaign save) =======================

func _ensure_parent_dir(file_path: String) -> String:
	var dir_path := _norm_path(file_path).get_base_dir()
	if dir_path.is_empty():
		return ""
	var err := DirAccess.make_dir_recursive_absolute(dir_path)
	if err != OK:
		return "Could not create directory %s: %s" % [dir_path, error_string(err)]
	return ""


func _save_state(state_path: String) -> String:
	var mk_err := _ensure_parent_dir(state_path)
	if mk_err != "":
		return mk_err
	var live_root := {
		"v": BRIDGE_VERSION,
		"campaign": {
			"META": C.META,
			"RUN": C.RUN,
			"SAVED_RUN": C.SAVED_RUN,
			"W": C.W,
			"B": C.B,
			"UID": C.UID,
			"cur_event": C.cur_event,
			"yard_node": C.yard_node,
			"picked_admiral": C.picked_admiral,
			"picked_faction": C.picked_faction,
			"run_opt": C.run_opt,
			"map_trial_choice": C.map_trial_choice,
			"prog_tab": C.prog_tab,
			"page": C.page,
			"modal_d": C.modal_d,
			"toasts": C.toasts,
			"tel_log": C.tel_log,
			"ended": C.ended,
			"pending_battle": C.pending_battle,
			"saved_in_yard": C.saved_in_yard,
			"_aspect_setup": C._aspect_setup,
			"_launch_rng": C._launch_rng,
			"teaching_tips": C.teaching_tips,
			"rng_s": C.rng.rng_s,
		},
		"battle": null,
	}
	if api != null and api.R != null and api.R.B != null:
		live_root["battle"] = {
			"run": api.R.RUN,
			"B": api.R.B,
			"arena": api.R.ARENA,
			"cut": api.R.CUT,
			"solid": api.R.SOLID,
			"tmeta": api.R.TERRAIN_META,
			"meta": api.R.META,
			"uid": api.R.UID,
			"ai": api.R.AI_LEVEL,
			"rng": api.R.rng.rng_s,
			"deferred": api.R.deferred,
			"undo_on": api.R.UNDO_ON,
			"undo": api.R.UNDO,
			"end_cause": api.R.end_cause,
			"phase": api.phase,
			"queue": api._queue,
			"hexes": api._hexes,
			"alt": api._alt,
			"pending_start": api._pending_start,
			"c": [api._c_order, api._c_i, api._c_g, api._c_done],
			"halted": api.halted,
			"version": api.version,
			"human_handoff": api.human_handoff,
			"interactive_deployment": api.interactive_deployment,
		}

	var packed: Dictionary = BattleSnap.pack(live_root)
	if packed.has("error"):
		return "Snapshot pack failed: " + str(packed["error"])

	var envelope := {
		"format": "voidsworn-text-playtest",
		"version": BRIDGE_VERSION,
		"meta": _meta,
		"campaign_save": C.save_text(),
		"live_snapshot": {
			"fp": BattleAPIScript.snapshot_fingerprint(),
			"size": int(packed["size"]),
			"data": Marshalls.raw_to_base64(packed["bytes"]),
		},
	}
	var payload := JSON.stringify(envelope)
	var f := FileAccess.open(state_path, FileAccess.WRITE)
	if f == null:
		return "Cannot write state file %s: %s" % [state_path, error_string(FileAccess.get_open_error())]
	f.store_string(payload)
	f.flush()
	var w_err := f.get_error()
	f.close()
	if w_err != OK:
		return "Error writing state file %s: %s" % [state_path, error_string(w_err)]
	return ""


func _load_state(state_path: String) -> String:
	if not FileAccess.file_exists(state_path):
		return "State file not found: " + state_path
	var raw := FileAccess.get_file_as_string(state_path)
	var parsed = JSON.parse_string(raw)
	if not (parsed is Dictionary) or parsed.get("format") != "voidsworn-text-playtest":
		return "Invalid playtest state file: " + state_path
	if not (parsed.get("meta") is Dictionary) or not (parsed.get("live_snapshot") is Dictionary):
		return "Incomplete playtest state file: " + state_path

	var init_err := _new_campaign()
	if init_err != "":
		return "Campaign init failed: " + init_err

	_meta = parsed["meta"]
	var snap: Dictionary = parsed["live_snapshot"]
	var bytes := Marshalls.base64_to_raw(str(snap.get("data", "")))
	var unpacked: Dictionary = BattleSnap.unpack(bytes, int(snap.get("size", 0)))
	if unpacked.has("error"):
		return "Snapshot unpack failed: " + str(unpacked["error"])

	var root = unpacked["root"]
	if not (root is Dictionary) or not (root.get("campaign") is Dictionary):
		return "Snapshot root has invalid shape."

	var cs: Dictionary = root["campaign"]
	var ver = parsed.get("version", root.get("v", 1))
	var known := ver is int or ver is float
	if not known or int(ver) < BRIDGE_VERSION:
		# R589, R590: a battle in progress holds the rules' own Hunter keys and faction ids on every unit; it is refused,
		# never half renamed.
		if root.get("battle") is Dictionary or cs.get("B") != null: return OLD_BATTLE_STATE
		if not known or int(ver) < 2: _wave3_rename(cs)
		_wave3_factions(cs, _meta)
		_meta["version"] = BRIDGE_VERSION
	C.META = cs["META"]
	C.RUN = cs["RUN"]
	C.SAVED_RUN = cs["SAVED_RUN"]
	C.W = cs["W"]
	C.B = cs["B"]
	C.UID = int(cs["UID"])
	C.cur_event = cs["cur_event"]
	C.yard_node = cs["yard_node"]
	C.picked_admiral = str(cs["picked_admiral"])
	C.picked_faction = str(cs["picked_faction"])
	C.run_opt = cs["run_opt"]
	C.map_trial_choice = bool(cs["map_trial_choice"])
	C.prog_tab = str(cs["prog_tab"])
	C.page = cs["page"]
	C.modal_d = cs["modal_d"]
	C.toasts = cs["toasts"]
	C.tel_log = cs["tel_log"]
	C.ended = bool(cs["ended"])
	C.pending_battle = cs["pending_battle"]
	C.saved_in_yard = bool(cs["saved_in_yard"])
	C._aspect_setup = cs["_aspect_setup"]
	C._launch_rng = int(cs["_launch_rng"])
	C.teaching_tips = bool(cs["teaching_tips"])
	C.rng.rng_s = int(cs["rng_s"])

	# Rebind promote_after callable when restoring inside a promotions modal (issue 4049 Package 2A: one batched screen)
	if C.modal_d is Dictionary and C.modal_d.get("kind") in ["promote", "promotions"]:
		match C.page.get("kind"):
			"shipyard":
				C.promote_after = C.shipyardScreen.bind(C.yard_node)
			"fleet":
				C.promote_after = C.fleetScreen.bind(C.page["data"].get("back", "map"))
			_:
				C.promote_after = C.mapScreen

	_attach_story(false)

	var bs = root.get("battle")
	if bs is Dictionary:
		api = BattleAPIScript.new()
		var r_err: String = api.load_rules(BattleAPIScript.TABLES_PATH, _rules_cache)
		if r_err != "":
			return "Battle rules load failed: " + r_err
		api.hard_stop = true
		api.R.RUN = bs["run"]
		api.R.B = bs["B"]
		api.R.ARENA = bs["arena"]
		api.R.CUT = bs["cut"]
		api.R.SOLID = bs["solid"]
		api.R.TERRAIN_META = bs["tmeta"]
		api.R.META = bs["meta"]
		api.R.UID = int(bs["uid"])
		api.R.AI_LEVEL = str(bs["ai"])
		api.R.rng.rng_s = int(bs["rng"])
		api.R.deferred = bs["deferred"]
		api.R.UNDO_ON = bool(bs["undo_on"])
		api.R.UNDO = bs["undo"]
		api.R.end_cause = str(bs["end_cause"])
		api.R._runfx = null
		api.R._ob.clear()
		api.R.events.clear()
		api.phase = str(bs["phase"])
		api._queue = bs["queue"]
		api._hexes = bs["hexes"]
		api._alt = bool(bs["alt"])
		api._pending_start = bs["pending_start"]
		var cl: Array = bs["c"]
		api._c_order = cl[0]
		api._c_i = int(cl[1])
		api._c_g = int(cl[2])
		api._c_done = cl[3]
		api.halted = str(bs["halted"])
		api.version = int(bs["version"])
		api.human_handoff = bool(bs["human_handoff"])
		api.interactive_deployment = bool(bs["interactive_deployment"])
		api._ui_cache.clear()
		api._threat_cache.clear()
		api._ui_ver = -1
		api._threat_ver = -1
	else:
		api = null
	return ""


# R589: a bridge state written before Wave 3 names the Hunter with nem keys. Rename them as a campaign save loads them
# (godot/campaign/save_rename.gd): exact keys in the containers a state holds, nothing else.
static func _wave3_rename(cs: Dictionary) -> Array:
	var notes := []
	SaveRename.hunter_meta(cs.get("META"), notes)
	SaveRename.hunter_run(cs.get("RUN"), notes)
	SaveRename.hunter_run(cs.get("SAVED_RUN"), notes)
	if cs.get("W") is Dictionary: SaveRename.hunter_cfg(cs["W"].get("rewardCfg"), notes)
	SaveRename.hunter_cfg(cs.get("pending_battle"), notes)
	SaveRename.hunter_event(cs.get("cur_event"), notes)
	for view in [cs.get("page"), cs.get("modal_d")]:
		if view is Dictionary: SaveRename.hunter_view(view.get("data"), notes)
	return notes


# R590: a bridge state written before Wave 3.2 names factions by their old ids. The whole campaign block is renamed as a
# campaign save is (whole strings only, godot/rules/faction_ids.gd: compound ids keep their stems), and so is the meta's
# faction.
static func _wave3_factions(cs: Dictionary, meta: Dictionary) -> Array:
	var notes := []
	SaveRename.faction_tree(cs, notes, "state")
	if meta.has("faction"): meta["faction"] = FactionIds.canon(meta["faction"])
	return notes


func _append_jsonl(log_path: String, rec: Dictionary) -> String:
	var mk_err := _ensure_parent_dir(log_path)
	if mk_err != "":
		return mk_err
	var mode := FileAccess.READ_WRITE if FileAccess.file_exists(log_path) else FileAccess.WRITE
	var f := FileAccess.open(log_path, mode)
	if f == null:
		return "Cannot open log file %s: %s" % [log_path, error_string(FileAccess.get_open_error())]
	if mode == FileAccess.READ_WRITE:
		f.seek_end()
	f.store_line(JSON.stringify(rec))
	f.flush()
	var err := f.get_error()
	f.close()
	if err != OK:
		return "Error appending log file %s: %s" % [log_path, error_string(err)]
	return ""


func _read_jsonl(log_path: String) -> Array:
	var out := []
	if not FileAccess.file_exists(log_path):
		return out
	var f := FileAccess.open(log_path, FileAccess.READ)
	if f == null:
		return out
	while not f.eof_reached():
		var line := f.get_line().strip_edges()
		if line.is_empty():
			continue
		var d = JSON.parse_string(line)
		if d is Dictionary:
			out.append(d)
	f.close()
	return out


# ======================= non-interactive progression & recaps =======================

func _push_recap(line: String) -> void:
	var s := _clean_text(line)
	if s.is_empty():
		return
	if _recap.size() > 0 and _recap[_recap.size() - 1] == s:
		return
	_recap.append(s)


func _drain_toasts() -> void:
	if C == null or not (C.toasts is Array):
		return
	for t in C.toasts:
		_push_recap(str(t))
	C.toasts.clear()


func _in_live_battle() -> bool:
	return api != null and api.R != null and api.R.B != null and C.page.get("kind") == "battle" and not C.ended


func _advance_non_interactive(mode: String) -> void:
	var guard := 0
	while guard < MAX_AUTO_ADVANCE:
		guard += 1
		if C.ended:
			_meta["run_ended"] = true
			var pd: Dictionary = C.page.get("data", {}) if C.page.get("data") is Dictionary else {}
			_meta["run_result"] = "won" if bool(pd.get("victory", false)) else "lost"
			if C.modal_d is Dictionary and C.modal_d.get("kind") == "defeat_report":
				var sm: Dictionary = C.modal_d.get("data", {}).get("summary", {})
				if not sm.is_empty():
					_push_recap("Defeat after %d rounds (%d enemy ships destroyed, %d ships lost)." % [
						int(sm.get("rounds", 0)), int(sm.get("kills", 0)), (sm.get("lost", []) as Array).size()
					])
				C.act("closeModal")
			api = null
			return

		if _in_live_battle():
			if mode == "auto-battle":
				_run_auto_battle()
				_drain_toasts()
				continue
			if api.phase == "enemy":
				_advance_enemy_steps()
			if api.phase == "over" or api.phase == "halted":
				_settle_battle()
				_drain_toasts()
				continue
			return

		# Campaign pure informational 1-button modals
		if C.modal_d is Dictionary:
			var mk := str(C.modal_d.get("kind", ""))
			var md: Dictionary = C.modal_d.get("data", {})
			var acts: Array = C.modal_d.get("acts", [])
			if mk == "intro":
				var fac_n := _faction_name(str(md.get("fac", "")))
				var cond = md.get("cond")
				var cond_txt := (" | Condition: %s (%s)" % [str(cond.get("n", "")), str(cond.get("d", ""))]) if cond is Dictionary else ""
				_push_recap("Entered Sector 1 (%s space)%s." % [fac_n, cond_txt])
				if story != null:
					var sline: String = story.campaign_line()
					if sline != "":
						_push_recap(sline)
				C.act("closeModal")
				_drain_toasts()
				continue
			elif mk == "event_result":
				var ev_title := _event_title(md.get("ev", {}))
				var lines: Array = md.get("lines", [])
				if not lines.is_empty():
					var joined := " ".join(PackedStringArray(lines.map(func(x): return _clean_text(str(x)))))
					_push_recap("%s: %s" % [ev_title, joined] if ev_title != "" else joined)
				var next_act := str(acts[0][0]) if not acts.is_empty() else "closeModal"
				C.act(next_act)
				_drain_toasts()
				continue
			elif mk == "sector":
				var sec_n := _current_sector()
				var fac_n := _faction_name(str(md.get("fac", "")))
				var cond = md.get("cond")
				var cond_txt := (" | Condition: %s (%s)" % [str(cond.get("n", "")), str(cond.get("d", ""))]) if cond is Dictionary else ""
				_push_recap("Advanced to Sector %d (%s space, +3 CP cap, 40%% fleet repair)%s." % [sec_n, fac_n, cond_txt])
				var lesson := View.hunter_lesson(C, md)
				for line in lesson: _push_recap(line)
				if not lesson.is_empty() and str(md.get("adaptLine", "")) != "": _push_recap(str(md["adaptLine"]))
				var next_act := str(acts[0][0]) if not acts.is_empty() else "closeModal"
				C.act(next_act)
				_drain_toasts()
				continue
			elif mk == "victory" and not bool(md.get("finale", false)) and (md.get("wrecks", []) as Array).is_empty():
				_push_victory_recap(md)
				C.act("rewardNext")
				_drain_toasts()
				continue
		return


func _push_victory_recap(md: Dictionary) -> void:
	var sm: Dictionary = md.get("summary", {})
	var econ: Dictionary = md.get("econ", {}) if md.get("econ") is Dictionary else {}
	var pay_amt := int(round(float(econ["bio"]))) if econ.has("bio") else int(round(float(md.get("credits", 0))))
	var pay_word := "biomass" if econ.has("bio") else "credits"
	_push_recap("Battle won in %d rounds: %d enemies destroyed, +%d %s." % [
		int(sm.get("rounds", 0)), int(sm.get("kills", 0)), pay_amt, pay_word
	])
	var lost: Array = sm.get("lost", [])
	if not lost.is_empty():
		var names := []
		for l in lost:
			names.append(str(l.get("ship", "ship")))
		_push_recap("Ships lost: " + ", ".join(PackedStringArray(names)))
	if str(md.get("extra", "")) != "":
		_push_recap(str(md["extra"]))
	for wc in md.get("weaknessConfirmed", []):
		_push_recap(str(wc))


func _advance_enemy_steps() -> void:
	var guard := 0
	var all_events: Array = []
	while api != null and api.phase == "enemy" and guard < MAX_ENEMY_STEPS:
		guard += 1
		var evs: Array = api.step()
		all_events.append_array(evs)
	_append_battle_recap(all_events)


func _run_auto_battle() -> void:
	var guard := 0
	var all_events: Array = []
	var start_round := int(api.R.B.get("round", 1))
	while api != null and api.phase not in ["over", "halted"] and guard < MAX_AUTO_BATTLE_STEPS:
		guard += 1
		if int(api.R.B.get("round", 1)) > 30:
			break
		if api.phase == "deployment":
			api.pick_skill_target("")
			all_events.append_array(api.take_events())
		elif api.phase == "player":
			var ask_d: Dictionary = api.ask()
			if not ask_d.is_empty():
				var opts: Array = ask_d.get("opts", [])
				if not opts.is_empty():
					api.answer(str(opts[0]["id"]))
					all_events.append_array(api.take_events())
					continue
			var v: Dictionary = api.view()
			var next_ship = _pick_default_player_ship(v)
			if next_ship == null:
				api.end_activation()
			else:
				api.ai_activate(str(next_ship["id"]))
			all_events.append_array(api.take_events())
		elif api.phase == "enemy":
			all_events.append_array(api.step())
		else:
			break
	_append_battle_recap(all_events)
	if api != null and api.phase not in ["over", "halted"]:
		var is_boss := str(api.R.B.get("cfg", {}).get("kind", "")) == "boss"
		var forced := "loss" if is_boss else "retreat"
		_push_recap("Auto-battle reached round limit from round %d -> %s." % [start_round, forced])
		C.finish_battle(forced, api.R.B)
		api = null
		_meta["focus_ship_id"] = ""
	else:
		_settle_battle()


func _settle_battle() -> void:
	if api == null or api.R == null or api.R.B == null:
		return
	var result := "loss"
	if api.phase == "halted":
		_push_recap("Battle halted by engine error: " + str(api.halted))
		result = "loss"
	else:
		result = api.battle_result()
		if result not in ["win", "loss", "retreat"]:
			result = "loss"
	var rounds := int(api.R.B.get("round", 1))
	var b_ref = api.R.B
	api = null
	_meta["focus_ship_id"] = ""
	if result == "retreat":
		_push_recap("Fleet retreated after round %d." % rounds)
	elif result == "loss":
		_push_recap("Battle lost on round %d." % rounds)
	C.finish_battle(result, b_ref)


func _append_battle_recap(evs: Array) -> void:
	if evs.is_empty() or api == null or api.R == null or api.R.B == null:
		return
	var names := {}
	var sides := {}
	for u in api.R.B.get("units", []):
		if u is Dictionary:
			names[str(u["id"])] = str(u.get("name", u["id"]))
			sides[str(u["id"])] = str(u.get("side", ""))
	var uname := func(id) -> String:
		if id == null:
			return "Station"
		return str(names.get(str(id), str(id)))

	# Aggregate weapon hits per (attacker, target) to keep recap crisp and readable
	var volley_hits := {}   # "att->tgt" -> {att, tgt, hits, shots, sh, hull, crits, secs}
	var volley_order := []
	var flush_volleys := func():
		for k in volley_order:
			var vh: Dictionary = volley_hits[k]
			var a_tag := "[E] " if sides.get(vh["att"], "") == "enemy" else ""
			var parts := []
			if float(vh["sh"]) > 0.0:
				parts.append("-%d sh" % int(round(float(vh["sh"]))))
			if float(vh["hull"]) > 0.0:
				parts.append("-%d hull" % int(round(float(vh["hull"]))))
			var dmg_txt := ", ".join(PackedStringArray(parts)) if not parts.is_empty() else "no damage"
			var extra := ""
			if int(vh["crits"]) > 0:
				extra += " [%d CRIT]" % int(vh["crits"])
			if not (vh["secs"] as Array).is_empty():
				extra += " [DOWN: %s]" % ", ".join(PackedStringArray(vh["secs"]))
			_push_recap("%s%s fired at %s (%d/%d hits): %s%s." % [
				a_tag, uname.call(vh["att"]), uname.call(vh["tgt"]),
				int(vh["hits"]), int(vh["shots"]), dmg_txt, extra
			])
		volley_hits.clear()
		volley_order.clear()

	for e in evs:
		if not (e is Dictionary):
			continue
		var t := str(e.get("t", ""))
		match t:
			"round":
				flush_volleys.call()
				_push_recap("--- Round %d begins ---" % int(e.get("round", 1)))
			"command":
				flush_volleys.call()
				var side_s := "Player" if str(e.get("side", "")) == "player" else "Enemy"
				_push_recap("%s Command fired: %s." % [side_s, str(e.get("id", "command")).capitalize()])
			"command_warning":
				flush_volleys.call()
				_push_recap("WARNING: Enemy flagship readies Command (%s) for next round." % str(e.get("id", "")))
			"ability":
				flush_volleys.call()
				var ab_id := str(e.get("ab", ""))
				var ab_n := str(api.R.TB.ABILITIES.get(ab_id, {}).get("n", ab_id))
				_push_recap("%s activated %s." % [uname.call(e.get("unit")), ab_n])
			"order":
				flush_volleys.call()
				if str(e.get("order", "")) == "brace":
					_push_recap("%s braced for impact." % uname.call(e.get("unit")))
			"ram":
				flush_volleys.call()
				_push_recap("%s rammed %s for %d dmg (recoil %d)." % [
					uname.call(e.get("unit")), uname.call(e.get("target")),
					int(round(float(e.get("dmg", 0)))), int(round(float(e.get("recoil", 0))))
				])
			"board":
				flush_volleys.call()
				_push_recap("%s boarded %s: %s (killed %d, lost %d)." % [
					uname.call(e.get("unit")), uname.call(e.get("target")),
					str(e.get("result", "raid")), int(e.get("kill", 0)), int(e.get("loss", 0))
				])
			"fire":
				var att_id := str(e.get("unit", ""))
				var tgt_id := str(e.get("target", ""))
				var k := att_id + "->" + tgt_id
				if not volley_hits.has(k):
					volley_hits[k] = {"att": att_id, "tgt": tgt_id, "hits": 0, "shots": 0, "sh": 0.0, "hull": 0.0, "crits": 0, "secs": []}
					volley_order.append(k)
				var shots: Array = e.get("shots", [])
				volley_hits[k]["shots"] = int(volley_hits[k]["shots"]) + shots.size()
				for s in shots:
					if bool(s):
						volley_hits[k]["hits"] = int(volley_hits[k]["hits"]) + 1
			"hit":
				var att_id := str(e.get("unit", "")) if e.get("unit") != null else "station"
				var tgt_id := str(e.get("target", ""))
				var k := att_id + "->" + tgt_id
				if not volley_hits.has(k):
					volley_hits[k] = {"att": att_id, "tgt": tgt_id, "hits": 1, "shots": 1, "sh": 0.0, "hull": 0.0, "crits": 0, "secs": []}
					volley_order.append(k)
				volley_hits[k]["sh"] = float(volley_hits[k]["sh"]) + float(e.get("shield", 0))
				volley_hits[k]["hull"] = float(volley_hits[k]["hull"]) + float(e.get("hull", 0))
				if bool(e.get("crit", false)):
					volley_hits[k]["crits"] = int(volley_hits[k]["crits"]) + 1
			"section_down":
				var uid := str(e.get("unit", ""))
				var sec := str(e.get("section", "")).to_upper()
				var matched := false
				for k in volley_order:
					if volley_hits[k]["tgt"] == uid:
						if not (volley_hits[k]["secs"] as Array).has(sec):
							volley_hits[k]["secs"].append(sec)
						matched = true
						break
				if not matched:
					_push_recap("%s lost %s section!" % [uname.call(uid), sec])
			"death":
				flush_volleys.call()
				var by_s := (" (by %s)" % uname.call(e.get("by"))) if e.get("by") != null else ""
				_push_recap("DESTROYED: %s%s!" % [uname.call(e.get("unit")), by_s])
			"fled":
				flush_volleys.call()
				_push_recap("%s left the field." % uname.call(e.get("unit")))
			"risen":
				flush_volleys.call()
				_push_recap("%s reassembled and returned to battle!" % uname.call(e.get("unit")))
			"tick":
				if float(e.get("hull", 0)) > 0.0:
					_push_recap("%s took %d %s damage." % [uname.call(e.get("unit")), int(round(float(e.get("hull", 0)))), str(e.get("kind", "hazard"))])
			"pulled":
				_push_recap("%s pulled by gravity well." % uname.call(e.get("unit")))
			"log":
				var txt := str(e.get("text", ""))
				var kind := str(e.get("kind", ""))
				if kind in ["ember", "s"] or txt.contains("reinforcement") or txt.contains("Reinforcement") \
						or txt.contains("flare") or txt.contains("Flare") or txt.contains("breaks and flees") \
						or txt.contains("Weakness") or txt.contains("relay") or txt.contains("Relay"):
					flush_volleys.call()
					_push_recap(txt)
	flush_volleys.call()


# ======================= battle tactical planner =======================

func _pick_default_player_ship(v: Dictionary) -> Variant:
	var unacted := []
	for u in v.get("units", []):
		if u["side"] != "player" or bool(u["dead"]) or bool(u["squadron"]):
			continue
		if bool(u["active"]):
			return u
		if not bool(u["activated"]):
			unacted.append(u)
	if unacted.is_empty():
		return null
	var wanted := str(_meta.get("focus_ship_id", ""))
	if wanted != "":
		for u in unacted:
			if str(u["id"]) == wanted:
				return u
	return unacted[0]


func _build_battle_options() -> Dictionary:
	var v: Dictionary = api.view()
	var opts := []

	if api.phase == "deployment":
		return _build_deployment_frame(v)

	var ask_d: Dictionary = api.ask()
	if not ask_d.is_empty():
		return _build_tree_ask_frame(v, ask_d)

	var active_u = _pick_default_player_ship(v)
	if active_u == null:
		opts.append({
			"domain": "battle",
			"kind": "end_activation",
			"unit_id": "",
			"label": "Pass turn (no ready ships)",
		})
		return {"screen_kind": "battle_turn", "title": "Battle - Pass Turn", "body": [], "options": opts, "focus_unit": null, "view": v}

	var uid := str(active_u["id"])
	_meta["focus_ship_id"] = uid
	var u_raw = api.R.B["units"].filter(func(x): return x["id"] == uid)[0]
	var ui: Dictionary = api.ui_info(uid)
	var threat: Dictionary = api.threat_both()
	var tdmg: Dictionary = threat.get("dmg", {})
	var tcnt: Dictionary = threat.get("n", {})
	var cur_key := "%d,%d" % [int(active_u["q"]), int(active_u["r"])]
	var cur_threat := float(tdmg.get(cur_key, 0.0))

	# Ready non-flak weapons on active ship
	var ready_ws: Array = []
	for w in active_u["weapons"]:
		if bool(w["ready"]) and str(w["kind"]) != "flak":
			ready_ws.append(int(w["i"]))

	# Living enemy units (prioritize capital ships, bosses/flagships/transports/wounded)
	var foes: Array = []
	for e in v["units"]:
		if e["side"] == "enemy" and not bool(e["dead"]):
			foes.append(e)
	var foe_raws := {}
	for ru in api.R.B["units"]:
		if ru["side"] == "enemy" and not api.R.jt(ru.get("dead")):
			foe_raws[str(ru["id"])] = ru
	foes.sort_custom(func(a, b):
		var pa := _enemy_priority(a, active_u)
		var pb := _enemy_priority(b, active_u)
		if absf(pa - pb) > 0.001:
			return pa > pb
		return str(a["id"]) < str(b["id"])
	)

	var reach_data: Dictionary = api.compute_reach(uid)
	var states: Array = reach_data.get("states", [])
	# Always ensure staying put is evaluated even if mp == 0
	var has_stay := false
	for s in states:
		if int(s["q"]) == int(active_u["q"]) and int(s["r"]) == int(active_u["r"]) and int(s["f"]) == int(active_u["facing"]):
			has_stay = true
			break
	if not has_stay:
		states.append({"q": int(active_u["q"]), "r": int(active_u["r"]), "f": int(active_u["facing"]), "cost": 0.0, "t": 0, "move_hexes": 0, "stay": true})

	var evade_at := _evade_threshold(str(active_u["fac"]))
	var used_sig := {}

	# 1. Special close-quarters: Ram & Boarding
	if ui.get("ram") is Dictionary:
		var rm: Dictionary = ui["ram"]
		var rt_name := _unit_name_in_view(v, str(rm["target"]))
		opts.append({
			"domain": "battle",
			"kind": "ram",
			"unit_id": uid,
			"label": "Ram %s | est. %d dmg to %s, %d recoil, %d shield soak" % [
				rt_name, int(round(float(rm["dmg"]))), str(rm["section"]).to_upper(),
				int(round(float(rm["recoil"]))), int(round(float(rm["soak"])))
			],
		})

	for b in ui.get("board", []):
		var bt_name := _unit_name_in_view(v, str(b["target"]))
		var cap_tag := ", CAPTURE POSSIBLE" if bool(b.get("capture", false)) else ""
		opts.append({
			"domain": "battle",
			"kind": "board",
			"unit_id": uid,
			"target_id": str(b["target"]),
			"label": "Board %s | %d%% odds, est. %d enemy crew vs %d loss%s" % [
				bt_name, int(round(float(b["chance"]))), int(round(float(b["kill"]))),
				int(round(float(b["loss"]))), cap_tag
			],
		})

	# 2. Evaluate reachable poses for strike, flank, safe-fire, and pure maneuver plans
	var max_w_range := 0.0
	for wi in ready_ws:
		max_w_range = maxf(max_w_range, float(active_u["weapons"][wi]["range"]))

	var foe_best_strike := {}   # foe_id -> {score, st, guns, hull, sh, quad, rear, threat, n_att, cover, mh}
	var foe_best_flank := {}
	var foe_best_safe := {}

	var best_advance = null
	var best_advance_score := -1e9
	var best_obj = null
	var best_obj_score := -1e9
	var best_evasive = null
	var best_evasive_score := -1e9

	var obj_dict = v.get("obj")
	var well_dict = api.R.B.get("well")

	api.R.eval_begin()
	for st in states:
		var sq := int(st["q"])
		var sr := int(st["r"])
		var sf := int(st["f"])
		var hk := "%d,%d" % [sq, sr]
		var inc := float(tdmg.get(hk, 0.0))
		var inc_n := int(tcnt.get(hk, 0))
		var tk := str(v["terrain"].get(hk, ""))
		var in_cover := tk in ["neb", "debris"]
		var in_storm := tk == "storm" and float(active_u["shMax"]) > 0.0
		var mh := int(st.get("move_hexes", 0))
		if mh == 0 and (sq != int(active_u["q"]) or sr != int(active_u["r"])):
			mh = int(api.R.hdist({"q": sq, "r": sr}, {"q": active_u["q"], "r": active_u["r"]}))
		var well_pen := 0.0
		if well_dict is Dictionary:
			var wd := float(api.R.hdist({"q": sq, "r": sr}, well_dict))
			if wd <= float(api.R.WELL_RIM):
				well_pen = 60.0
			elif wd <= float(api.R.WELL_PULL):
				well_pen = 10.0

		var pose: Dictionary = api.R.stateView(u_raw, st)
		var is_moved := (sq != int(active_u["q"]) or sr != int(active_u["r"]) or sf != int(active_u["facing"]))

		# Offensive evaluations against top living enemies
		if not ready_ws.is_empty():
			for f_idx in range(mini(foes.size(), 5)):
				var foe: Dictionary = foes[f_idx]
				var fid := str(foe["id"])
				var foe_r = foe_raws.get(fid)
				if foe_r == null:
					continue
				var d := float(api.R.hdist(pose, foe_r))
				if d > max_w_range + 1.0:
					continue
				var bearing: Array = []
				var exp_h := 0.0
				var exp_s := 0.0
				var any_rear := false
				var hit_quad := 0
				for wi in ready_ws:
					var w_raw: Dictionary = u_raw["weapons"][wi]
					if api.R.inReach(pose, w_raw, foe_r):
						bearing.append(wi)
						var ev: Dictionary = api.R.expectedVs(pose, w_raw, foe_r)
						exp_h += float(ev["hull"])
						exp_s += float(ev["shield"])
						hit_quad = int(ev["quad"])
						if bool(ev["rear"]):
							any_rear = true
				if bearing.is_empty():
					continue

				var kill_bonus := 22.0 if exp_h >= float(foe["hp"]) else 0.0
				var dmg_val := exp_h + exp_s * 0.35 + kill_bonus
				var strike_sc := dmg_val - inc * 0.14 - float(st.get("cost", 0.0)) * 0.15 - well_pen - (4.0 if in_storm else 0.0)
				if not foe_best_strike.has(fid) or strike_sc > float(foe_best_strike[fid]["score"]):
					foe_best_strike[fid] = {
						"score": strike_sc, "st": st, "guns": bearing, "hull": exp_h, "sh": exp_s,
						"quad": hit_quad, "rear": any_rear, "threat": inc, "n_att": inc_n,
						"cover": in_cover, "terr": tk, "mh": mh, "dist": int(d),
					}

				if any_rear or hit_quad == 1 or hit_quad == 3:
					var flank_sc := (20.0 if any_rear else 8.0) + dmg_val - inc * 0.18 - well_pen
					if not foe_best_flank.has(fid) or flank_sc > float(foe_best_flank[fid]["score"]):
						foe_best_flank[fid] = {
							"score": flank_sc, "st": st, "guns": bearing, "hull": exp_h, "sh": exp_s,
							"quad": hit_quad, "rear": any_rear, "threat": inc, "n_att": inc_n,
							"cover": in_cover, "terr": tk, "mh": mh, "dist": int(d),
						}

				var safe_sc := dmg_val * 0.7 - inc * 0.65 + (10.0 if in_cover else 0.0) + (8.0 if mh >= evade_at else 0.0) - well_pen - (6.0 if in_storm else 0.0)
				if not foe_best_safe.has(fid) or safe_sc > float(foe_best_safe[fid]["score"]):
					foe_best_safe[fid] = {
						"score": safe_sc, "st": st, "guns": bearing, "hull": exp_h, "sh": exp_s,
						"quad": hit_quad, "rear": any_rear, "threat": inc, "n_att": inc_n,
						"cover": in_cover, "terr": tk, "mh": mh, "dist": int(d),
					}

		# Pure maneuver evaluations (only states that actually move/reposition)
		if is_moved:
			var near_d := 99.0
			for foe in foes:
				if not bool(foe["squadron"]):
					near_d = minf(near_d, float(api.R.hdist(pose, foe)))
			if near_d >= 99.0 and not foes.is_empty():
				near_d = float(api.R.hdist(pose, foes[0]))
			var adv_sc := -near_d * 4.5 - inc * 0.25 + (4.0 if mh >= evade_at else 0.0) + (5.0 if in_cover else 0.0) - well_pen - (5.0 if in_storm else 0.0)
			if adv_sc > best_advance_score:
				best_advance_score = adv_sc
				best_advance = {"st": st, "dist": int(near_d), "threat": inc, "n_att": inc_n, "cover": in_cover, "terr": tk, "mh": mh}

			var ev_sc := -inc * 1.2 + (14.0 if in_cover else 0.0) + (12.0 if mh >= evade_at else 0.0) + minf(near_d, 8.0) * 1.2 - well_pen - (8.0 if in_storm else 0.0)
			if ev_sc > best_evasive_score:
				best_evasive_score = ev_sc
				best_evasive = {"st": st, "dist": int(near_d), "threat": inc, "n_att": inc_n, "cover": in_cover, "terr": tk, "mh": mh}

			if obj_dict is Dictionary and str(obj_dict.get("type", "rout")) not in ["rout", "ambush"]:
				var ob_sc := _objective_maneuver_score(pose, obj_dict, foes) - inc * 0.25 - well_pen
				if ob_sc > best_obj_score:
					best_obj_score = ob_sc
					best_obj = {"st": st, "dist": int(near_d), "threat": inc, "n_att": inc_n, "cover": in_cover, "terr": tk, "mh": mh}
	api.R.eval_end()

	# Materialize Strike, Flank, Safe-Fire, and Called-Shot options with exact previewVolley odds
	var strike_added := 0
	var called_added := 0
	for foe in foes:
		if strike_added >= 6:
			break
		var fid := str(foe["id"])
		var foe_r = foe_raws.get(fid)
		if foe_r == null or not foe_best_strike.has(fid):
			continue
		var best: Dictionary = foe_best_strike[fid]
		var opt_main := _make_strike_option(u_raw, active_u, foe, foe_r, best, "Strike", null, evade_at)
		var sig_main := _strike_sig(best["st"], fid, "")
		if not used_sig.has(sig_main):
			used_sig[sig_main] = true
			opts.append(opt_main)
			strike_added += 1

		# Called shot variant on top 1-2 capital foes with intact sections
		if called_added < 2 and not bool(foe["squadron"]) and foe.get("sec") is Dictionary:
			var call_sec := ""
			if api.R.calledOk(foe_r, "prow"):
				call_sec = "prow"
			elif api.R.calledOk(foe_r, "eng"):
				call_sec = "eng"
			elif api.R.calledOk(foe_r, "mid"):
				call_sec = "mid"
			if call_sec != "":
				var opt_call := _make_strike_option(u_raw, active_u, foe, foe_r, best, "Called Shot " + call_sec.to_upper(), call_sec, evade_at)
				opts.append(opt_call)
				called_added += 1
				# Also offer ENG called shot on top target if PROW was picked and ENG is live
				if called_added < 2 and call_sec == "prow" and api.R.calledOk(foe_r, "eng"):
					var opt_eng := _make_strike_option(u_raw, active_u, foe, foe_r, best, "Called Shot ENG", "eng", evade_at)
					opts.append(opt_eng)
					called_added += 1

		# Distinct Flank / Rear-Arc strike option
		if strike_added < 7 and foe_best_flank.has(fid):
			var fl: Dictionary = foe_best_flank[fid]
			var sig_fl := _strike_sig(fl["st"], fid, "")
			if not used_sig.has(sig_fl) and (bool(fl["rear"]) or int(fl["quad"]) in [1, 3]):
				used_sig[sig_fl] = true
				var tag := "Rear-arc strike" if bool(fl["rear"]) else "Flank strike"
				opts.append(_make_strike_option(u_raw, active_u, foe, foe_r, fl, tag, null, evade_at))
				strike_added += 1

		# Distinct Safe / Evasive / Cover firing option
		if strike_added < 8 and foe_best_safe.has(fid):
			var sf_d: Dictionary = foe_best_safe[fid]
			var sig_sf := _strike_sig(sf_d["st"], fid, "")
			var meaningfully_safer := float(sf_d["threat"]) + 6.0 < float(best["threat"]) \
				or (bool(sf_d["cover"]) and not bool(best["cover"])) \
				or (int(sf_d["mh"]) >= evade_at and int(best["mh"]) < evade_at)
			if not used_sig.has(sig_sf) and meaningfully_safer:
				used_sig[sig_sf] = true
				var safe_tag := "Cover fire" if bool(sf_d["cover"]) else ("Evasive fire" if int(sf_d["mh"]) >= evade_at else "Standoff fire")
				opts.append(_make_strike_option(u_raw, active_u, foe, foe_r, sf_d, safe_tag, null, evade_at))
				strike_added += 1

	# 3. Pure Maneuver options (Advance, Objective, Evasive/Cover)
	var move_sig := {}
	if best_obj != null:
		var ost: Dictionary = best_obj["st"]
		var mk := "%d,%d,%d" % [int(ost["q"]), int(ost["r"]), int(ost["f"])]
		if not move_sig.has(mk):
			move_sig[mk] = true
			opts.append(_make_maneuver_option(uid, best_obj, _objective_verb(obj_dict), evade_at))
	if best_advance != null and strike_added == 0:
		var ast: Dictionary = best_advance["st"]
		var mk := "%d,%d,%d" % [int(ast["q"]), int(ast["r"]), int(ast["f"])]
		if not move_sig.has(mk):
			move_sig[mk] = true
			opts.append(_make_maneuver_option(uid, best_advance, "Advance to close range", evade_at))
	if best_evasive != null:
		var est: Dictionary = best_evasive["st"]
		var mk := "%d,%d,%d" % [int(est["q"]), int(est["r"]), int(est["f"])]
		var worth_evade := float(best_evasive["threat"]) + 4.0 < cur_threat or bool(best_evasive["cover"]) or (strike_added == 0 and int(best_evasive["mh"]) >= evade_at)
		if not move_sig.has(mk) and worth_evade:
			move_sig[mk] = true
			var ev_lbl := "Reposition into cover" if bool(best_evasive["cover"]) else ("Evasive maneuver" if int(best_evasive["mh"]) >= evade_at else "Reposition defensively")
			opts.append(_make_maneuver_option(uid, best_evasive, ev_lbl, evade_at))

	# 4. Brace order
	if bool(ui.get("orders", {}).get("brace", false)):
		var b_probe: Dictionary = u_raw.duplicate()
		b_probe["braced"] = true
		var b_mul := float(api.R.braceMul(b_probe))
		var red_pct := int(round((1.0 - b_mul) * 100.0))
		var b_extra := ""
		if cur_threat > 0.0:
			b_extra = " | cuts ~%d threat to ~%d" % [int(round(cur_threat)), int(round(cur_threat * b_mul))]
		if str(active_u["fac"]) == "sunward":
			b_extra += ", covers adjacent allies"
		if api.R.jt(u_raw.get("fx", {}).get("bastion")) and float(active_u["shMax"]) > 0.0:
			b_extra += ", refills shields"
		opts.append({
			"domain": "battle",
			"kind": "order",
			"unit_id": uid,
			"order": "brace",
			"label": "Brace for impact | -%d%% hull dmg until next turn (ends ship turn)%s" % [red_pct, b_extra],
		})

	# 5. Hull Active Ability (when ready and useful, or focus/frenzy when a strike is reachable!)
	var ab_info: Dictionary = ui.get("ability", {})
	var ab_id_check := str(ab_info.get("id", "")) if ab_info.get("id") != null else ""
	var ab_show := bool(ab_info.get("ready", false)) and (bool(ab_info.get("useful", false)) or (ab_id_check in ["focus", "frenzy"] and strike_added > 0))
	if ab_show and ab_id_check != "":
		var ab_id := str(ab_info["id"])
		var ab_row: Dictionary = api.R.TB.ABILITIES.get(ab_id, {})
		var ab_name := str(ab_row.get("n", ab_id))
		var ab_desc := _short_text(str(ab_row.get("d", "")), 90)
		if ab_id == "nova":
			var best_nova := _pick_best_nova_hex(uid, ab_info.get("hexes", []), v)
			if not best_nova.is_empty():
				opts.append({
					"domain": "battle",
					"kind": "ability",
					"unit_id": uid,
					"ab_id": ab_id,
					"ab_arg": {"hex": {"q": int(best_nova["q"]), "r": int(best_nova["r"])}},
					"label": "Ability: %s at (%d,%d) | %s (keeps turn)" % [ab_name, int(best_nova["q"]), int(best_nova["r"]), str(best_nova["summary"])],
				})
		elif ab_id == "blink":
			var blink_picks := _pick_best_blink_hexes(u_raw, ab_info.get("hexes", []), tdmg, foes)
			for bp in blink_picks:
				opts.append({
					"domain": "battle",
					"kind": "ability",
					"unit_id": uid,
					"ab_id": ab_id,
					"ab_arg": {"hex": {"q": int(bp["q"]), "r": int(bp["r"])}},
					"label": "Ability: %s -> (%d,%d) (%s, threat ~%d) (keeps turn)" % [
						ab_name, int(bp["q"]), int(bp["r"]), str(bp["why"]), int(round(float(bp["threat"])))
					],
				})
		else:
			opts.append({
				"domain": "battle",
				"kind": "ability",
				"unit_id": uid,
				"ab_id": ab_id,
				"ab_arg": null,
				"label": "Ability: %s | %s (keeps turn)" % [ab_name, ab_desc],
			})

	# 6. Carrier Wing Stance (free once per round)
	if bool(active_u.get("canStance", false)):
		var cur_st := str(active_u.get("stance", "strike"))
		for st_id in ["strike", "screen", "hunt"]:
			if st_id == cur_st:
				continue
			var st_desc := {
				"strike": "balanced wing attacks",
				"screen": "stay within 2 hexes, intercept enemy craft/torps",
				"hunt": "+4 leash, +20% vs crippled ships",
			}.get(st_id, "")
			opts.append({
				"domain": "battle",
				"kind": "stance",
				"unit_id": uid,
				"stance": st_id,
				"label": "Carrier stance -> %s | %s (free, keeps turn)" % [st_id.capitalize(), st_desc],
			})

	# 7. Admiral's Command (once per battle, keeps turn!)
	if api.can_command():
		var ci: Dictionary = api.command_info()
		opts.append({
			"domain": "battle",
			"kind": "command",
			"unit_id": uid,
			"label": "Admiral's Command: %s (Power %d) | %s (keeps turn)" % [
				str(ci.get("label", "Command")), int(ci.get("power", 1)), _short_text(str(ci.get("effect", "")), 95)
			],
		})

	# 8. Switch active ship (only before committing an action on the current ship)
	if api.R.B.get("activeUnit") == null:
		var switched := 0
		for u in v["units"]:
			if switched >= 3:
				break
			if u["side"] == "player" and not bool(u["dead"]) and not bool(u["squadron"]) and not bool(u["activated"]) and str(u["id"]) != uid:
				var uk := "%d,%d" % [int(u["q"]), int(u["r"])]
				var ut := int(round(float(tdmg.get(uk, 0.0))))
				opts.append({
					"domain": "battle",
					"kind": "switch_ship",
					"unit_id": str(u["id"]),
					"label": "Switch to %s (%s) | HP %d/%d, Sh %d/%d, threat ~%d" % [
						str(u["name"]), _hull_cls(str(u["tpl"])), int(ceil(float(u["hp"]))), int(ceil(float(u["maxHp"]))),
						int(round(float(api.R.z0(u.get("shp"))))), int(round(float(u["shMax"]))), ut
					],
				})
				switched += 1

	# 9. End ship / Hold position
	opts.append({
		"domain": "battle",
		"kind": "end_activation",
		"unit_id": uid,
		"label": "Hold position / End %s's turn" % str(active_u["name"]),
	})

	# 10. Retreat (non-boss campaign battles)
	if C.can_retreat():
		opts.append({
			"domain": "battle",
			"kind": "retreat",
			"unit_id": uid,
			"label": "Retreat from battle | Jump back to last stop (surviving ships take 10% hull strain)" + _retreat_clock_note(),
		})

	return {
		"screen_kind": "battle_turn",
		"title": "Tactical Battle - Round %d (%s to act)" % [int(v["round"]), str(active_u["name"])],
		"body": [],
		"options": opts,
		"focus_unit": active_u,
		"view": v,
		"threat": threat,
	}


func _make_strike_option(u_raw: Dictionary, active_u: Dictionary, foe: Dictionary, foe_r: Dictionary,
		cand: Dictionary, prefix: String, called_sec, evade_at: int) -> Dictionary:
	var st: Dictionary = cand["st"]
	var guns: Array = cand["guns"]
	var pose: Dictionary = api.R.stateView(u_raw, st)
	var pv: Dictionary = api.R.previewVolley(pose, guns, foe_r, called_sec)

	var total_h := 0.0
	var total_s := 0.0
	var gun_bits := []
	var hit_quad := int(cand["quad"])
	var is_rear := bool(cand["rear"])
	for wi in guns:
		var shot: Dictionary = pv.get(wi, {})
		total_h += float(shot.get("hull", 0.0))
		total_s += float(shot.get("shield", 0.0))
		hit_quad = int(shot.get("quad", hit_quad))
		if bool(shot.get("rear", false)):
			is_rear = true
		var wn := str(active_u["weapons"][wi].get("name", active_u["weapons"][wi].get("id", "gun")))
		gun_bits.append("%s %d%%" % [wn, int(round(float(shot.get("hit", 0.0))))])

	var stay := (int(st["q"]) == int(active_u["q"]) and int(st["r"]) == int(active_u["r"]) and int(st["f"]) == int(active_u["facing"]))
	var move_txt := "hold" if stay else ("turn %s" % DIR_NAMES[int(st["f"]) % 6] if (int(st["q"]) == int(active_u["q"]) and int(st["r"]) == int(active_u["r"])) else "->(%d,%d) %s [%dh]" % [int(st["q"]), int(st["r"]), DIR_NAMES[int(st["f"]) % 6], int(cand["mh"])])

	var tags := []
	if total_h >= float(foe["hp"]):
		tags.append("KILL")
	if is_rear:
		tags.append("REAR")
	elif hit_quad == 1 or hit_quad == 3:
		tags.append("FLANK")
	if int(cand["mh"]) >= evade_at:
		tags.append("EVASIVE")
	if bool(cand["cover"]):
		tags.append("COVER:" + str(cand["terr"]).to_upper())
	if called_sec != null:
		tags.append("-%d aim/+%d crit" % [int(api.R.calledAim()), int(api.R.calledCrit())])
	var tag_str := (" [" + ", ".join(PackedStringArray(tags)) + "]") if not tags.is_empty() else ""

	var dmg_txt := "~%d hull" % int(round(total_h))
	if total_s >= 1.0:
		dmg_txt += "+%d sh" % int(round(total_s))

	var risk_txt := "risk ~%d (%d foe%s)" % [
		int(round(float(cand["threat"]))), int(cand["n_att"]), "" if int(cand["n_att"]) == 1 else "s"
	] if float(cand["threat"]) > 0.0 else "safe (0 threat)"

	var lbl := "%s %s (%s) | %s | est %s | %s%s" % [
		prefix, str(foe["name"]), move_txt, ", ".join(PackedStringArray(gun_bits)),
		dmg_txt, risk_txt, tag_str
	]
	return {
		"domain": "battle",
		"kind": "strike",
		"unit_id": str(active_u["id"]),
		"target_id": str(foe["id"]),
		"called": called_sec if called_sec != null else "",
		"weapons": guns.duplicate(),
		"move_state": {"q": int(st["q"]), "r": int(st["r"]), "f": int(st["f"]), "cost": float(st.get("cost", 0.0))},
		"stay": stay,
		"label": lbl,
	}


func _make_maneuver_option(uid: String, cand: Dictionary, verb: String, evade_at: int) -> Dictionary:
	var st: Dictionary = cand["st"]
	var tags := []
	if int(cand["mh"]) >= evade_at:
		tags.append("EVASIVE")
	if bool(cand["cover"]):
		tags.append("COVER:" + str(cand["terr"]).to_upper())
	var tag_str := (" [" + ", ".join(PackedStringArray(tags)) + "]") if not tags.is_empty() else ""
	var risk_txt := "risk ~%d (%d foe%s)" % [
		int(round(float(cand["threat"]))), int(cand["n_att"]), "" if int(cand["n_att"]) == 1 else "s"
	] if float(cand["threat"]) > 0.0 else "safe (0 threat)"
	return {
		"domain": "battle",
		"kind": "maneuver",
		"unit_id": uid,
		"move_state": {"q": int(st["q"]), "r": int(st["r"]), "f": int(st["f"]), "cost": float(st.get("cost", 0.0))},
		"label": "%s -> (%d,%d) %s [%dh] | nearest foe %dh | %s%s" % [
			verb, int(st["q"]), int(st["r"]), DIR_NAMES[int(st["f"]) % 6],
			int(cand["mh"]), int(cand["dist"]), risk_txt, tag_str
		],
	}


func _strike_sig(st: Dictionary, fid: String, called: String) -> String:
	return "%d,%d,%d:%s:%s" % [int(st["q"]), int(st["r"]), int(st["f"]), fid, called]


func _enemy_priority(e: Dictionary, active_u: Dictionary) -> float:
	var sc := 0.0
	if bool(e.get("flagship", false)) or bool(e.get("hunter", false)):
		sc += 25.0
	if bool(e.get("squadron", false)):
		sc -= 20.0
	var hp_frac := float(e["hp"]) / maxf(1.0, float(e["maxHp"]))
	sc += (1.0 - hp_frac) * 18.0
	var d := float(api.R.hdist(active_u, e))
	sc -= d * 1.5
	return sc


func _nearest_enemy_dist(u: Dictionary, foes: Array) -> int:
	var best := 99
	for f in foes:
		if not bool(f["squadron"]):
			best = mini(best, int(api.R.hdist(u, f)))
	if best == 99 and not foes.is_empty():
		best = int(api.R.hdist(u, foes[0]))
	return best


func _evade_threshold(fac: String) -> int:
	var mr: Dictionary = api.R.MOVE_RULES.get(fac, {})
	if mr.has("evadeAt"):
		return int(mr["evadeAt"])
	return int(api.R.MOVE_BASE.get("evadeAt", 3))


func _objective_maneuver_score(pose: Dictionary, obj: Dictionary, foes: Array) -> float:
	match str(obj.get("type", "")):
		"hold":
			return -float(api.R.hdist(pose, obj["hex"])) * 6.0
		"break":
			var col: float = float(pose["q"]) + floor(float(pose["r"]) / 2.0)
			return -maxf(0.0, float(obj["exitC"]) - col) * 8.0
		"defend":
			return -maxf(0.0, float(api.R.hdist(pose, obj["hex"])) - 2.0) * 5.0
		"intercept":
			var best := 99.0
			for f in foes:
				if api.R.jt(f.get("transport")):
					best = minf(best, float(api.R.hdist(pose, f)))
			return -best * 6.0 if best < 99.0 else 0.0
		"hunt", "flagship":
			for f in foes:
				if bool(f.get("flagship", false)):
					return -float(api.R.hdist(pose, f)) * 5.0
	return 0.0


func _objective_verb(obj: Dictionary) -> String:
	match str(obj.get("type", "")):
		"hold": return "Push toward relay"
		"break": return "Push toward exit zone"
		"defend": return "Screen station"
		"intercept": return "Intercept transport"
		"hunt", "flagship": return "Close on enemy flagship"
	return "Advance on objective"


func _pick_best_nova_hex(uid: String, hexes: Array, v: Dictionary) -> Dictionary:
	var side_map := {}
	var name_map := {}
	for u in v["units"]:
		side_map[str(u["id"])] = str(u["side"])
		name_map[str(u["id"])] = str(u["name"])
	var best := {}
	var best_sc := -1e9
	for h in hexes:
		var hits: Array = api.nova_preview(uid, int(h["q"]), int(h["r"]))
		var e_dmg := 0.0
		var p_dmg := 0.0
		var hit_names := []
		for x in hits:
			var id := str(x["id"])
			if side_map.get(id, "") == "enemy":
				e_dmg += float(x["dmg"])
				hit_names.append("%s ~%d" % [str(name_map.get(id, id)), int(round(float(x["dmg"])))])
			else:
				p_dmg += float(x["dmg"])
		if e_dmg <= 0.0:
			continue
		var sc := e_dmg - p_dmg * 3.0
		if sc > best_sc:
			best_sc = sc
			var warn := " (HITS ALLY!)" if p_dmg > 0.0 else ""
			best = {"q": int(h["q"]), "r": int(h["r"]), "summary": "hits " + ", ".join(PackedStringArray(hit_names)) + warn}
	return best


func _pick_best_blink_hexes(u_raw: Dictionary, hexes: Array, tdmg: Dictionary, foes: Array) -> Array:
	if hexes.is_empty():
		return []
	var best_off = null
	var best_off_sc := -1e9
	var best_safe = null
	var best_safe_sc := -1e9
	var ready: Array = api.R.readyList(u_raw)
	var foe_raws: Array = api.R.alive("enemy")
	api.R.eval_begin()
	for h in hexes:
		var hk := "%d,%d" % [int(h["q"]), int(h["r"])]
		var th := float(tdmg.get(hk, 0.0))
		var st := {"q": int(h["q"]), "r": int(h["r"]), "f": int(u_raw["facing"])}
		var pose: Dictionary = api.R.stateView(u_raw, st)
		var off := float(api.R.evalOffense(pose, ready, foe_raws))
		var off_sc := off - th * 0.2
		if off_sc > best_off_sc:
			best_off_sc = off_sc
			best_off = {"q": int(h["q"]), "r": int(h["r"]), "threat": th, "why": "flank attack"}
		var safe_sc := -th * 1.5 + off * 0.25
		if safe_sc > best_safe_sc:
			best_safe_sc = safe_sc
			best_safe = {"q": int(h["q"]), "r": int(h["r"]), "threat": th, "why": "evade threat"}
	api.R.eval_end()
	var out := []
	if best_off != null:
		out.append(best_off)
	if best_safe != null and (best_off == null or best_safe["q"] != best_off["q"] or best_safe["r"] != best_off["r"]):
		out.append(best_safe)
	return out


func _build_deployment_frame(v: Dictionary) -> Dictionary:
	var st: Dictionary = v.get("skill_target", {}) if v.get("skill_target") is Dictionary else {}
	var opts := []
	if st.get("hexes") is Array and not (st["hexes"] as Array).is_empty() and str(st.get("picked", "")) != "":
		var added := 0
		for h in st["hexes"]:
			if not bool(h.get("open", false)):
				continue
			opts.append({
				"domain": "battle",
				"kind": "skill_hex",
				"q": int(h["q"]),
				"r": int(h["r"]),
				"label": "Deploy to hex (%d,%d)" % [int(h["q"]), int(h["r"])],
			})
			added += 1
			if added >= 8:
				break
	else:
		for sh in st.get("ships", []):
			opts.append({
				"domain": "battle",
				"kind": "skill_target",
				"target_id": str(sh["id"]),
				"label": "Select %s at (%d,%d)" % [str(sh.get("name", sh["id"])), int(sh.get("q", 0)), int(sh.get("r", 0))],
			})
	opts.append({
		"domain": "battle",
		"kind": "skill_target",
		"target_id": "",
		"label": "Skip deployment skill",
	})
	return {
		"screen_kind": "battle_deployment",
		"title": "Battle Deployment Skill",
		"body": [str(st.get("prompt", "Choose deployment target or skip."))],
		"options": opts,
		"focus_unit": null,
		"view": v,
	}


func _build_tree_ask_frame(v: Dictionary, ask_d: Dictionary) -> Dictionary:
	var opts := []
	for o in ask_d.get("opts", []):
		opts.append({
			"domain": "battle",
			"kind": "tree_answer",
			"opt_id": str(o["id"]),
			"label": str(o.get("n", o["id"])),
		})
	return {
		"screen_kind": "battle_prompt",
		"title": "Battle Prompt: " + str(ask_d.get("n", "Admiral Skill")),
		"body": [str(ask_d.get("q", "Choose an option."))],
		"options": opts,
		"focus_unit": null,
		"view": v,
	}


func _execute_battle_option(opt: Dictionary, mode: String) -> String:
	if not _in_live_battle():
		return "No active battle."
	var kind := str(opt.get("kind", ""))
	var uid := str(opt.get("unit_id", ""))
	api.human_handoff = true

	match kind:
		"switch_ship":
			_meta["focus_ship_id"] = uid
			_push_recap("Switched focus to %s." % _unit_name_in_view(api.view(), uid))
			return ""
		"skill_target":
			if not api.pick_skill_target(str(opt.get("target_id", ""))):
				return "Deployment target rejected."
			_append_battle_recap(api.take_events())
			return ""
		"skill_hex":
			if not api.pick_skill_hex(int(opt.get("q", 0)), int(opt.get("r", 0))):
				return "Deployment hex rejected."
			_append_battle_recap(api.take_events())
			return ""
		"tree_answer":
			if not api.answer(str(opt.get("opt_id", ""))):
				return "Prompt answer rejected."
			_append_battle_recap(api.take_events())
			return ""
		"command":
			var res: String = api.command_or_ask()
			if res == "":
				return "Command could not be used."
			_append_battle_recap(api.take_events())
			return ""
		"ability":
			var ok: bool = api.ability(uid, opt.get("ab_arg"))
			if not ok:
				return "Ability could not be used."
			_append_battle_recap(api.take_events())
			return ""
		"stance":
			if not api.stance(uid, str(opt.get("stance", "strike"))):
				return "Could not change carrier stance."
			_append_battle_recap(api.take_events())
			return ""
		"ram":
			if not api.ram(uid):
				return "Ram could not execute."
			_append_battle_recap(api.take_events())
			if api.phase == "player":
				var u_now = api.unit(uid)
				if u_now != null and not api.R.jt(u_now.get("dead")) and not api.R.jt(u_now.get("activated")):
					api.end_activation(uid)
					_append_battle_recap(api.take_events())
			return ""
		"board":
			if not api.board(uid, str(opt.get("target_id", ""))):
				return "Boarding target rejected."
			_append_battle_recap(api.take_events())
			if api.phase == "player":
				var u_now = api.unit(uid)
				if u_now != null and not api.R.jt(u_now.get("dead")) and not api.R.jt(u_now.get("activated")):
					api.end_activation(uid)
					_append_battle_recap(api.take_events())
			return ""
		"order":
			if not api.order(uid, str(opt.get("order", "brace"))):
				return "Order rejected."
			_append_battle_recap(api.take_events())
			if api.phase == "player":
				var u_now = api.unit(uid)
				if u_now != null and not api.R.jt(u_now.get("activated")):
					api.end_activation(uid)
					_append_battle_recap(api.take_events())
			return ""
		"maneuver":
			var st: Dictionary = opt.get("move_state", {})
			if not api.move(uid, st):
				return "Move state no longer reachable."
			_append_battle_recap(api.take_events())
			# End activation after a pure reposition maneuver
			if api.phase == "player":
				var u_now = api.unit(uid)
				if u_now != null and not api.R.jt(u_now.get("dead")) and not api.R.jt(u_now.get("activated")):
					api.end_activation(uid)
					_append_battle_recap(api.take_events())
			return ""
		"strike":
			var stay := bool(opt.get("stay", false))
			if not stay:
				var st: Dictionary = opt.get("move_state", {})
				if not api.move(uid, st):
					return "Strike move state no longer reachable."
				_append_battle_recap(api.take_events())
			if api.phase == "player":
				var tgt_id := str(opt.get("target_id", ""))
				var called_s := str(opt.get("called", ""))
				var called_arg = called_s if called_s != "" else null
				var ws: Array = opt.get("weapons", [])
				for wi_raw in ws:
					if api.phase != "player":
						break
					var wi := int(wi_raw)
					if api.can_fire(uid, wi, tgt_id):
						api.fire(uid, wi, tgt_id, called_arg)
						_append_battle_recap(api.take_events())
				# If target died mid-volley and another ready gun still bears on a living enemy, fire opportunistically
				var u_now = api.unit(uid)
				if api.phase == "player" and u_now != null and not api.R.jt(u_now.get("dead")) and not api.R.jt(u_now.get("activated")):
					for i in range(u_now["weapons"].size()):
						if api.phase != "player":
							break
						var w: Dictionary = u_now["weapons"][i]
						if w["k"] == "flak" or not api.R.weaponReady(w):
							continue
						var best_t := ""
						var best_v := 0.0
						for t in api.R.alive("enemy"):
							if api.can_fire(uid, i, str(t["id"])):
								var ev: Dictionary = api.R.expectedVs(u_now, w, t)
								var val := float(ev["hull"]) + float(ev["shield"]) * 0.3
								if val > best_v:
									best_v = val
									best_t = str(t["id"])
						if best_t != "":
							api.fire(uid, i, best_t, null)
							_append_battle_recap(api.take_events())
				# Check Glasswrights post-fire fade: if post-fire movement remains, keep ship active for a Fade choice; otherwise end activation
				u_now = api.unit(uid)
				if api.phase == "player" and u_now != null and not api.R.jt(u_now.get("dead")) and not api.R.jt(u_now.get("activated")):
					var can_fade: bool = bool(api.R.jt(u_now.get("postFire"))) and float(api.R.postFireMp(u_now)) > 0.0 and (api.reach(uid) as Array).size() > 1
					if not can_fade:
						api.end_activation(uid)
						_append_battle_recap(api.take_events())
					else:
						_push_recap("%s has %d post-fire fade movement left!" % [str(u_now["name"]), int(api.R.postFireMp(u_now))])
			return ""
		"end_activation":
			api.end_activation(uid if uid != "" else null)
			_append_battle_recap(api.take_events())
			return ""
		"retreat":
			if not C.can_retreat():
				return "Cannot retreat from this battle."
			var b_ref = api.R.B
			api = null
			_meta["focus_ship_id"] = ""
			C.finish_battle("retreat", b_ref)
			return ""
		_:
			return "Unknown battle option kind: " + kind


# ======================= campaign screen options & execution =======================

func _build_campaign_options() -> Dictionary:
	if bool(_meta.get("run_ended", false)) or C.ended or C.page.get("kind") == "end":
		_meta["run_ended"] = true
		var pd: Dictionary = C.page.get("data", {}) if C.page.get("data") is Dictionary else {}
		_meta["run_result"] = "won" if bool(pd.get("victory", false)) else "lost"
		return {"screen_kind": "end", "title": "Run Ended", "body": [], "options": []}

	if C.modal_d is Dictionary:
		return _build_modal_frame(C.modal_d)
	return _build_page_frame(C.page)


func _build_modal_frame(md: Dictionary) -> Dictionary:
	var kind := str(md.get("kind", ""))
	var d: Dictionary = md.get("data", {})
	var acts: Array = md.get("acts", [])
	var body := []
	var opts := []
	var title := kind.capitalize()

	match kind:
		"victory":
			if bool(d.get("finale", false)):
				title = "VICTORY - SECTOR III FLAGSHIP DESTROYED!"
				body.append("Choose one persistent victory reward to keep for future runs:")
				for id in C.VICTORY_REWARDS.keys():
					var row: Dictionary = C.VICTORY_REWARDS[id]
					opts.append(_camp_opt("rewardNext", str(id), "%s | %s" % [str(row["n"]), str(row["d"])]))
			else:
				title = "Battle Victory & Salvage"
				var sm: Dictionary = d.get("summary", {})
				var econ: Dictionary = d.get("econ", {}) if d.get("econ") is Dictionary else {}
				var pay_amt := int(round(float(econ["bio"]))) if econ.has("bio") else int(round(float(d.get("credits", 0))))
				var pay_word := "biomass" if econ.has("bio") else "credits"
				body.append("Enemies destroyed: %d in %d rounds | Battle pay: +%d %s." % [
					int(sm.get("kills", 0)), int(sm.get("rounds", 0)), pay_amt, pay_word
				])
				if str(d.get("extra", "")) != "":
					body.append(str(d["extra"]))
				if d.has("salvage"):
					body.append(d["salvage"])
				var lost: Array = sm.get("lost", [])
				if not lost.is_empty():
					var ln := []
					for l in lost:
						ln.append(str(l.get("ship", "ship")))
					body.append("Ships lost: " + ", ".join(PackedStringArray(ln)))
				for x in sm.get("xp", []):
					var up_s := " [PROMOTED -> %s]" % C.rankName(x["cap"]) if bool(x.get("up", false)) else ""
					body.append("  XP: %s (%s) +%d XP%s" % [str(x["cap"]["full_name"]), str(x["ship"]), int(round(float(x["xp"]))), up_s])
				var ws: Array = d.get("wrecks", [])
				if not ws.is_empty():
					body.append("Pick salvage from one wreck (taking one leaves the rest):")
					for i in range(ws.size()):
						var w: Dictionary = ws[i]
						var y: Dictionary = w["yield"]
						var w_info := "%s (%s, killed by %s)" % [str(w["name"]), str(w.get("cls", w.get("tpl", ""))), str(w.get("impact", w.get("cause", "combat")))]
						if C.jt(y.get("mod")):
							var m_id := str(y["mod"])
							var m_desc := str(C.MODULES[m_id]["d"])
							# Direct fit options for eligible ships
							for sh in C.RUN["fleet"]:
								if C.canFitModule(sh, m_id):
									opts.append(_camp_opt("fitWreckRefit", "%d:%s" % [i, str(sh["uid"])],
										"Strip %s from %s -> fit onto %s | %s" % [C.modName(m_id), str(w["name"]), str(sh["name"]), m_desc]))
							opts.append(_camp_opt("takeSalvage", "%d:mod" % i,
								"Strip %s from %s -> stow in hold | %s" % [C.modName(m_id), w_info, m_desc]))
						opts.append(_camp_opt("takeSalvage", "%d:cred" % i,
							"Scrap %s for +%d %s" % [w_info, int(round(float(y["cred"]))), C.hullWord()]))
						if C.jt(y.get("tow")):
							opts.append(_camp_opt("takeSalvage", "%d:tow" % i,
								"Tow %s into fleet at 35%% hull (%d CP)" % [w_info, int(round(float(w.get("cp", 1))))]))
				else:
					opts.append(_camp_opt("rewardNext", "", "Continue to rewards"))

		"prize":
			title = "Captured Prize Ships"
			var rows: Array = d.get("rows", [])
			body.append("Command points: %d/%d used. Set fate of each prize, then Confirm." % [int(round(C.fleetCP())), int(round(C.commandCap()))])
			for i in range(rows.size()):
				var r: Dictionary = rows[i]
				var p: Dictionary = r["p"]
				var o: Dictionary = r["o"]
				var hp_pct := int(round(float(C.or_(p.get("hpf"), 1.0)) * 100.0))
				body.append("  Prize %d: %s (%s, %d CP, %d%% hull) -> Current plan: %s" % [
					i + 1, str(p["name"]), str(C.HULLS[p["tpl"]]["n"]), int(round(float(p.get("cp", 1)))), hp_pct, str(r["k"]).to_upper()
				])
				if bool(r["room"]) and str(r["k"]) != "add":
					opts.append(_camp_opt("prizeSet", "%d:add" % i, "Set %s -> Add to fleet (%d%% hull)" % [str(p["name"]), hp_pct]))
				if str(r["k"]) != "strip":
					var sm_s: String = (str(C.modName(o["strip"]["mod"])) + " + ") if C.jt(o["strip"]["mod"]) else ""
					opts.append(_camp_opt("prizeSet", "%d:strip" % i, "Set %s -> Strip (%s+%d %s)" % [str(p["name"]), sm_s, int(round(float(o["strip"]["cred"]))), C.hullWord()]))
				if bool(r.get("allow_ransom", true)) and str(r["k"]) != "ransom":
					opts.append(_camp_opt("prizeSet", "%d:ransom" % i, "Set %s -> Ransom (+%d credits)" % [str(p["name"]), int(round(float(o["ransom"])))]))
			opts.append(_camp_opt("prizeConfirm", "", "Confirm prize plan and continue"))

		"boon":
			var pid := str(d.get("patron", ""))
			var P: Dictionary = C.PATRONS.get(pid, {"n": pid, "theme": "", "quote": ""})
			title = "Core Protocol Offer: %s (%s)" % [str(P["n"]), str(P.get("theme", ""))]
			if d.get("hunter") == true: body.append("Hunter weakness exploited. Choose a bonus protocol.")
			elif str(P.get("quote", "")) != "":
				body.append("\"%s\"" % str(P["quote"]))
			var offer: Array = d.get("offer", [])
			for i in range(offer.size()):
				var o: Dictionary = offer[i]
				var bid := str(o["id"])
				var b: Dictionary = C.BOONS[bid]
				var r := int(C.z0(o.get("r")))
				var rarity_tag := str(C.RARITY[r]["n"])
				if C.jt(b.get("duo")):
					var dnames := []
					for q in b["duo"]:
						dnames.append(str(C.PATRONS[q]["short"]))
					rarity_tag = "Linked: " + "+".join(PackedStringArray(dnames))
				var detail := str(C.BOON_D[bid][r])
				var rel := _boon_relevance_note(bid, r)
				opts.append(_camp_opt("takeBoon", str(i), "%s [%s] | %s%s" % [str(b["n"]), rarity_tag, detail, rel]))
			for a in acts:
				if str(a[0]) == "boonReroll" and int(a[2]) == 1:
					opts.append(_camp_opt("boonReroll", str(a[1]), "Reroll offer (costs %d %s, once)" % [int(round(float(d.get("rerollCost", 0)))), C.hullWord()]))

		"mod":
			title = "Recovered Refits"
			body.append("Choose one refit (fit it immediately onto a ship or stow in hold):")
			for m in d.get("opts", []):
				var m_id := str(m)
				var m_desc := str(C.MODULES[m_id]["d"])
				for sh in C.RUN["fleet"]:
					if C.canFitModule(sh, m_id):
						opts.append(_camp_opt("fitRewardRefit", "%s:%s" % [m_id, str(sh["uid"])],
							"%s -> fit onto %s | %s" % [C.modName(m_id), str(sh["name"]), m_desc]))
				opts.append(_camp_opt("takeMod", m_id, "%s -> keep in hold | %s" % [C.modName(m_id), m_desc]))

		"bought_refit":
			var m_id := str(d.get("module", ""))
			title = "Fit Purchased Refit: " + C.modName(m_id)
			body.append(str(C.MODULES[m_id]["d"]))
			for sh in C.RUN["fleet"]:
				if C.canFitModule(sh, m_id):
					opts.append(_camp_opt("fitBoughtRefit", str(sh["uid"]), "Fit onto %s" % str(sh["name"])))
			opts.append(_camp_opt("keepBoughtRefit", "", "Keep in hold"))

		"relic":
			title = "Flagship Vault Salvage" if bool(d.get("boss", false)) else "Elite Spoils - Choose Salvage Relic"
			body.append("Permanent fleet-wide salvage artifact (choose one):")
			for r in d.get("opts", []):
				var rid := str(r)
				opts.append(_camp_opt("takeRelic", rid, "%s | %s" % [C.relicName(rid), str(C.RELICS[rid]["d"])]))

		"promote":
			var sh: Dictionary = d["ship"]
			title = "Captain Promotion: %s (%s)" % [str(sh["cap"]["full_name"]), str(sh["name"])]
			body.append("Now %s. Choose one captain perk:" % C.rankName(sh["cap"]))
			for pk in sh["cap"]["offer"]:
				var p_id := str(pk)
				opts.append(_camp_opt("takePerk", "%s:%s" % [str(sh["uid"]), p_id],
					"%s | %s" % [str(C.PERKS[p_id]["n"]), str(C.PERKS[p_id]["d"])]))

		"promotions":
			title = "Captain Promotions"
			var ships: Array = d.get("ships", [])
			body.append("Choose a perk for promoted captain(s):")
			for sh in ships:
				for pk in sh["cap"]["offer"]:
					var p_id := str(pk)
					opts.append(_camp_opt("takePerk", "%s:%s" % [str(sh["uid"]), p_id],
						"%s (%s, %s): %s | %s" % [
							str(sh["cap"]["full_name"]), str(sh["name"]), C.rankName(sh["cap"]),
							str(C.PERKS[p_id]["n"]), str(C.PERKS[p_id]["d"])
						]))

		"event":
			var ev: Dictionary = d.get("ev", {})
			title = ("Story Choice: " if C.jt(ev.get("arc")) else "Event: ") + _event_title(ev)
			var btxt := _clean_text(str(ev.get("b", "")))
			for line in _wrap_lines(btxt, 100):
				body.append(line)
			var locked_notes := []
			for i in C.eventChoiceIndices(ev):
				var o: Dictionary = ev["o"][i]
				var label := str(o.get("display", o.get("l", "Choice %d" % i)))
				var detail: String = str(o.get("s", "")) + str(C.relicTradeNote(o))
				var eff = o.get("r")
				if eff is Dictionary and C.jt(eff.get("loseMod")):
					var tr: Dictionary = C.refitTradePreview()
					label = str(tr["label"])
					detail = str(tr["detail"])
				var cost: float = float(C.eventOptCost(o))
				var cost_s := (" [Costs %d %s]" % [int(round(cost)), C.hullWord()]) if cost > 0.0 else ""
				var need_s: String = (" [" + str(C.needText(o["need"])) + "]") if C.jt(o.get("need")) else ""
				var chips_s := _event_outcome_summary(o)
				if C.eventOptOk(o):
					opts.append(_camp_opt("eventChoice", str(i), "%s%s%s%s | %s" % [label, cost_s, need_s, chips_s, detail]))
				else:
					locked_notes.append("%s%s%s" % [label, cost_s, need_s])
			if not locked_notes.is_empty():
				body.append("Locked options: " + "; ".join(PackedStringArray(locked_notes)))
			if opts.is_empty():
				opts.append({"domain": "campaign", "act": "_skip_event", "arg": "", "label": "Move on (no legal event options)"})

		"relic_pick":
			title = "Choose Salvage to Trade"
			body.append("Which piece of salvage do you give up?")
			var ev_i := int(d.get("i", 0))
			var rels: Array = d.get("relics", [])
			for j in range(rels.size()):
				var rid := str(rels[j])
				opts.append(_camp_opt("eventChoice", "%d:%d" % [ev_i, j], "Give up %s | %s" % [C.relicName(rid), str(C.RELICS[rid]["d"])]))
			opts.append(_camp_opt("eventBack", "", "Back to event choices"))

		"repair_stop":
			title = View.CHORUS_STOPS["drydock"] if C.RUN["fac"] == "chorus" else View.KIND_WORD["drydock"]
			for opt in d["options"]:
				if opt.get("overfeed", 1.0) <= 0.0: continue
				var order := View.repair_order(C, opt)
				opts.append(_camp_opt("repairStop", opt["order"], order.title + " | " + order.detail))

		"eatCore":
			title = "The Bio-Fleet Hungers (Chorus Sector 3 Choice)"
			body.append("Eat an unsynced Core. Lose its protocols. Mutate every bio-ship.")
			for core in d.get("cores", []):
				var cid := str(core)
				opts.append(_camp_opt("eatCore", cid, "Eat %s | %s" % [C.PATRONS[cid]["n"], C.coreEatText(cid)]))
			opts.append(_camp_opt("refuseCoreEat", "", "Refuse (keep all cores)"))

		"sell":
			var sh: Dictionary = d["ship"]
			title = "Decommission %s?" % str(sh["name"])
			body.append("Refits return to hold. Recover +%d %s." % [int(round(float(d.get("value", 0)))), str(d.get("word", "credits"))])
			opts.append(_camp_opt("sellConfirm", str(sh["uid"]), "Confirm decommission (+%d %s)" % [int(round(float(d.get("value", 0)))), str(d.get("word", "credits"))]))
			opts.append(_camp_opt("closeModal", "", "Cancel and keep ship"))

		"retreat":
			title = "Confirm Retreat?"
			body.append("The fleet jumps back to the last stop; surviving ships take 10% hull strain.")
			opts.append(_camp_opt("c3retreatNo", "", "Stay and fight"))
			opts.append(_camp_opt("c3retreatYes", "", "Jump out (retreat)"))

		_:
			for a in acts:
				if int(a[2]) == 1:
					opts.append(_camp_opt(str(a[0]), str(a[1]), "%s %s" % [str(a[0]), str(a[1])]))

	return {"screen_kind": kind, "title": title, "body": body, "options": opts}


func _build_page_frame(pg: Dictionary) -> Dictionary:
	var kind := str(pg.get("kind", "none"))
	var d: Dictionary = pg.get("data", {})
	var acts: Array = pg.get("acts", [])
	var body := []
	var opts := []
	var title := kind.capitalize()

	match kind:
		"admiral":
			var fac_id := str(C.picked_faction)
			var adm_id := str(C.picked_admiral)
			var adm: Dictionary = C.ADMIRALS[adm_id]
			var fac_n := _faction_name(fac_id)
			var cmd: Dictionary = adm.get("cmd", {}) if adm.get("cmd") is Dictionary else {}
			title = "New Run Setup - Faction & Admiral"
			body.append("Selected Faction: %s (%s)" % [fac_n, fac_id])
			body.append("Selected Admiral: %s | Command: %s" % [str(adm["n"]), str(cmd.get("n", "None"))])
			if str(adm.get("doc", "")) != "":
				body.append("Doctrine: " + str(adm["doc"]))
			var start_hulls := []
			for t in adm.get("start", []):
				var eq = C.equivHull(t, fac_id)
				start_hulls.append(str(C.HULLS[eq]["n"]))
			body.append("Starting Fleet: " + ", ".join(PackedStringArray(start_hulls)))
			if story != null:
				var qline: String = story.campaign_line()
				if qline != "":
					body.append(qline)
			if C.admiralOwned(adm_id):
				opts.append(_camp_opt("startRun", "", "Launch run as %s (%s)" % [str(adm["n"]), fac_n]))
			for f in C.RUN_FACTIONS:
				if str(f) != fac_id:
					opts.append(_camp_opt("pickFaction", str(f), "Switch faction -> %s" % _faction_name(str(f))))
			for id in d.get("mine", []):
				var aid := str(id)
				if aid != adm_id and C.admiralOwned(aid):
					opts.append(_camp_opt("pickAdmiral", aid, "Switch admiral -> %s (%s)" % [str(C.ADMIRALS[aid]["n"]), str(C.ADMIRALS[aid].get("cmd", {}).get("n", ""))]))

		"aspect":
			var flag: Dictionary = d.get("flag", C.flagshipOf())
			var f_hull: Dictionary = C.HULLS[flag["tpl"]]
			title = "Choose Flagship Aspect"
			body.append("Flagship: %s (%s) | Sector 1 Enemy: %s" % [
				str(flag["name"]), str(f_hull["n"]), _faction_name(str(C.RUN["map"]["fac"]))
			])
			var patrons := []
			for p in C.RUN.get("patrons", []):
				patrons.append("%s (%s)" % [str(C.PATRONS[p]["n"]), str(C.PATRONS[p]["theme"])])
			if not patrons.is_empty():
				body.append("Cores in range: " + ", ".join(PackedStringArray(patrons)))
			for k in d.get("opts", []):
				var ak := str(k)
				var asp: Dictionary = C.ASPECTS[ak]
				opts.append(_camp_opt("pickAspect", ak, "Aspect: %s | %s" % [str(asp["n"]), str(asp["d"])]))
			opts.append(_camp_opt("backToSetup", "", "Back to faction & admiral setup"))

		"map":
			var m: Dictionary = C.RUN["map"]
			var intel = MapIntelScript.new(C)
			intel.ai_level = str(_meta.get("difficulty", "standard"))
			title = "Sector %d Map - %s space" % [int(C.RUN["sector"]), _faction_name(str(m["fac"]))]
			var cond = C.sectorCond()
			var reg_id := str(m.get("region", ""))
			var reg_n := str(C.REGIONS.get(reg_id, {}).get("n", reg_id))
			var cond_s := ("%s (%s)" % [str(cond["n"]), str(cond["d"])]) if cond is Dictionary else "None"
			body.append("Region: %s | Sector Condition: %s" % [reg_n, cond_s])
			var hunter = C.hunterRead()
			if C.jt(hunter):
				var warn: String = str(C.hunterWarnLine(hunter))
				var clk_s := "Clock %s/%d" % [C.numstr(C.hunterClockGet()), int(C.HUNTER_CLOCK)]
				var extra: String = (" | " + warn) if warn != "" else ((" | " + str(C.hunterStrikeLine(hunter))) if C.jt(C.RUN.get("hunterStrike")) else "")
				var weak_names := []
				for wk in hunter.get("revealed", []):
					weak_names.append(BattleAPIScript.hunter_entry_name(C.HUNTER_WEAK, wk, hunter["fac"]))
				var weak_s := (" | Known weaknesses: " + ", ".join(PackedStringArray(weak_names))) if not weak_names.is_empty() else ""
				body.append("Hunter: %s (%s) | %s%s%s" % [C.hunterFull(hunter), _faction_name(str(hunter["fac"])), clk_s, weak_s, extra])
				for a in hunter.get("adapt", []): body.append(View.hunter_counter(C, hunter, a))

			var avail: Array = d.get("avail", C.availableNodes())
			for nid in avail:
				var n: Dictionary = C.findNode(nid)
				if n == null:
					continue
				opts.append(_camp_opt("enterNode", str(nid), _format_map_node_option(n, intel)))

			var verb = C.verbFor()
			if verb != null and C.verbCanUse():
				opts.append(_camp_opt("factionVerb", "", "Faction Action: %s (%s) | %s" % [
					str(verb["n"]), C.verbCostText(verb), str(verb["d"])
				]))
			var inv_n: int = (C.RUN.get("inventory", []) as Array).size()
			var promos := _pending_promo_count()
			var fleet_tag := ""
			if inv_n > 0:
				fleet_tag += " (%d refit%s in hold)" % [inv_n, "" if inv_n == 1 else "s"]
			if promos > 0:
				fleet_tag += " (%d promotion%s ready!)" % [promos, "" if promos == 1 else "s"]
			opts.append(_camp_opt("fleetScreen", "", "Manage Fleet & Refits" + fleet_tag))

		"shipyard":
			var n: Dictionary = d["node"]
			var st: Dictionary = C.shipyardStock(n)
			var is_ch: bool = bool(C._is_chorus())
			title = "Growth Cradle" if is_ch else "Shipyard"
			var unavail := []

			# Repair all
			var ra_plan: Dictionary = PreviewOp.plan(C, "repairAll", "", -1)
			if str(ra_plan["reason"]).is_empty():
				var tot_gain := 0.0
				for r in ra_plan["rows"]:
					tot_gain += float(r["delta"])
				opts.append(_camp_opt("repairAll", "", "Repair entire fleet (+%d hull) | %d %s" % [
					int(round(tot_gain)), int(round(float(ra_plan["price"]))), C.hullWord()
				]))

			# Per-ship promote, repair, upgrade Mk
			for sh in C.RUN["fleet"]:
				var suid := str(sh["uid"])
				if C.jt(sh["cap"].get("pending")):
					opts.append(_camp_opt("promote", suid, "Promote %s (%s)!" % [str(sh["cap"]["full_name"]), str(sh["name"])]))
				var rp: Dictionary = PreviewOp.plan(C, "repair", suid, -1)
				if str(rp["reason"]).is_empty():
					var g := 0.0
					for r in rp["rows"]:
						if str(r["stat_key"]) == "hull":
							g = float(r["delta"])
					opts.append(_camp_opt("repair", suid, "Repair %s (+%d hull) | %d %s" % [
						str(sh["name"]), int(round(g)), int(round(float(rp["price"]))), C.hullWord()
					]))
				var up: Dictionary = PreviewOp.plan(C, "upgradeMk", suid, -1)
				if str(up["reason"]).is_empty():
					var next_mk: String = str(C.roman(int(sh["mk"]) + 1))
					opts.append(_camp_opt("upgradeMk", suid, "Upgrade %s to Mk %s (+20%% hull, shields and dmg) | %d %s" % [
						str(sh["name"]), next_mk, int(round(float(up["price"]))), C.hullWord()
					]))
				elif int(sh["mk"]) < 3:
					unavail.append("%s Mk %s (%d %s: %s)" % [str(sh["name"]), C.roman(int(sh["mk"]) + 1), int(round(float(up["price"]))), C.hullWord(), str(up["reason"])])

			# Buy hulls (regular + captured Cinder Line)
			var all_hulls := []
			for h in st.get("hulls", []):
				all_hulls.append(str(h))
			for h in st.get("cap", []):
				all_hulls.append(str(h))
			for hid in all_hulls:
				var hp: Dictionary = PreviewOp.plan(C, "buyHull", hid, -1)
				var H: Dictionary = C.HULLS[hid]
				var cap_tag := " [Captured]" if bool(hp.get("captured", false)) else ""
				if str(hp["reason"]).is_empty():
					opts.append(_camp_opt("buyHull", hid, "Buy hull: %s%s (%s, %d CP, %d HP, %d Sh, spd %d) | %d %s" % [
						str(H["n"]), cap_tag, C.clsName(H.get("cls")), int(round(float(H.get("cp", 1)))),
						int(round(float(H["hp"]))), int(round(float(H.get("sh", 0)))), int(round(float(H.get("sp", 0)))),
						int(round(float(hp["price"]))), C.hullWord()
					]))
				else:
					unavail.append("%s (%d %s: %s)" % [str(H["n"]), int(round(float(hp["price"]))), C.hullWord(), str(hp["reason"])])

			# Buy refits
			var mods: Array = st.get("mods", [])
			for i in range(mods.size()):
				if C._has_num(st.get("sold", []), i):
					continue
				var mid := str(mods[i])
				var mp: Dictionary = PreviewOp.plan(C, "buyMod", "", i)
				var fit_ships := []
				for sh in C.RUN["fleet"]:
					if C.canFitModule(sh, mid):
						fit_ships.append(str(sh["name"]))
				var fit_s := (" [fits: " + ", ".join(PackedStringArray(fit_ships)) + "]") if not fit_ships.is_empty() else " [no open slot]"
				if str(mp["reason"]).is_empty():
					opts.append(_camp_opt("buyMod", str(i), "Buy refit: %s | %s | %d %s%s" % [
						C.modName(mid), str(C.MODULES[mid]["d"]), int(round(float(mp["price"]))), C.hullWord(), fit_s
					]))
				else:
					unavail.append("%s (%d %s: %s)" % [C.modName(mid), int(round(float(mp["price"]))), C.hullWord(), str(mp["reason"])])

			# Direct equip from hold inside shipyard
			for i in range((C.RUN.get("inventory", []) as Array).size()):
				var mid := str(C.RUN["inventory"][i])
				for sh in C.RUN["fleet"]:
					if C.canFitModule(sh, mid):
						opts.append(_camp_opt("equip", "%d:%s" % [i, str(sh["uid"])],
							"Fit from hold: %s -> %s | %s" % [C.modName(mid), str(sh["name"]), str(C.MODULES[mid]["d"])]))

			# Sector 3 late market
			for lo in C.lateShopOffers():
				if not C.jt(lo["done"]) and not C.jt(lo.get("full")) and bool(lo["ok"]):
					if str(lo["kind"]) == "relic":
						var rid := str(lo["r"])
						opts.append(_camp_opt("lateBuy", str(lo["id"]), "Sector 3 Market: %s | %s | %d %s" % [
							C.relicName(rid), str(C.RELICS[rid]["d"]), int(round(float(lo["cost"]))), C.hullWord()
						]))
					else:
						opts.append(_camp_opt("lateBuy", str(lo["id"]), "Sector 3 Market: +1 Command Cap | %d %s" % [
							int(round(float(lo["cost"]))), C.hullWord()
						]))

			# Eclipse cores
			var cores: Array = C.or_(C.RUN.get("cores"), [])
			for i in range(cores.size()):
				var tpl := str(cores[i])
				var cc := int(round(C.coreCost(tpl)))
				if float(C.RUN["credits"]) >= cc and C.fleetCP() + float(C.or_(C.HULLS[tpl].get("cp"), 1)) <= C.commandCap():
					opts.append(_camp_opt("restoreCore", str(i), "Rebuild mind-core: %s | %d credits" % [str(C.HULLS[tpl]["n"]), cc]))

			# Decommission ship (only when fleet > 1)
			if C.RUN["fleet"].size() > 1:
				for sh in C.RUN["fleet"]:
					opts.append(_camp_opt("sellShip", str(sh["uid"]), "Decommission %s (+%d %s, returns refits)" % [
						str(sh["name"]), int(round(C.sellValue(sh))), C.hullWord()
					]))

			opts.append(_camp_opt("yardFleet", "", "Open Fleet & Refits screen"))
			opts.append(_camp_opt("leaveYard", "", "Leave %s and return to map" % title))
			if not unavail.is_empty():
				body.append("Unavailable: " + "; ".join(PackedStringArray(unavail.slice(0, 5))))

		"fleet":
			var back := str(d.get("back", "map"))
			title = "Fleet & Refits"
			var inv: Array = C.RUN.get("inventory", [])
			if inv.is_empty():
				body.append("Hold inventory: empty.")
			else:
				var inv_s := []
				for m in inv:
					inv_s.append("%s (%s)" % [C.modName(m), str(C.MODULES[m]["d"])])
				body.append("Hold: " + "; ".join(PackedStringArray(inv_s)))
			for i in range(inv.size()):
				var mid := str(inv[i])
				for sh in C.RUN["fleet"]:
					if C.canFitModule(sh, mid):
						opts.append(_camp_opt("equip", "%d:%s" % [i, str(sh["uid"])],
							"Equip %s onto %s | %s" % [C.modName(mid), str(sh["name"]), str(C.MODULES[mid]["d"])]))
			for sh in C.RUN["fleet"]:
				if C.jt(sh["cap"].get("pending")):
					opts.append(_camp_opt("promote", str(sh["uid"]), "Promote %s (%s)" % [str(sh["cap"]["full_name"]), str(sh["name"])]))
				for j in range((sh["mods"] as Array).size()):
					var mid := str(sh["mods"][j])
					opts.append(_camp_opt("unequip", "%s:%d" % [str(sh["uid"]), j], "Unequip %s from %s" % [C.modName(mid), str(sh["name"])]))
			if back == "shipyard":
				opts.append(_camp_opt("backShipyard", "", "Back to Shipyard"))
			else:
				opts.append(_camp_opt("backMap", "", "Back to Sector Map"))

		_:
			for a in acts:
				if int(a[2]) == 1:
					opts.append(_camp_opt(str(a[0]), str(a[1]), "%s %s" % [str(a[0]), str(a[1])]))

	return {"screen_kind": kind, "title": title, "body": body, "options": opts}


func _camp_opt(act_name: String, arg: String, label: String) -> Dictionary:
	return {"domain": "campaign", "act": act_name, "arg": arg, "label": _clean_text(label)}


func _execute_campaign_option(opt: Dictionary) -> String:
	var act_name := str(opt.get("act", ""))
	var arg := str(opt.get("arg", ""))
	if act_name == "_skip_event":
		C.completeNode()
		C.mapScreen()
		return ""
	C.act(act_name, arg)
	return ""


func _format_map_node_option(n: Dictionary, intel) -> String:
	var t := str(n["type"])
	var is_hunter := bool(C.hunterNodeIs(n))
	var nname := "Growth Cradle" if (C._is_chorus() and t == "shipyard") else str(C.NODE_INFO.get(t, {}).get("n", t.capitalize()))
	var bits := []
	if is_hunter:
		var hunter = C.hunterRead()
		bits.append("HUNTER MEETING: %s (%s)" % [C.hunterFull(hunter), _faction_name(str(hunter["fac"]))])
	if t in ["battle", "elite", "boss"] or is_hunter:
		var dg: Dictionary = intel.danger(n)
		if not dg.is_empty():
			bits.append("Danger: %s" % str(dg["band"]))
		var ef: String = str(C.nodeFaction(n))
		if not is_hunter:
			bits.append(_faction_name(ef))
		if C.jt(n.get("enc")) and C.ENCOUNTERS.has(n["enc"]):
			bits.append("Obj: %s" % str(C.ENCOUNTERS[n["enc"]]["n"]))
		if C.jt(n.get("arch")) and C.ARCHETYPES.has(n["arch"]):
			var aname := str(C.ARCHETYPES[n["arch"]]["names"].get(ef, n["arch"]))
			bits.append("Fleet: %s" % aname)
		if C.jt(n.get("mod")) and C.NODE_MODS.has(n["mod"]):
			bits.append("Mod: %s" % str(C.NODE_MODS[n["mod"]]["short"]))
		var rw = n.get("rw")
		if rw is Dictionary:
			match str(rw.get("k", "")):
				"boon":
					var pname := str(C.PATRONS.get(rw.get("p"), {}).get("short", "Core"))
					bits.append("Reward: %s protocol" % pname)
					if t != "boss" or C.RUN["sector"] < 3:
						var hint := View.core_hint(C, rw)
						if hint != "": bits.append(hint)
				"mod": bits.append("Reward: Refit")
				"cred": bits.append("Reward: Bonus %s" % C.hullWord())
				"repair": bits.append("Reward: 25% repair")
		var offer := View.salvage_offer_line(View.stop(C, n)) if t == "elite" or is_hunter else ""   # issue 4049 Package 3A
		if offer != "":
			bits.append(offer)
		elif t == "elite" or is_hunter:
			bits.append("+Relic")
	else:
		bits.append(str(C.NODE_INFO.get(t, {}).get("d", "")))
	# Route lookahead (next stops reachable from this node)
	var next_types := []
	for e in C.RUN["map"]["edges"]:
		if str(e[0]) == str(n["id"]):
			var nxt = C.findNode(e[1])
			if nxt != null:
				next_types.append(str(nxt["type"]))
	if not next_types.is_empty():
		bits.append("Leads to: " + "/".join(PackedStringArray(next_types)))
	return "Jump to [%s] %s | %s" % [str(n["id"]), nname, " | ".join(PackedStringArray(bits))]


func _boon_relevance_note(bid: String, rarity: int) -> String:
	var rel: Dictionary = C.boonFleetRelevance(bid, rarity)
	if rel.is_empty():
		return ""
	if bool(rel.get("brace_blocked", false)):
		return " [0 ships can brace]"
	var ships: PackedStringArray = rel.get("ships", PackedStringArray())
	if not ships.is_empty():
		return " [fits: %s]" % ", ".join(ships)
	if bool(rel.get("capped", false)):
		return " [already at cap]"
	return " [0 matching ships now]"


# ======================= Decision Frame & Summary Rendering =======================

func _build_current_frame() -> Dictionary:
	var frame: Dictionary
	if bool(_meta.get("run_ended", false)) or C.ended:
		frame = {"screen_kind": "end", "title": "Run Ended", "body": [], "options": []}
	elif _in_live_battle():
		frame = _build_battle_options()
	else:
		frame = _build_campaign_options()
	for o in frame.get("options", []):
		if o is Dictionary and o.has("label"):
			o["label"] = _clean_text(str(o["label"]))
	return frame


func _print_frame(frame: Dictionary, recap: Array, state_path: String) -> void:
	if bool(_meta.get("run_ended", false)) or str(frame.get("screen_kind", "")) == "end":
		_print_run_ended(recap, state_path)
		return

	if not recap.is_empty():
		print("--- RECAP ---")
		var start_i := maxi(0, recap.size() - MAX_RECAP_LINES)
		if start_i > 0:
			print("  (%d earlier lines omitted)" % start_i)
		for i in range(start_i, recap.size()):
			print("  " + str(recap[i]))

	var phase_tag := _current_phase_tag().to_upper()
	var step_n := int(_meta.get("step_num", 0))
	print("=== EMBERS OF THE HOLLOW SUN | Step %d | %s (%s) ===" % [step_n, phase_tag, str(frame["screen_kind"])])

	if C.RUN is Dictionary:
		var fac_n := _faction_name(str(C.RUN["fac"]))
		var adm_id := str(C.RUN["admiral"])
		var adm_n := str(C.ADMIRALS.get(adm_id, {}).get("n", adm_id))
		var cmd_s := _command_status_line()
		print("Sector %d | Jump %d/7 | %s | Admiral: %s | %s | Diff: %s" % [
			_current_sector(), _current_jump(), fac_n, adm_n, cmd_s, str(_meta.get("difficulty", "standard"))
		])
		var cur_lbl := "Biomass" if C._is_chorus() else "Credits"
		var rel_s := _relics_compact()
		var boon_s := _boons_compact()
		var hold_s := _hold_compact()
		print("%s: %d | CP: %d/%d | Fleet HP: %d%% (%d ships) | Hold: %s | Salvage: %s | Protocols: %s" % [
			cur_lbl, _current_funds_int(), int(round(C.fleetCP())), int(round(C.commandCap())),
			_current_fleet_hp_pct(), (C.RUN["fleet"] as Array).size(), hold_s, rel_s, boon_s
		])

	if _in_live_battle():
		_print_battle_board(frame)
	else:
		if C.RUN is Dictionary:
			_print_campaign_fleet()
		print("--- %s ---" % str(frame["title"]))
		for bline in frame.get("body", []):
			print("  " + str(bline))

	var opts: Array = frame.get("options", [])
	print("--- OPTIONS (0..%d) ---" % maxi(0, opts.size() - 1))
	for i in range(opts.size()):
		print("  [%d] %s" % [i, str(opts[i]["label"])])
	print("Next: step --state %s --pick <idx> --why \"...\" --alts \"...\" --confusion \"...\"" % state_path)


func _print_campaign_fleet() -> void:
	print("Fleet:")
	for sh in C.RUN["fleet"]:
		var d: Dictionary = C.derive(sh)
		var H: Dictionary = C.HULLS[sh["tpl"]]
		var flag_s := "*" if str(sh["uid"]) == str(C.RUN.get("flagUid", "")) else " "
		var mods := []
		for m in sh["mods"]:
			mods.append(C.modName(m))
		var slots_s := "%d/%d" % [(sh["mods"] as Array).size(), int(C.z0(H.get("slots")))]
		var mod_txt := (" [" + ", ".join(PackedStringArray(mods)) + "]") if not mods.is_empty() else ""
		var ab_id := str(H.get("ab", ""))
		var ab_s := str(C.ABILITIES.get(ab_id, {}).get("n", ab_id)) if ab_id != "" else "None"
		var promo_s := " [PROMO]" if C.jt(sh["cap"].get("pending")) else ""
		print(" %s%s (%s Mk %s) | HP %d/%d | Sh %d | Spd %d | Ab: %s | Slots %s%s | Cap: %s (%s)%s" % [
			flag_s, str(sh["name"]), str(H["n"]), C.roman(sh["mk"]),
			int(ceil(float(sh["hp"]))), int(ceil(float(d["maxHp"]))), int(round(float(d["shMax"]))),
			int(round(float(d["speed"]))), ab_s, slots_s, mod_txt,
			str(sh["cap"]["full_name"]), C.rankName(sh["cap"]), promo_s
		])


func _print_battle_board(frame: Dictionary) -> void:
	var v: Dictionary = frame.get("view", api.view())
	var focus_u = frame.get("focus_unit")
	var threat: Dictionary = frame.get("threat", api.threat_both())
	var tdmg: Dictionary = threat.get("dmg", {})
	var cfg: Dictionary = api.R.B.get("cfg", {})
	var obj = v.get("obj")

	print("--- %s ---" % str(frame["title"]))
	print("  Objective: " + _battle_objective_line(obj, v))
	var ev = api.R.B.get("event")
	if ev is Dictionary and not api.R.jt(ev.get("done")):
		var ev_k := str(ev.get("k", ""))
		if int(v["round"]) >= int(api.R.z0(ev.get("warnR"))):
			var ev_n := str(C.BEVENTS.get(ev_k, {}).get("n", ev_k))
			print("  Battle Event Warning: %s on Round %d!" % [ev_n, int(ev.get("r", 0))])
	if api.R.B.get("well") is Dictionary:
		var wl: Dictionary = api.R.B["well"]
		print("  Hazard: Gravity well at (%d,%d) (pulls within %d hex, rim %d hex)." % [
			int(wl["q"]), int(wl["r"]), int(api.R.WELL_PULL), int(api.R.WELL_RIM)
		])
	for bline in frame.get("body", []):
		print("  " + str(bline))

	var p_wings := 0
	var e_wings := 0
	print("  FRIENDLY SHIPS:")
	for u in v["units"]:
		if u["side"] != "player" or bool(u["dead"]):
			continue
		if bool(u["squadron"]):
			p_wings += 1
			continue
		var st_tag := "ACTIVE" if (focus_u != null and str(u["id"]) == str(focus_u["id"])) else ("BRACED" if bool(u["braced"]) else ("DONE" if bool(u["activated"]) else "READY"))
		var uk := "%d,%d" % [int(u["q"]), int(u["r"])]
		var inc := int(round(float(tdmg.get(uk, 0.0))))
		var focus_mark := " [ENEMY FOCUS]" if str(v.get("focus", "")) == str(u["id"]) else ""
		var ab_s := _unit_ability_tag(u)
		var status_s := _unit_status_tags(u)
		print("    [%s] %s (%s) @(%d,%d) %s | HP %d/%d %s | Sh %d/%d | MP %d | %s | Threat ~%d%s%s" % [
			st_tag, str(u["name"]), _hull_cls(str(u["tpl"])), int(u["q"]), int(u["r"]), DIR_NAMES[int(u["facing"]) % 6],
			int(ceil(float(u["hp"]))), int(ceil(float(u["maxHp"]))), _sec_tag(u),
			int(round(float(api.R.z0(u.get("shp"))))), int(round(float(u["shMax"]))),
			int(round(float(u.get("moveLeft", u["mp"])))), ab_s, inc, focus_mark, status_s
		])
	if p_wings > 0:
		print("    + %d friendly wing squadron%s in flight" % [p_wings, "" if p_wings == 1 else "s"])

	print("  ENEMY SHIPS:")
	var aim_map := _enemy_aim_preview(v)
	for u in v["units"]:
		if u["side"] != "enemy" or bool(u["dead"]):
			continue
		if bool(u["squadron"]):
			e_wings += 1
			continue
		var dist_s := ("dist %dh" % int(api.R.hdist(focus_u, u))) if focus_u != null else ""
		var act_s := "DONE" if bool(u["activated"]) else "READY"
		var role_s := " [BOSS]" if bool(u["flagship"]) and str(cfg.get("kind", "")) == "boss" else (" [HUNTER]" if bool(u.get("hunter", false)) else (" [FLAG]" if bool(u["flagship"]) else ""))
		var status_s := _unit_status_tags(u)
		var w_s := _unit_weapons_compact(u)
		var aim_s := str(aim_map.get(str(u["id"]), ""))
		print("    [%s] %s (%s)%s @(%d,%d) %s %s | HP %d/%d %s | Sh %d/%d | Guns: %s%s%s" % [
			act_s, str(u["name"]), _hull_cls(str(u["tpl"])), role_s, int(u["q"]), int(u["r"]),
			DIR_NAMES[int(u["facing"]) % 6], dist_s, int(ceil(float(u["hp"]))), int(ceil(float(u["maxHp"]))),
			_sec_tag(u), int(round(float(api.R.z0(u.get("shp"))))), int(round(float(u["shMax"]))), w_s, aim_s, status_s
		])
	if e_wings > 0:
		print("    + %d enemy wing squadron%s in flight" % [e_wings, "" if e_wings == 1 else "s"])

	if focus_u != null:
		print("  ACTIVE SHIP GUNS (%s): %s" % [str(focus_u["name"]), _unit_weapons_compact(focus_u)])


func _print_run_ended(recap: Array, state_path: String) -> void:
	if not recap.is_empty():
		print("--- RECAP ---")
		var start_i := maxi(0, recap.size() - MAX_RECAP_LINES)
		for i in range(start_i, recap.size()):
			print("  " + str(recap[i]))
	var result := str(_meta.get("run_result", "lost"))
	print("RUN_ENDED: " + result)
	var pd: Dictionary = C.page.get("data", {}) if C.page.get("data") is Dictionary else {}
	var run = pd.get("run")
	if run is Dictionary:
		var st: Dictionary = run.get("stats", {})
		var cy: Dictionary = run.get("carry", {})
		var ending_line: String = str(C.runEnding(run, result == "won", bool(pd.get("abandoned", false))))
		if ending_line != "":
			print("  " + ending_line)
		print("  Faction: %s | Admiral: %s | Sector Reached: %d" % [
			_faction_name(str(run.get("fac", ""))), str(C.ADMIRALS.get(run.get("admiral"), {}).get("n", run.get("admiral", ""))),
			int(run.get("sector", 1))
		])
		print("  Record: %d battles won (%d elites, %d bosses) | %d enemy kills | %d ships lost" % [
			int(st.get("battles", 0)), int(st.get("elites", 0)), int(st.get("bosses", 0)),
			int(st.get("kills", 0)), int(st.get("lost", 0))
		])
		if not cy.is_empty():
			print("  Meta Earned: +%d Renown | +%d Admiral Mastery XP" % [
				int(round(float(cy.get("ren", 0)))), int(round(float(cy.get("mxGain", 0))))
			])
	print("Next: rate --state %s --checkpoint end --hook <1..5> --worthwhile <1..5> --notes \"...\"" % state_path)
	print("Then: summary --state %s" % state_path)


func _print_summary(records: Array, state_path: String) -> void:
	var decisions := 0
	var by_phase := {}
	var by_screen := {}
	var confusions := []
	var ratings := []
	for rec in records:
		var rtype := str(rec.get("record_type", ""))
		if rtype == "decision" or (rtype == "" and rec.has("picked_idx")):
			decisions += 1
			var ph := str(rec.get("phase", "unknown"))
			var sk := str(rec.get("screen_kind", "unknown"))
			by_phase[ph] = int(by_phase.get(ph, 0)) + 1
			by_screen[sk] = int(by_screen.get(sk, 0)) + 1
			var cf := str(rec.get("confusion", "")).strip_edges()
			if not cf.is_empty():
				confusions.append("Step %d [%s]: %s" % [int(rec.get("step_num", 0)), sk, cf])
		elif rtype == "rating":
			ratings.append(rec)

	var status := str(_meta.get("run_result", "in_progress")) if bool(_meta.get("run_ended", false)) else "in_progress"
	print("=== PLAYTEST SUMMARY ===")
	print("State: %s | Log: %s" % [state_path, _log_path_for(state_path)])
	print("Run: status=%s | seed=%d | faction=%s | admiral=%s | difficulty=%s | persona=%s" % [
		status, int(_meta.get("seed", 0)), str(_meta.get("faction", "")), str(_meta.get("admiral", "")),
		str(_meta.get("difficulty", "standard")), str(_meta.get("persona", "")) if str(_meta.get("persona", "")) != "" else "(none)"
	])
	var run = C.RUN if C.RUN is Dictionary else (C.page.get("data", {}).get("run") if C.page.get("data") is Dictionary else null)
	if run is Dictionary:
		var st: Dictionary = run.get("stats", {})
		print("Progress: Sector %d | Jump %d/7 | %s: %d | Fleet HP: %d%% (%d ships) | Battles: %d (Elites %d, Bosses %d) | Kills: %d | Lost: %d" % [
			int(run.get("sector", 1)), _current_jump(), "Biomass" if C._is_chorus() else "Credits",
			_current_funds_int(), _current_fleet_hp_pct(), (run.get("fleet", []) as Array).size(),
			int(st.get("battles", 0)), int(st.get("elites", 0)), int(st.get("bosses", 0)),
			int(st.get("kills", 0)), int(st.get("lost", 0))
		])
		print("Build: Protocols=%d | Salvage=%d | Hold Refits=%d" % [
			(run.get("boons", []) as Array).size(), (run.get("relics", []) as Array).size(), (run.get("inventory", []) as Array).size()
		])
	print("Decisions logged: %d (by phase: %s)" % [decisions, _dict_counts_str(by_phase)])
	print("By screen: " + _dict_counts_str(by_screen))
	print("Confusion entries: %d" % confusions.size())
	for c_line in confusions:
		print("  - " + c_line)
	print("Ratings (%d checkpoints):" % ratings.size())
	if ratings.is_empty():
		print("  (none yet)")
	else:
		var h_sum := 0.0
		var w_sum := 0.0
		for rt in ratings:
			var hv := int(rt.get("hook", 0))
			var wv := int(rt.get("worthwhile", 0))
			h_sum += hv
			w_sum += wv
			var n_s := (" | " + str(rt["notes"])) if str(rt.get("notes", "")) != "" else ""
			print("  - %s: Hook %d/5 | Worthwhile %d/5 (step %d, sec %d)%s" % [
				str(rt.get("checkpoint", "?")), hv, wv, int(rt.get("step_num", 0)), int(rt.get("sector", 1)), n_s
			])
		if ratings.size() > 1:
			print("  Average: Hook %.2f/5 | Worthwhile %.2f/5" % [h_sum / ratings.size(), w_sum / ratings.size()])


# ======================= formatting helpers =======================

func _current_phase_tag() -> String:
	return "battle" if _in_live_battle() else "campaign"


func _current_screen_kind() -> String:
	if _in_live_battle():
		if api.phase == "deployment":
			return "battle_deployment"
		if not api.ask().is_empty():
			return "battle_prompt"
		return "battle_turn"
	if C.modal_d is Dictionary:
		return str(C.modal_d.get("kind", "modal"))
	return str(C.page.get("kind", "none"))


func _current_sector() -> int:
	if C.RUN is Dictionary:
		return int(C.RUN.get("sector", 1))
	var pd: Dictionary = C.page.get("data", {}) if C.page.get("data") is Dictionary else {}
	if pd.get("run") is Dictionary:
		return int(pd["run"].get("sector", 1))
	return 0


func _current_jump() -> int:
	if C.RUN is Dictionary:
		var pos = C.RUN.get("pos")
		if pos != null:
			var n = C.findNode(pos)
			if n is Dictionary:
				return int(n.get("col", 0)) + 1
	return 0


func _current_funds_int() -> int:
	if C.RUN is Dictionary:
		return int(round(C.hullFunds()))
	return 0


func _current_fleet_hp_pct() -> int:
	if _in_live_battle():
		var hp := 0.0
		var mx := 0.0
		for u in api.R.B.get("units", []):
			if u["side"] == "player" and not api.R.jt(u.get("isSq")):
				hp += maxf(0.0, float(u["hp"])) if not api.R.jt(u.get("dead")) else 0.0
				mx += maxf(1.0, float(u["maxHp"]))
		return int(round(100.0 * hp / maxf(1.0, mx))) if mx > 0.0 else 0
	if C.RUN is Dictionary:
		var hp := 0.0
		var mx := 0.0
		for sh in C.RUN.get("fleet", []):
			hp += maxf(0.0, float(sh["hp"]))
			mx += maxf(1.0, float(C.derive(sh)["maxHp"]))
		return int(round(100.0 * hp / maxf(1.0, mx))) if mx > 0.0 else 0
	return 100


func _faction_name(fac: String) -> String:
	if C != null and C.FACTIONS is Dictionary and C.FACTIONS.has(fac):
		return str(C.FACTIONS[fac].get("n", fac))
	return fac


func _hull_cls(tpl: String) -> String:
	if C != null and C.HULLS is Dictionary and C.HULLS.has(tpl):
		return str(C.HULLS[tpl].get("cls", tpl))
	return tpl


func _command_status_line() -> String:
	if _in_live_battle():
		var ci: Dictionary = api.command_info()
		if ci.is_empty():
			return "Cmd: none"
		var st := "USED" if bool(ci.get("used", false)) else ("READY (P%d)" % int(ci.get("power", 1)))
		return "Cmd: %s [%s]" % [str(ci.get("label", "Command")), st]
	var adm: Dictionary = C.ADMIRALS.get(C.RUN.get("admiral", ""), {})
	var cmd = C.RUN.get("cmdOverride") if C.jt(C.RUN.get("cmdOverride")) else adm.get("cmd")
	if cmd is Dictionary:
		return "Cmd: %s" % str(cmd.get("n", "Command"))
	return "Cmd: none"


func _relics_compact() -> String:
	var rs: Array = C.RUN.get("relics", [])
	if rs.is_empty():
		return "none"
	var out := []
	for r in rs:
		out.append(C.relicName(r))
	return ", ".join(PackedStringArray(out))


func _boons_compact() -> String:
	var bs: Array = C.RUN.get("boons", [])
	if bs.is_empty():
		return "none"
	var out := []
	for b in bs:
		if C.BOONS.has(b["id"]):
			out.append(str(C.BOONS[b["id"]]["n"]))
	return ", ".join(PackedStringArray(out))


func _hold_compact() -> String:
	var inv: Array = C.RUN.get("inventory", [])
	if inv.is_empty():
		return "empty"
	var out := []
	for m in inv:
		out.append(C.modName(m))
	return ", ".join(PackedStringArray(out))


func _pending_promo_count() -> int:
	var n := 0
	for sh in C.RUN.get("fleet", []):
		if C.jt(sh["cap"].get("pending")):
			n += 1
	return n


func _event_title(ev) -> String:
	if not (ev is Dictionary):
		return "Event"
	if str(ev.get("t", "")) != "":
		return str(ev["t"])
	if str(ev.get("n", "")) != "":
		return str(ev["n"])
	return str(ev.get("id", "Event"))


func _battle_objective_line(obj, v: Dictionary) -> String:
	if not (obj is Dictionary):
		return "Destroy or rout the enemy fleet."
	var t := str(obj.get("type", "rout"))
	var base := str(C.ENCOUNTERS.get(t, {}).get("n", t.capitalize()))
	match t:
		"hold":
			var hx: Dictionary = obj.get("hex", {})
			return "%s at (%d,%d) | Score: You %d - %d Enemy (first to 3)" % [
				base, int(hx.get("q", 0)), int(hx.get("r", 0)), int(obj.get("score", 0)), int(obj.get("escore", 0))
			]
		"defend":
			var hx: Dictionary = obj.get("hex", {})
			return "%s at (%d,%d) | Station HP %d | Survive to Round %d" % [
				base, int(hx.get("q", 0)), int(hx.get("r", 0)), int(obj.get("hp", 0)), int(obj.get("rounds", 6))
			]
		"break":
			return "%s | Reach column >= %d (escaped: %d)" % [base, int(obj.get("exitC", 0)), int(obj.get("escaped", 0))]
		"intercept":
			return "%s | Destroy transports before row %d" % [base, int(obj.get("exitR", 0))]
		"hunt":
			return "%s | Destroy enemy flagship before end of Round %d" % [base, int(obj.get("rounds", 6))]
		"flagship":
			return "%s | Destroy the enemy flagship" % base
		_:
			var cur_cp: float = float(api.R.sideCP("enemy")) + float(api.R.riserCP("enemy"))
			var rout_at := float(api.R.B.get("cp0", {}).get("enemy", 0.0)) * 0.35
			if api.R.jt(api.R.B.get("hunterNoRout")):
				return "%s | Enemy fights to last hull (enemy CP left: %d)" % [base, int(round(cur_cp))]
			return "%s | Break enemy fleet (enemy CP %d, routs at <= %d)" % [base, int(round(cur_cp)), int(floor(rout_at))]


func _enemy_aim_preview(v: Dictionary) -> Dictionary:
	var out := {}
	if api == null or api.R == null or api.R.B == null or api.phase not in ["player", "enemy"]:
		return out
	var tp_in := {
		"B": api.R.B,
		"run": api.R.RUN,
		"meta": api.R.META,
		"tables": api.R.TB,
		"board_size": Vector2i(int(api.R.BW), int(api.R.BH)),
		"cut": api.R.CUT,
		"solid": api.R.SOLID,
		"level": str(api.R.AI_LEVEL),
		"phase": str(api.phase),
	}
	var focus_id := str(api.R.B["aiFocus"]["id"]) if api.R.B.get("aiFocus") is Dictionary else ""
	var scored: Dictionary = ThreatPreview.score(tp_in, focus_id, [])
	for eid in scored.keys():
		var rows: Array = scored[eid]
		if rows.is_empty():
			continue
		var top: Dictionary = rows[0]
		var tgt_name := _unit_name_in_view(v, str(top.get("id", "")))
		out[str(eid)] = " | aims: %s" % tgt_name
	return out


func _sec_tag(u: Dictionary) -> String:
	var sec = u.get("sec")
	if not (sec is Dictionary):
		return ""
	var parts := []
	for pair in [["prow", "P"], ["mid", "M"], ["eng", "E"]]:
		var s = sec.get(pair[0])
		if s is Dictionary:
			if bool(s.get("broken", false)):
				parts.append(pair[1] + ":BRK")
			else:
				parts.append("%s:%d" % [pair[1], int(ceil(float(s.get("hp", 0))))])
	return "[" + " ".join(PackedStringArray(parts)) + "]"


func _unit_ability_tag(u: Dictionary) -> String:
	var ab = u.get("ab")
	if ab == null or str(ab) == "":
		return "Ab: none"
	var ab_s := str(ab)
	if ab_s == "launch":
		return "Stance: " + str(u.get("stance", "strike"))
	var n := str(api.R.TB.ABILITIES.get(ab_s, {}).get("n", ab_s))
	if bool(u.get("abReady", false)):
		return "Ab: %s (READY)" % n
	var cd := int(api.R.z0(u.get("abCd")))
	return "Ab: %s (cd %d)" % [n, cd] if cd > 0 else "Ab: %s (idle)" % n


func _unit_status_tags(u: Dictionary) -> String:
	var tags := []
	if bool(u.get("burning", false)): tags.append("BURN")
	if bool(u.get("engHit", false)): tags.append("ENG-HIT")
	if bool(u.get("shieldOff", false)): tags.append("SH-OFF")
	if bool(u.get("regenLock", false)): tags.append("ION-LOCK")
	if bool(u.get("inSync", false)): tags.append("SYNC")
	if u.get("covered") != null: tags.append("COVERED")
	if u.get("rising") != null: tags.append("RISING-R%d" % int(u["rising"]))
	return (" {" + ",".join(PackedStringArray(tags)) + "}") if not tags.is_empty() else ""


func _unit_weapons_compact(u: Dictionary) -> String:
	var out := []
	for w in u.get("weapons", []):
		if str(w["kind"]) == "flak":
			continue
		var wn := str(w.get("name", w["id"]))
		var st := ""
		if not bool(w["ready"]):
			var cd := int(api.R.z0(w.get("cd")))
			st = "(cd %d)" % cd if cd > 0 else "(spent)"
		out.append("%s R%d/%s%s" % [wn, int(w["range"]), str(w["arc"]), st])
	return ", ".join(PackedStringArray(out)) if not out.is_empty() else "none"


func _unit_name_in_view(v: Dictionary, uid: String) -> String:
	for u in v.get("units", []):
		if str(u["id"]) == uid:
			return str(u["name"])
	return uid


func _dict_counts_str(d: Dictionary) -> String:
	if d.is_empty():
		return "none"
	var ks := d.keys()
	ks.sort()
	var parts := []
	for k in ks:
		parts.append("%s=%d" % [str(k), int(d[k])])
	return ", ".join(PackedStringArray(parts))


func _clean_text(s: String) -> String:
	return s.replace("\u2014", " - ").replace("\u2013", "-").replace("\u2212", "-").replace("\u2018", "'").replace("\u2019", "'").replace("\u201c", "\"").replace("\u201d", "\"").replace("\r", "").strip_edges()


func _event_outcome_summary(o: Dictionary) -> String:
	var chips := []
	var cur: String = str(C.hullWord())
	var r = o.get("r")
	if r is String and r == "derelictBoard":
		return " [60%: Refit +40 %s; 40%: -25%% hull on 1 ship +20 %s]" % [cur, cur]
	if not (r is Dictionary):
		return ""
	if C.jt(r.get("cred")): chips.append("+%s %s" % [C.numstr(r["cred"]), cur])
	if C.jt(r.get("credits")): chips.append("+%s %s" % [C.numstr(r["credits"]), cur])
	if C.jt(r.get("xp")): chips.append("+%s XP fleet" % C.numstr(r["xp"]))
	if C.jt(r.get("xpLow")): chips.append("+%s XP lowest" % C.numstr(r["xpLow"]))
	if C.jt(r.get("xpTop")): chips.append("+%s XP senior" % C.numstr(r["xpTop"]))
	if C.jt(r.get("healAll")): chips.append("+%s repair" % C.pct(r["healAll"]))
	if C.jt(r.get("repair")): chips.append("+%s repair" % C.pct(r["repair"]))
	if C.jt(r.get("repairOne")): chips.append("Full repair (1 ship)")
	if C.jt(r.get("upgradeOne")): chips.append("Mk upgrade + repair")
	if C.jt(r.get("mod")): chips.append("+1 Refit")
	if C.jt(r.get("modId")) and C.MODULES.has(r["modId"]): chips.append("Refit: " + str(C.modName(r["modId"])))
	if C.jt(r.get("relic")): chips.append("+1 Salvage relic")
	if C.jt(r.get("ship")) or C.jt(r.get("shipRaw")): chips.append("+1 Ship")
	if C.jt(r.get("hunterIntel")) or C.jt(r.get("weak")): chips.append("Reveal Hunter weakness")
	if C.jt(r.get("hunterClock")):
		var clk_f := float(r["hunterClock"])
		chips.append("Hunter clock %s%s" % ["+" if clk_f > 0.0 else "", C.numstr(clk_f)])
	if C.jt(r.get("clock")):
		var clk_f := float(r["clock"])
		chips.append("Hunter clock %s%s" % ["+" if clk_f > 0.0 else "", C.numstr(clk_f)])
	if C.jt(r.get("dmgOne")): chips.append("-%s hull (1 ship)" % C.pct(r["dmgOne"]))
	if C.jt(r.get("dmgBig")): chips.append("-%s hull (heaviest)" % C.pct(r["dmgBig"]))
	if C.jt(r.get("dmgFlag")): chips.append("-%s hull (flagship)" % C.pct(r["dmgFlag"]))
	if C.jt(r.get("dmgAll")): chips.append("-%s hull (all)" % C.pct(r["dmgAll"]))
	if C.jt(r.get("payMod")): chips.append("-1 Hold refit")
	if C.jt(r.get("payRelic")): chips.append("Give up salvage")
	if C.jt(r.get("ambush")): chips.append("Next battle: ambush")
	if C.jt(r.get("power")): chips.append("Flagship +25% dmg next battle")
	if C.jt(r.get("dmgPctUp")): chips.append("Fleet +10% dmg next battle")
	if C.jt(r.get("dmgPctDown")): chips.append("Fleet -10% dmg next battle")
	if C.jt(r.get("core")): chips.append("Free Core Protocol")
	if C.jt(r.get("fight")):
		var gr := "Boss-grade fight" if str(r.get("fightGrade", "")) == "boss" else "Elite fight"
		chips.append("%s vs %s" % [gr, _faction_name(str(r["fight"]))])
	if chips.is_empty():
		return ""
	return " [" + ", ".join(PackedStringArray(chips)) + "]"


func _short_text(s: String, limit: int) -> String:
	var c := _clean_text(s).replace("\n", " ")
	return c if c.length() <= limit else c.substr(0, limit - 3) + "..."


func _wrap_lines(text: String, max_len: int) -> Array:
	var out := []
	for para in text.split("\n"):
		var p := para.strip_edges()
		if p.is_empty():
			continue
		var words := p.split(" ")
		var cur := ""
		for w in words:
			if cur.is_empty():
				cur = w
			elif cur.length() + 1 + w.length() <= max_len:
				cur += " " + w
			else:
				out.append(cur)
				cur = w
		if not cur.is_empty():
			out.append(cur)
	return out
