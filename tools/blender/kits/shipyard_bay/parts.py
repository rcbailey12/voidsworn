"""Shipyard preview bay authored kit parts (issue 3296, R362, RULEBOOK 6.9a).

Builds 17 modular industrial space-dockyard meshes using the shared ship-kit
geometry plumbing (tools/blender/kits/shared/geom.py) and Sunward Crusade
fittings (tools/blender/kits/voidsworn/parts.py: slit, vent, hatch, hatchbox,
plate_slab, rivets).

Coordinate convention (Blender space -> glTF export_yup=True -> Godot space):
  Blender +X -> Godot +X (right)
  Blender +Z -> Godot +Y (up)
  Blender -Y -> Godot +Z (front, toward camera)
  Blender +Y -> Godot -Z (back, away from camera / Godot look_at forward)

Linear modular parts (bay_truss_unit, bay_keel_rail, bay_strut) run along
Blender +Y from -0.5 to +0.5 (Godot -Z), so Godot Basis.looking_at(dir, up)
aligns them directly with zero extra rotation. Vertical linear parts
(bay_pedestal, bay_hoist_cable) run along Blender +Z from -0.5 to +0.5
(Godot +Y).
"""
import importlib.util
import math
import os
import sys

from mathutils import Matrix, Vector

HERE = os.path.dirname(os.path.abspath(__file__))
KITS = os.path.normpath(os.path.join(HERE, '..'))
SHARED = os.path.join(KITS, 'shared')
if SHARED not in sys.path:
    sys.path.insert(0, SHARED)

from geom import Part, block, frame, moved, octa, prism, revolve, ring_band, rod  # noqa: E402


def _load_voidsworn_parts():
    spec = importlib.util.spec_from_file_location(
        'shipyard_bay_vs_parts', os.path.join(KITS, 'voidsworn', 'parts.py')
    )
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


VS = _load_voidsworn_parts()

# Map Sunward kit material tags onto the shipyard bay's calibrated finish zones.
VS_MAT_MAP = {
    'siron': 'bay_plate',
    'siron2': 'bay_frame',
    'sworn': 'bay_trim',
    'dark': 'bay_dark',
    'glow': 'bay_window_lit',
    'ember': 'bay_vent_ember',
    'embar': 'bay_vent_ember',
    'frost': 'bay_glow_work',
}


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


def _mount_vs(part, tag, vs_part, origin, out_n, up_v=Vector((0, 0, 1)), scale=1.0, mat_override=None):
    """Mount a voidsworn/parts.py fitting (slit, vent, hatch, lamp) onto a surface.

    In voidsworn/parts.py:
      - slit() and vent() rotate local (+X depth, +Y width, +Z up) via (-v.z, v.y, v.x),
        so their final local frame is: +Z = outward normal, -X = up, +Y = left.
      - hatch() and lamp() are symmetric around +Z outward normal (+X = hood side on lamp).
    """
    n = Vector(out_n).normalized()
    u = Vector(up_v)
    u = (u - n * u.dot(n))
    if u.length < 1e-5:
        u = n.orthogonal()
    u.normalize()
    # Local -X = up -> Local +X = -up; Local +Y = n x (+X) = u x n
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


# ---------------------------------------------------------------------------
# 1. bay_truss_unit: modular heavy lattice girder bay (len 1.0 along +Y, 0.26x0.26)
# ---------------------------------------------------------------------------
def bay_truss_unit():
    p = Part('bay_truss_unit')
    w = 0.26
    hw = w * 0.5
    cw = 0.036   # main chord width
    fl = 0.014   # outer L-flange lip thickness
    y0, y1 = -0.5, 0.5

    # 4 corner flanged L-angle chords with chamfered outer edges
    corners = [(-1, -1), (1, -1), (1, 1), (-1, 1)]
    for ci, (sx, sz) in enumerate(corners):
        cx = sx * (hw - cw * 0.5)
        cz = sz * (hw - cw * 0.5)
        # Main corner angle body
        p.add(f'chord_{ci}', 'body', 'bay_frame', _box_vf(cx, 0.0, cz, cw, 1.0, cw, ch=0.006))
        # Outer steel web flanges forming real L-section profiles
        p.add(f'flange_x_{ci}', 'body', 'bay_dark',
              _box_vf(sx * (hw - cw * 0.95), 0.0, sz * (hw - fl * 0.5), cw * 0.95, 0.98, fl))
        p.add(f'flange_z_{ci}', 'body', 'bay_dark',
              _box_vf(sx * (hw - fl * 0.5), 0.0, sz * (hw - cw * 0.95), fl, 0.98, cw * 0.95))

    # End bolted splice collar frames (at y = -0.485 and +0.485) + mid batten ring (y = 0)
    for ei, yc in enumerate((-0.478, 0.0, 0.478)):
        thick = 0.044 if ei != 1 else 0.028
        mat = 'bay_trim' if ei != 1 else 'bay_frame'
        rim = hw + (0.008 if ei != 1 else 0.0)
        bar = 0.032 if ei != 1 else 0.022
        # 4 collar bars around perimeter
        p.add(f'ring_t_{ei}', 'body', mat, _box_vf(0.0, yc, rim - bar * 0.5, rim * 2.0, thick, bar, ch=0.004))
        p.add(f'ring_b_{ei}', 'body', mat, _box_vf(0.0, yc, -rim + bar * 0.5, rim * 2.0, thick, bar, ch=0.004))
        p.add(f'ring_l_{ei}', 'body', mat, _box_vf(-rim + bar * 0.5, yc, 0.0, bar, thick, (rim - bar) * 2.0, ch=0.004))
        p.add(f'ring_r_{ei}', 'body', mat, _box_vf(rim - bar * 0.5, yc, 0.0, bar, thick, (rim - bar) * 2.0, ch=0.004))
        # Corner bolt studs on end splice flanges
        if ei != 1:
            studs = []
            for sx, sz in corners:
                studs.append(VS._stud((sx * rim, yc, sz * (rim - 0.022)), (sx, 0, 0), 0.009))
                studs.append(VS._stud((sx * (rim - 0.022), yc, sz * rim), (0, 0, sz), 0.009))
            p.add(f'bolts_{ei}', 'body', 'bay_trim', VS._join(studs))

    # 2 sub-bays of chamfered X-bracing on all 4 faces + corner gusset plates
    bay_ys = [(-0.46, 0.0), (0.0, 0.46)]
    inset = hw - 0.016
    diag_w = 0.021
    for bi, (ya, yb) in enumerate(bay_ys):
        # Top and bottom faces (z = +-inset)
        for sz in (-1, 1):
            z = sz * inset
            p.add(f'diag_z_{bi}_{sz}_a', 'body', 'bay_frame',
                  _beam_vf((-inset, ya, z), (inset, yb, z), diag_w, diag_w * 0.72, ch=0.003))
            p.add(f'diag_z_{bi}_{sz}_b', 'body', 'bay_frame',
                  _beam_vf((inset, ya, z), (-inset, yb, z), diag_w, diag_w * 0.72, ch=0.003))
            # Center X-intersection gusset boss
            p.add(f'xgus_z_{bi}_{sz}', 'body', 'bay_trim',
                  _box_vf(0.0, (ya + yb) * 0.5, z, 0.042, 0.042, 0.024, ch=0.004))
        # Left and right faces (x = +-inset)
        for sx in (-1, 1):
            x = sx * inset
            p.add(f'diag_x_{bi}_{sx}_a', 'body', 'bay_frame',
                  _beam_vf((x, ya, -inset), (x, yb, inset), diag_w, diag_w * 0.72, ch=0.003))
            p.add(f'diag_x_{bi}_{sx}_b', 'body', 'bay_frame',
                  _beam_vf((x, ya, inset), (x, yb, -inset), diag_w, diag_w * 0.72, ch=0.003))
            p.add(f'xgus_x_{bi}_{sx}', 'body', 'bay_trim',
                  _box_vf(x, (ya + yb) * 0.5, 0.0, 0.024, 0.042, 0.042, ch=0.004))

    # Armored utility conduit pipe tucked inside one lower chord + 3 clamp collars
    cx, cz = hw - 0.056, -hw + 0.056
    p.add('conduit', 'body', 'bay_trim', rod((cx, y0 + 0.01, cz), (cx, y1 - 0.01, cz), 0.014, n=8))
    clamps = [rod((cx, yc - 0.014, cz), (cx, yc + 0.014, cz), 0.021, n=8) for yc in (-0.32, 0.0, 0.32)]
    p.add('conduit_clamps', 'body', 'bay_dark', VS._join(clamps))
    return p


# ---------------------------------------------------------------------------
# 2. bay_truss_joint: bolted forged structural junction block (0.36 cube)
# ---------------------------------------------------------------------------
def bay_truss_joint():
    p = Part('bay_truss_joint')
    s = 0.34
    p.add('core', 'body', 'bay_frame', _box_vf(0.0, 0.0, 0.0, s, s, s, ch=0.032))
    # 6 bolted socket collars on all 6 faces
    col = 0.28
    pro = 0.026
    p.add('col_x', 'body', 'bay_trim', _box_vf(0.0, 0.0, 0.0, s + pro * 2, col, col, ch=0.016))
    p.add('col_y', 'body', 'bay_trim', _box_vf(0.0, 0.0, 0.0, col, s + pro * 2, col, ch=0.016))
    p.add('col_z', 'body', 'bay_trim', _box_vf(0.0, 0.0, 0.0, col, col, s + pro * 2, ch=0.016))
    # Inner dark bolt recesses on each face
    rec = 0.16
    p.add('rec_x', 'body', 'bay_dark', _box_vf(0.0, 0.0, 0.0, s + pro * 2.2, rec, rec, ch=0.01))
    p.add('rec_y', 'body', 'bay_dark', _box_vf(0.0, 0.0, 0.0, rec, s + pro * 2.2, rec, ch=0.01))
    p.add('rec_z', 'body', 'bay_dark', _box_vf(0.0, 0.0, 0.0, rec, rec, s + pro * 2.2, ch=0.01))
    # Corner bolt studs
    studs = []
    for sx in (-1, 1):
        for sy in (-1, 1):
            for sz in (-1, 1):
                studs.append(VS._stud((sx * (s * 0.5 + pro), sy * 0.10, sz * 0.10), (sx, 0, 0), 0.011))
                studs.append(VS._stud((sx * 0.10, sy * (s * 0.5 + pro), sz * 0.10), (0, sy, 0), 0.011))
    p.add('studs', 'body', 'bay_trim', VS._join(studs))
    return p


# ---------------------------------------------------------------------------
# 3. bay_keel_rail: heavy slipway keel track girder (len 1.0 along +Y, 0.26x0.26)
# ---------------------------------------------------------------------------
def bay_keel_rail():
    p = Part('bay_keel_rail')
    hw = 0.13
    hh = 0.13
    # Twin hardened upper forged skid-rails (bright worked steel top caps)
    for sx in (-1, 1):
        p.add(f'rail_cap_{sx}', 'body', 'bay_trim',
              _box_vf(sx * 0.072, 0.0, hh - 0.014, 0.064, 1.0, 0.028, ch=0.006))
        p.add(f'rail_neck_{sx}', 'body', 'bay_frame',
              _box_vf(sx * 0.078, 0.0, hh - 0.044, 0.046, 1.0, 0.036, ch=0.004))
        # Bottom heavy flanged chord
        p.add(f'bot_chord_{sx}', 'body', 'bay_frame',
              _box_vf(sx * 0.095, 0.0, -hh + 0.022, 0.056, 1.0, 0.044, ch=0.006))
    # Recessed dark central lock-channel between the twin rails
    p.add('lock_channel', 'body', 'bay_dark', _box_vf(0.0, 0.0, hh - 0.048, 0.092, 1.0, 0.032))
    # 4 heavy cross-tie sleepers + bolt cleats along the length
    for i, yc in enumerate((-0.375, -0.125, 0.125, 0.375)):
        p.add(f'sleeper_t_{i}', 'body', 'bay_frame', _box_vf(0.0, yc, hh - 0.052, hw * 2.1, 0.052, 0.036, ch=0.005))
        p.add(f'sleeper_b_{i}', 'body', 'bay_frame', _box_vf(0.0, yc, -hh + 0.022, hw * 2.0, 0.048, 0.034, ch=0.005))
        # Clamp brackets on outside shoulders
        for sx in (-1, 1):
            p.add(f'clamp_{i}_{sx}', 'body', 'bay_trim',
                  _box_vf(sx * (hw - 0.006), yc, hh - 0.028, 0.026, 0.038, 0.036, ch=0.004))
    # Open diagonal side-web bracing (keeps airy slipway silhouette while reading solid)
    for bi, (ya, yb) in enumerate(((-0.5, -0.25), (-0.25, 0.0), (0.0, 0.25), (0.25, 0.5))):
        for sx in (-1, 1):
            x = sx * 0.095
            z0 = -hh + 0.035 if bi % 2 == 0 else hh - 0.045
            z1 = hh - 0.045 if bi % 2 == 0 else -hh + 0.035
            p.add(f'web_{bi}_{sx}', 'body', 'bay_frame', _beam_vf((x, ya, z0), (x, yb, z1), 0.026, 0.024, ch=0.003))
    return p


# ---------------------------------------------------------------------------
# 4. bay_walkway_panel: ribbed anti-slip drydock catwalk (1.0 x 1.0 x 0.09)
# ---------------------------------------------------------------------------
def bay_walkway_panel():
    p = Part('bay_walkway_panel')
    # Perimeter frame + low chamfered edge curbs
    p.add('frame_l', 'body', 'bay_frame', _box_vf(-0.46, 0.0, 0.0, 0.08, 1.0, 0.088, ch=0.012))
    p.add('frame_r', 'body', 'bay_frame', _box_vf(0.46, 0.0, 0.0, 0.08, 1.0, 0.088, ch=0.012))
    p.add('frame_f', 'body', 'bay_frame', _box_vf(0.0, -0.465, -0.006, 0.86, 0.07, 0.072, ch=0.008))
    p.add('frame_b', 'body', 'bay_frame', _box_vf(0.0, 0.465, -0.006, 0.86, 0.07, 0.072, ch=0.008))
    # Recessed dark sub-deck pan
    p.add('subdeck', 'body', 'bay_dark', _box_vf(0.0, 0.0, -0.018, 0.86, 0.90, 0.034))
    # Two raised armored tread plates with slatted rib relief
    for py in (-0.22, 0.22):
        p.add(f'plate_{py:.2f}', 'body', 'bay_plate', _box_vf(0.0, py, 0.012, 0.80, 0.40, 0.028, ch=0.005))
        for rx in (-0.30, -0.15, 0.0, 0.15, 0.30):
            p.add(f'rib_{py:.2f}_{rx:.2f}', 'body', 'bay_trim',
                  _box_vf(rx, py, 0.030, 0.028, 0.34, 0.012, ch=0.003))
    # Underside transverse stiffening ribs
    for ry in (-0.30, 0.0, 0.30):
        p.add(f'under_rib_{ry:.2f}', 'body', 'bay_frame', _box_vf(0.0, ry, -0.044, 0.90, 0.042, 0.032, ch=0.004))
    # Bolted corner tie-down cleats
    studs = []
    for sx in (-1, 1):
        for sy in (-1, 1):
            p.add(f'cleat_{sx}_{sy}', 'body', 'bay_trim', _box_vf(sx * 0.44, sy * 0.42, 0.048, 0.055, 0.075, 0.018, ch=0.004))
            studs.append(VS._stud((sx * 0.44, sy * 0.42, 0.058), (0, 0, 1), 0.012))
    p.add('cleat_studs', 'body', 'bay_trim', VS._join(studs))
    return p


# ---------------------------------------------------------------------------
# 5. bay_deck_pad: cradle armored foundation plinth (2.08 x 1.88 x 0.18, top z=0)
# ---------------------------------------------------------------------------
def bay_deck_pad():
    p = Part('bay_deck_pad')
    # Heavy octagonal-chamfered armored foundation plinth (top at z = 0.0, bottom at z = -0.18)
    # Using vertical prism loft so bottom skirt bevels outward solidly onto the keel rails
    top_ring = octa(1.00, 0.90, 0.16)
    mid_ring = octa(1.04, 0.94, 0.18)
    bot_ring = octa(1.06, 0.96, 0.20)
    # geom.prism lofts along X, so rotate X->Z
    def _vloft(layers):
        v, f = prism(layers)
        return [(-z, y, x) for (x, y, z) in v], f

    p.add('plinth', 'body', 'bay_cradle', _vloft([(-0.18, bot_ring), (-0.04, mid_ring), (0.0, top_ring)]))
    # Underside deep keel-rail interlock girders so zero sky gap can ever peek under the pad
    for sx in (-0.90, 0.0, 0.90):
        p.add(f'under_girder_{sx:.1f}', 'body', 'bay_dark', _box_vf(sx, 0.0, -0.21, 0.18, 1.72, 0.08, ch=0.01))

    # Recessed armor strake courses on top deck (4 quadrant deck plates around central hub)
    for sx in (-1, 1):
        for sy in (-1, 1):
            p.add(f'deck_plate_{sx}_{sy}', 'body', 'bay_cradle',
                  _box_vf(sx * 0.48, sy * 0.44, 0.010, 0.78, 0.68, 0.022, ch=0.008))
    # Perimeter bolted curbing plates
    for sy in (-1, 1):
        p.add(f'curb_y_{sy}', 'body', 'bay_frame', _box_vf(0.0, sy * 0.85, 0.018, 1.44, 0.11, 0.036, ch=0.008))
    for sx in (-1, 1):
        p.add(f'curb_x_{sx}', 'body', 'bay_frame', _box_vf(sx * 0.94, 0.0, 0.018, 0.11, 1.24, 0.036, ch=0.008))

    # Central heavy bolted pedestal foundation flange ring (matches bay_pedestal bottom r=0.54)
    p.add('hub_ring', 'body', 'bay_trim',
          _zrev([(-0.01, 0.66), (0.048, 0.64), (0.058, 0.56), (0.01, 0.50)], n=16, closed=True))
    p.add('hub_well', 'body', 'bay_dark', _zrev([(0.0, 0.52), (0.025, 0.52)], n=16, cap1=True))
    p.add('hub_studs', 'body', 'bay_trim', _stud_ring_z(0.056, 0.60, 16, r=0.018, out=False))
    # 8 radial buttress gusset ribs locking the hub ring into the deck pad
    for i in range(8):
        a = math.tau * i / 8.0
        ca, sa = math.cos(a), math.sin(a)
        p.add(f'hub_rib_{i}', 'body', 'bay_frame',
              _beam_vf((ca * 0.54, sa * 0.54, 0.036), (ca * 0.82, sa * 0.82, 0.012), 0.048, 0.044, ch=0.006))

    # 4 heavy corner clevis anchor pads at the EXACT diagonal strut landing points (+-0.90, +-0.75)
    for sx in (-1, 1):
        for sy in (-1, 1):
            ax, ay = sx * 0.90, sy * 0.75
            # Bolted steel anchor baseplate
            p.add(f'foot_base_{sx}_{sy}', 'body', 'bay_trim', _box_vf(ax, ay, 0.020, 0.24, 0.22, 0.042, ch=0.008))
            # Twin clevis lug ears facing inward toward center
            dir_v = Vector((-ax, -ay, 0.0)).normalized()
            side_v = Vector((-dir_v.y, dir_v.x, 0.0))
            for es in (-1, 1):
                ec = Vector((ax, ay, 0.068)) + side_v * (es * 0.048)
                p.add(f'clevis_ear_{sx}_{sy}_{es}', 'body', 'bay_frame',
                      _box_vf(ec.x, ec.y, ec.z, 0.085, 0.085, 0.085, ch=0.012))
            # Horizontal clevis pivot pin across the ears
            p0 = Vector((ax, ay, 0.078)) - side_v * 0.075
            p1 = Vector((ax, ay, 0.078)) + side_v * 0.075
            p.add(f'clevis_pin_{sx}_{sy}', 'body', 'bay_trim', rod(p0, p1, 0.024, n=10))

    # 2 Sunward forged inspection hatches mounted on left/right pad wings
    for sx in (-1, 1):
        _mount_vs(p, f'hatch_{sx}', VS.hatch(0.28, 0.28), (sx * 0.72, 0.0, 0.018), (0, 0, 1), (0, 1, 0), scale=0.85)
    return p


# ---------------------------------------------------------------------------
# 6. bay_turntable: geared ship cradle platform (radius ~1.35, height 0.22)
# ---------------------------------------------------------------------------
def bay_turntable():
    p = Part('bay_turntable')
    # Main circular beveled armored turntable platter (centered at z=0, top +0.085, bottom -0.105)
    prof = [
        (-0.105, 0.92),
        (-0.105, 1.18),
        (-0.072, 1.30),
        (-0.020, 1.35),
        (0.045, 1.34),
        (0.078, 1.26),
        (0.078, 0.42),
        (0.052, 0.36),
        (0.052, 0.001),
    ]
    p.add('platter', 'body', 'bay_cradle', _zrev(prof, n=32, cap0=True, cap1=False))
    # Outer raised forged bumper ring
    p.add('rim_ring', 'body', 'bay_frame',
          _zrev([(0.042, 1.24), (0.098, 1.24), (0.108, 1.18), (0.108, 1.11), (0.072, 1.11)], n=32, closed=True))
    p.add('rim_studs', 'body', 'bay_trim', _stud_ring_z(0.108, 1.145, 24, r=0.016, out=False))

    # Lower geared slew-bearing collar with 32 sculpted gear teeth around the waist
    p.add('slew_ring', 'body', 'bay_trim',
          _zrev([(-0.088, 1.22), (-0.088, 1.31), (-0.032, 1.31), (-0.032, 1.22)], n=32, closed=True))
    for i in range(32):
        a = math.tau * i / 32.0
        ca, sa = math.cos(a), math.sin(a)
        m = Matrix.Translation((ca * 1.325, sa * 1.325, -0.060)) @ Matrix.Rotation(a, 4, 'Z')
        p.add(f'tooth_{i}', 'body', 'bay_trim', moved(_box_vf(0, 0, 0, 0.052, 0.055, 0.046, ch=0.008), m))

    # Central recessed bearing hub cap with bolted collar
    p.add('center_cap', 'body', 'bay_trim',
          _zrev([(0.048, 0.44), (0.088, 0.40), (0.096, 0.28), (0.096, 0.001)], n=16))
    p.add('center_studs', 'body', 'bay_trim', _stud_ring_z(0.089, 0.34, 12, r=0.015, out=False))

    # 8 heavy radial forged keel-support ribs / docking chocks radiating across the top deck
    for i in range(8):
        a = math.tau * i / 8.0
        ca, sa = math.cos(a), math.sin(a)
        m = Matrix.Rotation(a, 4, 'Z')
        # Main sloped keel chock rib
        p.add(f'chock_{i}', 'body', 'bay_frame',
              moved(_box_vf(0.76, 0.0, 0.092, 0.66, 0.11, 0.052, ch=0.014), m))
        # Machined wear cap pad on top of chock
        p.add(f'chock_cap_{i}', 'body', 'bay_trim',
              moved(_box_vf(0.78, 0.0, 0.120, 0.56, 0.072, 0.016, ch=0.004), m))
        # Underside structural web rib connecting central bearing to rim
        p.add(f'under_rib_{i}', 'body', 'bay_frame',
              moved(_box_vf(0.74, 0.0, -0.118, 0.72, 0.088, 0.055, ch=0.008), m))

    # Underside 4 clevis attachment lugs at 45 deg (radius 0.75) for the 4 diagonal struts
    # plus 4 armored amber marker lamp housings at 45 deg (radius 1.28, top rim)
    for i in range(4):
        a = math.pi * 0.25 + i * math.pi * 0.5
        ca, sa = math.cos(a), math.sin(a)
        m = Matrix.Rotation(a, 4, 'Z')
        p.add(f'strut_lug_{i}', 'body', 'bay_trim',
              moved(_box_vf(0.75, 0.0, -0.125, 0.16, 0.14, 0.085, ch=0.014), m))
        # Armored rim marker lamp housing + glowing amber beacon dome (replaces props.light())
        lx, ly = ca * 1.29, sa * 1.29
        p.add(f'lamp_base_{i}', 'body', 'bay_frame',
              moved(_box_vf(1.28, 0.0, 0.076, 0.14, 0.14, 0.068, ch=0.018), m))
        p.add(f'lamp_bezel_{i}', 'body', 'bay_trim',
              moved(_zrev([(0.0, 0.062), (0.036, 0.056), (0.036, 0.044), (0.0, 0.044)], n=10, closed=True),
                    Matrix.Translation((lx, ly, 0.106))))
        p.add(f'lamp_lens_{i}', 'body', 'bay_glow_amber',
              moved(_zrev([(0.0, 0.046), (0.034, 0.044), (0.056, 0.028), (0.066, 0.001)], n=10),
                    Matrix.Translation((lx, ly, 0.106))))
    return p


# ---------------------------------------------------------------------------
# 7. bay_pedestal: tapered fluted cradle column (unit height 1.0 along +Z)
# ---------------------------------------------------------------------------
def bay_pedestal():
    p = Part('bay_pedestal')
    # Tapered 16-sided forged iron shaft from z=-0.5 (r=0.52) to z=+0.5 (r=0.35)
    prof = [
        (-0.50, 0.55),
        (-0.41, 0.55),
        (-0.37, 0.49),
        (-0.04, 0.43),
        (0.04, 0.43),
        (0.37, 0.36),
        (0.41, 0.41),
        (0.50, 0.41),
    ]
    p.add('shaft', 'body', 'bay_cradle', _zrev(prof, n=16, cap0=True, cap1=True))
    # Heavy bolted top, mid, and bottom collar flanges
    for tag, zc, r_in, r_out, h in (
        ('bot_flange', -0.44, 0.50, 0.59, 0.085),
        ('mid_collar', 0.0, 0.41, 0.48, 0.075),
        ('top_flange', 0.44, 0.35, 0.45, 0.085),
    ):
        p.add(tag, 'body', 'bay_trim',
              _zrev([(zc - h * 0.5, r_in), (zc - h * 0.5, r_out), (zc + h * 0.5, r_out), (zc + h * 0.5, r_in)],
                    n=16, closed=True))
        p.add(f'{tag}_studs', 'body', 'bay_trim', _stud_ring_z(zc, r_out + 0.002, 16, r=0.015, out=True))

    # 8 tapered vertical structural buttress ribs
    for i in range(8):
        a = math.tau * i / 8.0
        ca, sa = math.cos(a), math.sin(a)
        p.add(f'buttress_{i}', 'body', 'bay_frame',
              _beam_vf((ca * 0.51, sa * 0.51, -0.42), (ca * 0.38, sa * 0.38, 0.42), 0.068, 0.072, ch=0.012))

    # 4 vertical armored hydraulic umbilical pipes between buttresses
    for i in range(4):
        a = math.pi * 0.25 + i * math.pi * 0.5
        ca, sa = math.cos(a), math.sin(a)
        p.add(f'pipe_{i}', 'body', 'bay_trim',
              rod((ca * 0.50, sa * 0.50, -0.44), (ca * 0.39, sa * 0.39, 0.44), 0.026, n=8))
    return p


# ---------------------------------------------------------------------------
# 8. bay_strut: hydraulic diagonal cradle brace (len 1.0 along +Y)
# ---------------------------------------------------------------------------
def bay_strut():
    p = Part('bay_strut')
    # Upper/outer heavy octagonal hydraulic barrel (y = -0.44..+0.12)
    p.add('barrel', 'body', 'bay_frame',
          moved(block(-0.44, 0.14, 0.056, 0.056, 0.018), Matrix.Rotation(math.pi * 0.5, 4, 'Z')))
    # Bolted packing gland collar around y = +0.14
    p.add('gland', 'body', 'bay_trim',
          moved(block(0.10, 0.20, 0.068, 0.068, 0.020), Matrix.Rotation(math.pi * 0.5, 4, 'Z')))
    # Lower machined bright-steel piston rod (y = +0.16..+0.46)
    p.add('piston', 'body', 'bay_trim', rod((0.0, 0.14, 0.0), (0.0, 0.46, 0.0), 0.036, n=10))
    # Side stiffening flange ribs along the outer barrel
    for sx in (-1, 1):
        p.add(f'rib_{sx}', 'body', 'bay_dark', _box_vf(sx * 0.058, -0.15, 0.0, 0.020, 0.52, 0.036, ch=0.005))
    # Forked clevis end-knuckles at both ends (y = -0.47 and y = +0.47)
    for ei, yc in enumerate((-0.47, 0.47)):
        p.add(f'knuckle_{ei}', 'body', 'bay_trim', _box_vf(0.0, yc, 0.0, 0.11, 0.072, 0.095, ch=0.015))
    return p


# ---------------------------------------------------------------------------
# 9. bay_control_tower: plated drydock control tower (0.68 x 0.88 x 4.0)
#    Front faces -Y (Godot +Z, camera); inward bay side faces -X (Godot -X).
# ---------------------------------------------------------------------------
def bay_control_tower():
    p = Part('bay_control_tower')
    w, d, h = 0.62, 0.82, 3.96
    hh = h * 0.5

    # Core armored tower spine (recessed slightly so armor plate courses stand proud with real depth)
    p.add('core_shaft', 'body', 'bay_dark', _box_vf(0.0, 0.0, 0.0, w * 0.90, d * 0.90, h * 0.98, ch=0.03))

    # Heavy flared armored base plinth (z = -1.98..-1.35)
    p.add('base_plinth', 'body', 'bay_frame', _box_vf(0.0, 0.0, -1.68, w * 1.14, d * 1.12, 0.62, ch=0.045))
    p.add('base_collar', 'body', 'bay_trim', _box_vf(0.0, 0.0, -1.36, w * 1.18, d * 1.16, 0.09, ch=0.018))
    # 4 vertical structural corner pilasters running the full shaft height
    for sx in (-1, 1):
        for sy in (-1, 1):
            p.add(f'pilaster_{sx}_{sy}', 'body', 'bay_frame',
                  _box_vf(sx * (w * 0.46), sy * (d * 0.46), -0.04, 0.13, 0.14, h * 0.94, ch=0.022))

    # Staggered beveled forged armor plate courses up the front (-Y), back (+Y), and sides (+-X)
    tier_zs = [-1.05, -0.50, 0.05, 0.60, 1.62]
    for ti, zc in enumerate(tier_zs):
        th = 0.46 if ti < 4 else 0.36
        # Front (-Y) and Back (+Y) beveled armor panels
        for sy in (-1, 1):
            p.add(f'panel_y_{ti}_{sy}', 'body', 'bay_plate',
                  _box_vf(0.0, sy * (d * 0.47), zc, w * 0.78, 0.075, th, ch=0.018))
        # Left (-X, bay facing) and Right (+X, outer) beveled armor panels
        for sx in (-1, 1):
            p.add(f'panel_x_{ti}_{sx}', 'body', 'bay_plate',
                  _box_vf(sx * (w * 0.47), 0.0, zc, 0.075, d * 0.78, th, ch=0.018))
        # Horizontal worked-iron band strap between tiers
        p.add(f'band_{ti}', 'body', 'bay_trim',
              _box_vf(0.0, 0.0, zc - th * 0.5 - 0.025, w * 1.04, d * 1.04, 0.048, ch=0.010))

    # Cantilevered armored upper Operations Cab (z = +0.86..+1.44), projecting toward camera (-Y) and ship (-X)
    cab_z = 1.14
    p.add('cab_body', 'body', 'bay_plate', _box_vf(-0.04, -0.05, cab_z, w * 1.18, d * 1.16, 0.56, ch=0.045))
    p.add('cab_brow', 'body', 'bay_frame', _box_vf(-0.05, -0.07, cab_z + 0.30, w * 1.24, d * 1.24, 0.11, ch=0.024))
    p.add('cab_sill', 'body', 'bay_trim', _box_vf(-0.05, -0.06, cab_z - 0.30, w * 1.22, d * 1.20, 0.085, ch=0.016))
    # Angled underside support corbels beneath cantilevered cab
    for sx in (-0.24, 0.16):
        p.add(f'corbel_f_{sx:.2f}', 'body', 'bay_frame',
              _beam_vf((sx, -d * 0.42, cab_z - 0.58), (sx, -d * 0.56, cab_z - 0.28), 0.08, 0.09, ch=0.012))

    # Deep recessed Sunward armored lit observation windows (VS.slit) on Ops Cab front (-Y) and bay side (-X)
    _mount_vs(p, 'cab_win_front', VS.slit(0.52, 0.22, depth=0.07, fr=0.036, panes=3),
              (-0.04, -0.05 - d * 0.58, cab_z), (0, -1, 0), (0, 0, 1))
    _mount_vs(p, 'cab_win_inward', VS.slit(0.56, 0.22, depth=0.07, fr=0.036, panes=3),
              (-0.04 - w * 0.59, -0.05, cab_z), (-1, 0, 0), (0, 0, 1))
    # Secondary lit engineering deck windows mid-shaft (front and bay side)
    for wz in (-0.50, 0.05, 0.60):
        _mount_vs(p, f'eng_win_f_{wz:.2f}', VS.slit(0.36, 0.14, depth=0.055, fr=0.028, panes=2),
                  (0.0, -d * 0.50, wz), (0, -1, 0), (0, 0, 1))
        _mount_vs(p, f'eng_win_in_{wz:.2f}', VS.slit(0.42, 0.14, depth=0.055, fr=0.028, panes=3),
                  (-w * 0.50, 0.0, wz), (-1, 0, 0), (0, 0, 1))

    # Sunward heat-exchanger louver vents on front lower shaft and outer flank
    _mount_vs(p, 'vent_front_lo', VS.vent(0.34, 0.26, slats=4, depth=0.055, fr=0.030),
              (0.0, -d * 0.50, -1.05), (0, -1, 0), (0, 0, 1))
    _mount_vs(p, 'vent_side_mid', VS.vent(0.38, 0.30, slats=5, depth=0.055, fr=0.030),
              (w * 0.50, 0.0, -0.50), (1, 0, 0), (0, 0, 1))
    # Pressure access hatch on base plinth front
    _mount_vs(p, 'base_hatch', VS.hatch(0.28, 0.28), (0.0, -d * 0.56, -1.66), (0, -1, 0), (0, 0, 1), scale=0.88)

    # Vertical armored power conduit trunk running up the outer corner
    p.add('power_trunk', 'body', 'bay_trim', rod((w * 0.52, -d * 0.22, -1.85), (w * 0.52, -d * 0.22, 1.82), 0.032, n=8))
    clamps = [rod((w * 0.52, -d * 0.22, zc - 0.025), (w * 0.52, -d * 0.22, zc + 0.025), 0.045, n=8)
              for zc in (-1.1, -0.3, 0.5, 1.4)]
    p.add('trunk_clamps', 'body', 'bay_dark', VS._join(clamps))

    # Rooftop armored machinery penthouse + beacon mount collar + compact sensor fin
    p.add('roof_cap', 'body', 'bay_frame', _box_vf(0.0, 0.0, hh - 0.08, w * 1.08, d * 1.08, 0.16, ch=0.028))
    p.add('roof_penthouse', 'body', 'bay_plate', _box_vf(0.02, 0.06, hh + 0.06, w * 0.72, d * 0.66, 0.18, ch=0.024))
    p.add('sensor_fin', 'body', 'bay_trim', _box_vf(0.16, 0.18, hh + 0.22, 0.06, 0.24, 0.22, ch=0.012))
    return p


# ---------------------------------------------------------------------------
# 10. bay_service_module: horizontal maintenance gallery (3.42 x 0.58 x 0.52)
#     Front faces -Y (Godot +Z, camera).
# ---------------------------------------------------------------------------
def bay_service_module():
    p = Part('bay_service_module')
    length, depth, height = 3.40, 0.56, 0.58
    # Main beveled armored gallery hull
    p.add('body', 'body', 'bay_plate', _box_vf(0.0, 0.0, 0.02, length, depth, height, ch=0.048))
    # Top and bottom longitudinal wear armor rails
    for sz in (-1, 1):
        p.add(f'rail_{sz}', 'body', 'bay_frame',
              _box_vf(0.0, 0.0, 0.02 + sz * (height * 0.5 + 0.012), length * 0.96, depth * 0.86, 0.044, ch=0.010))
    # 6 transverse heavy structural rib frames dividing the gallery into 5 bays
    for i in range(6):
        x = -length * 0.48 + i * (length * 0.96 / 5.0)
        p.add(f'rib_{i}', 'body', 'bay_frame', _box_vf(x, 0.0, 0.02, 0.095, depth * 1.12, height * 1.10, ch=0.016))
        p.add(f'rib_band_{i}', 'body', 'bay_trim', _box_vf(x, 0.0, 0.02, 0.045, depth * 1.16, height * 1.14, ch=0.008))
    # End bulkhead armored caps with bolted rings
    for sx in (-1, 1):
        p.add(f'endcap_{sx}', 'body', 'bay_frame',
              _box_vf(sx * (length * 0.5 + 0.02), 0.0, 0.02, 0.08, depth * 0.88, height * 0.86, ch=0.020))

    # Front (-Y) lit work-bay windows placed in the upper deck strip (z=+0.12) so they read clearly above the mid-back rail
    bay_w = length * 0.96 / 5.0
    for b in range(5):
        xc = -length * 0.48 + (b + 0.5) * bay_w
        if b in (0, 2, 4):
            _mount_vs(p, f'win_{b}', VS.slit(0.44, 0.16, depth=0.055, fr=0.028, panes=3),
                      (xc, -depth * 0.50, 0.13), (0, -1, 0), (0, 0, 1))
        else:
            _mount_vs(p, f'vent_{b}', VS.vent(0.40, 0.24, slats=4, depth=0.05, fr=0.028),
                      (xc, -depth * 0.50, 0.08), (0, -1, 0), (0, 0, 1))
        # Rear gantry clamp brackets gripping the back gantry rail (+Y side)
        if b in (0, 2, 4):
            p.add(f'clamp_{b}', 'body', 'bay_trim', _box_vf(xc, depth * 0.54, 0.02, 0.14, 0.16, 0.36, ch=0.015))

    # Twin underside pressurized coolant manifold pipes running full length
    for py in (-0.11, 0.11):
        p.add(f'pipe_{py:.2f}', 'body', 'bay_trim',
              rod((-length * 0.46, py, -height * 0.52), (length * 0.46, py, -height * 0.52), 0.032, n=8))
    return p


# ---------------------------------------------------------------------------
# 11. bay_roof_plate: overhead armored baffle canopy (1.06 x 0.96 x 0.14)
# ---------------------------------------------------------------------------
def bay_roof_plate():
    p = Part('bay_roof_plate')
    # Layered beveled armor shield canopy slab
    p.add('slab_main', 'body', 'bay_plate', _box_vf(0.0, 0.0, 0.0, 1.04, 0.94, 0.078, ch=0.022))
    p.add('slab_cap', 'body', 'bay_frame', _box_vf(0.0, 0.0, 0.034, 0.88, 0.78, 0.036, ch=0.012))
    # 3 longitudinal heavy box-beam stiffener ribs across top
    for sx in (-0.36, 0.0, 0.36):
        p.add(f'top_rib_{sx:.2f}', 'body', 'bay_frame', _box_vf(sx, 0.0, 0.062, 0.082, 0.92, 0.048, ch=0.010))
    # 2 transverse underside gantry-mount crossbars + 4 corner clamp claws
    for sy in (-0.34, 0.34):
        p.add(f'under_bar_{sy:.2f}', 'body', 'bay_dark', _box_vf(0.0, sy, -0.056, 0.98, 0.095, 0.052, ch=0.008))
    for sx in (-0.42, 0.42):
        for sy in (-0.36, 0.36):
            p.add(f'claw_{sx:.2f}_{sy:.2f}', 'body', 'bay_trim',
                  _box_vf(sx, sy, -0.072, 0.13, 0.14, 0.072, ch=0.014))
    # Central recessed baffle vent slats on top
    _mount_vs(p, 'roof_vent', VS.vent(0.30, 0.48, slats=6, depth=0.04, fr=0.028),
              (0.0, 0.0, 0.042), (0, 0, 1), (0, 1, 0))
    # Rivet rows along front/back canopy lips
    p.add('rivets_f', 'body', 'bay_trim', _rivet_row((-0.44, -0.42, 0.042), (0.44, -0.42, 0.042), (0, 0, 1), 8, 0.014))
    p.add('rivets_b', 'body', 'bay_trim', _rivet_row((-0.44, 0.42, 0.042), (0.44, 0.42, 0.042), (0, 0, 1), 8, 0.014))
    return p


# ---------------------------------------------------------------------------
# 12. bay_crane_trolley: overhead bridge crane winch carriage (0.50 x 1.36 x 0.32)
# ---------------------------------------------------------------------------
def bay_crane_trolley():
    p = Part('bay_crane_trolley')
    # Underslung dark-iron bogie chassis frame
    p.add('chassis', 'body', 'bay_frame', _box_vf(0.0, 0.0, -0.02, 0.44, 1.32, 0.12, ch=0.018))
    # Armored foundry-bronze/ochre main winch housing & lower side skirts (clearly visible from bay camera)
    p.add('cowl_main', 'body', 'bay_crane', _box_vf(0.0, 0.0, 0.03, 0.48, 1.12, 0.26, ch=0.038))
    p.add('cowl_top', 'body', 'bay_crane', _box_vf(0.0, 0.0, 0.16, 0.36, 0.88, 0.075, ch=0.018))
    p.add('cowl_front_nose', 'body', 'bay_crane', _box_vf(0.0, -0.60, 0.0, 0.44, 0.16, 0.20, ch=0.028))
    # Twin side rail-guide bogie cheek plates + 4 flanged steel rail wheels riding the overhead girder
    for sy in (-0.52, 0.52):
        p.add(f'bumper_{sy:.2f}', 'body', 'bay_trim', _box_vf(0.0, sy * 1.24, -0.02, 0.42, 0.08, 0.12, ch=0.014))
        for sx in (-1, 1):
            p.add(f'bogie_{sx}_{sy:.2f}', 'body', 'bay_dark', _box_vf(sx * 0.25, sy, 0.08, 0.055, 0.24, 0.18, ch=0.010))
            # Flanged rail wheel cylinder along X
            wheel = revolve([(-0.028, 0.072), (0.028, 0.072)], n=14, cap0=True, cap1=True)
            p.add(f'wheel_{sx}_{sy:.2f}', 'body', 'bay_trim',
                  moved(wheel, Matrix.Translation((sx * 0.20, sy, 0.12))))
    # Exposed grooved steel cable winch drum underneath + twin side drive motor canisters
    p.add('winch_drum', 'body', 'bay_trim',
          moved(revolve([(-0.14, 0.088), (-0.12, 0.115), (-0.10, 0.088), (0.10, 0.088), (0.12, 0.115), (0.14, 0.088)],
                        n=16, cap0=True, cap1=True),
                Matrix.Translation((0.0, 0.0, -0.11))))
    for sx in (-1, 1):
        p.add(f'motor_{sx}', 'body', 'bay_frame',
              moved(revolve([(-0.08, 0.068), (0.08, 0.068)], n=12, cap0=True, cap1=True),
                    Matrix.Translation((sx * 0.27, 0.0, 0.04))))
        # Cooling louvers along both sides of the winch cowl
        _mount_vs(p, f'cowl_vent_{sx}', VS.vent(0.32, 0.12, slats=3, depth=0.032, fr=0.020),
                  (sx * 0.24, 0.28, 0.04), (sx, 0, 0), (0, 0, 1))
    # Front amber work-indicator lamp on the front bumper (-Y faces camera)
    p.add('work_lamp_bezel', 'body', 'bay_trim', _box_vf(0.0, -0.68, 0.01, 0.11, 0.045, 0.085, ch=0.012))
    p.add('work_lamp_lens', 'body', 'bay_glow_amber', _box_vf(0.0, -0.70, 0.01, 0.072, 0.025, 0.052, ch=0.008))
    return p


# ---------------------------------------------------------------------------
# 13. bay_hoist_cable: twin braided hoist cables + spreader block (len 1.0 along +Z)
# ---------------------------------------------------------------------------
def bay_hoist_cable():
    p = Part('bay_hoist_cable')
    for sx in (-0.032, 0.032):
        p.add(f'cable_{sx:.3f}', 'body', 'bay_trim', rod((sx, 0.0, -0.5), (sx, 0.0, 0.5), 0.015, n=8))
    # Intermediate equalizer clamp blocks along the twin hoist lines
    for zc in (-0.25, 0.0, 0.25):
        p.add(f'spreader_{zc:.2f}', 'body', 'bay_frame', _box_vf(0.0, 0.0, zc, 0.105, 0.046, 0.042, ch=0.008))
    return p


# ---------------------------------------------------------------------------
# 14. bay_crane_hook: armored sheave pulley + docking grapple block (0.34 x 0.34 x 0.26)
# ---------------------------------------------------------------------------
def bay_crane_hook():
    p = Part('bay_crane_hook')
    # Armored foundry-bronze cheek plates + dark iron core block
    p.add('core', 'body', 'bay_frame', _box_vf(0.0, 0.0, 0.03, 0.26, 0.28, 0.16, ch=0.026))
    for sx in (-1, 1):
        p.add(f'cheek_{sx}', 'body', 'bay_crane', _box_vf(sx * 0.145, 0.0, 0.03, 0.052, 0.32, 0.18, ch=0.014))
    # Twin grooved pulley sheaves on top + heavy cross axle pin
    for sx in (-0.05, 0.05):
        sheave = revolve([(-0.022, 0.072), (0.022, 0.072)], n=14, cap0=True, cap1=True)
        p.add(f'sheave_{sx:.2f}', 'body', 'bay_trim', moved(sheave, Matrix.Translation((sx, 0.0, 0.08))))
    p.add('axle', 'body', 'bay_trim', rod((-0.185, 0.0, 0.03), (0.185, 0.0, 0.03), 0.028, n=10))
    # Heavy octagonal swivel collar + 4 forged inward-curved docking grapple talons underneath
    p.add('swivel', 'body', 'bay_trim', _zrev([(-0.09, 0.11), (-0.04, 0.11), (-0.04, 0.08)], n=8, cap0=True))
    for i in range(4):
        a = math.pi * 0.25 + i * math.pi * 0.5
        ca, sa = math.cos(a), math.sin(a)
        top_pt = (ca * 0.09, sa * 0.09, -0.075)
        knee_pt = (ca * 0.14, sa * 0.14, -0.145)
        tip_pt = (ca * 0.06, sa * 0.06, -0.195)
        p.add(f'talon_u_{i}', 'body', 'bay_trim', _beam_vf(top_pt, knee_pt, 0.042, 0.038, ch=0.008))
        p.add(f'talon_l_{i}', 'body', 'bay_trim', _beam_vf(knee_pt, tip_pt, 0.036, 0.032, ch=0.006))
    return p


# ---------------------------------------------------------------------------
# 15 & 16. bay_beacon_amber / bay_beacon_red: caged forged running light fixtures
# ---------------------------------------------------------------------------
def _make_beacon(name, glow_mat, tall=False):
    p = Part(name)
    stanchion_h = 0.16 if tall else 0.09
    # Forged octagonal mounting pedestal base
    p.add('base', 'body', 'bay_frame',
          _zrev([(-stanchion_h, 0.125), (-stanchion_h + 0.045, 0.115), (0.0, 0.092)], n=8, cap0=True))
    p.add('collar', 'body', 'bay_trim',
          _zrev([(-0.01, 0.105), (0.028, 0.100), (0.028, 0.078), (-0.01, 0.078)], n=12, closed=True))
    # Bright emissive domed glass beacon lens (sized to read cleanly at 1044x771)
    p.add('lens', 'body', glow_mat,
          _zrev([(0.014, 0.080), (0.078, 0.078), (0.128, 0.052), (0.148, 0.001)], n=14))
    # Protective 4-rib iron cage guard + top cap ring (real depth around the glowing dome)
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
# 17. bay_floodlight: swiveled armored work floodlight aimed along +Y (Godot -Z)
# ---------------------------------------------------------------------------
def bay_floodlight():
    p = Part('bay_floodlight')
    # Mounting yoke bracket behind the lamp
    p.add('yoke_base', 'body', 'bay_frame', _box_vf(0.0, -0.15, 0.08, 0.18, 0.10, 0.10, ch=0.015))
    for sx in (-1, 1):
        p.add(f'yoke_arm_{sx}', 'body', 'bay_trim', _box_vf(sx * 0.145, -0.06, 0.03, 0.032, 0.22, 0.06, ch=0.006))
    # Armored lamp body + rear cooling heat-sink fins
    p.add('housing', 'body', 'bay_frame', _box_vf(0.0, -0.02, 0.0, 0.26, 0.20, 0.18, ch=0.028))
    for fz in (-0.055, 0.0, 0.055):
        p.add(f'fin_{fz:.3f}', 'body', 'bay_dark', _box_vf(0.0, -0.13, fz, 0.22, 0.045, 0.018, ch=0.003))
    # Flared armored glare shroud hood framing the forward (+Y) emitter face
    for (ox, oz, sx, sz) in (
        (0.0, 0.092, 0.28, 0.026),
        (0.0, -0.092, 0.28, 0.026),
        (-0.132, 0.0, 0.026, 0.18),
        (0.132, 0.0, 0.026, 0.18),
    ):
        p.add(f'shroud_{ox:.2f}_{oz:.2f}', 'body', 'bay_trim', _box_vf(ox, 0.11, oz, sx, 0.09, sz, ch=0.005))
    # Recessed bright warm-white work floodlight reflector lens
    p.add('lens', 'body', 'bay_glow_work', _box_vf(0.0, 0.082, 0.0, 0.21, 0.028, 0.13, ch=0.008))
    return p


BUILDERS = {
    'bay_truss_unit': bay_truss_unit,
    'bay_truss_joint': bay_truss_joint,
    'bay_keel_rail': bay_keel_rail,
    'bay_walkway_panel': bay_walkway_panel,
    'bay_deck_pad': bay_deck_pad,
    'bay_turntable': bay_turntable,
    'bay_pedestal': bay_pedestal,
    'bay_strut': bay_strut,
    'bay_control_tower': bay_control_tower,
    'bay_service_module': bay_service_module,
    'bay_roof_plate': bay_roof_plate,
    'bay_crane_trolley': bay_crane_trolley,
    'bay_hoist_cable': bay_hoist_cable,
    'bay_crane_hook': bay_crane_hook,
    'bay_beacon_amber': bay_beacon_amber,
    'bay_beacon_red': bay_beacon_red,
    'bay_floodlight': bay_floodlight,
}
