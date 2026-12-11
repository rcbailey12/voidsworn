"""Deterministic high-precision generator for Voidsworn battle sky assets (issue #2662, R517; issue #3635).

Synthesizes:
  1. Five 4096 x 2048 linear float32 master galaxy plates, each exported with sRGB emission +
     triangular dither + dust-only linear alpha at 2048x1024, 1024x512, and 512x256 with a
     true elliptical zero-edge fade (exact 0 in the outer 4% border ring, issue #3120):
       - p1_galaxy_{2048,1024,512}.png   : Inclined grand-design spiral (Hubble M81 / NGC 4414)
       - p2_sombrero_{2048,1024,512}.png : Edge-on dust-lane Sombrero (Hubble M104 / NGC 4565)
       - p3_barred_{2048,1024,512}.png   : Barred spiral (Hubble NGC 1300 / NGC 1672)
       - p4_elliptical_{2048,1024,512}.png: Golden elliptical spheroid (Hubble M87 / M60, zero arms)
       - p5_dwarf_{2048,1024,512}.png    : Irregular dwarf nebula (LMC / NGC 4449 style)
  2. A 1024 x 1024 seamless tileable linear RGBA8 polar accretion disc detail map
     (hs_disc_detail.png) shared by the Hollow Sun sky shader:
       - R: fine azimuthally sheared plasma filaments
       - G: broad sheared turbulent eddies
       - B: crisp dark magnetic / dust absorption lanes
       - A: high-frequency micro-filaments for 4K close-ups

Run:
  python godot/world/sky/gen_sky_assets.py [--preview PATH] [--plates LIST] [--new-only] [--contact-sheet PATH]
"""

import argparse
from pathlib import Path
import numpy as np
from PIL import Image


def tileable_fbm(h: int, w: int, base_y: int, base_x: int, octaves: int,
                 persistence: float, rng: np.random.Generator) -> np.ndarray:
    """Periodic 2D value-noise FBM with quintic smoothstep for zero grid-axis artifacts."""
    acc = np.zeros((h, w), dtype=np.float32)
    amp = 1.0
    norm = 0.0
    yy = np.arange(h, dtype=np.float32) / h
    xx = np.arange(w, dtype=np.float32) / w
    for oct_i in range(octaves):
        gy = min(h, base_y * (1 << oct_i))
        gx = min(w, base_x * (1 << oct_i))
        grid = rng.random((gy, gx), dtype=np.float32)
        fy = yy * gy
        fx = xx * gx
        y0 = np.floor(fy).astype(np.int32) % gy
        x0 = np.floor(fx).astype(np.int32) % gx
        y1 = (y0 + 1) % gy
        x1 = (x0 + 1) % gx
        ty = fy - np.floor(fy)
        tx = fx - np.floor(fx)
        sy = (ty * ty * ty * (ty * (ty * 6.0 - 15.0) + 10.0))[:, None]
        sx = (tx * tx * tx * (tx * (tx * 6.0 - 15.0) + 10.0))[None, :]
        c00 = grid[y0[:, None], x0[None, :]]
        c10 = grid[y0[:, None], x1[None, :]]
        c01 = grid[y1[:, None], x0[None, :]]
        c11 = grid[y1[:, None], x1[None, :]]
        val = (c00 * (1.0 - sx) + c10 * sx) * (1.0 - sy) + (c01 * (1.0 - sx) + c11 * sx) * sy
        acc += val * amp
        norm += amp
        amp *= persistence
    return acc / max(norm, 1e-6)


def smoothstep(edge0: float, edge1: float, x: np.ndarray) -> np.ndarray:
    t = np.clip((x - edge0) / (edge1 - edge0), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def linear_to_srgb(x: np.ndarray) -> np.ndarray:
    x = np.clip(x, 0.0, 1.0)
    return np.where(x <= 0.0031308, x * 12.92, 1.055 * np.power(np.maximum(x, 1e-8), 1.0 / 2.4) - 0.055)


def downsample_box2(arr: np.ndarray) -> np.ndarray:
    """Exact 2x2 area downsample in linear light."""
    h, w, c = arr.shape
    return arr.reshape(h // 2, 2, w // 2, 2, c).mean(axis=(1, 3))


def save_dithered_rgba8(linear_rgba: np.ndarray, out_path: Path, srgb_rgb: bool, seed: int) -> None:
    """Quantize linear RGBA float32 to RGBA8 with triangular dither to prevent gradient banding."""
    rng = np.random.default_rng(seed)
    h, w, _ = linear_rgba.shape
    out = np.empty((h, w, 4), dtype=np.float32)
    if srgb_rgb:
        out[..., :3] = linear_to_srgb(linear_rgba[..., :3])
    else:
        out[..., :3] = np.clip(linear_rgba[..., :3], 0.0, 1.0)
    out[..., 3] = np.clip(linear_rgba[..., 3], 0.0, 1.0)
    tpdf = (rng.random((h, w, 4), dtype=np.float32) + rng.random((h, w, 4), dtype=np.float32) - 1.0) / 255.0
    if srgb_rgb:
        active = (linear_rgba[..., 3] > 1e-5) | (linear_rgba[..., :3].max(axis=-1) > 1e-5)
        tpdf *= active[..., None]
    q = np.clip(np.floor(out * 255.0 + 0.5 + tpdf * 255.0), 0.0, 255.0).astype(np.uint8)
    Image.fromarray(q, mode="RGBA").save(out_path, optimize=True)


# How much of the disc the plate frames (issue 3120). 0.55 zoomed in so far that the halo
# was still bright at the export edge, and the sky drew that edge as a glowing rectangle.
FRAME_SCALE = 0.82
# The plate ends in an ellipse inscribed in the 2:1 box: everything at or past FADE_END
# (in box units, 1.0 = the edge midpoints) is exactly black and fully clear.
FADE_START, FADE_END = 0.30, 0.90
# Outer border ring, as a share of each side, that must stay exactly (0, 0, 0, 0).
BORDER_SHARE = 0.04


def border_ring_peak(img: np.ndarray, share: float = BORDER_SHARE) -> float:
    """Largest channel value in the outer ring of an (H, W, C) image."""
    h, w = img.shape[:2]
    by, bx = max(1, int(np.ceil(h * share))), max(1, int(np.ceil(w * share)))
    ring = np.concatenate([img[:by].ravel(), img[-by:].ravel(), img[:, :bx].ravel(), img[:, -bx:].ravel()])
    return float(ring.max())


def build_p1_galaxy(out_dir: Path, preview_path: Path | None = None) -> None:
    """Author a 4096 x 2048 linear master of P1 and export 2048x1024, 1024x512 and 512x256."""
    W, H = 4096, 2048
    rng = np.random.default_rng(266201)

    # Reframe at master resolution so the visible arms fill the plate, not a padded sub-image.
    frame_x = np.linspace(-1.0, 1.0, W, dtype=np.float32)[None, :]
    frame_y = np.linspace(-1.0, 1.0, H, dtype=np.float32)[:, None]
    x, y = frame_x * np.float32(FRAME_SCALE), frame_y * np.float32(FRAME_SCALE)

    # Gentle -7 degree roll inside the 2:1 box
    roll = np.deg2rad(-7.0)
    cr, sr = np.float32(np.cos(roll)), np.float32(np.sin(roll))
    xr = x * cr - (y * 0.5) * sr
    yr = x * sr + (y * 0.5) * cr

    # Inclined ~58 degrees: minor axis compressed to 0.44 of major axis
    incl_aspect = np.float32(0.45)
    xd = xr / np.float32(0.58)
    yd = yr / np.float32(0.58 * incl_aspect)
    r_disc = np.sqrt(xd * xd + yd * yd + np.float32(1e-7))

    # 3D oblate bulge (rounder than thin disc: aspect 0.72)
    xb = xr / np.float32(0.58)
    yb = yr / np.float32(0.58 * 0.72)
    r_bulge = np.sqrt(xb * xb + yb * yb + np.float32(1e-7))

    print("  [P1] generating multi-scale organic turbulence at 4096x2048...")
    n_warp_a = tileable_fbm(H, W, 6, 12, 5, 0.54, rng) - 0.5
    n_warp_b = tileable_fbm(H, W, 8, 16, 5, 0.54, rng) - 0.5
    n_clump = tileable_fbm(H, W, 18, 36, 6, 0.56, rng)
    n_fine = tileable_fbm(H, W, 56, 112, 4, 0.55, rng)
    n_dust_a = tileable_fbm(H, W, 18, 36, 6, 0.56, rng)
    n_dust_b = tileable_fbm(H, W, 36, 72, 5, 0.55, rng)

    # Subtle organic warp so spiral arms feel natural while staying clearly readable
    warp_k = np.float32(0.085) * smoothstep(0.06, 0.30, r_disc) * (1.0 - smoothstep(0.75, 1.15, r_disc))
    xw = xd + n_warp_a * warp_k
    yw = yd + n_warp_b * warp_k
    rw = np.sqrt(xw * xw + yw * yw + np.float32(1e-7))
    tw = np.arctan2(yw, xw)

    # Grand-design M81/NGC 4414 logarithmic spiral (2 sweeping main arms + inter-arm spurs)
    log_r = np.log(rw + np.float32(0.055))
    # Pitch ~17 deg -> winding k = 3.55 gives ~1.4 elegant turns across the visible disc
    phase2 = 2.0 * tw - np.float32(3.55) * log_r + n_warp_a * np.float32(0.85)
    phase4 = 4.0 * tw - np.float32(6.90) * log_r + n_warp_b * np.float32(1.15)
    phase6 = 6.0 * tw - np.float32(10.2) * log_r + (n_clump - 0.5) * np.float32(1.4)

    # Clean, bright sweeping arms with flocculent filament structure
    arm_main = np.power(np.clip(0.5 + 0.5 * np.cos(phase2), 0.0, 1.0), np.float32(1.9))
    arm_core_ridge = np.power(np.clip(0.5 + 0.5 * np.cos(phase2), 0.0, 1.0), np.float32(5.5))
    arm_spur = np.power(np.clip(0.5 + 0.5 * np.cos(phase4 + np.float32(0.65)), 0.0, 1.0), np.float32(2.6))
    arm_feather = np.power(np.clip(0.5 + 0.5 * np.cos(phase6 + np.float32(1.2)), 0.0, 1.0), np.float32(3.5))

    clump_mod = np.float32(0.45) + np.float32(0.75) * smoothstep(0.24, 0.80, n_clump)
    fine_mod = np.float32(0.70) + np.float32(0.55) * n_fine

    env_inner = smoothstep(0.05, 0.20, rw)
    env_outer = np.exp(-np.power(rw / np.float32(0.54), np.float32(1.95)))
    # Elliptical envelope, never a box: a box mask cut the still-glowing halo along four
    # straight lines (issue 3120). The squared tail eases the halo into black space.
    r_box = np.sqrt(frame_x * frame_x + frame_y * frame_y)
    plate_fade = (1.0 - smoothstep(FADE_START, FADE_END, r_box)) ** 2

    # Diffuse stellar disc continuum + sweeping luminous spiral arms (higher arm-to-interarm contrast)
    disc_cont = np.exp(-rw * np.float32(3.35)) * np.float32(0.32) * (0.85 + 0.30 * n_clump)
    arms_density = env_inner * env_outer * (
        arm_main * np.float32(1.10)
        + arm_core_ridge * np.float32(0.72)
        + arm_spur * np.float32(0.34)
        + arm_feather * np.float32(0.14)
    ) * clump_mod * fine_mod

    # Razor-thin branching dark dust lanes hugging the INNER concave side of the bright arms
    # Sharp ridge profile so lanes slice cleanly WITHOUT muddying the bright blue arms!
    dust_band2 = np.power(np.clip(0.5 + 0.5 * np.cos(phase2 + np.float32(0.52)), 0.0, 1.0), np.float32(13.0))
    dust_band4 = np.power(np.clip(0.5 + 0.5 * np.cos(phase4 + np.float32(1.10)), 0.0, 1.0), np.float32(15.0))
    ridge_a = np.power(np.clip(1.0 - np.abs(n_dust_a * np.float32(2.0) - np.float32(1.0)), 0.0, 1.0), np.float32(3.2))
    ridge_b = np.power(np.clip(1.0 - np.abs(n_dust_b * np.float32(2.0) - np.float32(1.0)), 0.0, 1.0), np.float32(2.6))
    dust_veins = (ridge_a * np.float32(0.70) + ridge_b * np.float32(0.55)) * smoothstep(0.28, 0.72, n_clump)

    # Near-side tilt: yd > 0 is the lower (closer) half of the disc slicing across the lower bulge
    near_side = smoothstep(-0.18, 0.25, yd)
    dust_env = smoothstep(0.05, 0.14, rw) * (1.0 - smoothstep(0.52, 0.86, rw))
    tau_dust = dust_env * (
        (dust_band2 * np.float32(2.4) + dust_band4 * np.float32(0.9)) * (np.float32(0.35) + dust_veins * np.float32(1.35))
        * (np.float32(0.55) + np.float32(0.75) * near_side)
        + near_side * np.exp(-np.power((rw - np.float32(0.20)) / np.float32(0.065), np.float32(2.0))) * ridge_a * np.float32(1.65)
    )

    # Central bulge: warm 4200K golden-ivory Sersic core + soft exponential outer halo
    bulge_nuc = np.exp(-np.power(r_bulge / np.float32(0.032), np.float32(0.90))) * np.float32(1.75)
    bulge_mid = np.exp(-np.power(r_bulge / np.float32(0.120), np.float32(1.08))) * np.float32(0.76)
    halo_soft = np.exp(-r_bulge / np.float32(0.32)) * np.float32(0.035) * (0.68 + 0.32 * n_clump)

    # Four-zone astrophysical colours (linear RGB)
    col_nucleus = np.array([1.00, 0.96, 0.87], dtype=np.float32)
    col_bulge = np.array([1.00, 0.84, 0.58], dtype=np.float32)
    col_inner_arm = np.array([0.92, 0.89, 0.83], dtype=np.float32)
    col_outer_arm = np.array([0.67, 0.71, 0.82], dtype=np.float32)
    col_halo = np.array([0.65, 0.62, 0.72], dtype=np.float32)

    arm_blue = smoothstep(0.14, 0.54, rw)[..., None]
    arm_col = col_inner_arm * (1.0 - arm_blue) + col_outer_arm * arm_blue

    rgb = np.zeros((H, W, 3), dtype=np.float32)
    rgb += bulge_nuc[..., None] * col_nucleus
    rgb += bulge_mid[..., None] * col_bulge
    rgb += disc_cont[..., None] * (col_bulge * np.float32(0.50) + col_outer_arm * np.float32(0.50))
    rgb += arms_density[..., None] * arm_col * np.float32(0.88)
    rgb += halo_soft[..., None] * col_halo

    # Wavelength-dependent dust extinction (carves crisp dark warm-brown veins across arms and lower bulge)
    # Near-side dust absorbs bulge + disc; far-side dust absorbs disc cleanly
    dust_weight = np.float32(0.45) + np.float32(0.55) * near_side
    rgb[..., 0] *= np.exp(-tau_dust * np.float32(0.92) * dust_weight)
    rgb[..., 1] *= np.exp(-tau_dust * np.float32(1.28) * dust_weight)
    rgb[..., 2] *= np.exp(-tau_dust * np.float32(1.72) * dust_weight)

    # Stamp discrete pinpoint OB star associations and delicate coral-rose H-II knots
    print("  [P1] stamping discrete OB star clusters and H-II knots...")

    def stamp_knots(count: int, prob_map: np.ndarray, col_a: np.ndarray, col_b: np.ndarray,
                    r_min: float, r_max: float, lum_min: float, lum_max: float, seed_off: int) -> None:
        krng = np.random.default_rng(266201 + seed_off)
        p_flat = prob_map.ravel()
        p_sum = float(p_flat.sum())
        if p_sum <= 1e-6:
            return
        cdf = np.cumsum(p_flat / p_sum)
        u = krng.random(count)
        idxs = np.searchsorted(cdf, u)
        ys = idxs // W
        xs = idxs % W
        for i in range(count):
            cy = int(ys[i])
            cx = int(xs[i])
            rad = float(krng.uniform(r_min, r_max))
            span = int(np.ceil(rad * 3.5))
            y0 = max(0, cy - span)
            y1 = min(H, cy + span + 1)
            x0 = max(0, cx - span)
            x1 = min(W, cx + span + 1)
            dy = (np.arange(y0, y1, dtype=np.float32) - cy)[:, None]
            dx = (np.arange(x0, x1, dtype=np.float32) - cx)[None, :]
            d2 = (dx * dx + (dy / 0.72) ** 2) / (rad * rad)
            prof = np.exp(-d2 * np.float32(1.6))
            lum = float(krng.uniform(lum_min, lum_max)) * float(krng.power(0.38))
            mix_t = float(krng.random())
            c = col_a * (1.0 - mix_t) + col_b * mix_t
            rgb[y0:y1, x0:x1, :] += (prof * np.float32(lum))[..., None] * c

    # Keep discrete blue and coral knots out of the warm, smooth nucleus.
    knot_zone = smoothstep(0.12, 0.29, r_bulge) * plate_fade
    ob_prob = np.maximum(arms_density - np.float32(0.10), np.float32(0.0)) ** 2 * np.exp(-tau_dust * np.float32(1.2)) * knot_zone
    stamp_knots(
        count=2200,
        prob_map=ob_prob,
        col_a=np.array([0.71, 0.83, 0.98], dtype=np.float32),
        col_b=np.array([0.94, 0.97, 1.00], dtype=np.float32),
        r_min=1.3, r_max=4.2, lum_min=0.35, lum_max=1.30, seed_off=17,
    )
    stamp_knots(
        count=800,
        prob_map=ob_prob * smoothstep(0.18, 0.55, rw),
        col_a=np.array([0.78, 0.88, 1.00], dtype=np.float32),
        col_b=np.array([1.00, 0.97, 0.92], dtype=np.float32),
        r_min=0.9, r_max=2.2, lum_min=0.55, lum_max=1.70, seed_off=29,
    )
    # Sparse coral-rose H-II star-forming knots tucked right where arms meet dust lanes
    hii_prob = np.maximum(arms_density, np.float32(0.0)) * smoothstep(0.06, 0.48, tau_dust) * smoothstep(0.14, 0.34, rw) * knot_zone
    stamp_knots(
        count=320,
        prob_map=hii_prob,
        col_a=np.array([1.00, 0.36, 0.48], dtype=np.float32),
        col_b=np.array([1.00, 0.54, 0.60], dtype=np.float32),
        r_min=2.0, r_max=6.2, lum_min=0.45, lum_max=1.35, seed_off=53,
    )

    # Gentle soft-shoulder compression into [0, 1] linear so both arms and bulge retain full tonal separation
    rgb = np.maximum(rgb, np.float32(0.0))
    rgb_stored = rgb / (np.float32(1.0) + rgb * np.float32(0.42))

    # Alpha carries extinction only. The bright bulge must not erase foreground stars.
    alpha_dust = 1.0 - np.exp(-tau_dust * np.float32(1.65))
    master = np.concatenate([rgb_stored, alpha_dust[..., None]], axis=-1) * plate_fade[..., None]

    img_2048 = downsample_box2(master)
    img_1024 = downsample_box2(img_2048)
    img_512 = downsample_box2(img_1024)
    for name, img in (("2048", img_2048), ("1024", img_1024), ("512", img_512)):
        peak = border_ring_peak(img)
        assert peak == 0.0, f"p1_galaxy_{name} outer border ring is not black and clear (peak {peak})"

    print("  [P1] saving dithered lossless PNG exports...")
    save_dithered_rgba8(img_2048, out_dir / "p1_galaxy_2048.png", srgb_rgb=True, seed=2048)
    save_dithered_rgba8(img_1024, out_dir / "p1_galaxy_1024.png", srgb_rgb=True, seed=1024)
    save_dithered_rgba8(img_512, out_dir / "p1_galaxy_512.png", srgb_rgb=True, seed=512)

    if preview_path is not None:
        # Render over deep space black (RGB + starfield backdrop) for visual look-dev verification
        bg = np.full((1024, 2048, 3), np.array([0.004, 0.006, 0.011], dtype=np.float32))
        comp = bg * (1.0 - img_2048[..., 3:4]) + img_2048[..., :3]
        srgb = np.clip(np.floor(linear_to_srgb(comp) * 255.0 + 0.5), 0.0, 255.0).astype(np.uint8)
        Image.fromarray(srgb, mode="RGB").resize((1280, 640), Image.Resampling.LANCZOS).save(preview_path)
    print("  [P1] done: 2048x1024, 1024x512, 512x256")


def _stamp_knots(rgb: np.ndarray, count: int, prob_map: np.ndarray, col_a: np.ndarray, col_b: np.ndarray,
                 r_min: float, r_max: float, lum_min: float, lum_max: float, seed: int,
                 y_aspect: float = 0.72, power_k: float = 0.38) -> None:
    """Stamp discrete Gaussian star clusters or H-II knots weighted by prob_map into linear RGB."""
    h, w, _ = rgb.shape
    krng = np.random.default_rng(seed)
    p_flat = np.maximum(prob_map, np.float32(0.0)).ravel().astype(np.float64)
    p_sum = float(p_flat.sum())
    if p_sum <= 1e-8 or count <= 0:
        return
    cdf = np.cumsum(p_flat / p_sum)
    u = krng.random(count)
    idxs = np.clip(np.searchsorted(cdf, u), 0, h * w - 1)
    ys = idxs // w
    xs = idxs % w
    inv_ya = np.float32(1.0 / max(y_aspect, 0.1))
    for i in range(count):
        cy = int(ys[i])
        cx = int(xs[i])
        rad = float(krng.uniform(r_min, r_max))
        span_x = int(np.ceil(rad * 3.6))
        span_y = int(np.ceil(rad * 3.6 * y_aspect)) + 1
        y0 = max(0, cy - span_y)
        y1 = min(h, cy + span_y + 1)
        x0 = max(0, cx - span_x)
        x1 = min(w, cx + span_x + 1)
        dy = ((np.arange(y0, y1, dtype=np.float32) - cy) * inv_ya)[:, None]
        dx = (np.arange(x0, x1, dtype=np.float32) - cx)[None, :]
        d2 = (dx * dx + dy * dy) / (rad * rad)
        prof = np.exp(-d2 * np.float32(1.6))
        lum = float(krng.uniform(lum_min, lum_max)) * float(krng.power(power_k))
        mix_t = float(krng.random())
        c = col_a * (1.0 - mix_t) + col_b * mix_t
        rgb[y0:y1, x0:x1, :] += (prof * np.float32(lum))[..., None] * c


def _plate_halo_rings(img_srgb_rgba: np.ndarray) -> tuple[float, float, float]:
    """Measure mean sRGB peak brightness on inscribed elliptical rings matching galaxy_edge_check.gd."""
    h, w = img_srgb_rgba.shape[:2]
    half_x = (w - 1) * 0.5
    half_y = (h - 1) * 0.5
    angles = np.linspace(0.0, 2.0 * np.pi, 72, endpoint=False, dtype=np.float32)
    ca = np.cos(angles)
    sa = np.sin(angles)
    vals: list[float] = []
    for rad in (0.45, 0.60, 0.75):
        xs = np.clip(((1.0 + ca * rad) * half_x).astype(np.int32), 0, w - 1)
        ys = np.clip(((1.0 + sa * rad) * half_y).astype(np.int32), 0, h - 1)
        pix = img_srgb_rgba[ys, xs, :3]
        vals.append(float(pix.max(axis=-1).mean()))
    return vals[0], vals[1], vals[2]


def _export_galaxy_plate(master: np.ndarray, out_dir: Path, stem: str, dither_base: int,
                         preview_path: Path | None = None) -> None:
    """Downsample a 4096x2048 linear RGBA galaxy master to 2048/1024/512 PNGs with strict zero-edge checks."""
    img_2048 = downsample_box2(master)
    img_1024 = downsample_box2(img_2048)
    img_512 = downsample_box2(img_1024)
    for size_name, img in (("2048", img_2048), ("1024", img_1024), ("512", img_512)):
        peak = border_ring_peak(img)
        assert peak == 0.0, f"{stem}_{size_name} outer border ring is not black and clear (peak {peak})"

    print(f"  [{stem}] saving dithered lossless PNG exports...")
    save_dithered_rgba8(img_2048, out_dir / f"{stem}_2048.png", srgb_rgb=True, seed=dither_base + 2048)
    save_dithered_rgba8(img_1024, out_dir / f"{stem}_1024.png", srgb_rgb=True, seed=dither_base + 1024)
    save_dithered_rgba8(img_512, out_dir / f"{stem}_512.png", srgb_rgb=True, seed=dither_base + 512)

    srgb_check = np.asarray(Image.open(out_dir / f"{stem}_2048.png").convert("RGBA"), dtype=np.float32) / 255.0
    r0, r1, r2 = _plate_halo_rings(srgb_check)
    edge_q = border_ring_peak(srgb_check)
    assert edge_q == 0.0, f"{stem}_2048 quantized outer border ring leaked (peak {edge_q})"
    print(f"  [{stem}] rings(0.45,0.60,0.75)=({r0:.4f}, {r1:.4f}, {r2:.4f}), outer_peak={edge_q:.4f}")

    if preview_path is not None:
        bg = np.full((1024, 2048, 3), np.array([0.004, 0.006, 0.011], dtype=np.float32))
        comp = bg * (1.0 - 0.5 * img_2048[..., 3:4]) + img_2048[..., :3] * (1.0 - 0.5 * img_2048[..., 3:4])
        srgb = np.clip(np.floor(linear_to_srgb(comp) * 255.0 + 0.5), 0.0, 255.0).astype(np.uint8)
        Image.fromarray(srgb, mode="RGB").resize((1280, 640), Image.Resampling.LANCZOS).save(preview_path)
    print(f"  [{stem}] done: 2048x1024, 1024x512, 512x256")


def build_p2_sombrero(out_dir: Path, preview_path: Path | None = None) -> None:
    """Author a 4096 x 2048 linear master of P2 (edge-on Sombrero M104 / NGC 4565) and export 2048/1024/512."""
    W, H = 4096, 2048
    rng = np.random.default_rng(363502)

    frame_x = np.linspace(-1.0, 1.0, W, dtype=np.float32)[None, :]
    frame_y = np.linspace(-1.0, 1.0, H, dtype=np.float32)[:, None]
    r_box = np.sqrt(frame_x * frame_x + frame_y * frame_y)
    plate_fade = (1.0 - smoothstep(FADE_START, FADE_END, r_box)) ** 2

    # Isotropic coordinates in the 2:1 plate with a slight +4.5 degree tilt
    x = frame_x * np.float32(FRAME_SCALE)
    y = frame_y * np.float32(FRAME_SCALE * 0.5)
    roll = np.deg2rad(4.5)
    cr, sr = np.float32(np.cos(roll)), np.float32(np.sin(roll))
    xr = x * cr - y * sr
    yr = x * sr + y * cr

    print("  [p2_sombrero] generating multi-scale dust and spheroid noise at 4096x2048...")
    n_broad = tileable_fbm(H, W, 8, 16, 5, 0.55, rng)
    n_clump = tileable_fbm(H, W, 20, 48, 6, 0.56, rng)
    n_dust_a = tileable_fbm(H, W, 28, 72, 6, 0.56, rng)
    n_dust_b = tileable_fbm(H, W, 56, 144, 4, 0.54, rng)
    n_streak = tileable_fbm(H, W, 64, 14, 4, 0.52, rng)

    # Edge-on ~6 degree inclined thin disc (front rim bows slightly downward across the lower bulge)
    disc_rx = np.float32(0.64)
    disc_ry = np.float32(0.068)
    xd = xr / disc_rx
    # Subtle galactic warp at the outer disc tips
    warp_y = np.float32(0.008) * np.tanh(xd * np.float32(2.4)) * smoothstep(0.35, 1.05, np.abs(xd))
    yd_raw = yr - warp_y
    yd = yd_raw / disc_ry
    r_disc = np.sqrt(xd * xd + yd * yd + np.float32(1e-7))

    # Oblate luminous spheroidal central bulge and expansive M104 halo
    xb = xr / np.float32(0.46)
    yb = (yr + np.float32(0.004)) / np.float32(0.24)
    r_bulge = np.sqrt(xb * xb + yb * yb + np.float32(1e-7))

    # Broad outer spheroid halo that fills the inscribed ellipse gracefully
    xh = xr / np.float32(0.66)
    yh = yr / np.float32(0.36)
    r_halo = np.sqrt(xh * xh + yh * yh + np.float32(1e-7))

    # Sersic-like warm golden-ivory central bulge + silky extended halo
    bulge_nuc = np.exp(-np.power(r_bulge / np.float32(0.048), np.float32(0.78))) * np.float32(2.35)
    bulge_mid = np.exp(-np.power(r_bulge / np.float32(0.21), np.float32(1.02))) * np.float32(0.82)
    bulge_ext = np.exp(-np.power(r_halo / np.float32(0.42), np.float32(1.22))) * np.float32(0.14) * (np.float32(0.84) + np.float32(0.24) * n_broad)
    halo_veil = np.exp(-r_halo / np.float32(0.40)) * np.float32(0.048) * (np.float32(0.78) + np.float32(0.32) * n_broad)

    # Razor-thin luminous stellar disc (tapers cleanly to needle-like tips)
    disc_rad_env = np.exp(-np.power(np.abs(xd) / np.float32(0.72), np.float32(2.3)))
    disc_z_thick = np.float32(0.022) + np.float32(0.016) * (1.0 - smoothstep(0.15, 0.85, np.abs(xd)))
    disc_plane = np.exp(-np.power(yd_raw / disc_z_thick, np.float32(2.0))) * disc_rad_env
    # Luminous outer star-forming ring peeking just above and below the dark dust lane (classic M104!)
    ring_prof = np.exp(-np.power((r_disc - np.float32(0.76)) / np.float32(0.18), np.float32(2.0)))
    ring_inner = np.exp(-np.power((r_disc - np.float32(0.56)) / np.float32(0.24), np.float32(2.0)))
    disc_light = (
        disc_plane * np.float32(0.95) * (np.float32(0.72) + np.float32(0.45) * n_streak)
        + (ring_prof * np.float32(0.85) + ring_inner * np.float32(0.35)) * np.exp(-np.power(r_disc / np.float32(1.02), np.float32(3.6)))
        * (np.float32(0.58) + np.float32(0.68) * n_clump)
    )

    # Razor-sharp silhouetted equatorial dust lane across the near rim of the disc (yd > 0 bows in front of bulge!)
    # Perturb both centerline and thickness with fine organic filaments so the dust belt feels photographed, not ruled.
    near_arc = np.sqrt(np.maximum(np.float32(0.0), np.float32(1.0) - np.minimum(xd * xd, np.float32(1.0))))
    lane_wobble = (
        np.float32(0.0045) * (n_broad - np.float32(0.5))
        + np.float32(0.0032) * (n_clump - np.float32(0.5))
        + np.float32(0.0018) * (n_dust_b - np.float32(0.5))
    )
    lane_center_y = np.float32(0.027) * near_arc + lane_wobble
    lane_half_h = np.float32(0.0110) * (np.float32(0.42) + np.float32(0.68) * near_arc) * (np.float32(0.76) + np.float32(0.48) * n_dust_a)
    lane_dist = (yd_raw - lane_center_y) / np.maximum(lane_half_h, np.float32(0.0025))
    lane_band = np.exp(-np.power(np.abs(lane_dist), np.float32(2.15)))
    # Secondary thin fibrous dust ringlet skimming just above the primary equatorial belt (classic M104 layered lanes)
    lane_sub_y = lane_center_y - lane_half_h * np.float32(1.45) + np.float32(0.0022) * (n_dust_a - np.float32(0.5))
    lane_sub = np.exp(-np.power(np.abs(yd_raw - lane_sub_y) / np.float32(0.0042), np.float32(2.0))) * smoothstep(0.32, 0.78, n_dust_b)
    lane_x_env = np.exp(-np.power(np.abs(xd) / np.float32(0.81), np.float32(3.2)))

    # Clumpy dark filament substructure inside the silhouetted belt + faint upper/inner dust ring
    ridge_a = np.power(np.clip(1.0 - np.abs(n_dust_a * np.float32(2.0) - np.float32(1.0)), 0.0, 1.0), np.float32(2.2))
    ridge_b = np.power(np.clip(1.0 - np.abs(n_dust_b * np.float32(2.0) - np.float32(1.0)), 0.0, 1.0), np.float32(2.4))
    dust_clumps = np.float32(0.56) + np.float32(0.64) * n_dust_a + np.float32(0.48) * ridge_a + np.float32(0.34) * ridge_b
    # Subtle far-side inner dust trace (much thinner and dimmer than front silhouette)
    far_center_y = -np.float32(0.022) * near_arc + np.float32(0.0025) * (n_clump - np.float32(0.5))
    far_lane = np.exp(-np.power((yd_raw - far_center_y) / np.float32(0.0065), np.float32(2.0))) * lane_x_env * smoothstep(0.20, 0.62, np.abs(xd))
    tau_dust = (
        lane_band * lane_x_env * np.float32(4.2) * dust_clumps
        + lane_sub * lane_x_env * np.float32(1.15) * (np.float32(0.45) + np.float32(0.75) * ridge_a)
        + far_lane * np.float32(0.72) * (np.float32(0.45) + np.float32(0.65) * ridge_b)
    )

    # Backlit warm amber dust-edge rim right above and below the main equatorial belt
    rim_upper = np.exp(-np.power((yd_raw - (lane_center_y - lane_half_h * np.float32(1.30))) / np.float32(0.0072), np.float32(2.0)))
    rim_lower = np.exp(-np.power((yd_raw - (lane_center_y + lane_half_h * np.float32(1.28))) / np.float32(0.0080), np.float32(2.0)))
    backlit_rim = (rim_upper * np.float32(0.62) + rim_lower * np.float32(0.46)) * lane_x_env * (np.float32(0.50) + np.float32(0.65) * n_clump)

    # Astrophysical colors (warm golden-ivory Sombrero bulge, pearl-silver disc, copper backlit rim)
    col_nuc = np.array([1.00, 0.96, 0.87], dtype=np.float32)
    col_bulge = np.array([1.00, 0.84, 0.56], dtype=np.float32)
    col_halo = np.array([0.84, 0.72, 0.54], dtype=np.float32)
    col_disc_in = np.array([0.96, 0.90, 0.78], dtype=np.float32)
    col_disc_out = np.array([0.72, 0.80, 0.94], dtype=np.float32)
    col_rim = np.array([1.00, 0.66, 0.34], dtype=np.float32)

    disc_blue = smoothstep(0.28, 0.82, np.abs(xd))[..., None]
    col_disc = col_disc_in * (1.0 - disc_blue) + col_disc_out * disc_blue

    rgb = np.zeros((H, W, 3), dtype=np.float32)
    rgb += bulge_nuc[..., None] * col_nuc
    rgb += bulge_mid[..., None] * col_bulge
    rgb += (bulge_ext + halo_veil)[..., None] * col_halo
    rgb += disc_light[..., None] * col_disc * np.float32(0.78)
    rgb += backlit_rim[..., None] * col_rim * np.float32(0.46)

    # Wavelength-dependent silhouette extinction through the equatorial dust belt
    rgb[..., 0] *= np.exp(-tau_dust * np.float32(0.95))
    rgb[..., 1] *= np.exp(-tau_dust * np.float32(1.36))
    rgb[..., 2] *= np.exp(-tau_dust * np.float32(1.88))

    print("  [p2_sombrero] stamping globular halo clusters and disc rim star knots...")
    # Pinpoint globular clusters hovering in the Sombrero's spheroidal halo (signature M104 detail)
    gc_prob = np.exp(-r_halo / np.float32(0.38)) * smoothstep(0.16, 0.34, r_bulge) * np.exp(-tau_dust * np.float32(1.8)) * plate_fade
    _stamp_knots(
        rgb, count=1250, prob_map=gc_prob,
        col_a=np.array([1.00, 0.86, 0.62], dtype=np.float32),
        col_b=np.array([1.00, 0.96, 0.86], dtype=np.float32),
        r_min=0.9, r_max=2.3, lum_min=0.35, lum_max=1.35, seed=363512, y_aspect=0.95, power_k=0.34,
    )
    # Crisp blue-white star knots along the illuminated rim of the thin disc
    rim_prob = (disc_plane + backlit_rim) * smoothstep(0.18, 0.44, np.abs(xd)) * np.exp(-tau_dust * np.float32(0.85)) * plate_fade
    _stamp_knots(
        rgb, count=1050, prob_map=rim_prob,
        col_a=np.array([0.72, 0.84, 1.00], dtype=np.float32),
        col_b=np.array([1.00, 0.95, 0.86], dtype=np.float32),
        r_min=0.9, r_max=2.6, lum_min=0.30, lum_max=1.20, seed=363522, y_aspect=0.55, power_k=0.36,
    )

    rgb = np.maximum(rgb, np.float32(0.0))
    rgb_stored = rgb / (np.float32(1.0) + rgb * np.float32(0.42))
    alpha_dust = np.clip(1.0 - np.exp(-tau_dust * np.float32(1.45)), 0.0, 0.96)
    master = np.concatenate([rgb_stored, alpha_dust[..., None]], axis=-1) * plate_fade[..., None]
    _export_galaxy_plate(master, out_dir, "p2_sombrero", dither_base=363502, preview_path=preview_path)


def build_p3_barred(out_dir: Path, preview_path: Path | None = None) -> None:
    """Author a 4096 x 2048 linear master of P3 (barred spiral NGC 1300 / NGC 1672) and export 2048/1024/512."""
    W, H = 4096, 2048
    rng = np.random.default_rng(363503)

    frame_x = np.linspace(-1.0, 1.0, W, dtype=np.float32)[None, :]
    frame_y = np.linspace(-1.0, 1.0, H, dtype=np.float32)[:, None]
    r_box = np.sqrt(frame_x * frame_x + frame_y * frame_y)
    plate_fade = (1.0 - smoothstep(FADE_START, FADE_END, r_box)) ** 2

    # Isotropic coords with +9 degree roll and ~48 degree inclination (more open than P1 so bar + S-arms read clearly)
    x = frame_x * np.float32(FRAME_SCALE)
    y = frame_y * np.float32(FRAME_SCALE * 0.5)
    roll = np.deg2rad(9.0)
    cr, sr = np.float32(np.cos(roll)), np.float32(np.sin(roll))
    xr = x * cr - y * sr
    yr = x * sr + y * cr

    incl_aspect = np.float32(0.56)
    xd = xr / np.float32(0.56)
    yd = yr / np.float32(0.56 * incl_aspect)
    r_disc = np.sqrt(xd * xd + yd * yd + np.float32(1e-7))

    xb = xr / np.float32(0.56)
    yb = yr / np.float32(0.56 * 0.78)
    r_bulge = np.sqrt(xb * xb + yb * yb + np.float32(1e-7))

    print("  [p3_barred] generating multi-scale organic turbulence at 4096x2048...")
    n_warp_a = tileable_fbm(H, W, 6, 12, 5, 0.54, rng) - 0.5
    n_warp_b = tileable_fbm(H, W, 8, 16, 5, 0.54, rng) - 0.5
    n_clump = tileable_fbm(H, W, 18, 36, 6, 0.56, rng)
    n_fine = tileable_fbm(H, W, 54, 108, 4, 0.55, rng)
    n_dust_a = tileable_fbm(H, W, 20, 40, 6, 0.56, rng)
    n_dust_b = tileable_fbm(H, W, 40, 80, 5, 0.54, rng)

    # Rotate into de-projected bar frame: straight luminous golden bar lies along u_bar axis
    bar_ang = np.deg2rad(14.0)
    cb, sb = np.float32(np.cos(bar_ang)), np.float32(np.sin(bar_ang))
    u_bar = xd * cb + yd * sb
    v_bar = -xd * sb + yd * cb

    # Broad, luminous, natural NGC 1300 stellar bar tapering gently toward the bar ends
    bar_len = np.float32(0.315)
    bar_w = np.float32(0.088) + np.float32(0.032) * np.exp(-np.power(u_bar / np.float32(0.14), np.float32(2.0)))
    bar_along = 1.0 - smoothstep(bar_len * np.float32(0.72), bar_len * np.float32(1.20), np.abs(u_bar))
    bar_across = np.exp(-np.power(v_bar / bar_w, np.float32(2.0)))
    bar_body = bar_along * bar_across * (np.float32(0.84) + np.float32(0.26) * n_clump)

    # Bright ansae (bar-tip starburst condensations where the bar feeds the outer spiral arms)
    tip_pos = np.exp(-((u_bar - bar_len * np.float32(0.96)) ** 2 / np.float32(0.0055) + v_bar ** 2 / np.float32(0.0036)))
    tip_neg = np.exp(-((u_bar + bar_len * np.float32(0.96)) ** 2 / np.float32(0.0055) + v_bar ** 2 / np.float32(0.0036)))
    bar_ansae = (tip_pos + tip_neg) * (np.float32(0.68) + np.float32(0.45) * n_clump)

    # Organic warp outside the straight bar
    warp_k = np.float32(0.072) * smoothstep(bar_len * np.float32(0.82), bar_len * np.float32(1.42), r_disc) * (1.0 - smoothstep(0.82, 1.18, r_disc))
    uw = u_bar + n_warp_a * warp_k
    vw = v_bar + n_warp_b * warp_k
    rw = np.sqrt(uw * uw + vw * vw + np.float32(1e-7))
    tw = np.arctan2(vw, uw)

    # Two clean sweeping outer spiral arms anchored directly to the bar tips (tw = 0 and pi at rw = bar_len)
    log_arm = np.log(np.maximum(rw / bar_len, np.float32(0.48)))
    # Graceful NGC 1300 S-sweep peeling cleanly from both ends of the straight bar
    phase2 = 2.0 * tw - np.float32(3.25) * log_arm + n_warp_a * np.float32(0.72)
    phase4 = 4.0 * tw - np.float32(6.35) * log_arm + n_warp_b * np.float32(1.05)

    arm_gate = smoothstep(bar_len * np.float32(0.75), bar_len * np.float32(1.04), rw)
    arm_outer_env = np.exp(-np.power(np.maximum(rw - bar_len * np.float32(0.72), np.float32(0.0)) / np.float32(0.46), np.float32(1.92)))
    arm_main = np.power(np.clip(0.5 + 0.5 * np.cos(phase2), 0.0, 1.0), np.float32(2.3))
    arm_ridge = np.power(np.clip(0.5 + 0.5 * np.cos(phase2), 0.0, 1.0), np.float32(6.5))
    arm_spur = np.power(np.clip(0.5 + 0.5 * np.cos(phase4 + np.float32(0.75)), 0.0, 1.0), np.float32(3.4))

    clump_mod = np.float32(0.46) + np.float32(0.78) * smoothstep(0.24, 0.82, n_clump)
    fine_mod = np.float32(0.72) + np.float32(0.52) * n_fine
    arms_density = arm_gate * arm_outer_env * (
        arm_main * np.float32(1.12) + arm_ridge * np.float32(0.74) + arm_spur * np.float32(0.24)
    ) * clump_mod * fine_mod

    # Faint inner star lens connecting the bar to the outer disc, keeping strong dark inter-arm bays around the bar
    inner_lens = np.exp(-np.power(r_disc / np.float32(0.40), np.float32(2.6))) * np.float32(0.075) * (0.82 + 0.30 * n_clump)
    outer_halo = np.exp(-r_disc / np.float32(0.36)) * np.float32(0.056) * (0.72 + 0.32 * n_clump)

    # Fine branching dark dust veins hugging leading bar edges and concave inner spiral arms (organic, never ruler-straight)
    ridge_a = np.power(np.clip(1.0 - np.abs(n_dust_a * np.float32(2.0) - np.float32(1.0)), 0.0, 1.0), np.float32(3.4))
    ridge_b = np.power(np.clip(1.0 - np.abs(n_dust_b * np.float32(2.0) - np.float32(1.0)), 0.0, 1.0), np.float32(2.8))
    dust_veins = (ridge_a * np.float32(0.72) + ridge_b * np.float32(0.52)) * smoothstep(0.26, 0.76, n_clump)

    # Curved organic leading-edge bar dust tendrils weaving softly along the bar flanks into the spiral arm roots
    u_frac = np.clip(u_bar / bar_len, -1.2, 1.2)
    bar_dust_off = (
        np.float32(0.056) * np.tanh(u_bar * np.float32(6.5))
        - np.float32(0.024) * np.sign(u_bar) * (u_frac * u_frac)
        + np.float32(0.026) * n_warp_b
        + np.float32(0.016) * (n_dust_a - np.float32(0.5))
    )
    bar_dust_lane = (
        np.exp(-np.power((v_bar - bar_dust_off) / np.float32(0.016), np.float32(2.0)))
        * smoothstep(0.11, 0.20, np.abs(u_bar))
        * (1.0 - smoothstep(bar_len * np.float32(0.84), bar_len * np.float32(1.18), np.abs(u_bar)))
    )
    # Thin concave inner dust veins hugging the outer spiral arms (crisp ridge profile, zero muddy blotches)
    arm_dust_band = np.power(np.clip(0.5 + 0.5 * np.cos(phase2 + np.float32(0.50)), 0.0, 1.0), np.float32(16.0))
    arm_dust_env = smoothstep(bar_len * np.float32(0.84), bar_len * np.float32(1.14), rw) * (1.0 - smoothstep(0.60, 0.90, rw))
    near_side = smoothstep(-0.20, 0.25, yd)
    tau_dust = (
        bar_dust_lane * np.float32(0.95) * (np.float32(0.28) + dust_veins * np.float32(1.25))
        + arm_dust_env * arm_dust_band * np.float32(1.75) * (np.float32(0.28) + dust_veins * np.float32(1.35)) * (np.float32(0.55) + np.float32(0.65) * near_side)
    )

    # Warm nuclear core + luminous bar + cool sweeping blue-pearl arms
    bulge_nuc = np.exp(-np.power(r_bulge / np.float32(0.040), np.float32(0.86))) * np.float32(1.90)
    bulge_mid = np.exp(-np.power(r_bulge / np.float32(0.145), np.float32(1.12))) * np.float32(0.74)

    col_nuc = np.array([1.00, 0.96, 0.86], dtype=np.float32)
    col_bar = np.array([1.00, 0.86, 0.60], dtype=np.float32)
    col_ansa = np.array([0.86, 0.90, 0.98], dtype=np.float32)
    col_arm_in = np.array([0.86, 0.89, 0.94], dtype=np.float32)
    col_arm_out = np.array([0.62, 0.75, 0.94], dtype=np.float32)
    col_halo = np.array([0.66, 0.68, 0.78], dtype=np.float32)

    arm_blue = smoothstep(bar_len, 0.66, rw)[..., None]
    arm_col = col_arm_in * (1.0 - arm_blue) + col_arm_out * arm_blue

    rgb = np.zeros((H, W, 3), dtype=np.float32)
    rgb += bulge_nuc[..., None] * col_nuc
    rgb += bulge_mid[..., None] * col_bar
    rgb += bar_body[..., None] * col_bar * np.float32(0.88)
    rgb += bar_ansae[..., None] * col_ansa * np.float32(0.52)
    rgb += inner_lens[..., None] * (col_bar * np.float32(0.62) + col_arm_out * np.float32(0.38))
    rgb += arms_density[..., None] * arm_col * np.float32(0.92)
    rgb += outer_halo[..., None] * col_halo

    rgb[..., 0] *= np.exp(-tau_dust * np.float32(0.90))
    rgb[..., 1] *= np.exp(-tau_dust * np.float32(1.26))
    rgb[..., 2] *= np.exp(-tau_dust * np.float32(1.70))

    print("  [p3_barred] stamping bar-tip starbursts, OB star knots, and H-II beads...")
    knot_zone = smoothstep(0.16, 0.30, r_bulge) * plate_fade
    ob_prob = (np.maximum(arms_density - np.float32(0.08), np.float32(0.0)) ** 2 + bar_ansae * np.float32(0.50)) * np.exp(-tau_dust * np.float32(1.1)) * knot_zone
    _stamp_knots(
        rgb, count=2300, prob_map=ob_prob,
        col_a=np.array([0.68, 0.83, 1.00], dtype=np.float32),
        col_b=np.array([0.95, 0.97, 1.00], dtype=np.float32),
        r_min=1.2, r_max=3.8, lum_min=0.38, lum_max=1.40, seed=363513, y_aspect=0.78,
    )
    _stamp_knots(
        rgb, count=750, prob_map=ob_prob * smoothstep(bar_len * np.float32(0.85), 0.65, rw),
        col_a=np.array([0.76, 0.88, 1.00], dtype=np.float32),
        col_b=np.array([1.00, 0.96, 0.90], dtype=np.float32),
        r_min=0.8, r_max=2.0, lum_min=0.52, lum_max=1.65, seed=363523, y_aspect=0.78,
    )
    hii_prob = (np.maximum(arms_density, np.float32(0.0)) * smoothstep(0.04, 0.40, tau_dust) + bar_ansae * np.float32(0.40)) * knot_zone
    _stamp_knots(
        rgb, count=290, prob_map=hii_prob,
        col_a=np.array([0.98, 0.38, 0.50], dtype=np.float32),
        col_b=np.array([1.00, 0.56, 0.62], dtype=np.float32),
        r_min=1.8, r_max=5.0, lum_min=0.40, lum_max=1.25, seed=363533, y_aspect=0.78,
    )

    rgb = np.maximum(rgb, np.float32(0.0))
    rgb_stored = rgb / (np.float32(1.0) + rgb * np.float32(0.42))
    alpha_dust = np.clip(1.0 - np.exp(-tau_dust * np.float32(1.55)), 0.0, 0.94)
    master = np.concatenate([rgb_stored, alpha_dust[..., None]], axis=-1) * plate_fade[..., None]
    _export_galaxy_plate(master, out_dir, "p3_barred", dither_base=363503, preview_path=preview_path)


def build_p4_elliptical(out_dir: Path, preview_path: Path | None = None) -> None:
    """Author a 4096 x 2048 linear master of P4 (Golden Elliptical M87 / M60, zero arms) and export 2048/1024/512."""
    W, H = 4096, 2048
    rng = np.random.default_rng(363504)

    frame_x = np.linspace(-1.0, 1.0, W, dtype=np.float32)[None, :]
    frame_y = np.linspace(-1.0, 1.0, H, dtype=np.float32)[:, None]
    r_box = np.sqrt(frame_x * frame_x + frame_y * frame_y)
    plate_fade = (1.0 - smoothstep(FADE_START, FADE_END, r_box)) ** 2

    # Isotropic coords with gentle -11 degree tilt; classic E3-E4 spheroid (zero spiral arms)
    x = frame_x * np.float32(FRAME_SCALE)
    y = frame_y * np.float32(FRAME_SCALE * 0.5)
    roll = np.deg2rad(-11.0)
    cr, sr = np.float32(np.cos(roll)), np.float32(np.sin(roll))
    xr = x * cr - y * sr
    yr = x * sr + y * cr

    print("  [p4_elliptical] generating ancient golden spheroid and halo texture at 4096x2048...")
    n_broad = tileable_fbm(H, W, 6, 12, 5, 0.54, rng)
    n_mist = tileable_fbm(H, W, 16, 32, 5, 0.55, rng)
    n_grain = tileable_fbm(H, W, 64, 128, 4, 0.55, rng)

    # Subtle isophote ellipticity drift (rounder inner core, slightly broader outer E4 envelope)
    r_core = np.sqrt((xr / np.float32(0.46)) ** 2 + (yr / np.float32(0.30)) ** 2 + np.float32(1e-7))
    # Slight 6-degree outer isophote twist (real ancient merger-built ellipticals show gentle isophote twist)
    twist = np.deg2rad(6.0)
    ct, st = np.float32(np.cos(twist)), np.float32(np.sin(twist))
    xt = xr * ct - yr * st
    yt = xr * st + yr * ct
    r_outer = np.sqrt((xt / np.float32(0.64)) ** 2 + (yt / np.float32(0.37)) ** 2 + np.float32(1e-7))

    # True de Vaucouleurs / Sersic multi-component elliptical profile: compact blazing core -> smooth amber body -> dusty gold halo
    core_cusp = np.exp(-np.power(r_core / np.float32(0.038), np.float32(0.68))) * np.float32(2.60)
    inner_body = np.exp(-np.power(r_core / np.float32(0.185), np.float32(0.86))) * np.float32(0.95)
    mid_body = np.exp(-np.power(r_outer / np.float32(0.34), np.float32(1.12))) * np.float32(0.34)
    outer_halo = np.exp(-np.power(r_outer / np.float32(0.52), np.float32(1.38))) * np.float32(0.105)

    # Subtle ancient stellar mist & very gentle asymmetric tidal light variation (NO rings, NO arms)
    mist_mod = np.float32(0.90) + np.float32(0.16) * (n_broad - np.float32(0.5)) * smoothstep(0.12, 0.60, r_outer)
    grain_mod = np.float32(0.94) + np.float32(0.12) * n_grain * smoothstep(0.08, 0.45, r_core)

    # Subtle warm amber-gold color gradient from hot ivory-gold core to antique amber-gold outer halo
    col_cusp = np.array([1.00, 0.94, 0.78], dtype=np.float32)
    col_inner = np.array([1.00, 0.76, 0.41], dtype=np.float32)
    col_mid = np.array([0.95, 0.62, 0.28], dtype=np.float32)
    col_halo = np.array([0.78, 0.50, 0.24], dtype=np.float32)

    rgb = np.zeros((H, W, 3), dtype=np.float32)
    rgb += core_cusp[..., None] * col_cusp
    rgb += (inner_body * grain_mod)[..., None] * col_inner
    rgb += (mid_body * mist_mod * grain_mod)[..., None] * col_mid
    rgb += (outer_halo * mist_mod * (np.float32(0.84) + np.float32(0.28) * n_mist))[..., None] * col_halo

    # Minimal diffuse dust whisper only (ancient ellipticals are gas-poor and keep foreground stars crisp)
    dust_wisp = np.exp(-np.power(r_core / np.float32(0.26), np.float32(2.0))) * smoothstep(0.60, 0.88, n_mist) * np.float32(0.10)
    rgb[..., 0] *= np.exp(-dust_wisp * np.float32(0.7))
    rgb[..., 1] *= np.exp(-dust_wisp * np.float32(1.0))
    rgb[..., 2] *= np.exp(-dust_wisp * np.float32(1.4))

    print("  [p4_elliptical] stamping ancient globular cluster swarm...")
    # Classic giant-elliptical globular cluster halo (visible crisp golden-ivory diamond dust around M87/M60)
    gc_inner_prob = np.exp(-r_outer / np.float32(0.36)) * smoothstep(0.12, 0.26, r_core) * plate_fade
    _stamp_knots(
        rgb, count=1850, prob_map=gc_inner_prob,
        col_a=np.array([1.00, 0.85, 0.54], dtype=np.float32),
        col_b=np.array([1.00, 0.96, 0.84], dtype=np.float32),
        r_min=0.90, r_max=2.4, lum_min=0.36, lum_max=1.45, seed=363514, y_aspect=0.96, power_k=0.33,
    )
    gc_outer_prob = np.exp(-r_outer / np.float32(0.50)) * smoothstep(0.28, 0.54, r_outer) * plate_fade
    _stamp_knots(
        rgb, count=850, prob_map=gc_outer_prob,
        col_a=np.array([0.98, 0.78, 0.48], dtype=np.float32),
        col_b=np.array([0.96, 0.92, 0.84], dtype=np.float32),
        r_min=0.85, r_max=2.2, lum_min=0.32, lum_max=1.25, seed=363524, y_aspect=0.96, power_k=0.36,
    )

    rgb = np.maximum(rgb, np.float32(0.0))
    rgb_stored = rgb / (np.float32(1.0) + rgb * np.float32(0.42))
    alpha_dust = np.clip(1.0 - np.exp(-dust_wisp * np.float32(0.9)), 0.0, 0.22)
    master = np.concatenate([rgb_stored, alpha_dust[..., None]], axis=-1) * plate_fade[..., None]
    _export_galaxy_plate(master, out_dir, "p4_elliptical", dither_base=363504, preview_path=preview_path)


def build_p5_dwarf(out_dir: Path, preview_path: Path | None = None) -> None:
    """Author a 4096 x 2048 linear master of P5 (Magellanic irregular dwarf nebula) and export 2048/1024/512."""
    W, H = 4096, 2048
    rng = np.random.default_rng(363505)

    frame_x = np.linspace(-1.0, 1.0, W, dtype=np.float32)[None, :]
    frame_y = np.linspace(-1.0, 1.0, H, dtype=np.float32)[:, None]
    r_box = np.sqrt(frame_x * frame_x + frame_y * frame_y)
    plate_fade = (1.0 - smoothstep(FADE_START, FADE_END, r_box)) ** 2

    # Isotropic coordinates in the 2:1 box
    x = frame_x * np.float32(FRAME_SCALE)
    y = frame_y * np.float32(FRAME_SCALE * 0.5)

    print("  [p5_dwarf] generating asymmetric Magellanic cloud fields at 4096x2048...")
    n_warp_a = tileable_fbm(H, W, 5, 10, 5, 0.55, rng) - 0.5
    n_warp_b = tileable_fbm(H, W, 7, 14, 5, 0.55, rng) - 0.5
    n_cloud = tileable_fbm(H, W, 12, 24, 6, 0.57, rng)
    n_clump = tileable_fbm(H, W, 24, 48, 6, 0.56, rng)
    n_fine = tileable_fbm(H, W, 56, 112, 4, 0.55, rng)
    n_dust = tileable_fbm(H, W, 18, 36, 6, 0.56, rng)

    # Organic domain warp so every cloud bridge and tidal wisp feels asymmetrical and turbulent
    xw = x + n_warp_a * np.float32(0.115)
    yw = y + n_warp_b * np.float32(0.082)

    # 1. Off-center, gently curved LMC-style luminous older stellar bar (anchored lower-left, sweeping gently up-right)
    bar_ang = np.deg2rad(-21.0)
    cb, sb = np.float32(np.cos(bar_ang)), np.float32(np.sin(bar_ang))
    bx0, by0 = np.float32(-0.105), np.float32(0.048)
    ub = (xw - bx0) * cb + (yw - by0) * sb
    vb = -(xw - bx0) * sb + (yw - by0) * cb - np.float32(0.042) * np.sin(ub * np.float32(4.6))
    lmc_bar = (
        np.exp(-np.power(np.abs(ub) / np.float32(0.24), np.float32(2.1)))
        * np.exp(-np.power(np.abs(vb) / np.float32(0.072), np.float32(2.0)))
        * (np.float32(0.62) + np.float32(0.55) * smoothstep(0.22, 0.82, n_cloud))
    )

    # 2. Truly asymmetric constellation of star-forming clouds, Tarantula-style OB complex, and wispy tidal plumes
    # Deliberately leaves open dark-space bays (lower-right and upper-left) so the silhouette is unmistakably irregular!
    # Tuple: (cx, cy, sx, sy, ang_deg, weight, young_blue_share, rose_share)
    complexes = [
        # Dominant Tarantula-like young OB + dusty nebula starburst complex upper-right of the bar
        (0.175, -0.095, 0.092, 0.062, 26.0, 1.35, 0.88, 0.56),
        # Compact secondary knot beside the Tarantula complex
        (0.065, -0.115, 0.072, 0.048, -14.0, 0.72, 0.82, 0.34),
        # Luminous western star-cloud lobe anchoring the lower-left end of the bar
        (-0.265, 0.072, 0.105, 0.060, -24.0, 0.92, 0.80, 0.28),
        # Sweeping wispy northern bridge curving from center-left toward the Tarantula complex
        (-0.085, -0.075, 0.135, 0.046, 18.0, 0.58, 0.72, 0.18),
        # Mid-body luminous starlight bridge linking the off-center bar to the upper-right complex
        (0.045, -0.005, 0.110, 0.052, -38.0, 0.70, 0.60, 0.16),
        # Faint sweeping eastern tidal streamer trailing off into space
        (0.325, -0.015, 0.115, 0.040, 28.0, 0.34, 0.68, 0.10),
        # Faint lower-center irregular star pocket
        (-0.015, 0.118, 0.082, 0.044, 12.0, 0.42, 0.74, 0.24),
        # Faint western trailing plume
        (-0.370, 0.005, 0.095, 0.042, -32.0, 0.28, 0.64, 0.08),
    ]

    young_field = np.zeros((H, W), dtype=np.float32)
    hii_field = np.zeros((H, W), dtype=np.float32)
    bridge_field = np.zeros((H, W), dtype=np.float32)
    for cx, cy, sx, sy, ang_deg, wt, b_share, r_share in complexes:
        a_rad = np.deg2rad(ang_deg)
        ca, sa = np.float32(np.cos(a_rad)), np.float32(np.sin(a_rad))
        dx = xw - np.float32(cx)
        dy = yw - np.float32(cy)
        lx = (dx * ca + dy * sa) / np.float32(sx)
        ly = (-dx * sa + dy * ca) / np.float32(sy)
        g = np.exp(-np.power(lx * lx + ly * ly, np.float32(0.92))) * np.float32(wt)
        bridge_field += g
        young_field += g * np.float32(b_share)
        hii_field += g * np.float32(r_share)

    # Silky wispy starlight cloud structure (clean luminous star-clouds, NOT mottled camo!)
    fil_cloud = np.float32(0.38) + np.float32(0.76) * smoothstep(0.20, 0.84, n_cloud) * (np.float32(0.62) + np.float32(0.55) * smoothstep(0.22, 0.82, n_clump))
    fine_strands = np.float32(0.76) + np.float32(0.42) * n_fine
    young_cloud = young_field * fil_cloud * fine_strands
    hii_pockets = hii_field * np.power(smoothstep(0.34, 0.84, n_clump), np.float32(1.4)) * smoothstep(0.28, 0.78, n_cloud)

    # Asymmetric diffuse outer tidal halo (angularly sculpted so even at 8x stretch the outline stays irregular, not an oval)
    ang_dw = np.arctan2(yw * np.float32(1.75), xw)
    asym_scale = (
        np.float32(1.0)
        + np.float32(0.18) * np.cos(ang_dw + np.float32(0.55))
        + np.float32(0.14) * np.sin(2.0 * ang_dw - np.float32(0.70))
        + np.float32(0.11) * np.cos(3.0 * ang_dw + np.float32(1.10))
    )
    r_dwarf = np.sqrt((xw / np.float32(0.54)) ** 2 + (yw / np.float32(0.30)) ** 2 + np.float32(1e-7)) / asym_scale
    diffuse_halo = (
        np.exp(-np.power(r_dwarf / np.float32(0.54), np.float32(1.42))) * np.float32(0.105)
        * (np.float32(0.60) + np.float32(0.55) * smoothstep(0.18, 0.84, n_cloud))
    )
    outer_veil = np.exp(-r_dwarf / np.float32(0.42)) * np.float32(0.036) * (np.float32(0.72) + np.float32(0.36) * n_cloud)

    # Delicate dark molecular dust filaments tucked selectively near the bright star-forming knots (NO heavy brown blotches!)
    dust_ridge = np.power(np.clip(1.0 - np.abs(n_dust * np.float32(2.0) - np.float32(1.0)), 0.0, 1.0), np.float32(3.6))
    dust_env = smoothstep(0.28, 0.85, bridge_field + lmc_bar * np.float32(0.65)) * (1.0 - smoothstep(0.58, 0.88, r_dwarf))
    tau_dust = dust_env * dust_ridge * smoothstep(0.42, 0.82, n_clump) * np.float32(0.72)

    # Grounded, restrained astrophysical dwarf-galaxy palette (pale sapphire OB knots, warm ivory bar, subtle dusty rose)
    col_bar = np.array([0.96, 0.90, 0.78], dtype=np.float32)
    col_bridge = np.array([0.74, 0.81, 0.92], dtype=np.float32)
    col_young = np.array([0.62, 0.79, 0.99], dtype=np.float32)
    col_hii = np.array([0.88, 0.44, 0.52], dtype=np.float32)
    col_halo = np.array([0.62, 0.68, 0.80], dtype=np.float32)

    rgb = np.zeros((H, W, 3), dtype=np.float32)
    rgb += lmc_bar[..., None] * col_bar * np.float32(0.86)
    rgb += (bridge_field * (np.float32(0.32) + np.float32(0.34) * n_cloud))[..., None] * col_bridge * np.float32(0.46)
    rgb += young_cloud[..., None] * col_young * np.float32(0.72)
    rgb += hii_pockets[..., None] * col_hii * np.float32(0.42)
    rgb += (diffuse_halo + outer_veil)[..., None] * col_halo

    # Subtle dust absorption along delicate dark filaments only
    rgb[..., 0] *= np.exp(-tau_dust * np.float32(0.78))
    rgb[..., 1] *= np.exp(-tau_dust * np.float32(1.08))
    rgb[..., 2] *= np.exp(-tau_dust * np.float32(1.42))

    print("  [p5_dwarf] stamping warm-blue OB star associations, resolved star clouds, and dusty H-II knots...")
    # Crisp warm-blue & ice-white young OB associations across the irregular complexes
    ob_prob = (np.maximum(young_cloud, np.float32(0.0)) ** 1.75) * np.exp(-tau_dust * np.float32(0.7)) * plate_fade
    _stamp_knots(
        rgb, count=3100, prob_map=ob_prob,
        col_a=np.array([0.66, 0.83, 1.00], dtype=np.float32),
        col_b=np.array([0.96, 0.98, 1.00], dtype=np.float32),
        r_min=0.95, r_max=3.2, lum_min=0.38, lum_max=1.50, seed=363515, y_aspect=0.94, power_k=0.36,
    )
    # Dense pinpoint resolved field stars tracing the off-center bar, bridges, and faint tidal plumes
    field_prob = (lmc_bar * np.float32(1.1) + bridge_field * np.float32(0.55) + diffuse_halo * np.float32(1.4)) * plate_fade
    _stamp_knots(
        rgb, count=2100, prob_map=field_prob,
        col_a=np.array([0.98, 0.91, 0.78], dtype=np.float32),
        col_b=np.array([0.80, 0.89, 1.00], dtype=np.float32),
        r_min=0.70, r_max=1.8, lum_min=0.28, lum_max=1.20, seed=363525, y_aspect=0.95, power_k=0.33,
    )
    # Muted dusty rose star-forming knots concentrated in the Tarantula and active OB pockets
    hii_prob = np.maximum(hii_pockets, np.float32(0.0)) * plate_fade
    _stamp_knots(
        rgb, count=260, prob_map=hii_prob,
        col_a=np.array([0.92, 0.44, 0.52], dtype=np.float32),
        col_b=np.array([0.96, 0.62, 0.66], dtype=np.float32),
        r_min=1.8, r_max=5.0, lum_min=0.26, lum_max=0.92, seed=363535, y_aspect=0.92, power_k=0.40,
    )

    rgb = np.maximum(rgb, np.float32(0.0))
    rgb_stored = rgb / (np.float32(1.0) + rgb * np.float32(0.42))
    alpha_dust = np.clip(1.0 - np.exp(-tau_dust * np.float32(1.15)), 0.0, 0.48)
    master = np.concatenate([rgb_stored, alpha_dust[..., None]], axis=-1) * plate_fade[..., None]
    _export_galaxy_plate(master, out_dir, "p5_dwarf", dither_base=363505, preview_path=preview_path)


GALAXY_BUILDERS = {
    "p1_galaxy": build_p1_galaxy,
    "p2_sombrero": build_p2_sombrero,
    "p3_barred": build_p3_barred,
    "p4_elliptical": build_p4_elliptical,
    "p5_dwarf": build_p5_dwarf,
}


def render_contact_sheet(out_dir: Path, sheet_path: Path, size: int = 1024) -> None:
    """Render a 5-row (normal exposure vs 8x brightness stretch) verification contact sheet."""
    from PIL import ImageDraw

    cell_w, cell_h = 640, 320
    pad = 12
    header_h = 26
    rows = list(GALAXY_BUILDERS.keys())
    canvas_w = pad * 3 + cell_w * 2
    canvas_h = pad + len(rows) * (cell_h + header_h + pad)
    canvas = Image.new("RGB", (canvas_w, canvas_h), (12, 14, 18))
    draw = ImageDraw.Draw(canvas)
    bg = np.array([0.004, 0.006, 0.011], dtype=np.float32)

    for idx, stem in enumerate(rows):
        png_path = out_dir / f"{stem}_{size}.png"
        arr = np.asarray(Image.open(png_path).convert("RGBA"), dtype=np.float32) / 255.0
        rgb_srgb = arr[..., :3]
        rgb_lin = np.where(rgb_srgb <= 0.04045, rgb_srgb / 12.92, ((rgb_srgb + 0.055) / 1.055) ** 2.4)
        a = arr[..., 3:4]

        # Left column: normal runtime-like exposure over deep space
        comp = bg * (1.0 - 0.5 * a) + rgb_lin * (1.0 - 0.5 * a)
        norm_srgb = np.clip(np.floor(linear_to_srgb(comp) * 255.0 + 0.5), 0.0, 255.0).astype(np.uint8)
        left_img = Image.fromarray(norm_srgb, mode="RGB").resize((cell_w, cell_h), Image.Resampling.LANCZOS)

        # Right column: 8x brightness stretch over pure black (plus alpha highlighted in faint cyan if any leaks)
        stretch = np.clip(rgb_srgb * 8.0, 0.0, 1.0)
        stretch[..., 1] = np.maximum(stretch[..., 1], np.clip(a[..., 0] * 4.0, 0.0, 1.0) * 0.35)
        stretch[..., 2] = np.maximum(stretch[..., 2], np.clip(a[..., 0] * 4.0, 0.0, 1.0) * 0.55)
        right_img = Image.fromarray(np.clip(np.floor(stretch * 255.0 + 0.5), 0.0, 255.0).astype(np.uint8), mode="RGB").resize(
            (cell_w, cell_h), Image.Resampling.LANCZOS
        )

        y0 = pad + idx * (cell_h + header_h + pad)
        r0, r1, r2 = _plate_halo_rings(arr)
        peak = border_ring_peak(arr)
        draw.text((pad, y0 + 5), f"{stem} ({size}) - Normal Exposure", fill=(225, 225, 232))
        draw.text(
            (pad * 2 + cell_w, y0 + 5),
            f"{stem} - 8x Edge Stretch | outer_peak={peak:.4f} | rings=({r0:.3f},{r1:.3f},{r2:.3f})",
            fill=(225, 225, 232),
        )
        canvas.paste(left_img, (pad, y0 + header_h))
        canvas.paste(right_img, (pad * 2 + cell_w, y0 + header_h))
        # Subtle 1px frame border on the canvas OUTSIDE the image cells so plate boundaries are obvious
        draw.rectangle([pad - 1, y0 + header_h - 1, pad + cell_w, y0 + header_h + cell_h], outline=(52, 58, 70))
        draw.rectangle(
            [pad * 2 + cell_w - 1, y0 + header_h - 1, pad * 2 + cell_w * 2, y0 + header_h + cell_h],
            outline=(70, 58, 52),
        )

    sheet_path.parent.mkdir(parents=True, exist_ok=True)
    canvas.save(sheet_path)
    print(f"  [sheet] wrote {sheet_path}")


def build_hs_disc_detail(out_dir: Path) -> None:
    """Author seamless polar detail, with long broken streaks along the orbital axis."""
    S = 1024
    rng = np.random.default_rng(266202)
    print("  [HS] generating 1024x1024 warped polar disc plasma map...")
    x = np.arange(S, dtype=np.float32)[None, :]
    y = x.T
    folds = tileable_fbm(S, S, 5, 7, 4, 0.51, rng)
    curl = tileable_fbm(S, S, 9, 14, 4, 0.5, rng)
    wx = x + np.float32(39) * (folds - 0.5)
    wy = y + np.float32(35) * (folds - 0.5) + np.float32(14) * (curl - 0.5)
    ix = np.floor(wx).astype(np.int32)
    iy = np.floor(wy).astype(np.int32)
    fx, fy = wx - ix, wy - iy

    def orbit_field(radial: int, azimuth: int, octaves: int) -> np.ndarray:
        tex = tileable_fbm(S, S, radial, azimuth, octaves, 0.52, rng)
        a = tex[iy % S, ix % S] * (1.0 - fx) + tex[iy % S, (ix + 1) % S] * fx
        b = tex[(iy + 1) % S, ix % S] * (1.0 - fx) + tex[(iy + 1) % S, (ix + 1) % S] * fx
        return (a * (1.0 - fy) + b * fy).astype(np.float32)

    # Break the brightest strands into eddies at different radii and azimuths
    # so no single bright or dark stripe circles the shadow.
    chan_g = smoothstep(0.26, 0.74, orbit_field(13, 7, 5) * 0.70 + curl * 0.30)
    strand = 1.0 - np.abs(2.0 * orbit_field(52, 9, 4) - 1.0)
    f2 = smoothstep(0.26, 0.74, orbit_field(29, 8, 5))
    chan_r = (0.30 * f2 + 0.70 * strand ** 4) * (0.36 + 0.64 * chan_g)
    lane = orbit_field(25, 6, 5)
    chan_b = smoothstep(0.48, 0.75, lane + 0.17 * (0.5 - curl))
    mote = 1.0 - np.abs(2.0 * orbit_field(116, 22, 3) - 1.0)
    chan_a = mote ** 3 * (0.30 + 0.70 * f2)

    rgba = np.stack([chan_r, chan_g, chan_b, chan_a], axis=-1)
    save_dithered_rgba8(rgba, out_dir / "hs_disc_detail.png", srgb_rgb=False, seed=5120)
    print("  [HS] done: hs_disc_detail.png (1024x1024)")


def build_hs_dither(out_dir: Path) -> None:
    """Periodic, ranked blue noise. Remove low-frequency energy without changing the value range."""
    side = 32
    rng = np.random.default_rng(266216)
    freq = np.fft.fftfreq(side)
    radius_sq = freq[:, None] ** 2 + freq[None, :] ** 2
    high_pass = 1.0 - np.exp(-radius_sq / 0.08**2)
    noise = rng.random((side, side))
    for _ in range(10):
        filtered = np.fft.ifft2(np.fft.fft2(noise) * high_pass).real
        ranks = filtered.ravel().argsort().argsort().reshape((side, side))
        noise = (ranks + 0.5) / (side * side)
    Image.fromarray(np.rint(noise * 255.0).astype(np.uint8)).save(out_dir / "hs_dither.png")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--preview", type=Path, default=None, help="Optional dark-space preview PNG path (single plate)")
    parser.add_argument("--galaxy-only", action="store_true", help="Leave the existing Sun detail texture alone")
    parser.add_argument("--new-only", action="store_true", help="Generate only p2_sombrero..p5_dwarf, leaving p1_galaxy untouched")
    parser.add_argument("--plates", type=str, default="", help="Comma-separated plate stems to build (default: all 5)")
    parser.add_argument("--contact-sheet", type=Path, default=None, help="Optional 5-panel normal + 8x stretch contact sheet PNG")
    args = parser.parse_args()
    out_dir = Path(__file__).resolve().parent
    out_dir.mkdir(parents=True, exist_ok=True)

    if args.plates:
        wanted = [p.strip() for p in args.plates.split(",") if p.strip()]
        unknown = [p for p in wanted if p not in GALAXY_BUILDERS]
        if unknown:
            raise SystemExit(f"Unknown plate(s): {', '.join(unknown)}. Valid: {', '.join(GALAXY_BUILDERS)}")
    elif args.new_only:
        wanted = [p for p in GALAXY_BUILDERS if p != "p1_galaxy"]
    else:
        wanted = list(GALAXY_BUILDERS.keys())

    for stem in wanted:
        p_out = args.preview if (args.preview is not None and len(wanted) == 1) else None
        GALAXY_BUILDERS[stem](out_dir, p_out)

    if not args.galaxy_only and not args.new_only and not args.plates:
        build_hs_dither(out_dir)
        build_hs_disc_detail(out_dir)

    if args.contact_sheet is not None:
        render_contact_sheet(out_dir, args.contact_sheet)


if __name__ == "__main__":
    main()
