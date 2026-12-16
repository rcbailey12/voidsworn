"""Exercise the CLI on temporary GLBs only. No Blender or installed ships."""
import hashlib
import json
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import unittest

from dedup_inside_textures import REPORT, shared_name, write_shared


TOOL = Path(__file__).with_name('dedup_inside_textures.py')
BIN = struct.pack('<I4s', 8, b'BIN\0') + b'\x00\xfeABC\0\0\0'
SUFFIX = '_inside_bone_a4f2d152_normal.png'
SHARED = 'shared' + SUFFIX
PIXELS = b'\x89PNG\r\n\x1a\nsynthetic'


def info(data):
    return dict(bytes=len(data), sha256=hashlib.sha256(data).hexdigest())


def snapshot(root):
    return {p.relative_to(root): p.read_bytes() for p in root.rglob('*') if p.is_file()}


def fixture(root, nested=False, collision=False):
    ships = {}
    for code in ('A_1', 'B_23'):
        folder = root / code if nested else root
        folder.mkdir(exist_ok=True)
        old = code + SUFFIX
        base = code + '_parts_base.jpg'
        doc = dict(asset=dict(version='2.0'), extras=dict(uri=old),
                   images=[dict(uri=old, name=old), dict(uri=base), dict(uri=old)],
                   buffers=[dict(byteLength=5)])
        data = json.dumps(doc, separators=(',', ':')).encode()
        data += b' ' * (-len(data) % 4)
        header = struct.pack('<4sIII4s', b'glTF', 2, 20 + len(data) + len(BIN), len(data), b'JSON')
        files = {old: b'different' if collision and code == 'B_23' else PIXELS,
                 base: code.encode(), code + '.glb': header + data + BIN}
        for name, data in files.items():
            (folder / name).write_bytes(data)
        ships[code] = dict(files={name: info(data) for name, data in files.items()}, pc_path=code + '/')
    (root / 'manifest.json').write_text(json.dumps(dict(ships=ships)))


def cli(root, *args, error=None):
    result = subprocess.run([sys.executable, TOOL, root, *args], text=True, capture_output=True)
    if error:
        assert result.returncode and error in result.stderr, result
        return
    assert result.returncode == 0, result.stderr
    return json.loads(result.stdout)


class DedupTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name) / 'ships'
        self.root.mkdir()

    def check_output(self, folder):
        manifest = json.loads((folder / 'manifest.json').read_bytes())
        report = json.loads((folder / REPORT).read_bytes())
        self.assertEqual((folder / SHARED).read_bytes(), PIXELS)
        self.assertEqual(len(list(folder.glob('*_inside_*'))), 1)
        for code, row in manifest['ships'].items():
            name = code + '.glb'
            glb = (folder / name).read_bytes()
            magic, version, total, size, kind = struct.unpack('<4sIII4s', glb[:20])
            self.assertEqual((magic, version, total, size % 4, kind), (b'glTF', 2, len(glb), 0, b'JSON'))
            data = glb[20:20 + size]
            self.assertEqual(data, data.rstrip() + b' ' * (-len(data.rstrip()) % 4))
            self.assertEqual(glb[20 + size:], BIN)
            doc = json.loads(data)
            self.assertEqual(doc['images'], [dict(uri=SHARED, name=code + SUFFIX),
                                              dict(uri=code + '_parts_base.jpg'), dict(uri=SHARED)])
            self.assertEqual(doc['extras']['uri'], code + SUFFIX)
            self.assertEqual(report['images'][name], [
                dict(index=i, old=code + SUFFIX, new=SHARED) for i in (0, 2)])
            self.assertNotIn(code + SUFFIX, row['files'])
            self.assertEqual(row['files'][SHARED], info(PIXELS))
            self.assertEqual(row['files'][name], info(glb))
        before = snapshot(folder)
        self.assertEqual(cli(folder, '--verify', '--manifest')['duplicate_files_removed'], 0)
        self.assertEqual(snapshot(folder), before)

    def test_flat(self):
        fixture(self.root)
        before = snapshot(self.root)
        plan = cli(self.root)
        self.assertEqual(plan, cli(self.root, '--dry-run', '--manifest'))
        self.assertEqual(plan['unique_groups'], 1)
        self.assertEqual(plan['duplicate_files_removed'], 1)
        self.assertEqual(plan['bytes_saved'], len(PIXELS))
        cli(self.root, '--verify', error='still need relinking')
        self.assertEqual(snapshot(self.root), before)
        cli(self.root, '--apply', '--manifest')
        self.check_output(self.root)
        self.assertEqual(cli(self.root, '--apply')['glbs_to_relink'], 0)
        (self.root / SHARED).write_bytes(b'corrupt')
        cli(self.root, '--verify', error='differ from the relink report')

    def test_nested(self):
        fixture(self.root, nested=True)
        before = snapshot(self.root)
        stage = self.root.parent / 'flat'
        cli(self.root, '--apply', error='use --stage')
        cli(self.root, '--apply', '--stage', stage, '--manifest')
        self.check_output(stage)
        self.assertEqual(snapshot(self.root), before)

    def test_collision(self):
        fixture(self.root, collision=True)
        before = snapshot(self.root)
        for mode in ('--dry-run', '--apply', '--verify'):
            cli(self.root, mode, error='SHA-256 collision')
            self.assertEqual(snapshot(self.root), before)

    def test_stale_manifest(self):
        fixture(self.root)
        path = self.root / 'manifest.json'
        manifest = json.loads(path.read_bytes())
        files = manifest['ships']['A_1']['files']
        files[SHARED] = files.pop('A_1' + SUFFIX)
        path.write_text(json.dumps(manifest))
        before = snapshot(self.root)
        cli(self.root, '--apply', '--manifest', error='manifest interior names differ')
        self.assertEqual(snapshot(self.root), before)

    def test_traversal(self):
        fixture(self.root)
        path = self.root / 'A_1.glb'
        path.write_bytes(path.read_bytes().replace(b'A_1_inside_', b'../_inside_'))
        before = snapshot(self.root)
        cli(self.root, '--apply', error='local image filename')
        self.assertEqual(snapshot(self.root), before)

    def test_existing_destination(self):
        fixture(self.root)
        target = self.root / SHARED
        write_shared(target, PIXELS)
        write_shared(target, PIXELS)
        with self.assertRaisesRegex(ValueError, 'SHA-256 collision'):
            write_shared(target, b'different')
        self.assertEqual(target.read_bytes(), PIXELS)
        target.write_bytes(b'different')
        before = snapshot(self.root)
        cli(self.root, '--apply', error='SHA-256 collision')
        self.assertEqual(snapshot(self.root), before)

    def test_export_names(self):
        self.assertEqual(shared_name('B16_23' + SUFFIX), SHARED)
        self.assertEqual(shared_name('V1b_r_23_inside_fixture_abcdef01_base.jpg'),
                         'shared_inside_fixture_abcdef01_base.jpg')
        for name in ('A_parts_base.jpg', 'A_inside_trim_normal.png', '../A' + SUFFIX):
            self.assertEqual(shared_name(name), name)


if __name__ == '__main__':
    unittest.main()
