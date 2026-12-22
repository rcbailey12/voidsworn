# Voidsworn asteroid library: sculpted high-poly rocks (GLB) + game low-poly (hull JSON format) per rock type.
# usage (bpy module): python3 rockgen.py <out_dir> [types] [count]
# Issue 4273 (R492): the battle board's solid moon and comet holes, 3 cratered moonlets and 2 pitted comet nuclei, written
# in the game's own rock format (godot/world/rocks: position, normal and COLOR_0 only, no UVs and no textures) and
# registered in its rocks.json. The same seed always gives the same bytes:
#   blender -b --factory-startup -P tools/blender/rockgen.py -- --heroes godot/world/rocks
import sys, os, json, base64, math, random, importlib.util
ARGV = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else sys.argv[1:]
HEROES = '--heroes' in ARGV
if HEROES: ARGV.remove('--heroes')
OUT = ARGV[0]; TYPES = (ARGV[1].split(',') if len(ARGV) > 1 else ['carbon', 'stone', 'crystal', 'ice']); COUNT = int(ARGV[2]) if len(ARGV) > 2 else 8
SUB = int(os.environ.get('ROCK_SUB', '0'))
import bpy, bmesh, numpy as np
from mathutils import Vector, Matrix, noise
from mathutils.kdtree import KDTree
os.makedirs(OUT, exist_ok=True)
# per type: base subdiv, elongation range, big-shape noise, crater count/size, strata, fine roughness, crystal spikes, low-poly tris
P = {
 'carbon':  dict(sub=7, elong=(1.0, 1.7), lump=.32, lumpf=1.3, craters=(10, 22), crad=(.08, .3), strata=0, rough=.035, spikes=0, tris=2400),
 'stone':   dict(sub=7, elong=(1.1, 2.0), lump=.26, lumpf=1.0, craters=(4, 10), crad=(.1, .35), strata=.06, rough=.025, spikes=0, tris=2400, facet=.22),
 'crystal': dict(sub=6, elong=(1.0, 1.5), lump=.22, lumpf=1.2, craters=(3, 7), crad=(.08, .25), strata=0, rough=.02, spikes=(7, 14), tris=3000, facet=.12),
 'ice':     dict(sub=7, elong=(1.0, 1.6), lump=.2, lumpf=.9, craters=(2, 6), crad=(.12, .4), strata=0, rough=.012, spikes=0, tris=2000, cracks=.03),
}
def fbm(p, oct=5, lac=2.0, g=.5):
    a, f, s = 1.0, 1.0, 0.0
    for _ in range(oct): s += a * noise.noise(p * f); a *= g; f *= lac
    return s
def make_rock(kind, seed):
    q = P[kind]; rnd = random.Random(seed); off = Vector((rnd.uniform(-99, 99), rnd.uniform(-99, 99), rnd.uniform(-99, 99)))
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bm = bmesh.new(); bmesh.ops.create_icosphere(bm, subdivisions=(SUB or q['sub']), radius=1.0)
    el = rnd.uniform(*q['elong']); sq = rnd.uniform(.7, 1.0)
    craters = [(Vector((rnd.gauss(0, 1), rnd.gauss(0, 1), rnd.gauss(0, 1))).normalized(), rnd.uniform(*q['crad'])) for _ in range(rnd.randint(*q['craters']))]
    sdir = Vector((rnd.gauss(0, 1), rnd.gauss(0, 1), rnd.gauss(0, 1))).normalized()
    facets = [(Vector((rnd.gauss(0, 1), rnd.gauss(0, 1), rnd.gauss(0, 1))).normalized(), rnd.uniform(.72, .95)) for _ in range(rnd.randint(3, 7))] if q.get('facet') else []
    for v in bm.verts:
        n = v.co.normalized(); p = n * 1.0
        r = 1.0 + q['lump'] * fbm(p * q['lumpf'] + off, 4)
        # chunky planar breaks (fractured faces) for stone/crystal
        for fn, d in facets:  # planar fracture faces: clamp the surface onto the plane n.fn = d
            h = n.dot(fn)
            if h > .05 and r * h > d: r = d / h + q['facet'] * .04 * fbm(p * 14 + off, 2)
        # craters: bowl + raised rim
        for cn, cr in craters:
            a = math.acos(max(-1, min(1, n.dot(cn)))) / cr
            if a < 1.0: r -= .12 * cr * (1 - a * a) ** 1.5 * 3
            elif a < 1.6: r += .05 * cr * math.sin((a - 1) / .6 * math.pi) * 3
        if q['strata']: r += q['strata'] * (abs(math.sin(n.dot(sdir) * 22 + fbm(p * 3 + off, 2) * 2)) - .5) * .5
        if q.get('cracks'): r -= q['cracks'] * max(0, .08 - abs(noise.noise(p * 4 + off))) * 12
        r += q['rough'] * fbm(p * 9 + off, 4) + q['rough'] * .5 * fbm(p * 30 + off, 3)
        v.co = Vector((n.x * r * el, n.y * r * sq, n.z * r))
    me = bpy.data.meshes.new('rock'); bm.to_mesh(me); bm.free(); ob = bpy.data.objects.new('rock', me); bpy.context.collection.objects.link(ob)
    if q['spikes']:  # crystal clusters growing out of the rock
        for i in range(rnd.randint(*q['spikes'])):
            bpy.ops.mesh.primitive_cone_add(vertices=6, radius1=rnd.uniform(.08, .2), radius2=0.0, depth=rnd.uniform(.4, .9))
            c = bpy.context.active_object; d = Vector((rnd.gauss(0, 1), rnd.gauss(0, 1), rnd.gauss(0, 1))).normalized()
            c.rotation_mode = 'QUATERNION'; c.rotation_quaternion = Vector((0, 0, 1)).rotation_difference(d)
            dep = c.dimensions.z; c.location = Vector((d.x * el, d.y * sq, d.z)) * (.95 + q['lump'] * .3) + d * dep * .25
        for o in bpy.context.scene.objects: o.select_set(True)
        bpy.context.view_layer.objects.active = ob; bpy.ops.object.join(); bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    return ob
def to_json(ob, path, tris):
    me = ob.data; P0 = np.array([v.co[:] for v in me.vertices])
    mn, mx = P0.min(0), P0.max(0); c = (mn + mx) / 2; L = (mx - mn)[0]
    for v in me.vertices: v.co = ((np.array(v.co[:]) - c) / L).tolist()
    me.update(); hp = os.path.splitext(path)[0] + '_hi.glb'
    bpy.ops.object.select_all(action='DESELECT'); ob.select_set(True); bpy.context.view_layer.objects.active = ob
    bpy.ops.export_scene.gltf(filepath=hp, use_selection=True, export_format='GLB', export_normals=True, export_apply=True)
    d = ob.modifiers.new('dec', 'DECIMATE'); d.ratio = min(1.0, tris / max(1, len(me.polygons))); bpy.ops.object.modifier_apply(modifier='dec')
    bm = bmesh.new(); bm.from_mesh(me); bmesh.ops.triangulate(bm, faces=bm.faces); bm.to_mesh(me); bm.free()
    for p in me.polygons: p.use_smooth = True
    me.update()
    pos = np.array([v.co[:] for v in me.vertices], np.float32); nor = np.array([v.normal[:] for v in me.vertices], np.float32)
    idx = np.array([list(p.vertices) for p in me.polygons], np.uint32).ravel(); nv = len(pos)
    ext = np.abs(pos).max(0) + 1e-6
    js = {'v': 1, 'ext': ext.tolist(), 'size': (pos.max(0) - pos.min(0)).tolist(), 'n': nv, 't': int(len(idx) // 3), 'i32': nv >= 65535, 'rock': 1,
          'p': base64.b64encode(np.round(pos / ext * 32767).astype(np.int16).tobytes()).decode(), 'q': base64.b64encode(np.round(nor * 127).astype(np.int8).tobytes()).decode(),
          'i': base64.b64encode((idx.astype(np.uint16) if nv < 65535 else idx).tobytes()).decode()}
    json.dump(js, open(path, 'w')); return js['t']
# ---------------------------------------------------------------- solid board bodies (issue 4273)
# Each body is a star-shaped surface over a fine icosphere, sculpted big to small so a young crater cuts an old one, then
# thinned by Blender's Decimate, which keeps triangles on the rims. Normals and COLOR_0 come from the fine sculpt.
# COLOR_0 is the library's: R open sky (cavity AO), G crater or pit floor, B fresh ridge and cliff, A a broad patch.
HERO_SUB, HERO_TRIS, HERO_LO_TRIS = 8, 24000, 2400
# name, family, seed, semi-axes, planar breaks (direction, share of the reach kept), named craters (direction, angular radius, depth)
MOONLETS = [
 ('moonlet_00', 4273, (1.0, .80, .90), [((-.82, .30, .48), .80)],
  [((.34, .80, .50), .56, .36), ((-.62, .74, .10), .30, .34), ((.78, .26, -.56), .34, .36), ((-.34, .46, .82), .24, .36), ((.05, -.6, .8), .40, .30)]),
 ('moonlet_01', 4319, (1.0, .70, .80), [((.70, .55, -.45), .82), ((-.2, -.3, .93), .86)],
  [((-.60, .72, .34), .46, .38), ((-.12, .88, -.46), .36, .36), ((.52, .72, .46), .31, .38), ((.93, .28, .22), .27, .34), ((-.86, -.05, -.50), .42, .32)]),
 ('moonlet_02', 4391, (1.0, .76, .86), [((.38, .86, -.34), .84), ((-.90, .10, -.42), .82), ((.2, -.2, .96), .88)],
  [((-.28, .84, .46), .42, .38), ((.60, .62, .50), .35, .36), ((.18, .72, -.67), .29, .36), ((-.84, .46, -.28), .32, .36), ((.90, -.12, -.40), .38, .32)]),
]
# name, seed, lobes (centre, semi-axes), neck softness, pits (direction, angular radius, depth)
NUCLEI = [   # every lobe holds the origin, so the surface stays a clean function of direction and never smears along a ray
 ('comet_nucleus_00', 5273, [((-.34, -.03, .02), (.60, .54, .60)), ((.42, .10, -.06), (.48, .46, .44))], .09,
  [((-.62, .74, .26), .24, .44), ((-.26, .88, -.40), .18, .50), ((.74, .60, .30), .20, .48), ((-.86, .40, -.32), .20, .42), ((.62, .74, -.26), .13, .46), ((-.50, .34, .80), .21, .42)]),
 ('comet_nucleus_01', 5381, [((-.40, .06, .06), (.56, .50, .52)), ((.04, -.05, -.05), (.36, .36, .42)), ((.46, .04, .08), (.52, .42, .44))], .06,
  [((-.78, .56, .28), .21, .46), ((-.44, .86, -.26), .17, .48), ((.20, .92, .32), .13, .46), ((.84, .50, -.20), .17, .46), ((.60, .60, .53), .14, .44), ((-.62, .16, .76), .20, .40)]),
]

def rock_library():
    """the game's own generator (godot/world/tools/rockgen.py): its noise, smoothing and glb writer, so every rock file is one format"""
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'godot', 'world', 'tools', 'rockgen.py')
    spec = importlib.util.spec_from_file_location('voidsworn_rock_library', path)
    lib = importlib.util.module_from_spec(spec); spec.loader.exec_module(lib)
    return lib

def unit(v):
    v = np.asarray(v, float); return v / np.linalg.norm(v)

def dig(R, low, D, nz, c, rho, depth, age, pit=False):
    """one impact (or, with pit, one steep-walled comet sinkhole): it wipes what was there, then adds bowl, rim and ejecta"""
    ang = np.arccos(np.clip(D @ unit(c), -1, 1))
    near = ang < rho * 2.6
    d = D[near]; u = ang[near] / (rho * (1 + .10 * nz.fbm(d * (1.1 / rho) + 3.0, 2)))
    f = 1 - .65 * age; h = rho * depth * f
    wipe = np.clip((1.08 - u) / .3, 0, 1) * .8
    r = R[near] * (1 - wipe) + low[near] * wipe
    if pit:   # a flat dusty floor under a near-vertical wall
        bowl = 1 / (1 + np.exp((u - .84) / .055)); rim = .10 * np.exp(-((u - 1.02) / .12) ** 2)
        shape = -bowl + rim
    else:     # simple bowl; big ones get a flatter floor, slumped wall terraces and a central peak
        big = np.clip((rho - .22) / .14, 0, 1)
        bowl = np.where(u < 1, 1 - u ** (2 + 1.6 * big), 0)
        lip = np.where(u < 1, np.exp(-((u - 1) / .13) ** 2), np.exp(-((u - 1) / .24) ** 2))
        rim = (.36 + .10 * nz.fbm(d * (2.2 / rho), 2)) * lip * f
        terrace = big * .07 * np.sin(u * 21) * np.clip((u - .5) / .15, 0, 1) * np.clip((1 - u) / .1, 0, 1)
        peak = big * .30 * np.exp(-(u / .15) ** 2)
        blanket = .07 * np.where(u > 1, np.maximum(u, 1) ** -3, 0) * np.clip((2.6 - u) / .6, 0, 1)
        shape = -bowl + rim + terrace + peak + blanket
    R[near] = r + h * shape
    return near, np.clip(bowl, 0, 1) * f, rim / .36 * f if not pit else rim / .10

def impacts(R, W, lib, D, nz, r, named, count, smallest, pit=False):
    """named craters first (the shape a player remembers), then a power-law crowd from large to small"""
    floor = np.zeros(len(D)); rim = np.zeros(len(D)); low = lib.smooth(W, R, 60)
    sizes = np.sort(np.minimum(.24, smallest * (1 - r.random(count)) ** (-1 / 1.7)))[::-1]
    jobs = [(c, rho, k, .0) for c, rho, k in named] + [(lib.rand_dir(r), rho, r.uniform(.26, .40), r.random()) for rho in sizes]
    for i, (c, rho, k, age) in enumerate(jobs):
        if i == len(named): low = lib.smooth(W, R, 30)   # the crowd sits on the big bowls instead of filling them
        near, b, e = dig(R, low, D, nz, c, rho, k, age, pit and i < len(named))
        floor[near] = np.maximum(floor[near] * (1 - .7 * (b > .02)), b); rim[near] = np.maximum(rim[near] * (1 - .8 * b), e)
    base = lib.smooth(W, R, 60); over = R - base   # rims that cross would pile into spikes: they round off instead
    return np.where(over > 0, base + .055 * np.tanh(over / .055), R), floor, np.clip(rim, 0, 1)

def moonlet(lib, D, W, seed, axes, breaks, named):
    r = np.random.default_rng(seed); nz = lib.Noise(seed)
    warp = np.stack([nz.fbm(D * .9 + o, 3) for o in (0., 31.7, 63.1)], -1)
    d = D + warp * .34; d /= np.linalg.norm(d, axis=1, keepdims=True)
    R = 1 / np.sqrt(np.sum((d / np.array(axes)) ** 2, 1)) * (1 + .15 * nz.fbm(D * 1.5 + 5, 4))
    whole = R.copy()
    for n, keep in breaks:   # old collisions sheared a face off: this is what keeps the outline from being a ball
        dn = D @ unit(n); reach = np.max(R * dn)
        R = lib.smin(R, np.where(dn > 1e-3, reach * keep / np.maximum(dn, 1e-3), 1e9), .07)
    sheared = np.clip((whole - R) / .06, 0, 1)
    R = R * (1 + .030 * (nz.ridged(D * 3.0 + 2) - .55))
    R, floor, rim = impacts(R, W, lib, D, nz, r, named, 170, .045)
    R = R * (1 + .010 * nz.fbm(D * 15 + 9, 3))
    return R, floor, np.clip(.24 + .72 * rim + .18 * sheared - .16 * floor, 0, 1), nz

def nucleus(lib, D, W, seed, lobes, soft, named):
    r = np.random.default_rng(seed); nz = lib.Noise(seed)
    warp = np.stack([nz.fbm(D * 1.5 + o, 3) for o in (0., 31.7, 63.1)], -1)
    d = D + warp * .20; d /= np.linalg.norm(d, axis=1, keepdims=True)
    each = [lib.ray_ellipsoid(d, np.array(c), np.array(a)) for c, a in lobes]
    R = each[0]
    for x in each[1:]: R = -lib.smin(-R, -x, soft)
    neck = np.exp(-((np.sort(np.stack(each), 0)[-1] - np.sort(np.stack(each), 0)[-2]) / .10) ** 2)   # where two lobes meet
    R = R * (1 + .24 * nz.fbm(D * 2.1 + 5, 4))
    # crags: layered cliffs. The surface height snaps toward shelves whose level wanders, so the steps never ring the body
    lay = R * 9 + 2.6 * nz.fbm(D * 1.7 + 11, 3); step = np.floor(lay) + np.clip((lay - np.floor(lay) - .62) / .30, 0, 1)
    rugged = np.clip(.35 + 1.3 * nz.fbm(D * 1.3 + 21, 2), 0, 1) * (1 - .8 * neck)
    R = R + (step - lay) / 9 * .8 * rugged
    R = R * (1 + .11 * (nz.ridged(D * 3.6 + 2) - .55) * (1 - .7 * neck))
    cliff = np.clip((lay - np.floor(lay) - .62) / .30, 0, 1); cliff = 4 * cliff * (1 - cliff) * rugged
    R, floor, rim = impacts(R, W, lib, D, nz, r, named, 90, .035, True)
    R = R * (1 + .016 * nz.fbm(D * 12 + 9, 4) * (1 - .6 * neck))
    return R, floor, np.clip(.16 + .55 * cliff + .45 * rim - .12 * floor - .10 * neck, 0, 1), nz

def fine_sphere():
    bm = bmesh.new(); bmesh.ops.create_icosphere(bm, subdivisions=HERO_SUB, radius=1.0); bm.verts.ensure_lookup_table()
    D = np.array([v.co[:] for v in bm.verts], float); F = np.array([[v.index for v in f.verts] for f in bm.faces], np.int64); bm.free()
    return D / np.linalg.norm(D, axis=1, keepdims=True), F

def corner_normals(P, F):
    fn = np.cross(P[F[:, 1]] - P[F[:, 0]], P[F[:, 2]] - P[F[:, 0]]); N = np.zeros_like(P)
    for j in range(3): np.add.at(N, F[:, j], fn)
    return N / (np.linalg.norm(N, axis=1, keepdims=True) + 1e-12)

def thin(P, F, tris):
    """Blender's Decimate (collapse) on the sculpt, back as points and triangles"""
    me = bpy.data.meshes.new('hero'); me.from_pydata(P.tolist(), [], F.tolist()); me.update()
    ob = bpy.data.objects.new('hero', me); bpy.context.collection.objects.link(ob); bpy.context.view_layer.objects.active = ob
    m = ob.modifiers.new('dec', 'DECIMATE'); m.ratio = tris / len(F); m.use_collapse_triangulate = True
    bpy.ops.object.modifier_apply(modifier='dec')
    p = np.array([v.co[:] for v in me.vertices], float); f = np.array([q.vertices[:] for q in me.polygons], np.int64)
    bpy.data.objects.remove(ob, do_unlink=True); bpy.data.meshes.remove(me)
    return p, f

def make_heroes(out):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    lib = rock_library(); D, F = fine_sphere(); W = lib.adjacency(F, len(D))
    path = os.path.join(out, 'rocks.json'); man = json.load(open(path, encoding='utf-8'))
    jobs = [(n, 'moonlet', moonlet, rest) for n, *rest in MOONLETS] + [(n, 'nucleus', nucleus, rest) for n, *rest in NUCLEI]
    man['rocks'] = [e for e in man['rocks'] if e['name'] not in {j[0] for j in jobs}]
    for name, family, sculpt, rest in jobs:
        R, floor, fresh, nz = sculpt(lib, D, W, *rest)
        P = D * R[:, None]; P -= (P.max(0) + P.min(0)) * .5; P /= np.abs(P).max()
        N = corner_normals(P, F); rr = np.linalg.norm(P, axis=1)
        s1 = lib.smooth(W, rr, 24); s2 = lib.smooth(W, rr, 220)
        cav = np.clip(1 - 8 * np.maximum(s1 - rr, 0) - 3.2 * np.maximum(s2 - rr, 0), .18, 1)
        C = np.stack([cav, np.clip(floor, 0, 1), fresh, np.clip(.5 + .9 * nz.fbm(D * 1.3 + 40, 3), 0, 1)], 1)
        soft = np.stack([lib.smooth(W, N[:, j], 2) for j in range(3)], 1)
        tree = KDTree(len(P))
        for i, p in enumerate(P): tree.insert(p, i)
        tree.balance()
        for suffix, tris in (('', HERO_TRIS), ('_lo', HERO_LO_TRIS)):
            p, f = thin(P, F, tris); at = np.array([tree.find(q)[1] for q in p])
            p -= (p.max(0) + p.min(0)) * .5; p /= np.abs(p).max()   # thinning trims the tips: the longest half stays exactly 1
            n = soft[at] if not suffix else corner_normals(p, f); n = n / np.linalg.norm(n, axis=1, keepdims=True)
            lib.write_glb(os.path.join(out, name + suffix + '.glb'), p.astype(np.float32), n.astype(np.float32), C[at], f, name + suffix)
            if not suffix: ext = (p.max(0) - p.min(0)).tolist()
            print('hero', name + suffix, 'points', len(p), 'tris', len(f), flush=True)
        man['rocks'].append({'name': name, 'family': family, 'ext': [round(x, 3) for x in ext]})
    with open(path, 'w', encoding='utf-8', newline='\n') as fh: json.dump(man, fh, indent=1)

if HEROES:
    make_heroes(OUT)
else:
    for kind in TYPES:
        for i in range(COUNT):
            code = 'R%s%02d' % (kind[:2].upper(), i); ob = make_rock(kind, sum(map(ord, kind)) * 1000 + i * 7919)
            t = to_json(ob, os.path.join(OUT, code + '.json'), P[kind]['tris']); print('rock', code, kind, 'tris', t, flush=True)
