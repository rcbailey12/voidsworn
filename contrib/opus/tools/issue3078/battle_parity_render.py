# Issue 3078: the real-render half of the battle view parity check (needs the bpy module; the plain half is
# contrib/opus/tools/battle_view_selftest.py). For each test ship it builds a plain bar hull one unit long with the build
# contract's scene properties, renders tools/blender/r209/render.py's battle shot and paint_sheet.py's cam170 from it, and
# measures the hull's length on screen in both against the game's own rule (battle_view.game_px) and, where Godot and
# xvfb-run are installed, against the game's real camera rig rendering a bar of the drawn length (godot_bar.gd).
# usage: V/bin/python contrib/opus/tools/issue3078/battle_parity_render.py OUT_DIR [samples=8]
import json, os, shutil, subprocess, sys
from pathlib import Path
import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parents[4]
sys.path.insert(0, str(ROOT / 'tools/blender/build_sheets'))
import battle_view

OUT = Path(sys.argv[1]); OUT.mkdir(parents=True, exist_ok=True)
SAMPLES = next((x.split('=', 1)[1] for x in sys.argv[2:] if x.startswith('samples=')), '8')
PY = sys.executable
# (game ship id, class length): a frigate, a destroyer and a two-hex dreadnought
SHIPS = [('warden', 6.5), ('harrow', 9.5), ('ascendant', 28.0), ('d_jackal', 9.5), ('i_blade', 9.5)]
# the last two: faction lifts far from paint_sheet's default sheet lift of 1.25 (Eclipse 1.78, Glasswrights 0.52, no rim)
HALF_W, HALF_H = .02, .02      # a thin bar, so its length on screen is the bow to stern line


def make_blend(path, game, length):
    code = f'''
import bpy
bpy.ops.wm.read_factory_settings(use_empty=True)
sc = bpy.context.scene
bpy.ops.mesh.primitive_cube_add(size=1); o = bpy.context.object; o.scale = (1, {2 * HALF_W}, {2 * HALF_H})
bpy.ops.object.transform_apply(scale=True)
m = bpy.data.materials.new('hull'); m.use_nodes = True; nt = m.node_tree; bs = nt.nodes['Principled BSDF']
rgb = nt.nodes.new('ShaderNodeRGB'); rgb.outputs[0].default_value = (.35, .33, .30, 1); nt.links.new(rgb.outputs[0], bs.inputs['Base Color'])
bs.inputs['Metallic'].default_value = .6; bs.inputs['Roughness'].default_value = .45; m['p3_textured'] = 1
o.data.materials.append(m)
sc['r209_length_world'] = {length}; sc['r209_game_ship'] = '{game}'; sc['r209_scale'] = 1.0
bpy.ops.wm.save_as_mainfile(filepath=r'{path}')
'''
    subprocess.run([PY, '-c', code], check=True, capture_output=True)


def run_render(blend, out, cell):
    code = f'''
import bpy, runpy, sys
bpy.ops.wm.open_mainfile(filepath=r'{blend}')
sys.argv = ['render.py', '--', r'{out}', '{cell}', '--preview', '--views=battle']
try:
    runpy.run_path(r'{ROOT / "tools/blender/r209/render.py"}', run_name='__main__')
except SystemExit as e:
    if e.code not in (0, None): raise
'''
    r = subprocess.run([PY, '-c', code], capture_output=True, text=True)
    if r.returncode: sys.exit(r.stdout[-3000:] + r.stderr[-3000:])
    return Path(out) / f'{cell}_battle.png', r.stdout


def run_paint_sheet(blend, out):
    # any saved sheet camera and concept picture: only the cam170 shot is measured here
    cam = sorted((ROOT / 'tools/blender/build_sheets/ships').glob('*_camera.json'))[0]
    sheet = cam.name[:-len('_camera.json')]
    Path(out).mkdir(parents=True, exist_ok=True); concept = Path(out) / 'concept.jpg'; Image.new('RGB', (1024, 1024), (20, 20, 24)).save(concept)
    r = subprocess.run([PY, str(ROOT / 'tools/blender/build_sheets/paint_sheet.py'), str(blend), str(out), sheet, str(concept),
                        f'samples={SAMPLES}', 'scale=0.2', 'cam170=1'], capture_output=True, text=True)   # the default sheet lift 1.25
    if r.returncode or not (Path(out) / 'paint_cam170.png').exists(): sys.exit(r.stdout[-3000:] + r.stderr[-3000:])
    return Path(out) / 'paint_cam170.png', r.stdout


def run_godot(out, drawn):
    """the game's camera rig on a white bar of the drawn length (godot_bar.gd), cropped to the middle 640 x 360; None when no
    Godot or xvfb-run is on this machine"""
    if not (shutil.which('godot') and shutil.which('xvfb-run')): return None
    png = Path(out) / 'godot_bar.png'
    subprocess.run(['xvfb-run', '-a', '-s', '-screen 0 1920x1080x24', 'godot', '--rendering-driver', 'opengl3', '--path',
                    str(ROOT / 'godot'), '--resolution', '1920x1080', '--script', 'res://../contrib/opus/tools/issue3078/godot_bar.gd',
                    '--', str(png), str(drawn)], capture_output=True, timeout=300)
    if not png.exists(): return None
    crop = Path(out) / 'godot_bar_crop.png'; Image.open(png).crop((640, 360, 1280, 720)).save(crop)
    return crop


def measured(png):
    # the middle band only: picture_provenance stamps its label into the bottom left corner
    a = np.asarray(Image.open(png).convert('L')).astype(float)[90:270]
    ys, xs = np.nonzero(a > 40)
    # brightness: the mean of the hull's pixels, so a different albedo lift in the two previews shows (Artoo on PR 3086)
    return dict(x0=int(xs.min()), x1=int(xs.max()), y0=int(ys.min()), y1=int(ys.max()), length=int(xs.max() - xs.min() + 1),
                mean=float(a[a > 40].mean()))


def expected(length, cls):
    n = battle_view.camera_numbers(length, cls)
    pts = [battle_view.project(n, (x, y, z)) for x in (-.5, .5) for y in (-HALF_W, HALF_W) for z in (-HALF_H, HALF_H)]
    xs = [p[0] for p in pts]
    return dict(length=max(xs) - min(xs), game_px=battle_view.game_px(length, cls), drawn=n['drawn'])


rows = []
for game, length in SHIPS:
    d = OUT / game; d.mkdir(exist_ok=True); blend = d / f'{game}.blend'; make_blend(blend, game, length)
    _, cls, fac = battle_view.scene_ship({'r209_length_world': length, 'r209_game_ship': game})
    r209, log1 = run_render(blend, d / 'r', game)
    ps, log2 = run_paint_sheet(blend, d / 'ps')
    e = expected(length, cls); m1 = measured(r209); m2 = measured(ps); gb = run_godot(d, e['drawn'])
    m3 = measured(gb)['length'] if gb else None
    row = dict(ship=game, cls=cls, faction=fac, class_length=length, drawn=e['drawn'], game_rule_px=round(e['game_px'], 1),
               projected_px=round(e['length'], 1), r209_battle_px=m1['length'], paint_cam170_px=m2['length'],
               r209_vs_cam170_pct=round(100 * abs(m1['length'] - m2['length']) / m2['length'], 2),
               lift=battle_view.faction_lift(fac), r209_mean=round(m1['mean'], 1), cam170_mean=round(m2['mean'], 1),
               brightness_diff_pct=round(100 * abs(m1['mean'] - m2['mean']) / m2['mean'], 2),
               r209_vs_projected_pct=round(100 * abs(m1['length'] - e['length']) / e['length'], 2),
               godot_rig_px=m3, r209_vs_godot_pct=round(100 * abs(m1['length'] - m3) / m3, 2) if m3 else None,
               r209_png=str(r209), cam170_png=str(ps))
    rows.append(row); print(json.dumps(row), flush=True)
json.dump(rows, open(OUT / 'battle_parity.json', 'w'), indent=1)
bad = [r for r in rows if r['r209_vs_cam170_pct'] > 3 or r['brightness_diff_pct'] > 3 or r['r209_vs_projected_pct'] > 3 or (r['r209_vs_godot_pct'] or 0) > 3]
print(('FAIL ' if bad else 'PASS ') + 'r209 battle shot vs paint_sheet cam170: ' +
      ', '.join(f"{r['ship']} {r['r209_battle_px']} vs {r['paint_cam170_px']} px ({r['r209_vs_cam170_pct']} pct), "
                f"game rig {r['godot_rig_px'] if r['godot_rig_px'] else 'not run'}, lift {r['lift']} brightness "
                f"{r['r209_mean']} vs {r['cam170_mean']}" for r in rows))
sys.exit(1 if bad else 0)
