"""CPU controls for contact_check.py. Run with Blender -b -P and --python-exit-code 1."""

import json
from pathlib import Path
import struct
import sys
from tempfile import gettempdir
from uuid import uuid4

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
import contact_check as check


def box(lo, hi):
    verts = [(x, y, z) for x in (lo[0], hi[0]) for y in (lo[1], hi[1]) for z in (lo[2], hi[2])]
    quads = [(0, 1, 3, 2), (4, 6, 7, 5), (0, 4, 5, 1), (2, 3, 7, 6), (0, 2, 6, 4), (1, 5, 7, 3)]
    return verts, [t for a, b, c, d in quads for t in ((a, b, c), (a, c, d))]


def fixture(path, objects, *, closed=False, liner=None):
    """One merged mesh, material/UV-style vertex splits, and a transformed movable child."""
    blob = bytearray()
    views, accessors, rows = [], [], []

    def put(a, dtype, kind, component):
        a = np.asarray(a, dtype=dtype)
        views.append(dict(buffer=0, byteOffset=len(blob), byteLength=a.nbytes))
        blob.extend(a.tobytes())
        accessors.append(dict(bufferView=len(views) - 1, count=len(a), type=kind, componentType=component))
        return len(accessors) - 1

    def primitive(items, material=None):
        verts, ids = [], []
        for tag, (v, f) in items:
            verts.extend(np.asarray(v)[np.asarray(f).reshape(-1)])
            ids.extend([tag] * (3 * len(f)))
        prim = dict(attributes=dict(POSITION=put(verts, '<f4', 'VEC3', 5126),
                                    _CONTACT_PART=put(ids, '<f4', 'SCALAR', 5126)),
                    indices=put(range(len(ids)), '<u4', 'SCALAR', 5125))
        if material is not None:
            prim['material'] = material
        return prim

    for i, (name, hosts, stations, _) in enumerate(objects):
        rows.append(dict(name=name, role='hull' if i == 0 else 'mount', group=name,
                         hosts=hosts, stations=stations))
    if closed:
        rows[0]['closed'] = True
    geo = [(i + 1, row[3]) for i, row in enumerate(objects)]
    prims0 = [primitive(geo[:-1], material=0 if liner is not None else None)]
    if liner is not None:
        prims0.append(primitive([(1, liner)], material=1))
    meshes = [dict(primitives=prims0), dict(primitives=[primitive(geo[-1:])])]
    nodes = [dict(name='hull', mesh=0, extras=dict(length_world=14.5), children=[1]),
             dict(name='moving', mesh=1, translation=[0, 0, .25])]
    doc = dict(asset=dict(version='2.0', extras=dict(contact_parts=dict(version=1, parts=rows))),
               buffers=[dict(byteLength=len(blob))], bufferViews=views, accessors=accessors,
               meshes=meshes, nodes=nodes, scenes=[dict(nodes=[0])], scene=0)
    if liner is not None:
        doc['materials'] = [dict(name='hull'), dict(name='hull_inside_skin')]
    data = json.dumps(doc).encode()
    data += b' ' * (-len(data) % 4)
    path.write_bytes(struct.pack('<4sII', b'glTF', 2, 28 + len(data) + len(blob))
                     + struct.pack('<I4s', len(data), b'JSON') + data
                     + struct.pack('<I4s', len(blob), b'BIN\0') + blob)


def test():
    hull = ('hull', [], 1, box((0, 0, 0), (1, .6, .30)))
    work = Path(gettempdir()) / f'contact-controls-{uuid4().hex}'
    work.mkdir()
    for case, z, want_gap, want_fringe in (
            ('sunk', .03, False, False),
            ('lifted', .07, True, False),
            ('coplanar', -.05, False, True)):
        path = work / (case + '.glb')
        # Local height plus the child transform. Coplanar covers the hull's
        # top, while its root still intersects the hull through its sides.
        fixture(path, [hull, ('rib', ['hull'], 4, box((.1, .1, z), (.9, .5, z + .10)))])
        parts, length = check.read_parts(path)
        assert len(parts) == 2 and length == 17.3
        _, rows = check.audit(parts)
        assert any(r['missing_stations'] for r in rows) == want_gap, (case, rows)
        assert any(r['fringe_area'] > check.GAP ** 2 for r in rows) == want_fringe, (case, rows)
        if want_gap:
            assert rows[-1]['gap'] > .3
        assert bool(any(r['failed'] for r in rows)) == (want_gap or want_fringe)
        print(f'PASS {case} GLB control')

    vertices, tris = hull[3]
    for case, faces, edges in (('sealed', tris, 0), ('open', tris[2:], 4),
                               ('flipped', [tris[0][::-1], *tris[1:]], 3),
                               ('inside-out', [f[::-1] for f in tris], 0)):
        path = work / (case + '.glb')
        fixture(path, [('hull', [], 1, (vertices, faces)),
                       ('seat', [], 1, box((.1, .1, .03), (.4, .3, .14)))], closed=True)
        parts, _ = check.read_parts(path)
        _, rows = check.audit(parts)
        skin, = [r for r in rows if r.get('kind') == 'closed_skin']
        assert skin['bad_edges'] == edges and skin['inside_out'] == (case == 'inside-out'), rows
        assert skin['failed'] == bool(edges or case == 'inside-out'), rows
        print(f'PASS {case} GLB edge control')

    lv, lf = box((.0005, .0005, .0005), (.9995, .5995, .2995))
    clipped_liner = (lv, [f[::-1] for f in lf[2:]])
    path = work / 'clipped-liner.glb'
    fixture(path, [('hull', [], 1, (vertices, tris)),
                   ('seat', [], 1, box((.1, .1, .03), (.4, .3, .14)))], closed=True, liner=clipped_liner)
    parts, _ = check.read_parts(path)
    _, rows = check.audit(parts)
    skins = [r for r in rows if r.get('kind') == 'closed_skin']
    assert len(skins) == 1 and not skins[0]['failed'] and not any(r['failed'] for r in rows), rows
    path = work / 'open-with-liner.glb'
    fixture(path, [('hull', [], 1, (vertices, tris[2:])),
                   ('seat', [], 1, box((.1, .1, .03), (.4, .3, .14)))], closed=True, liner=(lv, [f[::-1] for f in lf]))
    parts, _ = check.read_parts(path)
    _, rows = check.audit(parts)
    skins = [r for r in rows if r.get('kind') == 'closed_skin']
    assert len(skins) == 1 and skins[0]['bad_edges'] == 4 and skins[0]['failed'], rows

    # Larger inside liner (one connected double-walled inner skin whose single-island area
    # strictly exceeds the exterior hull) must stay contact-only: exterior hull remains primary,
    # named host joins stay unambiguous, and the exterior inside-out guard still catches an inverted hull.
    lv2, lf2 = box((.001, .001, .001), (.999, .599, .299))
    n1 = len(lv)
    big_liner_v = list(lv) + list(lv2)
    big_liner_f = ([f[::-1] for f in lf[2:]]
                   + [tuple(i + n1 for i in f[::-1]) for f in lf2[2:]]
                   + [(0, 1, n1 + 1), (0, n1 + 1, n1)])
    path = work / 'larger-liner-named.glb'
    fixture(path, [('hull', [], 1, (vertices, tris)),
                   ('rib', ['hull'], 4, box((.1, .1, .03), (.9, .5, .13)))], closed=True, liner=(big_liner_v, big_liner_f))
    parts, _ = check.read_parts(path)
    hull_parts = [p for p in parts if not p.meta.get('liner') and p.meta['role'] == 'hull']
    liner_parts = [p for p in parts if p.meta.get('liner')]
    assert len(hull_parts) == 1 and len(liner_parts) == 1, (len(hull_parts), len(liner_parts))
    assert liner_parts[0].area.sum() > hull_parts[0].area.sum(), (liner_parts[0].area.sum(), hull_parts[0].area.sum())
    _, rows = check.audit(parts)
    skins = [r for r in rows if r.get('kind') == 'closed_skin']
    assert len(skins) == 1 and not skins[0]['failed'] and not any(r['failed'] for r in rows), rows
    assert any(r['part'] == 'rib' and r['host'] == 'hull' and not r['failed'] for r in rows), rows
    path = work / 'larger-liner-inside-out.glb'
    fixture(path, [('hull', [], 1, (vertices, [f[::-1] for f in tris])),
                   ('rib', ['hull'], 4, box((.1, .1, .03), (.9, .5, .13)))], closed=True, liner=(big_liner_v, big_liner_f))
    parts, _ = check.read_parts(path)
    _, rows = check.audit(parts)
    skins = [r for r in rows if r.get('kind') == 'closed_skin']
    assert len(skins) == 1 and skins[0]['inside_out'] and skins[0]['failed'], rows

    # Closed exterior shell whose closing rim uses the *_inside_skin material (export7.py
    # material_offset_rim when open_cut is unset): rim faces share vertices with the exterior
    # shell so they stay welded in the closed-skin topology audit (0 open edges), while any
    # separate detached *_inside_skin liner island still stays contact-only.
    path = work / 'closed-liner-rim.glb'
    fixture(path, [('hull', [], 1, (vertices, tris[2:])),
                   ('seat', [], 1, box((.1, .1, .03), (.4, .3, .14)))], closed=True, liner=(vertices, tris[:2]))
    parts, _ = check.read_parts(path)
    assert not any(p.meta.get('liner') for p in parts), parts
    _, rows = check.audit(parts)
    skins = [r for r in rows if r.get('kind') == 'closed_skin']
    assert len(skins) == 1 and skins[0]['bad_edges'] == 0 and not skins[0]['failed'] and not any(r['failed'] for r in rows), rows

    n_ext = len(vertices)
    rim_and_liner_v = list(vertices) + list(lv)
    rim_and_liner_f = list(tris[:2]) + [tuple(i + n_ext for i in f[::-1]) for f in lf[2:]]
    path = work / 'closed-liner-rim-and-clipped-liner.glb'
    fixture(path, [('hull', [], 1, (vertices, tris[2:])),
                   ('seat', [], 1, box((.1, .1, .03), (.4, .3, .14)))], closed=True, liner=(rim_and_liner_v, rim_and_liner_f))
    parts, _ = check.read_parts(path)
    assert len([p for p in parts if not p.meta.get('liner') and p.meta['role'] == 'hull']) == 1, parts
    assert len([p for p in parts if p.meta.get('liner')]) == 1, parts
    _, rows = check.audit(parts)
    skins = [r for r in rows if r.get('kind') == 'closed_skin']
    assert len(skins) == 1 and skins[0]['bad_edges'] == 0 and not skins[0]['failed'] and not any(r['failed'] for r in rows), rows

    path = work / 'closed-liner-rim-flipped.glb'
    fixture(path, [('hull', [], 1, (vertices, tris[2:])),
                   ('seat', [], 1, box((.1, .1, .03), (.4, .3, .14)))], closed=True, liner=(vertices, [f[::-1] for f in tris[:2]]))
    parts, _ = check.read_parts(path)
    _, rows = check.audit(parts)
    skins = [r for r in rows if r.get('kind') == 'closed_skin']
    assert len(skins) == 1 and skins[0]['bad_edges'] == 4 and skins[0]['failed'], rows

    # A triangle that collapses to zero area on weld must be filtered before component grouping
    # so it cannot bridge a detached clipped liner back into the exterior closed-skin audit.
    v_ext = vertices[0]
    v_near = (v_ext[0] + 1e-7, v_ext[1], v_ext[2])
    collapsed_liner_v = list(lv) + [v_ext, v_near]
    collapsed_liner_f = [f[::-1] for f in lf[2:]] + [(0, len(lv), len(lv) + 1)]
    path = work / 'clipped-liner-collapsed-tri.glb'
    fixture(path, [('hull', [], 1, (vertices, tris)),
                   ('seat', [], 1, box((.1, .1, .03), (.4, .3, .14)))],
            closed=True, liner=(collapsed_liner_v, collapsed_liner_f))
    parts, _ = check.read_parts(path)
    assert len([p for p in parts if not p.meta.get('liner') and p.meta['role'] == 'hull']) == 1, parts
    assert len([p for p in parts if p.meta.get('liner')]) == 1, parts
    _, rows = check.audit(parts)
    skins = [r for r in rows if r.get('kind') == 'closed_skin']
    assert len(skins) == 1 and skins[0]['bad_edges'] == 0 and not skins[0]['failed'] and not any(r['failed'] for r in rows), rows

    # Same guard for a collinear zero-area welded bridge triangle (3 distinct welded vertices)
    # and a collapsed exterior triangle touching a liner vertex.
    v_mid = tuple(0.5 * (a + b) for a, b in zip(lv[0], v_ext))
    collinear_liner_v = list(lv) + [v_ext, v_mid]
    collinear_liner_f = [f[::-1] for f in lf[2:]] + [(0, len(lv), len(lv) + 1)]
    ext_v = list(vertices) + [lv[1], (lv[1][0] + 1e-7, lv[1][1], lv[1][2]), lv[2]]
    ext_f = list(tris) + [(len(vertices), len(vertices) + 1, len(vertices) + 2)]
    path = work / 'clipped-liner-collinear-tri.glb'
    fixture(path, [('hull', [], 1, (ext_v, ext_f)),
                   ('seat', [], 1, box((.1, .1, .03), (.4, .3, .14)))],
            closed=True, liner=(collinear_liner_v, collinear_liner_f))
    parts, _ = check.read_parts(path)
    assert len([p for p in parts if not p.meta.get('liner') and p.meta['role'] == 'hull']) == 1, parts
    assert len([p for p in parts if p.meta.get('liner')]) == 1, parts
    _, rows = check.audit(parts)
    skins = [r for r in rows if r.get('kind') == 'closed_skin']
    assert len(skins) == 1 and skins[0]['bad_edges'] == 0 and not skins[0]['failed'] and not any(r['failed'] for r in rows), rows
    print('PASS clipped inside-skin liner, larger-liner, closed liner-rim, and collapsed-triangle controls')

    def part(name, hosts, lo, hi, role='mount'):
        v, f = box(lo, hi)
        return check.Part(name, dict(name=name, role=role, group=name, hosts=hosts, stations=1),
                          np.array(v, float), np.array(f))

    fuselage = part('hull', [], (0, 0, 0), (3, 2, 1), 'hull')
    rim = np.array([(0., 0., 1.), (3., 0., 1.), (3., 2., 1.), (0., 2., 1.)])
    fan = np.array([(i, (i + 1) % 4, 4) for i in range(4)])
    for x in (1.1, 1.5, 1.9):
        xyz = np.vstack([rim, (x, 1., 1.7)])
        posed = check.Part('sac', {}, xyz, fan)
        assert check.fixed_rim(posed, fuselage) == (0., 0, 0)
    xyz[0, 2] += .08
    moved_rim = check.Part('sac', {}, xyz, fan)
    assert check.fixed_rim(moved_rim, fuselage)[0] > check.WELD
    print('PASS fixed-rim pose and torn-rim controls')

    old = work / 'lifted.glb'
    parts, _, scale = check.read_parts_fit(old)
    _, rows = check.audit(parts)
    check.unchanged_joins(rows, parts, scale, old)
    assert any(r.get('unchanged_stock') for r in rows)
    moved = work / 'lifted-further.glb'
    fixture(moved, [hull, ('rib', ['hull'], 4, box((.1, .1, .09), (.9, .5, .19)))])
    parts, _, scale = check.read_parts_fit(moved)
    _, rows = check.audit(parts)
    check.unchanged_joins(rows, parts, scale, old)
    assert any(r['failed'] and not r.get('unchanged_stock') for r in rows)
    print('PASS stock join comparison rejects a new gap on the same part')

    left = part('left', [], (0, 0, .8), (1, 1, 2))
    right = part('right', [], (2, 0, .8), (3, 1, 2))
    bridge = part('bridge', ['left', 'right'], (.5, .25, 1.5), (1.9, .75, 1.8))
    _, rows = check.audit([fuselage, left, right, bridge])
    assert any(r['part'] == 'bridge' and r['host'] == 'right' and r['failed'] for r in rows), rows
    assert not any(r['part'] == 'bridge' and r['host'] == 'left' and r['failed'] for r in rows), rows
    float1 = part('float1', [], (0, 0, 3), (1, 1, 4))
    float2 = part('float2', [], (.5, .5, 3.5), (1.5, 1.5, 4.5))
    _, rows = check.audit([fuselage, float1, float2])
    assert all(r['failed'] for r in rows), rows
    print('PASS one-ended bridge and floating cluster controls')


if __name__ == '__main__':
    test()
