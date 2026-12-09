# Trim sheet + mask pilot (issue 3065, R554): one shared trim set per faction plus small maps per ship, shaded in Godot by one
# shader (godot/render/trim_mask_material.gd). Piloted on V16_37 (Sunward Vigil) and I15_11 (Glasswright Prism) only; the
# installed ships and every other ship keep the per-ship atlases of tools/blender/kits/shared/paint_stack.py.
#
# The split. The paint stack mixes two kinds of paint into one atlas: what belongs to THIS ship (where its cavities, grime, plate
# tones, worn edges, decals and glowing panes are) and what belongs to the FACTION (the grain of its iron, its scuffs and rivets,
# the ripple of its pearl). The first is low frequency and small; the second is high frequency and the same on every ship, so the
# atlas pays a ship's worth of texels for it and still blurs it at camera 26. The pilot bakes the first per ship and moves the
# second into one shared trim set sampled in the game by box projection at a fixed world size (as the stack's own trim tiles
# already are in Blender: paint_stack.Ctx.tile), so it is as sharp on a cruiser as on a dreadnought and costs nothing per ship.
#
# Per ship, per atlas (hull and parts, the stack's own UVs), all from the faction stack's own material graph (no second look):
#   <CODE>_base.jpg     tint: the stack's albedo with its trim tiles and edge wear left out (cavity AO, grime, plate tones and
#                       decals kept), at the tint size
#   <CODE>_orm.png      the stack's occlusion, roughness and metal before edge wear (R occlusion, G roughness, B metal)
#   <CODE>_normal.png   the stack's macro relief (the trim's fine relief left out)
#   <CODE>_aux.png      the mask: R edge wear (how far the stack's wear takes this texel to bare metal), G plate id (each
#                       modelled plate's own random) or the faction's second detail weight, B emission (glow over albedo / KMAX),
#                       A detail weight (how much of the faction trim this zone takes)
# (the same four with _parts_ for the parts atlas). Per faction: trim_<faction>.json and trim_<faction>_<layer>.png, tileable
# RGBA layers: R,G the layer's detail normal (x, y; 0.5 flat), B its mask (scuff, rivet, chip), A its tone (0.5 neutral).
#
# Flag: nothing here runs unless the pilot runner (tools/recipe/trim_mask_pilot.py) calls it; it only reads paint_stack.py, and its
# one patch (recording each surface's paint zone at the stack's unwrap) is undone before it returns.
import os, json, math, contextlib, time
from types import SimpleNamespace
import numpy as np
import bpy

PILOT_SHIPS = ('V16_37', 'I15_11')
VERSION = 1
KMAX = 32.0             # aux B: emission / albedo, divided by this (the Glasswright mosaic runs up to about 24)
REF_LENGTH = 14.5       # the stacks' sizes are in ship lengths, tuned on cruisers; the trim turns them into metres at this length
TRIM_RES = 1024         # one trim layer (tileable; the GPU repeats it, so 1024 covers any hull at any size)

# The faction recipes: which trim layers each faction draws (from its own stack where it has tiles), their world sizes, the
# shader's numbers (all read from the stack so the stack stays the one home), and how its zones weigh the detail.
#   detail: zone -> (A weight, G weight). G is a second weight only for a faction with no modelled plates (plates False).
FACTIONS = dict(
    voidsworn=dict(plates=True, macro_layers=dict(grain=0.0), detail=dict(dark=(.2, 0.)), default_detail=(1., 0.)),
    ithar=dict(plates=False, macro_relief=dict(pearl_ripple=0.0, hammer=0.0, silver_twist=0.0),
               detail=dict(gw_pearl=(1., 0.), gw_lance=(1., 0.), gw_silver=(.35, 0.), gw_mosaic=(0., 1.), gw_smoke=(.5, 0.)),
               default_detail=(.5, 0.)),
)


def pilot_ship(code):
    return code in PILOT_SHIPS


# ------------------------------------------------------------------------------------------------------------- tileable layers
def tile_noise(n, cycles, seed, octaves=1, rough=.5):
    """periodic noise on an n x n tile, features about 1/cycles of the tile, mean 0.5, most values inside 0..1"""
    rng = np.random.default_rng(seed)
    k = np.hypot(np.fft.fftfreq(n)[:, None] * n, np.fft.fftfreq(n)[None, :] * n)
    out = np.zeros((n, n)); amp = 1.0; total = 0.0
    for o in range(octaves):
        f = cycles * 2 ** o
        layer = np.real(np.fft.ifft2(np.fft.fft2(rng.standard_normal((n, n))) * np.exp(-(k / f) ** 2)))
        out += amp * layer / (layer.std() + 1e-12); total += amp; amp *= rough
    return np.clip(.5 + .18 * out / total * math.sqrt(octaves), 0, 1)


def tile_resample(a, n):
    """a tile of any size to n x n, wrapping at the edges (bilinear)"""
    h, w = a.shape[:2]
    y = (np.arange(n) + .5) * h / n - .5; x = (np.arange(n) + .5) * w / n - .5
    y0 = np.floor(y).astype(int); x0 = np.floor(x).astype(int); fy = (y - y0)[:, None]; fx = (x - x0)[None, :]
    y0 %= h; x0 %= w; y1 = (y0 + 1) % h; x1 = (x0 + 1) % w
    if a.ndim == 3: fy = fy[..., None]; fx = fx[..., None]
    top = a[y0][:, x0] * (1 - fx) + a[y0][:, x1] * fx; bot = a[y1][:, x0] * (1 - fx) + a[y1][:, x1] * fx
    return top * (1 - fy) + bot * fy


def normal_xy(h, slope):
    """the detail normal of a height tile (periodic): x, y of the unit normal, 0.5 flat; slope is the height's scale in texels"""
    dx = (np.roll(h, -1, 1) - np.roll(h, 1, 1)) * .5 * slope
    dy = (np.roll(h, -1, 0) - np.roll(h, 1, 0)) * .5 * slope
    inv = 1 / np.sqrt(1 + dx * dx + dy * dy)
    return np.clip(.5 - .5 * dx * inv, 0, 1), np.clip(.5 - .5 * dy * inv, 0, 1)


def layer(h, slope, mask=None, tone=None):
    nx, ny = normal_xy(h, slope)
    z = np.zeros_like(h)
    return np.dstack([nx, ny, z if mask is None else mask, np.full_like(h, .5) if tone is None else tone]).astype(np.float32)


def _len_m(v):
    return float(v) * REF_LENGTH


def faction_trim(S, faction, n=TRIM_RES):
    """the faction's trim layers (name -> RGBA n x n) and its shader recipe (the json the game reads)"""
    L = S.LAYERS
    layers, roles = {}, {}
    if faction == 'voidsworn':
        rows = S.trim_sheet()
        # grain: the forged iron's fine grain (the stack's grain noise at its own scale), relief and a faint tone
        gs = float(L.get('grain_scale', 260.0)); size = .5
        cyc = size / _len_m(1.0 / gs) * .5
        h = tile_noise(n, cyc, 3065, 3, .55)
        layers['grain'] = layer(h, 6.0, tone=tile_noise(n, cyc * .5, 3066, 2, .5))
        roles['grain'] = dict(slot='d1', size=size, normal=float(L.get('grain', .05)) * .9, tone=.06, rough=float(L.get('rough_grain', .08)))
        # scuffs: the stack's own scuff tile (its alpha is the scuff), wiped along the ship
        sc = tile_resample(rows['scuffs'], n)[..., 3]
        layers['scuffs'] = layer(1 - sc, 3.0, mask=sc)
        roles['scuffs'] = dict(slot='scuff', size=_len_m(L['scuff_size']), normal=.6, amount=float(L.get('scuff', .35)), edges=bool(L.get('scuffs_on_edges')),
                               rough=float(L.get('scuff_roughness', 0.0)))
        # rivets: the stack's forged rivet, 8 x 8 to a layer at the stack's pitch
        rv = tile_resample(np.tile(rows['rivets'], (8, 8, 1)), n)
        layers['rivets'] = layer(rv[..., 3], 8.0, mask=rv[..., 3], tone=np.clip(rv[..., 0] / .6, 0, 1))
        roles['rivets'] = dict(slot='rivet', size=_len_m(L['rivet_pitch']) * 8, normal=1.0, amount=float(L.get('rivets', 0)))
        # chips: where the edge wear breaks through, in small hard-edged flakes (the stack's wear noise, finer)
        ch = tile_noise(n, 22.0, 3067, 4, .62)
        layers['chips'] = layer(ch, 2.0, mask=ch)
        roles['chips'] = dict(slot='chip', size=.6, normal=.35, soft=.04)
    elif faction == 'ithar':
        R = S.RELIEF; cpl = float(S.CELLS_PER_LENGTH)
        # the stack's look variant (G3s is the kit finish, ithar/stack.py surface_layers)
        variant = S._look_variant() if hasattr(S, '_look_variant') else ''
        satin = variant in ('G2s', 'G3s')
        base = variant[:-1] if satin else variant
        size = 1.0
        if not satin:
            rip = tile_noise(n, size / _len_m(1.0 / (cpl * R['pearl_scale'])), 3068, 2, .6)
            layers['ripple'] = layer(rip, 10.0, tone=tile_noise(n, 3.0, 3069, 2, .5))
            roles['ripple'] = dict(slot='d1', size=size, normal=float(R['pearl_ripple']) * 1.6, tone=.03, rough=float(R['pearl_rough']))
        # a satin shell's ripple is broad (about 0.4 m) and the stack bakes it at a fixed height that macro_stack does not zero, so
        # the per-ship normal and ORM carry it and the trim has no shell layer (no double ripple)
        hammer = float(R['hammer']) * (.48 if base in ('G1', 'G2', 'G4') else 1.0)
        ham = tile_noise(n, size / _len_m(1.0 / (cpl * R['hammer_scale'])), 3070, 3, .55)
        layers['hammer'] = layer(ham, 10.0)
        roles['hammer'] = dict(slot='d2', size=size, tone=.04, normal=hammer * .9, rough=float(R['glass_rough']) * .5)
    else:
        raise ValueError(f'trim_mask: no trim recipe for {faction!r} (the pilot covers voidsworn and ithar)')
    order = list(layers)
    bare = [float(c) for c in getattr(S, 'BARE', (0, 0, 0))[:3]]
    stack_has_wear = not hasattr(S, 'surface_layers')
    recipe = dict(
        version=VERSION, faction=faction, res=n, layers=order,
        roles={k: dict(v, layer=order.index(k)) for k, v in roles.items()},
        plates=FACTIONS[faction]['plates'], kmax=KMAX,
        emission_strength=float(getattr(S, 'EMISSIVE_STRENGTH', 1.0)) if getattr(S, 'EMISSIVE_ATLAS', False) else 0.0,
        wear=dict(on=stack_has_wear, bare=bare, bare_roughness=L.get('bare_roughness'),
                  metal_gain=None if L.get('bare_roughness') is not None else .6),
        ref_length=REF_LENGTH,
        source=f'tools/blender/kits/{faction}/stack.py through tools/blender/kits/shared/trim_mask.py (own work, CC0)')
    return layers, recipe


def write_trim(S, faction, folder, n=TRIM_RES):
    """writes trim_<faction>.json and its layer PNGs into folder; returns the recipe"""
    from PIL import Image
    os.makedirs(folder, exist_ok=True)
    layers, recipe = faction_trim(S, faction, n)
    recipe['files'] = {}
    for k, a in layers.items():
        fn = f'trim_{faction}_{k}.png'
        Image.fromarray((np.clip(a, 0, 1) * 255 + .5).astype(np.uint8), 'RGBA').save(os.path.join(folder, fn))
        recipe['files'][k] = fn
    with open(os.path.join(folder, f'trim_{faction}.json'), 'w', encoding='utf-8') as f:
        json.dump(recipe, f, indent=1)
    return recipe


# ------------------------------------------------------------------------------------------------------------- the per-ship bake
@contextlib.contextmanager
def recording_zones(PS):
    """while the stack runs, note each painted surface's zone (its sheet material name) on the object, at the stack's unwrap:
    the last moment before the stack swaps the zone materials for its atlas material"""
    original = PS.unwrap
    calls = []

    def unwrap(objs, margin):
        # the stack unwraps the hull atlas first, then the parts atlas (paint_stack._run_impl)
        group = 'H' if not calls else 'P'
        calls.append(group)
        for o in objs:
            o['tm_zone'] = o.data.materials[0].name if o.data.materials else 'soot'
            o['tm_group'] = group
        return original(objs, margin)
    PS.unwrap = unwrap
    try:
        yield
    finally:
        PS.unwrap = original


def macro_stack(S, faction):
    """the stack with its fine detail turned off, so the per-ship maps carry only what is this ship's (the trim draws the rest).
    A faction whose layers read module globals (the Glasswright RELIEF) is changed in place and put back by restore()"""
    F = FACTIONS[faction]
    ns = SimpleNamespace(**{k: getattr(S, k) for k in dir(S) if not k.startswith('__')})
    if F.get('macro_layers'):
        ns.LAYERS = dict(S.LAYERS, **F['macro_layers'])
    saved = {}
    if F.get('macro_relief'):
        saved = {k: S.RELIEF[k] for k in F['macro_relief']}
        S.RELIEF.update(F['macro_relief'])

    def restore():
        if saved: S.RELIEF.update(saved)
    return ns, restore


def _pixels(im):
    a = np.empty(im.size[0] * im.size[1] * 4, np.float32); im.pixels.foreach_get(a)
    return a.reshape(im.size[1], im.size[0], 4)


def _to_lin(a):
    return np.where(a <= .04045, a / 12.92, ((a + .055) / 1.055) ** 2.4)


def _image_from(PS, name, arr, colour):
    """a Blender image from an (H, W, 4) array in Blender's own row order (row 0 at the bottom)"""
    im = PS.new_image(name, arr.shape[0], colour=colour)
    im.pixels.foreach_set(np.ascontiguousarray(arr, np.float32).ravel()); im.update()
    return im


def _zone_constants_material(PS, zone, faction, plates):
    """emits (plate random, detail A, detail G) for one zone: the plate id where the faction has modelled plates"""
    F = FACTIONS[faction]; a, g = F['detail'].get(zone, F['default_detail'])
    m = bpy.data.materials.new(f'tm_const_{zone}'); m.use_nodes = True; nt = m.node_tree; nt.nodes.clear()
    out = PS.node(nt, 'ShaderNodeOutputMaterial'); em = PS.node(nt, 'ShaderNodeEmission'); nt.links.new(em.outputs[0], out.inputs[0])
    cc = PS.node(nt, 'ShaderNodeCombineColor')
    if plates:
        geo = PS.node(nt, 'ShaderNodeNewGeometry'); nt.links.new(geo.outputs['Random Per Island'], cc.inputs[0])
    else:
        cc.inputs[0].default_value = g
    cc.inputs[1].default_value = a
    nt.links.new(cc.outputs[0], em.inputs['Color']); em.inputs['Strength'].default_value = 1
    return m


def _bake_into(PS, J, mats, im, label, kind='EMIT'):
    PS._target(mats, im)
    for m in mats:
        if label is not None: PS._emit_switch(m, label)
    s = PS.bake(J, kind, 8)
    for m in mats:
        if label is not None: PS._emit_switch(m, None)
    return s


def bake_group(PS, S, Sm, faction, group, objs, interiors, res, cell, joints, decals, datlas, info):
    """the pilot maps of one atlas (group 'H' hull, 'P' parts) at res; returns {role: (H, W, 4) array, row 0 at the bottom}"""
    tones = PS.part_module_tones(S, objs) if group == 'P' and not hasattr(S, 'surface_layers') else None
    plate_mesh = getattr(S, 'authored_panel_mesh', None) if group == 'H' else None
    finals = {o.name: list(o.data.materials) for o in objs}
    for o in objs:      # the zones back on for the joined copy (bake_copy reads each object's first material name)
        z = o.get('tm_zone', 'soot')
        o.data.materials[0] = bpy.data.materials.get(z) or bpy.data.materials.new(z)
    try:
        J = PS.bake_copy(objs, f'{cell}_{group}_tm', getattr(S, 'ZONE_BY_KIND', None), tones, plate_mesh)
    finally:
        for o in objs:
            for i, m in enumerate(finals[o.name]): o.data.materials[i] = m
    hid = {o.name: o.hide_render for o in objs + interiors}
    for o in objs + interiors: o.hide_render = True
    t0 = time.time(); out = {}
    try:
        zones = [s.material.name if s.material else 'soot' for s in J.material_slots]
        # 1. the stack's masks from the ship's own geometry (R short occlusion, G convex edges, B long occlusion)
        mm = PS.mask_material(f'tm_mask_{group}', S)
        for i in range(len(J.material_slots)): J.material_slots[i].material = mm
        masks = PS.new_image(f'{cell}_{group}_tm_masks', res, colour=False, fill=(1, 0, 1, 1))
        PS._target([mm], masks); info[f'{group}_masks_s'] = PS.bake(J, 'EMIT', 8)
        M = _pixels(masks)
        no_edge = M.copy(); no_edge[..., 1] = 0.0
        m0 = _image_from(PS, f'{cell}_{group}_tm_m0', no_edge, colour=False)
        tiles0 = {k: PS.np_image(f'{cell}_tm_tile0_{k}', np.dstack([v[..., :3], np.zeros(v.shape[:2])]).astype(np.float32))
                  for k, v in S.trim_sheet().items()}

        def zone_mats(mask_image):
            mats = {}
            for i, z in enumerate(zones):
                zz = z if z in S.ZONES else S.FALLBACK
                if zz not in mats:
                    mats[zz] = PS.zone_material(Sm, zz, group, mask_image, tiles0, decals if group == 'H' else (), datlas, joints)
                J.material_slots[i].material = mats[zz]
            return list(mats.values())
        # 2. the tint, ORM, emission and macro normal: the stack's own graph, no trim tiles, no edge wear
        mats0 = zone_mats(m0)
        A0 = PS.new_image(f'{cell}_{group}_tm_albedo0', res, colour=True); info[f'{group}_albedo_s'] = _bake_into(PS, J, mats0, A0, 'ALBEDO')
        O0 = PS.new_image(f'{cell}_{group}_tm_orm0', res, colour=False); info[f'{group}_orm_s'] = _bake_into(PS, J, mats0, O0, 'ORM')
        E0 = None
        if group == 'H' and getattr(S, 'EMISSIVE_ATLAS', False):
            E0 = PS.new_image(f'{cell}_{group}_tm_emit0', res, colour=True); info[f'{group}_emit_s'] = _bake_into(PS, J, mats0, E0, 'EMIT')
        N0 = PS.new_image(f'{cell}_{group}_tm_normal0', res, colour=False, fill=(.5, .5, 1, 1))
        info[f'{group}_normal_s'] = _bake_into(PS, J, mats0, N0, None, kind='NORMAL')
        a0 = _pixels(A0); out['tint'] = a0; out['orm'] = _pixels(O0); out['normal'] = _pixels(N0)
        lin0 = _to_lin(a0[..., :3])
        # 3. the edge wear: the same graph with the edges on; how far each texel moved toward the stack's bare metal
        wear = np.zeros(lin0.shape[:2], np.float32)
        if not hasattr(S, 'surface_layers'):
            mats1 = zone_mats(masks)
            A1 = PS.new_image(f'{cell}_{group}_tm_albedo1', res, colour=True); info[f'{group}_wear_s'] = _bake_into(PS, J, mats1, A1, 'ALBEDO')
            lin1 = _to_lin(_pixels(A1)[..., :3])
            to_bare = np.asarray(S.BARE[:3], np.float32) - lin0
            d2 = (to_bare * to_bare).sum(-1)
            wear = np.where(d2 > 1e-5, ((lin1 - lin0) * to_bare).sum(-1) / np.maximum(d2, 1e-5), 0.0)
            wear = np.clip(wear, 0, 1).astype(np.float32)
        # 4. the zone constants: the plate id (or second weight) and the detail weight
        cmats = {}
        for i, z in enumerate(zones):
            zz = z if z in S.ZONES else S.FALLBACK
            if zz not in cmats: cmats[zz] = _zone_constants_material(PS, zz, faction, FACTIONS[faction]['plates'])
            J.material_slots[i].material = cmats[zz]
        C = PS.new_image(f'{cell}_{group}_tm_const', res, colour=False)
        PS._target(list(cmats.values()), C); info[f'{group}_const_s'] = PS.bake(J, 'EMIT', 8)
        Cp = _pixels(C)
        emit = np.zeros_like(wear)
        if E0 is not None:
            e = _to_lin(_pixels(E0)[..., :3]).max(-1); alb = lin0.max(-1)
            emit = np.clip(e / np.maximum(alb, 1e-3) / KMAX, 0, 1).astype(np.float32)
            emit[e < 1e-4] = 0.0
        out['aux'] = np.dstack([wear, Cp[..., 0], emit, Cp[..., 1]]).astype(np.float32)
        info[f'{group}_wear_mean'] = round(float(wear.mean()), 4); info[f'{group}_emit_texels'] = int((emit > 0).sum())
    finally:
        for o in objs + interiors: o.hide_render = hid[o.name]
        bpy.data.objects.remove(J)
    info[f'{group}_seconds'] = round(time.time() - t0, 1)
    return out


def bake_pilot(PS, S, faction, code, cell, out_dir, res, parts_res, samples):
    """after paint_stack.run (inside recording_zones): bakes the pilot maps of both atlases, saves them as PNGs in out_dir
    ({cell}_tm_{hull|parts}_{tint|orm|normal|aux}.png) and puts the tint, ORM and normal on the ship's atlas materials, marked
    for the game (material extras trim_pilot, trim_faction, trim_aux). Returns the report."""
    from PIL import Image
    from contrast_pilot import prepare, reset
    t0 = time.time(); info = dict(version=VERSION, faction=faction, res=res, parts_res=parts_res, samples=samples)
    PS.use(S); PS.gpu(samples)
    _, _, _, I = PS.split()
    # the atlas surfaces exactly as the stack unwrapped them (after its run, split() reads the glow surfaces' new material
    # names as plain parts, so the recorded group is the one answer)
    meshes = [o for o in bpy.context.scene.objects if o.type == 'MESH']
    H = [o for o in meshes if o.get('tm_group') == 'H']
    P = [o for o in meshes if o.get('tm_group') == 'P']
    if not H or not P:
        raise RuntimeError('trim_mask: no recorded hull or parts surfaces (run the stack inside recording_zones)')
    if hasattr(S, 'paint_joints'):
        joints = [(x, None) for x in sorted(S.paint_joints())]
    else:
        sc = bpy.context.scene; cuts = sc.get('r209_t_lines', ())
        joints = list(zip(cuts, json.loads(sc.get('r209_t_paths', 'null')) or [None] * len(cuts)))
    decals, _ = PS.place_decals(S, H, P)
    datlas = PS.np_image(f'{cell}_tm_decals', S.decal_atlas(), colour=True)
    Sm, restore = macro_stack(S, faction)
    prepare(S, cell)
    try:
        maps = {'hull': bake_group(PS, S, Sm, faction, 'H', H, I, res, cell, joints, decals, datlas, info),
                'parts': bake_group(PS, S, Sm, faction, 'P', P, I, parts_res, cell, joints, decals, datlas, info)}
    finally:
        reset(); restore()
    files = {}
    for atlas, roles in maps.items():
        for role, arr in roles.items():
            rgba = np.flipud(np.clip(arr, 0, 1))
            mode = 'RGBA' if role == 'aux' else 'RGB'
            fn = f'{cell}_tm_{atlas}_{role}.png'
            Image.fromarray((rgba[..., :4 if mode == 'RGBA' else 3] * 255 + .5).astype(np.uint8), mode).save(os.path.join(out_dir, fn))
            files[f'{atlas}_{role}'] = fn
    info['files'] = files
    # the ship's atlas materials take the pilot tint, ORM and macro normal (stage 7 writes them as the ship's maps) and say they
    # are pilot surfaces; the mask (aux) goes beside them under the name the export gives the maps
    for objs, atlas in ((H, 'hull'), (P, 'parts')):
        mats = {m for o in objs for m in o.data.materials if m and m.get('p3_textured')}
        for m in mats:
            nt = m.node_tree
            bs = next(n for n in nt.nodes if n.type == 'BSDF_PRINCIPLED')
            sep = next(n for n in nt.nodes if n.type == 'SEPARATE_COLOR')
            nm = next((n for n in nt.nodes if n.type == 'NORMAL_MAP'), None)
            for node_, role, colour in ((bs.inputs['Base Color'].links[0].from_node, 'tint', True),
                                        (sep.inputs[0].links[0].from_node, 'orm', False),
                                        (nm.inputs['Color'].links[0].from_node if nm else None, 'normal', False)):
                if node_ is None: continue
                im = bpy.data.images.load(os.path.join(out_dir, files[f'{atlas}_{role}']), check_existing=False)
                im.colorspace_settings.name = 'sRGB' if colour else 'Non-Color'; im.pack()
                im.name = f'{cell}_tm_{atlas}_{role}'
                node_.image = im
            em = bs.inputs['Emission Color'].links      # the hull glow now rides in the mask (aux B), not its own atlas
            for l in list(em): nt.links.remove(l)
            bs.inputs['Emission Strength'].default_value = 0.0
            if 'ps_emission' in m: del m['ps_emission']
            m['trim_pilot'] = VERSION
            m['trim_faction'] = faction
            m['trim_atlas'] = atlas
            m['trim_aux'] = f'{code}_aux.png' if atlas == 'hull' else f'{code}_parts_aux.png'
            m['trim_length'] = float(bpy.context.scene.get('r209_length_world', REF_LENGTH) or REF_LENGTH)
    info['seconds'] = round(time.time() - t0, 1)
    return info


def gpu_bytes(size, bc=True):
    """what one map costs in the game: BC7/BC5 is one byte a texel, plus a third for its mipmaps"""
    return int(size * size * (1 if bc else 4) * 4 / 3)
