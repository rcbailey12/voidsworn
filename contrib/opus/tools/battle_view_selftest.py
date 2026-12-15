"""Issue 3078: the one Blender battle view (tools/blender/build_sheets/battle_view.py) without Blender or a GPU.
1. Its camera shows a hull as long on screen as the game's own rule (camera_rig.gd fov and radius, hull_table.gd drawn length)
   for every class, within 3 percent (the real-render check, issue3078/battle_parity_render.py, measured 0 to 2 percent
   against the game's camera rig in Godot).
2. render.py's battle shot and paint_sheet.py's cam170 both build their camera, light and albedo lift from it, and no Blender script keeps
   the retired 55 degree orthographic studio battle shot.
3. Its light numbers are read from look.gd, so a look.gd edit reaches both previews."""
import ast
import os
import re
import sys
from pathlib import Path

ROOT = Path(os.environ.get('VS_ROOT', Path(__file__).resolve().parents[3]))
sys.path.insert(0, str(ROOT / 'tools/blender/build_sheets'))
import battle_view  # noqa: E402

fails = []


def check(ok, msg):
    print(('PASS ' if ok else 'FAIL ') + msg)
    if not ok:
        fails.append(msg)


# 1. on-screen length against the game's rule, across the size curve and a two-hex class
for length, cls in ((1.6, 'Fighter'), (6.5, 'Frigate'), (9.5, 'Destroyer'), (12.5, 'Cruiser'), (16.5, 'Carrier'),
                    (21.0, 'Battleship'), (28.0, 'Dreadnought')):
    n = battle_view.camera_numbers(length, cls)
    px, game = battle_view.hull_px(n), battle_view.game_px(length, cls)
    check(abs(px - game) / game <= .03, f'{cls} class length {length}: battle view {px:.1f} px, game rule {game:.1f} px')
g = battle_view.game_camera()
check((g['fov'], g['b'], g['r']) == (45.0, 0.98, 170.0), f'camera_rig.gd read as fov {g["fov"]}, b {g["b"]}, r {g["r"]}')
n = battle_view.camera_numbers(9.5, 'Destroyer')
check(tuple(n['res']) == (640, 360), 'the battle view is the middle 640 x 360 of a 1920 x 1080 screen')
f, r, u = battle_view.basis(n)
check(r[0] > .99 and u[2] > 0, 'bow (+x) to screen right, up on screen is up')

# 2. both callers use it; the old studio battle shot is gone
calls = {}
for rel in ('tools/blender/r209/render.py', 'tools/blender/build_sheets/paint_sheet.py'):
    tree = ast.parse((ROOT / rel).read_text(encoding='utf-8'))
    calls[rel] = {f'{c.func.value.id}.{c.func.attr}' for c in ast.walk(tree) if isinstance(c, ast.Call)
                  and isinstance(c.func, ast.Attribute) and isinstance(c.func.value, ast.Name)}
    for name in ('battle_view.add_camera', 'battle_view.add_light', 'battle_view.scene_ship', 'battle_view.faction_lift',
                 'battle_view.lift_albedo'):   # one camera, one light, one faction lift (Artoo on PR 3086)
        check(name in calls[rel], f'{rel} calls {name}')
old = re.compile(r'ortho\s*=\s*400\s*/\s*180')
for p in sorted((ROOT / 'tools/blender').rglob('*.py')):
    text = p.read_text(encoding='utf-8', errors='replace')
    if old.search(text):
        check(False, f'{p.relative_to(ROOT)} still renders the retired 55 degree orthographic battle shot')
check(not any('retired 55 degree' in m for m in fails), 'no Blender script renders the retired 55 degree orthographic battle shot')
stage5 = (ROOT / 'tools/recipe/5_paint_bake.bat').read_text(encoding='utf-8')
check('--views=concept,hero,side,top,below,battle' in stage5, 'stage 5 still asks render.py for the battle shot (now the game view)')

# 3. light numbers come from look.gd
L = battle_view.look_numbers(); look = (ROOT / 'godot/render/look.gd').read_text(encoding='utf-8')
v2 = look[look.index('const V2 := {'):]
for key, name in (('key', 'key'), ('key_spec', 'key_spec'), ('fill', 'fill'), ('ambient', 'ambient'), ('rim', 'rim_energy'),
                  ('rim_spec', 'rim_spec')):
    want = float(re.search(r'"%s": ([0-9.]+)' % name, v2)[1])
    check(L[key] == want, f'light {key} {L[key]} is look.gd V2 {name} {want}')
check(L['key_dir'] == tuple(float(x) for x in re.search(r'const V2_KEY_DIR := Vector3\(([^)]*)\)', look)[1].split(',')),
      'the key comes from look.gd V2_KEY_DIR')
check(set(L['read']) == {'voidsworn', 'hegemony', 'corsair', 'chorus', 'ithar', 'deathless', 'station'},
      'the V2 diffuse lift for all six factions and the neutral station row (issue 3986)')

print(('FAIL ' if fails else 'PASS ') + f'battle view: {len(fails)} failures')
sys.exit(1 if fails else 0)
