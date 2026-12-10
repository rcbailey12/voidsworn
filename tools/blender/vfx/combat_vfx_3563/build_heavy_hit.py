"""Mantaflow + Cycles builder for heavy_hit_breach_plume (Issue 3563 Stage 1).

5. heavy_hit_breach_plume:
   Mantaflow res=160 + noise upres 2 heavy armor-penetration blowout (sim -> render split via
   tools/blender/vfx/gas_cache.py, CWD isolated in TEMP): asymmetric molten hull-breach fireball
   jet, heavy oily dark soot billowing plume, and 55 3D slag sparks.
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


def _ease_out(u, k=3.2):
    return (1.0 - math.exp(-k * u)) / (1.0 - math.exp(-k))


def _lerp_rgb(c0, c1, t):
    k = max(0.0, min(1.0, float(t)))
    return (
        c0[0] * (1.0 - k) + c1[0] * k,
        c0[1] * (1.0 - k) + c1[1] * k,
        c0[2] * (1.0 - k) + c1[2] * k,
    )


def _clamp_breach(vec, limit=1.42):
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
    fs.surface_distance = 1.45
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
            "resolution": sim_res,
            "use_noise": use_noise,
            "noise_scale": noise_scale,
            "sim_frames": sim_frames,
            "seed": spec["seed"],
        },
        [__file__, C.__file__, gas_cache.__file__],
    )

    breach_origin = Vector((-0.34, -0.68, 0.0))
    breach_axis = Vector((0.44, 0.90, 0.0)).normalized()
    breach_side = Vector((-breach_axis.y, breach_axis.x, 0.0))

    started = time.monotonic()
    sim_seconds = 0.0

    if phase in ("sim", "all"):
        bpy.ops.wm.read_factory_settings(use_empty=True)
        sc = bpy.context.scene
        sc.frame_start = 1
        sc.frame_end = sim_frames
        sc.render.fps = 30
        sc.gravity = (0.0, 0.0, 0.0)

        if phase == "sim":
            gas_cache.begin(cache)
        else:
            cache.mkdir(parents=True, exist_ok=True)

        bpy.ops.mesh.primitive_cube_add(size=C.DOMAIN, location=(0.0, 0.0, 0.0))
        dom = bpy.context.object
        dom.name = "breach_mantaflow_domain"
        mod = dom.modifiers.new("Mantaflow", "FLUID")
        mod.fluid_type = "DOMAIN"
        ds = mod.domain_settings
        ds.domain_type = "GAS"
        ds.resolution_max = sim_res
        ds.use_adaptive_domain = False
        ds.alpha = 0.0
        ds.beta = 0.0
        ds.vorticity = 0.48
        ds.gravity = (0.0, 0.0, 0.0)
        ds.use_dissolve_smoke = True
        ds.dissolve_speed = 24
        ds.use_dissolve_smoke_log = True
        for side in ("front", "back", "right", "left", "top", "bottom"):
            setattr(ds, "use_collision_border_" + side, False)
        ds.use_noise = use_noise
        if use_noise:
            ds.noise_scale = noise_scale
            ds.noise_strength = 1.55
            ds.noise_pos_scale = 2.2
            ds.noise_time_anim = 0.24
        ds.cache_type = "ALL"
        ds.cache_directory = str(cache)
        ds.cache_frame_start = 1
        ds.cache_frame_end = sim_frames

        rng = random.Random(spec["seed"])

        subf = 1 if sim_res <= 32 else 3
        # Molten breach mouth core (high fuel + temperature)
        core = _lumpy_flow_ico("breach_core_fire", 0.34, tuple(breach_origin), rng)
        _attach_flow(
            core,
            "BOTH",
            density=2.6,
            on_start=1,
            on_end=9,
            temperature=2.4,
            fuel=2.4,
            velocity_coord=tuple(breach_axis * 2.8),
            drift=0.45,
            subframes=subf,
        )

        # 12 asymmetric blowout clumps: main molten breach jet + billowing oily dark soot lobes
        for k in range(12):
            if k < 7:
                # Primary asymmetric breach jet cone
                ang_off = rng.gauss(0.0, 0.44)
                reach = rng.uniform(1.05, 1.92)
            else:
                # Secondary armor-plate pressure vent billows fanning wider
                ang_off = rng.choice((-1.0, 1.0)) * rng.uniform(0.75, 1.45)
                reach = rng.uniform(0.75, 1.32)
            ray = (breach_axis * math.cos(ang_off) + breach_side * math.sin(ang_off)).normalized()
            z_dir = rng.uniform(-0.22, 0.22)
            travel = 11 + (k % 4) * 3
            clump = _lumpy_flow_ico(f"breach_clump_{k}", rng.uniform(0.19, 0.30), tuple(breach_origin), rng)
            for f in range(1, travel + 1):
                tu = (f - 1) / max(1.0, float(travel - 1))
                d = reach * _ease_out(tu, 2.5)
                p = _clamp_breach(breach_origin + ray * d + Vector((0.0, 0.0, z_dir * d)), limit=1.22)
                clump.location = (p.x, p.y, p.z)
                clump.keyframe_insert("location", frame=f)
            if k < 5:
                _attach_flow(clump, "BOTH", density=2.5, on_start=1, on_end=6, temperature=2.1, fuel=1.9, velocity_coord=tuple(ray * 1.6), drift=0.55, subframes=subf)
            else:
                _attach_flow(clump, "SMOKE", density=2.8, on_start=1, on_end=min(10, travel - 1), velocity_coord=tuple(ray * 1.2), drift=0.60, subframes=subf)

        bpy.context.view_layer.objects.active = dom
        bpy.ops.object.select_all(action="DESELECT")
        dom.select_set(True)
        print(f"MANTAFLOW_BAKE {asset_id} res={sim_res} noise={use_noise} scale={noise_scale}", flush=True)
        sim_t0 = time.monotonic()
        with C.isolated_temp_cwd(prefix="manta_breach_3563_"):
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

    # Render phase: load Mantaflow cache + render with 55 3D slag sparks
    sc, backend, device_names = C.setup_scene(
        tile=tile,
        samples=samples,
        allow_cpu_selftest=allow_cpu_selftest,
        frame_end=sim_frames,
        ambient_tint=(0.06, 0.06, 0.10),
        ambient_strength=0.18,
        volume_bounces=2,
        transparent_bounces=14,
    )
    dom, cached_sim_s = gas_cache.load(folder, cache, inputs)
    sim_seconds = cached_sim_s

    C.add_area_light(sc, "breach_key", (-3.4, -2.0, 5.0), (0.0, 0.0, 0.0), energy=920.0, size=3.4, color=(1.0, 0.84, 0.65))
    C.add_area_light(sc, "breach_rim", (3.2, 2.4, 4.4), (0.0, 0.0, 0.0), energy=480.0, size=3.2, color=(0.64, 0.76, 1.0))

    dom_mat = C.make_mantaflow_domain_mat(
        "breach_soot_fire_mat",
        smoke_color=(0.13, 0.12, 0.15),
        density_mult=6.2,
        fire_strength=10.5,
        fire_stops=(
            (0.00, (0.48, 0.05, 0.01)),
            (0.30, (0.98, 0.24, 0.02)),
            (0.65, (1.00, 0.72, 0.18)),
            (1.00, (1.00, 0.96, 0.86)),
        ),
        feather_min=1.18,
        feather_max=1.44,
        smoke_glow=0.06,
    )
    dom.data.materials.clear()
    dom.data.materials.append(dom_mat)

    # 55 3D slag sparks: 35 glowing curved molten arcs + 20 tumbling 3D hot slag chunks
    rng = random.Random(spec["seed"] + 400)
    slag_arcs = []
    for idx in range(35):
        ang_off = max(-1.35, min(1.35, rng.gauss(0.0, 0.64)))
        direction = (breach_axis * math.cos(ang_off) + breach_side * math.sin(ang_off)).normalized()
        slag_arcs.append({
            "dir": direction,
            "reach": rng.uniform(1.05, 2.26),
            "drag": rng.uniform(2.0, 3.8),
            "bend": rng.choice((-1.0, 1.0)) * rng.uniform(0.45, 1.35),
            "tail_frac": rng.uniform(0.20, 0.36),
            "bevel": rng.uniform(0.015, 0.028),
            "life": rng.uniform(0.50, 0.98),
            "z0": rng.uniform(-0.14, 0.26),
            "seed": spec["seed"] + 500 + idx,
        })

    slag_chunks = []
    for idx in range(20):
        ang_off = max(-1.25, min(1.25, rng.gauss(0.0, 0.56)))
        direction = (breach_axis * math.cos(ang_off) + breach_side * math.sin(ang_off)).normalized()
        slag_chunks.append({
            "dir": direction,
            "reach": rng.uniform(0.90, 2.05),
            "drag": rng.uniform(1.9, 3.3),
            "length": rng.uniform(0.10, 0.22),
            "width": rng.uniform(0.05, 0.10),
            "thick": rng.uniform(0.04, 0.08),
            "rot0": (rng.uniform(0, math.tau), rng.uniform(0, math.tau), rng.uniform(0, math.tau)),
            "spin": (rng.uniform(-6.5, 6.5), rng.uniform(-6.5, 6.5), rng.uniform(-7.5, 7.5)),
            "life": rng.uniform(0.68, 1.0),
            "z0": rng.uniform(-0.14, 0.28),
            "seed": spec["seed"] + 700 + idx,
        })

    for fi in range(FRAMES):
        u = fi / float(FRAMES - 1)
        sim_frame = 2 + fi * 2
        frame_objs = []
        frame_mats = []

        # Molten breach fireball punch flare (frames 0..8)
        flare_env = max(0.0, 1.0 - u / 0.58) ** 1.25
        if flare_env > 0.02:
            m_fl = C.make_radial_glow_disc_mat(
                f"br_flare_{fi}",
                stops=((0.0, 0.0), (0.30, 0.38), (0.68, 0.88), (0.90, 1.0), (1.0, 1.0)),
                color_inner=(1.0, 0.98, 0.86),
                color_outer=(1.0, 0.32, 0.03),
                strength=11.5 * flare_env,
                noise_amp=0.42,
                noise_scale=4.0,
                noise_w=u * 3.5,
                alpha_gain=1.25 * flare_env,
            )
            frame_mats.append(m_fl)
            flare_pos = breach_origin + breach_axis * (0.28 * _ease_out(u, 2.5)) + Vector((0.0, 0.0, 0.38))
            frame_objs.append(
                C.add_uv_disc(
                    sc,
                    f"br_flare_ob_{fi}",
                    radius_x=0.48 + 0.36 * flare_env,
                    radius_y=0.62 + 0.42 * flare_env,
                    location=flare_pos,
                    rotation=(0.0, 0.0, -0.45),
                    segs=42,
                    mat=m_fl,
                )
            )

        # 35 curved slag spark arcs
        for idx, sk in enumerate(slag_arcs):
            if u > sk["life"]:
                continue
            tu = u / sk["life"]
            sk_rng = random.Random(sk["seed"])
            full_pts = C.bent_spark_path(
                breach_origin + Vector((0.0, 0.0, sk["z0"] + 0.24)),
                sk["dir"],
                sk["reach"],
                sk["bend"],
                steps=10,
                z_arc=0.14,
                rng=sk_rng,
            )
            head_s = max(0.08, _ease_out(tu, sk["drag"]))
            tail_s = max(0.0, head_s - sk["tail_frac"] * (1.0 - 0.45 * tu))
            sub_pts = []
            for k in range(6):
                s = tail_s + (head_s - tail_s) * (k / 5.0)
                f_idx = s * (len(full_pts) - 1)
                i0 = int(min(len(full_pts) - 2, math.floor(f_idx)))
                frac = f_idx - i0
                pt = full_pts[i0].lerp(full_pts[i0 + 1], frac)
                sub_pts.append(_clamp_breach(pt, limit=1.42))
            heat = max(0.06, max(0.0, 1.0 - tu) ** 1.1)
            col = _lerp_rgb((1.0, 0.96, 0.80), (1.0, 0.26, 0.02), min(1.0, tu * 1.35))
            m_sk = C.make_emissive_tube_mat(
                f"br_sk_{fi}_{idx}",
                color=col,
                strength=9.5 * heat,
                alpha=min(1.0, 1.3 * heat),
                edge_power=1.45,
            )
            frame_mats.append(m_sk)
            radii = [0.22 + 0.78 * (k / 5.0) for k in range(6)]
            frame_objs.append(
                C.add_curve_object(sc, f"br_arc_{fi}_{idx}", sub_pts, bevel=sk["bevel"] * (0.65 + 0.5 * heat), mat=m_sk, radii=radii)
            )

        # 20 tumbling 3D molten slag chunks
        for idx, ch in enumerate(slag_chunks):
            if u > ch["life"]:
                continue
            tu = u / ch["life"]
            dist = ch["reach"] * _ease_out(tu, ch["drag"])
            pos = _clamp_breach(breach_origin + ch["dir"] * dist + Vector((0.0, 0.0, ch["z0"])), limit=1.40)
            heat = max(0.04, max(0.0, 1.0 - tu) ** 1.2)
            rot = (
                ch["rot0"][0] + ch["spin"][0] * tu,
                ch["rot0"][1] + ch["spin"][1] * tu,
                ch["rot0"][2] + ch["spin"][2] * tu,
            )
            shrink = max(0.38, 1.0 - 0.45 * (tu ** 1.6))
            m_ch = C.make_molten_shard_mat(
                f"br_ch_{fi}_{idx}",
                base_color=(0.18, 0.16, 0.16),
                emit_color=_lerp_rgb((1.0, 0.92, 0.65), (0.95, 0.20, 0.02), min(1.0, tu * 1.3)),
                emit_strength=7.5 * heat + 0.20,
                metallic=0.75,
                roughness=0.45,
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
        "slag_spark_count": len(slag_arcs) + len(slag_chunks),
        "sim_seconds": round(sim_seconds, 2),
        "replaces": list(spec["replaces"]),
        "seconds": round(elapsed, 2),
    }
