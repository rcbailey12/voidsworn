"""Stage 7 hard point checks that need only the glTF JSON and the Godot slot list."""
import re

import hardpoints as H


# The craft turns on its attack run. Chorus glands fire in any direction, and
# the C11 mane and C12 drape can reach without a pivot (weapon_match.FITS).
FIXED_T = {
    ('bomber', 'bombs'), ('spore', 'sporeb'),
    ('b_spitter', 'bioplasma'), ('b_spitter_s', 'bioplasma'), ('b_razor_e', 'bioplasma'),
    ('b_razor', 'tendril'), ('b_drone', 'tendril'),
}


def turret_problems(node, code, weapons):
    name = node['name']
    ex = node.get('extras') or {}
    slot = ex.get('slot')
    if type(slot) is not int or not 0 <= slot < len(weapons):
        return [f'{name}: extras.slot {slot!r} is not a Godot weapon slot']
    weapon, arc = weapons[slot]
    problems = []
    if ex.get('weapon') != weapon:
        problems.append(f"{name}: extras.weapon is {ex.get('weapon')!r}, Godot slot {slot} is {weapon} {arc}")
    if 'arc' in ex and ex['arc'] != arc:
        problems.append(f"{name}: extras.arc is {ex['arc']!r}, Godot slot {slot} is {weapon} {arc}")
    lo, hi = H.turret_arc(arc)
    # The traverse fixture deliberately tests a restricted stop on turA.
    if code == 'T560_fx' and ex.get('id') == 'turA':
        lo, hi = -120, 120
    for key, expected in (('arc_lo', lo), ('arc_hi', hi)):
        value = ex.get(key)
        # Match the half-degree tolerance of the sheet's weapon_match check.
        if type(value) not in (int, float) or not abs(value - expected) <= 0.5:
            problems.append(f'{name}: extras.{key} is {value!r}, expected {expected} for slot {slot} ({weapon} {arc})')
    return problems


def check(g, root, game_ship, weapons, required):
    """Return failures and the named exits by slot for the export report."""
    nodes = g['nodes']
    code = nodes[root]['name']
    children = set(nodes[root].get('children', []))
    problems, by_slot, owners = [], {}, {}
    recorded = (g.get('asset', {}).get('extras') or {}).get('game_ship')
    if recorded is not None and recorded != game_ship:
        problems.append(f'GLB game_ship {recorded!r} differs from recipe {game_ship!r}')

    turret_ids = set()
    for i, node in enumerate(nodes):
        name = node.get('name', '')
        match = re.fullmatch(H.TURRET_PATTERN, name)
        if not match:
            continue
        index = int(match[1])
        if index in turret_ids:
            problems.append(f'{name}: duplicate turret index {index}')
        turret_ids.add(index)
        if i not in children:
            problems.append(f'{name} is not a child of the ship node')
        ex = node.get('extras') or {}
        # B21 flank skins record ownership on the fitted mouth alone. Stage 7
        # separately checks the six skin joints, seats and mouth socket ids.
        flank = code == 'B21_11' and ex.get('skin_bone') and ex.get('skin_role') != 'weapon'
        if not flank or any(k in ex for k in ('slot', 'weapon', 'arc', 'arc_lo', 'arc_hi')):
            problems.extend(turret_problems(node, code, weapons))
        for c in node.get('children', []):
            if not nodes[c].get('name', '').startswith('hp_w'):
                continue
            if c in owners or c in children:
                problems.append(f"{nodes[c]['name']} has more than one parent")
            owners[c] = (name, index, ex)

    bays = 0
    for i, node in enumerate(nodes):
        name = node.get('name', '')
        ex = node.get('extras') or {}
        if name.startswith('hp_bay'):
            if i in children and re.fullmatch(H.NAME_PATTERNS['bay'], name):
                bays += 1
            else:
                problems.append(f'{name}: expected hp_bay_<n> on the ship node')
            if 'hangar' not in ex:
                problems.append(f'{name} has no extras.hangar')
        if not name.startswith('hp_w'):
            continue
        match = re.fullmatch(H.NAME_PATTERNS['gun'], name)
        if not match:
            problems.append(f'{name}: invalid weapon hard point name')
            continue
        slot, weapon, arc = int(match[1]), match[2], match[3]
        if slot >= len(weapons) or weapons[slot] != (weapon, arc):
            expected = ' '.join(weapons[slot]) if slot < len(weapons) else 'no weapon'
            problems.append(f'{name}: Godot has {expected} in slot {slot}')
        else:
            by_slot.setdefault(slot, []).append(name)
        for key in H.POINT_TYPE['gun']['extras']:
            if key not in ex:
                problems.append(f'{name} has no extras.{key}')
        for key, value in (('slot', slot), ('weapon', weapon), ('arc', arc)):
            if key in ex and (type(ex[key]) is not type(value) or ex[key] != value):
                problems.append(f'{name}: extras.{key} is {ex[key]!r}, its name says {value!r}')
        if i in owners:
            turret, index, owner = owners[i]
            if type(ex.get('turret')) is not int or ex['turret'] != index:
                problems.append(f"{name}: extras.turret is {ex.get('turret')!r}, its turret is {turret}")
            if 'slot' in owner and owner['slot'] != slot:
                problems.append(f"{name}: {turret} owns slot {owner['slot']!r}, not slot {slot}")
        else:
            if i not in children:
                problems.append(f'{name} is not on the ship or a turret')
            if 'turret' in ex:
                problems.append(f"{name}: extras.turret is {ex['turret']!r} but it has no turret parent")
            if arc == 'T' and (game_ship, weapon) not in FIXED_T:
                problems.append(f'{name}: slot {slot} ({weapon} T) needs a moving turret parent')

    for slot, (weapon, arc) in enumerate(weapons):
        if slot not in by_slot:
            problems.append(f'weapon slot {slot} ({weapon} {arc}) has no hard point')
    if bays < required['bay']:
        problems.append(f'{game_ship} has a hangar but no hp_bay_<n> on the ship node')
    elif required['bay'] == 0 and bays > 0:
        problems.append(f'{game_ship} has no hangar (hangar 0) but exports {bays} hp_bay_<n> node(s)')
    return problems, by_slot
