# Meridian Directorate (hegemony) identity supplement FS-hegemony (issue 2916 run 3).
# Ryan, Dec 5 2026 01:52 UTC, on the run 2 paint-over sheets (project files board/1205/2916r2/): "Build those three"; Meridian
# FS-hegemony is "blue-white window rows and thin blue-steel seam inlay, no badge". Ryan, Dec 4 12:44 UTC: a supplement, "like
# Meridian a. Not every faction would have a giant motif": small, repeated, functional detail on the existing surface (R540
# flush panels and engraved seams), never a motif, never paint (one-model rule, Dec 4 20:12 UTC).
# What this kit file gives a Meridian sheet:
#   window_groups(K, ...)  short orderly groups of the kit's own lit window clusters (parts.slit: a bevelled alloy frame, integral
#                          mullions, and blue-white panes set below the plating): at most one group in each panel module of the grid, or with
#                          per_band at most one in each band-delimited hull module, the same group repeated along the hull. Never one long porthole line down the side (RULEBOOK 4.1): each group is a
#                          crew block's windows, a module wide at most, broken at every module band and every fitting.
#   seam_inlay(K, ...)     a thin polished blue-steel inlay strip (zone hinlay, stack.py) laid in a seam the hull already has
#                          (the flank band's edges, the deck-edge chamfer), broken where the module bands cross it.
# The sheet says where (it knows its own sections); this file says what the detail is and its sizes, so every Meridian hull
# that takes the pass gets the same windows and the same inlay at the same scale.
import math
from mathutils import Vector

# sizes in world units at the Meridian capital scale (H10 is 21.0 long)
WINDOW = dict(w=0.30, h=0.07, fr=0.023, depth=0.010, back=0.040, pane=-0.034, recess=0.021)
POCKET_DEPTH = 0.029   # blind cut: the pane is behind the alloy face, but the shell stays closed
GROUP_GAP = 0.10        # between two clusters of one group
INLAY = dict(w=0.034, t=0.012)   # a fine line: half the blue line's width (0.07) so the light still leads
BAND_CLEAR = 0.22       # no window or inlay this close to a module band's centre (the bands are 0.26 wide)


def _clear(x, bands, stops, half):
    """True when a detail half wide at station x keeps off every band (BAND_CLEAR) and every stop (x, radius)"""
    if any(abs(x - b) < BAND_CLEAR + half for b in bands):
        return False
    return not any(abs(x - s) < r + half for s, r in stops)


def group_stations(x0, x1, bands, stops, per_group=1, pitch=0.6, phase=0.0, per_band=False, report=None):
    """the x stations of each cluster, [[x, ...], ...] one list per group. Candidates step a `pitch` grid from x1 - pitch / 2
    aft to x0 (H10's panel module grid), each group `per_group` clusters wide and kept clear of bands and stops, so a grid cell
    holds at most one group. per_band: at most one group in each band-delimited hull module (between two module bands, or a band
    and x0 / x1), the clear candidate nearest that module's centre (Artoo on PR 3235: the grid alone put two groups in one rail
    module). report, a list: gets (module x lo, module x hi, chosen x or None) for each module, so a blocked one is on record."""
    span = per_group * WINDOW['w'] + (per_group - 1) * GROUP_GAP + 2 * WINDOW['fr']
    cands = []
    x = x1 - pitch / 2 - phase
    while x > x0 + pitch / 2 - 1e-6:
        if _clear(x, bands, stops, span / 2):
            cands.append(x)
        x -= pitch
    if per_band:
        edges = sorted({x0, x1} | {b for b in bands if x0 < b < x1})
        picked = []
        for lo, hi in zip(edges, edges[1:]):
            inside = [c for c in cands if lo < c < hi]
            best = min(inside, key=lambda c: abs(c - (lo + hi) / 2)) if inside else None
            if report is not None:
                report.append((round(lo, 3), round(hi, 3), None if best is None else round(best, 3)))
            if best is not None:
                picked.append(best)
        cands = sorted(picked, reverse=True)
    out = []
    for x in cands:
        first = x + (per_group - 1) * (WINDOW['w'] + GROUP_GAP) / 2
        out.append([first - i * (WINDOW['w'] + GROUP_GAP) for i in range(per_group)])
    return out


def window_groups(K, HP, tag, groups, surface, pockets, inv='fs_windows', note=''):
    """Set the low frame on the skin and record its blind pocket in the same local frame."""
    up = Vector((0, 0, 1))
    for g, xs in enumerate(groups):
        for i, x in enumerate(xs):
            p, nrm = surface(x)
            if p is None:
                continue
            fid = '%s%d%s' % (tag, g, 'abcdefgh'[i])
            K._surface_part(fid, HP.pocket_slit(**WINDOW), p, nrm, up, inv,
                            'recessed window cluster, three blue-white panes', 'slit', 'designed', note, aperture=0.5)
            pockets.append(HP.frame(p, up - nrm * up.dot(nrm), nrm))


def cut_window_pockets(HP, hull, pockets):
    """Cut the viewport seats after plating. One cutter per host leaves a closed shell and no cutter in the build."""
    if not pockets:
        return
    import bpy
    w, h = WINDOW['w'] * .5 + .002, WINDOW['h'] * .5 + .002
    verts, faces = HP._zblock(-h, h, -w, w, -POCKET_DEPTH, .045)
    cut_verts, cut_faces = [], []
    for transform in pockets:
        offset = len(cut_verts)
        cut_verts.extend(transform @ Vector(v) for v in verts)
        cut_faces.extend(tuple(offset + i for i in f) for f in faces)
    mesh = bpy.data.meshes.new('viewport pocket tools')
    mesh.from_pydata(cut_verts, [], cut_faces)
    cutter = bpy.data.objects.new('viewport pocket tools', mesh)
    bpy.context.scene.collection.objects.link(cutter)
    boolean = hull.modifiers.new('blind viewport pockets', 'BOOLEAN')
    boolean.operation = 'DIFFERENCE'
    boolean.solver = 'EXACT'
    boolean.object = cutter
    bpy.context.view_layer.update()
    bpy.context.view_layer.objects.active = hull
    # Solidify comes first. Applying both keeps downstream stages on the same closed skin.
    for modifier in list(hull.modifiers):
        bpy.ops.object.modifier_apply(modifier=modifier.name)
    bpy.data.objects.remove(cutter, do_unlink=True)
    bpy.data.meshes.remove(mesh)



def seam_inlay(K, name, x0, x1, bands, stops, at, step=0.25):
    """a thin polished blue-steel inlay along a seam from x1 (fore) to x0 (aft), cut into runs at every band and stop.
    at(x) -> (point on the seam, outward normal). Each run is one hull object (zone hinlay), so it tears with its module."""
    xs = []
    x = x1
    while x >= x0 - 1e-6:
        xs.append(x)
        x -= step
    if xs[-1] > x0 + 1e-6:
        xs.append(x0)
    runs, cur = [], []
    for x in xs:
        if _clear(x, bands, stops, 0.0):
            cur.append(x)
        elif cur:
            runs.append(cur); cur = []
    if cur:
        runs.append(cur)
    made = 0
    for k, run in enumerate(runs):
        if len(run) < 2 or run[0] - run[-1] < 0.4:
            continue
        pts, nrms = [], []
        for x in run:
            p, nrm = at(x)
            pts.append(tuple(p)); nrms.append(tuple(nrm))
        K.strip('%s_%d' % (name, k), pts, w=INLAY['w'], t=INLAY['t'], normals=nrms, m='hinlay', grp='hull')
        made += 1
    return made
