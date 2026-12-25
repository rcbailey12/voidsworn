"""The Chorus (chorus) Pick A death flipbook builders: death_chorus_rupture and death_chorus_ichor.

Vacuum flash-frozen Chorus bio-hull destruction matching tools/blender/kits/chorus/stack.py and
godot/fx/faction_looks.json under Cycles AgX (zero red/crimson blood, zero smooth liquid blobs,
zero bright white/chalky bone pieces, zero baked radial spark lines):
- death_chorus_rupture (CHORUS-RUPTURE-3562): dark weathered olive-charcoal & smoked umber-horn
  carapace plates, dark obsidian-olive horn rib splinters, and dark bruised olive-umber ruptured
  membrane ribs tearing apart around an explosive vacuum flash-boil core of acid yellow-green /
  chartreuse bio-bile, ejecting jagged translucent crystalline bio-ice shards, frozen bile-crust
  plates, and expanding sublimating yellow-green bio-vapor / ice-crystal mist plumes that cool
  and thin cleanly through f15.
- death_chorus_ichor (CHORUS-ICHOR-3562): pressurized vacuum flash-frozen Chorus bio-bile crystal
  spray and frozen shatter-plume: sharp faceted translucent dark-emerald-to-chartreuse bio-ice
  shards with thin internal glowing bile veins, jagged frozen acid-green bile-crust flakes, dark
  smoked olive-charcoal spore-husk fragments, granular angular ice-crystal chips, and directional
  sublimating yellow-green bio-vapor mist that dissipates cleanly by f15 (zero metaball blood
  globules, zero smooth droplets, zero pale white bone, distinct from Glasswright optical prisms).
Both render true Cycles normal and roughness maps alongside color, flow, and thickness.
"""
from __future__ import annotations

import math
import pathlib
import random
import time

import bmesh
import bpy

import common
from specs import ASSETS

ASSET_RUPTURE = "death_chorus_rupture"
ASSET_ICHOR = "death_chorus_ichor"
SEED_RUPTURE = 356205
SEED_ICHOR = 356206

# Grounded Chorus palette from tools/blender/kits/chorus/stack.py and godot/fx/faction_looks.json (linear RGB).
# Low blue channel keeps Cycles AgX firmly in toxic acid yellow-green / chartreuse rather than pastel white/ivory.
BILE_GLOW_HOT = (0.58, 0.92, 0.04)
BILE_GLOW_CORE = (0.52, 0.78, 0.06)     # stack.py GLOW['bile']
BILE_GLOW_FROST = (0.34, 0.58, 0.06)
BILE_RECESS_COOL = (0.20, 0.28, 0.03)


def _clamp_radial(x: float, y: float, max_r: float) -> tuple[float, float]:
    """Keep debris centers strictly inside the safe border-free radius."""
    r = math.hypot(x, y)
    if r <= max_r or r < 1e-6:
        return x, y
    s = max_r / r
    return x * s, y * s


def _make_chitin_frost_material(
    name: str,
    *,
    dark_color=(0.007, 0.006, 0.004),
    mid_color=(0.018, 0.015, 0.008),
    accent_color=(0.044, 0.034, 0.014),
    edge_frost_color=(0.078, 0.062, 0.024),
    subsurface_weight: float = 0.0,
    subsurface_radius=(0.20, 0.26, 0.06),
    roughness: float = 0.64,
    coat_weight: float = 0.06,
    coat_roughness: float = 0.34,
    bump_scale: float = 18.0,
    bump_strength: float = 0.62,
    stretch=(0.35, 1.0, 1.0),
):
    """Dark low-value non-metal smoked olive-charcoal carapace, horn-rib, olive-umber membrane, or spore husk.

    Strictly dark weathered armor silhouettes matching Chorus hulls (zero white, ivory, or chalky bone,
    zero glossy pea-green wash).
    """
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()

    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    tc = nt.nodes.new("ShaderNodeTexCoord")

    mp = nt.nodes.new("ShaderNodeMapping")
    mp.inputs["Scale"].default_value = tuple(stretch)
    nt.links.new(tc.outputs["Object"], mp.inputs["Vector"])

    vor = nt.nodes.new("ShaderNodeTexVoronoi")
    vor.inputs["Scale"].default_value = float(bump_scale)
    nt.links.new(mp.outputs["Vector"], vor.inputs["Vector"])

    nz = nt.nodes.new("ShaderNodeTexNoise")
    nz.inputs["Scale"].default_value = float(bump_scale * 0.52)
    nz.inputs["Detail"].default_value = 7.0
    nz.inputs["Roughness"].default_value = 0.66
    nt.links.new(mp.outputs["Vector"], nz.inputs["Vector"])

    col_ramp = nt.nodes.new("ShaderNodeValToRGB")
    els = col_ramp.color_ramp.elements
    els[0].position = 0.24
    els[0].color = (dark_color[0], dark_color[1], dark_color[2], 1.0)
    els[1].position = 0.86
    els[1].color = (accent_color[0], accent_color[1], accent_color[2], 1.0)
    e_mid = els.new(0.56)
    e_mid.color = (mid_color[0], mid_color[1], mid_color[2], 1.0)
    nt.links.new(nz.outputs["Fac"], col_ramp.inputs["Fac"])

    geo = nt.nodes.new("ShaderNodeNewGeometry")
    pt = nt.nodes.new("ShaderNodeMapRange")
    pt.clamp = True
    pt.inputs["From Min"].default_value = 0.52
    pt.inputs["From Max"].default_value = 0.65
    pt.inputs["To Min"].default_value = 0.0
    pt.inputs["To Max"].default_value = 0.78
    nt.links.new(geo.outputs["Pointiness"], pt.inputs["Value"])

    if edge_frost_color is not None:
        mix_c = nt.nodes.new("ShaderNodeMix")
        mix_c.data_type = "RGBA"
        mix_c.inputs[7].default_value = (edge_frost_color[0], edge_frost_color[1], edge_frost_color[2], 1.0)
        nt.links.new(pt.outputs["Result"], mix_c.inputs[0])
        nt.links.new(col_ramp.outputs["Color"], mix_c.inputs[6])
        nt.links.new(mix_c.outputs[2], bsdf.inputs["Base Color"])
    else:
        nt.links.new(col_ramp.outputs["Color"], bsdf.inputs["Base Color"])

    # Matte-satin weathered dark carapace/horn roughness (0.48..0.82, zero chalky or plastic glare).
    r_map = nt.nodes.new("ShaderNodeMapRange")
    r_map.clamp = True
    r_map.inputs["From Min"].default_value = 0.25
    r_map.inputs["From Max"].default_value = 0.80
    r_map.inputs["To Min"].default_value = max(0.46, roughness - 0.10)
    r_map.inputs["To Max"].default_value = min(0.84, roughness + 0.14)
    nt.links.new(nz.outputs["Fac"], r_map.inputs["Value"])

    bsdf.inputs["Metallic"].default_value = 0.0
    nt.links.new(r_map.outputs["Result"], bsdf.inputs["Roughness"])
    bsdf.inputs["IOR"].default_value = 1.38
    bsdf.inputs["Specular IOR Level"].default_value = 0.22
    bsdf.inputs["Subsurface Weight"].default_value = float(subsurface_weight)
    bsdf.inputs["Subsurface Scale"].default_value = 0.012
    bsdf.inputs["Subsurface Radius"].default_value = tuple(subsurface_radius)
    bsdf.inputs["Coat Weight"].default_value = float(coat_weight)
    bsdf.inputs["Coat Roughness"].default_value = float(coat_roughness)
    if "Coat Tint" in bsdf.inputs:
        bsdf.inputs["Coat Tint"].default_value = (0.36, 0.44, 0.14, 1.0)
    bsdf.inputs["Transmission Weight"].default_value = 0.0
    bsdf.inputs["Emission Strength"].default_value = 0.0

    mix_h = nt.nodes.new("ShaderNodeMath")
    mix_h.operation = "MULTIPLY_ADD"
    mix_h.inputs[1].default_value = 0.56
    nt.links.new(vor.outputs["Distance"], mix_h.inputs[0])
    nt.links.new(nz.outputs["Fac"], mix_h.inputs[2])

    bump = nt.nodes.new("ShaderNodeBump")
    bump.inputs["Strength"].default_value = float(bump_strength)
    bump.inputs["Distance"].default_value = 0.028
    nt.links.new(mix_h.outputs["Value"], bump.inputs["Height"])
    nt.links.new(bump.outputs["Normal"], bsdf.inputs["Normal"])

    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])
    mat.use_fake_user = True
    return mat


def _make_frozen_bio_ice_material(
    name: str,
    *,
    deep_color=(0.016, 0.042, 0.003),
    mid_color=(0.078, 0.195, 0.010),
    frost_color=(0.24, 0.48, 0.032),
    rim_color=(0.50, 0.80, 0.08),
    absorb_color=(0.06, 0.34, 0.008),
    absorb_density: float = 6.5,
    transmission: float = 0.74,
    subsurface_weight: float = 0.06,
    roughness_lo: float = 0.06,
    roughness_hi: float = 0.22,
    coat_weight: float = 0.94,
    coat_roughness: float = 0.030,
    vein_scale: float = 9.5,
    vein_width: float = 0.048,
    vein_emit_base: float = 2.6,
    bump_strength: float = 0.34,
):
    """High-contrast layered vacuum flash-frozen Chorus bio-bile crystal / frost-crust shader.

    Deep dark translucent toxic olive-green interiors (Volume Absorption + IOR 1.31 ice transmission)
    contrasted with razor-thin internal trapped yellow-green bio-luminescent fracture veins
    (Voronoi DISTANCE_TO_EDGE) and crisp frosty chartreuse grazing/bevel glints (never flat pastel mint).
    Returns (material, vein_emit_value_node) so thermal freeze-cooling can animate cleanly.
    """
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()

    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    tc = nt.nodes.new("ShaderNodeTexCoord")
    geo = nt.nodes.new("ShaderNodeNewGeometry")
    lw = nt.nodes.new("ShaderNodeLayerWeight")
    lw.inputs["Blend"].default_value = 0.26

    # Cellular frost grain + crisp internal fracture veins.
    nz_frost = nt.nodes.new("ShaderNodeTexNoise")
    nz_frost.inputs["Scale"].default_value = 14.0
    nz_frost.inputs["Detail"].default_value = 7.0
    nz_frost.inputs["Roughness"].default_value = 0.68
    nt.links.new(tc.outputs["Object"], nz_frost.inputs["Vector"])

    vor_crys = nt.nodes.new("ShaderNodeTexVoronoi")
    vor_crys.inputs["Scale"].default_value = float(vein_scale * 1.4)
    nt.links.new(tc.outputs["Object"], vor_crys.inputs["Vector"])

    vor_vein = nt.nodes.new("ShaderNodeTexVoronoi")
    vor_vein.feature = "DISTANCE_TO_EDGE"
    vor_vein.inputs["Scale"].default_value = float(vein_scale)
    nt.links.new(tc.outputs["Object"], vor_vein.inputs["Vector"])

    # Deep dark toxic-olive crystalline base with acid chartreuse cleaved corners.
    col_ramp = nt.nodes.new("ShaderNodeValToRGB")
    els = col_ramp.color_ramp.elements
    els[0].position = 0.24
    els[0].color = (deep_color[0], deep_color[1], deep_color[2], 1.0)
    els[1].position = 0.86
    els[1].color = (frost_color[0], frost_color[1], frost_color[2], 1.0)
    e_mid = els.new(0.58)
    e_mid.color = (mid_color[0], mid_color[1], mid_color[2], 1.0)
    nt.links.new(nz_frost.outputs["Fac"], col_ramp.inputs["Fac"])

    pt = nt.nodes.new("ShaderNodeMapRange")
    pt.clamp = True
    pt.inputs["From Min"].default_value = 0.525
    pt.inputs["From Max"].default_value = 0.66
    pt.inputs["To Min"].default_value = 0.0
    pt.inputs["To Max"].default_value = 0.82
    nt.links.new(geo.outputs["Pointiness"], pt.inputs["Value"])

    mix_rim = nt.nodes.new("ShaderNodeMix")
    mix_rim.data_type = "RGBA"
    mix_rim.inputs[7].default_value = (rim_color[0], rim_color[1], rim_color[2], 1.0)
    nt.links.new(pt.outputs["Result"], mix_rim.inputs[0])
    nt.links.new(col_ramp.outputs["Color"], mix_rim.inputs[6])
    nt.links.new(mix_rim.outputs[2], bsdf.inputs["Base Color"])

    # Frosted crystalline ice micro-roughness (distinct from optical mirror glass).
    r_map = nt.nodes.new("ShaderNodeMapRange")
    r_map.clamp = True
    r_map.inputs["From Min"].default_value = 0.24
    r_map.inputs["From Max"].default_value = 0.78
    r_map.inputs["To Min"].default_value = float(roughness_lo)
    r_map.inputs["To Max"].default_value = float(roughness_hi)
    nt.links.new(nz_frost.outputs["Fac"], r_map.inputs["Value"])

    bsdf.inputs["Metallic"].default_value = 0.0
    nt.links.new(r_map.outputs["Result"], bsdf.inputs["Roughness"])
    bsdf.inputs["IOR"].default_value = 1.31  # true ice IOR
    bsdf.inputs["Transmission Weight"].default_value = float(transmission)
    bsdf.inputs["Specular IOR Level"].default_value = 0.78
    bsdf.inputs["Subsurface Weight"].default_value = float(subsurface_weight)
    bsdf.inputs["Subsurface Scale"].default_value = 0.020
    bsdf.inputs["Subsurface Radius"].default_value = (0.36, 0.76, 0.05)
    bsdf.inputs["Coat Weight"].default_value = float(coat_weight)
    bsdf.inputs["Coat Roughness"].default_value = float(coat_roughness)
    bsdf.inputs["Coat IOR"].default_value = 1.40
    if "Coat Tint" in bsdf.inputs:
        bsdf.inputs["Coat Tint"].default_value = (0.72, 0.96, 0.16, 1.0)
    if "Specular Tint" in bsdf.inputs:
        bsdf.inputs["Specular Tint"].default_value = (0.76, 0.98, 0.20, 1.0)

    # Razor-thin internal trapped acid yellow-green bio-luminescent veins + crisp grazing edge catch ONLY
    # so shard centers stay dark translucent crystalline olive-green (zero flat washed-out faces!).
    vein_mask = nt.nodes.new("ShaderNodeMapRange")
    vein_mask.interpolation_type = "SMOOTHSTEP"
    vein_mask.clamp = True
    vein_mask.inputs["From Min"].default_value = 0.0
    vein_mask.inputs["From Max"].default_value = float(vein_width)
    vein_mask.inputs["To Min"].default_value = 1.0
    vein_mask.inputs["To Max"].default_value = 0.0
    nt.links.new(vor_vein.outputs["Distance"], vein_mask.inputs["Value"])

    fres_pow = nt.nodes.new("ShaderNodeMath")
    fres_pow.operation = "POWER"
    fres_pow.inputs[1].default_value = 4.6
    nt.links.new(lw.outputs["Fresnel"], fres_pow.inputs[0])

    rim_emit = nt.nodes.new("ShaderNodeMath")
    rim_emit.operation = "MULTIPLY"
    rim_emit.inputs[1].default_value = 0.42
    nt.links.new(fres_pow.outputs["Value"], rim_emit.inputs[0])

    bevel_emit = nt.nodes.new("ShaderNodeMath")
    bevel_emit.operation = "MULTIPLY"
    bevel_emit.inputs[1].default_value = 0.55
    nt.links.new(pt.outputs["Result"], bevel_emit.inputs[0])

    edge_emit = nt.nodes.new("ShaderNodeMath")
    edge_emit.operation = "MAXIMUM"
    nt.links.new(rim_emit.outputs["Value"], edge_emit.inputs[0])
    nt.links.new(bevel_emit.outputs["Value"], edge_emit.inputs[1])

    glow_pat = nt.nodes.new("ShaderNodeMath")
    glow_pat.operation = "MAXIMUM"
    nt.links.new(vein_mask.outputs["Result"], glow_pat.inputs[0])
    nt.links.new(edge_emit.outputs["Value"], glow_pat.inputs[1])

    vein_gain = nt.nodes.new("ShaderNodeValue")
    vein_gain.name = "BioIceVeinGlow"
    vein_gain.outputs[0].default_value = float(vein_emit_base)

    em_str = nt.nodes.new("ShaderNodeMath")
    em_str.operation = "MULTIPLY"
    nt.links.new(glow_pat.outputs["Value"], em_str.inputs[0])
    nt.links.new(vein_gain.outputs[0], em_str.inputs[1])

    bsdf.inputs["Emission Color"].default_value = (BILE_GLOW_HOT[0], BILE_GLOW_HOT[1], BILE_GLOW_HOT[2], 1.0)
    nt.links.new(em_str.outputs["Value"], bsdf.inputs["Emission Strength"])

    # Faceted crystalline frost micro-bump.
    mix_h = nt.nodes.new("ShaderNodeMath")
    mix_h.operation = "MULTIPLY_ADD"
    mix_h.inputs[1].default_value = 0.64
    nt.links.new(vor_crys.outputs["Distance"], mix_h.inputs[0])
    nt.links.new(nz_frost.outputs["Fac"], mix_h.inputs[2])

    bump = nt.nodes.new("ShaderNodeBump")
    bump.inputs["Strength"].default_value = float(bump_strength)
    bump.inputs["Distance"].default_value = 0.022
    nt.links.new(mix_h.outputs["Value"], bump.inputs["Height"])
    nt.links.new(bump.outputs["Normal"], bsdf.inputs["Normal"])

    # Rich deep toxic olive-green internal Volume Absorption.
    vol_abs = nt.nodes.new("ShaderNodeVolumeAbsorption")
    vol_abs.inputs["Color"].default_value = (absorb_color[0], absorb_color[1], absorb_color[2], 1.0)
    vol_abs.inputs["Density"].default_value = float(absorb_density)

    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])
    nt.links.new(vol_abs.outputs["Volume"], out.inputs["Volume"])
    mat.use_fake_user = True
    return mat, vein_gain


def _build_sublimation_plume_volume(
    name: str,
    *,
    seed_offset: float,
    lobe_specs: list[tuple[tuple[float, float, float], float]],
    outer_color=(0.14, 0.25, 0.028),
    mid_color=(0.048, 0.095, 0.012),
    hot_emit_color=BILE_GLOW_HOT,
    mid_emit_color=BILE_GLOW_FROST,
    cool_emit_color=BILE_RECESS_COOL,
    den_base: float = 7.2,
    emit_base: float = 14.0,
    edge_start: float = 1.28,
    edge_end: float = 1.66,
    core_radius: float = 0.78,
    billow_min: float = 0.42,
    z_center: float = -0.22,
    z_half: float = 0.44,
):
    """Z-layered asymmetric 4D turbulent vacuum sublimation cryo-vapor plume.

    Flattened in Z behind the hero foreground carapace plates and bio-ice shards so dark armor
    silhouettes and crystal bevel highlights punch sharply in front of the glowing cryo-cloud
    instead of being washed out by foreground fog.
    """
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0.0, 0.0, float(z_center)))
    vol_ob = bpy.context.object
    vol_ob.name = name
    vol_ob.scale = (3.8, 3.8, float(z_half * 2.2))

    mat = bpy.data.materials.new(name + "_mat")
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()

    out = nt.nodes.new("ShaderNodeOutputMaterial")
    vol = nt.nodes.new("ShaderNodeVolumePrincipled")
    geo = nt.nodes.new("ShaderNodeNewGeometry")

    w_node = nt.nodes.new("ShaderNodeValue")
    w_node.outputs[0].default_value = float(seed_offset)
    spread_node = nt.nodes.new("ShaderNodeValue")
    spread_node.outputs[0].default_value = 1.0
    den_node = nt.nodes.new("ShaderNodeValue")
    den_node.outputs[0].default_value = float(den_base)
    em_node = nt.nodes.new("ShaderNodeValue")
    em_node.outputs[0].default_value = float(emit_base)
    cool_node = nt.nodes.new("ShaderNodeValue")
    cool_node.outputs[0].default_value = 0.0
    cutoff_node = nt.nodes.new("ShaderNodeValue")
    cutoff_node.outputs[0].default_value = float(billow_min)

    # Strong 2-stage 4D curl/fBm domain warp carving crisp billowing plumes (never a fuzzy sphere).
    nz_warp = nt.nodes.new("ShaderNodeTexNoise")
    nz_warp.noise_dimensions = "4D"
    nz_warp.inputs["Scale"].default_value = 1.45
    nz_warp.inputs["Detail"].default_value = 5.0
    nz_warp.inputs["Roughness"].default_value = 0.66
    nt.links.new(geo.outputs["Position"], nz_warp.inputs["Vector"])
    nt.links.new(w_node.outputs[0], nz_warp.inputs["W"])

    warp_center = nt.nodes.new("ShaderNodeVectorMath")
    warp_center.operation = "SUBTRACT"
    warp_center.inputs[1].default_value = (0.5, 0.5, 0.5)
    nt.links.new(nz_warp.outputs["Color"], warp_center.inputs[0])

    warp_scale = nt.nodes.new("ShaderNodeVectorMath")
    warp_scale.operation = "SCALE"
    warp_scale.inputs["Scale"].default_value = 1.08
    nt.links.new(warp_center.outputs["Vector"], warp_scale.inputs[0])

    warped_pos = nt.nodes.new("ShaderNodeVectorMath")
    warped_pos.operation = "ADD"
    nt.links.new(geo.outputs["Position"], warped_pos.inputs[0])
    nt.links.new(warp_scale.outputs["Vector"], warped_pos.inputs[1])

    nz_detail = nt.nodes.new("ShaderNodeTexNoise")
    nz_detail.noise_dimensions = "4D"
    nz_detail.inputs["Scale"].default_value = 2.75
    nz_detail.inputs["Detail"].default_value = 8.0
    nz_detail.inputs["Roughness"].default_value = 0.70
    nt.links.new(warped_pos.outputs["Vector"], nz_detail.inputs["Vector"])
    nt.links.new(w_node.outputs[0], nz_detail.inputs["W"])

    # Combine asymmetric corridor lobes in XY (using z_center so Z thickness stays clean and sculpted).
    lobe_masks = []
    for loc, r_mult in lobe_specs:
        c_vec = nt.nodes.new("ShaderNodeVectorMath")
        c_vec.operation = "SCALE"
        c_vec.inputs[0].default_value = (loc[0], loc[1], 0.0)
        nt.links.new(spread_node.outputs[0], c_vec.inputs["Scale"])

        c_shifted = nt.nodes.new("ShaderNodeVectorMath")
        c_shifted.operation = "ADD"
        c_shifted.inputs[1].default_value = (0.0, 0.0, float(z_center + loc[2]))
        nt.links.new(c_vec.outputs["Vector"], c_shifted.inputs[0])

        diff = nt.nodes.new("ShaderNodeVectorMath")
        diff.operation = "SUBTRACT"
        nt.links.new(warped_pos.outputs["Vector"], diff.inputs[0])
        nt.links.new(c_shifted.outputs["Vector"], diff.inputs[1])

        dlen = nt.nodes.new("ShaderNodeVectorMath")
        dlen.operation = "LENGTH"
        nt.links.new(diff.outputs["Vector"], dlen.inputs[0])

        eff_r = nt.nodes.new("ShaderNodeMath")
        eff_r.operation = "MULTIPLY"
        eff_r.inputs[1].default_value = float(r_mult)
        nt.links.new(spread_node.outputs[0], eff_r.inputs[0])

        rnorm = nt.nodes.new("ShaderNodeMath")
        rnorm.operation = "DIVIDE"
        nt.links.new(dlen.outputs["Value"], rnorm.inputs[0])
        nt.links.new(eff_r.outputs["Value"], rnorm.inputs[1])

        fall = nt.nodes.new("ShaderNodeMapRange")
        fall.interpolation_type = "SMOOTHSTEP"
        fall.clamp = True
        fall.inputs["From Min"].default_value = 0.06
        fall.inputs["From Max"].default_value = 1.0
        fall.inputs["To Min"].default_value = 1.0
        fall.inputs["To Max"].default_value = 0.0
        nt.links.new(rnorm.outputs["Value"], fall.inputs["Value"])
        lobe_masks.append(fall.outputs["Result"])

    env_sock = lobe_masks[0]
    for nxt in lobe_masks[1:]:
        mx = nt.nodes.new("ShaderNodeMath")
        mx.operation = "MAXIMUM"
        nt.links.new(env_sock, mx.inputs[0])
        nt.links.new(nxt, mx.inputs[1])
        env_sock = mx.outputs["Value"]

    # Smooth Z-slab envelope so volume stays cleanly layered behind/around hero shards (zero foreground fog haze).
    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(geo.outputs["Position"], sep.inputs["Vector"])

    dz = nt.nodes.new("ShaderNodeMath")
    dz.operation = "SUBTRACT"
    dz.inputs[1].default_value = float(z_center)
    nt.links.new(sep.outputs["Z"], dz.inputs[0])

    abs_dz = nt.nodes.new("ShaderNodeMath")
    abs_dz.operation = "ABSOLUTE"
    nt.links.new(dz.outputs["Value"], abs_dz.inputs[0])

    z_fade = nt.nodes.new("ShaderNodeMapRange")
    z_fade.interpolation_type = "SMOOTHSTEP"
    z_fade.clamp = True
    z_fade.inputs["From Min"].default_value = float(z_half * 0.35)
    z_fade.inputs["From Max"].default_value = float(z_half)
    z_fade.inputs["To Min"].default_value = 1.0
    z_fade.inputs["To Max"].default_value = 0.0
    nt.links.new(abs_dz.outputs["Value"], z_fade.inputs["Value"])

    billow = nt.nodes.new("ShaderNodeMapRange")
    billow.interpolation_type = "SMOOTHSTEP"
    billow.clamp = True
    nt.links.new(cutoff_node.outputs[0], billow.inputs["From Min"])
    billow.inputs["From Max"].default_value = 0.76
    billow.inputs["To Min"].default_value = 0.0
    billow.inputs["To Max"].default_value = 1.0
    nt.links.new(nz_detail.outputs["Fac"], billow.inputs["Value"])

    shaped_xy = nt.nodes.new("ShaderNodeMath")
    shaped_xy.operation = "MULTIPLY"
    nt.links.new(env_sock, shaped_xy.inputs[0])
    nt.links.new(billow.outputs["Result"], shaped_xy.inputs[1])

    shaped = nt.nodes.new("ShaderNodeMath")
    shaped.operation = "MULTIPLY"
    nt.links.new(shaped_xy.outputs["Value"], shaped.inputs[0])
    nt.links.new(z_fade.outputs["Result"], shaped.inputs[1])

    feathered, edge_mask = common.add_spherical_edge_fade(nt, shaped.outputs["Value"], edge_start, edge_end)

    den_mul = nt.nodes.new("ShaderNodeMath")
    den_mul.operation = "MULTIPLY"
    nt.links.new(feathered, den_mul.inputs[0])
    nt.links.new(den_node.outputs[0], den_mul.inputs[1])
    nt.links.new(den_mul.outputs["Value"], vol.inputs["Density"])

    # Acid olive-green outer sublimating vapor wrapping denser dark murky olive-charcoal inner billows.
    col_ramp = nt.nodes.new("ShaderNodeValToRGB")
    cels = col_ramp.color_ramp.elements
    cels[0].position = 0.12
    cels[0].color = (outer_color[0], outer_color[1], outer_color[2], 1.0)
    cels[1].position = 0.72
    cels[1].color = (mid_color[0], mid_color[1], mid_color[2], 1.0)
    nt.links.new(shaped.outputs["Value"], col_ramp.inputs["Fac"])
    nt.links.new(col_ramp.outputs["Color"], vol.inputs["Color"])
    vol.inputs["Anisotropy"].default_value = 0.44

    # Flash-boil acid yellow-green cryo-bile core emission cooling cleanly into murky olive-chartreuse.
    core_diff = nt.nodes.new("ShaderNodeVectorMath")
    core_diff.operation = "SUBTRACT"
    core_diff.inputs[1].default_value = (0.0, 0.0, float(z_center))
    nt.links.new(warped_pos.outputs["Vector"], core_diff.inputs[0])

    core_len = nt.nodes.new("ShaderNodeVectorMath")
    core_len.operation = "LENGTH"
    nt.links.new(core_diff.outputs["Vector"], core_len.inputs[0])

    core_fall = nt.nodes.new("ShaderNodeMapRange")
    core_fall.interpolation_type = "SMOOTHSTEP"
    core_fall.clamp = True
    core_fall.inputs["From Min"].default_value = 0.0
    core_fall.inputs["From Max"].default_value = float(core_radius)
    core_fall.inputs["To Min"].default_value = 1.0
    core_fall.inputs["To Max"].default_value = 0.0
    nt.links.new(core_len.outputs["Value"], core_fall.inputs["Value"])

    core_pow = nt.nodes.new("ShaderNodeMath")
    core_pow.operation = "POWER"
    core_pow.inputs[1].default_value = 1.75
    nt.links.new(shaped.outputs["Value"], core_pow.inputs[0])

    em_m1 = nt.nodes.new("ShaderNodeMath")
    em_m1.operation = "MULTIPLY"
    nt.links.new(core_pow.outputs["Value"], em_m1.inputs[0])
    nt.links.new(core_fall.outputs["Result"], em_m1.inputs[1])

    em_m2 = nt.nodes.new("ShaderNodeMath")
    em_m2.operation = "MULTIPLY"
    nt.links.new(em_m1.outputs["Value"], em_m2.inputs[0])
    nt.links.new(edge_mask, em_m2.inputs[1])

    em_mul = nt.nodes.new("ShaderNodeMath")
    em_mul.operation = "MULTIPLY"
    nt.links.new(em_m2.outputs["Value"], em_mul.inputs[0])
    nt.links.new(em_node.outputs[0], em_mul.inputs[1])

    em_ramp = nt.nodes.new("ShaderNodeValToRGB")
    eels = em_ramp.color_ramp.elements
    eels[0].position = 0.0
    eels[0].color = (hot_emit_color[0], hot_emit_color[1], hot_emit_color[2], 1.0)
    eels[1].position = 1.0
    eels[1].color = (cool_emit_color[0], cool_emit_color[1], cool_emit_color[2], 1.0)
    em_mid = eels.new(0.45)
    em_mid.color = (mid_emit_color[0], mid_emit_color[1], mid_emit_color[2], 1.0)
    nt.links.new(cool_node.outputs[0], em_ramp.inputs["Fac"])
    nt.links.new(em_ramp.outputs["Color"], vol.inputs["Emission Color"])
    nt.links.new(em_mul.outputs["Value"], vol.inputs["Emission Strength"])

    nt.links.new(vol.outputs["Volume"], out.inputs["Volume"])
    vol_ob.data.materials.append(mat)
    return vol_ob, dict(w=w_node, spread=spread_node, den=den_node, em=em_node, cool=cool_node, cutoff=cutoff_node)


def _build_carapace_plate_mesh(name: str, rng: random.Random, length: float, width: float, thickness: float):
    """Jagged broken dark olive-charcoal carapace plate with dorsal horn-ridge keel and irregular torn rim."""
    bm = bmesh.new()
    nu = 6
    nv = 4
    curve = rng.uniform(0.35, 0.85)
    top_g = []
    bot_g = []
    for iu in range(nu):
        u = (iu / (nu - 1)) - 0.5
        rt = []
        rb = []
        taper = max(0.26, 1.0 - 0.70 * (2.0 * u) ** 2 + rng.uniform(-0.18, 0.16))
        for iv in range(nv):
            v = (iv / (nv - 1)) - 0.5
            edge = iu in (0, nu - 1) or iv in (0, nv - 1)
            jag = rng.uniform(-0.24, 0.24) if edge else rng.uniform(-0.06, 0.06)
            x = u * length * (1.0 + jag)
            y = v * width * taper * (1.0 + jag)
            keel = max(0.0, 1.0 - abs(v) * 2.5) * thickness * 0.90
            arch = -curve * (y * y + 0.35 * x * x)
            loc_t = thickness * (0.45 if edge else 1.0) * rng.uniform(0.75, 1.25)
            rt.append(bm.verts.new((x, y, arch + loc_t * 0.5 + keel)))
            rb.append(bm.verts.new((x, y, arch - loc_t * 0.5)))
        top_g.append(rt)
        bot_g.append(rb)

    for iu in range(nu - 1):
        for iv in range(nv - 1):
            bm.faces.new((top_g[iu][iv], top_g[iu + 1][iv], top_g[iu + 1][iv + 1], top_g[iu][iv + 1]))
            bm.faces.new((bot_g[iu][iv], bot_g[iu][iv + 1], bot_g[iu + 1][iv + 1], bot_g[iu + 1][iv]))
    for iu in range(nu - 1):
        bm.faces.new((top_g[iu][0], bot_g[iu][0], bot_g[iu + 1][0], top_g[iu + 1][0]))
        bm.faces.new((top_g[iu + 1][-1], bot_g[iu + 1][-1], bot_g[iu][-1], top_g[iu][-1]))
    for iv in range(nv - 1):
        bm.faces.new((top_g[0][iv + 1], bot_g[0][iv + 1], bot_g[0][iv], top_g[0][iv]))
        bm.faces.new((top_g[-1][iv], bot_g[-1][iv], bot_g[-1][iv + 1], top_g[-1][iv + 1]))

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    for poly in me.polygons:
        poly.use_smooth = False
    me.update()
    return me


def _build_shredded_membrane_mesh(name: str, rng: random.Random, length: float, width: float, curl: float):
    """Flat jagged flash-frozen bruised olive-umber ruptured membrane rib strip (angular, never smooth slime)."""
    bm = bmesh.new()
    segs = 7
    rows = []
    for k in range(segs):
        u = k / (segs - 1)
        x = (u - 0.5) * length
        w_loc = width * math.sin(max(0.08, min(0.92, u)) * math.pi) * rng.uniform(0.45, 1.32)
        y_off = curl * math.sin(u * math.pi * 1.35) * length * 0.16
        z_off = 0.032 * math.cos(u * math.pi * 2.1)
        th = 0.012 * (1.0 - 0.45 * abs(u - 0.5))
        v_l = bm.verts.new((x, y_off - w_loc * 0.5, z_off + th))
        v_c = bm.verts.new((x, y_off + rng.uniform(-0.16, 0.16) * w_loc, z_off + th * 1.7))
        v_r = bm.verts.new((x, y_off + w_loc * 0.5, z_off - th))
        rows.append((v_l, v_c, v_r))
    for k in range(segs - 1):
        a0, a1, a2 = rows[k]
        b0, b1, b2 = rows[k + 1]
        bm.faces.new((a0, b0, b1, a1))
        bm.faces.new((a1, b1, b2, a2))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    for poly in me.polygons:
        poly.use_smooth = False
    me.update()
    return me


def _build_frozen_crust_plate_mesh(name: str, rng: random.Random, length: float, width: float, thickness: float):
    """Jagged cleaved frozen bio-bile crust flake with stepped irregular fractured perimeter."""
    bm = bmesh.new()
    n_sides = rng.choice((6, 7, 8, 9))
    top_ring = []
    bot_ring = []
    warp_k = rng.uniform(-0.24, 0.24)
    top_ctr = bm.verts.new((rng.uniform(-0.08, 0.08) * length, rng.uniform(-0.08, 0.08) * width, thickness * 0.65))
    bot_ctr = bm.verts.new((rng.uniform(-0.08, 0.08) * length, rng.uniform(-0.08, 0.08) * width, -thickness * 0.55))

    for k in range(n_sides):
        ang = math.tau * k / n_sides + rng.uniform(-0.24, 0.24)
        notch = rng.uniform(0.44, 0.70) if (k % 3 == 1) else rng.uniform(0.84, 1.26)
        rx = math.cos(ang) * length * 0.5 * notch
        ry = math.sin(ang) * width * 0.5 * notch
        bend_z = warp_k * (rx * rx - 0.5 * ry * ry)
        edge_t = thickness * rng.uniform(0.32, 0.85)
        top_ring.append(bm.verts.new((rx, ry, bend_z + edge_t * 0.5)))
        bot_ring.append(bm.verts.new((rx, ry, bend_z - edge_t * 0.5)))

    for k in range(n_sides):
        kn = (k + 1) % n_sides
        bm.faces.new((top_ctr, top_ring[k], top_ring[kn]))
        bm.faces.new((bot_ctr, bot_ring[kn], bot_ring[k]))
        bm.faces.new((top_ring[k], bot_ring[k], bot_ring[kn], top_ring[kn]))

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bmesh.ops.bevel(
        bm,
        geom=list(bm.edges),
        offset=max(0.0025, thickness * 0.10),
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


def _build_jagged_bio_ice_shard_mesh(name: str, rng: random.Random, length: float, width: float, thickness: float):
    """Craggy, organically-cleaved frozen bio-ice crystal chunk (broad angular cleavage, never a radial line)."""
    bm = bmesh.new()
    n_ring = rng.choice((5, 6, 7))
    half_l = length * 0.5
    tip_a = bm.verts.new((half_l * rng.uniform(0.88, 1.16), rng.uniform(-0.20, 0.20) * width, rng.uniform(-0.14, 0.14) * thickness))
    tip_b = bm.verts.new((-half_l * rng.uniform(0.76, 1.08), rng.uniform(-0.22, 0.22) * width, rng.uniform(-0.14, 0.14) * thickness))

    ring_a = []
    ring_b = []
    for k in range(n_ring):
        ang = math.tau * k / n_ring + rng.uniform(-0.26, 0.26)
        jag_a = rng.uniform(0.56, 1.34)
        jag_b = rng.uniform(0.52, 1.30)
        xa = half_l * rng.uniform(0.14, 0.42)
        xb = -half_l * rng.uniform(0.14, 0.42)
        ring_a.append(bm.verts.new((xa, math.cos(ang) * width * 0.5 * jag_a, math.sin(ang) * thickness * 0.5 * jag_a)))
        ring_b.append(bm.verts.new((xb, math.cos(ang + 0.18) * width * 0.48 * jag_b, math.sin(ang + 0.18) * thickness * 0.48 * jag_b)))

    for k in range(n_ring):
        kn = (k + 1) % n_ring
        bm.faces.new((tip_a, ring_a[k], ring_a[kn]))
        bm.faces.new((ring_a[k], ring_b[k], ring_b[kn], ring_a[kn]))
        bm.faces.new((tip_b, ring_b[kn], ring_b[k]))

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bmesh.ops.bevel(
        bm,
        geom=list(bm.edges),
        offset=max(0.003, min(width, thickness) * 0.09),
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


def _build_frost_chip_mesh(name: str, rng: random.Random, rx: float, ry: float, rz: float):
    """Sharp angular faceted ice-crystal flake chip (flat-shaded irregular bipyramid, NEVER a round droplet)."""
    bm = bmesh.new()
    n_ring = rng.choice((4, 5))
    tip_a = bm.verts.new((rx * rng.uniform(0.95, 1.25), rng.uniform(-0.18, 0.18) * ry, 0.0))
    tip_b = bm.verts.new((-rx * rng.uniform(0.75, 1.10), rng.uniform(-0.18, 0.18) * ry, 0.0))
    ring = []
    for k in range(n_ring):
        ang = math.tau * k / n_ring + rng.uniform(-0.30, 0.30)
        sc = rng.uniform(0.62, 1.32)
        ring.append(bm.verts.new((rng.uniform(-0.22, 0.22) * rx, math.cos(ang) * ry * sc, math.sin(ang) * rz * sc)))
    for k in range(n_ring):
        kn = (k + 1) % n_ring
        bm.faces.new((tip_a, ring[k], ring[kn]))
        bm.faces.new((tip_b, ring[kn], ring[k]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    for poly in me.polygons:
        poly.use_smooth = False
    me.update()
    return me


def _build_rupture_scene_actors(mat_chitin, mat_horn_rib, mat_membrane, mat_cryo_ice, mat_frost_crust):
    """Build persistent animated solids for death_chorus_rupture (zero per-frame mesh churn, zero leaks)."""
    actors = []
    solids = []
    rough_map = {}

    # Three strongly unequal asymmetric rupture vent corridors breaking any circular silhouette.
    corridors = (0.40, 2.36, 4.16)
    corridor_bias = (1.28, 1.06, 0.84)

    # 1. 22 jagged broken dark olive-charcoal carapace plates & 12 dark smoked horn-rib hull splinters.
    for i in range(34):
        sr = random.Random(SEED_RUPTURE + 100 + i)
        is_plate = i < 22
        if i < 27:
            c_idx = i % len(corridors)
            ang = corridors[c_idx] + sr.gauss(0.0, 0.42)
            r_mult = corridor_bias[c_idx]
        else:
            ang = sr.uniform(0.0, math.tau)
            r_mult = sr.uniform(0.68, 1.06)

        if is_plate:
            length = sr.uniform(0.28, 0.56)
            width = length * sr.uniform(0.50, 0.82)
            thick = width * sr.uniform(0.26, 0.40)
            me = _build_carapace_plate_mesh(f"chorus_carapace_{i:02d}", sr, length, width, thick)
            mat = mat_chitin
            r_val = 0.62
        else:
            length = sr.uniform(0.22, 0.42)
            width = length * sr.uniform(0.32, 0.50)
            thick = width * sr.uniform(0.46, 0.74)
            me = common.build_faceted_shard_mesh(
                f"chorus_horn_rib_{i:02d}", sr, length, width, thick, asym=0.46, bevel_width=0.004
            )
            mat = mat_horn_rib
            r_val = 0.58

        ob = bpy.data.objects.new(me.name, me)
        bpy.context.scene.collection.objects.link(ob)
        ob.data.materials.append(mat)

        # Bold opening hull footprint (f00 ~66-74%) expanding safely inside border-free ceiling (r <= 1.44).
        # Keep ~35% tumbling in inner/mid wake (including 6 slow inner core chunks) so f12 never looks hollow.
        if i % 6 == 0:
            start_r = sr.uniform(0.06, 0.24)
            end_r = sr.uniform(0.20, 0.50)
        elif i % 3 == 0:
            start_r = min(0.58, sr.uniform(0.16, 0.48) * r_mult)
            end_r = min(0.92, max(start_r + 0.22, sr.uniform(0.42, 0.82) * r_mult))
        else:
            start_r = min(1.06, sr.uniform(0.46, 0.90) * r_mult)
            end_r = min(1.44, max(start_r + 0.26, sr.uniform(0.96, 1.38) * r_mult))

        # Place hero dark carapace plates proudly at z = +0.18..+0.48 (in front of cryo-vapor mist).
        actors.append(
            dict(
                ob=ob,
                kind="shell",
                ang=ang,
                start_r=start_r,
                end_r=end_r,
                max_r=1.44,
                elev=sr.uniform(0.20, 0.48),
                delay=sr.uniform(0.0, 0.08),
                rot0=(sr.uniform(0.0, math.tau), sr.uniform(0.0, math.tau), sr.uniform(0.0, math.tau)),
                spin=(sr.uniform(-3.6, 3.6), sr.uniform(-3.6, 3.6), sr.uniform(-4.0, 4.0)),
                drag_k=2.45,
                fade_start=0.66,
                fade_floor=0.30,
            )
        )
        solids.append(ob)
        rough_map[ob.name] = r_val

    # 2. 28 jagged vacuum flash-frozen crystalline bio-ice shards & frozen bile-crust plates cracking off the core.
    for k in range(28):
        cr = random.Random(SEED_RUPTURE + 200 + k)
        is_crust = k < 12
        c_idx = k % len(corridors)
        ang = corridors[c_idx] + cr.gauss(0.0, 0.50) if k < 22 else cr.uniform(0.0, math.tau)
        r_mult = corridor_bias[c_idx] if k < 22 else cr.uniform(0.72, 1.08)

        if is_crust:
            length = cr.uniform(0.24, 0.44)
            width = length * cr.uniform(0.52, 0.84)
            thick = length * cr.uniform(0.10, 0.18)
            me = _build_frozen_crust_plate_mesh(f"chorus_frost_crust_{k:02d}", cr, length, width, thick)
            mat = mat_frost_crust
            r_val = 0.24
        else:
            length = cr.uniform(0.20, 0.38)
            width = length * cr.uniform(0.32, 0.54)
            thick = width * cr.uniform(0.44, 0.72)
            me = _build_jagged_bio_ice_shard_mesh(f"chorus_bio_ice_{k:02d}", cr, length, width, thick)
            mat = mat_cryo_ice
            r_val = 0.14

        ob = bpy.data.objects.new(me.name, me)
        bpy.context.scene.collection.objects.link(ob)
        ob.data.materials.append(mat)

        if k % 5 == 0:
            start_r = cr.uniform(0.04, 0.22)
            end_r = cr.uniform(0.18, 0.48)
        elif k % 3 == 0:
            start_r = min(0.48, cr.uniform(0.10, 0.36) * r_mult)
            end_r = min(0.86, max(start_r + 0.24, cr.uniform(0.38, 0.78) * r_mult))
        else:
            start_r = min(0.86, cr.uniform(0.28, 0.72) * r_mult)
            end_r = min(1.46, max(start_r + 0.34, cr.uniform(0.92, 1.40) * r_mult))

        actors.append(
            dict(
                ob=ob,
                kind="ice",
                ang=ang,
                start_r=start_r,
                end_r=end_r,
                max_r=1.46,
                elev=cr.uniform(0.12, 0.44),
                delay=cr.uniform(0.0, 0.08),
                rot0=(cr.uniform(0.0, math.tau), cr.uniform(0.0, math.tau), ang + cr.uniform(-0.5, 0.5)),
                spin=(cr.uniform(-4.4, 4.4), cr.uniform(-4.4, 4.4), cr.uniform(-5.2, 5.2)),
                drag_k=2.30,
                fade_start=0.60,
                fade_floor=0.22,
            )
        )
        solids.append(ob)
        rough_map[ob.name] = r_val

    # 3. 12 dark bruised olive-umber flash-frozen ruptured membrane rib strips.
    for j in range(12):
        mr = random.Random(SEED_RUPTURE + 300 + j)
        c_idx = j % len(corridors)
        ang = corridors[c_idx] + mr.gauss(0.0, 0.46)
        r_mult = corridor_bias[c_idx]
        me = _build_shredded_membrane_mesh(
            f"chorus_membrane_{j:02d}",
            mr,
            length=mr.uniform(0.24, 0.44),
            width=mr.uniform(0.095, 0.175),
            curl=mr.uniform(-0.95, 0.95),
        )
        ob = bpy.data.objects.new(me.name, me)
        bpy.context.scene.collection.objects.link(ob)
        ob.data.materials.append(mat_membrane)
        start_m = min(0.76, mr.uniform(0.22, 0.62) * r_mult)
        end_m = min(1.38, start_m + mr.uniform(0.28, 0.68) * r_mult)
        actors.append(
            dict(
                ob=ob,
                kind="membrane",
                ang=ang,
                start_r=start_m,
                end_r=end_m,
                max_r=1.38,
                elev=mr.uniform(0.14, 0.38),
                delay=0.0,
                rot0=(mr.uniform(-0.65, 0.65), mr.uniform(-0.65, 0.65), mr.uniform(0.0, math.tau)),
                spin=(1.4, -1.2, 0.9),
                drag_k=2.45,
                fade_start=0.58,
                fade_floor=0.20,
            )
        )
        solids.append(ob)
        rough_map[ob.name] = 0.68

    def pose(t: float):
        for a in actors:
            delay = a["delay"]
            u = max(0.0, min(1.0, (t - delay * 0.45) / max(0.2, 1.0 - delay * 0.45)))
            dk = a["drag_k"]
            udrag = (1.0 - math.exp(-dk * u)) / (1.0 - math.exp(-dk))
            rr = min(a["max_r"], a["start_r"] + (a["end_r"] - a["start_r"]) * udrag)
            px, py = _clamp_radial(math.cos(a["ang"]) * rr, math.sin(a["ang"]) * rr, a["max_r"])
            ob = a["ob"]
            ob.location = (px, py, a["elev"] * (0.55 + 0.45 * udrag))
            r0 = a["rot0"]
            sp = a["spin"]
            ob.rotation_euler = (r0[0] + sp[0] * u, r0[1] + sp[1] * u, r0[2] + sp[2] * u)
            fs = a["fade_start"]
            ff = a["fade_floor"]
            late_fade = 1.0 if u < fs else max(ff, 1.0 - ((u - fs) / max(0.05, 1.0 - fs)) ** 1.35 * (1.0 - ff))
            if a["kind"] == "ice":
                sc_k = (0.78 + 0.34 * math.sin(min(1.0, t * 2.4) * math.pi * 0.5)) * late_fade
            else:
                sc_k = (0.84 + 0.24 * min(1.0, t * 2.6)) * late_fade
            sc_k = max(ff, sc_k)
            ob.scale = (sc_k, sc_k, sc_k)

    return solids, rough_map, pose


def _build_ichor_scene_actors(mat_bio_ice, mat_frozen_crust, mat_frosted_husk):
    """Vacuum flash-frozen Chorus bio-bile crystal spray and shatter-plume (ZERO metaballs or liquid droplets).

    5 strongly asymmetric directional pressurized cryo-vent fans ejecting:
    - 34 jagged frozen bile-crust flakes (chorus_bile_crust_XX)
    - 48 sharp faceted translucent bio-ice shards (chorus_ice_shard_XX)
    - 24 dark smoked olive-charcoal spore-husk fragments (chorus_spore_husk_XX)
    - 60 granular angular flat-shaded frost-crystal chips (chorus_frost_chip_XX)
    """
    actors = []
    solids = []
    rough_map = {}

    # Strongly asymmetric directional cryo-vent blowout (dominant ENE fan, sweeping WSW jet, jagged NNW spur,
    # tight SE counter-jet, plus central core rupture -- breaks any 4-way clover or ring symmetry completely!).
    # (base_angle, swirl_bend, reach_bias, origin_xy)
    jet_specs = (
        (0.26, 0.28, 1.34, (0.10, 0.04)),
        (0.62, 0.16, 1.18, (0.06, 0.08)),
        (2.48, -0.34, 1.08, (-0.08, 0.06)),
        (3.52, -0.26, 1.28, (-0.10, -0.06)),
        (5.12, 0.24, 0.88, (0.04, -0.06)),
    )

    # 1. 34 jagged cleaved frozen bile-crust flakes along pressurized fracture fans.
    for i in range(34):
        sr = random.Random(SEED_ICHOR + 100 + i)
        j_idx = i % len(jet_specs)
        base_a, bend, bias, o_xy = jet_specs[j_idx]
        ang = base_a + sr.gauss(0.0, 0.26) if i < 29 else sr.uniform(0.0, math.tau)
        rb = bias if i < 29 else sr.uniform(0.58, 0.94)

        is_hero = i < 15
        length = sr.uniform(0.26, 0.44) if is_hero else sr.uniform(0.15, 0.28)
        width = length * sr.uniform(0.46, 0.78)
        thick = length * sr.uniform(0.11, 0.19)
        me = _build_frozen_crust_plate_mesh(f"chorus_bile_crust_{i:02d}", sr, length, width, thick)
        ob = bpy.data.objects.new(me.name, me)
        bpy.context.scene.collection.objects.link(ob)
        ob.data.materials.append(mat_frozen_crust)

        # Keep central core + mid shatter wake richly populated (never a hollow cross or donut!).
        if i % 5 == 0:
            start_r = sr.uniform(0.02, 0.18)
            end_r = sr.uniform(0.16, 0.46)
        elif i % 3 == 0:
            start_r = sr.uniform(0.10, 0.36)
            end_r = min(0.90, sr.uniform(0.38, 0.84) * rb)
        else:
            start_r = sr.uniform(0.24, 0.64)
            end_r = min(1.48, sr.uniform(0.88, 1.44) * rb)

        actors.append(
            dict(
                ob=ob,
                kind="crust",
                ang=ang,
                bend=bend * sr.uniform(0.40, 1.05),
                origin=o_xy,
                start_r=start_r,
                end_r=end_r,
                max_r=1.48,
                elev=sr.uniform(0.14, 0.42),
                delay=sr.uniform(0.0, 0.10),
                rot0=(sr.uniform(-0.7, 0.7), sr.uniform(-0.7, 0.7), ang + sr.uniform(-0.5, 0.5)),
                spin=(sr.uniform(-4.2, 4.2), sr.uniform(-4.2, 4.2), sr.uniform(-4.8, 4.8)),
                drag_k=2.25,
                fade_start=0.60,
                fade_floor=0.22,
                base_scale=1.0,
            )
        )
        solids.append(ob)
        rough_map[ob.name] = 0.24

    # 2. 48 sharp faceted translucent bio-ice shards bursting in directional spray fans.
    for i in range(48):
        sr = random.Random(SEED_ICHOR + 300 + i)
        j_idx = i % len(jet_specs)
        base_a, bend, bias, o_xy = jet_specs[j_idx]
        ang = base_a + sr.gauss(0.0, 0.28) if i < 40 else sr.uniform(0.0, math.tau)
        rb = bias if i < 40 else sr.uniform(0.60, 0.98)

        is_hero = i < 18
        length = sr.uniform(0.28, 0.48) if is_hero else sr.uniform(0.15, 0.30)
        # Sharper crystalline splinter ratio (still solid 3D faceted ice chunks, never thin 1px spark needles).
        width = length * sr.uniform(0.26, 0.48)
        thick = width * sr.uniform(0.46, 0.78)
        me = _build_jagged_bio_ice_shard_mesh(f"chorus_ice_shard_{i:02d}", sr, length, width, thick)
        ob = bpy.data.objects.new(me.name, me)
        bpy.context.scene.collection.objects.link(ob)
        ob.data.materials.append(mat_bio_ice)

        if i % 5 == 0:
            start_r = sr.uniform(0.02, 0.20)
            end_r = sr.uniform(0.18, 0.52)
        elif i % 3 == 0:
            start_r = sr.uniform(0.10, 0.36)
            end_r = min(0.92, sr.uniform(0.36, 0.86) * rb)
        else:
            start_r = sr.uniform(0.26, 0.68)
            end_r = min(1.52, sr.uniform(0.88, 1.46) * rb)

        actors.append(
            dict(
                ob=ob,
                kind="shard",
                ang=ang,
                bend=bend * sr.uniform(0.35, 1.10),
                origin=o_xy,
                start_r=start_r,
                end_r=end_r,
                max_r=1.52,
                elev=sr.uniform(0.16, 0.48),
                delay=sr.uniform(0.0, 0.12),
                rot0=(sr.uniform(0.0, math.tau), sr.uniform(0.0, math.tau), ang + sr.uniform(-0.35, 0.35)),
                spin=(sr.uniform(-5.0, 5.0), sr.uniform(-5.0, 5.0), sr.uniform(-5.8, 5.8)),
                drag_k=2.15,
                fade_start=0.62,
                fade_floor=0.22,
                base_scale=1.0,
            )
        )
        solids.append(ob)
        rough_map[ob.name] = 0.14

    # 3. 24 dark weathered olive-charcoal & smoked umber-horn spore-husk fragments anchoring crisp dark contrast.
    for i in range(24):
        sr = random.Random(SEED_ICHOR + 500 + i)
        j_idx = i % len(jet_specs)
        base_a, bend, bias, o_xy = jet_specs[j_idx]
        ang = base_a + sr.gauss(0.0, 0.34) if i < 19 else sr.uniform(0.0, math.tau)
        rb = bias if i < 19 else sr.uniform(0.62, 0.96)

        length = sr.uniform(0.22, 0.40)
        width = length * sr.uniform(0.46, 0.78)
        thick = width * sr.uniform(0.26, 0.42)
        me = _build_carapace_plate_mesh(f"chorus_spore_husk_{i:02d}", sr, length, width, thick)
        ob = bpy.data.objects.new(me.name, me)
        bpy.context.scene.collection.objects.link(ob)
        ob.data.materials.append(mat_frosted_husk)

        start_r = sr.uniform(0.14, 0.48)
        end_r = min(1.38, sr.uniform(0.44, 1.30) * rb)

        actors.append(
            dict(
                ob=ob,
                kind="husk",
                ang=ang,
                bend=bend * sr.uniform(0.20, 0.70),
                origin=o_xy,
                start_r=start_r,
                end_r=end_r,
                max_r=1.38,
                elev=sr.uniform(0.22, 0.48),
                delay=sr.uniform(0.0, 0.08),
                rot0=(sr.uniform(0.0, math.tau), sr.uniform(0.0, math.tau), sr.uniform(0.0, math.tau)),
                spin=(sr.uniform(-3.8, 3.8), sr.uniform(-3.8, 3.8), sr.uniform(-4.4, 4.4)),
                drag_k=2.35,
                fade_start=0.66,
                fade_floor=0.28,
                base_scale=1.0,
            )
        )
        solids.append(ob)
        rough_map[ob.name] = 0.64

    # 4. 60 granular angular flat-shaded crystalline frost chips (3 shapes x 2 materials -> 6 clean 1-slot meshes).
    chip_shapes = (
        ("chorus_chip_wedge", SEED_ICHOR + 701, 1.45, 0.78, 0.46),
        ("chorus_chip_flake", SEED_ICHOR + 702, 1.28, 0.96, 0.34),
        ("chorus_chip_chunk", SEED_ICHOR + 703, 1.18, 0.84, 0.62),
    )
    chip_meshes: dict[tuple[int, str], bpy.types.Mesh] = {}
    for c_idx in range(60):
        cr = random.Random(SEED_ICHOR + 800 + c_idx)
        j_idx = c_idx % len(jet_specs)
        base_a, bend, bias, o_xy = jet_specs[j_idx]
        ang = base_a + cr.gauss(0.0, 0.34) if c_idx < 48 else cr.uniform(0.0, math.tau)
        rb = bias if c_idx < 48 else cr.uniform(0.64, 1.02)

        shape_idx = c_idx % len(chip_shapes)
        use_crust = (c_idx % 3 == 0)
        mat_tag = "crust" if use_crust else "ice"
        mesh_key = (shape_idx, mat_tag)
        tmpl = chip_meshes.get(mesh_key)
        if tmpl is None:
            cname, cseed, rx, ry, rz = chip_shapes[shape_idx]
            tmpl = _build_frost_chip_mesh(f"{cname}_{mat_tag}", random.Random(cseed), rx, ry, rz)
            tmpl.materials.append(mat_frozen_crust if use_crust else mat_bio_ice)
            chip_meshes[mesh_key] = tmpl

        ob = bpy.data.objects.new(f"chorus_frost_chip_{c_idx:03d}", tmpl)
        bpy.context.scene.collection.objects.link(ob)

        start_r = cr.uniform(0.14, 0.50)
        end_r = min(1.52, (cr.uniform(0.28, 0.86) if (c_idx % 3 == 0) else cr.uniform(0.76, 1.48)) * rb)
        rad = cr.uniform(0.034, 0.072)

        actors.append(
            dict(
                ob=ob,
                kind="chip",
                ang=ang,
                bend=bend * cr.uniform(0.35, 1.15),
                origin=o_xy,
                start_r=start_r,
                end_r=end_r,
                max_r=1.52,
                elev=cr.uniform(0.14, 0.44),
                delay=cr.uniform(0.0, 0.14),
                rot0=(cr.uniform(0.0, math.tau), cr.uniform(0.0, math.tau), cr.uniform(0.0, math.tau)),
                spin=(cr.uniform(-7.5, 7.5), cr.uniform(-7.5, 7.5), cr.uniform(-8.0, 8.0)),
                drag_k=2.05,
                fade_start=0.58,
                fade_floor=0.22,
                base_scale=rad,
            )
        )
        solids.append(ob)
        rough_map[ob.name] = 0.24 if use_crust else 0.14

    def pose(t: float):
        for a in actors:
            delay = a["delay"]
            u = max(0.0, min(1.0, (t - delay * 0.45) / max(0.2, 1.0 - delay * 0.45)))
            dk = a["drag_k"]
            udrag = (1.0 - math.exp(-dk * u)) / (1.0 - math.exp(-dk))
            rr = min(a["max_r"], a["start_r"] + (a["end_r"] - a["start_r"]) * udrag)
            cur_a = a["ang"] + a["bend"] * (0.35 + 0.65 * udrag) * udrag
            ox, oy = a["origin"]
            px, py = _clamp_radial(ox + math.cos(cur_a) * rr, oy + math.sin(cur_a) * rr, a["max_r"])
            ob = a["ob"]
            ob.location = (px, py, a["elev"] * (0.55 + 0.45 * udrag))
            r0 = a["rot0"]
            sp = a["spin"]
            ob.rotation_euler = (r0[0] + sp[0] * u, r0[1] + sp[1] * u, r0[2] + sp[2] * u)
            fs = a["fade_start"]
            ff = a["fade_floor"]
            late_fade = 1.0 if u < fs else max(ff, 1.0 - ((u - fs) / max(0.05, 1.0 - fs)) ** 1.30 * (1.0 - ff))
            pop = 0.78 + 0.30 * math.sin(min(1.0, t * 2.5) * math.pi * 0.5)
            sc = max(ff * a["base_scale"], a["base_scale"] * pop * late_fade)
            ob.scale = (sc, sc, sc)

    return solids, rough_map, pose


def _setup_chorus_lights(sc):
    """Balanced dark-carapace key + grazing chartreuse rim + strong crystal backlight from beneath (zero red, zero green wash)."""
    # Neutral warm-space key so dark smoked charcoal-olive carapace reads as dark armor, never green lettuce.
    l_key = common.add_area_light(sc, "chorus_space_key", (-3.0, 2.8, 4.6), energy=620.0, size=2.0, color=(0.98, 0.96, 0.88))
    # Low-angle grazing chartreuse rim catching cleaved crystal edges and outer cryo-vapor ridges.
    l_rim = common.add_area_light(sc, "chorus_bile_rim", (3.6, -2.2, 1.3), energy=920.0, size=2.2, color=(0.56, 0.94, 0.08))
    # Restrained dark-olive fill keeping shadow contrast crisp.
    l_fill = common.add_area_light(sc, "chorus_olive_fill", (-1.0, -3.4, 2.8), energy=260.0, size=3.4, color=(0.60, 0.68, 0.32))
    # Angled chartreuse backlight from beneath-side so translucent bio-ice facets show dramatic dark-to-bright depth gradients
    # while dark charcoal-olive carapace silhouettes stay opaque dark!
    l_back = common.add_area_light(sc, "chorus_cryo_back", (-1.5, -1.2, -2.5), energy=1320.0, size=2.8, color=(0.54, 0.94, 0.06))
    # Sharp tight glint pin for crystalline specular facet pops.
    l_spec = common.add_point_light(sc, "chorus_glint_pin", (-1.3, 1.5, 3.8), energy=560.0, radius=0.07, color=(0.94, 1.0, 0.80))
    # Internal breach flash-boil core light tucked beneath the tearing carapace plates.
    l_core = common.add_point_light(sc, "chorus_breach_core", (-0.04, 0.04, 0.02), energy=560.0, radius=0.26, color=(0.58, 0.94, 0.06))
    lights = [l_key, l_rim, l_fill, l_back, l_spec, l_core]
    for lo in lights:
        lo.visible_camera = False
    return lights


def build_scene_for_inspection(asset_key: str = ASSET_RUPTURE, cpu_fast: bool = False):
    sc = common.reset_scene(frame_end=16)
    common.setup_ortho_camera(sc)
    common.setup_world(sc, color=(0.010, 0.014, 0.007), strength=0.10)
    lights = _setup_chorus_lights(sc)

    if asset_key == ASSET_RUPTURE:
        vol_ob, vol_ctrl = _build_sublimation_plume_volume(
            "chorus_rupture_sublimation_vol",
            seed_offset=2.3,
            # Asymmetric rupture breach plumes aligned with the 3 fracture corridors + dense explosive core heart.
            lobe_specs=[
                ((-0.02, 0.04, 0.0), 1.02),
                ((0.64, 0.24, 0.02), 0.86),
                ((-0.52, 0.44, -0.02), 0.80),
                ((-0.36, -0.56, 0.02), 0.78),
                ((0.44, -0.32, -0.02), 0.66),
                ((-0.68, -0.06, 0.0), 0.60),
            ],
            outer_color=(0.20, 0.34, 0.030),
            mid_color=(0.048, 0.098, 0.012),
            hot_emit_color=BILE_GLOW_HOT,
            mid_emit_color=BILE_GLOW_FROST,
            cool_emit_color=BILE_RECESS_COOL,
            den_base=10.8,
            emit_base=32.0,
            edge_start=1.28,
            edge_end=1.66,
            core_radius=0.86,
            billow_min=0.39,
            z_center=-0.22,
            z_half=0.46,
        )
        # Dark smoked charcoal-olive & weathered umber-horn carapace plates (ZERO white/ivory bone, ZERO green wash).
        mat_chitin = _make_chitin_frost_material(
            "chorus_chitin_mat",
            dark_color=(0.007, 0.006, 0.004),
            mid_color=(0.018, 0.015, 0.008),
            accent_color=(0.044, 0.034, 0.014),
            edge_frost_color=(0.078, 0.062, 0.024),
            subsurface_weight=0.0,
            roughness=0.62,
            coat_weight=0.06,
            coat_roughness=0.34,
            bump_scale=18.0,
            bump_strength=0.64,
        )
        # Dark smoked obsidian-olive & burnt umber-horn structural rib splinters (strictly dark low-value, ZERO white bone).
        mat_horn_rib = _make_chitin_frost_material(
            "chorus_horn_rib_mat",
            dark_color=(0.010, 0.009, 0.005),
            mid_color=(0.026, 0.021, 0.010),
            accent_color=(0.056, 0.044, 0.018),
            edge_frost_color=(0.095, 0.076, 0.028),
            subsurface_weight=0.0,
            roughness=0.58,
            coat_weight=0.08,
            coat_roughness=0.32,
            bump_scale=20.0,
            bump_strength=0.56,
        )
        # Dark bruised olive-umber ruptured membrane ribs (ZERO red/crimson flesh, ZERO pale bone).
        mat_membrane = _make_chitin_frost_material(
            "chorus_membrane_mat",
            dark_color=(0.009, 0.011, 0.005),
            mid_color=(0.022, 0.024, 0.009),
            accent_color=(0.042, 0.042, 0.015),
            edge_frost_color=(0.068, 0.082, 0.022),
            subsurface_weight=0.0,
            roughness=0.68,
            coat_weight=0.06,
            coat_roughness=0.34,
            bump_scale=16.0,
            bump_strength=0.48,
            stretch=(0.25, 1.0, 1.0),
        )
        # High-contrast translucent dark-olive-to-chartreuse vacuum flash-frozen bio-ice shards.
        mat_cryo_ice, ice_vein_gain = _make_frozen_bio_ice_material(
            "chorus_cryo_ice_mat",
            deep_color=(0.016, 0.042, 0.003),
            mid_color=(0.078, 0.195, 0.010),
            frost_color=(0.24, 0.48, 0.032),
            rim_color=(0.50, 0.80, 0.08),
            absorb_color=(0.06, 0.34, 0.008),
            absorb_density=6.4,
            transmission=0.74,
            subsurface_weight=0.06,
            roughness_lo=0.06,
            roughness_hi=0.22,
            coat_weight=0.94,
            coat_roughness=0.030,
            vein_scale=9.5,
            vein_width=0.048,
            vein_emit_base=2.8,
            bump_strength=0.34,
        )
        # Jagged frozen acid-chartreuse bio-bile crust plates (deep green crystal interior + bright chartreuse fracture rims).
        mat_frost_crust, crust_vein_gain = _make_frozen_bio_ice_material(
            "chorus_frost_crust_mat",
            deep_color=(0.024, 0.056, 0.005),
            mid_color=(0.11, 0.24, 0.016),
            frost_color=(0.30, 0.54, 0.045),
            rim_color=(0.54, 0.84, 0.10),
            absorb_color=(0.10, 0.38, 0.012),
            absorb_density=7.0,
            transmission=0.40,
            subsurface_weight=0.10,
            roughness_lo=0.16,
            roughness_hi=0.34,
            coat_weight=0.76,
            coat_roughness=0.062,
            vein_scale=11.0,
            vein_width=0.044,
            vein_emit_base=2.1,
            bump_strength=0.44,
        )
        solids, rough_map, pose_actors = _build_rupture_scene_actors(
            mat_chitin, mat_horn_rib, mat_membrane, mat_cryo_ice, mat_frost_crust
        )
        materials = (mat_chitin, mat_horn_rib, mat_membrane, mat_cryo_ice, mat_frost_crust)
        vein_gains = (ice_vein_gain, crust_vein_gain)
    else:
        vol_ob, vol_ctrl = _build_sublimation_plume_volume(
            "chorus_ichor_frost_vapor",
            seed_offset=6.1,
            # Directional pressurized cryo-vapor streams aligned with the asymmetric ENE/WSW/NNW spray fans.
            lobe_specs=[
                ((0.02, 0.02, 0.0), 0.84),
                ((0.72, 0.20, 0.02), 0.78),
                ((0.50, 0.44, -0.02), 0.68),
                ((-0.54, 0.38, 0.02), 0.68),
                ((-0.64, -0.26, -0.02), 0.76),
                ((0.26, -0.46, 0.0), 0.54),
            ],
            outer_color=(0.22, 0.38, 0.034),
            mid_color=(0.052, 0.112, 0.012),
            hot_emit_color=BILE_GLOW_HOT,
            mid_emit_color=BILE_GLOW_FROST,
            cool_emit_color=BILE_RECESS_COOL,
            den_base=8.8,
            emit_base=24.0,
            edge_start=1.24,
            edge_end=1.62,
            core_radius=0.76,
            billow_min=0.38,
            z_center=-0.22,
            z_half=0.44,
        )
        # Sharp faceted translucent dark-emerald-to-chartreuse crystalline bio-ice shards with glowing internal veins.
        mat_bio_ice, ice_vein_gain = _make_frozen_bio_ice_material(
            "chorus_bio_ice_mat",
            deep_color=(0.010, 0.030, 0.002),
            mid_color=(0.055, 0.155, 0.008),
            frost_color=(0.20, 0.44, 0.024),
            rim_color=(0.48, 0.82, 0.06),
            absorb_color=(0.05, 0.30, 0.006),
            absorb_density=7.2,
            transmission=0.78,
            subsurface_weight=0.03,
            roughness_lo=0.050,
            roughness_hi=0.19,
            coat_weight=0.96,
            coat_roughness=0.026,
            vein_scale=9.5,
            vein_width=0.040,
            vein_emit_base=2.4,
            bump_strength=0.36,
        )
        # Jagged frozen acid-chartreuse bile-crust flakes (deep toxic olive crystal crust + sharp glowing fracture lines).
        mat_frozen_crust, crust_vein_gain = _make_frozen_bio_ice_material(
            "chorus_frozen_crust_mat",
            deep_color=(0.016, 0.042, 0.004),
            mid_color=(0.075, 0.185, 0.012),
            frost_color=(0.24, 0.46, 0.032),
            rim_color=(0.48, 0.78, 0.07),
            absorb_color=(0.08, 0.34, 0.010),
            absorb_density=7.8,
            transmission=0.38,
            subsurface_weight=0.06,
            roughness_lo=0.15,
            roughness_hi=0.34,
            coat_weight=0.76,
            coat_roughness=0.060,
            vein_scale=11.0,
            vein_width=0.038,
            vein_emit_base=1.65,
            bump_strength=0.46,
        )
        # Dark smoked olive-charcoal & burnt umber-horn spore-husk fragments (strictly dark low-value, ZERO white bone).
        mat_frosted_husk = _make_chitin_frost_material(
            "chorus_frosted_husk_mat",
            dark_color=(0.008, 0.008, 0.004),
            mid_color=(0.022, 0.019, 0.009),
            accent_color=(0.048, 0.039, 0.016),
            edge_frost_color=(0.085, 0.098, 0.026),
            subsurface_weight=0.0,
            roughness=0.64,
            coat_weight=0.08,
            coat_roughness=0.32,
            bump_scale=19.0,
            bump_strength=0.60,
        )
        solids, rough_map, pose_actors = _build_ichor_scene_actors(
            mat_bio_ice, mat_frozen_crust, mat_frosted_husk
        )
        materials = (mat_bio_ice, mat_frozen_crust, mat_frosted_husk)
        vein_gains = (ice_vein_gain, crust_vein_gain)

    state = {"solids": solids, "rough_map": rough_map}

    def pose_frame(i: int):
        t = i / 15.0
        pose_actors(t)
        # Taper overhead neutral key and glint lights as the breach flash dissipates so late-frame
        # dark carapace chunks stay dark weathered charcoal-olive rather than catching pale specular wash.
        lights[0].data.energy = 620.0 * (1.0 - 0.55 * (t ** 1.3))
        lights[4].data.energy = 560.0 * (1.0 - 0.50 * (t ** 1.3))
        if asset_key == ASSET_RUPTURE:
            # Wide asymmetric opening breach envelope (f00 ~66-74% framing) expanding safely inside border-free ceiling.
            vol_ctrl["spread"].outputs[0].default_value = 1.06 + 0.32 * (1.0 - (1.0 - t) ** 1.85)
            env_den = math.sin(min(1.0, t * 1.08 + 0.26) * math.pi)
            vol_ctrl["den"].outputs[0].default_value = max(
                0.08, 11.2 * (0.34 + 0.66 * max(0.0, env_den)) * max(0.015, 1.0 - 0.985 * (t ** 1.75))
            )
            # Raise billow cutoff late so sublimating mist shreds cleanly into crisp wisps instead of faint grain.
            vol_ctrl["cutoff"].outputs[0].default_value = 0.39 + 0.22 * (t ** 1.6)
            vol_ctrl["em"].outputs[0].default_value = max(0.06, 34.0 * math.exp(-2.85 * t))
            vol_ctrl["cool"].outputs[0].default_value = min(1.0, t * 1.15)
            vol_ctrl["w"].outputs[0].default_value = 2.3 + t * 5.0
            # Bio-ice fracture veins glow intensely on rupture impact (f00..f04) and freeze cold by f11..f15.
            vein_gains[0].outputs[0].default_value = max(0.45, 2.75 * math.exp(-1.80 * t))
            vein_gains[1].outputs[0].default_value = max(0.32, 1.95 * math.exp(-1.90 * t))
            lights[-1].data.energy = max(18.0, 740.0 * math.exp(-2.70 * t))
            lights[-1].data.color = (0.58, 0.94, 0.06)
        else:
            # Pressurized directional cryo-vapor plume flash-boiling early, then sublimating cleanly by f14..f15.
            vol_ctrl["spread"].outputs[0].default_value = 0.84 + 0.50 * (1.0 - (1.0 - t) ** 1.75)
            env_den = math.sin(min(1.0, t * 1.15 + 0.22) * math.pi)
            vol_ctrl["den"].outputs[0].default_value = max(
                0.06, 9.2 * (0.32 + 0.68 * max(0.0, env_den)) * max(0.012, 1.0 - 0.988 * (t ** 1.60))
            )
            vol_ctrl["cutoff"].outputs[0].default_value = 0.38 + 0.24 * (t ** 1.5)
            vol_ctrl["em"].outputs[0].default_value = max(0.04, 24.0 * math.exp(-2.80 * t))
            vol_ctrl["cool"].outputs[0].default_value = min(1.0, t * 1.20)
            vol_ctrl["w"].outputs[0].default_value = 6.1 + t * 4.4
            vein_gains[0].outputs[0].default_value = max(0.45, 2.55 * math.exp(-1.75 * t))
            vein_gains[1].outputs[0].default_value = max(0.30, 1.70 * math.exp(-1.85 * t))
            lights[-1].data.energy = max(18.0, 620.0 * math.exp(-2.75 * t))
            lights[-1].data.color = (0.58, 0.94, 0.06)

    pose_frame(4)
    return dict(
        scene=sc,
        volume_objects=[vol_ob],
        lights=lights,
        materials=materials,
        state=state,
        pose=pose_frame,
    )


def run(
    asset_key: str,
    out_dir: pathlib.Path,
    *,
    phase: str = "all",
    tile: int = 512,
    samples: int = 64,
    resolution: int = 0,
    cpu: bool = False,
    frame_indices: list[int] | None = None,
) -> dict:
    if asset_key not in (ASSET_RUPTURE, ASSET_ICHOR):
        raise ValueError(f"Unsupported Chorus asset: {asset_key}")
    spec = ASSETS[asset_key]
    if phase == "sim":
        return dict(asset=asset_key, faction_id=spec["faction_id"], phase="sim", skipped="cycles_3d_cryo_bio")

    t0 = time.monotonic()
    folder = out_dir / ASSET_KEY_SAFE(asset_key)
    folder.mkdir(parents=True, exist_ok=True)
    ctx = build_scene_for_inspection(asset_key=asset_key, cpu_fast=cpu)
    sc = ctx["scene"]
    seed = SEED_RUPTURE if asset_key == ASSET_RUPTURE else SEED_ICHOR
    backend, devices = common.setup_cycles(
        sc,
        tile,
        cpu=cpu,
        samples=samples,
        denoise=spec["use_denoising"],
        max_bounces=8,
        glossy_bounces=4,
        transmission_bounces=8,
        volume_bounces=2,
        volume_step_rate=0.25,
        seed=seed,
    )
    # Keep translucent frozen bio-ice silhouettes opaque in alpha so dark olive-chartreuse shards read cleanly over space.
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
            solid_objects=ctx["state"]["solids"],
            volume_objects=ctx["volume_objects"],
            roughness_by_obj=ctx["state"]["rough_map"],
        )
    render_seconds = time.monotonic() - rt0

    mode = "cpu-selftest" if cpu else f"{backend.lower()}-full"
    print(f"BAKE_DONE {asset_key} mode={mode} backend={backend} tile={tile} render={render_seconds:.1f}s", flush=True)
    return dict(
        asset=asset_key,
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


def ASSET_KEY_SAFE(asset_key: str) -> str:
    return asset_key
