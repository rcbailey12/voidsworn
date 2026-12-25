"""Shared Blender 4.5 Cycles (OPTIX/CUDA) + Mantaflow helpers for Issue 3562 Stage 1 (Pick A).

Reuses tools/blender/vfx/route_common.py and tools/blender/vfx/gas_cache.py.
Never writes into godot/fx/atlases/ during Stage 1.
"""
from __future__ import annotations

import json
import math
import os
import pathlib
import random
import sys
from contextlib import chdir

import bmesh
import bpy
from mathutils import Euler, Matrix, Vector

HERE = pathlib.Path(__file__).resolve().parent
VFX_DIR = HERE.parent
ROOT = HERE.parents[3]
for p in (str(HERE), str(VFX_DIR)):
    if p not in sys.path:
        sys.path.insert(0, p)

import gas_cache
import route_common as route
from specs import DOMAIN_SIZE

LOOK_FILE = ROOT / "godot/fx/faction_looks.json"


def load_faction_looks() -> dict:
    return json.loads(LOOK_FILE.read_text(encoding="utf-8"))


def reset_scene(frame_end: int = 32, fps: int = 30):
    sc = route.reset(frame_end=frame_end)
    sc.render.fps = fps
    sc.use_gravity = False
    sc.gravity = (0.0, 0.0, 0.0)
    return sc


def configure_color_management(
    sc,
    *,
    view_transform: str = "AgX",
    look: str = "AgX - Punchy",
    exposure: float = 0.0,
):
    """Apply filmic AgX color management with safe enum fallbacks (prevents flat #FFFFFF clipping)."""
    vt_candidates = [view_transform, "AgX", "Filmic", "Standard"]
    chosen_vt = None
    for vt in vt_candidates:
        if not vt:
            continue
        try:
            sc.view_settings.view_transform = vt
            chosen_vt = sc.view_settings.view_transform
            break
        except Exception:
            continue
    if chosen_vt is None:
        chosen_vt = sc.view_settings.view_transform

    if chosen_vt == "AgX":
        look_candidates = [look, "AgX - Punchy", "AgX - Medium High Contrast", "AgX - Base Contrast", "None"]
    else:
        look_candidates = [look, "None"]
    chosen_look = "None"
    for lk in look_candidates:
        if not lk:
            continue
        try:
            sc.view_settings.look = lk
            chosen_look = sc.view_settings.look
            break
        except Exception:
            continue
    sc.view_settings.exposure = float(exposure)
    return chosen_vt, chosen_look


def setup_cycles(
    sc,
    tile: int,
    *,
    cpu: bool = False,
    samples: int = 64,
    denoise: bool = True,
    cpu_denoise: bool = False,
    max_bounces: int = 8,
    diffuse_bounces: int = 3,
    glossy_bounces: int = 4,
    transmission_bounces: int = 8,
    volume_bounces: int = 2,
    transparent_max_bounces: int = 16,
    volume_step_rate: float = 0.50,
    sample_clamp_indirect: float = 10.0,
    view_transform: str = "AgX",
    look: str = "AgX - Punchy",
    exposure: float = 0.0,
    seed: int = 3562,
):
    """Configure Cycles for RTX 5080 OPTIX (with CUDA fallback). Refuses CPU unless cpu=True."""
    sc.render.engine = "CYCLES"
    sc.cycles.samples = int(samples)
    sc.cycles.use_adaptive_sampling = True
    sc.cycles.adaptive_threshold = 0.015
    sc.cycles.seed = int(seed)
    sc.cycles.max_bounces = max_bounces
    sc.cycles.diffuse_bounces = diffuse_bounces
    sc.cycles.glossy_bounces = glossy_bounces
    sc.cycles.transmission_bounces = transmission_bounces
    sc.cycles.volume_bounces = volume_bounces
    sc.cycles.transparent_max_bounces = transparent_max_bounces
    sc.cycles.volume_step_rate = volume_step_rate
    sc.cycles.volume_max_steps = 1024 if volume_step_rate <= 0.26 else 512
    sc.cycles.sample_clamp_direct = 0.0
    sc.cycles.sample_clamp_indirect = float(sample_clamp_indirect)

    def _enable_oidn(fallback_optix: bool = False):
        for cand in (("OPENIMAGEDENOISE", "OPTIX") if fallback_optix else ("OPENIMAGEDENOISE",)):
            try:
                sc.cycles.denoiser = cand
                if cand == "OPENIMAGEDENOISE":
                    try:
                        sc.cycles.denoising_input_passes = "RGB_ALBEDO_NORMAL"
                    except Exception:
                        pass
                    try:
                        sc.cycles.denoising_prefilter = "ACCURATE"
                    except Exception:
                        pass
                return cand
            except Exception:
                continue
        return None

    if cpu:
        sc.cycles.device = "CPU"
        use_cpu_oidn = cpu_denoise or (os.environ.get("PICK_A_CPU_DENOISE") == "1")
        if use_cpu_oidn and denoise:
            sc.cycles.use_denoising = True
            _enable_oidn(fallback_optix=False)
        else:
            sc.cycles.use_denoising = False
        backend = "CPU"
        devices = ["CPU"]
    else:
        addon = bpy.context.preferences.addons.get("cycles")
        if addon is None:
            raise RuntimeError("Cycles addon is not enabled in this Blender environment")
        prefs = addon.preferences
        chosen_backend = None
        chosen_devices = []
        for candidate in ("OPTIX", "CUDA"):
            try:
                prefs.compute_device_type = candidate
                prefs.get_devices()
            except Exception:
                continue
            found = [d for d in prefs.devices if d.type == candidate]
            if found:
                chosen_backend = candidate
                chosen_devices = found
                break
        if not chosen_backend or not chosen_devices:
            raise RuntimeError(
                "RTX GPU (OPTIX or CUDA) is required for Pick A production bakes; "
                "refusing silent CPU fallback (pass --cpu only for sandbox selftests)."
            )
        for dev in prefs.devices:
            dev.use = dev.type == chosen_backend
        sc.cycles.device = "GPU"
        sc.cycles.use_denoising = bool(denoise)
        chosen_denoiser = "NONE"
        if denoise:
            chosen_denoiser = _enable_oidn(fallback_optix=(chosen_backend == "OPTIX")) or "DEFAULT"
        backend = chosen_backend
        devices = [d.name for d in chosen_devices]
        print(f"CYCLES_GPU backend={backend} denoiser={chosen_denoiser} devices={devices}", flush=True)

    sc.render.resolution_x = int(tile)
    sc.render.resolution_y = int(tile)
    sc.render.resolution_percentage = 100
    sc.render.film_transparent = True
    sc.render.image_settings.file_format = "PNG"
    sc.render.image_settings.color_mode = "RGBA"
    sc.render.image_settings.color_depth = "8"
    configure_color_management(sc, view_transform=view_transform, look=look, exposure=exposure)
    return backend, devices


def setup_ortho_camera(sc, ortho_scale: float = DOMAIN_SIZE, z: float = 8.0):
    camd = bpy.data.cameras.new("pick_a_ortho")
    camd.type = "ORTHO"
    camd.ortho_scale = float(ortho_scale)
    camd.clip_start = 0.1
    camd.clip_end = 50.0
    cam = bpy.data.objects.new("pick_a_camera", camd)
    sc.collection.objects.link(cam)
    cam.location = (0.0, 0.0, float(z))
    cam.rotation_euler = (0.0, 0.0, 0.0)
    sc.camera = cam
    return cam


def setup_world(sc, color=(0.04, 0.045, 0.06), strength: float = 0.20):
    w = bpy.data.worlds.new("pick_a_world")
    w.use_nodes = True
    bg = w.node_tree.nodes["Background"]
    bg.inputs[0].default_value = (color[0], color[1], color[2], 1.0)
    bg.inputs[1].default_value = float(strength)
    sc.world = w
    return w


def add_area_light(sc, name: str, location, energy: float, size: float, color=(1.0, 1.0, 1.0), target=(0.0, 0.0, 0.0)):
    ld = bpy.data.lights.new(name, "AREA")
    ld.energy = float(energy)
    ld.size = float(size)
    ld.color = tuple(color[:3])
    obj = bpy.data.objects.new(name, ld)
    sc.collection.objects.link(obj)
    obj.location = tuple(location)
    direction = Vector(target) - Vector(location)
    obj.rotation_euler = direction.to_track_quat("-Z", "Y").to_euler()
    return obj


def add_point_light(sc, name: str, location, energy: float, radius: float = 0.18, color=(1.0, 1.0, 1.0)):
    ld = bpy.data.lights.new(name, "POINT")
    ld.energy = float(energy)
    ld.shadow_soft_size = float(radius)
    ld.color = tuple(color[:3])
    obj = bpy.data.objects.new(name, ld)
    sc.collection.objects.link(obj)
    obj.location = tuple(location)
    return obj


def build_mantaflow_domain(
    name: str,
    resolution: int,
    cache_dir: pathlib.Path,
    *,
    dissolve: int = 16,
    vorticity: float = 0.85,
    noise: bool = True,
    noise_scale: int = 2,
    noise_strength: float = 1.6,
    noise_pos_scale: float = 2.2,
    noise_time_anim: float = 0.25,
    frame_end: int = 32,
    adaptive: bool = True,
):
    """High-res Mantaflow GAS domain with zero gravity/buoyancy, open borders, and optional wavelet noise."""
    work_cwd = cache_dir.parent
    work_cwd.mkdir(parents=True, exist_ok=True)
    with chdir(work_cwd):
        dom, ds = route.domain(
            name,
            int(resolution),
            cache_dir,
            dissolve=int(dissolve),
            noise=bool(noise),
            vorticity=float(vorticity),
        )
        ds.use_adaptive_domain = bool(adaptive)
        if adaptive:
            ds.adapt_margin = 4
            ds.adapt_threshold = 0.002
        ds.cfl_condition = 4.0
        ds.timesteps_min = 1
        ds.timesteps_max = 4
        ds.cache_frame_start = 1
        ds.cache_frame_end = int(frame_end)
        try:
            ds.openvdb_cache_compress_type = "ZIP"
        except Exception:
            pass
        if noise:
            ds.noise_scale = int(noise_scale)
            ds.noise_strength = float(noise_strength)
            ds.noise_pos_scale = float(noise_pos_scale)
            ds.noise_time_anim = float(noise_time_anim)
    return dom, ds


def bake_mantaflow_domain(dom, work_dir: pathlib.Path) -> float:
    """Bake Mantaflow inside work_dir so wavelet noise tiles stay out of the repo tree."""
    work_dir.mkdir(parents=True, exist_ok=True)
    bpy.context.scene.frame_set(1)
    with chdir(work_dir):
        elapsed = route.bake(dom)
    ds = dom.modifiers["Mantaflow"].domain_settings
    if not ds.has_cache_baked_data:
        raise RuntimeError(f"Mantaflow data did not bake for {dom.name}")
    if ds.use_noise and not ds.has_cache_baked_noise:
        raise RuntimeError(f"Mantaflow noise did not bake for {dom.name}")
    return float(elapsed)


def add_turbulence_field(name: str, location, strength: float, size: float = 0.45, flow: float = 0.5, noise: float = 0.3):
    bpy.ops.object.effector_add(type="TURBULENCE", location=location)
    ob = bpy.context.object
    ob.name = name
    ob.field.strength = float(strength)
    ob.field.size = float(size)
    ob.field.flow = float(flow)
    ob.field.noise = float(noise)
    return ob


def add_vortex_field(name: str, location, strength: float, inflow: float = 0.0):
    bpy.ops.object.effector_add(type="VORTEX", location=location)
    ob = bpy.context.object
    ob.name = name
    ob.field.strength = float(strength)
    ob.field.inflow = float(inflow)
    return ob


def add_spherical_edge_fade(nt, field_socket, start_r: float = 1.50, end_r: float = 1.92):
    """Smooth radial domain feather so volume never clips flat against the 4x4 tile border."""
    geo = nt.nodes.new("ShaderNodeNewGeometry")
    vlen = nt.nodes.new("ShaderNodeVectorMath")
    vlen.operation = "LENGTH"
    nt.links.new(geo.outputs["Position"], vlen.inputs[0])

    fade = nt.nodes.new("ShaderNodeMapRange")
    fade.interpolation_type = "SMOOTHSTEP"
    fade.clamp = True
    fade.inputs["From Min"].default_value = float(start_r)
    fade.inputs["From Max"].default_value = float(end_r)
    fade.inputs["To Min"].default_value = 1.0
    fade.inputs["To Max"].default_value = 0.0
    nt.links.new(vlen.outputs["Value"], fade.inputs["Value"])

    mul = nt.nodes.new("ShaderNodeMath")
    mul.operation = "MULTIPLY"
    nt.links.new(field_socket, mul.inputs[0])
    nt.links.new(fade.outputs["Result"], mul.inputs[1])
    return mul.outputs["Value"], fade.outputs["Result"]


def build_blackbody_soot_material(
    dom,
    name: str,
    *,
    soot_color=(0.085, 0.082, 0.096),
    soot_density: float = 4.2,
    density_min: float = 0.11,
    anisotropy: float = 0.42,
    temp_low: float = 1050.0,
    temp_high: float = 4600.0,
    temp_power: float = 2.60,
    fire_strength: float = 36.0,
    flame_power: float = 2.15,
    heat_min: float = 0.12,
    heat_max: float = 0.92,
    temp_min: float = 1.75,
    temp_max: float = 2.95,
    temp_weight: float = 0.28,
    flame_density_boost: float = 1.2,
    flame_soot_carve: float = 0.68,
    smoke_scatter_tint=None,
    edge_start: float = 1.36,
    edge_end: float = 1.66,
):
    """Unified physically-lit Cycles volume: sculpted backlit charcoal soot + incandescent blackbody fire.

    Thresholds numerical Mantaflow diffusion haze (density_min) so smoke plumes keep jagged billowing
    silhouettes instead of expanding into a circular halo, carves soot absorption inside active flame
    pockets, and uses a nonlinear blackbody temperature curve (temp_power) for vivid crimson -> molten
    forge-orange -> solar gold -> white-gold core fire under AgX.
    Returns (material, fire_scale_value_node) so per-frame cooling can attenuate fire strength smoothly.
    """
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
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

    # Strip thin Mantaflow diffusion haze so late smoke billows stay jagged & sculpted (never a round halo).
    clean_den = nt.nodes.new("ShaderNodeMapRange")
    clean_den.interpolation_type = "SMOOTHSTEP"
    clean_den.clamp = True
    clean_den.inputs["From Min"].default_value = float(density_min)
    clean_den.inputs["From Max"].default_value = 1.0
    clean_den.inputs["To Min"].default_value = 0.0
    clean_den.inputs["To Max"].default_value = 1.0
    nt.links.new(att_den.outputs["Fac"], clean_den.inputs["Value"])

    # Only high-temperature inner pockets boost flame so cool outer soot never turns washed tan.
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

    # Normalize active hot flame zone [heat_min..heat_max] -> [0..1].
    hot_raw = nt.nodes.new("ShaderNodeMapRange")
    hot_raw.interpolation_type = "SMOOTHSTEP"
    hot_raw.clamp = True
    hot_raw.inputs["From Min"].default_value = float(heat_min)
    hot_raw.inputs["From Max"].default_value = float(heat_max)
    hot_raw.inputs["To Min"].default_value = 0.0
    hot_raw.inputs["To Max"].default_value = 1.0
    nt.links.new(raw_heat.outputs["Value"], hot_raw.inputs["Value"])

    # Carve opaque soot density down inside incandescent fire cores so internal flames glow fiercely!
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
    nt.links.new(clean_den.outputs["Result"], carved_den.inputs[0])
    nt.links.new(soot_keep.outputs["Value"], carved_den.inputs[1])

    den_boost = nt.nodes.new("ShaderNodeMath")
    den_boost.operation = "MULTIPLY"
    den_boost.inputs[1].default_value = float(soot_density)
    nt.links.new(carved_den.outputs["Value"], den_boost.inputs[0])

    flame_den = nt.nodes.new("ShaderNodeMath")
    flame_den.operation = "MULTIPLY"
    flame_den.inputs[1].default_value = float(flame_density_boost)
    nt.links.new(hot_raw.outputs["Result"], flame_den.inputs[0])

    total_den = nt.nodes.new("ShaderNodeMath")
    total_den.operation = "ADD"
    nt.links.new(den_boost.outputs["Value"], total_den.inputs[0])
    nt.links.new(flame_den.outputs["Value"], total_den.inputs[1])

    feathered_den, edge_mask = add_spherical_edge_fade(nt, total_den.outputs["Value"], edge_start, edge_end)
    nt.links.new(feathered_den, vol.inputs["Density"])

    # Sculpted backlit charcoal soot: luminous thin rim scatter -> dark charcoal interior (never invisible #000).
    soot_ramp = nt.nodes.new("ShaderNodeValToRGB")
    els = soot_ramp.color_ramp.elements
    els[0].position = 0.0
    rim_col = smoke_scatter_tint or (
        min(1.0, soot_color[0] * 3.0 + 0.08),
        min(1.0, soot_color[1] * 3.0 + 0.08),
        min(1.0, soot_color[2] * 3.2 + 0.10),
    )
    els[0].color = (rim_col[0], rim_col[1], rim_col[2], 1.0)
    els[1].position = 0.55
    els[1].color = (soot_color[0], soot_color[1], soot_color[2], 1.0)
    nt.links.new(clean_den.outputs["Result"], soot_ramp.inputs["Fac"])
    nt.links.new(soot_ramp.outputs["Color"], vol.inputs["Color"])
    vol.inputs["Anisotropy"].default_value = float(anisotropy)

    # Nonlinear Blackbody radiation: bulk of flame sits in vivid crimson/forge-orange/gold; pinpoint core hits white-gold!
    hot_masked = nt.nodes.new("ShaderNodeMath")
    hot_masked.operation = "MULTIPLY"
    nt.links.new(hot_raw.outputs["Result"], hot_masked.inputs[0])
    nt.links.new(edge_mask, hot_masked.inputs[1])

    temp_curve = nt.nodes.new("ShaderNodeMath")
    temp_curve.operation = "POWER"
    temp_curve.inputs[1].default_value = float(temp_power)
    nt.links.new(hot_masked.outputs["Value"], temp_curve.inputs[0])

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

    em_mul = nt.nodes.new("ShaderNodeMath")
    em_mul.operation = "MULTIPLY"
    nt.links.new(heat_pow.outputs["Value"], em_mul.inputs[0])
    nt.links.new(frame_scale.outputs[0], em_mul.inputs[1])
    nt.links.new(em_mul.outputs["Value"], vol.inputs["Emission Strength"])

    vol.inputs["Blackbody Intensity"].default_value = 0.0

    nt.links.new(vol.outputs["Volume"], out.inputs["Volume"])
    dom.data.materials.clear()
    dom.data.materials.append(mat)
    return mat, frame_scale


def build_faceted_shard_mesh(
    name: str,
    rng: random.Random,
    length: float,
    width: float,
    thickness: float,
    *,
    asym: float = 0.35,
    bevel_width: float = 0.0,
):
    """Create a real 3D chiseled angular crystal/obsidian shard with flat-shaded facets."""
    bm = bmesh.new()
    # Asymmetric hexagonal-to-lance bipyramid splinter: crisp diamond/blade facets.
    n_ring = rng.choice((5, 6, 7))
    half_l = length * 0.5
    tip_a = bm.verts.new((half_l * rng.uniform(0.90, 1.15), rng.uniform(-0.15, 0.15) * width, 0.0))
    tip_b = bm.verts.new((-half_l * rng.uniform(0.75, 1.05), rng.uniform(-0.18, 0.18) * width, 0.0))

    ring_mid = []
    for k in range(n_ring):
        ang = math.tau * k / n_ring + rng.uniform(-0.22, 0.22)
        rx = rng.uniform(-0.22, 0.26) * length
        ry = math.cos(ang) * width * 0.5 * rng.uniform(1.0 - asym, 1.0 + asym)
        rz = math.sin(ang) * thickness * 0.5 * rng.uniform(0.75, 1.25)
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
            offset=bevel_width,
            segments=1,
            affect="EDGES",
            clamp_overlap=True,
        )

    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    for poly in me.polygons:
        poly.use_smooth = False
    me.update()
    return me


def make_emissive_spark_material(name: str, rgb, strength: float = 14.0):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Color"].default_value = (rgb[0], rgb[1], rgb[2], 1.0)
    em.inputs["Strength"].default_value = float(strength)
    tr = nt.nodes.new("ShaderNodeBsdfTransparent")
    mix = nt.nodes.new("ShaderNodeMixShader")
    op = nt.nodes.new("ShaderNodeValue")
    op.outputs[0].default_value = 1.0
    nt.links.new(op.outputs[0], mix.inputs["Fac"])
    nt.links.new(tr.outputs[0], mix.inputs[1])
    nt.links.new(em.outputs[0], mix.inputs[2])
    nt.links.new(mix.outputs[0], out.inputs["Surface"])
    return mat, em.inputs["Color"], em.inputs["Strength"], op.outputs[0]


def make_normal_override_material(name: str = "pick_a_normal_aov"):
    """World-space surface normal encoded to [0, 1] RGB (matching Godot tangent/object normal map range)."""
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


def make_roughness_override_material(name: str, roughness_val: float):
    """Grayscale roughness pass encoded into RGB with procedural cellular micro-variation."""
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    tc = nt.nodes.new("ShaderNodeTexCoord")
    nz = nt.nodes.new("ShaderNodeTexNoise")
    nz.inputs["Scale"].default_value = 14.0
    nz.inputs["Detail"].default_value = 4.0
    nt.links.new(tc.outputs["Object"], nz.inputs["Vector"])
    mr = nt.nodes.new("ShaderNodeMapRange")
    mr.clamp = True
    mr.inputs["From Min"].default_value = 0.2
    mr.inputs["From Max"].default_value = 0.8
    mr.inputs["To Min"].default_value = max(0.02, roughness_val * 0.65)
    mr.inputs["To Max"].default_value = min(0.98, roughness_val * 1.45)
    nt.links.new(nz.outputs["Fac"], mr.inputs["Value"])
    comb = nt.nodes.new("ShaderNodeCombineColor")
    nt.links.new(mr.outputs["Result"], comb.inputs["Red"])
    nt.links.new(mr.outputs["Result"], comb.inputs["Green"])
    nt.links.new(mr.outputs["Result"], comb.inputs["Blue"])
    nt.links.new(comb.outputs["Color"], em.inputs["Color"])
    em.inputs["Strength"].default_value = 1.0
    nt.links.new(em.outputs["Emission"], out.inputs["Surface"])
    return mat


def render_mesh_aux_passes(
    sc,
    folder: pathlib.Path,
    frame_idx: int,
    channels: tuple[str, ...],
    solid_objects: list,
    volume_objects: list | None = None,
    roughness_by_obj: dict[str, float] | None = None,
):
    """Render clean normal and/or roughness auxiliary passes for solid meshes in the scene."""
    extra = [ch for ch in channels if ch in ("normal", "roughness")]
    if not extra:
        return
    saved_samples = sc.cycles.samples
    saved_denoise = sc.cycles.use_denoising
    saved_view = sc.view_settings.view_transform
    saved_look = sc.view_settings.look
    saved_exposure = sc.view_settings.exposure
    saved_mats = {}
    saved_vol_hide = {}
    for obj in solid_objects:
        if obj.data is not None:
            saved_mats[obj.name] = list(obj.data.materials)
    for vobj in (volume_objects or []):
        saved_vol_hide[vobj.name] = vobj.hide_render
        vobj.hide_render = True

    sc.cycles.samples = max(4, min(12, saved_samples))
    sc.cycles.use_denoising = False
    sc.view_settings.view_transform = "Raw"
    try:
        sc.view_settings.look = "None"
    except Exception:
        pass
    sc.view_settings.exposure = 0.0

    temp_mats = []
    try:
        if "normal" in extra:
            nmat = make_normal_override_material(f"pick_a_norm_{frame_idx}")
            temp_mats.append(nmat)
            for obj in solid_objects:
                if obj.data is not None:
                    obj.data.materials.clear()
                    obj.data.materials.append(nmat)
            sc.render.filepath = str(folder / f"normal_{frame_idx:02d}.png")
            bpy.ops.render.render(write_still=True)

        if "roughness" in extra:
            rmap = roughness_by_obj or {}
            cache_rmats = {}
            for obj in solid_objects:
                if obj.data is not None:
                    rval = float(rmap.get(obj.name, 0.22))
                    key = round(rval, 3)
                    if key not in cache_rmats:
                        rmat = make_roughness_override_material(f"pick_a_rough_{frame_idx}_{key}", rval)
                        cache_rmats[key] = rmat
                        temp_mats.append(rmat)
                    obj.data.materials.clear()
                    obj.data.materials.append(cache_rmats[key])
            sc.render.filepath = str(folder / f"roughness_{frame_idx:02d}.png")
            bpy.ops.render.render(write_still=True)
    finally:
        for obj in solid_objects:
            if obj.name in saved_mats and obj.data is not None:
                obj.data.materials.clear()
                for m in saved_mats[obj.name]:
                    obj.data.materials.append(m)
        for tm in temp_mats:
            try:
                if tm.name in bpy.data.materials:
                    bpy.data.materials.remove(tm)
            except ReferenceError:
                pass
        for vobj in (volume_objects or []):
            if vobj.name in saved_vol_hide:
                vobj.hide_render = saved_vol_hide[vobj.name]
        sc.cycles.samples = saved_samples
        sc.cycles.use_denoising = saved_denoise
        sc.view_settings.view_transform = saved_view
        try:
            sc.view_settings.look = saved_look
        except Exception:
            pass
        sc.view_settings.exposure = saved_exposure


def purge_unused_data():
    for bucket in (bpy.data.meshes, bpy.data.curves, bpy.data.metaballs, bpy.data.materials):
        for item in list(bucket):
            if item.users == 0:
                bucket.remove(item)


def build_aaa_sculpted_fire_volume(
    dom,
    name: str,
    *,
    soot_rim_color=(0.24, 0.28, 0.38),
    soot_core_color=(0.032, 0.030, 0.038),
    soot_density_init: float = 7.8,
    clean_den_min_init: float = 0.072,
    anisotropy: float = 0.52,
    fire_stops=(
        (0.00, (0.36, 0.010, 0.001)),
        (0.44, (1.00, 0.12, 0.003)),
        (0.78, (1.00, 0.38, 0.012)),
        (0.97, (1.00, 0.84, 0.36)),
    ),
    fire_strength_init: float = 18.0,
    fire_power: float = 2.85,
    core_loc=(-0.10, 0.08, 0.0),
    core_falloff_in: float = 0.14,
    core_falloff_out: float = 1.25,
    core_falloff_hi: float = 1.18,
    core_falloff_lo: float = 0.42,
    secondary_core_loc=None,
    secondary_core_falloff_in: float = 0.24,
    secondary_core_falloff_out: float = 1.15,
    secondary_core_cookoff_init: float = 0.0,
    edge_start: float = 1.38,
    edge_end: float = 1.68,
    macro_scale: float = 4.6,
    macro_detail: float = 10.0,
    macro_rough: float = 0.68,
    micro_scale: float = 14.5,
    micro_detail: float = 8.0,
    voronoi_scale: float = 4.2,
    voronoi_rand: float = 0.92,
    soot_carve_lo: float = 0.12,
    soot_carve_hi: float = 1.0,
    flame_density_boost: float = 1.15,
):
    """AAA 3D procedural Noise + Voronoi sculpted Mantaflow volume (ported from bake_aaa_proof.py).

    Carves razor-sharp billowing dark carbon soot crevices and incandescent molten fissures at infinite
    procedural resolution so the 1024 px per-cell death_vfx bake matches the crispness of 4K ship hulls.
    Driven per-frame through five output sockets:
      - fire_node.outputs[0]      -> FireCoolingScale (per-frame flame brightness curve)
      - clean_den.inputs["From Min"] -> per-frame soot erosion threshold curve
      - den_boost.inputs[1]       -> per-frame soot density scalar curve
      - advect_val.outputs[0]     -> frame-advected 3D position scale (smooth procedural evolution)
      - cookoff_node.outputs[0]   -> optional secondary bunker weight (0.0 = off, 1.0 = full blast)
    When secondary_core_loc is set a Hullbreaker-style delayed cook-off bunker is added; otherwise
    cookoff_node is a decorative Value node returned for a uniform tuple shape (safe to ignore).
    Returns (material, fire_node, clean_den, den_boost, advect_val, cookoff_node).
    """
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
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

    geo = nt.nodes.new("ShaderNodeNewGeometry")

    # Frame-advected 3D radial scale so procedural micro-billows evolve smoothly across the 16 frames.
    advect_val = nt.nodes.new("ShaderNodeValue")
    advect_val.name = "AdvectScale"
    advect_val.outputs[0].default_value = 1.0

    pos_adv = nt.nodes.new("ShaderNodeVectorMath")
    pos_adv.operation = "SCALE"
    nt.links.new(geo.outputs["Position"], pos_adv.inputs[0])
    nt.links.new(advect_val.outputs[0], pos_adv.inputs["Scale"])

    # 1. Macro cauliflower billowing noise (deep soot pockets, sharp turbulent ridges).
    n_macro = nt.nodes.new("ShaderNodeTexNoise")
    n_macro.noise_dimensions = "3D"
    n_macro.inputs["Scale"].default_value = float(macro_scale)
    n_macro.inputs["Detail"].default_value = float(macro_detail)
    n_macro.inputs["Roughness"].default_value = float(macro_rough)
    n_macro.inputs["Distortion"].default_value = 0.55
    nt.links.new(pos_adv.outputs["Vector"], n_macro.inputs["Vector"])

    # 2. High-frequency wispy soot micro-detail (matches 4K ship hull sharpness).
    n_micro = nt.nodes.new("ShaderNodeTexNoise")
    n_micro.noise_dimensions = "3D"
    n_micro.inputs["Scale"].default_value = float(micro_scale)
    n_micro.inputs["Detail"].default_value = float(micro_detail)
    n_micro.inputs["Roughness"].default_value = 0.70
    n_micro.inputs["Distortion"].default_value = 0.35
    nt.links.new(pos_adv.outputs["Vector"], n_micro.inputs["Vector"])

    # 3. 3D Voronoi cellular pockets (billowing dark carbon puffs over molten fissures).
    vor = nt.nodes.new("ShaderNodeTexVoronoi")
    vor.voronoi_dimensions = "3D"
    vor.feature = "DISTANCE_TO_EDGE"
    vor.inputs["Scale"].default_value = float(voronoi_scale)
    vor.inputs["Randomness"].default_value = float(voronoi_rand)
    warp_add = nt.nodes.new("ShaderNodeVectorMath")
    warp_add.operation = "ADD"
    nt.links.new(pos_adv.outputs["Vector"], warp_add.inputs[0])
    warp_scl = nt.nodes.new("ShaderNodeVectorMath")
    warp_scl.operation = "SCALE"
    warp_scl.inputs["Scale"].default_value = 0.34
    nt.links.new(n_macro.outputs["Color"], warp_scl.inputs[0])
    nt.links.new(warp_scl.outputs["Vector"], warp_add.inputs[1])
    nt.links.new(warp_add.outputs["Vector"], vor.inputs["Vector"])

    # Strip Mantaflow diffusion haze (per-frame animated) + erode with micro turbulence.
    clean_den = nt.nodes.new("ShaderNodeMapRange")
    clean_den.interpolation_type = "SMOOTHSTEP"
    clean_den.clamp = True
    clean_den.inputs["From Min"].default_value = float(clean_den_min_init)
    clean_den.inputs["From Max"].default_value = 0.95
    clean_den.inputs["To Min"].default_value = 0.0
    clean_den.inputs["To Max"].default_value = 1.0
    nt.links.new(att_den.outputs["Fac"], clean_den.inputs["Value"])

    # Multi-octave density detail blend.
    turb_mix = nt.nodes.new("ShaderNodeMix")
    turb_mix.data_type = "FLOAT"
    turb_mix.inputs["Factor"].default_value = 0.38
    nt.links.new(n_macro.outputs["Fac"], turb_mix.inputs["A"])
    nt.links.new(n_micro.outputs["Fac"], turb_mix.inputs["B"])

    den_detail = nt.nodes.new("ShaderNodeMapRange")
    den_detail.interpolation_type = "SMOOTHSTEP"
    den_detail.clamp = True
    den_detail.inputs["From Min"].default_value = 0.24
    den_detail.inputs["From Max"].default_value = 0.76
    den_detail.inputs["To Min"].default_value = 0.14
    den_detail.inputs["To Max"].default_value = 1.75
    nt.links.new(turb_mix.outputs["Result"], den_detail.inputs["Value"])

    sculpted_den = nt.nodes.new("ShaderNodeMath")
    sculpted_den.operation = "MULTIPLY"
    nt.links.new(clean_den.outputs["Result"], sculpted_den.inputs[0])
    nt.links.new(den_detail.outputs["Result"], sculpted_den.inputs[1])

    # Fire / heat field from Mantaflow flame + temperature attributes.
    temp_remap = nt.nodes.new("ShaderNodeMapRange")
    temp_remap.clamp = True
    temp_remap.inputs["From Min"].default_value = 1.85
    temp_remap.inputs["From Max"].default_value = 3.05
    temp_remap.inputs["To Min"].default_value = 0.0
    temp_remap.inputs["To Max"].default_value = 0.26
    nt.links.new(att_temp.outputs["Fac"], temp_remap.inputs["Value"])

    raw_heat = nt.nodes.new("ShaderNodeMath")
    raw_heat.operation = "MAXIMUM"
    nt.links.new(att_fl.outputs["Fac"], raw_heat.inputs[0])
    nt.links.new(temp_remap.outputs["Result"], raw_heat.inputs[1])

    hot_raw = nt.nodes.new("ShaderNodeMapRange")
    hot_raw.interpolation_type = "SMOOTHSTEP"
    hot_raw.clamp = True
    hot_raw.inputs["From Min"].default_value = 0.14
    hot_raw.inputs["From Max"].default_value = 0.96
    hot_raw.inputs["To Min"].default_value = 0.0
    hot_raw.inputs["To Max"].default_value = 1.0
    nt.links.new(raw_heat.outputs["Value"], hot_raw.inputs["Value"])

    # Cellular plasma fissure mask (hot molten cracks along Voronoi edges + cool soot crust between).
    fissure = nt.nodes.new("ShaderNodeMapRange")
    fissure.interpolation_type = "SMOOTHSTEP"
    fissure.clamp = True
    fissure.inputs["From Min"].default_value = 0.02
    fissure.inputs["From Max"].default_value = 0.34
    fissure.inputs["To Min"].default_value = 1.35
    fissure.inputs["To Max"].default_value = 0.28
    nt.links.new(vor.outputs["Distance"], fissure.inputs["Value"])

    # Radial core proximity: small blazing white-gold heart with rich outer orange-crimson tongues.
    diff = nt.nodes.new("ShaderNodeVectorMath")
    diff.operation = "SUBTRACT"
    diff.inputs[1].default_value = tuple(core_loc)
    nt.links.new(geo.outputs["Position"], diff.inputs[0])
    dlen = nt.nodes.new("ShaderNodeVectorMath")
    dlen.operation = "LENGTH"
    nt.links.new(diff.outputs["Vector"], dlen.inputs[0])

    core_fall = nt.nodes.new("ShaderNodeMapRange")
    core_fall.interpolation_type = "SMOOTHSTEP"
    core_fall.clamp = True
    core_fall.inputs["From Min"].default_value = float(core_falloff_in)
    core_fall.inputs["From Max"].default_value = float(core_falloff_out)
    core_fall.inputs["To Min"].default_value = float(core_falloff_hi)
    core_fall.inputs["To Max"].default_value = float(core_falloff_lo)
    nt.links.new(dlen.outputs["Value"], core_fall.inputs["Value"])

    # Optional secondary bunker (Hullbreaker dual-cookoff choreography).
    cookoff_node = nt.nodes.new("ShaderNodeValue")
    cookoff_node.name = "CookoffHeatWeight"
    cookoff_node.outputs[0].default_value = float(secondary_core_cookoff_init)
    if secondary_core_loc is not None:
        diff_b = nt.nodes.new("ShaderNodeVectorMath")
        diff_b.operation = "SUBTRACT"
        diff_b.inputs[1].default_value = tuple(secondary_core_loc)
        nt.links.new(geo.outputs["Position"], diff_b.inputs[0])
        dlen_b = nt.nodes.new("ShaderNodeVectorMath")
        dlen_b.operation = "LENGTH"
        nt.links.new(diff_b.outputs["Vector"], dlen_b.inputs[0])

        core_fall_b = nt.nodes.new("ShaderNodeMapRange")
        core_fall_b.interpolation_type = "SMOOTHSTEP"
        core_fall_b.clamp = True
        core_fall_b.inputs["From Min"].default_value = float(secondary_core_falloff_in)
        core_fall_b.inputs["From Max"].default_value = float(secondary_core_falloff_out)
        core_fall_b.inputs["To Min"].default_value = float(core_falloff_hi)
        core_fall_b.inputs["To Max"].default_value = float(core_falloff_lo)
        nt.links.new(dlen_b.outputs["Value"], core_fall_b.inputs["Value"])

        weighted_b = nt.nodes.new("ShaderNodeMath")
        weighted_b.operation = "MULTIPLY"
        nt.links.new(core_fall_b.outputs["Result"], weighted_b.inputs[0])
        nt.links.new(cookoff_node.outputs[0], weighted_b.inputs[1])

        core_max = nt.nodes.new("ShaderNodeMath")
        core_max.operation = "MAXIMUM"
        nt.links.new(core_fall.outputs["Result"], core_max.inputs[0])
        nt.links.new(weighted_b.outputs["Value"], core_max.inputs[1])
        core_fall_out_socket = core_max.outputs["Value"]
    else:
        core_fall_out_socket = core_fall.outputs["Result"]

    # Combine heat * fissure * micro-noise * radial falloff.
    micro_fire = nt.nodes.new("ShaderNodeMapRange")
    micro_fire.interpolation_type = "SMOOTHSTEP"
    micro_fire.clamp = True
    micro_fire.inputs["From Min"].default_value = 0.28
    micro_fire.inputs["From Max"].default_value = 0.74
    micro_fire.inputs["To Min"].default_value = 0.45
    micro_fire.inputs["To Max"].default_value = 1.35
    nt.links.new(n_micro.outputs["Fac"], micro_fire.inputs["Value"])

    h1 = nt.nodes.new("ShaderNodeMath")
    h1.operation = "MULTIPLY"
    nt.links.new(hot_raw.outputs["Result"], h1.inputs[0])
    nt.links.new(fissure.outputs["Result"], h1.inputs[1])

    h2 = nt.nodes.new("ShaderNodeMath")
    h2.operation = "MULTIPLY"
    nt.links.new(h1.outputs["Value"], h2.inputs[0])
    nt.links.new(micro_fire.outputs["Result"], h2.inputs[1])

    h3 = nt.nodes.new("ShaderNodeMath")
    h3.operation = "MULTIPLY"
    h3.use_clamp = True
    nt.links.new(h2.outputs["Value"], h3.inputs[0])
    nt.links.new(core_fall_out_socket, h3.inputs[1])

    # Soot carve: keep dark billows in cooler pockets while opening windows into molten cracks.
    soot_carve = nt.nodes.new("ShaderNodeMapRange")
    soot_carve.interpolation_type = "SMOOTHSTEP"
    soot_carve.clamp = True
    soot_carve.inputs["From Min"].default_value = 0.28
    soot_carve.inputs["From Max"].default_value = 0.88
    soot_carve.inputs["To Min"].default_value = float(soot_carve_hi)
    soot_carve.inputs["To Max"].default_value = float(soot_carve_lo)
    nt.links.new(h3.outputs["Value"], soot_carve.inputs["Value"])

    carved_den = nt.nodes.new("ShaderNodeMath")
    carved_den.operation = "MULTIPLY"
    nt.links.new(sculpted_den.outputs["Value"], carved_den.inputs[0])
    nt.links.new(soot_carve.outputs["Result"], carved_den.inputs[1])

    den_boost = nt.nodes.new("ShaderNodeMath")
    den_boost.operation = "MULTIPLY"
    den_boost.inputs[1].default_value = float(soot_density_init)
    nt.links.new(carved_den.outputs["Value"], den_boost.inputs[0])

    flame_den = nt.nodes.new("ShaderNodeMath")
    flame_den.operation = "MULTIPLY"
    flame_den.inputs[1].default_value = float(flame_density_boost)
    nt.links.new(h3.outputs["Value"], flame_den.inputs[0])

    total_den = nt.nodes.new("ShaderNodeMath")
    total_den.operation = "ADD"
    nt.links.new(den_boost.outputs["Value"], total_den.inputs[0])
    nt.links.new(flame_den.outputs["Value"], total_den.inputs[1])

    feathered_den, edge_mask = add_spherical_edge_fade(nt, total_den.outputs["Value"], edge_start, edge_end)
    nt.links.new(feathered_den, vol.inputs["Density"])

    # Soot color: luminous rim scatter -> dark charcoal interior.
    soot_ramp = nt.nodes.new("ShaderNodeValToRGB")
    els = soot_ramp.color_ramp.elements
    els[0].position = 0.0
    els[0].color = (soot_rim_color[0], soot_rim_color[1], soot_rim_color[2], 1.0)
    els[1].position = 0.42
    els[1].color = (soot_core_color[0], soot_core_color[1], soot_core_color[2], 1.0)
    nt.links.new(sculpted_den.outputs["Value"], soot_ramp.inputs["Fac"])
    nt.links.new(soot_ramp.outputs["Color"], vol.inputs["Color"])
    vol.inputs["Anisotropy"].default_value = float(anisotropy)

    # 4-stop fire color ramp: deep crimson ember -> vivid forge-orange -> molten gold -> white-gold heart.
    hot_masked = nt.nodes.new("ShaderNodeMath")
    hot_masked.operation = "MULTIPLY"
    nt.links.new(h3.outputs["Value"], hot_masked.inputs[0])
    nt.links.new(edge_mask, hot_masked.inputs[1])

    fire_ramp = nt.nodes.new("ShaderNodeValToRGB")
    # Replace Blender's default 2 stops with the full fire palette (keep index 0, override, add rest).
    fels = fire_ramp.color_ramp.elements
    sorted_stops = sorted(fire_stops, key=lambda s: s[0])
    if len(sorted_stops) >= 1:
        fels[0].position = float(sorted_stops[0][0])
        fels[0].color = (sorted_stops[0][1][0], sorted_stops[0][1][1], sorted_stops[0][1][2], 1.0)
    if len(sorted_stops) >= 2:
        fels[1].position = float(sorted_stops[1][0])
        fels[1].color = (sorted_stops[1][1][0], sorted_stops[1][1][1], sorted_stops[1][1][2], 1.0)
    for pos, rgb in sorted_stops[2:]:
        el = fire_ramp.color_ramp.elements.new(float(pos))
        el.color = (rgb[0], rgb[1], rgb[2], 1.0)
    nt.links.new(hot_masked.outputs["Value"], fire_ramp.inputs["Fac"])
    nt.links.new(fire_ramp.outputs["Color"], vol.inputs["Emission Color"])

    heat_pow = nt.nodes.new("ShaderNodeMath")
    heat_pow.operation = "POWER"
    heat_pow.inputs[1].default_value = float(fire_power)
    nt.links.new(hot_masked.outputs["Value"], heat_pow.inputs[0])

    fire_node = nt.nodes.new("ShaderNodeValue")
    fire_node.name = "FireCoolingScale"
    fire_node.outputs[0].default_value = float(fire_strength_init)

    em_mul = nt.nodes.new("ShaderNodeMath")
    em_mul.operation = "MULTIPLY"
    nt.links.new(heat_pow.outputs["Value"], em_mul.inputs[0])
    nt.links.new(fire_node.outputs[0], em_mul.inputs[1])
    nt.links.new(em_mul.outputs["Value"], vol.inputs["Emission Strength"])
    vol.inputs["Blackbody Intensity"].default_value = 0.0

    nt.links.new(vol.outputs["Volume"], out.inputs["Volume"])
    dom.data.materials.clear()
    dom.data.materials.append(mat)
    return mat, fire_node, clean_den, den_boost, advect_val, cookoff_node


def build_aaa_damage_vent_volume(
    vol_ob,
    name: str = "damage_vent_volume_mat",
    *,
    outer_color=(0.82, 0.82, 0.84),
    mid_color=(0.42, 0.42, 0.44),
    deep_color=(0.14, 0.14, 0.15),
    hot_core_color=(0.98, 0.72, 0.32),
    anisotropy: float = 0.42,
    density_base: float = 6.4,
    hot_density_base: float = 1.8,
    base_y: float = 0.0,
    plume_height: float = 1.75,
    column_radius: float = 0.46,
):
    """Neutral grey-white volumetric rising smoke/vapour plume (anchored +Y near the cell bottom).

    Issue 4580: permanently replaces the ancient 48 px-cropped vent_color.png used by fx_damage_plume.gd
    (SplitGas, hulk vents, hull wounds, impact smoke, fx_gas_batch). Builds a sculpted turbulent column
    that rises vertically from a rich hot root near y=base_y to a billowing dispersing crown,
    sampled by fx_shaders.gd DAMAGE_PLUME at UV y = mix(0.95, 0.05, s) so Godot's colour_sheath tints
    cleanly per faction (warm dark soot for Sunward/Hullbreakers, pale iridescent vapour for Glasswrights).
    Rendered into a 4K color + 2K flow + 2K thickness atlas with 16 frames in a 4x4 grid.
    Controls returned for per-frame animation:
      - w_node        advected 4D noise coordinate (0..1.0 across 16 frames)
      - height_node   per-frame vertical plume extent (rises as plume evolves)
      - den_node      per-frame density scalar
      - hot_den_node  per-frame hot-core (root) density scalar
    """
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()

    out = nt.nodes.new("ShaderNodeOutputMaterial")
    vol = nt.nodes.new("ShaderNodeVolumePrincipled")
    geo = nt.nodes.new("ShaderNodeNewGeometry")

    w_node = nt.nodes.new("ShaderNodeValue")
    w_node.name = "DamageVentPhase"
    w_node.outputs[0].default_value = 0.0

    height_node = nt.nodes.new("ShaderNodeValue")
    height_node.name = "DamageVentHeight"
    height_node.outputs[0].default_value = float(plume_height)

    den_node = nt.nodes.new("ShaderNodeValue")
    den_node.name = "DamageVentDensity"
    den_node.outputs[0].default_value = float(density_base)

    hot_den_node = nt.nodes.new("ShaderNodeValue")
    hot_den_node.name = "DamageVentHotDensity"
    hot_den_node.outputs[0].default_value = float(hot_density_base)

    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(geo.outputs["Position"], sep.inputs["Vector"])

    # Height above the base plane (y measured upward); negative values are below the root.
    dy = nt.nodes.new("ShaderNodeMath")
    dy.operation = "SUBTRACT"
    dy.inputs[1].default_value = float(base_y)
    nt.links.new(sep.outputs["Y"], dy.inputs[0])

    # Normalized height [0 at root .. 1 at plume crown], clamped above base.
    u_h = nt.nodes.new("ShaderNodeMath")
    u_h.operation = "DIVIDE"
    nt.links.new(dy.outputs["Value"], u_h.inputs[0])
    nt.links.new(height_node.outputs[0], u_h.inputs[1])

    u_h_clamp = nt.nodes.new("ShaderNodeClamp")
    u_h_clamp.inputs["Min"].default_value = 0.0
    u_h_clamp.inputs["Max"].default_value = 1.0
    nt.links.new(u_h.outputs["Value"], u_h_clamp.inputs["Value"])

    # Below-root cutoff: smoothly fade to zero when dy < 0 so nothing leaks below the quad root.
    below_fade = nt.nodes.new("ShaderNodeMapRange")
    below_fade.interpolation_type = "SMOOTHSTEP"
    below_fade.clamp = True
    below_fade.inputs["From Min"].default_value = -0.08
    below_fade.inputs["From Max"].default_value = 0.02
    below_fade.inputs["To Min"].default_value = 0.0
    below_fade.inputs["To Max"].default_value = 1.0
    nt.links.new(dy.outputs["Value"], below_fade.inputs["Value"])

    # Issue 4580 Neon R1: perturb u_h with 3D macro noise before the above-fade so the crown
    # dissolves into organic wispy curls instead of a flat horizontal shelf at y=0.622. The
    # old `above_fade` read raw planar u_h, which clipped every cell's top with a straight edge.
    u_h_noise = nt.nodes.new("ShaderNodeTexNoise")
    u_h_noise.noise_dimensions = "3D"
    u_h_noise.inputs["Scale"].default_value = 3.2
    u_h_noise.inputs["Detail"].default_value = 4.0
    u_h_noise.inputs["Roughness"].default_value = 0.65
    u_h_noise.inputs["Distortion"].default_value = 0.35
    nt.links.new(geo.outputs["Position"], u_h_noise.inputs["Vector"])

    u_h_noise_sub = nt.nodes.new("ShaderNodeMath")
    u_h_noise_sub.operation = "SUBTRACT"
    u_h_noise_sub.inputs[1].default_value = 0.5
    nt.links.new(u_h_noise.outputs["Fac"], u_h_noise_sub.inputs[0])

    u_h_noise_amp = nt.nodes.new("ShaderNodeMath")
    u_h_noise_amp.operation = "MULTIPLY"
    u_h_noise_amp.inputs[1].default_value = 0.24
    nt.links.new(u_h_noise_sub.outputs["Value"], u_h_noise_amp.inputs[0])

    u_h_warped = nt.nodes.new("ShaderNodeMath")
    u_h_warped.operation = "ADD"
    nt.links.new(u_h.outputs["Value"], u_h_warped.inputs[0])
    nt.links.new(u_h_noise_amp.outputs["Value"], u_h_warped.inputs[1])

    # Above-crown fade: softly disperse past the plume top so no hard edge (now reads u_h_warped).
    above_fade = nt.nodes.new("ShaderNodeMapRange")
    above_fade.interpolation_type = "SMOOTHSTEP"
    above_fade.clamp = True
    above_fade.inputs["From Min"].default_value = 0.88
    above_fade.inputs["From Max"].default_value = 1.08
    above_fade.inputs["To Min"].default_value = 1.0
    above_fade.inputs["To Max"].default_value = 0.0
    nt.links.new(u_h_warped.outputs["Value"], above_fade.inputs["Value"])

    # Radial XZ profile widening with height (narrow at root, broader billowing crown).
    r_prof = nt.nodes.new("ShaderNodeMapRange")
    r_prof.interpolation_type = "SMOOTHSTEP"
    r_prof.clamp = True
    r_prof.inputs["From Min"].default_value = 0.0
    r_prof.inputs["From Max"].default_value = 1.0
    r_prof.inputs["To Min"].default_value = float(column_radius) * 0.62
    r_prof.inputs["To Max"].default_value = float(column_radius) * 1.45
    nt.links.new(u_h_clamp.outputs["Result"], r_prof.inputs["Value"])

    # Issue 4580 Neon R1: dome r_prof smoothly near the crown (u_h > 0.68) so the plume top
    # tapers into organic wispy billowing curls instead of staying widest at the ceiling. Peaks
    # near u_h=0.60 then falls to 55% of r_prof at the crown.
    crown_taper = nt.nodes.new("ShaderNodeMapRange")
    crown_taper.interpolation_type = "SMOOTHSTEP"
    crown_taper.clamp = True
    crown_taper.inputs["From Min"].default_value = 0.68
    crown_taper.inputs["From Max"].default_value = 1.0
    crown_taper.inputs["To Min"].default_value = 1.0
    crown_taper.inputs["To Max"].default_value = 0.55
    nt.links.new(u_h_clamp.outputs["Result"], crown_taper.inputs["Value"])

    r_prof_domed = nt.nodes.new("ShaderNodeMath")
    r_prof_domed.operation = "MULTIPLY"
    nt.links.new(r_prof.outputs["Result"], r_prof_domed.inputs[0])
    nt.links.new(crown_taper.outputs["Result"], r_prof_domed.inputs[1])

    # Radial distance from the rising axis (XZ plane).
    xz_x = nt.nodes.new("ShaderNodeMath")
    xz_x.operation = "MULTIPLY"
    nt.links.new(sep.outputs["X"], xz_x.inputs[0])
    nt.links.new(sep.outputs["X"], xz_x.inputs[1])

    xz_z = nt.nodes.new("ShaderNodeMath")
    xz_z.operation = "MULTIPLY"
    nt.links.new(sep.outputs["Z"], xz_z.inputs[0])
    nt.links.new(sep.outputs["Z"], xz_z.inputs[1])

    xz_sum = nt.nodes.new("ShaderNodeMath")
    xz_sum.operation = "ADD"
    nt.links.new(xz_x.outputs["Value"], xz_sum.inputs[0])
    nt.links.new(xz_z.outputs["Value"], xz_sum.inputs[1])

    xz_r = nt.nodes.new("ShaderNodeMath")
    xz_r.operation = "SQRT"
    nt.links.new(xz_sum.outputs["Value"], xz_r.inputs[0])

    r_ratio = nt.nodes.new("ShaderNodeMath")
    r_ratio.operation = "DIVIDE"
    nt.links.new(xz_r.outputs["Value"], r_ratio.inputs[0])
    # Issue 4580 Neon R1: divide by the DOMED r_prof so the plume tapers near the crown.
    nt.links.new(r_prof_domed.outputs["Value"], r_ratio.inputs[1])

    r_fall = nt.nodes.new("ShaderNodeMapRange")
    r_fall.interpolation_type = "SMOOTHSTEP"
    r_fall.clamp = True
    r_fall.inputs["From Min"].default_value = 0.10
    r_fall.inputs["From Max"].default_value = 1.0
    r_fall.inputs["To Min"].default_value = 1.0
    r_fall.inputs["To Max"].default_value = 0.0
    nt.links.new(r_ratio.outputs["Value"], r_fall.inputs["Value"])

    # 4D noise advection for smooth 16-frame rising evolution (isotropic 1:1:1 spatial coords,
    # subtracting phase along Y so turbulent billows genuinely rise without vertical stretching).
    advect_pos = nt.nodes.new("ShaderNodeVectorMath")
    advect_pos.operation = "ADD"
    y_rise = nt.nodes.new("ShaderNodeMath")
    y_rise.operation = "MULTIPLY"
    y_rise.inputs[1].default_value = -1.90
    nt.links.new(w_node.outputs[0], y_rise.inputs[0])

    comb_adv = nt.nodes.new("ShaderNodeCombineXYZ")
    nt.links.new(y_rise.outputs["Value"], comb_adv.inputs["Y"])
    nt.links.new(geo.outputs["Position"], advect_pos.inputs[0])
    nt.links.new(comb_adv.outputs["Vector"], advect_pos.inputs[1])

    # 4D domain-warp noise (macro turbulent cauliflower billows).
    n_warp = nt.nodes.new("ShaderNodeTexNoise")
    n_warp.noise_dimensions = "4D"
    n_warp.inputs["Scale"].default_value = 2.6
    n_warp.inputs["Detail"].default_value = 7.0
    n_warp.inputs["Roughness"].default_value = 0.68
    n_warp.inputs["Distortion"].default_value = 0.45
    nt.links.new(advect_pos.outputs["Vector"], n_warp.inputs["Vector"])
    nt.links.new(w_node.outputs[0], n_warp.inputs["W"])

    warp_center = nt.nodes.new("ShaderNodeVectorMath")
    warp_center.operation = "SUBTRACT"
    warp_center.inputs[1].default_value = (0.5, 0.5, 0.5)
    nt.links.new(n_warp.outputs["Color"], warp_center.inputs[0])

    warp_scl = nt.nodes.new("ShaderNodeVectorMath")
    warp_scl.operation = "SCALE"
    warp_scl.inputs["Scale"].default_value = 0.42
    nt.links.new(warp_center.outputs["Vector"], warp_scl.inputs[0])

    warped_pos = nt.nodes.new("ShaderNodeVectorMath")
    warped_pos.operation = "ADD"
    nt.links.new(advect_pos.outputs["Vector"], warped_pos.inputs[0])
    nt.links.new(warp_scl.outputs["Vector"], warped_pos.inputs[1])

    # 4D detail noise (crisp sculpted volumetric puffs matching 4K hulls).
    n_detail = nt.nodes.new("ShaderNodeTexNoise")
    n_detail.noise_dimensions = "4D"
    n_detail.inputs["Scale"].default_value = 4.8
    n_detail.inputs["Detail"].default_value = 10.0
    n_detail.inputs["Roughness"].default_value = 0.72
    n_detail.inputs["Distortion"].default_value = 0.30
    nt.links.new(warped_pos.outputs["Vector"], n_detail.inputs["Vector"])
    nt.links.new(w_node.outputs[0], n_detail.inputs["W"])

    # 3D Voronoi cellular puffs carve sharp billows + crevices instead of soft fog.
    vor_fil = nt.nodes.new("ShaderNodeTexVoronoi")
    vor_fil.voronoi_dimensions = "3D"
    vor_fil.feature = "DISTANCE_TO_EDGE"
    vor_fil.inputs["Scale"].default_value = 4.4
    vor_fil.inputs["Randomness"].default_value = 0.92
    nt.links.new(warped_pos.outputs["Vector"], vor_fil.inputs["Vector"])

    fil_mask = nt.nodes.new("ShaderNodeMapRange")
    fil_mask.interpolation_type = "SMOOTHSTEP"
    fil_mask.clamp = True
    fil_mask.inputs["From Min"].default_value = 0.04
    fil_mask.inputs["From Max"].default_value = 0.46
    fil_mask.inputs["To Min"].default_value = 0.20
    fil_mask.inputs["To Max"].default_value = 1.45
    nt.links.new(vor_fil.outputs["Distance"], fil_mask.inputs["Value"])

    # Break up outer silhouette radius with macro billows so cone edges are organic curls.
    r_warp_sub = nt.nodes.new("ShaderNodeMath")
    r_warp_sub.operation = "SUBTRACT"
    r_warp_sub.inputs[1].default_value = 0.5
    nt.links.new(n_warp.outputs["Fac"], r_warp_sub.inputs[0])

    r_warp_amp = nt.nodes.new("ShaderNodeMath")
    r_warp_amp.operation = "MULTIPLY"
    r_warp_amp.inputs[1].default_value = 0.55
    nt.links.new(r_warp_sub.outputs["Value"], r_warp_amp.inputs[0])

    r_noisy = nt.nodes.new("ShaderNodeMath")
    r_noisy.operation = "ADD"
    nt.links.new(r_ratio.outputs["Value"], r_noisy.inputs[0])
    nt.links.new(r_warp_amp.outputs["Value"], r_noisy.inputs[1])

    r_fall_billow = nt.nodes.new("ShaderNodeMapRange")
    r_fall_billow.interpolation_type = "SMOOTHSTEP"
    r_fall_billow.clamp = True
    r_fall_billow.inputs["From Min"].default_value = 0.35
    r_fall_billow.inputs["From Max"].default_value = 1.02
    r_fall_billow.inputs["To Min"].default_value = 1.0
    r_fall_billow.inputs["To Max"].default_value = 0.0
    nt.links.new(r_noisy.outputs["Value"], r_fall_billow.inputs["Value"])

    # Combine noise + Voronoi billow mask with high contrast so puffs self-shadow crisply.
    billow = nt.nodes.new("ShaderNodeMapRange")
    billow.interpolation_type = "SMOOTHSTEP"
    billow.clamp = True
    billow.inputs["From Min"].default_value = 0.36
    billow.inputs["From Max"].default_value = 0.74
    billow.inputs["To Min"].default_value = 0.0
    billow.inputs["To Max"].default_value = 1.0
    nt.links.new(n_detail.outputs["Fac"], billow.inputs["Value"])

    carved = nt.nodes.new("ShaderNodeMath")
    carved.operation = "MULTIPLY"
    nt.links.new(billow.outputs["Result"], carved.inputs[0])
    nt.links.new(fil_mask.outputs["Result"], carved.inputs[1])

    shaped = nt.nodes.new("ShaderNodeMath")
    shaped.operation = "MULTIPLY"
    nt.links.new(carved.outputs["Value"], shaped.inputs[0])
    nt.links.new(r_fall_billow.outputs["Result"], shaped.inputs[1])

    shaped_h = nt.nodes.new("ShaderNodeMath")
    shaped_h.operation = "MULTIPLY"
    nt.links.new(shaped.outputs["Value"], shaped_h.inputs[0])
    nt.links.new(above_fade.outputs["Result"], shaped_h.inputs[1])

    shaped_b = nt.nodes.new("ShaderNodeMath")
    shaped_b.operation = "MULTIPLY"
    nt.links.new(shaped_h.outputs["Value"], shaped_b.inputs[0])
    nt.links.new(below_fade.outputs["Result"], shaped_b.inputs[1])

    den_out = nt.nodes.new("ShaderNodeMath")
    den_out.operation = "MULTIPLY"
    nt.links.new(shaped_b.outputs["Value"], den_out.inputs[0])
    nt.links.new(den_node.outputs[0], den_out.inputs[1])
    nt.links.new(den_out.outputs["Value"], vol.inputs["Density"])

    # Scattering color: luminous outer rim -> mid grey -> dark backlit crevices.
    col_ramp = nt.nodes.new("ShaderNodeValToRGB")
    cels = col_ramp.color_ramp.elements
    cels[0].position = 0.0
    cels[0].color = (deep_color[0], deep_color[1], deep_color[2], 1.0)
    cels[1].position = 1.0
    cels[1].color = (outer_color[0], outer_color[1], outer_color[2], 1.0)
    c_mid = col_ramp.color_ramp.elements.new(0.52)
    c_mid.color = (mid_color[0], mid_color[1], mid_color[2], 1.0)
    nt.links.new(carved.outputs["Value"], col_ramp.inputs["Fac"])
    nt.links.new(col_ramp.outputs["Color"], vol.inputs["Color"])
    vol.inputs["Anisotropy"].default_value = float(anisotropy)

    # Hot root emission: narrow warm glow near the base plane, fading up the column so
    # Godot's heat_atlas b-channel carries the one-shot ignition near y=0.90..0.95 UV space.
    hot_fall = nt.nodes.new("ShaderNodeMapRange")
    hot_fall.interpolation_type = "SMOOTHSTEP"
    hot_fall.clamp = True
    hot_fall.inputs["From Min"].default_value = 0.0
    hot_fall.inputs["From Max"].default_value = 0.22
    hot_fall.inputs["To Min"].default_value = 1.0
    hot_fall.inputs["To Max"].default_value = 0.0
    nt.links.new(u_h_clamp.outputs["Result"], hot_fall.inputs["Value"])

    hot_em = nt.nodes.new("ShaderNodeMath")
    hot_em.operation = "MULTIPLY"
    nt.links.new(hot_fall.outputs["Result"], hot_em.inputs[0])
    nt.links.new(shaped.outputs["Value"], hot_em.inputs[1])

    hot_em_sc = nt.nodes.new("ShaderNodeMath")
    hot_em_sc.operation = "MULTIPLY"
    nt.links.new(hot_em.outputs["Value"], hot_em_sc.inputs[0])
    nt.links.new(hot_den_node.outputs[0], hot_em_sc.inputs[1])

    vol.inputs["Emission Color"].default_value = (hot_core_color[0], hot_core_color[1], hot_core_color[2], 1.0)
    nt.links.new(hot_em_sc.outputs["Value"], vol.inputs["Emission Strength"])

    nt.links.new(vol.outputs["Volume"], out.inputs["Volume"])
    vol_ob.data.materials.clear()
    vol_ob.data.materials.append(mat)
    return mat, w_node, height_node, den_node, hot_den_node
