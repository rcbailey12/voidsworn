# Eclipse (deathless) identity supplement FS-deathless (issue 2916 run 3).
# Ryan, Dec 5 2026 01:52 UTC, on the run 2 paint-over sheets (project files board/1205/2916r2/): "Build those three"; Eclipse
# FS-deathless is "violet port rows, faint edge light, smoked glass in the existing bands". Ryan, Dec 4 12:44 UTC: a supplement
# of small repeated functional detail on the existing surface (R540: smooth machined bands, thin etched lines), never a motif
# (no corona, no core cap), never paint (one-model rule, Dec 4 20:12 UTC). Violet only (R372): every light here is a zone the
# Eclipse stack already draws violet on the shared emission map (lens: a port, its centre a little lighter; corona: a thin line).
# What this kit file gives an Eclipse sheet, all laid on a band the hull already has and built as hull (it tears with its skin):
#   glass_band(K, ...)   a smoked-glass inlay set along a band: a dark glossy pane (zone esmoke) a hair proud of the machined
#                        skin, between thin violet-metal lips (gunv)
#   edge_light(K, ...)   the faint edge light: a hairline corona strip along the glass band's upper lip
#   ports(K, ...)        a row of small round violet ports seen through the smoked glass: a gunv bezel and a violet lens
#                        (zone lens), one hull object per port so the stack draws each one's own centre-to-rim falloff
# The sheet says where (it knows its own bands); this file says what each detail is and its sizes, so every Eclipse hull that
# takes the pass gets the same glass, edge light and ports at the same scale.
import math
from mathutils import Vector

# sizes in world units at the Eclipse cruiser scale (E12 is 14.5 long)
GLASS = dict(h=0.044, t=0.006, lip=0.008, lip_t=0.010)
EDGE = dict(w=0.007, t=0.006)      # a hairline: thinner than the rim's corona line (0.034), so it reads faint
PORT = dict(r=0.012, bezel=0.005, t=0.008, n=12)
SMOKE_RGB = (0.010, 0.006, 0.016)      # schematic review colour; the stack's esmoke zone is the finish


def smoke_material():
    """the sheet's review material for the smoked glass (the bake repaints it: esmoke is a zone of eclipse/stack.py). Made
    here, not in the shared sheet kit's MATS table, so the hashed kit.py stays untouched"""
    import bpy
    m = bpy.data.materials.get('esmoke')
    if m is not None:
        return m
    m = bpy.data.materials.new('esmoke'); m.use_nodes = True; b = m.node_tree.nodes.get('Principled BSDF')
    b.inputs['Base Color'].default_value = (*SMOKE_RGB, 1); b.inputs['Roughness'].default_value = 0.08
    b.inputs['Metallic'].default_value = 0.0
    m.diffuse_color = (*SMOKE_RGB, 1)
    return m


def _strip(pts, nrms, ups, lo, hi, t, sink=0.002):
    """a band strip along pts on the surface: from lo to hi along each point's up vector, t proud of the surface along its
    normal (and sunk `sink` under it so no gap shows): four vertices a station (base lo, base hi, top hi, top lo)"""
    V, F = [], []
    for p, n, u in zip(pts, nrms, ups):
        p, n, u = Vector(p), Vector(n), Vector(u)
        for q in (p + u * lo - n * sink, p + u * hi - n * sink, p + u * hi + n * t, p + u * lo + n * t):
            V.append(tuple(q))
    for i in range(len(pts) - 1):
        for j in range(4):
            a, b = i * 4 + j, i * 4 + (j + 1) % 4
            F.append((a, b, b + 4, a + 4))
    F.append((3, 2, 1, 0)); o = (len(pts) - 1) * 4; F.append((o, o + 1, o + 2, o + 3))
    return V, F


def glass_band(K, name, pts, nrms, ups):
    """the smoked glass along one band: the pane, and a violet-metal lip above and below it. pts: the band's centre line"""
    smoke_material()
    g, lip = GLASS['h'] / 2, GLASS['lip']
    K._obj(name + '_glass', *_strip(pts, nrms, ups, -g, g, GLASS['t']), 'esmoke', grp='hull')
    V, F = [], []
    for lo, hi in ((g, g + lip), (-g - lip, -g)):
        v, f = _strip(pts, nrms, ups, lo, hi, GLASS['lip_t'])
        o = len(V); V += v; F += [tuple(x + o for x in q) for q in f]
    K._obj(name + '_lips', V, F, 'gunv', grp='hull')


def edge_light(K, name, pts, nrms, ups):
    """the faint edge light: a hairline corona strip on the glass band's upper lip (kit.strip's four-vertex stations, so the
    stack draws it as a corona line: soft across, its brightness varying along it)"""
    off = GLASS['h'] / 2 + GLASS['lip'] / 2
    K.strip(name, [tuple(Vector(p) + Vector(u) * off + Vector(n) * GLASS['lip_t']) for p, n, u in zip(pts, nrms, ups)],
            w=EDGE['w'], t=EDGE['t'], normals=nrms, m='corona', grp='hull')


def _disc(c, n, r, t, k):
    n = Vector(n).normalized(); u = n.orthogonal().normalized(); w = n.cross(u)
    ring = [c + (u * math.cos(2 * math.pi * i / k) + w * math.sin(2 * math.pi * i / k)) * r for i in range(k)]
    V = [tuple(p) for p in ring] + [tuple(p + n * t) for p in ring]
    F = [tuple(range(k))[::-1], tuple(range(k, 2 * k))] + [(i, (i + 1) % k, k + (i + 1) % k, k + i) for i in range(k)]
    return V, F


def ports(K, name, pts, nrms):
    """a row of round violet ports on the glass: each a gunv bezel ring and a violet lens just proud of the glass"""
    made = 0
    bez_V, bez_F = [], []
    for i, (p, n) in enumerate(zip(pts, nrms)):
        c = Vector(p) + Vector(n) * (GLASS['t'] - 0.001)
        v, f = _disc(c, n, PORT['r'] + PORT['bezel'], PORT['t'] * 0.7, PORT['n'])
        o = len(bez_V); bez_V += v; bez_F += [tuple(x + o for x in q) for q in f]
        K._obj('%s_%d' % (name, i), *_disc(c, n, PORT['r'], PORT['t'], PORT['n']), 'lens', grp='hull')
        made += 1
    if bez_V:
        K._obj(name + '_bezels', bez_V, bez_F, 'gunv', grp='hull')
    return made
