"""Refs #975 run 3. Built module tones, structural weathering and fitted glazing.

The neutral station palette supplies both the metal values and the light.
Only the private coupon stack is configured here.
All drawn maps are own work, dedicated CC0.
"""
import hashlib
import math

import bpy
import numpy as np
import stack as neutral

COUPONS = dict(hgrey='plate', hpanel='plate2', hmetal='edge', htrim='trim', dark='deck')

# Accent decisions belong to complete pressure modules, never random plates.
# Values multiply the neutral station tiles in linear space.
MODULE_TONES = {
    'pale': (.96, .96, .96), 'warm': (.91, .90, .89),
    'steel': (.84, .84, .84), 'slate': (.76, .76, .76),
}


def module_family(module):
    if module.startswith('core_'):
        return ('pale', 'steel', 'pale', 'warm', 'pale', 'warm', 'steel', 'pale', 'pale')[int(module[-2:])-1]
    if module.startswith('tower_'):
        return ('pale', 'steel', 'slate', 'pale', 'steel')[int(module[-1])-1]
    if module.startswith('habitat_'):
        return ('warm', 'pale', 'steel', 'pale', 'warm', 'pale')[int(module.split('_')[1])-1]
    if module in ('arm_2', 'service_finger_3', 'service_finger_6'):
        return 'slate'
    if module.startswith('cargo_'): return 'warm'
    return 'pale'


def configure(stack):
    stack.CAP_LIN = neutral.ZONES['steel_trim']
    stack.BARE = stack.CAP_LIN
    stack.GRIME = neutral.ZONES['trim_recess']
    stack.RUST = stack.RUST_DARK = stack.GRIME
    for zone, base in COUPONS.items():
        stack.ZONES[zone] = dict(stack.ZONES[zone], lo=neutral.ZONES[base], hi=neutral.ZONES[base])
    # The shared patchwork layer was inherited from scavenged Hullbreakers.
    # Disable it on this private stack, including its object-random base tone.
    stack.LAYERS = dict(stack.LAYERS, island_tone=0, plate_var=0, mottle=0, grain=0)
    for zone in COUPONS:
        stack.ZONES[zone].update(patchwork=0, patchwork_parts=0)
    stack.PATCH_FAMILIES_PARTS = []
    return dict(palette_linear=neutral.ZONES, source='neutral orbital station',
                module_tones=MODULE_TONES, plate_variation_percent=3,
                hierarchy='module base > structural zone > +/-1.5 percent plate value',
                rust=0, window_source=neutral.NEUTRAL_EMIT)


def random_value(*values):
    raw = '|'.join(str(v) for v in values).encode()
    return int.from_bytes(hashlib.sha256(raw).digest()[:4], 'little') / 4294967295


def island_tones(mesh, module, zone):
    """One module family; each connected plate varies only +/-1.5 percent."""
    parent = list(range(len(mesh.vertices)))
    def find(i):
        while parent[i] != i:
            parent[i] = parent[parent[i]]
            i = parent[i]
        return i
    for edge in mesh.edges:
        a, b = (find(i) for i in edge.vertices)
        if a != b: parent[b] = a
    tones = {}
    roots = [find(i) for i in range(len(parent))]
    for root in set(roots):
        co = mesh.vertices[root].co
        seed = tuple(round(v, 3) for v in co)
        pick = random_value(module, zone, seed)
        family = MODULE_TONES[module_family(module)]
        tones[root] = np.asarray(family) * (.985 + .03 * pick)
    return roots, tones


def weather(point, normal, cavity, edge, tone):
    """Cavity, bevel and directional soot over connected-panel tones.

    Slow fields live in actual world space and cannot repeat every two units.
    Narrow residue tracks are sampled in the detail tile too. No brown rust.
    """
    x, y, z = point
    damage = max(0.0, min(1.0, (-y + 1) / 24))
    # Exposure is continuous across the entire damaged side. Fine streaks
    # originate at the tile's seams/vents, not a random colour on each island.
    exposure = .6 + .4 * max(0, -normal.y)
    soot = damage * (.20 + .24 * exposure)
    grime = (1 - cavity) * (.80 + .7 * damage)
    worn = min(.16, edge * .65) * cavity
    value = np.maximum(.20, 1 - soot - grime)
    rgb = tone * value * np.array((1 - .10 * damage, 1 - .035 * damage, 1))
    return np.clip(rgb * (1 - worn) + np.array((.94, .96, .97)) * worn, 0, 1)


def encode_srgb(pixels):
    """Byte-backed Blender images take encoded samples in pixels.foreach_set."""
    rgb = pixels[..., :3]
    rgb[:] = np.where(rgb <= .0031308, 12.92 * rgb, 1.055 * rgb ** (1 / 2.4) - .055)


def glass_materials(paint, out, resolution, tile_world):
    """Warm room silhouettes and single inset lenses behind the real mullions."""
    y, x = np.mgrid[0:resolution, 0:resolution].astype(np.float32)
    x = x / resolution * tile_world
    y = y / resolution * tile_world
    cx, cy = np.mod(x, .50) / .50, np.mod(y, .48) / .48
    room = ((cx > .07) & (cx < .93) & (cy > .10) & (cy < .90)).astype(np.float32)
    # Stable room-to-room brightness, a sill and a faint interior equipment row.
    cells = np.sin(np.floor(x/.50)*17.13 + np.floor(y/.48)*31.71) * 43758.5453
    cells -= np.floor(cells)
    room *= np.where(cells < .16, .08, .62 + .34*cells)
    interior = ((cx > .48) & (cx < .58) & (cy < .55)) | ((cy > .28) & (cy < .37))
    room *= np.where(interior, .32, 1)
    arrays = {}
    albedo = np.zeros((resolution, resolution, 4), np.float32)
    reflection = (.5 + .5*np.cos((cx*.65+cy)*math.tau)) * .012
    albedo[..., :3] = neutral.ZONES['glazing'] + room[..., None]*.018
    albedo[..., :3] += reflection[...,None]
    frame = (room == 0)
    albedo[frame,:3] = neutral.ZONES['gunmetal']
    albedo[..., 3] = 1
    arrays['albedo'] = albedo
    orm = np.ones_like(albedo)
    orm[..., 0] = np.where(frame,.64,1)
    orm[..., 1] = np.where(frame, .68, .24 + reflection*5)
    orm[..., 2] = np.where(frame, .60, .38)
    arrays['orm'] = orm
    normal = np.ones_like(albedo)
    gy,gx = np.gradient(np.where(frame,.004,0).astype(np.float32),tile_world/resolution)
    nv = np.stack((-gx,gy,np.ones_like(gx)),axis=2)
    nv /= np.linalg.norm(nv,axis=2,keepdims=True)
    normal[..., :3] = nv*.5+.5
    arrays['normal'] = normal
    glow = np.zeros_like(albedo)
    base, strength = neutral.NEUTRAL_EMIT['viewport']
    glow[..., :3] = room[..., None]*np.asarray(base)
    glow[..., 3] = 1
    arrays['emission'] = glow
    maps = {}
    for channel, pixels in arrays.items():
        if channel in ('albedo', 'emission'):
            encode_srgb(pixels)
        im = paint.new_image('T2_glass_' + channel, resolution, channel in ('albedo', 'emission'))
        im.pixels.foreach_set(pixels.ravel())
        paint.save(im, str(out), im.name)
        maps[channel] = im
    def material(name, images, strength):
        mat = bpy.data.materials.new(name)
        mat.use_nodes = True
        mat['rim_soft'] = True
        nt = mat.node_tree
        bs = nt.nodes.get('Principled BSDF')
        textures = {}
        for channel, im in images.items():
            tex = nt.nodes.new('ShaderNodeTexImage')
            tex.image = im
            tex.extension = 'REPEAT'
            textures[channel] = tex
        nt.links.new(textures['albedo'].outputs['Color'], bs.inputs['Base Color'])
        sep = nt.nodes.new('ShaderNodeSeparateColor')
        nt.links.new(textures['orm'].outputs['Color'], sep.inputs[0])
        nt.links.new(sep.outputs[1], bs.inputs['Roughness'])
        nt.links.new(sep.outputs[2], bs.inputs['Metallic'])
        nt.links.new(textures['emission'].outputs['Color'], bs.inputs['Emission Color'])
        bs.inputs['Emission Strength'].default_value = strength
        normal_node = nt.nodes.new('ShaderNodeNormalMap')
        nt.links.new(textures['normal'].outputs['Color'], normal_node.inputs['Color'])
        nt.links.new(normal_node.outputs[0], bs.inputs['Normal'])
        return mat
    result = dict(dark=material('T2_glass_dark', maps, .035),
                  viewport=material('T2_glass_lit', maps, strength))
    for zone, name in [('blue', 'marker_lens'), ('battery', 'battery_strip')]:
        colour, strength = neutral.NEUTRAL_EMIT[zone]
        # Draw a single lens in normalized face space, not the repeating rooms.
        u,v = x/tile_world,y/tile_world
        bezel = (u < .14) | (u > .86) | (v < .16) | (v > .84)
        light = np.where(bezel, 0, .68 + .22*np.sin(u*math.pi))
        lens_maps = {}
        for channel in arrays:
            pixels = np.ones_like(albedo)
            if channel == 'albedo':
                pixels[...,:3] = np.where(bezel[...,None], neutral.ZONES['gunmetal'], neutral.ZONES['glazing'])
                pixels[...,:3] += light[...,None]*np.array(colour)*.028
            elif channel == 'orm':
                pixels[...,0] = np.where(bezel,.62,1)
                pixels[...,1] = np.where(bezel,.70,.29+light*.10)
                pixels[...,2] = np.where(bezel,.62,.22)
            elif channel == 'normal':
                gy,gx = np.gradient(np.where(bezel,.004,0).astype(np.float32),tile_world/resolution)
                nv = np.stack((-gx,gy,np.ones_like(gx)),axis=2)
                pixels[...,:3] = nv/np.linalg.norm(nv,axis=2,keepdims=True)*.5+.5
            else:
                pixels[...,:3] = light[...,None]*np.array(colour)
            if channel in ('albedo', 'emission'):
                encode_srgb(pixels)
            im = paint.new_image('T2_'+name+'_'+channel,resolution,channel in ('albedo','emission'))
            im.pixels.foreach_set(pixels.ravel())
            paint.save(im,str(out),im.name)
            lens_maps[channel] = im
        result[zone] = material('T2_'+name, lens_maps, strength)
        if zone == 'blue':
            result['gallery_lit'] = material('T2_gallery_pane', lens_maps, neutral.NEUTRAL_EMIT['gallery_lit'][1])
        else:
            result['dock_lamp'] = material('T2_dock_beacon', lens_maps, neutral.NEUTRAL_EMIT['dock_lamp'][1])
    return result


def assign_glazing(ob, materials):
    ob.data.materials.clear()
    for key in ('dark', 'viewport'): ob.data.materials.append(materials[key])
    lit_count = dark_count = 0
    for polygon in ob.data.polygons:
        p = polygon.center
        damaged = p.y < -4
        # Whole panels, with fewer lit rooms on the abandoned side. The broad
        # observation pane gets the same framed, dim-interior window treatment.
        cell = (round(p.x*2), round(p.y*2), round(p.z*2))
        lit = (not ob['module'].startswith('service_finger_') and
               random_value(ob['module'], cell) > (.52 if damaged else .12))
        polygon.material_index = int(lit)
        lit_count += int(lit)
        dark_count += int(not lit)
    return dict(lit_faces=lit_count, dark_faces=dark_count)
