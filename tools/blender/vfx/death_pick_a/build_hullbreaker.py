"""Ashfall Hullbreakers (corsair) Pick A death flipbook builder: death_hullbreaker_core.

Brutal asymmetric diesel-soot and thermite munition cook-off under Cycles AgX:
- High-res Mantaflow (res=192, noise_scale=2, sim_frames=32, vorticity=1.32) completely breaking
  4-way X symmetry with uneven staggered directional ammunition blowout jets, heavy pitch-black
  oily diesel soot billows, and a delayed secondary munition cook-off burst around sim frames 7-10.
- Searing yellow-white / deep rust-orange thermite flash pockets (3900K -> 1250K) cutting sharply
  through thick rolling pitch-black oily diesel soot billows.
- 72 bold glowing molten-slag hull chunks and jagged hot-orange shrapnel streaks cutting cleanly
  outside the dark smoke rim.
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

# Saturated fiery thermite pockets + secondary cook-off surge around f05..f07 framed by dark oily diesel soot.
FIRE_COOLING_CURVE = (
    22.0, 34.0, 30.0, 26.0,
    22.0, 34.0, 28.0, 18.0,
    11.0, 6.4, 3.6, 1.9,
    0.95, 0.42, 0.16, 0.04,
)
CORE_LIGHT_CURVE = (
    340.0, 500.0, 440.0, 350.0,
    290.0, 440.0, 360.0, 230.0,
    135.0, 80.0, 46.0, 26.0,
    14.0, 7.0, 3.0, 1.0,
)


def _delayed_thrown(
    name: str,
    radius: float,
    origin: tuple[float, float, float],
    ray: tuple[float, float, float],
    reach: float,
    f_start: int,
    travel: int,
    on_frames: int,
    rnd: random.Random,
    *,
    kind: str = "BOTH",
    density: float = 3.2,
    temperature: float = 3.6,
    fuel: float = 4.2,
    drift: float = 0.64,
):
    """Staggered directional blast clump launching cleanly at sim frame f_start (e.g. cook-off frames 7..10)."""
    o = route.lumpy(radius, origin, rnd, subdivisions=2, amount=0.42)
    o.name = name
    o.location = origin
    o.keyframe_insert("location", frame=1)
    if f_start > 1:
        o.keyframe_insert("location", frame=f_start)
    for step in range(travel + 1):
        u = step / max(1, travel)
        d = reach * (1.0 - (1.0 - u) ** 2)
        o.location = (origin[0] + d * ray[0], origin[1] + d * ray[1], origin[2] + d * ray[2])
        o.keyframe_insert("location", frame=f_start + step)

    fm = o.modifiers.new("gas source", "FLUID")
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
    fs.velocity_normal = 0.25
    fs.velocity_factor = float(drift)
    fs.subframes = 4

    f_end = f_start + on_frames - 1
    if f_start <= 1:
        fs.use_inflow = True
        fs.keyframe_insert("use_inflow", frame=1)
        fs.keyframe_insert("use_inflow", frame=f_end)
        fs.use_inflow = False
        fs.keyframe_insert("use_inflow", frame=f_end + 1)
    else:
        fs.use_inflow = False
        fs.keyframe_insert("use_inflow", frame=1)
        fs.keyframe_insert("use_inflow", frame=f_start - 1)
        fs.use_inflow = True
        fs.keyframe_insert("use_inflow", frame=f_start)
        fs.keyframe_insert("use_inflow", frame=f_end)
        fs.use_inflow = False
        fs.keyframe_insert("use_inflow", frame=f_end + 1)
    return o


def _setup_hullbreaker_sources(rnd: random.Random):
    """Uneven staggered directional munition jets + delayed secondary cook-off (f7..10) + pitch-black diesel soot."""
    objs = []

    # 1. Primary asymmetric ruptured ammo-bay core off-center.
    bunker_a = route.lumpy(0.28, (0.14, 0.10, 0.02), rnd, subdivisions=3, amount=0.45)
    bunker_a.name = "hullbreaker_ammo_core"
    bunker_a.scale = (1.32, 0.70, 0.82)
    bunker_a.rotation_euler = (0.18, -0.20, 0.82)
    fs_a = route.flow(bunker_a, "BOTH", density=3.2, speed=0.72, on=3, temperature=2.8, fuel=3.2)
    fs_a.subframes = 4
    objs.append(bunker_a)

    # 2. Delayed secondary munition cook-off burst firing around sim frames 7..10!
    bunker_b = route.lumpy(0.24, (-0.26, -0.16, 0.06), rnd, subdivisions=3, amount=0.46)
    bunker_b.name = "hullbreaker_cookoff_bunker"
    bunker_b.scale = (0.92, 1.24, 0.82)
    fm_b = bunker_b.modifiers.new("gas source", "FLUID")
    fm_b.fluid_type = "FLOW"
    fs_b = fm_b.flow_settings
    fs_b.flow_type = "BOTH"
    fs_b.flow_behavior = "INFLOW"
    fs_b.density = 3.0
    fs_b.temperature = 3.2
    fs_b.fuel_amount = 3.8
    fs_b.surface_distance = 1.5
    fs_b.volume_density = 1.0
    fs_b.use_initial_velocity = True
    fs_b.velocity_normal = 0.88
    fs_b.subframes = 4
    fs_b.use_inflow = False
    fs_b.keyframe_insert("use_inflow", frame=1)
    fs_b.keyframe_insert("use_inflow", frame=6)
    fs_b.use_inflow = True
    fs_b.keyframe_insert("use_inflow", frame=7)
    fs_b.keyframe_insert("use_inflow", frame=10)
    fs_b.use_inflow = False
    fs_b.keyframe_insert("use_inflow", frame=11)
    objs.append(bunker_b)

    # 3. Uneven staggered directional blowout jets sized cleanly inside domain feather (ZERO circular cookie-cutter!).
    corridors = [
        (0.80, 0.26, 5, (0.68, 1.04), (0.11, 0.19), (6, 9), 1),
        (3.42, 0.28, 4, (0.56, 0.88), (0.11, 0.18), (6, 10), 2),
        (5.08, 0.24, 3, (0.44, 0.72), (0.10, 0.17), (6, 9), 2),
    ]
    fid = 0
    for c_ang, sd, cnt, (r_lo, r_hi), (rad_lo, rad_hi), (t_lo, t_hi), f_base in corridors:
        for k in range(cnt):
            th = c_ang + rnd.gauss(0.0, sd)
            ph = rnd.uniform(-0.26, 0.26)
            ray = (math.cos(th) * math.cos(ph), math.sin(th) * math.cos(ph), math.sin(ph))
            reach = rnd.uniform(r_lo, r_hi)
            rad = rnd.uniform(rad_lo, rad_hi)
            travel = rnd.randint(t_lo, t_hi)
            f_start = f_base + (k % 2)
            o = _delayed_thrown(
                f"hullbreaker_jet_{fid:02d}",
                rad,
                (0.10, 0.06, 0.0),
                ray,
                reach,
                f_start=f_start,
                travel=travel,
                on_frames=min(4, travel - 1),
                rnd=rnd,
                kind="BOTH",
                density=2.8,
                temperature=rnd.uniform(2.4, 3.2),
                fuel=rnd.uniform(2.6, 3.6),
                drift=0.50,
            )
            objs.append(o)
            fid += 1

    # 4. Two delayed explosive cook-off jets launching at frame 7 from the secondary munition bunker!
    for j_idx, c_ang in enumerate((3.72, 2.24)):
        th = c_ang + rnd.uniform(-0.22, 0.22)
        ray = (math.cos(th), math.sin(th), rnd.uniform(-0.16, 0.20))
        o = _delayed_thrown(
            f"hullbreaker_cookoff_jet_{j_idx:02d}",
            rnd.uniform(0.13, 0.19),
            (-0.26, -0.16, 0.06),
            ray,
            rnd.uniform(0.58, 0.84),
            f_start=7,
            travel=7,
            on_frames=4,
            rnd=rnd,
            kind="BOTH",
            density=2.8,
            temperature=3.2,
            fuel=4.0,
            drift=0.54,
        )
        objs.append(o)

    # 5. Five heavy pitch-black oily diesel soot billows slicing asymmetrically across the thermite fire.
    soot_angles = (1.88, 2.75, 4.42, 5.75, 0.12)
    for idx, sa in enumerate(soot_angles):
        th = sa + rnd.uniform(-0.22, 0.22)
        ph = rnd.uniform(-0.22, 0.22)
        ray = (math.cos(th) * math.cos(ph), math.sin(th) * math.cos(ph), math.sin(ph))
        o = route.thrown(
            rnd.uniform(0.18, 0.26),
            ray,
            rnd.uniform(0.58, 0.94),
            rnd.randint(7, 11),
            "SMOKE",
            density=4.2,
            on=5,
            rnd=rnd,
            drift=0.44,
        )
        o.name = f"hullbreaker_oily_soot_{idx:02d}"
        objs.append(o)

    for ob in objs:
        ob.hide_render = True
    return objs


def _make_molten_slag_material(name: str):
    """Scorched dark iron/rust slag chunk with glowing molten-orange fissures along broken edges."""
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()

    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Base Color"].default_value = (0.045, 0.018, 0.012, 1.0)
    bsdf.inputs["Metallic"].default_value = 0.72
    bsdf.inputs["Roughness"].default_value = 0.48

    geo = nt.nodes.new("ShaderNodeNewGeometry")
    pt = nt.nodes.new("ShaderNodeMapRange")
    pt.clamp = True
    pt.inputs["From Min"].default_value = 0.502
    pt.inputs["From Max"].default_value = 0.61
    pt.inputs["To Min"].default_value = 0.12
    pt.inputs["To Max"].default_value = 1.0
    nt.links.new(geo.outputs["Pointiness"], pt.inputs["Value"])

    em_gain = nt.nodes.new("ShaderNodeValue")
    em_gain.outputs[0].default_value = 18.0

    em_mul = nt.nodes.new("ShaderNodeMath")
    em_mul.operation = "MULTIPLY"
    nt.links.new(pt.outputs["Result"], em_mul.inputs[0])
    nt.links.new(em_gain.outputs[0], em_mul.inputs[1])

    bsdf.inputs["Emission Color"].default_value = (1.0, 0.36, 0.04, 1.0)
    nt.links.new(em_mul.outputs["Value"], bsdf.inputs["Emission Strength"])
    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])
    return mat, em_gain


def _build_thermite_sparks(rnd: random.Random):
    """72 bold glowing molten-slag hull chunks and jagged hot-orange shrapnel streaks outside the soot rim."""
    slag_mat, slag_heat = _make_molten_slag_material("hullbreaker_slag_chunk_mat")
    corridors = (0.80, 0.80, 3.42, 5.08, 2.24)
    sparks = []

    for i in range(72):
        is_streak = (i >= 26)
        if not is_streak:
            me = common.build_faceted_shard_mesh(
                f"hullbreaker_slag_{i:02d}",
                rnd,
                length=rnd.uniform(0.085, 0.175),
                width=rnd.uniform(0.048, 0.095),
                thickness=rnd.uniform(0.028, 0.055),
                asym=0.46,
                bevel_width=0.004,
            )
            ob = bpy.data.objects.new(f"hullbreaker_slag_{i:02d}", me)
            bpy.context.scene.collection.objects.link(ob)
            ob.data.materials.append(slag_mat)
            col_sock = gain_sock = op_sock = None
        else:
            me = common.build_faceted_shard_mesh(
                f"hullbreaker_spark_{i:02d}",
                rnd,
                length=rnd.uniform(0.11, 0.25),
                width=rnd.uniform(0.013, 0.023),
                thickness=rnd.uniform(0.010, 0.018),
                asym=0.40,
            )
            ob = bpy.data.objects.new(f"hullbreaker_spark_{i:02d}", me)
            bpy.context.scene.collection.objects.link(ob)
            mat, col_sock, gain_sock, op_sock = common.make_emissive_spark_material(
                f"hullbreaker_spark_mat_{i:02d}", (1.0, 0.46, 0.08), strength=18.0
            )
            ob.data.materials.append(mat)

        if i < 50:
            ang = corridors[i % len(corridors)] + rnd.gauss(0.0, 0.58)
        else:
            ang = rnd.uniform(0.0, math.tau)
        elev = rnd.uniform(0.08, 0.42)
        ray = Vector((math.cos(ang) * math.cos(elev), math.sin(ang) * math.cos(elev), math.sin(elev)))
        lat = Vector((-ray.y, ray.x, 0.0)).normalized()
        bend = rnd.choice((-1.0, 1.0)) * rnd.uniform(0.12, 0.36)
        reach = rnd.uniform(0.96, 1.48)
        delay = rnd.uniform(0.20, 0.36) if (i % 4 == 0) else rnd.uniform(0.0, 0.18)
        life = rnd.uniform(0.50, 0.94)
        spin = rnd.uniform(-5.5, 5.5)
        sparks.append((ob, is_streak, col_sock, gain_sock, op_sock, ray, lat, bend, reach, delay, life, spin))

    def pose(t: float):
        slag_heat.outputs[0].default_value = max(2.6, 26.0 * ((1.0 - t) ** 1.05))
        for idx, (ob, is_streak, col_sock, gain_sock, op_sock, ray, lat, bend, reach, delay, life, spin) in enumerate(sparks):
            age = (t - delay) / life
            if age < 0.0 or age > 1.0:
                ob.hide_render = True
                continue
            ob.hide_render = False
            drag = (1.0 - math.exp(-2.2 * age)) / (1.0 - math.exp(-2.2))
            pos = reach * (ray * drag + lat * (bend * drag * drag))
            pos.z += 0.24
            vel = ray * math.exp(-2.2 * age) + lat * (2.0 * bend * drag * math.exp(-2.2 * age))
            ob.location = pos
            cool = max(0.0, 1.0 - age)
            if is_streak:
                ob.rotation_euler = (0.15 * math.sin(idx), 0.15 * math.cos(idx), math.atan2(vel.y, vel.x))
                stretch = 0.50 + 0.92 * cool
                rad_s = 0.42 + 0.48 * cool
                ob.scale = (stretch, rad_s, rad_s)
                # Vivid fiery molten thermite orange cooling into deep ember rust-red.
                r = 0.85 + 0.15 * (cool ** 0.35)
                g = 0.10 + 0.60 * (cool ** 1.15)
                b = 0.01 + 0.14 * (cool ** 2.4)
                col_sock.default_value = (r, g, b, 1.0)
                gain_sock.default_value = 6.0 + 22.0 * (cool ** 1.15)
                op_sock.default_value = min(1.0, age * 16.0) * (cool ** 0.48)
            else:
                ob.rotation_euler = (idx * 0.7 + spin * age, idx * 0.4 + spin * 0.7 * age, math.atan2(vel.y, vel.x))
                sc_k = 0.82 + 0.45 * cool
                ob.scale = (sc_k, sc_k, sc_k)

    return [s[0] for s in sparks], pose


def _build_hullbreaker_volume_and_lights(sc, dom):
    mat, fire_node = common.build_blackbody_soot_material(
        dom,
        "hullbreaker_thermite_soot",
        soot_color=(0.052, 0.042, 0.038),
        smoke_scatter_tint=(0.24, 0.13, 0.09),
        soot_density=5.8,
        density_min=0.14,
        anisotropy=0.34,
        temp_low=960.0,
        temp_high=3650.0,
        temp_power=2.80,
        fire_strength=30.0,
        flame_power=2.25,
        heat_min=0.12,
        heat_max=0.92,
        temp_min=1.80,
        temp_max=3.00,
        temp_weight=0.25,
        flame_density_boost=1.2,
        flame_soot_carve=0.68,
        edge_start=1.34,
        edge_end=1.64,
    )
    key = common.add_area_light(sc, "hullbreaker_key", (-3.0, 2.2, 4.4), energy=1450.0, size=3.0, color=(1.0, 0.72, 0.44))
    rim = common.add_area_light(sc, "hullbreaker_rust_rim", (3.2, -2.6, 2.0), energy=1600.0, size=2.8, color=(1.0, 0.42, 0.16))
    fill = common.add_area_light(sc, "hullbreaker_back_fill", (-0.4, 3.0, 2.4), energy=480.0, size=3.6, color=(0.75, 0.45, 0.28))
    core_pt = common.add_point_light(sc, "hullbreaker_core_bounce", (0.10, 0.06, 0.45), energy=360.0, radius=0.28, color=(1.0, 0.42, 0.08))
    for lo in (key, rim, fill, core_pt):
        lo.visible_camera = False
    return mat, fire_node, [key, rim, fill, core_pt], core_pt


def build_scene_for_inspection(res: int = 192, noise_scale: int = 2, cache_dir: pathlib.Path | None = None):
    spec = ASSETS[ASSET_KEY]
    sc = common.reset_scene(frame_end=spec["sim_frames"])
    common.setup_ortho_camera(sc)
    common.setup_world(sc, color=(0.018, 0.012, 0.012), strength=0.14)
    dom, ds = common.build_mantaflow_domain(
        "dom_hullbreaker_core",
        resolution=res,
        cache_dir=cache_dir or pathlib.Path("cache_hullbreaker"),
        dissolve=16,
        vorticity=1.32,
        noise=noise_scale > 0,
        noise_scale=max(1, noise_scale),
        noise_strength=2.05,
        noise_pos_scale=2.70,
        frame_end=spec["sim_frames"],
        adaptive=True,
    )
    sources = _setup_hullbreaker_sources(random.Random(SEED))
    turb = common.add_turbulence_field("hullbreaker_turb", (0.10, -0.06, 0.0), strength=2.8, size=0.36, flow=0.62, noise=0.48)
    vort = common.add_vortex_field("hullbreaker_vortex", (-0.22, 0.24, 0.0), strength=1.7, inflow=0.0)
    mat, fire_node, lights, core_pt = _build_hullbreaker_volume_and_lights(sc, dom)
    sparks, pose_sparks = _build_thermite_sparks(random.Random(SEED + 99))
    return dict(
        scene=sc,
        domain=dom,
        domain_settings=ds,
        sources=sources,
        fields=[turb, vort],
        material=mat,
        fire_node=fire_node,
        lights=lights,
        core_light=core_pt,
        sparks=sparks,
        pose_sparks=pose_sparks,
    )


def run(
    out_dir: pathlib.Path,
    *,
    phase: str = "all",
    tile: int = 512,
    samples: int = 64,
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
    common.setup_world(sc, color=(0.018, 0.012, 0.012), strength=0.14)

    if phase == "render":
        dom, sim_seconds = gas_cache.load(folder, cache, inputs)
    else:
        if phase == "sim":
            gas_cache.begin(cache)
        dom, ds = common.build_mantaflow_domain(
            "dom_hullbreaker_core",
            resolution=res,
            cache_dir=cache,
            dissolve=16,
            vorticity=1.32,
            noise=noise_scale > 0,
            noise_scale=max(1, noise_scale),
            noise_strength=2.05,
            noise_pos_scale=2.70,
            frame_end=spec["sim_frames"],
            adaptive=True,
        )
        _setup_hullbreaker_sources(random.Random(SEED))
        common.add_turbulence_field("hullbreaker_turb", (0.10, -0.06, 0.0), strength=2.8, size=0.36, flow=0.62, noise=0.48)
        common.add_vortex_field("hullbreaker_vortex", (-0.22, 0.24, 0.0), strength=1.7, inflow=0.0)
        print(f"MANTAFLOW_SIM {ASSET_KEY} res={res} noise_scale={noise_scale}", flush=True)
        sim_seconds = common.bake_mantaflow_domain(dom, folder)
        print(f"MANTAFLOW_SIM_DONE {ASSET_KEY} {sim_seconds:.1f}s", flush=True)
        if phase == "sim":
            gas_cache.save(folder, cache, dom, ds, inputs, sim_seconds)
            return dict(
                asset=ASSET_KEY,
                faction_id=spec["faction_id"],
                phase="sim",
                resolution=res,
                noise_scale=noise_scale,
                sim_seconds=round(sim_seconds, 2),
            )

    backend, devices = common.setup_cycles(
        sc,
        tile,
        cpu=cpu,
        samples=samples,
        denoise=spec["use_denoising"],
        max_bounces=8,
        volume_bounces=2,
        seed=SEED,
    )
    _, fire_node, _, core_pt = _build_hullbreaker_volume_and_lights(sc, dom)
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
