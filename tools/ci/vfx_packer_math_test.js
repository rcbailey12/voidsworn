'use strict';
// Refs #4640. Exercise the production pyramid and the three atlas writers on CPU.
const assert = require('node:assert/strict');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const { findPython } = require('../../contrib/opus/tools/find_python');

function findPackerPython(blender) {
  const found = findPython(['PIL', 'numpy']);
  if (found) return found;
  const dirs = [];
  if (blender) dirs.push(path.dirname(blender));
  if (process.platform === 'win32' && process.env.USERPROFILE) {
    dirs.push(path.join(process.env.USERPROFILE, 'Downloads', 'voidsworn_test', 'blender', 'blender-4.5.14-windows-x64'));
  }
  for (const dir of new Set(dirs)) {
    const exe = path.join(dir, '4.5', 'python', 'bin', process.platform === 'win32' ? 'python.exe' : 'python3');
    if (spawnSync(exe, ['-B', '-c', 'import PIL, numpy'], { windowsHide: true }).status === 0) return exe;
  }
  throw new Error('VFX packer tests require Python 3 with Pillow and NumPy (set PYTHON to its executable)');
}

const checks = String.raw`
import contextlib, io, pathlib, sys, tempfile, unittest
from unittest.mock import patch
import numpy as np
from PIL import Image

sys.path.insert(0, sys.argv.pop())
import pack_cores, pack_death
from death_pick_a import pack_and_sheets

class PackerTests(unittest.TestCase):
    def test_translated_frames(self):
        # Periodic texture avoids a seam at the translation. A 4 px shift at 128
        # is 3 px at 96. Doubling the carry leaves ~0.9 px error after refinement.
        y, x = np.indices((128, 128))
        a = np.uint8(128 + 55 * (np.sin(x * np.pi / 16) + np.cos(y * np.pi / 16)))
        for packer in (pack_cores, pack_and_sheets):
            for dx, dy in ((4, -4), (-4, 4)):
                with self.subTest(packer=packer.__name__, shift=(dx, dy)):
                    b = np.roll(a, (dy, dx), axis=(0, 1))
                    pixels = packer.optical_flow(a, b)[24:-24, 24:-24] * 128
                    error = np.abs(pixels - (dx, dy)).mean(axis=(0, 1))
                    self.assertTrue((error < 0.1).all(), error)

    def test_resize(self):
        with tempfile.TemporaryDirectory() as tmp, contextlib.redirect_stdout(io.StringIO()):
            root = pathlib.Path(tmp)
            (root / 'bake.json').write_text('{"records":[{"kind":"core_eclipse"}]}')
            core = root / 'core_eclipse'
            core.mkdir()
            frame = Image.new('RGBA', (4, 4), (200, 200, 200, 0))
            for i in range(16):
                frame.save(core / f'lit_{i:02d}.png')

            # Fix the vector components so BA encodes (191, 0) in every cell.
            field = np.full((4, 4, 2), (0.0625, -0.125), dtype=np.float32)
            with patch.object(pack_cores, 'optical_flow', return_value=field), \
                    patch.object(sys, 'argv', ['pack_cores.py', tmp, tmp, '--size', '8']):
                pack_cores.main()

            # Route B with no seed folders loads the CLI without a production bake.
            with patch.object(sys, 'argv', ['pack_routes.py', tmp, tmp, '--route', 'b']):
                import pack_routes
            rgb = np.full((4, 4, 3), 0.75)
            cells = [(rgb, np.zeros((4, 4)), np.ones((4, 4)))] * 16
            with patch.object(pack_routes, 'flow', return_value=field):
                pack_routes.write_set('impact', cells, root, bands=[('route', 8)])

            data = Image.new('RGBA', (16, 16), (33, 77, 155, 0))
            color = data.copy()
            color.paste((255, 0, 0, 255), (0, 0, 8, 16))
            for size in (8, 16):
                folder = root / str(size)
                pack_death.write_atlases([color, data, data], folder, 'death', 'res://test', pixels=size)
                expected = color.resize((size, size), Image.Resampling.BILINEAR)
                with Image.open(folder / 'death_color.png') as out:
                    np.testing.assert_array_equal(out, expected)
                for ch in ('flow', 'thickness'):
                    self.check_pixels(folder / f'death_{ch}.png', size, (33, 77, 155, 0))

            for prefix, thickness in ((core / 'core_eclipse', (0, 200, 50, 0)),
                                      (root / 'route' / 'impact', (0, 191, 255, 0))):
                self.check_pixels(f'{prefix}_color.png', 8, (0, 0, 0, 0))
                self.check_pixels(f'{prefix}_flow.png', 8, (191, 0, 191, 0))
                self.check_pixels(f'{prefix}_thickness.png', 8, thickness)

    def check_pixels(self, path, size, rgba):
        with self.subTest(path=str(path)), Image.open(path) as out:
            self.assertEqual(out.size, (size, size))
            self.assertEqual(out.getextrema(), tuple((c, c) for c in rgba))

unittest.main()
`;

function runPackerMath(python, vfxDir) {
  const result = spawnSync(python, ['-B', '-', vfxDir], {
    input: checks, encoding: 'utf8', windowsHide: true, timeout: 30000,
  });
  if (result.error) throw result.error;
  assert.equal(result.status, 0, result.stdout + result.stderr);
}

if (require.main === module) {
  runPackerMath(findPackerPython(process.env.BLENDER), path.resolve(__dirname, '../blender/vfx'));
  console.log('PASS VFX packer motion and independent data channels');
}
module.exports = { findPackerPython, runPackerMath };
