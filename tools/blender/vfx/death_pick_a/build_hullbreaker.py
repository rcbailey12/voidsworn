"""Ashfall Hullbreakers (corsair) Pick A death flipbook builder: death_hullbreaker_core.

Issue 4580 AAA upgrade (DEATH-SMOKE-LAYER-AUDIT): razor-sharp 3D procedural Noise + Voronoi Cycles
volume sculpting matched to 4K ship hulls, plus the brutal dual-bunker cook-off that defines a Hullbreaker death:
- High-res Mantaflow (res=192, noise_scale=2, sim_frames=32, vorticity=1.45) with primary port-side ammo
  bay plus secondary cook-off bunker (driven per-frame by cookoff_node around visual f05..f08) now carved
  by multi-octave 3D Noise + 3D Voronoi DISTANCE_TO_EDGE at infinite procedural resolution
  (volume_step_rate=0.25, volume_max_steps=1024). No more 192-voxel haze.
- Hotter 4-stop thermite fire ramp under AgX: deep rust-ember -> vivid molten orange -> blazing thermite
  gold -> searing yellow-gold detonation heart. Darker, oilier diesel-soot billows wrap the core
  (darker rim + deeper charcoal interior vs Sunward) so the fire reads hotter against black.
- 12 bold dark tumbling jagged rusted iron/slag hull plates (UNCHANGED, dynamic sparks stay runtime).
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

# Saturated fiery thermite pockets + bold secondary cook-off surge around f05..f07 framed by oily black diesel soot.
FIRE_COOLING_CURVE = (
    18.0, 25.0, 22.5, 19.0,
    15.5, 26.5, 21.5, 14.0,
    8.6, 5.0, 2.7, 1.35,
    0.62, 0.24, 0.08, 0.02,
)
CORE_LIGHT_CURVE = (
    300.0, 440.0, 380.0, 310.0,
    260.0, 440.0, 350.0, 215.0,
    125.0, 68.0, 36.0, 19.0,
    9.5, 4.2, 1.6, 0.45,
)
# Per-frame soot erosion (density_min) and soot_density curves:
# bold jagged oily diesel smoke across blast + cook-off, then progressive shredding/dissipation through f15.
SOOT_MIN_CURVE = (
    0.090, 0.085, 0.082, 0.082,
    0.082, 0.085, 0.092, 0.108,
    0.135, 0.185, 0.255, 0.345,
    0.460, 0.590, 0.720, 0.840,
)
SOOT_DENSITY_CURVE = (
    5.4, 6.2, 6.6, 6.8,
    6.8, 6.6, 6.0, 5.2,
    4.3, 3.4, 2.5, 1.75,
    1.15, 0.70, 0.40, 0.20,
)
# Secondary SW cook-off thermal weight peaking sharply across f05..f08!
COOKOFF_HEAT_CURVE = (
    0.0, 0.0, 0.0, 0.0,
    0.15, 1.0, 1.0, 0.85,
    0.55, 0.30, 0.12, 0.0,
    0.0, 0.0, 0.0, 0.0,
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
    temperature: float = 2.8,
    fuel: float = 2.4,
    drift: float = 0.76,
    surface_distance: float = 0.75,
):
    """Staggered directional blast plume launching cleanly at sim frame f_start (e.g. cook-off frames 7..11)."""
    o = route.lumpy(radius, origin, rnd, subdivisions=2, amount=0.42)
    o.name = name
    o.location = origin
    o.keyframe_insert("location", frame=1)
    if f_start > 1:
        o.keyframe_insert("location", frame=f_start)
    for step in range(travel + 1):
        u = step / max(1, travel)
        d = reach * (1.0 - (1.0 - u) ** 1.90)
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
    fs.surface_distance = float(surface_distance)
    fs.volume_density = 1.0
    fs.use_initial_velocity = True
    fs.velocity_normal = 0.30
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
    """Lopsided ammo-bay blowout + rolling oily diesel soot + delayed off-center cook-off (ZERO X-cross symmetry!)."""
    objs = []

    # 1. Primary asymmetric ruptured ammo-bay core shifted off-center toward ENE.
    bunker_a = route.lumpy(0.32, (0.20, 0.12, 0.02), rnd, subdivisions=3, amount=0.44)
    bunker_a.name = "hullbreaker_ammo_core"
    bunker_a.scale = (1.32, 0.74, 0.84)
    bunker_a.rotation_euler = (0.16, -0.22, 0.54)
    fs_a = route.flow(bunker_a, "BOTH", density=3.4, speed=0.72, on=4, temperature=2.9, fuel=3.2)
    fs_a.surface_distance = 0.75
    fs_a.subframes = 4
    objs.append(bunker_a)

    # 2. Delayed secondary munition cook-off bunker firing around sim frames 7..11 in the opposite SW compartment!
    bunker_b = route.lumpy(0.28, (-0.34, -0.24, 0.06), rnd, subdivisions=3, amount=0.46)
    bunker_b.name = "hullbreaker_cookoff_bunker"
    bunker_b.scale = (0.94, 1.26, 0.84)
    fm_b = bunker_b.modifiers.new("gas source", "FLUID")
    fm_b.fluid_type = "FLOW"
    fs_b = fm_b.flow_settings
    fs_b.flow_type = "BOTH"
    fs_b.flow_behavior = "INFLOW"
    fs_b.density = 3.2
    fs_b.temperature = 3.2
    fs_b.fuel_amount = 3.6
    fs_b.surface_distance = 0.75
    fs_b.volume_density = 1.0
    fs_b.use_initial_velocity = True
    fs_b.velocity_normal = 0.90
    fs_b.subframes = 4
    fs_b.use_inflow = False
    fs_b.keyframe_insert("use_inflow", frame=1)
    fs_b.keyframe_insert("use_inflow", frame=6)
    fs_b.use_inflow = True
    fs_b.keyframe_insert("use_inflow", frame=7)
    fs_b.keyframe_insert("use_inflow", frame=11)
    fs_b.use_inflow = False
    fs_b.keyframe_insert("use_inflow", frame=12)
    objs.append(bunker_b)

    # 3. Broad lopsided port-side blowout wedge (angles 10..62 deg) + uneven oblique recoil vents (NO 4-way X!).
    # Tuned radii keep peak_area_fill in 0.36..0.43 with jagged asymmetric lobes rather than a round ball.
    blast_plumes = [
        # (angle_rad, reach, radius, travel, on_frames, f_start, origin, kind)
        (0.24, 1.28, 0.22, 10, 6, 1, (0.18, 0.10, 0.0), "BOTH"),
        (0.60, 1.34, 0.24, 11, 7, 1, (0.20, 0.14, 0.02), "BOTH"),
        (1.02, 1.08, 0.21, 9, 6, 2, (0.14, 0.16, -0.02), "BOTH"),
        (2.86, 1.18, 0.22, 11, 7, 2, (-0.12, 0.08, 0.0), "BOTH"),
        (3.38, 1.06, 0.21, 10, 6, 3, (-0.18, -0.04, -0.02), "BOTH"),
        (5.78, 0.88, 0.20, 9, 5, 2, (0.16, -0.10, 0.02), "BOTH"),
    ]
    for fid, (ang, reach, rad, travel, on_f, f_start, orig, kind) in enumerate(blast_plumes):
        th = ang + rnd.uniform(-0.14, 0.14)
        ph = rnd.uniform(-0.22, 0.22)
        ray = (math.cos(th) * math.cos(ph), math.sin(th) * math.cos(ph), math.sin(ph))
        o = _delayed_thrown(
            f"hullbreaker_jet_{fid:02d}",
            rad,
            orig,
            ray,
            reach,
            f_start=f_start,
            travel=travel,
            on_frames=on_f,
            rnd=rnd,
            kind=kind,
            density=3.0,
            temperature=rnd.uniform(2.3, 2.9),
            fuel=rnd.uniform(1.7, 2.4),
            drift=rnd.uniform(0.72, 0.84),
        )
        objs.append(o)

    # 4. Three uneven delayed explosive cook-off plumes launching at frames 7..8 from the SW secondary bunker!
    cookoff_specs = [
        (4.06, 1.08, 0.22, 7, 8, 5),
        (4.74, 0.96, 0.21, 7, 8, 5),
        (5.32, 0.82, 0.19, 8, 7, 4),
    ]
    for j_idx, (c_ang, reach, rad, f_s, trav, on_f) in enumerate(cookoff_specs):
        th = c_ang + rnd.uniform(-0.16, 0.16)
        ray = (math.cos(th), math.sin(th), rnd.uniform(-0.16, 0.18))
        o = _delayed_thrown(
            f"hullbreaker_cookoff_jet_{j_idx:02d}",
            rad,
            (-0.34, -0.24, 0.06),
            ray,
            reach,
            f_start=f_s,
            travel=trav,
            on_frames=on_f,
            rnd=rnd,
            kind="BOTH",
            density=3.1,
            temperature=2.9,
            fuel=2.6,
            drift=0.74,
        )
        objs.append(o)

    # 5. Five heavy pitch-black oily diesel soot billows churning across non-uniform flanks (ragged lumpy mass).
    soot_specs = [
        (1.86, 1.18, 0.27, 12, 8, 1, (-0.06, 0.14, 0.0)),
        (2.44, 1.22, 0.28, 13, 8, 2, (-0.16, 0.10, 0.02)),
        (3.84, 1.00, 0.25, 11, 7, 3, (-0.12, -0.14, 0.0)),
        (5.05, 1.06, 0.26, 12, 7, 2, (0.06, -0.16, 0.02)),
        (6.02, 1.14, 0.26, 12, 8, 2, (0.14, -0.04, -0.02)),
    ]
    for idx, (sa, reach, rad, trav, on_f, f_s, orig) in enumerate(soot_specs):
        th = sa + rnd.uniform(-0.16, 0.16)
        ph = rnd.uniform(-0.20, 0.20)
        ray = (math.cos(th) * math.cos(ph), math.sin(th) * math.cos(ph), math.sin(ph))
        o = _delayed_thrown(
            f"hullbreaker_oily_soot_{idx:02d}",
            rad,
            orig,
            ray,
            reach,
            f_start=f_s,
            travel=trav,
            on_frames=on_f,
            rnd=rnd,
            kind="SMOKE",
            density=4.0,
            temperature=0.0,
            fuel=0.0,
            drift=rnd.uniform(0.68, 0.80),
        )
        objs.append(o)

    for ob in objs:
        ob.hide_render = True
    return objs


def _add_radial_expansion_field(name: str, location, strength: float, falloff_power: float = 0.5):
    """Gentle outward radial push so oily diesel soot keeps billowing and expanding through late frames."""
    bpy.ops.object.effector_add(type="FORCE", location=location)
    ob = bpy.context.object
    ob.name = name
    ob.field.strength = float(strength)
    ob.field.falloff_power = float(falloff_power)
    ob.field.use_max_distance = True
    ob.field.distance_max = 1.85
    return ob


def _make_molten_slag_material(name: str):
    """Scorched dark rusted iron/slag hull plate with restrained molten-orange edge fissures."""
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()

    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Base Color"].default_value = (0.042, 0.018, 0.012, 1.0)
    bsdf.inputs["Metallic"].default_value = 0.72
    bsdf.inputs["Roughness"].default_value = 0.48

    geo = nt.nodes.new("ShaderNodeNewGeometry")
    pt = nt.nodes.new("ShaderNodeMapRange")
    pt.clamp = True
    pt.inputs["From Min"].default_value = 0.515
    pt.inputs["From Max"].default_value = 0.64
    pt.inputs["To Min"].default_value = 0.04
    pt.inputs["To Max"].default_value = 1.0
    nt.links.new(geo.outputs["Pointiness"], pt.inputs["Value"])

    # Issue 4580 Neon R1: tone slag plates to dark charred iron/slag with thin glowing molten edges
    # (was em_gain=8.0, bright peach slab under AgX). Pointiness rim mask keeps the heated fissures
    # restrained to the cracked edges, not the plate face.
    em_gain = nt.nodes.new("ShaderNodeValue")
    em_gain.outputs[0].default_value = 3.0

    em_mul = nt.nodes.new("ShaderNodeMath")
    em_mul.operation = "MULTIPLY"
    nt.links.new(pt.outputs["Result"], em_mul.inputs[0])
    nt.links.new(em_gain.outputs[0], em_mul.inputs[1])

    bsdf.inputs["Emission Color"].default_value = (1.0, 0.18, 0.02, 1.0)
    nt.links.new(em_mul.outputs["Value"], bsdf.inputs["Emission Strength"])
    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])
    return mat, em_gain


def _build_slag_debris(rnd: random.Random):
    """12 bold dark tumbling jagged rusted iron/slag hull plates (ZERO radial spark streak lines!)."""
    slag_mat, slag_heat = _make_molten_slag_material("hullbreaker_slag_chunk_mat")
    corridors = (0.34, 0.72, 1.52, 2.52, 3.16, 4.18, 4.86, 5.74)
    chunks = []

    for i in range(12):
        length = rnd.uniform(0.115, 0.205)
        width = length * rnd.uniform(0.58, 0.86)
        thickness = width * rnd.uniform(0.38, 0.62)
        me = common.build_faceted_shard_mesh(
            f"hullbreaker_slag_{i:02d}",
            rnd,
            length=length,
            width=width,
            thickness=thickness,
            asym=0.46,
            bevel_width=0.004,
        )
        ob = bpy.data.objects.new(f"hullbreaker_slag_{i:02d}", me)
        bpy.context.scene.collection.objects.link(ob)
        ob.data.materials.append(slag_mat)

        ang = corridors[i % len(corridors)] + rnd.gauss(0.0, 0.30)
        elev = rnd.uniform(0.08, 0.34)
        ray = Vector((math.cos(ang) * math.cos(elev), math.sin(ang) * math.cos(elev), math.sin(elev)))
        lat = Vector((-ray.y, ray.x, 0.0)).normalized()
        bend = rnd.choice((-1.0, 1.0)) * rnd.uniform(0.08, 0.26)
        start_r = rnd.uniform(0.08, 0.24)
        reach = rnd.uniform(0.88, 1.38)
        delay = rnd.uniform(0.24, 0.34) if (i % 3 == 2) else rnd.uniform(0.0, 0.14)
        life = rnd.uniform(0.74, 1.00)
        sx = rnd.uniform(-5.6, 5.6)
        sy = rnd.uniform(-4.8, 4.8)
        sz = rnd.uniform(-4.4, 4.4)
        brot = (rnd.uniform(0.0, math.tau), rnd.uniform(0.0, math.tau), rnd.uniform(0.0, math.tau))
        chunks.append((ob, ray, lat, bend, start_r, reach, delay, life, sx, sy, sz, brot))

    def pose(t: float):
        cook_kick = 3.0 * math.exp(-((t - 0.35) / 0.14) ** 2)
        slag_heat.outputs[0].default_value = max(0.12, 8.5 * ((1.0 - t) ** 1.65) + cook_kick)
        for ob, ray, lat, bend, start_r, reach, delay, life, sx, sy, sz, brot in chunks:
            age = (t - delay) / life
            if age < 0.0 or age > 1.0:
                ob.hide_render = True
                continue
            ob.hide_render = False
            drag = (1.0 - math.exp(-2.10 * age)) / (1.0 - math.exp(-2.10))
            dist = start_r + (reach - start_r) * drag
            pos = ray * dist + lat * (reach * bend * drag * drag)
            pos.z = 0.24 + pos.z * 0.45
            ob.location = pos
            ob.rotation_euler = (brot[0] + sx * age, brot[1] + sy * age, brot[2] + sz * age)
            fade_out = 1.0 if age < 0.70 else max(0.22, 1.0 - (age - 0.70) / 0.30 * 0.78)
            sc_k = (0.78 + 0.30 * min(1.0, age * 3.0)) * fade_out
            ob.scale = (sc_k, sc_k, sc_k)

    return [c[0] for c in chunks], pose


def _build_cookoff_sparks(rnd: random.Random):
    """40 compact molten slag ember sparks (issue 4580 Neon R1).

    Mirrors Sunward's _build_slag_sparks but tuned hotter (molten orange-gold, strength 16) and
    with a late burst (delay 0.30..0.44) on 14 of 40 sparks so the secondary cook-off bunker
    throws its own ember shower around f05..f07. Matches COOKOFF_HEAT_CURVE's peak window.
    """
    corridors = (0.34, 0.72, 1.52, 2.52, 3.16, 4.18, 4.86, 5.74)
    sparks = []
    for i in range(40):
        me = common.build_faceted_shard_mesh(
            f"hb_cookoff_{i:02d}", rnd,
            length=rnd.uniform(0.020, 0.040),
            width=rnd.uniform(0.013, 0.024),
            thickness=rnd.uniform(0.010, 0.018), asym=0.44,
        )
        ob = bpy.data.objects.new(f"hb_cookoff_{i:02d}", me)
        bpy.context.scene.collection.objects.link(ob)
        smat, col_s, gain_s, op_s = common.make_emissive_spark_material(
            f"hb_cookoff_m_{i:02d}", (1.0, 0.38, 0.03), strength=16.0
        )
        ob.data.materials.append(smat)
        ang = (corridors[i % len(corridors)] + rnd.gauss(0.0, 0.58)) if i < 28 else rnd.uniform(0.0, math.tau)
        elev = rnd.uniform(0.06, 0.42)
        ray = Vector((math.cos(ang) * math.cos(elev), math.sin(ang) * math.cos(elev), math.sin(elev)))
        lat = Vector((-ray.y, ray.x, 0.0)).normalized()
        delay = rnd.uniform(0.30, 0.44) if (i % 3 == 0) else rnd.uniform(0.0, 0.22)
        sparks.append((
            ob, col_s, gain_s, op_s, ray, lat,
            rnd.choice((-1.0, 1.0)) * rnd.uniform(0.08, 0.36),
            rnd.uniform(0.72, 1.56),
            delay,
            rnd.uniform(0.50, 1.00),
        ))

    def pose(t: float):
        for idx, (ob, col_s, gain_s, op_s, ray, lat, bend, reach, delay, life) in enumerate(sparks):
            age = (t - delay) / life
            if age < 0.0 or age > 1.0:
                ob.hide_render = True
                continue
            ob.hide_render = False
            drag = (1.0 - math.exp(-2.2 * age)) / (1.0 - math.exp(-2.2))
            pos = reach * (ray * drag + lat * (bend * drag * drag))
            pos.z += 0.30
            vel = ray * math.exp(-2.2 * age) + lat * (2.0 * bend * drag * math.exp(-2.2 * age))
            ob.location = pos
            ob.rotation_euler = (0.1 * math.sin(idx), 0.1 * math.cos(idx), math.atan2(vel.y, vel.x))
            cool = max(0.0, 1.0 - age)
            ob.scale = (0.48 + 0.80 * cool, 0.48 + 0.42 * cool, 0.48 + 0.42 * cool)
            col_s.default_value = (1.0, 0.14 + 0.72 * (cool ** 0.8), 0.01 + 0.30 * (cool ** 1.4), 1.0)
            gain_s.default_value = 7.0 + 28.0 * (cool ** 1.1)
            op_s.default_value = min(1.0, age * 18.0) * (cool ** 0.55)

    return [s[0] for s in sparks], pose


def _build_hullbreaker_volume_and_lights(sc, dom):
    # Issue 4580: AAA 3D procedural Noise + Voronoi with a secondary cook-off bunker.
    # Palette: oilier/darker diesel soot (rim 0.20 cool blue-grey, core 0.019 near-black) + hotter
    # rust-to-yellow-gold thermite stops so the fire reads hotter against the darker backlit soot.
    mat, fire_node, clean_den, den_boost, advect_val, cookoff_node = common.build_aaa_sculpted_fire_volume(
        dom,
        "hullbreaker_aaa_thermite_diesel",
        soot_rim_color=(0.20, 0.145, 0.125),
        soot_core_color=(0.019, 0.018, 0.021),
        soot_density_init=SOOT_DENSITY_CURVE[0],
        clean_den_min_init=SOOT_MIN_CURVE[0],
        anisotropy=0.44,
        fire_stops=(
            (0.00, (0.42, 0.015, 0.002)),   # deep rust-ember
            (0.42, (1.00, 0.14, 0.004)),    # vivid molten rust-orange
            (0.76, (1.00, 0.44, 0.018)),    # blazing thermite gold
            (0.97, (1.00, 0.90, 0.42)),     # searing yellow-gold detonation heart
        ),
        fire_strength_init=FIRE_COOLING_CURVE[0],
        fire_power=2.95,
        core_loc=(0.20, 0.12, 0.02),
        core_falloff_in=0.16,
        core_falloff_out=1.20,
        core_falloff_hi=1.22,
        core_falloff_lo=0.38,
        secondary_core_loc=(-0.34, -0.24, 0.06),
        secondary_core_falloff_in=0.24,
        secondary_core_falloff_out=1.15,
        secondary_core_cookoff_init=COOKOFF_HEAT_CURVE[0],
        edge_start=1.38,
        edge_end=1.66,
        macro_scale=4.4,
        micro_scale=15.5,
        voronoi_scale=5.0,
        soot_carve_lo=0.10,
        soot_carve_hi=0.98,
    )
    sc.cycles.volume_step_rate = 0.25
    sc.cycles.volume_max_steps = 1024

    key = common.add_area_light(sc, "hullbreaker_key", (-3.0, 2.2, 4.4), energy=1800.0, size=2.4, color=(0.95, 0.88, 0.78))
    rim = common.add_area_light(sc, "hullbreaker_rust_rim", (3.3, -2.6, 1.8), energy=2700.0, size=2.2, color=(1.0, 0.40, 0.14))
    fill = common.add_area_light(sc, "hullbreaker_back_fill", (-0.4, 3.0, 2.4), energy=380.0, size=3.4, color=(0.34, 0.40, 0.54))
    core_pt = common.add_point_light(sc, "hullbreaker_core_bounce", (0.12, 0.06, 0.30), energy=440.0, radius=0.20, color=(1.0, 0.30, 0.02))
    for lo in (key, rim, fill, core_pt):
        lo.visible_camera = False
    return mat, fire_node, clean_den, den_boost, advect_val, cookoff_node, [key, rim, fill, core_pt], core_pt


def build_scene_for_inspection(res: int = 192, noise_scale: int = 2, cache_dir: pathlib.Path | None = None):
    spec = ASSETS[ASSET_KEY]
    sc = common.reset_scene(frame_end=spec["sim_frames"])
    common.setup_ortho_camera(sc)
    common.setup_world(sc, color=(0.018, 0.012, 0.012), strength=0.14)
    dom, ds = common.build_mantaflow_domain(
        "dom_hullbreaker_core",
        resolution=res,
        cache_dir=cache_dir or pathlib.Path("cache_hullbreaker"),
        dissolve=8,
        vorticity=1.45,
        noise=noise_scale > 0,
        noise_scale=max(1, noise_scale),
        noise_strength=2.15,
        noise_pos_scale=2.70,
        frame_end=spec["sim_frames"],
        adaptive=True,
    )
    sources = _setup_hullbreaker_sources(random.Random(SEED))
    turb = common.add_turbulence_field("hullbreaker_turb", (0.10, -0.06, 0.0), strength=4.5, size=0.40, flow=0.48, noise=0.68)
    vort = common.add_vortex_field("hullbreaker_vortex", (-0.28, 0.24, 0.0), strength=2.7, inflow=0.0)
    push = _add_radial_expansion_field("hullbreaker_expand", (0.06, -0.04, 0.0), strength=1.35)
    mat, fire_node, clean_den, den_boost, advect_val, cookoff_node, lights, core_pt = _build_hullbreaker_volume_and_lights(sc, dom)
    slag_chunks, pose_slag = _build_slag_debris(random.Random(SEED + 99))
    cookoff_sparks, pose_cook_sparks = _build_cookoff_sparks(random.Random(SEED + 253))
    return dict(
        scene=sc,
        domain=dom,
        domain_settings=ds,
        sources=sources,
        fields=[turb, vort, push],
        material=mat,
        fire_node=fire_node,
        soot_min_node=clean_den,
        soot_density_node=den_boost,
        advect_node=advect_val,
        cookoff_node=cookoff_node,
        lights=lights,
        core_light=core_pt,
        sparks=slag_chunks,
        slag_chunks=slag_chunks,
        cookoff_sparks=cookoff_sparks,
        pose_sparks=pose_slag,
        pose_cookoff_sparks=pose_cook_sparks,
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
            dissolve=8,
            vorticity=1.45,
            noise=noise_scale > 0,
            noise_scale=max(1, noise_scale),
            noise_strength=2.15,
            noise_pos_scale=2.70,
            frame_end=spec["sim_frames"],
            adaptive=True,
        )
        _setup_hullbreaker_sources(random.Random(SEED))
        common.add_turbulence_field("hullbreaker_turb", (0.10, -0.06, 0.0), strength=4.5, size=0.40, flow=0.48, noise=0.68)
        common.add_vortex_field("hullbreaker_vortex", (-0.28, 0.24, 0.0), strength=2.7, inflow=0.0)
        _add_radial_expansion_field("hullbreaker_expand", (0.06, -0.04, 0.0), strength=1.35)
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
        volume_step_rate=0.25,
        seed=SEED,
    )
    _, fire_node, clean_den, den_boost, advect_val, cookoff_node, _, core_pt = _build_hullbreaker_volume_and_lights(sc, dom)
    _, pose_slag = _build_slag_debris(random.Random(SEED + 99))
    _, pose_cook_sparks = _build_cookoff_sparks(random.Random(SEED + 253))

    sample_frames = spec["sample_frames"]
    indices = frame_indices if frame_indices is not None else list(range(len(sample_frames)))
    rt0 = time.monotonic()
    for i in indices:
        fr = sample_frames[i]
        sc.frame_set(fr)
        fire_node.outputs[0].default_value = FIRE_COOLING_CURVE[i]
        clean_den.inputs["From Min"].default_value = SOOT_MIN_CURVE[i]
        den_boost.inputs[1].default_value = SOOT_DENSITY_CURVE[i]
        cookoff_node.outputs[0].default_value = COOKOFF_HEAT_CURVE[i]
        # Issue 4580 Neon R1: see build_sunward.py for the ported `1.0 - 0.16*(i/15)` formula.
        # Fixes the flat 88% beige f00 blob; keeps procedural noise and Voronoi expanding naturally.
        advect_val.outputs[0].default_value = 1.0 - 0.16 * (i / 15.0)
        core_pt.data.energy = CORE_LIGHT_CURVE[i]
        if 5 <= i <= 8:
            core_pt.location = (-0.26, -0.18, 0.35)
        else:
            core_pt.location = (0.14, 0.08, 0.35)
        pose_slag(i / 15.0)
        pose_cook_sparks(i / 15.0)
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
