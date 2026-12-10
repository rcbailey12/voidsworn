"""Ashfall Hullbreakers (corsair) Pick A death flipbook builder: death_hullbreaker_core.

Brutal asymmetric diesel-soot and thermite munition cook-off under Cycles AgX:
- High-res Mantaflow (res=192, noise_scale=2, sim_frames=32, vorticity=1.45) completely breaking
  4-way X symmetry with a lopsided port-side ammo-bay blowout wedge, heavy rolling oily diesel
  soot billows, and a violent delayed secondary munition cook-off bursting off-center around sim
  frames 7-11 (visual f05..f08).
- Thermal-graded thermite pockets under AgX (searing yellow-gold detonation cores -> vivid
  saturated molten rust-orange/crimson pockets) cutting sharply through warm-rust rim-lit
  pitch-black oily diesel soot that shreds and dissipates cleanly through f15.
- 12 bold dark tumbling jagged rusted iron/slag hull plates (ZERO radial spark lines, streak
  needles, or baked starburst rays; dynamic weapon/hit-linked sparks are driven at runtime in Godot).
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

    em_gain = nt.nodes.new("ShaderNodeValue")
    em_gain.outputs[0].default_value = 8.0

    em_mul = nt.nodes.new("ShaderNodeMath")
    em_mul.operation = "MULTIPLY"
    nt.links.new(pt.outputs["Result"], em_mul.inputs[0])
    nt.links.new(em_gain.outputs[0], em_mul.inputs[1])

    bsdf.inputs["Emission Color"].default_value = (1.0, 0.26, 0.02, 1.0)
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


def _enhance_thermite_blackbody_and_locate_controls(mat, density_min: float, soot_density: float):
    """Locate soot controls and wire dual-bunker thermal grading + AgX saturation boost for Hullbreaker thermite."""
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

    # 1. Boost blackbody chroma cleanly to counter AgX highlight desaturation -> vivid molten thermite orange!
    hsv = nt.nodes.new("ShaderNodeHueSaturation")
    hsv.inputs["Hue"].default_value = 0.499
    hsv.inputs["Saturation"].default_value = 1.28
    hsv.inputs["Value"].default_value = 1.0
    for lk in list(vol.inputs["Emission Color"].links):
        nt.links.remove(lk)
    nt.links.new(bb.outputs["Color"], hsv.inputs["Color"])
    nt.links.new(hsv.outputs["Color"], vol.inputs["Emission Color"])

    # 2. Dual-bunker thermal grading: primary ENE ammo bay + delayed SW cook-off bunker (driven by cookoff_node).
    #    Combines directly with Mantaflow wavelet turbulence for fast rendering and sharp fiery contrast.
    geo = nt.nodes.new("ShaderNodeNewGeometry")

    def _core_falloff(loc, r_in, r_out, floor_val):
        df = nt.nodes.new("ShaderNodeVectorMath")
        df.operation = "SUBTRACT"
        df.inputs[1].default_value = loc
        nt.links.new(geo.outputs["Position"], df.inputs[0])
        ln = nt.nodes.new("ShaderNodeVectorMath")
        ln.operation = "LENGTH"
        nt.links.new(df.outputs["Vector"], ln.inputs[0])
        mp = nt.nodes.new("ShaderNodeMapRange")
        mp.interpolation_type = "SMOOTHSTEP"
        mp.clamp = True
        mp.inputs["From Min"].default_value = r_in
        mp.inputs["From Max"].default_value = r_out
        mp.inputs["To Min"].default_value = 1.0
        mp.inputs["To Max"].default_value = floor_val
        nt.links.new(ln.outputs["Value"], mp.inputs["Value"])
        return mp.outputs["Result"]

    core_a = _core_falloff((0.20, 0.12, 0.02), 0.24, 1.22, 0.60)
    core_b_raw = _core_falloff((-0.34, -0.24, 0.06), 0.24, 1.15, 0.0)

    cookoff_node = nt.nodes.new("ShaderNodeValue")
    cookoff_node.name = "CookoffHeatWeight"
    cookoff_node.outputs[0].default_value = COOKOFF_HEAT_CURVE[0]

    core_b = nt.nodes.new("ShaderNodeMath")
    core_b.operation = "MULTIPLY"
    nt.links.new(core_b_raw, core_b.inputs[0])
    nt.links.new(cookoff_node.outputs[0], core_b.inputs[1])

    core_max = nt.nodes.new("ShaderNodeMath")
    core_max.operation = "MAXIMUM"
    nt.links.new(core_a, core_max.inputs[0])
    nt.links.new(core_b.outputs["Value"], core_max.inputs[1])

    hot_sock = temp_curve.inputs[0].links[0].from_socket
    temp_grade = nt.nodes.new("ShaderNodeMath")
    temp_grade.operation = "MULTIPLY"
    nt.links.new(hot_sock, temp_grade.inputs[0])
    nt.links.new(core_max.outputs["Value"], temp_grade.inputs[1])
    for lk in list(temp_curve.inputs[0].links):
        nt.links.remove(lk)
    nt.links.new(temp_grade.outputs["Value"], temp_curve.inputs[0])

    # Keep emission scorching at both bunker cores while outer thermite pockets blaze rich molten orange.
    em_remap = nt.nodes.new("ShaderNodeMapRange")
    em_remap.clamp = True
    em_remap.inputs["From Min"].default_value = 0.60
    em_remap.inputs["From Max"].default_value = 1.0
    em_remap.inputs["To Min"].default_value = 0.74
    em_remap.inputs["To Max"].default_value = 1.0
    nt.links.new(core_max.outputs["Value"], em_remap.inputs["Value"])

    em_grade = nt.nodes.new("ShaderNodeMath")
    em_grade.operation = "MULTIPLY"
    nt.links.new(hot_sock, em_grade.inputs[0])
    nt.links.new(em_remap.outputs["Result"], em_grade.inputs[1])
    for lk in list(heat_pow.inputs[0].links):
        nt.links.remove(lk)
    nt.links.new(em_grade.outputs["Value"], heat_pow.inputs[0])

    return clean_den, den_boost, cookoff_node


def _build_hullbreaker_volume_and_lights(sc, dom):
    init_min = SOOT_MIN_CURVE[0]
    init_den = SOOT_DENSITY_CURVE[0]
    mat, fire_node = common.build_blackbody_soot_material(
        dom,
        "hullbreaker_thermite_soot",
        soot_color=(0.036, 0.032, 0.033),
        smoke_scatter_tint=(0.22, 0.145, 0.125),
        soot_density=init_den,
        density_min=init_min,
        anisotropy=0.38,
        temp_low=1180.0,
        temp_high=4500.0,
        temp_power=2.55,
        fire_strength=FIRE_COOLING_CURVE[0],
        flame_power=2.15,
        heat_min=0.12,
        heat_max=0.96,
        temp_min=1.80,
        temp_max=3.00,
        temp_weight=0.24,
        flame_density_boost=0.82,
        flame_soot_carve=0.80,
        edge_start=1.38,
        edge_end=1.66,
    )
    clean_den, den_boost, cookoff_node = _enhance_thermite_blackbody_and_locate_controls(mat, init_min, init_den)

    key = common.add_area_light(sc, "hullbreaker_key", (-3.0, 2.2, 4.4), energy=1550.0, size=2.8, color=(0.95, 0.88, 0.80))
    rim = common.add_area_light(sc, "hullbreaker_rust_rim", (3.2, -2.6, 2.0), energy=2200.0, size=2.6, color=(1.0, 0.44, 0.16))
    fill = common.add_area_light(sc, "hullbreaker_back_fill", (-0.4, 3.0, 2.4), energy=420.0, size=3.6, color=(0.38, 0.44, 0.56))
    core_pt = common.add_point_light(sc, "hullbreaker_core_bounce", (0.12, 0.06, 0.35), energy=320.0, radius=0.26, color=(1.0, 0.34, 0.04))
    for lo in (key, rim, fill, core_pt):
        lo.visible_camera = False
    return mat, fire_node, clean_den, den_boost, cookoff_node, [key, rim, fill, core_pt], core_pt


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
    mat, fire_node, clean_den, den_boost, cookoff_node, lights, core_pt = _build_hullbreaker_volume_and_lights(sc, dom)
    slag_chunks, pose_slag = _build_slag_debris(random.Random(SEED + 99))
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
        cookoff_node=cookoff_node,
        lights=lights,
        core_light=core_pt,
        sparks=slag_chunks,
        slag_chunks=slag_chunks,
        pose_sparks=pose_slag,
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
        seed=SEED,
    )
    _, fire_node, clean_den, den_boost, cookoff_node, _, core_pt = _build_hullbreaker_volume_and_lights(sc, dom)
    _, pose_slag = _build_slag_debris(random.Random(SEED + 99))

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
        core_pt.data.energy = CORE_LIGHT_CURVE[i]
        if 5 <= i <= 8:
            core_pt.location = (-0.26, -0.18, 0.35)
        else:
            core_pt.location = (0.14, 0.08, 0.35)
        pose_slag(i / 15.0)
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
