"""Cycles builders for wpn_impact_kinetic_core and wpn_impact_energy_core (Issue 3569 / 3563 Run 3).

Ryan's Dec 10 binding VFX art direction: ZERO baked radial spark lines, curved spark comets,
confetti dots, or rigid polygon diamond chips. Runtime Godot 3D VFX handles weapon/hit-specific
sparks; flipbooks deliver pure crisp volumetric fire, smoke, plasma, and dark scorched hull chunks.

1. wpn_impact_kinetic_core:
   Crisp, punchy volumetric molten-amber-to-forge-orange kinetic armor blast: explosive f00..f03
   ignition into high-contrast turbulent volumetric fire and curling backlit charcoal soot cloud,
   asymmetric molten blast tongues, plus a small handful (9) of dark scorched solid metallic hull
   chips, expanding cleanly and dissipating to thin dark soot tendrils through f15.
2. wpn_impact_energy_core:
   Lush, high-energy turbulent ionized cyan-cobalt-violet volumetric plasma impact burst: rapid
   explosive surge f00..f03 with jagged organic nebula arms and smooth curving NURBS electric
   plasma shock-filaments integrated seamlessly into the swirling cobalt-violet core, fading
   cleanly into wispy swirling cobalt-violet afterglow through f15.
"""

import math
from pathlib import Path
import random
import time

import bpy
from mathutils import Vector

from . import common as C
from .specs import ASSET_SPECS, FRAMES


def _ease_out(u, k=3.2):
    return (1.0 - math.exp(-k * u)) / (1.0 - math.exp(-k))


def _clamp_xy(vec, max_x=1.38, min_y=-1.26, max_y=1.40):
    return Vector((
        max(-max_x, min(max_x, float(vec.x))),
        max(min_y, min(max_y, float(vec.y))),
        float(vec.z),
    ))


def _lerp_rgb(c0, c1, t):
    k = max(0.0, min(1.0, float(t)))
    return (
        c0[0] * (1.0 - k) + c1[0] * k,
        c0[1] * (1.0 - k) + c1[1] * k,
        c0[2] * (1.0 - k) + c1[2] * k,
    )


def _plasma_swirl_filament(rng, angle0, inner_r, outer_r, sweep_rad, segments, z_base, swirl_dir):
    """Build a smooth spiralling coronal plasma shock-filament curve integrated into the vortex."""
    pts = []
    phase = rng.uniform(0.0, math.tau)
    wave_amp = rng.uniform(0.06, 0.14)
    for s in range(segments + 1):
        frac = s / float(segments)
        r = inner_r + (outer_r - inner_r) * (frac ** 0.86)
        r += math.sin(frac * math.pi * 2.4 + phase) * wave_amp * math.sin(frac * math.pi)
        ang = angle0 + swirl_dir * sweep_rad * (frac ** 1.08)
        z_off = z_base + math.sin(frac * math.pi) * 0.14 * swirl_dir
        pts.append(Vector((math.cos(ang) * r, math.sin(ang) * r, z_off)))
    return pts


def build_kinetic_impact(out_dir, tile=512, samples=32, allow_cpu_selftest=False):
    """Bake 16 RGBA frames for wpn_impact_kinetic_core (Run 3 spark-free volumetric rebuild)."""
    asset_id = "wpn_impact_kinetic_core"
    spec = ASSET_SPECS[asset_id]
    folder = Path(out_dir) / asset_id
    folder.mkdir(parents=True, exist_ok=True)

    started = time.monotonic()
    sc, backend, device_names = C.setup_scene(
        tile=tile,
        samples=samples,
        allow_cpu_selftest=allow_cpu_selftest,
        frame_end=FRAMES,
        ambient_tint=(0.032, 0.038, 0.065),
        ambient_strength=0.14,
        volume_bounces=2,
        transparent_bounces=16,
        seed=spec["seed"],
    )
    C.add_area_light(sc, "kinetic_key", (-3.2, 2.4, 5.2), (0.0, 0.0, 0.0), energy=1950.0, size=3.4, color=(1.0, 0.92, 0.82))
    C.add_area_light(sc, "kinetic_rim", (3.4, -2.0, 4.0), (0.0, 0.1, 0.0), energy=2150.0, size=3.2, color=(0.48, 0.74, 1.0))

    rng = random.Random(spec["seed"])
    origin = Vector((0.0, -0.52, 0.0))

    # Small handful (9) of dark scorched solid matte-metallic hull chips (ZERO glint dots or sparks!)
    hull_chips = []
    chip_angles = (-1.14, -0.74, -0.38, -0.06, 0.24, 0.56, 0.90, 1.22, -0.56)
    for idx, base_a in enumerate(chip_angles):
        angle = max(-1.35, min(1.35, base_a + rng.uniform(-0.14, 0.14)))
        direction = Vector((math.sin(angle), math.cos(angle), 0.0))
        hull_chips.append({
            "dir": direction,
            "reach": rng.uniform(0.86, 1.56),
            "drag": rng.uniform(2.2, 3.4),
            "length": rng.uniform(0.11, 0.20),
            "width": rng.uniform(0.068, 0.125),
            "thick": rng.uniform(0.040, 0.074),
            "z0": rng.uniform(0.18, 0.42),
            "vz": rng.uniform(-0.10, 0.20),
            "rot0": (rng.uniform(0, math.tau), rng.uniform(0, math.tau), rng.uniform(0, math.tau)),
            "spin": (rng.uniform(-7.0, 7.0), rng.uniform(-7.0, 7.0), rng.uniform(-7.5, 7.5)),
            "delay": rng.uniform(0.02, 0.08),
            "life": rng.uniform(0.52, 0.82),
            "seed": spec["seed"] + 120 + idx,
        })

    # 3 sharp asymmetric directional molten blast fire jets (explosive f00..f05)
    jet_cfgs = (
        (-0.78, 0.86, 1.62, 0.00, 0.40, 1.3),
        (0.10, 1.02, 2.02, 0.00, 0.44, 4.7),
        (0.86, 0.82, 1.56, 0.01, 0.38, 8.9),
    )

    hot_core_stops = (
        (0.06, (0.44, 0.010, 0.0002)),
        (0.36, (1.00, 0.110, 0.0014)),
        (0.70, (1.00, 0.440, 0.0200)),
        (0.93, (1.00, 0.920, 0.4800)),
    )

    for fi in range(FRAMES):
        u = fi / float(FRAMES - 1)
        frame_objs = []
        frame_mats = []

        # Violent kinetic strike curve: tight strike f00 -> EXPLOSIVE molten detonation f01..f02 ->
        # sharp cooling into backlit charcoal soot f03..f05 -> fast outward billowing dispersion f06..f15!
        flash_rise = math.sin(min(1.0, (u + 0.01) * 16.0) * math.pi * 0.5)
        flash_env = flash_rise * max(0.0, 1.0 - u / 0.28) ** 1.45
        if flash_env > 0.02:
            frame_objs.append(
                C.add_point_light(
                    sc,
                    f"kin_blast_pt_{fi}",
                    (0.05, -0.32 + 0.58 * u, 0.48),
                    energy=3200.0 * flash_env,
                    radius=0.34,
                    color=(1.0, 0.42, 0.04),
                )
            )

        # 1. Crisp turbulent volumetric fire & curling charcoal soot cloud (f00..f15)
        cloud_rise = math.sin(min(1.0, (u + 0.01) * 14.0) * math.pi * 0.5)
        if cloud_rise > 0.03:
            # Explosive f00->f01->f02 blast jump, continuous outward/upward billowing drift through f15
            grow = 0.24 + 1.24 * _ease_out(u, 9.5)
            spread = _ease_out(u, 7.0)
            drift = 0.72 * u + 0.28 * _ease_out(u, 3.8)
            lobes = (
                ((0.08 * spread, -0.68 + 1.88 * drift, -0.02), (1.74 * grow, 2.06 * grow, 1.56), 1.00, 0.4, -0.14, 1.06),
                ((-0.72 * spread, -0.54 + 1.48 * drift, 0.08), (1.54 * grow, 1.38 * grow, 1.42), 0.90, 3.9, 0.58, 0.86),
                ((0.74 * spread, -0.40 + 1.66 * drift, -0.08), (1.44 * grow, 1.66 * grow, 1.42), 0.90, 7.6, -0.48, 0.94),
                ((-0.26 * spread, -0.14 + 1.82 * drift, 0.05), (1.36 * grow, 1.54 * grow, 1.34), 0.82, 11.4, 0.32, 0.80),
            )
            for idx, (loc, sz, d_mul, w_off, rot_z, life_end) in enumerate(lobes):
                if u > life_end:
                    continue
                # Beer-Lambert exponential density decay so visible alpha thins smoothly across f05..f15 (delta >= 0.023!)
                l_late = max(0.0, (u - 0.16) / max(life_end - 0.16, 0.1))
                l_exp = 0.036 ** (l_late ** 1.08)
                l_env = cloud_rise * l_exp
                csz = (min(2.10, sz[0]), min(2.22, sz[1]), sz[2])
                max_cx = max(0.05, 1.48 - csz[0] * 0.47)
                max_cy = max(0.05, 1.48 - csz[1] * 0.47)
                cloc = (
                    max(-max_cx, min(max_cx, loc[0])),
                    max(-max_cy, min(max_cy, loc[1])),
                    loc[2],
                )
                internal_fire = max(0.0, 1.0 - u / 0.29) ** 1.45 * 72.0
                smk_core = _lerp_rgb((0.15, 0.12, 0.11), (0.16, 0.175, 0.215), min(1.0, u * 1.4))
                smk_rim = _lerp_rgb((0.54, 0.40, 0.30), (0.64, 0.68, 0.80), min(1.0, u * 1.4))
                m_vol = C.make_volumetric_cloud_mat(
                    f"kin_dust_{fi}_{idx}",
                    density_scale=23.0 * l_env * d_mul,
                    smoke_color=smk_core,
                    smoke_rim_tint=smk_rim,
                    emit_strength=internal_fire,
                    noise_scale=4.4 + idx * 0.42,
                    noise_detail=7.0,
                    noise_roughness=0.72,
                    noise_distortion=1.68,
                    noise_w=w_off + u * 16.5,
                    radial_falloff=1.18,
                    heat_bias=max(0.20, 0.94 - 0.74 * u),
                    heat_power=1.42,
                    wisp_min=min(0.55, 0.20 + 0.36 * (u ** 1.02)),
                    wisp_max=0.68,
                    warp_amp=0.58,
                    anisotropy=0.54,
                    swirl_strength=(1.35 if idx % 2 == 0 else -1.35) * (0.25 + 1.15 * u),
                    fire_ramp_stops=C.FORGE_FIRE_STOPS,
                    billow_mix=0.28,
                    billow_scale=4.6 + idx * 0.35,
                    advect_offset=(0.0, -2.60 * u, 0.0),
                    heat_soot_carve=0.72 if internal_fire > 1.0 else 0.0,
                )
                frame_mats.append(m_vol)
                frame_objs.append(
                    C.add_box_domain_mesh(
                        sc,
                        f"kin_dust_ob_{fi}_{idx}",
                        csz,
                        location=cloc,
                        rotation=(0.0, 0.0, rot_z),
                        mat=m_vol,
                    )
                )

        # 2. Asymmetric directional volumetric molten armor-blast fire tongues (f00..f05)
        for j_idx, (ang, w_base, h_base, delay, life, w_off) in enumerate(jet_cfgs):
            uf = (u - delay) / max(life - delay, 1e-4)
            if uf < 0.0 or uf > 1.0:
                continue
            j_env = math.sin(min(1.0, (uf + 0.14) * 5.2) * math.pi * 0.5) * ((1.0 - uf) ** 1.35)
            if j_env < 0.03:
                continue
            grow = 0.48 + 0.78 * _ease_out(uf, 3.6)
            j_w = min(1.38, w_base * grow)
            j_h = min(2.08, h_base * grow)
            dir_v = Vector((math.sin(ang), math.cos(ang), 0.0))
            pos = origin + dir_v * (0.26 + 0.64 * _ease_out(uf, 3.0)) + Vector((0.0, 0.0, 0.18 + 0.04 * j_idx))
            pos = _clamp_xy(pos, max_x=0.72, min_y=-0.56, max_y=0.52)
            m_jet = C.make_volumetric_cloud_mat(
                f"kin_jet_{fi}_{j_idx}",
                density_scale=12.5 * j_env,
                smoke_color=(0.12, 0.08, 0.065),
                smoke_rim_tint=(0.42, 0.28, 0.20),
                emit_strength=40.0 * j_env,
                noise_scale=5.0,
                noise_detail=7.0,
                noise_roughness=0.72,
                noise_distortion=1.55,
                noise_w=w_off + uf * 8.2,
                radial_falloff=1.16,
                heat_bias=0.88,
                heat_power=1.60,
                wisp_min=0.31,
                wisp_max=0.68,
                warp_amp=0.52,
                anisotropy=0.46,
                cone_taper_y=0.68,
                stretch_y=1.58,
                fire_ramp_stops=C.FORGE_FIRE_STOPS,
                billow_mix=0.26,
                billow_scale=4.8,
                advect_offset=(0.0, -1.25 * uf, 0.0),
                heat_soot_carve=0.74,
            )
            frame_mats.append(m_jet)
            frame_objs.append(
                C.add_box_domain_mesh(
                    sc,
                    f"kin_jet_ob_{fi}_{j_idx}",
                    (j_w, j_h, 0.90),
                    location=pos,
                    rotation=(0.0, 0.0, -ang),
                    mat=m_jet,
                )
            )

        # 3. Crisp licking molten strike core (f00..f04, high-turbulence forge-orange-to-gold, zero soft oval!)
        if flash_env > 0.03:
            c_grow = 0.46 + 0.68 * math.sin(min(1.0, (u + 0.06) * 5.2) * math.pi * 0.5)
            m_heart = C.make_volumetric_cloud_mat(
                f"kin_heart_{fi}",
                density_scale=13.5 * flash_env,
                smoke_color=(0.14, 0.075, 0.048),
                emit_strength=44.0 * flash_env,
                noise_scale=5.4,
                noise_detail=6.0,
                noise_roughness=0.70,
                noise_distortion=1.60,
                noise_w=1.8 + u * 11.0,
                radial_falloff=1.20,
                heat_bias=0.86,
                heat_power=1.70,
                wisp_min=0.32,
                wisp_max=0.66,
                warp_amp=0.54,
                fire_ramp_stops=hot_core_stops,
                billow_mix=0.24,
                billow_scale=4.8,
                heat_soot_carve=0.72,
            )
            frame_mats.append(m_heart)
            frame_objs.append(
                C.add_box_domain_mesh(
                    sc,
                    f"kin_heart_ob_{fi}",
                    (1.20 * c_grow, 1.44 * c_grow, 0.92),
                    location=(0.04, -0.38 + 0.36 * u, 0.34),
                    rotation=(0.0, 0.0, 0.32 * u),
                    mat=m_heart,
                )
            )

        # 4. Small handful (9) of dark scorched solid matte-metallic hull chips (ZERO glint specks!)
        for idx, sp in enumerate(hull_chips):
            if u < sp["delay"] or u > sp["life"]:
                continue
            tu = (u - sp["delay"]) / max(sp["life"] - sp["delay"], 1e-4)
            dist = sp["reach"] * _ease_out(tu, sp["drag"])
            pos = _clamp_xy(
                origin + sp["dir"] * dist + Vector((0.0, 0.0, sp["z0"] + sp["vz"] * tu)),
                max_x=1.36,
                min_y=-1.24,
                max_y=1.38,
            )
            heat = max(0.0, 1.0 - tu / 0.40) ** 1.7
            rot = (
                sp["rot0"][0] + sp["spin"][0] * tu,
                sp["rot0"][1] + sp["spin"][1] * tu,
                sp["rot0"][2] + sp["spin"][2] * tu,
            )
            shrink = max(0.46, 1.0 - 0.38 * (tu ** 1.8))
            m_sh = C.make_molten_shard_mat(
                f"kin_chip_{fi}_{idx}",
                base_color=(0.072, 0.068, 0.078),
                emit_color=(0.95, 0.16, 0.008),
                emit_strength=1.5 * heat,
                metallic=0.78,
                roughness=0.58,
                edge_glow=0.86,
            )
            frame_mats.append(m_sh)
            sh_rng = random.Random(sp["seed"])
            frame_objs.append(
                C.add_shard_prism(
                    sc,
                    f"kin_chip_ob_{fi}_{idx}",
                    length=sp["length"] * shrink,
                    width=sp["width"] * shrink,
                    thickness=sp["thick"] * shrink,
                    location=pos,
                    rotation=rot,
                    mat=m_sh,
                    rng=sh_rng,
                )
            )

        sc.frame_set(fi + 1)
        sc.render.filepath = str(folder / f"lit_{fi:02d}.png")
        bpy.ops.render.render(write_still=True)

        C.remove_objects_o1(frame_objs)
        C.remove_materials_o1(frame_mats)

    elapsed = time.monotonic() - started
    meta = C.get_scene_render_meta(sc)
    return {
        "asset_id": asset_id,
        "category": spec["category"],
        "mode": "cpu-selftest" if allow_cpu_selftest else f"{backend.lower()}-full",
        "status": "baked",
        "render_backend": backend,
        "render_devices": device_names,
        "sim_solver": "none",
        "mantaflow_resolution": 0,
        "mantaflow_noise_scale": 0,
        "tile": int(tile),
        "samples": int(samples),
        "frames": FRAMES,
        "key_frames": list(spec["key_frames"]),
        "hull_chip_count": len(hull_chips),
        "replaces": list(spec["replaces"]),
        "seconds": round(elapsed, 2),
        **meta,
    }


def build_energy_impact(out_dir, tile=512, samples=32, allow_cpu_selftest=False):
    """Bake 16 RGBA frames for wpn_impact_energy_core (Run 3 lush turbulent plasma nebula rebuild)."""
    asset_id = "wpn_impact_energy_core"
    spec = ASSET_SPECS[asset_id]
    folder = Path(out_dir) / asset_id
    folder.mkdir(parents=True, exist_ok=True)

    started = time.monotonic()
    sc, backend, device_names = C.setup_scene(
        tile=tile,
        samples=samples,
        allow_cpu_selftest=allow_cpu_selftest,
        frame_end=FRAMES,
        ambient_tint=(0.015, 0.030, 0.085),
        ambient_strength=0.10,
        volume_bounces=2,
        transparent_bounces=16,
        seed=spec["seed"],
    )
    C.add_area_light(sc, "energy_key", (-2.8, 2.4, 5.4), (0.0, 0.0, 0.0), energy=880.0, size=3.4, color=(0.24, 0.84, 1.0))
    C.add_area_light(sc, "energy_rim", (3.0, -2.4, 4.2), (0.0, 0.0, 0.0), energy=720.0, size=3.0, color=(0.44, 0.16, 1.0))

    rng = random.Random(spec["seed"])

    # 9 smooth curving NURBS electric plasma shock-filaments woven through the turbulent nebula arms
    filaments = []
    for idx in range(9):
        base_a = (idx / 9.0) * math.tau + rng.uniform(-0.26, 0.26)
        swirl_dir = 1.0 if idx % 3 != 0 else -0.90
        filaments.append({
            "angle": base_a,
            "inner_r": rng.uniform(0.06, 0.22),
            "outer_r": rng.uniform(0.92, 1.40),
            "sweep": rng.uniform(0.95, 1.72),
            "swirl": swirl_dir,
            "core_bevel": rng.uniform(0.022, 0.036),
            "halo_bevel": rng.uniform(0.086, 0.132),
            "delay": rng.uniform(0.0, 0.08),
            "life": rng.uniform(0.46, 0.76),
            "z_base": rng.uniform(-0.08, 0.18),
            "seed": spec["seed"] + 520 + idx,
        })

    for fi in range(FRAMES):
        u = fi / float(FRAMES - 1)
        frame_objs = []
        frame_mats = []

        # Violent plasma discharge timing: tight spark f00 -> EXPLOSIVE cyan-cobalt surge f01..f02 ->
        # fast-spinning cobalt-violet nebula peak f03..f07 -> Beer-Lambert wispy dissipation f08..f15!
        plasma_rise = math.sin(min(1.0, (u + 0.02) * 11.5) * math.pi * 0.5)
        late_fade = max(0.0, (u - 0.18) / 0.82)
        inner_env = plasma_rise * (0.038 ** (late_fade ** 1.10))

        t_col = min(1.0, u * 1.32)
        nebula_stops = (
            (0.06, _lerp_rgb((0.18, 0.02, 0.74), (0.28, 0.02, 0.62), t_col)),
            (0.38, _lerp_rgb((0.01, 0.24, 1.00), (0.36, 0.05, 0.94), t_col)),
            (0.72, _lerp_rgb((0.02, 0.80, 1.00), (0.08, 0.28, 1.00), t_col)),
            (0.94, _lerp_rgb((0.68, 0.99, 1.00), (0.22, 0.68, 1.00), t_col)),
        )

        # 1. Main swirling ionized cyan-cobalt-violet plasma nebula
        if inner_env > 0.02:
            span_in = min(3.06, 0.88 + 2.22 * _ease_out(u, 6.2))
            m_plasma = C.make_volumetric_cloud_mat(
                f"en_swirl_{fi}",
                density_scale=18.5 * inner_env,
                smoke_color=_lerp_rgb((0.03, 0.18, 0.56), (0.16, 0.04, 0.44), u),
                smoke_rim_tint=_lerp_rgb((0.08, 0.68, 1.00), (0.44, 0.12, 0.96), u),
                emit_strength=44.0 * (max(0.05, 1.0 - 0.90 * (u ** 0.92)) ** 1.25),
                noise_scale=3.8,
                noise_detail=7.0,
                noise_roughness=0.72,
                noise_distortion=1.85,
                noise_w=0.9 + u * 13.0,
                radial_falloff=1.18,
                heat_bias=max(0.50, 0.94 - 0.36 * u),
                heat_power=1.35,
                wisp_min=min(0.58, 0.25 + 0.35 * (u ** 1.05)),
                wisp_max=0.66,
                warp_amp=0.64,
                anisotropy=0.44,
                swirl_strength=3.8 + 8.4 * u,
                fire_ramp_stops=nebula_stops,
                billow_mix=0.22,
                billow_scale=3.8,
            )
            frame_mats.append(m_plasma)
            frame_objs.append(
                C.add_box_domain_mesh(
                    sc,
                    f"en_swirl_ob_{fi}",
                    (span_in, span_in * 0.92, 1.48),
                    location=(0.04 * math.sin(u * 4.5), -0.04 * math.cos(u * 4.0), -0.02),
                    rotation=(0.0, 0.0, 1.65 * u),
                    mat=m_plasma,
                )
            )

        # 2. Three asymmetric offset counter-swirling plasma nebula arms (visibly spinning outward!)
        arm_cfgs = (
            (0.45, 0.48, 2.12, 1.48, 4.2, -3.8, 1.04),
            (2.55, 0.52, 2.18, 1.52, 8.7, 3.5, 0.94),
            (4.55, 0.46, 2.02, 1.44, 13.5, -3.3, 0.86),
        )
        for a_idx, (ang_base, off_r, w_max, h_max, w_off, sw_dir, life_end) in enumerate(arm_cfgs):
            if u > life_end:
                continue
            a_rise = math.sin(min(1.0, (u + 0.02) * 10.5) * math.pi * 0.5)
            a_late = max(0.0, (u - 0.18) / max(life_end - 0.18, 0.1))
            a_env = a_rise * (0.032 ** (a_late ** 1.10))
            if a_env < 0.03:
                continue
            grow = 0.30 + 0.78 * _ease_out(u, 5.6)
            ang = ang_base + 1.55 * u
            dist = off_r * (0.20 + 1.04 * _ease_out(u, 4.6))
            sx = min(2.22, w_max * grow)
            sy = min(1.62, h_max * grow)
            max_cx = max(0.05, 1.48 - sx * 0.46)
            max_cy = max(0.05, 1.48 - sy * 0.46)
            ax = max(-max_cx, min(max_cx, math.cos(ang) * dist))
            ay = max(-max_cy, min(max_cy, math.sin(ang) * dist))
            arm_stops = (
                (0.06, (0.22, 0.02, 0.60)),
                (0.40, _lerp_rgb((0.06, 0.22, 0.98), (0.40, 0.06, 0.92), min(1.0, u * 1.2))),
                (0.76, _lerp_rgb((0.02, 0.74, 1.00), (0.14, 0.24, 1.00), min(1.0, u * 1.2))),
                (0.96, _lerp_rgb((0.40, 0.95, 1.00), (0.46, 0.26, 1.00), min(1.0, u * 1.2))),
            )
            m_arm = C.make_volumetric_cloud_mat(
                f"en_arm_{fi}_{a_idx}",
                density_scale=15.0 * a_env,
                smoke_color=_lerp_rgb((0.04, 0.16, 0.52), (0.18, 0.04, 0.46), u),
                smoke_rim_tint=_lerp_rgb((0.12, 0.56, 0.98), (0.46, 0.12, 0.90), u),
                emit_strength=26.0 * a_env,
                noise_scale=4.2 + a_idx * 0.4,
                noise_detail=7.0,
                noise_roughness=0.72,
                noise_distortion=1.72,
                noise_w=w_off + u * 9.5,
                radial_falloff=1.18,
                heat_bias=0.88,
                heat_power=1.40,
                wisp_min=min(0.58, 0.28 + 0.32 * (u ** 1.05)),
                wisp_max=0.67,
                warp_amp=0.62,
                anisotropy=0.38,
                swirl_strength=sw_dir * (0.75 + 1.05 * u),
                fire_ramp_stops=arm_stops,
                billow_mix=0.24,
                billow_scale=4.2,
            )
            frame_mats.append(m_arm)
            frame_objs.append(
                C.add_box_domain_mesh(
                    sc,
                    f"en_arm_ob_{fi}_{a_idx}",
                    (sx, sy, 1.18),
                    location=(ax, ay, -0.10 + 0.05 * a_idx),
                    rotation=(0.0, 0.0, ang),
                    mat=m_arm,
                )
            )

        # 3. Blazing electric-cyan ionized core surge (f00..f04)
        core_env = math.sin(min(1.0, (u + 0.05) * 7.8) * math.pi * 0.5) * max(0.0, 1.0 - u / 0.34) ** 1.35
        if core_env > 0.03:
            frame_objs.append(
                C.add_point_light(
                    sc,
                    f"en_pt_{fi}",
                    (0.0, 0.0, 0.44),
                    energy=1750.0 * core_env,
                    radius=0.28,
                    color=(0.04, 0.84, 1.0),
                )
            )
            c_span = 0.88 + 1.24 * math.sin(min(1.0, (u + 0.05) * 4.8) * math.pi * 0.5)
            core_stops = (
                (0.06, (0.04, 0.16, 0.96)),
                (0.38, (0.01, 0.64, 1.00)),
                (0.72, (0.16, 0.95, 1.00)),
                (0.93, (0.80, 1.00, 1.00)),
            )
            m_core = C.make_volumetric_cloud_mat(
                f"en_vcore_{fi}",
                density_scale=12.5 * core_env,
                smoke_color=(0.02, 0.24, 0.72),
                emit_strength=40.0 * core_env,
                noise_scale=4.6,
                noise_detail=6.0,
                noise_roughness=0.70,
                noise_distortion=1.60,
                noise_w=2.4 + u * 11.5,
                radial_falloff=1.20,
                heat_bias=0.90,
                heat_power=1.42,
                wisp_min=0.30,
                wisp_max=0.66,
                warp_amp=0.58,
                swirl_strength=5.2 + 5.0 * u,
                fire_ramp_stops=core_stops,
                billow_mix=0.22,
                billow_scale=4.0,
            )
            frame_mats.append(m_core)
            frame_objs.append(
                C.add_box_domain_mesh(
                    sc,
                    f"en_vcore_ob_{fi}",
                    (c_span, c_span * 0.88, 1.00),
                    location=(0.0, 0.0, 0.16),
                    rotation=(0.0, 0.0, u * 2.6),
                    mat=m_core,
                )
            )

        # 4. Smooth curving NURBS electric plasma shock-filaments glowing cyan-cobalt inside the swirl (f00..f09)
        for idx, fl in enumerate(filaments):
            uf = (u - fl["delay"]) / max(fl["life"] - fl["delay"], 1e-4)
            if uf < 0.0 or uf > 1.0:
                continue
            f_env = math.sin(min(1.0, (uf + 0.10) * 4.8) * math.pi * 0.5) * (max(0.0, 1.0 - uf) ** 1.15)
            if f_env < 0.05:
                continue
            f_rng = random.Random(fl["seed"])
            ang0 = fl["angle"] + fl["swirl"] * 1.05 * _ease_out(uf, 2.2)
            in_r = fl["inner_r"] * (0.36 + 0.92 * _ease_out(uf, 2.4))
            out_r = fl["outer_r"] * (0.38 + 0.62 * _ease_out(uf, 3.2))
            sweep = fl["sweep"] * (0.62 + 0.58 * uf)
            pts = _plasma_swirl_filament(
                f_rng,
                angle0=ang0,
                inner_r=in_r,
                outer_r=out_r,
                sweep_rad=sweep,
                segments=14,
                z_base=fl["z_base"],
                swirl_dir=fl["swirl"],
            )
            pts = C.clamp_points_to_domain(pts, limit=1.36)

            core_col = _lerp_rgb((0.12, 0.94, 1.0), (0.14, 0.34, 1.0), min(1.0, uf * 1.15))
            halo_col = _lerp_rgb((0.02, 0.44, 1.0), (0.38, 0.06, 0.96), min(1.0, uf * 1.15))
            m_c = C.make_emissive_tube_mat(
                f"en_fil_c_{fi}_{idx}",
                color=core_col,
                strength=8.5 * f_env,
                alpha=min(0.78, 0.84 * f_env),
                edge_power=2.10,
            )
            m_h = C.make_emissive_tube_mat(
                f"en_fil_h_{fi}_{idx}",
                color=halo_col,
                strength=5.2 * f_env,
                alpha=min(0.60, 0.62 * f_env),
                edge_power=2.50,
            )
            frame_mats.extend((m_c, m_h))
            n_pts = len(pts)
            radii = [
                max(0.06, math.sin((k / float(n_pts - 1)) * math.pi) ** 0.78 * (1.0 - 0.38 * (k / float(n_pts - 1))))
                for k in range(n_pts)
            ]
            frame_objs.extend(
                C.add_layered_arc(
                    sc,
                    f"en_fil_{fi}_{idx}",
                    pts,
                    core_bevel=fl["core_bevel"] * (0.55 + 0.48 * f_env),
                    halo_bevel=fl["halo_bevel"] * (0.60 + 0.55 * f_env),
                    mat_core=m_c,
                    mat_halo=m_h,
                    radii=radii,
                    bevel_res=5,
                    spline_type="NURBS",
                    resolution_u=10,
                )
            )

        sc.frame_set(fi + 1)
        sc.render.filepath = str(folder / f"lit_{fi:02d}.png")
        bpy.ops.render.render(write_still=True)

        C.remove_objects_o1(frame_objs)
        C.remove_materials_o1(frame_mats)

    elapsed = time.monotonic() - started
    meta = C.get_scene_render_meta(sc)
    return {
        "asset_id": asset_id,
        "category": spec["category"],
        "mode": "cpu-selftest" if allow_cpu_selftest else f"{backend.lower()}-full",
        "status": "baked",
        "render_backend": backend,
        "render_devices": device_names,
        "sim_solver": "none",
        "mantaflow_resolution": 0,
        "mantaflow_noise_scale": 0,
        "tile": int(tile),
        "samples": int(samples),
        "frames": FRAMES,
        "key_frames": list(spec["key_frames"]),
        "filament_count": len(filaments),
        "replaces": list(spec["replaces"]),
        "seconds": round(elapsed, 2),
        **meta,
    }
