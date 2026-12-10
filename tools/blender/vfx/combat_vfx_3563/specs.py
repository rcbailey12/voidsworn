"""Asset specifications for Issue 3563 Workstream 2 (Stage 1 raw combat VFX flipbooks).

All 7 combat VFX assets render as 16-frame 4x4 2048x2048 atlases (512x512 native tiles) on
Blender 4.5 OPTIX/CUDA Cycles for Ryan's raw contact-strip + 1:1 crop sign-off before Stage 2
wires them into Godot.
"""

ASSET_ORDER = (
    "wpn_impact_kinetic_core",
    "wpn_impact_energy_core",
    "wpn_muzzle_flash_heavy",
    "wpn_trail_exhaust_plume",
    "heavy_hit_breach_plume",
    "shield_impact_ripple",
    "shield_break_shatter",
)

MANTAFLOW_ASSETS = frozenset((
    "wpn_trail_exhaust_plume",
    "heavy_hit_breach_plume",
))

DEFAULT_TILE = 512
DEFAULT_SAMPLES = 32
DEFAULT_ATLAS_SIZE = 2048
FRAMES = 16
GRID = 4

ASSET_SPECS = {
    "wpn_impact_kinetic_core": {
        "asset_id": "wpn_impact_kinetic_core",
        "code_name": "KINETIC IMPACT CORE",
        "category": "weapon_impact",
        "uses_mantaflow": False,
        "mantaflow_res": 0,
        "mantaflow_noise_scale": 0,
        "sim_frames": 16,
        "seed": 356301,
        "default_tile": DEFAULT_TILE,
        "default_samples": DEFAULT_SAMPLES,
        "key_frames": (1, 5, 11),
        "compute_flow": True,
        "extra_channels": ("normal",),
        "requires_authored_normal": False,
        "replaces": [
            "weapons/impact",
            "weapons/lw_impact_embers",
            "weapons/lw_impact_shards",
            "weapons/lw_impact_debris",
            "weapons/lw_impact_threads_macro",
            "weapons/lw_impact_threads_torp",
            "weapons/lw_impact_threads_rockets",
        ],
        "summary": (
            "Cycles directional armor-impact blast: incandescent molten strike cone, "
            "turbulent hot volumetric smoke puff, and 48 sharp 3D flying white-hot metal "
            "spall shards and curved spark streaks."
        ),
    },
    "wpn_impact_energy_core": {
        "asset_id": "wpn_impact_energy_core",
        "code_name": "ENERGY IMPACT CORE",
        "category": "weapon_impact",
        "uses_mantaflow": False,
        "mantaflow_res": 0,
        "mantaflow_noise_scale": 0,
        "sim_frames": 16,
        "seed": 356302,
        "default_tile": DEFAULT_TILE,
        "default_samples": DEFAULT_SAMPLES,
        "key_frames": (1, 4, 11),
        "compute_flow": True,
        "extra_channels": (),
        "requires_authored_normal": False,
        "replaces": [
            "weapons/lw_impact_glints",
            "weapons/lw_impact_wound",
            "weapons/lw_impact_gauss_jet",
            "weapons/lw_impact_threads_lance",
            "weapons/lw_impact_threads_gauss",
        ],
        "summary": (
            "Cycles plasma/beam/null/crystal impact: neutral bright white-cyan core flash, "
            "volumetric expanding energy shock ring, crisp branching 3D plasma filaments, "
            "and vaporized hull flare suitable for per-faction tinting."
        ),
    },
    "wpn_muzzle_flash_heavy": {
        "asset_id": "wpn_muzzle_flash_heavy",
        "code_name": "HEAVY MUZZLE FLASH",
        "category": "weapon_muzzle",
        "uses_mantaflow": False,
        "mantaflow_res": 0,
        "mantaflow_noise_scale": 0,
        "sim_frames": 16,
        "seed": 356303,
        "default_tile": DEFAULT_TILE,
        "default_samples": DEFAULT_SAMPLES,
        "key_frames": (1, 4, 10),
        "compute_flow": True,
        "extra_channels": (),
        "requires_authored_normal": False,
        "replaces": [
            "weapons/muzzle",
            "weapons/lw_muzzle_kick_rockets",
            "weapons/lw_muzzle_kick_torp",
            "weapons/lw_muzzle_tongue_macro",
            "weapons/lw_muzzle_pop",
            "weapons/lw_muzzle_flash_gauss",
        ],
        "summary": (
            "Volumetric Cycles muzzle jet: directional flame cone, Mach shock diamonds, "
            "bilateral vented breech gas puffs, and 30 directional hot spark needles."
        ),
    },
    "wpn_trail_exhaust_plume": {
        "asset_id": "wpn_trail_exhaust_plume",
        "code_name": "EXHAUST TRAIL PLUME",
        "category": "weapon_trail",
        "uses_mantaflow": True,
        "mantaflow_res": 128,
        "mantaflow_noise_scale": 2,
        "sim_frames": 32,
        "seed": 356304,
        "default_tile": DEFAULT_TILE,
        "default_samples": DEFAULT_SAMPLES,
        "key_frames": (2, 7, 13),
        "compute_flow": True,
        "extra_channels": (),
        "requires_authored_normal": False,
        "replaces": [
            "weapons/lw_trail_exhaust_torp",
            "weapons/lw_trail_exhaust_rockets",
            "weapons/lw_muzzle_puff_torp",
            "weapons/lw_muzzle_backblast_torp",
        ],
        "summary": (
            "Mantaflow res=128 + noise upres 2 directional rocket/torpedo exhaust wake: "
            "incandescent orange-white thruster core rolling into dense backlit smoky curl eddies."
        ),
    },
    "heavy_hit_breach_plume": {
        "asset_id": "heavy_hit_breach_plume",
        "code_name": "HEAVY BREACH PLUME",
        "category": "heavy_hit",
        "uses_mantaflow": True,
        "mantaflow_res": 160,
        "mantaflow_noise_scale": 2,
        "sim_frames": 32,
        "seed": 356305,
        "default_tile": DEFAULT_TILE,
        "default_samples": DEFAULT_SAMPLES,
        "key_frames": (2, 6, 12),
        "compute_flow": True,
        "extra_channels": ("normal",),
        "requires_authored_normal": False,
        "replaces": [
            "layer_pilots/lw_core_sunward_heavy_hit",
            "layer_pilots/lw_flash_sunward_heavy_hit",
            "layer_pilots/lw_smoke_sunward_heavy_hit",
            "layer_pilots/lw_sparks_sunward_heavy_hit",
        ],
        "summary": (
            "Mantaflow res=160 + noise upres 2 heavy armor-penetration blowout: asymmetric "
            "molten hull-breach fireball jet, oily dark soot billowing plume, and 55 3D slag sparks."
        ),
    },
    "shield_impact_ripple": {
        "asset_id": "shield_impact_ripple",
        "code_name": "SHIELD IMPACT RIPPLE",
        "category": "shield_impact",
        "uses_mantaflow": False,
        "mantaflow_res": 0,
        "mantaflow_noise_scale": 0,
        "sim_frames": 16,
        "seed": 356306,
        "default_tile": DEFAULT_TILE,
        "default_samples": DEFAULT_SAMPLES,
        "key_frames": (1, 5, 11),
        "compute_flow": True,
        "extra_channels": ("normal",),
        "requires_authored_normal": False,
        "replaces": [
            "shields/shield_ripple_atlas",
            "weapons/lw_shield_arc_sunward",
            "weapons/lw_shield_arc_meridian",
            "weapons/lw_shield_arc_hullbreaker",
            "weapons/lw_shield_arc_glasswright",
        ],
        "summary": (
            "High-res Cycles refractive/iridescent concentric energy wave ripple, luminous "
            "deflection flare, and fine arcing energy tendrils fading cleanly to border=0."
        ),
    },
    "shield_break_shatter": {
        "asset_id": "shield_break_shatter",
        "code_name": "SHIELD BREAK SHATTER",
        "category": "shield_break",
        "uses_mantaflow": False,
        "mantaflow_res": 0,
        "mantaflow_noise_scale": 0,
        "sim_frames": 16,
        "seed": 356307,
        "default_tile": DEFAULT_TILE,
        "default_samples": DEFAULT_SAMPLES,
        "key_frames": (1, 6, 12),
        "compute_flow": True,
        "extra_channels": ("normal",),
        "requires_authored_normal": True,
        "replaces": [
            "weapons/lw_shield_break_hex",
            "shields/shield_events_atlas",
        ],
        "summary": (
            "3D faceted hexagonal/polygonal energy-barrier plates fracturing and spinning outward, "
            "blinding cyan-white collapse flash, and jagged electrical discharge arcs."
        ),
    },
}


def parse_asset_filter(assets_arg):
    """Parse an optional comma-separated asset list; returns (list_of_ids, is_filtered)."""
    if not assets_arg or not str(assets_arg).strip():
        return list(ASSET_ORDER), False
    raw = [item.strip() for item in str(assets_arg).split(",") if item.strip()]
    unknown = [item for item in raw if item not in ASSET_SPECS]
    if not raw or unknown:
        raise ValueError(
            f"Unknown combat VFX asset(s): {unknown}; valid set: {list(ASSET_ORDER)}"
        )
    seen = set()
    ordered = []
    for asset_id in ASSET_ORDER:
        if asset_id in raw and asset_id not in seen:
            ordered.append(asset_id)
            seen.add(asset_id)
    return ordered, True
