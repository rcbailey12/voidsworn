# The build contract between a build sheet and the ship recipe (issue 592; RULEBOOK 0.9, R225: each fact has one home).
# The approved build sheet (ships/<code>.py, built with kit.py) is the design: its masses, part builders, mounts, seams,
# insides and hard points are decided there once. This step turns the built sheet scene, in place, into the scene the recipe
# stages read (audit.py, export7.py, export3.py, render and outline tools), without changing the design:
#
#   datum                     the sheet writes (one home)                   the recipe reads (this step writes it)
#   units                     world units, design origin                    length one: every mesh scaled by 1 / model length
#                                                                           (the x extent of the outside), about the same origin
#   class length              ships/<code>.py LENGTH                        scene r209_length_world (export7 and the manifest)
#   hull thickness            the hull loft's solidify modifier 'shell'     the same modifier, named 'skin', thickness scaled
#   insides                   objects with inside=True (decks, bulkheads,  role 'interior', visible to the render and export
#                             rooms), in the <code>_inside collection
#   open room volumes         K.open_room_boxes in sheet world units        scene r209_room_boxes (JSON, length one, destruct v2)
#   hull and parts            role 'hull' (masses, plates); every other     unchanged: export7 joins role 'hull' as the hull
#                             role is a part (mount, turn, body, ...)       surface and everything else but interiors as parts
#   seams                     K.break_line rows: kind 'trans' at x, with    scene r209_t_lines (x), r209_t_paths (JSON: the plan
#                             its plan path of (x, y) across the beam;      path of each, or null), r209_l_lines (JSON: one
#                             kind 'long' along a path of (x, z), any       [z, x0, x1] per longitudinal seam, each inside one
#                             number, each in one compartment               compartment) and r209_l_line (the first, or [])
#   part kinds                each part's objects: part_kind and machine    unchanged: the stage 4 audit reads machine (R226)
#                             (the faction kit's MACHINES)
#   gun and launcher mounts   kit fit records (muzzles, barrel aim, bore,  scene r209_hp muzzles (slot = the Godot index of the
#                             mount normal, slot letter and weapon)         sheet's weapon and arc; a pair listed twice is dealt
#                                                                           in build order, slot_map) and r209_guns (aim, normal)
#   turrets                   pivot empties <id>_turret, turning meshes     unchanged hierarchy; the pivot's slot letter becomes
#                             as children (R219)                            the Godot slot index
#   engines                   K.engine: the bell exit centre and radius     scene r209_hp engines (aft, the open bell's centre)
#   core, breach, rcs,        K.point rows (bay with its launch dir)        scene r209_points (export7 uses them instead of
#   board, bay                                                              placing its own), r209_hp bays
#
# Nothing is invented: a sheet without a datum the recipe needs fails here, by name.
# usage (inside Blender, the sheet built and finished): contract.to_recipe(K, ship_json_dict) -> record dict
import json, math, os, sys
import bpy
from mathutils import Matrix, Vector

HERE = os.path.dirname(os.path.abspath(__file__))
RECIPE = os.path.normpath(os.path.join(HERE, '..', '..', 'recipe'))


class ContractError(ValueError):
    pass


def _bbox(objs):
    lo = Vector((1e9, 1e9, 1e9)); hi = Vector((-1e9, -1e9, -1e9))
    dg = bpy.context.evaluated_depsgraph_get()
    for o in objs:
        e = o.evaluated_get(dg); M = o.matrix_world
        for v in e.data.vertices:
            w = M @ v.co
            lo = Vector(map(min, lo, w)); hi = Vector(map(max, hi, w))
    return lo, hi


def slot_map(weapons, mounts):
    """the Godot slot of every sheet gun and launcher, mounts = [(id, arc letter, weapon)] in the sheet's build order.
    A weapon and arc that name one slot give it to every mount of that pair (a battery of several guns fires as one slot).
    A pair that Godot lists more than once (issue 618: Eclipse d_boss and d_harvester carry 'gauss T' twice) deals its
    mounts over those slots in build order, the first mounts to the first slot, so each slot gets its own guns; fewer mounts
    than slots is refused by name. A pair Godot does not list is refused by name."""
    out = {}; groups = {}
    for fid, letter, weapon in mounts:
        groups.setdefault((weapon, letter), []).append(fid)
    for (weapon, letter), fids in groups.items():
        hits = [i for i, (wk, arc) in enumerate(weapons) if wk == weapon and arc == letter]
        if not hits:
            raise ContractError(f'{fids[0]}: weapon {weapon!r} arc {letter!r} names 0 slots of the Godot list {weapons}')
        if len(fids) < len(hits):
            raise ContractError(f'{", ".join(fids)}: weapon {weapon!r} arc {letter!r} names {len(hits)} slots of the Godot list {weapons} '
                                f'but the sheet mounts only {len(fids)}')
        for k, fid in enumerate(fids):
            out[fid] = hits[k * len(hits) // len(fids)]
    return out


def _scale_scene(sc, s):
    """every mesh to length one about the design origin; turret pivots keep their rotation, their children their frame"""
    S = Matrix.Scale(s, 4)
    tops = [o for o in sc.objects if o.parent is None]
    for o in tops:
        if o.type == 'MESH':
            o.data.transform(S @ o.matrix_world); o.matrix_world = Matrix.Identity(4)
        else:
            mw = o.matrix_world.copy(); mw.translation = mw.translation * s; o.matrix_world = mw
            for c in o.children_recursive:
                if c.type == 'MESH':
                    c.data.transform(S)
                c.matrix_basis.translation = c.matrix_basis.translation * s
    for o in sc.objects:
        for md in o.modifiers:
            if md.type == 'SOLIDIFY':
                md.thickness *= s
                if md.name == 'shell': md.name = 'skin'
    bpy.context.view_layer.update()


def to_recipe(K, ship):
    sys.path.insert(0, RECIPE)
    import gamedata
    sc = bpy.context.scene
    game = ship.get('game_ship')
    if not game: raise ContractError('the ship json has no game_ship (the Godot id)')
    if K.game_ship and K.game_ship != game:
        raise ContractError(f'the built sheet is {K.game_ship}, but the recipe names {game}: rebuild the selected variant')
    if K.variant and ship.get('game_code') != game:
        raise ContractError(f'variant {game} needs game_code {game}, so it cannot replace the base hull folder')
    weapons = gamedata.weapons(game); hangar = int(gamedata.ship_attr(game, 'hangar', default=0) or 0)
    feats = {f['id']: f for f in K.features}
    slots = slot_map(weapons, [(fd['id'], fd['slot'], feats.get(fd['id'], {}).get('weapon')) for fd in K.fitdata if fd['kind'] in ('gun', 'launcher')])
    # the weapon-match check (issue 676, R241): every visible weapon is a Godot weapon, tied, aimed, turning and split as the
    # game fires it. Run on the sheet's own units, before the scene is scaled; a ship that fails it does not reach stage 4.
    if HERE not in sys.path: sys.path.insert(0, HERE)
    import weapon_match
    _wm, wm_probs = weapon_match.run(K, game)
    if wm_probs:
        raise ContractError(f'weapon match: {len(wm_probs)} problems (R241): ' + '; '.join(wm_probs[:6]) + (' ...' if len(wm_probs) > 6 else ''))
    outside = [o for o in K.coll.objects if o.type == 'MESH']
    lo, hi = _bbox(outside); L = hi.x - lo.x; s = 1.0 / L
    _scale_scene(sc, s)
    P = lambda v: [float(c) * s for c in v]  # noqa: E731  a sheet position in the recipe frame

    # insides and roles
    if ship.get('destruct_v2') and getattr(K, 'open_room_boxes', None):
        # Match _scale_scene's mesh transform, including Blender's float precision.
        S = Matrix.Scale(s, 4)
        sc['r209_room_boxes'] = json.dumps([
            dict(r, lo=list(S @ Vector(r['lo'])), hi=list(S @ Vector(r['hi'])))
            for r in K.open_room_boxes])
    for o in K.cin.objects:
        o['role'] = 'interior'; o.hide_render = False; o.hide_set(False)
    for o in sc.objects:
        if o.type != 'MESH': continue
        w = [o.matrix_world @ Vector(b) for b in o.bound_box]
        o['size'] = (Vector([max(v[i] for v in w) for i in range(3)]) - Vector([min(v[i] for v in w) for i in range(3)])).length
    if not any(o.get('role') == 'interior' for o in sc.objects): raise ContractError('the sheet has no INSIDE geometry')

    # seams
    breaks = [r for r in K.inside if r.get('kind') == 'break']
    trans = sorted((r for r in breaks if r.get('orient', 'trans') == 'trans'), key=lambda r: r['x'])
    t_lines = [r['x'] * s for r in trans]
    t_paths = [[[px * s, py * s] for px, py in r['path']] if r.get('path') else None for r in trans]
    # longitudinal seams (issue 618, R225 (c)): a ship may author several, each inside one transverse compartment, because the
    # game weakens the compartment its span sits in (fx_death.gd: every span seam, the compartment of its midpoint); one that
    # runs across a transverse seam would weaken two pieces at once, so it is refused by name
    longs = [r for r in breaks if r.get('orient') == 'long']
    l_lines = []
    for r in longs:
        pts = r.get('path') or []
        if len(pts) < 2: raise ContractError(f'longitudinal seam {r["name"]} has no path of (x, z) points')
        z, x0, x1 = sum(p[1] for p in pts) / len(pts), min(p[0] for p in pts), max(p[0] for p in pts)
        cut = [t['name'] for t in trans if x0 < t['x'] < x1]
        if cut: raise ContractError(f'longitudinal seam {r["name"]} ({x0} to {x1}) runs across the transverse seam {", ".join(cut)}: one compartment each')
        l_lines.append([z * s, x0 * s, x1 * s])
    l_lines.sort(key=lambda v: v[1])
    l_line = list(l_lines[0]) if l_lines else []   # the first, for the older readers of one seam (render.py, the bake); r209_l_lines is the home
    if not t_lines: raise ContractError('the sheet authors no transverse seam')
    sc['r209_t_lines'] = t_lines; sc['r209_l_line'] = l_line; sc['r209_l_lines'] = json.dumps(l_lines); sc['r209_t_paths'] = json.dumps(t_paths)

    # gun and launcher mounts (slots dealt above, before the weapon match), engines
    hp = dict(muzzles=[], engines=[], bays=[]); guns = []
    for fd in K.fitdata:
        fid = fd['id']; f = feats.get(fid, {})
        if fd['kind'] == 'gun':
            if 'aim' not in fd: raise ContractError(f'{fid}: the kit recorded no barrel aim')
            slot = slots[fid]
            part = 'casemate' if fd.get('mount') == 'casemate' else 'turret'
            for i, m in enumerate(fd['muzzles']):
                hp['muzzles'].append(dict(name=f'{fid}_{i}', socket=fid, tip=P(m), aim=list(fd['aim']), normal=list(fd['up']),
                                          radius=float(fd.get('bore', 0)) * s, slot=slot, part=part))
            guns.append([fid, list(fd['aim']), list(fd['up'])])
        elif fd['kind'] == 'launcher':
            slot = slots[fid]
            ap = fd['apertures']; aim = list(ap[0]['dir'])
            for i, e in enumerate(ap):
                hp['muzzles'].append(dict(name=f'{fid}_{i}', socket=fid, tip=P(e['pos']), aim=list(e['dir']), normal=[0.0, 0.0, 1.0],
                                          radius=float(e.get('r', 0)) * s, slot=slot, part='drum_rack'))
                if e.get('launch_along_bore'):
                    hp['muzzles'][-1]['launch_along_bore'] = True
            guns.append([fid, aim, [0.0, 0.0, 1.0]])
    for f in K.features:
        if f['kind'] == 'engine':
            engine = dict(name=f['id'], pos=P(f['exit']), dir=[-1.0, 0.0, 0.0], radius=float(f['radius']) * s)
            if 'aperture' in f:
                engine['aperture'] = [float(size) * s for size in f['aperture']]
            if 'shape' in f:
                engine['shape'] = str(f['shape'])
            for key in ('width', 'height', 'recess', 'inner_r'):
                if key in f:
                    engine[key] = float(f[key]) * s
            if 'aspect' in f:
                engine['aspect'] = float(f['aspect'])
            elif 'width' in engine and 'height' in engine and engine['height'] > 0.0:
                engine['aspect'] = engine['width'] / engine['height']
            hp['engines'].append(engine)
    # the sheet's own hard points: core, breach anchors, braking and boarding origins, bays
    thrusters = [f for f in K.features if f.get('kind') == 'thruster' and f.get('mouths')]
    pts = []
    for p in K.points:
        side = {'port': 'P', 'stbd': 'S', 'P': 'P', 'S': 'S'}.get(p.get('side') or '', '')
        if p['kind'] == 'bay':
            if not p.get('dir'): raise ContractError(f'bay {p["name"]} has no launch direction (K.point dir=)')
            hp['bays'].append(dict(name=p['name'], pos=P(p['pos']), dir=list(p['dir']), hangar=hangar))
        else:
            row = dict(kind=p['kind'], name=p['name'], pos=P(p['pos']), side=side, section=p.get('section') or '')
            if p['kind'] == 'rcs':
                mouths = p.get('mouths')
                mouth_dir = p.get('mouth_dir') or p.get('dir')
                mouth_dirs = p.get('mouth_dirs')
                bore_r = p.get('radius')
                if not mouths and thrusters:
                    pv = Vector(p['pos'])
                    same_side = [f for f in thrusters if not side or (f['pos'][1] >= 0.0 if side == 'P' else f['pos'][1] <= 0.0)]
                    best_t = min(same_side, key=lambda f: (Vector(f['pos']) - pv).length, default=None)
                    if best_t is not None and (Vector(best_t['pos']) - pv).length <= 0.6:
                        mouths = best_t.get('mouths')
                        mouth_dir = mouth_dir or best_t.get('mouth_dir')
                        mouth_dirs = mouth_dirs or best_t.get('mouth_dirs')
                        if bore_r is None:
                            bore_r = best_t.get('bore_radius')
                if mouths:
                    row['mouths'] = [P(m) for m in mouths]
                if mouth_dir:
                    dv = Vector(mouth_dir)
                    if dv.length > 1e-6:
                        row['mouth_dir'] = [float(c) for c in dv.normalized()]
                if mouth_dirs and mouths:
                    norm_dirs = []
                    for md in mouth_dirs:
                        dv = Vector(md)
                        if dv.length > 1e-6:
                            norm_dirs.append([float(c) for c in dv.normalized()])
                    if len(norm_dirs) == len(mouths):
                        row['mouth_dirs'] = norm_dirs
                if bore_r is not None and float(bore_r) > 0.0:
                    row['bore_radius'] = float(bore_r) * s
            pts.append(row)
    # a placed object (the relay beacon, a station: hardpoints.required_points) has no drive; every ship needs one
    placed = str(gamedata.ship_attr(game, 'cls', default='') or '') in ('beacon', 'station')
    if not hp['engines'] and not placed: raise ContractError('the sheet has no engine')
    sc['r209_hp'] = json.dumps(hp); sc['r209_guns'] = json.dumps(guns); sc['r209_points'] = json.dumps(pts)

    # turret pivots: the Godot slot index in place of the sheet's arc letter
    pivots = [o for o in sc.objects if o.type == 'EMPTY' and o.get('turret')]
    for pv in pivots:
        fid = pv.name[:-len('_turret')] if pv.name.endswith('_turret') else pv.name
        if fid not in slots: raise ContractError(f'turret {pv.name} has no gun record in the sheet')
        pv['slot'] = slots[fid]; pv['socket'] = fid

    sc['r209_length_world'] = float(K.length); sc['r209_sheet'] = K.code; sc['r209_scale'] = s
    sc['r209_game_ship'] = game
    return dict(sheet=K.code, game_ship=game, variant=K.variant, model_length=round(L, 5), scale=s, length_world=K.length, t_lines=[round(x, 5) for x in t_lines], l_line=l_line, l_lines=l_lines,
                muzzles=len(hp['muzzles']), guns=len(guns), engines=len(hp['engines']), bays=len(hp['bays']), points=len(pts),
                turrets=sorted(pv.name for pv in pivots), interior_objects=sum(o.get('role') == 'interior' for o in sc.objects),
                slots=[f'{i} {wk} {arc}' for i, (wk, arc) in enumerate(weapons)])
