"""Shared Blender 4.5 Cycles utilities for Issue 3563 / #3569 Stage 1 combat VFX builders.

Enforces:
  - Strict OPTIX/CUDA GPU selection using bpy.context.preferences.addons.get("cycles")
    (refuses silent CPU fallback; explicit --cpu-selftest only for isolated TEMP tests).
  - Filmic AgX ("AgX - Punchy") color management for lit renders with clean Raw view
    transform save/restore around auxiliary passes (normal, flow, thickness).
  - Cycles OPENIMAGEDENOISE (RGB_ALBEDO_NORMAL, ACCURATE, safe OPTIX fallback) on lit renders.
  - Strict 1-slot shared-mesh material discipline (never append extra slots onto a shared mesh).
  - Isolated TEMP working directory during Mantaflow sims so waveletNoiseTile.bin never
    dirties the repo checkout.
  - O(1) direct per-frame object, mesh, and material cleanup (never global purge_unused_data).
  - Module-top mathutils/bmesh imports with zero inline loop imports.
"""

from contextlib import contextmanager
import math
import os
from pathlib import Path
import random
import struct
import tempfile
import zlib

import bmesh
import bpy
from mathutils import Euler, Vector

DOMAIN = 4.0
HALF_DOMAIN = DOMAIN * 0.5
SAFE_LIMIT = 1.66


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


def configure_color_management(
    scene,
    view_transform="AgX",
    look="AgX - Punchy",
    exposure=0.0,
    gamma=1.0,
):
    """Apply AgX - Punchy color management with safe enum fallbacks (prevents flat white clipping)."""
    vt_candidates = [view_transform, "AgX", "Filmic", "Standard"]
    chosen_vt = None
    for vt in vt_candidates:
        if not vt:
            continue
        try:
            scene.view_settings.view_transform = vt
            chosen_vt = scene.view_settings.view_transform
            break
        except Exception:
            continue
    if chosen_vt is None:
        chosen_vt = scene.view_settings.view_transform

    if chosen_vt == "AgX":
        look_candidates = [
            look,
            "AgX - Punchy",
            "AgX - Medium High Contrast",
            "AgX - Base Contrast",
            "None",
        ]
    else:
        look_candidates = [look, "None"]

    chosen_look = "None"
    for lk in look_candidates:
        if not lk:
            continue
        try:
            scene.view_settings.look = lk
            chosen_look = scene.view_settings.look
            break
        except Exception:
            continue

    scene.view_settings.exposure = float(exposure)
    scene.view_settings.gamma = float(gamma)
    return chosen_vt, chosen_look


def configure_cycles_denoiser(scene, backend="OPTIX", denoise=True, allow_cpu_selftest=False, cpu_denoise=False):
    """Enable OPENIMAGEDENOISE (RGB_ALBEDO_NORMAL, ACCURATE) with safe OPTIX fallback on lit renders."""
    if not denoise:
        scene.cycles.use_denoising = False
        return "NONE"

    if allow_cpu_selftest:
        use_cpu_oidn = bool(cpu_denoise) or (os.environ.get("COMBAT_VFX_CPU_DENOISE") == "1")
        if not use_cpu_oidn:
            scene.cycles.use_denoising = False
            return "NONE"
        candidates = ("OPENIMAGEDENOISE",)
    else:
        candidates = ("OPENIMAGEDENOISE", "OPTIX") if str(backend).upper() == "OPTIX" else ("OPENIMAGEDENOISE",)

    scene.cycles.use_denoising = True
    for cand in candidates:
        try:
            scene.cycles.denoiser = cand
            if cand == "OPENIMAGEDENOISE":
                try:
                    scene.cycles.denoising_input_passes = "RGB_ALBEDO_NORMAL"
                except Exception:
                    pass
                try:
                    scene.cycles.denoising_prefilter = "ACCURATE"
                except Exception:
                    pass
            return cand
        except Exception:
            continue

    scene.cycles.use_denoising = False
    return "NONE"


@contextmanager
def raw_aux_render_settings(scene, aux_samples=None):
    """Temporarily switch Cycles to Raw / non-denoised settings for auxiliary passes and restore cleanly."""
    saved_vt = scene.view_settings.view_transform
    saved_look = scene.view_settings.look
    saved_exposure = scene.view_settings.exposure
    saved_gamma = scene.view_settings.gamma
    saved_denoise = scene.cycles.use_denoising
    saved_samples = scene.cycles.samples

    try:
        scene.view_settings.view_transform = "Raw"
        try:
            scene.view_settings.look = "None"
        except Exception:
            pass
        scene.view_settings.exposure = 0.0
        scene.view_settings.gamma = 1.0
        scene.cycles.use_denoising = False
        if aux_samples is not None:
            scene.cycles.samples = int(aux_samples)
        yield
    finally:
        scene.cycles.samples = saved_samples
        scene.cycles.use_denoising = saved_denoise
        scene.view_settings.view_transform = saved_vt
        try:
            scene.view_settings.look = saved_look
        except Exception:
            pass
        scene.view_settings.exposure = saved_exposure
        scene.view_settings.gamma = saved_gamma


def get_scene_render_meta(scene):
    """Return active color management and denoiser metadata for bake receipts."""
    use_dn = bool(getattr(scene.cycles, "use_denoising", False))
    dn_name = str(getattr(scene.cycles, "denoiser", "NONE")) if use_dn else "NONE"
    return {
        "view_transform": str(scene.view_settings.view_transform),
        "look": str(scene.view_settings.look),
        "exposure": float(scene.view_settings.exposure),
        "use_denoising": use_dn,
        "denoiser": dn_name,
    }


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
    ambient_tint=(0.04, 0.05, 0.08),
    ambient_strength=0.14,
    volume_bounces=2,
    transparent_bounces=16,
    exposure=0.0,
    view_transform="AgX",
    look="AgX - Punchy",
    denoise=True,
    cpu_denoise=False,
    seed=3563,
    volume_step_rate=None,
    volume_preview_step_rate=None,
    volume_max_steps=None,
):
    """Create a clean Cycles orthographic top-down scene with AgX - Punchy and OIDN denoising."""
    bpy.ops.wm.read_factory_settings(use_empty=True)
    sc = bpy.context.scene
    sc.frame_start = 1
    sc.frame_end = frame_end
    sc.render.fps = 30
    sc.use_gravity = False
    sc.gravity = (0.0, 0.0, 0.0)

    sc.render.engine = "CYCLES"
    sc.cycles.samples = int(samples)
    sc.cycles.seed = int(seed)
    sc.cycles.use_adaptive_sampling = not allow_cpu_selftest
    if not allow_cpu_selftest:
        sc.cycles.adaptive_threshold = 0.015
    sc.cycles.max_bounces = 8 if not allow_cpu_selftest else 3
    sc.cycles.diffuse_bounces = 3 if not allow_cpu_selftest else 1
    sc.cycles.glossy_bounces = 4 if not allow_cpu_selftest else 2
    sc.cycles.transmission_bounces = 6 if not allow_cpu_selftest else 2
    sc.cycles.volume_bounces = int(volume_bounces) if not allow_cpu_selftest else min(1, int(volume_bounces))
    sc.cycles.transparent_max_bounces = int(transparent_bounces)
    sc.cycles.volume_step_rate = (
        float(volume_step_rate)
        if volume_step_rate is not None
        else (0.45 if not allow_cpu_selftest else 1.15)
    )
    if volume_preview_step_rate is not None and hasattr(sc.cycles, "volume_preview_step_rate"):
        sc.cycles.volume_preview_step_rate = float(volume_preview_step_rate)
    sc.cycles.volume_max_steps = (
        int(volume_max_steps)
        if volume_max_steps is not None
        else (512 if not allow_cpu_selftest else 96)
    )
    sc.cycles.sample_clamp_direct = 0.0
    sc.cycles.sample_clamp_indirect = 10.0

    backend, device_names = configure_cycles_device(sc, allow_cpu_selftest=allow_cpu_selftest)
    chosen_denoiser = configure_cycles_denoiser(
        sc,
        backend=backend,
        denoise=denoise,
        allow_cpu_selftest=allow_cpu_selftest,
        cpu_denoise=cpu_denoise,
    )

    sc.render.resolution_x = int(tile)
    sc.render.resolution_y = int(tile)
    sc.render.resolution_percentage = 100
    sc.render.film_transparent = True
    sc.render.image_settings.file_format = "PNG"
    sc.render.image_settings.color_mode = "RGBA"
    sc.render.image_settings.color_depth = "8"

    chosen_vt, chosen_look = configure_color_management(
        sc,
        view_transform=view_transform,
        look=look,
        exposure=exposure,
        gamma=1.0,
    )
    if not allow_cpu_selftest:
        print(
            f"CYCLES_COLOR view_transform={chosen_vt} look={chosen_look} denoiser={chosen_denoiser}",
            flush=True,
        )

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


def add_point_light(scene, name, location, energy=220.0, radius=0.22, color=(1.0, 0.72, 0.35)):
    """Add a local Cycles point light for warm internal blast or plasma illumination."""
    ld = bpy.data.lights.new(name, "POINT")
    ld.energy = float(energy)
    ld.shadow_soft_size = float(radius)
    ld.color = (color[0], color[1], color[2])
    ob = bpy.data.objects.new(name, ld)
    scene.collection.objects.link(ob)
    ob.location = tuple(location)
    return ob


def remove_objects_o1(objs):
    """Directly unlink objects and free orphaned MESH/CURVE/META/LIGHT data blocks in O(1)."""
    for ob in objs:
        if ob is None:
            continue
        try:
            data = ob.data
            ob_name = ob.name
        except ReferenceError:
            continue
        if ob_name in bpy.data.objects:
            bpy.data.objects.remove(ob, do_unlink=True)
        if data is not None:
            try:
                if data.users == 0:
                    id_type = getattr(data, "id_type", "")
                    if id_type == "MESH":
                        bpy.data.meshes.remove(data)
                    elif id_type == "CURVE":
                        bpy.data.curves.remove(data)
                    elif id_type == "META":
                        bpy.data.metaballs.remove(data)
                    elif id_type == "LIGHT":
                        bpy.data.lights.remove(data)
            except ReferenceError:
                continue


def remove_meshes_o1(meshes):
    """Directly free cached mesh datablocks once no object references them."""
    for me in meshes:
        if me is None:
            continue
        try:
            if me.users == 0 and me.name in bpy.data.meshes:
                bpy.data.meshes.remove(me)
        except ReferenceError:
            continue


def remove_materials_o1(mats):
    """Directly remove temporary per-frame materials once no object references them."""
    for mat in mats:
        if mat is None:
            continue
        try:
            if mat.users == 0 and mat.name in bpy.data.materials:
                bpy.data.materials.remove(mat)
        except ReferenceError:
            continue


# ------------------------------------------------------------------ 1-Slot Shared-Mesh Discipline

def create_single_slot_mesh(name, verts, faces, mat=None, smooth=False):
    """Create a fresh mesh datablock with strictly 1 material slot (slot 0)."""
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(verts, [], faces)
    for poly in mesh.polygons:
        poly.use_smooth = bool(smooth)
        poly.material_index = 0
    if mat is not None:
        mesh.materials.append(mat)
    mesh.update()
    return mesh


def get_or_create_shared_mesh(cache, shape_key, mat, build_mesh_fn):
    """Return a dedicated 1-slot shared mesh datablock for a (shape_key, material) pair.

    Guarantees that different materials never append extra slots onto a shared mesh datablock
    whose polygons use material_index == 0.
    """
    mat_key = mat.name if mat is not None else None
    key = (shape_key, mat_key)
    mesh = cache.get(key)
    if mesh is None:
        mesh = build_mesh_fn(f"shmesh_{shape_key}_{mat_key or 'none'}")
        mesh.materials.clear()
        if mat is not None:
            mesh.materials.append(mat)
        for poly in mesh.polygons:
            poly.material_index = 0
        mesh.update()
        cache[key] = mesh
    return mesh


def add_instance_object(scene, name, shared_mesh, location=(0.0, 0.0, 0.0), rotation=(0.0, 0.0, 0.0), scale=(1.0, 1.0, 1.0)):
    """Link an object referencing a dedicated 1-slot shared mesh without mutating its materials."""
    ob = bpy.data.objects.new(name, shared_mesh)
    scene.collection.objects.link(ob)
    ob.location = tuple(location)
    ob.rotation_euler = Euler(rotation, "XYZ")
    ob.scale = tuple(scale)
    return ob


def add_mesh_object(
    scene,
    name,
    verts,
    faces,
    mat=None,
    location=(0.0, 0.0, 0.0),
    rotation=(0.0, 0.0, 0.0),
    scale=(1.0, 1.0, 1.0),
    smooth=False,
):
    """Create and link a custom 1-slot 3D mesh object cleanly without scene ops overhead."""
    mesh = create_single_slot_mesh(name, verts, faces, mat=mat, smooth=smooth)
    return add_instance_object(scene, name, mesh, location=location, rotation=rotation, scale=scale)


def add_curve_object(scene, name, pts, bevel, mat, cyclic=False, radii=None, bevel_res=3, spline_type="POLY", resolution_u=8):
    """Create a 3D beveled spline curve object for plasma tongues, lightning arcs, or shock filaments."""
    cu = bpy.data.curves.new(name, "CURVE")
    cu.dimensions = "3D"
    cu.bevel_depth = float(bevel)
    cu.bevel_resolution = int(bevel_res)
    cu.use_fill_caps = True
    st = str(spline_type).upper()
    sp = cu.splines.new(st)
    sp.points.add(len(pts) - 1)
    for i, pt in enumerate(pts):
        sp.points[i].co = (float(pt[0]), float(pt[1]), float(pt[2]), 1.0)
        if radii is not None:
            sp.points[i].radius = float(radii[i])
        else:
            sp.points[i].radius = max(0.08, 1.0 - 0.85 * (i / max(1, len(pts) - 1)))
    sp.use_cyclic_u = bool(cyclic)
    if st == "NURBS":
        sp.order_u = min(4, max(2, len(pts)))
        sp.use_endpoint_u = not bool(cyclic)
        sp.resolution_u = int(resolution_u)
    ob = bpy.data.objects.new(name, cu)
    scene.collection.objects.link(ob)
    if mat is not None:
        cu.materials.append(mat)
    return ob


def add_layered_arc(
    scene,
    name_prefix,
    pts,
    core_bevel,
    halo_bevel,
    mat_core,
    mat_halo,
    radii=None,
    cyclic=False,
    bevel_res=3,
    spline_type="POLY",
    resolution_u=8,
):
    """Create a bold two-layer energy/lightning arc: crisp hot inner core + wider glowing aura sleeve."""
    ob_core = add_curve_object(
        scene,
        f"{name_prefix}_core",
        pts,
        bevel=core_bevel,
        mat=mat_core,
        cyclic=cyclic,
        radii=radii,
        bevel_res=bevel_res,
        spline_type=spline_type,
        resolution_u=resolution_u,
    )
    ob_halo = add_curve_object(
        scene,
        f"{name_prefix}_halo",
        pts,
        bevel=halo_bevel,
        mat=mat_halo,
        cyclic=cyclic,
        radii=radii,
        bevel_res=bevel_res,
        spline_type=spline_type,
        resolution_u=resolution_u,
    )
    return [ob_core, ob_halo]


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


def build_faceted_shard_mesh(name, rng, length, width, thickness, asym=0.35, bevel_width=0.0):
    """Build a chiseled angular 3D hull-splinter / shrapnel flake mesh with flat-shaded facets."""
    bm = bmesh.new()
    n_ring = rng.choice((5, 6, 7))
    half_l = length * 0.5
    tip_a = bm.verts.new((rng.uniform(-0.18, 0.18) * width, half_l * rng.uniform(0.85, 1.18), 0.0))
    tip_b = bm.verts.new((rng.uniform(-0.20, 0.20) * width, -half_l * rng.uniform(0.75, 1.10), 0.0))

    ring_mid = []
    for k in range(n_ring):
        ang = math.tau * k / n_ring + rng.uniform(-0.26, 0.26)
        ry = rng.uniform(-0.24, 0.24) * length
        rx = math.cos(ang) * width * 0.5 * rng.uniform(1.0 - asym, 1.0 + asym)
        rz = math.sin(ang) * thickness * 0.5 * rng.uniform(0.68, 1.25)
        ring_mid.append(bm.verts.new((rx, ry, rz)))

    for k in range(n_ring):
        v0 = ring_mid[k]
        v1 = ring_mid[(k + 1) % n_ring]
        bm.faces.new((tip_a, v0, v1))
        bm.faces.new((tip_b, v1, v0))

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    if bevel_width > 0.0:
        bmesh.ops.bevel(
            bm,
            geom=list(bm.edges),
            offset=float(bevel_width),
            segments=1,
            affect="EDGES",
            clamp_overlap=True,
        )

    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    for poly in me.polygons:
        poly.use_smooth = False
        poly.material_index = 0
    me.update()
    return me


def build_ember_droplet_mesh(name, rng, radius=0.03, stretch=1.8):
    """Build a small jagged molten ember droplet mesh (never a smooth sphere or straight stick)."""
    bm = bmesh.new()
    bmesh.ops.create_icosphere(bm, subdivisions=1, radius=float(radius))
    for v in bm.verts:
        k = rng.uniform(0.72, 1.32)
        v.co.x *= k
        v.co.y *= k * float(stretch)
        v.co.z *= k * 0.85
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    for poly in me.polygons:
        poly.use_smooth = False
        poly.material_index = 0
    me.update()
    return me


def build_jagged_flash_mesh(name, rng, radius_x=0.45, radius_y=0.55, radius_z=0.35, spike_amp=0.62, subdivisions=2):
    """Build an asymmetric displaced spiky incandescent blast core mesh (never a smooth sphere)."""
    bm = bmesh.new()
    bmesh.ops.create_icosphere(bm, subdivisions=int(subdivisions), radius=1.0)
    # Generate 7 random directional spike lobes for organic violent asymmetry
    lobe_dirs = []
    for _ in range(7):
        a = rng.uniform(0.0, math.tau)
        elev = rng.uniform(-0.45, 0.45)
        d = Vector((math.cos(a) * math.cos(elev), math.sin(a) * math.cos(elev), math.sin(elev))).normalized()
        lobe_dirs.append((d, rng.uniform(0.45, 1.0), rng.uniform(2.5, 5.5)))

    for v in bm.verts:
        vn = v.co.normalized()
        boost = 0.0
        for ld, amp, sharp in lobe_dirs:
            dot = max(0.0, vn.dot(ld))
            boost += amp * (dot ** sharp)
        jitter = rng.uniform(0.76, 1.18)
        scale_r = 0.56 * jitter + float(spike_amp) * boost
        v.co.x = vn.x * float(radius_x) * scale_r
        v.co.y = vn.y * float(radius_y) * scale_r
        v.co.z = vn.z * float(radius_z) * scale_r

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    for poly in me.polygons:
        poly.use_smooth = True
        poly.material_index = 0
    me.update()
    return me


def add_shard_prism(scene, name, length, width, thickness, location, rotation, mat, rng):
    """Create a chiseled faceted 3D spall/slag shard object with its own 1-slot mesh."""
    me = build_faceted_shard_mesh(
        name,
        rng,
        length=length,
        width=width,
        thickness=thickness,
        asym=0.36,
        bevel_width=min(width, thickness) * 0.12,
    )
    if mat is not None:
        me.materials.append(mat)
    return add_instance_object(scene, name, me, location=location, rotation=rotation)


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


# ------------------------------------------------------------------ Auxiliary Pass Shaders

def make_normal_override_material(name="combat_vfx_normal_aov"):
    """World-space surface normal encoded to [0, 1] RGB for Raw auxiliary passes."""
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    geo = nt.nodes.new("ShaderNodeNewGeometry")
    enc = nt.nodes.new("ShaderNodeVectorMath")
    enc.operation = "MULTIPLY_ADD"
    enc.inputs[1].default_value = (0.5, 0.5, 0.5)
    enc.inputs[2].default_value = (0.5, 0.5, 0.5)
    nt.links.new(geo.outputs["Normal"], enc.inputs[0])
    nt.links.new(enc.outputs["Vector"], em.inputs["Color"])
    em.inputs["Strength"].default_value = 1.0
    nt.links.new(em.outputs["Emission"], out.inputs["Surface"])
    return mat


def write_solid_rgba_png(filepath, width, height, rgba=(128, 128, 255, 0)):
    """Write a valid 8-bit RGBA PNG filled with a constant pixel (exact bytes, no PIL or color-management dependency)."""
    w = int(width)
    h = int(height)
    if w <= 0 or h <= 0:
        raise ValueError(f"Invalid PNG dimensions: {w}x{h}")
    r, g, b, a = (int(ch) & 0xFF for ch in rgba)
    row = b"\x00" + bytes((r, g, b, a)) * w
    raw = row * h

    def _chunk(tag, payload):
        body = tag + payload
        return struct.pack(">I", len(payload)) + body + struct.pack(">I", zlib.crc32(body) & 0xFFFFFFFF)

    ihdr = struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)
    idat = zlib.compress(raw, level=6)
    png_bytes = b"\x89PNG\r\n\x1a\n" + _chunk(b"IHDR", ihdr) + _chunk(b"IDAT", idat) + _chunk(b"IEND", b"")
    path = Path(filepath)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(png_bytes)


def render_aux_normal_pass(scene, filepath, solid_objects, hide_objects=(), aux_samples=4):
    """Render a Raw world-normal pass for solid objects and cleanly restore AgX + original materials."""
    if not solid_objects:
        return
    saved_mats = {}
    saved_mat_indices = {}
    saved_hide = {}
    for ob in solid_objects:
        if ob is not None and ob.data is not None:
            saved_mats[ob.name] = list(ob.data.materials)
            if hasattr(ob.data, "polygons"):
                saved_mat_indices[ob.name] = [p.material_index for p in ob.data.polygons]
    for hob in hide_objects:
        if hob is not None:
            saved_hide[hob.name] = hob.hide_render
            hob.hide_render = True

    nmat = make_normal_override_material("combat_vfx_aux_norm_tmp")
    try:
        with raw_aux_render_settings(scene, aux_samples=aux_samples):
            for ob in solid_objects:
                if ob is not None and ob.data is not None:
                    ob.data.materials.clear()
                    ob.data.materials.append(nmat)
            scene.render.filepath = str(filepath)
            bpy.ops.render.render(write_still=True)
    finally:
        for ob in solid_objects:
            if ob is not None and ob.name in saved_mats and ob.data is not None:
                ob.data.materials.clear()
                for m in saved_mats[ob.name]:
                    ob.data.materials.append(m)
                if ob.name in saved_mat_indices and hasattr(ob.data, "polygons"):
                    for p, m_idx in zip(ob.data.polygons, saved_mat_indices[ob.name]):
                        p.material_index = m_idx
        for hob in hide_objects:
            if hob is not None and hob.name in saved_hide:
                hob.hide_render = saved_hide[hob.name]
        remove_materials_o1([nmat])


# ------------------------------------------------------------------ Reusable Cycles Shaders (AgX - Punchy)

def make_emissive_tube_mat(name, color=(1.0, 0.68, 0.14), strength=10.0, alpha=1.0, edge_power=1.6):
    """Softly Fresnel-feathered emissive material for sparks, plasma tongues, and lightning arcs."""
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    lw = nt.nodes.new("ShaderNodeLayerWeight")
    lw.inputs["Blend"].default_value = 0.42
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


def make_jagged_flash_mat(
    name,
    color_inner=(1.0, 0.88, 0.36),
    color_outer=(1.0, 0.20, 0.01),
    strength=16.0,
    alpha=1.0,
    noise_scale=4.0,
    noise_w=0.0,
):
    """Volumetric incandescent shader for closed spiky 3D blast cores (silky-smooth, zero stipple noise)."""
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    vol = nt.nodes.new("ShaderNodeVolumePrincipled")

    tc = nt.nodes.new("ShaderNodeTexCoord")
    # Center Generated (0..1) -> (-1..1) so inner core is hottest and spiky tips cool into vivid outer fire
    v_sub = nt.nodes.new("ShaderNodeVectorMath")
    v_sub.operation = "SUBTRACT"
    v_sub.inputs[1].default_value = (0.5, 0.5, 0.5)
    v_sc = nt.nodes.new("ShaderNodeVectorMath")
    v_sc.operation = "SCALE"
    v_sc.inputs["Scale"].default_value = 2.0
    nt.links.new(tc.outputs["Generated"], v_sub.inputs[0])
    nt.links.new(v_sub.outputs["Vector"], v_sc.inputs[0])

    v_len = nt.nodes.new("ShaderNodeVectorMath")
    v_len.operation = "LENGTH"
    nt.links.new(v_sc.outputs["Vector"], v_len.inputs[0])

    nz = nt.nodes.new("ShaderNodeTexNoise")
    nz.noise_dimensions = "4D"
    nz.inputs["Scale"].default_value = float(noise_scale)
    nz.inputs["Detail"].default_value = 5.0
    nz.inputs["Roughness"].default_value = 0.62
    nz.inputs["W"].default_value = float(noise_w)
    nt.links.new(v_sc.outputs["Vector"], nz.inputs["Vector"])

    # Radial heat falloff from 1 at center -> 0.15 at spiky tips, modulated by 4D flame noise
    rad_h = nt.nodes.new("ShaderNodeMapRange")
    rad_h.interpolation_type = "SMOOTHSTEP"
    rad_h.clamp = True
    rad_h.inputs["From Min"].default_value = 0.0
    rad_h.inputs["From Max"].default_value = 1.05
    rad_h.inputs["To Min"].default_value = 1.0
    rad_h.inputs["To Max"].default_value = 0.12
    nt.links.new(v_len.outputs["Value"], rad_h.inputs["Value"])

    n_mod = nt.nodes.new("ShaderNodeMapRange")
    n_mod.clamp = True
    n_mod.inputs["From Min"].default_value = 0.22
    n_mod.inputs["From Max"].default_value = 0.80
    n_mod.inputs["To Min"].default_value = 0.45
    n_mod.inputs["To Max"].default_value = 1.25
    nt.links.new(nz.outputs["Fac"], n_mod.inputs["Value"])

    heat = nt.nodes.new("ShaderNodeMath")
    heat.operation = "MULTIPLY"
    heat.use_clamp = True
    nt.links.new(rad_h.outputs["Result"], heat.inputs[0])
    nt.links.new(n_mod.outputs["Result"], heat.inputs[1])

    ramp = nt.nodes.new("ShaderNodeValToRGB")
    el = ramp.color_ramp.elements
    el[0].position = 0.15
    el[0].color = (color_outer[0], color_outer[1], color_outer[2], 1.0)
    el[1].position = 0.85
    el[1].color = (color_inner[0], color_inner[1], color_inner[2], 1.0)
    nt.links.new(heat.outputs[0], ramp.inputs["Fac"])

    dens = nt.nodes.new("ShaderNodeMath")
    dens.operation = "MULTIPLY"
    dens.inputs[1].default_value = float(7.5 * max(0.05, alpha))
    nt.links.new(heat.outputs[0], dens.inputs[0])

    em_s = nt.nodes.new("ShaderNodeMath")
    em_s.operation = "MULTIPLY"
    em_s.inputs[1].default_value = float(strength * 1.45 * max(0.05, alpha))
    nt.links.new(heat.outputs[0], em_s.inputs[0])

    vol.inputs["Color"].default_value = (color_outer[0], color_outer[1], color_outer[2], 1.0)
    vol.inputs["Anisotropy"].default_value = 0.30
    nt.links.new(dens.outputs[0], vol.inputs["Density"])
    nt.links.new(ramp.outputs["Color"], vol.inputs["Emission Color"])
    nt.links.new(em_s.outputs[0], vol.inputs["Emission Strength"])
    nt.links.new(vol.outputs["Volume"], out.inputs["Volume"])
    return mat


def make_molten_shard_mat(
    name,
    base_color=(0.14, 0.12, 0.13),
    emit_color=(1.0, 0.48, 0.06),
    emit_strength=7.5,
    metallic=0.88,
    roughness=0.30,
    edge_glow=0.72,
):
    """Dark scorched metallic PBR hull-splinter material with hot Fresnel/noise molten glowing edges."""
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Base Color"].default_value = (base_color[0], base_color[1], base_color[2], 1.0)
    bsdf.inputs["Metallic"].default_value = float(metallic)
    bsdf.inputs["Roughness"].default_value = float(roughness)

    # Hot molten glow strongest along grazing fractured edges & noisy hot veins
    lw = nt.nodes.new("ShaderNodeLayerWeight")
    lw.inputs["Blend"].default_value = 0.55
    tc = nt.nodes.new("ShaderNodeTexCoord")
    nz = nt.nodes.new("ShaderNodeTexNoise")
    nz.inputs["Scale"].default_value = 9.0
    nz.inputs["Detail"].default_value = 4.0
    nt.links.new(tc.outputs["Object"], nz.inputs["Vector"])

    mix_e = nt.nodes.new("ShaderNodeMath")
    mix_e.operation = "MULTIPLY_ADD"
    mix_e.inputs[1].default_value = float(edge_glow)
    mix_e.inputs[2].default_value = 1.0 - float(edge_glow) * 0.55
    nt.links.new(lw.outputs["Fresnel"], mix_e.inputs[0])

    mul_n = nt.nodes.new("ShaderNodeMath")
    mul_n.operation = "MULTIPLY"
    nt.links.new(mix_e.outputs[0], mul_n.inputs[0])
    nt.links.new(nz.outputs["Fac"], mul_n.inputs[1])

    em_s = nt.nodes.new("ShaderNodeMath")
    em_s.operation = "MULTIPLY"
    em_s.inputs[1].default_value = float(emit_strength)
    nt.links.new(mul_n.outputs[0], em_s.inputs[0])

    if "Emission Color" in bsdf.inputs:
        bsdf.inputs["Emission Color"].default_value = (emit_color[0], emit_color[1], emit_color[2], 1.0)
    if "Emission Strength" in bsdf.inputs:
        nt.links.new(em_s.outputs[0], bsdf.inputs["Emission Strength"])
    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])
    return mat


def _build_color_ramp_node(nt, fac_sock, stops):
    """Build a multi-stop ValToRGB ramp from sorted (pos, (r, g, b)) tuples."""
    ramp = nt.nodes.new("ShaderNodeValToRGB")
    el = ramp.color_ramp.elements
    ordered = sorted(stops, key=lambda item: float(item[0]))
    el[0].position = float(ordered[0][0])
    c0 = ordered[0][1]
    el[0].color = (float(c0[0]), float(c0[1]), float(c0[2]), 1.0)
    el[1].position = float(ordered[-1][0])
    c1 = ordered[-1][1]
    el[1].color = (float(c1[0]), float(c1[1]), float(c1[2]), 1.0)
    for pos, col in ordered[1:-1]:
        e = el.new(float(pos))
        e.color = (float(col[0]), float(col[1]), float(col[2]), 1.0)
    nt.links.new(fac_sock, ramp.inputs["Fac"])
    return ramp


# High-saturation AgX-safe incandescent fire palette:
# deep furnace crimson -> rich forge-orange -> molten amber -> scorching white-gold core (zero pale peach!)
FORGE_FIRE_STOPS = (
    (0.05, (0.36, 0.008, 0.0002)),
    (0.36, (1.00, 0.095, 0.0012)),
    (0.70, (1.00, 0.400, 0.0160)),
    (0.94, (1.00, 0.900, 0.4400)),
)


def make_volumetric_cloud_mat(
    name,
    density_scale=5.0,
    smoke_color=(0.14, 0.13, 0.15),
    smoke_rim_tint=None,
    emit_inner=(1.0, 0.94, 0.68),
    emit_mid=(1.0, 0.36, 0.03),
    emit_outer=(0.68, 0.06, 0.006),
    emit_strength=10.0,
    noise_scale=3.4,
    noise_detail=7.0,
    noise_roughness=0.68,
    noise_distortion=0.65,
    noise_w=0.0,
    radial_falloff=1.30,
    heat_bias=0.52,
    heat_power=2.1,
    wisp_min=0.34,
    wisp_max=0.76,
    warp_amp=0.36,
    anisotropy=0.36,
    cone_taper_y=0.0,
    stretch_y=1.0,
    swirl_strength=0.0,
    mach_bands=0.0,
    mach_freq=8.5,
    mach_phase=0.0,
    use_blackbody=False,
    temp_low=1200.0,
    temp_high=4600.0,
    temp_power=2.2,
    fire_ramp_stops=None,
    billow_mix=0.0,
    billow_scale=3.0,
    advect_offset=(0.0, 0.0, 0.0),
    heat_soot_carve=0.0,
):
    """High-detail 3D Cycles Principled Volume shader with billowing carving, cone shaping, swirl, and Mach bands.

    Strictly fades density and emission to 0.0 well inside local radius 0.90 so zero box edges ever appear.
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

    local_vec = vec_mul.outputs["Vector"]

    # Optional cone/plume taper along +Y (narrow near y=-1 base, flare or taper toward y=+1)
    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(local_vec, sep.inputs["Vector"])

    if abs(cone_taper_y) > 1e-4:
        # Factor along Y: map y in [-1, 1] -> [1 - taper, 1 + taper]
        y_fac = nt.nodes.new("ShaderNodeMapRange")
        y_fac.clamp = True
        y_fac.inputs["From Min"].default_value = -1.0
        y_fac.inputs["From Max"].default_value = 1.0
        if cone_taper_y > 0.0:
            # Flame spear: wider near bottom/mid (-0.5), sharper tip toward top (+1.0)
            y_fac.inputs["To Min"].default_value = 0.85
            y_fac.inputs["To Max"].default_value = 1.0 + float(cone_taper_y)
        else:
            # Expanding plume: narrow nozzle at bottom (-1.0), wider billow at top (+1.0)
            y_fac.inputs["To Min"].default_value = 1.0 + abs(float(cone_taper_y))
            y_fac.inputs["To Max"].default_value = 0.92
        nt.links.new(sep.outputs["Y"], y_fac.inputs["Value"])

        sx = nt.nodes.new("ShaderNodeMath")
        sx.operation = "MULTIPLY"
        nt.links.new(sep.outputs["X"], sx.inputs[0])
        nt.links.new(y_fac.outputs["Result"], sx.inputs[1])

        sz = nt.nodes.new("ShaderNodeMath")
        sz.operation = "MULTIPLY"
        nt.links.new(sep.outputs["Z"], sz.inputs[0])
        nt.links.new(y_fac.outputs["Result"], sz.inputs[1])

        comb = nt.nodes.new("ShaderNodeCombineXYZ")
        nt.links.new(sx.outputs[0], comb.inputs["X"])
        nt.links.new(sep.outputs["Y"], comb.inputs["Y"])
        nt.links.new(sz.outputs[0], comb.inputs["Z"])
        shape_vec = comb.outputs["Vector"]
    else:
        shape_vec = local_vec

    # Radial distance in shaped unit space
    vec_len = nt.nodes.new("ShaderNodeVectorMath")
    vec_len.operation = "LENGTH"
    nt.links.new(shape_vec, vec_len.inputs[0])

    # Noise lookup coordinate: optionally stretched along Y, swirled around Z, or advected
    noise_coord = local_vec
    if abs(swirl_strength) > 1e-4:
        rot_ang = nt.nodes.new("ShaderNodeMath")
        rot_ang.operation = "MULTIPLY"
        rot_ang.inputs[1].default_value = float(swirl_strength)
        nt.links.new(vec_len.outputs["Value"], rot_ang.inputs[0])

        vrot = nt.nodes.new("ShaderNodeVectorRotate")
        vrot.rotation_type = "Z_AXIS"
        nt.links.new(local_vec, vrot.inputs["Vector"])
        nt.links.new(rot_ang.outputs[0], vrot.inputs["Angle"])
        noise_coord = vrot.outputs["Vector"]

    if abs(stretch_y - 1.0) > 1e-4:
        st = nt.nodes.new("ShaderNodeVectorMath")
        st.operation = "MULTIPLY"
        st.inputs[1].default_value = (1.0, float(stretch_y), 1.0)
        nt.links.new(noise_coord, st.inputs[0])
        noise_coord = st.outputs["Vector"]

    if any(abs(float(v)) > 1e-5 for v in advect_offset):
        adv = nt.nodes.new("ShaderNodeVectorMath")
        adv.operation = "ADD"
        adv.inputs[1].default_value = (float(advect_offset[0]), float(advect_offset[1]), float(advect_offset[2]))
        nt.links.new(noise_coord, adv.inputs[0])
        noise_coord = adv.outputs["Vector"]

    # Primary 4D billowing turbulence
    noise = nt.nodes.new("ShaderNodeTexNoise")
    noise.noise_dimensions = "4D"
    noise.inputs["Scale"].default_value = float(noise_scale)
    noise.inputs["Detail"].default_value = float(noise_detail)
    noise.inputs["Roughness"].default_value = float(noise_roughness)
    noise.inputs["Distortion"].default_value = float(noise_distortion)
    noise.inputs["W"].default_value = float(noise_w)
    nt.links.new(noise_coord, noise.inputs["Vector"])

    # Secondary higher-frequency detail wisps
    noise_hi = nt.nodes.new("ShaderNodeTexNoise")
    noise_hi.noise_dimensions = "4D"
    noise_hi.inputs["Scale"].default_value = float(noise_scale) * 2.4
    noise_hi.inputs["Detail"].default_value = 5.0
    noise_hi.inputs["Roughness"].default_value = 0.65
    noise_hi.inputs["W"].default_value = float(noise_w) * 1.35 + 4.7
    nt.links.new(noise_coord, noise_hi.inputs["Vector"])

    # Warp radial distance strongly by noise so edges billow & tear organically
    n_warp = nt.nodes.new("ShaderNodeMapRange")
    n_warp.inputs["From Min"].default_value = 0.20
    n_warp.inputs["From Max"].default_value = 0.80
    n_warp.inputs["To Min"].default_value = -float(warp_amp)
    n_warp.inputs["To Max"].default_value = float(warp_amp) * 0.85
    nt.links.new(noise.outputs["Fac"], n_warp.inputs["Value"])

    r_warped = nt.nodes.new("ShaderNodeMath")
    r_warped.operation = "ADD"
    nt.links.new(vec_len.outputs["Value"], r_warped.inputs[0])
    nt.links.new(n_warp.outputs["Result"], r_warped.inputs[1])

    # Hard safety envelope: strictly 0 by unwarped radius 0.94 so ZERO box edges ever clip!
    box_safe = nt.nodes.new("ShaderNodeMapRange")
    box_safe.interpolation_type = "SMOOTHSTEP"
    box_safe.clamp = True
    box_safe.inputs["From Min"].default_value = 0.72
    box_safe.inputs["From Max"].default_value = 0.94
    box_safe.inputs["To Min"].default_value = 1.0
    box_safe.inputs["To Max"].default_value = 0.0
    nt.links.new(vec_len.outputs["Value"], box_safe.inputs["Value"])

    rad_mask = nt.nodes.new("ShaderNodeMapRange")
    rad_mask.interpolation_type = "SMOOTHSTEP"
    rad_mask.clamp = True
    rad_mask.inputs["From Min"].default_value = 0.05
    rad_mask.inputs["From Max"].default_value = 0.88
    rad_mask.inputs["To Min"].default_value = 1.0
    rad_mask.inputs["To Max"].default_value = 0.0
    nt.links.new(r_warped.outputs[0], rad_mask.inputs["Value"])

    rad_pow = nt.nodes.new("ShaderNodeMath")
    rad_pow.operation = "POWER"
    rad_pow.inputs[1].default_value = float(radial_falloff)
    nt.links.new(rad_mask.outputs["Result"], rad_pow.inputs[0])

    # Carve empty space cleanly into wisps (goes all the way to 0.0!)
    n_lo_w = nt.nodes.new("ShaderNodeMath")
    n_lo_w.operation = "MULTIPLY"
    n_lo_w.inputs[1].default_value = 0.65
    nt.links.new(noise.outputs["Fac"], n_lo_w.inputs[0])

    n_hi_w = nt.nodes.new("ShaderNodeMath")
    n_hi_w.operation = "MULTIPLY"
    n_hi_w.inputs[1].default_value = 0.35
    nt.links.new(noise_hi.outputs["Fac"], n_hi_w.inputs[0])

    blend_n = nt.nodes.new("ShaderNodeMath")
    blend_n.operation = "ADD"
    nt.links.new(n_lo_w.outputs[0], blend_n.inputs[0])
    nt.links.new(n_hi_w.outputs[0], blend_n.inputs[1])
    wisp_src = blend_n.outputs[0]

    # Optional crisp cauliflower billow cells (4D Voronoi F1 inverted + warped by primary curl noise)
    bmix = max(0.0, min(0.85, float(billow_mix)))
    if bmix > 1e-4:
        vor_disp = nt.nodes.new("ShaderNodeVectorMath")
        vor_disp.operation = "SCALE"
        vor_disp.inputs["Scale"].default_value = 0.34
        nt.links.new(noise.outputs["Color"], vor_disp.inputs[0])

        vor_vec = nt.nodes.new("ShaderNodeVectorMath")
        vor_vec.operation = "ADD"
        nt.links.new(noise_coord, vor_vec.inputs[0])
        nt.links.new(vor_disp.outputs["Vector"], vor_vec.inputs[1])

        vor = nt.nodes.new("ShaderNodeTexVoronoi")
        vor.voronoi_dimensions = "4D"
        vor.feature = "F1"
        vor.inputs["Scale"].default_value = float(billow_scale)
        vor.inputs["Randomness"].default_value = 0.92
        vor.inputs["W"].default_value = float(noise_w) * 0.65
        nt.links.new(vor_vec.outputs["Vector"], vor.inputs["Vector"])

        inv_vor = nt.nodes.new("ShaderNodeMapRange")
        inv_vor.interpolation_type = "SMOOTHSTEP"
        inv_vor.clamp = True
        inv_vor.inputs["From Min"].default_value = 0.28
        inv_vor.inputs["From Max"].default_value = 1.18
        inv_vor.inputs["To Min"].default_value = 1.0
        inv_vor.inputs["To Max"].default_value = 0.0
        nt.links.new(vor.outputs["Distance"], inv_vor.inputs["Value"])

        w_n = nt.nodes.new("ShaderNodeMath")
        w_n.operation = "MULTIPLY"
        w_n.inputs[1].default_value = 1.0 - bmix
        nt.links.new(blend_n.outputs[0], w_n.inputs[0])

        w_v = nt.nodes.new("ShaderNodeMath")
        w_v.operation = "MULTIPLY"
        w_v.inputs[1].default_value = bmix
        nt.links.new(inv_vor.outputs["Result"], w_v.inputs[0])

        w_sum = nt.nodes.new("ShaderNodeMath")
        w_sum.operation = "ADD"
        nt.links.new(w_n.outputs[0], w_sum.inputs[0])
        nt.links.new(w_v.outputs[0], w_sum.inputs[1])
        wisp_src = w_sum.outputs[0]

    wisp = nt.nodes.new("ShaderNodeMapRange")
    wisp.interpolation_type = "SMOOTHSTEP"
    wisp.clamp = True
    wisp.inputs["From Min"].default_value = float(wisp_min)
    wisp.inputs["From Max"].default_value = float(wisp_max)
    wisp.inputs["To Min"].default_value = 0.0
    wisp.inputs["To Max"].default_value = 1.0
    nt.links.new(wisp_src, wisp.inputs["Value"])

    dens_1 = nt.nodes.new("ShaderNodeMath")
    dens_1.operation = "MULTIPLY"
    nt.links.new(rad_pow.outputs[0], dens_1.inputs[0])
    nt.links.new(wisp.outputs["Result"], dens_1.inputs[1])

    dens_2 = nt.nodes.new("ShaderNodeMath")
    dens_2.operation = "MULTIPLY"
    nt.links.new(dens_1.outputs[0], dens_2.inputs[0])
    nt.links.new(box_safe.outputs["Result"], dens_2.inputs[1])

    # Hot core emission concentrated inside turbulent inner pockets
    core_mask = nt.nodes.new("ShaderNodeMapRange")
    core_mask.interpolation_type = "SMOOTHSTEP"
    core_mask.clamp = True
    core_mask.inputs["From Min"].default_value = 0.0
    core_mask.inputs["From Max"].default_value = float(heat_bias)
    core_mask.inputs["To Min"].default_value = 1.0
    core_mask.inputs["To Max"].default_value = 0.0
    nt.links.new(r_warped.outputs[0], core_mask.inputs["Value"])

    heat_raw = nt.nodes.new("ShaderNodeMath")
    heat_raw.operation = "MULTIPLY"
    nt.links.new(core_mask.outputs["Result"], heat_raw.inputs[0])
    nt.links.new(wisp.outputs["Result"], heat_raw.inputs[1])

    heat_safe = nt.nodes.new("ShaderNodeMath")
    heat_safe.operation = "MULTIPLY"
    nt.links.new(heat_raw.outputs[0], heat_safe.inputs[0])
    nt.links.new(box_safe.outputs["Result"], heat_safe.inputs[1])
    heat_sock = heat_safe.outputs[0]

    # Optional soot carving inside blazing fire cores while keeping fiery optical thickness intact
    dens_base_sock = dens_2.outputs[0]
    if float(heat_soot_carve) > 1e-4:
        c_mul = nt.nodes.new("ShaderNodeMath")
        c_mul.operation = "MULTIPLY"
        c_mul.inputs[1].default_value = float(heat_soot_carve)
        nt.links.new(heat_sock, c_mul.inputs[0])

        c_keep = nt.nodes.new("ShaderNodeMath")
        c_keep.operation = "SUBTRACT"
        c_keep.use_clamp = True
        c_keep.inputs[0].default_value = 1.0
        nt.links.new(c_mul.outputs[0], c_keep.inputs[1])

        c_den = nt.nodes.new("ShaderNodeMath")
        c_den.operation = "MULTIPLY"
        nt.links.new(dens_2.outputs[0], c_den.inputs[0])
        nt.links.new(c_keep.outputs[0], c_den.inputs[1])

        f_den = nt.nodes.new("ShaderNodeMath")
        f_den.operation = "MULTIPLY"
        f_den.inputs[1].default_value = 0.42
        nt.links.new(heat_sock, f_den.inputs[0])

        c_add = nt.nodes.new("ShaderNodeMath")
        c_add.operation = "ADD"
        nt.links.new(c_den.outputs[0], c_add.inputs[0])
        nt.links.new(f_den.outputs[0], c_add.inputs[1])
        dens_base_sock = c_add.outputs[0]

    dens_out = nt.nodes.new("ShaderNodeMath")
    dens_out.operation = "MULTIPLY"
    dens_out.inputs[1].default_value = float(density_scale)
    nt.links.new(dens_base_sock, dens_out.inputs[0])

    # Optional integrated Mach shock-crest standing waves along core centerline (+Y)
    if mach_bands > 1e-4:
        ymul = nt.nodes.new("ShaderNodeMath")
        ymul.operation = "MULTIPLY"
        ymul.inputs[1].default_value = float(mach_freq)
        nt.links.new(sep.outputs["Y"], ymul.inputs[0])

        yph = nt.nodes.new("ShaderNodeMath")
        yph.operation = "SUBTRACT"
        yph.inputs[1].default_value = float(mach_phase)
        nt.links.new(ymul.outputs[0], yph.inputs[0])

        ysin = nt.nodes.new("ShaderNodeMath")
        ysin.operation = "SINE"
        nt.links.new(yph.outputs[0], ysin.inputs[0])

        ymap = nt.nodes.new("ShaderNodeMapRange")
        ymap.clamp = True
        ymap.inputs["From Min"].default_value = -0.2
        ymap.inputs["From Max"].default_value = 1.0
        ymap.inputs["To Min"].default_value = 0.0
        ymap.inputs["To Max"].default_value = 1.0
        nt.links.new(ysin.outputs[0], ymap.inputs["Value"])

        # Restrict Mach shock bands near the flame centerline (|X| small)
        xabs = nt.nodes.new("ShaderNodeMath")
        xabs.operation = "ABSOLUTE"
        nt.links.new(sep.outputs["X"], xabs.inputs[0])

        xcore = nt.nodes.new("ShaderNodeMapRange")
        xcore.interpolation_type = "SMOOTHSTEP"
        xcore.clamp = True
        xcore.inputs["From Min"].default_value = 0.05
        xcore.inputs["From Max"].default_value = 0.42
        xcore.inputs["To Min"].default_value = 1.0
        xcore.inputs["To Max"].default_value = 0.0
        nt.links.new(xabs.outputs[0], xcore.inputs["Value"])

        m_band = nt.nodes.new("ShaderNodeMath")
        m_band.operation = "MULTIPLY"
        nt.links.new(ymap.outputs["Result"], m_band.inputs[0])
        nt.links.new(xcore.outputs["Result"], m_band.inputs[1])

        m_gain = nt.nodes.new("ShaderNodeMath")
        m_gain.operation = "MULTIPLY_ADD"
        m_gain.inputs[1].default_value = float(mach_bands)
        m_gain.inputs[2].default_value = 1.0
        nt.links.new(m_band.outputs[0], m_gain.inputs[0])

        h_boost = nt.nodes.new("ShaderNodeMath")
        h_boost.operation = "MULTIPLY"
        nt.links.new(heat_sock, h_boost.inputs[0])
        nt.links.new(m_gain.outputs[0], h_boost.inputs[1])
        heat_sock = h_boost.outputs[0]

    # Emission color: custom multi-stop ramp, physical Blackbody, or 3-stop saturated ramp under AgX - Punchy
    if fire_ramp_stops is not None:
        ramp = _build_color_ramp_node(nt, heat_sock, fire_ramp_stops)
        em_col_sock = ramp.outputs["Color"]
    elif use_blackbody:
        t_pow = nt.nodes.new("ShaderNodeMath")
        t_pow.operation = "POWER"
        t_pow.inputs[1].default_value = float(temp_power)
        nt.links.new(heat_sock, t_pow.inputs[0])

        t_map = nt.nodes.new("ShaderNodeMapRange")
        t_map.clamp = True
        t_map.inputs["From Min"].default_value = 0.0
        t_map.inputs["From Max"].default_value = 1.0
        t_map.inputs["To Min"].default_value = float(temp_low)
        t_map.inputs["To Max"].default_value = float(temp_high)
        nt.links.new(t_pow.outputs[0], t_map.inputs["Value"])

        bb = nt.nodes.new("ShaderNodeBlackbody")
        nt.links.new(t_map.outputs["Result"], bb.inputs["Temperature"])
        em_col_sock = bb.outputs["Color"]
    else:
        ramp = nt.nodes.new("ShaderNodeValToRGB")
        el = ramp.color_ramp.elements
        el[0].position = 0.05
        el[0].color = (emit_outer[0], emit_outer[1], emit_outer[2], 1.0)
        el[1].position = 0.88
        el[1].color = (emit_inner[0], emit_inner[1], emit_inner[2], 1.0)
        emid = el.new(0.45)
        emid.color = (emit_mid[0], emit_mid[1], emit_mid[2], 1.0)
        nt.links.new(heat_sock, ramp.inputs["Fac"])
        em_col_sock = ramp.outputs["Color"]

    h_pow = nt.nodes.new("ShaderNodeMath")
    h_pow.operation = "POWER"
    h_pow.inputs[1].default_value = float(heat_power)
    nt.links.new(heat_sock, h_pow.inputs[0])

    em_mul = nt.nodes.new("ShaderNodeMath")
    em_mul.operation = "MULTIPLY"
    em_mul.inputs[1].default_value = float(emit_strength)
    nt.links.new(h_pow.outputs[0], em_mul.inputs[0])

    if smoke_rim_tint is not None:
        smk_ramp = _build_color_ramp_node(
            nt,
            dens_2.outputs[0],
            ((0.0, smoke_rim_tint), (0.58, smoke_color)),
        )
        nt.links.new(smk_ramp.outputs["Color"], vol.inputs["Color"])
    else:
        vol.inputs["Color"].default_value = (smoke_color[0], smoke_color[1], smoke_color[2], 1.0)
    vol.inputs["Anisotropy"].default_value = float(anisotropy)
    nt.links.new(dens_out.outputs[0], vol.inputs["Density"])
    nt.links.new(em_col_sock, vol.inputs["Emission Color"])
    nt.links.new(em_mul.outputs[0], vol.inputs["Emission Strength"])
    vol.inputs["Blackbody Intensity"].default_value = 0.0
    nt.links.new(vol.outputs["Volume"], out.inputs["Volume"])
    return mat


def make_blackbody_mantaflow_mat(
    name,
    smoke_color=(0.10, 0.095, 0.115),
    smoke_rim_tint=None,
    soot_density=5.2,
    density_min=0.075,
    anisotropy=0.40,
    temp_low=1150.0,
    temp_high=4700.0,
    temp_power=2.35,
    fire_strength=28.0,
    flame_power=1.95,
    heat_min=0.08,
    heat_max=0.90,
    temp_min=1.65,
    temp_max=2.90,
    temp_weight=0.28,
    flame_density_boost=1.25,
    flame_soot_carve=0.65,
    smoke_glow=0.02,
    fade_center=(0.0, 0.0, 0.0),
    fade_radii=(1.42, 1.42, 1.80),
    fade_start=0.72,
    fade_end=0.96,
    fade_warp=0.14,
    xy_safe_min=1.34,
    xy_safe_max=1.52,
    fire_ramp_stops=None,
    return_controls=False,
    volume_interpolation="CUBIC",
    volume_step_rate=0.55,
    turb_strength=0.0,
    turb_scale=3.4,
    turb_warp=0.34,
    turb_heat_boost=0.36,
    turb_density_feather=0.24,
):
    """Physically-lit Mantaflow Cycles volume: backlit sculptural soot + forge-fire + organic radial fade.

    Uses tricubic volume interpolation (CUBIC) + optional 3D multi-octave domain-warped procedural
    turbulence modulation so voxel cell boundaries dissolve completely into organic curling flames
    and smoke billows, paired with noise-warped ellipsoidal boundary attenuation guaranteeing
    border_max_alpha == 0.
    Returns (material, fire_scale_value_node) by default, or (material, controls_dict) when return_controls=True.
    """
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    if hasattr(mat, "cycles"):
        if hasattr(mat.cycles, "volume_interpolation") and volume_interpolation:
            mat.cycles.volume_interpolation = str(volume_interpolation).upper()
        if hasattr(mat.cycles, "volume_step_rate") and volume_step_rate is not None:
            mat.cycles.volume_step_rate = float(volume_step_rate)
    nt = mat.node_tree
    nt.nodes.clear()

    out = nt.nodes.new("ShaderNodeOutputMaterial")
    vol = nt.nodes.new("ShaderNodeVolumePrincipled")

    att_den = nt.nodes.new("ShaderNodeAttribute")
    att_den.attribute_name = "density"
    att_fl = nt.nodes.new("ShaderNodeAttribute")
    att_fl.attribute_name = "flame"
    att_temp = nt.nodes.new("ShaderNodeAttribute")
    att_temp.attribute_name = "temperature"

    # Noise-warped ellipsoidal interior boundary mask (100% organic edges, zero flat walls!)
    geo = nt.nodes.new("ShaderNodeNewGeometry")
    pos_rel = nt.nodes.new("ShaderNodeVectorMath")
    pos_rel.operation = "SUBTRACT"
    pos_rel.inputs[1].default_value = (float(fade_center[0]), float(fade_center[1]), float(fade_center[2]))
    nt.links.new(geo.outputs["Position"], pos_rel.inputs[0])

    pos_norm = nt.nodes.new("ShaderNodeVectorMath")
    pos_norm.operation = "DIVIDE"
    pos_norm.inputs[1].default_value = (
        max(0.1, float(fade_radii[0])),
        max(0.1, float(fade_radii[1])),
        max(0.1, float(fade_radii[2])),
    )
    nt.links.new(pos_rel.outputs["Vector"], pos_norm.inputs[0])

    ellip_r = nt.nodes.new("ShaderNodeVectorMath")
    ellip_r.operation = "LENGTH"
    nt.links.new(pos_norm.outputs["Vector"], ellip_r.inputs[0])

    edge_nz = nt.nodes.new("ShaderNodeTexNoise")
    edge_nz.inputs["Scale"].default_value = 2.8
    edge_nz.inputs["Detail"].default_value = 5.0
    edge_nz.inputs["Roughness"].default_value = 0.64
    nt.links.new(pos_rel.outputs["Vector"], edge_nz.inputs["Vector"])

    edge_warp = nt.nodes.new("ShaderNodeMapRange")
    edge_warp.inputs["From Min"].default_value = 0.25
    edge_warp.inputs["From Max"].default_value = 0.78
    edge_warp.inputs["To Min"].default_value = -float(fade_warp)
    edge_warp.inputs["To Max"].default_value = float(fade_warp)
    nt.links.new(edge_nz.outputs["Fac"], edge_warp.inputs["Value"])

    warped_r = nt.nodes.new("ShaderNodeMath")
    warped_r.operation = "ADD"
    nt.links.new(ellip_r.outputs["Value"], warped_r.inputs[0])
    nt.links.new(edge_warp.outputs["Result"], warped_r.inputs[1])

    # Organic feathered edge mask
    org_fade = nt.nodes.new("ShaderNodeMapRange")
    org_fade.interpolation_type = "SMOOTHSTEP"
    org_fade.clamp = True
    org_fade.inputs["From Min"].default_value = float(fade_start)
    org_fade.inputs["From Max"].default_value = float(fade_end)
    org_fade.inputs["To Min"].default_value = 1.0
    org_fade.inputs["To Max"].default_value = 0.0
    nt.links.new(warped_r.outputs[0], org_fade.inputs["Value"])

    # Absolute outer radial safety clamp in XY (tile border is 2.0)
    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(geo.outputs["Position"], sep.inputs["Vector"])
    xy_vec = nt.nodes.new("ShaderNodeCombineXYZ")
    nt.links.new(sep.outputs["X"], xy_vec.inputs["X"])
    nt.links.new(sep.outputs["Y"], xy_vec.inputs["Y"])
    xy_vec.inputs["Z"].default_value = 0.0
    xy_len = nt.nodes.new("ShaderNodeVectorMath")
    xy_len.operation = "LENGTH"
    nt.links.new(xy_vec.outputs["Vector"], xy_len.inputs[0])

    xy_safe = nt.nodes.new("ShaderNodeMapRange")
    xy_safe.interpolation_type = "SMOOTHSTEP"
    xy_safe.clamp = True
    xy_safe.inputs["From Min"].default_value = float(xy_safe_min)
    xy_safe.inputs["From Max"].default_value = float(xy_safe_max)
    xy_safe.inputs["To Min"].default_value = 1.0
    xy_safe.inputs["To Max"].default_value = 0.0
    nt.links.new(xy_len.outputs["Value"], xy_safe.inputs["Value"])

    edge_mask = nt.nodes.new("ShaderNodeMath")
    edge_mask.operation = "MULTIPLY"
    nt.links.new(org_fade.outputs["Result"], edge_mask.inputs[0])
    nt.links.new(xy_safe.outputs["Result"], edge_mask.inputs[1])

    # Per-frame controllable density erosion threshold + optional late turbulent wisp breakup
    density_min_node = nt.nodes.new("ShaderNodeValue")
    density_min_node.name = "SootDensityMin"
    density_min_node.outputs[0].default_value = float(density_min)

    clean_den = nt.nodes.new("ShaderNodeMapRange")
    clean_den.interpolation_type = "SMOOTHSTEP"
    clean_den.clamp = True
    clean_den.inputs["From Max"].default_value = 1.0
    clean_den.inputs["To Min"].default_value = 0.0
    clean_den.inputs["To Max"].default_value = 1.0
    nt.links.new(att_den.outputs["Fac"], clean_den.inputs["Value"])
    nt.links.new(density_min_node.outputs[0], clean_den.inputs["From Min"])

    late_erode_node = nt.nodes.new("ShaderNodeValue")
    late_erode_node.name = "LateErodeScale"
    late_erode_node.outputs[0].default_value = 0.0

    erode_nz = nt.nodes.new("ShaderNodeTexNoise")
    erode_nz.noise_dimensions = "4D"
    erode_nz.inputs["Scale"].default_value = 2.4
    erode_nz.inputs["Detail"].default_value = 6.0
    erode_nz.inputs["Roughness"].default_value = 0.70
    erode_nz.inputs["Distortion"].default_value = 1.15
    erode_w_node = nt.nodes.new("ShaderNodeValue")
    erode_w_node.name = "LateErodeW"
    erode_w_node.outputs[0].default_value = 0.0
    nt.links.new(pos_rel.outputs["Vector"], erode_nz.inputs["Vector"])
    nt.links.new(erode_w_node.outputs[0], erode_nz.inputs["W"])

    erode_wisp = nt.nodes.new("ShaderNodeMapRange")
    erode_wisp.interpolation_type = "SMOOTHSTEP"
    erode_wisp.clamp = True
    erode_wisp.inputs["From Min"].default_value = 0.40
    erode_wisp.inputs["From Max"].default_value = 0.74
    erode_wisp.inputs["To Min"].default_value = 0.0
    erode_wisp.inputs["To Max"].default_value = 1.0
    nt.links.new(erode_nz.outputs["Fac"], erode_wisp.inputs["Value"])

    # Compute factor = 1.0 - LateErodeScale * (1.0 - erode_wisp) (exact 1.0 when LateErodeScale == 0.0)
    inv_ew = nt.nodes.new("ShaderNodeMath")
    inv_ew.operation = "SUBTRACT"
    inv_ew.inputs[0].default_value = 1.0
    nt.links.new(erode_wisp.outputs["Result"], inv_ew.inputs[1])

    ew_amt = nt.nodes.new("ShaderNodeMath")
    ew_amt.operation = "MULTIPLY"
    nt.links.new(late_erode_node.outputs[0], ew_amt.inputs[0])
    nt.links.new(inv_ew.outputs["Value"], ew_amt.inputs[1])

    ew_keep = nt.nodes.new("ShaderNodeMath")
    ew_keep.operation = "SUBTRACT"
    ew_keep.use_clamp = True
    ew_keep.inputs[0].default_value = 1.0
    nt.links.new(ew_amt.outputs["Value"], ew_keep.inputs[1])

    eroded_den = nt.nodes.new("ShaderNodeMath")
    eroded_den.operation = "MULTIPLY"
    nt.links.new(clean_den.outputs["Result"], eroded_den.inputs[0])
    nt.links.new(ew_keep.outputs["Value"], eroded_den.inputs[1])

    # Optional 3D multi-octave domain-warped procedural turbulence modulation (dissolves any faint
    # Mantaflow grid structure into silky curling flame filaments and feathered turbulent smoke!)
    turb_w_node = nt.nodes.new("ShaderNodeValue")
    turb_w_node.name = "TurbW"
    turb_w_node.outputs[0].default_value = 0.0

    den_mod_sock = eroded_den.outputs["Value"]
    turb_heat_mul_sock = None
    if float(turb_strength) > 1e-4:
        # Octave 1: lightweight 3D domain warp vector for genuine swirling fluid filaments
        warp_nz = nt.nodes.new("ShaderNodeTexNoise")
        warp_nz.noise_dimensions = "3D"
        warp_nz.inputs["Scale"].default_value = float(turb_scale) * 0.58
        warp_nz.inputs["Detail"].default_value = 2.0
        warp_nz.inputs["Roughness"].default_value = 0.58
        nt.links.new(pos_rel.outputs["Vector"], warp_nz.inputs["Vector"])

        warp_c = nt.nodes.new("ShaderNodeVectorMath")
        warp_c.operation = "SUBTRACT"
        warp_c.inputs[1].default_value = (0.5, 0.5, 0.5)
        nt.links.new(warp_nz.outputs["Color"], warp_c.inputs[0])

        warp_sc = nt.nodes.new("ShaderNodeVectorMath")
        warp_sc.operation = "SCALE"
        warp_sc.inputs["Scale"].default_value = float(turb_warp)
        nt.links.new(warp_c.outputs["Vector"], warp_sc.inputs[0])

        warped_pos = nt.nodes.new("ShaderNodeVectorMath")
        warped_pos.operation = "ADD"
        nt.links.new(pos_rel.outputs["Vector"], warped_pos.inputs[0])
        nt.links.new(warp_sc.outputs["Vector"], warped_pos.inputs[1])

        # Octave 2: primary curling 4D turbulence (lean detail for fast Cycles raymarching)
        t_nz1 = nt.nodes.new("ShaderNodeTexNoise")
        t_nz1.noise_dimensions = "4D"
        t_nz1.inputs["Scale"].default_value = float(turb_scale)
        t_nz1.inputs["Detail"].default_value = 3.5
        t_nz1.inputs["Roughness"].default_value = 0.66
        t_nz1.inputs["Distortion"].default_value = 0.90
        nt.links.new(warped_pos.outputs["Vector"], t_nz1.inputs["Vector"])
        nt.links.new(turb_w_node.outputs[0], t_nz1.inputs["W"])

        # Octave 3: fine high-frequency 3D wisp filaments advected smoothly with TurbW
        t_adv = nt.nodes.new("ShaderNodeCombineXYZ")
        t_adv.inputs["X"].default_value = 0.0
        t_adv_y = nt.nodes.new("ShaderNodeMath")
        t_adv_y.operation = "MULTIPLY"
        t_adv_y.inputs[1].default_value = -0.18
        nt.links.new(turb_w_node.outputs[0], t_adv_y.inputs[0])
        nt.links.new(t_adv_y.outputs[0], t_adv.inputs["Y"])
        t_adv.inputs["Z"].default_value = 0.0

        t_pos2 = nt.nodes.new("ShaderNodeVectorMath")
        t_pos2.operation = "ADD"
        nt.links.new(warped_pos.outputs["Vector"], t_pos2.inputs[0])
        nt.links.new(t_adv.outputs["Vector"], t_pos2.inputs[1])

        t_nz2 = nt.nodes.new("ShaderNodeTexNoise")
        t_nz2.noise_dimensions = "3D"
        t_nz2.inputs["Scale"].default_value = float(turb_scale) * 2.25
        t_nz2.inputs["Detail"].default_value = 2.5
        t_nz2.inputs["Roughness"].default_value = 0.62
        nt.links.new(t_pos2.outputs["Vector"], t_nz2.inputs["Vector"])

        t_w_lo = nt.nodes.new("ShaderNodeMath")
        t_w_lo.operation = "MULTIPLY"
        t_w_lo.inputs[1].default_value = 0.64
        nt.links.new(t_nz1.outputs["Fac"], t_w_lo.inputs[0])

        t_w_hi = nt.nodes.new("ShaderNodeMath")
        t_w_hi.operation = "MULTIPLY"
        t_w_hi.inputs[1].default_value = 0.36
        nt.links.new(t_nz2.outputs["Fac"], t_w_hi.inputs[0])

        t_blend = nt.nodes.new("ShaderNodeMath")
        t_blend.operation = "ADD"
        nt.links.new(t_w_lo.outputs[0], t_blend.inputs[0])
        nt.links.new(t_w_hi.outputs[0], t_blend.inputs[1])

        # Organic density feathering multiplier (vanishes cleanly where density == 0)
        df_amp = max(0.0, min(0.65, float(turb_density_feather) * (0.55 + 0.45 * float(turb_strength))))
        den_turb_map = nt.nodes.new("ShaderNodeMapRange")
        den_turb_map.interpolation_type = "SMOOTHSTEP"
        den_turb_map.clamp = True
        den_turb_map.inputs["From Min"].default_value = 0.24
        den_turb_map.inputs["From Max"].default_value = 0.78
        den_turb_map.inputs["To Min"].default_value = max(0.25, 1.0 - df_amp)
        den_turb_map.inputs["To Max"].default_value = 1.0 + df_amp * 0.88
        nt.links.new(t_blend.outputs[0], den_turb_map.inputs["Value"])

        den_mod = nt.nodes.new("ShaderNodeMath")
        den_mod.operation = "MULTIPLY"
        nt.links.new(eroded_den.outputs["Value"], den_mod.inputs[0])
        nt.links.new(den_turb_map.outputs["Result"], den_mod.inputs[1])
        den_mod_sock = den_mod.outputs["Value"]

        # Organic flame curling multiplier (breaks up any voxel cell uniformity before power curves!)
        hf_amp = max(0.0, min(0.75, float(turb_heat_boost) * (0.60 + 0.40 * float(turb_strength))))
        heat_turb_map = nt.nodes.new("ShaderNodeMapRange")
        heat_turb_map.interpolation_type = "SMOOTHSTEP"
        heat_turb_map.clamp = True
        heat_turb_map.inputs["From Min"].default_value = 0.24
        heat_turb_map.inputs["From Max"].default_value = 0.78
        heat_turb_map.inputs["To Min"].default_value = max(0.22, 1.0 - hf_amp)
        heat_turb_map.inputs["To Max"].default_value = 1.0 + hf_amp * 0.95
        nt.links.new(t_blend.outputs[0], heat_turb_map.inputs["Value"])
        turb_heat_mul_sock = heat_turb_map.outputs["Result"]

    # Combine flame with optional high-temperature inner pockets (when temp_weight == 0, pure high-res flame!)
    if float(temp_weight) > 1e-4:
        temp_remap = nt.nodes.new("ShaderNodeMapRange")
        temp_remap.clamp = True
        temp_remap.inputs["From Min"].default_value = float(temp_min)
        temp_remap.inputs["From Max"].default_value = float(temp_max)
        temp_remap.inputs["To Min"].default_value = 0.0
        temp_remap.inputs["To Max"].default_value = float(temp_weight)
        nt.links.new(att_temp.outputs["Fac"], temp_remap.inputs["Value"])

        raw_heat = nt.nodes.new("ShaderNodeMath")
        raw_heat.operation = "MAXIMUM"
        nt.links.new(att_fl.outputs["Fac"], raw_heat.inputs[0])
        nt.links.new(temp_remap.outputs["Result"], raw_heat.inputs[1])
        heat_in_sock = raw_heat.outputs["Value"]
    else:
        heat_in_sock = att_fl.outputs["Fac"]

    if turb_heat_mul_sock is not None:
        heat_mod = nt.nodes.new("ShaderNodeMath")
        heat_mod.operation = "MULTIPLY"
        nt.links.new(heat_in_sock, heat_mod.inputs[0])
        nt.links.new(turb_heat_mul_sock, heat_mod.inputs[1])
        heat_in_sock = heat_mod.outputs["Value"]

    hot_raw = nt.nodes.new("ShaderNodeMapRange")
    hot_raw.interpolation_type = "SMOOTHSTEP"
    hot_raw.clamp = True
    hot_raw.inputs["From Min"].default_value = float(heat_min)
    hot_raw.inputs["From Max"].default_value = float(heat_max)
    hot_raw.inputs["To Min"].default_value = 0.0
    hot_raw.inputs["To Max"].default_value = 1.0
    nt.links.new(heat_in_sock, hot_raw.inputs["Value"])

    # Carve opaque soot inside active flame pockets so internal fire roars cleanly
    carve_mul = nt.nodes.new("ShaderNodeMath")
    carve_mul.operation = "MULTIPLY"
    carve_mul.inputs[1].default_value = float(flame_soot_carve)
    nt.links.new(hot_raw.outputs["Result"], carve_mul.inputs[0])

    soot_keep = nt.nodes.new("ShaderNodeMath")
    soot_keep.operation = "SUBTRACT"
    soot_keep.use_clamp = True
    soot_keep.inputs[0].default_value = 1.0
    nt.links.new(carve_mul.outputs["Value"], soot_keep.inputs[1])

    carved_den = nt.nodes.new("ShaderNodeMath")
    carved_den.operation = "MULTIPLY"
    nt.links.new(den_mod_sock, carved_den.inputs[0])
    nt.links.new(soot_keep.outputs["Value"], carved_den.inputs[1])

    soot_scale_node = nt.nodes.new("ShaderNodeValue")
    soot_scale_node.name = "SootDensityScale"
    soot_scale_node.outputs[0].default_value = float(soot_density)

    den_boost = nt.nodes.new("ShaderNodeMath")
    den_boost.operation = "MULTIPLY"
    nt.links.new(carved_den.outputs["Value"], den_boost.inputs[0])
    nt.links.new(soot_scale_node.outputs[0], den_boost.inputs[1])

    flame_den = nt.nodes.new("ShaderNodeMath")
    flame_den.operation = "MULTIPLY"
    flame_den.inputs[1].default_value = float(flame_density_boost)
    nt.links.new(hot_raw.outputs["Result"], flame_den.inputs[0])

    total_den = nt.nodes.new("ShaderNodeMath")
    total_den.operation = "ADD"
    nt.links.new(den_boost.outputs["Value"], total_den.inputs[0])
    nt.links.new(flame_den.outputs["Value"], total_den.inputs[1])

    feathered_den = nt.nodes.new("ShaderNodeMath")
    feathered_den.operation = "MULTIPLY"
    nt.links.new(total_den.outputs["Value"], feathered_den.inputs[0])
    nt.links.new(edge_mask.outputs["Value"], feathered_den.inputs[1])
    nt.links.new(feathered_den.outputs["Value"], vol.inputs["Density"])

    # Sculpted backlit charcoal soot ramp (luminous rim scatter -> dark charcoal interior)
    soot_ramp = nt.nodes.new("ShaderNodeValToRGB")
    els = soot_ramp.color_ramp.elements
    rim_col = smoke_rim_tint or (
        min(1.0, smoke_color[0] * 2.8 + 0.09),
        min(1.0, smoke_color[1] * 2.7 + 0.08),
        min(1.0, smoke_color[2] * 3.0 + 0.10),
    )
    els[0].position = 0.0
    els[0].color = (rim_col[0], rim_col[1], rim_col[2], 1.0)
    els[1].position = 0.55
    els[1].color = (smoke_color[0], smoke_color[1], smoke_color[2], 1.0)
    nt.links.new(clean_den.outputs["Result"], soot_ramp.inputs["Fac"])
    nt.links.new(soot_ramp.outputs["Color"], vol.inputs["Color"])
    vol.inputs["Anisotropy"].default_value = float(anisotropy)

    # High-contrast fire emission: custom AgX-safe forge ramp or Blackbody curve
    hot_masked = nt.nodes.new("ShaderNodeMath")
    hot_masked.operation = "MULTIPLY"
    nt.links.new(hot_raw.outputs["Result"], hot_masked.inputs[0])
    nt.links.new(edge_mask.outputs["Value"], hot_masked.inputs[1])

    temp_curve = nt.nodes.new("ShaderNodeMath")
    temp_curve.operation = "POWER"
    temp_curve.inputs[1].default_value = float(temp_power)
    nt.links.new(hot_masked.outputs["Value"], temp_curve.inputs[0])

    if fire_ramp_stops is not None:
        fire_ramp = _build_color_ramp_node(nt, temp_curve.outputs["Value"], fire_ramp_stops)
        nt.links.new(fire_ramp.outputs["Color"], vol.inputs["Emission Color"])
    else:
        temp_map = nt.nodes.new("ShaderNodeMapRange")
        temp_map.clamp = True
        temp_map.inputs["From Min"].default_value = 0.0
        temp_map.inputs["From Max"].default_value = 1.0
        temp_map.inputs["To Min"].default_value = float(temp_low)
        temp_map.inputs["To Max"].default_value = float(temp_high)
        nt.links.new(temp_curve.outputs["Value"], temp_map.inputs["Value"])

        bb = nt.nodes.new("ShaderNodeBlackbody")
        nt.links.new(temp_map.outputs["Result"], bb.inputs["Temperature"])
        nt.links.new(bb.outputs["Color"], vol.inputs["Emission Color"])

    heat_pow = nt.nodes.new("ShaderNodeMath")
    heat_pow.operation = "POWER"
    heat_pow.inputs[1].default_value = float(flame_power)
    nt.links.new(hot_masked.outputs["Value"], heat_pow.inputs[0])

    frame_scale = nt.nodes.new("ShaderNodeValue")
    frame_scale.name = "FireCoolingScale"
    frame_scale.outputs[0].default_value = float(fire_strength)

    em_fire = nt.nodes.new("ShaderNodeMath")
    em_fire.operation = "MULTIPLY"
    nt.links.new(heat_pow.outputs["Value"], em_fire.inputs[0])
    nt.links.new(frame_scale.outputs[0], em_fire.inputs[1])

    smoke_glow_node = nt.nodes.new("ShaderNodeValue")
    smoke_glow_node.name = "SmokeGlowScale"
    smoke_glow_node.outputs[0].default_value = float(smoke_glow)

    em_smoke = nt.nodes.new("ShaderNodeMath")
    em_smoke.operation = "MULTIPLY"
    nt.links.new(clean_den.outputs["Result"], em_smoke.inputs[0])
    nt.links.new(smoke_glow_node.outputs[0], em_smoke.inputs[1])

    em_smoke_m = nt.nodes.new("ShaderNodeMath")
    em_smoke_m.operation = "MULTIPLY"
    nt.links.new(em_smoke.outputs[0], em_smoke_m.inputs[0])
    nt.links.new(edge_mask.outputs["Value"], em_smoke_m.inputs[1])

    em_sum = nt.nodes.new("ShaderNodeMath")
    em_sum.operation = "ADD"
    nt.links.new(em_fire.outputs["Value"], em_sum.inputs[0])
    nt.links.new(em_smoke_m.outputs["Value"], em_sum.inputs[1])

    nt.links.new(em_sum.outputs["Value"], vol.inputs["Emission Strength"])
    vol.inputs["Blackbody Intensity"].default_value = 0.0
    nt.links.new(vol.outputs["Volume"], out.inputs["Volume"])
    if return_controls:
        return mat, {
            "fire_scale": frame_scale,
            "density_scale": soot_scale_node,
            "density_min": density_min_node,
            "smoke_glow": smoke_glow_node,
            "late_erode": late_erode_node,
            "late_erode_w": erode_w_node,
            "turb_w": turb_w_node,
        }
    return mat, frame_scale
