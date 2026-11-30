"""Issue 2436 impact layer recipe (R492, RULEBOOK 6.9a): the baked pieces of a weapon hit on a hull.

bake_weapons.py OUT --recipe tools/blender/vfx/weapon_layers/impact.py [--kinds a,b] [--cpu] [--tile N] [--samples N]

Every kind here is custom (plain Cycles, no Mantaflow). The contact core and the torpedo's gas wash reuse the PC-baked
Mantaflow "impact" atlas, so they have no kind here. All pieces are white or near white (the runtime tints them with the
colour the caller passes from faction_looks.json). Directional pieces start at (0, -0.55), where the runtime puts the
contact (fx_weapons._weapon_gas shifts the quad 0.42 of its size along the axis), and read outward along +Y. Round
pieces (the wound glow) sit on the tile centre and are drawn flat-on.

  lw_impact_threads_<fam>  a spray of curved, slowing, cooling spark threads, one shape per weapon family:
                           torp (wide crown with a few hanging points), rockets (smaller crown), macro (a skip fan off
                           the plate), lance (slow molten beads that curl), gauss (a narrow fast jet). Every thread bends
                           at least 0.9 rad over its length; none is a straight needle.
  lw_impact_glints         Glasswright glass: crossed-sliver glints that twinkle and drift out on curved paths.
  lw_impact_embers         slow cooling points that drift off the plate and fade (fewer and slower than the threads).
  lw_impact_debris         the graded throw as real meshes: two big plates peel slowly, mid plates tumble, chips fan out
                           fast; hot at birth, cooling to dark lit pieces.
  lw_impact_shards         the same throw for glass hulls: thin crystal slivers, no heat, no soot.
  lw_impact_wound          the wound glow on the plate: a white-hot core that shrinks fast inside a wider ragged glow
                           that cools and thins over the clip.
  lw_impact_gauss_jet      the gauss exit wound: a hot tapered jet that shoots out along the slug's line, thins and cools.
"""
import math, os, random, sys
sys.path.insert(0, os.path.dirname(__file__))
import bpy
from mathutils import Vector, Euler
import common as C

ORIGIN = Vector((0.0, -0.55, 0.0))
LIMIT = 1.85    # half tile is 2.0 (ortho 4): every piece keeps inside its tile with a margin

THREADS = dict(custom=True, piece='threads')
KINDS = {
    'lw_impact_threads_torp': dict(THREADS, n=44, cone=1.25, reach=2.6, bend=(1.0, 2.6), life=(0.45, 1.0), bevel=.020,
                                   drag=(2.2, 3.6), hang=9, seed=11),
    'lw_impact_threads_rockets': dict(THREADS, n=28, cone=1.1, reach=2.2, bend=(1.0, 2.4), life=(0.40, 0.95), bevel=.017,
                                      drag=(2.4, 3.8), hang=4, seed=12),
    'lw_impact_threads_macro': dict(THREADS, n=30, cone=0.62, reach=2.6, bend=(0.9, 2.2), life=(0.40, 0.95), bevel=.016,
                                    drag=(2.6, 4.0), hang=0, seed=13),
    'lw_impact_threads_lance': dict(THREADS, n=16, cone=0.9, reach=1.6, bend=(2.2, 3.6), life=(0.65, 1.0), bevel=.034,
                                    drag=(1.6, 2.4), hang=5, seed=14),
    'lw_impact_threads_gauss': dict(THREADS, n=20, cone=0.36, reach=2.6, bend=(0.9, 1.8), life=(0.35, 0.85), bevel=.014,
                                    drag=(3.0, 4.4), hang=0, seed=15),
    'lw_impact_glints': dict(custom=True, piece='glints', n=22, cone=1.0, reach=2.2, seed=21),
    'lw_impact_embers': dict(custom=True, piece='embers', n=16, cone=1.0, reach=1.6, seed=22),
    'lw_impact_debris': dict(custom=True, piece='debris', plates=2, mids=5, chips=12, glass=False, seed=31),
    'lw_impact_shards': dict(custom=True, piece='debris', plates=2, mids=4, chips=10, glass=True, seed=32),
    'lw_impact_wound': dict(custom=True, piece='wound', seed=41),
    'lw_impact_gauss_jet': dict(custom=True, piece='jet', threads=10, seed=51),
}


# ---------------------------------------------------------------- materials

def glow_mat(name, strength=6.0):
    """Emission whose brightness and coverage follow the object's colour (ob.color.r): one material, any number of
    threads cooling at their own pace. Alpha follows the glow so the thickness channel reads it."""
    m = bpy.data.materials.new(name); m.use_nodes = True; nt = m.node_tree; nt.nodes.clear()
    out = nt.nodes.new('ShaderNodeOutputMaterial'); em = nt.nodes.new('ShaderNodeEmission')
    info = nt.nodes.new('ShaderNodeObjectInfo'); sep = nt.nodes.new('ShaderNodeSeparateColor')
    mix = nt.nodes.new('ShaderNodeMixShader'); tr = nt.nodes.new('ShaderNodeBsdfTransparent')
    em.inputs['Color'].default_value = (1, 1, 1, 1); em.inputs['Strength'].default_value = strength
    nt.links.new(info.outputs['Color'], sep.inputs[0]); nt.links.new(sep.outputs[0], mix.inputs['Fac'])
    nt.links.new(tr.outputs[0], mix.inputs[1]); nt.links.new(em.outputs[0], mix.inputs[2])
    nt.links.new(mix.outputs[0], out.inputs['Surface'])
    if hasattr(m, 'blend_method'):
        m.blend_method = 'BLEND'
    return m


def chunk_mat(name, glass):
    """A solid lit piece whose heat (emission) follows ob.color.r. Glass: pale, glossy, and a faint stored light."""
    m = bpy.data.materials.new(name); m.use_nodes = True; nt = m.node_tree
    bs = nt.nodes['Principled BSDF']
    bs.inputs['Base Color'].default_value = (0.92, 0.94, 0.97, 1) if glass else (0.78, 0.78, 0.78, 1)
    bs.inputs['Roughness'].default_value = 0.12 if glass else 0.55
    bs.inputs['Metallic'].default_value = 0.0 if glass else 0.7
    info = nt.nodes.new('ShaderNodeObjectInfo'); sep = nt.nodes.new('ShaderNodeSeparateColor')
    mul = nt.nodes.new('ShaderNodeMath'); mul.operation = 'MULTIPLY'; mul.inputs[1].default_value = 2.0 if glass else 5.0
    nt.links.new(info.outputs['Color'], sep.inputs[0]); nt.links.new(sep.outputs[0], mul.inputs[0])
    bs.inputs['Emission Color'].default_value = (1, 1, 1, 1)
    nt.links.new(mul.outputs[0], bs.inputs['Emission Strength'])
    return m


def disc_mat(name, ragged):
    """A flat round glow: a spherical gradient (object space) through a ramp, ragged at the rim by a noise. Its
    brightness and coverage follow ob.color.r, its radius the object scale."""
    m = bpy.data.materials.new(name); m.use_nodes = True; nt = m.node_tree; nt.nodes.clear()
    out = nt.nodes.new('ShaderNodeOutputMaterial'); em = nt.nodes.new('ShaderNodeEmission')
    tc = nt.nodes.new('ShaderNodeTexCoord'); gr = nt.nodes.new('ShaderNodeTexGradient'); gr.gradient_type = 'SPHERICAL'
    noise = nt.nodes.new('ShaderNodeTexNoise'); noise.inputs['Scale'].default_value = 3.2
    noise.inputs['Detail'].default_value = 4.0
    warp = nt.nodes.new('ShaderNodeMath'); warp.operation = 'MULTIPLY_ADD'
    warp.inputs[1].default_value = ragged; warp.inputs[2].default_value = -ragged * 0.5
    add = nt.nodes.new('ShaderNodeMath'); add.operation = 'ADD'
    ramp = nt.nodes.new('ShaderNodeValToRGB'); el = ramp.color_ramp.elements
    el[0].position = 0.0; el[0].color = (0, 0, 0, 1); el[1].position = 0.75; el[1].color = (1, 1, 1, 1)
    p = el.new(0.35); p.color = (0.35, 0.35, 0.35, 1)
    info = nt.nodes.new('ShaderNodeObjectInfo'); sep = nt.nodes.new('ShaderNodeSeparateColor')
    fac = nt.nodes.new('ShaderNodeMath'); fac.operation = 'MULTIPLY'
    mix = nt.nodes.new('ShaderNodeMixShader'); tr = nt.nodes.new('ShaderNodeBsdfTransparent')
    nt.links.new(tc.outputs['Object'], gr.inputs['Vector']); nt.links.new(tc.outputs['Object'], noise.inputs['Vector'])
    nt.links.new(noise.outputs['Fac'], warp.inputs[0]); nt.links.new(gr.outputs['Fac'], add.inputs[0])
    nt.links.new(warp.outputs[0], add.inputs[1]); nt.links.new(add.outputs[0], ramp.inputs['Fac'])
    nt.links.new(info.outputs['Color'], sep.inputs[0])
    nt.links.new(ramp.outputs['Color'], fac.inputs[0]); nt.links.new(sep.outputs[0], fac.inputs[1])
    em.inputs['Color'].default_value = (1, 1, 1, 1); em.inputs['Strength'].default_value = 5.0
    nt.links.new(fac.outputs[0], mix.inputs['Fac'])
    nt.links.new(tr.outputs[0], mix.inputs[1]); nt.links.new(em.outputs[0], mix.inputs[2])
    nt.links.new(mix.outputs[0], out.inputs['Surface'])
    if hasattr(m, 'blend_method'):
        m.blend_method = 'BLEND'
    return m


# ---------------------------------------------------------------- shared motion

def slowing(t, drag):
    """0..1 distance along a path at clip time t (0..1) for a piece that slows under drag."""
    return (1.0 - math.exp(-drag * t)) / (1.0 - math.exp(-drag))


def fit(pts):
    """Scale a path about the origin so it stays inside the tile."""
    k = 1.0
    for q in pts:
        for o, v in ((ORIGIN.x, q.x - ORIGIN.x), (ORIGIN.y, q.y - ORIGIN.y)):
            if abs(v) > 1e-6:
                room = (LIMIT - o) if v > 0 else (LIMIT + o)
                k = min(k, room / abs(v))
    return pts if k >= 1.0 else [ORIGIN + (q - ORIGIN) * k for q in pts]


def along(pts, s):
    """The point at fraction s (0..1) of a polyline's length."""
    seg = [(pts[i + 1] - pts[i]).length for i in range(len(pts) - 1)]
    total = sum(seg); want = max(0.0, min(1.0, s)) * total
    for i, L in enumerate(seg):
        if want <= L or i == len(seg) - 1:
            return pts[i].lerp(pts[i + 1], 0.0 if L <= 0 else min(1.0, want / L))
        want -= L
    return pts[-1].copy()


def direction(rng, cone):
    """A direction in the XY plane within cone of +Y, foreshortened by a random tilt out of the plane."""
    a = max(-cone, min(cone, rng.gauss(0.0, cone * 0.55)))
    tilt = rng.uniform(0.6, 1.0)
    return Vector((math.sin(a), math.cos(a), 0.0)), tilt


def clear_frame(objs):
    for ob in objs:
        data = ob.data
        bpy.data.objects.remove(ob, do_unlink=True)
        if data is not None and data.users == 0:
            if isinstance(data, bpy.types.Curve):
                bpy.data.curves.remove(data)
            elif isinstance(data, bpy.types.Mesh):
                bpy.data.meshes.remove(data)
    objs.clear()


def glow_ball(name, p, r, mat, b):
    me = bpy.data.meshes.new(name)
    ob = bpy.data.objects.new(name, me); bpy.context.scene.collection.objects.link(ob)
    import bmesh
    bm = bmesh.new(); bmesh.ops.create_uvsphere(bm, u_segments=10, v_segments=6, radius=r); bm.to_mesh(me); bm.free()
    me.materials.append(mat); ob.location = p; ob.color = (b, b, b, 1)
    return ob


# ---------------------------------------------------------------- the pieces

def threads(cfg, rng, mat):
    """Thread specs: a curved path each, its drag, life, width and brightness."""
    out = []
    for j in range(cfg['n']):
        f = rng.random()                       # 0 slow and heavy .. 1 fast and fine
        d, tilt = direction(rng, cfg['cone'])
        L = cfg['reach'] * (0.45 + 0.55 * f ** 0.8) * tilt
        bend = rng.uniform(*cfg['bend']) * (1.0 if rng.random() < 0.5 else -1.0) * (1.25 - 0.35 * f)
        pts = fit(C.bent_path(ORIGIN, d, L, bend, steps=24, rng=rng))
        out.append(dict(pts=pts, drag=rng.uniform(*cfg['drag']), life=rng.uniform(*cfg['life']) * (0.75 + 0.25 * f),
                        bevel=cfg['bevel'] * (1.25 - 0.5 * f), shutter=0.10 + 0.06 * f, hot=0.75 + 0.25 * f))
    return out


def draw_threads(specs, t, mat, objs, tag):
    for j, s in enumerate(specs):
        if t >= s['life']:
            continue
        head = slowing(t, s['drag']); tail = slowing(max(0.0, t - s['shutter']), s['drag'])
        tail = max(tail, head - 0.35)          # tails stay short: no long straight streaks
        if head - tail < 0.01:
            tail = max(0.0, head - 0.01)
        pts = [along(s['pts'], head + (tail - head) * i / 7.0) for i in range(8)]   # head first: thickest at the head
        ob = C.thread('%s%02d' % (tag, j), pts, s['bevel'], mat)
        b = s['hot'] * (1.0 - t / s['life']) ** 1.3
        ob.color = (b, b, b, 1); objs.append(ob)


def bake_threads(kind, cfg, folder, sc):
    rng = random.Random(cfg['seed']); mat = glow_mat('thread')
    specs = threads(cfg, rng, mat)
    hang = []
    for j in range(cfg.get('hang', 0)):        # a few slow points that hang in the blast and cool
        d, tilt = direction(rng, cfg['cone'] * 0.8)
        pts = fit(C.bent_path(ORIGIN, d, cfg['reach'] * rng.uniform(0.25, 0.5) * tilt, rng.uniform(1.0, 2.0), 12, rng))
        hang.append(dict(pts=pts, r=cfg['bevel'] * rng.uniform(1.4, 2.2), life=rng.uniform(0.8, 1.0), at=rng.uniform(0.04, 0.2)))
    objs = []

    def frame(i):
        clear_frame(objs); t = (i + 0.5) / C.FRAMES
        draw_threads(specs, t, mat, objs, 'th')
        for j, h in enumerate(hang):
            if h['at'] <= t < h['life']:
                u = (t - h['at']) / (h['life'] - h['at'])
                objs.append(glow_ball('hp%02d' % j, along(h['pts'], slowing(u, 2.0)), h['r'], mat, 0.9 * (1.0 - u) ** 1.1))
    C.render_frames(sc, folder, frame)
    return dict(threads=len(specs), hang=len(hang))


def bake_points(kind, cfg, folder, sc, glints):
    """Embers (soft round points) or glass glints (crossed slivers that twinkle), drifting out on curved paths."""
    rng = random.Random(cfg['seed']); mat = glow_mat('point', 7.0 if glints else 5.0)
    specs = []
    for j in range(cfg['n']):
        d, tilt = direction(rng, cfg['cone'])
        L = cfg['reach'] * rng.uniform(0.3, 1.0) * tilt
        pts = fit(C.bent_path(ORIGIN, d, L, rng.uniform(1.0, 2.4) * (1 if rng.random() < 0.5 else -1), 16, rng))
        specs.append(dict(pts=pts, life=rng.uniform(0.55, 1.0), r=rng.uniform(0.018, 0.034) * (1.3 if glints else 1.0),
                          drag=rng.uniform(1.6, 3.0), phase=rng.uniform(0, math.tau), spin=rng.uniform(0, math.pi)))
    objs = []

    def frame(i):
        clear_frame(objs); t = (i + 0.5) / C.FRAMES
        for j, s in enumerate(specs):
            if t >= s['life']:
                continue
            p = along(s['pts'], slowing(t, s['drag'])); cool = (1.0 - t / s['life']) ** 1.2
            if not glints:
                objs.append(glow_ball('em%02d' % j, p, s['r'] * (1.0 - 0.4 * t), mat, cool))
                continue
            tw = 0.35 + 0.65 * abs(math.sin(s['phase'] + t * 22.0))   # a glint flashes as it turns
            for arm in range(2):
                ob = glow_ball('gl%02d%d' % (j, arm), p, s['r'], mat, cool * tw)
                ob.scale = (0.22, 3.2 * tw + 0.6, 0.22); ob.rotation_euler = (0, 0, s['spin'] + arm * math.pi / 2 + t * 3.0)
                objs.append(ob)
    C.render_frames(sc, folder, frame)
    return dict(points=len(specs), glints=glints)


def rock(name, rng, size, flat, glass, mat):
    """A small irregular chunk: a displaced, squashed icosphere (plate) or a tapered sliver (glass)."""
    import bmesh
    me = bpy.data.meshes.new(name); bm = bmesh.new()
    if glass:
        bmesh.ops.create_cone(bm, cap_ends=True, segments=3, radius1=size * 0.35, radius2=0.0, depth=size * 2.4)
    else:
        bmesh.ops.create_icosphere(bm, subdivisions=1, radius=size)
    for v in bm.verts:
        v.co *= rng.uniform(0.7, 1.25)
        if not glass:
            v.co.z *= flat
    bm.to_mesh(me); bm.free()
    ob = bpy.data.objects.new(name, me); bpy.context.scene.collection.objects.link(ob); me.materials.append(mat)
    return ob


def bake_debris(kind, cfg, folder, sc):
    rng = random.Random(cfg['seed']); glass = cfg['glass']; mat = chunk_mat('chunk', glass)
    ld = bpy.data.lights.new('key', 'AREA'); ld.energy = 420; ld.size = 4
    key = bpy.data.objects.new('key', ld); sc.collection.objects.link(key); key.location = (-3, 2, 5)
    key.rotation_euler = (Vector((0, 0, 0)) - key.location).to_track_quat('-Z', 'Y').to_euler()
    pieces = []
    # graded: big plates peel off slowly with a gentle tumble, mid plates tumble, chips fan out fast and spin
    for grade, count, size, flat, reach, cone, tumble, drag in (
            ('plate', cfg['plates'], 0.15, 0.22, 1.3, 0.55, 2.0, 1.4),
            ('mid', cfg['mids'], 0.08, 0.35, 2.0, 0.8, 6.0, 2.0),
            ('chip', cfg['chips'], 0.04, 0.55, 2.5, 1.05, 14.0, 2.8)):
        for j in range(count):
            d, tilt = direction(rng, cone)
            L = reach * rng.uniform(0.6, 1.0) * tilt
            pts = fit(C.bent_path(ORIGIN, d, L, rng.uniform(0.3, 0.8) * (1 if rng.random() < 0.5 else -1), 12, rng))
            ob = rock('%s%02d' % (grade, j), rng, size * rng.uniform(0.8, 1.2), flat, glass, mat)
            axis = Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), rng.uniform(-1, 1))).normalized()
            pieces.append(dict(ob=ob, pts=pts, drag=drag * rng.uniform(0.85, 1.15), tumble=tumble * rng.uniform(0.7, 1.3),
                               axis=axis, rot0=Euler((rng.uniform(0, 6.3), rng.uniform(0, 6.3), rng.uniform(0, 6.3))),
                               cool=rng.uniform(0.35, 0.6)))

    def frame(i):
        t = (i + 0.5) / C.FRAMES
        for s in pieces:
            ob = s['ob']; ob.location = along(s['pts'], slowing(t, s['drag']))
            e = s['rot0'].copy(); e.x += s['axis'].x * s['tumble'] * t; e.y += s['axis'].y * s['tumble'] * t
            e.z += s['axis'].z * s['tumble'] * t; ob.rotation_euler = e
            heat = max(0.0, 1.0 - t / s['cool']) ** 1.5    # hot at birth, cooling to a lit dark piece
            ob.color = (heat, heat, heat, 1)
            # the throw thins out at the end of the clip so the runtime's late fade finds nothing left
            ob.scale = (1.0,) * 3 if t < 0.8 else ((1.0 - (t - 0.8) / 0.2) * 0.9 + 0.1,) * 3
    C.render_frames(sc, folder, frame)
    return dict(pieces=len(pieces), glass=glass)


def bake_wound(kind, cfg, folder, sc):
    """A white-hot core that shrinks fast inside a wider ragged glow that cools and thins (flat-on, tile centre)."""
    glow = glow_disc('glow', 0.35); core = glow_disc('core', 0.12); core.location.z = 0.3

    def frame(i):
        t = (i + 0.5) / C.FRAMES
        r = 1.35 + 0.25 * t; glow.scale = (r, r * 0.9, 1); b = (1.0 - t) ** 1.1 * 0.8; glow.color = (b, b, b, 1)
        rc = 0.55 * max(0.0, 1.0 - t / 0.4) ** 0.7 + 0.001; core.scale = (rc, rc, 1)
        bc = max(0.0, 1.0 - t / 0.4) ** 1.2; core.color = (bc, bc, bc, 1)
        glow.rotation_euler = (0, 0, t * 0.6)
    C.render_frames(sc, folder, frame)
    return dict(discs=2)


def glow_disc(name, ragged):
    bpy.ops.mesh.primitive_circle_add(vertices=48, radius=1.0, fill_type='NGON', location=(0, 0, 0))
    ob = bpy.context.object; ob.name = name; ob.data.materials.append(disc_mat(name, ragged))
    return ob


def bake_jet(kind, cfg, folder, sc):
    """The gauss exit: a hot tapered jet along +Y that shoots out, thins and cools, with a few tight curved threads."""
    rng = random.Random(cfg['seed']); mat = glow_mat('jet', 7.0)
    bpy.ops.mesh.primitive_cone_add(vertices=24, radius1=1.0, radius2=0.0, depth=1.0, location=(0, 0, 0))
    jet = bpy.context.object; jet.data.materials.append(mat)
    jet.rotation_euler = (-math.pi / 2, 0, 0)       # apex along +Y
    sheath = glow_ball('sheath', ORIGIN, 1.0, glow_mat('sheath', 2.0), 0.2)
    specs = threads(dict(n=cfg['threads'], cone=0.3, reach=1.9, bend=(0.9, 1.6), life=(0.3, 0.7), bevel=.012,
                         drag=(3.0, 4.4)), rng, mat)
    objs = []

    def frame(i):
        clear_frame(objs); t = (i + 0.5) / C.FRAMES
        L = 2.2 * slowing(min(1.0, t / 0.35), 3.0) + 0.05; w = 0.16 * (1.0 - t) ** 0.8 + 0.01
        jet.scale = (w, w, L); jet.location = ORIGIN + Vector((0, L * 0.5, 0))
        b = max(0.0, 1.0 - t / 0.75) ** 1.3; jet.color = (b, b, b, 1)
        sheath.scale = (w * 1.5, L * 0.5, w * 1.5); sheath.location = ORIGIN + Vector((0, L * 0.45, 0))
        sheath.color = (b * 0.2, b * 0.2, b * 0.2, 1)
        draw_threads(specs, t, mat, objs, 'jt')
    C.render_frames(sc, folder, frame)
    return dict(threads=len(specs))


def bake(kind, cfg, out, args, render_device):
    sc = C.scene(); names = C.setup_render(sc, args, render_device)
    folder = out / kind; piece = cfg['piece']
    if piece == 'threads':
        extra = bake_threads(kind, cfg, folder, sc)
    elif piece in ('glints', 'embers'):
        extra = bake_points(kind, cfg, folder, sc, piece == 'glints')
    elif piece == 'debris':
        extra = bake_debris(kind, cfg, folder, sc)
    elif piece == 'wound':
        extra = bake_wound(kind, cfg, folder, sc)
    else:
        extra = bake_jet(kind, cfg, folder, sc)
    return C.record(kind, names, piece=piece, **extra)
