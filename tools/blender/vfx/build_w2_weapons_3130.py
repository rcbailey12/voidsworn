"""Issue #3130: Pure-CPU Blender builder for 3D Weapon Fire W2 assets.

Generates:
  1. godot/fx/textures/w2_weapon_flow.png
     Lossless RGBA8 512x256 tileable 4-channel weapon flow texture:
       R = braided high-frequency hot core filaments
       G = turbulent plasma sheath convection
       B = tapered ionizing wake and heat shimmer waves
       A = crisp spark, ember, and prism facet breakup
  2. godot/fx/munition_bodies/rounds/*.glb
     Compact pure-CPU authored 3D meshes (+X forward, zero embedded textures):
       - w2_beam_tube.glb       (nested 3D round-cross-section volumetric beam cylinders)
       - w2_muzzle_petals.glb   (3D heavy-gun muzzle flare petals + concentric shock collar)
       - sunward_shell.glb      (Sunward forged-iron heavy macro AP shell)
       - slug_round.glb         (Meridian / shared precision kinetic & rail penetrator)
       - ashfall_shard.glb      (Ashfall jagged scrap shard)
       - chorus_glob.glb        (Chorus bioplasma globule, strictly metallic=0.0)
       - ithar_prism_dart.glb   (Glasswrights faceted crystal prism dart)
       - eclipse_slug.glb       (Eclipse stepped obsidian-violet penetrator, R372 violet only)
       - plasma_orb.glb         (Light-blue lobed plasma shell, R46)

Pure CPU only (bmesh + numpy + glTF export; never uses GPU/Cycles/OPTIX).
"""

import math
import os
import sys
import bmesh
import bpy
import numpy as np
from mathutils import Matrix, Vector


REPO_ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
TEX_OUT = os.path.join(REPO_ROOT, "godot", "fx", "textures", "w2_weapon_flow.png")
ROUNDS_DIR = os.path.join(REPO_ROOT, "godot", "fx", "munition_bodies", "rounds")


# ---------------------------------------------------------------------------
# 1. Tileable 4-channel weapon flow texture (pure CPU NumPy -> Blender PNG)
# ---------------------------------------------------------------------------

def _hash_grid(gx: np.ndarray, gy: np.ndarray, seed: int) -> np.ndarray:
    n = (gx * 374761393 + gy * 668265263 + seed * 1442695041) & 0xFFFFFFFF
    n = ((n ^ (n >> 13)) * 1274126177) & 0xFFFFFFFF
    n = n ^ (n >> 16)
    return (n.astype(np.float64) / 4294967295.0).astype(np.float32)


def _periodic_value_noise(u: np.ndarray, v: np.ndarray, freq_u: int, freq_v: int, seed: int) -> np.ndarray:
    x = u * freq_u
    y = v * freq_v
    x0 = np.floor(x).astype(np.int64)
    y0 = np.floor(y).astype(np.int64)
    fx = (x - x0).astype(np.float32)
    fy = (y - y0).astype(np.float32)
    sx = fx * fx * (3.0 - 2.0 * fx)
    sy = fy * fy * (3.0 - 2.0 * fy)

    x0m = x0 % freq_u
    x1m = (x0 + 1) % freq_u
    y0m = y0 % freq_v
    y1m = (y0 + 1) % freq_v

    n00 = _hash_grid(x0m, y0m, seed)
    n10 = _hash_grid(x1m, y0m, seed)
    n01 = _hash_grid(x0m, y1m, seed)
    n11 = _hash_grid(x1m, y1m, seed)

    nx0 = n00 * (1.0 - sx) + n10 * sx
    nx1 = n01 * (1.0 - sx) + n11 * sx
    return nx0 * (1.0 - sy) + nx1 * sy


def _periodic_fbm(u: np.ndarray, v: np.ndarray, fu: int, fv: int, octaves: int, seed: int) -> np.ndarray:
    total = np.zeros_like(u, dtype=np.float32)
    amp = 0.5
    norm = 0.0
    for i in range(octaves):
        total += amp * _periodic_value_noise(u, v, fu * (1 << i), fv * (1 << i), seed + i * 97)
        norm += amp
        amp *= 0.5
    return total / max(norm, 1e-6)


def build_weapon_flow_texture(width: int = 512, height: int = 256) -> None:
    os.makedirs(os.path.dirname(TEX_OUT), exist_ok=True)
    us = np.linspace(0.0, 1.0, width, endpoint=False, dtype=np.float32)
    vs = np.linspace(0.0, 1.0, height, endpoint=False, dtype=np.float32)
    u, v = np.meshgrid(us, vs)

    # Domain warp for swirling plasma filaments (strictly periodic in [0, 1))
    wu = _periodic_fbm(u, v, 4, 4, 4, 101) - 0.5
    wv = _periodic_fbm(u, v, 4, 4, 4, 211) - 0.5
    u_warp = (u + wu * 0.14) % 1.0
    v_warp = (v + wv * 0.18) % 1.0

    # R: Braided high-frequency hot core filaments (helical strands + sharp ridges)
    strand1 = np.abs(np.sin((u_warp * 6.0 + v_warp * 2.0) * math.tau))
    strand2 = np.abs(np.sin((u_warp * 10.0 - v_warp * 3.0 + wu * 1.4) * math.tau))
    ridge = 1.0 - np.abs(_periodic_fbm(u_warp, v_warp, 12, 6, 4, 307) * 2.0 - 1.0)
    chan_r = np.clip(0.45 * (strand1 ** 2.4) + 0.35 * (strand2 ** 2.8) + 0.45 * (ridge ** 2.0), 0.0, 1.0)

    # G: Turbulent plasma sheath convection (rich billowing eddies for occluding sheaths)
    eddy1 = _periodic_fbm(u_warp, v_warp, 6, 6, 5, 409)
    eddy2 = _periodic_fbm((u - wv * 0.12) % 1.0, (v + wu * 0.12) % 1.0, 10, 8, 4, 521)
    chan_g = np.clip(0.58 * eddy1 + 0.42 * eddy2, 0.0, 1.0)
    chan_g = np.clip((chan_g - 0.15) / 0.72, 0.0, 1.0)

    # B: Ionized wake and anisotropic heat-shimmer waves (stretched along U)
    wake_low = _periodic_fbm(u, v_warp, 4, 10, 4, 631)
    wake_hi = _periodic_fbm(u_warp, v, 16, 8, 3, 743)
    chan_b = np.clip(0.62 * wake_low + 0.38 * wake_hi, 0.0, 1.0)

    # A: Crisp spark, ember, and prism facet breakup
    cell_a = _periodic_value_noise(u_warp, v_warp, 24, 16, 857)
    cell_b = _periodic_value_noise(u, v, 48, 24, 967)
    facets = np.abs(np.cos((u * 8.0 + v * 4.0) * math.tau)) * 0.35
    chan_a = np.clip(np.power(cell_a * 0.7 + cell_b * 0.3, 1.8) * 1.35 + facets * cell_b, 0.0, 1.0)

    rgba = np.stack([chan_r, chan_g, chan_b, chan_a], axis=-1).astype(np.float32)

    img = bpy.data.images.new("w2_weapon_flow", width=width, height=height, alpha=True, float_buffer=False)
    img.colorspace_settings.name = "Non-Color"
    img.pixels.foreach_set(rgba.ravel())
    img.file_format = "PNG"
    img.filepath_raw = TEX_OUT
    scene = bpy.context.scene
    scene.render.image_settings.file_format = "PNG"
    scene.render.image_settings.color_mode = "RGBA"
    scene.render.image_settings.color_depth = "8"
    scene.render.image_settings.compression = 15
    img.save_render(TEX_OUT) if False else img.save()
    bpy.data.images.remove(img)
    print(f"[w2_3130] wrote {TEX_OUT} ({width}x{height} RGBA8)")


# ---------------------------------------------------------------------------
# 2. Pure-CPU Blender mesh builders & glTF export helpers
# ---------------------------------------------------------------------------

def clear_scene() -> None:
    bpy.ops.wm.read_factory_settings(use_empty=True)


def make_pbr_mat(
    name: str,
    base_color: tuple,
    metallic: float = 0.5,
    roughness: float = 0.4,
    emission: tuple = (0.0, 0.0, 0.0),
    emission_strength: float = 0.0,
) -> bpy.types.Material:
    mat = bpy.data.materials.new(name=name)
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    bsdf.inputs["Base Color"].default_value = (base_color[0], base_color[1], base_color[2], 1.0)
    bsdf.inputs["Metallic"].default_value = float(metallic)
    bsdf.inputs["Roughness"].default_value = float(roughness)
    bsdf.inputs["Emission Color"].default_value = (emission[0], emission[1], emission[2], 1.0)
    bsdf.inputs["Emission Strength"].default_value = float(emission_strength)
    return mat


def create_mesh_object(name: str, bm: bmesh.types.BMesh, mats: list, smooth: bool = True) -> bpy.types.Object:
    mesh = bpy.data.meshes.new(name)
    bm.normal_update()
    bm.to_mesh(mesh)
    bm.free()
    if mesh.color_attributes:
        mesh.color_attributes.active_color_index = 0
        mesh.color_attributes.render_color_index = 0
    if smooth:
        mesh.polygons.foreach_set("use_smooth", [True] * len(mesh.polygons))
    for mat in mats:
        mesh.materials.append(mat)
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)
    return obj


def export_glb(filename: str) -> None:
    os.makedirs(ROUNDS_DIR, exist_ok=True)
    out_path = os.path.join(ROUNDS_DIR, filename)
    bpy.ops.export_scene.gltf(
        filepath=out_path,
        export_format="GLB",
        export_yup=True,
        export_apply=True,
        export_normals=True,
        export_texcoords=True,
        # The shader reads linear mask values from COLOR_0, independent of the PBR material.
        export_vertex_color="ACTIVE",
        export_all_vertex_colors=False,
        export_materials="EXPORT",
        export_cameras=False,
        export_lights=False,
    )
    size_kb = os.path.getsize(out_path) / 1024.0
    print(f"[w2_3130] exported {out_path} ({size_kb:.1f} KB)")


def add_lathe_section(
    bm: bmesh.types.BMesh,
    profile: list,
    sides: int,
    mat_idx: int = 0,
    cap_start: bool = True,
    cap_end: bool = True,
    twist_turns: float = 0.0,
    flute_amp: float = 0.0,
    flute_count: int = 0,
    color_rgba: tuple = None,
) -> None:
    """Build a revolved 3D mesh along +X from [(x, r), ...] with clean UVs."""
    uv_layer = bm.loops.layers.uv.verify()
    col_layer = bm.loops.layers.float_color.verify() if color_rgba is not None else None

    rings = []
    n_rings = len(profile)
    for ri, (x, r) in enumerate(profile):
        u_axial = ri / max(n_rings - 1, 1)
        twist = u_axial * twist_turns * math.tau
        ring_verts = []
        for si in range(sides):
            ang = (si / sides) * math.tau + twist
            rad = r
            if flute_amp != 0.0 and flute_count > 0:
                rad *= 1.0 + flute_amp * math.cos(ang * flute_count)
            v = bm.verts.new((x, rad * math.cos(ang), rad * math.sin(ang)))
            ring_verts.append(v)
        rings.append((u_axial, ring_verts))

    for ri in range(n_rings - 1):
        u0, r0 = rings[ri]
        u1, r1 = rings[ri + 1]
        for si in range(sides):
            sj = (si + 1) % sides
            v0 = si / sides
            v1 = (si + 1) / sides
            face = bm.faces.new((r0[si], r0[sj], r1[sj], r1[si]))
            face.material_index = mat_idx
            uvs = ((u0, v0), (u0, v1), (u1, v1), (u1, v0))
            for loop, uv in zip(face.loops, uvs):
                loop[uv_layer].uv = uv
                if col_layer is not None:
                    loop[col_layer] = color_rgba

    if cap_start and profile[0][1] > 1e-4:
        x0, _ = profile[0]
        vc = bm.verts.new((x0, 0.0, 0.0))
        _, r0 = rings[0]
        for si in range(sides):
            sj = (si + 1) % sides
            face = bm.faces.new((vc, r0[sj], r0[si]))
            face.material_index = mat_idx
            for loop in face.loops:
                loop[uv_layer].uv = (0.0, si / sides)
                if col_layer is not None:
                    loop[col_layer] = color_rgba

    if cap_end and profile[-1][1] > 1e-4:
        xn, _ = profile[-1]
        vc = bm.verts.new((xn, 0.0, 0.0))
        _, rn = rings[-1]
        for si in range(sides):
            sj = (si + 1) % sides
            face = bm.faces.new((vc, rn[si], rn[sj]))
            face.material_index = mat_idx
            for loop in face.loops:
                loop[uv_layer].uv = (1.0, si / sides)
                if col_layer is not None:
                    loop[col_layer] = color_rgba


def add_fin(
    bm: bmesh.types.BMesh,
    x0: float,
    x1: float,
    r_inner: float,
    r_outer: float,
    thickness: float,
    angle: float,
    mat_idx: int = 0,
    sweep_back: float = 0.0,
) -> None:
    """Add a 3D beveled stabilizing fin oriented around +X at angle."""
    uv_layer = bm.loops.layers.uv.verify()
    ca, sa = math.cos(angle), math.sin(angle)
    ny, nz = ca, sa
    ty, tz = -sa, ca
    ht = thickness * 0.5

    def pt(x, r, t):
        return bm.verts.new((x, ny * r + ty * t, nz * r + tz * t))

    # 8 vertices of a swept fin wedge
    p00 = pt(x0, r_inner, -ht)
    p01 = pt(x0, r_inner, ht)
    p10 = pt(x1, r_inner, -ht)
    p11 = pt(x1, r_inner, ht)
    q00 = pt(x0 - sweep_back, r_outer, -ht * 0.35)
    q01 = pt(x0 - sweep_back, r_outer, ht * 0.35)
    q10 = pt(x1 - sweep_back * 0.35, r_outer * 0.92, -ht * 0.35)
    q11 = pt(x1 - sweep_back * 0.35, r_outer * 0.92, ht * 0.35)

    faces = [
        (p00, p10, q10, q00),
        (p11, p01, q01, q11),
        (q00, q10, q11, q01),
        (p10, p11, q11, q10),
        (p01, p00, q00, q01),
    ]
    for verts in faces:
        f = bm.faces.new(verts)
        f.material_index = mat_idx
        for loop in f.loops:
            loop[uv_layer].uv = (0.5, 0.5)


# ---------------------------------------------------------------------------
# 3. Build each W2 mesh asset
# ---------------------------------------------------------------------------

def build_beam_tube() -> None:
    """Nested 3D round-cross-section volumetric beam cylinders along X in [0..1].

    Three concentric open cylinders ensure a round volumetric cross-section from
    every camera orbit angle (cam 170, cam 26, and near-axial views):
      - Outer plasma sheath cylinder (r=0.50, 12-sided, COLOR.r = 0.0)
      - Mid swirling helix cylinder (r=0.28, 10-sided, COLOR.r = 0.5)
      - Inner blazing core cylinder (r=0.14, 8-sided, COLOR.r = 1.0)
    """
    clear_scene()
    bm = bmesh.new()
    segs = 10
    outer_prof = [(i / segs, 0.50) for i in range(segs + 1)]
    mid_prof = [(i / segs, 0.28) for i in range(segs + 1)]
    core_prof = [(i / segs, 0.14) for i in range(segs + 1)]

    add_lathe_section(bm, outer_prof, sides=12, mat_idx=0, cap_start=False, cap_end=False, color_rgba=(0.0, 1.0, 0.0, 1.0))
    add_lathe_section(bm, mid_prof, sides=10, mat_idx=0, cap_start=False, cap_end=False, twist_turns=0.5, color_rgba=(0.5, 0.5, 0.0, 1.0))
    add_lathe_section(bm, core_prof, sides=8, mat_idx=0, cap_start=False, cap_end=False, twist_turns=-0.5, color_rgba=(1.0, 0.0, 0.0, 1.0))

    mat = make_pbr_mat("w2_beam_tube_mat", (1.0, 1.0, 1.0), metallic=0.0, roughness=0.25, emission=(1.0, 1.0, 1.0), emission_strength=1.0)
    create_mesh_object("w2_beam_tube", bm, [mat], smooth=True)
    export_glb("w2_beam_tube.glb")


def build_muzzle_petals() -> None:
    """3D heavy-gun muzzle flare petals + recessed shock collar ring (+X forward)."""
    clear_scene()
    bm = bmesh.new()
    uv_layer = bm.loops.layers.uv.verify()
    col_layer = bm.loops.layers.float_color.verify()

    # 6 outer sculpted flash petals flaring forward along +X
    for i in range(6):
        ang = (i / 6.0) * math.tau
        ca, sa = math.cos(ang), math.sin(ang)
        ty, tz = -sa, ca
        # 4 axial stations per petal (curved cupped blade)
        stations = [
            (0.02, 0.08, 0.10, 0.0),
            (0.32, 0.26, 0.22, 0.35),
            (0.74, 0.42, 0.14, 0.72),
            (1.12, 0.48, 0.02, 1.0),
        ]
        rows = []
        for x, r, hw, u in stations:
            v_left = bm.verts.new((x, ca * (r - 0.03) - ty * hw, sa * (r - 0.03) - tz * hw))
            v_mid = bm.verts.new((x + 0.04 * (1.0 - u), ca * (r + 0.04), sa * (r + 0.04)))
            v_right = bm.verts.new((x, ca * (r - 0.03) + ty * hw, sa * (r - 0.03) + tz * hw))
            rows.append((u, v_left, v_mid, v_right))
        for ri in range(len(rows) - 1):
            u0, l0, m0, r0 = rows[ri]
            u1, l1, m1, r1 = rows[ri + 1]
            for quad, uvs in [
                ((l0, l1, m1, m0), ((u0, 0.0), (u1, 0.0), (u1, 0.5), (u0, 0.5))),
                ((m0, m1, r1, r0), ((u0, 0.5), (u1, 0.5), (u1, 1.0), (u0, 1.0))),
            ]:
                f = bm.faces.new(quad[::-1])
                f.material_index = 0
                for loop, uv in zip(f.loops, uvs[::-1]):
                    loop[uv_layer].uv = uv
                    loop[col_layer] = (1.0, 0.2, 0.0, 1.0)

    # 3 shorter intense inner forward core tongues
    for i in range(3):
        ang = (i / 3.0) * math.tau + math.pi / 6.0
        ca, sa = math.cos(ang), math.sin(ang)
        ty, tz = -sa, ca
        stations = [
            (0.0, 0.04, 0.07, 0.0),
            (0.30, 0.12, 0.11, 0.5),
            (0.68, 0.15, 0.015, 1.0),
        ]
        rows = []
        for x, r, hw, u in stations:
            rows.append((
                u,
                bm.verts.new((x, ca * r - ty * hw, sa * r - tz * hw)),
                bm.verts.new((x, ca * r + ty * hw, sa * r + tz * hw)),
            ))
        for ri in range(len(rows) - 1):
            u0, a0, b0 = rows[ri]
            u1, a1, b1 = rows[ri + 1]
            f = bm.faces.new((a0, b0, b1, a1))
            f.material_index = 0
            for loop, uv in zip(f.loops, ((u0, 0.0), (u0, 1.0), (u1, 1.0), (u1, 0.0))):
                loop[uv_layer].uv = uv
                loop[col_layer] = (1.0, 1.0, 0.0, 1.0)

    # Concentric 3D shock collar ring around the muzzle bore
    collar_profile = [
        (0.14, 0.36),
        (0.18, 0.62),
        (0.24, 0.66),
        (0.28, 0.42),
    ]
    add_lathe_section(bm, collar_profile, sides=16, mat_idx=0, cap_start=False, cap_end=False, color_rgba=(0.0, 0.0, 1.0, 1.0))

    mat = make_pbr_mat("w2_muzzle_petals_mat", (1.0, 1.0, 1.0), metallic=0.0, roughness=0.2, emission=(1.0, 1.0, 1.0), emission_strength=2.0)
    create_mesh_object("w2_muzzle_petals", bm, [mat], smooth=True)
    export_glb("w2_muzzle_petals.glb")


def build_sunward_shell() -> None:
    """Sunward Crusade heavy forged-iron AP macro shell (+X nose)."""
    clear_scene()
    bm = bmesh.new()
    # Base iron body + ogive nose
    body_prof = [
        (-0.62, 0.19),
        (-0.52, 0.23),
        (0.10, 0.24),
        (0.36, 0.20),
        (0.58, 0.11),
        (0.74, 0.02),
    ]
    add_lathe_section(bm, body_prof, sides=12, mat_idx=0, cap_start=True, cap_end=True)

    # Burnished brass driving collar band
    band_prof = [
        (-0.36, 0.235),
        (-0.32, 0.265),
        (-0.18, 0.265),
        (-0.14, 0.235),
    ]
    add_lathe_section(bm, band_prof, sides=12, mat_idx=1, cap_start=False, cap_end=False)

    # Recessed incandescent forge-amber tracer tail cone
    tracer_prof = [
        (-0.72, 0.09),
        (-0.60, 0.16),
    ]
    add_lathe_section(bm, tracer_prof, sides=10, mat_idx=2, cap_start=True, cap_end=False)

    m_iron = make_pbr_mat("sunward_iron", (0.34, 0.31, 0.29), metallic=0.84, roughness=0.38)
    m_brass = make_pbr_mat("sunward_brass", (0.82, 0.56, 0.20), metallic=0.90, roughness=0.28)
    m_tracer = make_pbr_mat("sunward_tracer", (1.0, 0.62, 0.18), metallic=0.0, roughness=0.22, emission=(1.0, 0.56, 0.14), emission_strength=4.5)
    create_mesh_object("sunward_shell", bm, [m_iron, m_brass, m_tracer], smooth=True)
    export_glb("sunward_shell.glb")


def build_slug_round() -> None:
    """Meridian / shared precision fluted kinetic & rail penetrator (+X nose)."""
    clear_scene()
    bm = bmesh.new()
    dart_prof = [
        (-0.72, 0.11),
        (-0.48, 0.15),
        (0.18, 0.17),
        (0.52, 0.12),
        (0.84, 0.015),
    ]
    add_lathe_section(bm, dart_prof, sides=12, mat_idx=0, cap_start=True, cap_end=True, flute_amp=0.07, flute_count=4)

    # Glowing accelerator collar rings
    for cx in (-0.30, 0.06):
        ring_prof = [
            (cx - 0.04, 0.16),
            (cx - 0.02, 0.195),
            (cx + 0.02, 0.195),
            (cx + 0.04, 0.16),
        ]
        add_lathe_section(bm, ring_prof, sides=12, mat_idx=1, cap_start=False, cap_end=False)

    # 4 precision stabilizing sabot fins
    for i in range(4):
        add_fin(bm, -0.68, -0.34, 0.11, 0.26, 0.032, i * math.pi * 0.5, mat_idx=0, sweep_back=0.08)

    m_alloy = make_pbr_mat("meridian_tungsten", (0.56, 0.65, 0.75), metallic=0.88, roughness=0.24)
    m_ring = make_pbr_mat("meridian_rail_glow", (0.42, 0.90, 1.0), metallic=0.0, roughness=0.18, emission=(0.35, 0.88, 1.0), emission_strength=4.2)
    create_mesh_object("slug_round", bm, [m_alloy, m_ring], smooth=True)
    export_glb("slug_round.glb")


def build_ashfall_shard() -> None:
    """Ashfall Hullbreakers jagged scrap shard (+X nose, molten slag edge)."""
    clear_scene()
    bm = bmesh.new()
    # Irregular sheared scrap core (7-sided asymmetric jagged wedge)
    prof = [
        (-0.60, 0.15),
        (-0.34, 0.28),
        (-0.02, 0.24),
        (0.32, 0.21),
        (0.64, 0.03),
    ]
    add_lathe_section(bm, prof, sides=7, mat_idx=0, cap_start=True, cap_end=True, twist_turns=0.12, flute_amp=0.24, flute_count=3)

    # 3 ragged jagged scrap fins welded off-kilter
    for idx, (ang, r_out, x0, x1) in enumerate([
        (0.25, 0.42, -0.46, 0.22),
        (2.35, 0.37, -0.52, 0.08),
        (4.20, 0.40, -0.32, 0.34),
    ]):
        add_fin(bm, x0, x1, 0.14, r_out, 0.055, ang, mat_idx=0 if idx != 2 else 1, sweep_back=0.14)

    # Incandescent sheared molten leading tip collar
    tip_prof = [
        (0.26, 0.22),
        (0.46, 0.14),
        (0.66, 0.025),
    ]
    add_lathe_section(bm, tip_prof, sides=7, mat_idx=1, cap_start=False, cap_end=True, flute_amp=0.18, flute_count=3)

    m_scrap = make_pbr_mat("ashfall_scrap_iron", (0.31, 0.24, 0.21), metallic=0.78, roughness=0.58)
    m_slag = make_pbr_mat("ashfall_molten_slag", (1.0, 0.44, 0.10), metallic=0.15, roughness=0.32, emission=(1.0, 0.40, 0.08), emission_strength=4.0)
    create_mesh_object("ashfall_shard", bm, [m_scrap, m_slag], smooth=False)
    export_glb("ashfall_shard.glb")


def build_chorus_glob() -> None:
    """Chorus undulating bioplasma globule (STRICT metallic=0.0 on all materials)."""
    clear_scene()
    bm = bmesh.new()
    # Bulbous organic teardrop head + undulating tail
    glob_prof = [
        (-0.68, 0.03),
        (-0.46, 0.09),
        (-0.22, 0.17),
        (0.06, 0.27),
        (0.32, 0.30),
        (0.52, 0.23),
        (0.64, 0.10),
        (0.68, 0.02),
    ]
    add_lathe_section(bm, glob_prof, sides=12, mat_idx=0, cap_start=True, cap_end=True, twist_turns=0.2, flute_amp=0.14, flute_count=3)

    # 3 trailing organic mucus lobes pulsing behind the head
    for i in range(3):
        ang = (i / 3.0) * math.tau + 0.4
        ca, sa = math.cos(ang), math.sin(ang)
        lobe_prof = [
            (-0.74, 0.015),
            (-0.45, 0.065),
            (-0.12, 0.095),
            (0.14, 0.05),
        ]
        bm_lobe = bmesh.new()
        add_lathe_section(bm_lobe, lobe_prof, sides=8, mat_idx=1, cap_start=True, cap_end=True)
        bmesh.ops.translate(bm_lobe, verts=bm_lobe.verts, vec=Vector((0.0, ca * 0.16, sa * 0.16)))
        tmp = bpy.data.meshes.new("_tmp_lobe")
        bm_lobe.to_mesh(tmp)
        bm_lobe.free()
        bm.from_mesh(tmp)
        bpy.data.meshes.remove(tmp)

    # Strictly metallic=0.0, wet bioluminescent membrane
    m_skin = make_pbr_mat("chorus_bio_skin", (0.40, 0.56, 0.16), metallic=0.0, roughness=0.22, emission=(0.34, 0.52, 0.12), emission_strength=1.4)
    m_bile = make_pbr_mat("chorus_bio_core", (0.64, 0.84, 0.22), metallic=0.0, roughness=0.18, emission=(0.64, 0.86, 0.22), emission_strength=3.4)
    create_mesh_object("chorus_glob", bm, [m_skin, m_bile], smooth=True)
    export_glb("chorus_glob.glb")


def build_ithar_prism_dart() -> None:
    """Glasswrights faceted hexagonal crystal prism dart (+X nose)."""
    clear_scene()
    bm = bmesh.new()
    # Hexagonal double-beveled crystal lance head
    prism_prof = [
        (-0.72, 0.015),
        (-0.28, 0.15),
        (0.18, 0.22),
        (0.42, 0.18),
        (0.78, 0.012),
    ]
    add_lathe_section(bm, prism_prof, sides=6, mat_idx=0, cap_start=True, cap_end=True)

    # 3 narrow prismatic refractive edge vanes
    for i in range(3):
        add_fin(bm, -0.36, 0.28, 0.13, 0.29, 0.028, i * math.tau / 3.0, mat_idx=1, sweep_back=0.10)

    m_crystal = make_pbr_mat("ithar_crystal_body", (0.88, 0.95, 1.0), metallic=0.08, roughness=0.08, emission=(0.74, 0.92, 1.0), emission_strength=2.8)
    m_prism = make_pbr_mat("ithar_prism_vane", (0.72, 0.56, 1.0), metallic=0.05, roughness=0.08, emission=(0.66, 0.52, 1.0), emission_strength=2.6)
    create_mesh_object("ithar_prism_dart", bm, [m_crystal, m_prism], smooth=False)
    export_glb("ithar_prism_dart.glb")


def build_eclipse_slug() -> None:
    """Eclipse stepped obsidian-violet null penetrator (R372 strictly violet, zero green/orange)."""
    clear_scene()
    bm = bmesh.new()
    # Architectural 4-sided diamond stepped obsidian monolith
    step_prof = [
        (-0.74, 0.08),
        (-0.56, 0.15),
        (-0.36, 0.15),
        (-0.30, 0.21),
        (0.12, 0.21),
        (0.18, 0.15),
        (0.48, 0.12),
        (0.80, 0.015),
    ]
    add_lathe_section(bm, step_prof, sides=4, mat_idx=0, cap_start=True, cap_end=True)

    # 4 inlaid violet null-energy channel fins (B > R > G strictly)
    for i in range(4):
        add_fin(bm, -0.52, 0.34, 0.11, 0.24, 0.026, i * math.pi * 0.5 + math.pi * 0.25, mat_idx=1, sweep_back=0.04)

    m_obs = make_pbr_mat("eclipse_obsidian", (0.14, 0.08, 0.22), metallic=0.55, roughness=0.34)
    m_null = make_pbr_mat("eclipse_null_violet", (0.58, 0.24, 1.0), metallic=0.0, roughness=0.18, emission=(0.56, 0.22, 1.0), emission_strength=4.6)
    create_mesh_object("eclipse_slug", bm, [m_obs, m_null], smooth=False)
    export_glb("eclipse_slug.glb")


def build_plasma_orb() -> None:
    """Lobed light-blue plasma shell (R46 light blue)."""
    clear_scene()
    bm = bmesh.new()
    # Swirling lobed teardrop plasma shell
    orb_prof = [
        (-0.62, 0.04),
        (-0.36, 0.14),
        (-0.08, 0.26),
        (0.20, 0.30),
        (0.44, 0.22),
        (0.58, 0.06),
    ]
    add_lathe_section(bm, orb_prof, sides=12, mat_idx=0, cap_start=True, cap_end=True, twist_turns=0.35, flute_amp=0.16, flute_count=4)

    # Dense hot inner plasma core
    core_prof = [
        (-0.24, 0.06),
        (0.08, 0.19),
        (0.36, 0.14),
        (0.48, 0.03),
    ]
    add_lathe_section(bm, core_prof, sides=10, mat_idx=1, cap_start=True, cap_end=True)

    m_sheath = make_pbr_mat("plasma_light_blue_sheath", (0.34, 0.78, 1.0), metallic=0.0, roughness=0.18, emission=(0.30, 0.78, 1.0), emission_strength=3.6)
    m_core = make_pbr_mat("plasma_light_blue_core", (0.76, 0.94, 1.0), metallic=0.0, roughness=0.12, emission=(0.72, 0.94, 1.0), emission_strength=5.2)
    create_mesh_object("plasma_orb", bm, [m_sheath, m_core], smooth=True)
    export_glb("plasma_orb.glb")


def main() -> None:
    build_weapon_flow_texture()
    build_beam_tube()
    build_muzzle_petals()
    build_sunward_shell()
    build_slug_round()
    build_ashfall_shard()
    build_chorus_glob()
    build_ithar_prism_dart()
    build_eclipse_slug()
    build_plasma_orb()
    print("[w2_3130] all pure-CPU assets built successfully")


if __name__ == "__main__":
    main()
