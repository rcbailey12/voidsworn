"""Blender 4.5 CPU bake for the Sunward wreck's tileable albedo and normal."""
import math
from pathlib import Path
import sys

import bpy

out = Path(sys.argv[sys.argv.index('--') + 1])
out.mkdir(parents=True, exist_ok=True)
bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
scene.render.engine = 'CYCLES'
scene.cycles.device = 'CPU'
scene.cycles.samples = 16
bpy.ops.mesh.primitive_plane_add(size=1)
plane = bpy.context.object
material = bpy.data.materials.new('Sunward torn forged iron')
material.use_nodes = True
plane.data.materials.append(material)
nodes, links = material.node_tree.nodes, material.node_tree.links


def wire(source, target):
    if isinstance(source, bpy.types.NodeSocket):
        links.new(source, target)
    else:
        target.default_value = source


def scalar(op, a, b=0.0):
    node = nodes.new('ShaderNodeMath')
    node.operation = op
    wire(a, node.inputs[0])
    wire(b, node.inputs[1])
    return node.outputs[0]


def noise(scale, detail, rough):
    node = nodes.new('ShaderNodeTexNoise')
    node.noise_dimensions = '4D'
    wire(periodic.outputs[0], node.inputs['Vector'])
    wire(w, node.inputs['W'])
    for name, value in [('Scale', scale), ('Detail', detail), ('Roughness', rough)]:
        node.inputs[name].default_value = value
    return node.outputs['Fac']


# Loop both UV axes through four dimensions so color and relief tile across every edge.
axes = nodes.new('ShaderNodeSeparateXYZ')
wire(nodes.new('ShaderNodeTexCoord').outputs['UV'], axes.inputs[0])
u, v = [scalar('MULTIPLY', axes.outputs[axis], math.tau) for axis in ('X', 'Y')]
periodic = nodes.new('ShaderNodeCombineXYZ')
for i, signal in enumerate([scalar('COSINE', u), scalar('SINE', u), scalar('COSINE', v)]):
    wire(signal, periodic.inputs[i])
w = scalar('SINE', v)

# Large hammer marks under a finer scale grain, in the Vigil's dark body iron.
hammer, scale = noise(2.6, 2.0, 0.55), noise(10.0, 2.0, 0.65)
height = scalar('ADD', scalar('MULTIPLY', hammer, 0.7), scalar('MULTIPLY', scale, 0.3))
palette = nodes.new('ShaderNodeValToRGB')
for stop, pos, rgb in zip(palette.color_ramp.elements, (0.22, 0.78),
                          ((0.027, 0.025, 0.024), (0.083, 0.080, 0.078))):
    stop.position = pos
    stop.color = (*rgb, 1.0)
wire(height, palette.inputs[0])
bump = nodes.new('ShaderNodeBump')
bump.inputs['Distance'].default_value = 0.004
wire(height, bump.inputs['Height'])

surface = nodes.get('Material Output').inputs['Surface']
emission = nodes.new('ShaderNodeEmission')
wire(palette.outputs['Color'], emission.inputs['Color'])
wire(emission.outputs[0], surface)
target = nodes.new('ShaderNodeTexImage')
nodes.active = target


def bake(name, kind, space):
    image = bpy.data.images.new(name, width=512, height=512, alpha=False)
    image.colorspace_settings.name = space
    target.image = image
    bpy.ops.object.bake(type=kind, margin=0)
    image.filepath_raw = str(out / (name + '.png'))
    image.file_format = 'PNG'
    image.save()


bake('sunward_torn_iron_surface', 'EMIT', 'sRGB')
bsdf = nodes.get('Principled BSDF')
wire(bump.outputs[0], bsdf.inputs['Normal'])
wire(bsdf.outputs[0], surface)
bake('sunward_torn_iron_normal', 'NORMAL', 'Non-Color')
