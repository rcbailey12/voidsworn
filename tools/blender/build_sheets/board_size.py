# The game's size law (RULEBOOK 7.10a and 7.10b, R491, R497) read from its one home, godot/render/hull_table.gd, never copied
# (R490): how long a hull draws on the board, in world units, from its class length and class. paint_sheet.py's cam170 preview
# (issue 3057) places its camera with it so a Blender battle preview shows the hull at the pixel size the game does.
#   python3 tools/blender/build_sheets/board_size.py 9.5 Destroyer   -> 15.0
import json, re, sys
from pathlib import Path

ROOT = next(p for p in Path(__file__).resolve().parents if (p / 'godot/render/hull_table.gd').is_file())


def _const(path, name):
    text = (ROOT / path).read_text(encoding='utf8')
    return re.search(r'const %s := (.+)' % re.escape(name), text)[1].split('#')[0].strip()


def drawn(length):
    """hull_table.gd drawn(): straight lines between the SIZE_CURVE points, the last slope past the end"""
    curve = json.loads(_const('godot/render/hull_table.gd', 'SIZE_CURVE'))
    for (a, u), (b, v) in zip(curve, curve[1:]):
        if length <= b or b == curve[-1][0]:
            return u + (length - a) * (v - u) / (b - a)
    raise ValueError('empty SIZE_CURVE')


def two_hex(cls):
    """rules.gd TWO_HEX_CLS, the one list of classes that cover two hexes"""
    return cls in json.loads(_const('godot/rules/rules.gd', 'TWO_HEX_CLS'))


def drawn_length(length, cls=''):
    """hull_table.gd drawn_length(): a two-hex class draws TWO_HEX_LEN (HEX_ACROSS * 2), every other hull drawn(length)"""
    if cls and two_hex(cls):
        return float(_const('godot/render/hull_table.gd', 'HEX_ACROSS')) * 2.0
    return drawn(length)


if __name__ == '__main__':
    print(round(drawn_length(float(sys.argv[1]), sys.argv[2] if len(sys.argv) > 2 else ''), 4))
