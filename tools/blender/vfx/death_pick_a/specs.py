"""Pure-Python specifications and anti-stub framing budgets for Issue 3562 Stage 1 (Pick A).

No bpy import so CI tests can validate contracts on Linux hosts without Blender.
"""
from __future__ import annotations

FRAMES = 16
GRID = 4
DEFAULT_TILE = 512
DEFAULT_ATLAS_SIZE = DEFAULT_TILE * GRID  # 2048x2048
DOMAIN_SIZE = 4.0
MAX_CONTACT_STRIP_HEIGHT = 720

FACTION_DISPLAY_NAMES = {
    "voidsworn": "Sunward Crusade",
    "corsair": "Ashfall Hullbreakers",
    "deathless": "Eclipse",
    "ithar": "The Glasswrights",
    "chorus": "The Chorus",
    "hegemony": "Meridian Directorate",
}

ASSET_ORDER = (
    "death_sunward_core",
    "death_hullbreaker_core",
    "death_eclipse_void",
    "death_glasswright_shatter",
    "death_chorus_rupture",
    "death_chorus_ichor",
    "death_meridian_arc_blast",
)

# Per Ryan's Dec 9 CLIPS3303 review ("Why is the station exploding"), ordinary fleet death clips
# do not destroy the station; if a station destruction ever occurs, Stage 2 reuses the heavy
# capital blast sheets rather than shipping a separate 8th Stage 1 asset.
STATION_DEATH_POLICY = {
    "included_in_fleet_clips": False,
    "reuses_assets": ["death_sunward_core", "death_hullbreaker_core"],
    "note": "Station is excluded from ordinary fleet death clips; station destruction reuses death_sunward_core and death_hullbreaker_core.",
}

# Each asset declares its production build contract and strict anti-stub visual framing gate.
# peak_bbox_fill: max(width, height) / tile of pixels with alpha > 16 on the peak frame.
# peak_area_fill: fraction of pixels with alpha > 16 on the peak frame (blocks 0.3%-1% dots).
ASSETS = {
    "death_sunward_core": {
        "faction_id": "voidsworn",
        "faction_name": "Sunward Crusade",
        "code_name": "SUNWARD-CORE-3562",
        "builder": "sunward",
        # Issue 4580: noise_scale=0 so Mantaflow simulates at res=192 WITHOUT wavelet noise
        # (~4 min instead of ~20 min). The AAA 3D Noise + Voronoi Cycles volume shader supplies
        # all high-frequency soot/fire detail at infinite procedural resolution.
        "requires_mantaflow": True,
        "mantaflow_res": 192,
        "noise_scale": 0,
        "sim_frames": 32,
        "sample_frames": [2, 3, 4, 5, 6, 7, 8, 10, 12, 14, 16, 18, 21, 24, 27, 30],
        "default_samples": 64,
        "use_denoising": True,
        "channels": ("color", "flow", "thickness"),
        "min_peak_bbox_fill": 0.55,
        "max_peak_bbox_fill": 0.85,
        "min_peak_area_fill": 0.24,
        "max_peak_area_fill": 0.82,
        "max_border_alpha": 20,
        "min_nonempty_frames": 14,
        "min_peak_alpha": 200,
        "min_luma_p95": 110,
        "min_temporal_delta": 0.015,
        "key_frames": (1, 5, 12),
    },
    "death_hullbreaker_core": {
        "faction_id": "corsair",
        "faction_name": "Ashfall Hullbreakers",
        "code_name": "HULLBREAKER-CORE-3562",
        "builder": "hullbreaker",
        # Issue 4580: noise_scale=0 (see sunward above - AAA Cycles volume supplies detail).
        "requires_mantaflow": True,
        "mantaflow_res": 192,
        "noise_scale": 0,
        "sim_frames": 32,
        "sample_frames": [2, 3, 4, 5, 6, 7, 9, 11, 13, 15, 17, 19, 21, 24, 27, 30],
        "default_samples": 64,
        "use_denoising": True,
        "channels": ("color", "flow", "thickness"),
        "min_peak_bbox_fill": 0.50,
        "max_peak_bbox_fill": 0.86,
        "min_peak_area_fill": 0.22,
        "max_peak_area_fill": 0.82,
        "max_border_alpha": 20,
        "min_nonempty_frames": 14,
        "min_peak_alpha": 200,
        "min_luma_p95": 100,
        "min_temporal_delta": 0.015,
        "key_frames": (1, 5, 12),
    },
    "death_eclipse_void": {
        "faction_id": "deathless",
        "faction_name": "Eclipse",
        "code_name": "ECLIPSE-VOID-3562",
        "builder": "eclipse",
        "requires_mantaflow": False,
        "mantaflow_res": 0,
        "noise_scale": 0,
        "sim_frames": 16,
        "sample_frames": list(range(1, 17)),
        "default_samples": 64,
        "use_denoising": True,
        "channels": ("color", "flow", "thickness", "normal"),
        "min_peak_bbox_fill": 0.45,
        "max_peak_bbox_fill": 0.85,
        "min_peak_area_fill": 0.16,
        "max_peak_area_fill": 0.80,
        "max_border_alpha": 20,
        "min_nonempty_frames": 14,
        "min_peak_alpha": 190,
        "min_luma_p95": 85,
        "min_temporal_delta": 0.015,
        "key_frames": (2, 7, 13),
    },
    "death_glasswright_shatter": {
        "faction_id": "ithar",
        "faction_name": "The Glasswrights",
        "code_name": "GLASSWRIGHT-SHATTER-3562",
        "builder": "glasswright",
        "requires_mantaflow": False,
        "mantaflow_res": 0,
        "noise_scale": 0,
        "sim_frames": 16,
        "sample_frames": list(range(1, 17)),
        "default_samples": 64,
        "use_denoising": True,
        "channels": ("color", "flow", "thickness", "normal"),
        "min_peak_bbox_fill": 0.45,
        "max_peak_bbox_fill": 0.86,
        "min_peak_area_fill": 0.14,
        "max_peak_area_fill": 0.80,
        "max_border_alpha": 20,
        "min_nonempty_frames": 14,
        "min_peak_alpha": 185,
        "min_luma_p95": 115,
        "min_temporal_delta": 0.015,
        "key_frames": (1, 5, 12),
    },
    "death_chorus_rupture": {
        "faction_id": "chorus",
        "faction_name": "The Chorus",
        "code_name": "CHORUS-RUPTURE-3562",
        "builder": "chorus_rupture",
        "requires_mantaflow": False,
        "mantaflow_res": 0,
        "noise_scale": 0,
        "sim_frames": 16,
        "sample_frames": list(range(1, 17)),
        "default_samples": 64,
        "use_denoising": True,
        "channels": ("color", "flow", "thickness", "normal", "roughness"),
        "min_peak_bbox_fill": 0.45,
        "max_peak_bbox_fill": 0.86,
        "min_peak_area_fill": 0.18,
        "max_peak_area_fill": 0.82,
        "max_border_alpha": 20,
        "min_nonempty_frames": 14,
        "min_peak_alpha": 195,
        "min_luma_p95": 65,
        "min_temporal_delta": 0.012,
        "key_frames": (1, 6, 13),
    },
    "death_chorus_ichor": {
        "faction_id": "chorus",
        "faction_name": "The Chorus",
        "code_name": "CHORUS-ICHOR-3562",
        "builder": "chorus_ichor",
        "requires_mantaflow": False,
        "mantaflow_res": 0,
        "noise_scale": 0,
        "sim_frames": 16,
        "sample_frames": list(range(1, 17)),
        "default_samples": 64,
        "use_denoising": True,
        "channels": ("color", "flow", "thickness", "normal", "roughness"),
        "min_peak_bbox_fill": 0.45,
        "max_peak_bbox_fill": 0.86,
        "min_peak_area_fill": 0.15,
        "max_peak_area_fill": 0.82,
        "max_border_alpha": 20,
        "min_nonempty_frames": 14,
        "min_peak_alpha": 195,
        "min_luma_p95": 65,
        "min_temporal_delta": 0.012,
        "key_frames": (1, 6, 13),
    },
    "death_meridian_arc_blast": {
        "faction_id": "hegemony",
        "faction_name": "Meridian Directorate",
        "code_name": "MERIDIAN-ARC-BLAST-3562",
        "builder": "meridian",
        # Issue 4580: Mantaflow ozone orb removed; arcs + sparks are authored geometry only.
        "requires_mantaflow": False,
        "mantaflow_res": 0,
        "noise_scale": 0,
        "sim_frames": 16,
        "sample_frames": list(range(1, 17)),
        "default_samples": 64,
        # Issue 4631: the denoiser clamps the negative red that makes the arcs electric cyan, and every surface is
        # self-lit, so there is no noise to remove.
        "use_denoising": False,
        "channels": ("color", "flow", "thickness"),
        "min_peak_bbox_fill": 0.26,
        "max_peak_bbox_fill": 0.86,
        "min_peak_area_fill": 0.06,
        "max_peak_area_fill": 0.82,
        "max_border_alpha": 20,
        "min_nonempty_frames": 14,
        "min_peak_alpha": 200,
        "min_luma_p95": 115,
        "min_temporal_delta": 0.015,
        "key_frames": (1, 5, 12),
    },
    # Issue 4580: standalone 4K damage_vent plume. NOT in ASSET_ORDER (that tuple is frozen
    # at 7 Stage-1 death cores); ships to res://fx/atlases/death_vfx/damage_vent/ and is baked
    # explicitly with --assets damage_vent. Phase 2 packs 16 x 1024px cells into a 4096^2 color
    # atlas plus 2048^2 flow + 2048^2 thickness.
    "damage_vent": {
        "faction_id": "shared",
        "faction_name": "Shared Damage Vent",
        "code_name": "DAMAGE-VENT-4580",
        "builder": "damage_vent",
        "requires_mantaflow": False,
        "mantaflow_res": 0,
        "noise_scale": 0,
        "sim_frames": 16,
        "sample_frames": list(range(1, 17)),
        "default_samples": 128,
        "use_denoising": True,
        "channels": ("color", "flow", "thickness"),
        "min_peak_bbox_fill": 0.44,
        "max_peak_bbox_fill": 0.90,
        "min_peak_area_fill": 0.20,
        "max_peak_area_fill": 0.78,
        "max_border_alpha": 20,
        "min_nonempty_frames": 15,
        "min_peak_alpha": 210,
        "min_luma_p95": 150,
        "min_temporal_delta": 0.014,
        "key_frames": (1, 7, 14),
    },
}


def resolve_assets(raw: str | None) -> list[str]:
    """Parse a comma-separated list of asset keys or faction ids; empty means all 7 Stage-1 cores.

    `damage_vent` is standalone (issue 4580): not in ASSET_ORDER, accepted only when named
    explicitly as `--assets damage_vent` (or in a comma list that includes it).
    """
    if not raw or not raw.strip():
        return list(ASSET_ORDER)
    faction_map: dict[str, list[str]] = {}
    for key in ASSET_ORDER:
        fid = ASSETS[key]["faction_id"]
        faction_map.setdefault(fid, []).append(key)
        faction_map.setdefault(ASSETS[key]["builder"], []).append(key)
    out: list[str] = []
    for token in raw.split(","):
        tok = token.strip().lower()
        if not tok:
            continue
        if tok in ASSETS:
            if tok not in out:
                out.append(tok)
        elif tok in faction_map:
            for key in faction_map[tok]:
                if key not in out:
                    out.append(key)
        else:
            valid = ", ".join(list(ASSET_ORDER) + ["damage_vent"])
            raise ValueError(f"Unknown asset or faction '{tok}'. Valid assets: {valid}")
    if not out:
        raise ValueError("No valid assets selected")
    return out
