# The game's size law (RULEBOOK 7.10a and 7.10b, R491, R497) read from its one home, godot/render/hull_table.gd, never copied
# (R490): how long a hull draws on the board, in world units, from its class length and class. paint_sheet.py's cam170 preview
# (issue 3057) places its camera with it so a Blender battle preview shows the hull at the pixel size the game does.
#   python3 tools/blender/build_sheets/board_size.py 9.5 Destroyer   -> 15.0
import json, math, re, sys
from pathlib import Path

ROOT = next(p for p in Path(__file__).resolve().parents if (p / 'godot/render/hull_table.gd').is_file())
GLASSWRIGHTS_ALIASES = frozenset({'glasswrights', 'glasswright', 'ithar', 'the glasswrights'})


def _const(path, name):
    """Read a GDScript const literal (scalar, single-line, or multi-line {...} / [...]) as JSON-ready text."""
    text = (ROOT / path).read_text(encoding='utf8')
    m = re.search(r'(?m)^[ \t]*const\s+%s\s*:=\s*' % re.escape(name), text)
    if m is None:
        raise ValueError(f'constant {name!r} not found in {path}')
    pos = m.end()
    if pos < len(text) and text[pos] in '{[':
        open_ch = text[pos]
        close_ch = '}' if open_ch == '{' else ']'
        depth = 0
        in_str = False
        esc = False
        out = []
        i = pos
        while i < len(text):
            ch = text[i]
            if in_str:
                out.append(ch)
                if esc:
                    esc = False
                elif ch == '\\':
                    esc = True
                elif ch == '"':
                    in_str = False
            elif ch == '#':
                while i < len(text) and text[i] != '\n':
                    i += 1
                continue
            else:
                if ch == '"':
                    in_str = True
                elif ch == open_ch:
                    depth += 1
                elif ch == close_ch:
                    depth -= 1
                out.append(ch)
                if depth == 0:
                    raw = ''.join(out)
                    return re.sub(r',(\s*[}\]])', r'\1', raw)
            i += 1
        raise ValueError(f'unterminated {open_ch}{close_ch} for constant {name!r} in {path}')
    line = text[pos:].splitlines()[0]
    return line.split('#')[0].strip()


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


def _surface_gate_drawn_length():
    """Import surface_gate.drawn_length lazily so circular imports and minimal Python hosts stay clean."""
    recipe_dir = str(ROOT / 'tools' / 'recipe')
    if recipe_dir not in sys.path:
        sys.path.insert(0, recipe_dir)
    import surface_gate as _sg
    return _sg.drawn_length


def _fallback_ship_drawn_length(code, entry, curve=None):
    """Stdlib mirror of surface_gate.drawn_length used only when numpy/PIL are unavailable."""
    if 'drawn_length' in entry:
        return float(entry['drawn_length'])
    if code == 'O1_37':
        return float(json.loads(_const('godot/assets/ships/a4_props.gd', 'LARGE_STATION_SIZE')))
    cls = entry.get('cls')
    if code in json.loads(_const('godot/render/hull_table.gd', 'CRAFT_CODES')):
        cls = 'Squadron'
    elif code == 'O2_37':
        cls = 'Transport'
    factor = float(json.loads(_const('godot/render/hull_table.gd', 'SQUADRON_K'))) if cls == 'Squadron' else 1.0
    if cls and two_hex(cls):
        return 2.0 * float(json.loads(_const('godot/render/hull_table.gd', 'HEX_ACROSS')))
    hull_len = json.loads(_const('godot/render/hull_table.gd', 'HULL_LEN'))
    cls_len = json.loads(_const('godot/render/hull_table.gd', 'CLS_LEN'))
    length = hull_len.get(code, cls_len.get(cls, entry.get('length_world')))
    if code == 'O3_11':
        length = float(json.loads(_const('godot/render/hull_table.gd', 'BEACON_SRC_LEN')))
    if length is None:
        return None
    points = curve or json.loads(_const('godot/render/hull_table.gd', 'SIZE_CURVE'))
    for (x, y), (xx, yy) in zip(points, points[1:]):
        if length <= xx or xx == points[-1][0]:
            return factor * (y + (length - x) * (yy - y) / (xx - x))
    raise ValueError('size curve needs at least two points')


def ship_drawn_length(code='', cls='', entry=None, length_world=None, curve=None):
    """Drawn board-world length via surface_gate.drawn_length (HULL_LEN, CLS_LEN, craft, O1/O2/O3, two-hex)."""
    eff = dict(entry or {})
    if cls and 'cls' not in eff:
        eff['cls'] = cls
    if isinstance(eff.get('cls'), str) and eff['cls'].lower() == 'transport':
        eff['cls'] = 'Transport'
    if length_world is not None and 'length_world' not in eff:
        eff['length_world'] = float(length_world)
    try:
        sg_drawn = _surface_gate_drawn_length()
    except ImportError:
        return _fallback_ship_drawn_length(str(code or ''), eff, curve=curve)
    return sg_drawn(str(code or ''), eff, curve=curve)


def drawn_length(length, cls=''):
    """hull_table.gd drawn_length(): a two-hex class draws TWO_HEX_LEN (HEX_ACROSS * 2), every other hull drawn(length).
    Accepts numeric sheet length (legacy callers) or a ship code string (delegates to surface_gate.drawn_length)."""
    if isinstance(length, str):
        return ship_drawn_length(code=length, cls=cls)
    if cls and two_hex(cls):
        return float(_const('godot/render/hull_table.gd', 'HEX_ACROSS')) * 2.0
    return drawn(length)


def board_to_sheet(board_dim, sheet_len, cls='', *, code='', entry=None, curve=None):
    """Convert a physical Godot board-world dimension into Blender sheet units for a hull of sheet length `sheet_len`."""
    sheet_len = float(sheet_len)
    if sheet_len <= 0.0:
        raise ValueError(f'sheet_len must be positive, got {sheet_len!r}')
    target = ship_drawn_length(code=code, cls=cls, entry=entry, length_world=sheet_len, curve=curve)
    if target is None:
        target = drawn_length(sheet_len, cls)
    return float(board_dim) * sheet_len / float(target)


def sheet_to_board(sheet_dim, sheet_len, cls='', *, code='', entry=None, curve=None):
    """Convert a Blender sheet-unit dimension into physical Godot board-world units for a hull of sheet length `sheet_len`."""
    sheet_len = float(sheet_len)
    if sheet_len <= 0.0:
        raise ValueError(f'sheet_len must be positive, got {sheet_len!r}')
    target = ship_drawn_length(code=code, cls=cls, entry=entry, length_world=sheet_len, curve=curve)
    if target is None:
        target = drawn_length(sheet_len, cls)
    return float(sheet_dim) * float(target) / sheet_len


def _aabb_corners(lo, hi):
    return (
        (lo[0], lo[1], lo[2]), (hi[0], lo[1], lo[2]), (lo[0], hi[1], lo[2]), (hi[0], hi[1], lo[2]),
        (lo[0], lo[1], hi[2]), (hi[0], lo[1], hi[2]), (lo[0], hi[1], hi[2]), (hi[0], hi[1], hi[2]),
    )


def _transform_aabb(M, lo, hi):
    import numpy as np
    corners = np.asarray(_aabb_corners(lo, hi), dtype=np.float64)
    world = corners @ M[:3, :3].T + M[:3, 3]
    return world.min(axis=0), world.max(axis=0)


def canonical_fit_box(g, blob, fac=''):
    """Match godot/render/build_assets.gd _canonical_fit_scale() and ship_view.gd _fit() bounding box.
    Skips fx_* subtrees, merges transformed mesh local AABBs, and applies Glasswrights weapon_fit_bounds
    transformed through its owning node's world matrix. Returns (lo, hi, used_weapon_fit_bounds)."""
    import numpy as np
    recipe_dir = str(ROOT / 'tools' / 'recipe')
    if recipe_dir not in sys.path:
        sys.path.insert(0, recipe_dir)
    import check_export as CE

    nodes = g.get('nodes') or []
    WM, parent = CE.world_matrices(g)

    def is_fx(idx):
        cur = idx
        seen = set()
        while cur is not None and cur not in seen:
            seen.add(cur)
            if str(nodes[cur].get('name', '')).startswith('fx_'):
                return True
            cur = parent.get(cur)
        return False

    box_lo = np.array([np.inf, np.inf, np.inf], dtype=np.float64)
    box_hi = np.array([-np.inf, -np.inf, -np.inf], dtype=np.float64)
    found = False
    for i, node in enumerate(nodes):
        if is_fx(i) or 'mesh' not in node:
            continue
        mesh = g['meshes'][node['mesh']]
        mlo = np.array([np.inf, np.inf, np.inf], dtype=np.float64)
        mhi = np.array([-np.inf, -np.inf, -np.inf], dtype=np.float64)
        has_pos = False
        for pr in mesh.get('primitives') or []:
            pos_idx = (pr.get('attributes') or {}).get('POSITION')
            if pos_idx is None:
                continue
            pos = CE.accessor(g, blob, pos_idx).astype(np.float64)
            if not len(pos):
                continue
            mlo = np.minimum(mlo, pos.min(axis=0))
            mhi = np.maximum(mhi, pos.max(axis=0))
            has_pos = True
        if not has_pos:
            continue
        wlo, whi = _transform_aabb(WM[i], mlo, mhi)
        box_lo = np.minimum(box_lo, wlo)
        box_hi = np.maximum(box_hi, whi)
        found = True

    used_wfb = False
    if str(fac or '').strip().lower() in GLASSWRIGHTS_ALIASES:
        for i, node in enumerate(nodes):
            if is_fx(i):
                continue
            fit = (node.get('extras') or {}).get('weapon_fit_bounds')
            if isinstance(fit, (list, tuple)) and len(fit) == 6:
                try:
                    vals = [float(v) for v in fit]
                except (TypeError, ValueError):
                    continue
                if all(math.isfinite(v) for v in vals) and (vals[3] - vals[0]) > 0.0:
                    box_lo, box_hi = _transform_aabb(WM[i], vals[:3], vals[3:])
                    used_wfb = True
                    found = True
                    break

    if not found:
        raise ValueError('no mesh geometry found to compute canonical fit box')
    return box_lo, box_hi, used_wfb


def canonical_fit_scale(source, blob=None, code='', cls='', fac='', entry=None, curve=None):
    """Match godot/render/build_assets.gd _canonical_fit_scale(): drawn_length / max(fit_box.size.x, 1e-3).
    `source` may be a parsed glTF dict (with `blob`) or a numeric raw X extent."""
    if isinstance(source, dict):
        lo, hi, _ = canonical_fit_box(source, blob, fac=fac)
        extent_x = float(hi[0] - lo[0])
    else:
        extent_x = float(source)
    target = ship_drawn_length(code=code, cls=cls, entry=entry, curve=curve)
    if target is None:
        return 1.0
    return float(target) / max(extent_x, 1e-3)


fit_scale = canonical_fit_scale


if __name__ == '__main__':
    print(round(drawn_length(float(sys.argv[1]), sys.argv[2] if len(sys.argv) > 2 else ''), 4))
