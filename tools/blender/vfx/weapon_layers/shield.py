"""Issue 2436, the shield layer recipe (R492, RULEBOOK 6.9a): branching arcs that crawl over a shield from the contact.

Three custom kinds, plain Cycles, no gas. Each grows a branching lightning tree from the tile centre (the contact point)
outwards over the first frames, holds it with one or two re-strikes, then fades, tips first. The runtime
(godot/fx/layers/shield.gd) draws the piece facing out along the shield normal, so tile +Y is the normal: the arms run
mostly sideways (along the skin), lean back toward -Y as the skin curves away, and only short ones leave toward +Y.

  lw_shield_arc_torp   torpedo and rockets: the biggest, slowest tree, seven arms, two levels of forks
  lw_shield_arc_shell  macro shell and every other kinetic round: five arms, one level of forks, medium speed
  lw_shield_arc_gauss  gauss slug: four short arms with a tight crackle, struck at once and gone fast

White emission only (the runtime tints with the faction's shield contact colour). Every path curves: each arm is a bent
path (common.bent_path) with a jagged midpoint crackle on top. A thin hot core plus a soft, wider sheath at low alpha, so
the thickness channel reads the glow. Every point stays inside 1.85 of the 2.0 half tile.

Smoke bake (cloud CPU):
  /home/user/bpyv/bin/python tools/blender/vfx/bake_weapons.py OUT --recipe tools/blender/vfx/weapon_layers/shield.py \
      --cpu --tile 128 --samples 4 --kinds lw_shield_arc_torp,lw_shield_arc_shell,lw_shield_arc_gauss
The real bake is the PC GPU at tile 512, 64 samples.
"""
import math, os, random, sys
sys.path.insert(0, os.path.dirname(__file__))
import bpy
from mathutils import Vector
import common

LIMIT = 1.85
# arms: count; reach: arm length range (tile units, half tile 2.0); up_cut: how much shorter an arm heading out (+Y) is;
# droop: how far the arms curl back toward -Y (radians over the arm); rough: crackle as a share of a segment;
# forks: chance an arm forks, sub: chance a fork forks again; core, sheath: bevel radii;
# grow: frames to reach full length; hold: frames held at full heat; restrike: frames that flare again; cool: fade rate.
KINDS = {
    'lw_shield_arc_torp': dict(custom=True, seed=2436, arms=7, reach=(1.30, 1.75), up_cut=0.60, droop=0.45, rough=0.20,
                               forks=0.95, sub=0.70, core=0.028, sheath=0.085, grow=7, hold=3, restrike=(8,), cool=2.4,
                               disc=0.16),
    'lw_shield_arc_shell': dict(custom=True, seed=4871, arms=5, reach=(0.95, 1.35), up_cut=0.60, droop=0.38, rough=0.22,
                                forks=0.80, sub=0.0, core=0.024, sheath=0.070, grow=4, hold=2, restrike=(5,), cool=1.9,
                                disc=0.12),
    'lw_shield_arc_gauss': dict(custom=True, seed=9157, arms=4, reach=(0.55, 0.85), up_cut=0.45, droop=0.22, rough=0.34,
                                forks=0.55, sub=0.0, core=0.020, sheath=0.055, grow=2, hold=1, restrike=(), cool=1.3,
                                disc=0.10),
    'lw_shield_break_hex': dict(custom=True, mode='hex_shards', seed=33231, count=9, spread=1.55, cool=3.2),
    'lw_shield_break_ring': dict(custom=True, mode='break_ring', seed=33232, arms=12, reach=(1.15, 1.72), cool=2.6),
}


def _crackle(pts, rough, rng):
    """Jag a smooth path: two rounds of midpoint displacement, the root held still so the arc leaves the contact."""
    for _ in range(2):
        out = [pts[0]]
        for i, (a, b) in enumerate(zip(pts, pts[1:])):
            d = b - a; ln = d.length
            side = Vector((-d.y, d.x, 0)).normalized() if ln > 1e-6 else Vector((0, 0, 0))
            k = rng.gauss(0.0, rough) * ln * (0.3 if i == 0 else 1.0)
            out.append((a + b) * 0.5 + side * k); out.append(b)
        pts = out
    return pts


def _inside(pts):
    for i, q in enumerate(pts):
        if abs(q.x) > LIMIT or abs(q.y) > LIMIT:
            return pts[:max(i, 2)]
    return pts


def _arclen(pts):
    s = [0.0]
    for a, b in zip(pts, pts[1:]):
        s.append(s[-1] + (b - a).length)
    return s


def build_tree(cfg):
    """A list of paths: dict(pts, t (0 at the root, 1 at the farthest tip, the order the leader reaches them), level)."""
    rng = random.Random(cfg['seed'])
    paths = []
    n = cfg['arms']
    for a in range(n):
        heading = (a + 0.5 + rng.uniform(-0.3, 0.3)) / n * math.tau
        heading -= 0.3 * math.sin(2.0 * heading)   # spread the arms toward the sides: the skin runs along X
        up = max(0.0, math.sin(heading))
        down = max(0.0, -math.sin(heading))
        length = rng.uniform(*cfg['reach']) * (1.0 - cfg['up_cut'] * up - 0.25 * down)
        # curl back toward -Y (the skin falls away from the camera's view of the contact)
        bend = cfg['droop'] * (-1.0 if math.cos(heading) >= 0.0 else 1.0) * rng.uniform(0.6, 1.2)
        base = common.bent_path(Vector((0, 0, 0)), (math.cos(heading), math.sin(heading), 0), length, bend, 8, rng)
        arm = _inside(_crackle(base, cfg['rough'], rng))
        paths.append(dict(pts=arm, level=0, t0=0.0, heading=heading, length=length))
        if rng.random() < cfg['forks'] and len(arm) > 8:
            j = rng.randint(len(arm) // 4, len(arm) // 2)
            s = _arclen(arm)
            fh = heading + rng.choice([-1, 1]) * rng.uniform(0.45, 0.9)
            fl = length * rng.uniform(0.35, 0.55)
            fb = common.bent_path(arm[j], (math.cos(fh), math.sin(fh), 0), fl, bend * 0.8, 6, rng)
            fork = _inside(_crackle(fb, cfg['rough'] * 1.1, rng))
            paths.append(dict(pts=fork, level=1, t0=s[j]))
            if rng.random() < cfg['sub'] and len(fork) > 6:
                j2 = rng.randint(len(fork) // 4, len(fork) // 2)
                s2 = _arclen(fork)
                sh = fh + rng.choice([-1, 1]) * rng.uniform(0.4, 0.8)
                sb = common.bent_path(fork[j2], (math.cos(sh), math.sin(sh), 0), fl * rng.uniform(0.35, 0.55), bend * 0.6, 5, rng)
                sub = _inside(_crackle(sb, cfg['rough'] * 1.2, rng))
                paths.append(dict(pts=sub, level=2, t0=s[j] + s2[j2]))
    far = max(p['t0'] + _arclen(p['pts'])[-1] for p in paths)
    for p in paths:
        p['t'] = [(p['t0'] + s) / far for s in _arclen(p['pts'])]
        phase = rng.random() * 10.0
        p['bead'] = [0.45 + 0.55 * (0.5 + 0.5 * math.sin(phase + i * 0.6) * math.sin(phase * 1.7 + i * 0.27))
                     for i in range(len(p['pts']))]
    return paths


def schedule(cfg, f):
    """(reveal 0..1, core heat, fork heat) for frame f."""
    grow, hold = cfg['grow'], cfg['hold']
    reveal = min(1.0, (f + 1) / grow)
    if f < grow + hold:
        heat = 1.0 if f >= grow - 1 else 0.85
        if f in cfg['restrike']:
            heat = 1.0
        return reveal, heat, heat
    age = f - grow - hold + 1
    heat = math.exp(-age / cfg['cool'])
    if f in cfg['restrike']:
        heat = max(heat, 0.8)
    return reveal, heat, heat * math.exp(-age / (cfg['cool'] * 0.6))   # forks go out first


def _visible(p, reveal):
    """The revealed part of a path, with its last point slid part way to the next so the head moves smoothly."""
    pts, t = p['pts'], p['t']
    keep = [q for q, tt in zip(pts, t) if tt <= reveal]
    i = len(keep)
    if 0 < i < len(pts):
        u = (reveal - t[i - 1]) / max(t[i] - t[i - 1], 1e-6)
        keep.append(pts[i - 1].lerp(pts[i], max(0.0, min(1.0, u))))
    return keep, i


def _bake_hex_shards(kind, cfg, out, args, render_device):
    """3D beveled hexagonal emitter tiles popping off a Meridian shield and tumbling outward."""
    sc = common.scene(common.FRAMES)
    names = common.setup_render(sc, args, render_device, ortho=4.0, ambient=0.0)
    sc.cycles.use_denoising = False
    rng = random.Random(cfg['seed'])
    tiles = []
    for k in range(cfg['count']):
        ang = (k + rng.uniform(-0.20, 0.20)) / cfg['count'] * math.tau
        # Start tiles already separated in a loose ring so frame 0 never merges into a solid white orb (run 2 fix 5)
        rad0 = rng.uniform(0.46, 0.84)
        speed = rng.uniform(0.62, cfg['spread'] * 0.86)
        size = rng.uniform(0.15, 0.23)
        rot0 = (rng.uniform(-0.6, 0.6), rng.uniform(-0.6, 0.6), rng.uniform(0, math.tau))
        spin = (rng.uniform(-3.6, 3.6), rng.uniform(-3.6, 3.6), rng.uniform(-2.8, 2.8))
        delay = rng.uniform(0.0, 0.06)
        tiles.append((ang, rad0, speed, size, rot0, spin, delay))
    made = []
    mats = {}

    def mat(name, strength, alpha):
        key = (name, round(strength, 2), round(alpha, 3))
        if key not in mats:
            mats[key] = common.emissive('%s_%.2f_%.3f' % key, (1, 1, 1, 1), strength, alpha)
        return mats[key]

    def add_hex_tile(idx, loc, rot, radius, heat):
        rim_v = []
        rim_f = []
        core_v = [(0.0, 0.0, 0.015)]
        core_f = []
        inner = radius * 0.72
        for j in range(6):
            a = j * (math.tau / 6.0)
            ca, sa = math.cos(a), math.sin(a)
            rim_v.append((ca * radius, sa * radius, 0.0))
            rim_v.append((ca * inner, sa * inner, 0.015))
            core_v.append((ca * inner, sa * inner, 0.015))
        for j in range(6):
            j2 = (j + 1) % 6
            rim_f.append((j * 2, j2 * 2, j2 * 2 + 1, j * 2 + 1))
            core_f.append((0, 1 + j, 1 + j2))
        for suffix, verts, faces, m in (
            ('rim', rim_v, rim_f, mat('h_rim', 9.0 * heat, min(1.0, heat * 1.35))),
            ('core', core_v, core_f, mat('h_core', 2.6 * heat, min(1.0, 0.36 * heat))),
        ):
            me = bpy.data.meshes.new(f'hex_{idx}_{suffix}')
            me.from_pydata(verts, [], faces)
            me.update()
            ob = bpy.data.objects.new(f'hex_{idx}_{suffix}', me)
            sc.collection.objects.link(ob)
            ob.location = loc
            ob.rotation_euler = rot
            me.materials.append(m)
            made.append(ob)

    def frame_of(i):
        for ob in made:
            bpy.data.objects.remove(ob, do_unlink=True)
        made.clear()
        u = (i + 0.5) / float(common.FRAMES)
        for k, (ang, rad0, speed, size, rot0, spin, delay) in enumerate(tiles):
            uf = (u - delay) / max(1.0 - delay, 1e-4)
            if uf <= 0.0:
                continue
            heat = math.sin(min(1.0, (uf + 0.12) * 5.0) * math.pi * 0.5) * math.exp(-uf * (cfg['cool'] * 0.72))
            if heat < 0.03:
                continue
            r = min(LIMIT - size, rad0 + speed * (1.0 - math.exp(-uf * 2.2)))
            loc = (math.cos(ang) * r, math.sin(ang) * r, 0.02 * (k % 3))
            rot = (rot0[0] + spin[0] * uf, rot0[1] + spin[1] * uf, rot0[2] + spin[2] * uf)
            add_hex_tile(k, loc, rot, size * (1.0 - 0.35 * uf), heat)

    common.render_frames(sc, out / kind, frame_of)
    return common.record(kind, names, mode='hex_shards', count=cfg['count'], tile=args.tile, samples=args.samples)


def _bake_break_ring(kind, cfg, out, args, render_device):
    """3D radial shatter ring of curved energy arcs and fine tendrils bursting flat across a shield breach."""
    sc = common.scene(common.FRAMES)
    names = common.setup_render(sc, args, render_device, ortho=4.0, ambient=0.0)
    sc.cycles.use_denoising = False
    rng = random.Random(cfg['seed'])
    arms = []
    for a in range(cfg['arms']):
        heading = (a + rng.uniform(-0.22, 0.22)) / cfg['arms'] * math.tau
        length = rng.uniform(*cfg['reach'])
        bend = rng.choice([-1.0, 1.0]) * rng.uniform(0.22, 0.55)
        base = common.bent_path(Vector((0, 0, 0)), (math.cos(heading), math.sin(heading), 0), length, bend, 9, rng)
        arms.append(_inside(_crackle(base, 0.16, rng)))
    made = []
    mats = {}

    def mat(name, strength, alpha):
        key = (name, round(strength, 2), round(alpha, 3))
        if key not in mats:
            mats[key] = common.emissive('%s_%.2f_%.3f' % key, (1, 1, 1, 1), strength, alpha)
        return mats[key]

    def frame_of(i):
        for ob in made:
            bpy.data.objects.remove(ob, do_unlink=True)
        made.clear()
        u = (i + 0.45) / float(common.FRAMES)
        heat = math.sin(min(1.0, (u + 0.10) * 6.0) * math.pi * 0.5) * math.exp(-u * (cfg['cool'] * 0.75))
        if heat < 0.025:
            return
        # Expanding organic shatter ring
        ring_r = 0.22 + math.sqrt(u) * 1.44
        segs = 64
        rpts = []
        for s in range(segs):
            a = s * (math.tau / segs)
            wob = 1.0 + 0.055 * math.sin(a * 6.0 + u * 4.0) + 0.03 * math.cos(a * 11.0 - u * 3.0)
            rpts.append(Vector((math.cos(a) * ring_r * wob, math.sin(a) * ring_r * wob, 0.02)))
        rpts.append(rpts[0])
        made.append(common.thread('ring_core', rpts, 0.044 * (1.0 - 0.40 * u), mat('rc', 9.0 * heat, min(1.0, heat * 1.5))))
        made.append(common.thread('ring_sheath', rpts, 0.115 * (1.0 - 0.28 * u), mat('rs', 3.4 * heat, min(1.0, 0.42 * heat))))
        # Curved trailing arc spokes bursting out of the ring
        reveal = min(1.0, 0.28 + u * 1.15)
        tail = max(0.0, u * 0.68)
        for k, pts in enumerate(arms):
            n = len(pts)
            i0 = int(tail * (n - 2))
            i1 = max(i0 + 2, int(reveal * n))
            sub = pts[i0:min(n, i1)]
            if len(sub) >= 2:
                made.append(common.thread(f'arc_c_{k}', sub, 0.032 * (0.55 + 0.45 * heat), mat('ac', 8.5 * heat, min(1.0, heat * 1.4))))
                made.append(common.thread(f'arc_s_{k}', sub, 0.075, mat('as', 2.8 * heat, min(1.0, 0.34 * heat))))

    common.render_frames(sc, out / kind, frame_of)
    return common.record(kind, names, mode='break_ring', arms=cfg['arms'], tile=args.tile, samples=args.samples)


def bake(kind, cfg, out, args, render_device):
    if cfg.get('mode') == 'hex_shards':
        return _bake_hex_shards(kind, cfg, out, args, render_device)
    if cfg.get('mode') == 'break_ring':
        return _bake_break_ring(kind, cfg, out, args, render_device)
    sc = common.scene(common.FRAMES)
    names = common.setup_render(sc, args, render_device, ortho=4.0, ambient=0.0)
    sc.cycles.use_denoising = False   # thin lines: the denoiser smears them
    paths = build_tree(cfg)
    made = []
    mats = {}

    def mat(name, strength, alpha):
        key = (name, round(strength, 2), round(alpha, 3))
        if key not in mats:
            mats[key] = common.emissive('%s_%.2f_%.3f' % key, (1, 1, 1, 1), strength, alpha)
        return mats[key]

    def frame_of(i):
        for ob in made:
            bpy.data.objects.remove(ob, do_unlink=True)
        made.clear()
        reveal, core_heat, fork_heat = schedule(cfg, i)
        for k, p in enumerate(paths):
            heat = core_heat if p['level'] == 0 else fork_heat
            if heat < 0.03:
                continue
            pts, n = _visible(p, reveal)
            if len(pts) < 2:
                continue
            bead = sum(p['bead'][:max(1, n)]) / max(1, n)
            v = heat * (0.75 + 0.25 * bead)
            w = 1.0 if p['level'] == 0 else (0.7 if p['level'] == 1 else 0.5)
            made.append(common.thread('core_%d' % k, pts, cfg['core'] * w * (0.6 + 0.4 * heat),
                                      mat('core', 7.0 * v, 1.0 if v > 0.35 else max(0.2, v / 0.35))))
            made.append(common.thread('sheath_%d' % k, pts, cfg['sheath'] * w,
                                      mat('sheath', 2.5 * v, 0.22 * v)))
        # the contact: a small hot disc at the root while the tree is lit
        if core_heat > 0.05:
            bpy.ops.mesh.primitive_circle_add(vertices=24, radius=cfg['disc'] * (0.6 + 0.4 * core_heat), fill_type='NGON',
                                              location=(0, 0, 0.01))
            disc = bpy.context.object
            disc.data.materials.append(mat('disc', 8.0 * core_heat, min(1.0, core_heat)))
            made.append(disc)
            bpy.ops.mesh.primitive_circle_add(vertices=24, radius=cfg['disc'] * 2.6, fill_type='NGON', location=(0, 0, -0.01))
            halo = bpy.context.object
            halo.data.materials.append(mat('halo', 2.0 * core_heat, 0.18 * core_heat))
            made.append(halo)

    common.render_frames(sc, out / kind, frame_of)
    return common.record(kind, names, paths=len(paths), arms=cfg['arms'], grow=cfg['grow'], hold=cfg['hold'],
                         tile=args.tile, samples=args.samples)
