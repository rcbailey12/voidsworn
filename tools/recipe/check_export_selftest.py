# Ship recipe, stage 7: prove the export check can fail. Takes a real written ship folder (one that passes), makes broken copies
# in a scratch folder next to it and runs check_export.py on each. Every broken copy must fail, and for its own reason (the check's
# problems must name what was broken), so a copy refused for something else does not count:
#   pass            the folder as written                                          must PASS
#   no_slot         every hard point of the last weapon slot renamed away          must FAIL (a weapon slot with no hard point)
#   off_mesh        the first weapon hard point moved 0.05 of the ship's length    must FAIL (a hard point off the mesh)
#                   above the ship mesh's top (issue 623: a point deep in a Chorus throat, moved 0.05 up and out,
#                   still lay on the head's skin)
#   backward        the first weapon hard point turned to aim aft                  must FAIL (a weapon resting aimed backward)
#   wrong_side      the first port weapon point mirrored to starboard (a ship       must FAIL (a port mount on the starboard side)
#                   with no port arc: its port boarding origin, issue 618; a
#                   turret's muzzle is mirrored in the ship frame, issue 676)
#   no_core         hp_core renamed away                                           must FAIL (a required hard point missing)
#   no_socket       extras.socket taken off the first weapon point                 must FAIL (a weapon extra missing)
#   no_engine       every hp_eng renamed away                                      must FAIL (a required hard point missing)
#   no_rcs          every hp_rcs renamed away                                      must FAIL (a required hard point missing)
#   no_board        every hp_board renamed away                                    must FAIL (a required hard point missing)
#   same_side_rcs   starboard braking points replaced with a port point           must FAIL (a side is missing)
#   same_side_board starboard boarding points replaced with a port point          must FAIL (a side is missing)
#   breach_count    the last breach anchor renamed away                            must FAIL (the class and faction count is not met)
#   breach_near     the first breach anchor moved onto the first weapon's muzzle   must FAIL (closer than 0.03 to a part)
#   breach_inward   the first breach anchor turned so +Y points into the ship      must FAIL (+Y is not the outward normal)
#   hull_trim_near  one hull triangle near an anchor marked hull_surface           must PASS (hull trim is exempt)
#   part_near       the same triangle with an unmarked part material               must FAIL (part clearance)
#   no_trim_marker a painted hull's rim marker removed                             must FAIL when anchors rely on that trim
#   turret_merged   (an export with turrets) the turret nodes removed and their      must FAIL (a marked turret merged into the mesh)
#                   muzzles moved onto the ship node, as the export did before 560
#   turret_no_mesh  (an export with turrets) the turning meshes renamed away          must FAIL (a turret with no turning mesh)
#   bell_radius     (each open engine bell, issues 592, 967) that engine's             must FAIL (not the centre of an open bell)
#                   extras.radius doubled
#   bell_plane      the same engine point moved half its radius down its exhaust       must FAIL (not the centre of an open bell)
#   interior_no_uv  (an Interior Kit V2 export, issue 1743) one room surface's UVs      must FAIL (a room surface without interior UVs)
#                   taken off
#   interior_no_trim (a painted V2 export) one room material's detail normal taken off must FAIL (the shared trim maps missing)
#   interior_no_role (a painted V2 export, R420) a room material's interior_role off   must FAIL (a kit zone colour, no role)
#   interior_bright the same, a wall's base colour factor four times over             must FAIL (off the faction table: the
#                   export no longer carries the faction's colour), and show the wall value WARNING (R555: the value
#                   itself is a look number, judged by eye; look_warnings_selftest.py plants a table that agrees at 0.2)
#   interior_lit    the same, a lit room's trim light at emissive strength 400       must PASS with a WARNING (R555: emission guide)
#   interior_glow   the same, a non-core room given a constant lime light              must FAIL (only the core may)
#   interior_guard  (Chorus) a bone material given a light; (Eclipse) a green room     must FAIL (the faction guard)
#   interior_wrong_role a lit non-core room relabelled core (Artoo on PR 1763)         must FAIL (the role does not match its zone)
#   interior_role_contract the contract's interior_roles taken off (PR 1755 reads it)  must FAIL (the game would not see the roles)
#   maps_undersized (a painted export, Artoo on PR 1724) stage 7's report asks for     must FAIL (maps under the target)
#                   twice the size its maps were written at
#   maps_oversized  (a painted export, strike craft too)   the report asks for half    must PASS, reported (R555: the band
#                   the smallest side its maps were written at                         is a floor, never a ceiling)
#   trim_mask       (a painted export, issue 3065) the ship json marks a trim+mask     on V16_37 or I15_11 (R554): must PASS
#                   pilot and the report names one map as the sheet, one as the mask  with its pilot notes, the floor raised
#                                                                                      past every map; any other hull must
#                                                                                      FAIL (pilots it on ... only)
#   trim_mask_none  the same, the report names no mask maps                          must FAIL (no mask maps; another hull:
#                                                                                      the pilot refusal)
#   maps_unreadable (a painted export, Artoo on PR 1724)   one map's header zeroed     must FAIL (size could not be read)
#   lossy_renamed   (a painted export, issue 2391) the hull normal map's bytes made   must FAIL (stored JPEG, read from its bytes)
#                   a JPEG under its .png name
#   lossy_embedded  the same normal moved into the glb as an embedded JPEG          must FAIL (embedded in the glb)
#   lossy_source    (src=JOB given) a stage 5 source ORM map turned JPEG            must FAIL (a stage 5 source map)
#                   O1_37, the kept exception (lossless_maps.json), must PASS all three, reported as kept
#   v2_no_label     (a destruct v2 export, issue 2404) the first ship surface's       must FAIL (no segment label)
#                   segment labels (TEXCOORD_2) taken off
#   v2_unpaired     the same, one joint face node and its payload row removed         must FAIL (a joint face unpaired)
#                   A v1-only export (the switch off, every ship today) is the pass case, unchanged.
# A case whose points the export does not carry is skipped and named (issue 1413: an objective has no guns, and the Relay beacon
# has no engines, braking or boarding points and no breach anchors). The 'pass' case still proves the check accepts that export,
# so a point the game requires and the export lacks fails there, not here.
# usage: python check_export_selftest.py SHIP_JSON EXPORT_DIR [unbaked=1] [src=JOB_DIR]      (exit code 1 when any case does not behave)
import copy, os, sys, json, struct, shutil, subprocess, re
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE)
import check_export as CE, gamedata
shipj, src = sys.argv[1], sys.argv[2]; ship = json.load(open(shipj)); code = ship.get('game_code') or ship['ship']
last = len(gamedata.weapons(ship['game_ship'])) - 1
wing = gamedata.ship_attr(ship['game_ship'], 'cls') == 'Squadron'

def write_glb(path, g, blob):
    js = json.dumps(g, separators=(',', ':')).encode(); js += b' ' * (-len(js) % 4)
    with open(path, 'wb') as f:
        f.write(struct.pack('<4sII', b'glTF', 2, 12 + 8 + len(js) + 8 + len(blob))); f.write(struct.pack('<I4s', len(js), b'JSON')); f.write(js)
        f.write(struct.pack('<I4s', len(blob), b'BIN\0')); f.write(blob)

def first(g, pre):      # the first such node on the ship node itself, else any depth under it (issue 633, issue 661)
    root = next(i for i, n in enumerate(g['nodes']) if n.get('name') == code)
    q, seen = list(g['nodes'][root].get('children', [])), set()
    while q:            # breadth first: the ship node's own points first, then every depth below them; a turret's muzzle is
        i = q.pop(0)    # in its turret's frame, and a muzzle nested under a turning mesh is a great-grandchild
        if i in seen: continue
        seen.add(i)
        if str(g['nodes'][i].get('name', '')).startswith(pre): return g['nodes'][i]
        q.extend(g['nodes'][i].get('children', []))
    return None
def length(g):          # the x extent of the ship mesh, from the POSITION accessors' min and max (glTF requires them)
    root = next(n for n in g['nodes'] if n.get('name') == code); acc = [g['accessors'][pr['attributes']['POSITION']] for pr in g['meshes'][root['mesh']]['primitives']]
    return max(a['max'][0] for a in acc) - min(a['min'][0] for a in acc)
def qmul(a, b):         # glTF quaternions (x, y, z, w): a then b in the node's own frame
    ax, ay, az, aw = a; bx, by, bz, bw = b
    return [aw * bx + ax * bw + ay * bz - az * by, aw * by - ax * bz + ay * bw + az * bx, aw * bz + ax * by - ay * bx + az * bw, aw * bw - ax * bx - ay * by - az * bz]

def no_slot(g):
    for n in g['nodes']:
        if str(n.get('name', '')).startswith(f'hp_w{last}_'): n['name'] = 'x' + n['name']
def top(g):
    """Upper bound in ship space, including turning crowns above the static hull."""
    world, _ = CE.world_matrices(g)
    ymax = -float('inf')
    for i, node in enumerate(g['nodes']):
        if 'mesh' not in node:
            continue
        y = world[i][1]
        for pr in g['meshes'][node['mesh']]['primitives']:
            bounds = g['accessors'][pr['attributes']['POSITION']]
            ymax = max(ymax, y[3] + sum(y[k] * bounds['max' if y[k] >= 0 else 'min'][k] for k in range(3)))
    return ymax
def off_mesh(g):
    n = first(g, 'hp_w'); d = .05 * length(g)
    if 'iris_exit' in n.get('extras', {}):
        x, y, z = n['extras']['iris_exit']
        n['extras']['iris_exit'] = [x, max(y, top(g)) + d, z]
    elif in_turret(g, n):     # issue 661: a turret's muzzle is in its turret's frame, so displace it in the ship (world) frame
        # first, then re-express the target in the node's parent frame; the numbers the comment names then hold for any turn
        import numpy as np
        W, par = CE.world_matrices(g); i = g['nodes'].index(n); p = W[i][:3, 3]
        target = np.array([p[0], max(p[1], top(g)) + d, p[2] + (d if p[2] > 0 else -d), 1.0])
        n['translation'] = [float(v) for v in (np.linalg.inv(W[par[i]]) @ target)[:3]]
    else:
        t = n['translation']; n['translation'] = [t[0], max(t[1], top(g)) + d, t[2] + (d if t[2] > 0 else -d)]
def in_turret(g, n):    # issue 633: the point is a turret's muzzle (its frame is the turret's, not the ship node's)
    root = next(i for i, m in enumerate(g['nodes']) if m.get('name') == code)
    return g['nodes'].index(n) not in set(g['nodes'][root].get('children', []))
def mat_quat(R):        # a rotation matrix as a glTF quaternion (x, y, z, w)
    import numpy as np
    w = np.sqrt(max(0.0, 1 + R[0, 0] + R[1, 1] + R[2, 2])) / 2; x = np.sqrt(max(0.0, 1 + R[0, 0] - R[1, 1] - R[2, 2])) / 2
    y = np.sqrt(max(0.0, 1 - R[0, 0] + R[1, 1] - R[2, 2])) / 2; z = np.sqrt(max(0.0, 1 - R[0, 0] - R[1, 1] + R[2, 2])) / 2
    x = np.copysign(x, R[2, 1] - R[1, 2]); y = np.copysign(y, R[0, 2] - R[2, 0]); z = np.copysign(z, R[1, 0] - R[0, 1])
    return [float(x), float(y), float(z), float(w)]
def backward(g):
    n = first(g, 'hp_w'); n['rotation'] = [0, .7071068, 0, .7071068]   # a quarter turn about +Y: the node's -Z now points along -X (aft)
    if in_turret(g, n):     # a turret's muzzle: turned so it aims aft in the ship's frame, read through its turret
        import numpy as np
        W, par = CE.world_matrices(g); i = g['nodes'].index(n); Rp = W[par[i]][:3, :3]; Rp = Rp / np.linalg.norm(Rp, axis=0)[None, :]
        Raft = np.array(((0.0, 0, 1), (0, 1, 0), (-1, 0, 0)))          # the quarter turn about +Y: -Z to -X
        n['rotation'] = mat_quat(Rp.T @ Raft)
def port_point(g):      # the first port weapon point; a ship with no port arc (issue 618: Eclipse fires T and F) mirrors its port boarding origin
    n = next((n for n in g['nodes'] if re.fullmatch(r'hp_w\d+_.+_P_\d+', str(n.get('name', '')))), None)
    return n or next((n for n in g['nodes'] if str(n.get('name', '')).startswith('hp_board_') and (n.get('extras') or {}).get('side') == 'P'), None)
def wrong_side(g):
    n = port_point(g)
    if in_turret(g, n):     # issue 676: a ship whose port guns are all turret muzzles (A16, A17 after R241 cut the casemates);
        # a muzzle is in its turret's frame, so mirror it in the ship (world) frame, then re-express it in the parent frame
        import numpy as np
        W, par = CE.world_matrices(g); i = g['nodes'].index(n); p = W[i][:3, 3]
        n['translation'] = [float(v) for v in (np.linalg.inv(W[par[i]]) @ np.array([p[0], p[1], -p[2], 1.0]))[:3]]
    else:
        t = n['translation']; n['translation'] = [t[0], t[1], -t[2]]
def no_core(g): first(g, 'hp_core')['name'] = 'x_core'
def no_socket(g): first(g, 'hp_w')['extras'].pop('socket')
def no_engine(g):
    for n in g['nodes']:
        if str(n.get('name', '')).startswith('hp_eng_'): n['name'] = 'x' + n['name']
def no_rcs(g):
    for n in g['nodes']:
        if str(n.get('name', '')).startswith('hp_rcs_'): n['name'] = 'x' + n['name']
def no_board(g):
    for n in g['nodes']:
        if str(n.get('name', '')).startswith('hp_board_'): n['name'] = 'x' + n['name']
def breach_count(g):
    n = [n for n in g['nodes'] if str(n.get('name', '')).startswith('hp_breach_')][-1]; n['name'] = 'x' + n['name']
def breach_near(g):
    m = first(g, 'hp_w'); b = first(g, 'hp_breach_'); b['translation'] = list(m['translation'])
    if 'iris_exit' in m.get('extras', {}):
        b['translation'] = list(m['extras']['iris_exit'])
    elif in_turret(g, m):     # a turret's muzzle: its place in the ship node's frame
        import numpy as np
        W, par = CE.world_matrices(g); root = next(i for i, n in enumerate(g['nodes']) if n.get('name') == code)
        b['translation'] = [float(v) for v in (np.linalg.inv(W[root]) @ W[g['nodes'].index(m)])[:3, 3]]
def breach_inward(g):
    n = first(g, 'hp_breach_'); n['rotation'] = qmul(n.get('rotation', [0, 0, 0, 1]), [1, 0, 0, 0])   # a half turn about its own X: +Y now points in


def near_anchor_primitive(g, trim):
    """Duplicate just the hull triangle nearest an anchor, sharing its real geometry accessors.
    Only its material marker differs between the two cases: hull trim must pass, an unmarked part must fail."""
    import copy
    import numpy as np
    root = next(n for n in g['nodes'] if n.get('name') == code)
    prims = g['meshes'][root['mesh']]['primitives']
    hull = next(p for p in prims if g['materials'][p['material']].get('name') == code + '_hull')
    p = np.array(first(g, 'hp_breach_')['translation'])
    pos = CE.accessor(g, _blob0, hull['attributes']['POSITION'])
    ids = CE.accessor(g, _blob0, hull['indices']).reshape(-1, 3)
    tris = pos[ids]; k = int(np.argmin(CE.tri_dist(p, tris[:, 0], tris[:, 1], tris[:, 2])))
    assert CE.tri_dist(p, *[tris[k:k + 1, i] for i in range(3)])[0] < CE.BREACH_CLEAR
    acc = copy.deepcopy(g['accessors'][hull['indices']]); acc['count'] = 3
    acc['byteOffset'] = acc.get('byteOffset', 0) + k * 3 * np.dtype(CE.CT[acc['componentType']]).itemsize
    acc.pop('min', None); acc.pop('max', None)
    probe = copy.deepcopy(hull); probe['indices'] = len(g['accessors']); g['accessors'].append(acc)
    material = copy.deepcopy(g['materials'][hull['material']]); material['name'] = 'anchor_probe'
    material.setdefault('extras', {}).pop('hull_surface', None)
    if trim: material['extras']['hull_surface'] = 1
    probe['material'] = len(g['materials']); g['materials'].append(material); prims.append(probe)
    v2 = (root.get('extras') or {}).get('voidsworn_destruct', {}).get('v2')
    if v2 and 'TEXCOORD_2' in hull['attributes']:      # issue 2404: the probe shares the hull's labels; give it its one range
        seg = int(round(float(CE.accessor(g, _blob0, hull['attributes']['TEXCOORD_2'])[ids[k][0]][0])))
        v2['ranges'].append(dict(surface='anchor_probe', ranges=[[seg, 0, 1]]))


def hull_trim_near(g): near_anchor_primitive(g, True)
def part_near(g): near_anchor_primitive(g, False)
def no_trim_marker(g):
    for m in g['materials']: (m.get('extras') or {}).pop('hull_surface', None)

def no_interior(g):
    root = next(n for n in g['nodes'] if n.get('name') == code)
    mats = root['extras']['voidsworn_destruct']['interior_materials']
    g['meshes'][root['mesh']]['primitives'] = [p for p in g['meshes'][root['mesh']]['primitives'] if g['materials'][p['material']]['name'] not in mats]

def no_seams(g):
    next(n for n in g['nodes'] if n.get('name') == code)['extras']['voidsworn_destruct']['seams'] = []

def liner_only(g):
    root = next(n for n in g['nodes'] if n.get('name') == code)
    mats = root['extras']['voidsworn_destruct']['interior_materials']
    g['meshes'][root['mesh']]['primitives'] = [p for p in g['meshes'][root['mesh']]['primitives'] if g['materials'][p['material']]['name'] not in mats or g['materials'][p['material']]['name'] == code + '_inside_skin']
    root['extras']['voidsworn_destruct']['interior_materials'] = [code + '_inside_skin']
def _room_mats(g):
    root = next(n for n in g['nodes'] if n.get('name') == code)
    return root, [m for m in root['extras']['voidsworn_destruct']['interior_materials'] if m != code + '_inside_skin']
def interior_no_uv(g):  # issue 1743: an Interior Kit V2 room surface without its interior UVs
    root, mats = _room_mats(g)
    p = next(p for p in g['meshes'][root['mesh']]['primitives'] if g['materials'][p['material']]['name'] in mats and 'TEXCOORD_0' in p['attributes'])
    del p['attributes']['TEXCOORD_0']
def interior_no_trim(g):  # issue 1743: a painted V2 room material without the shared trim's detail normal
    root, mats = _room_mats(g)
    next(m for m in g['materials'] if m.get('name') in mats and m.get('normalTexture')).pop('normalTexture')
def _room(g, test):   # the first painted V2 room material that test accepts
    root, mats = _room_mats(g)
    return next(m for m in g['materials'] if m.get('name') in mats and test(m))
def _role(m): return (m.get('extras') or {}).get('interior_role')
def interior_no_role(g):  # R420: a room material that names no role (a kit.py zone colour)
    _room(g, lambda m: _role(m))['extras'].pop('interior_role')
def _bright_ok(m): return _role(m) not in ('bone', 'glass', 'glass_strut', None)
def _room_albedo(g, m):  # a room's albedo mean as the check measures it: base colour factor x the base map's mean
    import numpy as np
    pbr = m.get('pbrMetallicRoughness', {}); base = CE._map_mean(g, src, {}, pbr.get('baseColorTexture'))
    return float(np.mean(np.array(pbr.get('baseColorFactor', [1, 1, 1, 1])[:3], float) * (base if base is not None else 1.0)))
def _brightest_wall(g):  # the brightest room the wall ceiling binds (issue 3783: the first one can be a dark Glasswright frame)
    root, mats = _room_mats(g)
    return max((m for m in g['materials'] if m.get('name') in mats and _bright_ok(m)), key=lambda m: _room_albedo(g, m))
def interior_bright(g):  # R420: a wall over the shared value ceiling (the chalk-white corridor)
    # The planted albedo is 1.5x the faction's wall guide on the brightest such room, measured the way the check measures it.
    # x4 capped at 1.0 left a dark Glasswright frame (0.167) under the 0.45 guide, so no WARNING came (issue 3783).
    import interior_trim as IT
    m = _brightest_wall(g); pbr = m['pbrMetallicRoughness']
    wall = IT.faction_interior(FAC).get('wall_max', IT.WALL_MAX)
    k = max(1.5 * wall / max(_room_albedo(g, m), 1e-6), 4.0)
    pbr['baseColorFactor'] = [k * c for c in pbr.get('baseColorFactor', [1, 1, 1, 1])[:3]] + [1]
def _lit_room(m): return _role(m) not in ('core', None) and bool(m.get('emissiveTexture')) and max(m.get('emissiveFactor', [0])) > 0
def _room_light(g, m):  # a room's light per unit of strength, as the check measures it: factor x the emission map's mean
    import numpy as np
    em = CE._map_mean(g, src, {}, m.get('emissiveTexture'))
    return float(np.mean(np.array(m.get('emissiveFactor', [0, 0, 0])[:3], float) * em)) if em is not None else 0.0
def _brightest_lit(g):  # the lit room with the highest measured light, or None when no room's light measures above zero
    root, mats = _room_mats(g)
    lit = [(_room_light(g, m), m) for m in g['materials'] if m.get('name') in mats and _lit_room(m)]
    lit = [(v, m) for v, m in lit if v > 0]
    return max(lit, key=lambda vm: vm[0])[1] if lit else None
def interior_lit(g):  # R555: a lit room's trim light far over the emission guide is a warning, never a fail
    # The planted light is four times the shared guide (every faction's guide is at most that), on the brightest lit room,
    # measured the way the check measures it (factor x strength x the emission map's mean). A flat 400 on the first lit room
    # was not enough for a nearly black trim map: the Glasswright CD5 frame map (mean about 0.0006) stayed at 0.153 and raised
    # no warning (issue 3783, Colab ithar batch). The expected WARNING names this room (WARN_EXPECT below).
    import interior_trim as IT
    m = _brightest_lit(g)
    m.setdefault('extensions', {})['KHR_materials_emissive_strength'] = dict(
        emissiveStrength=max(400.0, 4 * IT.EMISSION_AREA_MAX / _room_light(g, m)))
def interior_glow(g):  # R420: a non-core room with a constant full-surface light (the neon vat)
    m = _room(g, lambda m: _role(m) not in ('core', None))
    m.pop('emissiveTexture', None); m['emissiveFactor'] = [0.55, 0.85, 0.1]
def interior_wrong_role(g):  # Artoo on PR 1763: a lit wall relabelled core, so the exemptions would let it through
    m = _room(g, lambda m: _role(m) not in ('core', None)); m['extras']['interior_role'] = 'core'
    m.pop('emissiveTexture', None); m['emissiveFactor'] = [1, 1, 1]
    root, _ = _room_mats(g); root['extras']['voidsworn_destruct'].setdefault('interior_roles', {})[m['name']] = 'core'   # the contract agrees
def interior_role_contract(g):  # PR 1755: a room role the contract does not carry never reaches the game
    root, _ = _room_mats(g); root['extras']['voidsworn_destruct'].pop('interior_roles', None)
def interior_guard(g):  # R420 faction guards: Chorus bone that glows; Eclipse green
    if FAC == 'chorus':
        m = _room(g, lambda m: _role(m) == 'bone'); m['emissiveFactor'] = [0.3, 0.3, 0.1]
    else:
        m = _room(g, lambda m: _role(m) not in ('core', None)); m['pbrMetallicRoughness']['baseColorFactor'] = [0.05, 0.2, 0.05, 1]
def turret_merged(g):   # issue 560: the turrets folded back into the ship mesh (turret nodes gone, their muzzles on the ship node)
    W, par = CE.world_matrices(g); root = next(i for i, n in enumerate(g['nodes']) if n.get('name') == code)
    for i, n in enumerate(g['nodes']):
        if re.fullmatch(r'turret_\d+', str(n.get('name', ''))):
            for c in list(n.get('children', [])):
                if str(g['nodes'][c].get('name', '')).startswith('hp_w'):
                    g['nodes'][c]['translation'] = [float(v) for v in W[c][:3, 3]]; g['nodes'][c]['rotation'] = n.get('rotation', [0, 0, 0, 1])
                    n['children'].remove(c); g['nodes'][root]['children'].append(c)
            g['nodes'][root]['children'].remove(i); n['name'] = 'x' + n['name']; n.pop('extras', None)
def turret_no_mesh(g):
    for n in g['nodes']:
        if re.fullmatch(r'turret_\d+_turn', str(n.get('name', ''))): n['name'] += 'x'

def skin_pivot(n, fitted):
    ex = n.get('extras') or {}
    return ex.get('skin_bone') and (ex.get('skin_role') == 'weapon') == fitted


def flex_no_skin(g, fitted):
    pivot = next(n for n in g['nodes'] if skin_pivot(n, fitted))
    children = list(pivot['children'])
    while children:
        node = g['nodes'][children.pop()]
        if 'skin' in node:
            node.pop('skin')
            return
        children.extend(node.get('children', []))
    raise ValueError(f'{pivot["name"]}: cannot remove a skin that was not written')


def flex_no_muzzle(g, fitted):
    pivot = next(n for n in g['nodes'] if skin_pivot(n, fitted))
    muzzle = next(i for i in pivot['children'] if g['nodes'][i]['name'].startswith('hp_w'))
    pivot['children'].remove(muzzle)
    g['nodes'][muzzle]['name'] = 'x_missing_muzzle'


def ribbon_bad_style(g):
    pivot = next(n for n in g['nodes'] if skin_pivot(n, True))
    pivot['extras']['weapon_skin'] = 'unsupported'


def iris_no_morph(g):
    name = first(g, 'hp_w')['extras']['iris']
    mesh = next(n['mesh'] for n in g['nodes'] if n.get('name') == name)
    g['meshes'][mesh]['extras'].pop('targetNames')


_g0, _blob0 = CE.read_glb(os.path.join(src, code + '.glb'))
def has(pre): return any(str(n.get('name', '')).startswith(pre) for n in _g0['nodes'])
SKIPPED = []
def want(names, ok, cases):     # issue 1413: add the cases only when the export carries their points; name the rest as skipped
    global CASES
    if ok: CASES += cases
    else: SKIPPED.extend(names)
CASES = (('pass', None, 0, ''),)
GUNS, BREACH = has('hp_w'), has('hp_breach_')
want(['no_slot', 'off_mesh', 'backward', 'no_socket'], GUNS,
     (('no_slot', no_slot, 1, f'weapon slot {last} '), ('off_mesh', off_mesh, 1, 'off the mesh'),
      ('backward', backward, 1, 'aimed backward'), ('no_socket', no_socket, 1, 'no extras.socket')))
if GUNS and first(_g0, 'hp_w').get('extras', {}).get('iris'):
    CASES += (('iris_no_morph', iris_no_morph, 1, 'no matching IrisOpen blade mesh'),)
want(['no_core'], has('hp_core'), (('no_core', no_core, 1, 'hp_core'),))
want(['no_engine'], has('hp_eng_'), (('no_engine', no_engine, 1, 'hp_eng'),))
if not wing:
    PORT = port_point(_g0)
    WRONG_SIDE = 'a port mount must sit' if PORT is not None and str(PORT.get('name', '')).startswith('hp_w') else 'a port boarding origin sits on the other side'
    want(['wrong_side'], PORT is not None, (('wrong_side', wrong_side, 1, WRONG_SIDE),))
    want(['no_rcs'], has('hp_rcs_'), (('no_rcs', no_rcs, 1, 'hp_rcs'),))
    want(['no_board'], has('hp_board_'), (('no_board', no_board, 1, 'hp_board'),))
    want(['breach_count', 'breach_inward', 'hull_trim_near', 'part_near'], BREACH,
         (('breach_count', breach_count, 1, 'hp_breach'), ('breach_inward', breach_inward, 1, 'is not the outward normal')))
    want(['breach_near'], BREACH and GUNS, (('breach_near', breach_near, 1, 'from a part (at least'),))
    CASES += (('no_interior', no_interior, 1, 'no authored interior geometry'), ('no_seams', no_seams, 1, 'no authored break seams'),
              ('liner_only', liner_only, 1, 'no authored interior rooms'))
    if BREACH: CASES += (('hull_trim_near', hull_trim_near, 0, ''), ('part_near', part_near, 1, 'from a part (at least'))
    # issue 1743: an Interior Kit V2 export (voidsworn_destruct.interior_kit 2) must fail without its interior UVs, and, painted,
    # without its shared trim maps; a legacy export has neither, so the cases are named as skipped
    _root0 = next(n for n in _g0['nodes'] if n.get('name') == code)
    V2 = int(_root0.get('extras', {}).get('voidsworn_destruct', {}).get('interior_kit', 0) or 0) >= 2
    want(['interior_no_uv'], V2, (('interior_no_uv', interior_no_uv, 1, 'have no interior UVs'),))
    want(['interior_no_trim'], V2 and 'unbaked=1' not in sys.argv[3:], (('interior_no_trim', interior_no_trim, 1, 'lack the shared interior trim maps'),))
    PAINTED = V2 and 'unbaked=1' not in sys.argv[3:]
    FAC = ship.get('faction')
    _roles0 = {_role(m) for m in _g0.get('materials', []) if m.get('name') in _room_mats(_g0)[1]}
    want(['interior_no_role', 'interior_glow', 'interior_wrong_role', 'interior_role_contract'], PAINTED,
         (('interior_no_role', interior_no_role, 1, 'names no interior_role'), ('interior_glow', interior_glow, 1, 'has a constant light'),
          ('interior_wrong_role', interior_wrong_role, 1, 'does not match its zone'),
          ('interior_role_contract', interior_role_contract, 1, 'missing from the contract interior_roles')))
    # the Glasswrights' rooms are all glass, which the wall ceiling does not bind
    want(['interior_bright'], PAINTED and bool(_roles0 - {'bone', 'glass', 'glass_strut', None}),
         (('interior_bright', interior_bright, 1, 'off the faction table'),))
    _lit0 = _brightest_lit(_g0) if PAINTED else None
    if PAINTED and _lit0 is None and any(_lit_room(m) and m.get('name') in _room_mats(_g0)[1] for m in _g0.get('materials', [])):
        print('skip interior_lit: no lit room has a measurable light (emissive factor x emission map mean is 0); the pass case still checks the export')
    elif _lit0 is not None:
        CASES += (('interior_lit', interior_lit, 0, ''),)
    else:
        SKIPPED.append('interior_lit')
    if PAINTED and FAC in ('chorus', 'eclipse'):
        CASES += (('interior_guard', interior_guard, 1, 'Chorus bone' if FAC == 'chorus' else 'is green'),)

def sided_points(g, kind, side):
    return [n for n in g['nodes'] if n.get('name', '').startswith(f'hp_{kind}_') and n.get('extras', {}).get('side') == side]

def same_side(g, kind):
    port = sided_points(g, kind, 'P')[0]
    for starboard in sided_points(g, kind, 'S'):
        name = starboard['name']
        starboard.clear()
        starboard.update(copy.deepcopy(port), name=name)

for kind in ('rcs', 'board'):
    if sided_points(_g0, kind, 'P') and sided_points(_g0, kind, 'S'):
        CASES += ((f'same_side_{kind}', lambda g, kind=kind: same_side(g, kind), 1, f'hp_{kind} on each side'),)
if first(_g0, 'hp_eng_') is not None:
    def engine_bad_shape(g): first(g, 'hp_eng_').setdefault('extras', {})['shape'] = 'hex_prism'
    CASES += (('engine_bad_shape', engine_bad_shape, 1, 'extras.shape'),)
if not wing and BREACH and any((m.get('extras') or {}).get('hull_surface') for m in _g0.get('materials', [])):
    CASES += (('no_trim_marker', no_trim_marker, 1, 'from a part (at least'),)
_turrets = [n for n in _g0['nodes'] if re.fullmatch(r'turret_\d+', str(n.get('name', '')))]
if _turrets:     # issue 560: only an export that has turrets
    CASES += (('turret_merged', turret_merged, 1, 'merged it into the ship mesh'),)
if any(not n.get('extras', {}).get('skin_bone') for n in _turrets):
    CASES += (('turret_no_mesh', turret_no_mesh, 1, 'no turning mesh'),)
if any(skin_pivot(n, False) for n in _turrets):
    CASES += (('flank_no_skin', lambda g: flex_no_skin(g, False), 1, 'expected one flank skin'),
              ('flank_no_mouth', lambda g: flex_no_muzzle(g, False), 1, 'one fitted mouth'))
if any(skin_pivot(n, True) for n in _turrets):
    CASES += (('ribbon_no_skin', lambda g: flex_no_skin(g, True), 1, 'no turning mesh'),
              ('ribbon_no_muzzle', lambda g: flex_no_muzzle(g, True), 1, 'carries no hp_w muzzle'),
              ('ribbon_bad_style', ribbon_bad_style, 1, 'invalid tracking ribbon rig'))
# issue 2404: a destruct v2 export (voidsworn_destruct.v2, the ship json's destruct_v2 switch on) must fail when one surface
# loses its segment labels and when a joint face loses its partner; a v1-only export is the pass case above, unchanged
def v2_no_label(g): g['meshes'][next(n for n in g['nodes'] if n.get('name') == code)['mesh']]['primitives'][0]['attributes'].pop('TEXCOORD_2', None)
def v2_unpaired(g):
    root = next(i for i, n in enumerate(g['nodes']) if n.get('name') == code); f = g['nodes'][root]['extras']['voidsworn_destruct']['v2']['joint_faces'].pop(0)
    i = next(i for i, n in enumerate(g['nodes']) if n.get('name') == f['node']); g['nodes'][root]['children'].remove(i); g['nodes'][i] = dict(name='x_removed')
_v2_0 = (next(n for n in _g0['nodes'] if n.get('name') == code).get('extras') or {}).get('voidsworn_destruct', {}).get('v2')
if not wing and _v2_0 and _v2_0.get('joint_faces'):
    CASES += (('v2_no_label', v2_no_label, 1, 'have no segment label'), ('v2_unpaired', v2_unpaired, 1, 'is unpaired'))
def checked_points():
    cj = os.path.join(src, code + '_check.json')
    # Read this check's result, never an older check's cached list of bells.
    subprocess.run([sys.executable, os.path.join(HERE, 'check_export.py'), shipj, src] + sys.argv[3:], capture_output=True)
    if not os.path.exists(cj): return []
    return json.load(open(cj)).get('rows', [])
POINTS = checked_points()
BELLS = [r['name'] for r in POINTS if (r.get('bell') or {}).get('ok')]
RECTANGULAR_EXHAUSTS = [r['name'] for r in POINTS if (r.get('exhaust') or {}).get('ok')]
BOMB_TUBES = [r['name'] for r in POINTS if (r.get('bomb_tube') or {}).get('ok')]
def bell_node(g, name): return next(n for n in g['nodes'] if n.get('name') == name)
def bell_radius(g, name): n = bell_node(g, name); n['extras']['radius'] = 2 * float(n['extras']['radius'])
def bell_plane(g, name):
    # Move half a radius in the same scene frame used by the check, including a parent's scale or rotation.
    import numpy as np
    n = bell_node(g, name); i = g['nodes'].index(n); W, par = CE.world_matrices(g); M = W[i]
    fwd = M[:3, :3] @ np.array((0, 0, -1.0)); fwd /= np.linalg.norm(fwd)
    target = np.append(M[:3, 3] + .5 * float(n['extras']['radius']) * fwd, 1.0)
    local = np.linalg.inv(W[par[i]] if i in par else np.eye(4)) @ target
    if 'matrix' in n: n['matrix'][12:15] = [float(v) for v in local[:3]]
    else: n['translation'] = [float(v) for v in local[:3]]
for k, name in enumerate(BELLS):
    # Preserve the original case names for the first bell; also prove every other open bell can fail.
    suffix = '' if k == 0 else '_' + name
    CASES += (('bell_radius' + suffix, lambda g, name=name: bell_radius(g, name), 1, 'not the centre of an open engine bell'),
              ('bell_plane' + suffix, lambda g, name=name: bell_plane(g, name), 1, 'not the centre of an open engine bell'))

for name in BOMB_TUBES:
    error = 'not the centre of an open bomb tube'
    CASES += ((f'bomb_radius_{name}', lambda g, name=name: bell_radius(g, name), 1, error),
              (f'bomb_exit_{name}', lambda g, name=name: bell_plane(g, name), 1, error))

def double_exhaust_size(g, name, axis):
    bell_node(g, name)['extras']['aperture'][axis] *= 2

for name in RECTANGULAR_EXHAUSTS:
    error = 'not the centre of an open rectangular exhaust'
    CASES += ((f'exhaust_width_{name}', lambda g, name=name: double_exhaust_size(g, name, 0), 1, error),
              (f'exhaust_height_{name}', lambda g, name=name: double_exhaust_size(g, name, 1), 1, error),
              (f'exhaust_plane_{name}', lambda g, name=name: bell_plane(g, name), 1, error))
POST = {}      # cases that break a file beside the glb (the glb itself is copied as written)
SHIPJ = {}     # cases that run the check with another ship json (the trim+mask pilot mark)
def maps_undersized(d):
    rp = os.path.join(d, code + '_export.json'); r = json.load(open(rp))
    r['maps_target'] = 2 * max(CE.image_size(os.path.join(d, f)) and max(CE.image_size(os.path.join(d, f))) or 0
                               for f in os.listdir(d) if re.fullmatch(re.escape(code) + r'_(base|orm|normal)\.\w+', f))
    json.dump(r, open(rp, 'w'), indent=1)
def maps_oversized(d):
    rp = os.path.join(d, code + '_export.json'); r = json.load(open(rp))
    r['maps_target'] = min(min(CE.image_size(os.path.join(d, f)) or (2, 2)) for f in os.listdir(d)
                           if re.fullmatch(re.escape(code) + r'_(base|orm|normal)\.\w+', f)) // 2
    json.dump(r, open(rp, 'w'), indent=1)
def trim_mask_mark(d, with_mask):     # issue 3065: a pilot ship's report names its trim sheet and mask; the floor is raised past
    rp = os.path.join(d, code + '_export.json'); r = json.load(open(rp))      # every map, so only the pilot mode lets it pass
    maps = sorted(f for f in os.listdir(d) if re.fullmatch(re.escape(code) + r'(_parts)?_(base|orm|normal|emission)\.\w+', f))
    r['maps_target'] = 4 * max(max(CE.image_size(os.path.join(d, f)) or (1, 1)) for f in maps)
    r['trim_mask'] = dict(sheet=maps[:1], mask=maps[1:2] if with_mask else [])
    json.dump(r, open(rp, 'w'), indent=1)
    sj = os.path.join(d, '_ship.json'); sh = dict(ship); sh['trim_mask'] = True; json.dump(sh, open(sj, 'w'), indent=1)
    SHIPJ[os.path.basename(d)] = sj
def maps_unreadable(d):
    f = sorted(f for f in os.listdir(d) if re.fullmatch(re.escape(code) + r'_(base|orm|normal)\.\w+', f))[0]
    b = open(os.path.join(d, f), 'rb').read(); open(os.path.join(d, f), 'wb').write(b'\x00' * 32 + b[32:])
# strike craft too (Board audit on PR 1724): their maps are checked against the 1024 band like every other ship
if 'unbaked=1' not in sys.argv[3:] and os.path.exists(os.path.join(src, code + '_export.json')):
    CASES += (('maps_undersized', None, 1, 'maps under the'), ('maps_oversized', None, 0, ''),
              ('maps_unreadable', None, 1, 'size could not be read'),
              ('trim_mask', None, 0 if code in CE.TRIM_MASK_PILOTS else 1, '' if code in CE.TRIM_MASK_PILOTS else 'pilots it on'),
              ('trim_mask_none', None, 1, 'no trim_mask mask maps' if code in CE.TRIM_MASK_PILOTS else 'pilots it on'))
    POST['maps_undersized'] = maps_undersized; POST['maps_oversized'] = maps_oversized; POST['maps_unreadable'] = maps_unreadable
    POST['trim_mask'] = lambda d: trim_mask_mark(d, True); POST['trim_mask_none'] = lambda d: trim_mask_mark(d, False)
# issue 2391: the lossless gate reads the maps' real bytes and roles. A JPEG under a normal map's .png name, a JPEG normal
# embedded in the glb, and (with src=JOB) a stage 5 source ORM map turned JPEG must each fail; O1_37 is the kept exception
import lossless_maps as LOSSLESS
ARGS = {}      # cases that run the check with other arguments (the stage 5 source copy)
def _normal_uri(g):
    roles = LOSSLESS.image_roles(g)
    return next((g['images'][i]['uri'] for i in sorted(roles) if 'normal' in roles[i] and g['images'][i].get('uri')), None)
def lossy_renamed(d):
    u = _normal_uri(CE.read_glb(os.path.join(d, code + '.glb'))[0]); open(os.path.join(d, u), 'wb').write(LOSSLESS._jpg()[0])
def lossy_embedded(d):
    p = os.path.join(d, code + '.glb'); g, blob = CE.read_glb(p); u = _normal_uri(g); jpg = LOSSLESS._jpg()[0]
    i = next(k for k, im in enumerate(g['images']) if im.get('uri') == u)
    blob = blob + b'\0' * (-len(blob) % 4); g.setdefault('bufferViews', []).append(dict(buffer=0, byteOffset=len(blob), byteLength=len(jpg)))
    g['images'][i] = dict(bufferView=len(g['bufferViews']) - 1, mimeType='image/png', name=g['images'][i].get('name', u))
    blob += jpg + b'\0' * (-len(jpg) % 4); g['buffers'][0]['byteLength'] = len(blob); write_glb(p, g, blob)
def lossy_source(d):
    job = dict(x.split('=', 1) for x in sys.argv[3:] if '=' in x).get('src'); sd = os.path.join(d, '_stage5'); os.makedirs(sd, exist_ok=True)
    maps = LOSSLESS.source_maps(job, ship.get('cell') or ship['ship'])
    for f in maps: shutil.copyfile(f, os.path.join(sd, os.path.basename(f)))
    orm = next(f for f in maps if '_orm.' in f); open(os.path.join(sd, os.path.basename(orm)), 'wb').write(LOSSLESS._jpg()[0])
    ARGS['lossy_source'] = [a for a in sys.argv[3:] if not a.startswith('src=')] + ['src=' + sd]
if 'unbaked=1' not in sys.argv[3:] and _normal_uri(_g0):
    _kept = code in LOSSLESS.kept_lossy()
    CASES += (('lossy_renamed', None, 0 if _kept else 1, '' if _kept else 'is stored JPEG'),
              ('lossy_embedded', None, 0 if _kept else 1, '' if _kept else 'embedded in the glb'))
    POST['lossy_renamed'] = lossy_renamed; POST['lossy_embedded'] = lossy_embedded
    _src = dict(x.split('=', 1) for x in sys.argv[3:] if '=' in x).get('src')
    if any('_orm.' in f for f in LOSSLESS.source_maps(_src, ship.get('cell') or ship['ship'])):
        CASES += (('lossy_source', None, 0 if _kept else 1, '' if _kept else 'stage 5 source map'),); POST['lossy_source'] = lossy_source
    else: print('skip lossy_source: no src= stage 5 job folder with an ORM source map was given')
if SKIPPED: print('skip', ', '.join(SKIPPED) + ': the export carries none of their points (the pass case proves the check accepts that)')
# R555 (Ryan Dec 6 2026): these cases pass, and must say why on a WARNING or note line
WARN_EXPECT = dict(interior_bright='WARNING: interior palette', interior_lit='WARNING: interior palette',
                   maps_oversized='floor (allowed, R555')
if code in CE.TRIM_MASK_PILOTS: WARN_EXPECT['trim_mask'] = 'trim+mask pilot (issue 3065)'
if 'interior_bright' in [c[0] for c in CASES]: WARN_EXPECT['interior_bright'] = f'WARNING: interior palette: {_brightest_wall(_g0)["name"]} ('
if globals().get('_lit0') is not None: WARN_EXPECT['interior_lit'] = f'WARNING: interior palette: {_lit0["name"]} ('
bad = 0; base = os.path.join(src, '_selftest')
for name, fn, want, why_must in CASES:
    d = os.path.join(base, name); os.makedirs(d, exist_ok=True)
    for f in os.listdir(src):
        if os.path.isfile(os.path.join(src, f)) and not f.endswith('.glb'): shutil.copyfile(os.path.join(src, f), os.path.join(d, f))
    g, blob = CE.read_glb(os.path.join(src, code + '.glb'))
    if fn: fn(g)
    write_glb(os.path.join(d, code + '.glb'), g, blob)
    if name in POST: POST[name](d)
    mp = os.path.join(d, 'manifest_entry.json')
    if os.path.exists(mp):      # keep the manifest in step, so the only problem is the one this case broke
        c = {}
        for n in g['nodes']:
            ex = n.get('extras') or {}
            if ex.get('kind') and str(n.get('name', '')).startswith('hp_'): c[ex['kind']] = c.get(ex['kind'], 0) + 1
        m = json.load(open(mp)); m['hardpoints'] = c; m['breaches'] = c.get('breach', 0)
        json.dump(m, open(mp, 'w'), indent=1)
    r = subprocess.run([sys.executable, os.path.join(HERE, 'check_export.py'), SHIPJ.get(name, shipj), d] + ARGS.get(name, sys.argv[3:]), capture_output=True, text=True)
    probs = [l[17:] for l in r.stdout.splitlines() if 'PROBLEM' in l]; why = [l for l in probs if why_must and why_must in l][:1]
    ok = (r.returncode == want) and (not want or bool(why)); bad += not ok
    if ok and name in WARN_EXPECT and WARN_EXPECT[name] not in r.stdout:      # R555: a look number shows as a line, never silent
        ok = False; bad += 1; why = [f'no "{WARN_EXPECT[name]}" line in its output']
    print(('ok  ' if ok else 'WRONG'), f'{name}: the check ' + ('passed' if r.returncode == 0 else 'failed') + (' as it must' if ok else
          ', and it must not' if r.returncode != want else f', but not for the broken {name} (no "{why_must}" among its problems)'), '|', (why or probs or [''])[0])
print('PASS the export check fails when it should' if not bad else 'FAIL the export check let a broken export through (or refused a good one)')
sys.exit(1 if bad else 0)
