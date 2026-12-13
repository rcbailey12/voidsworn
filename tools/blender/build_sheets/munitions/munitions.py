# Issue 1379 run 2 (R362, docs/playbooks/ships.md section 9): torpedoes and rockets are built from the faction part kits and take
# the hull finish. This file builds every munition body from the kits' own parts (tools/blender/kits/<faction>/parts.py), with the
# kits' material rows, at game size: the code casing it replaces (godot/fx/fx_weapons.gd _casing) is 2.3 long (x -1.15 to 1.15),
# radius 0.29, +X the nose, +Y left, +Z up. The game scales it like the old casing (k x unit, rockets x 0.55).
# Bodies built here: Sunward torp (voidsworn_torp), Hullbreaker rockets (corsair_rockets), Chorus close-in bone bolt
# (chorus_bolt), and Ryan's three picked torpedo bodies (issue 1943 run 2, built for #1988 destroyer torpedoes):
# Meridian Directorate HT-C module stack (hegemony_torp), Chorus CT-A seed pod (chorus_torp), and Eclipse ET-A shade dart
# (deathless_torp). godot/fx/fx_weapons.gd _kit_body loads <faction>_<look>.glb automatically.
# The Glasswright star torpedo is a glowing effect and stays one (ships.md section 9).
# Run: blender --background --python tools/blender/build_sheets/munitions/munitions.py -- [out dir] [export|flat|review] [--only a,b] [--cpu]
# With no arguments it writes the picked bodies to godot/fx/munition_bodies/<faction>_<look>.glb, which the game loads.
import importlib.util
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.normpath(os.path.join(HERE, '..', '..', '..', '..'))
KITS = os.path.join(REPO, 'tools', 'blender', 'kits')
sys.path.insert(0, os.path.join(KITS, 'shared'))
import bpy  # noqa: E402,F401  (the bpy wheel provides mathutils)
import bmesh  # noqa: E402
from mathutils import Vector, Matrix  # noqa: E402
from geom import Part, revolve, prism, octa, block, moved, ring_band, rod  # noqa: E402

L = 2.3          # the old casing's length
X0, X1 = -1.15, 1.15


def kit(name, fn='parts.py'):
    sp = importlib.util.spec_from_file_location('mun_%s_%s' % (name, fn[:-3]), os.path.join(KITS, name, fn))
    m = importlib.util.module_from_spec(sp); sp.loader.exec_module(m)
    return m


VS = kit('voidsworn')
HB = kit('hullbreakers')
HBC = kit('hullbreakers', 'craft.py')
CH = kit('chorus')
HG = kit('hegemony')
EC = kit('eclipse')

# the sheet kit's shared rows (tools/blender/build_sheets/kit.py MATS) the munitions use, plus each kit's own rows
BASE_MATS = {
    'soot': ((0.055, 0.050, 0.048), 0), 'rust': ((0.22, 0.09, 0.055), 0), 'iron': ((0.10, 0.10, 0.105), 0),
    'steel': ((0.20, 0.20, 0.21), 0), 'dark': ((0.012, 0.011, 0.011), 0), 'glow': ((1.0, 0.25, 0.08), 8),
    'ember': ((0.9, 0.22, 0.06), 1.6), 'warhead': ((0.42, 0.12, 0.06), 0), 'brass': ((0.42, 0.30, 0.12), 0),
    'blood': ((0.33, 0.05, 0.05), 0),
    # Eclipse (deathless) rows: satin violet-obsidian plates and cold violet corona accents (R372, never orange or green)
    'shade': ((0.018, 0.012, 0.026), 0), 'shade2': ((0.032, 0.020, 0.050), 0),
    'mauve': ((0.115, 0.060, 0.135), 0), 'violet': ((0.070, 0.034, 0.105), 0),
    'lilac': ((0.150, 0.115, 0.165), 0), 'gunv': ((0.045, 0.038, 0.055), 0),
    'sglass': ((0.013, 0.008, 0.024), 0), 'esmoke': ((0.010, 0.006, 0.018), 0),
    'corona': ((0.60, 0.30, 1.0), 1.05), 'ecore': ((0.62, 0.34, 1.0), 1.35), 'lens': ((0.60, 0.30, 1.0), 1.25),
}
MATS = dict(BASE_MATS)
MATS.update(VS.MATS)
MATS.update(HG.MATS)
MATS['oath'] = ((0.62, 0.65, 0.68), 0)   # the frost-white oath band as paint (Sunward markings), not a light
METAL = ('steel', 'iron', 'brass', 'sworn', 'sbronze', 'sun_bronze', 'sun_gold', 'hmetal', 'htrim', 'hinlay', 'gunv')
# the Chorus rows (tools/blender/build_sheets/kit.py MATS); strictly non-metal everywhere (metal = 0.0)
CHORUS_MATS = {
    'scar': ((0.17, 0.125, 0.07), 0), 'chitin': ((0.25, 0.15, 0.045), 0), 'bone': ((0.55, 0.45, 0.27), 0),
    'tissue': ((0.13, 0.075, 0.035), 0), 'pore': ((0.012, 0.010, 0.005), 0), 'pit': ((0.010, 0.007, 0.004), 0),
    'veilroot': ((0.34, 0.29, 0.042), 0.52), 'carapace': ((0.17, 0.122, 0.074), 0), 'flesh': ((0.068, 0.056, 0.029), 0),
    'flesh2': ((0.042, 0.035, 0.019), 0), 'hide': ((0.092, 0.080, 0.045), 0), 'vein': ((0.045, 0.012, 0.008), 0),
    'amber': ((0.14, 0.075, 0.02), 0), 'carapace_joint': ((0.036, 0.010, 0.007), 0), 'membrane': ((0.044, 0.021, 0.010), 0),
    'maw': ((0.022, 0.014, 0.008), 0), 'bile': ((0.34, 0.29, 0.042), 0.56), 'bilewet': ((0.34, 0.29, 0.042), 0.46),
}
MATS.update(CHORUS_MATS)


def _move(p, M):
    for c in p.comps:
        c['verts'] = [M @ v for v in c['verts']]
    return p


def _on_surface(p, tag, part, x, a, rad, mats=None):
    """place a kit part built local +Z out (vent, slit, lamp, hatch) on the body's surface at station x, angle a round the X
    axis (0 = +Y, pi/2 = +Z), radius rad"""
    nv = Vector((0, math.cos(a), math.sin(a)))
    M = Matrix.Translation(Vector((x, 0, 0)) + nv * rad) @ Matrix(((1, 0, 0), (0, -nv.z, nv.y), (0, nv.y, nv.z))).to_4x4()
    for c in part.comps:
        p.add('%s_%s' % (tag, c['name']), 'body', (mats or {}).get(c['mat'], c['mat']), ([M @ Vector(q) for q in c['verts']], c['faces']))


def _scaled(part, k):
    for c in part.comps:
        c['verts'] = [Vector(q) * k for q in c['verts']]
    return part


def _radial_M(x, a, rad, pitch=0.0):
    """right-handed placement (det = +1) at station x, angle a round X (0 = +Y, pi/2 = +Z), optional local Y pitch"""
    nv = Vector((0.0, math.cos(a), math.sin(a)))
    M = Matrix.Translation(Vector((x, 0.0, 0.0)) + nv * rad) @ Matrix(((1.0, 0.0, 0.0), (0.0, nv.z, nv.y), (0.0, -nv.y, nv.z))).to_4x4()
    if pitch:
        M = M @ Matrix.Rotation(pitch, 4, 'Y')
    return M


def _closed_frame_z(z0, z1, outer_xy, inner_xy):
    """watertight hollow rectangular/chamfered nozzle lip from z0 to z1 between outer and inner (x, y) loops"""
    m = len(outer_xy)
    loops = [(z0, outer_xy), (z1, outer_xy), (z1, inner_xy), (z0, inner_xy)]
    V = [(x, y, z) for z, lp in loops for (x, y) in lp]
    F = []
    for r in range(4):
        r2 = (r + 1) % 4
        o0, o1 = r * m, r2 * m
        for i in range(m):
            j = (i + 1) % m
            F.append((o0 + i, o0 + j, o1 + j, o1 + i))
    return V, F


def _rect_xy(hx, hy, ch=0.0):
    """8-point chamfered rectangle in (x, y) for _closed_frame_z"""
    ch = min(ch, hx * 0.9, hy * 0.9)
    return [(hx, hy - ch), (hx - ch, hy), (-hx + ch, hy), (-hx, hy - ch),
            (-hx, -hy + ch), (-hx + ch, -hy), (hx - ch, -hy), (hx, -hy + ch)]


def _round_vernier_nozzle(r_base, r_outer, r_bore, h_lip, depth_bore, seg=12):
    """watertight rolled-lip round RCS attitude vernier bell + recessed dark throat plug, local +Z out"""
    r_throat = max(r_bore * 1.12, min(r_base, r_outer) * 0.88)
    prof = [
        (0.0, r_base),
        (h_lip * 0.65, r_throat),
        (h_lip, r_outer),
        (h_lip, r_bore),
        (depth_bore, r_bore * 0.72),
        (depth_bore, r_bore * 0.52),
        (0.0, r_bore * 0.52),
    ]
    bell = revolve(prof, seg, closed=True, axis='Z')
    bore = revolve([(0.0, r_bore * 0.78), (depth_bore + 0.0015, r_bore * 0.78)], seg, cap0=True, cap1=True, axis='Z')
    return bell, bore


def _rivet_stud(c, nrm, r):
    """watertight forged dome stud at c on face normal nrm"""
    c = Vector(c); n = Vector(nrm).normalized()
    u = n.orthogonal().normalized() * r; w = n.cross(u).normalized() * r
    V = [c - u, c - w, c + u, c + w, c + n * r * 0.85]
    return [tuple(v) for v in V], [(0, 1, 4), (1, 2, 4), (2, 3, 4), (3, 0, 4), (3, 2, 1, 0)]


def _octagon_studs(x, corner_radius, count, r, phase=0.0):
    """Seat each VT-A stud on the flat it crosses, including the 12-stud collar."""
    half_face = math.pi / 8
    apothem = corner_radius * math.cos(half_face)
    st = []
    for i in range(count):
        a = 2.0 * math.pi * (i + 0.5) / count + phase
        # VT-A corners start at pi/8, so face normals are multiples of pi/4.
        offset = math.remainder(a, 2 * half_face)
        rad = apothem / math.cos(offset) - 0.002
        st.append(_rivet_stud((x, rad * math.cos(a), rad * math.sin(a)), (0.0, math.cos(a), math.sin(a)), r))
    return VS._join(st)


def _close_stud_mesh(vf):
    """close open 4-vert bases on VS._stud pyramids (5 verts, 4 tri faces per stud)"""
    V, F = vf
    n_studs = len(V) // 5
    if len(V) % 5 == 0 and len(F) == n_studs * 4:
        F = list(F) + [(5 * i + 3, 5 * i + 2, 5 * i + 1, 5 * i) for i in range(n_studs)]
    return V, F


def _vs_vent_closed(w, h, slats=5, depth=0.02, fr=0.018):
    """watertight Sunward heat louvre (local +Z out, X along h, Y along w; zero shared-corner non-manifold edges)"""
    p = Part('vent')
    ins = min(0.005, fr * 0.35)
    zb0, zb1 = -0.03, min(0.01, depth * 0.1)
    p.add('back', 'mount', 'ember',
          block(-h / 2.0 + ins, h / 2.0 - ins, w / 2.0 - ins, (zb1 - zb0) * 0.5, 0.0, zo=(zb0 + zb1) * 0.5))
    p.add('frame', 'mount', 'siron2',
          _closed_frame_z(-0.02, depth, _rect_xy(h / 2.0, w / 2.0, 0.0), _rect_xy(h / 2.0 - fr, w / 2.0 - fr, 0.0)))
    yw = w / 2.0 - fr + 0.001  # overlap both rails, even on the raised top vent
    for i in range(slats):
        z = -h / 2.0 + fr + (h - 2.0 * fr) * (i + 0.5) / slats
        dz = (h - 2.0 * fr) / slats * 0.3
        st_ = min(0.016, fr * 0.32)
        vf = prism([
            (depth * 0.2, [(yw, z - st_), (-yw, z - st_), (-yw, z + st_), (yw, z + st_)]),
            (depth * 0.8, [(yw, z + dz - st_), (-yw, z + dz - st_), (-yw, z + dz + st_), (yw, z + dz + st_)]),
        ])
        V, F = vf
        p.add('slat%d' % i, 'body', 'siron', ([(-v[2], v[1], v[0]) for v in V], F))
    return p


def _vs_lamp_closed(r=0.05):
    """watertight Sunward frost running point (closes open washer bezel and dome lens of VS.lamp)"""
    p = VS.lamp(r)
    for c in p.comps:
        if c['name'] == 'bezel':
            V, F = revolve([(r * 0.48, r * 0.80), (r * 0.66, r * 0.80), (r * 0.66, r * 0.58), (r * 0.48, r * 0.58)],
                           10, closed=True, axis='Z')
            c['verts'], c['faces'] = [Vector(v) for v in V], F
        elif c['name'] == 'lens':
            V, F = revolve([(r * 0.48, r * 0.56), (r * 0.78, r * 0.55), (r * 0.92, r * 0.37), (r * 1.0, r * 0.08)],
                           10, cap0=True, cap1=True, axis='Z')
            c['verts'], c['faces'] = [Vector(v) for v in V], F
    return p


def _vs_slit_closed(w, h, depth=0.012, fr=0.008):
    """watertight Sunward vision slit (seamless closed frames, non-touching reveal jambs, closed bolt studs)"""
    p = VS.slit(w, h, depth=depth, fr=fr)
    li = fr * 0.4
    rv = min(fr * 0.22, h * 0.12)
    ov = min(0.004, li * 0.4)
    eps = 0.0003
    kept = []
    for c in p.comps:
        if c['name'] in ('frame', 'framelip', 'reveal'):
            continue
        if c['name'] == 'bolts':
            V, F = _close_stud_mesh(([tuple(v) for v in c['verts']], c['faces']))
            c['verts'], c['faces'] = [Vector(v) for v in V], F
        kept.append(c)
    p.comps = kept
    p.add('frame', 'mount', 'siron2',
          _closed_frame_z(-0.02, depth * 0.82, _rect_xy(h / 2.0 + fr, w / 2.0 + fr, 0.0), _rect_xy(h / 2.0, w / 2.0, 0.0)))
    p.add('framelip', 'body', 'siron2',
          _closed_frame_z(depth * 0.50, depth, _rect_xy(h / 2.0 + li, w / 2.0 + li, 0.0), _rect_xy(h / 2.0, w / 2.0, 0.0)))
    z0, z1 = depth * 0.45, depth * 0.92
    zh, zo = (z1 - z0) * 0.5, (z0 + z1) * 0.5
    p.add('reveal_top', 'body', 'dark', block(h / 2.0 - rv, h / 2.0 + ov, w / 2.0 - rv - eps, zh, 0.0, zo=zo))
    for sy in (1.0, -1.0):
        p.add('reveal_side%d' % (sy > 0), 'body', 'dark',
              block(-h / 2.0 - ov, h / 2.0 + ov, (rv + ov) * 0.5, zh, 0.0, yo=sy * (w / 2.0 + (ov - rv) * 0.5), zo=zo))
    return p


def _sunward_drive(r_exit, body_len, bell_len=None, cowl_r=None, throat=0.55, recess=0.35):
    """watertight Sunward craft_drive matching VS.craft_drive (closed sleeves, capped throat/plug/back, closed studs)"""
    p = Part('engine')
    r = r_exit
    bl = bell_len or r * 1.05
    t = r * 0.12
    rt = r * throat
    k = 6
    outer = [(bl - bl * i / k, rt + (r - rt) * (i / k) ** 1.5) for i in range(k + 1)]
    lip = [(-t * 0.5, r + t * 1.1), (-t * 0.5, r - t * 0.5)]
    inner = [(x, max(rt * 0.8, rr - t * 1.3)) for (x, rr) in reversed(outer)]
    seg = 20
    ph_s = math.pi / seg
    p.add('bell', 'body', 'siron', revolve(outer + lip + inner[1:], seg, closed=True, phase=ph_s))
    ro = lambda x: rt + (r - rt) * (1.0 - min(max(x, 0.0), bl) / bl) ** 1.5
    ri = lambda x: max(rt * 0.8, ro(x) - t * 1.3)
    xd, xe = bl * 0.25, bl * 0.875
    # thick-walled closed scorched lip sleeve + ember inner lining tucked cleanly inside the bell wall (0.002 axial seam gap prevents cross-mesh coincident rings)
    lip_x0, lip_x1 = -t * 0.06, xd - t * 0.06 - 0.001
    lip_in = [(lip_x0, ri(0.0) - t * 0.05), (lip_x1, ri(xd - 0.001) - t * 0.05)]
    lip_out = [(x, rr + t * 0.14) for (x, rr) in reversed(lip_in)]
    p.add('liplining', 'body', 'siron2', revolve(lip_in + lip_out, seg, closed=True, phase=ph_s))
    lin_x0 = xd + 0.001
    lin_in = [(lin_x0 + (xe - lin_x0) * i / 4.0 - t * 0.06, ri(lin_x0 + (xe - lin_x0) * i / 4.0) - t * 0.05) for i in range(5)]
    lin_out = [(x, rr + t * 0.14) for (x, rr) in reversed(lin_in)]
    p.add('lining', 'body', 'ember', revolve(lin_in + lin_out, seg, closed=True, phase=ph_s))
    w = t * 0.32
    xr_rib = bl * 0.5
    a_r, b_r = ri(xr_rib - w), ri(xr_rib + w)
    p.add('liningrib0', 'body', 'siron2', revolve([
        (xr_rib - w, a_r - t * 0.04), (xr_rib - w, a_r - t * 0.42),
        (xr_rib + w, b_r - t * 0.42), (xr_rib + w, b_r - t * 0.04),
    ], seg, closed=True, phase=ph_s))
    p.add('throatcollar', 'body', 'siron2', revolve([
        (bl * 0.84, rt * 0.80), (bl * 0.84, rt * 0.70), (bl * 0.91, rt * 0.68), (bl * 0.91, rt * 0.80),
    ], seg, closed=True, phase=ph_s))
    p.add('throat', 'body', 'glow', revolve([(bl * 0.91, rt * 0.82), (bl * 0.98, rt * 0.76)], seg, cap0=True, cap1=True, phase=ph_s))
    prof = [(bl * 0.93, rt * 0.62), (bl * 0.60, rt * 0.50), (bl * 0.30, rt * 0.20), (bl * 0.20, rt * 0.05)]
    p.add('plug', 'body', 'glow', revolve(prof, seg, cap0=True, cap1=True, phase=ph_s))
    def pr(x):
        for (xa, ra), (xb, rb) in zip(prof, prof[1:]):
            if xb <= x <= xa:
                return rb + (ra - rb) * (x - xb) / (xa - xb)
        return rt * 0.05
    xp = bl * 0.6; hw_p = t * 0.22; rr_p = pr(xp)
    p.add('plugband0', 'body', 'ember', revolve([
        (xp - hw_p, pr(xp - hw_p) - t * 0.02), (xp, rr_p + t * 0.16), (xp + hw_p, pr(xp + hw_p) - t * 0.02),
    ], seg, closed=True, phase=ph_s))
    xr = bl * 0.45; rr_ = ro(xr)
    p.add('bellring0', 'body', 'sworn', revolve([
        (xr + t * 0.6, rr_ - t * 0.1), (xr + t * 0.6, rr_ + t * 0.7),
        (xr - t * 0.6, rr_ + t * 0.7), (xr - t * 0.6, rr_ - t * 0.1),
    ], seg, closed=True, phase=ph_s))
    cr = cowl_r or r * 1.5
    rb = r + t * 1.6
    xa = -r * recess
    ph = math.pi / 8.0
    p.add('housing', 'mount', 'siron2', revolve([(xa, rb), (xa, cr), (body_len, cr), (body_len, rb)], 8, closed=True, phase=ph))
    p.add('housingback', 'mount', 'dark', revolve([(bl * 1.02, rb), (bl * 1.08, rb)], 8, cap0=True, cap1=True, phase=ph))
    p.add('band', 'mount', 'sworn', revolve([
        (xa + r * 0.08, cr * 0.98), (xa + r * 0.08, cr * 1.07), (xa + r * 0.30, cr * 1.07), (xa + r * 0.30, cr * 0.98),
    ], 8, closed=True, phase=ph))
    p.add('collar', 'mount', 'siron', revolve([
        (body_len * 0.50, cr * 0.98), (body_len * 0.50, cr * 1.10), (body_len * 0.70, cr * 1.10), (body_len * 0.70, cr * 0.98),
    ], 8, closed=True, phase=ph))
    st = [_rivet_stud((xa + 0.001, (rb + cr) * 0.5 * math.cos(2.0 * math.pi * (i + 0.5) / 8.0 + ph),
                       (rb + cr) * 0.5 * math.sin(2.0 * math.pi * (i + 0.5) / 8.0 + ph)), (-1.0, 0.0, 0.0), r * 0.06)
          for i in range(8)]
    p.add('facestud', 'mount', 'sworn', VS._join(st))
    return p


def _hb_vent_closed(w, h, slats=3, depth=0.05):
    """watertight Hullbreaker louvre panel (local +Z out, zero shared-corner non-manifold edges)"""
    p = Part('vent')
    fr = 0.06
    p.add('back', 'mount', 'dark', block(-h / 2.0 + 0.002, h / 2.0 - 0.002, w / 2.0 - 0.002, 0.02, 0.0, zo=-0.01))
    p.add('frame', 'mount', 'iron',
          _closed_frame_z(-0.02, depth, _rect_xy(h / 2.0, w / 2.0, 0.0), _rect_xy(h / 2.0 - fr, w / 2.0 - fr, 0.0)))
    yw = w / 2.0 - fr - 0.002
    for i in range(slats):
        z = -h / 2.0 + fr + (h - 2.0 * fr) * (i + 0.5) / slats
        dz = (h - 2.0 * fr) / slats * 0.35
        V, F = prism([
            (depth * 0.2, [(yw, z - 0.02), (-yw, z - 0.02), (-yw, z + 0.02), (yw, z + 0.02)]),
            (depth * 0.8, [(yw, z + dz - 0.02), (-yw, z + dz - 0.02), (-yw, z + dz + 0.02), (yw, z + dz + 0.02)]),
        ])
        p.add('slat%d' % i, 'body', 'steel', ([(-v[2], v[1], v[0]) for v in V], F))
    return p


def _corsair_drive(r, body_len, bell_len=None, seed=0):
    """watertight Hullbreaker craft_drive matching HBC.craft_drive (closed lining sleeve, capped throat/cone/housing)"""
    p = Part('engine')
    bl = bell_len or r * 1.15
    t = r * 0.11
    rt = r * 0.55
    k = 6
    outer = [(bl - bl * i / k, rt + (r - rt) * (i / k) ** 1.5) for i in range(k + 1)]
    lip = [(-t * 0.5, r + t * 1.0), (-t * 0.5, r - t * 0.5)]
    inner = [(x, max(rt * 0.8, rr - t * 1.3)) for (x, rr) in reversed(outer)]
    seg = 18
    ph_s = math.pi / seg
    p.add('bell', 'body', 'steel', revolve(outer + lip + inner[1:], seg, closed=True, phase=ph_s))
    lin_in = [(x - r * 0.01, max(rt * 0.78, rr - t * 1.35)) for (x, rr) in outer[::-1][:-1]]
    lin_out = [(x, rr + t * 0.18) for (x, rr) in reversed(lin_in)]
    p.add('lining', 'body', 'ember', revolve(lin_in + lin_out, seg, closed=True, phase=ph_s))
    p.add('throat_glow', 'body', 'glow', revolve([(bl * 0.91, rt * 0.80), (bl * 0.97, rt * 0.72)], seg, cap0=True, cap1=True, phase=ph_s))
    # Overlap the luminous disc so both copies of the mesh stay attached.
    p.add('cone', 'body', 'glow', revolve([(bl * 0.94, rt * 0.60), (bl * 0.55, rt * 0.40), (bl * 0.22, rt * 0.05)], seg, cap0=True, cap1=True, phase=ph_s))
    xr = bl * 0.5; rr_ = rt + (r - rt) * (1.0 - xr / bl) ** 1.5
    p.add('cool0', 'body', 'iron', revolve([
        (xr + t * 0.7, rr_ - t * 0.1), (xr + t * 0.7, rr_ + t * 0.8),
        (xr - t * 0.7, rr_ + t * 0.8), (xr - t * 0.7, rr_ - t * 0.1),
    ], seg, closed=True, phase=ph_s))
    br = r * 0.82
    p.add('housing', 'mount', 'soot', revolve([
        (bl - t, rt + t), (bl + r * 0.25, br), (bl + body_len, br), (bl + body_len, br * 0.25),
    ], 10, cap0=True, cap1=True, phase=math.pi / 10.0))
    p.add('collar', 'mount', 'iron', revolve([
        (bl + r * 0.30, br * 0.98), (bl + r * 0.30, br * 1.12), (bl + r * 0.55, br * 1.12), (bl + r * 0.55, br * 0.98),
    ], 10, closed=True, phase=math.pi / 10.0))
    p.add('band', 'mount', 'iron', revolve([
        (bl + body_len * 0.70, br * 0.98), (bl + body_len * 0.70, br * 1.08),
        (bl + body_len * 0.82, br * 1.08), (bl + body_len * 0.82, br * 0.98),
    ], 10, closed=True, phase=math.pi / 10.0))
    for i in range(3):
        a = 2.0 * math.pi * (i + 0.25 + 0.1 * seed) / 3.0
        c, s = math.cos(a), math.sin(a)
        a0 = Vector((bl + r * 0.35, br * 0.95 * c, br * 0.95 * s))
        a1 = Vector((bl * 0.55, (rr_ + t) * c, (rr_ + t) * s))
        d_ = a1 - a0; L_s = d_.length
        M = Matrix.Translation(a0) @ d_.to_track_quat('X', 'Z').to_matrix().to_4x4()
        p.add('strut%d' % i, 'mount', 'steel', moved(revolve([(0.0, r * 0.06), (L_s, r * 0.06)], 6, cap0=True, cap1=True), M))
    return p


def _fin(x0, x1, a, r0, h, t, sweep=0.6):
    """a flat stabiliser blade standing out of the body at angle a: root x0..x1 at radius r0, height h, the tip swept back"""
    nv = Vector((0, math.cos(a), math.sin(a))); tv = Vector((0, -math.sin(a), math.cos(a)))
    L = x1 - x0
    q = [Vector((x0, 0, 0)) + nv * r0, Vector((x1, 0, 0)) + nv * r0, Vector((x1 - L * sweep, 0, 0)) + nv * (r0 + h), Vector((x0 - L * 0.15, 0, 0)) + nv * (r0 + h * 0.9)]
    V = [v + tv * t for v in q] + [v - tv * t for v in q]
    F = [(0, 1, 2, 3), (7, 6, 5, 4), (0, 4, 5, 1), (1, 5, 6, 2), (2, 6, 7, 3), (3, 7, 4, 0)]
    return [tuple(v) for v in V], F


def _flip_x(vf):
    """a revolve profile built along -X for the stern"""
    V, F = vf
    return [(-x, y, z) for (x, y, z) in V], [tuple(reversed(f)) for f in F]


# ------------------------------------------------------------------------------------------------- Sunward torpedo (harrow)
# factions.md: black iron, forged plate with rivet lines, frost-white markings, ember; never rust, never blue light.
def sunward_torpedo(variant='A'):
    p = Part('munition')
    n, ph = 8, math.pi / 8
    r = 0.27
    if variant == 'A':
        # VT-A the forged round: an eight-sided forged body, the bomber's bomb nose scaled up (a blunt dark ogive with a worked
        # band, the SB4 cassette's seated warhead), a frost-white oath band, rivet rings, the craft drive in its armoured cowl
        xb0, xb1 = -0.78, 0.55
        p.add('body', 'body', 'siron', revolve([(xb0, r * 0.9), (xb0 + 0.06, r), (xb1, r), (xb1 + 0.05, r * 0.94)], n, cap0=True, cap1=True, phase=ph))
        VS.panels(p, 'body', 'body', ['siron', 'siron2'], xb0 + 0.08, xb1 - 0.04, r, n, ph, th=0.016, size=(0.09, 0.17), seed=3)
        for c in p.comps:
            if c['name'].endswith('_rivet'):
                V_c, F_c = _close_stud_mesh(([tuple(v) for v in c['verts']], c['faces']))
                c['verts'], c['faces'] = [Vector(v) for v in V_c], F_c
        p.add('nose', 'body', 'siron2', revolve([(xb1 + 0.04, r * 0.95), (0.80, r * 0.92), (1.0, r * 0.62), (1.12, r * 0.22), (1.15, 0.006)], 16, cap0=True, cap1=True, phase=ph / 2))
        p.add('noseband', 'body', 'sworn', ring_band(0.70, r * 0.93, 0.07, 0.022, 16))
        p.add('collar', 'body', 'sworn', revolve([(xb1 - 0.02, r * 0.98), (xb1 - 0.02, r * 1.09), (xb1 + 0.07, r * 1.09), (xb1 + 0.07, r * 0.96)], n, closed=True, phase=ph))
        p.add('oath', 'body', 'oath', ring_band(0.30, r * 1.04, 0.12, 0.012, n))
        # Collar, body seam and the taper five sixths of the way up the aft bevel.
        for x, radius in ((xb1 + 0.025, r * 1.09), (-0.05, r), (xb0 + 0.05, r * (0.9 + 0.1 * 5 / 6))):
            p.add('rivets%.2f' % x, 'body', 'sworn', _octagon_studs(x, radius, n, 0.016, phase=ph))
        # two heat louvres a side: the motor's heat shed through ember-lit slats (watertight closed frame), on the flank flats
        for k in (2, 6):
            a = 2 * math.pi * (k + 0.5) / n + ph
            nv = Vector((0, math.cos(a), math.sin(a)))
            v = _vs_vent_closed(0.16, 0.09, slats=4, depth=0.02, fr=0.018)
            M = Matrix.Translation(Vector((-0.45, 0, 0)) + nv * (r * math.cos(math.pi / n) + 0.004)) @ Matrix(((1, 0, 0), (0, -nv.z, nv.y), (0, nv.y, nv.z))).to_4x4()
            for c in v.comps:
                p.add('vent%d_%s' % (k, c['name']), 'body', c['mat'], ([M @ Vector(q) for q in c['verts']], c['faces']))
        # more detail (Ryan, Nov 20: "are we going to paint it and add more detail after?"): a riveted worked-iron spine strap
        # along the top and the belly flats, a louvre on the top flat forward of the drive, studs round the nose collar
        ap = r * math.cos(math.pi / n)
        for sgn in (1, -1):
            p.add('spine%d' % (sgn > 0), 'body', 'sworn', block(xb0 + 0.04, xb1 - 0.03, 0.028, 0.009, 0.004, zo=sgn * (ap + 0.009)))
            st = [_rivet_stud((x, 0, sgn * (ap + 0.016)), (0, 0, sgn), 0.012) for x in [xb0 + 0.10 + i * 0.16 for i in range(8)]]
            p.add('spinestuds%d' % (sgn > 0), 'body', 'sworn', VS._join(st))
        v = _vs_vent_closed(0.10, 0.20, slats=5, depth=0.02, fr=0.016)
        Mt = Matrix.Translation((-0.62, 0.12, ap + 0.004))
        for c in v.comps:
            p.add('vent_top_%s' % c['name'], 'body', c['mat'], ([Mt @ Vector(q) for q in c['verts']], c['faces']))
        p.add('nosestuds', 'body', 'sworn', _octagon_studs(xb1 + 0.035, r * 1.09, 12, 0.014, phase=0.1))
        # fine detail to the ships' density (Ryan, Nov 20, after the PC run: "a bit more fine detail to match the ships"):
        # seam rings worked into the warhead, a frost-white tip band, vacuum-authentic flush stern bronze/steel vernier
        # thruster pods and riveted launch-tube guide lugs (issue 1943 finless pass: zero atmospheric tail fins),
        # a conduit with clamps down each flank, ember sight slits and frost running points forward, a second oath band
        p.add('noseseam1', 'body', 'sworn', ring_band(0.88, r * 0.84, 0.025, 0.012, 16))
        p.add('noseseam2', 'body', 'sworn', ring_band(1.00, r * 0.63, 0.022, 0.010, 16))
        p.add('nosefrost', 'body', 'oath', ring_band(0.62, r * 0.955, 0.035, 0.008, 16))
        p.add('oath2', 'body', 'oath', ring_band(-0.66, r * 1.03, 0.035, 0.008, n))
        # heavy forged stern attitude-control collar tying the aft body to the drive cowl
        p.add('stern_band', 'body', 'sworn', revolve([
            (-0.815, 0.252), (-0.805, 0.278), (-0.740, 0.278), (-0.730, 0.264),
        ], n, closed=True, phase=ph))
        p.add('stern_bronze', 'body', 'sun_bronze', revolve([
            (-0.790, 0.274), (-0.790, 0.285), (-0.755, 0.285), (-0.755, 0.274),
        ], n, closed=True, phase=ph))
        p.add('stern_rivets', 'body', 'sworn', _octagon_studs(-0.772, 0.285, n, 0.013, phase=ph))
        # four flush Sunward stern attitude-control vernier thruster pods on the 4 diagonal flats (45, 135, 225, 315 deg)
        ap_cowl = 0.25 * math.cos(math.pi / n)
        for k in range(4):
            a = math.pi / 4.0 + k * math.pi / 2.0
            M_vp = _radial_M(-0.885, a, ap_cowl)
            p.add('vernier_pod%d' % k, 'body', 'siron2',
                  moved(prism([
                      (-0.095, octa(0.034, 0.016, 0.006, zo=0.004)),
                      (-0.075, octa(0.044, 0.022, 0.008, zo=0.007)),
                      (0.075, octa(0.044, 0.022, 0.008, zo=0.007)),
                      (0.095, octa(0.034, 0.016, 0.006, zo=0.004)),
                  ]), M_vp))
            p.add('vernier_bronze%d' % k, 'body', 'sun_bronze',
                  moved(block(-0.074, 0.074, 0.036, 0.005, 0.002, zo=0.029), M_vp))
            for ni, nx in enumerate((-0.038, 0.038)):
                bell_vf, bore_vf = _round_vernier_nozzle(0.020, 0.021, 0.0135, 0.016, 0.005, seg=10)
                M_n = M_vp @ Matrix.Translation((nx, 0.0, 0.030))
                p.add('vernier_noz%d_%d' % (k, ni), 'body', 'sworn', moved(bell_vf, M_n))
                p.add('vernier_bore%d_%d' % (k, ni), 'body', 'dark', moved(bore_vf, M_n))
            # compact aft-facing roll-control vernier nozzle tucked into the stern shoulder of each pod
            ab_vf, abo_vf = _round_vernier_nozzle(0.015, 0.016, 0.010, 0.014, 0.004, seg=10)
            M_aft = M_vp @ Matrix.Translation((-0.092, 0.0, 0.011)) @ Matrix.Rotation(-math.pi / 2.0, 4, 'Y')
            p.add('vernier_aft%d' % k, 'body', 'sworn', moved(ab_vf, M_aft))
            p.add('vernier_aft_bore%d' % k, 'body', 'dark', moved(abo_vf, M_aft))
            rv_p = [_rivet_stud(M_vp @ Vector((rx, ry, 0.033)), (M_vp.to_3x3() @ Vector((0.0, 0.0, 1.0))).normalized(), 0.0065)
                    for rx in (-0.064, 0.064) for ry in (-0.025, 0.025)]
            p.add('vernier_rivets%d' % k, 'body', 'sworn', VS._join(rv_p))
        # four compact riveted launch-tube guide lugs on the 4 cardinal flats (0, 90, 180, 270 deg) hugging the stern cowl
        for k in range(4):
            a = k * math.pi / 2.0
            M_lg = _radial_M(-0.915, a, ap_cowl)
            p.add('lug_base%d' % k, 'body', 'sworn',
                  moved(prism([
                      (-0.098, octa(0.020, 0.012, 0.005, zo=0.004)),
                      (-0.078, octa(0.026, 0.021, 0.006, zo=0.008)),
                      (0.078, octa(0.026, 0.021, 0.006, zo=0.008)),
                      (0.098, octa(0.020, 0.012, 0.005, zo=0.004)),
                  ]), M_lg))
            p.add('lug_shoe%d' % k, 'body', 'sun_bronze',
                  moved(prism([
                      (-0.076, octa(0.014, 0.005, 0.002, zo=0.028)),
                      (-0.062, octa(0.017, 0.007, 0.003, zo=0.031)),
                      (0.062, octa(0.017, 0.007, 0.003, zo=0.031)),
                      (0.076, octa(0.014, 0.005, 0.002, zo=0.028)),
                  ]), M_lg))
            rv_l = [_rivet_stud(M_lg @ Vector((rx, ry, 0.028)), (M_lg.to_3x3() @ Vector((0.0, 0.0, 1.0))).normalized(), 0.007)
                    for rx in (-0.050, 0.0, 0.050) for ry in (-0.020, 0.020)]
            p.add('lug_rivets%d' % k, 'body', 'sworn', VS._join(rv_l))
        for sgn in (1, -1):
            a = math.pi / 2 - sgn * math.pi / 2      # the two side flats (+Y, -Y)
            nv = Vector((0, math.cos(a), math.sin(a)))
            c0, c1 = Vector((-0.30, 0, 0)) + nv * (ap + 0.02), Vector((0.42, 0, 0)) + nv * (ap + 0.02)
            p.add('conduit%d' % (sgn > 0), 'body', 'sworn', HB.rod(c0, c1, 0.012, 6))
            cl = [HB.rod(c0.lerp(c1, t) - Vector((0.012, 0, 0)), c0.lerp(c1, t) + Vector((0.012, 0, 0)), 0.02, 6) for t in (0.0, 0.33, 0.66, 1.0)]
            p.add('clamps%d' % (sgn > 0), 'body', 'siron2', VS._join(cl))
            _on_surface(p, 'lamp%d' % (sgn > 0), _scaled(_vs_lamp_closed(0.05), 0.5), 0.48, a + sgn * 0.6, ap + 0.002)
        for a in (math.pi / 4 + ph, 3 * math.pi / 4 + ph):
            _on_surface(p, 'slit%.1f' % a, _vs_slit_closed(0.06, 0.016, depth=0.012, fr=0.008), 0.30, a, r * math.cos(math.pi / n) + 0.002)
        d = _sunward_drive(0.17, 0.32, cowl_r=0.25)
        _move(d, Matrix.Translation((X0 + 0.03, 0, 0)))
        p.extend(d, 'drive_')
    else:
        # VT-B the oath lance: slimmer and longer in the iron, a stepped two-course body (the warhead course forward of a
        # forged step), a worked-iron ram tip, two frost-white bands, the same craft drive
        r = 0.24
        p.add('aft', 'body', 'siron', revolve([(-0.80, r * 0.92), (-0.74, r), (0.05, r), (0.08, r * 0.92)], n, phase=ph))
        VS.panels(p, 'aft', 'body', ['siron', 'siron2'], -0.72, 0.02, r, n, ph, th=0.015, size=(0.14, 0.26), seed=5)
        r2 = r * 1.12
        p.add('step', 'body', 'sworn', revolve([(0.05, r * 0.9), (0.10, r2), (0.16, r2), (0.16, r * 0.9)], n, closed=True, phase=ph))
        p.add('fore', 'body', 'siron2', revolve([(0.15, r2 * 0.96), (0.62, r2 * 0.96), (0.95, r2 * 0.55), (1.08, r2 * 0.2)], n, phase=ph))
        VS.panels(p, 'fore', 'body', ['siron2', 'siron'], 0.18, 0.60, r2 * 0.96, n, ph, th=0.014, size=(0.15, 0.22), seed=8, rivets=False)
        p.add('tip', 'body', 'sworn', revolve([(1.06, r2 * 0.24), (1.15, 0.0001)], n, cap0=True, phase=ph))
        p.add('oath1', 'body', 'oath', ring_band(-0.20, r * 1.03, 0.07, 0.01, n))
        p.add('oath2', 'body', 'oath', ring_band(-0.34, r * 1.03, 0.04, 0.01, n))
        for x in (0.13, -0.60):
            p.add('rivets%.2f' % x, 'body', 'sworn', VS._x_studs(x, (r2 if x > 0 else r) * 1.01, 8, 0.015, phase=ph))
        d = VS.craft_drive(0.16, 0.30, cowl_r=0.23)
        _move(d, Matrix.Translation((X0 + 0.03, 0, 0)))
        p.extend(d, 'drive_')
    return p


# ------------------------------------------------------------------------------------------------- Hullbreaker rocket
# factions.md: a lopsided brick of rust and stolen plate; bolted, patched; salvaged noses (the rocket rack's own nose rows).
def hullbreaker_rocket(variant='A'):
    p = Part('munition')
    r = 0.25
    seg = 12
    if variant == 'A':
        # KR-A the welded round: the rack's rocket nose (red-brown warhead) on a soot tube, two iron clamp bands with bolts,
        # one big pale salvaged patch welded on the flank, the craft drive's salvaged bell on a short drum
        p.add('tube', 'body', 'soot', revolve([(-0.62, r * 0.9), (-0.58, r), (0.42, r), (0.46, r * 0.95)], seg, phase=math.pi / seg))
        p.add('nose', 'body', 'warhead', revolve([(0.44, r * 0.96), (0.70, r * 0.93), (0.98, r * 0.55), (1.12, r * 0.15), (1.15, 0.0001)], seg, cap0=False))
        for x in (0.36, -0.40):
            p.add('band%.2f' % x, 'body', 'iron', ring_band(x, r * 1.01, 0.08, 0.03, seg))
            st = []
            for i in range(4):
                a = 2 * math.pi * (i + 0.5) / 4
                st.append(HB.rod((x, r * 1.03 * math.cos(a), r * 1.03 * math.sin(a)), (x, r * 1.09 * math.cos(a), r * 1.09 * math.sin(a)), 0.02, 6))
            p.add('bolts%.2f' % x, 'body', 'steel', VS._join(st))
        # the patch: one salvaged plate over the starboard flank (the faction's big trophy patch, R252), rivets on its long edge
        bot = []
        for (x, a) in ((-0.28, -1.35), (0.22, -1.35), (0.22, -0.35), (-0.28, -0.35)):
            bot.append((x, r * 1.005 * math.cos(a), r * 1.005 * math.sin(a)))
        (V_, F_), (RV, RF) = HB.plate_slab(bot, (0, math.cos(-0.85), math.sin(-0.85)), 0.018, rr=0.016)
        p.add('patch', 'body', 'iron', (V_, F_))
        if RV:
            p.add('patchrivets', 'body', 'steel', (RV, RF))
        d = HBC.craft_drive(0.19, 0.36)
        _move(d, Matrix.Translation((X0 + 0.02, 0, 0)))
        p.extend(d, 'drive_')
        # the lopsided booster: none on A (one round tube)
    else:
        # KR-B the strapped pair: a main tube with a smaller booster strapped to one flank (bigger on one side than the other),
        # a brass salvaged nose, straps with bolts, two mismatched bells (one larger, factions.md)
        p.add('tube', 'body', 'soot', revolve([(-0.60, r * 0.9), (-0.56, r), (0.40, r), (0.44, r * 0.95)], seg, cap0=True, cap1=True, phase=math.pi / seg))
        p.add('nose', 'body', 'brass', revolve([(0.42, r * 0.96), (0.66, r * 0.93), (0.96, r * 0.5), (1.12, r * 0.12), (1.15, 0.006)], seg, cap0=True, cap1=True))
        rb = r * 0.55
        yb = -(r + rb * 0.85)   # strapped to the starboard flank
        B = Matrix.Translation((0, yb, -0.03))
        p.add('booster', 'body', 'rust', moved(revolve([(-0.45, rb * 0.9), (-0.42, rb), (0.25, rb), (0.40, rb * 0.5), (0.46, 0.006)], 10, cap0=True, cap1=True), B))
        for x in (0.18, -0.30):
            p.add('strap%.2f' % x, 'body', 'iron', revolve([(x - 0.04, r * 1.0), (x - 0.04, r * 1.06), (x + 0.04, r * 1.06), (x + 0.04, r * 1.0)], seg, closed=True))
            p.add('strapb%.2f' % x, 'body', 'iron', moved(revolve([(x - 0.04, rb * 1.0), (x - 0.04, rb * 1.1), (x + 0.04, rb * 1.1), (x + 0.04, rb * 1.0)], 10, closed=True), B))
            p.add('web%.2f' % x, 'body', 'iron', block(x - 0.035, x + 0.035, (-yb - r) * 0.5 + 0.02, rb * 0.35, 0, yo=yb + rb * 0.5, zo=-0.015))
        # more detail (Ryan, Nov 20): a weld bead where the salvaged nose meets the tube, a clamp band behind it, bolt heads on
        # the straps, and a salvaged plate welded over the top of the main tube
        p.add('weld', 'body', 'steel', revolve([(0.42, r * 0.98), (0.43, r * 1.035), (0.45, r * 1.035), (0.46, r * 0.95)], seg, closed=True))
        p.add('clamp', 'body', 'iron', ring_band(0.30, r * 1.0, 0.05, 0.025, seg))
        bl = []
        for x in (0.18, -0.30):
            for a in (0.6, 1.6, 2.6):
                bl.append(HB.rod((x, r * 1.05 * math.cos(a), r * 1.05 * math.sin(a)), (x, r * 1.11 * math.cos(a), r * 1.11 * math.sin(a)), 0.018, 6))
        p.add('strapbolts', 'body', 'steel', VS._join(bl))
        bot = [(x, r * 1.005 * math.cos(a), r * 1.005 * math.sin(a)) for (x, a) in ((-0.48, 1.2), (-0.05, 1.2), (-0.05, 2.1), (-0.48, 2.1))]
        (V_, F_), (RV, RF) = HB.plate_slab(bot, (0, math.cos(1.65), math.sin(1.65)), 0.016, rr=0.014)
        p.add('patch', 'body', 'iron', (V_, F_))
        if RV:
            p.add('patchrivets', 'body', 'steel', (RV, RF))
        # fine detail to the ships' density (Ryan, Nov 20, after the PC run): a feed pipe with collars along the top of the tube,
        # scrap-bolted flush stern attitude nozzles and launcher guide rails (issue 1943 finless pass: zero atmospheric tail fins),
        # a long weld seam with a rivet line along the belly, a bolted access plate, a small vent and two bands on the booster,
        # a scorched bracket where the booster meets the tube
        pa, pb = Vector((-0.50, r * 1.08 * math.cos(2.55), r * 1.08 * math.sin(2.55))), Vector((0.36, r * 1.08 * math.cos(2.55), r * 1.08 * math.sin(2.55)))
        p.add('pipe', 'body', 'steel', HB.rod(pa, pb, 0.018, 8))
        p.add('pipecollars', 'body', 'iron', VS._join([HB.rod(pa.lerp(pb, t) - Vector((0.012, 0, 0)), pa.lerp(pb, t) + Vector((0.012, 0, 0)), 0.028, 8) for t in (0.05, 0.4, 0.75, 0.97)]))
        # heavy bolted stern clamp ring tying the soot tube to the salvaged main drive
        p.add('rcs_ring', 'body', 'iron', ring_band(-0.565, r * 0.99, 0.055, 0.022, seg))
        # three mismatched scrap-bolted flush stern attitude-control thruster pods (clear of booster, patch, feed pipe, and belly seam)
        rcs_specs = (
            (0.62, -0.49, 'iron', 'steel', (0.021, 0.021)),
            (2.15, -0.51, 'rust', 'iron', (0.023, 0.018)),
            (4.45, -0.47, 'steel', 'iron', (0.020, 0.022)),
        )
        rcs_bolts = []
        for k, (ang, xm, pad_mat, bell_mat, brads) in enumerate(rcs_specs):
            M_hp = _radial_M(xm, ang, r * 0.96)
            p.add('rcs_pad%d' % k, 'body', pad_mat,
                  moved(prism([
                      (-0.088, octa(0.040, 0.016, 0.005, zo=0.004)),
                      (-0.070, octa(0.048, 0.022, 0.007, zo=0.008)),
                      (0.070, octa(0.048, 0.022, 0.007, zo=0.008)),
                      (0.088, octa(0.040, 0.016, 0.005, zo=0.004)),
                  ]), M_hp))
            for ni, (nx, rr) in enumerate(zip((-0.036, 0.036), brads)):
                b_vf, bo_vf = _round_vernier_nozzle(rr * 0.95, rr, rr * 0.65, 0.022, 0.007, seg=10)
                M_b = M_hp @ Matrix.Translation((nx, 0.0, 0.026))
                p.add('rcs_bell%d_%d' % (k, ni), 'body', bell_mat, moved(b_vf, M_b))
                p.add('rcs_bore%d_%d' % (k, ni), 'body', 'dark', moved(bo_vf, M_b))
            for bx in (-0.068, 0.068):
                for by in (-0.032, 0.032):
                    q0 = M_hp @ Vector((bx, by, 0.022))
                    q1 = M_hp @ Vector((bx, by, 0.040))
                    rcs_bolts.append(HB.rod(q0, q1, 0.0085, 6))
        p.add('rcs_bolts', 'body', 'steel', VS._join(rcs_bolts))
        # two heavy scrap-bolted launcher guide rails hugging the main tube for top-deck rack ejection
        rail_bolts = []
        for k, (ang, r_mat, c_mat) in enumerate(((-0.15, 'iron', 'rust'), (-1.35, 'steel', 'iron'))):
            M_rl = _radial_M(-0.43, ang, r * 0.97)
            p.add('rail_bar%d' % k, 'body', r_mat,
                  moved(prism([
                      (-0.145, octa(0.018, 0.012, 0.004, zo=0.004)),
                      (-0.125, octa(0.022, 0.020, 0.005, zo=0.008)),
                      (0.125, octa(0.022, 0.020, 0.005, zo=0.008)),
                      (0.145, octa(0.018, 0.012, 0.004, zo=0.004)),
                  ]), M_rl))
            p.add('rail_shoe%d' % k, 'body', 'steel' if r_mat == 'iron' else 'rust',
                  moved(block(-0.115, 0.115, 0.013, 0.006, 0.002, zo=0.030), M_rl))
            for ci, cx in enumerate((-0.095, 0.0, 0.095)):
                p.add('rail_clamp%d_%d' % (k, ci), 'body', c_mat,
                      moved(block(cx - 0.016, cx + 0.016, 0.034, 0.012, 0.003, zo=0.014), M_rl))
                for by in (-0.025, 0.025):
                    rail_bolts.append(HB.rod(M_rl @ Vector((cx, by, 0.018)), M_rl @ Vector((cx, by, 0.034)), 0.0075, 6))
        p.add('rail_bolts', 'body', 'steel', VS._join(rail_bolts))
        p.add('seam', 'body', 'steel', HB.rod((-0.54, r * 1.0 * math.cos(3.4), r * 1.0 * math.sin(3.4)), (0.38, r * 1.0 * math.cos(3.4), r * 1.0 * math.sin(3.4)), 0.009, 5))
        # Seat the row on the polygon flat, including the end past the straps.
        stud_radius = r * math.cos(math.pi / seg) / math.cos(3.25 - math.pi) - 0.002
        rv = [_rivet_stud((x, stud_radius * math.cos(3.25), stud_radius * math.sin(3.25)), (0, math.cos(3.25), math.sin(3.25)), 0.011) for x in [-0.5 + 0.09 * i for i in range(10)]]
        p.add('seamrivets', 'body', 'steel', VS._join(rv))
        acc = [(x, r * 1.004 * math.cos(a), r * 1.004 * math.sin(a)) for (x, a) in ((0.02, 0.35), (0.28, 0.35), (0.28, 0.95), (0.02, 0.95))]
        (V_, F_), (RV, RF) = HB.plate_slab(acc, (0, math.cos(0.65), math.sin(0.65)), 0.012, rr=0.011)
        p.add('access', 'body', 'steel', (V_, F_))
        if RV:
            p.add('accessrivets', 'body', 'iron', (RV, RF))
        for x in (0.05, -0.38):
            p.add('bband%.2f' % x, 'body', 'iron', moved(ring_band(x, rb * 1.0, 0.035, 0.015, 10), B))
        bv = _scaled(_hb_vent_closed(0.40, 0.22, slats=3, depth=0.05), 0.3)
        _on_surface(p, 'boostvent', bv, -0.16, -math.pi / 2, rb * 0.98)
        for c in p.comps:
            if c['name'].startswith('boostvent_'):
                c['verts'] = [Vector((v.x, v.y + yb, v.z - 0.03)) for v in c['verts']]
        p.add('bracket', 'body', 'rust', block(-0.12, 0.02, 0.03, 0.03, 0.01, yo=-(r + 0.01), zo=-0.02))
        d = _corsair_drive(0.19, 0.36)
        _move(d, Matrix.Translation((X0 + 0.04, 0, 0)))
        p.extend(d, 'drive_')
        d2 = _corsair_drive(0.10, 0.10, seed=1)
        _move(d2, Matrix.Translation((-0.47 - 0.15, yb, -0.03)))
        p.extend(d2, 'boost_')
    return p


# ------------------------------------------------------------------------------------------------- Chorus bone bolt (tendril)
# Issue 1877 (Ryan, Nov 24 2026: "Yes bone bolts but we should make sure we actually build those not with code and improve
# the quality"): the Chorus close-in weapon (data.js tendril, range 1, acid) is one heavy bone bolt grown in a gland and
# snapped out. factions.md, The Chorus: grown, not built; bone to horn chitin, olive-brown tissue, bile light from inside only;
# never metal, eyes or a flat lime surface. Every shape comes from the Chorus kit (tools/blender/kits/chorus/parts.py: blob,
# tube, welt, pore, spine_blade, chitin) and the hull's zones (bone, chitin, tissue, scar; veilroot the restrained bile glow),
# so the Chorus paint stack bakes it like a hull. Frame as the casing: +X the point, x -1.15 to 1.15.
#   head   a twisted, ridged pale bone spike (seven growth ridges, a worn point): the part that reads at camera 170
#   barbs  four swept-back bone barbs at the shoulder (the bolt holds once it is in)
#   knuckle  a lumpy bone knuckle with growth rings where the head grows out of the shaft
#   shaft  six splints of dark horn (the hulls' armour finish, carapace) round a bile core: the acid shows only in the cracks
#   sinew  three wet tissue wraps binding the splints
#   tail   three raked bone vanes and a rough butt knob (it flies point first, never tumbling)
def _loft(secs, n, cap0=True, cap1=True):
    """sections [(x, [r per angle], twist)] along +X; a closed ring of n points each"""
    V, F = [], []
    for x, rs, tw in secs:
        for k in range(n):
            a = 2 * math.pi * k / n + tw
            V.append((x, rs[k] * math.cos(a), rs[k] * math.sin(a)))
    m = len(secs)
    for j in range(m - 1):
        for k in range(n):
            a, b = j * n + k, j * n + (k + 1) % n
            F.append((a, a + n, b + n, b))
    if cap0:
        F.append(tuple(range(n)))
    if cap1:
        F.append(tuple(range((m - 1) * n, m * n))[::-1])
    return V, F


def _bare(part):
    """a kit blade without its tissue collar (the collar is for a hull; on a bolt it reads as a flat disc)"""
    part.comps = [c for c in part.comps if c['name'] != 'collar']
    return part


def chorus_bolt(variant='A'):
    import random
    rnd = random.Random(1877)
    p = Part('munition')
    # head: seven ridges, the valleys a third deeper, a quarter turn of twist to the point, a little lumpy
    n, ridges = 28, 7
    xh0, xh1 = 0.30, 1.15
    secs = []
    for j in range(15):
        s = j / 14
        x = xh0 + (xh1 - xh0) * s
        R = 0.20 * (1 - s) ** 0.85 + 0.004
        rs = []
        for k in range(n):
            a = 2 * math.pi * k / n
            ridge = 0.5 + 0.5 * math.cos(ridges * a)
            rs.append(R * (0.70 + 0.30 * ridge ** 1.6) * (1 + 0.05 * math.sin(3 * a + 7 * s + 1.3)))
        secs.append((x, rs, 0.9 * s))
    p.add('head', 'body', 'bone', _loft(secs, n, cap0=True, cap1=True))
    # barbs: four swept-back blades at the shoulder, raked aft, set between the head ridges
    for k in range(4):
        a = 2 * math.pi * k / 4 + math.pi / 4
        b = _bare(CH.spine_blade(0.13, 0.15, t=0.045, rake=60.0, teeth=2, growth=2, seed=10 + k))
        # spine_blade grows out of +Z and rakes toward -X: on the shoulder it sweeps aft like a fish-hook barb
        _on_surface(p, 'barb%d' % k, b, 0.42, a, 0.135)
    # knuckle: the lumpy bone where the head grows out of the shaft, with two growth rolls
    p.add('knuckle', 'body', 'bone', CH.blob(0.13, 0.215, 0.215, centre=(0.25, 0, 0), nu=22, nv=12, seed=4, amp=0.12))
    for x, r in ((0.17, 0.19), (0.33, 0.18)):
        pts = [Vector((x, r * math.cos(2 * math.pi * k / 24), r * math.sin(2 * math.pi * k / 24))) for k in range(24)]
        p.add('roll%.2f' % x, 'body', 'scar', _periodic_torus(pts, [0.022] * 24, n=6))
    # shaft: the bile core, and six splints round it with cracks between (the acid shows only in the cracks)
    xs0, xs1 = -0.80, 0.20
    core = []
    for j in range(9):
        s = j / 8
        core.append((xs0 + (xs1 - xs0) * s, [0.09] * 12, 0.0))
    p.add('core', 'body', 'veilroot', _loft(core, 12))
    nsp = 6
    for i in range(nsp):
        a0 = 2 * math.pi * i / nsp + 0.085 + rnd.uniform(-0.03, 0.03)
        a1 = 2 * math.pi * (i + 1) / nsp - 0.085 + rnd.uniform(-0.03, 0.03)
        m = 6
        rows = []
        off = rnd.uniform(-0.014, 0.014)
        for j in range(12):
            s = j / 11
            x = xs0 + (xs1 - xs0) * s
            ro = 0.152 + off + 0.026 * math.sin(math.pi * s) + 0.011 * math.sin(13 * s + 2.1 * i) + 0.006 * math.sin(29 * s + i)
            # a crack wanders: the splint's edges shift a little along the shaft
            w = 0.02 * math.sin(6 * s + i * 1.7)
            ring = []
            for q in range(m):
                a = a0 + w + (a1 - a0 - 2 * w * 0) * q / (m - 1)
                bulge = 1 + 0.06 * math.sin(math.pi * q / (m - 1))
                ring.append(Vector((x, ro * bulge * math.cos(a), ro * bulge * math.sin(a))))
            rows.append(ring)
        V, F = [], []
        for ring in rows:
            for v in ring:
                V.append(tuple(v))
            for v in ring:
                d = Vector((0, v.y, v.z)).normalized()
                V.append(tuple(v - d * 0.045))
        for j in range(len(rows) - 1):
            o0, o1 = j * 2 * m, (j + 1) * 2 * m
            for q in range(m - 1):
                F.append((o0 + q, o0 + q + 1, o1 + q + 1, o1 + q))                  # outer face
                F.append((o0 + m + q + 1, o0 + m + q, o1 + m + q, o1 + m + q + 1))  # inner face
            F.append((o0, o1, o1 + m, o0 + m))                                       # crack walls
            F.append((o0 + m - 1, o0 + 2 * m - 1, o1 + 2 * m - 1, o1 + m - 1))
        last = (len(rows) - 1) * 2 * m
        F.append(tuple([q for q in range(m)] + [m + q for q in reversed(range(m))]))
        F.append(tuple([last + m + q for q in range(m)] + [last + q for q in reversed(range(m))]))
        p.add('splint%d' % i, 'body', 'carapace', (V, F))
    # sinew: three tissue wraps binding the splints, slightly spiralled
    for x in (-0.68, -0.38, -0.08):
        pts = [Vector((x + 0.05 * k / 24, 0.178 * math.cos(2 * math.pi * k / 24), 0.178 * math.sin(2 * math.pi * k / 24))) for k in range(25)]
        p.add('sinew%.2f' % x, 'body', 'tissue', CH.tube(pts, [0.026 + 0.006 * math.sin(k) for k in range(25)], n=6))
    # acid pores on the shaft between the wraps (the bile weeps out as it flies)
    for i, (x, a) in enumerate(((-0.52, 0.5), (-0.24, 2.6), (-0.52, 4.3), (0.06, 1.6))):
        nv = Vector((0, math.cos(a), math.sin(a)))
        c = Vector((x, 0, 0)) + nv * 0.175
        # Close the underside below the recessed pit, clear of its deepest point.
        verts, faces = CH.pore(c, nv, 0.03, n=14)
        base = len(verts)
        verts.extend(tuple(Vector(v) - nv * 0.010) for v in verts[:14])
        for k in range(14):
            j = (k + 1) % 14
            faces.append((j, k, base + k, base + j))
        faces.append(tuple(reversed(range(base, base + 14))))
        p.add('pore%d' % i, 'body', 'scar', (verts, faces))
    # tail: the shaft narrows into a rough knuckled butt, like the end of a long bone, with three short hooked spurs (no fins:
    # it is grown, not a rocket)
    tl = []
    for j in range(7):
        s_ = j / 6
        x = xs0 + 0.02 - 0.30 * s_
        R = 0.15 * (1 - 0.35 * s_)
        tl.append((x, [R * (1 + 0.10 * math.sin(3 * k * 2 * math.pi / 18 + 2 * s_)) for k in range(18)], 0.3 * s_))
    p.add('neck', 'body', 'carapace', _loft(tl, 18))
    p.add('butt', 'body', 'bone', CH.blob(0.13, 0.15, 0.13, centre=(-1.04, 0.01, 0), nu=20, nv=10, seed=9, amp=0.2))
    p.add('butttip', 'body', 'chitin', CH.blob(0.06, 0.08, 0.07, centre=(-1.13, 0, 0.02), nu=14, nv=8, seed=3, amp=0.25))
    for k in range(3):
        a = 2 * math.pi * k / 3 + math.pi / 6
        _on_surface(p, 'spur%d' % k, _bare(CH.spine_blade(0.08, 0.10, t=0.035, rake=55.0, teeth=0, growth=1, seed=20 + k)), -0.96, a, 0.12)
    return p


# ------------------------------------------------------------------------------------------------- Issue 1943 helpers
def _place_radial(p, tag, part, x, a, rad, mats=None):
    """right-handed placement (det = +1) of a kit part built local +Z out onto station x, angle a round X (0 = +Y, pi/2 = +Z)"""
    nv = Vector((0.0, math.cos(a), math.sin(a)))
    M = Matrix.Translation(Vector((x, 0.0, 0.0)) + nv * rad) @ Matrix(((1.0, 0.0, 0.0), (0.0, nv.z, nv.y), (0.0, -nv.y, nv.z))).to_4x4()
    for c in part.comps:
        p.add('%s_%s' % (tag, c['name']), c['role'], (mats or {}).get(c['mat'], c['mat']),
              ([M @ Vector(q) for q in c['verts']], c['faces']))


def _put_part(p, part, prefix, M=None, remap=None):
    for c in part.comps:
        vs = [(M @ Vector(v)) if M is not None else Vector(v) for v in c['verts']]
        p.add(prefix + c['name'], c['role'], (remap or {}).get(c['mat'], c['mat']), (vs, c['faces']))


def _closed_frame(x0, x1, outer, inner):
    """watertight rectangular/rounded-rect hollow frame from x0 to x1 between outer and inner (y, z) loops"""
    m = len(outer)
    loops = [(x0, outer), (x1, outer), (x1, inner), (x0, inner)]
    V = [(x, y, z) for x, lp in loops for (y, z) in lp]
    F = []
    for r in range(4):
        r2 = (r + 1) % 4
        o0, o1 = r * m, r2 * m
        for i in range(m):
            j = (i + 1) % m
            F.append((o0 + i, o0 + j, o1 + j, o1 + i))
    return V, F


def _periodic_torus(pts, radii, n=8):
    """watertight closed tube swept along a periodic polyline (pts[0] connects cleanly back to pts[-1])"""
    m = len(pts)
    pts = [Vector(q) for q in pts]
    T = [(pts[(i + 1) % m] - pts[(i - 1) % m]).normalized() for i in range(m)]
    N = [T[0].orthogonal().normalized()]
    for i in range(1, m):
        nn = N[-1] - T[i] * N[-1].dot(T[i])
        N.append(nn.normalized() if nn.length > 1e-9 else T[i].orthogonal().normalized())
    B = [t.cross(nn) for t, nn in zip(T, N)]
    V, F = [], []
    for i in range(m):
        for k in range(n):
            a = 2.0 * math.pi * k / n
            V.append(tuple(pts[i] + (N[i] * math.cos(a) + B[i] * math.sin(a)) * radii[i]))
    for i in range(m):
        i2 = (i + 1) % m
        for k in range(n):
            k2 = (k + 1) % n
            F.append((i * n + k, i * n + k2, i2 * n + k2, i2 * n + k))
    return V, F


def _rrect(hw, hh, rc, k=4):
    pts = []
    for cy, cz, a0 in ((hw - rc, hh - rc, 0.0), (-hw + rc, hh - rc, 90.0), (-hw + rc, -hh + rc, 180.0), (hw - rc, -hh + rc, 270.0)):
        pts += [(cy + rc * math.cos(math.radians(a0 + 90.0 * i / (k - 1))), cz + rc * math.sin(math.radians(a0 + 90.0 * i / (k - 1)))) for i in range(k)]
    return pts


def _heg_drive(w, h, body_len, depth=None, cells=2):
    """watertight Hegemony craft_drive (rectangular multi-cell blue-white nozzle inside an armoured sleeve)"""
    p = Part('engine')
    hw, hh = w / 2.0, h / 2.0
    t = min(hw, hh) * 0.26
    dp = depth or h * 1.35
    rc = hh * 0.30
    outer = _rrect(hw + t, hh + t, rc + t)
    inner = _rrect(hw, hh, rc)
    p.add('lip', 'body', 'htrim', _closed_frame(-t * 0.28, t * 1.35, outer, inner))
    # thick-walled closed lining sleeve from mouth to throat
    th = 0.64
    lin_o0 = _rrect(hw * 1.04, hh * 1.04, rc)
    lin_i0 = _rrect(hw * 0.99, hh * 0.99, rc)
    lin_o1 = _rrect(hw * 0.96, hh * (th + 0.08), rc * th)
    lin_i1 = _rrect(hw * 0.89, hh * th, rc * th)
    m = len(lin_o0)
    loops = [(0.0, lin_o0), (dp, lin_o1), (dp, lin_i1), (0.0, lin_i0)]
    V = [(x, y, z) for x, lp in loops for (y, z) in lp]
    F = []
    for r in range(4):
        r2 = (r + 1) % 4
        o0, o1 = r * m, r2 * m
        for i in range(m):
            j = (i + 1) % m
            F.append((o0 + i, o0 + j, o1 + j, o1 + i))
    p.add('lining', 'body', 'hlining', (V, F))
    # solid recessed throat plate (hnozzle)
    tp = _rrect(hw * 0.90, hh * th, rc * th)
    p.add('throat', 'body', 'hnozzle', prism([(dp - 0.004, tp), (dp + t * 0.45, tp)]))
    for c in range(1, cells):
        y = -hw + w * c / cells
        p.add('vane%d' % c, 'body', 'hmetal', block(t * 0.22, dp * 0.96, t * 0.22, hh * 0.95, t * 0.05, yo=y))
    bh, bz = hw + t * 1.32, hh + t * 1.32
    xs = t * 1.25
    # seamless watertight sleeve and trim collar around the nozzle lining (zero touching box corners)
    p.add('housing', 'mount', 'hgrey2',
          _closed_frame(xs, dp + t * 0.22, _rrect(bh, bz, t * 0.42), _rrect(hw + t * 0.18, hh + t * 0.18, rc)))
    p.add('housingback', 'mount', 'hgrey2', block(dp + t * 0.24, body_len, bh, bz, t * 0.42))
    ow, oz = bh + t * 0.34, bz + t * 0.34
    xb = xs + t * 0.38
    p.add('band', 'mount', 'htrim',
          _closed_frame(xb, xb + t * 1.05, _rrect(ow, oz, t * 0.52), _rrect(bh - t * 0.08, bz - t * 0.08, t * 0.38)))
    return p


# ------------------------------------------------------------------------------------------------- Meridian Directorate torpedo (HT-C)
# Issue 1943 run 2 + finless vacuum pass (Ryan's pick: HT-C module stack): three crisp square chamfered naval warhead modules
# joined by beveled module bands and lock latches, flush chamfered hull panels with fine blue-steel inlays, recessed cool
# blue-white guidance and sensor strips, four-sided pyramidal nose seeker with a recessed light-blue lens, compact flush stern
# attitude-control vernier thruster pods and recessed launch-tube guide-rail blocks around one square two-cell rectangular
# blue-white drive (zero atmospheric tail fins). No rust, no warm light, no asymmetry.
def hegemony_torpedo(variant='C'):
    p = Part('munition')
    hw, hh, ch = 0.205, 0.205, 0.052
    # inner structural spine bridging the two recessed module joints (-0.45 and +0.20)
    p.add('hull_spine', 'body', 'hgrey2', prism([
        (X0 + 0.09, octa(hw * 0.88, hh * 0.88, ch * 0.85)),
        (0.56, octa(hw * 0.88, hh * 0.88, ch * 0.85)),
    ]))
    # three distinct chamfered square naval modules with subtle beveled end shoulders
    for tag, x0, x1 in (('hull_aft', -1.04, -0.49), ('hull_mid', -0.41, 0.16), ('hull_fore', 0.24, 0.56)):
        p.add(tag, 'body', 'hgrey', prism([
            (x0, octa(hw * 0.94, hh * 0.94, ch * 0.92)),
            (x0 + 0.022, octa(hw, hh, ch)),
            (x1 - 0.022, octa(hw, hh, ch)),
            (x1, octa(hw * 0.94, hh * 0.94, ch * 0.92)),
        ]))
    # pyramidal 4-sided warhead nose tapering cleanly to the seeker housing
    p.add('hull_nose', 'body', 'hgrey', prism([
        (0.54, octa(hw * 0.96, hh * 0.96, ch * 0.95)),
        (0.60, octa(hw * 0.92, hh * 0.92, ch * 0.90)),
        (0.84, octa(0.132, 0.132, 0.032)),
        (1.04, octa(0.056, 0.056, 0.014)),
    ]))
    # two beveled module joint collars (band_N and bandseam_N, required by hegemony/stack.py module_bands())
    for i, bx in enumerate((-0.45, 0.20)):
        p.add('band_%d' % i, 'body', 'htrim', prism([
            (bx - 0.050, octa(hw + 0.006, hh + 0.006, ch + 0.002)),
            (bx - 0.038, octa(hw + 0.017, hh + 0.017, ch + 0.004)),
            (bx + 0.038, octa(hw + 0.017, hh + 0.017, ch + 0.004)),
            (bx + 0.050, octa(hw + 0.006, hh + 0.006, ch + 0.002)),
        ]))
        p.add('bandseam_%d' % i, 'body', 'hgrey2', block(bx - 0.010, bx + 0.010, hw + 0.022, hh + 0.022, ch + 0.005))
        # four machined module lock latches straddling each band (top, bottom, port, starboard)
        for s in (1, -1):
            p.add('latch_z%d%d' % (i, s > 0), 'body', 'hmetal',
                  block(bx - 0.032, bx + 0.032, 0.024, 0.010, 0.003, zo=s * (hh + 0.023)))
            p.add('latch_y%d%d' % (i, s > 0), 'body', 'hmetal',
                  block(bx - 0.032, bx + 0.032, 0.010, 0.024, 0.003, yo=s * (hw + 0.023)))
    # flush chamfered module armour plates (named panels_ so hegemony/stack.py authored_panel_mesh adds subtle variation)
    for k, (x0, x1) in enumerate(((-0.96, -0.55), (-0.36, 0.11), (0.28, 0.51))):
        p.add('panels_z%d' % k, 'body', 'hpanel', block(x0, x1, hw * 0.66, hh + 0.008, 0.014))
        p.add('panels_y%d' % k, 'body', 'hpanel', block(x0, x1, hw + 0.008, hh * 0.66, 0.014))
        # recessed dark panel pocket frame on the aft and fore modules + polished blue-steel seam inlay along spine/belly
        if k != 1:
            in_x0 = -0.86 if k == 0 else x0 + 0.03
            for s in (1, -1):
                p.add('panels_inlay_z%d%d' % (k, s > 0), 'body', 'hinlay',
                      block(in_x0, x1 - 0.03, 0.014, 0.004, 0.001, zo=s * (hh + 0.010)))
    # diagonal chamfer edge strakes along the middle and fore modules for crisp highlight separation at cam 26
    for k, (x0, x1) in enumerate(((-0.34, 0.09), (0.29, 0.50))):
        for sy in (1, -1):
            for sz in (1, -1):
                ang = math.atan2(sz, sy)
                nv = Vector((0.0, math.cos(ang), math.sin(ang)))
                d_flat = (hw + hh - ch) * 0.7071
                M = Matrix.Translation(Vector(((x0 + x1) * 0.5, 0.0, 0.0)) + nv * (d_flat + 0.002)) @ Matrix(((1.0, 0.0, 0.0), (0.0, nv.z, nv.y), (0.0, -nv.y, nv.z))).to_4x4()
                p.add('panels_strake_%d%d%d' % (k, sy > 0, sz > 0), 'body', 'htrim',
                      moved(block(-(x1 - x0) * 0.45, (x1 - x0) * 0.45, 0.016, 0.006, 0.002), M))
    # flank guidance strips: cool implant-blue strips framed in beveled titanium bezels on port & starboard of mid module
    for s in (1, -1):
        p.add('strip_bezel%d' % (s > 0), 'body', 'htrim',
              block(-0.35, 0.10, 0.010, 0.030, 0.003, yo=s * (hw + 0.008)))
        p.add('strip_recess%d' % (s > 0), 'body', 'hgrey2',
              block(-0.335, 0.085, 0.011, 0.022, 0.002, yo=s * (hw + 0.010)))
        p.add('strip_glow%d' % (s > 0), 'body', 'hblue',
              block(-0.325, 0.075, 0.007, 0.013, 0.001, yo=s * (hw + 0.016)))
        # aft side heat-dissipation louvre housing + machined metal slats
        p.add('louvre_frame%d' % (s > 0), 'body', 'hgrey2',
              block(-0.88, -0.60, 0.010, 0.044, 0.003, yo=s * (hw + 0.008)))
        for sl in range(4):
            sx = -0.84 + sl * 0.068
            p.add('louvre_slat%d_%d' % (s > 0, sl), 'body', 'hmetal',
                  block(sx - 0.012, sx + 0.012, 0.008, 0.036, 0.002, yo=s * (hw + 0.015)))
    # dorsal & ventral cool blue-white sensor/telemetry bars on the forward module
    for s in (1, -1):
        p.add('sensor_bezel%d' % (s > 0), 'body', 'htrim',
              block(0.30, 0.49, 0.024, 0.009, 0.003, zo=s * (hh + 0.008)))
        p.add('sensor_bar%d' % (s > 0), 'body', 'hwin',
              block(0.315, 0.475, 0.012, 0.006, 0.001, zo=s * (hh + 0.015)))
    # warhead pyramid collar, 4 armoured edge ribs, optical bezel housing, and cool light-blue seeker lens
    p.add('seeker_collar', 'body', 'hmetal', prism([
        (0.545, octa(hw * 0.99, hh * 0.99, ch * 0.98)),
        (0.560, octa(hw * 1.03, hh * 1.03, ch * 1.00)),
        (0.595, octa(hw * 1.01, hh * 1.01, ch * 0.98)),
        (0.610, octa(hw * 0.94, hh * 0.94, ch * 0.92)),
    ]))
    for a_i in range(4):
        ang = a_i * math.pi / 2.0 + math.pi / 4.0
        c0, s0 = math.cos(ang), math.sin(ang)
        p.add('seeker_rib%d' % a_i, 'body', 'htrim',
              rod((0.58, 0.215 * c0, 0.215 * s0), (1.03, 0.056 * c0, 0.056 * s0), 0.013, n=6, r1=0.008))
    p.add('seeker_bezel', 'body', 'hgrey2', prism([
        (1.01, octa(0.068, 0.068, 0.018)),
        (1.10, octa(0.054, 0.054, 0.014)),
    ]))
    p.add('seeker_rim', 'body', 'htrim', prism([
        (1.08, octa(0.058, 0.058, 0.015)),
        (1.12, octa(0.050, 0.050, 0.013)),
    ]))
    p.add('lens', 'body', 'hlens', prism([
        (1.095, octa(0.036, 0.036, 0.009)),
        (1.135, octa(0.032, 0.032, 0.008)),
        (1.150, octa(0.018, 0.018, 0.005)),
    ]))
    # vacuum-authentic stern collar framing the 2-cell drive + 4 compact flush diagonal RCS vernier thruster pods +
    # 4 recessed cardinal launch-tube guide-rail blocks (issue 1943 finless pass: zero aerodynamic tail fins)
    p.add('stern_collar', 'body', 'htrim', prism([
        (-1.044, octa(hw * 0.92, hh * 0.92, ch * 0.90)),
        (-1.028, octa(hw + 0.012, hh + 0.012, ch + 0.004)),
        (-0.985, octa(hw + 0.012, hh + 0.012, ch + 0.004)),
        (-0.972, octa(hw + 0.002, hh + 0.002, ch + 0.001)),
    ]))
    p.add('stern_collar_seam', 'body', 'hgrey2',
          block(-1.015, -0.998, hw + 0.016, hh + 0.016, ch + 0.005))
    d_flat = (hw + hh - ch) * 0.7071
    for a_i in range(4):
        ang = a_i * math.pi / 2.0 + math.pi / 4.0
        M_pod = _radial_M(-0.942, ang, d_flat - 0.004)
        # compact chamfered RCS vernier pod housing hugging the diagonal chamfer well inside the module square envelope
        p.add('vernier_pod%d' % a_i, 'body', 'htrim',
              moved(prism([
                  (-0.090, octa(0.026, 0.014, 0.005, zo=0.002)),
                  (-0.072, octa(0.032, 0.020, 0.006, zo=0.006)),
                  (0.068, octa(0.032, 0.020, 0.006, zo=0.006)),
                  (0.088, octa(0.024, 0.013, 0.004, zo=0.002)),
              ]), M_pod))
        p.add('vernier_well%d' % a_i, 'body', 'hgrey2',
              moved(block(-0.068, 0.056, 0.024, 0.006, 0.002, zo=0.022), M_pod))
        p.add('vernier_inlay%d' % a_i, 'body', 'hinlay',
              moved(block(-0.056, 0.048, 0.005, 0.0025, 0.001, zo=0.0285), M_pod))
        # twin machined rectangular outward RCS thruster lips + deeply recessed dark bores
        for ni, nx in enumerate((-0.036, 0.022)):
            M_nz = M_pod @ Matrix.Translation((nx, 0.0, 0.023))
            p.add('vernier_lip%d_%d' % (a_i, ni), 'body', 'hmetal',
                  moved(_closed_frame_z(0.0, 0.012, _rect_xy(0.021, 0.018, 0.004), _rect_xy(0.014, 0.011, 0.002)), M_nz))
            p.add('vernier_bore%d_%d' % (a_i, ni), 'body', 'dark',
                  moved(block(-0.0145, 0.0145, 0.0115, 0.003, 0.001, zo=0.003), M_nz))
        # flush aft-facing roll-stabilizer vernier lip nested at the pod's stern face around the 2-cell drive
        M_af = M_pod @ Matrix.Translation((-0.088, 0.0, 0.008)) @ Matrix.Rotation(-math.pi / 2.0, 4, 'Y')
        p.add('vernier_aft%d' % a_i, 'body', 'hmetal',
              moved(_closed_frame_z(0.0, 0.011, _rect_xy(0.012, 0.016, 0.003), _rect_xy(0.007, 0.010, 0.0015)), M_af))
        p.add('vernier_aft_bore%d' % a_i, 'body', 'dark',
              moved(block(-0.0075, 0.0075, 0.0105, 0.0025, 0.001, zo=0.0025), M_af))
    # four recessed launch-tube guide-rail blocks on the cardinal flats (strictly aft of side louvres and spine inlays)
    for a_i in range(4):
        ang = a_i * math.pi / 2.0
        M_rl = _radial_M(-0.958, ang, hw)
        p.add('rail_well%d' % a_i, 'body', 'hgrey2',
              moved(prism([
                  (-0.068, octa(0.032, 0.008, 0.003, zo=0.002)),
                  (-0.058, octa(0.036, 0.011, 0.004, zo=0.004)),
                  (0.058, octa(0.036, 0.011, 0.004, zo=0.004)),
                  (0.068, octa(0.032, 0.008, 0.003, zo=0.002)),
              ]), M_rl))
        p.add('rail_slot%d' % a_i, 'body', 'dark',
              moved(block(-0.056, 0.056, 0.012, 0.004, 0.001, zo=0.012), M_rl))
        for sy in (1, -1):
            p.add('rail_bar%d_%d' % (a_i, sy > 0), 'body', 'hmetal',
                  moved(prism([
                      (-0.062, octa(0.007, 0.005, 0.002, yo=sy * 0.022, zo=0.012)),
                      (-0.050, octa(0.009, 0.009, 0.003, yo=sy * 0.022, zo=0.016)),
                      (0.050, octa(0.009, 0.009, 0.003, yo=sy * 0.022, zo=0.016)),
                      (0.062, octa(0.007, 0.005, 0.002, yo=sy * 0.022, zo=0.012)),
                  ]), M_rl))
        for lx in (-0.044, 0.044):
            p.add('rail_stop%d_%d' % (a_i, lx > 0), 'body', 'htrim',
                  moved(block(lx - 0.009, lx + 0.009, 0.016, 0.006, 0.002, zo=0.015), M_rl))
    # watertight two-cell rectangular blue-white drive seated cleanly at the stern
    _put_part(p, _heg_drive(0.24, 0.24, 0.34, depth=0.22, cells=2), 'drive_', Matrix.Translation((X0 + 0.022, 0.0, 0.0)))
    return p


# ------------------------------------------------------------------------------------------------- Chorus torpedo (CT-A seed pod)
# Issue 1943 run 2 (Ryan's pick: CT-A seed pod): organic sculpted spore-pod / chitinous bio-munition, overlapping ribbed
# carapace lobes with scalloped lips, meandering amber-olive bioluminescent veins in the valleys, knuckled dorsal bone crest,
# twisted ridged bone piercing tip, and a muscle-ringed stern pulse vent. Strictly metal = 0.0, zero steel rings or bolts.
def _chorus_drive(r, body_len, seed=0):
    """watertight Chorus muscle-ringed stern pulse vent (no metal, no nozzle: thick-walled organic sphincter, throat, bio-gland)"""
    p = Part('engine')
    nf = CH._noise(seed)
    br = r * 1.42
    # Hollow thick-walled muscular cup (closed watertight revolution) so the glowing bio-gland is visible inside the sphincter
    prof = [
        (-r * 0.08, r * 1.04), (r * 0.28, r * 1.28), (r * 0.85, br), (body_len * 0.72, br * 1.02),
        (body_len, br * 0.82), (body_len + br * 0.14, r * 0.22),
        (body_len * 0.58, r * 0.22), (r * 0.65, r * 0.34), (r * 0.22, r * 0.62), (-r * 0.06, r * 0.78),
    ]
    V, F = revolve(prof, 18, closed=True)
    V = [(x, y * (1.0 + 0.05 * nf(Vector((x, y, z)).normalized())), z * (1.0 + 0.05 * nf(Vector((z, x, y)).normalized())))
         for (x, y, z) in V]
    p.add('root', 'mount', 'flesh', (V, F))
    for k in range(8):
        a = 2.0 * math.pi * k / 8.0
        pts = [Vector((-r * 0.08, r * 1.06 * math.cos(a), r * 1.06 * math.sin(a))),
               Vector((r * 0.28, r * 1.32 * math.cos(a + 0.06), r * 1.32 * math.sin(a + 0.06))),
               Vector((r * 0.85, br * 1.02 * math.cos(a + 0.10), br * 1.02 * math.sin(a + 0.10)))]
        p.add('fold%d' % k, 'mount', 'flesh2', CH.tube(pts, [r * 0.11, r * 0.13, r * 0.065], n=6, cap0=True, cap1=True))
    p.add('sphincter', 'body', 'tissue',
          revolve([(r * 0.05, r * 1.06), (-r * 0.12, r * 0.99), (-r * 0.14, r * 0.78), (r * 0.02, r * 0.70), (r * 0.10, r * 0.90)],
                  18, closed=True))
    p.add('membrane', 'body', 'membrane',
          revolve([(r * 0.04, r * 0.74), (r * 0.24, r * 0.58), (r * 0.28, r * 0.52), (r * 0.08, r * 0.66)], 18, closed=True))
    p.add('throat', 'body', 'maw',
          revolve([(r * 0.22, r * 0.56), (r * 0.54, r * 0.42), (r * 0.84, r * 0.26), (r * 0.84, r * 0.18),
                   (r * 0.50, r * 0.34), (r * 0.22, r * 0.48)], 18, closed=True))
    p.add('glow', 'body', 'bile', CH.blob(r * 0.28, r * 0.50, r * 0.50, centre=(r * 0.26, 0.0, 0.0), nu=14, nv=10, seed=seed + 1, amp=0.10))
    return p


def chorus_torpedo(variant='A'):
    p = Part('munition')
    nf = CH._noise(1943)
    x_aft, x_fore = -0.94, 0.94
    cx = 0.0
    rx = 0.94

    def pod_pt(s, a, lift=0.0):
        """point and outward normal on the sculpted 3-lobed organic spore-pod (s: 0 stern .. 1 nose, a: angle around X)"""
        th = math.pi * max(0.0, min(1.0, s))
        x = cx - rx * math.cos(th)
        # slightly fuller forward shoulder like a living spore seed-pod
        env = (math.sin(th) ** 0.78) * (1.0 + 0.12 * math.sin(th * 1.45 - 0.38))
        # three organic longitudinal lobe swells matching the 3 carapace lobe tracks (30, 150, -90 deg)
        lobe = 1.0 + 0.055 * math.cos(3.0 * (a - math.radians(30.0)))
        ca, sa = math.cos(a), math.sin(a)
        u_dir = Vector((-math.cos(th), math.sin(th) * ca, math.sin(th) * sa)).normalized()
        lump = 1.0 + 0.032 * nf(u_dir)
        ry = 0.258 * env * lobe * lump
        rz = 0.246 * env * lobe * lump
        y = ry * ca
        z = rz * sa
        nrm = Vector((-math.cos(th) * 0.35, ca, sa)).normalized()
        return Vector((x, y, z)) + nrm * lift, nrm

    # 1. Sculpted organic spore-pod core (watertight closed UV loft with stern and nose poles)
    nu, nv = 32, 20
    V = [(x_aft, 0.0, 0.0)]
    for j in range(1, nv):
        s = j / nv
        for i in range(nu):
            a = 2.0 * math.pi * i / nu
            pt, _ = pod_pt(s, a)
            V.append(tuple(pt))
    V.append((x_fore, 0.0, 0.0))
    F = [(0, 1 + (i + 1) % nu, 1 + i) for i in range(nu)]
    for j in range(nv - 2):
        for i in range(nu):
            a_i = 1 + j * nu + i
            b_i = 1 + j * nu + (i + 1) % nu
            F.append((a_i, b_i, b_i + nu, a_i + nu))
    top_v = len(V) - 1
    o_last = 1 + (nv - 2) * nu
    F += [(o_last + i, o_last + (i + 1) % nu, top_v) for i in range(nu)]
    p.add('hull', 'body', 'flesh', (V, F))

    # 2. Four shingled courses x 3 vaulted sculpted ribbed carapace lobes (watertight double-sided curved chitin shells)
    lobe_tracks = (math.radians(30.0), math.radians(150.0), math.radians(-90.0))
    courses = ((0.14, 0.36, 0.044), (0.31, 0.54, 0.052), (0.49, 0.72, 0.050), (0.67, 0.87, 0.038))
    for ci, (s0, s1, thick) in enumerate(courses):
        for ti, a_mid in enumerate(lobe_tracks):
            half_a = math.radians(44.0 if ci in (1, 2) else 40.0)
            cu, cv = 7, 10
            row = cv + 1
            LV, LF = [], []
            for under in (False, True):
                for i in range(cu + 1):
                    # al = 0 at forward tucked root (s1), al = 1 at overhanging scalloped rear lip (s0)
                    al = i / cu
                    s_cur = s1 - (s1 - s0) * al
                    lip_rise = 0.25 + 1.05 * (al ** 1.25)
                    rib_wave = 0.14 * math.sin(al * math.pi * 3.0) ** 2
                    for j in range(row):
                        vf = j / cv
                        edge = 2.0 * vf - 1.0
                        a_cur = a_mid + half_a * edge
                        keel = (1.0 - abs(edge)) ** 1.45 + 0.32 * math.exp(-((abs(edge) - 0.52) / 0.16) ** 2)
                        edge_taper = 1.0 - 0.52 * (edge ** 4)
                        # scalloped trailing rim sweeps gently aft along the lobe centreline
                        s_eff = max(0.06, min(0.93, s_cur - 0.032 * al * (1.0 - edge * edge)))
                        if under:
                            off = -0.022 + 0.22 * thick * (al ** 1.5) * edge_taper
                        else:
                            off = (0.16 * thick * (al ** 1.4) + thick * (lip_rise + rib_wave) * (0.62 + 0.54 * keel)) * edge_taper
                        pt, _ = pod_pt(s_eff, a_cur, lift=off)
                        LV.append(tuple(pt))
            sheet = row * (cu + 1)
            for i in range(cu):
                for j in range(cv):
                    vi = i * row + j
                    tf = (vi, vi + 1, vi + row + 1, vi + row)
                    LF.append(tf)
                    LF.append(tuple(q + sheet for q in reversed(tf)))
            rim = (list(range(row)) + list(range(2 * row - 1, sheet, row)) +
                   list(range(sheet - 2, sheet - row - 1, -1)) + list(range(sheet - 2 * row, 0, -row)))
            for qa, qb in zip(rim, rim[1:] + rim[:1]):
                LF.append((qb, qa, qa + sheet, qb + sheet))
            p.add('lobe_%d_%d' % (ci, ti), 'body', 'carapace', (LV, LF))
            # raised organic chitinous growth rib across the lobe crown
            rpts = []
            for j in range(9):
                edge = -0.78 + 1.56 * j / 8.0
                a_r = a_mid + half_a * edge
                s_r = s1 - (s1 - s0) * 0.62 - 0.02 * (1.0 - edge * edge)
                pt, _ = pod_pt(s_r, a_r, lift=thick * (0.85 + 0.35 * (1.0 - abs(edge))))
                rpts.append(pt)
            p.add('loberib_%d_%d' % (ci, ti), 'body', 'chitin',
                  CH.tube(rpts, [0.008 + 0.008 * math.sin(math.pi * j / 8.0) for j in range(9)], n=5, cap0=True, cap1=True))

    # 3. Amber-olive bioluminescent veins in the deep valleys between carapace lobes + dark crimson-umber sinew flanks
    # Valleys sit at 210 deg (-150), -30 deg (330), and flanking the dorsal crest at 74 deg and 106 deg
    vein_specs = (
        ('v_port', math.radians(-30.0), 0.13, 0.86, 0.015),
        ('v_stbd', math.radians(210.0), 0.13, 0.86, 0.015),
        ('v_dors_p', math.radians(73.0), 0.16, 0.84, 0.012),
        ('v_dors_s', math.radians(107.0), 0.16, 0.84, 0.012),
    )
    for vi, (vtag, a_base, s_lo, s_hi, r_v) in enumerate(vein_specs):
        pts, rads = [], []
        n_seg = 18
        for j in range(n_seg):
            t = j / (n_seg - 1)
            s_v = s_lo + (s_hi - s_lo) * t
            a_v = a_base + 0.065 * math.sin(t * math.pi * 3.2 + vi * 1.4)
            pt, _ = pod_pt(s_v, a_v, lift=0.007)
            pts.append(pt)
            rads.append(r_v * (0.45 + 0.65 * math.sin(math.pi * t) ** 0.6))
        p.add('vein_bio_%s' % vtag, 'body', 'veilroot', CH.tube(pts, rads, n=6, cap0=True, cap1=True))
        # accompanying darker vascular sinew strands hugging each bioluminescent vein
        for sgn in (1, -1):
            spts, srads = [], []
            for j in range(12):
                t = j / 11.0
                s_v = s_lo + 0.03 + (s_hi - s_lo - 0.06) * t
                a_v = a_base + sgn * 0.085 + 0.04 * math.sin(t * math.pi * 2.5 + vi)
                pt, _ = pod_pt(s_v, a_v, lift=0.004)
                spts.append(pt)
                srads.append(r_v * 0.72 * (0.5 + 0.5 * math.sin(math.pi * t)))
            p.add('sinew_%s_%d' % (vtag, sgn > 0), 'body', 'tissue', CH.tube(spts, srads, n=5, cap0=True, cap1=True))
        # short tributary bioluminescent tendrils branching into the horizontal course creases
        for br_i, s_br in enumerate((0.34, 0.52, 0.70)):
            bpts, brads = [], []
            dir_a = 1.0 if (br_i + vi) % 2 == 0 else -1.0
            for j in range(6):
                tb = j / 5.0
                a_b = a_base + dir_a * (0.04 + 0.22 * tb)
                s_b = s_br + 0.02 * math.sin(tb * math.pi)
                pt, _ = pod_pt(s_b, a_b, lift=0.005)
                bpts.append(pt)
                brads.append(r_v * 0.68 * (1.0 - 0.65 * tb))
            p.add('vein_bio_br_%d_%d' % (vi, br_i), 'body', 'bilewet', CH.tube(bpts, brads, n=5, cap0=True, cap1=True))

    # 4. Knuckled dorsal bone crest along the back (+Z) + two small organic aft keel spurs
    _place_radial(p, 'crest', CH.bone_crest(0.92, 0.115, w=0.068, knuckles=4, seed=5), -0.04, math.pi / 2.0, 0.232)
    for k, a_sp in enumerate((math.radians(-42.0), math.radians(-138.0))):
        sp = _bare(CH.spine_blade(0.11, 0.16, t=0.036, rake=44.0, teeth=2, growth=2, seed=30 + k))
        _place_radial(p, 'spur%d' % k, sp, -0.62, a_sp, 0.195)

    # 5. Puckered muscular nose collar gripping a 6-ridged twisted pale-ochre bone piercing tip
    c_pts = [Vector((0.86 + 0.012 * math.sin(6.0 * k * 2.0 * math.pi / 24.0),
                     0.115 * math.cos(2.0 * math.pi * k / 24.0),
                     0.112 * math.sin(2.0 * math.pi * k / 24.0))) for k in range(24)]
    c_rads = [0.024 + 0.005 * math.sin(6.0 * k * 2.0 * math.pi / 24.0) for k in range(24)]
    p.add('nose_collar', 'body', 'tissue', _periodic_torus(c_pts, c_rads, n=6))
    # 6-ridged piercing bone tip reaching x = +1.15
    n_tip = 24
    tip_secs = []
    for j in range(9):
        t = j / 8.0
        xt = 0.85 + (X1 - 0.85) * t
        R = 0.105 * ((1.0 - t) ** 0.78) + 0.005
        rs = [R * (0.76 + 0.24 * (0.5 + 0.5 * math.cos(6.0 * (2.0 * math.pi * k / n_tip))) ** 1.4) for k in range(n_tip)]
        tip_secs.append((xt, rs, 0.55 * t))
    p.add('nose', 'body', 'bone', _loft(tip_secs, n_tip, cap0=True, cap1=True))

    # 6. Watertight muscle-ringed stern pulse vent (drive_glow baked to amber-olive engine_emission)
    _put_part(p, _chorus_drive(0.105, 0.34, seed=19), 'drive_', Matrix.Translation((-1.132, 0.0, 0.0)))
    return p


# ------------------------------------------------------------------------------------------------- Eclipse torpedo (ET-A shade dart)
# Issue 1943 run 2 + finless vacuum pass (Ryan's pick: ET-A shade dart): sleek dark obsidian monolithic 8-sided dart with
# layered beveled shade armour plates, flush faceted obsidian stern attitude-vent collars and recessed violet vernier slits
# hugging the body tightly (zero atmospheric tail fins), a matte-black eclipse nose disc ringed by a thin cold-violet corona
# line, and a ringed eclipse bell. Strictly violet accents ONLY (R372: never orange, gold, or green).
def _eclipse_drive(r_exit=0.185, body_len=0.28, seg=16):
    """watertight Eclipse ringed engine bell (gunv fluted bell, recessed matte-black shade disc, thin violet corona ring)"""
    p = Part('engine')
    bl = r_exit * 0.80
    br = r_exit * 0.96
    t = max(0.024, r_exit * 0.09)
    rt = r_exit * 0.60
    xt = bl
    k = 6
    outer = [(xt - xt * i / k, rt + (r_exit - rt) * (i / k) ** 1.3) for i in range(k + 1)]
    lip = [(-t * 0.45, r_exit + t * 1.05), (-t * 0.45, r_exit - t * 0.58)]
    inner = [(x, max(rt * 0.78, r - t * 1.35)) for (x, r) in reversed(outer)]
    p.add('bell', 'body', 'gunv', revolve(outer + lip + inner[1:], seg, closed=True, phase=math.pi / seg))
    p.add('bellring0', 'body', 'gunv', revolve([
        (xt * 0.48 + 0.018, rt + (r_exit - rt) * 0.52 ** 1.3 - 0.004),
        (xt * 0.48 + 0.018, rt + (r_exit - rt) * 0.52 ** 1.3 + t * 0.65),
        (xt * 0.48 - 0.018, rt + (r_exit - rt) * 0.52 ** 1.3 + t * 0.65),
        (xt * 0.48 - 0.018, rt + (r_exit - rt) * 0.52 ** 1.3 - 0.004),
    ], seg, closed=True, phase=math.pi / seg))
    # thin cold-violet corona ring just inside the exit lip (baked to pure violet engine_emission)
    p.add('corona', 'body', 'corona', revolve([
        (-t * 0.18, r_exit - t * 0.62), (t * 0.36, r_exit - t * 0.62),
        (t * 0.36, r_exit - t * 1.18), (-t * 0.18, r_exit - t * 1.18),
    ], seg, closed=True))
    # closed watertight recessed matte-black shade disc
    p.add('shade', 'body', 'dark', revolve([
        (xt * 0.34, r_exit * 0.84), (xt * 0.56, r_exit * 0.78), (xt * 0.86, rt * 0.68),
    ], seg, cap0=True, cap1=True))
    # octagonal ribbed mount drum forward of the bell
    xf = xt + body_len
    p.add('housing', 'mount', 'shade', revolve([
        (xt - t * 0.7, rt * 1.02), (xt + r_exit * 0.16, br * 0.84), (xt + r_exit * 0.26, br),
        (xf - br * 0.18, br), (xf - br * 0.05, br * 0.88), (xf, br * 0.70),
    ], 8, cap0=True, cap1=True, phase=math.pi / 8.0))
    for i in range(2):
        x = xt + r_exit * 0.32 + (body_len - r_exit * 0.32 - br * 0.32) * (i + 0.5) / 2.0
        p.add('rib%d' % i, 'mount', 'gunv', revolve([
            (x - br * 0.06, br * 0.98), (x - br * 0.06, br * 1.06),
            (x + br * 0.06, br * 1.06), (x + br * 0.06, br * 0.98),
        ], 8, closed=True, phase=math.pi / 8.0))
    p.add('collar', 'mount', 'mauve', revolve([
        (xf - br * 0.42, br * 0.97), (xf - br * 0.42, br * 1.12),
        (xf - br * 0.20, br * 1.12), (xf - br * 0.20, br * 0.97),
    ], 8, closed=True, phase=math.pi / 8.0))
    for i in range(6):
        a = 2.0 * math.pi * (i + 0.5) / 6.0
        c, s = math.cos(a), math.sin(a)
        x0, x1 = xt + r_exit * 0.28, xt * 0.35
        r0, r1 = br * 0.97, rt + (r_exit - rt) * 0.65 ** 1.3 + t * 0.8
        V = [(x0, r0 * c - 0.012 * s, r0 * s + 0.012 * c), (x0, r0 * c + 0.012 * s, r0 * s - 0.012 * c),
             (x1, r1 * c + 0.012 * s, r1 * s - 0.012 * c), (x1, r1 * c - 0.012 * s, r1 * s + 0.012 * c),
             (x0, (r0 + t * 0.85) * c - 0.012 * s, (r0 + t * 0.85) * s + 0.012 * c),
             (x0, (r0 + t * 0.85) * c + 0.012 * s, (r0 + t * 0.85) * s - 0.012 * c),
             (x1, (r1 + t * 0.55) * c + 0.012 * s, (r1 + t * 0.55) * s - 0.012 * c),
             (x1, (r1 + t * 0.55) * c - 0.012 * s, (r1 + t * 0.55) * s + 0.012 * c)]
        F = [(0, 1, 2, 3), (7, 6, 5, 4), (0, 4, 5, 1), (1, 5, 6, 2), (2, 6, 7, 3), (3, 7, 4, 0)]
        p.add('vane%d' % i, 'mount', 'gunv', (V, F))
    return p


def deathless_torpedo(variant='A'):
    p = Part('munition')
    ph = math.pi / 8.0
    r_main = 0.246
    ap = r_main * math.cos(math.pi / 8.0)   # flat apothem (~0.227)
    fw = 2.0 * r_main * math.sin(math.pi / 8.0)   # flat width (~0.188)

    # 1. Sleek 8-sided dark obsidian monolithic dart hull (watertight capped solid)
    p.add('hull', 'body', 'shade', revolve([
        (X0 + 0.08, 0.190), (-0.82, r_main), (0.52, r_main), (0.88, 0.194), (1.03, 0.158),
    ], 8, cap0=True, cap1=True, phase=ph))

    # 2. Three stepped courses of solid beveled monolithic shade armour plates on all 8 faces (zero thin coplanar skins)
    courses = ((-0.74, -0.34, 'shade2'), (-0.30, 0.10, 'violet'), (0.14, 0.48, 'shade2'))
    for ci, (x0, x1, mat_c) in enumerate(courses):
        for k in range(8):
            # aft course leaves the 4 diagonal flats (k = 0, 2, 4, 6 -> 45, 135, 225, 315 deg) clean for the flush recessed vernier slit channels
            if ci == 0 and k % 2 == 0:
                continue
            a = 2.0 * math.pi * (k + 0.5) / 8.0 + ph
            nv = Vector((0.0, math.cos(a), math.sin(a)))
            M = Matrix.Translation(Vector(((x0 + x1) * 0.5, 0.0, 0.0)) + nv * (ap + 0.004)) @ Matrix(((1.0, 0.0, 0.0), (0.0, nv.z, nv.y), (0.0, -nv.y, nv.z))).to_4x4()
            lx = (x1 - x0) * 0.5
            # solid chamfered shade slab with beveled shoulder tapering slightly toward outer surface
            slab = prism([
                (-lx, octa(fw * 0.44, 0.014, 0.005, zo=0.002)),
                (-lx + 0.018, octa(fw * 0.46, 0.018, 0.007, zo=0.004)),
                (lx - 0.018, octa(fw * 0.46, 0.018, 0.007, zo=0.004)),
                (lx, octa(fw * 0.44, 0.014, 0.005, zo=0.002)),
            ])
            p.add('armor_%d_%d' % (ci, k), 'body', mat_c if (k % 2 == 0 or ci != 1) else 'mauve', moved(slab, M))

    # dark recessed monolithic course seam rings separating the armour courses
    for sx in (-0.32, 0.12):
        p.add('seam_ring_%.2f' % sx, 'body', 'dark', revolve([
            (sx - 0.016, r_main * 0.99), (sx - 0.016, r_main * 1.035),
            (sx + 0.016, r_main * 1.035), (sx + 0.016, r_main * 0.99),
        ], 8, closed=True, phase=ph))
    # midship machined obsidian collar + smoked violet observation/sensor ports on top & bottom flats
    p.add('collar_fore', 'body', 'mauve', revolve([
        (0.50, r_main * 0.98), (0.52, r_main * 1.06), (0.58, r_main * 1.04), (0.60, r_main * 0.94),
    ], 8, closed=True, phase=ph))
    for s in (1, -1):
        p.add('port_frame%d' % (s > 0), 'body', 'gunv', block(0.20, 0.42, 0.044, 0.010, 0.004, zo=s * (ap + 0.018)))
        p.add('port_glass%d' % (s > 0), 'body', 'esmoke', block(0.22, 0.40, 0.032, 0.007, 0.002, zo=s * (ap + 0.024)))

    # 3. Flush faceted obsidian stern attitude-vent collar + 4 recessed violet vernier slit channels hugging the body tightly
    # (issue 1943 finless pass: zero swept delta tail fins, zero overhang past the stern taper, strictly violet per R372)
    p.add('collar_aft', 'body', 'mauve', revolve([
        (-0.92, 0.214), (-0.895, 0.236), (-0.815, 0.258), (-0.775, 0.258),
        (-0.760, 0.244), (-0.820, 0.240), (-0.920, 0.210),
    ], 8, closed=True, phase=ph))
    p.add('collar_aft_ring', 'body', 'gunv', revolve([
        (-0.840, 0.240), (-0.835, 0.264), (-0.790, 0.264), (-0.785, 0.244),
    ], 8, closed=True, phase=ph))
    taper_slope = math.atan2(r_main - 0.190, (-0.82) - (X0 + 0.08))
    r_taper_mid = 0.190 + (r_main - 0.190) * ((-0.935 - (X0 + 0.08)) / ((-0.82) - (X0 + 0.08)))
    ap_taper_mid = r_taper_mid * math.cos(math.pi / 8.0)
    for k in range(4):
        ang = math.pi / 4.0 + k * math.pi / 2.0
        # full-radius aft diagonal vernier louver channel (-0.77 to -0.35, strictly inside the full-diameter aft section)
        M_ch = _radial_M(-0.56, ang, ap)
        p.add('vernier_floor%d' % k, 'body', 'dark',
              moved(block(-0.205, 0.205, 0.042, 0.007, 0.002, zo=0.001), M_ch))
        for sy in (1, -1):
            p.add('vernier_cheek%d_%d' % (k, sy > 0), 'body', 'gunv',
                  moved(prism([
                      (-0.215, octa(0.012, 0.008, 0.003, yo=sy * 0.044, zo=0.004)),
                      (-0.190, octa(0.016, 0.014, 0.005, yo=sy * 0.046, zo=0.008)),
                      (0.190, octa(0.016, 0.014, 0.005, yo=sy * 0.046, zo=0.008)),
                      (0.215, octa(0.012, 0.008, 0.003, yo=sy * 0.044, zo=0.004)),
                  ]), M_ch))
        # three machined obsidian cross-baffle septa forming a 4-slit vacuum attitude-vent louver array
        for si, sx in enumerate((-0.105, 0.0, 0.105)):
            p.add('vernier_septa%d_%d' % (k, si), 'body', 'shade2',
                  moved(block(sx - 0.012, sx + 0.012, 0.038, 0.007, 0.002, zo=0.012), M_ch))
        # razor-thin cold-violet vernier slit seated deep inside the recessed channel (strictly violet, R372)
        p.add('vernier_corona%d' % k, 'body', 'corona',
              moved(block(-0.185, 0.185, 0.0085, 0.0035, 0.001, zo=0.0075), M_ch))
        # flush faceted obsidian stern attitude-vent cowl hugging the tapered stern neck at exact slope angle
        M_tv = _radial_M(-0.935, ang, ap_taper_mid - 0.002, pitch=-taper_slope)
        p.add('stern_vent_hood%d' % k, 'body', 'gunv',
              moved(prism([
                  (-0.072, octa(0.032, 0.009, 0.004, zo=0.002)),
                  (-0.056, octa(0.038, 0.014, 0.005, zo=0.005)),
                  (0.058, octa(0.038, 0.014, 0.005, zo=0.005)),
                  (0.074, octa(0.030, 0.008, 0.003, zo=0.002)),
              ]), M_tv))
        p.add('stern_vent_bore%d' % k, 'body', 'dark',
              moved(block(-0.064, 0.034, 0.022, 0.006, 0.002, zo=0.012), M_tv))
        p.add('stern_vent_slit%d' % k, 'body', 'corona',
              moved(block(-0.054, 0.024, 0.0055, 0.0025, 0.001, zo=0.0165), M_tv))
    # four subtle flush obsidian taper ribs on the cardinal flats anchoring the stern collar to the eclipse bell
    for k in range(4):
        ang = k * math.pi / 2.0
        M_tr = _radial_M(-0.945, ang, ap_taper_mid - 0.003, pitch=-taper_slope)
        p.add('stern_rib%d' % k, 'body', 'shade2',
              moved(prism([
                  (-0.075, octa(0.014, 0.005, 0.002, zo=0.001)),
                  (-0.058, octa(0.018, 0.009, 0.003, zo=0.004)),
                  (0.058, octa(0.018, 0.009, 0.003, zo=0.004)),
                  (0.075, octa(0.014, 0.005, 0.002, zo=0.001)),
              ]), M_tr))

    # 4. Signature eclipsed-sun nose: sleek monolithic dart cowl, radial ribs, recessed matte-black disc, razor-thin violet corona
    p.add('nose_cowl', 'body', 'mauve', revolve([
        (0.84, 0.194), (0.86, 0.214), (1.02, 0.168), (1.128, 0.144), (1.128, 0.126), (1.02, 0.144), (0.84, 0.172),
    ], 8, closed=True, phase=ph))
    for k in range(4):
        a = k * math.pi / 2.0
        c0, s0 = math.cos(a), math.sin(a)
        p.add('nose_rib%d' % k, 'body', 'gunv',
              rod((0.60, 0.236 * c0, 0.236 * s0), (1.10, 0.146 * c0, 0.146 * s0), 0.011, n=6, r1=0.007))
    # closed watertight matte-black eclipse shade disc tucked inside the cowl mouth
    p.add('disc', 'body', 'dark', revolve([
        (1.02, 0.124), (1.105, 0.124), (1.128, 0.118), (1.132, 0.095),
    ], 24, cap0=True, cap1=True))
    # razor-thin cold-violet corona rim seated around the eclipse disc (reaches x = +1.148)
    p.add('ring', 'body', 'corona', revolve([
        (1.122, 0.126), (1.147, 0.126), (1.148, 0.138), (1.122, 0.140),
    ], 24, closed=True))

    # 5. Watertight ringed eclipse engine bell seated at the stern (pure violet engine_emission)
    _put_part(p, _eclipse_drive(0.188, 0.28, seg=16), 'drive_', Matrix.Translation((X0 + 0.018, 0.0, 0.0)))
    return p


MUNITIONS = {
    'voidsworn_torp': ('voidsworn', 'torp', sunward_torpedo),
    'corsair_rockets': ('corsair', 'rockets', hullbreaker_rocket),
    'chorus_bolt': ('chorus', 'bolt', chorus_bolt),
    'hegemony_torp': ('hegemony', 'torp', hegemony_torpedo),
    'chorus_torp': ('chorus', 'torp', chorus_torpedo),
    'deathless_torp': ('deathless', 'torp', deathless_torpedo),
}
# the variant the game uses (VT-A, KR-B from issue 1379; chorus_bolt from issue 1877; HT-C, CT-A, ET-A picked by Ryan for issue 1943)
PICK = {
    'voidsworn_torp': 'A',
    'corsair_rockets': 'B',
    'chorus_bolt': 'A',
    'hegemony_torp': 'C',
    'chorus_torp': 'A',
    'deathless_torp': 'A',
}
OUT_GAME = os.path.join(REPO, 'godot', 'fx', 'munition_bodies')



def old_casing():
    """the code casing being replaced (fx_weapons.gd _casing, torpedo colours), for the before picture"""
    p = Part('old')
    prof = [[-1.15, 0.12], [-1.02, 0.24], [-0.75, 0.29], [0.38, 0.29], [0.70, 0.21], [1.12, 0.025], [1.15, 0.0]]
    p.add('body', 'body', 'old_body', revolve([tuple(q) for q in prof], 8))
    p.add('band', 'body', 'old_band', revolve([(-0.75, 0.292), (0.38, 0.292)], 8))
    fins = []
    for i in range(4):
        rad = Vector((0, math.cos(i * math.pi / 2), math.sin(i * math.pi / 2)))
        a, b, c = Vector((-0.95, 0, 0)) + rad * 0.23, Vector((-0.90, 0, 0)) + rad * 0.63, Vector((-0.20, 0, 0)) + rad * 0.23
        fins.append(([tuple(a), tuple(b), tuple(c)], [(0, 1, 2)]))
    p.add('fins', 'body', 'old_fin', VS._join(fins))
    return p


MATS['old_body'] = ((0.14, 0.13, 0.12), 0)
MATS['old_band'] = ((0.34, 0.29, 0.21), 0)
MATS['old_fin'] = ((0.40, 0.36, 0.29), 0)


# ------------------------------------------------------------------------------------------------- Blender side
def _mat(bpy, name):
    m = bpy.data.materials.get(name)
    if m:
        return m
    rgb, em = MATS[name]
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes['Principled BSDF']
    b.inputs['Base Color'].default_value = (*rgb, 1)
    b.inputs['Roughness'].default_value = 0.62
    if name in CHORUS_MATS:
        b.inputs['Metallic'].default_value = 0.0
    else:
        b.inputs['Metallic'].default_value = 0.35 if name in METAL else 0.12
    if em:
        b.inputs['Emission Color'].default_value = (*rgb, 1)
        b.inputs['Emission Strength'].default_value = em
    return m


def _job(cname):
    """the paint stack's job for a piece: the body is hull (one atlas), the drive and the fittings are parts;
    bandseam_N and band_N keep one hull object each for hegemony/stack.py module_bands(), and panels_ keeps its tag
    for hegemony/stack.py authored_panel_mesh()"""
    for pre, kind in (('drive_', 'engine'), ('boost_', 'engine'), ('vent', 'vent'), ('barb', 'spine'), ('spur', 'spine')):
        if cname.startswith(pre):
            return 'part', kind, pre.rstrip('_')
    for pre in ('bandseam_', 'band_'):
        if cname.startswith(pre):
            return 'hull', '', pre + cname[len(pre):].split('_')[0]
    if cname.startswith('panels_'):
        return 'hull', '', 'panels'
    return 'hull', '', 'body'


def _clean_mesh(me):
    """weld coincident vertices within 1e-5, remove degenerate faces, and make every face normal point outward"""
    bm = bmesh.new()
    bm.from_mesh(me)
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-5)
    bmesh.ops.dissolve_degenerate(bm, edges=bm.edges, dist=1e-6)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(me)
    bm.free()
    me.validate()
    me.update()


def _stamp_chorus_attrs(ob):
    """stamp kit-driven scute_* attributes on Chorus carapace lobes so chorus/stack.py _satin_scutes separates calcified
    horn crests, darker overlapping shields, and damp recessed roots without relying on flat paint"""
    import numpy as np
    me = ob.data
    n = len(me.vertices)
    if n == 0:
        return
    coords = np.array([(v.co.x, v.co.y, v.co.z) for v in me.vertices], dtype=np.float32)
    r = np.hypot(coords[:, 1], coords[:, 2])
    r_lo, r_hi = float(r.min()), float(r.max())
    r_span = max(r_hi - r_lo, 1e-4)
    crest = np.clip((r - r_lo) / r_span, 0.0, 1.0)
    # alternating longitudinal tone steps across the 4 shingled courses along X
    tone = 0.25 + 0.55 * (0.5 + 0.5 * np.sin(coords[:, 0] * 7.5 + np.arctan2(coords[:, 2], coords[:, 1]) * 1.5))
    progress = np.clip(0.5 + 0.5 * np.cos(coords[:, 0] * 6.2), 0.0, 1.0)
    damp = np.clip(1.0 - crest * 1.15, 0.0, 1.0)
    vals = {
        'scute_plate': np.ones(n, dtype=np.float32),
        'scute_ridge': np.power(crest, 1.35).astype(np.float32),
        'scute_seam': np.clip((0.28 - crest) / 0.28, 0.0, 1.0).astype(np.float32),
        'scute_damp': damp.astype(np.float32),
        'scute_tone': tone.astype(np.float32),
        'scute_progress': progress.astype(np.float32),
        'scute_pore': np.zeros(n, dtype=np.float32),
        'scute_bio': np.zeros(n, dtype=np.float32),
        'scute_sac_skin': np.zeros(n, dtype=np.float32),
        'scute_sac_mouth': np.zeros(n, dtype=np.float32),
    }
    for aname, arr in vals.items():
        at = me.attributes.get(aname) or me.attributes.new(aname, 'FLOAT', 'POINT')
        at.data.foreach_set('value', arr)


def _stamp_eclipse_frame(ob):
    """stamp ps_frame = (along, around, 1) in body lengths so eclipse/stack.py Gatehouse r20 brushes cleanly along the dart"""
    import numpy as np
    me = ob.data
    n = len(me.vertices)
    if n == 0:
        return
    at = me.attributes.get('ps_frame') or me.attributes.new('ps_frame', 'FLOAT_VECTOR', 'POINT')
    out = np.zeros((n, 3), dtype=np.float32)
    for i, v in enumerate(me.vertices):
        ang = math.atan2(v.co.z, v.co.y)
        r = math.hypot(v.co.y, v.co.z)
        out[i] = (v.co.x / L, (ang * max(r, 0.15)) / L, 1.0)
    at.data.foreach_set('vector', out.ravel())


def to_blender(bpy, part, name, at=(0, 0, 0)):
    """one object per (job, material), parented to an empty named after the munition; role, part_kind and grp as the build
    sheets stamp them (tools/blender/build_sheets/kit.py), so the faction paint stack paints it as it paints a ship"""
    root = bpy.data.objects.new(name, None)
    bpy.context.scene.collection.objects.link(root)
    root.location = at
    by = {}
    for c in part.comps:
        role, kind, grp = _job(c['name'])
        V, F = by.setdefault((role, kind, grp, c['mat']), ([], []))
        o = len(V); V.extend(tuple(v) for v in c['verts']); F.extend(tuple(i + o for i in f) for f in c['faces'])
    for (role, kind, grp, m), (V, F) in by.items():
        nm = '%s_%s_%s' % (name, grp, m)
        me = bpy.data.meshes.new(nm); me.from_pydata(V, [], F)
        _clean_mesh(me)
        for poly in me.polygons:
            poly.use_smooth = name in SMOOTH     # grown parts are smooth shaded, as the Chorus kit's (parts.SMOOTH)
        ob = bpy.data.objects.new(nm, me); ob.data.materials.append(_mat(bpy, m))
        ob['role'] = role; ob['grp'] = grp
        if kind:
            ob['part_kind'] = kind
        if name == 'chorus_torp' and m == 'carapace':
            _stamp_chorus_attrs(ob)
        elif name == 'deathless_torp' and role == 'hull' and m not in ('corona', 'ecore', 'lens'):
            _stamp_eclipse_frame(ob)
        bpy.context.scene.collection.objects.link(ob); ob.parent = root
    return root


STACKS = {
    'voidsworn': 'voidsworn',
    'corsair': 'hullbreakers',
    'chorus': 'chorus',
    'hegemony': 'hegemony',
    'deathless': 'eclipse',
}
# Ryan, Nov 20 (PC run 1379c): the Sunward torpedo read near black in game ("Brighten"). A torpedo is a few pixels on the board,
# so dark hull finishes can take a gentle lift on the baked albedo (the ships keep theirs). 1.0 = the ship finish as baked.
# Keep Ryan's Nov 20 (PC run 1379c) brightness lift of 2.3 for Sunward VT-A so dark forged iron reads on the board.
LIFT = {'voidsworn': 2.3, 'corsair': 1.15, 'chorus': 1.0, 'hegemony': 1.0, 'deathless': 1.12}
KEEP = ('oath',)      # painted marks the stack has no zone for: kept as their own flat material (the frost-white oath band)
SMOOTH = ('chorus_bolt', 'chorus_torp')
RES = {'chorus_bolt': 1024, 'hegemony_torp': 512, 'chorus_torp': 512, 'deathless_torp': 512}


def lift(bpy, cell, k):
    """brighten the baked albedo atlases of one munition by k (alpha kept), in place, so the glb export carries it"""
    if abs(k - 1.0) < 1e-6:
        return
    import numpy as np
    for im in bpy.data.images:
        if im.name.startswith(cell) and 'albedo' in im.name:
            a = np.empty(len(im.pixels), np.float32); im.pixels.foreach_get(a)
            a = a.reshape(-1, 4); a[:, :3] = np.clip(a[:, :3] * k, 0, 1)
            if im.packed_file is not None:
                im.unpack(method='REMOVE')
            im.pixels.foreach_set(a.ravel()); im.update()
            if im.filepath_raw:
                im.save()
            im.pack()          # unpack + save + pack refreshes packed_file.data so glTF AUTO exports the lifted pixels
            print('[munitions] lifted', im.name, k)


def _occlusion_group(bpy):
    ng = bpy.data.node_groups.get('glTF Material Output')
    if ng is None:
        ng = bpy.data.node_groups.new('glTF Material Output', 'ShaderNodeTree')
        ng.interface.new_socket('Occlusion', in_out='INPUT', socket_type='NodeSocketFloat')
    return ng


def _wire_gltf_materials(bpy, root, fac):
    """wire the baked ORM R channel into glTF Material Output Occlusion, and for Chorus enforce metallicFactor = 0.0
    strictly on every material (zero metal anywhere on bio-munitions)"""
    seen = set()
    for o in root.children:
        for sl in o.material_slots:
            m = sl.material
            if m is None or m.name in seen or not m.use_nodes:
                continue
            seen.add(m.name)
            nt = m.node_tree
            bs = nt.nodes.get('Principled BSDF')
            sep = next((n for n in nt.nodes if n.type == 'SEPARATE_COLOR'), None)
            if sep is not None and not any(n.type == 'GROUP' for n in nt.nodes):
                g = nt.nodes.new('ShaderNodeGroup')
                g.node_tree = _occlusion_group(bpy)
                nt.links.new(sep.outputs[0], g.inputs['Occlusion'])
            if fac == 'chorus' and bs is not None and not bs.inputs['Metallic'].is_linked:
                # flat/untextured Chorus materials get metallicFactor = 0.0 directly; ORM-mapped materials keep Metallic linked
                # so Blender exports the baked lossless ORM PNG untouched (B_max = 0) and _postprocess_glb sets metallicFactor = 0.0
                bs.inputs['Metallic'].default_value = 0.0


def _force_cpu(sc):
    sc.cycles.device = 'CPU'
    try:
        prefs = bpy.context.preferences.addons['cycles'].preferences
        prefs.compute_device_type = 'NONE'
    except (AttributeError, KeyError):
        pass
    print('Cycles device: CPU (pure CPU mode)', flush=True)
    return 'CPU'


def paint(bpy, root, fac, cell, out, res=512, samples=8, cpu_only=False):
    """the faction's paint stack (tools/blender/kits/<kit>/stack.py through kits/shared/paint_stack.py), as a ship's stage 5:
    masks from the munition's own geometry, the faction's procedural layers, trim sheet and decals, baked to small atlases"""
    kitn = STACKS[fac]
    sys.path.insert(0, os.path.join(REPO, 'tools', 'blender', 'r209'))
    S = kit(kitn, 'stack.py')
    size = L
    if hasattr(S, 'CRAFT_SIZE'):
        # the Hullbreaker stack's craft sizes (patches, rivets, scuffs): a munition is craft-sized on the board. The stack
        # reads the length again from the scene during the bake, so the scene carries the craft length too.
        size = min(L, S.CRAFT_SIZE['max_length'])
    bpy.context.scene['r209_length_world'] = size
    if hasattr(S, 'configure_size'):
        S.configure_size(size)
    S.RUNNING_LIGHTS = None   # a munition carries no running lights
    # Keep hull marker lights on their own flat glow materials so fx_weapons.gd _dark_nozzle toggles ONLY the stern drive
    # during launch push-out, and keep Eclipse engine rings strictly pure cold violet (R372: zero warm gold accent mix).
    if fac == 'hegemony' and hasattr(S, 'ENGINE_GLOW'):
        S.ENGINE_GLOW = dict(S.ENGINE_GLOW, extra_zones=())
    elif fac == 'deathless' and hasattr(S, 'ENGINE_GLOW'):
        S.ENGINE_GLOW = dict(S.ENGINE_GLOW, extra_zones=(), accent=(0.0, 0.0), pale=0.0, norm=0.72, gap_dark=0.45, strength=1.8)
    elif fac == 'chorus' and cell == 'chorus_torp':
        # Give the Chorus seed pod's stern pulse-vent its own murky amber-olive baked engine_emission (metal = 0.0) so
        # fx_weapons.gd _dark_nozzle darkens the drive before ignition while the hull's amber-olive veins stay softly lit.
        S.ENGINE_GLOW = dict(
            kind='engine', zones=('bile',), disc=('bile',), plug=(), extra_zones=(), res_frac=0.5,
            core_reach=(0.55, 0.65), lining_gain=0.55, lining_falloff=1.1, hotspot_scale=60.0, hotspot=(0.42, 0.70),
            hotspot_gain=0.22, streaks=8.0, soot=(0.58, 0.78), soot_gain=0.16, bright=(0.94, 1.0), hue_shift=0.0,
            strength=1.35, base=(0.035, 0.022, 0.008),
            ramp=[(0.0, (0.06, 0.035, 0.006)), (0.32, (0.26, 0.19, 0.024)), (0.68, (0.48, 0.37, 0.048)), (1.0, (0.62, 0.48, 0.058))],
        )
    os.makedirs(out, exist_ok=True)
    import paint_stack as PS
    old_cfg = PS.configure_cycles_device
    if cpu_only:
        PS.configure_cycles_device = _force_cpu
    kept = [o for o in root.children if o.data.materials and o.data.materials[0].name in KEEP]
    for o in kept:
        bpy.context.scene.collection.objects.unlink(o)
    try:
        info = PS.run(S, out, cell, res, res, samples)
    finally:
        PS.configure_cycles_device = old_cfg
    lift(bpy, cell, LIFT.get(fac, 1.0))
    for o in kept:
        bpy.context.scene.collection.objects.link(o)
    # Mark Chorus engine glow authored_look + zero metal and Eclipse/Hegemony glow extras cleanly
    for o in root.children:
        for sl in o.material_slots:
            m = sl.material
            if m is None:
                continue
            if fac == 'chorus' and m.name == 'p3_glow':
                m['authored_look'] = 1
                m['ps_glow'] = 1
                m['rim_soft'] = 1
            elif fac == 'deathless' and m.name in ('p3_glow', 'p3_corona_hull'):
                m['authored_look'] = 1
                if m.name == 'p3_corona_hull' and m.use_nodes:
                    bs = m.node_tree.nodes.get('Principled BSDF')
                    if bs is not None:
                        # Rich saturated electric Eclipse violet (R372: crisp violet under AgX, never bleached pale lilac)
                        bs.inputs['Base Color'].default_value = (0.10, 0.04, 0.20, 1.0)
                        bs.inputs['Emission Color'].default_value = (0.46, 0.15, 1.0, 1.0)
                        bs.inputs['Emission Strength'].default_value = 1.45
                elif m.name == 'p3_glow' and m.use_nodes:
                    # Tint baked stern engine ring toward saturated electric violet so it reads violet rather than pale grey
                    bs = m.node_tree.nodes.get('Principled BSDF')
                    if bs is not None:
                        for lk in list(bs.inputs['Emission Color'].links):
                            if lk.from_node.type == 'TEX_IMAGE' and lk.from_node.image is not None:
                                im = lk.from_node.image
                                import numpy as np
                                a = np.empty(len(im.pixels), np.float32); im.pixels.foreach_get(a)
                                a = a.reshape(-1, 4)
                                lum = np.max(a[:, :3], axis=1, keepdims=True)
                                a[:, 0] = np.clip(lum[:, 0] * 0.56, 0.0, 1.0)
                                a[:, 1] = np.clip(lum[:, 0] * 0.20, 0.0, 1.0)
                                a[:, 2] = np.clip(lum[:, 0] * 1.00, 0.0, 1.0)
                                if im.packed_file is not None:
                                    im.unpack(method='REMOVE')
                                im.pixels.foreach_set(a.ravel()); im.update()
                                if im.filepath_raw:
                                    im.save()
                                im.pack()
    _wire_gltf_materials(bpy, root, fac)
    return info


def _audit_contacts(verts, triangles, code):
    """Joined material meshes can hide loose pieces. Connect actual intersecting
    triangles as well as shared vertices, then require one connected assembly."""
    from collections import Counter, defaultdict
    from mathutils.bvhtree import BVHTree

    parent = list(range(len(verts)))

    def find(i):
        while parent[i] != i:
            parent[i] = parent[parent[i]]
            i = parent[i]
        return i

    def join(i, j):
        parent[find(i)] = find(j)

    for a, b, c in triangles:
        join(a, b)
        join(a, c)
    shells = defaultdict(list)
    for tri in triangles:
        shells[find(tri[0])].append(tri)
    tree = BVHTree.FromPolygons(verts, triangles, all_triangles=True)
    for i, j in tree.overlap(tree):
        join(triangles[i][0], triangles[j][0])
    # A fully buried detail has no crossing triangles. For a closed outward
    # shell the first ray hit from inside is an exit, even in a hollow ring.
    direction = Vector((0.31, 0.73, 0.61)).normalized()
    for idx, faces in shells.items():
        points = [verts[i] for face in faces for i in face]
        bounds = [(min(axis), max(axis)) for axis in zip(*points)]
        shell = None
        for other in shells:
            if find(idx) == find(other):
                continue
            if not all(lo <= x <= hi for x, (lo, hi) in zip(verts[other], bounds)):
                continue
            if shell is None:
                shell = BVHTree.FromPolygons(verts, faces, all_triangles=True)
            _, normal, _, distance = shell.ray_cast(verts[other], direction)
            if normal is not None and (distance == 0.0 or normal.dot(direction) > 0):
                join(idx, other)
    groups = Counter(find(t[0]) for t in triangles)
    if len(groups) != 1:
        loose = [(size, tuple(round(x, 5) for x in verts[idx])) for idx, size in groups.most_common()[1:]]
        raise RuntimeError('%s: %d detached groups (triangles, sample vertex): %s' % (code, len(loose), loose))


def audit_scene(bpy, root, code):
    """verify clean watertight manifold geometry, positive signed volume (outward normals), and casing-frame bounds"""
    bpy.context.view_layer.update()
    pts = []
    verts, triangles = [], []
    non_manifold = 0
    zero_faces = 0
    inverted = 0
    tris = 0
    for o in root.children:
        if o.type != 'MESH':
            continue
        pts.extend(o.matrix_world @ Vector(c) for c in o.bound_box)
        start = len(verts)
        verts.extend(o.matrix_world @ v.co for v in o.data.vertices)
        triangles.extend(tuple(start + i for i in tri.vertices) for tri in o.data.loop_triangles)
        bm = bmesh.new()
        bm.from_mesh(o.data)
        nm = sum(1 for e in bm.edges if not e.is_manifold)
        zf = sum(1 for f in bm.faces if f.calc_area() < 1e-10)
        vol = bm.calc_volume(signed=True)
        non_manifold += nm
        zero_faces += zf
        if vol <= 0.0:
            inverted += 1
            print('[munitions] WARN inverted/zero volume on', o.name, vol)
        if nm:
            print('[munitions] WARN non-manifold edges on', o.name, nm)
        tris += sum(max(1, len(f.verts) - 2) for f in bm.faces)
        bm.free()
    lo = Vector((min(p.x for p in pts), min(p.y for p in pts), min(p.z for p in pts)))
    hi = Vector((max(p.x for p in pts), max(p.y for p in pts), max(p.z for p in pts)))
    sz = hi - lo
    ok = (non_manifold == 0 and zero_faces == 0 and inverted == 0
          and 2.1 < sz.x < 2.5 and hi.x > 1.0 and lo.x < -1.0 and sz.y < 1.0 and sz.z < 1.0)
    rep = dict(code=code, tris=tris, non_manifold=non_manifold, zero_faces=zero_faces, inverted=inverted,
               bounds_x=[round(lo.x, 3), round(hi.x, 3)], size=[round(sz.x, 3), round(sz.y, 3), round(sz.z, 3)], ok=ok)
    if ok and code in ('voidsworn_torp', 'corsair_rockets', 'chorus_torp', 'chorus_bolt'):
        _audit_contacts(verts, triangles, code)
        rep['detached'] = 0
    print('[munitions] audit_scene', rep, flush=True)
    if not ok:
        raise RuntimeError('scene audit failed for %s: %s' % (code, rep))
    return rep


def audit_glb(path, fac):
    """verify valid GLB, lossless PNG data maps (tools/recipe/lossless_maps.py), Chorus metal=0, and Eclipse violet-only emission"""
    import io
    import json
    import struct
    sys.path.insert(0, os.path.join(REPO, 'tools', 'recipe'))
    import lossless_maps as LM
    raw = open(path, 'rb').read()
    magic, ver, length = struct.unpack('<4sII', raw[:12])
    if magic != b'glTF' or ver != 2 or length != len(raw):
        raise RuntimeError('invalid GLB header: %s' % path)
    jlen, jtype = struct.unpack('<I4s', raw[12:20])
    if jtype != b'JSON':
        raise RuntimeError('missing JSON chunk: %s' % path)
    g = json.loads(raw[20:20 + jlen].decode('utf-8'))
    boff = 20 + jlen
    blen, btype = struct.unpack('<I4s', raw[boff:boff + 8])
    if btype != b'BIN\0':
        raise RuntimeError('missing BIN chunk: %s' % path)
    blob = raw[boff + 8:boff + 8 + blen]
    probs, _, rows = LM.glb_problems(g, blob, os.path.dirname(path), os.path.basename(path))
    if probs:
        raise RuntimeError('lossless map audit failed on %s: %s' % (path, '; '.join(probs)))
    # binary welded-position mesh manifold check across all meshes/primitives (catches open boundaries across material splits)
    from collections import Counter

    def _read_acc(acc_idx):
        acc = g['accessors'][acc_idx]
        bv = g['bufferViews'][acc['bufferView']]
        off = bv.get('byteOffset', 0) + acc.get('byteOffset', 0)
        ct = acc['componentType']
        fmt_c = {5121: 'B', 5123: 'H', 5125: 'I', 5126: 'f'}[ct]
        sz_c = {5121: 1, 5123: 2, 5125: 4, 5126: 4}[ct]
        ncomp = {'SCALAR': 1, 'VEC2': 2, 'VEC3': 3, 'VEC4': 4}[acc['type']]
        stride = bv.get('byteStride', sz_c * ncomp)
        out = []
        for idx_i in range(acc['count']):
            vals = struct.unpack_from('<' + fmt_c * ncomp, blob, off + idx_i * stride)
            out.append(vals[0] if ncomp == 1 else vals)
        return out

    pos_map = {}

    def _vid(pt):
        k = (round(pt[0] * 10000), round(pt[1] * 10000), round(pt[2] * 10000))
        if k not in pos_map:
            pos_map[k] = len(pos_map)
        return pos_map[k]

    w_edges = Counter()
    for mesh in g.get('meshes', []):
        for prim in mesh.get('primitives', []):
            pos = _read_acc(prim['attributes']['POSITION'])
            inds = _read_acc(prim['indices']) if 'indices' in prim else list(range(len(pos)))
            for t_i in range(0, len(inds), 3):
                a, b, c = _vid(pos[inds[t_i]]), _vid(pos[inds[t_i + 1]]), _vid(pos[inds[t_i + 2]])
                if a == b or b == c or c == a:
                    continue
                for u, v in ((a, b), (b, c), (c, a)):
                    e = (u, v) if u < v else (v, u)
                    w_edges[e] += 1
    boundary_edges = sum(1 for cnt in w_edges.values() if cnt == 1)
    non_manifold_gt2 = sum(1 for cnt in w_edges.values() if cnt > 2)
    if boundary_edges > 0 or non_manifold_gt2 > 0:
        raise RuntimeError('welded GLB mesh audit failed on %s: boundary_edges=%d non_manifold_gt2=%d' % (
            path, boundary_edges, non_manifold_gt2))
    # check per-faction PBR & emission invariants on real pixels
    from PIL import Image
    import numpy as np

    def _img_arr(img_idx):
        im = g['images'][img_idx]
        bv = g['bufferViews'][im['bufferView']]
        o = bv.get('byteOffset', 0)
        return np.asarray(Image.open(io.BytesIO(blob[o:o + bv['byteLength']])).convert('RGB'), dtype=np.float32) / 255.0

    roles = LM.image_roles(g)
    if fac == 'chorus':
        for m in g.get('materials', []):
            pbr = m.get('pbrMetallicRoughness', {})
            mf = pbr.get('metallicFactor', 1.0)
            if mf != 0.0:
                raise RuntimeError('Chorus material %s has metallicFactor=%s (must be 0.0)' % (m.get('name'), mf))
        for idx, rset in roles.items():
            if 'orm' in rset:
                arr = _img_arr(idx)
                bmax = float(arr[..., 2].max())
                if bmax != 0.0:
                    raise RuntimeError('Chorus ORM image %d has non-zero metal channel max=%.4f' % (idx, bmax))
    if fac == 'deathless':
        for m in g.get('materials', []):
            ef = m.get('emissiveFactor') or [0.0, 0.0, 0.0]
            etex = m.get('emissiveTexture')
            if etex is not None:
                src = g['textures'][etex['index']]['source']
                arr = _img_arr(src)
                lit = arr.max(axis=2) > 0.05
                if lit.any():
                    px = arr[lit]
                    # strictly violet: blue > red, blue > green, and never green (g > r) or orange (r > b)
                    bad_orange = int((px[:, 0] > px[:, 2] + 0.01).sum())
                    bad_green = int((px[:, 1] > px[:, 0] + 0.01).sum())
                    if bad_orange or bad_green:
                        raise RuntimeError('Eclipse emissive texture on %s has non-violet pixels (orange=%d, green=%d)' % (
                            m.get('name'), bad_orange, bad_green))
            elif max(ef) > 0.01:
                if ef[0] > ef[2] + 0.01 or ef[1] > ef[0] + 0.01 or ef[1] > ef[2] + 0.01:
                    raise RuntimeError('Eclipse material %s has non-violet emissiveFactor=%s' % (m.get('name'), ef))
    if fac == 'hegemony':
        for m in g.get('materials', []):
            ef = m.get('emissiveFactor') or [0.0, 0.0, 0.0]
            etex = m.get('emissiveTexture')
            if etex is not None:
                src = g['textures'][etex['index']]['source']
                arr = _img_arr(src)
                lit = arr.max(axis=2) > 0.05
                if lit.any():
                    px = arr[lit]
                    bad_warm = int((px[:, 0] > px[:, 2] + 0.02).sum())
                    if bad_warm:
                        raise RuntimeError('Hegemony emissive texture on %s has warm pixels (%d)' % (m.get('name'), bad_warm))
            elif max(ef) > 0.01 and ef[0] > ef[2] + 0.02:
                raise RuntimeError('Hegemony material %s has warm emissiveFactor=%s' % (m.get('name'), ef))
    print('[munitions] audit_glb PASS', os.path.basename(path), 'bytes', len(raw),
          'welded_boundary=%d' % boundary_edges, 'welded_non_manifold=%d' % non_manifold_gt2,
          'data_maps', [(r['map'], r['format']) for r in rows], flush=True)


def _postprocess_glb(path, fac, compress_color=True):
    """finalize an exported GLB: enforce Chorus metallicFactor = 0.0 on every material while keeping baked lossless PNG ORM/normal
    data maps untouched, and optionally JPEG-encode (q=92) only non-data color/emission maps to match tools/recipe/export7.py"""
    import io
    import json
    import struct
    from PIL import Image
    sys.path.insert(0, os.path.join(REPO, 'tools', 'recipe'))
    import lossless_maps as LM
    raw = open(path, 'rb').read()
    magic, ver, _ = struct.unpack('<4sII', raw[:12])
    if magic != b'glTF' or ver != 2:
        raise RuntimeError('invalid GLB header before postprocess: %s' % path)
    jlen, jtype = struct.unpack('<I4s', raw[12:20])
    g = json.loads(raw[20:20 + jlen].decode('utf-8'))
    boff = 20 + jlen
    blen, btype = struct.unpack('<I4s', raw[boff:boff + 8])
    blob = raw[boff + 8:boff + 8 + blen]
    changed = False
    if fac == 'chorus':
        for m in g.get('materials', []):
            pbr = m.setdefault('pbrMetallicRoughness', {})
            if pbr.get('metallicFactor', 1.0) != 0.0:
                pbr['metallicFactor'] = 0.0
                changed = True
    replaced_bvs = {}
    if compress_color:
        # Keep normal, ORM, occlusion AND emissive maps lossless PNG (prevents JPEG 4:2:0 chroma ringing on tight violet/blue
        # emission edges); only baseColor maps are JPEG-encoded (q=92).
        keep_png = set(LM.image_roles(g).keys())
        for m in g.get('materials', []):
            etex = m.get('emissiveTexture')
            if etex is not None and 'index' in etex:
                t = g.get('textures', [])[etex['index']]
                if 'source' in t:
                    keep_png.add(t['source'])
        for idx, im in enumerate(g.get('images', [])):
            if idx in keep_png or 'bufferView' not in im:
                continue
            bv_idx = im['bufferView']
            bv = g['bufferViews'][bv_idx]
            o = bv.get('byteOffset', 0)
            src_bytes = blob[o:o + bv['byteLength']]
            if src_bytes[:8] != b'\x89PNG\r\n\x1a\n':
                continue
            buf = io.BytesIO()
            Image.open(io.BytesIO(src_bytes)).convert('RGB').save(buf, 'JPEG', quality=92)
            jpg_bytes = buf.getvalue()
            if len(jpg_bytes) < len(src_bytes):
                replaced_bvs[bv_idx] = jpg_bytes
                im['mimeType'] = 'image/jpeg'
                changed = True
    if not changed:
        return
    if replaced_bvs:
        new_blob = bytearray()
        for bv_idx, bv in enumerate(g.get('bufferViews', [])):
            pad = (-len(new_blob)) % 4
            if pad:
                new_blob.extend(b'\0' * pad)
            if bv_idx in replaced_bvs:
                chunk = replaced_bvs[bv_idx]
            else:
                o = bv.get('byteOffset', 0)
                chunk = blob[o:o + bv['byteLength']]
            bv['byteOffset'] = len(new_blob)
            bv['byteLength'] = len(chunk)
            new_blob.extend(chunk)
        blob = bytes(new_blob)
        g['buffers'][0]['byteLength'] = len(blob)
    js = json.dumps(g, separators=(',', ':')).encode('utf-8')
    js += b' ' * (-len(js) % 4)
    blob_padded = blob + b'\0' * (-len(blob) % 4)
    with open(path, 'wb') as f:
        f.write(struct.pack('<4sII', b'glTF', 2, 12 + 8 + len(js) + 8 + len(blob_padded)))
        f.write(struct.pack('<I4s', len(js), b'JSON'))
        f.write(js)
        f.write(struct.pack('<I4s', len(blob_padded), b'BIN\0'))
        f.write(blob_padded)


def _export_glb(bpy, root, path, fac):
    bpy.ops.object.select_all(action='DESELECT')
    for o in [root] + list(root.children):
        o.select_set(True)
    # AUTO preserves packed PNG maps losslessly (normal, ORM, occlusion).
    bpy.ops.export_scene.gltf(filepath=path, use_selection=True, export_format='GLB',
                              export_apply=True, export_yup=True, export_extras=True,
                              export_image_format='AUTO')
    _postprocess_glb(path, fac, compress_color=True)


def main():
    import bpy
    import shutil
    import tempfile
    argv = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else sys.argv[1:]
    cpu_only = os.environ.get('MUNITIONS_CPU') == '1'
    only = None
    paint_root = None
    pos = []
    i = 0
    while i < len(argv):
        a = argv[i]
        if a == '--cpu':
            cpu_only = True
        elif a == '--only' and i + 1 < len(argv):
            only = [x.strip() for x in argv[i + 1].split(',') if x.strip()]
            i += 1
        elif a == '--paint-dir' and i + 1 < len(argv):
            paint_root = argv[i + 1]
            i += 1
        else:
            pos.append(a)
        i += 1
    out = pos[0] if len(pos) > 0 else OUT_GAME
    mode = pos[1] if len(pos) > 1 else 'export'
    os.makedirs(out, exist_ok=True)
    bpy.ops.wm.read_factory_settings(use_empty=True)
    if mode == 'review':
        rows = [('old', old_casing(), 'before: code casing')]
        for v in ('A', 'B'):
            rows.append(('VT-%s' % v, sunward_torpedo(v), 'Sunward VT-%s' % v))
        for v in ('A', 'B'):
            rows.append(('KR-%s' % v, hullbreaker_rocket(v), 'Hullbreaker KR-%s' % v))
        rows.append(('HT-C', hegemony_torpedo('C'), 'Directorate HT-C'))
        rows.append(('CT-A', chorus_torpedo('A'), 'Chorus CT-A'))
        rows.append(('ET-A', deathless_torpedo('A'), 'Eclipse ET-A'))
        for i, (nm, pt, _) in enumerate(rows):
            to_blender(bpy, pt, nm, at=(0, 0, 0))
        import json
        json.dump([[nm, lab] for nm, _, lab in rows], open(os.path.join(out, 'rows.json'), 'w'))
        bpy.ops.wm.save_as_mainfile(filepath=os.path.join(out, 'munitions_review.blend'))
    else:
        if only:
            targets = []
            for tok in only:
                if tok in MUNITIONS:
                    if tok not in targets:
                        targets.append(tok)
                else:
                    matched = [k for k, (fac_k, _, _) in MUNITIONS.items() if fac_k == tok]
                    if not matched:
                        raise KeyError('unknown --only munition or faction: %s' % tok)
                    for m_k in matched:
                        if m_k not in targets:
                            targets.append(m_k)
        else:
            targets = list(MUNITIONS.keys())
        tmp_paint = None
        if paint_root is None and os.path.normcase(os.path.abspath(out)) == os.path.normcase(os.path.abspath(OUT_GAME)):
            tmp_paint = tempfile.mkdtemp(prefix='voidsworn_munitions_paint_')
            paint_root = tmp_paint
        try:
            for code in targets:
                fac, lk, fn = MUNITIONS[code]
                bpy.ops.wm.read_factory_settings(use_empty=True)
                v = PICK[code]
                root = to_blender(bpy, fn(v), code)
                audit_scene(bpy, root, code)
                if mode != 'flat':
                    pdir = os.path.join(paint_root if paint_root else os.path.join(out, '_paint'), code)
                    paint(bpy, root, fac, code, pdir, res=RES.get(code, 512), cpu_only=cpu_only)
                glb_path = os.path.join(out, code + '.glb')
                _export_glb(bpy, root, glb_path, fac)
                if mode != 'flat':
                    audit_glb(glb_path, fac)
                print('[munitions] wrote', code, v, flush=True)
        finally:
            if tmp_paint is not None:
                shutil.rmtree(tmp_paint, ignore_errors=True)


if __name__ == '__main__':
    main()
