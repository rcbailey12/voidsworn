"""Neutral maintenance steel. A world-scale trim and masks from the actual build."""
import bpy
from mathutils.bvhtree import BVHTree

from joint_check import check_mesh
from neutral_finish import AO_LIGHT, STEEL as COATS, TILE_WORLD, maps, material, paint_mesh

GLASS = {
    'glass_dark': ((.045,.061,.069), 0),
    'glass_warm': ((.66,.51,.33), .87), 'glass_cold': ((.34,.48,.58), .50),
    'lamp_cold': ((.41,.65,.82), 1.12), 'lamp_work': ((.90,.77,.55), 1.46),
    'lamp_red': ((.85,.10,.055), 1.52), 'lamp_amber': ((.90,.39,.064), 1.37),
    'lamp_task': ((.72,.67,.50), .68),
}


def materials(images):
    metal = material('S2_neutral_steel', images, wear_layer='Yard_wear')
    metal['authored_look'] = 1
    metal['ao_light_affect'] = AO_LIGHT
    metal['ao_light'] = AO_LIGHT
    metal['rim_soft'] = True
    metal['paint_stack'] = 'neutral_shipyard'
    result = dict.fromkeys(COATS, metal)
    for zone, (colour, strength) in GLASS.items():
        m = bpy.data.materials.new(zone)
        m.use_nodes = True
        shader = m.node_tree.nodes['Principled BSDF']
        shader.inputs['Base Color'].default_value = (*tuple(c*.27 for c in colour),1)
        shader.inputs['Metallic'].default_value = .24
        shader.inputs['Roughness'].default_value = .36
        shader.inputs['Emission Color'].default_value = (*colour,1)
        shader.inputs['Emission Strength'].default_value = strength
        result[zone] = m
    return result


def finish(objects):
    # Let the actual bevel modifier mark the machined faces. This temporary
    # slot is checked, then folds back into the one steel draw.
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
    if not joint_faces:
        raise ValueError('joint check found no machined faces')
    verts, faces = [], []
    for ob in objects:
        offset = len(verts)
        verts.extend(v.co.copy() for v in ob.data.vertices)
        faces.extend(tuple(offset+i for i in p.vertices) for p in ob.data.polygons)
    tree = BVHTree.FromPolygons(verts, faces)
    for ob in objects:
        zone = ob['zone']
        if zone not in COATS:
            ob['emissive_zone'] = True
            continue
        ob['detail_wrap_uv'] = True
        if ob['inside']:
            ob['role'] = 'interior'
        mesh = ob.data
        joint_slot = mesh.materials.find(marker.name)
        paint_mesh(mesh, 'Yard_trim', 'Yard_wear', COATS[zone], joint_slot=joint_slot,
                   tree=tree, quiet=zone in ('edge','frame','weld'))
        if joint_slot != -1:
            mesh.materials.pop(index=joint_slot)
    bpy.data.materials.remove(marker)
    for ob in objects:
        ob.modifiers.new('triangulate_for_normal_maps','TRIANGULATE')
    bpy.ops.object.convert(target='MESH')
    print(f'PASS joint check: {joint_faces:,} painted chamfer faces backed by mesh creases')
    return joint_faces
