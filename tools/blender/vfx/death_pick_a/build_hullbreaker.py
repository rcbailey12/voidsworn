"""Ashfall Hullbreakers (corsair) Pick A death flipbook builder: death_hullbreaker_core.

High-res Mantaflow (res=192, noise upres 2) dirty asymmetric multi-pocket fuel/thermite blast with
violent jagged shock fingers, glowing 3D Cycles ember streaks/sparks, and thick heavy dark oily soot
billows with deep orange-amber-rust blackbody ramp and stark dark soot contrast.
"""
from __future__ import annotations

import math
import pathlib
import random
import time

import bpy
from mathutils import Vector

import common
import gas_cache
import route_common as route
from specs import ASSETS

ASSET_KEY = "death_hullbreaker_core"
SEED = 356202

FIRE_COOLING_CURVE = (
    15.0, 21.0, 19.5, 17.0,
    14.5, 11.8, 9.2, 7.0,
    5.0, 3.5, 2.3, 1.4,
    0.80, 0.42, 0.18, 0.06,
)
CORE_LIGHT_CURVE = (
    240.0, 340.0, 310.0, 260.0,
    205.0, 155.0, 112.0, 78.0,
    50.0, 32.0, 18.0, 10.0,
    5.0, 2.5, 1.0, 0.2,
)


def _setup_hullbreaker_sources(rnd: random.Random):
    """Build lopsided dirty fuel bunkers, violent jagged shock fingers, and thick oily soot jets."""
    objs = []

    # 1. Four skewed off-axis dirty thermite/fuel bunkers firing asymmetrically (never a smooth ball).
    bunkers = [
        ((-0.20, 0.14, 0.02), (1.35, 0.72, 0.90), 1, 4, 0.32, 3.6),
        ((0.36, -0.22, -0.04), (0.80, 1.28, 0.85), 2, 5, 0.28, 3.4),
        ((-0.44, -0.26, 0.05), (1.15, 0.75, 0.82), 3, 6, 0.25, 3.1),
        ((0.22, 0.36, -0.03), (0.76, 1.18, 0.88), 2, 5, 0.22, 2.9),
    ]
    for idx, (loc, sc3, f_on, f_off, rad, fuel) in enumerate(bunkers):
        bk = route.lumpy(rad, loc, rnd, subdivisions=3, amount=0.44)
        bk.name = f"hullbreaker_bunker_{idx}"
        bk.scale = sc3
        bk.rotation_euler = (rnd.uniform(-0.4, 0.4), rnd.uniform(-0.4, 0.4), rnd.uniform(0.0, math.tau))
        fm = bk.modifiers.new("gas source", "FLUID")
        fm.fluid_type = "FLOW"
        fs = fm.flow_settings
        fs.flow_type = "BOTH"
        fs.flow_behavior = "INFLOW"
        fs.density = 3.2
        fs.temperature = 2.7
        fs.fuel_amount = fuel
        fs.surface_distance = 1.5
        fs.volume_density = 1.0
        fs.use_initial_velocity = True
        fs.velocity_normal = 1.15
        fs.subframes = 4
        if f_on == 1:
            fs.use_inflow = True
            fs.keyframe_insert("use_inflow", frame=1)
            fs.keyframe_insert("use_inflow", frame=f_off)
            fs.use_inflow = False
            fs.keyframe_insert("use_inflow", frame=f_off + 1)
        else:
            fs.use_inflow = False
            fs.keyframe_insert("use_inflow", frame=1)
            fs.keyframe_insert("use_inflow", frame=f_on - 1)
            fs.use_inflow = True
            fs.keyframe_insert("use_inflow", frame=f_on)
            fs.keyframe_insert("use_inflow", frame=f_off)
            fs.use_inflow = False
            fs.keyframe_insert("use_inflow", frame=f_off + 1)
        objs.append(bk)

    # 2. Fourteen violent directional shock fingers grouped into 3 jagged blowout corridors.
    lobe_centers = (0.35, 2.55, 4.45)
    for i in range(14):
        lobe = lobe_centers[i % len(lobe_centers)]
        th = lobe + rnd.gauss(0.0, 0.46)
        ph = rnd.uniform(-0.32, 0.32)
        ray = (math.cos(th) * math.cos(ph), math.sin(th) * math.cos(ph), math.sin(ph))
        reach = rnd.uniform(0.68, 1.18)
        rad = rnd.uniform(0.11, 0.22)
        travel = rnd.randint(6, 11)
        o = route.thrown(
            rad, ray, reach, travel, "BOTH",
            density=3.0, on=min(5, travel - 1), rnd=rnd,
            temperature=rnd.uniform(2.2, 3.0), fuel=rnd.uniform(2.8, 3.8), drift=0.62,
        )
        o.name = f"hullbreaker_finger_{i:02d}"
        objs.append(o)

    # 3. Five heavy dark oily soot-only billows slicing through the thermite fire.
    for i in range(5):
        th = rnd.uniform(0.0, math.tau)
        ph = rnd.uniform(-0.26, 0.26)
        ray = (math.cos(th) * math.cos(ph), math.sin(th) * math.cos(ph), math.sin(ph))
        reach = rnd.uniform(0.64, 1.12)
        rad = rnd.uniform(0.20, 0.30)
        travel = rnd.randint(8, 12)
        o = route.thrown(
            rad, ray, reach, travel, "SMOKE",
            density=4.0, on=min(7, travel - 1), rnd=rnd, drift=0.48,
        )
        o.name = f"hullbreaker_oily_soot_{i:02d}"
        objs.append(o)

    for ob in objs:
        ob.hide_render = True
    return objs


def _build_thermite_sparks(rnd: random.Random):
    """65 sculpted 3D glowing thermite ember streaks & molten slag chunks rendered inside Cycles."""
    sparks = []
    for i in range(65):
        is_streak = (i % 3 != 0)
        me = common.build_faceted_shard_mesh(
            f"hullbreaker_spark_{i:02d}",
            rnd,
            length=rnd.uniform(0.12, 0.26) if is_streak else rnd.uniform(0.045, 0.095),
            width=rnd.uniform(0.014, 0.026) if is_streak else rnd.uniform(0.028, 0.052),
            thickness=rnd.uniform(0.012, 0.022),
            asym=0.40,
        )
        ob = bpy.data.objects.new(f"hullbreaker_spark_{i:02d}", me)
        bpy.context.scene.collection.objects.link(ob)
        mat, col_sock, gain_sock, op_sock = common.make_emissive_spark_material(
            f"hullbreaker_spark_mat_{i:02d}", (1.0, 0.52, 0.12), strength=16.0
        )
        ob.data.materials.append(mat)
        # Cluster along asymmetric explosion vents rather than uniform rays.
        lobe = (0.35, 2.55, 4.45)[i % 3]
        ang = lobe + rnd.gauss(0.0, 0.65)
        elev = rnd.uniform(-0.28, 0.34)
        ray = Vector((math.cos(ang) * math.cos(elev), math.sin(ang) * math.cos(elev), math.sin(elev)))
        lat = Vector((-ray.y, ray.x, 0.0)).normalized()
        bend = rnd.choice((-1.0, 1.0)) * rnd.uniform(0.10, 0.34)
        reach = rnd.uniform(0.62, 1.40)
        delay = rnd.uniform(0.0, 0.16)
        life = rnd.uniform(0.45, 0.96)
        spin = rnd.uniform(-5.0, 5.0)
        sparks.append((ob, col_sock, gain_sock, op_sock, ray, lat, bend, reach, delay, life, spin, is_streak))

    def pose(t: float):
        for idx, (ob, col_sock, gain_sock, op_sock, ray, lat, bend, reach, delay, life, spin, is_streak) in enumerate(sparks):
            age = (t - delay) / life
            if age < 0.0 or age > 1.0:
                ob.hide_render = True
                continue
            ob.hide_render = False
            drag = (1.0 - math.exp(-2.3 * age)) / (1.0 - math.exp(-2.3))
            pos = reach * (ray * drag + lat * (bend * drag * drag))
            vel = ray * math.exp(-2.3 * age) + lat * (2.0 * bend * drag * math.exp(-2.3 * age))
            ob.location = pos
            if is_streak:
                ob.rotation_euler = (0.15 * math.sin(idx), 0.15 * math.cos(idx), math.atan2(vel.y, vel.x))
            else:
                ob.rotation_euler = (idx * 0.7 + spin * age, idx * 0.4 + spin * 0.7 * age, math.atan2(vel.y, vel.x))
            cool = max(0.0, 1.0 - age)
            stretch = (0.45 + 0.95 * cool) if is_streak else (0.55 + 0.45 * cool)
            rad_s = 0.40 + 0.60 * cool
            ob.scale = (stretch, rad_s, rad_s)
            # Deep thermite yellow-orange cooling into glowing rust red.
            r = 0.65 + 0.35 * (cool ** 0.4)
            g = 0.08 + 0.68 * (cool ** 1.25)
            b = 0.01 + 0.28 * (cool ** 2.6)
            col_sock.default_value = (r, g, b, 1.0)
            gain_sock.default_value = 2.8 + 18.0 * (cool ** 1.2)
            op_sock.default_value = min(1.0, age * 16.0) * (cool ** 0.55)

    return [s[0] for s in sparks], pose


def build_scene_for_inspection(res: int = 192, noise_scale: int = 2, cache_dir: pathlib.Path | None = None):
    spec = ASSETS[ASSET_KEY]
    sc = common.reset_scene(frame_end=spec["sim_frames"])
    common.setup_ortho_camera(sc)
    common.setup_world(sc, color=(0.04, 0.028, 0.025), strength=0.18)
    dom, ds = common.build_mantaflow_domain(
        "dom_hullbreaker_core",
        resolution=res,
        cache_dir=cache_dir or pathlib.Path("cache_hullbreaker"),
        dissolve=20,
        vorticity=1.05,
        noise=noise_scale > 0,
        noise_scale=max(1, noise_scale),
        noise_strength=1.90,
        noise_pos_scale=2.60,
        frame_end=spec["sim_frames"],
        adaptive=True,
    )
    sources = _setup_hullbreaker_sources(random.Random(SEED))
    turb = common.add_turbulence_field("hullbreaker_turb", (0.0, 0.0, 0.0), strength=3.0, size=0.36, flow=0.60, noise=0.45)
    vort = common.add_vortex_field("hullbreaker_vortex", (0.15, -0.10, 0.0), strength=1.4, inflow=0.0)
    mat, fire_node = common.build_blackbody_soot_material(
        dom,
        "hullbreaker_thermite_soot",
        soot_color=(0.024, 0.019, 0.017),
        smoke_scatter_tint=(0.18, 0.11, 0.085),
        soot_density=8.6,
        anisotropy=0.26,
        temp_low=1150.0,
        temp_high=3100.0,
        fire_strength=16.0,
        flame_power=1.65,
        edge_start=1.26,
        edge_end=1.60,
    )
    key = common.add_area_light(sc, "hullbreaker_key", (-3.0, 2.2, 4.4), energy=850.0, size=3.4, color=(1.0, 0.72, 0.45))
    rim = common.add_area_light(sc, "hullbreaker_rust_rim", (3.2, -2.8, 1.8), energy=720.0, size=3.0, color=(1.0, 0.42, 0.16))
    core_pt = common.add_point_light(sc, "hullbreaker_core_bounce", (0.08, -0.05, 0.22), energy=240.0, radius=0.26, color=(1.0, 0.44, 0.10))
    sparks, pose_sparks = _build_thermite_sparks(random.Random(SEED + 99))
    return dict(
        scene=sc, domain=dom, domain_settings=ds, sources=sources, fields=[turb, vort],
        material=mat, fire_node=fire_node, lights=[key, rim, core_pt], core_light=core_pt,
        sparks=sparks, pose_sparks=pose_sparks,
    )


def run(
    out_dir: pathlib.Path,
    *,
    phase: str = "all",
    tile: int = 512,
    samples: int = 48,
    resolution: int = 0,
    cpu: bool = False,
    frame_indices: list[int] | None = None,
) -> dict:
    spec = ASSETS[ASSET_KEY]
    res = int(resolution) if resolution > 0 else spec["mantaflow_res"]
    noise_scale = spec["noise_scale"] if res >= 48 else 0
    folder = out_dir / ASSET_KEY
    cache = folder / "cache"
    folder.mkdir(parents=True, exist_ok=True)

    inputs = gas_cache.fingerprint(
        dict(asset=ASSET_KEY, resolution=res, noise_scale=noise_scale, seed=SEED),
        [__file__, common.__file__, gas_cache.__file__, route.__file__],
    )

    t0 = time.monotonic()
    sc = common.reset_scene(frame_end=spec["sim_frames"])
    common.setup_ortho_camera(sc)
    common.setup_world(sc, color=(0.04, 0.028, 0.025), strength=0.18)

    if phase == "render":
        dom, sim_seconds = gas_cache.load(folder, cache, inputs)
    else:
        if phase == "sim":
            gas_cache.begin(cache)
        dom, ds = common.build_mantaflow_domain(
            "dom_hullbreaker_core",
            resolution=res,
            cache_dir=cache,
            dissolve=20,
            vorticity=1.05,
            noise=noise_scale > 0,
            noise_scale=max(1, noise_scale),
            noise_strength=1.90,
            noise_pos_scale=2.60,
            frame_end=spec["sim_frames"],
            adaptive=True,
        )
        _setup_hullbreaker_sources(random.Random(SEED))
        common.add_turbulence_field("hullbreaker_turb", (0.0, 0.0, 0.0), strength=3.0, size=0.36, flow=0.60, noise=0.45)
        common.add_vortex_field("hullbreaker_vortex", (0.15, -0.10, 0.0), strength=1.4, inflow=0.0)
        print(f"MANTAFLOW_SIM {ASSET_KEY} res={res} noise_scale={noise_scale}", flush=True)
        sim_seconds = common.bake_mantaflow_domain(dom, folder)
        print(f"MANTAFLOW_SIM_DONE {ASSET_KEY} {sim_seconds:.1f}s", flush=True)
        if phase == "sim":
            gas_cache.save(folder, cache, dom, ds, inputs, sim_seconds)
            return dict(
                asset=ASSET_KEY, faction_id=spec["faction_id"], phase="sim",
                resolution=res, noise_scale=noise_scale, sim_seconds=round(sim_seconds, 2),
            )

    backend, devices = common.setup_cycles(
        sc, tile, cpu=cpu, samples=samples, denoise=spec["use_denoising"],
        max_bounces=8, volume_bounces=2, seed=SEED,
    )
    _, fire_node = common.build_blackbody_soot_material(
        dom,
        "hullbreaker_thermite_soot",
        soot_color=(0.024, 0.019, 0.017),
        smoke_scatter_tint=(0.18, 0.11, 0.085),
        soot_density=8.6,
        anisotropy=0.26,
        temp_low=1150.0,
        temp_high=3100.0,
        fire_strength=16.0,
        flame_power=1.65,
        edge_start=1.26,
        edge_end=1.60,
    )
    common.add_area_light(sc, "hullbreaker_key", (-3.0, 2.2, 4.4), energy=850.0, size=3.4, color=(1.0, 0.72, 0.45))
    common.add_area_light(sc, "hullbreaker_rust_rim", (3.2, -2.8, 1.8), energy=720.0, size=3.0, color=(1.0, 0.42, 0.16))
    core_pt = common.add_point_light(sc, "hullbreaker_core_bounce", (0.08, -0.05, 0.22), energy=240.0, radius=0.26, color=(1.0, 0.44, 0.10))
    _, pose_sparks = _build_thermite_sparks(random.Random(SEED + 99))

    sample_frames = spec["sample_frames"]
    indices = frame_indices if frame_indices is not None else list(range(len(sample_frames)))
    rt0 = time.monotonic()
    for i in indices:
        fr = sample_frames[i]
        sc.frame_set(fr)
        fire_node.outputs[0].default_value = FIRE_COOLING_CURVE[i]
        core_pt.data.energy = CORE_LIGHT_CURVE[i]
        pose_sparks(i / 15.0)
        sc.render.filepath = str(folder / f"lit_{i:02d}.png")
        bpy.ops.render.render(write_still=True)
    render_seconds = time.monotonic() - rt0

    mode = "cpu-selftest" if cpu else f"{backend.lower()}-full"
    print(f"BAKE_DONE {ASSET_KEY} mode={mode} backend={backend} tile={tile} render={render_seconds:.1f}s", flush=True)
    return dict(
        asset=ASSET_KEY,
        faction_id=spec["faction_id"],
        faction_name=spec["faction_name"],
        mode=mode,
        status="selftest_cpu" if cpu else "baked_gpu",
        backend=backend,
        device=devices,
        resolution=res,
        noise_scale=noise_scale,
        tile=tile,
        samples=samples,
        frames=len(indices),
        sim_seconds=round(sim_seconds, 2),
        render_seconds=round(render_seconds, 2),
        total_seconds=round(time.monotonic() - t0, 2),
        channels=list(spec["channels"]),
    )
