"""The Chorus (chorus) Pick A death flipbook builders: death_chorus_rupture and death_chorus_ichor.

Dark visceral living-hull rupture matching R542 Chorus ships under Cycles AgX:
- death_chorus_rupture: turbulent multi-layered asymmetric 3D volumetric spore and dark blood-vapor
  blast cloud (dark venous crimson-black outer mist + smoldering deep murky olive-amber core glow)
  bursting through jagged broken dark calcified chitin carapace plates and bone-ridge hull splinters,
  trailed by dark shredded organic membrane wisps and fine dark crimson aerosol droplets.
  ZERO bright salmon/orange spaghetti tubes, ZERO symmetrical wreaths, ZERO flat green circle.
- death_chorus_ichor: chaotic pressurized biological fluid/ichor splatter burst breaking symmetry
  completely: irregular asymmetric dark-crimson aerosol puff at core, curved whipping thin fluid
  ligaments breaking cleanly into droplets, and 90+ varied dark venous burgundy-crimson droplets,
  flat splashing blobs, and fine arterial spray mist with wet glossy speculars.
  ZERO caramel/peanut-butter symmetric starfish.
Both render true Cycles normal and roughness maps alongside color, flow, and thickness.
"""
from __future__ import annotations

import math
import pathlib
import random
import time

import bmesh
import bpy
from mathutils import Euler, Vector

import common
from specs import ASSETS

ASSET_RUPTURE = "death_chorus_rupture"
ASSET_ICHOR = "death_chorus_ichor"
SEED_RUPTURE = 356205
SEED_ICHOR = 356206


def _make_wet_organic_material(
    name: str,
    *,
    dark_color=(0.022, 0.004, 0.005),
    mid_color=(0.068, 0.008, 0.010),
    accent_color=(0.135, 0.014, 0.016),
    subsurface_weight: float = 0.18,
    subsurface_scale: float = 0.025,
    subsurface_radius=(0.70, 0.07, 0.05),
    roughness: float = 0.12,
    coat_weight: float = 1.0,
    coat_roughness: float = 0.03,
    transmission: float = 0.0,
    bump_scale: float = 16.0,
    bump_strength: float = 0.48,
    edge_bone_color=None,
):
    """Dark visceral wet PBR organic chitin/tissue/ichor shader (zero bright salmon or caramel glow)."""
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()

    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    tc = nt.nodes.new("ShaderNodeTexCoord")

    vor = nt.nodes.new("ShaderNodeTexVoronoi")
    vor.inputs["Scale"].default_value = float(bump_scale)
    nt.links.new(tc.outputs["Object"], vor.inputs["Vector"])

    nz = nt.nodes.new("ShaderNodeTexNoise")
    nz.inputs["Scale"].default_value = float(bump_scale * 0.55)
    nz.inputs["Detail"].default_value = 7.0
    nz.inputs["Roughness"].default_value = 0.66
    nt.links.new(tc.outputs["Object"], nz.inputs["Vector"])

    col_ramp = nt.nodes.new("ShaderNodeValToRGB")
    els = col_ramp.color_ramp.elements
    els[0].position = 0.22
    els[0].color = (dark_color[0], dark_color[1], dark_color[2], 1.0)
    els[1].position = 0.86
    els[1].color = (accent_color[0], accent_color[1], accent_color[2], 1.0)
    e_mid = els.new(0.58)
    e_mid.color = (mid_color[0], mid_color[1], mid_color[2], 1.0)
    nt.links.new(nz.outputs["Fac"], col_ramp.inputs["Fac"])

    if edge_bone_color is not None:
        # Expose pale calcified bone-ridge fractures along jagged broken carapace edges.
        geo = nt.nodes.new("ShaderNodeNewGeometry")
        pt = nt.nodes.new("ShaderNodeMapRange")
        pt.clamp = True
        pt.inputs["From Min"].default_value = 0.52
        pt.inputs["From Max"].default_value = 0.66
        pt.inputs["To Min"].default_value = 0.0
        pt.inputs["To Max"].default_value = 0.85
        nt.links.new(geo.outputs["Pointiness"], pt.inputs["Value"])

        mix_c = nt.nodes.new("ShaderNodeMix")
        mix_c.data_type = "RGBA"
        mix_c.inputs[7].default_value = (edge_bone_color[0], edge_bone_color[1], edge_bone_color[2], 1.0)
        nt.links.new(pt.outputs["Result"], mix_c.inputs[0])
        nt.links.new(col_ramp.outputs["Color"], mix_c.inputs[6])
        nt.links.new(mix_c.outputs[2], bsdf.inputs["Base Color"])
    else:
        nt.links.new(col_ramp.outputs["Color"], bsdf.inputs["Base Color"])

    bsdf.inputs["Metallic"].default_value = 0.0
    bsdf.inputs["Roughness"].default_value = float(roughness)
    bsdf.inputs["IOR"].default_value = 1.40
    bsdf.inputs["Subsurface Weight"].default_value = float(subsurface_weight)
    bsdf.inputs["Subsurface Scale"].default_value = float(subsurface_scale)
    bsdf.inputs["Subsurface Radius"].default_value = tuple(subsurface_radius)
    bsdf.inputs["Coat Weight"].default_value = float(coat_weight)
    bsdf.inputs["Coat Roughness"].default_value = float(coat_roughness)
    bsdf.inputs["Transmission Weight"].default_value = float(transmission)
    bsdf.inputs["Emission Strength"].default_value = 0.0

    mix_h = nt.nodes.new("ShaderNodeMath")
    mix_h.operation = "MULTIPLY_ADD"
    mix_h.inputs[1].default_value = 0.58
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


def _build_turbulent_bio_volume(
    name: str,
    *,
    seed_offset: float,
    lobe_specs: list[tuple[tuple[float, float, float], float]],
    outer_color=(0.032, 0.005, 0.007),
    mid_color=(0.115, 0.014, 0.015),
    core_emit_color=(0.30, 0.22, 0.028),
    den_base: float = 8.5,
    emit_base: float = 2.6,
):
    """Multi-lobe domain-warped 4D turbulent volumetric spore and dark blood-vapor cloud."""
    bpy.ops.mesh.primitive_cube_add(size=3.8, location=(0.0, 0.0, -0.06))
    vol_ob = bpy.context.object
    vol_ob.name = name

    mat = bpy.data.materials.new(name + "_mat")
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()

    out = nt.nodes.new("ShaderNodeOutputMaterial")
    vol = nt.nodes.new("ShaderNodeVolumePrincipled")
    geo = nt.nodes.new("ShaderNodeNewGeometry")

    w_node = nt.nodes.new("ShaderNodeValue")
    w_node.outputs[0].default_value = seed_offset
    spread_node = nt.nodes.new("ShaderNodeValue")
    spread_node.outputs[0].default_value = 1.0
    den_node = nt.nodes.new("ShaderNodeValue")
    den_node.outputs[0].default_value = float(den_base)
    em_node = nt.nodes.new("ShaderNodeValue")
    em_node.outputs[0].default_value = float(emit_base)

    # Strong 2-stage 4D curl/fBm domain warp so plumes billow like real fluid vapor (never a smooth circle).
    nz_warp = nt.nodes.new("ShaderNodeTexNoise")
    nz_warp.noise_dimensions = "4D"
    nz_warp.inputs["Scale"].default_value = 1.75
    nz_warp.inputs["Detail"].default_value = 5.0
    nz_warp.inputs["Roughness"].default_value = 0.68
    nt.links.new(geo.outputs["Position"], nz_warp.inputs["Vector"])
    nt.links.new(w_node.outputs[0], nz_warp.inputs["W"])

    warp_center = nt.nodes.new("ShaderNodeVectorMath")
    warp_center.operation = "SUBTRACT"
    warp_center.inputs[1].default_value = (0.5, 0.5, 0.5)
    nt.links.new(nz_warp.outputs["Color"], warp_center.inputs[0])

    warp_scale = nt.nodes.new("ShaderNodeVectorMath")
    warp_scale.operation = "SCALE"
    warp_scale.inputs["Scale"].default_value = 0.92
    nt.links.new(warp_center.outputs["Vector"], warp_scale.inputs[0])

    warped_pos = nt.nodes.new("ShaderNodeVectorMath")
    warped_pos.operation = "ADD"
    nt.links.new(geo.outputs["Position"], warped_pos.inputs[0])
    nt.links.new(warp_scale.outputs["Vector"], warped_pos.inputs[1])

    nz_detail = nt.nodes.new("ShaderNodeTexNoise")
    nz_detail.noise_dimensions = "4D"
    nz_detail.inputs["Scale"].default_value = 3.4
    nz_detail.inputs["Detail"].default_value = 9.0
    nz_detail.inputs["Roughness"].default_value = 0.72
    nt.links.new(warped_pos.outputs["Vector"], nz_detail.inputs["Vector"])
    nt.links.new(w_node.outputs[0], nz_detail.inputs["W"])

    # Combine multiple offset asymmetric breach lobes (smooth max of per-lobe radial falloffs).
    lobe_masks = []
    for loc, r_mult in lobe_specs:
        # Scale lobe center outward gently with spread_node.
        c_vec = nt.nodes.new("ShaderNodeVectorMath")
        c_vec.operation = "SCALE"
        c_vec.inputs[0].default_value = loc
        nt.links.new(spread_node.outputs[0], c_vec.inputs["Scale"])

        diff = nt.nodes.new("ShaderNodeVectorMath")
        diff.operation = "SUBTRACT"
        nt.links.new(warped_pos.outputs["Vector"], diff.inputs[0])
        nt.links.new(c_vec.outputs["Vector"], diff.inputs[1])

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
        fall.inputs["From Min"].default_value = 0.08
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

    billow = nt.nodes.new("ShaderNodeMapRange")
    billow.clamp = True
    billow.inputs["From Min"].default_value = 0.34
    billow.inputs["From Max"].default_value = 0.78
    billow.inputs["To Min"].default_value = 0.0
    billow.inputs["To Max"].default_value = 1.0
    nt.links.new(nz_detail.outputs["Fac"], billow.inputs["Value"])

    shaped = nt.nodes.new("ShaderNodeMath")
    shaped.operation = "MULTIPLY"
    nt.links.new(env_sock, shaped.inputs[0])
    nt.links.new(billow.outputs["Result"], shaped.inputs[1])

    feathered, edge_mask = common.add_spherical_edge_fade(nt, shaped.outputs["Value"], 1.32, 1.72)

    den_mul = nt.nodes.new("ShaderNodeMath")
    den_mul.operation = "MULTIPLY"
    nt.links.new(feathered, den_mul.inputs[0])
    nt.links.new(den_node.outputs[0], den_mul.inputs[1])
    nt.links.new(den_mul.outputs["Value"], vol.inputs["Density"])

    # Dark venous crimson-black outer vapor transitioning to dried-blood burgundy inner billows.
    col_ramp = nt.nodes.new("ShaderNodeValToRGB")
    cels = col_ramp.color_ramp.elements
    cels[0].position = 0.15
    cels[0].color = (outer_color[0], outer_color[1], outer_color[2], 1.0)
    cels[1].position = 0.80
    cels[1].color = (mid_color[0], mid_color[1], mid_color[2], 1.0)
    nt.links.new(shaped.outputs["Value"], col_ramp.inputs["Fac"])
    nt.links.new(col_ramp.outputs["Color"], vol.inputs["Color"])
    vol.inputs["Anisotropy"].default_value = 0.36

    # Smoldering murky olive-amber bioluminescent core glow deep inside the breach cavity only.
    core_len = nt.nodes.new("ShaderNodeVectorMath")
    core_len.operation = "LENGTH"
    nt.links.new(warped_pos.outputs["Vector"], core_len.inputs[0])

    core_fall = nt.nodes.new("ShaderNodeMapRange")
    core_fall.interpolation_type = "SMOOTHSTEP"
    core_fall.clamp = True
    core_fall.inputs["From Min"].default_value = 0.0
    core_fall.inputs["From Max"].default_value = 0.72
    core_fall.inputs["To Min"].default_value = 1.0
    core_fall.inputs["To Max"].default_value = 0.0
    nt.links.new(core_len.outputs["Value"], core_fall.inputs["Value"])

    core_pow = nt.nodes.new("ShaderNodeMath")
    core_pow.operation = "POWER"
    core_pow.inputs[1].default_value = 2.0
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

    vol.inputs["Emission Color"].default_value = (core_emit_color[0], core_emit_color[1], core_emit_color[2], 1.0)
    nt.links.new(em_mul.outputs["Value"], vol.inputs["Emission Strength"])

    nt.links.new(vol.outputs["Volume"], out.inputs["Volume"])
    vol_ob.data.materials.append(mat)
    return vol_ob, dict(w=w_node, spread=spread_node, den=den_node, em=em_node)


def _build_carapace_plate_mesh(name: str, rng: random.Random, length: float, width: float, thickness: float):
    """Jagged broken calcified chitin carapace plate with dorsal bone-ridge keel and irregular torn rim."""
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
        taper = max(0.24, 1.0 - 0.72 * (2.0 * u) ** 2 + rng.uniform(-0.18, 0.16))
        for iv in range(nv):
            v = (iv / (nv - 1)) - 0.5
            edge = iu in (0, nu - 1) or iv in (0, nv - 1)
            jag = rng.uniform(-0.24, 0.24) if edge else rng.uniform(-0.06, 0.06)
            x = u * length * (1.0 + jag)
            y = v * width * taper * (1.0 + jag)
            # Raised calcified bone ridge along central keel.
            keel = max(0.0, 1.0 - abs(v) * 2.6) * thickness * 0.85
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
    """Flat jagged tattered organic membrane strip (never a cylindrical curly noodle)."""
    bm = bmesh.new()
    segs = 7
    rows = []
    for k in range(segs):
        u = k / (segs - 1)
        x = (u - 0.5) * length
        # Serrated ragged width tapering to torn wisps at ends.
        w_loc = width * math.sin(max(0.06, min(0.94, u)) * math.pi) * rng.uniform(0.45, 1.28)
        y_off = curl * math.sin(u * math.pi * 1.4) * length * 0.16
        z_off = 0.03 * math.cos(u * math.pi * 2.0)
        th = 0.008 * (1.0 - 0.5 * abs(u - 0.5))
        v_l = bm.verts.new((x, y_off - w_loc * 0.5, z_off + th))
        v_c = bm.verts.new((x, y_off + rng.uniform(-0.15, 0.15) * w_loc, z_off + th * 1.4))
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
        poly.use_smooth = True
    me.update()
    return me


def _build_droplet_mesh(name: str, rng: random.Random, rx: float, ry: float, rz: float, flat: bool = False):
    """Irregular elongated biological blood droplet or flattened splash disc."""
    bm = bmesh.new()
    bmesh.ops.create_icosphere(bm, subdivisions=2, radius=1.0)
    for v in bm.verts:
        # Teardrop taper along -X tail.
        taper = 1.0 + 0.35 * v.co.x if not flat else 1.0
        bump = 1.0 + rng.uniform(-0.18, 0.18)
        v.co.x *= rx * bump
        v.co.y *= ry * max(0.32, taper) * bump
        v.co.z *= rz * (0.45 if flat else max(0.35, taper))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    for poly in me.polygons:
        poly.use_smooth = True
    me.update()
    return me


def _build_rupture_frame_geometry(t: float, mat_chitin, mat_bone, mat_membrane, mat_blood):
    """Build asymmetric broken calcified chitin carapace plates, bone splinters, tattered membranes, and blood spray."""
    solids = []
    rough_map = {}

    # Three asymmetric rupture vent corridors (deliberately unequal angles and weights).
    corridors = (0.42, 2.38, 4.18)
    corridor_bias = (1.18, 0.96, 0.80)
    drag = (1.0 - math.exp(-2.35 * t)) / (1.0 - math.exp(-2.35))

    # 1. 22 jagged broken calcified chitin carapace plates & 14 bone-ridge hull splinters.
    for i in range(36):
        sr = random.Random(SEED_RUPTURE + 100 + i)
        is_plate = i < 22
        if i < 28:
            c_idx = i % len(corridors)
            ang = corridors[c_idx] + sr.gauss(0.0, 0.42)
            r_mult = corridor_bias[c_idx]
        else:
            ang = sr.uniform(0.0, math.tau)
            r_mult = sr.uniform(0.68, 1.02)

        if is_plate:
            length = sr.uniform(0.24, 0.48)
            width = length * sr.uniform(0.45, 0.78)
            thick = width * sr.uniform(0.22, 0.38)
            me = _build_carapace_plate_mesh(f"chorus_carapace_{i:02d}", sr, length, width, thick)
            mat = mat_chitin
            r_val = 0.26
        else:
            length = sr.uniform(0.20, 0.42)
            width = length * sr.uniform(0.16, 0.30)
            thick = width * sr.uniform(0.45, 0.75)
            me = common.build_faceted_shard_mesh(
                f"chorus_bone_splinter_{i:02d}", sr, length, width, thick, asym=0.45, bevel_width=0.004
            )
            mat = mat_bone
            r_val = 0.30

        ob = bpy.data.objects.new(me.name, me)
        bpy.context.scene.collection.objects.link(ob)
        ob.data.materials.append(mat)

        start_r = sr.uniform(0.05, 0.22)
        # Keep ~30% of chitin & bone fragments tumbling across inner/mid radii (breaks hollow ring).
        if i % 3 == 0:
            end_r = min(0.95, sr.uniform(0.28, 0.78) * r_mult)
        else:
            end_r = min(1.48, sr.uniform(0.74, 1.34) * r_mult)
        delay = sr.uniform(0.0, 0.12)
        u = max(0.0, min(1.0, (t - delay * 0.5) / max(0.2, 1.0 - delay * 0.5)))
        udrag = (1.0 - math.exp(-2.25 * u)) / (1.0 - math.exp(-2.25))
        rr = start_r + (end_r - start_r) * udrag
        elev = sr.uniform(0.04, 0.32)
        ob.location = (math.cos(ang) * rr, math.sin(ang) * rr, elev * (0.4 + 0.6 * udrag))
        ob.rotation_euler = (
            sr.uniform(0.0, math.tau) + sr.uniform(-3.6, 3.6) * u,
            sr.uniform(0.0, math.tau) + sr.uniform(-3.6, 3.6) * u,
            ang + sr.uniform(-0.8, 0.8) + sr.uniform(-4.0, 4.0) * u,
        )
        sc_k = (0.80 + 0.26 * min(1.0, t * 2.5)) * (1.0 - 0.22 * (u ** 1.9))
        ob.scale = (sc_k, sc_k, sc_k)
        solids.append(ob)
        rough_map[ob.name] = r_val

    # 2. 18 dark shredded organic membrane wisps trailing asymmetrically behind the carapace plates.
    for j in range(18):
        mr = random.Random(SEED_RUPTURE + 300 + j)
        c_idx = j % len(corridors)
        ang = corridors[c_idx] + mr.gauss(0.0, 0.48)
        r_mult = corridor_bias[c_idx]
        me = _build_shredded_membrane_mesh(
            f"chorus_membrane_{j:02d}",
            mr,
            length=mr.uniform(0.24, 0.50),
            width=mr.uniform(0.065, 0.145),
            curl=mr.uniform(-1.0, 1.0),
        )
        ob = bpy.data.objects.new(me.name, me)
        bpy.context.scene.collection.objects.link(ob)
        ob.data.materials.append(mat_membrane)
        rr = mr.uniform(0.10, 0.34) + mr.uniform(0.28, 0.88) * r_mult * drag
        rr = min(1.42, rr)
        ob.location = (math.cos(ang) * rr, math.sin(ang) * rr, mr.uniform(0.04, 0.26))
        ob.rotation_euler = (
            mr.uniform(-0.6, 0.6) + 1.4 * t,
            mr.uniform(-0.6, 0.6) - 1.1 * t,
            ang + mr.uniform(-0.5, 0.5) + 0.8 * t,
        )
        sc_k = (0.72 + 0.35 * math.sin(min(1.0, t * 1.4) * math.pi * 0.5)) * (1.0 - 0.38 * (t ** 1.7))
        ob.scale = (max(0.2, sc_k), max(0.2, sc_k), max(0.2, sc_k))
        solids.append(ob)
        rough_map[ob.name] = 0.12

    # 3. 72 fine dark crimson arterial aerosol droplets spraying asymmetrically outward.
    shared_drop = _build_droplet_mesh("chorus_rupture_drop_base", random.Random(SEED_RUPTURE + 501), 1.5, 0.72, 0.65)
    shared_drop.materials.append(mat_blood)
    for k in range(72):
        dr = random.Random(SEED_RUPTURE + 600 + k)
        if k < 54:
            c_idx = k % len(corridors)
            ang = corridors[c_idx] + dr.gauss(0.0, 0.52)
            r_mult = corridor_bias[c_idx]
        else:
            ang = dr.uniform(0.0, math.tau)
            r_mult = dr.uniform(0.65, 1.05)
        delay = dr.uniform(0.0, 0.15)
        u = max(0.0, min(1.0, (t - delay * 0.5) / max(0.2, 1.0 - delay * 0.5)))
        udrag = (1.0 - math.exp(-2.1 * u)) / (1.0 - math.exp(-2.1))
        rr = min(1.52, (dr.uniform(0.12, 0.36) + dr.uniform(0.58, 1.24) * udrag) * r_mult)
        ob = bpy.data.objects.new(f"chorus_aerosol_drop_{k:02d}", shared_drop)
        bpy.context.scene.collection.objects.link(ob)
        ob.location = (math.cos(ang) * rr, math.sin(ang) * rr, dr.uniform(-0.14, 0.22))
        ob.rotation_euler = (dr.uniform(-0.4, 0.4), dr.uniform(-0.4, 0.4), ang)
        rad = dr.uniform(0.016, 0.044) * (1.0 - 0.32 * u)
        ob.scale = (rad * (1.2 + 0.5 * (1.0 - u)), rad, rad)
        solids.append(ob)
        rough_map[ob.name] = 0.07

    return solids, rough_map


def _build_ichor_frame_geometry(t: float, mball_res: float, mat_ichor, mat_bile):
    """Chaotic pressurized biological fluid/ichor splatter burst (asymmetric curved whipping ligaments + 96 droplets)."""
    solids = []
    rough_map = {}

    mb_data = bpy.data.metaballs.new("chorus_ichor_mball")
    mb_data.resolution = float(mball_res)
    mb_data.render_resolution = float(mball_res)
    mb_data.threshold = 0.62
    mb_obj = bpy.data.objects.new("chorus_ichor_fluid", mb_data)
    bpy.context.scene.collection.objects.link(mb_obj)
    mb_obj.data.materials.append(mat_ichor)

    rng = random.Random(SEED_ICHOR)
    drag = (1.0 - math.exp(-2.35 * t)) / (1.0 - math.exp(-2.35))

    # Asymmetric pressurized blowout arcs: bolder curved whipping arterial fluid ligaments breaking into droplets.
    arc_specs = [
        # (base_angle, curve_bend, reach, thickness, pinch_start, elements, offset_xy)
        (0.32, 0.52, 1.44, 0.135, 0.38, 14, (0.08, 0.04)),
        (0.78, -0.40, 1.28, 0.115, 0.42, 12, (0.10, 0.08)),
        (1.22, 0.58, 0.96, 0.102, 0.34, 10, (0.04, 0.10)),
        (2.34, -0.64, 1.36, 0.125, 0.40, 13, (-0.10, 0.06)),
        (2.78, 0.36, 0.88, 0.094, 0.32, 9, (-0.12, 0.02)),
        (3.88, -0.46, 1.22, 0.118, 0.44, 11, (-0.06, -0.10)),
        (4.40, 0.60, 0.84, 0.092, 0.30, 9, (0.02, -0.12)),
        (5.52, -0.40, 1.02, 0.105, 0.36, 10, (0.08, -0.06)),
    ]

    # Irregular pooled rupture splatter core early (f00..f06) tearing open organically.
    core_shrink = max(0.0, 1.0 - t * 1.25)
    if core_shrink > 0.05:
        for c_i in range(7):
            ca = rng.uniform(0.0, math.tau)
            cr = rng.uniform(0.04, 0.24) * (0.6 + 0.8 * t)
            el = mb_data.elements.new(type="ELLIPSOID")
            el.co = (math.cos(ca) * cr + 0.06, math.sin(ca) * cr + 0.03, rng.uniform(0.02, 0.10))
            r_c = rng.uniform(0.12, 0.21) * core_shrink
            el.radius = r_c
            el.size_x = rng.uniform(1.15, 1.75)
            el.size_y = rng.uniform(0.65, 1.0)
            el.size_z = 0.50
            el.rotation = Euler((0.0, 0.0, ca), "XYZ").to_quaternion()

    # Whipping asymmetric fluid ligaments stretching and pinching cleanly into broken chains of droplets.
    for a_idx, (base_a, bend, reach, thick, pinch_t, count, off_xy) in enumerate(arc_specs):
        for k in range(count):
            frac = k / max(1, count - 1)
            pinch_u = max(0.0, (t - pinch_t) / max(0.2, 1.0 - pinch_t))
            sep_boost = 1.0 + 0.44 * pinch_u * (frac ** 1.15)
            a = base_a + bend * (frac ** 1.25) * (0.45 + 0.55 * drag) + rng.uniform(-0.16, 0.16) * frac
            r_dist = min(1.48, reach * (0.10 + 0.90 * drag) * (0.18 + 0.84 * frac) * sep_boost)
            px = off_xy[0] + math.cos(a) * r_dist
            py = off_xy[1] + math.sin(a) * r_dist
            pz = 0.08 + rng.uniform(-0.04, 0.08) * (1.0 - 0.4 * frac)

            if pinch_u > 0.42 and (k % 3 == 1) and k < count - 2:
                continue

            el = mb_data.elements.new(type="ELLIPSOID")
            el.co = (px, py, pz)
            head_bulge = 1.45 if k >= count - 2 else (0.82 + 0.34 * ((k % 2) == 0))
            time_thin = max(0.50, 1.16 - 0.48 * (t ** 1.05))
            base_rad = thick * head_bulge * time_thin * rng.uniform(0.86, 1.24)
            el.radius = max(0.062, base_rad)
            stretch = (2.10 - 0.70 * pinch_u) if k < count - 1 else (1.42 - 0.28 * pinch_u)
            el.size_x = max(1.08, stretch)
            el.size_y = rng.uniform(0.55, 0.88)
            el.size_z = 0.52
            tangent_a = a + bend * 0.42 * frac
            el.rotation = Euler((0.0, 0.0, tangent_a), "XYZ").to_quaternion()

    bpy.context.view_layer.update()
    deps = bpy.context.evaluated_depsgraph_get()
    eval_ob = mb_obj.evaluated_get(deps)
    fluid_me = bpy.data.meshes.new_from_object(eval_ob)
    fluid_me.name = "chorus_ichor_fluid_mesh"
    for poly in fluid_me.polygons:
        poly.use_smooth = True
    bpy.data.objects.remove(mb_obj, do_unlink=True)
    if mb_data.users == 0:
        bpy.data.metaballs.remove(mb_data)
    fluid_ob = bpy.data.objects.new("chorus_ichor_fluid_mesh", fluid_me)
    bpy.context.scene.collection.objects.link(fluid_ob)
    fluid_ob.data.materials.append(mat_ichor)
    solids.append(fluid_ob)
    rough_map[fluid_ob.name] = 0.055

    # 96 varied irregular biological droplets, flat splashing blobs, and fine arterial spray mist.
    # Each used (shape, material) pair gets its own 1-slot shared mesh datablock so faces never collapse to slot 0
    # and no unused template mesh leaks across pose_frame() calls.
    drop_specs = (
        ("chorus_drop_tear", SEED_ICHOR + 701, 1.65, 0.72, 0.58, False),
        ("chorus_drop_splat", SEED_ICHOR + 702, 1.25, 0.98, 0.36, True),
        ("chorus_drop_bead", SEED_ICHOR + 703, 1.15, 0.85, 0.68, False),
    )
    drop_meshes: dict[tuple[int, str], bpy.types.Mesh] = {}
    spray_angles = [s[0] for s in arc_specs]
    for d_idx in range(96):
        dr = random.Random(SEED_ICHOR + 800 + d_idx)
        if d_idx < 72:
            src_a = spray_angles[d_idx % len(spray_angles)]
            ang = src_a + dr.gauss(0.0, 0.46)
            swirl = dr.uniform(-0.26, 0.26)
        else:
            ang = dr.uniform(0.0, math.tau)
            swirl = dr.uniform(-0.18, 0.18)

        delay = dr.uniform(0.0, 0.18)
        u = max(0.0, min(1.0, (t - delay * 0.45) / max(0.2, 1.0 - delay * 0.45)))
        udrag = (1.0 - math.exp(-2.15 * u)) / (1.0 - math.exp(-2.15))
        start_r = dr.uniform(0.06, 0.28)
        end_r = dr.uniform(0.22, 0.80) if (d_idx % 3 == 0) else dr.uniform(0.55, 1.50)
        rr = min(1.50, start_r + (end_r - start_r) * udrag)
        cur_a = ang + swirl * udrag

        shape_idx = d_idx % len(drop_specs)
        is_bile = d_idx % 6 == 0
        mat_tag = "bile" if is_bile else "ichor"
        mesh_key = (shape_idx, mat_tag)
        tmpl = drop_meshes.get(mesh_key)
        if tmpl is None:
            dname, dseed, rx, ry, rz, is_flat = drop_specs[shape_idx]
            tmpl = _build_droplet_mesh(f"{dname}_{mat_tag}", random.Random(dseed), rx, ry, rz, flat=is_flat)
            tmpl.materials.append(mat_bile if is_bile else mat_ichor)
            drop_meshes[mesh_key] = tmpl
        ob = bpy.data.objects.new(f"chorus_ichor_drop_{d_idx:03d}", tmpl)
        bpy.context.scene.collection.objects.link(ob)
        ob.location = (math.cos(cur_a) * rr + 0.04, math.sin(cur_a) * rr + 0.02, dr.uniform(0.04, 0.24))
        ob.rotation_euler = (dr.uniform(-0.4, 0.4), dr.uniform(-0.4, 0.4), cur_a + dr.uniform(-0.35, 0.35))
        is_blob = d_idx < 34
        rad = (dr.uniform(0.048, 0.092) if is_blob else dr.uniform(0.016, 0.042)) * (1.0 - 0.24 * u)
        ob.scale = (rad * (1.0 + 0.38 * (1.0 - u)), rad, rad)
        solids.append(ob)
        rough_map[ob.name] = 0.06

    return solids, rough_map


def _setup_chorus_lights(sc):
    """Crisp wet specular lighting + internal breach glow illuminating billowing dark blood vapor."""
    l_key = common.add_area_light(sc, "chorus_wet_key", (-2.8, 2.6, 4.6), energy=1150.0, size=1.8, color=(0.98, 0.92, 0.90))
    l_rim = common.add_area_light(sc, "chorus_crimson_rim", (3.2, -2.2, 2.0), energy=1180.0, size=2.4, color=(1.0, 0.46, 0.38))
    l_fill = common.add_area_light(sc, "chorus_olive_fill", (-0.6, -3.2, 3.2), energy=540.0, size=3.6, color=(0.82, 0.76, 0.36))
    l_spec = common.add_point_light(sc, "chorus_gloss_pin", (-1.1, 1.2, 3.4), energy=640.0, radius=0.10, color=(1.0, 0.97, 0.95))
    l_core = common.add_point_light(sc, "chorus_breach_core", (-0.06, 0.04, 0.12), energy=360.0, radius=0.35, color=(0.95, 0.72, 0.18))
    lights = [l_key, l_rim, l_fill, l_spec, l_core]
    for lo in lights:
        lo.visible_camera = False
    return lights


def build_scene_for_inspection(asset_key: str = ASSET_RUPTURE, cpu_fast: bool = False):
    sc = common.reset_scene(frame_end=16)
    common.setup_ortho_camera(sc)
    common.setup_world(sc, color=(0.025, 0.012, 0.014), strength=0.16)
    lights = _setup_chorus_lights(sc)

    if asset_key == ASSET_RUPTURE:
        vol_ob, vol_ctrl = _build_turbulent_bio_volume(
            "chorus_rupture_aerosol",
            seed_offset=2.3,
            lobe_specs=[
                ((-0.14, 0.12, 0.0), 0.98),
                ((0.36, -0.18, 0.03), 0.78),
                ((-0.18, -0.34, -0.04), 0.66),
            ],
            outer_color=(0.18, 0.026, 0.028),
            mid_color=(0.42, 0.052, 0.046),
            core_emit_color=(0.68, 0.54, 0.065),
            den_base=5.2,
            emit_base=11.0,
        )
        # Blackened calcified chitin (#1e1615) with pale cracked bone-ridge fracture rims.
        mat_chitin = _make_wet_organic_material(
            "chorus_chitin_mat",
            dark_color=(0.010, 0.007, 0.006),
            mid_color=(0.022, 0.015, 0.013),
            accent_color=(0.055, 0.034, 0.024),
            edge_bone_color=(0.17, 0.135, 0.082),
            subsurface_weight=0.06,
            roughness=0.25,
            coat_weight=0.78,
            coat_roughness=0.08,
            bump_scale=18.0,
            bump_strength=0.58,
        )
        # Calcified bone-ridge hull splinters.
        mat_bone = _make_wet_organic_material(
            "chorus_bone_mat",
            dark_color=(0.028, 0.018, 0.014),
            mid_color=(0.095, 0.072, 0.044),
            accent_color=(0.185, 0.145, 0.088),
            subsurface_weight=0.10,
            roughness=0.28,
            coat_weight=0.65,
            coat_roughness=0.09,
            bump_scale=20.0,
            bump_strength=0.50,
        )
        # Dark crimson-umber (#3b1114) shredded organic membrane wisps.
        mat_membrane = _make_wet_organic_material(
            "chorus_membrane_mat",
            dark_color=(0.026, 0.003, 0.004),
            mid_color=(0.062, 0.006, 0.008),
            accent_color=(0.145, 0.012, 0.014),
            subsurface_weight=0.22,
            roughness=0.12,
            coat_weight=1.0,
            coat_roughness=0.03,
            bump_scale=15.0,
            bump_strength=0.42,
        )
        # Dried-blood burgundy (#6e181d) aerosol droplets.
        mat_blood = _make_wet_organic_material(
            "chorus_blood_drop_mat",
            dark_color=(0.038, 0.003, 0.004),
            mid_color=(0.115, 0.008, 0.011),
            accent_color=(0.195, 0.016, 0.018),
            subsurface_weight=0.24,
            roughness=0.06,
            coat_weight=1.0,
            coat_roughness=0.02,
            bump_scale=12.0,
            bump_strength=0.20,
        )
        materials = (mat_chitin, mat_bone, mat_membrane, mat_blood)
    else:
        vol_ob, vol_ctrl = _build_turbulent_bio_volume(
            "chorus_ichor_aerosol",
            seed_offset=6.1,
            lobe_specs=[
                ((0.12, 0.08, 0.0), 0.90),
                ((-0.24, 0.16, 0.02), 0.68),
                ((-0.10, -0.26, -0.02), 0.60),
            ],
            outer_color=(0.20, 0.020, 0.024),
            mid_color=(0.48, 0.042, 0.044),
            core_emit_color=(0.46, 0.065, 0.035),
            den_base=3.8,
            emit_base=5.8,
        )
        # Deep dark venous burgundy-crimson (#3a090e .. #5e1217) glossy fluid.
        mat_ichor = _make_wet_organic_material(
            "chorus_ichor_mat",
            dark_color=(0.024, 0.002, 0.003),
            mid_color=(0.078, 0.005, 0.008),
            accent_color=(0.165, 0.014, 0.016),
            subsurface_weight=0.22,
            subsurface_scale=0.024,
            subsurface_radius=(0.80, 0.05, 0.04),
            roughness=0.048,
            coat_weight=1.0,
            coat_roughness=0.015,
            transmission=0.08,
            bump_scale=14.0,
            bump_strength=0.22,
        )
        # Dark murky ochre-bile (#4d3b14) secondary droplet accents.
        mat_bile = _make_wet_organic_material(
            "chorus_bile_mat",
            dark_color=(0.028, 0.016, 0.004),
            mid_color=(0.076, 0.046, 0.008),
            accent_color=(0.145, 0.092, 0.014),
            subsurface_weight=0.20,
            subsurface_scale=0.022,
            subsurface_radius=(0.55, 0.35, 0.05),
            roughness=0.055,
            coat_weight=1.0,
            coat_roughness=0.018,
            transmission=0.06,
            bump_scale=14.0,
            bump_strength=0.20,
        )
        materials = (mat_ichor, mat_bile)

    state = {"solids": [], "rough_map": {}}

    def pose_frame(i: int):
        t = i / 15.0
        for ob in state["solids"]:
            if ob.name in bpy.data.objects:
                data = ob.data
                bpy.data.objects.remove(ob, do_unlink=True)
                if data is not None and data.users == 0:
                    if data.id_type == "MESH":
                        bpy.data.meshes.remove(data)
                    elif data.id_type == "CURVE":
                        bpy.data.curves.remove(data)

        if asset_key == ASSET_RUPTURE:
            solids, rmap = _build_rupture_frame_geometry(t, *materials)
            vol_ctrl["spread"].outputs[0].default_value = 0.56 + 0.72 * (1.0 - (1.0 - t) ** 1.75)
            vol_ctrl["den"].outputs[0].default_value = max(
                1.2, 5.8 * (0.55 + 0.45 * math.sin(min(1.0, t * 1.45) * math.pi)) * (1.0 - 0.52 * (t ** 1.4))
            )
            vol_ctrl["em"].outputs[0].default_value = max(0.35, 13.5 * math.exp(-2.2 * t))
            vol_ctrl["w"].outputs[0].default_value = 2.3 + t * 3.6
            lights[-1].data.energy = max(40.0, 520.0 * math.exp(-2.4 * t))
        else:
            mball_res = 0.075 if cpu_fast else 0.036
            solids, rmap = _build_ichor_frame_geometry(t, mball_res, *materials)
            vol_ctrl["spread"].outputs[0].default_value = 0.48 + 0.68 * (1.0 - (1.0 - t) ** 1.8)
            vol_ctrl["den"].outputs[0].default_value = max(
                0.7, 4.2 * (0.48 + 0.52 * math.sin(min(1.0, t * 1.45) * math.pi)) * (1.0 - 0.60 * (t ** 1.3))
            )
            vol_ctrl["em"].outputs[0].default_value = max(0.18, 6.8 * math.exp(-2.6 * t))
            vol_ctrl["w"].outputs[0].default_value = 6.1 + t * 4.0
            lights[-1].data.energy = max(30.0, 320.0 * math.exp(-2.8 * t))
            lights[-1].data.color = (0.95, 0.20, 0.16)

        state["solids"] = solids
        state["rough_map"] = rmap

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
        return dict(asset=asset_key, faction_id=spec["faction_id"], phase="sim", skipped="cycles_3d_organic")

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
        transmission_bounces=6,
        volume_bounces=2,
        seed=seed,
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
