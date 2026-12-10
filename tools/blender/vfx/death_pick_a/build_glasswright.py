"""The Glasswrights (ithar) Pick A death flipbook builder: death_glasswright_shatter.

Real Cycles raytraced faceted refractive glass/prism shard explosion: 44 sculpted sharp crystal
hull splinters with chromatic R/G/B dispersion Glass BSDFs + pearl specular edge iridescence,
18 razor-sharp diamond caustic light rays, and 140+ glittering faceted micro-shard crystal dust.
NO blurry rainbow fog puff.
"""
from __future__ import annotations

import math
import pathlib
import random
import time

import bmesh
import bpy
from mathutils import Vector

import common
from specs import ASSETS

ASSET_KEY = "death_glasswright_shatter"
SEED = 356204


def _make_dispersive_crystal_material(name: str, emit_base: float = 2.6):
    """True Cycles chromatic dispersion crystal shader: split R/G/B Glass IORs + prismatic Fresnel edge."""
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()

    out = nt.nodes.new("ShaderNodeOutputMaterial")

    # Physically split R, G, B Glass BSDFs at distinct indices of refraction for real rainbow dispersion.
    g_r = nt.nodes.new("ShaderNodeBsdfGlass")
    g_r.inputs["Color"].default_value = (1.0, 0.16, 0.12, 1.0)
    g_r.inputs["Roughness"].default_value = 0.03
    g_r.inputs["IOR"].default_value = 1.48

    g_g = nt.nodes.new("ShaderNodeBsdfGlass")
    g_g.inputs["Color"].default_value = (0.14, 1.0, 0.30, 1.0)
    g_g.inputs["Roughness"].default_value = 0.03
    g_g.inputs["IOR"].default_value = 1.56

    g_b = nt.nodes.new("ShaderNodeBsdfGlass")
    g_b.inputs["Color"].default_value = (0.16, 0.32, 1.0, 1.0)
    g_b.inputs["Roughness"].default_value = 0.03
    g_b.inputs["IOR"].default_value = 1.66

    add_rg = nt.nodes.new("ShaderNodeAddShader")
    nt.links.new(g_r.outputs["BSDF"], add_rg.inputs[0])
    nt.links.new(g_g.outputs["BSDF"], add_rg.inputs[1])

    add_rgb = nt.nodes.new("ShaderNodeAddShader")
    nt.links.new(add_rg.outputs["Shader"], add_rgb.inputs[0])
    nt.links.new(g_b.outputs["BSDF"], add_rgb.inputs[1])

    # Crisp pearl-silver specular coating so shards gleam brightly even against dark space.
    gloss = nt.nodes.new("ShaderNodeBsdfGlossy")
    gloss.inputs["Color"].default_value = (0.94, 0.97, 1.0, 1.0)
    gloss.inputs["Roughness"].default_value = 0.045

    lw = nt.nodes.new("ShaderNodeLayerWeight")
    lw.inputs["Blend"].default_value = 0.28

    mix_spec = nt.nodes.new("ShaderNodeMixShader")
    nt.links.new(lw.outputs["Fresnel"], mix_spec.inputs["Fac"])
    nt.links.new(add_rgb.outputs["Shader"], mix_spec.inputs[1])
    nt.links.new(gloss.outputs["BSDF"], mix_spec.inputs[2])

    # Angle-dependent spectral prism iridescence + stored-light crystal edge emission.
    geo = nt.nodes.new("ShaderNodeNewGeometry")
    dot = nt.nodes.new("ShaderNodeVectorMath")
    dot.operation = "DOT_PRODUCT"
    nt.links.new(geo.outputs["Normal"], dot.inputs[0])
    nt.links.new(geo.outputs["Incoming"], dot.inputs[1])

    abs_dot = nt.nodes.new("ShaderNodeMath")
    abs_dot.operation = "ABSOLUTE"
    nt.links.new(dot.outputs["Value"], abs_dot.inputs[0])

    prism_ramp = nt.nodes.new("ShaderNodeValToRGB")
    els = prism_ramp.color_ramp.elements
    els[0].position = 0.0
    els[0].color = (0.55, 0.28, 1.0, 1.0)   # violet grazing edge
    els[1].position = 0.95
    els[1].color = (0.96, 0.99, 1.0, 1.0)   # pure diamond white core face
    e1 = els.new(0.24)
    e1.color = (0.20, 0.88, 1.0, 1.0)       # cyan dispersion
    e2 = els.new(0.50)
    e2.color = (0.38, 1.0, 0.68, 1.0)       # emerald glasswright interior glow
    e3 = els.new(0.74)
    e3.color = (1.0, 0.78, 0.34, 1.0)       # amber dispersion glint
    nt.links.new(abs_dot.outputs["Value"], prism_ramp.inputs["Fac"])

    em_node = nt.nodes.new("ShaderNodeEmission")
    nt.links.new(prism_ramp.outputs["Color"], em_node.inputs["Color"])

    em_gain = nt.nodes.new("ShaderNodeValue")
    em_gain.name = "CrystalStoredLight"
    em_gain.outputs[0].default_value = float(emit_base)

    em_weight = nt.nodes.new("ShaderNodeMath")
    em_weight.operation = "MULTIPLY_ADD"
    em_weight.inputs[1].default_value = 0.75
    em_weight.inputs[2].default_value = 0.25
    nt.links.new(lw.outputs["Fresnel"], em_weight.inputs[0])

    em_str = nt.nodes.new("ShaderNodeMath")
    em_str.operation = "MULTIPLY"
    nt.links.new(em_weight.outputs["Value"], em_str.inputs[0])
    nt.links.new(em_gain.outputs[0], em_str.inputs[1])
    nt.links.new(em_str.outputs["Value"], em_node.inputs["Strength"])

    final_add = nt.nodes.new("ShaderNodeAddShader")
    nt.links.new(mix_spec.outputs["Shader"], final_add.inputs[0])
    nt.links.new(em_node.outputs["Emission"], final_add.inputs[1])
    nt.links.new(final_add.outputs["Shader"], out.inputs["Surface"])
    return mat, em_gain


def _build_diamond_caustic_ray_mesh(name: str, length: float, half_w: float, half_h: float):
    """Razor-sharp 3D faceted diamond light blade (tapered needle prism, never a blurry round puff)."""
    bm = bmesh.new()
    v_root = bm.verts.new((0.0, 0.0, 0.0))
    v_tip = bm.verts.new((length, 0.0, 0.0))
    px = length * 0.22
    v_top = bm.verts.new((px, half_w, 0.0))
    v_bot = bm.verts.new((px, -half_w, 0.0))
    v_up = bm.verts.new((px, 0.0, half_h))
    v_dn = bm.verts.new((px, 0.0, -half_h))
    for a, b in ((v_top, v_up), (v_up, v_bot), (v_bot, v_dn), (v_dn, v_top)):
        bm.faces.new((v_root, a, b))
        bm.faces.new((v_tip, b, a))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    for poly in me.polygons:
        poly.use_smooth = False
    me.update()
    return me


def _build_crystal_splinters(rng: random.Random):
    """58 sculpted sharp faceted crystal hull slabs & splinters catching real specular + chromatic dispersion."""
    mat, em_gain = _make_dispersive_crystal_material("glasswright_crystal_mat", emit_base=3.2)
    shards = []
    for i in range(58):
        tier = 0 if i < 16 else (1 if i < 38 else 2)
        if tier == 0:
            # Hero blown-apart faceted glass hull slabs.
            length = rng.uniform(0.72, 1.04)
            width = length * rng.uniform(0.55, 0.82)
            thick = width * rng.uniform(0.30, 0.50)
        elif tier == 1:
            length = rng.uniform(0.44, 0.68)
            width = length * rng.uniform(0.48, 0.72)
            thick = width * rng.uniform(0.32, 0.54)
        else:
            length = rng.uniform(0.24, 0.42)
            width = length * rng.uniform(0.44, 0.66)
            thick = width * rng.uniform(0.36, 0.60)

        me = common.build_faceted_shard_mesh(
            f"gw_shard_{i:02d}", rng, length, width, thick, asym=0.42, bevel_width=0.005
        )
        ob = bpy.data.objects.new(f"gw_shard_{i:02d}", me)
        bpy.context.scene.collection.objects.link(ob)
        ob.data.materials.append(mat)

        # Asymmetric shatter burst clusters (fractured hull arcs + scattered splinters).
        ang = math.tau * i / 58.0 + rng.uniform(-0.26, 0.26)
        elev = rng.uniform(-0.34, 0.34)
        ray = Vector((math.cos(ang) * math.cos(elev), math.sin(ang) * math.cos(elev), math.sin(elev)))
        start_r = rng.uniform(0.05, 0.34)
        end_r = rng.uniform(0.70, 1.28) if tier > 0 else rng.uniform(0.55, 1.08)
        rot0 = Vector((rng.uniform(0, math.tau), rng.uniform(0, math.tau), ang))
        spin = Vector((rng.uniform(-4.5, 4.5), rng.uniform(-4.5, 4.5), rng.uniform(-5.2, 5.2)))
        delay = rng.uniform(0.0, 0.12)
        shards.append((ob, ray, start_r, end_r, rot0, spin, delay))

    def pose(t: float):
        # Stored-light brilliance flares at detonation, then settles into crisp refracted crystal glints.
        em_gain.outputs[0].default_value = 1.2 + 5.8 * math.exp(-3.4 * t)
        for ob, ray, start_r, end_r, rot0, spin, delay in shards:
            u = max(0.0, min(1.0, (t - delay * 0.6) / max(0.2, 1.0 - delay * 0.6)))
            drag = (1.0 - math.exp(-2.2 * u)) / (1.0 - math.exp(-2.2))
            rr = start_r + (end_r - start_r) * drag
            # Keep fractured crystal shards solid and readable through the shatter burst.
            sc_k = 0.92 + 0.16 * math.sin(min(1.0, t) * math.pi) - 0.14 * (u ** 2.2)
            ob.location = ray * rr
            ob.rotation_euler = tuple(rot0 + spin * u)
            ob.scale = (max(0.2, sc_k), max(0.2, sc_k), max(0.2, sc_k))

    return [s[0] for s in shards], pose


def _build_diamond_caustic_rays(rng: random.Random):
    """18 razor-sharp faceted diamond caustic light rays stabbing out of the fractured core."""
    palette = (
        (0.96, 0.99, 1.0),
        (0.45, 0.95, 1.0),
        (1.0, 0.84, 0.45),
        (0.76, 0.55, 1.0),
        (0.48, 1.0, 0.78),
    )
    rays = []
    for i in range(24):
        me = _build_diamond_caustic_ray_mesh(
            f"gw_caustic_ray_{i:02d}",
            length=rng.uniform(0.62, 1.10),
            half_w=rng.uniform(0.085, 0.165),
            half_h=rng.uniform(0.042, 0.085),
        )
        ob = bpy.data.objects.new(f"gw_caustic_ray_{i:02d}", me)
        bpy.context.scene.collection.objects.link(ob)
        col = palette[i % len(palette)]
        mat, col_sock, gain_sock, op_sock = common.make_emissive_spark_material(
            f"gw_caustic_mat_{i:02d}", col, strength=14.0
        )
        ob.data.materials.append(mat)
        ang = math.tau * i / 24.0 + rng.uniform(-0.20, 0.20)
        pitch = rng.uniform(-0.28, 0.28)
        life = rng.uniform(0.32, 0.62)
        delay = rng.uniform(0.0, 0.10)
        offset = rng.uniform(0.04, 0.22)
        rays.append((ob, gain_sock, op_sock, ang, pitch, life, delay, offset))

    def pose(t: float):
        for ob, gain_sock, op_sock, ang, pitch, life, delay, offset in rays:
            age = (t - delay) / life
            if age < 0.0 or age > 1.0:
                ob.hide_render = True
                continue
            ob.hide_render = False
            burst = math.sin(min(1.0, age * 3.0) * math.pi * 0.5)
            fade = (1.0 - age) ** 1.4
            dir_v = Vector((math.cos(ang), math.sin(ang), 0.0))
            ob.location = dir_v * (offset + 0.42 * (age ** 1.1))
            ob.rotation_euler = (0.0, pitch, ang)
            ob.scale = (0.45 + 0.75 * burst * (1.0 - 0.35 * age), 0.35 + 0.85 * fade, 0.35 + 0.85 * fade)
            gain_sock.default_value = 3.5 + 16.0 * fade
            op_sock.default_value = max(0.0, min(1.0, 0.92 * fade))

    return [r[0] for r in rays], pose


def _build_micro_shard_dust(rng: random.Random):
    """140 glittering tiny 3D faceted crystal dust chips spinning outward in bright prismatic sprays."""
    palette = (
        (1.0, 1.0, 1.0),
        (0.50, 0.95, 1.0),
        (1.0, 0.84, 0.42),
        (0.74, 0.54, 1.0),
        (0.45, 1.0, 0.76),
    )
    mats = []
    for idx, col in enumerate(palette):
        mat, _, gain_sock, op_sock = common.make_emissive_spark_material(f"gw_dust_mat_{idx}", col, strength=10.0)
        mats.append((mat, gain_sock, op_sock))

    chips = []
    # Shared small faceted octahedral crystal geometry.
    bm = bmesh.new()
    bmesh.ops.create_icosphere(bm, subdivisions=1, radius=1.0)
    for v in bm.verts:
        v.co.x *= 1.55
        v.co.y *= 0.85
        v.co.z *= 0.42
    base_me = bpy.data.meshes.new("gw_micro_chip_mesh")
    bm.to_mesh(base_me)
    bm.free()
    for poly in base_me.polygons:
        poly.use_smooth = False

    for i in range(180):
        ob = bpy.data.objects.new(f"gw_dust_{i:03d}", base_me)
        bpy.context.scene.collection.objects.link(ob)
        ob.data.materials.append(mats[i % len(mats)][0])
        ang = rng.uniform(0.0, math.tau)
        elev = rng.uniform(-0.35, 0.35)
        ray = Vector((math.cos(ang) * math.cos(elev), math.sin(ang) * math.cos(elev), math.sin(elev)))
        start_r = rng.uniform(0.06, 0.44)
        end_r = rng.uniform(0.62, 1.32)
        rad = rng.uniform(0.026, 0.058)
        phase = rng.uniform(0.0, math.tau)
        spin = Vector((rng.uniform(-9.0, 9.0), rng.uniform(-9.0, 9.0), rng.uniform(-9.0, 9.0)))
        delay = rng.uniform(0.0, 0.14)
        chips.append((ob, ray, start_r, end_r, rad, phase, spin, delay))

    def pose(t: float):
        for idx, (_, gain_sock, op_sock) in enumerate(mats):
            gain_sock.default_value = 3.5 + 11.5 * ((1.0 - t) ** 0.85)
            op_sock.default_value = max(0.08, (1.0 - t) ** 0.65)
        for idx, (ob, ray, start_r, end_r, rad, phase, spin, delay) in enumerate(chips):
            u = max(0.0, min(1.0, (t - delay) / max(0.2, 1.0 - delay)))
            drag = (1.0 - math.exp(-2.1 * u)) / (1.0 - math.exp(-2.1))
            ob.location = ray * (start_r + (end_r - start_r) * drag)
            ob.rotation_euler = tuple(spin * (0.2 + u))
            glint = 0.55 + 0.75 * abs(math.sin(phase + t * 18.0 + idx * 0.5))
            s = rad * glint * (1.0 - 0.38 * u)
            ob.scale = (s, s, s)

    return [c[0] for c in chips], pose


def build_scene_for_inspection():
    sc = common.reset_scene(frame_end=16)
    common.setup_ortho_camera(sc)
    common.setup_world(sc, color=(0.05, 0.06, 0.085), strength=0.30)

    shards, pose_shards = _build_crystal_splinters(random.Random(SEED + 1))
    rays, pose_rays = _build_diamond_caustic_rays(random.Random(SEED + 2))
    dust, pose_dust = _build_micro_shard_dust(random.Random(SEED + 3))

    # Multi-tinted studio lights so the dispersive refractive glass catches real rainbow speculars!
    l_key = common.add_area_light(sc, "gw_pearl_key", (-3.0, 2.5, 4.6), energy=1200.0, size=3.2, color=(0.96, 0.99, 1.0))
    l_cyan = common.add_area_light(sc, "gw_cyan_rim", (3.2, 1.6, 2.4), energy=950.0, size=2.8, color=(0.25, 0.92, 1.0))
    l_amber = common.add_area_light(sc, "gw_amber_rim", (-2.6, -2.8, 2.2), energy=850.0, size=2.8, color=(1.0, 0.76, 0.30))
    l_violet = common.add_area_light(sc, "gw_violet_rim", (2.4, -2.6, 2.8), energy=820.0, size=2.8, color=(0.68, 0.36, 1.0))
    l_core = common.add_point_light(sc, "gw_stored_core", (0.0, 0.0, 0.45), energy=520.0, radius=0.18, color=(0.95, 0.99, 1.0))

    def pose_all(i: int):
        t = i / 15.0
        l_core.data.energy = max(45.0, 640.0 * math.exp(-3.2 * t))
        pose_shards(t)
        pose_rays(t)
        pose_dust(t)

    return dict(
        scene=sc, shards=shards, rays=rays, dust=dust,
        lights=[l_key, l_cyan, l_amber, l_violet, l_core], pose=pose_all,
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
    if phase == "sim":
        return dict(asset=ASSET_KEY, faction_id=spec["faction_id"], phase="sim", skipped="cycles_raytraced_glass")

    t0 = time.monotonic()
    folder = out_dir / ASSET_KEY
    folder.mkdir(parents=True, exist_ok=True)
    ctx = build_scene_for_inspection()
    sc = ctx["scene"]
    backend, devices = common.setup_cycles(
        sc, tile, cpu=cpu, samples=samples, denoise=spec["use_denoising"],
        max_bounces=10, glossy_bounces=6, transmission_bounces=10, transparent_max_bounces=20,
        volume_bounces=0, seed=SEED,
    )
    # Keep glass silhouettes solid in alpha so refractive crystal panes read cleanly over dark space.
    sc.cycles.film_transparent_glass = False

    indices = frame_indices if frame_indices is not None else list(range(16))
    rt0 = time.monotonic()
    for i in indices:
        sc.frame_set(i + 1)
        ctx["pose"](i)
        sc.render.filepath = str(folder / f"lit_{i:02d}.png")
        bpy.ops.render.render(write_still=True)
        common.render_mesh_aux_passes(
            sc, folder, i, spec["channels"],
            solid_objects=ctx["shards"],
            volume_objects=ctx["rays"] + ctx["dust"],
        )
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
