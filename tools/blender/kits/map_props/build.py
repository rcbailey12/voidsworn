"""Blender 4.5: blender -b --factory-startup --python-exit-code 1 --python tools/blender/kits/map_props/build.py

One opaque PBR surface per assembly. Bake short-range occlusion against
the complete prop with CPU rays. No textures, render pass or GPU required.
"""
from math import cos, sin, pi, tau, sqrt, radians
from pathlib import Path
import sys

import bmesh
import bpy
from mathutils import Matrix, Vector
from mathutils.bvhtree import BVHTree

sys.path.append(str(Path(__file__).resolve().parents[3] / 'recipe'))
from gltf_frame_clean import clean_glb

DEST = Path(__file__).resolve().parents[4] / "godot/assets/map"
# Linear reflectance, indexed by face until beveling is complete.
IRON, STEEL, SILVER, BRASS, CERAMIC, LIGHT = range(6)
FINISH = [(0.045, 0.062, 0.085), (0.17, 0.22, 0.29), (0.45, 0.52, 0.59),
          (0.73, 0.34, 0.095), (0.71, 0.75, 0.77), (1, 1, 1)]


def radial(angle, r, t, z):
    return (r*cos(angle) - t*sin(angle), r*sin(angle) + t*cos(angle), z)


class Assembly:
    def __init__(self, name, bevel, glow=None):
        self.name, self.bevel, self.glow = name, bevel, glow
        self.bm = bmesh.new()

    def loft(self, finish, sections, closed=False):
        """Connect ordered cross sections, closing both ends of a panel."""
        rings = [[self.bm.verts.new(p) for p in section] for section in sections]

        def face(vs):
            self.bm.faces.new(vs).material_index = finish

        if not closed:
            face(rings[0])
            face(rings[-1])
        for left, right in zip(rings, rings[1:] + (rings[:1] if closed else [])):
            for j in range(len(left)):
                face([left[j-1], left[j], right[j], right[j-1]])

    def arc(self, finish, profile, a=0, span=tau, steps=64):
        closed = span == tau
        self.loft(finish, [[radial(a + i*span/steps, r, 0, z) for r, z in profile]
                           for i in range(steps if closed else steps+1)], closed)

    def band(self, finish, ri, ro, bottom, top, *arc):
        self.arc(finish, [(ri, bottom), (ro, bottom), (ro, top), (ri, top)], *arc)

    def spar(self, finish, a, start, end):
        # Two stations along the radius, each with its own rake and taper.
        self.loft(finish, [[radial(a, r, t + s*w, z + u*h)
                            for s, u in ((1, 1), (-1, 1), (-1, -1), (1, -1))]
                           for r, t, z, w, h in (start, end)])

    def pin(self, finish, a, r, z, radius, height, sides=6):
        x, y, _ = radial(a, r, 0, z)
        self.loft(finish, [[(x + radius*cos(tau*i/sides), y + radius*sin(tau*i/sides), h)
                            for i in range(sides)] for h in (z, z+height)])

    def finish(self, rotation):
        bm = self.bm
        bmesh.ops.recalc_face_normals(bm, faces=list(bm.faces))
        bm.normal_update()
        # Keep the circular subdivision edges intact. Cut the shoulders and panel ends.
        edges = [e for e in bm.edges if e.calc_face_angle() > radians(28)]
        bmesh.ops.bevel(bm, geom=edges, offset=self.bevel, segments=1, material=-1,
                        affect='EDGES', clamp_overlap=True)
        bm.transform(rotation)
        bm.normal_update()
        assert all(e.is_manifold for e in bm.edges)
        mesh = bpy.data.meshes.new(self.name)
        bm.to_mesh(mesh)
        bm.free()
        mesh.update()
        obj = bpy.data.objects.new(self.name, mesh)
        bpy.context.collection.objects.link(obj)
        return mesh


def gate():
    ring = Assembly("OuterRing", .016)
    # A continuous load ring is visible in the gaps between paired armour courses.
    ring.band(IRON, 2.99, 3.95, -.41, .41)
    ring.band(BRASS, 3.46, 3.54, -.47, .47)
    for i in range(24):
        a = i*tau/24
        run = (a+.009, tau/24-.018, 4)
        ring.arc(STEEL, [(3.57, -.56), (3.91, -.56), (4.05, -.39), (4.05, .39),
                         (3.91, .56), (3.57, .56)], *run)
        ring.arc(SILVER if i % 3 == 1 else STEEL,
                 [(3.02, -.39), (3.16, -.55), (3.44, -.55),
                  (3.44, .55), (3.16, .55), (3.02, .39)], *run)
        for side in (-1, 1):
            for edge in (.036, tau/24-.036):
                ring.pin(SILVER, a+edge, 3.79, side*.55, .052, side*.052)
        if i % 3 == 0:
            ring.band(SILVER, 3.07, 4.17, -.63, .63, a-.048, .096, 2)
            ring.band(IRON, 3.31, 3.92, -.66, .66, a-.025, .05, 1)

    pylons = Assembly("Pylons", .024)
    for deg in (30, 150, 210, 330):
        a = radians(deg)
        pylons.spar(IRON, a, (3.05, 0, 0, .43, .69), (4.55, 0, .04, .39, .65))
        # Split jaws and swept outriggers close into a capped nose.
        for s in (-1, 1):
            pylons.spar(STEEL, a, (3.12, s*.26, 0, .19, .78), (4.45, s*.31, .06, .22, .71))
            pylons.spar(SILVER, a, (4.37, s*.35, .04, .15, .57), (5.28, s*.09, .26, .08, .23))
            for r in (3.62, 3.76, 3.90):
                pylons.spar(SILVER, a, (r, s*.28, .035, .14, .78), (r+.073, s*.28, .035, .14, .78))
            for r in (3.35, 4.17):
                for side in (-1, 1):
                    pylons.pin(BRASS, a+s*.075, r, side*.66, .085, side*(.18 if side > 0 else .12))
        pylons.spar(BRASS, a, (5.17, 0, .24, .21, .32), (5.43, 0, .28, .14, .21))

    collar = Assembly("WaveguideCollar", .014, (1, .39, .065))
    collar.arc(LIGHT, [(2.63, -.17), (2.75, -.3), (2.95, -.3), (3.01, -.2),
                       (3.01, .2), (2.95, .3), (2.75, .3), (2.63, .17)])
    for i in range(32):
        a = i*tau/32
        collar.band(LIGHT, 2.78, 2.9, -.36, .36, a-.077, .154, 2)
        if i % 4 == 0:
            collar.spar(LIGHT, a, (2.38, 0, 0, .108, .12), (2.73, 0, 0, .21, .24))
    return ring, pylons, collar


def beacon():
    body = Assembly("RelayHousing", .009)
    dish = Assembly("Reflector", .006)
    signal = Assembly("SignalCore", .006, (.065, .61, 1))
    # Visible through the open cage between the two pressure collars.
    signal.pin(LIGHT, 0, 0, -.38, .305, .76, 24)
    for side in (-1, 1):
        body.pin(IRON, 0, 0, side*.32, .46, side*.2, 24)
        body.band(BRASS, .4, .49, side*.36, side*.42)
    body.arc(STEEL, [(.08, -.98), (.24, -.98), (.43, -.61), (.43, -.5), (.08, -.5)])
    body.band(BRASS, .08, .26, -1.04, -.96)
    signal.pin(LIGHT, 0, 0, -1.1, .14, .15, 12)
    for i in range(6):
        a = tau*i/6
        body.spar(SILVER, a, (.34, 0, 0, .048, .52), (.43, 0, 0, .04, .51))
        body.band(CERAMIC, .41, .47, -.66, -.53, a-.47, .94, 4)
        if i % 2 == 0:
            body.spar(STEEL, a, (.4, 0, -.39, .114, .24), (.88, 0, -.78, .075, .13))
            body.spar(SILVER, a, (.78, 0, -.83, .09, .24), (.96, 0, -.95, .059, .34))
            signal.spar(LIGHT, a, (.789, 0, -1.071, .083, .054), (.951, 0, -1.27, .056, .059))
    # Shallow parabolic petals on a dark backing with a raised rim and a tripod feed.
    dish.pin(IRON, 0, 0, .5, .26, .17, 24)
    dish.arc(IRON, [(.1, .54), (.58, .61), (1.13, .82), (1.13, .91), (.58, .7), (.1, .63)])
    dish.band(BRASS, 1.11, 1.17, .81, .98)
    dish.band(STEEL, .171, .232, .63, .702)
    signal.pin(LIGHT, 0, 0, .64, .178, .05, 24)
    # An inset collector rail keeps the cyan signal visible from above the dish.
    dish.band(IRON, .91, 1.025, .85, .937)
    signal.band(LIGHT, .934, 1.0, .918, .941)
    for i in range(12):
        a = i*tau/12
        dish.arc(CERAMIC, [(.21, .61), (.61, .67), (1.12, .86),
                            (1.12, .96), (.61, .75), (.21, .68)], a+.012, tau/12-.024, 5)
        dish.spar(STEEL, a, (.25, 0, .53, .034, .068), (1.13, 0, .82, .053, .077))
        dish.pin(STEEL, a+.085, 1.065, .91, .031, .052)
        if i % 4 == 0:
            dish.spar(STEEL, a, (.09, 0, 1.19, .032, .032), (1.12, 0, .92, .044, .046))
    dish.pin(BRASS, 0, 0, 1.12, .155, .11, 12)
    signal.pin(LIGHT, 0, 0, 1.225, .119, .13, 12)
    return body, dish, signal


def bake(meshes, reach):
    vertices, faces = [], []
    for mesh in meshes:
        offset = len(vertices)
        vertices.extend(v.co for v in mesh.vertices)
        faces.extend([offset+i for i in p.vertices] for p in mesh.polygons)
    tree = BVHTree.FromPolygons(vertices, faces)
    # Cosine-weighted golden-angle samples in each vertex's local hemisphere.
    rays = []
    for i in range(24):
        s = (i+.5)/24
        a = i*pi*(3-sqrt(5))
        rays.append(Vector((sqrt(s)*cos(a), sqrt(s)*sin(a), sqrt(1-s))))
    for mesh in meshes:
        ao = []
        for v in mesh.vertices:
            frame = v.normal.to_track_quat('Z', 'Y')
            origin = v.co + v.normal*.001
            hits = [tree.ray_cast(origin, frame @ d, reach)[3] for d in rays]
            ao.append(1 - .82*sum(1-h/reach for h in hits if h is not None)/len(rays))
        colors = mesh.color_attributes.new(name="COLOR_0", type='FLOAT_COLOR', domain='CORNER')
        for poly in mesh.polygons:
            rgb = FINISH[poly.material_index]
            for j in poly.loop_indices:
                k = ao[mesh.loops[j].vertex_index]
                colors.data[j].color = (*[c*k for c in rgb], 1)
            poly.material_index = 0


def export(name, parts, tilt, reach):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    assemblies = parts()
    meshes = [part.finish(Matrix.Rotation(radians(tilt), 4, 'X')) for part in assemblies]
    bake(meshes, reach)
    for part, mesh in zip(assemblies, meshes):
        mat = bpy.data.materials.new(part.name)
        mat.use_nodes = True
        mat.use_backface_culling = True
        shader = mat.node_tree.nodes["Principled BSDF"].inputs
        shader["Base Color"].default_value = (*(part.glow or (1, 1, 1)), 1)
        shader["Metallic"].default_value = .38 if part.glow else .62
        shader["Roughness"].default_value = .29 if part.glow else .39
        if part.glow:
            shader["Emission Color"].default_value = (*part.glow, 1)
            shader["Emission Strength"].default_value = 1
        mesh.materials.append(mat)
    result = bpy.ops.export_scene.gltf(filepath=str(DEST / (name+".glb")), export_format='GLB',
                                       export_vertex_color='ACTIVE', export_animations=False)
    assert result == {'FINISHED'}
    clean_glb(DEST / (name+".glb"))


DEST.mkdir(parents=True, exist_ok=True)
export("jumpgate", gate, 90, .55)
export("event_beacon", beacon, 16, .24)
