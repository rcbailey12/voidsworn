"""R549 check for the yard's geometry-backed structural highlights."""
from collections import defaultdict
import math


def check_mesh(obj, painted):
    """A highlighted face must meet a face at a genuine fold, not a flat split."""
    if not painted:
        return 0
    faces = obj.data.polygons
    edges = defaultdict(list)
    for face in faces:
        if face.area > 1e-8:
            for edge in face.edge_keys:
                edges[edge].append(face.index)
    flat = math.cos(math.radians(5))
    unsupported = []
    for index in painted:
        face = faces[index]
        if face.area <= 1e-8 or not any(
            abs(face.normal.dot(faces[other].normal)) < flat
            for edge in face.edge_keys for other in edges[edge] if other != index
        ):
            unsupported.append(index)
    if unsupported:
        raise ValueError(f'{obj.name}: painted structural line without a mesh crease '
                         f'on {len(unsupported)} faces (first face {unsupported[0]})')
    return len(painted)


def check_trim(bake, scratch):
    """With no grain or pits, the shared trim must be flat in all channels."""
    from unittest.mock import patch

    import numpy as np
    from PIL import Image

    class FlatNoise:
        def integers(self, low, high, size, dtype):
            return np.full(size, 128, dtype=dtype)

    scratch.mkdir(parents=True, exist_ok=True)
    with patch.object(np.random, 'default_rng', return_value=FlatNoise()):
        images = bake(scratch, 256, 'flat')
    for role, image in images.items():
        with Image.open(image.filepath) as png:
            pixels = np.asarray(png)
            if not np.all(pixels == pixels[0, 0]):
                raise ValueError(f'{role} trim paints features without any mesh')
    print('PASS trim selftest: no structural lines in colour, ORM or normal')


def selftest(bake_trim, scratch):
    """Prove the check distinguishes a crease from a paint stripe on a flat plate."""
    import bpy

    for rise in (.1, 0):
        mesh = bpy.data.meshes.new('joint_test')
        mesh.from_pydata([(0,0,0), (1,0,0), (1,1,0), (0,1,0), (1.1,0,rise), (1.1,1,rise)],
                         [], [(0,1,2,3), (1,4,5,2)])
        mesh.update()
        obj = bpy.data.objects.new('joint_test', mesh)
        try:
            check_mesh(obj, [1])
        except ValueError as exc:
            if rise or 'without a mesh crease' not in str(exc):
                raise
        else:
            if not rise:
                raise AssertionError('coplanar painted stripe passed the joint check')
        finally:
            bpy.data.objects.remove(obj)
            bpy.data.meshes.remove(mesh)
    print('PASS joint selftest: accepts a real fold and rejects a stripe on flat steel')
    check_trim(bake_trim, scratch / 'trim_selftest')
