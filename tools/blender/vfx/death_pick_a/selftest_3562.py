"""Fast CPU Blender 4.5 selftest for Issue 3562 Stage 1 (Pick A) per-faction death flipbook builders.

Run headless in Blender (CPU only, isolated TEMP only, NEVER writes into godot/fx/atlases/):
  blender.exe -b --python-exit-code 1 -P tools/blender/vfx/death_pick_a/selftest_3562.py

Validates:
  1. Scene setup, camera orthographic framing (DOMAIN=4.0), lighting, and shader node graphs for ALL 7 assets
     across all 6 factions (Sunward, Hullbreakers, Eclipse, Glasswrights, Chorus Rupture + Ichor, Meridian).
  2. Structural anti-regression checks:
     - Sunward / Hullbreaker default to Mantaflow res=192 + noise_scale=0 (issue 4580: AAA Cycles
       volume supplies detail, ~4 min sim instead of ~20 min); Meridian has NO Mantaflow at all
       (ozone orb removed, issue 4580);
     - Eclipse uses ZERO CURVE Bezier spaghetti objects and has real volumetric mist + >=30 obsidian shards;
     - Glasswright uses real multi-IOR Glass BSDF chromatic dispersion + >=40 faceted shards + caustic rays;
     - Chorus builds dark olive-charcoal carapace/horn debris + vacuum flash-frozen acid yellow-green
       crystalline bio-ice shards/crusts + sublimating bio-vapor mist (ZERO metaball blood globules,
       ZERO smooth liquid droplets, ZERO bright white bone, ZERO red/crimson lighting);
     - Meridian arcs use issue 4580 razor-sharp AAA core radius (>=0.015) + 5 primaries +
       >=20 secondary forks + >=20 tertiary hairline twigs + weld sparks (no cyan ozone orb).
  3. Fast CPU sanity render (64px, samples=2, in TEMP only) of a peak frame for ALL 7 assets, proving zero
     Blender 4.5 / Cycles runtime crashes and genuine non-empty framed pixel output!
  4. Strict anti-stub quality gate unit assertions (rejects cpu-smoke, rejects placeholder, rejects 1% dot,
     rejects edge clipping, accepts well-framed 4x4 packed sheets and verifies <=720px strip height + 1:1 crops).
"""
from __future__ import annotations

from contextlib import chdir
import json
import math
import pathlib
import sys
import tempfile
import time

import bpy
import numpy as np
from PIL import Image

HERE = pathlib.Path(__file__).resolve().parent
VFX_DIR = HERE.parent
for p in (str(HERE), str(VFX_DIR)):
    if p not in sys.path:
        sys.path.insert(0, p)

import build_chorus
import build_damage_vent
import build_eclipse
import build_glasswright
import build_hullbreaker
import build_meridian
import build_sunward
import common
import pack_and_sheets
import quality_gate
from specs import ASSETS, ASSET_ORDER, DOMAIN_SIZE, MAX_CONTACT_STRIP_HEIGHT


def _assert_camera(sc, label: str, expected_scale: float = DOMAIN_SIZE):
    if sc.camera is None or sc.camera.data.type != "ORTHO":
        raise AssertionError(f"{label}: expected ORTHO camera")
    if abs(sc.camera.data.ortho_scale - expected_scale) > 1e-4:
        raise AssertionError(f"{label}: ortho_scale={sc.camera.data.ortho_scale} != {expected_scale}")


def _shader_types(mat) -> set[str]:
    return {n.bl_idname for n in mat.node_tree.nodes}


HUE_EPS = 1e-6
SAT_EPS = 1e-9
VAL_EPS = 1e-9


def _rgb_to_hsv_deg(
    r: np.ndarray, g: np.ndarray, b: np.ndarray, *, scale: float = 1.0
) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
    """Vectorized exact float64 RGB -> HSV (hue_deg in [0, 360), sat in [0, 1], val in [0, 1]).

    Computes scale-invariant hue and saturation directly from unscaled channel values (avoiding /255
    rounding before ratios on 8-bit inputs), then divides value by ``scale``.
    """
    r64 = np.asarray(r, dtype=np.float64)
    g64 = np.asarray(g, dtype=np.float64)
    b64 = np.asarray(b, dtype=np.float64)
    mx = np.maximum(np.maximum(r64, g64), b64)
    mn = np.minimum(np.minimum(r64, g64), b64)
    df = mx - mn
    sat = np.where(mx > 1e-12, df / np.maximum(mx, 1e-12), 0.0)
    hue = np.zeros_like(mx, dtype=np.float64)
    nz = df > 1e-12
    r_max = nz & (mx == r64)
    g_max = nz & ~r_max & (mx == g64)
    b_max = nz & ~r_max & ~g_max
    hue[r_max] = 60.0 * (((g64[r_max] - b64[r_max]) / df[r_max]) % 6.0)
    hue[g_max] = 60.0 * (((b64[g_max] - r64[g_max]) / df[g_max]) + 2.0)
    hue[b_max] = 60.0 * (((r64[b_max] - g64[b_max]) / df[b_max]) + 4.0)
    return hue % 360.0, sat, mx / float(scale)


def _measure_chorus_bile_pixels(rgba: np.ndarray, label: str) -> dict:
    """Measure per-pixel Chorus acid yellow-green bile, red-blood, emerald, and dark-carapace shares via exact HSV.

    Partitions all visible pixels (a > 0.08 and val > 0.12) into dark_carapace (strictly dark low-value
    g >= b weathered olive-brown armor/horn/husk or dark charcoal only) and non_carapace = vis & ~dark_carapace.
    Uses non_carapace as the single denominator for bile_share, red_share, and emerald_share so NO bright
    or off-palette color (pink, near-neutral yellow, spring-green, teal, blue, magenta) can drop out of the
    denominator or spoof qualifying bile, with zero luminance blind spot above 0.12 and exact float64
    inclusive hue/saturation bounds computed on unscaled 8-bit channels.
    """
    raw = np.asarray(rgba)
    if raw.ndim != 3 or raw.shape[2] != 4:
        raise AssertionError(f"{label}: expected HxWx4 RGBA array, got {raw.shape}")
    arr = raw.astype(np.float64)
    scale = 255.0 if (np.issubdtype(raw.dtype, np.integer) or float(arr.max()) > 1.0) else 1.0

    r_raw = arr[:, :, 0]
    g_raw = arr[:, :, 1]
    b_raw = arr[:, :, 2]
    a = arr[:, :, 3] / scale
    hue, sat, val = _rgb_to_hsv_deg(r_raw, g_raw, b_raw, scale=scale)

    vis = (a > 0.08 + VAL_EPS) & (val > 0.12 + VAL_EPS)
    n_vis = int(vis.sum())
    if n_vis == 0:
        raise AssertionError(f"{label}: no visible pixels above alpha/dark floor")

    # Exact disjoint float64 HSV hue arcs across the full visible range (val > 0.12):
    # - red_blood: crimson/red/maroon/pink (hue < 24 or >= 325 deg, sat >= 0.25)
    # - pure_emerald: forest green, pure emerald, spring-green, green-blue teal (96 < hue <= 175 deg, sat >= 0.25)
    # - dark_carapace: strictly dark weathered olive-brown (g >= b, val <= 0.46, hue in [24, 58] deg with muted
    #   chroma sat <= 0.72 or very dark val <= 0.30) or very dark neutral charcoal (g >= b, val <= 0.28, sat <= 0.18)
    # - qual_bile: authentic Chorus acid yellow-green (r > b, inclusive hue in [64, 96] deg, sat >= 0.28)
    red_blood = vis & ((hue < 24.0 - HUE_EPS) | (hue >= 325.0 - HUE_EPS)) & (sat >= 0.25 - SAT_EPS)
    pure_emerald = vis & (hue > 96.0 + HUE_EPS) & (hue <= 175.0 + HUE_EPS) & (sat >= 0.25 - SAT_EPS)
    dark_carapace = (
        vis
        & ~red_blood
        & ~pure_emerald
        & (g_raw >= b_raw)
        & (val <= 0.46 + VAL_EPS)
        & (
            ((val <= 0.28 + VAL_EPS) & (sat <= 0.18 + SAT_EPS))
            | (
                (hue >= 24.0 - HUE_EPS)
                & (hue <= 58.0 + HUE_EPS)
                & ((val <= 0.30 + VAL_EPS) | (sat <= 0.72 + SAT_EPS))
            )
        )
    )
    non_carapace = vis & ~dark_carapace
    qual_bile = (
        non_carapace
        & ~pure_emerald
        & ~red_blood
        & (r_raw > b_raw)
        & (hue >= 64.0 - HUE_EPS)
        & (hue <= 96.0 + HUE_EPS)
        & (sat >= 0.28 - SAT_EPS)
    )

    n_dark = int(dark_carapace.sum())
    n_non_cap = int(non_carapace.sum())
    n_qual = int(qual_bile.sum())
    n_red = int((non_carapace & red_blood).sum())
    n_emerald = int((non_carapace & pure_emerald).sum())

    denom = max(1, n_non_cap)
    return dict(
        vis=n_vis,
        dark_carapace=n_dark,
        dark_carapace_share=n_dark / n_vis,
        non_carapace=n_non_cap,
        bile=n_qual,
        bile_share=n_qual / denom,
        red=n_red,
        red_share=n_red / denom,
        emerald=n_emerald,
        emerald_share=n_emerald / denom,
    )


def _validate_chorus_bile_pixels(
    rgba: np.ndarray,
    label: str,
    *,
    min_bile_pixels: int = 12,
    min_bile_share: float = 0.80,
    max_red_share: float = 0.02,
    max_emerald_share: float = 0.02,
) -> dict:
    """Validate visible Chorus bile pixels per pixel using exact HSV hue/sat/val over non-carapace pixels.

    Rejects red-blood/pink (hue < 24 or >= 325 deg), pure emerald/forest/spring-green/teal (96 < hue <= 175 deg),
    bright or mid-value off-palette colors (blue, pink, yellow, cyan, magenta), synthetic red+green mixes,
    and near-neutral yellow (hue < 64 deg), while accepting authentic Chorus acid yellow-green bile
    (r > b, hue in [64, 96] deg, sat >= 0.28) paired with dark weathered olive-brown carapace.
    """
    stats = _measure_chorus_bile_pixels(rgba, label)
    if stats["bile"] < min_bile_pixels:
        raise AssertionError(
            f"{label}: too few qualifying acid yellow-green bile pixels ({stats['bile']} < {min_bile_pixels}): {stats}"
        )
    if stats["bile_share"] < min_bile_share:
        raise AssertionError(
            f"{label}: qualifying acid yellow-green bile share {stats['bile_share']:.4f} < {min_bile_share:.2f}: {stats}"
        )
    if stats["red_share"] >= max_red_share:
        raise AssertionError(f"{label}: red-blood pixel share {stats['red_share']:.4f} >= {max_red_share:.2f}: {stats}")
    if stats["emerald_share"] >= max_emerald_share:
        raise AssertionError(
            f"{label}: pure-emerald pixel share {stats['emerald_share']:.4f} >= {max_emerald_share:.2f}: {stats}"
        )
    return stats


def _check_chorus_pixel_hue_validator_unit():
    """Unit-test HSV _validate_chorus_bile_pixels against all adversarial synthetic fixtures and passing controls."""
    valid_bile = (140, 190, 20)  # hue = 77.6 deg, sat = 0.895, authentic Chorus acid yellow-green bile

    def _solid(rgb, n=8):
        a = np.zeros((n, n, 4), dtype=np.uint8)
        a[:, :, :3] = rgb
        a[:, :, 3] = 255
        return a

    def _mix(base_rgb, other_rgb, n_other: int):
        flat = _solid(base_rgb, 8).reshape(-1, 4)
        flat[:n_other, :3] = other_rgb
        return flat.reshape(8, 8, 4)

    def _expect_reject(arr, label: str, expected_substr: str | None = None):
        try:
            _validate_chorus_bile_pixels(arr, label)
        except AssertionError as exc:
            if expected_substr and expected_substr not in str(exc):
                raise AssertionError(f"{label}: expected rejection containing {expected_substr!r}, got: {exc}") from exc
            return
        raise AssertionError(f"{label}: pixel validator failed to reject synthetic adversarial fixture")

    # 1. Mixed red (100, 10, 0) + pure green (0, 150, 0) must be REJECTED (even though mean is yellow-green).
    _expect_reject(_mix((100, 10, 0), (0, 150, 0), 32), "synthetic_red_green_mix")

    # 2. Nearly neutral yellow (99, 100, 0) (hue 60.6 deg) and forest/emerald greens must be REJECTED.
    _expect_reject(_solid((99, 100, 0), 8), "synthetic_near_neutral_yellow")
    _expect_reject(_solid((0, 150, 0), 8), "synthetic_pure_emerald")
    _expect_reject(_solid((30, 100, 0), 8), "synthetic_forest_30_100_0")

    # 3. 52 valid bile + 12 dim pure green (0, 38, 0) (120 deg) -> MUST FAIL emerald share (18.75% > 18%).
    mix_em38 = _mix(valid_bile, (0, 38, 0), 12)
    em38_stats = _measure_chorus_bile_pixels(mix_em38, "synthetic_52_bile_12_emerald_38")
    if em38_stats["bile_share"] < 0.80 or em38_stats["emerald"] != 12 or em38_stats["emerald_share"] <= 0.18:
        raise AssertionError(f"unexpected mixed dim emerald fixture stats: {em38_stats}")
    _expect_reject(mix_em38, "synthetic_52_bile_12_emerald_38", "pure-emerald pixel share")

    # 4. 52 valid bile + 12 dim red (38, 0, 0) (0 deg) -> MUST FAIL red share (18.75% > 18%).
    mix_rd38 = _mix(valid_bile, (38, 0, 0), 12)
    rd38_stats = _measure_chorus_bile_pixels(mix_rd38, "synthetic_52_bile_12_red_38")
    if rd38_stats["bile_share"] < 0.80 or rd38_stats["red"] != 12 or rd38_stats["red_share"] <= 0.18:
        raise AssertionError(f"unexpected mixed dim red fixture stats: {rd38_stats}")
    _expect_reject(mix_rd38, "synthetic_52_bile_12_red_38", "red-blood pixel share")

    # 5. Codex Run 4: 52 valid bile + 12 green-blue teal (0, 100, 72) (163 deg) -> MUST FAIL emerald share (NOT bile).
    mix_teal = _mix(valid_bile, (0, 100, 72), 12)
    teal_stats = _measure_chorus_bile_pixels(mix_teal, "synthetic_52_bile_12_teal_0_100_72")
    if teal_stats["bile"] != 52 or teal_stats["emerald"] != 12 or teal_stats["emerald_share"] <= 0.18:
        raise AssertionError(f"unexpected mixed teal fixture stats: {teal_stats}")
    _expect_reject(mix_teal, "synthetic_52_bile_12_teal_0_100_72", "pure-emerald pixel share")

    # 6. Codex Run 4: 52 valid bile + 12 low-red green (12, 38, 0) (101 deg) -> MUST FAIL emerald share (NOT bile).
    mix_lowr = _mix(valid_bile, (12, 38, 0), 12)
    lowr_stats = _measure_chorus_bile_pixels(mix_lowr, "synthetic_52_bile_12_lowred_green_12_38_0")
    if lowr_stats["bile"] != 52 or lowr_stats["emerald"] != 12 or lowr_stats["emerald_share"] <= 0.18:
        raise AssertionError(f"unexpected mixed low-red green fixture stats: {lowr_stats}")
    _expect_reject(mix_lowr, "synthetic_52_bile_12_lowred_green_12_38_0", "pure-emerald pixel share")

    # 7. Artoo + Codex Run 4: 12 valid bile + 52 bright blue (25, 25, 255) -> MUST FAIL bile share (18.75%).
    mix_blue = _mix((25, 25, 255), valid_bile, 12)
    blue_stats = _measure_chorus_bile_pixels(mix_blue, "synthetic_12_bile_52_blue")
    if blue_stats["dark_carapace"] != 0 or blue_stats["non_carapace"] != 64 or blue_stats["bile_share"] >= 0.20:
        raise AssertionError(f"unexpected bright-blue fixture stats: {blue_stats}")
    _expect_reject(mix_blue, "synthetic_12_bile_52_blue", "qualifying acid yellow-green bile share")

    # 8. Artoo + Codex Run 4: 12 valid bile + 52 bright off-target yellow (210, 200, 0) -> MUST FAIL bile share (18.75%).
    mix_yel = _mix((210, 200, 0), valid_bile, 12)
    yel_stats = _measure_chorus_bile_pixels(mix_yel, "synthetic_12_bile_52_yellow")
    if yel_stats["dark_carapace"] != 0 or yel_stats["non_carapace"] != 64 or yel_stats["bile_share"] >= 0.20:
        raise AssertionError(f"unexpected bright-yellow fixture stats: {yel_stats}")
    _expect_reject(mix_yel, "synthetic_12_bile_52_yellow", "qualifying acid yellow-green bile share")

    # 9. Codex Run 5: 12 valid bile + 52 opaque pink (147, 110, 117) (hue 349 deg, b > g) -> MUST FAIL (dark_carapace == 0, bile_share == 18.75%).
    mix_pink = _mix((147, 110, 117), valid_bile, 12)
    pink_stats = _measure_chorus_bile_pixels(mix_pink, "synthetic_12_bile_52_pink_147_110_117")
    if pink_stats["dark_carapace"] != 0 or pink_stats["non_carapace"] != 64 or abs(pink_stats["bile_share"] - 0.1875) > 1e-6:
        raise AssertionError(f"unexpected pink fixture stats: {pink_stats}")
    _expect_reject(mix_pink, "synthetic_12_bile_52_pink_147_110_117", "qualifying acid yellow-green bile share")

    # 10. Codex Run 5: 12 valid bile + 52 opaque near-neutral yellow (147, 145, 23) (hue 59 deg, val 0.576) -> MUST FAIL (dark_carapace == 0, bile_share == 18.75%).
    mix_nyel = _mix((147, 145, 23), valid_bile, 12)
    nyel_stats = _measure_chorus_bile_pixels(mix_nyel, "synthetic_12_bile_52_yellow_147_145_23")
    if nyel_stats["dark_carapace"] != 0 or nyel_stats["non_carapace"] != 64 or abs(nyel_stats["bile_share"] - 0.1875) > 1e-6:
        raise AssertionError(f"unexpected olive-yellow fixture stats: {nyel_stats}")
    _expect_reject(mix_nyel, "synthetic_12_bile_52_yellow_147_145_23", "qualifying acid yellow-green bile share")

    # 11. Codex Run 5: 64 opaque spring-green (108, 255, 181) (hue 150 deg, b > r) -> MUST FAIL (bile_share == 0.0%).
    sg = _solid((108, 255, 181), 8)
    sg_stats = _measure_chorus_bile_pixels(sg, "synthetic_spring_green_108_255_181")
    if sg_stats["bile"] != 0 or sg_stats["bile_share"] != 0.0 or sg_stats["emerald_share"] != 1.0:
        raise AssertionError(f"unexpected spring-green fixture stats: {sg_stats}")
    _expect_reject(sg, "synthetic_spring_green_108_255_181")

    # 11b. Codex Run 7: exact 8-bit sat=0.25 boundaries on 1-row (8/64 = 12.5%) red and emerald contamination
    #      must NOT round below 0.25 and must FAIL red/emerald share caps.
    mix_red25 = _mix(valid_bile, (136, 102, 102), 8)
    red25_stats = _measure_chorus_bile_pixels(mix_red25, "synthetic_exact_sat25_red_136_102_102")
    if red25_stats["red"] != 8 or abs(red25_stats["red_share"] - 0.125) > 1e-9:
        raise AssertionError(f"unexpected exact sat=0.25 red fixture stats: {red25_stats}")
    _expect_reject(mix_red25, "synthetic_exact_sat25_red_136_102_102", "red-blood pixel share")

    mix_em25 = _mix(valid_bile, (102, 136, 102), 8)
    em25_stats = _measure_chorus_bile_pixels(mix_em25, "synthetic_exact_sat25_emerald_102_136_102")
    if em25_stats["emerald"] != 8 or abs(em25_stats["emerald_share"] - 0.125) > 1e-9:
        raise AssertionError(f"unexpected exact sat=0.25 emerald fixture stats: {em25_stats}")
    _expect_reject(mix_em25, "synthetic_exact_sat25_emerald_102_136_102", "pure-emerald pixel share")

    # 12. Valid passing controls: solid acid yellow-green bile, exact inclusive 8-bit hue/sat boundaries
    #     (64.0 deg, 96.0 deg, sat=0.28), and dark weathered carapace paired with valid bile.
    s_acid = _validate_chorus_bile_pixels(_solid(valid_bile, 8), "synthetic_acid_140_190_20")
    s_bile = _validate_chorus_bile_pixels(_solid((65, 100, 15), 8), "synthetic_bile_65_100_15")
    if s_acid["bile_share"] != 1.0 or s_bile["bile_share"] != 1.0:
        raise AssertionError(f"unexpected accepted solid bile stats: {s_acid}, {s_bile}")

    # Codex Run 6 & 7: exact 8-bit inclusive hue boundaries 64.0 deg (238, 255, 0), 96.0 deg (118, 142, 102),
    # and exact sat=0.28 valid bile (155, 175, 126) (49/175 = 0.28, hue=84.49 deg).
    s_h64 = _validate_chorus_bile_pixels(_solid((238, 255, 0), 8), "synthetic_exact_hue64_238_255_0")
    if s_h64["bile_share"] != 1.0 or s_h64["emerald_share"] != 0.0:
        raise AssertionError(f"unexpected exact 64.0 deg boundary stats: {s_h64}")
    s_h96 = _validate_chorus_bile_pixels(_solid((118, 142, 102), 8), "synthetic_exact_hue96_118_142_102")
    if s_h96["bile_share"] != 1.0 or s_h96["emerald_share"] != 0.0:
        raise AssertionError(f"unexpected exact 96.0 deg boundary stats: {s_h96}")
    s_sat28 = _validate_chorus_bile_pixels(_solid((155, 175, 126), 8), "synthetic_exact_sat28_155_175_126")
    if s_sat28["bile_share"] != 1.0 or s_sat28["red_share"] != 0.0 or s_sat28["emerald_share"] != 0.0:
        raise AssertionError(f"unexpected exact sat=0.28 boundary stats: {s_sat28}")

    mix_valid = _solid(valid_bile, 8).reshape(-1, 4)
    mix_valid[:16, :3] = (52, 46, 6)    # shadowed dark weathered olive-brown carapace (val 0.204, hue 52 deg)
    mix_valid[16:32, :3] = (96, 84, 34) # lit weathered olive-brown carapace (val 0.376, hue 48 deg, sat 0.646)
    mix_valid = mix_valid.reshape(8, 8, 4)
    s_mix = _validate_chorus_bile_pixels(mix_valid, "synthetic_dark_carapace_plus_bile")
    if s_mix["dark_carapace"] != 32 or s_mix["non_carapace"] != 32 or s_mix["bile_share"] != 1.0:
        raise AssertionError(f"unexpected dark_carapace + bile passing stats: {s_mix}")


def _polygon_material_counts(objects, label: str) -> dict[str, int]:
    """Inspect actual polygon material assignments (mesh.materials[poly.material_index].name) for each object."""
    counts: dict[str, int] = {}
    for ob in objects:
        me = ob.data
        if me is None or not getattr(me, "polygons", None):
            raise AssertionError(f"{label}: {ob.name} has no mesh polygons")
        if len(me.materials) != 1:
            raise AssertionError(
                f"{label}: {ob.name} mesh {me.name} has {len(me.materials)} material slots (expected 1)"
            )
        face_mats = set()
        for poly in me.polygons:
            if poly.material_index < 0 or poly.material_index >= len(me.materials):
                raise AssertionError(f"{label}: {ob.name} polygon material_index {poly.material_index} out of range")
            mat = me.materials[poly.material_index]
            if mat is None:
                raise AssertionError(f"{label}: {ob.name} polygon resolved to None material")
            face_mats.add(mat.name)
        if len(face_mats) != 1:
            raise AssertionError(f"{label}: {ob.name} resolved to multiple face materials: {face_mats}")
        mname = next(iter(face_mats))
        counts[mname] = counts.get(mname, 0) + 1
    return counts


def check_scenes_and_shaders():
    with tempfile.TemporaryDirectory(prefix="death_3562_inspect_") as td, chdir(td):
        _check_scenes_and_shaders_in_cwd()


def _check_scenes_and_shaders_in_cwd():
    # 0. Verify AgX color management helper works cleanly on Blender 4.5.
    sc_cm = common.reset_scene(frame_end=16)
    vt, lk = common.configure_color_management(sc_cm)
    if vt != "AgX":
        raise AssertionError(f"Expected AgX view_transform on Blender 4.5, got {vt} (look={lk})")

    # 1. Sunward Crusade
    sun = build_sunward.build_scene_for_inspection()
    _assert_camera(sun["scene"], "sunward")
    if sun["domain_settings"].resolution_max != 192:
        raise AssertionError("sunward must default to Mantaflow res=192")
    # Issue 4580: noise_scale=0 so Mantaflow runs without wavelet turbulence (~4 min sim).
    # AAA Cycles volume supplies high-frequency detail at infinite procedural resolution.
    if ASSETS["death_sunward_core"]["noise_scale"] != 0:
        raise AssertionError("sunward spec must set noise_scale=0 (issue 4580 AAA Cycles supplies detail)")
    stypes = _shader_types(sun["material"])
    aaa_required = {"ShaderNodeVolumePrincipled", "ShaderNodeTexNoise", "ShaderNodeTexVoronoi", "ShaderNodeValToRGB"}
    if not aaa_required.issubset(stypes):
        raise AssertionError(f"sunward missing AAA Noise+Voronoi fire+soot sculpting nodes (issue 4580): {sorted(aaa_required - stypes)}")
    if len(sun["sources"]) < 14:
        raise AssertionError(f"sunward needs multi-jet sources, got {len(sun['sources'])}")
    sun_streaks = [o.name for o in bpy.data.objects if o.name.startswith("sunward_ember_")]
    if sun_streaks:
        raise AssertionError(f"sunward must not bake radial spark lines (Ryan Dec 10): {sun_streaks[:5]}")
    if not (10 <= len(sun["embers"]) <= 16):
        raise AssertionError(f"sunward expected 10..16 bold tumbling armor plates, got {len(sun['embers'])}")

    # 2. Ashfall Hullbreakers
    hb = build_hullbreaker.build_scene_for_inspection()
    _assert_camera(hb["scene"], "hullbreaker")
    if hb["domain_settings"].resolution_max != 192:
        raise AssertionError("hullbreaker must default to Mantaflow res=192")
    if ASSETS["death_hullbreaker_core"]["noise_scale"] != 0:
        raise AssertionError("hullbreaker spec must set noise_scale=0 (issue 4580 AAA Cycles supplies detail)")
    hb_streaks = [o.name for o in bpy.data.objects if o.name.startswith("hullbreaker_spark_")]
    if hb_streaks:
        raise AssertionError(f"hullbreaker must not bake radial spark lines (Ryan Dec 10): {hb_streaks[:5]}")
    if not (10 <= len(hb["sparks"]) <= 16):
        raise AssertionError(f"hullbreaker expected 10..16 bold tumbling slag hull plates, got {len(hb['sparks'])}")
    hb_stypes = _shader_types(hb["material"])
    if not aaa_required.issubset(hb_stypes):
        raise AssertionError(f"hullbreaker missing AAA Noise+Voronoi sculpting nodes (issue 4580): {sorted(aaa_required - hb_stypes)}")
    if hb["material"].node_tree.nodes.get("CookoffHeatWeight") is None:
        raise AssertionError("hullbreaker AAA material must keep the dual-bunker CookoffHeatWeight node (COOKOFF_HEAT_CURVE drives delayed secondary blowout)")

    # 3. Eclipse (NO Bezier spaghetti curves!)
    ec = build_eclipse.build_scene_for_inspection()
    _assert_camera(ec["scene"], "eclipse")
    curves = [o.name for o in bpy.data.objects if o.type == "CURVE"]
    if curves:
        raise AssertionError(f"eclipse must not use Bezier spaghetti curves, found: {curves}")
    if len(ec["shards"]) < 30:
        raise AssertionError(f"eclipse expected >=30 faceted obsidian shards, got {len(ec['shards'])}")
    if not ec["volume_objects"]:
        raise AssertionError("eclipse missing volumetric dark-matter mist")
    ec_streak_counts = _polygon_material_counts(ec["streaks"], "eclipse_streaks")
    if ec_streak_counts != {"eclipse_infall_white_mat": 12, "eclipse_infall_violet_mat": 24}:
        raise AssertionError(f"eclipse streak polygon materials mismatch: {ec_streak_counts}")
    ec["pose"](5)

    # 4. Glasswrights (true refractive jewel-toned Principled BSDF + Volume Absorption + Fresnel dispersion!)
    gw = build_glasswright.build_scene_for_inspection()
    _assert_camera(gw["scene"], "glasswright")
    if len(gw["shards"]) < 40 or len(gw["rays"]) < 12 or len(gw["dust"]) < 100 or not gw["volume_objects"]:
        raise AssertionError("glasswright missing shards, refraction glints, mist veil, or prism dust")
    gw_dust_counts = _polygon_material_counts(gw["dust"], "glasswright_dust")
    expected_gw_dust = {f"gw_dust_mat_{k}": (34 if k < 2 else 33) for k in range(6)}
    if gw_dust_counts != expected_gw_dust:
        raise AssertionError(f"glasswright dust polygon materials mismatch: {gw_dust_counts} != {expected_gw_dust}")
    shard_mat = gw["shards"][0].data.materials[0]
    gw_types = _shader_types(shard_mat)
    if not {"ShaderNodeBsdfPrincipled", "ShaderNodeVolumeAbsorption", "ShaderNodeLayerWeight"}.issubset(gw_types):
        raise AssertionError(f"glasswright must use refractive Principled BSDF + Volume Absorption + LayerWeight: {gw_types}")
    p_nodes = [n for n in shard_mat.node_tree.nodes if n.bl_idname == "ShaderNodeBsdfPrincipled"]
    if not p_nodes or p_nodes[0].inputs["Transmission Weight"].default_value < 0.7:
        raise AssertionError("glasswright shard shader must have high refractive Transmission Weight")
    gw["pose"](4)

    # 5. Chorus Rupture & Ichor (vacuum flash-frozen acid yellow-green bio-ice + dark olive-charcoal carapace;
    # ZERO red blood, ZERO metaball globules, ZERO smooth liquid droplets, ZERO bright white bone)
    def _assert_chorus_no_red_lights_or_white_bone(ctx, label: str):
        for lo in ctx["lights"]:
            r, g, b = lo.data.color
            if r > g * 1.15 and r > b * 1.4:
                raise AssertionError(f"{label}: light {lo.name} is red-dominant ({r:.2f}, {g:.2f}, {b:.2f})")
        for mat in ctx["materials"]:
            if any(tok in mat.name for tok in ("chitin", "horn_rib", "membrane", "husk")):
                if not (mat.use_nodes and mat.node_tree is not None):
                    raise AssertionError(f"{label}: dark carapace/horn material {mat.name} missing shader node tree")
                for n in mat.node_tree.nodes:
                    if n.bl_idname == "ShaderNodeValToRGB":
                        for el in n.color_ramp.elements:
                            r, g, b, _ = el.color
                            if max(r, g, b) > 0.10:
                                raise AssertionError(
                                    f"{label}: dark carapace/horn material {mat.name} has bright/pale ramp stop "
                                    f"({r:.3f}, {g:.3f}, {b:.3f}) > 0.10 (no white/chalky bone!)"
                                )
                            if r > g * 1.6 and r > 0.04:
                                raise AssertionError(
                                    f"{label}: material {mat.name} has crimson/red stop ({r:.3f}, {g:.3f}, {b:.3f})"
                                )
                    elif n.bl_idname == "ShaderNodeMix" and n.data_type == "RGBA":
                        r, g, b, _ = n.inputs[7].default_value
                        if max(r, g, b) > 0.10:
                            raise AssertionError(
                                f"{label}: dark carapace/horn material {mat.name} has bright/pale edge tint "
                                f"({r:.3f}, {g:.3f}, {b:.3f}) > 0.10 (no white/chalky bone!)"
                            )

    cr = build_chorus.build_scene_for_inspection(build_chorus.ASSET_RUPTURE, cpu_fast=True)
    _assert_camera(cr["scene"], "chorus_rupture")
    _assert_chorus_no_red_lights_or_white_bone(cr, "chorus_rupture")
    if len(bpy.data.metaballs) != 0:
        raise AssertionError(f"chorus_rupture must not use metaballs, found {len(bpy.data.metaballs)}")
    if len(cr["state"]["solids"]) < 60 or not cr["volume_objects"]:
        raise AssertionError(
            f"chorus_rupture missing dark carapace/horn/membrane + frozen bio-ice debris or mist: {len(cr['state']['solids'])}"
        )
    cr_drops = [ob.name for ob in cr["state"]["solids"] if ob.name.startswith(("chorus_aerosol_drop_", "chorus_ichor_drop_"))]
    if cr_drops:
        raise AssertionError(f"chorus_rupture must not bake radial dash-lines or droplets: {cr_drops[:5]}")
    cr_counts = _polygon_material_counts(cr["state"]["solids"], "chorus_rupture_solids")
    expected_cr = {
        "chorus_chitin_mat": 22,
        "chorus_horn_rib_mat": 12,
        "chorus_membrane_mat": 12,
        "chorus_cryo_ice_mat": 16,
        "chorus_frost_crust_mat": 12,
    }
    if cr_counts != expected_cr:
        raise AssertionError(f"chorus_rupture polygon materials mismatch: {cr_counts} != {expected_cr}")
    chitin_nodes = _shader_types(cr["materials"][0])
    if not {"ShaderNodeBsdfPrincipled", "ShaderNodeBump", "ShaderNodeTexVoronoi"}.issubset(chitin_nodes):
        raise AssertionError(f"chorus_rupture chitin shader missing cellular PBR nodes: {chitin_nodes}")
    ice_nodes = _shader_types(cr["materials"][3])
    if not {"ShaderNodeBsdfPrincipled", "ShaderNodeVolumeAbsorption", "ShaderNodeLayerWeight", "ShaderNodeTexVoronoi"}.issubset(ice_nodes):
        raise AssertionError(f"chorus_rupture cryo-ice shader missing crystalline ice nodes: {ice_nodes}")

    cr_base_obj = len(bpy.data.objects)
    cr_base_mesh = len(bpy.data.meshes)
    for fi in (0, 5, 10, 15):
        cr["pose"](fi)
        if len(bpy.data.objects) != cr_base_obj or len(bpy.data.meshes) != cr_base_mesh:
            raise AssertionError(
                f"chorus_rupture leaked datablocks at pose {fi}: "
                f"objects {len(bpy.data.objects)}!={cr_base_obj}, meshes {len(bpy.data.meshes)}!={cr_base_mesh}"
            )

    ci = build_chorus.build_scene_for_inspection(build_chorus.ASSET_ICHOR, cpu_fast=True)
    _assert_camera(ci["scene"], "chorus_ichor")
    _assert_chorus_no_red_lights_or_white_bone(ci, "chorus_ichor")
    if len(bpy.data.metaballs) != 0:
        raise AssertionError(f"chorus_ichor must not use metaball liquid blobs (Ryan Dec 10), found {len(bpy.data.metaballs)}")
    ci_old_drops = [ob.name for ob in ci["state"]["solids"] if ob.name.startswith(("chorus_ichor_drop_", "chorus_ichor_fluid"))]
    if ci_old_drops:
        raise AssertionError(f"chorus_ichor must not contain smooth liquid droplets/metaballs: {ci_old_drops[:5]}")
    for ob in ci["state"]["solids"]:
        if any(poly.use_smooth for poly in ob.data.polygons):
            raise AssertionError(f"chorus_ichor solid {ob.name} has smooth-shaded polygons (expected crisp faceted vacuum ice)")
    ci_counts = _polygon_material_counts(ci["state"]["solids"], "chorus_ichor_solids")
    expected_ci = {
        "chorus_bio_ice_mat": 88,      # 48 shards + 40 ice frost chips
        "chorus_frozen_crust_mat": 54, # 34 frozen bile-crust flakes + 20 crust frost chips
        "chorus_frosted_husk_mat": 24, # 24 dark smoked olive-charcoal spore husks
    }
    if ci_counts != expected_ci:
        raise AssertionError(f"chorus_ichor polygon materials mismatch: {ci_counts} != {expected_ci}")
    ci_ice_nodes = _shader_types(ci["materials"][0])
    if not {"ShaderNodeBsdfPrincipled", "ShaderNodeVolumeAbsorption", "ShaderNodeLayerWeight", "ShaderNodeTexVoronoi"}.issubset(ci_ice_nodes):
        raise AssertionError(f"chorus_ichor bio-ice shader missing crystalline ice nodes: {ci_ice_nodes}")
    base_obj_count = len(bpy.data.objects)
    base_mesh_count = len(bpy.data.meshes)
    for fi in (0, 5, 10, 15):
        ci["pose"](fi)
        if len(bpy.data.objects) != base_obj_count or len(bpy.data.meshes) != base_mesh_count:
            raise AssertionError(
                f"chorus_ichor leaked datablocks at pose {fi}: "
                f"objects {len(bpy.data.objects)}!={base_obj_count}, meshes {len(bpy.data.meshes)}!={base_mesh_count}"
            )

    # 6. Meridian Directorate (issue 4580: bold arcs + weld sparks only; no Mantaflow ozone orb).
    md = build_meridian.build_scene_for_inspection()
    _assert_camera(md["scene"], "meridian")
    if md["domain"] is not None or md["domain_settings"] is not None:
        raise AssertionError("meridian must have NO Mantaflow domain after issue 4580 (cyan ozone orb removed)")
    main_arcs = [a for a in md["arc_specs"] if a["level"] == 0]
    if len(main_arcs) < 4 or any(a["core"].data.bevel_depth < 0.015 for a in main_arcs):
        raise AssertionError("meridian primary arcs must keep the issue 4580 razor-sharp AAA core (bevel_depth >= 0.015)")
    forks = [a for a in md["arc_specs"] if a["level"] == 1]
    twigs = [a for a in md["arc_specs"] if a["level"] == 2]
    if len(forks) < 20:
        raise AssertionError(f"meridian expected >=20 secondary forks (5 per primary), got {len(forks)}")
    if len(twigs) < 20:
        raise AssertionError(f"meridian expected >=20 tertiary hairline twigs (issue 4580 proof), got {len(twigs)}")
    if len(md["sparks"]) < 50:
        raise AssertionError(f"meridian expected >=50 hot weld sparks, got {len(md['sparks'])}")

    # 7. Issue 4580 damage_vent: shared 4K rising-plume volumetric asset (standalone, not in ASSET_ORDER).
    dv = build_damage_vent.build_scene_for_inspection()
    _assert_camera(dv["scene"], "damage_vent", expected_scale=2.2)
    if dv["material"] is None or dv["domain"] is None:
        raise AssertionError("damage_vent must build a volumetric material + domain cube")
    for name in ("DamageVentPhase", "DamageVentHeight", "DamageVentDensity", "DamageVentHotDensity"):
        if dv["material"].node_tree.nodes.get(name) is None:
            raise AssertionError(f"damage_vent material missing {name} drive node")

    print("PASS scene_and_shader_audit: all 7 Stage-1 assets + damage_vent verified", flush=True)


def check_fast_cpu_sanity_renders():
    """Render one fast 64px samples=2 CPU sanity frame per asset in TEMP only, proving zero crashes."""
    with tempfile.TemporaryDirectory(prefix="death_3562_selftest_") as td:
        tmp = pathlib.Path(td)
        results = {}
        # Run 1 peak frame per asset at 64px samples=2 (Mantaflow res=24 for <2s CPU sim!).
        jobs = [
            ("death_sunward_core", lambda: build_sunward.run(tmp, phase="all", tile=64, samples=2, resolution=24, cpu=True, frame_indices=[5])),
            ("death_hullbreaker_core", lambda: build_hullbreaker.run(tmp, phase="all", tile=64, samples=2, resolution=24, cpu=True, frame_indices=[5])),
            ("death_eclipse_void", lambda: build_eclipse.run(tmp, phase="all", tile=64, samples=2, cpu=True, frame_indices=[5])),
            ("death_glasswright_shatter", lambda: build_glasswright.run(tmp, phase="all", tile=64, samples=2, cpu=True, frame_indices=[4])),
            ("death_chorus_rupture", lambda: build_chorus.run("death_chorus_rupture", tmp, phase="all", tile=64, samples=2, cpu=True, frame_indices=[0, 5, 15])),
            ("death_chorus_ichor", lambda: build_chorus.run("death_chorus_ichor", tmp, phase="all", tile=64, samples=2, cpu=True, frame_indices=[0, 5, 15])),
            ("death_meridian_arc_blast", lambda: build_meridian.run(tmp, phase="all", tile=64, samples=2, cpu=True, frame_indices=[4])),
        ]
        for asset_key, fn in jobs:
            rec = fn()
            peak_idx = 4 if asset_key in ("death_glasswright_shatter", "death_meridian_arc_blast") else 5
            sampled_indices = (0, 5, 15) if asset_key in ("death_chorus_rupture", "death_chorus_ichor") else (peak_idx,)
            frame_data: dict[int, tuple[np.ndarray, dict]] = {}
            for fi in sampled_indices:
                img_path = tmp / asset_key / f"lit_{fi:02d}.png"
                if not img_path.is_file():
                    raise AssertionError(f"{asset_key}: missing CPU sanity render {img_path}")
                arr_fi = np.array(Image.open(img_path).convert("RGBA"), dtype=np.uint8)
                metrics_fi = quality_gate.measure_frame(arr_fi)
                frame_data[fi] = (arr_fi, metrics_fi)
                for ch in ASSETS[asset_key]["channels"]:
                    if ch in ("normal", "roughness"):
                        aux = tmp / asset_key / f"{ch}_{fi:02d}.png"
                        if not aux.is_file():
                            raise AssertionError(f"{asset_key}: missing f{fi:02d} aux pass {aux.name}")

            peak_arr, peak_metrics = frame_data[peak_idx]
            min_cpu_area = min(0.08, float(ASSETS[asset_key].get("min_peak_area_fill", 0.08)) * 0.75)
            if peak_metrics["max_alpha"] < 150 or peak_metrics["bbox_fill"] < 0.35 or peak_metrics["area_fill"] < min_cpu_area:
                raise AssertionError(f"{asset_key}: CPU sanity frame f{peak_idx:02d} looks empty or dot-like: {peak_metrics}")
            if peak_metrics["border_max_alpha"] > 24:
                raise AssertionError(f"{asset_key}: CPU sanity frame f{peak_idx:02d} clipped border: {peak_metrics}")

            if asset_key in ("death_chorus_rupture", "death_chorus_ichor"):
                # Verify zero orphan aux-pass override materials leaked across the 3 rendered frames.
                orphan_aux = [mat.name for mat in bpy.data.materials if mat.name.startswith(("pick_a_norm_", "pick_a_rough_"))]
                if orphan_aux:
                    raise AssertionError(f"{asset_key}: render_mesh_aux_passes leaked override materials: {orphan_aux}")
                expected_mats = 6 if asset_key == "death_chorus_rupture" else 4
                if len(bpy.data.materials) != expected_mats:
                    raise AssertionError(
                        f"{asset_key}: unexpected material count after 3 rendered frames "
                        f"({len(bpy.data.materials)} != {expected_mats}): {[mat.name for mat in bpy.data.materials]}"
                    )

                # Chorus Run 4 guard: explicit per-pixel acid yellow-green bile validation
                # plus zero border alpha across ALL THREE sampled frames (f00 >= 0.80, f05 >= 0.80, f15 >= 0.70).
                if peak_metrics["border_max_alpha"] != 0:
                    raise AssertionError(f"{asset_key}: peak sanity frame f{peak_idx:02d} touched tile border: {peak_metrics}")
                b5 = _validate_chorus_bile_pixels(peak_arr, f"{asset_key} f{peak_idx:02d}", min_bile_share=0.80)
                print(
                    f"BILE_PIXELS {asset_key} f{peak_idx:02d}: bile={b5['bile']}/{b5['non_carapace']} ({b5['bile_share']*100:.1f}%) "
                    f"dark_cap={b5['dark_carapace']}/{b5['vis']} ({b5['dark_carapace_share']*100:.1f}%) "
                    f"red={b5['red']} ({b5['red_share']*100:.2f}%) em={b5['emerald']} ({b5['emerald_share']*100:.2f}%)",
                    flush=True,
                )
                for extra_i, min_share in ((0, 0.80), (15, 0.70)):
                    arr_e, em = frame_data[extra_i]
                    if em["border_max_alpha"] != 0:
                        raise AssertionError(f"{asset_key}: f{extra_i:02d} touched tile border (need border_max_alpha == 0): {em}")
                    be = _validate_chorus_bile_pixels(
                        arr_e,
                        f"{asset_key} f{extra_i:02d}",
                        min_bile_share=min_share,
                    )
                    print(
                        f"BILE_PIXELS {asset_key} f{extra_i:02d}: bile={be['bile']}/{be['non_carapace']} ({be['bile_share']*100:.1f}%) "
                        f"dark_cap={be['dark_carapace']}/{be['vis']} ({be['dark_carapace_share']*100:.1f}%) "
                        f"red={be['red']} ({be['red_share']*100:.2f}%) em={be['emerald']} ({be['emerald_share']*100:.2f}%)",
                        flush=True,
                    )
                    if asset_key == "death_chorus_rupture" and extra_i == 0:
                        # Regression guard (PR #3596 Codex sol finding): opening f00 must fill >= 55% and < 96% with zero border touch.
                        if em["max_alpha"] < 150 or em["bbox_fill"] < 0.55 or em["bbox_fill"] >= 0.96 or em["area_fill"] < 0.08:
                            raise AssertionError(
                                f"{asset_key}: opening f00 framing out of bounds (need 0.55 <= bbox_fill < 0.96): {em}"
                            )
                        print(
                            f"SANITY_FRAME {asset_key} f00: bbox={em['bbox_fill']*100:.1f}% area={em['area_fill']*100:.1f}% "
                            f"maxA={em['max_alpha']} borderA={em['border_max_alpha']} luma95={em['luma_p95']:.1f}",
                            flush=True,
                        )
            results[asset_key] = dict(
                bbox=peak_metrics["bbox_fill"],
                area=peak_metrics["area_fill"],
                maxA=peak_metrics["max_alpha"],
                borderA=peak_metrics["border_max_alpha"],
            )
            print(
                f"SANITY_FRAME {asset_key}: bbox={peak_metrics['bbox_fill']*100:.1f}% area={peak_metrics['area_fill']*100:.1f}% "
                f"maxA={peak_metrics['max_alpha']} borderA={peak_metrics['border_max_alpha']} luma95={peak_metrics['luma_p95']:.1f}",
                flush=True,
            )

        # Direct per-frame material-count stability assertion across multiple render_mesh_aux_passes calls.
        aux_dir = tmp / "aux_mat_leak_probe"
        aux_dir.mkdir(parents=True, exist_ok=True)
        for ak in (build_chorus.ASSET_RUPTURE, build_chorus.ASSET_ICHOR):
            ctx = build_chorus.build_scene_for_inspection(ak, cpu_fast=True)
            sc = ctx["scene"]
            common.setup_cycles(sc, 32, cpu=True, samples=2, denoise=False, seed=3562)
            base_mat_count = len(bpy.data.materials)
            base_mat_names = {m.name for m in bpy.data.materials}
            for fi in (0, 5):
                ctx["pose"](fi)
                common.render_mesh_aux_passes(
                    sc,
                    aux_dir,
                    fi,
                    ASSETS[ak]["channels"],
                    solid_objects=ctx["state"]["solids"],
                    volume_objects=ctx["volume_objects"],
                    roughness_by_obj=ctx["state"]["rough_map"],
                )
                cur_names = {m.name for m in bpy.data.materials}
                if len(bpy.data.materials) != base_mat_count or cur_names != base_mat_names:
                    raise AssertionError(
                        f"{ak} aux pass leaked materials at f{fi:02d}: "
                        f"{len(bpy.data.materials)}!={base_mat_count}, extra={sorted(cur_names - base_mat_names)}"
                    )
    print(f"PASS cpu_sanity_renders: all {len(results)} assets rendered cleanly at 64px samples=2 in TEMP", flush=True)


def check_anti_stub_gate_and_packer():
    """Verify anti-stub rejections (cpu-smoke, placeholder, 1% dots, clipped edges) and valid packing."""
    # 1. Must reject cpu-smoke and placeholder manifests in production mode.
    bad_smoke = dict(mode="cpu-smoke", status="baked_gpu", records={"death_sunward_core": dict(mode="cpu-smoke", backend="CPU", device=["CPU"], tile=512, resolution=192, noise_scale=2)})
    if not quality_gate.validate_manifest_provenance(bad_smoke, allow_cpu_selftest=False):
        raise AssertionError("Quality gate failed to reject cpu-smoke manifest!")

    bad_placeholder = dict(mode="optix-full", status="placeholder", records={"death_chorus_ichor": dict(mode="optix-full", status="placeholder", backend="OPTIX", device=["RTX 5080"], tile=512)})
    if not quality_gate.validate_manifest_provenance(bad_placeholder, allow_cpu_selftest=False):
        raise AssertionError("Quality gate failed to reject placeholder status!")

    # 2. Must reject 1% dot frames.
    tile = 64
    dot_frames = []
    for _ in range(16):
        a = np.zeros((tile, tile, 4), dtype=np.uint8)
        a[30:34, 30:34] = (255, 255, 255, 255)  # ~0.4% dot!
        dot_frames.append(a)
    rep_dot = quality_gate.evaluate_asset_frames("death_sunward_core", dot_frames, allow_cpu_selftest=True)
    if rep_dot["pass"]:
        raise AssertionError("Quality gate failed to reject 0.4% dot frames!")

    # 3. Must accept well-framed evolving synthetic frames and pack <=720px strips + 1:1 crops.
    with tempfile.TemporaryDirectory(prefix="death_3562_packtest_") as td:
        tmp = pathlib.Path(td)
        src = tmp / "bake"
        dst = tmp / "pack"
        (src / "death_sunward_core").mkdir(parents=True)
        yy, xx = np.indices((tile, tile))
        cx = cy = (tile - 1) * 0.5
        rr = np.hypot(xx - cx, yy - cy) / (tile * 0.5)
        for i in range(16):
            rad = 0.25 + 0.45 * math.sin((i + 1) / 16.0 * math.pi)
            alpha = np.clip(1.0 - (rr / max(rad, 0.05)) ** 2.2, 0.0, 1.0)
            arr = np.zeros((tile, tile, 4), dtype=np.uint8)
            arr[:, :, 0] = np.uint8(np.clip(240 * alpha, 0, 255))
            arr[:, :, 1] = np.uint8(np.clip(170 * alpha, 0, 255))
            arr[:, :, 2] = np.uint8(np.clip(80 * alpha, 0, 255))
            arr[:, :, 3] = np.uint8(np.clip(alpha * 255, 0, 255))
            Image.fromarray(arr, mode="RGBA").save(src / "death_sunward_core" / f"lit_{i:02d}.png")
        bake_json = dict(
            mode="cpu-selftest",
            status="selftest_cpu",
            records={
                "death_sunward_core": dict(
                    asset="death_sunward_core", mode="cpu-selftest", status="selftest_cpu",
                    backend="CPU", device=["CPU"], resolution=24, noise_scale=0, tile=tile, samples=2,
                )
            },
        )
        (src / "bake.json").write_text(json.dumps(bake_json, indent=2), encoding="utf-8")
        manifest = pack_and_sheets.pack_all(src, dst, assets_arg="death_sunward_core", allow_cpu_selftest=True)
        strip_h = manifest["assets"]["death_sunward_core"]["contact_strip"]["height"]
        if strip_h > MAX_CONTACT_STRIP_HEIGHT:
            raise AssertionError(f"Strip height {strip_h} > {MAX_CONTACT_STRIP_HEIGHT}")
        crop_sheet_h = manifest["assets"]["death_sunward_core"]["native_crops"]["sheet"]["height"]
        if crop_sheet_h > MAX_CONTACT_STRIP_HEIGHT:
            raise AssertionError(f"1:1 crop sheet height {crop_sheet_h} > {MAX_CONTACT_STRIP_HEIGHT}")
    print("PASS anti_stub_gate_and_packer: rejected cpu-smoke/placeholder/dots, verified <=720px strips", flush=True)


def check_advect_scale_invariant():
    """Issue 4580 Neon R1: Sunward and Hullbreaker advect_val must stay in [0.75, 1.05] and
    monotonically decrease across the 16 frames. The old `i * 0.055` sent frame 0 to zero,
    which evaluated every 3D Noise + Voronoi node at origin and produced a flat 88% beige blob.
    """
    import inspect
    for name, module in (("sunward", build_sunward), ("hullbreaker", build_hullbreaker)):
        src = inspect.getsource(module.run)
        # Match the exact assignment pattern so an explanatory comment that quotes the broken
        # formula inside backticks cannot false-positive.
        if "advect_val.outputs[0].default_value = i * 0.055" in src:
            raise AssertionError(
                f"{name} run() still assigns the broken ramp AdvectScale; "
                "frame 0 would evaluate 3D Noise/Voronoi at origin (flat beige blob). See issue 4580 Neon R1."
            )
        if "advect_val.outputs[0].default_value = 1.0 - 0.16 * (i / 15.0)" not in src:
            raise AssertionError(
                f"{name} run() must assign advect_val from `1.0 - 0.16 * (i / 15.0)` "
                "(ported from bake_aaa_proof.py:659). See issue 4580 Neon R1."
            )
    # Confirm the mathematical invariant: monotonically decreasing in [0.75, 1.05].
    vals = [1.0 - 0.16 * (i / 15.0) for i in range(16)]
    for i in range(15):
        if not (vals[i + 1] < vals[i]):
            raise AssertionError(f"AdvectScale formula not monotonically decreasing at i={i}: {vals[i]} -> {vals[i + 1]}")
    if not (0.75 <= min(vals) and max(vals) <= 1.05):
        raise AssertionError(f"AdvectScale formula out of [0.75, 1.05] range: min={min(vals):.4f}, max={max(vals):.4f}")
    print(
        f"PASS advect_scale_invariant: Sunward + Hullbreaker use `1.0 - 0.16*(i/15)` "
        f"[{min(vals):.3f}, {max(vals):.3f}] monotonic",
        flush=True,
    )


def main():
    t0 = time.monotonic()
    _check_chorus_pixel_hue_validator_unit()
    check_advect_scale_invariant()
    check_scenes_and_shaders()
    check_fast_cpu_sanity_renders()
    check_anti_stub_gate_and_packer()
    print(f"PASS selftest_3562: all checks green in {time.monotonic() - t0:.2f}s", flush=True)


if __name__ == "__main__":
    main()
