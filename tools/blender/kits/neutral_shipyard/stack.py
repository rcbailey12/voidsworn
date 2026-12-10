"""Shipyard lenses, the R549 geometry check and the hand-off to the ships' paint machinery (issue 2924 run 7).

The metal is painted by tools/blender/kits/shared/prop_finish.py with the neutral stack (tools/blender/kits/neutral/stack.py),
through shared/paint_stack.run(), the same bake every sheet ship's stage 5 makes. Lenses and lamps keep their own lights.
"""
import bpy

from joint_check import check_mesh

GLASS = {
    'glass_dark': ((.045,.061,.069), 0),
    'glass_warm': ((.66,.51,.33), .87), 'glass_cold': ((.34,.48,.58), .50),
    'lamp_cold': ((.41,.65,.82), 1.12), 'lamp_work': ((.90,.77,.55), 1.46),
    'lamp_red': ((.85,.10,.055), 1.52), 'lamp_amber': ((.90,.39,.064), 1.37),
    'lamp_task': ((.72,.67,.50), .68),
}


def materials(zones):
    """one placeholder per kit zone (prop_finish swaps in the stack zone) and the lens and lamp lights"""
    result = {zone: bpy.data.materials.get('kit_'+zone) or bpy.data.materials.new('kit_'+zone) for zone in zones}
    for zone, (colour, strength) in GLASS.items():
        m = bpy.data.materials.new(zone)
        m.use_nodes = True
        shader = m.node_tree.nodes['Principled BSDF']
        shader.inputs['Base Color'].default_value = (*tuple(c*.27 for c in colour),1)
        shader.inputs['Metallic'].default_value = .24
        shader.inputs['Roughness'].default_value = .36
        shader.inputs['Emission Color'].default_value = (*colour,1)
        shader.inputs['Emission Strength'].default_value = strength
        m['rim_soft'] = 1
        result[zone] = m
    return result


def finish(objects):
    """Apply the machined bevels, prove each bevel face sits on a real crease (R549), triangulate for the normal bake."""
    marker = bpy.data.materials.new('Yard_joint_marker')
    bpy.ops.object.select_all(action='DESELECT')
    for ob in objects:
        bevel = ob.modifiers.get('machined_edges')
        if bevel is not None:
            bevel.material = len(ob.data.materials)
            ob.data.materials.append(marker)
        ob.select_set(True)
    bpy.context.view_layer.objects.active = objects[0]
    bpy.ops.object.convert(target='MESH')
    joint_faces = 0
    for ob in objects:
        slot = ob.data.materials.find(marker.name)
        if slot != -1:
            painted = [p.index for p in ob.data.polygons if p.material_index == slot]
            joint_faces += check_mesh(ob, painted)
            for p in ob.data.polygons:
                p.material_index = 0
            ob.data.materials.pop(index=slot)
    if not joint_faces:
        raise ValueError('joint check found no machined faces')
    bpy.data.materials.remove(marker)
    for ob in objects:
        ob.modifiers.new('triangulate_for_normal_maps','TRIANGULATE')
    bpy.ops.object.convert(target='MESH')
    print(f'PASS joint check: {joint_faces:,} machined chamfer faces backed by mesh creases')
    return joint_faces
