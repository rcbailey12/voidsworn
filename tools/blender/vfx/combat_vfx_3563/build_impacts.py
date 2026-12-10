"""Cycles builders for wpn_impact_kinetic_core and wpn_impact_energy_core (Issue 3569 / 3563 Run 2).

1. wpn_impact_kinetic_core:
   Violent armor-piercing kinetic shell detonation: jagged asymmetric displaced molten-white-to-gold
   incandescent flash core (f00..f04, zero smooth spheres), asymmetric directional volumetric blast
   jets, irregular tumbling molten shrapnel flakes, clustered hot embers and short curved streaks
   (zero straight sticks), and billowing charcoal-ochre impact dust/soot (f02..f15).
2. wpn_impact_energy_core:
   High-energy space plasma/beam impact: searing electric cyan-white jagged ionized flash core
   (f00..f04), turbulent swirling volumetric plasma wisps (zero wavy cookie-cutter rings), bold
   multi-layered electric-cyan to deep cobalt-blue discharge tongues (zero 1px hairlines),
   shimmering ionized dust halo, and scattered cooling plasma embers fading into sapphire-violet mist.
"""

import math
from pathlib import Path
import random
import time

import bpy
from mathutils import Euler, Vector

from . import common as C
from .specs import ASSET_SPECS, FRAMES


def _ease_out(u, k=3.2):
    return (1.0 - math.exp(-k * u)) / (1.0 - math.exp(-k))


def _clamp_xy(vec, max_x=1.42, min_y=-1.28, max_y=1.46):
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


def _plasma_tongue_polyline(rng, start, direction, length, segments, swirl_dir, jitter, bend):
    """Build a bold swirling 3D plasma discharge tongue polyline."""
    d = Vector(direction).normalized()
    side = Vector((-d.y, d.x, 0.0))
    pts = [Vector(start)]
    pos = Vector(start)
    ang = 0.0
    step_len = length / float(segments)
    for s in range(1, segments + 1):
        frac = s / float(segments)
        ang += (bend / segments) + swirl_dir * 0.22 * frac + rng.uniform(-jitter, jitter)
        cur_d = d * math.cos(ang) + side * math.sin(ang)
        pos = pos + cur_d * step_len
        z_off = start.z + math.sin(frac * math.pi) * 0.14 + rng.uniform(-0.06, 0.06)
        pts.append(Vector((pos.x, pos.y, z_off)))
    return pts


def build_kinetic_impact(out_dir, tile=512, samples=32, allow_cpu_selftest=False):
    """Bake 16 RGBA frames for wpn_impact_kinetic_core (Run 2 cinematic rebuild)."""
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
        ambient_tint=(0.04, 0.045, 0.07),
        ambient_strength=0.14,
        volume_bounces=2,
        transparent_bounces=16,
        seed=spec["seed"],
    )
    C.add_area_light(sc, "kinetic_key", (-3.2, 2.4, 5.2), (0.0, 0.0, 0.0), energy=1650.0, size=3.4, color=(1.0, 0.88, 0.72))
    C.add_area_light(sc, "kinetic_rim", (3.4, -2.0, 4.0), (0.0, 0.1, 0.0), energy=920.0, size=3.2, color=(0.56, 0.74, 1.0))

    rng = random.Random(spec["seed"])
    origin = Vector((0.0, -0.58, 0.0))

    # 28 irregular tumbling molten hull-shrapnel flakes
    shrapnel_specs = []
    for idx in range(28):
        # Asymmetric chaotic distribution biased slightly right-upward
        angle = rng.gauss(0.10, 0.78)
        angle = max(-1.55, min(1.55, angle))
        direction = Vector((math.sin(angle), math.cos(angle), 0.0))
        shrapnel_specs.append({
            "dir": direction,
            "reach": rng.uniform(0.75, 2.08),
            "drag": rng.uniform(1.8, 3.5),
            "length": rng.uniform(0.085, 0.22),
            "width": rng.uniform(0.055, 0.13),
            "thick": rng.uniform(0.032, 0.072),
            "z0": rng.uniform(-0.18, 0.28),
            "vz": rng.uniform(-0.18, 0.30),
            "rot0": (rng.uniform(0, math.tau), rng.uniform(0, math.tau), rng.uniform(0, math.tau)),
            "spin": (rng.uniform(-8.5, 8.5), rng.uniform(-8.5, 8.5), rng.uniform(-9.0, 9.0)),
            "life": rng.uniform(0.62, 1.0),
            "delay": rng.uniform(0.0, 0.08),
            "seed": spec["seed"] + 100 + idx,
        })

    # 38 clustered irregular hot molten ember droplets (4 distinct cluster jets, never uniform sticks)
    cluster_angles = (-0.98, -0.34, 0.22, 0.88, 1.32)
    ember_droplets = []
    for idx in range(38):
        base_a = cluster_angles[idx % len(cluster_angles)]
        angle = max(-1.62, min(1.62, base_a + rng.gauss(0.0, 0.24)))
        direction = Vector((math.sin(angle), math.cos(angle), 0.0))
        ember_droplets.append({
            "dir": direction,
            "reach": rng.uniform(0.68, 2.15),
            "drag": rng.uniform(1.9, 4.2),
            "curl": rng.choice((-1.0, 1.0)) * rng.uniform(0.18, 0.62),
            "radius": rng.uniform(0.020, 0.048),
            "stretch": rng.uniform(1.25, 2.25),
            "variant": idx % 4,
            "z0": rng.uniform(-0.15, 0.32),
            "delay": rng.uniform(0.0, 0.12),
            "life": rng.uniform(0.45, 0.98),
            "rot0": (rng.uniform(0, math.tau), rng.uniform(0, math.tau), rng.uniform(0, math.tau)),
            "spin": (rng.uniform(-10.0, 10.0), rng.uniform(-10.0, 10.0), rng.uniform(-10.0, 10.0)),
        })

    # 14 short strongly-curved molten comet trails (NOT straight sticks: short tail_frac + strong bend)
    comet_specs = []
    for idx in range(14):
        base_a = cluster_angles[idx % len(cluster_angles)]
        angle = max(-1.48, min(1.48, base_a + rng.gauss(0.0, 0.26)))
        direction = Vector((math.sin(angle), math.cos(angle), 0.0))
        comet_specs.append({
            "dir": direction,
            "reach": rng.uniform(0.95, 2.02),
            "drag": rng.uniform(2.2, 3.6),
            "bend": rng.choice((-1.0, 1.0)) * rng.uniform(0.75, 1.65),
            "tail_frac": rng.uniform(0.09, 0.16),
            "bevel": rng.uniform(0.018, 0.032),
            "life": rng.uniform(0.42, 0.85),
            "z0": rng.uniform(-0.08, 0.28),
            "seed": spec["seed"] + 400 + idx,
        })

    # 4 asymmetric directional volumetric blast jets
    jet_cfgs = (
        (-0.82, 0.88, 1.48, 0.00, 0.56, 1.1),
        (-0.16, 0.96, 1.72, 0.00, 0.62, 3.4),
        (0.36, 1.04, 1.88, 0.02, 0.66, 6.2),
        (1.04, 0.82, 1.42, 0.04, 0.54, 9.5),
    )

    for fi in range(FRAMES):
        u = fi / float(FRAMES - 1)
        frame_objs = []
        frame_mats = []
        frame_shared_meshes = {}

        # Dynamic warm internal blast point light illuminating billowing dust from within
        flash_env = max(0.0, 1.0 - u / 0.44) ** 1.45
        if flash_env > 0.02:
            frame_objs.append(
                C.add_point_light(
                    sc,
                    f"kin_blast_pt_{fi}",
                    (0.06, -0.40 + 0.25 * u, 0.35),
                    energy=1100.0 * flash_env,
                    radius=0.30,
                    color=(1.0, 0.62, 0.16),
                )
            )

        # 1. Billowing charcoal-ochre impact dust/soot (shreds into jagged wisps on late frames, never a round oval!)
        dust_rise = math.sin(min(1.0, (u + 0.06) * 4.0) * math.pi * 0.5)
        dust_fade = max(0.0, 1.0 - max(0.0, (u - 0.42) / 0.58) ** 1.15)
        dust_env = dust_rise * (0.16 + 0.84 * dust_fade)
        if dust_env > 0.03:
            grow = 0.42 + 1.04 * _ease_out(u, 2.2)
            drift = _ease_out(u, 1.8)
            lobes = (
                ((0.12 * grow, -0.48 + 0.88 * drift, -0.04), (1.88 * grow, 1.98 * grow, 1.65), 1.00, 0.3),
                ((-0.62 * grow, -0.36 + 0.64 * drift, 0.08), (1.58 * grow, 1.50 * grow, 1.48), 0.88, 3.9),
                ((0.64 * grow, -0.22 + 0.72 * drift, -0.08), (1.62 * grow, 1.64 * grow, 1.48), 0.90, 7.3),
                ((-0.18 * grow, -0.04 + 0.92 * drift, 0.04), (1.50 * grow, 1.56 * grow, 1.40), 0.82, 11.1),
            )
            for idx, (loc, sz, d_mul, w_off) in enumerate(lobes):
                csz = (min(2.40, sz[0]), min(2.40, sz[1]), sz[2])
                cloc = (
                    max(-0.56, min(0.56, loc[0])),
                    max(-0.52, min(0.38, loc[1])),
                    loc[2],
                )
                internal_fire = max(0.0, (1.0 - u * 1.45)) ** 1.3 * 42.0
                m_vol = C.make_volumetric_cloud_mat(
                    f"kin_dust_{fi}_{idx}",
                    density_scale=16.5 * dust_env * d_mul,
                    smoke_color=_lerp_rgb((0.44, 0.32, 0.22), (0.28, 0.25, 0.28), min(1.0, u * 1.1)),
                    emit_strength=internal_fire,
                    noise_scale=3.4 + idx * 0.40,
                    noise_detail=7.0,
                    noise_roughness=0.68,
                    noise_distortion=1.20,
                    noise_w=w_off + u * 4.8,
                    radial_falloff=1.14,
                    heat_bias=max(0.28, 0.80 - 0.36 * u),
                    heat_power=1.75,
                    wisp_min=min(0.52, 0.26 + 0.24 * u),
                    wisp_max=0.72,
                    warp_amp=0.42,
                    anisotropy=0.44,
                    swirl_strength=(1.4 if idx % 2 == 0 else -1.4) * (0.3 + u),
                    use_blackbody=True,
                    temp_low=1150.0,
                    temp_high=4700.0,
                    temp_power=2.20,
                )
                frame_mats.append(m_vol)
                frame_objs.append(C.add_box_domain_mesh(sc, f"kin_dust_ob_{fi}_{idx}", csz, location=cloc, mat=m_vol))

        # 2. Asymmetric directional molten blast jets (f00..f09)
        for j_idx, (ang, w_base, h_base, delay, life, w_off) in enumerate(jet_cfgs):
            uf = (u - delay) / max(life - delay, 1e-4)
            if uf < 0.0 or uf > 1.0:
                continue
            j_env = math.sin(min(1.0, (uf + 0.14) * 3.8) * math.pi * 0.5) * ((1.0 - uf) ** 1.15)
            if j_env < 0.03:
                continue
            grow = 0.52 + 0.72 * _ease_out(uf, 2.8)
            j_w = min(1.48, w_base * grow)
            j_h = min(2.04, h_base * grow)
            dir_v = Vector((math.sin(ang), math.cos(ang), 0.0))
            pos = origin + dir_v * (0.28 + 0.54 * _ease_out(uf, 2.4)) + Vector((0.0, 0.0, 0.16 + 0.04 * (j_idx % 2)))
            pos = _clamp_xy(pos, max_x=0.78, min_y=-0.62, max_y=0.58)
            m_jet = C.make_volumetric_cloud_mat(
                f"kin_jet_{fi}_{j_idx}",
                density_scale=8.2 * j_env,
                smoke_color=(0.30, 0.20, 0.14),
                emit_strength=36.0 * j_env,
                noise_scale=4.2,
                noise_detail=7.0,
                noise_distortion=1.15,
                noise_w=w_off + uf * 4.2,
                radial_falloff=1.16,
                heat_bias=0.80,
                heat_power=1.75,
                wisp_min=0.36,
                wisp_max=0.74,
                warp_amp=0.42,
                cone_taper_y=0.68,
                stretch_y=1.55,
                use_blackbody=True,
                temp_low=1200.0,
                temp_high=4800.0,
                temp_power=2.15,
            )
            frame_mats.append(m_jet)
            frame_objs.append(
                C.add_box_domain_mesh(
                    sc,
                    f"kin_jet_ob_{fi}_{j_idx}",
                    (j_w, j_h, 0.80),
                    location=pos,
                    rotation=(0.0, 0.0, -ang),
                    mat=m_jet,
                )
            )

        # 3. Jagged asymmetric displaced incandescent molten flash core (f00..f04, rich molten gold-orange!)
        if flash_env > 0.04:
            for c_idx in range(2):
                f_rng = random.Random(spec["seed"] + 77 + c_idx * 19 + fi * 5)
                sc_k = (0.44 + 0.42 * math.sin(min(1.0, (u + 0.10) * 3.6) * math.pi * 0.5)) * (1.0 - 0.34 * c_idx)
                m_fl = C.make_jagged_flash_mat(
                    f"kin_jflash_{fi}_{c_idx}",
                    color_inner=(1.0, 0.88, 0.34),
                    color_outer=(1.0, 0.18, 0.008),
                    strength=(18.0 if c_idx == 0 else 12.0) * flash_env,
                    alpha=min(1.0, 1.35 * flash_env),
                    noise_scale=3.8 + c_idx * 1.4,
                    noise_w=u * 4.2 + c_idx * 2.5,
                )
                frame_mats.append(m_fl)
                me = C.build_jagged_flash_mesh(
                    f"kin_jflash_me_{fi}_{c_idx}",
                    f_rng,
                    radius_x=0.52 * sc_k,
                    radius_y=0.62 * sc_k,
                    radius_z=0.30 * sc_k,
                    spike_amp=0.76,
                    subdivisions=2,
                )
                me.materials.append(m_fl)
                off_x = 0.08 * (1 if c_idx == 0 else -1)
                ob = C.add_instance_object(
                    sc,
                    f"kin_jflash_ob_{fi}_{c_idx}",
                    me,
                    location=(off_x, -0.46 + 0.24 * u + 0.06 * c_idx, 0.34 + 0.05 * c_idx),
                    rotation=(0.2 * c_idx, -0.15 * c_idx, 0.35 * fi + 1.1 * c_idx),
                )
                frame_objs.append(ob)

        # 4. 28 irregular tumbling molten shrapnel flakes (3D flat-shaded armor splinters)
        for idx, sp in enumerate(shrapnel_specs):
            if u < sp["delay"] or u > sp["life"]:
                continue
            tu = (u - sp["delay"]) / max(sp["life"] - sp["delay"], 1e-4)
            dist = sp["reach"] * _ease_out(tu, sp["drag"])
            pos = _clamp_xy(origin + sp["dir"] * dist + Vector((0.0, 0.0, sp["z0"] + sp["vz"] * tu)))
            heat = max(0.0, 1.0 - tu) ** 1.25
            rot = (
                sp["rot0"][0] + sp["spin"][0] * tu,
                sp["rot0"][1] + sp["spin"][1] * tu,
                sp["rot0"][2] + sp["spin"][2] * tu,
            )
            shrink = max(0.42, 1.0 - 0.44 * (tu ** 1.7))
            emit_col = _lerp_rgb((1.0, 0.88, 0.42), (0.95, 0.14, 0.01), min(1.0, tu * 1.45))
            m_sh = C.make_molten_shard_mat(
                f"kin_sh_{fi}_{idx}",
                base_color=(0.13, 0.115, 0.12),
                emit_color=emit_col,
                emit_strength=11.0 * heat + 0.20,
                metallic=0.88,
                roughness=0.28,
                edge_glow=0.78,
            )
            frame_mats.append(m_sh)
            sh_rng = random.Random(sp["seed"])
            frame_objs.append(
                C.add_shard_prism(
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
            )

        # 5. Clustered hot molten ember droplets (1-slot shared-mesh per (variant, heat_bucket)!)
        heat_bucket_mats = {}
        for idx, em in enumerate(ember_droplets):
            if u < em["delay"] or u > em["life"]:
                continue
            tu = (u - em["delay"]) / max(em["life"] - em["delay"], 1e-4)
            heat = max(0.05, (1.0 - tu) ** 1.15)
            bucket = min(3, int(tu * 4.0))
            if bucket not in heat_bucket_mats:
                bt = bucket / 3.0
                col = _lerp_rgb((1.0, 0.94, 0.62), (1.0, 0.22, 0.015), bt)
                m_em = C.make_emissive_tube_mat(
                    f"kin_em_b{bucket}_{fi}",
                    color=col,
                    strength=16.0 * ((1.0 - 0.65 * bt) ** 1.2),
                    alpha=max(0.28, 1.0 - 0.62 * bt),
                    edge_power=1.25,
                )
                frame_mats.append(m_em)
                heat_bucket_mats[bucket] = m_em
            m_em = heat_bucket_mats[bucket]

            dist = em["reach"] * _ease_out(tu, em["drag"])
            side = Vector((-em["dir"].y, em["dir"].x, 0.0))
            curl_off = side * (em["curl"] * (tu ** 1.4) * dist * 0.35)
            pos = _clamp_xy(origin + em["dir"] * dist + curl_off + Vector((0.0, 0.0, em["z0"] + 0.18 * tu)))

            v_idx = em["variant"]
            me = C.get_or_create_shared_mesh(
                frame_shared_meshes,
                f"kin_drop_v{v_idx}",
                m_em,
                lambda nm, vi=v_idx: C.build_ember_droplet_mesh(nm, random.Random(spec["seed"] + 900 + vi), radius=1.0, stretch=1.65),
            )
            sc_r = em["radius"] * (0.45 + 0.65 * heat)
            rot = (
                em["rot0"][0] + em["spin"][0] * tu,
                em["rot0"][1] + em["spin"][1] * tu,
                em["rot0"][2] + em["spin"][2] * tu,
            )
            frame_objs.append(
                C.add_instance_object(
                    sc,
                    f"kin_drop_{fi}_{idx}",
                    me,
                    location=pos,
                    rotation=rot,
                    scale=(sc_r, sc_r * em["stretch"] * 0.65, sc_r),
                )
            )

        # 6. 14 short strongly-curved molten comet trails (never straight sticks)
        for idx, sk in enumerate(comet_specs):
            if u > sk["life"]:
                continue
            tu = u / sk["life"]
            sk_rng = random.Random(sk["seed"])
            full_pts = C.bent_spark_path(
                origin + Vector((0.0, 0.0, sk["z0"] + 0.24)),
                sk["dir"],
                sk["reach"],
                sk["bend"],
                steps=12,
                z_arc=0.14,
                rng=sk_rng,
            )
            head_s = max(0.08, _ease_out(tu, sk["drag"]))
            tail_s = max(0.0, head_s - sk["tail_frac"] * (1.0 - 0.40 * tu))
            sub_pts = []
            for k in range(6):
                s = tail_s + (head_s - tail_s) * (k / 5.0)
                f_idx = s * (len(full_pts) - 1)
                i0 = int(min(len(full_pts) - 2, math.floor(f_idx)))
                frac = f_idx - i0
                pt = full_pts[i0].lerp(full_pts[i0 + 1], frac)
                sub_pts.append(_clamp_xy(pt))
            heat = max(0.06, max(0.0, 1.0 - tu) ** 1.15)
            col = _lerp_rgb((1.0, 0.94, 0.65), (1.0, 0.24, 0.015), min(1.0, tu * 1.35))
            m_sp = C.make_emissive_tube_mat(
                f"kin_comet_{fi}_{idx}",
                color=col,
                strength=14.0 * heat,
                alpha=min(1.0, 1.3 * heat),
                edge_power=1.45,
            )
            frame_mats.append(m_sp)
            # Teardrop comet taper: pin-thin tail -> bright bulbous head
            radii = [0.08 + 0.92 * ((k / 5.0) ** 1.8) for k in range(6)]
            frame_objs.append(
                C.add_curve_object(
                    sc,
                    f"kin_comet_ob_{fi}_{idx}",
                    sub_pts,
                    bevel=sk["bevel"] * (0.55 + 0.55 * heat),
                    mat=m_sp,
                    radii=radii,
                )
            )

        sc.frame_set(fi + 1)
        sc.render.filepath = str(folder / f"lit_{fi:02d}.png")
        bpy.ops.render.render(write_still=True)

        C.remove_objects_o1(frame_objs)
        C.remove_meshes_o1(list(frame_shared_meshes.values()))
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
        "spall_shard_count": len(shrapnel_specs),
        "ember_droplet_count": len(ember_droplets),
        "comet_trail_count": len(comet_specs),
        "replaces": list(spec["replaces"]),
        "seconds": round(elapsed, 2),
        **meta,
    }


def build_energy_impact(out_dir, tile=512, samples=32, allow_cpu_selftest=False):
    """Bake 16 RGBA frames for wpn_impact_energy_core (Run 2 cinematic rebuild)."""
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
        ambient_tint=(0.02, 0.04, 0.10),
        ambient_strength=0.10,
        volume_bounces=2,
        transparent_bounces=16,
        seed=spec["seed"],
    )
    C.add_area_light(sc, "energy_key", (-2.8, 2.4, 5.4), (0.0, 0.0, 0.0), energy=820.0, size=3.4, color=(0.45, 0.88, 1.0))
    C.add_area_light(sc, "energy_rim", (3.0, -2.4, 4.2), (0.0, 0.0, 0.0), energy=540.0, size=3.0, color=(0.35, 0.36, 1.0))

    rng = random.Random(spec["seed"])

    # 12 bold multi-layered electric-cyan to deep cobalt plasma discharge tongues (ZERO 1px hairlines!)
    tongues = []
    for idx in range(12):
        base_a = (idx / 12.0) * math.tau + rng.uniform(-0.22, 0.22)
        tongues.append({
            "angle": base_a,
            "reach": rng.uniform(0.92, 1.44),
            "bend": rng.choice((-1.0, 1.0)) * rng.uniform(0.55, 1.30),
            "swirl": 1.0 if idx % 2 == 0 else -0.85,
            "core_bevel": rng.uniform(0.030, 0.046),
            "halo_bevel": rng.uniform(0.082, 0.125),
            "delay": rng.uniform(0.0, 0.10),
            "life": rng.uniform(0.56, 0.92),
            "fork_at": rng.uniform(0.36, 0.62),
            "fork_side": rng.choice((-1.0, 1.0)),
            "seed": spec["seed"] + 500 + idx,
        })

    # 36 scattered cooling plasma embers swirling outward into sapphire-violet mist
    plasma_embers = []
    for idx in range(36):
        ang = rng.uniform(0.0, math.tau)
        plasma_embers.append({
            "angle0": ang,
            "reach": rng.uniform(0.65, 1.46),
            "swirl_rad": rng.uniform(0.45, 1.35) * (1.0 if idx % 3 != 0 else -0.7),
            "drag": rng.uniform(1.6, 3.0),
            "radius": rng.uniform(0.022, 0.052),
            "variant": idx % 4,
            "delay": rng.uniform(0.04, 0.22),
            "life": rng.uniform(0.58, 1.0),
            "z0": rng.uniform(-0.20, 0.28),
            "rot0": (rng.uniform(0, math.tau), rng.uniform(0, math.tau), rng.uniform(0, math.tau)),
            "spin": (rng.uniform(-7.0, 7.0), rng.uniform(-7.0, 7.0), rng.uniform(-7.0, 7.0)),
        })

    for fi in range(FRAMES):
        u = fi / float(FRAMES - 1)
        frame_objs = []
        frame_mats = []
        frame_shared_meshes = {}

        # 1. Swirling turbulent volumetric plasma wisps (rich cyan -> cobalt -> sapphire-violet mist!)
        plasma_rise = math.sin(min(1.0, (u + 0.08) * 4.4) * math.pi * 0.5)
        plasma_fade = max(0.0, 1.0 - max(0.0, (u - 0.34) / 0.66) ** 1.12)
        inner_env = plasma_rise * (0.24 + 0.76 * plasma_fade)
        if inner_env > 0.02:
            span_in = min(2.74, 1.15 + 1.58 * _ease_out(u, 2.2))
            c_in = _lerp_rgb((0.40, 0.96, 1.0), (0.08, 0.52, 1.0), min(1.0, u * 1.1))
            c_mid = _lerp_rgb((0.02, 0.62, 1.0), (0.08, 0.18, 0.96), min(1.0, u * 1.15))
            c_out = _lerp_rgb((0.04, 0.22, 0.96), (0.24, 0.05, 0.78), min(1.0, u * 1.2))
            m_plasma = C.make_volumetric_cloud_mat(
                f"en_swirl_{fi}",
                density_scale=17.5 * inner_env,
                smoke_color=_lerp_rgb((0.08, 0.36, 0.68), (0.22, 0.10, 0.56), u),
                emit_inner=c_in,
                emit_mid=c_mid,
                emit_outer=c_out,
                emit_strength=24.0 * (max(0.18, 1.0 - 0.76 * u) ** 1.05),
                noise_scale=3.1,
                noise_detail=7.0,
                noise_roughness=0.68,
                noise_distortion=1.28,
                noise_w=0.8 + u * 4.8,
                radial_falloff=1.12,
                heat_bias=max(0.60, 0.94 - 0.22 * u),
                heat_power=1.35,
                wisp_min=min(0.50, 0.22 + 0.24 * u),
                wisp_max=0.68,
                warp_amp=0.42,
                anisotropy=0.36,
                swirl_strength=3.0 + 3.6 * u,
            )
            frame_mats.append(m_plasma)
            frame_objs.append(
                C.add_box_domain_mesh(sc, f"en_swirl_ob_{fi}", (span_in, span_in, 1.56), location=(0.0, 0.0, -0.04), mat=m_plasma)
            )

        # Shimmering counter-swirling ionized dust halo expanding wider (f01..f15)
        halo_env = math.sin(min(1.0, (u + 0.04) * 3.2) * math.pi * 0.5) * max(0.14, (1.0 - 0.66 * u) ** 1.05)
        if halo_env > 0.02:
            span_halo = min(2.94, 1.42 + 1.52 * _ease_out(u, 1.9))
            m_halo = C.make_volumetric_cloud_mat(
                f"en_halo_{fi}",
                density_scale=13.5 * halo_env,
                smoke_color=_lerp_rgb((0.06, 0.30, 0.62), (0.24, 0.10, 0.58), u),
                emit_inner=_lerp_rgb((0.12, 0.82, 1.0), (0.24, 0.30, 0.98), u),
                emit_mid=_lerp_rgb((0.04, 0.42, 1.0), (0.32, 0.09, 0.90), u),
                emit_outer=(0.24, 0.05, 0.72),
                emit_strength=16.5 * halo_env,
                noise_scale=4.2,
                noise_detail=7.0,
                noise_roughness=0.70,
                noise_distortion=1.20,
                noise_w=5.2 + u * 4.4,
                radial_falloff=1.20,
                heat_bias=0.86,
                heat_power=1.45,
                wisp_min=min(0.52, 0.26 + 0.24 * u),
                wisp_max=0.70,
                warp_amp=0.44,
                anisotropy=0.32,
                swirl_strength=-(2.6 + 3.0 * u),
            )
            frame_mats.append(m_halo)
            frame_objs.append(
                C.add_box_domain_mesh(sc, f"en_halo_ob_{fi}", (span_halo, span_halo, 1.32), location=(0.0, 0.0, -0.14), mat=m_halo)
            )

        # 2. Searing electric cyan-white jagged ionized flash core (f00..f04)
        core_env = max(0.0, 1.0 - u / 0.40) ** 1.35
        if core_env > 0.03:
            frame_objs.append(
                C.add_point_light(
                    sc,
                    f"en_pt_{fi}",
                    (0.0, 0.0, 0.42),
                    energy=1150.0 * core_env,
                    radius=0.26,
                    color=(0.08, 0.82, 1.0),
                )
            )
            for c_idx in range(2):
                c_rng = random.Random(spec["seed"] + 31 + c_idx * 23 + fi * 7)
                sc_k = (0.42 + 0.50 * math.sin(min(1.0, (u + 0.10) * 3.8) * math.pi * 0.5)) * (1.0 - 0.34 * c_idx)
                m_core = C.make_jagged_flash_mat(
                    f"en_jcore_{fi}_{c_idx}",
                    color_inner=(0.48, 0.97, 1.0),
                    color_outer=(0.02, 0.38, 1.0),
                    strength=(18.0 if c_idx == 0 else 11.0) * core_env,
                    alpha=min(1.0, 1.35 * core_env),
                    noise_scale=3.8 + c_idx * 1.4,
                    noise_w=u * 4.5 + c_idx * 2.3,
                )
                frame_mats.append(m_core)
                me = C.build_jagged_flash_mesh(
                    f"en_jcore_me_{fi}_{c_idx}",
                    c_rng,
                    radius_x=0.56 * sc_k,
                    radius_y=0.56 * sc_k,
                    radius_z=0.28 * sc_k,
                    spike_amp=0.78,
                    subdivisions=2,
                )
                me.materials.append(m_core)
                frame_objs.append(
                    C.add_instance_object(
                        sc,
                        f"en_jcore_ob_{fi}_{c_idx}",
                        me,
                        location=(0.0, 0.0, 0.28 + 0.06 * c_idx),
                        rotation=(0.1 * c_idx, -0.1 * c_idx, u * 2.2 + 1.3 * c_idx),
                    )
                )

        # 3. Bold multi-layered electric-cyan to deep cobalt plasma discharge tongues (f00..f11)
        for idx, tg in enumerate(tongues):
            uf = (u - tg["delay"]) / max(tg["life"] - tg["delay"], 1e-4)
            if uf < 0.0 or uf > 1.0:
                continue
            f_env = math.sin(min(1.0, (uf + 0.10) * 4.0) * math.pi * 0.5) * (max(0.0, 1.0 - uf) ** 0.95)
            if f_env < 0.04:
                continue
            f_rng = random.Random(tg["seed"] + fi * 13)
            ang = tg["angle"] + 0.42 * tg["swirl"] * _ease_out(uf, 2.0)
            direction = Vector((math.cos(ang), math.sin(ang), 0.0))
            reach = tg["reach"] * (0.34 + 0.66 * _ease_out(uf, 2.8))
            pts = _plasma_tongue_polyline(
                f_rng,
                Vector((0.0, 0.0, 0.18)),
                direction,
                reach,
                segments=8,
                swirl_dir=tg["swirl"],
                jitter=0.22,
                bend=tg["bend"],
            )
            pts = C.clamp_points_to_domain(pts, limit=1.42)

            core_col = _lerp_rgb((0.48, 0.98, 1.0), (0.06, 0.60, 1.0), min(1.0, uf * 1.15))
            halo_col = _lerp_rgb((0.02, 0.46, 1.0), (0.14, 0.08, 0.96), min(1.0, uf * 1.2))
            m_core = C.make_emissive_tube_mat(
                f"en_tg_c_{fi}_{idx}",
                color=core_col,
                strength=13.5 * f_env,
                alpha=min(1.0, 1.25 * f_env),
                edge_power=1.35,
            )
            m_halo = C.make_emissive_tube_mat(
                f"en_tg_h_{fi}_{idx}",
                color=halo_col,
                strength=7.5 * f_env,
                alpha=min(0.86, 0.82 * f_env),
                edge_power=1.80,
            )
            frame_mats.extend((m_core, m_halo))
            # Sculptural tongue taper: broad root, undulating body, tapered plasma tip
            radii = [max(0.14, (1.0 - 0.82 * (k / (len(pts) - 1))) * (0.85 + 0.25 * math.sin(k * 1.4))) for k in range(len(pts))]
            frame_objs.extend(
                C.add_layered_arc(
                    sc,
                    f"en_tg_{fi}_{idx}",
                    pts,
                    core_bevel=tg["core_bevel"] * (0.60 + 0.50 * f_env),
                    halo_bevel=tg["halo_bevel"] * (0.60 + 0.55 * f_env),
                    mat_core=m_core,
                    mat_halo=m_halo,
                    radii=radii,
                )
            )

            # Bold forked secondary discharge tongue on primary branches
            if idx % 2 == 0 and f_env > 0.14:
                fork_i = max(1, min(len(pts) - 2, int(tg["fork_at"] * (len(pts) - 1))))
                fork_dir = Vector((math.cos(ang + tg["fork_side"] * 0.62), math.sin(ang + tg["fork_side"] * 0.62), 0.0))
                fpts = _plasma_tongue_polyline(
                    f_rng,
                    pts[fork_i],
                    fork_dir,
                    reach * 0.46,
                    segments=5,
                    swirl_dir=tg["swirl"],
                    jitter=0.26,
                    bend=tg["bend"] * 0.65,
                )
                fpts = C.clamp_points_to_domain(fpts, limit=1.42)
                fradii = [max(0.12, 0.72 * (1.0 - 0.84 * (k / (len(fpts) - 1)))) for k in range(len(fpts))]
                frame_objs.extend(
                    C.add_layered_arc(
                        sc,
                        f"en_fk_{fi}_{idx}",
                        fpts,
                        core_bevel=tg["core_bevel"] * 0.72,
                        halo_bevel=tg["halo_bevel"] * 0.72,
                        mat_core=m_core,
                        mat_halo=m_halo,
                        radii=fradii,
                    )
                )

        # 4. 36 scattered cooling plasma embers (1-slot shared-mesh per variant+bucket!)
        ember_bucket_mats = {}
        for idx, em in enumerate(plasma_embers):
            if u < em["delay"] or u > em["life"]:
                continue
            tu = (u - em["delay"]) / max(em["life"] - em["delay"], 1e-4)
            heat = max(0.06, (1.0 - tu) ** 1.05)
            bucket = min(3, int(tu * 4.0))
            if bucket not in ember_bucket_mats:
                bt = bucket / 3.0
                col = _lerp_rgb((0.68, 0.98, 1.0), (0.28, 0.14, 0.96), bt)
                m_em = C.make_emissive_tube_mat(
                    f"en_em_b{bucket}_{fi}",
                    color=col,
                    strength=15.0 * ((1.0 - 0.58 * bt) ** 1.15),
                    alpha=max(0.28, 1.0 - 0.65 * bt),
                    edge_power=1.30,
                )
                frame_mats.append(m_em)
                ember_bucket_mats[bucket] = m_em
            m_em = ember_bucket_mats[bucket]

            dist = em["reach"] * _ease_out(tu, em["drag"])
            ang = em["angle0"] + em["swirl_rad"] * _ease_out(tu, 1.9)
            pos = _clamp_xy(
                Vector((math.cos(ang) * dist, math.sin(ang) * dist, em["z0"] + 0.12 * math.sin(tu * math.pi))),
                max_x=1.42,
                min_y=-1.42,
                max_y=1.42,
            )
            v_idx = em["variant"]
            me = C.get_or_create_shared_mesh(
                frame_shared_meshes,
                f"en_em_v{v_idx}",
                m_em,
                lambda nm, vi=v_idx: C.build_ember_droplet_mesh(nm, random.Random(spec["seed"] + 950 + vi), radius=1.0, stretch=1.45),
            )
            sc_r = em["radius"] * (0.42 + 0.68 * heat)
            rot = (
                em["rot0"][0] + em["spin"][0] * tu,
                em["rot0"][1] + em["spin"][1] * tu,
                em["rot0"][2] + em["spin"][2] * tu,
            )
            frame_objs.append(
                C.add_instance_object(
                    sc,
                    f"en_em_ob_{fi}_{idx}",
                    me,
                    location=pos,
                    rotation=rot,
                    scale=(sc_r, sc_r * 1.25, sc_r),
                )
            )

        sc.frame_set(fi + 1)
        sc.render.filepath = str(folder / f"lit_{fi:02d}.png")
        bpy.ops.render.render(write_still=True)

        C.remove_objects_o1(frame_objs)
        C.remove_meshes_o1(list(frame_shared_meshes.values()))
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
        "filament_count": len(tongues),
        "plasma_ember_count": len(plasma_embers),
        "replaces": list(spec["replaces"]),
        "seconds": round(elapsed, 2),
        **meta,
    }
