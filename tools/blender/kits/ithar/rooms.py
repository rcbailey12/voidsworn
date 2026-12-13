# Glasswright rooms (Ryan, Nov 23 2026: "why don't the glasswrights ships have actual interiors like other ships?"; his picks:
# a mix, real decks and rooms so the ship reads as a ship plus crystal machinery as the Glasswright touch; dim like every other
# faction; pearl and smoked glass with the leaf colours only on the lit crystals; GA1, GL1, GP1, GS1 and CD5, craft stay hollow).
#
# hull.insides() keeps what it builds (the layered glass decks, the open annealed frames, the braided light cores). This adds the
# rooms around them, as K.room boxes the shared Interior Kit V2 pass (build_sheets/interior_kit.py) furnishes like every other
# faction's rooms, in the Glasswright shapes (hexagonal crystal machinery, lit leaf-colour crystals) and the faction's role
# colours from godot/fx/faction_looks.json "interior". Every room sits in one compartment (no room crosses a break, ships.md
# 5.17) and in one bay between two of the annealed frames, so the glass rings read as the bulkheads between rooms. Three bands:
#   between the two decks   two rows, port and starboard, flanking the light-core trunk on the centreline (stores holds and
#                           stored-light machinery in turn)
#   above the top deck      one centreline row: the song bridge forward, crew galleries behind it
#   under the bottom deck   one centreline row: the crystal heart in the longest compartment, the drive resonators aft, the
#                           lens stores forward, stored-light racks between
# half_w(x), half_h(x), x0, x1, breaks, breach_x, decks, frames, y0 and tag are hull.insides()'s own arguments, so the rooms sit
# where its decks and frames do; ENV is the starting envelope. Room boxes fit to the actual inner glass before dressing.
import math
import os

DEBUG = os.environ.get('GW_ROOMS_DEBUG') == '1'

GAP = 0.04          # of the ship's length either side of a break: hull.insides() keeps its decks off the break by the same
TH = 0.004          # of the ship's length: the clearance off the deck glass and the frame rings
MINH = 0.009        # of the ship's length: the lowest or narrowest room worth placing (GP1's pods are 2.6 high on a 14.5 hull)
MINL = 0.03         # of the ship's length: the shortest bay worth a room
LONG = 0.12         # of the ship's length: a bay with no ring in it is split into rooms about this long
EDGE = 0.008        # of the ship's length: the wall gap between two rooms split from one bay
ENV = 1.12          # the rooms' envelope, of hull.insides()'s half beam and height (its frame rings stand at 0.8 of them)
CLEAR = 0.003       # of ship length: gap from the inner glass for the box and everything inside it


def _facets(outline, courses, hollow=True):
    """Sweep a counterclockwise YZ outline along X. Each course gives X and
    radial scale. A closed profile makes a bezel, an open one a solid lens.
    """
    n = len(outline)
    verts = [(x, y*r, z*r) for x, r in courses for y, z in outline]
    faces = []
    for k in range(len(courses) if hollow else len(courses) - 1):
        a, b = k*n, ((k+1) % len(courses))*n
        for i in range(n):
            j = (i+1) % n
            faces.append((a+i, a+j, b+j, b+i))
    if not hollow:
        faces.extend((tuple(reversed(range(n))), tuple(range(len(verts)-n, len(verts)))))
    return verts, faces


def optical_gallery(c, d, bays, tube, path_tube, fixture, sockets, lamps):
    """A lancet vault around each pair of optical guides. Dimensions are
    fractions of a fitted bay so even the tapering end galleries stay clear.
    """
    # Bezier shoulders meet at a pointed ridge. A narrow shadow channel
    # separates the two chamfered beads of the porcelain moulding.
    quarter = [(.466*(1-t**2), .48*t*(1.24-.24*t)) for t in (j/12 for j in range(13))]
    upper = quarter + [(-y, z) for y, z in reversed(quarter[:-1])]
    vault = upper + [(y, -z) for y, z in reversed(upper[1:-1])]
    flutes = _facets(vault, ((-.055, .98), (-.043, 1), (.043, 1), (.055, .98),
                             (.055, .943), (.041, .925), (.057, .902), (.057, .874),
                             (.043, .85), (-.043, .85), (-.057, .874), (-.057, .902),
                             (-.041, .925), (-.055, .943)))
    inlay = _facets(vault, ((.042, .925), (.053, .938), (.053, .910)))
    # Polished facets stay planar. The dark collet and two raised amber
    # retaining wires sit just proud of the cut shoulders of the prism.
    lens = [(.064*math.cos(a), .139*math.sin(a)) for a in (math.tau*j/16 for j in range(16))]
    collet = _facets(lens, ((-.048, 1.02), (-.034, 1.16), (.034, 1.16), (.048, 1.02),
                            (.048, .86), (-.048, .86)))
    wire = _facets(lens, ((-.007, 1.14), (0, 1.21), (.007, 1.14)))
    prism = _facets(lens, ((-.495, .29), (-.45, .53), (-.33, 1), (-.27, 1), (-.16, .84),
                           (.16, .84), (.27, 1), (.33, 1), (.45, .53), (.495, .29)), hollow=False)
    dx = d.x / bays
    t = min(dx, d.y, d.z)
    for i in range(bays):
        x = c.x + (i + .5 - bays/2)*dx

        def point(u, v, w):
            return x + u*dx, c.y + v*d.y, c.z + w*d.z

        def seat(part, u=0, v=0):
            verts, faces = part
            return [point(u+a, v+b, z) for a, b, z in verts], faces

        yield 'frame', seat(flutes)
        yield 'hardware', seat(inlay)
        for sign in (-1, 1):
            yield 'hardware', tube(point(-.5, 0, sign*.445), point(.5, 0, sign*.445), .012*t, 10)
        for side in (-1, 1):
            y = side*.331
            yield 'crystal', seat(prism, v=y)
            for u in (-.30, .30):
                yield 'socket', seat(collet, u, y)
                for offset in (-.026, .026):
                    yield 'hardware', seat(wire, u+offset, y)
                for sign in (-1, 1):
                    # A sweeping flying buttress springs from each retaining
                    # collar to the next rib, with a gold thread on its intrados.
                    for zone, radius, inset in (('frame', .022, 0), ('hardware', .008, .027)):
                        arc = [point(u*(1-h*h), side*(.331-.21*h*h),
                                     sign*(.15+.48*h-.22*h*h-inset)) for h in (j/8 for j in range(9))]
                        yield zone, path_tube(arc, radius*t, 8, (1, 0, 0))
            # Recessed inspection lights look down the gallery from both
            # faces of each jamb. Twin buses skirt the diffuser and terminate
            # in the outermost seats instead of crossing the emitting surface.
            for sign in (-1, 1):
                if bays > 1:
                    a = -.058 if i == 0 else -.5
                    b = .058 if i == bays-1 else .5
                    yield 'hardware', tube(point(a, side*.432, sign*.118),
                                           point(b, side*.432, sign*.118), .010*t, 10)
                fixture(sockets, lamps, point(sign*.054, side*.431, 0), (0, 0, 1),
                        (sign, 0, 0), .138*d.z, .031*d.y, .025*t)
                for zone, h, r in (('frame', .19, .024), ('hardware', .224, .011)):
                    yield zone, tube(point(-.5, y, sign*h), point(.5, y, sign*h), r*t, 10)


def end_lining(K, skin, x, inset, n, name, depth=0.14, zone='gw_smoke'):
    """Seat a smoked-glass backing inside the open end of a mosaic sleeve.
    This is fixed inner hull lining. It must still block the view down the
    sleeve while the game hides all the room meshes on an intact ship.
    """
    rim = []
    for i in range(n):
        _, y, z = skin(x, math.tau * i / n)
        k = 1 - inset / math.hypot(y, z)
        rim.append((x, y*k, z*k))
    backing = rim + [(x - depth, 0, 0), (x + depth * 9/14, 0, 0)]
    facets = []
    for i in range(n):
        j = (i + 1) % n
        facets.extend([(n, j, i), (n + 1, i, j)])
    K._obj(name, backing, facets, zone, smooth=True)


def register_skin(K, core, skin):
    """Share the sheet's skin and its modeled back layer with room placement and the build gate."""
    from room_skin_check import InnerSkin
    if not hasattr(K, 'gw_skins'):
        K.gw_skins = []
    inner = InnerSkin(core, skin)
    K.gw_skins.append(inner)
    return inner


def fit_box(skin, box, length, minh, band='mid', axis=0.0):
    """Fit a room in its bay, trying the original box first. Crown and belly rooms may move into a lobe."""
    if skin is None:
        return box
    xa, xb, ya, yb, za, zb = box
    nx = max(2, math.ceil((xb - xa) / (0.008 * length)))
    xs = [xa + (xb - xa) * i / nx for i in range(nx + 1)]
    margin = CLEAR * length

    def fits(yl, yh, zl, zh):
        # Check faces as well as corners. A box can bridge the empty part of
        # the twisted cleft even when its corners lie in the two lobes.
        return all(skin.overrun(x, yl + (yh - yl) * j / 4, z) <= -margin
                   for x in xs for j in range(5) for z in (zl, (zl + zh) / 2, zh))

    if fits(ya, yb, za, zb):
        return box
    w, h = yb - ya, zb - za
    yc, zc = (ya + yb) / 2, (za + zb) / 2
    offsets = [0.0]
    if band in ('top', 'low', 'free'):
        offsets += [side * w * i / 8 for i in range(1, 21 if band == 'free' else 11) for side in (1, -1)]
    fractions = (1.0, .85, .70, .55, .40, .30, .20)
    # Try the largest useful furnished room first, without crossing a deck.
    sizes = sorted(((max(minh, w * a), max(minh, h * b)) for a in fractions for b in fractions),
                   key=lambda wh: wh[0] * wh[1], reverse=True)
    for ww, hh in sizes:
        zl = za if band == 'top' else zb - hh if band == 'low' else zc - hh / 2
        zh = zl + hh
        for shift in offsets:
            c = yc + shift
            if band == 'mid':
                # Stay on the same side of the light-core trunk.
                c = ya + ww / 2 if yc >= axis else yb - ww / 2
            yl, yh = c - ww / 2, c + ww / 2
            if fits(yl, yh, zl, zh):
                return xa, xb, yl, yh, zl, zh
    return None


def craft_room(K, skin, name, kind, box, note):
    """Keep the craft's small contract rooms, without adding ship-sized bands."""
    xa, xb, *section = box
    c = (xa + xb) / 2
    # A solidified craft's thin tail can pinch shut. Move a small room in
    # toward midships only after trying to keep it at its authored station.
    for shift in (0.0, .25, .5, .75):
        cx = c - math.copysign((xb - xa) * shift, c)
        for f in (1.0, .8, .6, .4):
            half = (xb - xa) * f / 2
            fit = fit_box(skin, (cx - half, cx + half, *section), K.length, MINH * K.length, band='free')
            if fit:
                K.room(name, kind, *fit, note=note)
                return
    print(f'[gw_rooms] {K.code}: omitted {name}, no clearance inside the glass', flush=True)


def frame_xs(K, x0, x1, breaks, breach_x, frames):
    """where hull.insides() stands its annealed frames (the same walk, so a room never crosses a ring)"""
    clear_b, clear_r = 0.1 * K.length, 0.14 * K.length
    out = []
    for i in range(frames):
        x = x0 + (x1 - x0) * (i + 0.5) / frames
        for _ in range(4):
            near = [b for b in breaks if abs(x - b) < clear_b] + [b for b in breach_x if abs(x - b) < clear_r]
            if not near:
                break
            lim = clear_b if near[0] in breaks else clear_r
            x = near[0] + (lim + 0.01) * (1 if x >= near[0] else -1)
        if not (x0 < x < x1) or any(abs(x - b) < clear_b for b in breaks) or any(abs(x - b) < clear_r for b in breach_x):
            continue
        out.append(x)
    return sorted(out)


def _spans(K, x0, x1, breaks, gap=None):
    g = GAP * K.length if gap is None else gap
    edges = [x0] + [v for b in sorted(breaks) for v in (b - g, b + g)] + [x1]
    return [(edges[i], edges[i + 1]) for i in range(0, len(edges), 2) if edges[i + 1] - edges[i] > MINL * K.length]


def _bays(K, a, b, rings, ring_r):
    """the bays of one compartment between its frame rings, each clear of a ring by its tube radius and TH"""
    c = ring_r + TH * K.length
    cuts = [x for x in rings if a + c < x < b - c]
    edges = [a] + cuts + [b]
    bays = []
    for i in range(len(edges) - 1):
        lo = edges[i] + (c if i > 0 else TH * K.length); hi = edges[i + 1] - (c if i < len(edges) - 2 else TH * K.length)
        if hi - lo > MINL * K.length:
            n = max(1, int((hi - lo) / (LONG * K.length) + 0.5))      # a long bay (no ring in it) becomes rooms of about LONG
            e = EDGE * K.length
            step = (hi - lo + e) / n
            bays += [(lo + k * step, lo + (k + 1) * step - e) for k in range(n)]
    return bays


def _least(f, a, b, n=7):
    return min(f(a + (b - a) * i / (n - 1)) for i in range(n))


def _most(f, a, b, n=7):
    return max(f(a + (b - a) * i / (n - 1)) for i in range(n))


def rooms(K, half_w, half_h, x0, x1, breaks, breach_x=(), decks=(-0.3, 0.2), frames=8, y0=0.0, tag='', heart=True, gap=None,
          deck_z=None, deck_t=None, rings=None, ring_r=None, bands=('mid', 'top', 'low'), skin=None):
    """the Glasswright rooms for one hull (a twin hull calls it once per pod, with its y0 and tag); returns the room count.
    deck_z, deck_t: the decks' own heights and thickness when a sheet builds them itself (CD5), instead of decks as fractions
    of half_h and hull.insides()' 0.015 of the length;
    rings / ring_r: the sheet's own frame positions and tube radius when it stands its own frames (CD5); gap: the sheet's own
    clearance either side of a break (CD5 0.22); bands: which bands to fill (CD5 leaves out 'top' for its light reservoirs).
    skin: optional sheet skin, with its inner wall registered by the core builder. Older callers can omit it."""
    L = K.length
    skins = getattr(K, 'gw_skins', ())
    inner = min((s for s in skins if skin is None or s.skin is skin), key=lambda s: abs(s.y0 - y0), default=None)
    if skin is not None and inner is None:
        raise ValueError('register the sheet skin with its core before placing rooms')
    spans = _spans(K, x0, x1, breaks, gap)
    if not spans:
        return 0
    if rings is None:
        rings = frame_xs(K, x0, x1, breaks, breach_x, frames)
    if ring_r is None:
        ring_r = 0.012 * L
    zb, zt = min(decks), max(decks)
    th = TH * L; minh = MINH * L
    dk = 0.0075 * L if deck_t is None else deck_t / 2      # half the deck glass (hull.insides(): a 0.015 of the length solidify)
    spans_b = [(a, b, _bays(K, a, b, rings, ring_r)) for a, b in spans]
    if DEBUG:
        print('[gw_rooms] L %.2f spans %s rings %s' % (L, [(round(a, 2), round(b, 2)) for a, b in spans], [round(r, 2) for r in rings]), flush=True)
    spans_b = [s for s in spans_b if s[2]]
    if not spans_b:
        return 0
    longest = max(range(len(spans_b)), key=lambda i: spans_b[i][1] - spans_b[i][0])
    bow, stern = len(spans_b) - 1, 0                        # x runs stern (x0) to bow (x1)
    made = 0

    def place(nm, kind, box, band, note):
        nonlocal made
        fit = fit_box(inner, box, L, minh, band, axis=y0)
        if fit is not None:
            K.room(nm, kind, *fit, note=note)
            made += 1

    for si, (a, b, bays) in enumerate(spans_b):
        mid_bay = len(bays) // 2
        for ci, (ra, rb) in enumerate(bays):
            hw = _least(half_w, ra, rb); hh = _least(half_h, ra, rb); hx = _most(half_h, ra, rb)
            ew, eh = ENV * hw, ENV * hh                     # the rooms' ellipse in this bay
            name = lambda base: '%s%s_%d%d' % (base, tag, si, ci)
            if deck_z:
                zlo = zlo_x = min(deck_z); zhi = zhi_x = max(deck_z)
            else:
                zlo, zhi, zlo_x, zhi_x = zb * hh, zt * hh, zb * hx, zt * hx

            if DEBUG:
                print('[gw_rooms] bay %d.%d x %.2f..%.2f hw %.2f hh %.2f decks %.2f %.2f / %.2f %.2f dk %.3f th %.3f minh %.3f'
                      % (si, ci, ra, rb, hw, hh, zlo, zhi, zlo_x, zhi_x, dk, th, minh), flush=True)

            def width_at(z, frac=0.92):
                return ew * math.sqrt(max(0.0, 1 - (z / eh) ** 2)) * frac if abs(z) < eh else 0.0
            # between the decks: port and starboard rows beside the light cores (which braid within 0.30 of the beam)
            z0, z1 = zlo + dk + th, zhi - dk - th
            yi = 0.36 * hw; yo = width_at(max(abs(z0), abs(z1)))
            if 'mid' in bands and z1 - z0 > minh and yo - yi > minh:
                kind = 'hold' if (si + ci) % 2 == 0 else 'machinery'
                for s, side in ((1, 'p'), (-1, 's')):
                    lo, hi = sorted((y0 + s * yi, y0 + s * yo))
                    place(name('gw_' + kind + side), kind, (ra, rb, lo, hi, z0, z1), 'mid',
                           note='Glasswright %s beside the light-core trunk, in pearl and smoked glass' %
                                ('stores hold' if kind == 'hold' else 'stored-light machinery'))
            # above the top deck: the song bridge in the bow compartment, crew galleries elsewhere
            z0 = zhi_x + dk + th
            w = 0.45 * ew; z1 = eh * math.sqrt(max(0.0, 1 - (w / ew) ** 2)) * 0.92
            if 'top' in bands and z1 - z0 > minh:
                fore = si == bow and ci == len(bays) - 1
                kind = 'bridge' if fore else 'crew'
                place(name('gw_' + kind), kind, (ra, rb, y0 - w, y0 + w, z0, z1), 'top',
                       note='the song bridge: consoles of lit crystal under the crown' if fore else
                       'a crew gallery over the light cores, a lit crystal at every console')
            # under the bottom deck: the crystal heart, the drive resonators, the lens stores, the stored-light racks
            z1 = zlo_x - dk - th
            w = 0.45 * ew; z0 = -eh * math.sqrt(max(0.0, 1 - (w / ew) ** 2)) * 0.92
            if 'low' in bands and z1 - z0 > minh:
                if heart and si == longest and ci == mid_bay:
                    kind, note = 'core', 'the crystal heart: a lit hexagonal crystal column in collars, the ship\'s stored light'
                elif si == stern and len(spans_b) > 1:
                    kind, note = 'engroom', 'the drive resonators: hexagonal crystal columns feeding the stern optics'
                elif si == bow and len(spans_b) > 1:
                    kind, note = 'magazine', 'the lens stores: racked crystal lenses for the lances'
                else:
                    kind, note = 'machinery', 'stored-light racks with lit crystal caps'
                place(name('gw_' + kind), kind, (ra, rb, y0 - w, y0 + w, z0, z1), 'low', note=note)
    K.inside.append(dict(kind='note', name='%srooms' % (tag.strip('_') + ' ' if tag else ''),
                         note='Glasswright rooms (Ryan, Nov 23): %d rooms in three bands, one per bay between the glass '
                              'frames, furnished by the shared Interior Kit V2 in crystal shapes' % made))
    print('[gw_rooms] %s: %d rooms' % (tag or 'hull', made), flush=True)
    return made
