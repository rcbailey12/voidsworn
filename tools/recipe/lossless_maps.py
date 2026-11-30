# Ship recipe: the lossless map gate (issue 2391; plan contrib/opus/plans/ship_exteriors_plan.md Wave 0 item 2; issue 1778
# item 3). Normal and ORM maps must be stored lossless: a JPEG normal smears flat armour into 8 x 8 blocks and a JPEG ORM
# map bleeds metal into coat. Standard library only (the CI host and stage 7 share it; PIL is used by the selftest when there).
#   glb_problems   reads a glb's real image roles (every material's normalTexture, metallicRoughnessTexture and
#                  occlusionTexture: hull, parts, interior trim and any embedded map) and each image's real bytes (the file
#                  beside the glb or the glb's own bufferView), never the file name, so a JPEG renamed .png still fails;
#   source_problems the stage 5 source maps (JOB/<CELL>_hull_orm.png and the rest): export7 re-encodes a lossy source as PNG,
#                  so only the source shows it was lossy;
#   manifest_rows  the installed ships in godot/assets/ships/manifest.json still carrying lossy normal or ORM maps: a report,
#                  never a block, until each ship is rebaked (the manifest in git carries names and sizes, not the bytes).
# One ship is kept lossy on purpose and named in lossless_maps.json (O1_37, FLEET.md: the teaching station stays as it is):
# the gate reports it as a checked exception instead of failing it, and the lint fails a kept entry the manifest lacks.
# usage: python lossless_maps.py --manifest [MANIFEST]     print the report table (exit 0 unless the kept list is wrong)
#        python lossless_maps.py --selftest                 prove the gate passes a real PNG and fails a renamed and an embedded JPG
import json, os, re, struct, sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, '..', '..'))
ROLES = ('normal', 'orm')


def kept_lossy():
    """{code: reason} for ships kept on lossy maps on purpose (lossless_maps.json)"""
    with open(os.path.join(HERE, 'lossless_maps.json'), encoding='utf-8') as f:
        return json.load(f)['kept_lossy']


WEBP_UNREAD = 'WebP (image chunk past the bytes read)'


def sniff(b):
    """(format, lossless) from an image's first bytes; an unknown format is not lossless (fails loudly, never skipped)"""
    if b[:8] == b'\x89PNG\r\n\x1a\n': return 'PNG', True
    if b[:3] == b'\xff\xd8\xff': return 'JPEG', False
    if b[:4] == b'RIFF' and b[8:12] == b'WEBP':
        # Artoo on PR 2406: walk the RIFF chunks (VP8X, ICCP, EXIF, XMP may come first) to the image chunk; when the bytes
        # read stop before it, the format is not known, so callers report it unchecked, never confirmed lossy
        at = 12
        while at + 8 <= len(b):
            tag, size = b[at:at + 4], struct.unpack('<I', b[at + 4:at + 8])[0]
            if tag == b'VP8L': return 'WebP lossless', True
            if tag == b'VP8 ': return 'WebP lossy', False
            at += 8 + size + (size & 1)
        return WEBP_UNREAD, False
    if b[:12] == b'\xabKTX 20\xbb\r\n\x1a\n':
        vk = struct.unpack('<I', b[12:16])[0] if len(b) >= 16 else 0
        # Artoo on PR 2397: no KTX2 passes. BC5 (141, 142) is block compressed and keeps red and green only, so an ORM map
        # would lose its metal channel; GPU compression, if ever approved, gets its own check by role
        return f'KTX2 format {vk}' + (' (BC5, two channels)' if vk in (141, 142) else ''), False
    return 'unknown', False


def image_roles(g):
    """{image index: set of roles} from the materials, not the file names (EXT_texture_webp sources included)"""
    def sources(tex_ref):
        if not tex_ref or 'index' not in tex_ref: return []
        t = g.get('textures', [])[tex_ref['index']]
        out = [t['source']] if 'source' in t else []
        out += [e['source'] for e in (t.get('extensions') or {}).values() if isinstance(e, dict) and 'source' in e]
        return out
    roles = {}
    for m in g.get('materials', []):
        pbr = m.get('pbrMetallicRoughness') or {}
        for role, ref in (('normal', m.get('normalTexture')), ('orm', pbr.get('metallicRoughnessTexture')), ('orm', m.get('occlusionTexture'))):
            for i in sources(ref): roles.setdefault(i, set()).add(role)
    return roles


def image_head(g, blob, out, i, n=64):
    """(label, first bytes, size in bytes) of image i: the file beside the glb, or the glb's own bufferView (embedded)"""
    im = g['images'][i]
    if 'bufferView' in im:
        bv = g['bufferViews'][im['bufferView']]; o = bv.get('byteOffset', 0)
        return f'image {i} embedded in the glb ({im.get("name") or "no name"})', blob[o:o + min(n, bv['byteLength'])], bv['byteLength']
    uri = im.get('uri') or ''
    if uri.startswith('data:'):
        import base64
        raw = base64.b64decode(uri.split(',', 1)[1]); return f'image {i} embedded as a data uri', raw[:n], len(raw)
    p = os.path.join(out, uri)
    if not uri or not os.path.exists(p): return uri or f'image {i}', None, 0
    with open(p, 'rb') as f: return uri, f.read(n), os.path.getsize(p)


def glb_problems(g, blob, out, code):
    """(problems, notes, rows): every normal or ORM map the glb uses must be stored lossless, read from its bytes"""
    probs, notes, rows = [], [], []
    kept = kept_lossy()
    for i, roles in sorted(image_roles(g).items()):
        label, head, size = image_head(g, blob, out, i)
        if head is None: continue       # a missing map is check_export's own problem ("named by the glb but is not in the folder")
        fmt, ok = sniff(head)
        rows.append(dict(map=label, roles=sorted(roles), format=fmt, bytes=size, lossless=ok))
        if ok: continue
        line = f'{"/".join(sorted(roles))} map {label} is stored {fmt}, not lossless (normal and ORM maps must be PNG; issue 2391)'
        if code in kept: notes.append(f'kept lossy on purpose ({kept[code]}): {line}')
        else: probs.append(line)
    return probs, notes, rows


def source_maps(job, cell):
    """the stage 5 baked normal and ORM atlases in the job folder (paint_stack.save: <CELL>_hull_orm.png and the rest)"""
    if not job or not os.path.isdir(job): return []
    pat = re.compile(re.escape(cell) + r'_(hull|parts)_(normal|orm)\.\w+$')
    return sorted(os.path.join(job, f) for f in os.listdir(job) if pat.fullmatch(f))


def source_problems(job, cell, code, need=False):
    """(problems, notes) for the stage 5 source maps; need: a paint stack ship must have them"""
    probs, notes = [], []
    if not job:
        notes.append('stage 5 source maps NOT checked: no src= job folder given'); return probs, notes
    found = source_maps(job, cell)
    if not found:
        (probs if need else notes).append(f'no stage 5 normal or ORM source maps for {cell} in {job}')
        return probs, notes
    if need:      # Artoo on PR 2397: a paint stack ship bakes all four (paint_stack.py: hull and parts, normal and ORM), so one
        # present PNG never stands in for a missing role whose source could have been lossy
        have = {re.fullmatch(re.escape(cell) + r'_(hull|parts)_(normal|orm)\.\w+', os.path.basename(p)).groups() for p in found}
        for atlas in ('hull', 'parts'):
            for role in ROLES:
                if (atlas, role) not in have: probs.append(f'no stage 5 source map {cell}_{atlas}_{role} in {job}: its loss cannot be checked')
    kept = kept_lossy()
    for p in found:
        with open(p, 'rb') as f: fmt, ok = sniff(f.read(64))
        notes.append(f'stage 5 source {os.path.basename(p)}: {fmt}')
        if ok: continue
        line = f'stage 5 source map {os.path.basename(p)} is stored {fmt}, not lossless (export7 would re-encode it as a PNG that keeps the loss)'
        if code in kept: notes.append(f'kept lossy on purpose ({kept[code]}): {line}')
        else: probs.append(line)
    return probs, notes


def manifest_rows(manifest):
    """[(code, role, format, bytes, kept)] for every normal or ORM map an installed ship still carries lossy (by its listed name)"""
    kept = kept_lossy(); rows = []
    for code, s in sorted(manifest.get('ships', {}).items()):
        for f, v in sorted((s.get('files') or {}).items()):
            m = re.search(r'_(normal|orm)\.(\w+)$', f)
            if not m or m.group(2).lower() == 'png': continue
            role = ('parts ' if '_parts_' in f else 'inside ' if '_inside_' in f else 'hull ') + m.group(1)
            rows.append((code, role, m.group(2).upper().replace('JPG', 'JPEG'), int(v.get('bytes') or 0), code in kept))
    return rows


def manifest_report(path):
    manifest = json.load(open(path, encoding='utf-8')); rows = manifest_rows(manifest); kept = kept_lossy()
    print('| Code | Map | Format | Size |'); print('|---|---|---|---|')
    for code, role, fmt, size, k in rows:
        print(f'| {code}{" (kept on purpose)" if k else ""} | {role} | {fmt} | {size / 1e6:.2f} MB |')
    ships = sorted({r[0] for r in rows}); todo = [c for c in ships if c not in kept]
    print(f'REPORT {len(ships)} installed ships carry {len(rows)} lossy normal or ORM maps; {len(todo)} wait on a rebake, '
          f'{len(ships) - len(todo)} kept on purpose ({", ".join(c for c in ships if c in kept) or "none"})')
    bad = [c for c in kept if c not in manifest.get('ships', {})]
    for c in bad: print(f'FAIL lossless_maps.json keeps {c} lossy, but the manifest has no such ship')
    for c in kept:
        if c in manifest.get('ships', {}) and c not in ships: print(f'NOTE {c} is kept lossy on purpose but carries no lossy map now: take it off lossless_maps.json')
    return 1 if bad else 0


# ---------- selftest (CI row contrib/opus/tools/lossless_maps_tests.js; the full export cases run on the PC in stage 7) ----------

def _png(w=4, h=4):
    import zlib
    def chunk(t, d): return struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d) & 0xffffffff)
    raw = b''.join(b'\x00' + bytes((128, 128, 255)) * w for _ in range(h))
    return b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0)) + chunk(b'IDAT', zlib.compress(raw)) + chunk(b'IEND', b'')


def _jpg():
    try:
        import io
        from PIL import Image
        bio = io.BytesIO(); Image.new('RGB', (8, 8), (128, 128, 255)).save(bio, 'JPEG', quality=92); return bio.getvalue(), 'PIL'
    except ImportError:     # a JPEG's start of image and frame header, enough for the gate, which reads the bytes only
        return b'\xff\xd8\xff\xe0\x00\x10JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00\xff\xc0\x00\x11\x08\x00\x08\x00\x08\x03\x01\x11\x00\x02\x11\x01\x03\x11\x01\xff\xd9', 'bytes'


def _doc(embedded=None):
    g = {'asset': {'version': '2.0'}, 'materials': [
            {'name': 'X_hull', 'normalTexture': {'index': 1}, 'occlusionTexture': {'index': 2},
             'pbrMetallicRoughness': {'baseColorTexture': {'index': 0}, 'metallicRoughnessTexture': {'index': 2}}},
            {'name': 'X_inside_panels_0', 'normalTexture': {'index': 3}}],
         'textures': [{'source': 0}, {'source': 1}, {'source': 2}, {'source': 3}],
         'images': [{'uri': 'X_base.jpg'}, {'uri': 'X_normal.png'}, {'uri': 'X_orm.png'}, {'uri': 'X_inside_panels_normal.png'}]}
    blob = b''
    if embedded is not None:
        g['bufferViews'] = [{'buffer': 0, 'byteOffset': 0, 'byteLength': len(embedded)}]
        g['images'][3] = {'bufferView': 0, 'mimeType': 'image/png', 'name': 'X_inside_panels_normal'}; blob = embedded
    return g, blob


def selftest():
    import tempfile
    jpg, how = _jpg(); png = _png(); bad = 0
    def case(name, want_fail, probs, needle):
        nonlocal bad
        ok = bool(probs) == want_fail and (not want_fail or any(needle in p for p in probs)); bad += not ok
        print(('ok   ' if ok else 'WRONG'), name, '|', (probs or ['no problem'])[0])
    with tempfile.TemporaryDirectory() as d:
        def put(files):
            for f in os.listdir(d): os.remove(os.path.join(d, f))
            for f, b in files.items(): open(os.path.join(d, f), 'wb').write(b)
        good = {'X_base.jpg': jpg, 'X_normal.png': png, 'X_orm.png': png, 'X_inside_panels_normal.png': png}
        put(good); g, blob = _doc()
        case('real_png (a JPEG base colour is allowed)', False, glb_problems(g, blob, d, 'X')[0], '')
        put(dict(good, **{'X_normal.png': jpg}))
        case('renamed_jpg normal (a JPEG named .png)', True, glb_problems(g, blob, d, 'X')[0], 'X_normal.png is stored JPEG')
        put(dict(good, **{'X_orm.png': jpg}))
        case('renamed_jpg orm (occlusion and metal share it)', True, glb_problems(g, blob, d, 'X')[0], 'X_orm.png is stored JPEG')
        put(good); g, blob = _doc(embedded=jpg)
        case('embedded_jpg interior normal (bufferView, mimeType says png)', True, glb_problems(g, blob, d, 'X')[0], 'embedded in the glb')
        g, blob = _doc(embedded=png)
        case('embedded_png interior normal', False, glb_problems(g, blob, d, 'X')[0], '')
        put(dict(good, **{'X_normal.png': jpg})); g, blob = _doc()
        p, n, _ = glb_problems(g, blob, d, 'O1_37')
        case('kept exception O1_37 (reported, not failed)', False, p, '')
        if not any('kept lossy on purpose' in x for x in n): bad += 1; print('WRONG kept exception O1_37 left no note')
        put({'C_hull_normal.png': png, 'C_hull_orm.png': png, 'C_parts_normal.png': png, 'C_parts_orm.png': png})
        case('source_png', False, source_problems(d, 'C', 'X', need=True)[0], '')
        put({'C_hull_normal.png': png, 'C_hull_orm.png': jpg, 'C_parts_normal.png': png, 'C_parts_orm.png': png})
        case('source_renamed_jpg (export7 would re-encode it)', True, source_problems(d, 'C', 'X', need=True)[0], 'C_hull_orm.png')
        put({'C_hull_normal.png': png})
        case('source_partial (one of four) on a paint stack ship', True, source_problems(d, 'C', 'X', need=True)[0], 'C_hull_orm')
        put({})
        case('source_missing on a paint stack ship', True, source_problems(d, 'C', 'X', need=True)[0], 'no stage 5')
    bc5 = b'\xabKTX 20\xbb\r\n\x1a\n' + struct.pack('<I', 141) + bytes(48)
    if sniff(bc5)[1] or sniff(png)[1] is not True: bad += 1; print('WRONG KTX2 BC5 passed as lossless')
    else: print('ok    ktx2_bc5 (two channels, block compressed) is not lossless')
    rows = manifest_rows({'ships': {'A': {'files': {'A_normal.jpg': {'bytes': 9}, 'A_orm.png': {'bytes': 9}, 'A_base.jpg': {'bytes': 9}}},
                                    'O1_37': {'files': {'O1_37_parts_orm.jpg': {'bytes': 9}}}}})
    want = [('A', 'hull normal', 'JPEG', 9, False), ('O1_37', 'parts orm', 'JPEG', 9, True)]
    if rows != want: bad += 1; print('WRONG manifest rows', rows)
    else: print('ok    manifest rows: a lossy normal reported, a PNG ORM and a JPEG base colour not, O1_37 marked kept')
    print(f'(the JPEG fixture came from {how})')
    print('PASS the lossless map gate fails when it should' if not bad else f'FAIL the lossless map gate: {bad} cases did not behave')
    return 1 if bad else 0


if __name__ == '__main__':
    a = sys.argv[1:]
    if a[:1] == ['--selftest']: sys.exit(selftest())
    if a[:1] == ['--manifest']: sys.exit(manifest_report(a[1] if len(a) > 1 else os.path.join(ROOT, 'godot', 'assets', 'ships', 'manifest.json')))
    print(__doc__ or 'usage: python lossless_maps.py --manifest [MANIFEST] | --selftest'); sys.exit(2)
