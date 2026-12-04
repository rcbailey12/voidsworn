"""Exact stage 7 socket and turret frames before and after the weapon pass."""
import json
from pathlib import Path
import sys

from prism_hardpoints_selftest import check as check_prism, node_frames, read_glb


def check(folder):
    path, = folder.glob('*.glb')
    if path.stem == 'I15_11':
        check_prism(folder)
        return
    fixture = Path(__file__).with_name('weapon_hardpoints_2964.json')
    baseline = json.loads(fixture.read_text(encoding='utf-8'))
    want = baseline['node_frames'][path.stem]
    doc, _ = read_glb(str(path))
    got = node_frames(doc)
    changed = [n for n in sorted(want.keys() | got.keys()) if want.get(n) != got.get(n)]
    if changed:
        raise ValueError(f'{path.stem} moved fitted frames: {", ".join(changed)}')
    print(f'PASS {path.stem}: {sum(n.startswith("hp_") for n in want)} exact fitted points')


if __name__ == '__main__':
    if len(sys.argv) <= 1:
        sys.exit('usage: weapon_hardpoints_selftest.py EXPORT_DIR [EXPORT_DIR ...]')
    try:
        for name in sys.argv[1:]:
            check(Path(name))
    except (OSError, ValueError, KeyError) as exc:
        sys.exit(f'FAIL {exc}')
