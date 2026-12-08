"""Blender 4.5 LTS Cycles bakes for issue 3376 death layers and 6.9a replacements.

Bakes six authored 3D Blender assets (packed into godot/fx/atlases/cores/):
  death_arc        Branched electrical discharge arcs spanning Y = -1.75..+1.75 (replaces RIBBON k==6).
  death_cable      Strained braided industrial cable with glowing torn strands spanning Y = -1.75..+1.75
                   (replaces Hullbreaker RIBBON k==0 tether lines).
  death_implode    Eclipse inward-collapsing singularity streams & obsidian shards (replaces SPRITE k==18 dots).
  flash_burst      Sharp asymmetric white-hot detonation flash starburst (per-faction flash layer).
  flash_prism      Faceted crystal caustic starburst for Glasswright stored-light detonation flash.
  death_seam_crack Single 512x512 orthographic Cycles render of fractured 3D armor-plate tear channel
                   (sampled by TEAR and SEAM_TELL shaders so zero untextured code tears remain).

Usage:
  blender.exe -b -t 8 -P tools/blender/vfx/bake_death_layers_3376.py -- OUT [--kinds a,b] [--tile 256] [--samples 16] [--cpu]
"""
import argparse
import json
import math
import pathlib
import random
import sys
import time

import bpy
from mathutils import Vector

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import route_common as route


def _clear_scene_geom():
    for ob in list(bpy.data.objects):
        if ob.type in ("MESH", "CURVE"):
            bpy.data.objects.remove(ob, do_unlink=True)


def _emissive_mat(name, color, strength, alpha=1.0):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Color"].default_value = (*color, 1.0)
    em.inputs["Strength"].default_value = strength
    if alpha >= 0.999:
        nt.links.new(em.outputs[0], out.inputs["Surface"])
    else:
        tr = nt.nodes.new("ShaderNodeBsdfTransparent")
        mix = nt.nodes.new("ShaderNodeMixShader")
        mix.inputs["Fac"].default_value = max(0.0, min(1.0, alpha))
        nt.links.new(tr.outputs[0], mix.inputs[1])
        nt.links.new(em.outputs[0], mix.inputs[2])
        nt.links.new(mix.outputs[0], out.inputs["Surface"])
    return m


def _noisy_emissive_mat(name, color, strength, alpha_k=1.6, nscale=5.0, seed=0.0, r_max=1.55):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    tc = nt.nodes.new("ShaderNodeTexCoord")

    nz = nt.nodes.new("ShaderNodeTexNoise")
    nz.noise_dimensions = "4D"
    nz.inputs["Scale"].default_value = nscale
    nz.inputs["Detail"].default_value = 6.0
    nz.inputs["Roughness"].default_value = 0.65
    nz.inputs["W"].default_value = seed
    nt.links.new(tc.outputs["Object"], nz.inputs["Vector"])

    vlen = nt.nodes.new("ShaderNodeVectorMath")
    vlen.operation = "LENGTH"
    nt.links.new(tc.outputs["Object"], vlen.inputs[0])
    rad = nt.nodes.new("ShaderNodeMapRange")
    rad.interpolation_type = "SMOOTHSTEP"
    rad.clamp = True
    rad.inputs["From Min"].default_value = 0.12
    rad.inputs["From Max"].default_value = r_max
    rad.inputs["To Min"].default_value = 1.0
    rad.inputs["To Max"].default_value = 0.0
    nt.links.new(vlen.outputs["Value"], rad.inputs["Value"])

    mask = nt.nodes.new("ShaderNodeMath")
    mask.operation = "MULTIPLY"
    nt.links.new(nz.outputs["Fac"], mask.inputs[0])
    nt.links.new(rad.outputs["Result"], mask.inputs[1])

    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Color"].default_value = (*color, 1.0)
    sm = nt.nodes.new("ShaderNodeMath")
    sm.operation = "MULTIPLY"
    sm.inputs[1].default_value = strength
    nt.links.new(mask.outputs["Value"], sm.inputs[0])
    nt.links.new(sm.outputs["Value"], em.inputs["Strength"])

    ap = nt.nodes.new("ShaderNodeMath")
    ap.operation = "MULTIPLY"
    ap.use_clamp = True
    ap.inputs[1].default_value = alpha_k
    nt.links.new(mask.outputs["Value"], ap.inputs[0])

    tr = nt.nodes.new("ShaderNodeBsdfTransparent")
    mix = nt.nodes.new("ShaderNodeMixShader")
    nt.links.new(ap.outputs["Value"], mix.inputs["Fac"])
    nt.links.new(tr.outputs[0], mix.inputs[1])
    nt.links.new(em.outputs[0], mix.inputs[2])
    nt.links.new(mix.outputs[0], out.inputs["Surface"])
    return m


def _curve(name, pts, bevel, mat, radii=None):
    cu = bpy.data.curves.new(name, "CURVE")
    cu.dimensions = "3D"
    cu.bevel_depth = bevel
    cu.bevel_resolution = 2
    sp = cu.splines.new("POLY")
    sp.points.add(len(pts) - 1)
    n = max(1, len(pts) - 1)
    for idx, q in enumerate(pts):
        sp.points[idx].co = (q.x, q.y, q.z, 1.0)
        if radii is not None:
            sp.points[idx].radius = max(0.05, radii[idx])
        else:
            u = idx / n
            sp.points[idx].radius = max(0.12, math.sin(u * math.pi) * 0.85 + 0.15)
    ob = bpy.data.objects.new(name, cu)
    bpy.context.scene.collection.objects.link(ob)
    cu.materials.append(mat)
    return ob


def _jagged_path(a, b, steps, amp, rng):
    pts = []
    ba = b - a
    perp = Vector((-ba.y, ba.x, 0.0))
    if perp.length < 1e-4:
        perp = Vector((1.0, 0.0, 0.0))
    else:
        perp.normalize()
    for k in range(steps + 1):
        u = k / steps
        env = math.sin(u * math.pi)
        off = rng.uniform(-1.0, 1.0) * amp * env
        zoff = rng.uniform(-0.25, 0.25) * amp * env
        pts.append(a.lerp(b, u) + perp * off + Vector((0.0, 0.0, zoff)))
    return pts


def bake_death_arc(out, args):
    """3D branched electrical arc flipbook spanning Y = -1.72..+1.72 between two torn faces."""
    sc = route.reset(16)
    folder = out / "death_arc"
    folder.mkdir(parents=True, exist_ok=True)
    devices = route.render_setup(sc, args.tile, cpu=args.cpu, samples=args.samples)
    sc.render.film_transparent = True
    route.world(sc, lit=False)

    for i in range(16):
        _clear_scene_geom()
        t = i / 15.0
        rng = random.Random(33761 + i * 97)
        fade = (1.0 - max(0.0, (t - 0.65) / 0.35) ** 1.4) * (0.75 + 0.25 * math.sin(i * 2.1))
        # Core white-cyan trunk + cooler outer plasma halo + branching forks.
        core_mat = _emissive_mat(f"arc_core_{i}", (0.94, 0.98, 1.0), 14.0 * fade, min(1.0, 0.98 * fade))
        halo_mat = _emissive_mat(f"arc_halo_{i}", (0.36, 0.72, 1.0), 4.2 * fade, min(1.0, 0.42 * fade))
        fork_mat = _emissive_mat(f"arc_fork_{i}", (0.62, 0.88, 1.0), 8.0 * fade, min(1.0, 0.78 * fade))

        a = Vector((rng.uniform(-0.14, 0.14), -1.72, 0.0))
        b = Vector((rng.uniform(-0.14, 0.14), 1.72, 0.0))
        main_pts = _jagged_path(a, b, 15, 0.36, rng)
        _curve(f"arc_main_{i}", main_pts, 0.030 * (0.55 + 0.45 * fade), core_mat)
        _curve(f"arc_halo_{i}", main_pts, 0.095 * (0.55 + 0.45 * fade), halo_mat)

        # Secondary parallel crackle trunk leaping slightly offset.
        a2 = a + Vector((rng.uniform(-0.18, 0.18), 0.08, 0.0))
        b2 = b + Vector((rng.uniform(-0.18, 0.18), -0.08, 0.0))
        sec_pts = _jagged_path(a2, b2, 13, 0.48, rng)
        _curve(f"arc_sec_{i}", sec_pts, 0.018 * (0.5 + 0.5 * fade), fork_mat)

        # 5 to 7 jagged side forks branching off the main trunk (staying well inside Y = -1.7..+1.7).
        n_forks = 6
        for f in range(n_forks):
            idx = rng.randint(2, len(main_pts) - 3)
            p0 = main_pts[idx]
            side = 1.0 if (f % 2 == 0) else -1.0
            dy = rng.uniform(-0.45, 0.45)
            dx = side * rng.uniform(0.28, 0.72)
            p1 = Vector((max(-1.45, min(1.45, p0.x + dx)), max(-1.60, min(1.60, p0.y + dy)), rng.uniform(-0.1, 0.1)))
            fpts = _jagged_path(p0, p1, 6, 0.14, rng)
            radii = [max(0.06, 1.0 - k / 6.0) for k in range(7)]
            _curve(f"arc_f_{i}_{f}", fpts, 0.017 * fade, fork_mat, radii=radii)

        # Irregular plasma contact flares at both torn-face anchor ends (no neat round dots).
        for end_idx, ep in enumerate((a, b)):
            bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=2, radius=0.065 * (0.5 + 0.5 * fade), location=ep)
            ec = bpy.context.object
            for v in ec.data.vertices:
                v.co *= 1.0 + rng.uniform(-0.45, 0.55)
            ec.data.materials.append(_noisy_emissive_mat(f"arc_end_{i}_{end_idx}", (0.85, 0.96, 1.0), 10.0 * fade, 1.8 * fade, 6.0, i + end_idx * 3.1, 0.14))

        sc.render.filepath = str(folder / f"lit_{i:02d}.png")
        bpy.ops.render.render(write_still=True)

    print("BAKE_DONE death_arc", flush=True)
    return dict(kind="death_arc", mode="cycles_3d", frames=16, device=devices, authored=True)


def bake_death_cable(out, args):
    """3D strained industrial tether cable & snapping glowing wires spanning Y = -1.76..+1.76."""
    sc = route.reset(16)
    folder = out / "death_cable"
    folder.mkdir(parents=True, exist_ok=True)
    devices = route.render_setup(sc, args.tile, cpu=args.cpu, samples=args.samples)
    sc.render.film_transparent = True
    route.world(sc, lit=True, tint=(0.12, 0.10, 0.10))
    route.key_light(sc)

    for i in range(16):
        _clear_scene_geom()
        t = i / 15.0
        rng = random.Random(33762 + i * 53)
        # Frames 0..11: taut sagging braided cables glowing hotter at frayed middle; frames 12..15: snap apart!
        snapped = i >= 12
        snap_t = max(0.0, (i - 11) / 4.0)
        sag = 0.24 * (1.0 - 0.65 * min(1.0, t * 1.4))

        steel_mat = bpy.data.materials.new(f"cable_steel_{i}")
        steel_mat.use_nodes = True
        bsdf = steel_mat.node_tree.nodes.get("Principled BSDF")
        bsdf.inputs["Base Color"].default_value = (0.24, 0.16, 0.13, 1.0)
        bsdf.inputs["Metallic"].default_value = 0.78
        bsdf.inputs["Roughness"].default_value = 0.42
        bsdf.inputs["Emission Color"].default_value = (1.0, 0.34, 0.08, 1.0)
        bsdf.inputs["Emission Strength"].default_value = 0.45 + 1.2 * min(1.0, t * 1.3)

        hot_mat = _emissive_mat(f"cable_hot_{i}", (1.0, 0.62, 0.20), 6.5 + 5.0 * min(1.0, t * 1.4), 0.95)
        spark_mat = _emissive_mat(f"cable_spk_{i}", (1.0, 0.85, 0.48), 11.0 * (1.0 - 0.4 * snap_t), 0.92)

        for strand in range(3):
            x_off = (strand - 1) * 0.075
            twist_ph = strand * 2.1
            if not snapped:
                pts = []
                for k in range(17):
                    u = k / 16.0
                    y = -1.76 + 3.52 * u
                    s = math.sin(u * math.pi)
                    x = x_off + math.sin(u * math.tau * 2.5 + twist_ph) * 0.045 + sag * s
                    z = math.cos(u * math.tau * 2.5 + twist_ph) * 0.045
                    pts.append(Vector((x, y, z)))
                _curve(f"cab_{i}_{strand}", pts, 0.028 if strand == 1 else 0.018, steel_mat if strand != 1 else hot_mat)
            else:
                # Two recoiling torn halves whipping back toward anchors with hot frayed tips.
                gap = 0.18 + 0.95 * snap_t
                for half_s in (-1.0, 1.0):
                    pts = []
                    for k in range(9):
                        u = k / 8.0
                        y = half_s * (1.76 - (1.76 - gap) * u)
                        whip = math.sin(u * math.pi * 1.5 + strand) * 0.28 * snap_t * u
                        pts.append(Vector((x_off + whip, y, 0.05 * u)))
                    _curve(f"cab_s_{i}_{strand}_{int(half_s)}", pts, 0.024 if strand == 1 else 0.016, hot_mat if strand == 1 else steel_mat)

        # Frayed hot wire spurs & tiny tension sparks near the stressed middle.
        for s_idx in range(6):
            uy = rng.uniform(-0.55, 0.55)
            p0 = Vector((sag * 0.75 + rng.uniform(-0.08, 0.08), uy, 0.0))
            ang = rng.uniform(0.0, math.tau)
            dist = rng.uniform(0.14, 0.46) * (1.5 if snapped else 0.8)
            p1 = p0 + Vector((math.cos(ang) * dist, math.sin(ang) * dist, 0.04))
            fpts = _jagged_path(p0, p1, 4, 0.07, rng)
            _curve(f"cab_sp_{i}_{s_idx}", fpts, 0.012, spark_mat, radii=[1.0, 0.75, 0.5, 0.25, 0.05])

        sc.render.filepath = str(folder / f"lit_{i:02d}.png")
        bpy.ops.render.render(write_still=True)

    print("BAKE_DONE death_cable", flush=True)
    return dict(kind="death_cable", mode="cycles_3d", frames=16, device=devices, authored=True)


def bake_death_implode(out, args):
    """Eclipse inward-collapsing singularity streams & obsidian shards (replaces SPRITE k==18)."""
    sc = route.reset(16)
    folder = out / "death_implode"
    folder.mkdir(parents=True, exist_ok=True)
    devices = route.render_setup(sc, args.tile, cpu=args.cpu, samples=args.samples)
    sc.render.film_transparent = True
    route.world(sc, lit=False)

    rng = random.Random(33763)
    streams = []
    for j in range(22):
        ang = math.tau * j / 22.0 + rng.uniform(-0.18, 0.18)
        r_start = rng.uniform(1.15, 1.72)
        twist = rng.choice([-1.0, 1.0]) * rng.uniform(0.45, 1.15)
        thick = rng.uniform(0.015, 0.032)
        delay = rng.uniform(0.0, 0.18)
        streams.append((ang, r_start, twist, thick, delay))

    for i in range(16):
        _clear_scene_geom()
        t = i / 15.0
        # Streams accelerate radially INWARD toward a tight white-gold collapse point, then snap out!
        collapse = min(1.0, t / 0.85)
        snap = math.exp(-((t - 0.78) / 0.11) ** 2)
        fade = 1.0 - max(0.0, (t - 0.84) / 0.16) ** 1.3

        # Torn jagged obsidian void core (displaced irregular shards, never a smooth round ball or polygon).
        void_r = max(0.05, 0.42 * (1.0 - 0.68 * collapse))
        bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=3, radius=void_r, location=(0, 0, -0.1))
        void_ob = bpy.context.object
        vrng = random.Random(33763 + i * 31)
        for v in void_ob.data.vertices:
            v.co *= 1.0 + vrng.uniform(-0.38, 0.44)
        void_ob.data.materials.append(_noisy_emissive_mat(f"imp_void_{i}", (0.04, 0.02, 0.10), 0.35, 1.9 * fade, 4.2, i * 0.7, 0.65))

        # Jagged snapping white-gold singularity flare (noisy torn emission + sharp asymmetric spikes, never an octagon).
        snap_r = max(0.04, 0.22 + 0.38 * snap)
        bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=3, radius=snap_r, location=(0, 0, 0.06))
        snap_ob = bpy.context.object
        for v in snap_ob.data.vertices:
            v.co *= 1.0 + vrng.uniform(-0.40, 0.48)
        snap_ob.data.materials.append(_noisy_emissive_mat(f"imp_snap_{i}", (1.0, 0.92, 0.72), (4.0 + 16.0 * snap) * fade, 2.2 * fade, 3.6, i * 0.5, 0.65))
        if snap > 0.12:
            sn_mat = _emissive_mat(f"imp_sray_{i}", (1.0, 0.94, 0.76), 14.0 * snap * fade, 0.92 * fade)
            for sj in range(10):
                sa = math.tau * sj / 10.0 + vrng.uniform(-0.25, 0.25)
                sr = vrng.uniform(0.35, 1.05) * snap
                spts = [Vector((0, 0, 0.08)), Vector((math.cos(sa) * sr * 0.5, math.sin(sa) * sr * 0.5, 0.08)), Vector((math.cos(sa) * sr, math.sin(sa) * sr, 0.08))]
                _curve(f"imp_sr_{i}_{sj}", spts, 0.028 * snap * fade, sn_mat, radii=[1.0, 0.45, 0.04])

        smat = _emissive_mat(f"imp_str_{i}", (0.78, 0.56, 1.0), (5.5 + 6.0 * snap) * fade, 0.88 * fade)
        gmat = _emissive_mat(f"imp_gld_{i}", (1.0, 0.86, 0.54), (7.5 + 7.0 * snap) * fade, 0.92 * fade)

        for j, (ang, r0, twist, thick, delay) in enumerate(streams):
            u_t = max(0.0, min(1.0, (t - delay) / max(0.88 - delay, 0.1)))
            outer_r = max(0.06, r0 * (1.0 - 0.92 * (u_t ** 1.7)))
            inner_r = max(0.02, outer_r * 0.28)
            pts = []
            radii = []
            for k in range(8):
                u = k / 7.0
                rr = inner_r + (outer_r - inner_r) * u
                a = ang + twist * (1.0 - u) * (0.4 + 0.9 * u_t)
                pts.append(Vector((math.cos(a) * rr, math.sin(a) * rr, 0.04 * math.sin(u * math.pi))))
                radii.append(max(0.08, (1.0 - u) * 0.95 + 0.12))
            _curve(f"imp_s_{i}_{j}", pts, thick * fade, gmat if j % 4 == 0 else smat, radii=radii)

        sc.render.filepath = str(folder / f"lit_{i:02d}.png")
        bpy.ops.render.render(write_still=True)

        # Pass 2: pure bright emission without the obsidian void sphere.
        void_ob.hide_render = True
        sc.render.film_transparent = False
        sc.render.filepath = str(folder / f"fire_{i:02d}.png")
        bpy.ops.render.render(write_still=True)
        sc.render.film_transparent = True

    print("BAKE_DONE death_implode", flush=True)
    return dict(kind="death_implode", mode="cycles_3d", frames=16, device=devices, authored=True)


def bake_flash_burst(out, args):
    """Sharp asymmetric white-hot detonation flash starburst (zero round circular bullseye)."""
    sc = route.reset(16)
    folder = out / "flash_burst"
    folder.mkdir(parents=True, exist_ok=True)
    devices = route.render_setup(sc, args.tile, cpu=args.cpu, samples=args.samples)
    sc.render.film_transparent = True
    route.world(sc, lit=False)

    rng = random.Random(33764)
    spikes = []
    for j in range(16):
        ang = math.tau * j / 16.0 + rng.uniform(-0.22, 0.22)
        reach = rng.uniform(0.75, 1.65) * (1.15 if j % 3 == 0 else 0.78)
        thick = rng.uniform(0.035, 0.095)
        bend = rng.uniform(-0.18, 0.18)
        spikes.append((ang, reach, thick, bend))

    for i in range(16):
        _clear_scene_geom()
        t = i / 15.0
        # Fast blinding ignition in cells 0..3, sharp decay through cells 4..13, clean snuff-out at 14..15.
        rise = 1.0 - math.exp(-t * 18.0) if i > 0 else 0.85
        decay = max(0.0, 1.0 - (t ** 0.72))
        env = max(0.0, rise * decay)
        if env < 0.01:
            sc.render.filepath = str(folder / f"lit_{i:02d}.png")
            bpy.ops.render.render(write_still=True)
            continue

        # Irregular torn central core + blazing inner white heart (no center pinhole).
        bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=3, radius=max(0.10, 0.68 * (0.45 + 0.75 * env)), location=(0, 0, 0))
        core = bpy.context.object
        crng = random.Random(33764 + i * 17)
        for v in core.data.vertices:
            v.co *= 1.0 + crng.uniform(-0.34, 0.38)
        core.data.materials.append(_noisy_emissive_mat(f"fl_core_{i}", (1.0, 0.99, 0.96), 18.0 * env, 2.4 * env, 3.0, i * 0.4, 0.96))

        bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=2, radius=max(0.06, 0.24 * (0.4 + 0.7 * env)), location=(0, 0, 0.05))
        heart = bpy.context.object
        for v in heart.data.vertices:
            v.co *= 1.0 + crng.uniform(-0.28, 0.32)
        heart.data.materials.append(_emissive_mat(f"fl_heart_{i}", (1.0, 1.0, 1.0), 20.0 * env, min(1.0, 0.95 * env)))

        # Asymmetric jagged shock rays bursting cleanly from the origin (r = 0.0).
        ray_mat = _emissive_mat(f"fl_ray_{i}", (1.0, 0.97, 0.92), 12.0 * env, min(1.0, 0.88 * env))
        for j, (ang, reach, thick, bend) in enumerate(spikes):
            r_now = reach * (0.35 + 0.85 * math.sqrt(min(1.0, (t + 0.08) * 1.4))) * (0.4 + 0.6 * env)
            pts = []
            radii = []
            for k in range(7):
                u = k / 6.0
                rr = r_now * u
                a = ang + bend * u * u
                pts.append(Vector((math.cos(a) * rr, math.sin(a) * rr, 0.03 * math.sin(u * math.pi))))
                radii.append(max(0.04, (1.0 - u) ** 1.25))
            _curve(f"fl_sp_{i}_{j}", pts, thick * (0.45 + 0.55 * env), ray_mat, radii=radii)

        sc.render.filepath = str(folder / f"lit_{i:02d}.png")
        bpy.ops.render.render(write_still=True)

    print("BAKE_DONE flash_burst", flush=True)
    return dict(kind="flash_burst", mode="cycles_3d", frames=16, device=devices, authored=True)


def bake_flash_prism(out, args):
    """Faceted crystal caustic starburst for Glasswright stored-light detonation (zero grey fog, zero hexagon)."""
    sc = route.reset(16)
    folder = out / "flash_prism"
    folder.mkdir(parents=True, exist_ok=True)
    devices = route.render_setup(sc, args.tile, cpu=args.cpu, samples=args.samples)
    sc.render.film_transparent = True
    route.world(sc, lit=False)

    rng = random.Random(33765)
    # Crisp straight refractive caustic blades & rainbow optical rays (varying lengths and widths).
    palette = [
        (1.0, 1.0, 1.0),
        (0.24, 1.0, 0.72),
        (0.22, 0.84, 1.0),
        (0.95, 0.35, 1.0),
        (1.0, 0.86, 0.25),
    ]
    blades = []
    for j in range(14):
        ang = math.tau * j / 14.0 + rng.uniform(-0.18, 0.18)
        reach = rng.uniform(0.95, 1.82) * (1.2 if j % 3 == 0 else 0.78)
        width = rng.uniform(0.055, 0.145) * (1.25 if j % 4 == 0 else 0.75)
        col = palette[j % len(palette)]
        blades.append((ang, reach, width, col))

    for i in range(16):
        _clear_scene_geom()
        t = i / 15.0
        rise = 1.0 - math.exp(-t * 16.0) if i > 0 else 0.90
        decay = max(0.0, 1.0 - (t ** 0.82))
        env = max(0.0, rise * decay)
        if env < 0.01:
            sc.render.filepath = str(folder / f"lit_{i:02d}.png")
            bpy.ops.render.render(write_still=True)
            continue

        # Irregular shattered light heart (noisy volumetric-style fractured crystal core, never a neat hexagon).
        bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=3, radius=max(0.08, 0.48 * (0.4 + 0.7 * env)), location=(0, 0, 0.05))
        dia = bpy.context.object
        drng = random.Random(33765 + i * 19)
        for v in dia.data.vertices:
            v.co *= 1.0 + drng.uniform(-0.36, 0.42)
        dia.data.materials.append(_noisy_emissive_mat(f"pr_core_{i}", (1.0, 1.0, 1.0), 20.0 * env, 2.5 * env, 3.8, i * 0.3, 0.80))

        # Razor-sharp straight optical prism caustic shafts radiating outward from origin.
        for j, (ang, reach, width, col) in enumerate(blades):
            r_now = reach * (0.35 + 0.82 * math.sqrt(min(1.0, t * 1.6 + 0.08))) * (0.40 + 0.60 * env)
            rmat = _emissive_mat(f"pr_r_{i}_{j}", col, (13.0 if j % 5 == 0 else 9.5) * env, min(1.0, 0.90 * env))
            pts = [
                Vector((0.0, 0.0, 0.03 * (j % 3))),
                Vector((math.cos(ang) * r_now * 0.35, math.sin(ang) * r_now * 0.35, 0.03 * (j % 3))),
                Vector((math.cos(ang) * r_now, math.sin(ang) * r_now, 0.03 * (j % 3))),
            ]
            _curve(f"pr_ray_{i}_{j}", pts, width * (0.45 + 0.55 * env), rmat, radii=[0.75, 0.55, 0.02])

        sc.render.filepath = str(folder / f"lit_{i:02d}.png")
        bpy.ops.render.render(write_still=True)

    print("BAKE_DONE flash_prism", flush=True)
    return dict(kind="flash_prism", mode="cycles_3d", frames=16, device=devices, authored=True)


def bake_death_seam_crack(out, args):
    """Single 512x512 Cycles orthographic bake of a 3D fractured armor-plate tear channel."""
    sc = route.reset(1)
    folder = out / "death_seam_crack"
    folder.mkdir(parents=True, exist_ok=True)
    devices = route.render_setup(sc, 512, cpu=args.cpu, samples=max(args.samples, 24))
    sc.render.film_transparent = True
    route.world(sc, lit=False)
    _clear_scene_geom()

    rng = random.Random(33766)
    # Build a periodic jagged main molten armor fracture along Y = -2.0..+2.0 (centered at X = 0),
    # plus branching stress hairline fissures encoded in green and scorched fracture rim in blue.
    main_pts = []
    steps = 40
    for k in range(steps + 1):
        u = k / steps
        y = -2.0 + 4.0 * u
        # Periodic wave + jagged stepped plate offset so texture wraps cleanly along Y!
        ang = u * math.tau
        jag = (
            0.16 * math.sin(ang * 2.0 + 0.4)
            + 0.11 * math.sin(ang * 5.0 + 1.9)
            + 0.06 * math.cos(ang * 11.0 + 0.7)
            + 0.03 * math.sin(ang * 19.0 + 2.3)
        )
        main_pts.append(Vector((jag, y, 0.05)))

    # R channel: blazing molten inner crack core; B channel: wider scorched fracture lip; G channel: branching hairline fissures.
    molten_mat = _emissive_mat("seam_molten", (1.0, 0.35, 0.75), 3.2, 1.0)
    lip_mat = _emissive_mat("seam_lip", (0.55, 0.18, 1.0), 1.4, 0.72)
    hair_mat = _emissive_mat("seam_hair", (0.28, 1.0, 0.55), 2.4, 0.90)

    _curve("seam_core", main_pts, 0.065, molten_mat, radii=[0.85 + 0.25 * math.sin(k * 0.9) for k in range(len(main_pts))])
    _curve("seam_lip", main_pts, 0.185, lip_mat, radii=[0.80 + 0.30 * math.cos(k * 0.7) for k in range(len(main_pts))])

    # 28 branching stepped hairline cracks shooting sideways off the fracture seam.
    for j in range(28):
        idx = rng.randint(2, len(main_pts) - 3)
        p0 = main_pts[idx]
        side = 1.0 if (j % 2 == 0) else -1.0
        reach = rng.uniform(0.32, 1.35)
        dy = rng.uniform(-0.38, 0.38)
        p1 = Vector((p0.x + side * reach, max(-1.92, min(1.92, p0.y + dy)), 0.02))
        fpts = _jagged_path(p0, p1, 6, 0.12, rng)
        radii = [max(0.08, (1.0 - k / 6.0) ** 1.1) for k in range(7)]
        _curve(f"seam_h_{j}", fpts, rng.uniform(0.018, 0.036), hair_mat, radii=radii)

    sc.render.filepath = str(folder / "death_seam_crack.png")
    bpy.ops.render.render(write_still=True)
    print("BAKE_DONE death_seam_crack", flush=True)
    return dict(kind="death_seam_crack", mode="cycles_3d_tex", size=512, device=devices, authored=True)


BAKE_FNS = {
    "death_arc": bake_death_arc,
    "death_cable": bake_death_cable,
    "death_implode": bake_death_implode,
    "flash_burst": bake_flash_burst,
    "flash_prism": bake_flash_prism,
    "death_seam_crack": bake_death_seam_crack,
}


def main():
    p = argparse.ArgumentParser()
    p.add_argument("out")
    p.add_argument("--kinds", default="")
    p.add_argument("--tile", type=int, default=256)
    p.add_argument("--samples", type=int, default=16)
    p.add_argument("--cpu", action="store_true")
    argv = sys.argv[sys.argv.index("--") + 1 :] if "--" in sys.argv else sys.argv[1:]
    args = p.parse_args(argv)

    out = pathlib.Path(args.out).resolve()
    out.mkdir(parents=True, exist_ok=True)
    selected = list(BAKE_FNS.keys()) if not args.kinds else [k for k in args.kinds.split(",") if k in BAKE_FNS]

    start = time.time()
    records = []
    for kind in selected:
        records.append(BAKE_FNS[kind](out, args))

    flip_records = [r for r in records if r.get("frames") == 16]
    (out / "bake.json").write_text(
        json.dumps(dict(records=flip_records, all_records=records, seconds=round(time.time() - start, 2)), indent=2) + "\n",
        encoding="utf-8",
    )


if __name__ == "__main__":
    main()
