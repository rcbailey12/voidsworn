"""Cycles builders for wpn_impact_kinetic_core and wpn_impact_energy_core (Issue 3563 Stage 1).

1. wpn_impact_kinetic_core:
   Directional armor-impact blast (+Y from contact point) with an incandescent molten strike cone,
   turbulent 3D Cycles volumetric smoke billows, and 48 sharp 3D flying white-hot metal spall
   shards and curved spark streaks.
2. wpn_impact_energy_core:
   Plasma/beam/null/crystal impact with neutral bright white-cyan core flash, sculpted volumetric
   expanding energy shock ring, crisp branching 3D plasma filaments, and vaporized hull flare.
"""

import math
from pathlib import Path
import random
import time

import bpy
from mathutils import Euler, Vector

from . import common as C
from .specs import ASSET_SPECS, FRAMES


def _ease_out(u, k=3.4):
    return (1.0 - math.exp(-k * u)) / (1.0 - math.exp(-k))


def _clamp_xy(vec, max_x=1.42, min_y=-1.26, max_y=1.46):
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


def _branch_polyline(rng, start, direction, length, segments, jitter, bend):
    """Build a jagged, organically curving 3D plasma filament polyline."""
    d = Vector(direction).normalized()
    side = Vector((-d.y, d.x, 0.0))
    pts = [Vector(start)]
    pos = Vector(start)
    ang = 0.0
    step_len = length / float(segments)
    for s in range(1, segments + 1):
        frac = s / float(segments)
        ang += (bend / segments) + rng.uniform(-jitter, jitter)
        cur_d = d * math.cos(ang) + side * math.sin(ang)
        pos = pos + cur_d * step_len
        pts.append(Vector((pos.x, pos.y, start.z + rng.uniform(-0.08, 0.08) * frac)))
    return pts


def build_kinetic_impact(out_dir, tile=512, samples=32, allow_cpu_selftest=False):
    """Bake 16 RGBA frames for wpn_impact_kinetic_core."""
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
        ambient_tint=(0.07, 0.07, 0.11),
        ambient_strength=0.16,
        volume_bounces=2,
        transparent_bounces=14,
    )
    C.add_area_light(sc, "kinetic_key", (-3.2, 2.2, 5.2), (0.0, 0.1, 0.0), energy=820.0, size=3.4, color=(1.0, 0.92, 0.80))
    C.add_area_light(sc, "kinetic_rim", (3.0, -2.4, 4.2), (0.0, 0.0, 0.0), energy=420.0, size=3.0, color=(0.68, 0.78, 1.0))

    rng = random.Random(spec["seed"])
    origin = Vector((0.0, -0.78, 0.0))

    # 48 total spall/spark trajectories: 24 3D jagged metal spall shards + 24 curved glowing spark streaks
    spall_specs = []
    for idx in range(24):
        angle = rng.gauss(0.0, 0.62)
        angle = max(-1.28, min(1.28, angle))
        direction = Vector((math.sin(angle), math.cos(angle), 0.0))
        spall_specs.append({
            "dir": direction,
            "reach": rng.uniform(1.15, 2.22),
            "drag": rng.uniform(2.0, 3.6),
            "length": rng.uniform(0.11, 0.24),
            "width": rng.uniform(0.045, 0.095),
            "thick": rng.uniform(0.030, 0.065),
            "z0": rng.uniform(-0.18, 0.24),
            "vz": rng.uniform(-0.16, 0.26),
            "rot0": (rng.uniform(0, math.tau), rng.uniform(0, math.tau), rng.uniform(0, math.tau)),
            "spin": (rng.uniform(-7.0, 7.0), rng.uniform(-7.0, 7.0), rng.uniform(-8.0, 8.0)),
            "life": rng.uniform(0.68, 1.0),
            "seed": spec["seed"] + 100 + idx,
        })

    spark_specs = []
    for idx in range(24):
        angle = rng.gauss(0.0, 0.74)
        angle = max(-1.42, min(1.42, angle))
        direction = Vector((math.sin(angle), math.cos(angle), 0.0))
        spark_specs.append({
            "dir": direction,
            "reach": rng.uniform(1.10, 2.24),
            "drag": rng.uniform(2.2, 4.0),
            "bend": rng.choice((-1.0, 1.0)) * rng.uniform(0.45, 1.25),
            "tail_frac": rng.uniform(0.24, 0.42),
            "bevel": rng.uniform(0.015, 0.030),
            "life": rng.uniform(0.48, 0.96),
            "z0": rng.uniform(-0.12, 0.22),
            "seed": spec["seed"] + 300 + idx,
        })

    for fi in range(FRAMES):
        u = fi / float(FRAMES - 1)
        frame_objs = []
        frame_mats = []

        # 1. Turbulent hot smoke puff (3 overlapping 3D procedural volume billows)
        smoke_env = math.sin(min(1.0, (u + 0.05) * 3.2) * math.pi * 0.5) * ((1.0 - 0.58 * u) ** 1.15)
        if smoke_env > 0.03:
            billow_growth = 0.55 + 0.92 * _ease_out(u, 2.6)
            lobes = (
                ((0.0, -0.52 + 0.62 * _ease_out(u, 2.4), -0.05), (1.72 * billow_growth, 1.88 * billow_growth, 1.15), 1.0, 0.1),
                ((-0.44 * billow_growth, -0.45 + 0.44 * _ease_out(u, 2.2), 0.06), (1.28 * billow_growth, 1.32 * billow_growth, 0.95), 0.82, 3.7),
                ((0.46 * billow_growth, -0.40 + 0.48 * _ease_out(u, 2.2), -0.08), (1.24 * billow_growth, 1.36 * billow_growth, 0.95), 0.80, 7.1),
            )
            for idx, (loc, sz, d_mul, w_off) in enumerate(lobes):
                clamped_sz = (min(2.65, sz[0]), min(2.68, sz[1]), sz[2])
                clamped_loc = (
                    max(-0.55, min(0.55, loc[0])),
                    max(-0.55, min(0.32, loc[1])),
                    loc[2],
                )
                heat_here = max(0.0, (1.0 - u * 1.45)) * 7.5
                m_vol = C.make_volumetric_cloud_mat(
                    f"kin_smoke_{fi}_{idx}",
                    density_scale=5.6 * smoke_env * d_mul,
                    smoke_color=_lerp_rgb((0.36, 0.30, 0.26), (0.18, 0.16, 0.21), u),
                    emit_inner=(1.0, 0.94, 0.76),
                    emit_outer=(1.0, 0.30, 0.04),
                    emit_strength=heat_here,
                    noise_scale=2.9 + idx * 0.4,
                    noise_w=w_off + u * 2.4,
                    radial_falloff=1.22,
                    heat_bias=max(0.22, 0.66 - 0.35 * u),
                )
                frame_mats.append(m_vol)
                ob = C.add_box_domain_mesh(sc, f"kin_vol_{fi}_{idx}", clamped_sz, location=clamped_loc, mat=m_vol)
                frame_objs.append(ob)

        # 2. Incandescent molten strike cone + contact flash disc
        flash_env = max(0.0, 1.0 - u / 0.62) ** 1.35
        if flash_env > 0.02:
            cone_h = 0.78 + 0.78 * _ease_out(min(1.0, u * 2.2), 3.0)
            cone_w = 0.68 + 0.68 * _ease_out(min(1.0, u * 1.9), 2.8)
            m_cone = C.make_radial_glow_disc_mat(
                f"kin_cone_{fi}",
                stops=((0.0, 0.0), (0.28, 0.32), (0.62, 0.85), (0.88, 1.0), (1.0, 1.0)),
                color_inner=(1.0, 0.99, 0.90),
                color_outer=(1.0, 0.40, 0.05),
                strength=9.5 * flash_env,
                noise_amp=0.45,
                noise_scale=4.2,
                noise_w=2.1 + u * 3.5,
                alpha_gain=1.25 * flash_env,
            )
            frame_mats.append(m_cone)
            cone_ob = C.add_uv_disc(
                sc,
                f"kin_cone_ob_{fi}",
                radius_x=min(1.22, cone_w),
                radius_y=min(1.30, cone_h),
                location=(0.0, -0.52 + 0.36 * u, 0.34),
                segs=48,
                mat=m_cone,
            )
            frame_objs.append(cone_ob)

            m_core = C.make_radial_glow_disc_mat(
                f"kin_core_{fi}",
                stops=((0.0, 0.0), (0.45, 0.55), (0.82, 1.0), (1.0, 1.0)),
                color_inner=(1.0, 1.0, 0.95),
                color_outer=(1.0, 0.72, 0.22),
                strength=12.0 * (flash_env ** 1.2),
                noise_amp=0.22,
                noise_scale=5.0,
                noise_w=u * 4.0,
                alpha_gain=1.4 * flash_env,
            )
            frame_mats.append(m_core)
            core_ob = C.add_uv_disc(
                sc,
                f"kin_core_ob_{fi}",
                radius_x=0.38 + 0.24 * flash_env,
                radius_y=0.34 + 0.22 * flash_env,
                location=(0.0, -0.70, 0.42),
                segs=36,
                mat=m_core,
            )
            frame_objs.append(core_ob)

        # 3. 24 sharp 3D flying white-hot metal spall shards
        for idx, sp in enumerate(spall_specs):
            if u > sp["life"]:
                continue
            tu = u / sp["life"]
            dist = sp["reach"] * _ease_out(tu, sp["drag"])
            pos = _clamp_xy(origin + sp["dir"] * dist + Vector((0.0, 0.0, sp["z0"] + sp["vz"] * tu)))
            heat = max(0.0, 1.0 - tu) ** 1.15
            rot = (
                sp["rot0"][0] + sp["spin"][0] * tu,
                sp["rot0"][1] + sp["spin"][1] * tu,
                sp["rot0"][2] + sp["spin"][2] * tu,
            )
            shrink = max(0.35, 1.0 - 0.50 * (tu ** 1.8))
            emit_col = _lerp_rgb((1.0, 0.97, 0.85), (1.0, 0.28, 0.04), min(1.0, tu * 1.35))
            m_sh = C.make_molten_shard_mat(
                f"kin_sh_{fi}_{idx}",
                base_color=(0.30, 0.28, 0.28),
                emit_color=emit_col,
                emit_strength=7.5 * heat + 0.25,
                metallic=0.86,
                roughness=0.32,
            )
            frame_mats.append(m_sh)
            sh_rng = random.Random(sp["seed"])
            sh_ob = C.add_shard_prism(
                sc,
                f"kin_shard_{fi}_{idx}",
                length=sp["length"] * shrink,
                width=sp["width"] * shrink,
                thickness=sp["thick"] * shrink,
                location=pos,
                rotation=rot,
                mat=m_sh,
                rng=sh_rng,
            )
            frame_objs.append(sh_ob)

        # 4. 24 curved glowing spark streaks radiating outward
        for idx, sk in enumerate(spark_specs):
            if u > sk["life"]:
                continue
            tu = u / sk["life"]
            sk_rng = random.Random(sk["seed"])
            full_pts = C.bent_spark_path(
                origin + Vector((0.0, 0.0, sk["z0"] + 0.22)),
                sk["dir"],
                sk["reach"],
                sk["bend"],
                steps=12,
                z_arc=0.14,
                rng=sk_rng,
            )
            head_s = max(0.08, _ease_out(tu, sk["drag"]))
            tail_s = max(0.0, head_s - sk["tail_frac"] * (1.0 - 0.45 * tu))
            sub_pts = []
            for k in range(7):
                s = tail_s + (head_s - tail_s) * (k / 6.0)
                f_idx = s * (len(full_pts) - 1)
                i0 = int(min(len(full_pts) - 2, math.floor(f_idx)))
                frac = f_idx - i0
                pt = full_pts[i0].lerp(full_pts[i0 + 1], frac)
                sub_pts.append(_clamp_xy(pt))
            heat = max(0.05, max(0.0, 1.0 - tu) ** 1.1)
            col = _lerp_rgb((1.0, 0.98, 0.86), (1.0, 0.34, 0.04), min(1.0, tu * 1.3))
            m_sp = C.make_emissive_tube_mat(
                f"kin_spark_{fi}_{idx}",
                color=col,
                strength=9.0 * heat,
                alpha=min(1.0, 1.35 * heat),
                edge_power=1.45,
            )
            frame_mats.append(m_sp)
            radii = [0.22 + 0.78 * (k / 6.0) for k in range(7)]
            sp_ob = C.add_curve_object(
                sc,
                f"kin_streak_{fi}_{idx}",
                sub_pts,
                bevel=sk["bevel"] * (0.65 + 0.55 * heat),
                mat=m_sp,
                radii=radii,
            )
            frame_objs.append(sp_ob)

        sc.frame_set(fi + 1)
        sc.render.filepath = str(folder / f"lit_{fi:02d}.png")
        bpy.ops.render.render(write_still=True)

        C.remove_objects_o1(frame_objs)
        C.remove_materials_o1(frame_mats)

    elapsed = time.monotonic() - started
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
        "spall_shard_count": len(spall_specs),
        "spark_streak_count": len(spark_specs),
        "replaces": list(spec["replaces"]),
        "seconds": round(elapsed, 2),
    }


def build_energy_impact(out_dir, tile=512, samples=32, allow_cpu_selftest=False):
    """Bake 16 RGBA frames for wpn_impact_energy_core."""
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
        ambient_tint=(0.04, 0.08, 0.14),
        ambient_strength=0.10,
        volume_bounces=2,
        transparent_bounces=14,
    )
    C.add_area_light(sc, "energy_key", (-2.6, 2.2, 5.5), (0.0, 0.0, 0.0), energy=650.0, size=3.5, color=(0.82, 0.96, 1.0))

    rng = random.Random(spec["seed"])

    # 14 primary branching plasma filaments radiating from core
    filaments = []
    for idx in range(14):
        base_a = (idx / 14.0) * math.tau + rng.uniform(-0.16, 0.16)
        filaments.append({
            "angle": base_a,
            "reach": rng.uniform(0.95, 1.38),
            "bend": rng.choice((-1.0, 1.0)) * rng.uniform(0.42, 1.10),
            "bevel": rng.uniform(0.020, 0.036),
            "delay": rng.uniform(0.0, 0.12),
            "life": rng.uniform(0.58, 0.96),
            "fork_at": rng.uniform(0.35, 0.65),
            "fork_side": rng.choice((-1.0, 1.0)),
            "seed": spec["seed"] + 500 + idx,
        })

    for fi in range(FRAMES):
        u = fi / float(FRAMES - 1)
        frame_objs = []
        frame_mats = []

        # 1. Vaporized hull flare + volumetric ionized plasma mist
        mist_env = math.sin(min(1.0, (u + 0.06) * 3.8) * math.pi * 0.5) * ((1.0 - 0.68 * u) ** 1.1)
        if mist_env > 0.02:
            mist_span = min(2.62, 1.15 + 1.48 * _ease_out(u, 2.5))
            m_mist = C.make_volumetric_cloud_mat(
                f"en_mist_{fi}",
                density_scale=3.4 * mist_env,
                smoke_color=(0.72, 0.92, 1.0),
                emit_inner=(1.0, 1.0, 1.0),
                emit_outer=(0.45, 0.88, 1.0),
                emit_strength=5.8 * mist_env,
                noise_scale=3.6,
                noise_w=1.4 + u * 3.2,
                radial_falloff=1.45,
                heat_bias=0.72,
            )
            frame_mats.append(m_mist)
            mist_ob = C.add_box_domain_mesh(sc, f"en_mist_ob_{fi}", (mist_span, mist_span, 0.85), location=(0.0, 0.0, -0.10), mat=m_mist)
            frame_objs.append(mist_ob)

        # 2. Intense neutral white-cyan core flash
        core_env = max(0.0, 1.0 - u / 0.72) ** 1.25
        if core_env > 0.02:
            core_r = 0.42 + 0.55 * math.sin(min(1.0, u * 2.8) * math.pi * 0.5) * (1.0 - 0.35 * u)
            m_core = C.make_radial_glow_disc_mat(
                f"en_core_{fi}",
                stops=((0.0, 0.0), (0.30, 0.40), (0.68, 0.92), (0.88, 1.0), (1.0, 1.0)),
                color_inner=(1.0, 1.0, 1.0),
                color_outer=(0.62, 0.94, 1.0),
                strength=13.0 * core_env,
                noise_amp=0.28,
                noise_scale=5.2,
                noise_w=u * 4.5,
                alpha_gain=1.35 * core_env,
            )
            frame_mats.append(m_core)
            frame_objs.append(C.add_uv_disc(sc, f"en_core_ob_{fi}", core_r, core_r, location=(0.0, 0.0, 0.32), segs=48, mat=m_core))

        # 3. Volumetric expanding energy shock ring (primary + inner harmonic echo)
        ring_specs = (
            (0.00, 1.24, 0.11, 1.0, 6),
            (0.16, 1.06, 0.065, 0.65, 8),
        )
        for r_idx, (delay, max_rad, minor_base, gain, wfreq) in enumerate(ring_specs):
            uf = (u - delay) / max(1.0 - delay, 1e-4)
            if uf <= 0.0:
                continue
            r_env = math.sin(min(1.0, (uf + 0.06) * 4.2) * math.pi * 0.5) * (max(0.0, 1.0 - uf) ** 0.78)
            if r_env < 0.02:
                continue
            rad = 0.24 + _ease_out(uf, 2.7) * (max_rad - 0.24)
            minor = minor_base * (1.25 - 0.55 * uf)
            m_ring = C.make_emissive_tube_mat(
                f"en_ring_{fi}_{r_idx}",
                color=_lerp_rgb((0.96, 0.99, 1.0), (0.50, 0.90, 1.0), min(1.0, uf * 1.15)),
                strength=8.5 * gain * r_env,
                alpha=min(1.0, 1.15 * gain * r_env),
                edge_power=1.65,
            )
            frame_mats.append(m_ring)
            ring_ob = C.add_torus_mesh(
                sc,
                f"en_ring_ob_{fi}_{r_idx}",
                major_r=rad,
                minor_r=minor,
                maj_segs=56,
                min_segs=14,
                location=(0.0, 0.0, 0.14 - 0.06 * r_idx),
                wobble_amp=0.055,
                wobble_freq=wfreq,
                phase=u * 3.2 + r_idx * 1.9,
                mat=m_ring,
            )
            frame_objs.append(ring_ob)

        # 4. Crisp branching 3D plasma filaments
        for idx, fil in enumerate(filaments):
            uf = (u - fil["delay"]) / max(fil["life"] - fil["delay"], 1e-4)
            if uf < 0.0 or uf > 1.0:
                continue
            f_env = math.sin(min(1.0, (uf + 0.08) * 3.8) * math.pi * 0.5) * (max(0.0, 1.0 - uf) ** 0.85)
            if f_env < 0.03:
                continue
            f_rng = random.Random(fil["seed"] + fi * 13)
            ang = fil["angle"] + 0.12 * math.sin(u * 5.0 + idx)
            direction = Vector((math.cos(ang), math.sin(ang), 0.0))
            reach = fil["reach"] * (0.35 + 0.65 * _ease_out(uf, 3.0))
            pts = _branch_polyline(
                f_rng,
                Vector((0.0, 0.0, 0.22)),
                direction,
                reach,
                segments=8,
                jitter=0.22,
                bend=fil["bend"],
            )
            pts = C.clamp_points_to_domain(pts, limit=1.40)
            m_fil = C.make_emissive_tube_mat(
                f"en_fil_{fi}_{idx}",
                color=_lerp_rgb((1.0, 1.0, 1.0), (0.55, 0.93, 1.0), min(1.0, uf * 1.2)),
                strength=10.5 * f_env,
                alpha=min(1.0, 1.25 * f_env),
                edge_power=1.35,
            )
            frame_mats.append(m_fil)
            radii = [max(0.10, 1.0 - 0.88 * (k / (len(pts) - 1))) for k in range(len(pts))]
            frame_objs.append(C.add_curve_object(sc, f"en_fil_ob_{fi}_{idx}", pts, bevel=fil["bevel"] * (0.65 + 0.5 * f_env), mat=m_fil, radii=radii))

            # Secondary fork branch from mid-trunk
            fork_i = max(1, min(len(pts) - 2, int(fil["fork_at"] * (len(pts) - 1))))
            fork_dir = Vector((math.cos(ang + fil["fork_side"] * 0.58), math.sin(ang + fil["fork_side"] * 0.58), 0.0))
            fpts = _branch_polyline(
                f_rng,
                pts[fork_i],
                fork_dir,
                reach * 0.42,
                segments=5,
                jitter=0.26,
                bend=fil["bend"] * 0.6,
            )
            fpts = C.clamp_points_to_domain(fpts, limit=1.42)
            fradii = [max(0.08, 0.62 * (1.0 - 0.85 * (k / (len(fpts) - 1)))) for k in range(len(fpts))]
            frame_objs.append(C.add_curve_object(sc, f"en_fork_ob_{fi}_{idx}", fpts, bevel=fil["bevel"] * 0.62, mat=m_fil, radii=fradii))

        sc.frame_set(fi + 1)
        sc.render.filepath = str(folder / f"lit_{fi:02d}.png")
        bpy.ops.render.render(write_still=True)

        C.remove_objects_o1(frame_objs)
        C.remove_materials_o1(frame_mats)

    elapsed = time.monotonic() - started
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
    }
