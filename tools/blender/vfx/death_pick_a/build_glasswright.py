"""The Glasswrights (ithar) Pick A death flipbook builder: death_glasswright_shatter.

Cathedral stained-crystal and blown-glass hull shatter under Cycles AgX:
- Varied 3D faceted crystal/prism plates, curved blown-glass shell shards, slender splinters,
  and 180+ glittering prism dust chips exploding asymmetrically outward from a pearl-cyan
  fracture core.
- True refractive jewel-toned glass (Principled BSDF Transmission + Volume Absorption in deep
  sapphire, teal, molten gold, and warm amber) plus subtle Fresnel/Normal dispersion sheen and
  positioned colored key/rim/backlit area lights so every facet has dark-to-bright contrast and
  crisp diamond glints (ZERO solid clipped white cutouts).
- Swirling translucent pearl-teal crystalline mist veil in f00..f10 dispersing cleanly by f15.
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


def _make_stained_crystal_material(
    name: str,
    *,
    base_rgb: tuple[float, float, float],
    absorb_rgb: tuple[float, float, float],
    absorb_density: float = 3.2,
    ior: float = 1.54,
    roughness: float = 0.032,
    edge_emit_base: float = 0.45,
):
    """True refractive jewel-toned stained glass: Principled BSDF + Volume Absorption + Fresnel dispersion rim.

    Uses zero flat emission on facing surfaces so shard interiors stay rich dark translucent jewel glass
    while beveled edges and grazing angles catch crisp iridescent diamond highlights.
    """
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()

    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")

    bsdf.inputs["Base Color"].default_value = (base_rgb[0], base_rgb[1], base_rgb[2], 1.0)
    bsdf.inputs["Metallic"].default_value = 0.0
    bsdf.inputs["Roughness"].default_value = float(roughness)
    bsdf.inputs["IOR"].default_value = float(ior)
    bsdf.inputs["Transmission Weight"].default_value = 0.90
    bsdf.inputs["Specular IOR Level"].default_value = 0.85
    bsdf.inputs["Coat Weight"].default_value = 1.0
    bsdf.inputs["Coat Roughness"].default_value = 0.015
    bsdf.inputs["Coat IOR"].default_value = 1.65

    # Angle-dependent spectral prism iridescence via Normal dot Incoming + Fresnel.
    geo = nt.nodes.new("ShaderNodeNewGeometry")
    lw = nt.nodes.new("ShaderNodeLayerWeight")
    lw.inputs["Blend"].default_value = 0.26

    dot = nt.nodes.new("ShaderNodeVectorMath")
    dot.operation = "DOT_PRODUCT"
    nt.links.new(geo.outputs["Normal"], dot.inputs[0])
    nt.links.new(geo.outputs["Incoming"], dot.inputs[1])

    abs_dot = nt.nodes.new("ShaderNodeMath")
    abs_dot.operation = "ABSOLUTE"
    nt.links.new(dot.outputs["Value"], abs_dot.inputs[0])

    disp_ramp = nt.nodes.new("ShaderNodeValToRGB")
    els = disp_ramp.color_ramp.elements
    els[0].position = 0.0
    els[0].color = (0.42, 0.22, 1.0, 1.0)   # cathedral violet grazing edge
    els[1].position = 0.88
    els[1].color = (1.0, 0.82, 0.30, 1.0)   # molten gold glint
    e1 = els.new(0.32)
    e1.color = (0.06, 0.48, 1.0, 1.0)       # deep sapphire dispersion
    e2 = els.new(0.62)
    e2.color = (0.16, 0.86, 0.92, 1.0)      # pearl-cyan cathedral shimmer
    nt.links.new(abs_dot.outputs["Value"], disp_ramp.inputs["Fac"])

    if "Coat Tint" in bsdf.inputs:
        nt.links.new(disp_ramp.outputs["Color"], bsdf.inputs["Coat Tint"])
    if "Specular Tint" in bsdf.inputs:
        nt.links.new(disp_ramp.outputs["Color"], bsdf.inputs["Specular Tint"])

    # Razor-thin facet-edge / Fresnel-cubed rim glint only (facing centers stay strictly 0 emission!).
    fres_pow = nt.nodes.new("ShaderNodeMath")
    fres_pow.operation = "POWER"
    fres_pow.inputs[1].default_value = 3.2
    nt.links.new(lw.outputs["Fresnel"], fres_pow.inputs[0])

    pt_map = nt.nodes.new("ShaderNodeMapRange")
    pt_map.clamp = True
    pt_map.inputs["From Min"].default_value = 0.515
    pt_map.inputs["From Max"].default_value = 0.64
    pt_map.inputs["To Min"].default_value = 0.0
    pt_map.inputs["To Max"].default_value = 1.0
    nt.links.new(geo.outputs["Pointiness"], pt_map.inputs["Value"])

    rim_mask = nt.nodes.new("ShaderNodeMath")
    rim_mask.operation = "MAXIMUM"
    nt.links.new(fres_pow.outputs["Value"], rim_mask.inputs[0])
    nt.links.new(pt_map.outputs["Result"], rim_mask.inputs[1])

    em_gain = nt.nodes.new("ShaderNodeValue")
    em_gain.name = "CrystalRimGlint"
    em_gain.outputs[0].default_value = float(edge_emit_base)

    em_str = nt.nodes.new("ShaderNodeMath")
    em_str.operation = "MULTIPLY"
    nt.links.new(rim_mask.outputs["Value"], em_str.inputs[0])
    nt.links.new(em_gain.outputs[0], em_str.inputs[1])

    nt.links.new(disp_ramp.outputs["Color"], bsdf.inputs["Emission Color"])
    nt.links.new(em_str.outputs["Value"], bsdf.inputs["Emission Strength"])

    # Deep jewel-toned internal glass Volume Absorption.
    vol_abs = nt.nodes.new("ShaderNodeVolumeAbsorption")
    vol_abs.inputs["Color"].default_value = (absorb_rgb[0], absorb_rgb[1], absorb_rgb[2], 1.0)
    vol_abs.inputs["Density"].default_value = float(absorb_density)

    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])
    nt.links.new(vol_abs.outputs["Volume"], out.inputs["Volume"])
    return mat, em_gain


def _build_curved_blown_glass_shell(
    name: str,
    rng: random.Random,
    length: float,
    width: float,
    thickness: float,
):
    """Curved faceted blown-glass hull shell fragment with jagged perimeter and beveled prism rim."""
    bm = bmesh.new()
    nu = 5
    nv = 4
    curve_r = rng.uniform(0.55, 1.15)
    top_grid = []
    bot_grid = []

    for iu in range(nu):
        u = (iu / (nu - 1)) - 0.5  # -0.5..+0.5
        row_t = []
        row_b = []
        # Taper ends asymmetrically so silhouette reads as a jagged shattered glass plate, never a rectangle.
        end_taper = 1.0 - 0.62 * (2.0 * u) ** 2 + rng.uniform(-0.14, 0.14)
        for iv in range(nv):
            v = (iv / (nv - 1)) - 0.5
            is_edge = iu in (0, nu - 1) or iv in (0, nv - 1)
            jag = rng.uniform(-0.18, 0.18) if is_edge else rng.uniform(-0.04, 0.04)
            x = u * length * (1.0 + jag)
            y = v * width * max(0.28, end_taper) * (1.0 + jag)
            arch_z = -0.5 * ((x * x + y * y) / max(0.25, curve_r))
            local_t = thickness * (0.55 if is_edge else 1.0) * rng.uniform(0.82, 1.18)
            row_t.append(bm.verts.new((x, y, arch_z + local_t * 0.5)))
            row_b.append(bm.verts.new((x, y, arch_z - local_t * 0.5)))
        top_grid.append(row_t)
        bot_grid.append(row_b)

    for iu in range(nu - 1):
        for iv in range(nv - 1):
            bm.faces.new((top_grid[iu][iv], top_grid[iu + 1][iv], top_grid[iu + 1][iv + 1], top_grid[iu][iv + 1]))
            bm.faces.new((bot_grid[iu][iv], bot_grid[iu][iv + 1], bot_grid[iu + 1][iv + 1], bot_grid[iu + 1][iv]))

    # Stitch jagged rim edges around perimeter.
    for iu in range(nu - 1):
        bm.faces.new((top_grid[iu][0], bot_grid[iu][0], bot_grid[iu + 1][0], top_grid[iu + 1][0]))
        bm.faces.new((top_grid[iu + 1][-1], bot_grid[iu + 1][-1], bot_grid[iu][-1], top_grid[iu][-1]))
    for iv in range(nv - 1):
        bm.faces.new((top_grid[0][iv + 1], bot_grid[0][iv + 1], bot_grid[0][iv], top_grid[0][iv]))
        bm.faces.new((top_grid[-1][iv], bot_grid[-1][iv], bot_grid[-1][iv + 1], top_grid[-1][iv + 1]))

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bmesh.ops.bevel(
        bm,
        geom=list(bm.edges),
        offset=max(0.003, thickness * 0.14),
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


def _build_crystal_mist_volume():
    """Swirling translucent pearl-teal crystalline mist veil in f00..f10 dispersing cleanly by f15."""
    bpy.ops.mesh.primitive_cube_add(size=3.8, location=(0.0, 0.0, -0.05))
    vol_ob = bpy.context.object
    vol_ob.name = "glasswright_crystal_mist"

    mat = bpy.data.materials.new("glasswright_mist_mat")
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()

    out = nt.nodes.new("ShaderNodeOutputMaterial")
    vol = nt.nodes.new("ShaderNodeVolumePrincipled")
    geo = nt.nodes.new("ShaderNodeNewGeometry")

    w_node = nt.nodes.new("ShaderNodeValue")
    w_node.outputs[0].default_value = 0.0
    rad_node = nt.nodes.new("ShaderNodeValue")
    rad_node.outputs[0].default_value = 0.95
    den_node = nt.nodes.new("ShaderNodeValue")
    den_node.outputs[0].default_value = 2.6
    core_em_node = nt.nodes.new("ShaderNodeValue")
    core_em_node.outputs[0].default_value = 4.5
    core_rad_node = nt.nodes.new("ShaderNodeValue")
    core_rad_node.outputs[0].default_value = 0.38

    # Asymmetric offset + 4D curl warp so mist swirls organically rather than forming a flat round puff.
    off_vec = nt.nodes.new("ShaderNodeVectorMath")
    off_vec.operation = "ADD"
    off_vec.inputs[1].default_value = (-0.08, 0.06, 0.0)
    nt.links.new(geo.outputs["Position"], off_vec.inputs[0])

    vlen = nt.nodes.new("ShaderNodeVectorMath")
    vlen.operation = "LENGTH"
    nt.links.new(off_vec.outputs["Vector"], vlen.inputs[0])

    nz_warp = nt.nodes.new("ShaderNodeTexNoise")
    nz_warp.noise_dimensions = "4D"
    nz_warp.inputs["Scale"].default_value = 2.1
    nz_warp.inputs["Detail"].default_value = 5.0
    nz_warp.inputs["Roughness"].default_value = 0.65
    nt.links.new(off_vec.outputs["Vector"], nz_warp.inputs["Vector"])
    nt.links.new(w_node.outputs[0], nz_warp.inputs["W"])

    warp_sc = nt.nodes.new("ShaderNodeVectorMath")
    warp_sc.operation = "SCALE"
    warp_sc.inputs["Scale"].default_value = 0.62
    nt.links.new(nz_warp.outputs["Color"], warp_sc.inputs[0])

    warped_p = nt.nodes.new("ShaderNodeVectorMath")
    warped_p.operation = "ADD"
    nt.links.new(off_vec.outputs["Vector"], warped_p.inputs[0])
    nt.links.new(warp_sc.outputs["Vector"], warped_p.inputs[1])

    nz_veil = nt.nodes.new("ShaderNodeTexNoise")
    nz_veil.noise_dimensions = "4D"
    nz_veil.inputs["Scale"].default_value = 3.2
    nz_veil.inputs["Detail"].default_value = 7.0
    nz_veil.inputs["Roughness"].default_value = 0.68
    nt.links.new(warped_p.outputs["Vector"], nz_veil.inputs["Vector"])
    nt.links.new(w_node.outputs[0], nz_veil.inputs["W"])

    r_norm = nt.nodes.new("ShaderNodeMath")
    r_norm.operation = "DIVIDE"
    nt.links.new(vlen.outputs["Value"], r_norm.inputs[0])
    nt.links.new(rad_node.outputs[0], r_norm.inputs[1])

    r_fall = nt.nodes.new("ShaderNodeMapRange")
    r_fall.interpolation_type = "SMOOTHSTEP"
    r_fall.clamp = True
    r_fall.inputs["From Min"].default_value = 0.08
    r_fall.inputs["From Max"].default_value = 1.0
    r_fall.inputs["To Min"].default_value = 1.0
    r_fall.inputs["To Max"].default_value = 0.0
    nt.links.new(r_norm.outputs["Value"], r_fall.inputs["Value"])

    wisps = nt.nodes.new("ShaderNodeMapRange")
    wisps.clamp = True
    wisps.inputs["From Min"].default_value = 0.42
    wisps.inputs["From Max"].default_value = 0.80
    wisps.inputs["To Min"].default_value = 0.0
    wisps.inputs["To Max"].default_value = 1.0
    nt.links.new(nz_veil.outputs["Fac"], wisps.inputs["Value"])

    veil_shape = nt.nodes.new("ShaderNodeMath")
    veil_shape.operation = "MULTIPLY"
    nt.links.new(r_fall.outputs["Result"], veil_shape.inputs[0])
    nt.links.new(wisps.outputs["Result"], veil_shape.inputs[1])

    feathered, edge_mask = common.add_spherical_edge_fade(nt, veil_shape.outputs["Value"], 1.32, 1.72)

    den_mul = nt.nodes.new("ShaderNodeMath")
    den_mul.operation = "MULTIPLY"
    nt.links.new(feathered, den_mul.inputs[0])
    nt.links.new(den_node.outputs[0], den_mul.inputs[1])
    nt.links.new(den_mul.outputs["Value"], vol.inputs["Density"])

    # Deep pearl-teal translucent mist color.
    vol.inputs["Color"].default_value = (0.14, 0.42, 0.48, 1.0)
    vol.inputs["Anisotropy"].default_value = 0.46

    # Pearl-cyan fracture core glow deep inside early shatter (f00..f05), fading cleanly.
    c_norm = nt.nodes.new("ShaderNodeMath")
    c_norm.operation = "DIVIDE"
    nt.links.new(vlen.outputs["Value"], c_norm.inputs[0])
    nt.links.new(core_rad_node.outputs[0], c_norm.inputs[1])

    c_fall = nt.nodes.new("ShaderNodeMapRange")
    c_fall.interpolation_type = "SMOOTHSTEP"
    c_fall.clamp = True
    c_fall.inputs["From Min"].default_value = 0.0
    c_fall.inputs["From Max"].default_value = 1.0
    c_fall.inputs["To Min"].default_value = 1.0
    c_fall.inputs["To Max"].default_value = 0.0
    nt.links.new(c_norm.outputs["Value"], c_fall.inputs["Value"])

    em_shape = nt.nodes.new("ShaderNodeMath")
    em_shape.operation = "MULTIPLY"
    nt.links.new(c_fall.outputs["Result"], em_shape.inputs[0])
    nt.links.new(wisps.outputs["Result"], em_shape.inputs[1])

    em_edge = nt.nodes.new("ShaderNodeMath")
    em_edge.operation = "MULTIPLY"
    nt.links.new(em_shape.outputs["Value"], em_edge.inputs[0])
    nt.links.new(edge_mask, em_edge.inputs[1])

    em_mul = nt.nodes.new("ShaderNodeMath")
    em_mul.operation = "MULTIPLY"
    nt.links.new(em_edge.outputs["Value"], em_mul.inputs[0])
    nt.links.new(core_em_node.outputs[0], em_mul.inputs[1])

    vol.inputs["Emission Color"].default_value = (0.48, 0.92, 0.98, 1.0)
    nt.links.new(em_mul.outputs["Value"], vol.inputs["Emission Strength"])

    nt.links.new(vol.outputs["Volume"], out.inputs["Volume"])
    vol_ob.data.materials.append(mat)
    return vol_ob, dict(w=w_node, rad=rad_node, den=den_node, core_em=core_em_node, core_rad=core_rad_node)


def _build_crystal_splinters(rng: random.Random):
    """64 varied 3D stained-crystal plates, curved blown-glass shells, and slender prism splinters."""
    # 4 rich jewel-toned stained glass shaders (sapphire, cathedral teal, molten gold, warm amber).
    jewel_specs = [
        ("gw_sapphire_mat", (0.014, 0.085, 0.34), (0.04, 0.22, 0.72), 3.6, 1.54, 0.030),
        ("gw_teal_mat", (0.024, 0.32, 0.32), (0.08, 0.56, 0.54), 3.2, 1.52, 0.032),
        ("gw_gold_mat", (0.68, 0.31, 0.032), (0.86, 0.44, 0.06), 3.0, 1.58, 0.034),
        ("gw_amber_mat", (0.50, 0.13, 0.020), (0.72, 0.20, 0.05), 3.4, 1.62, 0.035),
    ]
    materials = []
    em_gains = []
    for m_name, base_c, abs_c, abs_d, ior, rgh in jewel_specs:
        m, gain = _make_stained_crystal_material(
            m_name,
            base_rgb=base_c,
            absorb_rgb=abs_c,
            absorb_density=abs_d,
            ior=ior,
            roughness=rgh,
            edge_emit_base=0.45,
        )
        materials.append(m)
        em_gains.append(gain)

    # Asymmetric directional shatter clusters (dominant ENE hull fracture + oblique WSW/NW streams + loose spray).
    stream_angles = (0.48, 0.62, 2.24, 3.68, 3.92, 5.20)
    stream_weights = (1.18, 1.05, 0.88, 1.12, 0.94, 0.72)

    shards = []
    for i in range(82):
        tier = 0 if i < 22 else (1 if i < 56 else 2)
        if tier == 0:
            # Hero curved blown-glass hull shells and large stained-crystal plates.
            length = rng.uniform(0.44, 0.76)
            width = length * rng.uniform(0.46, 0.74)
            thick = width * rng.uniform(0.16, 0.30)
            if i % 2 == 0:
                me = _build_curved_blown_glass_shell(f"gw_shell_{i:02d}", rng, length, width, thick)
            else:
                me = common.build_faceted_shard_mesh(
                    f"gw_plate_{i:02d}", rng, length, width, thick, asym=0.44, bevel_width=0.008
                )
        elif tier == 1:
            # Sharp chiseled medium prism shards.
            length = rng.uniform(0.25, 0.48)
            width = length * rng.uniform(0.32, 0.56)
            thick = width * rng.uniform(0.28, 0.52)
            me = common.build_faceted_shard_mesh(
                f"gw_prism_{i:02d}", rng, length, width, thick, asym=0.46, bevel_width=0.006
            )
        else:
            # Slender razor glass splinters.
            length = rng.uniform(0.18, 0.38)
            width = length * rng.uniform(0.16, 0.30)
            thick = width * rng.uniform(0.38, 0.62)
            me = common.build_faceted_shard_mesh(
                f"gw_splinter_{i:02d}", rng, length, width, thick, asym=0.38, bevel_width=0.004
            )

        ob = bpy.data.objects.new(me.name, me)
        bpy.context.scene.collection.objects.link(ob)
        # Weight jewel distribution: balanced deep sapphire, cathedral teal, molten gold, and warm amber.
        pick_r = rng.random()
        mat_idx = 0 if pick_r < 0.36 else (1 if pick_r < 0.60 else (2 if pick_r < 0.84 else 3))
        ob.data.materials.append(materials[mat_idx])

        if i < 62:
            s_idx = i % len(stream_angles)
            ang = stream_angles[s_idx] + rng.gauss(0.0, 0.36)
            reach_bias = stream_weights[s_idx]
        else:
            ang = rng.uniform(0.0, math.tau)
            reach_bias = rng.uniform(0.68, 1.05)

        elev = rng.uniform(-0.34, 0.34)
        ray = Vector((math.cos(ang) * math.cos(elev), math.sin(ang) * math.cos(elev), math.sin(elev)))
        lat = Vector((-ray.y, ray.x, 0.0)).normalized()
        drift = rng.uniform(-0.14, 0.14)
        start_r = rng.uniform(0.03, 0.22) if tier == 0 else rng.uniform(0.06, 0.30)
        # Break the hollow donut! Keep ~30% of shards tumbling in the inner/mid fracture wake.
        if i % 3 == 0:
            base_end = rng.uniform(0.32, 0.78)
        else:
            base_end = rng.uniform(0.76, 1.32) if tier == 0 else rng.uniform(0.86, 1.46)
        end_r = min(1.48, base_end * reach_bias)
        rot0 = Vector((rng.uniform(0.0, math.tau), rng.uniform(0.0, math.tau), ang + rng.uniform(-0.6, 0.6)))
        spin = Vector((rng.uniform(-4.2, 4.2), rng.uniform(-4.2, 4.2), rng.uniform(-5.4, 5.4)))
        delay = rng.uniform(0.0, 0.10)
        shards.append((ob, ray, lat, drift, start_r, end_r, rot0, spin, delay))

    def pose(t: float):
        # Crisp bright bevel glint early, tapering smoothly to jewel-tinted specular gleam.
        rim_val = 0.28 + 1.15 * math.exp(-3.8 * t)
        for g in em_gains:
            g.outputs[0].default_value = rim_val
        for ob, ray, lat, drift, start_r, end_r, rot0, spin, delay in shards:
            u = max(0.0, min(1.0, (t - delay * 0.5) / max(0.2, 1.0 - delay * 0.5)))
            drag = (1.0 - math.exp(-2.3 * u)) / (1.0 - math.exp(-2.3))
            rr = start_r + (end_r - start_r) * drag
            pos = ray * rr + lat * (drift * drag * drag)
            sc_k = (0.78 + 0.26 * math.sin(min(1.0, t * 1.6) * math.pi * 0.5)) * (1.0 - 0.18 * (u ** 2.0))
            ob.location = pos
            ob.rotation_euler = tuple(rot0 + spin * u)
            ob.scale = (max(0.25, sc_k), max(0.25, sc_k), max(0.25, sc_k))

    return [s[0] for s in shards], materials, pose


def _build_prismatic_refraction_glints(rng: random.Random):
    """14 slender asymmetric jewel-colored caustic light streaks piercing out of the early fracture core."""
    palette = (
        (0.18, 0.82, 1.0),
        (0.12, 0.52, 0.96),
        (1.0, 0.74, 0.22),
        (0.24, 0.92, 0.80),
        (0.62, 0.34, 0.98),
    )
    rays = []
    # Biased toward the asymmetric shatter corridors (not a uniform asterisk!).
    corridors = (0.48, 0.64, 2.24, 3.68, 3.92, 5.20)
    for i in range(14):
        bm = bmesh.new()
        length = rng.uniform(0.45, 0.95)
        half_w = rng.uniform(0.016, 0.036)
        half_h = half_w * 0.5
        v_root = bm.verts.new((0.0, 0.0, 0.0))
        v_tip = bm.verts.new((length, 0.0, 0.0))
        px = length * 0.26
        v_top = bm.verts.new((px, half_w, 0.0))
        v_bot = bm.verts.new((px, -half_w, 0.0))
        v_up = bm.verts.new((px, 0.0, half_h))
        v_dn = bm.verts.new((px, 0.0, -half_h))
        for a, b in ((v_top, v_up), (v_up, v_bot), (v_bot, v_dn), (v_dn, v_top)):
            bm.faces.new((v_root, a, b))
            bm.faces.new((v_tip, b, a))
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        me = bpy.data.meshes.new(f"gw_caustic_ray_{i:02d}")
        bm.to_mesh(me)
        bm.free()
        for poly in me.polygons:
            poly.use_smooth = False

        ob = bpy.data.objects.new(f"gw_caustic_ray_{i:02d}", me)
        bpy.context.scene.collection.objects.link(ob)
        col = palette[i % len(palette)]
        mat, _, gain_sock, op_sock = common.make_emissive_spark_material(
            f"gw_caustic_mat_{i:02d}", col, strength=6.5
        )
        ob.data.materials.append(mat)
        ang = corridors[i % len(corridors)] + rng.gauss(0.0, 0.28)
        pitch = rng.uniform(-0.22, 0.22)
        life = rng.uniform(0.24, 0.46)
        delay = rng.uniform(0.0, 0.08)
        offset = rng.uniform(0.04, 0.16)
        rays.append((ob, gain_sock, op_sock, ang, pitch, life, delay, offset))

    def pose(t: float):
        for ob, gain_sock, op_sock, ang, pitch, life, delay, offset in rays:
            age = (t - delay) / life
            if age < 0.0 or age > 1.0:
                ob.hide_render = True
                continue
            ob.hide_render = False
            burst = math.sin(min(1.0, age * 3.2) * math.pi * 0.5)
            fade = (1.0 - age) ** 1.6
            dir_v = Vector((math.cos(ang), math.sin(ang), 0.0))
            ob.location = dir_v * (offset + 0.34 * (age ** 1.15))
            ob.rotation_euler = (0.0, pitch, ang)
            ob.scale = (0.45 + 0.72 * burst * (1.0 - 0.30 * age), 0.35 + 0.65 * fade, 0.35 + 0.65 * fade)
            gain_sock.default_value = 2.0 + 7.5 * fade
            op_sock.default_value = max(0.0, min(0.75, 0.72 * fade))

    return [r[0] for r in rays], pose


def _build_glittering_prism_dust(rng: random.Random):
    """200 glittering tiny 3D crystal prism chips spraying asymmetrically behind the shattering glass."""
    palette = (
        (0.26, 0.86, 1.0),
        (0.14, 0.56, 0.96),
        (1.0, 0.78, 0.26),
        (0.28, 0.94, 0.78),
        (0.95, 0.98, 1.0),
        (0.72, 0.42, 1.0),
    )
    mats = []
    for idx, col in enumerate(palette):
        mat, _, gain_sock, op_sock = common.make_emissive_spark_material(f"gw_dust_mat_{idx}", col, strength=7.0)
        mats.append((mat, gain_sock, op_sock))

    bm = bmesh.new()
    bmesh.ops.create_icosphere(bm, subdivisions=1, radius=1.0)
    for v in bm.verts:
        v.co.x *= 1.65
        v.co.y *= 0.72
        v.co.z *= 0.38
    base_me = bpy.data.meshes.new("gw_micro_chip_mesh_0")
    bm.to_mesh(base_me)
    bm.free()
    for poly in base_me.polygons:
        poly.use_smooth = False

    chip_meshes = [base_me]
    for idx in range(1, len(mats)):
        m_copy = base_me.copy()
        m_copy.name = f"gw_micro_chip_mesh_{idx}"
        chip_meshes.append(m_copy)
    for idx, me in enumerate(chip_meshes):
        me.materials.append(mats[idx][0])

    corridors = (0.48, 0.62, 2.24, 3.68, 3.92, 5.20)
    chips = []
    for i in range(200):
        ob = bpy.data.objects.new(f"gw_dust_{i:03d}", chip_meshes[i % len(chip_meshes)])
        bpy.context.scene.collection.objects.link(ob)
        if i < 145:
            ang = corridors[i % len(corridors)] + rng.gauss(0.0, 0.42)
        else:
            ang = rng.uniform(0.0, math.tau)
        elev = rng.uniform(-0.34, 0.34)
        ray = Vector((math.cos(ang) * math.cos(elev), math.sin(ang) * math.cos(elev), math.sin(elev)))
        start_r = rng.uniform(0.04, 0.30)
        end_r = rng.uniform(0.24, 0.82) if (i % 3 == 0) else rng.uniform(0.68, 1.48)
        rad = rng.uniform(0.014, 0.036)
        phase = rng.uniform(0.0, math.tau)
        spin = Vector((rng.uniform(-9.5, 9.5), rng.uniform(-9.5, 9.5), rng.uniform(-9.5, 9.5)))
        delay = rng.uniform(0.0, 0.14)
        chips.append((ob, ray, start_r, end_r, rad, phase, spin, delay))

    def pose(t: float):
        for _, gain_sock, op_sock in mats:
            gain_sock.default_value = 3.2 + 8.5 * ((1.0 - t) ** 0.75)
            op_sock.default_value = max(0.12, (1.0 - t) ** 0.55)
        for idx, (ob, ray, start_r, end_r, rad, phase, spin, delay) in enumerate(chips):
            u = max(0.0, min(1.0, (t - delay) / max(0.2, 1.0 - delay)))
            drag = (1.0 - math.exp(-2.15 * u)) / (1.0 - math.exp(-2.15))
            ob.location = ray * (start_r + (end_r - start_r) * drag)
            ob.rotation_euler = tuple(spin * (0.15 + u))
            # Sharp diamond-glint scintillation as chips tumble past studio rim lights.
            twinkle = abs(math.sin(phase + t * 22.0 + idx * 0.7))
            glint = 0.35 + 0.95 * (twinkle ** 2.0)
            s = rad * glint * (1.0 - 0.30 * u)
            ob.scale = (s, s, s)

    return [c[0] for c in chips], pose


def build_scene_for_inspection():
    sc = common.reset_scene(frame_end=16)
    common.setup_ortho_camera(sc)
    common.setup_world(sc, color=(0.012, 0.022, 0.042), strength=0.18)

    mist_ob, mist_ctrl = _build_crystal_mist_volume()
    shards, materials, pose_shards = _build_crystal_splinters(random.Random(SEED + 1))
    rays, pose_rays = _build_prismatic_refraction_glints(random.Random(SEED + 2))
    dust, pose_dust = _build_glittering_prism_dust(random.Random(SEED + 3))

    # Colored top-side rim/key lights + backlit stained-glass lights from beneath (all invisible to camera).
    l_gold_key = common.add_area_light(sc, "gw_gold_key", (-3.2, 2.4, 4.2), energy=950.0, size=2.4, color=(1.0, 0.78, 0.34))
    l_cyan_rim = common.add_area_light(sc, "gw_cyan_rim", (3.4, 1.4, 2.2), energy=1150.0, size=2.2, color=(0.12, 0.85, 1.0))
    l_violet_kick = common.add_area_light(sc, "gw_violet_kick", (2.2, -3.0, 2.6), energy=820.0, size=2.2, color=(0.62, 0.34, 1.0))
    # Cathedral stained-glass backlights shining upward through translucent sapphire/teal/gold panes.
    l_back_sapphire = common.add_area_light(
        sc, "gw_back_sapphire", (1.6, 1.2, -2.6), energy=1200.0, size=3.4, color=(0.14, 0.62, 1.0)
    )
    l_back_amber = common.add_area_light(
        sc, "gw_back_amber", (-1.8, -1.4, -2.6), energy=1050.0, size=3.2, color=(1.0, 0.68, 0.22)
    )
    l_core = common.add_point_light(sc, "gw_fracture_core", (-0.06, 0.04, -0.35), energy=540.0, radius=0.22, color=(0.52, 0.96, 1.0))

    lights = [l_gold_key, l_cyan_rim, l_violet_kick, l_back_sapphire, l_back_amber, l_core]
    for lo in lights:
        lo.visible_camera = False

    def pose_all(i: int):
        t = i / 15.0
        l_core.data.energy = max(40.0, 680.0 * math.exp(-3.4 * t))
        # Translucent pearl-teal crystalline mist blooms through f00..f06, then disperses smoothly by f13..f15.
        mist_fade = max(0.0, 1.0 - (t / 0.86)) ** 1.45 if t < 0.86 else 0.0
        mist_ctrl["rad"].outputs[0].default_value = 0.68 + 0.94 * (1.0 - (1.0 - t) ** 1.8)
        mist_ctrl["den"].outputs[0].default_value = 3.6 * mist_fade
        mist_ctrl["core_em"].outputs[0].default_value = 5.4 * math.exp(-4.5 * t)
        mist_ctrl["core_rad"].outputs[0].default_value = 0.28 + 0.24 * math.sin(min(1.0, t * 2.2) * math.pi * 0.5)
        mist_ctrl["w"].outputs[0].default_value = 1.1 + t * 3.8
        mist_ob.hide_render = mist_fade <= 0.015

        pose_shards(t)
        pose_rays(t)
        pose_dust(t)

    return dict(
        scene=sc,
        shards=shards,
        rays=rays,
        dust=dust,
        materials=materials,
        volume_objects=[mist_ob],
        lights=lights,
        pose=pose_all,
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
        sc,
        tile,
        cpu=cpu,
        samples=samples,
        denoise=spec["use_denoising"],
        max_bounces=10,
        glossy_bounces=6,
        transmission_bounces=10,
        transparent_max_bounces=20,
        volume_bounces=2,
        volume_step_rate=0.25,
        seed=SEED,
    )
    # Keep glass silhouettes opaque in alpha so dark jewel refractive panes stay solid against dark space.
    sc.cycles.film_transparent_glass = False

    indices = frame_indices if frame_indices is not None else list(range(16))
    rt0 = time.monotonic()
    for i in indices:
        sc.frame_set(i + 1)
        ctx["pose"](i)
        sc.render.filepath = str(folder / f"lit_{i:02d}.png")
        bpy.ops.render.render(write_still=True)
        common.render_mesh_aux_passes(
            sc,
            folder,
            i,
            spec["channels"],
            solid_objects=ctx["shards"],
            volume_objects=ctx["volume_objects"] + ctx["rays"] + ctx["dust"],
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
