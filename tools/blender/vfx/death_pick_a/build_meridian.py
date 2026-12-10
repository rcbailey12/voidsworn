"""Meridian Directorate (hegemony) Pick A death flipbook builder: death_meridian_arc_blast.

Bold, high-contrast branching high-voltage plasma arcs (thick glowing blue-white core with
volumetric Fresnel ionized cyan corona halo + crisp secondary forks thick enough to read cleanly
at cam 170) combined with a directional Mantaflow (res=192, noise upres 2) volumetric ionized
ozone/slag blowout cloud + 70 flying hot blue-white metallic weld sparks. NO hairline 1px zig-zag.
"""
from __future__ import annotations

import math
import pathlib
import random
import time

import bpy
from mathutils import Vector

import bake_storm_bolts as storm
import common
import gas_cache
import route_common as route
from specs import ASSETS

ASSET_KEY = "death_meridian_arc_blast"
SEED = 356207
EDGE_LIM = 1.48

# Multi-beat high-voltage arc surge + crackling re-strikes across 16 frames.
ARC_INTENSITY_CURVE = (
    0.88, 1.00, 0.94, 0.78,
    0.96, 0.85, 0.68, 0.52,
    0.84, 0.62, 0.42, 0.26,
    0.14, 0.06, 0.02, 0.00,
)
OZONE_GLOW_CURVE = (
    6.2, 8.5, 7.8, 6.4,
    7.2, 5.8, 4.4, 3.2,
    4.6, 3.0, 2.0, 1.3,
    0.85, 0.55, 0.35, 0.20,
)


def _setup_meridian_ozone_sources(rnd: random.Random):
    """Directional Mantaflow ionized ozone/coolant blowout plume along asymmetric fracture corridors."""
    objs = []
    # Main ruptured busbar manifold core.
    core = route.lumpy(0.32, (0.0, 0.0, 0.0), rnd, subdivisions=3, amount=0.35)
    core.name = "meridian_ozone_core"
    core.scale = (1.30, 0.82, 0.80)
    fs = route.flow(core, "SMOKE", density=2.8, speed=0.80, on=4)
    fs.subframes = 4
    objs.append(core)

    # 10 directional pressurized coolant/ozone blowout jets (biased along opposing discharge vectors).
    corridors = (0.18, math.pi + 0.22, 1.45, -1.65)
    for i in range(10):
        th = corridors[i % len(corridors)] + rnd.gauss(0.0, 0.36)
        ph = rnd.uniform(-0.28, 0.28)
        ray = (math.cos(th) * math.cos(ph), math.sin(th) * math.cos(ph), math.sin(ph))
        reach = rnd.uniform(0.64, 1.14)
        rad = rnd.uniform(0.14, 0.24)
        travel = rnd.randint(7, 11)
        o = route.thrown(rad, ray, reach, travel, "SMOKE", density=2.9, on=min(6, travel - 1), rnd=rnd, drift=0.58)
        o.name = f"meridian_ozone_jet_{i:02d}"
        objs.append(o)

    for ob in objs:
        ob.hide_render = True
    return objs


def _build_ionized_ozone_material(dom):
    """Cold steel-slate ozone/slag blowout cloud backlit by internal electric cyan-blue ionization."""
    mat = bpy.data.materials.new("meridian_ozone_vol")
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()

    out = nt.nodes.new("ShaderNodeOutputMaterial")
    vol = nt.nodes.new("ShaderNodeVolumePrincipled")
    att_den = nt.nodes.new("ShaderNodeAttribute")
    att_den.attribute_name = "density"

    den_mul = nt.nodes.new("ShaderNodeMath")
    den_mul.operation = "MULTIPLY"
    den_mul.inputs[1].default_value = 6.2
    nt.links.new(att_den.outputs["Fac"], den_mul.inputs[0])

    feathered_den, edge_mask = common.add_spherical_edge_fade(nt, den_mul.outputs["Value"], 1.24, 1.58)
    nt.links.new(feathered_den, vol.inputs["Density"])

    # Cold Meridian steel-slate body with cool blue rim scatter.
    soot_ramp = nt.nodes.new("ShaderNodeValToRGB")
    els = soot_ramp.color_ramp.elements
    els[0].position = 0.0
    els[0].color = (0.28, 0.44, 0.62, 1.0)
    els[1].position = 0.65
    els[1].color = (0.10, 0.15, 0.22, 1.0)
    nt.links.new(att_den.outputs["Fac"], soot_ramp.inputs["Fac"])
    nt.links.new(soot_ramp.outputs["Color"], vol.inputs["Color"])
    vol.inputs["Anisotropy"].default_value = 0.34

    # Internal cyan-blue ionized plasma glow strongest near the busbar core.
    geo = nt.nodes.new("ShaderNodeNewGeometry")
    vlen = nt.nodes.new("ShaderNodeVectorMath")
    vlen.operation = "LENGTH"
    nt.links.new(geo.outputs["Position"], vlen.inputs[0])
    core_prox = nt.nodes.new("ShaderNodeMapRange")
    core_prox.interpolation_type = "SMOOTHSTEP"
    core_prox.clamp = True
    core_prox.inputs["From Min"].default_value = 0.08
    core_prox.inputs["From Max"].default_value = 1.40
    core_prox.inputs["To Min"].default_value = 1.0
    core_prox.inputs["To Max"].default_value = 0.08
    nt.links.new(vlen.outputs["Value"], core_prox.inputs["Value"])

    glow_fac = nt.nodes.new("ShaderNodeMath")
    glow_fac.operation = "MULTIPLY"
    nt.links.new(att_den.outputs["Fac"], glow_fac.inputs[0])
    nt.links.new(core_prox.outputs["Result"], glow_fac.inputs[1])

    glow_edge = nt.nodes.new("ShaderNodeMath")
    glow_edge.operation = "MULTIPLY"
    nt.links.new(glow_fac.outputs["Value"], glow_edge.inputs[0])
    nt.links.new(edge_mask, glow_edge.inputs[1])

    glow_ramp = nt.nodes.new("ShaderNodeValToRGB")
    gels = glow_ramp.color_ramp.elements
    gels[0].position = 0.0
    gels[0].color = (0.08, 0.38, 0.95, 1.0)
    gels[1].position = 0.80
    gels[1].color = (0.78, 0.94, 1.0, 1.0)
    nt.links.new(glow_edge.outputs["Value"], glow_ramp.inputs["Fac"])
    nt.links.new(glow_ramp.outputs["Color"], vol.inputs["Emission Color"])

    pulse_node = nt.nodes.new("ShaderNodeValue")
    pulse_node.name = "OzoneIonGlow"
    pulse_node.outputs[0].default_value = 6.5

    em_mul = nt.nodes.new("ShaderNodeMath")
    em_mul.operation = "MULTIPLY"
    nt.links.new(glow_edge.outputs["Value"], em_mul.inputs[0])
    nt.links.new(pulse_node.outputs[0], em_mul.inputs[1])
    nt.links.new(em_mul.outputs["Value"], vol.inputs["Emission Strength"])

    nt.links.new(vol.outputs["Volume"], out.inputs["Volume"])
    dom.data.materials.clear()
    dom.data.materials.append(mat)
    return mat, pulse_node


def _make_corona_tube_material(name: str, rgb, strength: float, power: float = 2.4):
    """Fresnel front-facing ionized cyan corona sheath wrapping each bold arc tube cleanly."""
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()

    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Color"].default_value = (rgb[0], rgb[1], rgb[2], 1.0)
    gain_node = nt.nodes.new("ShaderNodeValue")
    gain_node.outputs[0].default_value = float(strength)
    nt.links.new(gain_node.outputs[0], em.inputs["Strength"])

    geo = nt.nodes.new("ShaderNodeNewGeometry")
    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(geo.outputs["Normal"], sep.inputs[0])
    ab = nt.nodes.new("ShaderNodeMath")
    ab.operation = "ABSOLUTE"
    nt.links.new(sep.outputs["Z"], ab.inputs[0])
    pw = nt.nodes.new("ShaderNodeMath")
    pw.operation = "POWER"
    pw.inputs[1].default_value = float(power)
    nt.links.new(ab.outputs["Value"], pw.inputs[0])

    front = nt.nodes.new("ShaderNodeMath")
    front.operation = "SUBTRACT"
    front.inputs[0].default_value = 1.0
    nt.links.new(geo.outputs["Backfacing"], front.inputs[1])

    op_node = nt.nodes.new("ShaderNodeValue")
    op_node.outputs[0].default_value = 0.82

    m1 = nt.nodes.new("ShaderNodeMath")
    m1.operation = "MULTIPLY"
    nt.links.new(pw.outputs["Value"], m1.inputs[0])
    nt.links.new(front.outputs["Value"], m1.inputs[1])

    m2 = nt.nodes.new("ShaderNodeMath")
    m2.operation = "MULTIPLY"
    m2.use_clamp = True
    nt.links.new(m1.outputs["Value"], m2.inputs[0])
    nt.links.new(op_node.outputs[0], m2.inputs[1])

    tr = nt.nodes.new("ShaderNodeBsdfTransparent")
    mix = nt.nodes.new("ShaderNodeMixShader")
    nt.links.new(m2.outputs["Value"], mix.inputs["Fac"])
    nt.links.new(tr.outputs[0], mix.inputs[1])
    nt.links.new(em.outputs[0], mix.inputs[2])
    nt.links.new(mix.outputs[0], out.inputs["Surface"])
    return mat, gain_node.outputs[0], op_node.outputs[0]


def _make_bold_curve(name: str, pts: list[tuple[float, float, float]], base_radius: float, radii: list[float], mat):
    cu = bpy.data.curves.new(name, "CURVE")
    cu.dimensions = "3D"
    cu.bevel_depth = float(base_radius)
    cu.bevel_resolution = 3
    cu.use_fill_caps = True
    sp = cu.splines.new("POLY")
    sp.points.add(len(pts) - 1)
    for idx, (x, y, z) in enumerate(pts):
        sp.points[idx].co = (x, y, z, 1.0)
        sp.points[idx].radius = max(0.18, float(radii[idx]))
    ob = bpy.data.objects.new(name, cu)
    bpy.context.scene.collection.objects.link(ob)
    cu.materials.append(mat)
    return ob


def _build_branching_plasma_arcs(rng: random.Random):
    """5 bold primary high-voltage busbar arcs + 18 crisp secondary/tertiary forks readable at cam 170."""
    core_mat, core_col, core_gain, core_op = common.make_emissive_spark_material(
        "meridian_arc_core_mat", (0.94, 0.99, 1.0), strength=18.0
    )
    corona_mat, cor_gain, cor_op = _make_corona_tube_material(
        "meridian_arc_corona_mat", (0.14, 0.62, 1.0), strength=7.5, power=2.3
    )

    arcs_spec = []
    # 5 bold primary radial discharge arcs spanning 1.10..1.58 units from the blown busbar core.
    primary_angles = [0.15, 1.38, 2.72, 3.88, 5.18]
    for p_idx, ang in enumerate(primary_angles):
        a = ang + rng.uniform(-0.18, 0.18)
        reach = rng.uniform(0.95, 1.38)
        p0 = (math.cos(a) * 0.06, math.sin(a) * 0.06)
        p1 = (math.cos(a) * reach, math.sin(a) * reach)
        raw_pts = storm.jag(p0, p1, 5, 0.21, rng)
        pts3 = [
            (max(-EDGE_LIM, min(EDGE_LIM, x)), max(-EDGE_LIM, min(EDGE_LIM, y)), 0.16 + 0.05 * math.sin(k * 0.7))
            for k, (x, y) in enumerate(raw_pts)
        ]
        n = len(pts3)
        # Bold tapered profile: root 1.35x -> crisp tip 0.32x, base core radius 0.032 (~8 px at 512px!).
        radii = [1.35 - 1.03 * (k / max(1, n - 1)) ** 0.85 for k in range(n)]
        core_ob = _make_bold_curve(f"meridian_arc_main_{p_idx}_core", pts3, 0.032, radii, core_mat)
        cor_ob = _make_bold_curve(f"meridian_arc_main_{p_idx}_corona", pts3, 0.115, radii, corona_mat)
        arcs_spec.append(dict(
            level=0, parent=-1, parent_v=0, base_pts=pts3,
            core=core_ob, corona=cor_ob, phase=rng.uniform(0.0, math.tau),
        ))
        parent_idx = len(arcs_spec) - 1

        # 3-4 secondary forks per main arc, strictly anchored to parent spline vertices.
        n_forks = 4 if p_idx < 3 else 3
        for fk in range(n_forks):
            vi = rng.randint(max(3, n // 6), max(5, int(n * 0.75)))
            anchor = pts3[vi]
            fa = a + (1.0 if fk % 2 == 0 else -1.0) * rng.uniform(0.45, 1.02)
            fl = rng.uniform(0.38, 0.72)
            end_xy = (
                max(-EDGE_LIM, min(EDGE_LIM, anchor[0] + math.cos(fa) * fl)),
                max(-EDGE_LIM, min(EDGE_LIM, anchor[1] + math.sin(fa) * fl)),
            )
            f_raw = storm.jag((anchor[0], anchor[1]), end_xy, 4, 0.24, rng)
            f_pts3 = [
                (max(-EDGE_LIM, min(EDGE_LIM, x)), max(-EDGE_LIM, min(EDGE_LIM, y)), anchor[2] + 0.02 * math.sin(k))
                for k, (x, y) in enumerate(f_raw)
            ]
            fn = len(f_pts3)
            f_radii = [1.0 - 0.72 * (k / max(1, fn - 1)) ** 0.8 for k in range(fn)]
            fc_ob = _make_bold_curve(f"meridian_fork_{p_idx}_{fk}_core", f_pts3, 0.019, f_radii, core_mat)
            fcor_ob = _make_bold_curve(f"meridian_fork_{p_idx}_{fk}_corona", f_pts3, 0.068, f_radii, corona_mat)
            arcs_spec.append(dict(
                level=1, parent=parent_idx, parent_v=vi, base_pts=f_pts3,
                core=fc_ob, corona=fcor_ob, phase=rng.uniform(0.0, math.tau),
            ))

    all_objects = [ob for item in arcs_spec for ob in (item["core"], item["corona"])]

    def pose(i: int):
        t = i / 15.0
        power = ARC_INTENSITY_CURVE[i]
        core_gain.default_value = 6.0 + 18.0 * power
        core_op.default_value = min(1.0, power * 1.45)
        cor_gain.default_value = 2.5 + 8.5 * power
        cor_op.default_value = min(0.88, power * 0.95)

        live_pts: list[list[tuple[float, float, float]]] = []
        for idx, item in enumerate(arcs_spec):
            base = item["base_pts"]
            n = len(base)
            ph = item["phase"]
            amp = 0.055 if item["level"] == 0 else 0.042
            # Keep fork root locked strictly onto its live parent vertex!
            if item["parent"] >= 0:
                p_live = live_pts[item["parent"]][item["parent_v"]]
                dx0 = p_live[0] - base[0][0]
                dy0 = p_live[1] - base[0][1]
                dz0 = p_live[2] - base[0][2]
            else:
                dx0 = dy0 = dz0 = 0.0

            cur = []
            for k, (bx, by, bz) in enumerate(base):
                u = k / max(1, n - 1)
                env = math.sin(math.pi * u) if item["level"] == 0 else u
                jx = amp * env * math.sin(ph + k * 1.3 + i * 2.1)
                jy = amp * env * math.cos(ph * 1.4 + k * 1.7 - i * 2.6)
                nx = max(-EDGE_LIM, min(EDGE_LIM, bx + dx0 + jx))
                ny = max(-EDGE_LIM, min(EDGE_LIM, by + dy0 + jy))
                cur.append((nx, ny, bz + dz0))
            live_pts.append(cur)

            c_pts = item["core"].data.splines[0].points
            s_pts = item["corona"].data.splines[0].points
            for k, (nx, ny, nz) in enumerate(cur):
                c_pts[k].co = (nx, ny, nz + 0.01, 1.0)
                s_pts[k].co = (nx, ny, nz, 1.0)

            # On re-strike / fade frames, flicker subsets of forks so arcs crackle alive.
            flick = 1.0 if item["level"] == 0 else (1.0 if ((i + idx) % 3 != 0 or power > 0.72) else 0.0)
            hide = (power <= 0.015) or (flick <= 0.0)
            item["core"].hide_render = hide
            item["corona"].hide_render = hide

    return all_objects, arcs_spec, pose


def _build_weld_sparks(rng: random.Random):
    """70 hot blue-white metallic weld sparks & molten conduit droplets bursting directionally."""
    sparks = []
    for i in range(70):
        is_streak = (i % 3 != 0)
        me = common.build_faceted_shard_mesh(
            f"meridian_weld_{i:02d}",
            rng,
            length=rng.uniform(0.11, 0.24) if is_streak else rnd_f(rng, 0.04, 0.08),
            width=rng.uniform(0.015, 0.026),
            thickness=rng.uniform(0.012, 0.020),
            asym=0.32,
        )
        ob = bpy.data.objects.new(f"meridian_weld_{i:02d}", me)
        bpy.context.scene.collection.objects.link(ob)
        mat, col_sock, gain_sock, op_sock = common.make_emissive_spark_material(
            f"meridian_weld_mat_{i:02d}", (0.86, 0.96, 1.0), strength=15.0
        )
        ob.data.materials.append(mat)
        ang = rng.uniform(0.0, math.tau)
        elev = rng.uniform(-0.26, 0.34)
        ray = Vector((math.cos(ang) * math.cos(elev), math.sin(ang) * math.cos(elev), math.sin(elev)))
        lat = Vector((-ray.y, ray.x, 0.0)).normalized()
        bend = rng.choice((-1.0, 1.0)) * rng.uniform(0.08, 0.28)
        reach = rng.uniform(0.62, 1.36)
        delay = rng.uniform(0.0, 0.16)
        life = rng.uniform(0.45, 0.96)
        sparks.append((ob, col_sock, gain_sock, op_sock, ray, lat, bend, reach, delay, life))

    def pose(t: float):
        for idx, (ob, col_sock, gain_sock, op_sock, ray, lat, bend, reach, delay, life) in enumerate(sparks):
            age = (t - delay) / life
            if age < 0.0 or age > 1.0:
                ob.hide_render = True
                continue
            ob.hide_render = False
            drag = (1.0 - math.exp(-2.4 * age)) / (1.0 - math.exp(-2.4))
            pos = reach * (ray * drag + lat * (bend * drag * drag))
            vel = ray * math.exp(-2.4 * age) + lat * (2.0 * bend * drag * math.exp(-2.4 * age))
            ob.location = pos
            ob.rotation_euler = (0.12 * math.sin(idx), 0.12 * math.cos(idx), math.atan2(vel.y, vel.x))
            cool = max(0.0, 1.0 - age)
            ob.scale = (0.50 + 0.85 * cool, 0.45 + 0.55 * cool, 0.45 + 0.55 * cool)
            # Hot blue-white weld spark -> electric steel-cyan -> warm cooling slag glint.
            r = 0.42 + 0.56 * (cool ** 0.7)
            g = 0.72 + 0.27 * (cool ** 0.8)
            b = 0.92 + 0.08 * cool
            col_sock.default_value = (r, g, b, 1.0)
            gain_sock.default_value = 3.2 + 16.0 * (cool ** 1.1)
            op_sock.default_value = min(1.0, age * 16.0) * (cool ** 0.5)

    return [s[0] for s in sparks], pose


def rnd_f(rng: random.Random, lo: float, hi: float) -> float:
    return rng.uniform(lo, hi)


def build_scene_for_inspection(res: int = 192, noise_scale: int = 2, cache_dir: pathlib.Path | None = None):
    spec = ASSETS[ASSET_KEY]
    sc = common.reset_scene(frame_end=spec["sim_frames"])
    common.setup_ortho_camera(sc)
    common.setup_world(sc, color=(0.03, 0.048, 0.075), strength=0.22)
    dom, ds = common.build_mantaflow_domain(
        "dom_meridian_ozone",
        resolution=res,
        cache_dir=cache_dir or pathlib.Path("cache_meridian"),
        dissolve=15,
        vorticity=0.78,
        noise=noise_scale > 0,
        noise_scale=max(1, noise_scale),
        noise_strength=1.50,
        noise_pos_scale=2.10,
        frame_end=spec["sim_frames"],
        adaptive=True,
    )
    sources = _setup_meridian_ozone_sources(random.Random(SEED))
    turb = common.add_turbulence_field("meridian_turb", (0.0, 0.0, 0.0), strength=1.9, size=0.45, flow=0.50, noise=0.30)
    mat, glow_node = _build_ionized_ozone_material(dom)
    arc_objs, arc_specs, pose_arcs = _build_branching_plasma_arcs(random.Random(SEED + 31))
    spark_objs, pose_sparks = _build_weld_sparks(random.Random(SEED + 53))
    key = common.add_area_light(sc, "meridian_key", (-3.0, 2.5, 4.6), energy=920.0, size=3.4, color=(0.82, 0.93, 1.0))
    rim = common.add_area_light(sc, "meridian_cyan_rim", (3.2, -2.5, 2.2), energy=880.0, size=3.0, color=(0.35, 0.72, 1.0))
    core_pt = common.add_point_light(sc, "meridian_arc_flash", (0.0, 0.0, 0.32), energy=360.0, radius=0.24, color=(0.68, 0.88, 1.0))
    return dict(
        scene=sc, domain=dom, domain_settings=ds, sources=sources, fields=[turb],
        material=mat, glow_node=glow_node, arc_objects=arc_objs, arc_specs=arc_specs,
        pose_arcs=pose_arcs, sparks=spark_objs, pose_sparks=pose_sparks,
        lights=[key, rim, core_pt], core_light=core_pt,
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
        [__file__, common.__file__, gas_cache.__file__, route.__file__, storm.__file__],
    )

    t0 = time.monotonic()
    sc = common.reset_scene(frame_end=spec["sim_frames"])
    common.setup_ortho_camera(sc)
    common.setup_world(sc, color=(0.03, 0.048, 0.075), strength=0.22)

    if phase == "render":
        dom, sim_seconds = gas_cache.load(folder, cache, inputs)
    else:
        if phase == "sim":
            gas_cache.begin(cache)
        dom, ds = common.build_mantaflow_domain(
            "dom_meridian_ozone",
            resolution=res,
            cache_dir=cache,
            dissolve=15,
            vorticity=0.78,
            noise=noise_scale > 0,
            noise_scale=max(1, noise_scale),
            noise_strength=1.50,
            noise_pos_scale=2.10,
            frame_end=spec["sim_frames"],
            adaptive=True,
        )
        _setup_meridian_ozone_sources(random.Random(SEED))
        common.add_turbulence_field("meridian_turb", (0.0, 0.0, 0.0), strength=1.9, size=0.45, flow=0.50, noise=0.30)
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
    _, glow_node = _build_ionized_ozone_material(dom)
    _, _, pose_arcs = _build_branching_plasma_arcs(random.Random(SEED + 31))
    _, pose_sparks = _build_weld_sparks(random.Random(SEED + 53))
    common.add_area_light(sc, "meridian_key", (-3.0, 2.5, 4.6), energy=920.0, size=3.4, color=(0.82, 0.93, 1.0))
    common.add_area_light(sc, "meridian_cyan_rim", (3.2, -2.5, 2.2), energy=880.0, size=3.0, color=(0.35, 0.72, 1.0))
    core_pt = common.add_point_light(sc, "meridian_arc_flash", (0.0, 0.0, 0.32), energy=360.0, radius=0.24, color=(0.68, 0.88, 1.0))

    sample_frames = spec["sample_frames"]
    indices = frame_indices if frame_indices is not None else list(range(len(sample_frames)))
    rt0 = time.monotonic()
    for i in indices:
        fr = sample_frames[i]
        sc.frame_set(fr)
        glow_node.outputs[0].default_value = OZONE_GLOW_CURVE[i]
        core_pt.data.energy = 60.0 + 360.0 * ARC_INTENSITY_CURVE[i]
        pose_arcs(i)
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
