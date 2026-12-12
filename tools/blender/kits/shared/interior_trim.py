# Shared interior trim maps (issue 1743, R416 Layer 3; RULEBOOK 5.4). Shared plumbing only, no look of its own: every colour,
# panel size, strip, vein and facet setting comes from the faction's stack (INSIDE_ROLES and its trims in tools/blender/kits/<faction>/stack.py,
# RULEBOOK 4.5). Paint (stage 5) calls trim_material() from each faction's inside_material() when the ship's insides carry the
# Interior Kit V2 UVs (tools/blender/build_sheets/interior_kit.py).
#
# One tiling set per faction, made here from numbers (nothing painted by hand, nothing projected, seeded so every bake makes the
# same pixels): albedo (sRGB), ORM (occlusion, roughness, metal; linear) and a detail normal (OpenGL, linear), plus an emission
# map where the faction lights its insides (corridor strips, ember conduits, blue emergency lines, violet-white bus rails, bile in
# the veins). The albedo is a DETAIL map whose every channel averages 0.5; each room's material scales it by the room's own
# colour (baseColorFactor = 2 x the room's albedo), so one set of maps serves every room of the ship and a broken ship's spaces
# are still not all one colour. The images are packed into the blend, so stage 7 finds them; export7 writes them once per ship
# (shared by every interior material, tools/recipe/export7.py "authored trim maps may be shared").
# Styles: 'panels' (metal factions: a panel grid with seams, bolts, grilles, conduits and light strips; rust only where the stack
# asks, so soot and rust stay on the Hullbreakers), 'flesh' (the Chorus: cells, raised veins, pores; wet, no metal), 'glass'
# (the Glasswrights: annealed facets and fine lines; no metal, no soot), 'bone' (Chorus frames: dry weathered bone, no glow).
#
# R420 (Ryan, Nov 22; contrib/opus/plans/global_cohesion_standard.md sections 3 and 6.1): the kit's zone colours
# (tools/blender/build_sheets/kit.py, engroom orange, magazine red, vat lime and the rest) are role tags only, never a final
# colour or light. role_material() maps each zone to a ROLE and takes its colour from the faction's own role table
# (INSIDE_ROLES in the stack), about one shared value guide (WALL_MAX) and emission guide (EMISSION_AREA_MAX); only the core
# keeps a constant light. R555 (Ryan Dec 6 2026): both are look numbers, so the bake and check_export.py print a WARNING line
# outside them and never fail.
import hashlib, json, math
import numpy as np

SIZE = 1024


def _noise(n, sigma, rng):
    """tileable smooth noise in 0..1 (white noise low-passed in the frequency domain)"""
    f = np.fft.fft2(rng.standard_normal((n, n)))
    k = np.fft.fftfreq(n)[:, None] ** 2 + np.fft.fftfreq(n)[None, :] ** 2
    a = np.real(np.fft.ifft2(f * np.exp(-k * (2 * math.pi * sigma) ** 2 / 2)))
    return (a - a.min()) / (a.max() - a.min() + 1e-9)


def _blur(a, sigma):
    k = np.fft.fftfreq(a.shape[0])[:, None] ** 2 + np.fft.fftfreq(a.shape[1])[None, :] ** 2
    return np.real(np.fft.ifft2(np.fft.fft2(a) * np.exp(-k * (2 * math.pi * sigma) ** 2 / 2)))


def _normal(h, strength):
    dx = (np.roll(h, -1, 1) - np.roll(h, 1, 1)) * 0.5 * strength
    dy = (np.roll(h, -1, 0) - np.roll(h, 1, 0)) * 0.5 * strength
    n = np.stack([-dx, -dy, np.ones_like(h)], -1)
    return n / np.linalg.norm(n, axis=-1, keepdims=True)


def _panels(n, spec, rng):
    """the metal styles: height, a per-pixel panel value (0..1), a light-strip mask and a rust mask"""
    G = int(spec.get('panel', 8)); cs = n / G
    Y, X = np.mgrid[0:n, 0:n].astype(float)
    ci, cj = np.minimum((X // cs).astype(int), G - 1), np.minimum((Y // cs).astype(int), G - 1); fx, fy = X - ci * cs, Y - cj * cs
    split = rng.integers(0, 3, (G, G)) if spec.get('split', 0.5) > 0 else np.zeros((G, G), int)
    split = np.where(rng.random((G, G)) < spec.get('split', 0.5), split, 0)
    sp = split[cj, ci]
    w = np.where(sp == 1, cs / 2, cs).astype(float); hgt = np.where(sp == 2, cs / 2, cs).astype(float)
    lx = np.where(sp == 1, fx % (cs / 2), fx); ly = np.where(sp == 2, fy % (cs / 2), fy)
    sub = np.where(sp == 1, fx // (cs / 2), np.where(sp == 2, fy // (cs / 2), 0)).astype(int).clip(0, 1)
    pid = (cj * G + ci) * 2 + sub
    pr = rng.random(G * G * 2)[pid]                                         # one value per panel
    edge = np.minimum(np.minimum(lx, w - 1 - lx), np.minimum(ly, hgt - 1 - ly))
    sw = max(2.0, cs * 0.025)
    h = np.clip(edge / sw, 0, 1) ** 0.7 * (0.75 + 0.25 * pr)               # seams: grooves at every panel edge
    # bolts in the panel corners
    b = cs * 0.07; br = max(1.6, cs * 0.018)
    for cx in (b, None):
        for cy in (b, None):
            px = lx - (b if cx else w - 1 - b); py = ly - (b if cy else hgt - 1 - b)
            d = np.sqrt(px ** 2 + py ** 2)
            h = h + np.clip(1 - d / br, 0, 1) ** 0.5 * 0.35 * (edge > sw)
    # grilles: some panels carry slats
    g = (rng.random(G * G * 2)[pid] < spec.get('grille', 0.2)) & (edge > cs * 0.12)
    period = max(4.0, cs * 0.06)
    h = h - g * 0.35 * (np.sin(2 * math.pi * ly / period) > 0.2)
    # conduits: a few full-width pipes along panel rows
    strip = np.zeros((n, n))
    rows = spec.get('conduit_rows', 2)
    for k in range(rows):
        yc = (k + 0.5) * n / rows + cs * 0.5; r = cs * 0.09
        d = np.abs(((Y - yc + n / 2) % n) - n / 2)
        h = np.where(d < r, np.maximum(h, 0.6 + 0.6 * np.sqrt(np.clip(1 - (d / r) ** 2, 0, 1))), h)
    # light strips: thin recessed lines along every few panel rows
    st = spec.get('strip')
    if st:
        every = int(st.get('every', 4)); thick = max(2.0, cs * 0.03)
        for k in range(0, G, every):
            yc = k * cs + cs * 0.5
            d = np.abs(((Y - yc + n / 2) % n) - n / 2)
            on = d < thick
            h = np.where(on, 0.55, h); strip = np.maximum(strip, on * np.clip(1 - d / thick, 0, 1) ** 0.5)
    rust = np.zeros((n, n))
    if spec.get('rust', 0) > 0:
        rn = _noise(n, n * 0.05, rng) * 0.7 + _noise(n, n * 0.012, rng) * 0.3
        rust = np.clip((rn - (1 - spec['rust'])) / 0.12, 0, 1)
    return h, pr, strip, rust


def _cells(n, count, rng, warp=None):
    """tileable Worley distances (F1, F2) and the nearest cell's id; warp: (dx, dy) pixel offsets bending the cells (flesh)"""
    pts = rng.random((count, 2)) * n
    Y, X = np.mgrid[0:n, 0:n].astype(np.float32)
    if warp is not None:
        X = (X + warp[0]) % n; Y = (Y + warp[1]) % n
    F1 = np.full((n, n), 1e9, np.float32); F2 = np.full((n, n), 1e9, np.float32); idn = np.zeros((n, n), np.int32)
    for i, (px, py) in enumerate(pts):
        dx = np.abs(X - px); dx = np.minimum(dx, n - dx); dy = np.abs(Y - py); dy = np.minimum(dy, n - dy)
        d = np.sqrt(dx * dx + dy * dy)
        closer = d < F1
        F2 = np.where(closer, F1, np.minimum(F2, d)); idn = np.where(closer, i, idn); F1 = np.where(closer, d, F1)
    return F1, F2, idn


def maps(spec, n=SIZE):
    """the faction's set: dict(base (n, n, 3) sRGB 0..1, orm (n, n, 3) linear, normal (n, n, 3) encoded, emission (n, n, 3) sRGB
    or None). Row 0 is the bottom of the image (Blender's pixel order)."""
    rng = np.random.default_rng(int(spec.get('seed', 1743)))
    style = spec.get('style', 'panels')
    tint = np.array(spec.get('tones', ((1.0, 1.0, 1.0),)), float)          # detail tones (relative), averaged to 0.5 below
    em = None
    if style == 'panels':
        h, pr, strip, rust = _panels(n, spec, rng)
        grime = _noise(n, n * 0.02, rng)
        forged = float(spec.get('forged', 0.0))
        seam_soot = float(spec.get('seam_soot', 0.0))
        if forged > 0.0:
            # Fine hammered iron scale and mill-oxide grain (opt-in per stack so other factions stay byte-identical).
            hammer = _noise(n, 2.2, rng) * 0.6 + _noise(n, n * 0.006, rng) * 0.4
            h = h + (hammer - 0.5) * 0.24 * forged
        else:
            hammer = None
        cav = np.clip(_blur(h, 3.0) - h, 0, None) + np.clip(_blur(h, 10.0) - h, 0, None) * 0.5
        ao_floor = 0.14 if seam_soot > 0.0 else 0.25
        ao_gain = 3.0 + 2.4 * seam_soot
        ao = np.clip(1 - ao_gain * cav, ao_floor, 1)
        tone = tint[np.minimum((pr * len(tint)).astype(int), len(tint) - 1)]
        var = spec.get('var', 0.12)
        ao_dark = float(spec.get('ao_dark', 0.25))
        alb = tone * (1 + var * (pr[..., None] - 0.5) * 2) * ((1.0 - ao_dark) + ao_dark * ao[..., None]) * (1 - spec.get('grime', 0.2) * grime[..., None])
        if hammer is not None:
            alb = alb * (1.0 - forged * 0.28 * (1.0 - hammer[..., None]))
        if seam_soot > 0.0:
            soot_mask = np.clip(cav * 4.5 + grime * 0.35, 0.0, 1.0)
            alb = alb * (1.0 - seam_soot * 0.52 * soot_mask[..., None])
        if spec.get('rust', 0) > 0:
            alb = alb * (1 - rust[..., None]) + np.array(spec.get('rust_tone', (1.6, 0.75, 0.45)))[None, None] * rust[..., None] * 0.6
        rlo, rhi = spec.get('rough', (0.45, 0.8))
        rough = rlo + (rhi - rlo) * (0.6 * pr + 0.4 * grime) + 0.15 * rust
        if hammer is not None:
            rough = rough + forged * 0.10 * (0.5 - hammer)
        if seam_soot > 0.0:
            rough = rough + seam_soot * 0.18 * (1.0 - ao)
        metal_var = float(spec.get('metal_var', 0.0))
        metal = np.full((n, n), spec.get('metal', 0.6))
        if metal_var > 0.0:
            metal = metal + metal_var * (pr - 0.5) * 2.0
        if seam_soot > 0.0:
            metal = metal * (1.0 - seam_soot * 0.48 * np.clip(1.0 - ao + grime * 0.3, 0.0, 1.0))
        metal = metal * (1 - 0.8 * rust)
        if spec.get('strip'):
            s = spec['strip']; em = np.array(s['rgb'], float)[None, None] * strip[..., None]
            alb = alb * (1 - strip[..., None]) + strip[..., None] * 0.9
        nrm = _normal(h, spec.get('relief', 6.0))
    elif style == 'flesh':
        wa = spec.get('warp', 0.04) * n
        warp = ((_noise(n, n * 0.03, rng) - 0.5) * 2 * wa, (_noise(n, n * 0.03, rng) - 0.5) * 2 * wa)
        F1, F2, idn = _cells(n, int(spec.get('cells', 90)), rng, warp)         # bent cells: tissue, never tiles
        border = np.clip(1 - (F2 - F1) / spec.get('vein_w', 6.0), 0, 1)            # veins on the cell borders
        dome = np.clip(1 - F1 / (F1.max() * 0.8), 0, 1) ** 0.6 * 0.6 + 0.4 * _noise(n, n * 0.008, rng)
        pr = rng.random(int(spec.get('cells', 90)))[idn]
        fine = _noise(n, 3.0, rng)
        h = 0.55 * dome + 0.5 * border ** 1.5 + 0.08 * fine
        pores = (fine > 0.82) & (border < 0.2)
        h = np.where(pores, h - 0.25, h)
        cav = np.clip(_blur(h, 4.0) - h, 0, None)
        ao = np.clip(1 - 3.0 * cav, 0.3, 1)
        flesh = np.array(spec.get('flesh_tone', (1.0, 0.95, 0.7)), float); vein = np.array(spec.get('vein_tone', (0.7, 0.18, 0.12)), float)
        alb = flesh[None, None] * (0.8 + 0.4 * pr[..., None]) * (1 - border[..., None] ** 2) + vein[None, None] * border[..., None] ** 2
        alb = alb * (0.7 + 0.3 * ao[..., None]) * np.where(pores, 0.35, 1.0)[..., None]
        rlo, rhi = spec.get('rough', (0.28, 0.5))
        rough = rlo + (rhi - rlo) * (1 - dome) + 0.1 * pores
        metal = np.zeros((n, n))
        if spec.get('glow'):
            g = spec['glow']
            if g.get('where') == 'veins':
                # The mesh is the narrow vessel. Light the sap along it,
                # leaving dark connective tissue on either side of the channel.
                pulse = np.clip(.22 + .62*dome + .35*border, 0, 1)
                em = np.array(g['rgb'], float)[None, None] * pulse[..., None]
            elif g.get('where') == 'pores':
                deep = (fine > 0.72) & (border < 0.3)      # the deeper pits round the pores, in about half the cells
                mask = deep & (pr < min(1.0, 6 * g.get('share', 0.08)))
                em = np.array(g['rgb'], float)[None, None] * mask[..., None] * 1.0
            else:
                mask = (border > 0.85) & (_noise(n, n * 0.04, rng) > 1 - g.get('share', 0.25))
                em = np.array(g['rgb'], float)[None, None] * mask[..., None] * border[..., None]
        nrm = _normal(h, spec.get('relief', 5.0))
    elif style == 'bone':                                                     # dry weathered bone: no veins, no glow
        grain = _noise(n, n * 0.01, rng); fine = _noise(n, 2.0, rng)
        Y, X = np.mgrid[0:n, 0:n].astype(float)
        streak = 0.5 + 0.5 * np.sin(2 * math.pi * (Y / n * spec.get('streaks', 9) + 0.35 * _noise(n, n * 0.05, rng)))
        pits = (fine > spec.get('pits', 0.86))
        h = 0.6 * grain + 0.25 * streak + 0.1 * fine
        h = np.where(pits, h - 0.3, h)
        cav = np.clip(_blur(h, 3.0) - h, 0, None)
        ao = np.clip(1 - 3.0 * cav, 0.35, 1)
        tone = np.array(spec.get('bone_tone', (1.0, 0.92, 0.75)), float)
        alb = tone[None, None] * (0.85 + 0.3 * grain[..., None]) * (0.75 + 0.25 * ao[..., None]) * np.where(pits, 0.55, 1.0)[..., None]
        rlo, rhi = spec.get('rough', (0.6, 0.72))
        rough = rlo + (rhi - rlo) * (0.5 * grain + 0.5 * fine)
        metal = np.zeros((n, n))
        nrm = _normal(h, spec.get('relief', 4.0))
    elif style == 'glass':
        F1, F2, idn = _cells(n, int(spec.get('cells', 60)), rng)
        k = int(spec.get('cells', 60))
        tilt = rng.normal(0, spec.get('facet', 0.18), (k, 2))[idn]
        line = np.clip(1 - (F2 - F1) / spec.get('line_w', 2.5), 0, 1)
        nrm = np.stack([tilt[..., 0], tilt[..., 1], np.ones((n, n))], -1)
        nrm = nrm / np.linalg.norm(nrm, axis=-1, keepdims=True)
        pr = rng.random(k)[idn]
        alb = np.ones((n, n, 3)) * (0.85 + 0.3 * pr[..., None]) * (1 - 0.35 * line[..., None])
        ao = np.clip(1 - 0.25 * line, 0, 1)
        rlo, rhi = spec.get('rough', (0.08, 0.3))
        rough = rlo + (rhi - rlo) * (0.5 * pr + 0.5 * line)
        metal = np.zeros((n, n))
        if spec.get('glow'):
            g = spec['glow']; em = np.array(g['rgb'], float)[None, None] * (line[..., None] ** 2) * g.get('share', 0.4)
            if g.get('fill'):      # lit crystal (Glasswright pearl insides, Ryan Nov 24): the faces glow too, brightest on the lines
                em = em + np.array(g['rgb'], float)[None, None] * (g['fill'] * (0.4 + 0.6 * pr))[..., None]
    elif style == 'fixture':
        # This chart covers one physical diffuser, not the wall around it.
        y, x = np.mgrid[0:n, 0:n] / (n - 1)
        edge = np.minimum(np.minimum(x, 1 - x), np.minimum(y, 1 - y))
        fade = np.clip(edge / 0.17, 0, 1)
        grain = _noise(n, n * 0.034, rng)
        glass = 0.8 + grain * 0.32
        diffuser = (0.18 + 0.82 * fade) * (0.48 + 0.52 * np.sin(np.pi * x)) * glass
        alb = np.repeat(glass[..., None], 3, axis=2)
        # Issue 2966 r10: a frosted diffuser, not polished glass. At rough 0.38 the battle key's highlight on the lens
        # was as bright as its own glow (held at R420's 0.25), so a lit lamp read beige; frosted, the orange shows.
        ao, rough, metal = 0.74 + 0.26 * fade, 0.8 + 0.12 * grain, np.zeros_like(grain)
        nrm = _normal(grain * 0.06, 2.0)
        em = np.array(spec['glow']['rgb'], float)[None, None] * diffuser[..., None]
    else:
        raise ValueError(f'unknown interior trim style {style!r}')
    alb = np.clip(alb, 0, None); alb = alb / (alb.reshape(-1, 3).mean(0) + 1e-6) * 0.5     # the detail averages 0.5 per channel
    alb = np.clip(alb, 0, 1)
    srgb = lambda c: np.where(c <= 0.0031308, 12.92 * c, 1.055 * np.clip(c, 0, None) ** (1 / 2.4) - 0.055)
    out = dict(base=srgb(alb), orm=np.stack([ao, np.clip(rough, 0.04, 1), np.clip(metal, 0, 1)], -1),
               normal=nrm * 0.5 + 0.5, emission=None if em is None else srgb(np.clip(em, 0, 1)))
    # the linear means the budgets read (base about 0.5 per channel by construction; emission: the area its light covers)
    out['_stats'] = dict(base=[float(v) for v in alb.reshape(-1, 3).mean(0)],
                         emission=None if em is None else [float(v) for v in np.clip(em, 0, 1).reshape(-1, 3).mean(0)])
    return out


def _key(fac, spec, n):
    key = [fac, spec] if n == SIZE else [fac, spec, n]
    return hashlib.sha1(json.dumps(key, sort_keys=True, default=str).encode()).hexdigest()[:8]


def images(fac, spec, n=SIZE):
    """the faction's packed Blender images (made once per blend: a second call returns the same images)"""
    import bpy
    style = spec.get('style', 'panels')
    # The glass glow variants do not touch the other three maps. Panels, for
    # example, cannot ignore strip settings because they also change relief.
    surface = {k: v for k, v in spec.items() if k != 'glow'} if style == 'glass' else spec
    pre = f'trim_{fac}_{style}_'
    keys = {k: pre + _key(fac, surface, n) + '_' + k for k in ('base', 'orm', 'normal')}
    if (style == 'panels' and spec.get('strip')) or (style in ('glass', 'flesh', 'fixture') and spec.get('glow')):
        keys['emission'] = pre + _key(fac, spec, n) + '_emission'
    out = {k: bpy.data.images.get(name) for k, name in keys.items()}
    if all(out.values()):
        out.setdefault('emission', None)
        return out
    m = maps(spec, n); stats = m.pop('_stats')
    for k, a in m.items():
        if a is None or out.get(k) is not None:
            continue
        im = bpy.data.images.new(keys[k], n, n, alpha=False)
        im.colorspace_settings.name = 'sRGB' if k in ('base', 'emission') else 'Non-Color'
        px = np.concatenate([a.astype(np.float32), np.ones((n, n, 1), np.float32)], -1)
        im.pixels.foreach_set(px.ravel()); im.update()
        im.file_format = 'PNG'; im.pack()
        im['interior_trim'] = fac; im['interior_style'] = spec.get('style', 'panels')
        if stats.get(k) is not None: im['mean_linear'] = stats[k]
        out[k] = im
    out.setdefault('emission', None)
    return out


def trim_material(name, fac, spec, albedo, emission=None, strip_strength=None, light=True):
    """one interior material: the faction's trim maps, scaled by the room's albedo (linear rgb, each at most 0.5), with its own
    legacy constant core emission (rgb, strength) or, when light, the material's emission map"""
    import bpy
    ims = images(fac, spec, spec.get('size', SIZE))
    m = bpy.data.materials.new(name); m.use_nodes = True; nt = m.node_tree; N = nt.nodes; Lk = nt.links
    b = N['Principled BSDF']
    tb = N.new('ShaderNodeTexImage'); tb.image = ims['base']
    mix = N.new('ShaderNodeMix'); mix.data_type = 'RGBA'; mix.blend_type = 'MULTIPLY'; mix.inputs['Factor'].default_value = 1.0
    mix.inputs['B'].default_value = (*[min(1.0, 2.0 * c) for c in albedo], 1)
    Lk.new(tb.outputs['Color'], mix.inputs['A']); Lk.new(mix.outputs['Result'], b.inputs['Base Color'])
    to = N.new('ShaderNodeTexImage'); to.image = ims['orm']
    sep = N.new('ShaderNodeSeparateColor')
    Lk.new(to.outputs['Color'], sep.inputs['Color']); Lk.new(sep.outputs['Green'], b.inputs['Roughness']); Lk.new(sep.outputs['Blue'], b.inputs['Metallic'])
    # occlusion: the glTF exporter reads the red channel from its own output group
    grp = bpy.data.node_groups.get('glTF Material Output') or bpy.data.node_groups.new('glTF Material Output', 'ShaderNodeTree')
    if not grp.interface.items_tree:
        grp.interface.new_socket('Occlusion', in_out='INPUT', socket_type='NodeSocketFloat')
    g = N.new('ShaderNodeGroup'); g.node_tree = grp
    Lk.new(sep.outputs['Red'], g.inputs['Occlusion'])
    tn = N.new('ShaderNodeTexImage'); tn.image = ims['normal']
    nm = N.new('ShaderNodeNormalMap')
    Lk.new(tn.outputs['Color'], nm.inputs['Color']); Lk.new(nm.outputs['Normal'], b.inputs['Normal'])
    if emission is not None:
        b.inputs['Emission Color'].default_value = (*emission[0], 1); b.inputs['Emission Strength'].default_value = emission[1]
    elif light and ims['emission'] is not None:
        te = N.new('ShaderNodeTexImage'); te.image = ims['emission']
        Lk.new(te.outputs['Color'], b.inputs['Emission Color']); b.inputs['Emission Strength'].default_value = strip_strength or spec.get('strip', spec.get('glow', {})).get('strength', 1.0)
    m['ps_inside'] = 1; m['interior_trim'] = fac
    return m


# ------------------------------------------------------------------------------------------------------------ roles (R420)
WALL_MAX = 0.11            # guide (R555: warns, never fails): linear mean albedo of every interior surface but bone and glass (6.1.2)
EMISSION_AREA_MAX = 0.25   # guide (R555: warns, never fails): a non-core surface's light, strength x the emission map's mean (6.1.3)
TINT_MAX = 0.15            # a zone's own shift off its role colour, so rooms are not all one but never colour-coded (3.1)
EXEMPT = ('bone', 'glass', 'glass_strut')      # roles the wall ceiling does not bind (dry bone and crystal read lighter)
# Every kit zone names a role; the zone's kit.py colour and light are never read (3.1). A zone missing here stops the paint.
SERVICE_STRENGTH = 0.82
SERVICE_LENSES = ('work_lamp', 'violet_bus', 'directorate_lens', 'gw_in_light')
ZONE_ROLE = {
    **dict.fromkeys(SERVICE_LENSES, 'wall'),
    'deck': 'deck', 'darkdeck': 'deck',
    'frame': 'frame', 'armour': 'frame', 'truss': 'frame',
    'core': 'core', 'ecore': 'core',
    'vigil_core': 'core', 'vigil_lamp': 'wall',
    'engroom': 'machinery', 'machinery': 'machinery', 'magazine': 'machinery', 'hrack': 'machinery',
    'hangar': 'wall', 'hold': 'wall', 'crew': 'wall', 'bridge': 'wall', 'archive': 'wall', 'hcorr': 'wall', 'hemerg': 'wall',
    'gallery': 'wall',
    'organ': 'organ', 'gut': 'organ', 'brood': 'organ', 'ganglion': 'organ', 'septum': 'organ', 'tissue': 'organ', 'vein': 'organ',
    'gland': 'gland', 'vat': 'gland',
    'bonefr': 'bone',
    'gw_in_socket': 'frame', 'gw_in_light': 'wall',
    'gw_in_frame': 'glass_strut', 'gw_in_amber': 'glass', 'gw_in_green': 'glass', 'gw_in_violet': 'glass',
    # CD5 (I8_37) builds its insides in its own zones; same roles as the shared Glasswright ones
    'cd5_frame': 'glass_strut', 'cd5_silver': 'glass_strut', 'cd5_amber': 'glass', 'cd5_violet': 'glass', 'cd5_green': 'glass',
    'cd5_clear': 'glass',
}


# ---- the one interior table (R420; Fable on PR 1763): godot/fx/faction_looks.json "interior", read by Blender and the game
LOOKS_KEY = dict(voidsworn='voidsworn', hegemony='hegemony', hullbreakers='corsair', corsair='corsair', chorus='chorus',
                 ithar='ithar', glasswright='ithar', eclipse='deathless', deathless='deathless')
_LOOKS = None


def wall_max_of(fac):
    """the wall ceiling for one faction: WALL_MAX, or the faction table's own wall_max (the Glasswrights' pearl glass, Ryan
    Nov 24 2026: dark grey insides "will look extremely odd as wreckage" on a pearl ship)"""
    try:
        return float(faction_interior(fac).get('wall_max', WALL_MAX))
    except KeyError:
        return WALL_MAX


def faction_interior(fac):
    """the faction's interior block from faction_looks.json (roles, unlit, strip, core, glow, zone_tint, light_area_max)"""
    global _LOOKS
    if _LOOKS is None:
        import os
        here = os.path.dirname(os.path.abspath(__file__))
        _LOOKS = json.load(open(os.path.join(here, '..', '..', '..', '..', 'godot', 'fx', 'faction_looks.json')))
    key = LOOKS_KEY.get(str(fac).lower())
    if key is None or 'interior' not in _LOOKS.get(key, {}):
        raise KeyError(f'faction {fac!r} has no "interior" block in godot/fx/faction_looks.json')
    return _LOOKS[key]['interior']


def roles_for(fac, trim_of):
    """role_material()'s role table for the faction: colour, light and zone tints from faction_looks.json, the trim set per role
    from the stack (trim_of: role -> trim key; Blender-only plumbing)"""
    t = faction_interior(fac)
    return {r: dict(rgb=tuple(rgb), trim=trim_of.get(r, 'main'), light=r not in t.get('unlit', []), tint=t.get('zone_tint', {}))
            for r, rgb in t['roles'].items()}


def green_leak(c):
    """Eclipse: green must be the lowest channel (teal and lime both fail; no absolute floor)"""
    return c[1] > min(c[0], c[2]) * 1.02 and max(c) > 1e-5


def magenta(c):
    return c[0] > c[1] * 1.3 and c[2] > c[1] * 1.3 and max(c) > 1e-5


def lime(c):
    return c[1] > c[0] * 1.05 and c[1] > c[2] * 2.0 and max(c) > 1e-5


# a faction's own zone roles over the shared table (here, not in the stack, so check_export.py reads the same mapping)
FACTION_ZONES = dict(chorus=dict(engroom='organ', machinery='organ', core='gland', frame='bone', deck='organ'))   # no metal rooms


def role_of(zone, zones=None):
    """the zone's role: the faction's own override (its INSIDE_ZONES) first, then the shared table; never a silent default"""
    r = (zones or {}).get(zone) or ZONE_ROLE.get(zone)
    if r is None:
        raise KeyError(f'interior zone {zone!r} has no role: add it to interior_trim.ZONE_ROLE or the stack\'s INSIDE_ZONES')
    return r


def _jitter(zone):
    """a fixed small value shift per zone, within TINT_MAX (seeded by the name, so every bake is the same)"""
    h = int(hashlib.sha1(zone.encode()).hexdigest()[:6], 16) / float(0xFFFFFF)
    return 1 + (h - 0.5) * TINT_MAX


def wall_warning(fac, role, zone, value, wall_max):
    """R555 (Ryan Dec 6 2026): a room's albedo over the wall value guide is a look number, so it is a warning line for the
    sheet (judged by eye), never a fail; bone and glass (EXEMPT) are not held to it"""
    if role in EXEMPT or value <= wall_max:
        return None
    return f'WARNING: {fac}: interior role {role} ({zone}) albedo {value:.3f} is over the {wall_max} wall value guide (judge by eye)'


def fit_strength(want, mean, cap, area_fit=True, role=''):
    """a lit trim's strength: by default fitted down so its area light sits just under the faction's guide (cap). This fit sets
    today's approved Glasswright crystal room glow (strength about 0.73 to 0.81, Ryan Nov 24), so it stays the default; a trim
    that sets area_fit False on its strip or glow takes its strength as written (R556: the guide never stops a brighter pick;
    check_export.py then shows a warning line). Issue 3095: the fit is never silent; a fitted-down strength prints a line"""
    if not area_fit or mean <= 0:
        return want
    got = min(want, cap * 0.98 / mean)
    if got < want:
        print(f'trim {role or "?"} strength fitted from {want:.3f} to {got:.3f} to the area guide; '
              f'set area_fit False to keep the pick (R556)')
    return got


def role_material(name, fac, zone, roles, trims, core=None, zones=None):
    """the Interior Kit V2 material for one kit zone (R420): its role's colour from the faction's role table (roles: role ->
    dict(rgb linear, trim key into trims, light True|False, tint rgb multiplier)), the role's trim maps, light only from the
    trim's own maps inside EMISSION_AREA_MAX, and an HDR light on the core alone (core: (rgb, strength))"""
    role = role_of(zone, zones or FACTION_ZONES.get(fac))
    if role not in roles:
        raise KeyError(f'{fac}: interior role {role!r} (zone {zone!r}) has no entry in the stack\'s INSIDE_ROLES')
    r = roles[role]; j = _jitter(zone); wall_max = wall_max_of(fac)
    tint = r.get('tint', {}).get(zone, (1.0, 1.0, 1.0))
    rgb = tuple(c * j * t for c, t in zip(r['rgb'], tint))
    w = wall_warning(fac, role, zone, sum(rgb) / 3, wall_max)      # R555: a look number warns, never stops the bake
    if w: print('[interior_trim]', w, flush=True)
    spec = trims.get(zone) or trims[r.get('trim', 'main')]      # a zone may carry its own trim (the Glasswrights' lit crystals)
    if zone in SERVICE_LENSES:
        # A whole diffuser on each lens, independent of the wall strip atlas.
        spec = dict(style='fixture', size=256, seed=3156,
                    glow=dict(rgb=faction_interior(fac)['cut']['light'], strength=SERVICE_STRENGTH, area_fit=False))
    emission = strength = None; light = bool(r.get('light', True))
    if role == 'core':
        if spec.get('style') == 'fixture':
            light = True
        else:
            if core is None: raise ValueError(f'{fac}: the core zone {zone!r} needs the faction core light')
            emission = (tuple(core[0]), float(core[1])); light = False
    elif light:
        ims = images(fac, spec, spec.get('size', SIZE))
        if ims['emission'] is None:
            light = False
        else:
            mean = sum(ims['emission'].get('mean_linear', [0, 0, 0])) / 3
            want = spec.get('strip', spec.get('glow', {})).get('strength', 1.0)
            cap = min(EMISSION_AREA_MAX, faction_interior(fac).get('light_area_max', EMISSION_AREA_MAX))
            strength = fit_strength(want, mean, cap, spec.get('strip', spec.get('glow', {})).get('area_fit', True),
                                    f'{role} ({zone})')
    m = trim_material(name, fac, spec, rgb, emission=emission, strip_strength=strength, light=light)
    m['interior_role'] = role; m['interior_zone'] = zone
    return m
