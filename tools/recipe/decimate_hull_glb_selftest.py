"""blender -b --factory-startup --python-exit-code 1 -P decimate_hull_glb_selftest.py"""
from pathlib import Path
import sys
import tempfile

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
import decimate_hull_glb as hull


def fixture():
    # Two charts sharing a split seam. Their true outer boundary must stay put.
    x, uv, faces = [], [], []
    for side in (0, 1):
        for j in range(17):
            for i in range(9):
                k = len(x)
                x.append((i + 8 * side, j, 0))
                uv.append((i / 20 + 0.6 * side, j / 16))
                if i and j:
                    faces.extend([[k-10, k-9, k], [k-10, k, k-1]])
    geometry = bytearray()
    doc = {
        'asset': {'version': '2.0'}, 'accessors': [], 'bufferViews': [],
        'images': [{'uri': 'paint.png'}],
        'materials': [{'name': 'TEST_hull'}, {'name': 'TEST_inside_0'}],
        'nodes': [{'name': 'TEST', 'mesh': 0, 'children': [1],
                   'extras': {'voidsworn_destruct': {'interior_map_means': {'paint.png': [1, 2]}}}},
                  {'name': 'hp_test', 'translation': [1, 2, 3]}],
        'meshes': [{'name': 'TEST', 'primitives': []}],
        'scenes': [{'nodes': [0]}], 'scene': 0,
    }

    def add(values, kind, component=5126):
        arr = np.asarray(values, dtype=hull.DTYPES[component])
        idx = len(doc['accessors'])
        accessor = dict(bufferView=idx, type=kind, componentType=component, count=len(arr))
        if values is x:
            accessor.update(min=arr.min(0).tolist(), max=arr.max(0).tolist())
        if component == 5121:
            accessor['normalized'] = True
        doc['accessors'].append(accessor)
        doc['bufferViews'].append(dict(buffer=0, byteOffset=len(geometry), byteLength=arr.nbytes))
        geometry.extend(arr.tobytes())
        geometry.extend(b'\0' * (-len(geometry) % 4))
        return idx

    for i in [0, 1]:
        attrs = {'POSITION': add(x, 'VEC3'), 'NORMAL': add([(0, 0, 1)] * len(x), 'VEC3'),
                 'TEXCOORD_0': add(uv, 'VEC2'),
                 'COLOR_0': add([(k % 256, 0, 0, 255) for k in range(len(x))], 'VEC4', 5121)}
        doc['meshes'][0]['primitives'].append(dict(material=i, attributes=attrs,
                                                   indices=add(np.ravel(faces), 'SCALAR', 5123)))
    doc['buffers'] = [{'byteLength': len(geometry)}]
    return hull.pack(doc, memoryview(geometry), {})


def rejects(fn, contains):
    try:
        fn()
    except ValueError as exc:
        assert contains in str(exc), str(exc)
        return
    raise AssertionError('expected rejection: ' + contains)


def test(root):
    src = root / 'source' / 'TEST.glb'
    src.parent.mkdir()
    raw = fixture()
    src.write_bytes(raw)
    paint = src.with_name('paint.png')
    out = root / 'stage'
    rejects(lambda: hull.run(src, out, 340), 'missing')
    paint.write_bytes(b'paint bytes')
    rejects(lambda: hull.run(src, src.parent, 340), 'separate')
    rejects(lambda: hull.run(src, src.parent / 'child', 340), 'separate')
    rejects(lambda: hull.run(src, out, 0), 'positive')
    assert hull.simplify(raw, 'TEST', 512) == raw
    hull.run(src, out, 340)
    rejects(lambda: hull.run(src, out, 340), 'empty')
    assert src.read_bytes() == raw and paint.read_bytes() == (out / paint.name).read_bytes() == b'paint bytes'
    doc, data = hull.unpack(raw)
    output = (out / src.name).read_bytes()
    assert hull.simplify(raw, 'TEST', 340) == output
    new, buf = hull.unpack(output)
    assert new['nodes'] == doc['nodes'] and new['images'] == doc['images']
    p, inside = list(hull.primitives(doc))
    before, _ = hull.geometry(doc, data, p)
    after, faces = hull.geometry(new, buf, p)
    assert 0 < len(faces) <= 340
    assert (hull.area(after['TEXCOORD_0'], faces) > 0).all()
    assert len(hull.geometry(new, buf, inside)[1]) == 512
    # Every survivor retains all its original attributes, even at seam twins.
    def samples(attrs):
        return set(map(tuple, np.hstack(list(attrs.values()))))
    assert samples(after) <= samples(before)
    seam = after['POSITION'][:, 0] == 8
    y, counts = np.unique(after['POSITION'][seam, 1], return_counts=True)
    assert 2 <= len(y) < 17 and (counts == 2).all()
    rejects(lambda: hull.verify(doc, data, raw.replace(b'hp_test', b'hp_fail'), {}), 'metadata')
    rejects(lambda: hull.verify(doc, data, raw.replace(b'paint.png', b'other.png'), {}), 'metadata')
    rejects(lambda: hull.verify(doc, data, raw.replace(b'interior_map_means', b'interior_map_other'), {}),
            'metadata')
    # Even a clean pass-through must catch bad input in a non-target primitive.
    for slot, value, message in [(inside['indices'], 0, 'degenerate'),
                                 (inside['attributes']['NORMAL'], np.nan, 'nonfinite')]:
        bad = bytearray(data)
        arr = hull.read(doc, memoryview(bad), slot)
        arr[0:3] = value
        rejects(lambda: hull.simplify(hull.pack(doc, memoryview(bad), {}), 'TEST', 512), message)
    src.write_bytes(raw.replace(b'paint.png', b'../ab.png'))
    rejects(lambda: hull.run(src, root / 'unsafe', 340), 'sibling')
    assert not (root / 'unsafe').exists()
    doc['meshes'][0]['primitives'][1]['indices'] = p['indices']
    rejects(lambda: hull.simplify(hull.pack(doc, data, {}), 'TEST', 340), 'shared')


if __name__ == '__main__':
    with tempfile.TemporaryDirectory() as folder:
        test(Path(folder))
    print('decimate_hull_glb_selftest: PASS')
