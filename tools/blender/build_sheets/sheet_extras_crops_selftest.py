"""Plain-Python proof for issue 3110: side_by_side() also saves full-size crops.

Run: python tools/blender/build_sheets/sheet_extras_crops_selftest.py
No Blender. A fake concept and a fake beauty_cam.png go into a temp folder; the
selftest loads sheet_extras, calls side_by_side() with one crop window, and checks
that the concept and build crops land at the crop box size with no resize.
"""
import ast
import json
import sys
import tempfile
from pathlib import Path

from PIL import Image

sys.dont_write_bytecode = True
HERE = Path(__file__).resolve().parent
REPO = HERE.parents[2]
sys.path.insert(0, str(REPO / 'tools'))
from picture_provenance import save_picture  # noqa: E402

CODE = 'selftest_ship'
CROP_NAME = 'bow gun'
CROP_BOX = (40, 40, 340, 290)
CROP_SIZE = (CROP_BOX[2] - CROP_BOX[0], CROP_BOX[3] - CROP_BOX[1])
SLUG = 'bow_gun'


def load_side_by_side():
    """Load sheet_extras without running its bottom-of-file sheet driver."""
    source_path = HERE / 'sheet_extras.py'
    tree = ast.parse(source_path.read_text(encoding='utf-8'), filename=str(source_path))
    # Drop the bare top-level calls at the bottom (fit_view(), ..., print(...)); keep
    # setup such as sys.path.insert(...) and os.makedirs(...), whose func is an attribute.
    tree.body = [node for node in tree.body
                 if not (isinstance(node, ast.Expr) and isinstance(node.value, ast.Call)
                         and isinstance(node.value.func, ast.Name))]
    namespace = {'__name__': 'sheet_extras_selftest_module', '__file__': str(source_path)}
    exec(compile(tree, str(source_path), 'exec'), namespace)
    return namespace['side_by_side']


def main():
    tmp = Path(tempfile.mkdtemp(prefix='sheet_extras_crops_'))
    render, repo, out = tmp / 'render', tmp / 'repo', tmp / 'out'
    for folder in (render, repo, out):
        folder.mkdir(parents=True, exist_ok=True)

    size = (400, 320)
    Image.new('RGB', size, (30, 90, 160)).save(repo / 'concept.png')
    Image.new('RGB', size, (90, 40, 40)).save(render / 'beauty_cam.png')
    # PICTURES.open() verifies its inputs, so the fake build render needs a real stamp.
    save_picture(Image.open(render / 'beauty_cam.png').convert('RGB'),
                 render / 'beauty_cam.png', 'sheet built')

    model = {'beauty': 'concept.png',
             'sheet': {'round': 'selftest'},
             'crops': [[CROP_NAME, list(CROP_BOX)]]}
    (render / (CODE + '_model.json')).write_text(json.dumps(model), encoding='utf-8')
    (render / (CODE + '_fit.json')).write_text('{}', encoding='utf-8')

    sys.argv = [str(HERE / 'sheet_extras.py'), CODE, str(render), str(repo), str(out)]
    side_by_side = load_side_by_side()
    side_by_side()

    errors = []
    for suffix in ('concept', 'build'):
        path = out / 'crops' / ('%s_%s.png' % (SLUG, suffix))
        if not path.exists():
            errors.append('missing ' + str(path))
            continue
        with Image.open(path) as image:
            if image.size != CROP_SIZE:
                errors.append('%s is %dx%d, expected %dx%d'
                              % (path.name, image.size[0], image.size[1], CROP_SIZE[0], CROP_SIZE[1]))
    if errors:
        print('FAIL sheet extras crops selftest: ' + '; '.join(errors))
        return 1
    print('PASS sheet extras crops selftest: %s_concept.png and %s_build.png both %dx%d, full size'
          % (SLUG, SLUG, CROP_SIZE[0], CROP_SIZE[1]))
    return 0


if __name__ == '__main__':
    sys.exit(main())
