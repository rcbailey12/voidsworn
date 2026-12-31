"""CPU regression for the six wreck kits. Run from the repo root with Python 3:

python tools/blender/build_sheets/interior_3156_selftest.py BLENDER --base origin/main

The parent extracts just the reference build sources, then runs each recipe
in its own background Blender process. No installed assets or GPU required.
"""
import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import runpy
import shutil
import struct
import subprocess
import sys
import tarfile
import tempfile

ROOT = Path(__file__).resolve().parents[3]
PILOTS = ('chorus_C10', 'voidsworn_V17', 'hegemony_H7', 'hegemony_H10', 'corsair_A16', 'deathless_E12', 'ithar_GP1')
FACTIONS = ('hegemony', 'corsair', 'deathless', 'ithar')
SUNWARD = ('voidsworn_S10', 'voidsworn_S8', 'voidsworn_S9O', 'voidsworn_S11', 'voidsworn_V17', 'voidsworn_V18')
LAMPS = {'hegemony': 'directorate_lens', 'hullbreakers': 'work_lamp', 'eclipse': 'violet_bus',
         'voidsworn': 'vigil_lamp', 'ithar': 'gw_in_light'}
# Approved V16-HYBRID watch-bridge forward (+X) embrasure faces on voidsworn_S10.
# Only these two objects may miss a +X exterior ray hit, in these exact face counts;
# every other axis (-X, +Y, -Y, +Z, -Z) and every other interior object must stay 0.
V16_WATCH_EMBRASURE = {
    'in_rb_watch_frame': 113,
    'in_rb_watch_embar': 70,
}
# Approved V16-HYBRID canonical contract digest and authored machine classification
# (matches tools/blender/kits/voidsworn/parts.py MACHINES: gun, engine, thruster, spinal).
# Vents (C1p..C3s, V1p..V3s), radiators (R1..R5), slits, lamps, hatches, and struts stay machine=0.
V16_CONTRACT_CANON_SHA256 = '49f9adc27cb6e5a91de0df61645b86612ac13d1be8540f92099989478afb29f3'
V16_MACHINES = {
    'E1': ('engine', ('E1_body_ember', 'E1_body_glow', 'E1_body_siron', 'E1_body_siron2',
                      'E1_body_sworn', 'E1_mount_siron', 'E1_mount_siron2', 'E1_mount_sworn')),
    'E2': ('engine', ('E2_body_ember', 'E2_body_glow', 'E2_body_siron', 'E2_body_siron2',
                      'E2_body_sworn', 'E2_mount_siron', 'E2_mount_siron2', 'E2_mount_sworn')),
    'L1': ('spinal', ('L1_Oath.L1',)),
    'P1': ('gun', ('P1_Eight Sear casemates',)),
    'P2': ('gun', ('P2_Eight Sear casemates',)),
    'P3': ('gun', ('P3_Eight Sear casemates',)),
    'P4': ('gun', ('P4_Eight Sear casemates',)),
    'Q1p': ('thruster', ('Q1p_body_sworn', 'Q1p_mount_siron2')),
    'Q1s': ('thruster', ('Q1s_body_sworn', 'Q1s_mount_siron2')),
    'Q2p': ('thruster', ('Q2p_body_sworn', 'Q2p_mount_siron2')),
    'Q2s': ('thruster', ('Q2s_body_sworn', 'Q2s_mount_siron2')),
    'S1': ('gun', ('S1_Eight Sear casemates',)),
    'S2': ('gun', ('S2_Eight Sear casemates',)),
    'S3': ('gun', ('S3_Eight Sear casemates',)),
    'S4': ('gun', ('S4_Eight Sear casemates',)),
}
V16_NON_MACHINE_KINDS = frozenset(('radiator', 'vent', 'slit', 'lamp', 'hatch', 'hatchbox', 'strut'))
# Approved V18-HYBRID machine groups (matches tools/blender/kits/voidsworn/parts.py MACHINES)
# and frozen room vigil lamps on voidsworn_V18.
V18_MACHINES = {
    'DTP': ('gun', 30), 'DTS': ('gun', 30), 'FLP': ('gun', 17), 'FLS': ('gun', 17),
    'E1': ('engine', 10), 'E2': ('engine', 10), 'E3': ('engine', 10),
    'RCS0': ('thruster', 4), 'RCS1': ('thruster', 4), 'RCS2': ('thruster', 4), 'RCS3': ('thruster', 4),
}
V18_NON_MACHINE_KINDS = frozenset(('fitting', 'hatch', 'pipe', 'radiator', 'vent'))
V18_LAMPS = ('in_v2_central_tram_vigil_lamp', 'in_v2_drive_reactor_vigil_lamp', 'in_v2_flight_control_vigil_lamp')
I16_HYBRID_UNITS = 16.953449249267578
I16_HYBRID_SHARDS = {
    'hull.npz': '06ea29a754668023132ebcaabb851ac04038371b289c11e73a63126994645a64',
    'fittings.npz': '72e36b2d778777f14f123d4d391b363098e0c25d912f45c97cb694e3cd2a5bcd',
    'rooms.npz': 'fd9c5782727770da1b4188cb576ba915b244b3b4309f38bcc2481c51d85262f9',
    'machines.npz': '544cd9660391b91f3488818ffe6bdeee3b34a1429f73209a40a7800ccb0b4548',
}
I16_MACHINES = {
    'E1': ('engine', ('ithar_GA1_stern', 'ithar_GA1_stern_light')),
    'L1': ('gun', ('L1_iris_blades', 'ithar_GA1_needle', 'ithar_GA1_needle_light')),
    'O1': ('gun', ('ithar_GA1_turret_o1', 'ithar_GA1_turret_o1_light')),
}
I16_INTERIOR_LIGHTS = {
    'in_machines': 352,
    'in_optics': 2216,
}
I16_INTERIOR_ZONES = frozenset((
    'gw_in_frame', 'gw_in_socket', 'gw_in_amber', 'gw_in_violet', 'gw_in_green', 'gw_in_light',
))
# Approved I11-HYBRID canonical contract digest and authored machine classification
# (matches tools/blender/kits/hullbreakers/parts.py MACHINES: gun, engine).
I11_CONTRACT_CANON_SHA256 = 'fc67538f4ae2184622cf4852f0c8dd39f28ef9d90a50611692f41ca81bad5671'
I11_MACHINES = {
    'E1': ('engine', ('ithar_GL1_E1', 'ithar_GL1_E1_light')),
    'S1': ('gun', ('ithar_GL1_S1', 'ithar_GL1_S1_quill0', 'ithar_GL1_S1_quill0_light',
                   'ithar_GL1_S1_quill1', 'ithar_GL1_S1_quill1_light',
                   'ithar_GL1_S1_quill2', 'ithar_GL1_S1_quill2_light')),
    'T1': ('gun', ('ithar_GL1_T1', 'ithar_GL1_T1_arch', 'ithar_GL1_T1_light')),
}
# Approved D22-HYBRID (deathless_E11) manifest digest, interior counts, and machine classification
# (matches tools/blender/kits/eclipse/parts.py MACHINES: gun, spinal, bow_launcher, engine, thruster).
# Reactor eye (C1) and core port (CW1) stay machine=0.
D22_JSON_SHA256 = 'dc35947038efedcf971d5e04c4828390ba88ea120fa8be9d3c54887b5db243e7'
D22_INTERIOR_COUNT = 44
D22_INTERIOR_TRIS = 31946
D22_VIOLET_BUS_OBJS = 7
D22_TRANSVERSE_SEAMS = 2
D22_MACHINES = {
    'A1': ('spinal', ('A1_body_corona', 'A1_body_etrim', 'A1_body_gunv', 'A1_body_lens', 'A1_body_mauve', 'A1_body_shade2')),
    'E1': ('engine', ('E1_body_corona', 'E1_body_gunv')),
    'E2': ('engine', ('E2_body_corona', 'E2_body_gunv')),
    'E3': ('engine', ('E3_body_corona', 'E3_body_gunv')),
    'F1': ('gun', ('F1_mount_etrim', 'F1_mount_gunv', 'F1_turn_corona', 'F1_turn_esmoke', 'F1_turn_etrim', 'F1_turn_gunv',
                   'F1_turn_shade', 'F1_turn_shade2', 'F1_turn_violet')),
    'Q1p': ('thruster', ('Q1p_body_corona', 'Q1p_body_dark', 'Q1p_body_gunv')),
    'Q1s': ('thruster', ('Q1s_body_corona', 'Q1s_body_dark', 'Q1s_body_gunv')),
    'Q2p': ('thruster', ('Q2p_body_corona', 'Q2p_body_dark', 'Q2p_body_gunv')),
    'Q2s': ('thruster', ('Q2s_body_corona', 'Q2s_body_dark', 'Q2s_body_gunv')),
    'T1': ('gun', ('T1_mount_etrim', 'T1_mount_gunv', 'T1_turn_corona', 'T1_turn_esmoke', 'T1_turn_etrim', 'T1_turn_gunv',
                   'T1_turn_shade', 'T1_turn_shade2')),
    'T2': ('gun', ('T2_mount_etrim', 'T2_mount_gunv', 'T2_turn_corona', 'T2_turn_esmoke', 'T2_turn_etrim', 'T2_turn_gunv',
                   'T2_turn_shade', 'T2_turn_shade2')),
}
D22_NON_MACHINE_KINDS = frozenset(('core', 'corewin'))
# Approved V1b_r_23 Daybreak hybrid machine groups (matches tools/blender/kits/voidsworn/parts.py MACHINES)
# on voidsworn_S8.
V1BR_MACHINES = {
    'E1': ('engine', 7), 'E2': ('engine', 7),
    'F1': ('gun', 24), 'F2': ('gun', 24),
    'P1': ('gun', 8), 'P2': ('gun', 8), 'P3': ('gun', 8), 'P4': ('gun', 8), 'P5': ('gun', 8),
    'Q0': ('thruster', 8), 'Q1': ('thruster', 8), 'Q2': ('thruster', 8), 'Q3': ('thruster', 8),
    'S1': ('gun', 8), 'S2': ('gun', 8), 'S3': ('gun', 8), 'S4': ('gun', 8), 'S5': ('gun', 8),
    'T1': ('gun', 26), 'T2': ('gun', 26),
}
V1BR_NON_MACHINE_KINDS = frozenset(('fitting', 'radiator'))
I14_HYBRID_UNITS = 6.261775732040405
I14_HYBRID_SHARDS = {
    'glass.npz': '451ed48266cfbc072313792f605e78ba10d51d4d802cf24e9fb09acdbc72f480',
    'ribbons.npz': '8ea405695299d2c11b0359bd4c08b3dfcffafa50600baa7a278423249f8a0ad5',
    'fittings.npz': 'a10d555c841816efe7362a00710671637cab423d8a55505c325126facd089318',
    'rooms.npz': '67aabea10c07a2b745eab1df8424515b4227c462a2f9130896026858e3a93cb4',
}
I14_MACHINES = {
    'E1': ('engine', ('ithar_GS1_drive', 'ithar_GS1_drive_light')),
    'S1': ('gun', (
        'ithar_GS1_S1', 'ithar_GS1_S1_Crystal', 'ithar_GS1_S1_Crystal_light',
        'ithar_GS1_S1_Shaft0', 'ithar_GS1_S1_Shaft0_light',
        'ithar_GS1_S1_Shaft1', 'ithar_GS1_S1_Shaft1_light',
        'ithar_GS1_S1_Shaft2', 'ithar_GS1_S1_Shaft2_light',
    )),
}
I14_INTERIOR_LIGHTS = {
    'in_Partition': 224,
    'gw_crew_01': 90, 'gw_engroom_01': 90, 'gw_crew_02': 90, 'gw_engroom_02': 90,
    'gw_machineryp_10': 180, 'gw_machinerys_10': 180, 'gw_crew_10': 180,
    'gw_crew_11': 180, 'gw_magazine_11': 180, 'gw_crew_12': 90,
}
I14_INTERIOR_ZONES = frozenset((
    'gw_in_frame', 'gw_in_socket', 'gw_in_amber', 'gw_in_violet', 'gw_in_green', 'gw_in_light',
))
I14_AFT_ROOMS = frozenset(('gw_crew_01', 'gw_engroom_01', 'gw_crew_02', 'gw_engroom_02'))
I14_FWD_ROOMS = frozenset((
    'gw_machineryp_10', 'gw_machinerys_10', 'gw_crew_10',
    'gw_crew_11', 'gw_magazine_11', 'gw_crew_12',
))
# Approved C16-HYBRID canonical contract digest and machine groups (matches
# tools/blender/kits/hullbreakers/parts.py MACHINES) on corsair_A20.
C16_CONTRACT_CANON_SHA256 = '6b8c80e75fb06eca56ab7c0a15a0226faea60d4d6ebd56ab4f6014eb65710db6'
C16_MACHINES = {
    'AN1': ('antenna', 3),
    'D1': ('dish', 5), 'D2': ('dish', 5),
    'E1': ('engine', 6), 'E2': ('engine', 6), 'E3': ('engine', 6), 'E4': ('engine', 6), 'E5': ('engine', 6),
    'I1': ('tube', 3), 'I2': ('tube', 3), 'I3': ('tube', 1),
    'J1': ('claw_arm', 3), 'J2': ('claw_arm', 3), 'J3': ('claw_arm', 3), 'J4': ('claw_arm', 3),
    'Q1': ('thruster', 3), 'Q2': ('thruster', 3), 'Q3': ('thruster', 3), 'Q4': ('thruster', 3),
    'SB1': ('engine', 3),
    'T1': ('gun', 7), 'T2': ('gun', 7),
}
C16_MACHINE_KINDS = frozenset(('gun', 'tube', 'engine', 'thruster', 'claw_arm', 'antenna', 'dish'))
C16_NON_MACHINE_KINDS = frozenset(('bay', 'bolt', 'craft', 'gear', 'glass', 'hatch', 'lamp', 'louvre', 'pipe', 'truss'))


def snapshot(scene):
    # Check every authored socket and mount, including the orientation and
    # the ownership of machines which the runtime assigns whole at a cut.
    points = {k: json.loads(scene[k]) for k in ('r209_hp', 'r209_guns', 'r209_points', 'r209_t_paths', 'r209_l_lines')}
    points['stations'] = list(scene['r209_t_lines'])
    machines = {}
    for ob in scene.objects:
        if ob.type == 'MESH' and ob.get('machine'):
            group = str(ob.get('grp') or ob.name)
            machines.setdefault(group, []).append((ob.name, [list(row) for row in ob.matrix_world],
                                                    [list(p) for p in ob.bound_box]))
    points['machines'] = {k: sorted(v) for k, v in machines.items()}
    return hashlib.sha256(json.dumps(points, sort_keys=True).encode()).hexdigest()


def check_rooms(rooms, authored, scale):
    """Compare the GLB to the sheet's K.room rows, independent of the saved boxes."""
    import destruct_v2
    assert authored and sorted(r['name'] for r in rooms) == sorted(authored), (rooms, authored)
    for room in rooms:
        name = room['name']
        row = authored[name]
        assert room['kind'] == row['mat'], (room, row)
        assert room['role'] == destruct_v2.room_role(row['mat'], name), room
        # GLB maps XYZ to XZ-Y. The reflected axis takes its opposite extreme.
        for i, end in enumerate(('lo', 'hi')):
            expected = (row['x'][i], row['z'][i], -row['y'][1-i])
            # destruct_v2 writes six decimal places.
            assert len(room[end]) == 3 and all(abs(a - b*scale) < 1e-6
                                               for a, b in zip(room[end], expected)), (room, row, scale)
    print('Verified', len(rooms), 'authored rooms, kinds, roles and bounds', flush=True)


def export_check(path, ship, ratio, authored, scale, keep=None):
    """Read back the real GLB, keeping the test export out of the game."""
    # The exporter deliberately strips interiors from strike craft.
    import gamedata
    wing = gamedata.ship_attr(ship['game_ship'], 'cls') == 'Squadron'
    with tempfile.TemporaryDirectory(prefix='bays3156-') as tmp:
        sys.argv = ['export7.py', '--', str(path), tmp, 'maps=2048', 'unbaked=1']
        runpy.run_path(str(path.parents[1] / 'export7.py'), run_name='__main__')
        # Keep a copy for independent check_export and headless seam runs.
        model = Path(tmp) / (ship['game_code'] + '.glb')
        if keep:
            shutil.copytree(tmp, keep / ship['ship'], dirs_exist_ok=True)
        with model.open('rb') as stream:
            header = stream.read(20)
            assert header[:4] == b'glTF' and header[16:20] == b'JSON'
            doc = json.loads(stream.read(struct.unpack_from('<I', header, 12)[0]))
        if wing:
            assert not any('voidsworn_destruct' in node.get('extras', {}) for node in doc['nodes'])
            return True
        contract = next(node['extras']['voidsworn_destruct'] for node in doc['nodes']
                        if 'voidsworn_destruct' in node.get('extras', {}))
        assert contract['interior_kit'] == 3 and contract['interior_materials']
        assert math.isclose(contract['wreck_skin_ratio'], ratio)
        if ship['faction'] == 'chorus':
            zones = contract['interior_zones']
            assert all(name in contract['interior_materials'] for name in zones)
            assert {'vein', 'bonefr', 'gland', 'organ', 'septum'} <= set(zones.values()), zones
            for name, zone in zones.items():
                assert contract['interior_roles'][name] in ('bone', 'organ', 'gland'), zone
        if ship['ship'] == 'hegemony_H7':
            assert len(authored) == 24
        if ship.get('destruct_v2'):
            check_rooms(contract['v2']['rooms'], authored, scale)
        return True


def check_seams(scene, ribs):
    """Use the exporter seam paths, including the horizontal span of a peel.
    A rib crosses if an edge has endpoints on opposite sides of a seam.
    """
    import destruct_v2
    import numpy as np

    paths = json.loads(scene['r209_t_paths'])
    seams = []
    for x, path in zip(scene['r209_t_lines'], paths):
        seam = dict(p=[x, 0, 0])
        if path:
            seam['path'] = [(px, -py) for px, py in path]
        seams.append(seam)
    for z, x0, x1 in json.loads(scene['r209_l_lines']):
        seams.append(dict(p=[0, z, 0], span=[x0, x1]))

    def glb(v):
        return (v.x, v.z, -v.y)

    edges = np.array([(glb(a), glb(b)) for a, b in ribs])
    bits = destruct_v2.signature(edges.reshape(-1, 3), seams).reshape(len(edges), 2, -1)
    crossed = bits[:, 0] != bits[:, 1]
    for j, seam in enumerate(seams):
        if 'span' in seam:
            z = seam['p'][1]
            crossed[:, j] &= (edges[:, 0, 1]-z)*(edges[:, 1, 1]-z) <= 0
    missed = np.where(~crossed.any(axis=0))[0].tolist()

    # Stage 7 gives all triangles in the same fixed machine box one owner.
    # Overlapping boxes on opposite sides can reassign only part of a machine.
    groups = {}
    for ob in scene.objects:
        if ob.type == 'MESH' and ob.get('machine') and not ob.parent:
            groups.setdefault(ob.get('grp') or ob.name, []).append(ob)
    boxes = []
    triangles = []
    for name, parts in sorted(groups.items()):
        points = []
        for ob in parts:
            vertices = np.array([glb(ob.matrix_world @ v.co) for v in ob.data.vertices])
            points.append(vertices)
            if ob.data.loop_triangles:
                triangles.append(vertices[[list(t.vertices) for t in ob.data.loop_triangles]])
        coords = np.concatenate(points)
        boxes.append((name, coords.min(0), coords.max(0)))
    split = []
    if triangles:
        tri = np.concatenate(triangles)
        owners = destruct_v2.signature([(a+b)/2 for _, a, b in boxes], seams)
        labels = destruct_v2.tri_bits(tri, seams)
        masks = []
        for (_, a, b), owner in zip(boxes, owners):
            eps = destruct_v2.MACHINE_EPS
            mask = ((tri >= a-eps) & (tri <= b+eps)).all(axis=(1, 2))
            labels[mask] = owner
            masks.append(mask)
        split = [name for (name, _, _), mask, owner in zip(boxes, masks, owners)
                 if (labels[mask] != owner).any()]
    return len(seams), missed, len(boxes), split


def probe(seam, sections, tree, names, shell):
    import kit
    import numpy as np
    from mathutils import Vector
    s = kit.sec_at(sections, seam['x'])
    ry, rz = min(s[1:3]), (s[4] - s[3]) * 0.5
    r = min(ry, rz)
    path = sorted(seam['path'], key=lambda p: p[1])
    xs, ys = zip(*path)
    rows = []
    for side in (-1, 1):
        visible, deep, ribs = set(), [], set()
        direction = Vector((side, 0, 0))
        end_x = sections[0 if side > 0 else -1][0]
        # A short end cap has less axial room than its transverse radius.
        room = min(r, abs(end_x - seam['x']) - shell)
        assert room > 0
        for j in range(-36, 37):
            y = ry * j / 44
            x = float(np.interp(y, ys, xs))
            for k in range(-36, 37):
                if j*j + k*k > 36*36:
                    continue
                z = (s[4] + s[3]) * 0.5 + rz * k / 44
                # First hits only. Neither empty sky nor an occluded triangle counts.
                _, _, i, depth = tree.ray_cast(Vector((x, y, z)), direction, 1.6 * r)
                if i is None:
                    continue
                visible.add(i)
                if depth >= 0.35 * room:
                    deep.append(depth)
                if names[i] == 'in_thorax_%s_bonefr' % seam['name']:
                    ribs.add(i)
        row = dict(seam=seam['name'], bank=side, visible=len(visible), ribs=len(ribs),
                   deep_rays=len(deep), depth=round(float(np.median(deep)), 4) if deep else 0,
                   radius=round(r, 4), room=round(room, 4))
        print('CHEST', row, flush=True)
        rows.append(row)
    return rows


def check_chorus(k):
    """Measure actual visibility on both banks before the recipe rescales the sheet."""
    from mathutils.bvhtree import BVHTree
    from mathutils import Vector
    verts, faces, names = [], [], []
    for ob in k.cin.objects:
        if ob.type != 'MESH':
            continue
        if ob.name.startswith('in_thorax_') and ob.name.endswith('_bonefr'):
            mesh = ob.data
            assert all(face.use_smooth for face in mesh.polygons), ob.name
            assert all(len(face.vertices) == 4 or len(face.vertices) >= 12 for face in mesh.polygons), ob.name
            # Each fitted membrane should have a continuous aperture ring.
            # Count closed quad-only components, excluding all capped ribs.
            septum = k.cin.objects.get(ob.name.replace('_bonefr', '_septum'))
            if septum:
                neighbors = [set() for _ in mesh.vertices]
                for edge in mesh.edges:
                    a, b = edge.vertices
                    neighbors[a].add(b)
                    neighbors[b].add(a)
                caps = {v for f in mesh.polygons if len(f.vertices) > 4 for v in f.vertices}
                todo = set(range(len(neighbors)))
                rings = 0
                while todo:
                    island = {todo.pop()}
                    stack = list(island)
                    while stack:
                        new = neighbors[stack.pop()] & todo
                        todo.difference_update(new)
                        island.update(new)
                        stack.extend(new)
                    if island.isdisjoint(caps):
                        assert len(island) >= 100 * 16 and all(len(neighbors[v]) == 4 for v in island)
                        rings += 1
                assert rings * 80 == len(septum.data.polygons), (ob.name, rings)
        offset = len(verts)
        verts.extend(ob.matrix_world @ v.co for v in ob.data.vertices)
        for tri in ob.data.loop_triangles:
            faces.append(tuple(offset+i for i in tri.vertices))
            names.append(ob.name)
    body = next(o for o in k.coll.objects if o.name in (k.code+'_body', k.code+'_hull'))
    shell = body.modifiers['shell'].thickness
    tree = BVHTree.FromPolygons(verts, faces, all_triangles=True)
    skin = BVHTree.FromPolygons([body.matrix_world @ v.co for v in body.data.vertices],
                                [p.vertices[:] for p in body.data.polygons])
    assert not tree.overlap(skin), k.code
    # The organic skin has open pores. Require a positive winding vote
    # from first hits on the actual skin, including the two axial rays.
    axes = [Vector(v)*side for v in ((1,0,0), (0,1,0), (0,0,1)) for side in (-1,1)]
    for i, face in enumerate(faces):
        centre = sum((verts[j] for j in face), Vector()) / 3
        votes = 0
        for axis in axes:
            normal = skin.ray_cast(centre, axis)[1]
            if normal is not None:
                votes += 1 if normal.dot(axis) > 0 else -1
        assert votes > 0, (k.code, names[i], centre)
    rows = [row for seam in k.inside if seam.get('kind') == 'break'
            for row in probe(seam, k.hull_sections, tree, names, shell)]
    assert rows and all(r['visible'] >= 100 and r['ribs'] >= 10 and r['deep_rays'] >= 200 for r in rows), rows
    return len(rows)


def check_lenses(inside, faction, ship_name=''):
    """Check UVs on every service lamp and recessed seats on all kit fixtures."""
    import numpy as np
    from mathutils.bvhtree import BVHTree
    lamp = LAMPS[faction]
    if ship_name == 'ithar_GS1':
        # Authored I14-HYBRID interior objects carry pre-triangulated box UVs and gw_in_light
        # geometry inside in_Partition and all 10 gw_* rooms, enclosed by frames/decks and room walls.
        by_name = {o.name: o for o in inside}
        for req in ('in_Frame', 'in_Deck', *I14_INTERIOR_LIGHTS):
            assert req in by_name, f'ithar_GS1: missing {req}'
        gallery_pts = np.vstack([
            np.array([v.co[:] for v in by_name[n].data.vertices], dtype=np.float64)
            for n in ('in_Frame', 'in_Deck')
        ])
        g_lo, g_hi = gallery_pts.min(axis=0), gallery_pts.max(axis=0)
        count = 0
        for ob_name, want_faces in I14_INTERIOR_LIGHTS.items():
            ob = by_name[ob_name]
            mesh = ob.data
            assert mesh.uv_layers.get('UVMap') is not None and len(mesh.polygons) > 0, ob.name
            mats = list(mesh.materials)
            light_idx = next((i for i, m in enumerate(mats) if m.name == lamp), -1)
            assert light_idx >= 0, (ob.name, [m.name for m in mats])
            shader = mats[light_idx].node_tree.nodes['Principled BSDF'].inputs
            assert shader['Metallic'].default_value == 0.0, ob.name
            assert shader['Emission Strength'].default_value > 0.0, ob.name
            uv = mesh.uv_layers['UVMap'].data
            lit_polys = [p for p in mesh.polygons if p.material_index == light_idx]
            assert len(lit_polys) == want_faces, (ob.name, len(lit_polys), want_faces)
            assert all(len(p.loop_indices) == 3 for p in lit_polys), ob.name
            uvs = np.array([tuple(uv[i].uv) for p in lit_polys for i in p.loop_indices], dtype=np.float64)
            assert np.isfinite(uvs).all() and (uvs.max(axis=0) - uvs.min(axis=0)).max() > 0, ob.name
            v_pts = np.array([mesh.vertices[vi].co[:] for vi in sorted({vi for p in lit_polys for vi in p.vertices})],
                             dtype=np.float64)
            v_lo, v_hi = v_pts.min(axis=0), v_pts.max(axis=0)
            if ob_name == 'in_Partition':
                h_lo, h_hi = g_lo, g_hi
            else:
                h_idxs = sorted({vi for p in mesh.polygons
                                 if mats[p.material_index].name in ('gw_in_frame', 'gw_in_socket')
                                 for vi in p.vertices})
                h_pts = np.array([mesh.vertices[vi].co[:] for vi in h_idxs], dtype=np.float64)
                h_lo, h_hi = h_pts.min(axis=0), h_pts.max(axis=0)
            assert np.maximum(0.0, np.maximum(h_lo - v_lo, v_hi - h_hi)).max() <= 1e-4, ob.name
            count += len(lit_polys)
        assert count == sum(I14_INTERIOR_LIGHTS.values()), (ship_name, count)
        return count
    frames = {}
    lenses = []
    for ob in inside:
        mat = ob.data.materials[0]
        if mat.name in ('frame', 'gw_in_socket') and ob.get('dress_of'):
            frames.setdefault(ob['dress_of'], []).append(BVHTree.FromPolygons(
                [v.co for v in ob.data.vertices], [p.vertices[:] for p in ob.data.polygons]))
        if mat.name == lamp:
            assert mat['interior_role'] == 'wall' and mat['interior_zone'] == lamp
            if ship_name != 'voidsworn_V18':
                assert 0 < mat.node_tree.nodes['Principled BSDF'].inputs['Emission Strength'].default_value < 1
            lenses.append(ob)
    count = 0
    if ship_name == 'voidsworn_V18':
        # Frozen V18-HYBRID interior lamps are pre-triangulated with continuous UVs and sit inside
        # their authored room housings; Stage 5 voidsworn/stack.py inside_material supplies emission.
        assert sorted(o.name for o in lenses) == list(V18_LAMPS), sorted(o.name for o in lenses)
        for ob in lenses:
            mesh = ob.data
            assert mesh.uv_layers.get('UVMap') is not None and len(mesh.polygons) > 0, ob.name
            uv = mesh.uv_layers['UVMap'].data
            uvs = np.array([tuple(uv[i].uv) for poly in mesh.polygons for i in poly.loop_indices], dtype=np.float64)
            assert np.isfinite(uvs).all() and (uvs.max(axis=0) - uvs.min(axis=0)).max() > 0, ob.name
            assert all(len(poly.loop_indices) == 3 for poly in mesh.polygons), ob.name
            prefix = ob.name[:-len('_vigil_lamp')] + '_'
            siblings = [o for o in inside if o is not ob and o.name.startswith(prefix)]
            assert siblings, ob.name
            s_pts = np.concatenate([np.array([v.co[:] for v in s.data.vertices], dtype=np.float64) for s in siblings])
            l_pts = np.array([v.co[:] for v in mesh.vertices], dtype=np.float64)
            assert np.maximum(0.0, np.maximum(s_pts.min(0) - l_pts.min(0), l_pts.max(0) - s_pts.max(0))).max() <= 1e-4, ob.name
            count += max(1, len(mesh.vertices) // 8)
        assert count, faction
        return count
    if ship_name == 'voidsworn_S10':
        # Frozen V16-HYBRID interior parts are pre-triangulated with continuous box UVs and
        # welded vertex ordering, so verify triangulated UV integrity and housing containment.
        frame_boxes = {}
        for ob in inside:
            if ob.data.materials[0].name == 'frame' and ob.get('dress_of'):
                pts = np.array([v.co[:] for v in ob.data.vertices], dtype=np.float64)
                lo, hi = pts.min(axis=0), pts.max(axis=0)
                if ob['dress_of'] in frame_boxes:
                    p_lo, p_hi = frame_boxes[ob['dress_of']]
                    frame_boxes[ob['dress_of']] = (np.minimum(p_lo, lo), np.maximum(p_hi, hi))
                else:
                    frame_boxes[ob['dress_of']] = (lo, hi)
        bezels = next((o for o in inside if o.name == 'in_bh_corridor_lamp_bezels'), None)
        assert bezels is not None, 'voidsworn_S10: missing in_bh_corridor_lamp_bezels'
        b_pts = np.array([v.co[:] for v in bezels.data.vertices], dtype=np.float64)
        b_lo, b_hi = b_pts.min(axis=0), b_pts.max(axis=0)
        assert len(lenses) >= 18, f'voidsworn_S10: expected >= 18 vigil_lamp objects, got {len(lenses)}'
        for ob in lenses:
            mesh = ob.data
            assert mesh.uv_layers.get('UVMap') is not None and len(mesh.polygons) > 0, ob.name
            uv = mesh.uv_layers['UVMap'].data
            uvs = np.array([tuple(uv[i].uv) for poly in mesh.polygons for i in poly.loop_indices], dtype=np.float64)
            assert np.isfinite(uvs).all() and (uvs.max(axis=0) - uvs.min(axis=0)).max() > 0, ob.name
            assert all(len(poly.loop_indices) == 3 for poly in mesh.polygons), ob.name
            l_pts = np.array([v.co[:] for v in mesh.vertices], dtype=np.float64)
            l_lo, l_hi = l_pts.min(axis=0), l_pts.max(axis=0)
            if not ob.get('dress_of'):
                assert ob.name.startswith('in_bh_corridor_lamps') and faction == 'voidsworn', ob.name
                assert len(mesh.vertices) % 8 == 0 and len(mesh.polygons) == len(mesh.vertices) // 8 * 10, ob.name
                assert np.maximum(0.0, np.maximum(b_lo - l_lo, l_hi - b_hi)).max() <= 1e-4, ob.name
                continue
            assert ob['dress_of'] in frame_boxes, (ob.name, ob['dress_of'])
            f_lo, f_hi = frame_boxes[ob['dress_of']]
            assert np.maximum(0.0, np.maximum(f_lo - l_lo, l_hi - f_hi)).max() <= 1e-4, (ob.name, ob['dress_of'])
            count += max(1, len(mesh.vertices) // 8)
        assert count, faction
        return count
    if ship_name == 'ithar_GA1':
        # Authored I16-HYBRID interior objects carry pre-triangulated box UVs and multi-material
        # slots (gw_in_light inside in_machines and in_optics) enclosed by in_liner.
        liner = next((o for o in inside if o.name == 'in_liner'), None)
        assert liner is not None, 'ithar_GA1: missing in_liner'
        l_pts = np.array([v.co[:] for v in liner.data.vertices], dtype=np.float64)
        l_lo, l_hi = l_pts.min(axis=0), l_pts.max(axis=0)
        by_name = {o.name: o for o in inside}
        for ob_name, want_faces in I16_INTERIOR_LIGHTS.items():
            assert ob_name in by_name, f'ithar_GA1: missing {ob_name}'
            ob = by_name[ob_name]
            mesh = ob.data
            assert mesh.uv_layers.get('UVMap') is not None and len(mesh.polygons) > 0, ob.name
            mats = list(mesh.materials)
            light_idx = next((i for i, m in enumerate(mats) if m.name == lamp), -1)
            assert light_idx >= 0, (ob.name, [m.name for m in mats])
            shader = mats[light_idx].node_tree.nodes['Principled BSDF'].inputs
            assert shader['Metallic'].default_value == 0.0, ob.name
            assert shader['Emission Strength'].default_value > 0.0, ob.name
            uv = mesh.uv_layers['UVMap'].data
            lit_polys = [p for p in mesh.polygons if p.material_index == light_idx]
            assert len(lit_polys) == want_faces, (ob.name, len(lit_polys), want_faces)
            assert all(len(p.loop_indices) == 3 for p in lit_polys), ob.name
            uvs = np.array([tuple(uv[i].uv) for p in lit_polys for i in p.loop_indices], dtype=np.float64)
            assert np.isfinite(uvs).all() and (uvs.max(axis=0) - uvs.min(axis=0)).max() > 0, ob.name
            v_idxs = sorted({vi for p in lit_polys for vi in p.vertices})
            v_pts = np.array([mesh.vertices[vi].co[:] for vi in v_idxs], dtype=np.float64)
            v_lo, v_hi = v_pts.min(axis=0), v_pts.max(axis=0)
            assert np.maximum(0.0, np.maximum(l_lo - v_lo, v_hi - l_hi)).max() <= 1e-4, ob.name
            count += len(lit_polys)
        assert count == sum(I16_INTERIOR_LIGHTS.values()), (ship_name, count)
        return count
    for ob in lenses:
        mesh = ob.data
        uv = mesh.uv_layers['UVMap'].data
        assert len(mesh.vertices) % 8 == 0
        for poly in mesh.polygons:
            assert {tuple(uv[i].uv) for i in poly.loop_indices} == {(0,0), (0,1), (1,0), (1,1)}
        # The original Vigil sheet also authors open-backed corridor sconces.
        if not ob.get('dress_of'):
            assert ob.name.startswith('in_bh_corridor_lamps') and faction == 'voidsworn'
            assert len(mesh.polygons) == len(mesh.vertices)//8*5
            continue
        assert len(mesh.polygons) == len(mesh.vertices)//8*6
        for j in range(0, len(mesh.vertices), 8):
            v = [mesh.vertices[j+i].co for i in range(8)]
            n = (v[4]-v[0]).normalized()
            half = (v[3]-v[0])*.5
            face = (v[4]+v[6])*.5
            # A ray from above the lens edge must hit a higher rim on both sides.
            for side in (-1, 1):
                pt = face + half*1.38*side
                assert any(t.ray_cast(pt, n, half.length*2)[0] is not None or
                           t.ray_cast(pt+n*half.length*2, -n, half.length*2)[0] is not None
                           for t in frames[ob['dress_of']]), (ob.name, j)
            count += 1
    assert count, faction
    if faction == 'eclipse':
        # Every electrical bay needs ribs, capacitors and lights in all
        # four quadrants. Sample along its length to catch hollow stretches.
        members = {}
        for ob in inside:
            if ob.get('bay_member') in ('lamp', 'hardware', 'frame'):
                members.setdefault(ob['dress_of'], {})[ob['bay_member']] = ob
        assert members
        for room, parts in members.items():
            assert {'frame', 'hardware', 'lamp'} <= parts.keys(), room
            for part, ob in parts.items():
                points = np.array([v.co[:] for v in ob.data.vertices])
                spans = np.ptp(points, axis=0)
                assert min(spans) > 0
                centred = (points - (points.max(0)+points.min(0))/2) / spans
                assert all(np.any((centred[:, 1]*y > .1) & (centred[:, 2]*z > .1))
                           for y in (-1, 1) for z in (-1, 1)), ob.name
                if part == 'hardware':
                    # A single pylon per side cannot fill a capacitor bank.
                    assert all(np.any(abs(centred[:, 0]-x) <= .17) for x in (-.33, 0, .33)), room
    return count


def _scene_has(scene, key):
    try:
        return key in scene
    except TypeError:
        return False


def _assert_contract_close(got, exp, path, tol=1e-4):
    """Exact structural, key-set, vector-length, and float-tolerance check against a contract record."""
    if isinstance(exp, dict):
        assert type(got) is dict, f'{path}: expected dict, got {type(got).__name__}'
        assert set(got) == set(exp), f'{path}: key mismatch got={sorted(got)} expected={sorted(exp)}'
        for key in sorted(exp):
            _assert_contract_close(got[key], exp[key], f'{path}.{key}', tol)
        return
    if isinstance(exp, (list, tuple)):
        assert isinstance(got, (list, tuple)), f'{path}: expected sequence, got {type(got).__name__}'
        assert len(got) == len(exp), f'{path}: length mismatch got={len(got)} expected={len(exp)}'
        for idx, (a, b) in enumerate(zip(got, exp)):
            _assert_contract_close(a, b, f'{path}[{idx}]', tol)
        return
    if isinstance(exp, bool):
        assert type(got) is bool and got == exp, f'{path}: got {got!r}, expected {exp!r}'
        return
    if isinstance(exp, (int, float)):
        assert isinstance(got, (int, float)) and not isinstance(got, bool), (
            f'{path}: expected number, got {got!r}')
        if path.endswith('.slot'):
            assert type(got) is int and got == exp, f'{path}: got {got!r}, expected {exp!r}'
            return
        val = float(got)
        assert math.isfinite(val) and abs(val - float(exp)) <= tol, (
            f'{path}: got {got!r}, expected {exp!r} (tol={tol})')
        return
    assert type(got) is type(exp) and got == exp, f'{path}: got {got!r}, expected {exp!r}'


def _v16_socket_summary(scene):
    """JSON-native summary of authored sockets, seams, and machine groups for base parity."""
    hp = json.loads(scene['r209_hp'])
    guns = json.loads(scene['r209_guns'])
    pts = json.loads(scene['r209_points'])
    counts = {}
    rcs_shapes = []
    for p in pts:
        key = (p['kind'], p['side'])
        counts[key] = counts.get(key, 0) + 1
        if p['kind'] == 'rcs':
            mouths = p.get('mouths') or ()
            mdir = p.get('mouth_dir') or ()
            bore = p.get('bore_radius', 0.0)
            rcs_shapes.append([
                p['side'],
                len(mouths),
                all(isinstance(m, (list, tuple)) and len(m) == 3 for m in mouths),
                len(mdir),
                isinstance(bore, (int, float)) and not isinstance(bore, bool) and math.isfinite(bore) and bore > 0.0,
            ])
    machines = sorted({str(ob.get('grp') or ob.name) for ob in scene.objects
                       if ob.type == 'MESH' and ob.get('machine')})
    return dict(
        engines=sorted([e['name'], [round(float(c), 3) for c in (e.get('dir') or ())]]
                       for e in hp['engines']),
        muzzles=sorted([m['name'], m['socket'], m['slot'], m['part'],
                        len(m.get('tip') or ()), len(m.get('aim') or ()), len(m.get('normal') or ())]
                       for m in hp['muzzles']),
        bays=sorted(b['name'] for b in hp.get('bays', ())),
        guns=sorted([g[0], len(g[1]) if len(g) > 1 else -1, len(g[2]) if len(g) > 2 else -1]
                    for g in guns),
        point_counts=sorted([k, s, c] for (k, s), c in counts.items()),
        rcs_shapes=sorted(rcs_shapes),
        t_lines=len(list(scene['r209_t_lines'])),
        l_lines=len(json.loads(scene['r209_l_lines'])),
        machines=machines,
    )


def check_v16_machines_and_sockets(root, scene):
    """Validate frozen V16-HYBRID authored machine ownership, bounds, and contract socket parity."""
    import numpy as np
    from mathutils import Vector

    hybrid_dir = root / 'tools/blender/build_sheets/ships/v16_hybrid'
    contract_path = hybrid_dir / 'V16_37_contract.json'
    meta = json.loads(contract_path.read_text(encoding='utf-8'))
    canon_sha = hashlib.sha256(json.dumps(meta, sort_keys=True).encode('utf-8')).hexdigest()
    assert canon_sha == V16_CONTRACT_CANON_SHA256, (canon_sha, V16_CONTRACT_CANON_SHA256)

    # Verify shard hashes and derive expected normalized machine mesh bounds independently.
    chunks = []
    for shard in meta['chunks']:
        shard_path = hybrid_dir / shard['file']
        assert hashlib.sha256(shard_path.read_bytes()).hexdigest() == shard['sha256'], shard['file']
        with np.load(shard_path, allow_pickle=False) as arc:
            chunks.append(arc['triangles'])
    raw = np.concatenate(chunks)
    assert hashlib.sha256(raw).hexdigest() == meta['sha256'], 'V16_37 raw mesh hash mismatch'
    all_machine_names = {n for _, names in V16_MACHINES.values() for n in names}
    exp_bounds = {}
    offset = 0
    for part in meta['parts']:
        count = part['count']
        ob_name = part['name'].removeprefix('EX__').removeprefix('IN__')
        if ob_name in all_machine_names:
            pts = raw[offset:offset + count].reshape(-1, 12)[:, [0, 2, 1]].astype(np.float64) * np.array([1.0, -1.0, 1.0])
            exp_bounds[ob_name] = (pts.min(axis=0), pts.max(axis=0))
        offset += count
    assert set(exp_bounds) == all_machine_names, (sorted(exp_bounds), sorted(all_machine_names))
    scale_factor = 1.0 if _scene_has(scene, 'r209_scale') else (1.0 / meta['r209_scale'])
    eye = [[1.0 if i == j else 0.0 for j in range(4)] for i in range(4)]

    machines = {}
    for ob in scene.objects:
        if ob.type != 'MESH' or ob.get('role') == 'interior':
            continue
        grp = str(ob.get('grp') or ob.name)
        if grp == 'hull' or ob.get('role') == 'hull':
            assert not ob.get('machine'), f'voidsworn_S10: hull mesh {ob.name} must not have machine=1'
            continue
        kind = ob.get('part_kind')
        if ob.get('machine'):
            assert kind in ('gun', 'engine', 'thruster', 'spinal'), (ob.name, kind)
            assert ob.name in exp_bounds, (ob.name, grp)
            mw = [[float(v) for v in r] for r in ob.matrix_world]
            assert all(abs(mw[i][j] - eye[i][j]) <= 1e-4 for i in range(4) for j in range(4)), (ob.name, mw)
            corners = np.array([tuple(ob.matrix_world @ Vector(p)) for p in ob.bound_box], dtype=np.float64)
            lo, hi = corners.min(axis=0), corners.max(axis=0)
            exp_lo, exp_hi = exp_bounds[ob.name]
            assert (np.allclose(lo, exp_lo * scale_factor, atol=1e-4)
                    and np.allclose(hi, exp_hi * scale_factor, atol=1e-4)), (ob.name, lo, hi, exp_lo * scale_factor, exp_hi * scale_factor)
            prev = machines.setdefault(grp, [kind, []])
            assert prev[0] == kind, (grp, prev[0], kind)
            prev[1].append(ob.name)
        else:
            assert ob.get('machine') == 0 and kind in V16_NON_MACHINE_KINDS, (ob.name, ob.get('machine'), kind)

    got = {g: [k, sorted(names)] for g, (k, names) in sorted(machines.items())}
    expected = {g: [k, list(names)] for g, (k, names) in sorted(V16_MACHINES.items())}
    assert got == expected, f'voidsworn_S10 machine groups mismatch: got {sorted(got)}, expected {sorted(expected)}'

    has_sockets = _scene_has(scene, 'r209_hp')
    socket_summary = None
    if has_sockets:
        for key in ('r209_hp', 'r209_guns', 'r209_points', 'r209_t_paths', 'r209_l_lines'):
            assert _scene_has(scene, key), f'voidsworn_S10: missing scene key {key}'
            _assert_contract_close(json.loads(scene[key]), meta[key], key)
        assert _scene_has(scene, 'r209_t_lines'), 'voidsworn_S10: missing scene key r209_t_lines'
        _assert_contract_close(list(scene['r209_t_lines']), meta['r209_t_lines'], 'r209_t_lines')
        socket_summary = _v16_socket_summary(scene)
    return got, socket_summary, has_sockets


def _v18_socket_summary(scene):
    """JSON-native summary of V18 sockets, seams, and machine groups for pre-merge base parity."""
    summary = _v16_socket_summary(scene)
    # Legacy procedural Hearth named thruster groups RCSP/RCSS/RCSAP/RCSAS; V18-HYBRID names them RCS0..RCS3.
    summary['machines'] = sorted('RCS' if m.startswith('RCS') else m for m in summary['machines'])
    return summary


def check_v18_machines_and_sockets(root, scene):
    """Validate frozen V18-HYBRID payload hashes, machine ownership, bounds, and socket/room records."""
    import numpy as np
    from mathutils import Vector

    sheets_dir = str(root / 'tools/blender/build_sheets')
    if sheets_dir not in sys.path:
        sys.path.insert(0, sheets_dir)
    from ships import voidsworn_V18

    rows = voidsworn_V18.payload()
    scale_factor = float(scene['r209_scale']) if _scene_has(scene, 'r209_scale') else 1.0
    exp_machines = {}
    exp_bounds = {}
    for row in rows:
        if row['role'] != 'interior' and row['kind'] in ('gun', 'engine', 'thruster', 'spinal'):
            exp_machines.setdefault(row['grp'], [row['kind'], []])[1].append(row['name'])
            pts = row['V'].astype(np.float64) * scale_factor
            exp_bounds[row['name']] = (pts.min(axis=0), pts.max(axis=0))

    machines = {}
    for ob in scene.objects:
        if ob.type != 'MESH' or ob.get('role') == 'interior':
            continue
        grp = str(ob.get('grp') or ob.name)
        if grp == 'hull' or ob.get('role') == 'hull':
            assert not ob.get('machine'), f'voidsworn_V18: hull mesh {ob.name} must not have machine=1'
            continue
        kind = ob.get('part_kind')
        if ob.get('machine'):
            assert kind in ('gun', 'engine', 'thruster', 'spinal'), (ob.name, kind)
            assert ob.name in exp_bounds, (ob.name, grp)
            corners = np.array([tuple(ob.matrix_world @ Vector(p)) for p in ob.bound_box], dtype=np.float64)
            lo, hi = corners.min(axis=0), corners.max(axis=0)
            exp_lo, exp_hi = exp_bounds[ob.name]
            assert (np.allclose(lo, exp_lo, atol=1e-4) and np.allclose(hi, exp_hi, atol=1e-4)), (
                ob.name, lo, hi, exp_lo, exp_hi)
            prev = machines.setdefault(grp, [kind, []])
            assert prev[0] == kind, (grp, prev[0], kind)
            prev[1].append(ob.name)
        else:
            assert ob.get('machine') == 0 and kind in V18_NON_MACHINE_KINDS, (ob.name, ob.get('machine'), kind)

    got = {g: [k, sorted(names)] for g, (k, names) in sorted(machines.items())}
    expected = {g: [k, sorted(names)] for g, (k, names) in sorted(exp_machines.items())}
    assert got == expected, f'voidsworn_V18 machine groups mismatch: got {sorted(got)}, expected {sorted(expected)}'
    assert {g: (k, len(names)) for g, (k, names) in got.items()} == V18_MACHINES, got

    has_sockets = _scene_has(scene, 'r209_hp')
    socket_summary = None
    if has_sockets:
        for key in ('r209_hp', 'r209_guns', 'r209_points', 'r209_t_paths', 'r209_l_lines', 'r209_t_lines', 'r209_room_boxes'):
            assert _scene_has(scene, key), f'voidsworn_V18: missing scene key {key}'
        assert len(json.loads(scene['r209_room_boxes'])) == len(voidsworn_V18.ROOMS)
        socket_summary = _v18_socket_summary(scene)
    return {g: [k, len(names)] for g, (k, names) in got.items()}, socket_summary, has_sockets


def check_i16_machines_and_sockets(root, scene):
    """Validate I16-HYBRID payload hashes, machine ownership/bounds, and contract socket parity."""
    import numpy as np
    from mathutils import Vector

    hybrid_dir = root / 'tools/blender/build_sheets/ships/i16_hybrid'
    for fname, want_sha in I16_HYBRID_SHARDS.items():
        fpath = hybrid_dir / fname
        assert hashlib.sha256(fpath.read_bytes()).hexdigest() == want_sha, fname

    scale_factor = float(scene['r209_scale']) if _scene_has(scene, 'r209_scale') else 1.0
    if _scene_has(scene, 'r209_scale'):
        assert abs(scale_factor * I16_HYBRID_UNITS - 1.0) < 1e-6, scale_factor
    exp_bounds = {}
    with np.load(hybrid_dir / 'fittings.npz', allow_pickle=False) as arc:
        for i, raw_name in enumerate(arc['names']):
            key = str(raw_name)
            ob_name = 'L1_iris_blades' if key == 'iris_L1' else f'ithar_GA1_{key}'
            pts = arc[f'v{i}'].astype(np.float64) * scale_factor
            exp_bounds[ob_name] = (pts.min(axis=0), pts.max(axis=0))

    all_machine_names = {n for _, names in I16_MACHINES.values() for n in names}
    assert all_machine_names <= set(exp_bounds), (sorted(all_machine_names - set(exp_bounds)))
    machines = {}
    for ob in scene.objects:
        if ob.type != 'MESH' or ob.get('role') == 'interior':
            continue
        grp = str(ob.get('grp') or ob.name)
        if grp == 'hull' or ob.get('role') == 'hull':
            assert not ob.get('machine'), f'ithar_GA1: hull mesh {ob.name} must not have machine=1'
            continue
        if ob.get('machine'):
            kind = ob.get('part_kind')
            assert kind in ('gun', 'engine'), (ob.name, kind)
            assert ob.name in all_machine_names, (ob.name, grp)
            corners = np.array([tuple(ob.matrix_world @ Vector(p)) for p in ob.bound_box], dtype=np.float64)
            lo, hi = corners.min(axis=0), corners.max(axis=0)
            exp_lo, exp_hi = exp_bounds[ob.name]
            assert (np.allclose(lo, exp_lo, atol=1e-4)
                    and np.allclose(hi, exp_hi, atol=1e-4)), (ob.name, lo, hi, exp_lo, exp_hi)
            prev = machines.setdefault(grp, [kind, []])
            assert prev[0] == kind, (grp, prev[0], kind)
            prev[1].append(ob.name)
        else:
            assert ob.name not in all_machine_names, f'ithar_GA1: machine {ob.name} missing machine=1'

    got = {g: [k, sorted(names)] for g, (k, names) in sorted(machines.items())}
    expected = {g: [k, list(names)] for g, (k, names) in sorted(I16_MACHINES.items())}
    assert got == expected, f'ithar_GA1 machine groups mismatch: got {got}, expected {expected}'
    pivot = scene.objects.get('O1_turret')
    assert pivot is not None and pivot.type == 'EMPTY', 'ithar_GA1: missing O1_turret pivot'
    o1_kids = sorted(o.name for o in scene.objects if o.parent is pivot)
    assert o1_kids == ['ithar_GA1_turret_o1', 'ithar_GA1_turret_o1_light'], o1_kids

    has_sockets = _scene_has(scene, 'r209_hp')
    socket_summary = None
    if has_sockets:
        for key in ('r209_hp', 'r209_guns', 'r209_points', 'r209_t_paths', 'r209_l_lines', 'r209_t_lines'):
            assert _scene_has(scene, key), f'ithar_GA1: missing scene key {key}'
        hp = json.loads(scene['r209_hp'])
        guns = json.loads(scene['r209_guns'])
        pts = json.loads(scene['r209_points'])
        assert len(hp['engines']) == 1 and hp['engines'][0]['name'] == 'E1', hp['engines']
        assert sorted((m['name'], m['socket'], m['slot']) for m in hp['muzzles']) == [
            ('L1_0', 'L1', 0), ('O1_0', 'O1', 1),
        ], hp['muzzles']
        assert sorted(b['name'] for b in hp['bays']) == ['hp_bay_0', 'hp_bay_1'], hp['bays']
        assert sorted(g[0] for g in guns) == ['L1', 'O1'], guns
        assert len(pts) == 12 and len(list(scene['r209_t_lines'])) == 3 and not json.loads(scene['r209_l_lines'])
        socket_summary = _v16_socket_summary(scene)
    return got, socket_summary, has_sockets


def _i16_open_bays(inside):
    """Count connected 4-quadrant structural arch bays in I16-HYBRID's authored in_frames mesh."""
    import numpy as np

    frames = next((o for o in inside if o.name == 'in_frames'), None)
    assert frames is not None, 'ithar_GA1: missing in_frames'
    me = frames.data
    n = len(me.vertices)
    par = list(range(n))

    def find(a):
        while par[a] != a:
            par[a] = par[par[a]]
            a = par[a]
        return a

    for p in me.polygons:
        r0 = find(p.vertices[0])
        for v in p.vertices[1:]:
            rv = find(v)
            if rv != r0:
                par[rv] = r0
    islands = {}
    for p in me.polygons:
        islands.setdefault(find(p.vertices[0]), set()).update(p.vertices)
    coords = np.array([tuple(frames.matrix_world @ v.co) for v in me.vertices], dtype=np.float64)
    open_bays = 0
    for v_idxs in islands.values():
        pts = coords[sorted(v_idxs)]
        size = np.ptp(pts, axis=0)
        if min(size) <= 0:
            continue
        mid = (pts.max(0) + pts.min(0)) / 2
        yz = (pts[:, 1:] - mid[1:]) / size[1:]
        if all(np.any(np.all(yz * (y, z) > 0.20, axis=1)) for y in (-1, 1) for z in (-1, 1)):
            open_bays += 1
    assert open_bays >= 80, f'ithar_GA1: expected >= 80 structural frame bays, got {open_bays}'
    return open_bays


def check_i11_machines_and_sockets(root, scene):
    """Validate frozen I11-HYBRID authored machine ownership, bounds, and contract socket parity."""
    import numpy as np
    from mathutils import Vector

    hybrid_dir = root / 'tools/blender/build_sheets/ships/i11_hybrid'
    contract_path = hybrid_dir / 'i11_contract.json'
    meta = json.loads(contract_path.read_text(encoding='utf-8'))
    canon_sha = hashlib.sha256(json.dumps(meta, sort_keys=True).encode('utf-8')).hexdigest()
    assert canon_sha == I11_CONTRACT_CANON_SHA256, (canon_sha, I11_CONTRACT_CANON_SHA256)

    all_machine_names = {n for _, names in I11_MACHINES.values() for n in names}
    exp_bounds = {}
    for stem, digest in meta['packet_sha256'].items():
        shard_path = hybrid_dir / f'{stem}.npz'
        assert hashlib.sha256(shard_path.read_bytes()).hexdigest() == digest, shard_path.name
        with np.load(shard_path, allow_pickle=False) as arc:
            for idx, raw_name in enumerate(arc['names']):
                ob_name = 'ithar_GL1_' + str(raw_name)
                if ob_name in all_machine_names:
                    pts = arc[f'v{idx}'].astype(np.float64)
                    exp_bounds[ob_name] = (pts.min(axis=0), pts.max(axis=0))
    assert set(exp_bounds) == all_machine_names, (sorted(exp_bounds), sorted(all_machine_names))
    scale_factor = float(scene['r209_scale']) if _scene_has(scene, 'r209_scale') else 1.0
    eye = [[1.0 if i == j else 0.0 for j in range(4)] for i in range(4)]

    machines = {}
    for ob in scene.objects:
        if ob.type != 'MESH' or ob.get('role') == 'interior':
            continue
        grp = str(ob.get('grp') or ob.name)
        if grp == 'hull' or ob.get('role') == 'hull':
            assert not ob.get('machine'), f'ithar_GL1: hull mesh {ob.name} must not have machine=1'
            continue
        kind = ob.get('part_kind')
        assert ob.get('machine') and kind in ('gun', 'engine'), (ob.name, ob.get('machine'), kind)
        assert ob.name in exp_bounds, (ob.name, grp)
        mw = [[float(v) for v in r] for r in ob.matrix_world]
        assert all(abs(mw[i][j] - eye[i][j]) <= 1e-4 for i in range(4) for j in range(4)), (ob.name, mw)
        corners = np.array([tuple(ob.matrix_world @ Vector(p)) for p in ob.bound_box], dtype=np.float64)
        lo, hi = corners.min(axis=0), corners.max(axis=0)
        exp_lo, exp_hi = exp_bounds[ob.name]
        assert (np.allclose(lo, exp_lo * scale_factor, atol=1e-4)
                and np.allclose(hi, exp_hi * scale_factor, atol=1e-4)), (
            ob.name, lo, hi, exp_lo * scale_factor, exp_hi * scale_factor)
        prev = machines.setdefault(grp, [kind, []])
        assert prev[0] == kind, (grp, prev[0], kind)
        prev[1].append(ob.name)

    got = {g: [k, sorted(names)] for g, (k, names) in sorted(machines.items())}
    expected = {g: [k, list(names)] for g, (k, names) in sorted(I11_MACHINES.items())}
    assert got == expected, f'ithar_GL1 machine groups mismatch: got {sorted(got)}, expected {sorted(expected)}'

    has_sockets = _scene_has(scene, 'r209_hp')
    socket_summary = None
    if has_sockets:
        sc_meta = meta['scene']
        for key in ('r209_hp', 'r209_guns', 'r209_points', 'r209_t_paths', 'r209_l_lines'):
            assert _scene_has(scene, key), f'ithar_GL1: missing scene key {key}'
            _assert_contract_close(json.loads(scene[key]), json.loads(sc_meta[key]), key, tol=1e-5)
        assert _scene_has(scene, 'r209_t_lines'), 'ithar_GL1: missing scene key r209_t_lines'
        _assert_contract_close(list(scene['r209_t_lines']), sc_meta['r209_t_lines'], 'r209_t_lines', tol=1e-5)
        socket_summary = _v16_socket_summary(scene)
    return got, socket_summary, has_sockets


def _d22_socket_payload(scene):
    """Full socket, seam, and machine-group payload for D22-HYBRID base parity."""
    return dict(
        r209_hp=json.loads(scene['r209_hp']),
        r209_guns=json.loads(scene['r209_guns']),
        r209_points=json.loads(scene['r209_points']),
        r209_t_paths=json.loads(scene['r209_t_paths']),
        r209_l_lines=json.loads(scene['r209_l_lines']),
        stations=list(scene['r209_t_lines']),
        machines=sorted({str(ob.get('grp') or ob.name) for ob in scene.objects
                         if ob.type == 'MESH' and ob.get('machine')}),
    )


def check_d22_interior_and_machines(root, scene, inside, ribs):
    """Validate frozen D22-HYBRID interior packet, UV/role metadata, seams, and machine ownership."""
    import numpy as np
    sys.path.insert(0, str(root / 'tools/blender/kits/shared'))
    from interior_trim import role_of

    hybrid_dir = root / 'tools/blender/build_sheets/ships/d22_hybrid'
    manifest_bytes = (hybrid_dir / 'D22_23.json').read_bytes()
    assert hashlib.sha256(manifest_bytes).hexdigest() == D22_JSON_SHA256, 'D22_23.json SHA-256 mismatch'
    meta = json.loads(manifest_bytes.decode('ascii'))
    expected_in = {row['name']: row for row in meta['objects']['interior']}
    assert len(inside) == D22_INTERIOR_COUNT and {ob.name for ob in inside} == set(expected_in), (
        f'deathless_E11 interior set mismatch: got {len(inside)}, expected {D22_INTERIOR_COUNT}'
    )

    violet_buses = []
    frame_objs = []
    for ob in inside:
        row = expected_in[ob.name]
        mesh = ob.data
        assert mesh.uv_layers.get('UVMap') is not None and len(mesh.polygons) > 0, ob.name
        uv = mesh.uv_layers['UVMap'].data
        uvs = np.array([tuple(uv[i].uv) for poly in mesh.polygons for i in poly.loop_indices], dtype=np.float64)
        assert np.isfinite(uvs).all() and (uvs.max(axis=0) - uvs.min(axis=0)).max() > 0, ob.name
        mat = mesh.materials[0]
        assert mat.name == row['zone'], (ob.name, mat.name, row['zone'])
        assert mat.get('interior_zone') == row['zone'], (ob.name, mat.get('interior_zone'))
        assert mat.get('interior_role') == row['room'] == role_of(row['zone']), (ob.name, mat.get('interior_role'))
        if ob.name.endswith('_violet_bus'):
            violet_buses.append(ob.name)
        if row['zone'] == 'frame':
            frame_objs.append(ob.name)
    assert len(violet_buses) == D22_VIOLET_BUS_OBJS, (len(violet_buses), violet_buses)
    assert len(frame_objs) >= 14, (len(frame_objs), frame_objs)

    machines = {}
    for ob in scene.objects:
        if ob.type != 'MESH' or ob.get('role') == 'interior':
            continue
        grp = str(ob.get('grp') or ob.name)
        if grp == 'hull' or ob.get('role') == 'hull':
            assert not ob.get('machine'), f'deathless_E11: hull mesh {ob.name} must not have machine=1'
            continue
        kind = ob.get('part_kind')
        if ob.get('machine'):
            assert kind in ('gun', 'engine', 'thruster', 'spinal'), (ob.name, kind)
            prev = machines.setdefault(grp, [kind, []])
            assert prev[0] == kind, (grp, prev[0], kind)
            prev[1].append(ob.name)
        else:
            assert ob.get('machine') == 0 and kind in D22_NON_MACHINE_KINDS, (ob.name, ob.get('machine'), kind)

    got = {g: [k, sorted(names)] for g, (k, names) in sorted(machines.items())}
    expected = {g: [k, list(names)] for g, (k, names) in sorted(D22_MACHINES.items())}
    assert got == expected, f'deathless_E11 machine groups mismatch: got {sorted(got)}, expected {sorted(expected)}'

    seam_count, missed, mach_count, split = check_seams(scene, ribs)
    assert seam_count == 4 and mach_count == len(D22_MACHINES), (seam_count, mach_count)
    missed_transverse = [i for i in missed if i < D22_TRANSVERSE_SEAMS]
    assert not missed_transverse, f'deathless_E11: transverse seams missed by structural ribs: {missed_transverse}'
    assert not split, f'deathless_E11: split machines across seams: {split}'
    socket_payload = _d22_socket_payload(scene) if _scene_has(scene, 'r209_hp') else None
    return dict(
        open_bays=len(violet_buses),
        missed=missed_transverse,
        missed_longitudinal=[i for i in missed if i >= D22_TRANSVERSE_SEAMS],
        seams=seam_count,
        machines=mach_count,
        machines_split=len(split),
        d22_machines=got,
        d22_socket_payload=socket_payload,
    )


def _v1br_socket_summary(scene):
    """JSON-native summary of V1b_r_23 sockets, seams, and machine groups for pre-merge base parity."""
    summary = _v16_socket_summary(scene)
    # Legacy procedural Daybreak named thruster groups Q1p/Q1s/Q2p/Q2s; V1b_r_23 hybrid names them Q0..Q3.
    summary['machines'] = sorted('Q' if m.startswith('Q') else m for m in summary['machines'])
    return summary


def check_v1br_machines_and_sockets(root, scene):
    """Validate frozen V1b_r_23 payload hashes, machine ownership, bounds, and socket/seam records."""
    import numpy as np
    from mathutils import Vector

    sheets_dir = str(root / 'tools/blender/build_sheets')
    if sheets_dir not in sys.path:
        sys.path.insert(0, sheets_dir)
    from ships import voidsworn_S8

    rows = voidsworn_S8.payload()
    scale_factor = float(scene['r209_scale']) if _scene_has(scene, 'r209_scale') else 1.0
    exp_machines = {}
    exp_bounds = {}
    for row in rows:
        if row['role'] != 'interior' and row['kind'] in ('gun', 'engine', 'thruster', 'spinal'):
            ob_name = row['name'].replace('_bezel_', '_recess_frame_')
            exp_machines.setdefault(row['grp'], [row['kind'], []])[1].append(ob_name)
            pts = row['V'].astype(np.float64) * scale_factor
            exp_bounds[ob_name] = (pts.min(axis=0), pts.max(axis=0))

    machines = {}
    for ob in scene.objects:
        if ob.type != 'MESH' or ob.get('role') == 'interior':
            continue
        grp = str(ob.get('grp') or ob.name)
        if grp == 'hull' or ob.get('role') == 'hull':
            assert not ob.get('machine'), f'voidsworn_S8: hull mesh {ob.name} must not have machine=1'
            continue
        kind = ob.get('part_kind')
        if ob.get('machine'):
            assert kind in ('gun', 'engine', 'thruster', 'spinal'), (ob.name, kind)
            assert ob.name in exp_bounds, (ob.name, grp)
            corners = np.array([tuple(ob.matrix_world @ Vector(p)) for p in ob.bound_box], dtype=np.float64)
            lo, hi = corners.min(axis=0), corners.max(axis=0)
            exp_lo, exp_hi = exp_bounds[ob.name]
            assert (np.allclose(lo, exp_lo, atol=1e-4) and np.allclose(hi, exp_hi, atol=1e-4)), (
                ob.name, lo, hi, exp_lo, exp_hi)
            prev = machines.setdefault(grp, [kind, []])
            assert prev[0] == kind, (grp, prev[0], kind)
            prev[1].append(ob.name)
        else:
            assert ob.get('machine') == 0 and kind in V1BR_NON_MACHINE_KINDS, (ob.name, ob.get('machine'), kind)

    got = {g: [k, sorted(names)] for g, (k, names) in sorted(machines.items())}
    expected = {g: [k, sorted(names)] for g, (k, names) in sorted(exp_machines.items())}
    assert got == expected, f'voidsworn_S8 machine groups mismatch: got {sorted(got)}, expected {sorted(expected)}'
    assert {g: (k, len(names)) for g, (k, names) in got.items()} == V1BR_MACHINES, got

    has_sockets = _scene_has(scene, 'r209_hp')
    socket_summary = None
    if has_sockets:
        for key in ('r209_hp', 'r209_guns', 'r209_points', 'r209_t_paths', 'r209_l_lines', 'r209_t_lines'):
            assert _scene_has(scene, key), f'voidsworn_S8: missing scene key {key}'
        socket_summary = _v1br_socket_summary(scene)
    return {g: [k, len(names)] for g, (k, names) in got.items()}, socket_summary, has_sockets


def check_i14_machines_and_sockets(root, scene):
    """Validate I14-HYBRID payload hashes, machine ownership/bounds, and contract socket parity."""
    import numpy as np
    from mathutils import Vector

    hybrid_dir = root / 'tools/blender/build_sheets/ships/i14_hybrid'
    for fname, want_sha in I14_HYBRID_SHARDS.items():
        fpath = hybrid_dir / fname
        assert hashlib.sha256(fpath.read_bytes()).hexdigest() == want_sha, fname

    scale_factor = float(scene['r209_scale']) if _scene_has(scene, 'r209_scale') else 1.0
    if _scene_has(scene, 'r209_scale'):
        assert abs(scale_factor * I14_HYBRID_UNITS - 1.0) < 1e-6, scale_factor
    all_machine_names = {n for _, names in I14_MACHINES.values() for n in names}
    exp_bounds = {}
    with np.load(hybrid_dir / 'fittings.npz', allow_pickle=False) as arc:
        for i, raw_name in enumerate(arc['names']):
            ob_name = 'ithar_GS1_' + str(raw_name)
            if ob_name in all_machine_names:
                pts = arc[f'v{i}'].astype(np.float64) * scale_factor
                exp_bounds[ob_name] = (pts.min(axis=0), pts.max(axis=0))
    assert set(exp_bounds) == all_machine_names, (sorted(exp_bounds), sorted(all_machine_names))

    machines = {}
    for ob in scene.objects:
        if ob.type != 'MESH' or ob.get('role') == 'interior':
            continue
        grp = str(ob.get('grp') or ob.name)
        if grp == 'hull' or ob.get('role') == 'hull':
            assert not ob.get('machine'), f'ithar_GS1: hull mesh {ob.name} must not have machine=1'
            continue
        if ob.get('machine'):
            kind = ob.get('part_kind')
            assert kind in ('gun', 'engine'), (ob.name, kind)
            assert ob.name in exp_bounds, (ob.name, grp)
            if grp == 'S1':
                assert ob.get('gun_fixed') == 1, ob.name
            corners = np.array([tuple(ob.matrix_world @ Vector(p)) for p in ob.bound_box], dtype=np.float64)
            lo, hi = corners.min(axis=0), corners.max(axis=0)
            exp_lo, exp_hi = exp_bounds[ob.name]
            assert (np.allclose(lo, exp_lo, atol=1e-4)
                    and np.allclose(hi, exp_hi, atol=1e-4)), (ob.name, lo, hi, exp_lo, exp_hi)
            prev = machines.setdefault(grp, [kind, []])
            assert prev[0] == kind, (grp, prev[0], kind)
            prev[1].append(ob.name)
        else:
            assert ob.name not in all_machine_names, f'ithar_GS1: machine {ob.name} missing machine=1'

    got = {g: [k, sorted(names)] for g, (k, names) in sorted(machines.items())}
    expected = {g: [k, list(names)] for g, (k, names) in sorted(I14_MACHINES.items())}
    assert got == expected, f'ithar_GS1 machine groups mismatch: got {got}, expected {expected}'

    has_sockets = _scene_has(scene, 'r209_hp')
    socket_summary = None
    if has_sockets:
        for key in ('r209_hp', 'r209_guns', 'r209_points', 'r209_t_paths', 'r209_l_lines', 'r209_t_lines'):
            assert _scene_has(scene, key), f'ithar_GS1: missing scene key {key}'
        hp = json.loads(scene['r209_hp'])
        guns = json.loads(scene['r209_guns'])
        pts = json.loads(scene['r209_points'])
        assert len(hp['engines']) == 1 and hp['engines'][0]['name'] == 'E1', hp['engines']
        assert sorted((m['name'], m['socket'], m['slot']) for m in hp['muzzles']) == [
            ('S1_0', 'S1', 0), ('S1_1', 'S1', 0), ('S1_2', 'S1', 0),
        ], hp['muzzles']
        assert not hp.get('bays'), hp.get('bays')
        assert sorted(g[0] for g in guns) == ['S1'], guns
        assert len(pts) == 8 and len(list(scene['r209_t_lines'])) == 1 and not json.loads(scene['r209_l_lines'])
        socket_summary = _v16_socket_summary(scene)
    return got, socket_summary, has_sockets


def _i14_open_bays(inside, x_axis):
    """Count connected 4-quadrant structural frame rings with clear central throats in in_Frame."""
    import numpy as np
    from mathutils import Vector
    from mathutils.bvhtree import BVHTree

    frames = next((o for o in inside if o.name == 'in_Frame'), None)
    assert frames is not None, 'ithar_GS1: missing in_Frame'
    me = frames.data
    par = list(range(len(me.vertices)))

    def find(a):
        while par[a] != a:
            par[a] = par[par[a]]
            a = par[a]
        return a

    for p in me.polygons:
        r0 = find(p.vertices[0])
        for v in p.vertices[1:]:
            rv = find(v)
            if rv != r0:
                par[rv] = r0
    islands = {}
    for p in me.polygons:
        islands.setdefault(find(p.vertices[0]), []).append(tuple(p.vertices))
    world_pts = [frames.matrix_world @ v.co for v in me.vertices]
    coords = np.array([tuple(p) for p in world_pts], dtype=np.float64)
    open_bays = 0
    for faces in islands.values():
        v_idxs = sorted({vi for f in faces for vi in f})
        pts = coords[v_idxs]
        size = np.ptp(pts, axis=0)
        if min(size) <= 0:
            continue
        mid = (pts.max(0) + pts.min(0)) / 2
        yz = (pts[:, 1:] - mid[1:]) / size[1:]
        if not all(np.any(np.all(yz * (y, z) > 0.20, axis=1)) for y in (-1, 1) for z in (-1, 1)):
            continue
        tree = BVHTree.FromPolygons(world_pts, faces)
        if any(tree.ray_cast(Vector(mid + size * (-1, y, z)), x_axis)[0] is not None
               for y in (-0.08, 0, 0.08) for z in (-0.08, 0, 0.08)):
            continue
        open_bays += 1
    assert open_bays == 4, f'ithar_GS1: expected 4 open structural frame rings, got {open_bays}'
    return open_bays


def check_c16_machines_and_sockets(root, scene):
    """Validate frozen C16-HYBRID contract digest, machine ownership, bounds, and socket parity."""
    import importlib.util
    import numpy as np
    from mathutils import Vector

    hybrid_dir = root / 'tools/blender/build_sheets/ships/c16_hybrid'
    meta = json.loads((hybrid_dir / 'c16_contract.json').read_text(encoding='utf-8'))
    canon_sha = hashlib.sha256(json.dumps(meta, sort_keys=True).encode('utf-8')).hexdigest()
    assert canon_sha == C16_CONTRACT_CANON_SHA256, (canon_sha, C16_CONTRACT_CANON_SHA256)

    sp = importlib.util.spec_from_file_location('c16_hybrid_install_3156', hybrid_dir / 'install.py')
    inst = importlib.util.module_from_spec(sp)
    sp.loader.exec_module(inst)
    scale_factor = float(scene['r209_scale']) if _scene_has(scene, 'r209_scale') else 1.0
    exp_machines = {}
    exp_bounds = {}
    for (group, role, kind, zone), V, _F, _N, _U in inst.streams(('hull.npz', 'fittings.npz', 'interior.npz')):
        if role in ('interior', 'hull') or kind not in C16_MACHINE_KINDS:
            continue
        ob_name = f'A20_{group}_{role}_{kind}_{zone}'
        exp_machines.setdefault(group, [kind, []])[1].append(ob_name)
        pts = V.astype(np.float64) * scale_factor
        exp_bounds[ob_name] = (pts.min(axis=0), pts.max(axis=0))

    machines = {}
    for ob in scene.objects:
        if ob.type != 'MESH' or ob.get('role') == 'interior':
            continue
        grp = str(ob.get('grp') or ob.name)
        if grp == 'hull' or ob.get('role') == 'hull':
            assert not ob.get('machine'), f'corsair_A20: hull mesh {ob.name} must not have machine=1'
            continue
        kind = ob.get('part_kind')
        if ob.get('machine'):
            assert kind in C16_MACHINE_KINDS, (ob.name, kind)
            assert ob.name in exp_bounds, (ob.name, grp)
            corners = np.array([tuple(ob.matrix_world @ Vector(p)) for p in ob.bound_box], dtype=np.float64)
            lo, hi = corners.min(axis=0), corners.max(axis=0)
            exp_lo, exp_hi = exp_bounds[ob.name]
            assert (np.allclose(lo, exp_lo, atol=1e-4) and np.allclose(hi, exp_hi, atol=1e-4)), (
                ob.name, lo, hi, exp_lo, exp_hi)
            prev = machines.setdefault(grp, [kind, []])
            assert prev[0] == kind, (grp, prev[0], kind)
            prev[1].append(ob.name)
        else:
            assert ob.get('machine') == 0 and kind in C16_NON_MACHINE_KINDS, (ob.name, ob.get('machine'), kind)

    got = {g: [k, sorted(names)] for g, (k, names) in sorted(machines.items())}
    expected = {g: [k, sorted(names)] for g, (k, names) in sorted(exp_machines.items())}
    assert got == expected, f'corsair_A20 machine groups mismatch: got {sorted(got)}, expected {sorted(expected)}'
    assert {g: (k, len(names)) for g, (k, names) in got.items()} == C16_MACHINES, got

    has_sockets = _scene_has(scene, 'r209_hp')
    socket_summary = None
    if has_sockets:
        extras = meta['scene_extras']
        for key in ('r209_hp', 'r209_guns', 'r209_t_paths', 'r209_l_lines'):
            assert _scene_has(scene, key), f'corsair_A20: missing scene key {key}'
            exp_val = json.loads(extras[key]) if isinstance(extras[key], str) else extras[key]
            _assert_contract_close(json.loads(scene[key]), exp_val, key)
        assert _scene_has(scene, 'r209_t_lines'), 'corsair_A20: missing scene key r209_t_lines'
        _assert_contract_close(list(scene['r209_t_lines']), extras['r209_t_lines'], 'r209_t_lines')
        assert _scene_has(scene, 'r209_points'), 'corsair_A20: missing scene key r209_points'
        units = meta['sheet_units_per_ship_length']
        nodes = {n['name']: [r[3] / units for r in n['matrix'][:3]] for n in meta['nodes']}
        exp_pts = json.loads(extras['r209_points'])
        got_pts = json.loads(scene['r209_points'])
        assert len(got_pts) == len(exp_pts), (len(got_pts), len(exp_pts))
        for p_got, p_exp in zip(got_pts, exp_pts):
            exp_row = dict(p_exp)
            if p_exp['name'] in nodes:
                exp_row['pos'] = nodes[p_exp['name']]
            _assert_contract_close(p_got, exp_row, 'r209_points.' + p_exp['name'])
        socket_summary = _v16_socket_summary(scene)
    return {g: [k, len(names)] for g, (k, names) in got.items()}, socket_summary, has_sockets


def check(root, scene, ship, banks=0):
    import bmesh
    import numpy as np
    from mathutils import Vector
    from mathutils.bvhtree import BVHTree

    inside = [o for o in scene.objects if o.get('role') == 'interior']
    assert inside and all(o.get('interior_kit') == 3 for o in inside)
    ratio = inside[0]['wreck_skin_ratio']
    assert ratio > 0 and all(o['wreck_skin_ratio'] == ratio for o in inside)
    verts, faces = [], []
    for ob in scene.objects:
        if ob.type != 'MESH' or ob.get('role') == 'interior':
            continue
        offset = len(verts)
        verts.extend(ob.matrix_world @ v.co for v in ob.data.vertices)
        faces.extend(tuple(offset+i for i in f.vertices) for f in ob.data.polygons)
    tree = BVHTree.FromPolygons(verts, faces)
    axes = [Vector(v) for v in ((1, 0, 0), (-1, 0, 0), (0, 1, 0), (0, -1, 0), (0, 0, 1), (0, 0, -1))]
    watch_embrasure = V16_WATCH_EMBRASURE if ship['ship'] == 'voidsworn_S10' else {}
    embrasure_counts = {}
    outside = degenerate = triangles = 0
    volume = 0.0
    zones, bays, ribs = {}, {}, []
    for ob in inside:
        mesh = ob.data
        bm = bmesh.new()
        bm.from_mesh(mesh)
        vol = bm.calc_volume(signed=True)
        bm.free()
        assert vol > 0, (ob.name, 'non-positive signed volume', vol)
        volume += vol
        points = [ob.matrix_world @ v.co for v in mesh.vertices]
        is_embrasure = (not banks) and (ob.name in watch_embrasure)
        if not banks:
            if is_embrasure:
                hidden_other = [all(tree.ray_cast(p, axis)[0] is not None for axis in axes[1:]) for p in points]
                hidden_fwd = [tree.ray_cast(p, axes[0])[0] is not None for p in points]
            else:
                hidden = [all(tree.ray_cast(p, axis)[0] is not None for axis in axes) for p in points]
        before = outside, degenerate
        fwd_open = 0
        for face in mesh.loop_triangles:
            triangles += 1
            a, b, c = face.vertices
            degenerate += int(face.area <= 0.0)
            centre = (points[a] + points[b] + points[c]) / 3
            if not banks:
                if is_embrasure:
                    other_ok = (hidden_other[a] and hidden_other[b] and hidden_other[c]
                                and all(tree.ray_cast(centre, axis)[0] is not None for axis in axes[1:]))
                    fwd_ok = (hidden_fwd[a] and hidden_fwd[b] and hidden_fwd[c]
                              and tree.ray_cast(centre, axes[0])[0] is not None)
                    if not other_ok:
                        outside += 1
                    elif not fwd_ok:
                        fwd_open += 1
                else:
                    outside += int(not (hidden[a] and hidden[b] and hidden[c] and
                                       all(tree.ray_cast(centre, axis)[0] is not None for axis in axes)))
        if is_embrasure:
            embrasure_counts[ob.name] = fwd_open
        if before != (outside, degenerate):
            print('MESH', ob.name, 'outside', outside-before[0], 'degenerate', degenerate-before[1], flush=True)
        for mat in mesh.materials:
            shader = mat.node_tree.nodes['Principled BSDF'].inputs
            zones[mat.name] = tuple(round(c, 4) for c in shader['Base Color'].default_value[:3])
            if ship['faction'] in ('ithar', 'chorus'):
                assert shader['Metallic'].default_value == 0.0, mat.name
        if ob.get('bay_member') == 'frame':
            bays[ob['dress_of']] = (np.array(points), BVHTree.FromPolygons(
                points, [tuple(p.vertices) for p in mesh.polygons]))
        if ob.get('bay_member') in ('frame', 'truss') or mesh.materials[0].name in ('frame', 'gw_in_frame', 'cd5_frame'):
            ribs.extend((points[e.vertices[0]], points[e.vertices[1]]) for e in mesh.edges)
    if not banks and watch_embrasure:
        assert embrasure_counts == watch_embrasure, (
            f'voidsworn_S10 watch embrasure +X-only face counts mismatch: '
            f'got {embrasure_counts}, expected {watch_embrasure}')
    v16_check = check_v16_machines_and_sockets(root, scene) if ship['ship'] == 'voidsworn_S10' else None
    v18_check = check_v18_machines_and_sockets(root, scene) if ship['ship'] == 'voidsworn_V18' else None
    i16_check = check_i16_machines_and_sockets(root, scene) if ship['ship'] == 'ithar_GA1' else None
    i11_check = check_i11_machines_and_sockets(root, scene) if ship['ship'] == 'ithar_GL1' else None
    v1br_check = check_v1br_machines_and_sockets(root, scene) if ship['ship'] == 'voidsworn_S8' else None
    i14_check = check_i14_machines_and_sockets(root, scene) if ship['ship'] == 'ithar_GS1' else None
    c16_check = check_c16_machines_and_sockets(root, scene) if ship['ship'] == 'corsair_A20' else None
    if ship['ship'] == 'deathless_E11':
        assert triangles == D22_INTERIOR_TRIS, f'deathless_E11: expected {D22_INTERIOR_TRIS} interior tris, got {triangles}'
        d22_info = check_d22_interior_and_machines(root, scene, inside, ribs)
        result = dict(triangles=triangles, outside_hull=outside, degenerate=degenerate, volume=volume,
                      ratio=ratio, palette=zones, **d22_info)
        return result
    faction = ship['faction']
    if faction in LAMPS:
        print('Recessed lenses', check_lenses(inside, faction, ship['ship']), flush=True)
    if faction in ('chorus', 'voidsworn'):
        if faction == 'voidsworn':
            if ship['ship'] == 'voidsworn_V18':
                bays = {ob.name[:-len('_frame')] for ob in inside
                        if ob.name.startswith('in_v2_') and ob.name.endswith('_frame')}
                assert len(inside) == 54 and triangles == 36732 and {
                    'in_v2_forward_store', 'in_v2_flight_control', 'in_v2_central_tram',
                    'in_v2_fuel_runs', 'in_v2_drive_reactor', 'in_v2_three_drives',
                } <= bays, (len(inside), triangles, sorted(bays))
            else:
                bays = {ob['dress_of'] for ob in inside if ob.get('bay_member') == 'portal'}
                assert bays
            if ship['ship'] == 'voidsworn_S8':
                assert len(inside) == 57 and triangles == 40856, (len(inside), triangles)
            if ship['ship'] == 'voidsworn_V17':
                assert {'in_fire_control_port', 'in_fire_control_stbd'} <= bays
                assert 'in_deck_fire_control' not in scene.objects
        result = dict(triangles=triangles, outside_hull=outside, degenerate=degenerate, volume=volume,
                      ratio=ratio, open_bays=banks or len(bays), missed=[], palette=zones)
        if watch_embrasure:
            result['watch_embrasure'] = embrasure_counts
        if v16_check is not None:
            v16_machines, v16_socket_summary, v16_sockets_ok = v16_check
            result['v16_machines'] = v16_machines
            result['v16_sockets_ok'] = v16_sockets_ok
            if v16_socket_summary is not None:
                result['v16_socket_summary'] = v16_socket_summary
        if v18_check is not None:
            v18_machines, v18_socket_summary, v18_sockets_ok = v18_check
            result['v18_machines'] = v18_machines
            result['v18_sockets_ok'] = v18_sockets_ok
            if v18_socket_summary is not None:
                result['v18_socket_summary'] = v18_socket_summary
        if v1br_check is not None:
            v1br_machines, v1br_socket_summary, v1br_sockets_ok = v1br_check
            result['v1br_machines'] = v1br_machines
            result['v1br_sockets_ok'] = v1br_sockets_ok
            if v1br_socket_summary is not None:
                result['v1br_socket_summary'] = v1br_socket_summary
        return result
    if ship['ship'] == 'ithar_GA1':
        assert ribs, 'ithar_GA1: missing structural gw_in_frame ribs'
        open_bays = _i16_open_bays(inside)
        seam_count, missed, machines, split = check_seams(scene, ribs)
        assert I16_INTERIOR_ZONES <= set(zones), zones
        assert np.allclose(zones['gw_in_frame'], (0.16, 0.24, 0.28), atol=0.00005), zones
        assert not split, split
        result = dict(triangles=triangles, outside_hull=outside, degenerate=degenerate, volume=volume,
                      ratio=ratio, open_bays=open_bays, missed=missed, seams=seam_count,
                      palette=zones, machines=machines, machines_split=len(split))
        i16_machines, i16_socket_summary, i16_sockets_ok = i16_check
        result['i16_machines'] = i16_machines
        result['i16_sockets_ok'] = i16_sockets_ok
        if i16_socket_summary is not None:
            result['i16_socket_summary'] = i16_socket_summary
        return result
    if ship['ship'] == 'ithar_GS1':
        assert ribs, 'ithar_GS1: missing structural gw_in_frame ribs'
        open_bays = _i14_open_bays(inside, axes[0])
        seam_count, _, machines, split = check_seams(scene, ribs)
        assert seam_count == 1 and machines == 2 and not split, (seam_count, machines, split)
        # I14-HYBRID pre-splits its galleries at B1; verify both compartments hold frames, decks, and rooms.
        b1_x = float(scene['r209_t_lines'][0])
        by_name = {o.name: o for o in inside}
        for name in ('in_Frame', 'in_Deck', 'in_Guide', 'in_Coupler', 'in_Partition'):
            xs = [(by_name[name].matrix_world @ v.co).x for v in by_name[name].data.vertices]
            assert min(xs) < b1_x - 1e-3 and max(xs) > b1_x + 1e-3, (name, min(xs), max(xs), b1_x)
        for name in I14_AFT_ROOMS:
            assert max((by_name[name].matrix_world @ v.co).x for v in by_name[name].data.vertices) < b1_x, name
        for name in I14_FWD_ROOMS:
            assert min((by_name[name].matrix_world @ v.co).x for v in by_name[name].data.vertices) > b1_x, name
        assert I14_INTERIOR_ZONES <= set(zones), zones
        assert np.allclose(zones['gw_in_frame'], (0.16, 0.24, 0.28), atol=0.00005), zones
        result = dict(triangles=triangles, outside_hull=outside, degenerate=degenerate, volume=volume,
                      ratio=ratio, open_bays=open_bays, missed=[], seams=seam_count,
                      palette=zones, machines=machines, machines_split=len(split))
        i14_machines, i14_socket_summary, i14_sockets_ok = i14_check
        result['i14_machines'] = i14_machines
        result['i14_sockets_ok'] = i14_sockets_ok
        if i14_socket_summary is not None:
            result['i14_socket_summary'] = i14_socket_summary
        return result
    assert bays and ribs
    # A frame has to occupy both sides of the opening and leave a clear
    # central throat. The upper and lower courses must be distinct.
    open_bays = 0
    for pts, frame in bays.values():
        size = np.ptp(pts, axis=0)
        mid = (pts.max(0) + pts.min(0)) / 2
        if min(size) <= 0:
            continue
        # A slab can have all its vertices on the perimeter. Cast through
        # the opening itself and require upper and lower members on both sides.
        yz = (pts[:, 1:] - mid[1:]) / size[1:]
        if not all(np.any(np.all(yz * (y, z) > 0.20, axis=1)) for y in (-1, 1) for z in (-1, 1)):
            continue
        if any(frame.ray_cast(Vector(mid + size * (-1, y, z)), axes[0])[0] is not None
               for y in (-0.08, 0, 0.08) for z in (-0.08, 0, 0.08)):
            continue
        open_bays += 1
    seam_count, missed, machines, split = check_seams(scene, ribs)
    expected = dict(LAMPS, ithar='gw_in_violet')
    assert expected[ship['faction']] in zones, zones
    looks = json.loads((root / 'godot/fx/faction_looks.json').read_bytes())
    palette = {}
    for faction in FACTIONS:
        role = 'glass_strut' if faction == 'ithar' else 'frame'
        palette[faction] = tuple(looks[faction]['interior']['roles'][role])
    assert len(set(palette.values())) == len(FACTIONS)
    frame_zone = 'gw_in_frame' if ship['faction'] == 'ithar' else 'frame'
    assert np.allclose(zones[frame_zone], palette[ship['ship'].split('_')[0]], atol=0.00005), zones
    assert not split, split
    result = dict(triangles=triangles, outside_hull=outside, degenerate=degenerate, volume=volume,
                  ratio=ratio, open_bays=open_bays, missed=missed, seams=seam_count,
                  palette=zones, machines=machines, machines_split=len(split))
    if i11_check is not None:
        i11_machines, i11_socket_summary, i11_sockets_ok = i11_check
        result['i11_machines'] = i11_machines
        result['i11_sockets_ok'] = i11_sockets_ok
        if i11_socket_summary is not None:
            result['i11_socket_summary'] = i11_socket_summary
    if c16_check is not None:
        c16_machines, c16_socket_summary, c16_sockets_ok = c16_check
        result['c16_machines'] = c16_machines
        result['c16_sockets_ok'] = c16_sockets_ok
        if c16_socket_summary is not None:
            result['c16_socket_summary'] = c16_socket_summary
    return result


def worker(args):
    import bpy
    root, recipe, report, mode = args
    root = Path(root)
    path = root / 'tools/recipe/ships' / (recipe + '.json')
    os.environ['R209_SHIP'] = str(path)
    sys.path.insert(0, str(root / 'tools/blender/r209'))
    import sheet_hull
    ship = json.loads(path.read_bytes())
    authored = {}
    banks = 0
    if mode != 'base' and (ship.get('destruct_v2') or ship['faction'] == 'chorus'):
        import kit
        import variants
        from unittest.mock import patch
        finish = kit.Kit.finish
        orig_build = variants.build

        def capture(k):
            nonlocal banks
            for row in k.inside:
                if row.get('kind') == 'space':
                    assert row['name'] not in authored
                    authored[row['name']] = row.copy()
            result = finish(k)
            if ship['faction'] == 'chorus':
                bpy.context.view_layer.update()
                banks = check_chorus(k)
                authored.clear()
            if ship['ship'] == 'voidsworn_V17':
                authored.clear()
                authored.update((r['name'], r.copy()) for r in k.inside if r.get('kind') == 'space')
            return result

        def capture_build(design, game=None):
            k = orig_build(design, game)
            if not authored and ship.get('destruct_v2'):
                for row in k.inside:
                    if row.get('kind') == 'space':
                        assert row['name'] not in authored
                        authored[row['name']] = row.copy()
            return k

        with patch.object(kit.Kit, 'finish', capture), patch.object(variants, 'build', capture_build):
            sheet_hull.build_geometry()
    else:
        sheet_hull.build_geometry()
    scene = bpy.context.scene
    scene.cycles.device = 'CPU'
    data = dict(hardpoints=snapshot(scene))
    if mode == 'base' and recipe == 'voidsworn_S10' and 'S10_pressure_shell' not in scene.objects:
        data['v16_legacy_base'] = _v16_socket_summary(scene)
    if mode == 'base' and recipe == 'voidsworn_V18' and 'half_sun' not in scene.objects:
        data['v18_legacy_base'] = _v18_socket_summary(scene)
    if mode == 'base' and recipe == 'ithar_GA1' and 'ithar_GA1_weave' not in scene.objects:
        data['i16_legacy_base'] = _v16_socket_summary(scene)
    if mode == 'base' and recipe == 'ithar_GL1' and 'ithar_GL1_weave_crystal' not in scene.objects:
        data['i11_legacy_base'] = _v16_socket_summary(scene)
    if mode == 'base' and recipe == 'deathless_E11' and 'E11_lid_upper_shade' not in scene.objects:
        data['d22_legacy_base'] = _d22_socket_payload(scene)
    if mode == 'base' and recipe == 'voidsworn_S8' and 'S8_nova_plates_sun_gold' not in scene.objects:
        data['v1br_legacy_base'] = _v1br_socket_summary(scene)
    if mode == 'base' and recipe == 'ithar_GS1' and 'ithar_GS1_ribbon_pairs' not in scene.objects:
        data['i14_legacy_base'] = _v16_socket_summary(scene)
    if mode == 'base' and recipe == 'corsair_A20' and 'A20_hull_core_hull__soot' not in scene.objects:
        data['c16_legacy_base'] = _v16_socket_summary(scene)
    if mode != 'base':
        data.update(check(root, scene, ship, banks))
        if mode == 'save':
            bpy.ops.wm.save_as_mainfile(filepath=str(Path(report).with_suffix('.blend')))
        if authored:
            # Exercise the paint stack's material renaming without baking maps.
            # No replacement mesh may masquerade as a live room marker.
            assert not any('in_' + name in scene.objects for name in authored)
            materials = {m for ob in scene.objects if ob.get('role') == 'interior' for m in ob.data.materials}
            for mat in materials:
                mat.name = 'ps_inside_' + mat.name
        scale = scene['r209_scale']
        data['glb'] = export_check(path, ship, data['ratio'], authored, scale,
                                   Path(report).parent if mode in ('save', 'keep') else None)
        if authored:
            data['rooms'] = len(authored)
    Path(report).write_text(json.dumps(data, indent=2))


def check_trim_maps():
    """Check the four material families without importing Blender or baking a hull."""
    import numpy as np
    sys.path.insert(0, str(ROOT / 'tools/blender/kits/shared'))
    import interior_trim as trim

    assert trim.SIZE == 2048
    for style, finish in [('panels', ''), ('bone', ''), ('flesh', ''), ('glass', 'porcelain'),
                          ('glass', 'gilt'), ('glass', 'crystal')]:
        spec = dict(style=style, finish=finish, cells=32, seed=3156)
        if finish == 'crystal':
            spec['glow'] = dict(rgb=(.6, .25, 1.), fill=.8)
        sample = trim.maps(spec, 256)
        twin = trim.maps(spec, 256)
        for key in ('base', 'orm', 'normal'):
            channel = sample[key]
            assert channel.shape == (256, 256, 3) and np.isfinite(channel).all()
            assert np.array_equal(channel, twin[key])
        assert np.allclose(sample['_stats']['base'], .5, atol=.015)
        assert np.allclose(np.linalg.norm(2 * sample['normal'] - 1, axis=2), 1, atol=1e-5)
        assert np.std(sample['normal'][..., :2]) > .001
        ao, rough, metal = sample['orm'].transpose(2, 0, 1)
        assert np.ptp(rough) > .05
        if style != 'panels':
            assert not metal.any()
        if style == 'bone':
            assert sample['emission'] is None and ao[:, :5].mean() < ao[:, 110:140].mean()
        if finish == 'crystal':
            assert np.ptp(sample['emission'][..., 2]) > .25
    print('PASS interior trim recipes', flush=True)


def _v16_machines_ok(row):
    got = row.get('v16_machines')
    if not isinstance(got, dict) or set(got) != set(V16_MACHINES):
        return False
    return all(isinstance(got[g], (list, tuple)) and len(got[g]) == 2
               and got[g][0] == kind and tuple(got[g][1]) == names
               for g, (kind, names) in V16_MACHINES.items())


def _v18_machines_ok(row):
    got = row.get('v18_machines')
    if not isinstance(got, dict) or set(got) != set(V18_MACHINES):
        return False
    return all(isinstance(got[g], (list, tuple)) and len(got[g]) == 2
               and got[g][0] == kind and got[g][1] == count
               for g, (kind, count) in V18_MACHINES.items())


def _i16_machines_ok(row):
    got = row.get('i16_machines')
    if not isinstance(got, dict) or set(got) != set(I16_MACHINES):
        return False
    return all(isinstance(got[g], (list, tuple)) and len(got[g]) == 2
               and got[g][0] == kind and tuple(got[g][1]) == names
               for g, (kind, names) in I16_MACHINES.items())


def _i11_machines_ok(row):
    got = row.get('i11_machines')
    if not isinstance(got, dict) or set(got) != set(I11_MACHINES):
        return False
    return all(isinstance(got[g], (list, tuple)) and len(got[g]) == 2
               and got[g][0] == kind and tuple(got[g][1]) == names
               for g, (kind, names) in I11_MACHINES.items())


def _d22_machines_ok(row):
    got = row.get('d22_machines')
    if not isinstance(got, dict) or set(got) != set(D22_MACHINES):
        return False
    return all(isinstance(got[g], (list, tuple)) and len(got[g]) == 2
               and got[g][0] == kind and tuple(got[g][1]) == names
               for g, (kind, names) in D22_MACHINES.items())


def _d22_legacy_parity(ref_payload, row_payload):
    if not isinstance(ref_payload, dict) or not isinstance(row_payload, dict):
        return False
    try:
        _assert_contract_close(row_payload, ref_payload, 'd22_socket_payload', tol=1e-5)
    except AssertionError:
        return False
    return True


def _v1br_machines_ok(row):
    got = row.get('v1br_machines')
    if not isinstance(got, dict) or set(got) != set(V1BR_MACHINES):
        return False
    return all(isinstance(got[g], (list, tuple)) and len(got[g]) == 2
               and got[g][0] == kind and got[g][1] == count
               for g, (kind, count) in V1BR_MACHINES.items())


def _i14_machines_ok(row):
    got = row.get('i14_machines')
    if not isinstance(got, dict) or set(got) != set(I14_MACHINES):
        return False
    return all(isinstance(got[g], (list, tuple)) and len(got[g]) == 2
               and got[g][0] == kind and tuple(got[g][1]) == names
               for g, (kind, names) in I14_MACHINES.items())


def _c16_machines_ok(row):
    got = row.get('c16_machines')
    if not isinstance(got, dict) or set(got) != set(C16_MACHINES):
        return False
    return all(isinstance(got[g], (list, tuple)) and len(got[g]) == 2
               and got[g][0] == kind and got[g][1] == count
               for g, (kind, count) in C16_MACHINES.items())


def row_ok(name, ref, row):
    if name == 'voidsworn_S10' and isinstance(ref.get('v16_legacy_base'), dict):
        # Pre-merge origin/main still builds the superseded procedural Vigil whose
        # machine mesh names and boxes differ from the approved frozen V16-HYBRID.
        # Retain socket, seam, and machine-group parity against base while enforcing
        # the pinned V16-HYBRID machine classification, bounds, and sockets on HEAD.
        parity = (ref['v16_legacy_base'] == row.get('v16_socket_summary')
                  and bool(row.get('v16_sockets_ok')) and _v16_machines_ok(row))
    elif name == 'voidsworn_V18' and isinstance(ref.get('v18_legacy_base'), dict):
        parity = (ref['v18_legacy_base'] == row.get('v18_socket_summary')
                  and bool(row.get('v18_sockets_ok')) and _v18_machines_ok(row))
    elif name == 'ithar_GA1' and isinstance(ref.get('i16_legacy_base'), dict):
        # Pre-merge origin/main still builds the superseded procedural Aperture whose
        # machine mesh names and boxes differ from the approved I16-HYBRID sculpt.
        # Retain socket, seam, and machine-group parity against base while enforcing
        # the pinned I16-HYBRID payload hashes, machine bounds, and sockets on HEAD.
        parity = (ref['i16_legacy_base'] == row.get('i16_socket_summary')
                  and bool(row.get('i16_sockets_ok')) and _i16_machines_ok(row))
    elif name == 'ithar_GL1' and isinstance(ref.get('i11_legacy_base'), dict):
        # Pre-merge origin/main still builds the superseded procedural Lancet whose
        # machine mesh names and boxes differ from the approved frozen I11-HYBRID.
        # Retain socket, seam, and machine-group parity against base while enforcing
        # the pinned I11-HYBRID machine classification, bounds, and sockets on HEAD.
        parity = (ref['i11_legacy_base'] == row.get('i11_socket_summary')
                  and bool(row.get('i11_sockets_ok')) and _i11_machines_ok(row))
    elif name == 'deathless_E11' and isinstance(ref.get('d22_legacy_base'), dict):
        # Pre-merge origin/main still builds the superseded procedural E11 whose
        # machine mesh names and boxes differ from the approved frozen D22-HYBRID.
        # Enforce exact socket/seam/machine-group parity against origin/main plus
        # pinned D22-HYBRID machine ownership on HEAD.
        parity = (_d22_legacy_parity(ref['d22_legacy_base'], row.get('d22_socket_payload'))
                  and _d22_machines_ok(row))
    elif name == 'voidsworn_S8' and isinstance(ref.get('v1br_legacy_base'), dict):
        parity = (ref['v1br_legacy_base'] == row.get('v1br_socket_summary')
                  and bool(row.get('v1br_sockets_ok')) and _v1br_machines_ok(row))
    elif name == 'ithar_GS1' and isinstance(ref.get('i14_legacy_base'), dict):
        # Pre-merge origin/main still builds the superseded procedural Sliver whose
        # machine mesh names and boxes differ from the approved I14-HYBRID sculpt.
        # Retain socket, seam, and machine-group parity against base while enforcing
        # the pinned I14-HYBRID payload hashes, machine bounds, and sockets on HEAD.
        parity = (ref['i14_legacy_base'] == row.get('i14_socket_summary')
                  and bool(row.get('i14_sockets_ok')) and _i14_machines_ok(row))
    elif name == 'corsair_A20' and isinstance(ref.get('c16_legacy_base'), dict):
        parity = (ref['c16_legacy_base'] == row.get('c16_socket_summary')
                  and bool(row.get('c16_sockets_ok')) and _c16_machines_ok(row))
    else:
        parity = ref['hardpoints'] == row['hardpoints']
    embrasure_ok = (row.get('watch_embrasure') == V16_WATCH_EMBRASURE
                    if name == 'voidsworn_S10' else True)
    machines_ok = (_v16_machines_ok(row) if name == 'voidsworn_S10'
                   else _v18_machines_ok(row) if name == 'voidsworn_V18'
                   else _i16_machines_ok(row) if name == 'ithar_GA1'
                   else _i11_machines_ok(row) if name == 'ithar_GL1'
                   else _d22_machines_ok(row) if name == 'deathless_E11'
                   else _v1br_machines_ok(row) if name == 'voidsworn_S8'
                   else _i14_machines_ok(row) if name == 'ithar_GS1'
                   else _c16_machines_ok(row) if name == 'corsair_A20'
                   else True)
    ok = (parity and embrasure_ok and machines_ok and row['open_bays'] and row['volume'] > 0
          and not row['outside_hull'] and not row['degenerate'] and not row['missed'])
    return parity, ok


def run():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('blender')
    parser.add_argument('--base', default='origin/main')
    parser.add_argument('--out', type=Path, help='keep metrics, logs, GLBs and pilot blends outside the repo')
    parser.add_argument('--ships', nargs='+')
    args = parser.parse_args()
    check_trim_maps()
    sha = subprocess.check_output(['git', 'rev-parse', args.base], cwd=ROOT, text=True).strip()
    recipes = sorted(p.stem for p in (ROOT / 'tools/recipe/ships').glob('*.json')
                     if (p.stem.split('_')[0] in (*FACTIONS, 'chorus') or p.stem in SUNWARD)
                     and json.loads(p.read_bytes()).get('sheet'))
    targets = args.ships or [*PILOTS, *(s for s in recipes if s not in PILOTS)]
    failures = []
    with tempfile.TemporaryDirectory(prefix='interior3156-') as tmp:
        base = Path(tmp)
        out = args.out.resolve() if args.out else base
        out.mkdir(parents=True, exist_ok=True)
        archive = base / 'source.tar'
        subprocess.run(['git', 'archive', '-o', str(archive), sha, 'tools/blender', 'tools/recipe',
                        'godot/fx/faction_looks.json', 'godot/rules/data', 'godot/render'],
                       cwd=ROOT, check=True)
        with tarfile.open(archive) as tar:
            tar.extractall(base, filter='data')
        print('Reference', sha, flush=True)
        for name in targets:
            mode_out = ('save' if name in PILOTS else 'keep') if args.out else 'test'
            results = []
            for source, mode in ((base, 'base'), (ROOT, mode_out)):
                path = out / (name + ('.base' if mode == 'base' else '') + '.json')
                cmd = [args.blender, '-b', '--threads', '4', '--python-exit-code', '1', '-P', __file__,
                       '--', str(source), name, str(path), mode]
                with path.with_suffix('.log').open('w') as log:
                    proc = subprocess.run(cmd, cwd=source, env=dict(os.environ, PC_GPU_MODE='none'),
                                          stdout=log, stderr=subprocess.STDOUT)
                if proc.returncode:
                    print('BUILD FAILED', name, mode, path.with_suffix('.log').read_text(errors='replace')[-1200:], flush=True)
                else:
                    results.append(json.loads(path.read_bytes()))
            if len(results) == 2:
                ref, row = results
                parity, ok = row_ok(name, ref, row)
                print('PASS' if ok else 'FAIL', name, 'parity', parity,
                      {k: v for k, v in row.items() if k not in ('palette', 'hardpoints')}, flush=True)
                if ok:
                    continue
            failures.append(name)
        print('INTERIOR_3156', len(targets), 'failures', failures, flush=True)
        return int(bool(failures))


if __name__ == '__main__':
    if '--' in sys.argv:
        worker(sys.argv[sys.argv.index('--')+1:])
    else:
        sys.exit(run())
