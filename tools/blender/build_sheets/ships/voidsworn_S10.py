"""V16-HYBRID-OPUS-LEAD. Frozen clay geometry with the production kit and contract."""

from pathlib import Path
import hashlib
import json

try:
    import numpy as np
except ImportError:
    np = None

CODE = 'voidsworn_S10'
NAME = 'Vigil-class cruiser (Sunward Crusade)'
FACTION = 'Sunward Crusade (voidsworn)'
CLASS = 'Cruiser'
LENGTH = 14.5
SHELL = 0.16
BELT = 'S10_pressure_shell'
GAME = "data.js penitent (cls 'Cruiser'); length from godot/render/hull_table.gd CLS_LEN['Cruiser'] = 14.5"
BEAUTY = 'contrib/muse/design/class_family_sunward_2026_11/vigil_beauty.webp'
KIT = 'voidsworn'
CONCEPT_SHEET = 'contrib/muse/design/class_family_sunward_2026_11/vigil_sheet.webp'
# the true views on the Vigil sheet (x0, y0, x1, y1): the top view above (bow LEFT), the side view lower left (bow LEFT)
CONCEPT_VIEWS = dict(top=dict(box=(40, 180, 1900, 600), largest=True, flip=False), side=dict(box=(10, 750, 1330, 1090), largest=True, flip=False))
CROPS = [('bow (the lance point)', (0, 760, 700, 1300)), ('midships (the gun deck)', (500, 300, 1400, 860)), ('stern (spires and engines)', (1000, 0, 1920, 760))]
ST = [
    (6.3, 0.42, 0.28, -0.34, 0.0, -0.05, 0.3),
    (5.9, 0.6, 0.39, -0.5, 0.06, -0.1, 0.4),
    (5.2, 0.82, 0.5, -0.64, 0.12, -0.16, 0.48),
    (4.2, 1.08, 0.63, -0.82, 0.19, -0.23, 0.52),
    (3.2, 1.24, 0.7, -0.93, 0.24, -0.27, 0.56),
    (2.3, 1.31, 0.73, -0.98, 0.27, -0.29, 0.58),
    (0.8, 1.35, 0.74, -1.0, 0.28, -0.3, 0.6),
    (-0.8, 1.39, 0.74, -1.0, 0.28, -0.3, 0.6),
    (-2.0, 1.44, 0.75, -1.01, 0.29, -0.31, 0.6),
    (-2.9, 1.45, 0.75, -1.01, 0.29, -0.31, 0.6),
    (-4.0, 1.41, 0.74, -1.0, 0.28, -0.3, 0.6),
    (-5.0, 1.33, 0.71, -0.95, 0.27, -0.29, 0.6),
    (-5.8, 1.23, 0.66, -0.88, 0.25, -0.27, 0.58),
    (-6.45, 1.15, 0.61, -0.81, 0.23, -0.25, 0.58),
]
HULL = [(r[0], r[1], r[1], r[3], r[2], 0.0, 0.0) for r in ST]
SHEET = dict(version=1, round='V16-HYBRID-OPUS-LEAD', before='Vigil', during='Opus shell, Astra ram and battery')
INV_NOTES = {}
DATA = Path(__file__).resolve().parent / 'v16_hybrid'
# Literal relative paths let stale_bakes trace every payload shard and contract as 'model'.
HYBRID_FILES = (
    'v16_hybrid/V16_37.npz',
    'v16_hybrid/V16_37_contract.json',
    'v16_hybrid/common_hull.npz',
    'v16_hybrid/common_interior.npz',
    'v16_hybrid/common_mount.npz',
    'v16_hybrid/vs_penitent_g.npz',
    'v16_hybrid/vs_penitent_g_contract.json',
    'v16_hybrid/vs_penitent_l.npz',
    'v16_hybrid/vs_penitent_l_contract.json',
)


def payload(game):
    if np is None:
        raise ModuleNotFoundError("No module named 'numpy'")
    code = 'V16_37' if game == 'penitent' else game
    meta = json.loads((DATA / (code + '_contract.json')).read_text(encoding='utf-8'))
    chunks = []
    for shard in meta['chunks']:
        path = DATA / shard['file']
        if hashlib.sha256(path.read_bytes()).hexdigest() != shard['sha256']:
            raise ValueError('V16 payload hash mismatch for ' + path.name)
        with np.load(path, allow_pickle=False) as f:
            chunks.append(f['triangles'])
    raw = np.concatenate(chunks)
    if game != meta['r209_game_ship'] or hashlib.sha256(raw).hexdigest() != meta['sha256']:
        raise ValueError('V16 mesh and contract differ')
    if len(raw) != sum(p['count'] for p in meta['parts']):
        raise ValueError('V16 triangle ranges differ')
    return meta, raw


def variant(K):
    if K.variant != K.game_ship:
        raise ValueError('Expected a dedicated V16 variant')


VARIANTS = dict(vs_penitent_g=variant, vs_penitent_l=variant)


def records(K, c, length):
    def sheet(p):
        return [float(x) * length for x in p]
    for i, (x, path) in enumerate(zip(c['r209_t_lines'], c['r209_t_paths'])):
        K.inside.append(dict(kind='break', name='T%d' % i, orient='trans', x=x * length, path=list(map(sheet, path))))
    for i, (z, a, b) in enumerate(c['r209_l_lines']):
        K.inside.append(dict(kind='break', name='L%d' % i, orient='long', path=[sheet([a, z]), sheet([b, z])]))
    for p in c['r209_points']:
        q = dict(p, pos=sheet(p['pos']))
        if 'mouths' in p:
            q.update(mouths=list(map(sheet, p['mouths'])), radius=p['bore_radius'] * length)
        K.points.append(q)
    for e in c['r209_hp']['engines']:
        f = dict(id=e['name'], kind='engine', exit=sheet(e['pos']), shape=e['shape'])
        for key in ('radius', 'width', 'height', 'recess', 'inner_r'):
            f[key] = e[key] * length
        K.features.append(f)
    groups = {}
    for q in c['r209_hp']['muzzles']:
        groups.setdefault(q['socket'], []).append(q)
    for fid, rows in groups.items():
        r = rows[0]
        weapon, arc = c['weapons'][r['slot']]
        mount = 'spinal' if arc == 'F' else 'turret' if arc == 'T' else 'casemate'
        K.features.append(dict(id=fid, kind='gun', count=len(rows), weapon=weapon, slot=arc))
        K.built.append(dict(id=fid, kind='gun', type='lance' if arc == 'F' else 'gun'))
        K.fitdata.append(dict(id=fid, kind='gun', mount=mount, slot=arc, rest_yaw=0.,
                              aim=r['aim'], up=r['normal'], bore=r['radius'] * length,
                              muzzles=[sheet(row['tip']) for row in rows]))


def indexed(data, length, pivot=None):
    """The actual sheet-space float32 positions and loop order sent to the kit."""
    points = data[:, [0, 2, 1]] * [length, -length, length]
    if pivot is not None:
        points -= np.asarray(pivot, dtype=np.float32)
    verts, ids = np.unique(points.astype('f'), axis=0, return_inverse=True)
    return verts, ids.reshape(-1, 3).astype(np.int32)


def pressure_shell(triangles, length):
    """Replace just the central liner. The bow and stern retain their fitted relief."""
    # The 38 original stations between the two breaks carry ten upper facets.
    # The relieved belly is below -0.50. Only outside vertices follow the station grid.
    xyz = triangles[:, :, :3].astype(float) * length
    x, height = xyz[:, :, 0], xyz[:, :, 1]
    middle = ((x >= -5.75001) & (x <= 2.50001) & (height >= -.50)).all(axis=1)
    stations = sorted({row[0] for row in ST} | {i / 4 for i in range(-25, 26)})
    on_grid = np.min(np.abs(x[:, :, None] - stations), axis=2) < 1e-5
    outer = middle & on_grid.all(axis=1)
    if outer.sum() != 740 or middle.sum() != 1480:
        raise ValueError('Unexpected pressure hull station or liner layout')
    return triangles[~middle], triangles[outer]


def build_parts(meta, raw, length):
    start = 0
    for part in meta['parts']:
        triangles = raw[start:start + part['count']]
        start += part['count']
        if part['name'] == 'EX__' + CODE + '_hull':
            triangles, belt = pressure_shell(triangles, length)
            yield dict(name='EX__' + BELT, role='hull', count=len(belt)), belt
        yield dict(part, count=len(triangles)), triangles


INTERIOR_V2_SUFFIXES = (
    '_vigil_lamp',
    '_vigil_core',
    '_machinery',
    '_magazine',
    '_bridge',
    '_frame',
    '_deck',
    '_crew',
)
INTERIOR_LIGHTS = {
    'vigil_lamp': ((1.0, 0.5, 0.14), 0.82),
    'vigil_core': ((1.0, 0.5, 0.14), 4.0),
}


def _interior_dress(name):
    """Recover interior_kit dress_of room id and member kind from frozen V16-HYBRID part names."""
    if name.startswith('in_v2_'):
        dup = name.endswith('.001')
        body = (name[:-4] if dup else name)[len('in_v2_'):]
        for sfx in INTERIOR_V2_SUFFIXES:
            if body.endswith(sfx):
                return 'in_' + body[:-len(sfx)], sfx[1:], dup
    if name.startswith('in_rb_watch_'):
        return 'in_rb_watch', name[len('in_rb_watch_'):], False
    return None, None, False


def _part_kind(grp):
    """Authored kit part_kind for every non-hull exterior group (matches tools/blender/kits/voidsworn/parts.py)."""
    if grp in ('L1', 'L2'):
        return 'spinal'
    if grp.startswith('FLYER'):
        return 'strut'
    if grp.startswith('BOARD'):
        return 'hatch'
    if grp.startswith('HB'):
        return 'hatchbox'
    return {
        'E': 'engine',
        'P': 'gun',
        'S': 'gun',
        'T': 'gun',
        'Q': 'thruster',
        'R': 'radiator',
        'C': 'vent',
        'V': 'vent',
        'W': 'slit',
        'G': 'slit',
        'L': 'lamp',
        'H': 'hatch',
    }[grp[0]]


def build(K):
    import bpy
    import kit
    c, raw = payload(K.game_ship or 'penitent')
    length = 1 / c['r209_scale']
    K.hull_sections = HULL
    K.hull_rounded = False
    records(K, c, length)
    for k, v in kit.HP.MATS.items():
        kit.MATS.setdefault(k, v)
    for key in ('vigil_lamp', 'vigil_core'):
        kit.MATS.setdefault(key, ((.05, .044, .035), 0))
    pivot = None
    if K.variant:
        node = next(n for n in c['nodes'] if n['name'] == 'turret_0')
        x, y, z = node['translation']
        pivot = bpy.data.objects.new('T1_turret', None)
        K.coll.objects.link(pivot)
        pivot.location = (x * length, -z * length, y * length)
        for k, v in node['extras'].items():
            pivot[k] = v
        pivot['slot'] = 'T'
        pivot['turret'] = 1
    interior_names = {p['name'].removeprefix('IN__') for p in c['parts'] if p['role'] == 'interior'}
    for part, triangles in build_parts(c, raw, length):
        data = triangles.reshape(-1, 12)
        name = part['name'].removeprefix('EX__').removeprefix('IN__')
        interior = part['role'] == 'interior'
        turning = name.startswith('T1_turn_')
        grp = 'hull' if part['role'] == 'hull' else name.split('_')[0]
        zone = name.split('_')[-1].split('.')[0]
        if interior:
            if 'vigil_lamp' in name or 'lamps' in name or name.endswith('embar'):
                zone = 'vigil_lamp'
            elif 'vigil_core' in name:
                zone = 'vigil_core'
            elif 'in_deck_' in name or zone == 'deck':
                zone = 'deck'
            elif name.startswith('in_bh_') or zone in ('ribs', 'frame', 'cradles', 'bezels'):
                zone = 'frame'
            else:
                zone = 'machinery'
        if zone not in kit.MATS:
            zone = 'siron2' if interior or 'Scarfed' in name else 'siron'
        # Preserve split corner UVs and normals while welding actual shared positions.
        verts, faces = indexed(data, length, tuple(pivot.location) if turning else None)
        ob = K._obj(name, verts.tolist(), faces.tolist(), zone, inside=interior, smooth=True,
                    grp=grp, role='turn' if turning else part['role'], recalc_normals=False)
        me = ob.data
        actual = np.empty(len(me.loops), dtype=np.int32)
        me.loops.foreach_get('vertex_index', actual)
        if (len(me.vertices) != len(verts) or len(me.polygons) != len(faces)
                or not np.array_equal(actual, faces.ravel())):
            raise ValueError('Mesh validation changed ' + name)
        layer = me.uv_layers.new(name='UVMap')
        uv = data[:, 10:12].copy()
        uv[:, 1] = 1 - uv[:, 1]
        layer.data.foreach_set('uv', uv.ravel())
        if name == BELT:
            # Let Blender derive the reversed liner normals. No rim across the
            # open relief or either transverse joint. The outside stays fixed.
            me.set_sharp_from_angle(angle=np.deg2rad(50.0))
            skin = ob.modifiers.new('skin', 'SOLIDIFY')
            skin.thickness = SHELL
            skin.offset = -1.0
            skin.use_rim = False
        else:
            me.normals_split_custom_set((data[:, [3, 5, 4]] * [1, -1, 1]).tolist())
        if interior:
            ob['interior_kit'] = 3
            ob['wreck_skin_ratio'] = SHELL / LENGTH
            mat = me.materials[0]
            mat['interior_zone'] = zone
            mat['interior_role'] = {'deck': 'deck', 'frame': 'frame', 'machinery': 'machinery',
                                    'vigil_core': 'core', 'vigil_lamp': 'wall'}[zone]
            if zone in INTERIOR_LIGHTS:
                light_rgb, light_strength = INTERIOR_LIGHTS[zone]
                nt = getattr(mat, 'node_tree', None)
                bsdf = nt.nodes.get('Principled BSDF') if nt is not None else None
                if bsdf is not None:
                    bsdf.inputs['Emission Color'].default_value = (*light_rgb, 1.0)
                    bsdf.inputs['Emission Strength'].default_value = light_strength
            dress_of, v2_kind, is_dup = _interior_dress(name)
            if dress_of:
                ob['dress_of'] = dress_of
                if (v2_kind == 'frame' and not dress_of.startswith(('in_deck_', 'in_bh_', 'in_rb_'))
                        and (is_dup or (name + '.001') not in interior_names)):
                    ob['bay_member'] = 'portal'
        if turning:
            ob.parent = pivot
            ob['turret'] = 1
        if not interior and grp != 'hull':
            kind = _part_kind(grp)
            ob['part_kind'] = kind
            ob['machine'] = int(kind in getattr(kit.HP, 'MACHINES', ()))
        if name == CODE + '_hull':
            K.mass('Hull', ob, 'Forged blade', note='Fitted end liners and relieved belly')
    # This payload already includes the complete outside finish and open rooms.
    # Limit the finish callback to this kit instance to prevent double dressing.
    def finish():
        if K._pending:
            raise ValueError('Unexpected deferred plating on evaluated geometry')
        bpy.context.view_layer.update()
    K.finish = finish
