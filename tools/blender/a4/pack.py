# A4 pack: the Godot-ready files for one ship from what a4_ship.py wrote (CODE_meta.json, CODE_ship.npz, CODE_wreck.npz, baked PNG maps).
# Needs numpy and PIL (on the PC: ComfyUI's Python; Blender 4.5's has no PIL).
#   python pack.py OUT/CODE_meta.json GODOT_DIR [--res 2048] [--hi HI_DIR --hires 4096]
# writes GODOT_DIR/CODE/: CODE.glb (hull + hard point nodes), CODE_wreck.glb (chunk nodes), CODE_base.jpg, CODE_orm.jpg, CODE_normal.png,
# CODE_emissive.jpg (shared by both glbs, referenced by relative URI), and updates GODOT_DIR/ships.json (the fleet manifest).
import sys, os, json, shutil
HERE = os.path.dirname(os.path.abspath(__file__))
if HERE not in sys.path: sys.path.insert(0, HERE)
import numpy as np
import gio

EMIT_STRENGTH = 4.0  # the A2/A3 max-detail emissive gain (contrib/opus/enginetest: maps baked 0..1, strength 4 in both engines)


def fix_tangents(nor, tg):
    tg = tg.copy(); t = tg[:, :3]; t -= nor * (t * nor).sum(1, keepdims=True); L = np.linalg.norm(t, axis=1); bad = L < 1e-4
    if bad.any():
        a = np.where(np.abs(nor[bad, 0:1]) < .9, np.array([[1., 0, 0]]), np.array([[0., 1, 0]])); a = a - nor[bad] * (a * nor[bad]).sum(1, keepdims=True)
        t[bad] = a; L[bad] = np.linalg.norm(a, axis=1)
    tg[:, :3] = t / L[:, None]; tg[:, 3] = np.where(tg[:, 3] < 0, -1., 1.); return tg.astype(np.float32)


def unit(n):
    n = np.asarray(n, np.float32); return (n / np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-9)).astype(np.float32)


def auto_res(m_):
    """Nov 1 (feel pass, in-game check): K1 decision 1 had frigates and the beacon at 1024 and craft at 512; in game a frigate zoomed in
    came out blotchy, and the big hulls' 2048 atlas gives a capital ship about 1300 texels along its whole length. Now: colour and normal
    4096 for the big hulls (L, XL), 2048 for everything else including frigates, 1024 for squadron craft; ORM and glow 2048.
    Issue 3095 (R555): these sizes are minimums, never ceilings; `--res N` packs every map at N (larger included). The A4 chain
    is the legacy AI-hull route; new ships take the recipe (tools/recipe, docs/ship_pipeline/RECIPE.md stage 7 bands)."""
    big = m_.get('band') in ('L', 'XL') and m_['code'] not in ('O1_37',)
    if m_.get('cls') == 'Squadron' or m_['code'] in ('S1_51', 'S2_23', 'B23_51'): return dict(base=1024, normal=1024, orm=1024, emissive=1024)
    return dict(base=4096 if big else 2048, normal=4096 if big else 2048, orm=2048, emissive=2048)


NORMAL_IMPORT = """[remap]

importer="texture"
type="CompressedTexture2D"

[deps]

source_file="res://assets/ships/{code}/{code}_normal.jpg"

[params]

compress/mode=2
compress/high_quality=false
compress/normal_map=1
mipmaps/generate=true
roughness/mode=0
detect_3d/compress_to=0
"""


def write_normal_import(d, code):
    """the ship texture rule (godot/assets/ships/README.md): normal maps as BC5 with Normal Map on. Left to Godot's 'detect', the in-game
    report (Nov 1) showed every _normal.jpg imported as a plain BC7 colour texture. The job copies this next to the map; Godot keeps it."""
    open(os.path.join(d, f'{code}_normal.jpg.import'), 'w', newline='\n').write(NORMAL_IMPORT.format(code=code))


def write_textures(meta, d, code, res):
    mp = meta['maps']; files = {}
    # normal maps as high-quality JPEG too: Godot re-compresses every texture to a VRAM format on import anyway, and a PNG normal map is 4
    # to 5 times the size in the repo
    for slot, key, kind, q in (('base', 'albedo', 'jpg', 90), ('orm', 'orm', 'jpg', 90), ('normal', 'normal', 'jpg', 95), ('emissive', 'emit', 'jpg', 90)):
        r_ = res.get(slot, 2048) if isinstance(res, dict) else res  # res: one size, or one per map (feel pass, Nov 1)
        fn = f'{code}_{slot}.{kind}'; open(os.path.join(d, fn), 'wb').write(gio.img_bytes(mp[key], kind, quality=q, size=r_)); files[slot] = fn
    write_normal_import(d, code)
    return files


def materials(G, code, files, sail=False):
    t = {k: G.image(uri=v, name=f'{code}_{k}') for k, v in files.items()}
    hull = G.material({'name': f'{code}_hull', 'pbrMetallicRoughness': {'baseColorTexture': {'index': t['base']}, 'metallicRoughnessTexture': {'index': t['orm']},
                                                                          'metallicFactor': 1.0, 'roughnessFactor': 1.0},
                       'normalTexture': {'index': t['normal'], 'scale': 1.0}, 'occlusionTexture': {'index': t['orm'], 'strength': 1.0},
                       'emissiveTexture': {'index': t['emissive']}, 'emissiveFactor': [1, 1, 1], 'extensions': {'KHR_materials_emissive_strength': {'emissiveStrength': EMIT_STRENGTH}}})
    if not sail: return hull
    # Ithar sail membranes: the same maps, see-through and lit from both sides (the old game's glassy sail card, A4 version)
    sm = G.material({'name': f'{code}_sail', 'alphaMode': 'BLEND', 'doubleSided': True,
                     'pbrMetallicRoughness': {'baseColorTexture': {'index': t['base']}, 'baseColorFactor': [1, 1, 1, SAIL_ALPHA], 'metallicRoughnessTexture': {'index': t['orm']},
                                              'metallicFactor': 1.0, 'roughnessFactor': 1.0},
                     'emissiveTexture': {'index': t['emissive']}, 'emissiveFactor': [1, 1, 1], 'extensions': {'KHR_materials_emissive_strength': {'emissiveStrength': EMIT_STRENGTH}}})
    return hull, sm


SAIL_ALPHA = .55


def subset(m, tri_mask, nor, tan):
    """the vertices and triangles under tri_mask, re-indexed (one primitive per material)"""
    idx = m['idx'][tri_mask]; used = np.unique(idx); remap = np.full(len(m['pos']), -1, np.int64); remap[used] = np.arange(len(used))
    return dict(pos=m['pos'][used], nor=nor[used], uv=m['uv'][used], tan=None if tan is None else tan[used], idx=remap[idx].astype(np.uint32))


def pack(meta_path, gdir, res=2048, tangents=False, quant=False, dmg=None):
    """tangents=False leaves TANGENT out: Godot's importer generates MikkTSpace tangents (the same method the bake used), a third less file.
    quant=True stores vertex data with KHR_mesh_quantization (half the bytes), but Godot 4.7.2 refuses the extension ("required extension
    'KHR_mesh_quantization' is not supported", tested Oct 26), so it stays off; float32 it is."""
    meta = json.load(open(meta_path)); code = meta['code']; base = os.path.dirname(meta_path)
    d = os.path.join(gdir, code); os.makedirs(d, exist_ok=True)
    files = write_textures(meta, d, code, res)
    # ship
    m = dict(np.load(meta['mesh'] if os.path.exists(meta['mesh']) else os.path.join(base, os.path.basename(meta['mesh']))))
    G = gio.GLB(); nor = unit(m['nor']); tan = fix_tangents(nor, m['tan']); tg = tan if tangents else None
    sl = m['sail'].astype(bool) if 'sail' in m else np.zeros(len(m['idx']), bool)
    lab = dmg['label'] if dmg else np.zeros(len(m['idx']), np.int32)
    if sl.any(): mat, smat = materials(G, code, files, sail=True)
    else: mat = materials(G, code, files); smat = None
    def prims_for(mask):
        out = []
        if (mask & ~sl).any(): out.append(dict(subset(m, mask & ~sl, nor, tg), mat=mat))
        if (mask & sl).any(): out.append(dict(subset(m, mask & sl, nor, tg), mat=smat))
        return out
    mesh = G.mesh(code, prims_for(lab == 0), quant=quant)
    kids = []
    for k in sorted(int(x) for x in np.unique(lab) if x > 0):  # R39: the hull patches the breach damage replaces (hide one, show its hole)
        if k == 9999:  # damage.RAM_LABEL: the bow zone a ram crumples
            kids.append(G.node({'name': 'skin_bow', 'mesh': G.mesh(f'{code}_skin_bow', prims_for(lab == k), quant=quant), 'extras': dict(kind='ram_skin')})); continue
        n_ = (k - 1) // 2; nm = f'skin_{n_}' if k % 2 else f'skin_{n_}_heavy'
        kids.append(G.node({'name': nm, 'mesh': G.mesh(f'{code}_{nm}', prims_for(lab == k), quant=quant), 'extras': dict(kind='breach_skin', breach=n_, heavy=not k % 2)}))
    for h in meta['hardpoints']:
        kids.append(G.node({'name': h['name'], 'translation': [round(float(v), 6) for v in h['p']], 'rotation': gio.basis_quat(h['fwd'], h['up']), 'extras': h['extras']}))
    extras = dict(code=code, faction=meta['faction'], cls=meta['cls'], band=meta['band'], length_world=meta['length_world'], palette=meta['palette'],
                  frame=meta['frame'], name=meta.get('name', code), wreck=f'{code}_wreck.glb', source='tools/blender/a4 (A4 kit rollout)')
    root = G.node({'name': code, 'mesh': mesh, 'children': kids, 'extras': extras})
    G.save(os.path.join(d, f'{code}.glb'), [root], extras=extras)
    # wreck
    W = dict(np.load(os.path.join(base, f'{code}_wreck.npz'))); G2 = gio.GLB(); mat2 = materials(G2, code, files)
    inner = G2.material({'name': 'wreck_interior', 'pbrMetallicRoughness': {'baseColorFactor': [.045, .035, .03, 1], 'metallicFactor': .3, 'roughnessFactor': .9},
                         'emissiveFactor': [.55, .16, .04], 'extensions': {'KHR_materials_emissive_strength': {'emissiveStrength': 1.0}}})
    chunks = []
    for c in meta['wreck']:
        i = c['i']; pre = f'c{i}_body_'
        if pre + 'pos' not in W: continue
        prims = [dict(pos=W[pre + 'pos'], nor=unit(W[pre + 'nor']), idx=W[pre + 'idx'], uv=W.get(pre + 'uv'), tan=fix_tangents(unit(W[pre + 'nor']), W[pre + 'tan']) if (tangents and pre + 'tan' in W) else None, mat=mat2)]
        if f'c{i}_cap_pos' in W: prims.append(dict(pos=W[f'c{i}_cap_pos'], nor=unit(W[f'c{i}_cap_nor']), idx=W[f'c{i}_cap_idx'], mat=inner))
        mi = G2.mesh(f'{code}_chunk{len(chunks):02d}', prims, quant=quant)
        chunks.append(G2.node({'name': f'chunk_{len(chunks):02d}', 'mesh': mi, 'translation': [round(float(v), 6) for v in c['centre']], 'extras': dict(volume=c['volume'], tris=c['tris'])}))
    wroot = G2.node({'name': f'{code}_wreck', 'children': chunks, 'extras': dict(code=code, chunks=len(chunks), note='each chunk origin is its centre of mass; caps use wreck_interior')})
    G2.save(os.path.join(d, f'{code}_wreck.glb'), [wroot], extras=dict(code=code))
    if dmg: write_damage(dmg, meta, files, d, code)
    c1 = gio.check(os.path.join(d, f'{code}.glb')); c2 = gio.check(os.path.join(d, f'{code}_wreck.glb'))
    print('packed', code, 'ship', c1['mb'], 'MB', c1['tris'], 'tris', c1['hardpoints'], 'hard points', 'problems', c1['problems'] or 'none', flush=True)
    print('packed', code, 'wreck', c2['mb'], 'MB', c2['tris'], 'tris', len(chunks), 'chunks', 'problems', c2['problems'] or 'none', flush=True)
    tex_mb = round(sum(os.path.getsize(os.path.join(d, f)) for f in files.values()) / 1e6, 2)
    # fleet manifest
    mpath = os.path.join(gdir, 'ships.json'); man = json.load(open(mpath)) if os.path.exists(mpath) else {}
    hp = {}
    for h in meta['hardpoints']: hp[h['extras']['kind']] = hp.get(h['extras']['kind'], 0) + 1
    man[code] = dict(name=meta.get('name', code), faction=meta['faction'], cls=meta['cls'], band=meta['band'], length_world=meta['length_world'],
                     ship=f'{code}/{code}.glb', wreck=f'{code}/{code}_wreck.glb', tris=c1['tris'], wreck_chunks=len(chunks), hardpoints=hp, textures=res, texture_mb=tex_mb)
    json.dump(dict(sorted(man.items())), open(mpath, 'w'), indent=1)
    return c1, c2


def write_damage(dmg, meta, files, d, code):
    """CODE_damage.glb (R39): per breach anchor n, nodes breach_<n>_hole and breach_<n>_heavy in the ship's own frame (identity transform:
    parent the file's root under the ship node), each with up to five surfaces: torn plates in the ship's paint, bare interior, frames and
    decks, fire glow, hot torn edges"""
    import damage
    G = gio.GLB(); mats = damage.materials(G, meta['faction']); mats['hull'] = materials(G, code, files); kids = []
    for an in dmg['anchors']:
        for stage in ('hole', 'heavy'):
            nm = f'breach_{an["i"]}_{stage}'; P = dmg['parts'].get(nm) or {}
            prims = [dict(pos=a['pos'], nor=a['nor'], idx=a['idx'], uv=a.get('uv'), mat=mats[mt]) for mt, a in P.items() if len(a['idx'])]
            if not prims: continue
            kids.append(G.node({'name': nm, 'mesh': G.mesh(f'{code}_{nm}', prims), 'extras': dict(kind='breach_' + stage, breach=an['i'], section=an['section'],
                         p=an['p'], n=an['n'], r=an['r_heavy'] if stage == 'heavy' else an['r'], hides=[f'skin_{an["i"]}'] + ([f'skin_{an["i"]}_heavy'] if stage == 'heavy' else []))}))
    anc = {a['i']: a for a in dmg['anchors']}
    for nm, h in dmg.get('hits', {}).items():  # R43: per-weapon variants (one anchor per section) and the ram's crumpled bow
        P = dmg['parts'].get(nm) or {}
        prims = [dict(pos=a['pos'], nor=a['nor'], idx=a['idx'], uv=a.get('uv'), mat=mats[mt]) for mt, a in P.items() if len(a['idx'])]
        if not prims: continue
        ex = dict(kind='hit_' + h['kind'], hides=h['hides'])
        if 'breach' in h: a = anc[h['breach']]; ex.update(breach=h['breach'], section=a['section'], p=a['p'], n=a['n'], r=a['r'])
        kids.append(G.node({'name': nm, 'mesh': G.mesh(f'{code}_{nm}', prims), 'extras': ex}))
    G.save(os.path.join(d, f'{code}_damage.glb'), [G.node({'name': f'{code}_damage', 'children': kids, 'extras': dict(
        code=code, breaches=len(dmg['anchors']), use='parent under the ship node (identity); all children start hidden; at the breach stage show breach_<n>_hole and hide skin_<n> on the ship; heavy: show breach_<n>_heavy, hide breach_<n>_hole, skin_<n> and skin_<n>_heavy')})],
        extras=dict(code=code))
    c = gio.check(os.path.join(d, f'{code}_damage.glb'))
    print('packed', code, 'damage', c['mb'], 'MB', c['tris'], 'tris', len(kids), 'nodes', 'problems', c['problems'] or 'none', flush=True)


if __name__ == '__main__':
    a = sys.argv[1:]
    r_ = a[a.index('--res') + 1] if '--res' in a else 'auto'
    res = auto_res(json.load(open(a[0]))) if r_ == 'auto' else int(r_)
    print('A4 pack map sizes', res, '(band minimums unless --res; R555)', flush=True)
    dmg = None
    if '--nodamage' not in a:
        import damage
        m_ = json.load(open(a[0])); npz_ = m_['mesh'] if os.path.exists(m_['mesh']) else os.path.join(os.path.dirname(a[0]), os.path.basename(m_['mesh']))
        dmg = damage.build(npz_, a[0])
    c1, c2 = pack(a[0], a[1], res, dmg=dmg)
    if '--hi' in a:
        hres = int(a[a.index('--hires') + 1]) if '--hires' in a else 4096
        pack(a[0], a[a.index('--hi') + 1], hres, tangents=True, quant=False, dmg=dmg)
