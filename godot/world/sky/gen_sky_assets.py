"""Deterministic high-precision generator for Voidsworn battle sky assets (issue #2662, R517).

Synthesizes:
  1. A 4096 x 2048 linear float32 master of the P1 inclined grand-design spiral galaxy
     (Hubble M81 / NGC 4414 inspired: warm 4200K golden-ivory bulge, thin branching dark
     dust lanes carving across the inner arms and lower bulge, luminous pearl-silver
     outer spiral arms beaded with discrete pinpoint OB star clusters, sparse coral-rose
     H-II star-forming knots, and a silky exponential outer halo), exported with
     sRGB emission + triangular dither + dust-only linear alpha to:
       - p1_galaxy_2048.png (2048 x 1024, High/Max runtime candidate)
       - p1_galaxy_1024.png (1024 x 512, default/A-B candidate)
       - p1_galaxy_512.png  (512 x 256, old-export A/B reference)
  2. A 1024 x 1024 seamless tileable linear RGBA8 polar accretion disc detail map
     (hs_disc_detail.png) shared by the Hollow Sun sky shader:
       - R: fine azimuthally sheared plasma filaments
       - G: broad sheared turbulent eddies
       - B: crisp dark magnetic / dust absorption lanes
       - A: high-frequency micro-filaments for 4K close-ups

Run:
  python godot/world/sky/gen_sky_assets.py [--preview PATH]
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
    parser.add_argument("--preview", type=Path, default=None, help="Optional dark-space preview PNG path")
    parser.add_argument("--galaxy-only", action="store_true", help="Leave the existing Sun detail texture alone")
    args = parser.parse_args()
    out_dir = Path(__file__).resolve().parent
    out_dir.mkdir(parents=True, exist_ok=True)
    build_p1_galaxy(out_dir, args.preview)
    build_hs_dither(out_dir)
    if not args.galaxy_only:
        build_hs_disc_detail(out_dir)


if __name__ == "__main__":
    main()
