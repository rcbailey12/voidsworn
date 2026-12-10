"""Run with Blender in background mode and --python-exit-code 1."""

import sys
from pathlib import Path

import bpy

HERE = Path(__file__).resolve().parent
SHEETS = HERE.parents[1] / 'build_sheets'
sys.path[:0] = [str(SHEETS), str(HERE)]

import stack
import variants
from ships import (voidsworn_S8, voidsworn_S9, voidsworn_S9O, voidsworn_S10, voidsworn_S11,
                   voidsworn_SF3, voidsworn_SB4, voidsworn_V17, voidsworn_V18)


def uses(obj, zone):
    return obj.type == 'MESH' and bool(obj.data.materials) and obj.data.materials[0].name == zone


def check(design):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    kit = variants.build(design)
    objs = kit.coll.objects
    rays, dome, bezel = (objs['sun_crest_' + part] for part in ('rays', 'domed_disc', 'bezel'))
    assert uses(rays, 'sun_bronze') and uses(dome, 'sun_bronze') and uses(bezel, 'sun_gold')
    assert len(rays.data.vertices) == 3 * 16 and len(dome.data.vertices) == 6 * 32
    assert max(v.co.z for v in dome.data.vertices) > max(v.co.z for v in bezel.data.vertices)
    assert any(uses(o, 'sun_gold') and '_plates_' in o.name for o in objs), f'{kit.code}: missing sun_gold plate trim'
    rows = {side: sorted(o.name.split(f'_{side}')[1] for o in objs if o.name.startswith(f'sun_flank_{side}')
                         and uses(o, 'sun_window')) for side in ('P', 'S')}
    assert rows['P'] == rows['S'] and len(rows['P']) >= 2
    assert all(o.get('role') == 'hull' for o in objs if uses(o, 'sun_window'))
    tips = {o.get('grp') for o in objs if uses(o, 'sun_tip')}
    if design is not voidsworn_SB4:  # The bomber has no radiator cap.
        assert tips, f'{kit.code}: missing sun_tip fin markers'
    if design is voidsworn_V17:
        assert tips == {f'RAD{i}' for i in range(1, 6)}, f'Hammer tips mismatch: {tips}'
    flight = [o for o in objs if o.name.startswith('sun_flight_') and uses(o, 'sun_window')]
    lintels = [o for o in objs if o.name.startswith('sun_lintel_')]
    jambs = [o for o in objs if o.name.startswith('sun_jamb_')]
    assert len(flight) == (22 if design is voidsworn_V18 else 0)
    assert len(lintels) == (4 if design is voidsworn_V18 else 0)
    assert len(jambs) == (4 if design is voidsworn_V18 else 0)
    print(f'PASS {kit.code}: crest, metal trim, {len(rows["P"])} window pairs, '
          f'{len(tips)} lit caps, {len(flight)} bay lamps, {len(lintels) + len(jambs)} lintel/jamb trim', flush=True)


assert stack.ZONES['sun_bronze']['rough'] > stack.ZONES['sun_gold']['rough']
assert all(stack.ZONES[z]['metal'] > .8 for z in ('sun_bronze', 'sun_gold'))
assert 'sun_window' in stack.GLOW_HULL
for zone in ('sun_window', 'sun_tip'):
    col = stack.GLOW_FLAT[zone][1]()
    assert stack.THRESHOLD > col[0] > col[1] > col[2]
for code in ('V16_37', 'V17_37', 'V18_51'):
    ship_stack = stack.for_ship(code)
    assert ship_stack is not None
    assert 'sun_bronze' in ship_stack.ZONES and 'sun_gold' in ship_stack.ZONES
    assert 'sun_window' in ship_stack.GLOW_HULL and 'sun_tip' in ship_stack.GLOW
for design in (voidsworn_S8, voidsworn_S9, voidsworn_S9O, voidsworn_S10, voidsworn_S11,
               voidsworn_SF3, voidsworn_SB4, voidsworn_V17, voidsworn_V18):
    check(design)
print('PASS warm_shell_selftest: all 9 Sunward hulls and stack accents verified', flush=True)
