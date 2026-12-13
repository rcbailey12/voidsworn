"""Stage 7 armature binding for a flexing skin with a stationary rim."""

import bpy
from mathutils import Matrix, Vector


def bind(scene, pivot, data, weights, anchor, moving):
    """A stationary bind joint carries the rim while one joint drives the crown."""
    skin = bpy.data.objects.new(pivot.name + '_turn', data)
    scene.collection.objects.link(skin)
    rig = bpy.data.objects.new(pivot.name + '_rig', bpy.data.armatures.new(pivot.name + '_rig'))
    scene.collection.objects.link(rig)
    # Blender writes skinned POSITION in scene space. Keep the mesh and its
    # skeleton at scene identity so CPU hull readers see the same bind mesh.
    rig.parent = pivot
    rig.matrix_world = Matrix.Identity(4)
    skin.parent = rig
    skin.matrix_basis = Matrix.Identity(4)
    bpy.context.view_layer.objects.active = rig
    rig.select_set(True)
    bpy.ops.object.mode_set(mode='EDIT')
    for name in (anchor, moving):
        bone = rig.data.edit_bones.new(name)
        bone.head = pivot.matrix_world.translation
        # The rest frame is identity. Blender +Y is its bone axis.
        bone.tail = bone.head + Vector((0, .04, 0))
    bpy.ops.object.mode_set(mode='OBJECT')
    fixed = skin.vertex_groups.new(name=anchor)
    aim = skin.vertex_groups.new(name=moving)
    for i, w in enumerate(weights):
        if w < 1.:
            fixed.add([i], 1. - w, 'REPLACE')
        if w > 0.:
            aim.add([i], w, 'REPLACE')
    mod = skin.modifiers.new('Flexing root', 'ARMATURE')
    mod.object = rig
    bpy.context.view_layer.objects.active = skin
    bpy.ops.object.material_slot_remove_unused()
    return skin
