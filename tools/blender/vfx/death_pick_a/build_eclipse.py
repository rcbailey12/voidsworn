"""Eclipse (deathless) Pick A death flipbook builder: death_eclipse_void.

Real volumetric dark-matter implosion + gravitational lensing shock ring + 36 shattering sharp
faceted dark-obsidian crystal shards tumbling outward with crisp high-contrast violet-white and
white-gold plasma edge sheen and volumetric dark indigo void mist. ZERO thin white Bezier curves.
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

ASSET_KEY = "death_eclipse_void"
SEED = 356203


def _build_void_volume():
    """Volumetric 3D dark-matter implosion & indigo void mist with violet-white accretion rifts."""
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

    # Animated shader controls updated per frame.
    w_node = nt.nodes.new("ShaderNodeValue")
    w_node.name = "VoidNoiseW"
    w_node.outputs[0].default_value = 0.0

    radius_node = nt.nodes.new("ShaderNodeValue")
    radius_node.name = "VoidOuterRadius"
    radius_node.outputs[0].default_value = 1.25

    inner_node = nt.nodes.new("ShaderNodeValue")
    inner_node.name = "VoidCoreRadius"
    inner_node.outputs[0].default_value = 0.34

    den_gain = nt.nodes.new("ShaderNodeValue")
    den_gain.name = "VoidDensityGain"
    den_gain.outputs[0].default_value = 7.5

    em_gain = nt.nodes.new("ShaderNodeValue")
    em_gain.name = "VoidEmitGain"
    em_gain.outputs[0].default_value = 8.5

    # Distance from singularity origin.
    vlen = nt.nodes.new("ShaderNodeVectorMath")
    vlen.operation = "LENGTH"
    nt.links.new(geo.outputs["Position"], vlen.inputs[0])

    # Swirling 4D domain-warped coordinates for turbulent dark-matter mist.
    nz_warp = nt.nodes.new("ShaderNodeTexNoise")
    nz_warp.noise_dimensions = "4D"
    nz_warp.inputs["Scale"].default_value = 1.8
    nz_warp.inputs["Detail"].default_value = 5.0
    nz_warp.inputs["Roughness"].default_value = 0.65
    nt.links.new(geo.outputs["Position"], nz_warp.inputs["Vector"])
    nt.links.new(w_node.outputs[0], nz_warp.inputs["W"])

    warp_vec = nt.nodes.new("ShaderNodeVectorMath")
    warp_vec.operation = "SCALE"
    warp_vec.inputs["Scale"].default_value = 0.55
    nt.links.new(nz_warp.outputs["Color"], warp_vec.inputs[0])

    warped_pos = nt.nodes.new("ShaderNodeVectorMath")
    warped_pos.operation = "ADD"
    nt.links.new(geo.outputs["Position"], warped_pos.inputs[0])
    nt.links.new(warp_vec.outputs["Vector"], warped_pos.inputs[1])

    nz_mist = nt.nodes.new("ShaderNodeTexNoise")
    nz_mist.noise_dimensions = "4D"
    nz_mist.inputs["Scale"].default_value = 2.6
    nz_mist.inputs["Detail"].default_value = 7.0
    nz_mist.inputs["Roughness"].default_value = 0.70
    nt.links.new(warped_pos.outputs["Vector"], nz_mist.inputs["Vector"])
    nt.links.new(w_node.outputs[0], nz_mist.inputs["W"])

    vor = nt.nodes.new("ShaderNodeTexVoronoi")
    vor.voronoi_dimensions = "4D"
    vor.feature = "DISTANCE_TO_EDGE"
    vor.inputs["Scale"].default_value = 3.2
    nt.links.new(warped_pos.outputs["Vector"], vor.inputs["Vector"])
    nt.links.new(w_node.outputs[0], vor.inputs["W"])

    # Outer radial envelope normalized by VoidOuterRadius.
    r_norm = nt.nodes.new("ShaderNodeMath")
    r_norm.operation = "DIVIDE"
    nt.links.new(vlen.outputs["Value"], r_norm.inputs[0])
    nt.links.new(radius_node.outputs[0], r_norm.inputs[1])

    radial_falloff = nt.nodes.new("ShaderNodeMapRange")
    radial_falloff.interpolation_type = "SMOOTHSTEP"
    radial_falloff.clamp = True
    radial_falloff.inputs["From Min"].default_value = 0.15
    radial_falloff.inputs["From Max"].default_value = 1.05
    radial_falloff.inputs["To Min"].default_value = 1.0
    radial_falloff.inputs["To Max"].default_value = 0.0
    nt.links.new(r_norm.outputs["Value"], radial_falloff.inputs["Value"])

    # Carve textured void billows so silhouette is turbulent dark-matter mist, never a smooth orb.
    mist_shape = nt.nodes.new("ShaderNodeMapRange")
    mist_shape.clamp = True
    mist_shape.inputs["From Min"].default_value = 0.34
    mist_shape.inputs["From Max"].default_value = 0.78
    mist_shape.inputs["To Min"].default_value = 0.0
    mist_shape.inputs["To Max"].default_value = 1.0
    nt.links.new(nz_mist.outputs["Fac"], mist_shape.inputs["Value"])

    # Dense absorbing event-horizon core inside VoidCoreRadius.
    core_mask = nt.nodes.new("ShaderNodeMapRange")
    core_mask.interpolation_type = "SMOOTHSTEP"
    core_mask.clamp = True
    core_mask.inputs["From Min"].default_value = 0.0
    core_mask.inputs["To Min"].default_value = 1.0
    core_mask.inputs["To Max"].default_value = 0.0
    nt.links.new(vlen.outputs["Value"], core_mask.inputs["Value"])
    nt.links.new(inner_node.outputs[0], core_mask.inputs["From Max"])

    mist_rad = nt.nodes.new("ShaderNodeMath")
    mist_rad.operation = "MULTIPLY"
    nt.links.new(radial_falloff.outputs["Result"], mist_rad.inputs[0])
    nt.links.new(mist_shape.outputs["Result"], mist_rad.inputs[1])

    total_field = nt.nodes.new("ShaderNodeMath")
    total_field.operation = "MAXIMUM"
    nt.links.new(mist_rad.outputs["Value"], total_field.inputs[0])
    nt.links.new(core_mask.outputs["Result"], total_field.inputs[1])

    feathered_field, edge_mask = common.add_spherical_edge_fade(nt, total_field.outputs["Value"], 1.46, 1.84)

    den_out = nt.nodes.new("ShaderNodeMath")
    den_out.operation = "MULTIPLY"
    nt.links.new(feathered_field, den_out.inputs[0])
    nt.links.new(den_gain.outputs[0], den_out.inputs[1])
    nt.links.new(den_out.outputs["Value"], vol.inputs["Density"])

    # Deep indigo-violet dark matter absorbing volume.
    vol.inputs["Color"].default_value = (0.045, 0.018, 0.11, 1.0)
    vol.inputs["Anisotropy"].default_value = 0.32

    # Crisp violet-white & white-gold plasma rifts along Voronoi fracture veins near the singularity rim.
    vein = nt.nodes.new("ShaderNodeMapRange")
    vein.clamp = True
    vein.inputs["From Min"].default_value = 0.0
    vein.inputs["From Max"].default_value = 0.18
    vein.inputs["To Min"].default_value = 1.0
    vein.inputs["To Max"].default_value = 0.0
    nt.links.new(vor.outputs["Distance"], vein.inputs["Value"])

    # Suppress emission right inside the dead-black singularity center so the dark eye stays stark black!
    eye_cut = nt.nodes.new("ShaderNodeMapRange")
    eye_cut.interpolation_type = "SMOOTHSTEP"
    eye_cut.clamp = True
    eye_cut.inputs["From Min"].default_value = 0.10
    eye_cut.inputs["To Min"].default_value = 0.0
    eye_cut.inputs["To Max"].default_value = 1.0
    nt.links.new(vlen.outputs["Value"], eye_cut.inputs["Value"])
    nt.links.new(inner_node.outputs[0], eye_cut.inputs["From Max"])

    vein_masked = nt.nodes.new("ShaderNodeMath")
    vein_masked.operation = "MULTIPLY"
    nt.links.new(vein.outputs["Result"], vein_masked.inputs[0])
    nt.links.new(mist_rad.outputs["Value"], vein_masked.inputs[1])

    vein_eye = nt.nodes.new("ShaderNodeMath")
    vein_eye.operation = "MULTIPLY"
    nt.links.new(vein_masked.outputs["Value"], vein_eye.inputs[0])
    nt.links.new(eye_cut.outputs["Result"], vein_eye.inputs[1])

    vein_edge = nt.nodes.new("ShaderNodeMath")
    vein_edge.operation = "MULTIPLY"
    nt.links.new(vein_eye.outputs["Value"], vein_edge.inputs[0])
    nt.links.new(edge_mask, vein_edge.inputs[1])

    em_ramp = nt.nodes.new("ShaderNodeValToRGB")
    els = em_ramp.color_ramp.elements
    els[0].position = 0.0
    els[0].color = (0.34, 0.10, 0.85, 1.0)
    els[1].position = 0.92
    els[1].color = (1.0, 0.94, 0.82, 1.0)
    e_mid = els.new(0.55)
    e_mid.color = (0.82, 0.62, 1.0, 1.0)
    nt.links.new(vein_edge.outputs["Value"], em_ramp.inputs["Fac"])
    nt.links.new(em_ramp.outputs["Color"], vol.inputs["Emission Color"])

    em_mul = nt.nodes.new("ShaderNodeMath")
    em_mul.operation = "MULTIPLY"
    nt.links.new(vein_edge.outputs["Value"], em_mul.inputs[0])
    nt.links.new(em_gain.outputs[0], em_mul.inputs[1])
    nt.links.new(em_mul.outputs["Value"], vol.inputs["Emission Strength"])

    nt.links.new(vol.outputs["Volume"], out.inputs["Volume"])
    vol_ob.data.materials.append(mat)
    return vol_ob, dict(w=w_node, radius=radius_node, inner=inner_node, den=den_gain, em=em_gain)


def _build_lensing_ring(rng: random.Random):
    """Sculpted 3D asymmetric gravitational lensing shock shell (displaced multi-lobe relativistic torus)."""
    bm = bmesh.new()
    segs_u = 64
    segs_v = 18
    verts = []
    for iu in range(segs_u):
        u = math.tau * iu / segs_u
        # Irregular relativistic lensing warp (breaks perfect circularity).
        major = 1.0 + 0.11 * math.sin(3.0 * u + 0.4) + 0.07 * math.cos(5.0 * u - 1.1)
        minor_w = 0.13 + 0.045 * math.sin(4.0 * u + 0.9)
        minor_h = 0.055 + 0.02 * math.cos(3.0 * u)
        ring = []
        for iv in range(segs_v):
            v = math.tau * iv / segs_v
            rr = major + minor_w * math.cos(v)
            zz = minor_h * math.sin(v) + 0.06 * math.sin(2.0 * u + 0.5)
            ring.append(bm.verts.new((math.cos(u) * rr, math.sin(u) * rr, zz)))
        verts.append(ring)
    for iu in range(segs_u):
        r0 = verts[iu]
        r1 = verts[(iu + 1) % segs_u]
        for iv in range(segs_v):
            iv1 = (iv + 1) % segs_v
            bm.faces.new((r0[iv], r1[iv], r1[iv1], r0[iv1]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    me = bpy.data.meshes.new("eclipse_lensing_ring")
    bm.to_mesh(me)
    bm.free()
    for poly in me.polygons:
        poly.use_smooth = True
    obj = bpy.data.objects.new("eclipse_lensing_ring", me)
    bpy.context.scene.collection.objects.link(obj)
    obj.rotation_euler = (0.34, -0.22, 0.25)

    mat = bpy.data.materials.new("eclipse_lensing_mat")
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")

    lw = nt.nodes.new("ShaderNodeLayerWeight")
    lw.inputs["Blend"].default_value = 0.38
    tc = nt.nodes.new("ShaderNodeTexCoord")

    w_node = nt.nodes.new("ShaderNodeValue")
    w_node.outputs[0].default_value = 0.0
    cut_node = nt.nodes.new("ShaderNodeValue")
    cut_node.outputs[0].default_value = 0.22
    gain_node = nt.nodes.new("ShaderNodeValue")
    gain_node.outputs[0].default_value = 10.0
    op_node = nt.nodes.new("ShaderNodeValue")
    op_node.outputs[0].default_value = 1.0

    nz = nt.nodes.new("ShaderNodeTexNoise")
    nz.noise_dimensions = "4D"
    nz.inputs["Scale"].default_value = 4.2
    nz.inputs["Detail"].default_value = 6.0
    nz.inputs["Roughness"].default_value = 0.65
    nt.links.new(tc.outputs["Object"], nz.inputs["Vector"])
    nt.links.new(w_node.outputs[0], nz.inputs["W"])

    erode = nt.nodes.new("ShaderNodeMapRange")
    erode.clamp = True
    erode.inputs["From Max"].default_value = 0.90
    erode.inputs["To Min"].default_value = 0.0
    erode.inputs["To Max"].default_value = 1.0
    nt.links.new(nz.outputs["Fac"], erode.inputs["Value"])
    nt.links.new(cut_node.outputs[0], erode.inputs["From Min"])

    # Grazing Fresnel plasma sheen: deep violet rim -> blinding violet-white / white-gold crescent.
    ramp = nt.nodes.new("ShaderNodeValToRGB")
    els = ramp.color_ramp.elements
    els[0].position = 0.0
    els[0].color = (0.28, 0.08, 0.72, 1.0)
    els[1].position = 0.90
    els[1].color = (1.0, 0.93, 0.78, 1.0)
    e1 = els.new(0.48)
    e1.color = (0.78, 0.56, 1.0, 1.0)
    nt.links.new(lw.outputs["Facing"], ramp.inputs["Fac"])

    em = nt.nodes.new("ShaderNodeEmission")
    nt.links.new(ramp.outputs["Color"], em.inputs["Color"])
    em_mul = nt.nodes.new("ShaderNodeMath")
    em_mul.operation = "MULTIPLY"
    nt.links.new(lw.outputs["Facing"], em_mul.inputs[0])
    nt.links.new(gain_node.outputs[0], em_mul.inputs[1])
    nt.links.new(em_mul.outputs["Value"], em.inputs["Strength"])

    alpha_m1 = nt.nodes.new("ShaderNodeMath")
    alpha_m1.operation = "MULTIPLY"
    nt.links.new(erode.outputs["Result"], alpha_m1.inputs[0])
    nt.links.new(lw.outputs["Facing"], alpha_m1.inputs[1])

    alpha_m2 = nt.nodes.new("ShaderNodeMath")
    alpha_m2.operation = "MULTIPLY"
    alpha_m2.use_clamp = True
    nt.links.new(alpha_m1.outputs["Value"], alpha_m2.inputs[0])
    nt.links.new(op_node.outputs[0], alpha_m2.inputs[1])

    tr = nt.nodes.new("ShaderNodeBsdfTransparent")
    mix = nt.nodes.new("ShaderNodeMixShader")
    nt.links.new(alpha_m2.outputs["Value"], mix.inputs["Fac"])
    nt.links.new(tr.outputs[0], mix.inputs[1])
    nt.links.new(em.outputs[0], mix.inputs[2])
    nt.links.new(mix.outputs[0], out.inputs["Surface"])

    obj.data.materials.append(mat)
    return obj, dict(w=w_node, cut=cut_node, gain=gain_node, op=op_node)


def _make_obsidian_shard_material(name: str):
    """Dark metallic obsidian crystal with crisp Fresnel violet-white plasma edge sheen."""
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()

    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Base Color"].default_value = (0.028, 0.015, 0.055, 1.0)
    bsdf.inputs["Metallic"].default_value = 0.80
    bsdf.inputs["Roughness"].default_value = 0.13
    bsdf.inputs["Coat Weight"].default_value = 1.0
    bsdf.inputs["Coat Roughness"].default_value = 0.04

    lw = nt.nodes.new("ShaderNodeLayerWeight")
    lw.inputs["Blend"].default_value = 0.30
    geo = nt.nodes.new("ShaderNodeNewGeometry")

    # Combine Fresnel grazing sheen with sharp facet pointiness for plasma-lit obsidian edges.
    pt_map = nt.nodes.new("ShaderNodeMapRange")
    pt_map.clamp = True
    pt_map.inputs["From Min"].default_value = 0.51
    pt_map.inputs["From Max"].default_value = 0.64
    pt_map.inputs["To Min"].default_value = 0.0
    pt_map.inputs["To Max"].default_value = 1.0
    nt.links.new(geo.outputs["Pointiness"], pt_map.inputs["Value"])

    edge_f = nt.nodes.new("ShaderNodeMath")
    edge_f.operation = "MAXIMUM"
    nt.links.new(lw.outputs["Fresnel"], edge_f.inputs[0])
    nt.links.new(pt_map.outputs["Result"], edge_f.inputs[1])

    ramp = nt.nodes.new("ShaderNodeValToRGB")
    els = ramp.color_ramp.elements
    els[0].position = 0.0
    els[0].color = (0.08, 0.02, 0.25, 1.0)
    els[1].position = 0.88
    els[1].color = (0.94, 0.84, 1.0, 1.0)
    e1 = els.new(0.50)
    e1.color = (0.62, 0.34, 1.0, 1.0)
    nt.links.new(edge_f.outputs["Value"], ramp.inputs["Fac"])
    nt.links.new(ramp.outputs["Color"], bsdf.inputs["Emission Color"])

    em_scale = nt.nodes.new("ShaderNodeValue")
    em_scale.name = "ObsidianEdgeEmit"
    em_scale.outputs[0].default_value = 4.2

    em_mul = nt.nodes.new("ShaderNodeMath")
    em_mul.operation = "MULTIPLY"
    nt.links.new(edge_f.outputs["Value"], em_mul.inputs[0])
    nt.links.new(em_scale.outputs[0], em_mul.inputs[1])
    nt.links.new(em_mul.outputs["Value"], bsdf.inputs["Emission Strength"])

    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])
    return mat, em_scale


def _build_obsidian_shards(rng: random.Random):
    """36 sharp faceted dark-obsidian crystal blades straining inward then shattering outward."""
    mat, em_scale = _make_obsidian_shard_material("eclipse_obsidian_shard_mat")
    shards = []
    for i in range(36):
        is_hero = i < 12
        length = rng.uniform(0.32, 0.56) if is_hero else rng.uniform(0.14, 0.30)
        width = length * rng.uniform(0.28, 0.48)
        thick = width * rng.uniform(0.45, 0.72)
        me = common.build_faceted_shard_mesh(
            f"eclipse_obsidian_{i:02d}", rng, length, width, thick, asym=0.38, bevel_width=0.006
        )
        ob = bpy.data.objects.new(f"eclipse_obsidian_{i:02d}", me)
        bpy.context.scene.collection.objects.link(ob)
        ob.data.materials.append(mat)

        ang = math.tau * i / 36.0 + rng.uniform(-0.22, 0.22)
        elev = rng.uniform(-0.35, 0.35)
        ray = Vector((math.cos(ang) * math.cos(elev), math.sin(ang) * math.cos(elev), math.sin(elev)))
        start_r = rng.uniform(0.42, 0.78) if is_hero else rng.uniform(0.26, 0.92)
        end_r = rng.uniform(0.95, 1.50) if is_hero else rng.uniform(0.85, 1.54)
        rot0 = Vector((rng.uniform(0, math.tau), rng.uniform(0, math.tau), ang))
        spin = Vector((rng.uniform(-3.8, 3.8), rng.uniform(-3.8, 3.8), rng.uniform(-4.5, 4.5)))
        delay = rng.uniform(0.0, 0.12)
        shards.append((ob, ray, start_r, end_r, rot0, spin, delay))

    def pose(t: float):
        # Phase 1 (t < 0.28): gravitational pull inward toward singularity!
        # Phase 2 (t >= 0.28): violent outward obsidian shatter & tumble!
        if t < 0.28:
            pull = t / 0.28
            em_scale.outputs[0].default_value = 3.2 + 5.0 * pull
        else:
            burst = (t - 0.28) / 0.72
            em_scale.outputs[0].default_value = max(0.8, 8.2 * ((1.0 - burst) ** 1.35))

        for ob, ray, start_r, end_r, rot0, spin, delay in shards:
            if t < 0.28:
                pull = t / 0.28
                rr = start_r * (1.0 - 0.42 * (pull ** 1.5))
                sc_k = 0.85 + 0.15 * pull
                ob.location = ray * rr
                ob.rotation_euler = tuple(rot0 + spin * (0.15 * pull))
                ob.scale = (sc_k, sc_k, sc_k)
            else:
                u = max(0.0, min(1.0, (t - 0.28 - delay * 0.5) / max(0.2, 0.72 - delay * 0.5)))
                drag = (1.0 - math.exp(-2.4 * u)) / (1.0 - math.exp(-2.4))
                inner_snap = start_r * 0.58
                rr = inner_snap + (end_r - inner_snap) * drag
                shrink = 1.0 - 0.35 * (u ** 1.8)
                ob.location = ray * rr
                ob.rotation_euler = tuple(rot0 + spin * (0.15 + 1.45 * u))
                ob.scale = (shrink, shrink, shrink)

    return [s[0] for s in shards], pose


def build_scene_for_inspection():
    sc = common.reset_scene(frame_end=16)
    common.setup_ortho_camera(sc)
    common.setup_world(sc, color=(0.03, 0.015, 0.06), strength=0.22)
    vol_ob, vol_ctrl = _build_void_volume()
    ring_ob, ring_ctrl = _build_lensing_ring(random.Random(SEED + 11))
    shards, pose_shards = _build_obsidian_shards(random.Random(SEED + 23))
    key = common.add_area_light(sc, "eclipse_gold_key", (-3.1, 2.5, 4.6), energy=820.0, size=3.4, color=(1.0, 0.90, 0.72))
    rim = common.add_area_light(sc, "eclipse_violet_rim", (3.2, -2.4, 2.4), energy=960.0, size=3.2, color=(0.76, 0.50, 1.0))
    fill = common.add_area_light(sc, "eclipse_indigo_fill", (0.0, 3.0, -2.0), energy=350.0, size=4.0, color=(0.45, 0.24, 0.95))
    core_pt = common.add_point_light(sc, "eclipse_core_flash", (0.0, 0.0, 0.35), energy=280.0, radius=0.22, color=(0.88, 0.72, 1.0))

    def pose_all(i: int):
        t = i / 15.0
        # Singularity implodes (0..4), snaps at peak (5..7), expands dark-matter shock mist (8..15).
        if t < 0.30:
            u = t / 0.30
            vol_ctrl["radius"].outputs[0].default_value = 1.18 - 0.32 * u
            vol_ctrl["inner"].outputs[0].default_value = 0.40 - 0.14 * u
            vol_ctrl["den"].outputs[0].default_value = 6.0 + 4.5 * u
            vol_ctrl["em"].outputs[0].default_value = 6.5 + 9.0 * u
            ring_scale = 1.06 - 0.44 * (u ** 1.3)
            ring_ctrl["gain"].outputs[0].default_value = 8.0 + 14.0 * u
            ring_ctrl["cut"].outputs[0].default_value = 0.22 - 0.08 * u
            ring_ctrl["op"].outputs[0].default_value = 0.78 + 0.22 * u
            core_pt.data.energy = 240.0 + 380.0 * u
        else:
            u = (t - 0.30) / 0.70
            vol_ctrl["radius"].outputs[0].default_value = 0.86 + 0.78 * (1.0 - (1.0 - u) ** 2.0)
            vol_ctrl["inner"].outputs[0].default_value = max(0.06, 0.30 * (1.0 - u) ** 1.3)
            vol_ctrl["den"].outputs[0].default_value = max(1.0, 10.5 * ((1.0 - u) ** 1.2))
            vol_ctrl["em"].outputs[0].default_value = max(0.5, 14.5 * ((1.0 - u) ** 1.7))
            ring_scale = 0.66 + 0.88 * (1.0 - (1.0 - u) ** 1.8)
            ring_ctrl["gain"].outputs[0].default_value = max(0.4, 20.0 * ((1.0 - u) ** 1.6))
            ring_ctrl["cut"].outputs[0].default_value = min(0.84, 0.16 + 0.66 * (u ** 1.15))
            ring_ctrl["op"].outputs[0].default_value = max(0.0, (1.0 - u) ** 1.3)
            core_pt.data.energy = max(15.0, 560.0 * ((1.0 - u) ** 1.8))

        vol_ctrl["w"].outputs[0].default_value = 1.4 + t * 3.6
        ring_ctrl["w"].outputs[0].default_value = 0.8 + t * 4.5
        ring_ob.scale = (ring_scale, ring_scale, ring_scale)
        ring_ob.rotation_euler = (0.34 + 0.22 * t, -0.22 - 0.18 * t, 0.25 + 1.35 * t)
        ring_ob.hide_render = ring_ctrl["op"].outputs[0].default_value <= 0.02
        pose_shards(t)

    return dict(
        scene=sc, volume_objects=[vol_ob], solid_objects=[ring_ob] + shards,
        ring=ring_ob, shards=shards, lights=[key, rim, fill, core_pt], pose=pose_all,
    )


def run(
    out_dir: pathlib.Path,
    *,
    phase: str = "all",
    tile: int = 512,
    samples: int = 48,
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
        sc, tile, cpu=cpu, samples=samples, denoise=spec["use_denoising"],
        max_bounces=8, volume_bounces=2, glossy_bounces=4, seed=SEED,
    )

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
            volume_objects=ctx["volume_objects"] + [ctx["ring"]],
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
