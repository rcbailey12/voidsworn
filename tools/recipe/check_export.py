# Ship recipe, stage 7: check a written ship folder (plain Python with numpy; no Blender). It reads the glb back the way the game
# will, and FAILS the export (exit code 1) when:
#   - a weapon slot of the ship's Godot weapon list has no hard point (hp_w<slot>_<weapon>_<arc>_<n>), or a weapon hard point
#     names a slot, weapon or arc the rules do not have;
#   - a hard point lies farther from the ship's mesh than TOL (tol, default 0.012, times the ship's length: the x extent of its
#     mesh box); hp_core must lie inside the hull's box. An engine point farther than TOL passes only as the centre of an
#     open bell (open_bell: the rim on its exit plane at extras.radius all round, a throat upstream, a clear exhaust path).
#     check_engine_openings requires that proof even when the glow point happens to be near metal. A fixed forward torpedo
#     point marked launch_along_bore farther than TOL passes only as the centre of an open bore (open_bore, issue 3752: by
#     faces, the mouth wall at the recorded radius all round, its lip on the exit plane, a closed back, and the faction's drawn
#     torpedo seated on the point and slid out along the bore meeting no face).
#   - a weapon rests aimed backward, a port mount sits on the starboard side or the other way round, a forward weapon does not
#     point forward, an engine exit does not point aft;
#   - a weapon hard point lacks one of the extras RECIPE.md lists (kind, size, arc, arc_deg, slot, weapon, radius, socket), or its
#     extras slot, weapon or arc disagree with its name;
#   - the breach contract (docs/ship_pipeline/HARDPOINTS.md; the count comes from tools/blender/kits/shared/hardpoints.py, never
#     from a constant) is not met: the number of hp_breach anchors is the class and faction count, they cover the sections
#     (prow, mid, eng: extras.section) the count needs, the port and starboard sides stay within one of even (extras.side P or S,
#     sitting on that side), each is at least BREACH_CLEAR (0.03, ship frame) from every part surface (the glb's surfaces other
#     than <code>_hull and root primitives whose own material marks hull_surface), and +Y is the outward normal (pointing out
#     of its own side: its z component along that side at least 0.5). Sharing a light map never exempts an unmarked part;
#   - the smallest required set of any class is not met: a weapon point per Godot weapon slot, hp_core, hp_eng, hp_rcs and
#     hp_board (two each, one port and one starboard), and hp_bay when Godot gives the ship a hangar;
#   - a hard point is not a child of the ship node (or, for a turret's muzzle, of its turret node), or a map the glb names is not
#     there;
#   - a normal or ORM map (by its role in the materials: hull, parts, interior trim, embedded) is stored lossy, read from its
#     bytes, not its name, or a stage 5 source normal or ORM map (src=JOB) is (issue 2391; tools/recipe/lossless_maps.py). O1_37
#     is the one named exception (lossless_maps.json): reported, never failed.
#   - the authored interior/seams record or real room geometry is missing (a liner alone is not a room).
#   - destruct v2 (issue 2404; only when the export carries voidsworn_destruct.v2 or the ship json sets destruct_v2, the
#     per-ship switch, off for every ship): the switch and the payload disagree; a ship mesh triangle has no segment label
#     (TEXCOORD_2) or mixes two; the index ranges disagree with the labels; a machine is split across segments; a joint face
#     is missing, not hidden, unpaired, or its partner covers another wall or faces the same way; a triangle is labelled
#     with a segment on the other side of a seam; the joints, their face pairs or the legal joint sets differ from those
#     derived again from the v1 seams and the labelled mesh; a room box is malformed or a ray from its centre or a corner
#     reaches open space. A v1-only ship is checked exactly as before.
#   - an Interior Kit V2 export (issue 1743: voidsworn_destruct.interior_kit 2) has a room surface without interior UVs, a painted
#     room material without the shared trim maps (base colour, ORM, normal, occlusion), or a room off the faction's interior
#     table in godot/fx/faction_looks.json (R420); interior triangles over INTERIOR_SHARE_MAX of the ship are reported only (rule 3.9).
#     Look numbers never fail (R555, R556, Ryan Dec 6 2026): a wall over the WALL_MAX value, albedo tint deviation off the
#     faction table, or trim light over the emission area guide is a WARNING line (judged by eye on the sheet), exit 0.
#   - a hull or parts map is smaller than its R411 band (hardpoints.map_size, the floor; RULEBOOK 5.18). A map LARGER than the
#     band passes (R555: bands are minimums, never ceilings). A trim+mask pilot ship (issue 3065: the ship json sets trim_mask,
#     R554, on V16_37 or I15_11 only: TRIM_MASK_PILOTS; the mark on any other hull fails) is checked for its trim sheet and mask
#     instead of the per-ship floor (trim_mask_problems).
#   - turrets (issue 560, RULEBOOK 6.17; docs/ship_pipeline/HARDPOINTS.md "Turrets"): a turret the kit marks (a ship json part
#     whose part is 'turret', or the asset extras turrets_marked the export recorded from the blend) has no turret_<n> node of its
#     own (the export merged it into the ship mesh), or one of its muzzles hangs on the ship node instead of under its turret; a
#     turret node lacks its turning mesh, a muzzle, an extra (TURRET_EXTRAS), sits off the mesh, rests aimed backward or rests
#     outside its own arc.
#   - a turret owns the wrong slot, weapon, sweep or muzzle, or an all-round exit lacks its moving parent (see export_slots).
#   - an outward surface that carries its own tangents (every painted stage 7 export) has a face with no area, or a vertex a face
#     uses whose normal and tangent give no third axis: parallel, short, not a number, or no side (tangent w). Such a vertex is NaN
#     in the game's light, and Godot's auto LODs reuse it on faces you can see (issue 4908, frame_faults). A surface without
#     tangents (unbaked=1, or an export from before stage 7 wrote them) gets its frames from Godot at import, so there faces with
#     no area are a WARNING line and exit 0. Every drawn mesh node counts, also one that no fit list below holds (the Glasswright
#     Iris blades). Rooms, the inside skin and the hidden joint faces are not checked.
# Every position and axis is read through the node tree (a turret's muzzle is in its turret's frame), as the game reads it.
# usage: python check_export.py SHIP_JSON EXPORT_DIR [tol=0.012] [unbaked=1] [src=JOB_DIR] [--prior-glb PRIOR_PATH]
from collections import Counter
import hashlib, os, sys, json, struct, re
from pathlib import Path
from urllib.parse import unquote
import numpy as np
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE)
SHARED = os.path.normpath(os.path.join(HERE, '..', 'blender', 'kits', 'shared')); sys.path.insert(0, SHARED)
import gamedata, hardpoints as HP_CONTRACT, export_slots
INTERIOR_SHARE_MAX = .45   # issue 1743: the modeled interior's guide (reported, never a fail: rule 3.9), as a share of the ship's triangles (H10 34, A16 30 at V2)
BREACH_CLEAR = .030; BREACH_SECTIONS = ('prow', 'mid', 'eng')

from glb_io import read_glb  # noqa: E402 (one copy, shared with stage 7)
import lossless_maps as LOSSLESS  # noqa: E402 (issue 2391: normal and ORM maps stored lossless)
import destruct_v2 as DESTRUCT_V2  # noqa: E402 (issue 2404: the v2 payload's check)

FACE_AREA_MIN = 1e-12   # issue 4908: twice a face's area, in ship lengths squared. At or under it the face has collapsed
FRAME_SIN_MIN = 1e-3    # the least sine between normal and tangent. The game repairs a frame under 1e-4 (fx_hull.gd hull_frame_lost)
FRAME_LEN_MIN = .5      # glTF asks for unit normals and tangents and a tangent w of 1 or -1

CT = {5120: np.int8, 5121: np.uint8, 5122: np.int16, 5123: np.uint16, 5125: np.uint32, 5126: np.float32}
NC = dict(SCALAR=1, VEC2=2, VEC3=3, VEC4=4, MAT4=16)


CHORUS_SHELL_OPT_OUT = ('C0', 'C1', 'C2', 'C3', 'C4', 'C5', 'A1', 'A2', 'A3', 'A3b')


def chorus_shell_problems(ship, code, flank_seats, src=None, env=None, install=False):
    """Issue 3018 run 3: the approved C1+A3b grown satin shell is the Chorus default. The B21_11 final bake on main
    414b0fef silently built the old shell (no switch set, "turrets": []). A Chorus export fails here unless its stage 5
    built the grown shell and the satin stack, and B21_11 unless it carries its six grown flank sac turrets. Only a
    named private comparison (R209_LOOK_VARIANT, preview root only) may build another shell, and never for an install:
    install=1 (stage 7's installer) needs the stage 5 log (src=) to show the kit default, not a named preview."""
    env = os.environ if env is None else env
    if ship.get('faction') != 'chorus':
        return []
    if not install and env.get('R209_LOOK_VARIANT', '') in CHORUS_SHELL_OPT_OUT:
        return []
    probs = []
    if install and not src:
        return [f'{code}: a Chorus install needs its stage 5 job folder (src=) to prove the grown shell and satin stack (issue 3018)']
    if code == 'B21_11' and sorted(flank_seats) != list(range(1, 7)):
        probs.append(f'B21_11 has {len(flank_seats)} grown flank sac turrets, not 6: the Chorus default C1+A3b shell did not build (issue 3018)')
    if src:
        log = os.path.join(src, 'log_bake.txt')
        text = open(log, encoding='utf-8', errors='replace').read() if os.path.isfile(log) else ''
        stem = ship['ship']
        shell = (f'[3018] {stem} C1+A3b armour' in text) or (code == 'B21_11' and '[2878] B21_11 C1+A3b armour' in text)
        paint = (f'[3018] {stem} Chorus default C1+A3b satin stack' in text) or (
            not install and '[2878] B21_11 C1+A3b preview stack' in text)
        if not (shell and paint):
            probs.append(f'{code}: the stage 5 bake log ({log}) does not show the Chorus grown shell and satin stack (issue 3018)')
        if install and re.search(r'\[2878\] \S+ \S+ preview stack', text):
            probs.append(f'{code}: the stage 5 bake was a named look preview ({log}); rebake with R209_LOOK_VARIANT unset to install (issue 3018)')
    return probs

def accessor(g, blob, i):
    a = g['accessors'][i]; bv = g['bufferViews'][a['bufferView']]; dt = np.dtype(CT[a['componentType']]); nc = NC[a['type']]
    o = bv.get('byteOffset', 0) + a.get('byteOffset', 0); stride = bv.get('byteStride') or dt.itemsize * nc
    if stride == dt.itemsize * nc: return np.frombuffer(blob, dt, a['count'] * nc, o).reshape(a['count'], nc)
    return np.stack([np.frombuffer(blob, dt, nc, o + k * stride) for k in range(a['count'])])

def frame_faults(pos, idx, normal=None, tangent=None):
    """(collapsed faces, vertices with no tangent frame) as index arrays. Only vertices that a face uses count. Every test asks
    for the good case, so a value that is not a number is a fault."""
    a, b, c = (pos[idx[:, k]].astype(np.float64) for k in range(3))
    with np.errstate(all='ignore'):
        area = np.linalg.norm(np.cross(b - a, c - a), axis=1)
        faces = np.flatnonzero(~((area > FACE_AREA_MIN) & np.isfinite(area)))
        if tangent is None: return faces, np.zeros(0, int)
        used = np.unique(idx); t = tangent[used].astype(np.float64); tl = np.linalg.norm(t[:, :3], axis=1)
        good = (tl >= FRAME_LEN_MIN) & (np.abs(t[:, 3]) >= FRAME_LEN_MIN) & np.isfinite(tl) & np.isfinite(t[:, 3])
        if normal is not None:
            n = normal[used].astype(np.float64); nl = np.linalg.norm(n, axis=1)
            sine = np.linalg.norm(np.cross(n, t[:, :3]), axis=1) / (nl * tl)
            good &= (nl >= FRAME_LEN_MIN) & np.isfinite(nl) & (sine >= FRAME_SIN_MIN)
    return faces, used[~good]

def frame_report(name, pos, idx, normal=None, tangent=None):
    """issue 4908: one outward surface's (problems, notes). Its own tangents make a fault a problem; without them it is a warning"""
    faces, verts = frame_faults(pos, idx, normal, tangent); lines = []
    at = lambda v: ', '.join(f'{x:.4f}' for x in pos[v])
    if len(faces): lines.append(f'{name}: {len(faces)} of {len(idx)} faces have no area (issue 4908), the first at {at(idx[faces[0], 0])}')
    if len(verts): lines.append(f'{name}: {len(verts)} vertices have no tangent frame (issue 4908), the first at {at(verts[0])}')
    if tangent is not None: return lines, []
    return [], [f'WARNING: {line}; it has no tangents of its own, so Godot makes them at import' for line in lines]

def node_matrix(n):
    """a glTF node's local 4x4 matrix (matrix, or translation, rotation, scale)"""
    if 'matrix' in n: return np.array(n['matrix'], float).reshape(4, 4).T
    x, y, z, w = n.get('rotation', (0, 0, 0, 1)); t = n.get('translation', (0, 0, 0)); sc = n.get('scale', (1, 1, 1))
    R = np.array([[1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
                  [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
                  [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)]])
    M = np.eye(4); M[:3, :3] = R * np.array(sc, float)[None, :]; M[:3, 3] = t
    return M

def world_matrices(g):
    """every node's matrix in the scene frame, and its parent index"""
    nodes = g['nodes']; parent = {}
    for i, n in enumerate(nodes):
        for c in n.get('children', []): parent[c] = i
    W = {}
    def w(i):
        if i not in W: W[i] = (w(parent[i]) if i in parent else np.eye(4)) @ node_matrix(nodes[i])
        return W[i]
    for i in range(len(nodes)): w(i)
    return W, parent

def quat_rot(q, v):
    x, y, z, w = q; u = np.array([x, y, z]); v = np.array(v, float)
    return v + 2 * np.cross(u, np.cross(u, v) + w * v)

def seg_dist(p, a, b):
    ab = b - a; t = np.einsum('ij,ij->i', p - a, ab) / np.maximum(np.einsum('ij,ij->i', ab, ab), 1e-20)
    return np.linalg.norm(p - (a + ab * np.clip(t, 0, 1)[:, None]), axis=1)

def tri_dist(p, A, B, C):
    """distance from point p to every triangle (A, B, C): the plane distance where p projects inside, else the nearest edge"""
    v0, v1, v2 = B - A, C - A, p - A
    d00 = np.einsum('ij,ij->i', v0, v0); d01 = np.einsum('ij,ij->i', v0, v1); d11 = np.einsum('ij,ij->i', v1, v1)
    d20 = np.einsum('ij,ij->i', v2, v0); d21 = np.einsum('ij,ij->i', v2, v1); den = d00 * d11 - d01 * d01
    ok = den > 1e-18; den = np.where(ok, den, 1)
    v = (d11 * d20 - d01 * d21) / den; w = (d00 * d21 - d01 * d20) / den; u = 1 - v - w
    n = np.cross(v0, v1); nl = np.linalg.norm(n, axis=1); plane = np.abs(np.einsum('ij,ij->i', v2, n)) / np.maximum(nl, 1e-20)
    inside = ok & (u >= 0) & (v >= 0) & (w >= 0)
    P = np.broadcast_to(p, A.shape); edge = np.minimum(np.minimum(seg_dist(P, A, B), seg_dist(P, B, C)), seg_dist(P, C, A))
    return np.where(inside, plane, edge)

def open_bell(p, fwd, R, V, tol, *, require_clear_mouth=False, plane_fraction=.25):
    """Check the centre of a round engine or bomb-tube exit of radius R along fwd (RECIPE.md stage 7).
    rim:    mesh vertices on the exit plane (within min(tol, plane_fraction * R) along the axis) at the recorded radius (0.7 R to 1.15 R off the axis)
            in at least 10 of 12 sectors round the axis: the bell is there, at that size, facing that way;
    throat: mesh inside 0.9 R of the axis upstream of the plane (within 2 R): the bell has a throat behind its mouth;
    clear:  no mesh inside 0.6 R of the axis downstream of the plane (tol to 2 R): nothing plugs the exhaust."""
    if R <= 0: return dict(ok=False, why='no extras.radius')
    f = np.asarray(fwd, float); f = f / np.linalg.norm(f); q = V - p; ax = q @ f; rad = np.linalg.norm(q - np.outer(ax, f), axis=1)
    u = np.cross(f, [0, 1, 0] if abs(f[1]) < .9 else [1, 0, 0]); u /= np.linalg.norm(u); w = np.cross(f, u)
    # Issue 967: the whole-ship mesh tolerance can exceed half a small bell's radius (IM5).
    # Keep the mouth's plane local to the bell, so moving the point down the exhaust cannot reuse its old rim.
    plane_tol = min(tol, plane_fraction * R)
    rim = (np.abs(ax) <= plane_tol) & (rad >= .7 * R) & (rad <= 1.15 * R)
    sectors = len(set((np.floor((np.arctan2(q[rim] @ w, q[rim] @ u) + np.pi) / (2 * np.pi) * 12).astype(int) % 12).tolist()))
    throat = int(((ax < -tol * .25) & (ax > -2 * R) & (rad < .9 * R)).sum())
    plug = int(((ax > tol) & (ax < 2 * R) & (rad < .6 * R)).sum())
    out = dict(radius=round(R, 4), plane_tolerance=round(plane_tol, 6), rim_sectors=sectors, throat_vertices=throat, exhaust_vertices=plug)
    why = [] if sectors >= 10 else [f'its rim at radius {R:.4f} on the exit plane covers {sectors} of 12 sectors']
    if not throat: why.append('no throat upstream of the exit')
    if plug: why.append(f'{plug} mesh points in the exhaust path')
    if require_clear_mouth:
        # Check a thin slice at the mouth. A recessed load is outside this slice, while a smaller
        # inner rim gives away a falsely enlarged radius even if surrounding armour forms a ring.
        mouth = int(((np.abs(ax) <= plane_tol * .25) & (rad < .7 * R)).sum())
        if mouth: why.append(f'{mouth} mesh points inside the claimed opening on the exit plane')
    out.update(ok=not why, why='; '.join(why)); return out

def open_rectangular_exhaust(p, fwd, up, aperture, vertices, tol):
    """Check the open rim, recessed throat and downstream clearance of a kit's drive slit."""
    try:
        half = np.asarray(aperture, dtype=float) * .5
    except (TypeError, ValueError):
        half = np.empty(0)
    if half.shape != (2,) or not np.isfinite(half).all() or not (half > 0).all():
        return dict(ok=False, why='invalid rectangular exhaust width or height')

    offset = vertices - p
    side = np.cross(fwd, up)
    span = np.column_stack((offset @ side, offset @ up)) / half
    axis = offset @ fwd
    extent = np.max(np.abs(span), axis=1)
    height = min(half)
    plane = min(tol, .25 * height)
    corners = (np.abs(axis) <= plane) & (extent <= 1.15) & (np.min(np.abs(span), axis=1) >= .85)
    quadrants = len(set(map(tuple, span[corners] > 0)))
    throat = int(((axis < -plane) & (axis > -2 * height) & (extent < .9)).sum())
    plug = int(((axis > plane) & (axis < 2 * height) & (extent < .8)).sum())
    # Issue 3124: a thin slice at the mouth, as open_bell's clear mouth. Nozzle pods side by side (H4_11's six) let an
    # opening recorded too wide find its neighbour's rim at every corner; the pod walls inside the claimed opening still
    # give it away. Every true Meridian aperture (H4_11, H7, H8, H10) has 0 points there, a doubled one 30 or more.
    mouth = int(((np.abs(axis) <= plane * .25) & (extent < .7)).sum())
    why = []
    if quadrants != 4:
        why.append(f'its rectangular rim covers {quadrants} of 4 corners on the exit plane')
    if mouth:
        why.append(f'{mouth} mesh points inside the claimed opening on the exit plane')
    if not throat:
        why.append('no throat upstream of the exit')
    if plug:
        why.append(f'{plug} mesh points in the exhaust path')
    return dict(ok=not why, why='; '.join(why), aperture=list(aperture), rim_corners=quadrants,
                plane_tolerance=round(plane, 6), throat_vertices=throat, exhaust_vertices=plug, mouth_vertices=mouth)

# Issue 3752: an open torpedo bore. A fixed forward torpedo point that launches along its bore (extras.launch_along_bore,
# written by export7.py from the sheet's launcher aperture; the game slides the round out along the bore: fx_weapons.gd _launch)
# sits at the centre of the bore's open mouth, off the mesh by design, as an engine point sits in an open bell. It passes the
# off-mesh limit only when open_bore proves, by faces (never vertices alone: a triangle with its corners on the rim can cover the
# opening, Artoo on #1988), that the bore is there at the recorded radius and that the faction's drawn torpedo clears it.
REPO = os.path.normpath(os.path.join(HERE, '..', '..'))
FXW_GD = 'godot/fx/fx_weapons.gd'
BORE_SECTORS = 12
BORE_MOUTH_MAX = 1.25    # the narrowest wall of the mouth lies at R to 1.25 R: the recorded radius is the modelled opening
BORE_LIP_MAX = 1.6       # the lip reaches the exit plane within 1.6 R all round (a rolled lip's crest stands outside its throat)


def _gd_num(path, pat):
    with open(os.path.join(REPO, path), encoding='utf-8') as fh: m = re.search(pat, fh.read())
    if not m: raise ValueError(f'cannot read {pat} from {path}')
    return float(m.group(1))


def drawn_length(cls):
    """the length the game draws a class at (godot/render/hull_table.gd drawn_length: two-hex classes, else SIZE_CURVE), as
    contrib/opus/experiments/detail_agents/tools/torpsweep.py reads it"""
    with open(os.path.join(REPO, 'godot/render/hull_table.gd'), encoding='utf-8') as fh: txt = fh.read()
    rp = os.path.join(REPO, 'godot/rules/rules.gd'); rules = ''
    if os.path.exists(rp):
        with open(rp, encoding='utf-8') as fh: rules = fh.read()
    two = re.search(r'const TWO_HEX_CLS := \{([^}]*)\}', rules)
    if two and f'"{cls}"' in two.group(1) and 'TWO_HEX_LEN' in txt:
        return float(re.search(r'const HEX_ACROSS := ([\d.]+)', txt).group(1)) * 2.0
    m = re.search(r'"%s": ([\d.]+)' % re.escape(cls), txt[txt.index('const CLS_LEN'):]); length = float(m.group(1)) if m else 10.0
    pts = json.loads(re.search(r'const SIZE_CURVE := (\[\[.*?\]\])', txt).group(1))
    for i in range(1, len(pts)):
        a, b = pts[i - 1], pts[i]
        if length <= b[0] or i == len(pts) - 1: return a[1] + (b[1] - a[1]) * (length - a[0]) / (b[0] - a[0])


def torpedo_body(fac, cls, ship_length):
    """the faction's drawn torpedo (godot/fx/munition_bodies/<fac>_torp.glb, PR 3681) at battle scale in the ship frame: its
    solid of revolution about its nose axis (+X), in bins along the axis, and the slide the game pushes it out along the bore.
    Scale as torpsweep.py and the Chorus identity selftest: ka = the class's scale clamped to at least VIS_K_FIRE, the drawn
    round ka x the torpedo pulse cap (uncapped: the accent squared) x ROUND_SIZE, the slide ka x the raw accent squared x
    LAUNCH_PUSH; one ship-frame unit is drawn_length / ship_length world units."""
    path = os.path.join(REPO, 'godot/fx/munition_bodies', f'{fac}_torp.glb')
    if not os.path.exists(path): return None
    g, blob = read_glb(path); WM, _ = world_matrices(g); V = []; F = []; base = 0
    for i, n in enumerate(g['nodes']):
        if 'mesh' in n:
            for pr in g['meshes'][n['mesh']]['primitives']:
                if pr.get('mode', 4) != 4: continue
                pos = accessor(g, blob, pr['attributes']['POSITION']).astype(np.float64); V.append(pos @ WM[i][:3, :3].T + WM[i][:3, 3])
                idx = accessor(g, blob, pr['indices']).reshape(-1, 3).astype(np.int64) if 'indices' in pr else np.arange(len(pos)).reshape(-1, 3)
                F.append(idx + base); base += len(pos)
    if not V: return None
    V = np.concatenate(V); F = np.concatenate(F)
    accent = _gd_num(FXW_GD, r'if j != accent else ([\d.]+),\s*\n'); travel = accent * accent
    try: cap = _gd_num(FXW_GD, r'\nconst TORP_PULSE_CAP := ([\d.]+)')
    except ValueError: cap = travel
    L = drawn_length(cls)
    ka = max(_gd_num(FXW_GD, r'const VIS_K_FIRE := ([\d.]+)'), min(_gd_num('godot/fx/fx_ship.gd', r'const SCALE_K_MAX := ([\d.]+)'),
             max(_gd_num('godot/fx/fx_ship.gd', r'const SCALE_K_MIN := ([\d.]+)'), L / _gd_num('godot/fx/fx_ship.gd', r'const SCALE_K_DIV := ([\d.]+)'))))
    S = L / ship_length
    rk = ka * min(cap, travel) * _gd_num(FXW_GD, r'const ROUND_SIZE := \{"torp": ([\d.]+)') / S
    slide = ka * travel * _gd_num(FXW_GD, r'const LAUNCH_PUSH := \{"torp": ([\d.]+)') / S
    body = body_envelope(V * rk, F, .01 * rk)
    body.update(slide=slide, scale=rk, cap=cap, glb=os.path.relpath(path, REPO).replace(os.sep, '/'))
    return body


def body_envelope(V, F, step):
    """the solid of revolution about +X that holds every face of a round (V vertices, F triangles): for each axial bin of
    `step`, the largest distance from the axis of any face's part inside the bin. A face's part inside a slab is a convex
    polygon whose farthest point from the axis is one of its corners: a vertex in the bin, or where an edge crosses one of the
    bin's two planes, so the bound is exact for faces, not only vertices (Artoo on PR 3754: a long tapered face between two
    vertex bins). Then widened by one bin each way, as torpsweep.py does."""
    x0 = float(V[:, 0].min()); nb = int((V[:, 0].max() - x0) / step) + 1; env = np.zeros(nb)
    bins = lambda x: np.clip(((x - x0) / step).astype(int), 0, nb - 1)
    np.maximum.at(env, bins(V[:, 0]), np.hypot(V[:, 1], V[:, 2]))
    E = np.unique(np.sort(np.concatenate([F[:, [0, 1]], F[:, [1, 2]], F[:, [2, 0]]]), axis=1), axis=0)
    P, Q = V[E[:, 0]], V[E[:, 1]]
    lo, hi = np.minimum(P[:, 0], Q[:, 0]), np.maximum(P[:, 0], Q[:, 0])
    k0, k1 = np.floor((lo - x0) / step).astype(int) + 1, np.ceil((hi - x0) / step).astype(int) - 1
    for e in np.nonzero(k1 >= k0)[0]:            # the edge crosses the planes x0 + k step, k0 <= k <= k1
        k = np.arange(k0[e], k1[e] + 1); t = (x0 + k * step - P[e, 0]) / (Q[e, 0] - P[e, 0])
        pt = P[e] + np.outer(t, Q[e] - P[e]); rr = np.hypot(pt[:, 1], pt[:, 2])
        np.maximum.at(env, np.clip(k, 0, nb - 1), rr); np.maximum.at(env, np.clip(k - 1, 0, nb - 1), rr)
    env = np.array([env[max(i - 1, 0):i + 2].max() for i in range(nb)])
    return dict(x0=x0, step=step, env=env, radius=float(env.max()))


def _clip(poly, n, d):
    """the part of a convex polygon (rows of points) where n . x >= d (Sutherland-Hodgman)"""
    if not len(poly): return poly
    s = poly @ n - d; out = []
    for i in range(len(poly)):
        j = (i + 1) % len(poly)
        if s[i] >= 0: out.append(poly[i])
        if (s[i] >= 0) != (s[j] >= 0): out.append(poly[i] + (poly[j] - poly[i]) * (s[i] / (s[i] - s[j])))
    return np.array(out)


def _origin_dist(q):
    """the distance from the origin to a convex polygon in the plane (rows u, w): 0 when the origin is inside it"""
    if len(q) == 1: return float(np.hypot(*q[0]))
    e = np.roll(q, -1, axis=0) - q
    t = np.clip(-np.einsum('ij,ij->i', q, e) / np.maximum(np.einsum('ij,ij->i', e, e), 1e-30), 0, 1)
    best = float(np.hypot(*(q + e * t[:, None]).T).min())
    cr = e[:, 0] * -q[:, 1] - e[:, 1] * -q[:, 0]
    area = abs(float(np.sum(q[:, 0] * np.roll(q[:, 1], -1) - np.roll(q[:, 0], -1) * q[:, 1])))
    # a polygon seen edge-on has no inside: only its edges count (else a clipped sliver's zero crossings read as 0)
    if len(q) >= 3 and area > 1e-9 * max(float(np.abs(q).max()) ** 2, 1e-30) and (np.all(cr >= 0) or np.all(cr <= 0)): return 0.0
    return best


def wall_radius(L, a0, a1, sector=None, sectors=BORE_SECTORS):
    """the nearest approach to the axis of any face (L: triangles as (axial, u, w)) between axial a0 and a1, within one
    angular sector round the axis when sector is given; inf when no face reaches that piece"""
    planes = [(np.array([1., 0, 0]), a0), (np.array([-1., 0, 0]), -a1)]
    if sector is not None:
        t0 = -np.pi + 2 * np.pi * sector / sectors; t1 = t0 + 2 * np.pi / sectors
        planes += [(np.array([0, -np.sin(t0), np.cos(t0)]), 0.), (np.array([0, np.sin(t1), -np.cos(t1)]), 0.)]
    best = np.inf
    for tri in L[(L[:, :, 0].max(1) >= a0) & (L[:, :, 0].min(1) <= a1)]:
        poly = tri
        for n, d in planes: poly = _clip(poly, n, d)
        if len(poly): best = min(best, _origin_dist(poly[:, 1:]))
    return best


def open_bore(p, fwd, R, T, tol, body, reach):
    """Check the centre of an open torpedo bore of radius R along fwd, by faces (T: triangles of the whole mesh):
    mouth:  the narrowest wall of the mouth (axial -2 R to the exit plane) lies at R to BORE_MOUTH_MAX R in at least 10 of 12
            sectors and nowhere inside R: the recorded radius is the modelled opening, not a guess;
    lip:    the wall reaches the exit plane (within min(tol, R / 4) along the axis) within BORE_LIP_MAX R in at least 10 of 12
            sectors, and no face lies within BORE_LIP_MAX R just downstream (to 2 R): the point is at the bore's exit;
    throat: a face inside 0.9 R of the axis upstream (within 8 R): the bore has a closed back behind its mouth;
    clear:  the faction's drawn torpedo (body: torpedo_body), seated with its origin on the point and slid out along the bore,
            then held at its full radius to `reach` (the far side of the ship's box), meets no face: nothing plugs or covers
            the bore, and the round's tail fits the bore it sits in."""
    if R <= 0: return dict(ok=False, why='no extras.radius')
    if body is None: return dict(ok=False, why="no drawn torpedo body for the ship's faction")
    f = np.asarray(fwd, float); f = f / np.linalg.norm(f)
    u = np.cross(f, [0, 1, 0] if abs(f[1]) < .9 else [1, 0, 0]); u /= np.linalg.norm(u); w = np.cross(f, u)
    plane = min(tol, .25 * R); env = body['env']; x0, step, slide = body['x0'], body['step'], body['slide']
    far = max(reach, slide + x0 + len(env) * step); near = max(BORE_LIP_MAX * R, body['radius'], .9 * R)
    lo_a = min(x0, -8 * R) - plane
    Q = T - p; A = Q @ f; L = np.stack([A, Q @ u, Q @ w], axis=-1)
    c = L[:, :, 1:].mean(1); rc = np.hypot(c[:, 0], c[:, 1]) - np.hypot(*(L[:, :, 1:] - c[:, None]).transpose(2, 0, 1)).max(1)
    L = L[(rc <= near) & (A.max(1) >= lo_a) & (A.min(1) <= far)]
    mouth = [wall_radius(L, -2 * R, plane, s) for s in range(BORE_SECTORS)]
    lip = [wall_radius(L, -plane, plane, s) for s in range(BORE_SECTORS)]
    ahead = wall_radius(L, plane, 2 * R)
    throat = wall_radius(L, -8 * R, -.25 * tol)
    # the swept round: at axial a the round reaches its envelope over every x it passes, x in [a - slide, a]
    edges = np.arange(x0, x0 + slide + len(env) * step + step, step); hits = []; clear = np.inf
    for a0 in edges[:-1]:
        k0 = int(np.floor((a0 - slide - x0) / step)); k1 = int(np.ceil((a0 + step - x0) / step))
        rr = env[max(k0, 0):min(k1, len(env))].max(initial=0.)
        if rr <= 0: continue
        gap = wall_radius(L, a0, a0 + step) - rr; clear = min(clear, gap)
        if gap < 0: hits.append(round(float(a0), 4))
    if far > edges[-1]:
        gap = wall_radius(L, edges[-1], far) - body['radius']; clear = min(clear, gap)
        if gap < 0: hits.append(round(float(edges[-1]), 4))
    fin = lambda v, k=3: round(float(v), k) if np.isfinite(v) else None   # the row goes into <code>_check.json: no Infinity
    ns = lambda rs, lo, hi: sum(1 for r in rs if lo <= r <= hi)
    out = dict(radius=round(R, 5), plane_tolerance=round(plane, 6), mouth_sectors=ns(mouth, R, BORE_MOUTH_MAX * R),
               mouth_min=fin(min(mouth) / R), lip_sectors=ns(lip, 0, BORE_LIP_MAX * R), throat=fin(throat / R),
               body=body['glb'], body_radius=round(body['radius'], 5), slide=fin(slide, 4), reach=fin(far, 4),
               clearance=fin(clear, 5), blocked_at=hits[:5])
    why = []
    if min(mouth) < R: why.append(f'a face comes {min(mouth) / R:.2f} R from the axis in the mouth, inside the recorded radius {R:.4f}')
    if out['mouth_sectors'] < 10: why.append(f'its mouth wall at R to {BORE_MOUTH_MAX} R covers {out["mouth_sectors"]} of {BORE_SECTORS} sectors')
    if out['lip_sectors'] < 10: why.append(f'its lip reaches the exit plane in {out["lip_sectors"]} of {BORE_SECTORS} sectors')
    if ahead <= BORE_LIP_MAX * R: why.append(f'a face {ahead / R:.2f} R from the axis just downstream of the exit plane')
    if not throat < .9 * R: why.append('no throat upstream of the exit')
    if hits: why.append(f'the drawn torpedo ({body["glb"]}, radius {body["radius"]:.4f}) meets faces at {len(hits)} places along its launch, from axial {hits[0]:+.4f}')
    out.update(ok=not why, why='; '.join(why)); return out


def bore_launch(name, extras, under):
    """a weapon point that launches along an open bore: a fixed forward torpedo marked launch_along_bore (export7.py)"""
    m = re.fullmatch(HP_CONTRACT.NAME_PATTERNS['gun'], name)
    return bool((extras or {}).get('launch_along_bore')) and m is not None and m.group(2, 3) == ('torp', 'F') and under is None


def image_size(path):
    """(width, height) read from a PNG or JPEG header, without decoding; None when the header cannot be read
    (Neon audit on PR 1724: fill bytes and standalone markers are skipped, a short or bad segment ends the walk)"""
    with open(path, 'rb') as f:
        head = f.read(26)
        if head[:8] == b'\x89PNG\r\n\x1a\n': return struct.unpack('>II', head[16:24]) if len(head) >= 24 else None
        if head[:2] != b'\xff\xd8': return None
        f.seek(2)
        while True:
            b = f.read(1)
            if not b or b[0] != 0xFF: return None
            while b and b[0] == 0xFF: b = f.read(1)          # fill bytes before a marker
            if not b: return None
            mk = b[0]
            if mk == 0x01 or 0xD0 <= mk <= 0xD8: continue    # standalone markers carry no length
            if mk == 0xD9: return None                       # end of image before any frame header
            ln = f.read(2)
            if len(ln) < 2: return None
            ln = struct.unpack('>H', ln)[0]
            if ln < 2: return None
            if mk in (0xC0, 0xC1, 0xC2, 0xC3, 0xC5, 0xC6, 0xC7, 0xC9, 0xCA, 0xCB, 0xCD, 0xCE, 0xCF):
                sof = f.read(5)
                if ln < 7 or len(sof) < 5: return None
                h, w = struct.unpack('>xHH', sof)
                return (w, h) if w and h else None
            f.seek(ln - 2, 1)

def _map_mean(g, out, contract, tex):
    """a texture's linear mean rgb: measured from its file when PIL is there, else stage 7's own measure (interior_map_means)"""
    if not tex: return None
    uri = g['images'][g['textures'][tex['index']]['source']].get('uri', '')
    try:
        from PIL import Image
        with Image.open(os.path.join(out, uri)) as im: a = np.asarray(im.convert('RGB'), dtype=np.float64) / 255.0
        if not uri.endswith('_orm.png'): a = np.where(a <= 0.04045, a / 12.92, ((a + 0.055) / 1.055) ** 2.4)
        return a.reshape(-1, 3).mean(0)
    except ImportError:
        m = contract.get('interior_map_means', {}).get(uri)
        return None if m is None else np.array(m, float)

def interior_palette(g, out, contract, fac, mats, notes):
    """R420 (Ryan, Nov 22; contrib/opus/plans/global_cohesion_standard.md 6.1): every painted V2 room material names its role
    (interior_role, from the faction's role table, never a kit.py zone colour); no surface but the core carries a constant light;
    the faction guards hold (Chorus: no metal, no glowing bone, no magenta or neon lime; Glasswrights: no metal; Eclipse: no green).
    R555 (Ryan Dec 6 2026): a wall over the value guide (WALL_MAX), albedo tint deviation off the faction table, or trim light
    over the area guide (EMISSION_AREA_MAX) is a look number, so it goes to notes as a WARNING line for the sheet and never
    fails the export."""
    import interior_trim as IT
    probs = []; rows = []
    chorus = fac in ('chorus',); glass = fac in ('ithar', 'glasswright', 'glasswrights'); eclipse = fac in ('deathless', 'eclipse')
    green, magenta, lime = IT.green_leak, IT.magenta, IT.lime      # one shared definition of each (Fable M7)
    try:
        table = IT.faction_interior(fac)      # the faction's role table in godot/fx/faction_looks.json (Fable M8)
    except KeyError as e:
        return [f'interior palette: {e}']
    area_max = min(IT.EMISSION_AREA_MAX, table.get('light_area_max', IT.EMISSION_AREA_MAX))
    for name in mats:
        mm = next(x for x in g['materials'] if x.get('name') == name); pbr = mm.get('pbrMetallicRoughness', {})
        role = (mm.get('extras') or {}).get('interior_role')
        if role is not None and contract.get('interior_roles', {}).get(name) != role:      # the game reads the contract copy (PR 1755)
            probs.append(f'interior palette: {name} role {role} is missing from the contract interior_roles the game reads'); continue
        if role is None:
            probs.append(f'interior palette: {name} names no interior_role (a kit zone colour, not the faction role table)'); continue
        # Artoo on PR 1763: the label is checked against the shared zone mapping before any exemption trusts it
        zone = (mm.get('extras') or {}).get('interior_zone')
        fkey = 'chorus' if chorus else 'ithar' if glass else 'eclipse' if eclipse else str(fac)
        try:
            want = IT.role_of(zone, IT.FACTION_ZONES.get(fkey)) if zone else None
        except KeyError:
            want = None
        if want is None or want != role:
            probs.append(f'interior palette: {name} role {role} does not match its zone {zone!r} (the shared mapping gives {want})'); continue
        base = _map_mean(g, out, contract, pbr.get('baseColorTexture'))
        if base is None:
            probs.append(f'interior palette: {name} base map has no measured mean'); continue
        alb = np.array(pbr.get('baseColorFactor', [1, 1, 1, 1])[:3], float) * base
        ef = np.array(mm.get('emissiveFactor', [0, 0, 0]), float)
        st = float((mm.get('extensions') or {}).get('KHR_materials_emissive_strength', {}).get('emissiveStrength', 1.0))
        emt = mm.get('emissiveTexture'); em = _map_mean(g, out, contract, emt) if emt else None
        light = ef * st * (em if em is not None else 1.0) if ef.max() > 0 else np.zeros(3)
        orm = _map_mean(g, out, contract, pbr.get('metallicRoughnessTexture'))
        metal = float(pbr.get('metallicFactor', 1.0)) * (orm[2] if orm is not None else 1.0)
        rows.append(f'{name} {role} albedo {alb.mean():.3f} light {light.mean():.3f}')
        if role not in IT.EXEMPT and alb.mean() > table.get('wall_max', IT.WALL_MAX) + .005:      # R555: a warning, never a fail
            notes.append(f'WARNING: interior palette: {name} ({role}) albedo {alb.mean():.3f} is over the {table.get("wall_max", IT.WALL_MAX)} wall value guide (judge by eye)')
        if role not in table['roles']:
            probs.append(f'interior palette: {name} role {role} is not in this faction\'s interior table')
        else:      # the albedo is the table's colour for that role and zone, within the zone shift (and the map's rounding)
            ref = np.array(table['roles'][role], float) * np.array(table.get('zone_tint', {}).get(zone, (1, 1, 1)), float)
            off = np.abs(alb / np.maximum(ref, 1e-6) - 1)
            if off.max() > IT.TINT_MAX / 2 + .08:      # R555: a warning, never a fail
                notes.append(f'WARNING: interior palette: {name} ({role}) albedo {np.round(alb, 3).tolist()} is off the faction table {np.round(ref, 3).tolist()} (judge by eye)')
        if role != 'core':
            if ef.max() > 0 and emt is None:
                probs.append(f'interior palette: {name} ({role}) has a constant light; only the core may')
            elif role in table.get('unlit', []) and light.max() > 1e-4:
                probs.append(f'interior palette: {name} ({role}) is lit; the faction table keeps {role} unlit')
            elif light.mean() > area_max + .005:      # R555: a warning, never a fail
                notes.append(f'WARNING: interior palette: {name} ({role}) light {light.mean():.3f} is over the faction\'s {area_max} emission guide (judge by eye)')
        if chorus:
            if metal > .01: probs.append(f'interior palette: Chorus {name} carries metal ({metal:.2f})')
            if role == 'bone' and light.max() > 0: probs.append(f'interior palette: Chorus bone {name} glows')
            for c, what in ((alb, 'albedo'), (light, 'light')):
                if magenta(c) or (what == 'albedo' and lime(c)): probs.append(f'interior palette: Chorus {name} {what} is magenta or neon lime')
        if glass and metal > .01: probs.append(f'interior palette: Glasswright {name} carries metal ({metal:.2f})')
        if eclipse:
            for c, what in ((alb, 'albedo'), (light, 'light')):
                if green(c): probs.append(f'interior palette: Eclipse {name} {what} is green')
    notes.append('interior palette (R420): ' + '; '.join(rows))
    return probs

def map_floor_split(sizes, floor):
    """R411 floors (R555: never ceilings): the maps with a side under the floor (fail) and those over it (passed, reported)"""
    return sorted(u for u, v in sizes.items() if min(v) < floor), sorted(u for u, v in sizes.items() if max(v) > floor)


# R554 (Ryan Dec 6 2026): the trim+mask pilot runs on these two hulls only (Artoo on PR 3074: a copied ship json must not opt
# another hull out of the R411 floor). A third hull joins only when the fleet standard changes after Ryan sees the pilot.
TRIM_MASK_PILOTS = ('V16_37', 'I15_11')


def trim_mask_ship(ship):
    """issue 3065 (R554 pilot): the ship json marks a trim+mask pilot ship (one shared faction trim sheet plus one small mask
    per ship) and the hull is one of TRIM_MASK_PILOTS, so the per-ship R411 map floor does not apply to it"""
    return bool(ship.get('trim_mask')) and (ship.get('game_code') or ship.get('ship')) in TRIM_MASK_PILOTS


def trim_mask_refused(ship):
    """a trim_mask mark on a hull outside the R554 pilot: a problem (the normal floor still applies to it)"""
    code = ship.get('game_code') or ship.get('ship')
    if ship.get('trim_mask') and code not in TRIM_MASK_PILOTS:
        return [f'trim+mask pilot: {code} sets trim_mask but R554 pilots it on {" and ".join(TRIM_MASK_PILOTS)} only']
    return []


def trim_mask_problems(ship, out, code, imgs):
    """the trim+mask pilot (issue 3065, R554): stage 7's report (<code>_export.json) lists the shared trim sheet maps and the
    ship's mask maps under "trim_mask": {"sheet": [uri, ...], "mask": [uri, ...]}. Each list holds at least one map, every map
    is one the glb names, is in the folder and has a readable size. No size floor or ceiling binds a pilot map (R556); the
    sizes are reported. Returns (problems, notes)."""
    probs, notes = [], []
    rep = os.path.join(out, code + '_export.json')
    tm = (json.load(open(rep)).get('trim_mask') if os.path.exists(rep) else None) or {}
    if not isinstance(tm, dict):
        return ['trim+mask pilot: the export report\'s "trim_mask" is not a {"sheet": [...], "mask": [...]} block'], notes
    named = {u for u in imgs if u}
    for part in ('sheet', 'mask'):
        uris = tm.get(part) or []
        if not uris:
            probs.append(f'trim+mask pilot: the export report lists no trim_mask {part} maps (the ship json sets trim_mask)'); continue
        rows = []
        for u in uris:
            if u not in named: probs.append(f'trim+mask pilot: {part} map {u} is not named by the glb'); continue
            if not os.path.exists(os.path.join(out, u)): probs.append(f'trim+mask pilot: {part} map {u} is not in the folder'); continue
            wh = image_size(os.path.join(out, u))
            if not wh: probs.append(f'trim+mask pilot: {part} map {u} size could not be read from its header'); continue
            rows.append(f'{u} {wh[0]}x{wh[1]}')
        if rows: notes.append(f'trim+mask pilot {part} maps: ' + ', '.join(rows))
    notes.append('trim+mask pilot (issue 3065): the per-ship R411 map floor is not applied to this ship')
    return probs, notes


PRIOR_HULL_SQUASH_MAX = 0.08
PRIOR_TURRET_SHRINK_MAX = 0.20
PRIOR_TURRET_BLOAT_MAX = 0.25
PRIOR_TURRET_VOL_MIN = 0.65
PRIOR_TURRET_VOL_MAX = 1.40
_INSIDE_HASHED_IMG_RE = re.compile(
    r'(?:^|[/_])(inside_[a-z0-9_]+?)_[0-9a-fA-F]{8}_([a-z]+)\.(?:png|jpg|jpeg|webp)$', re.IGNORECASE
)
_INSIDE_PLAIN_IMG_RE = re.compile(
    r'(?:^|[/_])(inside_(?:fixture|panels))_([a-z]+)\.(?:png|jpg|jpeg|webp)$', re.IGNORECASE
)
_INSIDE_HASHED_MAT_RE = re.compile(
    r'(?:^|_)(inside_[a-z0-9_]+?)_[0-9a-fA-F]{8}$', re.IGNORECASE
)


def _sha256_file(path):
    h = hashlib.sha256()
    with open(path, 'rb') as fh:
        for chunk in iter(lambda: fh.read(1024 * 1024), b''):
            h.update(chunk)
    return h.hexdigest()


def _parse_cli_args(argv):
    """Parse positional SHIP_JSON EXPORT_DIR, legacy key=value options, and --prior-glb / --prior-sha256 / --waivers."""
    pos = []
    kw = {}
    i = 0
    while i < len(argv):
        tok = argv[i]
        if tok in ('--prior-glb', '--prior-sha256', '--waivers'):
            if i + 1 >= len(argv):
                raise ValueError(f'{tok} requires a value')
            kw[tok[2:].replace('-', '_')] = argv[i + 1]
            i += 2
        elif tok.startswith(('--prior-glb=', '--prior-sha256=', '--waivers=')):
            k, v = tok[2:].split('=', 1)
            if not v:
                raise ValueError(f'--{k} requires a non-empty value')
            kw[k.replace('-', '_')] = v
            i += 1
        elif tok.startswith('--'):
            raise ValueError(f'unknown option {tok!r}')
        elif '=' in tok and len(pos) >= 2:
            k, v = tok.split('=', 1)
            kw[k] = v
            i += 1
        else:
            pos.append(tok)
            i += 1
    if len(pos) < 2:
        raise ValueError('usage: check_export.py SHIP_JSON EXPORT_DIR [tol=0.012] [unbaked=1] [src=JOB_DIR] [--prior-glb PATH]')
    return pos[0], pos[1], kw


def _resolve_prior_glb(prior_path, code, new_glb_path=None, expected_sha256=None):
    """Validate an immutable prior-live ship directory or GLB with its own companion maps and SHA-256."""
    p = Path(prior_path)
    if not p.exists():
        return None, None, None, None, [f'prior diff: --prior-glb path does not exist: {p}']
    if p.is_dir():
        glbs = sorted(f for f in p.iterdir() if f.is_file() and f.suffix.lower() == '.glb')
        if not glbs:
            return None, None, None, None, [f'prior diff: no .glb found in prior directory {p}']
        if len(glbs) > 1:
            names = ', '.join(f.name for f in glbs)
            return None, None, None, None, [f'prior diff: ambiguous prior directory {p} contains multiple GLBs ({names})']
        glb = glbs[0]
        if glb.stem != code:
            return None, None, None, None, [f'prior diff: prior GLB {glb.name} does not match ship code {code}']
    elif p.is_file():
        if p.suffix.lower() != '.glb':
            return None, None, None, None, [f'prior diff: --prior-glb file must be a .glb, got {p.name}']
        glb = p
    else:
        return None, None, None, None, [f'prior diff: invalid --prior-glb path {p}']

    if new_glb_path is not None and glb.resolve() == Path(new_glb_path).resolve():
        return None, None, None, None, [f'prior diff: --prior-glb points to the candidate GLB itself ({glb})']

    try:
        prior_sha = _sha256_file(glb)
        prior_g, prior_blob = read_glb(str(glb))
    except (OSError, ValueError, struct.error) as exc:
        return None, None, None, None, [f'prior diff: cannot read prior GLB {glb}: {exc}']
    if not isinstance(prior_g, dict) or 'nodes' not in prior_g:
        return None, None, None, None, [f'prior diff: invalid glTF JSON in prior GLB {glb}']

    probs = []
    if expected_sha256 and prior_sha.lower() != str(expected_sha256).strip().lower():
        probs.append(f'prior diff: prior GLB SHA-256 {prior_sha} does not match expected {expected_sha256}')

    prior_root = next((i for i, n in enumerate(prior_g['nodes']) if n.get('name') == code), None)
    if prior_root is None:
        probs.append(f'prior diff: prior GLB {glb.name} has no ship root node named {code}')

    # Prior must carry its own external companion maps (not a bare GLB copied without textures).
    map_hashes = {}
    for im in prior_g.get('images') or []:
        if 'bufferView' in im:
            continue
        uri = str(im.get('uri') or '')
        if not uri or uri.startswith('data:'):
            continue
        mpath = glb.parent / unquote(uri)
        if not mpath.is_file() or mpath.stat().st_size <= 0:
            probs.append(f'prior diff: prior GLB {glb.name} is missing companion map {uri}')
        else:
            map_hashes[uri] = _sha256_file(mpath)

    # Verify manifest_entry.json file hashes when populated in the prior directory.
    mp = glb.parent / 'manifest_entry.json'
    if mp.is_file():
        try:
            mentry = json.loads(mp.read_text(encoding='utf-8-sig'))
        except (OSError, ValueError) as exc:
            probs.append(f'prior diff: unreadable prior manifest_entry.json: {exc}')
            mentry = {}
        files_map = mentry.get('files') if isinstance(mentry, dict) else None
        if isinstance(files_map, dict) and files_map:
            for fname, meta in sorted(files_map.items()):
                if not isinstance(meta, dict) or not meta.get('sha256'):
                    continue
                fpath = glb.parent / fname
                if not fpath.is_file():
                    probs.append(f'prior diff: prior manifest_entry.json references missing file {fname}')
                    continue
                actual = _sha256_file(fpath)
                if actual.lower() != str(meta['sha256']).lower():
                    probs.append(
                        f'prior diff: prior manifest_entry.json hash mismatch for {fname} '
                        f'(expected {meta["sha256"]}, got {actual})'
                    )

    meta_out = dict(prior_glb=str(glb), prior_sha256=prior_sha, companion_maps=map_hashes)
    return prior_g, prior_blob, glb, meta_out, probs


def _hull_board_bbox(g, blob, code, scale):
    """Exterior hull bounding box (L, W, H) in board-world units across root and non-turret/non-fx descendants."""
    nodes = g.get('nodes') or []
    WM, _ = world_matrices(g)
    root = next((i for i, n in enumerate(nodes) if n.get('name') == code), None)
    interiors = set()
    if root is not None:
        interiors = set((nodes[root].get('extras') or {}).get('voidsworn_destruct', {}).get('interior_materials') or [])

    def is_turret_node(n):
        nm = str(n.get('name', ''))
        return bool(re.fullmatch(HP_CONTRACT.TURRET_PATTERN, nm) or (n.get('extras') or {}).get('kind') == 'turret')

    def hull_descendants(start_indices, *, exclude_turrets=True):
        out = []
        stack = list(start_indices)
        seen = set()
        while stack:
            idx = stack.pop()
            if idx in seen:
                continue
            seen.add(idx)
            n = nodes[idx]
            nm = str(n.get('name', ''))
            if nm.startswith('fx_'):
                continue
            if exclude_turrets and is_turret_node(n):
                continue
            out.append(idx)
            stack.extend(n.get('children') or [])
        return out

    def collect_ext(indices):
        lo = np.array([np.inf, np.inf, np.inf], dtype=np.float64)
        hi = np.array([-np.inf, -np.inf, -np.inf], dtype=np.float64)
        found = False
        for i in indices:
            n = nodes[i]
            if 'mesh' not in n or (n.get('extras') or {}).get('kind') == 'joint_face':
                continue
            M = WM[i]
            for pr in g['meshes'][n['mesh']].get('primitives') or []:
                mat = g['materials'][pr['material']].get('name', '') if 'material' in pr else ''
                if mat in interiors or '_inside_' in mat:
                    continue
                pos_idx = (pr.get('attributes') or {}).get('POSITION')
                if pos_idx is None:
                    continue
                v = accessor(g, blob, pos_idx).astype(np.float64) @ M[:3, :3].T + M[:3, 3]
                if len(v):
                    lo = np.minimum(lo, v.min(axis=0))
                    hi = np.maximum(hi, v.max(axis=0))
                    found = True
        return (lo, hi) if found else None

    roots = sorted(set(range(len(nodes))) - {c for n in nodes for c in (n.get('children') or [])})
    if root is not None:
        hull_nodes = hull_descendants([root], exclude_turrets=True)
    else:
        hull_nodes = hull_descendants(roots or range(len(nodes)), exclude_turrets=True)
    res = collect_ext(hull_nodes)
    if res is None and root is not None:
        res = collect_ext(hull_descendants(roots or range(len(nodes)), exclude_turrets=True))
    if res is None:
        fallback_nodes = hull_descendants(roots or range(len(nodes)), exclude_turrets=False)
        res = collect_ext(fallback_nodes)
    if res is None:
        return None
    span = (res[1] - res[0]) * float(scale)
    # Godot ship frame: X=L, Z=W, Y=H
    return float(span[0]), float(span[2]), float(span[1])


def _inside_role_multiset(g):
    """Extract Counter of (role, channel) for inside_fixture_* / inside_panels_* / inside_<role>_<8hex>, stripping hashes."""
    counts = Counter()
    for im in g.get('images') or []:
        uri = str(im.get('uri') or im.get('name') or '')
        if not uri:
            continue
        base = os.path.basename(unquote(uri))
        m = _INSIDE_HASHED_IMG_RE.search(base) or _INSIDE_PLAIN_IMG_RE.search(base)
        if m:
            counts[(m.group(1).lower(), m.group(2).lower())] += 1
    for mat in g.get('materials') or []:
        nm = str(mat.get('name') or '')
        m = _INSIDE_HASHED_MAT_RE.search(nm)
        if m:
            counts[(m.group(1).lower(), 'material')] += 1
    return counts


def _decode_color0_slots(g, blob, attr):
    """Decode normalized COLOR_0 alpha micro-ID slots (uint8, uint16, and float32 decode identically)."""
    if 'COLOR_0' not in attr:
        return None
    acc = g['accessors'][attr['COLOR_0']]
    raw = accessor(g, blob, attr['COLOR_0'])
    if raw.ndim != 2 or raw.shape[1] < 4 or len(raw) == 0:
        return None
    ct = acc['componentType']
    if ct == 5121:      # UNSIGNED_BYTE
        alpha_norm = raw[:, 3].astype(np.float64) / 255.0
    elif ct == 5123:    # UNSIGNED_SHORT
        alpha_norm = raw[:, 3].astype(np.float64) / 65535.0
    elif ct == 5126:    # FLOAT
        alpha_norm = np.clip(raw[:, 3].astype(np.float64), 0.0, 1.0)
    else:
        top = float(np.iinfo(raw.dtype).max) if raw.dtype.kind == 'u' else 1.0
        alpha_norm = np.clip(raw[:, 3].astype(np.float64) / max(top, 1.0), 0.0, 1.0)
    slots = np.rint(alpha_norm * 255.0).astype(np.int64) // 32
    return set(int(v) for v in np.unique(slots).tolist())


def _color0_owner_slots(g, blob, code, turrets):
    """Map semantic exterior owner ('hull', 'parts', 'turret:<slot>:<socket>:<side>') -> union of decoded COLOR_0 slots."""
    nodes = g.get('nodes') or []
    _, parent = world_matrices(g)
    root = next((i for i, n in enumerate(nodes) if n.get('name') == code), None)
    interiors = set()
    if root is not None:
        interiors = set((nodes[root].get('extras') or {}).get('voidsworn_destruct', {}).get('interior_materials') or [])

    turret_by_idx = {t['node_index']: t for t in turrets}

    def owner_turret(idx):
        cur = idx
        seen = set()
        while cur is not None and cur not in seen:
            seen.add(cur)
            if cur in turret_by_idx:
                return turret_by_idx[cur]
            cur = parent.get(cur)
        return None

    owners = {}
    for i, node in enumerate(nodes):
        if 'mesh' not in node or (node.get('extras') or {}).get('kind') == 'joint_face':
            continue
        t_rec = owner_turret(i)
        for pr in g['meshes'][node['mesh']].get('primitives') or []:
            mat = g['materials'][pr['material']].get('name', '') if 'material' in pr else ''
            if mat in interiors or '_inside_' in mat:
                continue
            slots = _decode_color0_slots(g, blob, pr.get('attributes') or {})
            if slots is None:
                continue
            if t_rec is not None:
                okey = f'turret:{t_rec["slot"]}:{t_rec["socket"]}:{t_rec["side"]}'
            elif mat in (code + '_hull', 'hull'):
                okey = 'hull'
            elif mat in (code + '_parts', 'parts'):
                okey = 'parts'
            else:
                continue
            owners.setdefault(okey, set()).update(slots)
    return owners


def _hardpoint_inventory(g, turrets=None, side_eps=1e-4):
    """Count non-weapon hardpoints by kind/side and weapon hardpoints by (slot, weapon, arc) and (slot, socket, side)."""
    nodes = g.get('nodes') or []
    WM, parent = world_matrices(g)
    turret_by_idx = {t['node_index']: t for t in (turrets or [])}

    def owner_turret(idx):
        cur = parent.get(idx)
        seen = set()
        while cur is not None and cur not in seen:
            seen.add(cur)
            if cur in turret_by_idx:
                return turret_by_idx[cur]
            cur = parent.get(cur)
        return None

    kinds = Counter()
    sided = Counter()
    by_wslot = Counter()
    by_wsock = Counter()
    for i, n in enumerate(nodes):
        nm = str(n.get('name', ''))
        if not nm.startswith('hp_'):
            continue
        ex = n.get('extras') or {}
        m = re.fullmatch(HP_CONTRACT.NAME_PATTERNS['gun'], nm)
        if m:
            kinds['gun'] += 1
            slot, wk, arc = int(m.group(1)), m.group(2), m.group(3)
            by_wslot[(slot, wk, arc)] += 1
            t_rec = owner_turret(i)
            if t_rec is not None:
                side = t_rec['side']
                sock = str(ex.get('socket') or t_rec['socket'] or '')
            else:
                z = float(WM[i][2, 3])
                side = 'P' if z < -side_eps else ('S' if z > side_eps else 'C')
                sock = str(ex.get('socket') or '')
            by_wsock[(slot, wk, arc, sock, side)] += 1
        elif nm == 'hp_core':
            kinds['core'] += 1
        elif nm.startswith('hp_eng_'):
            kinds['engine'] += 1
        elif re.fullmatch(HP_CONTRACT.NAME_PATTERNS['bay'], nm):
            kinds['bay'] += 1
        elif nm.startswith('hp_breach_'):
            kinds['breach'] += 1
            if ex.get('side') in ('P', 'S'):
                sided[('breach', ex['side'])] += 1
        elif nm.startswith('hp_rcs_'):
            kinds['rcs'] += 1
            if ex.get('side') in ('P', 'S'):
                sided[('rcs', ex['side'])] += 1
        elif nm.startswith('hp_board_'):
            kinds['board'] += 1
            if ex.get('side') in ('P', 'S'):
                sided[('board', ex['side'])] += 1
    return kinds, sided, by_wslot, by_wsock


def _index_turrets_strict(turrets, label):
    """Map (slot, socket, side) -> turret record, failing loudly on any duplicate/ambiguous key."""
    out = {}
    probs = []
    for t in turrets:
        key = t['key']
        if key in out:
            probs.append(
                f'prior diff: ambiguous {label} turret match for key (slot={key[0]}, socket={key[1]!r}, side={key[2]!r}) '
                f'({out[key]["node"]} and {t["node"]})'
            )
            continue
        out[key] = t
    return out, probs


def prior_regression_diff(prior_path, new_g, new_blob, new_glb_path, *, code, cls, fac, weapons,
                          hangar=0, game_ship=None, length_world=None, expected_sha256=None, waivers_path=None):
    """Compare candidate GLB against an immutable prior-live ship directory/GLB.

    Matches nodes strictly by (slot, socket, side) (never node order) and hard-fails:
    - missing/ambiguous prior GLB, missing companion maps, or hash mismatch
    - hull height/bbox squash (>8%)
    - turret pivot-local shrink (>20% dim / <0.65x vol) or bloat (>25% dim / >1.40x vol)
    - dorsal-to-ventral flips
    - lost hardpoints or destruct machines/seams
    - dropped inside_fixture_* / inside_panels_* role multisets (8-hex hashes stripped)
    - decoded normalized COLOR_0 slot flattening/loss (uint8 vs uint16 clean)
    - KHR_mesh_quantization (or quantized TANGENT) re-introduction
    """
    import turret_scale_gate as TSG

    prior_g, prior_blob, prior_glb, meta, probs = _resolve_prior_glb(
        prior_path, code, new_glb_path=new_glb_path, expected_sha256=expected_sha256,
    )
    notes = []
    if prior_g is None or probs:
        return probs, notes, dict(ok=False, **(meta or dict(prior_glb=str(prior_path))), problems=list(probs))

    entry = dict(cls=cls, faction=fac)
    if length_world is not None:
        entry['length_world'] = length_world
    waivers = TSG.load_waivers(waivers_path) if waivers_path else TSG.load_waivers()

    p_meas = TSG.measure_turrets(prior_g, prior_blob, code=code, cls=cls, fac=fac, entry=entry, weapons=weapons, game_ship=game_ship)
    n_meas = TSG.measure_turrets(new_g, new_blob, code=code, cls=cls, fac=fac, entry=entry, weapons=weapons, game_ship=game_ship)

    # 1. Hull bbox squash (>8%).
    p_box = _hull_board_bbox(prior_g, prior_blob, code, p_meas['scale'])
    n_box = _hull_board_bbox(new_g, new_blob, code, n_meas['scale'])
    if p_box and n_box:
        for axis, p_val, n_val in (('L', p_box[0], n_box[0]), ('W', p_box[1], n_box[1]), ('H', p_box[2], n_box[2])):
            if p_val > 1e-6 and (p_val - n_val) / p_val > PRIOR_HULL_SQUASH_MAX:
                pct = (n_val / p_val - 1.0) * 100.0
                probs.append(
                    f'prior diff: hull bbox {axis} squashed {p_val:.3f}u -> {n_val:.3f}u '
                    f'({pct:+.1f}%, limit -{PRIOR_HULL_SQUASH_MAX * 100:.0f}%)'
                )

    # 2. Match turrets strictly by (slot, socket, side), never by node order.
    p_map, p_amb = _index_turrets_strict(p_meas['turrets'], 'prior')
    n_map, n_amb = _index_turrets_strict(n_meas['turrets'], 'candidate')
    probs.extend(p_amb)
    probs.extend(n_amb)

    weapon_slots = {(s, wk) for s, (wk, _) in enumerate(weapons or [])}
    for key, pt in sorted(p_map.items(), key=lambda kv: (str(kv[0][0]), str(kv[0][1]), str(kv[0][2]))):
        slot, sock, side = key
        if key not in n_map:
            if not weapon_slots or (slot, pt['weapon']) in weapon_slots:
                probs.append(
                    f'prior diff: missing turret (slot={slot}, socket={sock!r}, side={side!r}) '
                    f'for {pt["weapon"]} (was {pt["node"]})'
                )
            continue
        nt = n_map[key]
        # 3. Pivot-local shrink (>20% dim / <0.65x vol) or bloat (>25% dim / >1.40x vol).
        for axis, pv, nv in (('L', pt['loc_L'], nt['loc_L']), ('W', pt['loc_W'], nt['loc_W']), ('H', pt['loc_H'], nt['loc_H'])):
            if pv > 1e-6:
                ratio = nv / pv
                if ratio < 1.0 - PRIOR_TURRET_SHRINK_MAX:
                    probs.append(
                        f'prior diff: turret (slot={slot}, socket={sock!r}, side={side!r}) {pt["weapon"]} '
                        f'shrunk on {axis}: {pv:.3f}u -> {nv:.3f}u ({(ratio - 1.0) * 100.0:+.1f}%, limit -20%)'
                    )
                elif ratio > 1.0 + PRIOR_TURRET_BLOAT_MAX:
                    probs.append(
                        f'prior diff: turret (slot={slot}, socket={sock!r}, side={side!r}) {pt["weapon"]} '
                        f'bloated on {axis}: {pv:.3f}u -> {nv:.3f}u ({(ratio - 1.0) * 100.0:+.1f}%, limit +25%)'
                    )
        if pt['volume'] > 1e-9:
            vratio = nt['volume'] / pt['volume']
            if vratio < PRIOR_TURRET_VOL_MIN:
                probs.append(
                    f'prior diff: turret (slot={slot}, socket={sock!r}, side={side!r}) {pt["weapon"]} '
                    f'volume shrunk to {vratio:.2f}x (limit >= {PRIOR_TURRET_VOL_MIN:.2f}x)'
                )
            elif vratio > PRIOR_TURRET_VOL_MAX:
                probs.append(
                    f'prior diff: turret (slot={slot}, socket={sock!r}, side={side!r}) {pt["weapon"]} '
                    f'volume bloated to {vratio:.2f}x (limit <= {PRIOR_TURRET_VOL_MAX:.2f}x)'
                )
        # 4. Dorsal-to-ventral flips.
        prior_dorsal = pt['dorsal'] or pt['up_y'] >= TSG.DORSAL_UP_MIN
        new_ventral = (not nt['dorsal']) and (nt['up_y'] <= -TSG.DORSAL_UP_MIN or nt['y_top'] <= 0.0)
        if prior_dorsal and new_ventral:
            probs.append(
                f'prior diff: turret (slot={slot}, socket={sock!r}, side={side!r}) {pt["weapon"]} '
                f'flipped dorsal-to-ventral (prior up.y={pt["up_y"]:+.2f} y_top={pt["y_top"]:+.2f} -> '
                f'new up.y={nt["up_y"]:+.2f} y_top={nt["y_top"]:+.2f})'
            )

    # Check newly added T-slot turrets are not ventral-only (unless explicitly waived).
    for key, nt in sorted(n_map.items(), key=lambda kv: (str(kv[0][0]), str(kv[0][1]), str(kv[0][2]))):
        if key in p_map or nt['arc'] != 'T' or nt['dorsal']:
            continue
        slot, sock, side = key
        slot_has_dorsal = any(t['dorsal'] for t in n_meas['turrets'] if t['slot'] == slot)
        if not slot_has_dorsal and TSG.find_socket_waiver(waivers, code, 'ventral', sock, slot, nt['weapon']) is None:
            probs.append(
                f'prior diff: new T-slot turret (slot={slot}, socket={sock!r}, side={side!r}) {nt["weapon"]} '
                f'placed ventrally (up.y={nt["up_y"]:+.2f}, y_top={nt["y_top"]:+.2f})'
            )

    # 5. Lost hardpoints and destruct machines/seams.
    p_eps = max(1e-4, 0.01 * max(p_meas['extent_x'], 1e-3))
    n_eps = max(1e-4, 0.01 * max(n_meas['extent_x'], 1e-3))
    p_kinds, p_sided, p_wslot, p_wsock = _hardpoint_inventory(prior_g, p_meas['turrets'], p_eps)
    n_kinds, n_sided, n_wslot, n_wsock = _hardpoint_inventory(new_g, n_meas['turrets'], n_eps)
    for kind in ('core', 'engine', 'breach', 'rcs', 'board'):
        if n_kinds[kind] < p_kinds[kind]:
            probs.append(f'prior diff: lost hp_{kind} hardpoints ({p_kinds[kind]} -> {n_kinds[kind]})')
    if hangar > 0 and n_kinds['bay'] < p_kinds['bay']:
        probs.append(f'prior diff: lost hp_bay hardpoints ({p_kinds["bay"]} -> {n_kinds["bay"]})')
    for (kind, side), p_cnt in sorted(p_sided.items()):
        if n_sided[(kind, side)] < p_cnt:
            probs.append(f'prior diff: lost hp_{kind} on side {side} ({p_cnt} -> {n_sided[(kind, side)]})')
    expected_slot_tuples = {(s, wk, arc) for s, (wk, arc) in enumerate(weapons or [])}
    for wkey, p_cnt in sorted(p_wslot.items()):
        if expected_slot_tuples and wkey not in expected_slot_tuples:
            continue
        if n_wslot[wkey] < p_cnt:
            probs.append(
                f'prior diff: lost weapon hardpoints on slot {wkey[0]} ({wkey[1]} {wkey[2]}): '
                f'{p_cnt} -> {n_wslot[wkey]}'
            )
    for wskey, p_cnt in sorted(p_wsock.items()):
        slot, wk, arc, sock, side = wskey
        if expected_slot_tuples and (slot, wk, arc) not in expected_slot_tuples:
            continue
        if n_wsock[wskey] < p_cnt:
            probs.append(
                f'prior diff: lost weapon muzzle(s) on (slot={slot}, socket={sock!r}, side={side!r}) '
                f'{wk} {arc}: {p_cnt} -> {n_wsock[wskey]}'
            )

    p_root = next((n for n in prior_g['nodes'] if n.get('name') == code), None)
    n_root = next((n for n in new_g['nodes'] if n.get('name') == code), None)
    p_dest = (p_root.get('extras') or {}).get('voidsworn_destruct') or {} if p_root else {}
    n_dest = (n_root.get('extras') or {}).get('voidsworn_destruct') or {} if n_root else {}
    p_mach = len(p_dest.get('machines') or [])
    n_mach = len(n_dest.get('machines') or [])
    if p_mach > 0 and n_mach < p_mach:
        probs.append(f'prior diff: lost destruct machines ({p_mach} -> {n_mach})')
    p_seams = len(p_dest.get('seams') or [])
    n_seams = len(n_dest.get('seams') or [])
    if p_seams > 0 and n_seams < p_seams:
        probs.append(f'prior diff: lost destruct seams ({p_seams} -> {n_seams})')

    # 6. Dropped inside_fixture_* / inside_panels_* role multisets (8-hex hashes stripped).
    p_roles = _inside_role_multiset(prior_g)
    n_roles = _inside_role_multiset(new_g)
    for rkey, p_cnt in sorted(p_roles.items()):
        n_cnt = n_roles.get(rkey, 0)
        if n_cnt < p_cnt:
            probs.append(
                f'prior diff: dropped interior role multiset {rkey[0]} ({rkey[1]}): prior {p_cnt} -> new {n_cnt}'
            )

    # 7. Decoded normalized COLOR_0 slot flattening/loss (uint8 vs uint16 allowed cleanly; seam splits allowed).
    p_c0 = _color0_owner_slots(prior_g, prior_blob, code, p_meas['turrets'])
    n_c0 = _color0_owner_slots(new_g, new_blob, code, n_meas['turrets'])
    for owner, p_slots in sorted(p_c0.items()):
        if not p_slots:
            continue
        n_slots = n_c0.get(owner)
        if not n_slots:
            probs.append(f'prior diff: COLOR_0 dropped on {owner} (prior decoded slots {sorted(p_slots)})')
            continue
        lost = sorted(p_slots - n_slots)
        if lost:
            probs.append(
                f'prior diff: COLOR_0 slot flattening/loss on {owner}: '
                f'prior slots {sorted(p_slots)} -> new {sorted(n_slots)} (lost {lost})'
            )

    # 8. KHR_mesh_quantization (and quantized TANGENT) re-introduction.
    new_exts = set(new_g.get('extensionsRequired') or []) | set(new_g.get('extensionsUsed') or [])
    if 'KHR_mesh_quantization' in new_exts:
        probs.append('prior diff: KHR_mesh_quantization re-introduced in candidate GLB')
    for mi, mesh in enumerate(new_g.get('meshes') or []):
        for pi, pr in enumerate(mesh.get('primitives') or []):
            t_idx = (pr.get('attributes') or {}).get('TANGENT')
            if t_idx is not None:
                ct = new_g['accessors'][t_idx]['componentType']
                if ct != 5126:
                    probs.append(
                        f'prior diff: quantized TANGENT accessor (mesh {mi} prim {pi} componentType {ct}) '
                        f're-introduced in candidate GLB'
                    )
                    break

    notes.append(
        f'prior diff ({prior_glb.name} sha256={meta["prior_sha256"][:12]}): '
        f'matched {len(set(p_map) & set(n_map))}/{len(p_map)} turrets, '
        f'machines {p_mach}->{n_mach}, interior roles {sum(p_roles.values())}->{sum(n_roles.values())}'
    )
    summary = dict(
        ok=not probs,
        prior_glb=meta['prior_glb'],
        prior_sha256=meta['prior_sha256'],
        companion_map_count=len(meta['companion_maps']),
        hull_bbox_prior=list(p_box) if p_box else None,
        hull_bbox_new=list(n_box) if n_box else None,
        turrets_matched=len(set(p_map) & set(n_map)),
        turrets_prior=len(p_map),
        machines_prior=p_mach,
        machines_new=n_mach,
        interior_roles_prior={f'{k[0]}:{k[1]}': v for k, v in sorted(p_roles.items())},
        interior_roles_new={f'{k[0]}:{k[1]}': v for k, v in sorted(n_roles.items())},
        color0_slots_prior={k: sorted(v) for k, v in sorted(p_c0.items())},
        color0_slots_new={k: sorted(v) for k, v in sorted(n_c0.items())},
        problems=list(probs),
    )
    return probs, notes, summary


def main():
    try:
        shipj, out, kw = _parse_cli_args(sys.argv[1:])
    except ValueError as exc:
        print('[check] PROBLEM:', exc)
        sys.exit(2)
    TOL_FRAC = float(kw.get('tol', .012)); UNBAKED = kw.get('unbaked') == '1'
    ship = json.load(open(shipj)); code = ship.get('game_code') or ship['ship']; probs = []; notes = []
    weapons = gamedata.weapons(ship['game_ship'])
    cls = gamedata.ship_attr(ship['game_ship'], 'cls', default='Cruiser')
    fac = gamedata.ship_attr(ship['game_ship'], 'fac', default=ship.get('faction'))
    wing = cls == 'Squadron'
    hangar = int(gamedata.ship_attr(ship['game_ship'], 'hangar', default=0) or 0)
    req = HP_CONTRACT.required_points(weapons, cls, fac, hangar)
    expected_breach = req['breach']
    g, blob = read_glb(os.path.join(out, code + '.glb')); nodes = g['nodes']
    root = next((i for i, n in enumerate(nodes) if n.get('name') == code), None)
    if root is None or 'mesh' not in nodes[root]: probs.append(f'no ship node named {code} with a mesh'); return finish(out, code, probs, notes, {})
    for k in ('translation', 'rotation', 'scale', 'matrix'):
        if k in nodes[root]: probs.append(f'the ship node has a {k}: its mesh and hard points must be in the ship frame as written')
    extras = nodes[root].get('extras', {})
    contract = extras.get('voidsworn_destruct', {})
    interiors = contract.get('interior_materials', [])
    seams = contract.get('seams', [])
    if wing:
        if 'voidsworn_destruct' in extras: probs.append('wing carries an authored destruction contract')
    else:
        if contract.get('version') != 1: probs.append('no authored interior/seams contract version 1')
        if not seams: probs.append('no authored break seams')
    signatures = set()
    for seam in seams:
        try:
            p, n = np.array(seam['p'], float), np.array(seam['n'], float)
            if p.shape != (3,) or n.shape != (3,) or not np.isfinite([p, n]).all() or abs(np.linalg.norm(n) - 1) > .001: raise ValueError()
            if 'span' in seam and (len(seam['span']) != 2 or not np.isfinite(seam['span']).all() or seam['span'][0] >= seam['span'][1]): raise ValueError()
            if not np.allclose(n, [0, 1, 0] if 'span' in seam else [1, 0, 0], atol=.001): raise ValueError()
            signature = (tuple(np.round(p, 7)), tuple(n), tuple(seam.get('span', [])))
            if signature in signatures: raise ValueError()
            signatures.add(signature)
        except (KeyError, TypeError, ValueError): probs.append('invalid authored break seam')
    if seams and not any('span' not in s for s in seams): probs.append('no authored transverse break seam')
    T = []; PT = []; IT = []; rooms = []; interior_seen = set(); hull_seen = False
    WM, parent = world_matrices(g)
    turret_ids = [i for i, n in enumerate(nodes) if re.fullmatch(HP_CONTRACT.TURRET_PATTERN, str(n.get('name', ''))) or (n.get('extras') or {}).get('kind') == 'turret']
    def turret_parent(i):
        while i in parent:
            i = parent[i]
            if i in turret_ids:
                return i
        return None
    turn_meshes = [(i, n) for i, n in enumerate(nodes) if 'mesh' in n and turret_parent(i) is not None]
    prims = [(pr, None, False) for pr in g['meshes'][nodes[root]['mesh']]['primitives']]
    # issue 1543: a door lobe's mesh hangs under its hinge node (HARDPOINTS.md "Doors"); shut, it is part of the ship's surface
    lobe_ids = {i for i, n in enumerate(nodes) if re.fullmatch(r'door_\d+_lobe_\d+', str(n.get('name', '')))}
    turn_meshes += [(i, nodes[i]) for i, n in enumerate(nodes) if 'mesh' in n and parent.get(i) in lobe_ids]
    for i, n in turn_meshes: prims += [(pr, WM[i], 'skin' in n) for pr in g['meshes'][n['mesh']]['primitives']]
    for pr, M, flex in prims:
        pos = accessor(g, blob, pr['attributes']['POSITION']).astype(np.float64)
        if M is not None: pos = pos @ M[:3, :3].T + M[:3, 3]
        idx = accessor(g, blob, pr['indices']).reshape(-1, 3).astype(np.int64) if 'indices' in pr else np.arange(len(pos)).reshape(-1, 3)
        mat = g['materials'][pr['material']].get('name', '') if 'material' in pr else ''
        if wing and mat.startswith(code + '_inside_'):
            probs.append(f'wing carries interior surface {mat}')
        if mat in interiors:
            IT.append(pos[idx]); interior_seen.add(mat)
            if mat != code + '_inside_skin': rooms.append(pos[idx])
            continue
        T.append(pos[idx])
        trim = 'material' in pr and (g['materials'][pr['material']].get('extras') or {}).get('hull_surface')
        if mat == code + '_hull' and M is None: hull_seen = True
        # This is the same hull plating under its original UVs, not a new
        # obstacle for fitted points. Live holes use the turret footprint.
        elif flex and code == 'B21_11': pass
        elif trim and M is None: pass                 # issue 642: the hull's own glowing trim (the Eclipse rim line), marked by the paint stack
        else: PT.append(pos[idx])                     # every surface but the hull is a part surface (parts, glow, turrets)
    for i, n in enumerate(nodes):       # issue 4908: every drawn part, so also those that the fit lists above leave out
        if 'mesh' not in n or (n.get('extras') or {}).get('kind') == 'joint_face': continue
        for pr in g['meshes'][n['mesh']]['primitives']:
            mat = g['materials'][pr['material']].get('name', '') if 'material' in pr else ''
            if mat in interiors: continue
            at = pr['attributes']; read = lambda j: None if j is None else accessor(g, blob, j)
            pos = read(at['POSITION']).astype(np.float64) @ WM[i][:3, :3].T + WM[i][:3, 3]; idx = read(pr.get('indices'))
            idx = (np.arange(len(pos)) if idx is None else idx).reshape(-1, 3).astype(np.int64)
            fp, fn = frame_report(f'{n.get("name", i)} {mat}', pos, idx, read(at.get('NORMAL')), read(at.get('TANGENT')))
            probs.extend(fp); notes.extend(fn)
    if not hull_seen: probs.append(f'no {code}_hull surface: the hull cannot be told from the parts, so breach clearance cannot be measured')
    T = np.concatenate(T); A, B, C = T[:, 0], T[:, 1], T[:, 2]; lo, hi = T.reshape(-1, 3).min(0), T.reshape(-1, 3).max(0)
    PT = np.concatenate(PT) if PT else np.zeros((0, 3, 3))
    LEN = float(hi[0] - lo[0]); TOL = TOL_FRAC * LEN; VERTS = np.unique(T.reshape(-1, 3).round(6), axis=0)
    if not wing:
        if not IT: probs.append('no authored interior geometry')
        else:
            inside = np.concatenate(IT)
            area = np.linalg.norm(np.cross(inside[:, 1] - inside[:, 0], inside[:, 2] - inside[:, 0]), axis=1).sum() * .5
            if not np.isfinite(inside).all() or area <= 1e-10: probs.append('no usable authored interior geometry')
            notes.append(f'authored interiors: {len(inside)} triangles, {len(IT)} surfaces; authored seams: {len(seams)}')
        if not rooms: probs.append('no authored interior rooms: an inner liner alone is not comprehensive insides')
        else:
            room_geo = np.concatenate(rooms)
            if np.linalg.norm(np.cross(room_geo[:, 1] - room_geo[:, 0], room_geo[:, 2] - room_geo[:, 0]), axis=1).sum() <= 1e-10:
                probs.append('no authored interior rooms: room geometry has no area')
    if set(interiors) != interior_seen: probs.append('authored interior material list does not match its nonempty surfaces')
    # Interior Kit V2 (issue 1743, R416 Layer 3; RULEBOOK 5.4): an export whose insides the kit built carries interior UVs on every
    # room surface and, once painted, the faction's shared trim maps (albedo, ORM for occlusion, roughness and metal, a detail
    # normal) on every room material, within the interior triangle share. A legacy export (no interior_kit mark) is only reported.
    if not wing and IT:
        n_in = sum(len(t) for t in IT); n_all = n_in + len(T)
        share = n_in / max(n_all, 1)
        kit_v = int(contract.get('interior_kit', 0) or 0)
        room_prims = [pr for pr, _, _ in prims if 'material' in pr and g['materials'][pr['material']].get('name', '') in interiors
                      and g['materials'][pr['material']].get('name', '') != code + '_inside_skin']
        uv = sum(1 for pr in room_prims if 'TEXCOORD_0' in pr['attributes'])
        trimmed = []
        for m in sorted({g['materials'][pr['material']]['name'] for pr in room_prims}):
            mm = next(x for x in g['materials'] if x.get('name') == m); pbr = mm.get('pbrMetallicRoughness', {})
            if all(k for k in (pbr.get('baseColorTexture'), pbr.get('metallicRoughnessTexture'), mm.get('normalTexture'), mm.get('occlusionTexture'))):
                trimmed.append(m)
        n_room_mats = len({g['materials'][pr['material']]['name'] for pr in room_prims})
        notes.append(f'interior kit v{kit_v}: {n_in} interior triangles, {share * 100:.1f} percent of the ship; interior UVs on {uv} of '
                     f'{len(room_prims)} room surfaces; trim maps on {len(trimmed)} of {n_room_mats} room materials')
        if kit_v >= 2:
            if uv < len(room_prims): probs.append(f'interior kit v2: {len(room_prims) - uv} room surfaces have no interior UVs')
            if not UNBAKED and len(trimmed) < n_room_mats:
                probs.append(f'interior kit v2: {n_room_mats - len(trimmed)} room materials lack the shared interior trim maps (albedo, ORM, normal)')
            if share > INTERIOR_SHARE_MAX:      # rule 3.9: triangles are reported, never capped (Fable M6)
                notes.append(f'interior kit v2: NOTE interior triangles are {share * 100:.1f} percent of the ship, over the {INTERIOR_SHARE_MAX * 100:.0f} percent guide')
            if not UNBAKED:
                probs.extend(interior_palette(g, out, contract, fac, sorted({g['materials'][pr['material']]['name'] for pr in room_prims}), notes))
    for seam in seams:
        if len(seam.get('p', [])) != 3: continue
        p = np.array(seam['p'], float); n = np.array(seam.get('n', [0, 0, 0]), float)
        if n.shape != (3,): continue
        distances = (T.reshape(-1, 3) - p) @ n
        if distances.min() >= 0 or distances.max() <= 0: probs.append('authored break seam does not cross the hull')
    # issue 2404: the destruct v2 payload (segment labels, joint faces, room boxes; tools/recipe/destruct_v2.py), checked only
    # when the export carries it or the ship json switches it on (destruct_v2, off for every ship until the 11.6 proof)
    if not wing:
        v2_probs, v2_notes = DESTRUCT_V2.validate(g, blob, code, bool(ship.get('destruct_v2')))
        probs.extend(v2_probs); notes.extend(v2_notes)
    elif contract.get('v2') is not None or ship.get('destruct_v2'): probs.append('destruct v2 on a strike craft wing (wings carry no destruction contract)')
    notes.append(f'{len(T)} triangles ({len(PT)} on part surfaces), box x {lo[0]:.3f} to {hi[0]:.3f}, y {lo[1]:.3f} to {hi[1]:.3f}, z {lo[2]:.3f} to {hi[2]:.3f}')
    notes.append(f'ship length {LEN:.4f}: off-mesh limit {TOL_FRAC} of it, {TOL:.4f}; breach clearance at least {BREACH_CLEAR}')
    kids = set(nodes[root].get('children', [])); hps = [(i, n) for i, n in enumerate(nodes) if str(n.get('name', '')).startswith('hp_')]
    slot_problems, by_slot = export_slots.check(g, root, ship['game_ship'], weapons, req)
    probs.extend(slot_problems)
    count = {}; rows = []; TORP_BODY = {}
    origin_sides = {'rcs': set(), 'board': set()}
    for i, n in hps:
        before = len(probs)
        nm = n['name']; M = WM[i]; p = M[:3, 3].copy()
        par = parent.get(i); under = par if par in turret_ids and parent.get(par) == root else None
        if i not in kids and under is None: probs.append(f'{nm} is not a child of the ship node')
        if under is not None and not nm.startswith('hp_w'): probs.append(f'{nm} hangs under a turret: only weapon muzzles turn with a turret')
        R3 = M[:3, :3] / np.linalg.norm(M[:3, :3], axis=0)[None, :]
        fwd = R3 @ np.array((0, 0, -1.0)); up = R3 @ np.array((0, 1.0, 0)); row = dict(name=nm, p=[round(v, 4) for v in p], fwd=[round(v, 3) for v in fwd])
        if under is not None: row['turret'] = nodes[under]['name']
        if nm == 'hp_core':
            count['core'] = count.get('core', 0) + 1
            if not (np.all(p >= lo) and np.all(p <= hi)): probs.append('hp_core is outside the hull')
            rows.append(row); continue
        d = float(tri_dist(p, A, B, C).min()); row['off_mesh'] = round(d, 4)
        extras = n.get('extras') or {}
        m = re.fullmatch(HP_CONTRACT.NAME_PATTERNS['gun'], nm)
        aperture = extras.get('aperture') if nm.startswith('hp_eng_') else None
        if aperture is not None:
            exhaust = open_rectangular_exhaust(p, fwd, up, aperture, VERTS, TOL)
            row['exhaust'] = exhaust
            if not exhaust['ok']:
                probs.append(f'{nm} is not the centre of an open rectangular exhaust: {exhaust["why"]}')
        elif nm.startswith('hp_eng_') and (d > TOL or ship.get('check_engine_openings')):
            # issue 592: an engine point is the centre of its bell's exit, and an open bell has no mesh at its centre. It passes
            # when the authored bell is there: its rim on the exit plane at the recorded radius, all round, its throat upstream
            # and its exhaust path clear (open_bell); the 0.012 limit is not loosened for any point
            strict = bool(ship.get('check_engine_openings'))
            bell = open_bell(p, fwd, float(extras.get('radius') or 0), VERTS, TOL,
                             require_clear_mouth=strict, plane_fraction=.12 if strict else .25)
            row['bell'] = bell
            if not bell['ok']:
                probs.append(f'{nm} is not the centre of an open engine bell (distance to mesh {d:.4f}): {bell["why"]}')
        elif d > TOL and wing and m and m.group(2) == 'bombs':
            # A bomb launches from the open centre of its authored tube. Prove the rim, bore and clear exit.
            tube = open_bell(p, fwd, float(extras.get('radius') or 0), VERTS, TOL, require_clear_mouth=True)
            row['bomb_tube'] = tube
            if not tube['ok']:
                probs.append(f'{nm} is {d:.4f} off the mesh (limit {TOL:.4f}) and is not the centre of an open bomb tube: {tube["why"]}')
        elif d > TOL and extras.get('launch_along_bore'):
            # Issue 3752: a torpedo launches from the open centre of its authored bore. Prove the mouth, lip, throat and the
            # drawn round's clear launch by faces; the 0.012 limit is not loosened for any other point
            if not bore_launch(nm, extras, under):
                probs.append(f'{nm} is {d:.4f} off the mesh (limit {TOL:.4f}); launch_along_bore is only for a fixed forward torpedo')
            else:
                if TORP_BODY.get(fac, 0) == 0: TORP_BODY[fac] = torpedo_body(fac, cls, LEN)
                box_t = [(hi[k] - p[k]) / fwd[k] if fwd[k] > 1e-9 else (lo[k] - p[k]) / fwd[k] for k in range(3) if abs(fwd[k]) > 1e-9]
                bore = open_bore(p, fwd, float(extras.get('radius') or 0), T, TOL, TORP_BODY[fac], min(box_t) if box_t else 0.)
                row['bore'] = bore
                if not bore['ok']:
                    probs.append(f'{nm} is {d:.4f} off the mesh (limit {TOL:.4f}) and is not the centre of an open torpedo bore: {bore["why"]}')
                else:
                    notes.append(f'{nm}: open torpedo bore, {d:.4f} off the mesh: mouth {bore["mouth_min"]} R ({bore["mouth_sectors"]}/12), lip {bore["lip_sectors"]}/12, '
                                 f'throat {bore["throat"]} R, {bore["body"]} radius {bore["body_radius"]} clears by {bore["clearance"]} over {bore["reach"]}')
        elif 'iris' in extras or 'iris_exit' in extras:
            # The fixed socket frame stays fitted to the legacy lance. The
            # visual muzzle must meet its own inset, animated blade mesh.
            blades = [c for c in kids if nodes[c].get('name') == extras.get('iris')]
            e = np.asarray(extras.get('iris_exit', []), dtype=float)
            if (fac != 'ithar' or not m or m.group(2, 3) != ('pulsar', 'F') or under is not None or
                    len(blades) != 1 or e.shape != (3,) or not np.isfinite(e).all()):
                probs.append(f'{nm}: incomplete fixed bow Iris')
            else:
                bn = nodes[blades[0]]
                bm = g.get('meshes', [])[bn['mesh']] if 'mesh' in bn else {}
                if bm.get('extras', {}).get('targetNames') != ['IrisOpen'] or bn.get('extras', {}).get('gw_iris') != extras.get('socket'):
                    probs.append(f'{nm}: no matching IrisOpen blade mesh')
                else:
                    mat = WM[blades[0]]
                    pos = mat[:3, :3] @ e + mat[:3, 3]
                    ix = [pr['attributes']['POSITION'] for pr in bm['primitives']]
                    dist = min(float(np.linalg.norm(accessor(g, blob, i) @ mat[:3, :3].T + mat[:3, 3] - pos,
                                                    axis=1).min()) for i in ix)
                    row['iris_off_mesh'] = round(dist, 5)
                    if dist > TOL:
                        probs.append(f'{nm}: Iris exit is {dist:.4f} off the mesh of its blades (limit {TOL:.4f})')
        elif d > TOL: probs.append(f'{nm} is {d:.4f} off the mesh (limit {TOL:.4f})')
        if m:
            arc = m.group(3); count['gun'] = count.get('gun', 0) + 1
            if fwd[0] < -.05: probs.append(f'{nm} rests aimed backward (x {fwd[0]:+.2f})')
            if arc == 'P' and (p[2] > 0 or fwd[2] > .05): probs.append(f'{nm}: a port mount must sit and aim to port (z below 0)')
            if arc == 'S' and (p[2] < 0 or fwd[2] < -.05): probs.append(f'{nm}: a starboard mount must sit and aim to starboard (z above 0)')
            if arc == 'F' and fwd[0] < .5: probs.append(f'{nm}: a forward weapon must point forward')
        elif nm.startswith('hp_eng_'):
            count['engine'] = count.get('engine', 0) + 1
            if fwd[0] > -.7: probs.append(f'{nm}: an engine exit must point aft')
            if not n.get('extras', {}).get('radius'): probs.append(f'{nm} has no extras.radius')
            probs.extend(HP_CONTRACT.engine_metadata_problems(nm, n.get('extras') or {}))
        elif nm.startswith('hp_breach_'):
            count['breach'] = count.get('breach', 0) + 1; row['normal'] = [round(v, 3) for v in up]; ex = n.get('extras', {})
            sec, side = ex.get('section'), ex.get('side')
            if sec not in BREACH_SECTIONS: probs.append(f'{nm}: extras.section is {sec!r}, not one of {", ".join(BREACH_SECTIONS)}')
            if side not in ('P', 'S'): probs.append(f'{nm}: extras.side is {side!r}, not P or S')
            else:
                sg = -1 if side == 'P' else 1                 # port is -Z in the game frame
                if p[2] * sg <= 0: probs.append(f'{nm}: a {"port" if side == "P" else "starboard"} breach anchor sits on the other side (z {p[2]:+.3f})')
                if up[2] * sg < .5: probs.append(f'{nm}: +Y is not the outward normal (it points z {up[2]:+.2f} on the {"port" if side == "P" else "starboard"} side)')
            if len(PT):
                cl = float(tri_dist(p, PT[:, 0], PT[:, 1], PT[:, 2]).min()); row['clear'] = round(cl, 4)
                if cl < BREACH_CLEAR - 1e-5: probs.append(f'{nm} is {cl:.4f} from a part (at least {BREACH_CLEAR})')   # 1e-5: float32 rounding only
        elif re.fullmatch(HP_CONTRACT.NAME_PATTERNS['bay'], nm):
            count['bay'] = count.get('bay', 0) + 1
        elif nm.startswith('hp_rcs_'):
            count['rcs'] = count.get('rcs', 0) + 1; ex = n.get('extras', {})
            side = ex.get('side')
            if side not in ('P', 'S'): probs.append(f'{nm}: extras.side is {side!r}, not P or S')
            elif not p[2] * (-1 if side == 'P' else 1) > 0: probs.append(f'{nm}: a {"port" if side == "P" else "starboard"} braking origin sits on the other side (z {p[2]:+.3f})')
            if not fwd[0] >= .5: probs.append(f'{nm}: a braking origin must point forward (+X, thrust against the motion)')
            probs.extend(HP_CONTRACT.rcs_metadata_problems(nm, ex))
            if len(probs) == before: origin_sides['rcs'].add(side)
        elif nm.startswith('hp_board_'):
            count['board'] = count.get('board', 0) + 1; ex = n.get('extras', {})
            side = ex.get('side')
            if side not in ('P', 'S'): probs.append(f'{nm}: extras.side is {side!r}, not P or S')
            else:
                sg = -1 if side == 'P' else 1
                if not p[2] * sg > 0: probs.append(f'{nm}: a {"port" if side == "P" else "starboard"} boarding origin sits on the other side (z {p[2]:+.3f})')
                if not fwd[2] * sg >= .5: probs.append(f'{nm}: a boarding origin must point out of its own side')
            if len(probs) == before: origin_sides['board'].add(side)
        else: probs.append(f'{nm}: not a hard point name the contract defines')
        rows.append(row)
    # turrets (issue 560): every turret the kit marks reaches the glb as its own node with its turning mesh and its muzzles
    trows = []; tinfo = []; flank_seats = []; flank_muzzles = []
    for t in turret_ids:
        n = nodes[t]; nm = str(n.get('name', '')); ex = n.get('extras') or {}; M = WM[t]; p = M[:3, 3]
        R3 = M[:3, :3] / np.linalg.norm(M[:3, :3], axis=0)[None, :]; fwd = R3 @ np.array((0, 0, -1.0)); ax = R3 @ np.array((0, 1.0, 0))
        ch = n.get('children', [])
        mz = [c for c in ch if str(nodes[c].get('name', '')).startswith('hp_w')]
        k = re.fullmatch(HP_CONTRACT.TURRET_PATTERN, nm)
        if ex.get('skin_bone'):
            pending = list(ch)
            moving = []
            while pending:
                c = pending.pop()
                pending.extend(nodes[c].get('children', []))
                if 'mesh' in nodes[c]:
                    moving.append(c)
            skin = g.get('skins', [])[nodes[moving[0]]['skin']] if len(moving) == 1 and 'skin' in nodes[moving[0]] else {}
            names = {nodes[j].get('name') for j in skin.get('joints', [])}
            joints_ok = names == {ex['skin_bone'], ex.get('skin_anchor')} and len(skin.get('joints', [])) == 2
            if ex.get('skin_role') != 'weapon':
                if code != 'B21_11' or len(mz) != 1 or not joints_ok or not 30 <= ex.get('skin_yaw', 0) <= 40:
                    probs.append(f'{nm}: expected one flank skin with a fixed joint, an aim joint, and one fitted mouth')
                flank_seats.append(ex.get('flank_seat', 0))
                for c in mz:
                    point = nodes[c]; hx = point.get('extras') or {}
                    f = -WM[c][[0, 2], 2]; f /= max(np.linalg.norm(f), 1e-9)
                    if (hx.get('weapon'), hx.get('arc')) != ('tendril', 'T') or hx.get('socket') != ex.get('id') or not k or hx.get('turret') != int(k.group(1)) \
                            or not 0 < hx.get('radius', 0) < LEN * .05 or np.dot(f, fwd[[0, 2]]) < .999:
                        probs.append(f'{point["name"]}: expected a fitted tendril mouth facing along {nm}')
                    flank_muzzles.append(c)
                tinfo.append(dict(name=nm, id=ex.get('id'), skin_yaw=ex.get('skin_yaw'), muzzles=[nodes[c]['name'] for c in mz]))
                continue
            has_mesh = joints_ok and nodes[moving[0]].get('name') == nm + '_turn'
            # R1B and R2B still identify the run 2 comparison exports.
            if fac != 'ithar' or ex.get('weapon_skin') not in ('R1B', 'R2B', 'ribbon_knot') or ex.get('skin_yaw') != 180.:
                probs.append(f'{nm}: invalid tracking ribbon rig')
        else:
            has_mesh = any('mesh' in nodes[c] and nodes[c].get('name') == nm + '_turn' for c in ch)
        trows.append(dict(name=nm, extras=ex, has_mesh=has_mesh, muzzles=len(mz)))
        d = float(tri_dist(p, A, B, C).min())
        if d > TOL: probs.append(f'{nm}: its pivot is {d:.4f} off the mesh (limit {TOL:.4f}): the turret must turn about its own ring')
        if fwd[0] < -.05: probs.append(f'{nm} rests aimed backward (x {fwd[0]:+.2f}): no gun faces backward (RULEBOOK 4.2)')
        tinfo.append(dict(name=nm, id=ex.get('id'), socket=ex.get('socket'), p=[round(v, 4) for v in p], fwd=[round(v, 3) for v in fwd],
                          axis=[round(v, 3) for v in ax], arc=[ex.get('arc_lo'), ex.get('arc_hi')], muzzles=[nodes[c]['name'] for c in mz], off_mesh=round(d, 4)))
    if flank_seats and (sorted(flank_seats) != list(range(1, 7)) or set(flank_muzzles) != {
            i for i, n in hps if (n.get('extras') or {}).get('weapon') == 'tendril' and n['extras'].get('arc') == 'T'}):
        probs.append('B21_11 needs six unique flank seats and all-round tendril points only at their mouths')
    probs += chorus_shell_problems(ship, code, flank_seats, kw.get('src'), install=kw.get('install') == '1')
    probs += HP_CONTRACT.turret_problems(trows)
    marked = set(g.get('asset', {}).get('extras', {}).get('turrets_marked') or [])
    for e in ship.get('parts', []):
        if e.get('part') == 'turret':
            marked.add(e['name'])
            if e.get('pair'): marked.add(e['name'] + '_s')
    have = {str(nodes[t].get('extras', {}).get('id')) for t in turret_ids} | {str(nodes[t].get('extras', {}).get('socket')) for t in turret_ids}
    for tid in sorted(marked):
        if tid not in have: probs.append(f'turret {tid} is marked by the kit but the export merged it into the ship mesh (no turret node of its own)')
    for i, n in hps:
        sock = (n.get('extras') or {}).get('socket')
        if sock in marked and parent.get(i) == root:
            probs.append(f'{n["name"]}: a muzzle of turret {sock} hangs on the ship node, so it would not turn with its barrels (merged turret)')
    notes.append(f'turrets: {len(turret_ids)} written ({", ".join(t["name"] + " " + str(t["id"]) for t in tinfo) or "none"}); marked by the kit: {sorted(marked) or "none"}')
    if count.get('core', 0) > 1: probs.append('more than one hp_core')
    for prob in HP_CONTRACT.missing_required(count, weapons, cls, fac, hangar): probs.append(prob)
    probs.extend(HP_CONTRACT.missing_sides(req, origin_sides))
    breach_ex = [n.get('extras', {}) for i, n in hps if str(n.get('name', '')).startswith('hp_breach_')]
    for prob in HP_CONTRACT.check_breach_layout([(ex.get('section'), ex.get('side')) for ex in breach_ex]):
        probs.append(prob)
    unb = bool(g.get('asset', {}).get('extras', {}).get('unbaked'))
    if unb and not UNBAKED: probs.append('this is an unbaked test export (no maps): not a game ship folder')
    imgs = [im.get('uri') for im in g.get('images', [])]
    if not unb and not imgs: probs.append('the glb names no maps')
    for i, u in enumerate(imgs):
        if 'bufferView' in g['images'][i] or str(u or '').startswith('data:'): continue      # embedded: checked by the lossless gate below
        if not u or not os.path.exists(os.path.join(out, u)): probs.append(f'map {u} is named by the glb but is not in the folder')
    # issue 2391: the lossless gate. Every normal and ORM map (hull, parts, interior trim, embedded) is read by its role in the
    # materials and its real bytes, never its name; the stage 5 source maps too (src=JOB), since export7 re-encodes a lossy
    # source as PNG. O1_37 is the named exception (lossless_maps.json), reported, never failed.
    lp, ln, lrows = LOSSLESS.glb_problems(g, blob, out, code); probs.extend(lp); notes.extend(ln)
    if not unb:
        sp, sn = LOSSLESS.source_problems(kw.get('src'), ship.get('cell') or ship['ship'], code, need=bool(kw.get('src')) and ship.get('bake') == 'stack')
        probs.extend(sp); notes.extend(sn)
    # Artoo on PR 1724: the hull and parts maps are measured as written, against the R411 band floor (stage 7's own report
    # target when it ran with maps=); a smaller older bake is never upscaled, so it fails here until stage 5 rebakes it
    # Board audit on PR 1724: strike craft are checked too (their band is 1024, the point of R411 for craft), and both sides of
    # every map count: a 4096 x 2048 map is under a 4096 target. R555 (Ryan Dec 6 2026): the band is a floor, never a ceiling,
    # so a map larger than its band passes (reported in the notes). A trim+mask pilot ship (issue 3065) is checked for its
    # trim sheet and mask instead (trim_mask_problems).
    if not unb and trim_mask_ship(ship):
        tp, tn = trim_mask_problems(ship, out, code, imgs); probs.extend(tp); notes.extend(tn)
    elif not unb:
        probs.extend(trim_mask_refused(ship))
        rep = os.path.join(out, code + '_export.json')
        target = json.load(open(rep)).get('maps_target') if os.path.exists(rep) else None
        target = target or HP_CONTRACT.map_size(cls, ship.get('length_world'))
        sizes = {}
        for u in imgs:
            if u and os.path.exists(os.path.join(out, u)) and re.fullmatch(re.escape(code) + r'(_parts)?_(base|orm|normal|emission|emissive)\.\w+', u):
                wh = image_size(os.path.join(out, u))
                # Artoo on PR 1724: a map whose size cannot be read fails loudly, never skipped
                if wh: sizes[u] = tuple(wh)
                else: probs.append(f'map {u} size could not be read from its header (not a readable PNG or JPEG)')
        under, over = map_floor_split(sizes, target)
        notes.append(f'maps measured: {", ".join(f"{u} {v[0]}x{v[1]}" for u, v in sorted(sizes.items())) or "none"} (floor {target})')
        if under: probs.append(f'maps under the {target} floor on a side (a smaller source bake; rebake at stage 5): ' + ', '.join(f'{u} {sizes[u][0]}x{sizes[u][1]}' for u in under))
        if over: notes.append(f'maps over the {target} floor (allowed, R555: bands are minimums): ' + ', '.join(f'{u} {sizes[u][0]}x{sizes[u][1]}' for u in over))
    mp = os.path.join(out, 'manifest_entry.json')
    if not os.path.exists(mp):
        probs.append('no manifest_entry.json: the export must write the point counts into the ship\'s manifest entry')
    else:
        entry = json.load(open(mp, encoding='utf-8'))
        if entry.get('hardpoints') != count:
            probs.append(f'manifest_entry.json hardpoints {entry.get("hardpoints")} do not match the written points {count}')
        if entry.get('breaches') != count.get('breach', 0):
            probs.append(f'manifest_entry.json breaches {entry.get("breaches")} do not match the written {count.get("breach", 0)}')
        if entry.get('cls') != cls:
            probs.append(f'manifest_entry.json cls {entry.get("cls")!r} is not {cls!r} (Godot)')
        if wing:
            wanted_role = None if unb else ship['game_ship']
            if entry.get('wing_role') != wanted_role or entry.get('faction') != HP_CONTRACT.faction_key(fac):
                probs.append('manifest_entry.json wing faction or role differs from the recipe')
    prior_summary = None
    prior_arg = kw.get('prior_glb')
    if prior_arg is not None:
        p_probs, p_notes, prior_summary = prior_regression_diff(
            prior_arg, g, blob, os.path.join(out, code + '.glb'),
            code=code, cls=cls, fac=fac, weapons=weapons, hangar=hangar,
            game_ship=ship['game_ship'],
            length_world=ship.get('length_world'),
            expected_sha256=kw.get('prior_sha256'),
            waivers_path=kw.get('waivers'),
        )
        probs.extend(p_probs)
        notes.extend(p_notes)
    info = dict(cls=cls, faction=HP_CONTRACT.faction_key(fac), expected_breach=expected_breach,
                required=req, weapons=[dict(slot=s, weapon=wk, arc=arc, hard_points=sorted(by_slot.get(s, []))) for s, (wk, arc) in enumerate(weapons)],
                hardpoints=count, maps=imgs, map_formats=lrows, tolerance=TOL, tolerance_of_length=TOL_FRAC, ship_length=LEN, breach_clearance=BREACH_CLEAR, rows=rows, turrets=tinfo)
    if prior_summary is not None:
        info['prior_diff'] = prior_summary
    return finish(out, code, probs, notes, info)

def finish(out, code, probs, notes, info):
    ok = not probs; json.dump(dict(ok=ok, problems=probs, notes=notes, **info), open(os.path.join(out, code + '_check.json'), 'w'), indent=1)
    for n in notes: print('[check]', n)
    for w in info.get('weapons', []): print(f"[check] slot {w['slot']} {w['weapon']} {w['arc']}: {len(w['hard_points'])} hard points")
    print('[check] hard points:', json.dumps(info.get('hardpoints', {})))
    for p in probs: print('[check] PROBLEM:', p)
    print('PASS' if ok else 'FAIL', f'{code} game export:', 'every required point is there and every hard point passes the mesh checks' if ok else f'{len(probs)} problems')
    sys.exit(0 if ok else 1)

if __name__ == '__main__':
    main()
