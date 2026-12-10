"""Cycles + Mantaflow builders for wpn_muzzle_flash_heavy and wpn_trail_exhaust_plume (Issue 3563).

3. wpn_muzzle_flash_heavy:
   Volumetric Cycles muzzle jet along +Y: directional flame cone, Mach shock diamonds,
   bilateral vented breech gas puffs, and 30 directional hot spark needles.
4. wpn_trail_exhaust_plume:
   Mantaflow res=128 + noise upres 2 directional rocket/torpedo exhaust wake (sim -> render split
   via tools/blender/vfx/gas_cache.py, CWD isolated in TEMP): incandescent orange-white thruster
   core rolling into dense backlit smoky curl eddies.
"""

import json
import math
from pathlib import Path
import random
import sys
import time

import bpy
from mathutils import Euler, Vector

VFX_DIR = Path(__file__).resolve().parent.parent
if str(VFX_DIR) not in sys.path:
    sys.path.insert(0, str(VFX_DIR))
import gas_cache

from . import common as C
from .specs import ASSET_SPECS, FRAMES


def _ease_out(u, k=3.5):
    return (1.0 - math.exp(-k * u)) / (1.0 - math.exp(-k))


def _lerp_rgb(c0, c1, t):
    k = max(0.0, min(1.0, float(t)))
    return (
        c0[0] * (1.0 - k) + c1[0] * k,
        c0[1] * (1.0 - k) + c1[1] * k,
        c0[2] * (1.0 - k) + c1[2] * k,
    )


def _add_mach_diamond(scene, name, radius_x, radius_y, location, mat):
    """Build a crisp 3D biconical Mach shock diamond along +Y."""
    verts = [
        (0.0, radius_y, 0.0),
        (0.0, -radius_y, 0.0),
    ]
    segs = 12
    for i in range(segs):
        a = (i / float(segs)) * math.tau
        verts.append((math.cos(a) * radius_x, 0.0, math.sin(a) * radius_x * 0.7))
    faces = []
    for i in range(segs):
        i2 = (i + 1) % segs
        faces.append((0, 2 + i, 2 + i2))
        faces.append((1, 2 + i2, 2 + i))
    return C.add_mesh_object(scene, name, verts, faces, mat=mat, location=location)


def build_muzzle_flash(out_dir, tile=512, samples=32, allow_cpu_selftest=False):
    """Bake 16 RGBA frames for wpn_muzzle_flash_heavy."""
    asset_id = "wpn_muzzle_flash_heavy"
    spec = ASSET_SPECS[asset_id]
    folder = Path(out_dir) / asset_id
    folder.mkdir(parents=True, exist_ok=True)

    started = time.monotonic()
    sc, backend, device_names = C.setup_scene(
        tile=tile,
        samples=samples,
        allow_cpu_selftest=allow_cpu_selftest,
        frame_end=FRAMES,
        ambient_tint=(0.06, 0.07, 0.12),
        ambient_strength=0.14,
        volume_bounces=2,
        transparent_bounces=14,
    )
    C.add_area_light(sc, "muzzle_key", (-3.0, 2.0, 5.2), (0.0, 0.0, 0.0), energy=780.0, size=3.4, color=(1.0, 0.90, 0.78))
    C.add_area_light(sc, "muzzle_rim", (3.2, -1.8, 4.4), (0.0, 0.1, 0.0), energy=420.0, size=3.0, color=(0.72, 0.82, 1.0))

    rng = random.Random(spec["seed"])
    breech = Vector((0.0, -1.04, 0.0))

    # 30 directional hot spark needles (22 forward barrel jet + 8 breech side-vent needles)
    needle_specs = []
    for idx in range(30):
        if idx < 22:
            angle = max(-0.58, min(0.58, rng.gauss(0.0, 0.28)))
            reach = rng.uniform(1.35, 2.44)
        else:
            side = -1.0 if (idx % 2 == 0) else 1.0
            angle = side * rng.uniform(0.95, 1.38)
            reach = rng.uniform(0.85, 1.40)
        direction = Vector((math.sin(angle), math.cos(angle), 0.0))
        needle_specs.append({
            "dir": direction,
            "reach": reach,
            "drag": rng.uniform(2.3, 4.0),
            "bend": rng.choice((-1.0, 1.0)) * rng.uniform(0.18, 0.55),
            "tail_frac": rng.uniform(0.22, 0.38),
            "bevel": rng.uniform(0.014, 0.026),
            "life": rng.uniform(0.50, 0.95),
            "z0": rng.uniform(-0.10, 0.18),
            "seed": spec["seed"] + 200 + idx,
        })

    for fi in range(FRAMES):
        u = fi / float(FRAMES - 1)
        frame_objs = []
        frame_mats = []

        # 1. Directional volumetric flame cone + trailing propellant plume along +Y
        jet_env = math.sin(min(1.0, (u + 0.07) * 4.2) * math.pi * 0.5) * ((1.0 - 0.56 * u) ** 1.02)
        if jet_env > 0.02:
            jet_len = min(2.74, 1.56 + 1.24 * _ease_out(u, 2.7))
            jet_wid = min(1.88, 1.18 + 0.74 * _ease_out(u, 2.2))
            jet_cy = -0.26 + 0.38 * _ease_out(u, 2.4)
            heat = max(0.0, (1.0 - u * 1.18)) * 11.5
            m_jet = C.make_volumetric_cloud_mat(
                f"muz_jet_{fi}",
                density_scale=6.2 * jet_env,
                smoke_color=_lerp_rgb((0.44, 0.32, 0.25), (0.20, 0.19, 0.24), u),
                emit_inner=(1.0, 0.98, 0.88),
                emit_outer=(1.0, 0.42, 0.06),
                emit_strength=heat,
                noise_scale=3.0,
                noise_w=0.6 + u * 3.0,
                radial_falloff=1.12,
                heat_bias=max(0.30, 0.82 - 0.38 * u),
            )
            frame_mats.append(m_jet)
            frame_objs.append(
                C.add_box_domain_mesh(sc, f"muz_jet_ob_{fi}", (jet_wid, jet_len, 1.22), location=(0.0, jet_cy, 0.0), mat=m_jet)
            )

        # 2. Bilateral vented breech gas puffs (flaring left/right off muzzle brake)
        vent_env = math.sin(min(1.0, (u + 0.04) * 3.4) * math.pi * 0.5) * ((1.0 - 0.50 * u) ** 1.05)
        if vent_env > 0.02:
            v_spread = 0.52 + 0.44 * _ease_out(u, 2.5)
            v_sx = min(1.50, 0.96 + 0.56 * _ease_out(u, 2.3))
            v_sy = min(1.30, 0.80 + 0.52 * _ease_out(u, 2.2))
            for s_idx, side in enumerate((-1.0, 1.0)):
                m_vent = C.make_volumetric_cloud_mat(
                    f"muz_vent_{fi}_{s_idx}",
                    density_scale=5.4 * vent_env,
                    smoke_color=_lerp_rgb((0.40, 0.30, 0.25), (0.19, 0.18, 0.23), u),
                    emit_inner=(1.0, 0.92, 0.68),
                    emit_outer=(1.0, 0.34, 0.04),
                    emit_strength=max(0.0, (1.0 - u * 1.35)) * 8.2,
                    noise_scale=3.4,
                    noise_w=4.2 + s_idx * 2.9 + u * 2.6,
                    radial_falloff=1.18,
                    heat_bias=0.58,
                )
                frame_mats.append(m_vent)
                frame_objs.append(
                    C.add_box_domain_mesh(
                        sc,
                        f"muz_vent_ob_{fi}_{s_idx}",
                        (v_sx, v_sy, 1.02),
                        location=(side * v_spread, -0.74 + 0.16 * u, -0.04),
                        rotation=(0.0, 0.0, -side * 0.32),
                        mat=m_vent,
                    )
                )

        # 3. Mach shock diamonds along centerline (frames 0..9)
        mach_env = max(0.0, 1.0 - u / 0.64) ** 1.15
        if mach_env > 0.02:
            # Incandescent muzzle mouth flare
            m_mouth = C.make_radial_glow_disc_mat(
                f"muz_mouth_{fi}",
                stops=((0.0, 0.0), (0.30, 0.45), (0.72, 1.0), (1.0, 1.0)),
                color_inner=(1.0, 1.0, 0.94),
                color_outer=(1.0, 0.58, 0.12),
                strength=13.5 * mach_env,
                noise_amp=0.24,
                noise_scale=4.5,
                noise_w=u * 4.2,
                alpha_gain=1.35 * mach_env,
            )
            frame_mats.append(m_mouth)
            frame_objs.append(
                C.add_uv_disc(
                    sc,
                    f"muz_mouth_ob_{fi}",
                    radius_x=0.56 + 0.24 * mach_env,
                    radius_y=0.78 + 0.34 * mach_env,
                    location=(0.0, -0.58 + 0.22 * u, 0.34),
                    segs=42,
                    mat=m_mouth,
                )
            )

            diamond_positions = (
                (-0.62, 0.24, 0.28, 1.00),
                (-0.14, 0.19, 0.25, 0.86),
                (0.32, 0.14, 0.22, 0.70),
                (0.74, 0.10, 0.18, 0.54),
            )
            for d_idx, (dy, rx, ry, gain) in enumerate(diamond_positions):
                pulse = 0.88 + 0.18 * math.sin(u * 14.0 + d_idx * 1.4)
                y_pos = dy + 0.28 * _ease_out(u, 2.4)
                if y_pos > 1.24:
                    continue
                m_dia = C.make_emissive_tube_mat(
                    f"muz_dia_{fi}_{d_idx}",
                    color=_lerp_rgb((1.0, 0.99, 0.92), (1.0, 0.65, 0.18), d_idx * 0.24 + u * 0.4),
                    strength=12.5 * gain * mach_env,
                    alpha=min(1.0, 1.25 * gain * mach_env),
                    edge_power=1.35,
                )
                frame_mats.append(m_dia)
                frame_objs.append(
                    _add_mach_diamond(
                        sc,
                        f"muz_dia_ob_{fi}_{d_idx}",
                        radius_x=rx * pulse * (0.65 + 0.35 * mach_env),
                        radius_y=ry * pulse * (0.70 + 0.30 * mach_env),
                        location=(0.0, y_pos, 0.38),
                        mat=m_dia,
                    )
                )

        # 4. 30 directional hot spark needles
        for idx, nd in enumerate(needle_specs):
            if u > nd["life"]:
                continue
            tu = u / nd["life"]
            nd_rng = random.Random(nd["seed"])
            full_pts = C.bent_spark_path(
                breech + Vector((0.0, 0.0, nd["z0"] + 0.26)),
                nd["dir"],
                nd["reach"],
                nd["bend"],
                steps=10,
                z_arc=0.10,
                rng=nd_rng,
            )
            head_s = max(0.08, _ease_out(tu, nd["drag"]))
            tail_s = max(0.0, head_s - nd["tail_frac"] * (1.0 - 0.4 * tu))
            sub_pts = []
            for k in range(6):
                s = tail_s + (head_s - tail_s) * (k / 5.0)
                f_idx = s * (len(full_pts) - 1)
                i0 = int(min(len(full_pts) - 2, math.floor(f_idx)))
                frac = f_idx - i0
                pt = full_pts[i0].lerp(full_pts[i0 + 1], frac)
                sub_pts.append(Vector((
                    max(-1.38, min(1.38, pt.x)),
                    max(-1.30, min(1.46, pt.y)),
                    pt.z,
                )))
            heat = max(0.05, max(0.0, 1.0 - tu) ** 1.1)
            col = _lerp_rgb((1.0, 0.98, 0.86), (1.0, 0.42, 0.06), min(1.0, tu * 1.25))
            m_nd = C.make_emissive_tube_mat(
                f"muz_nd_{fi}_{idx}",
                color=col,
                strength=9.5 * heat,
                alpha=min(1.0, 1.3 * heat),
                edge_power=1.4,
            )
            frame_mats.append(m_nd)
            radii = [0.20 + 0.80 * (k / 5.0) for k in range(6)]
            frame_objs.append(
                C.add_curve_object(sc, f"muz_needle_{fi}_{idx}", sub_pts, bevel=nd["bevel"] * (0.65 + 0.5 * heat), mat=m_nd, radii=radii)
            )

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
        "spark_needle_count": len(needle_specs),
        "replaces": list(spec["replaces"]),
        "seconds": round(elapsed, 2),
    }


def _lumpy_flow_ico(scene, name, radius, location, rng):
    """Create a lumpy icosphere flow emitter for Mantaflow gas injection."""
    bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=2, radius=radius, location=location)
    ob = bpy.context.object
    ob.name = name
    for v in ob.data.vertices:
        v.co *= 1.0 + rng.uniform(-0.26, 0.26)
    return ob


def _attach_flow(obj, kind, density, on_start, on_end, temperature=0.0, fuel=0.0, velocity_coord=(0.0, 0.0, 0.0), drift=0.55, subframes=3):
    fm = obj.modifiers.new("gas_source", "FLUID")
    fm.fluid_type = "FLOW"
    fs = fm.flow_settings
    fs.flow_type = kind
    fs.flow_behavior = "INFLOW"
    fs.density = float(density)
    fs.temperature = float(temperature)
    if kind in ("FIRE", "BOTH"):
        fs.fuel_amount = float(fuel)
    fs.surface_distance = 1.4
    fs.volume_density = 1.0
    fs.use_initial_velocity = True
    fs.velocity_normal = 0.0
    fs.velocity_coord = tuple(velocity_coord)
    fs.velocity_factor = float(drift)
    fs.subframes = int(subframes)
    if on_start > 1:
        fs.use_inflow = False
        fs.keyframe_insert("use_inflow", frame=1)
        fs.keyframe_insert("use_inflow", frame=on_start - 1)
    fs.use_inflow = True
    fs.keyframe_insert("use_inflow", frame=on_start)
    fs.keyframe_insert("use_inflow", frame=on_end)
    fs.use_inflow = False
    fs.keyframe_insert("use_inflow", frame=on_end + 1)
    obj.hide_render = True
    return fs


def build_exhaust_plume(
    out_dir,
    phase="all",
    tile=512,
    samples=32,
    allow_cpu_selftest=False,
    sim_res_override=0,
    disable_noise=False,
):
    """Bake Mantaflow sim (res=128 + noise upres 2) and Cycles GPU render for wpn_trail_exhaust_plume."""
    asset_id = "wpn_trail_exhaust_plume"
    spec = ASSET_SPECS[asset_id]
    folder = Path(out_dir) / asset_id
    cache = folder / "cache"
    folder.mkdir(parents=True, exist_ok=True)

    sim_res = int(sim_res_override) if int(sim_res_override) > 0 else int(spec["mantaflow_res"])
    use_noise = not bool(disable_noise)
    noise_scale = int(spec["mantaflow_noise_scale"]) if use_noise else 1
    sim_frames = int(spec["sim_frames"])

    inputs = gas_cache.fingerprint(
        {
            "asset_id": asset_id,
            "resolution": sim_res,
            "use_noise": use_noise,
            "noise_scale": noise_scale,
            "sim_frames": sim_frames,
            "seed": spec["seed"],
        },
        [__file__, C.__file__, gas_cache.__file__],
    )

    started = time.monotonic()
    sim_seconds = 0.0

    if phase in ("sim", "all"):
        bpy.ops.wm.read_factory_settings(use_empty=True)
        sc = bpy.context.scene
        sc.frame_start = 1
        sc.frame_end = sim_frames
        sc.render.fps = 30
        sc.gravity = (0.0, 0.0, 0.0)

        if phase == "sim":
            gas_cache.begin(cache)
        else:
            cache.mkdir(parents=True, exist_ok=True)

        bpy.ops.mesh.primitive_cube_add(size=C.DOMAIN, location=(0.0, 0.0, 0.0))
        dom = bpy.context.object
        dom.name = "exhaust_mantaflow_domain"
        mod = dom.modifiers.new("Mantaflow", "FLUID")
        mod.fluid_type = "DOMAIN"
        ds = mod.domain_settings
        ds.domain_type = "GAS"
        ds.resolution_max = sim_res
        ds.use_adaptive_domain = False
        ds.alpha = 0.0
        ds.beta = 0.0
        ds.vorticity = 0.42
        ds.gravity = (0.0, 0.0, 0.0)
        ds.use_dissolve_smoke = True
        ds.dissolve_speed = 19
        ds.use_dissolve_smoke_log = True
        for side in ("front", "back", "right", "left", "top", "bottom"):
            setattr(ds, "use_collision_border_" + side, False)
        ds.use_noise = use_noise
        if use_noise:
            ds.noise_scale = noise_scale
            ds.noise_strength = 1.45
            ds.noise_pos_scale = 2.1
            ds.noise_time_anim = 0.25
        ds.cache_type = "ALL"
        ds.cache_directory = str(cache)
        ds.cache_frame_start = 1
        ds.cache_frame_end = sim_frames

        rng = random.Random(spec["seed"])

        subf = 1 if sim_res <= 32 else 3
        # Stationary pulsing thruster nozzle core emitting intense fire + smoke
        nozzle = _lumpy_flow_ico(sc, "exhaust_nozzle_core", 0.24, (0.0, -1.08, 0.0), rng)
        _attach_flow(nozzle, "BOTH", density=2.2, on_start=1, on_end=18, temperature=2.1, fuel=2.0, velocity_coord=(0.0, 3.6, 0.0), drift=0.5, subframes=subf)

        # 9 keyframed curling wake clumps laying rich smoky eddies along +Y
        for k in range(9):
            start_f = 1 + (k % 5) * 2
            travel = 14 + (k % 3) * 3
            clump = _lumpy_flow_ico(sc, f"exhaust_clump_{k}", rng.uniform(0.18, 0.26), (0.0, -1.04, 0.0), rng)
            side_amp = rng.choice((-1.0, 1.0)) * rng.uniform(0.24, 0.62)
            freq = rng.uniform(1.1, 1.8)
            z_off = rng.uniform(-0.18, 0.18)
            y_end = rng.uniform(0.75, 1.24)
            for f in range(start_f, min(sim_frames, start_f + travel) + 1):
                tu = (f - start_f) / max(1.0, float(travel))
                y = -1.04 + (y_end + 1.04) * _ease_out(tu, 2.2)
                x = side_amp * math.sin(tu * math.pi * freq) * (0.25 + 0.75 * tu)
                clump.location = (x, y, z_off * tu)
                clump.keyframe_insert("location", frame=f)
            on_end = min(sim_frames - 2, start_f + max(3, travel // 2))
            if k < 4:
                _attach_flow(clump, "BOTH", density=2.0, on_start=start_f, on_end=on_end, temperature=1.5, fuel=1.25, velocity_coord=(0.0, 1.8, 0.0), drift=0.6, subframes=subf)
            else:
                _attach_flow(clump, "SMOKE", density=2.2, on_start=start_f, on_end=on_end, velocity_coord=(0.0, 1.4, 0.0), drift=0.65, subframes=subf)

        bpy.context.view_layer.objects.active = dom
        bpy.ops.object.select_all(action="DESELECT")
        dom.select_set(True)
        print(f"MANTAFLOW_BAKE {asset_id} res={sim_res} noise={use_noise} scale={noise_scale}", flush=True)
        sim_t0 = time.monotonic()
        with C.isolated_temp_cwd(prefix="manta_exhaust_3563_"):
            res = bpy.ops.fluid.bake_all()
        if res != {"FINISHED"}:
            raise RuntimeError(f"Mantaflow bake failed for {asset_id}")
        sim_seconds = time.monotonic() - sim_t0
        gas_cache.save(folder, cache, dom, ds, inputs, sim_seconds)
        if phase == "sim":
            return {
                "asset_id": asset_id,
                "category": spec["category"],
                "phase": "sim",
                "sim_solver": "Mantaflow CPU",
                "mantaflow_resolution": sim_res,
                "mantaflow_noise_scale": noise_scale if use_noise else 0,
                "sim_seconds": round(sim_seconds, 2),
            }

    # Render phase: load verified Mantaflow cache and render 16 backlit wake frames with thruster core
    sc, backend, device_names = C.setup_scene(
        tile=tile,
        samples=samples,
        allow_cpu_selftest=allow_cpu_selftest,
        frame_end=sim_frames,
        ambient_tint=(0.07, 0.08, 0.14),
        ambient_strength=0.20,
        volume_bounces=2,
        transparent_bounces=14,
    )
    dom, cached_sim_s = gas_cache.load(folder, cache, inputs)
    sim_seconds = cached_sim_s

    C.add_area_light(sc, "exhaust_key", (-3.2, 2.4, 5.4), (0.0, 0.1, 0.0), energy=880.0, size=3.6, color=(1.0, 0.90, 0.78))
    C.add_area_light(sc, "exhaust_back", (3.0, -1.6, 4.0), (0.0, 0.2, 0.0), energy=520.0, size=3.2, color=(0.68, 0.80, 1.0))

    dom_mat = C.make_mantaflow_domain_mat(
        "exhaust_vol_mat",
        smoke_color=(0.30, 0.28, 0.34),
        density_mult=5.4,
        fire_strength=8.5,
        fire_stops=(
            (0.00, (0.58, 0.08, 0.01)),
            (0.32, (1.00, 0.36, 0.05)),
            (0.68, (1.00, 0.80, 0.28)),
            (1.00, (1.00, 0.98, 0.90)),
        ),
        feather_min=1.18,
        feather_max=1.44,
        smoke_glow=0.14,
    )
    dom.data.materials.clear()
    dom.data.materials.append(dom_mat)

    rng = random.Random(spec["seed"] + 900)
    ember_specs = []
    for idx in range(18):
        angle = rng.gauss(0.0, 0.36)
        ember_specs.append({
            "dir": Vector((math.sin(angle), math.cos(angle), 0.0)),
            "reach": rng.uniform(1.10, 2.28),
            "bend": rng.choice((-1.0, 1.0)) * rng.uniform(0.35, 0.95),
            "phase": rng.uniform(0.0, 0.32),
            "bevel": rng.uniform(0.014, 0.024),
            "seed": spec["seed"] + 950 + idx,
        })

    for fi in range(FRAMES):
        u = fi / float(FRAMES - 1)
        sim_frame = 2 + fi * 2
        frame_objs = []
        frame_mats = []

        # Incandescent orange-white thruster core at nozzle rolling into wake
        thr_env = max(0.0, 1.0 - u * 0.72) ** 0.95
        if thr_env > 0.05:
            m_thr = C.make_radial_glow_disc_mat(
                f"exh_thr_{fi}",
                stops=((0.0, 0.0), (0.30, 0.35), (0.65, 0.85), (0.88, 1.0), (1.0, 1.0)),
                color_inner=(1.0, 0.99, 0.90),
                color_outer=(1.0, 0.44, 0.06),
                strength=10.5 * thr_env,
                noise_amp=0.35,
                noise_scale=4.2,
                noise_w=u * 3.8,
                alpha_gain=1.2 * thr_env,
            )
            frame_mats.append(m_thr)
            frame_objs.append(
                C.add_uv_disc(
                    sc,
                    f"exh_thr_ob_{fi}",
                    radius_x=0.34 + 0.14 * thr_env,
                    radius_y=0.62 + 0.24 * thr_env,
                    location=(0.0, -0.82 + 0.16 * math.sin(u * math.pi), 0.36),
                    segs=42,
                    mat=m_thr,
                )
            )

        # Hot thruster spark embers curling downstream through the wake
        for idx, em in enumerate(ember_specs):
            tu = (u - em["phase"]) / max(1.0 - em["phase"], 1e-4)
            if tu < 0.0 or tu > 0.95:
                continue
            em_rng = random.Random(em["seed"])
            full_pts = C.bent_spark_path(
                Vector((0.0, -1.04, 0.24)),
                em["dir"],
                em["reach"],
                em["bend"],
                steps=10,
                z_arc=0.10,
                rng=em_rng,
            )
            head_s = max(0.10, _ease_out(tu, 2.2))
            tail_s = max(0.0, head_s - 0.26)
            sub_pts = []
            for k in range(6):
                s = tail_s + (head_s - tail_s) * (k / 5.0)
                f_idx = s * (len(full_pts) - 1)
                i0 = int(min(len(full_pts) - 2, math.floor(f_idx)))
                frac = f_idx - i0
                pt = full_pts[i0].lerp(full_pts[i0 + 1], frac)
                sub_pts.append(Vector((
                    max(-1.32, min(1.32, pt.x)),
                    max(-1.26, min(1.42, pt.y)),
                    pt.z,
                )))
            heat = max(0.08, max(0.0, 1.0 - tu) ** 1.15)
            m_em = C.make_emissive_tube_mat(
                f"exh_em_{fi}_{idx}",
                color=_lerp_rgb((1.0, 0.96, 0.82), (1.0, 0.36, 0.04), min(1.0, tu * 1.3)),
                strength=8.5 * heat,
                alpha=min(1.0, 1.2 * heat),
                edge_power=1.45,
            )
            frame_mats.append(m_em)
            radii = [0.22 + 0.78 * (k / 5.0) for k in range(6)]
            frame_objs.append(C.add_curve_object(sc, f"exh_em_ob_{fi}_{idx}", sub_pts, bevel=em["bevel"], mat=m_em, radii=radii))

        sc.frame_set(sim_frame)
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
        "sim_solver": "Mantaflow CPU",
        "mantaflow_resolution": sim_res,
        "mantaflow_noise_scale": noise_scale if use_noise else 0,
        "tile": int(tile),
        "samples": int(samples),
        "frames": FRAMES,
        "key_frames": list(spec["key_frames"]),
        "sim_seconds": round(sim_seconds, 2),
        "replaces": list(spec["replaces"]),
        "seconds": round(elapsed, 2),
    }
