# Ship recipe, stage 7: the game export, automated (issue 209 round 7; FINDINGS R155, R156: the recipe writes the hard points as a
# required output, and the effects are built to that contract).
# From a ship's baked blend (stage 5) and its ship json, with no hand steps, this writes the game's ship folder
# (godot/assets/ships/README.md, tools/blender/a4/K1_DECISIONS.md):
#   <CODE>.glb             one ship node <CODE> (one mesh; surfaces <CODE>_hull, <CODE>_parts, <CODE>_glow) with an empty child node per
#                          hard point; the maps are outside the glb, by relative URI, as the A4 ships have them. Each turret
#                          (issue 560) is its own child node turret_<n> at its ring centre (+Y the turning axis, -Z the rest aim),
#                          with its turning mesh turret_<n>_turn and its muzzles (hp_w) under it; the ring stays in the ship mesh
#   <CODE>_base.png, <CODE>_orm.png, <CODE>_normal.png          the hull atlas (albedo sRGB; R occlusion, G roughness, B metal; normal)
#   <CODE>_parts_base.png, <CODE>_parts_orm.png, <CODE>_parts_normal.png  the sheet parts atlas
#   <CODE>_export.json     what was written: every hard point, the weapon slots, triangles, every file with its size and sha256
# Hard points (frame: +X bow, +Y up, -Z port, as every game ship):
#   hp_w<slot>_<weapon>_<arc>_<n>   one per weapon muzzle of every socket that has a "slot" in the ship json (the barrel tips and
#                                   launch mouths the kit registered while building): node -Z along the barrel, +Y away from the hull
#   hp_eng_<n>                      one per engine exit: -Z out of the bell (aft), extras.radius the bell radius
#   hp_bay_<n>                      one per hangar mouth the hull module registers (register_bay): -Z the launch direction
#   hp_breach_<n>                   breach anchors on open hull, clear of parts, counted by class and faction from one table
#                                   (tools/blender/kits/shared/hardpoints.py; docs/ship_pipeline/HARDPOINTS.md): +Y the outward
#                                   surface normal, spread over prow, mid and eng
#   hp_core                         the hull's centre of mass
#   hp_rcs_<n>                      braking puff origins: two, one port and one starboard on the forward half, -Z the braking thrust
#   hp_board_<n>                    boarding origins: two, one port and one starboard on the mid hull, -Z out toward the target
# The weapon kind and arc of each slot are read from the game's own data.js (the ship json names the ship: "game_ship"), so the
# names can never drift from the rules. tools/recipe/check_export.py then reads the written glb back and fails the export when a
# required point is missing (including the breach count for the hull's class and faction) or a hard point is off the mesh.
# The export also writes manifest_entry.json for this ship: the point counts, class, band and files, ready to merge into
# godot/assets/ships/manifest.json.
# usage: blender -b CELL.blend -P export7.py -- SHIP_JSON OUT_DIR [maps=N] [unbaked=1]
# Issue 2651: only the private pilot capture uses preview=1, with both paths under its preview root.
#   maps: by default the R411 band rule is a FLOOR for warships (hardpoints.map_size: 4096 flagships and battleships, 2048
#   escorts, issue 1680; R555, Ryan Dec 6 2026: bands are minimums, never ceilings), so the stage 5 bake's own size is
#   written, never shrunk to the band (a 4096 cruiser bake exports at 4096). R592 (Ryan Dec 21 2026, #4286): Squadron
#   strike craft are capped at 1024 by default with resize-down enabled. maps=N overrides either default and resizes every
#   map down to N for a test or a hand run and the log says so.
#   unbaked=1 is for testing the geometry and hard points on a build that has not been baked (no maps are written and the
#   export json says so; check_export.py fails such a folder unless it is told the same).
#   contact=1 retains source part IDs for contact_check.py. Private preview exports do this by default.
import os, sys, json, math, struct, hashlib, shutil, time, random, re
import bpy, bmesh
import numpy as np
from mathutils import Vector, Matrix
from mathutils.bvhtree import BVHTree

HERE = os.path.dirname(os.path.abspath(__file__)); REPO = os.path.normpath(os.path.join(HERE, '..', '..'))
SHARED = os.path.normpath(os.path.join(REPO, 'tools', 'blender', 'kits', 'shared'))
sys.path.insert(0, SHARED)
import hardpoints as HP_CONTRACT
a = sys.argv[sys.argv.index('--') + 1:]
SHIPJ, OUT = a[0], a[1]; kw = dict(x.split('=', 1) for x in a[2:] if '=' in x)
UNBAKED = kw.get('unbaked') == '1'
with open(SHIPJ, encoding='utf-8') as source:
    ship = json.load(source)
CODE = ship.get('game_code') or ship['ship']; GAME = ship.get('game_ship')
ARC_DEG = {'F': 30, 'T': 135, 'P': 60, 'S': 60}       # as tools/blender/a4/ships.py: half-angle of the firing arc from the rest direction
MOUNT_SIZE = dict(casemate='M', drum_rack='M', turret='S', bow_battery='M')   # a socket's "mount" key overrides
BREACH_SECTIONS = (('prow', .215, .47), ('mid', -.10, .16), ('eng', -.44, -.14))   # x ranges
BREACH_CLEAR = .030                                  # an anchor keeps this far from every part

def status(text):      # the stage file reads this (a Blender exit code is not something to lean on)
    os.makedirs(OUT, exist_ok=True)
    with open(os.path.join(OUT, 'export_status.txt'), 'w', encoding='utf-8') as out:
        out.write(text + '\n')

def die(msg, record=True):
    print('[export7] FAILED:', msg, flush=True)
    if record:
        status('FAILED: ' + msg)
    sys.exit(2)

sys.path.insert(0, HERE)
import paint_guard
sc = bpy.context.scene
PREVIEW = kw.get('preview') == '1'
CONTACT = kw.get('contact', '1' if PREVIEW else '0') == '1'
try:
    PAINT_VARIANT = paint_guard.export_variant(bpy.data.filepath, sc, OUT, preview=PREVIEW)
except (OSError, ValueError) as e:
    die(str(e), record=not PREVIEW)  # An invalid preview path must not get even a status file.
if not UNBAKED:
    from PIL import Image
    from paint_stack import triangulate_for_tangents
if not GAME: die('the ship json has no "game_ship" (the ship id in data.js)')
import gamedata
import export_map_policy
try: WEAPONS = gamedata.weapons(GAME)      # [(kind, arc), ...] in slot order, from the Godot HULLS table
except ValueError as e: die(str(e))
CLS = gamedata.ship_attr(GAME, 'cls', default='Cruiser')
_scene_len = sc.get('r209_length_world')
_map_length = _scene_len if _scene_len else ship.get('length_world')
try:
    MAP_POLICY = export_map_policy.resolve_map_policy(CLS, _map_length, kw)
except ValueError as e:
    die(str(e))
MAPS, RESIZE_DOWN, MAPS_WHY = MAP_POLICY
print('[export7] maps %d (%s)' % (MAPS, MAPS_WHY), flush=True)
FAC = gamedata.ship_attr(GAME, 'fac', default=ship.get('faction'))
WING = CLS == 'Squadron'
if WING:
    FAC = HP_CONTRACT.faction_key(FAC)
HANGAR = int(gamedata.ship_attr(GAME, 'hangar', default=0) or 0)
EXPECTED_BREACH = HP_CONTRACT.expected_breach(CLS, FAC)
if gamedata.ship_attr(GAME, 'base') and (sc.get('r209_game_ship') != GAME or CODE != GAME):
    die('a named variant needs its own built blend and game_code equal to its data.js id')
if sc.get('r209_game_ship') and sc['r209_game_ship'] != GAME:
    die(f'this blend was built for {sc["r209_game_ship"]}, not {GAME}: rebuild the selected variant')
if 'r209_hp' not in sc: die('this blend has no hard point data (scene r209_hp): rebuild it with the current hull module')
# the class length: a build sheet writes it into the blend (r209_length_world, its one home); other ships keep it in the json
LENGTH_WORLD = float(sc.get('r209_length_world') or ship.get('length_world', 0) or 0)
HP = json.loads(sc['r209_hp'])
os.makedirs(OUT, exist_ok=True); t0 = time.time(); status('RUNNING')

# ---------------------------------------------------------------------------------------------------------------- turrets (issue 560)
# RULEBOOK 6.17 (R219): turret guns turn to face their target. A turret leaves the export as its own node turret_<n> (pivot at the
# ring centre, +Y the turning axis, -Z the rest aim), its turning mesh turret_<n>_turn and its muzzles (hp_w) as its children;
# docs/ship_pipeline/HARDPOINTS.md "Turrets". The blend marks a turret with an empty <id>_turret (turret=1) whose children are the
# turning meshes (tools/blender/kits/shared/turrets.py); a kit that names its turning pieces instead (TURRET_TURN in its kit.py)
# is marked here, in memory, before anything is read. Casemates and broadside guns are never turrets: they stay in the ship mesh.
import ast
import turrets as TURRETS

def kit_turret_turn(path):
    """the TURRET_TURN tuple a faction kit declares (read, not imported: the kit imports the build library at its top)"""
    if not os.path.exists(path): return None
    for node in ast.parse(open(path, encoding='utf-8').read()).body:
        if isinstance(node, ast.Assign) and any(getattr(t, 'id', '') == 'TURRET_TURN' for t in node.targets):
            return tuple(ast.literal_eval(node.value))
    return None

KIT_TURN = kit_turret_turn(os.path.join(REPO, 'tools', 'blender', 'kits', str(ship.get('faction', '')), 'kit.py'))
if KIT_TURN:
    try: TURRETS.mark_from_parts(sc, ship.get('parts', []), KIT_TURN, WEAPONS)
    except ValueError as e: die(str(e))
PIVOTS = TURRETS.pivots(sc)
TURNING = {o.name for _, ms in PIVOTS for o in ms}
for pv, ms in PIVOTS:
    if not ms: die(f'turret {pv.name} has no turning mesh under it')
TURRETS_MARKED = [pv.name[:-len('_turret')] if pv.name.endswith('_turret') else pv.name for pv, _ in PIVOTS]
# issue 1543 (Ryan, Nov 21 2026: a flesh door "in sections with the opening spreading from the middle", closed between launches):
# a door's lobes leave the blend as their own objects (door_lobe=1, kit.py emit) with the hinge in world space; here each door is
# a node door_<n> at the mouth's centre (+Y out of the mouth, extras: the bay it opens for) and each lobe a node
# door_<n>_lobe_<k> at its hinge (-Z toward the centre, +Y out, +X the hinge line: a turn of open_deg about +X opens it), its
# mesh door_<n>_lobe_<k>_mesh under it. HARDPOINTS.md "Doors".
DOOR_SRC = {}
for o in sc.objects:
    if o.type == 'MESH' and o.get('door_lobe') and not o.hide_render:
        DOOR_SRC.setdefault(str(o['door']), []).append(o)
for fid, obs in DOOR_SRC.items():
    if len({int(o.get('door_bay', -1)) for o in obs}) != 1 or int(obs[0].get('door_bay', -1)) < 0:
        die(f'door {fid}: its lobes name no single bay (door_bay)')
    obs.sort(key=lambda o: int(o['door_k']))
DOORS = sorted(DOOR_SRC.items(), key=lambda kv: int(kv[1][0]['door_bay']))

def door_frame(o):
    """the door points of a lobe in the blend's world now: the build wrote them in its own frame (door_src: the lobe's vertices
    then); the stages since moved and scaled the ship, so the affine map from those vertices to the lobe's world vertices now
    (least squares, every vertex) carries the hinge, centre and axes with it. Dies when the map does not fit (a lobe reshaped)."""
    import numpy as np
    src = np.array(list(o['door_src']), dtype=float).reshape(-1, 3)
    now = np.array([list(o.matrix_world @ v.co) for v in o.data.vertices], dtype=float)
    if len(src) != len(now): die(f'door lobe {o.name}: {len(now)} vertices now, {len(src)} when built')
    A = np.hstack([src, np.ones((len(src), 1))])
    X, *_ = np.linalg.lstsq(A, now, rcond=None)
    err = float(np.abs(A @ X - now).max()); size = float(np.ptp(now, axis=0).max())
    if err > 1e-3 * max(size, 1e-6) + 1e-6: die(f'door lobe {o.name}: the build-to-export move does not fit (off by {err:.5f})')
    pt = lambda p: Vector((np.array(list(p) + [1.0]) @ X).tolist())
    dv = lambda d: Vector((np.array(list(d) + [0.0]) @ X).tolist()).normalized()
    return dict(hinge=pt(o['door_hinge']), centre=pt(o['door_centre']), axis=dv(o['door_axis']), out=dv(o['door_out']))
DOOR_LOBES = {o.name for _, obs in DOORS for o in obs}
SAC_SEATS = sorted((o for o in sc.objects if o.get('flank_sac')), key=lambda o: o['flank_sac'])
if SAC_SEATS:
    sys.path.insert(0, os.path.dirname(SHARED))
    from chorus import flank_rig
    if CODE != 'B21_11' or [o['flank_sac'] for o in SAC_SEATS] != list(range(1, 7)):
        die('B21_11 flank skin needs all six authored seats')
SAC_SKINS = []
SAC_WELLS = []   # the hollow under each sac skin (flank_rig.clip_wells)
GW_FLEX = any(pv.get('gw_flex_mount') for pv, _ in PIVOTS)
ARK_BREACH_FRAMES = {}
if GW_FLEX and CODE == 'I8_37':
    # Removing the projecting optics changes the nearest-clear-point search.
    # Keep the Ark's fitted breach marks, but still prove their real clearance.
    path = os.path.join(os.path.dirname(SHARED), 'ithar', 'weapon_hardpoints_2964.json')
    with open(path, encoding='utf-8') as f:
        ARK_BREACH_FRAMES = {name: xf for name, xf in json.load(f)['node_frames'][CODE].items()
                             if name.startswith('hp_breach_')}
SAC_SLOT = WEAPONS.index(('tendril', 'T')) if SAC_SEATS else -1

# ---------------------------------------------------------------------------------------------------------------- the ship mesh
src = [o for o in sc.objects if o.type == 'MESH' and not o.hide_render and not o.get('proxy')
       and (not WING or o.get('role') != 'interior')]
hull_src = [o for o in src if o.get('role') == 'hull']; part_src = [o for o in src if o.get('role') not in ('hull', 'interior')]
if not hull_src: die('no hull in this blend')
destruction = dict(interior_materials=[])
if not WING:
    if not any(o.get('role') == 'interior' for o in src): die('no authored interior in this blend')
    if not sc.get('r209_t_lines'): die('no authored break seams in this blend')
    # Issue 618: the older contract has at most one longitudinal seam.
    longitudinal = json.loads(sc['r209_l_lines']) if 'r209_l_lines' in sc else ([list(sc['r209_l_line'])] if list(sc.get('r209_l_line', [])) else [])
    if any(len(v) != 3 for v in longitudinal): die('invalid authored longitudinal break seam')
    # A transverse seam's path uses [x, z] points in the GLB ship frame.
    paths = json.loads(sc.get('r209_t_paths', 'null')) or [None] * len(sc['r209_t_lines'])
    seams = [dict(p=[float(x), 0, 0], n=[1, 0, 0], **({'path': [[float(px), float(-py)] for px, py in pth]} if pth else {}))
             for x, pth in sorted(zip(sc['r209_t_lines'], paths), key=lambda t: t[0])]
    for v in longitudinal:
        z, x0, x1 = map(float, v)
        seams.append(dict(p=[0, z, 0], n=[0, 1, 0], span=[x0, x1]))
    destruction = dict(version=1, seams=seams, interior_materials=[])

def machine_boxes():
    """issue 600 (R226, RULEBOOK 5.17): where each machine sits, so a death rides it whole with one piece. The build stamps
    machine=1 on every object of a machine part (the faction kit's MACHINES, tools/blender/build_sheets/kit.py); the objects
    of one part share grp. Each part's box is its fixed objects' bounds in the GLB ship frame (a turret's turning mesh is
    its own node and rides whole by itself). The runtime (fx_death.gd) reads these boxes, never a list of part names."""
    dg = bpy.context.evaluated_depsgraph_get(); out = {}
    for o in src:
        if not o.get('machine') or o.name in TURNING: continue
        oe = o.evaluated_get(dg); me = oe.to_mesh()
        pts = [o.matrix_world @ v.co for v in me.vertices]; oe.to_mesh_clear()
        if not pts: continue
        g = str(o.get('grp') or o.name)
        row = out.setdefault(g, dict(name=g, kind=str(o.get('part_kind', '')), lo=[1e9] * 3, hi=[-1e9] * 3))
        for p in pts:
            q = (p.x, p.z, -p.y)      # Blender Z up to the GLB frame, as the seams
            for i in range(3): row['lo'][i] = min(row['lo'][i], q[i]); row['hi'][i] = max(row['hi'][i], q[i])
    return [dict(r, lo=[round(v, 6) for v in r['lo']], hi=[round(v, 6) for v in r['hi']]) for _, r in sorted(out.items())]

if not WING:
    destruction['machines'] = machine_boxes()

# issue 2404: destruct v2 (segment labels, joint faces, room boxes; tools/recipe/destruct_v2.py, plan section 11.2) is written
# only for a ship whose ship json sets "destruct_v2": true. The switch is off for every ship until the 11.6 proof slice; a
# ship without it exports exactly as before.
DESTRUCT_V2 = bool(ship.get('destruct_v2')) and not WING
ROOM_SKIP = ('in_v2_', 'in_deck_', 'in_bh_')
def room_boxes():
    """each room the build placed (an interior object in_<name>, not the kit's dressing, decks or bulkheads), its kind from its
    zone material, its box in the GLB ship frame"""
    dg = bpy.context.evaluated_depsgraph_get(); out = []
    def add_room(name, kind, pts):
        # Both the mesh and the saved box are in scaled Blender world space.
        # Taking min/max after the axis flip also swaps the two Z bounds.
        q = np.array([(p.x, p.z, -p.y) for p in pts])
        out.append(dict(name=name, kind=re.sub(r'\.\d+$', '', kind), lo=q.min(0).tolist(), hi=q.max(0).tolist()))

    for r in json.loads(sc.get('r209_room_boxes', '[]')):
        add_room(r['name'], r['kind'], (Vector(r['lo']), Vector(r['hi'])))
    for o in src:
        if o.get('role') != 'interior' or not o.name.startswith('in_') or o.name.startswith(ROOM_SKIP) or not o.data.materials: continue
        m = o.data.materials[0]
        if m is None: continue
        oe = o.evaluated_get(dg); me = oe.to_mesh(); pts = [o.matrix_world @ v.co for v in me.vertices]; oe.to_mesh_clear()
        if not pts: continue
        add_room(o.name[3:], m.name, pts)
    return sorted(out, key=lambda r: r['name'])
ROOMS = room_boxes() if DESTRUCT_V2 else []

def world_bvh(objs, keep=None):
    """one BVH of the objects in world space; keep(material) picks the faces of an object it is given for (default every face)"""
    bm = bmesh.new(); dg = bpy.context.evaluated_depsgraph_get()
    for o in objs:
        oe = o.evaluated_get(dg); me = oe.to_mesh(); t = bmesh.new(); t.from_mesh(me); t.transform(o.matrix_world)
        if keep and o in keep:
            mats = list(me.materials)
            drop = [f for f in t.faces if not keep[o](mats[f.material_index] if f.material_index < len(mats) else None)]
            if drop: bmesh.ops.delete(t, geom=drop, context='FACES')
        tm = bpy.data.meshes.new('_t'); t.to_mesh(tm); t.free(); bm.from_mesh(tm); bpy.data.meshes.remove(tm); oe.to_mesh_clear()
    T = BVHTree.FromBMesh(bm); return T, bm

def own_surface_on_hull(m):
    """a hull-role face the baked export writes as its own surface: neither the hull atlas nor hull trim marked hull_surface
    (issue 3783: an Ashfall work-lamp lens, p3_slit_b, on a hull-role trim piece). check_export measures breach clearance from
    every such surface as a part, so the anchor search must too. An unbaked test export writes every hull face as <CODE>_hull."""
    return not UNBAKED and m is not None and not m.get('p3_textured') and not m.get('hull_surface')

skin_states = []
for o in hull_src:      # Surface anchors use the outside only. Restore thickness before copying the ship.
    sk = o.modifiers.get('skin')
    if sk:
        skin_states.append((sk, sk.show_viewport, sk.show_render))
        sk.show_viewport = False; sk.show_render = False
HT, hbm = world_bvh(hull_src)
# The breach clearance obstacles are what check_export counts as part surfaces: the parts plus any hull-role face the export
# writes as its own surface. Before issue 3783 only the parts counted here, so C19_51 hp_breach_0 passed the search at 0.0313
# from the parts and failed the baked check at 0.0289 from a lamp lens on a hull trim piece (Colab batch A).
lens_src = [o for o in hull_src if any(own_surface_on_hull(m) for m in o.data.materials)]
PT, pbm = world_bvh(part_src + lens_src, {o: own_surface_on_hull for o in lens_src}) if part_src or lens_src else (None, None)

def core_point(bm):
    """centre of mass of the hull blocks (signed-volume weighted), on the centreline"""
    bmesh.ops.triangulate(bm, faces=bm.faces); c = Vector(); vol = 0.0
    for f in bm.faces:
        p, q, r = (v.co for v in f.verts); v6 = p.dot(q.cross(r)); vol += v6; c += (p + q + r) * (v6 / 4)
    if abs(vol) < 1e-9: die('the hull has no volume')
    c /= vol; return Vector((c.x, 0.0, c.z))

HULL_Z = (min(v.co.z for v in hbm.verts), max(v.co.z for v in hbm.verts))   # the hull's own height (R225: never C15s's numbers)

def hull_side_point(x0, x1, s, z0, avoid=(), clear=BREACH_CLEAR, zs=None):
    """the side-hull point (ray in from the side) nearest (x0..x1, z0) among those at least clear from every part.
    Returns (loc, outward normal, clearance) or None. z0 is the section's preferred side height (the faction's placement); the
    heights searched are zs, else the middle 80 percent of the hull's own height."""
    best = None; xm = (x0 + x1) / 2; h = HULL_Z[1] - HULL_Z[0]
    for x in ((x0,) if x0 == x1 else np.linspace(x0, x1, 25)):
        for z in (np.linspace(HULL_Z[0] + .1 * h, HULL_Z[1] - .1 * h, 17) if zs is None else zs):
            loc, nrm, _, _ = HT.ray_cast(Vector((x, s * .6, z)), Vector((0, -s, 0)), 1.2)
            if loc is None or nrm.y * s < .55: continue             # a side face, facing out
            d = PT.find_nearest(loc)[3] if PT else 9.0
            if d is None: d = 9.0
            if d < clear: continue
            if any((loc.x - a.x) ** 2 + (loc.z - a.z) ** 2 < .0025 for a in avoid): continue
            off = (loc.x - xm) ** 2 + 4 * (loc.z - z0) ** 2
            if best is None or off < best[0]: best = (off, loc.copy(), nrm.copy(), d)
    return None if best is None else (best[1], best[2].normalized(), round(best[3], 4))


def breach_anchors():
    """open hull, clear of parts, in the class and faction layout from the contract (hardpoints.breach_layout): the side-hull
    point nearest each section's middle and the faction's preferred side height, at least BREACH_CLEAR from every part."""
    n = EXPECTED_BREACH
    if n <= 0: return []
    zpref = HP_CONTRACT.FACTION_Z.get(HP_CONTRACT.faction_key(FAC))
    out = []; avoid = []
    for i, (sec, side) in enumerate(HP_CONTRACT.breach_layout(n)):
        x0, x1 = next((a, b) for s, a, b in BREACH_SECTIONS if s == sec)
        s = 1 if side == 'P' else -1                  # Blender frame: +y is port
        z0 = zpref if zpref is not None else -.050
        xm = (x0 + x1) / 2
        if HP_CONTRACT.faction_key(FAC) == 'corsair':     # uneven by theme, but the same unevenness every export
            rng = random.Random(f'{CODE}:{sec}:{side}:{i}')
            xm += rng.uniform(-.055, .055); z0 += rng.uniform(-.035, .035)
        got = hull_side_point(xm - (x1 - x0) / 2, xm + (x1 - x0) / 2, s, z0, avoid)
        if got is None: got = hull_side_point(x0, x1, s, z0, avoid)
        if got is None: die(f'no open hull for a breach anchor in the {sec} section, side {side}')
        loc, nrm, cl = got
        avoid.append(loc)
        out.append(dict(section=sec, side=s, p=loc, n=nrm, clear=cl))
    return out


def origin_points(kind, x0, x1, z0):
    """one port and one starboard hull origin of a new point type (rcs braking puffs, board parties), derived from the hull
    surface; the signed side is +1 port, -1 starboard. clear=0: an origin may sit under a part (it is not a breach anchor)."""
    out = []
    for s in (1, -1):
        got = hull_side_point(x0, x1, s, z0, clear=0.0)
        if got is None: die(f'no hull for an {kind} origin on the {"port" if s > 0 else "starboard"} side')
        loc, nrm, _ = got
        out.append(dict(side=s, p=loc, n=nrm))
    return out

def authored(kind):
    """the build's own points of one kind (scene r209_points, written by the build sheet contract; issue 592, R225: the sheet is
    the one home of where its core, breach anchors and braking and boarding origins sit). Each side point goes onto the hull
    side the same way the export places its own (hull_side_point: a ray in from the side): at the sheet's own x and height when
    that spot is open hull, else the nearest open spot within AUTHORED_REACH of it; a breach anchor also keeps BREACH_CLEAR
    from every part (the contract). How far each moved is recorded in the export json."""
    out = []; avoid = []
    for p in AUTHORED:
        if p['kind'] != kind: continue
        x, y, z = p['pos']
        if kind == 'core': out.append(dict(p=Vector((x, y, z)))); continue
        s = 1 if p.get('side') == 'P' else -1 if p.get('side') == 'S' else (1 if y > 0 else -1)
        x0, x1 = x - AUTHORED_REACH, x + AUTHORED_REACH
        zs = np.linspace(z - AUTHORED_REACH, z + AUTHORED_REACH, 17)
        # A refit can expose a closer spot. A sheet may reserve its previous sample
        # on the same grid, still requiring a real outward hull hit and clear parts.
        sample = sc.get('r209_breach_samples', {}).get(p['name']) if kind == 'breach' else None
        if sample is not None:
            dx, dz = sample
            if not (-12 <= dx <= 12 and -8 <= dz <= 8):
                die(f'{p["name"]}: breach sample outside the authored search')
            x0 = x1 = np.linspace(x0, x1, 25)[12 + dx]
            zs = [zs[8 + dz]]
        got = hull_side_point(x0, x1, s, z, avoid, clear=BREACH_CLEAR if kind == 'breach' else 0.0, zs=zs)
        if got is None or abs(got[0].z - z) > AUTHORED_REACH:
            die(f'the build\'s {p["name"]} at x {x:.3f}, z {z:.3f} ({"port" if s > 0 else "starboard"}) has no open hull side within {AUTHORED_REACH}'
                + (f' and {BREACH_CLEAR} clear of every part' if kind == 'breach' else '') + ': move it on the build sheet')
        loc, nrm, cl = got
        if kind == 'breach': avoid.append(loc)
        row = dict(name=p['name'], section=p.get('section') or '', side=s, p=loc, n=nrm, clear=cl, moved=round((loc - Vector((x, y, z))).length, 4))
        if p.get('mouths'):
            row['mouths'] = [Vector(m) for m in p['mouths']]
        if p.get('mouth_dir'):
            row['mouth_dir'] = Vector(p['mouth_dir']).normalized()
        if p.get('mouth_dirs'):
            row['mouth_dirs'] = [Vector(md).normalized() for md in p['mouth_dirs'] if Vector(md).length > 1e-6]
        if p.get('bore_radius') is not None:
            row['bore_radius'] = float(p['bore_radius'])
        out.append(row)
    return out

AUTHORED_REACH = .04      # how far (ship lengths) an authored side point may move to reach open hull

AUTHORED = json.loads(sc.get('r209_points', '[]'))
if AUTHORED:
    REQUIRED = HP_CONTRACT.required_points(WEAPONS, CLS, FAC, HANGAR)
    core = authored('core'); BREACH = authored('breach'); RCS = authored('rcs'); BOARD = authored('board')
    if len(core) != 1: die(f'the build places {len(core)} cores; it must place one')
    CORE = core[0]['p']
    if len(BREACH) != EXPECTED_BREACH: die(f'the build places {len(BREACH)} breach anchors; the {CLS} of {FAC} gets {EXPECTED_BREACH} (tools/blender/kits/shared/hardpoints.py)')
else:
    CORE = core_point(hbm); BREACH = breach_anchors()
    REQUIRED = HP_CONTRACT.required_points(WEAPONS, CLS, FAC, HANGAR)
    RCS = origin_points('rcs', .16, .36, .000) if REQUIRED['rcs'] else []
    BOARD = origin_points('board', -.12, .14, -.030) if REQUIRED['board'] else []
for i, anchor in enumerate(BREACH):
    if f'hp_breach_{i}' not in ARK_BREACH_FRAMES:
        continue
    x, y, z = ARK_BREACH_FRAMES[f'hp_breach_{i}']['translation']
    p = Vector((x, -z, y))
    _, normal, _, off = HT.find_nearest(p)
    clear = PT.find_nearest(p)[3] if PT else 9.0
    if off is None or off > 1e-5 or clear < BREACH_CLEAR - 1e-5:
        die(f'locked Ark breach {i} no longer fits the side skin')
    anchor.update(p=p, n=normal, clear=round(clear, 4))
hbm.free()
if pbm: pbm.free()

keep = []
for sk, viewport, render in skin_states: sk.show_viewport = viewport; sk.show_render = render
inside_mats = {}
def inside_material(srcmat, liner=False):
    key = (srcmat.name if srcmat else '', liner)
    if key not in inside_mats:
        m = srcmat.copy() if srcmat else bpy.data.materials.new('inside_skin')
        m.name = CODE + '_inside_' + ('skin' if liner else str(len(inside_mats)))
        m.use_nodes = True
        if srcmat and FAC == 'chorus' and not m.get('interior_zone'):
            # The unpainted sheet can share a material with the outer skin.
            # Only this interior copy should acquire a tissue classification.
            from interior_trim import FACTION_ZONES, role_of
            zone = re.sub(r'\.\d+$', '', srcmat.name)
            m['interior_zone'] = zone
            m['interior_role'] = role_of(zone, FACTION_ZONES['chorus'])
        if not srcmat:
            from interior_trim import faction_interior
            interior = faction_interior(FAC)
            skin = interior['skin']
            role = skin['role']
            bs = m.node_tree.nodes.get('Principled BSDF')
            bs.inputs['Base Color'].default_value = (*interior['roles'][role], 1)
            bs.inputs['Roughness'].default_value = skin['roughness']
            m['interior_role'] = role
        inside_mats[key] = m
        destruction['interior_materials'].append(m.name)
    return inside_mats[key]

MICRO = ship.get('atlas') == 2      # issue 4404: this ship's paint carries micro_id (kits/shared/atlas_v2.py); no other export changes

def white_micro_id(me):
    """plain white corners on a mesh with no micro_id (a glow, a room): the game multiplies the paint by COLOR_0, so what join()
    puts where one of its meshes has none (white in Blender 4.5.14) must not be left to it. Alpha 255 reads no micro library"""
    if MICRO and me.color_attributes.get('micro_id') is None:
        me.color_attributes.new('micro_id', 'BYTE_COLOR', 'CORNER')
        me.color_attributes['micro_id'].data.foreach_set('color', np.ones(len(me.loops) * 4, np.float32))

def micro_id_on_paint(me):
    """the thickness modifier copies the hull's corners onto its liner: only the painted atlases keep their slots"""
    at = me.color_attributes.get('micro_id')
    if not MICRO or at is None: return
    paint = np.array([bool(m and m.get('micro_lib')) for m in me.materials] or [False])
    index = np.empty(len(me.polygons), np.int32); me.polygons.foreach_get('material_index', index)
    count = np.empty(len(me.polygons), np.int32); me.polygons.foreach_get('loop_total', count)
    rgba = np.empty(len(me.loops) * 4, np.float32); at.data.foreach_get('color', rgba)
    rgba.reshape(-1, 4)[np.repeat(~paint[np.minimum(index, len(paint) - 1)], count)] = 1
    at.data.foreach_set('color', rgba)

def prep(o):
    """a copy of a source mesh with its modifiers applied and its export materials set"""
    c = o.copy(); c.data = o.data.copy(); sc.collection.objects.link(c); bpy.context.view_layer.objects.active = c
    white_micro_id(c.data)
    if SAC_SEATS and c.data.attributes.get(flank_rig.REGION):
        if SAC_SKINS:
            die('more than one flank rig source mesh')
        try: SAC_SKINS.extend(flank_rig.separate(c, SAC_SEATS, SAC_WELLS))
        except ValueError as e: die(str(e))
    if o.get('role') == 'interior':
        for i, m in enumerate(c.data.materials): c.data.materials[i] = inside_material(m)
        if not c.data.materials: c.data.materials.append(inside_material(None))
    elif not c.data.materials:
        c.data.materials.append(bpy.data.materials.new(CODE + ('_hull' if o.get('role') == 'hull' else '_parts')))
    sk = c.modifiers.get('skin')
    if sk and WING:
        c.modifiers.remove(sk)
    elif sk:
        sk.show_viewport = True; sk.show_render = True
        c.data.materials.append(inside_material(None, liner=True))
        sk.material_offset = len(c.data.materials) - 1
        # issue 1291: a hull cut open under an organ's mouth (kit open_hull) keeps its rim, the wall of the hole, in the
        # hull's own material: it is seen from outside, never an inside liner standing past the plating
        sk.material_offset_rim = 0 if o.get('open_cut') else len(c.data.materials) - 1
    for md in list(c.modifiers):
        try: bpy.ops.object.modifier_apply(modifier=md.name)
        except Exception as e: die(f'cannot apply {o.name}/{md.name}: {e}')
    if UNBAKED and o.get('role') != 'interior':      # preserve the inner skin's separate surface
        interior_faces = [f.index for f in c.data.polygons if c.data.materials[f.material_index].name in destruction['interior_materials']]
        c.data.materials.clear()       # the breach anchors' clearance from the parts surfaces)
        nm = CODE + ('_hull' if o.get('role') == 'hull' else '_parts'); c.data.materials.append(bpy.data.materials.get(nm) or bpy.data.materials.new(nm))
        for f in c.data.polygons: f.material_index = 0
        if interior_faces:
            c.data.materials.append(inside_material(None, liner=True))
            for i in interior_faces: c.data.polygons[i].material_index = 1
    if CONTACT:
        tag = c.data.attributes.new('_CONTACT_PART', 'FLOAT', 'POINT')
        tag.data.foreach_set('value', np.full(len(c.data.vertices), contact_id[o.name], dtype=np.float32))
    return c

def join(objs, name):
    """join copies into one object named name (world space, no parent)"""
    bpy.ops.object.select_all(action='DESELECT')
    for c in objs: c.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]; bpy.ops.object.join(); j = bpy.context.view_layer.objects.active
    if j.parent is not None:
        mw = j.matrix_world.copy(); j.parent = None; j.matrix_world = mw
    j.name = name; j.data.name = name; bpy.ops.object.material_slot_remove_unused()
    for k in list(j.keys()): del j[k]
    return j

if CONTACT:
    contact_id = {o.name: i + 1 for i, o in enumerate(src)}
    contact_parts = [dict(name=o.name, role=o.get('role', ''), group=o.get('grp', ''),
                          hosts=o.get('contact_hosts', '').split(),
                          stations=int(o.get('contact_stations', 1))) for o in src]
    for o, row in zip(src, contact_parts):
        if o.get('contact_closed'):
            row['closed'] = True
IRIS_SRC = {str(o['gw_iris']): o for o in src if o.get('gw_iris')}
keep = [prep(o) for o in src if o.name not in TURNING and o.name not in DOOR_LOBES and not o.get('gw_iris')]
if SAC_SEATS and not SAC_SKINS:
    die('missing flank rig source mesh')
if SAC_WELLS:
    # issue 3018 run 4: no liner or room corner may stand in the hollow under a sac skin, outside the rigid hull
    _liner = lambda ob, f: not ob.data.materials[f.material_index].name.endswith('_inside_skin') if ob.get('role') != 'interior' else False
    SAC_CLIPPED = flank_rig.clip_wells([c for c in keep if c.get('role') in ('hull', 'interior')], SAC_WELLS, _liner)
    print('[export7] flank sac wells: %d liner and room faces removed' % SAC_CLIPPED, flush=True)
J = join(keep, CODE)
TURN_OBJS = [join([prep(o) for o in ms], f'turret_{k}_turn') for k, (pv, ms) in enumerate(PIVOTS)]
DOOR_OBJS = [[join([prep(o)], f'door_{n}_lobe_{k}_mesh') for k, o in enumerate(obs)] for n, (fid, obs) in enumerate(DOORS)]
IRIS_OBJS = {}
for fid, source in IRIS_SRC.items():
    obj = prep(source)
    obj.name = 'iris_' + fid
    delta = [v.vector.copy() for v in obj.data.attributes['gw_iris_open'].data]
    if not UNBAKED: triangulate_for_tangents(obj)  # before the morph keys
    obj.shape_key_add(name='Basis')
    key = obj.shape_key_add(name='IrisOpen')
    for v, d in zip(key.data, delta):
        v.co += d
    obj.parent = J
    IRIS_OBJS[fid] = obj
used_materials = {slot.material.name for o in [J] + TURN_OBJS + list(IRIS_OBJS.values()) + [d for ds in DOOR_OBJS for d in ds] for slot in o.material_slots if slot.material}
destruction['interior_materials'] = [m for m in destruction['interior_materials'] if m in used_materials]
# Interior Kit V2 (issue 1743, R416 Layer 3): insides built by the kit carry its mark; check_export.py then holds a painted export
# to the shared interior trim maps (albedo, ORM, normal) and its interior UVs
# R420: each room material's role for the game (Godot's glTF import drops material extras; fx_hull reads this, PR 1755)
_roles = {m.name: str(m['interior_role']) for m in inside_mats.values() if m.get('interior_role') and m.name in destruction['interior_materials']}
if _roles:
    destruction['interior_roles'] = _roles
_zones = {m.name: str(m['interior_zone']) for m in inside_mats.values()
          if m.get('interior_zone') and m.name in destruction['interior_materials']}
if _zones:
    destruction['interior_zones'] = _zones


def _wreck_skin_ratio_for(src_objs, interior_kit):
    """Export an explicit positive wreck_skin_ratio for interior_kit >= 2 (preserving strict kit-3 requirement)."""
    if interior_kit < 2:
        return None
    for obj in src_objs:
        raw = obj.get('wreck_skin_ratio')
        if raw is None:
            continue
        val = float(raw)
        if math.isfinite(val) and val > 0.0:
            return val
    if interior_kit == 3:
        raise ValueError('interior_kit 3 export is missing a positive wreck_skin_ratio')
    return None


destruction['interior_kit'] = max((int(o.get('interior_kit', 0)) for o in src if o.get('role') == 'interior'), default=0)
_wreck_skin_ratio = _wreck_skin_ratio_for(src, destruction['interior_kit'])
if _wreck_skin_ratio is not None:
    destruction['wreck_skin_ratio'] = _wreck_skin_ratio
J.data.calc_loop_triangles(); TRIS = len(J.data.loop_triangles)
for iris in IRIS_OBJS.values():
    iris.data.calc_loop_triangles()
    TRIS += len(iris.data.loop_triangles)
TURRET_TRIS = 0
for t in TURN_OBJS:
    t.data.calc_loop_triangles(); TURRET_TRIS += len(t.data.loop_triangles)
DOOR_TRIS = 0
for ds in DOOR_OBJS:
    for t in ds:
        t.data.calc_loop_triangles(); DOOR_TRIS += len(t.data.loop_triangles)

# ---------------------------------------------------------------------------------------------------------------- materials and maps
def quantize_normal_u8(normals, seed=0):
    """Issue 5018: deterministic 1-LSB TPDF dither quantizer for (..., 3) float normals in [0, 1]."""
    rgb = np.asarray(normals, dtype=np.float32)
    if rgb.ndim < 2 or rgb.shape[-1] != 3:
        raise ValueError(f'expected normal array of shape (..., 3), got {rgb.shape}')
    rgb = rgb.copy()
    bad = ~np.isfinite(rgb).all(axis=-1)
    if np.any(bad): rgb[bad] = (0.5, 0.5, 1.0)
    np.clip(rgb, 0.0, 1.0, out=rgb)
    # Match exact (0.5, 0.5, 1.0) floats and 16-bit PNG round-trips (32767..32768 / 65535).
    tol = 1.0 / 65535.0 + 1e-6
    flat = (np.abs(rgb[..., 0] - 0.5) <= tol) & (np.abs(rgb[..., 1] - 0.5) <= tol) & (np.abs(rgb[..., 2] - 1.0) <= tol)
    y = rgb * 255.0
    rng = np.random.Generator(np.random.PCG64(int(seed)))
    u1, u2 = rng.random(rgb.shape, dtype=np.float32), rng.random(rgb.shape, dtype=np.float32)
    # Use 1-LSB TPDF on interior values and 1-LSB RPDF within 1 LSB of [0, 255] for zero clamp bias.
    q = np.clip(np.where((y < 1.0) | (y > 254.0), np.floor(y + u1), np.floor(y + 0.5 + (u1 - u2))), 0.0, 255.0).astype(np.uint8)
    if np.any(flat): q[flat] = (128, 128, 255)
    return q


def dither_float_normals(materials, seed=0):
    """Quantize float/16-bit Blender normal images with TPDF dither to 8-bit before glTF export."""
    converted = {}
    for mat in materials:
        if not mat or not getattr(mat, 'use_nodes', False) or mat.node_tree is None: continue
        for node in mat.node_tree.nodes:
            if node.type != 'NORMAL_MAP': continue
            links = node.inputs['Color'].links
            if not links or links[0].from_node.type != 'TEX_IMAGE': continue
            tex = links[0].from_node; im = tex.image
            if im is None or not (getattr(im, 'is_float', False) or getattr(im, 'depth', 0) > 32): continue
            if im.name not in converted:
                w, h = im.size
                if w < 1 or h < 1: continue
                buf = np.empty(w * h * 4, dtype=np.float32); im.pixels.foreach_get(buf)
                q = quantize_normal_u8(buf.reshape(h, w, 4)[..., :3], seed=seed)
                u8_name = im.name + '_u8'
                old = bpy.data.images.get(u8_name)
                if old is not None: bpy.data.images.remove(old)
                out_im = bpy.data.images.new(u8_name, w, h, alpha=False, float_buffer=False)
                out_im.colorspace_settings.name = 'Non-Color'
                rgba = np.ones((h, w, 4), dtype=np.float32)
                rgba[..., :3] = q.astype(np.float32) * (1.0 / 255.0)
                out_im.pixels.foreach_set(rgba.ravel()); out_im.update()
                converted[im.name] = out_im
            tex.image = converted[im.name]
    return converted


def occlusion_group():
    ng = bpy.data.node_groups.get('glTF Material Output')
    if ng is None:
        ng = bpy.data.node_groups.new('glTF Material Output', 'ShaderNodeTree')
        ng.interface.new_socket('Occlusion', in_out='INPUT', socket_type='NodeSocketFloat')
    return ng

def resize_atlas(image, role, target=None):
    tw, th = target if target is not None else (MAPS, MAPS)
    image.scale(tw, th)
    # Scaling a packed Blender image does not mark it dirty. Set the pixels so
    # the glTF exporter encodes the resized buffer from memory.
    pixels = np.empty(tw * th * 4, dtype=np.float32)
    image.pixels.foreach_get(pixels)
    if role == 'normal':
        vectors = pixels.reshape(-1, 4)[:, :3]
        vectors *= 2.0
        vectors -= 1.0
        lengths = np.linalg.norm(vectors, axis=1, keepdims=True)
        valid = lengths[:, 0] > 1e-6
        np.divide(vectors, lengths, out=vectors, where=valid[:, None])
        vectors[~valid] = (0.0, 0.0, 1.0)
        vectors += 1.0
        vectors *= 0.5
    image.pixels.foreach_set(pixels)
    image.update()


MAP_SIZES = {}      # each hull and parts atlas's real size as written (never upscaled; warships keep larger bakes per R555, Squadron caps at 1024 per R592)
if UNBAKED:      # test only: the plain role materials set before the join (<CODE>_hull, <CODE>_parts) so the glb still loads; no maps
    for s in J.material_slots: s.material.use_nodes = True
else:
    for objs, pre in ((hull_src, CODE), (part_src, CODE + '_parts')):
        atlas = {m for o in objs for m in o.data.materials if m and m.get('p3_textured')}
        if len(atlas) != 1:
            die(f'{pre} needs one baked atlas material, found {len(atlas)}: run stage 5 first')
        m = atlas.pop()
        m.name = pre if pre != CODE else CODE + '_hull'; nt = m.node_tree
        sep = next(n for n in nt.nodes if n.type == 'SEPARATE_COLOR')
        if not any(n.type == 'GROUP' for n in nt.nodes):
            g = nt.nodes.new('ShaderNodeGroup'); g.node_tree = occlusion_group(); nt.links.new(sep.outputs[0], g.inputs['Occlusion'])
        bs = next(n for n in nt.nodes if n.type == 'BSDF_PRINCIPLED')
        role = {'base': bs.inputs['Base Color'].links[0].from_node.image, 'orm': sep.inputs[0].links[0].from_node.image}
        nm = next((n for n in nt.nodes if n.type == 'NORMAL_MAP'), None)
        if nm is not None: role['normal'] = nm.inputs['Color'].links[0].from_node.image
        em = bs.inputs['Emission Color'].links
        if em and em[0].from_node.type == 'TEX_IMAGE': role['emission'] = em[0].from_node.image
        export_map_policy.apply_map_cap(role.items(), MAP_POLICY, resize_atlas)
        for r, im in role.items():
            MAP_SIZES[f'{pre}_{r}'] = int(max(im.size))     # Artoo on PR 1724: what is written, never only the target
    glow_mats = [s.material for s in J.material_slots if s.material and s.material.name.startswith('p3_glow')]
    if glow_mats:
        # R592: cap separate engine-glow emission maps alongside hull/parts atlases, while keeping
        # smaller glows untouched and outside MAP_SIZES (the hull/parts minimum floor check).
        export_map_policy.apply_map_cap(
            (('emission', export_map_policy.material_emission_image(gm)) for gm in glow_mats),
            MAP_POLICY,
            resize_atlas,
        )
        glow_mats[0].name = CODE + '_glow'

# ---------------------------------------------------------------------------------------------------------------- hard points
def empty(name, p, fwd, up, extras):
    """an empty whose glTF node has -Z along fwd and +Y along up. The exporter turns Blender's axes (x, y, z) into glTF's
    (x, z, -y) for positions and rotations alike, so in Blender the empty's +Y is fwd and its +Z is up."""
    f = Vector(fwd).normalized(); u = Vector(up).normalized()
    if abs(u.dot(f)) > .85: u = Vector((0, 0, 1))      # a gun aimed straight out of its mount: 'away from the hull' is the barrel itself, so up is up
    u = (u - f * u.dot(f))
    if u.length < 1e-4: u = Vector((0, 0, 1)) - f * f.z
    if u.length < 1e-4: u = Vector((0, 1, 0))
    u.normalize(); x = f.cross(u).normalized()
    o = bpy.data.objects.new(name, None); sc.collection.objects.link(o); o.empty_display_size = .01
    R = Matrix((x, f, u)).transposed().to_4x4(); R.translation = Vector(p); o.matrix_world = R; o.parent = J; o.matrix_parent_inverse = Matrix.Identity(4)
    o.matrix_world = R
    for k, v in extras.items(): o[k] = v
    return o

HPS = []; cnt = {}; by_slot = {}
part_of = {e['name']: e for e in ship['parts']}
# which turret a muzzle belongs to: the pivot's socket (or its id) names the muzzle's socket; else the turret whose turning mesh
# the muzzle tip sits on (a kit that registered its muzzles under another name)
TURRET_OF_SOCKET = {}
for k, (pv, ms) in enumerate(PIVOTS):
    TURRET_OF_SOCKET[str(pv.get('socket') or TURRETS_MARKED[k])] = k
    TURRET_OF_SOCKET.setdefault(TURRETS_MARKED[k], k)
TURN_BVH = [world_bvh([o for o in ms])[0] for pv, ms in PIVOTS]
def turret_of(m):
    if m['socket'] in TURRET_OF_SOCKET: return TURRET_OF_SOCKET[m['socket']]
    best = None
    for k, T in enumerate(TURN_BVH):
        hit = T.find_nearest(Vector(m['tip']))
        if hit[0] is not None and hit[3] < .004 + float(m.get('radius') or 0) and (best is None or hit[3] < best[1]): best = (k, hit[3])
    return best[0] if best else None
for m in HP['muzzles']:
    if m.get('slot') is None: continue
    slot = int(m['slot'])
    if slot == SAC_SLOT: continue  # the grown mouths replace these old deck muzzles
    if slot >= len(WEAPONS): die(f'socket {m["socket"]} names weapon slot {slot}, but {GAME} has {len(WEAPONS)} weapons in data.js')
    wk, arc = WEAPONS[slot]; key = f'hp_w{slot}_{wk}_{arc}'; k = cnt.get(key, 0); cnt[key] = k + 1
    e = part_of.get(m['socket']) or part_of.get(m['socket'][:-2], {})
    ex = dict(kind='gun', size=e.get('mount') or MOUNT_SIZE.get(m.get('part'), 'M'), arc=arc, arc_deg=ARC_DEG[arc], slot=slot, weapon=wk,
              radius=float(m.get('radius') or 0), socket=m['socket'])
    tk = turret_of(m)
    if tk is not None: ex['turret'] = tk
    if m.get('launch_along_bore'):
        if tk is not None or (wk, arc) != ('torp', 'F'):
            die(f'{m["socket"]}: bore launch needs a fixed forward torpedo tube')
        ex['launch_along_bore'] = True
    if m['socket'] in IRIS_SRC:
        if tk is not None or (wk, arc) != ('pulsar', 'F'):
            die(f'{m["socket"]}: an Iris needs a fixed forward pulsar socket')
        ex['iris'] = IRIS_OBJS[m['socket']].name
        x, y, z = IRIS_SRC[m['socket']]['gw_iris_exit']
        ex['iris_exit'] = [x, z, -y]
    HPS.append(dict(name=f'{key}_{k}', p=m['tip'], fwd=m['aim'], up=m['normal'], extras=ex, turret=tk)); by_slot.setdefault(slot, []).append(f'{key}_{k}')
for k, e in enumerate(sorted(HP['engines'], key=lambda e: (-e['radius'], -e['pos'][1]))):
    ex = HP_CONTRACT.engine_nozzle_extras(e, FAC)
    HPS.append(dict(name=f'hp_eng_{k}', p=e['pos'], fwd=e['dir'], up=(0, 0, 1), extras=ex))
for k, b in enumerate(HP.get('bays', [])):
    HPS.append(dict(name=f'hp_bay_{k}', p=b['pos'], fwd=b['dir'], up=(0, 0, 1), extras=dict(kind='bay', hangar=int(b.get('hangar') or 0))))
for k, b in enumerate(BREACH):
    f = Vector((1, 0, 0)) if abs(b['n'].x) < .9 else Vector((0, 0, 1))
    HPS.append(dict(name=f'hp_breach_{k}', p=list(b['p']), fwd=list(f), up=list(b['n']),
                    extras=dict(kind='breach', radius=0.0, section=b['section'], side='P' if b['side'] > 0 else 'S', clear=b['clear'])))
HPS.append(dict(name='hp_core', p=list(CORE), fwd=(0, 1, 0), up=(0, 0, 1), extras=dict(kind='core')))   # identity in the game frame
for k, b in enumerate(RCS):
    ex = HP_CONTRACT.rcs_node_extras('P' if b['side'] > 0 else 'S', b['p'], (1, 0, 0), (0, 0, 1),
                                     mouths=b.get('mouths'), mouth_dir=b.get('mouth_dir'),
                                     mouth_dirs=b.get('mouth_dirs'), bore_radius=b.get('bore_radius', 0.0))
    HPS.append(dict(name=f'hp_rcs_{k}', p=list(b['p']), fwd=(1, 0, 0), up=(0, 0, 1), extras=ex))
for k, b in enumerate(BOARD):
    HPS.append(dict(name=f'hp_board_{k}', p=list(b['p']), fwd=(0, b['side'], 0), up=(0, 0, 1),
                    extras=dict(kind='board', side='P' if b['side'] > 0 else 'S', radius=0.0)))
TURRET_NODES = []
for k, (pv, ms) in enumerate(PIVOTS):
    W = pv.matrix_world; ax = (W.to_3x3() @ Vector((0, 0, 1))).normalized(); fw = (W.to_3x3() @ Vector((1, 0, 0))).normalized()
    slot = int(pv.get('slot', -1)); wk, arc = WEAPONS[slot] if 0 <= slot < len(WEAPONS) else (str(pv.get('weapon', '')), 'T')
    lo, hi = HP_CONTRACT.turret_arc(arc, pv.get('arc_lo'), pv.get('arc_hi'))
    ex = dict(kind='turret', id=TURRETS_MARKED[k], socket=str(pv.get('socket') or TURRETS_MARKED[k]), slot=slot, weapon=str(pv.get('weapon') or wk),
              arc_lo=float(lo), arc_hi=float(hi), rest_yaw=float(pv.get('rest_yaw', math.degrees(math.atan2(fw.y, fw.x)))),
              rest_pitch=float(pv.get('rest_pitch', 0.0)), turns_about='local +Y (the mount normal)', arc_frame='bearing from the bow, + to port')
    if pv.get('gw_flex_mount'):
        ex.update(skin_bone='RibbonAim', skin_anchor='RibbonSkinAnchor', skin_yaw=180., skin_role='weapon',
                  weapon_skin=str(pv['gw_flex_mount']))
    E = empty(f'turret_{k}', list(W.translation), list(fw), list(ax), ex)
    t = TURN_OBJS[k]                                  # the turning mesh, written in the turret's own frame
    if pv.get('gw_flex_mount'):
        from flex_root import bind
        bpy.context.view_layer.update()
        inv = E.matrix_world.inverted()
        q, n = inv @ Vector(pv['gw_skin_contact']), inv.to_3x3() @ ax
        E['skin_contact'], E['skin_normal'] = [q.x, q.z, -q.y], [n.x, n.z, -n.y]
        data = t.data
        weights = [v.value for v in data.attributes['gw_flex'].data]
        if min(weights) != 0. or max(weights) != 1.:
            die(f'{pv.name}: flexing root needs a fixed rim and a rigid crown')
        data.transform(t.matrix_world)
        bpy.data.objects.remove(t, do_unlink=True)
        t = bind(sc, E, data, weights, ex['skin_anchor'], ex['skin_bone'])
    else:
        t.data.transform(E.matrix_world.inverted() @ t.matrix_world); t.parent = E; t.matrix_parent_inverse = Matrix.Identity(4); t.matrix_basis = Matrix.Identity(4)
    TURRET_NODES.append(dict(name=f'turret_{k}', p=[round(v, 5) for v in W.translation], up=[round(v, 4) for v in ax], fwd=[round(v, 4) for v in fw],
                             triangles=len(t.data.loop_triangles), muzzles=[h['name'] for h in HPS if h.get('turret') == k], **ex))
    if not TURRET_NODES[-1]['muzzles']: die(f'turret {pv.name} has no registered muzzle on its barrels: its flash could not follow the turn')
for seat, data, weights, mouth, mouth_forward, radius in SAC_SKINS:
    k = len(TURRET_NODES)
    outward = Vector(seat['flank_normal'])
    fw = Vector((max(0., outward.x), outward.y, 0.)).normalized()
    up = Vector((0, 0, 1))
    p = seat.matrix_world.translation
    ex = dict(kind='turret', id=seat.name, skin_bone=flank_rig.BONE, skin_anchor=flank_rig.ANCHOR, skin_yaw=flank_rig.YAW,
              flank_seat=int(seat['flank_sac']))
    E = empty(f'turret_{k}', p, fw, up, ex)
    bpy.context.view_layer.update()
    # An FX attachment, not a hard point. Put it on solid crown skin beside
    # the mouth, where its transform follows the bone at full weight.
    crown = max((v for v, w in zip(data.vertices, weights) if w == 1.), key=lambda v: (v.co - p).dot(outward))
    inv = E.matrix_world.inverted()
    q, n = inv @ crown.co, inv.to_3x3() @ crown.normal
    E['skin_contact'] = [q.x, q.z, -q.y]
    E['skin_normal'] = [n.x, n.z, -n.y]
    t = flank_rig.bind(sc, E, data, weights)
    if CONTACT:
        source_hull = next(o.name for o in hull_src if o.data.attributes.get(flank_rig.REGION))
        contact_parts.append(dict(name=data.name, role='part', group=seat.name, hosts=[source_hull], stations=1, fixed_rim=True))
        tag = data.attributes.new('_CONTACT_PART', 'FLOAT', 'POINT')
        tag.data.foreach_set('value', np.full(len(data.vertices), len(contact_parts), dtype=np.float32))
    data.calc_loop_triangles()
    TURRET_TRIS += len(data.loop_triangles)
    TURRETS_MARKED.append(seat.name)
    wk, arc = WEAPONS[SAC_SLOT]
    name = f'hp_w{SAC_SLOT}_{wk}_{arc}_{ex["flank_seat"] - 1}'
    HPS.append(dict(name=name, p=mouth, fwd=mouth_forward, up=up, turret=k,
                    extras=dict(kind='gun', size='M', arc=arc, arc_deg=ARC_DEG[arc], slot=SAC_SLOT, weapon=wk,
                                radius=radius, socket=seat.name, turret=k)))
    by_slot.setdefault(SAC_SLOT, []).append(name)
    TURRET_NODES.append(dict(name=E.name, p=list(p), up=list(up), fwd=list(fw),
                             triangles=len(data.loop_triangles), muzzles=[name], **ex))
DOOR_NODES = []
DOOR_OPEN_DEG = -100.0      # parts.py door_lobes: each lobe folds down into the bore against its wall, about 100 degrees
for n, (fid, obs) in enumerate(DOORS):
    fr = [door_frame(o) for o in obs]
    c = fr[0]['centre']; out = fr[0]['out']; bay = int(obs[0]['door_bay'])
    h0 = fr[0]['hinge']; f0 = (h0 - c) - out * (h0 - c).dot(out)
    D = empty(f'door_{n}', list(c), list(f0.normalized()), list(out), dict(kind='door', id=fid, bay=bay, lobes=len(obs), open_deg=DOOR_OPEN_DEG,
                                                                         turns_about='each lobe: local +X (its hinge line)'))
    lobes = []
    for k, o in enumerate(obs):
        hp = fr[k]['hinge']; f = (c - hp) - out * (c - hp).dot(out)
        Lb = empty(f'door_{n}_lobe_{k}', list(hp), list(f.normalized()), list(out), dict(kind='door_lobe', door=n, lobe=k))
        ax = Lb.matrix_world.to_3x3() @ Vector((1, 0, 0))
        if ax.dot(fr[k]['axis']) < 0.98: die(f'door {fid} lobe {k}: the hinge line is not the node\'s +X ({ax.dot(fr[k]["axis"]):.3f})')
        mw = Lb.matrix_world.copy(); Lb.parent = D; Lb.matrix_parent_inverse = D.matrix_world.inverted(); Lb.matrix_world = mw
        t = DOOR_OBJS[n][k]
        t.data.transform(Lb.matrix_world.inverted() @ t.matrix_world); t.parent = Lb; t.matrix_parent_inverse = Matrix.Identity(4); t.matrix_basis = Matrix.Identity(4)
        lobes.append(dict(name=Lb.name, p=[round(v, 5) for v in hp], triangles=len(t.data.loop_triangles)))
    DOOR_NODES.append(dict(name=f'door_{n}', id=fid, bay=bay, p=[round(v, 5) for v in c], up=[round(v, 4) for v in out], open_deg=DOOR_OPEN_DEG, lobes=lobes))
for h in HPS:
    o = empty(h['name'], h['p'], h['fwd'], h['up'], h['extras'])
    if h.get('turret') is not None:                    # a turret muzzle hangs under its turret, so it turns with the barrels
        E = sc.objects[f'turret_{h["turret"]}']; mw = o.matrix_world.copy()
        o.parent = E; o.matrix_parent_inverse = E.matrix_world.inverted(); o.matrix_world = mw
kinds = {}
for h in HPS: kinds[h['extras']['kind']] = kinds.get(h['extras']['kind'], 0) + 1
counts = {k: kinds.get(k, 0) for k in ('gun', 'engine', 'bay', 'breach', 'core', 'rcs', 'board')}
req_probs = HP_CONTRACT.missing_required(counts, WEAPONS, CLS, FAC, HANGAR)
if req_probs: die('; '.join(req_probs))
missing = [f'slot {i} ({wk} {arc})' for i, (wk, arc) in enumerate(WEAPONS) if i not in by_slot]
J['length_world'] = LENGTH_WORLD; J['recipe_cell'] = ship.get('cell', ''); J['faction'] = ship.get('faction', '')
J['cls'] = CLS; J['band'] = HP_CONTRACT.band(CLS)
if IRIS_OBJS:
    J['weapon_fit_bounds'] = sc['gw_fit_bounds']
if not WING:
    J['voidsworn_destruct'] = destruction

# ---------------------------------------------------------------------------------------------------------------- write
tmp = os.path.join(OUT, '_gltf_source'); os.makedirs(tmp, exist_ok=True)      # the exporter's own files; kept (nothing is deleted)
bpy.ops.object.select_all(action='DESELECT'); J.select_set(True)
for c in J.children_recursive: c.select_set(True)      # turret meshes and turret muzzles sit one level down
for c in [J, *J.children_recursive]:
    if c.type == 'MESH':
        if not UNBAKED and c.data.uv_layers and not c.data.shape_keys: triangulate_for_tangents(c)
        micro_id_on_paint(c.data)
if not UNBAKED:
    dither_float_normals([s.material for o in [J, *J.children_recursive] if o.type == 'MESH' for s in o.material_slots if s.material])
# the exporter's own default writes a colour only when a material's nodes read one, and none of a ship's do
mesh_options = dict(export_tangents=False) if UNBAKED else dict(export_tangents=True)
if MICRO: mesh_options.update(export_vertex_color='NAME', export_vertex_color_name='micro_id', export_all_vertex_colors=False)
bpy.ops.export_scene.gltf(filepath=os.path.join(tmp, CODE + '.gltf'), export_format='GLTF_SEPARATE', use_selection=True,
                          export_apply=not (SAC_SKINS or GW_FLEX or IRIS_OBJS),
                          export_yup=True, export_extras=True, export_image_format='NONE' if UNBAKED else 'AUTO', export_jpeg_quality=92, export_image_quality=92,
                          export_image_add_webp=False, export_image_webp_fallback=False,
                          export_attributes=CONTACT, export_cameras=False, export_lights=False, export_animations=False, **mesh_options)
# AUTO lets Blender gather the packed channels without JPEG compression. The
# ship material roles below decide which of the gathered images become JPEG.
g = json.load(open(os.path.join(tmp, CODE + '.gltf')))
if not UNBAKED:
    try: export_map_policy.apply_base_color_factors(g, CODE)
    except ValueError as e: die(str(e))
for node in g['nodes']:
    if node.get('name') in ARK_BREACH_FRAMES:
        frame = ARK_BREACH_FRAMES[node['name']]
        for key in ('translation', 'rotation'):
            node[key] = frame[key]
# AUTO can emit EXT_texture_webp for source WebP images. The final maps here
# use core glTF formats, so promote those image references to core sources.
for tex in g.get('textures', []):
    extensions = tex.get('extensions', {})
    webp = extensions.pop('EXT_texture_webp', None)
    if webp is not None:
        tex['source'] = webp['source']
        if not extensions:
            del tex['extensions']
for key in ('extensionsUsed', 'extensionsRequired'):
    if 'EXT_texture_webp' in g.get(key, []):
        g[key].remove('EXT_texture_webp')
        if not g[key]:
            del g[key]

binname = g['buffers'][0]['uri']; blob = open(os.path.join(tmp, binname), 'rb').read()
files = {}
# the maps stay outside the glb, named by the format's rule from the job each one does in its material (not from whatever name
# the exporter gave the file)
role = {}
def use(mat, slot, tex):
    if tex is None: return
    i = g['textures'][tex['index']]['source']; pre = CODE if mat['name'] == CODE + '_hull' else mat['name']
    if mat['name'] in destruction['interior_materials']:      # issue 1743: one shared trim set per style (R420: panels, flesh, gland, bone, glass)
        st = re.match(r'trim_[a-z]+_([a-z]+)_[0-9a-f]{8}_', str(g['images'][i].get('name', '')))
        pre = CODE + '_inside_' + (st.group(1) + '_' + st.group(0).split('_')[-2] if st else 'trim')
    nm = f'{pre}_{slot}'
    if mat['name'] in destruction['interior_materials'] and i in role: return  # authored trim maps may be shared
    if i in role and role[i][0] != nm: die(f'one image does two jobs ({role[i][0]} and {nm}): the ORM map must hold occlusion, roughness and metal together')
    role[i] = (nm, slot)
def atlas_emission_slot(sizes, code):
    """Keep the original hull-only emission JPEG. Paired self-light maps are lossless."""
    if code + '_parts_emission' not in sizes: return 'emission'
    for prefix in (code, code + '_parts'):
        if prefix + '_emission' in sizes:
            sizes[prefix + '_emissive'] = sizes.pop(prefix + '_emission')
    return 'emissive'

emission_slot = atlas_emission_slot(MAP_SIZES, CODE)
for mat in sorted(g.get('materials', []), key=lambda m: m.get('name') in destruction['interior_materials']):
    if mat.get('name') not in [CODE + '_hull', CODE + '_parts', CODE + '_glow'] + destruction['interior_materials']: continue
    if mat.get('name') == CODE + '_glow':      # issue 601: the engine glow's own emission map (graded throat, hot spots, soot)
        use(mat, 'emission', mat.get('emissiveTexture')); continue
    pbr = mat.get('pbrMetallicRoughness', {})
    if not UNBAKED and ship.get('bake') == 'stack' and mat['name'] in (CODE + '_hull', CODE + '_parts'):
        orm = pbr.get('metallicRoughnessTexture')
        ao = mat.get('occlusionTexture')
        normal = mat.get('normalTexture')
        if not (orm and ao and normal):
            die(f'{mat["name"]} needs packed occlusion, roughness and metal plus a detail normal')
        if any(pbr.get(key, 1.0) != 1.0 for key in ('metallicFactor', 'roughnessFactor')):
            die(f'{mat["name"]} scales the baked roughness or metallic map')
        if g['textures'][orm['index']]['source'] != g['textures'][ao['index']]['source']:
            die(f'{mat["name"]} must use the same ORM image for occlusion, roughness and metal')
    use(mat, 'base', pbr.get('baseColorTexture')); use(mat, 'orm', pbr.get('metallicRoughnessTexture')); use(mat, 'orm', mat.get('occlusionTexture'))
    use(mat, 'normal', mat.get('normalTexture'))
    use(mat, 'emission' if mat['name'] in destruction['interior_materials'] else emission_slot, mat.get('emissiveTexture'))
for i, im in enumerate(g.get('images', [])):
    if i not in role: die(f'the exporter wrote an image no ship material uses: {im.get("uri")}')
    image_name, slot = role[i]
    lossless = slot in ('base', 'normal', 'orm', 'emissive')
    new = image_name + ('.png' if lossless else '.jpg')
    src, dst = os.path.join(tmp, im['uri']), os.path.join(OUT, new)
    with Image.open(src) as image:
        if image.format == ('PNG' if lossless else 'JPEG'):
            shutil.copyfile(src, dst)
        elif lossless:
            image.save(dst, 'PNG')
        else:
            image.convert('RGB').save(dst, 'JPEG', quality=92)
    im['uri'] = new
    im['name'] = image_name
    if 'mimeType' in im:
        im['mimeType'] = 'image/png' if lossless else 'image/jpeg'
# R420 (global_cohesion_standard.md 6.1): the interior maps' linear means, measured from the files as written, so
# check_export.py can hold every room to the wall ceiling and the emission budget (base colour factor x the map's mean)
imaps = {}
for im in g.get('images', []):
    if im['name'].startswith(CODE + '_inside_') and im['name'].rsplit('_', 1)[-1] in ('base', 'emission', 'orm'):
        with Image.open(os.path.join(OUT, im['uri'])) as image:
            a = np.asarray(image.convert('RGB'), dtype=np.float64) / 255.0
        lin = a if im['name'].endswith('_orm') else np.where(a <= 0.04045, a / 12.92, ((a + 0.055) / 1.055) ** 2.4)
        imaps[im['uri']] = [round(float(v), 5) for v in lin.reshape(-1, 3).mean(0)]
if imaps:
    root_ex = next(n for n in g['nodes'] if n.get('name') == CODE).setdefault('extras', {})
    root_ex.setdefault('voidsworn_destruct', {})['interior_map_means'] = imaps
if not UNBAKED:
    need = {CODE + '_base', CODE + '_orm', CODE + '_normal', CODE + '_parts_base', CODE + '_parts_orm'}
    if ship.get('bake') == 'stack':
        need.add(CODE + '_parts_normal')
    need.update(name for name in MAP_SIZES if name.endswith('_emissive'))
    written = {name for name, _ in role.values()}
    if not need.issubset(written): die(f'the map set is not the format\'s: wrote {sorted(written)}, need {sorted(need)}')
def _clean_frames(doc, data, tag='', **kw):
    import gltf_frame_clean
    try: data, st = gltf_frame_clean.clean_gltf_frames(doc, data, **kw)
    except ValueError as e: die(f'frame clean{tag}: {e}')
    if st['collapsed_dropped'] or st['tangents_repaired']: print(f"[export7] frame clean{tag}: dropped {st['collapsed_dropped']} faces, repaired {st['tangents_repaired']} tangents across {st['primitives_touched']} primitives", flush=True)
    return data

if not UNBAKED: blob = _clean_frames(g, blob)
V2_SUMMARY = None
if DESTRUCT_V2:
    import destruct_v2
    try: blob, v2 = destruct_v2.apply(g, blob, CODE, ROOMS)
    except ValueError as e: die(f'destruct v2: {e}')
    if not UNBAKED: blob = _clean_frames(g, blob, ' (post-v2)', repair_interior_tangents=True)
    destruction['v2'] = v2
    open(os.path.join(OUT, CODE + '_destruct_v2.json'), 'w').write(destruct_v2.sidecar(v2, CODE))
    V2_SUMMARY = dict(segments=len(v2['segments']), joints=len(v2['joints']), joint_faces=len(v2['joint_faces']), rooms=len(v2['rooms']),
                      legal=v2['legal'], sidecar=CODE + '_destruct_v2.json')
    print('[export7] destruct v2:', json.dumps(V2_SUMMARY), flush=True)
if not UNBAKED:
    import gltf_frame_clean
    blob, welded = gltf_frame_clean.weld_exact_vertices(g, blob, CODE)
    if welded: print(f'[export7] welded {welded} exact duplicate vertices', flush=True)
del g['buffers'][0]['uri']; g['buffers'][0]['byteLength'] = len(blob)

def pad_atlases(doc, blob, folder, code):
    """Use final glTF UVs before hashing. Only the ship's own PNG atlases, never shared trim or engine glow."""
    from pathlib import Path
    import pad_gutters as pad
    for index, mat in enumerate(doc.get('materials', [])):
        if mat.get('name') not in (code + '_hull', code + '_parts'): continue
        groups = {}
        for role, ref in pad.slots(mat):
            if role not in ('base', 'orm', 'emission'): continue
            tex = doc['textures'][ref['index']]
            path = Path(folder) / doc['images'][tex['source']]['uri']
            if path.suffix == '.png':
                groups.setdefault((pad.placement(doc, tex, ref), pad.load_size(path, {}, [])), {})[path] = role
        for (place, shape), maps in groups.items():
            uses = [(0, m, p, place) for m, mesh in enumerate(doc['meshes']) for p, prim in enumerate(mesh['primitives'])
                    if prim.get('material') == index]
            parts = pad.uv_triangles([(None, doc, blob)], uses)
            island, slivers = pad.coverage(parts, shape)
            if not island.any() or island.all(): continue
            loop = tuple(mode == pad.REPEAT for mode in reversed(place[-1]))
            near = pad.nearest(island, island, pad.PAD, loop)
            for path, role in maps.items():
                pixels, fmt, icc = pad.load_map(path, {}, [])
                # Black on a self-lit island is real darkness. Copy it exactly, even on its rim.
                seed = island if role == 'emission' else pad.seeds(island, slivers, pixels, loop)
                at, source, _ = pad.paint_for(near, seed, island, pad.PAD, loop)
                result = pad.padded(pixels, role, pad.BLACK, island, at, source)
                if not np.array_equal(result, pixels): path.write_bytes(pad.encode(result, fmt, icc))

if not UNBAKED:
    pad_atlases(g, blob, OUT, CODE)
g.setdefault('asset', {}).setdefault('extras', {}).update(recipe='tools/recipe/7_export.bat', ship=ship['ship'], cell=ship.get('cell'), game_ship=GAME,
                                                         unbaked=UNBAKED, turrets_marked=TURRETS_MARKED)
if PAINT_VARIANT:
    g['asset']['extras']['paint_variant'] = PAINT_VARIANT
if CONTACT:
    g['asset']['extras']['contact_parts'] = dict(version=1, parts=contact_parts)
js = json.dumps(g, separators=(',', ':')).encode('utf-8'); js += b' ' * (-len(js) % 4); blob += b'\0' * (-len(blob) % 4)
with open(os.path.join(OUT, CODE + '.glb'), 'wb') as f:      # glb: header, the JSON chunk, the binary chunk (images by URI)
    f.write(struct.pack('<4sII', b'glTF', 2, 12 + 8 + len(js) + 8 + len(blob)))
    f.write(struct.pack('<I4s', len(js), b'JSON')); f.write(js); f.write(struct.pack('<I4s', len(blob), b'BIN\0')); f.write(blob)
# A re-export may leave earlier maps in OUT. List only this GLB and its maps.
for fn in sorted([CODE + '.glb', *(im['uri'] for im in g.get('images', []))]):
    p = os.path.join(OUT, fn)
    files[fn] = dict(bytes=os.path.getsize(p), sha256=hashlib.sha256(open(p, 'rb').read()).hexdigest())
manifest = dict(name=ship.get('name') or CODE, faction=FAC, cls=CLS, band=HP_CONTRACT.band(CLS),
                game_ship=GAME,
                length_world=LENGTH_WORLD, hardpoints={k: v for k, v in counts.items() if v},
                breaches=counts['breach'], turrets=len(TURRET_NODES), files=files, pc_path=f'godot/assets/ships/{CODE}/')
if WING and not UNBAKED:
    manifest['wing_role'] = GAME
if PAINT_VARIANT:
    manifest['paint_variant'] = PAINT_VARIANT
json.dump(manifest, open(os.path.join(OUT, 'manifest_entry.json'), 'w'), indent=1)
rep = dict(ship=ship['ship'], code=CODE, cell=ship.get('cell'), game_ship=GAME, faction=ship.get('faction'), cls=CLS,
           band=HP_CONTRACT.band(CLS), expected_breach=EXPECTED_BREACH, unbaked=UNBAKED, maps=0 if UNBAKED else min(MAP_SIZES.values(), default=0), maps_target=0 if UNBAKED else MAPS,
           maps_measured=MAP_SIZES, maps_undersized=sorted(k for k, v in MAP_SIZES.items() if v < MAPS),
           triangles=TRIS, turret_triangles=TURRET_TRIS, turrets=TURRET_NODES, door_triangles=DOOR_TRIS, doors=DOOR_NODES, surfaces=len([s for s in J.material_slots if s.material]), destruction=destruction,
           weapons=[dict(slot=i, weapon=wk, arc=arc, hard_points=by_slot.get(i, [])) for i, (wk, arc) in enumerate(WEAPONS)],
           slots_without_hard_points=missing, hardpoints=counts, length_world=LENGTH_WORLD, sheet=sc.get('r209_sheet', ''),
           points_from=('the build (r209_points)' if AUTHORED else 'placed by this export'),
           authored_moved={b['name']: b['moved'] for b in BREACH + RCS + BOARD if 'moved' in b},
           hard_points=[dict(name=h['name'], p=[round(float(v), 5) for v in h['p']], fwd=[round(float(v), 4) for v in h['fwd']],
                             up=[round(float(v), 4) for v in h['up']], frame='ship (x bow, y port, z up)', **h['extras']) for h in HPS],
           manifest=manifest, files=files, seconds=round(time.time() - t0, 1), destruct_v2=V2_SUMMARY,
           not_written=['<CODE>_wreck.glb (the death pieces)', '<CODE>_damage.glb and the skin_<n> hull patches (breach damage)',
                        '<CODE>_emissive.jpg (the glow is its own surface with an emissive factor, no map)'])
json.dump(rep, open(os.path.join(OUT, CODE + '_export.json'), 'w'), indent=1)
if not UNBAKED and rep['maps_undersized']:
    print('[export7] UNDERSIZED maps (the source bake is smaller than the %d target; rebake at stage 5, this export is not complete): %s'
          % (MAPS, ', '.join('%s %d' % (k, MAP_SIZES[k]) for k in rep['maps_undersized'])), flush=True)
print('[export7]', CODE, 'triangles', TRIS, 'hard points', json.dumps(counts), 'turrets', len(TURRET_NODES), f'({TURRET_TRIS} triangles)', 'doors', len(DOOR_NODES), f'({DOOR_TRIS} triangles)', 'files', sorted(files), flush=True)
if missing:
    die('no hard point for ' + ', '.join(missing))
status('WRITTEN ' + CODE + ('  (unbaked test: no maps)' if UNBAKED else ''))
print('[export7] written', OUT, flush=True)
