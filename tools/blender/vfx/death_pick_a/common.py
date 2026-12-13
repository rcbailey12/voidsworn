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
    sc.cycles.volume_max_steps = 512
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
