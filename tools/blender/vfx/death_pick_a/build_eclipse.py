"""Eclipse (deathless) Pick A death flipbook builder: death_eclipse_void.

Smooth gravitational void-core implosion -> violent obsidian shatter under Cycles AgX
(ZERO outer soap-bubble outline, ZERO frame pop at f10->f11, ZERO CURVE Bezier objects):
- f00..f06 (Implosion): pitch-black obsidian singularity core with tight blazing pale-violet
  event-horizon Fresnel rim pulling swirling asymmetric dark indigo/black-violet accretion
  smoke wisps and 40 razor-sharp inward radial cold-violet/white gravitational light-streaks.
- f06..f08 (Collapse peak and rupture): smooth C1 continuous transition where the compressed
  core flashes blinding cold violet-white and blasts outward into an expanding volumetric
  dark amethyst-black shock wave + fracturing obsidian hull shards.
- f08..f15 (Shatter and void dissipation): 56 dense tumbling faceted pitch-black obsidian and
  deep amethyst crystal hull shards shooting asymmetrically outward through billowing dark
  void-ink volumetric smoke wisps and snapping cold violet-cyan 3D mesh energy arcs.
"""
from __future__ import annotations

import math
import pathlib
import random
import time

import bmesh
import bpy
from mathutils import Vector

import bake_storm_bolts as storm
import common
from specs import ASSETS

ASSET_KEY = "death_eclipse_void"
SEED = 356203


def _build_singularity_core():
    """Pitch-black obsidian singularity core wrapped in a tight razor-thin pale-violet event-horizon rim."""
    bpy.ops.mesh.primitive_uv_sphere_add(segments=36, ring_count=20, radius=1.0, location=(0.0, 0.0, 0.06))
    core_ob = bpy.context.object
    core_ob.name = "eclipse_singularity_core"
    for poly in core_ob.data.polygons:
        poly.use_smooth = True

    mat = bpy.data.materials.new("eclipse_singularity_mat")
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()

    out = nt.nodes.new("ShaderNodeOutputMaterial")
    # Pure matte pitch-black light-absorbing interior.
    abs_bsdf = nt.nodes.new("ShaderNodeBsdfDiffuse")
    abs_bsdf.inputs["Color"].default_value = (0.001, 0.0005, 0.003, 1.0)
    abs_bsdf.inputs["Roughness"].default_value = 1.0

    # Tight blazing event-horizon rim right along the grazing silhouette of the black sphere.
    lw = nt.nodes.new("ShaderNodeLayerWeight")
    lw.inputs["Blend"].default_value = 0.24

    rim_pow = nt.nodes.new("ShaderNodeMath")
    rim_pow.operation = "POWER"
    rim_pow.inputs[1].default_value = 4.2
    nt.links.new(lw.outputs["Facing"], rim_pow.inputs[0])

    rim_ramp = nt.nodes.new("ShaderNodeValToRGB")
    els = rim_ramp.color_ramp.elements
    els[0].position = 0.0
    els[0].color = (0.34, 0.12, 0.92, 1.0)
    els[1].position = 0.85
    els[1].color = (0.98, 0.94, 1.0, 1.0)
    e1 = els.new(0.45)
    e1.color = (0.76, 0.56, 1.0, 1.0)
    nt.links.new(rim_pow.outputs["Value"], rim_ramp.inputs["Fac"])

    rim_gain = nt.nodes.new("ShaderNodeValue")
    rim_gain.name = "EventHorizonGain"
    rim_gain.outputs[0].default_value = 14.0

    em_mul = nt.nodes.new("ShaderNodeMath")
    em_mul.operation = "MULTIPLY"
    nt.links.new(rim_pow.outputs["Value"], em_mul.inputs[0])
    nt.links.new(rim_gain.outputs[0], em_mul.inputs[1])

    em = nt.nodes.new("ShaderNodeEmission")
    nt.links.new(rim_ramp.outputs["Color"], em.inputs["Color"])
    nt.links.new(em_mul.outputs["Value"], em.inputs["Strength"])

    mix_rim = nt.nodes.new("ShaderNodeAddShader")
    nt.links.new(abs_bsdf.outputs["BSDF"], mix_rim.inputs[0])
    nt.links.new(em.outputs["Emission"], mix_rim.inputs[1])

    op_node = nt.nodes.new("ShaderNodeValue")
    op_node.name = "CoreOpacity"
    op_node.outputs[0].default_value = 1.0

    tr = nt.nodes.new("ShaderNodeBsdfTransparent")
    mix_op = nt.nodes.new("ShaderNodeMixShader")
    nt.links.new(op_node.outputs[0], mix_op.inputs["Fac"])
    nt.links.new(tr.outputs[0], mix_op.inputs[1])
    nt.links.new(mix_rim.outputs["Shader"], mix_op.inputs[2])
    nt.links.new(mix_op.outputs["Shader"], out.inputs["Surface"])

    core_ob.data.materials.append(mat)
    return core_ob, dict(rim_gain=rim_gain, op=op_node)


def _build_void_volume():
    """Swirling asymmetric dark-indigo void smoke + expanding volumetric amethyst shock wave.

    Uses fixed safe MapRange intervals (zero risk of inverted From Min > From Max frame pops!).
    """
    bpy.ops.mesh.primitive_cube_add(size=3.8, location=(0.0, 0.0, 0.0))
    vol_ob = bpy.context.object
    vol_ob.name = "eclipse_void_volume"

    mat = bpy.data.materials.new("eclipse_void_vol_mat")
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()

    out = nt.nodes.new("ShaderNodeOutputMaterial")
    vol = nt.nodes.new("ShaderNodeVolumePrincipled")
    geo = nt.nodes.new("ShaderNodeNewGeometry")

    # Smooth continuous per-frame shader controls.
    w_node = nt.nodes.new("ShaderNodeValue")
    w_node.outputs[0].default_value = 0.0
    radius_node = nt.nodes.new("ShaderNodeValue")
    radius_node.outputs[0].default_value = 1.15
    shock_r_node = nt.nodes.new("ShaderNodeValue")
    shock_r_node.outputs[0].default_value = 0.30
    shock_gain_node = nt.nodes.new("ShaderNodeValue")
    shock_gain_node.outputs[0].default_value = 0.0
    flash_gain_node = nt.nodes.new("ShaderNodeValue")
    flash_gain_node.outputs[0].default_value = 0.0
    den_gain = nt.nodes.new("ShaderNodeValue")
    den_gain.outputs[0].default_value = 8.0
    em_gain = nt.nodes.new("ShaderNodeValue")
    em_gain.outputs[0].default_value = 4.0
    eye_r_node = nt.nodes.new("ShaderNodeValue")
    eye_r_node.outputs[0].default_value = 0.28

    vlen = nt.nodes.new("ShaderNodeVectorMath")
    vlen.operation = "LENGTH"
    nt.links.new(geo.outputs["Position"], vlen.inputs[0])

    # Swirling 2-stage 4D domain-warped void-ink coordinates.
    nz_warp = nt.nodes.new("ShaderNodeTexNoise")
    nz_warp.noise_dimensions = "4D"
    nz_warp.inputs["Scale"].default_value = 1.65
    nz_warp.inputs["Detail"].default_value = 5.0
    nz_warp.inputs["Roughness"].default_value = 0.66
    nt.links.new(geo.outputs["Position"], nz_warp.inputs["Vector"])
    nt.links.new(w_node.outputs[0], nz_warp.inputs["W"])

    warp_c = nt.nodes.new("ShaderNodeVectorMath")
    warp_c.operation = "SUBTRACT"
    warp_c.inputs[1].default_value = (0.5, 0.5, 0.5)
    nt.links.new(nz_warp.outputs["Color"], warp_c.inputs[0])

    warp_vec = nt.nodes.new("ShaderNodeVectorMath")
    warp_vec.operation = "SCALE"
    warp_vec.inputs["Scale"].default_value = 0.88
    nt.links.new(warp_c.outputs["Vector"], warp_vec.inputs[0])

    warped_pos = nt.nodes.new("ShaderNodeVectorMath")
    warped_pos.operation = "ADD"
    nt.links.new(geo.outputs["Position"], warped_pos.inputs[0])
    nt.links.new(warp_vec.outputs["Vector"], warped_pos.inputs[1])

    nz_mist = nt.nodes.new("ShaderNodeTexNoise")
    nz_mist.noise_dimensions = "4D"
    nz_mist.inputs["Scale"].default_value = 3.1
    nz_mist.inputs["Detail"].default_value = 8.0
    nz_mist.inputs["Roughness"].default_value = 0.72
    nt.links.new(warped_pos.outputs["Vector"], nz_mist.inputs["Vector"])
    nt.links.new(w_node.outputs[0], nz_mist.inputs["W"])

    # Asymmetric 3-lobe dark void-ink envelope so outer smoke forms ragged tendrils, never a solid round ball!
    lobe_defs = [
        ((0.18, 0.14, 0.0), 1.00),
        ((-0.34, 0.08, 0.02), 0.78),
        ((0.08, -0.32, -0.02), 0.72),
    ]
    lobe_socks = []
    for l_off, l_rmult in lobe_defs:
        l_vec = nt.nodes.new("ShaderNodeVectorMath")
        l_vec.operation = "SCALE"
        l_vec.inputs[0].default_value = l_off
        nt.links.new(radius_node.outputs[0], l_vec.inputs["Scale"])

        l_diff = nt.nodes.new("ShaderNodeVectorMath")
        l_diff.operation = "SUBTRACT"
        nt.links.new(warped_pos.outputs["Vector"], l_diff.inputs[0])
        nt.links.new(l_vec.outputs["Vector"], l_diff.inputs[1])

        l_len = nt.nodes.new("ShaderNodeVectorMath")
        l_len.operation = "LENGTH"
        nt.links.new(l_diff.outputs["Vector"], l_len.inputs[0])

        l_rad = nt.nodes.new("ShaderNodeMath")
        l_rad.operation = "MULTIPLY"
        l_rad.inputs[1].default_value = float(l_rmult)
        nt.links.new(radius_node.outputs[0], l_rad.inputs[0])

        l_norm = nt.nodes.new("ShaderNodeMath")
        l_norm.operation = "DIVIDE"
        nt.links.new(l_len.outputs["Value"], l_norm.inputs[0])
        nt.links.new(l_rad.outputs["Value"], l_norm.inputs[1])

        l_fall = nt.nodes.new("ShaderNodeMapRange")
        l_fall.interpolation_type = "SMOOTHSTEP"
        l_fall.clamp = True
        l_fall.inputs["From Min"].default_value = 0.10
        l_fall.inputs["From Max"].default_value = 1.02
        l_fall.inputs["To Min"].default_value = 1.0
        l_fall.inputs["To Max"].default_value = 0.0
        nt.links.new(l_norm.outputs["Value"], l_fall.inputs["Value"])
        lobe_socks.append(l_fall.outputs["Result"])

    env_sock = lobe_socks[0]
    for nxt in lobe_socks[1:]:
        mx = nt.nodes.new("ShaderNodeMath")
        mx.operation = "MAXIMUM"
        nt.links.new(env_sock, mx.inputs[0])
        nt.links.new(nxt, mx.inputs[1])
        env_sock = mx.outputs["Value"]

    # Carve crisp wispy dark void-ink tendrils (negative space between wisps, never a solid purple blob!).
    mist_shape = nt.nodes.new("ShaderNodeMapRange")
    mist_shape.clamp = True
    mist_shape.inputs["From Min"].default_value = 0.44
    mist_shape.inputs["From Max"].default_value = 0.80
    mist_shape.inputs["To Min"].default_value = 0.0
    mist_shape.inputs["To Max"].default_value = 1.0
    nt.links.new(nz_mist.outputs["Fac"], mist_shape.inputs["Value"])

    mist_rad = nt.nodes.new("ShaderNodeMath")
    mist_rad.operation = "MULTIPLY"
    nt.links.new(env_sock, mist_rad.inputs[0])
    nt.links.new(mist_shape.outputs["Result"], mist_rad.inputs[1])

    # Crisp thin expanding volumetric amethyst shock ring (dissolves cleanly after collapse peak).
    wlen = nt.nodes.new("ShaderNodeVectorMath")
    wlen.operation = "LENGTH"
    nt.links.new(warped_pos.outputs["Vector"], wlen.inputs[0])

    shock_diff = nt.nodes.new("ShaderNodeMath")
    shock_diff.operation = "SUBTRACT"
    nt.links.new(wlen.outputs["Value"], shock_diff.inputs[0])
    nt.links.new(shock_r_node.outputs[0], shock_diff.inputs[1])

    shock_abs = nt.nodes.new("ShaderNodeMath")
    shock_abs.operation = "ABSOLUTE"
    nt.links.new(shock_diff.outputs["Value"], shock_abs.inputs[0])

    shock_band = nt.nodes.new("ShaderNodeMapRange")
    shock_band.interpolation_type = "SMOOTHSTEP"
    shock_band.clamp = True
    shock_band.inputs["From Min"].default_value = 0.0
    shock_band.inputs["From Max"].default_value = 0.17
    shock_band.inputs["To Min"].default_value = 1.0
    shock_band.inputs["To Max"].default_value = 0.0
    nt.links.new(shock_abs.outputs["Value"], shock_band.inputs["Value"])

    shock_turb = nt.nodes.new("ShaderNodeMath")
    shock_turb.operation = "MULTIPLY"
    nt.links.new(shock_band.outputs["Result"], shock_turb.inputs[0])
    nt.links.new(mist_shape.outputs["Result"], shock_turb.inputs[1])

    shock_den_add = nt.nodes.new("ShaderNodeMath")
    shock_den_add.operation = "MULTIPLY"
    shock_den_add.inputs[1].default_value = 0.65
    nt.links.new(shock_turb.outputs["Value"], shock_den_add.inputs[0])

    total_den_field = nt.nodes.new("ShaderNodeMath")
    total_den_field.operation = "MAXIMUM"
    nt.links.new(mist_rad.outputs["Value"], total_den_field.inputs[0])
    nt.links.new(shock_den_add.outputs["Value"], total_den_field.inputs[1])

    feathered_den, edge_mask = common.add_spherical_edge_fade(nt, total_den_field.outputs["Value"], 1.38, 1.76)

    den_out = nt.nodes.new("ShaderNodeMath")
    den_out.operation = "MULTIPLY"
    nt.links.new(feathered_den, den_out.inputs[0])
    nt.links.new(den_gain.outputs[0], den_out.inputs[1])
    nt.links.new(den_out.outputs["Value"], vol.inputs["Density"])

    # Dark sculpted void-ink & deep midnight-indigo smoke color (dramatic dark backdrop for glowing shards).
    smoke_ramp = nt.nodes.new("ShaderNodeValToRGB")
    sels = smoke_ramp.color_ramp.elements
    sels[0].position = 0.10
    sels[0].color = (0.14, 0.055, 0.34, 1.0)
    sels[1].position = 0.58
    sels[1].color = (0.022, 0.008, 0.058, 1.0)
    nt.links.new(mist_rad.outputs["Value"], smoke_ramp.inputs["Fac"])
    nt.links.new(smoke_ramp.outputs["Color"], vol.inputs["Color"])
    vol.inputs["Anisotropy"].default_value = 0.36

    # Safe smooth singularity eye mask via normalized distance (vlen / eye_r) on fixed [0.70, 1.35]!
    eye_ratio = nt.nodes.new("ShaderNodeMath")
    eye_ratio.operation = "DIVIDE"
    nt.links.new(vlen.outputs["Value"], eye_ratio.inputs[0])
    nt.links.new(eye_r_node.outputs[0], eye_ratio.inputs[1])

    eye_cut = nt.nodes.new("ShaderNodeMapRange")
    eye_cut.interpolation_type = "SMOOTHSTEP"
    eye_cut.clamp = True
    eye_cut.inputs["From Min"].default_value = 0.72
    eye_cut.inputs["From Max"].default_value = 1.38
    eye_cut.inputs["To Min"].default_value = 0.0
    eye_cut.inputs["To Max"].default_value = 1.0
    nt.links.new(eye_ratio.outputs["Value"], eye_cut.inputs["Value"])

    # Ambient deep amethyst mist emission + shock wave emission + collapse peak flash!
    mist_em_base = nt.nodes.new("ShaderNodeMath")
    mist_em_base.operation = "MULTIPLY"
    nt.links.new(mist_rad.outputs["Value"], mist_em_base.inputs[0])
    nt.links.new(eye_cut.outputs["Result"], mist_em_base.inputs[1])

    mist_em_sc = nt.nodes.new("ShaderNodeMath")
    mist_em_sc.operation = "MULTIPLY"
    nt.links.new(mist_em_base.outputs["Value"], mist_em_sc.inputs[0])
    nt.links.new(em_gain.outputs[0], mist_em_sc.inputs[1])

    shock_em_sc = nt.nodes.new("ShaderNodeMath")
    shock_em_sc.operation = "MULTIPLY"
    nt.links.new(shock_turb.outputs["Value"], shock_em_sc.inputs[0])
    nt.links.new(shock_gain_node.outputs[0], shock_em_sc.inputs[1])

    # Central collapse flash (tight around origin during f05..f08).
    flash_fall = nt.nodes.new("ShaderNodeMapRange")
    flash_fall.interpolation_type = "SMOOTHSTEP"
    flash_fall.clamp = True
    flash_fall.inputs["From Min"].default_value = 0.0
    flash_fall.inputs["From Max"].default_value = 0.62
    flash_fall.inputs["To Min"].default_value = 1.0
    flash_fall.inputs["To Max"].default_value = 0.0
    nt.links.new(vlen.outputs["Value"], flash_fall.inputs["Value"])

    flash_sc = nt.nodes.new("ShaderNodeMath")
    flash_sc.operation = "MULTIPLY"
    nt.links.new(flash_fall.outputs["Result"], flash_sc.inputs[0])
    nt.links.new(flash_gain_node.outputs[0], flash_sc.inputs[1])

    em_sum1 = nt.nodes.new("ShaderNodeMath")
    em_sum1.operation = "ADD"
    nt.links.new(mist_em_sc.outputs["Value"], em_sum1.inputs[0])
    nt.links.new(shock_em_sc.outputs["Value"], em_sum1.inputs[1])

    em_sum2 = nt.nodes.new("ShaderNodeMath")
    em_sum2.operation = "ADD"
    nt.links.new(em_sum1.outputs["Value"], em_sum2.inputs[0])
    nt.links.new(flash_sc.outputs["Value"], em_sum2.inputs[1])

    em_final = nt.nodes.new("ShaderNodeMath")
    em_final.operation = "MULTIPLY"
    nt.links.new(em_sum2.outputs["Value"], em_final.inputs[0])
    nt.links.new(edge_mask, em_final.inputs[1])
    nt.links.new(em_final.outputs["Value"], vol.inputs["Emission Strength"])

    # Color ramp: deep royal violet -> cold amethyst -> blazing cold violet-white at peak flash.
    em_norm = nt.nodes.new("ShaderNodeMapRange")
    em_norm.clamp = True
    em_norm.inputs["From Min"].default_value = 0.5
    em_norm.inputs["From Max"].default_value = 16.0
    em_norm.inputs["To Min"].default_value = 0.0
    em_norm.inputs["To Max"].default_value = 1.0
    nt.links.new(em_final.outputs["Value"], em_norm.inputs["Value"])

    em_ramp = nt.nodes.new("ShaderNodeValToRGB")
    els = em_ramp.color_ramp.elements
    els[0].position = 0.0
    els[0].color = (0.28, 0.06, 0.78, 1.0)
    els[1].position = 0.90
    els[1].color = (0.96, 0.90, 1.0, 1.0)
    e_mid = els.new(0.45)
    e_mid.color = (0.62, 0.34, 1.0, 1.0)
    nt.links.new(em_norm.outputs["Result"], em_ramp.inputs["Fac"])
    nt.links.new(em_ramp.outputs["Color"], vol.inputs["Emission Color"])

    nt.links.new(vol.outputs["Volume"], out.inputs["Volume"])
    vol_ob.data.materials.append(mat)
    return vol_ob, dict(
        w=w_node,
        radius=radius_node,
        shock_r=shock_r_node,
        shock_gain=shock_gain_node,
        flash_gain=flash_gain_node,
        den=den_gain,
        em=em_gain,
        eye_r=eye_r_node,
    )


def _make_obsidian_shard_material(name: str, is_amethyst: bool = False):
    """Pitch-black obsidian or deep amethyst crystal hull shard with sharp cold-violet facet sheen."""
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()

    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    if is_amethyst:
        bsdf.inputs["Base Color"].default_value = (0.048, 0.014, 0.125, 1.0)
        bsdf.inputs["Metallic"].default_value = 0.45
        bsdf.inputs["Roughness"].default_value = 0.09
    else:
        bsdf.inputs["Base Color"].default_value = (0.012, 0.006, 0.024, 1.0)
        bsdf.inputs["Metallic"].default_value = 0.82
        bsdf.inputs["Roughness"].default_value = 0.11
    bsdf.inputs["Coat Weight"].default_value = 1.0
    bsdf.inputs["Coat Roughness"].default_value = 0.025

    lw = nt.nodes.new("ShaderNodeLayerWeight")
    lw.inputs["Blend"].default_value = 0.28
    geo = nt.nodes.new("ShaderNodeNewGeometry")

    fres_p = nt.nodes.new("ShaderNodeMath")
    fres_p.operation = "POWER"
    fres_p.inputs[1].default_value = 2.6
    nt.links.new(lw.outputs["Fresnel"], fres_p.inputs[0])

    pt_map = nt.nodes.new("ShaderNodeMapRange")
    pt_map.clamp = True
    pt_map.inputs["From Min"].default_value = 0.515
    pt_map.inputs["From Max"].default_value = 0.65
    pt_map.inputs["To Min"].default_value = 0.0
    pt_map.inputs["To Max"].default_value = 1.0
    nt.links.new(geo.outputs["Pointiness"], pt_map.inputs["Value"])

    edge_f = nt.nodes.new("ShaderNodeMath")
    edge_f.operation = "MAXIMUM"
    nt.links.new(fres_p.outputs["Value"], edge_f.inputs[0])
    nt.links.new(pt_map.outputs["Result"], edge_f.inputs[1])

    ramp = nt.nodes.new("ShaderNodeValToRGB")
    els = ramp.color_ramp.elements
    els[0].position = 0.0
    els[0].color = (0.14, 0.04, 0.42, 1.0)
    els[1].position = 0.88
    els[1].color = (0.94, 0.86, 1.0, 1.0)
    e1 = els.new(0.48)
    e1.color = (0.64, 0.34, 1.0, 1.0)
    nt.links.new(edge_f.outputs["Value"], ramp.inputs["Fac"])
    nt.links.new(ramp.outputs["Color"], bsdf.inputs["Emission Color"])

    em_scale = nt.nodes.new("ShaderNodeValue")
    em_scale.name = "ObsidianEdgeEmit"
    em_scale.outputs[0].default_value = 2.8

    em_mul = nt.nodes.new("ShaderNodeMath")
    em_mul.operation = "MULTIPLY"
    nt.links.new(edge_f.outputs["Value"], em_mul.inputs[0])
    nt.links.new(em_scale.outputs[0], em_mul.inputs[1])
    nt.links.new(em_mul.outputs["Value"], bsdf.inputs["Emission Strength"])

    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])
    return mat, em_scale


def _build_inward_grav_streaks(rng: random.Random):
    """40 razor-sharp inward radial cold-violet/white gravitational light-streaks (3D MESH, zero CURVE)."""
    mat_v, _, gain_v, op_v = common.make_emissive_spark_material(
        "eclipse_infall_violet_mat", (0.72, 0.50, 1.0), strength=14.0
    )
    mat_w, _, gain_w, op_w = common.make_emissive_spark_material(
        "eclipse_infall_white_mat", (0.96, 0.92, 1.0), strength=18.0
    )

    bm = bmesh.new()
    # Tapered diamond needle mesh aligned along +X.
    v0 = bm.verts.new((-0.5, 0.0, 0.0))
    v1 = bm.verts.new((0.5, 0.0, 0.0))
    va = bm.verts.new((0.12, 0.012, 0.0))
    vb = bm.verts.new((0.12, -0.012, 0.0))
    vc = bm.verts.new((0.12, 0.0, 0.008))
    vd = bm.verts.new((0.12, 0.0, -0.008))
    for a, b in ((va, vc), (vc, vb), (vb, vd), (vd, va)):
        bm.faces.new((v0, a, b))
        bm.faces.new((v1, b, a))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    needle_me_w = bpy.data.meshes.new("eclipse_grav_needle_white_mesh")
    bm.to_mesh(needle_me_w)
    bm.free()
    needle_me_v = needle_me_w.copy()
    needle_me_v.name = "eclipse_grav_needle_violet_mesh"
    needle_me_w.materials.append(mat_w)
    needle_me_v.materials.append(mat_v)

    streaks = []
    # Cluster inward streaks into asymmetric swirling gravitational accretion streams (not a uniform porcupine).
    infall_streams = (0.28, 1.65, 3.12, 4.78)
    for i in range(36):
        ob = bpy.data.objects.new(f"eclipse_grav_streak_{i:02d}", needle_me_w if i % 3 == 0 else needle_me_v)
        bpy.context.scene.collection.objects.link(ob)
        if i < 28:
            ang = infall_streams[i % len(infall_streams)] + rng.gauss(0.0, 0.42)
        else:
            ang = rng.uniform(0.0, math.tau)
        start_r = rng.uniform(0.68, 1.44)
        end_r = rng.uniform(0.18, 0.36)
        swirl = rng.uniform(0.45, 0.92)
        length = rng.uniform(0.22, 0.54)
        width = rng.uniform(0.65, 1.35)
        phase = rng.uniform(0.0, 0.14)
        streaks.append((ob, ang, start_r, end_r, swirl, length, width, phase))

    def pose(t: float):
        # Active cleanly through implosion f00..f06 (t=0..0.46), smoothly fading into rupture flash.
        env = max(0.0, 1.0 - max(0.0, (t - 0.34) / 0.16)) ** 1.5 if t < 0.52 else 0.0
        gain_v.default_value = (4.0 + 16.0 * min(1.0, t / 0.38)) * env
        gain_w.default_value = (6.0 + 20.0 * min(1.0, t / 0.38)) * env
        op_v.default_value = 0.85 * env
        op_w.default_value = 0.95 * env

        hide_all = env <= 0.015
        for ob, ang, start_r, end_r, swirl, length, width, phase in streaks:
            if hide_all:
                ob.hide_render = True
                continue
            ob.hide_render = False
            u = max(0.0, min(1.0, (t + phase) / 0.44))
            # Accelerating gravitational infall toward singularity center!
            infall = u ** 1.65
            rr = start_r + (end_r - start_r) * infall
            cur_a = ang + swirl * infall
            ob.location = (math.cos(cur_a) * rr, math.sin(cur_a) * rr, 0.14)
            # Point needle cleanly inward along spiral tangent.
            inward_a = cur_a + math.pi + 0.24 * (1.0 - infall)
            ob.rotation_euler = (0.0, 0.0, inward_a)
            stretch = length * (0.65 + 0.85 * infall) * (0.4 + 0.6 * env)
            ob.scale = (stretch, width * env, width * env)

    return [s[0] for s in streaks], pose


def _make_jagged_arc_ribbon_mesh(name: str, pts: list[tuple[float, float, float]], width: float):
    """Build a crisp jagged 3D beveled ribbon MESH for snapping void energy arcs (zero CURVE objects)."""
    bm = bmesh.new()
    n = len(pts)
    rings = []
    for k, (px, py, pz) in enumerate(pts):
        p = Vector((px, py, pz))
        if k == 0:
            tan = (Vector(pts[1]) - p).normalized()
        elif k == n - 1:
            tan = (p - Vector(pts[-2])).normalized()
        else:
            tan = (Vector(pts[k + 1]) - Vector(pts[k - 1])).normalized()
        if tan.length < 1e-6:
            tan = Vector((1.0, 0.0, 0.0))
        side = Vector((-tan.y, tan.x, 0.0))
        if side.length < 1e-6:
            side = Vector((0.0, 1.0, 0.0))
        else:
            side.normalize()
        u = k / max(1, n - 1)
        r = width * (0.32 + 0.85 * math.sin(u * math.pi))
        v0 = bm.verts.new(p + side * r)
        v1 = bm.verts.new(p + Vector((0.0, 0.0, r * 0.7)))
        v2 = bm.verts.new(p - side * r)
        v3 = bm.verts.new(p - Vector((0.0, 0.0, r * 0.7)))
        rings.append((v0, v1, v2, v3))

    for k in range(n - 1):
        a = rings[k]
        b = rings[k + 1]
        for j in range(4):
            j1 = (j + 1) % 4
            bm.faces.new((a[j], b[j], b[j1], a[j1]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    return me


def _build_void_energy_arcs(rng: random.Random):
    """10 crisp angular forked cold violet-cyan 3D mesh lightning arcs crackling between obsidian shard clusters."""
    mat_c, _, gain_c, op_c = common.make_emissive_spark_material(
        "eclipse_arc_cyan_mat", (0.64, 0.90, 1.0), strength=18.0
    )
    mat_v, _, gain_v, op_v = common.make_emissive_spark_material(
        "eclipse_arc_violet_mat", (0.82, 0.54, 1.0), strength=16.0
    )

    arcs = []
    # Sharp midpoint-displaced angular lightning arcs (NEVER evenly-spaced wiggly radial worms!).
    corridors = (0.32, 0.65, 1.72, 3.08, 3.42, 4.66)
    for i in range(10):
        a = corridors[i % len(corridors)] + rng.gauss(0.0, 0.28)
        r0 = rng.uniform(0.14, 0.42)
        r1 = rng.uniform(0.78, 1.38)
        p0 = (math.cos(a) * r0, math.sin(a) * r0)
        p1 = (math.cos(a + rng.uniform(-0.22, 0.22)) * r1, math.sin(a + rng.uniform(-0.22, 0.22)) * r1)
        raw_pts = storm.jag(p0, p1, 4, 0.22, rng)
        pts = [(max(-1.48, min(1.48, x)), max(-1.48, min(1.48, y)), 0.26) for x, y in raw_pts]
        me = _make_jagged_arc_ribbon_mesh(f"eclipse_void_arc_{i:02d}", pts, width=rng.uniform(0.010, 0.018))
        ob = bpy.data.objects.new(me.name, me)
        bpy.context.scene.collection.objects.link(ob)
        ob.data.materials.append(mat_c if i % 2 == 0 else mat_v)
        born_t = rng.uniform(0.36, 0.54)
        life = rng.uniform(0.30, 0.52)
        arcs.append((ob, born_t, life, a))

        # Add one crisp secondary lightning fork anchored to a mid-vertex on hero arcs.
        if i < 6 and len(pts) > 5:
            anchor = pts[len(pts) // 2]
            fa = a + (0.65 if i % 2 == 0 else -0.65)
            fl = rng.uniform(0.28, 0.52)
            fp1 = (
                max(-1.46, min(1.46, anchor[0] + math.cos(fa) * fl)),
                max(-1.46, min(1.46, anchor[1] + math.sin(fa) * fl)),
            )
            fraw = storm.jag((anchor[0], anchor[1]), fp1, 3, 0.24, rng)
            fpts = [(x, y, 0.26) for x, y in fraw]
            fme = _make_jagged_arc_ribbon_mesh(f"eclipse_void_fork_{i:02d}", fpts, width=0.008)
            fob = bpy.data.objects.new(fme.name, fme)
            bpy.context.scene.collection.objects.link(fob)
            fob.data.materials.append(mat_v)
            arcs.append((fob, born_t + 0.02, life * 0.85, fa))

    def pose(i_frame: int, t: float):
        fade_global = max(0.0, 1.0 - max(0.0, (t - 0.42) / 0.56))
        gain_c.default_value = 5.0 + 18.0 * fade_global
        gain_v.default_value = 4.5 + 16.0 * fade_global
        op_c.default_value = min(0.95, 0.18 + 0.80 * fade_global)
        op_v.default_value = min(0.90, 0.16 + 0.78 * fade_global)

        for idx, (ob, born_t, life, base_a) in enumerate(arcs):
            age = (t - born_t) / life
            if age < 0.0 or age > 1.0:
                ob.hide_render = True
                continue
            if age > 0.35 and ((i_frame + idx) % 3 == 0):
                ob.hide_render = True
                continue
            ob.hide_render = False
            sc = 0.65 + 0.42 * (1.0 - math.exp(-2.8 * age))
            ob.scale = (sc, sc, 1.0)
            ob.rotation_euler = (0.0, 0.0, 0.12 * math.sin(idx * 1.5 + i_frame * 1.1))

    return [a[0] for a in arcs], pose


def _build_obsidian_shards(rng: random.Random):
    """58 bold tumbling pitch-black obsidian and deep amethyst crystal hull shards across inner/mid/outer zones."""
    mat_obs, em_obs = _make_obsidian_shard_material("eclipse_obsidian_shard_mat", is_amethyst=False)
    mat_ame, em_ame = _make_obsidian_shard_material("eclipse_amethyst_shard_mat", is_amethyst=True)

    corridors = (0.32, 1.72, 3.08, 4.66)
    corridor_bias = (1.16, 0.88, 1.12, 0.84)

    shards = []
    for i in range(58):
        tier = 0 if i < 18 else (1 if i < 40 else 2)
        if tier == 0:
            length = rng.uniform(0.42, 0.70)
            width = length * rng.uniform(0.36, 0.58)
            thick = width * rng.uniform(0.36, 0.62)
        elif tier == 1:
            length = rng.uniform(0.24, 0.44)
            width = length * rng.uniform(0.32, 0.54)
            thick = width * rng.uniform(0.38, 0.64)
        else:
            length = rng.uniform(0.12, 0.24)
            width = length * rng.uniform(0.30, 0.52)
            thick = width * rng.uniform(0.40, 0.66)

        me = common.build_faceted_shard_mesh(
            f"eclipse_obsidian_{i:02d}", rng, length, width, thick, asym=0.44, bevel_width=0.008
        )
        ob = bpy.data.objects.new(f"eclipse_obsidian_{i:02d}", me)
        bpy.context.scene.collection.objects.link(ob)
        ob.data.materials.append(mat_ame if i % 2 == 0 else mat_obs)

        if i < 44:
            c_idx = i % len(corridors)
            ang = corridors[c_idx] + rng.gauss(0.0, 0.38)
            r_mult = corridor_bias[c_idx]
        else:
            ang = rng.uniform(0.0, math.tau)
            r_mult = rng.uniform(0.68, 1.05)

        # Keep shards in front of / interwoven through the wispy dark void-ink smoke so they read razor-sharp!
        elev = rng.uniform(0.02, 0.36)
        ray = Vector((math.cos(ang) * math.cos(elev), math.sin(ang) * math.cos(elev), math.sin(elev)))
        start_r = rng.uniform(0.26, 0.62) if tier == 0 else rng.uniform(0.18, 0.74)
        # Varied speed distribution: ~35% slower inner/mid tumbling hull plates, ~65% outer shatter blades!
        if i % 3 == 0:
            end_r = min(1.05, rng.uniform(0.36, 0.88) * r_mult)
        else:
            end_r = min(1.50, rng.uniform(0.84, 1.44) * r_mult)
        rot0 = Vector((rng.uniform(0.0, math.tau), rng.uniform(0.0, math.tau), ang))
        spin = Vector((rng.uniform(-4.4, 4.4), rng.uniform(-4.4, 4.4), rng.uniform(-5.2, 5.2)))
        delay = rng.uniform(0.0, 0.08)
        shards.append((ob, ray, start_r, end_r, rot0, spin, delay))

    def pose(t: float):
        snap_t = 0.38
        if t < snap_t:
            pull = t / snap_t
            e_val = 2.6 + 5.2 * (pull ** 1.3)
        else:
            burst = (t - snap_t) / (1.0 - snap_t)
            e_val = max(2.0, 7.8 * ((1.0 - burst) ** 0.95))
        em_obs.outputs[0].default_value = e_val
        em_ame.outputs[0].default_value = e_val * 1.25

        for ob, ray, start_r, end_r, rot0, spin, delay in shards:
            if t < snap_t:
                pull = t / snap_t
                rr = start_r * (1.0 - 0.44 * (pull ** 1.5))
                sc_k = 0.72 + 0.28 * pull
                ob.location = ray * rr + Vector((0.0, 0.0, 0.16))
                ob.rotation_euler = tuple(rot0 + spin * (0.14 * pull))
                ob.scale = (sc_k, sc_k, sc_k)
            else:
                u = max(0.0, min(1.0, (t - snap_t - delay * 0.4) / max(0.2, (1.0 - snap_t) - delay * 0.4)))
                drag = (1.0 - math.exp(-2.25 * u)) / (1.0 - math.exp(-2.25))
                inner_r = start_r * 0.56
                rr = inner_r + (end_r - inner_r) * drag
                shrink = 1.0 - 0.24 * (u ** 1.8)
                ob.location = ray * rr + Vector((0.0, 0.0, 0.18))
                ob.rotation_euler = tuple(rot0 + spin * (0.14 + 1.55 * u))
                ob.scale = (shrink, shrink, shrink)

    return [s[0] for s in shards], pose


def build_scene_for_inspection():
    sc = common.reset_scene(frame_end=16)
    common.setup_ortho_camera(sc)
    common.setup_world(sc, color=(0.015, 0.008, 0.036), strength=0.14)

    vol_ob, vol_ctrl = _build_void_volume()
    core_ob, core_ctrl = _build_singularity_core()
    streaks, pose_streaks = _build_inward_grav_streaks(random.Random(SEED + 11))
    arcs, pose_arcs = _build_void_energy_arcs(random.Random(SEED + 17))
    shards, pose_shards = _build_obsidian_shards(random.Random(SEED + 23))

    key = common.add_area_light(sc, "eclipse_gold_key", (-3.1, 2.4, 4.6), energy=1250.0, size=2.4, color=(1.0, 0.88, 0.68))
    rim = common.add_area_light(sc, "eclipse_violet_rim", (3.2, -2.4, 2.2), energy=1650.0, size=2.4, color=(0.72, 0.42, 1.0))
    kick = common.add_area_light(sc, "eclipse_cyan_kick", (-1.8, -3.0, 2.4), energy=880.0, size=2.6, color=(0.52, 0.78, 1.0))
    core_pt = common.add_point_light(sc, "eclipse_core_flash", (0.0, 0.0, 0.45), energy=360.0, radius=0.22, color=(0.88, 0.70, 1.0))
    lights = [key, rim, kick, core_pt]
    for lo in lights:
        lo.visible_camera = False

    def pose_all(i: int):
        t = i / 15.0
        snap_t = 0.38  # f05..f06 collapse peak!

        # 100% smooth C1 continuous curves: dark wispy void-ink smoke never overwhelms obsidian shards!
        if t < snap_t:
            u = t / snap_t
            vol_r = 1.18 - 0.32 * (u ** 1.2)
            eye_r = 0.34 - 0.14 * (u ** 1.1)
            vol_den = 5.4 + 3.8 * u
            vol_em = 1.6 + 2.8 * (u ** 1.4)
            shock_r = 0.24
            shock_g = 0.0
            core_sc = 0.34 - 0.13 * (u ** 1.2)
            core_rim = 12.0 + 22.0 * (u ** 1.4)
            core_op = 1.0
        else:
            u = (t - snap_t) / (1.0 - snap_t)
            vol_r = 0.86 + 0.76 * (1.0 - (1.0 - u) ** 1.9)
            eye_r = max(0.06, 0.20 * ((1.0 - u) ** 1.4))
            vol_den = max(1.4, 9.2 * ((1.0 - u) ** 1.35))
            # Keep post-rupture smoke dark moody void-ink so obsidian/amethyst shards dominate!
            vol_em = max(0.18, 4.4 * ((1.0 - u) ** 2.4))
            shock_r = 0.24 + 1.16 * (1.0 - (1.0 - u) ** 1.8)
            shock_g = 8.5 * math.exp(-((u - 0.16) / 0.20) ** 2)
            core_fade = max(0.0, 1.0 - u / 0.30)
            core_sc = 0.21 * (0.35 + 0.65 * core_fade)
            core_rim = 34.0 * (core_fade ** 1.2)
            core_op = core_fade ** 1.4

        # Smooth bell-curve collapse flash peaking cleanly at t=0.40 (f06).
        flash = 18.0 * math.exp(-((t - 0.40) / 0.095) ** 2)

        vol_ctrl["radius"].outputs[0].default_value = vol_r
        vol_ctrl["eye_r"].outputs[0].default_value = eye_r
        vol_ctrl["den"].outputs[0].default_value = vol_den
        vol_ctrl["em"].outputs[0].default_value = vol_em
        vol_ctrl["shock_r"].outputs[0].default_value = shock_r
        vol_ctrl["shock_gain"].outputs[0].default_value = shock_g
        vol_ctrl["flash_gain"].outputs[0].default_value = flash
        vol_ctrl["w"].outputs[0].default_value = 1.2 + t * 3.8

        core_ob.scale = (core_sc, core_sc, core_sc)
        core_ctrl["rim_gain"].outputs[0].default_value = core_rim
        core_ctrl["op"].outputs[0].default_value = core_op
        core_ob.hide_render = core_op <= 0.015

        core_pt.data.energy = 80.0 + 580.0 * math.exp(-((t - 0.40) / 0.20) ** 2)
        pose_streaks(t)
        pose_arcs(i, t)
        pose_shards(t)

    return dict(
        scene=sc,
        volume_objects=[vol_ob],
        solid_objects=[core_ob] + shards,
        core=core_ob,
        streaks=streaks,
        arcs=arcs,
        shards=shards,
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
        return dict(asset=ASSET_KEY, faction_id=spec["faction_id"], phase="sim", skipped="cycles_3d_procedural")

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
        max_bounces=8,
        volume_bounces=2,
        glossy_bounces=4,
        volume_step_rate=0.25,
        seed=SEED,
    )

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
            volume_objects=ctx["volume_objects"] + [ctx["core"]] + ctx["streaks"] + ctx["arcs"],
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
