"""Board-world turret scale, pivot-frame, dorsal visibility, and static beam-pct gate across all 6 factions.

Measures every turret in Godot board-world units using board_size.canonical_fit_scale() (reusing
surface_gate.drawn_length and matching godot/render/build_assets.gd _canonical_fit_scale, including
Glasswrights weapon_fit_bounds). Projects all descendant turret mesh vertices into each pivot's
normalized local rotation retaining scale (never world AABB). Exits RC=1 on any failure.

Usage:
    python tools/recipe/turret_scale_gate.py path/to/CODE.glb [--ship-json ...] [--json]
    python tools/recipe/turret_scale_gate.py --fleet --root path/to/ships [--json]
    python tools/recipe/turret_scale_gate.py --scan-beam-pct path/to/builder.py [...]
"""
import argparse
import datetime
import io
import json
import math
from pathlib import Path
import re
import struct
import sys
import tokenize

import numpy as np

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
BUILD_SHEETS = REPO / 'tools' / 'blender' / 'build_sheets'
SHARED = REPO / 'tools' / 'blender' / 'kits' / 'shared'
for _p in (str(HERE), str(BUILD_SHEETS), str(SHARED)):
    if _p not in sys.path:
        sys.path.insert(0, _p)

import board_size
import check_export as CE
import export_slots
import gamedata
from glb_io import read_glb
import hardpoints as HP_CONTRACT

DEFAULT_WAIVERS = HERE / 'turret_waivers.json'
GODOT_MANIFEST = REPO / 'godot' / 'assets' / 'ships' / 'manifest.json'
SHIPS_DIR = HERE / 'ships'

REST_YAW_TOL_DEG = 2.0
AFT_REST_YAW_MAX_DEG = 95.0
DORSAL_UP_MIN = 0.45
HORIZ_AIM_MIN = 1e-4

PD_WEAPONS = frozenset({'flak', 'gsentry', 'spores'})
CRAFT_FIXED_WEAPONS = frozenset({'bombs', 'sporeb'})
TWO_HEX_FALLBACK = frozenset({
    'Dreadnought', 'Super-dreadnought', 'Battle-barge', 'Bio-titan', 'Ark', 'Tomb-ark',
})
# Legacy A4 craft and objective codes from godot/render/hull_table.gd AI_HULLS.
CRAFT_CODE_TO_GAME = {
    'S1_51': 'fighter',
    'S2_23': 'bomber',
    'B23_51': 'spore',
}
OBJECTIVE_CODE_TO_GAME = {
    'O2_37': 'obj_transport',
    'O3_11': 'obj_beacon',
}
# Explicitly recognized zero-weapon station/beacon/transport props (never unknown ship codes).
ZERO_WEAPON_EXEMPT_CODES = frozenset({
    'O1_37', 'O2_37', 'O3_11', 'station_T2', 'station_outpost',
})
KNOWN_HULL_CLASSES = frozenset({
    'Corvette', 'Frigate', 'Destroyer', 'Cruiser', 'Carrier', 'Battleship',
    'Dreadnought', 'Super-dreadnought', 'Battle-barge', 'Bio-titan', 'Ark', 'Tomb-ark',
    'Squadron',
})
EXEMPT_NON_COMBAT_CLASSES = frozenset({'station', 'transport', 'beacon'})

# Physical Godot board-world turret envelopes (L_min, L_max, W_min, W_max, H_min, H_max)
# measured in pivot-local coordinates (L along -Z barrel, W along +X trunnion, H along +Y normal).
# Never derived from % of hull beam.
ENVELOPES = {
    'SQUADRON_GUNS':         (0.04, 0.36, 0.02, 0.16, 0.02, 0.09),
    'PD_FLAK':               (0.56, 1.25, 0.34, 1.00, 0.17, 0.38),
    'PD_ORGANIC':            (0.80, 1.55, 0.75, 1.50, 0.30, 0.70),
    'FLAGSHIP_PD':           (1.05, 2.15, 0.80, 1.45, 0.28, 0.68),
    'FLAGSHIP_PD_GLASS':     (1.30, 2.20, 1.10, 2.00, 0.45, 0.85),
    'FLAGSHIP_PD_ORGANIC':   (1.30, 2.30, 0.90, 1.65, 0.50, 0.95),
    'LIGHT_ESCORT':          (0.95, 1.70, 0.48, 1.05, 0.21, 0.38),
    'ESCORT_ORGANIC':        (0.55, 1.35, 0.45, 1.25, 0.20, 0.65),
    'MED_CRUISER_BATTERY':   (0.95, 2.15, 0.55, 1.35, 0.28, 0.50),
    'MED_SUNWARD_DOME':      (0.95, 1.38, 0.55, 1.00, 0.24, 0.40),
    'HEAVY_DESTROYER_MAIN':  (2.05, 2.65, 1.10, 1.45, 0.38, 0.50),
    'MED_SALVAGE_BATTERY':   (1.80, 2.50, 0.90, 1.45, 0.45, 0.65),
    'MED_CHORUS_ORGANIC':    (1.10, 2.40, 0.90, 1.65, 0.50, 0.98),
    'CHORUS_FLANK_SAC':      (1.80, 3.40, 1.80, 3.40, 1.80, 3.10),
    'HEAVY_BB_MAIN':         (1.80, 2.85, 0.95, 1.75, 0.36, 0.58),
    'CAPITAL_SUPER':         (2.15, 3.20, 1.20, 2.30, 0.48, 0.85),
    'CAPITAL_SUPER_SALVAGE': (2.20, 3.60, 1.30, 2.30, 0.55, 0.90),
    'CAPITAL_SUPER_ORGANIC': (1.00, 2.40, 0.95, 1.60, 0.38, 0.90),
}

FORBIDDEN_BEAM_PCT_PAT = re.compile(
    r'\b(?:beam_pct|percent_beam|width_pct_beam|pct_beam|max_beam_pct)\b'
)
_ISO_DATE_RE = re.compile(r'^\d{4}-\d{2}-\d{2}$')
_CODE_TO_GAME_CACHE = None
_SHEET_TO_GAME_CODE_CACHE = None


def wrap_deg(angle_deg):
    """Wrap an angle in degrees into (-180.0, 180.0]."""
    val = (float(angle_deg) + 180.0) % 360.0 - 180.0
    return 180.0 if val == -180.0 else val


def norm_faction(fac):
    """Map any game faction id or legacy stem to its canonical asset stem."""
    raw = str(fac or '').strip().lower()
    if not raw:
        return ''
    return HP_CONTRACT.faction_key(gamedata.faction_stem(raw))


def is_two_hex_class(cls):
    if not cls:
        return False
    try:
        return bool(board_size.two_hex(cls))
    except (OSError, ValueError):
        return cls in TWO_HEX_FALLBACK


def classify_weapon_envelope(faction, cls, weapon, *, skin_flank=False):
    """Select the physical Godot board-world weapon-class envelope key for (faction, cls, weapon)."""
    if skin_flank:
        return 'CHORUS_FLANK_SAC'
    if cls not in KNOWN_HULL_CLASSES:
        raise ValueError(f'unknown or unresolved hull class {cls!r} for weapon {weapon!r}')
    if cls == 'Squadron':
        return 'SQUADRON_GUNS'
    fac = norm_faction(faction)
    two_hex = is_two_hex_class(cls)
    if weapon in PD_WEAPONS:
        if two_hex:
            if fac == 'ithar':
                return 'FLAGSHIP_PD_GLASS'
            if fac == 'chorus':
                return 'FLAGSHIP_PD_ORGANIC'
            return 'FLAGSHIP_PD'
        if fac == 'chorus':
            return 'PD_ORGANIC'
        return 'PD_FLAK'
    if two_hex:
        if fac == 'corsair':
            return 'CAPITAL_SUPER_SALVAGE'
        if fac == 'chorus':
            return 'CAPITAL_SUPER_ORGANIC'
        return 'CAPITAL_SUPER'
    if cls == 'Battleship':
        return 'HEAVY_BB_MAIN'
    if cls in ('Cruiser', 'Carrier'):
        if fac == 'voidsworn':
            return 'MED_SUNWARD_DOME'
        if fac == 'corsair':
            return 'MED_SALVAGE_BATTERY'
        if fac == 'chorus':
            return 'MED_CHORUS_ORGANIC'
        return 'MED_CRUISER_BATTERY'
    if cls == 'Destroyer':
        if fac == 'hegemony' and weapon in ('turbo', 'hturbo'):
            return 'HEAVY_DESTROYER_MAIN'
        if fac == 'corsair' and weapon in ('scatter', 'turret'):
            return 'MED_SALVAGE_BATTERY'
        if fac == 'chorus':
            return 'ESCORT_ORGANIC'
        return 'LIGHT_ESCORT'
    if cls in ('Corvette', 'Frigate'):
        if fac == 'chorus':
            return 'ESCORT_ORGANIC'
        return 'LIGHT_ESCORT'
    raise ValueError(f'unhandled hull class {cls!r} for weapon {weapon!r}')


def envelope_for(faction, cls, weapon, *, skin_flank=False):
    """Return (envelope_name, (L_min, L_max, W_min, W_max, H_min, H_max))."""
    key = classify_weapon_envelope(faction, cls, weapon, skin_flank=skin_flank)
    return key, ENVELOPES[key]


def _parse_iso_date(value, label):
    if not isinstance(value, str) or not _ISO_DATE_RE.fullmatch(value):
        raise ValueError(f'{label}: expected ISO date YYYY-MM-DD, got {value!r}')
    return datetime.date.fromisoformat(value)


def _coerce_date(value, label='date'):
    """Normalize a datetime.date, datetime.datetime, or ISO YYYY-MM-DD string into datetime.date."""
    if value is None:
        return None
    if isinstance(value, datetime.datetime):
        return value.date()
    if isinstance(value, datetime.date):
        return value
    if isinstance(value, str):
        return _parse_iso_date(value, label)
    raise ValueError(f'{label}: expected date or ISO date YYYY-MM-DD, got {value!r}')


def _parse_int_slot(value):
    """Parse glTF extras.slot accepting ints and integer-valued floats (e.g. 1.0), rejecting bools and non-integers."""
    if isinstance(value, bool) or value is None:
        return None
    if isinstance(value, int):
        return value
    if isinstance(value, float) and math.isfinite(value) and value.is_integer():
        return int(value)
    return None


def _waiver_date_text(waiver):
    wdate = _coerce_date(waiver.get('date'), 'waiver.date')
    return wdate.isoformat() if wdate is not None else ''


def validate_waivers(doc):
    """Validate turret_waivers.json structure; every waiver must be dated and socket-pinned."""
    if not isinstance(doc, dict) or not isinstance(doc.get('waivers'), list):
        raise ValueError('turret waivers document must be an object with a "waivers" list')
    entries = []
    for idx, row in enumerate(doc['waivers']):
        if not isinstance(row, dict):
            raise ValueError(f'waivers[{idx}] must be an object')
        code = str(row.get('code') or '').strip()
        rule = str(row.get('rule') or '').strip()
        approved = str(row.get('approved_by') or '').strip()
        reason = str(row.get('reason') or '').strip()
        if not code:
            raise ValueError(f'waivers[{idx}]: missing code')
        if rule not in ('ventral', 'envelope'):
            raise ValueError(f'waivers[{idx}] ({code}): rule must be "ventral" or "envelope", got {rule!r}')
        if not approved or not reason:
            raise ValueError(f'waivers[{idx}] ({code}): approved_by and reason are required')
        wdate = _coerce_date(row.get('date'), f'waivers[{idx}] ({code}).date')
        if wdate is None:
            raise ValueError(f'waivers[{idx}] ({code}).date: missing date')
        exp = _coerce_date(row.get('expires'), f'waivers[{idx}] ({code}).expires') if row.get('expires') else None
        sockets = row.get('sockets')
        if not isinstance(sockets, dict) or not sockets:
            raise ValueError(f'waivers[{idx}] ({code}): sockets must be a non-empty object')
        clean_sockets = {}
        for sock, spec in sockets.items():
            if not isinstance(sock, str) or not sock or '*' in sock:
                raise ValueError(f'waivers[{idx}] ({code}): invalid socket key {sock!r} (no wildcards)')
            if not isinstance(spec, dict):
                raise ValueError(f'waivers[{idx}] ({code}).sockets[{sock!r}] must be an object')
            bounds = {}
            for k in ('max_L', 'max_W', 'max_H'):
                v = spec.get(k)
                if not isinstance(v, (int, float)) or isinstance(v, bool) or not math.isfinite(float(v)) or float(v) <= 0.0:
                    raise ValueError(f'waivers[{idx}] ({code}).sockets[{sock!r}].{k} must be a positive number')
                bounds[k] = float(v)
            raw_slot = spec.get('slot')
            parsed_slot = _parse_int_slot(raw_slot)
            if raw_slot is not None and parsed_slot is None:
                raise ValueError(f'waivers[{idx}] ({code}).sockets[{sock!r}].slot must be an integer, got {raw_slot!r}')
            clean_sockets[sock] = dict(
                slot=parsed_slot,
                weapon=spec.get('weapon'),
                **bounds,
            )
        entries.append(dict(
            code=code, rule=rule, date=wdate, expires=exp,
            approved_by=approved, issue=row.get('issue'), reason=reason,
            sockets=clean_sockets,
        ))
    return entries


def load_waivers(path=None):
    """Load and validate dated turret waivers from JSON."""
    target = Path(path) if path is not None else DEFAULT_WAIVERS
    if not target.is_file():
        return []
    doc = json.loads(target.read_text(encoding='utf-8-sig'))
    return validate_waivers(doc)


def find_socket_waiver(waivers, code, rule, socket, slot, weapon, *, as_of=None):
    """Return matching active waiver spec dict for (code, rule, socket, slot, weapon) or None."""
    if not waivers or not code or not socket:
        return None
    today = _coerce_date(as_of, 'as_of') or datetime.date.today()
    norm_slot = _parse_int_slot(slot)
    for w in waivers:
        if w['code'] != code or w['rule'] != rule:
            continue
        exp = _coerce_date(w.get('expires'), 'waiver.expires')
        if exp is not None and today > exp:
            continue
        spec = w['sockets'].get(str(socket))
        if spec is None:
            continue
        spec_slot = _parse_int_slot(spec.get('slot'))
        if spec_slot is not None and norm_slot is not None and spec_slot != norm_slot:
            continue
        if spec.get('weapon') is not None and weapon is not None and str(spec['weapon']) != str(weapon):
            continue
        return dict(waiver=w, spec=spec)
    return None


def check_board_envelope(dims, faction, cls, weapon, *, code='', socket='', slot=None,
                         skin_flank=False, waivers=None, as_of=None):
    """Check (loc_L, loc_W, loc_H) against physical board-world envelope.
    Returns (envelope_name, failures, waiver_note_or_None)."""
    env_name, (lmin, lmax, wmin, wmax, hmin, hmax) = envelope_for(
        faction, cls, weapon, skin_flank=skin_flank,
    )
    loc_L, loc_W, loc_H = (float(dims[0]), float(dims[1]), float(dims[2]))
    below = []
    above = []
    for axis, val, lo, hi in (('L', loc_L, lmin, lmax), ('W', loc_W, wmin, wmax), ('H', loc_H, hmin, hmax)):
        if val < lo:
            below.append(f'{axis}={val:.3f}u < min {lo:.3f}u')
        elif val > hi:
            above.append(f'{axis}={val:.3f}u > max {hi:.3f}u')

    waiver_note = None
    if above and not below:
        hit = find_socket_waiver(waivers, code, 'envelope', socket, slot, weapon, as_of=as_of)
        if hit is not None:
            spec = hit['spec']
            over_pin = []
            for axis, val, cap in (('L', loc_L, spec['max_L']), ('W', loc_W, spec['max_W']), ('H', loc_H, spec['max_H'])):
                if val > cap + 1e-6:
                    over_pin.append(f'{axis}={val:.3f}u > waived max {cap:.3f}u')
            if not over_pin:
                w = hit['waiver']
                waiver_note = (
                    f'{code} {socket} ({weapon}): waived grandfathered envelope baseline '
                    f'({_waiver_date_text(w)}, issue #{w.get("issue")})'
                )
                return env_name, [], waiver_note
            above = over_pin

    misses = below + above
    if not misses:
        return env_name, [], None
    label = f'{socket or weapon}'
    return env_name, [
        f'R4_BOARD_ENVELOPE({env_name}) {label} ({weapon}): {", ".join(misses)} '
        f'(envelope L=[{lmin:.2f},{lmax:.2f}] W=[{wmin:.2f},{wmax:.2f}] H=[{hmin:.2f},{hmax:.2f}]u)'
    ], None


def _code_to_game_map():
    global _CODE_TO_GAME_CACHE
    if _CODE_TO_GAME_CACHE is not None:
        return _CODE_TO_GAME_CACHE
    mapping = {}
    if SHIPS_DIR.is_dir():
        for path in sorted(SHIPS_DIR.glob('*.json')):
            if path.name.startswith('_'):
                continue
            try:
                doc = json.loads(path.read_text(encoding='utf-8-sig'))
            except (OSError, ValueError):
                continue
            gc = doc.get('game_code') or doc.get('ship')
            gs = doc.get('game_ship')
            if gc and gs:
                mapping[str(gc)] = str(gs)
    # Also map hull_table AI_HULLS craft/objectives and tables.json variant keys (where game_code == game_ship).
    for k, v in CRAFT_CODE_TO_GAME.items():
        mapping.setdefault(k, v)
    for k, v in OBJECTIVE_CODE_TO_GAME.items():
        mapping.setdefault(k, v)
    try:
        tables = json.loads((REPO / 'godot' / 'rules' / 'data' / 'tables.json').read_text(encoding='utf-8'))
        hulls = tables.get('tables', {}).get('HULLS', {})
        for key in hulls:
            mapping.setdefault(key, key)
    except (OSError, ValueError):
        pass
    _CODE_TO_GAME_CACHE = mapping
    return mapping


def _sheet_to_game_code_map():
    global _SHEET_TO_GAME_CODE_CACHE
    if _SHEET_TO_GAME_CODE_CACHE is not None:
        return _SHEET_TO_GAME_CODE_CACHE
    mapping = {}
    if SHIPS_DIR.is_dir():
        for path in sorted(SHIPS_DIR.glob('*.json')):
            if path.name.startswith('_'):
                continue
            try:
                doc = json.loads(path.read_text(encoding='utf-8-sig'))
            except (OSError, ValueError):
                continue
            gc = doc.get('game_code')
            sh = doc.get('ship')
            if sh and gc:
                mapping[str(sh)] = str(gc)
            if gc:
                mapping.setdefault(str(gc), str(gc))
    _SHEET_TO_GAME_CODE_CACHE = mapping
    return mapping


def sheet_to_game_code(code):
    """Map a build-sheet code (e.g. chorus_C12, corsair_A16) to its exported game_code (B19_11, C19_51)."""
    raw = str(code or '').strip()
    if not raw:
        return ''
    return _sheet_to_game_code_map().get(raw, raw)


def resolve_ship_meta(code, *, g=None, ship_json=None, game_ship=None, cls=None, fac=None, entry=None, manifest=None):
    """Resolve (code, game_ship, cls, fac, weapons, entry) cleanly without guessing."""
    meta_entry = dict(entry or {})
    if manifest and isinstance(manifest, dict) and code in manifest.get('ships', {}):
        merged = dict(manifest['ships'][code])
        merged.update(meta_entry)
        meta_entry = merged

    if ship_json:
        sdoc = json.loads(Path(ship_json).read_text(encoding='utf-8-sig'))
        code = code or sdoc.get('game_code') or sdoc.get('ship')
        game_ship = game_ship or sdoc.get('game_ship')
        fac = fac or sdoc.get('faction')
        if 'length_world' in sdoc and 'length_world' not in meta_entry:
            meta_entry['length_world'] = sdoc['length_world']

    if g is not None and not game_ship:
        game_ship = (g.get('asset', {}).get('extras') or {}).get('game_ship')
    if not game_ship and code:
        game_ship = _code_to_game_map().get(code)
    if not game_ship and meta_entry.get('wing_role'):
        game_ship = meta_entry['wing_role']

    weapons = None
    if game_ship:
        try:
            weapons = gamedata.weapons(game_ship)
            cls = cls or gamedata.ship_attr(game_ship, 'cls')
            fac = fac or gamedata.ship_attr(game_ship, 'fac')
        except ValueError:
            weapons = None

    cls = cls or meta_entry.get('cls') or ''
    fac = fac or meta_entry.get('faction') or ''
    if code in ZERO_WEAPON_EXEMPT_CODES and (not game_ship or game_ship in gamedata.OBJECTIVES):
        if weapons is None:
            weapons = []
        if not cls:
            cls = 'transport' if code == 'O2_37' else ('beacon' if code == 'O3_11' else 'station')
    if cls and 'cls' not in meta_entry:
        meta_entry['cls'] = cls
    if fac and 'faction' not in meta_entry:
        meta_entry['faction'] = fac
    return code, game_ship, cls, norm_faction(fac), weapons, meta_entry


def is_fixed_t_organ(game_ship, weapon, *, extras=None, has_pivot=True):
    """True for all-round (T) weapons that sit on fixed organs rather than turning turret pivots."""
    ex = extras or {}
    if ex.get('fixed') or ex.get('mount') in ('fixed', 'fixed organ'):
        return True
    if not has_pivot and (game_ship, weapon) in export_slots.FIXED_T:
        return True
    return False


def _turret_indices(nodes):
    out = []
    for i, node in enumerate(nodes):
        nm = str(node.get('name', ''))
        if re.fullmatch(HP_CONTRACT.TURRET_PATTERN, nm) or (node.get('extras') or {}).get('kind') == 'turret':
            out.append(i)
    return out


def _descendant_mesh_vertices(g, blob, WM, start_idx):
    """Collect world-space vertices of ALL mesh descendants (including start_idx if it carries a mesh)."""
    nodes = g.get('nodes') or []
    pts = []
    stack = [start_idx]
    seen = set()
    while stack:
        cur = stack.pop()
        if cur in seen:
            continue
        seen.add(cur)
        node = nodes[cur]
        if 'mesh' in node:
            M = WM[cur]
            for pr in g['meshes'][node['mesh']].get('primitives') or []:
                pos_idx = (pr.get('attributes') or {}).get('POSITION')
                if pos_idx is None:
                    continue
                pos = CE.accessor(g, blob, pos_idx).astype(np.float64)
                if len(pos):
                    pts.append(pos @ M[:3, :3].T + M[:3, 3])
        stack.extend(node.get('children') or [])
    if not pts:
        return np.zeros((0, 3), dtype=np.float64)
    return np.concatenate(pts, axis=0)


def _child_gun_hps(nodes, start_idx):
    """Collect all hp_w* hardpoints anywhere under start_idx."""
    out = []
    stack = list(nodes[start_idx].get('children') or [])
    seen = set()
    while stack:
        cur = stack.pop()
        if cur in seen:
            continue
        seen.add(cur)
        node = nodes[cur]
        nm = str(node.get('name', ''))
        if nm.startswith('hp_w'):
            out.append((cur, node))
        stack.extend(node.get('children') or [])
    return out


def _side_label(z_pos, eps):
    if z_pos < -eps:
        return 'P'
    if z_pos > eps:
        return 'S'
    return 'C'


def measure_turrets(g, blob, *, code='', cls='', fac='', entry=None, weapons=None, game_ship=None):
    """Measure all turning turrets and fixed T-slot organs in physical Godot board-world units.

    Descendant turret vertices are projected into each pivot's normalized local rotation retaining scale
    (never world AABB). Uses board_size.canonical_fit_box / canonical_fit_scale (including Glasswrights
    weapon_fit_bounds transformed X extent).
    """
    nodes = g.get('nodes') or []
    WM, parent = CE.world_matrices(g)
    fit_lo, fit_hi, used_wfb = board_size.canonical_fit_box(g, blob, fac=fac)
    extent_x = float(fit_hi[0] - fit_lo[0])
    k = board_size.canonical_fit_scale(extent_x, code=code, cls=cls, fac=fac, entry=entry)
    fit_center = (fit_lo + fit_hi) * 0.5
    side_eps = max(1e-4, 0.01 * max(extent_x, 1e-3))

    turret_ids = _turret_indices(nodes)
    turret_set = set(turret_ids)

    def owning_turret(idx):
        cur = parent.get(idx)
        seen = set()
        while cur is not None and cur not in seen:
            seen.add(cur)
            if cur in turret_set:
                return cur
            cur = parent.get(cur)
        return None

    turrets = []
    for idx in turret_ids:
        node = nodes[idx]
        nm = str(node.get('name', f'node_{idx}'))
        ex = node.get('extras') or {}
        M = WM[idx]
        p = M[:3, 3]
        cols = np.linalg.norm(M[:3, :3], axis=0)
        degenerate_frame = bool(np.any(cols < 1e-12) or not np.isfinite(cols).all())
        if degenerate_frame:
            R = np.eye(3, dtype=np.float64)
        else:
            R = M[:3, :3] / cols[None, :]

        up = R[:, 1]
        fwd = -R[:, 2]
        W = _descendant_mesh_vertices(g, blob, WM, idx)
        if len(W):
            # Project all descendant vertices into pivot's normalized local axes retaining scale.
            loc = (W - p) @ R
            span = (loc.max(axis=0) - loc.min(axis=0)) * k
            loc_W, loc_H, loc_L = float(span[0]), float(span[1]), float(span[2])
            y_top = float((W[:, 1].max() - fit_center[1]) * k)
            y_bot = float((W[:, 1].min() - fit_center[1]) * k)
            y_center = 0.5 * (y_top + y_bot)
        else:
            loc_L = loc_W = loc_H = 0.0
            y_top = y_bot = y_center = float((p[1] - fit_center[1]) * k)

        hps = _child_gun_hps(nodes, idx)
        hp_slot = hp_weapon = hp_arc = hp_socket = None
        for _, hn in hps:
            hex_ = hn.get('extras') or {}
            m = re.fullmatch(HP_CONTRACT.NAME_PATTERNS['gun'], str(hn.get('name', '')))
            if hp_slot is None:
                parsed_hp_slot = _parse_int_slot(hex_.get('slot'))
                if parsed_hp_slot is not None:
                    hp_slot = parsed_hp_slot
                elif m:
                    hp_slot = int(m.group(1))
            if hp_weapon is None:
                hp_weapon = hex_.get('weapon') or (m.group(2) if m else None)
            if hp_arc is None:
                hp_arc = hex_.get('arc') or (m.group(3) if m else None)
            if hp_socket is None and hex_.get('socket'):
                hp_socket = str(hex_['socket'])

        parsed_tur_slot = _parse_int_slot(ex.get('slot'))
        slot = parsed_tur_slot if parsed_tur_slot is not None else hp_slot
        weapon = ex.get('weapon') or hp_weapon or ''
        arc = ex.get('arc') or hp_arc
        if arc is None and weapons is not None and isinstance(slot, int) and 0 <= slot < len(weapons):
            arc = weapons[slot][1]
            if not weapon:
                weapon = weapons[slot][0]
        socket = str(ex.get('socket') or ex.get('id') or hp_socket or nm)
        side = _side_label(float(p[2] - fit_center[2]), side_eps)
        skin_flank = bool(ex.get('skin_bone')) and ex.get('skin_role') != 'weapon'
        fixed = is_fixed_t_organ(game_ship, weapon, extras=ex, has_pivot=True)

        horiz = math.hypot(float(fwd[0]), float(fwd[2]))
        aim_yaw = math.degrees(math.atan2(-float(fwd[2]), float(fwd[0]))) if horiz >= HORIZ_AIM_MIN else None
        raw_rest = ex.get('rest_yaw')
        rest_yaw = float(raw_rest) if isinstance(raw_rest, (int, float)) and not isinstance(raw_rest, bool) and math.isfinite(float(raw_rest)) else None

        up_y = float(up[1])
        dorsal = (up_y >= DORSAL_UP_MIN) and (y_top > 0.0)
        turrets.append(dict(
            node=nm,
            node_index=idx,
            socket=socket,
            slot=slot,
            weapon=str(weapon),
            arc=arc,
            side=side,
            key=(slot, socket, side),
            loc_L=loc_L,
            loc_W=loc_W,
            loc_H=loc_H,
            volume=loc_L * loc_W * loc_H,
            up_y=up_y,
            y_top=y_top,
            y_center=y_center,
            dorsal=dorsal,
            aim_yaw=aim_yaw,
            rest_yaw=rest_yaw,
            degenerate_frame=degenerate_frame,
            has_mesh=bool(len(W)),
            muzzle_count=len(hps),
            skin_flank=skin_flank,
            fixed=fixed,
        ))

    # Fixed T-slot organs: hp_w* muzzles for arc=='T' that sit outside any turret_<n> pivot.
    fixed_groups = {}
    for i, node in enumerate(nodes):
        nm = str(node.get('name', ''))
        if not nm.startswith('hp_w') or owning_turret(i) is not None:
            continue
        m = re.fullmatch(HP_CONTRACT.NAME_PATTERNS['gun'], nm)
        if not m:
            continue
        ex = node.get('extras') or {}
        parsed_slot = _parse_int_slot(ex.get('slot'))
        slot = parsed_slot if parsed_slot is not None else int(m.group(1))
        weapon = str(ex.get('weapon') or m.group(2))
        arc = str(ex.get('arc') or m.group(3))
        if arc != 'T':
            continue
        socket = str(ex.get('socket') or nm)
        M = WM[i]
        p = M[:3, 3]
        cols = np.linalg.norm(M[:3, :3], axis=0)
        R = M[:3, :3] / np.maximum(cols[None, :], 1e-12)
        # Fixed T organs face dorsally either via mount normal (+Y >= 0.45) or an upward-firing dorsal bore (-Z >= 0.45).
        fwd_y = float(-R[1, 2])
        up_y = fwd_y if fwd_y >= DORSAL_UP_MIN else float(R[1, 1])
        rad_board = float(ex.get('radius') or 0.0) * k
        y_pos = float((p[1] - fit_center[1]) * k)
        side = _side_label(float(p[2] - fit_center[2]), side_eps)
        gkey = (slot, socket, side)
        grp = fixed_groups.setdefault(gkey, dict(
            slot=slot, weapon=weapon, arc=arc, socket=socket, side=side, key=gkey,
            muzzles=[], ys=[], up_ys=[], radii=[], mesh_nodes=[],
        ))
        grp['muzzles'].append(nm)
        grp['ys'].append(y_pos)
        grp['up_ys'].append(up_y)
        grp['radii'].append(rad_board)

    # Check if any fixed organ has a dedicated non-turret mesh node tagged with extras.fixed / extras.socket.
    for i, node in enumerate(nodes):
        if 'mesh' not in node or i in turret_set or owning_turret(i) is not None:
            continue
        ex = node.get('extras') or {}
        if not (ex.get('fixed') or ex.get('mount') in ('fixed', 'fixed organ')):
            continue
        sock = str(ex.get('socket') or ex.get('id') or '')
        sl = _parse_int_slot(ex.get('slot'))
        for grp in fixed_groups.values():
            if (sock and sock == grp['socket']) or (sl is not None and sl == grp['slot']):
                grp['mesh_nodes'].append(i)

    fixed_organs = []
    for gkey, grp in sorted(fixed_groups.items()):
        pts = []
        for ni in grp['mesh_nodes']:
            v = _descendant_mesh_vertices(g, blob, WM, ni)
            if len(v):
                pts.append(v)
        if pts:
            W = np.concatenate(pts, axis=0)
            ni0 = grp['mesh_nodes'][0]
            M0 = WM[ni0]
            cols0 = np.linalg.norm(M0[:3, :3], axis=0)
            R0 = M0[:3, :3] / np.maximum(cols0[None, :], 1e-12)
            loc = (W - M0[:3, 3]) @ R0
            span = (loc.max(axis=0) - loc.min(axis=0)) * k
            loc_W, loc_H, loc_L = float(span[0]), float(span[1]), float(span[2])
            y_top = float((W[:, 1].max() - fit_center[1]) * k)
            has_own_mesh = True
        else:
            loc_L = loc_W = loc_H = None
            max_r = max(grp['radii']) if grp['radii'] else 0.0
            y_top = max(grp['ys']) + max_r
            has_own_mesh = False
        up_y = max(grp['up_ys']) if grp['up_ys'] else 0.0
        # Fixed T organs (e.g. Chorus dorsal throat/mane) require dorsal hemisphere and >= 0.45 dorsal alignment.
        dorsal = (y_top > 0.0) and (up_y >= DORSAL_UP_MIN)
        fixed_organs.append(dict(
            slot=grp['slot'],
            weapon=grp['weapon'],
            arc=grp['arc'],
            socket=grp['socket'],
            side=grp['side'],
            key=gkey,
            muzzles=grp['muzzles'],
            max_radius_board=max(grp['radii']) if grp['radii'] else 0.0,
            has_own_mesh=has_own_mesh,
            loc_L=loc_L,
            loc_W=loc_W,
            loc_H=loc_H,
            up_y=up_y,
            y_top=y_top,
            dorsal=dorsal,
            fixed=True,
        ))

    return dict(
        scale=float(k),
        extent_x=extent_x,
        fit_box=(fit_lo.tolist(), fit_hi.tolist()),
        fit_center=fit_center.tolist(),
        used_weapon_fit_bounds=used_wfb,
        turrets=turrets,
        fixed_organs=fixed_organs,
    )


def audit_glb(glb_path, *, ship_json=None, game_ship=None, code=None, cls=None, fac=None,
              entry=None, manifest=None, waivers=None, as_of=None):
    """Audit one GLB against board-world turret envelopes, pivot frame contract, and dorsal visibility."""
    path = Path(glb_path)
    g, blob = read_glb(str(path))
    if not isinstance(g, dict):
        raise ValueError(f'{path}: missing GLB JSON chunk')
    code = code or path.stem
    local_entry = path.parent / 'manifest_entry.json'
    if entry is None and local_entry.is_file():
        entry = json.loads(local_entry.read_text(encoding='utf-8-sig'))
    code, game_ship, cls, fac, weapons, eff_entry = resolve_ship_meta(
        code, g=g, ship_json=ship_json, game_ship=game_ship, cls=cls, fac=fac, entry=entry, manifest=manifest,
    )
    if waivers is None:
        waivers = load_waivers()

    # Fail closed if the ship's rules weapons list or hull class cannot be resolved.
    # Only explicitly recognized zero-weapon station/beacon/transport props bypass HULLS weapons.
    is_zero_weapon_exempt = (
        code in ZERO_WEAPON_EXEMPT_CODES
        and (not game_ship or game_ship in gamedata.OBJECTIVES)
    )
    cls_norm = str(cls or '').strip()
    cls_valid = (
        cls_norm in KNOWN_HULL_CLASSES
        or (is_zero_weapon_exempt and cls_norm.lower() in EXEMPT_NON_COMBAT_CLASSES)
    )
    resolution_failures = []
    if weapons is None:
        resolution_failures.append(
            f'R0_UNRESOLVED_SHIP {code}: cannot resolve Godot tables.json weapons list '
            f'(game_ship={game_ship!r}); refusing to pass unmapped ship'
        )
    if not cls_valid:
        resolution_failures.append(
            f'R0_UNRESOLVED_SHIP {code}: cannot resolve known hull class '
            f'(cls={cls_norm!r}, game_ship={game_ship!r}); refusing to guess envelope'
        )
    if resolution_failures:
        return dict(
            code=code,
            game_ship=game_ship,
            cls=cls,
            faction=fac,
            ok=False,
            scale=None,
            used_weapon_fit_bounds=False,
            turrets=[],
            fixed_organs=[],
            waivers_applied=[],
            notes=[],
            failures=resolution_failures,
        )

    measured = measure_turrets(
        g, blob, code=code, cls=cls, fac=fac, entry=eff_entry, weapons=weapons, game_ship=game_ship,
    )
    failures = []
    notes = []
    waivers_applied = []

    turrets = measured['turrets']
    fixed_organs = measured['fixed_organs']

    # R1: T-slot parity when rules weapons list is known.
    if weapons is not None:
        t_slots = [(i, wk) for i, (wk, arc) in enumerate(weapons) if arc == 'T']
        for slot, wk in t_slots:
            t_for = [t for t in turrets if t['slot'] == slot]
            f_for = [f for f in fixed_organs if f['slot'] == slot]
            if not t_for and not f_for:
                failures.append(f'R1_SLOT_PARITY slot {slot} ({wk} T): no turret or fixed organ found')
        for t in turrets:
            if t['slot'] is None or (isinstance(t['slot'], int) and t['slot'] < 0):
                failures.append(f'R1_SLOT_PARITY {t["node"]}: untagged turret slot {t["slot"]!r}')
        if not t_slots:
            allowed_turning = {
                i for i, (wk, arc) in enumerate(weapons)
                if arc in ('F', 'P', 'S') and wk in ('hturbo', 'turbo', 'scatter', 'battery', 'hbattery', 'turret', 'gauss', 'pulsar', 'autocannon', 'laser', 'flak', 'doom')
            }
            for t in turrets:
                if t['slot'] not in allowed_turning:
                    failures.append(f'R1_SLOT_PARITY {t["node"]}: unexpected turret on slot {t["slot"]} with 0 T-slots')
            for f in fixed_organs:
                failures.append(f'R1_SLOT_PARITY {f["socket"]}: unexpected fixed T organ on slot {f["slot"]} with 0 T-slots')

    # R3 (pivot frame) & R4 (board-world envelope) on every turret node.
    for t in turrets:
        if not t['has_mesh']:
            failures.append(f'R4_BOARD_ENVELOPE {t["node"]}: turret has no descendant mesh vertices')
            continue
        if t['degenerate_frame']:
            failures.append(f'R3_TURRET_FRAME {t["node"]}: degenerate pivot transform (zero scale axis)')
        elif not t['fixed'] and not t['skin_flank']:
            # Turning mounts with defined rest_yaw must align wrapped projected -Z aim within <= 2.0 deg.
            if t['rest_yaw'] is not None:
                if t['aim_yaw'] is None:
                    failures.append(f'R3_TURRET_FRAME {t["node"]}: undefined horizontal yaw frame (-Z is vertical)')
                else:
                    delta = abs(wrap_deg(t['aim_yaw'] - t['rest_yaw']))
                    if delta > REST_YAW_TOL_DEG:
                        failures.append(
                            f'R3_TURRET_FRAME {t["node"]}: projected -Z aim {t["aim_yaw"]:+.2f} deg differs '
                            f'from rest_yaw {t["rest_yaw"]:+.2f} deg by {delta:.2f} deg (limit {REST_YAW_TOL_DEG:.1f} deg)'
                        )
                if abs(wrap_deg(t['rest_yaw'])) > AFT_REST_YAW_MAX_DEG:
                    failures.append(
                        f'R3_TURRET_FRAME {t["node"]}: rests aimed aft (rest_yaw={t["rest_yaw"]:+.1f} deg, '
                        f'limit +-{AFT_REST_YAW_MAX_DEG:.0f} deg)'
                    )

        if cls_norm in KNOWN_HULL_CLASSES or t['skin_flank']:
            env_name, env_fails, wnote = check_board_envelope(
                (t['loc_L'], t['loc_W'], t['loc_H']),
                fac, cls, t['weapon'],
                code=code, socket=t['socket'], slot=t['slot'],
                skin_flank=t['skin_flank'], waivers=waivers, as_of=as_of,
            )
            t['envelope'] = env_name
            failures.extend(env_fails)
            if wnote:
                waivers_applied.append(wnote)

    # Fixed T-slot organs: exempt from pivot frame checks (R3), still sized (R4) and visibility-checked (R2).
    for org in fixed_organs:
        if cls == 'Squadron' and org['weapon'] in CRAFT_FIXED_WEAPONS:
            notes.append(f'fixed craft weapon {org["socket"]} ({org["weapon"]} T): craft turns onto target')
            continue
        if cls_norm not in KNOWN_HULL_CLASSES:
            continue
        env_name, (lmin, lmax, wmin, wmax, hmin, hmax) = envelope_for(fac, cls, org['weapon'])
        org['envelope'] = env_name
        if org['has_own_mesh']:
            _, env_fails, wnote = check_board_envelope(
                (org['loc_L'], org['loc_W'], org['loc_H']),
                fac, cls, org['weapon'],
                code=code, socket=org['socket'], slot=org['slot'],
                waivers=waivers, as_of=as_of,
            )
            failures.extend(env_fails)
            if wnote:
                waivers_applied.append(wnote)
        else:
            # Hull-merged fixed T organ: verify muzzle bore diameter fits within physical envelope.
            diam = 2.0 * float(org['max_radius_board'])
            if diam <= 0.0:
                failures.append(f'R4_BOARD_ENVELOPE({env_name}) {org["socket"]} ({org["weapon"]} fixed T): missing positive muzzle radius')
            elif diam > wmax:
                failures.append(
                    f'R4_BOARD_ENVELOPE({env_name}) {org["socket"]} ({org["weapon"]} fixed T): '
                    f'muzzle diameter {diam:.3f}u exceeds max width {wmax:.3f}u'
                )

    # R2_DORSAL_VISIBILITY: >= 1 dorsal mount (up.y >= 0.45 and y_top > 0) per T-slot unless explicitly waived.
    t_slot_ids = set()
    if weapons is not None:
        t_slot_ids.update(i for i, (_, arc) in enumerate(weapons) if arc == 'T')
    t_slot_ids.update(t['slot'] for t in turrets if t['arc'] == 'T' and t['slot'] is not None)
    t_slot_ids.update(f['slot'] for f in fixed_organs if f['arc'] == 'T' and f['slot'] is not None)

    for slot in sorted(t_slot_ids):
        slot_turrets = [t for t in turrets if t['slot'] == slot]
        slot_fixed = [f for f in fixed_organs if f['slot'] == slot]
        # Craft bombers/spores turn the whole craft onto target.
        if cls == 'Squadron' and slot_fixed and not slot_turrets and all(f['weapon'] in CRAFT_FIXED_WEAPONS for f in slot_fixed):
            continue
        if any(t['dorsal'] for t in slot_turrets) or any(f['dorsal'] for f in slot_fixed):
            continue
        if not slot_turrets and not slot_fixed:
            continue
        # No dorsal mount on this T-slot: every ventral mount must have an explicit dated waiver AND stay within pinned size.
        all_waived = True
        for t in slot_turrets:
            hit = find_socket_waiver(waivers, code, 'ventral', t['socket'], slot, t['weapon'], as_of=as_of)
            if hit is None:
                all_waived = False
                failures.append(
                    f'R2_DORSAL_VISIBILITY slot {slot} ({t["weapon"]} T) {t["socket"]}: '
                    f'0 dorsal mounts (up.y={t["up_y"]:+.2f}, y_top={t["y_top"]:+.2f}u); no valid ventral waiver'
                )
            else:
                spec = hit['spec']
                over = []
                for axis, val, cap in (('L', t['loc_L'], spec['max_L']), ('W', t['loc_W'], spec['max_W']), ('H', t['loc_H'], spec['max_H'])):
                    if val > cap + 1e-6:
                        over.append(f'{axis}={val:.3f}u > waived max {cap:.3f}u')
                if over:
                    all_waived = False
                    failures.append(
                        f'R2_DORSAL_VISIBILITY slot {slot} ({t["weapon"]} T) {t["socket"]}: '
                        f'ventral waiver exceeded ({", ".join(over)})'
                    )
                else:
                    w = hit['waiver']
                    waivers_applied.append(
                        f'{code} {t["socket"]} ({t["weapon"]} T): waived grandfathered ventral baseline '
                        f'({_waiver_date_text(w)}, issue #{w.get("issue")})'
                    )
        for f in slot_fixed:
            hit = find_socket_waiver(waivers, code, 'ventral', f['socket'], slot, f['weapon'], as_of=as_of)
            if hit is None:
                all_waived = False
                failures.append(
                    f'R2_DORSAL_VISIBILITY slot {slot} ({f["weapon"]} T fixed organ) {f["socket"]}: '
                    f'not dorsally visible (up.y={f["up_y"]:+.2f}, y_top={f["y_top"]:+.2f}u)'
                )
            else:
                w = hit['waiver']
                waivers_applied.append(
                    f'{code} {f["socket"]} ({f["weapon"]} T fixed): waived grandfathered ventral baseline '
                    f'({_waiver_date_text(w)}, issue #{w.get("issue")})'
                )
        if not all_waived:
            notes.append(f'slot {slot} failed dorsal visibility')

    return dict(
        code=code,
        game_ship=game_ship,
        cls=cls,
        faction=fac,
        ok=not failures,
        scale=measured['scale'],
        used_weapon_fit_bounds=measured['used_weapon_fit_bounds'],
        turrets=turrets,
        fixed_organs=fixed_organs,
        waivers_applied=waivers_applied,
        notes=notes,
        failures=failures,
    )


def scan_beam_pct_rules(paths):
    """Static check rejecting forbidden % of beam turret rules (beam_pct / percent_beam / width_pct_beam) in Python code."""
    files = []
    for raw in paths:
        p = Path(raw)
        if p.is_dir():
            files.extend(sorted(p.rglob('*.py')))
        elif p.is_file():
            files.append(p)
        else:
            raise FileNotFoundError(f'beam_pct scan target not found: {p}')

    violations = []
    for path in files:
        text = path.read_text(encoding='utf-8-sig', errors='replace')
        try:
            tokens = list(tokenize.generate_tokens(io.StringIO(text).readline))
        except tokenize.TokenError:
            continue
        prev_type = tokenize.NEWLINE
        for tok in tokens:
            if tok.type in (tokenize.COMMENT, tokenize.NL, tokenize.NEWLINE, tokenize.INDENT, tokenize.DEDENT, tokenize.ENDMARKER):
                if tok.type in (tokenize.NEWLINE, tokenize.INDENT, tokenize.DEDENT):
                    prev_type = tok.type
                continue
            # Ignore standalone docstring literals (a STRING starting a statement).
            if tok.type == tokenize.STRING and prev_type in (tokenize.NEWLINE, tokenize.INDENT, tokenize.DEDENT):
                prev_type = tok.type
                continue
            if tok.type in (tokenize.NAME, tokenize.STRING):
                m = FORBIDDEN_BEAM_PCT_PAT.search(tok.string)
                if m:
                    violations.append(
                        f'{path}:{tok.start[0]}: forbidden % of beam turret rule ({m.group(0)})'
                    )
            prev_type = tok.type
    return violations


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('ships', nargs='*', help='ship .glb paths, export folders, or codes under --root')
    parser.add_argument('--root', type=Path, help='ships root folder for --fleet or bare codes')
    parser.add_argument('--fleet', action='store_true', help='audit every CODE/CODE.glb under --root')
    parser.add_argument('--manifest', type=Path, help='manifest.json path')
    parser.add_argument('--ship-json', type=Path, help='optional recipe ship JSON (single ship mode)')
    parser.add_argument('--game-ship', help='optional Godot tables.json ship id override')
    parser.add_argument('--cls', help='optional hull class override')
    parser.add_argument('--faction', help='optional faction override')
    parser.add_argument('--waivers', type=Path, default=DEFAULT_WAIVERS, help='turret_waivers.json path')
    parser.add_argument('--as-of', help='ISO date YYYY-MM-DD for waiver expiration checks')
    parser.add_argument('--scan-beam-pct', nargs='+', type=Path, help='static check Python files/dirs for % of beam caps')
    parser.add_argument('--json', action='store_true', help='emit JSON report on stdout')
    args = parser.parse_args(argv)

    if not args.ships and not args.fleet and not args.scan_beam_pct:
        parser.error('give ships, --fleet, or --scan-beam-pct')
    if args.fleet and not args.root:
        parser.error('--fleet requires --root')

    as_of = None
    if args.as_of:
        try:
            as_of = _parse_iso_date(args.as_of, '--as-of')
        except ValueError as exc:
            parser.error(str(exc))

    try:
        waivers = load_waivers(args.waivers) if args.waivers and args.waivers.exists() else []
    except (OSError, ValueError) as exc:
        print(f'ERROR loading waivers: {exc}', file=sys.stderr)
        return 2

    manifest = None
    mpath = args.manifest or (args.root / 'manifest.json' if args.root and (args.root / 'manifest.json').is_file() else None)
    if mpath is None and GODOT_MANIFEST.is_file():
        mpath = GODOT_MANIFEST
    if mpath is not None:
        try:
            manifest = json.loads(mpath.read_text(encoding='utf-8-sig'))
        except (OSError, ValueError) as exc:
            print(f'ERROR loading manifest {mpath}: {exc}', file=sys.stderr)
            return 2

    paths = []
    fleet_errors = []
    rc = 0
    if args.fleet:
        if not args.root.is_dir():
            fleet_errors.append(f'--fleet --root does not exist or is not a directory: {args.root}')
            rc = max(rc, 1)
        else:
            fleet_paths = sorted(p for p in args.root.glob('*/*.glb') if p.stem == p.parent.name)
            if not fleet_paths:
                fleet_errors.append(f'--fleet found 0 matching CODE/CODE.glb ships under {args.root}')
                rc = max(rc, 1)
            else:
                paths.extend(fleet_paths)
    for item in args.ships:
        p = Path(item)
        if p.is_dir():
            p = p / (p.name + '.glb')
        elif p.suffix.lower() != '.glb' and args.root:
            p = args.root / item / (item + '.glb')
        paths.append(p)

    reports = []
    for p in paths:
        try:
            rep = audit_glb(
                p,
                ship_json=args.ship_json,
                game_ship=args.game_ship,
                cls=args.cls,
                fac=args.faction,
                manifest=manifest,
                waivers=waivers,
                as_of=as_of,
            )
        except (OSError, ValueError, KeyError, IndexError, TypeError, struct.error, np.linalg.LinAlgError) as exc:
            rep = dict(code=p.stem, ok=False, failures=[f'input error: {exc}'], turrets=[], fixed_organs=[])
            rc = max(rc, 1)
        reports.append(rep)
        if not rep['ok']:
            rc = max(rc, 1)

    beam_violations = []
    if args.scan_beam_pct:
        try:
            beam_violations = scan_beam_pct_rules(args.scan_beam_pct)
        except OSError as exc:
            print(f'ERROR scanning beam_pct: {exc}', file=sys.stderr)
            return 2
        if beam_violations:
            rc = max(rc, 1)

    for rep in reports:
        status = 'PASS' if rep['ok'] else 'FAIL'
        print(
            f"[{status}] {rep['code']:16} ({rep.get('cls', ''):17} / {rep.get('faction', ''):10}) "
            f"turrets={len(rep['turrets'])} fixed_T={len(rep['fixed_organs'])}",
            file=sys.stderr,
        )
        for wnote in rep.get('waivers_applied') or []:
            print(f'  WAIVED: {wnote}', file=sys.stderr)
        for fail in rep['failures']:
            print(f'  FAIL: {fail}', file=sys.stderr)
    for err in fleet_errors:
        print(f'FAIL: {err}', file=sys.stderr)
    for v in beam_violations:
        print(f'  FAIL: {v}', file=sys.stderr)

    if args.json:
        out = dict(
            ok=(rc == 0),
            ships=reports,
            beam_pct_violations=beam_violations,
        )
        if fleet_errors:
            out['errors'] = fleet_errors
        print(json.dumps(out, indent=2, allow_nan=False))
    return rc


if __name__ == '__main__':
    sys.exit(main())
