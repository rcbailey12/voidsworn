"""Shared Blender 4.5 Cycles utilities for Issue 3563 Stage 1 combat VFX builders.

Enforces:
  - Strict OPTIX/CUDA GPU selection using bpy.context.preferences.addons.get("cycles")
    (refuses silent CPU fallback; explicit --cpu-selftest only for isolated TEMP tests).
  - Isolated TEMP working directory during Mantaflow sims so waveletNoiseTile.bin never
    dirties the repo checkout.
  - O(1) direct per-frame object and data-block cleanup (never global purge_unused_data).
  - Module-top mathutils imports (Euler, Vector) with zero inline loop imports.
"""

from contextlib import contextmanager
import math
import os
from pathlib import Path
import random
import tempfile

import bpy
from mathutils import Euler, Vector

DOMAIN = 4.0
HALF_DOMAIN = DOMAIN * 0.5
SAFE_LIMIT = 1.68


@contextmanager
def isolated_temp_cwd(prefix="manta_cwd_3563_"):
    """Switch process CWD to a fresh TEMP directory so Mantaflow noise files stay off-repo."""
    prev_cwd = os.getcwd()
    with tempfile.TemporaryDirectory(prefix=prefix) as td:
        os.chdir(td)
        try:
            yield Path(td)
        finally:
            os.chdir(prev_cwd)


def configure_cycles_device(scene, allow_cpu_selftest=False):
    """Select OPTIX or CUDA GPU for Cycles, refusing silent CPU fallback."""
    if allow_cpu_selftest:
        scene.cycles.device = "CPU"
        return "CPU", ["CPU"]

    addon = bpy.context.preferences.addons.get("cycles")
    if addon is None:
        raise RuntimeError(
            "Cycles addon is not enabled or available in this Blender environment; "
            "cannot configure GPU backend"
        )
    prefs = addon.preferences
    for backend in ("OPTIX", "CUDA"):
        try:
            prefs.compute_device_type = backend
            prefs.get_devices()
            devices = [d for d in prefs.devices if d.type == backend]
            if devices:
                for dev in prefs.devices:
                    dev.use = dev.type == backend
                scene.cycles.device = "GPU"
                names = [d.name for d in devices]
                print(f"CYCLES_GPU backend={backend} devices={names}", flush=True)
                return backend, names
        except Exception:
            continue

    raise RuntimeError(
        "OPTIX or CUDA GPU required for combat_vfx_3563 bake "
        "(silent CPU fallback is disabled; use --cpu-selftest only in isolated TEMP tests)"
    )


def setup_scene(
    tile=512,
    samples=32,
    allow_cpu_selftest=False,
    frame_end=16,
    ortho_scale=DOMAIN,
    ambient_tint=(0.06, 0.08, 0.14),
    ambient_strength=0.14,
    volume_bounces=2,
    transparent_bounces=14,
):
    """Create a clean Cycles orthographic top-down scene for flipbook cell rendering."""
    bpy.ops.wm.read_factory_settings(use_empty=True)
    sc = bpy.context.scene
    sc.frame_start = 1
    sc.frame_end = frame_end
    sc.render.fps = 30
    sc.gravity = (0.0, 0.0, 0.0)

    sc.render.engine = "CYCLES"
    sc.cycles.samples = int(samples)
    sc.cycles.use_denoising = (not allow_cpu_selftest) and int(samples) >= 8
    sc.cycles.use_adaptive_sampling = not allow_cpu_selftest
    if not allow_cpu_selftest:
        sc.cycles.adaptive_threshold = 0.02
    sc.cycles.max_bounces = 4 if not allow_cpu_selftest else 2
    sc.cycles.diffuse_bounces = 2 if not allow_cpu_selftest else 1
    sc.cycles.glossy_bounces = 2 if not allow_cpu_selftest else 1
    sc.cycles.transmission_bounces = 2 if not allow_cpu_selftest else 1
    sc.cycles.volume_bounces = int(volume_bounces) if not allow_cpu_selftest else 0
    sc.cycles.transparent_max_bounces = int(transparent_bounces)
    sc.cycles.volume_step_rate = 0.55 if not allow_cpu_selftest else 1.8
    sc.cycles.volume_max_steps = 256 if not allow_cpu_selftest else 64

    backend, device_names = configure_cycles_device(sc, allow_cpu_selftest=allow_cpu_selftest)

    sc.render.resolution_x = int(tile)
    sc.render.resolution_y = int(tile)
    sc.render.resolution_percentage = 100
    sc.render.film_transparent = True
    sc.render.image_settings.file_format = "PNG"
    sc.render.image_settings.color_mode = "RGBA"
    sc.render.image_settings.color_depth = "8"
    sc.view_settings.view_transform = "Standard"
    sc.view_settings.look = "None"
    sc.view_settings.exposure = 0.0
    sc.view_settings.gamma = 1.0

    world = bpy.data.worlds.new("vfx_space_world")
    world.use_nodes = True
    bg = world.node_tree.nodes["Background"]
    bg.inputs[0].default_value = (ambient_tint[0], ambient_tint[1], ambient_tint[2], 1.0)
    bg.inputs[1].default_value = float(ambient_strength)
    sc.world = world

    cam_data = bpy.data.cameras.new("vfx_ortho_cam")
    cam_data.type = "ORTHO"
    cam_data.ortho_scale = float(ortho_scale)
    cam_data.clip_start = 0.1
    cam_data.clip_end = 50.0
    cam = bpy.data.objects.new("vfx_ortho_cam", cam_data)
    sc.collection.objects.link(cam)
    cam.location = (0.0, 0.0, 10.0)
    cam.rotation_euler = Euler((0.0, 0.0, 0.0), "XYZ")
    sc.camera = cam
    return sc, backend, device_names


def add_area_light(scene, name, location, target=(0.0, 0.0, 0.0), energy=600.0, size=3.5, color=(1.0, 1.0, 1.0)):
    """Add an aimed Cycles area light for volumetric/shard rim and key lighting."""
    ld = bpy.data.lights.new(name, "AREA")
    ld.energy = float(energy)
    ld.size = float(size)
    ld.color = (color[0], color[1], color[2])
    ob = bpy.data.objects.new(name, ld)
    scene.collection.objects.link(ob)
    ob.location = tuple(location)
    direction = Vector(target) - Vector(location)
    ob.rotation_euler = direction.to_track_quat("-Z", "Y").to_euler()
    return ob


def remove_objects_o1(objs):
    """Directly unlink objects and free orphaned MESH/CURVE/META/LIGHT data blocks in O(1)."""
    for ob in objs:
        if ob is None:
            continue
        data = ob.data
        if ob.name in bpy.data.objects:
            bpy.data.objects.remove(ob, do_unlink=True)
        if data is not None and data.users == 0:
            id_type = getattr(data, "id_type", "")
            if id_type == "MESH":
                bpy.data.meshes.remove(data)
            elif id_type == "CURVE":
                bpy.data.curves.remove(data)
            elif id_type == "META":
                bpy.data.metaballs.remove(data)
            elif id_type == "LIGHT":
                bpy.data.lights.remove(data)


def remove_materials_o1(mats):
    """Directly remove temporary per-frame materials once no object references them."""
    for mat in mats:
        if mat is not None and mat.users == 0 and mat.name in bpy.data.materials:
            bpy.data.materials.remove(mat)


def add_mesh_object(scene, name, verts, faces, mat=None, location=(0.0, 0.0, 0.0), rotation=(0.0, 0.0, 0.0), scale=(1.0, 1.0, 1.0)):
    """Create and link a custom 3D mesh object cleanly without scene ops overhead."""
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(verts, [], faces)
    mesh.update()
    ob = bpy.data.objects.new(name, mesh)
    scene.collection.objects.link(ob)
    ob.location = tuple(location)
    ob.rotation_euler = Euler(rotation, "XYZ")
    ob.scale = tuple(scale)
    if mat is not None:
        mesh.materials.append(mat)
    return ob


def add_curve_object(scene, name, pts, bevel, mat, cyclic=False, radii=None, bevel_res=2):
    """Create a 3D beveled spline curve object for sparks, plasma filaments, or shock arcs."""
    cu = bpy.data.curves.new(name, "CURVE")
    cu.dimensions = "3D"
    cu.bevel_depth = float(bevel)
    cu.bevel_resolution = int(bevel_res)
    cu.use_fill_caps = True
    sp = cu.splines.new("POLY")
    sp.points.add(len(pts) - 1)
    for i, pt in enumerate(pts):
        sp.points[i].co = (float(pt[0]), float(pt[1]), float(pt[2]), 1.0)
        if radii is not None:
            sp.points[i].radius = float(radii[i])
        else:
            sp.points[i].radius = max(0.08, 1.0 - 0.85 * (i / max(1, len(pts) - 1)))
    sp.use_cyclic_u = bool(cyclic)
    ob = bpy.data.objects.new(name, cu)
    scene.collection.objects.link(ob)
    if mat is not None:
        cu.materials.append(mat)
    return ob


def add_box_domain_mesh(scene, name, size_xyz, location=(0.0, 0.0, 0.0), rotation=(0.0, 0.0, 0.0), mat=None):
    """Build a closed 3D box mesh (for procedural Cycles volume shaders) with no bpy.ops."""
    hx, hy, hz = size_xyz[0] * 0.5, size_xyz[1] * 0.5, size_xyz[2] * 0.5
    verts = [
        (-hx, -hy, -hz), (hx, -hy, -hz), (hx, hy, -hz), (-hx, hy, -hz),
        (-hx, -hy, hz), (hx, -hy, hz), (hx, hy, hz), (-hx, hy, hz),
    ]
    faces = [
        (0, 3, 2, 1),
        (4, 5, 6, 7),
        (0, 1, 5, 4),
        (1, 2, 6, 5),
        (2, 3, 7, 6),
        (3, 0, 4, 7),
    ]
    return add_mesh_object(scene, name, verts, faces, mat=mat, location=location, rotation=rotation)


def add_icosa_mesh(scene, name, radius=1.0, location=(0.0, 0.0, 0.0), scale=(1.0, 1.0, 1.0), rotation=(0.0, 0.0, 0.0), mat=None, jitter=0.0, rng=None):
    """Build a 3D geodesic icosahedron (optionally jittered for organic shards or plumes)."""
    phi = (1.0 + math.sqrt(5.0)) * 0.5
    raw_verts = [
        (-1, phi, 0), (1, phi, 0), (-1, -phi, 0), (1, -phi, 0),
        (0, -1, phi), (0, 1, phi), (0, -1, -phi), (0, 1, -phi),
        (phi, 0, -1), (phi, 0, 1), (-phi, 0, -1), (-phi, 0, 1),
    ]
    norm = math.sqrt(1.0 + phi * phi)
    verts = []
    for vx, vy, vz in raw_verts:
        k = radius / norm
        if jitter > 0.0 and rng is not None:
            k *= 1.0 + rng.uniform(-jitter, jitter)
        verts.append((vx * k, vy * k, vz * k))
    faces = [
        (0, 11, 5), (0, 5, 1), (0, 1, 7), (0, 7, 10), (0, 10, 11),
        (1, 5, 9), (5, 11, 4), (11, 10, 2), (10, 7, 6), (7, 1, 8),
        (3, 9, 4), (3, 4, 2), (3, 2, 6), (3, 6, 8), (3, 8, 9),
        (4, 9, 5), (2, 4, 11), (6, 2, 10), (8, 6, 7), (9, 8, 1),
    ]
    return add_mesh_object(scene, name, verts, faces, mat=mat, location=location, rotation=rotation, scale=scale)


def add_shard_prism(scene, name, length, width, thickness, location, rotation, mat, rng):
    """Create a sharp, faceted 3D jagged spall/slag shard mesh."""
    hl = length * 0.5
    hw = width * 0.5
    ht = thickness * 0.5
    tip_skew = rng.uniform(-0.22, 0.22) * width
    mid_y = rng.uniform(-0.15, 0.15) * length
    verts = [
        (tip_skew, hl, 0.0),
        (-hw * rng.uniform(0.75, 1.15), mid_y, ht),
        (hw * rng.uniform(0.75, 1.15), mid_y, ht * 0.8),
        (hw * rng.uniform(0.70, 1.10), mid_y - 0.12 * length, -ht),
        (-hw * rng.uniform(0.70, 1.10), mid_y - 0.12 * length, -ht * 0.85),
        (-tip_skew * 0.6, -hl, 0.0),
    ]
    faces = [
        (0, 1, 2), (0, 2, 3), (0, 3, 4), (0, 4, 1),
        (5, 2, 1), (5, 3, 2), (5, 4, 3), (5, 1, 4),
    ]
    return add_mesh_object(scene, name, verts, faces, mat=mat, location=location, rotation=rotation)


def add_uv_disc(scene, name, radius_x, radius_y, location=(0.0, 0.0, 0.0), rotation=(0.0, 0.0, 0.0), segs=48, mat=None):
    """Build a radial fan disc in XY with clean center-to-rim geometry."""
    verts = [(0.0, 0.0, 0.0)]
    for i in range(segs):
        a = (i / float(segs)) * math.tau
        verts.append((math.cos(a) * radius_x, math.sin(a) * radius_y, 0.0))
    faces = [(0, 1 + i, 1 + ((i + 1) % segs)) for i in range(segs)]
    return add_mesh_object(scene, name, verts, faces, mat=mat, location=location, rotation=rotation)


def add_torus_mesh(scene, name, major_r, minor_r, maj_segs=48, min_segs=14, location=(0.0, 0.0, 0.0), rotation=(0.0, 0.0, 0.0), scale=(1.0, 1.0, 1.0), wobble_amp=0.0, wobble_freq=5, phase=0.0, mat=None):
    """Build a sculpted 3D torus/ring mesh with optional organic harmonic displacement."""
    verts = []
    faces = []
    for i in range(maj_segs):
        u = (i / float(maj_segs)) * math.tau
        r_mod = major_r * (
            1.0
            + wobble_amp * math.sin(u * wobble_freq + phase)
            + wobble_amp * 0.45 * math.cos(u * (wobble_freq + 3) - phase * 1.3)
        )
        cu, su = math.cos(u), math.sin(u)
        for j in range(min_segs):
            v = (j / float(min_segs)) * math.tau
            cv, sv = math.cos(v), math.sin(v)
            rr = r_mod + minor_r * cv
            verts.append((rr * cu, rr * su, minor_r * sv))
    for i in range(maj_segs):
        i2 = (i + 1) % maj_segs
        for j in range(min_segs):
            j2 = (j + 1) % min_segs
            a = i * min_segs + j
            b = i2 * min_segs + j
            c = i2 * min_segs + j2
            d = i * min_segs + j2
            faces.append((a, b, c, d))
    return add_mesh_object(scene, name, verts, faces, mat=mat, location=location, rotation=rotation, scale=scale)


def bent_spark_path(origin, direction, length, bend, steps=8, z_arc=0.0, rng=None):
    """Curved 3D spark or filament path starting at origin (never a straight stick)."""
    rng = rng or random
    d = Vector(direction).normalized()
    side = Vector((-d.y, d.x, 0.0))
    pts = [Vector(origin)]
    ang = 0.0
    pos = Vector(origin)
    for i in range(1, steps + 1):
        frac = i / float(steps)
        ang += (bend / steps) * (0.75 + 0.5 * rng.random())
        step = (d * math.cos(ang) + side * math.sin(ang)) * (length / steps)
        pos = pos + step
        z_off = z_arc * math.sin(frac * math.pi)
        pts.append(Vector((pos.x, pos.y, pos.z + z_off)))
    return pts


def clamp_points_to_domain(pts, limit=SAFE_LIMIT):
    """Clamp 3D polyline points cleanly inside [-limit, limit] XY so nothing clips borders."""
    out = []
    for p in pts:
        vx = max(-limit, min(limit, float(p[0])))
        vy = max(-limit, min(limit, float(p[1])))
        vz = float(p[2])
        out.append(Vector((vx, vy, vz)))
    return out


# ------------------------------------------------------------------ Reusable Cycles Shaders

def make_emissive_tube_mat(name, color=(1.0, 0.85, 0.45), strength=6.0, alpha=1.0, edge_power=1.6):
    """Softly Fresnel-feathered emissive material for sparks, arcs, filaments, and rings."""
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    lw = nt.nodes.new("ShaderNodeLayerWeight")
    lw.inputs["Blend"].default_value = 0.45
    inv = nt.nodes.new("ShaderNodeMath")
    inv.operation = "SUBTRACT"
    inv.inputs[0].default_value = 1.0
    pw = nt.nodes.new("ShaderNodeMath")
    pw.operation = "POWER"
    pw.inputs[1].default_value = float(edge_power)
    mul = nt.nodes.new("ShaderNodeMath")
    mul.operation = "MULTIPLY"
    mul.use_clamp = True
    mul.inputs[1].default_value = float(alpha)

    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Color"].default_value = (color[0], color[1], color[2], 1.0)
    em.inputs["Strength"].default_value = float(strength)
    tr = nt.nodes.new("ShaderNodeBsdfTransparent")
    mix = nt.nodes.new("ShaderNodeMixShader")

    nt.links.new(lw.outputs["Facing"], inv.inputs[1])
    nt.links.new(inv.outputs[0], pw.inputs[0])
    nt.links.new(pw.outputs[0], mul.inputs[0])
    nt.links.new(mul.outputs[0], mix.inputs["Fac"])
    nt.links.new(tr.outputs[0], mix.inputs[1])
    nt.links.new(em.outputs[0], mix.inputs[2])
    nt.links.new(mix.outputs[0], out.inputs["Surface"])
    return mat


def make_molten_shard_mat(name, base_color=(0.35, 0.30, 0.28), emit_color=(1.0, 0.72, 0.28), emit_strength=4.5, metallic=0.82, roughness=0.35):
    """Metallic PBR shard material with glowing molten edge/core emission."""
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Base Color"].default_value = (base_color[0], base_color[1], base_color[2], 1.0)
    bsdf.inputs["Metallic"].default_value = float(metallic)
    bsdf.inputs["Roughness"].default_value = float(roughness)
    if "Emission Color" in bsdf.inputs:
        bsdf.inputs["Emission Color"].default_value = (emit_color[0], emit_color[1], emit_color[2], 1.0)
    if "Emission Strength" in bsdf.inputs:
        bsdf.inputs["Emission Strength"].default_value = float(emit_strength)
    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])
    return mat


def make_volumetric_cloud_mat(
    name,
    density_scale=4.5,
    smoke_color=(0.24, 0.22, 0.26),
    emit_inner=(1.0, 0.94, 0.78),
    emit_outer=(1.0, 0.34, 0.05),
    emit_strength=5.0,
    noise_scale=3.2,
    noise_w=0.0,
    radial_falloff=1.35,
    heat_bias=0.45,
):
    """3D Cycles Principled Volume material inside a unit-mapped bounding box with radial feathering.

    Evaluates Generated coords (0..1) centered to (-1..1), applies 4D procedural turbulence,
    and smoothly feathers density to zero well before the box walls so zero hard edges occur.
    """
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    vol = nt.nodes.new("ShaderNodeVolumePrincipled")

    tc = nt.nodes.new("ShaderNodeTexCoord")
    # Center Generated (0..1) -> (-1..1)
    vec_sub = nt.nodes.new("ShaderNodeVectorMath")
    vec_sub.operation = "SUBTRACT"
    vec_sub.inputs[1].default_value = (0.5, 0.5, 0.5)
    vec_mul = nt.nodes.new("ShaderNodeVectorMath")
    vec_mul.operation = "SCALE"
    vec_mul.inputs["Scale"].default_value = 2.0
    nt.links.new(tc.outputs["Generated"], vec_sub.inputs[0])
    nt.links.new(vec_sub.outputs["Vector"], vec_mul.inputs[0])

    # Radial distance in local unit sphere
    vec_len = nt.nodes.new("ShaderNodeVectorMath")
    vec_len.operation = "LENGTH"
    nt.links.new(vec_mul.outputs["Vector"], vec_len.inputs[0])

    # 4D procedural turbulence
    noise = nt.nodes.new("ShaderNodeTexNoise")
    noise.noise_dimensions = "4D"
    noise.inputs["Scale"].default_value = float(noise_scale)
    noise.inputs["Detail"].default_value = 5.0
    noise.inputs["Roughness"].default_value = 0.62
    noise.inputs["W"].default_value = float(noise_w)
    nt.links.new(vec_mul.outputs["Vector"], noise.inputs["Vector"])

    # Warp radial distance slightly by noise so edges billow organically
    n_warp = nt.nodes.new("ShaderNodeMapRange")
    n_warp.inputs["From Min"].default_value = 0.2
    n_warp.inputs["From Max"].default_value = 0.8
    n_warp.inputs["To Min"].default_value = -0.26
    n_warp.inputs["To Max"].default_value = 0.22
    nt.links.new(noise.outputs["Fac"], n_warp.inputs["Value"])

    r_warped = nt.nodes.new("ShaderNodeMath")
    r_warped.operation = "ADD"
    nt.links.new(vec_len.outputs["Value"], r_warped.inputs[0])
    nt.links.new(n_warp.outputs["Result"], r_warped.inputs[1])

    # Smooth radial mask: 1 at core -> 0 by radius 0.92 (strictly inside box)
    rad_mask = nt.nodes.new("ShaderNodeMapRange")
    rad_mask.interpolation_type = "SMOOTHSTEP"
    rad_mask.clamp = True
    rad_mask.inputs["From Min"].default_value = 0.12
    rad_mask.inputs["From Max"].default_value = 0.92
    rad_mask.inputs["To Min"].default_value = 1.0
    rad_mask.inputs["To Max"].default_value = 0.0
    nt.links.new(r_warped.outputs[0], rad_mask.inputs["Value"])

    rad_pow = nt.nodes.new("ShaderNodeMath")
    rad_pow.operation = "POWER"
    rad_pow.inputs[1].default_value = float(radial_falloff)
    nt.links.new(rad_mask.outputs["Result"], rad_pow.inputs[0])

    # Multiply by internal wisps from noise
    wisp = nt.nodes.new("ShaderNodeMapRange")
    wisp.clamp = True
    wisp.inputs["From Min"].default_value = 0.28
    wisp.inputs["From Max"].default_value = 0.78
    wisp.inputs["To Min"].default_value = 0.22
    wisp.inputs["To Max"].default_value = 1.0
    nt.links.new(noise.outputs["Fac"], wisp.inputs["Value"])

    dens_raw = nt.nodes.new("ShaderNodeMath")
    dens_raw.operation = "MULTIPLY"
    nt.links.new(rad_pow.outputs[0], dens_raw.inputs[0])
    nt.links.new(wisp.outputs["Result"], dens_raw.inputs[1])

    dens_out = nt.nodes.new("ShaderNodeMath")
    dens_out.operation = "MULTIPLY"
    dens_out.inputs[1].default_value = float(density_scale)
    nt.links.new(dens_raw.outputs[0], dens_out.inputs[0])

    # Hot core emission concentrated toward center
    core_mask = nt.nodes.new("ShaderNodeMapRange")
    core_mask.interpolation_type = "SMOOTHSTEP"
    core_mask.clamp = True
    core_mask.inputs["From Min"].default_value = 0.0
    core_mask.inputs["From Max"].default_value = float(heat_bias)
    core_mask.inputs["To Min"].default_value = 1.0
    core_mask.inputs["To Max"].default_value = 0.0
    nt.links.new(r_warped.outputs[0], core_mask.inputs["Value"])

    heat_fac = nt.nodes.new("ShaderNodeMath")
    heat_fac.operation = "MULTIPLY"
    nt.links.new(core_mask.outputs["Result"], heat_fac.inputs[0])
    nt.links.new(wisp.outputs["Result"], heat_fac.inputs[1])

    ramp = nt.nodes.new("ShaderNodeValToRGB")
    el = ramp.color_ramp.elements
    el[0].position = 0.05
    el[0].color = (emit_outer[0], emit_outer[1], emit_outer[2], 1.0)
    el[1].position = 0.92
    el[1].color = (emit_inner[0], emit_inner[1], emit_inner[2], 1.0)
    nt.links.new(heat_fac.outputs[0], ramp.inputs["Fac"])

    em_mul = nt.nodes.new("ShaderNodeMath")
    em_mul.operation = "MULTIPLY"
    em_mul.inputs[1].default_value = float(emit_strength)
    nt.links.new(heat_fac.outputs[0], em_mul.inputs[0])

    vol.inputs["Color"].default_value = (smoke_color[0], smoke_color[1], smoke_color[2], 1.0)
    vol.inputs["Anisotropy"].default_value = 0.25
    nt.links.new(dens_out.outputs[0], vol.inputs["Density"])
    nt.links.new(ramp.outputs["Color"], vol.inputs["Emission Color"])
    nt.links.new(em_mul.outputs[0], vol.inputs["Emission Strength"])
    nt.links.new(vol.outputs["Volume"], out.inputs["Volume"])
    return mat


def make_radial_glow_disc_mat(name, stops, color_inner=(1.0, 0.98, 0.94), color_outer=(0.45, 0.85, 1.0), strength=6.0, noise_amp=0.35, noise_scale=4.5, noise_w=0.0, alpha_gain=1.35):
    """Feathered emissive radial flare/halo disc that fades strictly to alpha=0 at rim."""
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")

    tc = nt.nodes.new("ShaderNodeTexCoord")
    gr = nt.nodes.new("ShaderNodeTexGradient")
    gr.gradient_type = "SPHERICAL"
    nt.links.new(tc.outputs["Object"], gr.inputs["Vector"])

    ramp = nt.nodes.new("ShaderNodeValToRGB")
    els = ramp.color_ramp.elements
    sorted_stops = sorted(stops)
    els[0].position = sorted_stops[0][0]
    els[0].color = (sorted_stops[0][1],) * 3 + (1.0,)
    els[1].position = sorted_stops[-1][0]
    els[1].color = (sorted_stops[-1][1],) * 3 + (1.0,)
    for pos, val in sorted_stops[1:-1]:
        e = els.new(pos)
        e.color = (val,) * 3 + (1.0,)
    nt.links.new(gr.outputs["Fac"], ramp.inputs["Fac"])

    bw = nt.nodes.new("ShaderNodeRGBToBW")
    nt.links.new(ramp.outputs["Color"], bw.inputs["Color"])
    val_sock = bw.outputs["Val"]

    if noise_amp > 0.0:
        nz = nt.nodes.new("ShaderNodeTexNoise")
        nz.noise_dimensions = "4D"
        nz.inputs["Scale"].default_value = float(noise_scale)
        nz.inputs["Detail"].default_value = 4.0
        nz.inputs["W"].default_value = float(noise_w)
        nt.links.new(tc.outputs["Object"], nz.inputs["Vector"])
        mr = nt.nodes.new("ShaderNodeMapRange")
        mr.clamp = True
        mr.inputs["From Min"].default_value = 0.25
        mr.inputs["From Max"].default_value = 0.78
        mr.inputs["To Min"].default_value = max(0.05, 1.0 - noise_amp)
        mr.inputs["To Max"].default_value = 1.0 + noise_amp * 0.35
        nt.links.new(nz.outputs["Fac"], mr.inputs["Value"])
        mul = nt.nodes.new("ShaderNodeMath")
        mul.operation = "MULTIPLY"
        mul.use_clamp = True
        nt.links.new(val_sock, mul.inputs[0])
        nt.links.new(mr.outputs["Result"], mul.inputs[1])
        val_sock = mul.outputs[0]

    col_ramp = nt.nodes.new("ShaderNodeValToRGB")
    cel = col_ramp.color_ramp.elements
    cel[0].position = 0.08
    cel[0].color = (color_outer[0], color_outer[1], color_outer[2], 1.0)
    cel[1].position = 0.85
    cel[1].color = (color_inner[0], color_inner[1], color_inner[2], 1.0)
    nt.links.new(val_sock, col_ramp.inputs["Fac"])

    em_mul = nt.nodes.new("ShaderNodeMath")
    em_mul.operation = "MULTIPLY"
    em_mul.inputs[1].default_value = float(strength)
    nt.links.new(val_sock, em_mul.inputs[0])

    al_mul = nt.nodes.new("ShaderNodeMath")
    al_mul.operation = "MULTIPLY"
    al_mul.use_clamp = True
    al_mul.inputs[1].default_value = float(alpha_gain)
    nt.links.new(val_sock, al_mul.inputs[0])

    em = nt.nodes.new("ShaderNodeEmission")
    tr = nt.nodes.new("ShaderNodeBsdfTransparent")
    mix = nt.nodes.new("ShaderNodeMixShader")
    nt.links.new(col_ramp.outputs["Color"], em.inputs["Color"])
    nt.links.new(em_mul.outputs[0], em.inputs["Strength"])
    nt.links.new(al_mul.outputs[0], mix.inputs["Fac"])
    nt.links.new(tr.outputs[0], mix.inputs[1])
    nt.links.new(em.outputs[0], mix.inputs[2])
    nt.links.new(mix.outputs[0], out.inputs["Surface"])
    return mat


def make_mantaflow_domain_mat(
    name,
    smoke_color=(0.24, 0.22, 0.28),
    density_mult=4.8,
    fire_strength=6.5,
    fire_stops=None,
    feather_min=1.36,
    feather_max=1.82,
    smoke_glow=0.08,
):
    """Principled Volume shader for Mantaflow gas + fire with strict XY border feathering."""
    if fire_stops is None:
        fire_stops = (
            (0.00, (0.55, 0.06, 0.01)),
            (0.32, (1.00, 0.30, 0.04)),
            (0.68, (1.00, 0.76, 0.24)),
            (1.00, (1.00, 0.97, 0.90)),
        )
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    vol = nt.nodes.new("ShaderNodeVolumePrincipled")

    den_att = nt.nodes.new("ShaderNodeAttribute")
    den_att.attribute_name = "density"
    fl_att = nt.nodes.new("ShaderNodeAttribute")
    fl_att.attribute_name = "flame"

    # Strict smooth radial/square border feather so border_max_alpha == 0
    geo = nt.nodes.new("ShaderNodeNewGeometry")
    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(geo.outputs["Position"], sep.inputs["Vector"])
    ax = nt.nodes.new("ShaderNodeMath")
    ax.operation = "ABSOLUTE"
    ay = nt.nodes.new("ShaderNodeMath")
    ay.operation = "ABSOLUTE"
    nt.links.new(sep.outputs["X"], ax.inputs[0])
    nt.links.new(sep.outputs["Y"], ay.inputs[0])
    far = nt.nodes.new("ShaderNodeMath")
    far.operation = "MAXIMUM"
    nt.links.new(ax.outputs[0], far.inputs[0])
    nt.links.new(ay.outputs[0], far.inputs[1])

    feather = nt.nodes.new("ShaderNodeMapRange")
    feather.interpolation_type = "SMOOTHSTEP"
    feather.clamp = True
    feather.inputs["From Min"].default_value = float(feather_min)
    feather.inputs["From Max"].default_value = float(feather_max)
    feather.inputs["To Min"].default_value = 1.0
    feather.inputs["To Max"].default_value = 0.0
    nt.links.new(far.outputs[0], feather.inputs["Value"])

    # Density = (density + 0.35 * flame) * density_mult * feather
    fl_d = nt.nodes.new("ShaderNodeMath")
    fl_d.operation = "MULTIPLY"
    fl_d.inputs[1].default_value = 0.35
    nt.links.new(fl_att.outputs["Fac"], fl_d.inputs[0])

    comb_d = nt.nodes.new("ShaderNodeMath")
    comb_d.operation = "ADD"
    nt.links.new(den_att.outputs["Fac"], comb_d.inputs[0])
    nt.links.new(fl_d.outputs[0], comb_d.inputs[1])

    d_scale = nt.nodes.new("ShaderNodeMath")
    d_scale.operation = "MULTIPLY"
    d_scale.inputs[1].default_value = float(density_mult)
    nt.links.new(comb_d.outputs[0], d_scale.inputs[0])

    d_feathered = nt.nodes.new("ShaderNodeMath")
    d_feathered.operation = "MULTIPLY"
    nt.links.new(d_scale.outputs[0], d_feathered.inputs[0])
    nt.links.new(feather.outputs["Result"], d_feathered.inputs[1])

    # Fire emission ramp driven by flame attribute
    ramp = nt.nodes.new("ShaderNodeValToRGB")
    el = ramp.color_ramp.elements
    el[0].position = fire_stops[0][0]
    el[0].color = (*fire_stops[0][1], 1.0)
    el[1].position = fire_stops[-1][0]
    el[1].color = (*fire_stops[-1][1], 1.0)
    for pos, rgb in fire_stops[1:-1]:
        e = el.new(pos)
        e.color = (*rgb, 1.0)
    nt.links.new(fl_att.outputs["Fac"], ramp.inputs["Fac"])

    fl_pow = nt.nodes.new("ShaderNodeMath")
    fl_pow.operation = "POWER"
    fl_pow.inputs[1].default_value = 1.35
    nt.links.new(fl_att.outputs["Fac"], fl_pow.inputs[0])

    em_fire = nt.nodes.new("ShaderNodeMath")
    em_fire.operation = "MULTIPLY"
    em_fire.inputs[1].default_value = float(fire_strength)
    nt.links.new(fl_pow.outputs[0], em_fire.inputs[0])

    em_smoke = nt.nodes.new("ShaderNodeMath")
    em_smoke.operation = "MULTIPLY"
    em_smoke.inputs[1].default_value = float(smoke_glow)
    nt.links.new(den_att.outputs["Fac"], em_smoke.inputs[0])

    em_sum = nt.nodes.new("ShaderNodeMath")
    em_sum.operation = "ADD"
    nt.links.new(em_fire.outputs[0], em_sum.inputs[0])
    nt.links.new(em_smoke.outputs[0], em_sum.inputs[1])

    em_feathered = nt.nodes.new("ShaderNodeMath")
    em_feathered.operation = "MULTIPLY"
    nt.links.new(em_sum.outputs[0], em_feathered.inputs[0])
    nt.links.new(feather.outputs["Result"], em_feathered.inputs[1])

    vol.inputs["Color"].default_value = (smoke_color[0], smoke_color[1], smoke_color[2], 1.0)
    vol.inputs["Anisotropy"].default_value = 0.22
    nt.links.new(d_feathered.outputs[0], vol.inputs["Density"])
    nt.links.new(ramp.outputs["Color"], vol.inputs["Emission Color"])
    nt.links.new(em_feathered.outputs[0], vol.inputs["Emission Strength"])
    nt.links.new(vol.outputs["Volume"], out.inputs["Volume"])
    return mat
