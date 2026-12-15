# Issue 3953: render a baked Sunward blend with the stack's CURRENT emission graph (stack.engine_glow_nodes) wired live onto
# every p3_glow object from its own ps_glow / ps_kind attributes, instead of the baked map: the same graph bake_engine_glow
# evaluates, so a shader tweak can be judged in seconds before a full bake. Then runs shots.py.
# usage: blender -b X.blend -P glow_preview.py -- OUT PREFIX VIEWS [RES] [SAMPLES]
import bpy, os, sys, runpy
HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, '..', '..', '..', '..'))
for p in ('tools/blender/r209', 'tools/blender/kits/shared', 'tools/blender/kits'):
    sys.path.insert(0, os.path.join(REPO, p))
from voidsworn import stack  # noqa: E402
from paint3 import node, math_, mixc, mulc, ramp  # noqa: E402

m = bpy.data.materials.new('issue3953_live_glow'); m.use_nodes = True; nt = m.node_tree; nt.nodes.clear()
out = node(nt, 'ShaderNodeOutputMaterial'); bs = node(nt, 'ShaderNodeBsdfPrincipled'); nt.links.new(bs.outputs[0], out.inputs[0])
bs.inputs['Base Color'].default_value = (*stack.ENGINE_GLOW['base'], 1); bs.inputs['Roughness'].default_value = .85
at = node(nt, 'ShaderNodeAttribute'); at.attribute_type = 'GEOMETRY'; at.attribute_name = 'ps_glow'
sp = node(nt, 'ShaderNodeSeparateColor'); nt.links.new(at.outputs['Color'], sp.inputs[0])
kn = node(nt, 'ShaderNodeAttribute'); kn.attribute_type = 'GEOMETRY'; kn.attribute_name = 'ps_kind'
tc = node(nt, 'ShaderNodeTexCoord')


def noise(vec, scale, detail=3, rough=.6):
    n = node(nt, 'ShaderNodeTexNoise'); n.inputs['Scale'].default_value = scale; n.inputs['Detail'].default_value = detail
    n.inputs['Roughness'].default_value = rough; nt.links.new(vec, n.inputs['Vector']); return n.outputs['Fac']


col = stack.engine_glow_nodes(nt, sp.outputs[0], sp.outputs[1], sp.outputs[2], at.outputs['Alpha'], tc,
                              dict(node=node, math_=math_, ramp=ramp, mixc=mixc, mulc=mulc, noise=noise, kind=kn.outputs['Fac']))
nt.links.new(col, bs.inputs['Emission Color']); bs.inputs['Emission Strength'].default_value = 1.0
n = 0
for o in bpy.data.objects:
    if o.type == 'MESH' and o.data.materials and any(x and x.name.startswith('p3_glow') for x in o.data.materials) \
            and o.data.attributes.get('ps_kind') is not None and not o.name.startswith('E'):
        for i in range(len(o.data.materials)):
            o.data.materials[i] = m
        n += 1
print('LIVE GLOW on', n, 'objects', flush=True)
sys.argv = [sys.argv[0], '--'] + sys.argv[sys.argv.index('--') + 1:]
runpy.run_path(os.path.join(HERE, 'shots.py'), run_name='__main__')
