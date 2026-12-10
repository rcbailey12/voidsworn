"""Cycles + Mantaflow builders for wpn_muzzle_flash_heavy and wpn_trail_exhaust_plume (Issue 3569 / 3563 Run 3).

Ryan's Dec 10 binding VFX art direction: ZERO baked powder ember flecks, radial spark comets,
or scattered white spark dots. Pure volumetric fire, Mach shock structure, and billowing smoke.

3. wpn_muzzle_flash_heavy:
   Heavy warship autocannon directional muzzle blast pointing cleanly upward (+Y): fierce
   volumetric white-gold-to-amber propellant flame spear with crisp Mach shock diamond structure,
   two sharp lateral muzzle-brake compensator fire jets, transitioning cleanly into an asymmetric
   billowing warm-lit charcoal gunsmoke cloud that breaks up and disperses naturally (zero twin
   symmetric swirl balls).
4. wpn_trail_exhaust_plume:
   Mantaflow res=128 + noise upres 2 directional rocket/missile exhaust wake inside an enlarged
   5.6x7.6x4.4 open domain with continuous upward WIND thrust advection, strong vorticity and
   asymmetric S-curve turbulence, slender rocket-wake silhouette (not a fat oval egg!), crisp
   white-gold-to-amber Mach thruster flame core transitioning into detailed backlit gunmetal
   exhaust smoke that genuinely thins and disperses through f12..f15.
"""

import math
from pathlib import Path
import random
import sys
import time

import bpy
from mathutils import Euler, Vector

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


def build_muzzle_flash(out_dir, tile=512, samples=32, allow_cpu_selftest=False):
    """Bake 16 RGBA frames for wpn_muzzle_flash_heavy (Run 3 spark-free volumetric rebuild)."""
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
        ambient_tint=(0.035, 0.042, 0.072),
        ambient_strength=0.14,
        volume_bounces=2,
        transparent_bounces=16,
        seed=spec["seed"],
    )
    C.add_area_light(sc, "muzzle_key", (-3.0, 2.2, 5.2), (0.0, 0.0, 0.0), energy=1550.0, size=3.4, color=(1.0, 0.91, 0.80))
    C.add_area_light(sc, "muzzle_rim", (3.2, -1.8, 4.4), (0.0, 0.1, 0.0), energy=1240.0, size=3.2, color=(0.46, 0.72, 1.0))

    mach_core_stops = (
        (0.06, (0.44, 0.010, 0.0002)),
        (0.32, (1.00, 0.125, 0.0018)),
        (0.66, (1.00, 0.500, 0.0280)),
        (0.90, (1.00, 0.940, 0.5600)),
    )

    for fi in range(FRAMES):
        u = fi / float(FRAMES - 1)
        frame_objs = []
        frame_mats = []

        # Explosive autocannon timing: sharp ignition f00 -> fierce roaring Mach spear f01..f03 ->
        # sharp flame collapse f04..f05 -> fast-surging asymmetric billowing charcoal gunsmoke f03..f15
        flame_rise = math.sin(min(1.0, (u + 0.05) * 7.6) * math.pi * 0.5)
        flame_env = flame_rise * max(0.0, 1.0 - u / 0.36) ** 1.35

        if flame_env > 0.02:
            frame_objs.append(
                C.add_point_light(
                    sc,
                    f"muz_pt_{fi}",
                    (0.0, -0.32 + 0.80 * u, 0.55),
                    energy=2800.0 * flame_env,
                    radius=0.36,
                    color=(1.0, 0.48, 0.08),
                )
            )

        # 1. Fierce upward-firing autocannon propellant flame spear + rich amber-gold Mach shock structure
        if flame_env > 0.025:
            punch = _ease_out(min(1.0, u / 0.18), 2.3)
            tongue_cfgs = (
                (0.00, 0.92 + 0.76 * punch, 1.08 + 1.54 * punch, 1.00, 2.60, 0.4),
                (-0.23, 0.68 + 0.54 * punch, 0.86 + 1.32 * punch, 0.86, 0.0, 4.1),
                (0.28, 0.64 + 0.56 * punch, 0.90 + 1.38 * punch, 0.88, 0.0, 8.3),
            )
            for t_idx, (ang, wid, ln, gain, mach_b, w_off) in enumerate(tongue_cfgs):
                ln = min(2.58, ln)
                wid = min(1.70, wid)
                dir_v = Vector((math.sin(ang), math.cos(ang), 0.0))
                t_pos = Vector((0.0, -1.00, 0.16 + 0.03 * t_idx)) + dir_v * (0.28 + 0.47 * ln * (0.54 + 0.46 * punch))
                t_pos.x = max(-0.74, min(0.74, t_pos.x))
                t_pos.y = max(-1.24 + ln * 0.48, min(1.46 - ln * 0.48, t_pos.y))
                m_flame = C.make_volumetric_cloud_mat(
                    f"muz_flame_{fi}_{t_idx}",
                    density_scale=18.5 * flame_env * gain,
                    smoke_color=(0.13, 0.085, 0.072),
                    smoke_rim_tint=(0.44, 0.30, 0.20),
                    emit_strength=38.0 * flame_env * gain,
                    noise_scale=4.2 + t_idx * 0.45,
                    noise_detail=7.0,
                    noise_roughness=0.70,
                    noise_distortion=1.32,
                    noise_w=w_off + u * 11.5,
                    radial_falloff=1.10,
                    heat_bias=0.90,
                    heat_power=1.50,
                    wisp_min=0.28,
                    wisp_max=0.66,
                    warp_amp=0.44,
                    anisotropy=0.48,
                    cone_taper_y=1.14,
                    stretch_y=1.84,
                    mach_bands=mach_b,
                    mach_freq=12.0,
                    mach_phase=u * 18.0,
                    fire_ramp_stops=mach_core_stops if t_idx == 0 else C.FORGE_FIRE_STOPS,
                    billow_mix=0.28,
                    billow_scale=4.2,
                    advect_offset=(0.0, -1.15 * u, 0.0),
                    heat_soot_carve=0.74,
                )
                frame_mats.append(m_flame)
                frame_objs.append(
                    C.add_box_domain_mesh(
                        sc,
                        f"muz_flame_ob_{fi}_{t_idx}",
                        (wid, ln, 1.34),
                        location=t_pos,
                        rotation=(0.0, 0.0, -ang),
                        mat=m_flame,
                    )
                )

            # Crisp white-gold inner Mach shock diamond core spear (calibrated for AgX - zero pale peach blowout!)
            spear_env = max(0.0, 1.0 - u / 0.25) ** 1.25
            if spear_env > 0.04:
                sp_len = min(1.98, 0.82 + 1.14 * punch)
                sp_wid = min(0.76, 0.40 + 0.34 * punch)
                m_sp = C.make_volumetric_cloud_mat(
                    f"muz_mach_core_{fi}",
                    density_scale=13.0 * spear_env,
                    smoke_color=(0.20, 0.11, 0.06),
                    emit_strength=46.0 * spear_env,
                    noise_scale=4.8,
                    noise_detail=6.0,
                    noise_roughness=0.66,
                    noise_distortion=0.95,
                    noise_w=2.2 + u * 12.5,
                    radial_falloff=1.14,
                    heat_bias=0.92,
                    heat_power=1.40,
                    wisp_min=0.24,
                    wisp_max=0.64,
                    warp_amp=0.34,
                    cone_taper_y=1.24,
                    stretch_y=2.00,
                    mach_bands=3.0,
                    mach_freq=13.5,
                    mach_phase=u * 22.0,
                    fire_ramp_stops=mach_core_stops,
                    billow_mix=0.20,
                    billow_scale=4.4,
                    heat_soot_carve=0.76,
                )
                frame_mats.append(m_sp)
                frame_objs.append(
                    C.add_box_domain_mesh(
                        sc,
                        f"muz_mach_core_ob_{fi}",
                        (sp_wid, sp_len, 0.86),
                        location=(0.0, -0.86 + 0.50 * sp_len, 0.36),
                        mat=m_sp,
                    )
                )

        # 2. Two razor-sharp lateral muzzle-brake compensator fire jets (f00..f05, crisp supersonic fans!)
        vent_fire = max(0.0, 1.0 - u / 0.34) ** 1.25
        vent_smoke = math.sin(min(1.0, (u + 0.06) * 6.8) * math.pi * 0.5) * max(0.0, 1.0 - u / 0.48) ** 1.15
        if vent_smoke > 0.04:
            v_punch = _ease_out(min(1.0, u / 0.28), 2.4)
            v_len = min(1.88, 0.64 + 1.24 * v_punch)
            v_wid = min(0.76, 0.34 + 0.42 * v_punch)
            v_dist = 0.42 + 0.56 * v_punch
            for s_idx, side in enumerate((-1.0, 1.0)):
                asym = 1.07 if s_idx == 0 else 0.93
                ang = side * (1.18 + 0.14 * v_punch + (0.04 if s_idx == 0 else -0.05))
                vx = side * v_dist * asym
                vy = -0.84 + 0.46 * v_punch + (0.05 if s_idx == 0 else -0.04)
                m_vent = C.make_volumetric_cloud_mat(
                    f"muz_vent_{fi}_{s_idx}",
                    density_scale=16.5 * vent_smoke,
                    smoke_color=_lerp_rgb((0.14, 0.095, 0.08), (0.09, 0.09, 0.11), min(1.0, u * 2.0)),
                    smoke_rim_tint=_lerp_rgb((0.46, 0.32, 0.22), (0.38, 0.40, 0.48), min(1.0, u * 2.0)),
                    emit_strength=36.0 * vent_fire,
                    noise_scale=4.6 + s_idx * 0.35,
                    noise_detail=7.0,
                    noise_roughness=0.70,
                    noise_distortion=1.30,
                    noise_w=3.2 + s_idx * 4.7 + u * 10.0,
                    radial_falloff=1.14,
                    heat_bias=0.88,
                    heat_power=1.55,
                    wisp_min=min(0.48, 0.26 + 0.22 * u),
                    wisp_max=0.66,
                    warp_amp=0.40,
                    anisotropy=0.46,
                    cone_taper_y=1.18,
                    stretch_y=1.95,
                    mach_bands=0.65,
                    mach_freq=9.0,
                    mach_phase=u * 14.0,
                    fire_ramp_stops=C.FORGE_FIRE_STOPS,
                    billow_mix=0.26,
                    billow_scale=4.4,
                    heat_soot_carve=0.72 if vent_fire > 0.08 else 0.0,
                )
                frame_mats.append(m_vent)
                frame_objs.append(
                    C.add_box_domain_mesh(
                        sc,
                        f"muz_vent_ob_{fi}_{s_idx}",
                        (v_wid * asym, v_len * asym, 1.12),
                        location=(max(-0.74, min(0.74, vx)), max(-0.86, min(0.40, vy)), 0.08),
                        rotation=(0.0, 0.0, -ang),
                        mat=m_vent,
                    )
                )

        # 3. Asymmetric billowing warm-lit charcoal gunsmoke cloud (f02..f15, zero twin swirl balls!)
        smoke_rise = math.sin(min(1.0, max(0.0, (u - 0.03)) * 5.0) * math.pi * 0.5)
        if smoke_rise > 0.03:
            adv = 0.68 * u + 0.32 * _ease_out(u, 1.45)
            sz_env = math.sin(min(1.0, (u + 0.08) * 1.42) * math.pi * 0.5)
            smoke_lobes = (
                (
                    (0.16 * adv - 0.04, -0.78 + 1.54 * adv, -0.02),
                    (1.26 + 0.44 * sz_env, 1.56 + 0.54 * sz_env, 1.50),
                    1.00,
                    1.3,
                    -0.14,
                    0.55,
                    1.08,
                ),
                (
                    (-0.26 - 0.58 * adv, -0.76 + 1.06 * adv, 0.07),
                    (1.18 + 0.42 * sz_env, 1.30 + 0.40 * sz_env, 1.36),
                    0.88,
                    6.1,
                    0.54,
                    -0.65,
                    0.94,
                ),
                (
                    (0.28 + 0.50 * adv, -0.58 + 1.40 * adv, -0.07),
                    (0.96 + 0.32 * sz_env, 1.38 + 0.46 * sz_env, 1.28),
                    0.84,
                    11.4,
                    -0.66,
                    0.45,
                    1.02,
                ),
                (
                    (-0.10 + 0.12 * adv, -0.80 + 0.74 * adv, 0.04),
                    (1.14 + 0.34 * sz_env, 1.02 + 0.32 * sz_env, 1.24),
                    0.82,
                    16.7,
                    0.28,
                    -0.40,
                    0.86,
                ),
            )
            for l_idx, (loc, sz, d_mul, w_off, rot_z, sw_k, life_end) in enumerate(smoke_lobes):
                if u > life_end:
                    continue
                l_late = max(0.0, (u - 0.28) / max(life_end - 0.28, 0.1))
                l_fade = max(0.0, 1.0 - (l_late ** 1.15))
                l_env = smoke_rise * (0.055 + 0.945 * l_fade)
                if l_env < 0.04:
                    continue
                csz = (min(1.68, sz[0]), min(2.04, sz[1]), sz[2])
                max_cx = max(0.05, 1.48 - csz[0] * 0.47)
                max_cy = max(0.05, 1.48 - csz[1] * 0.47)
                cloc = (
                    max(-max_cx, min(max_cx, loc[0])),
                    max(-max_cy, min(max_cy, loc[1])),
                    loc[2],
                )
                warm_glow = max(0.0, 1.0 - u / 0.40) ** 1.50 * 30.0
                smk_core = _lerp_rgb((0.12, 0.095, 0.088), (0.085, 0.088, 0.108), min(1.0, u * 1.15))
                smk_rim = _lerp_rgb((0.48, 0.36, 0.27), (0.42, 0.44, 0.54), min(1.0, u * 1.15))
                m_smk = C.make_volumetric_cloud_mat(
                    f"muz_smk_{fi}_{l_idx}",
                    density_scale=21.5 * l_env * d_mul,
                    smoke_color=smk_core,
                    smoke_rim_tint=smk_rim,
                    emit_strength=warm_glow,
                    noise_scale=3.8 + l_idx * 0.42,
                    noise_detail=7.0,
                    noise_roughness=0.70,
                    noise_distortion=1.42,
                    noise_w=w_off + u * 10.5,
                    radial_falloff=1.14,
                    heat_bias=max(0.20, 0.78 - 0.48 * u),
                    heat_power=1.60,
                    wisp_min=min(0.56, 0.22 + 0.34 * u),
                    wisp_max=0.66,
                    warp_amp=0.52,
                    anisotropy=0.52,
                    swirl_strength=sw_k * (0.35 + 0.65 * u),
                    fire_ramp_stops=C.FORGE_FIRE_STOPS,
                    billow_mix=0.38,
                    billow_scale=3.8 + l_idx * 0.30,
                    advect_offset=(0.0, -0.92 * u, 0.0),
                    heat_soot_carve=0.58 if warm_glow > 1.0 else 0.0,
                )
                frame_mats.append(m_smk)
                frame_objs.append(
                    C.add_box_domain_mesh(
                        sc,
                        f"muz_smk_ob_{fi}_{l_idx}",
                        csz,
                        location=cloc,
                        rotation=(0.0, 0.0, rot_z),
                        mat=m_smk,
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
            "run_rev": "r4_cubic_smooth_v17",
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

            # Open Mantaflow domain (X in [-2.5, +2.5], Y in [-2.7, +3.7]) far beyond camera +-2.0,
            # giving ~19% finer voxels at res=128 while letting the exhaust wake rocket upward freely!
            bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0.0, 0.50, 0.0))
            dom = bpy.context.object
            dom.name = "exhaust_mantaflow_domain"
            dom.scale = (5.0, 6.4, 3.8)
            bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)

            mod = dom.modifiers.new("Mantaflow", "FLUID")
            mod.fluid_type = "DOMAIN"
            ds = mod.domain_settings
            ds.domain_type = "GAS"
            ds.resolution_max = sim_res
            if hasattr(ds, "display_interpolation"):
                ds.display_interpolation = "CUBIC"
            use_adapt = sim_res >= 48
            ds.use_adaptive_domain = use_adapt
            if use_adapt:
                ds.adapt_margin = 6
                ds.adapt_threshold = 0.002
            ds.alpha = 0.0
            ds.beta = 0.0
            ds.vorticity = 0.35
            ds.gravity = (0.0, 0.0, 0.0)
            ds.use_dissolve_smoke = False
            for side in ("front", "back", "right", "left", "top", "bottom"):
                setattr(ds, "use_collision_border_" + side, False)
            ds.use_noise = use_noise
            if use_noise:
                ds.noise_scale = noise_scale
                ds.noise_strength = 1.25
                ds.noise_pos_scale = 1.75
                ds.noise_time_anim = 0.45
            ds.cache_type = "ALL"
            ds.cache_directory = str(cache)
            ds.cache_frame_start = 1
            ds.cache_frame_end = sim_frames

            # Undamped steady upward WIND thrust effector (flow=0.0, no keyframes) paired with
            # numerically stable vorticity=0.35 so the wake detaches cleanly and rockets across +Y through f15!
            bpy.ops.object.effector_add(type="WIND", location=(0.0, -1.60, 0.0))
            wind = bpy.context.object
            wind.name = "exhaust_thrust_wind"
            wind.rotation_euler = Euler((-math.pi * 0.5, 0.0, 0.0), "XYZ")
            wind.field.strength = 0.94
            wind.field.flow = 0.0
            wind.field.noise = 0.35

            # Off-center turbulence effector (flow=0.0, stable strength) carving asymmetric S-curve wake curls
            bpy.ops.object.effector_add(type="TURBULENCE", location=(0.24, 0.35, 0.0))
            turb = bpy.context.object
            turb.name = "exhaust_turb_field"
            turb.field.strength = 0.72
            turb.field.size = 0.54
            turb.field.flow = 0.0
            turb.field.noise = 0.45

            rng = random.Random(spec["seed"])
            subf = 1 if sim_res <= 32 else 3

            # Compact tight rocket thruster nozzle firing a fierce burst along +Y (detaches cleanly after frame 10!)
            nozzle = _lumpy_flow_ico("exhaust_nozzle_core", 0.21, (0.0, -1.24, 0.0), rng)
            _attach_flow(
                nozzle,
                "BOTH",
                density=2.5,
                on_start=1,
                on_end=10,
                temperature=2.6,
                fuel=2.4,
                velocity_coord=(0.0, 2.75, 0.0),
                drift=0.64,
                subframes=subf,
            )

            # 8 slender staggered asymmetric wake emitters feeding the rising column then detaching cleanly
            for k in range(8):
                start_f = 1 + (k % 3) * 2
                travel = 11 + (k % 3) * 2
                clump = _lumpy_flow_ico(f"exhaust_clump_{k}", rng.uniform(0.17, 0.215), (0.0, -1.14, 0.0), rng)
                side_amp = (1.0 if k % 3 != 0 else -1.15) * rng.uniform(0.11, 0.26)
                freq = rng.uniform(1.4, 2.3)
                z_off = rng.uniform(-0.12, 0.12)
                y_end = rng.uniform(0.18, 0.76)
                for f in range(start_f, min(sim_frames, start_f + travel) + 1):
                    tu = (f - start_f) / max(1.0, float(travel))
                    y = -1.14 + (y_end + 1.14) * _ease_out(tu, 1.65)
                    x = side_amp * math.sin(tu * math.pi * freq) * (0.15 + 0.85 * tu) + 0.08 * tu
                    clump.location = (x, y, z_off * tu)
                    clump.keyframe_insert("location", frame=f)
                on_end = min(14, start_f + 7) if k < 6 else 18
                if k < 2:
                    _attach_flow(
                        clump,
                        "BOTH",
                        density=2.05,
                        on_start=start_f,
                        on_end=min(start_f + 5, on_end),
                        temperature=2.0,
                        fuel=1.6,
                        velocity_coord=(rng.uniform(-0.22, 0.26), 2.30, 0.0),
                        drift=0.62,
                        subframes=subf,
                    )
                else:
                    _attach_flow(
                        clump,
                        "SMOKE",
                        density=2.4,
                        on_start=start_f,
                        on_end=on_end,
                        velocity_coord=(rng.uniform(-0.26, 0.30), 2.05, 0.0),
                        drift=0.64,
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

    # Render phase: keep entire cache load + Mantaflow frame evaluation inside isolated TEMP CWD
    with C.isolated_temp_cwd(prefix="manta_exhaust_render_3563_"):
        sc, backend, device_names = C.setup_scene(
            tile=tile,
            samples=samples,
            allow_cpu_selftest=allow_cpu_selftest,
            frame_end=sim_frames,
            ambient_tint=(0.036, 0.044, 0.078),
            ambient_strength=0.16,
            volume_bounces=2,
            transparent_bounces=16,
            seed=spec["seed"],
            volume_step_rate=0.42 if not allow_cpu_selftest else 1.15,
            volume_preview_step_rate=0.42 if not allow_cpu_selftest else 1.15,
            volume_max_steps=640 if not allow_cpu_selftest else 96,
        )
        dom, cached_sim_s = gas_cache.load(folder, cache, inputs)
        sim_seconds = cached_sim_s

        C.add_area_light(sc, "exhaust_key", (-3.2, 2.4, 5.4), (0.0, 0.1, 0.0), energy=2050.0, size=3.6, color=(1.0, 0.92, 0.82))
        C.add_area_light(sc, "exhaust_back", (3.2, -1.6, 4.0), (0.0, 0.2, 0.0), energy=2100.0, size=3.4, color=(0.50, 0.78, 1.0))

        # Slender rocket-wake silhouette + smooth CUBIC-interpolated backlit gunmetal smoke + curling thruster fire
        dom_mat, controls = C.make_blackbody_mantaflow_mat(
            "exhaust_vol_mat",
            smoke_color=(0.165, 0.185, 0.235),
            smoke_rim_tint=(0.66, 0.72, 0.84),
            soot_density=5.4,
            density_min=0.07,
            anisotropy=0.54,
            temp_power=2.36,
            fire_strength=26.0,
            flame_power=2.04,
            heat_min=0.16,
            heat_max=0.90,
            temp_min=2.25,
            temp_max=3.40,
            temp_weight=0.0,
            flame_density_boost=1.05,
            flame_soot_carve=0.72,
            smoke_glow=0.024,
            fade_center=(0.0, 0.14, 0.0),
            fade_radii=(1.00, 1.48, 1.48),
            fade_start=0.74,
            fade_end=0.98,
            fade_warp=0.30,
            xy_safe_min=1.40,
            xy_safe_max=1.55,
            fire_ramp_stops=C.FORGE_FIRE_STOPS,
            return_controls=True,
            volume_interpolation="CUBIC",
            volume_step_rate=0.70 if not allow_cpu_selftest else 1.0,
            turb_strength=0.40,
            turb_scale=3.4,
            turb_warp=0.34,
            turb_heat_boost=0.38,
            turb_density_feather=0.24,
        )
        dom.data.materials.clear()
        dom.data.materials.append(dom_mat)

        mach_core_stops = (
            (0.06, (0.46, 0.012, 0.0002)),
            (0.32, (1.00, 0.140, 0.0020)),
            (0.66, (1.00, 0.520, 0.0320)),
            (0.88, (1.00, 0.950, 0.6000)),
        )

        exhaust_sim_map = (1, 4, 7, 10, 13, 15, 17, 19, 21, 23, 25, 26, 27, 28, 29, 30)

        for fi in range(FRAMES):
            u = fi / float(FRAMES - 1)
            sim_frame = exhaust_sim_map[fi]
            frame_objs = []
            frame_mats = []

            # Explosive thruster ignition f00->f03 -> sharp throttle cutoff f04..f05 -> upward-rocketing wispy smoke f06..f15!
            thr_rise = math.sin(min(1.0, (u + 0.02) * 14.0) * math.pi * 0.5)
            thr_env = thr_rise * max(0.0, 1.0 - u / 0.36) ** 1.40
            controls["fire_scale"].outputs[0].default_value = float(52.0 * (0.003 + 0.997 * thr_env))
            late_thin = max(0.0, (u - 0.38) / 0.62)
            # Mantaflow R96+ density naturally drops ~7x from sim_frame 10..30; gentle shader thinning keeps f15 cleanly active (16/16)!
            soot_d = 7.0 * (0.65 + 0.35 * min(1.0, u * 6.5)) * (0.34 ** (late_thin ** 1.30))
            controls["density_scale"].outputs[0].default_value = float(soot_d)
            controls["density_min"].outputs[0].default_value = float(0.036 + 0.042 * (late_thin ** 1.35))
            controls["smoke_glow"].outputs[0].default_value = float(0.034 * max(0.12, 1.0 - 0.88 * u))
            controls["late_erode"].outputs[0].default_value = float(0.54 * (late_thin ** 1.35))
            controls["late_erode_w"].outputs[0].default_value = float(u * 10.5)
            controls["turb_w"].outputs[0].default_value = float(1.2 + u * 8.5)

            # Warm nozzle point light backlighting the gunmetal smoke column from below
            if thr_env > 0.04:
                frame_objs.append(
                    C.add_point_light(
                        sc,
                        f"exh_nozzle_pt_{fi}",
                        (0.0, -0.92 + 0.14 * u, 0.44),
                        energy=1850.0 * thr_env,
                        radius=0.26,
                        color=(1.0, 0.44, 0.06),
                    )
                )

            # 1. Crisp white-gold-to-amber Mach thruster flame spear anchored at nozzle (punchy ignition f00->f02!)
            if thr_env > 0.04:
                ig_grow = 0.44 + 0.66 * _ease_out(min(1.0, u / 0.16), 3.6)
                flicker = 0.90 + 0.16 * math.sin(fi * 2.3)
                m_cone = C.make_volumetric_cloud_mat(
                    f"exh_flame_cone_{fi}",
                    density_scale=11.0 * thr_env,
                    smoke_color=(0.14, 0.088, 0.072),
                    smoke_rim_tint=(0.44, 0.30, 0.20),
                    emit_strength=38.0 * thr_env * flicker,
                    noise_scale=4.4,
                    noise_detail=6.0,
                    noise_roughness=0.68,
                    noise_distortion=1.10,
                    noise_w=1.4 + u * 9.0,
                    radial_falloff=1.16,
                    heat_bias=0.88,
                    heat_power=1.55,
                    wisp_min=0.26,
                    wisp_max=0.66,
                    warp_amp=0.34,
                    anisotropy=0.44,
                    cone_taper_y=1.08,
                    stretch_y=1.90,
                    mach_bands=2.4,
                    mach_freq=12.5,
                    mach_phase=u * 20.0,
                    fire_ramp_stops=C.FORGE_FIRE_STOPS,
                    billow_mix=0.22,
                    billow_scale=4.2,
                    advect_offset=(0.0, -1.35 * u, 0.0),
                    heat_soot_carve=0.74,
                )
                frame_mats.append(m_cone)
                frame_objs.append(
                    C.add_box_domain_mesh(
                        sc,
                        f"exh_flame_cone_ob_{fi}",
                        (0.64 * ig_grow * (0.72 + 0.28 * thr_env), 1.56 * ig_grow * (0.68 + 0.32 * thr_env) * flicker, 0.72),
                        location=(0.02 * math.sin(fi * 1.9), -0.96 + 0.28 * ig_grow, 0.38),
                        mat=m_cone,
                    )
                )

                # Inner blazing white-gold Mach shock diamond needle (pure volumetric)
                core_env = thr_rise * max(0.0, 1.0 - u / 0.42) ** 1.30
                if core_env > 0.05:
                    m_j = C.make_volumetric_cloud_mat(
                        f"exh_mach_inner_{fi}",
                        density_scale=12.5 * core_env,
                        smoke_color=(0.20, 0.11, 0.06),
                        emit_strength=48.0 * core_env * flicker,
                        noise_scale=5.0,
                        noise_detail=5.0,
                        noise_roughness=0.64,
                        noise_distortion=0.85,
                        noise_w=3.2 + u * 11.5,
                        radial_falloff=1.14,
                        heat_bias=0.92,
                        heat_power=1.42,
                        wisp_min=0.22,
                        wisp_max=0.62,
                        warp_amp=0.26,
                        cone_taper_y=1.20,
                        stretch_y=2.05,
                        mach_bands=3.0,
                        mach_freq=14.5,
                        mach_phase=u * 24.0,
                        fire_ramp_stops=mach_core_stops,
                        billow_mix=0.18,
                        billow_scale=4.4,
                        advect_offset=(0.0, -1.70 * u, 0.0),
                        heat_soot_carve=0.78,
                    )
                    frame_mats.append(m_j)
                    frame_objs.append(
                        C.add_box_domain_mesh(
                            sc,
                            f"exh_mach_inner_ob_{fi}",
                            (0.36 * ig_grow, 1.14 * ig_grow * flicker, 0.52),
                            location=(0.0, -1.02 + 0.18 * ig_grow, 0.48),
                            mat=m_j,
                        )
                    )

            sc.frame_set(sim_frame)
            sc.render.filepath = str(folder / f"lit_{fi:02d}.png")
            bpy.ops.render.render(write_still=True)

            C.remove_objects_o1(frame_objs)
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
        "sim_seconds": round(sim_seconds, 2),
        "replaces": list(spec["replaces"]),
        "seconds": round(elapsed, 2),
        **meta,
    }
