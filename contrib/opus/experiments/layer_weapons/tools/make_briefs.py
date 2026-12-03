# Issue 2436: fill BRIEF_LAYER.md for each weapon layer agent. usage: python3 make_briefs.py <brief> <worktree root> <out dir>
import sys, os
brief = open(sys.argv[1]).read()
root, out = sys.argv[2], sys.argv[3]
BASE = "flash,core,debris,smoke,sparks,scorch"
CHECKS_COMMON = "fx/test/hit_recipe_check.gd fx/test/flash_area_check.gd fx/test/weapon_layers_check.gd"
L = {
 "muzzle": dict(
  what="the muzzle flash, beam charge-up and launch vent at the firing gun: the first light of every shot",
  owns="`_muzzle`, `_muzzle_blast`, `_beam_charge`, the gauss capacitor coils and muzzle flash/gas ring block and the doom charging corona inside `_shot`, the lance-fire `_burst(... \"flash\" ...)` at the emitter, `_weapon_gas(... \"muzzle\" ...)`, and the torpedo launch vent and ignition (`_launch`, `_ignite`, `_launch_step` up to the engine lighting)",
  code="godot/fx/fx_weapons.gd: `_shot` (each weapon's branch: where the muzzle calls sit), `_muzzle`, `_muzzle_blast`, `MUZ_PX` and the MUZZLE_* constants, `_beam_charge`, `_launch`, `_ignite`, `_launch_step`, `_weapon_gas`, `_burst`; fx/fx.gd `spr`, `light`, `ring`, `flash_at`.",
  rows="lw_torp_muzzle,lw_rockets_muzzle,lw_macro_muzzle,lw_lance_muzzle,lw_gauss_muzzle",
  extend="",
  checks=CHECKS_COMMON + " fx/test/torpedo_flat_flight_check.gd fx/test/layered_beam_check.gd"),
 "body": dict(
  what="the round, bolt, slug or beam itself in flight: its head, core and glow, and the beam column with its end flares",
  owns="the flight_streak / _sprite_bolt call that draws each round's head in `_shot`, `_sprite_bolt`, `fx.rib` beam bodies and the RIB_* beam shaders (fx_shaders.gd), `_beam_lenses`, `_harmonics`, `_beam_ends` and `_beam_end`, the gauss tracer (`fx.null_trace` in `_gauss_wake`), and the torpedo's own body glow (`_projectile_body`, `_ordnance_layers`); not the exhaust or the trail it leaves (trail agent)",
  code="godot/fx/fx_weapons.gd: `_shot` (las, macro, lance, gauss, torp branches), `_sprite_bolt`, `_beam_lenses`, `_harmonics`, `_beam_ends`, `_beam_end`, `_gauss_wake`, `_projectile_body`, `_ordnance_layers`, BOLT_* constants; godot/fx/fx.gd `flight_streak`, `rib`, `null_trace`; the streak and rib shaders in godot/fx/fx_shaders.gd.",
  rows="lw_torp_flight,lw_rockets_flight,lw_macro_flight,lw_gauss_flight,lw_lance_close",
  extend="If you change a shared shader, add a new kind or uniform that only your layer sets; the off path must draw the same pixels.",
  checks=CHECKS_COMMON + " fx/test/layered_beam_check.gd fx/test/torpedo_flat_flight_check.gd fx/test/moving_trail_anchor_check.gd"),
 "trail": dict(
  what="what a round leaves behind in flight: the torpedo's exhaust plume and kit trail ribbon, a shell's hot wake, a bolt's fading ionised line, the gauss slug's displaced-gas wake, a beam's heat shimmer",
  owns="`_projectile_exhaust`, the kit trail functions (`_kit_trail_start`, `kit_trail_shader_code`, `kit_trail_strip`, `_kit_trail_push`, `_kit_trails_update`, `_kit_trail_upload`), the gauss wake lenses (the `fx.dst` loop in `_gauss_wake`; the tracer itself is the body agent's), `_doom_shed`, the plasma heat-shimmer loop and the spine drip loop in `_shot`; new trail elements for macro, gauss and lance go in as their own added calls right after the body's call (never edit the body's flight_streak call or fx.flight_streak itself)",
  code="godot/fx/fx_weapons.gd: `_shot`, `_launch`, `_launch_step`, `update`, `_projectile_exhaust`, the `_kit_trail_*` functions, `_gauss_wake`, `_doom_shed`; godot/fx/fx.gd `spr`, `dst`, `flight_streak` (read only).",
  rows="lw_torp_flight,lw_rockets_flight,lw_macro_flight,lw_gauss_flight",
  extend="Torpedoes fly flat; the trail follows the round's real path (fx.dstate[\"proj\"], `_projectile_pose`).",
  checks=CHECKS_COMMON + " fx/test/trail_kit_isolation_check.gd fx/test/moving_trail_anchor_check.gd fx/test/torpedo_flat_flight_check.gd"),
 "impact": dict(
  what="a weapon hit on a hull: the contact flash, hot core, thrown sparks and debris, gas, and the heat spot and mark it leaves, per weapon (macro shell blast, torpedo and rocket hits, lance burn, gauss punch-through)",
  owns="`_impact`, `_shell_hit`, `_energy_hit`, `_beam_burn`, `_gauss_punch`, `_ion_crawl`, `_impact_flash`, `_impact_gas`, `_impact_embers`, `_throw_sparks`, `_throw_debris`, `_gas_cloud`, `_embers`, `_heat_spot`, `_penetration_vent`, `_ricochet`, and the weapon-hit side of fx_hull.gd marks; not shield hits (shield agent) and not the beam's end flare (body agent)",
  code="godot/fx/fx_weapons.gd from `_impact_response` (about line 2263) to `_gauss_punch` (about line 3090), including the existing 2419 gates there (`LAYERS.mod(\"sparks\")`, `(\"smoke\")`, `(\"debris\")`, `(\"flash\")`); godot/fx/layers/core.gd, debris.gd, sparks.gd, scorch.gd, flash.gd, smoke.gd (what 2419 built); godot/fx/fx_hull.gd marks.",
  rows="lw_torp_close,lw_rockets_close,lw_macro_close,lw_lance_close,lw_gauss_close",
  extend="Build on the 2419 layers, do not fork them: you may ADD functions to godot/fx/layers/core.gd, debris.gd, sparks.gd, scorch.gd and flash.gd and call them from impact.gd, but do not change what their existing functions do (the deaths use them, and another thread is fixing Neon's findings in them: warm smoke underglow, gold debris tint, stray flash lights; do not copy those parts). Gate new behaviour on `LAYERS.on(\"impact\")` / `LAYERS.mod(\"impact\")`, even inside the existing 2419 gates, so the base six alone still draw what 2428 merged.",
  checks=CHECKS_COMMON + " fx/test/hit_fragments_check.gd fx/test/standalone_hit_check.gd fx/test/shared_spark_check.gd fx/test/first_hit_scars_check.gd"),
 "shield": dict(
  what="a weapon hit on a shield: the contact flash, the ripple on the skin and the energy crackle, per weapon (torpedo, macro shell, gauss slug), using only the existing contact point and hits list (no extra raycasts or lights per shot)",
  owns="`_shield_impact`, `_shield_crackle`, `_shield_contact_color`, the shield's hit ripple input in fx_ship.gd (the shader's hits array) and the SHIELD shader's hit response; never `_break_collapse` or the failure path, and not the Rim and Gap resting look",
  code="godot/fx/fx_weapons.gd `_shield_lp`, `_shield_contact_color`, `_shield_impact`, `_shield_crackle`; godot/fx/fx_ship.gd shield hit code (search `hits`, `shield_hit`, `ripple`); the SHIELD shader in godot/fx/fx_shaders.gd; godot/fx/fx_shield_cache.gd.",
  rows="lw_torp_shield_close,lw_macro_shield_close,lw_gauss_shield_close",
  extend="The Directorate shield contact flash is crisp white (R476). A shield hit makes no smoke (R271). Ripples go through the shader's hits array, never a separate flat ring. If you change the SHIELD shader, add a uniform only your layer sets so the off path draws the same pixels.",
  checks=CHECKS_COMMON + " fx/test/shield_flash_booking.gd fx/test/shield_cache_check.gd fx/test/shield_ripple_collapse_2048_check.gd"),
}
os.makedirs(out, exist_ok=True)
for k, v in L.items():
    b = brief
    for a, z in {"{LAYER}": k, "{LAYER_WHAT}": v["what"], "{DIR}": f"{root}/{k}", "{BASE}": BASE, "{OWNS}": v["owns"],
                 "{CODE}": v["code"], "{EXTEND_NOTE}": v["extend"], "{CHECKS}": v["checks"]}.items():
        b = b.replace(a, z)
    b += f"\n## Your rows\n\nStart with: `{v['rows']}` (camera 26). Before clips for them are in the before folder.\n"
    open(f"{out}/brief_{k}.md", "w").write(b)
print("ok")
