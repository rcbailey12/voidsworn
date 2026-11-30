# Ship exteriors Wave 0 item 1 (issue 2405; plan contrib/opus/plans/ship_exteriors_plan.md): the active-asset ledger.
# One row per hull the game resolves (primary hulls, named variants, flagship hi models, strike craft, fallbacks and board
# props), read from the same tables the game reads: godot/render/hull_table.gd (AI_HULLS, HI_FILES), godot/assets/ships/
# a4_props.gd (the station files, the beacon, the derelict HULKS) and godot/assets/ships/manifest.json (variants and craft by
# their rows; render/squadron_wing.gd picks a craft by its faction and wing_role, two rows on one pair fall back to the
# procedural craft). Each row carries its source pin (the commit the installed build was made at, from the fleet list's
# "glb <sha>, built at <commit>" notes), its glb hash in the repo manifest and on the PC, its Godot cache hashes
# (gen/ships, gen/damage, gen/wreck scenes), its map roles and their format, its size, and a fate column for the Board.
#
# The PC columns come from the read-only inventory tools/pc/asset_inventory.bat writes (inventory.json). Without it the
# ledger still prints, with every PC column "unknown" and each map's format read from its file name only.
# Map formats are read with the lossless gate's own reader (tools/recipe/lossless_maps.py: sniff, image_roles), never forked.
# Fates the Board has set live in asset_ledger_fates.json (repaint, re-export, replaced, kept on purpose), so a rebuilt
# ledger keeps them. Standard library only.
#
# usage: python asset_ledger.py [--pc inventory.json] [--json ledger.json] [--repo ROOT]   print the ledger (Markdown)
#        python asset_ledger.py --selftest                                                 the fixture test (CI row)
import json, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import lossless_maps as LM  # noqa: E402  (the 2391 gate's reader)

FATES = ('repaint', 're-export', 'replaced', 'kept on purpose')
UNKNOWN = 'unknown'
CACHE = (('ships', 'gen/ships/{c}.scn'), ('damage', 'gen/damage/{c}_damage.scn'), ('wreck', 'gen/wreck/{c}_wreck.scn'))
MAP_EXT = ('.png', '.jpg', '.jpeg', '.webp', '.ktx2')


# ---------- reading the game's own tables ----------

def gd_dict(text, name):
    """the {...} literal after `const NAME :=` in a GDScript file, as a Python dict (string keys, string or list values)"""
    m = re.search(r'const\s+' + re.escape(name) + r'\s*:=\s*\{', text)
    if not m:
        raise ValueError(f'no const {name} in the GDScript table')
    i, depth = m.end() - 1, 0
    for j in range(i, len(text)):
        depth += {'{': 1, '}': -1}.get(text[j], 0)
        if depth == 0:
            body = text[i:j + 1]; break
    else:
        raise ValueError(f'const {name} never closes')
    body = re.sub(r'#[^\n]*', '', body)
    body = re.sub(r',\s*([}\]])', r'\1', body)
    try:
        return json.loads(body)
    except ValueError as e:
        raise ValueError(f'const {name} is not a plain string table: {e}')


def gd_str(text, name):
    m = re.search(r'const\s+' + re.escape(name) + r'\s*:=\s*"([^"]*)"', text)
    return m.group(1) if m else None


def res_code(res):
    """res://gen/ships/station_T2.scn -> station_T2"""
    return os.path.splitext(os.path.basename(res))[0]


def read_tables(root):
    rd = lambda *p: open(os.path.join(root, *p), encoding='utf-8').read()
    ht, a4 = rd('godot', 'render', 'hull_table.gd'), rd('godot', 'assets', 'ships', 'a4_props.gd')
    props = []
    for const, why in (('T2_PATH', 'station T2 (big station cluster)'), ('T2_DEBRIS_PATH', 'station T2 debris'),
                       ('OUTPOST_PATH', 'station outpost (small clusters and holes; T2 stands in until installed)')):
        p = gd_str(a4, const)
        if p: props.append((res_code(p), why))
    m = re.search(r'const\s+STATION_KINDS\s*:=\s*\{(.*?)\n\}', a4, re.S)    # its values hold Color(), so read the scenes only
    for kind, scene in re.findall(r'"(\w+)"\s*:\s*\{\s*"scene"\s*:\s*"([^"]+)"', m.group(1) if m else ''):
        props.append((res_code(scene), f'station kind {kind} (T2 stands in until installed)'))
    fleet = {}
    fp = os.path.join(root, 'docs', 'ship_pipeline', 'fleet.json')
    if os.path.exists(fp):
        fleet = json.load(open(fp, encoding='utf-8'))
    return dict(ai=gd_dict(ht, 'AI_HULLS'), hi=gd_dict(ht, 'HI_FILES'), hulks=gd_dict(a4, 'HULKS'),
                beacon=gd_str(a4, 'BEACON_CODE'), props=props, fleet=fleet,
                manifest=json.load(open(os.path.join(root, 'godot', 'assets', 'ships', 'manifest.json'), encoding='utf-8')))


def fleet_pins(fleet):
    """{glb sha prefix: built-at commit} from the fleet list's 'glb 0ceef908, built at c73ca1a7' notes"""
    pins = {}
    for group in ('slots', 'other'):
        g = fleet.get(group) or {}
        for v in (g.values() if isinstance(g, dict) else g):
            text = json.dumps(v)
            for g, c in re.findall(r'glb ([0-9a-f]{8,64}), built at ([0-9a-f]{7,40})', text):
                pins[g[:8]] = c
    return pins


# ---------- what the game resolves ----------

def resolve(t):
    """[(code, kind, used_as)] in a stable order; a code used several ways is one row with every use listed"""
    rows, order = {}, []
    def add(code, kind, use):
        if code not in rows:
            rows[code] = [kind, []]; order.append(code)
        elif kind in ('primary', 'variant', 'craft') and rows[code][0] not in ('primary', 'variant', 'craft'):
            rows[code][0] = kind
        if use not in rows[code][1]: rows[code][1].append(use)
    ships = t['manifest'].get('ships', {})
    for key, code in t['ai'].items():
        fac, cls = key.split('|', 1)
        if fac == 'craft':
            add(code, 'fallback', f'legacy {cls} (hull_table craft|{cls})')
        elif fac == 'obj':
            add(code, 'fallback' if cls == 'station' else 'prop',
                'station fallback when T2 is not built' if cls == 'station' else f'objective {cls}')
        else:
            add(code, 'primary', key)
    for code, files in t['hi'].items():
        add(code + ' (hi)', 'hi', f'max-detail flagship model of {code} ({", ".join(files)})')
    craft_pairs = {}
    for code, s in ships.items():
        if s.get('cls') == 'Squadron' and s.get('wing_role'):
            craft_pairs.setdefault(f'{s.get("faction", "")}|{s["wing_role"]}', []).append(code)
    for pair, codes in craft_pairs.items():
        for code in codes:
            add(code, 'craft', f'strike craft {pair}' if len(codes) == 1 else
                f'NOT DRAWN: {pair} has {len(codes)} rows, so the game falls back to the procedural craft')
    used = set(rows)
    for code, s in ships.items():
        if code not in used and s.get('game_ship') and not code[:1].isupper():
            add(code, 'variant', f'named variant {s["game_ship"]} (unit tpl)')
    if t['beacon']:
        add(t['beacon'], 'prop', 'relay beacon (Hold battles)')
    for fac, codes in t['hulks'].items():
        for code in codes:
            add(code, 'prop', f'derelict hulk ({fac})')
    for code, why in t['props']:
        add(code, 'prop', why)
    for code in ships:
        if code not in rows:
            add(code, 'unresolved', 'in the repo manifest, but no table resolves it')
    return [(c, rows[c][0], rows[c][1]) for c in order]


# ---------- the PC inventory (tools/pc/asset_inventory.ps1) ----------

def load_pc(path):
    """{relative path with / : entry} from inventory.json, or None without one"""
    if not path:
        return None
    inv = json.load(open(path, encoding='utf-8-sig'))
    out = {}
    for e in inv.get('files', []):
        out[e['path'].replace('\\', '/')] = e
    return dict(files=out, root=inv.get('root', ''), made=inv.get('made', ''), gen_manifest=inv.get('gen_manifest'))


def head_bytes(hexstr):
    return bytes.fromhex(hexstr) if hexstr else b''


def role_of(name, code):
    """hull base, parts normal, inside panels orm ... from a map's file name (the manifest carries names, not roles)"""
    stem = os.path.splitext(name)[0]
    if stem.startswith(code + '_'): stem = stem[len(code) + 1:]
    part = stem.split('_')
    kind = {'emissive': 'emission'}.get(part[-1], part[-1])
    kind = kind if kind in ('base', 'normal', 'orm', 'emission') else 'map'
    where = 'parts' if 'parts' in part else 'inside' if 'inside' in part else 'glow' if 'glow' in part else 'hull'
    return f'{where} {kind}'


def ledger_row(code, kind, uses, t, pc, pins, fates):
    base = code.replace(' (hi)', '')
    ships = t['manifest'].get('ships', {})
    s = ships.get(base) if kind != 'hi' else None
    files = (s or {}).get('files') or {}
    glb_name = f'{base}.glb'
    repo_glb = (files.get(glb_name) or {}).get('sha256', '')
    folder = ((s or {}).get('pc_path') or f'assets/ships/{base}/').replace('\\', '/')
    folder = folder[folder.find('assets/ships/'):] if 'assets/ships/' in folder else f'assets/ships/{base}/'
    row = dict(code=code, kind=kind, used_as=uses, in_manifest=bool(s), source_pin=UNKNOWN,
               glb_repo=repo_glb[:8] or 'not in manifest',
               glb_pc=UNKNOWN, cache={k: UNKNOWN for k, _ in CACHE}, maps=[], lossy=[], unchecked=[], bytes_repo=0, bytes_pc=None,
               fate=fates.get(code, ''))
    row['bytes_repo'] = sum(int(v.get('bytes') or 0) for v in files.values())
    if repo_glb[:8] in pins: row['source_pin'] = pins[repo_glb[:8]]
    for name, v in sorted(files.items()):
        if name.lower().endswith(MAP_EXT):
            fmt = 'PNG' if name.lower().endswith('.png') else 'JPEG' if name.lower().endswith(('.jpg', '.jpeg')) else name.rsplit('.', 1)[-1].upper()
            row['maps'].append(dict(file=name, role=role_of(name, base), format=fmt, bytes=int(v.get('bytes') or 0), read='name'))
    if pc is None:
        return row
    f = pc['files']
    if kind == 'hi':
        hits = sorted(p for p in f if p.endswith('.glb') and '/hi/' in p.lower() and os.path.basename(p).startswith(base))
        row['glb_pc'] = ', '.join(f[p]['sha256'][:8] for p in hits) if hits else 'missing'
        row['bytes_pc'] = sum(f[p]['bytes'] for p in hits)
        res = str((((pc.get('gen_manifest') or {}).get('hi') or {}).get(base) or {}).get('res', ''))
        rp = res.replace('res://', '')
        row['cache'] = dict(ships=(f[rp]['sha256'][:8] if rp in f else 'missing') if rp else 'not in gen manifest', damage='n/a', wreck='n/a')
        row['unchecked'].append('hi glb maps not read')      # Artoo on PR 2406: an unread row never prints "none"
        return row
    for k, pat in CACHE:
        p = pat.format(c=base)
        row['cache'][k] = f[p]['sha256'][:8] if p in f else 'missing'
    gp = folder + glb_name
    if gp in f:
        row['glb_pc'] = f[gp]['sha256'][:8]
        if repo_glb and f[gp]['sha256'] != repo_glb:
            # Artoo on PR 2406: the PC glb is another build, so the repo build's pin does not describe it
            row['glb_pc'] += ' (differs from repo)'
            row['source_pin'] = pins.get(f[gp]['sha256'][:8], UNKNOWN + ' (PC glb is not the repo build)')
        elif row['source_pin'] == UNKNOWN and f[gp]['sha256'][:8] in pins: row['source_pin'] = pins[f[gp]['sha256'][:8]]
    else:
        row['glb_pc'] = 'missing'
        row['unchecked'].append('glb missing on the PC')
    here = sorted(p for p in f if p.startswith(folder) and '/' not in p[len(folder):])
    row['bytes_pc'] = sum(f[p]['bytes'] for p in here) if here else 0
    roles = {}
    g = (f.get(gp) or {}).get('gltf')
    if g and 'error' in g:
        row['unchecked'].append('glb materials unreadable: ' + str(g['error'])); g = None
    elif gp in f and not g:
        row['unchecked'].append('glb materials not listed, judged by file name')
    if g:
        for i, rs in LM.image_roles(g).items():
            im = g.get('images', [])[i]
            roles[im.get('uri') or f'image {i} embedded'] = (rs, im.get('head', ''))
    maps = []
    for p in here:
        if not p.lower().endswith(MAP_EXT): continue
        name = os.path.basename(p)
        if not f[p].get('head'):
            row['unchecked'].append(f'{name} unreadable on the PC')
        fmt, ok = LM.sniff(head_bytes(f[p].get('head', '')))
        if fmt == LM.WEBP_UNREAD: row['unchecked'].append(f'{name} WebP, image chunk not in the listed bytes')
        rs = roles.get(name, (None, ''))[0]
        role = ('/'.join(sorted(rs)) + ' (from glb)') if rs else role_of(name, base) + (' (not used by the glb)' if g else ' (by name)')
        maps.append(dict(file=name, role=role, format=fmt, bytes=f[p]['bytes'], read='bytes', lossless=ok, glb_role=sorted(rs or [])))
        if not ok and fmt != LM.WEBP_UNREAD and (rs or (not g and re.search(r'_(normal|orm)\.\w+$', name))):
            row['lossy'].append(name)
    for label, (rs, hx) in roles.items():
        if label.startswith('image '):      # embedded in the glb's own buffer: its first bytes come with the inventory
            fmt, ok = LM.sniff(head_bytes(hx))
            maps.append(dict(file=label, role='/'.join(sorted(rs)) + ' (from glb)', format=fmt, bytes=0, read='bytes', lossless=ok))
            if fmt == LM.WEBP_UNREAD: row['unchecked'].append(f'{label} WebP, image chunk not in the listed bytes')
            elif not ok: row['lossy'].append(label)
    on_pc = {os.path.basename(p) for p in here}
    for label, (rs, _) in roles.items():
        if not label.startswith('image ') and os.path.basename(label) not in on_pc:
            row['unchecked'].append(f'{label} used by the glb but not in the PC listing')
    row['maps'] = maps or row['maps']
    return row


def build(root, pc_path=None):
    t = read_tables(root)
    pc = load_pc(pc_path)
    pins = fleet_pins(t['fleet'])
    fp = os.path.join(root, 'tools', 'recipe', 'asset_ledger_fates.json')
    fates = json.load(open(fp, encoding='utf-8')).get('fates', {}) if os.path.exists(fp) else {}
    bad = [f'{c}: fate {v!r} is not one of {", ".join(FATES)}' for c, v in fates.items() if v.split(':')[0].strip() not in FATES]
    rows = [ledger_row(c, k, u, t, pc, pins, fates) for c, k, u in resolve(t)]
    extra = []
    if pc is not None:
        known = {r['code'].replace(' (hi)', '') for r in rows}
        for p in sorted(pc['files']):
            if p.endswith('.glb') and p.startswith('assets/ships/'):
                c = p.split('/')[2]
                if c not in known and c != 'hi': extra.append(p)
    return dict(rows=rows, problems=bad, pc_only=extra, pc=None if pc is None else dict(root=pc['root'], made=pc['made']))


def mb(n):
    return UNKNOWN if n is None else f'{n / 1e6:.1f} MB'


def markdown(led):
    out = []
    pc = led['pc']
    out.append('# Active-asset ledger (issue 2405)')
    out.append('')
    out.append(f'PC inventory: {pc["root"]} listed {pc["made"]}. Map roles marked "from glb" are read from the glb\'s materials, '
               'formats from each file\'s first bytes (tools/recipe/lossless_maps.py).' if pc else
               'PC inventory: none given, so every PC column is unknown and map roles and formats are read from the repo manifest\'s '
               'file names only (a JPEG renamed .png is not caught until the PC listing is read).')
    out.append('')
    out.append('| Code | Kind | Used as | Source pin | glb (repo) | glb (PC) | Cache ships / damage / wreck | Maps (role: format) | Lossy normal or ORM | Size repo / PC | Fate |')
    out.append('|---|---|---|---|---|---|---|---|---|---|---|')
    for r in led['rows']:
        counts = {}
        for m in r['maps']:
            k = f'{m["role"]} {m["format"]}'; counts[k] = counts.get(k, 0) + 1
        maps = ', '.join(k + (f' x{n}' if n > 1 else '') for k, n in counts.items()) or 'none listed'
        lossy = ', '.join(r['lossy']) if r['lossy'] else ('none' if pc else UNKNOWN)
        if pc and r['unchecked']:
            lossy = (lossy + '; incomplete: ' if r['lossy'] else UNKNOWN + ': ') + '; '.join(r['unchecked'])
        if not pc:
            names = [m['file'] for m in r['maps'] if re.search(r'_(normal|orm)\.(jpe?g|webp)$', m['file'], re.I)]
            lossy = (UNKNOWN + ' (by name: ' + ', '.join(names) + ')') if names else UNKNOWN
        cache = ' / '.join(r['cache'][k] for k, _ in CACHE)
        size = (mb(r['bytes_repo']) if r['in_manifest'] else 'not in manifest') + ' / ' + mb(r['bytes_pc'])
        uses = '; '.join(r['used_as']).replace('|', '\\|')     # "hegemony|Frigate" would split the Markdown cell
        out.append(f'| {r["code"]} | {r["kind"]} | {uses} | {r["source_pin"]} | {r["glb_repo"]} | {r["glb_pc"]} '
                   f'| {cache} | {maps} | {lossy} | {size} | {r["fate"]} |')
    kinds = {}
    for r in led['rows']: kinds[r['kind']] = kinds.get(r['kind'], 0) + 1
    out.append('')
    out.append('LEDGER ' + f'{len(led["rows"])} rows: ' + ', '.join(f'{n} {k}' for k, n in sorted(kinds.items())))
    lossy = [r['code'] for r in led['rows'] if r['lossy']] if pc else \
        [r['code'] for r in led['rows'] if any(re.search(r'_(normal|orm)\.(jpe?g|webp)$', m['file'], re.I) for m in r['maps'])]
    out.append(f'LOSSY {len(lossy)} rows carry lossy normal or ORM maps ({"read from the bytes" if pc else "by file name"}): {", ".join(lossy) or "none"}')
    if pc:
        part = [r['code'] for r in led['rows'] if r['unchecked']]
        out.append(f'UNCHECKED {len(part)} rows whose maps were not all read, so their lossy column is not final: {", ".join(part) or "none"}')
    for p in led['pc_only']: out.append(f'NOTE on the PC but no table resolves it: {p}')
    for p in led['problems']: out.append(f'FAIL {p}')
    return '\n'.join(out) + '\n'


# ---------- the fixture test (CI row contrib/opus/tools/asset_ledger_tests.js) ----------

def _fixture(d):
    """a tiny repo: two primaries, one variant, two craft on one pair plus one alone, a hi model, the station props"""
    os.makedirs(os.path.join(d, 'godot', 'render')); os.makedirs(os.path.join(d, 'godot', 'assets', 'ships'))
    os.makedirs(os.path.join(d, 'docs', 'ship_pipeline')); os.makedirs(os.path.join(d, 'tools', 'recipe'))
    open(os.path.join(d, 'godot', 'render', 'hull_table.gd'), 'w').write(
        'const AI_HULLS := {\n\t"hegemony|Frigate": "H1", "voidsworn|Frigate": "V1",  # trailing comment\n'
        '\t"craft|fighter": "S1", "obj|station": "O1",\n}\nconst HI_FILES := {"V1": ["V1.glb"],\n\t"H1": ["H1.glb"]}\n')
    open(os.path.join(d, 'godot', 'assets', 'ships', 'a4_props.gd'), 'w').write(
        'const BEACON_CODE := "O3"\nconst T2_PATH := "res://gen/ships/station_T2.scn"\n'
        'const STATION_KINDS := {\n\t"rig": {"scene": "res://gen/ships/station_rig.scn", "light": Color(1, 1, 1)},\n}\n'
        'const HULKS := {\n\t"hegemony": ["H1"],\n}\n')
    def f(n, b, sha): return {n: {'bytes': b, 'sha256': sha * 64}}
    ships = {
        'H1': dict(faction='hegemony', cls='Frigate', game_ship='h1', files={**f('H1.glb', 10, 'a'), **f('H1_normal.png', 5, 'b'), **f('H1_orm.jpg', 5, 'c')}),
        'V1': dict(faction='voidsworn', cls='Frigate', game_ship='v1', files={**f('V1.glb', 10, 'd'), **f('V1_normal.png', 5, 'e')}),
        'h1_x': dict(faction='hegemony', cls='Frigate', game_ship='h1_x', files=f('h1_x.glb', 10, '1')),
        'heg_F1': dict(faction='hegemony', cls='Squadron', wing_role='fighter', game_ship='fighter', files=f('heg_F1.glb', 1, '2')),
        'heg_F2': dict(faction='hegemony', cls='Squadron', wing_role='fighter', game_ship='fighter', files=f('heg_F2.glb', 1, '3')),
        'vs_B1': dict(faction='voidsworn', cls='Squadron', wing_role='bomber', game_ship='bomber', files=f('vs_B1.glb', 1, '4')),
        'S1': dict(faction='craft', cls='Squadron', files=f('S1.glb', 1, '5')),
        'O1': dict(faction='obj', cls='Transport', files=f('O1.glb', 1, '6')),
        'Z9': dict(faction='obj', cls='Transport', files=f('Z9.glb', 1, '7')),
    }
    json.dump({'ships': ships}, open(os.path.join(d, 'godot', 'assets', 'ships', 'manifest.json'), 'w'))
    json.dump({'slots': {'hegemony|Frigate': {'note': 'installed (glb aaaaaaaa, built at 1234567)'},
                         'voidsworn|Frigate': {'note': 'installed (glb dddddddd, built at 7654321)'}}},
              open(os.path.join(d, 'docs', 'ship_pipeline', 'fleet.json'), 'w'))
    json.dump({'fates': {'H1': 'repaint'}}, open(os.path.join(d, 'tools', 'recipe', 'asset_ledger_fates.json'), 'w'))
    png, jpg = LM._png().hex()[:32], LM._jpg()[0].hex()[:32]
    gltf = {'materials': [{'normalTexture': {'index': 0}, 'pbrMetallicRoughness': {'metallicRoughnessTexture': {'index': 1}}},
                          {'normalTexture': {'index': 2}}, {'normalTexture': {'index': 3}}],
            'textures': [{'source': 0}, {'source': 1}, {'source': 2}, {'source': 3}],
            'images': [{'uri': 'H1_normal.png'}, {'uri': 'H1_orm.jpg'}, {'bufferView': 3, 'mimeType': 'image/png', 'head': jpg},
                       {'uri': 'H1_parts_normal.png'}]}
    e = lambda p, sha, b=10, head='', **k: dict(path=p, bytes=b, sha256=sha * 64, head=head, **k)
    inv = {'root': 'C:/fixture/build/godot', 'made': '2026-11-30T00:00:00', 'files': [
        e('assets/ships/H1/H1.glb', 'a', gltf=gltf), e('assets/ships/H1/H1_normal.png', 'b', 5, png),
        e('assets/ships/H1/H1_orm.jpg', 'c', 5, jpg),
        e('assets/ships/V1/V1.glb', 'f'), e('assets/ships/V1/V1_normal.png', 'e', 5, jpg),
        e('gen/ships/H1.scn', '8'), e('gen/damage/H1_damage.scn', '9'),
        e('assets/ships/hi/V1.glb', '0'), e('gen/hi/V1.scn', 'b'), e('assets/ships/X7/X7.glb', 'a')],
        'gen_manifest': {'hi': {'V1': {'res': 'res://gen/hi/V1.scn'}}}}
    json.dump(inv, open(os.path.join(d, 'inventory.json'), 'w'))


def selftest():
    import tempfile
    bad = 0
    def check(name, ok, got=''):
        nonlocal bad
        bad += not ok
        print(('ok   ' if ok else 'WRONG'), name, '' if ok else f'| got {got}')
    with tempfile.TemporaryDirectory() as d:
        _fixture(d)
        no = build(d)
        rows = {r['code']: r for r in no['rows']}
        check('every table resolves: 2 primary, 1 variant, 3 craft, 2 hi, fallbacks, props, 1 unresolved',
              sorted(rows) == sorted(['H1', 'V1', 'h1_x', 'heg_F1', 'heg_F2', 'vs_B1', 'S1', 'O1', 'V1 (hi)', 'H1 (hi)',
                                      'O3', 'station_T2', 'station_rig', 'Z9']), sorted(rows))
        check('kinds', [rows[c]['kind'] for c in ('H1', 'h1_x', 'vs_B1', 'S1', 'O1', 'V1 (hi)', 'station_T2', 'Z9')] ==
              ['primary', 'variant', 'craft', 'fallback', 'fallback', 'hi', 'prop', 'unresolved'],
              [rows[c]['kind'] for c in ('H1', 'h1_x', 'vs_B1', 'S1', 'O1', 'V1 (hi)', 'station_T2', 'Z9')])
        check('a hull used twice is one row with both uses (primary and hulk)', rows['H1']['used_as'] == ['hegemony|Frigate', 'derelict hulk (hegemony)'], rows['H1']['used_as'])
        check('two craft rows on one faction and role are flagged as not drawn', rows['heg_F1']['used_as'][0].startswith('NOT DRAWN'), rows['heg_F1']['used_as'])
        check('source pin from the fleet note glb prefix', rows['H1']['source_pin'] == '1234567', rows['H1']['source_pin'])
        check('no PC listing: PC columns unknown', rows['H1']['glb_pc'] == UNKNOWN and rows['H1']['cache']['ships'] == UNKNOWN and rows['H1']['bytes_pc'] is None)
        check('no PC listing: formats by name', [(m['format'], m['read']) for m in rows['H1']['maps']] == [('PNG', 'name'), ('JPEG', 'name')], rows['H1']['maps'])
        check('fate kept from asset_ledger_fates.json', rows['H1']['fate'] == 'repaint')
        md = markdown(no)
        check('no PC listing: the ledger still prints, lossy marked unknown by name', 'unknown (by name: H1_orm.jpg)' in md and 'PC inventory: none given' in md)
        pc = build(d, os.path.join(d, 'inventory.json'))
        rows = {r['code']: r for r in pc['rows']}
        h = rows['H1']
        check('PC glb hash and cache hashes', h['glb_pc'] == 'aaaaaaaa' and h['cache'] == {'ships': '88888888', 'damage': '99999999', 'wreck': 'missing'}, (h['glb_pc'], h['cache']))
        check('roles come from the glb, formats from the bytes', [(m['role'], m['format']) for m in h['maps']][:2] ==
              [('normal (from glb)', 'PNG'), ('orm (from glb)', 'JPEG')], h['maps'])
        check('lossy ORM and the embedded JPEG are flagged', h['lossy'] == ['H1_orm.jpg', 'image 2 embedded'], h['lossy'])
        check('a JPEG named .png with no glb roles is caught by its bytes', rows['V1']['lossy'] == ['V1_normal.png'], rows['V1']['lossy'])
        # Artoo on PR 2406: a WebP whose image chunk sits past the listed bytes is unknown, never confirmed lossy
        import struct as _st
        def _ck(t, d): return t + _st.pack('<I', len(d)) + d + (b'\0' if len(d) & 1 else b'')
        def _wp(cs): body = b'WEBP' + b''.join(cs); return b'RIFF' + _st.pack('<I', len(body)) + body
        icc_l = _wp([_ck(b'VP8X', b'\x2c' + b'\0' * 9), _ck(b'ICCP', b'x' * 600), _ck(b'VP8L', b'/' + b'\0' * 20)])
        check('WebP with ICC before VP8L reads lossless from the full bytes', LM.sniff(icc_l) == ('WebP lossless', True), LM.sniff(icc_l))
        check('the same WebP cut to 16 bytes is unread, not lossy', LM.sniff(icc_l[:16])[0] == LM.WEBP_UNREAD, LM.sniff(icc_l[:16]))
        simple_l = _wp([_ck(b'VP8L', b'/' + b'\0' * 40)])
        check('an ordinary lossless WebP reads lossless from the 64-byte inventory prefix', LM.sniff(simple_l[:64]) == ('WebP lossless', True), LM.sniff(simple_l[:64]))
        check('a lossy VP8 WebP after ICC stays lossy', LM.sniff(_wp([_ck(b'VP8X', b'\0' * 10), _ck(b'ICCP', b'x' * 9), _ck(b'VP8 ', b'\0' * 8)]))[1] is False)
        check('a PC glb that differs from the repo manifest says so', rows['V1']['glb_pc'] == 'ffffffff (differs from repo)', rows['V1']['glb_pc'])
        check('hi model found under the hi folder, its cache from the gen manifest', rows['V1 (hi)']['glb_pc'] == '00000000' and
              rows['V1 (hi)']['cache']['ships'] == 'bbbbbbbb' and rows['H1 (hi)']['glb_pc'] == 'missing', rows['V1 (hi)'])
        check('a glb on the PC that nothing resolves is listed', pc['pc_only'] == ['assets/ships/X7/X7.glb'], pc['pc_only'])
        check('PC sizes summed per ship folder', h['bytes_pc'] == 20, h['bytes_pc'])
        json.dump({'fates': {'H1': 'paint it'}}, open(os.path.join(d, 'tools', 'recipe', 'asset_ledger_fates.json'), 'w'))
        check('a PC glb that is not the repo build drops the repo build pin', rows['V1']['source_pin'].startswith(UNKNOWN), rows['V1']['source_pin'])
        check('a map the glb uses but the PC listing lacks leaves the row incomplete', h['unchecked'] == ['H1_parts_normal.png used by the glb but not in the PC listing'], h['unchecked'])
        check('a hi model and a missing PC glb are unchecked, never "none"', rows['V1 (hi)']['unchecked'] and rows['h1_x']['unchecked'], (rows['V1 (hi)']['unchecked'], rows['h1_x']['unchecked']))
        mdp = markdown(pc)
        check('the Markdown says unknown or incomplete for unread rows', '| unknown: glb missing on the PC |' in mdp and 'incomplete: H1_parts_normal.png' in mdp and '\nUNCHECKED ' in mdp)
        check('a fate outside the four is a problem', build(d)['problems'] != [])
    print('PASS the active-asset ledger builder' if not bad else f'FAIL the active-asset ledger builder: {bad} cases wrong')
    return 1 if bad else 0


if __name__ == '__main__':
    a = sys.argv[1:]
    if a[:1] == ['--selftest']:
        sys.exit(selftest())
    opt = {}
    while a:
        k = a.pop(0)
        if k in ('--pc', '--json', '--repo') and a: opt[k] = a.pop(0)
        else: print(__doc__ or 'usage: python asset_ledger.py [--pc inventory.json] [--json ledger.json] [--repo ROOT] | --selftest'); sys.exit(2)
    led = build(opt.get('--repo', os.path.normpath(os.path.join(HERE, '..', '..'))), opt.get('--pc'))
    sys.stdout.write(markdown(led))
    if '--json' in opt:
        json.dump(led, open(opt['--json'], 'w', encoding='utf-8'), indent=1)
    sys.exit(1 if led['problems'] else 0)
