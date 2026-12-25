"""Sunward Crusade (voidsworn) Pick A death flipbook builder: death_sunward_core.

Issue 4580 AAA upgrade (DEATH-SMOKE-LAYER-AUDIT): razor-sharp 3D procedural Noise + Voronoi Cycles
volume sculpting matched to 4K ship hulls:
- High-res Mantaflow (res=192, noise_scale=2, sim_frames=32, vorticity=1.38) as before, but the Cycles
  volume is now sculpted by multi-octave 3D Noise + 3D Voronoi DISTANCE_TO_EDGE carving razor-sharp
  billowing charcoal soot crevices and incandescent molten fissures at infinite procedural resolution
  (volume_step_rate=0.25, volume_max_steps=1024). No more 192-voxel haze.
- 4-stop lava-forge fire ramp under AgX: deep crimson ember -> vivid forge-orange -> blazing molten
  solar gold-orange -> scorching solar-gold pinpoint heart (ZERO washed pale-peach plateau!).
- 12 bold dark tumbling jagged scorched iron armor hull plates PLUS 34 compact tumbling molten slag
  ember sparks (NEW, issue 4580) through corridor fans, each with its own cooling thermal curve.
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

# Per-frame fire emission scale tuned for deep AgX contrast:
# white-gold pinpoint heart -> vivid molten solar-gold/forge-orange tongues -> smoldering crimson -> backlit charcoal soot.
FIRE_COOLING_CURVE = (
    18.0, 25.0, 23.0, 20.0,
    16.5, 13.5, 10.5, 7.8,
    5.2, 3.2, 1.80, 0.95,
    0.45, 0.18, 0.06, 0.015,
)
CORE_LIGHT_CURVE = (
    340.0, 480.0, 430.0, 360.0,
    290.0, 225.0, 165.0, 112.0,
    70.0, 42.0, 24.0, 13.0,
    6.5, 3.0, 1.2, 0.4,
)
# Per-frame soot erosion (density_min) and soot_density curves:
# sculpted backlit charcoal billows through peak (f01..f08), then progressive shredding/dissipation through f15.
SOOT_MIN_CURVE = (
    0.085, 0.080, 0.076, 0.075,
    0.078, 0.082, 0.090, 0.105,
    0.135, 0.185, 0.255, 0.345,
    0.460, 0.590, 0.720, 0.840,
)
SOOT_DENSITY_CURVE = (
    5.0, 5.8, 6.2, 6.4,
    6.4, 6.0, 5.4, 4.7,
    3.9, 3.1, 2.3, 1.65,
    1.10, 0.68, 0.38, 0.18,
)


def _thrown_plume(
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
    density: float = 3.0,
    temperature: float = 2.8,
    fuel: float = 2.2,
    drift: float = 0.78,
    surface_distance: float = 0.75,
):
    """Chunky lumpy fluid plume laying fuel/soot cleanly across its outward trajectory.

    Uses a compact voxel surface_distance (0.75) paired with physically chunky emitter radii so
    res=96 previews and res=192 production bakes keep closely matched silhouette scale.
    """
    o = route.lumpy(radius, origin, rnd, subdivisions=2, amount=0.40)
    o.name = name
    o.location = origin
    o.keyframe_insert("location", frame=1)
    if f_start > 1:
        o.keyframe_insert("location", frame=f_start)
    for step in range(travel + 1):
        u = step / max(1, travel)
        d = reach * (1.0 - (1.0 - u) ** 1.95)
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
    fs.velocity_normal = 0.32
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


def _setup_sunward_sources(rnd: random.Random):
    """Build strongly asymmetric off-axis solar reactor breach plumes, magazine pockets, and soot billows."""
    objs = []

    # 1. Off-center ruptured reactor core tilted along the dominant breach axis (hottest white-gold heart).
    core = route.lumpy(0.36, (-0.10, 0.08, 0.0), rnd, subdivisions=3, amount=0.40)
    core.name = "sunward_reactor_core"
    core.scale = (1.28, 0.80, 0.86)
    core.rotation_euler = (0.12, -0.18, 0.42)
    fs = route.flow(core, "BOTH", density=3.2, speed=0.72, on=4, temperature=3.0, fuel=3.4)
    fs.surface_distance = 0.75
    fs.subframes = 4
    objs.append(core)

    # 2. Three staggered off-axis magazine-deck breach pockets churning up mid-frame molten flames & charcoal soot.
    pockets = [
        ((0.36, 0.16, 0.05), 2, 5, 0.27, 2.5, 3.0),
        ((-0.34, -0.24, -0.04), 4, 7, 0.26, 2.3, 3.0),
        ((0.08, -0.32, 0.04), 5, 8, 0.23, 2.0, 2.8),
    ]
    for idx, (loc, f_on, f_off, rad, fuel, den) in enumerate(pockets):
        pk = route.lumpy(rad, loc, rnd, subdivisions=2, amount=0.42)
        pk.name = f"sunward_pocket_{idx}"
        fm = pk.modifiers.new("gas source", "FLUID")
        fm.fluid_type = "FLOW"
        pfs = fm.flow_settings
        pfs.flow_type = "BOTH"
        pfs.flow_behavior = "INFLOW"
        pfs.density = den
        pfs.temperature = 2.7
        pfs.fuel_amount = fuel
        pfs.surface_distance = 0.75
        pfs.volume_density = 1.0
        pfs.use_initial_velocity = True
        pfs.velocity_normal = 0.88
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

    # 3. Asymmetric breach plumes sized to expand generously across the 512px tile while staying inside edge fade.
    # Moderate outer jet fuel keeps flame tongues in vivid molten forge-orange rather than washing out white!
    corridor_specs = [
        # (center_angle, spread_sd, count, reach_range, rad_range, travel_range, on_range, f_base, kind)
        (0.36, 0.26, 4, (1.06, 1.42), (0.22, 0.30), (7, 11), (5, 7), 1, "BOTH"),   # dominant ENE reactor blowout
        (2.08, 0.30, 3, (0.94, 1.30), (0.21, 0.28), (7, 11), (5, 7), 1, "BOTH"),   # oblique NNW rupture plume
        (4.52, 0.30, 3, (0.88, 1.24), (0.21, 0.28), (8, 11), (5, 7), 2, "BOTH"),   # angled S breach tongue
        (3.26, 0.28, 2, (0.80, 1.12), (0.21, 0.28), (8, 11), (5, 7), 2, "BOTH"),   # WSW recoil vent
        (1.22, 0.30, 3, (0.96, 1.36), (0.26, 0.34), (9, 13), (6, 8), 1, "SMOKE"),  # rolling backlit charcoal billow
        (5.48, 0.30, 3, (0.92, 1.30), (0.25, 0.33), (9, 13), (6, 8), 2, "SMOKE"),  # opposing dark soot wake
    ]
    jet_id = 0
    for c_ang, sd, cnt, (r_lo, r_hi), (rad_lo, rad_hi), (t_lo, t_hi), (on_lo, on_hi), f_base, kind in corridor_specs:
        for k in range(cnt):
            th = c_ang + rnd.gauss(0.0, sd)
            ph = rnd.uniform(-0.24, 0.24)
            ray = (math.cos(th) * math.cos(ph), math.sin(th) * math.cos(ph), math.sin(ph))
            reach = rnd.uniform(r_lo, r_hi)
            rad = rnd.uniform(rad_lo, rad_hi)
            travel = rnd.randint(t_lo, t_hi)
            on_f = min(travel - 1, rnd.randint(on_lo, on_hi))
            f_start = f_base + (k % 2)
            ox = rnd.uniform(-0.14, 0.14)
            oy = rnd.uniform(-0.14, 0.14)
            if kind == "SMOKE":
                o = _thrown_plume(
                    f"sunward_soot_jet_{jet_id:02d}",
                    rad,
                    (ox, oy, 0.0),
                    ray,
                    reach,
                    f_start=f_start,
                    travel=travel,
                    on_frames=on_f,
                    rnd=rnd,
                    kind="SMOKE",
                    density=3.6,
                    temperature=0.0,
                    fuel=0.0,
                    drift=rnd.uniform(0.74, 0.88),
                )
            else:
                o = _thrown_plume(
                    f"sunward_fire_jet_{jet_id:02d}",
                    rad,
                    (ox, oy, 0.0),
                    ray,
                    reach,
                    f_start=f_start,
                    travel=travel,
                    on_frames=on_f,
                    rnd=rnd,
                    kind="BOTH",
                    density=2.9,
                    temperature=rnd.uniform(2.3, 2.9),
                    fuel=rnd.uniform(1.6, 2.3),
                    drift=rnd.uniform(0.76, 0.90),
                )
            objs.append(o)
            jet_id += 1

    for ob in objs:
        ob.hide_render = True
    return objs


def _add_radial_expansion_field(name: str, location, strength: float, falloff_power: float = 0.5):
    """Gentle outward radial push so smoke billows keep expanding and churning through late frames."""
    bpy.ops.object.effector_add(type="FORCE", location=location)
    ob = bpy.context.object
    ob.name = name
    ob.field.strength = float(strength)
    ob.field.falloff_power = float(falloff_power)
    ob.field.use_max_distance = True
    ob.field.distance_max = 1.85
    return ob


def _make_heated_armor_material(name: str):
    """Dark scorched Sunward iron armor chunk with restrained molten-orange glow along fractured rims."""
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()

    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Base Color"].default_value = (0.042, 0.038, 0.040, 1.0)
    bsdf.inputs["Metallic"].default_value = 0.80
    bsdf.inputs["Roughness"].default_value = 0.42

    geo = nt.nodes.new("ShaderNodeNewGeometry")
    pt = nt.nodes.new("ShaderNodeMapRange")
    pt.clamp = True
    pt.inputs["From Min"].default_value = 0.515
    pt.inputs["From Max"].default_value = 0.64
    pt.inputs["To Min"].default_value = 0.0
    pt.inputs["To Max"].default_value = 1.0
    nt.links.new(geo.outputs["Pointiness"], pt.inputs["Value"])

    em_gain = nt.nodes.new("ShaderNodeValue")
    em_gain.outputs[0].default_value = 8.0

    em_mul = nt.nodes.new("ShaderNodeMath")
    em_mul.operation = "MULTIPLY"
    nt.links.new(pt.outputs["Result"], em_mul.inputs[0])
    nt.links.new(em_gain.outputs[0], em_mul.inputs[1])

    bsdf.inputs["Emission Color"].default_value = (1.0, 0.34, 0.03, 1.0)
    nt.links.new(em_mul.outputs["Value"], bsdf.inputs["Emission Strength"])
    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])
    return mat, em_gain


def _build_armor_debris(rnd: random.Random):
    """12 bold dark tumbling jagged scorched iron armor hull plates (ZERO radial spark streak lines!)."""
    armor_mat, armor_heat = _make_heated_armor_material("sunward_armor_frag_mat")
    corridors = (0.36, 0.36, 1.25, 2.08, 3.26, 4.52, 5.48)
    chunks = []

    for i in range(12):
        length = rnd.uniform(0.115, 0.205)
        width = length * rnd.uniform(0.56, 0.84)
        thickness = width * rnd.uniform(0.36, 0.58)
        me = common.build_faceted_shard_mesh(
            f"sunward_armor_{i:02d}",
            rnd,
            length=length,
            width=width,
            thickness=thickness,
            asym=0.45,
            bevel_width=0.004,
        )
        ob = bpy.data.objects.new(f"sunward_armor_{i:02d}", me)
        bpy.context.scene.collection.objects.link(ob)
        ob.data.materials.append(armor_mat)

        ang = corridors[i % len(corridors)] + rnd.gauss(0.0, 0.34)
        elev = rnd.uniform(0.08, 0.34)
        ray = Vector((math.cos(ang) * math.cos(elev), math.sin(ang) * math.cos(elev), math.sin(elev)))
        lat = Vector((-ray.y, ray.x, 0.0)).normalized()
        bend = rnd.choice((-1.0, 1.0)) * rnd.uniform(0.08, 0.24)
        start_r = rnd.uniform(0.06, 0.22)
        reach = rnd.uniform(0.88, 1.38)
        delay = rnd.uniform(0.0, 0.14)
        life = rnd.uniform(0.76, 1.00)
        spin_x = rnd.uniform(-5.4, 5.4)
        spin_y = rnd.uniform(-4.8, 4.8)
        spin_z = rnd.uniform(-4.2, 4.2)
        base_rot = (rnd.uniform(0.0, math.tau), rnd.uniform(0.0, math.tau), rnd.uniform(0.0, math.tau))
        chunks.append((ob, ray, lat, bend, start_r, reach, delay, life, spin_x, spin_y, spin_z, base_rot))

    def pose(t: float):
        # Restrained molten fractured rim glow cooling quickly to dark charred iron.
        armor_heat.outputs[0].default_value = max(0.08, 9.0 * ((1.0 - t) ** 1.75))
        for ob, ray, lat, bend, start_r, reach, delay, life, sx, sy, sz, brot in chunks:
            age = (t - delay) / life
            if age < 0.0 or age > 1.0:
                ob.hide_render = True
                continue
            ob.hide_render = False
            drag = (1.0 - math.exp(-2.15 * age)) / (1.0 - math.exp(-2.15))
            dist = start_r + (reach - start_r) * drag
            pos = ray * dist + lat * (reach * bend * drag * drag)
            pos.z = 0.24 + pos.z * 0.45
            ob.location = pos
            ob.rotation_euler = (brot[0] + sx * age, brot[1] + sy * age, brot[2] + sz * age)
            fade_out = 1.0 if age < 0.70 else max(0.22, 1.0 - (age - 0.70) / 0.30 * 0.78)
            sc_k = (0.76 + 0.30 * min(1.0, age * 3.0)) * fade_out
            ob.scale = (sc_k, sc_k, sc_k)

    return [c[0] for c in chunks], pose


def _enhance_agx_blackbody_and_locate_controls(mat, density_min: float, soot_density: float, core_loc=(-0.10, 0.08, 0.0)):
    """Locate soot dissipation nodes and wire core-concentrated thermal grading + AgX chroma boost.

    Prevents outer flame tongues from saturating flat pale-peach under AgX while keeping a scorching
    white-gold pinpoint heart surrounded by vivid molten forge-orange/amber and crimson licks.
    """
    nt = mat.node_tree
    clean_den = None
    den_boost = None
    bb = None
    vol = None
    temp_curve = None
    heat_pow = None

    for n in nt.nodes:
        if n.bl_idname == "ShaderNodeMapRange" and n.interpolation_type == "SMOOTHSTEP":
            if abs(n.inputs["From Min"].default_value - density_min) < 1e-4 and abs(n.inputs["From Max"].default_value - 1.0) < 1e-4:
                clean_den = n
        elif n.bl_idname == "ShaderNodeMath" and n.operation == "MULTIPLY":
            if abs(n.inputs[1].default_value - soot_density) < 1e-4:
                den_boost = n
        elif n.bl_idname == "ShaderNodeBlackbody":
            bb = n
        elif n.bl_idname == "ShaderNodeVolumePrincipled":
            vol = n

    if bb is not None and bb.inputs["Temperature"].links:
        temp_map = bb.inputs["Temperature"].links[0].from_node
        if temp_map.inputs["Value"].links:
            temp_curve = temp_map.inputs["Value"].links[0].from_node
    if vol is not None and vol.inputs["Emission Strength"].links:
        em_mul = vol.inputs["Emission Strength"].links[0].from_node
        if em_mul.inputs[0].links:
            heat_pow = em_mul.inputs[0].links[0].from_node

    if any(x is None for x in (clean_den, den_boost, bb, vol, temp_curve, heat_pow)):
        raise RuntimeError(f"Failed to locate shader controls in {mat.name}")

    # 1. Boost blackbody emission saturation cleanly to counter AgX highlight desaturation (rich solar gold & forge-orange).
    hsv = nt.nodes.new("ShaderNodeHueSaturation")
    hsv.inputs["Hue"].default_value = 0.503
    hsv.inputs["Saturation"].default_value = 1.24
    hsv.inputs["Value"].default_value = 1.0
    for lk in list(vol.inputs["Emission Color"].links):
        nt.links.remove(lk)
    nt.links.new(bb.outputs["Color"], hsv.inputs["Color"])
    nt.links.new(hsv.outputs["Color"], vol.inputs["Emission Color"])

    # 2. Concentric thermal gradient combined with Mantaflow wavelet turbulence (fast & zero pale peach):
    #    4800K scorching white-gold heart -> 3100K solar gold-amber -> 2200K molten forge-orange -> 1400K fiery edges.
    geo = nt.nodes.new("ShaderNodeNewGeometry")
    diff = nt.nodes.new("ShaderNodeVectorMath")
    diff.operation = "SUBTRACT"
    diff.inputs[1].default_value = core_loc
    nt.links.new(geo.outputs["Position"], diff.inputs[0])

    dlen = nt.nodes.new("ShaderNodeVectorMath")
    dlen.operation = "LENGTH"
    nt.links.new(diff.outputs["Vector"], dlen.inputs[0])

    core_fall = nt.nodes.new("ShaderNodeMapRange")
    core_fall.interpolation_type = "SMOOTHSTEP"
    core_fall.clamp = True
    core_fall.inputs["From Min"].default_value = 0.24
    core_fall.inputs["From Max"].default_value = 1.25
    core_fall.inputs["To Min"].default_value = 1.0
    core_fall.inputs["To Max"].default_value = 0.64
    nt.links.new(dlen.outputs["Value"], core_fall.inputs["Value"])

    hot_sock = temp_curve.inputs[0].links[0].from_socket
    temp_grade = nt.nodes.new("ShaderNodeMath")
    temp_grade.operation = "MULTIPLY"
    nt.links.new(hot_sock, temp_grade.inputs[0])
    nt.links.new(core_fall.outputs["Result"], temp_grade.inputs[1])
    for lk in list(temp_curve.inputs[0].links):
        nt.links.remove(lk)
    nt.links.new(temp_grade.outputs["Value"], temp_curve.inputs[0])

    # Keep scorching white-gold intensity at heart while outer tongues stay blazing saturated forge-orange.
    em_fall = nt.nodes.new("ShaderNodeMapRange")
    em_fall.interpolation_type = "SMOOTHSTEP"
    em_fall.clamp = True
    em_fall.inputs["From Min"].default_value = 0.24
    em_fall.inputs["From Max"].default_value = 1.30
    em_fall.inputs["To Min"].default_value = 1.0
    em_fall.inputs["To Max"].default_value = 0.76
    nt.links.new(dlen.outputs["Value"], em_fall.inputs["Value"])

    em_grade = nt.nodes.new("ShaderNodeMath")
    em_grade.operation = "MULTIPLY"
    nt.links.new(hot_sock, em_grade.inputs[0])
    nt.links.new(em_fall.outputs["Result"], em_grade.inputs[1])
    for lk in list(heat_pow.inputs[0].links):
        nt.links.remove(lk)
    nt.links.new(em_grade.outputs["Value"], heat_pow.inputs[0])

    return clean_den, den_boost


def _build_sunward_volume_and_lights(sc, dom):
    # Issue 4580: AAA 3D procedural Noise + Voronoi sculpted fire + carbon soot volume.
    mat, fire_node, clean_den, den_boost, advect_val, _cookoff_unused = common.build_aaa_sculpted_fire_volume(
        dom,
        "sunward_aaa_fire_soot",
        soot_rim_color=(0.24, 0.28, 0.38),
        soot_core_color=(0.032, 0.030, 0.038),
        soot_density_init=SOOT_DENSITY_CURVE[0],
        clean_den_min_init=SOOT_MIN_CURVE[0],
        anisotropy=0.52,
        fire_stops=(
            (0.00, (0.36, 0.010, 0.001)),   # deep crimson ember
            (0.44, (1.00, 0.12, 0.003)),    # vivid saturated forge-orange
            (0.78, (1.00, 0.38, 0.012)),    # blazing molten solar gold-orange
            (0.97, (1.00, 0.84, 0.36)),     # scorching solar-gold pinpoint heart
        ),
        fire_strength_init=FIRE_COOLING_CURVE[0],
        fire_power=2.85,
        core_loc=(-0.10, 0.08, 0.0),
        core_falloff_in=0.14,
        core_falloff_out=1.25,
        core_falloff_hi=1.18,
        core_falloff_lo=0.42,
        edge_start=1.38,
        edge_end=1.68,
        macro_scale=4.6,
        micro_scale=14.5,
        voronoi_scale=4.2,
    )
    sc.cycles.volume_step_rate = 0.25
    sc.cycles.volume_max_steps = 1024

    key = common.add_area_light(sc, "sunward_key", (-3.2, 2.4, 4.6), energy=1900.0, size=2.4, color=(1.0, 0.90, 0.78))
    rim = common.add_area_light(sc, "sunward_frost_rim", (3.6, -2.5, 1.8), energy=2800.0, size=2.2, color=(0.72, 0.88, 1.0))
    fill = common.add_area_light(sc, "sunward_back_fill", (0.2, 3.0, 2.6), energy=420.0, size=3.4, color=(0.48, 0.62, 0.88))
    core_pt = common.add_point_light(sc, "sunward_core_bounce", (-0.10, 0.08, 0.30), energy=480.0, radius=0.20, color=(1.0, 0.30, 0.02))
    for lo in (key, rim, fill, core_pt):
        lo.visible_camera = False
    return mat, fire_node, clean_den, den_boost, advect_val, [key, rim, fill, core_pt], core_pt


def _build_slag_sparks(rnd: random.Random):
    """34 compact irregular tumbling molten slag ember sparks (issue 4580, ported from AAA proof)."""
    corridors = (0.36, 0.36, 1.25, 2.08, 3.26, 4.52, 5.48)
    sparks = []
    for i in range(34):
        me = common.build_faceted_shard_mesh(
            f"sun_slag_{i:02d}", rnd,
            length=rnd.uniform(0.018, 0.036),
            width=rnd.uniform(0.012, 0.022),
            thickness=rnd.uniform(0.009, 0.017), asym=0.42,
        )
        ob = bpy.data.objects.new(f"sun_slag_{i:02d}", me)
        bpy.context.scene.collection.objects.link(ob)
        smat, col_s, gain_s, op_s = common.make_emissive_spark_material(
            f"sun_slag_m_{i:02d}", (1.0, 0.42, 0.04), strength=14.0
        )
        ob.data.materials.append(smat)
        ang = (corridors[i % len(corridors)] + rnd.gauss(0.0, 0.60)) if i < 24 else rnd.uniform(0.0, math.tau)
        elev = rnd.uniform(0.06, 0.42)
        ray = Vector((math.cos(ang) * math.cos(elev), math.sin(ang) * math.cos(elev), math.sin(elev)))
        lat = Vector((-ray.y, ray.x, 0.0)).normalized()
        sparks.append((
            ob, col_s, gain_s, op_s, ray, lat,
            rnd.choice((-1.0, 1.0)) * rnd.uniform(0.08, 0.34),
            rnd.uniform(0.68, 1.48),
            rnd.uniform(0.0, 0.28),
            rnd.uniform(0.50, 0.98),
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
            pos.z += 0.28
            vel = ray * math.exp(-2.2 * age) + lat * (2.0 * bend * drag * math.exp(-2.2 * age))
            ob.location = pos
            ob.rotation_euler = (0.1 * math.sin(idx), 0.1 * math.cos(idx), math.atan2(vel.y, vel.x))
            cool = max(0.0, 1.0 - age)
            ob.scale = (0.45 + 0.75 * cool, 0.45 + 0.40 * cool, 0.45 + 0.40 * cool)
            col_s.default_value = (1.0, 0.16 + 0.68 * (cool ** 0.8), 0.01 + 0.35 * (cool ** 1.4), 1.0)
            gain_s.default_value = 6.0 + 26.0 * (cool ** 1.1)
            op_s.default_value = min(1.0, age * 18.0) * (cool ** 0.55)

    return [s[0] for s in sparks], pose


def build_scene_for_inspection(res: int = 192, noise_scale: int = 2, cache_dir: pathlib.Path | None = None):
    """Build the Sunward scene (domain, sources, fields, lights, shader) without baking."""
    spec = ASSETS[ASSET_KEY]
    sc = common.reset_scene(frame_end=spec["sim_frames"])
    common.setup_ortho_camera(sc)
    common.setup_world(sc, color=(0.018, 0.022, 0.036), strength=0.16)
    dom, ds = common.build_mantaflow_domain(
        "dom_sunward_core",
        resolution=res,
        cache_dir=cache_dir or pathlib.Path("cache_sunward"),
        dissolve=7,
        vorticity=1.38,
        noise=noise_scale > 0,
        noise_scale=max(1, noise_scale),
        noise_strength=1.95,
        noise_pos_scale=2.50,
        frame_end=spec["sim_frames"],
        adaptive=True,
    )
    sources = _setup_sunward_sources(random.Random(SEED))
    turb = common.add_turbulence_field("sunward_turb", (-0.12, 0.08, 0.0), strength=4.3, size=0.42, flow=0.45, noise=0.65)
    vort = common.add_vortex_field("sunward_vortex", (0.26, -0.20, 0.0), strength=2.5, inflow=0.0)
    push = _add_radial_expansion_field("sunward_expand", (-0.06, 0.04, 0.0), strength=1.45)
    mat, fire_node, clean_den, den_boost, advect_val, lights, core_pt = _build_sunward_volume_and_lights(sc, dom)
    armor_chunks, pose_armor = _build_armor_debris(random.Random(SEED + 77))
    slag_sparks, pose_sparks = _build_slag_sparks(random.Random(SEED + 211))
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
        lights=lights,
        core_light=core_pt,
        embers=armor_chunks,
        armor_chunks=armor_chunks,
        sparks=slag_sparks,
        pose_embers=pose_armor,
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
    common.setup_world(sc, color=(0.018, 0.022, 0.036), strength=0.16)

    if phase == "render":
        dom, sim_seconds = gas_cache.load(folder, cache, inputs)
    else:
        if phase == "sim":
            gas_cache.begin(cache)
        dom, ds = common.build_mantaflow_domain(
            "dom_sunward_core",
            resolution=res,
            cache_dir=cache,
            dissolve=7,
            vorticity=1.38,
            noise=noise_scale > 0,
            noise_scale=max(1, noise_scale),
            noise_strength=1.95,
            noise_pos_scale=2.50,
            frame_end=spec["sim_frames"],
            adaptive=True,
        )
        _setup_sunward_sources(random.Random(SEED))
        common.add_turbulence_field("sunward_turb", (-0.12, 0.08, 0.0), strength=4.3, size=0.42, flow=0.45, noise=0.65)
        common.add_vortex_field("sunward_vortex", (0.26, -0.20, 0.0), strength=2.5, inflow=0.0)
        _add_radial_expansion_field("sunward_expand", (-0.06, 0.04, 0.0), strength=1.45)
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
    _, fire_node, clean_den, den_boost, advect_val, _, core_pt = _build_sunward_volume_and_lights(sc, dom)
    _, pose_armor = _build_armor_debris(random.Random(SEED + 77))
    _, pose_sparks = _build_slag_sparks(random.Random(SEED + 211))

    sample_frames = spec["sample_frames"]
    indices = frame_indices if frame_indices is not None else list(range(len(sample_frames)))
    rt0 = time.monotonic()
    for i in indices:
        fr = sample_frames[i]
        sc.frame_set(fr)
        fire_node.outputs[0].default_value = FIRE_COOLING_CURVE[i]
        clean_den.inputs["From Min"].default_value = SOOT_MIN_CURVE[i]
        den_boost.inputs[1].default_value = SOOT_DENSITY_CURVE[i]
        advect_val.outputs[0].default_value = i * 0.055
        core_pt.data.energy = CORE_LIGHT_CURVE[i]
        pose_armor(i / 15.0)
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
