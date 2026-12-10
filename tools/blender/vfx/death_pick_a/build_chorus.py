"""The Chorus (chorus) Pick A death flipbook builders: death_chorus_rupture and death_chorus_ichor.

Replaces the 64x64 "status": "placeholder" atlases with real Cycles 3D organic bio-rupture geometry:
- death_chorus_rupture: 26 tearing dark-crimson/umber sculpted fibrous muscle & sinew strands,
  18 torn ragged chitin/flesh breach flaps with wet subsurface + cellular-bumped glossy speculars,
  and a dense dark-olive/amber volumetric organic aerosol mist.
- death_chorus_ichor: real Blender 3D Metaballs forming stretching wet viscous bio-ichor sheets,
  pinching fluid ligaments, and elongated glossy droplets + fine connecting mucus filaments +
  dark-olive organic aerosol spray.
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
    base_color=(0.22, 0.055, 0.042),
    subsurface_weight: float = 0.45,
    subsurface_radius=(1.0, 0.30, 0.18),
    roughness: float = 0.14,
    coat_weight: float = 1.0,
    coat_roughness: float = 0.04,
    transmission: float = 0.0,
    bump_scale: float = 14.0,
    bump_strength: float = 0.42,
    vein_tint=(0.38, 0.24, 0.055),
):
    """Wet subsurface + cellular-bumped glossy PBR organic flesh/ichor shader."""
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
    nz.inputs["Scale"].default_value = float(bump_scale * 0.65)
    nz.inputs["Detail"].default_value = 6.0
    nz.inputs["Roughness"].default_value = 0.62
    nt.links.new(tc.outputs["Object"], nz.inputs["Vector"])

    col_ramp = nt.nodes.new("ShaderNodeValToRGB")
    els = col_ramp.color_ramp.elements
    els[0].position = 0.20
    els[0].color = (base_color[0] * 0.55, base_color[1] * 0.55, base_color[2] * 0.55, 1.0)
    els[1].position = 0.82
    els[1].color = (vein_tint[0], vein_tint[1], vein_tint[2], 1.0)
    e_mid = els.new(0.55)
    e_mid.color = (base_color[0], base_color[1], base_color[2], 1.0)
    nt.links.new(nz.outputs["Fac"], col_ramp.inputs["Fac"])
    nt.links.new(col_ramp.outputs["Color"], bsdf.inputs["Base Color"])

    bsdf.inputs["Metallic"].default_value = 0.0
    bsdf.inputs["Roughness"].default_value = float(roughness)
    bsdf.inputs["IOR"].default_value = 1.40
    bsdf.inputs["Subsurface Weight"].default_value = float(subsurface_weight)
    bsdf.inputs["Subsurface Scale"].default_value = 0.08
    bsdf.inputs["Subsurface Radius"].default_value = tuple(subsurface_radius)
    bsdf.inputs["Coat Weight"].default_value = float(coat_weight)
    bsdf.inputs["Coat Roughness"].default_value = float(coat_roughness)
    bsdf.inputs["Transmission Weight"].default_value = float(transmission)

    # Subtle internal bio-wet sheen so deep shadows retain fleshy crimson-ochre legibility.
    bsdf.inputs["Emission Color"].default_value = (
        base_color[0] * 0.45 + vein_tint[0] * 0.25,
        base_color[1] * 0.45 + vein_tint[1] * 0.25,
        base_color[2] * 0.35 + vein_tint[2] * 0.15,
        1.0,
    )
    bsdf.inputs["Emission Strength"].default_value = 0.22

    # Combine Voronoi cellular pits + organic noise into a wet specular bump map.
    mix_h = nt.nodes.new("ShaderNodeMath")
    mix_h.operation = "MULTIPLY_ADD"
    mix_h.inputs[1].default_value = 0.55
    nt.links.new(vor.outputs["Distance"], mix_h.inputs[0])
    nt.links.new(nz.outputs["Fac"], mix_h.inputs[2])

    bump = nt.nodes.new("ShaderNodeBump")
    bump.inputs["Strength"].default_value = float(bump_strength)
    bump.inputs["Distance"].default_value = 0.03
    nt.links.new(mix_h.outputs["Value"], bump.inputs["Height"])
    nt.links.new(bump.outputs["Normal"], bsdf.inputs["Normal"])

    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])
    mat.use_fake_user = True
    return mat


def _build_organic_aerosol_volume(name: str, seed_offset: float = 0.0, den_base: float = 4.6):
    """Dense dark-olive and amber volumetric organic aerosol mist billowing out of the bio-rupture."""
    bpy.ops.mesh.primitive_cube_add(size=3.8, location=(0.0, 0.0, -0.10))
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
    rad_node = nt.nodes.new("ShaderNodeValue")
    rad_node.outputs[0].default_value = 1.35
    den_node = nt.nodes.new("ShaderNodeValue")
    den_node.outputs[0].default_value = float(den_base)

    vlen = nt.nodes.new("ShaderNodeVectorMath")
    vlen.operation = "LENGTH"
    nt.links.new(geo.outputs["Position"], vlen.inputs[0])

    nz = nt.nodes.new("ShaderNodeTexNoise")
    nz.noise_dimensions = "4D"
    nz.inputs["Scale"].default_value = 2.4
    nz.inputs["Detail"].default_value = 6.0
    nz.inputs["Roughness"].default_value = 0.68
    nt.links.new(geo.outputs["Position"], nz.inputs["Vector"])
    nt.links.new(w_node.outputs[0], nz.inputs["W"])

    r_norm = nt.nodes.new("ShaderNodeMath")
    r_norm.operation = "DIVIDE"
    nt.links.new(vlen.outputs["Value"], r_norm.inputs[0])
    nt.links.new(rad_node.outputs[0], r_norm.inputs[1])

    r_fall = nt.nodes.new("ShaderNodeMapRange")
    r_fall.interpolation_type = "SMOOTHSTEP"
    r_fall.clamp = True
    r_fall.inputs["From Min"].default_value = 0.12
    r_fall.inputs["From Max"].default_value = 1.0
    r_fall.inputs["To Min"].default_value = 1.0
    r_fall.inputs["To Max"].default_value = 0.0
    nt.links.new(r_norm.outputs["Value"], r_fall.inputs["Value"])

    billow = nt.nodes.new("ShaderNodeMapRange")
    billow.clamp = True
    billow.inputs["From Min"].default_value = 0.36
    billow.inputs["From Max"].default_value = 0.78
    billow.inputs["To Min"].default_value = 0.0
    billow.inputs["To Max"].default_value = 1.0
    nt.links.new(nz.outputs["Fac"], billow.inputs["Value"])

    shaped = nt.nodes.new("ShaderNodeMath")
    shaped.operation = "MULTIPLY"
    nt.links.new(r_fall.outputs["Result"], shaped.inputs[0])
    nt.links.new(billow.outputs["Result"], shaped.inputs[1])

    feathered, _ = common.add_spherical_edge_fade(nt, shaped.outputs["Value"], 1.44, 1.84)

    den_mul = nt.nodes.new("ShaderNodeMath")
    den_mul.operation = "MULTIPLY"
    nt.links.new(feathered, den_mul.inputs[0])
    nt.links.new(den_node.outputs[0], den_mul.inputs[1])
    nt.links.new(den_mul.outputs["Value"], vol.inputs["Density"])

    # Dark-olive / umber / amber aerosol mist (never neon green dots).
    vol.inputs["Color"].default_value = (0.16, 0.145, 0.052, 1.0)
    vol.inputs["Anisotropy"].default_value = 0.28
    vol.inputs["Emission Color"].default_value = (0.34, 0.29, 0.075, 1.0)
    em_mul = nt.nodes.new("ShaderNodeMath")
    em_mul.operation = "MULTIPLY"
    em_mul.inputs[1].default_value = 0.55
    nt.links.new(feathered, em_mul.inputs[0])
    nt.links.new(em_mul.outputs["Value"], vol.inputs["Emission Strength"])

    nt.links.new(vol.outputs["Volume"], out.inputs["Volume"])
    vol_ob.data.materials.append(mat)
    return vol_ob, dict(w=w_node, rad=rad_node, den=den_node)


def _make_knotted_tendon_mesh(name: str, points: list[tuple[float, float, float, float]], rings: int = 10):
    """Sculpted 3D fibrous muscle/sinew rope mesh with bumpy knotted ridges along a 3D spine."""
    bm = bmesh.new()
    n = len(points)
    ring_verts = []
    for i, (px, py, pz, rad) in enumerate(points):
        p = Vector((px, py, pz))
        if i == 0:
            tan = (Vector(points[1][:3]) - p).normalized()
        elif i == n - 1:
            tan = (p - Vector(points[-2][:3])).normalized()
        else:
            tan = (Vector(points[i + 1][:3]) - Vector(points[i - 1][:3])).normalized()
        if tan.length < 1e-6:
            tan = Vector((1.0, 0.0, 0.0))
        up = Vector((0.0, 0.0, 1.0)) if abs(tan.z) < 0.9 else Vector((0.0, 1.0, 0.0))
        bx = tan.cross(up).normalized()
        by = tan.cross(bx).normalized()
        row = []
        for k in range(rings):
            ang = math.tau * k / rings
            # Organic fibrous twist & ridge lumps along the sinew.
            ridge = 1.0 + 0.22 * math.sin(ang * 3.0 + i * 1.1) + 0.14 * math.cos(i * 2.3 - ang * 2.0)
            r_loc = max(0.004, rad * ridge)
            vpos = p + (bx * math.cos(ang) + by * math.sin(ang)) * r_loc
            row.append(bm.verts.new(vpos))
        ring_verts.append(row)

    for i in range(n - 1):
        r0 = ring_verts[i]
        r1 = ring_verts[i + 1]
        for k in range(rings):
            k1 = (k + 1) % rings
            bm.faces.new((r0[k], r1[k], r1[k1], r0[k1]))
    # Cap both ends.
    bm.faces.new(list(reversed(ring_verts[0])))
    bm.faces.new(ring_verts[-1])
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    for poly in me.polygons:
        poly.use_smooth = True
    me.update()
    return me


def _build_rupture_frame_geometry(t: float, rng: random.Random, mat_flesh, mat_chitin, mat_tendon):
    """Build one frame of tearing dark-crimson fibrous strands + ragged peeling chitin breach flaps."""
    solids = []
    rough_map = {}

    # 1. 26 fibrous muscle/sinew strands spanning across the widening rupture cleft and snapping unevenly.
    spread = 0.24 + 0.88 * (1.0 - (1.0 - t) ** 1.7)
    for i in range(26):
        sr = random.Random(SEED_RUPTURE + 100 + i)
        ang = math.tau * i / 26.0 + sr.uniform(-0.18, 0.18)
        ca, sa = math.cos(ang), math.sin(ang)
        snap_t = sr.uniform(0.24, 0.78)
        base_r = sr.uniform(0.026, 0.058)
        outer_len = sr.uniform(0.88, 1.46) * (0.65 + 0.35 * min(1.0, t * 2.5))
        wiggle_ph = sr.uniform(0.0, math.tau)

        if t < snap_t:
            # Stretched taut across the rupture cavity, thinning in the middle right before snapping.
            strain = t / snap_t
            pts = []
            for k in range(11):
                u = (k / 10.0) * 2.0 - 1.0  # -1..+1
                dist = u * outer_len * (0.55 + 0.45 * strain)
                side = 0.08 * math.sin(u * 4.5 + wiggle_ph) * (1.0 - 0.5 * strain)
                zz = 0.06 * math.cos(u * 3.0 + wiggle_ph) + 0.05
                neck = 1.0 - 0.62 * strain * (1.0 - u * u)
                rad = base_r * max(0.22, neck) * (0.65 + 0.45 * abs(u))
                pts.append((ca * dist - sa * side, sa * dist + ca * side, zz, rad))
            me = _make_knotted_tendon_mesh(f"chorus_tendon_{i:02d}", pts, rings=10)
            ob = bpy.data.objects.new(f"chorus_tendon_{i:02d}", me)
            bpy.context.scene.collection.objects.link(ob)
            ob.data.materials.append(mat_tendon)
            solids.append(ob)
            rough_map[ob.name] = 0.13
        else:
            # Snapped into two wet recoiling torn stumps!
            recoil = min(1.0, (t - snap_t) / max(0.22, 1.0 - snap_t))
            gap = 0.14 + 0.52 * (recoil ** 0.85)
            for side_sign in (-1.0, 1.0):
                pts = []
                for k in range(7):
                    u = k / 6.0  # 0 at torn snapped tip, 1 at outer root
                    r_dist = side_sign * (gap + (outer_len - gap) * u)
                    whip = (0.14 * math.sin(u * 5.0 + wiggle_ph + recoil * 5.0) * (1.0 - u))
                    zz = 0.05 + 0.07 * math.sin(u * math.pi + wiggle_ph)
                    rad = base_r * (0.28 + 0.82 * (u ** 0.7)) * (1.0 - 0.25 * recoil)
                    pts.append((ca * r_dist - sa * whip, sa * r_dist + ca * whip, zz, rad))
                me = _make_knotted_tendon_mesh(f"chorus_stump_{i:02d}_{int(side_sign > 0)}", pts, rings=8)
                ob = bpy.data.objects.new(f"chorus_stump_{i:02d}_{int(side_sign > 0)}", me)
                bpy.context.scene.collection.objects.link(ob)
                ob.data.materials.append(mat_tendon)
                solids.append(ob)
                rough_map[ob.name] = 0.14

    # 2. 18 ragged torn organic chitin/flesh breach flaps peeling back outward around the rupture.
    for j in range(18):
        fr = random.Random(SEED_RUPTURE + 300 + j)
        ang = math.tau * j / 18.0 + fr.uniform(-0.22, 0.22)
        dist = spread * fr.uniform(0.45, 1.28)
        me = common.build_faceted_shard_mesh(
            f"chorus_flap_{j:02d}",
            fr,
            length=fr.uniform(0.26, 0.50),
            width=fr.uniform(0.18, 0.34),
            thickness=fr.uniform(0.06, 0.13),
            asym=0.45,
        )
        # Organic smooth shading + fleshy displacement lumps.
        for v in me.vertices:
            v.co.x += fr.uniform(-0.025, 0.025)
            v.co.y += fr.uniform(-0.025, 0.025)
            v.co.z += fr.uniform(-0.02, 0.02)
        for poly in me.polygons:
            poly.use_smooth = True
        me.update()
        ob = bpy.data.objects.new(f"chorus_flap_{j:02d}", me)
        bpy.context.scene.collection.objects.link(ob)
        is_chitin = (j % 3 == 0)
        ob.data.materials.append(mat_chitin if is_chitin else mat_flesh)
        ob.location = (math.cos(ang) * dist, math.sin(ang) * dist, fr.uniform(-0.08, 0.16))
        ob.rotation_euler = (
            fr.uniform(-0.5, 0.5) + 0.9 * t,
            fr.uniform(-0.5, 0.5) - 0.7 * t,
            ang + fr.uniform(-0.4, 0.4) + 0.6 * t,
        )
        sc_k = (0.72 + 0.34 * min(1.0, t * 3.0)) * (1.0 - 0.25 * (t ** 1.8))
        ob.scale = (sc_k, sc_k, sc_k)
        solids.append(ob)
        rough_map[ob.name] = 0.28 if is_chitin else 0.14

    return solids, rough_map


def _build_ichor_frame_geometry(t: float, mball_res: float, mat_ichor, mat_mucus):
    """Build one frame of real Blender Metaballs forming viscous wet bio-ichor sheets & droplets."""
    solids = []
    rough_map = {}

    mb_data = bpy.data.metaballs.new("chorus_ichor_mball")
    mb_data.resolution = float(mball_res)
    mb_data.render_resolution = float(mball_res)
    mb_data.threshold = 0.55
    mb_obj = bpy.data.objects.new("chorus_ichor_fluid", mb_data)
    bpy.context.scene.collection.objects.link(mb_obj)
    mb_obj.data.materials.append(mat_ichor)

    # 5 pressurized directional ichor blowout sheets that merge at center (early), stretch into webbed
    # ligaments (mid), and pinch off into asymmetric glossy teardrop blobs (late).
    rng = random.Random(SEED_ICHOR)
    jet_angles = [0.22, 1.48, 2.75, 4.10, 5.32]
    for j_idx, base_a in enumerate(jet_angles):
        # 11 metaball packets per directional jet + sheet bridges = 55+ interacting fluid elements!
        for k in range(11):
            frac = k / 10.0
            a = base_a + rng.uniform(-0.34, 0.34) * (0.4 + 0.6 * frac)
            reach = rng.uniform(0.62, 1.46) * (0.38 + 0.62 * frac)
            drag = (1.0 - math.exp(-2.3 * t)) / (1.0 - math.exp(-2.3))
            # Core mass stays pooled early, then accelerates outward and breaks apart.
            r_dist = reach * (0.14 + 0.86 * drag) * (0.65 + 0.55 * frac)
            r_dist = min(1.52, r_dist)
            swirl = 0.16 * math.sin(frac * 5.0 + j_idx + t * 3.0)
            px = math.cos(a + swirl) * r_dist
            py = math.sin(a + swirl) * r_dist
            pz = rng.uniform(-0.08, 0.12) * (1.0 - 0.5 * frac)

            el = mb_data.elements.new(type="ELLIPSOID" if k % 2 == 0 else "CAPSULE")
            el.co = (px, py, pz)
            # Early frames: wide overlapping fluid sheets; late frames: tighter pinched droplets!
            sheet_k = (1.30 - 0.50 * (t ** 1.15)) * (1.0 - 0.32 * frac)
            base_rad = rng.uniform(0.13, 0.25) * max(0.36, sheet_k)
            el.radius = base_rad
            stretch = 1.65 + 1.10 * math.sin(min(1.0, t * 1.4) * math.pi) * (1.0 - 0.3 * frac)
            el.size_x = base_rad * stretch
            el.size_y = base_rad * rng.uniform(0.65, 1.05)
            el.size_z = base_rad * 0.55
            el.rotation = Vector((0.0, 0.0, 1.0)).rotation_difference(Vector((math.cos(a), math.sin(a), 0.0)))
            # Keep yaw aligned along flow direction cleanly via Euler->Quaternion.
            el.rotation = Euler((0.0, 0.0, a + swirl), "XYZ").to_quaternion()

    # Convert metaball to evaluated mesh for crisp normal/roughness pass rendering as well.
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
    rough_map[fluid_ob.name] = 0.06

    # 20 thin wet stretching mucus/ichor ligaments webbing between separating jets.
    for m_idx in range(20):
        mr = random.Random(SEED_ICHOR + 500 + m_idx)
        a0 = jet_angles[m_idx % len(jet_angles)] + mr.uniform(-0.22, 0.22)
        a1 = jet_angles[(m_idx + 1) % len(jet_angles)] + mr.uniform(-0.22, 0.22)
        drag = (1.0 - math.exp(-2.2 * t)) / (1.0 - math.exp(-2.2))
        r0 = mr.uniform(0.28, 1.05) * (0.25 + 0.75 * drag)
        r1 = mr.uniform(0.28, 1.05) * (0.25 + 0.75 * drag)
        p0 = Vector((math.cos(a0) * r0, math.sin(a0) * r0, mr.uniform(-0.04, 0.06)))
        p1 = Vector((math.cos(a1) * r1, math.sin(a1) * r1, mr.uniform(-0.04, 0.06)))
        # Ligaments thin and snap after t=0.68.
        if t > 0.68 + (m_idx % 5) * 0.06:
            continue
        pts = []
        for k in range(7):
            u = k / 6.0
            p = p0.lerp(p1, u)
            sag = math.sin(u * math.pi) * 0.09 * (1.0 + t)
            p.x += math.cos((a0 + a1) * 0.5) * sag
            p.y += math.sin((a0 + a1) * 0.5) * sag
            neck = 0.35 + 0.65 * abs(u - 0.5) * 2.0
            rad = mr.uniform(0.012, 0.026) * neck * max(0.25, 1.0 - 0.65 * t)
            pts.append((p.x, p.y, p.z, rad))
        me = _make_knotted_tendon_mesh(f"chorus_ligament_{m_idx:02d}", pts, rings=8)
        ob = bpy.data.objects.new(f"chorus_ligament_{m_idx:02d}", me)
        bpy.context.scene.collection.objects.link(ob)
        ob.data.materials.append(mat_mucus)
        solids.append(ob)
        rough_map[ob.name] = 0.07

    return solids, rough_map


def _setup_chorus_lights(sc):
    """Crisp wet specular key + warm amber rim + organic olive fill so wet flesh/ichor gleams."""
    l_key = common.add_area_light(sc, "chorus_wet_key", (-2.6, 2.8, 4.5), energy=1100.0, size=2.4, color=(1.0, 0.94, 0.84))
    l_rim = common.add_area_light(sc, "chorus_amber_rim", (3.2, -2.2, 2.2), energy=880.0, size=2.2, color=(1.0, 0.78, 0.38))
    l_fill = common.add_area_light(sc, "chorus_olive_fill", (0.2, -3.0, 3.8), energy=420.0, size=4.2, color=(0.72, 0.76, 0.42))
    l_spec = common.add_point_light(sc, "chorus_wet_catchlight", (-0.8, 1.0, 3.2), energy=480.0, radius=0.14, color=(1.0, 0.96, 0.88))
    return [l_key, l_rim, l_fill, l_spec]


def build_scene_for_inspection(asset_key: str = ASSET_RUPTURE, cpu_fast: bool = False):
    sc = common.reset_scene(frame_end=16)
    common.setup_ortho_camera(sc)
    common.setup_world(sc, color=(0.045, 0.036, 0.022), strength=0.22)
    lights = _setup_chorus_lights(sc)

    if asset_key == ASSET_RUPTURE:
        vol_ob, vol_ctrl = _build_organic_aerosol_volume("chorus_rupture_aerosol", seed_offset=2.1, den_base=5.2)
        mat_flesh = _make_wet_organic_material(
            "chorus_flesh_mat", base_color=(0.24, 0.048, 0.042), vein_tint=(0.42, 0.18, 0.07),
            roughness=0.13, coat_weight=1.0, coat_roughness=0.04, bump_strength=0.48,
        )
        mat_chitin = _make_wet_organic_material(
            "chorus_chitin_mat", base_color=(0.15, 0.11, 0.048), vein_tint=(0.30, 0.25, 0.09),
            subsurface_weight=0.15, roughness=0.26, coat_weight=0.85, coat_roughness=0.09, bump_strength=0.55,
        )
        mat_tendon = _make_wet_organic_material(
            "chorus_tendon_mat", base_color=(0.30, 0.068, 0.052), vein_tint=(0.48, 0.24, 0.09),
            subsurface_weight=0.52, roughness=0.11, coat_weight=1.0, coat_roughness=0.03, bump_strength=0.40,
        )
        materials = (mat_flesh, mat_chitin, mat_tendon)
    else:
        vol_ob, vol_ctrl = _build_organic_aerosol_volume("chorus_ichor_aerosol", seed_offset=5.7, den_base=3.8)
        mat_ichor = _make_wet_organic_material(
            "chorus_ichor_mat", base_color=(0.22, 0.082, 0.026), vein_tint=(0.48, 0.32, 0.065),
            subsurface_weight=0.58, subsurface_radius=(1.0, 0.62, 0.18),
            roughness=0.055, coat_weight=1.0, coat_roughness=0.02, transmission=0.22,
            bump_scale=10.0, bump_strength=0.26,
        )
        mat_mucus = _make_wet_organic_material(
            "chorus_mucus_mat", base_color=(0.28, 0.14, 0.042), vein_tint=(0.56, 0.44, 0.10),
            subsurface_weight=0.60, roughness=0.06, coat_weight=1.0, coat_roughness=0.02,
            transmission=0.18, bump_scale=16.0, bump_strength=0.22,
        )
        materials = (mat_ichor, mat_mucus)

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
            solids, rmap = _build_rupture_frame_geometry(t, random.Random(SEED_RUPTURE + i), *materials)
            vol_ctrl["rad"].outputs[0].default_value = 0.85 + 0.68 * (1.0 - (1.0 - t) ** 1.6)
            vol_ctrl["den"].outputs[0].default_value = max(1.2, 5.8 * (0.45 + 0.55 * math.sin(min(1.0, t * 1.4) * math.pi)) * (1.0 - 0.45 * t))
            vol_ctrl["w"].outputs[0].default_value = 2.1 + t * 3.4
        else:
            mball_res = 0.11 if cpu_fast else 0.048
            solids, rmap = _build_ichor_frame_geometry(t, mball_res, *materials)
            vol_ctrl["rad"].outputs[0].default_value = 0.80 + 0.66 * (1.0 - (1.0 - t) ** 1.7)
            vol_ctrl["den"].outputs[0].default_value = max(0.8, 4.2 * (0.40 + 0.60 * math.sin(min(1.0, t * 1.35) * math.pi)) * (1.0 - 0.45 * t))
            vol_ctrl["w"].outputs[0].default_value = 5.7 + t * 3.8

        state["solids"] = solids
        state["rough_map"] = rmap

    # Pose frame 4 immediately so inspection sees real geometry right away.
    pose_frame(4)
    return dict(
        scene=sc, volume_objects=[vol_ob], lights=lights,
        materials=materials, state=state, pose=pose_frame,
    )


def run(
    asset_key: str,
    out_dir: pathlib.Path,
    *,
    phase: str = "all",
    tile: int = 512,
    samples: int = 48,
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
    folder = out_dir / asset_key
    folder.mkdir(parents=True, exist_ok=True)
    ctx = build_scene_for_inspection(asset_key=asset_key, cpu_fast=cpu)
    sc = ctx["scene"]
    seed = SEED_RUPTURE if asset_key == ASSET_RUPTURE else SEED_ICHOR
    backend, devices = common.setup_cycles(
        sc, tile, cpu=cpu, samples=samples, denoise=spec["use_denoising"],
        max_bounces=8, glossy_bounces=4, transmission_bounces=6, volume_bounces=2, seed=seed,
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
