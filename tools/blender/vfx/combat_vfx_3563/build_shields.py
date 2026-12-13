"""Cycles builders for shield_impact_ripple and shield_break_shatter (Issue 3569 / 3563 Run 2).

6. shield_impact_ripple:
   Luminous translucent sci-fi energy-shield deflection impact: vivid ice-cyan/electric-teal
   splash at impact (f00..f03) propagating outward across a subtly curved, faceted refractive
   hexagonal energy lattice with shimmering electric-cyan-white -> teal-cerulean -> translucent
   sapphire ripple crests, crackling tangential surface arcs skimming the dome, and clean organic
   hex-lattice fadeout (f10..f15, ZERO wavy cookie-cutter rings, ZERO flat grey bullseye!).
7. shield_break_shatter:
   Curved 3D translucent hexagonal-lattice energy-shield catastrophic overload and shatter sharing
   the exact visual DNA of shield_impact_ripple (fine hex_scale=3.7 glowing cyan-cobalt lattice,
   deep translucent sapphire-glass barrier facets, glossy AgX-calibrated sheen): intense central
   white-cyan overload breach with branching fractal Voronoi stress-cracks racing across the dome
   (f00..f02), violent fracture into ~32 varied curved 3D Voronoi hex-lattice energy shards with
   sizzling thin cyan-white fractured edges tumbling in 3D depth plus an expanding disruption
   shock-ring and wispy ionized plasma vapor (f03..f08), eroding along glowing edges into soft
   drifting cyan plasma wisps and fading energy motes before cleanly vanishing by f15.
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


def _clip_poly_halfplane(poly_owned, mid_x, mid_y, nx, ny, owner_id):
    """Clip a 2D CCW polygon [( (x, y), edge_owner ), ...] against (p - mid) . n >= 0."""
    if not poly_owned:
        return []
    out = []
    m = len(poly_owned)
    for k in range(m):
        p0, own0 = poly_owned[k]
        p1, _ = poly_owned[(k + 1) % m]
        d0 = (p0[0] - mid_x) * nx + (p0[1] - mid_y) * ny
        d1 = (p1[0] - mid_x) * nx + (p1[1] - mid_y) * ny
        in0 = d0 >= -1e-9
        in1 = d1 >= -1e-9
        if in0 and in1:
            out.append((p0, own0))
        elif in0 and not in1:
            denom = d0 - d1
            t = max(0.0, min(1.0, d0 / denom)) if abs(denom) > 1e-12 else 0.0
            ix = p0[0] + (p1[0] - p0[0]) * t
            iy = p0[1] + (p1[1] - p0[1]) * t
            out.append((p0, own0))
            out.append(((ix, iy), owner_id))
        elif not in0 and in1:
            denom = d0 - d1
            t = max(0.0, min(1.0, d0 / denom)) if abs(denom) > 1e-12 else 1.0
            ix = p0[0] + (p1[0] - p0[0]) * t
            iy = p0[1] + (p1[1] - p0[1]) * t
            out.append(((ix, iy), own0))
    # Remove degenerate near-zero edges while preserving valid vertex owners
    cleaned = []
    for item in out:
        if cleaned and math.hypot(item[0][0] - cleaned[-1][0][0], item[0][1] - cleaned[-1][0][1]) < 1e-4:
            continue
        cleaned.append(item)
    if len(cleaned) >= 2 and math.hypot(cleaned[0][0][0] - cleaned[-1][0][0], cleaned[0][0][1] - cleaned[-1][0][1]) < 1e-4:
        cleaned.pop()
    return cleaned if len(cleaned) >= 3 else []


def _subdivide_fault_edge(p0, p1, seed_a, seed_b, seeds, base_seed):
    """Deterministically add subtle interlocking crystal teeth along a shared Voronoi fault edge."""
    dx = p1[0] - p0[0]
    dy = p1[1] - p0[1]
    elen = math.hypot(dx, dy)
    if elen < 0.16:
        return [p0]
    lo, hi = (seed_a, seed_b) if seed_a < seed_b else (seed_b, seed_a)
    nx = seeds[hi][0] - seeds[lo][0]
    ny = seeds[hi][1] - seeds[lo][1]
    nlen = max(math.hypot(nx, ny), 1e-6)
    nx /= nlen
    ny /= nlen
    edge_rng = random.Random(base_seed + lo * 131 + hi * 977)
    # Canonical endpoint ordering guarantees bit-identical teeth on both neighboring shards
    forward = (p0[0], p0[1]) < (p1[0], p1[1])
    pa, pb = (p0, p1) if forward else (p1, p0)
    max_off = min(0.028, elen * 0.11)
    if elen < 0.34:
        off = edge_rng.uniform(-max_off, max_off)
        mids = [(0.5 * (pa[0] + pb[0]) + nx * off, 0.5 * (pa[1] + pb[1]) + ny * off)]
    else:
        off1 = edge_rng.uniform(-max_off, max_off)
        off2 = edge_rng.uniform(-max_off, max_off)
        m1 = (pa[0] * 0.66 + pb[0] * 0.34 + nx * off1, pa[1] * 0.66 + pb[1] * 0.34 + ny * off1)
        m2 = (pa[0] * 0.33 + pb[0] * 0.67 + nx * off2, pa[1] * 0.33 + pb[1] * 0.67 + ny * off2)
        mids = [m1, m2]
    if not forward:
        mids.reverse()
    return [p0] + mids


def _generate_voronoi_dome_shards(rng, base_seed, dome_r=1.24):
    """Partition the curved shield dome into ~32 varied interlocking Voronoi energy-field shards.

    Returns (shards_list, fault_edges_list) where each shard stores its exact original dome polygon,
    fracture-edge flags (internal Voronoi faults vs soft outer dome rim), and 3D shatter dynamics,
    and fault_edges_list contains the shared internal fracture polylines for branching stress cracks.
    """
    seeds = []
    seed_rings = []
    # 1 off-center breach epicenter + varied concentric shatter bands + small crystal splinter wedges
    seeds.append((rng.uniform(-0.05, 0.06), rng.uniform(-0.05, 0.05)))
    seed_rings.append(0)

    ring_cfgs = (
        (6, 0.24, 0.36, 1),
        (11, 0.52, 0.74, 2),
        (12, 0.88, 1.10, 3),
    )
    for count, r_lo, r_hi, r_band in ring_cfgs:
        base_phase = rng.uniform(0.0, math.tau)
        for k in range(count):
            ang = base_phase + (k / float(count)) * math.tau + rng.uniform(-0.24, 0.24)
            rr = rng.uniform(r_lo, r_hi)
            seeds.append((math.cos(ang) * rr, math.sin(ang) * rr))
            seed_rings.append(r_band)

    # 4 extra smaller crystalline splinter seeds wedged organically in the inner/mid fracture zone
    for k in range(4):
        ang = (k / 4.0) * math.tau + rng.uniform(0.15, 0.72)
        rr = rng.uniform(0.38, 0.84)
        seeds.append((math.cos(ang) * rr, math.sin(ang) * rr))
        seed_rings.append(1 if rr < 0.55 else 2)

    # Initial 24-gon outer circular shield boundary (owner = -1 means soft outer dome fade, not fracture)
    disk_poly = [
        ((math.cos((k / 24.0) * math.tau) * dome_r, math.sin((k / 24.0) * math.tau) * dome_r), -1)
        for k in range(24)
    ]

    shards = []
    fault_edges = []
    seen_fault_pairs = set()

    for i, si in enumerate(seeds):
        poly = list(disk_poly)
        for j, sj in enumerate(seeds):
            if i == j:
                continue
            mid_x = 0.5 * (si[0] + sj[0])
            mid_y = 0.5 * (si[1] + sj[1])
            nx = si[0] - sj[0]
            ny = si[1] - sj[1]
            poly = _clip_poly_halfplane(poly, mid_x, mid_y, nx, ny, j)
            if not poly:
                break
        if len(poly) < 3:
            continue

        # Convex cell centroid is guaranteed strictly interior to the Voronoi shard
        cx = sum(p[0][0] for p in poly) / float(len(poly))
        cy = sum(p[0][1] for p in poly) / float(len(poly))

        # Subdivide internal Voronoi edges with deterministic shared crystal fault teeth
        poly_xy = []
        edge_is_frac = []
        m = len(poly)
        for k in range(m):
            p0, own = poly[k]
            p1, _ = poly[(k + 1) % m]
            if own >= 0:
                seg_pts = _subdivide_fault_edge(p0, p1, i, own, seeds, base_seed)
                for pt in seg_pts:
                    poly_xy.append(pt)
                    edge_is_frac.append(True)
                pair = (min(i, own), max(i, own))
                if pair not in seen_fault_pairs:
                    seen_fault_pairs.add(pair)
                    full_seg = seg_pts + [p1]
                    mid_r = math.hypot(0.5 * (p0[0] + p1[0]), 0.5 * (p0[1] + p1[1]))
                    fault_edges.append({
                        "pts_2d": full_seg,
                        "mid_r": mid_r,
                        "pair": pair,
                        "seed": base_seed + 4100 + pair[0] * 37 + pair[1] * 13,
                    })
            else:
                poly_xy.append(p0)
                edge_is_frac.append(False)

        rad_dist = math.hypot(cx, cy)
        if rad_dist > 1e-4:
            out_dir = Vector((cx / rad_dist, cy / rad_dist, 0.0))
        else:
            ang = rng.uniform(0.0, math.tau)
            out_dir = Vector((math.cos(ang), math.sin(ang), 0.0))
        # Slight tangential drift for natural non-robotic shatter burst
        tang = Vector((-out_dir.y, out_dir.x, 0.0))
        burst_dir = (out_dir + tang * rng.uniform(-0.16, 0.16)).normalized()

        ring = seed_rings[i]
        cz = _dome_z(rad_dist, max_r=1.54, apex=0.46)
        max_local_r = max(math.hypot(vx - cx, vy - cy) for vx, vy in poly_xy)
        # Varied per-ring shatter dynamics so shards spread in true 3D depth instead of piling into one wreath!
        # All shards strictly expire before u=1.0 (f15) so normal_15.png is neutral transparent (128, 128, 255, 0)!
        if ring == 0:
            delay = 0.015
            life = rng.uniform(0.56, 0.64)
            burst_dist = rng.uniform(0.22, 0.36)
            vz = rng.uniform(0.32, 0.48)
        elif ring == 1:
            delay = 0.035 + rng.uniform(0.0, 0.035)
            life = rng.uniform(0.66, 0.82)
            burst_dist = rng.uniform(0.26, 0.58)
            vz = rng.uniform(0.12, 0.38)
        elif ring == 2:
            delay = 0.055 + rng.uniform(0.0, 0.045)
            life = rng.uniform(0.76, 0.90)
            burst_dist = rng.uniform(0.30, 0.62)
            vz = rng.uniform(-0.10, 0.28)
        else:
            delay = 0.080 + rng.uniform(0.0, 0.050)
            life = rng.uniform(0.84, 0.94)
            burst_dist = rng.uniform(0.24, 0.48)
            vz = rng.uniform(-0.16, 0.22)
        # Sleek curved energy-glass barrier thickness (thin refined sci-fi shell, never chunky bricks!)
        thick = rng.uniform(0.022, 0.034) * (1.0 - 0.14 * (ring / 3.0))

        shards.append({
            "seed_idx": i,
            "poly_xy": poly_xy,
            "edge_is_frac": edge_is_frac,
            "center_xy": (cx, cy),
            "pos0": Vector((cx, cy, cz)),
            "dir": burst_dir,
            "local_r": max_local_r,
            "orig_r": rad_dist,
            "ring": ring,
            "thick": thick,
            "burst": burst_dist,
            "vz": vz,
            "spin": (
                rng.uniform(-4.4, 4.4) * (1.12 - 0.16 * ring),
                rng.uniform(-4.4, 4.4) * (1.12 - 0.16 * ring),
                rng.uniform(-2.4, 2.4),
            ),
            "delay": delay,
            "life": life,
            "noise_seed": rng.uniform(0.0, 19.0),
        })

    fault_edges.sort(key=lambda e: e["mid_r"])
    return shards, fault_edges


def _build_curved_dome_shard(scene, name, poly_xy, edge_is_frac, center_xy, thickness, location, rotation, mat, dome_max_r=1.54, dome_apex=0.46):
    """Build a genuinely curved 3D Voronoi energy-shield fragment with DomeUV and EdgeUV layers.

    Stores the exact pre-shatter dome (x0, y0) in UV map 'DomeUV' so the fine hex_scale=3.7 lattice
    of shield_impact_ripple rides continuously across every tumbling curved fragment, and stores
    (fracture_edge_01, orig_dome_r) in 'EdgeUV' for sizzling fractured edges and soft hex outer fade.
    """
    n = len(poly_xy)
    cx, cy = center_xy
    cz = _dome_z(math.hypot(cx, cy), max_r=dome_max_r, apex=dome_apex)
    hz = float(thickness) * 0.5

    # Determine which boundary vertices touch an internal fractured edge (vs outer soft dome rim)
    v_is_frac = [
        1.0 if (edge_is_frac[(k - 1) % n] or edge_is_frac[k]) else 0.0
        for k in range(n)
    ]

    verts = []
    dome_uvs = []
    edge_uvs = []

    def _push_v(ox, oy, z_off, frac_w):
        rr = math.hypot(ox, oy)
        oz = _dome_z(rr, max_r=dome_max_r, apex=dome_apex) + z_off
        verts.append((ox - cx, oy - cy, oz - cz))
        dome_uvs.append((ox, oy))
        edge_uvs.append((frac_w, rr))

    # Top surface: 0 = center, 1..n = ring1 (0.50), 1+n..2n = ring2 (0.86), 1+2n..3n = outer bevel (1.00)
    _push_v(cx, cy, hz, 0.0)
    for k, (px, py) in enumerate(poly_xy):
        _push_v(cx + (px - cx) * 0.50, cy + (py - cy) * 0.50, hz, 0.0)
    for k, (px, py) in enumerate(poly_xy):
        _push_v(cx + (px - cx) * 0.86, cy + (py - cy) * 0.86, hz, 0.24 * v_is_frac[k])
    for k, (px, py) in enumerate(poly_xy):
        _push_v(px, py, hz * 0.44, 1.0 * v_is_frac[k])

    # Bottom surface: b = center, b+1..b+n = ring1, b+1+n..b+2n = ring2, b+1+2n..b+3n = outer bevel
    b = 1 + 3 * n
    _push_v(cx, cy, -hz, 0.0)
    for k, (px, py) in enumerate(poly_xy):
        _push_v(cx + (px - cx) * 0.50, cy + (py - cy) * 0.50, -hz, 0.0)
    for k, (px, py) in enumerate(poly_xy):
        _push_v(cx + (px - cx) * 0.86, cy + (py - cy) * 0.86, -hz, 0.24 * v_is_frac[k])
    for k, (px, py) in enumerate(poly_xy):
        _push_v(px, py, -hz * 0.44, 1.0 * v_is_frac[k])

    faces = []
    smooth_flags = []
    # Top curved barrier faces (smooth-shaded for sleek refractive energy-glass sheen)
    for k in range(n):
        k2 = (k + 1) % n
        faces.append((0, 1 + k, 1 + k2))
        smooth_flags.append(True)
        faces.append((1 + k, 1 + n + k, 1 + n + k2, 1 + k2))
        smooth_flags.append(True)
        faces.append((1 + n + k, 1 + 2 * n + k, 1 + 2 * n + k2, 1 + n + k2))
        smooth_flags.append(False)
        # Thin beveled crystal fracture rim
        faces.append((1 + 2 * n + k, b + 1 + 2 * n + k, b + 1 + 2 * n + k2, 1 + 2 * n + k2))
        smooth_flags.append(False)
        # Bottom bevel + curved underside
        faces.append((b + 1 + 2 * n + k, b + 1 + n + k, b + 1 + n + k2, b + 1 + 2 * n + k2))
        smooth_flags.append(False)
        faces.append((b + 1 + n + k, b + 1 + k, b + 1 + k2, b + 1 + n + k2))
        smooth_flags.append(True)
        faces.append((b, b + 1 + k2, b + 1 + k))
        smooth_flags.append(True)

    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(verts, [], faces)
    mesh.materials.append(mat)
    for poly, is_sm in zip(mesh.polygons, smooth_flags):
        poly.material_index = 0
        poly.use_smooth = is_sm

    uv_dome = mesh.uv_layers.new(name="DomeUV")
    uv_edge = mesh.uv_layers.new(name="EdgeUV")
    for poly in mesh.polygons:
        for loop_idx in poly.loop_indices:
            v_idx = mesh.loops[loop_idx].vertex_index
            uv_dome.data[loop_idx].uv = dome_uvs[v_idx]
            uv_edge.data[loop_idx].uv = edge_uvs[v_idx]

    mesh.update()
    ob = bpy.data.objects.new(name, mesh)
    scene.collection.objects.link(ob)
    ob.location = tuple(location)
    ob.rotation_euler = Euler(rotation, "XYZ")
    return ob


def _make_shatter_shard_mat(name, u, tu, energy, alpha, crack_boost, dissolve_thresh, noise_seed):
    """Curved translucent fine hex-lattice energy-field shard shader matching shield_impact_ripple DNA.

    Combines exact hex_scale=3.7 seams and deep translucent sapphire hex interiors from
    shield_impact_ripple with noisy razor-thin electric-cyan fractured edges, per-hex overload
    flicker/dropout, and 4D fractal plasma edge-erosion dissolve as the barrier collapses.
    """
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")

    uv_dome = nt.nodes.new("ShaderNodeUVMap")
    uv_dome.uv_map = "DomeUV"

    uv_edge = nt.nodes.new("ShaderNodeUVMap")
    uv_edge.uv_map = "EdgeUV"
    sep_edge = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(uv_edge.outputs["UV"], sep_edge.inputs["Vector"])
    frac_edge_sock = sep_edge.outputs["X"]
    orig_r_sock = sep_edge.outputs["Y"]

    geo = nt.nodes.new("ShaderNodeNewGeometry")
    lw = nt.nodes.new("ShaderNodeLayerWeight")
    lw.inputs["Blend"].default_value = 0.42

    # Exact hexagonal energy lattice (IDENTICAL hex_scale=3.7 & seam profile to shield_impact_ripple!)
    d_hex, hex_rand = _build_exact_hex_grid_nodes(nt, uv_dome.outputs["UV"], hex_scale=3.7)

    # Razor-crisp glowing hex seams
    hex_seam = nt.nodes.new("ShaderNodeMapRange")
    hex_seam.interpolation_type = "SMOOTHSTEP"
    hex_seam.clamp = True
    hex_seam.inputs["From Min"].default_value = 0.405
    hex_seam.inputs["From Max"].default_value = 0.492
    hex_seam.inputs["To Min"].default_value = 0.0
    hex_seam.inputs["To Max"].default_value = 1.0
    nt.links.new(d_hex, hex_seam.inputs["Value"])

    # Animated per-hex overload shimmer & short-circuit pulse
    shim_w = nt.nodes.new("ShaderNodeMath")
    shim_w.operation = "MULTIPLY_ADD"
    shim_w.inputs[1].default_value = math.tau
    shim_w.inputs[2].default_value = float(u * 13.5 + noise_seed)
    nt.links.new(hex_rand, shim_w.inputs[0])

    shim_sin = nt.nodes.new("ShaderNodeMath")
    shim_sin.operation = "SINE"
    nt.links.new(shim_w.outputs[0], shim_sin.inputs[0])

    hex_shimmer = nt.nodes.new("ShaderNodeMapRange")
    hex_shimmer.clamp = True
    hex_shimmer.inputs["From Min"].default_value = -1.0
    hex_shimmer.inputs["From Max"].default_value = 1.0
    hex_shimmer.inputs["To Min"].default_value = 0.44
    hex_shimmer.inputs["To Max"].default_value = 1.24
    nt.links.new(shim_sin.outputs[0], hex_shimmer.inputs["Value"])

    # Soft hex-aligned outer dome fade (identical outer silhouette feel to shield_impact_ripple!)
    hex_edge_jit = nt.nodes.new("ShaderNodeMapRange")
    hex_edge_jit.inputs["From Min"].default_value = 0.0
    hex_edge_jit.inputs["From Max"].default_value = 1.0
    hex_edge_jit.inputs["To Min"].default_value = -0.10
    hex_edge_jit.inputs["To Max"].default_value = 0.10
    nt.links.new(hex_rand, hex_edge_jit.inputs["Value"])

    r_hex_fade = nt.nodes.new("ShaderNodeMath")
    r_hex_fade.operation = "ADD"
    nt.links.new(orig_r_sock, r_hex_fade.inputs[0])
    nt.links.new(hex_edge_jit.outputs["Result"], r_hex_fade.inputs[1])

    outer_fade = nt.nodes.new("ShaderNodeMapRange")
    outer_fade.interpolation_type = "SMOOTHSTEP"
    outer_fade.clamp = True
    outer_fade.inputs["From Min"].default_value = 0.90
    outer_fade.inputs["From Max"].default_value = 1.32
    outer_fade.inputs["To Min"].default_value = 1.0
    outer_fade.inputs["To Max"].default_value = 0.0
    nt.links.new(r_hex_fade.outputs[0], outer_fade.inputs["Value"])

    # High-frequency 4D plasma fracture & erosion turbulence in pre-shatter dome space
    p_nz = nt.nodes.new("ShaderNodeTexNoise")
    p_nz.noise_dimensions = "4D"
    p_nz.inputs["Scale"].default_value = 5.4
    p_nz.inputs["Detail"].default_value = 6.0
    p_nz.inputs["Roughness"].default_value = 0.68
    p_nz.inputs["Distortion"].default_value = 0.85
    p_nz.inputs["W"].default_value = float(u * 6.5 + noise_seed)
    nt.links.new(uv_dome.outputs["UV"], p_nz.inputs["Vector"])

    # Thin noisy sizzling fractured-edge glow (razor-thin plasma seam, NEVER a clunky solid tile border!)
    edge_tight = nt.nodes.new("ShaderNodeMapRange")
    edge_tight.interpolation_type = "SMOOTHSTEP"
    edge_tight.clamp = True
    edge_tight.inputs["From Min"].default_value = 0.36
    edge_tight.inputs["From Max"].default_value = 0.98
    edge_tight.inputs["To Min"].default_value = 0.0
    edge_tight.inputs["To Max"].default_value = 1.0
    nt.links.new(frac_edge_sock, edge_tight.inputs["Value"])

    edge_noise_mod = nt.nodes.new("ShaderNodeMapRange")
    edge_noise_mod.clamp = True
    edge_noise_mod.inputs["From Min"].default_value = 0.24
    edge_noise_mod.inputs["From Max"].default_value = 0.78
    edge_noise_mod.inputs["To Min"].default_value = 0.42
    edge_noise_mod.inputs["To Max"].default_value = 1.35
    nt.links.new(p_nz.outputs["Fac"], edge_noise_mod.inputs["Value"])

    edge_crackle_0 = nt.nodes.new("ShaderNodeMath")
    edge_crackle_0.operation = "MULTIPLY"
    nt.links.new(edge_tight.outputs["Result"], edge_crackle_0.inputs[0])
    nt.links.new(edge_noise_mod.outputs["Result"], edge_crackle_0.inputs[1])

    edge_crackle = nt.nodes.new("ShaderNodeMath")
    edge_crackle.operation = "MULTIPLY"
    edge_crackle.use_clamp = True
    edge_crackle.inputs[1].default_value = float(crack_boost)
    nt.links.new(edge_crackle_0.outputs[0], edge_crackle.inputs[0])

    # Organic edge-inward plasma erosion & per-hex short-circuit dissolve (f07..f14)
    if dissolve_thresh > 1e-4:
        # Erosion metric: lowest near fractured edges and random dark hexes so edges vaporize inward!
        inv_fe = nt.nodes.new("ShaderNodeMath")
        inv_fe.operation = "SUBTRACT"
        inv_fe.inputs[0].default_value = 1.0
        nt.links.new(frac_edge_sock, inv_fe.inputs[1])

        er_1 = nt.nodes.new("ShaderNodeMath")
        er_1.operation = "MULTIPLY"
        er_1.inputs[1].default_value = 0.34
        nt.links.new(inv_fe.outputs[0], er_1.inputs[0])

        er_2 = nt.nodes.new("ShaderNodeMath")
        er_2.operation = "MULTIPLY"
        er_2.inputs[1].default_value = 0.56
        nt.links.new(p_nz.outputs["Fac"], er_2.inputs[0])

        er_3 = nt.nodes.new("ShaderNodeMath")
        er_3.operation = "MULTIPLY"
        er_3.inputs[1].default_value = 0.22
        nt.links.new(hex_rand, er_3.inputs[0])

        er_12 = nt.nodes.new("ShaderNodeMath")
        er_12.operation = "ADD"
        nt.links.new(er_1.outputs[0], er_12.inputs[0])
        nt.links.new(er_2.outputs[0], er_12.inputs[1])

        er_val = nt.nodes.new("ShaderNodeMath")
        er_val.operation = "ADD"
        nt.links.new(er_12.outputs[0], er_val.inputs[0])
        nt.links.new(er_3.outputs[0], er_val.inputs[1])

        alive = nt.nodes.new("ShaderNodeMapRange")
        alive.interpolation_type = "SMOOTHSTEP"
        alive.clamp = True
        alive.inputs["From Min"].default_value = float(dissolve_thresh - 0.11)
        alive.inputs["From Max"].default_value = float(dissolve_thresh + 0.13)
        alive.inputs["To Min"].default_value = 0.0
        alive.inputs["To Max"].default_value = 1.0
        nt.links.new(er_val.outputs[0], alive.inputs["Value"])
        alive_sock = alive.outputs["Result"]

        # Burning ionized cyan erosion rim: 4 * alive * (1 - alive) peaks right at the dissolving front!
        inv_al = nt.nodes.new("ShaderNodeMath")
        inv_al.operation = "SUBTRACT"
        inv_al.inputs[0].default_value = 1.0
        nt.links.new(alive_sock, inv_al.inputs[1])

        ef_1 = nt.nodes.new("ShaderNodeMath")
        ef_1.operation = "MULTIPLY"
        nt.links.new(alive_sock, ef_1.inputs[0])
        nt.links.new(inv_al.outputs[0], ef_1.inputs[1])

        erode_front = nt.nodes.new("ShaderNodeMath")
        erode_front.operation = "MULTIPLY"
        erode_front.use_clamp = True
        erode_front.inputs[1].default_value = 4.2
        nt.links.new(ef_1.outputs[0], erode_front.inputs[0])
        erode_front_sock = erode_front.outputs[0]
    else:
        alive_const = nt.nodes.new("ShaderNodeValue")
        alive_const.outputs[0].default_value = 1.0
        alive_sock = alive_const.outputs[0]
        ef_const = nt.nodes.new("ShaderNodeValue")
        ef_const.outputs[0].default_value = 0.0
        erode_front_sock = ef_const.outputs[0]

    # Radial overload pulse across the dome (strongest near breach early, spreading outward as dome shatters!)
    wave_center = 0.22 + 0.95 * _ease_out(min(1.0, u * 1.45), 2.2)
    rad_diff = nt.nodes.new("ShaderNodeMath")
    rad_diff.operation = "SUBTRACT"
    rad_diff.inputs[1].default_value = float(wave_center)
    nt.links.new(orig_r_sock, rad_diff.inputs[0])

    rad_abs = nt.nodes.new("ShaderNodeMath")
    rad_abs.operation = "ABSOLUTE"
    nt.links.new(rad_diff.outputs[0], rad_abs.inputs[0])

    surge_band = nt.nodes.new("ShaderNodeMapRange")
    surge_band.interpolation_type = "SMOOTHSTEP"
    surge_band.clamp = True
    surge_band.inputs["From Min"].default_value = 0.0
    surge_band.inputs["From Max"].default_value = 0.72
    surge_band.inputs["To Min"].default_value = 1.18
    surge_band.inputs["To Max"].default_value = 0.54
    nt.links.new(rad_abs.outputs[0], surge_band.inputs["Value"])

    # Combine hex shimmer * surge_band * outer_fade for interior barrier energy
    en_0 = nt.nodes.new("ShaderNodeMath")
    en_0.operation = "MULTIPLY"
    nt.links.new(hex_shimmer.outputs["Result"], en_0.inputs[0])
    nt.links.new(surge_band.outputs["Result"], en_0.inputs[1])

    local_en = nt.nodes.new("ShaderNodeMath")
    local_en.operation = "MULTIPLY"
    local_en.use_clamp = True
    nt.links.new(en_0.outputs[0], local_en.inputs[0])
    nt.links.new(outer_fade.outputs["Result"], local_en.inputs[1])

    # Seam + Fresnel glass interior + sizzling fracture rim + burning erosion front
    seam_w = nt.nodes.new("ShaderNodeMath")
    seam_w.operation = "MULTIPLY_ADD"
    seam_w.inputs[1].default_value = 0.90
    seam_w.inputs[2].default_value = 0.17
    nt.links.new(hex_seam.outputs["Result"], seam_w.inputs[0])

    fres_w = nt.nodes.new("ShaderNodeMath")
    fres_w.operation = "MULTIPLY"
    fres_w.inputs[1].default_value = 0.36
    nt.links.new(lw.outputs["Fresnel"], fres_w.inputs[0])

    surf_body = nt.nodes.new("ShaderNodeMath")
    surf_body.operation = "ADD"
    nt.links.new(seam_w.outputs[0], surf_body.inputs[0])
    nt.links.new(fres_w.outputs[0], surf_body.inputs[1])

    body_en = nt.nodes.new("ShaderNodeMath")
    body_en.operation = "MULTIPLY"
    nt.links.new(local_en.outputs[0], body_en.inputs[0])
    nt.links.new(surf_body.outputs[0], body_en.inputs[1])

    edge_en_raw = nt.nodes.new("ShaderNodeMath")
    edge_en_raw.operation = "MULTIPLY"
    nt.links.new(edge_crackle.outputs[0], edge_en_raw.inputs[0])
    nt.links.new(outer_fade.outputs["Result"], edge_en_raw.inputs[1])

    edge_en = nt.nodes.new("ShaderNodeMath")
    edge_en.operation = "MULTIPLY"
    edge_en.inputs[1].default_value = 1.08
    nt.links.new(edge_en_raw.outputs[0], edge_en.inputs[0])

    erode_en = nt.nodes.new("ShaderNodeMath")
    erode_en.operation = "MULTIPLY"
    erode_en.inputs[1].default_value = 1.10
    nt.links.new(erode_front_sock, erode_en.inputs[0])

    tot_1 = nt.nodes.new("ShaderNodeMath")
    tot_1.operation = "ADD"
    nt.links.new(body_en.outputs[0], tot_1.inputs[0])
    nt.links.new(edge_en.outputs[0], tot_1.inputs[1])

    tot_en = nt.nodes.new("ShaderNodeMath")
    tot_en.operation = "ADD"
    nt.links.new(tot_1.outputs[0], tot_en.inputs[0])
    nt.links.new(erode_en.outputs[0], tot_en.inputs[1])

    # Exact shared AgX cyan-cobalt color ramp matching shield_impact_ripple!
    col_fac_a = nt.nodes.new("ShaderNodeMath")
    col_fac_a.operation = "MULTIPLY"
    col_fac_a.inputs[1].default_value = 0.56
    nt.links.new(local_en.outputs[0], col_fac_a.inputs[0])

    col_fac_b = nt.nodes.new("ShaderNodeMath")
    col_fac_b.operation = "MULTIPLY"
    col_fac_b.inputs[1].default_value = 0.44
    nt.links.new(hex_seam.outputs["Result"], col_fac_b.inputs[0])

    col_fac_c = nt.nodes.new("ShaderNodeMath")
    col_fac_c.operation = "MAXIMUM"
    nt.links.new(edge_en_raw.outputs[0], col_fac_c.inputs[0])
    nt.links.new(erode_front_sock, col_fac_c.inputs[1])

    col_sum1 = nt.nodes.new("ShaderNodeMath")
    col_sum1.operation = "ADD"
    nt.links.new(col_fac_a.outputs[0], col_sum1.inputs[0])
    nt.links.new(col_fac_b.outputs[0], col_sum1.inputs[1])

    col_fac = nt.nodes.new("ShaderNodeMath")
    col_fac.operation = "ADD"
    col_fac.use_clamp = True
    nt.links.new(col_sum1.outputs[0], col_fac.inputs[0])
    nt.links.new(col_fac_c.outputs[0], col_fac.inputs[1])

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

    # Glossy coated translucent energy-shield BSDF (matches shield_impact_ripple!)
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Roughness"].default_value = 0.07
    bsdf.inputs["Metallic"].default_value = 0.16
    if "IOR" in bsdf.inputs:
        bsdf.inputs["IOR"].default_value = 1.50
    if "Coat Weight" in bsdf.inputs:
        bsdf.inputs["Coat Weight"].default_value = 1.0
    if "Coat Roughness" in bsdf.inputs:
        bsdf.inputs["Coat Roughness"].default_value = 0.03
    nt.links.new(col_ramp.outputs["Color"], bsdf.inputs["Base Color"])
    if "Emission Color" in bsdf.inputs:
        nt.links.new(col_ramp.outputs["Color"], bsdf.inputs["Emission Color"])

    em_s = nt.nodes.new("ShaderNodeMath")
    em_s.operation = "MULTIPLY"
    em_s.inputs[1].default_value = float(7.2 * energy)
    nt.links.new(tot_en.outputs[0], em_s.inputs[0])
    if "Emission Strength" in bsdf.inputs:
        nt.links.new(em_s.outputs[0], bsdf.inputs["Emission Strength"])

    # Translucent energy-glass alpha: crisp on hex seams & sizzling fracture rim, deep translucent interior
    al_0 = nt.nodes.new("ShaderNodeMath")
    al_0.operation = "MULTIPLY"
    nt.links.new(tot_en.outputs[0], al_0.inputs[0])
    nt.links.new(alive_sock, al_0.inputs[1])

    al_out = nt.nodes.new("ShaderNodeMath")
    al_out.operation = "MULTIPLY"
    al_out.use_clamp = True
    al_out.inputs[1].default_value = float(0.92 * alpha)
    nt.links.new(al_0.outputs[0], al_out.inputs[0])

    tr = nt.nodes.new("ShaderNodeBsdfTransparent")
    mix = nt.nodes.new("ShaderNodeMixShader")
    nt.links.new(al_out.outputs[0], mix.inputs["Fac"])
    nt.links.new(tr.outputs[0], mix.inputs[1])
    nt.links.new(bsdf.outputs["BSDF"], mix.inputs[2])
    nt.links.new(mix.outputs[0], out.inputs["Surface"])
    return mat


def _make_shatter_shock_ring_mat(name, u, wave_r, env):
    """Turbulent expanding cyan-cobalt disruption shock-ring with hex-lattice interference shimmer."""
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")

    geo = nt.nodes.new("ShaderNodeNewGeometry")
    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(geo.outputs["Position"], sep.inputs["Vector"])

    xy_vec = nt.nodes.new("ShaderNodeCombineXYZ")
    nt.links.new(sep.outputs["X"], xy_vec.inputs["X"])
    nt.links.new(sep.outputs["Y"], xy_vec.inputs["Y"])
    xy_vec.inputs["Z"].default_value = 0.0

    rad = nt.nodes.new("ShaderNodeVectorMath")
    rad.operation = "LENGTH"
    nt.links.new(xy_vec.outputs["Vector"], rad.inputs[0])

    d_hex, _ = _build_exact_hex_grid_nodes(nt, xy_vec.outputs["Vector"], hex_scale=3.7)
    hex_seam = nt.nodes.new("ShaderNodeMapRange")
    hex_seam.interpolation_type = "SMOOTHSTEP"
    hex_seam.clamp = True
    hex_seam.inputs["From Min"].default_value = 0.40
    hex_seam.inputs["From Max"].default_value = 0.49
    hex_seam.inputs["To Min"].default_value = 0.55
    hex_seam.inputs["To Max"].default_value = 1.25
    nt.links.new(d_hex, hex_seam.inputs["Value"])

    nz = nt.nodes.new("ShaderNodeTexNoise")
    nz.noise_dimensions = "4D"
    nz.inputs["Scale"].default_value = 3.6
    nz.inputs["Detail"].default_value = 6.0
    nz.inputs["Roughness"].default_value = 0.68
    nz.inputs["Distortion"].default_value = 1.15
    nz.inputs["W"].default_value = float(u * 5.2 + 2.3)
    nt.links.new(geo.outputs["Position"], nz.inputs["Vector"])

    n_warp = nt.nodes.new("ShaderNodeMapRange")
    n_warp.inputs["From Min"].default_value = 0.22
    n_warp.inputs["From Max"].default_value = 0.78
    n_warp.inputs["To Min"].default_value = -0.14
    n_warp.inputs["To Max"].default_value = 0.14
    nt.links.new(nz.outputs["Fac"], n_warp.inputs["Value"])

    r_eff = nt.nodes.new("ShaderNodeMath")
    r_eff.operation = "ADD"
    nt.links.new(rad.outputs["Value"], r_eff.inputs[0])
    nt.links.new(n_warp.outputs["Result"], r_eff.inputs[1])

    diff = nt.nodes.new("ShaderNodeMath")
    diff.operation = "SUBTRACT"
    diff.inputs[1].default_value = float(wave_r)
    nt.links.new(r_eff.outputs[0], diff.inputs[0])

    norm = nt.nodes.new("ShaderNodeMath")
    norm.operation = "DIVIDE"
    norm.inputs[1].default_value = float(0.15 + 0.08 * u)
    nt.links.new(diff.outputs[0], norm.inputs[0])

    sq = nt.nodes.new("ShaderNodeMath")
    sq.operation = "MULTIPLY"
    nt.links.new(norm.outputs[0], sq.inputs[0])
    nt.links.new(norm.outputs[0], sq.inputs[1])

    neg = nt.nodes.new("ShaderNodeMath")
    neg.operation = "MULTIPLY"
    neg.inputs[1].default_value = -1.0
    nt.links.new(sq.outputs[0], neg.inputs[0])

    crest = nt.nodes.new("ShaderNodeMath")
    crest.operation = "EXPONENT"
    nt.links.new(neg.outputs[0], crest.inputs[0])

    # Break ring into wispy plasma arcs with 4D noise so it never looks like a robotic donut
    wisp = nt.nodes.new("ShaderNodeMapRange")
    wisp.interpolation_type = "SMOOTHSTEP"
    wisp.clamp = True
    wisp.inputs["From Min"].default_value = 0.30
    wisp.inputs["From Max"].default_value = 0.74
    wisp.inputs["To Min"].default_value = 0.12
    wisp.inputs["To Max"].default_value = 1.0
    nt.links.new(nz.outputs["Fac"], wisp.inputs["Value"])

    outer_fade = nt.nodes.new("ShaderNodeMapRange")
    outer_fade.interpolation_type = "SMOOTHSTEP"
    outer_fade.clamp = True
    outer_fade.inputs["From Min"].default_value = 1.12
    outer_fade.inputs["From Max"].default_value = 1.44
    outer_fade.inputs["To Min"].default_value = 1.0
    outer_fade.inputs["To Max"].default_value = 0.0
    nt.links.new(rad.outputs["Value"], outer_fade.inputs["Value"])

    m1 = nt.nodes.new("ShaderNodeMath")
    m1.operation = "MULTIPLY"
    nt.links.new(crest.outputs[0], m1.inputs[0])
    nt.links.new(wisp.outputs["Result"], m1.inputs[1])

    m2 = nt.nodes.new("ShaderNodeMath")
    m2.operation = "MULTIPLY"
    nt.links.new(m1.outputs[0], m2.inputs[0])
    nt.links.new(hex_seam.outputs["Result"], m2.inputs[1])

    ring_en = nt.nodes.new("ShaderNodeMath")
    ring_en.operation = "MULTIPLY"
    ring_en.use_clamp = True
    nt.links.new(m2.outputs[0], ring_en.inputs[0])
    nt.links.new(outer_fade.outputs["Result"], ring_en.inputs[1])

    col_ramp = nt.nodes.new("ShaderNodeValToRGB")
    el = col_ramp.color_ramp.elements
    el[0].position = 0.08
    el[0].color = (0.01, 0.24, 0.95, 1.0)
    el[1].position = 0.92
    el[1].color = (0.45, 0.99, 1.0, 1.0)
    e1 = el.new(0.50)
    e1.color = (0.02, 0.84, 1.0, 1.0)
    nt.links.new(ring_en.outputs[0], col_ramp.inputs["Fac"])

    em = nt.nodes.new("ShaderNodeEmission")
    nt.links.new(col_ramp.outputs["Color"], em.inputs["Color"])
    em_s = nt.nodes.new("ShaderNodeMath")
    em_s.operation = "MULTIPLY"
    em_s.inputs[1].default_value = float(15.5 * env)
    nt.links.new(ring_en.outputs[0], em_s.inputs[0])
    nt.links.new(em_s.outputs[0], em.inputs["Strength"])

    al = nt.nodes.new("ShaderNodeMath")
    al.operation = "MULTIPLY"
    al.use_clamp = True
    al.inputs[1].default_value = float(0.78 * env)
    nt.links.new(ring_en.outputs[0], al.inputs[0])

    tr = nt.nodes.new("ShaderNodeBsdfTransparent")
    mix = nt.nodes.new("ShaderNodeMixShader")
    nt.links.new(al.outputs[0], mix.inputs["Fac"])
    nt.links.new(tr.outputs[0], mix.inputs[1])
    nt.links.new(em.outputs[0], mix.inputs[2])
    nt.links.new(mix.outputs[0], out.inputs["Surface"])
    return mat


def _fault_arc_3d_pts(rng, pts_2d, rough=0.045, z_lift=0.035):
    """Lift a 2D Voronoi fault polyline onto the curved 3D shield dome with crisp fractal jitter."""
    out = []
    m = len(pts_2d)
    for k in range(m):
        p0 = pts_2d[k]
        z0 = _dome_z(math.hypot(p0[0], p0[1]), max_r=1.54, apex=0.46) + z_lift
        out.append(Vector((p0[0], p0[1], z0)))
        if k + 1 < m:
            p1 = pts_2d[k + 1]
            dx = p1[0] - p0[0]
            dy = p1[1] - p0[1]
            seg_len = math.hypot(dx, dy)
            if seg_len > 0.08:
                nx = -dy / seg_len
                ny = dx / seg_len
                mx = 0.5 * (p0[0] + p1[0]) + nx * rng.uniform(-rough, rough) * seg_len * 3.0
                my = 0.5 * (p0[1] + p1[1]) + ny * rng.uniform(-rough, rough) * seg_len * 3.0
                mz = _dome_z(math.hypot(mx, my), max_r=1.54, apex=0.46) + z_lift + rng.uniform(0.0, 0.018)
                out.append(Vector((mx, my, mz)))
    return out


def _shard_pose_at(sh, u):
    """Compute a curved Voronoi shard's (pos, rot, tu) at normalized sequence time u in [0, 1].

    At u == 0 (f00), keeps every shard at its exact intact dome origin pos0 with zero rotation so
    shared Voronoi fracture edges stay seamlessly aligned; on later frames, bounds only outward
    radial spread beyond orig_r while maintaining border_max_alpha == 0 across all 16 frames.
    """
    if u <= sh["delay"]:
        tu = 0.0
        # Hairline opening so individual fault cracks catch light on f01 without breaking the dome silhouette
        pre_lift = (u / max(sh["delay"], 1e-4)) * 0.022
        pos = sh["pos0"] + sh["dir"] * (pre_lift * 0.45) + Vector((0.0, 0.0, pre_lift))
        rot = (
            sh["spin"][0] * 0.015 * pre_lift,
            sh["spin"][1] * 0.015 * pre_lift,
            sh["spin"][2] * 0.010 * pre_lift,
        )
    else:
        tu = (u - sh["delay"]) / max(sh["life"] - sh["delay"], 1e-4)
        move = sh["burst"] * _ease_out(tu, 2.35)
        pos = sh["pos0"] + sh["dir"] * move + Vector((0.0, 0.0, sh["vz"] * (tu ** 0.90)))
        rot = (
            sh["spin"][0] * (tu ** 1.15),
            sh["spin"][1] * (tu ** 1.15),
            sh["spin"][2] * (tu ** 1.10),
        )

    # Preserve exact intact f00 dome positions (never pull outer shards inward before rupture!)
    # while clamping subsequent outward radial spread cleanly inside the tile safe zone.
    if u > 0.0:
        dist_xy = math.hypot(pos.x, pos.y)
        max_center_r = max(sh["orig_r"], 1.42 - sh["local_r"] * 0.92)
        if dist_xy > max_center_r and dist_xy > 1e-5:
            sc_back = max_center_r / dist_xy
            pos.x *= sc_back
            pos.y *= sc_back
    return pos, rot, tu


def build_shield_break_shatter(out_dir, tile=512, samples=32, allow_cpu_selftest=False):
    """Bake 16 RGBA frames for shield_break_shatter (Run 4 curved hex-lattice dome shatter + Raw normal aux pass)."""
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
        ambient_tint=(0.02, 0.05, 0.12),
        ambient_strength=0.12,
        volume_bounces=1,
        transparent_bounces=20,
        seed=spec["seed"],
    )
    # Match shield_impact_ripple's luminous cyan-cobalt lighting + crisp specular rim for tumbling curved shards
    C.add_area_light(sc, "shatter_key", (-3.0, 2.4, 5.2), (0.0, 0.0, 0.0), energy=1200.0, size=3.2, color=(0.56, 0.94, 1.0))
    C.add_area_light(sc, "shatter_rim", (3.2, -2.0, 4.0), (0.0, 0.0, 0.0), energy=820.0, size=2.8, color=(0.28, 0.58, 1.0))
    C.add_area_light(sc, "shatter_glint", (0.6, 1.4, 6.0), (0.0, 0.0, 0.0), energy=540.0, size=2.0, color=(0.86, 0.98, 1.0))

    rng = random.Random(spec["seed"])
    shards, fault_edges = _generate_voronoi_dome_shards(rng, spec["seed"], dome_r=1.24)

    # Select 12 close Voronoi shard pairs for brief inter-shard discharge arcs during early rupture (f02..f06)
    shard_by_seed = {sh["seed_idx"]: idx for idx, sh in enumerate(shards)}
    arc_pairs = []
    for fe in fault_edges:
        sa, sb = fe["pair"]
        if sa in shard_by_seed and sb in shard_by_seed and fe["mid_r"] < 0.96:
            arc_pairs.append((shard_by_seed[sa], shard_by_seed[sb]))
    rng.shuffle(arc_pairs)
    arc_pairs = arc_pairs[:12]

    # 16 soft drifting ionized energy motes born from eroding shard wakes (f06..f14, ZERO stick sparks!)
    motes = []
    for m_idx in range(16):
        sh = shards[m_idx % len(shards)]
        ang_jit = rng.uniform(-0.28, 0.28)
        ca, sa = math.cos(ang_jit), math.sin(ang_jit)
        d = sh["dir"]
        mdir = Vector((d.x * ca - d.y * sa, d.x * sa + d.y * ca, 0.0)).normalized()
        motes.append({
            "pos0": sh["pos0"] + sh["dir"] * (sh["burst"] * rng.uniform(0.32, 0.62)),
            "dir": mdir,
            "drift": rng.uniform(0.22, 0.48),
            "span": rng.uniform(0.11, 0.21),
            "delay": rng.uniform(0.32, 0.54),
            "life": rng.uniform(0.84, 0.96),
            "seed": spec["seed"] + 6200 + m_idx,
        })

    # Ionized cyan-cobalt volumetric plasma ramp matching shield_impact_ripple's AgX palette
    shatter_vapor_stops = (
        (0.06, (0.01, 0.14, 0.78)),
        (0.42, (0.01, 0.56, 1.00)),
        (0.76, (0.06, 0.92, 0.98)),
        (0.95, (0.58, 0.99, 1.00)),
    )

    for fi in range(FRAMES):
        u = fi / float(FRAMES - 1)
        frame_objs = []
        frame_mats = []
        solid_shard_objs = []
        non_shard_objs = []

        # 1. Central white-cyan overload breach flash & swirling apex plasma splash (f00..f03)
        breach_env = max(0.0, 1.0 - u / 0.30) ** 1.25
        if breach_env > 0.03:
            pt_ob = C.add_point_light(
                sc,
                f"sh_brk_pt_{fi}",
                (0.0, 0.0, 0.72),
                energy=1450.0 * breach_env,
                radius=0.28,
                color=(0.18, 0.94, 1.0),
            )
            frame_objs.append(pt_ob)
            f_rng = random.Random(spec["seed"] + 53 + fi * 11)
            m_fl = C.make_jagged_flash_mat(
                f"sh_brk_jfl_{fi}",
                color_inner=(0.68, 0.99, 1.0),
                color_outer=(0.01, 0.58, 1.0),
                strength=18.0 * breach_env,
                alpha=min(1.0, 1.30 * breach_env),
                noise_scale=4.0,
                noise_w=u * 5.0,
            )
            frame_mats.append(m_fl)
            sc_k = 0.42 + 0.56 * math.sin(min(1.0, (u + 0.10) * 4.8) * math.pi * 0.5)
            me = C.build_jagged_flash_mesh(
                f"sh_brk_jfl_me_{fi}",
                f_rng,
                radius_x=0.62 * sc_k,
                radius_y=0.62 * sc_k,
                radius_z=0.22 * sc_k,
                spike_amp=0.76,
                subdivisions=2,
            )
            me.materials.append(m_fl)
            fl_ob = C.add_instance_object(
                sc,
                f"sh_brk_jfl_ob_{fi}",
                me,
                location=(0.0, 0.0, 0.50),
                rotation=(0.0, 0.0, u * 2.2),
            )
            frame_objs.append(fl_ob)
            non_shard_objs.append(fl_ob)

            # Localized swirling ionized breach halo hugging the dome apex (matches shield_impact_ripple!)
            m_bv = C.make_volumetric_cloud_mat(
                f"sh_brk_bvol_{fi}",
                density_scale=4.8 * breach_env,
                smoke_color=(0.03, 0.22, 0.48),
                emit_inner=(0.82, 0.99, 1.0),
                emit_mid=(0.03, 0.84, 0.98),
                emit_outer=(0.04, 0.26, 0.94),
                emit_strength=20.0 * breach_env,
                noise_scale=4.2,
                noise_detail=6.0,
                noise_distortion=1.20,
                noise_w=1.4 + u * 5.0,
                radial_falloff=1.32,
                heat_bias=0.80,
                heat_power=1.60,
                wisp_min=0.36,
                wisp_max=0.74,
                warp_amp=0.42,
                swirl_strength=2.8 + 2.6 * u,
            )
            frame_mats.append(m_bv)
            bv_span = 1.02 + 0.96 * _ease_out(min(1.0, u * 3.0), 2.5)
            bv_ob = C.add_box_domain_mesh(sc, f"sh_brk_bvol_ob_{fi}", (bv_span, bv_span, 0.56), location=(0.0, 0.0, 0.44), mat=m_bv)
            frame_objs.append(bv_ob)
            non_shard_objs.append(bv_ob)

        # 2. Luminous expanding disruption shock-ring across the curved shield plane (f01..f08)
        if 0.05 <= u <= 0.62:
            ru = (u - 0.05) / 0.57
            ring_env = math.sin(min(1.0, (ru + 0.08) * 3.8) * math.pi * 0.5) * ((1.0 - ru) ** 1.10)
            if ring_env > 0.04:
                wave_r = 0.26 + 1.12 * _ease_out(ru, 2.2)
                m_ring = _make_shatter_shock_ring_mat(f"sh_brk_ring_{fi}", u=u, wave_r=wave_r, env=ring_env)
                frame_mats.append(m_ring)
                ring_ob = _add_curved_shield_dome(
                    sc,
                    f"sh_brk_ring_ob_{fi}",
                    radius=1.50,
                    wave_r=wave_r,
                    wave_amp=0.11 * ring_env,
                    rings=24,
                    segs=56,
                    mat=m_ring,
                )
                ring_ob.location = (0.0, 0.0, -0.04)
                frame_objs.append(ring_ob)
                non_shard_objs.append(ring_ob)

        # 3. Wispy trailing ionized cyan-blue plasma vapor curling off the ruptured dome (f01..f14, cleanly gone by f15!)
        if u <= 0.96:
            vp_rise = math.sin(min(1.0, (u + 0.04) * 5.2) * math.pi * 0.5)
            vp_late = max(0.0, (u - 0.26) / 0.70)
            vp_env = vp_rise * max(0.0, 1.0 - (vp_late ** 1.20)) * (0.12 ** (vp_late ** 1.05))
            if vp_env > 0.02:
                vapor_lobes = (
                    (0.35, 0.48, 1.96, 1.58, 1.8, 3.2),
                    (2.45, 0.52, 2.02, 1.54, 6.4, -3.0),
                    (4.55, 0.46, 1.90, 1.50, 11.2, 2.8),
                )
                for v_idx, (ang0, r_off, sx_max, sy_max, w_off, sw) in enumerate(vapor_lobes):
                    grow = 0.44 + 0.62 * _ease_out(u, 3.0)
                    ang = ang0 + 0.68 * u * (1.0 if sw > 0 else -1.0)
                    dist = r_off * (0.30 + 0.96 * _ease_out(u, 2.6))
                    sx = min(2.06, sx_max * grow)
                    sy = min(1.68, sy_max * grow)
                    max_cx = max(0.05, 1.44 - sx * 0.47)
                    max_cy = max(0.05, 1.44 - sy * 0.47)
                    vx = max(-max_cx, min(max_cx, math.cos(ang) * dist))
                    vy = max(-max_cy, min(max_cy, math.sin(ang) * dist))
                    m_vp = C.make_volumetric_cloud_mat(
                        f"sh_brk_vap_{fi}_{v_idx}",
                        density_scale=10.5 * vp_env,
                        smoke_color=(0.02, 0.14, 0.48),
                        smoke_rim_tint=(0.06, 0.72, 1.0),
                        emit_strength=20.0 * max(0.10, (1.0 - 0.84 * u) ** 1.15),
                        noise_scale=3.8 + v_idx * 0.35,
                        noise_detail=7.0,
                        noise_roughness=0.72,
                        noise_distortion=1.72,
                        noise_w=w_off + u * 11.5,
                        radial_falloff=1.22,
                        heat_bias=max(0.48, 0.88 - 0.32 * u),
                        heat_power=1.42,
                        wisp_min=min(0.58, 0.34 + 0.24 * (u ** 1.05)),
                        wisp_max=0.70,
                        warp_amp=0.58,
                        anisotropy=0.40,
                        swirl_strength=sw * (0.45 + 0.85 * u),
                        fire_ramp_stops=shatter_vapor_stops,
                        billow_mix=0.18,
                        billow_scale=3.8,
                    )
                    frame_mats.append(m_vp)
                    vp_ob = C.add_box_domain_mesh(
                        sc,
                        f"sh_brk_vap_ob_{fi}_{v_idx}",
                        (sx, sy, 0.88),
                        location=(vx, vy, -0.10 + 0.04 * v_idx),
                        rotation=(0.0, 0.0, ang),
                        mat=m_vp,
                    )
                    frame_objs.append(vp_ob)
                    non_shard_objs.append(vp_ob)

        # 4. ~32 curved 3D translucent Voronoi hex-lattice barrier shards (f00 intact cracking -> f03..08 shatter -> f09..14 edge-erode!)
        live_centers = {}
        for idx, sh in enumerate(shards):
            if u > sh["life"]:
                continue
            pos, rot, tu = _shard_pose_at(sh, u)
            live_centers[idx] = pos.copy()

            # Edge-inward plasma erosion ramps up smoothly from tu = 0.34 -> 1.0
            dissolve_t = max(0.0, (tu - 0.34) / 0.66)
            dissolve_thresh = 1.08 * (dissolve_t ** 1.12)
            fade = max(0.0, 1.0 - max(0.0, (tu - 0.56) / 0.44)) ** 1.15
            if fade < 0.05 or dissolve_thresh >= 1.04:
                continue

            # Fracture edge glow ignites as cracks open (subtle hairline at f00 near outer rim, blazing on rupture f01..f06!)
            if fi == 0:
                crack_boost = max(0.18, 1.05 - sh["orig_r"] * 0.72)
            else:
                crack_boost = (0.85 + 0.55 * math.sin(min(1.0, u * 4.5) * math.pi * 0.5)) * max(0.28, 1.0 - 0.55 * tu)
            energy = (1.15 - 0.42 * tu) * (0.45 + 0.55 * fade)

            m_sh = _make_shatter_shard_mat(
                f"sh_hex_shard_m_{fi}_{idx}",
                u=u,
                tu=tu,
                energy=energy,
                alpha=fade,
                crack_boost=crack_boost,
                dissolve_thresh=dissolve_thresh,
                noise_seed=sh["noise_seed"],
            )
            frame_mats.append(m_sh)
            sh_ob = _build_curved_dome_shard(
                sc,
                f"sh_hex_shard_{fi}_{idx}",
                poly_xy=sh["poly_xy"],
                edge_is_frac=sh["edge_is_frac"],
                center_xy=sh["center_xy"],
                thickness=sh["thick"],
                location=pos,
                rotation=rot,
                mat=m_sh,
            )
            frame_objs.append(sh_ob)
            solid_shard_objs.append(sh_ob)

        # 5. Branching fractal energy stress-cracks racing across the dome along Voronoi fault lines (f00..f03)
        if fi <= 3:
            crack_reach = 0.74 + 0.24 * fi
            crack_env = (1.0 if fi <= 2 else 0.55)
            max_faults = min(len(fault_edges), 14 + fi * 6)
            for f_idx, fe in enumerate(fault_edges[:max_faults]):
                if fe["mid_r"] > crack_reach:
                    continue
                if fi == 3 and (f_idx % 2 == 1):
                    continue
                r_atten = max(0.22, 1.0 - fe["mid_r"] / max(crack_reach * 1.15, 0.2))
                c_rng = random.Random(fe["seed"] + fi * 29)
                pts = _fault_arc_3d_pts(c_rng, fe["pts_2d"], rough=0.05, z_lift=0.040)
                pts = C.clamp_points_to_domain(pts, limit=1.34)
                m_fc = C.make_emissive_tube_mat(
                    f"sh_fc_c_{fi}_{f_idx}",
                    color=_lerp_rgb((0.72, 0.99, 1.0), (0.14, 0.88, 1.0), min(1.0, fe["mid_r"])),
                    strength=18.5 * crack_env * r_atten,
                    alpha=min(1.0, 1.25 * crack_env * r_atten),
                    edge_power=1.25,
                )
                m_fh = C.make_emissive_tube_mat(
                    f"sh_fc_h_{fi}_{f_idx}",
                    color=(0.02, 0.64, 1.0),
                    strength=8.5 * crack_env * r_atten,
                    alpha=min(0.76, 0.72 * crack_env * r_atten),
                    edge_power=1.90,
                )
                frame_mats.extend((m_fc, m_fh))
                n_p = len(pts)
                radii = [0.55 + 0.45 * math.sin((k / max(1, n_p - 1)) * math.pi) for k in range(n_p)]
                c_obs = C.add_layered_arc(
                    sc,
                    f"sh_stress_{fi}_{f_idx}",
                    pts,
                    core_bevel=0.011 * (0.65 + 0.55 * r_atten),
                    halo_bevel=0.032 * (0.65 + 0.55 * r_atten),
                    mat_core=m_fc,
                    mat_halo=m_fh,
                    radii=radii,
                )
                frame_objs.extend(c_obs)
                non_shard_objs.extend(c_obs)

        # 6. Brief high-voltage inter-shard discharge arcs snapping across freshly ruptured gaps (f02..f06)
        if 2 <= fi <= 6:
            au = (fi - 2) / 4.0
            arc_env = (1.0 - au) ** 0.95
            for a_idx, (p_a, p_b) in enumerate(arc_pairs):
                if p_a not in live_centers or p_b not in live_centers:
                    continue
                if (fi + a_idx * 3) % 4 == 3:
                    continue
                p0 = live_centers[p_a] + Vector((0.0, 0.0, 0.08))
                p1 = live_centers[p_b] + Vector((0.0, 0.0, 0.08))
                if (p1 - p0).length > 1.15:
                    continue
                a_rng = random.Random(spec["seed"] + 8100 + fi * 31 + a_idx * 7)
                pts = C.clamp_points_to_domain(_jagged_arc(a_rng, p0, p1, segments=7, rough=0.18), limit=1.36)
                m_c = C.make_emissive_tube_mat(
                    f"sh_arc_c_{fi}_{a_idx}",
                    color=_lerp_rgb((0.76, 0.99, 1.0), (0.14, 0.84, 1.0), au),
                    strength=15.0 * arc_env,
                    alpha=min(1.0, 1.15 * arc_env),
                    edge_power=1.35,
                )
                m_h = C.make_emissive_tube_mat(
                    f"sh_arc_h_{fi}_{a_idx}",
                    color=_lerp_rgb((0.02, 0.66, 1.0), (0.04, 0.24, 0.96), au),
                    strength=7.5 * arc_env,
                    alpha=min(0.72, 0.70 * arc_env),
                    edge_power=1.95,
                )
                frame_mats.extend((m_c, m_h))
                radii = [max(0.18, math.sin((k / float(max(1, len(pts) - 1))) * math.pi) ** 0.60) for k in range(len(pts))]
                arc_obs = C.add_layered_arc(
                    sc,
                    f"sh_brk_arc_{fi}_{a_idx}",
                    pts,
                    core_bevel=0.013 * (0.60 + 0.45 * arc_env),
                    halo_bevel=0.036 * (0.60 + 0.45 * arc_env),
                    mat_core=m_c,
                    mat_halo=m_h,
                    radii=radii,
                )
                frame_objs.extend(arc_obs)
                non_shard_objs.extend(arc_obs)

        # 7. Soft fading ionized energy motes drifting off eroding shard wakes (f05..f14, ZERO stick sparks!)
        if u <= 0.96:
            for m_idx, mt in enumerate(motes):
                if u < mt["delay"] or u > mt["life"]:
                    continue
                mu = (u - mt["delay"]) / max(mt["life"] - mt["delay"], 1e-4)
                m_env = math.sin(min(1.0, (mu + 0.08) * 3.8) * math.pi * 0.5) * ((1.0 - mu) ** 1.35)
                if m_env < 0.06:
                    continue
                mpos = mt["pos0"] + mt["dir"] * (mt["drift"] * _ease_out(mu, 2.0)) + Vector((0.0, 0.0, 0.14 * mu))
                r_xy = math.hypot(mpos.x, mpos.y)
                if r_xy > 1.34:
                    mpos.x *= 1.34 / r_xy
                    mpos.y *= 1.34 / r_xy
                m_rng = random.Random(mt["seed"])
                m_mat = C.make_jagged_flash_mat(
                    f"sh_mote_{fi}_{m_idx}",
                    color_inner=(0.48, 0.98, 1.0),
                    color_outer=(0.01, 0.46, 1.0),
                    strength=11.0 * m_env,
                    alpha=min(0.88, 0.92 * m_env),
                    noise_scale=5.0,
                    noise_w=u * 6.0 + m_idx,
                )
                frame_mats.append(m_mat)
                sp = mt["span"] * (0.72 + 0.48 * (1.0 - mu))
                me = C.build_jagged_flash_mesh(
                    f"sh_mote_me_{fi}_{m_idx}",
                    m_rng,
                    radius_x=sp,
                    radius_y=sp * 0.86,
                    radius_z=sp * 0.55,
                    spike_amp=0.45,
                    subdivisions=1,
                )
                me.materials.append(m_mat)
                m_ob = C.add_instance_object(
                    sc,
                    f"sh_mote_ob_{fi}_{m_idx}",
                    me,
                    location=mpos,
                    rotation=(mu * 1.4, mu * 1.1, m_idx * 0.7),
                )
                frame_objs.append(m_ob)
                non_shard_objs.append(m_ob)

        sc.frame_set(fi + 1)
        sc.render.filepath = str(folder / f"lit_{fi:02d}.png")
        bpy.ops.render.render(write_still=True)

        # Render Raw auxiliary normal pass of the curved 3D Voronoi shards (restores AgX - Punchy cleanly!).
        # On trailing f15 (u=1.0), solid_shard_objs is empty -> emit exact neutral transparent (128, 128, 255, 0).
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
        "fault_edge_count": len(fault_edges),
        "discharge_arc_pairs": len(arc_pairs),
        "replaces": list(spec["replaces"]),
        "seconds": round(elapsed, 2),
        **meta,
    }
