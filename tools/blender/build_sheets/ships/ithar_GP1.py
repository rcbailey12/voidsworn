"""GP1 Prism. I15-HYBRID-OPUS-LEAD, base i_song only.
The adjacent indexed mesh packet stores G coordinates, original blade order, Open
positions, paint zones, and socket frames. No donor paths or application state.
"""
import json
import math
import sys
from pathlib import Path

sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parents[4]
CODE = 'ithar_GP1'
SHORT = 'GP1 Prism'
NAME = 'Glasswright prism GP1'
PICK = 'Step 3'
FACTION = 'The Glasswrights (ithar)'
CLASS = 'Cruiser'
LENGTH = 14.5
GAME_SHIP = 'i_song'
GAME = 'data.js i_song (Cruiser); CLS_LEN Cruiser = 14.5, SHIP_K 1.6 = 23.2 on the board'
BEAUTY = 'contrib/muse/design/glasswright_family_2026_11/img/cruiser_prism_s3.webp'
SHEET = dict(version=2, round='Wave 4A', date='2026-12-30', stage='hybrid receiver')
CAMERA = dict(az=58.0, el=42.0, roll=-8.0, scale=33.0)
CLOSE = dict(daz=-12, del_=6, scale=0.45, target=(0.0, 0, 0.03))
COMPARE_NOTE = ['Paired pearl hulls joined by two vaulted bridges.', 'Two fixed irises and one turning optic.']
SIDE_NOTE = 'One optical drive and one lance per hull.'
INSIDE_NOTE = 'Ten occupied sections per hull, two decks and a braided light feed.'
D = 14.46275
YP = 1.72
SKIN = .04
XS, XB = -6.55, 6.15
R = 1.30
BRIDGES = (-2.7, 2.2)
BRIDGE_ENCLOSURES = dict(zip((f'{CODE}_bridge_aft', f'{CODE}_bridge_fwd'), BRIDGES))
O1_PIVOT = (2.2, 0., 1.36)
ZONES = ('gw_pearl', 'gw_silver', 'gw_mosaic', 'gw_light', 'gw_smoke',
         'gw_in_frame', 'gw_in_violet', 'gw_in_light')
LIGHT_ZONE = ZONES.index('gw_light')


def hk(name):
    import importlib.util
    key = 'ithar_' + name
    if key not in sys.modules:
        spec = importlib.util.spec_from_file_location(key, ROOT / 'tools/blender/kits/ithar' / (name + '.py'))
        mod = importlib.util.module_from_spec(spec)
        sys.modules[key] = mod
        spec.loader.exec_module(mod)
    return sys.modules[key]


def radius(x):
    t = min(1.0, max(0.0, (x - XS) / (XB - XS)))
    body = max(0.0, math.sin(math.pi * min(1.0, t * 0.78 + 0.11))) ** 0.45      # long, full, rounded at the stern
    nose = 1.0 - 0.80 * max(0.0, (t - 0.80) / 0.20) ** 1.6                        # drawn to the bow lens collar
    stern = 1.0 - 0.32 * max(0.0, (0.06 - t) / 0.06) ** 1.4
    return max(0.04, R * body * nose * stern)


def pod(side):
    def skin(x, a, inset=0.0):
        r = max(0.02, radius(x) - inset)
        return (x, side * YP + r * math.cos(a), 0.86 * r * math.sin(a))
    return skin


def bridge_centre(x, y):
    u = y / YP
    return x, 0.68 + 0.16 * max(0.0, 1.0 - u * u)


def bridge_skins(objects, scale=1.0):
    from room_skin_check import BridgeSkin
    return {name: BridgeSkin(objects[name], lambda y, x=x: bridge_centre(x, y), scale)
            for name, x in BRIDGE_ENCLOSURES.items()}


def sheet(v):
    import numpy as np
    return np.asarray(v)[..., [0, 2, 1]] * [1., -1., 1.]


MESH_PACKET = "ithar_GP1_mesh.npz"

# Exact native triangle boundaries at the pane returns, lance shoulders,
# aft trim, O1 foot and one flute remain visible at grazing angles. Diet's
# inset corner samples miss these 17 exposed faces. Keep their seven static
# objects in the occlusion tree, with the same final triangulation as export.
LOCKED_TRIANGLES = frozenset((
    'port_pane_hull', 'stbd_pane_hull', 'port_lance', 'stbd_lance',
    'bridge_a_trim', 'seat_o1', 'stbd_lance_flute_15',
))


def packet():
    import numpy as np
    path = Path(__file__).with_name(MESH_PACKET)
    with np.load(path, allow_pickle=False) as data:
        xyz, tri, zone = data['V'], data['F'], data['zone']
        opened = data['opened']
        nodes = {n['name']: n for n in json.loads(data['nodes'].item())}
        parts = {}
        a = b = 0
        for m in json.loads(data['meta'].item()):
            nv, nf = m['nv'], m['n']
            v = xyz[a:a + nv]
            f = tri[b:b + nf] - a
            assert 0 <= f.min() and f.max() < nv
            delta = None
            if m['kind'] == 'iris':
                delta = sheet(opened[:nv] - v).astype('f')
                opened = opened[nv:]
                assert nv == 210 and nf == 392
            parts[m['name']] = (sheet(v), f, zone[b:b + nf], m['kind'], delta)
            a += nv
            b += nf
        assert not len(opened) and a == len(xyz) and b == len(tri) == 184052
        return nodes, parts


def field(me, name, values, kind='FLOAT'):
    import numpy as np
    attr = me.attributes.new(name, kind, 'POINT')
    attr.data.foreach_set({'FLOAT': 'value', 'FLOAT_VECTOR': 'vector', 'FLOAT_COLOR': 'color'}[kind],
                          np.ascontiguousarray(values, dtype='f').ravel())


CANES = 11                    # drawn canes round each pod
CANE_TWIST = 0.17             # radians per unit along the pod (the spiral), opposite hands on the two pods
CANE_FILL = 0.55              # cane width share: coves open on about 0.40 of each pod (Neon 3037, Muse 3043: core share 0.28 to 0.36)
CREST, COVE = 0.05, 0.12      # canes stand this proud of the old skin; coves sink this far (Muse 3043 recess band 0.08 to 0.14)
LANCE_R = 1.13 * 0.25         # the drawn lance's barrel (run 12's rolled flute radius)
MOUTH_R = 0.205               # the mouth's pocket, the Iris's seat
RAKE = 1.2                    # the mouth is cut on a bevel that faces up to the battle camera (weapons.IRIS_RAKE was 2.2)
NET = 0.022                   # surface net spacing in sheet units
LIP_MARGIN = 0.006


def marble(P, a, seed, gap, depth):
    """the molten marbled core seen in a cove (Ryan Dec 7: colours must mix and play together, never big blocks; deep
    jewel tones as run 12): amber, violet, green and blue glass swirl through each other inside every cove, drawn out a
    little along the canes; each colour runs from a smoked deep tone tucked under the pearl lip to a hot heart in the middle
    of the cove, with a fine mottle like hammered glass. depth: 0 at a cane edge, 1 in the middle of the cove."""
    bb = hk('blown_body'); np = bb.np
    st = hk('stack')
    deep = np.array([st.TONES[n][0] for n in st.PALETTE]); hot = np.array([st.TONES[n][1] for n in st.PALETTE])
    w = np.asarray(st.WEIGHTS, dtype=float); w = w / w.sum()
    m = len(st.PALETTE)
    centres = np.cumsum(w) - 0.5 * w                                 # band centres round a cycle, sized by the weights
    Q = P * np.array([0.45, 1.0, 1.0])                               # drawn out along the canes
    warp = np.stack([bb.value_noise(Q, 0.55, seed + k * 7.3) - 0.5 for k in range(3)], axis=1)
    Q2 = Q + 0.55 * warp                                             # folded currents
    n = 0.78 * bb.value_noise(Q2, 0.6, seed + 31.0) + 0.22 * bb.value_noise(Q2, 0.22, seed + 53.0)
    u = np.mod((n - 0.5) * 1.5 + 0.5 + 0.21 * gap + 0.03 * P[:, 0], 1.0)
    # smooth cyclic blend between neighbouring colours (no hard band edges)
    j = np.searchsorted(centres, u) % m
    i0 = (j - 1) % m
    c0 = centres[i0]; c1 = centres[j]
    span = np.mod(c1 - c0, 1.0); t = np.clip(np.mod(u - c0, 1.0) / np.maximum(span, 1e-6), 0, 1)
    t = (t * t * (3 - 2 * t))[:, None]
    mottle = bb.value_noise(P, 0.045, seed + 77.0)
    heart = np.clip(depth, 0, 1) ** 0.6
    # Ryan Dec 8 03:12 UTC on r13b: "too bright ... giant color blocks". The glass is smoked: the deep tones sink a third of
    # the way to smoke, the hot heart is held low, and the colour itself darkens toward each pearl lip (smoked edges).
    smoke = np.array([0.020, 0.018, 0.026])
    deep = deep + (smoke - deep) * 0.35
    glow = 0.03 + 0.26 * heart * (0.55 + 0.45 * mottle)
    g = (glow ** 1.5)[:, None]
    col = lambda k: deep[k] + (hot[k] - deep[k]) * g
    rgb = (col(i0) * (1 - t) + col(j) * t) * (0.45 + 0.55 * np.sqrt(heart))[:, None]
    return rgb, glow


def paint(me, p, zones):
    import numpy as np
    # One continuous coordinate field across all ribs, reveals and shoulder joins.
    x, y, z = p.T
    angle = np.arctan2(z, abs(y) - YP)
    field(me, 'gw_along', (x - XS) / (XB - XS))
    field(me, 'gw_across', angle / math.pi)
    field(me, 'gw_blown', np.ones(len(p)))
    field(me, 'gw_smooth', np.ones(len(p)))
    if 2 in zones:
        u = np.sin(.94 * x + 1.6 * np.sin(angle) + .31 * np.cos(2.2 * z))
        depth = .55 + .43 * np.cos(2.7 * angle + .58 * x + u)
        rgb, glow = marble(p, angle, 1., .51 + .4 * u, depth)
        field(me, 'gw_tint', np.column_stack((rgb, np.ones(len(p)))), 'FLOAT_COLOR')
        field(me, 'gw_glow', glow)


def fairing_surface(v, f, zones):
    import numpy as np
    # Back wall and edge returns in the packet are the CPU proxy only.
    # Only the optical fairings need a generated skin. The room shells
    # and their fracture walls are already closed solids.
    assert len(v) == 1600 and len(f) == 3200
    assert np.all(zones[:1440] == 0) and np.all(zones[1440:] == 4)
    assert f[:1440].max() == 799
    return v[:800], f[:1440], zones[:1440]


def submesh(v, f, zones, mask):
    import numpy as np
    sub = f[mask]
    keep, inv = np.unique(sub, return_inverse=True)
    return v[keep], inv.reshape(-1, 3), zones[mask]


def skin_fairing(ob):
    skin = ob.modifiers.new(name='shell', type='SOLIDIFY')
    skin.thickness = SKIN
    skin.offset = -1.
    skin.use_rim = True
    skin.use_even_offset = False


def geometry(K, create, name, record, group='hull', object_name=None, parent=None):
    import numpy as np
    v, f, zones, role, delta = record
    if role != 'interior':
        light = zones == LIGHT_ZONE
        if light.any() and not light.all():
            assert delta is None
            base = object_name or CODE + '_' + name
            body = geometry(K, create, name, (*submesh(v, f, zones, ~light), role, None), group, base, parent)
            geometry(K, create, name, (*submesh(v, f, zones, light), role, None), group, base + '_light', parent)
            return body
    fairing = role == 'fairing'
    if fairing:
        v, f, zones = fairing_surface(v, f, zones)
        role = 'hull'
    inside = role == 'interior'
    xyz = v * D
    if role == 'turn':
        xyz -= O1_PIVOT
    if role == 'iris':
        xyz = v
        role = 'turn'  # Excluded by diet.moving and atlas_v2.break_faces. No turret parent.
    unique, slots = np.unique(zones, return_inverse=True)
    ob = create(object_name or CODE + '_' + name, xyz.tolist(), f.tolist(), ZONES[unique[0]],
                inside=inside, grp=group, role=role, smooth=True, recalc_normals=False)
    me = ob.data
    # Kit._obj runs Mesh.validate first. Even a same-size repair must not
    # silently reindex the point deltas, triangle corners or paint zones.
    if len(me.polygons) != len(f) or len(me.vertices) != len(v) or len(me.loops) != f.size:
        raise ValueError('GP1 topology changed on import ' + name)
    coords = np.empty(xyz.size, dtype=np.float32)
    corners = np.empty(f.size, dtype=np.int32)
    me.vertices.foreach_get('co', coords)
    me.loops.foreach_get('vertex_index', corners)
    if not np.array_equal(coords, xyz.astype('f').ravel()) or not np.array_equal(corners, f.ravel()):
        raise ValueError('GP1 point or face order changed on import ' + name)
    for k in unique[1:]:
        me.materials.append(hk('hull').mat_of(ZONES[k]))
    me.polygons.foreach_set('material_index', slots.astype('i').ravel())
    me.set_sharp_from_angle(angle=math.radians(32))
    if not inside:
        paint(me, v * D, unique)
    if delta is not None:
        field(me, 'gw_iris_open', delta, 'FLOAT_VECTOR')
    if fairing:
        skin_fairing(ob)
    if name in LOCKED_TRIANGLES:
        # A live Triangulate preserves the authored triples and keeps these
        # surfaces out of both diet deletion and the Atlas hidden-face mask.
        ob.modifiers.new(name='GP1 silhouette triangulation', type='TRIANGULATE')
    if group != 'hull':
        ob['machine'] = 1
        ob['part_kind'] = 'engine' if group.startswith('E') else 'gun'
    if parent is not None:
        ob.parent = parent
    return ob


def fit_receiver(K, parts, nodes):
    """Intercept only this kit instance's final two well requests from blown_mouth.
    At this point fit() removed the temporary lance groups and applied the contract
    scale. The stock blades are temporary. The returned object is the seated annulus.
    """
    import bpy
    create = K._obj
    pending = {'L1': 'port', 'L2': 'stbd'}

    def receiver(name, *args, **kwargs):
        if name not in ('L1_iris_well', 'L2_iris_well'):
            return create(name, *args, **kwargs)
        fid = name[:2]
        side = pending.pop(fid)
        sc = bpy.context.scene
        if abs(sc['r209_scale'] * D - 1.) > 1.e-6:
            raise ValueError('GP1 fit scale changed')
        stock = K.coll.objects[fid + '_iris_blades']
        if stock.get('gw_iris') != fid:
            raise ValueError('Unexpected shared fitter order')
        bpy.data.objects.remove(stock, do_unlink=True)
        blade = geometry(K, create, fid, parts[fid + '_iris'], fid, fid + '_iris_blades')
        blade['gw_iris'] = fid
        blade['gw_iris_exit'] = nodes['iris_' + fid]['extras']['gw_iris_exit']
        bearing = next((o for o in K.coll.objects if o.name.startswith(CODE + '_' + side + '_bearing_')), None)
        if bearing is None:
            raise ValueError('GP1 bearing object missing for ' + side)
        blade['contact_hosts'] = bearing.name
        sc['gw_fit_bounds'] = nodes['I15_11']['extras']['weapon_fit_bounds']
        if not pending:
            K._obj = create
        return bearing

    K._obj = receiver


def build(K):
    import bpy
    import numpy as np
    hl = hk('hull')
    hl.material_setup(CODE, LENGTH)
    nodes, parts = packet()
    K.gw_blown = True
    K.gw_mouths = {}
    for i, sign in enumerate((1, -1)):
        fid = 'L%d' % (i + 1)
        # The stock lance supplies the contract frame and the muzzle tie before fit().
        hl.lance(K, fid, (XB - .22, sign * YP, 0.), 1.55, .36)
        K.gw_mouths[fid] = (.50317889452 * D, sign * YP, 0., 1.3, 0., .222)
        e = 'E%d' % (i + 1)
        pos = (-6.8024, sign * YP, 0.)
        K.features.append(dict(id=e, kind='engine', what='concentric drive optic', count=1,
                               pos=pos, exit=pos, radius=.5332, shape='optic', width=1.0664,
                               height=1.0912, aspect=.977273, recess=.1922, inner_r=.279,
                               aim=(180, 0), src='picture', note='Recessed mirror', inv=['stern_drive']))
        K.fitdata.append(dict(id=e, kind='engine', cones=[dict(apex=pos, dir=(-1, 0, 0), r0=.5332,
                                                                half=10, length=2.9)]))
        K.built.append(dict(id=e, kind='engine', inv=['stern_drive'], shaped=True, detailed=True,
                            subs=['return lip', 'pupil', 'mirror', 'flutes']))
    optic = hl.own_part()
    optic.fit = dict(pivot=('p', (0, 0, 0)), reach=.299, radius=.322,
                     muzzles=[('p', (.299, 0, 0))], aim=('d', (1, 0, 0)))
    K.gun('O1', O1_PIVOT, 0, cal=.1035, blen=.299, slot='T', weapon='turret',
          part=optic, inv=['optics'], band=(0, 5, 10, 15, 20, 30))
    K.built[-1].update(detailed=True, subs=['fixed seat', 'rotating table', 'cut prism'])
    pivot = K.coll.objects['O1_turret']
    pivot['gw_skin_contact'] = [2.2, 0., 1.15]
    aliases = dict(bridge_f=CODE + '_bridge_fwd', bridge_a=CODE + '_bridge_aft',
                   turret_o1='O1_waist')
    for name, record in parts.items():
        if record[3] == 'iris':
            continue
        group = 'O1' if name in ('turret_o1', 'seat_o1') else 'hull'
        if '_drive_' in name:
            group = 'E1' if name.startswith('port') else 'E2'
        ob = geometry(K, K._obj, name, record, group, aliases.get(name),
                      pivot if name == 'turret_o1' else None)
        if name in ('port_pane_hull', 'stbd_pane_hull'):
            side = 'port' if name.startswith('port') else 'stbd'
            ob['closed_packet_skin'] = 1
            ob['closed_packet_caps'] = f'{CODE}_{side}_lance {CODE}_{side}_drive'
        if name in ('bridge_a', 'bridge_f', 'port_pane_hull', 'stbd_pane_hull'):
            K.mass(name, ob, 'vaulted bridge' if name.startswith('bridge') else 'ribbon hull')
    K.mark('flowing_hull', 'hull', ['bevel', 'step', 'overhang'])
    K.armour('annealed outer glass', SKIN, 'Pane backs and four closed section walls')
    for i, x in enumerate((-4.35, 4.05)):
        hl.ragged_break(K, 'B%d' % (i + 1), x, 6.64, 'Continuous path across both pods')
    for j, seam in enumerate(nodes['I15_11']['extras']['voidsworn_destruct']['seams'][2:]):
        a, b = np.array(seam['span']) * D
        h = seam['p'][1] * D
        K.break_line('D%d' % (j + 1), float((a + b) / 2), 'Short upper deck split',
                     path=[(float(a), h), (float(b), h)], kind='long')
    for name, node in nodes.items():
        if not name.startswith(('hp_breach_', 'hp_core', 'hp_rcs_', 'hp_board_')):
            continue
        p = sheet(node['translation']) * D
        ex = node['extras']
        kw = {}
        if ex['kind'] == 'rcs':
            # In this empty's local G frame X is +Z of the ship, -Z is the bow.
            local = lambda q: np.array([-q[2], -q[0], q[1]])
            kw.update(mouths=[p + D * local(v) for v in ex['mouths']],
                      mouth_dir=tuple(local(ex['mouth_dir'])), radius=D * ex['radius'])
        K.point(ex['kind'], name, p, side=ex.get('side', ''), section=ex.get('section', ''), **kw)
    K.colour('continuous prism and silver ribs', XB, XS, 'The GP1 stack applies the paired .85 glow.')
    K.change('Concentric stern optics and dual irises', 'Wave 4A Opus hull and Astra optical train')
    bpy.context.view_layer.update()
    fit_receiver(K, parts, nodes)


if __name__ == '__main__':
    hk('hull').main(sys.modules[__name__])