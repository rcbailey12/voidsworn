"""Cycles builders for shield_impact_ripple and shield_break_shatter (Issue 3569 / 3563 Run 2).

6. shield_impact_ripple:
   Luminous translucent sci-fi energy-shield deflection impact: vivid ice-cyan/electric-teal
   splash at impact (f00..f03) propagating outward across a subtly curved, faceted refractive
   hexagonal energy lattice with shimmering electric-cyan-white -> teal-cerulean -> translucent
   sapphire ripple crests, crackling tangential surface arcs skimming the dome, and clean organic
   hex-lattice fadeout (f10..f15, ZERO wavy cookie-cutter rings, ZERO flat grey bullseye!).
7. shield_break_shatter:
   Real 3D crystalline energy-shield overload shatter: ~32 thick, beveled, varied-size irregular
   fractured polygonal/hexagonal energy-glass shards tumbling in 3D space with bright electric-cyan
   fractured Fresnel edges, darker translucent deep-sapphire/teal crystal interiors, specular glint,
   bold two-layer high-voltage cyan-white overload lightning arcs, and a dispersing luminous ionized
   mist burst (ZERO flat #FFFFFF paper hexagons, ZERO 1px spiderweb hairlines!).
"""

import math
from pathlib import Path
import random
import time

import bpy
from mathutils import Euler, Vector

from . import common as C
from .specs import ASSET_SPECS, FRAMES


def _ease_out(u, k=3.0):
    return (1.0 - math.exp(-k * u)) / (1.0 - math.exp(-k))


def _lerp_rgb(c0, c1, t):
    k = max(0.0, min(1.0, float(t)))
    return (
        c0[0] * (1.0 - k) + c1[0] * k,
        c0[1] * (1.0 - k) + c1[1] * k,
        c0[2] * (1.0 - k) + c1[2] * k,
    )


def _dome_z(r, max_r=1.56, apex=0.46):
    """Smooth spherical-cap dome height at XY radius r."""
    q = min(1.0, (r / max(max_r, 1e-4)) ** 2)
    return float(apex * (1.0 - q))


def _add_curved_shield_dome(scene, name, radius, wave_r, wave_amp, rings=28, segs=64, mat=None):
    """Build a subtly curved 3D spherical-cap shield dome with traveling deflection crest displacement."""
    verts = [(0.0, 0.0, _dome_z(0.0, radius, 0.46) + wave_amp * math.exp(-((0.0 - wave_r) / 0.24) ** 2))]
    for ri in range(1, rings + 1):
        rf = ri / float(rings)
        r = rf * radius
        base_z = _dome_z(r, radius, 0.46)
        crest = wave_amp * math.exp(-((r - wave_r) / 0.24) ** 2) * (1.0 - 0.55 * rf * rf)
        for si in range(segs):
            a = (si / float(segs)) * math.tau
            verts.append((math.cos(a) * r, math.sin(a) * r, base_z + crest))
    faces = []
    for si in range(segs):
        s2 = (si + 1) % segs
        faces.append((0, 1 + si, 1 + s2))
    for ri in range(1, rings):
        row0 = 1 + (ri - 1) * segs
        row1 = 1 + ri * segs
        for si in range(segs):
            s2 = (si + 1) % segs
            faces.append((row0 + si, row1 + si, row1 + s2, row0 + s2))
    return C.add_mesh_object(scene, name, verts, faces, mat=mat, smooth=True)


def _build_exact_hex_grid_nodes(nt, xy_vec_socket, hex_scale=3.8):
    """Add Blender shader nodes computing exact hexagonal cell edge distance d_hex in [0, 0.5] and per-hex noise.

    Returns (d_hex_socket, cell_shimmer_socket) where d_hex == 0.5 exactly on all 6 edges of each hexagon
    and cell_shimmer is a stable random scalar in [0, 1] constant inside each hexagonal cell.
    """
    sqrt3 = math.sqrt(3.0)
    half_s3 = sqrt3 * 0.5

    # p = xy * hex_scale + positive lattice shift so Blender MODULO (C fmod) is strictly positive in ALL 4 quadrants!
    p_sc = nt.nodes.new("ShaderNodeVectorMath")
    p_sc.operation = "SCALE"
    p_sc.inputs["Scale"].default_value = float(hex_scale)
    nt.links.new(xy_vec_socket, p_sc.inputs[0])

    # Shift by exact integer multiple of (1.0, sqrt3) -> (60.0, 60.0 * sqrt3, 0.0)
    p_pos = nt.nodes.new("ShaderNodeVectorMath")
    p_pos.operation = "ADD"
    p_pos.inputs[1].default_value = (60.0, 60.0 * sqrt3, 0.0)
    nt.links.new(p_sc.outputs["Vector"], p_pos.inputs[0])

    # Lattice period r = (1.0, sqrt3, 1.0), half period h = (0.5, sqrt3/2, 0.0)
    # Lattice A: a = mod(p_pos, r) - h
    mod_a = nt.nodes.new("ShaderNodeVectorMath")
    mod_a.operation = "MODULO"
    mod_a.inputs[1].default_value = (1.0, sqrt3, 1.0)
    nt.links.new(p_pos.outputs["Vector"], mod_a.inputs[0])

    a_vec = nt.nodes.new("ShaderNodeVectorMath")
    a_vec.operation = "SUBTRACT"
    a_vec.inputs[1].default_value = (0.5, half_s3, 0.0)
    nt.links.new(mod_a.outputs["Vector"], a_vec.inputs[0])

    # Lattice B: b = mod(p_pos + h, r) - h
    p_shift = nt.nodes.new("ShaderNodeVectorMath")
    p_shift.operation = "ADD"
    p_shift.inputs[1].default_value = (0.5, half_s3, 0.0)
    nt.links.new(p_pos.outputs["Vector"], p_shift.inputs[0])

    mod_b = nt.nodes.new("ShaderNodeVectorMath")
    mod_b.operation = "MODULO"
    mod_b.inputs[1].default_value = (1.0, sqrt3, 1.0)
    nt.links.new(p_shift.outputs["Vector"], mod_b.inputs[0])

    b_vec = nt.nodes.new("ShaderNodeVectorMath")
    b_vec.operation = "SUBTRACT"
    b_vec.inputs[1].default_value = (0.5, half_s3, 0.0)
    nt.links.new(mod_b.outputs["Vector"], b_vec.inputs[0])

    # Compare squared lengths dot(a, a) vs dot(b, b)
    da2 = nt.nodes.new("ShaderNodeVectorMath")
    da2.operation = "DOT_PRODUCT"
    nt.links.new(a_vec.outputs["Vector"], da2.inputs[0])
    nt.links.new(a_vec.outputs["Vector"], da2.inputs[1])

    db2 = nt.nodes.new("ShaderNodeVectorMath")
    db2.operation = "DOT_PRODUCT"
    nt.links.new(b_vec.outputs["Vector"], db2.inputs[0])
    nt.links.new(b_vec.outputs["Vector"], db2.inputs[1])

    # pick_b = 1.0 if dot(b,b) < dot(a,a) else 0.0
    pick_b = nt.nodes.new("ShaderNodeMath")
    pick_b.operation = "LESS_THAN"
    nt.links.new(db2.outputs["Value"], pick_b.inputs[0])
    nt.links.new(da2.outputs["Value"], pick_b.inputs[1])

    # gv = a * (1 - pick_b) + b * pick_b
    inv_pb = nt.nodes.new("ShaderNodeMath")
    inv_pb.operation = "SUBTRACT"
    inv_pb.inputs[0].default_value = 1.0
    nt.links.new(pick_b.outputs[0], inv_pb.inputs[1])

    a_part = nt.nodes.new("ShaderNodeVectorMath")
    a_part.operation = "SCALE"
    nt.links.new(a_vec.outputs["Vector"], a_part.inputs[0])
    nt.links.new(inv_pb.outputs[0], a_part.inputs["Scale"])

    b_part = nt.nodes.new("ShaderNodeVectorMath")
    b_part.operation = "SCALE"
    nt.links.new(b_vec.outputs["Vector"], b_part.inputs[0])
    nt.links.new(pick_b.outputs[0], b_part.inputs["Scale"])

    gv = nt.nodes.new("ShaderNodeVectorMath")
    gv.operation = "ADD"
    nt.links.new(a_part.outputs["Vector"], gv.inputs[0])
    nt.links.new(b_part.outputs["Vector"], gv.inputs[1])

    # Exact hex edge distance: d_hex = max(|gv.x|, |gv.x|*0.5 + |gv.y|*sqrt3/2)
    sep_gv = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(gv.outputs["Vector"], sep_gv.inputs["Vector"])

    ax = nt.nodes.new("ShaderNodeMath")
    ax.operation = "ABSOLUTE"
    nt.links.new(sep_gv.outputs["X"], ax.inputs[0])

    ay = nt.nodes.new("ShaderNodeMath")
    ay.operation = "ABSOLUTE"
    nt.links.new(sep_gv.outputs["Y"], ay.inputs[0])

    ax_half = nt.nodes.new("ShaderNodeMath")
    ax_half.operation = "MULTIPLY"
    ax_half.inputs[1].default_value = 0.5
    nt.links.new(ax.outputs[0], ax_half.inputs[0])

    ay_diag = nt.nodes.new("ShaderNodeMath")
    ay_diag.operation = "MULTIPLY"
    ay_diag.inputs[1].default_value = half_s3
    nt.links.new(ay.outputs[0], ay_diag.inputs[0])

    diag_sum = nt.nodes.new("ShaderNodeMath")
    diag_sum.operation = "ADD"
    nt.links.new(ax_half.outputs[0], diag_sum.inputs[0])
    nt.links.new(ay_diag.outputs[0], diag_sum.inputs[1])

    d_hex = nt.nodes.new("ShaderNodeMath")
    d_hex.operation = "MAXIMUM"
    nt.links.new(ax.outputs[0], d_hex.inputs[0])
    nt.links.new(diag_sum.outputs[0], d_hex.inputs[1])

    # Hex cell ID = p_pos - gv (constant across every pixel of a single hex in all 4 quadrants!)
    hex_id = nt.nodes.new("ShaderNodeVectorMath")
    hex_id.operation = "SUBTRACT"
    nt.links.new(p_pos.outputs["Vector"], hex_id.inputs[0])
    nt.links.new(gv.outputs["Vector"], hex_id.inputs[1])

    # Snap hex_id slightly so floating jitter never breaks WhiteNoise constancy inside one hex
    id_snap = nt.nodes.new("ShaderNodeVectorMath")
    id_snap.operation = "SNAP"
    id_snap.inputs[1].default_value = (0.05, 0.05, 0.05)
    nt.links.new(hex_id.outputs["Vector"], id_snap.inputs[0])

    wn = nt.nodes.new("ShaderNodeTexWhiteNoise")
    wn.noise_dimensions = "2D"
    nt.links.new(id_snap.outputs["Vector"], wn.inputs["Vector"])
    return d_hex.outputs[0], wn.outputs["Value"]


def _make_hex_shield_ripple_mat(name, u, wave_r, env):
    """Curved translucent refractive hexagonal-lattice energy shield deflection ripple shader.

    Propagates a vivid electric cyan-white -> teal-cerulean -> deep translucent sapphire energy wave
    across faceted hexagonal shield cells, dissolving cleanly along hex facets with ZERO grey bullseye.
    """
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")

    geo = nt.nodes.new("ShaderNodeNewGeometry")
    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(geo.outputs["Position"], sep.inputs["Vector"])

    # XY vector (z=0) for exact radial distance and hexagonal grid projection
    xy_vec = nt.nodes.new("ShaderNodeCombineXYZ")
    nt.links.new(sep.outputs["X"], xy_vec.inputs["X"])
    nt.links.new(sep.outputs["Y"], xy_vec.inputs["Y"])
    xy_vec.inputs["Z"].default_value = 0.0

    rad = nt.nodes.new("ShaderNodeVectorMath")
    rad.operation = "LENGTH"
    nt.links.new(xy_vec.outputs["Vector"], rad.inputs[0])

    # Exact hexagonal energy lattice + per-hex random shimmer
    d_hex, hex_rand = _build_exact_hex_grid_nodes(nt, xy_vec.outputs["Vector"], hex_scale=3.7)

    # Organic angular noise perturbation so wave front shimmers like real energy (not robotic circle)
    nz = nt.nodes.new("ShaderNodeTexNoise")
    nz.noise_dimensions = "4D"
    nz.inputs["Scale"].default_value = 3.2
    nz.inputs["Detail"].default_value = 5.0
    nz.inputs["Roughness"].default_value = 0.62
    nz.inputs["W"].default_value = u * 3.8 + 0.7
    nt.links.new(geo.outputs["Position"], nz.inputs["Vector"])

    n_warp = nt.nodes.new("ShaderNodeMapRange")
    n_warp.inputs["From Min"].default_value = 0.25
    n_warp.inputs["From Max"].default_value = 0.78
    n_warp.inputs["To Min"].default_value = -0.10
    n_warp.inputs["To Max"].default_value = 0.10
    nt.links.new(nz.outputs["Fac"], n_warp.inputs["Value"])

    r_eff = nt.nodes.new("ShaderNodeMath")
    r_eff.operation = "ADD"
    nt.links.new(rad.outputs["Value"], r_eff.inputs[0])
    nt.links.new(n_warp.outputs["Result"], r_eff.inputs[1])

    # Primary traveling wave crest envelope: exp(-((r_eff - wave_r) / width)^2)
    width = 0.28 + 0.14 * u
    diff1 = nt.nodes.new("ShaderNodeMath")
    diff1.operation = "SUBTRACT"
    diff1.inputs[1].default_value = float(wave_r)
    nt.links.new(r_eff.outputs[0], diff1.inputs[0])

    norm1 = nt.nodes.new("ShaderNodeMath")
    norm1.operation = "DIVIDE"
    norm1.inputs[1].default_value = float(width)
    nt.links.new(diff1.outputs[0], norm1.inputs[0])

    sq1 = nt.nodes.new("ShaderNodeMath")
    sq1.operation = "MULTIPLY"
    nt.links.new(norm1.outputs[0], sq1.inputs[0])
    nt.links.new(norm1.outputs[0], sq1.inputs[1])

    neg1 = nt.nodes.new("ShaderNodeMath")
    neg1.operation = "MULTIPLY"
    neg1.inputs[1].default_value = -1.0
    nt.links.new(sq1.outputs[0], neg1.inputs[0])

    crest1 = nt.nodes.new("ShaderNodeMath")
    crest1.operation = "EXPONENT"
    nt.links.new(neg1.outputs[0], crest1.inputs[0])

    # Subtle early trailing inner ripple (fades completely by u > 0.65 so ZERO late bullseye!)
    echo_gain = max(0.0, 1.0 - u / 0.65) ** 1.35 * 0.58
    wave_r2 = max(0.04, wave_r * 0.52)
    diff2 = nt.nodes.new("ShaderNodeMath")
    diff2.operation = "SUBTRACT"
    diff2.inputs[1].default_value = float(wave_r2)
    nt.links.new(r_eff.outputs[0], diff2.inputs[0])

    norm2 = nt.nodes.new("ShaderNodeMath")
    norm2.operation = "DIVIDE"
    norm2.inputs[1].default_value = 0.22
    nt.links.new(diff2.outputs[0], norm2.inputs[0])

    sq2 = nt.nodes.new("ShaderNodeMath")
    sq2.operation = "MULTIPLY"
    nt.links.new(norm2.outputs[0], sq2.inputs[0])
    nt.links.new(norm2.outputs[0], sq2.inputs[1])

    neg2 = nt.nodes.new("ShaderNodeMath")
    neg2.operation = "MULTIPLY"
    neg2.inputs[1].default_value = -1.0
    nt.links.new(sq2.outputs[0], neg2.inputs[0])

    exp2 = nt.nodes.new("ShaderNodeMath")
    exp2.operation = "EXPONENT"
    nt.links.new(neg2.outputs[0], exp2.inputs[0])

    crest2 = nt.nodes.new("ShaderNodeMath")
    crest2.operation = "MULTIPLY"
    crest2.inputs[1].default_value = float(echo_gain)
    nt.links.new(exp2.outputs[0], crest2.inputs[0])

    # Combined energy wave intensity
    wave_sum = nt.nodes.new("ShaderNodeMath")
    wave_sum.operation = "MAXIMUM"
    nt.links.new(crest1.outputs[0], wave_sum.inputs[0])
    nt.links.new(crest2.outputs[0], wave_sum.inputs[1])

    # Per-hex shimmer modulation: individual hex cells pulse & flicker organically as the wave passes!
    shimmer_wave = nt.nodes.new("ShaderNodeMath")
    shimmer_wave.operation = "MULTIPLY_ADD"
    shimmer_wave.inputs[1].default_value = 6.28318
    shimmer_wave.inputs[2].default_value = float(u * 11.0)
    nt.links.new(hex_rand, shimmer_wave.inputs[0])

    shimmer_sin = nt.nodes.new("ShaderNodeMath")
    shimmer_sin.operation = "SINE"
    nt.links.new(shimmer_wave.outputs[0], shimmer_sin.inputs[0])

    hex_shimmer = nt.nodes.new("ShaderNodeMapRange")
    hex_shimmer.clamp = True
    hex_shimmer.inputs["From Min"].default_value = -1.0
    hex_shimmer.inputs["From Max"].default_value = 1.0
    hex_shimmer.inputs["To Min"].default_value = 0.52
    hex_shimmer.inputs["To Max"].default_value = 1.18
    nt.links.new(shimmer_sin.outputs[0], hex_shimmer.inputs["Value"])

    # Hex lattice edge highlight (crisp glowing seams at d_hex near 0.5)
    hex_seam = nt.nodes.new("ShaderNodeMapRange")
    hex_seam.interpolation_type = "SMOOTHSTEP"
    hex_seam.clamp = True
    hex_seam.inputs["From Min"].default_value = 0.405
    hex_seam.inputs["From Max"].default_value = 0.492
    hex_seam.inputs["To Min"].default_value = 0.0
    hex_seam.inputs["To Max"].default_value = 1.0
    nt.links.new(d_hex, hex_seam.inputs["Value"])

    # Subtle outer fade strictly to alpha=0 by r = 1.46 (with per-hex variation so edge breaks along hexes!)
    hex_edge_jit = nt.nodes.new("ShaderNodeMapRange")
    hex_edge_jit.inputs["From Min"].default_value = 0.0
    hex_edge_jit.inputs["From Max"].default_value = 1.0
    hex_edge_jit.inputs["To Min"].default_value = -0.10
    hex_edge_jit.inputs["To Max"].default_value = 0.10
    nt.links.new(hex_rand, hex_edge_jit.inputs["Value"])

    r_hex_fade = nt.nodes.new("ShaderNodeMath")
    r_hex_fade.operation = "ADD"
    nt.links.new(rad.outputs["Value"], r_hex_fade.inputs[0])
    nt.links.new(hex_edge_jit.outputs["Result"], r_hex_fade.inputs[1])

    outer_fade = nt.nodes.new("ShaderNodeMapRange")
    outer_fade.interpolation_type = "SMOOTHSTEP"
    outer_fade.clamp = True
    outer_fade.inputs["From Min"].default_value = 1.08
    outer_fade.inputs["From Max"].default_value = 1.46
    outer_fade.inputs["To Min"].default_value = 1.0
    outer_fade.inputs["To Max"].default_value = 0.0
    nt.links.new(r_hex_fade.outputs[0], outer_fade.inputs["Value"])

    # Total local energy = wave_sum * hex_shimmer * outer_fade
    en_1 = nt.nodes.new("ShaderNodeMath")
    en_1.operation = "MULTIPLY"
    nt.links.new(wave_sum.outputs[0], en_1.inputs[0])
    nt.links.new(hex_shimmer.outputs["Result"], en_1.inputs[1])

    local_en = nt.nodes.new("ShaderNodeMath")
    local_en.operation = "MULTIPLY"
    local_en.use_clamp = True
    nt.links.new(en_1.outputs[0], local_en.inputs[0])
    nt.links.new(outer_fade.outputs["Result"], local_en.inputs[1])

    # Seam boost + interior glass sheen
    seam_boost = nt.nodes.new("ShaderNodeMath")
    seam_boost.operation = "MULTIPLY_ADD"
    seam_boost.inputs[1].default_value = 0.85
    seam_boost.inputs[2].default_value = 0.30
    nt.links.new(hex_seam.outputs["Result"], seam_boost.inputs[0])

    # Color ramp driven by (local_en * 0.72 + hex_seam * 0.45): deep sapphire -> teal-cerulean -> electric cyan -> cyan-white
    col_fac_1 = nt.nodes.new("ShaderNodeMath")
    col_fac_1.operation = "MULTIPLY"
    col_fac_1.inputs[1].default_value = 0.72
    nt.links.new(local_en.outputs[0], col_fac_1.inputs[0])

    col_fac_2 = nt.nodes.new("ShaderNodeMath")
    col_fac_2.operation = "MULTIPLY"
    col_fac_2.inputs[1].default_value = 0.42
    nt.links.new(hex_seam.outputs["Result"], col_fac_2.inputs[0])

    col_fac = nt.nodes.new("ShaderNodeMath")
    col_fac.operation = "ADD"
    col_fac.use_clamp = True
    nt.links.new(col_fac_1.outputs[0], col_fac.inputs[0])
    nt.links.new(col_fac_2.outputs[0], col_fac.inputs[1])

    col_ramp = nt.nodes.new("ShaderNodeValToRGB")
    el = col_ramp.color_ramp.elements
    el[0].position = 0.05
    el[0].color = (0.01, 0.16, 0.90, 1.0)
    el[1].position = 0.96
    el[1].color = (0.28, 0.98, 1.0, 1.0)
    e1 = el.new(0.40)
    e1.color = (0.00, 0.62, 1.0, 1.0)
    e2 = el.new(0.74)
    e2.color = (0.02, 0.94, 0.92, 1.0)
    nt.links.new(col_fac.outputs[0], col_ramp.inputs["Fac"])

    # Glossy coated translucent energy-shield BSDF (crisp specular + zero refraction noise!)
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Roughness"].default_value = 0.08
    bsdf.inputs["Metallic"].default_value = 0.15
    if "IOR" in bsdf.inputs:
        bsdf.inputs["IOR"].default_value = 1.48
    if "Coat Weight" in bsdf.inputs:
        bsdf.inputs["Coat Weight"].default_value = 1.0
    if "Coat Roughness" in bsdf.inputs:
        bsdf.inputs["Coat Roughness"].default_value = 0.04
    nt.links.new(col_ramp.outputs["Color"], bsdf.inputs["Base Color"])
    if "Emission Color" in bsdf.inputs:
        nt.links.new(col_ramp.outputs["Color"], bsdf.inputs["Emission Color"])

    em_raw = nt.nodes.new("ShaderNodeMath")
    em_raw.operation = "MULTIPLY"
    nt.links.new(local_en.outputs[0], em_raw.inputs[0])
    nt.links.new(seam_boost.outputs[0], em_raw.inputs[1])

    em_s = nt.nodes.new("ShaderNodeMath")
    em_s.operation = "MULTIPLY"
    em_s.inputs[1].default_value = float(8.8 * env)
    nt.links.new(em_raw.outputs[0], em_s.inputs[0])
    if "Emission Strength" in bsdf.inputs:
        nt.links.new(em_s.outputs[0], bsdf.inputs["Emission Strength"])

    # Translucent alpha: crisp along glowing hex seams and wave crest, transparent behind and outside!
    al_raw = nt.nodes.new("ShaderNodeMath")
    al_raw.operation = "MULTIPLY"
    nt.links.new(local_en.outputs[0], al_raw.inputs[0])
    nt.links.new(seam_boost.outputs[0], al_raw.inputs[1])

    al_out = nt.nodes.new("ShaderNodeMath")
    al_out.operation = "MULTIPLY"
    al_out.use_clamp = True
    al_out.inputs[1].default_value = float(0.95 * env)
    nt.links.new(al_raw.outputs[0], al_out.inputs[0])

    tr = nt.nodes.new("ShaderNodeBsdfTransparent")
    mix = nt.nodes.new("ShaderNodeMixShader")
    nt.links.new(al_out.outputs[0], mix.inputs["Fac"])
    nt.links.new(tr.outputs[0], mix.inputs[1])
    nt.links.new(bsdf.outputs["BSDF"], mix.inputs[2])
    nt.links.new(mix.outputs[0], out.inputs["Surface"])
    return mat


def _tangential_dome_arc(rng, radius, angle0, sweep, segments=9, jitter=0.06, max_r=1.54):
    """Build a crackling surface arc skimming tangentially along the curved 3D shield dome."""
    pts = []
    for s in range(segments + 1):
        t = s / float(segments)
        env = math.sin(t * math.pi)
        ang = angle0 + sweep * t + rng.uniform(-0.08, 0.08) * env
        rr = max(0.08, min(1.40, radius + rng.uniform(-jitter, jitter) * env))
        z = _dome_z(rr, max_r=max_r, apex=0.46) + 0.045 + rng.uniform(0.0, 0.03) * env
        pts.append(Vector((math.cos(ang) * rr, math.sin(ang) * rr, z)))
    return pts


def _jagged_arc(rng, p0, p1, segments=8, rough=0.16):
    """Build a jagged 3D electrical overload discharge polyline between p0 and p1."""
    v0 = Vector(p0)
    v1 = Vector(p1)
    chord = v1 - v0
    length = max(chord.length, 1e-4)
    side = Vector((-chord.y, chord.x, 0.0)).normalized() if math.hypot(chord.x, chord.y) > 1e-4 else Vector((1.0, 0.0, 0.0))
    pts = [v0]
    for s in range(1, segments):
        t = s / float(segments)
        env = math.sin(t * math.pi)
        off = rng.uniform(-rough, rough) * length * env
        z_off = rng.uniform(-0.09, 0.09) * env
        pts.append(v0.lerp(v1, t) + side * off + Vector((0.0, 0.0, z_off)))
    pts.append(v1)
    return pts


def build_shield_impact_ripple(out_dir, tile=512, samples=32, allow_cpu_selftest=False):
    """Bake 16 RGBA frames for shield_impact_ripple (Run 2 cinematic rebuild)."""
    asset_id = "shield_impact_ripple"
    spec = ASSET_SPECS[asset_id]
    folder = Path(out_dir) / asset_id
    folder.mkdir(parents=True, exist_ok=True)

    started = time.monotonic()
    sc, backend, device_names = C.setup_scene(
        tile=tile,
        samples=samples,
        allow_cpu_selftest=allow_cpu_selftest,
        frame_end=FRAMES,
        ambient_tint=(0.02, 0.05, 0.12),
        ambient_strength=0.12,
        volume_bounces=1,
        transparent_bounces=16,
        seed=spec["seed"],
    )
    C.add_area_light(sc, "ripple_key", (-3.0, 2.4, 5.2), (0.0, 0.0, 0.0), energy=1050.0, size=3.4, color=(0.56, 0.94, 1.0))
    C.add_area_light(sc, "ripple_rim", (3.2, -2.0, 4.0), (0.0, 0.0, 0.0), energy=680.0, size=3.0, color=(0.30, 0.56, 1.0))

    rng = random.Random(spec["seed"])
    # 12 crackling tangential surface arcs skimming across the curved hex shield dome
    arc_specs = []
    for idx in range(12):
        arc_specs.append({
            "angle0": (idx / 12.0) * math.tau + rng.uniform(-0.20, 0.20),
            "sweep": rng.choice((-1.0, 1.0)) * rng.uniform(0.75, 1.45),
            "r_bias": rng.uniform(-0.14, 0.12),
            "core_bevel": rng.uniform(0.017, 0.028),
            "halo_bevel": rng.uniform(0.044, 0.068),
            "delay": rng.uniform(0.02, 0.18),
            "life": rng.uniform(0.52, 0.88),
            "seed": spec["seed"] + 300 + idx,
        })

    for fi in range(FRAMES):
        u = fi / float(FRAMES - 1)
        frame_objs = []
        frame_mats = []
        solid_dome_objs = []
        vol_objs = []

        # Expanding wave front position along curved dome radius
        wave_r = 0.14 + 1.18 * _ease_out(u, 1.95)
        surf_rise = math.sin(min(1.0, (u + 0.08) * 4.5) * math.pi * 0.5)
        surf_fade = max(0.0, 1.0 - max(0.0, (u - 0.36) / 0.64) ** 1.15)
        surf_env = surf_rise * (0.14 + 0.86 * surf_fade)

        # 1. Curved 3D refractive hexagonal-lattice energy shield dome
        if surf_env > 0.03:
            m_surf = _make_hex_shield_ripple_mat(f"sh_hex_rip_{fi}", u=u, wave_r=wave_r, env=surf_env)
            frame_mats.append(m_surf)
            dome_ob = _add_curved_shield_dome(
                sc,
                f"sh_hex_dome_{fi}",
                radius=1.54,
                wave_r=wave_r,
                wave_amp=0.14 * surf_env,
                rings=28,
                segs=64,
                mat=m_surf,
            )
            frame_objs.append(dome_ob)
            solid_dome_objs.append(dome_ob)

        # 2. Vivid ice-cyan / electric-teal deflection impact splash at apex (f00..f05)
        splash_env = max(0.0, 1.0 - u / 0.44) ** 1.35
        if splash_env > 0.03:
            frame_objs.append(
                C.add_point_light(
                    sc,
                    f"sh_rip_pt_{fi}",
                    (0.0, 0.0, 0.72),
                    energy=900.0 * splash_env,
                    radius=0.26,
                    color=(0.15, 0.92, 1.0),
                )
            )
            # Jagged spiky deflection core splash (vivid ice-cyan / electric-teal)
            s_rng = random.Random(spec["seed"] + 41 + fi * 7)
            m_sp = C.make_jagged_flash_mat(
                f"sh_rip_jsplash_{fi}",
                color_inner=(0.45, 0.98, 1.0),
                color_outer=(0.01, 0.58, 1.0),
                strength=15.0 * splash_env,
                alpha=min(1.0, 1.35 * splash_env),
                noise_scale=3.8,
                noise_w=u * 4.5,
            )
            frame_mats.append(m_sp)
            sc_k = 0.36 + 0.44 * math.sin(min(1.0, (u + 0.12) * 4.0) * math.pi * 0.5)
            me = C.build_jagged_flash_mesh(
                f"sh_rip_jsplash_me_{fi}",
                s_rng,
                radius_x=0.58 * sc_k,
                radius_y=0.58 * sc_k,
                radius_z=0.18 * sc_k,
                spike_amp=0.72,
                subdivisions=2,
            )
            me.materials.append(m_sp)
            sp_ob = C.add_instance_object(
                sc,
                f"sh_rip_jsplash_ob_{fi}",
                me,
                location=(0.0, 0.0, 0.50),
                rotation=(0.0, 0.0, u * 1.8),
            )
            frame_objs.append(sp_ob)
            vol_objs.append(sp_ob)

            # Swirling volumetric cyan-teal splash halo hugging the impact point
            m_sv = C.make_volumetric_cloud_mat(
                f"sh_rip_svol_{fi}",
                density_scale=4.2 * splash_env,
                smoke_color=(0.05, 0.24, 0.42),
                emit_inner=(0.82, 0.99, 1.0),
                emit_mid=(0.03, 0.84, 0.98),
                emit_outer=(0.04, 0.28, 0.94),
                emit_strength=18.0 * splash_env,
                noise_scale=4.0,
                noise_detail=6.0,
                noise_distortion=1.05,
                noise_w=1.1 + u * 4.2,
                radial_falloff=1.35,
                heat_bias=0.78,
                heat_power=1.65,
                wisp_min=0.38,
                wisp_max=0.76,
                warp_amp=0.38,
                swirl_strength=2.4 + 2.2 * u,
            )
            frame_mats.append(m_sv)
            sv_span = 0.95 + 0.85 * _ease_out(min(1.0, u * 2.5), 2.5)
            sv_ob = C.add_box_domain_mesh(sc, f"sh_rip_svol_ob_{fi}", (sv_span, sv_span, 0.52), location=(0.0, 0.0, 0.48), mat=m_sv)
            frame_objs.append(sv_ob)
            vol_objs.append(sv_ob)

        # 3. Crackling tangential surface arcs skimming the curved shield dome along the wave crest
        for idx, arc in enumerate(arc_specs):
            uf = (u - arc["delay"]) / max(arc["life"] - arc["delay"], 1e-4)
            if uf < 0.0 or uf > 1.0:
                continue
            a_env = math.sin(min(1.0, (uf + 0.12) * 4.0) * math.pi * 0.5) * (max(0.0, 1.0 - uf) ** 0.95)
            if a_env < 0.05:
                continue
            # Flicker naturally across frames
            if (fi + idx * 3) % 5 == 4 and uf > 0.35:
                continue
            a_rng = random.Random(arc["seed"] + fi * 19)
            r_arc = max(0.24, min(1.34, wave_r + arc["r_bias"]))
            ang0 = arc["angle0"] + 0.35 * (1.0 if arc["sweep"] > 0 else -1.0) * uf
            pts = _tangential_dome_arc(a_rng, r_arc, ang0, arc["sweep"] * (0.65 + 0.45 * uf), segments=9, jitter=0.065)

            m_c = C.make_emissive_tube_mat(
                f"sh_arc_c_{fi}_{idx}",
                color=_lerp_rgb((0.46, 0.98, 1.0), (0.04, 0.78, 1.0), min(1.0, uf * 1.15)),
                strength=13.5 * a_env,
                alpha=min(1.0, 1.25 * a_env),
                edge_power=1.30,
            )
            m_h = C.make_emissive_tube_mat(
                f"sh_arc_h_{fi}_{idx}",
                color=_lerp_rgb((0.01, 0.64, 1.0), (0.03, 0.22, 0.98), min(1.0, uf * 1.2)),
                strength=7.5 * a_env,
                alpha=min(0.82, 0.78 * a_env),
                edge_power=1.85,
            )
            frame_mats.extend((m_c, m_h))
            radii = [max(0.14, math.sin((k / float(len(pts) - 1)) * math.pi) ** 0.65) for k in range(len(pts))]
            arc_objs = C.add_layered_arc(
                sc,
                f"sh_rip_tarc_{fi}_{idx}",
                pts,
                core_bevel=arc["core_bevel"] * (0.65 + 0.45 * a_env),
                halo_bevel=arc["halo_bevel"] * (0.65 + 0.45 * a_env),
                mat_core=m_c,
                mat_halo=m_h,
                radii=radii,
            )
            frame_objs.extend(arc_objs)
            vol_objs.extend(arc_objs)

        sc.frame_set(fi + 1)
        sc.render.filepath = str(folder / f"lit_{fi:02d}.png")
        bpy.ops.render.render(write_still=True)

        C.remove_objects_o1(frame_objs)
        C.remove_materials_o1(frame_mats)

    elapsed = time.monotonic() - started
    meta = C.get_scene_render_meta(sc)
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
        "surface_arc_count": len(arc_specs),
        "replaces": list(spec["replaces"]),
        "seconds": round(elapsed, 2),
        **meta,
    }


def _build_irregular_crystal_shard(scene, name, poly_xy, thickness, location, rotation, mat_face, mat_rim):
    """Build a thick, beveled 3D irregular fractured energy-glass shard with distinct face & rim slots.

    Creates its own dedicated mesh datablock with explicit material_index on every face (slot 0 = deep
    translucent sapphire crystal face, slot 1 = blazing electric-cyan fractured bevel edge).
    """
    n = len(poly_xy)
    hz = float(thickness) * 0.5
    # Compute polygon centroid for clean inset bevel
    cx = sum(p[0] for p in poly_xy) / float(n)
    cy = sum(p[1] for p in poly_xy) / float(n)
    inset = 0.78

    verts = []
    # 0..n-1: top inner face; n..2n-1: top outer bevel; 2n..3n-1: bottom outer bevel; 3n..4n-1: bottom inner face
    for px, py in poly_xy:
        verts.append((cx + (px - cx) * inset, cy + (py - cy) * inset, hz))
    for px, py in poly_xy:
        verts.append((px, py, hz * 0.42))
    for px, py in poly_xy:
        verts.append((px, py, -hz * 0.42))
    for px, py in poly_xy:
        verts.append((cx + (px - cx) * inset, cy + (py - cy) * inset, -hz))

    faces = []
    mat_indices = []
    # Top and bottom crystalline faces (slot 0)
    faces.append(tuple(range(n)))
    mat_indices.append(0)
    faces.append(tuple(range(4 * n - 1, 3 * n - 1, -1)))
    mat_indices.append(0)

    # Thick beveled fractured edge quads (slot 1)
    for k in range(n):
        k2 = (k + 1) % n
        faces.append((k, n + k, n + k2, k2))
        mat_indices.append(1)
        faces.append((n + k, 2 * n + k, 2 * n + k2, n + k2))
        mat_indices.append(1)
        faces.append((2 * n + k, 3 * n + k, 3 * n + k2, 2 * n + k2))
        mat_indices.append(1)

    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(verts, [], faces)
    mesh.materials.append(mat_face)
    mesh.materials.append(mat_rim)
    for poly, m_idx in zip(mesh.polygons, mat_indices):
        poly.material_index = m_idx
        poly.use_smooth = False
    mesh.update()

    ob = bpy.data.objects.new(name, mesh)
    scene.collection.objects.link(ob)
    ob.location = tuple(location)
    ob.rotation_euler = Euler(rotation, "XYZ")
    return ob


def _make_crystal_shard_mats(prefix, energy, alpha):
    """Create dark translucent sapphire-teal refractive crystal face material + blazing cyan fracture rim.

    Designed for AgX - Punchy so tumbling 3D shards display real depth, dark sapphire interiors, specular
    glints, and luminous electric-cyan Fresnel/fractured edges (NEVER flat solid #FFFFFF cutouts!).
    """
    # Slot 0: Dark translucent deep-sapphire / teal crystal interior with Fresnel edge sheen + specular glint
    mf = bpy.data.materials.new(prefix + "_crystal_face")
    mf.use_nodes = True
    nt = mf.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")

    lw = nt.nodes.new("ShaderNodeLayerWeight")
    lw.inputs["Blend"].default_value = 0.45

    tc = nt.nodes.new("ShaderNodeTexCoord")
    nz = nt.nodes.new("ShaderNodeTexNoise")
    nz.inputs["Scale"].default_value = 7.5
    nz.inputs["Detail"].default_value = 4.0
    nt.links.new(tc.outputs["Object"], nz.inputs["Vector"])

    # Interior color shifts from deep sapphire at face-on -> luminous electric cyan at grazing Fresnel!
    col_ramp = nt.nodes.new("ShaderNodeValToRGB")
    cel = col_ramp.color_ramp.elements
    cel[0].position = 0.08
    cel[0].color = (0.02, 0.14, 0.44, 1.0)
    cel[1].position = 0.85
    cel[1].color = (0.14, 0.86, 1.0, 1.0)
    c_mid = cel.new(0.48)
    c_mid.color = (0.03, 0.40, 0.82, 1.0)
    nt.links.new(lw.outputs["Fresnel"], col_ramp.inputs["Fac"])

    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Base Color"].default_value = (0.03, 0.22, 0.56, 1.0)
    bsdf.inputs["Metallic"].default_value = 0.18
    bsdf.inputs["Roughness"].default_value = 0.06
    if "IOR" in bsdf.inputs:
        bsdf.inputs["IOR"].default_value = 1.54
    if "Transmission Weight" in bsdf.inputs:
        bsdf.inputs["Transmission Weight"].default_value = 0.52
    if "Coat Weight" in bsdf.inputs:
        bsdf.inputs["Coat Weight"].default_value = 1.0
    if "Coat Roughness" in bsdf.inputs:
        bsdf.inputs["Coat Roughness"].default_value = 0.03

    # Subtle internal emission driven by Fresnel + crystal micro-grain so face interior stays deep & rich!
    fres_em = nt.nodes.new("ShaderNodeMath")
    fres_em.operation = "MULTIPLY_ADD"
    fres_em.inputs[1].default_value = 1.85
    fres_em.inputs[2].default_value = 0.22
    nt.links.new(lw.outputs["Fresnel"], fres_em.inputs[0])

    n_mod = nt.nodes.new("ShaderNodeMapRange")
    n_mod.clamp = True
    n_mod.inputs["From Min"].default_value = 0.25
    n_mod.inputs["From Max"].default_value = 0.80
    n_mod.inputs["To Min"].default_value = 0.65
    n_mod.inputs["To Max"].default_value = 1.25
    nt.links.new(nz.outputs["Fac"], n_mod.inputs["Value"])

    em_1 = nt.nodes.new("ShaderNodeMath")
    em_1.operation = "MULTIPLY"
    nt.links.new(fres_em.outputs[0], em_1.inputs[0])
    nt.links.new(n_mod.outputs["Result"], em_1.inputs[1])

    em_s = nt.nodes.new("ShaderNodeMath")
    em_s.operation = "MULTIPLY"
    em_s.inputs[1].default_value = float(1.15 * energy)
    nt.links.new(em_1.outputs[0], em_s.inputs[0])

    if "Emission Color" in bsdf.inputs:
        nt.links.new(col_ramp.outputs["Color"], bsdf.inputs["Emission Color"])
    if "Emission Strength" in bsdf.inputs:
        nt.links.new(em_s.outputs[0], bsdf.inputs["Emission Strength"])

    # Translucent glass opacity: clearer in face interior, more opaque near Fresnel edges
    op_f = nt.nodes.new("ShaderNodeMath")
    op_f.operation = "MULTIPLY_ADD"
    op_f.inputs[1].default_value = 0.38
    op_f.inputs[2].default_value = 0.56
    nt.links.new(lw.outputs["Fresnel"], op_f.inputs[0])

    op_a = nt.nodes.new("ShaderNodeMath")
    op_a.operation = "MULTIPLY"
    op_a.use_clamp = True
    op_a.inputs[1].default_value = float(alpha)
    nt.links.new(op_f.outputs[0], op_a.inputs[0])

    tr = nt.nodes.new("ShaderNodeBsdfTransparent")
    mix = nt.nodes.new("ShaderNodeMixShader")
    nt.links.new(op_a.outputs[0], mix.inputs["Fac"])
    nt.links.new(tr.outputs[0], mix.inputs[1])
    nt.links.new(bsdf.outputs["BSDF"], mix.inputs[2])
    nt.links.new(mix.outputs[0], out.inputs["Surface"])

    # Slot 1: Vivid electric-cyan fractured crystalline edge glow (saturated under AgX - Punchy!)
    mr = bpy.data.materials.new(prefix + "_crystal_rim")
    mr.use_nodes = True
    rnt = mr.node_tree
    rnt.nodes.clear()
    rout = rnt.nodes.new("ShaderNodeOutputMaterial")
    em = rnt.nodes.new("ShaderNodeEmission")
    rim_col = _lerp_rgb((0.02, 0.48, 1.0), (0.08, 0.88, 1.0), min(1.0, energy * 1.1))
    em.inputs["Color"].default_value = (rim_col[0], rim_col[1], rim_col[2], 1.0)
    em.inputs["Strength"].default_value = float(9.5 * energy)
    rtr = rnt.nodes.new("ShaderNodeBsdfTransparent")
    rmix = rnt.nodes.new("ShaderNodeMixShader")
    rmix.inputs["Fac"].default_value = max(0.05, min(1.0, float(alpha)))
    rnt.links.new(rtr.outputs[0], rmix.inputs[1])
    rnt.links.new(em.outputs[0], rmix.inputs[2])
    rnt.links.new(rmix.outputs[0], rout.inputs["Surface"])
    return mf, mr


def _fracture_hex_into_shards(rng, center_xy, radius):
    """Turn one hex cell into either an irregular cracked polygon or 2-3 fractured crystalline glass shards."""
    # Generate 6 jittered hex vertices in local cell coordinates
    pts = []
    for k in range(6):
        a = k * (math.tau / 6.0) + math.pi / 6.0 + rng.uniform(-0.11, 0.11)
        rr = radius * rng.uniform(0.84, 1.06)
        pts.append((math.cos(a) * rr, math.sin(a) * rr))

    roll = rng.random()
    if roll < 0.35:
        # Irregular cracked hexagonal/pentagonal hero plate
        if rng.random() < 0.45:
            drop = rng.randrange(6)
            pts = [p for i, p in enumerate(pts) if i != drop]
        return [(center_xy, pts)]

    # Split along an irregular fracture chord into 2 asymmetric crystalline glass pieces!
    i0 = rng.randrange(6)
    i1 = (i0 + rng.choice((2, 3))) % 6
    p_mid = (
        (pts[i0][0] + pts[i1][0]) * 0.5 + rng.uniform(-0.18, 0.18) * radius,
        (pts[i0][1] + pts[i1][1]) * 0.5 + rng.uniform(-0.18, 0.18) * radius,
    )
    poly_a = []
    idx = i0
    while True:
        poly_a.append(pts[idx])
        if idx == i1:
            break
        idx = (idx + 1) % 6
    poly_a.append(p_mid)

    poly_b = []
    idx = i1
    while True:
        poly_b.append(pts[idx])
        if idx == i0:
            break
        idx = (idx + 1) % 6
    poly_b.append(p_mid)

    out = []
    for poly in (poly_a, poly_b):
        if len(poly) < 3:
            continue
        cx = sum(p[0] for p in poly) / float(len(poly))
        cy = sum(p[1] for p in poly) / float(len(poly))
        local_poly = [(p[0] - cx, p[1] - cy) for p in poly]
        world_c = (center_xy[0] + cx, center_xy[1] + cy)
        out.append((world_c, local_poly))
    return out


def build_shield_break_shatter(out_dir, tile=512, samples=32, allow_cpu_selftest=False):
    """Bake 16 RGBA frames for shield_break_shatter (Run 2 cinematic rebuild + Raw normal aux pass)."""
    asset_id = "shield_break_shatter"
    spec = ASSET_SPECS[asset_id]
    folder = Path(out_dir) / asset_id
    folder.mkdir(parents=True, exist_ok=True)

    started = time.monotonic()
    sc, backend, device_names = C.setup_scene(
        tile=tile,
        samples=samples,
        allow_cpu_selftest=allow_cpu_selftest,
        frame_end=FRAMES,
        ambient_tint=(0.02, 0.04, 0.11),
        ambient_strength=0.14,
        volume_bounces=1,
        transparent_bounces=16,
        seed=spec["seed"],
    )
    # Strong angled specular key & cool cyan rim lights so spinning 3D glass shards catch real glints!
    C.add_area_light(sc, "shatter_key", (-3.2, 2.6, 5.2), (0.0, 0.0, 0.0), energy=1350.0, size=2.6, color=(0.76, 0.96, 1.0))
    C.add_area_light(sc, "shatter_rim", (3.2, -2.4, 3.8), (0.0, 0.0, 0.0), energy=880.0, size=2.4, color=(0.24, 0.72, 1.0))
    C.add_area_light(sc, "shatter_top", (0.8, 1.2, 6.2), (0.0, 0.0, 0.0), energy=620.0, size=1.8, color=(0.90, 0.98, 1.0))

    rng = random.Random(spec["seed"])

    # Fracture a 19-cell curved hex shield shell into ~30-34 irregular varied-size 3D crystalline glass shards!
    hex_r = 0.275
    step_x = hex_r * math.sqrt(3.0)
    step_y = hex_r * 1.5
    axial_coords = [(0, 0)]
    for q in range(-2, 3):
        for r in range(-2, 3):
            if (q, r) == (0, 0):
                continue
            if abs(q) <= 2 and abs(r) <= 2 and abs(q + r) <= 2:
                axial_coords.append((q, r))

    shards = []
    for q, r in axial_coords:
        x0 = step_x * (q + r * 0.5)
        y0 = step_y * r
        ring = max(abs(q), abs(r), abs(q + r))
        pieces = _fracture_hex_into_shards(rng, (x0, y0), hex_r * rng.uniform(0.88, 1.04))
        for (px, py), poly_xy in pieces:
            rad_dist = math.hypot(px, py)
            if rad_dist > 1e-4:
                out_dir_v = Vector((px / rad_dist, py / rad_dist, 0.0))
            else:
                ang = rng.uniform(0.0, math.tau)
                out_dir_v = Vector((math.cos(ang), math.sin(ang), 0.0))
            # Subtle dome curvature z + initial fracture tilt so shards read 3D from frame 0!
            z0 = _dome_z(rad_dist, max_r=1.35, apex=0.26)
            tilt_x = -(py * 0.24) + rng.uniform(-0.22, 0.22)
            tilt_y = (px * 0.24) + rng.uniform(-0.22, 0.22)
            max_poly_r = max(math.hypot(vx, vy) for vx, vy in poly_xy)
            shards.append({
                "pos0": Vector((px, py, z0)),
                "dir": out_dir_v,
                "poly": poly_xy,
                "poly_r": max_poly_r,
                "ring": ring,
                "thick": rng.uniform(0.068, 0.115),
                "burst": rng.uniform(0.36, 0.68) * (0.68 + 0.34 * (ring / 2.0)),
                "vz": rng.uniform(-0.26, 0.38),
                "rot0": (tilt_x, tilt_y, rng.uniform(-0.18, 0.18)),
                "spin": (rng.uniform(-5.6, 5.6), rng.uniform(-5.6, 5.6), rng.uniform(-4.8, 4.8)),
                "delay": 0.03 * ring + rng.uniform(0.0, 0.05),
                "life": rng.uniform(0.74, 1.0),
            })

    # Pre-select 14 neighbor shard pairs for bold high-voltage overload lightning arcs
    arc_pairs = []
    for i in range(len(shards)):
        for j in range(i + 1, len(shards)):
            d = (shards[i]["pos0"] - shards[j]["pos0"]).length
            if 0.18 <= d <= step_x * 1.15:
                arc_pairs.append((i, j))
    rng.shuffle(arc_pairs)
    arc_pairs = arc_pairs[:14]

    # 8 outward radial overload discharge bolts shooting past the shattering shell
    outer_bolts = []
    for idx in range(8):
        ang = (idx / 8.0) * math.tau + rng.uniform(-0.24, 0.24)
        outer_bolts.append({
            "angle": ang,
            "reach": rng.uniform(1.02, 1.42),
            "delay": rng.uniform(0.0, 0.12),
            "life": rng.uniform(0.45, 0.80),
            "seed": spec["seed"] + 920 + idx,
        })

    for fi in range(FRAMES):
        u = fi / float(FRAMES - 1)
        frame_objs = []
        frame_mats = []
        solid_shard_objs = []
        non_shard_objs = []

        # 1. Dispersing luminous ionized mist burst (f00..f15, vivid electric cyan -> deep sapphire!)
        mist_rise = math.sin(min(1.0, (u + 0.10) * 4.4) * math.pi * 0.5)
        mist_fade = max(0.0, 1.0 - max(0.0, (u - 0.34) / 0.66) ** 1.12)
        mist_env = mist_rise * (0.16 + 0.84 * mist_fade)
        if mist_env > 0.03:
            mist_span = min(2.86, 1.24 + 1.60 * _ease_out(u, 2.2))
            m_mist = C.make_volumetric_cloud_mat(
                f"sh_brk_mist_{fi}",
                density_scale=6.4 * mist_env,
                smoke_color=_lerp_rgb((0.04, 0.24, 0.54), (0.04, 0.12, 0.42), u),
                emit_inner=_lerp_rgb((0.36, 0.96, 1.0), (0.08, 0.54, 1.0), min(1.0, u * 1.15)),
                emit_mid=_lerp_rgb((0.02, 0.66, 1.0), (0.04, 0.24, 0.96), min(1.0, u * 1.2)),
                emit_outer=(0.04, 0.12, 0.80),
                emit_strength=14.0 * (max(0.14, 1.0 - 0.80 * u) ** 1.1),
                noise_scale=3.1,
                noise_detail=6.0,
                noise_roughness=0.66,
                noise_distortion=1.08,
                noise_w=0.9 + u * 3.8,
                radial_falloff=1.24,
                heat_bias=max(0.48, 0.86 - 0.24 * u),
                heat_power=1.55,
                wisp_min=0.32,
                wisp_max=0.74,
                warp_amp=0.40,
                swirl_strength=1.8 + 2.4 * u,
            )
            frame_mats.append(m_mist)
            mist_ob = C.add_box_domain_mesh(sc, f"sh_brk_mist_ob_{fi}", (mist_span, mist_span, 0.90), location=(0.0, 0.0, -0.14), mat=m_mist)
            frame_objs.append(mist_ob)
            non_shard_objs.append(mist_ob)

        # 2. Jagged overload collapse flash core (f00..f04)
        flash_env = max(0.0, 1.0 - u / 0.36) ** 1.4
        if flash_env > 0.03:
            pt_ob = C.add_point_light(
                sc,
                f"sh_brk_pt_{fi}",
                (0.0, 0.0, 0.46),
                energy=1250.0 * flash_env,
                radius=0.28,
                color=(0.12, 0.88, 1.0),
            )
            frame_objs.append(pt_ob)
            f_rng = random.Random(spec["seed"] + 53 + fi * 11)
            m_fl = C.make_jagged_flash_mat(
                f"sh_brk_jfl_{fi}",
                color_inner=(0.45, 0.98, 1.0),
                color_outer=(0.02, 0.46, 1.0),
                strength=15.0 * flash_env,
                alpha=min(1.0, 1.25 * flash_env),
                noise_scale=3.8,
                noise_w=u * 4.5,
            )
            frame_mats.append(m_fl)
            sc_k = 0.42 + 0.46 * math.sin(min(1.0, (u + 0.14) * 4.2) * math.pi * 0.5)
            me = C.build_jagged_flash_mesh(
                f"sh_brk_jfl_me_{fi}",
                f_rng,
                radius_x=0.56 * sc_k,
                radius_y=0.56 * sc_k,
                radius_z=0.24 * sc_k,
                spike_amp=0.76,
                subdivisions=2,
            )
            me.materials.append(m_fl)
            fl_ob = C.add_instance_object(
                sc,
                f"sh_brk_jfl_ob_{fi}",
                me,
                location=(0.0, 0.0, 0.04),
                rotation=(0.0, 0.0, u * 2.0),
            )
            frame_objs.append(fl_ob)
            non_shard_objs.append(fl_ob)

        # 3. ~32 thick beveled varied-size 3D crystalline energy-glass shards tumbling outward
        live_centers = {}
        # Each shard owns its own dedicated 2-slot mesh datablock (slot 0 face, slot 1 fractured rim).
        for idx, sh in enumerate(shards):
            if u > sh["life"]:
                continue
            tu = max(0.0, (u - sh["delay"]) / max(sh["life"] - sh["delay"], 1e-4))
            move = sh["burst"] * _ease_out(tu, 2.1)
            pos = sh["pos0"] + sh["dir"] * move + Vector((0.0, 0.0, sh["vz"] * tu))
            dist_xy = math.hypot(pos.x, pos.y)
            max_center_r = 1.44 - sh["poly_r"]
            if dist_xy > max_center_r and dist_xy > 1e-5:
                scale_back = max_center_r / dist_xy
                pos.x *= scale_back
                pos.y *= scale_back
            live_centers[idx] = pos.copy()

            fade = max(0.0, 1.0 - max(0.0, (tu - 0.54) / 0.46)) ** 1.2
            if fade < 0.05:
                continue
            energy = max(0.24, (1.0 - 0.52 * tu)) * fade
            shrink = max(0.42, 1.0 - 0.42 * (tu ** 1.6))
            rot = (
                sh["rot0"][0] + sh["spin"][0] * tu,
                sh["rot0"][1] + sh["spin"][1] * tu,
                sh["rot0"][2] + sh["spin"][2] * tu,
            )
            scaled_poly = [(vx * shrink, vy * shrink) for vx, vy in sh["poly"]]

            mf, mr = _make_crystal_shard_mats(f"sh_cr_{fi}_{idx}", energy=energy, alpha=fade)
            frame_mats.extend((mf, mr))
            sh_ob = _build_irregular_crystal_shard(
                sc,
                f"sh_shard_{fi}_{idx}",
                poly_xy=scaled_poly,
                thickness=sh["thick"] * shrink,
                location=pos,
                rotation=rot,
                mat_face=mf,
                mat_rim=mr,
            )
            frame_objs.append(sh_ob)
            solid_shard_objs.append(sh_ob)

        # 4. Bold two-layer high-voltage cyan-white overload lightning arcs (ZERO 1px spiderwebs!)
        arc_env = max(0.0, 1.0 - u / 0.78) ** 0.95
        if arc_env > 0.05:
            for a_idx, (p_a, p_b) in enumerate(arc_pairs):
                if p_a not in live_centers or p_b not in live_centers:
                    continue
                if (fi + a_idx * 2) % 4 == 3 and u > 0.30:
                    continue
                a_rng = random.Random(spec["seed"] + 800 + fi * 31 + a_idx * 7)
                p0 = live_centers[p_a] + Vector((0.0, 0.0, 0.22))
                p1 = live_centers[p_b] + Vector((0.0, 0.0, 0.22))
                pts = _jagged_arc(a_rng, p0, p1, segments=7, rough=0.20)
                pts = C.clamp_points_to_domain(pts, limit=1.40)

                m_c = C.make_emissive_tube_mat(
                    f"sh_arc_c_{fi}_{a_idx}",
                    color=_lerp_rgb((0.90, 1.0, 1.0), (0.24, 0.88, 1.0), min(1.0, u * 1.2)),
                    strength=20.0 * arc_env,
                    alpha=min(1.0, 1.25 * arc_env),
                    edge_power=1.30,
                )
                m_h = C.make_emissive_tube_mat(
                    f"sh_arc_h_{fi}_{a_idx}",
                    color=_lerp_rgb((0.04, 0.72, 1.0), (0.06, 0.26, 0.96), min(1.0, u * 1.2)),
                    strength=9.5 * arc_env,
                    alpha=min(0.78, 0.74 * arc_env),
                    edge_power=1.90,
                )
                frame_mats.extend((m_c, m_h))
                radii = [0.60 + 0.40 * math.sin((k / float(len(pts) - 1)) * math.pi) for k in range(len(pts))]
                arc_obs = C.add_layered_arc(
                    sc,
                    f"sh_brk_arc_{fi}_{a_idx}",
                    pts,
                    core_bevel=0.020 * (0.65 + 0.45 * arc_env),
                    halo_bevel=0.050 * (0.65 + 0.45 * arc_env),
                    mat_core=m_c,
                    mat_halo=m_h,
                    radii=radii,
                )
                frame_objs.extend(arc_obs)
                non_shard_objs.extend(arc_obs)

            # Outward radial overload discharge bolts
            for b_idx, bt in enumerate(outer_bolts):
                uf = (u - bt["delay"]) / max(bt["life"] - bt["delay"], 1e-4)
                if uf < 0.0 or uf > 1.0:
                    continue
                b_env = math.sin(min(1.0, (uf + 0.14) * 4.2) * math.pi * 0.5) * (max(0.0, 1.0 - uf) ** 0.95)
                if b_env < 0.06:
                    continue
                b_rng = random.Random(bt["seed"] + fi * 17)
                ang = bt["angle"] + 0.10 * math.sin(fi * 1.3 + b_idx)
                reach = bt["reach"] * (0.42 + 0.58 * _ease_out(uf, 2.5))
                p0 = Vector((math.cos(ang) * 0.18, math.sin(ang) * 0.18, 0.26))
                p1 = Vector((math.cos(ang) * reach, math.sin(ang) * reach, 0.22))
                pts = C.clamp_points_to_domain(_jagged_arc(b_rng, p0, p1, segments=8, rough=0.18), limit=1.42)

                m_bc = C.make_emissive_tube_mat(
                    f"sh_ob_c_{fi}_{b_idx}",
                    color=(0.88, 0.99, 1.0),
                    strength=19.0 * b_env,
                    alpha=min(1.0, 1.25 * b_env),
                    edge_power=1.30,
                )
                m_bh = C.make_emissive_tube_mat(
                    f"sh_ob_h_{fi}_{b_idx}",
                    color=(0.04, 0.62, 1.0),
                    strength=9.0 * b_env,
                    alpha=min(0.76, 0.72 * b_env),
                    edge_power=1.95,
                )
                frame_mats.extend((m_bc, m_bh))
                radii = [max(0.14, 1.0 - 0.85 * (k / float(len(pts) - 1))) for k in range(len(pts))]
                b_obs = C.add_layered_arc(
                    sc,
                    f"sh_brk_bolt_{fi}_{b_idx}",
                    pts,
                    core_bevel=0.022 * (0.65 + 0.45 * b_env),
                    halo_bevel=0.054 * (0.65 + 0.45 * b_env),
                    mat_core=m_bc,
                    mat_halo=m_bh,
                    radii=radii,
                )
                frame_objs.extend(b_obs)
                non_shard_objs.extend(b_obs)

        sc.frame_set(fi + 1)
        sc.render.filepath = str(folder / f"lit_{fi:02d}.png")
        bpy.ops.render.render(write_still=True)

        # Render Raw auxiliary normal pass of the 3D faceted crystal shards (restores AgX - Punchy cleanly!).
        # When a trailing frame has zero solid shards (e.g. f15 at u=1.0), emit a valid transparent neutral-normal
        # RGBA PNG (128, 128, 255, 0) at exact tile x tile dimensions so all 16 normal_00..15.png frames exist.
        normal_path = folder / f"normal_{fi:02d}.png"
        if solid_shard_objs:
            C.render_aux_normal_pass(
                sc,
                normal_path,
                solid_objects=solid_shard_objs,
                hide_objects=non_shard_objs,
                aux_samples=2 if allow_cpu_selftest else 4,
            )
        else:
            C.write_solid_rgba_png(normal_path, tile, tile, rgba=(128, 128, 255, 0))

        C.remove_objects_o1(frame_objs)
        C.remove_materials_o1(frame_mats)

    elapsed = time.monotonic() - started
    meta = C.get_scene_render_meta(sc)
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
        "shard_count": len(shards),
        "discharge_arc_pairs": len(arc_pairs),
        "replaces": list(spec["replaces"]),
        "seconds": round(elapsed, 2),
        **meta,
    }
