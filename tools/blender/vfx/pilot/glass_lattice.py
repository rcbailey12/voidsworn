"""Bake three broken Glasswright lattice ribs as CPU-only GLBs. Refs #2533."""

import math
import sys
from pathlib import Path

import bpy


# Uneven arcs with a fork at a lattice junction. (x, y, half width, height)
PROFILES = (
    ((-.29, -.08, .040, .055), (-.16, -.04, .050, .068),
     (.02, .035, .050, .080), (.17, .115, .042, .066), (.27, .151, .030, .048)),
    ((-.24, .10, .036, .052), (-.12, .014, .046, .067),
     (.04, -.016, .058, .081), (.18, -.015, .041, .063), (.28, .035, .032, .051)),
    ((-.27, -.04, .034, .042), (-.15, -.06, .046, .065),
     (.00, -.024, .061, .072), (.14, .06, .051, .068), (.25, .19, .034, .054)),
)


def material(name, rgb):
    mat = bpy.data.materials.new(name)
    mat.diffuse_color = (*rgb, 1.0)
    return mat


def sweep(profile, verts, faces, ends):
    first = len(verts)
    # A folded pearl channel, with a proud shoulder and narrow flat crown.
    section = ((-1, .05), (-1, .27), (-.60, .88), (-.36, 1),
               (.36, 1), (.60, .88), (1, .27), (1, .05))
    n = len(section)
    for i, (x, y, width, height) in enumerate(profile):
        a, b = profile[max(i-1, 0)], profile[min(i+1, len(profile)-1)]
        angle = math.atan2(b[1]-a[1], b[0]-a[0])
        ux, uy = math.cos(angle), math.sin(angle)
        for j, (w, h) in enumerate(section):
            tooth = (0.013, -.009, .006, 0.0)[j % 4] if i in (0, len(profile)-1) else 0.0
            verts.append((x - uy*width*w + ux*tooth, y + ux*width*w + uy*tooth, h*height - .035))
    for i in range(len(profile)-1):
        row = first+i*n
        for j in range(n):
            k = (j+1) % n
            faces.append((row+j, row+k, row+k+n, row+j+n))
    ends.append(len(faces))
    faces.append(tuple(range(first, first+n))[::-1])
    ends.append(len(faces))
    faces.append(tuple(range(first+(len(profile)-1)*n, first+len(profile)*n)))


def bake(folder):
    folder.mkdir(parents=True, exist_ok=True)
    pearl = material("Glasswright pearl lattice", (.54, .46, .43))
    edge = material("Fractured cold glass", (.12, .20, .32))
    for i, profile in enumerate(PROFILES, 1):
        name = f"glass_lattice_rib_{i:02d}"
        verts, faces, ends = [], [], []
        sweep(profile, verts, faces, ends)
        x, y, _, _ = profile[2]
        side = 1 if i != 2 else -1
        sweep(((x, y, .032, .049), (x+.06, y+side*.085, .029, .051),
               (x+.09, y+side*.16, .021, .036)), verts, faces, ends)
        mesh = bpy.data.meshes.new(name)
        mesh.from_pydata(verts, [], faces)
        mesh.update()
        mesh.materials.append(pearl)
        mesh.materials.append(edge)
        for face in ends:
            mesh.polygons[face].material_index = 1
        obj = bpy.data.objects.new(name, mesh)
        bpy.context.collection.objects.link(obj)
        bpy.ops.object.select_all(action="DESELECT")
        bpy.context.view_layer.objects.active = obj
        obj.select_set(True)
        bpy.ops.object.mode_set(mode="EDIT")
        bpy.ops.mesh.select_all(action="SELECT")
        bpy.ops.mesh.normals_make_consistent(inside=False)
        bpy.ops.object.mode_set(mode="OBJECT")
        bevel = obj.modifiers.new("Broken pearl shoulders", "BEVEL")
        bevel.width = .008
        bevel.segments = 2
        bpy.ops.export_scene.gltf(filepath=str(folder / (name + ".glb")), use_selection=True, export_apply=True)


if __name__ == "__main__":
    bake(Path(sys.argv[sys.argv.index("--")+1]))
