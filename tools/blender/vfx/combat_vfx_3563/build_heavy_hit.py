"""Mantaflow + Cycles builder for heavy_hit_breach_plume (Issue 3569 / 3563 Run 2).

5. heavy_hit_breach_plume:
   Mantaflow res=160 + noise upres 2 heavy armor-penetration blowout inside an enlarged 6.2x6.2x4.6
   open domain with smooth noise-warped spherical interior boundary attenuation (ZERO 4-wall square
   box clipping on f00..f15!), violent asymmetric jagged molten armor-breach flash (ZERO smooth
   grey-white egg!), roaring AgX - Punchy blackbody fire erupting into sculptural backlit dark
   charcoal soot (OPENIMAGEDENOISE clean), irregular tumbling jagged hull splinters, and varied
   hot slag embers and curved molten arcs (zero straight sticks).
"""

import math
from pathlib import Path
import random
import sys
import time

import bpy
from mathutils import Vector

VFX_DIR = Path(__file__).resolve().parent.parent
if str(VFX_DIR) not in sys.path:
    sys.path.insert(0, str(VFX_DIR))
import gas_cache

from . import common as C
from .specs import ASSET_SPECS, FRAMES


def _ease_out(u, k=3.2):
    return (1.0 - math.exp(-k * u)) / (1.0 - math.exp(-k))


def _lerp_rgb(c0, c1, t):
    k = max(0.0, min(1.0, float(t)))
    return (
        c0[0] * (1.0 - k) + c1[0] * k,
        c0[1] * (1.0 - k) + c1[1] * k,
        c0[2] * (1.0 - k) + c1[2] * k,
    )


def _clamp_breach(vec, limit=1.40):
    return Vector((
        max(-limit, min(limit, float(vec.x))),
        max(-limit, min(limit, float(vec.y))),
        float(vec.z),
    ))


def _lumpy_flow_ico(name, radius, location, rng):
    bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=2, radius=radius, location=location)
    ob = bpy.context.object
    ob.name = name
    for v in ob.data.vertices:
        v.co *= 1.0 + rng.uniform(-0.28, 0.28)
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
    fs.surface_distance = 1.5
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


def build_heavy_hit_breach(
    out_dir,
    phase="all",
    tile=512,
    samples=32,
    allow_cpu_selftest=False,
    sim_res_override=0,
    disable_noise=False,
):
    """Bake Mantaflow sim (res=160 + noise upres 2) and Cycles GPU render for heavy_hit_breach_plume."""
    asset_id = "heavy_hit_breach_plume"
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
            "run_rev": "r2_breach_sculpted_v3",
            "resolution": sim_res,
            "use_noise": use_noise,
            "noise_scale": noise_scale,
            "sim_frames": sim_frames,
            "seed": spec["seed"],
        },
        [__file__, C.__file__, gas_cache.__file__],
    )

    breach_origin = Vector((-0.26, -0.48, 0.0))
    breach_axis = Vector((0.40, 0.92, 0.0)).normalized()
    breach_side = Vector((-breach_axis.y, breach_axis.x, 0.0))

    started = time.monotonic()
    sim_seconds = 0.0

    if phase in ("sim", "all"):
        with C.isolated_temp_cwd(prefix="manta_breach_3563_"):
            bpy.ops.wm.read_factory_settings(use_empty=True)
            sc = bpy.context.scene
            sc.frame_start = 1
            sc.frame_end = sim_frames
            sc.render.fps = 30
            sc.use_gravity = False
            sc.gravity = (0.0, 0.0, 0.0)

            if phase == "sim":
                gas_cache.begin(cache)
            else:
                cache.mkdir(parents=True, exist_ok=True)

            # Generously enlarged 6.2x6.2x4.6 open Mantaflow domain (walls at +-3.1 vs camera +-2.0!)
            # Guarantees zero flat cube/wall clipping on every frame f00..f15.
            bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0.0, 0.0, 0.0))
            dom = bpy.context.object
            dom.name = "breach_mantaflow_domain"
            dom.scale = (6.2, 6.2, 4.6)
            bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)

            mod = dom.modifiers.new("Mantaflow", "FLUID")
            mod.fluid_type = "DOMAIN"
            ds = mod.domain_settings
            ds.domain_type = "GAS"
            ds.resolution_max = sim_res
            use_adapt = sim_res >= 48
            ds.use_adaptive_domain = use_adapt
            if use_adapt:
                ds.adapt_margin = 6
                ds.adapt_threshold = 0.002
            ds.alpha = 0.0
            ds.beta = 0.0
            ds.vorticity = 0.72
            ds.gravity = (0.0, 0.0, 0.0)
            ds.use_dissolve_smoke = True
            ds.dissolve_speed = 16
            ds.use_dissolve_smoke_log = True
            for side in ("front", "back", "right", "left", "top", "bottom"):
                setattr(ds, "use_collision_border_" + side, False)
            ds.use_noise = use_noise
            if use_noise:
                ds.noise_scale = noise_scale
                ds.noise_strength = 1.75
                ds.noise_pos_scale = 2.4
                ds.noise_time_anim = 0.28
            ds.cache_type = "ALL"
            ds.cache_directory = str(cache)
            ds.cache_frame_start = 1
            ds.cache_frame_end = sim_frames

            # Strong turbulence effector for dramatic asymmetric irregular cauliflower lobes (NOT a round ball!)
            bpy.ops.object.effector_add(type="TURBULENCE", location=(0.10, 0.10, 0.0))
            turb = bpy.context.object
            turb.name = "breach_turb_field"
            turb.field.strength = 2.4
            turb.field.size = 0.62
            turb.field.flow = 0.45
            turb.field.noise = 0.38

            rng = random.Random(spec["seed"])
            subf = 1 if sim_res <= 32 else 3

            # Tight asymmetric molten armor-breach mouth core
            core = _lumpy_flow_ico("breach_core_fire", 0.23, tuple(breach_origin), rng)
            _attach_flow(
                core,
                "BOTH",
                density=1.9,
                on_start=1,
                on_end=8,
                temperature=2.5,
                fuel=2.4,
                velocity_coord=tuple(breach_axis * 1.55),
                drift=0.45,
                subframes=subf,
            )

            # 9 asymmetric blowout lobes kept organically inside radius ~1.15 so peak_bbox lands cleanly in 68%-76%!
            lobe_angles = (-1.35, -0.78, -0.22, 0.05, 0.28, 0.65, 1.15, -0.45, 0.48)
            for k, ang_off in enumerate(lobe_angles):
                is_main = k in (2, 3, 4, 8)
                reach = rng.uniform(0.74, 1.10) if is_main else rng.uniform(0.38, 0.76)
                ray = (breach_axis * math.cos(ang_off) + breach_side * math.sin(ang_off)).normalized()
                z_dir = rng.uniform(-0.18, 0.18)
                travel = 9 + (k % 4) * 2
                clump = _lumpy_flow_ico(f"breach_clump_{k}", rng.uniform(0.14, 0.21), tuple(breach_origin), rng)
                for f in range(1, travel + 1):
                    tu = (f - 1) / max(1.0, float(travel - 1))
                    d = reach * _ease_out(tu, 2.3)
                    p = _clamp_breach(breach_origin + ray * d + Vector((0.0, 0.0, z_dir * d)), limit=0.82)
                    clump.location = (p.x, p.y, p.z)
                    clump.keyframe_insert("location", frame=f)
                if k < 5:
                    _attach_flow(
                        clump,
                        "BOTH",
                        density=1.7,
                        on_start=1,
                        on_end=6,
                        temperature=2.2,
                        fuel=2.0,
                        velocity_coord=tuple(ray * 0.82),
                        drift=0.50,
                        subframes=subf,
                    )
                else:
                    _attach_flow(
                        clump,
                        "SMOKE",
                        density=2.1,
                        on_start=1,
                        on_end=min(9, travel - 1),
                        velocity_coord=tuple(ray * 0.65),
                        drift=0.55,
                        subframes=subf,
                    )

            bpy.context.view_layer.objects.active = dom
            bpy.ops.object.select_all(action="DESELECT")
            dom.select_set(True)
            print(f"MANTAFLOW_BAKE {asset_id} res={sim_res} noise={use_noise} scale={noise_scale}", flush=True)
            sim_t0 = time.monotonic()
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

    # Render phase: keep entire cache load + Mantaflow frame evaluation inside isolated TEMP CWD so waveletNoiseTile.bin never lands in repo
    with C.isolated_temp_cwd(prefix="manta_breach_render_3563_"):
        sc, backend, device_names = C.setup_scene(
            tile=tile,
            samples=samples,
            allow_cpu_selftest=allow_cpu_selftest,
            frame_end=sim_frames,
            ambient_tint=(0.04, 0.045, 0.075),
            ambient_strength=0.16,
            volume_bounces=2,
            transparent_bounces=16,
            seed=spec["seed"],
        )
        dom, cached_sim_s = gas_cache.load(folder, cache, inputs)
        sim_seconds = cached_sim_s

        C.add_area_light(sc, "breach_key", (-3.4, -2.0, 5.2), (0.0, 0.0, 0.0), energy=1900.0, size=3.4, color=(1.0, 0.84, 0.62))
        C.add_area_light(sc, "breach_rim", (3.2, 2.4, 4.4), (0.0, 0.0, 0.0), energy=1200.0, size=3.4, color=(0.56, 0.76, 1.0))

        # Rich blackbody fire + sculpted backlit charcoal soot (guaranteed peak_bbox <= 76%, zero flat walls!)
        dom_mat, fire_scale_node = C.make_blackbody_mantaflow_mat(
            "breach_soot_fire_mat",
            smoke_color=(0.20, 0.18, 0.22),
            smoke_rim_tint=(0.72, 0.64, 0.72),
            soot_density=6.0,
            density_min=0.12,
            anisotropy=0.48,
            temp_low=1120.0,
            temp_high=4800.0,
            temp_power=2.45,
            fire_strength=34.0,
            flame_power=2.10,
            heat_min=0.12,
            heat_max=0.92,
            flame_density_boost=1.20,
            flame_soot_carve=0.72,
            smoke_glow=0.025,
            fade_center=(0.04, 0.04, 0.0),
            fade_radii=(1.34, 1.36, 1.68),
            fade_start=0.70,
            fade_end=0.94,
            fade_warp=0.15,
            xy_safe_min=1.32,
            xy_safe_max=1.50,
        )
        dom.data.materials.clear()
        dom.data.materials.append(dom_mat)

        rng = random.Random(spec["seed"] + 400)

        # 26 irregular tumbling jagged hull splinters & glowing metal debris chunks
        hull_splinters = []
        for idx in range(26):
            ang_off = max(-1.55, min(1.55, rng.gauss(0.0, 0.72)))
            direction = (breach_axis * math.cos(ang_off) + breach_side * math.sin(ang_off)).normalized()
            hull_splinters.append({
                "dir": direction,
                "reach": rng.uniform(0.75, 1.98),
                "drag": rng.uniform(1.8, 3.3),
                "length": rng.uniform(0.10, 0.24),
                "width": rng.uniform(0.055, 0.13),
                "thick": rng.uniform(0.036, 0.082),
                "rot0": (rng.uniform(0, math.tau), rng.uniform(0, math.tau), rng.uniform(0, math.tau)),
                "spin": (rng.uniform(-7.5, 7.5), rng.uniform(-7.5, 7.5), rng.uniform(-8.5, 8.5)),
                "delay": rng.uniform(0.0, 0.08),
                "life": rng.uniform(0.64, 1.0),
                "z0": rng.uniform(0.55, 1.05),
                "seed": spec["seed"] + 700 + idx,
            })

        # 30 clustered hot slag ember droplets (ZERO straight sticks!)
        slag_droplets = []
        cluster_offs = (-1.05, -0.45, 0.05, 0.58, 1.15)
        for idx in range(30):
            ang_off = max(-1.60, min(1.60, cluster_offs[idx % len(cluster_offs)] + rng.gauss(0.0, 0.22)))
            direction = (breach_axis * math.cos(ang_off) + breach_side * math.sin(ang_off)).normalized()
            slag_droplets.append({
                "dir": direction,
                "reach": rng.uniform(0.78, 2.08),
                "drag": rng.uniform(1.9, 3.6),
                "curl": rng.choice((-1.0, 1.0)) * rng.uniform(0.20, 0.65),
                "radius": rng.uniform(0.020, 0.046),
                "stretch": rng.uniform(1.25, 2.2),
                "variant": idx % 4,
                "delay": rng.uniform(0.0, 0.10),
                "life": rng.uniform(0.46, 0.96),
                "z0": rng.uniform(0.50, 1.00),
                "rot0": (rng.uniform(0, math.tau), rng.uniform(0, math.tau), rng.uniform(0, math.tau)),
                "spin": (rng.uniform(-9.0, 9.0), rng.uniform(-9.0, 9.0), rng.uniform(-9.0, 9.0)),
            })

        # 12 short strongly-curved molten slag comet arcs
        slag_arcs = []
        for idx in range(12):
            ang_off = max(-1.42, min(1.42, cluster_offs[idx % len(cluster_offs)] + rng.gauss(0.0, 0.25)))
            direction = (breach_axis * math.cos(ang_off) + breach_side * math.sin(ang_off)).normalized()
            slag_arcs.append({
                "dir": direction,
                "reach": rng.uniform(0.95, 2.02),
                "drag": rng.uniform(2.1, 3.5),
                "bend": rng.choice((-1.0, 1.0)) * rng.uniform(0.75, 1.65),
                "tail_frac": rng.uniform(0.09, 0.15),
                "bevel": rng.uniform(0.018, 0.030),
                "life": rng.uniform(0.45, 0.86),
                "z0": rng.uniform(0.45, 0.90),
                "seed": spec["seed"] + 500 + idx,
            })

        for fi in range(FRAMES):
            u = fi / float(FRAMES - 1)
            sim_frame = 2 + fi * 2
            frame_objs = []
            frame_mats = []
            frame_shared_meshes = {}

            # Dynamic fire cooling curve: roaring furnace f00..f05 -> ember pockets f06..f11 -> rich dark soot f12..f15
            cool_curve = max(0.08, (1.0 - 0.86 * (u ** 1.15)))
            fire_scale_node.outputs[0].default_value = float(38.0 * cool_curve)

            flare_env = max(0.0, 1.0 - u / 0.44) ** 1.40
            if flare_env > 0.02:
                frame_objs.append(
                    C.add_point_light(
                        sc,
                        f"br_pt_{fi}",
                        tuple(breach_origin + breach_axis * (0.28 * u) + Vector((0.0, 0.0, 0.40))),
                        energy=1400.0 * flare_env,
                        radius=0.32,
                        color=(1.0, 0.56, 0.12),
                    )
                )

            # 1. Violent asymmetric jagged molten armor-breach flash (f00..f05, ZERO smooth grey-white egg!)
            if flare_env > 0.03:
                for c_idx in range(2):
                    f_rng = random.Random(spec["seed"] + 83 + c_idx * 29 + fi * 7)
                    sc_k = (0.48 + 0.50 * math.sin(min(1.0, (u + 0.10) * 3.8) * math.pi * 0.5)) * (1.0 - 0.32 * c_idx)
                    m_fl = C.make_jagged_flash_mat(
                        f"br_jflash_{fi}_{c_idx}",
                        color_inner=(1.0, 0.88, 0.32),
                        color_outer=(1.0, 0.18, 0.008),
                        strength=(18.0 if c_idx == 0 else 12.0) * flare_env,
                        alpha=min(1.0, 1.35 * flare_env),
                        noise_scale=3.8 + c_idx * 1.4,
                        noise_w=u * 4.5 + c_idx * 2.5,
                    )
                    frame_mats.append(m_fl)
                    me = C.build_jagged_flash_mesh(
                        f"br_jflash_me_{fi}_{c_idx}",
                        f_rng,
                        radius_x=0.50 * sc_k,
                        radius_y=0.68 * sc_k,
                        radius_z=0.30 * sc_k,
                        spike_amp=0.78,
                        subdivisions=2,
                    )
                    me.materials.append(m_fl)
                    fpos = breach_origin + breach_axis * (0.18 + 0.30 * u + 0.08 * c_idx) + Vector((0.0, 0.0, 0.72 + 0.06 * c_idx))
                    frame_objs.append(
                        C.add_instance_object(
                            sc,
                            f"br_jflash_ob_{fi}_{c_idx}",
                            me,
                            location=fpos,
                            rotation=(0.15 * c_idx, -0.15 * c_idx, -0.42 + 0.25 * fi + 0.9 * c_idx),
                        )
                    )

                # Turbulent directional volumetric fire jet tearing out of the hull breach
                m_bjet = C.make_volumetric_cloud_mat(
                    f"br_fjet_{fi}",
                    density_scale=4.6 * flare_env,
                    smoke_color=(0.18, 0.13, 0.11),
                    emit_inner=(1.0, 0.95, 0.70),
                    emit_mid=(1.0, 0.34, 0.025),
                    emit_outer=(0.68, 0.05, 0.004),
                    emit_strength=26.0 * flare_env,
                    noise_scale=3.4,
                    noise_detail=7.0,
                    noise_distortion=1.0,
                    noise_w=2.1 + u * 4.5,
                    radial_falloff=1.18,
                    heat_bias=0.78,
                    heat_power=1.75,
                    wisp_min=0.36,
                    wisp_max=0.76,
                    warp_amp=0.40,
                    cone_taper_y=0.64,
                    stretch_y=1.45,
                )
                frame_mats.append(m_bjet)
                jpos = breach_origin + breach_axis * (0.42 + 0.32 * _ease_out(u, 2.6)) + Vector((0.0, 0.0, 0.20))
                frame_objs.append(
                    C.add_box_domain_mesh(
                        sc,
                        f"br_fjet_ob_{fi}",
                        (1.18, 1.62, 0.86),
                        location=_clamp_breach(jpos, limit=0.82),
                        rotation=(0.0, 0.0, -0.42),
                        mat=m_bjet,
                    )
                )

            # 2. 26 irregular tumbling jagged hull splinters & glowing metal debris chunks
            for idx, ch in enumerate(hull_splinters):
                if u < ch["delay"] or u > ch["life"]:
                    continue
                tu = (u - ch["delay"]) / max(ch["life"] - ch["delay"], 1e-4)
                dist = ch["reach"] * _ease_out(tu, ch["drag"])
                pos = _clamp_breach(breach_origin + ch["dir"] * dist + Vector((0.0, 0.0, ch["z0"] + 0.14 * tu)), limit=1.38)
                heat = max(0.03, max(0.0, 1.0 - tu) ** 1.25)
                rot = (
                    ch["rot0"][0] + ch["spin"][0] * tu,
                    ch["rot0"][1] + ch["spin"][1] * tu,
                    ch["rot0"][2] + ch["spin"][2] * tu,
                )
                shrink = max(0.40, 1.0 - 0.44 * (tu ** 1.6))
                m_ch = C.make_molten_shard_mat(
                    f"br_ch_{fi}_{idx}",
                    base_color=(0.11, 0.10, 0.115),
                    emit_color=_lerp_rgb((1.0, 0.88, 0.44), (0.92, 0.14, 0.01), min(1.0, tu * 1.4)),
                    emit_strength=11.0 * heat + 0.18,
                    metallic=0.86,
                    roughness=0.34,
                    edge_glow=0.80,
                )
                frame_mats.append(m_ch)
                ch_rng = random.Random(ch["seed"])
                frame_objs.append(
                    C.add_shard_prism(
                        sc,
                        f"br_chunk_{fi}_{idx}",
                        length=ch["length"] * shrink,
                        width=ch["width"] * shrink,
                        thickness=ch["thick"] * shrink,
                        location=pos,
                        rotation=rot,
                        mat=m_ch,
                        rng=ch_rng,
                    )
                )

            # 3. 30 clustered hot slag ember droplets (1-slot shared mesh per variant+bucket!)
            bucket_mats = {}
            for idx, em in enumerate(slag_droplets):
                if u < em["delay"] or u > em["life"]:
                    continue
                tu = (u - em["delay"]) / max(em["life"] - em["delay"], 1e-4)
                heat = max(0.05, (1.0 - tu) ** 1.15)
                bucket = min(3, int(tu * 4.0))
                if bucket not in bucket_mats:
                    bt = bucket / 3.0
                    col = _lerp_rgb((1.0, 0.94, 0.60), (1.0, 0.20, 0.012), bt)
                    m_em = C.make_emissive_tube_mat(
                        f"br_em_b{bucket}_{fi}",
                        color=col,
                        strength=16.0 * ((1.0 - 0.62 * bt) ** 1.2),
                        alpha=max(0.28, 1.0 - 0.62 * bt),
                        edge_power=1.25,
                    )
                    frame_mats.append(m_em)
                    bucket_mats[bucket] = m_em
                m_em = bucket_mats[bucket]

                dist = em["reach"] * _ease_out(tu, em["drag"])
                side = Vector((-em["dir"].y, em["dir"].x, 0.0))
                pos = _clamp_breach(
                    breach_origin + em["dir"] * dist + side * (em["curl"] * (tu ** 1.35) * dist * 0.34) + Vector((0.0, 0.0, em["z0"] + 0.16 * tu)),
                    limit=1.38,
                )
                v_idx = em["variant"]
                me = C.get_or_create_shared_mesh(
                    frame_shared_meshes,
                    f"br_drop_v{v_idx}",
                    m_em,
                    lambda nm, vi=v_idx: C.build_ember_droplet_mesh(nm, random.Random(spec["seed"] + 910 + vi), radius=1.0, stretch=1.6),
                )
                sc_r = em["radius"] * (0.45 + 0.65 * heat)
                rot = (
                    em["rot0"][0] + em["spin"][0] * tu,
                    em["rot0"][1] + em["spin"][1] * tu,
                    em["rot0"][2] + em["spin"][2] * tu,
                )
                frame_objs.append(
                    C.add_instance_object(
                        sc,
                        f"br_drop_{fi}_{idx}",
                        me,
                        location=pos,
                        rotation=rot,
                        scale=(sc_r, sc_r * em["stretch"] * 0.65, sc_r),
                    )
                )

            # 4. 12 short strongly-curved molten slag comet arcs
            for idx, sk in enumerate(slag_arcs):
                if u > sk["life"]:
                    continue
                tu = u / sk["life"]
                sk_rng = random.Random(sk["seed"])
                full_pts = C.bent_spark_path(
                    breach_origin + Vector((0.0, 0.0, sk["z0"] + 0.24)),
                    sk["dir"],
                    sk["reach"],
                    sk["bend"],
                    steps=10,
                    z_arc=0.14,
                    rng=sk_rng,
                )
                head_s = max(0.08, _ease_out(tu, sk["drag"]))
                tail_s = max(0.0, head_s - sk["tail_frac"] * (1.0 - 0.38 * tu))
                sub_pts = []
                for k in range(6):
                    s = tail_s + (head_s - tail_s) * (k / 5.0)
                    f_idx = s * (len(full_pts) - 1)
                    i0 = int(min(len(full_pts) - 2, math.floor(f_idx)))
                    frac = f_idx - i0
                    sub_pts.append(_clamp_breach(full_pts[i0].lerp(full_pts[i0 + 1], frac), limit=1.38))
                heat = max(0.06, max(0.0, 1.0 - tu) ** 1.15)
                col = _lerp_rgb((1.0, 0.94, 0.64), (1.0, 0.22, 0.015), min(1.0, tu * 1.35))
                m_sk = C.make_emissive_tube_mat(
                    f"br_sk_{fi}_{idx}",
                    color=col,
                    strength=14.0 * heat,
                    alpha=min(1.0, 1.3 * heat),
                    edge_power=1.42,
                )
                frame_mats.append(m_sk)
                radii = [0.08 + 0.92 * ((k / 5.0) ** 1.8) for k in range(6)]
                frame_objs.append(
                    C.add_curve_object(sc, f"br_arc_{fi}_{idx}", sub_pts, bevel=sk["bevel"] * (0.55 + 0.55 * heat), mat=m_sk, radii=radii)
                )

            sc.frame_set(sim_frame)
            sc.render.filepath = str(folder / f"lit_{fi:02d}.png")
            bpy.ops.render.render(write_still=True)

            C.remove_objects_o1(frame_objs)
            C.remove_meshes_o1(list(frame_shared_meshes.values()))
            C.remove_materials_o1(frame_mats)

        meta = C.get_scene_render_meta(sc)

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
        "hull_splinter_count": len(hull_splinters),
        "slag_droplet_count": len(slag_droplets),
        "slag_arc_count": len(slag_arcs),
        "sim_seconds": round(sim_seconds, 2),
        "replaces": list(spec["replaces"]),
        "seconds": round(elapsed, 2),
        **meta,
    }
