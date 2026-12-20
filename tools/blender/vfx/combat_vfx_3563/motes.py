"""Issue 4154: chunky splinter and ember cards, one per hull substance (the runtime's fx.motes).

Why: every hit used to throw the same thin glowing streaks, only recoloured, and Ryan asked for no straight-line sparks
(RULEBOOK 6.9) and for matter big enough to read at camera 170 (6.8). These cards throw solid pieces of what the hull is
made of, modelled, lit and rendered in Cycles:

  scrap           torn bent plate with ragged molten edges, and fat slag
  machined_steel  cut blocks, channel sections and curled shavings, blue-white at the cut
  crystal         clear six-sided splinters and chips that catch the light
  obsidian        black shell-fracture flakes with violet light in the broken edges (violet only, R372)
  tissue          wet torn lumps, strings and beads of ichor, no spark and no metal

Sunward forged iron is not here: its droplets are the approved layer pilot (lw_sparks_sunward_heavy_hit).

Layout: 16 frames that play once. The contact sits at (0, -0.9) in a 4 unit tile and the burst leaves along +Y, so the
runtime points the card's up axis along the throw. Pieces keep their speed with only a little drag: space does not stop
them, they cool. The last frames still hold dark solid pieces; the card shader fades them out.

Kept apart from ASSET_ORDER on purpose: that list is the seven weapon and shield flipbooks and its packer demands all
seven. Run through bake_motes.py, then pack_motes.py.
"""

import math
from pathlib import Path
import random
import time

import bmesh
import bpy
from mathutils import Euler, Matrix, Vector

from . import common as C

FRAMES = 16
ORIGIN = Vector((0.0, -0.90, 0.0))
LIMIT = 1.78
PIECE = 1.28   # every piece this much over its modelled size, so the burst still reads as solid matter at camera 170

SUBSTANCES = {
    "scrap": {"asset": "motes_scrap", "faction": "hullbreakers", "seed": 415401},
    "machined_steel": {"asset": "motes_machined_steel", "faction": "meridian", "seed": 415402},
    "crystal": {"asset": "motes_crystal", "faction": "glasswrights", "seed": 415403},
    "obsidian": {"asset": "motes_obsidian", "faction": "eclipse", "seed": 415404},
    "tissue": {"asset": "motes_tissue", "faction": "chorus", "seed": 415405},
}


# ------------------------------------------------------------------ materials

def _principled(mat):
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])
    return nt, bsdf


def _heat(nt):
    """The piece's own temperature, 0 to 1, keyed per frame through its object colour."""
    info = nt.nodes.new("ShaderNodeObjectInfo")
    sep = nt.nodes.new("ShaderNodeSeparateColor")
    nt.links.new(info.outputs["Color"], sep.inputs[0])
    return sep.outputs[0]


def _math(nt, op, a, b=0.0, clamp=False):
    n = nt.nodes.new("ShaderNodeMath")
    n.operation = op
    n.use_clamp = clamp
    for sock, v in ((n.inputs[0], a), (n.inputs[1], b)):
        if isinstance(v, (int, float)):
            sock.default_value = float(v)
        else:
            nt.links.new(v, sock)
    return n.outputs[0]


def _edge_mask(nt, radius):
    """1 on a fractured edge, 0 on a flat face (the Bevel node bends the normal there)."""
    bev = nt.nodes.new("ShaderNodeBevel")
    bev.samples = 6
    bev.inputs["Radius"].default_value = radius
    geo = nt.nodes.new("ShaderNodeNewGeometry")
    dot = nt.nodes.new("ShaderNodeVectorMath")
    dot.operation = "DOT_PRODUCT"
    nt.links.new(bev.outputs[0], dot.inputs[0])
    nt.links.new(geo.outputs["Normal"], dot.inputs[1])
    return _math(nt, "MULTIPLY", _math(nt, "SUBTRACT", 1.0, dot.outputs["Value"]), 5.0, clamp=True)


def _noise(nt, scale, detail=5.0, rough=0.6):
    tc = nt.nodes.new("ShaderNodeTexCoord")
    nz = nt.nodes.new("ShaderNodeTexNoise")
    nz.inputs["Scale"].default_value = scale
    nz.inputs["Detail"].default_value = detail
    nz.inputs["Roughness"].default_value = rough
    nt.links.new(tc.outputs["Object"], nz.inputs["Vector"])
    return nz.outputs["Fac"]


def _ramp(nt, fac, stops):
    return C._build_color_ramp_node(nt, fac, stops).outputs["Color"]


def _bump(nt, bsdf, height, strength, distance=0.02):
    b = nt.nodes.new("ShaderNodeBump")
    b.inputs["Strength"].default_value = strength
    b.inputs["Distance"].default_value = distance
    nt.links.new(height, b.inputs["Height"])
    nt.links.new(b.outputs[0], bsdf.inputs["Normal"])


def solid_material(name, base_stops, metallic, roughness, hot_stops, hot_strength, edge_radius, face_heat=0.35,
                   noise_scale=7.0, bump=0.35, coat=0.0, transmission=0.0, cold_edge=0.0, crust=False):
    """One solid substance: its own face colour and grain, with heat that lives in the broken edges and cools away."""
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt, bsdf = _principled(mat)
    grain = _noise(nt, noise_scale)
    nt.links.new(_ramp(nt, grain, base_stops), bsdf.inputs["Base Color"])
    bsdf.inputs["Metallic"].default_value = metallic
    bsdf.inputs["Roughness"].default_value = roughness
    if "Coat Weight" in bsdf.inputs:
        bsdf.inputs["Coat Weight"].default_value = coat
        bsdf.inputs["Coat Roughness"].default_value = 0.08
    if "Transmission Weight" in bsdf.inputs:
        bsdf.inputs["Transmission Weight"].default_value = transmission
    _bump(nt, bsdf, grain, bump)
    heat = _heat(nt)
    # a break does not glow evenly: the noise picks out stretches of each edge, so no piece reads as an outline
    patch = _math(nt, "MULTIPLY", _math(nt, "SUBTRACT", _noise(nt, 4.3, 2.0, 0.5), 0.44), 5.0, clamp=True)
    edge = _math(nt, "MULTIPLY", _edge_mask(nt, edge_radius), _math(nt, "ADD", patch, 0.12))
    # a hot piece glows all over; as it cools the light draws back into the broken edges, then goes
    face = _math(nt, "MULTIPLY", _math(nt, "SUBTRACT", grain, 0.40), 4.0, clamp=True) if crust else grain   # cooled skin over a hot heart
    glow = _math(nt, "ADD", _math(nt, "MULTIPLY", edge, 0.85), _math(nt, "MULTIPLY", face, face_heat))
    level = _math(nt, "MULTIPLY", _math(nt, "MULTIPLY", glow, heat), 1.35, clamp=True)
    nt.links.new(_ramp(nt, level, hot_stops), bsdf.inputs["Emission Color"])
    lit = _math(nt, "MULTIPLY", _math(nt, "POWER", level, 1.6), hot_strength)
    if cold_edge > 0.0:
        lit = _math(nt, "ADD", lit, _math(nt, "MULTIPLY", edge, cold_edge))
    nt.links.new(lit, bsdf.inputs["Emission Strength"])
    return mat


# ------------------------------------------------------------------ meshes (all flat, broken, thick enough to read)

def _finish(bm, name, smooth=False):
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    for poly in me.polygons:
        poly.use_smooth = smooth
        poly.material_index = 0
    me.update()
    return me


def torn_plate(name, rng, length, width, thick, bend):
    """A ragged piece of hull plate, curled by the hit."""
    bm = bmesh.new()
    nu, nv = 9, 6
    rows = []
    for i in range(nu + 1):
        u = i / nu - 0.5
        taper = 0.55 + 0.45 * math.cos(u * 2.4 + rng.uniform(-0.2, 0.2))
        lo = -0.5 * taper * rng.uniform(0.62, 1.12)
        hi = 0.5 * taper * rng.uniform(0.62, 1.12)
        row = []
        for j in range(nv + 1):
            v = lo + (hi - lo) * j / nv
            x, y = v * width, (u + rng.uniform(-0.025, 0.025)) * length
            z = bend * ((2.0 * u) ** 2) * length * 0.26 + math.sin(v * 5.0 + u * 3.0) * thick * 0.55
            row.append(bm.verts.new((x, y, z)))
        rows.append(row)
    for i in range(nu):
        for j in range(nv):
            bm.faces.new((rows[i][j], rows[i][j + 1], rows[i + 1][j + 1], rows[i + 1][j]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bmesh.ops.solidify(bm, geom=list(bm.faces), thickness=thick)
    return _finish(bm, name)


def slag(name, rng, radius, stretch):
    """A fat lump of melted metal, lumpy, pulled out a little along its flight."""
    bm = bmesh.new()
    bmesh.ops.create_icosphere(bm, subdivisions=3, radius=1.0)
    lobes = [(Vector((rng.gauss(0, 1), rng.gauss(0, 1), rng.gauss(0, 1))).normalized(), rng.uniform(0.15, 0.42)) for _ in range(5)]
    for v in bm.verts:
        d = v.co.normalized()
        k = 0.82 + sum(a * max(0.0, d.dot(l)) ** 4 for l, a in lobes)
        v.co = Vector((d.x * k * radius, d.y * k * radius * stretch, d.z * k * radius * 0.9))
    return _finish(bm, name, smooth=True)


def cut_section(name, rng, length, width, thick):
    """An L or U length of rolled steel, its ends sheared off at an angle."""
    t = thick
    w, h = width, width * rng.uniform(0.55, 0.9)
    outline = [(0, 0), (w, 0), (w, t), (t, t), (t, h), (0, h)]
    if rng.random() < 0.5:
        outline = [(0, 0), (w, 0), (w, h), (w - t, h), (w - t, t), (t, t), (t, h), (0, h)]
    bm = bmesh.new()
    sa, sb = rng.uniform(-0.5, 0.5), rng.uniform(-0.5, 0.5)
    ends = []
    for y, slant in ((-0.5 * length, sa), (0.5 * length, sb)):
        ends.append([bm.verts.new((x - w * 0.5, y + slant * (x - w * 0.5) + rng.uniform(-0.012, 0.012), z - h * 0.5)) for x, z in outline])
    n = len(outline)
    bm.faces.new(ends[0])
    bm.faces.new(list(reversed(ends[1])))
    for i in range(n):
        j = (i + 1) % n
        bm.faces.new((ends[0][i], ends[0][j], ends[1][j], ends[1][i]))
    return _finish(bm, name)


def shaving(name, rng, radius, width, thick, turns):
    """A curl of machined swarf: a thick spring of ribbon, wide enough to read as a curl and not a hair."""
    bm = bmesh.new()
    n = int(26 * turns)
    prev = None
    pitch = width * 0.62
    for i in range(n + 1):
        a = math.tau * turns * i / n
        r = radius * (0.72 + 0.28 * i / n)
        w = width * (0.25 + 0.75 * math.sin(math.pi * min(1.0, 0.12 + 0.88 * i / n)))
        y = (i / n - 0.5) * pitch * turns * 2.0
        ring = [bm.verts.new((math.cos(a) * rr, y + yy, math.sin(a) * rr))
                for rr, yy in ((r, -w * 0.5), (r, w * 0.5), (r - thick, w * 0.5), (r - thick, -w * 0.5))]
        if prev is not None:
            for k in range(4):
                bm.faces.new((prev[k], prev[(k + 1) % 4], ring[(k + 1) % 4], ring[k]))
        else:
            bm.faces.new(ring)
        prev = ring
    bm.faces.new(list(reversed(prev)))
    return _finish(bm, name)


def crystal(name, rng, length, width):
    """A six-sided splinter with one long point and one snapped end."""
    bm = bmesh.new()
    sides = 6
    flat = rng.uniform(0.62, 0.95)
    radii = [rng.uniform(0.82, 1.12) for _ in range(sides)]
    rings = []
    for y, k in ((-0.46, 0.80), (-0.10, 1.0), (0.22, 0.86)):
        rings.append([bm.verts.new((math.cos(math.tau * i / sides) * width * 0.5 * k * radii[i],
                                    (y + (rng.uniform(-0.07, 0.07) if y < -0.4 else 0.0)) * length,
                                    math.sin(math.tau * i / sides) * width * 0.5 * k * radii[i] * flat)) for i in range(sides)])
    tip = bm.verts.new((rng.uniform(-0.12, 0.12) * width, 0.54 * length, 0.0))
    bm.faces.new(rings[0])
    for a, b in ((rings[0], rings[1]), (rings[1], rings[2])):
        for i in range(sides):
            j = (i + 1) % sides
            bm.faces.new((a[i], a[j], b[j], b[i]))
    for i in range(sides):
        bm.faces.new((rings[2][i], rings[2][(i + 1) % sides], tip))
    return _finish(bm, name)


def flake(name, rng, length, width, thick):
    """Volcanic glass breaks in scooped shells with a razor rim: a lens cut by a few large round bites."""
    bm = bmesh.new()
    bmesh.ops.create_icosphere(bm, subdivisions=4, radius=1.0)
    bites = []
    for _ in range(5):
        a = rng.uniform(0, math.tau)
        bites.append((Vector((math.cos(a) * 1.25, math.sin(a) * 1.25, rng.uniform(-0.7, 0.7))), rng.uniform(0.55, 0.85)))
    # and it snaps along a few clean breaks, so a piece seen face on is a shard and never a disc
    turn = rng.uniform(0, math.tau)
    breaks = [(turn + math.tau * (i + rng.uniform(-0.28, 0.28)) / 5.0, rng.uniform(0.34, 0.78)) for i in range(5)]
    for v in bm.verts:
        p = v.co.copy()
        for c, r in bites:
            d = p - c
            if d.length < r:
                p = c + d.normalized() * r
        for a, reach in breaks:
            over = p.x * math.cos(a) + p.y * math.sin(a) - reach
            if over > 0.0:
                p -= Vector((math.cos(a), math.sin(a), 0.0)) * over
        ripple = 0.035 * math.sin(9.0 * (p - bites[0][0]).length)
        v.co = Vector((p.x * width * 0.5, p.y * length * 0.5, (p.z + ripple) * thick * 0.5 * (1.0 - 0.55 * min(1.0, p.xy.length))))
    return _finish(bm, name, smooth=False)


def flesh(name, rng, radius, stretch, torn):
    """A wet torn lump: soft, uneven, with a few pulled tags."""
    bm = bmesh.new()
    bmesh.ops.create_icosphere(bm, subdivisions=4, radius=1.0)
    lobes = [(Vector((rng.gauss(0, 1), rng.gauss(0, 1), rng.gauss(0, 1))).normalized(), rng.uniform(-0.25, 0.40), rng.uniform(2.0, 5.0)) for _ in range(9)]
    tags = [(Vector((rng.gauss(0, 1), rng.gauss(0, 1) + 0.4, rng.gauss(0, 0.5))).normalized(), rng.uniform(0.5, 1.1) * torn) for _ in range(3)]
    for v in bm.verts:
        d = v.co.normalized()
        k = 0.80 + sum(a * max(0.0, d.dot(l)) ** e for l, a, e in lobes) + sum(a * max(0.0, d.dot(l)) ** 22 for l, a in tags)
        v.co = Vector((d.x * k * radius, d.y * k * radius * stretch, d.z * k * radius * 0.8))
    return _finish(bm, name, smooth=True)


# ------------------------------------------------------------------ the burst

def _piece(rng, mesh, mat, reach, spread, size_rank, life=1.0, heat=1.0, cool=3.0, spin=2.6):
    """One thrown piece: a straight, slightly slowing flight with its own slow tumble."""
    a = rng.uniform(-spread, spread)
    d = Vector((math.sin(a), math.cos(a), 0.0))
    return {"mesh": mesh, "mat": mat, "dir": d, "reach": reach, "z": rng.uniform(-0.5, 0.6), "heat": heat, "cool": cool,
            "start": Vector((rng.uniform(-0.10, 0.10), rng.uniform(-0.02, 0.10), 0.0)) * (1.2 if size_rank else 1.0),
            "rot": Euler((rng.uniform(0, math.tau), rng.uniform(0, math.tau), rng.uniform(0, math.tau))),
            "axis": Vector((rng.gauss(0, 1), rng.gauss(0, 1), rng.gauss(0, 1))).normalized(),
            "spin": rng.uniform(0.5, 1.0) * spin * rng.choice((-1.0, 1.0)), "life": life, "face": None}


def _fan(rng, count, spread):
    """Even enough that no side is empty, uneven enough that it is not a spoked wheel."""
    slots = [(-1.0 + 2.0 * (i + 0.5) / count) * spread for i in range(count)]
    rng.shuffle(slots)
    return [a + rng.uniform(-0.45, 0.45) * spread / count for a in slots]


def _aim(piece, angle):
    # the throw is a plume, not a ring: straight out goes furthest, the sides fall short
    piece["dir"] = Vector((math.sin(angle), math.cos(angle), 0.0)) * (0.70 + 0.68 * math.cos(angle) ** 2)
    return piece


def _scrap(rng):
    plate = solid_material("scrap_plate", ((0.25, (0.030, 0.022, 0.018)), (0.50, (0.115, 0.050, 0.022)), (0.72, (0.22, 0.17, 0.13))),
                           0.70, 0.50, ((0.0, (0.45, 0.02, 0.0)), (0.35, (1.0, 0.10, 0.002)), (0.75, (1.0, 0.26, 0.012)), (1.0, (1.0, 0.50, 0.08))),
                           6.5, 0.030, face_heat=0.30, noise_scale=6.0, bump=0.6)
    lump = solid_material("scrap_slag", ((0.3, (0.02, 0.015, 0.012)), (0.7, (0.09, 0.05, 0.03))), 0.4, 0.7,
                          ((0.0, (0.40, 0.015, 0.0)), (0.3, (1.0, 0.08, 0.001)), (0.8, (1.0, 0.24, 0.010)), (1.0, (1.0, 0.46, 0.06))),
                          6.0, 0.05, face_heat=0.95, noise_scale=13.0, bump=0.9, crust=True)
    out = []
    for i, a in enumerate(_fan(rng, 7, 0.95)):
        ln = rng.uniform(0.42, 0.74) if i < 4 else rng.uniform(0.26, 0.40)
        me = torn_plate("plate%d" % i, rng, ln, ln * rng.uniform(0.55, 0.85), 0.035, rng.uniform(-1.0, 1.0))
        out.append(_aim(_piece(rng, me, plate, rng.uniform(1.35, 2.15), 1.0, 1, cool=rng.uniform(2.2, 3.6), spin=3.4), a))
    for i, a in enumerate(_fan(rng, 11, 1.15)):
        me = slag("slag%d" % i, rng, rng.uniform(0.050, 0.105), rng.uniform(1.0, 1.5))
        out.append(_aim(_piece(rng, me, lump, rng.uniform(0.9, 2.45), 1.0, 0, cool=rng.uniform(1.3, 2.6), spin=1.4), a))
    return out


def _steel(rng):
    steel = solid_material("cut_steel", ((0.2, (0.34, 0.37, 0.40)), (0.6, (0.50, 0.54, 0.58)), (0.9, (0.66, 0.70, 0.74))), 0.90, 0.34,
                           ((0.0, (0.02, 0.10, 0.50)), (0.35, (0.10, 0.42, 1.0)), (0.75, (0.45, 0.80, 1.0)), (1.0, (0.92, 0.98, 1.0))),
                           7.0, 0.022, face_heat=0.10, noise_scale=3.0, bump=0.08)
    curl = solid_material("steel_curl", ((0.2, (0.36, 0.40, 0.48)), (0.8, (0.62, 0.66, 0.74))), 1.0, 0.28,
                          ((0.0, (0.02, 0.10, 0.50)), (0.4, (0.12, 0.45, 1.0)), (1.0, (0.85, 0.96, 1.0))), 7.0, 0.018, face_heat=0.45,
                          noise_scale=3.0, bump=0.05)
    out = []
    for i, a in enumerate(_fan(rng, 7, 0.80)):
        ln = rng.uniform(0.36, 0.62) if i < 4 else rng.uniform(0.20, 0.32)
        me = cut_section("section%d" % i, rng, ln, ln * rng.uniform(0.42, 0.66), 0.048)
        out.append(_aim(_piece(rng, me, steel, rng.uniform(1.2, 2.25), 1.0, 1, cool=rng.uniform(2.4, 3.8), spin=2.4), a))
    for i, a in enumerate(_fan(rng, 5, 1.05)):
        me = shaving("curl%d" % i, rng, rng.uniform(0.085, 0.14), rng.uniform(0.075, 0.11), 0.018, rng.uniform(1.2, 2.2))
        out.append(_aim(_piece(rng, me, curl, rng.uniform(1.0, 2.0), 1.0, 0, cool=rng.uniform(1.8, 3.0), spin=3.8), a))
    for i, a in enumerate(_fan(rng, 8, 0.95)):
        me = cut_section("chip%d" % i, rng, rng.uniform(0.09, 0.17), rng.uniform(0.08, 0.14), 0.034)
        out.append(_aim(_piece(rng, me, steel, rng.uniform(1.0, 2.45), 1.0, 0, cool=rng.uniform(1.6, 2.8), spin=4.2), a))
    return out


def _crystal(rng):
    clear = solid_material("clear_crystal", ((0.2, (0.42, 0.50, 0.62)), (0.8, (0.86, 0.90, 0.95))), 0.55, 0.06,
                           ((0.0, (0.55, 0.68, 0.90)), (0.6, (0.86, 0.93, 1.0)), (1.0, (1.0, 1.0, 1.0))), 4.0, 0.020, face_heat=0.14,
                           noise_scale=2.0, bump=0.04, coat=1.0, transmission=0.25, cold_edge=1.1)
    out = []
    for i, a in enumerate(_fan(rng, 8, 0.82)):
        ln = rng.uniform(0.50, 0.86) if i < 4 else rng.uniform(0.28, 0.46)
        me = crystal("splinter%d" % i, rng, ln, ln * rng.uniform(0.32, 0.46))
        out.append(_aim(_piece(rng, me, clear, rng.uniform(1.2, 2.2), 1.0, 1, cool=rng.uniform(2.0, 3.0), spin=2.2), a))
    for i, a in enumerate(_fan(rng, 13, 1.15)):
        ln = rng.uniform(0.11, 0.21)
        me = crystal("chip%d" % i, rng, ln, ln * rng.uniform(0.5, 0.85))
        out.append(_aim(_piece(rng, me, clear, rng.uniform(0.9, 2.5), 1.0, 0, cool=rng.uniform(1.5, 2.6), spin=4.5), a))
    return out


def _obsidian(rng):
    violet = ((0.0, (0.10, 0.015, 0.42)), (0.40, (0.36, 0.10, 1.0)), (0.80, (0.62, 0.36, 1.0)), (1.0, (0.88, 0.80, 1.0)))
    glass = solid_material("obsidian", ((0.2, (0.004, 0.0035, 0.006)), (0.8, (0.018, 0.015, 0.026))), 0.0, 0.10, violet, 9.0, 0.030,
                           face_heat=0.0, noise_scale=2.4, bump=0.10, coat=1.0, cold_edge=0.25)
    ember = solid_material("violet_ember", ((0.2, (0.010, 0.006, 0.020)), (0.8, (0.05, 0.03, 0.09))), 0.0, 0.35, violet, 7.0, 0.05,
                           face_heat=0.8, noise_scale=5.0, bump=0.3)
    out = []
    for i, a in enumerate(_fan(rng, 8, 0.88)):
        ln = rng.uniform(0.66, 1.05) if i < 4 else rng.uniform(0.38, 0.60)
        me = flake("flake%d" % i, rng, ln, ln * rng.uniform(0.60, 0.90), ln * 0.34)
        out.append(_aim(_piece(rng, me, glass, rng.uniform(1.1, 2.15), 1.0, 1, cool=rng.uniform(1.8, 2.8), spin=2.0), a))
    for i, a in enumerate(_fan(rng, 10, 1.10)):
        ln = rng.uniform(0.15, 0.27)
        me = flake("grit%d" % i, rng, ln, ln * rng.uniform(0.7, 1.0), ln * 0.6)
        out.append(_aim(_piece(rng, me, ember, rng.uniform(0.9, 2.4), 1.0, 0, cool=rng.uniform(1.4, 2.4), spin=3.0), a))
    return out


def _tissue(rng):
    ichor = ((0.0, (0.10, 0.12, 0.008)), (0.5, (0.42, 0.55, 0.05)), (1.0, (0.80, 0.95, 0.30)))
    meat = solid_material("tissue", ((0.25, (0.060, 0.009, 0.008)), (0.50, (0.16, 0.030, 0.020)), (0.78, (0.27, 0.10, 0.045))), 0.0, 0.24,
                          ichor, 1.6, 0.06, face_heat=0.35, noise_scale=4.0, bump=0.7, coat=0.9)
    wet = solid_material("ichor", ((0.2, (0.22, 0.24, 0.025)), (0.8, (0.48, 0.52, 0.08))), 0.0, 0.10, ichor, 2.4, 0.08, face_heat=0.9,
                         noise_scale=2.0, bump=0.1, coat=1.0)
    out = []
    for i, a in enumerate(_fan(rng, 6, 0.85)):
        me = flesh("lump%d" % i, rng, rng.uniform(0.13, 0.22) if i < 4 else rng.uniform(0.08, 0.12), rng.uniform(1.2, 1.9), 1.0)
        out.append(_aim(_piece(rng, me, meat, rng.uniform(0.9, 1.9), 1.0, 1, cool=1.6, spin=1.1), a))
    for i, a in enumerate(_fan(rng, 5, 0.95)):
        me = flesh("string%d" % i, rng, rng.uniform(0.055, 0.08), rng.uniform(3.2, 4.6), 0.4)
        out.append(_aim(_piece(rng, me, meat, rng.uniform(1.0, 2.0), 1.0, 0, cool=1.6, spin=0.8), a))
    for i, a in enumerate(_fan(rng, 14, 1.15)):
        me = flesh("bead%d" % i, rng, rng.uniform(0.035, 0.085), rng.uniform(1.0, 1.35), 0.0)
        out.append(_aim(_piece(rng, me, wet, rng.uniform(0.8, 2.45), 1.0, 0, cool=1.2, spin=0.5), a))
    return out


BUILD = {"scrap": _scrap, "machined_steel": _steel, "crystal": _crystal, "obsidian": _obsidian, "tissue": _tissue}

# key, rim, world tint, world strength. Space is dark, so the pieces are drawn by a hard key and a coloured rim.
LIGHTS = {
    "scrap": ((1.0, 0.94, 0.86), 1500.0, (1.0, 0.50, 0.24), 420.0, (0.06, 0.06, 0.07), 0.45),
    "machined_steel": ((1.0, 0.99, 0.97), 1700.0, (0.46, 0.70, 1.0), 800.0, (0.08, 0.09, 0.11), 0.80),
    "crystal": ((1.0, 0.99, 0.96), 1150.0, (0.62, 0.78, 1.0), 900.0, (0.16, 0.19, 0.25), 0.30),
    "obsidian": ((0.90, 0.86, 1.0), 900.0, (0.46, 0.22, 1.0), 420.0, (0.04, 0.03, 0.07), 0.45),
    "tissue": ((1.0, 0.94, 0.80), 900.0, (0.72, 0.86, 0.30), 620.0, (0.06, 0.06, 0.04), 0.45),
}


def _path(u, drag=1.35):
    return (1.0 - math.exp(-drag * u)) / (1.0 - math.exp(-drag))


def build_motes(substance, out_dir, tile=256, samples=64, allow_cpu_selftest=False, only=None):
    """Render one substance's 16 frames as lit_00.png to lit_15.png (straight alpha RGBA)."""
    spec = SUBSTANCES[substance]
    folder = Path(out_dir) / spec["asset"]
    folder.mkdir(parents=True, exist_ok=True)
    started = time.monotonic()
    key_col, key_w, rim_col, rim_w, world, world_k = LIGHTS[substance]
    sc, backend, devices = C.setup_scene(tile=tile, samples=samples, allow_cpu_selftest=allow_cpu_selftest, frame_end=FRAMES,
                                         ambient_tint=world, ambient_strength=world_k, seed=spec["seed"])
    C.add_area_light(sc, "key", (-3.4, 3.0, 4.6), (0, 0.2, 0), energy=key_w, size=2.2, color=key_col)
    C.add_area_light(sc, "rim", (3.6, -2.6, 1.6), (0, 0.2, 0), energy=rim_w, size=2.8, color=rim_col)
    rng = random.Random(spec["seed"])
    pieces = BUILD[substance](rng)
    for i, p in enumerate(pieces):
        p["mesh"].materials.clear()
        p["mesh"].materials.append(p["mat"])
        p["ob"] = C.add_instance_object(sc, "mote_%02d" % i, p["mesh"])
    far = 0.0
    for fi in (range(FRAMES) if only is None else only):
        u = (fi + 0.5) / FRAMES
        for p in pieces:
            at = ORIGIN + p["start"] + p["dir"] * (p["reach"] * _path(u))
            at.z = p["z"] * _path(u)
            big = PIECE * max(v.co.length for v in p["mesh"].vertices)
            room = LIMIT - big
            # pieces never leave the tile: the fan is wide, so clamp the rare long flight just inside the edge
            at.x = max(-room, min(room, at.x))
            at.y = max(-room, min(room, at.y))
            far = max(far, abs(at.x) + big, abs(at.y) + big)
            ob = p["ob"]
            ob.location = at
            ob.rotation_euler = (Matrix.Rotation(p["spin"] * _path(u), 3, p["axis"]) @ p["rot"].to_matrix()).to_euler()
            grow = min(1.0, 0.55 + u * 5.0)          # the first frame is still packed in the contact
            ob.scale = (grow * PIECE,) * 3
            h = p["heat"] * math.exp(-p["cool"] * u)
            ob.color = (h, h, h, 1.0)
        sc.render.filepath = str(folder / ("lit_%02d.png" % fi))
        bpy.ops.render.render(write_still=True)
    return {"asset": spec["asset"], "substance": substance, "faction": spec["faction"], "frames": FRAMES, "tile": tile,
            "samples": samples, "seed": spec["seed"], "pieces": len(pieces), "max_reach": round(far, 3),
            "render_backend": backend, "render_devices": devices, "blender": bpy.app.version_string,
            "seconds": round(time.monotonic() - started, 1)}
