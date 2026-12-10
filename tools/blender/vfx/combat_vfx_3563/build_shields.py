"""Cycles builders for shield_impact_ripple and shield_break_shatter (Issue 3563 Stage 1).

6. shield_impact_ripple:
   High-res Cycles refractive/iridescent concentric energy wave ripple, crisp luminous
   deflection flare, and fine arcing energy tendrils fading cleanly to alpha=0 well inside
   the tile border (never a solid square or dim fog).
7. shield_break_shatter:
   Dramatic 3D faceted hexagonal/polygonal energy-barrier plates fracturing and spinning
   outward in 3D, blinding cyan-white collapse flash, and jagged electrical discharge arcs.
"""

import math
from pathlib import Path
import random
import time

import bpy
from mathutils import Euler, Vector

from . import common as C
from .specs import ASSET_SPECS, FRAMES


def _ease_out(u, k=3.0):
    return (1.0 - math.exp(-k * u)) / (1.0 - math.exp(-k))


def _lerp_rgb(c0, c1, t):
    k = max(0.0, min(1.0, float(t)))
    return (
        c0[0] * (1.0 - k) + c1[0] * k,
        c0[1] * (1.0 - k) + c1[1] * k,
        c0[2] * (1.0 - k) + c1[2] * k,
    )


def _add_ripple_wave_mesh(scene, name, radius, phase, wave_env, rings=24, segs=64, mat=None):
    """Build a sculpted 3D concentric ripple dome mesh so Cycles computes true wave normals."""
    verts = [(0.0, 0.0, 0.16 * wave_env)]
    for ri in range(1, rings + 1):
        rf = ri / float(rings)
        r = rf * radius
        taper = max(0.0, 1.0 - rf * rf)
        ripple = math.sin(rf * 16.0 - phase * 10.0) * 0.14 * taper * wave_env
        dome = 0.16 * taper * wave_env
        for si in range(segs):
            a = (si / float(segs)) * math.tau
            wob = 1.0 + 0.03 * math.sin(a * 6.0 + phase * 3.0)
            verts.append((math.cos(a) * r * wob, math.sin(a) * r * wob, dome + ripple))
    faces = []
    for si in range(segs):
        s2 = (si + 1) % segs
        faces.append((0, 1 + si, 1 + s2))
    for ri in range(1, rings):
        row0 = 1 + (ri - 1) * segs
        row1 = 1 + ri * segs
        for si in range(segs):
            s2 = (si + 1) % segs
            faces.append((row0 + si, row1 + si, row1 + s2, row0 + s2))
    return C.add_mesh_object(scene, name, verts, faces, mat=mat)


def _make_iridescent_ripple_mat(name, u, env):
    """Cycles refractive/iridescent concentric wave shader fading strictly to alpha=0 by r=1.34."""
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")

    geo = nt.nodes.new("ShaderNodeNewGeometry")
    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(geo.outputs["Position"], sep.inputs["Vector"])

    # Compute radial distance r = sqrt(x^2 + y^2)
    x2 = nt.nodes.new("ShaderNodeMath")
    x2.operation = "MULTIPLY"
    nt.links.new(sep.outputs["X"], x2.inputs[0])
    nt.links.new(sep.outputs["X"], x2.inputs[1])
    y2 = nt.nodes.new("ShaderNodeMath")
    y2.operation = "MULTIPLY"
    nt.links.new(sep.outputs["Y"], y2.inputs[0])
    nt.links.new(sep.outputs["Y"], y2.inputs[1])
    r2 = nt.nodes.new("ShaderNodeMath")
    r2.operation = "ADD"
    nt.links.new(x2.outputs[0], r2.inputs[0])
    nt.links.new(y2.outputs[0], r2.inputs[1])
    rad = nt.nodes.new("ShaderNodeMath")
    rad.operation = "SQRT"
    nt.links.new(r2.outputs[0], rad.inputs[0])

    # Strict smooth outer fade to zero by r = 1.32 (border is at 2.0)
    outer_fade = nt.nodes.new("ShaderNodeMapRange")
    outer_fade.interpolation_type = "SMOOTHSTEP"
    outer_fade.clamp = True
    outer_fade.inputs["From Min"].default_value = 0.25 + 0.72 * _ease_out(u, 2.2)
    outer_fade.inputs["From Max"].default_value = min(1.34, 0.55 + 0.85 * _ease_out(u, 2.2))
    outer_fade.inputs["To Min"].default_value = 1.0
    outer_fade.inputs["To Max"].default_value = 0.0
    nt.links.new(rad.outputs[0], outer_fade.inputs["Value"])

    # Concentric wave crests: sin(r * 13.5 - u * 11.0)^2
    r_mul = nt.nodes.new("ShaderNodeMath")
    r_mul.operation = "MULTIPLY"
    r_mul.inputs[1].default_value = 13.5
    nt.links.new(rad.outputs[0], r_mul.inputs[0])
    r_shift = nt.nodes.new("ShaderNodeMath")
    r_shift.operation = "SUBTRACT"
    r_shift.inputs[1].default_value = u * 11.0
    nt.links.new(r_mul.outputs[0], r_shift.inputs[0])
    w_sin = nt.nodes.new("ShaderNodeMath")
    w_sin.operation = "SINE"
    nt.links.new(r_shift.outputs[0], w_sin.inputs[0])
    w_map = nt.nodes.new("ShaderNodeMapRange")
    w_map.clamp = True
    w_map.inputs["From Min"].default_value = -1.0
    w_map.inputs["From Max"].default_value = 1.0
    w_map.inputs["To Min"].default_value = 0.18
    w_map.inputs["To Max"].default_value = 1.0
    nt.links.new(w_sin.outputs[0], w_map.inputs["Value"])

    # Iridescent Fresnel thin-film color shift driven by LayerWeight + wave crest
    lw = nt.nodes.new("ShaderNodeLayerWeight")
    lw.inputs["Blend"].default_value = 0.48
    irid_add = nt.nodes.new("ShaderNodeMath")
    irid_add.operation = "ADD"
    irid_add.use_clamp = True
    nt.links.new(lw.outputs["Fresnel"], irid_add.inputs[0])
    w_half = nt.nodes.new("ShaderNodeMath")
    w_half.operation = "MULTIPLY"
    w_half.inputs[1].default_value = 0.55
    nt.links.new(w_map.outputs["Result"], w_half.inputs[0])
    nt.links.new(w_half.outputs[0], irid_add.inputs[1])

    col_ramp = nt.nodes.new("ShaderNodeValToRGB")
    el = col_ramp.color_ramp.elements
    el[0].position = 0.08
    el[0].color = (0.28, 0.72, 1.0, 1.0)
    el[1].position = 0.92
    el[1].color = (1.0, 0.99, 1.0, 1.0)
    e1 = el.new(0.45)
    e1.color = (0.42, 0.95, 0.96, 1.0)
    e2 = el.new(0.72)
    e2.color = (0.76, 0.86, 1.0, 1.0)
    nt.links.new(irid_add.outputs[0], col_ramp.inputs["Fac"])

    # Refractive glossy/emissive blend
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Roughness"].default_value = 0.10
    if "IOR" in bsdf.inputs:
        bsdf.inputs["IOR"].default_value = 1.48
    if "Transmission Weight" in bsdf.inputs:
        bsdf.inputs["Transmission Weight"].default_value = 0.45
    if "Coat Weight" in bsdf.inputs:
        bsdf.inputs["Coat Weight"].default_value = 0.85
    nt.links.new(col_ramp.outputs["Color"], bsdf.inputs["Base Color"])
    if "Emission Color" in bsdf.inputs:
        nt.links.new(col_ramp.outputs["Color"], bsdf.inputs["Emission Color"])

    em_s = nt.nodes.new("ShaderNodeMath")
    em_s.operation = "MULTIPLY"
    em_s.inputs[1].default_value = float(4.2 * env)
    nt.links.new(w_map.outputs["Result"], em_s.inputs[0])
    if "Emission Strength" in bsdf.inputs:
        nt.links.new(em_s.outputs[0], bsdf.inputs["Emission Strength"])

    # Final alpha = outer_fade * w_map * env * 0.92
    al_1 = nt.nodes.new("ShaderNodeMath")
    al_1.operation = "MULTIPLY"
    nt.links.new(outer_fade.outputs["Result"], al_1.inputs[0])
    nt.links.new(w_map.outputs["Result"], al_1.inputs[1])
    al_2 = nt.nodes.new("ShaderNodeMath")
    al_2.operation = "MULTIPLY"
    al_2.use_clamp = True
    al_2.inputs[1].default_value = float(0.88 * env)
    nt.links.new(al_1.outputs[0], al_2.inputs[0])

    tr = nt.nodes.new("ShaderNodeBsdfTransparent")
    mix = nt.nodes.new("ShaderNodeMixShader")
    nt.links.new(al_2.outputs[0], mix.inputs["Fac"])
    nt.links.new(tr.outputs[0], mix.inputs[1])
    nt.links.new(bsdf.outputs["BSDF"], mix.inputs[2])
    nt.links.new(mix.outputs[0], out.inputs["Surface"])
    return mat


def _jagged_arc(rng, p0, p1, segments=7, rough=0.14):
    """Build a jagged 3D electrical discharge polyline between p0 and p1."""
    v0 = Vector(p0)
    v1 = Vector(p1)
    chord = v1 - v0
    length = max(chord.length, 1e-4)
    side = Vector((-chord.y, chord.x, 0.0)).normalized() if math.hypot(chord.x, chord.y) > 1e-4 else Vector((1.0, 0.0, 0.0))
    pts = [v0]
    for s in range(1, segments):
        t = s / float(segments)
        env = math.sin(t * math.pi)
        off = rng.uniform(-rough, rough) * length * env
        z_off = rng.uniform(-0.08, 0.08) * env
        pts.append(v0.lerp(v1, t) + side * off + Vector((0.0, 0.0, z_off)))
    pts.append(v1)
    return pts


def build_shield_impact_ripple(out_dir, tile=512, samples=32, allow_cpu_selftest=False):
    """Bake 16 RGBA frames for shield_impact_ripple."""
    asset_id = "shield_impact_ripple"
    spec = ASSET_SPECS[asset_id]
    folder = Path(out_dir) / asset_id
    folder.mkdir(parents=True, exist_ok=True)

    started = time.monotonic()
    sc, backend, device_names = C.setup_scene(
        tile=tile,
        samples=samples,
        allow_cpu_selftest=allow_cpu_selftest,
        frame_end=FRAMES,
        ambient_tint=(0.04, 0.09, 0.16),
        ambient_strength=0.12,
        volume_bounces=1,
        transparent_bounces=16,
    )
    C.add_area_light(sc, "ripple_key", (-3.0, 2.4, 5.2), (0.0, 0.0, 0.0), energy=850.0, size=3.4, color=(0.86, 0.98, 1.0))
    C.add_area_light(sc, "ripple_rim", (3.2, -2.0, 4.0), (0.0, 0.0, 0.0), energy=560.0, size=3.0, color=(0.74, 0.80, 1.0))

    rng = random.Random(spec["seed"])
    tendril_specs = []
    for idx in range(16):
        a = (idx / 16.0) * math.tau + rng.uniform(-0.14, 0.14)
        tendril_specs.append({
            "angle": a,
            "reach": rng.uniform(0.95, 1.34),
            "bend": rng.choice((-1.0, 1.0)) * rng.uniform(0.50, 1.20),
            "bevel": rng.uniform(0.014, 0.026),
            "delay": rng.uniform(0.0, 0.16),
            "life": rng.uniform(0.55, 0.94),
            "seed": spec["seed"] + 300 + idx,
        })

    for fi in range(FRAMES):
        u = fi / float(FRAMES - 1)
        frame_objs = []
        frame_mats = []

        # 1. Sculpted 3D refractive/iridescent concentric wave ripple surface
        surf_env = math.sin(min(1.0, (u + 0.06) * 3.6) * math.pi * 0.5) * ((1.0 - 0.58 * u) ** 1.05)
        if surf_env > 0.03:
            m_surf = _make_iridescent_ripple_mat(f"sh_rip_surf_{fi}", u, surf_env)
            frame_mats.append(m_surf)
            surf_rad = min(1.36, 0.58 + 0.80 * _ease_out(u, 2.3))
            frame_objs.append(_add_ripple_wave_mesh(sc, f"sh_rip_dome_{fi}", radius=surf_rad, phase=u, wave_env=surf_env, mat=m_surf))

        # 2. 3 staggered sculpted 3D concentric shockwave rings
        ring_cfgs = (
            (0.00, 1.30, 0.068, 1.00, 6),
            (0.18, 1.18, 0.052, 0.72, 8),
            (0.36, 1.02, 0.042, 0.52, 7),
        )
        for r_idx, (delay, max_r, minor_w, gain, wfreq) in enumerate(ring_cfgs):
            uf = (u - delay) / max(1.0 - delay, 1e-4)
            if uf <= 0.0:
                continue
            r_env = math.sin(min(1.0, (uf + 0.05) * 4.5) * math.pi * 0.5) * (max(0.0, 1.0 - uf) ** 0.72)
            if r_env < 0.02:
                continue
            rad = 0.22 + _ease_out(uf, 2.4) * (max_r - 0.22)
            m_ring = C.make_emissive_tube_mat(
                f"sh_rip_ring_{fi}_{r_idx}",
                color=_lerp_rgb((0.96, 0.99, 1.0), (0.36, 0.88, 1.0), min(1.0, uf * 1.1)),
                strength=9.0 * gain * r_env,
                alpha=min(1.0, 1.18 * gain * r_env),
                edge_power=1.6,
            )
            frame_mats.append(m_ring)
            frame_objs.append(
                C.add_torus_mesh(
                    sc,
                    f"sh_rip_ring_ob_{fi}_{r_idx}",
                    major_r=rad,
                    minor_r=minor_w * (1.15 - 0.45 * uf),
                    maj_segs=64,
                    min_segs=14,
                    location=(0.0, 0.0, 0.22 + 0.03 * r_idx),
                    wobble_amp=0.045,
                    wobble_freq=wfreq,
                    phase=u * 2.8 + r_idx * 1.7,
                    mat=m_ring,
                )
            )

        # 3. Crisp luminous deflection flare at impact point
        flare_env = max(0.0, 1.0 - u / 0.65) ** 1.25
        if flare_env > 0.02:
            m_fl = C.make_radial_glow_disc_mat(
                f"sh_rip_flare_{fi}",
                stops=((0.0, 0.0), (0.35, 0.45), (0.72, 0.94), (0.90, 1.0), (1.0, 1.0)),
                color_inner=(1.0, 1.0, 1.0),
                color_outer=(0.48, 0.92, 1.0),
                strength=12.5 * flare_env,
                noise_amp=0.25,
                noise_scale=5.0,
                noise_w=u * 4.0,
                alpha_gain=1.35 * flare_env,
            )
            frame_mats.append(m_fl)
            r_fl = 0.34 + 0.44 * flare_env
            frame_objs.append(C.add_uv_disc(sc, f"sh_rip_flare_ob_{fi}", r_fl, r_fl, location=(0.0, 0.0, 0.34), segs=44, mat=m_fl))

        # 4. Fine arcing energy tendrils skimming outward across ripple surface
        for idx, td in enumerate(tendril_specs):
            uf = (u - td["delay"]) / max(td["life"] - td["delay"], 1e-4)
            if uf < 0.0 or uf > 1.0:
                continue
            t_env = math.sin(min(1.0, (uf + 0.08) * 3.8) * math.pi * 0.5) * (max(0.0, 1.0 - uf) ** 0.85)
            if t_env < 0.03:
                continue
            t_rng = random.Random(td["seed"] + fi * 17)
            a = td["angle"] + 0.16 * math.sin(u * 4.5 + idx)
            d = Vector((math.cos(a), math.sin(a), 0.0))
            pts = C.bent_spark_path(
                Vector((0.0, 0.0, 0.28)),
                d,
                td["reach"] * (0.32 + 0.68 * _ease_out(uf, 2.8)),
                td["bend"],
                steps=8,
                z_arc=0.08,
                rng=t_rng,
            )
            pts = C.clamp_points_to_domain(pts, limit=1.36)
            m_td = C.make_emissive_tube_mat(
                f"sh_rip_td_{fi}_{idx}",
                color=_lerp_rgb((1.0, 1.0, 1.0), (0.45, 0.90, 1.0), min(1.0, uf * 1.2)),
                strength=9.5 * t_env,
                alpha=min(1.0, 1.2 * t_env),
                edge_power=1.4,
            )
            frame_mats.append(m_td)
            radii = [max(0.10, 1.0 - 0.86 * (k / (len(pts) - 1))) for k in range(len(pts))]
            frame_objs.append(C.add_curve_object(sc, f"sh_rip_td_ob_{fi}_{idx}", pts, bevel=td["bevel"], mat=m_td, radii=radii))

        sc.frame_set(fi + 1)
        sc.render.filepath = str(folder / f"lit_{fi:02d}.png")
        bpy.ops.render.render(write_still=True)

        C.remove_objects_o1(frame_objs)
        C.remove_materials_o1(frame_mats)

    elapsed = time.monotonic() - started
    return {
        "asset_id": asset_id,
        "category": spec["category"],
        "mode": "cpu-selftest" if allow_cpu_selftest else f"{backend.lower()}-full",
        "status": "baked",
        "render_backend": backend,
        "render_devices": device_names,
        "sim_solver": "none",
        "mantaflow_resolution": 0,
        "mantaflow_noise_scale": 0,
        "tile": int(tile),
        "samples": int(samples),
        "frames": FRAMES,
        "key_frames": list(spec["key_frames"]),
        "tendril_count": len(tendril_specs),
        "replaces": list(spec["replaces"]),
        "seconds": round(elapsed, 2),
    }


def _add_beveled_hex_plate(scene, name, radius, thickness, location, rotation, mat_face, mat_rim):
    """Build a 3D faceted beveled hexagonal energy-barrier plate with distinct face & rim materials."""
    n = 6
    inner_r = radius * 0.80
    hz = thickness * 0.5
    verts = []
    # 0..5 top inner, 6..11 top outer, 12..17 bottom outer, 18..23 bottom inner
    for k in range(n):
        a = k * (math.tau / n) + math.pi / 6.0
        ca, sa = math.cos(a), math.sin(a)
        verts.append((ca * inner_r, sa * inner_r, hz))
    for k in range(n):
        a = k * (math.tau / n) + math.pi / 6.0
        ca, sa = math.cos(a), math.sin(a)
        verts.append((ca * radius, sa * radius, hz * 0.45))
    for k in range(n):
        a = k * (math.tau / n) + math.pi / 6.0
        ca, sa = math.cos(a), math.sin(a)
        verts.append((ca * radius, sa * radius, -hz * 0.45))
    for k in range(n):
        a = k * (math.tau / n) + math.pi / 6.0
        ca, sa = math.cos(a), math.sin(a)
        verts.append((ca * inner_r, sa * inner_r, -hz))

    mesh = bpy.data.meshes.new(name)
    faces = []
    mat_indices = []
    # Top and bottom cap (material 0 = crystalline face)
    faces.append((0, 1, 2, 3, 4, 5))
    mat_indices.append(0)
    faces.append((23, 22, 21, 20, 19, 18))
    mat_indices.append(0)
    # Bevel + rim quads (material 1 = glowing fractured energy rim)
    for k in range(n):
        k2 = (k + 1) % n
        faces.append((k, 6 + k, 6 + k2, k2))
        mat_indices.append(1)
        faces.append((6 + k, 12 + k, 12 + k2, 6 + k2))
        mat_indices.append(1)
        faces.append((12 + k, 18 + k, 18 + k2, 12 + k2))
        mat_indices.append(1)

    mesh.from_pydata(verts, [], faces)
    mesh.materials.append(mat_face)
    mesh.materials.append(mat_rim)
    for poly, m_idx in zip(mesh.polygons, mat_indices):
        poly.material_index = m_idx
    mesh.update()

    ob = bpy.data.objects.new(name, mesh)
    scene.collection.objects.link(ob)
    ob.location = tuple(location)
    ob.rotation_euler = Euler(rotation, "XYZ")
    return ob


def _make_barrier_plate_mats(prefix, energy, alpha):
    """Create crystalline translucent face material and hot glowing bevel rim material."""
    # Face: glossy semi-translucent energy crystal that catches 3D specular light as it spins
    mf = bpy.data.materials.new(prefix + "_face")
    mf.use_nodes = True
    nt = mf.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Base Color"].default_value = (0.52, 0.90, 1.0, 1.0)
    bsdf.inputs["Metallic"].default_value = 0.25
    bsdf.inputs["Roughness"].default_value = 0.14
    if "Coat Weight" in bsdf.inputs:
        bsdf.inputs["Coat Weight"].default_value = 0.9
    if "Emission Color" in bsdf.inputs:
        bsdf.inputs["Emission Color"].default_value = (0.42, 0.88, 1.0, 1.0)
    if "Emission Strength" in bsdf.inputs:
        bsdf.inputs["Emission Strength"].default_value = float(2.2 * energy)

    tr = nt.nodes.new("ShaderNodeBsdfTransparent")
    mix = nt.nodes.new("ShaderNodeMixShader")
    mix.inputs["Fac"].default_value = max(0.05, min(1.0, float(alpha * 0.78)))
    nt.links.new(tr.outputs[0], mix.inputs[1])
    nt.links.new(bsdf.outputs["BSDF"], mix.inputs[2])
    nt.links.new(mix.outputs[0], out.inputs["Surface"])

    # Rim: blazing cyan-white fractured edge glow
    mr = bpy.data.materials.new(prefix + "_rim")
    mr.use_nodes = True
    rnt = mr.node_tree
    rnt.nodes.clear()
    rout = rnt.nodes.new("ShaderNodeOutputMaterial")
    em = rnt.nodes.new("ShaderNodeEmission")
    em.inputs["Color"].default_value = (0.88, 0.98, 1.0, 1.0)
    em.inputs["Strength"].default_value = float(8.5 * energy)
    rtr = rnt.nodes.new("ShaderNodeBsdfTransparent")
    rmix = rnt.nodes.new("ShaderNodeMixShader")
    rmix.inputs["Fac"].default_value = max(0.05, min(1.0, float(alpha)))
    rnt.links.new(rtr.outputs[0], rmix.inputs[1])
    rnt.links.new(em.outputs[0], rmix.inputs[2])
    rnt.links.new(rmix.outputs[0], rout.inputs["Surface"])
    return mf, mr


def build_shield_break_shatter(out_dir, tile=512, samples=32, allow_cpu_selftest=False):
    """Bake 16 RGBA frames for shield_break_shatter."""
    asset_id = "shield_break_shatter"
    spec = ASSET_SPECS[asset_id]
    folder = Path(out_dir) / asset_id
    folder.mkdir(parents=True, exist_ok=True)

    started = time.monotonic()
    sc, backend, device_names = C.setup_scene(
        tile=tile,
        samples=samples,
        allow_cpu_selftest=allow_cpu_selftest,
        frame_end=FRAMES,
        ambient_tint=(0.04, 0.08, 0.16),
        ambient_strength=0.14,
        volume_bounces=1,
        transparent_bounces=16,
    )
    C.add_area_light(sc, "shatter_key", (-3.2, 2.4, 5.4), (0.0, 0.0, 0.0), energy=920.0, size=3.4, color=(0.88, 0.98, 1.0))
    C.add_area_light(sc, "shatter_rim", (3.0, -2.4, 4.2), (0.0, 0.0, 0.0), energy=620.0, size=3.0, color=(0.55, 0.85, 1.0))

    rng = random.Random(spec["seed"])

    # 19 interlocking 3D hexagonal barrier plates (center + 6 ring-1 + 12 ring-2)
    hex_r = 0.255
    step_x = hex_r * math.sqrt(3.0)
    step_y = hex_r * 1.5
    axial_coords = [(0, 0)]
    for q in range(-2, 3):
        for r in range(-2, 3):
            if (q, r) == (0, 0):
                continue
            if abs(q) <= 2 and abs(r) <= 2 and abs(q + r) <= 2:
                axial_coords.append((q, r))

    plates = []
    for idx, (q, r) in enumerate(axial_coords):
        x0 = step_x * (q + r * 0.5)
        y0 = step_y * r
        rad_dist = math.hypot(x0, y0)
        if rad_dist > 1e-4:
            out_dir_v = Vector((x0 / rad_dist, y0 / rad_dist, 0.0))
        else:
            ang = rng.uniform(0.0, math.tau)
            out_dir_v = Vector((math.cos(ang), math.sin(ang), 0.0))
        plates.append({
            "pos0": Vector((x0, y0, 0.0)),
            "dir": out_dir_v,
            "ring": max(abs(q), abs(r), abs(q + r)),
            "radius": hex_r * rng.uniform(0.88, 0.96),
            "thick": rng.uniform(0.055, 0.085),
            "burst": rng.uniform(0.32, 0.56) * (0.65 + 0.35 * (max(abs(q), abs(r), abs(q + r)) / 2.0)),
            "vz": rng.uniform(-0.22, 0.32),
            "spin": (rng.uniform(-4.5, 4.5), rng.uniform(-4.5, 4.5), rng.uniform(-3.8, 3.8)),
            "delay": 0.04 * max(abs(q), abs(r), abs(q + r)) + rng.uniform(0.0, 0.06),
            "life": rng.uniform(0.76, 1.0),
        })

    # Pre-select 16 neighbor plate pairs for crackling discharge arcs
    arc_pairs = []
    for i in range(len(plates)):
        for j in range(i + 1, len(plates)):
            d = (plates[i]["pos0"] - plates[j]["pos0"]).length
            if d <= step_x * 1.15:
                arc_pairs.append((i, j))
    rng.shuffle(arc_pairs)
    arc_pairs = arc_pairs[:16]

    for fi in range(FRAMES):
        u = fi / float(FRAMES - 1)
        frame_objs = []
        frame_mats = []

        # 1. Blinding cyan-white collapse flash + shock ring (frames 0..8)
        flash_env = max(0.0, 1.0 - u / 0.56) ** 1.25
        if flash_env > 0.02:
            m_fl = C.make_radial_glow_disc_mat(
                f"sh_brk_fl_{fi}",
                stops=((0.0, 0.0), (0.28, 0.42), (0.65, 0.90), (0.86, 1.0), (1.0, 1.0)),
                color_inner=(1.0, 1.0, 1.0),
                color_outer=(0.45, 0.92, 1.0),
                strength=14.0 * flash_env,
                noise_amp=0.30,
                noise_scale=4.4,
                noise_w=u * 4.5,
                alpha_gain=1.35 * flash_env,
            )
            frame_mats.append(m_fl)
            r_fl = 0.48 + 0.64 * math.sin(min(1.0, (u + 0.08) * 3.8) * math.pi * 0.5)
            frame_objs.append(C.add_uv_disc(sc, f"sh_brk_fl_ob_{fi}", r_fl, r_fl, location=(0.0, 0.0, 0.42), segs=48, mat=m_fl))

            ring_r = 0.34 + _ease_out(min(1.0, u * 1.8), 2.5) * 0.92
            m_ring = C.make_emissive_tube_mat(
                f"sh_brk_ring_{fi}",
                color=(0.82, 0.97, 1.0),
                strength=9.5 * flash_env,
                alpha=min(1.0, 1.15 * flash_env),
                edge_power=1.55,
            )
            frame_mats.append(m_ring)
            frame_objs.append(
                C.add_torus_mesh(
                    sc,
                    f"sh_brk_ring_ob_{fi}",
                    major_r=ring_r,
                    minor_r=0.055 * (0.5 + 0.5 * flash_env),
                    maj_segs=48,
                    min_segs=12,
                    location=(0.0, 0.0, 0.28),
                    wobble_amp=0.05,
                    wobble_freq=6,
                    phase=u * 3.0,
                    mat=m_ring,
                )
            )

        # 2. 19 3D faceted hexagonal plates fracturing & spinning outward
        live_centers = {}
        for idx, pl in enumerate(plates):
            if u > pl["life"]:
                continue
            tu = max(0.0, (u - pl["delay"]) / max(pl["life"] - pl["delay"], 1e-4))
            move = pl["burst"] * _ease_out(tu, 2.2)
            pos = pl["pos0"] + pl["dir"] * move + Vector((0.0, 0.0, pl["vz"] * tu))
            # Keep every plate center + radius comfortably inside 1.44 so peak bbox lands cleanly in 65%-74%
            dist_xy = math.hypot(pos.x, pos.y)
            max_center_r = 1.42 - pl["radius"]
            if dist_xy > max_center_r and dist_xy > 1e-5:
                scale_back = max_center_r / dist_xy
                pos.x *= scale_back
                pos.y *= scale_back
            live_centers[idx] = pos.copy()

            fade = max(0.0, 1.0 - max(0.0, (tu - 0.58) / 0.42)) ** 1.2
            if fade < 0.04:
                continue
            energy = max(0.25, (1.0 - 0.55 * tu)) * fade
            shrink = max(0.32, 1.0 - 0.52 * (tu ** 1.7))
            rot = (pl["spin"][0] * tu, pl["spin"][1] * tu, pl["spin"][2] * tu)

            mf, mr = _make_barrier_plate_mats(f"sh_pl_{fi}_{idx}", energy=energy, alpha=fade)
            frame_mats.extend((mf, mr))
            frame_objs.append(
                _add_beveled_hex_plate(
                    sc,
                    f"sh_hex_{fi}_{idx}",
                    radius=pl["radius"] * shrink,
                    thickness=pl["thick"] * shrink,
                    location=pos,
                    rotation=rot,
                    mat_face=mf,
                    mat_rim=mr,
                )
            )

        # 3. Jagged electrical discharge arcs crackling between separating hex plates
        arc_env = max(0.0, 1.0 - u / 0.86) ** 0.9
        if arc_env > 0.04:
            for a_idx, (p_a, p_b) in enumerate(arc_pairs):
                if p_a not in live_centers or p_b not in live_centers:
                    continue
                # Flicker subsets naturally across frames so arcs crackle authentically
                if (fi + a_idx) % 5 == 4 and u > 0.35:
                    continue
                a_rng = random.Random(spec["seed"] + 800 + fi * 31 + a_idx * 7)
                p0 = live_centers[p_a] + Vector((0.0, 0.0, 0.16))
                p1 = live_centers[p_b] + Vector((0.0, 0.0, 0.16))
                pts = _jagged_arc(a_rng, p0, p1, segments=7, rough=0.18)
                pts = C.clamp_points_to_domain(pts, limit=1.40)
                m_arc = C.make_emissive_tube_mat(
                    f"sh_arc_{fi}_{a_idx}",
                    color=_lerp_rgb((1.0, 1.0, 1.0), (0.42, 0.92, 1.0), min(1.0, u * 1.15)),
                    strength=11.5 * arc_env,
                    alpha=min(1.0, 1.25 * arc_env),
                    edge_power=1.35,
                )
                frame_mats.append(m_arc)
                radii = [0.65 + 0.35 * math.sin((k / 7.0) * math.pi) for k in range(len(pts))]
                frame_objs.append(C.add_curve_object(sc, f"sh_arc_ob_{fi}_{a_idx}", pts, bevel=0.018 * (0.65 + 0.45 * arc_env), mat=m_arc, radii=radii))

        sc.frame_set(fi + 1)
        sc.render.filepath = str(folder / f"lit_{fi:02d}.png")
        bpy.ops.render.render(write_still=True)

        C.remove_objects_o1(frame_objs)
        C.remove_materials_o1(frame_mats)

    elapsed = time.monotonic() - started
    return {
        "asset_id": asset_id,
        "category": spec["category"],
        "mode": "cpu-selftest" if allow_cpu_selftest else f"{backend.lower()}-full",
        "status": "baked",
        "render_backend": backend,
        "render_devices": device_names,
        "sim_solver": "none",
        "mantaflow_resolution": 0,
        "mantaflow_noise_scale": 0,
        "tile": int(tile),
        "samples": int(samples),
        "frames": FRAMES,
        "key_frames": list(spec["key_frames"]),
        "plate_count": len(plates),
        "discharge_arc_pairs": len(arc_pairs),
        "replaces": list(spec["replaces"]),
        "seconds": round(elapsed, 2),
    }
