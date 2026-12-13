"""Issue 2431: every surface a faction's paint stack hands out passes the stage 5 surface check, and every material the kit
builds is one its paint stack covers.

The PC pilot bake of the Hullbreaker pilot C14s_23 failed its surface check: the salvaged slit lenses (plating.py, issue 2409)
were painted by the stack as p3_slit_a to c, but the check only knew the fixed glow names, so it saw them as unpainted. This
holds every faction stack to the surface check's own rule (surface_rule.py) for each of its glow zones, after the shared bake's
glow marking (paint_stack.mark_glow), and checks every zone the Hullbreaker slit builder can make (each tint, a dead slit, the
frame and the back wall) is a zone of the Hullbreaker stack, so it is painted and never left in its sheet review colour.

Run with the bpy venv's python:  python tools/recipe/stack_cover_selftest.py [faction]
Stage 5 passes the ship's own kit folder (Artoo on PR 2431: another faction's stack must never stop a good ship's bake); with no
faction it checks all six (the standing self-test).
Issue 2878 also pins the ordinary Glasswright finish before any preview options are applied, and issue 3018 run 3 the
ordinary Chorus finish and grown shell on every Chorus recipe.
"""
import importlib.util
import os
import sys
from unittest.mock import patch

import bpy
from mathutils import Vector

HERE = os.path.dirname(os.path.abspath(__file__))
KITS = os.path.normpath(os.path.join(HERE, '..', 'blender', 'kits'))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(KITS, 'shared'))
import surface_rule  # noqa: E402
import paint_stack  # noqa: E402

FACTIONS = ('chorus', 'eclipse', 'hegemony', 'hullbreakers', 'ithar', 'voidsworn')
ARGS = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else sys.argv[1:]
ARGS = [a for a in ARGS if not a.endswith('.py')]
if ARGS:
    if ARGS[0] not in FACTIONS:
        print(f'PASS stack cover selftest: {ARGS[0]} has no faction paint stack here, nothing to check')
        sys.exit(0)
    FACTIONS = (ARGS[0],)
fails = 0


def load(fac, mod):
    sp = importlib.util.spec_from_file_location(f'{fac}_{mod}_cover', os.path.join(KITS, fac, f'{mod}.py'))
    m = importlib.util.module_from_spec(sp); sp.loader.exec_module(m)
    return m


def check(ok, what):
    global fails
    print(('PASS ' if ok else 'FAIL ') + what)
    fails += 0 if ok else 1


for fac in FACTIONS:
    S = load(fac, 'stack')
    if fac == 'ithar':
        for ship in ('ithar_GP1.json', 'ithar_GS1.json'):
            with patch.dict(os.environ, {'R209_SHIP': ship}, clear=True):
                check(S._look_variant() == 'G3s', f'{ship}: the ordinary Glasswright finish is G3s')
    if fac == 'chorus':
        # Issue 3018 run 3: the approved C1+A3b grown shell and satin stack are the Chorus default on every hull, with no
        # switch. The B21_11 final bake on main 414b0fef built the old shell because the look was opt-in.
        if KITS not in sys.path: sys.path.insert(0, KITS)
        from chorus.armour_variants import active_variant
        ships = sorted(f for f in os.listdir(os.path.join(HERE, 'ships')) if f.startswith('chorus_') and f.endswith('.json'))
        check(len(ships) >= 6, f'chorus: {len(ships)} Chorus recipes found')
        for ship in ships:
            with patch.dict(os.environ, {'R209_SHIP': ship}, clear=True):
                check(S._look_variant() == 'C1+A3b', f'{ship}: the ordinary Chorus finish is the C1+A3b satin stack')
                check(active_variant() == 'C1+A3b', f'{ship}: the ordinary Chorus shell is the grown C1+A3b shell')
            # A named comparison never reaches a production bake: it needs its private preview root.
            with patch.dict(os.environ, {'R209_SHIP': ship, 'R209_LOOK_VARIANT': 'C0'}, clear=True):
                try:
                    S._look_variant()
                    refused = False
                except ValueError:
                    refused = True
                check(refused, f'{ship}: the old C0 shell is refused outside a private preview root')
    for z in S.GLOW:
        try:
            m = S.glow_material(z)
        except TypeError:
            m = S.glow_material(z, hull=False)
        paint_stack.mark_glow([m])
        k = surface_rule.material_class(m)
        check(k == 'glow', f'{fac} glow zone {z}: its material {m.name} reads as {k} to the surface check')
    # a sheet placeholder the stack never painted still fails (the check is not blind)
    raw = bpy.data.materials.new(f'{fac}_sheet_placeholder')
    check(surface_rule.material_class(raw) == 'bare', f'{fac}: an unpainted sheet material still reads as bare')

# the Hullbreaker slit builder: every zone it can make is one the stack paints (a hull zone or a glow zone)
if 'hullbreakers' not in FACTIONS:
    print(('FAIL' if fails else 'PASS') + f' stack cover selftest: {fails} failures')
    sys.exit(1 if fails else 0)
HB = load('hullbreakers', 'stack'); PL = load('hullbreakers', 'plating')
covered = set(HB.ZONES) | set(HB.GLOW)
made = set()
c, n, u, v = Vector((0, 0, 0)), Vector((0, 1, 0)), Vector((1, 0, 0)), Vector((0, 0, 1))
for lit in list(HB.SLITS['tints']) + [None]:
    made |= set(PL.salvaged_slit(c, n, u, v, .2, .03, .012, .016, lit))
for z in sorted(made):
    check(z in covered, f'hullbreakers slit zone {z} is a zone of the Hullbreaker paint stack')
check(set(HB.SLITS['tints']) <= set(HB.GLOW), 'hullbreakers: every slit tint is a glow zone')

print(('FAIL' if fails else 'PASS') + f' stack cover selftest: {fails} failures')
sys.exit(1 if fails else 0)
