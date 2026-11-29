"""Write the sha256 of each hull's installed glb (issues 1889 and 1422, Nov 29 closeout publishes).

  python glb_hashes.py GODOT_DIR OUT_TXT CODE [CODE ...]

GODOT_DIR is a game folder such as Downloads\\voidsworn_test\\build\\godot. For every CODE it writes one line
"<code> <sha256>" for GODOT_DIR/assets/ships/<code>/<code>.glb, or "<code> none" when the hull has no folder there (a
variant not yet installed draws its base hull). Read only. Exit 0.
"""
import hashlib
import os
import sys


def main(game, out, codes):
    lines = []
    for code in codes:
        p = os.path.join(game, 'assets', 'ships', code, code + '.glb')
        if os.path.isfile(p):
            h = hashlib.sha256()
            with open(p, 'rb') as f:
                for block in iter(lambda: f.read(1 << 20), b''):
                    h.update(block)
            lines.append('%s %s' % (code, h.hexdigest()))
        else:
            lines.append('%s none' % code)
    with open(out, 'w', encoding='utf-8') as f:
        f.write('\n'.join(lines) + '\n')
    print('\n'.join(lines))
    return 0


if __name__ == '__main__':
    if len(sys.argv) < 4:
        print(__doc__)
        sys.exit(2)
    sys.exit(main(sys.argv[1], sys.argv[2], sys.argv[3:]))
