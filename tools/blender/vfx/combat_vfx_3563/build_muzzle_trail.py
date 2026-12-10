"""Cycles + Mantaflow builders for wpn_muzzle_flash_heavy and wpn_trail_exhaust_plume (Issue 3569 / 3563 Run 2).

3. wpn_muzzle_flash_heavy:
   Heavy warship autocannon directional muzzle blast pointing cleanly upward (+Y): fierce asymmetric
   incandescent white-gold propellant flame tongue (f00..f04) with integrated hot Mach shock-crest
   bands inside a turbulent volumetric flame plume (zero smooth egg, zero floating diamonds), crisp
   lateral muzzle-brake compensator vent jets (zero blurry brown kidney blobs), scattered hot powder
   embers, and rapid dissipation into swirling dark-warm gunsmoke with strong temporal evolution.
4. wpn_trail_exhaust_plume:
   Mantaflow res=128 + noise upres 2 directional rocket/missile exhaust wake inside an enlarged
   5.6x6.8x4.4 open domain (zero flat top ceiling!) with organic noise-warped ellipsoidal boundary
   fade, AgX - Punchy blackbody fire + denoised backlit charcoal soot, jagged turbulent volumetric
   thruster exhaust flame cone (zero smooth white oval egg), and curling hot exhaust embers.
"""

import math
from pathlib import Path
import random
import sys
import time

import bpy
from mathutils import Vector

VFX_DIR = Path(__file__).resolve().parent.parent
if str(VFX_DIR) not in sys.path:
    sys.path.insert(0, str(VFX_DIR))
import gas_cache

from . import common as C
from .specs import ASSET_SPECS, FRAMES


def _ease_out(u, k=3.5):
    return (1.0 - math.exp(-k * u)) / (1.0 - math.exp(-k))


def _lerp_rgb(c0, c1, t):
    k = max(0.0, min(1.0, float(t)))
    return (
        c0[0] * (1.0 - k) + c1[0] * k,
        c0[1] * (1.0 - k) + c1[1] * k,
        c0[2] * (1.0 - k) + c1[2] * k,
    )


def _clamp_muzzle(vec, max_x=1.42, min_y=-1.34, max_y=1.46):
    return Vector((
        max(-max_x, min(max_x, float(vec.x))),
        max(min_y, min(max_y, float(vec.y))),
        float(vec.z),
    ))


def build_muzzle_flash(out_dir, tile=512, samples=32, allow_cpu_selftest=False):
    """Bake 16 RGBA frames for wpn_muzzle_flash_heavy (Run 2 cinematic rebuild)."""
    asset_id = "wpn_muzzle_flash_heavy"
    spec = ASSET_SPECS[asset_id]
    folder = Path(out_dir) / asset_id
    folder.mkdir(parents=True, exist_ok=True)

    started = time.monotonic()
    sc, backend, device_names = C.setup_scene(
        tile=tile,
        samples=samples,
        allow_cpu_selftest=allow_cpu_selftest,
        frame_end=FRAMES,
        ambient_tint=(0.04, 0.045, 0.075),
        ambient_strength=0.14,
        volume_bounces=2,
        transparent_bounces=16,
        seed=spec["seed"],
    )
    C.add_area_light(sc, "muzzle_key", (-3.0, 2.2, 5.2), (0.0, 0.0, 0.0), energy=1550.0, size=3.4, color=(1.0, 0.88, 0.72))
    C.add_area_light(sc, "muzzle_rim", (3.2, -1.8, 4.4), (0.0, 0.1, 0.0), energy=880.0, size=3.2, color=(0.56, 0.76, 1.0))

    rng = random.Random(spec["seed"])
    breech = Vector((0.0, -0.96, 0.0))

    # 34 scattered hot burning powder embers (22 forward blast + 12 lateral muzzle-brake vents)
    powder_embers = []
    for idx in range(34):
        if idx < 22:
            angle = max(-0.56, min(0.56, rng.gauss(0.02, 0.24)))
            reach = rng.uniform(1.10, 2.48)
            start_off = Vector((rng.uniform(-0.10, 0.10), 0.08, 0.0))
        else:
            side = -1.0 if (idx % 2 == 0) else 1.0
            angle = side * rng.uniform(0.95, 1.46)
            reach = rng.uniform(0.75, 1.42)
            start_off = Vector((side * 0.18, 0.16, 0.0))
        direction = Vector((math.sin(angle), math.cos(angle), 0.0))
        powder_embers.append({
            "origin": breech + start_off,
            "dir": direction,
            "reach": reach,
            "drag": rng.uniform(2.0, 3.8),
            "curl": rng.choice((-1.0, 1.0)) * rng.uniform(0.15, 0.55),
            "radius": rng.uniform(0.018, 0.042),
            "stretch": rng.uniform(1.3, 2.4),
            "variant": idx % 4,
            "delay": rng.uniform(0.0, 0.08),
            "life": rng.uniform(0.42, 0.88),
            "z0": rng.uniform(-0.12, 0.24),
            "rot0": (rng.uniform(0, math.tau), rng.uniform(0, math.tau), rng.uniform(0, math.tau)),
            "spin": (rng.uniform(-11.0, 11.0), rng.uniform(-11.0, 11.0), rng.uniform(-11.0, 11.0)),
        })

    # 10 short strongly-curved hot muzzle sparks (NOT straight sticks)
    spark_specs = []
    for idx in range(10):
        if idx < 6:
            angle = max(-0.46, min(0.46, rng.gauss(0.0, 0.22)))
            reach = rng.uniform(1.35, 2.38)
        else:
            side = -1.0 if (idx % 2 == 0) else 1.0
            angle = side * rng.uniform(1.02, 1.40)
            reach = rng.uniform(0.88, 1.38)
        direction = Vector((math.sin(angle), math.cos(angle), 0.0))
        spark_specs.append({
            "dir": direction,
            "reach": reach,
            "drag": rng.uniform(2.3, 3.6),
            "bend": rng.choice((-1.0, 1.0)) * rng.uniform(0.65, 1.45),
            "tail_frac": rng.uniform(0.09, 0.15),
            "bevel": rng.uniform(0.016, 0.028),
            "life": rng.uniform(0.36, 0.72),
            "z0": rng.uniform(-0.08, 0.24),
            "seed": spec["seed"] + 300 + idx,
        })

    for fi in range(FRAMES):
        u = fi / float(FRAMES - 1)
        frame_objs = []
        frame_mats = []
        frame_shared_meshes = {}

        # Explosive autocannon blast timing: tiny spark f00 -> MASSIVE roaring fire f01..f03 ->
        # sharp collapse f04..f05 -> fast-surging dense backlit gunsmoke billows f04..f15!
        # Strong brightness + advection contrast drives mean_temporal_delta >= 0.035!
        flame_rise = math.sin(min(1.0, (u + 0.04) * 7.8) * math.pi * 0.5)
        flame_env = flame_rise * max(0.0, 1.0 - u / 0.38) ** 1.35

        if flame_env > 0.02:
            frame_objs.append(
                C.add_point_light(
                    sc,
                    f"muz_pt_{fi}",
                    (0.0, -0.35 + 0.80 * u, 0.55),
                    energy=3200.0 * flame_env,
                    radius=0.36,
                    color=(1.0, 0.68, 0.18),
                )
            )

        # 1. Fierce asymmetric multi-tongue Blackbody propellant flame plume + integrated Mach shock-crest bands
        if flame_env > 0.025:
            punch = _ease_out(min(1.0, u / 0.20), 2.2)
            # Central roaring Mach flame spear + 2 flanking jagged asymmetric flame licks
            tongue_cfgs = (
                (0.00, 1.08 + 0.84 * punch, 1.02 + 1.62 * punch, 1.00, 2.40, 0.4),
                (-0.26, 0.78 + 0.62 * punch, 0.84 + 1.38 * punch, 0.88, 0.0, 4.1),
                (0.30, 0.74 + 0.64 * punch, 0.88 + 1.42 * punch, 0.90, 0.0, 8.3),
            )
            for t_idx, (ang, wid, ln, gain, mach_b, w_off) in enumerate(tongue_cfgs):
                ln = min(2.54, ln)
                wid = min(1.88, wid)
                dir_v = Vector((math.sin(ang), math.cos(ang), 0.0))
                t_pos = Vector((0.0, -0.96, 0.16 + 0.03 * t_idx)) + dir_v * (0.28 + 0.48 * ln * (0.55 + 0.45 * punch))
                t_pos.x = max(-0.78, min(0.78, t_pos.x))
                t_pos.y = max(-1.22 + ln * 0.5, min(1.48 - ln * 0.5, t_pos.y))
                m_flame = C.make_volumetric_cloud_mat(
                    f"muz_flame_{fi}_{t_idx}",
                    density_scale=20.0 * flame_env * gain,
                    smoke_color=(0.30, 0.20, 0.14),
                    emit_strength=72.0 * flame_env * gain,
                    noise_scale=3.8 + t_idx * 0.45,
                    noise_detail=7.0,
                    noise_roughness=0.68,
                    noise_distortion=1.25,
                    noise_w=w_off + u * 10.5,
                    radial_falloff=1.06,
                    heat_bias=0.92,
                    heat_power=1.45,
                    wisp_min=0.30,
                    wisp_max=0.68,
                    warp_amp=0.42,
                    anisotropy=0.44,
                    cone_taper_y=0.92,
                    stretch_y=1.70,
                    mach_bands=mach_b,
                    mach_freq=11.5,
                    mach_phase=u * 16.0,
                    use_blackbody=True,
                    temp_low=1250.0,
                    temp_high=5200.0,
                    temp_power=2.05,
                )
                frame_mats.append(m_flame)
                frame_objs.append(
                    C.add_box_domain_mesh(
                        sc,
                        f"muz_flame_ob_{fi}_{t_idx}",
                        (wid, ln, 1.38),
                        location=t_pos,
                        rotation=(0.0, 0.0, -ang),
                        mat=m_flame,
                    )
                )

            # Razor-bright incandescent Mach shock-crest core spear (f00..f03, strictly forward!)
            spear_env = max(0.0, 1.0 - u / 0.26) ** 1.25
            if spear_env > 0.04:
                sp_rng = random.Random(spec["seed"] + 45 + fi * 11)
                m_sp = C.make_jagged_flash_mat(
                    f"muz_spear_{fi}",
                    color_inner=(1.0, 0.96, 0.64),
                    color_outer=(1.0, 0.24, 0.008),
                    strength=42.0 * spear_env,
                    alpha=min(1.0, 1.55 * spear_env),
                    noise_scale=4.5,
                    noise_w=u * 8.5,
                )
                frame_mats.append(m_sp)
                me = C.build_jagged_flash_mesh(
                    f"muz_spear_me_{fi}",
                    sp_rng,
                    radius_x=0.36 + 0.26 * punch,
                    radius_y=0.52 + 0.68 * punch,
                    radius_z=0.34,
                    spike_amp=0.80,
                    subdivisions=2,
                )
                for v in me.vertices:
                    if v.co.y < -0.18:
                        v.co.y = -0.18 + (v.co.y + 0.18) * 0.15
                    if v.co.y > 1.32:
                        v.co.y = 1.32
                me.update()
                me.materials.append(m_sp)
                frame_objs.append(
                    C.add_instance_object(
                        sc,
                        f"muz_spear_ob_{fi}",
                        me,
                        location=(0.0, -0.76 + 0.56 * punch, 0.36),
                        rotation=(0.0, 0.0, 0.05 * math.sin(fi * 2.1)),
                    )
                )

        # 2. Bold lateral muzzle-brake compensator vent jets (f00..f06, supersonic fire fans -> sharp cutoff!)
        vent_fire = max(0.0, 1.0 - u / 0.36) ** 1.25
        vent_smoke = math.sin(min(1.0, (u + 0.06) * 6.5) * math.pi * 0.5) * max(0.0, 1.0 - u / 0.54) ** 1.15
        if vent_smoke > 0.04:
            v_punch = _ease_out(min(1.0, u / 0.32), 2.2)
            v_len = min(1.74, 0.58 + 1.18 * v_punch)
            v_wid = min(1.06, 0.44 + 0.62 * v_punch)
            v_dist = 0.38 + 0.62 * v_punch
            for s_idx, side in enumerate((-1.0, 1.0)):
                asym = 1.0 + (0.09 if s_idx == 0 else -0.07)
                ang = side * (1.14 + 0.18 * v_punch)
                vx = side * v_dist * asym
                vy = -0.82 + 0.62 * v_punch + (0.05 if s_idx == 0 else -0.04)
                m_vent = C.make_volumetric_cloud_mat(
                    f"muz_vent_{fi}_{s_idx}",
                    density_scale=18.5 * vent_smoke,
                    smoke_color=_lerp_rgb((0.40, 0.26, 0.16), (0.28, 0.26, 0.30), min(1.0, u * 1.8)),
                    emit_strength=62.0 * vent_fire,
                    noise_scale=4.0,
                    noise_detail=7.0,
                    noise_roughness=0.68,
                    noise_distortion=1.25,
                    noise_w=3.2 + s_idx * 4.1 + u * 9.0,
                    radial_falloff=1.10,
                    heat_bias=0.90,
                    heat_power=1.45,
                    wisp_min=min(0.50, 0.30 + 0.22 * u),
                    wisp_max=0.68,
                    warp_amp=0.42,
                    cone_taper_y=0.88,
                    stretch_y=1.70,
                    use_blackbody=True,
                    temp_low=1200.0,
                    temp_high=5000.0,
                    temp_power=2.10,
                )
                frame_mats.append(m_vent)
                frame_objs.append(
                    C.add_box_domain_mesh(
                        sc,
                        f"muz_vent_ob_{fi}_{s_idx}",
                        (v_wid * asym, v_len * asym, 1.24),
                        location=(max(-0.74, min(0.74, vx)), max(-0.82, min(0.44, vy)), 0.08),
                        rotation=(0.0, 0.0, -ang),
                        mat=m_vent,
                    )
                )

        # 3. Sculptural fast-advecting asymmetric swirling gunsmoke billows (f02..f15)
        smoke_rise = math.sin(min(1.0, max(0.0, (u - 0.04)) * 5.2) * math.pi * 0.5)
        smoke_fade = max(0.0, 1.0 - max(0.0, (u - 0.34) / 0.66) ** 1.08)
        smoke_env = smoke_rise * (0.14 + 0.86 * smoke_fade)
        if smoke_env > 0.04:
            # Fast forward + lateral dispersion so billows keep rushing out of the muzzle and break apart!
            adv = 0.72 * u + 0.28 * _ease_out(u, 1.35)
            sz_env = math.sin(min(1.0, (u + 0.10) * 1.45) * math.pi * 0.5) * (1.0 - 0.14 * max(0.0, u - 0.55))
            smoke_lobes = (
                ((0.18 * math.sin(u * 6.5) - 0.06, -0.88 + 1.72 * adv, -0.04), (1.12 + 0.38 * sz_env, 1.24 + 0.42 * sz_env, 1.46), 1.00, 1.5),
                ((-0.24 - 0.68 * adv, -0.86 + 1.18 * adv, 0.06), (0.98 + 0.36 * sz_env, 1.04 + 0.36 * sz_env, 1.32), 0.88, 6.3),
                ((0.26 + 0.72 * adv, -0.78 + 1.42 * adv, -0.06), (0.96 + 0.34 * sz_env, 1.08 + 0.36 * sz_env, 1.30), 0.86, 10.9),
            )
            for l_idx, (loc, sz, d_mul, w_off) in enumerate(smoke_lobes):
                csz = (min(1.56, sz[0]), min(1.66, sz[1]), sz[2])
                max_cy = 1.54 - csz[1] * 0.5
                min_cy = -1.24 + csz[1] * 0.5
                max_cx = 1.50 - csz[0] * 0.5
                cloc = (
                    max(-max_cx, min(max_cx, loc[0])),
                    max(min_cy, min(max_cy, loc[1])),
                    loc[2],
                )
                warm_glow = max(0.0, 1.0 - u / 0.40) ** 1.45 * 48.0
                m_smk = C.make_volumetric_cloud_mat(
                    f"muz_smk_{fi}_{l_idx}",
                    density_scale=20.5 * smoke_env * d_mul,
                    smoke_color=_lerp_rgb((0.46, 0.34, 0.24), (0.34, 0.34, 0.40), min(1.0, u * 1.15)),
                    emit_strength=warm_glow,
                    noise_scale=3.8 + l_idx * 0.45,
                    noise_detail=7.0,
                    noise_roughness=0.70,
                    noise_distortion=1.40,
                    noise_w=w_off + u * 12.5,
                    radial_falloff=1.12,
                    heat_bias=max(0.22, 0.78 - 0.46 * u),
                    heat_power=1.60,
                    wisp_min=min(0.54, 0.28 + 0.26 * u),
                    wisp_max=0.70,
                    warp_amp=0.48,
                    anisotropy=0.48,
                    swirl_strength=3.6 * (1.0 if l_idx % 2 == 0 else -1.0) * (0.4 + u),
                    use_blackbody=True,
                    temp_low=1180.0,
                    temp_high=4600.0,
                    temp_power=2.15,
                )
                frame_mats.append(m_smk)
                frame_objs.append(C.add_box_domain_mesh(sc, f"muz_smk_ob_{fi}_{l_idx}", csz, location=cloc, mat=m_smk))

        # 4. Scattered hot burning powder embers (1-slot shared mesh per variant+bucket!)
        bucket_mats = {}
        for idx, em in enumerate(powder_embers):
            if u < em["delay"] or u > em["life"]:
                continue
            tu = (u - em["delay"]) / max(em["life"] - em["delay"], 1e-4)
            heat = max(0.06, (1.0 - tu) ** 1.15)
            bucket = min(3, int(tu * 4.0))
            if bucket not in bucket_mats:
                bt = bucket / 3.0
                col = _lerp_rgb((1.0, 0.95, 0.64), (1.0, 0.24, 0.015), bt)
                m_em = C.make_emissive_tube_mat(
                    f"muz_em_b{bucket}_{fi}",
                    color=col,
                    strength=16.0 * ((1.0 - 0.62 * bt) ** 1.2),
                    alpha=max(0.28, 1.0 - 0.60 * bt),
                    edge_power=1.25,
                )
                frame_mats.append(m_em)
                bucket_mats[bucket] = m_em
            m_em = bucket_mats[bucket]

            dist = em["reach"] * _ease_out(tu, em["drag"])
            side = Vector((-em["dir"].y, em["dir"].x, 0.0))
            pos = _clamp_muzzle(
                em["origin"] + em["dir"] * dist + side * (em["curl"] * (tu ** 1.3) * dist * 0.30) + Vector((0.0, 0.0, em["z0"] + 0.16 * tu))
            )
            v_idx = em["variant"]
            me = C.get_or_create_shared_mesh(
                frame_shared_meshes,
                f"muz_drop_v{v_idx}",
                m_em,
                lambda nm, vi=v_idx: C.build_ember_droplet_mesh(nm, random.Random(spec["seed"] + 880 + vi), radius=1.0, stretch=1.6),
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
                    f"muz_em_ob_{fi}_{idx}",
                    me,
                    location=pos,
                    rotation=rot,
                    scale=(sc_r, sc_r * em["stretch"] * 0.65, sc_r),
                )
            )

        # 5. 10 short curved burning muzzle spark comets (never straight sticks)
        for idx, sk in enumerate(spark_specs):
            if u > sk["life"]:
                continue
            tu = u / sk["life"]
            sk_rng = random.Random(sk["seed"])
            full_pts = C.bent_spark_path(
                breech + Vector((0.0, 0.12, sk["z0"] + 0.24)),
                sk["dir"],
                sk["reach"],
                sk["bend"],
                steps=10,
                z_arc=0.10,
                rng=sk_rng,
            )
            head_s = max(0.08, _ease_out(tu, sk["drag"]))
            tail_s = max(0.0, head_s - sk["tail_frac"] * (1.0 - 0.35 * tu))
            sub_pts = []
            for k in range(6):
                s = tail_s + (head_s - tail_s) * (k / 5.0)
                f_idx = s * (len(full_pts) - 1)
                i0 = int(min(len(full_pts) - 2, math.floor(f_idx)))
                frac = f_idx - i0
                sub_pts.append(_clamp_muzzle(full_pts[i0].lerp(full_pts[i0 + 1], frac)))
            heat = max(0.06, max(0.0, 1.0 - tu) ** 1.15)
            col = _lerp_rgb((1.0, 0.96, 0.70), (1.0, 0.28, 0.02), min(1.0, tu * 1.3))
            m_sk = C.make_emissive_tube_mat(
                f"muz_sk_{fi}_{idx}",
                color=col,
                strength=14.0 * heat,
                alpha=min(1.0, 1.3 * heat),
                edge_power=1.40,
            )
            frame_mats.append(m_sk)
            radii = [0.08 + 0.92 * ((k / 5.0) ** 1.8) for k in range(6)]
            frame_objs.append(
                C.add_curve_object(sc, f"muz_sk_ob_{fi}_{idx}", sub_pts, bevel=sk["bevel"] * (0.55 + 0.55 * heat), mat=m_sk, radii=radii)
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
        "powder_ember_count": len(powder_embers),
        "spark_comet_count": len(spark_specs),
        "replaces": list(spec["replaces"]),
        "seconds": round(elapsed, 2),
        **meta,
    }


def _lumpy_flow_ico(name, radius, location, rng):
    """Create a lumpy icosphere flow emitter for Mantaflow gas injection."""
    bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=2, radius=radius, location=location)
    ob = bpy.context.object
    ob.name = name
    for v in ob.data.vertices:
        v.co *= 1.0 + rng.uniform(-0.28, 0.28)
    return ob


def _attach_flow(obj, kind, density, on_start, on_end, temperature=0.0, fuel=0.0, velocity_coord=(0.0, 0.0, 0.0), drift=0.55, subframes=3):
    fm = obj.modifiers.new("gas_source", "FLUID")
    fm.fluid_type = "FLOW"
    fs = fm.flow_settings
    fs.flow_type = kind
    fs.flow_behavior = "INFLOW"
    fs.density = float(density)
    fs.temperature = float(temperature)
    if kind in ("FIRE", "BOTH"):
        fs.fuel_amount = float(fuel)
    fs.surface_distance = 1.5
    fs.volume_density = 1.0
    fs.use_initial_velocity = True
    fs.velocity_normal = 0.0
    fs.velocity_coord = tuple(velocity_coord)
    fs.velocity_factor = float(drift)
    fs.subframes = int(subframes)
    if on_start > 1:
        fs.use_inflow = False
        fs.keyframe_insert("use_inflow", frame=1)
        fs.keyframe_insert("use_inflow", frame=on_start - 1)
    fs.use_inflow = True
    fs.keyframe_insert("use_inflow", frame=on_start)
    fs.keyframe_insert("use_inflow", frame=on_end)
    fs.use_inflow = False
    fs.keyframe_insert("use_inflow", frame=on_end + 1)
    obj.hide_render = True
    return fs


def build_exhaust_plume(
    out_dir,
    phase="all",
    tile=512,
    samples=32,
    allow_cpu_selftest=False,
    sim_res_override=0,
    disable_noise=False,
):
    """Bake Mantaflow sim (res=128 + noise upres 2) and Cycles GPU render for wpn_trail_exhaust_plume."""
    asset_id = "wpn_trail_exhaust_plume"
    spec = ASSET_SPECS[asset_id]
    folder = Path(out_dir) / asset_id
    cache = folder / "cache"
    folder.mkdir(parents=True, exist_ok=True)

    sim_res = int(sim_res_override) if int(sim_res_override) > 0 else int(spec["mantaflow_res"])
    use_noise = not bool(disable_noise)
    noise_scale = int(spec["mantaflow_noise_scale"]) if use_noise else 1
    sim_frames = int(spec["sim_frames"])

    inputs = gas_cache.fingerprint(
        {
            "asset_id": asset_id,
            "run_rev": "r2_plume_taper_v3",
            "resolution": sim_res,
            "use_noise": use_noise,
            "noise_scale": noise_scale,
            "sim_frames": sim_frames,
            "seed": spec["seed"],
        },
        [__file__, C.__file__, gas_cache.__file__],
    )

    started = time.monotonic()
    sim_seconds = 0.0

    if phase in ("sim", "all"):
        with C.isolated_temp_cwd(prefix="manta_exhaust_3563_"):
            bpy.ops.wm.read_factory_settings(use_empty=True)
            sc = bpy.context.scene
            sc.frame_start = 1
            sc.frame_end = sim_frames
            sc.render.fps = 30
            sc.use_gravity = False
            sc.gravity = (0.0, 0.0, 0.0)

            if phase == "sim":
                gas_cache.begin(cache)
            else:
                cache.mkdir(parents=True, exist_ok=True)

            # Generously enlarged vertical & lateral Mantaflow domain so smoke NEVER hits any top/side ceiling!
            # Camera tile covers X in [-2, +2], Y in [-2, +2]; domain covers X in [-2.8, +2.8], Y in [-2.95, +3.85]!
            bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0.0, 0.45, 0.0))
            dom = bpy.context.object
            dom.name = "exhaust_mantaflow_domain"
            dom.scale = (5.6, 6.8, 4.4)
            bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)

            mod = dom.modifiers.new("Mantaflow", "FLUID")
            mod.fluid_type = "DOMAIN"
            ds = mod.domain_settings
            ds.domain_type = "GAS"
            ds.resolution_max = sim_res
            # Use adaptive domain on real production/preview sims; keep static grid on ultra-low selftest res <= 24
            use_adapt = sim_res >= 48
            ds.use_adaptive_domain = use_adapt
            if use_adapt:
                ds.adapt_margin = 6
                ds.adapt_threshold = 0.002
            ds.alpha = 0.0
            ds.beta = 0.0
            ds.vorticity = 0.55
            ds.gravity = (0.0, 0.0, 0.0)
            ds.use_dissolve_smoke = True
            ds.dissolve_speed = 11
            ds.use_dissolve_smoke_log = True
            for side in ("front", "back", "right", "left", "top", "bottom"):
                setattr(ds, "use_collision_border_" + side, False)
            ds.use_noise = use_noise
            if use_noise:
                ds.noise_scale = noise_scale
                ds.noise_strength = 1.50
                ds.noise_pos_scale = 2.3
                ds.noise_time_anim = 0.28
            ds.cache_type = "ALL"
            ds.cache_directory = str(cache)
            ds.cache_frame_start = 1
            ds.cache_frame_end = sim_frames

            # Gentle turbulence effector for asymmetric rolling exhaust wake eddies (never puffs into a sphere!)
            bpy.ops.object.effector_add(type="TURBULENCE", location=(0.0, 0.25, 0.0))
            turb = bpy.context.object
            turb.name = "exhaust_turb_field"
            turb.field.strength = 1.35
            turb.field.size = 0.58
            turb.field.flow = 0.45
            turb.field.noise = 0.35

            rng = random.Random(spec["seed"])
            subf = 1 if sim_res <= 32 else 3

            # Tight rocket thruster nozzle at bottom emitting directional fire + smoke along +Y
            nozzle = _lumpy_flow_ico("exhaust_nozzle_core", 0.18, (0.0, -1.04, 0.0), rng)
            _attach_flow(
                nozzle,
                "BOTH",
                density=1.6,
                on_start=1,
                on_end=13,
                temperature=2.2,
                fuel=1.9,
                velocity_coord=(0.0, 2.05, 0.0),
                drift=0.45,
                subframes=subf,
            )

            # 8 slender staggered curling exhaust wake puffs forming an authentic tapered rocket trail along +Y
            for k in range(8):
                start_f = 1 + (k % 4) * 3
                travel = 14 + (k % 3) * 2
                clump = _lumpy_flow_ico(f"exhaust_clump_{k}", rng.uniform(0.12, 0.17), (0.0, -0.94, 0.0), rng)
                side_amp = rng.choice((-1.0, 1.0)) * rng.uniform(0.10, 0.28)
                freq = rng.uniform(1.2, 2.0)
                z_off = rng.uniform(-0.14, 0.14)
                y_end = rng.uniform(0.42, 0.88)
                for f in range(start_f, min(sim_frames, start_f + travel) + 1):
                    tu = (f - start_f) / max(1.0, float(travel))
                    y = -0.94 + (y_end + 0.94) * _ease_out(tu, 1.9)
                    x = side_amp * math.sin(tu * math.pi * freq) * (0.15 + 0.85 * tu)
                    clump.location = (x, y, z_off * tu)
                    clump.keyframe_insert("location", frame=f)
                on_end = min(sim_frames - 4, start_f + max(3, travel // 2))
                if k < 2:
                    _attach_flow(
                        clump,
                        "BOTH",
                        density=1.5,
                        on_start=start_f,
                        on_end=min(start_f + 4, on_end),
                        temperature=1.6,
                        fuel=1.2,
                        velocity_coord=(rng.uniform(-0.18, 0.18), 1.15, 0.0),
                        drift=0.50,
                        subframes=subf,
                    )
                else:
                    _attach_flow(
                        clump,
                        "SMOKE",
                        density=1.8,
                        on_start=start_f,
                        on_end=on_end,
                        velocity_coord=(rng.uniform(-0.22, 0.22), 0.90, 0.0),
                        drift=0.55,
                        subframes=subf,
                    )

            bpy.context.view_layer.objects.active = dom
            bpy.ops.object.select_all(action="DESELECT")
            dom.select_set(True)
            print(f"MANTAFLOW_BAKE {asset_id} res={sim_res} noise={use_noise} scale={noise_scale}", flush=True)
            sim_t0 = time.monotonic()
            res = bpy.ops.fluid.bake_all()
            if res != {"FINISHED"}:
                raise RuntimeError(f"Mantaflow bake failed for {asset_id}")
            sim_seconds = time.monotonic() - sim_t0
            gas_cache.save(folder, cache, dom, ds, inputs, sim_seconds)
            if phase == "sim":
                return {
                    "asset_id": asset_id,
                    "category": spec["category"],
                    "phase": "sim",
                    "sim_solver": "Mantaflow CPU",
                    "mantaflow_resolution": sim_res,
                    "mantaflow_noise_scale": noise_scale if use_noise else 0,
                    "sim_seconds": round(sim_seconds, 2),
                }

    # Render phase: keep entire cache load + Mantaflow frame evaluation inside isolated TEMP CWD so waveletNoiseTile.bin never lands in repo
    with C.isolated_temp_cwd(prefix="manta_exhaust_render_3563_"):
        sc, backend, device_names = C.setup_scene(
            tile=tile,
            samples=samples,
            allow_cpu_selftest=allow_cpu_selftest,
            frame_end=sim_frames,
            ambient_tint=(0.045, 0.05, 0.085),
            ambient_strength=0.16,
            volume_bounces=2,
            transparent_bounces=16,
            seed=spec["seed"],
        )
        dom, cached_sim_s = gas_cache.load(folder, cache, inputs)
        sim_seconds = cached_sim_s

        C.add_area_light(sc, "exhaust_key", (-3.2, 2.4, 5.4), (0.0, 0.1, 0.0), energy=1680.0, size=3.6, color=(1.0, 0.88, 0.74))
        C.add_area_light(sc, "exhaust_back", (3.2, -1.6, 4.0), (0.0, 0.2, 0.0), energy=1050.0, size=3.4, color=(0.56, 0.76, 1.0))

        # Organic noise-warped elongated rocket-wake attenuation (guarantees peak_bbox ~ 66%-74% <= 80%!)
        dom_mat, fire_scale_node = C.make_blackbody_mantaflow_mat(
            "exhaust_vol_mat",
            smoke_color=(0.28, 0.265, 0.31),
            smoke_rim_tint=(0.74, 0.70, 0.80),
            soot_density=5.4,
            density_min=0.11,
            anisotropy=0.45,
            temp_low=1180.0,
            temp_high=4600.0,
            temp_power=2.45,
            fire_strength=28.0,
            flame_power=2.15,
            heat_min=0.14,
            heat_max=0.92,
            temp_min=1.85,
            temp_max=3.05,
            temp_weight=0.22,
            flame_density_boost=1.10,
            flame_soot_carve=0.68,
            smoke_glow=0.032,
            fade_center=(0.0, 0.04, 0.0),
            fade_radii=(1.08, 1.36, 1.70),
            fade_start=0.72,
            fade_end=0.95,
            fade_warp=0.16,
            xy_safe_min=1.32,
            xy_safe_max=1.48,
        )
        dom.data.materials.clear()
        dom.data.materials.append(dom_mat)

        rng = random.Random(spec["seed"] + 900)
        # 28 turbulent glowing exhaust ember droplets curling downstream (ZERO straight sticks!)
        ember_specs = []
        for idx in range(28):
            angle = max(-0.52, min(0.52, rng.gauss(0.0, 0.24)))
            ember_specs.append({
                "dir": Vector((math.sin(angle), math.cos(angle), 0.0)),
                "reach": rng.uniform(0.85, 2.25),
                "swirl_amp": rng.choice((-1.0, 1.0)) * rng.uniform(0.14, 0.44),
                "swirl_freq": rng.uniform(1.6, 3.2),
                "phase": rng.uniform(0.0, 0.34),
                "life": rng.uniform(0.58, 0.98),
                "radius": rng.uniform(0.018, 0.038),
                "stretch": rng.uniform(1.2, 2.1),
                "variant": idx % 4,
                "z0": rng.uniform(-0.14, 0.28),
                "rot0": (rng.uniform(0, math.tau), rng.uniform(0, math.tau), rng.uniform(0, math.tau)),
                "spin": (rng.uniform(-9.0, 9.0), rng.uniform(-9.0, 9.0), rng.uniform(-9.0, 9.0)),
            })

        for fi in range(FRAMES):
            u = fi / float(FRAMES - 1)
            sim_frame = 2 + fi * 2
            frame_objs = []
            frame_mats = []
            frame_shared_meshes = {}

            # Modulate Mantaflow fire + thruster flame cone cleanly so late wake detaches into cool rolling smoke
            thr_env = max(0.0, 1.0 - u / 0.82) ** 1.35
            fire_scale_node.outputs[0].default_value = float(32.0 * (0.12 + 0.88 * thr_env))

            # Warm thruster glow point light illuminating the rolling exhaust smoke from the nozzle
            if thr_env > 0.05:
                frame_objs.append(
                    C.add_point_light(
                        sc,
                        f"exh_nozzle_pt_{fi}",
                        (0.0, -0.80, 0.42),
                        energy=1050.0 * thr_env,
                        radius=0.24,
                        color=(1.0, 0.56, 0.14),
                    )
                )

            # 1. Jagged, turbulent volumetric rocket thruster exhaust flame cone (ZERO smooth white oval egg!)
            if thr_env > 0.05:
                flicker = 0.92 + 0.14 * math.sin(fi * 2.1)
                m_cone = C.make_volumetric_cloud_mat(
                    f"exh_flame_cone_{fi}",
                    density_scale=8.4 * thr_env,
                    smoke_color=(0.30, 0.20, 0.14),
                    emit_inner=(1.0, 0.90, 0.34),
                    emit_mid=(1.0, 0.30, 0.015),
                    emit_outer=(0.76, 0.05, 0.003),
                    emit_strength=28.0 * thr_env * flicker,
                    noise_scale=3.8,
                    noise_detail=6.0,
                    noise_roughness=0.66,
                    noise_distortion=0.90,
                    noise_w=1.2 + u * 6.5,
                    radial_falloff=1.14,
                    heat_bias=0.84,
                    heat_power=1.55,
                    wisp_min=0.30,
                    wisp_max=0.72,
                    warp_amp=0.38,
                    anisotropy=0.38,
                    cone_taper_y=0.86,
                    stretch_y=1.70,
                    mach_bands=1.40,
                    mach_freq=11.5,
                    mach_phase=u * 14.0,
                )
                frame_mats.append(m_cone)
                frame_objs.append(
                    C.add_box_domain_mesh(
                        sc,
                        f"exh_flame_cone_ob_{fi}",
                        (0.76 * (0.72 + 0.28 * thr_env), 1.44 * (0.68 + 0.32 * thr_env) * flicker, 0.74),
                        location=(0.02 * math.sin(fi * 1.7), -0.78 + 0.08 * math.sin(u * math.pi), 0.38),
                        mat=m_cone,
                    )
                )

                # Spiky jagged incandescent inner nozzle plasma jet (f00..f10)
                if u < 0.72:
                    sp_env = max(0.0, 1.0 - u / 0.72) ** 1.15
                    sp_rng = random.Random(spec["seed"] + 61 + fi * 9)
                    m_j = C.make_jagged_flash_mat(
                        f"exh_jnozzle_{fi}",
                        color_inner=(1.0, 0.90, 0.38),
                        color_outer=(1.0, 0.24, 0.012),
                        strength=18.0 * sp_env,
                        alpha=min(1.0, 1.30 * sp_env),
                        noise_scale=4.2,
                        noise_w=u * 6.0,
                    )
                    frame_mats.append(m_j)
                    me = C.build_jagged_flash_mesh(
                        f"exh_jnozzle_me_{fi}",
                        sp_rng,
                        radius_x=0.19 * (0.65 + 0.35 * sp_env),
                        radius_y=0.46 * (0.65 + 0.35 * sp_env) * flicker,
                        radius_z=0.18,
                        spike_amp=0.70,
                        subdivisions=2,
                    )
                    me.materials.append(m_j)
                    frame_objs.append(
                        C.add_instance_object(
                            sc,
                            f"exh_jnozzle_ob_{fi}",
                            me,
                            location=(0.0, -0.96 + 0.06 * math.sin(u * math.pi), 0.52),
                            rotation=(0.0, 0.0, 0.08 * math.sin(fi * 1.9)),
                        )
                    )

            # 2. Tiny turbulent glowing exhaust embers curling downstream (1-slot shared mesh!)
            bucket_mats = {}
            for idx, em in enumerate(ember_specs):
                tu = (u - em["phase"]) / max(em["life"] - em["phase"], 1e-4)
                if tu < 0.0 or tu > 1.0:
                    continue
                heat = max(0.08, (1.0 - tu) ** 1.1)
                bucket = min(3, int(tu * 4.0))
                if bucket not in bucket_mats:
                    bt = bucket / 3.0
                    col = _lerp_rgb((1.0, 0.94, 0.60), (1.0, 0.22, 0.015), bt)
                    m_em = C.make_emissive_tube_mat(
                        f"exh_em_b{bucket}_{fi}",
                        color=col,
                        strength=15.0 * ((1.0 - 0.62 * bt) ** 1.15),
                        alpha=max(0.28, 1.0 - 0.62 * bt),
                        edge_power=1.30,
                    )
                    frame_mats.append(m_em)
                    bucket_mats[bucket] = m_em
                m_em = bucket_mats[bucket]

                dist = em["reach"] * _ease_out(tu, 2.0)
                side = Vector((-em["dir"].y, em["dir"].x, 0.0))
                wiggle = em["swirl_amp"] * math.sin(tu * math.pi * em["swirl_freq"]) * (0.3 + 0.7 * tu)
                pos = Vector((0.0, -1.04, em["z0"] + 0.24)) + em["dir"] * dist + side * wiggle
                pos = _clamp_muzzle(pos, max_x=1.28, min_y=-1.24, max_y=1.36)

                v_idx = em["variant"]
                me = C.get_or_create_shared_mesh(
                    frame_shared_meshes,
                    f"exh_drop_v{v_idx}",
                    m_em,
                    lambda nm, vi=v_idx: C.build_ember_droplet_mesh(nm, random.Random(spec["seed"] + 990 + vi), radius=1.0, stretch=1.5),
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
                        f"exh_em_ob_{fi}_{idx}",
                        me,
                        location=pos,
                        rotation=rot,
                        scale=(sc_r, sc_r * em["stretch"] * 0.65, sc_r),
                    )
                )

            sc.frame_set(sim_frame)
            sc.render.filepath = str(folder / f"lit_{fi:02d}.png")
            bpy.ops.render.render(write_still=True)

            C.remove_objects_o1(frame_objs)
            C.remove_meshes_o1(list(frame_shared_meshes.values()))
            C.remove_materials_o1(frame_mats)

        meta = C.get_scene_render_meta(sc)

    elapsed = time.monotonic() - started
    return {
        "asset_id": asset_id,
        "category": spec["category"],
        "mode": "cpu-selftest" if allow_cpu_selftest else f"{backend.lower()}-full",
        "status": "baked",
        "render_backend": backend,
        "render_devices": device_names,
        "sim_solver": "Mantaflow CPU",
        "mantaflow_resolution": sim_res,
        "mantaflow_noise_scale": noise_scale if use_noise else 0,
        "tile": int(tile),
        "samples": int(samples),
        "frames": FRAMES,
        "key_frames": list(spec["key_frames"]),
        "ember_count": len(ember_specs),
        "sim_seconds": round(sim_seconds, 2),
        "replaces": list(spec["replaces"]),
        "seconds": round(elapsed, 2),
        **meta,
    }
