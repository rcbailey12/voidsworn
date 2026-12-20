"""Issue 3904: authored, seamlessly looping main-drive plume flipbook (RULEBOOK 6.9a).

Why: the cruise plume used to loop lw_trail_exhaust_torp, a one-shot torpedo launch puff (fire on frames 1 to 4,
grey smoke on 5 to 9, empty after 10). Looping its first 8 frames made every bell pop between a clipped white
fireball and a flat grey smoke ribbon, and wrapping frame 7 back to frame 0 cut it hard. A drive burns steadily,
so it needs a steady, looping burn.

This bakes that burn as a Cycles volume: a nozzle jet whose core, flame body and outer wash are three emission
fields of one Blender volume material, rendered side-on into 16 frames that loop with no seam (frame 16 equals
frame 0). Turbulence flows from the nozzle to the tip; the shock diamonds in the core stand still, as they do in a
real exhaust. The emission is pure red, green and blue per field, so one render holds three data channels:

  R  hot core (narrow, white-gold at runtime, standing shock diamonds, gone by about 55 percent of the length)
  G  flame body (turbulent sheath, eroded edges, tapers to a point by about 90 percent)
  B  outer wash (cooling exhaust, wider and softer, breaks into wisps at the tip)

No faction colour is baked in: the runtime ramps the three channels through each faction's palette.

Tile layout (pack_drive_plume.py keeps it): nozzle exit at the top edge (v = 0), tip at the bottom (v = 1), plume
centred on u = 0.5. The tile is authored for a camera-facing ribbon about 1.3 nozzle diameters wide and 5 long, so
the volume is built round and then stretched across X for the square render (the ribbon squeezes it back).

Run (Blender 4.5, Cycles; CPU or GPU):
  blender -b -P tools/blender/vfx/drive_plume_3904/bake_drive_plume.py -- OUT [--tile 512] [--samples 24] [--frames 16]
  --kind glasswrights|chorus|eclipse bakes that faction's own looping plume; --kind rcs_glasswrights|rcs_chorus|rcs_eclipse
  its one-shot thruster burst (issue 4154, faction_fields.py). --cpu --threads N is for small shape tests only.
  or with the pip bpy module: python bake_drive_plume.py -- OUT ...
Then: python tools/blender/vfx/drive_plume_3904/pack_drive_plume.py OUT godot/fx/atlases/engines
"""
import json
import math
import sys
import time
from pathlib import Path

import bpy

sys.path.insert(0, str(Path(__file__).resolve().parent))
import faction_fields

FRAMES = 16
# Texture-local units: nozzle exit radius 1.0. The ribbon is 2.6 wide (X) and 10 long (Y).
HALF_W = 1.3
LENGTH = 10.0
FLOW_PER_LOOP = 2.6                 # how far the turbulence travels down the plume in one loop (texture units)
EVOLVE_PER_LOOP = 0.55              # how much the turbulence changes shape in one loop (4D noise W)
SEED_W = 7.31


def args():
    a = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else []
    out = Path(a[0]) if a else Path('drive_plume_out')
    opt = {'--tile': '512', '--samples': '24', '--frames': str(FRAMES), '--only': '', '--kind': 'shared', '--threads': '0'}
    for k in list(opt):
        if k in a:
            opt[k] = a[a.index(k) + 1]
    return out, opt, '--cpu' in a


class G:
    """A tiny node-graph builder: every call returns an output socket."""

    def __init__(self, nt):
        self.nt = nt
        self.x = 0

    def node(self, kind, **props):
        n = self.nt.nodes.new(kind)
        n.location = (self.x, 0)
        self.x += 40
        for k, v in props.items():
            setattr(n, k, v)
        return n

    def _in(self, sock, v):
        if isinstance(v, (int, float)):
            sock.default_value = float(v)
        else:
            self.nt.links.new(v, sock)

    def math(self, op, a, b=0.0, clamp=False):
        n = self.node('ShaderNodeMath', operation=op, use_clamp=clamp)
        self._in(n.inputs[0], a)
        self._in(n.inputs[1], b)
        return n.outputs[0]

    def add(self, a, b): return self.math('ADD', a, b)
    def sub(self, a, b): return self.math('SUBTRACT', a, b)
    def mul(self, a, b): return self.math('MULTIPLY', a, b)
    def div(self, a, b): return self.math('DIVIDE', a, b)
    def pow(self, a, b): return self.math('POWER', a, b)
    def maxf(self, a, b): return self.math('MAXIMUM', a, b)
    def minf(self, a, b): return self.math('MINIMUM', a, b)
    def exp(self, a): return self.math('EXPONENT', a)
    def cos(self, a): return self.math('COSINE', a)
    def clamp01(self, a): return self.math('ADD', a, 0.0, clamp=True)

    def smooth(self, e0, e1, x):
        n = self.node('ShaderNodeMapRange', interpolation_type='SMOOTHSTEP', clamp=True)
        self._in(n.inputs['From Min'], e0)
        self._in(n.inputs['From Max'], e1)
        self._in(n.inputs['Value'], x)
        return n.outputs['Result']

    def gauss(self, x, w):
        """exp(-(x / w)^2)"""
        q = self.div(x, w)
        return self.exp(self.mul(self.mul(q, q), -1.0))


def looping_noise(g, tc, keys, tag, scale, stretch_y, detail, rough, distortion):
    """Two looping noise reads (A now, B one loop behind), cross-faded per frame by set_frame()."""
    nt = g.nt
    reads = []
    for which in ('A', 'B'):
        mp = g.node('ShaderNodeMapping', vector_type='POINT')
        nt.links.new(tc.outputs['Object'], mp.inputs['Vector'])
        mp.inputs['Scale'].default_value = (1.0, stretch_y, 1.0)
        nz = g.node('ShaderNodeTexNoise', noise_dimensions='4D')
        if hasattr(nz, 'normalize'):
            nz.normalize = True
        nz.inputs['Scale'].default_value = scale
        nz.inputs['Detail'].default_value = detail
        nz.inputs['Roughness'].default_value = rough
        nz.inputs['Distortion'].default_value = distortion
        nt.links.new(mp.outputs['Vector'], nz.inputs['Vector'])
        keys['%s_%s_map' % (tag, which)] = mp
        keys['%s_%s_noise' % (tag, which)] = nz
        reads.append(g.sub(nz.outputs['Fac'], 0.5))
    wa = g.node('ShaderNodeValue'); wb = g.node('ShaderNodeValue'); nrm = g.node('ShaderNodeValue')
    keys['%s_wa' % tag] = wa; keys['%s_wb' % tag] = wb; keys['%s_norm' % tag] = nrm
    mixed = g.add(g.mul(reads[0], wa.outputs[0]), g.mul(reads[1], wb.outputs[0]))
    return g.add(g.mul(mixed, nrm.outputs[0]), 0.5)


def build_material():
    m = bpy.data.materials.new('drive plume fields')
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    g = G(nt)
    out = g.node('ShaderNodeOutputMaterial')
    tc = g.node('ShaderNodeTexCoord')
    sep = g.node('ShaderNodeSeparateXYZ')
    nt.links.new(tc.outputs['Object'], sep.inputs[0])
    x, y, z = sep.outputs[0], sep.outputs[1], sep.outputs[2]
    # s: 0 at the nozzle exit (top, y = +L/2) -> 1 at the tip (bottom, y = -L/2)
    s = g.div(g.sub(LENGTH * 0.5, y), LENGTH)
    rho = g.math('SQRT', g.add(g.mul(x, x), g.mul(z, z)))

    keys = {}

    def noise_pair(tag, scale, stretch_y, detail, rough, distortion):
        return looping_noise(g, tc, keys, tag, scale, stretch_y, detail, rough, distortion)

    n_body = noise_pair('body', 1.15, 0.42, 6.0, 0.58, 0.35)    # flame-body turbulence, streaked along the flow
    n_fine = noise_pair('fine', 3.4, 0.55, 4.0, 0.50, 0.15)     # fine flicker inside the core and body
    n_wash = noise_pair('wash', 0.62, 0.36, 5.0, 0.62, 0.55)    # broad cooling-wash billows

    # Fade in over the first few percent (the root sits inside the bell, so the lip never shows a hard edge), and
    # every field reaches zero well inside the volume's sides so no box edge can ever show.
    root_in = g.smooth(0.0, 0.04, s)
    side_out = g.sub(1.0, g.smooth(0.88, 1.24, rho))

    # Core: narrow, tapering, standing shock diamonds that weaken down the plume, gone by ~48 percent.
    rc = g.maxf(g.mul(g.sub(1.0, g.mul(s, 0.62)), 0.30), 0.05)
    diamonds = g.pow(g.add(g.mul(g.cos(g.mul(s, 2.0 * math.pi * 7.0)), 0.5), 0.5), 2.5)
    shock = g.add(0.50, g.mul(g.mul(diamonds, 0.75), g.sub(1.0, g.smooth(0.04, 0.42, s))))
    core_len = g.sub(1.0, g.smooth(0.10, 0.48, s))
    core = g.mul(g.mul(g.mul(g.gauss(rho, rc), core_len), shock), root_in)
    core = g.mul(core, g.add(0.80, g.mul(n_fine, 0.40)))

    # Flame body: starts just inside the bell lip (0.78), holds, then tapers to a point by ~92 percent. Its inside
    # billows (the noise squared), so it never reads as a flat filled block.
    rs = g.maxf(g.sub(g.add(0.78, g.mul(s, 0.22)), g.mul(g.mul(s, s), 0.95)), 0.05)
    edge = g.add(g.sub(1.0, g.div(rho, rs)), g.mul(g.sub(n_body, 0.5), 1.15))
    body_in = g.smooth(0.0, 0.07, s)
    billow = g.add(0.10, g.mul(g.smooth(0.34, 0.70, n_body), 1.5))
    body = g.mul(g.mul(g.smooth(0.0, 0.38, edge), g.sub(1.0, g.smooth(0.55, 0.93, s))), body_in)
    body = g.mul(g.mul(body, billow), g.add(0.45, g.mul(g.smooth(0.30, 0.72, n_fine), 0.9)))
    body = g.mul(body, side_out)

    # Outer wash: the cooling exhaust past the flame, softer and wider, thinning into separate wisps at the tip.
    rw = g.add(0.50, g.mul(s, 0.34))
    wash_len = g.mul(g.smooth(0.10, 0.42, s), g.sub(1.0, g.smooth(0.70, 0.99, s)))
    wisps = g.smooth(0.46, 0.70, n_wash)
    wash = g.mul(g.mul(g.mul(g.gauss(rho, rw), wash_len), wisps), side_out)

    comb = g.node('ShaderNodeCombineXYZ')
    nt.links.new(core, comb.inputs[0]); nt.links.new(body, comb.inputs[1]); nt.links.new(wash, comb.inputs[2])
    em = g.node('ShaderNodeEmission')
    nt.links.new(comb.outputs[0], em.inputs['Color'])
    em.inputs['Strength'].default_value = 1.0
    nt.links.new(em.outputs[0], out.inputs['Volume'])
    return m, keys


def set_frame(keys, i, frames):
    t = i / frames
    wa, wb = 1.0 - t, t
    norm = 1.0 / math.sqrt(wa * wa + wb * wb)
    if 'phase' in keys:
        keys['phase'].outputs[0].default_value = t   # faction fields: a 0 to 1 clock for their travelling waves
    for tag in ('body', 'fine', 'wash'):
        if '%s_wa' % tag not in keys:
            continue
        rate = {'body': 1.0, 'fine': 1.6, 'wash': 0.7}[tag]
        for which, tt in (('A', t), ('B', t - 1.0)):
            # Sampling the noise at p + flow*t moves its features toward the tip (-Y) as t grows.
            keys['%s_%s_map' % (tag, which)].inputs['Location'].default_value = (0.0, FLOW_PER_LOOP * rate * tt * 0.42, 0.0)
            keys['%s_%s_noise' % (tag, which)].inputs['W'].default_value = SEED_W + {'body': 0.0, 'fine': 3.7, 'wash': 9.1}[tag] + EVOLVE_PER_LOOP * tt
        keys['%s_wa' % tag].outputs[0].default_value = wa
        keys['%s_wb' % tag].outputs[0].default_value = wb
        keys['%s_norm' % tag].outputs[0].default_value = norm


def dump_npy(exr, npy, tile):
    import numpy as np
    img = bpy.data.images.load(str(exr), check_existing=False)
    px = np.empty(tile * tile * 4, dtype=np.float32)
    img.pixels.foreach_get(px)
    bpy.data.images.remove(img)
    rgb = px.reshape(tile, tile, 4)[::-1, :, :3]   # Blender rows run bottom-up; the tile is stored top-down
    np.save(str(npy), rgb.astype(np.float16))


def main():
    out, opt, force_cpu = args()
    tile, samples, frames, only = int(opt['--tile']), int(opt['--samples']), int(opt['--frames']), opt['--only']
    kind = opt['--kind']
    shape = faction_fields.SHAPES.get(kind)
    if shape is None and kind != 'shared':
        raise SystemExit('unknown --kind %s (shared, %s)' % (kind, ', '.join(faction_fields.SHAPES)))
    out.mkdir(parents=True, exist_ok=True)
    bpy.ops.wm.read_factory_settings(use_empty=True)
    sc = bpy.context.scene
    sc.render.engine = 'CYCLES'
    sc.cycles.device = 'CPU'
    if int(opt['--threads']) > 0:
        sc.render.threads_mode = 'FIXED'
        sc.render.threads = int(opt['--threads'])
    try:
        if force_cpu:
            raise RuntimeError('--cpu: small shape test, no GPU')
        prefs = bpy.context.preferences.addons['cycles'].preferences
        for backend in ('OPTIX', 'CUDA', 'HIP', 'METAL'):
            try:
                prefs.compute_device_type = backend
                prefs.get_devices()
                if any(d.type == backend for d in prefs.devices):
                    for d in prefs.devices:
                        d.use = d.type == backend
                    sc.cycles.device = 'GPU'
                    break
            except Exception:
                continue
    except Exception:
        pass
    sc.cycles.samples = samples
    sc.cycles.use_denoising = False
    sc.cycles.volume_step_rate = 0.5
    sc.cycles.volume_max_steps = 1024
    sc.render.resolution_x = tile
    sc.render.resolution_y = tile
    sc.render.resolution_percentage = 100
    sc.render.film_transparent = True
    # Scene-linear floats, never clipped: OpenEXR half, then dumped to .npy for the packer (no EXR reader needed).
    sc.render.image_settings.file_format = 'OPEN_EXR'
    sc.render.image_settings.color_mode = 'RGB'
    sc.render.image_settings.color_depth = '16'
    world = bpy.data.worlds.new('black')
    world.use_nodes = True
    world.node_tree.nodes['Background'].inputs[1].default_value = 0.0
    sc.world = world

    bpy.ops.mesh.primitive_cube_add(size=2.0)
    dom = bpy.context.object
    dom.name = 'drive_plume_volume'
    half_w = HALF_W if shape is None else shape['half_w']
    length = LENGTH if shape is None else shape['length']
    dom.scale = (half_w, length * 0.5, half_w)
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    dom.scale = (length / (2.0 * half_w), 1.0, 1.0)   # object coordinates stay round; only the render is stretched across
    if shape is None:
        mat, keys = build_material()
    else:
        mat, keys = faction_fields.build(kind, G, looping_noise)
    dom.data.materials.append(mat)

    camd = bpy.data.cameras.new('ortho')
    camd.type = 'ORTHO'
    camd.ortho_scale = length
    cam = bpy.data.objects.new('camera', camd)
    sc.collection.objects.link(cam)
    cam.location = (0.0, 0.0, 20.0)
    sc.camera = cam

    todo = range(frames) if not only else [int(v) for v in only.split(',')]
    times = []
    for i in todo:
        if shape is not None and not shape['loop']:
            faction_fields.set_burst_frame(keys, i, frames)
        else:
            set_frame(keys, i, frames)
        exr = out / ('field_%02d.exr' % i)
        sc.render.filepath = str(exr)
        t0 = time.time()
        bpy.ops.render.render(write_still=True)
        times.append(time.time() - t0)
        dump_npy(exr, out / ('field_%02d.npy' % i), tile)
        print('frame %d rendered in %.1f s' % (i, times[-1]), flush=True)
    rec = {
        'kind': 'lw_drive_plume', 'frames': frames, 'tile': tile, 'samples': samples, 'loop': True,
        'authored': True, 'renderer': 'Cycles volume (emission fields)', 'device': sc.cycles.device,
        'blender': bpy.app.version_string, 'channels': {'R': 'core', 'G': 'flame body', 'B': 'outer wash'},
        'layout': 'nozzle at v=0, tip at v=1, centred on u=0.5; ribbon 1.3 nozzle diameters wide, 5 long',
        'units': {'half_width': HALF_W, 'length': LENGTH, 'nozzle_r': 1.0, 'flow_per_loop': FLOW_PER_LOOP,
                  'evolve_per_loop': EVOLVE_PER_LOOP},
        'seconds_per_frame': round(sum(times) / max(len(times), 1), 1),
    }
    if shape is not None:
        rec.update({'kind': shape['asset'], 'loop': shape['loop'], 'channels': shape['channels'], 'layout': shape['layout'],
                    'units': {'half_width': half_w, 'length': length}})
    (out / 'bake.json').write_text(json.dumps(rec, indent=2) + '\n')


if __name__ == '__main__':
    main()
