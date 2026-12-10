"""Sunward Crusade (voidsworn) Pick A death flipbook builder: death_sunward_core.

High-res Mantaflow (res=192, noise upres 2, high vorticity) multi-jet asymmetrical blast cores +
dense billowing backlit dark charcoal soot mantle + real blackbody fire temperature (3800K -> 1400K)
cooling from blazing solar gold-white core into dramatic backlit charcoal smoke plumes.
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

ASSET_KEY = "death_sunward_core"
SEED = 356201

# Per-frame fire emission scale across 16 sampled frames: violent solar detonation -> cooling soot plumes.
FIRE_COOLING_CURVE = (
    16.5, 22.0, 20.5, 17.5,
    14.0, 10.8, 7.8, 5.4,
    3.6, 2.3, 1.4, 0.80,
    0.42, 0.18, 0.06, 0.02,
)
CORE_LIGHT_CURVE = (
    260.0, 360.0, 320.0, 250.0,
    190.0, 140.0, 95.0, 62.0,
    38.0, 22.0, 12.0, 6.0,
    3.0, 1.5, 0.5, 0.0,
)


def _setup_sunward_sources(rnd: random.Random):
    """Build off-center reactor core, staggered magazine pockets, and 12 irregular solar/soot jets."""
    objs = []

    # 1. Main irregular reactor chamber core (off-center to break symmetry).
    core = route.lumpy(0.36, (-0.08, 0.06, 0.0), rnd, subdivisions=3, amount=0.38)
    core.name = "sunward_reactor_core"
    core.scale = (1.18, 0.92, 0.88)
    fs = route.flow(core, "BOTH", density=2.8, speed=0.65, on=4, temperature=3.2, fuel=3.4)
    fs.subframes = 4
    objs.append(core)

    # 2. Three staggered asymmetric magazine-deck pockets (Sunward drumbeat bursts).
    pockets = [
        ((0.40, -0.16, 0.05), 2, 5, 0.24, 3.0),
        ((-0.34, -0.30, -0.04), 3, 6, 0.22, 2.8),
        ((0.12, 0.38, 0.04), 2, 5, 0.21, 2.6),
    ]
    for idx, (loc, f_on, f_off, rad, fuel) in enumerate(pockets):
        pk = route.lumpy(rad, loc, rnd, subdivisions=2, amount=0.40)
        pk.name = f"sunward_pocket_{idx}"
        fm = pk.modifiers.new("gas source", "FLUID")
        fm.fluid_type = "FLOW"
        pfs = fm.flow_settings
        pfs.flow_type = "BOTH"
        pfs.flow_behavior = "INFLOW"
        pfs.density = 2.6
        pfs.temperature = 3.0
        pfs.fuel_amount = fuel
        pfs.surface_distance = 1.5
        pfs.volume_density = 1.0
        pfs.use_initial_velocity = True
        pfs.velocity_normal = 0.95
        pfs.subframes = 4
        pfs.use_inflow = False
        pfs.keyframe_insert("use_inflow", frame=1)
        pfs.keyframe_insert("use_inflow", frame=f_on - 1)
        pfs.use_inflow = True
        pfs.keyframe_insert("use_inflow", frame=f_on)
        pfs.keyframe_insert("use_inflow", frame=f_off)
        pfs.use_inflow = False
        pfs.keyframe_insert("use_inflow", frame=f_off + 1)
        objs.append(pk)

    # 3. Twelve uneven multi-jet blast plumes (interleaved fire+soot and dense charcoal soot).
    base_ang = rnd.uniform(0.0, math.tau)
    for i in range(12):
        # Asymmetric clustering so silhouette has bold dramatic lobes, never a neat flower.
        cluster_bias = 0.34 * math.sin(i * 1.45) + rnd.uniform(-0.32, 0.32)
        th = base_ang + math.tau * i / 12.0 + cluster_bias
        ph = rnd.uniform(-0.34, 0.34)
        ray = (math.cos(th) * math.cos(ph), math.sin(th) * math.cos(ph), math.sin(ph))
        reach = rnd.uniform(0.66, 1.12)
        rad = rnd.uniform(0.14, 0.25)
        travel = rnd.randint(7, 11)
        is_soot_mantle = (i % 3 == 0)
        if is_soot_mantle:
            o = route.thrown(
                rad * 1.12, ray, reach * 1.04, travel + 1, "SMOKE",
                density=3.1, on=min(6, travel - 1), rnd=rnd, drift=0.52,
            )
            o.name = f"sunward_soot_jet_{i:02d}"
        else:
            o = route.thrown(
                rad, ray, reach, travel, "BOTH",
                density=2.5, on=min(5, travel - 1), rnd=rnd,
                temperature=rnd.uniform(2.5, 3.4), fuel=rnd.uniform(2.6, 3.6), drift=0.55,
            )
            o.name = f"sunward_fire_jet_{i:02d}"
        objs.append(o)

    for ob in objs:
        ob.hide_render = True
    return objs


def _build_solar_embers(rnd: random.Random):
    """28 glowing 3D golden-white molten armor flecks ejected through the charcoal smoke."""
    embers = []
    for i in range(28):
        me = common.build_faceted_shard_mesh(
            f"sunward_ember_{i:02d}",
            rnd,
            length=rnd.uniform(0.055, 0.125),
            width=rnd.uniform(0.014, 0.028),
            thickness=rnd.uniform(0.012, 0.022),
        )
        ob = bpy.data.objects.new(f"sunward_ember_{i:02d}", me)
        bpy.context.scene.collection.objects.link(ob)
        mat, col_sock, gain_sock, op_sock = common.make_emissive_spark_material(
            f"sunward_ember_mat_{i:02d}", (1.0, 0.88, 0.56), strength=14.0
        )
        ob.data.materials.append(mat)
        ang = rnd.uniform(0.0, math.tau)
        elev = rnd.uniform(-0.25, 0.35)
        ray = Vector((math.cos(ang) * math.cos(elev), math.sin(ang) * math.cos(elev), math.sin(elev)))
        lat = Vector((-ray.y, ray.x, 0.0)).normalized()
        bend = rnd.choice((-1.0, 1.0)) * rnd.uniform(0.08, 0.24)
        reach = rnd.uniform(0.64, 1.36)
        delay = rnd.uniform(0.0, 0.14)
        life = rnd.uniform(0.45, 0.88)
        spin = rnd.uniform(-4.5, 4.5)
        embers.append((ob, col_sock, gain_sock, op_sock, ray, lat, bend, reach, delay, life, spin))

    def pose(t: float):
        for idx, (ob, col_sock, gain_sock, op_sock, ray, lat, bend, reach, delay, life, spin) in enumerate(embers):
            age = (t - delay) / life
            if age < 0.0 or age > 1.0:
                ob.hide_render = True
                continue
            ob.hide_render = False
            drag = (1.0 - math.exp(-2.6 * age)) / (1.0 - math.exp(-2.6))
            pos = reach * (ray * drag + lat * (bend * drag * drag))
            vel = ray * math.exp(-2.6 * age) + lat * (2.0 * bend * drag * math.exp(-2.6 * age))
            ob.location = pos
            ob.rotation_euler = (0.3 * idx + spin * age, 0.2 * idx, math.atan2(vel.y, vel.x))
            cool = max(0.0, 1.0 - age)
            scale_k = 0.35 + 0.65 * cool
            ob.scale = (scale_k * (0.9 + 0.5 * cool), scale_k, scale_k)
            # Solar white-gold cooling to warm ember orange.
            r = 1.0
            g = 0.24 + 0.72 * (cool ** 0.8)
            b = 0.04 + 0.68 * (cool ** 1.8)
            col_sock.default_value = (r, g, b, 1.0)
            gain_sock.default_value = 3.0 + 18.0 * (cool ** 1.4)
            op_sock.default_value = min(1.0, age * 14.0) * (cool ** 0.6)

    return [e[0] for e in embers], pose


def build_scene_for_inspection(res: int = 192, noise_scale: int = 2, cache_dir: pathlib.Path | None = None):
    """Build the Sunward scene (domain, sources, fields, lights, shader) without baking."""
    spec = ASSETS[ASSET_KEY]
    sc = common.reset_scene(frame_end=spec["sim_frames"])
    common.setup_ortho_camera(sc)
    common.setup_world(sc, color=(0.045, 0.052, 0.072), strength=0.22)
    dom, ds = common.build_mantaflow_domain(
        "dom_sunward_core",
        resolution=res,
        cache_dir=cache_dir or pathlib.Path("cache_sunward"),
        dissolve=16,
        vorticity=0.88,
        noise=noise_scale > 0,
        noise_scale=max(1, noise_scale),
        noise_strength=1.65,
        noise_pos_scale=2.25,
        frame_end=spec["sim_frames"],
        adaptive=True,
    )
    rnd = random.Random(SEED)
    sources = _setup_sunward_sources(rnd)
    turb = common.add_turbulence_field("sunward_turb", (0.0, 0.0, 0.0), strength=2.2, size=0.42, flow=0.55, noise=0.35)
    mat, fire_node = common.build_blackbody_soot_material(
        dom,
        "sunward_blackbody_soot",
        soot_color=(0.048, 0.046, 0.054),
        smoke_scatter_tint=(0.24, 0.26, 0.32),
        soot_density=7.2,
        anisotropy=0.38,
        temp_low=1400.0,
        temp_high=3800.0,
        fire_strength=18.0,
        flame_power=1.50,
        edge_start=1.26,
        edge_end=1.60,
    )
    key = common.add_area_light(sc, "sunward_key", (-3.2, 2.6, 4.8), energy=950.0, size=3.5, color=(1.0, 0.94, 0.84))
    rim = common.add_area_light(sc, "sunward_frost_rim", (3.4, -2.5, 2.0), energy=820.0, size=3.2, color=(0.82, 0.92, 1.0))
    core_pt = common.add_point_light(sc, "sunward_core_bounce", (0.0, 0.0, 0.25), energy=260.0, radius=0.28, color=(1.0, 0.78, 0.42))
    embers, pose_embers = _build_solar_embers(random.Random(SEED + 77))
    return dict(
        scene=sc, domain=dom, domain_settings=ds, sources=sources, fields=[turb],
        material=mat, fire_node=fire_node, lights=[key, rim, core_pt], core_light=core_pt,
        embers=embers, pose_embers=pose_embers,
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
    common.setup_world(sc, color=(0.045, 0.052, 0.072), strength=0.22)

    if phase == "render":
        dom, sim_seconds = gas_cache.load(folder, cache, inputs)
    else:
        if phase == "sim":
            gas_cache.begin(cache)
        dom, ds = common.build_mantaflow_domain(
            "dom_sunward_core",
            resolution=res,
            cache_dir=cache,
            dissolve=16,
            vorticity=0.88,
            noise=noise_scale > 0,
            noise_scale=max(1, noise_scale),
            noise_strength=1.65,
            noise_pos_scale=2.25,
            frame_end=spec["sim_frames"],
            adaptive=True,
        )
        _setup_sunward_sources(random.Random(SEED))
        common.add_turbulence_field("sunward_turb", (0.0, 0.0, 0.0), strength=2.2, size=0.42, flow=0.55, noise=0.35)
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
        "sunward_blackbody_soot",
        soot_color=(0.048, 0.046, 0.054),
        smoke_scatter_tint=(0.24, 0.26, 0.32),
        soot_density=7.2,
        anisotropy=0.38,
        temp_low=1400.0,
        temp_high=3800.0,
        fire_strength=18.0,
        flame_power=1.50,
        edge_start=1.26,
        edge_end=1.60,
    )
    common.add_area_light(sc, "sunward_key", (-3.2, 2.6, 4.8), energy=950.0, size=3.5, color=(1.0, 0.94, 0.84))
    common.add_area_light(sc, "sunward_frost_rim", (3.4, -2.5, 2.0), energy=820.0, size=3.2, color=(0.82, 0.92, 1.0))
    core_pt = common.add_point_light(sc, "sunward_core_bounce", (0.0, 0.0, 0.25), energy=260.0, radius=0.28, color=(1.0, 0.78, 0.42))
    _, pose_embers = _build_solar_embers(random.Random(SEED + 77))

    sample_frames = spec["sample_frames"]
    indices = frame_indices if frame_indices is not None else list(range(len(sample_frames)))
    rt0 = time.monotonic()
    for i in indices:
        fr = sample_frames[i]
        sc.frame_set(fr)
        fire_node.outputs[0].default_value = FIRE_COOLING_CURVE[i]
        core_pt.data.energy = CORE_LIGHT_CURVE[i]
        pose_embers(i / 15.0)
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
