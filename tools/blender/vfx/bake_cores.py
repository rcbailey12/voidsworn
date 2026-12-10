"""Blender 4.5 LTS Mantaflow + Cycles core bakes for issue 3303 (RULEBOOK 6.9a).

Bakes four faction/role core flipbooks (16 frames, 4x4 atlas after packing with pack_cores.py):
  core_hullbreaker  Ashfall Hullbreakers ragged asymmetric flame tongues and ember pockets (Mantaflow BOTH).
  core_eclipse      Eclipse non-flame guttering void core that fractures and snaps inward (Cycles 3D geometry).
  core_wing         Strike-craft compact snap-detonation burst (Mantaflow BOTH).
  core_station      Station fall staggered multi-chamber industrial detonation (Mantaflow BOTH).

Usage:
  tmo.bat 600 blender.exe -b -t 8 -P tools/blender/vfx/bake_cores.py -- OUT [--phase sim|render|all] [--kinds a,b]
"""
import argparse
import json
import math
import pathlib
import random
import sys
import time

import bpy
from mathutils import Vector

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import gas_cache
import route_common as route


KINDS = {
    "core_hullbreaker": dict(
        mode="mantaflow",
        seed=33031,
        resolution=64,
        frames=32,
        dissolve=18,
        vorticity=0.78,
        noise=True,
        fuel=3.2,
        temperature=2.8,
        density=2.8,
        clumps=12,
        reach=1.34,
        travel=14,
        inflow_on=7,
        core_radius=0.38,
        fire_strength=8.5,
        fire_density=2.8,
        soot_density=2.6,
        staggered=False,
    ),
    "core_wing": dict(
        mode="mantaflow",
        seed=33032,
        resolution=64,
        frames=32,
        dissolve=13,
        vorticity=0.62,
        noise=True,
        fuel=2.8,
        temperature=2.5,
        density=2.4,
        clumps=8,
        reach=1.12,
        travel=11,
        inflow_on=5,
        core_radius=0.28,
        fire_strength=9.0,
        fire_density=2.5,
        soot_density=2.2,
        staggered=False,
    ),
    "core_station": dict(
        mode="mantaflow",
        seed=33033,
        resolution=64,
        frames=32,
        dissolve=20,
        vorticity=0.70,
        noise=True,
        fuel=3.4,
        temperature=3.0,
        density=3.0,
        clumps=14,
        reach=1.42,
        travel=16,
        inflow_on=8,
        core_radius=0.42,
        fire_strength=8.2,
        fire_density=3.0,
        soot_density=2.9,
        staggered=True,
    ),
    "core_eclipse": dict(
        mode="eclipse_3d",
        seed=33034,
    ),
}


def _edge_feather_node(nt, r_min=1.42, r_max=1.90):
    geo = nt.nodes.new("ShaderNodeNewGeometry")
    vec_len = nt.nodes.new("ShaderNodeVectorMath")
    vec_len.operation = "LENGTH"
    nt.links.new(geo.outputs["Position"], vec_len.inputs[0])
    edge = nt.nodes.new("ShaderNodeMapRange")
    edge.interpolation_type = "SMOOTHSTEP"
    edge.clamp = True
    edge.inputs["From Min"].default_value = r_min
    edge.inputs["From Max"].default_value = r_max
    edge.inputs["To Min"].default_value = 1.0
    edge.inputs["To Max"].default_value = 0.0
    nt.links.new(vec_len.outputs["Value"], edge.inputs["Value"])
    return edge.outputs["Result"]


def build_fire_volume_material(dom, fire_density=2.6, fire_strength=8.2, soot_density=2.4):
    """Volumetric fire core PLUS billowing dark soot mantle (full 5-stop heat-to-soot contrast)."""
    mat = bpy.data.materials.new("core_fire_soot_vol")
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()

    out = nt.nodes.new("ShaderNodeOutputMaterial")
    vol = nt.nodes.new("ShaderNodeVolumePrincipled")
    fl = nt.nodes.new("ShaderNodeAttribute")
    fl.attribute_name = "flame"
    den = nt.nodes.new("ShaderNodeAttribute")
    den.attribute_name = "density"
    edge_out = _edge_feather_node(nt)

    # Full volume density combines turbulent smoke density (soot mantle) and hot flame pockets.
    den_m = nt.nodes.new("ShaderNodeMath")
    den_m.operation = "MULTIPLY"
    den_m.inputs[1].default_value = soot_density
    nt.links.new(den.outputs["Fac"], den_m.inputs[0])

    fl_m = nt.nodes.new("ShaderNodeMath")
    fl_m.operation = "MULTIPLY"
    fl_m.inputs[1].default_value = fire_density
    nt.links.new(fl.outputs["Fac"], fl_m.inputs[0])

    vol_d = nt.nodes.new("ShaderNodeMath")
    vol_d.operation = "MAXIMUM"
    nt.links.new(den_m.outputs["Value"], vol_d.inputs[0])
    nt.links.new(fl_m.outputs["Value"], vol_d.inputs[1])

    masked_d = nt.nodes.new("ShaderNodeMath")
    masked_d.operation = "MULTIPLY"
    nt.links.new(vol_d.outputs["Value"], masked_d.inputs[0])
    nt.links.new(edge_out, masked_d.inputs[1])
    nt.links.new(masked_d.outputs["Value"], vol.inputs["Density"])

    # Dark lit charcoal soot scatter so volumetric relief reads under the key light.
    vol.inputs["Color"].default_value = (0.16, 0.14, 0.13, 1.0)
    vol.inputs["Anisotropy"].default_value = 0.25

    masked_fl = nt.nodes.new("ShaderNodeMath")
    masked_fl.operation = "MULTIPLY"
    nt.links.new(fl.outputs["Fac"], masked_fl.inputs[0])
    nt.links.new(edge_out, masked_fl.inputs[1])

    # High-dynamic-range 5-stop fire ramp (crimson -> orange -> gold -> white-hot).
    ramp = nt.nodes.new("ShaderNodeValToRGB")
    els = ramp.color_ramp.elements
    els[0].position = 0.0
    els[0].color = (0.0, 0.0, 0.0, 1.0)
    els[1].position = 0.88
    els[1].color = (1.0, 0.99, 0.96, 1.0)
    e1 = els.new(0.14)
    e1.color = (0.55, 0.08, 0.015, 1.0)
    e2 = els.new(0.38)
    e2.color = (0.98, 0.40, 0.06, 1.0)
    e3 = els.new(0.66)
    e3.color = (1.0, 0.84, 0.34, 1.0)
    nt.links.new(masked_fl.outputs["Value"], ramp.inputs["Fac"])
    nt.links.new(ramp.outputs["Color"], vol.inputs["Emission Color"])

    emul = nt.nodes.new("ShaderNodeMath")
    emul.operation = "MULTIPLY"
    emul.inputs[1].default_value = fire_strength
    nt.links.new(masked_fl.outputs["Value"], emul.inputs[0])
    nt.links.new(emul.outputs["Value"], vol.inputs["Emission Strength"])

    nt.links.new(vol.outputs["Volume"], out.inputs["Volume"])
    dom.data.materials.clear()
    dom.data.materials.append(mat)
    return mat


def build_pure_heat_material(dom, fire_strength=6.5):
    """Uncontaminated flame-only heat pass (black background, low absorption) for thickness.b."""
    mat = bpy.data.materials.new("core_pure_heat_vol")
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()

    out = nt.nodes.new("ShaderNodeOutputMaterial")
    vol = nt.nodes.new("ShaderNodeVolumePrincipled")
    fl = nt.nodes.new("ShaderNodeAttribute")
    fl.attribute_name = "flame"
    den = nt.nodes.new("ShaderNodeAttribute")
    den.attribute_name = "density"
    edge_out = _edge_feather_node(nt)

    # Light absorption so thick inner flame core reads brightest (never flat outer skin).
    dmul = nt.nodes.new("ShaderNodeMath")
    dmul.operation = "MULTIPLY"
    dmul.inputs[1].default_value = 0.45
    nt.links.new(den.outputs["Fac"], dmul.inputs[0])
    nt.links.new(dmul.outputs["Value"], vol.inputs["Density"])
    vol.inputs["Color"].default_value = (0.0, 0.0, 0.0, 1.0)

    masked_fl = nt.nodes.new("ShaderNodeMath")
    masked_fl.operation = "MULTIPLY"
    nt.links.new(fl.outputs["Fac"], masked_fl.inputs[0])
    nt.links.new(edge_out, masked_fl.inputs[1])

    pwr = nt.nodes.new("ShaderNodeMath")
    pwr.operation = "POWER"
    pwr.inputs[1].default_value = 1.25
    nt.links.new(masked_fl.outputs["Value"], pwr.inputs[0])

    vol.inputs["Emission Color"].default_value = (1.0, 1.0, 1.0, 1.0)
    emul = nt.nodes.new("ShaderNodeMath")
    emul.operation = "MULTIPLY"
    emul.inputs[1].default_value = fire_strength
    nt.links.new(pwr.outputs["Value"], emul.inputs[0])
    nt.links.new(emul.outputs["Value"], vol.inputs["Emission Strength"])

    nt.links.new(vol.outputs["Volume"], out.inputs["Volume"])
    dom.data.materials.clear()
    dom.data.materials.append(mat)
    return mat


def setup_mantaflow_burst(cfg, dom, rnd):
    """Build asymmetric multi-lobe Mantaflow inflow sources (never a neat round flower)."""
    objs = []
    # Main irregular core (slightly off-center so no two frames read as a symmetrical disc).
    c_off = (rnd.uniform(-0.14, 0.14), rnd.uniform(-0.14, 0.14), 0.0)
    core = route.lumpy(cfg["core_radius"], c_off, rnd, subdivisions=3, amount=0.38)
    core.scale = (rnd.uniform(0.85, 1.25), rnd.uniform(0.80, 1.20), rnd.uniform(0.75, 1.15))
    fs = route.flow(
        core,
        "BOTH",
        cfg["density"],
        0.4,
        on=cfg["inflow_on"],
        temperature=cfg["temperature"],
        fuel=cfg["fuel"],
    )
    fs.subframes = 4
    objs.append(core)

    # Staggered secondary chambers for station fall (asymmetric deck-by-deck industrial blowout).
    if cfg["staggered"]:
        chambers = [
            ((0.64, 0.12, 0.06), 2, 6, 0.28),
            ((-0.58, -0.16, -0.05), 4, 8, 0.30),
            ((0.16, -0.52, 0.04), 5, 9, 0.24),
            ((-0.28, 0.48, -0.03), 3, 7, 0.22),
        ]
        for loc, f_on, f_off, rad in chambers:
            ch = route.lumpy(rad, loc, rnd, subdivisions=2, amount=0.40)
            fm = ch.modifiers.new("gas source", "FLUID")
            fm.fluid_type = "FLOW"
            cfs = fm.flow_settings
            cfs.flow_type = "BOTH"
            cfs.flow_behavior = "INFLOW"
            cfs.density = cfg["density"] * 0.9
            cfs.temperature = cfg["temperature"] * 1.1
            cfs.fuel_amount = cfg["fuel"] * 1.1
            cfs.surface_distance = 1.5
            cfs.volume_density = 1.0
            cfs.use_initial_velocity = True
            cfs.velocity_normal = 0.8
            cfs.subframes = 4
            cfs.use_inflow = False
            cfs.keyframe_insert("use_inflow", frame=1)
            cfs.keyframe_insert("use_inflow", frame=f_on - 1)
            cfs.use_inflow = True
            cfs.keyframe_insert("use_inflow", frame=f_on)
            cfs.keyframe_insert("use_inflow", frame=f_off)
            cfs.use_inflow = False
            cfs.keyframe_insert("use_inflow", frame=f_off + 1)
            objs.append(ch)

    # Uneven directional flame tongues thrown outward on irregular angles.
    base_ang = rnd.uniform(0.0, math.tau)
    n = cfg["clumps"]
    for i in range(n):
        # Cluster some angles to break symmetry decisively.
        jitter = rnd.uniform(-0.55, 0.55)
        th = base_ang + math.tau * i / n + jitter
        ph = rnd.uniform(-0.38, 0.38)
        ray = (math.cos(th) * math.cos(ph), math.sin(th) * math.cos(ph), math.sin(ph))
        reach = cfg["reach"] * rnd.uniform(0.45, 1.05)
        rad = rnd.uniform(0.12, 0.25)
        travel = max(4, cfg["travel"] + rnd.choice((-2, -1, 0, 1, 2)))
        on_f = max(2, min(cfg["inflow_on"] + rnd.choice((-1, 0, 1)), travel - 1))
        o = route.thrown(
            rad,
            ray,
            reach,
            travel,
            "BOTH",
            cfg["density"] * rnd.uniform(0.8, 1.25),
            on_f,
            rnd,
            temperature=cfg["temperature"] * rnd.uniform(0.85, 1.2),
            fuel=cfg["fuel"] * rnd.uniform(0.8, 1.3),
            drift=0.55,
        )
        objs.append(o)

    for ob in objs:
        ob.hide_render = True
    return objs


def bake_mantaflow_kind(kind, cfg, out, args):
    sc = route.reset(cfg["frames"])
    folder = out / kind
    cache = folder / "cache"
    folder.mkdir(parents=True, exist_ok=True)
    res = args.resolution or cfg["resolution"]
    inputs = gas_cache.fingerprint(
        dict(kind=kind, resolution=res, cfg=cfg),
        [__file__, gas_cache.__file__, route.__file__],
    )
    if args.phase == "render":
        dom, _ = gas_cache.load(folder, cache, inputs)
    else:
        if args.phase == "sim":
            gas_cache.begin(cache)
        dom, ds = route.domain(
            f"dom_{kind}",
            res,
            cache,
            dissolve=cfg["dissolve"],
            noise=cfg["noise"],
            vorticity=cfg["vorticity"],
        )
        rnd = random.Random(cfg["seed"])
        setup_mantaflow_burst(cfg, dom, rnd)
        print(f"MANTAFLOW_BAKE {kind} res={res}", flush=True)
        sc.frame_set(1)
        elapsed = route.bake(dom)
        if not ds.has_cache_baked_data:
            raise RuntimeError(f"Mantaflow data did not bake for {kind}")
        if args.phase == "sim":
            gas_cache.save(folder, cache, dom, ds, inputs, elapsed)
            return dict(kind=kind, phase="sim", resolution=res, seconds=round(elapsed, 2))

    devices = route.render_setup(sc, args.tile, cpu=args.cpu, samples=args.samples)
    sc.render.film_transparent = True
    route.world(sc, lit=True, tint=(0.14, 0.13, 0.15))
    key = route.key_light(sc)
    build_fire_volume_material(
        dom,
        fire_density=cfg["fire_density"],
        fire_strength=cfg["fire_strength"],
        soot_density=cfg.get("soot_density", 2.4),
    )

    # Map 16 rendered cells across frames 2..29 so ignition peaks cleanly and cooling soot billows hold to cell 15.
    sample_frames = [
        2, 3, 4, 5,
        6, 7, 8, 10,
        12, 14, 16, 18,
        20, 23, 26, 29,
    ]
    for i, fr in enumerate(sample_frames):
        sc.frame_set(fr)
        sc.render.filepath = str(folder / f"lit_{i:02d}.png")
        bpy.ops.render.render(write_still=True)

    # Pass 2: pure flame heat pass (black background, no key light) so thickness.b separates flame from cooling soot.
    key.hide_render = True
    route.world(sc, lit=False)
    sc.render.film_transparent = False
    build_pure_heat_material(dom, fire_strength=cfg["fire_strength"] * 0.72)
    for i, fr in enumerate(sample_frames):
        sc.frame_set(fr)
        sc.render.filepath = str(folder / f"fire_{i:02d}.png")
        bpy.ops.render.render(write_still=True)

    print(f"BAKE_DONE {kind}", flush=True)
    return dict(
        kind=kind,
        mode="mantaflow",
        resolution=res,
        frames=16,
        simulation_frames=cfg["frames"],
        device=devices,
        authored=True,
    )


def _eclipse_emissive_mat(name, strength, alpha_power=1.6, nscale=4.5, seed=0.0, cavity_cut=0.35):
    """Torn, flickering 3D void-core emission shader with fractured holes (no round smooth disc)."""
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    tc = nt.nodes.new("ShaderNodeTexCoord")

    nz = nt.nodes.new("ShaderNodeTexNoise")
    nz.noise_dimensions = "4D"
    nz.inputs["Scale"].default_value = nscale
    nz.inputs["Detail"].default_value = 6.0
    nz.inputs["Roughness"].default_value = 0.68
    nz.inputs["W"].default_value = seed
    nt.links.new(tc.outputs["Object"], nz.inputs["Vector"])

    vor = nt.nodes.new("ShaderNodeTexVoronoi")
    vor.voronoi_dimensions = "4D"
    vor.feature = "DISTANCE_TO_EDGE"
    vor.inputs["Scale"].default_value = nscale * 1.15
    vor.inputs["W"].default_value = seed * 0.7
    nt.links.new(tc.outputs["Object"], vor.inputs["Vector"])

    # Combine Voronoi edge ridges with turbulent noise to tear cavities into the core.
    edge_ridge = nt.nodes.new("ShaderNodeMapRange")
    edge_ridge.clamp = True
    edge_ridge.inputs["From Min"].default_value = 0.0
    edge_ridge.inputs["From Max"].default_value = 0.24
    edge_ridge.inputs["To Min"].default_value = 1.0
    edge_ridge.inputs["To Max"].default_value = 0.15
    nt.links.new(vor.outputs["Distance"], edge_ridge.inputs["Value"])

    cut = nt.nodes.new("ShaderNodeMapRange")
    cut.clamp = True
    cut.inputs["From Min"].default_value = cavity_cut
    cut.inputs["From Max"].default_value = min(0.95, cavity_cut + 0.32)
    cut.inputs["To Min"].default_value = 0.0
    cut.inputs["To Max"].default_value = 1.0
    nt.links.new(nz.outputs["Fac"], cut.inputs["Value"])

    # Radial fade from object origin so no hard mesh silhouette edge appears.
    vlen = nt.nodes.new("ShaderNodeVectorMath")
    vlen.operation = "LENGTH"
    nt.links.new(tc.outputs["Object"], vlen.inputs[0])
    rad = nt.nodes.new("ShaderNodeMapRange")
    rad.interpolation_type = "SMOOTHSTEP"
    rad.clamp = True
    rad.inputs["From Min"].default_value = 0.25
    rad.inputs["From Max"].default_value = 1.05
    rad.inputs["To Min"].default_value = 1.0
    rad.inputs["To Max"].default_value = 0.0
    nt.links.new(vlen.outputs["Value"], rad.inputs["Value"])

    mask1 = nt.nodes.new("ShaderNodeMath")
    mask1.operation = "MULTIPLY"
    nt.links.new(cut.outputs["Result"], mask1.inputs[0])
    nt.links.new(rad.outputs["Result"], mask1.inputs[1])

    mask2 = nt.nodes.new("ShaderNodeMath")
    mask2.operation = "MULTIPLY"
    nt.links.new(mask1.outputs["Value"], mask2.inputs[0])
    nt.links.new(edge_ridge.outputs["Result"], mask2.inputs[1])

    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Color"].default_value = (0.94, 0.88, 1.0, 1.0)
    sm = nt.nodes.new("ShaderNodeMath")
    sm.operation = "MULTIPLY"
    sm.inputs[1].default_value = strength
    nt.links.new(mask2.outputs["Value"], sm.inputs[0])
    nt.links.new(sm.outputs["Value"], em.inputs["Strength"])

    ap = nt.nodes.new("ShaderNodeMath")
    ap.operation = "MULTIPLY"
    ap.use_clamp = True
    ap.inputs[1].default_value = alpha_power
    nt.links.new(mask2.outputs["Value"], ap.inputs[0])

    tr = nt.nodes.new("ShaderNodeBsdfTransparent")
    mix = nt.nodes.new("ShaderNodeMixShader")
    nt.links.new(ap.outputs["Value"], mix.inputs["Fac"])
    nt.links.new(tr.outputs[0], mix.inputs[1])
    nt.links.new(em.outputs[0], mix.inputs[2])
    nt.links.new(mix.outputs[0], out.inputs["Surface"])
    return m


def _curve_filament(name, pts, bevel, mat):
    cu = bpy.data.curves.new(name, "CURVE")
    cu.dimensions = "3D"
    cu.bevel_depth = bevel
    cu.bevel_resolution = 2
    sp = cu.splines.new("POLY")
    sp.points.add(len(pts) - 1)
    n = max(1, len(pts) - 1)
    for idx, q in enumerate(pts):
        sp.points[idx].co = (q.x, q.y, q.z, 1.0)
        # Taper thin at both outer tip and inner anchor, thickest along the jagged mid-arc.
        u = idx / n
        sp.points[idx].radius = max(0.08, math.sin(u * math.pi) * 0.85 + 0.15)
    ob = bpy.data.objects.new(name, cu)
    bpy.context.scene.collection.objects.link(ob)
    cu.materials.append(mat)
    return ob


def bake_eclipse_kind(kind, cfg, out, args):
    """Cycles 3D bake of Eclipse's guttering, inward-snapping fractured void core (no flame)."""
    if args.phase == "sim":
        return dict(kind=kind, phase="sim", skipped="procedural_3d_no_mantaflow")

    sc = route.reset(16)
    folder = out / kind
    folder.mkdir(parents=True, exist_ok=True)
    devices = route.render_setup(sc, args.tile, cpu=args.cpu, samples=args.samples)
    sc.render.film_transparent = True
    route.world(sc, lit=False)

    # Deterministic specs for 18 inward-snapping filaments and 7 jagged fractured void shards.
    rng = random.Random(cfg["seed"])
    filaments = []
    for j in range(18):
        ang = math.tau * j / 18.0 + rng.uniform(-0.24, 0.24)
        reach = rng.uniform(0.75, 1.48)
        curl = rng.choice([-1.0, 1.0]) * rng.uniform(0.55, 1.35)
        phase = rng.uniform(0.0, math.tau)
        thick = rng.uniform(0.016, 0.036)
        filaments.append((ang, reach, curl, phase, thick))

    shards = []
    for j in range(7):
        ang = math.tau * j / 7.0 + rng.uniform(-0.35, 0.35)
        dist = rng.uniform(0.18, 0.56)
        scale = (rng.uniform(0.32, 0.64), rng.uniform(0.16, 0.38), rng.uniform(0.20, 0.42))
        rot_z = rng.uniform(0.0, math.tau)
        shards.append((ang, dist, scale, rot_z, rng.uniform(0.0, 10.0)))

    for i in range(16):
        t = i / 15.0
        # Remove previous frame objects cleanly.
        for ob in list(bpy.data.objects):
            if ob.type in ("MESH", "CURVE"):
                bpy.data.objects.remove(ob, do_unlink=True)

        # Violent flare-out, guttering flicker hold, then rapid inward collapse/snap.
        flare = 1.0 - math.exp(-t * 9.0)
        collapse = 1.0 - 0.88 * max(0.0, min(1.0, (t - 0.30) / 0.65)) ** 1.65
        flicker = 0.72 + 0.28 * abs(math.sin(t * 23.0 + 0.7))
        fade = 1.0 - max(0.0, (t - 0.82) / 0.18) ** 1.4
        env = max(0.0, flare * collapse)
        cavity = 0.22 + 0.52 * t

        # 0. Dark obsidian void core behind the bright filaments (gives real black-to-white-gold contrast).
        void_r = max(0.05, 0.52 * env * (1.0 - 0.35 * t))
        bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=3, radius=void_r, location=(0, 0, -0.18))
        void_ob = bpy.context.object
        void_ob.name = f"eclipse_void_{i}"
        vrng = random.Random(cfg["seed"] + 50 + i)
        for v in void_ob.data.vertices:
            v.co *= 1.0 + vrng.uniform(-0.22, 0.22)
        vmat = bpy.data.materials.new(f"ec_void_{i}")
        vmat.use_nodes = True
        vnt = vmat.node_tree
        vnt.nodes.clear()
        vout = vnt.nodes.new("ShaderNodeOutputMaterial")
        vem = vnt.nodes.new("ShaderNodeEmission")
        vem.inputs["Color"].default_value = (0.04, 0.02, 0.08, 1.0)
        vem.inputs["Strength"].default_value = 0.25
        vtr = vnt.nodes.new("ShaderNodeBsdfTransparent")
        vmix = vnt.nodes.new("ShaderNodeMixShader")
        vmix.inputs["Fac"].default_value = max(0.0, min(1.0, 0.88 * fade))
        vnt.links.new(vtr.outputs[0], vmix.inputs[1])
        vnt.links.new(vem.outputs[0], vmix.inputs[2])
        vnt.links.new(vmix.outputs[0], vout.inputs["Surface"])
        void_ob.data.materials.append(vmat)

        # 1. Fractured 3D inner core shell (displaced icosphere with dark tearing holes).
        shell_r = max(0.06, 0.78 * env)
        bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=3, radius=shell_r, location=(0, 0, 0))
        core_ob = bpy.context.object
        core_ob.name = f"eclipse_core_{i}"
        crng = random.Random(cfg["seed"] + 100 + i)
        for v in core_ob.data.vertices:
            d = v.co.normalized()
            jag = 1.0 + 0.44 * math.sin(d.x * 7.0 + t * 5.0) * math.cos(d.y * 6.0 - t * 4.0) + crng.uniform(-0.18, 0.18)
            v.co *= max(0.25, jag)
        core_mat = _eclipse_emissive_mat(
            f"ec_core_{i}",
            strength=8.5 * flicker * fade,
            alpha_power=1.9,
            nscale=3.8 + 1.5 * t,
            seed=1.7 + t * 3.1,
            cavity_cut=cavity,
        )
        core_ob.data.materials.append(core_mat)

        # 2. Jagged torn obsidian-energy shards peeling and yanking back inward.
        for j, (ang, dist, sc3, rz, sd) in enumerate(shards):
            r_d = dist * env * (1.15 if t < 0.35 else 0.75)
            loc = (math.cos(ang + t * 0.4) * r_d, math.sin(ang + t * 0.4) * r_d, (j - 3) * 0.04)
            bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=2, radius=1.0, location=loc)
            sh = bpy.context.object
            sh.scale = (sc3[0] * max(0.12, env), sc3[1] * max(0.12, env), sc3[2] * max(0.12, env))
            sh.rotation_euler = (0.3 * j, 0.2 * j, rz + t * 0.9 * (1 if j % 2 == 0 else -1))
            smat = _eclipse_emissive_mat(
                f"ec_shard_{i}_{j}",
                strength=5.2 * flicker * fade,
                alpha_power=1.5,
                nscale=5.0,
                seed=sd + t * 2.4,
                cavity_cut=min(0.82, cavity + 0.08),
            )
            sh.data.materials.append(smat)

        # 3. 18 curved inward-snapping energy filaments tearing around the collapsing singularity.
        fmat = bpy.data.materials.new(f"ec_fil_{i}")
        fmat.use_nodes = True
        fnt = fmat.node_tree
        fnt.nodes.clear()
        fout = fnt.nodes.new("ShaderNodeOutputMaterial")
        fem = fnt.nodes.new("ShaderNodeEmission")
        fem.inputs["Color"].default_value = (0.96, 0.90, 1.0, 1.0)
        fem.inputs["Strength"].default_value = max(0.1, 7.2 * flicker * fade)
        ftr = fnt.nodes.new("ShaderNodeBsdfTransparent")
        fmix = fnt.nodes.new("ShaderNodeMixShader")
        fmix.inputs["Fac"].default_value = max(0.0, min(1.0, 0.92 * fade * (0.65 + 0.35 * flicker)))
        fnt.links.new(ftr.outputs[0], fmix.inputs[1])
        fnt.links.new(fem.outputs[0], fmix.inputs[2])
        fnt.links.new(fmix.outputs[0], fout.inputs["Surface"])

        for j, (ang, reach, curl, ph, thick) in enumerate(filaments):
            # Snap inward after peak so later cells visibly yank back toward the centre.
            inward = max(0.0, (t - 0.35) / 0.65)
            outer_r = max(0.08, reach * (0.25 + 0.75 * flare) * (1.0 - 0.85 * inward ** 1.5))
            inner_r = max(0.02, 0.14 * env)
            pts = []
            steps = 9
            for k in range(steps + 1):
                u = k / steps
                rr = inner_r + (outer_r - inner_r) * u
                bend = curl * (u ** 1.4) * (1.0 - 0.55 * inward) + 0.14 * math.sin(u * 9.0 + ph + t * 14.0)
                a = ang + bend
                pts.append(Vector((math.cos(a) * rr, math.sin(a) * rr, 0.08 * math.sin(u * math.pi + ph))))
            _curve_filament(f"ec_f_{i}_{j}", pts, thick * max(0.25, fade * (1.0 - 0.45 * inward)), fmat)

        sc.render.filepath = str(folder / f"lit_{i:02d}.png")
        bpy.ops.render.render(write_still=True)

        # Pass 2: pure bright filament/snap heat (hide obsidian void sphere so thickness.b marks hot arcs only).
        void_ob.hide_render = True
        sc.render.film_transparent = False
        sc.render.filepath = str(folder / f"fire_{i:02d}.png")
        bpy.ops.render.render(write_still=True)
        sc.render.film_transparent = True

    print(f"BAKE_DONE {kind}", flush=True)
    return dict(kind=kind, mode="eclipse_3d", frames=16, device=devices, authored=True)


def main():
    p = argparse.ArgumentParser()
    p.add_argument("out")
    p.add_argument("--phase", choices=("all", "sim", "render"), default="all")
    p.add_argument("--kinds", default="")
    p.add_argument("--resolution", type=int, default=0)
    p.add_argument("--tile", type=int, default=256)
    p.add_argument("--samples", type=int, default=24)
    p.add_argument("--cpu", action="store_true")
    argv = sys.argv[sys.argv.index("--") + 1 :] if "--" in sys.argv else sys.argv[1:]
    args = p.parse_args(argv)

    out = pathlib.Path(args.out).resolve()
    out.mkdir(parents=True, exist_ok=True)
    selected = KINDS if not args.kinds else {k: v for k, v in KINDS.items() if k in args.kinds.split(",")}

    start = time.time()
    records = []
    for kind, cfg in selected.items():
        if cfg["mode"] == "mantaflow":
            records.append(bake_mantaflow_kind(kind, cfg, out, args))
        else:
            records.append(bake_eclipse_kind(kind, cfg, out, args))

    if args.phase != "sim":
        (out / "bake.json").write_text(
            json.dumps(dict(records=records, seconds=round(time.time() - start, 2)), indent=2) + "\n",
            encoding="utf-8",
        )


if __name__ == "__main__":
    main()
