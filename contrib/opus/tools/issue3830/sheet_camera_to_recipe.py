# Issue 3830: write a recipe concept camera (silhouette4 / render.py format, 1024 px square) from a build sheet's camera of
# record (tools/blender/build_sheets/ships/<sheet>_camera.json, fitted by build_sheets/fit.py to a hand-made concept mask).
# Why: for a concept with a lit sky (E14's nebula), ship.py's luminance cut-out keeps the sky, so stage 3's automatic fit
# matches the sky and the bow_blink camera loses the ship (E14_guard's front half off the left edge, Colab Dec 13).
# usage: python sheet_camera_to_recipe.py SHEET_CAMERA.json R209_SCALE OUT.json
#   R209_SCALE  the stage 4/5 blend's scene['r209_scale'] (sheet units to the recipe's length one)
# Maths: fit.py puts the principal point at (w/2 + sx*w, h/2 - sy*w) on the w x h concept; ship.py pads it to a centred square,
# so at 1024 px cx = 512 + sx*1024 and cy = 512 - sy*1024; the focal length in pixels is mm / 36 * 1024 (sensor fit horizontal).
import json, sys

if len(sys.argv) < 4:
    sys.exit('usage: python sheet_camera_to_recipe.py SHEET_CAMERA.json R209_SCALE OUT.json')
src, scale, out = sys.argv[1], float(sys.argv[2]), sys.argv[3]
with open(src, encoding='utf-8') as f:
    r = json.load(f)
w, h = r['res']
assert w >= h, 'landscape concept expected (padding is vertical)'
cam = dict(az=r['az'], el=r['el'], roll=r.get('roll', 0.0), dist=r['dist'] * scale, focal=r['mm'] / 36 * 1024,
           cx=512 + r.get('sx', 0.0) * 1024, cy=512 - r.get('sy', 0.0) * 1024, target=[t * scale for t in r['target']])
with open(out, 'w', encoding='utf-8') as f:
    json.dump(dict(camera=cam, image=1024, source=src.replace('\\', '/'), r209_scale=scale,
                   note='Converted from the sheet camera of record by contrib/opus/tools/issue3830/sheet_camera_to_recipe.py '
                        '(issue 3830): the automatic stage 3 fit matched the concept sky, not the ship.'),
              f, indent=1)
print('wrote', out, cam)
