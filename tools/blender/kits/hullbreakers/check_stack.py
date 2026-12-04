"""Issue 2411: palette, trophy paint, tuning and craft resets must not drift.

Run inside Blender. Compare against the last main revision to change the stack.
The earlier issue 875 baseline predates the landed Wave 1 paint and contrast pass.
"""
from pathlib import Path
import subprocess
import types

path = Path(__file__).with_name('stack.py')
repo = path.resolve().parents[4]
relative = path.resolve().relative_to(repo).as_posix()
BASELINE = 'ba405ce23b8e7ef5943610062a370dec2fd00d17'


def load(name, source):
    module = types.ModuleType(name)
    module.__file__ = str(path)
    exec(compile(source, str(path), 'exec'), module.__dict__)
    return module


old = load('old_hullbreaker_stack', subprocess.check_output(['git', 'show', BASELINE + ':' + relative], cwd=repo))
new = load('new_hullbreaker_stack', path.read_bytes())
assert new.CONCEPT == old.CONCEPT
assert new.CRAFT_PLATES == old.CRAFT_PLATES
for length in (26, 14.6, 1.6, 6.5, 9.5, 16.5, 26, 14.6):
    old.configure_size(length); new.configure_size(length)
    for field in ('LAYERS', 'ZONES', 'BARE', 'ZONE_BY_KIND', 'TROPHY', 'CRAFT_ACTIVE'):
        assert getattr(old, field) == getattr(new, field), (field, length)
print('PASS stack: ship and craft settings, palette and trophy zones match the pre-diet stack', flush=True)
