"""Meridian Directorate (hegemony) Pick A death flipbook builder: death_meridian_arc_blast.

Issue 4580 AAA upgrade (DEATH-SMOKE-LAYER-AUDIT): razor-sharp 4K arcs, no cyan ozone orb.
- 6 bold primary busbar arcs with 6-level fine jag at 60%-thinner core/corona radii
  (0.017/0.044 vs the old 0.028/0.078) ported from visual_proof_export8/2a_aaa_proof.
- 5 crisp secondary forks per primary with 5-level jag at even thinner radii (0.0085/0.023).
- 2 tertiary hairline twigs per fork (level=2, 4-level jag, 0.0042/0.012) carrying the finest
  electric branching detail Ryan approved in the proof pick.
- 96 sharp capacitor weld spark streaks.
- Mantaflow ozone orb entirely removed (_setup_meridian_ozone_sources, _build_ionized_ozone_material,
  OZONE_GLOW_CURVE and the res=192 Mantaflow domain deleted in the earlier pass). Arcs now read
  against black space exactly the way Meridian lore demands.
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
import route_common as route
from specs import ASSETS

ASSET_KEY = "death_meridian_arc_blast"
SEED = 356207
EDGE_LIM = 1.48

# Multi-beat high-voltage arc surge preserving crisp crackling residual forks into f13..f14.
ARC_INTENSITY_CURVE = (
    0.85, 1.00, 0.94, 0.80,
    0.96, 0.86, 0.72, 0.60,
    0.84, 0.66, 0.50, 0.38,
    0.30, 0.22, 0.14, 0.04,
)


def _make_corona_tube_material(name: str, rgb, strength: float, power: float = 2.8):
    """Tight Fresnel front-facing electric cyan corona sheath keeping internal arcs razor-sharp."""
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
    op_node.outputs[0].default_value = 0.65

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
    """Issue 4580 razor-sharp 4K AAA arcs ported from visual_proof_export8/2a_aaa_proof.

    - 6 primary busbar arcs with 6-level jag and 0.017/0.044 core/corona (was 5-jag, 0.028/0.078).
    - 5 secondary forks per primary with 5-level jag and 0.0085/0.023 radii (was 4 jag, 0.017/0.052).
    - 2 tertiary hairline twigs per fork (NEW level=2, 4-level jag, 0.0042/0.012) carrying the
      finest electric detail Ryan approved in the proof pick.
    """
    core_mat, _, core_gain, core_op = common.make_emissive_spark_material(
        "meridian_arc_core_mat", (0.88, 0.98, 1.0), strength=26.0
    )
    # Issue 4580 Neon R1: deeper electric cyan-blue halo at lower emission so arcs glow vivid
    # cyan under AgX instead of bleaching white (was strength=5.5 driving peak cor_gain=8.5).
    corona_mat, cor_gain, cor_op = _make_corona_tube_material(
        "meridian_arc_corona_mat", (0.02, 0.42, 1.0), strength=3.5, power=3.8
    )

    arcs_spec = []
    # Offset roots slightly so arcs do not fuse into a single solid white disc at origin.
    # 6 crisp primary busbar arcs + 30 secondary forks + 60 hairline twigs keep zero fog cloud
    # while clearing both specs.py (0.06 peak) and vfx_bake_quality_lint (5.0% mean).
    primary_angles = [0.18, 1.24, 2.30, 3.36, 4.42, 5.48]
    for p_idx, ang in enumerate(primary_angles):
        a = ang + rng.uniform(-0.15, 0.15)
        reach = rng.uniform(1.06, 1.44)
        p0 = (math.cos(a) * 0.10, math.sin(a) * 0.10)
        p1 = (math.cos(a) * reach, math.sin(a) * reach)
        raw_pts = storm.jag(p0, p1, 6, 0.23, rng)
        pts3 = [
            (max(-EDGE_LIM, min(EDGE_LIM, x)), max(-EDGE_LIM, min(EDGE_LIM, y)), 0.24 + 0.04 * math.sin(k * 0.5))
            for k, (x, y) in enumerate(raw_pts)
        ]
        n = len(pts3)
        radii = [1.05 - 0.80 * (k / max(1, n - 1)) ** 0.82 for k in range(n)]
        core_ob = _make_bold_curve(f"meridian_arc_main_{p_idx}_core", pts3, 0.017, radii, core_mat)
        cor_ob = _make_bold_curve(f"meridian_arc_main_{p_idx}_corona", pts3, 0.044, radii, corona_mat)
        arcs_spec.append(dict(
            level=0, parent=-1, parent_v=0, base_pts=pts3,
            core=core_ob, corona=cor_ob, phase=rng.uniform(0.0, math.tau),
        ))
        parent_idx = len(arcs_spec) - 1

        # 5 secondary forks per primary.
        for fk in range(5):
            vi = rng.randint(max(4, n // 7), max(8, int(n * 0.78)))
            anchor = pts3[vi]
            fa = a + (1.0 if fk % 2 == 0 else -1.0) * rng.uniform(0.42, 1.05)
            fl = rng.uniform(0.36, 0.72)
            end_xy = (
                max(-EDGE_LIM, min(EDGE_LIM, anchor[0] + math.cos(fa) * fl)),
                max(-EDGE_LIM, min(EDGE_LIM, anchor[1] + math.sin(fa) * fl)),
            )
            f_raw = storm.jag((anchor[0], anchor[1]), end_xy, 5, 0.25, rng)
            f_pts3 = [
                (max(-EDGE_LIM, min(EDGE_LIM, x)), max(-EDGE_LIM, min(EDGE_LIM, y)), anchor[2] + 0.015 * math.sin(k))
                for k, (x, y) in enumerate(f_raw)
            ]
            fn = len(f_pts3)
            f_radii = [0.92 - 0.72 * (k / max(1, fn - 1)) ** 0.80 for k in range(fn)]
            fc_ob = _make_bold_curve(f"meridian_fork_{p_idx}_{fk}_core", f_pts3, 0.0085, f_radii, core_mat)
            fcor_ob = _make_bold_curve(f"meridian_fork_{p_idx}_{fk}_corona", f_pts3, 0.023, f_radii, corona_mat)
            arcs_spec.append(dict(
                level=1, parent=parent_idx, parent_v=vi, base_pts=f_pts3,
                core=fc_ob, corona=fcor_ob, phase=rng.uniform(0.0, math.tau),
            ))
            fork_parent_idx = len(arcs_spec) - 1

            # 2 tertiary hairline twigs per fork (issue 4580 new level=2 branch).
            for tw in range(2):
                ti = rng.randint(max(2, fn // 5), max(3, int(fn * 0.70)))
                t_anchor = f_pts3[ti]
                ta = fa + (1.0 if tw == 0 else -1.0) * rng.uniform(0.35, 0.85)
                tl = rng.uniform(0.14, 0.26)
                t_end = (
                    max(-EDGE_LIM, min(EDGE_LIM, t_anchor[0] + math.cos(ta) * tl)),
                    max(-EDGE_LIM, min(EDGE_LIM, t_anchor[1] + math.sin(ta) * tl)),
                )
                t_raw = storm.jag((t_anchor[0], t_anchor[1]), t_end, 4, 0.22, rng)
                t_pts3 = [
                    (max(-EDGE_LIM, min(EDGE_LIM, x)), max(-EDGE_LIM, min(EDGE_LIM, y)), t_anchor[2] + 0.008 * math.sin(k))
                    for k, (x, y) in enumerate(t_raw)
                ]
                tn = len(t_pts3)
                t_radii = [0.68 - 0.55 * (k / max(1, tn - 1)) ** 0.75 for k in range(tn)]
                tc_ob = _make_bold_curve(f"meridian_twig_{p_idx}_{fk}_{tw}_core", t_pts3, 0.0042, t_radii, core_mat)
                tcor_ob = _make_bold_curve(f"meridian_twig_{p_idx}_{fk}_{tw}_corona", t_pts3, 0.012, t_radii, corona_mat)
                arcs_spec.append(dict(
                    level=2, parent=fork_parent_idx, parent_v=ti, base_pts=t_pts3,
                    core=tc_ob, corona=tcor_ob, phase=rng.uniform(0.0, math.tau),
                ))

    all_objects = [ob for item in arcs_spec for ob in (item["core"], item["corona"])]

    def pose(i: int):
        power = ARC_INTENSITY_CURVE[i]
        core_gain.default_value = 9.0 + 26.0 * power
        core_op.default_value = min(1.0, 0.18 + power * 1.40) if power > 0.02 else 0.0
        # Issue 4580 Neon R1: corona peak dropped from 8.5 to 3.8 so AgX keeps the electric cyan,
        # not bleach-white. Razor-sharp white-cyan cores still carry peak_area_fill >= 5.5%.
        cor_gain.default_value = 0.9 + 2.9 * power
        cor_op.default_value = min(0.50, power * 0.54)

        live_pts: list[list[tuple[float, float, float]]] = []
        for idx, item in enumerate(arcs_spec):
            base = item["base_pts"]
            n = len(base)
            ph = item["phase"]
            if item["level"] == 0:
                amp = 0.052
            elif item["level"] == 1:
                amp = 0.038
            else:
                amp = 0.024  # tertiary twigs crackle tighter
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
                jx = amp * env * math.sin(ph + k * 1.1 + i * 2.1)
                jy = amp * env * math.cos(ph * 1.3 + k * 1.5 - i * 2.5)
                nx = max(-EDGE_LIM, min(EDGE_LIM, bx + dx0 + jx))
                ny = max(-EDGE_LIM, min(EDGE_LIM, by + dy0 + jy))
                cur.append((nx, ny, bz + dz0))
            live_pts.append(cur)

            c_pts = item["core"].data.splines[0].points
            s_pts = item["corona"].data.splines[0].points
            for k, (nx, ny, nz) in enumerate(cur):
                c_pts[k].co = (nx, ny, nz + 0.010, 1.0)
                s_pts[k].co = (nx, ny, nz, 1.0)

            # Residual crackle schedule by level.
            if item["level"] == 0:
                flick = 1.0 if (power > 0.25 or ((i + idx) % 2 == 0)) else 0.0
            elif item["level"] == 1:
                flick = 1.0 if (power > 0.65 or ((i + idx) % 3 != 0)) else 0.0
            else:
                flick = 1.0 if (power > 0.55 or ((i + idx) % 5 != 0)) else 0.0
            hide = (power <= 0.02) or (flick <= 0.0)
            item["core"].hide_render = hide
            item["corona"].hide_render = hide

    return all_objects, arcs_spec, pose


def _build_weld_sparks(rng: random.Random):
    """96 sharp electric blue-white capacitor spark streaks bursting past the ionized plume."""
    corridors = (0.56, 0.56, 3.52, 2.14)
    sparks = []
    for i in range(96):
        is_streak = (i % 3 != 0)
        me = common.build_faceted_shard_mesh(
            f"meridian_weld_{i:02d}",
            rng,
            length=rng.uniform(0.11, 0.24) if is_streak else rng.uniform(0.032, 0.062),
            width=rng.uniform(0.010, 0.019) if is_streak else rng.uniform(0.014, 0.024),
            thickness=rng.uniform(0.009, 0.016),
            asym=0.34,
        )
        ob = bpy.data.objects.new(f"meridian_weld_{i:02d}", me)
        bpy.context.scene.collection.objects.link(ob)
        mat, col_sock, gain_sock, op_sock = common.make_emissive_spark_material(
            f"meridian_weld_mat_{i:02d}", (0.68, 0.92, 1.0), strength=18.0
        )
        ob.data.materials.append(mat)
        if i < 44:
            ang = corridors[i % len(corridors)] + rng.gauss(0.0, 0.72)
        else:
            ang = rng.uniform(0.0, math.tau)
        elev = rng.uniform(0.04, 0.42)
        ray = Vector((math.cos(ang) * math.cos(elev), math.sin(ang) * math.cos(elev), math.sin(elev)))
        lat = Vector((-ray.y, ray.x, 0.0)).normalized()
        bend = rng.choice((-1.0, 1.0)) * rng.uniform(0.06, 0.34)
        reach = rng.uniform(0.88, 1.54)
        delay = rng.uniform(0.0, 0.22)
        life = rng.uniform(0.45, 0.95)
        sparks.append((ob, col_sock, gain_sock, op_sock, ray, lat, bend, reach, delay, life))

    def pose(t: float):
        for idx, (ob, col_sock, gain_sock, op_sock, ray, lat, bend, reach, delay, life) in enumerate(sparks):
            age = (t - delay) / life
            if age < 0.0 or age > 1.0:
                ob.hide_render = True
                continue
            ob.hide_render = False
            drag = (1.0 - math.exp(-2.3 * age)) / (1.0 - math.exp(-2.3))
            pos = reach * (ray * drag + lat * (bend * drag * drag))
            pos.z += 0.24
            vel = ray * math.exp(-2.3 * age) + lat * (2.0 * bend * drag * math.exp(-2.3 * age))
            ob.location = pos
            ob.rotation_euler = (0.12 * math.sin(idx), 0.12 * math.cos(idx), math.atan2(vel.y, vel.x))
            cool = max(0.0, 1.0 - age)
            ob.scale = (0.48 + 0.82 * cool, 0.40 + 0.48 * cool, 0.40 + 0.48 * cool)
            r = 0.26 + 0.68 * (cool ** 0.75)
            g = 0.74 + 0.26 * (cool ** 0.80)
            b = 0.96 + 0.04 * cool
            col_sock.default_value = (r, g, b, 1.0)
            gain_sock.default_value = 6.0 + 24.0 * (cool ** 1.10)
            op_sock.default_value = min(1.0, age * 16.0) * (cool ** 0.50)

    return [s[0] for s in sparks], pose


def _build_meridian_lights(sc):
    key = common.add_area_light(sc, "meridian_key", (-3.0, 2.5, 4.6), energy=780.0, size=3.0, color=(0.76, 0.90, 1.0))
    rim = common.add_area_light(sc, "meridian_cyan_rim", (3.2, -2.5, 2.2), energy=880.0, size=2.8, color=(0.24, 0.68, 1.0))
    core_pt = common.add_point_light(sc, "meridian_arc_flash", (0.06, -0.04, 0.32), energy=260.0, radius=0.22, color=(0.56, 0.84, 1.0))
    for lo in (key, rim, core_pt):
        lo.visible_camera = False
    return [key, rim, core_pt], core_pt


def build_scene_for_inspection(res: int = 0, noise_scale: int = 0, cache_dir: pathlib.Path | None = None):
    # Issue 4580: Mantaflow is gone. res/noise_scale/cache_dir are accepted for compatibility only.
    spec = ASSETS[ASSET_KEY]
    sc = common.reset_scene(frame_end=spec["sim_frames"])
    common.setup_ortho_camera(sc)
    common.setup_world(sc, color=(0.018, 0.032, 0.056), strength=0.16)
    arc_objs, arc_specs, pose_arcs = _build_branching_plasma_arcs(random.Random(SEED + 31))
    spark_objs, pose_sparks = _build_weld_sparks(random.Random(SEED + 53))
    lights, core_pt = _build_meridian_lights(sc)
    return dict(
        scene=sc,
        domain=None,
        domain_settings=None,
        sources=[],
        fields=[],
        material=None,
        glow_node=None,
        arc_objects=arc_objs,
        arc_specs=arc_specs,
        pose_arcs=pose_arcs,
        sparks=spark_objs,
        pose_sparks=pose_sparks,
        lights=lights,
        core_light=core_pt,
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
    # Issue 4580: no Mantaflow. "sim" phase is a no-op (returns sim_seconds=0.0) so
    # bake_all.py and ci harnesses that still request sim-then-render don't break.
    spec = ASSETS[ASSET_KEY]
    folder = out_dir / ASSET_KEY
    folder.mkdir(parents=True, exist_ok=True)

    t0 = time.monotonic()
    sc = common.reset_scene(frame_end=spec["sim_frames"])
    common.setup_ortho_camera(sc)
    common.setup_world(sc, color=(0.018, 0.032, 0.056), strength=0.16)

    if phase == "sim":
        return dict(
            asset=ASSET_KEY,
            faction_id=spec["faction_id"],
            phase="sim",
            resolution=0,
            noise_scale=0,
            sim_seconds=0.0,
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
    _, _, pose_arcs = _build_branching_plasma_arcs(random.Random(SEED + 31))
    _, pose_sparks = _build_weld_sparks(random.Random(SEED + 53))
    _, core_pt = _build_meridian_lights(sc)

    sample_frames = spec["sample_frames"]
    indices = frame_indices if frame_indices is not None else list(range(len(sample_frames)))
    rt0 = time.monotonic()
    for i in indices:
        fr = sample_frames[i]
        sc.frame_set(fr)
        core_pt.data.energy = 45.0 + 260.0 * ARC_INTENSITY_CURVE[i]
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
        resolution=0,
        noise_scale=0,
        tile=tile,
        samples=samples,
        frames=len(indices),
        sim_seconds=0.0,
        render_seconds=round(render_seconds, 2),
        total_seconds=round(time.monotonic() - t0, 2),
        channels=list(spec["channels"]),
    )
