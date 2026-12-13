"""Mantaflow + Cycles builder for heavy_hit_breach_plume (Issue 3569 / 3563 Run 3).

Ryan's Dec 10 binding VFX art direction: ZERO baked radial slag spark comets or bright scattered
spark confetti flecks. Pure violent high-res Mantaflow molten armor-breach fireball (deeper
scorching white-gold-to-rich-forge-orange contrast, never pale peach) rolling into asymmetric
curling backlit charcoal soot billows (never a circular cookie-cutter lump!) + a small handful
(12) of dark tumbling jagged scorched hull splinters, continuing to billow and thin naturally
through f15.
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


def _ease_out(u, k=3.2):
    return (1.0 - math.exp(-k * u)) / (1.0 - math.exp(-k))


def _clamp_breach(vec, limit=1.36):
    return Vector((
        max(-limit, min(limit, float(vec.x))),
        max(-limit, min(limit, float(vec.y))),
        float(vec.z),
    ))


def _lumpy_flow_ico(name, radius, location, rng):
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


def build_heavy_hit_breach(
    out_dir,
    phase="all",
    tile=512,
    samples=32,
    allow_cpu_selftest=False,
    sim_res_override=0,
    disable_noise=False,
):
    """Bake Mantaflow sim (res=160 + noise upres 2) and Cycles GPU render for heavy_hit_breach_plume."""
    asset_id = "heavy_hit_breach_plume"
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

    breach_origin = Vector((-0.44, -0.62, 0.0))
    breach_axis = Vector((0.46, 0.89, 0.0)).normalized()
    breach_side = Vector((-breach_axis.y, breach_axis.x, 0.0))

    started = time.monotonic()
    sim_seconds = 0.0

    if phase in ("sim", "all"):
        with C.isolated_temp_cwd(prefix="manta_breach_3563_"):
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

            # Open 5.6x5.6x4.0 Mantaflow domain (walls far beyond camera +-2.0, ~18% finer voxels at res=160)
            bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0.0, 0.12, 0.0))
            dom = bpy.context.object
            dom.name = "breach_mantaflow_domain"
            dom.scale = (5.6, 5.6, 4.0)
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
            ds.vorticity = 0.38
            ds.gravity = (0.0, 0.0, 0.0)
            ds.use_dissolve_smoke = False
            for side in ("front", "back", "right", "left", "top", "bottom"):
                setattr(ds, "use_collision_border_" + side, False)
            ds.use_noise = use_noise
            if use_noise:
                ds.noise_scale = noise_scale
                ds.noise_strength = 1.30
                ds.noise_pos_scale = 1.75
                ds.noise_time_anim = 0.44
            ds.cache_type = "ALL"
            ds.cache_directory = str(cache)
            ds.cache_frame_start = 1
            ds.cache_frame_end = sim_frames

            # Undamped steady directional blowout wind (flow=0.0, no keyframes) paired with numerically
            # stable vorticity=0.38 so the breach plume surges diagonally up-right and curls through f15!
            bpy.ops.object.effector_add(type="WIND", location=tuple(breach_origin - breach_axis * 0.9))
            wind = bpy.context.object
            wind.name = "breach_blowout_wind"
            wind.rotation_euler = breach_axis.to_track_quat("Z", "Y").to_euler()
            wind.field.strength = 0.78
            wind.field.flow = 0.0
            wind.field.noise = 0.35

            # Off-center turbulence effector (flow=0.0, stable strength) carving asymmetric curling soot folds
            bpy.ops.object.effector_add(type="TURBULENCE", location=(0.24, 0.22, 0.0))
            turb = bpy.context.object
            turb.name = "breach_turb_field"
            turb.field.strength = 0.78
            turb.field.size = 0.58
            turb.field.flow = 0.0
            turb.field.noise = 0.45

            rng = random.Random(spec["seed"])
            subf = 1 if sim_res <= 32 else 3

            # Violent asymmetric molten armor-breach detonation jet bursting sharply along breach_axis
            core = _lumpy_flow_ico("breach_core_fire", 0.30, tuple(breach_origin), rng)
            _attach_flow(
                core,
                "BOTH",
                density=2.8,
                on_start=1,
                on_end=10,
                temperature=2.9,
                fuel=2.8,
                velocity_coord=tuple(breach_axis * 2.35),
                drift=0.62,
                subframes=subf,
            )

            # 7 genuinely asymmetric directional blowout lobes surging out of the hull breach
            lobe_specs = (
                (-0.14, 0.96, 1, 8, True, 1.85),
                (0.08, 1.04, 1, 8, True, 1.95),
                (0.32, 0.84, 1, 8, True, 1.60),
                (-0.52, 0.68, 2, 10, True, 1.45),
                (0.68, 0.62, 2, 12, False, 1.35),
                (-0.84, 0.58, 3, 14, False, 1.25),
                (0.18, 0.90, 4, 16, False, 1.45),
            )
            for k, (ang_off, reach, start_f, on_end, is_fire, vel_k) in enumerate(lobe_specs):
                ray = (breach_axis * math.cos(ang_off) + breach_side * math.sin(ang_off)).normalized()
                z_dir = rng.uniform(-0.18, 0.18)
                travel = 10 + (k % 3) * 2
                clump = _lumpy_flow_ico(f"breach_clump_{k}", rng.uniform(0.18, 0.23), tuple(breach_origin), rng)
                for f in range(start_f, min(sim_frames, start_f + travel) + 1):
                    tu = (f - start_f) / max(1.0, float(travel))
                    d = reach * _ease_out(tu, 2.2)
                    p = _clamp_breach(breach_origin + ray * d + Vector((0.0, 0.0, z_dir * d)), limit=0.98)
                    clump.location = (p.x, p.y, p.z)
                    clump.keyframe_insert("location", frame=f)
                if is_fire:
                    _attach_flow(
                        clump,
                        "BOTH",
                        density=1.8,
                        on_start=start_f,
                        on_end=on_end,
                        temperature=2.4,
                        fuel=2.2,
                        velocity_coord=tuple(ray * vel_k),
                        drift=0.58,
                        subframes=subf,
                    )
                else:
                    _attach_flow(
                        clump,
                        "SMOKE",
                        density=2.2,
                        on_start=start_f,
                        on_end=on_end,
                        velocity_coord=tuple(ray * vel_k),
                        drift=0.60,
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
    with C.isolated_temp_cwd(prefix="manta_breach_render_3563_"):
        sc, backend, device_names = C.setup_scene(
            tile=tile,
            samples=samples,
            allow_cpu_selftest=allow_cpu_selftest,
            frame_end=sim_frames,
            ambient_tint=(0.032, 0.038, 0.068),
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

        # Dramatic warm-neutral key + bright cool steel space rim carving rich 3D backlit charcoal folds!
        C.add_area_light(sc, "breach_key", (-3.4, -2.0, 5.2), (0.0, 0.0, 0.0), energy=2350.0, size=3.4, color=(1.0, 0.92, 0.82))
        C.add_area_light(sc, "breach_rim", (3.2, 2.4, 4.4), (0.0, 0.0, 0.0), energy=2950.0, size=3.4, color=(0.50, 0.78, 1.0))

        # Deeper scorching white-gold-to-rich-forge-orange fire + smooth CUBIC backlit charcoal soot
        dom_mat, controls = C.make_blackbody_mantaflow_mat(
            "breach_soot_fire_mat",
            smoke_color=(0.165, 0.162, 0.195),
            smoke_rim_tint=(0.68, 0.72, 0.84),
            soot_density=6.0,
            density_min=0.07,
            anisotropy=0.54,
            temp_power=2.42,
            fire_strength=26.0,
            flame_power=2.08,
            heat_min=0.15,
            heat_max=0.90,
            temp_min=2.15,
            temp_max=3.40,
            temp_weight=0.0,
            flame_density_boost=1.20,
            flame_soot_carve=0.76,
            smoke_glow=0.024,
            fade_center=(0.06, 0.08, 0.0),
            fade_radii=(1.28, 1.52, 1.55),
            fade_start=0.74,
            fade_end=0.98,
            fade_warp=0.34,
            xy_safe_min=1.40,
            xy_safe_max=1.55,
            fire_ramp_stops=C.FORGE_FIRE_STOPS,
            return_controls=True,
            volume_interpolation="CUBIC",
            volume_step_rate=0.70 if not allow_cpu_selftest else 1.0,
            turb_strength=0.42,
            turb_scale=3.6,
            turb_warp=0.36,
            turb_heat_boost=0.40,
            turb_density_feather=0.25,
        )
        dom.data.materials.clear()
        dom.data.materials.append(dom_mat)

        rng = random.Random(spec["seed"] + 400)

        # Small handful (12) of dark tumbling jagged scorched hull splinters (matte scorched steel, ZERO glint dots!)
        hull_splinters = []
        splinter_offs = (-1.15, -0.82, -0.52, -0.26, -0.04, 0.18, 0.40, 0.66, 0.96, 1.22, -0.68, 0.52)
        for idx, base_off in enumerate(splinter_offs):
            ang_off = max(-1.36, min(1.36, base_off + rng.uniform(-0.12, 0.12)))
            direction = (breach_axis * math.cos(ang_off) + breach_side * math.sin(ang_off)).normalized()
            hull_splinters.append({
                "dir": direction,
                "reach": rng.uniform(0.90, 1.76),
                "drag": rng.uniform(1.9, 3.0),
                "length": rng.uniform(0.12, 0.24),
                "width": rng.uniform(0.068, 0.135),
                "thick": rng.uniform(0.042, 0.084),
                "rot0": (rng.uniform(0, math.tau), rng.uniform(0, math.tau), rng.uniform(0, math.tau)),
                "spin": (rng.uniform(-7.0, 7.0), rng.uniform(-7.0, 7.0), rng.uniform(-8.0, 8.0)),
                "delay": rng.uniform(0.02, 0.09),
                "life": rng.uniform(0.58, 0.88),
                "z0": rng.uniform(0.58, 1.06),
                "seed": spec["seed"] + 720 + idx,
            })

        breach_core_stops = (
            (0.06, (0.38, 0.006, 0.0001)),
            (0.38, (0.98, 0.095, 0.0010)),
            (0.74, (1.00, 0.400, 0.0160)),
            (0.95, (1.00, 0.900, 0.4400)),
        )
        # Blast-physics time map: explosive armor-breach expansion f00..f03, rolling soot dispersion f04..f15!
        breach_sim_map = (1, 5, 9, 12, 15, 17, 19, 21, 23, 25, 26, 27, 28, 29, 30, 31)

        for fi in range(FRAMES):
            u = fi / float(FRAMES - 1)
            sim_frame = breach_sim_map[fi]
            frame_objs = []
            frame_mats = []

            # Violent molten detonation f00->f03 -> sharp forge cooling f03..f05 -> rolling wispy charcoal soot f06..f15!
            fire_rise = math.sin(min(1.0, (u + 0.015) * 16.0) * math.pi * 0.5)
            fire_env = max(0.002, fire_rise * (1.0 - min(1.0, u / 0.36)) ** 1.45)
            controls["fire_scale"].outputs[0].default_value = float(54.0 * fire_env)
            late_thin = max(0.0, (u - 0.36) / 0.64)
            # Mantaflow R96+ density naturally drops ~8x by sim_frame 31; gentle shader thinning keeps f15 cleanly active (16/16)!
            soot_d = 7.4 * (0.60 + 0.40 * min(1.0, u * 7.0)) * (0.34 ** (late_thin ** 1.30))
            controls["density_scale"].outputs[0].default_value = float(soot_d)
            controls["density_min"].outputs[0].default_value = float(0.036 + 0.042 * (late_thin ** 1.35))
            controls["smoke_glow"].outputs[0].default_value = float(0.034 * max(0.12, 1.0 - 0.88 * u))
            controls["late_erode"].outputs[0].default_value = float(0.56 * (late_thin ** 1.35))
            controls["late_erode_w"].outputs[0].default_value = float(u * 11.0)
            controls["turb_w"].outputs[0].default_value = float(2.1 + u * 9.0)

            flare_env = math.sin(min(1.0, (u + 0.01) * 14.0) * math.pi * 0.5) * max(0.0, 1.0 - u / 0.30) ** 1.45
            if flare_env > 0.02:
                frame_objs.append(
                    C.add_point_light(
                        sc,
                        f"br_pt_{fi}",
                        tuple(breach_origin + breach_axis * (0.48 * u) + Vector((0.0, 0.0, 0.46))),
                        energy=2600.0 * flare_env,
                        radius=0.34,
                        color=(1.0, 0.38, 0.04),
                    )
                )

            # 1. Violent pure-volumetric molten armor-breach mouth fireball & jet (deep forge-orange, zero peach!)
            if flare_env > 0.03:
                c_grow = 0.28 + 0.96 * _ease_out(min(1.0, u / 0.16), 4.0)
                m_core = C.make_volumetric_cloud_mat(
                    f"br_vcore_{fi}",
                    density_scale=11.0 * flare_env,
                    smoke_color=(0.14, 0.075, 0.05),
                    emit_strength=22.0 * flare_env,
                    noise_scale=5.6,
                    noise_detail=6.0,
                    noise_roughness=0.72,
                    noise_distortion=1.75,
                    noise_w=1.6 + u * 12.0,
                    radial_falloff=1.24,
                    heat_bias=0.82,
                    heat_power=1.95,
                    wisp_min=0.40,
                    wisp_max=0.70,
                    warp_amp=0.58,
                    fire_ramp_stops=breach_core_stops,
                    billow_mix=0.26,
                    billow_scale=5.0,
                    heat_soot_carve=0.76,
                )
                frame_mats.append(m_core)
                fpos = breach_origin + breach_axis * (0.16 + 0.52 * _ease_out(min(1.0, u / 0.24), 2.8)) + Vector((0.0, 0.0, 0.56))
                frame_objs.append(
                    C.add_box_domain_mesh(
                        sc,
                        f"br_vcore_ob_{fi}",
                        (1.24 * c_grow, 1.56 * c_grow, 0.96),
                        location=_clamp_breach(fpos, limit=0.88),
                        rotation=(0.0, 0.0, -0.48),
                        mat=m_core,
                    )
                )

                # Turbulent directional volumetric fire jet tearing out of the hull breach
                m_bjet = C.make_volumetric_cloud_mat(
                    f"br_fjet_{fi}",
                    density_scale=10.5 * flare_env,
                    smoke_color=(0.12, 0.08, 0.065),
                    smoke_rim_tint=(0.40, 0.28, 0.20),
                    emit_strength=24.0 * flare_env,
                    noise_scale=4.2,
                    noise_detail=7.0,
                    noise_roughness=0.72,
                    noise_distortion=1.42,
                    noise_w=4.1 + u * 8.0,
                    radial_falloff=1.16,
                    heat_bias=0.82,
                    heat_power=1.72,
                    wisp_min=0.30,
                    wisp_max=0.68,
                    warp_amp=0.50,
                    anisotropy=0.48,
                    cone_taper_y=0.82,
                    stretch_y=1.68,
                    fire_ramp_stops=C.FORGE_FIRE_STOPS,
                    billow_mix=0.28,
                    billow_scale=4.4,
                    advect_offset=(0.0, -1.15 * u, 0.0),
                    heat_soot_carve=0.72,
                )
                frame_mats.append(m_bjet)
                jpos = breach_origin + breach_axis * (0.36 + 0.66 * _ease_out(min(1.0, u / 0.26), 3.0)) + Vector((0.0, 0.0, 0.22))
                frame_objs.append(
                    C.add_box_domain_mesh(
                        sc,
                        f"br_fjet_ob_{fi}",
                        (1.36 * c_grow, 1.94 * c_grow, 0.96),
                        location=_clamp_breach(jpos, limit=0.84),
                        rotation=(0.0, 0.0, -0.48),
                        mat=m_bjet,
                    )
                )

            # 2. Small handful (12) of dark tumbling jagged scorched hull splinters (matte scorched steel, ZERO glint dots!)
            for idx, ch in enumerate(hull_splinters):
                if u < ch["delay"] or u > ch["life"]:
                    continue
                tu = (u - ch["delay"]) / max(ch["life"] - ch["delay"], 1e-4)
                dist = ch["reach"] * _ease_out(tu, ch["drag"])
                pos = _clamp_breach(
                    breach_origin + ch["dir"] * dist + Vector((0.0, 0.0, ch["z0"] + 0.14 * tu)),
                    limit=1.36,
                )
                heat = max(0.0, 1.0 - tu / 0.42) ** 1.7
                rot = (
                    ch["rot0"][0] + ch["spin"][0] * tu,
                    ch["rot0"][1] + ch["spin"][1] * tu,
                    ch["rot0"][2] + ch["spin"][2] * tu,
                )
                shrink = max(0.46, 1.0 - 0.36 * (tu ** 1.7))
                m_ch = C.make_molten_shard_mat(
                    f"br_ch_{fi}_{idx}",
                    base_color=(0.045, 0.042, 0.048),
                    emit_color=(0.95, 0.16, 0.008),
                    emit_strength=1.5 * heat,
                    metallic=0.32,
                    roughness=0.84,
                    edge_glow=0.86,
                )
                frame_mats.append(m_ch)
                ch_rng = random.Random(ch["seed"])
                frame_objs.append(
                    C.add_shard_prism(
                        sc,
                        f"br_chunk_{fi}_{idx}",
                        length=ch["length"] * shrink,
                        width=ch["width"] * shrink,
                        thickness=ch["thick"] * shrink,
                        location=pos,
                        rotation=rot,
                        mat=m_ch,
                        rng=ch_rng,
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
        "hull_splinter_count": len(hull_splinters),
        "sim_seconds": round(sim_seconds, 2),
        "replaces": list(spec["replaces"]),
        "seconds": round(elapsed, 2),
        **meta,
    }
