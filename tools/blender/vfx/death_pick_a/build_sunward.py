"""Sunward Crusade (voidsworn) Pick A death flipbook builder: death_sunward_core.

Violent asymmetric solar-foundry reactor detonation under Cycles AgX:
- High-res Mantaflow (res=192, noise_scale=2, sim_frames=32, vorticity=1.22) with 1 dominant
  off-axis main breach jet + 2 unequal oblique secondary rupture jets + staggered magazine pockets
  + strong curl turbulence and off-center vortex shear (ZERO 5-petal radial flower symmetry!).
- Tight blackbody temperature ramp (5200K white-gold incandescent core -> molten amber/forge-orange
  flame tongues) wrapped inside dense backlit dark charcoal soot (NO washed sandy-tan outer haze!).
- 56 bold molten-gold/orange 3D spark streaks and jagged heated armor shrapnel fragments blasting
  outward ahead of the rolling charcoal soot billows.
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

# Per-frame fire emission scale tuned for nonlinear blackbody AgX sweet spot:
# scorching white-gold pinpoint heart -> vivid molten forge-orange tongues -> backlit dark charcoal soot.
FIRE_COOLING_CURVE = (
    14.0, 21.0, 20.0, 18.5,
    16.5, 14.5, 12.0, 9.5,
    7.0, 4.6, 2.8, 1.5,
    0.72, 0.30, 0.11, 0.03,
)
CORE_LIGHT_CURVE = (
    380.0, 560.0, 500.0, 400.0,
    310.0, 230.0, 165.0, 110.0,
    68.0, 42.0, 26.0, 15.0,
    8.0, 4.0, 2.0, 0.8,
)


def _setup_sunward_sources(rnd: random.Random):
    """Build strongly asymmetric off-axis solar reactor breach jets, magazine pockets, and soot vents."""
    objs = []

    # 1. Off-center ruptured reactor core tilted along the dominant breach axis.
    core = route.lumpy(0.30, (-0.12, 0.08, 0.0), rnd, subdivisions=3, amount=0.42)
    core.name = "sunward_reactor_core"
    core.scale = (1.30, 0.78, 0.84)
    core.rotation_euler = (0.12, -0.18, 0.44)
    fs = route.flow(core, "BOTH", density=2.8, speed=0.55, on=3, temperature=2.8, fuel=3.2)
    fs.subframes = 4
    objs.append(core)

    # 2. Two staggered off-axis magazine-deck cook-off pockets (Sunward drumbeat).
    pockets = [
        ((0.30, 0.14, 0.05), 2, 4, 0.20, 2.9),
        ((-0.28, -0.22, -0.04), 4, 6, 0.19, 2.6),
    ]
    for idx, (loc, f_on, f_off, rad, fuel) in enumerate(pockets):
        pk = route.lumpy(rad, loc, rnd, subdivisions=2, amount=0.44)
        pk.name = f"sunward_pocket_{idx}"
        fm = pk.modifiers.new("gas source", "FLUID")
        fm.fluid_type = "FLOW"
        pfs = fm.flow_settings
        pfs.flow_type = "BOTH"
        pfs.flow_behavior = "INFLOW"
        pfs.density = 2.6
        pfs.temperature = 2.8
        pfs.fuel_amount = fuel
        pfs.surface_distance = 1.5
        pfs.volume_density = 1.0
        pfs.use_initial_velocity = True
        pfs.velocity_normal = 0.78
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

    # 3. Asymmetric breach corridors sized so ragged billowing lobes stay well inside the domain feather (ZERO circular clip!).
    corridor_specs = [
        # (center_angle, spread_sd, count, reach_range, rad_range, travel_range, kind)
        (0.38, 0.22, 4, (0.76, 1.08), (0.12, 0.20), (6, 10), "BOTH"),   # dominant ENE reactor blowout spear
        (2.18, 0.26, 3, (0.60, 0.90), (0.11, 0.18), (6, 9), "BOTH"),    # oblique NW rupture plume
        (4.58, 0.26, 3, (0.50, 0.78), (0.11, 0.18), (6, 9), "BOTH"),    # angled S breach tongue
        (3.38, 0.28, 2, (0.44, 0.70), (0.12, 0.18), (6, 9), "BOTH"),    # shorter WSW recoil vent
        (1.25, 0.28, 3, (0.58, 0.92), (0.16, 0.23), (7, 11), "SMOKE"),  # dark backlit charcoal soot billow
        (5.45, 0.28, 2, (0.54, 0.86), (0.16, 0.23), (7, 11), "SMOKE"),  # opposing soot wake
    ]
    jet_id = 0
    for c_ang, sd, cnt, (r_lo, r_hi), (rad_lo, rad_hi), (t_lo, t_hi), kind in corridor_specs:
        for _ in range(cnt):
            th = c_ang + rnd.gauss(0.0, sd)
            ph = rnd.uniform(-0.26, 0.26)
            ray = (math.cos(th) * math.cos(ph), math.sin(th) * math.cos(ph), math.sin(ph))
            reach = rnd.uniform(r_lo, r_hi)
            rad = rnd.uniform(rad_lo, rad_hi)
            travel = rnd.randint(t_lo, t_hi)
            if kind == "SMOKE":
                o = route.thrown(
                    rad, ray, reach, travel, "SMOKE",
                    density=3.4, on=min(5, travel - 1), rnd=rnd, drift=0.45,
                )
                o.name = f"sunward_soot_jet_{jet_id:02d}"
            else:
                o = route.thrown(
                    rad, ray, reach, travel, "BOTH",
                    density=2.5, on=min(4, travel - 1), rnd=rnd,
                    temperature=rnd.uniform(2.4, 3.2), fuel=rnd.uniform(2.4, 3.3), drift=0.48,
                )
                o.name = f"sunward_fire_jet_{jet_id:02d}"
            objs.append(o)
            jet_id += 1

    for ob in objs:
        ob.hide_render = True
    return objs


def _make_heated_armor_material(name: str):
    """Dark scorched Sunward iron armor chunk with blazing molten-gold/orange incandescent edges."""
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()

    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Base Color"].default_value = (0.045, 0.040, 0.038, 1.0)
    bsdf.inputs["Metallic"].default_value = 0.78
    bsdf.inputs["Roughness"].default_value = 0.42

    geo = nt.nodes.new("ShaderNodeNewGeometry")
    pt = nt.nodes.new("ShaderNodeMapRange")
    pt.clamp = True
    pt.inputs["From Min"].default_value = 0.505
    pt.inputs["From Max"].default_value = 0.62
    pt.inputs["To Min"].default_value = 0.0
    pt.inputs["To Max"].default_value = 1.0
    nt.links.new(geo.outputs["Pointiness"], pt.inputs["Value"])

    em_gain = nt.nodes.new("ShaderNodeValue")
    em_gain.outputs[0].default_value = 14.0

    em_mul = nt.nodes.new("ShaderNodeMath")
    em_mul.operation = "MULTIPLY"
    nt.links.new(pt.outputs["Result"], em_mul.inputs[0])
    nt.links.new(em_gain.outputs[0], em_mul.inputs[1])

    bsdf.inputs["Emission Color"].default_value = (1.0, 0.48, 0.08, 1.0)
    nt.links.new(em_mul.outputs["Value"], bsdf.inputs["Emission Strength"])
    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])
    return mat, em_gain


def _build_solar_embers(rnd: random.Random):
    """56 bold blazing molten-gold/orange 3D spark streaks and jagged heated armor fragments."""
    armor_mat, armor_heat = _make_heated_armor_material("sunward_armor_frag_mat")
    corridors = (0.46, 0.46, 2.58, 4.36)
    embers = []

    for i in range(56):
        is_armor = (i < 16)
        if is_armor:
            me = common.build_faceted_shard_mesh(
                f"sunward_armor_{i:02d}",
                rnd,
                length=rnd.uniform(0.085, 0.175),
                width=rnd.uniform(0.042, 0.090),
                thickness=rnd.uniform(0.020, 0.045),
                asym=0.44,
                bevel_width=0.004,
            )
            ob = bpy.data.objects.new(f"sunward_armor_{i:02d}", me)
            bpy.context.scene.collection.objects.link(ob)
            ob.data.materials.append(armor_mat)
            col_sock = gain_sock = op_sock = None
        else:
            me = common.build_faceted_shard_mesh(
                f"sunward_ember_{i:02d}",
                rnd,
                length=rnd.uniform(0.11, 0.24),
                width=rnd.uniform(0.013, 0.024),
                thickness=rnd.uniform(0.011, 0.020),
                asym=0.36,
            )
            ob = bpy.data.objects.new(f"sunward_ember_{i:02d}", me)
            bpy.context.scene.collection.objects.link(ob)
            mat, col_sock, gain_sock, op_sock = common.make_emissive_spark_material(
                f"sunward_ember_mat_{i:02d}", (1.0, 0.68, 0.18), strength=18.0
            )
            ob.data.materials.append(mat)

        if i < 42:
            ang = corridors[i % len(corridors)] + rnd.gauss(0.0, 0.56)
        else:
            ang = rnd.uniform(0.0, math.tau)
        elev = rnd.uniform(0.08, 0.42)
        ray = Vector((math.cos(ang) * math.cos(elev), math.sin(ang) * math.cos(elev), math.sin(elev)))
        lat = Vector((-ray.y, ray.x, 0.0)).normalized()
        bend = rnd.choice((-1.0, 1.0)) * rnd.uniform(0.10, 0.32)
        reach = rnd.uniform(0.96, 1.48)
        delay = rnd.uniform(0.0, 0.18)
        life = rnd.uniform(0.55, 0.96)
        spin = rnd.uniform(-5.2, 5.2)
        embers.append((ob, is_armor, col_sock, gain_sock, op_sock, ray, lat, bend, reach, delay, life, spin))

    def pose(t: float):
        armor_heat.outputs[0].default_value = max(2.2, 24.0 * ((1.0 - t) ** 1.15))
        for idx, (ob, is_armor, col_sock, gain_sock, op_sock, ray, lat, bend, reach, delay, life, spin) in enumerate(embers):
            age = (t - delay) / life
            if age < 0.0 or age > 1.0:
                ob.hide_render = True
                continue
            ob.hide_render = False
            drag = (1.0 - math.exp(-2.3 * age)) / (1.0 - math.exp(-2.3))
            pos = reach * (ray * drag + lat * (bend * drag * drag))
            pos.z += 0.22
            vel = ray * math.exp(-2.3 * age) + lat * (2.0 * bend * drag * math.exp(-2.3 * age))
            ob.location = pos
            cool = max(0.0, 1.0 - age)
            if is_armor:
                ob.rotation_euler = (0.5 * idx + spin * age, 0.3 * idx - spin * 0.7 * age, math.atan2(vel.y, vel.x))
                sc_k = 0.80 + 0.45 * cool
                ob.scale = (sc_k, sc_k, sc_k)
            else:
                ob.rotation_euler = (0.2 * idx, 0.15 * idx, math.atan2(vel.y, vel.x))
                stretch = 0.50 + 0.95 * cool
                rad_k = 0.45 + 0.50 * cool
                ob.scale = (stretch, rad_k, rad_k)
                # Vivid molten solar gold cooling to deep forge-orange (never washed chalk white).
                r = 1.0
                g = 0.18 + 0.62 * (cool ** 0.85)
                b = 0.01 + 0.22 * (cool ** 2.0)
                col_sock.default_value = (r, g, b, 1.0)
                gain_sock.default_value = 6.0 + 22.0 * (cool ** 1.20)
                op_sock.default_value = min(1.0, age * 16.0) * (cool ** 0.50)

    return [e[0] for e in embers], pose


def _build_sunward_volume_and_lights(sc, dom):
    mat, fire_node = common.build_blackbody_soot_material(
        dom,
        "sunward_blackbody_soot",
        soot_color=(0.072, 0.074, 0.092),
        smoke_scatter_tint=(0.28, 0.33, 0.44),
        soot_density=5.4,
        density_min=0.14,
        anisotropy=0.44,
        temp_low=1020.0,
        temp_high=3950.0,
        temp_power=2.85,
        fire_strength=20.0,
        flame_power=2.25,
        heat_min=0.12,
        heat_max=0.92,
        temp_min=1.78,
        temp_max=2.95,
        temp_weight=0.25,
        flame_density_boost=1.2,
        flame_soot_carve=0.66,
        edge_start=1.34,
        edge_end=1.64,
    )
    key = common.add_area_light(sc, "sunward_key", (-3.2, 2.4, 4.6), energy=1500.0, size=3.0, color=(1.0, 0.90, 0.76))
    rim = common.add_area_light(sc, "sunward_frost_rim", (3.5, -2.4, 2.2), energy=1750.0, size=3.0, color=(0.76, 0.90, 1.0))
    fill = common.add_area_light(sc, "sunward_back_fill", (0.2, 3.0, 2.6), energy=480.0, size=3.6, color=(0.55, 0.65, 0.85))
    core_pt = common.add_point_light(sc, "sunward_core_bounce", (-0.10, 0.06, 0.45), energy=380.0, radius=0.28, color=(1.0, 0.66, 0.22))
    for lo in (key, rim, fill, core_pt):
        lo.visible_camera = False
    return mat, fire_node, [key, rim, fill, core_pt], core_pt


def build_scene_for_inspection(res: int = 192, noise_scale: int = 2, cache_dir: pathlib.Path | None = None):
    """Build the Sunward scene (domain, sources, fields, lights, shader) without baking."""
    spec = ASSETS[ASSET_KEY]
    sc = common.reset_scene(frame_end=spec["sim_frames"])
    common.setup_ortho_camera(sc)
    common.setup_world(sc, color=(0.020, 0.024, 0.038), strength=0.16)
    dom, ds = common.build_mantaflow_domain(
        "dom_sunward_core",
        resolution=res,
        cache_dir=cache_dir or pathlib.Path("cache_sunward"),
        dissolve=14,
        vorticity=1.22,
        noise=noise_scale > 0,
        noise_scale=max(1, noise_scale),
        noise_strength=1.85,
        noise_pos_scale=2.40,
        frame_end=spec["sim_frames"],
        adaptive=True,
    )
    sources = _setup_sunward_sources(random.Random(SEED))
    turb = common.add_turbulence_field("sunward_turb", (-0.12, 0.08, 0.0), strength=2.6, size=0.38, flow=0.60, noise=0.45)
    vort = common.add_vortex_field("sunward_vortex", (0.26, -0.20, 0.0), strength=1.5, inflow=0.0)
    mat, fire_node, lights, core_pt = _build_sunward_volume_and_lights(sc, dom)
    embers, pose_embers = _build_solar_embers(random.Random(SEED + 77))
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
        embers=embers,
        pose_embers=pose_embers,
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
    common.setup_world(sc, color=(0.020, 0.024, 0.038), strength=0.16)

    if phase == "render":
        dom, sim_seconds = gas_cache.load(folder, cache, inputs)
    else:
        if phase == "sim":
            gas_cache.begin(cache)
        dom, ds = common.build_mantaflow_domain(
            "dom_sunward_core",
            resolution=res,
            cache_dir=cache,
            dissolve=14,
            vorticity=1.22,
            noise=noise_scale > 0,
            noise_scale=max(1, noise_scale),
            noise_strength=1.85,
            noise_pos_scale=2.40,
            frame_end=spec["sim_frames"],
            adaptive=True,
        )
        _setup_sunward_sources(random.Random(SEED))
        common.add_turbulence_field("sunward_turb", (-0.12, 0.08, 0.0), strength=2.6, size=0.38, flow=0.60, noise=0.45)
        common.add_vortex_field("sunward_vortex", (0.26, -0.20, 0.0), strength=1.5, inflow=0.0)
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
    _, fire_node, _, core_pt = _build_sunward_volume_and_lights(sc, dom)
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
