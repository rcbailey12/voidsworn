"""Shipyard preview bay authored zero-G orbital drydock kit (issue 3598, refs 3296, 2910, 2924).

Builds 15 modular space-built orbital drydock meshes using the shared ship-kit
geometry plumbing (tools/blender/kits/shared/geom.py) and Sunward Crusade
fittings (tools/blender/kits/voidsworn/parts.py: vent, hatch, rivets) plus
Run 3B recessed cathedral-foundry multi-tone viewports (matching warm_shell.py
and voidsworn/stack.py SUN_WINDOW_RAMP / SUN_WINDOW_GLASS).

Zero gravity-based cradle plates, floor pedestals, or planetary hoist hooks:
the ship floats free in open space inside the orbital truss cage, serviced by
rail-mounted zero-G robotic welder gantries, articulated umbilical booms, and
cantilevered perimeter magnetic mooring pylons framing the open void below.

Coordinate convention (Blender space -> glTF export_yup=True -> Godot space):
  Blender +X -> Godot +X (right)
  Blender +Z -> Godot +Y (up)
  Blender -Y -> Godot +Z (front, toward camera)
  Blender +Y -> Godot -Z (back, away from camera / Godot Basis.looking_at forward)

Linear modular parts (bay_truss_unit, bay_keel_rail, bay_orbital_brace) run along
Blender +Y from -0.5 to +0.5 (Godot -Z), so Godot Basis.looking_at(dir, up)
aligns them directly with zero extra rotation. Origin-anchored reaching parts
(bay_umbilical_arm, bay_outrigger_arm) anchor at y = 0 and extend to y = +1.0
along Blender +Y (Godot -Z).
"""
import importlib.util
import math
import os
import sys
import zlib

from mathutils import Matrix, Vector

HERE = os.path.dirname(os.path.abspath(__file__))
KITS = os.path.normpath(os.path.join(HERE, '..'))
SHARED = os.path.join(KITS, 'shared')
if SHARED not in sys.path:
    sys.path.insert(0, SHARED)

from geom import Part, block, frame, moved, octa, prism, revolve, rod  # noqa: E402


def _load_voidsworn_parts():
    spec = importlib.util.spec_from_file_location(
        'shipyard_bay_vs_parts', os.path.join(KITS, 'voidsworn', 'parts.py')
    )
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


VS = _load_voidsworn_parts()

# Map Sunward kit material tags onto the shipyard bay's calibrated Run 3B finish zones.
VS_MAT_MAP = {
    'siron': 'bay_plate',
    'siron2': 'bay_dark',
    'sworn': 'bay_trim',
    'dark': 'bay_dark',
    'sbronze': 'bay_bronze',
    'sun_bronze': 'bay_bronze',
    'sun_gold': 'bay_gold',
    'glow': 'p3_sun_window',
    'sun_window': 'p3_sun_window',
    'ember': 'bay_vent_ember',
    'embar': 'bay_vent_ember',
    'frost': 'bay_glow_work',
}

# 4x4 Sunward Run 3B multi-tone window atlas layout (16 cells):
#   row 0 (cells  0.. 3): bright incandescent champagne-gold tier (peak <= 0.70)
#   row 1 (cells  4.. 7): warm molten honey-amber mid tier
#   row 2 (cells  8..11): dim smoldering copper-umber watch tier
#   row 3 (cells 12..15): dark/unlit smoked obsidian-bronze glass
WINDOW_ATLAS_GRID = 4
_TIER_PERMS_3 = (
    (0, 2, 1),
    (1, 0, 2),
    (2, 1, 0),
    (0, 3, 1),
    (1, 2, 0),
    (2, 0, 3),
)
_TIER_PERMS_2 = (
    (0, 2),
    (1, 0),
    (2, 1),
    (0, 1),
    (1, 2),
    (2, 0),
)


def _box_vf(cx, cy, cz, sx, sy, sz, ch=0.0):
    """Chamfered axis-aligned box centered at (cx, cy, cz) with full size (sx, sy, sz)."""
    hx, hy, hz = sx * 0.5, sy * 0.5, sz * 0.5
    if ch > 0.0:
        c = min(ch, hy * 0.45, hz * 0.45)
        return block(cx - hx, cx + hx, hy, hz, c, yo=cy, zo=cz)
    v = [
        (cx - hx, cy - hy, cz - hz),
        (cx + hx, cy - hy, cz - hz),
        (cx + hx, cy + hy, cz - hz),
        (cx - hx, cy + hy, cz - hz),
        (cx - hx, cy - hy, cz + hz),
        (cx + hx, cy - hy, cz + hz),
        (cx + hx, cy + hy, cz + hz),
        (cx - hx, cy + hy, cz + hz),
    ]
    f = [
        (0, 3, 2, 1),
        (4, 5, 6, 7),
        (0, 1, 5, 4),
        (1, 2, 6, 5),
        (2, 3, 7, 6),
        (3, 0, 4, 7),
    ]
    return v, f


def _beam_vf(a, b, w, h=None, ch=0.0):
    """Chamfered rectangular/octagonal strut from a to b with cross-section (w, h)."""
    a, b = Vector(a), Vector(b)
    d = b - a
    length = d.length
    if length < 1e-6:
        return [], []
    if h is None:
        h = w
    up = Vector((0, 0, 1)) if abs(d.normalized().z) < 0.92 else Vector((1, 0, 0))
    m = frame(a, d, up)
    return moved(block(0.0, length, w * 0.5, h * 0.5, ch), m)


def _zrev(profile, n=16, closed=False, cap0=False, cap1=False, phase=0.0):
    return revolve(profile, n=n, closed=closed, cap0=cap0, cap1=cap1, phase=phase, axis='Z')


def _add_uv_comp(part, name, role, mat, verts, faces, uvs):
    part.comps.append(dict(
        name=name,
        role=role,
        mat=mat,
        verts=[Vector(p) for p in verts],
        faces=faces,
        uvs=list(uvs),
    ))


def _mount_vs(part, tag, vs_part, origin, out_n, up_v=Vector((0, 0, 1)), scale=1.0, mat_override=None):
    """Mount a voidsworn/parts.py fitting (vent, hatch) onto a surface.

    In voidsworn/parts.py:
      - vent() rotates local (+X depth, +Y width, +Z up) via (-v.z, v.y, v.x),
        so its final local frame is: +Z = outward normal, -X = up, +Y = left.
      - hatch() is symmetric around +Z outward normal.
    """
    n = Vector(out_n).normalized()
    u = Vector(up_v)
    u = (u - n * u.dot(n))
    if u.length < 1e-5:
        u = n.orthogonal()
    u.normalize()
    lx = -u
    ly = n.cross(lx).normalized()
    mat = Matrix((
        (lx.x * scale, ly.x * scale, n.x * scale, origin[0]),
        (lx.y * scale, ly.y * scale, n.y * scale, origin[1]),
        (lx.z * scale, ly.z * scale, n.z * scale, origin[2]),
        (0.0, 0.0, 0.0, 1.0),
    ))
    overrides = mat_override or {}
    for idx, c in enumerate(vs_part.comps):
        mname = overrides.get(c['mat'], VS_MAT_MAP.get(c['mat'], 'bay_frame'))
        verts = [tuple(mat @ Vector(v)) for v in c['verts']]
        part.add(f'{tag}_{idx}_{c["name"]}', c['role'], mname, (verts, c['faces']))


def _rivet_row(a, b, nrm, count, r=0.012):
    a, b, nrm = Vector(a), Vector(b), Vector(nrm).normalized()
    if count <= 1:
        return VS._stud(a.lerp(b, 0.5), nrm, r)
    parts = [VS._stud(a.lerp(b, i / (count - 1)), nrm, r) for i in range(count)]
    return VS._join(parts)


def _stud_ring_z(z, rad, count, r=0.014, phase=0.0, out=True):
    return VS._ring_studs(z, rad, count, r, phase=phase, out=out)


def _hex_bolt(pos, nrm, r, h, sink=0.012):
    """Real 3D domed hex bolt seated along outward normal nrm."""
    n = Vector(nrm).normalized()
    t1 = n.orthogonal().normalized()
    t2 = n.cross(t1).normalized()
    m = Matrix((
        (n.x, t1.x, t2.x, pos.x),
        (n.y, t1.y, t2.y, pos.y),
        (n.z, t1.z, t2.z, pos.z),
        (0.0, 0.0, 0.0, 1.0),
    ))
    prof = [(-sink, r), (h * 0.68, r), (h, r * 0.62)]
    return moved(revolve(prof, n=6, cap0=True, cap1=True), m)


def _frame_basis(origin, out_n, up_v):
    """Build orthonormal (p, u_right, v_up, n_out) basis on a planar mounting wall."""
    p = Vector(origin)
    n = Vector(out_n).normalized()
    v = Vector(up_v)
    v = v - n * v.dot(n)
    if v.length < 1e-5:
        v = n.orthogonal()
    v.normalize()
    u = v.cross(n).normalized()
    return p, u, v, n


def _vp_box(p, u, v, n, u0, u1, v0, v1, z0, z1, bev=0.0):
    """Axis-aligned or front-beveled closed box in viewport local (u, v, n) coordinates."""
    def pt(cu, cv, cz):
        return tuple(p + u * cu + v * cv + n * cz)

    bu = min(bev, (u1 - u0) * 0.30)
    bv = min(bev, (v1 - v0) * 0.30)
    verts = [
        pt(u0, v0, z0),
        pt(u1, v0, z0),
        pt(u1, v1, z0),
        pt(u0, v1, z0),
        pt(u0 + bu, v0 + bv, z1),
        pt(u1 - bu, v0 + bv, z1),
        pt(u1 - bu, v1 - bv, z1),
        pt(u0 + bu, v1 - bv, z1),
    ]
    faces = [
        (0, 3, 2, 1),
        (4, 5, 6, 7),
        (0, 1, 5, 4),
        (1, 2, 6, 5),
        (2, 3, 7, 6),
        (3, 0, 4, 7),
    ]
    return verts, faces


def _vp_sweep_u(p, u, v, n, u0, u1, profile_vz):
    """Closed extruded profile swept along u from u0 to u1 in viewport local (u, v, n)."""
    k = len(profile_vz)
    verts = []
    for cu in (u0, u1):
        for (cv, cz) in profile_vz:
            verts.append(tuple(p + u * cu + v * cv + n * cz))
    faces = []
    for i in range(k):
        j = (i + 1) % k
        faces.append((i, j, k + j, k + i))
    faces.append(tuple(range(k))[::-1])
    faces.append(tuple(range(k, 2 * k)))
    return verts, faces


def _sunward_viewport(part, tag, w, h, depth, panes, origin, out_n, up_v=Vector((0, 0, 1)), seed_offset=0):
    """Build a Run 3B recessed cathedral-foundry multi-tone viewport assembly (#2910).

    Matches tools/blender/kits/voidsworn/warm_shell.py (_lens_row) and stack.py
    (SUN_WINDOW_RAMP / SUN_WINDOW_GLASS):
      1. Splayed dark-iron armored embrasure coaming & 4 bolted corner mounting ears (bay_dark / bay_frame)
      2. Shadowed recessed inner cavity reveal walls (bay_dark)
      3. Cantilevered aged forged-bronze blast visor hood, cheek gussets, stepped sill bolster,
         and underside corbels (bay_bronze)
      4. Crisp burnished gold-bronze crown bevel fillet along visor hood ridge (bay_gold)
      5. Heavy worked-iron vertical mullions, horizontal transom guard bar, and 3D hex bolts (bay_trim)
      6. Deeply recessed smoked obsidian-bronze glass panes (p3_sun_window) with explicit per-pane
         UV coordinates into the 4x4 Run 3B multi-tone window emission atlas (3 warmth tiers + dark).
    """
    p, u, v, n = _frame_basis(origin, out_n, up_v)
    a = w * 0.5
    b = h * 0.5
    ru = max(0.026, min(0.044, w * 0.085))
    rv = max(0.022, min(0.038, h * 0.17))
    D = depth
    sink = -0.024

    # 1. Armored dark-iron coaming skirt, 4 splayed embrasure walls, and 4 corner mounting ears
    frame_parts = [
        _vp_box(p, u, v, n, -(a + ru * 1.12), a + ru * 1.12, -(b + rv * 1.10), b + rv * 1.10, sink, D * 0.22, bev=ru * 0.14),
        # Top lintel, bottom sill, left & right jamb walls around open cavity
        _vp_box(p, u, v, n, -(a + ru * 0.98), a + ru * 0.98, b, b + rv * 0.98, D * 0.10, D * 0.96, bev=ru * 0.12),
        _vp_box(p, u, v, n, -(a + ru * 0.98), a + ru * 0.98, -(b + rv * 0.98), -b, D * 0.10, D * 0.92, bev=ru * 0.12),
        _vp_box(p, u, v, n, -(a + ru * 0.98), -a, -(b + rv * 0.86), b + rv * 0.86, D * 0.10, D * 0.94, bev=ru * 0.10),
        _vp_box(p, u, v, n, a, a + ru * 0.98, -(b + rv * 0.86), b + rv * 0.86, D * 0.10, D * 0.94, bev=ru * 0.10),
    ]
    for su in (-1.0, 1.0):
        for sv in (-1.0, 1.0):
            eu0, eu1 = sorted((su * (a + ru * 0.52), su * (a + ru * 1.36)))
            ev0, ev1 = sorted((sv * (b + rv * 0.36), sv * (b + rv * 1.18)))
            frame_parts.append(_vp_box(p, u, v, n, eu0, eu1, ev0, ev1, sink * 0.5, D * 0.54, bev=ru * 0.14))
    part.add(f'{tag}_frame', 'body', 'bay_frame', VS._join(frame_parts))

    # 2. Shadowed inner cavity backing and deep throat reveal walls
    rev_t = min(ru, rv) * 0.16
    reveal_parts = [
        _vp_box(p, u, v, n, -(a + ru * 0.12), a + ru * 0.12, -(b + rv * 0.12), b + rv * 0.12, D * 0.08, D * 0.24),
        _vp_box(p, u, v, n, -(a + ru * 0.05), a + ru * 0.05, b - rev_t, b + rv * 0.14, D * 0.20, D * 0.90),
        _vp_box(p, u, v, n, -(a + ru * 0.05), a + ru * 0.05, -(b + rv * 0.14), -b + rev_t, D * 0.20, D * 0.86),
        _vp_box(p, u, v, n, a - rev_t, a + ru * 0.14, -(b + rv * 0.05), b + rv * 0.05, D * 0.20, D * 0.88),
        _vp_box(p, u, v, n, -(a + ru * 0.14), -a + rev_t, -(b + rv * 0.05), b + rv * 0.05, D * 0.20, D * 0.88),
    ]
    part.add(f'{tag}_reveal', 'body', 'bay_dark', VS._join(reveal_parts))

    # 3. Cantilevered forged-bronze blast visor hood, cheek gussets, stepped sill bolster, underside corbels
    visor_prof = [
        (b + rv * 0.20, D * 0.56),
        (b + rv * 1.06, D * 0.56),
        (b + rv * 1.02, D * 1.14),
        (b + rv * 0.58, D * 1.54),
        (b - rv * 0.02, D * 1.46),
        (b - rv * 0.02, D * 1.24),
        (b + rv * 0.20, D * 1.02),
    ]
    sill_prof = [
        (-(b + rv * 1.04), D * 0.50),
        (-(b + rv * 0.12), D * 0.50),
        (-(b + rv * 0.02), D * 1.12),
        (-(b + rv * 0.28), D * 1.24),
        (-(b + rv * 0.86), D * 1.20),
        (-(b + rv * 1.04), D * 0.94),
    ]
    bronze_parts = [
        _vp_sweep_u(p, u, v, n, -(a + ru * 1.06), a + ru * 1.06, visor_prof),
        _vp_sweep_u(p, u, v, n, -(a + ru * 1.02), a + ru * 1.02, sill_prof),
    ]
    for su in (-1.0, 1.0):
        cu0, cu1 = sorted((su * (a + ru * 0.24), su * (a + ru * 1.06)))
        bronze_parts.append(_vp_box(p, u, v, n, cu0, cu1, -(b + rv * 0.82), b + rv * 0.82, D * 0.44, D * 1.14, bev=ru * 0.14))
        gu0, gu1 = sorted((su * (a + ru * 0.54), su * (a + ru * 0.98)))
        gusset_prof = [
            (b + rv * 0.02, D * 0.84),
            (b + rv * 0.76, D * 0.84),
            (b + rv * 0.70, D * 1.46),
            (b + rv * 0.02, D * 1.40),
        ]
        bronze_parts.append(_vp_sweep_u(p, u, v, n, gu0, gu1, gusset_prof))
    corbel_hw = min(ru * 0.28, a * 0.10)
    corbel_prof = [
        (-(b + rv * 1.30), D * 0.06),
        (-(b + rv * 0.78), D * 0.06),
        (-(b + rv * 0.78), D * 0.94),
        (-(b + rv * 1.02), D * 0.90),
        (-(b + rv * 1.30), D * 0.28),
    ]
    for cu in (-a * 0.42, a * 0.42):
        bronze_parts.append(_vp_sweep_u(p, u, v, n, cu - corbel_hw, cu + corbel_hw, corbel_prof))
    part.add(f'{tag}_bronze', 'body', 'bay_bronze', VS._join(bronze_parts))

    # 4. Crisp burnished gold-bronze crown bevel ridge along visor hood
    gold_prof = [
        (b + rv * 0.34, D * 1.38),
        (b + rv * 0.84, D * 1.38),
        (b + rv * 0.70, D * 1.62),
        (b + rv * 0.44, D * 1.60),
    ]
    part.add(f'{tag}_gold', 'body', 'bay_gold', _vp_sweep_u(p, u, v, n, -(a + ru * 0.90), a + ru * 0.90, gold_prof))

    # 5. Worked-iron heavy vertical mullions, upper transom blast guard bar, and 3D hex bolts
    iron_parts = []
    if panes > 1:
        pitch = 2.0 * a / panes
        mw = min(ru * 0.36, pitch * 0.13)
        for i in range(1, panes):
            mu = -a + i * pitch
            iron_parts.append(_vp_box(p, u, v, n, mu - mw, mu + mw, -(b + rv * 0.26), b + rv * 0.26, D * 0.22, D * 1.22, bev=mw * 0.32))
        bh = b * 0.13
        iron_parts.append(_vp_box(p, u, v, n, -(a + ru * 0.14), a + ru * 0.14, b * 0.34 - bh, b * 0.34 + bh, D * 0.72, D * 0.98, bev=bh * 0.28))
    bolt_r = min(ru, rv) * 0.24
    bolt_h = D * 0.22
    for su in (-1.0, 1.0):
        for sv in (-1.0, 1.0):
            bp = p + u * (su * (a + ru * 1.18)) + v * (sv * (b + rv * 0.90)) + n * (D * 0.54)
            iron_parts.append(_hex_bolt(bp, n, bolt_r, bolt_h))
    for cu in (-a * 0.38, a * 0.38):
        iron_parts.append(_hex_bolt(p + u * cu + v * (b + rv * 0.60) + n * (D * 1.50), n, bolt_r * 0.78, bolt_h * 0.80))
        iron_parts.append(_hex_bolt(p + u * cu + v * (-(b + rv * 0.56)) + n * (D * 1.22), n, bolt_r * 0.78, bolt_h * 0.80))
    part.add(f'{tag}_mullions', 'body', 'bay_trim', VS._join(iron_parts))

    # 6. Deeply recessed smoked obsidian-bronze glass panes mapped into the 4x4 Run 3B multi-tone atlas
    h_tag = (zlib.crc32(f'{tag}:{seed_offset}'.encode('utf-8')) & 0xFFFFFFFF)
    perms = _TIER_PERMS_3 if panes >= 3 else _TIER_PERMS_2
    tier_perm = perms[h_tag % len(perms)]
    v_lo = -(b - rev_t - 0.001)
    v_hi = b - rev_t - 0.001
    pitch = 2.0 * a / max(1, panes)
    mw = min(ru * 0.36, pitch * 0.13) if panes > 1 else 0.0
    pad_u = max(mw + 0.001, pitch * 0.09) if panes > 1 else 0.0
    pad_uv = 0.045
    g = float(WINDOW_ATLAS_GRID)

    for i in range(panes):
        u_lo = -a + i * pitch + (rev_t + 0.001 if i == 0 else pad_u)
        u_hi = -a + (i + 1) * pitch - (rev_t + 0.001 if i == panes - 1 else pad_u)
        if u_hi <= u_lo + 1e-4:
            mid = -a + (i + 0.5) * pitch
            u_lo, u_hi = mid - pitch * 0.30, mid + pitch * 0.30
        pv, pf = _vp_box(p, u, v, n, u_lo, u_hi, v_lo, v_hi, D * 0.22, D * 0.46)
        tier_row = tier_perm[i % len(tier_perm)]
        col_idx = (h_tag + i * 7 + seed_offset * 3) % WINDOW_ATLAS_GRID
        # Map cell (col_idx, tier_row): row 0 is bottom in Blender UV space, keep v_lo -> bottom sill, v_hi -> top visor
        au0 = (col_idx + pad_uv) / g
        au1 = (col_idx + 1.0 - pad_uv) / g
        av0 = (tier_row + pad_uv) / g
        av1 = (tier_row + 1.0 - pad_uv) / g
        p_uvs = [
            (au0, av0), (au1, av0), (au1, av1), (au0, av1),
            (au0, av0), (au1, av0), (au1, av1), (au0, av1),
        ]
        _add_uv_comp(part, f'{tag}_pane_{i}', 'body', 'p3_sun_window', pv, pf, p_uvs)


# ---------------------------------------------------------------------------
# 1. bay_truss_unit: modular heavy lattice space girder (len 1.0 along +Y, 0.26x0.26)
# ---------------------------------------------------------------------------
def bay_truss_unit():
    p = Part('bay_truss_unit')
    w = 0.26
    hw = w * 0.5
    cw = 0.036
    fl = 0.014
    y0, y1 = -0.5, 0.5

    corners = [(-1, -1), (1, -1), (1, 1), (-1, 1)]
    for ci, (sx, sz) in enumerate(corners):
        cx = sx * (hw - cw * 0.5)
        cz = sz * (hw - cw * 0.5)
        p.add(f'chord_{ci}', 'body', 'bay_frame', _box_vf(cx, 0.0, cz, cw, 1.0, cw, ch=0.006))
        p.add(f'flange_x_{ci}', 'body', 'bay_dark',
              _box_vf(sx * (hw - cw * 0.95), 0.0, sz * (hw - fl * 0.5), cw * 0.95, 0.98, fl))
        p.add(f'flange_z_{ci}', 'body', 'bay_dark',
              _box_vf(sx * (hw - fl * 0.5), 0.0, sz * (hw - cw * 0.95), fl, 0.98, cw * 0.95))

    for ei, yc in enumerate((-0.478, 0.0, 0.478)):
        thick = 0.044 if ei != 1 else 0.028
        mat = 'bay_trim' if ei != 1 else 'bay_frame'
        rim = hw + (0.008 if ei != 1 else 0.0)
        bar = 0.032 if ei != 1 else 0.022
        p.add(f'ring_t_{ei}', 'body', mat, _box_vf(0.0, yc, rim - bar * 0.5, rim * 2.0, thick, bar, ch=0.004))
        p.add(f'ring_b_{ei}', 'body', mat, _box_vf(0.0, yc, -rim + bar * 0.5, rim * 2.0, thick, bar, ch=0.004))
        p.add(f'ring_l_{ei}', 'body', mat, _box_vf(-rim + bar * 0.5, yc, 0.0, bar, thick, (rim - bar) * 2.0, ch=0.004))
        p.add(f'ring_r_{ei}', 'body', mat, _box_vf(rim - bar * 0.5, yc, 0.0, bar, thick, (rim - bar) * 2.0, ch=0.004))
        if ei != 1:
            studs = []
            for sx, sz in corners:
                studs.append(VS._stud((sx * rim, yc, sz * (rim - 0.022)), (sx, 0, 0), 0.009))
                studs.append(VS._stud((sx * (rim - 0.022), yc, sz * rim), (0, 0, sz), 0.009))
            p.add(f'bolts_{ei}', 'body', 'bay_trim', VS._join(studs))

    bay_ys = [(-0.46, 0.0), (0.0, 0.46)]
    inset = hw - 0.016
    diag_w = 0.021
    for bi, (ya, yb) in enumerate(bay_ys):
        for sz in (-1, 1):
            z = sz * inset
            p.add(f'diag_z_{bi}_{sz}_a', 'body', 'bay_frame',
                  _beam_vf((-inset, ya, z), (inset, yb, z), diag_w, diag_w * 0.72, ch=0.003))
            p.add(f'diag_z_{bi}_{sz}_b', 'body', 'bay_frame',
                  _beam_vf((inset, ya, z), (-inset, yb, z), diag_w, diag_w * 0.72, ch=0.003))
            p.add(f'xgus_z_{bi}_{sz}', 'body', 'bay_trim',
                  _box_vf(0.0, (ya + yb) * 0.5, z, 0.042, 0.042, 0.024, ch=0.004))
        for sx in (-1, 1):
            x = sx * inset
            p.add(f'diag_x_{bi}_{sx}_a', 'body', 'bay_frame',
                  _beam_vf((x, ya, -inset), (x, yb, inset), diag_w, diag_w * 0.72, ch=0.003))
            p.add(f'diag_x_{bi}_{sx}_b', 'body', 'bay_frame',
                  _beam_vf((x, ya, inset), (x, yb, -inset), diag_w, diag_w * 0.72, ch=0.003))
            p.add(f'xgus_x_{bi}_{sx}', 'body', 'bay_trim',
                  _box_vf(x, (ya + yb) * 0.5, 0.0, 0.024, 0.042, 0.042, ch=0.004))

    # Armored utility conduit + aged-bronze clamp collars tucked inside one lower chord
    cx, cz = hw - 0.056, -hw + 0.056
    p.add('conduit', 'body', 'bay_trim', rod((cx, y0 + 0.01, cz), (cx, y1 - 0.01, cz), 0.015, n=8))
    clamps = [rod((cx, yc - 0.016, cz), (cx, yc + 0.016, cz), 0.023, n=8) for yc in (-0.32, 0.0, 0.32)]
    p.add('conduit_clamps', 'body', 'bay_bronze', VS._join(clamps))
    return p


# ---------------------------------------------------------------------------
# 2. bay_truss_joint: bolted forged structural junction block (0.34 cube)
# ---------------------------------------------------------------------------
def bay_truss_joint():
    p = Part('bay_truss_joint')
    s = 0.34
    p.add('core', 'body', 'bay_frame', _box_vf(0.0, 0.0, 0.0, s, s, s, ch=0.032))
    col = 0.28
    pro = 0.026
    p.add('col_x', 'body', 'bay_trim', _box_vf(0.0, 0.0, 0.0, s + pro * 2, col, col, ch=0.016))
    p.add('col_y', 'body', 'bay_trim', _box_vf(0.0, 0.0, 0.0, col, s + pro * 2, col, ch=0.016))
    p.add('col_z', 'body', 'bay_trim', _box_vf(0.0, 0.0, 0.0, col, col, s + pro * 2, ch=0.016))
    # Subtle forged-bronze corner collar bands tying the node block to Sunward Run 3B hardware
    p.add('bronze_band', 'body', 'bay_bronze', _box_vf(0.0, 0.0, 0.0, s + 0.016, s + 0.016, 0.068, ch=0.012))
    rec = 0.16
    p.add('rec_x', 'body', 'bay_dark', _box_vf(0.0, 0.0, 0.0, s + pro * 2.2, rec, rec, ch=0.01))
    p.add('rec_y', 'body', 'bay_dark', _box_vf(0.0, 0.0, 0.0, rec, s + pro * 2.2, rec, ch=0.01))
    p.add('rec_z', 'body', 'bay_dark', _box_vf(0.0, 0.0, 0.0, rec, rec, s + pro * 2.2, ch=0.01))
    studs = []
    for sx in (-1, 1):
        for sy in (-1, 1):
            for sz in (-1, 1):
                studs.append(VS._stud((sx * (s * 0.5 + pro), sy * 0.10, sz * 0.10), (sx, 0, 0), 0.011))
                studs.append(VS._stud((sx * 0.10, sy * (s * 0.5 + pro), sz * 0.10), (0, sy, 0), 0.011))
    p.add('studs', 'body', 'bay_trim', VS._join(studs))
    return p


# ---------------------------------------------------------------------------
# 3. bay_keel_rail: orbital drydock mag-carriage perimeter spine rail (len 1.0 along +Y)
# ---------------------------------------------------------------------------
def bay_keel_rail():
    p = Part('bay_keel_rail')
    hw = 0.13
    hh = 0.13
    for sx in (-1, 1):
        p.add(f'rail_cap_{sx}', 'body', 'bay_trim',
              _box_vf(sx * 0.072, 0.0, hh - 0.014, 0.064, 1.0, 0.028, ch=0.006))
        p.add(f'rail_neck_{sx}', 'body', 'bay_frame',
              _box_vf(sx * 0.078, 0.0, hh - 0.044, 0.046, 1.0, 0.036, ch=0.004))
        p.add(f'bot_chord_{sx}', 'body', 'bay_frame',
              _box_vf(sx * 0.095, 0.0, -hh + 0.022, 0.056, 1.0, 0.044, ch=0.006))
    p.add('lock_channel', 'body', 'bay_dark', _box_vf(0.0, 0.0, hh - 0.048, 0.092, 1.0, 0.032))
    # Bronze electromagnetic induction busbar nested inside the central channel
    p.add('mag_busbar', 'body', 'bay_bronze', _box_vf(0.0, 0.0, hh - 0.030, 0.030, 1.0, 0.016, ch=0.003))
    for i, yc in enumerate((-0.375, -0.125, 0.125, 0.375)):
        p.add(f'sleeper_t_{i}', 'body', 'bay_frame', _box_vf(0.0, yc, hh - 0.052, hw * 2.1, 0.052, 0.036, ch=0.005))
        p.add(f'sleeper_b_{i}', 'body', 'bay_frame', _box_vf(0.0, yc, -hh + 0.022, hw * 2.0, 0.048, 0.034, ch=0.005))
        for sx in (-1, 1):
            p.add(f'clamp_{i}_{sx}', 'body', 'bay_trim',
                  _box_vf(sx * (hw - 0.006), yc, hh - 0.028, 0.026, 0.038, 0.036, ch=0.004))
    for bi, (ya, yb) in enumerate(((-0.5, -0.25), (-0.25, 0.0), (0.0, 0.25), (0.25, 0.5))):
        for sx in (-1, 1):
            x = sx * 0.095
            z0 = -hh + 0.035 if bi % 2 == 0 else hh - 0.045
            z1 = hh - 0.045 if bi % 2 == 0 else -hh + 0.035
            p.add(f'web_{bi}_{sx}', 'body', 'bay_frame', _beam_vf((x, ya, z0), (x, yb, z1), 0.026, 0.024, ch=0.003))
    return p


# ---------------------------------------------------------------------------
# 4. bay_walkway_panel: perimeter zero-G mag-track service catwalk (1.0 x 1.0 x 0.09)
#    Placed ONLY along outer perimeter spines and rear gallery, never over central void.
# ---------------------------------------------------------------------------
def bay_walkway_panel():
    p = Part('bay_walkway_panel')
    p.add('frame_l', 'body', 'bay_frame', _box_vf(-0.46, 0.0, 0.0, 0.08, 1.0, 0.088, ch=0.012))
    p.add('frame_r', 'body', 'bay_frame', _box_vf(0.46, 0.0, 0.0, 0.08, 1.0, 0.088, ch=0.012))
    p.add('frame_f', 'body', 'bay_frame', _box_vf(0.0, -0.465, -0.006, 0.86, 0.07, 0.072, ch=0.008))
    p.add('frame_b', 'body', 'bay_frame', _box_vf(0.0, 0.465, -0.006, 0.86, 0.07, 0.072, ch=0.008))
    # Bronze tether guide rails along outer curbs
    for sx in (-1, 1):
        p.add(f'tether_rail_{sx}', 'body', 'bay_bronze', _box_vf(sx * 0.44, 0.0, 0.052, 0.026, 0.96, 0.020, ch=0.004))
    p.add('subdeck', 'body', 'bay_dark', _box_vf(0.0, 0.0, -0.020, 0.84, 0.88, 0.028))
    for py in (-0.22, 0.22):
        p.add(f'plate_{py:.2f}', 'body', 'bay_plate', _box_vf(0.0, py, 0.010, 0.78, 0.38, 0.024, ch=0.005))
        for rx in (-0.28, -0.14, 0.0, 0.14, 0.28):
            p.add(f'rib_{py:.2f}_{rx:.2f}', 'body', 'bay_trim',
                  _box_vf(rx, py, 0.026, 0.026, 0.32, 0.012, ch=0.003))
    for ry in (-0.30, 0.0, 0.30):
        p.add(f'under_rib_{ry:.2f}', 'body', 'bay_frame', _box_vf(0.0, ry, -0.044, 0.90, 0.042, 0.032, ch=0.004))
    studs = []
    for sx in (-1, 1):
        for sy in (-1, 1):
            p.add(f'cleat_{sx}_{sy}', 'body', 'bay_trim', _box_vf(sx * 0.44, sy * 0.42, 0.064, 0.052, 0.068, 0.016, ch=0.004))
            studs.append(VS._stud((sx * 0.44, sy * 0.42, 0.074), (0, 0, 1), 0.012))
    p.add('cleat_studs', 'body', 'bay_trim', VS._join(studs))
    return p


# ---------------------------------------------------------------------------
# 5. bay_control_tower: plated orbital drydock control tower (0.68 x 0.88 x 4.0)
#    Upgraded with Sunward Run 3B recessed cathedral-foundry multi-tone viewports
#    and forged-bronze/gold architectural accents.
#    Front faces -Y (Godot +Z, camera); inward bay side faces -X (Godot -X).
# ---------------------------------------------------------------------------
def bay_control_tower():
    p = Part('bay_control_tower')
    w, d, h = 0.62, 0.82, 3.96
    hh = h * 0.5

    p.add('core_shaft', 'body', 'bay_dark', _box_vf(0.0, 0.0, 0.0, w * 0.90, d * 0.90, h * 0.98, ch=0.03))
    p.add('base_plinth', 'body', 'bay_frame', _box_vf(0.0, 0.0, -1.68, w * 1.14, d * 1.12, 0.62, ch=0.045))
    p.add('base_collar', 'body', 'bay_bronze', _box_vf(0.0, 0.0, -1.36, w * 1.18, d * 1.16, 0.095, ch=0.018))
    p.add('base_gold_lip', 'body', 'bay_gold', _box_vf(0.0, 0.0, -1.305, w * 1.12, d * 1.10, 0.022, ch=0.006))

    # Underside inward mounting saddle tying the tower plinth cleanly to the outer side rail (-X side)
    p.add('inward_bracket', 'body', 'bay_frame',
          _beam_vf((-w * 0.52, 0.0, -1.78), (-w * 0.86, 0.0, -1.52), 0.14, 0.18, ch=0.018))
    p.add('inward_collar', 'body', 'bay_trim', _box_vf(-w * 0.62, 0.0, -1.66, 0.18, 0.36, 0.24, ch=0.018))

    for sx in (-1, 1):
        for sy in (-1, 1):
            p.add(f'pilaster_{sx}_{sy}', 'body', 'bay_frame',
                  _box_vf(sx * (w * 0.46), sy * (d * 0.46), -0.04, 0.13, 0.14, h * 0.94, ch=0.022))

    tier_zs = [-1.05, -0.50, 0.05, 0.60, 1.62]
    for ti, zc in enumerate(tier_zs):
        th = 0.46 if ti < 4 else 0.36
        for sy in (-1, 1):
            p.add(f'panel_y_{ti}_{sy}', 'body', 'bay_plate',
                  _box_vf(0.0, sy * (d * 0.47), zc, w * 0.78, 0.075, th, ch=0.018))
        for sx in (-1, 1):
            p.add(f'panel_x_{ti}_{sx}', 'body', 'bay_plate',
                  _box_vf(sx * (w * 0.47), 0.0, zc, 0.075, d * 0.78, th, ch=0.018))
        band_mat = 'bay_bronze' if ti in (1, 3) else 'bay_trim'
        p.add(f'band_{ti}', 'body', band_mat,
              _box_vf(0.0, 0.0, zc - th * 0.5 - 0.025, w * 1.05, d * 1.05, 0.048, ch=0.010))

    # Cantilevered armored upper Operations Cab projecting toward camera (-Y) and bay (-X)
    cab_z = 1.14
    p.add('cab_body', 'body', 'bay_plate', _box_vf(-0.04, -0.05, cab_z, w * 1.18, d * 1.16, 0.56, ch=0.045))
    p.add('cab_brow', 'body', 'bay_frame', _box_vf(-0.05, -0.07, cab_z + 0.30, w * 1.24, d * 1.24, 0.11, ch=0.024))
    p.add('cab_brow_bronze', 'body', 'bay_bronze', _box_vf(-0.05, -0.08, cab_z + 0.355, w * 1.18, d * 1.18, 0.036, ch=0.008))
    p.add('cab_sill', 'body', 'bay_trim', _box_vf(-0.05, -0.06, cab_z - 0.30, w * 1.22, d * 1.20, 0.085, ch=0.016))
    for sx in (-0.24, 0.16):
        p.add(f'corbel_f_{sx:.2f}', 'body', 'bay_bronze',
              _beam_vf((sx, -d * 0.42, cab_z - 0.58), (sx, -d * 0.56, cab_z - 0.28), 0.08, 0.09, ch=0.012))

    # Run 3B recessed cathedral-foundry multi-tone observation viewports on Ops Cab (front -Y and bay -X)
    _sunward_viewport(p, 'cab_win_front', 0.48, 0.20, depth=0.068, panes=3,
                      origin=(-0.04, -0.05 - d * 0.58, cab_z), out_n=(0, -1, 0), up_v=(0, 0, 1), seed_offset=1)
    _sunward_viewport(p, 'cab_win_inward', 0.52, 0.20, depth=0.068, panes=3,
                      origin=(-0.04 - w * 0.59, -0.05, cab_z), out_n=(-1, 0, 0), up_v=(0, 0, 1), seed_offset=2)

    # Secondary engineering deck Run 3B recessed viewports (distinct seeds so every level varies naturally)
    for idx, wz in enumerate((-0.50, 0.05, 0.60)):
        _sunward_viewport(p, f'eng_win_f_{idx}', 0.34, 0.135, depth=0.056, panes=2,
                          origin=(0.0, -d * 0.50, wz), out_n=(0, -1, 0), up_v=(0, 0, 1), seed_offset=10 + idx)
        _sunward_viewport(p, f'eng_win_in_{idx}', 0.40, 0.135, depth=0.056, panes=3,
                          origin=(-w * 0.50, 0.0, wz), out_n=(-1, 0, 0), up_v=(0, 0, 1), seed_offset=20 + idx)

    # Sunward heat-exchanger louver vents on lower shaft & outer flank + pressure hatch on plinth
    _mount_vs(p, 'vent_front_lo', VS.vent(0.34, 0.26, slats=4, depth=0.055, fr=0.030),
              (0.0, -d * 0.50, -1.05), (0, -1, 0), (0, 0, 1))
    _mount_vs(p, 'vent_side_mid', VS.vent(0.38, 0.30, slats=5, depth=0.055, fr=0.030),
              (w * 0.50, 0.0, -0.50), (1, 0, 0), (0, 0, 1))
    _mount_vs(p, 'base_hatch', VS.hatch(0.28, 0.28), (0.0, -d * 0.56, -1.66), (0, -1, 0), (0, 0, 1), scale=0.88)

    # Vertical armored power conduit trunk with bronze clamp collars
    p.add('power_trunk', 'body', 'bay_trim', rod((w * 0.52, -d * 0.22, -1.85), (w * 0.52, -d * 0.22, 1.82), 0.032, n=8))
    clamps = [rod((w * 0.52, -d * 0.22, zc - 0.028), (w * 0.52, -d * 0.22, zc + 0.028), 0.048, n=8)
              for zc in (-1.1, -0.3, 0.5, 1.4)]
    p.add('trunk_clamps', 'body', 'bay_bronze', VS._join(clamps))

    # Rooftop armored machinery penthouse + compact sensor fin
    p.add('roof_cap', 'body', 'bay_frame', _box_vf(0.0, 0.0, hh - 0.08, w * 1.08, d * 1.08, 0.16, ch=0.028))
    p.add('roof_penthouse', 'body', 'bay_plate', _box_vf(0.02, 0.06, hh + 0.06, w * 0.72, d * 0.66, 0.18, ch=0.024))
    p.add('sensor_fin', 'body', 'bay_bronze', _box_vf(0.16, 0.18, hh + 0.22, 0.06, 0.24, 0.22, ch=0.012))
    p.add('sensor_fin_edge', 'body', 'bay_gold', _box_vf(0.16, 0.06, hh + 0.22, 0.032, 0.028, 0.18, ch=0.006))
    return p


# ---------------------------------------------------------------------------
# 6. bay_service_module: horizontal zero-G telemetry & maintenance gallery (3.42 x 0.58 x 0.52)
#    Upgraded with Run 3B recessed cathedral-foundry multi-tone viewports and bronze rib straps.
# ---------------------------------------------------------------------------
def bay_service_module():
    p = Part('bay_service_module')
    length, depth, height = 3.40, 0.56, 0.58
    p.add('body', 'body', 'bay_plate', _box_vf(0.0, 0.0, 0.02, length, depth, height, ch=0.048))
    for sz in (-1, 1):
        p.add(f'rail_{sz}', 'body', 'bay_frame',
              _box_vf(0.0, 0.0, 0.02 + sz * (height * 0.5 + 0.012), length * 0.96, depth * 0.86, 0.044, ch=0.010))
    for i in range(6):
        x = -length * 0.48 + i * (length * 0.96 / 5.0)
        p.add(f'rib_{i}', 'body', 'bay_frame', _box_vf(x, 0.0, 0.02, 0.095, depth * 1.12, height * 1.10, ch=0.016))
        p.add(f'rib_band_{i}', 'body', 'bay_bronze', _box_vf(x, 0.0, 0.02, 0.045, depth * 1.16, height * 1.14, ch=0.008))
    for sx in (-1, 1):
        p.add(f'endcap_{sx}', 'body', 'bay_frame',
              _box_vf(sx * (length * 0.5 + 0.02), 0.0, 0.02, 0.08, depth * 0.88, height * 0.86, ch=0.020))

    bay_w = length * 0.96 / 5.0
    for b in range(5):
        xc = -length * 0.48 + (b + 0.5) * bay_w
        if b in (0, 2, 4):
            _sunward_viewport(p, f'gal_win_{b}', 0.42, 0.155, depth=0.056, panes=3,
                              origin=(xc, -depth * 0.50, 0.12), out_n=(0, -1, 0), up_v=(0, 0, 1), seed_offset=40 + b)
        else:
            _mount_vs(p, f'vent_{b}', VS.vent(0.40, 0.24, slats=4, depth=0.05, fr=0.028),
                      (xc, -depth * 0.50, 0.08), (0, -1, 0), (0, 0, 1))
        if b in (0, 2, 4):
            p.add(f'clamp_{b}', 'body', 'bay_trim', _box_vf(xc, depth * 0.54, -0.06, 0.16, 0.22, 0.44, ch=0.015))

    for py in (-0.11, 0.11):
        p.add(f'pipe_{py:.2f}', 'body', 'bay_trim',
              rod((-length * 0.46, py, -height * 0.52), (length * 0.46, py, -height * 0.52), 0.032, n=8))
    return p


# ---------------------------------------------------------------------------
# 7. bay_roof_plate: overhead armored radiation/micrometeorite baffle canopy (1.06 x 0.96 x 0.14)
# ---------------------------------------------------------------------------
def bay_roof_plate():
    p = Part('bay_roof_plate')
    p.add('slab_main', 'body', 'bay_plate', _box_vf(0.0, 0.0, 0.0, 1.04, 0.94, 0.078, ch=0.022))
    p.add('slab_cap', 'body', 'bay_frame', _box_vf(0.0, 0.0, 0.034, 0.88, 0.78, 0.036, ch=0.012))
    for sx in (-0.36, 0.0, 0.36):
        p.add(f'top_rib_{sx:.2f}', 'body', 'bay_frame', _box_vf(sx, 0.0, 0.062, 0.082, 0.92, 0.048, ch=0.010))
    # Subtle bronze front/back lip strakes tying canopy to Sunward Run 3B palette
    for sy in (-0.45, 0.45):
        p.add(f'lip_bronze_{sy:.2f}', 'body', 'bay_bronze', _box_vf(0.0, sy, 0.008, 0.96, 0.045, 0.048, ch=0.010))
    for sy in (-0.34, 0.34):
        p.add(f'under_bar_{sy:.2f}', 'body', 'bay_dark', _box_vf(0.0, sy, -0.056, 0.98, 0.095, 0.052, ch=0.008))
    for sx in (-0.42, 0.42):
        for sy in (-0.36, 0.36):
            p.add(f'claw_{sx:.2f}_{sy:.2f}', 'body', 'bay_trim',
                  _box_vf(sx, sy, -0.072, 0.13, 0.14, 0.072, ch=0.014))
    _mount_vs(p, 'roof_vent', VS.vent(0.30, 0.48, slats=6, depth=0.04, fr=0.028),
              (0.0, 0.0, 0.042), (0, 0, 1), (0, 1, 0))
    p.add('rivets_f', 'body', 'bay_trim', _rivet_row((-0.44, -0.42, 0.042), (0.44, -0.42, 0.042), (0, 0, 1), 8, 0.014))
    p.add('rivets_b', 'body', 'bay_trim', _rivet_row((-0.44, 0.42, 0.042), (0.44, 0.42, 0.042), (0, 0, 1), 8, 0.014))
    return p


# ---------------------------------------------------------------------------
# 8. bay_welder_gantry: Zero-G rail-mounted robotic orbital welder & hull-scanner rig
#    Replaces gravity winch trolley, dangling cables, and hanging pulley hook.
#    Origin (0, 0, 0) wraps around the overhead truss at z = 0; articulated twin-link
#    robotic boom reaches down-and-left (-X, toward ship center, AWAY from Hollow Sun)
#    to z = -0.90 max drop (strictly clear of all orbiting hull classes!).
# ---------------------------------------------------------------------------
def bay_welder_gantry():
    p = Part('bay_welder_gantry')

    # 1. Twin wrap-around zero-G truss locking bogie carriages (sleek chamfered grip around 0.22 overhead girder)
    for sx in (-0.34, 0.34):
        p.add(f'bogie_top_{sx:.2f}', 'body', 'bay_frame', _box_vf(sx, 0.0, 0.118, 0.18, 0.26, 0.036, ch=0.010))
        p.add(f'bogie_bot_{sx:.2f}', 'body', 'bay_frame', _box_vf(sx, 0.0, -0.132, 0.20, 0.28, 0.056, ch=0.012))
        for sy in (-0.132, 0.132):
            p.add(f'bogie_cheek_{sx:.2f}_{sy:.2f}', 'body', 'bay_trim',
                  _box_vf(sx, sy, -0.008, 0.15, 0.036, 0.26, ch=0.008))
            p.add(f'bogie_roller_{sx:.2f}_{sy:.2f}', 'body', 'bay_bronze',
                  _hex_bolt(Vector((sx, sy + (0.018 if sy > 0 else -0.018), 0.04)), (0, 1 if sy > 0 else -1, 0), 0.020, 0.018))
    # Longitudinal carriage bridge spine joining both bogies under the truss
    p.add('carriage_spine', 'body', 'bay_frame', _box_vf(0.0, 0.0, -0.165, 0.92, 0.30, 0.095, ch=0.018))
    p.add('carriage_rail_trim', 'body', 'bay_bronze', _box_vf(0.0, -0.155, -0.165, 0.86, 0.036, 0.068, ch=0.008))
    p.add('carriage_gold_bar', 'body', 'bay_gold', _box_vf(0.0, -0.174, -0.150, 0.64, 0.018, 0.020, ch=0.004))

    # 2. Armored rotary servo turret housing under carriage (aged forged bronze + dark iron)
    p.add('turret_collar', 'body', 'bay_trim',
          _zrev([(-0.26, 0.22), (-0.21, 0.25), (-0.19, 0.25)], n=12, cap0=True, cap1=True))
    p.add('turret_core', 'body', 'bay_bronze', _box_vf(0.0, 0.0, -0.32, 0.44, 0.36, 0.18, ch=0.032))
    p.add('turret_cap_f', 'body', 'bay_frame', _box_vf(0.0, -0.18, -0.32, 0.32, 0.06, 0.14, ch=0.014))
    p.add('turret_gold_ring', 'body', 'bay_gold', _box_vf(0.0, 0.0, -0.235, 0.46, 0.38, 0.026, ch=0.006))
    for sx in (-1, 1):
        p.add(f'servo_drum_{sx}', 'body', 'bay_frame',
              moved(revolve([(-0.06, 0.078), (0.06, 0.078)], n=12, cap0=True, cap1=True),
                    Matrix.Translation((sx * 0.25, 0.02, -0.32))))
        p.add(f'servo_cap_{sx}', 'body', 'bay_trim',
              moved(revolve([(-0.02, 0.052), (0.02, 0.052)], n=10, cap0=True, cap1=True),
                    Matrix.Translation((sx * 0.31, 0.02, -0.32))))
    # Front amber telemetry status bezel (-Y faces camera)
    p.add('status_bezel', 'body', 'bay_trim', _box_vf(0.0, -0.215, -0.31, 0.14, 0.036, 0.062, ch=0.008))
    p.add('status_lens', 'body', 'bay_glow_amber', _box_vf(0.0, -0.232, -0.31, 0.095, 0.018, 0.032, ch=0.004))

    # 3. Rigid articulated twin-link zero-G manipulator boom (leans -X toward ship center, -Y toward bay)
    shoulder = Vector((-0.06, -0.02, -0.36))
    elbow = Vector((-0.44, -0.22, -0.58))
    wrist = Vector((-0.66, -0.46, -0.78))

    # Twin parallel upper space-truss chords + cross-ties + hydraulic pitch actuator
    for off in (Vector((0.0, -0.075, 0.035)), Vector((0.0, 0.075, -0.035))):
        p.add(f'upper_chord_{off.y:.3f}', 'body', 'bay_frame', _beam_vf(shoulder + off, elbow + off, 0.056, 0.052, ch=0.010))
    for t in (0.28, 0.56, 0.82):
        mid = shoulder.lerp(elbow, t)
        p.add(f'upper_tie_{t:.2f}', 'body', 'bay_trim',
              _beam_vf(mid + Vector((0, -0.075, 0.035)), mid + Vector((0, 0.075, -0.035)), 0.032, 0.032, ch=0.005))
    # Hydraulic actuator barrel + bright steel piston bracing the upper boom
    act_a = Vector((0.14, -0.04, -0.34))
    act_m = act_a.lerp(elbow + Vector((0.06, 0.0, 0.04)), 0.58)
    act_b = elbow + Vector((0.06, 0.0, 0.04))
    p.add('upper_act_barrel', 'body', 'bay_bronze', rod(act_a, act_m, 0.032, n=10))
    p.add('upper_act_rod', 'body', 'bay_trim', rod(act_m, act_b, 0.019, n=8))

    # Bolted rotary elbow knuckle drum
    p.add('elbow_drum', 'body', 'bay_bronze',
          moved(revolve([(-0.115, 0.088), (0.115, 0.088)], n=14, cap0=True, cap1=True),
                Matrix.Translation(elbow) @ Matrix.Rotation(math.pi * 0.5, 4, 'Z')))
    p.add('elbow_axle', 'body', 'bay_trim',
          rod(elbow + Vector((0, -0.14, 0)), elbow + Vector((0, 0.14, 0)), 0.040, n=10))

    # Articulated forearm truss boom + armored flexible power conduit + forearm actuator
    for off in (Vector((0.045, -0.045, 0.0)), Vector((-0.045, 0.045, 0.0))):
        p.add(f'forearm_bar_{off.x:.3f}', 'body', 'bay_frame', _beam_vf(elbow + off, wrist + off, 0.042, 0.044, ch=0.008))
    p.add('forearm_pipe', 'body', 'bay_bronze',
          rod(elbow + Vector((0.0, 0.0, 0.065)), wrist + Vector((0.0, 0.0, 0.055)), 0.022, n=8))
    p.add('forearm_act', 'body', 'bay_trim',
          rod(elbow + Vector((0.0, 0.0, -0.075)), wrist + Vector((0.04, 0.04, -0.02)), 0.018, n=8))

    # 4. Robotic wrist head with dual splayed plasma-welder / laser-scanner emitter arms
    p.add('wrist_hub', 'body', 'bay_bronze', _box_vf(wrist.x, wrist.y, wrist.z, 0.22, 0.20, 0.14, ch=0.026))
    p.add('wrist_gold', 'body', 'bay_gold', _box_vf(wrist.x, wrist.y, wrist.z + 0.055, 0.18, 0.16, 0.024, ch=0.006))
    # Central diagnostic optical scanner pod facing down-inward toward hull
    scan_pt = wrist + Vector((-0.04, -0.04, -0.075))
    p.add('scanner_shroud', 'body', 'bay_dark', _box_vf(scan_pt.x, scan_pt.y, scan_pt.z, 0.10, 0.10, 0.06, ch=0.012))
    p.add('scanner_lens', 'body', 'bay_glow_amber', _box_vf(scan_pt.x, scan_pt.y, scan_pt.z - 0.025, 0.062, 0.062, 0.022, ch=0.005))

    # Twin articulated robotic welder / scanner prongs splayed symmetrically off the wrist
    for s_idx, side_off in enumerate((Vector((-0.12, -0.07, -0.02)), Vector((0.09, -0.11, -0.02)))):
        j0 = wrist + side_off
        j1 = j0 + Vector((-0.09 if s_idx == 0 else 0.05, -0.08, -0.09))
        tip = j1 + Vector((-0.02, -0.04, -0.07))
        p.add(f'welder_u_{s_idx}', 'body', 'bay_frame', _beam_vf(j0, j1, 0.042, 0.038, ch=0.008))
        p.add(f'welder_k_{s_idx}', 'body', 'bay_trim', _box_vf(j1.x, j1.y, j1.z, 0.058, 0.058, 0.052, ch=0.010))
        p.add(f'welder_nozzle_{s_idx}', 'body', 'bay_trim', rod(j1, tip, 0.018, n=8))
        p.add(f'welder_collar_{s_idx}', 'body', 'bay_gold', rod(j1.lerp(tip, 0.45), j1.lerp(tip, 0.72), 0.026, n=8))
        p.add(f'welder_tip_{s_idx}', 'body', 'bay_glow_work', rod(j1.lerp(tip, 0.85), tip, 0.012, n=6))
    return p


# ---------------------------------------------------------------------------
# 9. bay_umbilical_arm: Zero-G articulated rail-mounted umbilical & docking boom
#    Anchors to a truss at origin (0, 0, 0) and reaches to y = +1.0 along Blender +Y
#    (Godot -Z), with an articulated mid-elbow arching in local +Z.
# ---------------------------------------------------------------------------
def bay_umbilical_arm():
    p = Part('bay_umbilical_arm')

    # 1. Heavy truss-clamping saddle collar + rotary azimuth drum at origin (y = -0.08..+0.14)
    p.add('clamp_saddle', 'body', 'bay_frame', _box_vf(0.0, 0.0, 0.0, 0.30, 0.20, 0.32, ch=0.024))
    p.add('clamp_strap', 'body', 'bay_trim', _box_vf(0.0, 0.02, 0.0, 0.34, 0.12, 0.36, ch=0.016))
    for sx in (-1, 1):
        for sz in (-1, 1):
            p.add(f'clamp_bolt_{sx}_{sz}', 'body', 'bay_trim',
                  _hex_bolt(Vector((sx * 0.17, 0.02, sz * 0.11)), (sx, 0, 0), 0.016, 0.016))
    # Rotary azimuth housing + bronze manifold collar
    p.add('azimuth_drum', 'body', 'bay_bronze',
          _zrev([(-0.12, 0.11), (0.12, 0.11)], n=12, cap0=True, cap1=True))
    p.add('manifold_box', 'body', 'bay_bronze', _box_vf(0.0, 0.12, 0.0, 0.22, 0.14, 0.20, ch=0.022))
    p.add('manifold_gold', 'body', 'bay_gold', _box_vf(0.0, 0.15, 0.095, 0.18, 0.08, 0.024, ch=0.005))

    # 2. Primary articulated space-truss upper boom (y = 0.14..0.54, arcing to z = +0.16)
    p0 = Vector((0.0, 0.14, 0.02))
    elbow = Vector((0.0, 0.54, 0.17))
    wrist = Vector((0.0, 0.87, 0.02))

    for sx in (-0.065, 0.065):
        p.add(f'boom_a_{sx:.3f}', 'body', 'bay_frame',
              _beam_vf(p0 + Vector((sx, 0.0, 0.03)), elbow + Vector((sx, 0.0, 0.02)), 0.044, 0.046, ch=0.008))
        p.add(f'boom_a_lo_{sx:.3f}', 'body', 'bay_dark',
              _beam_vf(p0 + Vector((sx * 0.8, 0.0, -0.05)), elbow + Vector((sx * 0.8, 0.0, -0.05)), 0.026, 0.028, ch=0.005))
    for t in (0.30, 0.65):
        m_hi = (p0 + Vector((0, 0, 0.03))).lerp(elbow + Vector((0, 0, 0.02)), t)
        p.add(f'boom_tie_{t:.2f}', 'body', 'bay_trim', _box_vf(0.0, m_hi.y, m_hi.z, 0.15, 0.032, 0.044, ch=0.005))

    # Twin armored flexible fuel/power umbilical conduits strapped beneath the upper boom
    for sx in (-0.042, 0.042):
        c0 = Vector((sx, 0.12, -0.06))
        c1 = Vector((sx, 0.52, 0.06))
        c2 = Vector((sx, 0.88, -0.05))
        p.add(f'hose_u_{sx:.3f}', 'body', 'bay_dark', rod(c0, c1, 0.024, n=8))
        p.add(f'hose_l_{sx:.3f}', 'body', 'bay_dark', rod(c1, c2, 0.022, n=8))
        for t in (0.25, 0.55, 0.85):
            pt = c0.lerp(c1, t)
            p.add(f'hose_ring_u_{sx:.3f}_{t:.2f}', 'body', 'bay_bronze',
                  rod(pt - Vector((0, 0.015, 0.004)), pt + Vector((0, 0.015, 0.004)), 0.031, n=8))
            pt2 = c1.lerp(c2, t)
            p.add(f'hose_ring_l_{sx:.3f}_{t:.2f}', 'body', 'bay_bronze',
                  rod(pt2 - Vector((0, 0.015, -0.004)), pt2 + Vector((0, 0.015, -0.004)), 0.029, n=8))

    # 3. Bolted rotary elbow knuckle drum + twin hydraulic pitch cylinders
    p.add('elbow_drum', 'body', 'bay_bronze',
          moved(revolve([(-0.105, 0.072), (0.105, 0.072)], n=14, cap0=True, cap1=True),
                Matrix.Translation(elbow)))
    p.add('elbow_axle', 'body', 'bay_trim',
          rod(elbow + Vector((-0.13, 0, 0)), elbow + Vector((0.13, 0, 0)), 0.032, n=10))
    p.add('pitch_act_a', 'body', 'bay_trim',
          rod(Vector((0.0, 0.14, 0.11)), elbow + Vector((0.0, -0.04, 0.065)), 0.018, n=8))
    p.add('pitch_act_b', 'body', 'bay_trim',
          rod(elbow + Vector((0.0, 0.04, 0.065)), wrist + Vector((0.0, -0.03, 0.075)), 0.016, n=8))

    # 4. Secondary tapered forearm truss boom (y = 0.54..0.87) with aged-bronze sensor housing
    for sx in (-0.052, 0.052):
        p.add(f'boom_b_{sx:.3f}', 'body', 'bay_frame',
              _beam_vf(elbow + Vector((sx, 0.0, 0.01)), wrist + Vector((sx * 0.85, 0.0, 0.01)), 0.038, 0.040, ch=0.007))
    p.add('forearm_box', 'body', 'bay_bronze', _box_vf(0.0, 0.70, 0.105, 0.125, 0.17, 0.066, ch=0.014))
    p.add('forearm_gold', 'body', 'bay_gold', _box_vf(0.0, 0.70, 0.142, 0.095, 0.12, 0.016, ch=0.004))

    # 5. Zero-G Magnetic Docking Coupler & Telemetry Head (y = 0.86..1.00, facing +Y toward ship)
    p.add('coupler_collar', 'body', 'bay_frame',
          moved(revolve([(-0.04, 0.115), (0.04, 0.135), (0.09, 0.135), (0.11, 0.105)], n=8, cap0=True, cap1=True),
                Matrix.Translation((0.0, 0.89, 0.01)) @ Matrix.Rotation(math.pi * 0.5, 4, 'Z')))
    p.add('coupler_bore', 'body', 'bay_dark',
          moved(revolve([(0.06, 0.072), (0.118, 0.072)], n=8, cap0=True, cap1=True),
                Matrix.Translation((0.0, 0.89, 0.01)) @ Matrix.Rotation(math.pi * 0.5, 4, 'Z')))
    p.add('coupler_gold_ring', 'body', 'bay_gold',
          moved(revolve([(0.072, 0.128), (0.096, 0.128), (0.096, 0.098), (0.072, 0.098)], n=8, closed=True),
                Matrix.Translation((0.0, 0.89, 0.01)) @ Matrix.Rotation(math.pi * 0.5, 4, 'Z')))
    # 4 aged-bronze magnetic docking alignment petals around the coupler rim
    for i in range(4):
        a = math.pi * 0.25 + i * math.pi * 0.5
        ca, sa = math.cos(a), math.sin(a)
        m = Matrix.Translation((ca * 0.12, 0.94, 0.01 + sa * 0.12)) @ Matrix.Rotation(a, 4, 'Y')
        p.add(f'petal_{i}', 'body', 'bay_bronze', moved(_box_vf(0.0, 0.0, 0.0, 0.042, 0.095, 0.048, ch=0.008), m))
    # Subtle warm-amber docking lock indicator strips on left/right shoulders of coupler
    for sx in (-1, 1):
        p.add(f'lock_bezel_{sx}', 'body', 'bay_trim', _box_vf(sx * 0.135, 0.90, 0.01, 0.024, 0.065, 0.042, ch=0.005))
        p.add(f'lock_lens_{sx}', 'body', 'bay_glow_amber', _box_vf(sx * 0.148, 0.90, 0.01, 0.014, 0.045, 0.020, ch=0.003))
    return p


# ---------------------------------------------------------------------------
# 10. bay_mooring_pylon: Zero-G lower perimeter magnetic mooring & alignment pylon
#     Replaces the gravity turntable platter, pedestal, deck pad, and cradle struts.
#     Bolts onto bay_outrigger_arm at z = 0 and angles inward (+Y) and upward (+Z)
#     to max height z = +0.58 (strictly clear of all orbiting hulls!).
# ---------------------------------------------------------------------------
def bay_mooring_pylon():
    p = Part('bay_mooring_pylon')

    # 1. Bolted octagonal forged-iron base saddle seating flush on bay_outrigger_arm pad
    p.add('base_plate', 'body', 'bay_frame',
          _zrev([(-0.04, 0.30), (0.04, 0.28), (0.08, 0.24)], n=8, cap0=True, cap1=True))
    p.add('base_collar', 'body', 'bay_trim',
          _zrev([(0.02, 0.26), (0.06, 0.26), (0.06, 0.21), (0.02, 0.21)], n=8, closed=True))
    p.add('base_studs', 'body', 'bay_trim', _stud_ring_z(0.062, 0.235, 8, r=0.015, out=False))

    # 2. Angled ribbed magnetic pylon spine leaning inward (+Y) and upward (+Z) toward floating hull
    base_pt = Vector((0.0, -0.04, 0.06))
    neck_pt = Vector((0.0, 0.30, 0.44))
    tip_pt = Vector((0.0, 0.40, 0.54))
    p.add('pylon_spine', 'body', 'bay_plate', _beam_vf(base_pt, neck_pt, 0.20, 0.18, ch=0.036))

    # Twin rear hydraulic damper struts bracing the angled pylon back to the base saddle
    for sx in (-0.12, 0.12):
        b0 = Vector((sx, -0.18, 0.05))
        b1 = Vector((sx * 0.82, 0.12, 0.34))
        p.add(f'damper_ear_{sx:.2f}', 'body', 'bay_frame', _box_vf(sx, -0.19, 0.06, 0.06, 0.08, 0.08, ch=0.010))
        p.add(f'damper_barrel_{sx:.2f}', 'body', 'bay_frame', rod(b0, b0.lerp(b1, 0.58), 0.028, n=8))
        p.add(f'damper_rod_{sx:.2f}', 'body', 'bay_trim', rod(b0.lerp(b1, 0.52), b1, 0.017, n=8))

    # 3. Twin aged-bronze electromagnetic mooring field-coil rings + 4 burnished-gold alignment fins
    axis = (tip_pt - base_pt).normalized()
    m_head = frame(neck_pt, axis, Vector((0, 0, 1)))
    for ci, x_off in enumerate((-0.14, -0.02)):
        coil = revolve([(x_off - 0.038, 0.145), (x_off + 0.038, 0.145),
                        (x_off + 0.038, 0.105), (x_off - 0.038, 0.105)], n=12, closed=True)
        p.add(f'field_coil_{ci}', 'body', 'bay_bronze', moved(coil, m_head))
        gold_ring = revolve([(x_off - 0.012, 0.156), (x_off + 0.012, 0.156),
                             (x_off + 0.012, 0.138), (x_off - 0.012, 0.138)], n=12, closed=True)
        p.add(f'coil_gold_{ci}', 'body', 'bay_gold', moved(gold_ring, m_head))

    # Faceted magnetic emitter shroud & recessed dark emitter face at the upper-inner tip
    emitter_shroud = revolve([(0.02, 0.142), (0.11, 0.165), (0.15, 0.145), (0.15, 0.105), (0.08, 0.095)], n=8, closed=True)
    p.add('emitter_shroud', 'body', 'bay_trim', moved(emitter_shroud, m_head))
    emitter_core = revolve([(0.04, 0.098), (0.11, 0.098)], n=8, cap0=True, cap1=True)
    p.add('emitter_core', 'body', 'bay_dark', moved(emitter_core, m_head))
    # Subtle warm-amber magnetic field alignment guide strips seated inside the emitter ring
    for i in range(4):
        ang = math.pi * 0.25 + i * math.pi * 0.5
        mf = m_head @ Matrix.Rotation(ang, 4, 'X')
        p.add(f'align_fin_{i}', 'body', 'bay_bronze', moved(_box_vf(0.08, 0.165, 0.0, 0.16, 0.055, 0.036, ch=0.008), mf))
        p.add(f'align_gold_{i}', 'body', 'bay_gold', moved(_box_vf(0.11, 0.192, 0.0, 0.10, 0.018, 0.018, ch=0.004), mf))
        p.add(f'emitter_slit_{i}', 'body', 'bay_glow_amber', moved(_box_vf(0.112, 0.082, 0.0, 0.022, 0.030, 0.056, ch=0.004), mf))

    # 4. Compact caged amber orbital alignment marker lamp on the outer shoulder of the pylon
    lx, ly, lz = 0.0, -0.14, 0.30
    p.add('marker_stalk', 'body', 'bay_frame', _box_vf(lx, ly, lz - 0.04, 0.10, 0.10, 0.08, ch=0.014))
    p.add('marker_bezel', 'body', 'bay_trim',
          moved(_zrev([(0.0, 0.052), (0.026, 0.046), (0.026, 0.036), (0.0, 0.036)], n=10, closed=True),
                Matrix.Translation((lx, ly, lz))))
    p.add('marker_lens', 'body', 'bay_glow_amber',
          moved(_zrev([(0.0, 0.038), (0.028, 0.036), (0.046, 0.022), (0.054, 0.001)], n=10),
                Matrix.Translation((lx, ly, lz))))
    for i in range(4):
        ang = math.pi * 0.25 + i * math.pi * 0.5
        ca, sa = math.cos(ang), math.sin(ang)
        p.add(f'marker_cage_{i}', 'body', 'bay_trim',
              rod((lx + ca * 0.046, ly + sa * 0.046, lz + 0.012), (lx + ca * 0.018, ly + sa * 0.018, lz + 0.058), 0.006, n=6))
    return p


# ---------------------------------------------------------------------------
# 11. bay_outrigger_arm: Cantilevered lower space-truss outrigger bracket
#     Bolts onto an outer lower perimeter spine rail at y = 0 and cantilevers to y = 1.0
#     along Blender +Y (Godot -Z) with an angled under-brace and pylon seat pad.
# ---------------------------------------------------------------------------
def bay_outrigger_arm():
    p = Part('bay_outrigger_arm')

    # Bolted rear mounting clamp collar wrapping the outer lower perimeter rail
    p.add('mount_collar', 'body', 'bay_trim', _box_vf(0.0, 0.0, 0.0, 0.36, 0.16, 0.30, ch=0.018))
    p.add('mount_gusset_lo', 'body', 'bay_frame', _box_vf(0.0, 0.04, -0.22, 0.28, 0.14, 0.24, ch=0.016))
    for sx in (-1, 1):
        p.add(f'mount_bolt_{sx}', 'body', 'bay_trim',
              _hex_bolt(Vector((sx * 0.18, 0.0, 0.08)), (sx, 0, 0), 0.016, 0.016))

    # Twin horizontal upper space-truss chords running from y = 0.0 to y = 0.96
    for sx in (-0.11, 0.11):
        p.add(f'top_chord_{sx:.2f}', 'body', 'bay_frame', _box_vf(sx, 0.48, 0.055, 0.058, 0.96, 0.068, ch=0.010))
        # Tapered diagonal lower compression brace rising from rail under-gusset to pylon seat
        p.add(f'knee_brace_{sx:.2f}', 'body', 'bay_frame',
              _beam_vf((sx, 0.04, -0.28), (sx, 0.88, -0.04), 0.054, 0.058, ch=0.010))
    # Internal X-web diagonal trusses & aged-bronze mid splice collar
    for bi, (ya, yb) in enumerate(((0.10, 0.48), (0.48, 0.84))):
        p.add(f'xweb_a_{bi}', 'body', 'bay_trim', _beam_vf((-0.10, ya, 0.05), (0.10, yb, 0.05), 0.024, 0.020, ch=0.004))
        p.add(f'xweb_b_{bi}', 'body', 'bay_trim', _beam_vf((0.10, ya, 0.05), (-0.10, yb, 0.05), 0.024, 0.020, ch=0.004))
    p.add('mid_tie', 'body', 'bay_bronze', _box_vf(0.0, 0.48, -0.04, 0.29, 0.068, 0.24, ch=0.010))

    # Bolted octagonal pylon mounting seat pad at cantilevered tip (y = 0.94, top z = 0.095)
    p.add('seat_pad', 'body', 'bay_frame', _box_vf(0.0, 0.94, 0.015, 0.44, 0.44, 0.14, ch=0.032))
    p.add('seat_lip', 'body', 'bay_bronze', _box_vf(0.0, 0.94, 0.088, 0.38, 0.38, 0.024, ch=0.008))
    return p


# ---------------------------------------------------------------------------
# 12. bay_orbital_brace: Heavy diagonal corner space-frame truss gusset (len 1.0 along +Y)
# ---------------------------------------------------------------------------
def bay_orbital_brace():
    p = Part('bay_orbital_brace')
    # Twin flanged chords + dark perforated I-beam web + bolted bronze splice collars
    for sz in (-0.075, 0.075):
        p.add(f'flange_{sz:.3f}', 'body', 'bay_frame', _box_vf(0.0, 0.0, sz, 0.14, 1.0, 0.038, ch=0.006))
    p.add('web_core', 'body', 'bay_dark', _box_vf(0.0, 0.0, 0.0, 0.048, 0.94, 0.13, ch=0.004))
    for yc in (-0.30, 0.0, 0.30):
        p.add(f'stiff_{yc:.2f}', 'body', 'bay_trim', _box_vf(0.0, yc, 0.0, 0.13, 0.036, 0.13, ch=0.005))
    for yc in (-0.46, 0.46):
        p.add(f'collar_{yc:.2f}', 'body', 'bay_bronze', _box_vf(0.0, yc, 0.0, 0.18, 0.085, 0.20, ch=0.014))
        for sx in (-1, 1):
            p.add(f'bolt_{yc:.2f}_{sx}', 'body', 'bay_trim',
                  _hex_bolt(Vector((sx * 0.09, yc, 0.0)), (sx, 0, 0), 0.014, 0.014))
    return p


# ---------------------------------------------------------------------------
# 13 & 14. bay_beacon_amber / bay_beacon_red: caged forged orbital running lights
# ---------------------------------------------------------------------------
def _make_beacon(name, glow_mat, tall=False):
    p = Part(name)
    stanchion_h = 0.16 if tall else 0.09
    p.add('base', 'body', 'bay_frame',
          _zrev([(-stanchion_h, 0.125), (-stanchion_h + 0.045, 0.115), (0.0, 0.092)], n=8, cap0=True))
    p.add('collar', 'body', 'bay_bronze',
          _zrev([(-0.01, 0.108), (0.028, 0.102), (0.028, 0.078), (-0.01, 0.078)], n=12, closed=True))
    p.add('lens', 'body', glow_mat,
          _zrev([(0.014, 0.080), (0.078, 0.078), (0.128, 0.052), (0.148, 0.001)], n=14))
    p.add('cage_cap', 'body', 'bay_trim', _zrev([(0.142, 0.044), (0.158, 0.034), (0.158, 0.001)], n=8))
    for i in range(4):
        a = math.pi * 0.25 + i * math.pi * 0.5
        ca, sa = math.cos(a), math.sin(a)
        p.add(f'cage_rib_{i}', 'body', 'bay_trim',
              rod((ca * 0.094, sa * 0.094, 0.018), (ca * 0.040, sa * 0.040, 0.148), 0.009, n=6))
    return p


def bay_beacon_amber():
    return _make_beacon('bay_beacon_amber', 'bay_glow_amber', tall=False)


def bay_beacon_red():
    return _make_beacon('bay_beacon_red', 'bay_glow_red', tall=True)


# ---------------------------------------------------------------------------
# 15. bay_floodlight: swiveled armored work floodlight aimed along +Y (Godot -Z)
# ---------------------------------------------------------------------------
def bay_floodlight():
    p = Part('bay_floodlight')
    p.add('yoke_base', 'body', 'bay_frame', _box_vf(0.0, -0.15, 0.08, 0.18, 0.10, 0.10, ch=0.015))
    for sx in (-1, 1):
        p.add(f'yoke_arm_{sx}', 'body', 'bay_bronze', _box_vf(sx * 0.145, -0.06, 0.03, 0.032, 0.22, 0.06, ch=0.006))
    p.add('housing', 'body', 'bay_frame', _box_vf(0.0, -0.02, 0.0, 0.26, 0.20, 0.18, ch=0.028))
    for fz in (-0.055, 0.0, 0.055):
        p.add(f'fin_{fz:.3f}', 'body', 'bay_dark', _box_vf(0.0, -0.13, fz, 0.22, 0.045, 0.018, ch=0.003))
    for (ox, oz, sx, sz) in (
        (0.0, 0.092, 0.28, 0.026),
        (0.0, -0.092, 0.28, 0.026),
        (-0.132, 0.0, 0.026, 0.18),
        (0.132, 0.0, 0.026, 0.18),
    ):
        p.add(f'shroud_{ox:.2f}_{oz:.2f}', 'body', 'bay_trim', _box_vf(ox, 0.11, oz, sx, 0.09, sz, ch=0.005))
    p.add('lens', 'body', 'bay_glow_work', _box_vf(0.0, 0.082, 0.0, 0.21, 0.028, 0.13, ch=0.008))
    return p


BUILDERS = {
    'bay_truss_unit': bay_truss_unit,
    'bay_truss_joint': bay_truss_joint,
    'bay_keel_rail': bay_keel_rail,
    'bay_walkway_panel': bay_walkway_panel,
    'bay_control_tower': bay_control_tower,
    'bay_service_module': bay_service_module,
    'bay_roof_plate': bay_roof_plate,
    'bay_welder_gantry': bay_welder_gantry,
    'bay_umbilical_arm': bay_umbilical_arm,
    'bay_mooring_pylon': bay_mooring_pylon,
    'bay_outrigger_arm': bay_outrigger_arm,
    'bay_orbital_brace': bay_orbital_brace,
    'bay_beacon_amber': bay_beacon_amber,
    'bay_beacon_red': bay_beacon_red,
    'bay_floodlight': bay_floodlight,
}
