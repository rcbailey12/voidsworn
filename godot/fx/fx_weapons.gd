extends RefCounted
# Weapon effects: every rules weapon kind (battery, flak, lance, torp, bio, gauss, sq) with its fire, travel and impact on
# shields and hulls by weight, and a faction look per weapon id (data.js FAC_WNAMES): the five cheap axes from the
# BattleTech study (colour, trail, count, smoke, timing) plus shape. Built to the A5 sheets (contrib/muse/reviews/
# a5_effects_sheets_synthesis.md); every number below is a starting value inside the sheets' testing ranges.
#
# Looks (Claude's calls, vetoable):
#   battery: macro (battery, hbattery: ripple broadside, muzzle blast, smoke ring, white-core shell tracer)
#            auto (autocannon: rapid small tracers), junk (Corsair turret: slow, irregular shell kicks)
#            las (Voidsworn las-turret and las-repeater: short hard-cored laser bolts)
#            plasma_cannon (fast cyan-white pulses), plasma (turbo and heavy turbo: slow, churning bolts and slag)
#            scatter (Corsair scrap scatter gun: a spray of junk tracers)   prism (Ithar shard: glassy prismatic needles)
#            needle (Ithar needle beam turret: a thin prismatic beam)
#   lance:   lance (Voidsworn penance lance)   ion (Hegemony: beam with crawling arcs, blue static wash)
#            pulsar (Ithar: the beam in travelling pulses), nlance (Eclipse: three compression beams)
#            doom (Eclipse corona arc: re-striking violet lightning)
#   torp:    torp (Voidsworn hellfire: armoured bodies, short plumes)   rockets (Corsair rattle-rocket pods: swarms of
#            small sooty rockets)   star (Ithar star torpedo: a little sun)
#   flak:    airbursts in the faction's style (Hegemony picket lasers, Chorus spores, Ithar mirror glints, Deathless
#            gauss shredder streaks, Corsair chaff)
#   bio:     spine (bioplasma: wobbling globs that splash and corrode)   tendril (Acid Thorns: a built bone thorn that shatters on contact)
#   gauss:   coil charge, a visible null slug, a punch-through with an exit spray
#   sq:      guns, bombs, sporeb: craft on a strafing run

const POOLS := preload("res://fx/fx_pool.gd")
const FactionIds := preload("res://rules/faction_ids.gd")   # R590: munition body files keep the old stems
const FRAGMENTS := preload("res://fx/fx_fragments.gd")
const PILOT := preload("res://fx/layers/pilot.gd")
const LAYERS := preload("res://fx/fx_layers.gd")   # issue 2419: the layer-split experiment switch (off by default)
const MISS := preload("res://fx/layers/miss.gd")   # issue 3123: misses carry past the target
const HULL := preload("res://fx/fx_hull.gd")
const SH := preload("res://fx/fx_shaders.gd")
const DEATH := preload("res://fx/fx_death.gd")
const WING := preload("res://render/squadron_wing.gd")
const CRAFT := preload("res://render/squadron_craft.gd")
const FLOOK := preload("res://fx/faction_look.gd")
const THORN := preload("res://fx/fx_acid_thorn.gd")   # issue 1877: Acid Thorns, the Chorus close-in weapon
const SPECIAL := preload("res://fx/fx_special.gd")
const HT := preload("res://render/hull_table.gd")   # issue 2499: attack-run and launch craft draw at the one craft length
const FLIPS := preload("res://fx/fx_flipbook_batch.gd")   # issue 3063: background weapon gas flipbooks, one draw per kind
const COMBAT_VFX := preload("res://fx/fx_combat_vfx.gd")   # issue 3563/3569: Stage 2 RTX 5080 combat VFX flipbooks
const SUBSTANCE := preload("res://fx/fx_substance.gd")   # issue 4154: what the struck hull is made of
const SMOKE := preload("res://fx/layers/smoke.gd")
const WARM_PACE := preload("res://fx/fx_warm_pace.gd")   # issue 4313: how many warm bodies enter per loading frame


# Issue 4217: cache cyclic layer scripts per FX instance in dstate instead of calling load() on every hit.
static func _mod(fx, path: String) -> GDScript:
	if fx != null and fx.dstate is Dictionary:
		var mods: Dictionary
		if fx.dstate.has("_fxw_mods"):
			mods = fx.dstate["_fxw_mods"]
		else:
			mods = {}
			fx.dstate["_fxw_mods"] = mods
		if mods.has(path):
			return mods[path]
		var sc: GDScript = load(path)
		mods[path] = sc
		return sc
	return load(path)

const LOOK_BY_ID := {
	"battery": "macro", "hbattery": "macro", "autocannon": "auto", "turret": "las", "laser": "plasma_cannon", "turbo": "plasma",
	"hturbo": "plasma", "scatter": "scatter", "shard": "prism", "lance": "lance", "ion": "ion", "pulsar": "pulsar",
	"doom": "doom", "torp": "torp", "htorp": "rockets", "startorp": "star", "flak": "flak", "spores": "spores",
	"gsentry": "gsentry", "bioplasma": "spine", "tendril": "tendril", "gauss": "gauss", "nlance": "nlance", "guns": "guns", "bombs": "bombs",
	"sporeb": "sporeb", "ram": "ram",
}
const DEFAULT_LOOK := {"battery": "macro", "flak": "flak", "lance": "lance", "torp": "torp", "bio": "spine", "gauss": "gauss", "sq": "guns"}
# weight 1 light, 2 medium, 3 heavy: banded from the shared weapon force (R493, RULEBOOK 6.9b, fx/weapon_weight.gd)
const WW := preload("res://fx/weapon_weight.gd")
const SHELL_SPEED := 160.0
# Plasma is light blue whoever fires it (Ryan, Oct 26): the bolt, its splash and the crater it leaves; the shape (a fat
# churning bolt, a splash crater with a droplet fan) carries the identity next to blue shields and the cyan interface
const PLASMA_COL := Color(0.52, 0.82, 1.0)
# A hit's momentum for the target's physical reaction (R50, fx_ship.hit_react): torpedoes and rams shove, slugs and
# shells kick, light guns tap, lances and ions are energy and barely move a ship at all (issue 4032: the heavy kinetic
# rounds weigh more; beams sell their weight with ENERGY_RING, heat and the brownout instead)
const REACT_IMPULSE := {"torp": 6.5, "star": 7.0, "ram": 8.0, "rockets": 2.4, "macro": 1.6, "plasma": 0.7, "gauss": 2.2,
	"auto": 0.3, "scatter": 0.35, "guns": 0.25, "las": 0.08, "prism": 0.12, "flak": 0.2, "pflak": 0.2, "mflak": 0.2,
	"gflak": 0.25, "spores": 0.1, "spine": 0.45, "tendril": 0.7, "sporeb": 0.2, "bombs": 0.8, "lance": 0.08, "needle": 0.05,
	"pulsar": 0.05, "ion": 0.03, "doom": 0.1, "nlance": 0.12, "gsentry": 0.25, "junk": 0.45, "plasma_cannon": 0.28}
const SHOOTER_RECOIL := {"macro": 0.16, "gauss": 0.16, "junk": 0.16, "plasma": 0.18, "spine": 0.18, "torp": 0.22, "rockets": 0.16,
	"star": 0.22}
# Issue 4533: point defence that fires a beam, a mirror bolt or a null rail. No shell gas, no kinetic core, no orange flash.
const CLEAN_FLAK := ["mflak", "gsentry", "pflak", "gflak"]
# Issue 4032: a beam or energy hit that reaches the hull rings the structure this hard (fx_ship.hit_react ring, impulse
# units) at weight 2, without the shove; light energy guns (las, prism) ring at half
const ENERGY_RING := 1.0
const PEN_STOP_GAP := 0.3   # seconds between two impact hit-stops, whatever the weapon (issues 4032 and 4283)
const ABSORBED_IMPULSE := 0.12
const PLASMA_HOT := Color(0.86, 0.95, 1.0)
# Projectile and muzzle profiles consumed by the shared STREAK and SPRITE masks.
const BOLT_SHELL := 9
const BOLT_ENERGY := 10
const BOLT_CRYSTAL := 11
const BOLT_SCRAP := 12
const BOLT_PLASMA := 30
const BOLT_BIO := 31
const BOLT_BOMB := 32
const MUZZLE_BALLISTIC := 33
const MUZZLE_ENERGY := 34
const MUZZLE_CRYSTAL := 35
const MUZZLE_BIO := 36
const MELT_SPOTS := 6   # R398: the acid hits a ship remembers for its melt death (fx_shaders MELT_GLOW holds six)
const CRIT_BEAT := 0.12
# Issue 1239 (F2.2): the shot that breaks a shield and still hurts the hull lands its hull fire this much after the
# shield failure's flash, so the two read as two beats instead of one orange smear
const BREAK_HULL_BEAT := 0.08
# F3 (feel pass, Ryan Nov 1: "effects looked very weak, especially at a distance and for smaller ships"): the size every
# effect is drawn at follows the ship (scale_k, a frigate 0.43, a super-dreadnought 2.07), which left a frigate's fire
# and the hits on it a fifth of a capital's. Fire and impact visuals now use at least these scales (geometry such as
# gun mounts and hull marks keeps the true one); the shader floors (fx_shaders px_world) then keep them readable at
# distance. Claude's calls, vetoable.
const VIS_K_FIRE := 0.75
const VIS_K_HIT := 0.85
# F3 round 2 set these under the old 65 px flash count so no hit ever waited on the budget (R186's root cause A). Issue
# 461 replaces them for hull hits with the ladder below; MUZ_PX still sizes muzzle flashes. HIT_PX is kept as the floor
# of the light, flak and bio hits that have no ladder row of their own.
const HIT_PX := [0.0, 34.0, 46.0, 56.0]     # impact flash by weight (light, medium, heavy): rows with no ladder step
const MUZ_PX := [0.0, 20.0, 26.0, 32.0]     # muzzle flash by weight
const HULL_LIGHT := 7.9                    # a hit's light on the plate (just under the 8 that counts as a flash)
# Issue 461, the hit ladder (docs/playbooks/deaths_and_hits.md "The hits, upgraded"): the flash of each family's hit, in
# pixels at 1080 at the battle camera, for a cruiser's gun on a cruiser. Starting points judged by eye in a moving fight,
# not gates (R187, R193). Every bright hit flash books the flash counter by area (fx.flash_at); a refused one keeps its
# size and colour with a slower rise.
# The torpedo's flash is 140 px, not the playbook's 154: a single 154 px flash is over the flash counter's limit on its
# own (15,606 px2 at 1080, a disc about 141 px across), so every torpedo took one of the three flashes a second, and in
# the 20-ship storm gate deaths' core flashes were then turned soft behind them (bench round 2). At 140 px a lone
# torpedo on a cruiser is under the limit and stays bright without spending the budget; a capital's gun or a capital
# target still makes it bigger (and counted).
# The needle (the Glasswright light beam turret) is drawn as a lance burn (family "lance") but sized from the energy row:
# it is a light gun, and a lance-sized burn on it would outrank the macro on the ladder.
const LADDER_PX := {"energy": [0.0, 40.0, 46.0, 52.0], "shell": [0.0, 44.0, 56.0, 64.0], "lance": [0.0, 70.0, 74.0, 78.0],
	"torp": 140.0, "torp_shield": 110.0, "torp_ripple": 156.0}
# ... scaled by the gun that fired (the firing hull's band) and by the ship hit (its band): a frigate's battery on a
# capital is a small bright bite, a battleship's on a frigate a big one.
const GUN_K := {"small": 0.85, "cruiser": 1.0, "capital": 1.2}
const TARGET_K := {"small": 0.8, "cruiser": 1.0, "capital": 1.2}
# Issue 538 (R193, "Flame only"; R208, "push harder"): flame still snuffs out within 0.70 s; thrown matter has its own
# longer life so it reads at camera 170. Seconds, low and high (each piece picks inside its range).
const SPARK_LIFE := Vector2(0.6, 1.6)      # cooling points and trails, independent of flame
const DEBRIS_LIFE := Vector2(3.5, 6.0)     # torn plates tumble and drift well past the flash
const GAS_LIFE := Vector2(2.0, 2.6)        # compact soot clears quickly
const EMBER_LIFE := Vector2(3.5, 7.0)      # cooling coals, no flicker
# How long the hot spot on the plate glows and cools before the mark (fx_breach) is all that is left, by family.
const HEAT_LIFE := {"energy": 1.5, "shell": 2.5, "lance": 3.0, "torp": 4.0}
const FLAME_CAP := 0.70                    # owner ruling: no flame lives longer (deaths_and_hits.md rule 2)
# How far a torpedo hit's light carries (world units; hexes are 17.3 across): about two hexes, so the hulls near it are
# lit for the length of the flash (audit item 11).
const TORP_LIGHT_REACH := 36.0
# Issue 4194 (LD-13): the light a glowing round carries across the board, before the shared weight scale (6.9b): its peak
# and its reach in world units. Point defence, flak and strike craft fire carry none. Every peak stays under HULL_LIGHT.
const TRANSIT_LOOKS := {"macro": [3.4, 20.0], "auto": [2.2, 16.0], "junk": [3.0, 18.0], "las": [2.8, 18.0],
	"plasma_cannon": [3.8, 20.0], "plasma": [4.6, 24.0], "scatter": [2.4, 16.0], "prism": [3.4, 20.0], "spine": [3.2, 20.0],
	"gauss": [4.4, 24.0], "torp": [4.4, 26.0], "rockets": [3.4, 22.0], "star": [5.6, 30.0]}
const TRANSIT_BEAM := [4.2, 24.0]          # a beam's light on the hulls it passes
# Issue 4337 (Pilot A): role-tuned weapon light_specular (~1.8-2.2; light_size stays 0.0) so shots and blasts drag crisp
# specular glints across hull plating.
const WEAPON_LIGHT_SPEC := {
	"auto": 1.80, "junk": 1.85, "scatter": 1.80, "las": 1.85, "prism": 1.90, "spine": 1.80,
	"macro": 2.00, "plasma_cannon": 1.95, "plasma": 2.05, "gauss": 2.15,
	"needle": 1.90, "pulsar": 2.05, "lance": 2.15, "ion": 2.15, "nlance": 2.15, "doom": 2.20,
	"rockets": 2.00, "torp": 2.15, "star": 2.20,
}
# Issue 4337 (Pilot A): HDR beam intensity ladder under AgX (~8-12 white-hot core, ~2-3 colored body, ~1-2 soft halo).
# Under reduce_flashing, calm multipliers stay strictly <= 1.0 so output never exceeds main's baseline.
const BEAM_HDR_LADDER := {
	SH.RIB_NEEDLE: {"core": 8.4, "body": 2.15, "halo": 1.25, "calm_core": 0.80, "calm_body": 0.80, "calm_halo": 0.75},
	SH.RIB_PULSAR: {"core": 9.4, "body": 2.40, "halo": 1.40, "calm_core": 0.84, "calm_body": 0.82, "calm_halo": 0.80},
	SH.RIB_LANCE: {"core": 10.6, "body": 2.65, "halo": 1.55, "calm_core": 0.88, "calm_body": 0.85, "calm_halo": 0.85},
	SH.RIB_ION: {"core": 10.4, "body": 2.60, "halo": 1.55, "calm_core": 0.88, "calm_body": 0.85, "calm_halo": 0.85},
	SH.RIB_NULL_LANCE: {"core": 10.2, "body": 2.55, "halo": 1.50, "calm_core": 0.86, "calm_body": 0.84, "calm_halo": 0.82},
	10: {"core": 11.4, "body": 2.85, "halo": 1.75, "calm_core": 0.92, "calm_body": 0.90, "calm_halo": 0.90},
}


static func weapon_light_specular(lk: String, heavy := false) -> float:
	var base := float(WEAPON_LIGHT_SPEC.get(lk, 1.95))
	return clampf(base + (0.10 if heavy else 0.0), 1.80, 2.20)


static func beam_hdr_ladder(kind: int, reduce_flashing := false) -> Dictionary:
	var row: Dictionary = BEAM_HDR_LADDER[kind] if BEAM_HDR_LADDER.has(kind) else BEAM_HDR_LADDER[SH.RIB_LANCE]
	if reduce_flashing:
		return {"core": float(row["calm_core"]), "body": float(row["calm_body"]), "halo": float(row["calm_halo"])}
	return {"core": float(row["core"]), "body": float(row["body"]), "halo": float(row["halo"])}
const ORDNANCE_RUNGS := {"rockets": 0.67, "torp": 1.0, "star": 1.28}
# Peaks stay below FLASH_LIGHT even on the star. Short reach stays below the Max SSIL gate.
const ORDNANCE_LIGHT := {"hatch": 2.0, "ignite": 5.0, "hull": 5.4, "shield": 4.2, "crit": 4.0,
	"hit_life": 0.30, "short_reach": 25.9}
const ORDNANCE_FIRE_LIFE := 0.22
# R303: only a brief distortion travels beyond the fireball. No visible disc stands off the hull.
const HIT_DISTORT_REACH := 7.0
# The standing scale probe reads this public name. It now measures the brief distortion, not a visible ring.
const BIG_HIT_RING := HIT_DISTORT_REACH
# The baked flash a _burst draws blooms past its pixel floor by about half again at the battle camera (bench round 1:
# a 40 px floor drew about 60 px of lit area), so ladder sizes are asked of it at this share.
const BURST_PX_K := 0.65
const SOFT_FLASH_POWER := 1.25
const FLASH_LIFT_POWER := 0.6
const MACRO_GLINT_LEAD := 0.11
# Issue 5388 (Wave A Weapon FX F8, Opus W6): pre-fire bore glow across the 5 non-gauss factions inside each gun's
# existing lead window (0 ms added turn time, skipped on Low, Reduce Flashing 0.45 cap via fx.gd shape 2, 0 new rng draws).
const GUN_CHARGE := {
	"macro": {"lead": 0.15, "col": Color.TRANSPARENT, "hot": 0.35, "size": 0.82, "px": 14.0},
	"plasma": {"lead": 0.10, "col": PLASMA_COL, "hot": 0.28, "size": 0.80, "px": 13.0},
	"plasma_cannon": {"lead": 0.05, "col": PLASMA_COL, "hot": 0.25, "size": 0.68, "px": 11.0},
	"junk": {"lead": 0.08, "col": Color(0.95, 0.36, 0.12), "hot": 0.18, "size": 0.72, "px": 12.0},
	"scatter": {"lead": 0.08, "col": Color(0.95, 0.36, 0.12), "hot": 0.18, "size": 0.72, "px": 12.0},
	"prism": {"lead": 0.07, "col": Color(0.45, 0.98, 0.76), "hot": 0.22, "size": 0.70, "px": 12.0},
	"spine": {"lead": 0.30, "col": Color.TRANSPARENT, "hot": 0.12, "size": 0.88, "px": 13.0},
}
const GUN_CHARGE_LIGHT_PEAK := 2.4
const GUN_CHARGE_LIGHT_REACH := 10.0
const CORRIDOR_LIFE := 0.35
const HEAVY_LANCE_CHARGE := 0.40   # issue 5388: weight 3+ heavy lance wind-up aligned with lance_charge audio
const GLANCE_ARMOR_SHARE := 0.5
const GAUSS_EXIT_REACH_K := 1.3
const HIT_VENT_DELAY := 0.18
const HIT_VENT_LIFE := 0.48
const CHORUS_WEEP := Color(0.50, 0.42, 0.13)   # ochre to olive ichor, never the lime of the organs' light
# Issue 281 run 6 (R150): the baked muzzle and impact gas read better about 1.5x bigger than run 5 shipped them.
const WEAPON_GAS_SCALE := 1.5

# Issue 4041: keep first-surface aim on small meshes, including the battle_frame_2336 ring.
const DENSE_RAY_TRIS := 4096


static func lossless_perf3() -> bool:
	return OS.get_environment("VS_LOSSLESS_PERF3") != "0"


# Issue 4308: fx.gd reads this once, in setup, into fx.perf4.
static func lossless_perf4() -> bool:
	return OS.get_environment("VS_LOSSLESS_PERF4") != "0"


# Issue 4313: as above, into fx.perf5.
static func lossless_perf5() -> bool:
	return OS.get_environment("VS_LOSSLESS_PERF5") != "0"


# Issue 4326: as above, into fx.perf6. The workers' share of it is fx_breach.gd and fx_death_plan_math.gd `perf6`.
static func lossless_perf6() -> bool:
	return OS.get_environment("VS_LOSSLESS_PERF6") != "0"


# Issue 4352: as above, into fx.visual_pilot_c. 0 draws the muzzles, shield hits, rounds and hull hits of before, for the
# look bench's pairs. Every new shader term is also multiplied by (1 - fx_calm), so Reduce Flashing draws the old look too.
static func visual_pilot_c() -> bool:
	return OS.get_environment("VS_VISUAL_PILOT_C") != "0"


# Closest facing plate under a scatter or crawl hint. No random draws, so a
# heavy beam cannot move the next contact.
static func _plate_sample(hull: HULL, hint: Vector3, outward: Vector3, skip := Vector3.INF) -> Dictionary:
	var points: PackedVector3Array = hull.sp
	var normals: PackedVector3Array = hull.sn
	var best := -1
	var distance := INF
	for i in points.size():
		var d := points[i].distance_squared_to(hint)
		if d >= distance or (outward != Vector3.ZERO and normals[i].dot(outward) <= 0.0):
			continue
		if points[i].distance_squared_to(skip) < 0.0025:
			continue
		best = i
		distance = d
	return {"p": points[best], "n": normals[best]} if best >= 0 else {}


# Issue 4171: the samples facing `outward` within `radius` of `centre`, in their stored order. A beam that crawls over one
# patch looked through every sample of the hull for each of its beats; now it finds the patch once and every beat picks
# from that. Picking from a patch that holds the whole reach of a beat gives the same plate as the full search.
static func _plate_patch(hull: HULL, centre: Vector3, outward: Vector3, radius: float) -> PackedInt32Array:
	var points: PackedVector3Array = hull.sp
	var normals: PackedVector3Array = hull.sn
	var patch := PackedInt32Array()
	var reach := radius * radius
	for i in points.size():
		if points[i].distance_squared_to(centre) <= reach and (outward == Vector3.ZERO or normals[i].dot(outward) > 0.0):
			patch.append(i)
	return patch


static func _patch_sample(hull: HULL, patch: PackedInt32Array, hint: Vector3, skip := Vector3.INF) -> Dictionary:
	var points: PackedVector3Array = hull.sp
	var best := -1
	var distance := INF
	for i in patch:
		var d := points[i].distance_squared_to(hint)
		if d >= distance or points[i].distance_squared_to(skip) < 0.0025:
			continue
		best = i
		distance = d
	return {"p": points[best], "n": hull.sn[best]} if best >= 0 else {}


# Comparison switch for bench and weapon layer checks.
static var _old_casing := false
static var _warned_looks := {}   # not GPU: weapon kinds and ids already reported


static func look_of(kind: String, wid: String, faction: String) -> String:
	var lk: String = LOOK_BY_ID.get(wid, "")
	var fallback := lk.is_empty()
	if fallback:
		lk = DEFAULT_LOOK.get(kind, "macro")
	if lk == "las":
		lk = {"glasswrights": "needle", "hullbreakers": "junk"}.get(faction, lk)
	if lk == "auto" and faction == "sunward":
		lk = "las"
	if kind == "torp" and wid == "torp" and faction == "hullbreakers":
		lk = "rockets"
	if lk == "flak":
		lk = {"meridian": "pflak", "chorus": "spores", "glasswrights": "mflak", "eclipse": "gflak"}.get(faction, "flak")
	if fallback and (not wid.is_empty() or not DEFAULT_LOOK.has(kind)):
		var key := [kind, wid]
		if not _warned_looks.has(key):
			_warned_looks[key] = true
			push_warning("FX weapon '%s' of kind '%s' is unknown. Using '%s'." % [wid, kind, lk])
	return lk


static func default_shots(lk: String) -> int:
	return {"macro": 4, "auto": 3, "las": 2, "plasma_cannon": 2, "plasma": 2, "scatter": 5, "prism": 3, "needle": 2, "lance": 1, "ion": 1,
		"pulsar": 2, "doom": 1, "torp": 1, "rockets": 2, "star": 1, "spine": 2, "tendril": 2, "gauss": 3, "guns": 3,
		"bombs": 2, "sporeb": 2, "nlance": 3, "junk": 3, "flak": 3, "ram": 1}.get(lk, 2)


# ---------------------------------------------------------------- the volley

# The cosmetic stream is independent of particle counts, frame steps and rules RNG.
# Each weapon keeps its cadence, with a small start delay and clumps and gaps.
# Issue 3001 (GFX-04): the shooter's stand-in muzzle when no authored muzzle or bearing plating fires this volley. The plating
# facing the target (RULEBOOK 6.7: effects start on the ship), else the hull's core; a flank-sac hull always uses its core so
# a missing mouth never turns into a gun on its skin. Fixed (no turret, no lead), marked so checks can tell it apart.
static func _mount_fallback(A, target_local: Vector3) -> Dictionary:
	var core: Vector3 = A.hull.core
	var d := target_local - core
	d = d.normalized() if d.length() > 1e-4 else Vector3(1, 0, 0)
	var p := core
	var n := d
	if A.hull.flank_sacs.is_empty():
		var plate: Dictionary = A.hull.surface(core, d)
		if not plate.is_empty():
			p = plate["p"]
			n = plate["n"]
	var wp: Vector3 = A.to_world(p)
	return {"p": wp, "attach_p": wp, "n": A.dir_world(n), "tur": -1, "lead": 0.0, "seat": 0, "mouth_forward": Vector3.ZERO,
		"fallback": true}


static func _volley_rng(fx) -> RandomNumberGenerator:
	var serial: int = int(fx.dstate.get("volley_serial", 0))
	fx.dstate["volley_serial"] = serial + 1
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("%d:volley:%d" % [fx.rng.seed, serial])
	return rng


static func _volley_pattern(rng: RandomNumberGenerator, count: int) -> Array:
	var pattern: Array = []
	var gaps: Array = []
	var span := 0.0
	var gap := rng.randi_range(0, maxi(count - 2, 0))
	for j in maxi(count - 1, 0):
		var step := rng.randf_range(1.65, 2.15) if j == gap else rng.randf_range(0.28, 0.75)
		gaps.append(step)
		span += step
	var accent := rng.randi_range(0, maxi(count - 1, 0)) if rng.randf() < 0.55 else -1
	# In a full salvo, one random gun stands out. One- and two-shot weapons
	# get that accent only sometimes, so a lone heavy stroke stays occasional.
	if accent < 0 and count >= 3:
		accent = gap
	var phase := rng.randf_range(0.0, 0.25)
	var cadence := rng.randf_range(0.85, 1.15)
	for j in count:
		pattern.append({"phase": phase, "size": rng.randf_range(0.82, 1.12) if j != accent else 1.6,
			"power": rng.randf_range(0.72, 1.08) if j != accent else 1.22,
			"spread": rng.randf_range(0.65, 1.5),
			"clump": j > 0 and phase - float(pattern[j - 1]["phase"]) < 0.8})
		if j < gaps.size():
			phase += float(gaps[j]) * float(count - 1) * cadence / span
	return pattern


static func volley(fx, aid: String, kind: String, tid: String, opts: Dictionary) -> Dictionary:
	var A = fx.ship(aid)
	var Tg = fx.ship(tid)
	if A == null or Tg == null:
		var warned: Dictionary = fx.dstate.get_or_add("missing_volley_ships", {})
		for id in [aid, tid]:
			if fx.ship(id) == null and not warned.has(id):
				warned[id] = true
				push_warning("FX volley skipped because ship '%s' is missing" % id)
		var shots: Array = opts.get("shots", [])
		var skipped := shots.size()
		if skipped == 0:
			var faction: String = A.faction if A != null else String(opts.get("faction", "sunward"))
			skipped = default_shots(look_of(kind, String(opts.get("weapon_id", "")), faction))
		return {"impacts": [], "surface_impacts": [], "fires": [], "done": 0.0, "skipped": skipped}
	var from_c: Vector3 = A.to_world(A.hull.c)
	return _volley(fx, A, from_c, kind, Tg, Tg.to_world(Tg.hull.c), opts)


static func volley_points(fx, from: Vector3, kind: String, to: Vector3, opts: Dictionary) -> Dictionary:
	return _volley(fx, null, from, kind, null, to, opts)


# The light, medium and heavy recipes the effects pick by. With a 2436 weapon layer on (muzzle, impact or shield) the class
# comes from the shared force bands (R493): under 6 light, 17 and over heavy. With the layers off, today's effects keep
# today's class exactly (Codex on PR 2461: switching the layers off must not change the shipped look); TODAY_CLASS retires
# with the switch when the layers become the default, and sizes no layer piece.
const TODAY_CLASS := {
	"autocannon": 1, "flak": 1, "scatter": 1, "guns": 1, "turret": 1, "spores": 1, "gsentry": 1,
	"battery": 2, "laser": 2, "turbo": 2, "bioplasma": 2, "shard": 2, "gauss": 2, "ion": 2, "pulsar": 2, "sporeb": 2, "bombs": 2,
	"hbattery": 3, "hturbo": 3, "lance": 3, "nlance": 3, "torp": 3, "htorp": 3, "startorp": 3, "doom": 3, "tendril": 3, "ram": 3,
}
# A ram has no weapon row in the rules tables (weapon_weight.fire falls back to 11, a medium gun). It is a whole hull
# striking, so it takes the heavy band's start: the same heavy recipe and shove it has today.
const RAM_FORCE := 17.0
# Issue 4556: the hits no gun fires. The rules send the name of the ability, boon or station, which is no look, so each takes
# a real gun's look and a force on the one scale (RULEBOOK 6.9b): [look, force]. A spinal shell, a reactor and a shockwave
# strike like a ram, a station's guns like the lightest heavy round, counter-fire like a heavy battery.
const SPECIAL_HITS := {"nova": ["torp", RAM_FORCE], "chain_boom": ["torp", RAM_FORCE], "ram_splash": ["ram", RAM_FORCE],
	"station": ["macro", 15.0], "riposte": ["macro", 10.0], "arc_short": ["ion", 12.0], "ion_pulse": ["ion", 12.0]}
# Issue 4556 (audit F05, F08): what a hit asks of the clock and the camera: [frames stopped, frames on a crit, punch, shake].
# The crit's frames are asked for at the contact, because its own beat comes 0.12 s later, while _hit_stop's gate is shut.
# A ram is the hardest shove in REACT_IMPULSE, so it has its own row.
# Issue 4748: a heavy shell's shake is a jolt that only comes with its stop, so a six-shell volley jolts once.
const HIT_FEEL := {"ram": [6, 6, 0.018, 0.55], "ordnance": [4, 6, 0.012, 0.4], "heavy": [2, 3, 0.004, 0.24]}
const CRIT_SHAKE := 0.22   # issue 4748: a crit's own beat, CRIT_BEAT after the contact
# A ram's second, lighter jolt: [seconds after the contact, shake, world units further down the ram's line]
const RAM_FOLLOW := [0.1, 0.3, 14.0]
# Issue 4556 (audit F13): the zoom nudge of an area blast. It never stops the clock: each ship it strikes brings its own stop.
const BLAST_PUNCH := 0.006
const REACTOR_PUNCH := 0.010


static func weapon_force(wid: String) -> float:
	return RAM_FORCE if wid == "ram" else WW.fire(wid)


static func weight_class(force: float) -> int:
	return 1 if force < WW.BAND_STARTS[0] else (3 if force >= WW.BAND_STARTS[2] else 2)


static func recipe_class(wid: String, lk: String, force: float) -> int:
	if LAYERS.on("muzzle") or LAYERS.on("impact") or LAYERS.on("shield"):
		return weight_class(force)
	return int(TODAY_CLASS.get(wid, 3 if lk in ["lance", "doom", "torp", "star"] else 2))


# Issue 2436: the weapon layers size their baked pieces from the shared force of the weapon being drawn this frame
# (fx/layers/book.gd size); a volley or a standalone hit notes it before it draws.
static func note_force(fx, force: float) -> void:
	fx.dstate["lw_force"] = {"f": force, "now": fx.now}


# The force noted this frame, else the shared fallback. A round keeps its own (the projectile record's "force"), because
# it ignites frames later, after other weapons have fired (Artoo on PR 2461).
static func noted_force(fx) -> float:
	var c: Dictionary = fx.dstate.get("lw_force", {})
	return float(c["f"]) if not c.is_empty() and float(c["now"]) == float(fx.now) else WW.FALLBACK_FORCE


# The force of the hit in hand: its gun's own, else the one noted for it. A special source is in no weapon table (issue 4556).
static func _struck_force(fx, hd: Dictionary) -> float:
	var gun := _str_field(hd, "weapon")
	return weapon_force(gun) if LOOK_BY_ID.has(gun) else noted_force(fx)


# Capture A keeps the original per-shot recoil. B and C use one 2.5% or 4% hull stroke.
static func brace_kick_scale() -> float:
	var raw := OS.get_environment("VS_BRACE_KICK_SCALE").strip_edges()
	var value := raw.to_float() if raw.is_valid_float() else 1.0
	return clampf(value, 0.0, 1.6) if is_finite(value) else 1.0


static func _volley(fx, A, from_c: Vector3, kind: String, Tg, to_c: Vector3, opts: Dictionary) -> Dictionary:
	var wid = String(opts.get("weapon_id", ""))
	var hero_torp: bool = wid in ["htorp", "startorp"]   # ordinary Hullbreaker torps share the rockets look
	var faction: String = A.faction if A != null else String(opts.get("faction", "sunward"))
	var fac: Dictionary = fx.faction_info(faction)
	var lk = look_of(kind, wid, faction)
	# Needle turrets use the lance impact look, but are routine light guns.
	var exact: bool = lk == "gauss" or (lk != "needle" and family_of(lk) == "lance")
	var force: float = weapon_force(wid)
	var w: int = recipe_class(wid, lk, force)
	note_force(fx, force)
	var shots: Array = opts.get("shots", [])
	if shots.is_empty():
		for i in default_shots(lk):
			shots.append(true)
	var hits: Array = opts.get("hits", [])
	var quad = int(opts.get("quad", -1))
	var T0: float = fx.now
	var ka_geo: float = A.scale_k() if A != null else 1.0
	var ka: float = maxf(ka_geo, VIS_K_FIRE)
	var kt: float = maxf(Tg.scale_k() if Tg != null else 1.0, VIS_K_HIT)
	# R46: both plasma weapons keep the same light blue from muzzle to impact.
	var col: Color = PLASMA_COL if lk in ["plasma", "plasma_cannon"] else fac["weapon"]
	# Doom uses its own deep violet core (issue 1503, was R263 green); the R271 null tracer uses the faction's violet-white.
	if lk == "doom" and fac.has("weapon_core"):
		col = fac["weapon_core"]
	# Issue 461: a hit is sized by the gun that fired it as well as by the ship it lands on
	var gk: float = float(GUN_K[A.hull.fx_band()]) if A != null else 1.0
	var tk: float = float(TARGET_K[Tg.hull.fx_band()]) if Tg != null else 1.0
	# mounts: the guns that can bear (never backward), from the attach point service (issue 370): the slot's authored
	# muzzles, else the plating the station rays found, else none (the volley's effects are skipped and counted)
	# issue 560 (RULEBOOK 6.17): a muzzle on a turret comes back where the turned barrel will put it, with the time the turret
	# arrives; that shot waits for it ("lead"), so the flash and the tracer start at the turned barrel. Fixed guns have no lead.
	var mounts: Array = []
	var launch_seats: Array[Vector3] = []
	var guided: bool = lk in ["torp", "rockets", "star"]
	if A != null:
		var tl: Vector3 = A.xf().affine_inverse() * to_c
		var heavy: bool = lk in ["lance", "ion", "pulsar", "doom", "nlance", "torp", "star", "gauss"]
		A.hull.turret_clock = T0
		for m in A.hull.guns(int(opts.get("slot", -1)), wid, tl, maxi(shots.size(), 1), heavy, exact):
			if m.is_empty():
				continue
			var mp: Vector3 = m["p"]
			var aim_from := Vector3.INF
			if guided:
				launch_seats.append(mp)
			if m["src"] == "ray":
				# Keep seeded first-surface rays at the original station clearance.
				# Moving the visible flash closer to the plate must not move the hit.
				if exact:
					aim_from = A.to_world(mp + (m["n"] as Vector3) * 0.15 * ka_geo)
				mp += (m["n"] as Vector3) * 0.04 * ka_geo   # a station ray's hit: flush at the plate without floating off
			elif m["src"] == "bow":
				mp += Vector3(0.03 * ka_geo, 0, 0)          # flush at the bow cannon tip, no empty-space gap
			var world_mp: Vector3 = A.to_world(mp)
			mounts.append({"p": world_mp, "attach_p": world_mp, "n": A.dir_world(m["n"]), "f": A.dir_world(m["f"]) if m.has("f") else A.dir_world(m["n"]),
				"src": str(m.get("src", "")), "tur": int(m.get("tur", -1)),
				"r": float(m.get("r", 0.0)), "aim_from": aim_from,
				"lead": maxf(0.0, float(m.get("arrive", T0)) - T0), "iris": m.get("iris"), "seat": int(m.get("seat", 0)),
				"mouth_forward": A.dir_world(m["f"]) if m.has("seat") else Vector3.ZERO})
		if mounts.is_empty():
			# no muzzle on this hull for this weapon and no plating that bears (logged and counted by the hull as a skip).
			# Issue 3001 (GFX-04): the damage and the sound still play, so the target's hit visuals must too. The shots
			# leave from the hull itself: the plating facing the target, or the hull's core when no plating is found or
			# the hull fires from flank sacs (a missing mouth never becomes a gun on the skin there).
			mounts.append(_mount_fallback(A, tl))
		if lk not in _BEAM_LOOKS:   # beams already follow their live socket
			A.lock_muzzles(T0, mounts)
	else:
		for i in maxi(shots.size(), 1):
			mounts.append({"p": from_c, "n": (to_c - from_c).normalized()})
	var impacts: Array = []
	var surface_impacts: Array = []
	var fires: Array = []
	var done = 0.0
	var hj = 0
	var total = shots.size()
	var rhythm := _volley_rng(fx)
	var pattern := _volley_pattern(rhythm, total)
	var clusters := {}   # hit section -> last real surface point in this volley
	# Count-only callers retain the old fallback. Live battle events identify each intercepted shot.
	var pd_by_shot: Dictionary = opts.get("pd_by_shot", {})
	var pd_left := maxi(int(opts.get("pd", 0)), 0) if pd_by_shot.is_empty() else 0
	var pd_cued := {}
	var tur_last := {}    # turret -> its last shot's fire time: it holds its aim through that, then trains back to rest
	var froms: Array = []   # each shot's muzzle (world) and turret (-1 for a fixed gun), for the checks
	# issue 1239: each hit's point on the target's shield (shield frame; INF when it never touched the shield), so the
	# battle can aim the shield failure at the shot that broke it; break_k is that hit (-1: none breaks the shield)
	var hit_pts: Array = []
	var shot_pts: Array = []   # each shot's aim point (world), so the checks can follow every projectile to its own shot
	var break_k := int(opts.get("break_k", -1))
	var last_guided_hit := -INF
	var kick_scale := brace_kick_scale()
	var beam_end := 0.0
	var last_stroke := {}
	var charged_barrels := {}
	var charged_lights := {}
	var corridor_done := false
	for i in total:
		var hit: bool = bool(shots[i])
		var hd: Dictionary = {}
		var hk := -1
		if hit:
			hd = hits[hj] if hj < hits.size() else {"shield": 0, "hull": 1, "section": "mid", "crit": false}
			hk = hj
			hj += 1
		elif lk in ["torp", "rockets", "star"] and (pd_by_shot.has(i) or pd_left > 0):
			hd = {"pd": true}
			var id := str(pd_by_shot.get(i, ""))
			if not id.is_empty():
				hd["pd_ship"] = id
				hd["pd_cue"] = not pd_cued.has(id)
				pd_cued[id] = true
			elif pd_left > 0:
				pd_left -= 1
		var m: Dictionary = mounts[i % mounts.size()]
		var from: Vector3 = m["p"]
		var aim_hint := {} if hit else _miss_aim_hint(A, m, lk, wid, to_c, opts)
		var tgt = _target(fx, Tg, to_c, from, hit, hd, quad, kt, pattern[i], rhythm, clusters, false, exact, hero_torp,
			m.get("aim_from", Vector3.INF), aim_hint)
		tgt["gk"] = gk
		tgt["tk"] = tk
		if not hit and bool(opts.get("burst", false)):
			tgt["burst"] = true   # issue 3111: the rules burst this volley on the target (fx/layers/miss.gd)
		# issue 3123: a miss flies on past the target; moved here so the volley's points report the carried end
		MISS.carry(fx, load("res://fx/fx_weapons.gd"), lk, tgt, from, Tg, hd)
		tgt["shot_by"] = _spark_faction(A)
		shot_pts.append(tgt["p"])
		if hk >= 0:
			hit_pts.append(_shield_lp(tgt))
			if hk == break_k:
				tgt["breaking"] = true
		if bool(opts.get("debug", false)):
			# (tests: where each shot strikes, in world space and relative to the target's centre)
			var tp: Vector3 = Tg.root.global_position if Tg != null else to_c
			print("[fx] shot %d %s from %s hit %s (rel %s) n %s shield %s miss %s sec %s" % [i, lk, str(from), str(tgt["p"]),
				str((tgt["p"] as Vector3) - tp), str(tgt["n"]), str(tgt.get("shield", false)), str(tgt.get("miss", false)),
				str(hd.get("section", ""))])
		var mouth_forward: Vector3 = m.get("mouth_forward", Vector3.ZERO)
		var launch_seat := launch_seats[i % launch_seats.size()] if not launch_seats.is_empty() else Vector3.INF
		var iris: MeshInstance3D = m.get("iris")
		# The stage 7 mesh's local Z is the mouth's width. Keep the glint
		# on that scale, separate from the weapon-class scale of the beam.
		var iris_width := iris.get_aabb().size.z * iris.global_basis.z.length() if iris != null else 0.0
		var mount_ready: float = T0 + float(m.get("lead", 0.0))
		var r = _shot(fx, lk, kind, w, i, total, from, m["n"], tgt, mount_ready, col, fac, A, Tg, hd, ka, kt, faction, pattern[i], rhythm, hero_torp, last_guided_hit, mouth_forward, launch_seat, iris_width, float(m.get("r", 0.0)))
		if hit and guided:
			last_guided_hit = float(r[3])
		var gun := int(m.get("tur", -1))
		var fire_at := float(r[2])
		beam_end = maxf(beam_end, float(r[4]))
		if lk == "nlance":
			# Use the next actual fire time, including the salvo rhythm and turret lead.
			if i > 0: last_stroke["replaced_at"] = fire_at
			last_stroke = fx.dstate["beam_poses"].back()
		if iris != null:
			A.hull.iris_fire(iris, fire_at)
		if GUN_CHARGE.has(lk):
			if LAYERS.on("muzzle") and fx.quality != "low":
				var barrel_key := "%d|%s" % [gun, str(from.snapped(Vector3(0.05, 0.05, 0.05)))]
				if not charged_barrels.has(barrel_key):
					charged_barrels[barrel_key] = true
					var light_key := ("tur:%d" % gun) if gun >= 0 else barrel_key
					var charge_lit: bool = not charged_lights.has(light_key)
					charged_lights[light_key] = true
					_gun_charge(fx, lk, from, m.get("attach_p", from), (tgt["p"] as Vector3) - from, m["n"],
						fire_at, mount_ready, col, ka * float(pattern[i].get("size", 1.0)), A, charge_lit)
				if not corridor_done:
					corridor_done = true
					_heavy_corridor(fx, lk, wid, w, from, tgt["p"], fire_at, ka)
				if lk == "macro" and A != null and gun < 0:
					fx.rng.randf()   # retired fixed-gun glint sprite's draw
			elif lk == "macro" and A != null and gun < 0:
				# Legacy control arm (VS_LAYER_SPLIT=off) or Low quality (where _gun_charge skips): keep fixed-gun ignition sprite.
				fx.spr(from, fire_at - MACRO_GLINT_LEAD, MACRO_GLINT_LEAD, col.lerp(Color.WHITE, 0.65),
					1.2, 0.85 * ka, 0.45 * ka, 18, Vector3.ZERO, 0.0, 0.0, 0.0, 14.0)
		if A != null and SHOOTER_RECOIL.has(lk):
			if kick_scale == 0.0 and A.hull_pivot != null and not fx.reduce_motion and not A._reduce_motion():
				var inv: Transform3D = A.xf().affine_inverse()
				var lp := inv * from
				var back := (inv.basis * (from - (tgt["p"] as Vector3))).normalized()
				var recoil: float = _hit_impulse(lk, w, false) * float(SHOOTER_RECOIL[lk])
				fx.later(fire_at, func l_recoil() -> void: A.hit_react(fx, recoil, lp, back, "recoil"))
			if gun >= 0:
				A.hull.turret_fire(gun, fire_at, (0.42 if w >= 3 else 0.30) * ka_geo)
		elif A != null and gun >= 0 and A.hull != null:
			# R412 recoil (Neon on PR 1699): every turreted gun kicks back; the light guns with a shorter stroke
			A.hull.turret_fire(gun, fire_at, TURRET_LIGHT_KICK * ka_geo, false)
		if gun >= 0:
			tur_last[gun] = maxf(float(tur_last.get(gun, -INF)), fire_at)
		var origin := {"p": from, "tur": gun}
		if bool(m.get("fallback", false)):
			origin["fallback"] = true   # issue 3001: drawn from the hull's stand-in muzzle (see _mount_fallback)
		if not mouth_forward.is_zero_approx():
			origin["seat"] = m["seat"]
		froms.append(origin)
		impacts.append(float(r[0]) - T0)
		surface_impacts.append((float(fx.dstate["_shot_surface_at"]) if fx.dstate.has("_shot_surface_at") else float(r[0])) - T0)
		fires.append(float(r[2]) - T0)
		done = maxf(done, float(r[1]) - T0)
		if Tg != null and hit:
			Tg.busy_until = maxf(Tg.busy_until, float(r[0]))
	for k in tur_last:
		A.hull.turret_release(int(k), float(tur_last[k]))
	if A != null and lk != "ram" and not fires.is_empty():
		var light: bool = w == 1 or wid == "turret"
		A.brace_volley(fx, to_c - from_c, T0 + float(fires.min()), T0 + float(fires.max()), beam_end, guided, light, kick_scale)
	if A != null and not A.hull.flank_sacs.is_empty() and not fires.is_empty():
		var focus_ref: WeakRef = weakref(Tg) if Tg != null else null
		A.hull.follow_flank_target(func() -> Vector3:
			var target = focus_ref.get_ref() if focus_ref != null else null
			return target.to_world(target.hull.core) if target != null and not target.gone else to_c,
			T0 + maxf(0.70, float(fires.max())))
	return {"impacts": impacts, "surface_impacts": surface_impacts, "fires": fires, "done": done, "muzzles": froms, "hit_pts": hit_pts, "points": shot_pts}


# Issue 1239: where a shot met the target's shield, in the shield's frame (INF when it never touched it).
static func _shield_lp(tg: Dictionary) -> Vector3:
	if bool(tg.get("shield", false)) and tg.has("local"):
		return tg["local"]
	if tg.has("through"):
		return (tg["through"] as Dictionary)["local"]
	return Vector3.INF


const _BOX_EDGES := [
	[0, 1], [2, 3], [4, 5], [6, 7],
	[0, 2], [1, 3], [4, 6], [5, 7],
	[0, 4], [1, 5], [2, 6], [3, 7],
]
const _FIXED_PROW_LOOKS := ["lance", "ion", "nlance", "torp", "rockets", "star"]
const _BEAM_LOOKS := ["lance", "ion", "pulsar", "nlance", "doom", "needle"]
const _CRAFT_LOOKS := ["guns", "bombs", "sporeb"]
const _ORDNANCE_LOOKS := ["torp", "rockets", "star"]


# Resolve weapon mount aim direction and firing arc constraint for arc-clamped miss rays (#029, issue 4127).
static func _miss_aim_hint(A, m: Dictionary, lk: String, wid: String, to_c: Vector3, opts: Dictionary) -> Dictionary:
	var arc := str(opts.get("arc", ""))
	var tur := int(m.get("tur", -1))
	var src := str(m.get("src", ""))
	var ship_fwd: Vector3 = A.dir_world(Vector3(1, 0, 0)).normalized() if A != null else Vector3.ZERO
	var raw_f: Vector3 = m["f"] if m.has("f") else m.get("n", Vector3.ZERO)
	var mount_dir: Vector3 = raw_f.normalized() if not raw_f.is_zero_approx() else Vector3.ZERO
	if arc not in ["F", "P", "S", "T", "R"]:
		if tur >= 0:
			arc = "T"
		elif src == "bow":
			arc = "F"
		elif src == "hp" and A != null and not mount_dir.is_zero_approx():
			var lf: Vector3 = (A.xf().basis.inverse() * mount_dir).normalized()
			if lf.x > 0.65:
				arc = "F"
			elif lf.x < -0.65:
				arc = "R"
			elif lf.z >= 0.0:
				arc = "P"
			else:
				arc = "S"
		elif lk in _FIXED_PROW_LOOKS or (lk in ["pulsar", "doom"] and tur < 0):
			arc = "F"
		elif A != null and wid in ["battery", "hbattery", "hturbo", "scatter"]:
			var tl: Vector3 = A.xf().affine_inverse() * to_c - A.hull.core
			if absf(tl.z) > absf(tl.x) * 0.5:
				arc = "P" if tl.z >= 0.0 else "S"
			else:
				arc = "F" if tl.x >= 0.0 else "T"
		else:
			arc = "T"
	var fixed := tur < 0 and arc != "T"
	var arc_axis := Vector3.ZERO
	var arc_half := PI
	if A != null and arc != "T":
		match arc:
			"F":
				arc_axis = ship_fwd
				arc_half = deg_to_rad(60.5)
			"R":
				arc_axis = -ship_fwd
				arc_half = deg_to_rad(60.5)
			"P":
				arc_axis = A.dir_world(Vector3(0, 0, 1)).normalized()
				arc_half = deg_to_rad(60.5)
			"S":
				arc_axis = A.dir_world(Vector3(0, 0, -1)).normalized()
				arc_half = deg_to_rad(60.5)
	return {
		"arc": arc,
		"fixed": fixed,
		"lk": lk,
		"wid": wid,
		"mount_dir": mount_dir,
		"arc_axis": arc_axis,
		"arc_half": arc_half,
	}


static func _miss_cone(aim_hint: Dictionary) -> Dictionary:
	var arc := str(aim_hint.get("arc", "T"))
	var lk := str(aim_hint.get("lk", ""))
	var is_beam := lk in _BEAM_LOOKS
	var is_ordnance := lk in _ORDNANCE_LOOKS
	if arc == "F":
		if is_beam or is_ordnance:
			return {
				"max_yaw": deg_to_rad(14.0),
				"max_pitch": deg_to_rad(16.0),
				"skim_pitch": deg_to_rad(21.0),
				"max_angle": deg_to_rad(18.0),
				"hard_max": deg_to_rad(22.0),
			}
		return {
			"max_yaw": deg_to_rad(16.0),
			"max_pitch": deg_to_rad(16.0),
			"skim_pitch": deg_to_rad(21.0),
			"max_angle": deg_to_rad(18.0),
			"hard_max": deg_to_rad(22.0),
		}
	if arc == "R":
		return {
			"max_yaw": deg_to_rad(16.0),
			"max_pitch": deg_to_rad(16.0),
			"skim_pitch": deg_to_rad(21.0),
			"max_angle": deg_to_rad(18.0),
			"hard_max": deg_to_rad(22.0),
		}
	if arc in ["P", "S"]:
		return {
			"max_yaw": deg_to_rad(18.0),
			"max_pitch": deg_to_rad(16.0),
			"skim_pitch": deg_to_rad(22.0),
			"max_angle": deg_to_rad(20.0),
			"hard_max": deg_to_rad(23.0),
		}
	if is_beam:
		return {
			"max_yaw": deg_to_rad(16.0),
			"max_pitch": deg_to_rad(16.0),
			"skim_pitch": deg_to_rad(21.0),
			"max_angle": deg_to_rad(18.0),
			"hard_max": deg_to_rad(22.0),
		}
	return {
		"max_yaw": deg_to_rad(20.0),
		"max_pitch": deg_to_rad(18.0),
		"skim_pitch": deg_to_rad(22.0),
		"max_angle": deg_to_rad(22.0),
		"hard_max": deg_to_rad(24.0),
	}


static func _ray_from_angles(forward: Vector3, side: Vector3, up: Vector3, yaw: float, pitch: float) -> Vector3:
	var cp := cos(pitch)
	return (forward * (cp * cos(yaw)) + side * (cp * sin(yaw)) + up * sin(pitch)).normalized()


static func _miss_in_arc(dir: Vector3, arc_axis: Vector3, arc_half: float) -> bool:
	if arc_axis.is_zero_approx() or arc_half >= PI - 0.01:
		return true
	return acos(clampf(dir.normalized().dot(arc_axis), -1.0, 1.0)) <= maxf(arc_half - 1e-4, 0.0)


static func _clamp_to_arc(dir: Vector3, arc_axis: Vector3, arc_half: float) -> Vector3:
	if arc_axis.is_zero_approx() or arc_half >= PI - 0.01:
		return dir.normalized()
	var d := dir.normalized()
	var c := clampf(d.dot(arc_axis), -1.0, 1.0)
	var limit := maxf(arc_half - 2e-4, 0.0)
	if acos(c) <= limit:
		return d
	var perp := d - arc_axis * c
	if perp.length_squared() < 1e-8:
		return arc_axis
	return (arc_axis * cos(limit) + perp.normalized() * sin(limit)).normalized()


static func _miss_clears_box(inv: Transform3D, bounds: AABB, local_from: Vector3, ray_dir: Vector3, ray_len: float) -> bool:
	var local_d := (inv.basis * ray_dir).normalized()
	return bounds.intersects_segment(local_from, local_from + local_d * ray_len) == null


static func _miss_clears_mesh(inv: Transform3D, hull, local_from: Vector3, ray_dir: Vector3) -> bool:
	if hull == null or hull.tm == null:
		return true
	var local_d := (inv.basis * ray_dir).normalized()
	return hull.ray(local_from, local_d).is_empty()


const _MESH_FALLBACK_SHALLOW: Array[Vector2] = [
	Vector2(0.0, 0.0), Vector2(0.0, 2.0), Vector2(0.0, 5.0),
	Vector2(6.0, 0.0), Vector2(6.0, 2.0), Vector2(6.0, 5.0),
	Vector2(0.0, 10.0), Vector2(10.0, 0.0), Vector2(10.0, 2.0), Vector2(10.0, 5.0), Vector2(6.0, 10.0),
	Vector2(0.0, 14.0), Vector2(14.0, 0.0), Vector2(14.0, 2.0), Vector2(10.0, 10.0), Vector2(14.0, 5.0),
	Vector2(6.0, 14.0), Vector2(10.0, 14.0), Vector2(14.0, 10.0),
	Vector2(18.0, 0.0), Vector2(18.0, 2.0), Vector2(18.0, 5.0), Vector2(14.0, 14.0), Vector2(18.0, 10.0),
	Vector2(22.0, 0.0), Vector2(22.0, 2.0), Vector2(22.0, 5.0), Vector2(18.0, 14.0), Vector2(22.0, 10.0), Vector2(22.0, 14.0),
]

const _MESH_FALLBACK_STEEP: Array[Vector2] = [
	Vector2(0.0, 18.0), Vector2(6.0, 18.0), Vector2(10.0, 18.0),
	Vector2(0.0, 22.0), Vector2(6.0, 22.0), Vector2(14.0, 18.0), Vector2(10.0, 22.0),
	Vector2(18.0, 18.0), Vector2(14.0, 22.0), Vector2(0.0, 28.0),
	Vector2(18.0, 22.0), Vector2(22.0, 18.0), Vector2(6.0, 28.0), Vector2(10.0, 28.0),
	Vector2(22.0, 22.0), Vector2(14.0, 28.0), Vector2(18.0, 28.0), Vector2(22.0, 28.0),
	Vector2(0.0, 36.0), Vector2(6.0, 36.0), Vector2(10.0, 36.0), Vector2(14.0, 36.0), Vector2(18.0, 36.0), Vector2(22.0, 36.0),
	Vector2(0.0, 44.0), Vector2(6.0, 44.0), Vector2(10.0, 44.0), Vector2(14.0, 44.0), Vector2(18.0, 44.0), Vector2(22.0, 44.0),
]


static func _miss_scan_mesh_fallback(inv: Transform3D, hull, local_from: Vector3,
		forward: Vector3, side: Vector3, up: Vector3,
		arc_axis: Vector3, arc_half: float, inward_sgn: float,
		v_order: Array, vert_hard_cap: float) -> Vector3:
	var yaw_signs: Array[float] = [inward_sgn, -inward_sgn]
	if inward_sgn == 0.0:
		yaw_signs = [1.0, -1.0]
	var best_lo := Vector3.ZERO
	var best_lo_dot := 0.0
	for group in [_MESH_FALLBACK_SHALLOW, _MESH_FALLBACK_STEEP]:
		for pair: Vector2 in group:
			var y_rad := deg_to_rad(pair.x)
			var p_rad := deg_to_rad(pair.y)
			if p_rad > vert_hard_cap + 1e-4:
				continue
			var y_list: Array[float] = [0.0]
			if pair.x > 0.0:
				y_list = [yaw_signs[0] * y_rad, yaw_signs[1] * y_rad]
			var p_list: Array[float] = [0.0]
			if pair.y > 0.0:
				p_list = []
				for vsgn in v_order:
					p_list.append(float(vsgn) * p_rad)
			for y_try in y_list:
				for p_try in p_list:
					var cand := _ray_from_angles(forward, side, up, y_try, p_try)
					var d_fwd := cand.dot(forward)
					if d_fwd <= 0.0 or not _miss_in_arc(cand, arc_axis, arc_half):
						continue
					if _miss_clears_mesh(inv, hull, local_from, cand):
						if d_fwd > 0.7:
							return cand
						if d_fwd > best_lo_dot:
							best_lo = cand
							best_lo_dot = d_fwd
	if not best_lo.is_zero_approx():
		return best_lo
	# Extreme nose-to-nose fallback above 44 deg up to vert_hard_cap.
	var cap_deg := rad_to_deg(vert_hard_cap)
	for p_deg: float in [52.0, cap_deg]:
		var p_rad := deg_to_rad(minf(p_deg, cap_deg))
		for y_deg: float in [0.0, 6.0, 10.0, 14.0, 18.0, 22.0]:
			var y_rad := deg_to_rad(y_deg)
			var y_list: Array[float] = [0.0]
			if y_deg > 0.0:
				y_list = [yaw_signs[0] * y_rad, yaw_signs[1] * y_rad]
			for y_try in y_list:
				for vsgn in v_order:
					var cand := _ray_from_angles(forward, side, up, y_try, float(vsgn) * p_rad)
					if cand.dot(forward) > 0.0 \
							and _miss_in_arc(cand, arc_axis, arc_half) \
							and _miss_clears_mesh(inv, hull, local_from, cand):
						return cand
	return Vector3.ZERO


static func _aabb_angular_bounds(frame: Transform3D, box: AABB, from: Vector3, forward: Vector3, side: Vector3, up: Vector3) -> Vector4:
	var corners: Array[Vector3] = []
	corners.resize(8)
	for ci in 8:
		var lp := Vector3(
			box.position.x if (ci & 1) == 0 else box.end.x,
			box.position.y if (ci & 2) == 0 else box.end.y,
			box.position.z if (ci & 4) == 0 else box.end.z
		)
		corners[ci] = frame * lp
	var ang_pos_side := 0.0
	var ang_neg_side := 0.0
	var ang_over := 0.0
	var ang_under := 0.0
	var z_clip := 0.05
	for edge_pair in _BOX_EDGES:
		var pa: Vector3 = corners[int(edge_pair[0])]
		var pb: Vector3 = corners[int(edge_pair[1])]
		var za := (pa - from).dot(forward)
		var zb := (pb - from).dot(forward)
		var pts: Array[Vector3] = []
		if za >= z_clip:
			pts.append(pa)
		if zb >= z_clip:
			pts.append(pb)
		if (za < z_clip and zb > z_clip) or (zb < z_clip and za > z_clip):
			pts.append(pa.lerp(pb, (z_clip - za) / (zb - za)))
		for pt in pts:
			var v := pt - from
			var z := maxf(v.dot(forward), z_clip)
			var x := v.dot(side)
			var y := v.dot(up)
			ang_pos_side = maxf(ang_pos_side, atan2(x, z))
			ang_neg_side = maxf(ang_neg_side, atan2(-x, z))
			ang_over = maxf(ang_over, atan2(y, z))
			ang_under = maxf(ang_under, atan2(-y, z))
	return Vector4(ang_pos_side, ang_neg_side, ang_over, ang_under)


static func _box_forward_exit_dist(bounds: AABB, local_from: Vector3, local_d: Vector3) -> float:
	var t_exit := INF
	for axis in 3:
		var d: float = local_d[axis]
		if absf(d) > 1e-6:
			var bound_v: float = bounds.end[axis] if d > 0.0 else bounds.position[axis]
			var t_axis := (bound_v - local_from[axis]) / d
			if t_axis > 0.0:
				t_exit = minf(t_exit, t_axis)
	return t_exit if is_finite(t_exit) else 1.5


static func _miss_target(fx, Tg, to_c: Vector3, from: Vector3, aim_hint: Dictionary, exact := false) -> Dictionary:
	var frame: Transform3D = Tg.xf()
	var inv := frame.affine_inverse()
	var bounds: AABB = Tg.hull.box
	var local_from := inv * from
	var mount_dir: Vector3 = aim_hint.get("mount_dir", Vector3.ZERO)
	var lk := str(aim_hint.get("lk", ""))
	var arc := str(aim_hint.get("arc", "T"))
	var arc_axis: Vector3 = aim_hint.get("arc_axis", Vector3.ZERO)
	var arc_half: float = float(aim_hint.get("arc_half", PI))
	var allow_under := lk not in _CRAFT_LOOKS
	var cone := _miss_cone(aim_hint)
	var max_yaw: float = float(cone["max_yaw"])
	var max_pitch: float = float(cone["max_pitch"])
	var skim_pitch: float = float(cone["skim_pitch"])
	var max_angle: float = float(cone["max_angle"])
	var hard_max: float = float(cone["hard_max"])

	var delta := to_c - from
	var range_to_plane := delta.length()
	var forward := Vector3.ZERO
	if range_to_plane >= 1e-4:
		forward = delta / range_to_plane
	elif not mount_dir.is_zero_approx():
		forward = mount_dir.normalized()
	elif not arc_axis.is_zero_approx():
		forward = arc_axis.normalized()
	else:
		forward = Vector3.RIGHT
	if arc in ["P", "S"] and not arc_axis.is_zero_approx() and arc_axis.dot(forward) < 0.0:
		arc_axis = -arc_axis

	var inside_box := bounds.has_point(local_from) or range_to_plane < 1e-4
	if inside_box:
		# If muzzle poked past target center so delta points backward relative to the weapon mount/arc,
		# steer along the weapon's own forward axis instead of reversing toward the shooter.
		if not mount_dir.is_zero_approx() and forward.dot(mount_dir.normalized()) < 0.0:
			forward = mount_dir.normalized()
		elif not arc_axis.is_zero_approx() and arc_half < PI - 0.01 and forward.dot(arc_axis) < 0.0:
			forward = arc_axis.normalized()

	var side := forward.cross(Vector3.UP)
	if side.length_squared() < 1e-6:
		side = forward.cross(Vector3.FORWARD)
	side = side.normalized()
	var up := side.cross(forward).normalized()
	var inward_sgn := 0.0
	if not arc_axis.is_zero_approx() and arc_half < PI - 0.01:
		inward_sgn = 1.0 if arc_axis.dot(side) >= 0.0 else -1.0

	# Point-blank case where muzzle sits inside (or touching) target AABB:
	# never escape backward along the nearest face; steer strictly forward (dot > 0.7) over +Y or diagonally forward
	# while honoring the firing arc and scanning hull mesh clearance when muzzle is outside target center (R466).
	if inside_box:
		var chosen_in := Vector3.ZERO
		if range_to_plane >= 1e-4 and Tg.hull != null and Tg.hull.tm != null:
			var v_signs_in: Array = [1.0, -1.0] if allow_under else [1.0]
			var vert_hard_in := minf(arc_half - deg_to_rad(0.15), deg_to_rad(60.2)) if arc_half < PI - 0.01 else deg_to_rad(60.2)
			chosen_in = _miss_scan_mesh_fallback(inv, Tg.hull, local_from, forward, side, up,
				arc_axis, arc_half, inward_sgn, v_signs_in, vert_hard_in)
			if not chosen_in.is_zero_approx() and chosen_in.dot(forward) <= 0.707:
				chosen_in = Vector3.ZERO
		if chosen_in.is_zero_approx():
			var base_pitch: float = deg_to_rad(28.0) + float(fx.rng.randf_range(-0.03, 0.03))
			chosen_in = _clamp_to_arc(_ray_from_angles(forward, side, up, 0.0, base_pitch), arc_axis, arc_half)
			if chosen_in.dot(forward) <= 0.707:
				chosen_in = _clamp_to_arc(_ray_from_angles(forward, side, up, inward_sgn * deg_to_rad(10.0), deg_to_rad(22.0)), arc_axis, arc_half)
			if chosen_in.dot(forward) <= 0.0:
				chosen_in = _clamp_to_arc(forward, arc_axis, arc_half)
		var local_d_in := (inv.basis * chosen_in).normalized()
		var t_exit := _box_forward_exit_dist(bounds, local_from, local_d_in)
		var pass_dist_in := maxf(t_exit + 0.5, 1.5)
		var pass_point_in := from + chosen_in * pass_dist_in
		var exit_in: Vector3 = pass_point_in + chosen_in * Tg.hull.L * fx.rng.randf_range(0.4, 1.2)
		return {"p": exit_in, "n": -chosen_in, "dir": chosen_in, "shield": false, "miss": true, "pass": pass_point_in}

	# Project the target AABB (clipped to z >= 0.05 ahead of muzzle) into exact angular clearance bounds.
	var pad := minf(0.32, minf(bounds.size.y, minf(bounds.size.x, bounds.size.z)) * 0.12)
	var padded_ang := _aabb_angular_bounds(frame, bounds.grow(pad), from, forward, side, up)
	var tight_ang := _aabb_angular_bounds(frame, bounds.grow(0.04), from, forward, side, up)
	var ang_pos_side: float = padded_ang.x
	var ang_neg_side: float = padded_ang.y
	var ang_over: float = padded_ang.z
	var ang_under: float = padded_ang.w
	var raw_pos_side: float = tight_ang.x
	var raw_neg_side: float = tight_ang.y
	var raw_over: float = tight_ang.z
	var raw_under: float = tight_ang.w

	var ray_len: float = range_to_plane + bounds.size.length() * 2.0
	var ray_dir := Vector3.ZERO

	# Tier 1: tight cone (<= hard_max, 22-24 deg), testing both AABB and hull mesh clearance plus firing arc.
	var pos_need := ang_pos_side if ang_pos_side <= max_yaw else (raw_pos_side if raw_pos_side <= max_yaw else INF)
	var neg_need := ang_neg_side if ang_neg_side <= max_yaw else (raw_neg_side if raw_neg_side <= max_yaw else INF)
	var over_need := ang_over if ang_over <= hard_max else (raw_over if raw_over <= hard_max else INF)
	var under_need := (ang_under if ang_under <= hard_max else (raw_under if raw_under <= hard_max else INF)) if allow_under else INF

	var can_pos_side := is_finite(pos_need) and _miss_in_arc(_ray_from_angles(forward, side, up, pos_need, 0.0), arc_axis, arc_half)
	var can_neg_side := is_finite(neg_need) and _miss_in_arc(_ray_from_angles(forward, side, up, -neg_need, 0.0), arc_axis, arc_half)
	var can_over := is_finite(over_need) and over_need <= skim_pitch and _miss_in_arc(_ray_from_angles(forward, side, up, 0.0, over_need), arc_axis, arc_half)
	var can_under := is_finite(under_need) and under_need <= skim_pitch and _miss_in_arc(_ray_from_angles(forward, side, up, 0.0, -under_need), arc_axis, arc_half)

	var prefer_lateral := can_pos_side or can_neg_side
	# At normal range, ordnance stays flat on the battle plane (RULEBOOK 7.10) while guns/beams mix in occasional vertical skims.
	var do_vertical_variety: bool = prefer_lateral and (lk not in _ORDNANCE_LOOKS) and (lk not in _CRAFT_LOOKS) \
		and (can_over and over_need <= max_pitch * 0.85) and fx.rng.randf() < 0.16

	# Tier 1a: lateral left/right clearance within max_yaw.
	if prefer_lateral and not do_vertical_variety:
		var side_order: Array = []
		if can_pos_side and can_neg_side:
			side_order = [1.0, -1.0] if fx.rng.randf() < 0.5 else [-1.0, 1.0]
		elif can_pos_side:
			side_order = [1.0]
		else:
			side_order = [-1.0]
		for sgn: float in side_order:
			var need := pos_need if sgn > 0.0 else neg_need
			var extra: float = fx.rng.randf_range(0.014, 0.055)
			var yaw_lo := minf(need + 0.004, max_yaw)
			var yaw_mag := clampf(need + extra, yaw_lo, max_yaw)
			var pitch_hi := minf(ang_over * 0.85, max_pitch * 0.55)
			var pitch_lo := 0.0 if not allow_under else -minf(ang_under * 0.55, max_pitch * 0.45)
			if lk in _ORDNANCE_LOOKS:
				pitch_hi *= 0.35
				pitch_lo *= 0.35
			if pitch_lo > pitch_hi:
				pitch_lo = pitch_hi
			var pitch_try: float = fx.rng.randf_range(pitch_lo, pitch_hi)
			for cand in [
				_ray_from_angles(forward, side, up, sgn * yaw_mag, pitch_try),
				_ray_from_angles(forward, side, up, sgn * yaw_mag, 0.0),
				_ray_from_angles(forward, side, up, sgn * yaw_lo, 0.0),
			]:
				if acos(clampf(cand.dot(forward), -1.0, 1.0)) <= hard_max \
						and _miss_in_arc(cand, arc_axis, arc_half) \
						and _miss_clears_box(inv, bounds, local_from, cand, ray_len):
					ray_dir = cand
					break
			if not ray_dir.is_zero_approx():
				break

	# Tier 1b: dorsal over-skim (+Y) or ventral under-skim (-Y) within tight cone (<= hard_max).
	if ray_dir.is_zero_approx() and (is_finite(over_need) or is_finite(under_need)):
		var over_ok := is_finite(over_need)
		var under_ok := is_finite(under_need)
		var v_order: Array = []
		if over_ok and under_ok:
			v_order = [1.0, -1.0] if fx.rng.randf() < 0.65 else [-1.0, 1.0]
		elif over_ok:
			v_order = [1.0]
		else:
			v_order = [-1.0]
		for vsgn: float in v_order:
			var vneed := over_need if vsgn > 0.0 else under_need
			var pitch_cap := max_pitch if vneed <= max_pitch else (skim_pitch if vneed <= skim_pitch else hard_max)
			var pitch_lo := minf(vneed + 0.004, pitch_cap)
			var pitch_mag := clampf(vneed + fx.rng.randf_range(0.012, 0.042), pitch_lo, pitch_cap)
			var jitter_lim := minf(deg_to_rad(5.0), max_yaw * 0.35)
			var yaw_jit: float = fx.rng.randf_range(-jitter_lim, jitter_lim)
			var cands: Array[Vector3] = [
				_ray_from_angles(forward, side, up, yaw_jit, vsgn * pitch_mag),
				_ray_from_angles(forward, side, up, 0.0, vsgn * pitch_mag),
				_ray_from_angles(forward, side, up, 0.0, vsgn * pitch_lo),
			]
			if inward_sgn != 0.0:
				for in_deg in [4.0, 8.0, 12.0]:
					cands.append(_ray_from_angles(forward, side, up, inward_sgn * deg_to_rad(in_deg), vsgn * pitch_lo))
			for cand in cands:
				if acos(clampf(cand.dot(forward), -1.0, 1.0)) <= hard_max \
						and _miss_in_arc(cand, arc_axis, arc_half) \
						and _miss_clears_box(inv, bounds, local_from, cand, ray_len):
					ray_dir = cand
					break
			if not ray_dir.is_zero_approx():
				break

	# Tier 1c: upper/lower diagonal corners (+/-X, +/-Y) within tight cone (<= hard_max).
	if ray_dir.is_zero_approx():
		var best_diag := Vector3.ZERO
		var best_ang := INF
		var diag_vs: Array = [1.0, -1.0] if allow_under else [1.0]
		var diag_xs: Array = [inward_sgn, -inward_sgn] if inward_sgn != 0.0 else [1.0, -1.0]
		for frac_pair in [
			[0.55, 0.72], [0.70, 0.65], [0.80, 0.58], [0.45, 0.86], [0.65, 0.75], [0.85, 0.52],
		]:
			var y_mag := minf(max_yaw, hard_max * float(frac_pair[0]))
			var p_mag := minf(hard_max, hard_max * float(frac_pair[1]))
			for sx: float in diag_xs:
				for sv: float in diag_vs:
					var cand := _ray_from_angles(forward, side, up, sx * y_mag, sv * p_mag)
					var ang := acos(clampf(cand.dot(forward), -1.0, 1.0))
					if ang <= hard_max + 1e-4 and ang < best_ang \
							and _miss_in_arc(cand, arc_axis, arc_half) \
							and _miss_clears_box(inv, bounds, local_from, cand, ray_len):
						best_diag = cand
						best_ang = ang
		if not best_diag.is_zero_approx():
			ray_dir = best_diag

	# Tier 2: point-blank capital filling the 22-24 deg cone. Never shoot through the hull:
	# take a clean in-plane vertical over/under skim (0 deg horizontal drift, or minimal inward yaw <= 14 deg
	# only if needed to stay strictly inside the firing arc), first capped at <= 42 deg, then up to arc_half
	# when an extreme nose-to-nose face requires steeper dorsal clearance.
	if ray_dir.is_zero_approx():
		var vert_soft_cap := deg_to_rad(42.0)
		var vert_hard_cap := minf(arc_half - deg_to_rad(0.15), deg_to_rad(60.2)) if arc_half < PI - 0.01 else deg_to_rad(60.2)
		var v_order2: Array = [1.0]
		if allow_under:
			v_order2 = [1.0, -1.0] if raw_over <= raw_under + deg_to_rad(3.0) else [-1.0, 1.0]
		for cap_lim: float in [vert_soft_cap, vert_hard_cap]:
			for vsgn: float in v_order2:
				var raw_v := raw_over if vsgn > 0.0 else raw_under
				var pad_v := ang_over if vsgn > 0.0 else ang_under
				if raw_v <= cap_lim:
					var p_lo: float = minf(raw_v + 0.008, cap_lim)
					var p_hi: float = cap_lim
					var p_pref: float = clampf(pad_v + 0.012, p_lo, p_hi)
					var pitch_tries: Array[float] = [p_pref, p_lo, cap_lim]
					var yaw_tries: Array[float] = [0.0]
					if inward_sgn != 0.0:
						for in_deg in [2.0, 4.0, 6.0, 8.0, 10.0, 12.0, 14.0]:
							yaw_tries.append(inward_sgn * deg_to_rad(in_deg))
					for p_try in pitch_tries:
						for y_try in yaw_tries:
							var cand := _ray_from_angles(forward, side, up, y_try, vsgn * p_try)
							if cand.dot(forward) > 0.0 \
									and _miss_in_arc(cand, arc_axis, arc_half) \
									and _miss_clears_box(inv, bounds, local_from, cand, ray_len):
								ray_dir = cand
								break
						if not ray_dir.is_zero_approx():
							break
				if not ray_dir.is_zero_approx():
					break
			if not ray_dir.is_zero_approx():
				break

		# Also scan clean in-plane vertical pitches directly against the AABB: an obliquely angled long hull can
		# clip the z = 0.05 plane far off to one side and inflate raw_over even when 24-42 deg clears cleanly ahead.
		if ray_dir.is_zero_approx():
			var box_pitches := [
				deg_to_rad(22.0), deg_to_rad(26.0), deg_to_rad(30.0), deg_to_rad(34.0),
				deg_to_rad(38.0), vert_soft_cap, deg_to_rad(48.0), deg_to_rad(54.0), vert_hard_cap,
			]
			var yaw_scan: Array[float] = [0.0]
			if inward_sgn != 0.0:
				for in_deg in [2.0, 4.0, 6.0, 8.0, 10.0, 12.0, 14.0]:
					yaw_scan.append(inward_sgn * deg_to_rad(in_deg))
			for p_try: float in box_pitches:
				if p_try > vert_hard_cap + 1e-4:
					continue
				for vsgn: float in v_order2:
					for y_try: float in yaw_scan:
						var cand := _ray_from_angles(forward, side, up, y_try, vsgn * p_try)
						if cand.dot(forward) > 0.0 \
								and _miss_in_arc(cand, arc_axis, arc_half) \
								and _miss_clears_box(inv, bounds, local_from, cand, ray_len):
							ray_dir = cand
							break
					if not ray_dir.is_zero_approx():
						break
				if not ray_dir.is_zero_approx():
					break

		# If AABB clearance failed on any weapon (e.g. tapered tall Battle-barge / Tomb-ark hull at ultra-close range),
		# scan ordered (yaw, pitch) pairs against the actual hull triangle mesh, starting from tightest total bend outward:
		# shallow pitches (0-14 deg) across +/-yaw up to 22 deg first, then steeper vertical pitches (18-44 deg and vert_hard_cap).
		# Routine volleys clear the AABB above and never reach this fallback (R466).
		if ray_dir.is_zero_approx() and Tg.hull != null and Tg.hull.tm != null:
			ray_dir = _miss_scan_mesh_fallback(inv, Tg.hull, local_from, forward, side, up,
				arc_axis, arc_half, inward_sgn, v_order2, vert_hard_cap)

		# Ultimate mathematical fallback (wall fills entire 60.5 deg arc): clean dorsal skim strictly inside arc_half.
		if ray_dir.is_zero_approx():
			var vsgn_fb := 1.0 if (not allow_under or raw_over <= raw_under) else -1.0
			var fb_pitch := minf(skim_pitch, vert_soft_cap)
			ray_dir = _clamp_to_arc(_ray_from_angles(forward, side, up, 0.0, vsgn_fb * fb_pitch), arc_axis, arc_half)

	# Final hard arc & forward hemisphere guard: every ray strictly honors arc_half (<= 60.5 deg) and never reverses.
	if not _miss_in_arc(ray_dir, arc_axis, arc_half):
		ray_dir = _clamp_to_arc(ray_dir, arc_axis, arc_half)
	if ray_dir.dot(forward) <= 0.0:
		ray_dir = _clamp_to_arc(forward, arc_axis, arc_half)

	# Place pass_point along ray_dir at closest approach to the target center (grazing/shooter-facing side).
	# Never push pass_point through the hull to the far side.
	var pass_dist := maxf((to_c - from).dot(ray_dir), 1.0)
	var pass_point := from + ray_dir * pass_dist
	var hit_box: Variant = bounds.intersects_segment(local_from, inv * pass_point)
	if hit_box != null:
		var entry_dist := local_from.distance_to(hit_box as Vector3)
		pass_dist = maxf(entry_dist - 0.35, 0.4)
		pass_point = from + ray_dir * pass_dist
	var exit: Vector3 = pass_point + ray_dir * Tg.hull.L * fx.rng.randf_range(0.4, 1.2)
	return {"p": exit, "n": -ray_dir, "dir": ray_dir, "shield": false, "miss": true, "pass": pass_point}


# Where a shot ends: the shield bubble, the hull (section, facing), or past the target for a miss.
static func _target(fx, Tg, to_c: Vector3, from: Vector3, hit: bool, hd: Dictionary, quad: int, kt: float,
		variation: Dictionary = {}, rhythm: RandomNumberGenerator = null, clusters: Dictionary = {},
		force_shield := false, exact := false, hero := false, aim_from := Vector3.INF,
		aim_hint: Dictionary = {}) -> Dictionary:
	# Issue 3019 run 8: a look bench row can aim each shot at one broadside (hd "quad"); battle hits never carry it.
	quad = int(hd.get("quad", quad))
	if Tg == null:
		var d = (to_c - from).normalized()
		return {"p": to_c, "n": -d, "dir": d, "shield": false, "miss": not hit}
	if not hit:
		return _miss_target(fx, Tg, to_c, from, aim_hint, exact)
	var on_shield: bool = force_shield or (Tg.shielded and Tg._shield_mat != null
		and float(hd.get("shield", 0)) > 0.0 and float(hd.get("hull", 0)) <= 0.0
		and not bool(hd.get("killed", false)) and not armor_glance(hd))
	var sec: int = {"eng": 0, "mid": 1, "prow": 2}.get(str(hd.get("section", "")), -1)
	var inv: Transform3D = Tg.xf().affine_inverse()
	var view := Vector3.ZERO
	if fx.camera != null and is_instance_valid(fx.camera):
		view = (inv.basis * (fx.camera.global_position - to_c)).normalized()
	var local_from := inv * (from if aim_from == Vector3.INF else aim_from)
	var clumped := bool(variation.get("clump", false)) and clusters.has(sec)
	# hit_point also casts a ray. sampled_hit uses the same 24 pairs of aim draws and hero bias.
	var cached := exact and lossless_perf3() and int(Tg.hull.tri_count) >= DENSE_RAY_TRIS
	var hp := {}
	if cached:
		hp = Tg.hull.sampled_hit(local_from, sec, quad, view, Vector3.INF, true, true)
	elif exact:
		hp = Tg.hull.hit_point(local_from, sec, quad, view)
	var near := Vector3.INF
	if rhythm != null:
		# Scatter stays on real plating in the same section.
		var anchor: Dictionary = clusters[sec] if clumped else hp
		var offset := Vector3(rhythm.randf_range(-0.06, 0.06) * Tg.hull.L,
			rhythm.randf_range(-0.16, 0.16) * Tg.hull.H, rhythm.randf_range(-0.06, 0.06) * Tg.hull.W)
		if not anchor.is_empty():
			var normal: Vector3 = anchor["n"]
			offset = (offset - normal * offset.dot(normal)) * float(variation.get("spread", 1.0))
			near = (anchor["p"] as Vector3) + offset
		if exact:
			var aimed: Dictionary = _plate_sample(Tg.hull, near, local_from - near) if cached else Tg.hull.ray(local_from, near - local_from)
			if not aimed.is_empty() and Tg.hull.section_of(aimed["p"].x) == Tg.hull.section_of(hp["p"].x):
				hp = aimed
	# Issue 3019 run 9: a heavy (crit) hit that tears a Chorus rupture wound keeps clear of that ship's last few heavy
	# wounds (fx_hull sampled_hit). Only the Chorus rupture path (Artoo on PR 3045): every other ship's hits are unchanged.
	var heavy_aim := bool(hd.get("crit", false)) and not on_shield and Tg is Object and not exact \
		and not DEATH.rupture_palette(Tg).is_empty()
	var avoid := PackedVector3Array(Tg.get_meta("heavy_aims", PackedVector3Array())) if heavy_aim else PackedVector3Array()
	if not exact:
		hp = Tg.hull.sampled_hit(local_from, sec, quad, view, near, true, hero, avoid)
	if heavy_aim:
		avoid.append(hp["p"])
		Tg.set_meta("heavy_aims", avoid.slice(maxi(avoid.size() - 4, 0)))
	if rhythm != null:
		clusters[sec] = hp
	if on_shield:
		var sp: Dictionary = Tg.shield_point(from, hp["p"]) if exact else Tg.sampled_shield_point(from, hp)
		return sp
	# Shots that reached the hull also light the bubble on the way in, even if armour stopped the rest.
	var out := {"lp": hp["p"], "ln": hp["n"], "shield": false, "miss": false}
	_set_surface_contact_frame(out, _contact_frame(Tg))
	if Tg.shielded and Tg._shield_mat != null and float(hd.get("shield", 0)) > 0.0:
		var sp2: Dictionary = Tg.shield_point(from, hp["p"]) if exact else Tg.sampled_shield_point(from, hp)
		out["through"] = sp2
	return out


# One shot: [first impact, end, fire, body arrival, beam end before any miss tail] on the effect clock.
static func _shot(fx, lk: String, kind: String, w: int, i: int, n: int, from: Vector3, mn: Vector3, tg: Dictionary, T0: float,
		col: Color, fac: Dictionary, A, Tg, hd: Dictionary, ka: float, kt: float, faction := "sunward",
		variation: Dictionary = {}, rhythm: RandomNumberGenerator = null, hero_torp := false, last_guided_hit := -INF,
		mouth_forward := Vector3.ZERO, launch_seat := Vector3.INF, iris_width := 0.0, muzzle_r := 0.0) -> Array:
	if rhythm == null:
		rhythm = _volley_rng(fx)
	var beat: float = float(variation.get("phase", i))
	var size: float = float(variation.get("size", 1.0))
	var power: float = float(variation.get("power", 1.0))
	var spread: float = float(variation.get("spread", 1.0))
	ka *= size
	col = Color(col.r * power, col.g * power, col.b * power, col.a)
	var beam_end_col := _shield_contact_color(Tg) if bool(tg.get("shield", false)) else col
	var to: Vector3 = tg["p"]
	var dv = to - from
	var dist = maxf(dv.length(), 0.01)
	var dir = dv / dist
	var tf = T0
	var ti = T0
	var tend = T0
	var contact := not bool(tg.get("miss", false))
	var beam := _beam_pose(A, from, dir, Tg, tg, mn) if lk in ["needle", "nlance", "lance", "ion", "pulsar", "doom"] else {}
	if not beam.is_empty():
		beam["aperture"] = _aperture_limit(A, muzzle_r) * 0.8 / fx.unit
		if not contact:
			# Only linger for half a wake. Needle skips it and Null strokes can overlap.
			beam["miss_tail"] = 0.0 if lk in ["needle", "nlance"] else BEAM_COOLING * 0.5
	var rupture_tip := (family_of(lk) == "lance" and contact and not bool(tg.get("shield", false))
		and not DEATH.rupture_palette(Tg).is_empty())
	# Battle still gets the shield-break beat first. Bodies and the hull mark share the later contact.
	var hull_delay := BREAK_HULL_BEAT if contact and tg.has("through") and bool(tg.get("breaking", false)) and family_of(lk) != "lance" and lk != "ram" else 0.0
	var follow: bool = contact and Tg != null and lk in TRACKED_ROUNDS
	if follow: fx.round_log = []
	var booked: int = fx._lev.size()
	match lk:
		"macro":
			tf = T0 + 0.2 + beat * float(fx.timing.get("ripple", 0.08))
			_muzzle(fx, from, dir, tf, col, ka * (1.25 if w >= 3 else 1.0), (MUZ_PX[clampi(w, 1, 3)] + 4.0) * size, MUZZLE_BALLISTIC, A, true, w, mn)
			if w >= 3 and _old_look(fx):
				# Legacy pre-Stage-2 heavy macro barrel bleed gas (Stage 2 heavy_muzzle carries full 16-frame smoke linger).
				_weapon_gas(fx, from, dir, tf + 0.19, 2.2 * ka, "muzzle", 0.36, col, 0.85,
					dir * 1.4 * ka, 0.5, 1.0, 14.0 * size, A)
			var spd = float(fx.timing.get("shell_speed", SHELL_SPEED)) * fx.unit
			var ft: float = dist / spd + hull_delay
			ti = tf + ft
			fx.flight_streak(from, tf, ft, col, 8.0 * power, 3.2 * ka, 0.38 * ka * (1.15 if w >= 3 else 1.0), BOLT_SHELL, dv / ft, 0.0, 0.0, (4.0 if w >= 3 else 3.4) * size, 26.0 * size, ti if contact else 0.0)
			_spawn_w2_round(fx, lk, faction, from, dv / ft, tf, ft, ti if contact else 0.0, ka * (1.15 if w >= 3 else 0.95), A, muzzle_r)
			_round_light(fx, lk, from, dv / ft, tf, ft, ti if contact else 0.0, col)
			fx.light(from + (mn + dir * 0.4).normalized() * 1.2 * ka, tf, 0.30, 7.8, col.lerp(Color.WHITE, 0.4), 0, 22.0, false, false, weapon_light_specular(lk, w >= 3))
			fx.shake(tf, 0.03, from)
		"auto":
			tf = T0 + 0.05 + beat * 0.22
			var spd = float(fx.timing.get("shell_speed", SHELL_SPEED)) * 1.3 * fx.unit
			var burst := _volley_pattern(rhythm, 4)
			ti = tf + dist / spd + hull_delay
			for b in 4:
				var pulse: Dictionary = burst[b]
				var bk: float = ka * float(pulse["size"])
				var jit: Vector3 = fx.rdir() * 0.3 * kt * spread
				var shot := _fan_round(from, to, (dir + jit / dist) * spd, jit, tf + float(pulse["phase"]) * 0.05, dist / spd, ti if contact else 0.0)
				var tb: float = shot[1]
				# Four short tracers in a tight line give the autocannon its chatter.
				_muzzle(fx, from, dir, tb, col, bk, 14.0 * size * float(pulse["size"]), MUZZLE_BALLISTIC, A, false, w, mn)
				fx.flight_streak(shot[0], tb, shot[2], col, 9.0 * power * float(pulse["power"]), 4.0 * bk, 0.24 * bk, BOLT_SHELL, shot[3], 0.0, 0.0, 3.6 * size * float(pulse["size"]), 18.0 * size * float(pulse["size"]), ti if contact else 0.0)
				if b == 0:   # one light a burst
					_round_light(fx, lk, shot[0], shot[3], shot[1], shot[2], ti if contact else 0.0, col)
				if faction == "hullbreakers":
					_burst(fx, from + dir * 0.22 * ka, dir, tb + 0.02, 1.5 * ka, "cool", 0.35, col, 0.5, 0.0, dir * 1.4, 0.4)
			fx.light(from + (mn + dir * 0.4).normalized() * 1.1 * ka, tf, 0.28, 5.8, col, 1, 20.0, false, false, weapon_light_specular(lk))
		"junk":
			tf = T0 + 0.10 + beat * 0.19
			var spd: float = 145.0 * fx.unit
			_muzzle(fx, from, dir, tf, col, ka, 21.0 * size, MUZZLE_BALLISTIC, A, true, w, mn)
			_burst(fx, from + dir * 0.28 * ka, dir, tf + 0.035, 1.9 * ka, "cool", 0.42, col.darkened(0.65), 0.65, 0.0, dir * 1.5)
			var ft: float = dist / spd + hull_delay
			ti = tf + ft
			fx.flight_streak(from, tf, ft, col, 9.0, 2.1 * ka, 0.40 * ka, BOLT_SCRAP, dv / ft, 0.0, 0.0, 4.8 * size, 13.0 * size, ti if contact else 0.0)
			_spawn_w2_round(fx, lk, faction, from, dv / ft, tf, ft, ti if contact else 0.0, ka * 0.95, A, muzzle_r)
			_round_light(fx, lk, from, dv / ft, tf, ft, ti if contact else 0.0, col)
			if fx.director == null or fx.director.is_key(from) or fx.director.thin_at(from) < 0.5:
				fx.light(from + (mn + dir * 0.4).normalized() * 1.1 * ka, tf, 0.28, 6.2, col, 1, 20.0, false, false, weapon_light_specular(lk))
		"las":
			tf = T0 + 0.05 + beat * 0.12
			var spd = 280.0 * fx.unit
			# round 2 + Issue 3130: crisp high-velocity layered laser bolt with brief ionized persistence after-streak
			_muzzle(fx, from, dir, tf, col, ka, (MUZ_PX[1] + 2.0) * size, MUZZLE_ENERGY, A, false, w, mn)
			var ft: float = dist / spd + hull_delay
			ti = tf + ft
			fx.flight_streak(from, tf, ft, col, 11.0, 5.5 * ka, 0.34 * ka, BOLT_ENERGY, dv / ft, 0.0, 0.0, 4.6 * size, 30.0 * size, ti if contact else 0.0)
			if LAYERS.on("body"):
				fx.laser_wake(from, to, tf, ft, col, ka)
			_round_light(fx, lk, from, dv / ft, tf, ft, ti if contact else 0.0, col)
		"plasma_cannon":
			tf = T0 + 0.06 + beat * 0.085
			var spd: float = 230.0 * fx.unit
			_muzzle(fx, from, dir, tf, col, ka, 19.0 * size, MUZZLE_ENERGY, A, false, w, mn)
			var ft: float = dist / spd + hull_delay
			ti = tf + ft
			var pc_mesh: bool = fx.quality != "low" and LAYERS.on("body")
			_sprite_bolt(fx, from, tf, ft, col, 1.45 if pc_mesh else 2.65, (0.62 if pc_mesh else 0.95) * ka, BOLT_PLASMA, dv / ft, (12.0 if pc_mesh else 16.0) * size, ti if contact else 0.0)
			_spawn_w2_round(fx, lk, faction, from, dv / ft, tf, ft, ti if contact else 0.0, ka * 0.85, A, muzzle_r)
			_round_light(fx, lk, from, dv / ft, tf, ft, ti if contact else 0.0, col)
		"plasma":
			tf = T0 + 0.12 + beat * 0.24
			var spd = float(fx.timing.get("shell_speed", SHELL_SPEED)) * 0.55 * fx.unit
			var sz = (1.35 if w >= 3 else 1.05) * ka
			_muzzle(fx, from, dir, tf, col, sz, (30.0 if w >= 3 else 24.0) * size, MUZZLE_ENERGY, A, false, w, mn)
			var ft: float = dist / spd + hull_delay
			ti = tf + ft
			var stop: float = ti if contact else 0.0
			var pl_mesh: bool = fx.quality != "low" and LAYERS.on("body")
			_sprite_bolt(fx, from, tf, ft, col, 1.55 if pl_mesh else 2.8, sz * (0.72 if pl_mesh else 1.15), BOLT_PLASMA, dv / ft, (14.0 if pl_mesh else (24.0 if w >= 3 else 19.0)) * size, stop)
			_spawn_w2_round(fx, lk, faction, from, dv / ft, tf, ft, stop, sz * 0.78, A, muzzle_r)
			_round_light(fx, lk, from, dv / ft, tf, ft, stop, col)
			if LAYERS.on("trail"):
				# Issue 5388 (Astra #06): replace 3 lingering kind-18 plasma dots with a clipped travelling wake and keep RNG parity.
				var pl_keep: int = fx.rng.state
				fx.laser_wake(from, to, tf, ft, col, sz * 1.35)
				_card_spend(fx, pl_keep, 3)
			else:
				# Legacy control arm (VS_LAYER_SPLIT=off): heat shimmer is a separate tail sample, never a second bolt head.
				for s in 3:
					var u := 0.25 + s * 0.25
					fx.spr(from + dv * u, tf + ft * u, 0.4, col, 0.3, sz * 0.5, sz * 1.1, 18, Vector3.ZERO, 0.0, 0.0, 0.0, 0.0, stop)
			fx.light(from + (mn + dir * 0.4).normalized() * 1.2 * ka, tf, maxf(ft, 0.32), 3.4, col, 1, 22.0, false, false, weapon_light_specular(lk, w >= 3))
		"scatter":
			tf = T0 + 0.1 + beat * 0.1
			var spd = float(fx.timing.get("shell_speed", SHELL_SPEED)) * 1.2 * fx.unit
			_muzzle(fx, from, dir, tf, col, ka * 0.7, MUZ_PX[2] * size, MUZZLE_BALLISTIC, A, true, w, mn)
			fx.light(from + (mn + dir * 0.4).normalized() * 1.1 * ka, tf, 0.26, 6.5, col, 0, 20.0, false, false, weapon_light_specular(lk))
			var burst := _volley_pattern(rhythm, 6)
			ti = tf + dist / spd + hull_delay
			for b in 6:
				var pulse: Dictionary = burst[b]
				var bk: float = ka * float(pulse["size"])
				var fan: Vector3 = fx.rdir() * 0.06 * spread
				var shot := _fan_round(from, to, (dir + fan).normalized() * spd, fan * 8.0, tf + float(pulse["phase"]) * 0.006, dist / spd, ti if contact else 0.0)
				fx.flight_streak(shot[0], shot[1], shot[2], col, 9.0 * power * float(pulse["power"]), 3.0 * bk, 0.24 * bk, BOLT_SCRAP, shot[3], 0.0, 0.0, 2.8 * size * float(pulse["size"]), 12.0 * size * float(pulse["size"]), ti if contact else 0.0)
				if b == 0:   # one light a burst
					_round_light(fx, lk, shot[0], shot[3], shot[1], shot[2], ti if contact else 0.0, col)
				if b < 2:
					_spawn_w2_round(fx, lk, faction, shot[0], shot[3], shot[1], shot[2], ti if contact else 0.0, bk * 0.75, A, muzzle_r)
		"prism":
			tf = T0 + 0.08 + beat * 0.1
			var spd = 220.0 * fx.unit
			_muzzle(fx, from, dir, tf, col, ka, MUZ_PX[2] * size, MUZZLE_CRYSTAL, A, false, w, mn)
			var burst := _volley_pattern(rhythm, 3)
			ti = tf + dist / spd + hull_delay
			for b in 3:
				var pulse: Dictionary = burst[b]
				var bk: float = ka * float(pulse["size"])
				var fan: Vector3 = fx.rdir() * 0.02 * spread
				var shot := _fan_round(from, to, (dir + fan).normalized() * spd, fan * 12.0, tf + float(pulse["phase"]) * 0.03, dist / spd, ti if contact else 0.0)
				fx.flight_streak(shot[0], shot[1], shot[2], col, 8.5 * float(pulse["power"]), 3.5 * bk, 0.22 * bk, BOLT_CRYSTAL, shot[3], 0.0, 0.0, 3.2 * size * float(pulse["size"]), 24.0 * size * float(pulse["size"]), ti if contact else 0.0)
				if b == 0:
					_spawn_w2_round(fx, lk, faction, shot[0], shot[3], shot[1], shot[2], ti if contact else 0.0, bk * 0.80, A, muzzle_r)
					_round_light(fx, lk, shot[0], shot[3], shot[1], shot[2], ti if contact else 0.0, col)
		"needle":
			beam["needle_gather"] = true
			tf = T0 + 0.1 + beat * 0.25
			_beam_charge(fx, from, dir, tf, minf(0.10, tf - T0), col, ka, lk, beam)
			var LYM_N = LAYERS.mod("muzzle")
			if LYM_N != null:
				LYM_N.beam_fire(fx, from, dir, tf, 0.35, col, ka, lk, w, beam)
			_beam_body(fx, tf, 0.35, col, 1.6, 0.28 * ka, 0.22 * ka, SH.RIB_NEEDLE, A, muzzle_r, beam)
			_beam_sprite(fx, beam, from, tf, 0.15, col, 2.6, 0.55 * ka, 0.65 * ka, 16, 14.0)
			_beam_ends(fx, from, Tg, tg, tf, 0.35, col, beam_end_col, ka, false, not rupture_tip, beam)
			beam_light(fx, beam, from, dir, mn, 1.1 * ka, tf, 0.35, 5.2, col, 20.0, weapon_light_specular(lk))
			ti = tf + 0.03
			tend = tf + 0.35
		"nlance":
			var charge := 0.29
			var dur := 0.32
			tf = T0 + charge + beat * 0.36
			_beam_charge(fx, from, dir, tf, charge, col, ka, lk, beam)
			var LYM_NL = LAYERS.mod("muzzle")
			if LYM_NL != null:
				LYM_NL.beam_fire(fx, from, dir, tf, dur, col, ka, lk, w, beam)
			_beam_body(fx, tf, dur, col, 1.8, 1.05 * ka, 0.62 * ka, SH.RIB_NULL_LANCE, A, muzzle_r, beam)
			_beam_ends(fx, from, Tg, tg, tf, dur, col, beam_end_col, ka, false, not rupture_tip, beam)
			_beam_lenses(fx, from, dir, dist, tf, dur, ka, true, beam)
			beam_light(fx, beam, from, dir, mn, 1.2 * ka, tf, dur + 0.10, 6.5, col, 24.0, weapon_light_specular(lk, w >= 3))
			ti = tf + 0.03
			tend = tf + dur
		"lance", "ion", "pulsar", "doom":
			var charge: float = float(fx.timing.get("charge", 0.25)) if lk != "doom" else 0.35
			if w >= 3 and A != null and "weight" in A and int(A.weight) >= 3:
				charge = maxf(charge, HEAVY_LANCE_CHARGE)
			tf = T0 + charge + beat * 0.45
			var dur = float(fx.timing.get("lance", 0.7)) if lk != "pulsar" else 0.45
			# Issue 4533: the Corona Arc has twice the lance's force, so its body is the widest (beam_sheath_diameter still caps it)
			var wd: float = float({"pulsar": 0.72, "doom": 1.08}.get(lk, 0.88)) * ka * (1.12 if w >= 3 else 1.0)
			var iris := lk == "pulsar" and faction == "glasswrights" and iris_width > 0.0
			var mouth_size: float = iris_width / fx.unit
			var LYM = LAYERS.mod("muzzle")   # issue 2436: the muzzle layer (off by default)
			if lk == "doom" and LYM != null:
				LYM.doom_charge(fx, from, dir, mn, tf, charge, col, ka, w, beam)
			elif lk == "doom":
				# A visible charging corona stays rooted on the actual emitter.
				_beam_sprite(fx, beam, from, tf - charge, charge, col.lerp(Color.WHITE, 0.2), 9.0, 0.6 * ka, 5.0 * ka, 12, 30.0)
				beam_light(fx, beam, from, dir, mn, ka, tf - charge, charge, 6.0, col)
				fx.ring(from, dir, tf - charge, charge, col, 1.8, 0.5 * ka, 1.8 * ka, 3, 0.0, 0.0, 32.0)
				fx.pools["rng"].bind_beam(beam, "ring")
				_beam_sprite(fx, beam, from, tf - charge * 0.55, charge * 0.55, col, 2.5, 0.6 * ka, 1.6 * ka, 12, 26.0)
			elif not iris:
				_beam_charge(fx, from, dir, tf, charge, col, ka, lk, beam)
				beam_light(fx, beam, from, dir, mn, ka, tf - charge, charge, 6.0, col)
			var rk: int = {"lance": SH.RIB_LANCE, "ion": SH.RIB_ION, "pulsar": SH.RIB_PULSAR, "doom": RIB_ECLIPSE_ARC}[lk]
			if iris:
				# One flow-textured glint between the leaves. Negative size1 opts out of the screen floor.
				_beam_sprite(fx, beam, from, tf, 0.16, col.lerp(Color.WHITE, 0.5), 3.6, 0.30 * mouth_size, -1.0, 13, 0.0)
			elif LYM != null:
				LYM.beam_fire(fx, from, dir, tf, dur, col, ka, lk, w, beam)
			else:
				_burst(fx, from, dir, tf, 3.2 * ka, "flash", 0.28, col, 3.6, 22.0)
			_beam_body(fx, tf, dur, col, 2.4 if lk == "doom" else 1.65, wd, wd * 0.78, rk, A, muzzle_r, beam)
			if not iris:
				_beam_ends(fx, from, Tg, tg, tf, dur, col, beam_end_col, ka, lk == "doom", not rupture_tip, beam)
			elif not rupture_tip:
				_beam_target_end(fx, Tg, tg, tf, dur, beam_end_col, ka, false, beam)
			beam_light(fx, beam, from, dir, mn, 1.3 * ka, tf, dur + 0.12, 6.8, col, 24.0, weapon_light_specular(lk, w >= 3))
			if lk == "doom":
				_doom_shed(fx, from, to, tf, dur, faction, ka, beam)
			elif lk == "pulsar":
				# Fixed Irises have their own physical muzzle cue. The large
				# harmonic hexes read as a panel across the aperture.
				if not iris:
					_harmonics(fx, from, dir, dist, tf, dur, col, ka, beam)
			else:
				_beam_lenses(fx, from, dir, dist, tf, dur, ka, false, beam)
			fx.shake(tf, 0.08, from)
			ti = tf + 0.03
			tend = tf + dur
		"torp", "rockets", "star", "ram":
			if lk == "ram":
				ti = T0
				tend = T0
				# the rammer's own bow folds as well (a smaller crumple, no glow), and the same shove throws it back (issue 4283)
				if A != null and hd.size() > 0:
					var kickback := _hit_impulse(lk, w, false)
					fx.later(T0, func l_ram_mark() -> void:
						A.add_mark(fx, "ram_self", 2, A.hull.bow, Vector3(1, 0, 0), Vector3(-1, 0, 0))
						A.hit_react(fx, kickback, A.hull.bow, Vector3(-1, 0, 0), "hull"))
			else:
				var slide_room := 0.30 if lk == "torp" else 0.0   # torp: room for the 0.7 s slide after the order
				var vent = 0.45 + slide_room + beat * (0.35 if lk == "torp" else 0.12)
				tf = T0 + vent
				var spd = (62.0 if lk == "torp" else (85.0 if lk == "rockets" else 55.0)) * fx.unit
				var tt = dist / spd + 0.25
				# A hit on nearer plating must not overtake an earlier hit in
				# this salvo. Keep the launch beat and lengthen only that flight.
				ti = maxf(tf + tt, last_guided_hit + 0.02) if contact else tf + tt
				ti = _launch(fx, lk, from, mn, to, tf, ti + hull_delay, col, fac, ka, i, bool(hd.get("pd", false)), A, rhythm, spread, faction, str(hd.get("pd_ship", "")), bool(hd.get("pd_cue", false)), contact, size, Tg, tg, launch_seat)
				tend = ti
		"flak", "pflak", "spores", "mflak", "gflak", "gsentry":
			var cadence := 0.19 if lk == "gsentry" else 0.12 if lk == "flak" else 0.07
			tf = T0 + 0.03 + beat * cadence
			ti = _flak(fx, lk, from, dir, to, tf, col, ka, kt, rhythm, spread, A, contact, hull_delay, w, mn, faction)
			tend = ti + 0.4
		"spine":
			var wind = 0.3
			tf = T0 + wind + beat * 0.145
			var spd = float(fx.timing.get("shell_speed", SHELL_SPEED)) * 0.5 * fx.unit
			if LAYERS.on("muzzle") and fx.quality != "low":
				fx.rng.randf()   # retired bio charge sprite; GUN_CHARGE owns the 0.30 s bore glow
			else:
				fx.spr(from, tf - wind, wind, col, 1.4, 0.4 * ka, 1.6 * ka, 22)
			_muzzle(fx, from, dir, tf, col, ka, 22.0, MUZZLE_BIO, A, false, w, mn)
			for s in 5:
				fx.flight_streak(from, tf, 0.4, col, 2.0, 0.08, 0.12 * ka, 6, (dir + fx.rdir() * 0.4).normalized() * 8.0 * ka, 1.5)
			var gsz = 1.05 * ka
			var ft: float = dist / spd + hull_delay
			ti = tf + ft
			# The tell just before a heavy Chorus contact is still the incoming bolt and its drips.
			var wet := DEATH.rupture_palette(Tg) if contact and not bool(tg.get("shield", false)) \
				and WW.has_heavy_contact(WW.severity(hd, false, bool(hd.get("fatal", false)))) else {}
			var flight_col: Color = wet.get("ichor", col)
			var body_power := 2.35 if wet.is_empty() else 0.90
			var drip_power := 1.6 if wet.is_empty() else 0.75
			_sprite_bolt(fx, from, tf, ft, flight_col, body_power, gsz, BOLT_BIO, dv / ft, 15.0,
				ti if contact else 0.0, not wet.is_empty())
			_spawn_w2_round(fx, lk, faction, from, dv / ft, tf, ft, ti if contact else 0.0, ka * 0.95, A, muzzle_r)
			_round_light(fx, lk, from, dv / ft, tf, ft, ti if contact else 0.0, flight_col)
			# dripping trail
			for s in 8:
				var u := (s + 0.5) / 8.0
				var fall: Vector3 = Vector3(0, -3, 0) + fx.rdir() * 1.5
				if contact:
					fall = fall.slide(dir) - dir * (0.2 + 2.7 * maxf(dir.dot(Vector3.DOWN), 0.0))
				fx.flight_streak(from + dir * dist * u, tf + ft * u, 0.6, flight_col, drip_power, 0.06, 0.1 * ka, 6, fall, 1.0)
			fx.light(from + dir, tf, ft, drip_power, flight_col, 1, 0.0, false, false, weapon_light_specular(lk))
		"tendril":
			# Acid Thorns (issue 1877, R437): one built bone thorn a shot (fx_acid_thorn.gd); the old tendril lash is gone
			tg["mark_look"] = "thorn"  # the etched burn, no drawn spines: the built thorn is the spine (issue 1877)
			var cr: Array = THORN.shot(fx, from, mn, to, T0, beat, col, ka, A, tg, hull_delay, mouth_forward, Tg)
			tf = cr[0]
			ti = cr[1]
			tend = cr[2]
		"gauss":
			var heavy = w >= 3
			var wind = 0.75 if heavy else 0.25
			tf = T0 + wind + beat * 0.18
			var LYM = LAYERS.mod("muzzle")   # issue 2436: the muzzle layer (off by default)
			if LYM != null:
				LYM.gauss(fx, from, dir, tf, wind, col, ka, size, heavy, mn)
			# capacitor coils light breech to muzzle in steps
			else:
				for s in 4:
					fx.spr(from - dir * (1.6 - s * 0.5) * ka, tf - wind + s * wind / 4.0, wind - s * wind / 4.0, col, 2.2, 0.5 * ka, 0.9 * ka, 22)
				fx.light(from, tf - wind, wind, 2.0, col, 2)
				# A hard muzzle flash and displaced-gas ring precede one long tracer.
				fx.spr(from, tf, 0.07, Color(0.85, 0.95, 1.0), 12.0, 1.2 * ka, 2.2 * ka, 0, Vector3.ZERO, 0.0, 0.0, 0.0, MUZ_PX[3] * size)
				fx.ring(from + dir * 0.5 * ka, dir, tf, 0.4, Color(0.8, 0.95, 1.0), 1.8, 0.5 * ka, 4.0 * ka, 3, 0.0, 0.0, 44.0 if heavy else 34.0)
				fx.dst(from + dir, tf, 0.3, 1.0 * ka, 6.0 * ka, 0, 1.2)
			var ft: float = dist / (650.0 * fx.unit) + hull_delay
			ti = tf + ft
			_gauss_wake(fx, from, to, tf, col, ka, ft, ti if contact else 0.0)
			_spawn_w2_round(fx, lk, faction, from, dv / ft, tf, ft, ti if contact else 0.0, ka * (1.10 if heavy else 0.85), A, muzzle_r)
			_round_light(fx, lk, from, dv / ft, tf, ft, ti if contact else 0.0, col)
			if LYM != null:
				LYM.gauss_light(fx, from, mn, tf, col, ka, dir)
			else:
				fx.light(from + (mn + dir * 0.4).normalized() * 1.2 * ka, tf, 0.28, 7.8, Color(0.85, 0.95, 1.0), 0, 22.0, false, false, weapon_light_specular(lk, heavy))
			fx.shake(tf, 0.08, from)
		"guns", "bombs", "sporeb":
			tf = T0 + beat * 0.15
			ti = _strafe(fx, lk, from, to, tf, col, fac, ka, kt, i, faction, rhythm, spread, tg.get("pass", null), contact, hull_delay, n, A)
		_:
			tf = T0 + 0.3
			ti = T0 + 0.3
	_recoil_glare(fx, booked, from, mn, dir, ka, col, lk, w >= 2)
	var beam_end: float = tend if lk in _BEAM_LOOKS else 0.0
	if not beam.is_empty() and w >= 3 and lk != "needle" and fx.can_shove():
		# Leave one furrow on the final live span, even when the target moved during the charge.
		fx.later(tend, func l_beam_shove() -> void:
			_refresh_beam(beam)
			fx.space_shove(beam["from"], beam["contact"]["p"], 7.0 * ka))
	if follow:
		_track_rounds(fx, Tg, tg, from, ti)
		fx.round_log = null
	if tend < ti:
		tend = ti
	var surface_at: float = float(ti) - hull_delay
	if not bool(hd.get("pd", false)):
		if not bool(tg.get("miss", false)):
			surface_at = _impact(fx, lk, w, Tg, tg, ti - hull_delay, col, dir, hd, kt, tend - ti, hero_torp, beam)
		else:
			tend = maxf(tend, _miss_fade(fx, lk, Tg, tg, from, tf, ti, col, dir, kt))
	fx.dstate["_shot_surface_at"] = surface_at
	return [ti - hull_delay, tend + 0.3, tf, ti, beam_end]


# Issue 4183: shells, bolts and bombs used to fly to the point booked at the trigger, while _impact drew the hit on the
# target's live pose, so a bobbing, recoiling or dying ship was struck beside its own round. Every part of such a round
# now bends onto the live contact until it lands. Torpedoes, thorns and beams already did this (update, _refresh_beam).
const TRACKED_ROUNDS := ["macro", "auto", "junk", "las", "plasma_cannon", "plasma", "scatter", "prism", "spine", "gauss",
	"flak", "pflak", "spores", "mflak", "gflak", "gsentry", "guns", "bombs", "sporeb"]
const TRACK_STEP := 0.005   # world units the contact must move before a round is sent to the GPU again


static func _track_rounds(fx, Tg, tg: Dictionary, from: Vector3, until: float) -> Dictionary:
	if not _surface_hull_present(Tg) or fx.round_log == null or (fx.round_log as Array).is_empty():
		return {}
	# Its own copy: _impact reads from the caller's contact whether it was booked.
	var aim := tg.duplicate()
	_capture_world_contact(Tg, aim)
	var track := {"ship": Tg, "aim": aim, "until": until, "parts": []}
	for part: Dictionary in fx.round_log:
		_track_part(track, part, from, tg["p"], until)
	(fx.dstate.get_or_add("round_tracks", []) as Array).append(track)
	return aim


# `end` is the contact this part was aimed at. A body that arrives there swings about its birth point; a sample parked
# along the path (the plasma shimmer) slides by its own share of the way.
static func _track_part(track: Dictionary, part: Dictionary, from: Vector3, end: Vector3, until: float) -> void:
	part["end"] = end
	part["sent"] = end
	if part.has("round"):
		var row: Dictionary = part["round"]
		part.merge({"p0": row["from"], "v0": row["vel"], "flight": maxf(until - float(row["t0"]), 1e-4), "share": 0.0})
	elif part.has("run"):
		part["run"]["track"] = track   # a fighter fires later: _craft_focus reads the live contact from the track
		return
	else:
		var d: PackedFloat32Array = part["data"]
		if part["pool"] is POOLS.WakePool:
			track["wake"] = part
		var p0 := Vector3(d[4], d[5], d[6])
		var v0 := Vector3(d[8], d[9], d[10])
		var flight := maxf(until - d[7], 1e-4)
		var way := end - from
		var parked: bool = part["role"] == "body" and v0.length_squared() < 1e-6
		part.merge({"p0": p0, "v0": v0, "flight": flight,
			"share": clampf((p0 - from).dot(way) / maxf(way.length_squared(), 1e-6), 0.0, 1.0) if parked else 0.0,
			"parked": parked})
	track["parts"].append(part)


# Issue 4326: one row a ship for the pass that asks: [the ship or null, its contact frame, that frame's normals]. No hull moves
# while it lasts, so each ship is asked once and not once for every round, beam and light on it: each question to
# another object takes a lock that the worker threads hold most of the time in a busy fight. A row without a frame (a hull
# off the board, a pose that cannot be used) sends its contacts the long way.
static func _held_row(held: Dictionary, ship) -> Array:
	var row := [ship]
	if _surface_hull_present(ship):
		var pose := _contact_frame(ship)
		row = [ship, pose, pose.basis.inverse().transposed(), pose.is_finite() and not is_zero_approx(pose.basis.determinant())]
	if ship != null:
		held[ship.get_instance_id()] = row
	return row


static func _refresh_held_contact(row: Array, tg: Dictionary) -> void:
	if row.size() < 4 or not row[3] or not tg.has("surface_frame") or tg.has("sac"):
		_refresh_surface_contact(row[0], tg)
		return
	var pose: Transform3D = row[1]
	var normals: Basis = row[2]
	var lp: Vector3 = tg["lp"]
	var ln: Vector3 = tg["ln"]
	tg["surface_frame"] = pose
	tg["p"] = pose * lp
	tg["n"] = (normals * ln).normalized()


static func _update_round_tracks(fx) -> void:
	var tracks: Array = fx.dstate.get("round_tracks", [])
	var fast: bool = fx.perf6
	var held := {}
	for i in range(tracks.size() - 1, -1, -1):
		var track: Dictionary = tracks[i]
		var landed: bool = fx.now >= float(track["until"])
		# Freeze the last good laser path on loss. At contact only the cooling trace needs the final pose.
		if track.has("wake") and (not is_instance_valid(track["ship"]) or not _surface_hull_present(track["ship"])):
			tracks.remove_at(i)
			continue
		if landed:
			tracks.remove_at(i)
			if not track.has("wake"):
				continue
		if fast:
			var ship = track["ship"]
			var id: int = track.get("ship_id", 0)
			if id == 0 and ship != null:
				id = ship.get_instance_id()
				track["ship_id"] = id
			_refresh_held_contact(held[id] if held.has(id) else _held_row(held, ship), track["aim"])
		else:
			_refresh_surface_contact(track["ship"], track["aim"])
		var live: Vector3 = track["aim"]["p"]
		if not live.is_finite():
			continue
		for part: Dictionary in ([track["wake"]] if landed else track["parts"]):
			if (part["sent"] as Vector3).distance_squared_to(live) < TRACK_STEP * TRACK_STEP:
				continue
			part["sent"] = live
			var off: Vector3 = live - (part["end"] as Vector3)
			var p0: Vector3 = part["p0"]
			if part.has("round"):
				part["round"]["vel"] = (part["v0"] as Vector3) + off / float(part["flight"])
			elif part["role"] == "body":
				if bool(part["parked"]):
					part["pool"].steer(part, p0 + off * float(part["share"]), part["v0"])
				else:
					part["pool"].steer(part, p0, (part["v0"] as Vector3) + off / float(part["flight"]))
			else:
				part["pool"].steer(part, p0, (live - p0).normalized(), p0.distance_to(live))


# Preserve the burst cadence and muzzle spread, but aim every layer of a hit at the same contact.
static func _fan_round(from: Vector3, to: Vector3, velocity: Vector3, spread: Vector3, fire: float, life: float, stop: float) -> Array:
	if stop <= 0.0:
		return [from, fire, life, velocity]
	var start := from + spread.slide((to - from).normalized())
	var born := minf(fire, stop - life * 0.25)
	return [start, born, stop - born, (to - start) / (stop - born)]


# The baked gather sits on the bore. Only the legacy comparison uses forward rings.
static func _beam_charge(fx, from: Vector3, dir: Vector3, fire: float, charge: float, col: Color, k: float, look: String, beam: Dictionary) -> void:
	var LY = LAYERS.mod("muzzle")   # issue 2436: the muzzle layer (off by default)
	if LY != null:
		LY.beam_charge(fx, from, dir, fire, charge, col, k, look, beam)
		return
	if charge <= 0.0:
		return
	var focus := from + dir * 0.22 * k
	var needle := look == "needle"
	var ring_count := 1 if needle or look == "ion" else (3 if look == "nlance" else 2)
	var ring_kind := SH.RING_HARMONIC if look in ["pulsar", "needle"] else 3
	for j in ring_count:
		var life := charge * (1.0 - float(j) * 0.19)
		var col_k := 0.84 + float(j) * 0.14
		fx.ring(focus + dir * float(j) * 0.42 * k, dir, fire - life, life, col, col_k,
			(1.75 if needle else 3.6) * k, 0.45 * k, ring_kind, -1.0 * k, 0.0, 0.0)
		fx.pools["rng"].bind_beam(beam, "ring")
	var gather := charge * (0.9 if needle else 0.72)
	_beam_sprite(fx, beam, focus, fire - gather, gather, col, 3.2 if needle else 5.4, 0.45 * k,
		(1.4 if needle else 2.7) * k, 12, 15.0 if needle else 26.0)


# Cost is bounded and fx.dst honors the existing distortion and comfort settings.
# Issue 3130: pass beam axis `dir` so DISTORT_BEAM stretches into a beam-aligned heat-shimmer ribbon instead of tiny circles.
# Issue 4337 (Pilot A): subtly enrich the authored beam heat-shimmer lens envelope without adding screen-wide streaks.
static func _beam_lenses(fx, from: Vector3, dir: Vector3, length: float, fire: float, life: float, k: float, null_lance: bool, beam: Dictionary) -> void:
	var count := 5 if null_lance else 3
	var strength := (0.42 if null_lance else 0.36) * (0.65 if fx.reduce_flashing else 1.0)
	for j in count:
		var u := (float(j) + 0.5) / float(count)
		var lag := u * 0.03
		var span := maxf(5.5 * k, length / float(count) * 1.38)
		fx.dst(from + dir * length * u, fire + lag, life - lag, span * 0.9, span * 1.24, SH.DISTORT_BEAM, strength, dir,
			beam, u, 5.5 * k, 1.38 / float(count))


static func _harmonics(fx, from: Vector3, dir: Vector3, length: float, fire: float, life: float, col: Color, k: float, beam: Dictionary) -> void:
	var travel := life * 0.62
	# Issue 4212 (RULEBOOK 6.9a): three staggered baked hoops ride down the beam in place of the drawn hex rings; they never
	# travel past the beam's own contact. fx.rng moves on by the three draws the rings took.
	var book = load("res://fx/layers/book.gd")
	var keep: int = fx.rng.state
	for j in 3:
		book.draw(fx, "lw_muzzle_ring", from, dir, fire + life * 0.16 * float(j), 5.2 * k, travel, col, 1.25,
			dir * (length / travel), 0.85, 1.0, 0.0, null, -1.0, beam)
	_card_spend(fx, keep, 3)


# Issue 4212: a baked card that replaced a drawn shape leaves fx.rng where the drawn shape left it (`draws` random numbers on),
# whether or not the card drew (a missing atlas or a thinned background piece draws none).
static func _card_spend(fx, keep: int, draws: int) -> void:
	fx.rng.state = keep
	for i in draws:
		fx.rng.randf()


# R271 replaces the two-frame/26 px null shot. One head moves at the original
# ballistic speed. Its bright history fades over 0.52 s; ionisation over 0.70 s.
static func _gauss_wake(fx, from: Vector3, to: Vector3, t: float, col: Color, k: float, flight_override := -1.0, contact_at := 0.0) -> void:
	var dv := to - from
	var dist := maxf(dv.length(), 0.01)
	var flight: float = flight_override if flight_override > 0.0 else dist / (650.0 * fx.unit)
	fx.null_trace(from, to, t, flight, col, k, contact_at)
	if fx.quality == "max":
		for j in 4:
			var u := (float(j) + 0.5) / 4.0
			fx.dst(from + dv * u, t + flight * u, 0.18, 0.45 * k, 1.8 * k, 1, 0.18)


# Small drifting motes and local heat lenses follow the discharge downstream.
# The heavy contact flare and the actual hull scorch remain in _beam_burn.
static func _doom_shed(fx, from: Vector3, to: Vector3, t: float, life: float, faction: String, k: float, beam: Dictionary) -> void:
	var dv := to - from
	for j in 8:
		var u := (float(j) + 0.5) / 8.0
		var p: Vector3 = from + dv * u
		fx.dst(p, t + u * 0.03, life - u * 0.03, 8.0 * k, 10.0 * k, 1, 0.08, dv.normalized(), beam, u)
		for beat in (3 if fx.quality == "max" else 1):
			var at: float = t + u * 0.03 + beat * life / 3.0
			var away: Vector3 = fx.rdir()
			if beat == 0 and j % 2 == 0:   # issue 4154: a few solid splinters drift off the beam, no streaks
				_gun_motes(fx, faction, p, dv.normalized() * 0.6 + away, at, 1.1 * k, 0.5 + u * 0.2, 0.8)


static func _beam_sprite(fx, beam: Dictionary, p: Vector3, t: float, life: float, col: Color, power: float,
		s0: float, s1: float, kind: int, px: float, tip := false) -> void:
	var before: int = fx.pools["spr"].emitted
	var smoke_before: int = fx.pools["smk"].emitted
	fx.spr(p, t, life, col, power, s0, s1, kind, Vector3.ZERO, 0.0, 0.0, 0.0, px)
	var role := "tip" if tip else "muzzle"
	if fx.pools["spr"].emitted > before:
		fx.pools["spr"].bind_beam(beam, role)
	elif fx.pools["smk"].emitted > smoke_before:
		fx.pools["smk"].bind_beam(beam, role)


# One live pose drives both render paths, including the pre-fire charge and cooling glow.
# A miss has no surface frame. Keep its carried endpoint in the target's frame without
# turning the miss into a surface hit for the impact code.
static func _beam_pose(shooter, from: Vector3, dir: Vector3, target, contact: Dictionary, mn: Vector3) -> Dictionary:
	var inv := _contact_frame(shooter).affine_inverse() if _surface_hull_present(shooter) else Transform3D.IDENTITY
	var aim := contact.duplicate()
	_capture_world_contact(target, aim)
	return {"shooter": weakref(shooter), "local_from": inv * from, "local_dir": inv.basis * dir,
		"local_normal": inv.basis * mn, "normal": mn, "lights": [],
		"from": from, "dir": dir, "target": weakref(target), "contact": aim, "particles": [], "pictures": []}


# The transit light of this weapon's round or beam by its force: [peak, reach] (issue 4194).
static func _transit_size(fx, base: Array) -> Array:
	var k := clampf(_mod(fx, "res://fx/layers/book.gd").size(fx), 0.75, 1.5)
	return [minf(float(base[0]) * k, HULL_LIGHT), float(base[1]) * sqrt(k)]


static func _round_light(fx, lk: String, from: Vector3, vel: Vector3, t0: float, flight: float, contact_at: float, col: Color) -> void:
	var base: Array = TRANSIT_LOOKS.get(lk, [])
	if base.is_empty():
		return   # a look not in the table carries no light
	var look := _transit_size(fx, base)
	var row: Dictionary = fx.transit_round(from, vel, t0, minf(t0 + flight, contact_at) if contact_at > 0.0 else t0 + flight,
		look[0], col, look[1], weapon_light_specular(lk))
	if contact_at > 0.0 and not row.is_empty() and fx.round_log != null:
		(fx.round_log as Array).append({"round": row})   # it bends onto the live contact with the round


# Issue 4352 (Pilot C): the lights this shot booked at its muzzle (from _lev index `booked`) start white-hot with a hard
# glint on the plating and cool into the gun's colour while they run back along the bore, as the recoil does. A beam's
# light stays on its live muzzle; a light out along the shot's path or on its target is not a muzzle light.
const RECOIL_GLARE := 2.0
static func _recoil_glare(fx, booked: int, from: Vector3, mn: Vector3, dir: Vector3, k: float, col: Color, lk: String,
		heavy: bool) -> void:
	if not fx.visual_pilot_c:
		return
	var back := -dir
	back -= mn * back.dot(mn)   # over the deck, never into it
	var slide: Vector3 = back * RECOIL_GLARE * k if family_of(lk) != "lance" else Vector3.ZERO
	var near: float = 2.0 * k * maxf(fx.unit, 1.0) + 0.5
	for i in range(booked, fx._lev.size()):
		var event: Array = fx._lev[i]
		if from.distance_to(event[0]) > near:
			continue
		var own: Color = event[4]
		fx.hot_light(event, own.lerp(Color.WHITE, 0.75), col if lk == "macro" or lk == "gauss" else own,
			fx.HOT_SPEC_HEAVY if heavy else fx.HOT_SPEC, slide)


# The light of a hull hit from a battery up (class 2, the ones that burn at HULL_LIGHT): it starts as hot as that hull
# burns (_hit_heart) and cools into the hit's own colour. The capital guns and ordnance (class 3) glint hardest.
static func _molten_light(fx, event: Array, src, w := 3) -> void:
	if w >= 2 and event.size() >= 13:
		fx.hot_light(event, _hit_heart(src)[0], event[4], fx.HOT_SPEC_HEAVY if w >= 3 else fx.HOT_SPEC)


static func _light_offset(axis: Vector3, normal: Vector3, distance: float, charge: bool) -> Vector3:
	return axis + normal * distance if charge else (normal + axis * 0.4).normalized() * distance


static func beam_light(fx, beam: Dictionary, origin: Vector3, axis: Vector3, normal: Vector3, distance: float,
		t: float, life: float, peak: float, col: Color, reach := 0.0, specular := -1.0) -> void:
	var charge := reach == 0.0
	var p := origin + _light_offset(axis, normal, distance, charge)
	var spec: float = specular if specular >= 0.0 else float(fx.LIGHT_SPEC_CHARGE if charge else fx.LIGHT_SPEC_BEAM)
	var event = fx.light(p, t, life, peak, col, 2 if charge else 1, reach, false, false, spec)
	if not beam.is_empty():
		beam["lights"].append({"event": event, "distance": distance, "charge": charge})


static func _refresh_beam(beam: Dictionary) -> void:
	var shooter = beam["shooter"].get_ref() if beam["shooter"] != null else null
	if _surface_hull_present(shooter):
		var frame := _contact_frame(shooter)
		beam["from"] = frame * Vector3(beam["local_from"])
		beam["normal"] = frame.basis * Vector3(beam["local_normal"])
		beam["dir"] = (frame.basis * Vector3(beam["local_dir"])).normalized()
	var contact: Dictionary = beam["contact"]
	_refresh_surface_contact(beam["target"].get_ref() if beam["target"] != null else null, contact)
	var path: Vector3 = contact["p"] - beam["from"]
	beam["length"] = path.length()
	if not path.is_zero_approx():
		beam["dir"] = path.normalized()


# _refresh_beam with each ship asked once a pass (_held_row).
static func _beam_row(held: Dictionary, beam: Dictionary, end: String, key: String) -> Array:
	var id: int = beam.get(key, 0)
	if held.has(id):
		return held[id]
	var ref: WeakRef = beam[end]
	var ship = ref.get_ref() if ref != null else null
	if ship != null and id == 0:
		beam[key] = ship.get_instance_id()
	return held[beam[key]] if ship != null and held.has(beam[key]) else _held_row(held, ship)


static func _update_held_beams(fx) -> void:
	if not fx.dstate.has("beam_poses"):
		return
	var poses: Array = fx.dstate["beam_poses"]
	var now: float = fx.now
	var only_seen: bool = fx.perf5
	var held := {}
	for i in range(poses.size() - 1, -1, -1):
		var beam: Dictionary = poses[i]
		if now >= beam["end"]:
			poses.remove_at(i)
			continue
		var from_row := _beam_row(held, beam, "shooter", "shooter_id")
		if from_row.size() > 1:
			var frame: Transform3D = from_row[1]
			beam["from"] = frame * Vector3(beam["local_from"])
			beam["normal"] = frame.basis * Vector3(beam["local_normal"])
			beam["dir"] = (frame.basis * Vector3(beam["local_dir"])).normalized()
		var to_row := _beam_row(held, beam, "target", "target_id")
		var contact: Dictionary = beam["contact"]
		_refresh_held_contact(to_row, contact)
		var origin: Vector3 = beam["from"]
		var path: Vector3 = contact["p"] - origin
		var length := path.length()
		beam["length"] = length
		if not path.is_zero_approx():
			beam["dir"] = path.normalized()
		_cool_beam(fx, beam)
		var axis: Vector3 = beam["dir"]
		for light: Dictionary in beam["lights"]:
			if light.has("site"):
				# Shield entry can be distinct from the final hull contact.
				var site: Dictionary = light["site"]
				_refresh_held_contact(to_row, site)
				light["event"][0] = site["p"] + site["n"] * light["lift"]
			else:
				light["event"][0] = origin + _light_offset(axis, beam["normal"], light["distance"], light["charge"])
		var tip_at: Vector3 = contact["p"]
		for part: Dictionary in beam["particles"]:
			if only_seen and (now < part["seen_from"] or now > part["seen_to"]):
				part["pool"].hold_beam(part)
				continue
			var role: String = part["role"]
			var p := tip_at if role == "tip" else origin + axis * float(part["offset"])
			if role == "lens" and part["fraction"] >= 0.0:
				p = origin.lerp(tip_at, part["fraction"])
			part["pool"].move_beam(part, p, axis, length)
		for pic: Dictionary in beam["pictures"]:
			if now >= pic["end"]:
				continue
			var mi = pic["mi"]   # untyped: a freed picture must reach the guard uncast (issue 4502)
			if is_instance_valid(mi) and mi.get_meta("pic_gen", -1) == pic["gen"]:
				var tip: bool = pic["tip_lift"] >= 0.0
				var normal: Vector3 = contact["n"] if tip else axis
				mi.global_position = tip_at + normal * pic["tip_lift"] if tip else origin + axis * float(pic["offset"])
				(mi.material_override as ShaderMaterial).set_shader_parameter("tear_normal", normal)


static func _update_beam_poses(fx) -> void:
	if fx.perf6:
		_update_held_beams(fx)
		return
	var poses: Array = fx.dstate.get("beam_poses", [])
	var only_seen: bool = fx.perf5
	for i in range(poses.size() - 1, -1, -1):
		var beam: Dictionary = poses[i]
		if fx.now >= beam["end"]:
			poses.remove_at(i)
			continue
		_refresh_beam(beam)
		_cool_beam(fx, beam)
		var origin: Vector3 = beam["from"]
		var axis: Vector3 = beam["dir"]
		for light in beam["lights"]:
			if light.has("site"):
				# Shield entry can be distinct from the final hull contact.
				var site: Dictionary = light["site"]
				_refresh_surface_contact(beam["target"].get_ref() if beam["target"] != null else null, site)
				light["event"][0] = site["p"] + site["n"] * light["lift"]
			else:
				light["event"][0] = origin + _light_offset(axis, beam["normal"], light["distance"], light["charge"])
		for part in beam["particles"]:
			if only_seen and (fx.now < part["seen_from"] or fx.now > part["seen_to"]):
				part["pool"].hold_beam(part)
				continue
			var p: Vector3 = beam["contact"]["p"] if part["role"] == "tip" else origin + axis * float(part["offset"])
			if part["role"] == "lens" and part["fraction"] >= 0.0:
				p = origin.lerp(beam["contact"]["p"], part["fraction"])
			part["pool"].move_beam(part, p, axis, beam["length"])
		for pic in beam["pictures"]:
			var mi = pic["mi"]
			if fx.now < pic["end"] and is_instance_valid(mi) and mi.get_meta("pic_gen") == pic["gen"]:
				var tip: bool = pic["tip_lift"] >= 0.0
				var normal: Vector3 = beam["contact"]["n"] if tip else axis
				mi.global_position = beam["contact"]["p"] + normal * pic["tip_lift"] if tip else origin + axis * float(pic["offset"])
				(mi.material_override as ShaderMaterial).set_shader_parameter("tear_normal", normal)


const RIB_ECLIPSE_ARC := 10   # fx.RibbonKind.ECLIPSE_ARC: the Doom's fallback ribbon
const BEAM_COOLING := 0.20


# Interpolate across cutoff after sampling both hulls. Only the tip keeps following the plate.
static func _cool_beam(fx, beam: Dictionary) -> void:
	if not beam.has("cutoff"):
		return
	var cut: float = beam["cutoff"]
	var origin: Vector3 = beam["from"]
	var tip: Vector3 = beam["contact"]["p"]
	if fx.now < cut:
		beam["sample_t"] = fx.now
		beam["sample_from"] = origin
		beam["sample_tip"] = tip
		return
	beam.erase("cutoff")
	var fade := minf(BEAM_COOLING, float(beam.get("replaced_at", INF)) - cut)
	if fx.now >= cut + fade:
		return
	if fx.now > cut and beam.has("sample_t"):
		var u := inverse_lerp(float(beam["sample_t"]), float(fx.now), cut)
		origin = (beam["sample_from"] as Vector3).lerp(origin, u)
		tip = (beam["sample_tip"] as Vector3).lerp(tip, u)
	fx.beam_wake(origin, tip, cut, fade, beam["cool_tint"], beam["cool_width"], beam["cool_edge"])


static func _beam_body(fx, t: float, life: float, col: Color, power: float, w0: float, w1: float,
		kind: int, shooter, muzzle_r: float, beam: Dictionary) -> void:
	var diameter := beam_sheath_diameter(w0 * fx.unit, kind, fx.unit, shooter, muzzle_r)
	var taper := clampf(w1 / maxf(w0, 0.001), 0.45, 1.0)
	beam["fire_t"] = t
	beam["fire_end"] = t + life + 0.15
	beam["ssil"] = kind != SH.RIB_NEEDLE
	beam["end"] = t + life + 0.40
	if kind != SH.RIB_NEEDLE and fx.pools.has("laser_wake"):
		beam["cutoff"] = t + life
		beam["cool_tint"] = col
		beam["cool_width"] = diameter * 0.70
		beam["cool_edge"] = -0.22 if kind == RIB_ECLIPSE_ARC else (0.16 if kind in [SH.RIB_NULL_LANCE, SH.RIB_PULSAR] else 0.0)
	fx.dstate.get_or_add("beam_poses", []).append(beam)
	var look := _transit_size(fx, TRANSIT_BEAM)
	var beam_spec: float = float(fx.LIGHT_SPEC_BEAM) if kind != SH.RIB_NEEDLE else 1.90
	fx.transit_beam(beam, t, life, look[0], col, look[1], beam_spec)
	var draw := func l_beam_body() -> void:
		_refresh_beam(beam)
		var width: float = diameter / fx.unit
		# Issue 4197: the Doom arc is only ever the authored braided tube in its dark eclipse sheath, at every quality and
		# every distance. It never falls back to the code-drawn arc ribbon (RULEBOOK 6.9a).
		if kind == RIB_ECLIPSE_ARC:
			_spawn_w2_beam_tube(fx, beam, t, life, col, power, diameter, taper, kind, muzzle_r, true)
			fx.rng.randf()   # the retired ribbon's draw, so later effects keep their paths
			return
		# Keep the 2D ribbon at main's baseline power so mid-shot reduce_flashing toggles on Low (no 3D tube)
		# never exceed baseline; the 3D W2_BEAM_TUBE carries the live-clamped AgX HDR ladder on High/Max.
		fx.rib(beam["from"], beam["dir"], beam["length"], t, life, col, power, width, width * taper, kind, beam)
		if kind in [SH.RIB_LANCE, SH.RIB_ION, SH.RIB_PULSAR, SH.RIB_NEEDLE, SH.RIB_NULL_LANCE]:
			_spawn_w2_beam_tube(fx, beam, t, life, col, power, diameter, taper, kind, muzzle_r)
	if beam["contact"].has("surface_frame") or shooter != null:
		fx.later(t, draw)
	else:
		draw.call()


static func _beam_ends(fx, from: Vector3, target, contact: Dictionary, t: float, life: float, muzzle_col: Color,
		end_col: Color, k: float, eclipse := false, tip := true, beam := {}) -> void:
	var layered := LAYERS.on("muzzle")
	var muzzle_px := (11.0 if eclipse else 8.0) if layered else (20.0 if eclipse else 14.0)
	var m_scale := 0.48 if layered else 0.85
	_beam_sprite(fx, beam, from, t, life, muzzle_col, (1.4 if eclipse else 1.8) if layered else (2.0 if eclipse else 2.8),
		0.85 * k * m_scale, (1.25 if eclipse else 1.05) * k * m_scale, 13, muzzle_px)
	var tail := t + life - 0.05
	var glow := 0.05 + float(beam.get("miss_tail", 0.35 if eclipse else 0.23))
	_beam_sprite(fx, beam, from, tail, glow, muzzle_col, 1.4 if eclipse else 1.3, 1.25 * k if eclipse else 1.1 * k,
		0.32 * k, 18, muzzle_px)
	if tip:
		_beam_target_end(fx, target, contact, t, life, end_col, k, eclipse, beam)


# A beam variant with its own emitter can still use the same live target glow.
static func _beam_target_end(fx, target, contact: Dictionary, t: float, life: float, col: Color, k: float, eclipse := false, beam := {}) -> void:
	if contact.has("carried"):
		return
	var lead := 0.03 if eclipse else 0.0
	var layered := LAYERS.on("muzzle")
	var px := (18.0 if eclipse else 10.0) if layered else (36.0 if eclipse else 14.0)
	var c_scale := 0.55 if layered else 0.90
	var tail := t + life - 0.05
	var flare := func l_beam_tip() -> void:
		_refresh_surface_contact(target, contact)
		var cp: Vector3 = contact["p"]
		var cn: Vector3 = contact.get("n", Vector3.UP)
		_beam_sprite(fx, beam, cp, t + lead, life - lead, col, (1.8 if eclipse else 1.7) if layered else (3.0 if eclipse else 2.8),
			1.0 * k * c_scale, (1.45 if eclipse else 1.25) * k * c_scale, 13, px, true)
		if layered and fx.quality != "low" and not bool(contact.get("miss", false)):
			var book = load("res://fx/layers/book.gd")
			var sz: float = k * book.size(fx)
			var calm := 0.55 if fx.reduce_flashing else 1.0
			var on_shield := bool(contact.get("shield", false))
			var hit_src = null if on_shield else target
			var lift_pop: float = (0.03 if on_shield else 0.14) * k * fx.unit
			var lift_heat: float = (0.025 if on_shield else 0.10) * k * fx.unit
			book.draw(fx, "lw_muzzle_pop", cp + cn * lift_pop, cn, t + lead, 1.15 * sz,
				minf(life - lead, 0.30), col.lerp(Color.WHITE, 0.28), 2.0 * calm, Vector3.ZERO, 1.0, 0.0, 11.0, hit_src, -1.0, beam, lift_pop)
			book.draw(fx, "lw_muzzle_heat", cp + cn * lift_heat, cn, t + lead + 0.04, 0.92 * sz,
				maxf(life - lead, 0.25) + 0.16, col, 1.25 * calm, Vector3.ZERO, 1.0, 0.0, 8.0, hit_src, -1.0, beam, lift_heat)
	var afterglow := func l_beam_tip_tail() -> void:
		if bool(contact.get("miss", false)):
			# The live tip already fades to zero at cutoff. Only a surface can stay hot.
			fx.rng.randf()   # the unused kind 18 sprite's seed
			return
		_refresh_surface_contact(target, contact)
		_beam_sprite(fx, beam, contact["p"], tail, 0.45 if eclipse else 0.30, col, 1.5 if eclipse else 1.4, 2.0 * k if eclipse else 1.8 * k,
			0.4 * k, 18, px, true)
	if contact.has("surface_frame"):
		fx.later(t + lead, flare)
		fx.later(tail, afterglow)
	else:
		flare.call()
		afterglow.call()

# Weapon bursts use leap 1's atlas, flow interpolation, thickness lighting and
# soft intersections. Only the palette and aspect differ from the death recipe.
# Keep one derived shader per FX session, with the same three cached atlas maps.
static func _weapon_shader(fx, routed := false) -> Shader:
	if not fx.dstate.has("weapon_flipbook_shader"):
		var code: String = SH.patch(SH.DEATH_FLIPBOOK, "uniform float intensity = 1.0;",
			"uniform bool beam_gather = false;\nuniform bool needle_gather = false;\n" +
			"uniform float intensity = 1.0;\nuniform vec3 weapon_tint = vec3(0.9, 0.6, 0.3);\nuniform float opacity = 1.0;\nuniform float aspect = 1.0;\nuniform float stretch_seat = 0.0;\nuniform float flame = 0.0;   // 1 for a burning tick's flame (fx_death.gd flipbook)\nuniform float spin = 0.0;\nuniform float vent = 0.0;\nuniform float vent_cone = 1.0;\nuniform float hot = 0.0;\nuniform float looping = 0.0;\nuniform float ignite = 0.0;\nuniform vec2 ignite_band = vec2(0.35, 0.80);\nuniform vec2 ignite_reach = vec2(0.03, 0.20);\nvarying flat vec2 v_end_mix;   // x: 1 draws the picture along its jet, 0 draws it square to the screen (a gun vent or a flame seen from its end). y: the card's size\nvarying flat float v_tall;   // how much of the picture a flame's card spans, 1 for the whole of it")
		code = SH.patch(code, "vec2 up = mix(vec2(0.0, 1.0), axis, directional);",
			"vec2 up = mix(vec2(sin(spin), cos(spin)), axis, directional);")
		# Issue 1558 item 1: DEATH_FLIPBOOK builds the quad from `local` (pic_shape, pic_spin) since Nov 17, so the old
		# "up * VERTEX.y" target matched nothing and every vent jet, muzzle jet and torpedo plume drew as a round puff.
		code = SH.patch(code, "+ up * local.y)", "+ up * local.y * aspect * shorten)")
		# Issue 4602: a stretched gun vent (stretch_seat above 0, aspect above 1) never draws its gas behind its hole, from any
		# side, zoom or lens. `whole` puts the lowest gas in the bake right on the hole, which is what it takes when the camera
		# looks down the jet and sees none of the drift. The drift it does see is taken off again, so side on the plume stays
		# close to its hole. The jet is also drawn along the line its puffs fly on screen, wherever the hole is in the picture.
		# Seen from its end a jet points nowhere on screen, so as `shown` falls to 0 the card shortens to 0.35 of its height, where
		# this gas is as tall as it is wide, and slides back onto its own line. All four puffs share one way to point, right down
		# to the end. A cutoff that turned the last of them to "up" threw one puff 153 px across the hole in a single frame.
		# The first cells hold their gas off the middle, so a card that turns round still throws it across the hole. Near the end
		# `v_end_mix` therefore hands over to the same picture drawn square to the screen, which stays put however the card turns:
		# all of it to 0.04 shown (2.3 degrees), none from 0.18 (10.4 degrees).
		# A burning tick's flame has the same end view (its card was thrown 152 px across the ship). Its root never leaves the
		# plating, so the picture folds down onto the root (`v_tall`), and near the end the card grows about it until it holds the
		# whole end view. That rests on the root end on, and `climb` takes it out to the middle of the plume as the camera swings
		# off, so the two pictures lie on each other as one hands over. From 0.45 shown (26.7 degrees) it is drawn as it always was.
		# Every other card only draws along its jet.
		code = SH.patch(code, "	axis = length(axis) > 0.01 ? normalize(axis) : vec2(0.0, 1.0);", """	bool gun_vent = stretch_seat > 0.0 && aspect > 1.0;
	float towards = PROJECTION_MATRIX[3][3] > 0.5 ? 0.0 : (VIEW_MATRIX * vec4(tear_normal, 0.0)).z;
	float away = max(-view_c.z, 0.01);
	if (gun_vent) {
		axis += towards * view_c.xy / away;
	}
	float shown = length(axis);   // how much of a step along the jet the camera sees
	axis = shown > (gun_vent || flame > 0.5 ? 0.000001 : 0.01) ? normalize(axis) : vec2(0.0, 1.0);
	float shorten = gun_vent ? mix(0.35 / aspect, 1.0, smoothstep(0.0, 0.25, shown)) : 1.0;
	v_end_mix = vec2(gun_vent ? smoothstep(0.04, 0.18, shown) : 1.0, size);
	v_tall = 1.0;
	float grow = 1.0;
	float climb = 0.0;
	if (flame > 0.5) {
		float fold = mix(0.35, 1.0, smoothstep(0.0, 0.45, shown));
		v_end_mix.x = smoothstep(0.10, 0.30, shown);
		grow = v_end_mix.x < 1.0 ? max(0.18 / (0.5 - abs(root_shift)), 1.0) : 1.0;
		v_tall = grow / fold;
		climb = 0.4 * fold * smoothstep(0.0, 0.15, shown);
	}""")
		code = SH.patch(code, "float root_slide = root_shift * directional * size;", """float root_slide = root_shift * directional * size;
	if (gun_vent) {
		float whole = stretch_seat * aspect * shorten * size;
		vec3 along = velocity * tear_normal;
		float flown = (along.x + along.y + along.z) * elapsed;
		float seen = flown * shown * away / max(away + flown * towards, 0.01);
		seen *= 1.0 - min(whole * max(towards, 0.0) / away, 0.5);   // the lift below brings the card nearer, so it draws larger
		root_slide = (whole - clamp(seen, 0.0, (stretch_seat - root_shift) * size)) * smoothstep(0.0, 0.045, shown);
	}""")
		code = SH.patch(code, "	offset += up * root_slide;", """	offset += up * root_slide;
	if (flame > 0.5) {
		offset += up * (local.y + root_shift) * (grow - 1.0) * size;
		card_spot = offset + up * climb * size;   // a flame's up points back at the hull
	}""")
		code = SH.patch(code, "vec2 uv = atlas_rect.xy + vec2(UV.x, mix(UV.y, 1.0 - UV.y, directional)) * atlas_rect.zw;",
			"""vec2 uv = atlas_rect.xy + vec2(UV.x, mix(UV.y, 1.0 - UV.y, directional)) * atlas_rect.zw;
	vec2 pic = UV;   // where in its picture a card is, however far that is folded
	if (flame > 0.5) {
		pic.y = 0.5 + root_shift - (0.5 - UV.y + root_shift) * v_tall;
		uv = atlas_rect.xy + vec2(pic.x, 1.0 - pic.y) * atlas_rect.zw;
	}""")
		# The end view (RULEBOOK 6.9a: authored gas, never a drawn disc). `card_spot` is where a pixel sits on the screen, so the way
		# the card points has no part in it. Each pixel is the mean of two places in the cell, straight across the gas's own middle
		# from each other, which rests the picture's weight on the hole exactly. `heart` is how high that middle sits in the cell
		# through its life (fitted to damage_vent, by cell). At 0.6 by 0.35, the folded card's own size, all the gas fits inside the
		# card. `pic` goes with it, since a crystal flame's rainbow edge would turn with the card otherwise.
		code = SH.patch(code, "	vec3 normal = normalize(vec3((card_up * dy - card_right * dx) * 26.0, 0.5));", """	vec3 normal = normalize(vec3((card_up * dy - card_right * dx) * 26.0, 0.5));
	if (v_end_mix.x < 1.0) {
		vec2 across = card_spot / max(v_end_mix.y, 0.0001) * vec2(1.0 / 0.6, -1.0 / 0.35);
		float cell = frame / 15.0;
		vec2 heart = vec2(0.5, 0.71 + cell * (0.73 * cell - 0.84));
		vec4 end_gas = vec4(0.0);
		vec3 end_thick = vec3(0.0);
		vec3 end_normal = vec3(0.0);
		float side = 1.0;
		for (int i = 0; i < 2; i++) {
			vec2 at = heart + across * side;
			vec2 at_a = cell_uv(at - (texture(motion, cell_uv(at, a)).rg - vec2(0.5)) * 0.25 * blend, a);
			vec2 at_b = cell_uv(at - (texture(motion, cell_uv(at, b)).ba - vec2(0.5)) * 0.25 * (1.0 - blend), b);
			vec4 here = mix(texture(atlas, at_a), texture(atlas, at_b), blend);
			float slope_x = texture(thickness, at_a + e.xy).r - texture(thickness, at_a - e.xy).r;
			float slope_y = texture(thickness, at_a + e.yx).r - texture(thickness, at_a - e.yx).r;
			end_gas += vec4(here.rgb * here.a, here.a);
			end_thick += mix(texture(thickness, at_a).rgb, texture(thickness, at_b).rgb, blend) * here.a;
			end_normal += normalize(vec3(-slope_x * side * 26.0, slope_y * side * 26.0, 0.5)) * here.a;
			side = -side;
		}
		float both = max(end_gas.a, 0.0001);
		float whole = mix(end_gas.a * 0.5, gas.a, v_end_mix.x);
		float share = gas.a * v_end_mix.x / max(whole, 0.0001);   // how much of the gas here is drawn along the jet
		gas = vec4(mix(end_gas.rgb / both, gas.rgb, share), whole);
		thick = mix(end_thick / both, thick, share);
		normal = snorm(mix(end_normal / both, normal, share));
		pic = mix(vec2(0.5) + across, pic, v_end_mix.x);
	}""")
		code = SH.patch(code, "vec3(0.3, 0.55, 0.15)), UV);", "vec3(0.3, 0.55, 0.15)), pic);")
		code = SH.patch(code, "ramp = prism_edge(ramp, lum, UV);", "ramp = prism_edge(ramp, lum, pic);")
		# Attached plumes and star tails expand in view space. Clip their actual corners after the pixel floor and lift.
		code = SH.patch(code, "uniform float looping = 0.0;", "uniform float looping = 0.0;\nuniform vec4 flight_plane = vec4(0.0);")
		code = SH.patch(code, "particle_depth -= root_lift;", """particle_depth -= root_lift;
	if (length(flight_plane.xyz) > 0.5) {
		// Remove the view translation so the rotated normal still measures from the world origin.
		vec3 plane_axis = (VIEW_MATRIX * vec4(flight_plane.xyz, 0.0)).xyz;
		vec3 corner = view_c + vec3(offset, 0.0) - VIEW_MATRIX[3].xyz;
		vec3 projected = corner * plane_axis;
		float past = projected.x + projected.y + projected.z - flight_plane.w;
		view_c -= plane_axis * max(past + 0.001, 0.0);
		particle_depth = -view_c.z;
	}""")
		# Issue 281 run 5: the baked muzzle/impact gas plays all 16 frames in order (bright core at birth, then it cools
		# and thins) instead of the death flash's skip-the-first-three-frames ramp.
		code = SH.patch(code, "float frame = mix(age * 15.0, 3.0 + sqrt(age) * 12.0, plasma);",
			"float frame = hot > 0.5 ? age * 15.0 : mix(age * 15.0, 3.0 + sqrt(age) * 12.0, plasma);")
		# Raise the Needle card along the view ray so the ceramic lip cannot bury it.
		# The projected centre stays on the muzzle and the normal depth test still applies.
		code = SH.patch(code, "float root_lift = max(root_slide",
			"float root_lift = needle_gather ? 0.30 * extent : max(root_slide")
		# Keep the Needle hoops lit as they close. Change only the light after sampling the bake.
		code = SH.patch(code, "vec3 core = mix(vec3(0.65, 0.76, 0.93), vec3(0.9, 0.83, 0.68), age);",
			"""if (needle_gather) {
		age = 0.35 * (1.0 - age);
	} else if (beam_gather) {
		float enlargement = v_end_mix.y / max(1.45 * extent, 0.0001);
		age = mix(age, 1.0 - age, smoothstep(1.0, 2.0, enlargement));
	}
	vec3 core = mix(weapon_tint, vec3(0.9), age * 0.45);""")
		# Issue 281 Cone B: the vent gas cools toward the weapon colour and darkens with age, so the cone reads as hot
		# exhaust instead of a flat pale blob. The flash keeps its own palette (vent is 0 for every other kind).
		code = SH.patch(code, "vec3 smoke = mix(vec3(0.12, 0.085, 0.18), vec3(0.42, 0.36, 0.50), lit);",
			"vec3 smoke = mix(vec3(0.12, 0.085, 0.18), vec3(0.42, 0.36, 0.50), lit);\n\tif (vent > 0.5 && vent_cone > 0.5) {\n\t\tvec3 tinted = smoke * clamp(0.35 + 1.25 * weapon_tint, 0.0, 1.10);\n\t\tsmoke = mix(smoke, tinted, 0.65) * mix(0.85, 0.50, age);\n\t}")
		# Reduce Flashing thins a weapon's gas. A flame dims by its `calm_intensity` instead, so it takes that thinning off again.
		code = SH.patch(code, "ALPHA = gas.a * fade * soft", "ALPHA = gas.a * fade * soft * opacity * mix(1.0, 0.55, fx_calm) / mix(1.0, 0.55, fx_calm * flame)")
		# The atlas_rect above already frames the gas inside the baked cell. An extra UV crop (0.36 x 0.48) sampled only
		# the gas CORE, so every muzzle and impact burst lost its soft edge and drew as a pale translucent square (#232).
		# Sample the whole framed cell instead and grow the quad by the same 1/0.46, so the gas keeps the on-screen size
		# the F3 pixel floor was tuned for.
		code = SH.patch(code, "float size = max(extent, px_world(min_pixels, -view_c.z, PROJECTION_MATRIX));",
			"""float size = max(extent, px_world(min_pixels, -view_c.z, PROJECTION_MATRIX)) * 1.45;
	if (beam_gather) {
		size = mix(extent * 1.45, size, smoothstep(26.0, 100.0, -view_c.z));
	}""")
		code = SH.patch(code, "float age = clamp(elapsed / max(lifetime, 0.001), 0.0, 1.0);",
			"float age = looping > 0.5 ? 0.15 + 0.55 * (0.25 + 0.08 * sin(spin)) : clamp(elapsed / max(lifetime, 0.001), 0.0, 1.0);")
		code = SH.patch(code, "float fade = 1.0 - smoothstep(0.70, 1.0, age);", "float fade = mix(1.0 - smoothstep(0.70, 1.0, age), pow(clamp(UV.y, 0.0, 1.0), 0.7), looping);")
		code = SH.patch(code, "(elapsed < lifetime ? 1.0 : 0.0)", "(elapsed < lifetime || looping > 0.5 ? 1.0 : 0.0)")
		# Issue 4352: under AgX a hot flash washed out to one pale disc in every faction. The bake's own densest gas now
		# burns white and the gas round it keeps the faction's colour; stronger flashes more, cooling by 0.7 of the life.
		code = SH.patch(code, "float soft_envelope = mix(1.0, sin(age * 3.14159265), softened);", """
	float live = ignite * (1.0 - fx_calm) * (1.0 - softened);
	if (live > 0.0) {
		float burn = clamp(live * smoothstep(1.2, 5.0, power), 0.0, 1.0) * (1.0 - smoothstep(0.15, 0.70, age));
		float top = max(max(ALBEDO.r, max(ALBEDO.g, ALBEDO.b)), 0.0001);
		float heart = smoothstep(ignite_band.x, ignite_band.y, gas.a * gas.r)
			* (1.0 - smoothstep(ignite_reach.x, ignite_reach.y, length(UV - 0.5)));
		ALBEDO = mix(ALBEDO, mix(ALBEDO * ALBEDO / top * 0.55, vec3(top * 1.15), heart), burn);
	}
	float soft_envelope = mix(1.0, sin(age * 3.14159265), softened);""")

		fx.dstate["weapon_flipbook_shader"] = fx.mat(code, 2, "#define COMPAT\n" if fx.compat else "").shader
		fx.dstate["weapon_flipbook_code"] = code
	if routed:   # issue 353, bench only: a candidate bake (fx_death.route_material) keeps its baked colour
		return fx.mat(fx.dstate["weapon_flipbook_code"], 2, ("#define COMPAT\n" if fx.compat else "") + "#define ROUTE_BAKED\n").shader
	return fx.dstate["weapon_flipbook_shader"]


# Only the solid prism reaches full alpha. Its depth hides the back facets and the root of the attached braid.
static func _weapon_body_shader(fx) -> Shader:
	if not fx.dstate.has("weapon_body_shader"):
		_weapon_shader(fx)
		var code: String = fx.dstate["weapon_flipbook_code"]
		code = SH.patch(code, "depth_draw_never", "depth_prepass_alpha")
		code = SH.patch(code, "varying float elapsed;", """
uniform float star_piece = 1.0; // 0 etched prism, 1 glints, 2 attached wake
uniform vec3 seam_glass = vec3(0.0);
varying float elapsed;""")
		code = SH.patch(code, "vec2 up = mix(vec2(sin(spin), cos(spin)), axis, directional);", """
	vec3 forward = (VIEW_MATRIX * vec4(normalize(MODEL_MATRIX[0].xyz), 0.0)).xyz;
	vec2 up = length(forward.xy) > 0.01 ? normalize(forward.xy) : vec2(0.0, 1.0);""")
		code = SH.patch(code, "card_spot = offset;", """
	vec3 reach = vec3(offset, 0.0);
	if (star_piece < 0.5) {
		// The vanes share one UV. Unwrap along their length and radius, keeping the centre facet at (0.5, 0.5).
		if (length(UV - vec2(0.5)) < 0.001) {
			UV = vec2(0.5) + (vec2(VERTEX.x, length(VERTEX.yz)) - vec2(0.18, 0.22)) * vec2(0.68, 4.0);
		}
		reach = (VIEW_MATRIX * (MODEL_MATRIX * vec4(VERTEX, 0.0))).xyz * (size / max(1.45 * extent, 0.0001));
	} else if (star_piece > 1.5) {
		// The root stays inside the aft bevel at every throttle and camera angle.
		reach = (vec3(right * local.x, 0.0) + forward * (local.y - 0.17)) * size;
	}
	offset = reach.xy;
	view_c.z += reach.z;
	particle_depth = -view_c.z;
	card_spot = offset;""")
		code = SH.patch(code, "float a = floor(frame); float b = min(a + 1.0, 15.0);", """
	float phase = elapsed * mix(1.4, 0.5, fx_calm);
	frame = star_piece > 1.5 ? 2.5 - 2.5 * cos(phase * 6.2831853) : fract(phase) * 16.0;
	float a = floor(frame); float b = mod(a + 1.0, 16.0);""")
		code = SH.patch(code, "vec2 fa = (texture(motion", """
	if (star_piece < 0.5) {
		// Fold the etched centre of each atlas cell around both sides of the prism.
		uv = vec2(0.5) + vec2(abs(UV.y - 0.5) - 0.25, 0.5 - UV.x) * vec2(0.42, 0.22);
	}
	vec2 fa = (texture(motion""")
		code = SH.patch(code, "float fade = mix(1.0 - smoothstep(0.70, 1.0, age), pow(clamp(UV.y, 0.0, 1.0), 0.7), looping);",
			"float fade = 1.0;")
		code = SH.patch(code, "(elapsed < lifetime || looping > 0.5 ? 1.0 : 0.0)", "1.0")
		code = SH.patch(code, "ALPHA *= mix(fac_smoke, 1.0, keep);", """
	float etch = dot(gas.rgb, vec3(0.2126, 0.7152, 0.0722));
	vec3 prism = mix(seam_glass * vec3(2.0, 5.0, 4.5), weapon_tint, smoothstep(0.43, 0.57, UV.x));
	vec3 glass = mix(seam_glass * 0.65, prism, smoothstep(0.04, 0.56, etch));
	if (star_piece < 0.5) {
		vec3 facet = dot(NORMAL, VIEW) < 0.0 ? -NORMAL : NORMAL;
		glass *= 0.74 + 0.52 * dot(facet, sun);
		glass += weapon_tint * (0.32 * (1.0 - max(dot(facet, VIEW), 0.0)));
		ALPHA = 1.0;
	} else {
		glass = prism * (0.45 + 0.65 * etch);
		ALPHA = gas.a * soft * opacity;
	}
	// Bound even the bright seams after the scene gain, so exposure doesn't turn them into a white disc.
	ALBEDO = min(glass * fx_gain, prism * 0.92);""")
		fx.dstate["weapon_body_shader"] = fx.mat(code, 2, "#define COMPAT\n" if fx.compat else "").shader
	return fx.dstate["weapon_body_shader"]


static func _weapon_shader_code(fx) -> String:
	if not fx.dstate.has("weapon_flipbook_code"):
		_weapon_shader(fx)
	return String(fx.dstate["weapon_flipbook_code"])


# Issue 4352: which baked flashes ignite: [how hard, the bake's heat (alpha x red) where white begins and is full, the card
# radius where it starts to fade and is gone]. Each bake keeps its heat in its own band, measured from its atlas.
const IGNITE := {
	"flash": [1.0, Vector2(0.06, 0.30), Vector2(0.06, 0.26)],
	"impact": [1.0, Vector2(0.42, 0.80), Vector2(0.05, 0.32)],
	"lw_muzzle_pop": [1.7, Vector2(0.35, 0.85), Vector2(0.03, 0.17)],
	"lw_muzzle_core_lance": [3.0, Vector2(0.35, 0.80), Vector2(0.02, 0.17)],
	"lw_muzzle_flash_gauss": [2.0, Vector2(0.35, 0.80), Vector2(0.05, 0.30)],
	"lw_muzzle_release_star": [3.0, Vector2(0.06, 0.30), Vector2(0.06, 0.26)],
}


static func _ignite_card(fx, m: ShaderMaterial, kind: String) -> void:
	if not fx.visual_pilot_c or not IGNITE.has(kind):
		return
	var row: Array = IGNITE[kind]
	m.set_shader_parameter("ignite", row[0])
	m.set_shader_parameter("ignite_band", row[1])
	m.set_shader_parameter("ignite_reach", row[2])


static func _weapon_burst_material(fx, kind: String) -> ShaderMaterial:
	var rel := "death/small/" + kind + "_"
	var code := _weapon_shader_code(fx)
	var m: ShaderMaterial
	if DEATH.route_texture(fx, rel + "color.png") != null:
		m = DEATH.route_material(fx, code, rel)
	else:
		m = fx.mat(code, 2, "#define COMPAT\n" if fx.compat else "")
		var textures: Dictionary = fx.dstate.get("death_atlases", {})
		for key in ["color", "flow", "thickness"]:
			var path: String = DEATH.atlas_path(kind, "small", key)
			if not textures.has(path):
				textures[path] = load(path)
			m.set_shader_parameter({"color": "atlas", "flow": "motion", "thickness": "thickness"}[key], textures[path])
		fx.dstate["death_atlases"] = textures
	DEATH._style_pic(m, null)
	m.set_shader_parameter("plasma", 1.0 if kind == "flash" else 0.0)
	m.set_shader_parameter("directional", 1.0 if kind == "vent" else 0.0)
	m.set_shader_parameter("vent", 1.0 if kind == "vent" else 0.0)
	m.set_shader_parameter("root_shift", card_shift(kind))
	m.set_shader_parameter("stretch_seat", VENT_SEAT if kind == "vent" else 0.0)
	_ignite_card(fx, m, kind)
	m.set_shader_parameter("atlas_rect", Vector4(0.0, 0.0, 1.0, 1.0) if m.has_meta("route") else DEATH.atlas_crop(kind))
	return m


static func _burst(fx, p: Vector3, axis: Vector3, T: float, size: float, kind: String, life: float, col: Color,
		strength := 3.0, px := 0.0, velocity := Vector3.ZERO, opacity := 1.0, aspect := 1.0, gun := true,
		book := true, seed_override := -1.0) -> void:
	var seed: float = seed_override if seed_override >= 0.0 else fx.rng.randf()
	var director = fx.get("director")
	var batch_fg: bool = director != null and not director.idle() and director._volleys.size() >= 4
	var can_batch_pos: bool = director != null and (director.batch_gas(p) or batch_fg)
	var is_flash: bool = kind == "flash" and strength >= fx.FLASH_I
	# issue 4171: a flash is booked and drawn on its own frame; cooling and venting gas can wait for a quiet one
	var queue: Callable = fx.later if is_flash else fx.later_soft
	queue.call(T, func l_burst() -> void:
		var power := strength
		var duration := life
		if not is_flash and fx.now >= T + life:
			return
		# Book the drawn envelope with bloom, at the camera the player has when the burst appears.
		var refused := false
		if is_flash:
			if book:
				refused = not fx.flash_at(p, T, size / BURST_PX_K, px / BURST_PX_K, life, gun)
			else:
				# issue 2194: a pulse kept out of the budget still softens under Reduce Flashing
				fx.flash_lift = false
				refused = fx.reduce_flashing
		if refused:
			power = FLASH_LIFT_POWER if fx.flash_lift else SOFT_FLASH_POWER
			duration = maxf(life, 1.2 if fx.flash_lift else 0.4)
		var eff_size: float = size * fx.unit
		var directional := 1.0 if kind == "vent" else 0.0
		var aspect_ok := aspect >= 1.0 if directional >= 1.0 else is_equal_approx(aspect, 1.0)
		var look_ok := kind != "vent" or String(fx.vent_look) != "today"
		if can_batch_pos and aspect_ok and look_ok:
			var soft_flash := (1.0 if fx.reduce_flashing else 0.0) if is_flash else 0.0
			var calm_i := SOFT_FLASH_POWER if is_flash else 0.0
			var batch = _burst_batch(fx, kind, calm_i, soft_flash)
			if batch != null:
				batch.emit(p, T, duration, eff_size, px, power, directional, axis, velocity, col, opacity, seed * TAU, aspect)
				return
		var node: MeshInstance3D = fx.picture("wburst|" + kind, func() -> ShaderMaterial: return _weapon_burst_material(fx, kind), "fx_weapon_" + kind)
		node.set_meta("fx_picture_kind", kind)
		node.extra_cull_margin = eff_size * 3.0 + velocity.length() * duration
		node.global_position = p
		node.set_meta("gas_root", p)
		# Dedicated wburst pool already binds _weapon_shader(fx), avoiding per-burst shader swaps.
		var mat := node.material_override as ShaderMaterial
		mat.set_shader_parameter("born", T)
		mat.set_shader_parameter("lifetime", duration)
		mat.set_shader_parameter("extent", eff_size)
		mat.set_shader_parameter("intensity", power)
		mat.set_shader_parameter("tear_normal", axis)
		mat.set_shader_parameter("velocity", velocity)
		mat.set_shader_parameter("calm_intensity", SOFT_FLASH_POWER if is_flash else 0.0)
		mat.set_shader_parameter("soft_flash", (1.0 if fx.reduce_flashing else 0.0) if is_flash else 0.0)
		mat.set_shader_parameter("weapon_tint", Vector3(col.r, col.g, col.b))
		mat.set_shader_parameter("opacity", opacity)
		mat.set_shader_parameter("aspect", aspect)
		mat.set_shader_parameter("vent_cone", 0.0 if String(fx.vent_look) == "today" else 1.0)
		mat.set_shader_parameter("spin", seed * TAU)
		mat.set_shader_parameter("min_pixels", px)
		mat.set_shader_parameter("root_shift", card_shift(kind))
		var gen := int(node.get_meta("pic_gen")) if node.has_meta("pic_gen") else 0
		fx.later_soft(fx.now + duration + 0.1, fx.free_picture.bind(weakref(node), gen))
	)


const WATLAS_DIR := "res://fx/atlases/weapons/"


# Issue 281 run 5: the weapon vent gas is now a baked Mantaflow flipbook (muzzle jet, impact burst), loaded and shaded
# like the ship-death atlases so it reads at the same quality bar instead of a pale puff. The bake renders in the same
# cell layout and channel names as the deaths, so the existing flow interpolation and thickness lighting apply unchanged.
static func _weapon_gas_material(fx, kind: String) -> ShaderMaterial:
	var rel := "weapons/" + kind + "/" + kind + "_"
	var code := _weapon_shader_code(fx)
	if DEATH.route_texture(fx, rel + "color.png") != null:
		var r: ShaderMaterial = DEATH.route_material(fx, code, rel)
		r.set_shader_parameter("plasma", 1.0)
		r.set_shader_parameter("hot", 1.0)
		r.set_shader_parameter("root_shift", card_shift(kind))
		_ignite_card(fx, r, kind)
		return r
	var m: ShaderMaterial = fx.mat(code, 2, "#define COMPAT\n" if fx.compat else "")
	var textures: Dictionary = fx.dstate.get("weapon_atlases", {})
	for key in ["color", "flow", "thickness"]:
		var path: String = WATLAS_DIR + kind + "/" + kind + "_" + key + ".png"
		if not textures.has(path):
			textures[path] = load(path)
		m.set_shader_parameter({"color": "atlas", "flow": "motion", "thickness": "thickness"}[key], textures[path])
	fx.dstate["weapon_atlases"] = textures
	m.set_shader_parameter("plasma", 1.0)
	m.set_shader_parameter("hot", 1.0)
	m.set_shader_parameter("root_shift", card_shift(kind))
	_ignite_card(fx, m, kind)
	return m


# Where a baked card's tile centre sits above its origin, as a share of the quad as drawn (issue 4183). Every path puts the
# picture's origin on the point it was asked for and hands this to the shader (root_shift in SH.DEATH_FLIPBOOK), which
# slides the card up its own drawn axis after every size step, so the root holds its pixel at any angle and zoom:
#   CARD_ROOT    a contact spray (lw_impact_*, the fracture star included) is baked with its root at (0, -0.55) of the 4
#                unit tile (tools/blender impact.py ORIGIN).
#   EMBER_ROOT   the muzzle embers start at (0, -0.62) of theirs (muzzle.py).
#   CARD_PUSH    the muzzle jet and the burst vent cone sit 0.42 of their size down the bore; that quad is drawn 1.45 wide.
#   none         everything baked about its middle: shield arcs, the wound glow, hoops, coils, the charge, the star's wake.
const CARD_ROOT := 0.55 / 4.0
const EMBER_ROOT := 0.62 / 4.0
const CARD_PUSH := 0.42 / 1.45
# How far back from the card's middle the damage_vent gas ever reaches, as a share of the card: row 0.0938 of its cell in
# frame 8, so 0.4063 (10 percent alpha, over the 15 frames that show; blending and flow keep it inside that). It must not be
# less, or a stretched vent draws over the ship (issue 4602). Much more and the plume leaves its hole.
const VENT_SEAT := 0.41


static func card_shift(kind: String) -> float:
	if kind == "muzzle" or kind == "vent":
		return CARD_PUSH
	if kind == "lw_muzzle_embers_macro":
		return EMBER_ROOT
	return CARD_ROOT if kind.begins_with("lw_impact_") and kind != "lw_impact_wound" else 0.0


# One baked weapon gas flipbook, drawn as a hot core (plasma path) with the full 16-frame life, weapon-tinted, oriented
# along `axis` when directional. `kind` is "muzzle" (forward cone) or "impact" (surface-normal burst).
# flash (issue 2436, Codex on PR 2461): -1 for plain gas; 0 or 1 for a booked flash piece, 1 drawing it with the slow
# soft rise and fall. A flash piece also carries the calm power, so Reduce Flashing turned on before it starts softens it.
static func _weapon_gas(fx, p: Vector3, axis: Vector3, T: float, size: float, kind: String, life: float, col: Color,
		strength := 1.0, velocity := Vector3.ZERO, opacity := 1.0, directional := 1.0, px := 0.0, src = null, flash := -1.0, beam := {}, tip_lift := -1.0) -> void:
	var seed: float = fx.rng.randf()
	# Issue 3063: plain gas flipbooks thin with the background (a booked flash piece always draws: it reads who fired).
	# After the seed, so a thinned piece leaves fx.rng's sequence as it was.
	var director = fx.get("director")
	if flash < 0.0 and director != null and not director.keep("flipbook", p):
		return
	# Issue 3063 / 4109: batch plain background flipbooks, plus foreground flipbooks during multi-volley fleet salvos,
	# as MultiMesh instances (fx_flipbook_batch.gd) while preserving single-volley test inspection and routed bakes.
	var batch_fg: bool = director != null and not director.idle() and director._volleys.size() >= 4
	var batched: bool = beam.is_empty() and flash < 0.0 and director != null and (director.batch_gas(p) or batch_fg)
	fx.record_spawn(src, p, true)
	var axial := 0.0 if beam.is_empty() else (p - Vector3(beam["from"])).dot(axis)
	# issue 4171: a flash piece lands on its frame; plain gas can wait for a quiet one
	var queue: Callable = fx.later if flash >= 0.0 else fx.later_soft
	queue.call(T, func l_wgas() -> void:
		if flash < 0.0 and fx.now >= T + life:
			return
		var batch = _flip_batch(fx, kind) if batched else null
		if batch != null:
			batch.emit(p, T, life, size * fx.unit, px, strength, directional, axis,
				velocity, col, opacity, seed * TAU)
			return
		var mi: MeshInstance3D = fx.picture("wgas|" + kind, func() -> ShaderMaterial: return _weapon_gas_material(fx, kind), "fx_weapon_" + kind)
		mi.extra_cull_margin = size * 3.0 + velocity.length() * life
		var m := mi.material_override as ShaderMaterial
		m.set_shader_parameter("born", T)
		m.set_shader_parameter("lifetime", life)
		m.set_shader_parameter("extent", size * fx.unit * (0.25 if m.has_meta("route") else 1.0))
		m.set_shader_parameter("intensity", strength)
		m.set_shader_parameter("directional", directional)
		m.set_shader_parameter("tear_normal", axis)
		m.set_shader_parameter("velocity", velocity)
		m.set_shader_parameter("min_pixels", px)
		if kind == "lw_muzzle_gather_lance":
			m.set_shader_parameter("beam_gather", not beam.is_empty())
			m.set_shader_parameter("needle_gather", beam.get("needle_gather", false))
		m.set_shader_parameter("weapon_tint", Vector3(col.r, col.g, col.b))
		m.set_shader_parameter("opacity", opacity)
		m.set_shader_parameter("spin", seed * TAU)
		# pooled: always reset, so a plain puff never inherits a flash piece's soft controls
		m.set_shader_parameter("soft_flash", maxf(flash, 0.0))
		m.set_shader_parameter("calm_intensity", SOFT_FLASH_POWER if flash >= 0.0 else 0.0)
		# a softened flash piece fades its coverage too, not only its colour (Codex on PR 2461, RULEBOOK 6.2)
		m.set_shader_parameter("fade_soft_opacity", flash >= 0.0)
		m.set_shader_parameter("root_shift", card_shift(kind))
		mi.global_position = p
		var gen := int(mi.get_meta("pic_gen")) if mi.has_meta("pic_gen") else 0
		if not beam.is_empty():
			beam["pictures"].append({"mi": mi, "gen": gen, "offset": axial, "tip_lift": tip_lift, "end": T + life})
		fx.later_soft(T + life + 0.1, fx.free_picture.bind(weakref(mi), gen))
	)


# Issue 3063 / 4109: this kind's MultiMesh flipbook batch, made once; null when it cannot batch (routed bake or mismatch).
static func _flip_batch(fx, kind: String):
	var batches = fx.get("flip_batches")
	if batches == null:
		return null
	if not batches.has(kind):
		var m := _weapon_gas_material(fx, kind)
		var routed := m.has_meta("route")
		var code := _weapon_shader_code(fx)
		batches[kind] = FLIPS.new(fx, kind, 256, code, null if routed else m)
	var b = batches[kind]
	return b if b.ok else null


static func _burst_batch_key(kind: String, calm_i: float, soft_flash: float) -> String:
	if calm_i > 0.0:
		return "wburst|" + kind + ("|soft" if soft_flash > 0.5 else "|flash")
	return "wburst|" + kind


# Issue 4109 (Wave 6A R2): MultiMesh FLIPS batch for eligible multi-volley _burst() calls, sharing the
# batched weapon flipbook shader while preserving per-kind burst atlas/plasma/vent/calm uniforms and ROUTE_BAKED fallback.
static func _burst_batch(fx, kind: String, calm_i := 0.0, soft_flash := 0.0):
	var batches = fx.get("flip_batches")
	if batches == null:
		return null
	var key := _burst_batch_key(kind, calm_i, soft_flash)
	if not batches.has(key):
		var m := _weapon_burst_material(fx, kind)
		var routed := m.has_meta("route")
		var batch_src: ShaderMaterial = null
		if not routed:
			batch_src = m.duplicate() as ShaderMaterial
			if batch_src != null:
				batch_src.set_shader_parameter("calm_intensity", calm_i)
				batch_src.set_shader_parameter("soft_flash", soft_flash)
				batch_src.set_shader_parameter("vent_cone", 1.0)
		var code := _weapon_shader_code(fx)
		batches[key] = FLIPS.new(fx, key, 256, code, batch_src, false)
	var b = batches[key]
	return b if b.ok else null


static func warm_burst_batches(fx, at: Vector3, T: float) -> void:
	if fx == null:
		return
	var director = fx.get("director")
	if director == null or not director.enabled:
		return
	var specs: Array = [["flash", SOFT_FLASH_POWER, 0.0], ["flash", 0.0, 0.0], ["vent", 0.0, 0.0], ["cool", 0.0, 0.0]]
	if bool(fx.reduce_flashing):
		specs.append(["flash", SOFT_FLASH_POWER, 1.0])
	for bspec in specs:
		var kind := String(bspec[0])
		var bb = _burst_batch(fx, kind, float(bspec[1]), float(bspec[2]))
		if bb != null:
			bb.emit(at, T, 0.5, 0.02 * fx.unit, 0.0, 0.01, 1.0 if kind == "vent" else 0.0, Vector3.UP, Vector3.ZERO, Color.WHITE, 0.01, 0.0)


# The review capture draws the pre-Cone-B look ("today") for its before stills. The game never sets this.
static func _old_look(fx) -> bool:
	return String(fx.vent_look) == "today"


# Issue 281 Cone B (Ryan's pick, R145): one place for every weapon vent puff (muzzle, hull hit, launch), so
# the look reads the same everywhere. The shipped look is a tight forward jet of hot gas and sparks along the barrel,
# so it never reads as a flat pale blob. "today" draws the pre-Cone-B baked gas cell and is only used to shoot the
# review's before stills.
# Run 4 (Ryan, Nov 9): the first cone still left a pale ball four times the old puff. Each step is now about a third of
# today's width at the barrel and thins to nothing down the barrel, with a shorter life and lower opacity, so the muzzle
# keeps a bright forward flash and a few sparks with almost no ball, and a hull hit is a tight jet on the surface normal.
# w is the weapon weight (1 light, 2 medium, 3 heavy), kept so the muzzle callers pass one shape.
static func _vent(fx, p: Vector3, axis: Vector3, T: float, size: float, life: float, col: Color, strength := 0.8,
		velocity := Vector3.ZERO, opacity := 0.55, aspect := 1.0, w := 2, src = null, hull_contact := false, with_sparks := true) -> void:
	fx.record_spawn(src, p, true)
	if String(fx.vent_look) == "today":
		_burst(fx, p, axis, T, size, "vent", life, col, strength, 0.0, velocity, opacity, aspect)
		return
	# Cone B: a narrow forward jet, widest at the barrel and thinning to nothing along it.
	var n := 4
	var reach := size * 0.95
	var stretch := 0.75   # the vent bake fills its cell, so three quarters of the old stretch throws the gas as far
	# The puffs drift along the jet, at the speed asked for. Drifting with a slanted shot or a deck tube's round slid their
	# roots sideways off the hole, and some cameras then saw the gas back over the hull.
	var drift := axis * velocity.length()
	for j in n:
		var u := float(j) / maxf(1.0, float(n - 1))
		var taper := 1.0 - u          # full at the barrel, nothing at the tip
		_burst(fx, p + axis * reach * u, axis, T + u * 0.02, size * (0.06 + 0.27 * taper), "vent",
			life * (0.45 + 0.20 * u), col, strength * (0.80 - 0.25 * u), 0.0, drift * (1.0 + 0.5 * u),
			opacity * (0.45 - 0.25 * u), (2.0 + u * 2.0) * stretch)
	if with_sparks:
		_impact_sparks(fx, p, axis, T + 0.02, size * 0.35, _spark_faction(src), 10, 18.0,
			fx.SparkRole.HULL if hull_contact else fx.SparkRole.WEAPON)


# Without a ship (for example a bench world-point impact), use the default faction palette.
static func _spark_faction(ship) -> String:
	return ship.faction if ship != null else FLOOK.FALLBACK


static func _spark_size(k: float) -> float:
	return clampf(sqrt(maxf(k, 0.0)), 0.7, 1.35)


static func _spark_count(fx, scale: float, count: int) -> int:
	if fx.quality == "low": return 0
	var n := maxi(1, roundi(count * scale))
	return n if fx.quality == "max" else maxi(3, n / 2)


static func _impact_sparks(fx, p: Vector3, axis: Vector3, T: float, k: float, faction: String,
		count := 10, speed := 14.0, role := 0) -> void:
	var scale := _spark_size(k)
	var amount := _spark_count(fx, scale, count)
	if amount == 0: return
	if role == fx.SparkRole.WEAPON:
		_gun_motes(fx, faction, p, axis, T, 1.5 * scale * clampf(speed / 14.0, 0.7, 1.2), 0.42 * scale, 0.75)
		for i in amount * 7:   # what the streaks here used to draw
			fx.rng.randf()
		return
	_substance_motes(fx, faction, p, axis, axis, T, k, amount, speed, "impact", 7)


# ---------------------------------------------------------------- fire

static func _sprite_bolt(fx, p: Vector3, t: float, life: float, col: Color, power: float,
		size: float, profile: int, vel: Vector3, px: float, contact_at := 0.0, wet_body := false) -> void:
	# Directional bolts use the velocity for roll. A negative spin bit selects the muted bio body.
	fx.spr(p, t, life, col, power, size, size, profile, vel, 0.0, -1.0 if wet_body else 0.0, 0.0, px, contact_at)


# Issue 5388 (Opus W6): pre-fire bore glow inside the gun's existing pre-fire wait (0 ms added turn time).
# Skipped on Low, rides the hull's damage root through fire_brace leans, books one rising charge light per mount
# (fx.gd caps shape 2 at 0.45 in Reduce Flashing), and leaves fx.rng.state untouched.
static func _gun_charge(fx, lk: String, from: Vector3, attach_from: Vector3, dv: Vector3, mn: Vector3,
		fire_at: float, ready_at: float, col: Color, ka: float, A, lit := true) -> void:
	if fx.quality == "low" or not LAYERS.on("muzzle"):
		return
	var spec: Dictionary = GUN_CHARGE.get(lk, {})
	if spec.is_empty():
		return
	var dur: float = minf(float(spec["lead"]), maxf(fire_at - ready_at, 0.0))
	if dur <= 0.001:
		return
	var start: float = fire_at - dur
	var dir: Vector3 = dv.normalized() if dv.length_squared() > 1e-6 else (mn.normalized() if mn.length_squared() > 1e-6 else Vector3.RIGHT)
	var base_col: Color = spec["col"]
	if base_col.a <= 0.0:
		base_col = col
	var tint: Color = base_col.lerp(Color.WHITE, float(spec["hot"]))
	var book = _mod(fx, "res://fx/layers/book.gd")
	var calm := 0.5 if fx.reduce_flashing else 1.0
	var sz: float = ka * float(spec["size"]) * book.size(fx)
	var keep: int = fx.rng.state
	if A != null and A.get("_dmg_root") != null:
		book.draw_attached(fx, "lw_muzzle_heat", A, attach_from, dir, start, sz, dur, tint,
			1.55 * calm, 1.0, 0.0, float(spec["px"]))
	else:
		book.draw(fx, "lw_muzzle_heat", from, dir, start, sz, dur, tint,
			1.55 * calm, Vector3.ZERO, 1.0, 0.0, float(spec["px"]), A)
	fx.rng.state = keep
	if lit:
		var out: Vector3 = (mn + dir * 0.4).normalized() if mn.length_squared() > 0.01 else dir
		fx.light(from + out * 0.45 * ka * fx.unit, start, dur, GUN_CHARGE_LIGHT_PEAK, base_col, 2, GUN_CHARGE_LIGHT_REACH)


# Issue 5388 (Opus W6): one heat-shimmer corridor along the first third of a class 3 gun's path for 0.35 s, once per volley.
static func _heavy_corridor(fx, lk: String, wid: String, w: int, from: Vector3, to: Vector3, fire_at: float, ka: float) -> void:
	var heavy: bool = w >= 3 or int(TODAY_CLASS.get(wid, 0)) >= 3
	if not heavy or fx.quality == "low" or fx.reduce_flashing or fx.reduce_motion or not LAYERS.on("muzzle"):
		return
	if lk not in ["macro", "plasma", "junk", "scatter", "spine"]:
		return
	var dv := to - from
	var dist := dv.length()
	if dist <= 1.0:
		return
	var dir := dv / dist
	var span := clampf(dist / 3.0, 4.0 * ka, 22.0 * ka)
	fx.dst(from + dir * (dist / 6.0), fire_at, CORRIDOR_LIFE, span * 0.85, span * 1.15, SH.DISTORT_BEAM, 0.18, dir)


# One muzzle kit. Actual cartridge blasts keep the approved gas. Light guns and
# smoke-free emitters share a counted core and a dimmer material-specific sheath.
static func _muzzle(fx, p: Vector3, dir: Vector3, t: float, col: Color, k: float, px: float,
		profile: int, src = null, heavy_gas := false, w := 2, mn := Vector3.ZERO, lit := true) -> void:
	if heavy_gas:
		_muzzle_blast(fx, p, dir, t, col, k, px, w, src)
		return
	var LY = LAYERS.mod("muzzle")   # issue 3130: layered muzzle coverage for light/energy/crystal weapons
	if LY != null:
		LY.light_muzzle(fx, p, dir, t, col, k, px, profile, src, w, mn, lit)
		return
	var organic := profile == MUZZLE_BIO
	var forward := profile == MUZZLE_BALLISTIC or organic
	var offset: Vector3 = dir * k * (0.28 if forward else 0.12) * fx.unit
	var lifetime := 0.23 if organic else 0.16
	var core_life := 0.12 if forward else 0.15
	fx.record_spawn(src, p, true)
	# issue 2194: keep the bright core, but a light gun's muzzle pulse must not spend the flash budget that the
	# impact and death cores need (autocannon and flak fired four to six pulses a volley against a cap of three)
	_burst(fx, p + dir * k * 0.10 * fx.unit, dir, t, 1.35 * k, "flash", core_life, col,
		2.5 if organic else 4.2, px, Vector3.ZERO, 1.0, 1.0, true, false)
	fx.spr(p + offset, t, lifetime, col, 1.15, 1.65 * k, 2.55 * k, profile,
		dir * (2.0 * k * fx.unit if forward else 0.0), 0.0, 0.0, 0.0, px)
	if lit and profile != MUZZLE_BALLISTIC:
		fx.light(p + offset, t, lifetime, 4.0 if organic else 5.5, col, 1, 0.0, false, false, 1.85 if organic else 1.95)


static func _muzzle_blast(fx, p: Vector3, dir: Vector3, t: float, col: Color, k: float, px := 24.0, w := 2, src = null) -> void:
	var LY = LAYERS.mod("muzzle")   # issue 2436: the muzzle layer (off by default)
	if LY != null:
		LY.blast(fx, p, dir, t, col, k, px, w, src)
		return
	# Run 5: a compact hot core at the muzzle plus the baked muzzle jet (a forward cone that cools and thins). The shell
	# tracer carries the bright streak, so the flash only lights the barrel mouth and stays inside the gun mount.
	var core := 4.0 if _old_look(fx) else 1.65
	var core_life := 0.20
	var core_at := 0.6 if _old_look(fx) else 0.14
	var core_power := 5.0 if _old_look(fx) else 5.5
	_burst(fx, p + dir * core_at * k, dir, t, core * k, "flash", core_life, col.lerp(Color.WHITE, 0.22), core_power, px)
	if _old_look(fx):
		_vent(fx, p + dir * k, dir, t + 0.025, 3.6 * k, 0.35, col, 0.8, dir * 4.0 * k, 0.55, 1.0, w, src)
	else:
		var dry_muzzle: bool = SUBSTANCE.of(_spark_faction(src))["dry_muzzle"]
		var director = fx.get("director")
		if dry_muzzle or fx.quality == "low":
			fx.record_spawn(src, p, true)
		elif director != null and director.batch_gas(p):
			# Background director shots batch into the shared MultiMesh muzzle flipbook (1 draw, no overlap).
			_weapon_gas(fx, p + dir * 0.14 * k, dir, t + 0.02, 1.65 * k * WEAPON_GAS_SCALE, "muzzle", 0.26, col, 1.5, dir * 2.0 * k, 0.8, 1.0, 0.0, src)
		else:
			# Match _weapon_gas's 1 seed draw so fx.rng stays identical whether director batches background muzzles or not.
			fx.rng.randf()
			fx.record_spawn(src, p, true)
			COMBAT_VFX.heavy_muzzle(fx, p, dir, t, col, k, w, src)
	_impact_sparks(fx, p, dir, t, k, _spark_faction(src), 4, 9.0, fx.SparkRole.WEAPON)


# Issue 1379 launch (Ryan, Nov 21: "the torpedo just seems to shoot straight up super fast and it doesn't really seem like
# it comes from the ship but more appears out of thin air"). A round leaves its tube the way a ship would fire it:
#   1. the hatch: a small cold gas puff and a faint flash at the mount, the round already sitting in the mouth;
#   2. the push out: it slides clear along the tube, slowing, drive dark (LAUNCH_EJECT s; rockets kick out quicker);
#   3. ignition at tf (the old release time, so impact times and the battle's timing do not move): a flash at the nozzle,
#      the drive lights and the wake starts;
#   4. the turn: the flight leaves along the tube's own line and bends onto the target with only a low lift, never a
#      climb. A deck tube that points up is tipped toward the target so the round does not stand on its tail.
const LAUNCH_EJECT := {"torp": 0.7, "rockets": 0.14, "star": 0.22}   # torp: a long slow slide so it plainly leaves the hull (Ryan, Nov 21)
const LAUNCH_MAX_RISE := 0.34   # issue 1713: sine of the steepest slide out of a deck tube (about 20 degrees)
const LAUNCH_PUSH := {"torp": 3.5, "rockets": 1.4, "star": 1.6}   # push-out length, in round lengths (pk)
# Ryan, Nov 21 ("the size of the torpedoes looks odd ... too large"): the round itself is drawn smaller than its old size
# against the ships. Its trail, flashes and shoot-down follow the smaller body; the push-out distance does not shrink.
const ROUND_SIZE := {"torp": 0.5, "rockets": 0.7, "star": 1.0}
const TORP_PULSE_CAP := 1.12


static func _launch_dir(mn: Vector3, from: Vector3, to: Vector3) -> Vector3:
	var flat := to - from
	flat.y = 0.0
	flat = flat.normalized() if flat.length() > 1e-4 else Vector3.RIGHT
	var d := mn.normalized() if mn.length() > 1e-4 else flat
	if d.dot(flat) < 0.0:
		d = (d - flat * d.dot(flat) * 1.2).normalized()   # never back toward the firing ship's own far side
	if d.y > 0.55:
		d = (d + flat * 1.1).normalized()                  # a deck tube: tipped toward the target
	if d.y > LAUNCH_MAX_RISE:   # issue 1713: a deck tube slides out low, about 20 degrees up at most, never a climb
		var h := Vector3(d.x, 0.0, d.z)
		h = h.normalized() if h.length() > 1e-4 else flat
		d = (h * sqrt(1.0 - LAUNCH_MAX_RISE * LAUNCH_MAX_RISE) + Vector3.UP * LAUNCH_MAX_RISE).normalized()
	return d


static func _launch(fx, lk: String, from: Vector3, mn: Vector3, to: Vector3, tf: float, ti: float, col: Color, fac: Dictionary, k: float, i: int, intercept: bool, src = null, rhythm: RandomNumberGenerator = null, spread := 1.0, faction := "", pd_ship := "", pd_cue := false, contact := false, vsize := 1.0, target = null, aim := {}, launch_seat := Vector3.INF) -> float:
	var eng: Color = fac["engine"]
	var ej: float = float(LAUNCH_EJECT.get(lk, 0.2))
	var tl := tf - ej   # the hatch opens (the vent delay before tf, 0.75 s for torpedoes and 0.45 s for the rest, is longer than the slide, so this stays after the order)
	# Keep the actual seat before the muzzle flash's lift, including cached fallback seats.
	var mouth := {}
	var rack_radius := 0.0
	var rack_axis := mn.normalized()
	if src != null:
		var frame := _contact_frame(src)
		var lp := launch_seat if launch_seat.is_finite() else frame.affine_inverse() * from
		var ln := (frame.basis.transposed() * mn).normalized()
		for gun: Dictionary in src.hull.points.get("gun", []):
			if (gun.p as Vector3).distance_squared_to(lp) < 0.0001:
				# A recessed bow tube ejects along its barrel (local -Z), not the
				# hard point's up axis. Keep it in ship space for the live hatch pose.
				if lk == "torp" and gun.get("ex", {}).get("launch_along_bore", false):
					ln = gun["f"]
					mn = (frame.basis * ln).normalized()
				elif lk == "rockets" and str(gun.get("weapon", "")) == "htorp":
					rack_radius = float(gun.get("r", 0.0))
					rack_axis = (frame.basis * (gun["f"] as Vector3)).normalized()
				break
		mouth = {"lp": lp, "ln": ln}
		_set_surface_contact_frame(mouth, frame)
	var ed := _launch_dir(mn, from, to)
	# The hatch and each round sample the same local mouth on their own frame.
	fx.later(tl, func l_hatch() -> void:
		_refresh_surface_contact(src, mouth)
		var p: Vector3 = mouth.get("p", from)
		var n: Vector3 = mouth.get("n", mn)
		var d := _launch_dir(n, p, to)
		if LAYERS.mod("muzzle") != null:
			LAYERS.mod("muzzle").hatch(fx, lk, p, n, d, tl, k, faction, src)
		else:
			if lk != "torp" or _torp_hatch_fx(fx, p, n, d, tl, k, faction, src).a <= 0.0:
				_vent(fx, p + n * 0.3 * k, n, tl, 2.0 * k, 0.5, Color(0.55, 0.56, 0.58), 0.5, d * 2.0 * k, 0.45, 1.0, 1, src)
				_burst(fx, p, n, tl, 0.6 * k, "flash", 0.08, Color(0.85, 0.9, 1.0), 1.4, 6.0))
	var n: int = 4 if lk == "rockets" else 1
	if rhythm == null:
		rhythm = _volley_rng(fx)
	var burst := _volley_pattern(rhythm, n)
	var last := ti
	if contact:
		last += float(burst.back()["phase"]) * 0.03
	var dist := from.distance_to(to)
	var trail_layer = LAYERS.mod("trail")
	# Issue 4197: every faction's torpedo burns the authored wpn_trail_exhaust_plume wake, tinted by its own engine colour
	# (violet Eclipse, blue-white Directorate, bile Chorus), instead of the code-drawn trail ribbon of issue 1988. On Low,
	# where the combat cards are not loaded, every faction alike leaves the baked cool puffs at the Low cadence, never a ribbon.
	var wake: String = trail_layer.kind_for(lk) if trail_layer != null else ""
	for j in n:
		var shot: Dictionary = burst[j]
		var t0 = tf + float(shot["phase"]) * 0.07
		var pulse := float(shot["size"])
		var pk := k * pulse
		var round_size := float(ROUND_SIZE.get(lk, 1.0))
		var rk := pk * round_size
		# R504: cap the drawn torpedo for the small tubes. k already carries the volley's variation size (vsize, _shot), so the
		# cap applies to the product of both sizes, the final drawn scale (Codex sol and Artoo on PRs 2446 and 2489). Torpedoes
		# only; rockets, star rounds, the launch travel (pk) and the hit and sound weights stay as they are.
		# The capped scale also drives the torpedo's ignition, exhaust trail and shoot-down effects (p["k"]), so an
		# accented torpedo never trails an uncapped wake behind a capped body (Neon on PR 2489).
		var body_scale: float = rk
		var drawn_pulse := vsize * pulse
		if lk == "torp":
			var vs := maxf(vsize, 0.001)
			drawn_pulse = minf(vs * pulse, TORP_PULSE_CAP)
			body_scale = (k / vs) * drawn_pulse * round_size
		# rockets leave a rack: each one from its own cell, a little apart
		var cell: Vector3 = fx.rdir() * (0.35 * k if lk == "rockets" else 0.0)
		# Spread lies in the plane of the real opening, never on a neighbouring plate.
		cell = cell.slide(rack_axis).limit_length(rack_radius * 0.85)
		var l0: Vector3 = from + cell
		var e0: Vector3 = l0 + ed * float(LAUNCH_PUSH.get(lk, 1.6)) * pk * fx.unit
		var lead := clampf(dist * 0.32, 3.0 * k, 14.0 * k)
		# Issue 1713 (Ryan, Nov 22: "torpedoes all seem to go up and then down ... I'd think we'd keep it flat"): the middle
		# point sits on the straight line from ignition to the target, with sideways scatter only, so the round levels off
		# at ignition and flies flat instead of carrying the tube's climb a third of the way and diving.
		var side: Vector3 = fx.rdir() * (3.0 if lk == "rockets" else 1.0) * k * spread
		side.y = 0.0
		var reach := maxf(e0.distance_to(to), 0.001)
		# Issue 3112: the flight leaves along the tube's own heading (level), so the round does not snap round at
		# ignition, and bends onto the target. The control point sits at most halfway, so the drive never slows
		# toward the end of a short shot. Its height stays on the straight slope to the target (flat, 1713).
		var span := minf(lead, 0.5 * reach)
		var heading := Vector3(ed.x, 0.0, ed.z)
		if heading.length() < 1e-4:
			heading = Vector3(to.x - e0.x, 0.0, to.z - e0.z)
		heading = heading.normalized() if heading.length() > 1e-4 else Vector3.RIGHT
		var mid := e0 + heading * span + side
		mid.y = lerpf(e0.y, to.y, span / reach)
		var scatter: Vector3 = fx.rdir() * 0.6 * rk if lk == "rockets" else Vector3.ZERO
		var end := to if contact or bool(aim.get("burst", false)) else to + scatter
		var stop: float = last if contact else ti + float(shot["phase"]) * 0.03
		# Issue 1988 (R372): Eclipse torpedoes stay strictly violet with zero orange style-3 sparkle while preserving
		# _kit_trail_start's direct trail_style contract for trail_kit_isolation_check.
		var trail_fac := fac
		if faction == "eclipse" and lk == "torp":
			trail_fac = fac.duplicate()
			trail_fac["trail"] = 0
		var p = {"lk": lk, "t0": t0, "t1": stop, "a": e0, "b": mid, "c": end, "col": col, "eng": eng * float(shot["power"]), "k": body_scale, "k_raw": rk,
			"seed": fx.rng.randf(), "last": t0, "mesh": _projectile_body(fx, lk, body_scale, eng * float(shot["power"]), faction), "dead_at": INF,
			"l0": l0, "lt": t0 - ej, "ed": ed, "fac": trail_fac, "faction": faction, "force": noted_force(fx)}
		if not mouth.is_empty():
			var frame: Transform3D = mouth["surface_frame"]
			p["mouth"] = mouth
			p["launch_ship"] = src
			p["launch_cell"] = frame.basis.inverse() * cell
			p["launch_push"] = e0.distance_to(l0)
		if contact and aim.has("surface_frame"):
			p["aim_ship"] = target
			p["aim_contact"] = aim
			p["booked_end"] = end
			p["booked_mid"] = mid
		var node: Node3D = p["mesh"]
		if not wake.is_empty() or node.has_meta("baked_body"):
			p["layer_pulse"] = drawn_pulse
			if not wake.is_empty():
				p["baked_wake"] = wake
			if node.has_meta("baked_body"):
				LAYERS.mod("body").arm_star(fx, p, node)
				var core: MeshInstance3D = node.get_meta("baked_body")[0]
				var extent: float = (core.material_override as ShaderMaterial).get_shader_parameter("extent")
				# Match the etched core's footprint and use the same physical nose for contact on every pool reuse.
				var width := 0.30 if core.mesh is SphereMesh else 0.78
				core.scale = Vector3(0.45, width, width) * (extent / maxf(node.scale.x, 0.0001))
				node.set_meta("solid_bounds", core.transform * core.get_aabb())
			if node.has_meta("baked_star_tail"):
				trail_layer.arm_star(fx, p, node)
		if contact:
			var axis := (to - mid).normalized()
			p["axis"] = axis if axis.length_squared() > 0.5 else (to - from).normalized()
			if j == 0 and aim.has("surface_frame"):
				aim["arrival_dir"] = p["axis"]
		_ordnance_layers(node, false)
		if intercept:
			p["dead_at"] = lerpf(t0, float(p["t1"]), 0.62)
			_pd_fire(fx, p, fx.ship(pd_ship) if pd_ship != "" else null, pd_cue and j == 0)
		if j == 0 and TRANSIT_LOOKS.has(lk):   # a rack of rockets flies close together: one light for all four
			p["lead_round"] = true
			var look := _transit_size(fx, TRANSIT_LOOKS.get(lk))
			fx.transit_shot(p, look[0], col, look[1], weapon_light_specular(lk, lk != "rockets"))
		var list: Array = fx.dstate.get("proj", [])
		list.append(p)
		fx.dstate["proj"] = list
		last = maxf(last, float(p["t1"]))
	return last


# Issue 3112 (Ryan, Dec 6: "rockets/torpedoes seem to jump out of the ship, stop and then accerlate, it doesnt look
# smooth"). The push out used to ease out (fastest at the mouth, zero speed at ignition) and the flight eased in from zero
# again, so the round popped out, stopped and only then took off. Now one speed curve runs from the mouth to the target:
# the round leaves the mouth from rest, gathers speed along the tube (u^slide_pow), reaches ignition at exactly the speed
# the flight starts with (C1, no zero-speed frame), and the drive keeps accelerating it. The hatch, ignition and impact
# times do not move. LAUNCH_HANDOFF caps the hand-off speed to a share of the flight's opening pace so the lit drive
# still visibly pulls away.
const LAUNCH_HANDOFF := 0.8


# The shared launch speed curve, fixed once per round at its first launch frame (after the live mouth refresh) so the
# body, its exhaust samples, the shoot-down point and the tumble all read the same travel progress. A call before the
# refresh (point defence booking its streaks at the order) gets a prediction that is not kept (Artoo on PR 3135).
static func _launch_curve(p: Dictionary) -> Dictionary:
	if p.has("launch_curve"):
		return p["launch_curve"]
	var curve := {"slide_pow": 2.0, "s0": 0.0}
	if p.has("lt"):
		var ts := maxf(float(p["t0"]) - float(p["lt"]), 0.001)
		var tf := maxf(float(p["t1"]) - float(p["t0"]), 0.001)
		var push := (p["a"] as Vector3).distance_to(p["l0"])
		var open := _arc_length(p) / tf   # the flight's mean world speed
		if push > 1e-5 and open > 1e-5:
			var exit_speed := minf(2.0 * push / ts, LAUNCH_HANDOFF * open)   # a steady push (u^2) unless that outruns the drive
			curve["slide_pow"] = clampf(exit_speed * ts / push, 1.0, 2.0)
			curve["s0"] = clampf(float(curve["slide_pow"]) * push / ts / open, 0.0, 1.0)
	if not p.has("mouth"):
		p["launch_curve"] = curve
	return curve


# Flight progress along the bezier for a launched round: the old boost ease, lifted so it starts at the hand-off speed,
# taken along the path's own length (a bend or a short shot no longer slows the round where the bezier bunches up).
static func _flight_e(p: Dictionary, u: float) -> float:
	if u >= 1.0:
		return 1.0
	if not p.has("lt"):
		return _ease(u)
	var s0: float = _launch_curve(p)["s0"]
	return _arc_e(p, s0 * u + (1.0 - s0) * _ease(u))


const ARC_STEPS := 24


static func _arc_length(p: Dictionary) -> float:
	var total := 0.0
	var prev: Vector3 = p["a"]
	for i in range(1, ARC_STEPS + 1):
		var at := _bez(p["a"], p["b"], p["c"], float(i) / ARC_STEPS)
		total += prev.distance_to(at)
		prev = at
	return total


# The bezier parameter at a share f of the path's length (the path is re-read each call: a homing round's end moves).
static func _arc_e(p: Dictionary, f: float) -> float:
	if f <= 0.0:
		return 0.0
	if f >= 1.0:
		return 1.0
	var lengths := PackedFloat32Array([0.0])
	var prev: Vector3 = p["a"]
	for i in range(1, ARC_STEPS + 1):
		var at := _bez(p["a"], p["b"], p["c"], float(i) / ARC_STEPS)
		lengths.append(lengths[i - 1] + prev.distance_to(at))
		prev = at
	var want := f * lengths[ARC_STEPS]
	if lengths[ARC_STEPS] < 1e-6:
		return f
	for i in range(1, ARC_STEPS + 1):
		if lengths[i] >= want:
			var seg := maxf(lengths[i] - lengths[i - 1], 1e-9)
			return (float(i - 1) + (want - lengths[i - 1]) / seg) / ARC_STEPS
	return 1.0


# The push out (launch steps 1 and 2): the round slides from the tube mouth to its ignition point, gathering speed,
# drive dark (issue 3112: no longer slowing to a stop before the drive lights).
static func _launch_step(fx, p: Dictionary, now: float) -> void:
	var node = p["mesh"]
	if not is_instance_valid(node):
		return
	var n3 := node as Node3D
	var u := clampf((now - float(p["lt"])) / maxf(float(p["t0"]) - float(p["lt"]), 0.001), 0.0, 1.0)
	var e := pow(u, float(_launch_curve(p)["slide_pow"]))
	var d: Vector3 = p["ed"]
	var pos: Vector3 = (p["l0"] as Vector3).lerp(p["a"], e)
	var z := d.cross(Vector3.UP if absf(d.y) < 0.95 else Vector3.FORWARD).normalized()
	var pose := Basis(d, z.cross(d).normalized(), z).scaled(n3.scale)
	pos = _projectile_contact_pos(p, pos, pose)
	n3.global_transform = Transform3D(pose, pos)
	if n3.has_meta("baked_body"): _flight_plane(p, n3)
	n3.visible = true
	p["pos"] = pos


# Issue 1988: shared faction torpedo hatch puff/flash used by both stock and layered muzzle paths.
# Returns the faction tint for hull hatch spill (Color.TRANSPARENT for combustion or non-matching factions).
static func _torp_hatch_fx(fx, p: Vector3, n: Vector3, d: Vector3, tl: float, k: float, faction: String, src) -> Color:
	if faction == "chorus":
		fx.record_spawn(src, p, true)
		_burst(fx, p + n * 0.3 * k, n, tl, 1.9 * k, "cool", 0.45, Color(0.62, 0.84, 0.18), 0.5, 0.0, d * 2.0 * k, 0.45)
		_burst(fx, p, n, tl, 0.6 * k, "flash", 0.08, Color(0.70, 0.86, 0.20), 1.4, 6.0)
		return Color(0.66, 0.88, 0.18)
	if faction == "eclipse":
		_vent(fx, p + n * 0.3 * k, n, tl, 1.8 * k, 0.42, Color(0.32, 0.16, 0.56), 0.5, d * 2.0 * k, 0.45, 1.0, 1, src, false, false)
		_burst(fx, p, n, tl, 0.6 * k, "flash", 0.08, Color(0.72, 0.50, 1.0), 1.4, 6.0)
		return Color(0.68, 0.44, 1.0)
	if faction == "meridian":
		_vent(fx, p + n * 0.3 * k, n, tl, 1.9 * k, 0.45, Color(0.55, 0.78, 1.0), 0.5, d * 2.0 * k, 0.45, 1.0, 1, src, false, false)
		_burst(fx, p, n, tl, 0.6 * k, "flash", 0.08, Color(0.78, 0.92, 1.0), 1.4, 6.0)
		return Color(0.68, 0.88, 1.0)
	return Color.TRANSPARENT


# Issue 1988: shared faction torpedo ignition cloud used by both stock and layered muzzle paths.
# Returns true when a non-combustion faction torpedo handled its own ignition (zero wpn_trail_exhaust_plume).
static func _torp_ignite_fx(fx, nozzle: Vector3, d: Vector3, t0: float, k: float, faction: String) -> bool:
	if faction == "chorus":
		_burst(fx, nozzle - d * 0.4 * k, -d, t0 + 0.02, 1.5 * k, "cool", 0.40, Color(0.66, 0.92, 0.16), 0.55, 0.0, -d * 3.0 * k, 0.38)
		return true
	if faction == "eclipse":
		_burst(fx, nozzle - d * 0.4 * k, -d, t0 + 0.02, 1.3 * k, "cool", 0.38, Color(0.38, 0.18, 0.68), 0.55, 0.0, -d * 3.0 * k, 0.35)
		return true
	if faction == "meridian":
		_burst(fx, nozzle - d * 0.4 * k, -d, t0 + 0.02, 1.3 * k, "cool", 0.38, Color(0.48, 0.76, 1.0), 0.55, 0.0, -d * 3.0 * k, 0.35)
		return true
	return false


# Ignition (launch step 3): a short hot flash at the nozzle, then the drive and the wake take over.
static func _ignite(fx, p: Dictionary, fac_engine: Color) -> void:
	var LY = LAYERS.mod("muzzle")
	var stop := _drive_end(p)
	if fx.now < stop: _ordnance_layers(p["mesh"], true)
	# A skipped flight still spends the nozzle, cool puff, pop and ring draws in the original order.
	if maxf(fx.now, float(p["t0"]) + 0.02) >= stop:
		var faction := String(p.get("faction", ""))
		var cool: bool = p["lk"] == "torp" and faction in ["chorus", "eclipse", "meridian"]
		var draws := 2 if LY == null else 1 + int(cool)
		if LY != null and p["lk"] != "star" and fx.quality != "low":
			draws += 1 + int(cool or SUBSTANCE.of(faction)["dry_muzzle"] or not fx.reduce_flashing)
		_card_spend(fx, fx.rng.state, draws)
		return
	var d: Vector3 = p["ed"]
	var k: float = p["k"]
	var nozzle: Vector3 = (p["a"] as Vector3) - d * 1.2 * k * fx.unit * (0.55 if String(p["lk"]) == "rockets" else 1.0)
	if LY != null:
		LY.ignite(fx, p, fac_engine)
		return
	_burst(fx, nozzle, -d, float(p["t0"]), 1.1 * k, "flash", 0.10, fac_engine, 2.4, 8.0)
	var lk_ig := String(p["lk"])
	var pfac := String(p.get("faction", ""))
	if lk_ig != "torp" or not _torp_ignite_fx(fx, nozzle, d, float(p["t0"]), k, pfac):
		_burst(fx, nozzle - d * 0.4 * k, -d, float(p["t0"]) + 0.02, 1.4 * k, "cool", 0.45, Color(0.4, 0.4, 0.42), 0.5, 0.0, -d * 3.0 * k, 0.35)
		if lk_ig in ["torp", "rockets"]:
			COMBAT_VFX.trail_exhaust(fx, nozzle, -d, float(p["t0"]) + 0.01, k, fac_engine, lk_ig, true)


static func _drive_end(p: Dictionary) -> float:
	return minf(float(p["t1"]), float(p.get("dead_at", INF)))


static func _set_throttle(node: Node3D, power: float, plane := Vector4.ZERO) -> void:
	(node.get_meta("motor", null) as ShaderMaterial).set_shader_parameter("throttle", power)
	if node.has_meta("baked_star_tail"):
		var mat: ShaderMaterial = node.get_meta("baked_star_tail").material_override
		mat.set_shader_parameter("flight_plane", plane)
		mat.set_shader_parameter("pic_shape", Vector2(lerpf(0.32, 0.85, power), 0.85 * power))
		mat.set_shader_parameter("opacity", 0.80 * power)


static func _flight_plane(p: Dictionary, node: Node3D) -> Vector4:
	var axis: Vector3 = p.get("axis", Vector3.ZERO)
	var plane := Vector4(axis.x, axis.y, axis.z, axis.dot(p["c"]))
	if node.has_meta("baked_body"):
		for piece: MeshInstance3D in node.get_meta("baked_body"):
			(piece.material_override as ShaderMaterial).set_shader_parameter("flight_plane", plane)
	return plane


static func _drive_step(fx, p: Dictionary, node: Node3D, dir: Vector3) -> void:
	var age: float = fx.now - float(p["t0"])
	var power := smoothstep(0.0, 0.06, age) * smoothstep(0.0, 0.08, _drive_end(p) - fx.now)
	var plane := _flight_plane(p, node)
	_set_throttle(node, power, plane)
	var plume := node.get_meta("drive_plume", null) as MeshInstance3D
	if plume == null or node.has_meta("baked_star_tail"): return
	var mat := plume.material_override as ShaderMaterial
	mat.set_shader_parameter("tear_normal", -dir)
	mat.set_shader_parameter("flight_plane", plane)
	if p["lk"] != "star":
		var beat := 1.0 if fx.reduce_motion or fx.reduce_flashing else 1.0 + 0.06 * sin(TAU * (age * 3.0 + float(p["seed"])))
		mat.set_shader_parameter("extent", node.scale.x * power)
		mat.set_shader_parameter("aspect", 2.1 * beat)


static func _ordnance_layers(node, enabled: bool) -> void:
	if not is_instance_valid(node):
		return
	if not enabled and node.has_meta("motor"): _set_throttle(node, 0.0)
	_kit_nozzle_dark(node, not enabled)
	for name in ["exhaust", "corona"]:
		var layer := (node as Node3D).get_node_or_null(name) as MeshInstance3D
		if layer != null:
			layer.visible = enabled and not node.has_meta("baked_star_tail" if name == "exhaust" else "baked_body")
	if node.has_meta("baked_body"):
		# The core is the solid-looking round. Its halo stays dark until ignition and goes out at interception.
		node.get_meta("baked_body")[1].visible = enabled
	if node.has_meta("baked_star_tail"):
		node.get_meta("baked_star_tail").visible = enabled


# Compact, lit casings with a closed nose, a recessed motor and rear fins.
# The casing has no emission: the drive is bright, the body remains readable.
const DRIVE := """
shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;
global uniform float scene_t;
global uniform float fx_gain;
global uniform float fx_calm;
uniform vec3 tint = vec3(0.95, 0.55, 0.2);
uniform vec3 core_tint = vec3(0.94, 0.87, 0.72);
uniform float extent = 1.0;
uniform float seed = 0.0;
uniform float throttle = 1.0;
void vertex() {
	vec3 centre = (VIEW_MATRIX * MODEL_MATRIX[3]).xyz;
	float size = extent * length(MODEL_MATRIX[0].xyz);
	// Motor core plus sheath stay resolved on small rockets at battle range (1080-line pixels, issue 1211: the same at 4K).
	float pixel = 2.0 * max(-centre.z, 0.01) / (max(abs(PROJECTION_MATRIX[1][1]), 0.0001) * 1080.0);
	size = max(size, pixel * 12.0);
	POSITION = PROJECTION_MATRIX * vec4(centre + vec3(VERTEX.xy * size, 0.0), 1.0);
}
void fragment() {
	float r = length(UV * 2.0 - 1.0);
	float pulse = 0.86 + (0.10 * sin(scene_t * 23.0 + seed) + 0.04 * sin(scene_t * 37.0 + seed)) * (1.0 - fx_calm);
	float core = exp(-r * r * 14.0);
	float halo = exp(-r * r * 3.0) * (1.0 - smoothstep(0.65, 1.0, r));
	ALBEDO = (mix(tint, core_tint, 0.75) * core * 3.0 + tint * halo * 1.4) * pulse * throttle * fx_gain;
}
"""

const STAR_BODY := """
shader_type spatial;
render_mode unshaded, fog_disabled;
global uniform float scene_t;
global uniform float fx_gain;
uniform vec3 tint = vec3(1.0);
void fragment() {
	float lobes = 0.7 + 0.15 * sin(UV.x * 18.0 + scene_t * 2.0) * sin(UV.y * 12.0 - scene_t * 3.0);
	float face = smoothstep(0.0, 0.9, max(dot(NORMAL, VIEW), 0.0));
	ALBEDO = mix(tint * 0.55, vec3(1.0), face * lobes) * 2.2 * fx_gain;
}
"""

static func _casing(fx, rocket: bool) -> ArrayMesh:
	var key := "weapon_rocket_casing" if rocket else "weapon_torp_casing"
	if fx.dstate.has(key): return fx.dstate[key]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var profile := [[-1.15, 0.12], [-1.02, 0.24], [-0.75, 0.29], [0.38, 0.29], [0.70, 0.21], [1.12, 0.025], [1.15, 0.0]]
	var segments := 8
	for j in profile.size() - 1:
		for i in segments:
			var a := TAU * i / segments
			var b := TAU * (i + 1) / segments
			var x: float = profile[j][0]; var r: float = profile[j][1]
			var y: float = profile[j+1][0]; var t: float = profile[j+1][1]
			var panel := Color(0.19, 0.16, 0.15) if rocket else Color(0.14, 0.13, 0.12)
			if j == 0: panel = Color(0.08, 0.065, 0.10)
			elif j == 2 and i % 3 == 0: panel = Color(0.30, 0.19, 0.13) if rocket else Color(0.34, 0.29, 0.21)
			st.set_color(panel)
			for v in [Vector3(x,cos(a)*r,sin(a)*r),Vector3(y,cos(b)*t,sin(b)*t),Vector3(y,cos(a)*t,sin(a)*t),
				Vector3(x,cos(a)*r,sin(a)*r),Vector3(x,cos(b)*r,sin(b)*r),Vector3(y,cos(b)*t,sin(b)*t)]: st.add_vertex(v)
	for i in 4:
		var radial := Vector3(0, cos(i * PI / 2), sin(i * PI / 2))
		st.set_color(Color(0.20, 0.17, 0.16) if rocket else Color(0.40, 0.36, 0.29))
		for v in [Vector3(-0.95,0,0)+radial*0.23, Vector3(-0.90,0,0)+radial*0.63, Vector3(-0.20,0,0)+radial*0.23]:
			st.add_vertex(v)
	st.generate_normals()
	var mesh := st.commit()
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.metallic = 0.45; mat.roughness = 0.72
	mesh.surface_set_material(0, mat)
	fx.dstate[key] = mesh
	return mesh


# R362 (docs/playbooks/ships.md section 9): a torpedo or rocket is a solid object beside the ships, so it is built from its
# faction's part kit (tools/blender/build_sheets/munitions/munitions.py writes fx/munition_bodies/<faction>_<look>.glb, the same
# frame and length as the code casing: +X the nose, x -1.15 to 1.15) and takes the hull finish (LOOK.hull: the faction's
# brightness band, the material rim and the "look_hull" mark the rim light reads). A faction with no body file keeps the
# code casing. Loaded once per body and faction; every shot shares the finished meshes.
const MUNITIONS_DIR := "res://fx/munition_bodies/"


# R590: a munition body file is named by the faction's old stem ("voidsworn_torp.glb"); a game id or a stem both find it.
static func munition_path(faction: String, lk: String) -> String:
	return MUNITIONS_DIR + "%s_%s.glb" % [FactionIds.stem(faction), lk]


# The loaded body's slot in fx.dstate, named like its file so a game id and a stem share one load.
static func munition_key(faction: String, lk: String) -> String:
	return "munition_%s_%s" % [FactionIds.stem(faction), lk]


static func _kit_body(fx, lk: String, faction: String) -> Node3D:
	if faction.is_empty() or lk == "star" or _old_casing:   # the code casing, for before shots
		return null
	var key := munition_key(faction, lk)
	if not fx.dstate.has(key):
		fx.dstate[key] = _load_munition(munition_path(faction, lk), faction)
	return _build_munition(fx.dstate[key])


# Kits share meshes and finishes. Their nodes belong to the battle FX, never to a static or unattached template.
static func _build_munition(parts) -> Node3D:
	if not parts is Array or (parts as Array).is_empty():
		return null
	var root := Node3D.new()
	root.name = "kit_body"
	var nozzles: Array = []
	for part in parts:
		var mi := MeshInstance3D.new()
		mi.name = str(part["name"])
		mi.mesh = part["mesh"]
		mi.transform = part["xf"]
		var mats: Array = part["mats"]
		var dark: Array = part.get("dark", [])
		for i in mats.size():
			mi.set_surface_override_material(i, mats[i])
			if i < dark.size() and dark[i] != null:
				nozzles.append([mi, i, mats[i], dark[i]])
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(mi)
	if not nozzles.is_empty():
		root.set_meta("nozzles", nozzles)
	return root


static func _load_munition(path: String, faction: String) -> Array:
	var n: Node = null
	if ResourceLoader.exists(path):
		var ps = load(path)
		if ps is PackedScene:
			n = (ps as PackedScene).instantiate()
	elif FileAccess.file_exists(path):
		# not imported (a partial install, or a cloud run): read the glTF file itself at run time, as world_rocks.gd does
		var doc := GLTFDocument.new()
		var st := GLTFState.new()
		if doc.append_from_buffer(FileAccess.get_file_as_bytes(path), "", st) == OK:
			n = doc.generate_scene(st)
	if n == null:
		return []
	var parts: Array = []
	var LOOK = load("res://render/look.gd") if ResourceLoader.exists("res://render/look.gd") else null
	for m in n.find_children("*", "MeshInstance3D", true, false):
		var src := m as MeshInstance3D
		if src.mesh == null:
			continue
		var mats: Array = []
		var dark: Array = []
		for i in src.mesh.get_surface_count():
			var mat: Material = src.get_active_material(i)
			if mat != null and LOOK != null:
				mat = LOOK.hull(mat, faction, true)
			mats.append(mat)
			dark.append(_dark_nozzle(mat))
		parts.append({"name": String(src.name), "mesh": src.mesh, "xf": _to_root(n, src), "mats": mats, "dark": dark})
	n.free()
	return parts


# Issue 1531 (Artoo on PR 1532): the nozzle's baked glow (the engine emission map) stays dark until ignition. A nozzle
# surface gets its own unlit copy in the cache, so a shot swaps its own surface and no shared material changes; marker
# lights (Sunward frost band, window, vent ember) keep their glow. Returns null for any other surface.
static func _dark_nozzle(mat: Material) -> Material:
	var m := mat as BaseMaterial3D
	if m == null or not m.emission_enabled or m.emission_texture == null:
		return null
	var t := m.emission_texture
	# the runtime glTF read names the map; an imported glb keeps it in the extracted file's path; the paint stack names the
	# nozzle material p3_glow either way
	if not ("engine_emission" in t.resource_name or "engine_emission" in t.resource_path or m.resource_name == "p3_glow"):
		return null
	var d := HULL.LOOK.hull_copy(m)   # issue 3020 r4: the dark nozzle keeps the hull's AO floor
	d.emission_enabled = false
	return d


# A kit body's nozzle glow off (true: the push out) or on (ignition), on this shot's own surfaces only.
static func _kit_nozzle_dark(node, dark: bool) -> void:
	if not is_instance_valid(node):
		return
	var kit := (node as Node).get_node_or_null("kit_body")
	if kit == null or not kit.has_meta("nozzles"):
		return
	for row in kit.get_meta("nozzles"):
		var mi := row[0] as MeshInstance3D
		var surface := int(row[1])
		var wanted: Material = row[3] if dark else row[2]
		if mi.get_surface_override_material(surface) != wanted:
			mi.set_surface_override_material(surface, wanted)


static func _to_root(root: Node, n: Node3D) -> Transform3D:
	var xf := n.transform
	var p := n.get_parent()
	while p != null and p != root:
		if p is Node3D:
			xf = (p as Node3D).transform * xf
		p = p.get_parent()
	return xf


static func _projectile_body(fx, lk: String, k: float, eng: Color, faction := "") -> Node3D:
	var key := _projectile_key(lk, faction)
	var pool: Dictionary = fx.dstate.get_or_add("projectile_pool", {})
	var stock: Array = pool.get(key, [])
	var node: Node3D
	while not stock.is_empty() and node == null:
		var idle = stock.pop_back()
		if is_instance_valid(idle) and not idle.is_queued_for_deletion():
			node = idle
	if node == null:
		node = _make_projectile_body(fx, lk, faction, key)
	node.transform = Transform3D(Basis.from_scale(Vector3.ONE * k * fx.unit * (0.55 if lk == "rockets" else 1.0)), Vector3.ZERO)
	if lk == "bolt":   # the Acid Thorn is an unpowered kit body
		return node
	var tint := Vector3(eng.r, eng.g, eng.b)
	var core_col := Vector3(0.94, 0.87, 0.72)
	if faction == "eclipse":
		core_col = Vector3(0.92, 0.82, 1.0)
	elif faction == "meridian":
		core_col = Vector3(0.84, 0.94, 1.0)
	elif faction == "chorus":
		core_col = Vector3(0.84, 0.96, 0.56)
	var motor: ShaderMaterial = node.get_meta("motor")
	var seed: float = fx.rng.randf() * TAU
	motor.set_shader_parameter("tint", tint)
	motor.set_shader_parameter("core_tint", core_col)
	motor.set_shader_parameter("seed", seed)
	motor.set_shader_parameter("throttle", 1.0)
	if node.has_meta("star_body"):
		(node.get_meta("star_body") as ShaderMaterial).set_shader_parameter("tint", tint)
		if node.has_meta("corona_mat"):
			(node.get_meta("corona_mat") as ShaderMaterial).set_shader_parameter("seed", seed)
	if node.has_meta("drive_plume"):
		var exhaust: ShaderMaterial = node.get_meta("drive_plume").material_override
		exhaust.set_shader_parameter("born", fx.now)
		exhaust.set_shader_parameter("extent", 2.4 * node.scale.x)
		exhaust.set_shader_parameter("spin", seed if node.has_meta("kit") else fx.rng.randf() * TAU) # preserve non-kit RNG
		exhaust.set_shader_parameter("weapon_tint", tint)
		exhaust.set_shader_parameter("tear_normal", Vector3.UP)
		exhaust.set_shader_parameter("flight_plane", Vector4.ZERO)
	_ordnance_layers(node, true)
	return node


const PROJECTILE_IDLE_CAP := 16   # per body style, enough to keep a four-by-four rocket salvo


static func _projectile_key(lk: String, faction: String) -> String:
	var key := "%s|%s|%s" % [lk, faction, str(_old_casing)]
	if lk == "star":
		if LAYERS.on("body"):
			key += "|baked_body"
		if LAYERS.on("trail"):
			key += "|baked_star_tail"
	return key


# The legacy star draws its motor plume in the middle 0.28 x 0.44 of its card, where the padded bake before issue 4602
# held its gas. The vent bake now fills its whole cell, so this lays that cell over the same patch (outside it the shader
# reads the cell's clear border) and the plume keeps its size and seat.
const EXHAUST_RECT := Vector4(-0.36 / 0.28, -0.40 / 0.44, 1.0 / 0.28, 1.0 / 0.44)


static func _make_projectile_body(fx, lk: String, faction: String, key: String) -> Node3D:
	var node := Node3D.new()
	node.name = "fx_acid_thorn" if lk == "bolt" else "fx_projectile_" + lk
	node.set_meta("projectile_key", key)
	var body: MeshInstance3D
	var kit := _kit_body(fx, lk, faction)
	if lk == "bolt":
		if kit != null:
			node.add_child(kit)
		node.hide()
		fx.add_child(node)
		return node
	if kit != null:
		node.add_child(kit)
	else:
		body = MeshInstance3D.new()
		if lk == "star":
			if not fx.dstate.has("star_sphere"):
				var sphere := SphereMesh.new()
				sphere.radius = 0.65
				sphere.height = 1.3
				sphere.radial_segments = 16
				sphere.rings = 8
				fx.dstate["star_sphere"] = sphere
			body.mesh = fx.dstate["star_sphere"]
			body.material_override = fx.mat(STAR_BODY)
			node.set_meta("star_body", body.material_override)
		else:
			body.mesh = _casing(fx, lk == "rockets")
		body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.add_child(body)
	if lk == "star":
		var body_layer = LAYERS.mod("body")
		if body_layer != null: body_layer.build_star(fx, node)
		if node.has_meta("baked_body"):
			var core: MeshInstance3D = node.get_meta("baked_body")[0]
			var prism := _w2_glb_mesh(fx, w2_round_file("prism", faction))
			core.mesh = prism if prism != null else body.mesh
			body.hide()
		var trail_layer = LAYERS.mod("trail")
		if trail_layer != null:
			trail_layer.build_star(fx, node)
	# Only the solid casing determines contact. Lights and exhaust are attached behind it.
	var bounds: AABB
	if kit == null:
		bounds = body.get_aabb()
	else:
		for part in kit.get_children():
			var mi := part as MeshInstance3D
			var box: AABB = mi.transform * mi.get_aabb()
			bounds = box if not bounds.has_surface() else bounds.merge(box)
	node.set_meta("solid_bounds", bounds)
	var drive := MeshInstance3D.new()
	var quad := _unit_quad(fx)
	drive.mesh = quad
	drive.position.x = -1.14 if lk != "star" else -0.2
	var mat: ShaderMaterial = _fresh(fx, "proj_drive_mat", func() -> ShaderMaterial: return fx.mat(DRIVE, 1))
	mat.set_shader_parameter("extent", 2.5 if lk == "star" else 1.8)
	if kit != null:
		drive.position.x = -1.28
		mat.set_shader_parameter("extent", KIT_CORE)
		node.set_meta("kit", true)
	drive.material_override = mat
	# Issue 4197: a kit body has its own painted nozzle glow and an authored wake, so the code-drawn drive dot stays dark there
	# too. The node keeps the throttle and the nozzle mark.
	drive.visible = lk == "star" and not (node.has_meta("baked_body") or node.has_meta("baked_star_tail"))
	node.set_meta("motor", mat)
	node.set_meta("wake_nozzle", drive.position.x - 0.02)
	drive.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	drive.extra_cull_margin = 3.0
	node.add_child(drive)
	node.hide()
	if lk == "star" and not node.has_meta("baked_body"):   # issue 4197: the baked core card is the star's whole light
		# The transparent rays sit at the centre of the existing star body. Depth
		# testing lets that body occlude the corona's middle and leaves its rim intact.
		var corona := MeshInstance3D.new()
		corona.name = "corona"
		corona.mesh = quad
		corona.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		corona.extra_cull_margin = 5.0
		var solar := _fresh(fx, "star_corona_mat", func() -> ShaderMaterial: return fx.mat(SH.ORDNANCE_CORONA, 1, "", "star corona"))
		var palette := FLOOK.weapon(faction if not faction.is_empty() else "glasswrights")
		solar.set_shader_parameter("tint", Vector3(palette.r, palette.g, palette.b))
		corona.material_override = solar
		node.set_meta("corona_mat", solar)
		node.add_child(corona)
	var plume := MeshInstance3D.new()
	plume.name = "exhaust"
	plume.mesh = quad
	plume.position.x = -2.0 if lk == "star" else drive.position.x - 0.02
	if kit != null:
		# Limit the Sunward lip inset to the aftmost glowing throat's midpoint on shallower kits.
		plume.position.x = bounds.position.x + 0.14
		for row: Array in kit.get_meta("nozzles", []):
			var port := row[0] as MeshInstance3D
			plume.position.x = minf(plume.position.x, (port.transform * port.get_aabb()).get_center().x)
	var exhaust: ShaderMaterial = _fresh(fx, "proj_exhaust_mat", func() -> ShaderMaterial:
		var m: ShaderMaterial = DEATH.flipbook_material(fx, "vent", "small")
		m.shader = _weapon_shader(fx)
		return m)
	if lk == "star":
		exhaust.set_shader_parameter("atlas_rect", EXHAUST_RECT)
	else:
		exhaust.set_shader_parameter("stretch_seat", VENT_SEAT)
	exhaust.set_shader_parameter("looping",1.0)
	exhaust.set_shader_parameter("vent",1.0)
	exhaust.set_shader_parameter("aspect",3.0)
	exhaust.set_shader_parameter("directional",1.0)
	exhaust.set_shader_parameter("min_pixels",0.0)
	exhaust.set_shader_parameter("intensity",2.0)
	exhaust.set_shader_parameter("plasma",0.8)
	exhaust.set_shader_parameter("opacity",0.75)
	plume.material_override = exhaust
	plume.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	plume.extra_cull_margin = 10.0
	node.add_child(plume)
	node.set_meta("drive_plume", plume)
	if kit == null: node.set_meta("exhaust", exhaust)
	fx.add_child(node)
	return node


static func _warm_projectile_stock(fx, lk: String, faction: String, count: int) -> void:
	var pool: Dictionary = fx.dstate.get_or_add("projectile_pool", {})
	var key := _projectile_key(lk, faction)
	var stock: Array = pool.get_or_add(key, [])
	while stock.size() < count:
		stock.append(_make_projectile_body(fx, lk, faction, key))


# Warm stock after the cover's parked meshes have been restored, one kind per
# draw when sliced warmup is on. Star has its own body/corona even without a kit.
static func warm_projectile_stock(fx, only := {}) -> void:   # only: as warm_munitions (issue 3990)
	var factions := only.duplicate()
	if only.is_empty():
		for ship in fx.ships.values():
			factions[String(ship.faction)] = true
	var looks := munition_kits()
	var pace := WARM_PACE.new(1, bool(fx.perf5))   # issue 4313: more kinds a draw while the draws stay quick
	for faction: String in factions:
		var kinds: Array = looks.get(faction, []).duplicate() if not _old_casing else []
		if faction == "glasswrights" and not kinds.has("star"):
			kinds.append("star")
		for lk: String in kinds:
			if lk != "star" and (fx.dstate.get(munition_key(faction, lk), []) as Array).is_empty():
				continue
			_warm_projectile_stock(fx, lk, faction, 4 if lk == "rockets" else 1)
			if fx.warmup_batch > 0 and pace.added():
				await RenderingServer.frame_post_draw
				pace.drawn()
				if fx._parked():
					return


# Issue 1558 item 10: every non-kit round made its own QuadMesh, and its drive and exhaust materials through fx.mat
# (hashing the whole shader text) and flipbook_material each shot. One shared quad, and each round's materials are
# copies of one cached template (a copy keeps the shader and the atlas maps; the round then sets its own values).
static func _unit_quad(fx) -> QuadMesh:
	if not fx.dstate.has("proj_quad"):
		var q := QuadMesh.new(); q.size = Vector2.ONE
		fx.dstate["proj_quad"] = q
	return fx.dstate["proj_quad"]


static func _fresh(fx, key: String, make: Callable) -> ShaderMaterial:
	if not fx.dstate.has(key):
		fx.dstate[key] = make.call()
	return (fx.dstate[key] as ShaderMaterial).duplicate() as ShaderMaterial


static func _bez(a: Vector3, b: Vector3, c: Vector3, u: float) -> Vector3:
	return a.lerp(b, u).lerp(b.lerp(c, u), u)


static func _projectile_contact_pos(p: Dictionary, pos: Vector3, pose: Basis, approach := 0.0) -> Vector3:
	if not p.has("axis"):
		return pos
	var axis: Vector3 = p["axis"]
	var bounds: AABB = (p["mesh"] as Node3D).get_meta("solid_bounds")
	var local_axis := pose.transposed() * axis
	var front := Vector3(bounds.end.x if local_axis.x >= 0.0 else bounds.position.x,
		bounds.end.y if local_axis.y >= 0.0 else bounds.position.y,
		bounds.end.z if local_axis.z >= 0.0 else bounds.position.z)
	var nose := front.dot(local_axis)
	var past := (pos - (p["c"] as Vector3)).dot(axis) + nose
	# Ease in the nose offset through flight so the casing does not hit the plane early and sit there.
	return pos - axis * maxf(past, maxf(nose, 0.0) * approach)


static func _projectile_pose(p: Dictionary, e: float) -> Transform3D:
	var pos := _bez(p["a"], p["b"], p["c"], e)
	var d: Vector3 = ((p["b"] as Vector3) - (p["a"] as Vector3)).lerp((p["c"] as Vector3) - (p["b"] as Vector3), e).normalized()
	if d.length_squared() < 0.01:
		d = Vector3.RIGHT
	var z := d.cross(Vector3.UP if absf(d.y) < 0.95 else Vector3.FORWARD).normalized()
	var pose := Basis(d, z.cross(d).normalized(), z).scaled((p["mesh"] as Node3D).scale)
	return Transform3D(pose, _projectile_contact_pos(p, pos, pose, e))


# Issue 4308: the wings among fx.ships, in its order. Asking all 24 hulls what they are cost more than drawing the few
# wings; now the list is rebuilt only when the fleet itself differs, however it was changed.
static func _wings(fx) -> Array:
	var fleet: Array = fx.ships.values()
	var known: Dictionary = fx.dstate.get("wing_list", {})
	if known.is_empty() or known["fleet"] != fleet or not fx.perf4:
		var wings: Array = []
		for ship in fleet:
			if is_instance_valid(ship.root):
				var squad = ship.root.get("squad_kind")
				if squad != null and not String(squad).is_empty():
					wings.append(ship)
		known = {"fleet": fleet, "wings": wings}
		fx.dstate["wing_list"] = known
	return known["wings"]


# Issue 4308: fx.hold_poses marks the stretches in which no hull moves (only the wings' craft step in between).
# The lists below close up in place, in order, instead of filling a new array every step.
static func update(fx, dt: float) -> void:
	fx.hold_poses()
	_update_round_tracks(fx)
	fx.free_poses()
	_craft_update(fx, dt)
	fx.hold_poses()
	THORN.update(fx, dt)
	_update_w2_rounds(fx, dt)
	_update_beam_poses(fx)
	_update_w2_beams(fx)
	_update_w2_petals(fx)
	COMBAT_VFX.update_surface_followers(fx)
	for ship in _wings(fx):
		if is_instance_valid(ship.root):
			_wing_trail_update(fx, ship.root.get("hull"))
	var list: Array = fx.dstate.get_or_add("proj", [])
	var kept := 0
	for p in list:
		var t0: float = p["t0"]
		var t1: float = p["t1"]
		var now: float = fx.now
		if now >= float(p.get("lt", t0)) and p.has("mouth"):
			var launch: Dictionary = p["mouth"]
			_refresh_surface_contact(p["launch_ship"], launch)
			var frame: Transform3D = launch["surface_frame"]
			var root: Vector3 = launch["p"] + frame.basis * (p["launch_cell"] as Vector3)
			var direction := _launch_dir(launch["n"], root, p["c"])
			var ignition := root + direction * float(p["launch_push"])
			var shift: Vector3 = (ignition - (p["a"] as Vector3)) * 0.5
			p["l0"] = root
			p["ed"] = direction
			p["a"] = ignition
			p["b"] = (p["b"] as Vector3) + shift
			if p.has("booked_mid"): p["booked_mid"] = (p["booked_mid"] as Vector3) + shift
			p.erase("mouth")
			p.erase("launch_ship")
		if p.has("aim_contact"):
			var aim: Dictionary = p["aim_contact"]
			if not aim.has("arrival_p"):
				_refresh_surface_contact(p["aim_ship"], aim)
			p["c"] = aim.get("arrival_p", aim["p"])
			p["b"] = (p["booked_mid"] as Vector3) + ((p["c"] as Vector3) - (p["booked_end"] as Vector3)) * 0.5
			var axis := ((p["c"] as Vector3) - (p["b"] as Vector3)).normalized()
			if not axis.is_zero_approx():
				p["axis"] = axis
				if p.get("lead_round", false) or not aim.has("arrival_dir"):
					aim["arrival_dir"] = axis
		var stop := _drive_end(p)
		if now < t0 and now < stop:
			if p.has("lt") and now >= float(p["lt"]):
				_launch_step(fx, p, now)
			list[kept] = p
			kept += 1
			continue
		if p.has("lt") and not p.has("lit"):
			p["lit"] = now < stop
			_ignite(fx, p, p["eng"])
			if is_instance_valid(p["mesh"]) and p["lk"] != "star" and not p.has("baked_wake") and now < stop:
				_kit_trail_start(fx, p, p["fac"])
		if now >= float(p["dead_at"]) and float(p["dead_at"]) < t1:
			# shot down short of the hull (issue 1379 round 5: Ryan could not tell this from a hull hit)
			if not p.has("down"):
				p["down"] = now
				_shot_down(fx, p)
			if _shot_down_step(fx, p, now, dt):
				list[kept] = p
				kept += 1
				continue
			_projectile_free(fx, p)
			continue
		if now >= t1:
			if p.has("axis") and is_instance_valid(p["mesh"]):
				(p["mesh"] as Node3D).global_transform = _projectile_pose(p, 1.0)
			_projectile_free(fx, p)
			continue
		list[kept] = p
		kept += 1
		var u := clampf((now-t0) / maxf(t1-t0, 0.001), 0.0, 1.0)
		var e := _flight_e(p, u)
		var d := Vector3.RIGHT
		if is_instance_valid(p["mesh"]):
			var node: Node3D = p["mesh"]
			var pose := _projectile_pose(p, e)
			p["pos"] = pose.origin
			d = pose.basis.x.normalized()
			node.global_transform = pose
			node.visible = true
			_drive_step(fx, p, node, d)
		if p.has("trail") and not p.has("combat_wake_last"):
			_kit_trail_push(fx, p)
		if p.has("baked_wake") or (p.has("trail") and p["lk"] == "torp"):
			_combat_torp_exhaust(fx, p, d)
		elif not p.has("trail") or p["lk"] == "rockets":
			_projectile_exhaust(fx, p, d)
	list.resize(kept)
	_kit_trails_update(fx)
	fx.free_poses()
# Sample the actual curved path at fixed intervals. Cap catch-up after a hitch,
# and let each short puff cool independently. There is no persistent hot ribbon.
# Issue 1467: "last" walks the fixed puff grid, so the part of an interval a frame leaves over carries to the next
# frame. After a hitch, intervals past the 3-puff cap are dropped, not
# banked, so no burst repeats; the fraction still carries. Returns the puffs emitted (the frame-rate check counts them).
static func _projectile_exhaust(fx, p: Dictionary, dir: Vector3) -> int:
	var lk: String = p["lk"]
	var stop := _drive_end(p)
	if p.has("baked_wake") or (p.has("trail") and lk != "rockets"): return 0
	if fx.now >= stop and (p.has("mesh") or p.has("dead_at")): return 0
	var k: float = p["k"]
	var last: float = p["last"]
	var rate := 24.0 if lk == "rockets" else 14.0
	if fx.quality == "low": rate *= 0.6
	var due := int((fx.now-last) * rate + 1e-6)
	if due <= 0: return 0
	var count := mini(3, due)
	last += float(due) / rate
	p["last"] = last
	if not is_instance_valid(p.get("mesh")): return count
	if p["mesh"].has_meta("baked_star_tail"): return 0
	var eng: Color = p["eng"]
	for i in count:
		var tt: float = last - float(count-i-1)/rate
		if tt >= stop: continue
		var e := _flight_e(p, clampf((tt-float(p["t0"])) / maxf(float(p["t1"])-float(p["t0"]),0.001),0.0,1.0))
		var at := _bez(p["a"],p["b"],p["c"],e)
		var d: Vector3 = ((p["b"] as Vector3)-(p["a"] as Vector3)).lerp((p["c"] as Vector3)-(p["b"] as Vector3),e).normalized()
		if d.length_squared() < 0.01: d = dir
		if p.has("axis"):
			at = _projectile_pose(p, e).origin
		if lk == "rockets":
			var tail: Vector3 = at - d * (0.72 * k * fx.unit)
			var smoke := Color(0.30, 0.27, 0.25) if p.get("faction", "") == "hullbreakers" else Color(0.31, 0.33, 0.36)
			var smoke_vel: Vector3 = -d * (2.5 * k * fx.unit)
			if p.has("axis"):
				# Bound the stretched corner (2.35 by 0.78) at full size or the 13 px floor.
				var axis: Vector3 = p["axis"]
				smoke_vel -= axis * maxf(smoke_vel.dot(axis), 0.0)
				var layer = _mod(fx, "res://fx/layers/trail.gd")
				var floor_size: float = layer.pixel_floor(fx, tail, 13.0, smoke_vel.length() * ROCKET_SMOKE_LIFE)
				var reach: float = maxf(5.0 * k * fx.unit, 1.3 * floor_size)
				tail -= axis * maxf((tail - (p["c"] as Vector3)).dot(axis) + reach, 0.0)
			# Premultiplied smoke, not light or flame. Stretch along the real nozzle path.
			fx.spr(tail, tt, ROCKET_SMOKE_LIFE, smoke, 0.62, k * 1.6, k * 4.0, SH.ROCKET_SMOKE,
				smoke_vel, 0.8, 0.0, 0.0, 13.0)
			continue
		var size: float = k
		var tail: Vector3 = at - d * size * 1.2 * fx.unit
		var puff := tail - d * size
		var drift := -d * size * 2.0
		if p.has("axis"):
			var axis: Vector3 = p["axis"]
			# These puffs have no screen floor. Keep the whole fading quad on the approach side.
			var inset: float = 1.7 * size * fx.unit * 1.45
			puff -= axis * maxf((puff - (p["c"] as Vector3)).dot(axis) + inset, 0.0)
			drift -= axis * maxf(drift.dot(axis), 0.0)
		if tt + 0.04 < stop:
			_burst(fx, puff, -d, tt + 0.04, 1.7 * size, "cool", 0.22, eng, 0.5, 0.0, drift, 0.12)
		else: fx.rng.randf()   # skipped puff
		if fx.quality == "max":
			for j in 3:
				var f := float(j) / 3.0
				fx.dst(tail-d*size*(0.5+f*4.0), tt, 0.16, size*(0.4+f*0.5), size*(1.1+f), 1, 0.12*(1.0-f)*(1.0-f))
	return count


static func _combat_torp_exhaust(fx, p: Dictionary, dir: Vector3) -> void:
	if fx.now >= _drive_end(p) or p["lk"] == "star" or not is_instance_valid(p.get("mesh")): return
	# Only the layer-off destroyer comparison hands a ribbon to the sampler.
	var ribbon := p.has("trail")
	if ribbon and (p.has("baked_wake") or fx.quality == "low" or p.get("faction", "") not in ["chorus", "eclipse", "meridian"]):
		return
	var layer = _mod(fx, "res://fx/layers/trail.gd") if ribbon else LAYERS.mod("trail")
	var nozzle := p["mesh"].get_meta("drive_plume", null) as MeshInstance3D
	if layer != null and nozzle != null and (ribbon or p.has("baked_wake")):
		layer.sample(fx, p, nozzle.global_position, dir, fx.now)


# Issue 1379 r4: a kit-built torpedo or rocket leaves the ships' own engine trail (fx_ship _update_trails, SH.TRAIL): a
# world-space strip through the nozzle's recent positions in the faction's engine colour and trail style (Hullbreakers
# sooty). It is short because the round is small and fast; it keeps fading after the hit until its last sample cools.
const KIT_CORE := 0.62          # the drive core billboard on a kit body (body units; the nozzle exit radius is about 0.17)
const ROCKET_SMOKE_LIFE := 0.30  # a short cold second layer, independent of the luminous kit wake
const KIT_TRAIL_LIFE := 0.38    # seconds a trail sample lives (a short wake: longer read as ruler lines at rocket speed)
const KIT_TRAIL_PTS := 64
static var _kit_trail_code := ""


static func _kit_trail_start(fx, p: Dictionary, fac: Dictionary) -> void:
	var mi := MeshInstance3D.new()
	mi.name = "fx_kit_trail"
	mi.top_level = true
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var style: int = 1 if String(fac.get("engine_extra", "")) == "soot" else int(fac.get("trail", 0))
	var key := "kit_trail|%s|%d" % [p.get("faction", ""), style]
	var mat := _fresh(fx, key, func() -> ShaderMaterial:
		var template: ShaderMaterial = fx.mat(kit_trail_shader_code(), 1, "", "kit trail")
		template.set_shader_parameter("trail_style", float(style))
		template.set_shader_parameter("life", KIT_TRAIL_LIFE)
		template.set_shader_parameter("core_heat", 1.0 if fx.visual_pilot_c else 0.0)
		return template)
	var r: float = 0.17 * float(p["k"]) * fx.unit * (0.55 if String(p["lk"]) == "rockets" else 1.0)
	var eng: Color = p["eng"]
	mat.set_shader_parameter("eng", Vector4(eng.r, eng.g, eng.b, 0.55))
	mat.set_shader_parameter("widths", Vector3(r * 1.8, r * 4.0, float(p["seed"])))
	mat.set_shader_parameter("count", 0)
	if p.has("axis"):
		var axis: Vector3 = p["axis"]
		mat.set_shader_parameter("contact_plane", Vector4(axis.x, axis.y, axis.z, axis.dot(p["c"])))
	mi.material_override = mat
	mi.mesh = kit_trail_strip(fx)
	mi.extra_cull_margin = 16384.0
	mi.visible = false
	fx.add_child(mi)
	mi.global_transform = Transform3D.IDENTITY
	p["trail"] = {"mi": mi, "hist": [], "r": r, "eng": eng, "seed": float(p["seed"]), "fading": false}


static func kit_trail_shader_code() -> String:
	if _kit_trail_code.is_empty():
		_kit_trail_code = SH.kit_trail_code(KIT_TRAIL_PTS)
	return _kit_trail_code


# One strip for every kit trail, built once: point i at VERTEX.x = i, its two sides at UV.y -0.5 and +0.5.
static func kit_trail_strip(fx) -> ArrayMesh:
	return POOLS.trail_strip(fx, KIT_TRAIL_PTS)


static func _kit_trail_push(fx, p: Dictionary) -> void:
	var node = p["mesh"]
	if not is_instance_valid(node) or not (node as Node3D).visible:
		return
	var t: Dictionary = p["trail"]
	var hist: Array = t["hist"]
	var at: Vector3 = (node as Node3D).global_transform * Vector3(float(node.get_meta("wake_nozzle", -1.3)), 0, 0)
	if not hist.is_empty() and fx.now == hist[0][1]:
		hist[0][0] = at
		t["dirty"] = true
	elif hist.is_empty() or (hist[0][0] as Vector3).distance_to(at) > 0.02 * fx.unit:
		hist.push_front([at, fx.now])
		t["dirty"] = true


static func _kit_trails_update(fx) -> void:
	var all: Array = []
	for p in fx.dstate.get("proj", []):
		if p.has("trail"):
			all.append(p["trail"])
	var fading: Array = fx.dstate.get("ptrails", [])
	for t in fading:
		t["fading"] = true   # issue 1558 item 8: a flag, not `t in fading` (that compared whole dictionaries by content)
	all.append_array(fading)
	var keep: Array = []
	for t in all:
		var hist: Array = t["hist"]
		# Keep one sample bracketing the cutoff for an exact tail at any frame rate.
		var cutoff: float = fx.now - KIT_TRAIL_LIFE
		while hist.size() >= 2 and float(hist[-2][1]) <= cutoff:
			hist.pop_back()
			t["dirty"] = true
		if hist.size() == 1 and float(hist[0][1]) <= cutoff:
			hist.clear()
			t["dirty"] = true
		var strip = t["mi"]
		if not is_instance_valid(strip):
			continue
		var mi: MeshInstance3D = strip
		var is_fading: bool = t.get("fading", false)
		if is_fading and hist.size() < 2:
			mi.queue_free()
			continue
		if is_fading:
			keep.append(t)
		mi.visible = hist.size() >= 2
		if not mi.visible:
			continue
		if t.get("dirty", false):
			t["dirty"] = false
			_kit_trail_upload(t, cutoff)
	fx.dstate["ptrails"] = keep


# The samples go to the material as a small uniform array; the strip mesh never changes (issue 1558 item 8).
static func _kit_trail_upload(t: Dictionary, cutoff: float) -> void:
	var hist: Array = t["hist"]
	var mi = t["mi"]
	if not is_instance_valid(mi): return
	mi.visible = hist.size() >= 2
	if hist.size() < 2: return
	var pts := PackedVector4Array()
	pts.resize(KIT_TRAIL_PTS)
	# Walk the actual nozzle path once, sampling equal time intervals from
	# the attached head to the oldest visible point. No flight or puff steps.
	var head: float = hist[0][1]
	var tail := maxf(cutoff, float(hist.back()[1]))
	var j := 1
	for i in KIT_TRAIL_PTS:
		var birth := lerpf(head, tail, float(i) / (KIT_TRAIL_PTS - 1))
		while j + 1 < hist.size() and hist[j][1] > birth:
			j += 1
		var a: Array = hist[j - 1]
		var b: Array = hist[j]
		var at := (a[0] as Vector3).lerp(b[0], inverse_lerp(a[1], b[1], birth))
		pts[i] = Vector4(at.x, at.y, at.z, birth)
	var m := (mi as MeshInstance3D).material_override as ShaderMaterial
	m.set_shader_parameter("pts", pts)
	m.set_shader_parameter("count", KIT_TRAIL_PTS)


# ---------------------------------------------------------------- shot down (issue 1379 round 5)
# Ryan, Nov 21: "it's hard to distinguish whats a hull hit vs explosion before due to turrets". A round shot down never
# burns: no fire, no flash on the hull. Ryan picked PD-C on Nov 21 (options sheet board/torpedo_rework/tp_pd_*.jpg): the
# target's point defence fires pale tracer dashes at the round, dark flak puffs bracket it, cold sparks where it is holed,
# and the round goes dead (drive out) and tumbles away trailing grey smoke.
const PD_TRACER := Color(0.72, 0.88, 1.0)
const PD_POP := Color(0.055, 0.36, 1.0)
const PD_POP_SIZE := 0.60
const PD_POP_PX := 8.0
const PD_TUMBLE_S := 0.9
const PD_PUFFS_PER_BURST := 3
const PD_PUFF_CAP := 12
const PD_PUFF_LIFE := 0.42


static func _down_point(p: Dictionary) -> Vector3:
	var u0 := clampf((float(p["dead_at"]) - float(p["t0"])) / maxf(float(p["t1"]) - float(p["t0"]), 0.001), 0.0, 1.0)
	return _bez(p["a"], p["b"], p["c"], _flight_e(p, u0))


static func _pd_origin(defender, toward: Vector3, mount := {}) -> Vector3:
	var inv: Transform3D = defender.xf().affine_inverse()
	var center: Vector3 = defender.hull.c
	var out := ((inv * toward - center).normalized() + Vector3.UP * 0.38).normalized()
	if defender.hull.tm == null:
		return Vector3.INF
	var hit: Dictionary = defender.hull.sampled_hit(center + out * (defender.hull.box.size.length() + 1.0), -1, -1, Vector3.UP)
	mount["n"] = defender.dir_world(hit["n"])
	return defender.to_world(hit["p"])


static func _pd_mount(defender, toward: Vector3, at: float) -> Dictionary:
	var h = defender.hull
	if not h.uses_fitted_weapon(-1, "flak"):
		var mount := {"arrive": at, "tur": -1}
		mount["p"] = _pd_origin(defender, toward, mount)
		return mount
	h.turret_clock = at
	var target: Vector3 = defender.xf().affine_inverse() * toward
	var muzzle: Dictionary = h.guns(-1, "flak", target, 1)[0]
	if not muzzle.is_empty():
		muzzle["p"] = defender.to_world(muzzle["p"])
		muzzle["n"] = defender.dir_world(muzzle["n"])
	return muzzle


static func pd_defender_cue(fx, defender, toward: Vector3) -> void:
	var mount := _pd_mount(defender, toward, fx.now)
	if mount.is_empty() or not (mount["p"] as Vector3).is_finite():
		return
	var fitted := int(mount["tur"]) >= 0
	pd_flak(fx, mount["p"], toward, mount["arrive"], defender.faction, fitted, mount["n"])
	if fitted:
		defender.hull.turret_release(int(mount["tur"]), float(mount["arrive"]))


# The baked shell reaches 0.33 of the 1.45-wide quad. Clear that radius plus the shader's soft depth edge.
static func _pd_clearance(fx, muzzle: Vector3) -> float:
	var extent: float = PD_POP_SIZE * fx.unit
	var cam: Camera3D = fx.camera
	if is_instance_valid(cam) and cam.is_inside_tree():
		var projection := cam.get_camera_projection()
		var depth := 1.0 if projection.w.w > 0.5 else -(cam.get_camera_transform().affine_inverse() * muzzle).z
		var half_height := 540.0 * maxf(absf(projection.y.y), 0.0001)
		extent = maxf(extent, PD_POP_PX * fx.min_px * depth / half_height)
	return 0.5 * extent + maxf(0.10 * fx.unit, 0.05)


static func pd_flak(fx, muzzle: Vector3, toward: Vector3, at: float, faction: String, fitted := false, normal := Vector3.ZERO) -> bool:
	# A single firing cue per defender in a salvo. Bound the live and pending puffs across overlapping salvos, too.
	if not muzzle.is_finite():
		return false
	var ends: Array = fx.dstate.get_or_add("pd_puff_ends", [])
	for i in range(ends.size() - 1, -1, -1):
		if float(ends[i]) <= fx.now:
			ends.remove_at(i)
	var dir := muzzle.direction_to(toward)
	if dir.is_zero_approx():
		dir = Vector3.UP
	var side := dir.cross(Vector3.UP).normalized()
	if side.is_zero_approx():
		side = Vector3.RIGHT
	var tint := Color(0.24, 0.25, 0.27).lerp(FLOOK.weapon(faction), 0.22)
	var spark_tint := PD_TRACER.lerp(FLOOK.weapon(faction), 0.28)
	var count := mini(PD_PUFFS_PER_BURST, PD_PUFF_CAP - ends.size())
	if count > 0:
		var keep: int = fx.rng.state
		var outward := dir if normal.is_zero_approx() else normal.normalized()
		var pop := muzzle + outward * _pd_clearance(fx, muzzle)
		# The pop's hot centre whitens at high power. Keep its blue rim independent of the gun's spark tint.
		_mod(fx, "res://fx/layers/book.gd").draw(fx, "lw_muzzle_pop", pop, dir, at, PD_POP_SIZE, 0.15, PD_POP,
			0.9 if fx.reduce_flashing else 1.8, Vector3.ZERO, 0.95, 0.0, PD_POP_PX)
		_card_spend(fx, keep, int(fitted))   # Only the fitted gun had a sprite.
	for j in count:
		var start := at + 0.045 * j
		var p: Vector3 = muzzle + (dir * (1.4 + 0.4 * j) + side * float(j - 1) * 1.3 + Vector3.UP * 0.55) * fx.unit
		ends.append(start + PD_PUFF_LIFE)
		# These extra puffs must not change the seeded paths of later rounds.
		var seed := float(posmod(hash(Vector4(p.x, p.y, p.z, start)), 4096)) / 4096.0
		_burst(fx, p, dir, start, 1.15, "cool", PD_PUFF_LIFE, tint, 0.65, 13.0, Vector3.ZERO, 0.72, 1.0, true, false, seed)
		_gun_motes(fx, faction, p, dir + side * float(j - 1) * 0.5, start, 1.0, 0.30, 0.8, spark_tint)
	return count > 0


static func _pd_fire(fx, p: Dictionary, defender = null, cue := false) -> void:
	var pp := _down_point(p)
	var mount := {"p": Vector3.INF, "tur": -1, "arrive": fx.now}
	if defender != null and not defender.dead and is_instance_valid(defender.root):
		mount = _pd_mount(defender, pp, fx.now)
		if mount.is_empty():
			return  # a jammed or missing fitted bud cannot fire from the skin
	var muzzle: Vector3 = mount["p"]
	var fitted := int(mount["tur"]) >= 0
	var release: float = mount["arrive"]
	var c: Vector3 = muzzle if muzzle.is_finite() else p["c"]
	var k: float = p["k"]
	# Four short dashes from the firing ship (the old target-side cue if none was named). The last arrives as the round dies.
	for j in 4:
		var spread: Vector3 = fx.rdir() * 0.8 * k + (pp - c).normalized() * 0.6 * k
		var src: Vector3 = c if fitted else c + spread
		var aim: Vector3 = pp + fx.rdir() * (0.5 if j < 3 else 0.05) * k
		var ft := maxf(src.distance_to(aim) / (260.0 * fx.unit), 0.05)
		var tb := float(p["dead_at"]) - ft - (3 - j) * 0.07
		if fitted and tb < float(mount["arrive"]):
			continue  # no dart can leave before the mount bears
		release = maxf(release, tb)
		if cue and muzzle.is_finite() and (j == 0 or fitted):
			var pop_at := maxf(tb, float(fx.now))
			var admitted := pd_flak(fx, muzzle, pp, pop_at, defender.faction, fitted, mount["n"])
			if admitted and String(p.get("lk", "")) == "rockets" and defender != null and not String(defender.id).is_empty():
				fx.pd_intercept_fired.emit(String(defender.id), muzzle, pop_at)
			cue = false
		fx.flight_streak(src, tb, ft, PD_TRACER, 7.0, 5.0 * k, 0.22 * k, BOLT_ENERGY, (aim - src) / ft, 0.0, 0.0, 3.0, 18.0)
	if fitted:
		defender.hull.turret_release(int(mount["tur"]), release)


static func _shot_down(fx, p: Dictionary) -> void:
	p["lit"] = false
	_ordnance_layers(p["mesh"], false)
	var pp := _down_point(p)
	var held: bool = fx.free_poses()   # a listener runs inside the emit and may move a hull
	fx.torpedo_shot_down.emit(pp)
	if held:
		fx.hold_poses()
	var now: float = fx.now
	var k: float = p["k"]
	var d: Vector3 = ((p["c"] as Vector3) - (p["a"] as Vector3)).normalized()
	var pfac := str(p.get("faction", FLOOK.FALLBACK))
	var down_col := Color(0.70, 0.86, 0.20) if pfac == "chorus" else (Color(0.72, 0.50, 1.0) if pfac == "eclipse" else PD_TRACER)
	_burst(fx, pp, -d, now, 0.9 * k, "flash", 0.10, down_col, 4.2, 11.0)
	# Issue 4212 (RULEBOOK 6.9a): the intercepted round's ring is the baked hoop, with the one fx.rng draw the drawn ring took.
	var ring_keep: int = fx.rng.state
	load("res://fx/layers/book.gd").draw(fx, "lw_muzzle_ring", pp, -d if d.length_squared() > 0.01 else Vector3.UP, now, 3.6 * k, 0.23,
		down_col, 0.8, Vector3.ZERO, 0.85, 1.0, 22.0)
	_card_spend(fx, ring_keep, 1)
	# Small sparks off the intercepted round, in the round's faction colour (Chorus is organic: spore mist, zero metal sparks).
	if pfac != "chorus":
		_impact_sparks(fx, pp, -d, now, k * 0.7, pfac, 5, 14.0, fx.SparkRole.WEAPON)
	for j in 5:
		var off: Vector3 = fx.rdir() * (0.9 + fx.rng.randf() * 0.9) * k
		var tj := now + j * 0.045
		_burst(fx, pp + off, Vector3.UP, tj, 0.35 * k, "flash", 0.06, down_col, 2.0, 4.0)
		if pfac == "chorus":
			fx.spr(pp + off, tj + 0.02, 0.65, Color(0.55, 0.72, 0.16), 0.65, 0.55 * k, 1.5 * k, 20, Vector3.ZERO, 0.5)
		else:
			var smoke_col := Color(0.18, 0.10, 0.30) if pfac == "eclipse" else Color(0.16, 0.15, 0.14)
			_burst(fx, pp + off, Vector3.UP, tj + 0.02, 1.1 * k, "cool", 0.9, smoke_col, 0.5, 0.0, Vector3.ZERO, 0.6)
	# the round goes dead. Drive out, it tumbles on along its path, slowing, trailing grey smoke
	var e := _flight_e(p, clampf((now - float(p["t0"])) / maxf(float(p["t1"]) - float(p["t0"]), 0.001), 0.0, 1.0))
	var vd: Vector3 = ((p["b"] as Vector3) - (p["a"] as Vector3)).lerp((p["c"] as Vector3) - (p["b"] as Vector3), e)
	p["down_v"] = vd.normalized() * minf(vd.length(), 40.0 * k * fx.unit) * 0.35 + Vector3(0, -0.8 * k * fx.unit, 0)
	p["down_p"] = pp
	p["down_spin"] = fx.rdir() * (5.0 + fx.rng.randf() * 4.0)
	if p.has("trail"):
		var fading: Array = fx.dstate.get("ptrails", [])
		fading.append(p["trail"])
		fx.dstate["ptrails"] = fading
		p.erase("trail")


static func _shot_down_step(fx, p: Dictionary, now: float, dt: float) -> bool:
	if not p.has("down_p"):
		return false
	var age := now - float(p["down"])
	if age >= PD_TUMBLE_S:
		return false
	var node = p["mesh"]
	if not is_instance_valid(node):
		return false
	var n3 := node as Node3D
	var drift := (1.0 - exp(-age * 2.0)) / 2.0
	n3.global_position = (p["down_p"] as Vector3) + (p["down_v"] as Vector3) * drift
	var spin: Vector3 = p["down_spin"]
	if spin.length() > 0.0:
		n3.rotate(spin.normalized(), spin.length() * clampf(dt, 0.0, 0.1))
	if not p.has("down_scale"):
		p["down_scale"] = n3.basis.get_scale().x
	var fade := 1.0 - smoothstep(PD_TUMBLE_S * 0.6, PD_TUMBLE_S, age)
	n3.basis = n3.basis.orthonormalized().scaled(Vector3.ONE * float(p["down_scale"]) * maxf(fade, 0.01))
	if now - float(p.get("down_smoke", -1.0)) > 0.08:
		p["down_smoke"] = now
		var pfac := String(p.get("faction", ""))
		if pfac == "chorus":
			fx.spr(n3.global_position, now, 0.55, Color(0.55, 0.72, 0.16), 0.55 * fade, 0.45 * float(p["k"]), 1.2 * float(p["k"]), 20, Vector3(0, 0.4 * fx.unit, 0), 0.45)
		else:
			var tcol := Color(0.24, 0.12, 0.42) if pfac == "eclipse" else (Color(0.32, 0.48, 0.68) if pfac == "meridian" else Color(0.22, 0.21, 0.2))
			_burst(fx, n3.global_position, Vector3.UP, now, 0.7 * float(p["k"]), "cool", 0.8, tcol, 0.5, 0.0, Vector3(0, 0.4 * fx.unit, 0), 0.45 * fade)
	return true


static func _projectile_free(fx, p: Dictionary) -> void:
	p["lit"] = false
	_ordnance_layers(p.get("mesh"), false)
	recycle_projectile(fx, p.get("mesh"))
	p.erase("mesh")
	if p.has("trail"):
		var fading: Array = fx.dstate.get("ptrails", [])
		fading.append(p["trail"])
		fx.dstate["ptrails"] = fading
		p.erase("trail")


static func recycle_projectile(fx, body) -> void:
	if is_instance_valid(body) and not body.is_queued_for_deletion():
		body.hide()
		var pool: Dictionary = fx.dstate.get_or_add("projectile_pool", {})
		var stock: Array = pool.get_or_add(body.get_meta("projectile_key"), [])
		if stock.has(body):
			return
		if stock.size() < PROJECTILE_IDLE_CAP:
			stock.append(body)
		else:
			body.queue_free()


static func release_projectiles(fx) -> void:
	THORN.release_bodies(fx)
	_release_w2(fx)
	COMBAT_VFX.release_surface_followers(fx)
	for stock in fx.dstate.get("projectile_pool", {}).values():
		for body in stock:
			if is_instance_valid(body):
				body.queue_free()
	for shot in fx.dstate.get("proj", []):
		var body = shot.get("mesh")
		if is_instance_valid(body):
			body.hide()
			body.queue_free()
		_release_projectile_trail(shot.get("trail", {}))
	for trail in fx.dstate.get("ptrails", []):
		_release_projectile_trail(trail)


# Issue 3055: a battle stage between battles drops the shots in flight and their trails, and keeps the pooled stock.
static func release_live_projectiles(fx) -> void:
	THORN.release_bodies(fx)
	_release_w2(fx)
	COMBAT_VFX.release_surface_followers(fx)
	for shot in fx.dstate.get("proj", []):
		var body = shot.get("mesh")
		if is_instance_valid(body) and not _pooled(fx, body):
			body.hide()
			body.queue_free()
		elif is_instance_valid(body):
			body.hide()
		_release_projectile_trail(shot.get("trail", {}))
	for trail in fx.dstate.get("ptrails", []):
		_release_projectile_trail(trail)


static func _pooled(fx, body) -> bool:
	for stock in fx.dstate.get("projectile_pool", {}).values():
		if (stock as Array).has(body):
			return true
	return false


static func _release_projectile_trail(trail: Dictionary) -> void:
	var mi = trail.get("mi")
	if is_instance_valid(mi):
		mi.hide()
		mi.queue_free()


static func _ease(u: float) -> float:
	# boost phase: slow off the rail, then the motor takes over
	return u * u * (1.6 - 0.6 * u) if u < 1.0 else 1.0


# Three hot brass pieces tumble out behind the crack. Use the existing solid fragment pool, including on Low.
static func _brass_chips(fx, p: Vector3, axis: Vector3, t: float, size: float) -> void:
	var finish := FRAGMENTS.with_interior({}, "sunward")
	var side := axis.cross(Vector3.UP if absf(axis.y) < 0.9 else Vector3.RIGHT).normalized()
	var roll: float = fx.rng.randf() * TAU
	for j: int in 3:
		var spread := side.rotated(axis, roll + TAU * j / 3.0)
		var velocity: Vector3 = (axis + spread * 0.72) * (4.0 + j) * fx.unit
		var profile := (FRAGMENTS.RIB if j == 1 else FRAGMENTS.PLATE) + j
		fx.hit_fragment(p, t + 0.02, 0.43, velocity, clampf(0.52 * size, 0.33, 0.40), 0.95,
			-12.0 if j == 1 else 9.0 + j, 0.35, Color(1.0, 0.57, 0.12), profile, false, finish)


# Each round cracks along its own flight path. Only the closing round lights the air and leaves a spore wisp.
static func _airburst(fx, lk: String, faction: String, p: Vector3, axis: Vector3, t: float, col: Color,
		k: float, pulse: Dictionary, closing: bool) -> void:
	var keep: int = fx.rng.state
	var book := _mod(fx, "res://fx/layers/book.gd")
	var scale := _spark_size(k)
	var size: float = scale * book.size(fx) * float(pulse["size"])
	# The opening glint spans only 20 of its 256 texels. Keep that white heart visible at battle zoom.
	var power := clampf(float(pulse["power"]) * 3.4, 2.8, 3.8) * (0.5 if fx.reduce_flashing else 1.0)
	book.draw(fx, "lw_impact_glints", p, axis, t, 7.65 * size, 0.10, col.lerp(Color.WHITE, 0.88),
		power, Vector3.ZERO, 1.0, 1.0, 80.0)
	# Even a spore casing splits. Cancel each material's lifetime multiplier for the same 0.45 s tail.
	var life := 0.45 / float(SUBSTANCE.motes(faction)["life"])
	var brass := faction == "sunward"
	fx.motes(p, axis, t, faction, (5.0 if brass else 3.2) * size, life, 1.8 if brass else 1.0,
		Color(1.0, 0.74, 0.25) if brass else Color.TRANSPARENT, axis * 3.0 * size * fx.unit)
	if brass and not axis.is_zero_approx():
		_brass_chips(fx, p, axis, t, size)
	if closing:
		fx.light(p, t, 0.12, 2.4, col, 1, 12.0)
		if faction == "chorus":
			_burst(fx, p, axis, t, 1.6 * size, "cool", 0.30, col, 0.45, 0.0, axis * size * fx.unit, 0.24)
	# The old mirror and sentry spent one glint. Others spent two draws, then seven per spark.
	var glint := lk in ["mflak", "gsentry"]
	var count := 4 if glint else (10 if lk == "flak" else 7)
	_card_spend(fx, keep, (1 if glint else 2) + 7 * _spark_count(fx, scale, count))


# Flak on a miss keeps its proximity bursts. A hit puts those rounds into the marked contact instead.
static func _flak(fx, lk: String, from: Vector3, dir: Vector3, to: Vector3, tf: float, col: Color, ka: float, kt: float, rhythm: RandomNumberGenerator, spread: float, src, contact := false, hull_delay := 0.0,
		w := 1, mn := Vector3.ZERO, faction := "") -> float:
	if faction.is_empty():
		faction = _spark_faction(src)
	var dist := maxf(from.distance_to(to), 0.01)
	var spd = 220.0 * fx.unit
	var last = tf
	var nb := 2 if lk == "gsentry" else 3 if lk == "flak" else 4
	var burst := _volley_pattern(rhythm, nb)
	var muzzle_profile: int = {"mflak": MUZZLE_CRYSTAL, "spores": MUZZLE_BIO, "flak": MUZZLE_BALLISTIC}.get(lk, MUZZLE_ENERGY)
	var gap := 0.025 if lk == "gsentry" else 0.06
	if lk == "flak":   # one light a burst: a ballistic muzzle carries none of its own (layers/muzzle.gd light_muzzle)
		fx.light(from + (mn + dir * 0.4).normalized() * 1.1 * ka, tf, 0.24, 3.6, col, 1, 14.0)
	if contact:
		var flight: float = 0.02 if lk == "gflak" else (0.055 if lk == "gsentry" else dist / spd * (2.2 if lk == "spores" else 1.0))
		last += float(burst.back()["phase"]) * gap + flight + hull_delay
	for b in nb:
		var pulse: Dictionary = burst[b]
		var bk: float = ka * float(pulse["size"])
		var pk: float = float(pulse["power"])
		var tb: float = tf + float(pulse["phase"]) * gap
		var fan := 1.5 if lk == "flak" else 0.55 if lk == "gsentry" else 1.0
		var off = fx.rdir() * (2.0 + fx.rng.randf() * 3.0) * kt * spread * fan
		var bp = to + off - dir * (1.0 + fx.rng.randf() * 2.0) * kt
		var ft = from.distance_to(bp) / spd
		if contact:
			bp = to
			ft = last - tb
		var stop: float = last if contact else 0.0
		_muzzle(fx, from, dir, tb, col, bk, 12.0 * float(pulse["size"]), muzzle_profile, src, false, w, mn, b == 0)
		match lk:
			"pflak":
				fx.flight_streak(from, tb, ft, col, 9.0 * pk, 3.5 * bk, 0.32 * bk, BOLT_ENERGY, (bp - from) / ft, 0.0, 0.0, 3.2 * float(pulse["size"]), 18.0 * float(pulse["size"]), stop)
			"gflak":
				if not contact:
					ft = 0.02
				_gauss_wake(fx, from, bp, tb, col * pk, bk, ft, stop)
			"gsentry":
				if not contact:
					ft = 0.055
				fx.flight_streak(from, tb, ft, col, 7.0 * pk, 7.0 * bk, 0.18 * bk, BOLT_ENERGY, (bp - from) / ft, 0.0, 0.0, 2.0, 32.0, stop)
			"spores":
				if not contact:
					ft *= 2.2
				_sprite_bolt(fx, from, tb, ft, col, 1.8 * pk, 0.85 * bk, BOLT_BIO, (bp - from) / ft, 11.0, stop)
			"mflak":
				fx.flight_streak(from, tb, ft, col, 8.0 * pk, 4.5 * bk, 0.24 * bk, BOLT_CRYSTAL, (bp - from) / ft, 0.0, 0.0, 2.4, 22.0, stop)
			_:
				fx.flight_streak(from, tb, ft, col, 8.0 * pk, 1.5 * bk, 0.55 * bk, BOLT_SHELL, (bp - from) / ft, 0.0, 0.0, 4.0, 9.0, stop)
		if contact:
			continue # _impact owns the flash on the surface.
		var t_b: float = tb + ft
		last = maxf(last, t_b)
		_airburst(fx, lk, faction, bp, from.direction_to(bp), t_b, col, kt, pulse, b == nb - 1)

	return last


# Strike craft: a loose formation flies a strafing run past the target, firing as it goes.
# fly_to: where the run flies over (a miss passes beside the hull, tg["pass"]); to: where the craft aim. A miss's
# aim point runs on past the hull and, from wing height, ends below the plane, so the dive never bottoms out on it
# (Fable review of PR 1874, finding 1).
const CRAFT_POOL_CAP := 12
const CRAFT_BANK_MAX := 0.56; const CRAFT_BOMBER_BANK_K := 0.58; const CRAFT_PASS_LIGHT := 2.4
const _CRAFT_RUN_CLEAR := ["gun", "body", "focus", "track", "owner", "home", "pops", "carry", "bank", "lit", "landed", "slot", "lk", "kind", "home_life", "aim_p", "pop_size", "peel", "wing_gen"]
const _CRAFT_POOL_KEYS := ["craft_runs", "craft_pool", "craft_pool_stats", "craft_run_gen"]

static func _strafe_share(owner_root, shot_idx: int, total_shots: int) -> Vector3i:
	var flock = owner_root.get("hull") if is_instance_valid(owner_root) else null
	var craft = flock.get("craft") if is_instance_valid(flock) else null
	var wing_n: int = craft.size() if craft is Array else 0
	if wing_n <= 0 or total_shots <= 1: return Vector3i(3, 0, 0)
	var base: int = wing_n / total_shots
	var extra: int = wing_n % total_shots
	var start_slot: int = base * shot_idx + mini(shot_idx, extra)
	return Vector3i(mini(base + (1 if shot_idx < extra else 0), 3), start_slot % 3, start_slot)

static func _strafe_burst_times(burst: Array, timp: float, delay: float, born: float, run_end: float, impact_at: float) -> Array[float]:
	var times: Array[float] = []
	for pulse: Dictionary in burst: times.append(timp - 0.35 + float(pulse["phase"]) * 0.08 + delay)
	var latest := minf(impact_at, run_end)
	if times.is_empty() or (times[0] >= born and times[-1] < latest - 0.005): return times
	var avail := latest - born
	var start_t := born if avail <= 0.0 else born + minf(0.015, avail * 0.12)
	var room := 0.0 if avail <= 0.0 else maxf(latest - minf(0.03, avail * 0.35) - start_t, 0.0)
	var raw0 := times[0]; var span := maxf(times[-1] - raw0, 0.0)
	var sc := 0.0 if avail <= 0.0 else (minf(1.0, room / span) if span > 1e-6 else 1.0)
	for k in times.size(): times[k] = start_t + (times[k] - raw0) * sc
	return times


static func _strafe(fx, lk: String, from: Vector3, to: Vector3, t0: float, col: Color, fac: Dictionary, ka: float, kt: float, i: int, faction := "sunward", rhythm: RandomNumberGenerator = null, spread := 1.0, fly_to: Variant = null, contact := false, hull_delay := 0.0, total_shots := 1, attacker = null) -> float:
	var aim: Vector3 = to
	if fly_to is Vector3:
		to = fly_to
	var d = (to - from)
	var dist = maxf(d.length(), 1.0)
	var dir = d / dist
	var side = dir.cross(Vector3.UP).normalized()
	var spd = 140.0 * fx.unit
	var eng: Color = fac["engine"]
	# issue 1582: wings patrol high above the ships; an attack pass dives steeply from patrol height onto the target's
	# height, fires on the low pass and climbs back out to patrol height past it (a wing level with its target keeps the
	# old shallow run: start 3 up, end 6 up)
	var start = from - dir * 3.0 + side * (i - 1) * 2.0 + Vector3(0, 3.0, 0)
	var end = to + dir * 25.0 + side * (i - 1) * 4.0 + Vector3(0, 6.0, 0)
	var high: float = maxf(start.y, to.y + 3.0)
	end.y = maxf(end.y, high)
	var low_y: float = to.y + 1.6 * kt
	var flat_d: float = Vector2(to.x - start.x, to.z - start.z).length()
	var run_d: float = maxf(Vector2(end.x - start.x, end.z - start.z).length(), 1.0)
	var pi_u := clampf((flat_d - 3.0) / run_d, 0.2, 0.8)
	# level at patrol height until DIVE_RUN short of the target, then a steep dive; the pull-out climbs over CLIMB_RUN
	# Reduce motion: the dive and climb stretch over three times the ground (a gentle slope) and the craft never bank
	var calm := bool(fx.get("reduce_motion")) if "reduce_motion" in fx else false
	var dk := 3.0 if calm else 1.0
	var dive := {"ya": float(start.y), "yl": low_y, "yb": float(end.y), "pi": pi_u, "calm": calm,
		"pd": maxf(pi_u - DIVE_RUN * dk / run_d, 0.0), "pc": minf(pi_u + CLIMB_RUN * dk / run_d, 1.0)}
	var life = _dive_len(start, end, dive) / spd
	var timp = t0 + life * float(dive["pi"]) - 6.0 / spd
	var impact_at: float = timp + (0.3 if lk == "bombs" else 0.1) + hull_delay
	if rhythm == null:
		rhythm = _volley_rng(fx)
	var raw_root = attacker.get("root") if attacker != null and bool(attacker.get("squadron")) else null
	var owner_root = raw_root if is_instance_valid(raw_root) else null
	var share := _strafe_share(owner_root, i, total_shots)
	var first_t0 := INF; var last_t1 := -INF
	var formation := _volley_pattern(rhythm, 3)
	var peak_delay: float = float(formation[2]["phase"]) * 0.04
	var delay_scale := minf(1.0, maxf(impact_at - t0 - 0.05, 0.0) / peak_delay) if peak_delay > 1e-6 else 1.0
	var pass_lit := i == 0 or total_shots <= 1; var flown := 0; var run_from := (fx.dstate["craft_runs"] as Array).size() if fx.dstate.has("craft_runs") else 0
	for c in 3:
		# craft fire: miniature tracers, bombs or spore sacs
		var burst := _volley_pattern(rhythm, 3)
		if share.x <= 0 or (share.x < 3 and posmod(c - share.y, 3) >= share.x):
			if lk == "bombs" or lk == "sporeb": fx.rng.randf()
			continue
		var slot: int = share.z + flown; flown += 1
		var delay: float = float(formation[c]["phase"]) * 0.04 * delay_scale
		var off = side * (c - 1) * 1.2 * spread + Vector3(0, (c % 2) * 0.6, 0)
		var kind := "spore" if faction == "chorus" or lk == "sporeb" else ("bomber" if lk == "bombs" else "fighter")
		var run := _craft_run(fx, faction, kind, start + off, end + off, t0 + delay, life, HT.craft_length(), dive, aim)
		var peel := -1.0 if c == 0 else (1.0 if c == 2 else (1.0 if (i % 2 == 0) else -1.0))
		run.merge({"slot": slot, "lk": lk, "kind": kind, "aim_p": aim, "pop_size": (1.05 if lk == "guns" else 1.25) * ka, "peel": peel})
		var r_end: float = float(run["t0"]) + float(run["life"])
		if owner_root != null:
			var home_p: Vector3 = owner_root.wing_slot_world(slot) if owner_root.has_method("wing_slot_world") else (from + off)
			var home := _craft_home_plan(start + off, end + off, float(run["life"]), home_p, peel, calm, fx.unit)
			run.merge({"home": home, "home_life": float(home["life"]), "owner": weakref(owner_root)})
			first_t0 = minf(first_t0, float(run["t0"])); last_t1 = maxf(last_t1, r_end + float(home["life"]))
		if pass_lit: run["lit"] = true; pass_lit = false
		var times := _strafe_burst_times(burst, timp, delay, float(run["t0"]), r_end, impact_at)
		var pops: Array = []
		for s in 3:
			var pulse: Dictionary = burst[s]
			var tsh: float = times[s]
			var ps = _dive_pos(start + off, end + off, dive, clampf((tsh - float(run["t0"])) / float(run["life"]), 0.0, 1.0))
			var speed := 50.0 if lk == "bombs" else (45.0 if lk == "sporeb" else 260.0)
			var ft: float = maxf(impact_at - tsh, 1e-4) if contact else maxf(ps.distance_to(aim) / speed, 0.01)
			var velocity: Vector3 = (aim - ps) / maxf(ft, 0.0001)
			var stop: float = impact_at if contact else 0.0
			match lk:
				"bombs":
					if s == 0:
						_sprite_bolt(fx, ps, tsh, ft, col, 1.7, 0.65, BOLT_BOMB, velocity, 9.0, stop)
						pops.append([tsh, col])
				"sporeb":
					if s == 0:
						_sprite_bolt(fx, ps, tsh, ft, col, 1.8, 0.7, BOLT_BIO, velocity, 10.0, stop)
						pops.append([tsh, col])
				_:
					if run.has("gun"):
						run["shots"].append({"at": tsh, "stop": stop, "col": col, "power": 8.0 * float(pulse["power"]),
							"length": 3.5 * ka, "width": 0.35 * ka * float(pulse["size"])})
					else:
						fx.flight_streak(ps, tsh, ft, col, 8.0 * float(pulse["power"]), 3.5 * ka, 0.35 * ka * float(pulse["size"]), BOLT_SHELL, velocity, 0.0, 0.0, 0.0, 0.0, stop)
						pops.append([tsh, col])
		if not pops.is_empty(): run["pops"] = pops
	if owner_root != null and last_t1 > -INF:
		if owner_root.has_method("hide_wing_craft"):
			var wgen: int = owner_root.hide_wing_craft(first_t0, last_t1, fx.now, i == 0 or total_shots <= 1)
			if fx.dstate.has("craft_runs"):
				for ri in range(run_from, (fx.dstate["craft_runs"] as Array).size()): (fx.dstate["craft_runs"][ri] as Dictionary)["wing_gen"] = wgen
		elif owner_root.has_method("hold_wing_orbit"): owner_root.hold_wing_orbit(last_t1)
	return impact_at


# Launch and attack passes use the same faction geometry as the parked wing.
# fx.now owns these runs, including accelerated playback and deterministic probes.
# issue 1582: the attack pass's line. Across the ground it runs straight from a to b; in height it dives from patrol
# height (ya) to the low pass (yl) at share pi of the run, steepest in the middle of the dive, then pulls out and climbs
# back to yb. An empty dive is the old straight run.
const DIVE_RUN := 14.0    # issue 1582: ground covered by the dive itself (world units): short, so the dive is steep
const CLIMB_RUN := 24.0   # ground covered by the climb back out to patrol height


static func _dive_pos(a: Vector3, b: Vector3, dive: Dictionary, u: float) -> Vector3:
	var p := a.lerp(b, u)
	if dive.is_empty():
		return p
	var off := a.y - float(dive["ya"])   # a carries its own formation offset; keep it through the dive
	var pi_u := float(dive["pi"])
	var pd := float(dive.get("pd", 0.0))
	var pc := float(dive.get("pc", 1.0))
	if u <= pd:
		p.y = a.y
	elif u <= pi_u:
		var k := (1.0 - cos(PI * (u - pd) / maxf(pi_u - pd, 1e-3))) * 0.5
		p.y = lerpf(a.y, float(dive["yl"]) + off, k)
	elif u <= pc:
		var k2 := (1.0 - cos(PI * (u - pi_u) / maxf(pc - pi_u, 1e-3))) * 0.5
		p.y = lerpf(float(dive["yl"]) + off, float(dive["yb"]) + off, k2)
	else:
		p.y = float(dive["yb"]) + off
	return p


static func _dive_len(a: Vector3, b: Vector3, dive: Dictionary) -> float:
	var n := 16
	var d := 0.0
	var prev := _dive_pos(a, b, dive, 0.0)
	for k in range(1, n + 1):
		var q := _dive_pos(a, b, dive, float(k) / n)
		d += prev.distance_to(q)
		prev = q
	return d

static func _craft_h(p0: Vector3, m0: Vector3, p1: Vector3, m1: Vector3, u: float, deriv := false) -> Vector3:
	var u2 := u * u
	return p0 * (6.0 * u2 - 6.0 * u) + m0 * (3.0 * u2 - 4.0 * u + 1.0) + p1 * (-6.0 * u2 + 6.0 * u) + m1 * (3.0 * u2 - 2.0 * u) if deriv else p0 * (2.0 * u2 * u - 3.0 * u2 + 1.0) + m0 * (u2 * u - 2.0 * u2 + u) + p1 * (-2.0 * u2 * u + 3.0 * u2) + m1 * (u2 * u - u2)

static func _craft_home_plan(start: Vector3, end: Vector3, life: float, home_p: Vector3, peel: float, calm: bool, unit_k: float) -> Dictionary:
	var flat := Vector3(end.x - start.x, 0.0, end.z - start.z); var flen := flat.length()
	var dir0 := flat / flen if flen > 1e-4 else Vector3.RIGHT; var side0 := dir0.cross(Vector3.UP).normalized()
	var spd0 := maxf(flen / maxf(life, 0.05), 60.0 * unit_k); var rad := (20.0 if calm else 16.0) * unit_k; var th := PI * 0.60
	var pm := end + dir0 * (rad * sin(th)) + side0 * (peel * rad * (1.0 - cos(th)))
	var dir_m := (dir0 * cos(th) + side0 * (peel * sin(th))).normalized(); var spd_m := maxf(spd0 * 0.72, 92.0 * unit_k); var spd3 := 70.0 * unit_k
	var t1 := clampf((rad * th) / maxf((spd0 + spd_m) * 0.5, 1.0), 0.22, 0.32); var max_home := clampf(1.60 - life, t1 + 0.34, 0.94)
	var t2 := clampf(pm.distance_to(home_p) * 1.04 / maxf((spd_m + spd3) * 0.5, 1.0), 0.34, maxf(max_home - t1, 0.34))
	return {"p0": end, "v0": dir0 * spd0, "pm": pm, "vm": dir_m * spd_m, "dir_m": dir_m, "t1": t1, "t2": t2, "life": t1 + t2, "spd3": spd3, "peel": peel, "home_p": home_p}

static func _craft_home_eval(h: Dictionary, t: float, p3: Vector3, deriv := false) -> Vector3:
	var t1 := float(h["t1"])
	if t <= t1:
		var r1 := _craft_h(h["p0"], Vector3(h["v0"]) * t1, h["pm"], Vector3(h["vm"]) * t1, clampf(t / t1, 0.0, 1.0), deriv)
		return r1 / t1 if deriv else r1
	var t2 := float(h["t2"]); var pm: Vector3 = h["pm"]; var dir_m: Vector3 = h["dir_m"]
	var to_p3 := Vector3(p3.x - pm.x, 0.0, p3.z - pm.z); var chord := to_p3.normalized() if to_p3.length() > 1e-3 else -dir_m
	var refl := chord * (2.0 * maxf(0.25, dir_m.dot(chord))) - dir_m
	var r2 := _craft_h(pm, Vector3(h["vm"]) * t2, p3, (refl.normalized() if refl.length() > 1e-3 else chord) * float(h["spd3"]) * t2, clampf((t - t1) / t2, 0.0, 1.0), deriv)
	return r2 / t2 if deriv else r2

static func _craft_muzzle_fx(fx, run: Dictionary, pos: Vector3, dir: Vector3, col: Color, size: float, lk: String) -> void:
	var book = _mod(fx, "res://fx/layers/book.gd")
	if book != null and book.has("lw_muzzle_pop"):
		var keep: int = fx.rng.state
		book.draw(fx, "lw_muzzle_pop", pos, dir, fx.now, size, 0.11, col.lerp(Color.WHITE, 0.25), 0.95 if fx.reduce_flashing else 1.45, Vector3.ZERO, 0.9, 1.0, 12.0)
		_card_spend(fx, keep, 0)
	if bool(run.get("lit", false)):
		run["lit"] = false
		if fx.quality != "low": fx.light(pos, fx.now, 0.18, CRAFT_PASS_LIGHT if lk == "guns" else (2.0 if lk == "bombs" else 1.8), col, 1, 12.0)


static func _craft_stat(fx, field: String) -> void:
	var s: Dictionary = fx.dstate.get_or_add("craft_pool_stats", {"builds": 0, "reuses": 0, "recycles": 0, "frees": 0})
	s[field] = int(s.get(field, 0)) + 1

static func _free_craft_node(node) -> void:
	if is_instance_valid(node) and not node.is_queued_for_deletion():
		if node.has_meta("craft_gun"): node.remove_meta("craft_gun")
		node.queue_free()

static func _recycle_craft_run(fx, r: Dictionary) -> void:
	r["gen"] = -1
	if r.has("shots"): (r["shots"] as Array).clear()
	for k in _CRAFT_RUN_CLEAR: r.erase(k)
	var node = r.get("node", null)
	if not is_instance_valid(node) or node.is_queued_for_deletion(): return
	var key := String(r.get("pool_key", ""))
	var stock: Array = fx.dstate.get_or_add("craft_pool", {}).get_or_add(key, []) if not key.is_empty() else []
	if not key.is_empty() and stock.has(node): return
	if not key.is_empty() and stock.size() < CRAFT_POOL_CAP:
		node.rearm(node.length, 0.0); node.active = false
		stock.append(node); _craft_stat(fx, "recycles")
	else:
		_free_craft_node(node); _craft_stat(fx, "frees")

static func _release_craft_pool(fx) -> void:
	for r: Dictionary in (fx.dstate["craft_runs"] if fx.dstate.has("craft_runs") else []):
		r["gen"] = -1
		var owner = (r["owner"] as WeakRef).get_ref() if r.get("owner", null) is WeakRef else null
		if is_instance_valid(owner) and owner.has_method("restore_wing_craft"): owner.restore_wing_craft()
		if r.has("shots"): (r["shots"] as Array).clear()
		_free_craft_node(r.get("node", null))
	for stock in (fx.dstate["craft_pool"] if fx.dstate.has("craft_pool") else {}).values():
		for node in stock: _free_craft_node(node)
	for k in _CRAFT_POOL_KEYS: fx.dstate.erase(k)


static func _craft_run(fx, faction: String, kind: String, from: Vector3, to: Vector3, t0: float, life: float, size: float, dive := {}, focus: Variant = null) -> Dictionary:
	var key := "%s|%s|%s|%s" % [WING.model_res(faction, kind), WING._model_code(faction, kind), faction, kind]
	var stock: Array = fx.dstate.get_or_add("craft_pool", {}).get_or_add(key, [])
	var node: Node3D = null
	while not stock.is_empty():
		var cand = stock.pop_back()
		if is_instance_valid(cand) and not cand.is_queued_for_deletion():
			node = cand; break
	var live_calm := bool(fx.get("reduce_motion")) if "reduce_motion" in fx else false
	if node != null:
		if node.has_method("set_calm"): node.set_calm(live_calm, true)
		node.rearm(size, t0 * 3.0); _craft_stat(fx, "reuses")
	else:
		node = WING.new(); node.name = "fx_strike_craft"
		if node.has_method("set_calm"): node.set_calm(live_calm, true)
		fx.add_child(node); node.setup(faction, kind, size, 1, t0 * 3.0)
		node.set_process(false); node.visible = false
		_craft_stat(fx, "builds")
	var gen: int = int(fx.dstate.get("craft_run_gen", 0)) + 1
	fx.dstate["craft_run_gen"] = gen
	var runs: Array = fx.dstate.get("craft_runs", [])
	var run := {"node": node, "a": from, "b": to, "t0": t0, "life": maxf(life, 0.05), "dive": dive, "pool_key": key, "gen": gen}
	if focus is Vector3 and faction == "glasswrights" and kind == "fighter" and not node.craft.is_empty():
		var body := node.craft[0] as Node3D
		var cached: Variant = node.get_meta("craft_gun") if node.has_meta("craft_gun") else null
		var mount = cached if cached is Object else null
		if not node.has_meta("craft_gun"):
			var built := HULL.new(); built._read_turrets(body)
			if not built.flex_mounts.is_empty():
				built._read_points(body); mount = built
			node.set_meta("craft_gun", mount if mount != null else false)
		if mount != null:
			run.merge({"gun": mount, "body": body, "focus": focus, "aim_next": -INF, "shots": []})
			if fx.round_log != null: (fx.round_log as Array).append({"run": run})
	runs.append(run)
	fx.dstate["craft_runs"] = runs
	return run


static func _craft_muzzle(run: Dictionary) -> Vector3:
	var gun = run["gun"]
	var k: int = gun.flex_mounts[0]
	var pt: Dictionary = gun._first_muzzle(k)
	if pt.is_empty() or gun.turret_jammed(k):
		return Vector3.INF
	return (run["body"] as Node3D).to_global(gun.muzzle_at(pt, float(gun.turrets[k]["yaw"]))["p"])


static func _craft_focus(run: Dictionary) -> Vector3:
	return run["track"]["aim"]["p"] if run.has("track") else run["focus"]


static func _craft_shots(fx, run: Dictionary) -> void:
	var pending: Array = run["shots"]
	var run_end: float = float(run["t0"]) + float(run["life"]) if run.has("t0") and run.has("life") else INF
	for i in range(pending.size() - 1, -1, -1):
		var shot: Dictionary = pending[i]
		if fx.now < float(shot["at"]):
			continue
		pending.remove_at(i)
		if fx.now >= run_end:
			continue
		var from := _craft_muzzle(run)
		var to := _craft_focus(run)
		var stop := float(shot["stop"])
		var life: float = stop - fx.now if stop > 0.0 else from.distance_to(to) / (260.0 * fx.unit)
		if from.is_finite() and life > 0.0:
			if run.has("track"): fx.round_log = []
			fx.flight_streak(from, fx.now, life, shot["col"], shot["power"], shot["length"], shot["width"],
				BOLT_SHELL, (to - from) / life, 0.0, 0.0, 0.0, 0.0, stop)
			if run.has("track"):
				for part: Dictionary in fx.round_log:
					_track_part(run["track"], part, from, to, stop)
				fx.round_log = null
			var mdir := (to - from).normalized() if from.distance_squared_to(to) > 1e-6 else Vector3.RIGHT
			_craft_muzzle_fx(fx, run, from, mdir, shot["col"], float(run.get("pop_size", 1.05)), String(run.get("lk", "guns")))

static func _craft_pops(fx, r: Dictionary, node: Node3D, run_end: float) -> void:
	if not r.has("pops"): return
	var pending: Array = r["pops"]; var aim_p: Vector3 = r.get("aim_p", Vector3.ZERO)
	for j in range(pending.size() - 1, -1, -1):
		var item: Array = pending[j]
		if fx.now < float(item[0]): continue
		pending.remove_at(j)
		if fx.now >= run_end: continue
		var from: Vector3 = node.muzzle_world(0) if node.has_method("muzzle_world") else node.global_position
		_craft_muzzle_fx(fx, r, from, (aim_p - from).normalized() if from.distance_squared_to(aim_p) > 1e-6 else node.basis.x.normalized(), item[1], float(r.get("pop_size", 1.05)), String(r.get("lk", "guns")))

static func _craft_update(fx, dt: float) -> void:
	if not fx.dstate.has("craft_runs"): return
	var runs: Array = fx.dstate["craft_runs"]
	var live_calm := bool(fx.get("reduce_motion")) if "reduce_motion" in fx else false
	for i in range(runs.size() - 1, -1, -1):
		var r: Dictionary = runs[i]; var has_owner := r.has("owner")
		var owner = (r["owner"] as WeakRef).get_ref() if has_owner and r["owner"] is WeakRef else null
		var owner_alive := is_instance_valid(owner) and not bool(owner.get("dead")) and float(owner.get("fleeing")) <= 0.0
		var r_gen := int(r.get("wing_gen", 0)); var gen_ok: bool = is_instance_valid(owner) and bool(owner.has_method("_sync_wing_craft_visibility")) and (r_gen == 0 or r_gen == int(owner.get("_wing_gen")))
		var node = r.get("node", null)
		if not is_instance_valid(node) or node.is_queued_for_deletion():
			if gen_ok: owner._sync_wing_craft_visibility(fx.now)
			runs.remove_at(i); continue
		var age: float = fx.now - float(r.t0); var pass_life := float(r.life)
		var home: Variant = r.get("home", null); var home_life := float(r.get("home_life", 0.0)) if home is Dictionary else 0.0
		var carry: Variant = r.get("carry", null); var is_home := home is Dictionary and not (carry is Dictionary)
		var total_life := float(carry["t0"]) - float(r.t0) + float(carry["dur"]) if carry is Dictionary else pass_life + home_life
		if age < 0.0:
			if gen_ok: owner._sync_wing_craft_visibility(fx.now)
			continue
		if age >= total_life + (-1e-5 if is_home else 0.65):
			if is_home and owner_alive and not bool(r.get("landed", false)) and age - total_life < 0.25:
				var p3_e: Vector3 = owner.wing_slot_world(int(r.get("slot", 0))) if owner.has_method("wing_slot_world") else Vector3((home as Dictionary)["home_p"])
				var fv_e := _craft_home_eval(home, home_life, p3_e, true); fv_e.y = 0.0; var fd_e := fv_e.normalized() if fv_e.length() > 1e-4 else Vector3.RIGHT
				node.position = p3_e; node.basis = Basis(Vector3.UP, atan2(-fd_e.z, fd_e.x)); r["landed"] = true
				if owner.has_method("land_wing_craft"): owner.land_wing_craft(int(r.get("slot", 0)), node.global_transform, r_gen)
			_recycle_craft_run(fx, r); runs.remove_at(i)
			if gen_ok:
				var more := false
				for o: Dictionary in runs:
					if o.get("owner", null) is WeakRef and (o["owner"] as WeakRef).get_ref() == owner and int(o.get("wing_gen", 0)) == r_gen: more = true; break
				if not more: owner._sync_wing_craft_visibility(fx.now)
			continue
		if dt <= 0.0 and node.has_method("set_calm"): node.set_calm(live_calm, true)
		elif "calm" in node: node.calm = live_calm
		var dive: Variant = r.get("dive", null); var has_dive := dive is Dictionary and not (dive as Dictionary).is_empty()
		var bank_max := CRAFT_BANK_MAX * (CRAFT_BOMBER_BANK_K if String(r.get("kind", "fighter")) == "bomber" else 1.0)
		var peel := float(r.get("peel", float((home as Dictionary).get("peel", 1.0)) if home is Dictionary else 1.0))
		var flare := 0.0; var fade_k := 1.0; var trail_k := 1.0; var pos := Vector3.ZERO; var fwd := Vector3.RIGHT; var target_bank := 0.0
		if age <= pass_life or not (home is Dictionary):
			var progress := clampf(age / pass_life, 0.0, 1.0); var dd: Dictionary = dive if has_dive else {}
			pos = _dive_pos(r.a, r.b, dd, progress); var du := minf(0.015, minf(progress, 1.0 - progress))
			fwd = _dive_pos(r.a, r.b, dd, progress + du) - _dive_pos(r.a, r.b, dd, progress - du) if du > 1e-4 else (Vector3(r.b.x - r.a.x, 0.0, r.b.z - r.a.z) if has_dive else r.b - r.a)
			if fwd.length() < 1e-4: fwd = r.b - r.a
			if has_dive:
				var pi_u := float(dd["pi"]); var entry_dur := clampf(pass_life * pi_u * 0.85, 0.06, 0.11)
				if age < entry_dur:
					var eu := sin(PI * clampf(age / entry_dur, 0.0, 1.0)); flare = eu * (0.35 if fx.reduce_flashing else 1.0)
					if not live_calm: target_bank = peel * bank_max * eu
				elif not live_calm and progress > pi_u: target_bank = peel * bank_max * smoothstep(pi_u, 1.0, progress)
		elif has_owner and not owner_alive:
			var h: Dictionary = home; var ht := age - pass_life
			if not (carry is Dictionary):
				var ct0 := clampf(ht, 0.0, home_life); var cp: Vector3 = node.position if node.visible else _craft_home_eval(h, ct0, h["home_p"])
				var cv: Vector3 = _craft_home_eval(h, ct0, h["home_p"], true); cv.y = 0.0
				carry = {"p": cp, "v": cv if cv.length() >= 10.0 else h["v0"], "t0": fx.now, "dur": 0.55}; r["carry"] = carry
				total_life = (float(carry["t0"]) - float(r.t0)) + 0.55
			var cd: Dictionary = carry; var cdur := float(cd["dur"]); var cu := clampf((fx.now - float(cd["t0"])) / cdur, 0.0, 1.0)
			pos = Vector3(cd["p"]) + Vector3(cd["v"]) * (cu * cdur * (1.0 - 0.25 * cu))
			fwd = Vector3(cd["v"]) * (1.0 - 0.5 * cu); fade_k = 1.0 - smoothstep(0.35, 1.0, cu); trail_k = fade_k
		else:
			var h: Dictionary = home; var ct := clampf(age - pass_life, 0.0, home_life); var hu := ct / maxf(home_life, 0.05)
			var p3: Vector3 = owner.wing_slot_world(int(r.get("slot", 0))) if owner_alive and owner.has_method("wing_slot_world") else Vector3(h["home_p"])
			pos = _craft_home_eval(h, ct, p3); fwd = _craft_home_eval(h, ct, p3, true); trail_k = 1.0 - smoothstep(0.75, 1.0, hu)
			if not live_calm:
				var t_lo := maxf(ct - 0.015, 0.0); var t_hi := minf(ct + 0.015, home_life)
				var v0 := _craft_home_eval(h, t_lo, p3, true); var v1 := _craft_home_eval(h, t_hi, p3, true); v0.y = 0.0; v1.y = 0.0
				if v0.length() > 1e-3 and v1.length() > 1e-3:
					target_bank = clampf(-v0.normalized().cross(v1.normalized()).y / maxf(t_hi - t_lo, 1e-4) * 0.085, -bank_max, bank_max) * (1.0 - smoothstep(0.75, 1.0, hu))
		fwd = fwd.normalized() if fwd.length() > 1e-4 else Vector3.RIGHT; var flat := Vector3(fwd.x, 0.0, fwd.z); if flat.length() < 1e-4: flat = Vector3.RIGHT
		var bank := target_bank
		if r.has("bank") and dt > 0.0:
			var step_dt := minf(dt, 1.0 / 30.0)
			bank = move_toward(float(r["bank"]), target_bank, 5.5 * step_dt) if live_calm else lerpf(float(r["bank"]), target_bank, 1.0 - exp(-18.0 * step_dt))
		r["bank"] = bank; node.visible = true; node.position = pos; node.active = age < total_life
		node.basis = Basis(Vector3.UP, atan2(-flat.z, flat.x)) * Basis(Vector3(0, 0, 1), asin(clampf(fwd.y, -1.0, 1.0))) * Basis(Vector3(1, 0, 0), bank)
		if node.has_method("set_visual_state"): node.set_visual_state(flare, fade_k, trail_k)
		for c in node.craft: c.visible = node.active
		node.step(dt)
		if gen_ok: owner._sync_wing_craft_visibility(fx.now)
		if r.has("gun"):
			var gun = r["gun"]
			if fx.now >= float(r["aim_next"]):
				if age <= pass_life * (float((dive as Dictionary)["pi"]) if has_dive else 1.0):
					var at: Vector3 = (r["body"] as Node3D).to_local(_craft_focus(r))
					for k in gun.flex_mounts:
						gun.turret_aim(k, at, fx.now)
					r["aim_next"] = fx.now + 0.12
				else:
					for k in gun.flex_mounts:
						gun.turret_release(k, fx.now)
					r["aim_next"] = INF
			gun.turret_step(fx.now)
			_craft_shots(fx, r)
		_craft_pops(fx, r, node, float(r.t0) + pass_life)
		_wing_trail_update(fx, node)


# Issue 2042 item 4: squadron_wing.gd now natively owns SH.CRAFT_TRAIL and updates its uniforms in step().
# Keep this hook for kit_trails discovery and any non-native fallback without duplicating per-step uniform writes.
static func _wing_trail_update(fx, wing) -> void:
	if wing == null or not is_instance_valid(wing):
		return
	if not wing.has_meta("kit_trails"):
		var materials: Array = []
		var fallback := false
		for trail in wing.trails:
			var material: ShaderMaterial = trail.get("mat") as ShaderMaterial
			if material == null:
				fallback = true
				material = fx.mat(SH.CRAFT_TRAIL, 1)
				material.set_shader_parameter("trail_len", wing.length)
				material.set_shader_parameter("width_k", 0.048 if wing.faction == "chorus" else 0.026)
				material.set_shader_parameter("alpha_k", 0.22 if wing.faction == "chorus" else 0.56)
				material.set_shader_parameter("life", wing.trail_life)
				material.set_shader_parameter("trail_style", 1.0 if wing.faction == "chorus" else (2.0 if wing.faction == "glasswrights" else 0.0))
				trail.node.material_override = material
				trail["mat"] = material
			materials.append(material)
		wing.set_meta("kit_trails", materials)
		wing.set_meta("kit_trails_fallback", fallback)
	if not bool(wing.get_meta("kit_trails_fallback", false)):
		return
	var materials: Array = wing.get_meta("kit_trails")
	for i in mini(materials.size(), wing.craft.size()):
		var material: ShaderMaterial = materials[i]
		material.set_shader_parameter("clock_now", wing.clock)
		var stern: Vector3 = wing.craft[i].to_global(wing._stern)
		material.set_shader_parameter("head_world", stern)
		var history: Array = wing.trails[i].hist
		if not history.is_empty():
			material.set_shader_parameter("newest_birth", float(history[0][1]))
			material.set_shader_parameter("anchor_ready", 1.0)
		else:
			material.set_shader_parameter("anchor_ready", 0.0)


# Issue 1528: the first torpedo or rocket salvo of a battle stalled 135 to 145 ms on the PC (1379 RUN8). Its first round
# read the kit body glb from disk, built its hull-finish materials and nozzle copies, and compiled their pipelines and the
# kit trail's, all in the fight. Load every body the fleets on the board can fire and draw it once in the warm-up grid
# (lit and nozzle-dark surfaces both), with a kit trail strip in its own vertex format. Returns the bodies warmed.
# Issue 2200 (Duet FX and battle perf audit F5): the Chorus Acid Thorn bolt is one of these kit bodies too (a built bone
# thorn, fx_acid_thorn.gd), so it belongs in the warm list; without it the first Chorus volley read and built it in the
# fight. Every look under fx/munition_bodies/ is named here, and the issue 2200 check proves the list covers the folder.
# Issue 2200: the munition kits in fx/munition_bodies, read from the folder: {faction: [look, ...]} from "<stem>_<look>.glb",
# keyed by game id (R590).
# An exported build lists the .glb.import files instead of the .glb, so both name shapes count once.
static func munition_kits() -> Dictionary:
	var out := {}
	var dir := DirAccess.open(MUNITIONS_DIR)
	if dir == null:
		return out
	for f in dir.get_files():
		var name := str(f).trim_suffix(".import")
		if not name.ends_with(".glb"):
			continue
		var base := name.get_basename()
		var cut := base.find("_")
		if cut <= 0:
			continue
		var faction := FactionIds.canon(base.substr(0, cut))   # R590: keyed by game id; the file keeps the stem
		var look := base.substr(cut + 1)
		if not out.has(faction):
			out[faction] = []
		if not (out[faction] as Array).has(look):
			out[faction].append(look)
	return out
# only: issue 3990's stage delta (fx.gd warmup_delta) names just the factions new to a kept stage; their bodies, not the
# kit trail the stage's first warm-up already drew. Empty: every faction in the battle, and the trail.
static func warm_munitions(fx, parent: Node3D, only := {}) -> int:
	var factions := only.duplicate()
	if only.is_empty():
		for s in fx.ships.values():
			factions[String(s.faction)] = true
	var warmed := 0
	var slot := 0
	# Issue 2200: every kit in the folder, not a fixed list of looks, so a new kit is warmed as soon as it is added.
	var looks := munition_kits()
	for faction in factions:
		for lk in looks.get(FactionIds.canon(faction), []):
			var path: String = munition_path(faction, lk)
			var key := munition_key(faction, lk)
			if not fx.dstate.has(key):
				fx.dstate[key] = _load_munition(path, faction)
			var parts: Array = fx.dstate[key]
			if parts.is_empty():
				continue
			warmed += 1
			for dark in [false, true]:
				var body := _build_munition(parts)
				if dark:
					for row in body.get_meta("nozzles", []):
						(row[0] as MeshInstance3D).set_surface_override_material(int(row[1]), row[3])
				body.position = Vector3(-6.0 + slot * 1.5, -3.0, 0.0) * fx.unit
				body.scale = Vector3.ONE * fx.unit
				parent.add_child(body)
				slot += 1
	if not only.is_empty():
		return warmed
	# the kit trail: its strip has its own vertex format (position and UV only), so a box does not warm it
	var trail := MeshInstance3D.new()
	trail.mesh = kit_trail_strip(fx)
	var tm: ShaderMaterial = fx.mat(kit_trail_shader_code(), 1, "", "kit trail")
	var at: Vector3 = parent.global_position if parent.is_inside_tree() else Vector3.ZERO
	var pts := PackedVector4Array()
	pts.resize(KIT_TRAIL_PTS)
	for i in KIT_TRAIL_PTS:
		pts[i] = Vector4(at.x + float(i) * 0.1 * fx.unit, at.y, at.z, fx.now)
	tm.set_shader_parameter("pts", pts)
	tm.set_shader_parameter("count", KIT_TRAIL_PTS)
	tm.set_shader_parameter("eng", Vector4(0.01, 0.01, 0.01, 0.01))
	trail.material_override = tm
	trail.extra_cull_margin = 16384.0
	parent.add_child(trail)
	return warmed


static func warm_craft_trail(fx, parent: Node3D) -> void:
	# Warm the real ImmediateMesh format, not a box with different attributes.
	var wing := WING.new()
	parent.add_child(wing)
	wing.setup("meridian", "fighter", 1.0, 1, 0.0)
	wing.set_process(false)
	wing.step(0.04)
	wing.step(0.04)
	_wing_trail_update(fx, wing)


# ---------------------------------------------------------------- impacts

# The weapon sets the size, timing and direction. The target sets what comes off the hull (R412).
const METAL_EMBER := Color(0.42, 0.07, 0.02)


static func _impact_response(target) -> Dictionary:
	return _response_for(target.faction) if target != null else SUBSTANCE.response(FLOOK.FALLBACK)


# Issue 4154: a gun's own splinters (muzzle, flak burst, a beam's shed). Living guns spit spores, not pieces of themselves.
static func _gun_motes(fx, faction: String, p: Vector3, axis: Vector3, T: float, size: float, life: float, power: float,
		tint := Color.TRANSPARENT) -> void:
	if SUBSTANCE.motes(faction)["from_guns"]:
		fx.motes(p, axis.normalized() if axis.length_squared() > 1e-6 else Vector3.UP, T, faction, size, life, power, tint)


# Issue 4154: what the struck hull is made of, thrown as one baked burst (fx.motes) in place of `count` streaks. `draws` is
# what each streak used to take from the effects stream; the burst still takes it, so later effects keep their scatter.
static func _substance_motes(fx, faction: String, p: Vector3, n: Vector3, axis: Vector3, T: float, k: float, count: int, speed: float,
		fam: String, draws: int, tint := Color.TRANSPARENT, spread := 0.55,
		width_k := 1.0, drift := Vector3.ZERO, min_up := 0.08) -> void:
	if count <= 0 or not p.is_finite():
		return
	var floor_up := maxf(min_up, 0.08)
	var aim := _outward(n, axis.normalized(), floor_up)
	var life := clampf((0.54 + speed * 0.009) * _spark_size(k), SPARK_LIFE.x, 1.10)
	var width := k * clampf(1.4 + speed * 0.065, 1.7, 4.0) * width_k
	var power := clampf(float(count) * 0.085, 0.34, 1.2)
	var drawn: bool = fx.motes(p, aim, T, faction, width, life, power, tint, drift)
	if not drawn and fx.quality != "low" and not fx.dstate.has("motes_atlas_warned"):
		fx.dstate["motes_atlas_warned"] = true
		push_warning("The %s splinter card is missing or has the wrong size. Using compact ember particles." % faction)
	var fallback_tint: Color = tint if tint.a > 0.0 else SUBSTANCE.motes(faction)["tint"]
	if fallback_tint.a <= 0.0:
		fallback_tint = Color(1.0, 0.44, 0.12)
	# Keep the hit profiler's historical "spark" category, now counting compact motes, not streaks.
	for j in count:
		var v: Vector3 = _outward(n, fx.rcone(aim, spread), floor_up) * speed * k * fx.unit * 0.55
		for i in maxi(0, draws - 2):
			fx.rng.randf()
		if not drawn and fx.quality != "low":   # issue 4212: Low draws the authored card or nothing, never code embers
			var state: int = fx.rng.state
			# A round, cooling point with no elongated mesh or tail. Preserve the hit's normal RNG budget.
			fx.spr(p, T + j * 0.008, life, fallback_tint, 1.8 * power * (0.68 if fx.reduce_flashing else 1.0), 0.10 * k, 0.06 * k,
				SH.TICK_EMBER, v, 2.0, 0.0, 0.35 * k, 4.5)
			fx.rng.state = state
		_note(fx, "spark", fam, v, n, life)


# Torn lumps and ichor off living tissue. Its drops and mist already take their own random draws, so this takes none.
static func _wet_motes(fx, p: Vector3, n: Vector3, axis: Vector3, T: float, size: float, faction: String,
		drift := Vector3.ZERO, min_up := 0.25) -> void:
	fx.motes(p, _outward(n, axis, min_up), T, faction, clampf(size, 0.9, 5.0), 0.85, 1.0, Color.TRANSPARENT, drift)


static func _response_for(faction: String) -> Dictionary:
	var response := SUBSTANCE.response(faction)
	if faction == "chorus":
		return response.merged({"faction": faction, "tint": FLOOK.ichor(faction), "mist": FLOOK.scorch(faction)})
	return response.merged({"faction": faction})


static func _impact_color(response: Dictionary, target, fallback: Color) -> Color:
	if response.get("faction_glow", false):
		return target.fac.damage_glow
	return response.get("tint", fallback)


static func _impact_flash(fx, target, p: Vector3, n: Vector3, T: float, k: float, size: float, life: float,
		col: Color, px: float, response: Dictionary, lift: float, strength := 4.5, site := {}) -> void:
	if response.get("hot_plate", false):
		_burst(fx, p + n * lift, n, T, size, "flash", life, col, strength, px)
	else:
		_staged_hit(fx, target, p, T, false, k, n, px / BURST_PX_K, col, true, life, lift,
			false, false, Callable(), site if site.has("surface_frame") else {})


static func _impact_gas(fx, p: Vector3, n: Vector3, T: float, k: float, col: Color, count: int,
		size: float, fam: String, alpha: float, response: Dictionary, axis := Vector3.ZERO, surface_src = null, surface_frame = null) -> void:
	if SMOKE.impact_gas(fx, p, n, T, k, col, count, size, fam, alpha, response, axis):
		if surface_src != null:
			fx.record_surface_origin(surface_src, "hit puff", p, surface_frame)
		return
	var kind: int = response.gas_kind
	if kind != 0:
		_gas_cloud(fx, p, n, T, k, response.get("mist", col), count, size, fam, alpha, kind, axis, GAS_LIFE, surface_src, surface_frame)


static func _impact_embers(fx, p: Vector3, n: Vector3, T: float, k: float, count: int, fam: String,
		response: Dictionary, target, col := METAL_EMBER, axis := Vector3.ZERO) -> void:
	var LI = LAYERS.mod("impact")   # issue 2436 impact layer: embers in the struck hull's spark colour
	if LI != null and LI.embers(fx, load("res://fx/fx_weapons.gd"), p, n, T, k, count, fam, response, target, axis):
		return
	if response.fire_body:
		var ember: Color = target.fac.damage_glow * 0.35 if response.get("faction_glow", false) else col
		_embers(fx, p, n, T, k, count, fam, ember, SH.TICK_EMBER if response.get("faction_glow", false) else fx.HOT_FLECK_SPRITE, axis)


# Issue 461: the weapon family whose hit recipe a look uses (deaths_and_hits.md "The hits, upgraded"). Shell: a spark
# cone that skips off the plate. Energy: a splash that runs along the plate and a short scorch. Lance: a contact burn that
# crawls while the beam dwells. Torpedo: fire seen through gas with thrown debris. Faction weapons take the nearest row:
# the prism is energy with a rainbow fringe, the ion beam a lance burn in blue-white with arcs and no molten debris, the
# Chorus bile its own wet splash with a lingering fume.
static func family_of(lk: String) -> String:
	if lk in ["lance", "ion", "pulsar", "doom", "needle", "nlance"]:
		return "lance"
	if lk in ["torp", "rockets", "star", "ram"]:
		return "torp"
	if lk in ["las", "plasma", "plasma_cannon", "prism"]:
		return "energy"
	if lk in ["spine", "tendril", "sporeb", "spores"]:
		return "bio"
	if lk in ["flak", "pflak", "mflak", "gflak", "gsentry"]:
		return "flak"
	return "shell"   # macro, auto, scatter, guns, bombs, gauss


# The hit's flash on screen (pixels at 1080) from its ladder row, the gun that fired and the ship hit.
static func ladder_px(lk: String, w: int, tg: Dictionary) -> float:
	var fam := family_of(lk)
	var base: float = HIT_PX[clampi(w, 1, 3)]
	if lk == "needle":
		base = float(LADDER_PX["energy"][clampi(w, 1, 3)])
	elif fam in ["energy", "shell", "lance"]:
		base = float(LADDER_PX[fam][clampi(w, 1, 3)])
	elif fam == "torp":
		base = float(LADDER_PX["torp"]) * (0.65 if lk == "rockets" else 1.0)
	return base * float(tg.get("gk", 1.0)) * float(tg.get("tk", 1.0))


# Rule 5 (direction): everything thrown leaves along the surface's outward side. Lifts a direction off the plate so its
# outward share is at least `min_up`; nothing sprays into the ship.
static func _outward(n: Vector3, v: Vector3, min_up := 0.2) -> Vector3:
	var d: Vector3 = v.normalized() if v.length() > 1e-5 else n
	var up: float = d.dot(n)
	if up < min_up:
		d = (d + n * (min_up - up + 0.05)).normalized()
	return d


# Issue 5417 (Wave A Weapon FX F10, Astra #07 + #11): directional fan at the live struck surface frame.
# Projects incoming direction onto the surface tangent plane: glances skim one-sided along the tangent
# strictly outside n (dot > 0); square strikes mix back with n into a shorter, tighter outward cone.
static func impact_fan(n: Vector3, dir: Vector3, glance := false, reduce_motion := false) -> Dictionary:
	var n_u: Vector3 = n.normalized() if n.is_finite() and n.length_squared() > 1e-6 else Vector3.UP
	var has_dir: bool = dir.is_finite() and dir.length_squared() > 1e-6
	var d_in: Vector3 = dir.normalized() if has_dir else -n_u
	var tang: Vector3 = d_in.slide(n_u)
	var has_tang: bool = has_dir and tang.length_squared() >= 0.0025
	var incidence: float = 1.0
	if has_dir:
		var nd: float = d_in.dot(n_u)
		incidence = clampf(-nd, 0.0, 1.0) if nd < 0.0 else (0.0 if has_tang else 1.0)
	var t_u: Vector3 = tang.normalized() if has_tang else n_u.cross(Vector3.UP if absf(n_u.y) < 0.9 else Vector3.RIGHT).normalized()
	var oblique: float = 1.0 if glance else clampf(1.0 - incidence, 0.0, 1.0)
	var axis: Vector3 = (t_u + n_u * 0.14).normalized() if glance else ((tang + n_u * lerpf(0.18, 1.0, incidence * incidence)).normalized() if has_tang else n_u)
	var min_up: float = 0.08 if glance else lerpf(0.24, 0.08, oblique)
	axis = _outward(n_u, axis, min_up)
	var speed_k: float = (1.18 if glance else lerpf(0.85, 1.28, oblique)) * (0.55 if reduce_motion else 1.0)
	var width_k: float = (1.18 if glance else lerpf(0.92, 1.24, oblique)) * (0.90 if reduce_motion else 1.0)
	var spread_k: float = 0.18 if glance else lerpf(0.68, 0.42, oblique)
	var drift_speed: float = 0.0 if reduce_motion else (3.4 if glance else lerpf(0.8, 3.2, oblique))
	return {"axis": axis, "tangent": t_u, "normal": n_u, "oblique": oblique, "incidence": incidence,
		"min_up": min_up, "speed_k": speed_k, "width_k": width_k, "spread_k": spread_k, "drift": axis * drift_speed}


# Tests (hit_recipe_check.gd): what each recipe throws, when fx.dstate["hit_logging"] is on.
static func _note(fx, what: String, fam: String, v: Vector3, n: Vector3, life: float, px := 0.0, tint := Color.TRANSPARENT) -> void:
	if bool(fx.dstate.get("hit_logging", false)):
		if not fx.dstate.has("hit_log"):
			fx.dstate["hit_log"] = []
		(fx.dstate["hit_log"] as Array).append({"what": what, "fam": fam, "v": v, "n": n,
			"life": life, "px": px, "t": fx.now, "tint": tint})


static func _amount(fx, count: int) -> int:
	if fx.quality == "max":
		return count
	return maxi(1, count / (2 if fx.quality != "low" else 4))


# Solid pieces and embers of the struck hull, thrown off the plate. No added flash or light.
static func _throw_sparks(fx, p: Vector3, n: Vector3, axis: Vector3, T: float, k: float, faction: String, count: int, speed: float,
		spread: float, fam: String, width_k := 1.0, drift := Vector3.ZERO, min_up := 0.08) -> void:
	var count_now := _amount(fx, int(ceil(count * 1.5 * _spark_size(k))))
	_substance_motes(fx, faction, p, n, axis, T, k, count_now, speed, fam, 7, Color.TRANSPARENT, spread, width_k, drift, min_up)


# Solid ejecta leaves the same contact as the sparks. The tips of the plume are small and fast;
# the larger pieces peel off slowly along the surface, with a few loose pieces between them.
static func _throw_debris(fx, p: Vector3, n: Vector3, axis: Vector3, T: float, k: float, count: int, speed: float, size: float,
		heat: float, fam: String, faction := "metal", macro := false, target = null, surface_frame = null,
		severity := WW.Severity.SOLID, organic := {}, fan := {}) -> void:
	var response := _response_for(faction)
	var LYD = LAYERS.mod("debris")
	if organic.is_empty():
		organic = DEATH.rupture_palette(target, faction)
	if not organic.is_empty():
		if LYD != null:
			LYD.hit_debris(fx, load("res://fx/fx_weapons.gd"), p, n, axis, T, k, count, speed, size, heat, fam,
				faction, macro, target, response, surface_frame, organic, severity)
		return
	if response.debris == "drop":
		_legacy_wet_debris(fx, p, n, axis, T, k, count, speed, size, fam, response.tint, fan)
		return
	var LI = LAYERS.mod("impact")   # issue 2436 impact layer: the graded throw on every hull hit
	if LI != null and LI.debris(fx, load("res://fx/fx_weapons.gd"), p, n, axis, T, k, count, speed, size, heat, fam, faction, macro, target, response):
		return
	if LYD != null:
		LYD.hit_debris(fx, load("res://fx/fx_weapons.gd"), p, n, axis, T, k, count, speed, size, heat, fam, faction, macro, target, response, surface_frame)
		return
	var paint: Color = fx.faction_info(faction).fragment_paint
	# The fragment shader's heated edge is always orange. Glass already has spectral glints.
	var fragment_heat := heat if response.get("hot_plate", false) else 0.0
	var original := _amount(fx, int(ceil(count * 1.75))) if fx.quality != "low" else mini(count, 3)
	var extra := ceili(original * 0.3) if macro and fx.quality != "low" else 0
	var pieces := original + extra
	if pieces <= 0:
		return
	var surface_origin := surface_frame is Transform3D
	var finish := FRAGMENTS.source(target, p, n) if not surface_origin or _surface_hull_present(target) else {}
	(fx.pools["plate"] as FRAGMENTS.Pool).bind_finish(finish, fx.now, T + DEBRIS_LIFE.y + 0.025)
	FRAGMENTS.with_interior(finish, faction)
	var use_fan := not fan.is_empty()
	var ob: float = float(fan.get("oblique", 0.0))
	var f_axis: Vector3 = fan.get("axis", axis)
	var f_speed: float = float(fan.get("speed_k", 1.0)) if use_fan else 1.0
	var f_min_up: float = float(fan.get("min_up", 0.34)) if use_fan else 0.34
	var shared_state: int = 0
	for j in pieces:
		# Extra fragments use a separate sequence. Soot, embers and later hits keep the original draw order.
		if j == original:
			shared_state = fx.rng.state
			fx.rng.state = shared_state ^ 0x459dbad1
		var jitter: Vector3 = fx.rdir()
		var motion: float = fx.rng.randf()
		var life: float = fx.rng.randf_range(DEBRIS_LIFE.x, DEBRIS_LIFE.y)
		var born: float = T + fx.rng.randf() * 0.025
		var shape: float = fx.rng.randf()
		var variant := mini(FRAGMENTS.VARIANTS - 1, int(shape * FRAGMENTS.VARIANTS))
		var turn: float = fx.rng.randf()
		var lead := j == 0 or (j == 1 and pieces >= 6)
		var quick := j >= 2 and j % 3 != 0
		var rib := j == 1 or (j >= 2 and j % 2 == 0)
		var profile := FRAGMENTS.RIB if rib else FRAGMENTS.PLATE
		if response.debris == "glass":
			profile = FRAGMENTS.GLASS
		var scale := lerpf(1.85, 2.8, shape) if quick else lerpf(2.85, 3.5, shape)
		if lead:
			scale = lerpf(4.4, 5.0, shape) if j == 0 else lerpf(3.7, 4.2, shape)
		var tangent := jitter.slide(n)
		var aim := f_axis + jitter * (lerpf(0.42, 0.22, ob) if use_fan else 0.60)
		var speed_share := lerpf(0.72, 1.0, motion)
		var drag := 0.09
		var spin := lerpf(4.8, 9.0, absf(turn * 2.0 - 1.0))
		if not quick:
			aim = f_axis * lerpf(0.55, 0.85, ob) + tangent * lerpf(0.55, 0.25, ob) + n * lerpf(0.42, 0.14, ob) if use_fan else axis * 0.42 + tangent * 0.67 + n * 0.40
			speed_share = lerpf(0.14, 0.25, motion) if lead else lerpf(0.29, 0.51, motion)
			drag = 0.58 if lead else 0.24
			spin = lerpf(0.75, 2.35, absf(turn * 2.0 - 1.0))
		var v: Vector3 = _outward(n, aim, f_min_up) * speed * f_speed * speed_share * k
		var origin := p if surface_origin else p + (n * 0.18 + tangent * (0.26 if lead else 0.11)) * k
		if surface_origin: fx.record_surface_origin(target, "hit debris", origin, surface_frame)
		fx.hit_fragment(origin, born, life, v, scale * size * k, fragment_heat,
			spin if turn >= 0.5 else -spin, drag, paint, profile + variant, lead, finish)
		_note(fx, "debris", fam, v, n, life)
	if extra > 0:
		fx.rng.state = shared_state


# Switch-off fallback, kept byte-for-byte in the pool for the player's current look.
static func _legacy_wet_debris(fx, p: Vector3, n: Vector3, axis: Vector3, T: float, k: float, count: int,
		speed: float, size: float, fam: String, tissue: Color, fan := {}) -> void:
	var use_fan := not fan.is_empty()
	var f_axis: Vector3 = fan.get("axis", axis)
	var spread_w: float = lerpf(0.65, 0.22, float(fan.get("oblique", 0.0))) if use_fan else 0.8
	var f_min_up: float = float(fan.get("min_up", 0.2)) if use_fan else 0.2
	var f_speed: float = float(fan.get("speed_k", 1.0)) if use_fan else 1.0
	for j in _amount(fx, count):
		var d := _outward(n, fx.rcone(f_axis, spread_w), f_min_up)
		var v: Vector3 = d * fx.rng.randf_range(speed * 0.25, speed * 0.65) * f_speed * k
		var life: float = fx.rng.randf_range(1.0, 2.0)
		fx.spr(p, T + j * 0.015, life, tissue, 0.8, size * k * 1.5, size * k, 15, v, 0.5)
		_note(fx, "drop", fam, v, n, life)


# R303: compact soot peels away from the blast. It never grows into a long-lived pale cloud.
# Chorus fumes keep kind 20; physical smoke uses the unlit, torn kind 27.
static func _gas_cloud(fx, p: Vector3, n: Vector3, T: float, k: float, col: Color, count: int, size: float, fam: String,
		alpha := 0.3, kind := 7, axis := Vector3.ZERO, lifetime := GAS_LIFE, surface_src = null, surface_frame = null) -> void:
	if fx.quality == "low":
		return
	var aim: Vector3 = n if axis.length_squared() < 0.01 else _outward(n, axis)
	for j in _amount(fx, count + 1):
		var d := _outward(n, fx.rcone(aim, 0.65), 0.2)
		var v: Vector3 = d * fx.rng.randf_range(1.8, 4.2) * k * fx.unit
		var life: float = fx.rng.randf_range(lifetime.x, lifetime.y)
		var s0: float = size * k * fx.rng.randf_range(0.6, 1.0)
		var organic: bool = kind == 20
		var soot: Color = col if organic else col * 0.20
		var shear := kind == 7
		# Metal soot peels off behind the sparks (the smoke pool draws first). Do not stamp it on the hot centre.
		var offset: float = fx.rng.randf_range(0.18, 0.30) if shear else fx.rng.randf_range(0.02, 0.10)
		var origin := p if surface_src != null else p + d * size * offset * k
		if surface_src != null: fx.record_surface_origin(surface_src, "hit puff", origin, surface_frame)
		fx.spr(origin, T + (0.08 if shear else 0.035) + j * 0.025, life,
			soot, alpha if organic else minf(alpha * 1.45, 0.48), s0 * 0.65, s0 * fx.rng.randf_range(1.15, 1.65),
			27 if shear else kind, v, 0.7)
		_note(fx, "gas", fam, v, n, life)


# Embers: slow cooling flecks that hang near the plate and cool yellow-white to dark red, with no flicker.
static func _embers(fx, p: Vector3, n: Vector3, T: float, k: float, count: int, fam: String, col: Color, kind: int,
		axis := Vector3.ZERO) -> void:
	var aim: Vector3 = _outward(n, axis, 0.16) if axis.length_squared() > 1e-4 else n
	var spd_k := 0.55 if fx.reduce_motion else 1.0
	for j in _amount(fx, int(ceil(count * 1.5))):
		var d := _outward(n, fx.rcone(aim, 0.85), 0.16)
		var v: Vector3 = d * fx.rng.randf_range(0.6, 3.2) * spd_k * k * fx.unit
		var life: float = fx.rng.randf_range(EMBER_LIFE.x, EMBER_LIFE.y)
		fx.spr(p, T + fx.rng.randf() * 0.12, life, col, 1.6, 0.18 * k, 0.09 * k, kind, v, 0.5, 0.0, 0.0, 6.0)
		_note(fx, "ember", fam, v, n, life)


# The hot spot on the plate: white-hot, then orange, red and out over the family's time (no flicker). The mark the hit
# cut into the hull (fx_breach, R43) stays after it as the scar.
static func _heat_spot(fx, p: Vector3, T: float, k: float, size: float, fam: String, px := 6.0, i := 2.0, src = null,
		surface_frame = null) -> void:
	if src != null and not _surface_hull_present(src): return
	var LI = LAYERS.mod("impact")   # issue 2436 impact layer: a white-hot core in a glow of the hull's own colour
	if LI != null and LI.heat_spot(fx, load("res://fx/fx_weapons.gd"), p, T, k, size, fam, px, i, src, surface_frame):
		return
	var life: float = float(HEAT_LIFE.get(fam, 2.0))
	_note(fx, "heat", fam, Vector3.ZERO, Vector3.UP, life, px)
	# The persistent torn mark already has the target material and its own heat. Never put molten metal over glass,
	# tissue or the blue plasma scar. Metal afterglow is attached to the hull, including its recoil and turns.
	if src != null and (not _impact_response(src).get("hot_plate", false) or fam == "energy"):
		return
	if src == null:
		fx.spr(p, T + 0.04, life, Color(1, 0.5, 0.15), i, size * k, size * k * 0.8, 21, Vector3.ZERO, 0.0, 0.0, 0.0, px)
		return
	if not _surface_hull_present(src): return
	var lp: Vector3 = (surface_frame as Transform3D).affine_inverse() * p if surface_frame is Transform3D else src.xf().affine_inverse() * p
	var faction_glow: bool = _impact_response(src).get("faction_glow", false)
	var col: Color = src.fac.damage_glow if faction_glow else Color(1, 0.5, 0.15)
	var kind := SH.TICK_EMBER if faction_glow else 21
	fx.later(T + 0.04, func l_hull_heat() -> void:
		if src.dead or src.gone or not is_instance_valid(src._dmg_root): return
		# Issue 1558 item 10: a small ring of heat spots on each hull (fx_pool Pool), written in place, instead of a new
		# Batch, ArrayMesh and MeshInstance3D for every metal hit. The oldest spot is reused when the ring wraps.
		var pool = _heat_pool(fx, src)
		pool.emit(POOLS.pack(Vector4(lp.x, lp.y, lp.z, T + 0.04), Vector4(0, 0, 0, life),
			Vector4(col.r, col.g, col.b, i), Vector4(size * k * fx.unit, size * k * fx.unit * 0.8, kind, px + 0.31), Vector4.ZERO))
		pool.flush())


const HEAT_RING := 48   # spots kept per hull: lance and torpedo spots live 3 to 4 s, so this holds a dozen hits a second before the oldest is reused


static func _heat_pool(fx, src):
	var pools: Dictionary = fx.dstate.get("heat_pools", {})
	var pool = pools.get(src.id)
	if pool == null or not is_instance_valid(pool.mi) or pool.mi.get_parent() != src._dmg_root:
		# Issue 1237 (Neon F7.2): one shared sprite material for every hull heat spot (the data is in the vertices).
		if not fx.dstate.has("heat_spot_mat"):
			var mat: ShaderMaterial = fx.mat(SH.SPRITE, 1)
			mat.set_shader_parameter("hit_vent", true)
			fx.dstate["heat_spot_mat"] = mat
		pool = POOLS.Pool.new(HEAT_RING, fx.dstate["heat_spot_mat"], src._dmg_root, "fx_hit_heat", POOLS.quad_shape())
		pools[src.id] = pool
		fx.dstate["heat_pools"] = pools
	return pool


static func _hit_impulse(lk: String, weight: int, critical: bool) -> float:
	return float(REACT_IMPULSE.get(lk, 0.5)) * [0.7, 0.85, 1.0, 1.3, 1.6][clampi(weight, 0, 4)] * (1.6 if critical else 1.0)


static func armor_glance(hd: Dictionary) -> bool:
	# A normal killing blow already carries positive hull damage. Respect an explicit kill from a view fixture too.
	return float(hd.get("armorFraction", 0.0)) >= GLANCE_ARMOR_SHARE \
		and float(hd.get("hull", 0.0)) <= 0.0 and not bool(hd.get("killed", false))


static func _norm_aoe_kind(raw: String) -> String:
	match raw.to_lower().strip_edges():
		"e_spread", "spread", "torp_spread", "torp_splash":
			return "e_spread"
		"chain_boom", "chainboom", "chain", "reactor":
			return "chain_boom"
		"ram_splash", "ramsplash", "r_shock":
			return "ram_splash"
		"ion_pulse", "ionpulse":
			return "ion_pulse"
		"arcs_warm", "arcswarm", "corona":
			return "arcs_warm"
		"nova", "pyre_nova", "pyrenova":   # issue 4212: Pyre of Stars blasts take the nova recipe
			return "nova"
		"station", "station_fire":   # issue 4212: a station's own volley takes the station recipe
			return "station"
		_:
			return ""


static func _truthy(v: Variant) -> bool:
	return v != null and bool(v)


static func _str_field(d: Dictionary, key: String, fallback := "") -> String:
	var v: Variant = d.get(key)
	if v == null:
		return fallback
	return str(v)


# Issue 4556: what struck, by any name the rules or the battle give it, or "" for a plain gun's hit.
static func _special_source(hit: Dictionary) -> String:
	for key: String in ["aoe", "kind", "weapon", "fx_look", "look"]:
		var name := _str_field(hit, key)
		var source := name if name in ["riposte", "arc_short"] else _norm_aoe_kind(name)
		if not source.is_empty():
			return source
	return ""


# How a standalone hit is drawn. Issue 4556: the first of these that is known picks the look: the ion family (issue 3001), the
# gun, the special source, then the look the event names. That name is often a boon, a trait or a weapon kind, so it counts
# only when it is a look (REACT_IMPULSE lists them all).
static func _standalone_spec(fx, target, hit: Dictionary) -> Dictionary:
	var wid := _str_field(hit, "weapon")
	var kind := _str_field(hit, "kind")
	var named := _str_field(hit, "fx_look")
	if named.is_empty():
		named = _str_field(hit, "look")
	var aoe_raw: Variant = hit.get("aoe", "")
	var blast: bool = not (aoe_raw as String).is_empty() if aoe_raw is String else _truthy(aoe_raw)
	var src_fac := _str_field(hit, "faction", target.faction if target != null else "sunward")
	var source := _special_source(hit)
	var short := _truthy(hit.get("shield_short", false)) or source == "arc_short"
	var ion := short or _truthy(hit.get("regenLock", false))
	var has_meta := blast or not (wid.is_empty() and kind.is_empty() and named.is_empty())

	# The gun that struck, if one did: a short is no gun's own hit, and a burst or a corona splash that names no gun takes
	# the one that fires it.
	var gun := wid if not short else ""
	if not short and not LOOK_BY_ID.has(gun):
		gun = {"e_spread": {"glasswrights": "startorp", "hullbreakers": "htorp"}.get(src_fac, "torp"), "arcs_warm": "doom"}.get(source, "")
	# An ion lock with no gun and no source named keeps the shared fallback force, as its sound does.
	var special: Array = SPECIAL_HITS.get("arc_short" if short else source, [])

	var look := "auto"
	if ion:
		look = "ion"
	elif not gun.is_empty():
		look = look_of("torp" if gun == "torp" else kind, gun, src_fac)   # the kind turns a Hullbreaker torpedo into rockets
	elif not special.is_empty():
		look = special[0]
	elif REACT_IMPULSE.has(named):
		look = named
	elif DEFAULT_LOOK.has(kind):
		look = look_of(kind, "", src_fac)
	elif DEFAULT_LOOK.has(named):
		look = look_of(named, "", src_fac)
	elif blast:
		look = "torp"

	var force := WW.FALLBACK_FORCE
	var w := 1
	if not gun.is_empty():
		force = weapon_force(gun)
		w = recipe_class(gun, look, force)
	elif not special.is_empty():
		force = special[1]
		w = weight_class(force)
	elif look in ["torp", "star", "ram", "lance", "doom", "nlance"]:
		force = RAM_FORCE
		w = 3
	elif look in ["rockets", "macro", "plasma", "ion", "pulsar", "gauss", "spine", "tendril"]:
		w = 2

	var col: Color = target.fac.damage_glow
	if has_meta:
		if look in ["plasma", "plasma_cannon"]:
			col = PLASMA_COL
		elif hit.has("faction"):
			var sfac: Dictionary = fx.faction_info(src_fac)
			col = sfac.get("weapon_core", sfac["weapon"]) if look == "doom" else sfac["weapon"]
	return {"look": look, "w": w, "force": force, "col": col, "ion": ion}


static func standalone_hit(fx, target, hit: Dictionary, from: Vector3, breaking: bool) -> Variant:
	var hull_val: Variant = hit.get("hull", 0.0)
	var shield_val: Variant = hit.get("shield", 0.0)
	var hull_damage := (float(hull_val) if hull_val != null else 0.0) > 0.0 or _truthy(hit.get("killed", false))
	var glance := armor_glance(hit)
	var absorbed := _truthy(hit.get("absorbed", false))
	var force_fx := _truthy(hit.get("force_fx", false))
	var shield_frac_raw: Variant = hit.get("shield_frac")
	var has_active_shield: bool = (target != null
		and not (str(target.faction) in ["eclipse", "chorus"])
		and bool(target.shielded)
		and target._shield_mat != null
		and float(target._shield_fraction) != 0.0
		and (shield_frac_raw == null or float(shield_frac_raw) > 0.0))
	var shield_contact: bool = not hull_damage and not glance and ((float(shield_val) if shield_val != null else 0.0) > 0.0 or breaking
		or (absorbed and has_active_shield))
	# Issue 3001 (GFX-05): the electrical short (rules.gd arcShort, sent as a hull hit with shield_short) is electrical
	# damage, so it takes the ion look (crawling arcs, electrical burn), never the plain shell bite.
	var spec := _standalone_spec(fx, target, hit)
	var ion: bool = bool(spec["ion"])
	if not hull_damage and not shield_contact and not ion and not glance and not absorbed and not force_fx:
		return null
	var quad := int(hit.get("quad", 0))
	var center: Vector3 = target.to_world(target.hull.c)
	if from == Vector3.INF or from.is_equal_approx(center):
		from = target.to_world(target.hull.c + target.hull.quad_dir(quad) * target.hull.L * 2.0)
	var scale := maxf(target.scale_k(), VIS_K_HIT)
	var look := str(spec["look"])
	var w: int = int(spec["w"])
	var col: Color = spec["col"]
	var contact := _target(fx, target, center, from, true, hit, quad, scale, {}, null, {}, shield_contact, true)
	contact["breaking"] = breaking
	contact["tk"] = TARGET_K[target.hull.fx_band()]
	if breaking:
		# Issue 4183: the rules send the shield's break next. fx.take_break_hit hands it this entry point.
		var entry: Dictionary = contact if bool(contact.get("shield", false)) else contact.get("through", {})
		if entry.has("local"): target.set_meta("break_hit_lp", entry["local"])
	if not hull_damage and not shield_contact and not glance:
		# Zero-damage ion lock, unshielded/broken-shield absorbed hit (overfeed/tempHp soak), or forced visual contact:
		# show crisp hull/armor graze feedback without permanent scars and never draw a shield ripple.
		_refresh_surface_contact(target, contact)
		var response := _impact_response(target)
		var tint := _impact_color(response, target, col)
		var px := ladder_px(look, w, contact)
		var size := scale * sqrt(float(contact.get("gk", 1.0)))
		var p: Vector3 = contact["p"]
		var n: Vector3 = contact["n"]
		_impact_flash(fx, target, p, n, fx.now, size, 4.0 * size, 0.16,
			tint, px * BURST_PX_K, response, 0.3 * size, 4.2, contact)
		if absorbed or force_fx:
			var calm := 0.65 if fx.reduce_flashing else 1.0
			if family_of(look) in ["lance", "energy"]:
				COMBAT_VFX.energy_impact(fx, target, p, n, fx.now, size, w, tint, look, true)
			else:
				COMBAT_VFX.kinetic_impact(fx, target, p, n, n, fx.now, size, float(w) * 0.55, family_of(look), tint, true)
			load("res://fx/layers/book.gd").draw(fx, "lw_muzzle_ring", p + n * 0.14 * size * fx.unit, n, fx.now, 1.7 * size, 0.34, tint,
				1.3 * calm, Vector3.ZERO, 0.85, 1.0, 16.0)
			fx.light(p + n * 0.6 * size, fx.now, 0.24, 1.8 * calm, tint, 1, 10.0 * size)
		_note(fx, "flash", family_of(look), Vector3.ZERO, n, 0.16, px)
		return null
	var dir := (Vector3(contact["p"]) - from).normalized()
	# Match Sfx.impact's base lookup. The picture recipe is not a weapon ID, and the layer applies the hit tier.
	note_force(fx, float(spec["force"]))
	_impact(fx, look, w, target, contact, fx.now, col, dir, hit, scale, 0.0)
	return contact["lp"] if hull_damage else null


# Issue 4183: where a blast at `from` (world) reaches a ship: its raised shield's skin, else real plating on that side. The
# middle of a ring or a twin hull is empty space (RULEBOOK 6.7). Reads the hull only, so no effect draw moves.
static func facing_point(ship, from: Vector3) -> Vector3:
	if not from.is_finite() or not _surface_hull_present(ship):
		return Vector3.INF
	if ship.shielded and ship._shield_mat != null and float(ship._shield_fraction) != 0.0 \
			and not (str(ship.faction) in ["eclipse", "chorus"]):
		return ship.shield_point(from)["p"]
	var pose := _contact_frame(ship)
	var at := pose.affine_inverse() * from
	var hull = ship.hull
	var hit: Dictionary = hull.ray(at, hull.c - at) if at.distance_squared_to(hull.c) > 1e-6 else {}
	if not hit.is_empty():
		return pose * (hit["p"] as Vector3)
	var best := INF
	var near: Vector3 = hull.core
	for p: Vector3 in hull.sp:
		var d := p.distance_squared_to(at)
		if d < best:
			best = d
			near = p
	return pose * near


static func _resolve_aoe_point(item: Variant, from := Vector3.INF) -> Vector3:
	if typeof(item) == TYPE_VECTOR3:
		return item
	if typeof(item) == TYPE_DICTIONARY:
		var p: Variant = (item as Dictionary).get("p")
		return p if typeof(p) == TYPE_VECTOR3 else Vector3.INF
	if is_instance_valid(item) and item is Object:
		if _truthy(item.get("gone")):
			return Vector3.INF
		var ship_root: Variant = item.get("root")
		if not is_instance_valid(ship_root):
			return Vector3.INF
		if ship_root is Node3D and not (ship_root as Node3D).is_inside_tree():
			return Vector3.INF
		if item.has_method("to_world") and item.get("hull") != null:
			var seat := facing_point(item, from)
			return seat if seat.is_finite() else item.to_world(item.hull.core)
	return Vector3.INF


# Issue 4197: an area blast's expanding front is the baked break hoop, sized to the blast's reach but kept compact, never a
# code-drawn circle laid flat across the board (RULEBOOK 6.9a). One fx.rng draw, as the ring it replaced.
static func _aoe_hoop(fx, p: Vector3, t: float, life: float, col: Color, power: float, reach: float, share: float, px: float) -> void:
	load("res://fx/layers/book.gd").draw(fx, "lw_shield_break_ring", p, Vector3.UP, t, clampf(reach * share, 9.0, 22.0), life, col, power,
		Vector3.ZERO, 0.8, 1.0, px)


# The arc from a conduit to a ship beside it: baked arc cards laid nose to tail along the way, each with a small jog of its
# own, instead of a code-drawn tube. Local seed, so fx.rng stands where it stood.
static func _arc_chain(fx, from: Vector3, to: Vector3, seed: int, col: Color, t: float, power: float) -> void:
	var way := to - from
	var span := way.length()
	if span < 0.25:
		return
	var book = load("res://fx/layers/book.gd")
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var rng_keep: int = fx.rng.state
	var dir := way / span
	var side := dir.cross(Vector3.UP)
	side = side.normalized() if side.length_squared() > 1e-4 else Vector3.RIGHT
	var links := clampi(ceili(span / (6.0 * fx.unit)), 1, 6)
	for i in links:
		var u := (i + 0.5) / links
		var jog: Vector3 = (side * rng.randf_range(-0.7, 0.7) + Vector3.UP * rng.randf_range(-0.3, 0.6)) * fx.unit * sin(u * PI)
		book.draw(fx, "lw_shield_arc_gauss", from.lerp(to, u) + jog, dir, t + u * 0.06, clampf(span / fx.unit / links * 1.25, 3.0, 8.0),
			0.36, col, power, Vector3.ZERO, 0.95, 1.0, 12.0)
	fx.rng.state = rng_keep


# Issue 4556 (audit finding 5): a station's guns. Each ship struck gets one sculpted shell, the round the big guns and the
# spinal cannon fire, from the station's wall on that ship's side, with the baked muzzle and wake (RULEBOOK 6.7, 6.9a). It
# bends on to the live contact like every tracked shell (issue 4183), and spends none of fx.rng.
const STATION_WALL := Vector2(13.0, 8.0)   # a gun's seat from the middle hex, out and up: station_T2 is solid to 12 out, all round
const STATION_FLIGHT := Vector2(0.10, 0.30)   # the shortest and longest flight, seconds: it lands inside the volley's beat
const STATION_BEAT := 0.07   # from one gun to the next
const STATION_WAKE := 6


static func _station_live_point(ship, aim: Dictionary, fallback: Vector3, refresh: bool) -> Vector3:
	if aim.is_empty():
		return fallback
	if refresh:
		_refresh_surface_contact(ship if is_instance_valid(ship) else null, aim)
	var p: Variant = aim.get("p")
	return p if p is Vector3 and (p as Vector3).is_finite() else fallback


static func _station_wake_card(fx, ship, aim: Dictionary, muzzle: Vector3, to: Vector3, axis: Vector3,
		fire: float, flight: float, at: float, size: float, col: Color, calm: float) -> void:
	var rng_keep: int = fx.rng.state
	var live := _station_live_point(ship, aim, to, true)
	var u := clampf((at - fire) / flight, 0.0, 1.0) if flight > 0.0 else 0.0
	var way := live - muzzle
	var dir := way.normalized() if way.length_squared() > 1e-6 else axis
	COMBAT_VFX.draw(fx, "wpn_trail_exhaust_plume", muzzle + way * u, -dir, at, size * 1.25, 0.34, col, 1.05 * calm,
		-dir * 1.6, 0.84, 14.0, null, true)
	fx.rng.state = rng_keep


static func _station_hit_card(fx, ship, aim: Dictionary, muzzle: Vector3, to: Vector3, axis: Vector3,
		land: float, core: String, col: Color, calm: float) -> void:
	var rng_keep: int = fx.rng.state
	var live := _station_live_point(ship, aim, to, true)
	var way := live - muzzle
	var dir := way.normalized() if way.length_squared() > 1e-6 else axis
	COMBAT_VFX.draw(fx, core, live, -dir, land, 3.4, 0.40, col, 1.2 * calm, Vector3.ZERO, 0.90, 15.0)
	fx.rng.state = rng_keep


static func _station_volley(fx, origin: Vector3, pts: Array[Vector3], owners: Array, t0: float, faction: String, col: Color,
		core: String, calm: float) -> void:
	var book = load("res://fx/layers/book.gd")
	var rng_keep: int = fx.rng.state
	var noted: Dictionary = fx.dstate.get("lw_force", {})
	note_force(fx, SPECIAL_HITS["station"][1])
	var size := 5.0
	for i in pts.size():
		var to := pts[i]
		var flat := (to - origin).slide(Vector3.UP)
		var gap := flat.length()
		if gap < 2.0:
			continue   # on the station itself: no line to fire along
		var muzzle := origin + flat / gap * minf(STATION_WALL.x, gap * 0.4) + Vector3.UP * STATION_WALL.y
		var way := to - muzzle
		var axis := way.normalized()
		var fire := t0 + STATION_BEAT * i
		var flight := clampf(way.length() / (SHELL_SPEED * 1.5 * fx.unit), STATION_FLIGHT.x, STATION_FLIGHT.y)
		var land := fire + flight
		var vel := way / flight
		book.draw_flash(fx, "lw_muzzle_pop", muzzle, axis, fire, size * 0.9, 0.16, col.lerp(Color.WHITE, 0.25), 3.0, 0, 18.0)
		book.draw(fx, "lw_muzzle_ring", muzzle + axis * 0.8, axis, fire, size * 1.15, 0.30, col, 1.4 * calm, axis * 4.0, 0.7)
		COMBAT_VFX.draw(fx, "wpn_muzzle_flash_heavy", muzzle, axis, fire, size * 1.7, 0.34, col, 1.35 * calm, axis * 1.5, 0.92, 30.0,
			null, false)
		fx.light(muzzle + axis * 1.5, fire, 0.30, 6.0 * calm, col.lerp(Color.WHITE, 0.4), 0, 26.0, false, false,
			weapon_light_specular("macro", true))
		fx.round_log = []
		_spawn_w2_round(fx, "macro", faction, muzzle, vel, fire, flight, land, size * 0.36)
		_round_light(fx, "macro", muzzle, vel, fire, flight, land, col)
		var ship = owners[i] if owners[i] != null else _ship_at(fx, to)
		var aim := _track_rounds(fx, ship, {"p": to, "n": -axis}, muzzle, land)
		fx.round_log = null
		for j in STATION_WAKE:
			var at := fire + flight * float(j + 1) / float(STATION_WAKE + 1)
			fx.later(at, _station_wake_card.bind(fx, ship, aim, muzzle, to, axis, fire, flight, at, size, col, calm))
		fx.later(land, _station_hit_card.bind(fx, ship, aim, muzzle, to, axis, land, core, col, calm))
	fx.dstate["lw_force"] = noted
	fx.rng.state = rng_keep


# The ship whose plating or shield a world point lies on, or null: the battle hands a blast its points, not their ships.
static func _ship_at(fx, p: Vector3):
	var found = null
	var nearest := INF
	for ship in fx.ships.values():
		if not _surface_hull_present(ship):
			continue
		var d: float = p.distance_to(ship.to_world(ship.hull.c))
		if d < nearest and d < float(ship.hull.L) * 0.75 + 3.0:
			nearest = d
			found = ship
	return found


# Issue 4127 (#018): reusable RULEBOOK-6.9a-compliant AoE visual primitive for Wave 1.2 battle.gd wiring. Its kinds are the
# names _norm_aoe_kind gives, each with an arm below.
static func aoe_blast(fx, origin_p: Vector3, target_pts: Array, kind: String, faction: String, T: float = -1.0) -> void:
	if fx == null or not origin_p.is_finite():
		return
	var norm := _norm_aoe_kind(kind)
	if norm.is_empty():
		norm = "e_spread"
	var t0: float = fx.now if T < 0.0 else T
	var fac_id := faction if not faction.is_empty() else "sunward"
	var fac: Dictionary = fx.faction_info(fac_id)
	var wcol: Color = fac.get("weapon", Color(1.0, 0.55, 0.2))
	var dcol: Color = fac.get("damage_glow", wcol)
	var scol: Color = FLOOK.shield(fac_id)
	var calm := 0.60 if fx.reduce_flashing else 1.0
	var book = load("res://fx/layers/book.gd")
	# Issue 4533: what the faction is made of picks the core and the splinters, and only burning metal smokes.
	var row: Dictionary = SUBSTANCE.of(fac_id)
	var core_id := "wpn_impact_kinetic_core" if row["kinetic_core"] else "wpn_impact_energy_core"
	var smoky := int(row["response"]["gas_kind"]) == 7

	var pts: Array[Vector3] = []
	var owners := []   # the ship each point lies on, when the caller sent the ship
	var max_reach := 0.0
	for item in target_pts:
		var pt := _resolve_aoe_point(item, origin_p)
		if pt.is_finite():
			pts.append(pt)
			owners.append(item if item is Object else null)
			max_reach = maxf(max_reach, origin_p.distance_to(pt))
	var reach := clampf(max_reach if max_reach > 1.0 else 20.0, 12.0, 72.0)
	fx.punch(t0, REACTOR_PUNCH if norm in ["chain_boom", "nova"] else BLAST_PUNCH, origin_p)

	match norm:
		"e_spread":
			_burst(fx, origin_p, Vector3.UP, t0, 5.2, "flash", 0.24, wcol, 3.2, 24.0)
			_burst(fx, origin_p, Vector3.UP, t0 + 0.04, 6.4, "cool", 0.62, wcol, 0.68, 0.0, Vector3.UP * 1.4, 0.52)
			COMBAT_VFX.draw(fx, core_id, origin_p, Vector3.UP, t0 + 0.01, 5.6, 0.46, wcol, 1.35 * calm, Vector3.ZERO, 0.94, 18.0)
			if fac_id == "glasswrights" and book.has("lw_impact_fracture_star"):
				book.draw(fx, "lw_impact_fracture_star", origin_p, Vector3.UP, t0 + 0.03, 4.2, 0.52, wcol, 1.45 * calm)
			else:
				fx.motes(origin_p, Vector3.UP, t0 + 0.02, fac_id, 5.4, 0.9, 1.2)
				fx.rng.randf()   # the thread card's draw
			_aoe_hoop(fx, origin_p, t0, 0.46, wcol.lerp(Color.WHITE, 0.2), 1.5 * calm, reach, 0.55, 34.0)
			fx.dst(origin_p, t0, 0.34, 3.0, reach * 0.95, 0, 0.36 * calm)
			fx.light(origin_p, t0, 0.28, 3.2 * calm, wcol.lerp(Color.WHITE, 0.35), 0, minf(reach * 1.4, 42.0))
			fx.shake(t0, 0.16, origin_p)
			for tp in pts:
				var delay := clampf(origin_p.distance_to(tp) / 120.0, 0.02, 0.24)
				var away := (tp - origin_p).normalized()
				if away.is_zero_approx():
					away = Vector3.UP
				COMBAT_VFX.draw(fx, core_id, tp, away, t0 + delay, 3.2, 0.38, wcol, 1.15 * calm, Vector3.ZERO, 0.88, 14.0)
				_burst(fx, tp, away, t0 + delay, 2.6, "flash", 0.18, wcol, 2.2, 14.0, Vector3.ZERO, 0.9, 1.0, false)
		"chain_boom", "nova":
			var hot := dcol.lerp(Color.WHITE, 0.35)
			_burst(fx, origin_p, Vector3.UP, t0, 6.8, "flash", 0.25, hot, 3.6, 30.0)
			_burst(fx, origin_p, Vector3.UP, t0 + 0.05, 8.2, "cool", 0.68, dcol, 0.72, 0.0, Vector3.UP * 1.8, 0.58)
			COMBAT_VFX.draw(fx, core_id, origin_p, Vector3.UP, t0 + 0.01, 6.8, 0.54, dcol, 1.45 * calm, Vector3.ZERO, 0.95, 20.0)
			if smoky:
				COMBAT_VFX.draw(fx, "heavy_hit_breach_plume", origin_p, Vector3.UP, t0 + 0.06, 6.2, 0.90, dcol, 1.15 * calm, Vector3.UP * 1.2, 0.82, 16.0)
			_aoe_hoop(fx, origin_p, t0, 0.56, hot, 1.7 * calm, reach, 0.62, 44.0)
			_aoe_hoop(fx, origin_p + Vector3.UP * 0.4, t0 + 0.08, 0.52, dcol, 1.1 * calm, reach, 0.46, 30.0)
			fx.dst(origin_p, t0, 0.42, 4.0, reach * 1.05, 0, 0.48 * calm)
			fx.light(origin_p, t0, 0.38, 4.4 * calm, hot, 0, minf(reach * 1.5, 48.0))
			fx.shake(t0, 0.28, origin_p)
			for tp in pts:
				var delay := clampf(origin_p.distance_to(tp) / 110.0, 0.03, 0.28)
				var away := (tp - origin_p).normalized()
				if away.is_zero_approx():
					away = Vector3.UP
				COMBAT_VFX.draw(fx, core_id, tp, away, t0 + delay, 3.8, 0.44, dcol, 1.25 * calm, Vector3.ZERO, 0.90, 15.0)
				if smoky:
					book.draw(fx, "lw_impact_embers", tp, away, t0 + delay + 0.03, 3.6, 0.65, dcol, 1.2 * calm)
				else:
					fx.rng.randf()   # the ember card's draw
		"ram_splash":
			_burst(fx, origin_p, Vector3.UP, t0, 5.0, "flash", 0.22, dcol, 2.8, 22.0)
			COMBAT_VFX.draw(fx, core_id, origin_p, Vector3.UP, t0 + 0.01, 5.4, 0.48, dcol, 1.30 * calm, Vector3.ZERO, 0.92, 18.0)
			_aoe_hoop(fx, origin_p, t0, 0.48, dcol.lerp(Color.WHITE, 0.2), 1.55 * calm, reach, 0.55, 38.0)
			fx.dst(origin_p, t0, 0.38, 3.5, reach * 1.05, 0, 0.52 * calm)
			fx.light(origin_p, t0, 0.26, 3.0 * calm, dcol, 0, minf(reach * 1.3, 36.0))
			fx.shake(t0, 0.22, origin_p)
			for tp in pts:
				var delay := clampf(origin_p.distance_to(tp) / 130.0, 0.02, 0.22)
				var away := (tp - origin_p).normalized()
				if away.is_zero_approx():
					away = Vector3.UP
				COMBAT_VFX.draw(fx, core_id, tp, away, t0 + delay, 3.4, 0.40, dcol, 1.15 * calm, away * 2.0 * fx.unit, 0.88, 14.0)
				fx.motes(tp, away, t0 + delay + 0.02, fac_id, 3.4, 0.8)
				fx.rng.randf()   # the thread card's draw
		"ion_pulse":
			var icol: Color = Color(0.45, 0.80, 1.0) if fac_id == "meridian" else scol.lerp(Color(0.45, 0.82, 1.0), 0.55)
			COMBAT_VFX.draw(fx, "wpn_impact_energy_core", origin_p, Vector3.UP, t0, 5.6, 0.42, icol, 1.35 * calm, Vector3.ZERO, 0.94, 18.0)
			_aoe_hoop(fx, origin_p, t0, 0.62, icol, 1.65 * calm, reach, 0.62, 44.0)
			_aoe_hoop(fx, origin_p + Vector3.UP * 0.5, t0 + 0.09, 0.56, icol.lerp(Color.WHITE, 0.3), 1.15 * calm, reach, 0.48, 32.0)
			fx.dst(origin_p, t0, 0.45, 4.0, reach * 1.0, 1, 0.34 * calm)
			fx.light(origin_p, t0, 0.42, 3.4 * calm, icol, 1, minf(reach * 1.35, 52.0))
			for tp in pts:
				var delay := clampf(origin_p.distance_to(tp) / 140.0, 0.02, 0.24)
				var away := (tp - origin_p).normalized()
				if away.is_zero_approx():
					away = Vector3.UP
				COMBAT_VFX.draw(fx, "shield_impact_ripple", tp, Vector3.UP, t0 + delay, 4.2, 0.44, icol, 1.35 * calm, Vector3.ZERO, 0.92, 16.0)
				if book.has("lw_shield_arc_gauss"):
					book.draw(fx, "lw_shield_arc_gauss", tp, away, t0 + delay + 0.02, 4.6, 0.42, icol, 1.45 * calm)
				fx.light(tp, t0 + delay, 0.28, 2.2 * calm, icol, 1, 14.0)
		"arcs_warm":
			var acol: Color = fac.get("weapon_core", wcol)
			var acore := acol.lerp(Color.WHITE, 0.52)
			COMBAT_VFX.draw(fx, "wpn_impact_energy_core", origin_p, Vector3.UP, t0, 4.6, 0.38, acol, 1.40 * calm, Vector3.ZERO, 0.94, 16.0)
			_aoe_hoop(fx, origin_p, t0, 0.42, acol, 1.4 * calm, reach, 0.45, 28.0)
			fx.light(origin_p, t0, 0.34, 3.0 * calm, acol, 1, 24.0)
			for idx in pts.size():
				var tp: Vector3 = pts[idx]
				var dv := tp - origin_p
				var span := dv.length()
				_arc_chain(fx, origin_p, tp, hash([origin_p.snapped(Vector3.ONE * 0.1), tp.snapped(Vector3.ONE * 0.1), idx]), acore, t0 + 0.02, 1.7 * calm)
				var away := dv.normalized() if span > 0.01 else Vector3.UP
				COMBAT_VFX.draw(fx, "wpn_impact_energy_core", tp, away, t0 + 0.04, 4.2, 0.40, acol, 1.35 * calm, Vector3.ZERO, 0.94, 16.0)
				if book.has("lw_shield_arc_gauss"):
					book.draw(fx, "lw_shield_arc_gauss", tp, Vector3.UP, t0 + 0.05, 4.4, 0.42, acore, 1.40 * calm)
				fx.light(tp, t0 + 0.04, 0.32, 2.6 * calm, acol, 1, 16.0)
		"station":
			_station_volley(fx, origin_p, pts, owners, t0, fac_id, wcol, core_id, calm)

	if fx.dstate.get("hit_logging", false):
		var log: Array = fx.dstate.get_or_add("hit_log", [])
		log.append({"what": "aoe_blast", "fam": norm, "faction": fac_id, "origin": origin_p, "targets": pts.size(), "t": t0})


static func _impact(fx, lk: String, w: int, Tg, tg: Dictionary, T: float, col: Color, dir: Vector3, hd: Dictionary, k: float, sustain: float, hero_torp := false, pose := {}) -> float:
	var booked := tg.has("surface_frame")
	_capture_world_contact(Tg, tg)
	var impact_layer = LAYERS.mod("impact")
	var ordnance := impact_layer != null and lk in ["torp", "rockets"]
	var pilot := Tg != null and PILOT.heavy_hit(lk, Tg.faction, hd)
	if tg.has("surface_frame") and not _old_look(fx) and not tg.get("shield", false) and (pilot or ordnance):
		# A volley already booked a surface sample or an exact aim ray. Only a raw
		# caller's hint may need the original one-time probe before we book it.
		var seated := booked
		if not booked and _surface_hull_present(Tg):
			var site: Dictionary = Tg.hull.contact_surface(tg["lp"], tg["ln"], true)
			if not site.is_empty():
				tg["lp"] = site.p
				tg["ln"] = site.n
				_set_surface_contact_frame(tg, tg["surface_frame"])
				seated = true
		if seated:
			tg["pilot_surface_hit"] = pilot
			tg["ordnance_surface_hit"] = ordnance
			tg["pilot_cards"] = pilot and not PILOT.bindings(PILOT.HIT, "core").is_empty() \
				and not PILOT.bindings(PILOT.HIT, "flash").is_empty()
			if pilot: tg["pilot_weight"] = load("res://fx/layers/book.gd").size(fx, hd)
	var arrival := T + (BREAK_HULL_BEAT if tg.has("through") and tg.get("breaking", false) else 0.0)
	var force := noted_force(fx)
	if tg.has("through") and not tg.get("breaking", false):
		var entry: Dictionary = tg["through"]
		var at := T - 0.02
		var fraction := float(hd.get("shieldFraction", -1.0))
		fx.later(at, func l_shield_entry() -> void:
			_refresh_surface_contact(Tg, entry)
			if lk == "ion":
				_shield_impact(fx, lk, w, Tg, entry, at, dir, k, sustain, false, true, false, false, col, fraction, false, pose)
			elif _surface_hull_present(Tg):
				Tg.shield_hit(fx, entry["local"], at, 0.5, 8.0 * k, 0.4, fraction))
	if arrival <= fx.now or not tg.has("surface_frame"):
		_refresh_surface_contact(Tg, tg)
		_impact_at(fx, lk, w, Tg, tg, arrival, col, dir, hd, k, sustain, hero_torp, impact_layer, pose)
		return T
	fx.later(arrival, func l_surface_impact() -> void:
		var refresh_us: int = Time.get_ticks_usec() if fx.time_impacts else 0
		_refresh_surface_contact(Tg, tg)
		fx.impact_part("impact:refresh", refresh_us)
		# Restore the caller's context when several volleys arrive in the same frame.
		var previous: Dictionary = fx.dstate.get("lw_force", {})
		var previous_impact: Dictionary = fx.dstate.get("impact_layer_ctx", {})
		note_force(fx, force)
		_impact_at(fx, lk, w, Tg, tg, arrival, col, dir, hd, k, sustain, hero_torp, impact_layer, pose)
		fx.dstate["lw_force"] = previous
		fx.dstate["impact_layer_ctx"] = previous_impact)
	return arrival


# Keep a hull-local point and normal. Shield points also keep "local", relative to the shield centre,
# for the ripple shader. Once the hull is gone, seat new beats on its last displayed pose.
static func _refresh_surface_contact(target, tg: Dictionary) -> Node3D:
	if not tg.has("surface_frame"): return null
	if not _surface_hull_present(target):
		if target != null and not tg.get("keep_detached_contact", false):
			var last: Transform3D = target.last_displayed_contact_frame
			if last.is_finite():
				if tg.has("sac"): last *= target.hull.flank_delta(tg["sac"])
				_set_surface_contact_frame(tg, last)
		# A target that never reached a displayed frame only has its booked pose.
		if not tg.has("p"): _set_surface_contact_frame(tg, tg["surface_frame"])
		return null
	var pose := _contact_frame(target)
	if tg.has("sac"): pose *= target.hull.flank_delta(tg["sac"])
	if not pose.is_finite() or is_zero_approx(pose.basis.determinant()):
		if not tg.has("p"): _set_surface_contact_frame(tg, tg["surface_frame"])
		return null
	_set_surface_contact_frame(tg, pose)
	if is_instance_valid(target._dmg_root) and not target._dmg_root.is_queued_for_deletion():
		return target._dmg_root
	return null


static func _capture_world_contact(target, tg: Dictionary) -> void:
	if not tg.has("surface_frame") and not _surface_hull_present(target): return
	var frame: Transform3D = tg["surface_frame"] if tg.has("surface_frame") else _contact_frame(target)
	if not tg.has("lp"):
		if target != null and tg.get("shield", false) and tg.has("local"):
			tg["lp"] = target.hull.shield_centre() + (tg["local"] as Vector3)
		else:
			tg["lp"] = frame.affine_inverse() * (tg["p"] as Vector3)
	if not tg.has("ln"):
		tg["ln"] = (frame.basis.transposed() * (tg["n"] as Vector3)).normalized()
	tg["surface_frame"] = frame


static func _surface_hull_present(target) -> bool:
	return target != null and not target.gone and not target.has_meta("death_hidden") \
		and is_instance_valid(target.root) and target.root.is_inside_tree() and not target.root.is_queued_for_deletion()


static func _set_surface_contact_frame(tg: Dictionary, pose: Transform3D) -> void:
	tg["surface_frame"] = pose
	tg["p"] = pose * (tg["lp"] as Vector3)
	tg["n"] = (pose.basis.inverse().transposed() * (tg["ln"] as Vector3)).normalized()


static func _contact_frame(target) -> Transform3D:
	if target.has_meta("death_hull_motion"):
		return DEATH._death_pose(target, target.get_meta("death_motion", Transform3D.IDENTITY))
	return target.xf()


# Issue 4283: every impact that stops the clock (a heavy shell, a torpedo, a rocket, a Chorus wound, a crit) goes through the
# one gate issue 4032 gave heavy shells. The first one in PEN_STOP_GAP holds the frame, so eight rockets land as one beat
# and never a stutter. Shake and punch stay with each hit; `kick` (a camera punch) and `jolt` (a shake) only come with the stop.
# Every stop asks from the clock's own queue, in time order, so a crit's beat never holds the gate against a hit that lands
# before it. fx.later would run a beat that is already due at once, ahead of an earlier hit still queued in the same long
# frame. Queued, it still counts in this step, or in the next one when asked between steps: where hit_pause is read anyway.
static func _hit_stop(fx, t: float, frames: int, kick := 0.0, at := Vector3.ZERO, jolt := 0.0) -> void:
	var ask := func l_hit_stop() -> void:
		if t < float(fx.dstate.get("pen_stop_at", -INF)) + PEN_STOP_GAP:
			return
		fx.dstate["pen_stop_at"] = t
		fx.hit_pause(t, frames)
		if kick > 0.0:
			fx.punch(t, kick, at)
		if jolt > 0.0:
			fx.shake(t, jolt, at)
	fx._queue_later([t, ask, fx._later_serial])


# Issue 4308: for the bench (fx.time_impacts), fx.prof splits it into "impact:" parts (react, pop, shield, glance, mark, the
# family's own look, layer, crit), which add up to it, so a slow l_surface_impact names the part that was slow.
static func _impact_at(fx, lk: String, w: int, Tg, tg: Dictionary, T: float, col: Color, dir: Vector3, hd: Dictionary,
		k: float, sustain: float, hero_torp: bool, LI0, pose := {}) -> void:
	var part_us: int = Time.get_ticks_usec() if fx.time_impacts else 0
	if LI0 != null:
		LI0.begin(fx, lk, w, hd)
	var p: Vector3 = tg["p"]
	var n: Vector3 = tg["n"]
	# The final body pose and clipped trail use the same landing as the pop, even if the
	# ship updates its recoil after this callback and before the projectile step.
	if lk in ["torp", "rockets", "star", "tendril"]:
		tg["arrival_p"] = p
	var crit = bool(hd.get("crit", false))
	var torp = lk in ["torp", "rockets", "star", "ram"]
	var beam = family_of(lk) == "lance"
	var bio = lk in ["spine", "tendril", "sporeb", "spores"]
	var light = lk in ["auto", "junk", "las", "scatter", "guns", "flak", "pflak", "mflak", "gflak", "gsentry", "prism"]
	var shield_only: bool = bool(tg.get("shield", false))
	var hull_damage := float(hd.get("hull", 0)) > 0.0
	var glance := not shield_only and armor_glance(hd)
	var organic := {} if shield_only else DEATH.rupture_palette(Tg)
	var severity := WW.severity(hd, glance, bool(hd.get("fatal", false)))
	var heavy_rupture := not organic.is_empty() and WW.has_heavy_contact(severity)
	var breaking: bool = bool(tg.get("breaking", false))
	# Issue 4032: a real heavy kinetic penetration stops one frame and punches in. Ordnance has its own bigger beat;
	# beams sell their weight with heat, the brownout and the ring instead (Ryan's pick 1A).
	var heavy_pen := hull_damage and not glance and not shield_only and not torp and not beam \
		and (w >= 3 or (w >= 2 and lk in ["gauss", "macro"]))
	if fx.can_shove() and not beam and not glance:
		if lk == "ram" and _special_source(hd) != "ram_splash":
			fx.later(T, fx.space_shove.bind(p - dir * 6.0, p + dir * 6.0, 12.0 * k))
		elif torp or heavy_pen or (shield_only and w >= 3):
			fx.later(T, fx.space_shove.bind(p, p, (15.0 if torp else 9.0) * k))
	var pilot_surface: bool = tg.get("pilot_surface_hit", false)
	var frame = tg.get("surface_frame")
	var surface := frame is Transform3D
	# A detached beat still uses the target's palette and size, but has no hull to mark or move.
	var hull_present := _surface_hull_present(Tg)
	if surface:
		fx.record_surface_origin(Tg, "shield arrival" if shield_only else "hull arrival", p, frame)
	# Momentum and the ship's electrical response have separate inputs.
	var ldr := Vector3.ZERO
	if hull_present:
		var absorbed := shield_only or (float(hd.get("shield", 0)) > 0.0 and not hull_damage)
		var imp := _hit_impulse(lk, w, crit and not glance) * (ABSORBED_IMPULSE if absorbed or glance else 1.0)
		var tg_xf: Transform3D = Tg.xf()
		var lhp: Vector3 = tg["lp"] if tg.has("lp") else tg_xf.affine_inverse() * p
		ldr = (tg_xf.basis.inverse() * dir).normalized()
		var ion := lk == "ion"
		# R412 rule 4 (Neon on PR 1699): a shield block is quiet: no brownout and no engine stutter for an absorbed lance,
		# ion or crit; only real hull damage, a shield break, a crit or an ion hit that reaches the hull
		var felt: bool = breaking or (not glance and not absorbed)
		var brownout := felt and (crit or ion or (beam and lk != "needle") or (hull_damage and (w >= 3 or lk == "gauss")))
		# Issue 4032: a deeper, quicker dip (sharper), so an energy hit reads in the hull's own lights
		var dip := (0.72 if crit else (0.66 if ion or w >= 3 else 0.55)) if brownout else 0.0
		var duration := 0.34 + (dip - 0.40) * 0.7
		var energy := beam or lk in ["las", "prism"]
		var ring := maxf(imp, ENERGY_RING * (1.0 if beam else 0.5) * (0.6 + 0.2 * float(w))) if felt and energy else imp
		fx.later(T, func l_hit_react() -> void:
			Tg.hit_react(fx, imp, lhp, ldr, "glance" if glance else ("shield" if absorbed and not breaking else "hull"), ring)
			Tg.hit_power(fx, felt and (hull_damage or breaking or crit or ion), dip, duration))
		if bio and hull_damage and not shield_only and not glance:
			# R398 (issue 1394): remember where acid ate into the hull so an acid kill glows only there.
			var normal: Vector3 = tg.get("ln", Vector3.UP)
			fx.later(T, func l_acid_spot() -> void:
				var sp: Array = Tg.get_meta("acid_spots", [])
				sp.append([lhp, fx.now, normal])
				while sp.size() > MELT_SPOTS: sp.pop_front()
				Tg.set_meta("acid_spots", sp))
	part_us = fx.impact_part("impact:react", part_us)
	var fraction := 0.0 if breaking else float(hd.get("shieldFraction", -1.0))
	if not glance and lk == "tendril":
		THORN.impact(fx, tg, T, col, k, Tg, not organic.is_empty())
	elif organic.is_empty() and not glance and not beam and lk != "ram" and not pilot_surface:
		# The projectile's own pop is right at contact. The bubble or hull response develops around it.
		# Issue 3130: tone down shield contact_pop so the shield hex/ripple and crackle arcs stay sharp without a white disc.
		var size := (1.4 if torp else 0.65) * k
		var pop_col := _shield_contact_color(Tg) if shield_only else col
		if surface and not shield_only: fx.record_surface_origin(Tg, "hit pop", p, frame)
		var pop_power: float = (1.35 if torp else 1.05) if shield_only else (2.8 if torp else 1.9)
		var pop_size: float = size * (0.85 if shield_only else 1.5)
		var pop_px: float = (10.0 if torp else 6.0) if shield_only else (20.0 if torp else 12.0)
		_mod(fx, "res://fx/layers/flash.gd").contact_pop(fx, p, n, T, 0.12 if torp else 0.08, pop_col,
			pop_power, pop_size, pop_px, Tg)
	part_us = fx.impact_part("impact:pop", part_us)
	if shield_only:
		if LAYERS.mod("shield") != null:   # issue 2436 (Astra on PR 2472): the shield layer sizes from the real hit result
			tg["hd"] = hd
		_shield_impact(fx, lk, w, Tg, tg, T, dir, k, sustain, torp, beam, bio, light, col, fraction, hero_torp, pose)
		fx.impact_part("impact:shield", part_us)
		return
	if glance and organic.is_empty():
		_ricochet(fx, Tg, p, n, dir, T, k, frame)
		fx.impact_part("impact:glance", part_us)
		return
	# A damaging hull hit leaves the weapon's own mark (R43, fx_breach.marks_for).
	if hull_damage and hull_present and tg.has("lp"):
		var ld: Vector3 = ldr
		var lp0: Vector3 = tg["lp"]
		var ln0: Vector3 = tg["ln"]
		# Send the null lance's own look in both modes. marks_for keeps R416's three cuts with V2 on
		# and makes Build F's single sealed trench with V2 off. Explicit mark overrides still win.
		var wound_look: String = tg.get("mark_look", {"plasma_cannon": "plasma", "gsentry": "gflak", "junk": "auto"}.get(lk, lk))
		var dealt := float(hd["hull"])
		fx.later(T, func l_mark() -> void: Tg.add_mark(fx, wound_look, w, lp0, ln0, ld, dealt, heavy_rupture))
		# Layered explosives already ignite here. Do not relight the wound on the delayed vent.
		var explosive := LI0 != null and lk in ["torp", "rockets"]
		if organic.is_empty() and not Tg.squadron and Tg.weight > 0 and not explosive:
			var vent_col: Color = Tg.acid_colour() if bio else _penetration_tint(Tg, wound_look, col)
			_penetration_vent(fx, Tg, tg, T + HIT_VENT_DELAY, k * Tg.hit_mark_growth(dealt) * (1.25 if heavy_pen else 1.0), vent_col,
				bio or Tg.faction == "glasswrights")
	var matter_k: float = k * sqrt(float(tg.get("gk", 1.0)))
	if heavy_pen and hull_present:
		# An ordinary gun battery (force 6) shares the heavy one's weight class, so its force tells them apart: it keeps the
		# stop, the punch and its own 0.08 shake, and a shell jolts the view only from the heavy battery's force (10) up.
		var ordinary: bool = lk == "macro" and _struck_force(fx, hd) < WW.BAND_STARTS[1]
		_hit_stop(fx, T, HIT_FEEL["heavy"][1 if crit else 0], HIT_FEEL["heavy"][2], p, 0.0 if ordinary else HIT_FEEL["heavy"][3])
	part_us = fx.impact_part("impact:mark", part_us)
	if not organic.is_empty():
		if hull_damage or glance or bool(hd.get("killed", false)):
			_rupture_hit(fx, Tg, tg, T, dir, matter_k, lk, organic, severity, WW.hit(_struck_force(fx, hd), severity))
			if torp:
				_ordnance_feel(fx, lk, T, p, dir, hd)
			elif beam:
				fx.shake(T, 0.18 if w >= 3 else 0.1, p)
			if crit:
				fx.shake(T + CRIT_BEAT, CRIT_SHAKE, p)
				_hit_stop(fx, T + CRIT_BEAT, 2)
				fx.punch(T + CRIT_BEAT, 0.006, p)
		fx.impact_part("impact:rupture", part_us)
		return
	var look_part := "impact:shell"
	if beam:
		look_part = "impact:beam"
		_beam_burn(fx, lk, Tg, tg, T, sustain, col, matter_k, w, dir, pose)
	elif bio:
		look_part = "impact:bio"
		_bio_splat(fx, lk, w, Tg, tg, T, matter_k)
	elif lk == "gauss":
		look_part = "impact:gauss"
		_gauss_punch(fx, Tg, tg, T, dir, col, matter_k, w)
	elif torp:
		look_part = "impact:ordnance"
		_big_hit(fx, Tg, tg, T, matter_k * (1.5 if lk == "ram" else (0.65 if lk == "rockets" else 1.0)), col, lk == "star", lk, hero_torp, hd, dir)
	elif _old_look(fx):
		_impact_old(fx, lk, w, Tg, tg, T, col, dir, k, light)
	elif lk in CLEAN_FLAK or family_of(lk) == "energy":
		look_part = "impact:energy"
		var stream: int = fx.rng.state
		_energy_hit(fx, lk, w, Tg, tg, T, col, dir, matter_k)
		if lk in ["pflak", "gflak"]:
			_card_spend(fx, stream, _flak_shell_draws(fx, w, Tg, tg, matter_k))
	else:
		_shell_hit(fx, lk, w, Tg, tg, T, col, dir, matter_k)
	part_us = fx.impact_part(look_part, part_us)
	if pilot_surface:
		if hull_present:
			var width: float = matter_k * _mod(fx, "res://fx/layers/book.gd").size(fx, hd) * 0.75
			if (not tg.get("pilot_cards", true) or PILOT.draw(fx, PILOT.HIT, "scorch", p, n, T, width, 1.28, 1.0,
					0.0, false, Tg, Tg._dmg_root, Vector3.ZERO, null, true) == null) and not Tg.dead:
				_heat_spot(fx, p, T, matter_k, width, "shell", 6.0, 2.0, Tg)
	elif LI0 != null:   # issue 2436: the optional contact core and gauss exit wound
		LI0.contact(fx, load("res://fx/fx_weapons.gd"), lk, w, Tg, tg, T, col, dir, matter_k)
	part_us = fx.impact_part("impact:layer", part_us)
	if crit:
		# Stars and point hits share the light, but keep their own crit cards and random draws.
		var ordnance_light := LI0 != null and ORDNANCE_RUNGS.has(lk)
		if bio:
			# Keep the critical beat without layering a generic hot impact over the wet splat.
			fx.shake(T + CRIT_BEAT, CRIT_SHAKE, p)
			_hit_stop(fx, T + CRIT_BEAT, 2)
			fx.punch(T + CRIT_BEAT, 0.006, p)
		elif surface:
			var at := T + CRIT_BEAT
			var force := noted_force(fx)
			# A crit on a vanished hull keeps the resolved impact, not a later hull pose.
			var crit_contact := tg.duplicate()
			crit_contact["keep_detached_contact"] = true
			fx.later(at, func l_surface_crit() -> void:
				_refresh_surface_contact(Tg, crit_contact)
				var previous: Dictionary = fx.dstate.get("lw_force", {})
				note_force(fx, force)
				_crit(fx, Tg, crit_contact, at, k, col, w, true, ordnance_light)
				fx.dstate["lw_force"] = previous)
		else:
			_crit(fx, Tg, tg, T + CRIT_BEAT, k, col, w, true, ordnance_light)
		fx.impact_part("impact:crit", part_us)


static func _rupture_hit(fx, target, tg: Dictionary, at: float, dir: Vector3, k: float, lk: String,
		look: Dictionary, severity: int, force: float) -> void:
	_capture_world_contact(target, tg)
	var frame: Transform3D = tg.get("surface_frame", Transform3D.IDENTITY)
	var local: Vector3 = tg.get("lp", tg["p"])
	var axes := frame.basis.inverse()
	var normal: Vector3 = tg.get("ln", tg["n"])
	var local_dir := (axes * dir).normalized()
	var L: float = target.hull.L
	var size: float = minf(L * 0.034, (0.22 + 0.055 * sqrt(force)) * k)
	var heavy := WW.has_heavy_contact(severity)
	if heavy:
		# Keep the mouth a few scutes across. The shared hit force still separates lighter and heavier weapons.
		size = L * lerpf(0.125, 0.205, force / (force + 16.0)) * 0.25
	var pose := _rupture_hit_pose.bind(target)
	var sac: int = target.hull.flank_contact_near(local) if _surface_hull_present(target) else -1
	if sac >= 0:
		# Keep the surface lip on a flexible crown, moved with the aim bone.
		# A rigid pocket cannot be projected onto this patch.
		size = minf(size, L * 0.014)
		pose = func() -> Transform3D: return _rupture_hit_pose(target) * target.hull.flank_delta(sac)
		var rest: Dictionary = target.hull.flank_contact(sac, true)
		local = rest["p"]
		normal = rest["n"]
	var site := tg
	if sac >= 0:
		site = {"lp": local, "ln": normal, "surface_frame": frame, "sac": sac, "p": tg["p"], "n": tg["n"]}
	fx.later(at, func l_rupture_hit() -> void:
		_refresh_surface_contact(target, site)
		var live := _surface_hull_present(target)
		var p: Vector3 = site["p"]
		var n: Vector3 = site["n"]
		var hit_frame = site.get("surface_frame")
		var d := ((hit_frame as Transform3D).basis * local_dir).normalized() if hit_frame is Transform3D else dir
		if live and severity > WW.Severity.GRAZE:
			var contact := {"p": local, "n": normal}
			if sac >= 0:
				contact["sac"] = sac
			target.set_meta("rupture_contact", contact)
		var scorch = LAYERS.mod("scorch")
		if scorch != null and severity > WW.Severity.GRAZE:
			# Issue 3019: the pocket is a bowl under a skin cut, which needs the Forward+ damage surface. Safe mode
			# (fx.compat) cannot open the skin, so it keeps the visible surface lip instead of a hidden floor.
			if live and heavy and sac < 0 and not fx.compat:
				scorch.rupture_pocket(fx, target, look, local, normal.normalized(), local_dir, size * 4.0, _rupture_hit_pose)
			else:
				var lip: MeshInstance3D = scorch.rupture_lip(fx, look, p, n, d, size * 2.8, fx.now)
				if live: DEATH.RUPTURE.follow_hull(fx, lip, pose)
		# Tissue stays at the heavy wound lip. The long bridging fibres belong to the death split.
		var rfan := impact_fan(n, d, severity == WW.Severity.GRAZE, fx.reduce_motion)
		_throw_debris(fx, p, n, rfan["axis"], fx.now, 1.0, 1, size * (5.0 + severity) * float(rfan["speed_k"]), size, 0.0,
			family_of(lk), target.faction, false, target, hit_frame, severity, look))


static func _rupture_hit_pose(target) -> Transform3D:
	return Transform3D(Basis.IDENTITY, Vector3.INF) if target.gone else DEATH.rupture_pose(target)


static func _ricochet(fx, target, p: Vector3, n: Vector3, dir: Vector3, T: float, k: float, surface_frame = null) -> void:
	var faction := _spark_faction(target)
	var tint := SH.shield_contact_color(faction, FLOOK.shield(faction))
	var pos := p if surface_frame is Transform3D else p + n * 0.10 * k
	var fan := impact_fan(n, dir, true, fx.reduce_motion)
	var skip: Vector3 = fan["axis"]
	var drift: Vector3 = (fan["drift"] as Vector3) * k * fx.unit
	# A soft glint never takes a flash slot from a kill. Issue 4212 (RULEBOOK 6.9a): the baked contact pop, not a drawn glow;
	# it books no flash and leaves fx.rng where the drawn glow left it.
	var glint_keep: int = fx.rng.state
	_mod(fx, "res://fx/layers/book.gd").draw(fx, "lw_muzzle_pop", pos, skip, T, 1.2 * k, 0.12, tint,
		1.2 * (0.65 if fx.reduce_flashing else 1.0), Vector3.ZERO, 0.9, 1.0, 22.0)
	_card_spend(fx, glint_keep, 0)
	_note(fx, "flash", "glance", Vector3.ZERO, n, 0.075, 22.0)
	var response := _impact_response(target)
	if response.debris == "drop" or response.debris == "glass":
		fx.motes(pos, skip, T, faction, 1.5 * k * float(fan["width_k"]), 0.55, 0.7, Color.TRANSPARENT, drift)
		_throw_debris(fx, pos, n, skip, T, k, 3, 9.0, 0.10, 0.0, "glance", faction, false, target, surface_frame,
			WW.Severity.GRAZE, {}, fan)
		return
	_substance_motes(fx, faction, pos, n, skip, T, k, _amount(fx, 9), 22.0 * float(fan["speed_k"]), "glance", 4,
		Color.TRANSPARENT, float(fan["spread_k"]), float(fan["width_k"]), drift, float(fan["min_up"]))


static func _penetration_tint(target, look: String, weapon: Color) -> Color:
	if target.faction == "eclipse":
		return target.fac.damage_glow
	match look:
		"plasma": return SH.PLASMA_DAMAGE
		"ion": return SH.ION_DAMAGE
		"prism": return SH.PRISM_DAMAGE
		"nlance", "doom": return weapon   # Eclipse beams vent in their damage violet (R372)
	return target.fac.damage_glow


static func _penetration_vent(fx, target, contact: Dictionary, T: float, k: float, col: Color, light_only: bool) -> void:
	fx.later(T, func l_penetration_vent() -> void:
		_refresh_surface_contact(target, contact)
		var p: Vector3 = contact["p"]
		var n: Vector3 = contact["n"]
		fx.record_surface_origin(target, "hit vent", p, contact["surface_frame"])
		if str(target.faction) == "chorus":
			# Issue 4197: living tissue weeps. The code-drawn vent jet drew a straight lime line off the hide; this is wet
			# matter and a dull glow in the wound, in ochre and olive.
			var rng_keep: int = fx.rng.state
			var wet := CHORUS_WEEP
			fx.motes(p, n, T, "chorus", clampf(1.9 * k, 0.9, 3.2), 0.7, 0.85, wet, n * 0.8 * k * fx.unit)
			load("res://fx/layers/book.gd").draw_attached(fx, "lw_muzzle_heat", target, p + n * 0.05 * k * fx.unit, n, T, 0.8 * k,
				HIT_VENT_LIFE, wet, 0.8, 0.8, 0.0)
			fx.rng.state = rng_keep
		elif contact.get("pilot_surface_hit", false):
			# The pilot wound uses a ragged ignition instead of the older vent jet.
			if not fx.reduce_flashing:
				fx.spr(p, T, 0.16, col, 1.35, 0.32 * k, 0.56 * k, fx.HOT_FLECK_SPRITE, n * 0.44 * k, 4.0)
		elif light_only or not fx.reduce_flashing or (_surface_hull_present(target) and not target.dead and is_instance_valid(target._dmg_root)):
			# Issue 4212 (RULEBOOK 6.9a): every metal hull vents the way the Chorus weeps, as baked pieces: the baked heat in
			# the wound and, on a damaging hit, the hull's own thrown substance. The drawn vent jet and its glow are retired.
			_hull_vent(fx, target, p, n, T, k, col, not light_only)
		var sx = fx.sound()
		if sx != null: sx.play("dmg_breach_vent", {"pos": p, "gain": 0.28})
		_note(fx, "vent", "penetration", n, n, HIT_VENT_LIFE, 13.0, col))

# Issue 4212: the vent of a metal hull's wound, from baked pieces only. The heat rides the plate while the ship lives and
# stays at the last seat once its damage root is gone. Takes no fx.rng draw, as the drawn vent jet took none.
static func _hull_vent(fx, target, p: Vector3, n: Vector3, T: float, k: float, col: Color, throw: bool) -> void:
	var keep: int = fx.rng.state
	var book = _mod(fx, "res://fx/layers/book.gd")
	var seat: Vector3 = p + n * 0.06 * k * fx.unit
	if throw:
		fx.motes(p, n, T, str(target.faction), clampf(1.6 * k, 0.8, 3.0), 0.6, 0.8, Color.TRANSPARENT, n * 0.6 * k * fx.unit)
	if _surface_hull_present(target) and not target.dead and is_instance_valid(target._dmg_root):
		book.draw_attached(fx, "lw_muzzle_heat", target, seat, n, T, 0.9 * k, HIT_VENT_LIFE, col, 0.9, 0.85, 0.0, 13.0)
	else:
		book.draw(fx, "lw_muzzle_heat", seat, n, T, 0.9 * k, HIT_VENT_LIFE, col, 0.9, n * 0.6 * k, 0.85, 0.0, 13.0)
	_card_spend(fx, keep, 0)


# The baked kinetic core on the struck hull. Issue 4197: on Directorate steel it is drawn under its clipping point, so the
# blue-white core keeps its shape instead of filling in as one white blob.
static func _kinetic_core(fx, target, p: Vector3, n: Vector3, axis: Vector3, T: float, k: float, heavy: float, fam: String,
		tint: Color, surface: bool) -> void:
	if target == null or target.faction != "meridian":
		COMBAT_VFX.kinetic_impact(fx, target, p, n, axis, T, k, heavy, fam, tint, surface)
		return
	var flak := fam == "flak"
	var dir := axis.normalized() if axis.length_squared() > 1e-4 else n
	var anchor: Node3D = target._dmg_root if surface and is_instance_valid(target._dmg_root) else null
	COMBAT_VFX.draw(fx, "wpn_impact_kinetic_core", p + n * 0.14 * k, dir, T, (1.85 if flak else 2.85) * clampf(heavy, 0.55, 1.85) * k,
		0.36 if flak else 0.44, tint, 0.80, Vector3.ZERO if fx.reduce_motion else dir * 0.65 * k * fx.unit, 0.86, 12.0 if flak else 18.0, anchor, true)


# Issue 461, the shell row (macro, autocannon, scatter, strike craft guns, flak): a short white bite on the plate, then a
# cone of sparks that skips off it (the shell's own direction reflected off the plate), torn chips, a puff of dust that
# hangs for a few seconds, embers, and a dent that glows and cools.
static func _shell_hit(fx, lk: String, w: int, Tg, tg: Dictionary, T: float, col: Color, dir: Vector3, k: float) -> void:
	var p: Vector3 = tg["p"]; var n: Vector3 = tg["n"]
	var fam := family_of(lk)
	var px := ladder_px(lk, w, tg)
	var gk: float = float(tg.get("gk", 1.0))
	var faction: String = Tg.faction if Tg != null else "metal"
	var response := _impact_response(Tg)
	var tint := _impact_color(response, Tg, Color(0.94, 0.67, 0.33))
	# Every physical gun gets the same finished sequence, at its own rung of the weapon ladder.
	var frame = tg.get("surface_frame")
	var surface := frame is Transform3D
	_staged_hit(fx, Tg, p, T, false, gk, n, px, Color(1, 0.55, 0.15), false, 0.0, 0.0,
		false, false, Callable(), tg if surface else {})
	_note(fx, "flash", fam, Vector3.ZERO, n, 0.12, px)
	var fan := impact_fan(n, dir, false, fx.reduce_motion)
	var skip: Vector3 = fan["axis"]
	var heavy: float = [0.0, 0.7, 1.0, 1.35][clampi(w, 1, 3)] * gk
	if tg.has("pilot_weight"):
		var weight: float = tg["pilot_weight"]
		heavy = 1.35 * weight
		k *= weight
	if fam == "flak":
		heavy *= 0.5
	var drift: Vector3 = (fan["drift"] as Vector3) * k * fx.unit
	if response.debris != "drop":
		if SUBSTANCE.of(faction)["kinetic_core"]:
			_kinetic_core(fx, Tg, p, n, skip, T, k, heavy, fam, tint, surface)
		_throw_sparks(fx, p if surface else p + n * 0.15 * k, n, skip, T, k, _spark_faction(Tg), int(round(17.0 * heavy)),
			32.0 * float(fan["speed_k"]), 0.45 * float(fan["spread_k"]), fam, float(fan["width_k"]), drift, float(fan["min_up"]))
	else:
		_wet_motes(fx, p, n, skip, T, 2.9 * k * heavy * float(fan["width_k"]), faction, drift, float(fan["min_up"]))
	if w >= 3 and fam != "flak" and not bool(tg.get("_combat_breach_drawn", false)):
		if COMBAT_VFX.breach_plume(fx, Tg, p, n, T + 0.04, k * 0.65, response, surface):
			tg["_combat_breach_drawn"] = true
	if fam != "flak" or not response.fire_body:
		_throw_debris(fx, p, n, skip, T, k, int(round(4.0 * heavy)), 11.0, 0.16, 0.7, fam, faction, lk == "macro", Tg, frame,
			WW.Severity.SOLID, {}, fan)
	_impact_gas(fx, p if surface else p + n * 0.3 * k, n, T, k, Color(0.40, 0.38, 0.36), 1 if heavy < 0.9 else 2,
		1.6 * heavy + 0.6, fam, 0.34, response, skip, Tg if surface else null, frame)
	_impact_embers(fx, p if surface else p + n * 0.1 * k, n, T + 0.05, k, int(round(6.0 * heavy)), fam, response, Tg, METAL_EMBER, skip)
	if not tg.get("pilot_surface_hit", false):
		_heat_spot(fx, p + n * 0.15 * k, T, k, 0.9 * (1.0 + 0.3 * float(w - 1)), fam, 5.0 + 2.0 * float(w), 2.0, Tg)
	_molten_light(fx, fx.light(p + n * 0.8 * k, T, 0.30, HULL_LIGHT if w >= 2 else 5.5, tint, 0, 0.0, false, false,
		weapon_light_specular(lk, w >= 3)), Tg, w)
	fx.shake(T, 0.04 if w <= 1 else 0.08, p)


# What the shell row (_shell_hit) takes from the effects stream for one flak round. The picket laser and the null shredder used
# to hit through it and still spend the same, so every later effect keeps its path (weapon_parity_burn5_check compares both).
static func _flak_shell_draws(fx, w: int, Tg, tg: Dictionary, k: float) -> int:
	var heavy: float = [0.0, 0.35, 0.5, 0.675][clampi(w, 1, 3)] * float(tg.get("gk", 1.0))
	var response := _impact_response(Tg)
	var chips := roundi(4.0 * heavy)
	var draws := 3   # the staged flash
	if response.debris == "drop":   # wet lumps, then the fume (a hull with a rupture palette never comes this far)
		draws += 5 * _amount(fx, chips)
		return draws if fx.quality == "low" else draws + 8 * _amount(fx, 2 if heavy < 0.9 else 3)
	draws += 7 * _amount(fx, ceili(roundi(17.0 * heavy) * 1.5 * _spark_size(k)))   # sparks
	if response.fire_body:   # embers
		return draws + 5 * _amount(fx, ceili(roundi(6.0 * heavy) * 1.5))
	return draws + 10 * (mini(chips, 3) if fx.quality == "low" else _amount(fx, ceili(chips * 1.75)))   # glass splinters


# Issue 461, the energy row (las, plasma, prism): a sharp white touch of one or two frames, then a splash that runs out
# along the plate in its own colour (molten drops skating over it), a little vapour,
# and a short scorch that glows about a second and a half. The prism adds a rainbow glint; plasma throws blue slag.
static func _energy_hit(fx, lk: String, w: int, Tg, tg: Dictionary, T: float, col: Color, dir: Vector3, k: float) -> void:
	var p: Vector3 = tg["p"]; var n: Vector3 = tg["n"]
	var px := ladder_px(lk, w, tg)
	var response := _impact_response(Tg)
	var contact := _impact_color(response, Tg, col)
	_staged_hit(fx, Tg, p, T, false, float(tg.get("gk", 1.0)), n, px, col, true,
		0.0, 0.0, false, false, Callable(), tg if tg.has("surface_frame") else {})
	if response.debris != "drop":
		COMBAT_VFX.energy_impact(fx, Tg, p, n, T, k, w, contact, lk, tg.has("surface_frame"))
	_note(fx, "flash", "energy", Vector3.ZERO, n, 0.08, px)
	# R303: the hot contact and skating drops carry the splash, without a visible disc in space.
	# drops that skate along the plate (tangent to it, a little off it), slowing as they cool
	var fan := impact_fan(n, dir, false, fx.reduce_motion)
	var run: Vector3 = fan["tangent"]
	var fan_drift: Vector3 = (fan["drift"] as Vector3) * 0.6 * k * fx.unit
	var struck := _spark_faction(Tg)
	if response.debris == "drop":
		_wet_motes(fx, p, n, run + n * 0.6, T, (1.5 + 0.35 * w) * k * float(fan["width_k"]), struck, fan_drift)
	else:
		# Plasma leaves its own hot slag on metal. Obsidian and glass break in their own light.
		var slag := Color.TRANSPARENT
		if SUBSTANCE.of(struck)["takes_slag"]:
			slag = PLASMA_HOT if lk == "plasma" else (col if lk == "plasma_cannon" else Color.TRANSPARENT)
		_substance_motes(fx, struck, p + n * 0.05 * k, n, run + n * 0.25, T, k,
			_amount(fx, roundi((9 + 4 * w) * _spark_size(k))), 10.0 * float(fan["speed_k"]), "energy", 4, slag,
			0.55 * lerpf(1.0, 0.55, float(fan["oblique"])), float(fan["width_k"]), fan_drift, 0.08)
	_impact_embers(fx, p + n * 0.1 * k, n, T + 0.08, k, 4 + w, "energy", response, Tg, col * 0.35, fan["axis"])
	if lk in ["prism", "mflak"] and response.debris != "drop":
		for j in 3:
			fx.spr(p + n * 0.2 * k, T + j * 0.04, 0.35, contact, 2.6, 0.5 * k, 0.9 * k, 16, Vector3.ZERO, 0.0, 0.0, 0.0, px * 0.6)
	if lk == "plasma" or not response.fire_body:
		_throw_debris(fx, p, n, fan["axis"], T, k, 2 + w, 5.0, 0.12, 1.0, "energy", Tg.faction if Tg != null else "metal", false, Tg,
			tg.get("surface_frame"), WW.Severity.SOLID, {}, fan)
	if lk == "plasma" or response.debris == "drop":
		# a little slag vapour; las and prism leave no smoke (playbook: "A tiny hot spark. No smoke.")
		_impact_gas(fx, p + n * 0.2 * k, n, T, k, Color(0.36, 0.40, 0.46), 1, 1.4, "energy", 0.2, response)
	_heat_spot(fx, p + n * 0.12 * k, T, k, 0.7 * (1.0 + 0.3 * float(w - 1)), "energy", 5.0 + 1.5 * float(w), 2.0, Tg)
	_molten_light(fx, fx.light(p + n * 0.7 * k, T, 0.26, 6.5 if w <= 1 else HULL_LIGHT, contact, 0, 0.0, false, false,
		weapon_light_specular(lk, w >= 3)), Tg, w)
	fx.shake(T, 0.03 if w <= 1 else 0.06, p)


# The pre-Cone-B look ("today"), only for the review capture's before stills.
static func _impact_old(fx, lk: String, w: int, Tg, tg: Dictionary, T: float, col: Color, dir: Vector3, k: float, light: bool) -> void:
	var p: Vector3 = tg["p"]; var n: Vector3 = tg["n"]
	var size := (3.8 if light else (5.6 if w <= 2 else 7.0)) * k
	var tint: Color = col if lk in ["las", "prism", "plasma", "pflak", "mflak", "gflak"] else Color(0.94, 0.67, 0.33)
	tint = _impact_color(_impact_response(Tg), Tg, tint)
	_burst(fx, p+n*0.35*k, n, T, size, "flash", 0.24 if light else 0.32, tint, 4.2, HIT_PX[clampi(w,1,3)])
	fx.later(T + 0.025, func l_legacy_vent() -> void:
		_refresh_surface_contact(Tg, tg)
		var normal: Vector3 = tg["n"]
		_vent(fx, (tg["p"] as Vector3) + normal * 0.5 * k, normal, T + 0.025, size * 0.85,
			0.38, tint, 0.9, normal * 4.0 * k, 0.55, 1.0, w, Tg, true))
	_impact_sparks(fx, p + n * 0.15 * k, (n - dir * 0.25).normalized(), T, k, _spark_faction(Tg), 7 if light else 12)
	var glow := size * 0.45
	fx.spr(p + n * 0.25 * k, T, 0.7 if light else 1.0, tint, 1.0, glow * 0.18, glow * 0.13, 21)
	fx.later(T + 0.08, func l_legacy_cool() -> void:
		_refresh_surface_contact(Tg, tg)
		var origin: Vector3 = (tg["p"] as Vector3) + (tg["n"] as Vector3) * 0.25 * k
		_burst(fx, origin, Vector3.UP, T + 0.08, glow * 0.9, "cool", 0.42 if light else 0.50,
			tint, 0.55, 0.0, Vector3.ZERO, 0.40))
	fx.light(p+n*2.0*k,T,0.22,5.0 if light else HULL_LIGHT,tint,0)


static func _shield_contact_color(target) -> Color:
	var faction: String = target.faction if target != null else "meridian"
	return SH.shield_contact_color(faction, FLOOK.shield(faction))


static func _shield_impact(fx, lk: String, w: int, Tg, tg: Dictionary, T: float, dir: Vector3, k: float, sustain: float, torp: bool, beam: bool, bio: bool, light: bool, col := Color.WHITE, fraction := -1.0, hero_torp := false, beam_pose := {}) -> void:
	var LY = LAYERS.mod("shield")
	if LY != null and LY.owns(lk, torp, beam, light):
		LY.impact(fx, lk, w, Tg, tg, T, dir, k, torp, light, fraction, hero_torp)
		return
	var p: Vector3 = tg["p"]
	var n: Vector3 = tg["n"]
	var core := _shield_contact_color(Tg)
	var strength = 0.6 if light else (1.0 if w <= 2 else 1.4)
	var spread = (9.0 if light else 14.0) * k
	var life = float(fx.timing.get("shield", 0.6))
	if torp:
		strength = 2.2
		spread = 26.0 * k
		life = 1.1
	elif lk == "ion":
		strength = 1.5
		life = maxf(sustain, 0.3) + 0.55
		spread = 22.0 * k
	elif beam:
		life = maxf(sustain, 0.3) + 0.5
		spread = 16.0 * k
	elif lk == "gauss":
		strength = 1.6
		spread = 7.0 * k
		life = 0.45
	elif lk in ["flak", "pflak", "gflak", "gsentry", "mflak", "spores", "guns"]:
		strength = 0.35
		spread = 4.0 * k
		life = 0.3
	strength *= 1.3
	if _surface_hull_present(Tg):
		Tg.shield_hit(fx, tg["local"], T, strength, spread, life, fraction)
		if beam and sustain > 0.3:
			# slow rings while the beam holds (one per 0.35 s), not counted flashes. Issue 4283: they carry the hit's own shield
			# level (they passed 0, so a full shield drew spent under every beam), held at a quarter so only the hit itself strains.
			var level := fraction if fraction < 0.0 else maxf(fraction, 0.25)
			var t = T + 0.35
			while t < T + sustain:
				Tg.shield_hit(fx, tg["local"], t, 0.6, spread * 0.8, 0.6, level)
				t += 0.35
	# The short contact and forks contrast with the faction-coloured ripple racing along the bubble, so a shield hit reads from the
	# battle camera as that ship's shield. Issue 461: a torpedo on a shield is the ladder's torpedo-on-a-shield row (a
	# 110 px flash and the biggest body of any hit, the 156 px ripple), sized by the gun and the ship as every hit is.
	var gt: float = float(tg.get("gk", 1.0)) * float(tg.get("tk", 1.0))
	var spx: float = 36.0 if light else (46.0 if w <= 2 else 56.0)
	var rpx: float = spx * 1.3
	if torp:
		spx = float(LADDER_PX["torp_shield"]) * gt * (0.65 if lk == "rockets" else 1.0)
		rpx = float(LADDER_PX["torp_ripple"]) * gt * (0.65 if lk == "rockets" else 1.0)
	# The crackle uses the ladder width as its pixel floor for both drawing and booking.
	var booked := _shield_crackle(fx, p, n, T, k, core, spx, 3 if light else (8 if torp else 5), torp, hero_torp)
	_note(fx, "flash", "shield", Vector3.ZERO, n, 0.30, spx)
	# R303: hits[] draws the travelling ripple on the shield, without a flat disc.
	_note(fx, "ripple", "shield", Vector3.ZERO, n, 0.9, rpx)
	# An ordinary block keeps its ripple and local arc, never a spray.
	# Breaking impacts use authored Blender flipbooks (RULEBOOK 6.9a, issue 3323): no straight-line sparks or code distortion.
	if bool(tg.get("breaking", false)):
		load("res://fx/layers/shield.gd").break_sparks(fx, p, n, T, k, _spark_faction(Tg), 6 if light else (16 if torp else 10), torp, core)
	if lk == "ion":
		# Authored Blender branching arcs crawl across the shield contact while a focused additive contact flare holds dwell.
		var across := n.cross(Vector3.UP if absf(n.y) < 0.9 else Vector3.RIGHT).normalized()
		var up := n.cross(across)
		var sh_layer = load("res://fx/layers/shield.gd")
		for j in mini(_amount(fx, 4), 3):
			var angle := TAU * float(j) / 3.0
			var tangent := across * cos(angle) + up * sin(angle)
			var at := T + 0.05 * j
			var ln := (tg["surface_frame"] as Transform3D).basis.inverse() * tangent if tg.has("surface_frame") else tangent
			fx.later(at, func l_ion_shield_fork() -> void:
				_refresh_surface_contact(Tg, tg)
				var normal: Vector3 = tg["n"]
				var d := ((tg["surface_frame"] as Transform3D).basis * ln).normalized() if tg.has("surface_frame") else tangent
				var axis := (normal * 0.55 + d * 0.85).normalized()
				var sz := (3.2 + float(j % 2) * 1.1) * k
				sh_layer.draw_emissive(fx, "lw_shield_arc_shell", (tg["p"] as Vector3) + normal * 0.03 * k,
					axis, at, sz, 0.38, core, 1.55, Vector3.ZERO, 1.0, 1.0, 8.0, Tg))
		# Focused additive contact refresh across the ion beam's sustain so dwell reads bright at +0.24 / +0.42 s.
		var dwell := maxf(sustain, 0.35)
		var pulse_t := T + 0.18
		while pulse_t < T + dwell:
			var at := pulse_t
			fx.later(at, func l_ion_shield_dwell() -> void:
				_refresh_surface_contact(Tg, tg)
				var normal: Vector3 = tg["n"]
				sh_layer.draw_emissive(fx, "lw_shield_arc_gauss", (tg["p"] as Vector3) + normal * 0.03 * k,
					normal, at, 2.6 * k, 0.28, core, 1.85, Vector3.ZERO, 1.0, 1.0, 10.0, Tg))
			pulse_t += 0.18
	elif beam:
		for j in int(sustain / 0.25):
			var at := T + 0.2 + j * 0.25
			fx.later(at, func l_shield_crackle() -> void:
				_refresh_surface_contact(Tg, tg)
				_shield_crackle(fx, tg["p"], tg["n"], at, k, core, 32.0, 3, false))
	if torp and bool(tg.get("breaking", false)):
		load("res://fx/layers/shield.gd").break_shock(fx, p, n, T, k, core, 3.8 * k, 0.28, false, Tg)
		fx.shake(T, 0.12, p)
	var event = fx.light(p + n * 2.0 * k, T, sustain + 0.2 if beam else 0.3, HULL_LIGHT, core,
		1 if beam else 0, TORP_LIGHT_REACH if torp else 0.0, hero_torp and booked, false, weapon_light_specular(lk, torp or w >= 3))
	if not beam_pose.is_empty():
		beam_pose["lights"].append({"event": event, "site": tg, "lift": 2.0 * k})


# Authored Blender branching shield arc replacing legacy sprite kind 13 and ribbon kind 6 (RULEBOOK 6.9a, issue 3323 r2).
# Routes through BOOK.fit_row + BOOK.draw_flash so the booked disc and duration strictly cover the drawn arc (RULEBOOK 6.2).
static func _shield_crackle(fx, p: Vector3, n: Vector3, t: float, k: float, col: Color, px: float, count: int, torp: bool, hero := false) -> bool:
	var book = _mod(fx, "res://fx/layers/book.gd")
	var kind := "lw_shield_arc_torp" if torp else ("lw_shield_arc_shell" if count >= 4 else "lw_shield_arc_gauss")
	var lit := 0.606 if torp else (0.462 if count >= 4 else 0.251)
	var centre := p + n * 0.15 * k
	var raw_size := (5.4 if torp else (3.6 if count >= 4 else 2.6)) * k
	var arc_size: float = book.fit_row(fx, centre, raw_size, 13, px)
	var draw_px: float = maxf(floorf(px) - 1.0, 0.0) / (1.45 * lit)
	var life := 0.34
	return book.draw_flash(fx, kind, centre, n, t, arc_size, life, col, 4.2 if torp else 3.2, 13,
		draw_px, null, not torp, hero, px)


# Issue 461, the lance row: a contact burn that stays lit and crawls along the hull while the beam dwells (pulses at the
# ladder's lance size), spraying molten metal off the plate; a third of a second of tail when it lifts; the line it
# crawled glows for about three seconds, and the slot it cut (fx_breach) stays. The ion beam burns blue-white with
# crawling arcs and throws no molten metal; the needle is a light beam with a short crawl.
static func _beam_burn(fx, lk: String, Tg, tg: Dictionary, T: float, sustain: float, col: Color, k: float, w := 3, dir := Vector3.ZERO, beam_pose := {}) -> void:
	_capture_world_contact(Tg, tg)
	var p: Vector3 = tg["p"]; var n: Vector3 = tg["n"]
	var dur := maxf(sustain,0.25)
	var steps := maxi(2,int(ceil(dur/0.09)))
	var px := ladder_px(lk, w, tg)
	var ion := lk == "ion"
	var null_lance := lk == "nlance"
	var spectral := lk in ["ion", "nlance", "doom", "needle", "pulsar"]
	var response := _impact_response(Tg)
	var contact := col if null_lance else _impact_color(response, Tg, col)
	var flash := col if null_lance else _impact_color(response, Tg, col if spectral else col.lerp(Color(1.0, 0.72, 0.38), 0.55))
	var molten := _impact_color(response, Tg, col.lerp(Color.WHITE, 0.22) if spectral else col.lerp(Color(0.97, 0.66, 0.30), 0.6))
	# the crawl: along the plate, the way the beam was sweeping (its own direction laid onto the plate)
	var run: Vector3 = dir - n * dir.dot(n)
	if run.length() < 0.05:
		run = n.cross(Vector3.UP if absf(n.y) < 0.9 else Vector3.RIGHT)
	run = run.normalized()
	var reach: float = (clampf(Tg.hull.L * 0.10, 1.0, 4.0) if Tg != null else 2.0) * (0.5 if lk == "needle" else 1.0)
	var frame: Transform3D = tg.get("surface_frame", Transform3D.IDENTITY)
	var lp: Vector3 = tg.get("lp", frame.affine_inverse() * p)
	var ln: Vector3 = tg.get("ln", (frame.basis.transposed() * n).normalized())
	var local_run := (frame.basis.inverse() * run).normalized()
	var last := tg
	# Every beat lands within 0.65 of `reach` of the first contact and takes a plate within `reach` of itself.
	var patch := PackedInt32Array()
	var patched: bool = lk != "needle" and lossless_perf3() and _surface_hull_present(Tg)
	if patched:
		patch = _plate_patch(Tg.hull, lp, ln, reach * 1.7)
	for j in steps:
		var u := float(j) / float(steps - 1)
		var at := T + u * dur
		var site := tg
		if _surface_hull_present(Tg):
			var hint := lp + local_run * reach * (u - 0.35)
			var outside: Vector3 = hint + ln * Tg.hull.W
			var hit: Dictionary
			if lk == "needle":
				hit = Tg.hull.sampled_hit(outside, Tg.hull.section_of(hint.x), -1, ln, hint)
			else:
				hit = _patch_sample(Tg.hull, patch, hint) if patched else Tg.hull.ray(outside, -ln)
			if not hit.is_empty() and (hit.p as Vector3).distance_to(hint) < reach:
				site = {"lp": hit.p, "ln": hit.n, "surface_frame": frame}
		elif not tg.has("surface_frame"):
			site = {"p": p + run * reach * (u - 0.35), "n": n}
		last = site
		var energy_beat: bool = j == 0 or (not bool(fx.reduce_flashing) and steps >= 4 and j == steps / 2)
		fx.later(at, func l_beam_plate() -> void:
			_refresh_surface_contact(Tg, site)
			var pj: Vector3 = site["p"]
			var nj: Vector3 = site["n"]
			var pose: Transform3D = site.get("surface_frame", frame)
			var tangent := (pose.basis * local_run).normalized()
			if energy_beat and response.debris != "drop":
				COMBAT_VFX.energy_impact(fx, Tg, pj, nj, at, k, w, contact, lk, site.has("surface_frame"))
			if j % 2 == 0:
				if null_lance and not response.get("hot_plate", false):
					# A clean, budgeted flare. Do not borrow the struck material's green or warm tint.
					fx.spr(pj + nj * 0.3 * k, at, 0.16, flash, 4.2, 2.0 * k, 2.0 * k, 13,
						Vector3.ZERO, 0.0, 0.0, 0.0, px * BURST_PX_K)
				else:
					_impact_flash(fx, Tg, pj, nj, at, k, 4.0 * k, 0.16, flash, px * BURST_PX_K, response, 0.3 * k, 4.2, site)
				_note(fx, "flash", "lance", Vector3.ZERO, nj, 0.16, px)
			fx.spr(pj + nj * 0.2 * k, at, 0.18, contact, 3.0, 1.2 * k, 1.6 * k, 13, Vector3.ZERO, 0.0, 0.0, 0.0, px * 0.45)
			# The null trench carries its own violet heat, with no orange plate spot or molten metal.
			if not null_lance:
				_heat_spot(fx, pj + nj * 0.1 * k, at, k, 0.7, "lance", 6.0, 1.5, Tg, site.get("surface_frame"))   # issue 4032: a hotter sear
			if not ion and not null_lance and (response.fire_body or response.debris == "glass"):
				var scale := _spark_size(k)
				var count := _amount(fx, roundi(5.0 * scale))
				_substance_motes(fx, _spark_faction(Tg), pj, nj, nj + tangent * 0.6, at, k, count, 8.0, "lance", 5)
			elif ion and j % 2 == 0:
				fx.rib(pj, _outward(nj, fx.rdir(), 0.3), 1.8 * k, at, 0.09, molten, 1.2, 0.12 * k, 0.04 * k, 6))
	var tail := last
	var tail_at := T + dur
	fx.later(tail_at, func l_beam_tail() -> void:
		_refresh_surface_contact(Tg, tail)
		var pt: Vector3 = tail["p"]
		var nt: Vector3 = tail["n"]
		if tail.has("surface_frame"): fx.record_surface_origin(Tg, "beam tail", pt, tail["surface_frame"])
		if ion: _impact_embers(fx, pt, nt, tail_at, k, 5, "lance", response, Tg, col * 0.28)
		fx.spr(pt + nt * 0.2 * k, tail_at, 0.33, contact, 2.6, 1.6 * k, 1.0 * k, 13,
			Vector3.ZERO, 0.0, 0.0, 0.0, px * 0.4))
	if ion:
		_ion_crawl(fx, Tg, tg, T, contact, k)
	if not null_lance:
		fx.later(T + 0.2, func l_beam_gas() -> void:
			_refresh_surface_contact(Tg, tg)
			var normal: Vector3 = tg["n"]
			var pose: Transform3D = tg.get("surface_frame", frame)
			var axis := (normal + (pose.basis * local_run).normalized() * 0.7).normalized()
			_impact_gas(fx, tg["p"], normal, T + 0.2, k, molten.lerp(Color(0.38, 0.37, 0.36), 0.75),
				3, 2.2, "lance", 0.28, response, axis, Tg, tg.get("surface_frame")))
	if not ion and not null_lance:
		fx.later(T + dur * 0.3, func l_beam_embers() -> void:
			_refresh_surface_contact(Tg, tg)
			_impact_embers(fx, tg["p"], tg["n"], T + dur * 0.3, k, 6, "lance", response, Tg, col * 0.28))
		fx.later(T + dur * 0.6, func l_beam_debris() -> void:
			_refresh_surface_contact(Tg, tail)
			var normal: Vector3 = tail["n"]
			var pose: Transform3D = tail.get("surface_frame", frame)
			var axis := (normal + (pose.basis * local_run).normalized() * 0.5).normalized()
			_throw_debris(fx, tail["p"], normal, axis, T + dur * 0.6, k, 2, 5.0, 0.12, 1.0, "lance",
				Tg.faction if Tg != null else "metal", false, Tg, tail.get("surface_frame")))
	if lk == "doom":
		for j in 3:
			var at := T + j * 0.12
			fx.later(at, func l_doom_arc() -> void:
				_refresh_surface_contact(Tg, tg)
				fx.rib(tg["p"], fx.rcone(tg["n"], 0.8), 2.5 * k, at, 0.1, contact, 1.0, 0.15 * k, 0.05 * k, 6))
	# Doom lights only the struck plating. The existing mark cools into a scar.
	var lift := (0.6 if lk == "doom" else 2.0) * k
	var event = fx.light(p + n * lift, T, dur + 0.15, 6.5, contact, 1, 4.5 * k if lk == "doom" else 0.0, false, false, weapon_light_specular(lk, w >= 3))
	_molten_light(fx, event, Tg, w)
	if not beam_pose.is_empty():
		beam_pose["lights"].append({"event": event, "site": tg, "lift": lift})
	fx.shake(T, 0.18 if w >= 3 else 0.1, p)   # issue 4748: a heavy lance hits harder, still with no stop (pick 1A)


# Issue 1587: an ion hull hit crawls. 2 or 3 short (0.4 s) lightning threads jump from the contact across nearby plating
# (each lands on a cached plate or ray hit), and the struck ship's lights brown out for half a second (power_dip).
static func _ion_crawl(fx, Tg, tg: Dictionary, T: float, col: Color, k: float) -> void:
	_capture_world_contact(Tg, tg)
	var hot: Color = col.lerp(Color.WHITE, 0.35)
	var reach: float = clampf(Tg.hull.L * 0.12, 1.2, 5.0) if Tg != null else 2.0
	var frame: Transform3D = tg.get("surface_frame", Transform3D.IDENTITY)
	var lp: Vector3 = tg.get("lp", tg["p"])
	var ln: Vector3 = tg.get("ln", tg["n"])
	# Every thread aims within `reach` of the contact and takes a plate within `reach` of its aim.
	var patched: bool = lossless_perf3() and _surface_hull_present(Tg)
	var patch := _plate_patch(Tg.hull, lp, ln, reach * 2.05) if patched else PackedInt32Array()
	for j in 2 + (1 if fx.rng.randf() < 0.5 else 0):
		var tang: Vector3 = fx.rdir().slide(ln).normalized()
		if tang.is_zero_approx():
			tang = ln.cross(Vector3.UP if absf(ln.y) < 0.9 else Vector3.RIGHT).normalized()
		var q: Vector3 = lp + tang * reach * fx.rng.randf_range(0.5, 1.0)
		var tip := {"p": q, "n": ln}
		if _surface_hull_present(Tg):
			var hit: Dictionary = _patch_sample(Tg.hull, patch, q, lp) if patched else Tg.hull.ray(q + ln * Tg.hull.W, -ln)
			if (not hit.is_empty() and (hit.p as Vector3).distance_to(q) < reach
					and (hit.p as Vector3).distance_to(lp) >= 0.05):
				tip = {"lp": hit.p, "ln": hit.n, "surface_frame": frame}
			else:
				# Keep the thread count on thin or hollow plating. Use a cached surface point
				# when the short projection misses the hull.
				var best := INF
				for i in Tg.hull.sp.size():
					var sample: Vector3 = Tg.hull.sp[i]
					var distance := sample.distance_squared_to(q)
					if distance < best and sample.distance_squared_to(lp) >= 0.0025:
						best = distance
						tip = {"lp": sample, "ln": Tg.hull.sn[i], "surface_frame": frame}
				if not tip.has("lp"):
					tip = {"lp": q, "ln": ln, "surface_frame": frame}
		elif tg.has("surface_frame"):
			tip = {"lp": q, "ln": ln, "surface_frame": frame}
		var at := T + 0.05 + j * 0.11
		fx.later(at, func l_ion_crawl() -> void:
			_refresh_surface_contact(Tg, tg)
			_refresh_surface_contact(Tg, tip)
			var p: Vector3 = tg["p"]
			var d: Vector3 = (tip["p"] as Vector3) - p
			if d.length() >= 0.05:
				fx.rib(p + (tg["n"] as Vector3) * 0.1 * k, d.normalized(), d.length(), at,
					0.4, hot, 1.3, 0.10 * k, 0.03 * k, 6))
		fx.later(at + 0.05, func l_ion_tip() -> void:
			_refresh_surface_contact(Tg, tip)
			fx.spr((tip["p"] as Vector3) + (tip["n"] as Vector3) * 0.1 * k, at + 0.05,
				0.25, col, 1.6, 0.5 * k, 0.9 * k, 13))

# Flight keeps the weapon colour. On contact, use the struck hull's palette for the pressure puff and wet residue.
# The short splat gives way to the local acid mark, never to molten metal (R398).
static func _bio_splat(fx, lk: String, w: int, Tg, tg: Dictionary, T: float, k: float) -> void:
	var p: Vector3 = tg["p"]; var n: Vector3 = tg["n"]
	var eclipse: bool = Tg != null and Tg.faction == "eclipse"
	var col: Color = Tg.acid_colour() if Tg != null else Color(0.1, 0.1, 0.1)
	var flash_col: Color = col.lerp(Color.WHITE, 0.60) if eclipse else col
	var drop := col * 0.25 if eclipse else col
	_burst(fx,p+n*0.3*k,n,T,4.5*k,"flash",0.35,flash_col,1.4,ladder_px(lk, w, tg))
	# Issue 4533: one authored wet card at the contact, by the gun's force and in the acid's own colour on this hull
	fx.motes(p, n, T, "chorus", clampf(1.4 * k * _mod(fx, "res://fx/layers/book.gd").size(fx), 0.9, 3.2), 0.7, 0.85, col)
	# Wet droplets carry the hit on tissue and glass. The other materials keep the local, dim puff.
	var vapour: bool = Tg == null or Tg.acid_vapour_allowed()
	if vapour:
		_vent(fx,p+n*0.4*k,n,T,5.0*k,0.65,col,0.8,n*3.0*k,0.65,1.0,w,Tg,true,false)
	for j in 8:
		var d := _outward(n, fx.rcone(n,0.9), 0.2)
		var v: Vector3 = d*fx.rng.randf_range(3.0,7.0)*k
		var life: float = fx.rng.randf_range(0.65, 1.35)
		fx.spr(p,T+j*0.015,life,drop,0.75,0.42*k,0.22*k,fx.SpriteKind.BIO_CONTACT_GLOB,v,0.35)
		_note(fx, "drop", "bio", v, n, life)
	if vapour:
		fx.later(T + 0.1, func l_bio_gas() -> void:
			_refresh_surface_contact(Tg, tg)
			var normal: Vector3 = tg["n"]
			_gas_cloud(fx, (tg["p"] as Vector3) + normal * 0.4 * k, normal, T + 0.1, k, col * 0.65,
				2, 2.4, "bio", 0.18, 20, Vector3.ZERO, Vector2(0.8, 1.55)))
		fx.later(T + 0.12, func l_bio_cool() -> void:
			_refresh_surface_contact(Tg, tg)
			var normal: Vector3 = tg["n"]
			_burst(fx, (tg["p"] as Vector3) + normal * k, normal, T + 0.12, 4.5 * k, "cool", 0.8, col, 0.5, 0.0, normal * k, 0.45))
	fx.light(p+n*2.0*k,T,0.55,[0.0, 2.6, 4.2, 5.6][clampi(w, 1, 3)],flash_col,1)
	fx.shake(T,0.1 if lk == "tendril" else 0.05,p)


static func _gauss_punch(fx, Tg, tg: Dictionary, T: float, dir: Vector3, col: Color, k: float, w: int) -> void:
	_capture_world_contact(Tg, tg)
	var p: Vector3 = tg["p"]; var n: Vector3 = tg["n"]
	var response := _impact_response(Tg)
	var tint := _impact_color(response, Tg, col.lerp(Color.WHITE, 0.25))
	var px: float = float(LADDER_PX["shell"][clampi(w, 1, 3)]) * float(tg.get("gk", 1.0)) * float(tg.get("tk", 1.0))
	_impact_flash(fx, Tg, p, n, T, k, 4.5 * k, 0.14, tint, px * BURST_PX_K, response, 0.35 * k, 4.5, tg)
	_note(fx, "flash", "shell", Vector3.ZERO, n, 0.14, px)
	var faction: String = Tg.faction if Tg != null else "metal"
	var fan := impact_fan(n, dir, false, fx.reduce_motion)
	var fan_axis: Vector3 = fan["axis"]
	var fan_drift: Vector3 = (fan["drift"] as Vector3) * k * fx.unit
	if response.debris != "drop":
		if SUBSTANCE.of(faction)["kinetic_core"]:
			_kinetic_core(fx, Tg, p, n, fan_axis, T, k, 1.15 if w >= 3 else 0.9, "shell", tint, tg.has("surface_frame"))
		_throw_sparks(fx, p, n, fan_axis, T, k, _spark_faction(Tg), 12, 20.0 * float(fan["speed_k"]), 0.6 * float(fan["spread_k"]),
			"shell", float(fan["width_k"]), fan_drift, float(fan["min_up"]))
	else:
		_wet_motes(fx, p, n, fan_axis, T, 2.9 * k * float(fan["width_k"]), faction, fan_drift, float(fan["min_up"]))
	if _surface_hull_present(Tg):
		if not response.fire_body:
			_throw_debris(fx, p, n, fan_axis, T, k, 3, 8.0, 0.16, 0.0, "shell", Tg.faction, false, Tg, tg.get("surface_frame"),
				WW.Severity.SOLID, {}, fan)
			_impact_gas(fx, p, n, T, k, Color.BLACK, 1, 1.5, "shell", 0.26, response)
		var frame: Transform3D = tg.get("surface_frame", Transform3D.IDENTITY)
		var lp: Vector3 = tg.get("lp", frame.affine_inverse() * p)
		var ld := (frame.basis.inverse() * dir).normalized()
		var far: Dictionary = Tg.hull.ray(lp + ld * (Tg.hull.L + Tg.hull.W) * 2.0, -ld)
		if not far.is_empty():
			var exit := {"lp": far.p, "ln": far.n, "surface_frame": frame}
			tg["exit"] = exit
			var at := T + 0.04
			fx.later(at, func l_gauss_exit() -> void:
				_refresh_surface_contact(Tg, exit)
				var xp: Vector3 = exit["p"]
				var xn: Vector3 = exit["n"]
				if response.get("hot_plate", false):
					_vent(fx, xp + xn * 0.3 * k, xn, at, 5.5*k*GAUSS_EXIT_REACH_K, 0.42, tint, 1.2,
						dir*6.0*k*GAUSS_EXIT_REACH_K, 0.7, 1.0, w, Tg, true)
				if response.debris != "drop":
					_throw_sparks(fx, xp, xn, (dir + xn).normalized(), at, k,
						_spark_faction(Tg), 10, 22.0 * GAUSS_EXIT_REACH_K, 0.4, "shell")
				_throw_debris(fx, xp, xn, dir, at, k, 3, 10.0 * GAUSS_EXIT_REACH_K, 0.2, 0.6,
					"shell", Tg.faction, false, Tg, exit["surface_frame"])
				_impact_embers(fx, xp, xn, at, k, 4, "shell", response, Tg))
			fx.later(T + 0.08, func l_gauss_exit_gas() -> void:
				_refresh_surface_contact(Tg, exit)
				_impact_gas(fx, exit["p"], exit["n"], T + 0.08, k, Color(0.40, 0.39, 0.38), 1, 2.0,
					"shell", 0.26, response, Vector3.ZERO, Tg, exit["surface_frame"]))
	_heat_spot(fx, p + n * 0.15 * k, T, k, 0.8, "shell", 6.0, 2.0, Tg, tg.get("surface_frame"))
	_molten_light(fx, fx.light(p+n*2.0*k,T,0.22,HULL_LIGHT,tint,0,0.0,false,false,weapon_light_specular("gauss", w >= 3)), Tg, w)
	fx.shake(T,0.2 if w>=3 else 0.12,p)   # issue 4032: its hit-stop and punch are the heavy penetration's (_impact_at)


# The impact primitive samples the existing baked fire and flow. Its heat map rejects the cold outer lobes, so smoke
# can be a short directional plume instead of three opaque balls. No extra screen pass or new texture is involved.
static func hull_impact_material(fx, rel: String) -> ShaderMaterial:
	# Issue 1237 (Neon F7.2): the shader text is put together once per fx node, not with five replaces on every hit.
	if fx.dstate.has("hull_impact_code"):
		return _molten(fx, DEATH.route_material(fx, fx.dstate["hull_impact_code"], rel, true, 0))
	var code: String = SH.patch(SH.DEATH_FLIPBOOK, "uniform float smoke_tone = 1.0;", """uniform float smoke_tone = 1.0;
uniform float impact_body = 0.0;
uniform float impact_tinted = 0.0;
uniform float impact_clean = 0.0;
uniform float impact_prism = 0.0;
uniform bool impact_star = false;
uniform bool impact_tight = false;
uniform vec3 impact_tint = vec3(1.0);
uniform vec3 impact_heart = vec3(1.0);
uniform float impact_peak = 64.0;
uniform float molten = 0.0;""")
	code = SH.patch(code, "float a = floor(frame);", """// The first hot cells unfold before the cool cells. Full white heat ends well before 0.25 s.
	float body_frame = age < 0.68 ? age * (3.5 / 0.68) : 3.5 + (age - 0.68) * (11.5 / 0.32);
	float flash_frame = mix(age, max(0.0, (age - 0.5) * 2.0), softened) * 3.5;
	frame = mix(flash_frame, body_frame, impact_body);
	float a = floor(frame);""")
	code = SH.patch(code, "max(extent * 0.1, 0.05)", "max(extent * 0.015, 0.035)")
	code = SH.patch(code, "float fade = 1.0 - smoothstep(0.70, 1.0, age);", """float luminance = dot(gas.rgb, vec3(0.2126, 0.7152, 0.0722));
	vec3 fringe = impact_tint;
	if (impact_prism > 0.0) {
		vec2 c = UV - 0.5;
		float phase = atan(c.y, c.x + 0.00001);
		vec3 bow = 0.55 + 0.45 * cos(phase + vec3(0.0, 2.0943951, 4.1887902));
		fringe = mix(fringe, bow, impact_prism * smoothstep(0.12, 0.42, length(c)) * 0.55);
	}
	vec3 coloured = mix(fringe, mix(impact_tint, impact_heart, 0.72), smoothstep(0.65, 1.0, luminance)) * luminance * power * fx_gain * 1.8;
	// Issue 4197: scale the whole colour under the hull's own peak, so a hot cell keeps its hue instead of clipping to white.
	coloured *= min(1.0, impact_peak / max(max(coloured.r, max(coloured.g, coloured.b)), 0.0001)) * soft_envelope;
	ALBEDO = mix(ALBEDO, coloured, impact_tinted);
	// Keep the hot body bright without carrying the atlas's cold, opaque smoke into the hit centre.
	vec3 body_lift = gas.rgb * power * fx_gain * 0.58 * soft_envelope;
	ALBEDO = mix(ALBEDO, max(ALBEDO, body_lift), impact_body * (1.0 - impact_tinted));
	// Issue 4352: a heavy hit's flash has a molten heart, near white in the bake's hottest cells and deeper in colour round
	// them. A turret's card is 6 units wide, a heavy battery's 7.3, a lance's 10. A tinted hit still stops at its hull's
	// own peak (issue 4197).
	float live = molten * (1.0 - softened) * (1.0 - fx_calm) * smoothstep(6.0, 8.0, extent);
	if (live > 0.0) {
		float top = max(max(ALBEDO.r, max(ALBEDO.g, ALBEDO.b)), 0.0001);
		float heart = smoothstep(0.55, 0.92, luminance) * smoothstep(0.30, 0.75, thick.b) * (1.0 - smoothstep(0.35, 0.90, age));
		vec3 melt = mix(impact_heart, vec3(1.0), 0.5) * min(top * 1.25, max(top, impact_peak));
		ALBEDO = mix(ALBEDO, mix(mix(ALBEDO, ALBEDO * ALBEDO / top, 0.45), melt, heart), live);
	}
	float fade = 1.0 - smoothstep(0.70, 1.0, age);""")
	# Keep the lit body only. Its dark ejecta is drawn separately, in the smoke pool behind the sparks.
	code = SH.patch(code, "ALPHA = gas.a * fade * soft",
		"ALPHA = gas.a * mix(smoothstep(0.035, 0.18, thick.b), smoothstep(0.12, 0.55, thick.b) * smoothstep(0.12, 0.45, luminance), impact_body) * mix(1.0, smoothstep(0.1, 0.4, luminance), impact_clean) * fade * soft * soft_envelope")
	code = SH.patch(code, "ALPHA *= mix(fac_smoke, 1.0, keep);", """
	ALPHA *= mix(fac_smoke, 1.0, keep);
	if (impact_star) {
		// Even the first flash leaves the plating visible. By the next 60 Hz frame the baked core is translucent.
		float cap = mix(0.72, 0.24, smoothstep(0.0, 1.0 / 60.0, elapsed));
		ALPHA *= min(cap, mix(1.0, 0.28, impact_body));
		ALBEDO = vec3(0.62, 0.51, 0.85) * min(dot(ALBEDO, vec3(0.2126, 0.7152, 0.0722)), 1.0);
	} else if (impact_tight) {
		ALPHA *= mix(0.66, 0.22, smoothstep(0.0, 1.0 / 60.0, elapsed));
		ALBEDO = min(ALBEDO, vec3(1.0));
	}""")
	fx.dstate["hull_impact_code"] = code
	return _molten(fx, DEATH.route_material(fx, code, rel, true, 0))


static func _molten(fx, m: ShaderMaterial) -> ShaderMaterial:
	m.set_shader_parameter("molten", 1.0 if fx.visual_pilot_c else 0.0)
	return m


# Flash and body have separate clocks. The weapon ladder sizes both, and a softened flash softens the body too.
# The resolved weapon rung includes gun and target bands. The target band also places the fire just off its hull. Both pictures use the lopsided baked seed (s0) turned at random: the round seeds (s1, s2) drew
# the "flower" of equal puffs Ryan called "too even and weird" on the deaths (issue 484), and they did the same here.
# Issue 4197 (Ryan, Order 37: "pure white" splashes on B20_11 and H9_23): the heart of a hit flash and how bright it may get,
# as [heart colour, peak while lit, peak while held]. Held is the flash the budget softened: it hangs 0.42 to 1.2 s, so it has
# to read as the hull's own wet ichor or steel vapour, not as a white card. Other hulls keep the white heart.
const HIT_HEART := {
	"chorus": [Color(0.72, 0.50, 0.16), 1.1, 0.50],
	"meridian": [Color(0.58, 0.82, 1.0), 1.9, 0.72],
	# Issue 4212: the other metal hulls get a bounded heart in their own heat too, so an energy hit stops clipping to a
	# 64.0 HDR white card. Still near white at the centre (hot), tinted toward each faction's damage glow.
	"sunward": [Color(1.0, 0.84, 0.62), 2.6, 0.85],
	"hullbreakers": [Color(1.0, 0.70, 0.46), 2.4, 0.80],
	"glasswrights": [Color(0.88, 0.94, 1.0), 2.2, 0.78],
	"eclipse": [Color(0.86, 0.76, 1.0), 2.2, 0.75],
}


static func _hit_heart(src) -> Array:
	return HIT_HEART.get(str(src.faction) if src != null else "", [Color.WHITE, 64.0, 64.0])


static func _staged_hit(fx, src, p: Vector3, T: float, torpedo: bool, ks := 1.0, n := Vector3.UP, rung := 0.0,
		tint := Color(1, 0.55, 0.15), energy := false, flash_life := 0.0, flash_lift := 0.0,
		use_contact_tint := false, hero := false, flash_light := Callable(), surface_hit := {}, star_cap := false,
		ordnance_px := 0.0) -> void:
	var response := _impact_response(src)
	var contact := tint if use_contact_tint else _impact_color(response, src, tint)
	var clean: bool = not response.get("hot_plate", false)
	var tinted := energy or clean
	var flash_only := flash_life > 0.0
	var band: String = src.hull.fx_band() if src != null else "cruiser"
	var target_scale: float = {"small": 0.8, "cruiser": 1.0, "capital": 1.2}[band]
	var tight := ordnance_px > 0.0 and not star_cap
	var flash_px: float = (float(LADDER_PX["torp"]) if torpedo else float(LADDER_PX["shell"][2])) * target_scale * ks
	flash_px = ordnance_px if ordnance_px > 0.0 else (rung if rung > 0.0 else flash_px)
	var body_px: float = flash_px * (0.72 if energy else (0.86 if torpedo else 0.94))
	var life := flash_life if flash_only else (0.16 if torpedo else (0.08 if energy else 0.12))
	if ordnance_px > 0.0:
		life = 0.10
	if response.debris == "glass":
		life = minf(life, 0.12)
	var lift_from_plate := flash_lift
	if not flash_only:
		# Issue 4183: only enough to clear the soft depth fade (layers/impact.gd LIFT). More floats the fire off the plating.
		lift_from_plate = minf(float(src.hull.L) * 0.02, 0.45 * target_scale * ks) if src != null else 0.85
	var centre := p + n * (lift_from_plate if surface_hit.is_empty() and ordnance_px <= 0.0 else 0.0)
	# Issue 4183: a caller with no booked contact still seats the hit on a live hull, so the flash and the fire ride it.
	var seat := surface_hit
	if surface_hit.is_empty() and _surface_hull_present(src):
		seat = {"p": centre, "n": n}
		_capture_world_contact(src, seat)
	var extent: float = flash_px * DEATH.STAGING_UNITS_PER_PIXEL
	var pilot_cards: bool = not surface_hit.is_empty() and surface_hit.get("pilot_cards", false)
	# A reference width per R493 unit of weight, not the old shell row's fixed floor.
	var pilot_px: float = 29.0 * float(surface_hit.get("pilot_weight", 1.0))
	var pilot_world: float = pilot_px * DEATH.STAGING_UNITS_PER_PIXEL
	# The flash callback goes first. Its one permit also sets the look of the later fire body.
	var permit := {"soft": false, "lift": false}
	var spin: float = fx.rng.randf() * TAU
	var shape := Vector2(fx.rng.randf_range(0.9, 1.25), fx.rng.randf_range(0.85, 1.1))
	var fire_delay := 0.012
	for body in [false, true]:
		if body and (flash_only or response.debris == "drop" or (not response.fire_body and not tight)):
			continue
		var rel: String = ("weapons/impact/" if torpedo else "weapons/macro/") + ("impact_" if body else "flash_")
		var at: float = T + (fire_delay if body else 0.0)
		fx.later(at, func l_staged_hit() -> void:
			var origin := centre
			var normal := n
			var anchor: Node3D
			var frame = null
			if not seat.is_empty():
				anchor = _refresh_surface_contact(src, seat)
				origin = seat["p"]
				normal = seat["n"]
				if not surface_hit.is_empty(): frame = seat["surface_frame"]
			var plate: Vector3 = origin - normal * (centre - p).length()   # the struck point, below any lift
			if not body:
				# Book bloom beyond the baked card, and keep the same permit through the tight ordnance fireball.
				var bloom_scale := BURST_PX_K if tight or pilot_cards else 1.0
				var booked_world: float = (pilot_world if pilot_cards else extent / fx.unit) / bloom_scale
				var booked_px := (pilot_px if pilot_cards else flash_px) / bloom_scale
				var booked_life := maxf(life, fire_delay + ORDNANCE_FIRE_LIFE) if tight else life
				permit.soft = not fx.flash_at(origin, T, booked_world, booked_px, booked_life, src != null and not torpedo, hero)
				permit.lift = permit.soft and fx.flash_lift
				if flash_light.is_valid():
					flash_light.call(not permit.soft)
			var soft: bool = permit.soft or fx.reduce_flashing
			var lift: bool = permit.lift
			var duration: float = (0.30 if energy else (0.65 if torpedo else 0.46)) if body else (1.2 if lift else ((0.50 if torpedo else 0.42) if soft else life))
			if not surface_hit.is_empty():
				fx.record_surface_origin(src, "hit fireball" if body else "hit flash", origin, frame)
			if tight and not body:
				var pic := PILOT.impact_blast(fx, src, origin, normal, at, extent,
					flash_px, life, soft, false, frame, anchor, false, true)
				if pic != null:
					(pic.material_override as ShaderMaterial).set_shader_parameter("metal_mote_tint", contact)
					return
			if pilot_cards and (not body or not clean and PILOT.death_key(src) == PILOT.SUNWARD):
				var share := PILOT.IMPACT_FIRE_SHARE if body else 1.0
				var pic := PILOT.impact_blast(fx, src, origin, normal, at, pilot_world * share, pilot_px * share,
					PILOT.HIT_FLAME_LIFE if body else duration, soft, body, frame, anchor)
				if pic != null: return
			if body and star_cap:
				duration = 0.14
			if body:
				if tight: duration = ORDNANCE_FIRE_LIFE
				var profile := "star" if star_cap else ("tight" if tight else ("" if LAYERS.on("core") else "staged"))
				_mod(fx, "res://fx/layers/core.gd").hit_body(fx, src, origin, normal, at, duration, body_px, soft,
					(1.0 if soft else 3.8) * (0.7 if src != null and src.faction == "meridian" else 1.0), contact, energy, flash_px, frame, profile,
					0.0, Vector3.ZERO, FLOOK.FALLBACK, "", 0.0, anchor)
				return
			var mi: MeshInstance3D = fx.picture("impact|" + rel, func() -> ShaderMaterial: return hull_impact_material(fx, rel),
				"fx_staged_body" if body else "fx_staged_flash")
			mi.set_meta("fx_picture_kind", "impact" if body else "flash")
			mi.set_meta("gas_root", plate)
			mi.extra_cull_margin = 100.0
			fx.attach_picture(mi, anchor)
			var mat := mi.material_override as ShaderMaterial
			mat.set_shader_parameter("pic_spin", spin + (0.7 if body else 0.0))
			mat.set_shader_parameter("pic_shape", shape if body else Vector2.ONE)
			mat.set_shader_parameter("born", at)
			mat.set_shader_parameter("lifetime", duration)
			mat.set_shader_parameter("extent", (body_px if body else flash_px) * DEATH.STAGING_UNITS_PER_PIXEL)
			mat.set_shader_parameter("min_pixels", body_px if body else flash_px)
			mat.set_shader_parameter("impact_body", 1.0 if body else 0.0)
			mat.set_shader_parameter("impact_tinted", 1.0 if tinted else 0.0)
			mat.set_shader_parameter("impact_clean", 1.0 if clean else 0.0)
			mat.set_shader_parameter("impact_prism", response.get("prism", 0.0))
			mat.set_shader_parameter("impact_tint", Vector3(contact.r, contact.g, contact.b))
			var heart := _hit_heart(src)
			var heart_col: Color = heart[0]
			mat.set_shader_parameter("impact_heart", Vector3(heart_col.r, heart_col.g, heart_col.b))
			mat.set_shader_parameter("impact_peak", float(heart[2] if soft else heart[1]))
			mat.set_shader_parameter("impact_star", star_cap)
			mat.set_shader_parameter("impact_tight", tight)
			# Include the bloom in the flash booking; the body stays inside that footprint.
			mat.set_shader_parameter("size_divisor", 1.0 if body else (0.98 if soft else 1.35))
			# Crop to the baked fireball, rather than stretching its three outer smoke lobes over the ship.
			mat.set_shader_parameter("atlas_rect", Vector4(0.22, 0.24, 0.56, 0.52) if body else Vector4(0.0, 0.0, 1.0, 1.0))
			var calm_power := 1.0 if body else SOFT_FLASH_POWER
			mat.set_shader_parameter("calm_intensity", calm_power)
			mat.set_shader_parameter("intensity", (FLASH_LIFT_POWER if lift and not body else calm_power) if soft else (3.8 if body else 5.2))
			mat.set_shader_parameter("soft_flash", 1.0 if soft else 0.0)
			# The fire expands out of the actual impact face. Keep its recorded root on that face.
			mi.global_position = origin
			if not body and not tight:
				var LY = LAYERS.mod("flash")
				if LY != null:
					LY.hit(fx, mi, plate, normal, origin, at, flash_px, 0.98 if soft else 1.35,
						soft, contact, surface_hit.get("ordnance_surface_hit", false), star_cap)
			fx.record_spawn(src, mi.global_position, false, frame)
			fx.later(at + duration + 0.1, fx.free_picture.bind(weakref(mi), int(mi.get_meta("pic_gen"))))
		)


# Issue 461, the torpedo row: the baked flash and the fire seen through gas (route B, flame inside its 0.70 s), then the
# matter: torn plates and slag thrown off the plate in a cone, sparks, compact soot that clears in a couple of
# seconds, embers, a wound that glows and cools over about four seconds (the crater, fx_breach, stays), and a light that
# reaches the hulls about two hexes round it for the length of the flash.
static func _big_hit(fx, Tg, tg: Dictionary, T: float, k: float, col: Color, star: bool, lk := "torp", hero_torp := false, hd := {},
		dir := Vector3.ZERO) -> void:
	var p: Vector3 = tg["p"]; var n: Vector3 = tg["n"]
	var frame = tg.get("surface_frame")
	var surface := frame is Transform3D
	var response := _impact_response(Tg)
	var tint := _impact_color(response, Tg, col)
	var gk: float = float(tg.get("gk", 1.0))
	var rk: float = 0.65 if lk == "rockets" else 1.0
	var m: float = gk * rk
	var impact_layer = LAYERS.mod("impact")
	var layered := impact_layer != null and ORDNANCE_RUNGS.has(lk)
	var star_cap := star and layered
	var in_dir: Vector3 = tg.get("arrival_dir", dir)
	if in_dir.length_squared() <= 1e-6:
		in_dir = dir
	var fan := impact_fan(n, in_dir, false, fx.reduce_motion)
	var fan_axis: Vector3 = fan["axis"]
	var fan_drift: Vector3 = (fan["drift"] as Vector3) * k * fx.unit
	var blast_px := 0.0
	if layered:
		var weight: float = load("res://fx/layers/book.gd").size(fx, hd)
		var width := 29.0 * weight * sqrt(gk)
		if Tg != null: width = minf(width, float(Tg.hull.L) * 0.24 / DEATH.STAGING_UNITS_PER_PIXEL)
		blast_px = width * float(ORDNANCE_RUNGS[lk])
	var light := func(booked: bool) -> void:
		var peak: float = ORDNANCE_LIGHT.hull * ORDNANCE_RUNGS[lk] if layered else HULL_LIGHT
		var reach := TORP_LIGHT_REACH * m * (0.45 if star_cap else 1.0)
		if layered and lk == "rockets":
			reach = minf(reach, ORDNANCE_LIGHT.short_reach)
		_molten_light(fx, fx.light(p if surface or layered else p + n * 0.9 * k, T, ORDNANCE_LIGHT.hit_life if layered else 0.42,
			peak, tint, 0, reach, booked, false, weapon_light_specular(lk, not star_cap), star_cap), Tg)
	_staged_hit(fx, Tg, p, T, true, m, n, 0.0, tint, star, 0.0, 0.0, false, hero_torp, light if hero_torp else Callable(),
		tg if surface else {}, star_cap, blast_px)
	_note(fx, "flash", "torp", Vector3.ZERO, n, 0.10 if layered else 0.16, blast_px if layered else ladder_px(lk, 3, tg))
	if response.debris != "drop":
		_throw_sparks(fx, p if surface else p + n * 0.2 * k, n, fan_axis, T, k, _spark_faction(Tg), int(round(28.0 * m)),
			38.0 * float(fan["speed_k"]), 0.75 * float(fan["spread_k"]), "torp", float(fan["width_k"]), fan_drift, float(fan["min_up"]))
	else:
		_wet_motes(fx, p, n, fan_axis, T, 2.9 * k * m * float(fan["width_k"]), _spark_faction(Tg), fan_drift, float(fan["min_up"]))
	_throw_debris(fx, p, n, fan_axis, T, k, int(round(9.0 * m)), 18.0, 0.28, 0.9, "torp",
		Tg.faction if Tg != null else "metal", false, Tg, frame, WW.Severity.SOLID, {}, fan)
	if not star:
		if not bool(tg.get("_combat_breach_drawn", false)):
			if COMBAT_VFX.breach_plume(fx, Tg, p, n, T + 0.04, k * m, response, surface):
				tg["_combat_breach_drawn"] = true
		_impact_embers(fx, p if surface else p + n * 0.2 * k, n, T + 0.1, k, int(round(10.0 * m)), "torp", response, Tg, METAL_EMBER, fan_axis)
	if star and response.debris != "drop":
		# The little sun breaks into glinting glass and light after the core flash.
		if impact_layer == null or not impact_layer.star_fracture(fx, Tg, p, fan_axis, T, tint, hd, fan_drift * 0.45):
			for j in _amount(fx, 8):
				var ray := _outward(n, fx.rcone(fan_axis, 1.0 * float(fan["spread_k"])), float(fan["min_up"]))
				fx.spr(p + n * 0.3 * k, T + 0.04 + j * 0.014, 0.55, tint, 2.6, 0.78 * k, 0.24 * k,
					16, ray * fx.rng.randf_range(16.0, 30.0) * float(fan["speed_k"]) * k, 0.75, 0.0, 0.0, 15.0)
			fx.spr(p + n * 0.4 * k, T + 0.12, 0.50, tint, 1.6, 1.8 * k, 0.5 * k, 13, Vector3.ZERO, 0.0, 0.0, 0.0, 23.0)
	if layered:
		impact_layer.ordnance_smoke(fx, load("res://fx/fx_weapons.gd"), Tg, tg, T + 0.08, k * m, response, star, in_dir)
	elif not star:
		var gas_tint := FLOOK.scorch(str(response.get("faction", FLOOK.FALLBACK)))
		fx.later(T + 0.08, func l_ordnance_gas() -> void:
			_refresh_surface_contact(Tg, tg)
			var normal: Vector3 = tg["n"]
			var gfan := impact_fan(normal, tg.get("arrival_dir", in_dir), false, fx.reduce_motion)
			_impact_gas(fx, (tg["p"] as Vector3) + normal * 0.3 * k, normal, T + 0.08, k,
				gas_tint, 3, 4.5 * m, "torp", 0.30, response, gfan["axis"]))
	if not star:
		_heat_spot(fx, p if surface else p + n * 0.3 * k, T + 0.1, k, 1.6 * m, "torp", 12.0 * m, 1.8, Tg, frame)
	if not fx.reduce_motion:
		fx.dst(p, T, 0.18, k, HIT_DISTORT_REACH * k, 0, 0.10 if layered else 0.28)
	if not hero_torp:
		light.call(false)
	_ordnance_feel(fx, lk, T, p, dir, hd)


# Issue 4556: the clock and the camera under a torpedo, a rocket or a ram, on plating and on living hull alike. fx.shake has
# no direction of its own, only a place, so a ram's line is told by a second jolt further along it. A ship caught in the
# shockwave is struck like any other heavy hit: only the ram itself takes the ram's row.
static func _ordnance_feel(fx, lk: String, T: float, p: Vector3, dir: Vector3, hd: Dictionary) -> void:
	var ram := lk == "ram" and _special_source(hd) != "ram_splash"
	var feel: Array = HIT_FEEL["ram" if ram else "ordnance"]
	fx.shake(T, feel[3], p)
	_hit_stop(fx, T, feel[1 if _truthy(hd.get("crit")) else 0])
	fx.punch(T, feel[2], p)
	if ram:
		fx.shake(T + RAM_FOLLOW[0], RAM_FOLLOW[1], p + dir * RAM_FOLLOW[2] * fx.unit)


static func _crit(fx, Tg, tg: Dictionary, T: float, k: float, col: Color, w := 2, with_sparks := true, ordnance_light := false) -> void:
	var p: Vector3 = tg["p"]; var n: Vector3 = tg["n"]
	var response := _impact_response(Tg)
	# This extra beat belongs to the opened target, not the incoming round. Non-metal crits only use the clean,
	# tinted contact pass, never the raw orange bake, the warm glass ricochet tint, or the heated metal vent.
	# Chorus uses the wet contact's muted ichor, not its legacy wound glow.
	var glow: Color = response.get("tint", Tg.fac.damage_glow if Tg != null else col)
	var ordnance: bool = tg.get("ordnance_surface_hit", false)
	var frame = tg.get("surface_frame")
	var surface := frame is Transform3D
	if surface:
		if not ordnance:
			_staged_hit(fx, Tg, p, T, false, k, n, 40.0, glow, false, 0.25, 0.0, true, false, Callable(), tg)
			_impact_gas(fx, p, n, T + 0.05, k, glow, 1, 2.1, "shell", 0.28, response, Vector3.ZERO, Tg, frame)
	elif response.get("hot_plate", false):
		_impact_flash(fx, Tg, p, n, T, k, 6.0 * k, 0.25, glow, 40.0, response, 0.5 * k)
		_impact_gas(fx, p + n * 0.1 * k, n, T + 0.05, k, glow, 1, 2.1, "shell", 0.28, response)
	else:
		_staged_hit(fx, Tg, p, T, false, k, n, 40.0 / BURST_PX_K, glow, true, 0.25, 0.5 * k, true)
		if response.debris == "drop":
			_impact_gas(fx, p + n * k, n, T + 0.05, k, Color.BLACK, 2, 2.4, "shell", 0.3, response)
	if not ordnance and not bool(tg.get("_combat_breach_drawn", false)):
		if COMBAT_VFX.breach_plume(fx, Tg, p, n, T + 0.03, k * 0.9, response, surface):
			tg["_combat_breach_drawn"] = true
	if not surface:
		load("res://fx/layers/flash.gd").contact_pop(fx, p + n * 0.75 * k, n, T + 0.04, 0.34, glow,
			2.1, 2.0 * k, 25.0, Tg, false, n * 2.0 * k)
	if with_sparks and response.debris != "drop":
		_throw_sparks(fx, p, n, n, T, k * 1.2, _spark_faction(Tg), 10, 18.0, 0.8, "shell")
	_throw_debris(fx, p, n, n, T, k, 3, 8.0, 0.2, 0.8, "shell", Tg.faction if Tg != null else "metal", false, Tg, frame)
	fx.light(p if ordnance else p + n * 2.0 * k, T, 0.30, ORDNANCE_LIGHT.crit if ordnance or ordnance_light else 7.5,
		glow, 0, 0.0, false, false, fx.LIGHT_SPEC_BLAST)
	fx.shake(T,CRIT_SHAKE,p); _hit_stop(fx, T, 2); fx.punch(T,0.006,p)


const TURRET_LIGHT_KICK := 0.14   # a turreted gun outside SHOOTER_RECOIL: its barrel stroke (heavy guns 0.30 to 0.42)


static func _miss_fade(fx, lk: String, Tg, tg: Dictionary, from: Vector3, fire_at: float, T: float, col: Color, dir: Vector3, k: float) -> float:
	var exit: Vector3 = tg["p"]
	if family_of(lk) == "lance":
		if lk != "needle" and not tg.has("carried"):
			fx.rng.randf()   # retired free-standing exit flare, separate from the live beam tip
		return T
	if lk == "ram":
		return T
	var flight := maxf(T - fire_at, 0.001)
	if tg.has("pass"):
		var point: Vector3 = tg["pass"]
		var pass_at := lerpf(fire_at, T, from.distance_to(point) / maxf(from.distance_to(exit), 0.001))
		fx.shot_pass_by(pass_at, point)
		if Tg != null and Tg.shielded:
			fx.later(pass_at, func l_graze() -> void: _shield_graze(fx, Tg, from, dir, fx.now, k))
	var carried := MISS.finish(fx, load("res://fx/fx_weapons.gd"), lk, Tg, tg, T, col, dir, k)   # issue 3123
	if carried >= 0.0:
		return carried
	# Gauss has its own cooling wake. Guided rounds and craft leave persistent exhaust, and flak bursts in the air.
	# The Acid Thorn draws its own built body flying on past (fx_acid_thorn.gd), so no streak over it (Artoo on PR 1904).
	if lk in ["gauss", "torp", "star", "rockets", "guns", "bombs", "sporeb", "tendril"] or family_of(lk) == "flak":
		return T
	var speed := from.distance_to(exit) / flight
	var life := clampf(14.0 * k / maxf(speed, 1.0), 0.08, 0.18)
	if lk == "plasma_cannon":
		fx.spr(exit, T, life, col, 1.6, 1.4 * k, 0.2 * k, 18, dir * speed, 0.0, 0.0, 0.0, 13.0)
		return T + life
	# a world-length streak (Neon on PR 1699: the length was divided by the speed, so every miss drew the same pixel-floor
	# stub) in the firing weapon's own streak kind (4 for the laser family, 0 for shells and bolts)
	var skind := 4 if lk in ["las", "prism"] else 0
	fx.flight_streak(exit, T, life, col.lerp(Color.WHITE, 0.25), 5.0, 4.0 * k,
		0.32 * k, skind, dir * speed, 0.0, 0.0, 3.0, 19.0)
	return T + life


static func _shield_graze(fx, Tg, from: Vector3, dir: Vector3, at: float, k: float) -> void:
	# Issue 4283: _last_sh only follows the rules view, so a shield that broke in this volley reads empty from its fraction.
	if Tg.dead or Tg.gone or Tg._shield_mat == null or Tg._last_sh == 0.0 or Tg._shield_fraction == 0.0:
		return
	var centre: Vector3 = Tg.to_world(Tg.hull.shield_centre())
	var along := (centre - from).dot(dir)
	if along <= 0.0:
		return
	var closest := from + dir * along
	var outward := (closest - centre).normalized()
	if outward == Vector3.ZERO:
		return
	var radii: Vector3 = Tg.hull.shield_radii()
	var rim: Dictionary = Tg.shield_point(centre + outward * radii.length() * 2.0)
	_refresh_surface_contact(Tg, rim)
	var p: Vector3 = rim["p"]
	if closest.distance_to(p) <= maxf(0.35, minf(radii.y, radii.z) * 0.25):
		# A close miss only catches the edge. One small authored Blender glint/arc, with no shield reaction.
		var kind := "lw_impact_glints" if Tg.faction == "glasswrights" else "lw_shield_arc_gauss"
		load("res://fx/layers/shield.gd").draw_emissive(fx, kind, p, dir, at, 1.1 * k, 0.22,
			_shield_contact_color(Tg), 1.5, dir * 1.5, 0.85, 1.0, 4.0, Tg)


# ---------------------------------------------------------------- carriers

const LAUNCH_LEAD := 0.3    # seconds from the order to the first craft leaving the bay
const LAUNCH_GAP := 0.25    # seconds between two craft
const LAUNCH_SPEED := 60.0  # the craft's run from the bay to the wing's hex


# Issue 4283: the craft the wing really flies (three, or a Chorus swarm's six), so the bay sends out what arrives. With no
# wing on screen the bay still sends six.
static func _wing_craft(S) -> int:
	var flock = S.root.get("hull") if S != null else null
	var craft = flock.get("craft") if is_instance_valid(flock) else null
	return craft.size() if craft is Array and not craft.is_empty() else 6


# The carrier's "launch_run" meta says what the battle needs to time the wing by: "p" the bay's mouth, "leave" and "arrive"
# the first craft's times on the effect clock. Empty when nothing left a bay. The carrier may move before that craft
# leaves, so its departure writes the real "p" and "arrive" into the same Dictionary; hold it, never copy from it.
static func launch(fx, cid: String, sid: String) -> void:
	var C = fx.ship(cid)
	if C == null:
		return
	C.set_meta("launch_run", {})
	var S = fx.ship(sid)
	var T: float = fx.now
	# issue 370: craft leave from a hangar mouth (hp_bay), else from the plating facing up and toward the wing, and fly
	# to the wing's core; a hull with neither has nothing to launch from on screen (logged and counted)
	var toward: Vector3 = C.xf().affine_inverse() * (S.to_world(S.hull.core) if S != null else C.to_world(C.hull.core + Vector3(20, 0, 0)))
	var bay: Dictionary = C.hull.bay(int(C.get_meta("launches", 0)), toward)
	C.set_meta("launches", int(C.get_meta("launches", 0)) + 1)
	if bay.is_empty():
		return
	# issue 1543: the mouth's flesh door eases open before the first craft leaves (T + 0.3), holds while they all leave, and
	# shuts once the last is clear of the lip
	var craft := _wing_craft(S)
	if bay.has("bay"):
		C.hull.door_cycle(int(bay["bay"]), T, T + LAUNCH_LEAD + (craft - 1) * LAUNCH_GAP + 0.35)
	var mouth := {"lp": bay["p"], "ln": bay["n"]}
	_set_surface_contact_frame(mouth, _contact_frame(C))
	var from: Vector3 = mouth["p"]
	var k: float = C.scale_k()
	var to: Vector3 = S.to_world(S.hull.core) if S != null else from + C.dir_world(Vector3.RIGHT) * 20.0
	SPECIAL.bay(fx, C, from, mouth["n"], (to - from).normalized(), T, mouth)
	var kind: String = str(S.root.get("squad_kind")) if S != null and S.root.get("squad_kind") != null else CRAFT.DEFAULT_KIND.get(C.faction, "fighter")
	var flight := from.distance_to(to) / LAUNCH_SPEED
	var first := {"p": from, "leave": T + LAUNCH_LEAD, "arrive": T + LAUNCH_LEAD + flight}
	C.set_meta("launch_run", first)
	for i in craft:
		var t0 := T + LAUNCH_LEAD + i * LAUNCH_GAP
		# Prepare the hidden model now. Its pose and flight are set before its first visible frame.
		var run := _craft_run(fx, C.faction, kind, from, to, t0, flight, HT.craft_length())
		var run_gen: int = int(run["gen"])
		fx.later(t0, func l_bay_departure() -> void:
			if fx.closed or int(run.get("gen", -1)) != run_gen:
				return
			_refresh_surface_contact(C, mouth)
			var frame: Transform3D = mouth["surface_frame"]
			var start: Vector3 = mouth["p"]
			var end: Vector3 = S.to_world(S.hull.core) if _surface_hull_present(S) else start + frame.basis.x.normalized() * 20.0
			var d := end - start
			var axis: Vector3 = d.normalized() if not d.is_zero_approx() else mouth["n"]
			var life := maxf(d.length() / LAUNCH_SPEED, 0.05)
			# Wing spacing develops after clearing the lip. Every craft actually leaves through the opening.
			var off := frame.basis * Vector3(0, (i % 2) * 0.3, (i % 3 - 1) * 0.65)
			run["a"] = start
			run["b"] = end + off
			run["life"] = life
			if i == 0:
				first["p"] = start
				first["arrive"] = t0 + life
			SPECIAL.bay_ignite(fx, C.faction, start, axis, t0, k))


# ---------------------------------------------------------------- Issue 3130: 3D Weapon Fire W2 meshes, volumetric beam tubes & muzzle petals

const W2_ROUNDS_DIR := "res://fx/munition_bodies/rounds/"
const W2_BEAM_TUBE_FILE := "w2_beam_tube.glb"
const W2_MUZZLE_PETALS_FILE := "w2_muzzle_petals.glb"
const W2_ROUND_FILES := [
	"sunward_shell.glb",
	"slug_round.glb",
	"ashfall_shard.glb",
	"chorus_glob.glb",
	"ithar_prism_dart.glb",
	"eclipse_slug.glb",
	"plasma_orb.glb",
]
const W2_POOL_CAP := 32


static func w2_round_file(lk: String, faction: String) -> String:
	# Light weapons (las, auto) stay in W2's crisp high-velocity layered streak style for weapon size/type variety.
	match lk:
		"macro":
			if faction == "sunward":
				return "sunward_shell.glb"
			if faction == "eclipse":
				return "eclipse_slug.glb"
			return "slug_round.glb"
		"gauss":
			return "eclipse_slug.glb" if faction == "eclipse" else "slug_round.glb"
		"junk", "scatter":
			return "ashfall_shard.glb"
		"spine":
			return "chorus_glob.glb"
		"prism":
			return "ithar_prism_dart.glb"
		"plasma", "plasma_cannon":
			return "plasma_orb.glb"
	return ""


static func _w2_basis(dir: Vector3, roll := 0.0) -> Basis:
	var x := dir.normalized() if dir.length_squared() > 1e-6 else Vector3.RIGHT
	var ref := Vector3.UP if absf(x.y) < 0.94 else Vector3.FORWARD
	var z := x.cross(ref).normalized()
	var y := z.cross(x).normalized()
	var b := Basis(x, y, z)
	if not is_zero_approx(roll):
		b = b * Basis(Vector3.RIGHT, roll)
	return b


static func _load_w2_glb(fx, filename: String) -> PackedScene:
	var cache: Dictionary = fx.dstate.get_or_add("w2_glbs", {})
	if not cache.has(filename):
		var path := W2_ROUNDS_DIR + filename
		cache[filename] = ResourceLoader.load(path) if ResourceLoader.exists(path) else null
	return cache[filename] as PackedScene


static func _w2_glb_mesh(fx, filename: String) -> Mesh:
	var meshes: Dictionary = fx.dstate.get_or_add("w2_meshes", {})
	if not meshes.has(filename):
		var scene := _load_w2_glb(fx, filename)
		var found: Mesh = null
		if scene != null:
			var inst := scene.instantiate()
			found = _find_first_mesh(inst)
			inst.free()
		meshes[filename] = found
	return meshes[filename] as Mesh


static func _find_first_mesh(node: Node) -> Mesh:
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		return (node as MeshInstance3D).mesh
	for child in node.get_children():
		var m := _find_first_mesh(child)
		if m != null:
			return m
	return null


static func w2_beam_tube_shader_code() -> String:
	# Issue 4337 (Pilot A): 3-tier HDR beam ladder under AgX (~8-12 white-hot core, ~2-3 colored body, ~1-2 soft halo).
	# Multipliers act directly on main's exact layer weights so fx_calm = 1.0 stays strictly <= main's baseline even mid-beam.
	# Shared with build_assets.collect_production_shaders() so the 202-shader bank hits with zero misses.
	var code: String = SH.patch(SH.W2_BEAM_TUBE, "uniform float power = 1.6;",
		"uniform float power = 1.6;\nuniform float core_hdr = 10.0;\nuniform float body_hdr = 2.5;\nuniform float halo_hdr = 1.5;")
	code = SH.patch(code,
		"\t\tcolour = sheath_tint * cover + accent * (rim * conv * 0.38 + spark * is_ion * 0.45 * edge_soft);",
		"\t\tfloat h_gain = min(halo_hdr, mix(2.4, 0.90, fx_calm));\n\t\tcolour = sheath_tint * cover + accent * (rim * conv * 0.38 + spark * is_ion * 0.45 * edge_soft) * h_gain;")
	code = SH.patch(code,
		"\t\tcolour = accent * (helix * 0.72 + arc_boost * 0.95) + hot * (helix * 0.32);",
		"\t\tfloat b_gain = min(body_hdr, mix(3.6, 0.90, fx_calm));\n\t\tcolour = (accent * (helix * 0.72 + arc_boost * 0.95) + hot * (helix * 0.32)) * b_gain;")
	code = SH.patch(code,
		"\t\tcolour = (hot * (core_mask * 1.05 * pulse) + accent * (core_mask * 0.30)) * cyl;",
		"\t\tfloat c_gain = min(core_hdr, mix(14.0, 0.92, fx_calm));\n\t\tvec3 core_hot = mix(hot, mix(tint, vec3(1.0, 0.99, 0.96), mix(0.68, 0.48, is_eclipse)), 1.0 - fx_calm);\n\t\tcolour = (core_hot * (core_mask * 1.05 * pulse) + accent * (core_mask * 0.30)) * cyl * c_gain;")
	return code


static func _w2_beam_tube_code(fx) -> String:
	var code: String = fx.dstate.get("w2_beam_tube_code", "")
	if code.is_empty():
		code = w2_beam_tube_shader_code()   # through a local, so authored_fx_lint can follow it to the baked flow map
		fx.dstate["w2_beam_tube_code"] = code
	return code


static func _w2_beam_tube_mat(fx) -> ShaderMaterial:
	var m: ShaderMaterial = fx.mat(_w2_beam_tube_code(fx), 1, "", "w2 beam tube")
	m.set_shader_parameter("w2_flow", load("res://fx/textures/w2_weapon_flow.png"))
	return m


static func _w2_muzzle_petals_mat(fx) -> ShaderMaterial:
	var m: ShaderMaterial = fx.mat(SH.W2_MUZZLE_PETALS, 1, "", "w2 muzzle petals")
	m.set_shader_parameter("w2_flow", load("res://fx/textures/w2_weapon_flow.png"))
	return m


static func _w2_beam_style(kind: int) -> float:
	if kind == SH.RIB_ION:
		return 1.0
	if kind == SH.RIB_PULSAR:
		return 2.0
	if kind == SH.RIB_NEEDLE:
		return 3.0
	if kind in [SH.RIB_NULL_LANCE, RIB_ECLIPSE_ARC]:
		return 4.0
	return 0.0


static func beam_sheath_diameter(w0: float, _kind: int, unit: float, shooter = null, muzzle_r := 0.0) -> float:
	return minf(maxf(w0, 0.16 * unit), _aperture_limit(shooter, muzzle_r))


static func _aperture_limit(shooter, muzzle_r: float) -> float:
	# Barrel-proportional outer sheath diameter: strictly bounded by both hull beam (<= 0.32 * W)
	# and authored cannon bore aperture (<= 2.35 * muzzle_r) so beams stay sharp and proportional at cam 26.
	var d := INF
	if shooter != null and shooter.get("hull") != null:
		var ship_beam := maxf(float(shooter.hull.W), 0.1)
		d = minf(d, ship_beam * 0.32)
	if muzzle_r > 0.0:
		d = minf(d, muzzle_r * 2.35)
	return d


static func _spawn_w2_beam_tube(fx, beam: Dictionary, t: float, life: float, col: Color,
		power: float, rad: float, taper: float, kind: int, muzzle_r: float, always := false) -> bool:
	var from: Vector3 = beam["from"]
	# always: the tube is the whole beam (the Doom), so no quality, layer split or thinning may drop it
	if not always and (fx.quality == "low" or not LAYERS.on("body")):
		return false
	var director = fx.get("director")
	if not always and director != null and not director.keep("flipbook", from):
		return false
	var tube_mesh := _w2_glb_mesh(fx, W2_BEAM_TUBE_FILE)
	if tube_mesh == null:
		if always and not fx.dstate.has("w2_tube_missing"):
			fx.dstate["w2_tube_missing"] = true
			push_warning("w2 beam tube mesh missing: " + W2_BEAM_TUBE_FILE)
		return false
	var pool: Array = fx.dstate.get_or_add("w2_beam_pool", [])
	var mi: MeshInstance3D = null
	while not pool.is_empty():
		var cand = pool.pop_back()
		if is_instance_valid(cand) and not cand.is_queued_for_deletion():
			mi = cand as MeshInstance3D
			break
	if mi == null:
		mi = MeshInstance3D.new()
		mi.name = "fx_w2_beam_tube"
		mi.mesh = tube_mesh
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.material_override = _w2_beam_tube_mat(fx)
		fx.add_child(mi)
	var dir: Vector3 = beam["dir"]
	var length: float = beam["length"]
	var style := _w2_beam_style(kind)
	var sheath := Color(col.r * 0.14, col.g * 0.10, col.b * 0.16)
	if kind in [SH.RIB_NULL_LANCE, RIB_ECLIPSE_ARC]:
		sheath = fx.faction_info("eclipse")["weapon_sheath"]
	var seed_val := float(posmod(hash(Vector4(from.x, from.y, from.z, t)), 4096)) / 4096.0
	var mat := mi.material_override as ShaderMaterial
	var ladder := beam_hdr_ladder(kind, fx.reduce_flashing)
	var tube_power := clampf(power * 0.62, 0.85, 1.30)
	mat.set_shader_parameter("tint", Vector3(col.r, col.g, col.b))
	mat.set_shader_parameter("sheath_tint", Vector3(sheath.r, sheath.g, sheath.b))
	mat.set_shader_parameter("born", t)
	mat.set_shader_parameter("lifetime", life)
	mat.set_shader_parameter("style", style)
	mat.set_shader_parameter("beam_len", length)
	mat.set_shader_parameter("taper_end", taper)
	mat.set_shader_parameter("seed", seed_val)
	mat.set_shader_parameter("power", tube_power)
	mat.set_shader_parameter("core_hdr", float(ladder["core"]))
	mat.set_shader_parameter("body_hdr", float(ladder["body"]))
	mat.set_shader_parameter("halo_hdr", float(ladder["halo"]))
	mi.global_transform = Transform3D(_w2_basis(dir).scaled_local(Vector3(length, rad, rad)), from)
	mi.extra_cull_margin = length * 0.5 + rad * 4.0
	mi.visible = true
	mi.set_meta("w2_beam_kind", kind)
	mi.set_meta("w2_sheath_diameter", rad)
	mi.set_meta("w2_muzzle_r", muzzle_r)
	var beams: Array = fx.dstate.get_or_add("w2_beams", [])
	beams.append({"mi": mi, "from": from, "sent_len": length, "pose": beam, "contact": beam["contact"], "rad": rad,
		"sheath_diameter": rad, "muzzle_r": muzzle_r, "t1": t + life + 0.05})
	return true


static func _update_w2_beams(fx) -> void:
	var beams: Array = fx.dstate.get("w2_beams", [])
	if beams.is_empty():
		return
	var kept := 0
	var pool: Array = fx.dstate.get_or_add("w2_beam_pool", [])
	for entry in beams:
		var mi = entry["mi"]
		if not is_instance_valid(mi):
			continue
		if fx.now >= float(entry["t1"]):
			(mi as MeshInstance3D).visible = false
			if pool.size() < W2_POOL_CAP:
				pool.append(mi)
			else:
				mi.queue_free()
			continue
		var pose: Dictionary = entry["pose"]
		var length: float = pose["length"]
		var rad: float = entry["rad"]
		entry["from"] = pose["from"]
		mi.global_transform = Transform3D(_w2_basis(pose["dir"]).scaled_local(Vector3(length, rad, rad)), pose["from"])
		if length != float(entry["sent_len"]):
			entry["sent_len"] = length
			mi.material_override.set_shader_parameter("beam_len", length)
		beams[kept] = entry
		kept += 1
	beams.resize(kept)


static func spawn_w2_muzzle_petals(fx, p: Vector3, dir: Vector3, t: float, col: Color, size: float,
		life: float, heavy := false, beam := {}) -> void:
	if fx.quality == "low" or fx.reduce_flashing:
		return
	var director = fx.get("director")
	if director != null and not director.keep("flipbook", p):
		return
	var petal_mesh := _w2_glb_mesh(fx, W2_MUZZLE_PETALS_FILE)
	if petal_mesh == null:
		return
	var seed_val := float(posmod(hash(Vector4(p.x, p.y, p.z, t)), 4096)) / 4096.0
	var offset := 0.0 if beam.is_empty() else (p - Vector3(beam["from"])).dot(dir)
	fx.later_soft(t, func l_w2_petals() -> void:
		if fx.now >= t + life:
			return
		var pool: Array = fx.dstate.get_or_add("w2_petal_pool", [])
		var mi: MeshInstance3D = null
		while not pool.is_empty():
			var cand = pool.pop_back()
			if is_instance_valid(cand) and not cand.is_queued_for_deletion():
				mi = cand as MeshInstance3D
				break
		if mi == null:
			mi = MeshInstance3D.new()
			mi.name = "fx_w2_muzzle_petals"
			mi.mesh = petal_mesh
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mi.material_override = _w2_muzzle_petals_mat(fx)
			fx.add_child(mi)
		var sc: float = clampf(maxf(size, 0.30) * fx.unit * (0.92 if heavy else 0.72), 0.28 * fx.unit, 1.45 * fx.unit)
		var mat := mi.material_override as ShaderMaterial
		mat.set_shader_parameter("tint", Vector3(col.r, col.g, col.b))
		mat.set_shader_parameter("born", t)
		mat.set_shader_parameter("lifetime", life)
		mat.set_shader_parameter("seed", seed_val)
		mat.set_shader_parameter("power", 1.85 if heavy else 1.35)
		mi.global_transform = Transform3D(_w2_basis(dir, seed_val * TAU).scaled_local(Vector3.ONE * sc), p)
		mi.extra_cull_margin = sc * 3.0
		mi.visible = true
		var petals: Array = fx.dstate.get_or_add("w2_petals", [])
		petals.append({"mi": mi, "t1": t + life + 0.05, "pose": beam, "offset": offset, "roll": seed_val * TAU, "scale": sc})
	)


static func _update_w2_petals(fx) -> void:
	var petals: Array = fx.dstate.get("w2_petals", [])
	if petals.is_empty():
		return
	var kept := 0
	var pool: Array = fx.dstate.get_or_add("w2_petal_pool", [])
	for entry in petals:
		var mi = entry["mi"]
		if not is_instance_valid(mi):
			continue
		if fx.now >= float(entry["t1"]):
			(mi as MeshInstance3D).visible = false
			if pool.size() < W2_POOL_CAP:
				pool.append(mi)
			else:
				mi.queue_free()
			continue
		var pose: Dictionary = entry["pose"]
		if not pose.is_empty():
			var axis: Vector3 = pose["dir"]
			mi.global_transform = Transform3D(_w2_basis(axis, entry["roll"]).scaled_local(Vector3.ONE * float(entry["scale"])),
				pose["from"] + axis * float(entry["offset"]))
		petals[kept] = entry
		kept += 1
	petals.resize(kept)


static func _spawn_w2_round(fx, lk: String, faction: String, from: Vector3, vel: Vector3, t0: float,
		flight: float, contact_at: float, k: float, shooter = null, muzzle_r := 0.0) -> void:
	if fx.quality == "low" or not LAYERS.on("body"):
		return
	var filename := w2_round_file(lk, faction)
	if filename.is_empty():
		return
	var director = fx.get("director")
	if director != null and not director.keep("flipbook", from):
		return
	var scene := _load_w2_glb(fx, filename)
	if scene == null:
		return
	var pools: Dictionary = fx.dstate.get_or_add("w2_round_pool", {})
	var stock: Array = pools.get_or_add(filename, [])
	var node: Node3D = null
	while not stock.is_empty():
		var cand = stock.pop_back()
		if is_instance_valid(cand) and not cand.is_queued_for_deletion():
			node = cand as Node3D
			break
	if node == null:
		node = scene.instantiate() as Node3D
		if node == null:
			return
		node.name = "fx_w2_round_" + filename.get_basename()
		node.set_meta("w2_round_file", filename)
		_prep_w2_round_node(node)
		fx.add_child(node)
	var book = load("res://fx/layers/book.gd")
	var wk: float = clampf(book.size(fx), 0.72, 1.35)
	var sc: float = maxf(k, 0.42) * fx.unit * wk * (0.72 if lk in ["macro", "plasma"] else 0.62)
	if shooter != null and shooter.get("hull") != null:
		sc = minf(sc, maxf(float(shooter.hull.W) * 0.14, 0.22 * fx.unit))
	if muzzle_r > 0.0:
		sc = minf(sc, maxf(muzzle_r * 3.2, 0.26 * fx.unit))
	var end_t: float = minf(t0 + flight, contact_at) if contact_at > 0.0 else t0 + flight
	var seed_val := float(posmod(hash(Vector4(from.x, from.y, from.z, t0)), 4096)) / 4096.0
	var tumble := 14.0 if filename == "ashfall_shard.glb" else (9.0 if filename in ["ithar_prism_dart.glb", "plasma_orb.glb"] else 0.0)
	node.visible = fx.now >= t0 and fx.now < end_t
	node.global_transform = Transform3D(_w2_basis(vel, seed_val * TAU).scaled_local(Vector3.ONE * sc), from)
	var rounds: Array = fx.dstate.get_or_add("w2_rounds", [])
	rounds.append({
		"node": node,
		"file": filename,
		"from": from,
		"vel": vel,
		"t0": t0,
		"t1": end_t,
		"sc": sc,
		"seed": seed_val,
		"tumble": tumble,
		"pulse": filename == "chorus_glob.glb",
	})
	if contact_at > 0.0 and fx.round_log != null: (fx.round_log as Array).append({"round": rounds.back()})


static func _prep_w2_round_node(node: Node) -> void:
	if node is GeometryInstance3D:
		(node as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for child in node.get_children():
		_prep_w2_round_node(child)


static func _update_w2_rounds(fx, _dt: float) -> void:
	var rounds: Array = fx.dstate.get("w2_rounds", [])
	if rounds.is_empty():
		return
	var kept := 0
	var pools: Dictionary = fx.dstate.get_or_add("w2_round_pool", {})
	var now: float = fx.now
	for r in rounds:
		var node = r["node"]
		if not is_instance_valid(node):
			continue
		var n3 := node as Node3D
		var t0: float = float(r["t0"])
		var t1: float = float(r["t1"])
		if now >= t1:
			n3.visible = false
			var stock: Array = pools.get_or_add(String(r["file"]), [])
			if stock.size() < W2_POOL_CAP:
				stock.append(n3)
			else:
				n3.queue_free()
			continue
		if now < t0:
			n3.visible = false
			rounds[kept] = r
			kept += 1
			continue
		var age := now - t0
		var pos: Vector3 = (r["from"] as Vector3) + (r["vel"] as Vector3) * age
		var sc: float = float(r["sc"])
		var sx := sc
		var syz := sc
		if bool(r["pulse"]):
			var w := 1.0 + 0.14 * sin(age * 16.0 + float(r["seed"]) * TAU)
			sx *= w
			syz *= (2.0 - w)
		var roll := float(r["seed"]) * TAU + age * float(r["tumble"])
		var b := _w2_basis(r["vel"], roll)
		if String(r["file"]) == "ashfall_shard.glb":
			b = b * Basis(Vector3.UP, sin(age * 11.0 + float(r["seed"]) * TAU) * 0.24)
		n3.global_transform = Transform3D(b.scaled_local(Vector3(sx, syz, syz)), pos)
		n3.visible = true
		rounds[kept] = r
		kept += 1
	rounds.resize(kept)


static func _release_w2(fx) -> void:
	_release_craft_pool(fx)
	fx.dstate.erase("beam_poses")
	for pool_key in ["w2_beam_pool", "w2_petal_pool"]:
		for n in fx.dstate.get(pool_key, []):
			if is_instance_valid(n):
				n.queue_free()
		fx.dstate.erase(pool_key)
	for list_key in ["w2_beams", "w2_petals"]:
		for entry in fx.dstate.get(list_key, []):
			var n = entry.get("mi")
			if is_instance_valid(n):
				n.queue_free()
		fx.dstate.erase(list_key)
	for stock in fx.dstate.get("w2_round_pool", {}).values():
		for n in stock:
			if is_instance_valid(n):
				n.queue_free()
	fx.dstate.erase("w2_round_pool")
	for entry in fx.dstate.get("w2_rounds", []):
		var n = entry.get("node")
		if is_instance_valid(n):
			n.queue_free()
	fx.dstate.erase("w2_rounds")


static func warm_w2_meshes(fx, parent: Node3D) -> int:
	# Issue 3130: warm 3D beam tube, muzzle petals, and W2 mesh round GLBs/shaders under the loading cover (0 late shaders).
	var warmed := 0
	var slot := 0
	var tube_mesh := _w2_glb_mesh(fx, W2_BEAM_TUBE_FILE)
	if tube_mesh != null:
		var tmi := MeshInstance3D.new()
		tmi.mesh = tube_mesh
		var tmat := _w2_beam_tube_mat(fx)
		tmat.set_shader_parameter("born", fx.now)
		tmat.set_shader_parameter("lifetime", 0.5)
		tmat.set_shader_parameter("power", 0.02)
		tmi.material_override = tmat
		tmi.position = Vector3(-4.0, -4.0, 0.0) * fx.unit
		tmi.scale = Vector3(1.0, 0.2, 0.2) * fx.unit
		parent.add_child(tmi)
		warmed += 1
	var petal_mesh := _w2_glb_mesh(fx, W2_MUZZLE_PETALS_FILE)
	if petal_mesh != null:
		var pmi := MeshInstance3D.new()
		pmi.mesh = petal_mesh
		var pmat := _w2_muzzle_petals_mat(fx)
		pmat.set_shader_parameter("born", fx.now)
		pmat.set_shader_parameter("lifetime", 0.5)
		pmat.set_shader_parameter("power", 0.02)
		pmi.material_override = pmat
		pmi.position = Vector3(-2.0, -4.0, 0.0) * fx.unit
		pmi.scale = Vector3.ONE * 0.2 * fx.unit
		parent.add_child(pmi)
		warmed += 1
	for filename in W2_ROUND_FILES:
		var scene := _load_w2_glb(fx, filename)
		if scene == null:
			continue
		var inst := scene.instantiate() as Node3D
		if inst == null:
			continue
		_prep_w2_round_node(inst)
		inst.position = Vector3(-6.0 + slot * 1.4, -4.5, 0.0) * fx.unit
		inst.scale = Vector3.ONE * 0.2 * fx.unit
		parent.add_child(inst)
		slot += 1
		warmed += 1
	return warmed
