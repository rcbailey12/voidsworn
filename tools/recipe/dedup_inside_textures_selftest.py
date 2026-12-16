"""Exercise the CLI on temporary GLBs only. No Blender or installed ships."""
import hashlib
import json
import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

from dedup_inside_textures import REPORT, run, shared_name, write_shared


TOOL = Path(__file__).with_name('dedup_inside_textures.py')
BIN = struct.pack('<I4s', 8, b'BIN\0') + b'\x00\xfeABC\0\0\0'
SUFFIX = '_inside_bone_a4f2d152_normal.png'
SHARED = 'shared' + SUFFIX
SIBLING = '../shared_inside/' + SHARED
MEAN = [0.1, 0.25, 0.5]
PIXELS = b'\x89PNG\r\n\x1a\nsynthetic'


def info(data):
    return dict(bytes=len(data), sha256=hashlib.sha256(data).hexdigest())


def snapshot(root):
    return {p.relative_to(root): p.read_bytes() for p in root.rglob('*') if p.is_file()}


def fixture(root, nested=False, collision=False, override=None):
    ships = {}
    for code in ('A_1', 'B_23'):
        folder = root / code if nested else root
        folder.mkdir(exist_ok=True)
        old = code + SUFFIX
        base = code + '_parts_base.jpg'
        doc = dict(asset=dict(version='2.0'), extras=dict(uri=old),
                   nodes=[dict(extras=dict(voidsworn_destruct=dict(interior_map_means={old: MEAN})))],
                   images=[dict(uri=old, name=old), dict(uri=base), dict(uri=old)],
                   buffers=[dict(byteLength=5)])
        if override:
            doc['images'][0]['uri'] = override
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

    def check_output(self, folder, sibling=False):
        manifest = json.loads((folder / 'manifest.json').read_bytes())
        report = json.loads((folder / REPORT).read_bytes())
        shared = folder / 'shared_inside' if sibling else folder
        uri = SIBLING if sibling else SHARED
        self.assertEqual((shared / SHARED).read_bytes(), PIXELS)
        self.assertEqual(len(list(folder.rglob('*_inside_*'))), 1)
        for code, row in manifest['ships'].items():
            name = code + '.glb'
            ship = folder / code if sibling else folder
            glb = (ship / name).read_bytes()
            self.assertEqual((ship / (code + '_parts_base.jpg')).read_bytes(), code.encode())
            magic, version, total, size, kind = struct.unpack('<4sIII4s', glb[:20])
            self.assertEqual((magic, version, total, size % 4, kind), (b'glTF', 2, len(glb), 0, b'JSON'))
            data = glb[20:20 + size]
            self.assertEqual(data, data.rstrip() + b' ' * (-len(data.rstrip()) % 4))
            self.assertEqual(glb[20 + size:], BIN)
            doc = json.loads(data)
            self.assertEqual(doc['images'], [dict(uri=uri, name=code + SUFFIX),
                                              dict(uri=code + '_parts_base.jpg'), dict(uri=uri)])
            contract = doc['nodes'][0]['extras']['voidsworn_destruct']
            self.assertEqual(contract['interior_map_means'], {uri: MEAN})
            self.assertEqual(doc['extras']['uri'], code + SUFFIX)
            self.assertEqual(report['images'][name], [
                dict(index=i, old=code + SUFFIX, new=uri) for i in (0, 2)])
            self.assertNotIn(code + SUFFIX, row['files'])
            self.assertEqual(row['files'][uri], info(PIXELS))
            self.assertEqual(row['files'][name], info(glb))
        before = snapshot(folder)
        flags = ['--shared-dir'] if sibling else []
        self.assertEqual(cli(folder, '--verify', '--manifest', *flags)['duplicate_files_removed'], 0)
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

    def test_flat_stage_and_exterior_hash(self):
        fixture(self.root)
        before = snapshot(self.root)
        stage = self.root.parent / 'copy'
        cli(self.root, '--apply', '--stage', stage, '--manifest')
        self.check_output(stage)
        (stage / 'A_1_parts_base.jpg').write_bytes(b'bad')
        cli(stage, '--verify', '--manifest', error='manifest mismatch: A_1_parts_base.jpg')
        self.assertEqual(snapshot(self.root), before)

    def test_shared_dir(self):
        fixture(self.root, nested=True)
        before = snapshot(self.root)
        flags = ['--shared-dir', '--manifest']
        self.assertEqual(cli(self.root, *flags), cli(self.root, '--dry-run', *flags))
        self.assertFalse((self.root / 'shared_inside').exists())
        cli(self.root, '--apply', '--stage', self.root / 'copy', *flags, error='outside')
        stage = self.root.parent / 'nested'
        cli(self.root, '--apply', '--stage', stage, *flags)
        self.check_output(stage, sibling=True)
        self.assertEqual(snapshot(self.root), before)
        cli(self.root, '--apply', *flags)
        self.check_output(self.root, sibling=True)
        self.assertEqual(snapshot(self.root), snapshot(stage))
        self.assertEqual(cli(self.root, '--apply', *flags)['glbs_to_relink'], 0)
        cli(self.root, '--verify', error='local image filename')

    def test_shared_dir_rejects_other_paths(self):
        for uri in ('../../' + SHARED, '../other/' + SHARED, '../shared_inside/../' + SHARED,
                    '../shared_inside/A_1' + SUFFIX, '../shared_inside/base.png',
                    SIBLING.replace('/', '\\'), SIBLING + '?x', SIBLING + '/more'):
            with self.subTest(uri=uri):
                fixture(self.root, nested=True, override=uri)
                before = snapshot(self.root)
                cli(self.root, '--apply', '--shared-dir', error='local image filename')
                self.assertEqual(snapshot(self.root), before)

    def test_shared_dir_rejects_flat_tree(self):
        fixture(self.root)
        before = snapshot(self.root)
        cli(self.root, '--apply', '--shared-dir', error='one folder below')
        self.assertEqual(snapshot(self.root), before)

    def test_shared_dir_collision(self):
        fixture(self.root, nested=True)
        shared = self.root / 'shared_inside'
        shared.mkdir()
        (shared / SHARED).write_bytes(b'wrong')
        before = snapshot(self.root)
        stage = self.root.parent / 'copy'
        cli(self.root, '--apply', '--shared-dir', '--stage', stage, error='SHA-256 collision')
        self.assertFalse(stage.exists())
        self.assertEqual(snapshot(self.root), before)

    def test_atomic_writes(self):
        fixture(self.root)
        before = snapshot(self.root)
        target = self.root / SHARED

        def fail_replace(tmp, dest):
            self.assertEqual(dest, target)
            self.assertEqual(Path(tmp).parent, target.parent)
            self.assertEqual(Path(tmp).read_bytes(), PIXELS)
            self.assertFalse(target.exists())
            raise OSError('interrupted')

        with patch.object(os, 'replace', side_effect=fail_replace):
            with self.assertRaisesRegex(OSError, 'interrupted'):
                run(self.root, 'apply')
        self.assertEqual(snapshot(self.root), before)
        with patch('shutil.copyfileobj', side_effect=OSError('relink failed')):
            with self.assertRaisesRegex(OSError, 'relink failed'):
                run(self.root, 'apply')
        self.assertEqual(snapshot(self.root), {**before, Path(SHARED): PIXELS})
        replace = os.replace

        def check_report(tmp, dest):
            if dest.name == REPORT:
                self.assertFalse(dest.exists())
                self.assertEqual(json.loads(Path(tmp).read_bytes())['shared'], {SHARED: info(PIXELS)})
                run(self.root, 'verify', manifest=True)
            replace(tmp, dest)

        with patch.object(os, 'replace', side_effect=check_report):
            run(self.root, 'apply', manifest=True)
        self.check_output(self.root)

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
